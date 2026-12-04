#pragma once
#include <QAbstractListModel>
#include <QSet>
#include <QVariant>

class ToolListModel : public QAbstractListModel {
    Q_OBJECT
    Q_PROPERTY(int count READ count NOTIFY countChanged)
    Q_PROPERTY(int totalCount READ totalCount NOTIFY countChanged)
    Q_PROPERTY(QString selectedToolId READ selectedToolId NOTIFY selectedToolIdChanged)
public:
    enum Role { IdRole = Qt::UserRole + 1, TitleRole, DescriptionRole, IconRole,
                SelectedRole, KindRole, RunningRole, TagsRole };
    explicit ToolListModel(QObject *parent = nullptr);
    int rowCount(const QModelIndex &parent = {}) const override;
    QVariant data(const QModelIndex &index, int role) const override;
    QHash<int, QByteArray> roleNames() const override;
    int count() const { return rowCount(); }
    int totalCount() const { return static_cast<int>(m_tools.size()); }
    QString selectedToolId() const { return m_selected; }
    void setTools(const QVariantList &tools);
    void setSelectedToolId(const QString &id);
    void setRunningToolIds(const QSet<QString> &ids);
    void setVisibleTools(const QVariantList &tools);
    void setExcludedIds(const QSet<QString> &ids);
    Q_INVOKABLE int indexOfTool(const QString &id, const QString &kind = QStringLiteral("all")) const;
    Q_INVOKABLE int countForKind(const QString &kind) const;
    Q_INVOKABLE QString lastToolId(const QString &kind) const;
    Q_INVOKABLE int insertionIndex(const QString &id) const;
    Q_INVOKABLE void select(const QString &id) { setSelectedToolId(id); }
    Q_INVOKABLE QString adjacentToolId(int direction, const QString &kind) const;
signals:
    void countChanged();
    void selectedToolIdChanged();
private:
    void rebuild();
    QVariantList m_tools, m_filtered, m_visible;
    QSet<QString> m_running, m_excluded;
    QString m_selected;
};

