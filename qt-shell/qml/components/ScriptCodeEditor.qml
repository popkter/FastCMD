import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Layouts
import "../theme"

ColumnLayout {
    id: root
    readonly property var _visualPalette: Theme.paletteFor(this)
    property var editorController: typeof scriptEditorController !== "undefined" ? scriptEditorController : null
    property string language: "powershell"
    property int editorFontSize: Theme.fontSupporting
    property bool wordWrap: false
    onWordWrapChanged: if (wordWrap) viewport.contentX = 0
    property bool holdDocumentGeometry: false
    property size _heldViewportSize
    // Null outside an expand/collapse. Keep the original intent across reversals.
    property var _cursorVisibleBeforeResize: null
    onHoldDocumentGeometryChanged: {
        if (holdDocumentGeometry)
            _heldViewportSize = Qt.size(viewport.width, viewport.height)
    }
    readonly property size _documentViewportSize: holdDocumentGeometry
        ? _heldViewportSize : Qt.size(viewport.width, viewport.height)
    Connections {
        target: root.Window.window
        enabled: root._cursorVisibleBeforeResize !== null && !root.holdDocumentGeometry
        function onFrameSwapped() { Qt.callLater(root.finishViewportResize) }
    }
    onVisibleChanged: if (!visible) _cursorVisibleBeforeResize = null
    property alias textArea: commandArea
    property alias text: commandArea.text
    property bool findBarOpen: false
    property bool replaceExpanded: false
    property bool caseSensitive: false
    property var matches: []
    property int matchIndex: -1
    readonly property var lineStarts: {
        const starts = [0]
        for (let i = 0; i < commandArea.text.length; ++i) {
            if (commandArea.text[i] === "\n")
                starts.push(i + 1)
        }
        return starts
    }
    readonly property int currentLine: lineIndex(commandArea.cursorPosition)
    signal saveRequested()
    signal extractParameterRequested()
    signal externalContentReceived()
    spacing: 0

    function lineIndex(position) {
        let low = 0
        let high = lineStarts.length - 1
        while (low < high) {
            const middle = Math.ceil((low + high) / 2)
            if (lineStarts[middle] <= position)
                low = middle
            else
                high = middle - 1
        }
        return low
    }

    function replaceRange(start, end, value) {
        if (end > start)
            commandArea.remove(start, end)
        if (value.length)
            commandArea.insert(start, value)
        commandArea.cursorPosition = start + value.length
    }

    function replaceSelection(value) {
        replaceRange(commandArea.selectionStart, commandArea.selectionEnd, value)
    }

    function editLines(operation) {
        const start = commandArea.selectionStart
        const end = commandArea.selectionEnd
        const selected = start !== end
        const first = lineIndex(start)
        const last = lineIndex(selected ? end - 1 : end)
        const blockStart = lineStarts[first]
        const blockEnd = last + 1 < lineStarts.length ? lineStarts[last + 1] - 1 : commandArea.length
        const lines = commandArea.text.substring(blockStart, blockEnd).split("\n")
        const prefix = language === "batch" ? "REM " : "# "
        const uncomment = operation === "comment" && lines.some(line => line.trim().length > 0)
            && lines.every(line => !line.trim().length || line.replace(/^\s*/, "").startsWith(prefix))
        let cursor = start
        const edited = lines.map(function(line, index) {
            let offset = 0
            let removed = 0
            let inserted = ""
            if (operation === "indent") {
                inserted = "    "
            } else if (operation === "unindent") {
                removed = (line.match(/^(?:\t| {1,4})/) || [""])[0].length
            } else {
                offset = line.match(/^\s*/)[0].length
                if (uncomment) {
                    if (line.substring(offset).startsWith(prefix))
                        removed = prefix.length
                } else {
                    inserted = prefix
                }
            }
            if (!selected && index === 0 && cursor >= blockStart + offset)
                cursor = Math.max(blockStart + offset, cursor - removed) + inserted.length
            return line.substring(0, offset) + inserted + line.substring(offset + removed)
        }).join("\n")
        replaceRange(blockStart, blockEnd, edited)
        if (selected)
            commandArea.select(blockStart, blockStart + edited.length + (end > blockEnd ? 1 : 0))
        else
            commandArea.cursorPosition = cursor
    }

    function enterLine() {
        const start = commandArea.selectionStart
        const lineStart = lineStarts[lineIndex(start)]
        const before = commandArea.text.substring(lineStart, start)
        const indent = before.match(/^[ \t]*/)[0]
        replaceSelection("\n" + indent + (/[:{]$/.test(before.trim()) ? "    " : ""))
    }

    function duplicate() {
        const start = commandArea.selectionStart
        const end = commandArea.selectionEnd
        if (start !== end) {
            const value = commandArea.selectedText
            commandArea.insert(end, value)
            commandArea.select(end, end + value.length)
        } else {
            const lineStart = lineStarts[currentLine]
            const lineEnd = currentLine + 1 < lineStarts.length ? lineStarts[currentLine + 1] - 1 : commandArea.length
            commandArea.insert(lineEnd, "\n" + commandArea.text.substring(lineStart, lineEnd))
            commandArea.cursorPosition = lineEnd + 1 + start - lineStart
        }
    }

    function zoom(delta) {
        editorFontSize = delta === 0 ? Theme.fontSupporting : Math.max(10, Math.min(24, editorFontSize + delta))
    }

    function beginViewportResize() {
        if (_cursorVisibleBeforeResize !== null) return
        const cursor = commandArea.cursorRectangle
        _cursorVisibleBeforeResize = cursor.y + cursor.height > viewport.contentY
            && cursor.y < viewport.contentY + viewport.height
            && cursor.x + cursor.width > viewport.contentX
            && cursor.x < viewport.contentX + viewport.width
    }

    function finishViewportResize() {
        if (holdDocumentGeometry || _cursorVisibleBeforeResize === null) return
        if (_cursorVisibleBeforeResize) revealSelection()
        _cursorVisibleBeforeResize = null
    }

    function revealSelection() {
        if (commandArea.cursorPosition < 0 || commandArea.cursorPosition > commandArea.length)
            return
        const rect = commandArea.cursorRectangle
        if (rect.y < viewport.contentY)
            viewport.contentY = Math.max(0, rect.y)
        else if (rect.y + rect.height > viewport.contentY + viewport.height)
            viewport.contentY = Math.min(Math.max(0, viewport.contentHeight - viewport.height), rect.y + rect.height - viewport.height)
        if (root.wordWrap)
            viewport.contentX = 0
        else if (rect.x < viewport.contentX)
            viewport.contentX = Math.max(0, rect.x)
        else if (rect.x + rect.width > viewport.contentX + viewport.width)
            viewport.contentX = Math.min(Math.max(0, viewport.contentWidth - viewport.width), rect.x + rect.width - viewport.width)
    }

    function refreshMatches(selectMatch) {
        const query = findInput.text
        const positions = []
        if (query.length) {
            // Escape the literal query; regexp indices remain UTF-16 text offsets.
            const pattern = new RegExp(query.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"), caseSensitive ? "g" : "gi")
            let match
            while ((match = pattern.exec(commandArea.text)) !== null)
                positions.push(match.index)
        }
        matches = positions
        matchIndex = positions.indexOf(commandArea.selectionStart)
        if (matchIndex >= 0 && commandArea.selectionEnd !== positions[matchIndex] + query.length)
            matchIndex = -1
        if (selectMatch && positions.length && matchIndex < 0) {
            const next = positions.findIndex(position => position >= commandArea.cursorPosition)
            selectFindMatch(next < 0 ? 0 : next)
        }
    }

    function selectFindMatch(index) {
        if (!matches.length)
            return
        const nextIndex = (index % matches.length + matches.length) % matches.length
        const start = matches[nextIndex]
        commandArea.select(start, start + findInput.text.length)
        revealSelection()
        matchIndex = nextIndex
    }

    function stepFind(direction) {
        selectFindMatch(matchIndex < 0 ? (direction > 0 ? 0 : matches.length - 1) : matchIndex + direction)
    }

    function openFind(replace) {
        const selected = commandArea.selectedText
        findBarOpen = true
        replaceExpanded = replace
        if (selected.length && !selected.includes("\n"))
            findInput.text = selected
        refreshMatches(true)
        findInput.forceActiveFocus()
        findInput.selectAll()
    }

    function closeFind() {
        findBarOpen = false
        commandArea.forceActiveFocus()
    }

    function replaceOne() {
        if (matchIndex < 0) {
            selectFindMatch(0)
            return
        }
        replaceRange(matches[matchIndex], matches[matchIndex] + findInput.text.length, replaceInput.text)
        refreshMatches(true)
    }

    function replaceAll() {
        if (!matches.length)
            return
        const parts = []
        const source = commandArea.text
        let offset = 0
        for (const position of matches) {
            parts.push(source.substring(offset, position), replaceInput.text)
            offset = position + findInput.text.length
        }
        parts.push(source.substring(offset))
        replaceRange(0, commandArea.length, parts.join(""))
        refreshMatches(true)
    }

    function jumpToParameter(id) {
        const escaped = String(id).replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
        const declaration = new RegExp("(?:^|\\n)[ \t]*(?:Var|pVal)[ \t]+" + escaped + "(?:@[^ \t:=]+)?[ \t]*[:=][ \t]*(\\$\\{[^}]*\\})", "i")
        const inline = new RegExp("\\$\\{" + escaped + "(?=[ \t:=@}])[^}]*\\}")
        const match = declaration.exec(commandArea.text) || inline.exec(commandArea.text)
        if (!match)
            return
        const placeholder = match[1] || match[0]
        const start = match.index + match[0].indexOf(placeholder)
        commandArea.forceActiveFocus()
        commandArea.select(start, start + placeholder.length)
        revealSelection()
    }

    property var attachedController: null
    function attachController() {
        if (attachedController)
            attachedController.detachHighlighter(commandArea.textDocument)
        attachedController = editorController
        if (attachedController)
            attachedController.attachHighlighter(commandArea.textDocument, language, _visualPalette.darkMode)
    }
    function updateHighlighter() {
        if (attachedController)
            attachedController.updateHighlighter(commandArea.textDocument, language, _visualPalette.darkMode)
    }
    readonly property bool darkTheme: _visualPalette.darkMode
    onDarkThemeChanged: updateHighlighter()
    onLanguageChanged: updateHighlighter()
    onEditorControllerChanged: if (ready) attachController()
    property bool ready: false
    Component.onCompleted: {
        ready = true
        attachController()
    }
    Component.onDestruction: if (attachedController) attachedController.detachHighlighter(commandArea.textDocument)

    Connections {
        target: root.editorController
        function onExternalContentUpdated(content) {
            const cursor = commandArea.cursorPosition
            commandArea.text = content
            commandArea.cursorPosition = Math.min(cursor, commandArea.length)
            root.externalContentReceived()
        }
    }

    component EditorButton: PrimaryButton {
        iconName: ""
        tonal: true
        Layout.preferredWidth: Math.max(32, text.length * 13 + 16)
        Layout.preferredHeight: 28
        labelFontSize: Theme.fontCaption
    }

    ColumnLayout {
        objectName: "scriptEditorFindBar"
        visible: root.findBarOpen
        Layout.fillWidth: true
        Layout.margins: 6
        spacing: 4
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            AppTextField {
                id: findInput
                objectName: "scriptEditorFindInput"
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                placeholderText: "查找"
                onTextChanged: root.refreshMatches(true)
                Keys.onReturnPressed: event => {
                    root.stepFind(event.modifiers & Qt.ShiftModifier ? -1 : 1)
                    event.accepted = true
                }
                Keys.onEnterPressed: event => {
                    root.stepFind(event.modifiers & Qt.ShiftModifier ? -1 : 1)
                    event.accepted = true
                }
                Keys.onEscapePressed: root.closeFind()
            }
            Text {
                objectName: "scriptEditorFindCount"
                text: (root.matchIndex + 1) + " / " + root.matches.length
                color: _visualPalette.textSecondary
                font.pixelSize: Theme.fontCaption
            }
            EditorButton {
                objectName: "scriptEditorCaseToggle"
                text: "Aa"
                color: root.caseSensitive ? _visualPalette.primaryContainer : _visualPalette.surfaceContainerHigh
                onClicked: {
                    root.caseSensitive = !root.caseSensitive
                    root.refreshMatches(true)
                }
            }
            EditorButton { text: "↑"; onClicked: root.stepFind(-1) }
            EditorButton { text: "↓"; onClicked: root.stepFind(1) }
            EditorButton { text: root.replaceExpanded ? "▴" : "▾"; onClicked: root.replaceExpanded = !root.replaceExpanded }
            EditorButton { text: "×"; onClicked: root.closeFind() }
        }
        RowLayout {
            visible: root.replaceExpanded
            Layout.fillWidth: true
            AppTextField {
                id: replaceInput
                objectName: "scriptEditorReplaceInput"
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                placeholderText: "替换为"
                Keys.onEscapePressed: root.closeFind()
                onAccepted: root.replaceOne()
            }
            EditorButton { objectName: "scriptEditorReplaceOneButton"; text: "替换"; onClicked: root.replaceOne() }
            EditorButton { objectName: "scriptEditorReplaceAllButton"; text: "全部替换"; onClicked: root.replaceAll() }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.fillHeight: true
        spacing: 0
        Rectangle {
            id: lineNumberGutter
            Layout.fillHeight: true
            Layout.preferredWidth: Math.max(40, String(root.lineStarts.length).length * root.editorFontSize + 12)
            color: _visualPalette.surfaceContainer
            clip: true
            Rectangle {
                anchors.right: parent.right
                height: parent.height
                width: 1
                color: _visualPalette.outlineVariant
            }
            Repeater {
                model: root.lineStarts
                Text {
                    required property int index
                    required property int modelData
                    objectName: "scriptEditorLineNumber_" + (index + 1)
                    // A horizontal resize changes the line positions only when wrapping is on.
                    readonly property rect lineRect: {
                        if (root.wordWrap) {
                            const layoutHeight = commandArea.contentHeight
                            const layoutWidth = commandArea.width
                        }
                        const fontSize = commandArea.font.pixelSize
                        const wrapMode = commandArea.wrapMode
                        return commandArea.positionToRectangle(Math.min(modelData, commandArea.length))
                    }
                    y: lineRect.y - viewport.contentY
                    width: lineNumberGutter.width - 8
                    height: lineRect.height
                    horizontalAlignment: Text.AlignRight
                    verticalAlignment: Text.AlignVCenter
                    text: index + 1
                    font.family: commandArea.font.family
                    font.pixelSize: root.editorFontSize
                    font.bold: index === root.currentLine
                    color: index === root.currentLine ? _visualPalette.primary : _visualPalette.textSecondary
                }
            }
        }

        Flickable {
            id: viewport
            objectName: "scriptEditorViewport"
            onWidthChanged: if (root._cursorVisibleBeforeResize === true) root.revealSelection()
            onHeightChanged: if (root._cursorVisibleBeforeResize === true) root.revealSelection()
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            acceptedButtons: Qt.NoButton
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: root.wordWrap ? Flickable.VerticalFlick : Flickable.AutoFlickIfNeeded
            contentWidth: Math.max(width, commandArea.width)
            contentHeight: Math.max(height, commandArea.height)
            ScrollBar.vertical: AppScrollBar { policy: ScrollBar.AsNeeded }
            ScrollBar.horizontal: AppScrollBar { policy: root.wordWrap ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded }

            TextArea {
                id: commandArea
                objectName: "commandEditorScriptText"
                // The viewport can resize and clip the document without relaying out its text on every frame.
                width: root.wordWrap ? root._documentViewportSize.width : Math.max(root._documentViewportSize.width,
                    contentWidth + leftPadding + rightPadding)
                height: Math.max(root._documentViewportSize.height, contentHeight + topPadding + bottomPadding)
                leftPadding: 12
                rightPadding: 12
                topPadding: 10
                bottomPadding: 10
                placeholderText: "例如：Var vin = ${请输入 VIN:VIN123}\nadb shell setprop persist.sys.vin ${vin}"
                color: _visualPalette.textPrimary
                selectionColor: _visualPalette.primary
                selectedTextColor: "white"
                font.family: "Cascadia Mono"
                font.pixelSize: root.editorFontSize
                textFormat: TextEdit.PlainText
                wrapMode: root.wordWrap ? TextEdit.Wrap : TextEdit.NoWrap
                selectByMouse: true
                persistentSelection: true
                background: null

                Rectangle {
                    objectName: "scriptEditorCurrentLineHighlight"
                    z: -1
                    x: 0
                    y: commandArea.cursorRectangle.y
                    width: Math.max(commandArea.width, viewport.width)
                    height: commandArea.cursorRectangle.height
                    color: Qt.rgba(_visualPalette.primary.r, _visualPalette.primary.g, _visualPalette.primary.b, 0.08)
                }
                PointHandler {
                    id: selectionPointer
                    acceptedButtons: Qt.LeftButton
                    acceptedDevices: PointerDevice.Mouse
                    target: null
                }
                FilePathDropArea { objectName: "scriptEditorFileDropArea"; target: commandArea; append: true }
                AppTextEditMenu {
                    target: commandArea
                    showExtractParameter: true
                    onExtractParameterRequested: root.extractParameterRequested()
                }
                onTextChanged: if (root.findBarOpen) root.refreshMatches(false)
                onCursorRectangleChanged: if (activeFocus && !selectionPointer.active
                    && root._cursorVisibleBeforeResize !== false) root.revealSelection()
                Keys.onPressed: event => {
                    const ctrl = event.modifiers & Qt.ControlModifier
                    const shift = event.modifiers & Qt.ShiftModifier
                    const alt = event.modifiers & Qt.AltModifier
                    if (!ctrl && !alt && (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && shift)))
                        root.editLines("unindent")
                    else if (!ctrl && !alt && event.key === Qt.Key_Tab) {
                        if (commandArea.selectedText.includes("\n"))
                            root.editLines("indent")
                        else
                            root.replaceSelection("    ")
                    } else if (!ctrl && !alt && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter))
                        root.enterLine()
                    else if (ctrl && event.key === Qt.Key_S)
                        root.saveRequested()
                    else if (ctrl && event.key === Qt.Key_Slash)
                        root.editLines("comment")
                    else if (ctrl && event.key === Qt.Key_D)
                        root.duplicate()
                    else if (ctrl && event.key === Qt.Key_F)
                        root.openFind(false)
                    else if (ctrl && event.key === Qt.Key_H)
                        root.openFind(true)
                    else if (ctrl && (event.key === Qt.Key_Equal || event.key === Qt.Key_Plus))
                        root.zoom(1)
                    else if (ctrl && event.key === Qt.Key_Minus)
                        root.zoom(-1)
                    else if (ctrl && event.key === Qt.Key_0)
                        root.zoom(0)
                    else if (event.key === Qt.Key_Escape && root.findBarOpen)
                        root.closeFind()
                    else
                        return
                    event.accepted = true
                }
            }

            WheelHandler {
                acceptedModifiers: Qt.ControlModifier
                onWheel: event => {
                    const delta = event.angleDelta.y || event.pixelDelta.y
                    if (delta) {
                        root.zoom(delta > 0 ? 1 : -1)
                        event.accepted = true
                    }
                }
            }

            Timer {
                objectName: "scriptEditorEdgeTimer"
                interval: 35
                repeat: true
                readonly property point pointerPosition: viewport.mapFromItem(null, selectionPointer.point.scenePosition.x,
                    selectionPointer.point.scenePosition.y)
                running: selectionPointer.active && commandArea.activeFocus
                    && (pointerPosition.x < 0 || pointerPosition.x > viewport.width
                        || pointerPosition.y < 0 || pointerPosition.y > viewport.height)
                onTriggered: {
                    const p = pointerPosition
                    viewport.contentY = Math.max(0, Math.min(Math.max(0, viewport.contentHeight - viewport.height),
                        viewport.contentY + (p.y < 0 ? -18 : p.y > viewport.height ? 18 : 0)))
                    viewport.contentX = Math.max(0, Math.min(Math.max(0, viewport.contentWidth - viewport.width),
                        viewport.contentX + (p.x < 0 ? -18 : p.x > viewport.width ? 18 : 0)))
                    const local = commandArea.mapFromItem(viewport, Math.max(0, Math.min(viewport.width, p.x)),
                        Math.max(0, Math.min(viewport.height, p.y)))
                    commandArea.moveCursorSelection(commandArea.positionAt(local.x, local.y))
                }
            }
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.leftMargin: 8
        Layout.rightMargin: 8
        Layout.preferredHeight: 32
        spacing: 8
        Text {
            Layout.fillWidth: true
            elide: Text.ElideRight
            text: "行 " + (root.currentLine + 1) + ", 列 " + (commandArea.cursorPosition - root.lineStarts[root.currentLine] + 1)
                + (commandArea.selectedText.length ? " | 已选 " + commandArea.selectedText.length + " 字符" : "")
                + " | 共 " + root.lineStarts.length + " 行"
            color: _visualPalette.textSecondary
            font.pixelSize: Theme.fontCaption
        }
        EditorButton { text: root.editorFontSize + "px"; onClicked: root.zoom(0) }
        EditorButton {
            objectName: "scriptEditorWrapToggle"
            text: root.wordWrap ? "自动换行: 开" : "自动换行: 关"
            Layout.preferredWidth: implicitWidth
            color: root.wordWrap ? _visualPalette.primaryContainer : _visualPalette.surfaceContainerHigh
            onClicked: root.wordWrap = !root.wordWrap
        }
    }
}
