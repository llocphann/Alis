pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.services

// Keep gapless tiled clients distinguishable from fullscreen while family
// reservations are replaced or restored after fullscreen. Fullscreen clients
// ignore this transparent buffer; it never takes input.
Scope {
    id: root
    property bool guarded: false
    Variants {
        model: Quickshell.screens
        Scope {
            id: guardScope
            required property var modelData
            readonly property string outputName: String(modelData?.name ?? "")
            readonly property string surfaceId: "guard:" + outputName
            readonly property bool useNativeLayer: NativeLayerBridge.enabled && outputName.length > 0

            FamilyWorkAreaHold {
                id: hold
                guarded: root.guarded || GameMode.hasFullscreenOnOutput(guardScope.outputName)
            }

            function _syncNative(): void {
                if (!useNativeLayer)
                    return
                NativeLayerBridge.upsert({
                    id: surfaceId,
                    kind: "reservation",
                    output: outputName,
                    namespace: "alis:family-workarea-guard",
                    layer: "top",
                    edge: "top",
                    thickness: 3,
                    exclusiveZone: hold.retained ? 3 : 0,
                    ignoreExclusion: true,
                    visible: true
                })
            }

            Connections {
                target: hold
                function onRetainedChanged(): void { guardScope._syncNative() }
            }
            onUseNativeLayerChanged: {
                if (useNativeLayer) _syncNative()
                else if (surfaceId.length > 0) NativeLayerBridge.remove(surfaceId)
            }
            onOutputNameChanged: _syncNative()
            Component.onCompleted: _syncNative()
            Component.onDestruction: {
                if (surfaceId.length > 0)
                    NativeLayerBridge.remove(surfaceId)
            }

            Loader {
                active: !guardScope.useNativeLayer
                sourceComponent: PanelWindow {
                    screen: guardScope.modelData
                    visible: true
                    color: "transparent"
                    exclusionMode: ExclusionMode.Ignore
                    // GameMode's Niri size heuristic tolerates two logical pixels.
                    // Existing fullscreen clients ignore exclusive zones.
                    exclusiveZone: hold.retained ? 3 : 0
                    implicitHeight: 3
                    anchors { top: true; left: true; right: true }
                    WlrLayershell.namespace: "alis:family-workarea-guard"
                    WlrLayershell.layer: WlrLayer.Top
                    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                    mask: Region {}
                }
            }
        }
    }
}
