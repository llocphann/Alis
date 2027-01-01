pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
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
        ?? (root.kind === "cheatsheet" ? 1100 : root.kind === "session" ? 660 : 640)
    readonly property real desiredHeight: feature?.desiredHeight
        ?? (root.kind === "cheatsheet" ? 750 : root.kind === "session" ? 448 : 740)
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
        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && status !== Loader.Ready
        sourceComponent: root.kind === "session" ? session : root.kind === "cheatsheet" ? cheatsheet : update
        onLoaded: {
            if (root.participant?.open) {
                Qt.callLater(() => {
                    if (typeof root !== "undefined" && root && root.participant?.open)
                        root.focusPrimarySurface()
                })
            }
        }
    }
    Component { id: session; SessionScreen { embeddedHost: root } }
    Component { id: cheatsheet; Cheatsheet { embeddedHost: root } }
    Component { id: update; ShellUpdateOverlay { embeddedHost: root } }
}
