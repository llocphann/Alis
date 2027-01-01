pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import Quickshell.Wayland
import qs.services

// Zero-latency click-through compositor optical shield (`WlrLayer.Overlay`).
// Uses native Rust wl_shm 1x1 + wp_viewporter via NativeLayerBridge (4 bytes RAM,
// 0 EGL swapchain VRAM) with exact wl_surface::frame commit acknowledgements, and
// falls back seamlessly to a QML PanelWindow when ALIS_NATIVE_LAYER_HELPER=0 or offscreen.
Scope {
    id: root
    property var targetScreen: null
    property real veilOpacity: 0.0
    property bool paintDeferred: false
    readonly property bool visible: root.targetScreen !== null
    readonly property bool veilActive: root.veilOpacity > 0.002
    readonly property bool veilPainting: root.veilActive && !root.paintDeferred
    readonly property string outputName: String(root.targetScreen?.name ?? "")
    readonly property string surfaceId: outputName.length > 0 ? ("veil:" + outputName) : ""
    readonly property bool useNativeLayer: NativeLayerBridge.enabled && surfaceId.length > 0
    property string _lastNativeSurfaceId: ""
    property bool _pendingCommit: false
    property real _pendingAlpha: 0.0
    signal frameCommitted(real committedAlpha)

    function _syncNative(): void {
        if (root._lastNativeSurfaceId.length > 0 && root._lastNativeSurfaceId !== root.surfaceId) {
            NativeLayerBridge.remove(root._lastNativeSurfaceId)
            root._lastNativeSurfaceId = ""
        }
        if (!root.useNativeLayer)
            return
        root._lastNativeSurfaceId = root.surfaceId
        const effAlpha = root.veilActive ? Math.max(0, Math.min(0.88, root.veilOpacity)) : 0.0
        NativeLayerBridge.upsert({
            id: root.surfaceId,
            kind: "veil",
            output: root.outputName,
            namespace: "alis:anti-flashbang-veil",
            layer: "overlay",
            alpha: effAlpha,
            deferred: root.paintDeferred,
            visible: root.targetScreen !== null
        })
    }

    onVeilOpacityChanged: {
        root._pendingAlpha = root.veilActive ? Math.max(0, Math.min(0.88, root.veilOpacity)) : 0.0
        root._pendingCommit = true
        root._syncNative()
    }
    onPaintDeferredChanged: root._syncNative()
    onTargetScreenChanged: root._syncNative()
    onUseNativeLayerChanged: {
        if (root.useNativeLayer) root._syncNative()
        else if (root._lastNativeSurfaceId.length > 0) {
            NativeLayerBridge.remove(root._lastNativeSurfaceId)
            root._lastNativeSurfaceId = ""
        } else if (root.surfaceId.length > 0) {
            NativeLayerBridge.remove(root.surfaceId)
        }
    }
    Component.onCompleted: root._syncNative()
    Component.onDestruction: {
        if (root._lastNativeSurfaceId.length > 0)
            NativeLayerBridge.remove(root._lastNativeSurfaceId)
        else if (root.surfaceId.length > 0)
            NativeLayerBridge.remove(root.surfaceId)
    }

    Connections {
        target: NativeLayerBridge
        enabled: root.useNativeLayer
        function onFrameCommitted(sid: string, alpha: real): void {
            if (sid === root.surfaceId) {
                root._pendingCommit = false
                root.frameCommitted(alpha)
            }
        }
    }

    Loader {
        active: !root.useNativeLayer && root.targetScreen !== null
        sourceComponent: PanelWindow {
            screen: root.targetScreen
            visible: root.targetScreen !== null
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.namespace: "alis:anti-flashbang-veil"
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
            mask: Region {}
            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            Rectangle {
                id: veilRect
                objectName: "antiFlashbangVeilRect"
                anchors.fill: parent
                visible: root.veilPainting
                color: "#000000"
                opacity: root.paintDeferred ? 0.0 : Math.max(0, Math.min(0.88, root.veilOpacity))
            }

            Connections {
                target: veilRect.Window.window
                enabled: root._pendingCommit && veilRect.Window.window !== null
                function onFrameSwapped(): void {
                    root._pendingCommit = false
                    root.frameCommitted(root._pendingAlpha)
                }
            }
        }
    }
}
