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
      m_model(new ToolListModel(this)), m_searchModel(new ToolListModel(this)) {
    const auto config = bridge->invoke(QStringLiteral("get_config")).object()
        .value(QStringLiteral("floating_launcher")).toObject();
    const auto position = config.value(QStringLiteral("position")).toObject();
    m_screenName = position.value(QStringLiteral("screen")).toString();
    m_ratio = qBound(0.0, position.value(QStringLiteral("vertical_ratio")).toDouble(.5), 1.0);
    m_dockScreenName = config.value(QStringLiteral("dock_screen")).toString();
    refreshState();
    syncSettings();

    m_reconcileTimer.setSingleShot(true);
    m_toolsTimer.setSingleShot(true);
    connect(&m_reconcileTimer, &QTimer::timeout, this, &FloatingLauncherController::reconcile);
    connect(&m_toolsTimer, &QTimer::timeout, this, &FloatingLauncherController::refreshTools);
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
    connect(m_app, &AppController::runningChanged, this, [this] { if (!m_stopped) m_toolsTimer.start(0); });
    connect(m_app, &AppController::toolSortModeChanged, this, [this] {
        emit toolSortModeChanged();
        if (!m_stopped) m_toolsTimer.start(0);
    });
    connect(bridge, &RustBridge::appEventReceived, this, [this](const QString &event, const QJsonValue &) {
        if (m_stopped) return;
        if (event == QStringLiteral("launcher_state_changed")) {
            refreshState();
            scheduleReconcile();
        } else if (event == QStringLiteral("execution_state_changed")) m_toolsTimer.start(0);
    });
    refreshTools();
}

FloatingLauncherController::~FloatingLauncherController() { shutdown(); }

QObject *FloatingLauncherController::toolsModel() const { return m_model; }
QObject *FloatingLauncherController::searchResultsModel() const { return m_searchModel; }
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
    m_style = state.value(QStringLiteral("style")).toString(QStringLiteral("default"));
    const auto returning = ids(state.value(QStringLiteral("returning_cards")));
    auto opened = ids(state.value(QStringLiteral("open_cards")));
    // QML still treats a returning card as open until its animation finishes.
    for (const auto &id : returning) if (!opened.contains(id)) opened.append(id);
    opened.sort();
    if (opened != m_openCards || returning != m_returningCards) {
        m_openCards = opened;
        m_returningCards = returning;
        emit cardsChanged();
    }
    if (oldStyle != m_style) {
        if (!m_stopped) m_toolsTimer.start(0);
        reposition();
    }
    if (oldExpanded != m_expanded || oldPinned != m_pinned || oldEnabled != m_enabled || oldStyle != m_style)
        emit stateChanged();
}

void FloatingLauncherController::refreshTools() {
    if (m_stopped) return;
    const auto tools = m_bridge->invoke(QStringLiteral("list_tools"),
        {{QStringLiteral("section"), QStringLiteral("custom")}, {QStringLiteral("mode"), toolSortMode()}});
    if (!tools.ok) return;
    const auto running = m_bridge->invoke(QStringLiteral("running_tools"));
    QSet<QString> runningIds;
    for (const auto &id : ids(running.value)) runningIds.insert(id);
    m_tools = tools.array().toVariantList();
    if (m_style != QStringLiteral("zio")) {
        std::stable_partition(m_tools.begin(), m_tools.end(),
            [&runningIds](const QVariant &v) { return runningIds.contains(toolId(v)); });
    }
    m_model->setTools(m_tools);
    m_searchModel->setTools(m_tools);
    m_model->setRunningToolIds(runningIds);
    m_searchModel->setRunningToolIds(runningIds);
    filterTools();
    reposition();
}

void FloatingLauncherController::filterTools() {
    QVariantList filtered;
    for (const auto &value : m_tools) {
        const auto tool = value.toMap();
        if (m_query.trimmed().isEmpty() ||
            tool.value(QStringLiteral("title")).toString().contains(m_query, Qt::CaseInsensitive) ||
            tool.value(QStringLiteral("description")).toString().contains(m_query, Qt::CaseInsensitive) ||
            tool.value(QStringLiteral("tags")).toStringList().join(QLatin1Char(' ')).contains(m_query, Qt::CaseInsensitive))
            filtered.append(value);
    }
    m_searchModel->setVisibleTools(filtered);
    m_model->setVisibleTools(m_style == QStringLiteral("decade") ? m_tools : filtered);
}

void FloatingLauncherController::setToolSearchQuery(const QString &query) {
    if (m_query == query) return;
    m_query = query;
    filterTools();
    reposition();
}

void FloatingLauncherController::setMainWindow(QWindow *window) {
    m_main = window;
    if (m_screenName.isEmpty() && (!m_dock || m_dockScreenName.isEmpty()) && window) m_screen = window->screen();
    reposition();
    scheduleReconcile();
}

void FloatingLauncherController::attachWindows(QObject *notch, QObject *panel,
        int width, int height, int panelWidth, int panelHeight) {
    m_dock = m_drawer = false;
    m_notch = qobject_cast<QWindow *>(notch);
    m_panel = qobject_cast<QWindow *>(panel);
    m_notchSize = QSize(width, height);
    m_panelSize = QSize(panelWidth, panelHeight);
    reposition();
}

void FloatingLauncherController::attachDrawerWindow(QObject *window, int tipWidth, int tipHeight, int panelWidth, int panelHeight) {
    if (m_dock) { m_animating = false; m_screen.clear(); }
    m_dock = false;
    m_drawer = true;
    m_notch = m_panel = qobject_cast<QWindow *>(window);
    m_notchSize = QSize(tipWidth, tipHeight);
    m_panelSize = QSize(panelWidth, panelHeight);
    reposition();
}

void FloatingLauncherController::attachDockWindow(QObject *window, int width, int height) {
    if (!m_dock) m_screen = screenNamed(m_dockScreenName.isEmpty() ? m_screenName : m_dockScreenName);
    m_dock = true;
    m_drawer = m_animating = false;
    m_notch = m_panel = qobject_cast<QWindow *>(window);
    m_panelSize = QSize(width, height);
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
        {QStringLiteral("closed"), sizeJson(m_dock ? QSize(48, 48) : m_notchSize)},
        {QStringLiteral("expanded"), sizeJson(m_panelSize)}, {QStringLiteral("ratio"), ratio}
    });
    const auto array = result.array();
    if (!result.ok || array.size() != 2) return {};
    return {fromJson(array.at(0)), fromJson(array.at(1))};
}

void FloatingLauncherController::reposition() {
    if (m_stopped || !m_notch || !m_panel) return;
    if (!m_screen) {
        m_screen = screenNamed(m_dock && !m_dockScreenName.isEmpty() ? m_dockScreenName : m_screenName);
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
    if (m_dock) {
        const int diameter = qMin(48, qMin(panel.width(), panel.height()));
        mask = QRegion(QRect((panel.width() - diameter) / 2, panel.height() - diameter, diameter, diameter), QRegion::Ellipse);
        if (m_drawerProgress > 0 || m_animating) {
            const int cardWidth = qMin(qMax(88, (panel.width() - 68) / 84 * 84 + 4),
                qMax(88, m_model->count() * 84 + 4));
            mask |= QRegion(QRect((panel.width() - cardWidth) / 2, 0, cardWidth, 126));
            mask |= QRegion(QRect(0, 132, panel.width(), 40));
        }
    } else if (m_drawer && m_style == QStringLiteral("decade")) {
        geometry = panel.united(closed);
        mask = QRegion(closed.translated(-geometry.topLeft()));
        if (m_drawerProgress > 0 || m_animating) mask |= QRegion(panel.translated(-geometry.topLeft()));
        tip = closed.y() - geometry.y();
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
    if (m_drawer || m_dock) {
        if (m_panel->mask() != mask) m_panel->setMask(mask);
    }
    if (tip != m_tipOffset) {
        m_tipOffset = tip;
        emit drawerGeometryChanged();
    }
    if (m_dock && (m_lastDockScreen != m_screen->name() || m_lastDockArea != m_screen->availableGeometry())) {
        m_lastDockScreen = m_screen->name();
        m_lastDockArea = m_screen->availableGeometry();
        emit dockScreenChanged();
    }
}

void FloatingLauncherController::setDrawerProgress(qreal progress) {
    const qreal bounded = qBound(0.0, progress, 1.0);
    if (m_drawerProgress == bounded) return;
    m_drawerProgress = bounded;
    // Stable backing surface while QML animates; Dock updates only at endpoints.
    if (!m_animating && (m_drawer || (m_dock && (bounded == 0 || bounded == 1)))) reposition();
    else if (m_dock && bounded > 0 && m_panel && m_panel->mask().boundingRect().height() <= 48) reposition();
}

void FloatingLauncherController::setDrawerAnimating(bool animating) {
    if (m_animating == animating) return;
    m_animating = animating;
    reposition();
}

QRectF FloatingLauncherController::dockLaunchOrigin() const {
    if (!m_panel || !m_dock) return {};
    const QRect geometry = m_panel->geometry();
    return QRectF(geometry.center().x() - 36, geometry.top() + 20, 72, 104);
}

QRectF FloatingLauncherController::collapsedCardOrigin() const {
    if (!m_panel) return {};
    if (m_dock) {
        const QRect geometry = m_panel->geometry();
        return QRectF(geometry.center().x() - 24, geometry.bottom() + 1 - 48, 48, 48);
    }
    return QRectF(m_closedGeometry);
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

void FloatingLauncherController::synchronizeFocus() {
#ifdef Q_OS_WIN
    const quintptr handle = reinterpret_cast<quintptr>(GetForegroundWindow());
#else
    const quintptr handle = reinterpret_cast<quintptr>(QGuiApplication::focusWindow());
#endif
    if (handle == m_foreground) return;
    auto *window = foregroundWindow();
    const bool handoff = window && window->objectName() == QStringLiteral("recentToolWindow")
        && window->property("floatingActivationToken").toInt() == m_token
        && window->property("floatingFocusHandoff").toBool();
    if (handoff) window->setProperty("floatingFocusHandoff", false);
    else {
        ++m_token;
        m_browsingCards = false;
    }
    m_foreground = handle;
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

void FloatingLauncherController::reconcile() {
    if (m_stopped) return;
    synchronizeFocus();
    auto *foreground = foregroundWindow();
    const bool browsing = m_browsingCards && foreground &&
        foreground->objectName() == QStringLiteral("recentToolWindow");
    const bool next = m_enabled && m_main && !mainWindowActive();
    if (m_expanded && (!next || (!m_pinned && !m_dragging && !m_menuOpen && ordinaryWindowActive() && !browsing)))
        collapse();
    if (next != m_visible) {
        m_visible = next;
        if (next) reposition();
        else { m_menuOpen = false; m_browsingCards = false; }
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
    if (m_expanded) { collapse(); return; }
    reposition();
    if (m_panel) m_panel->requestActivate();
    mutate(QStringLiteral("launcher_set_expanded"), {{QStringLiteral("expanded"), true}});
}

void FloatingLauncherController::collapse() {
    m_browsingCards = m_menuOpen = false;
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
    if (!m_dock) dragTo(QCursor::pos().y() - m_dragOffset);
}

void FloatingLauncherController::dragTo(int globalY) {
    if (!m_dragging || !m_screen || m_dock) return;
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
    if (m_dock) {
        m_dockScreenName = m_screen->name();
        launcher.insert(QStringLiteral("dock_screen"), m_dockScreenName);
    } else {
        m_screenName = m_screen->name();
        launcher.insert(QStringLiteral("position"), QJsonObject{
            {QStringLiteral("screen"), m_screenName}, {QStringLiteral("vertical_ratio"), m_ratio}});
    }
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

void FloatingLauncherController::launchToolFrom(const QString &toolId, const QRectF &source) {
    m_originTool = toolId;
    m_origin = source;
    launchTool(toolId);
    m_originTool.clear();
    m_origin = QRectF();
}

void FloatingLauncherController::launchTool(const QString &toolId) {
    if (m_stopped || !m_app->isCustomScript(toolId)) return;
    synchronizeFocus();
    if (m_expanded) m_browsingCards = true;
    m_requestingTool = toolId;
    emit m_app->recentToolDialogRequested(toolId);
    m_requestingTool.clear();
}

QRectF FloatingLauncherController::cardLaunchOrigin(const QString &toolId) const {
    return toolId == m_originTool ? m_origin : QRectF();
}
int FloatingLauncherController::cardLaunchToken(const QString &toolId) const {
    return !m_requestingTool.isEmpty() && toolId == m_requestingTool ? m_token : -1;
}
bool FloatingLauncherController::canActivateCard(int token) {
    synchronizeFocus();
    return token < 0 || token == m_token;
}
bool FloatingLauncherController::isCardOpen(const QString &toolId) const { return m_openCards.contains(toolId); }
void FloatingLauncherController::setCardOpen(const QString &toolId, bool opened) {
    if (toolId.isEmpty() || m_stopped) return;
    if (opened && isCardOpen(toolId) && !m_returningCards.contains(toolId)) return;
    if (!opened && !isCardOpen(toolId)) return;
    mutate(opened ? QStringLiteral("launcher_open_card") : QStringLiteral("launcher_close_card"),
        {{QStringLiteral("tool_id"), toolId}});
}

bool FloatingLauncherController::beginCardReturn(const QString &toolId) {
    if (!m_visible || (m_style != QStringLiteral("decade") && m_style != QStringLiteral("zio")) ||
        !isCardOpen(toolId) || m_returningCards.contains(toolId)) return false;
    return mutate(QStringLiteral("launcher_return_card"), {{QStringLiteral("tool_id"), toolId}});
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


