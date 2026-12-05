#include "controllers/script_editor_controller.h"

#include <QElapsedTimer>
#include <QFile>
#include <QFileInfo>
#include <QGuiApplication>
#include <QSaveFile>
#include <QSyntaxHighlighter>
#include <QTextBlock>
#include <QTextDocument>
#include <QTextLayout>
#include <QThread>

namespace {
bool check(bool condition, const char *message) {
    if (!condition) qCritical("%s", message);
    return condition;
}

template<typename Predicate>
bool waitFor(Predicate predicate, int timeoutMs = 4000) {
    QElapsedTimer timer;
    timer.start();
    do {
        QCoreApplication::processEvents();
        if (predicate()) return true;
        QThread::msleep(10);
    } while (timer.elapsed() < timeoutMs);
    return false;
}

QTextCharFormat formatAt(const QTextDocument &doc, const QString &token) {
    const auto position = doc.toPlainText().indexOf(token);
    if (position < 0) return {};
    const auto block = doc.findBlock(position);
    for (const auto &range : block.layout()->formats()) {
        if (position - block.position() >= range.start && position - block.position() < range.start + range.length)
            return range.format;
    }
    return {};
}

bool intact(const QTextDocument &doc, const QString &original) {
    if (doc.toPlainText() == original && !doc.isModified() && doc.availableUndoSteps() == 0) return true;
    qCritical("Document invariant failed: contents match=%d, modified=%d, undo steps=%d",
              doc.toPlainText() == original, doc.isModified(), doc.availableUndoSteps());
    return false;
}

bool testLanguages(ScriptEditorController &controller) {
    struct Fixture {
        QString language, text, keyword, variable, string, comment, number;
    };
    const Fixture fixtures[] = {
        {"PowerShell", "IF $env:PATH { Write-Host -Name \"a`\"#b\" 42 } # comment", "IF", "$env:PATH", "\"a", "# comment", "42"},
        {"python", "@decorator\ndef f(): return 'a\\'#b' + 42 # comment", "def", "@decorator", "'a", "# comment", "42"},
        {"bash", "if echo $# $HOME --flag \"# hello\" 42; then # comment", "if", "$HOME", "\"# hello", "# comment", "42"},
        {"batch", "SET x=%PATH%\nECHO !value! \"hello\" 42\n  @rEm comment\n:: second comment\n:label\nFOR %%i IN (1)", "SET", "%PATH%", "\"hello", "@rEm", "42"},
    };
    for (const auto &fixture : fixtures) {
        QTextDocument doc;
        doc.setPlainText(fixture.text);
        doc.setModified(false);
        if (!intact(doc, fixture.text)) return false;
        controller.attachToTextDocument(&doc, fixture.language, false);
        const auto keyword = formatAt(doc, fixture.keyword);
        const auto variable = formatAt(doc, fixture.variable);
        const auto string = formatAt(doc, fixture.string);
        const auto comment = formatAt(doc, fixture.comment);
        const auto number = formatAt(doc, fixture.number);
        const QList<QTextCharFormat> formats{keyword, variable, string, comment, number};
        for (qsizetype i = 0; i < formats.size(); ++i) {
            if (!check(formats[i].hasProperty(QTextFormat::ForegroundBrush), "Missing language token format")) return false;
            for (qsizetype j = 0; j < i; ++j) {
                if (!check(formats[i].foreground() != formats[j].foreground(), "Language token colors are indistinguishable")) return false;
            }
        }
        if (!check(keyword.fontWeight() == QFont::Bold && comment.fontItalic(), "Keyword or comment style missing")) return false;
        if (fixture.language == "PowerShell") {
            if (!check(formatAt(doc, "Write-Host") == keyword && formatAt(doc, "-Name") == variable
                && formatAt(doc, "#b") == string, "PowerShell cmdlet, flag or quoted hash incorrectly highlighted")) return false;
        } else if (fixture.language == "python") {
            if (!check(formatAt(doc, "#b") == string, "Python escaped quote terminates string")) return false;
        } else if (fixture.language == "bash") {
            if (!check(formatAt(doc, "$#") == variable && formatAt(doc, "--flag") == variable, "Bash variable or flag missing")) return false;
        } else if (fixture.language == "batch") {
            if (!check(formatAt(doc, "!value!") == variable && formatAt(doc, "%%i") == variable
                && formatAt(doc, ":label") == variable && formatAt(doc, ":: second") == comment,
                "Batch variable, label or comment missing")) return false;
        }
        if (!intact(doc, fixture.text)) return false;
        controller.attachToTextDocument(&doc, fixture.language.toUpper(), false);
        if (!check(doc.findChildren<QSyntaxHighlighter *>().size() == 1, "Reattach created duplicate highlighters")) return false;
        controller.updateTextDocument(&doc, fixture.language, true);
        if (!check(formatAt(doc, fixture.keyword).foreground() != keyword.foreground(), "Theme change did not rehighlight")) return false;
        if (!intact(doc, fixture.text)) return false;
        controller.detachTextDocument(&doc);
        if (!check(doc.findChildren<QSyntaxHighlighter *>().isEmpty() && !formatAt(doc, fixture.keyword).hasProperty(QTextFormat::ForegroundBrush),
            "Detach did not clear highlighter formats")) return false;
        if (!intact(doc, fixture.text)) return false;
    }
    return true;
}

bool testTemplates(ScriptEditorController &controller) {
    const QString text = QStringLiteral("Var x = ${VIN:123}\npVal alias: ${name@TEXT:value}\n"
        "Write-Host \"${模式@choice:A=1|B=2}\"\n"
        "${bad@directory} ${bad@} ${@dir} ${} ${nested:{x}} ${mode@choice:noequals} ${mode@radio=A=1}\n${unclosed");
    QTextDocument doc;
    doc.setPlainText(text);
    doc.setModified(false);
    if (!intact(doc, text)) return false;
    controller.attachToTextDocument(&doc, "powershell", false);
    const auto placeholder = formatAt(doc, "${VIN:123}");
    const auto kind = formatAt(doc, "@choice");
    if (!check(formatAt(doc, "Var").fontWeight() == QFont::Bold && formatAt(doc, "pVal") == formatAt(doc, "Var")
        && formatAt(doc, "x =").foreground() != formatAt(doc, "Var").foreground(), "Declaration or alias missing")) return false;
    if (!check(placeholder.fontWeight() == QFont::Bold && placeholder.background().color().alpha() > 0
        && placeholder.background().color().alpha() < 255 && formatAt(doc, QStringLiteral("${模式")) == placeholder
        && kind.foreground() != placeholder.foreground() && kind.background() == placeholder.background()
        && formatAt(doc, "@TEXT") == kind, "Missing template or kind overlay")) return false;
    const QStringList invalid{"${bad@directory}", "${bad@}", "${@dir}", "${}", "${nested:{x}}", "${mode@choice:noequals}", "${mode@radio=A=1}", "${unclosed"};
    for (const auto &token : invalid) {
        const auto error = formatAt(doc, token);
        if (!check(error.underlineStyle() == QTextCharFormat::WaveUnderline && error.underlineColor() == error.foreground().color(),
            "Invalid placeholder has no error underline")) return false;
    }
    if (!intact(doc, text)) return false;
    controller.updateTextDocument(&doc, "powershell", true);
    if (!check(formatAt(doc, "${VIN:123}").foreground() != placeholder.foreground(), "Template color did not follow theme")) return false;
    controller.updateTextDocument(&doc, "python", false);
    if (!check(formatAt(doc, "${VIN:123}") == placeholder && !formatAt(doc, "Write-Host").hasProperty(QTextFormat::ForegroundBrush),
        "Language/theme switch retained old formats")) return false;
    return intact(doc, text);
}

bool overwrite(const QString &path, const QString &content) {
    QFile file(path);
    const auto bytes = content.toUtf8();
    return file.open(QIODevice::WriteOnly | QIODevice::Truncate) && file.write(bytes) == bytes.size() && file.flush();
}

bool testExternalEditor(ScriptEditorController &controller) {
    controller.setLaunchExternalProcessEnabled(false);
    QStringList updates;
    int stateChanges = 0;
    QObject receiver;
    QObject::connect(&controller, &ScriptEditorController::externalContentUpdated, &receiver,
        [&](const QString &content) { updates.append(content); });
    QObject::connect(&controller, &ScriptEditorController::externalEditStateChanged, &receiver,
        [&] { ++stateChanges; });

    const QString initial = QStringLiteral("Write-Host '你好'\r\n");
    if (!check(controller.openInExternalEditor(initial, "PowerShell", "  test:/?name  "), "Cannot open external edit session")) return false;
    const QString path = controller.externalEditPath();
    if (!check(controller.externalEditActive() && !controller.externalEditStatus().isEmpty() && stateChanges == 1
        && QFileInfo(path).suffix() == "ps1" && QFileInfo(path).fileName().startsWith("testname-"), "External edit state or temporary path is incorrect")) return false;
    {
        QFile file(path);
        if (!check(file.open(QIODevice::ReadOnly) && file.readAll() == initial.toUtf8(), "Temporary file does not contain exact UTF-8 content")) return false;
    }

    const QString direct = QStringLiteral("Write-Host '直接保存'\r\n");
    if (!check(overwrite(path, direct) && waitFor([&] { return updates.size() == 1; }) && updates.last() == direct,
        "Direct overwrite did not sync exact UTF-8 content")) return false;
    const QString atomic = QStringLiteral("Write-Host '原子替换'\n");
    QSaveFile replacement(path);
    const QByteArray bytes = atomic.toUtf8();
    if (!check(replacement.open(QIODevice::WriteOnly) && replacement.write(bytes) == bytes.size() && replacement.commit(),
        "Could not atomically replace external editor file")) return false;
    if (!check(waitFor([&] { return updates.size() == 2; }) && updates.last() == atomic, "Atomic replacement did not sync")) return false;
    const QString final = QStringLiteral("Write-Host '继续保存'\n");
    if (!check(overwrite(path, final) && waitFor([&] { return updates.size() == 3; }) && updates.last() == final,
        "File watch was not restored after replacement")) return false;
    if (!check(overwrite(path, final), "Could not save unchanged content")) return false;
    if (!check(!waitFor([&] { return updates.size() > 3; }, 350), "Unchanged content emitted a duplicate update")) return false;
    controller.stopExternalEdit();
    if (!check(!QFileInfo::exists(path) && !controller.externalEditActive() && controller.externalEditPath().isEmpty()
        && controller.externalEditStatus().isEmpty() && stateChanges == 2, "Stop did not remove the file or reset state")) return false;

    QString destructorPath;
    {
        ScriptEditorController temporary;
        temporary.setLaunchExternalProcessEnabled(false);
        if (!check(temporary.openInExternalEditor(initial, "python"), "Cannot create second external session")) return false;
        destructorPath = temporary.externalEditPath();
        if (!check(destructorPath.endsWith(".py"), "Python extension mapping failed")) return false;
    }
    return check(!QFileInfo::exists(destructorPath), "Controller destruction did not delete temporary file");
}
}

int main(int argc, char **argv) {
    QGuiApplication app(argc, argv);
    ScriptEditorController controller;
    return testLanguages(controller) && testTemplates(controller) && testExternalEditor(controller) ? 0 : 1;
}
