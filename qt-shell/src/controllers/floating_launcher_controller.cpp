#include "floating_launcher_controller.h"
#include "app_controller.h"
#include "settings_controller.h"
#include "tool_list_model.h"
#include "rust_bridge.h"

#include <QCursor>
#include <QEvent>
#include <QGuiApplication>
#include <QRegion>
#include <QSet>
#include <algorithm>

#ifdef Q_OS_WIN
#include <windows.h>
#endif

namespace {
QJsonObject sizeJson(const QSize &size) {
    return {{QStringLiteral("width"), size.width()}, {QStringLiteral("height"), size.height()}};
}
QJsonObject rectJson(const QRect &rect) {
    auto value = sizeJson(rect.size());
    value.insert(QStringLiteral("x"), rect.x());
    value.insert(QStringLiteral("y"), rect.y());
    return value;
}
QRect fromJson(const QJsonValue &value) {
    const auto obj = value.toObject();
    return {obj.value(QStringLiteral("x")).toInt(), obj.value(QStringLiteral("y")).toInt(),
            obj.value(QStringLiteral("width")).toInt(), obj.value(QStringLiteral("height")).toInt()};
}
QStringList ids(const QJsonValue &value) {
    QStringList result;
    for (const auto item : value.toArray()) result.append(item.toString());
    result.sort();
    return result;
}
QString toolId(const QVariant &value) { return value.toMap().value(QStringLiteral("id")).toString(); }
QScreen *screenNamed(const QString &name) {
    for (auto *screen : QGuiApplication::screens())
        if (screen->name() == name) return screen;
    return nullptr;
}
}

FloatingLauncherController::FloatingLauncherController(RustBridge *bridge, AppController *appController,
        SettingsController *settingsController, QObject *parent)
    : QObject(parent), m_bridge(bridge), m_app(appController), m_settings(settingsController),
      m_model(new ToolListModel(this)) {
    const auto config = bridge->invoke(QStringLiteral("get_config")).object()
        .value(QStringLiteral("floating_launcher")).toObject();
    const auto position = config.value(QStringLiteral("position")).toObject();
    m_screenName = position.value(QStringLiteral("screen")).toString();
    m_ratio = qBound(0.0, position.value(QStringLiteral("vertical_ratio")).toDouble(.5), 1.0);
    refreshState();
    syncSettings();

    m_reconcileTimer.setSingleShot(true);
    m_toolsTimer.setSingleShot(true);
    m_hotkeyGuardTimer.setSingleShot(true);
    m_hotkeyGuardTimer.setInterval(200);
    connect(&m_reconcileTimer, &QTimer::timeout, this, &FloatingLauncherController::reconcile);
    connect(&m_toolsTimer, &QTimer::timeout, this, &FloatingLauncherController::refreshTools);
    // While Windows completes SetForegroundWindow, reconcile() must not treat
    // the still-settling focus as an ordinary window and collapse the drawer.
    connect(&m_hotkeyGuardTimer, &QTimer::timeout, this, [this] {
        m_hotkeyActivating = false;
        scheduleReconcile();
    });
    auto *gui = qGuiApp;
    gui->installEventFilter(this);
    connect(gui, &QGuiApplication::focusWindowChanged, this, &FloatingLauncherController::scheduleReconcile);
    connect(gui, &QGuiApplication::applicationStateChanged, this, &FloatingLauncherController::scheduleReconcile);
    connect(gui, &QGuiApplication::screenAdded, this, [this](QScreen *screen) { observeScreen(screen); reposition(); });
    connect(gui, &QGuiApplication::screenRemoved, this, [this](QScreen *screen) {
        if (m_screen == screen) m_screen.clear();
        QTimer::singleShot(0, this, &FloatingLauncherController::reposition);
    });
    for (auto *screen : QGuiApplication::screens()) observeScreen(screen);
    connect(m_settings, &SettingsController::floatingLauncherEnabledChanged, this, &FloatingLauncherController::syncSettings);
    connect(m_settings, &SettingsController::floatingLauncherStyleChanged, this, &FloatingLauncherController::syncSettings);
    connect(m_app, &AppController::toolsChanged, this, [this] { if (!m_stopped) m_toolsTimer.start(0); });
    connect(m_app, &AppController::customToolsChanged, this, [this] { if (!m_stopped) m_toolsTimer.start(0); });
    connect(m_app, &AppController::runningToolsChanged, this, [this] { if (!m_stopped) m_toolsTimer.start(0); });
    connect(m_app, &AppController::toolSortModeChanged, this, [this] {
        emit toolSortModeChanged();
        if (!m_stopped) m_toolsTimer.start(0);
    });
    connect(bridge, &RustBridge::appEventReceived, this, [this](const QString &event, const QJsonValue &) {
        if (m_stopped) return;
        if (event == QStringLiteral("launcher_state_changed")) {
            refreshState();
            scheduleReconcile();
        }
        // Execution state changes arrive through AppController::runningToolsChanged.
    });
    refreshTools();
}

FloatingLauncherController::~FloatingLauncherController() { shutdown(); }

QObject *FloatingLauncherController::toolsModel() const { return m_model; }
QString FloatingLauncherController::toolSortMode() const { return m_app->toolSortMode(); }
QString FloatingLauncherController::toolSortModeLabel() const { return m_app->toolSortModeLabel(); }
bool FloatingLauncherController::setToolSortMode(const QString &mode) { return m_app->setToolSortMode(mode); }

void FloatingLauncherController::syncSettings() {
    if (m_stopped) return;
    // Rust's visible flag is the persisted feature enablement. Temporarily
    // hiding the window while the main window is active must not disable it.
    if (m_enabled != m_settings->floatingLauncherEnabled())
        mutate(QStringLiteral("launcher_set_visible"), {{QStringLiteral("visible"), m_settings->floatingLauncherEnabled()}});
    if (m_style != m_settings->floatingLauncherStyle())
        mutate(QStringLiteral("launcher_set_style"), {{QStringLiteral("style"), m_settings->floatingLauncherStyle()}});
    reconcile();
}

bool FloatingLauncherController::mutate(const QString &method, const QJsonObject &args) {
    if (m_stopped) return false;
    const auto result = m_bridge->invoke(method, args);
    if (!result.ok) {
        m_settings->setStatus(result.errorMessage);
        return false;
    }
    refreshState();
    return true;
}

void FloatingLauncherController::refreshState() {
    if (m_stopped) return;
    const auto result = m_bridge->invoke(QStringLiteral("launcher_get_state"));
    if (!result.ok) return;
    const auto state = result.object();
    const bool oldExpanded = m_expanded, oldPinned = m_pinned, oldEnabled = m_enabled;
    const QString oldStyle = m_style;
    m_enabled = state.value(QStringLiteral("visible")).toBool();
    m_expanded = state.value(QStringLiteral("expanded")).toBool();
    m_pinned = state.value(QStringLiteral("pinned")).toBool();
    m_style = state.value(QStringLiteral("style")).toString(QStringLiteral("panel"));
    auto opened = ids(state.value(QStringLiteral("open_cards")));
    if (opened != m_openCards) {
        m_openCards = opened;
        emit cardsChanged();
    }
    if (oldStyle != m_style) {
        // Leaving card mode (or disabling it) must close every open script card.
        if (oldStyle == QStringLiteral("card") &&
                (m_style != QStringLiteral("card") || !m_enabled))
            emit recallAllCardsRequested();
        m_expanded = false;
        if (!m_stopped) m_toolsTimer.start(0);
        reposition();
    }
    if (oldEnabled && !m_enabled && oldStyle == QStringLiteral("card") && m_style == QStringLiteral("card"))
        emit recallAllCardsRequested();
    if (oldExpanded != m_expanded || oldPinned != m_pinned || oldEnabled != m_enabled || oldStyle != m_style)
        emit stateChanged();
}

void FloatingLauncherController::refreshTools() {
    if (m_stopped) return;
    // Shared snapshot from AppController: zero FFI calls, already sorted by the
    // effective mode and carrying the derived ADB fields.
    m_tools = m_app->customToolsSnapshot();
    m_model->setTools(m_tools);
    m_model->setRunningToolIds(m_app->runningToolIds());
    filterTools();
    int runningScripts = 0;
    for (const auto &id : m_app->runningToolIds())
        if (m_app->isCustomScript(id)) ++runningScripts;
    if (runningScripts != m_runningScriptCount) {
        m_runningScriptCount = runningScripts;
        emit runningScriptCountChanged();
    }
    reposition();
}

void FloatingLauncherController::filterTools() {
    QVariantList filtered;
    if (m_query.trimmed().isEmpty()) {
        filtered = m_tools;
    } else {
        // Delegate matching to the Rust list_tools query (pinyin, executor
        // kind, tags) so the Card Drawer search matches the main window.
        const auto result = m_bridge->invoke(QStringLiteral("list_tools"),
            {{QStringLiteral("query"), m_query},
             {QStringLiteral("mode"), toolSortMode()},
             {QStringLiteral("section"), QStringLiteral("custom")}});
        filtered = result.ok ? result.array().toVariantList() : QVariantList{};
    }
    m_model->setVisibleTools(filtered);
}

void FloatingLauncherController::setToolSearchQuery(const QString &query) {
    if (m_query == query) return;
    m_query = query;
    filterTools();
    reposition();
}

void FloatingLauncherController::setMainWindow(QWindow *window) {
    m_main = window;
    if (m_screenName.isEmpty() && window) m_screen = window->screen();
    reposition();
    scheduleReconcile();
}

void FloatingLauncherController::attachWindows(QObject *notch, QObject *panel,
        int width, int height, int panelWidth, int panelHeight) {
    m_drawer = false;
    m_notch = qobject_cast<QWindow *>(notch);
    m_panel = qobject_cast<QWindow *>(panel);
    m_notchSize = QSize(width, height);
    m_panelSize = QSize(panelWidth, panelHeight);
    reposition();
}

void FloatingLauncherController::attachDrawerWindow(QObject *window, int tipWidth, int tipHeight, int panelWidth, int panelHeight) {
    m_drawer = true;
    m_notch = m_panel = qobject_cast<QWindow *>(window);
    m_notchSize = QSize(tipWidth, tipHeight);
    m_panelSize = QSize(panelWidth, panelHeight);
    reposition();
}

void FloatingLauncherController::observeScreen(QScreen *screen) {
    connect(screen, &QScreen::availableGeometryChanged, this, &FloatingLauncherController::reposition);
    connect(screen, &QScreen::geometryChanged, this, &FloatingLauncherController::reposition);
    connect(screen, &QScreen::logicalDotsPerInchChanged, this, &FloatingLauncherController::reposition);
}

QPair<QRect, QRect> FloatingLauncherController::computeGeometry(qreal ratio) const {
    if (!m_screen) return {};
    const auto result = m_bridge->invoke(QStringLiteral("launcher_compute_geometry"), {
        {QStringLiteral("area"), rectJson(m_screen->availableGeometry())},
        {QStringLiteral("closed"), sizeJson(m_notchSize)},
        {QStringLiteral("expanded"), sizeJson(m_panelSize)}, {QStringLiteral("ratio"), ratio}
    });
    const auto array = result.array();
    if (!result.ok || array.size() != 2) return {};
    return {fromJson(array.at(0)), fromJson(array.at(1))};
}

void FloatingLauncherController::reposition() {
    if (m_stopped || !m_notch || !m_panel) return;
    if (!m_screen) {
        m_screen = screenNamed(m_screenName);
        if (!m_screen) m_screen = m_main ? m_main->screen() : QGuiApplication::primaryScreen();
    }
    if (!m_screen) return;
    const auto [closed, panel] = computeGeometry(m_ratio);
    if (closed.isEmpty() || panel.isEmpty()) return;
    m_closedGeometry = closed;
    m_panelGeometry = panel;
    QRect geometry = panel;
    QRegion mask;
    int tip = m_tipOffset;
    if (m_style == QStringLiteral("panel")) {
        // Compact edge notch only: no drawer space, the whole window is visible.
        geometry = closed;
        tip = 0;
    } else if (m_drawer) {
        const int exposed = qRound(panel.width() * m_drawerProgress);
        const int offset = panel.width() - exposed;
        tip = closed.y() - panel.y();
        geometry = QRect(panel.x(), panel.y(), closed.width() + panel.width(), panel.height());
        mask = QRegion(QRect(offset, tip, closed.width(), closed.height()));
        if (exposed) mask |= QRegion(QRect(offset + closed.width(), 0, exposed, panel.height()));
        if (m_animating) mask = QRegion(QRect(QPoint(), geometry.size()));
    } else {
        if (m_notch->geometry() != closed) m_notch->setGeometry(closed);
    }
    if (m_panel->geometry() != geometry) m_panel->setGeometry(geometry);
    if (m_drawer) {
        if (m_style == QStringLiteral("panel")) {
            if (!m_panel->mask().isEmpty()) m_panel->setMask(QRegion());
        } else if (m_panel->mask() != mask) {
            m_panel->setMask(mask);
        }
    }
    if (tip != m_tipOffset) {
        m_tipOffset = tip;
        emit drawerGeometryChanged();
    }
}

void FloatingLauncherController::setDrawerProgress(qreal progress) {
    const qreal bounded = qBound(0.0, progress, 1.0);
    if (m_drawerProgress == bounded) return;
    m_drawerProgress = bounded;
    // Stable backing surface while QML animates.
    if (!m_animating && m_drawer) reposition();
}

void FloatingLauncherController::setDrawerAnimating(bool animating) {
    if (m_animating == animating) return;
    m_animating = animating;
    reposition();
}

bool FloatingLauncherController::isLauncherWindow(QWindow *window) const {
    for (auto *current = window; current; current = current->transientParent())
        if (current == m_notch || current == m_panel) return true;
    return false;
}

QWindow *FloatingLauncherController::foregroundWindow() const {
#ifdef Q_OS_WIN
    const HWND hwnd = GetForegroundWindow();
    if (!hwnd) return nullptr;
    const HWND owner = GetAncestor(hwnd, GA_ROOTOWNER);
    QWindow *rootOwner = nullptr;
    for (auto *window : QGuiApplication::topLevelWindows()) {
        if (!window->isVisible()) continue;
        const auto handle = reinterpret_cast<HWND>(window->winId());
        if (handle == hwnd) return window;
        if (handle == owner) rootOwner = window;
    }
    return rootOwner;
#else
    return QGuiApplication::focusWindow();
#endif
}

bool FloatingLauncherController::mainWindowActive() const {
    return m_main && m_main->isVisible() && m_main->visibility() != QWindow::Minimized &&
        foregroundWindow() == m_main;
}

bool FloatingLauncherController::ordinaryWindowActive() const {
    auto *window = foregroundWindow();
    return !window || !isLauncherWindow(window);
}

bool FloatingLauncherController::eventFilter(QObject *watched, QEvent *event) {
    if (qobject_cast<QWindow *>(watched)) {
        switch (event->type()) {
        case QEvent::Show: case QEvent::Hide: case QEvent::WindowStateChange:
        case QEvent::FocusIn: case QEvent::FocusOut: case QEvent::ZOrderChange:
            scheduleReconcile(); break;
        default: break;
        }
    }
    return QObject::eventFilter(watched, event);
}

void FloatingLauncherController::scheduleReconcile() {
    if (!m_stopped && !m_reconcileTimer.isActive()) m_reconcileTimer.start(0);
}

namespace {
// Offscreen tests keep the simulated window state independent of whatever
// the developer's live desktop is doing (fullscreen apps, presentations).
bool simulatedPlatform() {
    return !qGuiApp || QGuiApplication::platformName() == QStringLiteral("offscreen");
}
}

void FloatingLauncherController::reconcile() {
    if (m_stopped) return;
    // Windows 10/11 reports QUNS_BUSY during ordinary desktop work (Focus
    // Assist, borderless maximized apps), which permanently suppressed the
    // floating icon. Keep the proven pre-refactor rule instead: visible
    // whenever the launcher is enabled and the main window is not active.
    // While the hotkey guard is up, Ctrl+Alt+K may have just expanded the
    // drawer over an active main window: stay visible until Windows settles
    // the SetForegroundWindow transfer to the drawer panel.
    const bool next = m_enabled && m_main && (!mainWindowActive() || m_hotkeyActivating);
    if (m_expanded && (!next ||
            (!m_pinned && !m_dragging && !m_menuOpen && !m_hotkeyActivating && ordinaryWindowActive())))
        collapse();
    if (next != m_visible) {
        m_visible = next;
        if (next) reposition();
        else m_menuOpen = false;
        emit stateChanged();
    }
#ifdef Q_OS_WIN
    if (m_panel && m_panel->isVisible()) {
        const auto hwnd = reinterpret_cast<HWND>(m_panel->winId());
        if (!(GetWindowLongPtrW(hwnd, GWL_EXSTYLE) & WS_EX_TOPMOST))
            SetWindowPos(hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOOWNERZORDER);
    }
#endif
}

void FloatingLauncherController::toggleExpanded() {
    if (!m_visible || m_dragging || m_stopped) return;
    if (m_style == QStringLiteral("panel")) {
        // The panel notch has no drawer: it toggles the command palette.
        emit paletteRequested();
        return;
    }
    if (m_expanded) { collapse(); return; }
    reposition();
    if (m_panel) {
        m_panel->requestActivate();
#ifdef Q_OS_WIN
        // Clicking the card notch must also reliably activate the drawer.
        if (!simulatedPlatform())
            SetForegroundWindow(reinterpret_cast<HWND>(m_panel->winId()));
#endif
    }
    mutate(QStringLiteral("launcher_set_expanded"), {{QStringLiteral("expanded"), true}});
}

void FloatingLauncherController::toggleFromGlobal() {
    if (m_stopped || !m_enabled || m_style != QStringLiteral("card") || m_dragging) return;
    if (m_expanded) {
        collapse();
        if (m_returnToMain) {
            // The hotkey expanded the drawer over our own main window: hand
            // focus back to it instead of a foreign previous-foreground one.
            m_returnToMain = false;
            if (m_main && m_main->isVisible()) {
                m_main->raise();
                m_main->requestActivate();
#ifdef Q_OS_WIN
                if (!simulatedPlatform())
                    SetForegroundWindow(reinterpret_cast<HWND>(m_main->winId()));
#endif
            }
        } else {
            restorePreviousForeground();
        }
        return;
    }
    // Remember where focus should return on collapse: the main window when
    // the hotkey was pressed while it was active, otherwise the foreign
    // window the user was working in (only foreign-process windows are
    // worth restoring).
    m_returnToMain = mainWindowActive();
    if (m_returnToMain) {
        m_previousForeground = 0;
    }
#ifdef Q_OS_WIN
    else if (!simulatedPlatform()) {
        const HWND hwnd = GetForegroundWindow();
        DWORD pid = 0;
        GetWindowThreadProcessId(hwnd, &pid);
        if (hwnd && pid != GetCurrentProcessId())
            m_previousForeground = reinterpret_cast<quintptr>(hwnd);
    }
#endif
    if (!m_visible) {
        m_visible = true;
        reposition();
        emit stateChanged();
    } else {
        reposition();
    }
    m_hotkeyActivating = true;
    m_hotkeyGuardTimer.start();
    if (m_panel) {
        m_panel->show();
        m_panel->raise();
        m_panel->requestActivate();
#ifdef Q_OS_WIN
        if (!simulatedPlatform())
            SetForegroundWindow(reinterpret_cast<HWND>(m_panel->winId()));
#endif
    }
    mutate(QStringLiteral("launcher_set_expanded"), {{QStringLiteral("expanded"), true}});
    emit searchFocusRequested();
}

void FloatingLauncherController::restorePreviousForeground() {
#ifdef Q_OS_WIN
    if (simulatedPlatform()) return;
    const HWND stored = reinterpret_cast<HWND>(m_previousForeground);
    m_previousForeground = 0;
    if (!stored || !IsWindow(stored) || !IsWindowVisible(stored)) return;
    DWORD storedPid = 0;
    GetWindowThreadProcessId(stored, &storedPid);
    if (storedPid == GetCurrentProcessId()) return;
    // A non-launcher window of this process took over focus: leave it alone.
    if (auto *focused = foregroundWindow(); focused && !isLauncherWindow(focused)) return;
    SetForegroundWindow(stored);
#endif
}

void FloatingLauncherController::collapse() {
    m_menuOpen = false;
    // The drawer is going away: retire the hotkey activation guard. Do not
    // clear m_returnToMain here — toggleFromGlobal() reads it right after
    // collapse() to decide where focus returns.
    m_hotkeyActivating = false;
    m_hotkeyGuardTimer.stop();
    if (m_expanded) mutate(QStringLiteral("launcher_set_expanded"), {{QStringLiteral("expanded"), false}});
}

void FloatingLauncherController::togglePinned() {
    mutate(QStringLiteral("launcher_set_pinned"), {{QStringLiteral("pinned"), !m_pinned}});
    reconcile();
}

void FloatingLauncherController::recallAllCards() { emit recallAllCardsRequested(); }
void FloatingLauncherController::setMenuOpen(bool opened) { m_menuOpen = opened; scheduleReconcile(); }
void FloatingLauncherController::pointerChanged() { scheduleReconcile(); }
void FloatingLauncherController::openSettings() { collapse(); emit settingsRequested(); }
void FloatingLauncherController::openPalette() { emit paletteRequested(); }
void FloatingLauncherController::showMainWindow() { emit showMainWindowRequested(); }
void FloatingLauncherController::hideFloatingLauncher() { m_settings->saveFloatingLauncherEnabled(false); }

void FloatingLauncherController::beginDrag() {
    if (!m_drawer) collapse();
    m_dragOffset = m_notch ? QCursor::pos().y() - m_notch->y() - m_tipOffset : 0;
    m_dragging = true;
    emit stateChanged();
}

void FloatingLauncherController::updateDrag() {
    if (!m_dragging || !m_screen) return;
    if (auto *screen = QGuiApplication::screenAt(QCursor::pos()); screen && screen != m_screen) {
        m_screen = screen;
        reposition();
    }
    dragTo(QCursor::pos().y() - m_dragOffset);
}

void FloatingLauncherController::dragTo(int globalY) {
    if (!m_dragging || !m_screen) return;
    const QRect first = computeGeometry(0).first, last = computeGeometry(1).first;
    if (first.isEmpty() || last.isEmpty()) return;
    const qreal ratio = qBound(0.0, (globalY - first.y()) / qreal(qMax(1, last.y() - first.y())), 1.0);
    if (m_ratio != ratio) { m_ratio = ratio; reposition(); }
}

void FloatingLauncherController::persistPosition() {
    if (!m_screen) return;
    const auto result = m_bridge->invoke(QStringLiteral("get_config"));
    if (!result.ok) return;
    auto config = result.object();
    auto launcher = config.value(QStringLiteral("floating_launcher")).toObject();
    m_screenName = m_screen->name();
    launcher.insert(QStringLiteral("position"), QJsonObject{
        {QStringLiteral("screen"), m_screenName}, {QStringLiteral("vertical_ratio"), m_ratio}});
    config.insert(QStringLiteral("floating_launcher"), launcher);
    const auto saved = m_bridge->invoke(QStringLiteral("save_config"), {{QStringLiteral("config"), config}});
    if (!saved.ok) m_settings->setStatus(saved.errorMessage);
}

void FloatingLauncherController::endDrag() {
    if (!m_dragging) return;
    updateDrag();
    m_dragging = false;
    persistPosition();
    emit stateChanged();
    scheduleReconcile();
}

void FloatingLauncherController::launchTool(const QString &toolId) {
    if (m_stopped || !m_app->isCustomScript(toolId)) return;
    emit m_app->recentToolDialogRequested(toolId);
}

bool FloatingLauncherController::isCardOpen(const QString &toolId) const { return m_openCards.contains(toolId); }
void FloatingLauncherController::setCardOpen(const QString &toolId, bool opened) {
    if (toolId.isEmpty() || m_stopped) return;
    if (opened == isCardOpen(toolId)) return;
    mutate(opened ? QStringLiteral("launcher_open_card") : QStringLiteral("launcher_close_card"),
        {{QStringLiteral("tool_id"), toolId}});
}

void FloatingLauncherController::shutdown() {
    if (m_stopped) return;
    // Collapse transient state without disabling the persisted launcher.
    collapse();
    m_stopped = true;
    m_visible = m_expanded = false;
    m_reconcileTimer.stop();
    m_toolsTimer.stop();
    if (auto *gui = qGuiApp) gui->removeEventFilter(this);
    emit stateChanged();
    if (m_panel) m_panel->hide();
    if (m_notch && m_notch != m_panel) m_notch->hide();
}
