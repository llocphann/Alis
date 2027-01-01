pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// Native Rust zwlr_layer_shell_v1 + wp_viewporter + wl_shm layer surface manager.
// Offloads transparent exclusive-zone reservations, workarea guard, Anti-Flashbang
// optical veil, and static blurred Backdrop off Qt/EGL swapchains into a single
// ~1.5 MiB helper process (`alis-native layer-helper`).
// Set ALIS_NATIVE_LAYER_HELPER=0 (or run QT_QPA_PLATFORM=offscreen) to force QML PanelWindow fallbacks.
Singleton {
    id: root

    readonly property bool enabled: String(Quickshell.env("ALIS_NATIVE_LAYER_HELPER") ?? "1") !== "0"
        && String(Quickshell.env("QT_QPA_PLATFORM") ?? "") !== "offscreen"
        && String(Quickshell.env("WAYLAND_DISPLAY") ?? "").length > 0
        && !root._unavailable

    property bool ready: false
    property bool _unavailable: false
    readonly property bool active: root.enabled && root.ready

    property var _surfaces: ({})
    property int _consecutiveCrashes: 0
    property double _lastStartMs: 0
    property bool _directFailed: false

    readonly property string _nativeBinPath: String(Quickshell.shellPath("native/bin/alis-native")).replace(/^file:\/\//, "")
    readonly property string _nativeDispatchPath: String(Quickshell.shellPath("scripts/native-dispatch")).replace(/^file:\/\//, "")
    readonly property bool _preferDirectNative: {
        const backend = String(Quickshell.env("ALIS_NATIVE_BACKEND") ?? "").trim()
        const customDir = String(Quickshell.env("ALIS_NATIVE_BIN_DIR") ?? "").trim()
        return (backend === "" || backend === "rust" || backend === "auto") && customDir === ""
    }

    signal frameCommitted(string surfaceId, real alpha)
    signal backdropReady(string surfaceId)
    signal surfaceFallback(string surfaceId, string reason)

    function _ensureStarted(): void {
        if (!root.enabled || helperProc.running || restartTimer.running || !NativeBin.ready)
            return
        helperProc.startObserved = false
        helperProc.command = (NativeBin.directAvailable && !root._directFailed)
            ? [NativeBin.directPath, "layer-helper"]
            : [NativeBin.dispatchPath, "layer-helper"]
        helperProc.running = true
    }
    Connections {
        target: NativeBin
        function onReadyChanged(): void {
            if (NativeBin.ready && root.enabled)
                root._ensureStarted()
        }
    }

    function _sendJson(obj): void {
        if (!helperProc.running || !root.ready)
            return
        try {
            helperProc.write(JSON.stringify(obj) + "\n")
        } catch (_e) {}
    }

    function _replayAll(): void {
        const keys = Object.keys(root._surfaces)
        for (let i = 0; i < keys.length; ++i) {
            const spec = root._surfaces[keys[i]]
            if (spec)
                root._sendJson(Object.assign({ op: "upsert" }, spec))
        }
    }

    function upsert(spec): void {
        if (!spec || !spec.id)
            return
        root._surfaces[spec.id] = spec
        if (!root.enabled)
            return
        if (!helperProc.running)
            root._ensureStarted()
        if (root.ready)
            root._sendJson(Object.assign({ op: "upsert" }, spec))
    }

    function remove(id: string): void {
        if (!id)
            return
        if (id in root._surfaces)
            delete root._surfaces[id]
        if (root.ready && helperProc.running)
            root._sendJson({ op: "remove", id: id })
    }

    Component.onCompleted: {
        if (root.enabled)
            root._ensureStarted()
    }

    Component.onDestruction: {
        if (helperProc.running) {
            try { helperProc.write("{\"op\":\"quit\"}\n") } catch (_e) {}
            helperProc.running = false
        }
    }

    Process {
        id: helperProc
        property bool startObserved: false
        stdinEnabled: true
        running: false

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => {
                const trimmed = String(line ?? "").trim()
                if (!trimmed.startsWith("{"))
                    return
                try {
                    const msg = JSON.parse(trimmed)
                    if (msg.event === "ready") {
                        if (msg.viewporter === false) {
                            // Compositor lacks wp_viewporter: fall back cleanly to QML PanelWindows.
                            root._unavailable = true
                            root.ready = false
                            helperProc.running = false
                            return
                        }
                        root.ready = true
                        root._replayAll()
                    } else if (msg.event === "frameCommitted") {
                        root.frameCommitted(String(msg.id ?? ""), Number(msg.alpha) || 0)
                    } else if (msg.event === "backdropReady") {
                        root.backdropReady(String(msg.id ?? ""))
                    } else if (msg.event === "fallback") {
                        root.surfaceFallback(String(msg.id ?? ""), String(msg.reason ?? ""))
                    }
                } catch (_e) {}
            }
        }

        onStarted: {
            startObserved = true
            root._lastStartMs = Date.now()
        }

        onRunningChanged: {
            if (running) {
                startObserved = false
                return
            }
            if (!startObserved && root.enabled) {
                root.ready = false
                if (NativeBin.directAvailable && !root._directFailed) {
                    root._directFailed = true
                    NativeBin.markDirectFailed()
                    restartTimer.interval = 50
                    restartTimer.restart()
                } else {
                    root._unavailable = true
                }
            }
        }

        onExited: (exitCode, _exitStatus) => {
            root.ready = false
            if (!root.enabled)
                return
            if (exitCode !== 0 && NativeBin.directAvailable && !root._directFailed) {
                root._directFailed = true
                NativeBin.markDirectFailed()
                restartTimer.interval = 100
                restartTimer.restart()
                return
            }
            const uptimeMs = root._lastStartMs > 0 ? (Date.now() - root._lastStartMs) : 0
            if (uptimeMs > 10000)
                root._consecutiveCrashes = 0
            else
                root._consecutiveCrashes++
            if (root._consecutiveCrashes >= 3) {
                console.warn("[NativeLayerBridge] layer-helper exited repeatedly; falling back to QML PanelWindows")
                root._unavailable = true
                return
            }
            restartTimer.interval = Math.min(5000, 300 * root._consecutiveCrashes)
            restartTimer.restart()
        }
    }

    Timer {
        id: restartTimer
        interval: 300
        repeat: false
        onTriggered: root._ensureStarted()
    }
}
