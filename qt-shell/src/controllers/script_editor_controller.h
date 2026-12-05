#pragma once

#include <QFileSystemWatcher>
#include <QHash>
#include <QObject>
#include <QPointer>
#include <QQuickTextDocument>
#include <QString>
#include <QTimer>

class ScriptSyntaxHighlighter;
class QTextDocument;

class ScriptEditorController : public QObject {
    Q_OBJECT
    Q_PROPERTY(bool externalEditActive READ externalEditActive NOTIFY externalEditStateChanged)
    Q_PROPERTY(QString externalEditPath READ externalEditPath NOTIFY externalEditStateChanged)
    Q_PROPERTY(QString externalEditStatus READ externalEditStatus NOTIFY externalEditStateChanged)

public:
    explicit ScriptEditorController(QObject *parent = nullptr);
    ~ScriptEditorController() override;

    bool externalEditActive() const { return !m_externalEditPath.isEmpty(); }
    QString externalEditPath() const { return m_externalEditPath; }
    QString externalEditStatus() const { return m_externalEditStatus; }

    Q_INVOKABLE void attachHighlighter(QQuickTextDocument *doc, const QString &language, bool darkTheme);
    Q_INVOKABLE void updateHighlighter(QQuickTextDocument *doc, const QString &language, bool darkTheme);
    Q_INVOKABLE void detachHighlighter(QQuickTextDocument *doc);
    Q_INVOKABLE bool openInExternalEditor(const QString &content, const QString &language,
                                          const QString &titleHint = QString());
    Q_INVOKABLE void stopExternalEdit();

    void attachToTextDocument(QTextDocument *doc, const QString &language, bool darkTheme);
    void updateTextDocument(QTextDocument *doc, const QString &language, bool darkTheme);
    void detachTextDocument(QTextDocument *doc);
    void setLaunchExternalProcessEnabled(bool enabled) { m_launchExternalProcessEnabled = enabled; }

signals:
    void externalContentUpdated(const QString &content);
    void externalEditStateChanged();

private:
    void scheduleReload();
    void restoreFileWatch();
    void reloadExternalContent();

    QHash<QTextDocument *, QPointer<ScriptSyntaxHighlighter>> m_highlighters;
    QFileSystemWatcher m_watcher;
    QTimer m_reloadTimer;
    QString m_externalEditPath;
    QString m_externalEditStatus;
    QString m_lastSyncedContent;
    bool m_launchExternalProcessEnabled = true;
};
