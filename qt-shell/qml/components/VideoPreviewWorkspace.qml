import QtQuick
import QtQuick.Window
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Layouts
import QtQuick.Window
import "../theme"

Item {
    readonly property var _visualPalette: Theme.paletteFor(this)

    id: root
    property var controller: null
    property bool actionsInTitleBar: false
    property Item playlistAnchor: null
    readonly property Item effectivePlaylistAnchor: actionsInTitleBar && playlistAnchor
        ? playlistAnchor : localFileToolbar.playlistButton
    property bool shortcutsEnabled: true
    property bool captureBusy: false
    property bool viewportReported: false
    readonly property bool mediaMissing: controller !== null && controller.mediaAvailable === false
    readonly property bool mediaRepairable: controller !== null && controller.mediaRepairable === true
    readonly property bool playbackShortcutsEnabled: visible && shortcutsEnabled
        && controller !== null && controller.loaded && !videoTimeline.editingTimecode
    readonly property real previewDevicePixelRatio: Screen.devicePixelRatio
    function reportPreviewActivity() {
        if (controller && typeof controller.setPreviewActive === "function")
            controller.setPreviewActive(visible)
    }
    function reportPreviewViewport() {
        if (!visible || !controller || typeof controller.setPreviewViewport !== "function"
                || videoSurface.width <= 0 || videoSurface.height <= 0) return
        // Report physical pixels, including image zoom, rather than the proxy's
        // dimensions. Image layout stays bound to the viewport, never its source.
        const scale = previewDevicePixelRatio * videoSurface.zoomFactor
        controller.setPreviewViewport(Math.ceil(videoSurface.width * scale),
                                      Math.ceil(videoSurface.height * scale))
        viewportReported = true
    }
    function scheduleViewportReport() {
        if (!visible) return
        if (controller && controller.playing) {
            viewportReportDelay.stop()
            Qt.callLater(root.reportPreviewViewport)
        } else if (viewportReported) {
            viewportReportDelay.restart()
        } else {
            Qt.callLater(root.reportPreviewViewport)
        }
    }
    onControllerChanged: {
        viewportReported = false
        viewportReportDelay.stop()
        reportPreviewActivity()
        scheduleViewportReport()
    }
    onPreviewDevicePixelRatioChanged: scheduleViewportReport()
    Component.onCompleted: { reportPreviewActivity(); scheduleViewportReport() }
    Timer {
        id: viewportReportDelay
        interval: 200
        onTriggered: root.reportPreviewViewport()
    }
    function captureViewport() {
        if (!controller || !controller.loaded || captureBusy) return
        captureBusy = true
        // Capture only this clipped viewport. Toolbar, timeline and popups
        // live outside its visual subtree and must not enter the screenshot.
        const accepted = videoSurface.grabToImage(function(result) {
            root.captureBusy = false
            const copied = root.controller && root.controller.copyViewportImage(result.image)
            captureToast.showMessage(copied ? "截图已复制到剪贴板" : "截图失败，请重试", !copied)
        })
        if (!accepted) {
            captureBusy = false
            captureToast.showMessage("截图失败，请重试", true)
        }
    }
    onVisibleChanged: {
        reportPreviewActivity()
        if (!visible && controller) { controller.pause(); controller.closeList(); controller.clearPreview() }
        if (visible) scheduleViewportReport()
        else {
            viewportReported = false
            viewportReportDelay.stop()
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 6
        VideoToolbar {
            id: localFileToolbar
            Layout.fillWidth: true
            controller: root.controller
            visible: !root.actionsInTitleBar
        }
        Rectangle {
            id: videoSurface
            objectName: "videoSurface"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 100
            color: _visualPalette.videoSurface
            radius: Theme.radiusMedium
            clip: true
            property real zoomFactor: 1
            property real panX: 0
            property real panY: 0
            readonly property bool ready: root.controller && root.controller.loaded
            // A rectangular clip lets a zoomed frame cover the rounded background.
            // Only glass needs a transparent mask instead of solid corner covers.
            readonly property bool pictureAtCorners: ready
                && videoPicture.paintedWidth + 2 * radius >= width
                && videoPicture.paintedHeight + 2 * radius >= height
            layer.enabled: visible && pictureAtCorners && _visualPalette.glassMode
                && GraphicsInfo.api !== GraphicsInfo.Software
            layer.effect: MultiEffect {
                maskEnabled: true
                maskSource: glassVideoMask
                autoPaddingEnabled: false
            }
            function constrainPan() {
                const limitX = Math.max(0, (videoPicture.paintedWidth - width) / 2)
                const limitY = Math.max(0, (videoPicture.paintedHeight - height) / 2)
                panX = Math.max(-limitX, Math.min(limitX, panX))
                panY = Math.max(-limitY, Math.min(limitY, panY))
            }
            function fitPicture() { zoomFactor = 1; panX = 0; panY = 0 }
            function zoomAt(factor, x, y) {
                const next = Math.max(1, Math.min(16, zoomFactor * factor))
                const ratio = next / zoomFactor
                // Keep the image point under the pointer fixed as the image grows.
                panX = (x - width / 2) * (1 - ratio) + panX * ratio
                panY = (y - height / 2) * (1 - ratio) + panY * ratio
                zoomFactor = next
                constrainPan()
            }
            onReadyChanged: if (!ready) fitPicture()
            onWidthChanged: { Qt.callLater(constrainPan); root.scheduleViewportReport() }
            onHeightChanged: { Qt.callLater(constrainPan); root.scheduleViewportReport() }
            onZoomFactorChanged: root.scheduleViewportReport()
            Image {
                id: videoPicture
                objectName: "videoPicture"
                width: parent.width * parent.zoomFactor
                height: parent.height * parent.zoomFactor
                x: (parent.width - width) / 2 + parent.panX
                y: (parent.height - height) / 2 + parent.panY
                source: root.controller ? root.controller.frameSource : ""
                fillMode: Image.PreserveAspectFit
                cache: false
            }
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.min(parent.width - 24, 340)
                visible: !root.controller || !root.controller.loaded
                spacing: 12
                MaterialIcon {
                    Layout.alignment: Qt.AlignHCenter
                    icon: "video_library"; iconSize: 40; color: _visualPalette.videoForeground
                }
                Text {
                    objectName: "videoEmptyStateDescription"
                    Layout.fillWidth: true
                    text: root.mediaMissing ? (root.mediaRepairable
                        ? "视频插件不完整或已损坏，修复后即可播放视频并使用逐帧预览。"
                        : "安装视频插件后，即可播放视频并使用逐帧预览。")
                        : root.controller && root.controller.busy ? "正在打开视频…" : "拖入视频，或点击文件夹图标打开"
                    color: _visualPalette.videoForeground
                    font.pixelSize: Theme.fontBody
                    wrapMode: Text.WordWrap
                    horizontalAlignment: Text.AlignHCenter
                }
                PrimaryButton {
                    objectName: "installVideoPluginButton"
                    Layout.alignment: Qt.AlignHCenter
                    visible: root.mediaMissing && !root.controller.mediaInstalling
                    text: root.mediaRepairable ? "修复视频插件" : "安装视频插件"; iconName: "download"
                    onClicked: root.controller.installMediaRuntime()
                }
                Text {
                    objectName: "videoPluginInstallStatus"
                    Layout.fillWidth: true
                    visible: root.mediaMissing && text.length > 0
                        && (root.controller.mediaInstalling || (text !== "未安装" && text !== "已安装"))
                    text: root.mediaMissing ? root.controller.mediaInstallStatus : ""
                    color: _visualPalette.videoForeground
                    font.pixelSize: Theme.fontSupporting
                    wrapMode: Text.Wrap
                    horizontalAlignment: Text.AlignHCenter
                }
                AppProgressBar {
                    objectName: "videoPluginInstallProgress"
                    Layout.fillWidth: true
                    visible: root.mediaMissing && root.controller.mediaInstalling
                    value: root.mediaMissing ? root.controller.mediaInstallProgress / 100 : 0
                    indeterminate: root.mediaMissing && root.controller.mediaInstallProgress === 0
                }
                PrimaryButton {
                    objectName: "cancelVideoPluginInstallButton"
                    Layout.alignment: Qt.AlignHCenter
                    visible: root.mediaMissing && root.controller.mediaInstalling
                    text: "取消下载"; iconName: "close"; tonal: true
                    onClicked: root.controller.cancelMediaInstall()
                }
                PrimaryButton {
                    objectName: "videoEmptyOpenButton"
                    Layout.alignment: Qt.AlignHCenter
                    visible: !root.mediaMissing
                    text: "打开视频"; iconName: "folder_open"
                    onClicked: if (root.controller) root.controller.chooseFiles()
                }
            }
            MouseArea {
                id: picturePointer
                objectName: "videoPicturePointer"
                anchors.fill: parent
                enabled: videoSurface.ready
                acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                preventStealing: true
                cursorShape: videoSurface.zoomFactor > 1
                    ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor
                property point previousPoint: Qt.point(0, 0)
                onPressed: mouse => { previousPoint = Qt.point(mouse.x, mouse.y) }
                onPositionChanged: mouse => {
                    if (!pressed || videoSurface.zoomFactor <= 1) return
                    videoSurface.panX += mouse.x - previousPoint.x
                    videoSurface.panY += mouse.y - previousPoint.y
                    videoSurface.constrainPan()
                    previousPoint = Qt.point(mouse.x, mouse.y)
                }
                onWheel: wheel => {
                    const delta = wheel.angleDelta.y || wheel.pixelDelta.y
                    if (delta) videoSurface.zoomAt(Math.pow(1.2, delta / 120), wheel.x, wheel.y)
                    wheel.accepted = true
                }
                onDoubleClicked: root.controller.togglePlayback()
            }
        }
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: 8
            VideoToolbar {
                objectName: "videoPlaybackControls"
                controller: root.controller
                mode: "playback"
            }
            PrimaryButton {
                objectName: "videoCloseButton"
                Layout.preferredHeight: 30
                Layout.preferredWidth: root.width < 600 ? 32 : -1
                compact: root.width < 600
                text: "关闭视频"; iconName: "close"
                labelFontSize: Theme.fontSupporting
                glyphSize: 18
                color: hovered ? _visualPalette.navigationHover : "transparent"
                foregroundColor: _visualPalette.textSecondary
                border.width: 0
                enabled: root.controller && root.controller.playlist.length > 0
                Accessible.name: "关闭视频并清空播放列表，释放视频插件"
                onClicked: root.controller.clearPlaylist()
            }
            PrimaryButton {
                objectName: "videoFitPictureButton"
                Layout.preferredHeight: 30
                Layout.preferredWidth: root.width < 600 ? 32 : -1
                compact: root.width < 600
                text: videoSurface.zoomFactor > 1 ? Math.round(videoSurface.zoomFactor * 100) + "% · 复位" : "适应画面"
                iconName: "fit_screen"
                glyphSize: 20
                labelFontSize: Theme.fontSupporting
                color: hovered ? _visualPalette.navigationHover : "transparent"
                foregroundColor: _visualPalette.textSecondary
                border.width: 0
                enabled: videoSurface.ready
                Accessible.name: "恢复完整画面；画面上滚轮缩放，放大后拖动平移"
                onClicked: videoSurface.fitPicture()
            }
            PrimaryButton {
                objectName: "videoScreenshotButton"
                Layout.preferredHeight: 30
                Layout.preferredWidth: root.width < 600 ? 32 : -1
                compact: root.width < 600
                text: "截图"; iconName: "photo_camera"
                glyphSize: 18
                labelFontSize: Theme.fontSupporting
                color: hovered ? _visualPalette.navigationHover : "transparent"
                foregroundColor: _visualPalette.textPrimary
                border.width: 0
                enabled: videoSurface.ready && !root.captureBusy
                Accessible.name: "截取当前可见视频画面并复制到剪贴板"
                onClicked: root.captureViewport()
            }
        }
        Text {
            Layout.fillWidth: true
            visible: text.length > 0
            text: root.controller ? root.controller.message : ""
            color: _visualPalette.errorColor
            font.pixelSize: Theme.fontSupporting
            wrapMode: Text.WordWrap
        }
        VideoTimeline {
            id: videoTimeline
            objectName: "videoTimeline"
            Layout.fillWidth: true
            controller: root.controller
            onScrubStarting: {
                if (!root.viewportReported || viewportReportDelay.running) {
                    viewportReportDelay.stop()
                    root.reportPreviewViewport()
                }
            }
        }
    }
    // Keep the decorations outside the viewport captured by grabToImage().
    Rectangle {
        id: glassVideoMask
        width: videoSurface.width
        height: videoSurface.height
        radius: videoSurface.radius
        visible: false
        layer.enabled: videoSurface.layer.enabled
    }
    RoundedViewportCorners {
        x: videoSurface.x
        y: videoSurface.y
        width: videoSurface.width
        height: videoSurface.height
        visible: videoSurface.pictureAtCorners && !videoSurface.layer.enabled
        cornerRadius: videoSurface.radius
        outsideColor: _visualPalette.glassMode ? _visualPalette.surface : _visualPalette.chromeBackground
    }
    DropArea {
        anchors.fill: parent
        onEntered: drag => { drag.accepted = drag.hasUrls }
        onDropped: drop => {
            if (root.controller && drop.hasUrls) {
                root.controller.openDroppedFiles(drop.urls.map(url => url.toString()))
                drop.acceptProposedAction()
            }
        }
        Rectangle {
            anchors.fill: parent
            visible: parent.containsDrag
            color: "transparent"
            border.width: 2
            border.color: _visualPalette.primary
            radius: Theme.radiusSmall
        }
    }
    StatusToast {
        id: captureToast
        objectName: "videoCaptureToast"
        y: 18
        width: parent ? Math.min(320, parent.width - 24) : 320
    }
    Popup {
        id: listDrawer
        objectName: "videoPlaylistDrawer"
        // Keep both the popup and its shadow outside the captured video subtree.
        parent: root.Overlay.overlay || videoSurface
        padding: 10
        width: Math.min(316, Math.max(240, videoSurface.width - 20),
                        parent ? Math.max(0, parent.width - 16) : 316)
        implicitHeight: contentItem.implicitHeight + topPadding + bottomPadding
        readonly property int playlistCount: root.controller ? root.controller.playlist.length : 0
        readonly property real maxListHeight: Math.max(120, videoSurface.height - 148)
        property int dragSourceIndex: -1
        property int dropTargetIndex: -1
        property real dragPointerY: 0

        function positionPlaylistPopup() {
            const host = parent
            if (!host) return
            const surfaceBounds = videoSurface.mapToItem(host, 0, 0, videoSurface.width, videoSurface.height)
            let desiredX = surfaceBounds.x + 10
            let desiredY = surfaceBounds.y + 10
            const anchor = root.effectivePlaylistAnchor
            if (anchor && anchor.visible) {
                const anchorBounds = anchor.mapToItem(host, 0, 0, anchor.width, anchor.height)
                desiredX = anchorBounds.x
                desiredY = Math.max(anchorBounds.y + anchorBounds.height + 6, surfaceBounds.y + 8)
            }
            x = Math.max(8, Math.min(desiredX, host.width - width - 8))
            y = Math.max(8, Math.min(desiredY, host.height - height - 8))
        }
        function formatTime(seconds) {
            if (!isFinite(seconds) || seconds <= 0) return ""
            const total = Math.floor(seconds)
            const hours = Math.floor(total / 3600)
            const minutes = Math.floor(total / 60) % 60
            const secs = String(total % 60).padStart(2, "0")
            return hours > 0 ? hours + ":" + String(minutes).padStart(2, "0") + ":" + secs
                             : String(minutes).padStart(2, "0") + ":" + secs
        }
        function folderName(filePath) {
            const parts = String(filePath || "").replace(/\\/g, "/").split("/")
            return parts.length > 1 ? parts[parts.length - 2] : ""
        }
        function updateDropTarget() {
            dropTargetIndex = Math.max(0, Math.min(playlist.count - 1,
                Math.floor((dragPointerY + playlist.contentY) / (52 + playlist.spacing))))
        }
        function cancelDrag() { dragSourceIndex = -1; dropTargetIndex = -1 }

        enter: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; from: 0; to: 1; duration: Theme.motionFast }
                NumberAnimation {
                    target: listDrawer.contentItem; property: "y"
                    from: listDrawer.topPadding + 5; to: listDrawer.topPadding
                    duration: Theme.motionFast; easing.type: Easing.OutCubic
                }
            }
        }
        exit: Transition {
            ParallelAnimation {
                NumberAnimation { property: "opacity"; to: 0; duration: 100 }
                NumberAnimation {
                    target: listDrawer.contentItem; property: "y"
                    to: listDrawer.topPadding + 5; duration: 100; easing.type: Easing.InCubic
                }
            }
        }
        modal: false
        dim: false
        focus: true
        closePolicy: Popup.CloseOnEscape | (root.effectivePlaylistAnchor && root.effectivePlaylistAnchor.hovered
            ? Popup.NoAutoClose : Popup.CloseOnPressOutside)
        visible: root.visible && root.controller && root.controller.listVisible
        onOpened: {
            positionPlaylistPopup()
            let selectedIndex = -1
            for (let i = 0; i < playlistCount; ++i) {
                if (root.controller.playlist[i].selected) { selectedIndex = i; break }
            }
            playlistContent.focusRow(selectedIndex >= 0 ? selectedIndex : 0)
            playlistContent.revealKeyboardIndex()
            contentItem.forceActiveFocus()
        }
        onAboutToShow: positionPlaylistPopup()
        onAboutToHide: cancelDrag()
        onClosed: if (root.controller) root.controller.closeList()
        onHeightChanged: if (opened) positionPlaylistPopup()
        onWidthChanged: if (opened) positionPlaylistPopup()
        Connections {
            target: videoSurface
            function onWidthChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
            function onHeightChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
            function onXChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
            function onYChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
        }
        Connections {
            target: listDrawer.parent
            function onWidthChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
            function onHeightChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
        }
        Connections {
            target: root.effectivePlaylistAnchor
            function onXChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
            function onYChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
            function onWidthChanged() { if (listDrawer.opened) listDrawer.positionPlaylistPopup() }
        }
        background: AppPopupSurface {
            objectName: "videoPlaylistBackground"
            cornerRadius: Theme.radiusMedium
            fillColor: _visualPalette.glassMode ? _visualPalette.popupSurface : _visualPalette.surfaceContainerLow
            // The shared surface's opaque shadow mask is transparent in glass mode.
            layer.enabled: _visualPalette.glassMode && GraphicsInfo.api !== GraphicsInfo.Software
            layer.effect: MultiEffect {
                shadowEnabled: true
                shadowColor: _visualPalette.popupShadow
                shadowBlur: 0.65
                shadowVerticalOffset: 10
                autoPaddingEnabled: true
            }
            DropArea {
                anchors.fill: parent
                onEntered: drag => { drag.accepted = drag.hasUrls }
                onDropped: drop => {
                    if (root.controller && drop.hasUrls) {
                        root.controller.openDroppedFiles(drop.urls.map(url => url.toString()))
                        drop.acceptProposedAction()
                    }
                }
            }
        }
        contentItem: ColumnLayout {
            id: playlistContent
            readonly property var rows: root.controller ? root.controller.playlist : []
            property int keyboardIndex: -1
            property string keyboardPath: ""
            spacing: 6
            function focusRow(index) {
                keyboardIndex = rows.length ? Math.max(0, Math.min(index, rows.length - 1)) : -1
                keyboardPath = keyboardIndex < 0 ? "" : (rows[keyboardIndex].path || "")
            }
            onRowsChanged: {
                // A queued move can leave the old rows visible for several key
                // presses. Follow the file only when its new row actually arrives.
                const moved = keyboardPath ? rows.findIndex(row => row.path === keyboardPath) : -1
                focusRow(moved >= 0 ? moved : keyboardIndex)
                if (listDrawer.opened) Qt.callLater(playlistContent.revealKeyboardIndex)
            }
            function revealKeyboardIndex() {
                if (keyboardIndex >= 0) playlist.positionViewAtIndex(keyboardIndex, ListView.Contain)
            }
            function moveKeyboardIndex(direction, modifiers) {
                if (playlist.count === 0) return
                const current = Math.max(0, keyboardIndex)
                if ((modifiers & Qt.AltModifier) && playlist.count > 1
                        && root.controller && typeof root.controller.reorderVideo === "function") {
                    const next = Math.max(0, Math.min(playlist.count - 1, current + direction))
                    if (next !== current && !root.controller.busy) root.controller.reorderVideo(current, next)
                } else {
                    focusRow((current + direction + playlist.count) % playlist.count)
                }
                revealKeyboardIndex()
            }
            function selectKeyboardIndex() {
                if (!root.controller || keyboardIndex < 0 || keyboardIndex >= playlist.count) return
                const index = keyboardIndex
                // Selection can rebuild the delegates; close before switching.
                root.controller.closeList()
                root.controller.selectVideo(index)
            }
            function removeKeyboardIndex() {
                if (!root.controller || keyboardIndex < 0 || keyboardIndex >= playlist.count) return
                root.controller.removeVideo(keyboardIndex)
            }
            Keys.onUpPressed: event => { moveKeyboardIndex(-1, event.modifiers); event.accepted = true }
            Keys.onDownPressed: event => { moveKeyboardIndex(1, event.modifiers); event.accepted = true }
            Keys.onReturnPressed: event => { selectKeyboardIndex(); event.accepted = true }
            Keys.onEnterPressed: event => { selectKeyboardIndex(); event.accepted = true }
            Keys.onDeletePressed: event => { removeKeyboardIndex(); event.accepted = true }
            Keys.onEscapePressed: event => { if (root.controller) root.controller.closeList(); event.accepted = true }
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Backspace) { removeKeyboardIndex(); event.accepted = true }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                Layout.leftMargin: 2
                spacing: 6
                Text {
                    Layout.alignment: Qt.AlignVCenter
                    text: "播放列表"
                    font.pixelSize: Theme.fontSupporting
                    font.weight: Font.DemiBold
                    color: _visualPalette.textPrimary
                }
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: countLabel.implicitWidth + 12
                    implicitHeight: 18
                    visible: listDrawer.playlistCount > 0
                    radius: height / 2
                    color: _visualPalette.surfaceContainerHigh
                    Text {
                        id: countLabel
                        anchors.centerIn: parent
                        text: listDrawer.playlistCount
                        font.pixelSize: Theme.fontMicro
                        color: _visualPalette.textSecondary
                    }
                }
                Item { Layout.fillWidth: true }
                PrimaryButton {
                    objectName: "videoPlaylistAddButton"
                    enabled: !root.mediaMissing
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredHeight: 26
                    Layout.minimumHeight: 26; Layout.maximumHeight: 26
                    text: "添加"; iconName: "add"; tonal: true
                    showHoverTips: false; border.width: 0
                    labelFontSize: Theme.fontCaption; glyphSize: 15
                    onClicked: if (root.controller) root.controller.chooseFiles()
                }
                PrimaryButton {
                    objectName: "videoPlaylistClearButton"
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 26; Layout.preferredHeight: 26
                    Layout.minimumHeight: 26; Layout.maximumHeight: 26
                    visible: listDrawer.playlistCount > 0
                    text: "清空"; iconName: "delete_sweep"; compact: true; glyphSize: 16
                    showHoverTips: false; border.width: 0
                    color: hovered ? Qt.alpha(_visualPalette.errorColor, 0.14) : "transparent"
                    foregroundColor: hovered ? _visualPalette.errorColor : _visualPalette.textSecondary
                    HoverHandler {
                        id: clearTipHover
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                    }
                    AppToolTip {
                        requested: clearTipHover.hovered
                        delay: 650
                        text: "清空播放列表"
                    }
                    onClicked: if (root.controller) root.controller.clearPlaylist()
                }
                PrimaryButton {
                    objectName: "videoPlaylistCloseButton"
                    Layout.alignment: Qt.AlignVCenter
                    Layout.preferredWidth: 26; Layout.preferredHeight: 26
                    Layout.minimumHeight: 26; Layout.maximumHeight: 26
                    text: "关闭播放列表"; iconName: "close"; compact: true; glyphSize: 16
                    showHoverTips: false; border.width: 0
                    color: hovered ? _visualPalette.surfaceContainerHigh : "transparent"
                    foregroundColor: _visualPalette.textSecondary
                    onClicked: if (root.controller) root.controller.closeList()
                }
            }
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 1
                Layout.topMargin: 2; Layout.bottomMargin: 4
                color: _visualPalette.outlineVariant
            }
            ListView {
                id: playlist
                objectName: "videoPlaylist"
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? Math.min(contentHeight, listDrawer.maxListHeight) : 0
                visible: count > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                // Retain the pressed delegate while auto-scrolling beyond its viewport.
                cacheBuffer: listDrawer.dragSourceIndex >= 0
                    ? Math.max(height, Math.abs(contentY - listDrawer.dragSourceIndex * (52 + spacing)) + 52)
                    : height
                model: playlistContent.rows
                spacing: 4
                ScrollBar.vertical: ScrollBar {}
                delegate: Rectangle {
                    id: row
                    objectName: "videoPlaylistRow"
                    required property var modelData
                    required property int index
                    readonly property bool selected: !!modelData.selected
                    readonly property bool rowHovered: rowPointer.containsMouse || remove.hovered
                    readonly property bool keyboardFocused: playlistContent.activeFocus && playlistContent.keyboardIndex === index
                    readonly property bool highlighted: rowHovered || keyboardFocused
                    readonly property bool dragging: listDrawer.dragSourceIndex === index
                    readonly property string subline: {
                        const posText = listDrawer.formatTime(selected && root.controller
                            ? root.controller.position : (modelData.position || 0))
                        const dirText = listDrawer.folderName(modelData.path || "")
                        const parts = []
                        if (selected) parts.push(root.controller && root.controller.playing ? "正在播放" : "已暂停")
                        if (posText) parts.push(selected ? posText : "看到 " + posText)
                        if (dirText) parts.push(dirText)
                        return parts.join(" · ")
                    }
                    width: playlist.width
                    height: 52
                    radius: Theme.radiusSmall
                    opacity: dragging ? 0.65 : 1
                    color: _visualPalette.glassMode ? "transparent" : selected ? _visualPalette.popupSelected
                        : highlighted ? _visualPalette.popupHover : "transparent"
                    GlassListHighlight {
                        anchors.fill: parent
                        cornerRadius: row.radius
                        selected: row.selected; hovered: row.highlighted; pressed: rowPointer.pressed
                    }
                    Rectangle {
                        anchors.left: parent.left; anchors.leftMargin: 3
                        anchors.verticalCenter: parent.verticalCenter
                        width: 3; height: 20; radius: 1.5
                        color: _visualPalette.primary
                        visible: row.selected
                    }
                    Item {
                        id: rowStatus
                        anchors.left: parent.left; anchors.leftMargin: 8
                        anchors.verticalCenter: parent.verticalCenter
                        width: 24; height: 24
                        readonly property bool showHandle: playlist.count > 1 && (row.rowHovered || row.dragging)
                        MaterialIcon {
                            anchors.centerIn: parent
                            visible: rowStatus.showHandle || row.selected
                            icon: rowStatus.showHandle ? "drag_indicator"
                                : root.controller && root.controller.playing ? "pause" : "play_arrow"
                            iconSize: 16
                            color: rowStatus.showHandle ? _visualPalette.textSecondary : _visualPalette.primary
                        }
                        Text {
                            anchors.centerIn: parent
                            visible: !rowStatus.showHandle && !row.selected
                            text: String(row.index + 1).padStart(2, "0")
                            font.pixelSize: Theme.fontSmall
                            color: _visualPalette.textSecondary
                        }
                    }
                    ColumnLayout {
                        anchors.left: rowStatus.right; anchors.leftMargin: 6
                        anchors.right: remove.left; anchors.rightMargin: 6
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 2
                        Text {
                            Layout.fillWidth: true
                            text: row.modelData.name
                            color: row.selected ? _visualPalette.primary : _visualPalette.textPrimary
                            font.pixelSize: Theme.fontSupporting
                            font.weight: row.selected ? Font.DemiBold : Font.Normal
                            elide: Text.ElideMiddle
                        }
                        Text {
                            Layout.fillWidth: true
                            visible: row.subline.length > 0
                            text: row.subline
                            color: _visualPalette.textSecondary
                            font.pixelSize: Theme.fontSmall
                            elide: Text.ElideRight
                        }
                    }
                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        height: 2
                        y: row.index < listDrawer.dragSourceIndex ? 0 : row.height - height
                        color: _visualPalette.primary
                        visible: listDrawer.dragSourceIndex >= 0 && listDrawer.dropTargetIndex === row.index
                            && listDrawer.dragSourceIndex !== row.index
                    }
                    HoverHandler {
                        id: rowTipHover
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad | PointerDevice.Stylus
                    }
                    AppToolTip {
                        requested: rowTipHover.hovered && !remove.hovered && !row.dragging && text.length > 0
                        delay: 650
                        text: row.modelData.path || row.modelData.name || ""
                    }
                    MouseArea {
                        id: rowPointer
                        property real pressY: 0
                        hoverEnabled: true
                        preventStealing: true
                        cursorShape: row.dragging ? Qt.ClosedHandCursor : Qt.PointingHandCursor
                        anchors.fill: parent
                        anchors.rightMargin: 30
                        onPressed: mouse => {
                            pressY = mouse.y
                            playlistContent.focusRow(row.index)
                            playlistContent.forceActiveFocus()
                        }
                        onPositionChanged: mouse => {
                            if (!pressed) return
                            if (!row.dragging && playlist.count > 1 && Math.abs(mouse.y - pressY) > 10)
                                listDrawer.dragSourceIndex = row.index
                            if (row.dragging) {
                                listDrawer.dragPointerY = mapToItem(playlist, mouse.x, mouse.y).y
                                listDrawer.updateDropTarget()
                            }
                        }
                        onReleased: {
                            const from = row.index
                            const to = listDrawer.dropTargetIndex
                            const wasDragging = row.dragging
                            listDrawer.cancelDrag()
                            if (!root.controller) return
                            if (wasDragging) {
                                if (to >= 0 && to !== from && !root.controller.busy) {
                                    root.controller.reorderVideo(from, to)
                                }
                            } else if (containsMouse) {
                                root.controller.closeList()
                                root.controller.selectVideo(from)
                            }
                        }
                        onCanceled: listDrawer.cancelDrag()
                    }
                    PrimaryButton {
                        id: remove
                        objectName: "videoPlaylistRemoveButton"
                        anchors.right: parent.right; anchors.rightMargin: 2
                        anchors.verticalCenter: parent.verticalCenter
                        width: 26; height: 26
                        text: "移出列表"; iconName: "close"; compact: true
                        glyphSize: 16
                        showHoverTips: false; border.width: 0
                        color: hovered ? Qt.alpha(_visualPalette.errorColor, 0.14) : "transparent"
                        foregroundColor: hovered ? _visualPalette.errorColor : _visualPalette.textSecondary
                        opacity: row.rowHovered || hovered || row.keyboardFocused ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 100 } }
                        onClicked: {
                            playlistContent.focusRow(row.index)
                            playlistContent.removeKeyboardIndex()
                        }
                    }
                }
            }
            ColumnLayout {
                visible: listDrawer.playlistCount === 0
                Layout.fillWidth: true
                Layout.topMargin: 12; Layout.bottomMargin: 12
                spacing: 6
                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    width: 36; height: 36; radius: 18
                    color: _visualPalette.surfaceContainerHigh
                    MaterialIcon {
                        anchors.centerIn: parent
                        icon: "video_library"; iconSize: 18; color: _visualPalette.textSecondary
                    }
                }
                Text {
                    objectName: "videoPlaylistEmptyTitle"
                    Layout.alignment: Qt.AlignHCenter
                    text: "播放列表为空"
                    font.pixelSize: Theme.fontSupporting
                    color: _visualPalette.textPrimary
                }
                Text {
                    Layout.fillWidth: true
                    text: "点击上方添加或拖入视频文件"
                    font.pixelSize: Theme.fontSmall
                    color: _visualPalette.textSecondary
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                }
                PrimaryButton {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredHeight: 26
                    Layout.minimumHeight: 26; Layout.maximumHeight: 26
                    text: "打开视频"; iconName: "folder_open"; tonal: true
                    enabled: !root.mediaMissing
                    showHoverTips: false; border.width: 0
                    labelFontSize: Theme.fontCaption
                    glyphSize: 15
                    onClicked: if (root.controller) root.controller.chooseFiles()
                }
            }
            Text {
                visible: listDrawer.playlistCount > 0
                text: listDrawer.playlistCount > 1 ? "拖动可调整顺序 · 支持直接拖入视频" : "支持直接拖入视频添加到列表"
                color: _visualPalette.textSecondary
                font.pixelSize: Theme.fontMicro
                opacity: 0.85
                wrapMode: Text.WordWrap
                Layout.fillWidth: true
            }
        }
        Timer {
            interval: 50
            repeat: true
            running: listDrawer.dragSourceIndex >= 0
            onTriggered: {
                const direction = listDrawer.dragPointerY < 24 ? -1
                    : listDrawer.dragPointerY > playlist.height - 24 ? 1 : 0
                if (!direction) return
                playlist.contentY = Math.max(0, Math.min(Math.max(0, playlist.contentHeight - playlist.height),
                    playlist.contentY + direction * 12))
                listDrawer.updateDropTarget()
            }
        }
    }
    Shortcut {
        sequence: "Space"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.togglePlayback()
    }
    Shortcut {
        sequence: "Left"
        autoRepeat: true
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.step(-1)
    }
    Shortcut {
        sequence: "Right"
        autoRepeat: true
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.step(1)
    }
    Shortcut {
        sequence: "Shift+Left"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.step(-5)
    }
    Shortcut {
        sequence: "Shift+Right"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.step(5)
    }
    Shortcut {
        sequence: "Home"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.seek(0)
    }
    Shortcut {
        sequence: "End"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.seek(root.controller.duration)
    }
    Shortcut {
        sequence: "Shift+Z"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.fit()
    }
    Shortcut {
        sequence: "Ctrl+C"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.captureViewport()
    }
    Shortcut {
        sequence: "K"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.togglePlayback()
    }
    Shortcut {
        sequence: "L"
        enabled: root.playbackShortcutsEnabled
        onActivated: {
            if (!root.controller.playing) root.controller.play()
            else root.controller.setRate(root.controller.rate < 1 ? 1
                : root.controller.rate < 1.5 ? 1.5 : 2)
        }
    }
    Shortcut {
        sequence: "J"
        enabled: root.playbackShortcutsEnabled
        onActivated: root.controller.step(-15)
    }
    Shortcut {
        sequence: "Ctrl+O"
        enabled: root.visible && root.shortcutsEnabled && root.controller !== null
            && !videoTimeline.editingTimecode
        onActivated: root.controller.chooseFiles()
    }
}
