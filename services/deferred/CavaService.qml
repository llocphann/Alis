pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services
import "../../modules/abyss/looks/PowerRenderQuality.js" as PowerQuality

// Single cava process shared across all visualizers (waveform/spectrum widgets,
// media player cards, lock screen, background visualizer, etc).
//
// Before this service, every CavaProcess instance spawned its own subprocess
// even though they all read the same PipeWire stream with identical config —
// 2+ cava processes idle-running at ~1.4% CPU each. See #160.
//
// Consumers subscribe()/unsubscribe() to drive lifecycle. While `_subscribers > 0`
// one process runs; bars are broadcast via the `points` property.
//
// Framerate, sensitivity, sample count and channel layout are global, so a
// single process satisfies every consumer with identical output.
Singleton {
    id: root

    property int _legacySubscribers: 0
    property var _sampleRequests: []
    property int _nextSampleRequestId: 1
    property bool _suppressConfigRestart: false
    property int _generationBars: 0
    property int _processBars: 0
    property int _warmBars: 0
    property bool _pendingConfigGeneration: false
    property string _generationConfigText: ""
    property string _processConfigText: ""
    property bool _forceRestart: false
    readonly property int _subscribers: _legacySubscribers + _sampleRequests.length
    readonly property bool active: _subscribers > 0

    // SplitParser already gives us a JS array per frame. Keep that identity
    // through the shared service instead of converting every CAVA frame into a
    // typed QML sequence before broadcasting it to consumers.
    property var points: []
    property real normalizationCeiling: 100
    property real _rawNormalizationCeiling: 100
    property bool audioSignalActive: false
    signal framePublished()
    // Real PipeWire streams frequently peak in the 20-100 range even though
    // cava's ASCII output can represent 0-1000. Keep silence restrained without
    // flattening ordinary playback to a one-pixel line.
    readonly property real normalizationFloor: 20

    readonly property string configPath: FileUtils.trimFileProtocol(Directories.cache) + "/cava_config.txt"
    readonly property string scriptPath: FileUtils.trimFileProtocol(Directories.scriptPath) + "/cava/generate_config.sh"
    readonly property string nativeDispatchPath: NativeBin.dispatchPath
    readonly property bool _useDirectNative: NativeBin.ready && NativeBin.directAvailable
    readonly property string runnerPath: FileUtils.trimFileProtocol(Directories.scriptPath) + "/cava/run.sh"

    // Mirror CavaProcess's previous config schema reading, extended with
    // 3-tier power-profile caps and per-subscriber `{ maxFps, bars, mono }` low-cost mode.
    readonly property int requestedFramerate: Math.max(15, Math.min(165,
        Number(Config.options?.appearance?.cava?.framerate ?? 30)))
    readonly property int _subscriberMaxFps: {
        if (root._legacySubscribers > 0 || root._sampleRequests.length === 0)
            return 0
        let maxFps = 0
        for (let i = 0; i < root._sampleRequests.length; ++i) {
            const fps = Number(root._sampleRequests[i].maxFps ?? 0)
            if (!Number.isFinite(fps) || fps <= 0)
                return 0
            maxFps = Math.max(maxFps, Math.round(fps))
        }
        return maxFps
    }
    readonly property bool _allSubscribersMono: {
        if (root._legacySubscribers > 0 || root._sampleRequests.length === 0)
            return false
        for (let i = 0; i < root._sampleRequests.length; ++i) {
            if (root._sampleRequests[i].mono !== true)
                return false
        }
        return true
    }
    readonly property bool _allSubscribersLowCost: root._subscriberMaxFps > 0 || root._allSubscribersMono
    readonly property int _powerCappedFramerate: Appearance.lowPowerMode
        ? Math.min(24, root.requestedFramerate)
        : PowerQuality.cavaMaxFramerate(Appearance.powerProfile, root.requestedFramerate)
    readonly property int cfgFramerate: root._subscriberMaxFps > 0
        ? Math.max(10, Math.min(root._powerCappedFramerate, root._subscriberMaxFps))
        : root._powerCappedFramerate
    readonly property int cfgSensitivity: Config.options?.appearance?.cava?.sensitivity ?? 100
    readonly property int cfgBars: Config.options?.appearance?.cava?.bars ?? 0
    readonly property bool cfgStereo: root._allSubscribersMono
        ? false
        : (Config.options?.appearance?.cava?.stereo ?? true)
    readonly property int requestedBars: {
        let requested = 0
        for (let i = 0; i < root._sampleRequests.length; ++i)
            requested = Math.max(requested, root._sampleRequests[i].bars ?? 0)
        return requested
    }
    readonly property int effectiveBars: {
        let count = root.cfgBars > 0
            ? Math.max(2, Math.round(root.cfgBars))
            : (root._allSubscribersLowCost && root.requestedBars > 0
                ? Math.min(320, Math.max(8, root.requestedBars))
                : Math.min(320, Math.max(64, root.requestedBars, root._warmBars)))
        if (root.cfgStereo && count % 2 !== 0)
            count++
        return count
    }

    readonly property string playerDesktopEntry: {
        const player = MprisController.playingPlayer ?? MprisController.activePlayer
        return player?.desktopEntry || player?.identity || "__alis_music_player__"
    }
    readonly property string playerTrackTitle: {
        const player = MprisController.playingPlayer ?? MprisController.activePlayer
        return player?.trackTitle || ""
    }

    function _afterSubscriptionChange(wasActive: bool): void {
        if (!wasActive && root.active) {
            stopDebounce.stop()
            frameClear.stop()
            if (!cavaProc.running)
                root._generateConfig()
            else if (root._pendingConfigGeneration)
                configRestart.restart()
        } else if (wasActive && !root.active) {
            stopDebounce.restart()
        }
    }

    function _normalizeSubSpec(requestedBarsOrOpts): var {
        if (requestedBarsOrOpts && typeof requestedBarsOrOpts === "object") {
            return {
                bars: Math.max(0, Math.round(Number(requestedBarsOrOpts.bars) || 0)),
                maxFps: Math.max(0, Math.round(Number(requestedBarsOrOpts.maxFps) || 0)),
                mono: requestedBarsOrOpts.mono === true
            }
        }
        return {
            bars: Math.max(0, Math.round(Number(requestedBarsOrOpts) || 0)),
            maxFps: 0,
            mono: false
        }
    }

    function subscribe(requestedBars): int {
        const wasActive = root.active
        if (requestedBars === undefined) {
            root._legacySubscribers++
            root._afterSubscriptionChange(wasActive)
            return 0
        }

        const requestId = root._nextSampleRequestId++
        const previousBars = root.effectiveBars
        const previousFps = root.cfgFramerate
        const previousStereo = root.cfgStereo
        const spec = root._normalizeSubSpec(requestedBars)
        const next = root._sampleRequests.slice()
        next.push({
            id: requestId,
            bars: spec.bars,
            maxFps: spec.maxFps,
            mono: spec.mono
        })
        root._suppressConfigRestart = true
        root._sampleRequests = next
        root._suppressConfigRestart = false
        root._afterSubscriptionChange(wasActive)
        if (wasActive && root.active && (root.effectiveBars !== previousBars
                || root.cfgFramerate !== previousFps || root.cfgStereo !== previousStereo))
            root._scheduleConfigRefresh()
        return requestId
    }

    function updateSubscription(requestId: int, requestedBars): void {
        if (requestId <= 0)
            return
        const previousBars = root.effectiveBars
        const previousFps = root.cfgFramerate
        const previousStereo = root.cfgStereo
        const spec = root._normalizeSubSpec(requestedBars)
        const current = root._sampleRequests.find(request => request.id === requestId)
        if (!current || (current.bars === spec.bars && (current.maxFps ?? 0) === spec.maxFps && Boolean(current.mono) === spec.mono))
            return
        const next = root._sampleRequests.map(request =>
            request.id === requestId
                ? { id: request.id, bars: spec.bars, maxFps: spec.maxFps, mono: spec.mono }
                : request)
        root._suppressConfigRestart = true
        root._sampleRequests = next
        root._suppressConfigRestart = false
        if (root.active && (root.effectiveBars !== previousBars
                || root.cfgFramerate !== previousFps || root.cfgStereo !== previousStereo))
            root._scheduleConfigRefresh()
    }

    function unsubscribe(requestId): void {
        const wasActive = root.active
        const previousBars = root.effectiveBars
        const previousFps = root.cfgFramerate
        const previousStereo = root.cfgStereo
        if (requestId === undefined || requestId === 0) {
            root._legacySubscribers = Math.max(0, root._legacySubscribers - 1)
        } else {
            root._suppressConfigRestart = true
            root._sampleRequests = root._sampleRequests.filter(request => request.id !== requestId)
            root._suppressConfigRestart = false
        }
        root._afterSubscriptionChange(wasActive)
        if (wasActive && root.active && (root.effectiveBars !== previousBars
                || root.cfgFramerate !== previousFps || root.cfgStereo !== previousStereo))
            root._scheduleConfigRefresh()
    }

    // Resolve changes while the current analyzer stays alive. Only different
    // complete config bytes (or a genuinely stalled stream) need a restart.
    onCfgFramerateChanged: root._scheduleConfigRefresh()
    onCfgSensitivityChanged: root._scheduleConfigRefresh()
    onCfgStereoChanged: root._scheduleConfigRefresh()
    onEffectiveBarsChanged: if (!root._suppressConfigRestart) root._scheduleConfigRefresh()
    onPlayerDesktopEntryChanged: root._scheduleSourceRefresh()
    onPlayerTrackTitleChanged: root._scheduleSourceRefresh()

    function _scheduleConfigRefresh(): void {
        root._pendingConfigGeneration = true
        if (root.active) {
            configRestart.restart()
        }
    }

    function _scheduleSourceRefresh(): void {
        root._pendingConfigGeneration = true
        if (root.active) {
            sourceRefresh.restart()
        }
    }

    function _publishFrame(parsed): void {
        // Wave renderers stretch short input across their full width. The raw
        // stream contract is one value per configured bar, so reject anything
        // that is not a complete frame for the running process configuration.
        if (parsed.length !== root._processBars)
            return

        // A healthy raw CAVA process emits complete frames continuously,
        // including silence. Refresh the watchdog only after a complete frame;
        // if the selected PipeWire/Pulse source stalls, regenerate the config
        // and resolve the source again instead of leaving an invisible EQ.
        // Do NOT clear _forceRestart here: a sink switch needs it to survive until _startGeneratedConfig().
        dataWatchdog.restart()

        let peak = 0
        let sum = 0
        let frameChanged = parsed.length !== root.points.length
        for (let i = 0; i < parsed.length; ++i) {
            const value = parsed[i]
            peak = Math.max(peak, value)
            sum += value
            if (!frameChanged && value !== root.points[i])
                frameChanged = true
        }

        const average = sum / parsed.length
        const hasSignal = peak >= 2 || average >= 0.35
        const target = Math.max(root.normalizationFloor, peak * 1.15)
        const decayed = (!frameChanged && !hasSignal && !root.audioSignalActive)
            ? root._rawNormalizationCeiling
            : (target >= root._rawNormalizationCeiling
                ? target
                : Math.max(root.normalizationFloor, root._rawNormalizationCeiling * 0.995))
        const nextCeiling = Math.abs(decayed - root.normalizationFloor) < 0.25
            ? root.normalizationFloor
            : decayed
        root._rawNormalizationCeiling = nextCeiling
        const ceilingRises = nextCeiling > root.normalizationCeiling
        const ceilingChanged = ceilingRises
            || Math.abs(nextCeiling - root.normalizationCeiling) >= Math.max(0.25, root.normalizationCeiling * 0.01)
            || (nextCeiling === root.normalizationFloor && root.normalizationCeiling > root.normalizationFloor)

        // Canvas.Threaded may paint as soon as either binding changes. Raise
        // the ceiling before stronger points, and lower it only after weaker
        // points, so no paint can pair a loud frame with a stale low ceiling.
        if (ceilingRises && ceilingChanged)
            root.normalizationCeiling = nextCeiling

        if (frameChanged)
            root.points = parsed

        if (!ceilingRises && ceilingChanged)
            root.normalizationCeiling = nextCeiling

        if (hasSignal) {
            signalRelease.stop()
            root.audioSignalActive = true
        } else if (root.audioSignalActive && !signalRelease.running) {
            signalRelease.restart()
        }
        if (frameChanged || ceilingChanged || hasSignal)
            root.framePublished()
    }

    property bool _pendingRestart: false

    function _generateConfig(): void {
        if (!root.active)
            return
        if (configGen.running) {
            root._pendingConfigGeneration = true
            return
        }
        if (configRestart.running || sourceRefresh.running)
            return
        root._pendingConfigGeneration = false
        root._generationBars = root.effectiveBars
        configGen.running = true
    }

    function _startGeneratedConfig(): void {
        if (!root.active)
            return
        if (root._pendingConfigGeneration || configGen.running
                || configRestart.running || sourceRefresh.running) {
            root._generateConfig()
            return
        }
        root._processBars = root._generationBars
        root._processConfigText = root._generationConfigText
        root._warmBars = root._generationBars
        root._forceRestart = false
        cavaProc.running = true
    }

    Connections {
        target: MprisController
        function onTrackChanged(): void {
            root._scheduleSourceRefresh()
        }
        function onIsPlayingChanged(): void {
            if (MprisController.isPlaying)
                root._scheduleSourceRefresh()
        }
        function onAnyAudioPlayingChanged(): void {
            if (MprisController.anyAudioPlaying)
                root._scheduleSourceRefresh()
        }
    }

    Connections {
        target: Audio
        function onActivePlaybackSignatureChanged(): void {
            if (Audio.hasActivePlayback)
                root._scheduleSourceRefresh()
        }
        function onSinkChanged(): void {
            if (root.active) {
                root._forceRestart = true
                root._scheduleSourceRefresh()
            }
        }
        function onRawSinkChanged(): void {
            if (root.active) {
                root._forceRestart = true
                root._scheduleSourceRefresh()
            }
        }
    }

    Timer {
        id: sourceRefresh
        interval: 800
        repeat: false
        onTriggered: if (root.active) configRestart.restart()
    }

    Timer {
        id: signalRelease
        interval: 1800
        repeat: false
        onTriggered: {
            root.audioSignalActive = false
            if (root.active && (MprisController.anyAudioPlaying || Audio.hasActivePlayback))
                root._scheduleSourceRefresh()
        }
    }

    // Port Serpantinum's no-data recovery idea into the shared Alis service.
    // Zero-amplitude frames still refresh this timer; it only fires when the
    // process itself stops producing valid frames while a consumer is active.
    Timer {
        id: dataWatchdog
        interval: 2400
        repeat: false
        onTriggered: {
            if (root.active && cavaProc.running) {
                root._forceRestart = true
                configRestart.restart()
            }
        }
    }

    Timer {
        id: frameClear
        interval: 2600
        repeat: false
        onTriggered: {
            if (!root.active && !cavaProc.running) {
                root.points = []
                root._rawNormalizationCeiling = root.normalizationFloor
                root.normalizationCeiling = root.normalizationFloor
            }
        }
    }

    Timer {
        id: configRestart
        interval: 300
        onTriggered: root._generateConfig()
    }

    // Defer process teardown so brief unsubscribe/subscribe cycles
    // (e.g. panel close + immediate reopen) don't churn the subprocess.
    Timer {
        id: stopDebounce
        interval: 800
        repeat: false
        onTriggered: {
            if (!root.active) {
                root._pendingRestart = false
                root._pendingConfigGeneration = false
                root._forceRestart = false
                configRestart.stop()
                sourceRefresh.stop()
                configGen.running = false
                cavaProc.running = false
                root._warmBars = 0
                signalRelease.stop()
                root.audioSignalActive = false
                frameClear.restart()
            }
        }
    }

    Process {
        id: configGen
        running: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        environment: ({
            CAVA_TRACK_TITLE: root.playerTrackTitle
        })
        command: ["/usr/bin/bash", root.scriptPath, root.configPath,
            String(root.cfgFramerate), String(root.cfgSensitivity),
            String(root._generationBars), String(root.cfgStereo),
            root.playerDesktopEntry, "--print-config"]
        function _finalizeConfigGen(): void {
            if (_finalized)
                return
            _finalized = true
            configGenFlushTimer.stop()
            const code = _exitCode
            if (!root.active) {
                root._pendingConfigGeneration = true
                return
            }
            if (root._pendingConfigGeneration || configRestart.running || sourceRefresh.running) {
                root._generateConfig()
            } else if (code === 0 && generatedConfig.text.length > 0) {
                root._generationConfigText = generatedConfig.text
                if (!cavaProc.running) {
                    root._startGeneratedConfig()
                } else if (root._forceRestart || root._generationConfigText !== root._processConfigText) {
                    root._pendingRestart = true
                    cavaProc.running = false
                }
            } else {
                // A failed refresh must not tear down a healthy current stream.
                // Retry at the existing source debounce cadence while demanded.
                if (!cavaProc.running) {
                    signalRelease.restart()
                    frameClear.restart()
                }
                root._scheduleSourceRefresh()
            }
        }
        onRunningChanged: {
            if (configGen.running) {
                configGen._exited = false
                configGen._exitCode = -1
                configGen._stdoutDone = false
                configGen._finalized = false
                configGenFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: generatedConfig
            onStreamFinished: {
                configGen._stdoutDone = true
                if (configGen._exited)
                    configGen._finalizeConfigGen()
            }
        }
        onExited: (code, status) => {
            configGen._exited = true
            configGen._exitCode = code
            if (configGen._stdoutDone)
                configGen._finalizeConfigGen()
            else
                configGenFlushTimer.restart()
        }
    }

    Timer {
        id: configGenFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (configGen._exited && !configGen._finalized)
                configGen._finalizeConfigGen()
        }
    }

    Process {
        id: cavaProc
        running: false
        command: root._useDirectNative
            ? ["/usr/bin/bash", "-c",
                "if [[ ! -v PIPEWIRE_PROPS && ! -v PIPEWIRE_LATENCY ]]; then export PIPEWIRE_PROPS='{ node.latency = null }'; fi; exec \"$1\" audio spectrum -p \"$2\"",
                "alis-cava", NativeBin.directPath, root.configPath]
            : ["/usr/bin/bash", "-c",
                "if [ -x \"$1\" ]; then exec \"$1\" audio-spectrum -p \"$3\"; else exec /usr/bin/bash \"$2\" -p \"$3\"; fi",
                "alis-cava", root.nativeDispatchPath, root.runnerPath, root.configPath]
        onRunningChanged: {
            if (running) {
                dataWatchdog.restart()
            } else {
                dataWatchdog.stop()
                if (root._pendingRestart && root.active) {
                    root._pendingRestart = false
                    root._startGeneratedConfig()
                } else if (root.active) {
                    signalRelease.restart()
                    root._scheduleSourceRefresh()
                } else if (!root.active) {
                    signalRelease.stop()
                    root.audioSignalActive = false
                    frameClear.restart()
                }
            }
        }
        stdout: SplitParser {
            onRead: data => {
                // SplitParser already gives us one frame-sized string. Reuse
                // the split array itself as the numeric frame instead of
                // allocating a second parsed[] array at CAVA framerate.
                const parsed = data.split(";")
                let writeIndex = 0
                for (let i = 0; i < parsed.length; ++i) {
                    const value = parseFloat(parsed[i])
                    if (!isNaN(value))
                        parsed[writeIndex++] = value
                }
                parsed.length = writeIndex
                root._publishFrame(parsed)
            }
        }
    }
}
