pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// Non-blocking UPower / tlp-pd PowerProfiles bridge backed by `alis-native power-profile --watch`.
// Replaces synchronous Quickshell.Services.UPower.PowerProfiles D-Bus calls that can stall
// Quickshell's main thread for ~15 s during cold boot while tlp-pd.service initializes.
Singleton {
    id: root

    readonly property int powerSaver: 0
    readonly property int balanced: 1
    readonly property int performance: 2

    property bool backendReady: false
    property bool available: false
    property bool hasPerformanceProfile: false
    property string degraded: ""
    property string _rawProfileName: "balanced"
    property string _testProfileOverride: ""

    readonly property string profileName: _testProfileOverride.length > 0
        ? _testProfileOverride
        : _rawProfileName
    readonly property int profile: profileName === "power-saver"
        ? powerSaver
        : (profileName === "performance" ? performance : balanced)
    readonly property bool isPowerSaver: profileName === "power-saver"
    readonly property bool isBalanced: profileName === "balanced"
    readonly property bool isPerformance: profileName === "performance"

    readonly property bool _offscreenMode: String(Quickshell.env("QT_QPA_PLATFORM") ?? "") === "offscreen"
        && String(Quickshell.env("ALIS_POWER_PROFILE_WATCH_OFFSCREEN") ?? "") !== "1"
    property bool _directFailed: false
    property int _restartBackoffMs: 1000

    function normalizeProfileName(value): string {
        if (typeof value === "number") {
            if (value === root.powerSaver) return "power-saver"
            if (value === root.performance) return "performance"
            if (value === root.balanced) return "balanced"
            return ""
        }
        const s = String(value ?? "").trim().toLowerCase()
        if (s === "power-saver" || s === "powersaver" || s === "power_saver" || s === "sav")
            return "power-saver"
        if (s === "performance" || s === "perf" || s === "prf")
            return "performance"
        if (s === "balanced" || s === "bal")
            return "balanced"
        return ""
    }

    function setProfile(value): void {
        const next = normalizeProfileName(value)
        if (!next.length)
            return
        if (next === "performance" && root.backendReady && root.available && !root.hasPerformanceProfile)
            return
        if (root._testProfileOverride.length > 0) {
            root._testProfileOverride = next
            return
        }
        if (root._offscreenMode) {
            root._rawProfileName = next
            return
        }
        if (watchProc.running) {
            watchProc.write(`set ${next}\n`)
            if (root._rawProfileName !== next)
                root._rawProfileName = next
            return
        }
        oneshotSetProc.command = root._buildCommand(["set", next])
        oneshotSetProc.running = false
        oneshotSetProc.running = true
        if (root._rawProfileName !== next)
            root._rawProfileName = next
    }

    function cycleProfile(): void {
        if (root.hasPerformanceProfile) {
            if (root.profile === root.powerSaver)
                root.setProfile(root.balanced)
            else if (root.profile === root.balanced)
                root.setProfile(root.performance)
            else
                root.setProfile(root.powerSaver)
        } else {
            root.setProfile(root.profile === root.balanced ? root.powerSaver : root.balanced)
        }
    }

    function togglePowerSaver(): void {
        root.setProfile(root.profile === root.powerSaver ? root.balanced : root.powerSaver)
    }

    function refresh(): void {
        if (root._offscreenMode)
            return
        if (watchProc.running)
            watchProc.write("refresh\n")
        else if (!restartTimer.running)
            root._startWatch()
    }

    function _buildCommand(args): var {
        if (!root._directFailed && NativeBin.ready && NativeBin.directAvailable)
            return [NativeBin.directPath, "power-profile"].concat(args)
        return [NativeBin.dispatchPath, "power-profile"].concat(args)
    }

    function _applyJsonLine(line: string): void {
        const trimmed = String(line ?? "").trim()
        if (!trimmed.startsWith("{"))
            return
        try {
            const data = JSON.parse(trimmed)
            if (typeof data.available === "boolean")
                root.available = data.available
            if (typeof data.hasPerformanceProfile === "boolean")
                root.hasPerformanceProfile = data.hasPerformanceProfile
            if (typeof data.degraded === "string")
                root.degraded = data.degraded
            const norm = root.normalizeProfileName(data.profile)
            if (norm.length > 0 && root._rawProfileName !== norm)
                root._rawProfileName = norm
            if (data.ready === true && !root.backendReady)
                root.backendReady = true
        } catch (_e) {}
    }

    function _startWatch(): void {
        if (root._offscreenMode || watchProc.running || !NativeBin.ready)
            return
        watchProc.command = root._buildCommand(["--watch"])
        watchProc.running = true
    }

    Connections {
        target: NativeBin
        function onReadyChanged(): void {
            if (NativeBin.ready)
                root._startWatch()
        }
    }

    Component.onCompleted: {
        if (root._offscreenMode) {
            root.backendReady = true
            root.available = false
            root.hasPerformanceProfile = true
            return
        }
        if (NativeBin.ready)
            root._startWatch()
    }

    Process {
        id: watchProc
        property bool startObserved: false
        property double startedAtMs: 0
        stdinEnabled: true
        running: false

        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => root._applyJsonLine(line)
        }

        onStarted: {
            startObserved = true
            startedAtMs = Date.now()
        }

        onRunningChanged: {
            if (running) {
                startObserved = false
                return
            }
            if (!startObserved && NativeBin.directAvailable && !root._directFailed) {
                root._directFailed = true
                NativeBin.markDirectFailed()
                watchProc.command = root._buildCommand(["--watch"])
                restartTimer.interval = 50
                restartTimer.restart()
            }
        }

        onExited: (exitCode, _exitStatus) => {
            if (root._offscreenMode)
                return
            if (startedAtMs > 0 && (Date.now() - startedAtMs) > 10000)
                root._restartBackoffMs = 1000
            else
                root._restartBackoffMs = Math.min(30000, root._restartBackoffMs * 2)
            if (exitCode !== 0 && NativeBin.directAvailable && !root._directFailed) {
                root._directFailed = true
                NativeBin.markDirectFailed()
                watchProc.command = root._buildCommand(["--watch"])
                restartTimer.interval = 100
                restartTimer.restart()
                return
            }
            restartTimer.interval = root._restartBackoffMs
            restartTimer.restart()
        }
    }

    Timer {
        id: restartTimer
        interval: 1000
        repeat: false
        onTriggered: {
            if (!root._offscreenMode && !watchProc.running) {
                watchProc.command = root._buildCommand(["--watch"])
                watchProc.running = true
            }
        }
    }

    Process {
        id: oneshotSetProc
        running: false
    }
}
