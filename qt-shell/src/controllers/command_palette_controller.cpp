#include "command_palette_controller.h"
#include "app_controller.h"
#include "tool_list_model.h"
#include "../rust_bridge.h"

#include <QClipboard>
#include <QCursor>
#include <QGuiApplication>
#include <QScreen>
#include <QSet>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

namespace {
QString toolIdOf(const QVariant &value) { return value.toMap().value(QStringLiteral("id")).toString(); }

// Offscreen tests keep focus control off the developer's live desktop.
bool simulatedPlatform() {
    return !qGuiApp || QGuiApplication::platformName() == QStringLiteral("offscreen");
}
} // namespace

CommandPaletteController::CommandPaletteController(RustBridge *bridge, AppController *appController,
        QObject *parent)
    : QObject(parent), m_bridge(bridge), m_app(appController), m_model(new ToolListModel(this)) {
    m_toolsTimer.setSingleShot(true);
    connect(&m_toolsTimer, &QTimer::timeout, this, &CommandPaletteController::refreshTools);
    connect(m_app, &AppController::toolsChanged, this, [this] { if (!m_stopped) scheduleRefresh(); });
    connect(m_app, &AppController::customToolsChanged, this, [this] { if (!m_stopped) scheduleRefresh(); });
    connect(m_app, &AppController::toolUsageChanged, this, [this](const QString &) {
        if (!m_stopped) scheduleRefresh();
    });
    connect(m_app, &AppController::toolStatusChanged, this, [this](const QString &id) {
        if (!m_stopped) scheduleRefresh();
        if (id == m_selectedId) { emit statusTextChanged(); emit runningChanged(); }
    });
    connect(m_app, &AppController::toolConsoleChanged, this, [this](const QString &id) {
        if (id == m_selectedId) emit consoleTextChanged();
    });
    connect(m_app, &AppController::toolConsoleDelta, this,
            [this](const QString &id, bool reset, int trimmedLines, const QString &appendedText) {
                if (id == m_selectedId) emit consoleDelta(reset, trimmedLines, appendedText);
            });
    // Running-state transitions sync the shared AppController snapshot instead
    // of a second list_tools / running_tools FFI round trip.
    connect(m_app, &AppController::runningToolsChanged, this, [this] {
        if (!m_stopped) scheduleRefresh();
    });
    connect(m_app, &AppController::toolParameterValuesChanged, this,
            &CommandPaletteController::toolParameterValuesChanged);
    connect(m_app, &AppController::executionCapacityRequested, this,
            &CommandPaletteController::executionCapacityRequested);
    connect(m_app, &AppController::executionReplacementFailed, this, [this](const QString &message) {
        if (m_visible) emit toastRequested(message, true);
    });
    connect(m_app, &AppController::toolSortModeChanged, this, [this] {
        emit toolSortModeChanged();
        if (!m_stopped) scheduleRefresh();
    });
    connect(m_app, &AppController::pythonDoctorStateChanged, this,
            &CommandPaletteController::pythonDoctorStateChanged);
    connect(m_app, &AppController::pythonDoctorWarning, this, [this](const QString &message) {
        emit toastRequested(message, true);
    });
    connect(m_app, &AppController::pythonDoctorInstallSuggestion, this, [this] {
        // Main.qml hosts the confirmation, even if the palette lost focus during the check.
        if (m_stopped || !m_main) return;
        closePalette(false);
        if (!mainWindowActive()) reactivateMainWindow();
    });
    refreshTools();
}

CommandPaletteController::~CommandPaletteController() { shutdown(); }

QVariantMap CommandPaletteController::selectedTool() const { return m_app->toolData(m_selectedId); }
bool CommandPaletteController::running() const { return m_app->runningFor(m_selectedId); }
QString CommandPaletteController::statusText() const { return m_app->statusFor(m_selectedId); }
QString CommandPaletteController::consoleText() const { return m_app->consoleFor(m_selectedId); }
QString CommandPaletteController::toolSortMode() const { return m_app->toolSortMode(); }
QString CommandPaletteController::toolSortModeLabel() const { return m_app->toolSortModeLabel(); }
bool CommandPaletteController::pythonDoctorChecking() const { return m_app->pythonDoctorChecking(); }
bool CommandPaletteController::pythonRuntimeBusy() const { return m_app->pythonRuntimeBusy(); }

void CommandPaletteController::setSuspendAutoDismiss(bool suspend) {
    if (m_suspendAutoDismiss == suspend) return;
    m_suspendAutoDismiss = suspend;
    emit stateChanged();
}

void CommandPaletteController::setMainWindow(QWindow *window) { m_main = window; }

void CommandPaletteController::setMainDialogOpen(bool open) {
    if (m_mainDialogOpen == open) return;
    m_mainDialogOpen = open;
    emit stateChanged();
}

void CommandPaletteController::attachWindow(QObject *window) {
    m_window = qobject_cast<QWindow *>(window);
    if (m_window) {
        // Auto-dismiss on blur: native file dialogs and other transient
        // children of the palette keep it alive.
        connect(m_window, &QWindow::activeChanged, this, &CommandPaletteController::handleWindowActivity,
                Qt::UniqueConnection);
    }
}

void CommandPaletteController::handleWindowActivity() {
    if (!m_visible || !m_window || m_window->isActive() || m_pinned
            || m_suspendAutoDismiss || m_internalSuspendCount > 0)
        return;
    QTimer::singleShot(80, this, [this] {
        if (!m_visible || !m_window || m_pinned || m_suspendAutoDismiss
                || m_internalSuspendCount > 0 || paletteWindowActive())
            return;
        // Do not steal focus back: the user deliberately clicked elsewhere.
        closePalette(false);
    });
}

bool CommandPaletteController::paletteWindowActive() const {
    if (!m_window) return false;
    if (m_window->isActive()) return true;
    for (auto *window : QGuiApplication::topLevelWindows()) {
        if (!window->isActive()) continue;
        for (auto *current = window; current; current = current->transientParent())
            if (current == m_window.data()) return true;
    }
    return false;
}

bool CommandPaletteController::mainWindowActive() const {
    if (!m_main || !m_main->isVisible() || m_main->visibility() == QWindow::Minimized) return false;
#ifdef Q_OS_WIN
    if (!simulatedPlatform())
        return GetForegroundWindow() == reinterpret_cast<HWND>(m_main->winId());
#endif
    return m_main->isActive();
}

void CommandPaletteController::toggleFromMainWindow() {
    if (m_visible && ((m_window && m_window->isActive()) || !m_backgroundMode))
        closePalette(true);
    else
        openPalette(false, QString());
}

void CommandPaletteController::toggleFromGlobal() {
    if (!m_visible) {
        // Foreground when FastCmd's main window is active, background otherwise.
        openPalette(!mainWindowActive(), QString());
        return;
    }
    if (m_window && m_window->isActive()) {
        closePalette(true);
        return;
    }
    // Visible but not focused: raise and activate instead of hiding.
    if (m_window) {
        m_window->show();
        m_window->raise();
        activateWindow();
    }
}

void CommandPaletteController::openFromBackground(const QString &toolId) {
    // Panel-mode floating icon click toggles an already-visible palette.
    if (toolId.isEmpty() && m_visible) {
        if (m_window && m_window->isActive()) {
            closePalette(true);
            return;
        }
        if (m_window) {
            m_window->show();
            m_window->raise();
            activateWindow();
            return;
        }
    }
    openPalette(true, toolId);
}

void CommandPaletteController::openPalette(bool backgroundMode, const QString &toolId) {
    if (m_stopped || !m_window) return;
    // Global hotkeys and the tray bypass the main window's Ctrl+K shortcut.
    if (!backgroundMode && m_mainDialogOpen) return;
    if (!toolId.isEmpty() && m_app->isCustomScript(toolId)) {
        if (!toolVisibleInFilter(toolId)) setToolSearchQuery(QString());
        selectTool(toolId);
    }
    m_backgroundMode = backgroundMode;
    m_pinned = false;
    capturePreviousForeground();
    positionWindow();
    m_window->show();
    m_window->raise();
    activateWindow();
    m_visible = true;
    emit stateChanged();
    emit opened(); // QML focuses the search input.
}

void CommandPaletteController::closePalette(bool restoreFocus) {
    if (!m_visible) return;
    m_visible = false;
    if (m_window) m_window->hide();
    emit stateChanged();
    emit dismissed();
    if (!restoreFocus) return;
    if (m_backgroundMode) {
        restorePreviousForeground();
    } else if (m_main && m_main->isVisible()) {
        reactivateMainWindow();
    }
}

bool CommandPaletteController::prepareManagement() {
    if (m_stopped || !m_visible || m_backgroundMode || m_mainDialogOpen || !m_main)
        return false;
    // A pinned palette can outlive a main window minimized to the tray.
    closePalette(false);
    reactivateMainWindow();
    return !m_mainDialogOpen;
}

void CommandPaletteController::togglePinned() {
    m_pinned = !m_pinned;
    emit stateChanged();
}

void CommandPaletteController::openMainWindow() {
    closePalette(false);
    syncSelectionToMainApp();
    emit showMainWindowRequested(m_selectedId);
}

void CommandPaletteController::syncSelectionToMainApp() {
    if (m_selectedId.isEmpty() || !m_app->isCustomScript(m_selectedId)) return;
    m_app->selectTool(m_selectedId);
}

void CommandPaletteController::shutdown() {
    if (m_stopped) return;
    m_stopped = true;
    m_visible = false;
    m_toolsTimer.stop();
    if (m_window) m_window->hide();
    emit stateChanged();
}

void CommandPaletteController::scheduleRefresh() {
    if (!m_toolsTimer.isActive()) m_toolsTimer.start(0);
}

void CommandPaletteController::refreshTools() {
    if (m_stopped) return;
    // Shared snapshot from AppController: zero FFI calls, already carries the
    // derived ADB fields and the current sort order.
    m_tools = m_app->customToolsSnapshot();
    m_model->setTools(m_tools);
    m_model->setRunningToolIds(m_app->runningToolIds());
    // Selection reconciliation lives in filterTools() so both a data refresh
    // and a search query change keep the detail pane consistent.
    filterTools();
}

void CommandPaletteController::filterTools() {
    QVariantList filtered;
    if (m_query.trimmed().isEmpty()) {
        filtered = m_tools;
    } else {
        // Delegate matching to the Rust list_tools query (pinyin, executor
        // kind, tags) so the palette search matches the main window search.
        const auto result = m_bridge->invoke(QStringLiteral("list_tools"), {
            {QStringLiteral("query"), m_query},
            {QStringLiteral("mode"), m_app->toolSortMode()},
            {QStringLiteral("section"), QStringLiteral("custom")}});
        filtered = result.ok ? result.array().toVariantList() : QVariantList{};
    }
    m_model->setVisibleTools(filtered);
    // Auto-select the first visible custom script and keep metadata live:
    // edits to the selected tool's title/description/parameters must refresh
    // the palette, and a filter that hides the selection must reselect.
    bool selectedPresent = false;
    if (!m_selectedId.isEmpty())
        for (const auto &value : filtered)
            if (toolIdOf(value) == m_selectedId) { selectedPresent = true; break; }
    if (filtered.isEmpty()) {
        if (!m_selectedId.isEmpty()) {
            m_selectedId.clear();
            m_model->setSelectedToolId(QString());
            emit selectedToolChanged();
            emit selectedToolDataChanged();
            emit runningChanged();
            emit statusTextChanged();
            emit consoleTextChanged();
        }
    } else if (m_selectedId.isEmpty() || !selectedPresent) {
        selectTool(toolIdOf(filtered.first()));
    } else {
        emit selectedToolDataChanged();
    }
}

bool CommandPaletteController::toolVisibleInFilter(const QString &toolId) const {
    return m_model->indexOfTool(toolId) >= 0;
}

void CommandPaletteController::selectTool(const QString &toolId) {
    if (toolId.isEmpty() || toolId == m_selectedId) return;
    if (!m_app->isCustomScript(toolId)) return;
    m_selectedId = toolId;
    m_app->ensureToolConsoleLoaded(toolId);
    m_model->setSelectedToolId(toolId);
    emit selectedToolChanged();
    emit selectedToolDataChanged();
    emit runningChanged();
    emit statusTextChanged();
    emit consoleTextChanged();
}

void CommandPaletteController::setToolSearchQuery(const QString &query) {
    if (m_query == query) return;
    m_query = query;
    filterTools();
    emit toolSearchQueryChanged();
}

bool CommandPaletteController::setToolSortMode(const QString &mode) { return m_app->setToolSortMode(mode); }
bool CommandPaletteController::moveTool(const QString &id, int index) { return m_app->moveTool(id, index); }
bool CommandPaletteController::moveToolRelative(const QString &id, const QString &anchor, bool after) {
    return m_app->moveToolRelative(id, anchor, after);
}

QVariantMap CommandPaletteController::selectedParameterValues() { return parameterValuesFor(m_selectedId); }
QVariantMap CommandPaletteController::parameterValuesFor(const QString &toolId) {
    return m_app->parameterValuesFor(toolId);
}
void CommandPaletteController::updateParameterValue(const QString &id, const QVariant &value, bool immediate) {
    m_app->setParameterValueFor(m_selectedId, id, value, immediate);
}
bool CommandPaletteController::resetParameterValue(const QString &id) {
    return m_app->resetParameterValueFor(m_selectedId, id);
}
bool CommandPaletteController::resetParameterValues() {
    return m_app->resetParameterValuesFor(m_selectedId);
}
bool CommandPaletteController::runSelected(const QVariantMap &values) { return runTool(m_selectedId, values); }
bool CommandPaletteController::runTool(const QString &id, const QVariantMap &values, quint32 expectedRevision) {
    return m_app->runTool(id, values, expectedRevision);
}
void CommandPaletteController::stopExecution() { m_app->stopTool(m_selectedId); }
void CommandPaletteController::clearConsole() { m_app->clearToolConsole(m_selectedId); }
bool CommandPaletteController::copyTextToClipboard(const QString &text) const {
    return m_app->copyTextToClipboard(text);
}
QString CommandPaletteController::renderToolCommand(const QString &toolId, const QVariantMap &values) {
    return m_app->renderToolCommand(toolId, values);
}
bool CommandPaletteController::isCustomScript(const QString &id) const { return m_app->isCustomScript(id); }
bool CommandPaletteController::runningFor(const QString &id) const { return m_app->runningFor(id); }
QString CommandPaletteController::statusFor(const QString &id) const { return m_app->statusFor(id); }
QString CommandPaletteController::localPathFromUrl(const QString &url) const {
    return m_app->localPathFromUrl(url);
}

QString CommandPaletteController::chooseParameterFile(const QString &path) {
    // Internal counter instead of setSuspendAutoDismiss(): the QML side owns
    // that property through a Binding, and toggling it here would race.
    ++m_internalSuspendCount;
    const QString result = m_app->chooseParameterFile(path);
    --m_internalSuspendCount;
    return result;
}
QString CommandPaletteController::chooseParameterDirectory(const QString &path) {
    ++m_internalSuspendCount;
    const QString result = m_app->chooseParameterDirectory(path);
    --m_internalSuspendCount;
    return result;
}

bool CommandPaletteController::setParameterDefault(const QString &id, const QString &value) {
    return m_app->updateDefault(m_selectedId, id, value);
}
bool CommandPaletteController::saveParameterDefaults(const QVariantMap &values) {
    return m_app->saveDefaults(m_selectedId, values);
}
bool CommandPaletteController::checkSelectedPythonDependencies() {
    if (m_selectedId.isEmpty()) return false;
    return m_app->checkPythonDependenciesFor(m_selectedId);
}

void CommandPaletteController::confirmExecutionReplacement() { m_app->confirmExecutionReplacement(); }
void CommandPaletteController::cancelExecutionReplacement() { m_app->cancelExecutionReplacement(); }

bool CommandPaletteController::exportSelectedScriptToClipboard() {
    if (m_selectedId.isEmpty()) return false;
    const auto r = m_bridge->invoke(QStringLiteral("export_script_clipboard"),
        {{QStringLiteral("tool_id"), m_selectedId}});
    if (!r.ok) {
        emit toastRequested(r.errorMessage, true);
        return false;
    }
    if (auto *clipboard = QGuiApplication::clipboard()) clipboard->setText(r.stringValue());
    emit toastRequested(QStringLiteral("脚本已复制到剪贴板"), false);
    return true;
}

void CommandPaletteController::positionWindow() {
    if (!m_window) return;
    const QSize size = m_window->size();
    if (size.isEmpty()) return;
    if (!m_backgroundMode && m_main && m_main->isVisible()) {
        // Foreground mode: centered on the main window, clamped to its screen.
        const QRect main = m_main->geometry();
        QScreen *screen = m_main->screen();
        if (!screen) screen = QGuiApplication::primaryScreen();
        const QRect area = screen ? screen->availableGeometry() : main;
        const int x = qBound(area.left(), main.center().x() - size.width() / 2,
                             qMax(area.left(), area.right() - size.width() + 1));
        const int y = qBound(area.top(), main.center().y() - size.height() / 2,
                             qMax(area.top(), area.bottom() - size.height() + 1));
        m_window->setPosition(x, y);
        return;
    }
    // Background mode: centered horizontally on the screen under the cursor,
    // vertically near the top (20% of the free height).
    auto *screen = QGuiApplication::screenAt(QCursor::pos());
    if (!screen) screen = QGuiApplication::primaryScreen();
    if (!screen) return;
    const QRect area = screen->availableGeometry();
    const int x = qBound(area.left(), area.center().x() - size.width() / 2,
                         qMax(area.left(), area.right() - size.width() + 1));
    const int y = qBound(area.top(), area.y() + qRound((area.height() - size.height()) * 0.20),
                         qMax(area.top(), area.bottom() - size.height() + 1));
    m_window->setPosition(x, y);
}

void CommandPaletteController::activateWindow() {
    if (!m_window) return;
    m_window->requestActivate();
#ifdef Q_OS_WIN
    if (!simulatedPlatform())
        SetForegroundWindow(reinterpret_cast<HWND>(m_window->winId()));
#endif
}

void CommandPaletteController::capturePreviousForeground() {
    m_previousForeground = 0;
#ifdef Q_OS_WIN
    if (simulatedPlatform()) return;
    const HWND hwnd = GetForegroundWindow();
    if (!hwnd) return;
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    // Never "restore" focus to one of our own windows.
    if (pid == GetCurrentProcessId()) return;
    m_previousForeground = reinterpret_cast<quintptr>(hwnd);
#endif
}

void CommandPaletteController::restorePreviousForeground() {
#ifdef Q_OS_WIN
    if (!m_previousForeground) return;
    const HWND previous = reinterpret_cast<HWND>(m_previousForeground);
    m_previousForeground = 0;
    if (!IsWindow(previous) || !IsWindowVisible(previous)) return;
    // A FastCmd window already took focus (card window, dialog, main window).
    // Right after hide(), GetForegroundWindow() can briefly still report the
    // palette's own HWND (same PID), so only skip for other windows of ours.
    const HWND paletteHwnd = m_window ? reinterpret_cast<HWND>(m_window->winId()) : nullptr;
    const HWND current = GetForegroundWindow();
    DWORD pid = 0;
    if (current) GetWindowThreadProcessId(current, &pid);
    if (current && current != paletteHwnd && pid == GetCurrentProcessId()) return;
    SetForegroundWindow(previous);
#else
    m_previousForeground = 0;
#endif
}

void CommandPaletteController::reactivateMainWindow() {
    if (!m_main) return;
    m_main->setWindowStates(m_main->windowStates() & ~Qt::WindowMinimized);
    m_main->show();
    m_main->raise();
    m_main->requestActivate();
#ifdef Q_OS_WIN
    if (!simulatedPlatform())
        SetForegroundWindow(reinterpret_cast<HWND>(m_main->winId()));
#endif
}
