pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtQuick.Layouts
import qs
import qs.services
import qs.modules.common
import qs.modules.bar
import qs.modules.bar.weather
import qs.modules.mediaControls
import qs.modules.abyss.looks
import "../../common/functions/PopupFocus.js" as PopupFocus

// Rehost the mature popup contents, including Events, ThinkFan and Equalizer.
FocusScope {
    id: root
    // The host supplies the semantic kind after Loader construction. Blank is
    // deliberately neutral: Media must never be an implicit construction or
    // unknown-kind fallback because that produces a one-frame Media flash.
    property string kind: ""
    property string outputName: ""
    property var participant: null
    readonly property string attachedEdge: String(
        root.participant?.edge ?? root.participant?.geometry?.edge ?? "top")
    readonly property bool attachedVertical:
        attachedEdge === "left" || attachedEdge === "right"
    // Wi-Fi, Bluetooth and Utilities share one hover/focus lease. This keeps
    // icon→popup hand-off timing consistent and avoids a second dismissal timer.
    property bool autoDismissOnIdle: true
    property int idleDismissDelay: 650
    readonly property int effectiveIdleDismissDelay:
        (root.kind === "dockAppMenu" && GlobalStates.abyssPopupTransient) ? 260 : root.idleDismissDelay
    readonly property bool hoverDismissEnabled: root.autoDismissOnIdle
        && ["wifi","bluetooth","utilities","launcher","dockAppMenu"].includes(root.kind)
    readonly property bool triggerHovered: root.participant?.triggerHovered ?? false
    readonly property bool editorFocusHeld: root.activeFocus && root.Window.active
        && PopupFocus.editableDescendant(root.Window.window?.activeFocusItem, root)
    property bool peerHovered: false
    readonly property bool _effectivePeerHovered: root.kind !== "dockAppMenu"
        && !Boolean(root.participant?.floatingPopup)
        && (root.peerHovered || Boolean(root.participant?.peerHovered ?? false))
    readonly property bool bodyHovered: root.enabled && popupHover.hovered
    signal closeRequested()

    function refreshIdleDismiss(): void {
        const ctrl = root.participant?.controller ?? null
        const pid = String(root.participant?.identity ?? "popup")
        if (!root.hoverDismissEnabled || !root.enabled) {
            idleDismiss.stop()
            const entry = ctrl?._fifoHoverState?.[pid]
            if (ctrl && ctrl.clearHoverSurface && !(entry && entry.closing))
                ctrl.clearHoverSurface(pid)
            return
        }
        if (root.kind === "dockAppMenu") {
            if (ctrl && ctrl.clearHoverSurface)
                ctrl.clearHoverSurface(pid)
            if (root.triggerHovered || popupHover.hovered || root.editorFocusHeld)
                idleDismiss.stop()
            else
                idleDismiss.restart()
            return
        }
        if (root.triggerHovered || popupHover.hovered || root.editorFocusHeld || root._effectivePeerHovered) {
            idleDismiss.stop()
            if (ctrl && ctrl.cancelHoverSurfaceClose)
                ctrl.cancelHoverSurfaceClose(pid)
            if (ctrl && ctrl.noteHoverSurfaceActive)
                ctrl.noteHoverSurfaceActive(pid, !root.editorFocusHeld)
        } else {
            if (ctrl && ctrl.noteHoverSurfaceLeave)
                ctrl.noteHoverSurfaceLeave(pid, true, true)
            idleDismiss.restart()
        }
    }

    Component.onCompleted: Qt.callLater(root.refreshIdleDismiss)
    Component.onDestruction: {
        const ctrl = root.participant?.controller ?? null
        const pid = String(root.participant?.identity ?? "popup")
        if (ctrl && ctrl.clearHoverSurface)
            ctrl.clearHoverSurface(pid)
    }
    onKindChanged: root.refreshIdleDismiss()
    onEnabledChanged: root.refreshIdleDismiss()
    onTriggerHoveredChanged: root.refreshIdleDismiss()
    onEditorFocusHeldChanged: root.refreshIdleDismiss()
    on_EffectivePeerHoveredChanged: root.refreshIdleDismiss()

    HoverHandler {
        id: popupHover
        parent: root.participant?.hoverParent ?? root
        enabled: root.enabled
        onHoveredChanged: root.refreshIdleDismiss()
    }

    Timer {
        id: idleDismiss
        interval: root.effectiveIdleDismissDelay
        repeat: false
        onTriggered: {
            if (root.hoverDismissEnabled && root.enabled
                    && !root.triggerHovered && !popupHover.hovered && !root.editorFocusHeld && !root._effectivePeerHovered) {
                if (root.kind === "dockAppMenu") {
                    root.closeRequested()
                    return
                }
                const ctrl = root.participant?.controller ?? null
                const pid = String(root.participant?.identity ?? "popup")
                if (ctrl && ctrl.requestHoverSurfaceClose) {
                    ctrl.requestHoverSurfaceClose(pid, () => {
                        if (root.hoverDismissEnabled && root.enabled
                                && !root.triggerHovered && !popupHover.hovered && !root.editorFocusHeld && !root._effectivePeerHovered)
                            root.closeRequested()
                    })
                } else {
                    root.closeRequested()
                }
            }
        }
    }
    // Read only on explicit diagnostic IPC; no extra handler or sampling loop.
    function hoverProbePoint(): var {
        return popupHover.hovered
            ? ({x:popupHover.point.scenePosition.x,y:popupHover.point.scenePosition.y}) : null
    }
    readonly property var feature: content.item
    readonly property var featureContent: feature?.contentItem ?? feature
    readonly property bool contentReady: root.kind.length > 0
        && content.status === Loader.Ready
        && content.item !== null
        && (root.kind === "dockAppMenu"
            || ((root.featureContent?.implicitWidth ?? 0) > 1
                && (root.featureContent?.implicitHeight ?? 0) > 1))
    readonly property real desiredWidth: featureContent?.implicitWidth || 390
    readonly property real desiredHeight: featureContent?.implicitHeight || 300
    readonly property bool keyboardFocus: kind === "clock" && (feature?.keyboardFocus ?? false)
    Loader {
        id: content
        anchors.fill: parent
        sourceComponent: root.kind === "clock" ? calendar : root.kind === "battery" ? battery
            : root.kind === "resources" ? resources : root.kind === "weather" ? weather
            : root.kind === "utilities" ? utilities
            : root.kind === "launcher" ? launcher
            : root.kind === "dockAppMenu" ? dockAppMenu
            : ["wifi","bluetooth"].includes(root.kind) ? network
            : root.kind === "audio" ? audio
            : root.kind === "media" ? media
            : null
    }
    Component { id: calendar; ClockCalendarPopup { embeddedHost: root } }
    Component { id: battery; BatteryPopup { embeddedHost: root } }
    Component { id: resources; ResourcesPopup { embeddedHost: root } }
    Component {
        id: weather
        WeatherPopupContent {
            compact: (root.participant?.width ?? 1920) < compactBreakpoint
            verticalLayout: root.attachedVertical
        }
    }
    Component { id: media; BarMediaPopup { onCloseRequested: root.closeRequested() } }
    Component { id: utilities; AbyssUtilitiesPopup { outputName: root.outputName; onCloseRequested: root.closeRequested() } }
    Component { id: launcher; AbyssLauncherControlsPopup {} }
    Component { id: dockAppMenu; AbyssDockAppMenuPopup {} }
    Component {
        id: network
        AbyssNetworkPopup {
            kind: root.kind
            // AbyssPopupContent owns the shared Wi-Fi/Bluetooth/Utilities lease.
            autoDismissOnIdle: false
            triggerHovered: root.triggerHovered
            onCloseRequested: root.closeRequested()
        }
    }
    Component {
        id: audio
        ColumnLayout {
            implicitWidth: 350
            AbyssLabel { text: "Volume" }
            AbyssSlider { Layout.fillWidth: true;value:Audio.value;onMoved:Audio.setSinkVolume(value) }
            AbyssButton { text:"Mute";onClicked:Audio.toggleMute() }
        }
    }
}
