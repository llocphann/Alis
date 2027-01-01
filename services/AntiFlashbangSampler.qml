pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import "antiFlashbangPolicy.js" as Policy
import "../modules/abyss/looks/PowerRenderQuality.js" as PowerQuality

// Capture only small, in-memory images. This component never writes brightness.
// Prefers the persistent damage-driven Rust Wayland watcher (`alis-native screencopy --watch`)
// with dynamic burst/steady intervals over stdin and delta suppression for near-zero idle CPU,
// while preserving the oneshot `captureCommand` pipeline for custom commands, test fixtures, and fallbacks.
Scope {
    id: root
    property bool active: false
    property string outputName: ""
    property real sampleScale: .10
    property int sampleInterval: 500
    property int timeoutMs: 1200
    property bool streamMode: true
    property int minWatchIntervalMs: 0
    property real peakWeight: 0.40
    property real deltaThreshold: 0.4

    property bool _burstActive: false
    readonly property string _powerTier: PowerQuality.animationProfile(
        Appearance.powerProfile, Boolean(Config.options?.performance?.lowPower ?? false))
    readonly property int steadyWatchIntervalMs: root.minWatchIntervalMs > 0
        ? Policy.bounded(root.minWatchIntervalMs, 150, 10, 1000)
        : PowerQuality.antiFlashbangSteadyIntervalMs(root._powerTier)
    readonly property int burstWatchIntervalMs: PowerQuality.antiFlashbangBurstIntervalMs(root._powerTier)
    readonly property int effectiveWatchIntervalMs: root._burstActive
        ? Math.min(root.steadyWatchIntervalMs, root.burstWatchIntervalMs)
        : root.steadyWatchIntervalMs

    readonly property string _nativeBinPath: NativeBin.directPath
    readonly property string _nativeDispatchPath: NativeBin.dispatchPath
    readonly property bool _preferDirectNative: NativeBin.ready && NativeBin.directAvailable
    property bool _directWatchFailed: false

    readonly property list<string> _defaultCaptureCommand: ["timeout", "--kill-after=0.2s",
        String(Policy.bounded(timeoutMs, 1200, 100, 3000) / 1000) + "s", "/bin/bash", "-o", "pipefail", "-c",
        "if [ -x \"$3\" ]; then exec \"$3\" screencopy -o \"$1\" -s \"$2\" --luma; fi; grim -o \"$1\" -s \"$2\" -t ppm - | MAGICK_THREAD_LIMIT=1 magick -limit thread 1 ppm:- -colorspace Gray -format '%[fx:mean*100]' info:",
        "_", outputName, String(Policy.bounded(sampleScale, .10, .05, .50)), Quickshell.shellPath("scripts/native-dispatch")]
    property list<string> captureCommand: _defaultCaptureCommand

    readonly property bool _usingCustomCommand: {
        const a = root.captureCommand
        const b = root._defaultCaptureCommand
        if (!a || !b || a.length !== b.length)
            return true
        for (let i = 0; i < a.length; ++i) {
            if (String(a[i]) !== String(b[i]))
                return true
        }
        return false
    }
    property bool _streamFallback: false
    readonly property bool _watchActive: root.active
        && root.outputName.length > 0
        && root.streamMode
        && !root._usingCustomCommand
        && !root._streamFallback
        && String(Quickshell.env("ANTI_TEST_FRAME") ?? "").length === 0
        && String(Quickshell.env("QT_QPA_PLATFORM") ?? "") !== "offscreen"

    readonly property bool capturing: capture.busy || watchProc.running
    property real lastLightness: Number.NaN
    property real lastDurationMs: 0
    property int successes: 0
    property int failures: 0
    property int consecutiveFailures: 0
    property int generation: 0
    property bool pending: false
    signal sampled(real lightness)

    function _syncWatchInterval(): void {
        const nextMs = Math.round(root.effectiveWatchIntervalMs)
        if (watchProc.running && watchProc._lastWrittenIntervalMs !== nextMs) {
            watchProc._lastWrittenIntervalMs = nextMs
            watchProc.write(`interval ${nextMs}\n`)
        }
    }

    function triggerBurst(durationMs = 900, immediateSample = true, followupDelayMs = 0): void {
        if (!root._watchActive)
            return
        root._burstActive = true
        burstTimer.interval = Math.max(100, Math.min(2500, Math.round(Number(durationMs) || 900)))
        burstTimer.restart()
        root._syncWatchInterval()
        if (watchProc.running && immediateSample)
            watchProc.write("sample\n")
        if (followupDelayMs > 0) {
            burstFollowupTimer.interval = Math.max(16, Math.min(400, Math.round(Number(followupDelayMs) || 38)))
            burstFollowupTimer.restart()
        } else {
            burstFollowupTimer.stop()
        }
    }

    onEffectiveWatchIntervalMsChanged: root._syncWatchInterval()

    Timer {
        id: burstTimer
        interval: 900
        repeat: false
        onTriggered: {
            root._burstActive = false
            root._syncWatchInterval()
        }
    }

    Timer {
        id: burstFollowupTimer
        interval: 38
        repeat: false
        onTriggered: {
            if (root._watchActive && watchProc.running)
                watchProc.write("sample\n")
        }
    }

    function _publishSample(value: real, durationMs: real): void {
        if (!Number.isFinite(value) || value < 0 || value > 100) {
            root.failures++
            root.consecutiveFailures++
            return
        }
        root.lastDurationMs = Math.max(0, Number(durationMs) || 0)
        root.lastLightness = value
        root.successes++
        root.consecutiveFailures = 0
        root.sampled(value)
    }

    function request(delay = 0): void {
        if (!active || !outputName) return
        if (root._watchActive) {
            // Persistent watcher is listening for compositor damage; enter 33-50ms
            // 900ms transition burst immediately on focus/window/workspace/title events.
            // Delayed requests skip an immediate t=0 sample so newly opened windows
            // are verified right after their first rendered frame rather than stale dark pixels.
            if (!watchProc.running) {
                watchProc.startWatcher()
                if (delay > 0)
                    root.triggerBurst(900, false, Policy.bounded(delay, 38, 16, 400))
            } else if (delay > 0) {
                root.triggerBurst(900, false, Policy.bounded(delay, 38, 16, 400))
            } else {
                root.triggerBurst(900, true, 0)
            }
            return
        }
        pending = true
        if (capture.busy) return
        debounce.interval = Policy.bounded(delay, 0, 0, 1500)
        debounce.restart()
    }
    function reset(): void {
        generation++
        pending = false
        root._burstActive = false
        burstTimer.stop()
        burstFollowupTimer.stop()
        debounce.stop();watchdog.stop();capture.running = false
        watchProc.stopWatcher()
        root._streamFallback = false
        lastLightness = Number.NaN
        consecutiveFailures = 0
        if (active) {
            if (root._watchActive)
                watchProc.startWatcher()
            else
                request()
        }
    }
    onActiveChanged: reset()
    onOutputNameChanged: reset()
    onSampleScaleChanged: if (watchProc.running) reset()
    on_UsingCustomCommandChanged: {
        if (root._usingCustomCommand && watchProc.running) {
            watchProc.stopWatcher()
            if (root.active && root.outputName.length > 0)
                root.request()
        }
    }
    Component.onCompleted: {
        if (active) {
            if (root._watchActive)
                watchProc.startWatcher()
            else
                request()
        }
    }

    Process {
        id: watchProc
        property int watchGeneration: -1
        property real lastEventAt: 0
        property bool startObserved: false
        property int _lastWrittenIntervalMs: -1
        stdinEnabled: true
        function _buildWatchCommand(): var {
            const exe = (root._preferDirectNative && !root._directWatchFailed)
                ? root._nativeBinPath
                : root._nativeDispatchPath
            return [
                exe,
                "screencopy",
                "--watch",
                "--luma",
                "-o", root.outputName,
                "-s", String(Policy.bounded(root.sampleScale, .10, .05, .50)),
                "--min-interval-ms", String(Math.round(root.effectiveWatchIntervalMs)),
                "--heartbeat-ms", "0",
                "--delta-threshold", String(Policy.bounded(root.deltaThreshold, 0.4, 0, 5)),
                "--peak-weight", String(Policy.bounded(root.peakWeight, 0.40, 0, 1))
            ]
        }
        function startWatcher(): void {
            if (!root._watchActive) return
            watchGeneration = root.generation
            lastEventAt = Date.now()
            startObserved = false
            _lastWrittenIntervalMs = Math.round(root.effectiveWatchIntervalMs)
            command = _buildWatchCommand()
            running = false
            running = true
        }
        function stopWatcher(): void {
            watchGeneration = -1
            _lastWrittenIntervalMs = -1
            if (running)
                running = false
        }
        onStarted: {
            startObserved = true
        }
        onRunningChanged: {
            if (running) {
                startObserved = false
                return
            }
            if (!startObserved && root.active && watchGeneration === root.generation
                    && root._preferDirectNative && !root._directWatchFailed) {
                root._directWatchFailed = true
                startWatcher()
            }
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => {
                if (!root._watchActive || watchProc.watchGeneration !== root.generation)
                    return
                const trimmed = String(line ?? "").trim()
                if (!trimmed.length)
                    return
                const nowMs = Date.now()
                const dt = watchProc.lastEventAt > 0 ? Math.max(0, nowMs - watchProc.lastEventAt) : 0
                watchProc.lastEventAt = nowMs
                const value = Number(trimmed)
                root._publishSample(value, dt)
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (!root.active || watchGeneration !== root.generation || root._usingCustomCommand)
                return
            if (exitCode !== 0 && root._preferDirectNative && !root._directWatchFailed) {
                root._directWatchFailed = true
                startWatcher()
                return
            }
            // If persistent watch is unavailable or died unexpectedly, fall back seamlessly
            // to the oneshot capture pipeline without dropping protection.
            root._streamFallback = true
            root.request(0)
        }
    }

    Timer {
        id: periodic
        interval: Math.max(Policy.bounded(root.sampleInterval, 500, 250, 3000),
            root.consecutiveFailures > 0 ? Math.min(10000, 1000 * root.consecutiveFailures) : 0)
        running: root.active && root.outputName.length > 0 && !root._watchActive
        repeat: true
        onTriggered: root.request()
    }
    Timer {
        id: debounce
        onTriggered: {
            if (!root.active || !root.outputName || root._watchActive || capture.busy) return
            root.pending = false
            capture.captureGeneration = root.generation
            capture.startObserved = false
            capture.timedOut = false
            capture.startedAt = Date.now()
            capture.exitObserved = false;capture.streamObserved = false
            capture.sampleText = "";capture.finalized = false
            capture.busy = true
            capture.running = true
        }
    }
    Timer {
        id: watchdog
        interval: Policy.bounded(root.timeoutMs, 1200, 100, 3000)
        onTriggered: {
            capture.timedOut = true
            capture.running = false
        }
    }
    Process {
        id: capture
        property int captureGeneration: -1
        property bool startObserved: false
        property bool timedOut: false
        property real startedAt: 0
        property bool exitObserved: false
        property bool streamObserved: false
        property bool finalized: false
        property int sampleExitCode: -1
        property string sampleText: ""
        property bool busy: false
        command: root.captureCommand
        stdout: StdioCollector {
            onStreamFinished: {
                capture.sampleText = text
                capture.streamObserved = true
                capture.finish()
            }
        }
        onStarted: { startObserved = true;watchdog.restart() }
        onRunningChanged: {
            if (!running && !startObserved) {
                watchdog.stop();busy = false;finalized = true
                if (captureGeneration === root.generation && root.active) {
                    root.failures++;root.consecutiveFailures++
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            watchdog.stop()
            sampleExitCode = exitCode;exitObserved = true
            finish()
        }
        function finish(): void {
            // Stream completion and process exit are independent callbacks.
            if (finalized || !exitObserved || !streamObserved) return
            finalized = true
            busy = false
            if (!root.active || captureGeneration !== root.generation) {
                if (root.active && root.pending && !root._watchActive) Qt.callLater(() => root.request())
                return
            }
            const dur = Date.now() - startedAt
            const text = sampleText.trim(), value = text.length ? Number(text) : Number.NaN
            if (sampleExitCode === 0 && !timedOut && Number.isFinite(value) && value >= 0 && value <= 100) {
                root._publishSample(value, dur)
            } else {
                root.failures++;root.consecutiveFailures++
            }
            if (root.pending && root.consecutiveFailures === 0 && !root._watchActive) Qt.callLater(() => root.request())
            else root.pending = false
        }
    }
}
