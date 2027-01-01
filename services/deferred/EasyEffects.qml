pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.services

/**
 * Handles EasyEffects active state and presets.
 */
Singleton {
    id: root

    property bool available: false
    property bool active: false
    property bool nativeInstalled: false
    property bool _legacyGApplication: false
    property bool _pendingUnbypass: false
    property bool _starting: false
    property int _startupProbeAttempts: 0
    readonly property string nativeDispatchPath:
        FileUtils.trimFileProtocol(Directories.scriptPath) + "/native-dispatch"
    readonly property bool uiDemand: GlobalStates.sidebarRightOpen

    function fetchAvailability() {
        if (whichProc.running || flatpakInfoProc.running) return
        whichProc.running = true
    }

    function fetchActiveState() {
        if (!root.available) {
            root.active = false
            return
        }
        if (root.nativeInstalled) {
            if (nativeStatusProc.running) return
            nativeStatusProc.running = true
            return
        }
        if (flatpakPsProc.running) return
        flatpakPsProc.running = true
    }

    function disable() {
        if (!root.available) return
        root.active = false
        if (root.nativeInstalled) {
            if (pkillProc.running) return
            pkillProc.running = true
        } else {
            if (flatpakKillProc.running) return
            flatpakKillProc.running = true
        }
    }

    // Both native quick-toggle and settings UI launches must share the same
    // child-scoped AUDIO-I01 guard. Starting a GUI for an already-running
    // EasyEffects daemon cannot retrofit that daemon's existing PipeWire nodes.
    function openSettings() {
        if (!root.available) return
        if (root.nativeInstalled) {
            if (Quickshell.env("ALIS_AUDIO_I01_LOCK_QUANTUM") !== "0") {
                const runner = FileUtils.trimFileProtocol(Directories.scriptPath)
                    + "/audio/easyeffects-quantum-guard.sh"
                ShellExec.execDetachedArgs(["/usr/bin/bash", runner, "easyeffects"], "EasyEffects")
            } else {
                ShellExec.execDetachedArgs(["/usr/bin/env", "easyeffects"], "EasyEffects")
            }
        } else {
            ShellExec.execDetachedArgs(["/usr/bin/env", "flatpak", "run", "com.github.wwmm.easyeffects"], "EasyEffects")
        }
    }

    function enable() {
        if (!root.available) return
        root._starting = true
        root._pendingUnbypass = true
        root._startupProbeAttempts = 0
        if (root._legacyGApplication) {
            if (root.nativeInstalled) {
                if (Quickshell.env("ALIS_AUDIO_I01_LOCK_QUANTUM") !== "0") {
                    const runner = FileUtils.trimFileProtocol(Directories.scriptPath)
                        + "/audio/easyeffects-quantum-guard.sh"
                    ShellExec.execDetachedArgs(["/usr/bin/bash", runner, "easyeffects", "--gapplication-service"], "EasyEffects Service")
                } else {
                    ShellExec.execDetachedArgs(["/usr/bin/env", "easyeffects", "--gapplication-service"], "EasyEffects Service")
                }
            } else {
                ShellExec.execDetachedArgs(["/usr/bin/env", "flatpak", "run", "com.github.wwmm.easyeffects", "--gapplication-service"], "EasyEffects Service")
            }
        } else if (root.nativeInstalled) {
            // AUDIO-I01: owner A/B confirmed stable quantum and no online-clip pops.
            // Apply only when Alis starts a native EasyEffects process.
            // Set ALIS_AUDIO_I01_LOCK_QUANTUM=0 before Quickshell starts to opt out.
            if (Quickshell.env("ALIS_AUDIO_I01_LOCK_QUANTUM") !== "0") {
                const runner = FileUtils.trimFileProtocol(Directories.scriptPath)
                    + "/audio/easyeffects-quantum-guard.sh"
                ShellExec.execDetachedArgs(["/usr/bin/bash", runner, "easyeffects", "--service-mode"], "EasyEffects Service")
            } else {
                ShellExec.execDetachedArgs(["/usr/bin/env", "easyeffects", "--service-mode"], "EasyEffects Service")
            }
        } else {
            ShellExec.execDetachedArgs(["/usr/bin/env", "flatpak", "run", "com.github.wwmm.easyeffects", "--service-mode"], "EasyEffects Service")
        }
        startupProbeTimer.restart()
        refreshStateTimer.restart()
    }

    function toggle() {
        if (root.active) {
            root.disable()
        } else {
            root.enable()
        }
    }

    Timer {
        id: initTimer
        interval: 1200
        repeat: false
        onTriggered: {
            root.fetchAvailability()
            root.fetchActiveState()
        }
    }

    Timer {
        id: refreshStateTimer
        interval: 900
        repeat: false
        onTriggered: root.fetchActiveState()
    }

    Timer {
        id: startupProbeTimer
        interval: 250
        repeat: true
        running: false
        onTriggered: {
            if (!root._starting || root.active || root._startupProbeAttempts >= 16) {
                startupProbeTimer.stop()
                root._starting = false
                if (!root.active)
                    root._pendingUnbypass = false
                return
            }
            root._startupProbeAttempts += 1
            root.fetchActiveState()
        }
    }

    onActiveChanged: {
        if (root.active) {
            root._starting = false
            startupProbeTimer.stop()
            if (root._pendingUnbypass) {
                root._pendingUnbypass = false
                if (!nativeUnbypassProc.running)
                    nativeUnbypassProc.running = true
            }
        }
    }

    Timer {
        id: statePollTimer
        interval: root.uiDemand ? 5000 : 30000
        repeat: true
        // Poll quickly only while a control surface can display the state. When
        // EasyEffects is active in the background, keep a slow verification
        // cadence so an external stop is eventually reflected without waking a
        // subprocess every five seconds for the entire desktop session.
        running: Config.ready && root.available && (root.uiDemand || root.active)
        onTriggered: root.fetchActiveState()
    }

    Component.onCompleted: {
        if (Config.ready) {
            initTimer.start()
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) {
                initTimer.start()
            }
        }
    }

    Connections {
        target: GlobalStates
        function onSidebarRightOpenChanged(): void {
            if (GlobalStates.sidebarRightOpen)
                root.fetchActiveState()
        }
    }

    Process {
        id: legacyFlagProbeProc
        running: false
        command: ["/usr/bin/env", "easyeffects", "--help"]
        stdout: StdioCollector {
            id: legacyFlagCollector
            onStreamFinished: {
                const help = String(legacyFlagCollector.text ?? "")
                root._legacyGApplication = !help.includes("--service-mode") && help.includes("--gapplication-service")
            }
        }
    }

    Process {
        id: whichProc
        running: false
        command: ["/usr/bin/env", "sh", "-c", "command -v easyeffects >/dev/null 2>&1"]
        onExited: (exitCode, _exitStatus) => {
            if (exitCode === 0) {
                root.nativeInstalled = true
                root.available = true
                if (!legacyFlagProbeProc.running)
                    legacyFlagProbeProc.running = true
                Qt.callLater(() => root.fetchActiveState())
            } else {
                root.nativeInstalled = false
                flatpakInfoProc.running = true
            }
        }
    }

    Process {
        id: flatpakInfoProc
        running: false
        command: ["/usr/bin/env", "flatpak", "info", "com.github.wwmm.easyeffects"]
        onExited: (exitCode, exitStatus) => {
            root.nativeInstalled = false
            root.available = (exitCode === 0)
            if (root.available)
                Qt.callLater(() => root.fetchActiveState())
            else
                root.active = false
        }
    }

    Process {
        id: nativeStatusProc
        running: false
        command: [root.nativeDispatchPath, "easyeffects-status"]
        onExited: (exitCode, _exitStatus) => {
            root.active = (exitCode === 0)
        }
    }

    Process {
        id: nativeUnbypassProc
        running: false
        command: [root.nativeDispatchPath, "easyeffects-unbypass"]
    }

    Process {
        id: flatpakPsProc
        running: false
        command: ["/usr/bin/env", "flatpak", "ps", "--columns=application"]
        stdout: StdioCollector {
            id: flatpakPsCollector
            onStreamFinished: {
                const t = (flatpakPsCollector.text ?? "")
                root.active = t.split("\n").some(l => l.trim() === "com.github.wwmm.easyeffects")
            }
        }
    }

    Process {
        id: pkillProc
        running: false
        command: ["/usr/bin/env", "pkill", "-x", "easyeffects"]
        onExited: (_exitCode, _exitStatus) => refreshStateTimer.restart()
    }

    Process {
        id: flatpakKillProc
        running: false
        command: ["/usr/bin/env", "flatpak", "kill", "com.github.wwmm.easyeffects"]
        onExited: (_exitCode, _exitStatus) => refreshStateTimer.restart()
    }
}
