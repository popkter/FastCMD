#pragma once

#include <QObject>
#include <QPointer>
#include <QRectF>
#include <QScreen>
#include <QSize>
#include <QStringList>
#include <QTimer>
#include <QVariantList>
#include <QWindow>
#include <QJsonObject>
#include <QPair>

class RustBridge;
class AppController;
class SettingsController;
class ToolListModel;

// Floating edge launcher. Two visible styles remain: the compact "panel"
// notch, whose only interaction is toggling the command palette, and the
// classic "card" edge drawer with expand/collapse, drag, pin and open cards.
class FloatingLauncherController : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool visible READ visible NOTIFY stateChanged)
    Q_PROPERTY(bool expanded READ expanded NOTIFY stateChanged)
    Q_PROPERTY(bool pinned READ pinned NOTIFY stateChanged)
    Q_PROPERTY(bool dragging READ dragging NOTIFY stateChanged)
    Q_PROPERTY(QString style READ style NOTIFY stateChanged)
    Q_PROPERTY(QObject *toolsModel READ toolsModel CONSTANT)
    Q_PROPERTY(QStringList openCardIds READ openCardIds NOTIFY cardsChanged)
    Q_PROPERTY(int openCardCount READ openCardCount NOTIFY cardsChanged)
    Q_PROPERTY(int runningScriptCount READ runningScriptCount NOTIFY runningScriptCountChanged)
    Q_PROPERTY(int drawerTipOffset READ drawerTipOffset NOTIFY drawerGeometryChanged)
    Q_PROPERTY(QString toolSortMode READ toolSortMode NOTIFY toolSortModeChanged)
    Q_PROPERTY(QString toolSortModeLabel READ toolSortModeLabel NOTIFY toolSortModeChanged)

public:
    explicit FloatingLauncherController(RustBridge *bridge, AppController *appController,
                                        SettingsController *settingsController, QObject *parent = nullptr);
    ~FloatingLauncherController() override;
    void setMainWindow(QWindow *window);
    bool visible() const { return m_visible; }
    bool expanded() const { return m_expanded; }
    bool pinned() const { return m_pinned; }
    bool dragging() const { return m_dragging; }
    QString style() const { return m_style; }
    QObject *toolsModel() const;
    QStringList openCardIds() const { return m_openCards; }
    int openCardCount() const { return static_cast<int>(m_openCards.size()); }
    int runningScriptCount() const { return m_runningScriptCount; }
    int drawerTipOffset() const { return m_tipOffset; }
    QString toolSortMode() const;
    QString toolSortModeLabel() const;

    Q_INVOKABLE void toggleExpanded();
    Q_INVOKABLE void collapse();
    Q_INVOKABLE void togglePinned();
    Q_INVOKABLE void recallAllCards();
    Q_INVOKABLE void setMenuOpen(bool opened);
    Q_INVOKABLE void pointerChanged();
    Q_INVOKABLE void beginDrag();
    Q_INVOKABLE void updateDrag();
    Q_INVOKABLE void dragTo(int globalY);
    Q_INVOKABLE void endDrag();
    Q_INVOKABLE void openSettings();
    Q_INVOKABLE void setDrawerProgress(qreal progress);
    Q_INVOKABLE void setDrawerAnimating(bool animating);
    Q_INVOKABLE void attachWindows(QObject *notch, QObject *panel, int width, int height, int panelWidth, int panelHeight);
    Q_INVOKABLE void attachDrawerWindow(QObject *window, int tipWidth, int tipHeight, int panelWidth, int panelHeight);
    Q_INVOKABLE void launchTool(const QString &toolId);
    Q_INVOKABLE bool isCardOpen(const QString &toolId) const;
    Q_INVOKABLE void setCardOpen(const QString &toolId, bool opened);
    // Global hotkey entry: expands or collapses the card edge drawer with
    // Win32 foreground activation and previous-focus restoration.
    Q_INVOKABLE void toggleFromGlobal();
    Q_INVOKABLE void reposition();
    bool isMainWindowActive() const { return mainWindowActive(); }
    // Panel style interactions: the notch only toggles the command palette.
    Q_INVOKABLE void openPalette();
    Q_INVOKABLE void showMainWindow();
    Q_INVOKABLE void hideFloatingLauncher();
    Q_INVOKABLE bool setToolSortMode(const QString &mode);
    Q_INVOKABLE void setToolSearchQuery(const QString &query);
    Q_INVOKABLE void refreshTools();
    Q_INVOKABLE void reconcile();
    Q_INVOKABLE void shutdown();

signals:
    void stateChanged();
    void settingsRequested();
    void toolSortModeChanged();
    void drawerGeometryChanged();
    void cardsChanged();
    void recallAllCardsRequested();
    void paletteRequested();
    void showMainWindowRequested();
    void searchFocusRequested();
    void runningScriptCountChanged();

protected:
    bool eventFilter(QObject *watched, QEvent *event) override;

private:
    void scheduleReconcile();
    void syncSettings();
    void refreshState();
    bool mutate(const QString &method, const QJsonObject &args);
    void filterTools();
    void restorePreviousForeground();
    void observeScreen(QScreen *screen);
    QPair<QRect, QRect> computeGeometry(qreal ratio) const;
    void persistPosition();
    bool isLauncherWindow(QWindow *window) const;
    bool mainWindowActive() const;
    bool ordinaryWindowActive() const;
    QWindow *foregroundWindow() const;

    RustBridge *m_bridge;
    AppController *m_app;
    SettingsController *m_settings;
    ToolListModel *m_model;
    QPointer<QWindow> m_main, m_notch, m_panel;
    QPointer<QScreen> m_screen;
    QTimer m_reconcileTimer, m_toolsTimer, m_hotkeyGuardTimer;
    QString m_style = QStringLiteral("panel");
    QString m_screenName, m_query;
    QStringList m_openCards;
    QVariantList m_tools;
    QRect m_closedGeometry, m_panelGeometry;
    QSize m_notchSize{44, 108}, m_panelSize{360, 480};
    qreal m_ratio = .5, m_drawerProgress = 0;
    int m_tipOffset = 0, m_dragOffset = 0;
    int m_runningScriptCount = 0;
    bool m_enabled = false, m_visible = false, m_expanded = false, m_pinned = false;
    bool m_dragging = false, m_menuOpen = false, m_drawer = false;
    bool m_animating = false, m_stopped = false, m_hotkeyActivating = false;
    // Set when the global hotkey expanded the drawer over an active main
    // window: collapsing then re-activates the main window instead of a
    // foreign previous-foreground window.
    bool m_returnToMain = false;
    quintptr m_previousForeground = 0;
};
