pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import qs.modules.sessionScreen
import qs.modules.cheatsheet
import qs.modules.shellUpdate

FocusScope {
    id: root
    property string kind: GlobalStates.sessionOpen ? "session"
        : GlobalStates.cheatsheetOpen ? "cheatsheet"
        : ShellUpdates.overlayOpen ? "update"
        : "session"
    property string outputName: ""
    property var participant: null
    readonly property var feature: content.item
    readonly property real desiredWidth: feature?.desiredWidth
        ?? (root.kind === "cheatsheet" ? 1100 : root.kind === "session" ? 550 : 640)
    readonly property real desiredHeight: feature?.desiredHeight
        ?? (root.kind === "cheatsheet" ? 750 : root.kind === "session" ? 600 : 700)
    readonly property bool contentReady: content.status === Loader.Ready && (feature?.contentReady ?? true)
    signal closeRequested()
    function handleEscape(): bool {
        if (feature && typeof feature.handleEscape === "function")
            return feature.handleEscape()
        return false
    }
    function focusPrimarySurface(): void {
        if (feature && typeof feature.focusPrimarySurface === "function")
            feature.focusPrimarySurface()
        else if (feature && typeof feature.forceActiveFocus === "function")
            feature.forceActiveFocus()
        else
            root.forceActiveFocus()
    }
    Loader {
        id: content
        anchors.fill: parent
        sourceComponent: root.kind === "session" ? session : root.kind === "cheatsheet" ? cheatsheet : update
    }
    Component { id: session; SessionScreen { embeddedHost: root } }
    Component { id: cheatsheet; Cheatsheet { embeddedHost: root } }
    Component { id: update; ShellUpdateOverlay { embeddedHost: root } }
}
