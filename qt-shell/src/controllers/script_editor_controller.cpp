#include "script_editor_controller.h"

#include <QDesktopServices>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QFont>
#include <QProcess>
#include <QRegularExpression>
#include <QSaveFile>
#include <QStandardPaths>
#include <QSyntaxHighlighter>
#include <QTextDocument>
#include <QUrl>
#include <QUuid>

namespace {
QString normalizedLanguage(const QString &language) {
    return language.trimmed().toLower();
}

QTextCharFormat colored(const char *color, bool bold = false) {
    QTextCharFormat format;
    format.setForeground(QColor(QString::fromLatin1(color)));
    if (bold) format.setFontWeight(QFont::Bold);
    return format;
}

struct Palette {
    QTextCharFormat comment, string, keyword, variable, number, declaration, placeholder, kind, error;

    explicit Palette(bool dark) {
        comment = colored(dark ? "#98B49A" : "#54704C");
        comment.setFontItalic(true);
        string = colored(dark ? "#E9BC83" : "#986019");
        keyword = colored(dark ? "#A5B9FF" : "#304CB4", true);
        variable = colored(dark ? "#76D9E5" : "#007783");
        number = colored(dark ? "#F0A776" : "#AC4615");
        declaration = colored(dark ? "#F0A3ED" : "#94278E", true);
        placeholder = colored(dark ? "#8CE8CB" : "#00694F", true);
        placeholder.setBackground(dark ? QColor(69, 197, 161, 35) : QColor(0, 139, 105, 25));
        kind = placeholder;
        kind.setForeground(QColor(dark ? "#DBB2FF" : "#7942A6"));
        error = colored(dark ? "#FF858B" : "#BC2433");
        error.setUnderlineColor(error.foreground().color());
        error.setUnderlineStyle(QTextCharFormat::WaveUnderline);
    }
};

QString extensionForLanguage(const QString &language) {
    const auto normalized = normalizedLanguage(language);
    if (normalized == "powershell") return QStringLiteral(".ps1");
    if (normalized == "python") return QStringLiteral(".py");
    if (normalized == "bash") return QStringLiteral(".sh");
    if (normalized == "batch") return QStringLiteral(".bat");
    return QStringLiteral(".txt");
}

bool launchEditor(const QString &path) {
    const QString code = QStandardPaths::findExecutable(QStringLiteral("code"));
    const QStringList arguments{QStringLiteral("--reuse-window"), path};
#ifdef Q_OS_WIN
    const QString local = qEnvironmentVariable("LOCALAPPDATA");
    QStringList candidates{code, QStringLiteral("C:/Program Files/Microsoft VS Code/Code.exe")};
    if (!local.isEmpty())
        candidates.prepend(QDir(local).filePath(QStringLiteral("Programs/Microsoft VS Code/Code.exe")));
    for (const auto &candidate : candidates) {
        if (candidate.endsWith(QStringLiteral(".exe"), Qt::CaseInsensitive)
            && QFileInfo(candidate).isFile() && QProcess::startDetached(candidate, arguments))
            return true;
    }
#else
    if (!code.isEmpty() && QProcess::startDetached(code, arguments)) return true;
#endif
    if (QDesktopServices::openUrl(QUrl::fromLocalFile(path))) return true;
#ifdef Q_OS_WIN
    return QProcess::startDetached(QStringLiteral("notepad.exe"), {path});
#else
    return false;
#endif
}
}

class ScriptSyntaxHighlighter : public QSyntaxHighlighter {
public:
    explicit ScriptSyntaxHighlighter(QTextDocument *doc)
        : QSyntaxHighlighter(doc), m_palette(false) {}

    void update(const QString &language, bool darkTheme) {
        const QString normalized = normalizedLanguage(language);
        if (m_initialized && m_language == normalized && m_darkTheme == darkTheme) return;
        m_initialized = true;
        m_language = normalized;
        m_darkTheme = darkTheme;
        m_palette = Palette(darkTheme);
        buildRules();
        rehighlight();
    }

protected:
    void highlightBlock(const QString &text) override {
        for (const auto &rule : m_rules) {
            auto matches = rule.pattern.globalMatch(text);
            while (matches.hasNext()) {
                const auto match = matches.next();
                setFormat(match.capturedStart(), match.capturedLength(), rule.format);
            }
        }
        highlightStringsAndComments(text);
        highlightTemplates(text);
    }

private:
    struct Rule {
        QRegularExpression pattern;
        QTextCharFormat format;
    };

    void buildRules() {
        m_rules.clear();
        const auto add = [this](const char *pattern, const QTextCharFormat &format, bool insensitive = false) {
            m_rules.append({QRegularExpression(QString::fromLatin1(pattern), insensitive
                ? QRegularExpression::CaseInsensitiveOption : QRegularExpression::NoPatternOption), format});
        };
        add(R"(\b(?:0[xX][0-9a-fA-F]+|[0-9]+(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?)\b)", m_palette.number);
        if (m_language == "powershell") {
            add(R"(\b(?:if|else|elseif|switch|foreach|for|while|do|function|param|return|try|catch|finally|throw|break|continue|in|exit|trap|begin|process|end)\b)", m_palette.keyword, true);
            add(R"(\b(?:Get|Set|New|Remove|Add|Clear|Copy|Move|Test|Start|Stop|Restart|Wait|Select|Where|ForEach|Sort|Group|Measure|Out|Write|Read|Format|ConvertTo|ConvertFrom|Import|Export|Invoke|Join|Split|Resolve|Push|Pop)-[A-Za-z][A-Za-z0-9]*\b)", m_palette.keyword, true);
            add(R"(\$[A-Za-z_][A-Za-z0-9_:]*)", m_palette.variable);
            add(R"((?<!\S)-[A-Za-z][A-Za-z0-9_]*)", m_palette.variable);
        } else if (m_language == "python") {
            add(R"(\b(?:def|class|import|from|as|if|elif|else|for|while|try|except|finally|with|return|yield|pass|break|continue|lambda|and|or|not|in|is|None|True|False|async|await|raise|global|nonlocal|assert|del)\b)", m_palette.keyword);
            add(R"(@[A-Za-z_][A-Za-z0-9_.]*)", m_palette.variable);
        } else if (m_language == "bash") {
            add(R"(\b(?:if|then|else|elif|fi|for|do|done|while|until|case|esac|in|function|return|local|export|unset|set|exit|echo|printf|read|shift|source)\b)", m_palette.keyword);
            add(R"(\$[A-Za-z_][A-Za-z0-9_]*|\$[0-9@*?#$-])", m_palette.variable);
            add(R"((?<!\S)--?[A-Za-z][A-Za-z0-9_-]*)", m_palette.variable);
        } else if (m_language == "batch") {
            add(R"(\b(?:echo|set|setlocal|endlocal|if|else|for|in|do|goto|call|exit|pause|cd|pushd|popd|exist|not|defined|errorlevel|equ|neq|lss|leq|gtr|geq)\b)", m_palette.keyword, true);
            add(R"(%%[A-Za-z]|%[^%\r\n]+%|![^!\r\n]+!)", m_palette.variable);
            add(R"(^\s*:[A-Za-z0-9_.-]+)", m_palette.variable);
        }
    }

    void highlightStringsAndComments(const QString &text) {
        const bool batch = m_language == "batch";
        const bool powershell = m_language == "powershell";
        const QChar escape = powershell ? QLatin1Char('`') : QLatin1Char('\\');
        static const QRegularExpression batchComment(QStringLiteral(R"(^\s*@?(?:rem\b|::))"),
            QRegularExpression::CaseInsensitiveOption);
        if (batch && batchComment.match(text).hasMatch()) {
            setFormat(0, text.size(), m_palette.comment);
            return;
        }
        for (qsizetype i = 0; i < text.size();) {
            const QChar ch = text.at(i);
            if (!batch && ch == escape && i + 1 < text.size()) {
                i += 2;
                continue;
            }
            if (!batch && ch == '#' && !(m_language == "bash" && i > 0 && text.at(i - 1) == '$')) {
                setFormat(i, text.size() - i, m_palette.comment);
                break;
            }
            if (ch != '"' && (batch || ch != '\'')) {
                ++i;
                continue;
            }
            const auto start = i++;
            while (i < text.size()) {
                const QChar current = text.at(i++);
                if (!batch && !(m_language == "bash" && ch == '\'') && current == escape && i < text.size()) {
                    ++i;
                } else if (current == ch) {
                    if (powershell && i < text.size() && text.at(i) == ch) {
                        ++i;
                        continue;
                    }
                    break;
                }
            }
            setFormat(start, i - start, m_palette.string);
        }
    }

    void highlightTemplates(const QString &text) {
        static const QRegularExpression declaration(QStringLiteral(R"(^[ \t]*(var|pval)[ \t]+([^\s:=]+)[ \t]*[:=][ \t]*)"),
            QRegularExpression::CaseInsensitiveOption);
        const auto match = declaration.match(text);
        if (match.hasMatch()) {
            setFormat(match.capturedStart(1), match.capturedLength(1), m_palette.declaration);
            setFormat(match.capturedStart(2), match.capturedLength(2), m_palette.variable);
        }

        static const QRegularExpression delimiter(QStringLiteral("[:=]"));
        static const QStringList kinds{"text", "multiline", "integer", "number", "boolean", "choice", "radio", "file", "dir", "secret"};
        qsizetype start = 0;
        while ((start = text.indexOf(QStringLiteral("${"), start)) >= 0) {
            qsizetype end = start + 2;
            int depth = 1;
            bool nested = false;
            for (; end < text.size() && depth > 0; ++end) {
                if (text.at(end) == '{') {
                    ++depth;
                    nested = true;
                } else if (text.at(end) == '}') {
                    --depth;
                }
            }
            bool valid = depth == 0 && !nested;
            qsizetype at = -1;
            qsizetype nameEnd = 0;
            if (valid) {
                const QString inner = text.mid(start + 2, end - start - 3);
                const qsizetype separator = inner.indexOf(delimiter);
                nameEnd = separator < 0 ? inner.size() : separator;
                const QString name = inner.left(nameEnd);
                at = name.indexOf('@');
                const QString id = at < 0 ? name : name.left(at);
                valid = !id.trimmed().isEmpty();
                if (at >= 0) {
                    const QString kind = name.mid(at + 1).trimmed().toLower();
                    valid = valid && kinds.contains(kind);
                    if (kind == "choice" || kind == "radio") {
                        valid = valid && separator >= 0 && inner.at(separator) == ':';
                        if (valid) {
                            const auto options = inner.mid(separator + 1).split('|');
                            for (const auto &option : options) valid = valid && option.contains('=');
                        }
                    }
                }
            }
            setFormat(start, end - start, valid ? m_palette.placeholder : m_palette.error);
            if (valid && at >= 0) setFormat(start + 2 + at, nameEnd - at, m_palette.kind);
            start = end;
        }
    }

    QList<Rule> m_rules;
    QString m_language;
    Palette m_palette;
    bool m_darkTheme = false;
    bool m_initialized = false;
};

ScriptEditorController::ScriptEditorController(QObject *parent) : QObject(parent) {
    m_reloadTimer.setSingleShot(true);
    m_reloadTimer.setInterval(150);
    connect(&m_reloadTimer, &QTimer::timeout, this, &ScriptEditorController::reloadExternalContent);
    connect(&m_watcher, &QFileSystemWatcher::fileChanged, this, &ScriptEditorController::scheduleReload);
    connect(&m_watcher, &QFileSystemWatcher::directoryChanged, this, &ScriptEditorController::scheduleReload);
}

ScriptEditorController::~ScriptEditorController() {
    stopExternalEdit();
    while (!m_highlighters.isEmpty()) detachTextDocument(m_highlighters.constBegin().key());
}

void ScriptEditorController::attachHighlighter(QQuickTextDocument *doc, const QString &language, bool darkTheme) {
    attachToTextDocument(doc ? doc->textDocument() : nullptr, language, darkTheme);
}

void ScriptEditorController::updateHighlighter(QQuickTextDocument *doc, const QString &language, bool darkTheme) {
    attachHighlighter(doc, language, darkTheme);
}

void ScriptEditorController::detachHighlighter(QQuickTextDocument *doc) {
    detachTextDocument(doc ? doc->textDocument() : nullptr);
}

void ScriptEditorController::attachToTextDocument(QTextDocument *doc, const QString &language, bool darkTheme) {
    if (!doc) return;
    auto highlighter = m_highlighters.value(doc);
    if (!highlighter) {
        highlighter = new ScriptSyntaxHighlighter(doc);
        m_highlighters.insert(doc, highlighter);
        connect(highlighter.data(), &QObject::destroyed, this, [this, doc] { m_highlighters.remove(doc); });
    }
    highlighter->update(language, darkTheme);
}

void ScriptEditorController::updateTextDocument(QTextDocument *doc, const QString &language, bool darkTheme) {
    attachToTextDocument(doc, language, darkTheme);
}

void ScriptEditorController::detachTextDocument(QTextDocument *doc) {
    const auto highlighter = m_highlighters.take(doc);
    delete highlighter.data();
}

bool ScriptEditorController::openInExternalEditor(const QString &content, const QString &language, const QString &titleHint) {
    stopExternalEdit();
    const auto fail = [this](const QString &status) {
        stopExternalEdit();
        m_externalEditStatus = status;
        emit externalEditStateChanged();
        return false;
    };
    const QDir directory(QDir(QDir::tempPath()).filePath(QStringLiteral("PopToolsEditor")));
    if (!QDir().mkpath(directory.absolutePath())) return fail(QStringLiteral("无法创建外部编辑器临时目录"));

    QString title = titleHint;
    title.remove(QRegularExpression(QStringLiteral(R"([\\/:*?"<>|\x00-\x1f])")));
    title = title.trimmed().left(40);
    if (title.isEmpty()) title = QStringLiteral("script");
    const QString path = directory.filePath(title + '-' + QUuid::createUuid().toString(QUuid::Id128) + extensionForLanguage(language));
    QSaveFile file(path);
    const QByteArray utf8 = content.toUtf8();
    if (!file.open(QIODevice::WriteOnly) || file.write(utf8) != utf8.size() || !file.commit())
        return fail(QStringLiteral("无法写入外部编辑器临时文件"));

    m_externalEditPath = path;
    m_lastSyncedContent = content;
    if (!m_watcher.addPaths({directory.absolutePath(), path}).isEmpty())
        return fail(QStringLiteral("无法监视外部编辑器临时文件"));
    if (m_launchExternalProcessEnabled && !launchEditor(path))
        return fail(QStringLiteral("无法打开外部编辑器"));

    m_externalEditStatus = QStringLiteral("已在外部编辑器打开，保存后自动同步");
    emit externalEditStateChanged();
    return true;
}

void ScriptEditorController::restoreFileWatch() {
    if (QFileInfo::exists(m_externalEditPath) && !m_watcher.files().contains(m_externalEditPath))
        m_watcher.addPath(m_externalEditPath);
}

void ScriptEditorController::scheduleReload() {
    if (!externalEditActive()) return;
    restoreFileWatch();
    m_reloadTimer.start();
}

void ScriptEditorController::reloadExternalContent() {
    if (!externalEditActive()) return;
    restoreFileWatch();
    QFile file(m_externalEditPath);
    if (!file.open(QIODevice::ReadOnly)) return;
    const QByteArray bytes = file.readAll();
    if (file.error() != QFileDevice::NoError) return;
    const QString content = QString::fromUtf8(bytes);
    if (content == m_lastSyncedContent) return;
    m_lastSyncedContent = content;
    emit externalContentUpdated(content);
}

void ScriptEditorController::stopExternalEdit() {
    const bool changed = externalEditActive() || !m_externalEditStatus.isEmpty();
    m_reloadTimer.stop();
    if (!m_watcher.files().isEmpty()) m_watcher.removePaths(m_watcher.files());
    if (!m_watcher.directories().isEmpty()) m_watcher.removePaths(m_watcher.directories());
    if (externalEditActive()) QFile::remove(m_externalEditPath);
    m_externalEditPath.clear();
    m_externalEditStatus.clear();
    m_lastSyncedContent.clear();
    if (changed) emit externalEditStateChanged();
}
