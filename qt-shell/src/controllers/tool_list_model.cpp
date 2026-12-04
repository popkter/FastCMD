#include "tool_list_model.h"

namespace {
QString idOf(const QVariant &v) { return v.toMap().value(QStringLiteral("id")).toString(); }
bool matches(const QVariant &v, const QString &kind) {
    return kind == QStringLiteral("all") ||
        v.toMap().value(QStringLiteral("executor")).toMap().value(QStringLiteral("kind")).toString() == kind;
}
}
ToolListModel::ToolListModel(QObject *parent) : QAbstractListModel(parent) {}
int ToolListModel::rowCount(const QModelIndex &parent) const {
    return parent.isValid() ? 0 : static_cast<int>(m_visible.size());
}
QHash<int, QByteArray> ToolListModel::roleNames() const {
    return {{IdRole,"toolId"},{TitleRole,"title"},{DescriptionRole,"description"},
        {IconRole,"iconName"},{SelectedRole,"selected"},{KindRole,"executorKind"},
        {RunningRole,"running"},{TagsRole,"tags"}};
}
QVariant ToolListModel::data(const QModelIndex &index, int role) const {
    if (!index.isValid() || index.row() < 0 || index.row() >= count()) return {};
    const auto t = m_visible.at(index.row()).toMap();
    const auto id = t.value(QStringLiteral("id")).toString();
    switch (role) {
    case IdRole: return id;
    case Qt::DisplayRole: case TitleRole: return t.value(QStringLiteral("title"));
    case DescriptionRole: return t.value(QStringLiteral("description"));
    case IconRole: return t.value(QStringLiteral("presentation")).toMap().value(QStringLiteral("icon"), QStringLiteral("terminal"));
    case SelectedRole: return id == m_selected;
    case KindRole: return t.value(QStringLiteral("executor")).toMap().value(QStringLiteral("kind"));
    case RunningRole: return m_running.contains(id);
    case TagsRole: return t.value(QStringLiteral("tags"));
    default: return {};
    }
}
void ToolListModel::setTools(const QVariantList &tools) {
    const bool totalChanged = m_tools.size() != tools.size();
    m_tools = tools; m_filtered = tools; rebuild();
    if (totalChanged) emit countChanged();
}
void ToolListModel::setVisibleTools(const QVariantList &tools) { m_filtered = tools; rebuild(); }
void ToolListModel::setExcludedIds(const QSet<QString> &ids) {
    if (ids == m_excluded) return;
    m_excluded = ids; rebuild();
}
void ToolListModel::rebuild() {
    QVariantList next;
    for (const auto &v : m_filtered) if (!m_excluded.contains(idOf(v))) next.append(v);
    if (next == m_visible) return;
    QHash<QString,int> newRows;
    for (qsizetype i=0;i<next.size();++i) newRows.insert(idOf(next.at(i)),static_cast<int>(i));
    bool sameMembership=next.size()==m_visible.size();
    bool reordered=false;
    for (int row=0;row<count() && sameMembership;++row) {
        const auto id=idOf(m_visible.at(row));
        sameMembership=newRows.contains(id);
        reordered=reordered || newRows.value(id,-1)!=row;
    }
    if (!sameMembership) {
        beginResetModel(); m_visible=next; endResetModel(); emit countChanged(); return;
    }
    const auto previous=m_visible;
    if (reordered) {
        emit layoutAboutToBeChanged();
        const auto oldIndexes=persistentIndexList();
        QModelIndexList newIndexes;
        for (const auto &entry:oldIndexes) newIndexes.append(index(newRows.value(idOf(previous.at(entry.row())))));
        m_visible=next;
        changePersistentIndexList(oldIndexes,newIndexes);
        emit layoutChanged();
    } else m_visible=next;
    QHash<QString,QVariant> prior;
    for (const auto &entry:previous) prior.insert(idOf(entry),entry);
    for (int row=0;row<count();++row) {
        const auto &entry=m_visible.at(row);
        if (prior.value(idOf(entry))!=entry) emit dataChanged(index(row),index(row));
    }
    emit countChanged();
}
void ToolListModel::setSelectedToolId(const QString &id) {
    if (id == m_selected) return;
    const int previous = indexOfTool(m_selected);
    m_selected = id;
    const int current = indexOfTool(id);
    if (previous >= 0) emit dataChanged(index(previous), index(previous), {SelectedRole});
    if (current >= 0) emit dataChanged(index(current), index(current), {SelectedRole});
    emit selectedToolIdChanged();
}
void ToolListModel::setRunningToolIds(const QSet<QString> &ids) {
    const auto old = m_running; m_running = ids;
    for (int i = 0; i < count(); ++i) {
        const auto id = idOf(m_visible.at(i));
        if (old.contains(id) != ids.contains(id)) emit dataChanged(index(i),index(i),{RunningRole});
    }
}
int ToolListModel::indexOfTool(const QString &id, const QString &kind) const {
    for (int i = 0; i < count(); ++i)
        if (idOf(m_visible.at(i)) == id && matches(m_visible.at(i),kind)) return i;
    return -1;
}
int ToolListModel::countForKind(const QString &kind) const {
    int n = 0; for (const auto &v : m_visible) if (matches(v,kind)) ++n; return n;
}
QString ToolListModel::lastToolId(const QString &kind) const {
    for (int i = count()-1; i >= 0; --i) if (matches(m_visible.at(i),kind)) return idOf(m_visible.at(i));
    return {};
}
int ToolListModel::insertionIndex(const QString &id) const {
    int n = 0;
    for (const auto &v : m_tools) {
        if (idOf(v) == id) return n;
        if (indexOfTool(idOf(v)) >= 0) ++n;
    }
    return n;
}
QString ToolListModel::adjacentToolId(int direction, const QString &kind) const {
    QStringList ids;
    for (const auto &v : m_visible) if (matches(v,kind)) ids.append(idOf(v));
    if (ids.isEmpty()) return {};
    const qsizetype i = ids.indexOf(m_selected);
    if (i < 0) return direction > 0 ? ids.first() : ids.last();
    return ids.at(qBound(qsizetype(0), i + (direction > 0 ? 1 : -1), ids.size()-1));
}


