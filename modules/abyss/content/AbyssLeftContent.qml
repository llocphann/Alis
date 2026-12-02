import QtQuick
import Quickshell
import qs.modules.sidebarLeft

Item {
    id: root
    property string outputName: ""
    property var participant: null
    readonly property real preferredContentHeight: sidebar.preferredContentHeight
    readonly property real minimumUsefulWidth: sidebar.minimumUsefulWidth
    readonly property real minimumUsefulHeight: sidebar.minimumUsefulHeight
    signal closeRequested()
    function handleEscape(): bool {
        return sidebar.handleEscape()
    }
    SidebarLeftContent {
        id:sidebar
        anchors.fill: parent
        sidebarWidth: root.width
        sidebarPadding: 8
        screenWidth: root.participant?.width ?? 1920
        screenHeight: root.participant?.height ?? 1080
        panelScreen: Quickshell.screens.find(s => s.name === root.outputName) ?? null
        externalConnectedSurface: true
        panelVisible: root.participant?.open ?? true
    }
}
