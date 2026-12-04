import QtQuick
import QtTest
import "../qml/components"

Item {
    id: harness
    width: 800
    height: 400
    property var bar

    QtObject {
        id: controller
        property var terminalTabs: []
        property var terminalTabGroups: []
        property string activeTerminalTabId: "first"
        property bool canCreateTerminalTab: true
        property string closedTabId: ""
        signal terminalGroupCreatedByDrop(string groupId)
        function closeTerminalTab(tabId) {
            closedTabId = tabId
            terminalTabs = terminalTabs.filter(tab => tab.tabId !== tabId)
            return true
        }
        function activateTerminalTab(tabId) { activeTerminalTabId = tabId }
    }

    Component {
        id: barComponent
        TerminalTabBar {
            width: 780
            height: vertical ? 380 : 32
        }
    }

    TestCase {
        name: "TerminalTabClose"
        when: windowShown
        function init() {
            controller.closedTabId = ""
            controller.activeTerminalTabId = "first"
            controller.terminalTabs = [
                { tabId: "first", title: "First", active: true, groupId: "" },
                { tabId: "second", title: "Second", active: false, groupId: "" }
            ]
            harness.bar = createTemporaryObject(barComponent, harness, { controller: controller })
        }
        function test_clickClose_data() {
            return [
                { tag: "horizontal-active", vertical: false, tabId: "first" },
                { tag: "horizontal-inactive", vertical: false, tabId: "second" },
                { tag: "vertical-active", vertical: true, tabId: "first" },
                { tag: "vertical-inactive", vertical: true, tabId: "second" }
            ]
        }
        function test_clickClose(data) {
            bar.vertical = data.vertical
            waitForRendering(bar)
            const button = findChild(bar, "terminalTabClose_" + data.tabId)
            verify(button !== null)
            verify(button.width > 0 && button.height > 0)
            mouseMove(button, button.width / 2, button.height / 2)
            tryCompare(button, "enabled", true)
            mouseClick(button, button.width / 2, button.height / 2)
            compare(controller.closedTabId, data.tabId)
            compare(controller.terminalTabs.length, 1)
        }
        function test_tabBody_data() {
            return [{ tag: "horizontal", vertical: false }, { tag: "vertical", vertical: true }]
        }
        function test_tabBody(data) {
            bar.vertical = data.vertical
            wait(50)
            waitForRendering(bar)
            const tab = findChild(bar, "terminalTab_second")
            mouseClick(tab, tab.width / 2, tab.height / 2)
            compare(controller.activeTerminalTabId, "second")
            mouseClick(tab, tab.width / 2, tab.height / 2, Qt.MiddleButton)
            compare(controller.closedTabId, "second")
        }
    }
}
