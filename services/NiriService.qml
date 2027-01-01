pragma Singleton

pragma ComponentBehavior: Bound

import QtCore
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs.modules.common
import qs.services

Singleton {
    id: root

    readonly property string socketPath: Quickshell.env("NIRI_SOCKET")
    readonly property string nativeDispatchPath: Quickshell.shellPath("scripts/native-dispatch")

    property var workspaces: ({})
    property var allWorkspaces: []
    property int focusedWorkspaceIndex: 0
    property string focusedWorkspaceId: ""
    property var currentOutputWorkspaces: []
    property string currentOutput: ""
    readonly property bool actionReady: requestSocket.connected

    // Touchpad runtime toggle state (Niri v26.12+ ToggleTouchpad / TouchpadToggled)
    property int niriCompositorMajor: 0
    property int niriCompositorMinor: 0
    readonly property bool niriV2612Compositor: niriCompositorMajor > 26
        || (niriCompositorMajor === 26 && niriCompositorMinor >= 12)
    property bool touchpadRuntimeDisabled: false
    property bool touchpadRuntimeKnown: false
    signal touchpadToggled(bool enabled)

    // Config load status (updated from ConfigLoaded event)
    property bool configLoaded: false
    property bool configLoadFailed: false
    property string configError: ""
    property var overviewHotCornersGlobal: ["topLeft"]
    property var overviewHotCornersByOutput: ({})
    property var overviewHotCornerOverrides: ({})
    property bool overviewHotCornersReady: false
    property string overviewHotCornersError: ""
    property bool _overviewHotCornersRefreshQueued: false
    property string windowTransitionStyle: "standard"
    property real animationSlowdown: 1.0
    property real openScreenWidth: 0
    property real openScreenHeight: 0
    property real bottomEdgeInset: 0
    property string liquidSurfaceColor: ""
    property string liquidAccentColor: ""
    property real liquidSurfaceOpacity: 1.0
    property bool animationStateLoaded: false
    property real _lastAttemptedOpenScreenWidth: -1
    property real _lastAttemptedOpenScreenHeight: -1
    property real _lastAttemptedBottomEdgeInset: -1
    property string _lastAttemptedLiquidTheme: ""
    property real _lastAttemptedLiquidOpacity: -1
    property bool _openScreenWidthSyncQueued: false
    property bool _openScreenHeightSyncQueued: false
    property bool _bottomEdgeInsetSyncQueued: false
    property bool _liquidThemeSyncQueued: false
    property bool _liquidOpacitySyncQueued: false
    property bool _powerTransitionSyncQueued: false
    property string _testPowerProfileOverride: ""
    readonly property bool _powerSaverFadeActive: _testPowerProfileOverride.length > 0
        ? _testPowerProfileOverride === "power-saver"
        : (PowerProfileBridge.isPowerSaver
            || Boolean(Config.options?.performance?.lowPower ?? false))
    readonly property bool powerSaverFadeOverrideActive: root._powerSaverFadeActive
        && Boolean(typeof Persistent !== "undefined" && Persistent?.ready && Persistent.states?.niri?.powerSaverFadeOverride)
    on_PowerSaverFadeActiveChanged: root.schedulePowerProfileWindowTransitionSync()
    readonly property real _configuredAbyssSurfaceOpacity: {
        const raw = Number(Config.options?.abyss?.surface?.opacity ?? 0.78)
        if (!Number.isFinite(raw))
            return 1.0
        return Math.round(Math.max(0.0, Math.min(1.0, raw)) * 1000) / 1000
    }
    on_ConfiguredAbyssSurfaceOpacityChanged: root.scheduleLiquidOpacitySync()
    property var _abyssBottomEdgeInsetsByOutput: ({})
    property bool animationsEnabled: true
    property bool windowOpenAnimationEnabled: true
    property bool windowCloseAnimationEnabled: true
    property int windowOpenDurationMs: 950
    property int windowCloseDurationMs: 950
    readonly property bool abyssLiquidWindowTransition: animationsEnabled && windowTransitionStyle === "abyss-liquid"
    readonly property bool abyssLiquidWindowOpenActive: abyssLiquidWindowTransition && windowOpenAnimationEnabled
    readonly property bool abyssLiquidWindowCloseActive: abyssLiquidWindowTransition && windowCloseAnimationEnabled
    property bool _animationStateRefreshQueued: false

    onOutputsChanged: {
        root._lastAttemptedOpenScreenWidth = -1
        root._lastAttemptedOpenScreenHeight = -1
        root._lastAttemptedBottomEdgeInset = -1
        root.syncOpenScreenWidth()
        root.syncOpenScreenHeight()
        root.scheduleBottomEdgeInsetSync()
    }
    onWindowTransitionStyleChanged: {
        root._lastAttemptedOpenScreenWidth = -1
        root._lastAttemptedOpenScreenHeight = -1
        root._lastAttemptedBottomEdgeInset = -1
        root._lastAttemptedLiquidTheme = ""
        root._lastAttemptedLiquidOpacity = -1
        root.syncOpenScreenWidth()
        root.syncOpenScreenHeight()
        root.scheduleBottomEdgeInsetSync()
        root.scheduleLiquidThemeSync()
        root.scheduleLiquidOpacitySync()
    }

    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready) {
                root.scheduleLiquidOpacitySync()
                root.schedulePowerProfileWindowTransitionSync()
            }
        }
    }

    Connections {
        target: typeof Persistent !== "undefined" ? Persistent : null
        ignoreUnknownSignals: true
        function onReadyChanged(): void {
            if (typeof Persistent !== "undefined" && Persistent?.ready)
                root.schedulePowerProfileWindowTransitionSync()
        }
    }

    Connections {
        target: Appearance.colors
        function onColLayer0BaseChanged(): void { root.scheduleLiquidThemeSync() }
        function onColPrimaryChanged(): void { root.scheduleLiquidThemeSync() }
    }

    Connections {
        target: Appearance.m3colors
        function onM3backgroundChanged(): void { root.scheduleLiquidThemeSync() }
        function onM3primaryChanged(): void { root.scheduleLiquidThemeSync() }
    }

    signal configLoadFinished(bool ok, string error)

    property var outputs: ({})
    property var windows: []
    property bool polkitDialogWindowOpen: false
    // Initial WindowsChanged has arrived, including an authoritative empty list.
    // Do not treat the pre-event [] as proof that cached previews are orphaned.
    property bool windowListReady: false
    property var displayScales: ({})
    property var mruWindowIds: []
    property var activeWindow: null  // Currently focused window object
    readonly property bool _hideWorkspaceWindows: Config.options?.screenRecord?.hideWorkspaceWindows === true
    property var _rawWindows: []
    on_HideWorkspaceWindowsChanged: _publishVisibleWindows(true)

    function _publishVisibleWindows(emitOrder: bool): void {
        if (root._hideWorkspaceWindows) {
            windows = []
            activeWindow = null
        } else {
            windows = root._rawWindows
            activeWindow = root._rawWindows.find(window => window.is_focused) ?? null
        }
        if (emitOrder)
            windowOrderChanged()
    }

    readonly property int windowListUpdateIntervalMs: (GameMode.active
        ? (Config.options?.gameMode?.niriWindowListUpdateIntervalMsGameMode ?? 200)
        : (Config.options?.gameMode?.niriWindowListUpdateIntervalMs ?? 50))

    property bool inOverview: false
    readonly property bool singleWindowFullWidthEnabled: Config.options?.compositor?.autoExpandSingleTilingWindow ?? false

    property int currentKeyboardLayoutIndex: 0
    property var keyboardLayoutNames: []
    readonly property bool hasMultipleKeyboardLayouts: keyboardLayoutNames.length > 1
    // Tracks which workspaces have their single window auto-maximized
    property var _autoMaximizedWs: ({})

    signal windowUrgentChanged
    // Emitted only when membership or a spatial/matching key changes. Consumers
    // that order windows must not rebuild for title-only event-stream churn.
    signal windowOrderChanged
    signal windowLayoutsChanged
    signal windowOpened(var window)
    signal windowClosed(var window)
    // Immediate zero-batch transition signals for latency-critical consumers
    // (e.g. pre-emptive Anti-Flashbang dimming before animations finish).
    signal windowFocusImmediate(var windowId, var window)
    signal workspaceActivatedImmediate(var workspaceId, string outputName)
    signal windowTitleChangedImmediate(var window)
    // Note: activeWindowChanged signal is auto-generated by the activeWindow property

    onSingleWindowFullWidthEnabledChanged: {
        if (!singleWindowFullWidthEnabled) {
            _autoMaximizedWs = ({})
            return
        }
    }

    DankSocket {
        id: eventStreamSocket
        path: root.socketPath
        connected: CompositorService.isNiri

        onConnectionStateChanged: {
            if (connected) {
                send('"EventStream"')
                fetchOutputs()
                refreshOverviewHotCorners()
                refreshAnimationState()
            } else {
                root.windowListReady = false
            }
        }

        parser: SplitParser {
            onRead: line => {
                try {
                    const event = JSON.parse(line)
                    handleNiriEvent(event)
                } catch (e) {
                    console.warn("NiriService: Failed to parse event:", line, e)
                }
            }
        }
    }

    DankSocket {
        id: requestSocket
        path: root.socketPath
        connected: CompositorService.isNiri
        onConnectedChanged: {
            if (connected && root.niriCompositorMajor === 0 && !niriVersionProbeProcess.running)
                niriVersionProbeProcess.running = true
        }
    }

    Process {
        id: niriVersionProbeProcess
        running: CompositorService.isNiri && (root.socketPath ?? "").length > 0
        command: ["niri", "msg", "version"]
        stdout: StdioCollector {
            id: niriVersionCollector
            onStreamFinished: {
                const raw = String(niriVersionCollector.text ?? "")
                const compMatch = raw.match(/Compositor version:\s*(\d+)\.(\d+)/)
                if (compMatch) {
                    root.niriCompositorMajor = Number(compMatch[1])
                    root.niriCompositorMinor = Number(compMatch[2])
                }
            }
        }
    }

    Process {
        id: fetchOutputsProcess
        command: ["niri", "msg", "-j", "outputs"]

        stdout: StdioCollector {
            id: fetchOutputsCollector
            onStreamFinished: {
                try {
                    const outputsData = JSON.parse(fetchOutputsCollector.text)
                    outputs = outputsData
                    console.info("NiriService: Loaded", Object.keys(outputsData).length, "outputs")
                    updateDisplayScales()
                    if (root._rawWindows.length > 0) {
                        root._rawWindows = sortWindowsByLayout(root._rawWindows)
                    }
                    _publishVisibleWindows(true)
                    root.syncOpenScreenWidth()
                } catch (e) {
                    console.warn("NiriService: Failed to parse outputs:", e)
                }
            }
        }
    }

    Process {
        id: overviewHotCornersProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        command: [
            root.nativeDispatchPath,
            "niri",
            "get-hot-corners"
        ]

        function _finalizeOverviewHotCorners(): void {
            if (overviewHotCornersProcess._finalized)
                return
            overviewHotCornersProcess._finalized = true
            overviewHotCornersFlushTimer.stop()
            if (overviewHotCornersProcess._exitCode === 0) {
                try {
                    const data = JSON.parse(overviewHotCornersCollector.text)
                    root.overviewHotCornersGlobal = Array.isArray(data.global)
                        ? data.global : ["topLeft"]
                    root.overviewHotCornerOverrides = data.overrides ?? ({})
                    root.overviewHotCornersByOutput = data.effective ?? ({})
                    root.overviewHotCornersReady = true
                    root.overviewHotCornersError = ""
                } catch (e) {
                    root.overviewHotCornersError = String(e)
                }
            } else {
                root.overviewHotCornersError = "get-hot-corners exited " + overviewHotCornersProcess._exitCode
            }

            if (root._overviewHotCornersRefreshQueued) {
                root._overviewHotCornersRefreshQueued = false
                overviewHotCornersProcess.running = true
            }
        }

        stdout: StdioCollector {
            id: overviewHotCornersCollector
            onStreamFinished: {
                overviewHotCornersProcess._stdoutDone = true
                if (overviewHotCornersProcess._exited)
                    overviewHotCornersProcess._finalizeOverviewHotCorners()
            }
        }

        onRunningChanged: {
            if (running) {
                overviewHotCornersProcess._exited = false
                overviewHotCornersProcess._exitCode = -1
                overviewHotCornersProcess._stdoutDone = false
                overviewHotCornersProcess._finalized = false
                overviewHotCornersFlushTimer.stop()
            }
        }

        onExited: exitCode => {
            overviewHotCornersProcess._exited = true
            overviewHotCornersProcess._exitCode = exitCode
            if (overviewHotCornersProcess._stdoutDone)
                overviewHotCornersProcess._finalizeOverviewHotCorners()
            else
                overviewHotCornersFlushTimer.restart()
        }
    }

    Timer {
        id: overviewHotCornersFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (overviewHotCornersProcess._exited && !overviewHotCornersProcess._finalized)
                overviewHotCornersProcess._finalizeOverviewHotCorners()
        }
    }

    Process {
        id: animationStateProcess
        command: [root.nativeDispatchPath, "niri", "get-animations"]
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false

        function _finalizeAnimationState(): void {
            if (animationStateProcess._finalized)
                return
            animationStateProcess._finalized = true
            animationStateFlushTimer.stop()

            if (animationStateProcess._exitCode === 0) {
                try {
                    const data = JSON.parse(animationStateCollector.text)
                    root.animationsEnabled = data.enabled !== false
                    root.windowTransitionStyle = String(data.window_transition ?? "standard")
                    root.windowOpenAnimationEnabled = data.types?.["window-open"]?.off !== true
                    root.windowCloseAnimationEnabled = data.types?.["window-close"]?.off !== true
                    const openDur = Number(data.types?.["window-open"]?.duration_ms ?? 950)
                    root.windowOpenDurationMs = Number.isFinite(openDur) && openDur > 0 ? Math.round(openDur) : 950
                    const closeDur = Number(data.types?.["window-close"]?.duration_ms ?? 950)
                    root.windowCloseDurationMs = Number.isFinite(closeDur) && closeDur > 0 ? Math.round(closeDur) : 950
                    const sd = Number(data.slowdown ?? 1.0)
                    root.animationSlowdown = Number.isFinite(sd) && sd > 0 ? sd : 1.0
                    const sw = Number(data.open_screen_width ?? 0)
                    root.openScreenWidth = Number.isFinite(sw) && sw >= 0 ? sw : 0
                    const sh = Number(data.open_screen_height ?? 0)
                    root.openScreenHeight = Number.isFinite(sh) && sh >= 0 ? sh : 0
                    const bi = Number(data.bottom_edge_inset ?? 0)
                    root.bottomEdgeInset = Number.isFinite(bi) && bi >= 0 ? bi : 0
                    root.liquidSurfaceColor = String(data.liquid_surface_color ?? "").toLowerCase()
                    root.liquidAccentColor = String(data.liquid_accent_color ?? "").toLowerCase()
                    const lo = Number(data.liquid_surface_opacity ?? 1.0)
                    root.liquidSurfaceOpacity = Number.isFinite(lo) && lo >= 0 && lo <= 1 ? lo : 1.0
                    root.animationStateLoaded = true
                    root.syncOpenScreenWidth()
                    root.syncOpenScreenHeight()
                    root.scheduleBottomEdgeInsetSync()
                    root.scheduleLiquidThemeSync()
                    root.scheduleLiquidOpacitySync()
                    root.schedulePowerProfileWindowTransitionSync()
                } catch (_e) {}
            }

            if (root._animationStateRefreshQueued) {
                root._animationStateRefreshQueued = false
                animationStateProcess.running = true
            }
        }

        stdout: StdioCollector {
            id: animationStateCollector
            onStreamFinished: {
                animationStateProcess._stdoutDone = true
                if (animationStateProcess._exited)
                    animationStateProcess._finalizeAnimationState()
            }
        }

        onRunningChanged: {
            if (running) {
                animationStateProcess._exited = false
                animationStateProcess._exitCode = -1
                animationStateProcess._stdoutDone = false
                animationStateProcess._finalized = false
                animationStateFlushTimer.stop()
            }
        }

        onExited: exitCode => {
            animationStateProcess._exited = true
            animationStateProcess._exitCode = exitCode
            if (animationStateProcess._stdoutDone)
                animationStateProcess._finalizeAnimationState()
            else
                animationStateFlushTimer.restart()
        }
    }

    Timer {
        id: animationStateFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (animationStateProcess._exited && !animationStateProcess._finalized)
                animationStateProcess._finalizeAnimationState()
        }
    }


    // Debounce timer for fetchOutputs
    Timer {
        id: fetchOutputsDebounce
        interval: 200
        onTriggered: {
            if (CompositorService.isNiri)
                fetchOutputsProcess.running = true
        }
    }

    Timer {
        id: singleWindowCheckTimer
        interval: 150
        repeat: false
        property int targetWsId: -1
        onTriggered: root._applySingleWindowPolicy(targetWsId)
    }

    function fetchOutputs() {
        if (!CompositorService.isNiri)
            return
        fetchOutputsDebounce.restart()
    }

    function refreshOverviewHotCorners(): void {
        if (!CompositorService.isNiri)
            return
        if (overviewHotCornersProcess.running) {
            root._overviewHotCornersRefreshQueued = true
            return
        }
        overviewHotCornersProcess.running = true
    }

    function _anyAnimationSyncRunning(): bool {
        return syncOpenScreenWidthProcess.running
            || syncOpenScreenHeightProcess.running
            || syncBottomEdgeInsetProcess.running
            || syncLiquidThemeProcess.running
            || syncLiquidOpacityProcess.running
            || syncPowerTransitionProcess.running
    }

    function _dispatchNextAnimationSync(): void {
        if (root._powerTransitionSyncQueued) {
            root._powerTransitionSyncQueued = false
            root.syncPowerProfileWindowTransition()
        } else if (root._openScreenWidthSyncQueued) {
            root._openScreenWidthSyncQueued = false
            root.syncOpenScreenWidth()
        } else if (root._openScreenHeightSyncQueued) {
            root._openScreenHeightSyncQueued = false
            root.syncOpenScreenHeight()
        } else if (root._bottomEdgeInsetSyncQueued) {
            root._bottomEdgeInsetSyncQueued = false
            root.syncBottomEdgeInset()
        } else if (root._liquidThemeSyncQueued) {
            root._liquidThemeSyncQueued = false
            root.syncLiquidThemeColors()
        } else if (root._liquidOpacitySyncQueued) {
            root._liquidOpacitySyncQueued = false
            root.syncLiquidOpacity()
        }
    }

    Process {
        id: syncOpenScreenWidthProcess
        property real targetWidth: 0
        onExited: exitCode => {
            if (exitCode === 0)
                root.openScreenWidth = syncOpenScreenWidthProcess.targetWidth
            root._dispatchNextAnimationSync()
        }
    }

    Process {
        id: syncOpenScreenHeightProcess
        property real targetHeight: 0
        onExited: exitCode => {
            if (exitCode === 0)
                root.openScreenHeight = syncOpenScreenHeightProcess.targetHeight
            root._dispatchNextAnimationSync()
        }
    }

    Process {
        id: syncBottomEdgeInsetProcess
        property real targetInset: 0
        onExited: exitCode => {
            if (exitCode === 0)
                root.bottomEdgeInset = syncBottomEdgeInsetProcess.targetInset
            root._dispatchNextAnimationSync()
        }
    }

    Timer {
        id: syncBottomEdgeInsetDebounce
        interval: 250
        repeat: false
        onTriggered: root.syncBottomEdgeInset()
    }

    Process {
        id: syncLiquidThemeProcess
        property string targetSurface: ""
        property string targetAccent: ""
        onExited: exitCode => {
            if (exitCode === 0) {
                root.liquidSurfaceColor = syncLiquidThemeProcess.targetSurface
                root.liquidAccentColor = syncLiquidThemeProcess.targetAccent
            }
            root._dispatchNextAnimationSync()
        }
    }

    Timer {
        id: syncLiquidThemeDebounce
        interval: 250
        repeat: false
        onTriggered: root.syncLiquidThemeColors()
    }

    Process {
        id: syncLiquidOpacityProcess
        property real targetOpacity: 1.0
        onExited: exitCode => {
            if (exitCode === 0)
                root.liquidSurfaceOpacity = syncLiquidOpacityProcess.targetOpacity
            root._dispatchNextAnimationSync()
        }
    }

    Process {
        id: syncPowerTransitionProcess
        property string targetStyle: ""
        property bool applyingPowerSaverFade: false
        property string previousStyle: ""
        onExited: exitCode => {
            if (exitCode === 0 && targetStyle.length > 0) {
                if (typeof Persistent !== "undefined" && Persistent?.ready && Persistent.states?.niri) {
                    if (applyingPowerSaverFade) {
                        Persistent.states.niri.savedWindowTransition = previousStyle
                        Persistent.states.niri.powerSaverFadeOverride = true
                    } else {
                        Persistent.states.niri.powerSaverFadeOverride = false
                    }
                }
                if (targetStyle === "abyss-liquid") {
                    // Fresh abyss-liquid write starts from default shader uniforms;
                    // clear stale pre-Power-Saver cached values so theme/screen syncs run.
                    root.openScreenWidth = 0
                    root.openScreenHeight = 0
                    root.bottomEdgeInset = 0
                    root.liquidSurfaceColor = ""
                    root.liquidAccentColor = ""
                    root.liquidSurfaceOpacity = 1.0
                }
                root.windowTransitionStyle = targetStyle
            }
            root._dispatchNextAnimationSync()
        }
    }

    function recordManualWindowTransitionPreference(newStyle: string): bool {
        const clean = String(newStyle ?? "")
        if (clean !== "standard" && clean !== "fade" && clean !== "abyss-liquid")
            return false
        const niriState = (typeof Persistent !== "undefined" && Persistent?.ready) ? Persistent.states?.niri : null
        if (!root._powerSaverFadeActive) {
            if (niriState) {
                niriState.powerSaverFadeOverride = false
                niriState.savedWindowTransition = ""
            }
            return false
        }
        // Power Saver keeps Niri on Fade automatically.
        // Selecting "fade" explicitly makes Fade permanent across all profiles;
        // selecting "standard" or "abyss-liquid" saves the preference for Balanced/Performance
        // without fighting the active Power Saver Fade policy.
        if (clean === "fade") {
            if (niriState) {
                niriState.powerSaverFadeOverride = false
                niriState.savedWindowTransition = ""
            }
            return root.windowTransitionStyle === "fade"
        }
        if (niriState) {
            niriState.savedWindowTransition = clean
            niriState.powerSaverFadeOverride = true
        }
        return true
    }

    Timer {
        id: syncPowerTransitionDebounce
        interval: 280
        repeat: false
        onTriggered: root.syncPowerProfileWindowTransition()
    }

    function schedulePowerProfileWindowTransitionSync(): void {
        if (!CompositorService.isNiri || !Config.ready || !(typeof Persistent !== "undefined" && Persistent?.ready) || !root.animationStateLoaded)
            return
        syncPowerTransitionDebounce.restart()
    }

    function syncPowerProfileWindowTransition(): void {
        if (!CompositorService.isNiri || !Config.ready || !(typeof Persistent !== "undefined" && Persistent?.ready) || !root.animationStateLoaded || !root.animationsEnabled)
            return
        if (root._anyAnimationSyncRunning()) {
            root._powerTransitionSyncQueued = true
            return
        }
        const niriState = Persistent.states?.niri
        const cur = String(root.windowTransitionStyle ?? "standard")
        if (root._powerSaverFadeActive) {
            if (cur === "fade" || cur === "custom")
                return
            if (cur !== "abyss-liquid" && cur !== "standard")
                return
            syncPowerTransitionProcess.applyingPowerSaverFade = true
            syncPowerTransitionProcess.previousStyle = cur
            syncPowerTransitionProcess.targetStyle = "fade"
            syncPowerTransitionProcess.command = [
                root.nativeDispatchPath,
                "niri",
                "set",
                "animations",
                "window-transition",
                "fade"
            ]
            syncPowerTransitionProcess.running = true
            return
        }
        if (niriState && niriState.powerSaverFadeOverride) {
            const restoreStyle = String(niriState.savedWindowTransition ?? "")
            if (cur !== "fade") {
                // User manually changed style away from fade; respect their choice.
                niriState.powerSaverFadeOverride = false
                return
            }
            const nextStyle = (restoreStyle === "abyss-liquid" || restoreStyle === "standard")
                ? restoreStyle : "abyss-liquid"
            syncPowerTransitionProcess.applyingPowerSaverFade = false
            syncPowerTransitionProcess.previousStyle = ""
            syncPowerTransitionProcess.targetStyle = nextStyle
            syncPowerTransitionProcess.command = [
                root.nativeDispatchPath,
                "niri",
                "set",
                "animations",
                "window-transition",
                nextStyle
            ]
            syncPowerTransitionProcess.running = true
        }
    }

    Timer {
        id: syncLiquidOpacityDebounce
        interval: 250
        repeat: false
        onTriggered: root.syncLiquidOpacity()
    }

    function scheduleLiquidOpacitySync(): void {
        if (!CompositorService.isNiri || !Config.ready || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        const desired = root._configuredAbyssSurfaceOpacity
        if (Math.abs(desired - root._lastAttemptedLiquidOpacity) >= 0.002)
            root._lastAttemptedLiquidOpacity = -1
        syncLiquidOpacityDebounce.restart()
    }

    function syncLiquidOpacity(): void {
        if (!CompositorService.isNiri || !Config.ready || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        if (root._anyAnimationSyncRunning()) {
            root._liquidOpacitySyncQueued = true
            return
        }
        const desired = root._configuredAbyssSurfaceOpacity
        if (!Number.isFinite(desired) || Math.abs(desired - root.liquidSurfaceOpacity) < 0.002
                || Math.abs(desired - root._lastAttemptedLiquidOpacity) < 0.002)
            return
        root._lastAttemptedLiquidOpacity = desired
        syncLiquidOpacityProcess.targetOpacity = desired
        syncLiquidOpacityProcess.command = [
            root.nativeDispatchPath,
            "niri",
            "set",
            "animations",
            "liquid-opacity",
            desired.toFixed(3)
        ]
        syncLiquidOpacityProcess.running = true
    }

    function _colorToHex6(c): string {
        if (c === null || c === undefined)
            return ""
        const r = Number(c.r)
        const g = Number(c.g)
        const b = Number(c.b)
        if (!Number.isFinite(r) || !Number.isFinite(g) || !Number.isFinite(b))
            return ""
        const toHex2 = v => {
            const clamped = Math.max(0, Math.min(255, Math.round(v * 255)))
            return clamped.toString(16).padStart(2, "0")
        }
        return "#" + toHex2(r) + toHex2(g) + toHex2(b)
    }

    function desiredLiquidThemeKey(): string {
        const layer0 = Appearance.colors?.colLayer0Base
        const surfaceCol = (layer0 && Number(layer0.a ?? 0) >= 0.01)
            ? layer0
            : Appearance.m3colors?.m3background
        const accentCol = Appearance.colors?.colPrimary ?? Appearance.m3colors?.m3primary
        const surf = root._colorToHex6(surfaceCol)
        const acc = root._colorToHex6(accentCol)
        return (surf && acc) ? (surf + "," + acc) : ""
    }

    function scheduleLiquidThemeSync(): void {
        if (!CompositorService.isNiri || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        const desired = root.desiredLiquidThemeKey()
        if (desired && desired !== root._lastAttemptedLiquidTheme)
            root._lastAttemptedLiquidTheme = ""
        syncLiquidThemeDebounce.restart()
    }

    function syncLiquidThemeColors(): void {
        if (!CompositorService.isNiri || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        if (root._anyAnimationSyncRunning()) {
            root._liquidThemeSyncQueued = true
            return
        }
        const desired = root.desiredLiquidThemeKey()
        const current = (root.liquidSurfaceColor && root.liquidAccentColor)
            ? (root.liquidSurfaceColor + "," + root.liquidAccentColor)
            : ""
        if (!desired || desired === current || desired === root._lastAttemptedLiquidTheme)
            return
        const parts = desired.split(",")
        root._lastAttemptedLiquidTheme = desired
        syncLiquidThemeProcess.targetSurface = parts[0]
        syncLiquidThemeProcess.targetAccent = parts[1]
        syncLiquidThemeProcess.command = [
            root.nativeDispatchPath,
            "niri",
            "set",
            "animations",
            "liquid-theme",
            desired
        ]
        syncLiquidThemeProcess.running = true
    }

    function _normalizeOpenScreenTransform(rawTransform): string {
        const norm = String(rawTransform ?? "Normal").trim().toLowerCase().replace(/[\s_]+/g, "-")
        if (norm === "" || norm === "normal" || norm === "0" || norm === "360")
            return "normal"
        if (norm === "180")
            return "180"
        if (norm === "flipped" || norm === "flip" || norm === "flipped-0" || norm === "flipped-360")
            return "flipped"
        if (norm === "flipped-180" || norm === "flipped180")
            return "flipped-180"
        return ""
    }

    function desiredOpenScreenWidth(): real {
        const outputList = Object.values(root.outputs ?? {})
        if (outputList.length === 0)
            return -1
        let sharedWidth = -1
        let sharedTransform = ""
        for (let i = 0; i < outputList.length; ++i) {
            const logical = outputList[i]?.logical
            const rawWidth = Number(logical?.width ?? 0)
            if (!logical || !Number.isFinite(rawWidth) || rawWidth < 320)
                return 0
            const transformKind = root._normalizeOpenScreenTransform(logical.transform)
            if (transformKind.length === 0)
                return 0
            const w = Math.round(rawWidth)
            if (sharedWidth < 0) {
                sharedWidth = w
                sharedTransform = transformKind
            } else if (sharedWidth !== w || sharedTransform !== transformKind) {
                return 0
            }
        }
        return sharedWidth > 0 ? sharedWidth : 0
    }

    function syncOpenScreenWidth(): void {
        if (!CompositorService.isNiri || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        if (root._anyAnimationSyncRunning()) {
            root._openScreenWidthSyncQueued = true
            return
        }
        const desired = root.desiredOpenScreenWidth()
        if (desired < 0 || Math.abs(desired - root.openScreenWidth) < 0.5
                || desired === root._lastAttemptedOpenScreenWidth)
            return
        root._lastAttemptedOpenScreenWidth = desired
        syncOpenScreenWidthProcess.targetWidth = desired
        syncOpenScreenWidthProcess.command = [
            root.nativeDispatchPath,
            "niri",
            "set",
            "animations",
            "open-screen-width",
            String(desired)
        ]
        syncOpenScreenWidthProcess.running = true
    }

    function desiredOpenScreenHeight(): real {
        const outputList = Object.values(root.outputs ?? {})
        if (outputList.length === 0)
            return -1
        let sharedHeight = -1
        let sharedTransform = ""
        for (let i = 0; i < outputList.length; ++i) {
            const logical = outputList[i]?.logical
            const rawHeight = Number(logical?.height ?? 0)
            if (!logical || !Number.isFinite(rawHeight) || rawHeight < 240)
                return 0
            const transformKind = root._normalizeOpenScreenTransform(logical.transform)
            if (transformKind.length === 0)
                return 0
            const h = Math.round(rawHeight)
            if (sharedHeight < 0) {
                sharedHeight = h
                sharedTransform = transformKind
            } else if (sharedHeight !== h || sharedTransform !== transformKind) {
                return 0
            }
        }
        return sharedHeight > 0 ? sharedHeight : 0
    }

    function syncOpenScreenHeight(): void {
        if (!CompositorService.isNiri || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        if (root._anyAnimationSyncRunning()) {
            root._openScreenHeightSyncQueued = true
            return
        }
        const desired = root.desiredOpenScreenHeight()
        if (desired < 0 || Math.abs(desired - root.openScreenHeight) < 0.5
                || desired === root._lastAttemptedOpenScreenHeight)
            return
        root._lastAttemptedOpenScreenHeight = desired
        syncOpenScreenHeightProcess.targetHeight = desired
        syncOpenScreenHeightProcess.command = [
            root.nativeDispatchPath,
            "niri",
            "set",
            "animations",
            "open-screen-height",
            String(desired)
        ]
        syncOpenScreenHeightProcess.running = true
    }

    function reportAbyssBottomEdgeInset(outputName: string, inset: real): void {
        const key = String(outputName ?? "")
        if (!key)
            return
        const clean = Number.isFinite(Number(inset)) ? Math.max(0, Math.min(160, Math.round(Number(inset) * 2) / 2)) : 0
        const prev = root._abyssBottomEdgeInsetsByOutput?.[key]
        if (prev !== undefined && Math.abs(prev - clean) < 0.05)
            return
        const next = Object.assign({}, root._abyssBottomEdgeInsetsByOutput ?? {})
        next[key] = clean
        root._abyssBottomEdgeInsetsByOutput = next
        root.scheduleBottomEdgeInsetSync()
    }

    function desiredBottomEdgeInset(): real {
        const reported = root._abyssBottomEdgeInsetsByOutput ?? {}
        const keys = Object.keys(reported)
        if (keys.length > 0) {
            const preferred = reported[root.currentOutput]
            if (preferred !== undefined && Number.isFinite(Number(preferred)))
                return Math.max(0, Math.min(160, Number(preferred)))
            const first = Number(reported[keys[0]])
            if (Number.isFinite(first))
                return Math.max(0, Math.min(160, first))
        }
        const edgeOverride = Number(Config.options?.abyss?.modules?.edgeThicknesses?.bottom ?? -1)
        if (Number.isFinite(edgeOverride) && edgeOverride >= 0)
            return Math.max(0, Math.min(160, edgeOverride))
        const perim = Number(Config.options?.abyss?.perimeter?.thickness ?? 16)
        return Number.isFinite(perim) ? Math.max(0, Math.min(160, perim)) : 16
    }

    function scheduleBottomEdgeInsetSync(): void {
        if (!CompositorService.isNiri || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        const desired = root.desiredBottomEdgeInset()
        if (Math.abs(desired - root._lastAttemptedBottomEdgeInset) >= 0.25)
            root._lastAttemptedBottomEdgeInset = -1
        syncBottomEdgeInsetDebounce.restart()
    }

    function syncBottomEdgeInset(): void {
        if (!CompositorService.isNiri || !root.animationStateLoaded || !root.abyssLiquidWindowTransition)
            return
        if (root._anyAnimationSyncRunning()) {
            root._bottomEdgeInsetSyncQueued = true
            return
        }
        const desired = root.desiredBottomEdgeInset()
        if (!Number.isFinite(desired) || Math.abs(desired - root.bottomEdgeInset) < 0.25
                || Math.abs(desired - root._lastAttemptedBottomEdgeInset) < 0.25)
            return
        root._lastAttemptedBottomEdgeInset = desired
        syncBottomEdgeInsetProcess.targetInset = desired
        syncBottomEdgeInsetProcess.command = [
            root.nativeDispatchPath,
            "niri",
            "set",
            "animations",
            "bottom-edge-inset",
            String(desired)
        ]
        syncBottomEdgeInsetProcess.running = true
    }

    function refreshAnimationState(): void {
        if (!CompositorService.isNiri)
            return
        if (animationStateProcess.running) {
            root._animationStateRefreshQueued = true
            return
        }
        animationStateProcess.running = true
    }

    function overviewHotCornersForOutput(outputName: string): var {
        const configured = root.overviewHotCornersByOutput?.[outputName]
        if (Array.isArray(configured))
            return configured
        const exactOverride = root.overviewHotCornerOverrides?.[outputName]
        if (Array.isArray(exactOverride))
            return exactOverride
        return Array.isArray(root.overviewHotCornersGlobal)
            ? root.overviewHotCornersGlobal : ["topLeft"]
    }

    function isOverviewHotCornerActive(outputName: string, cornerName: string): bool {
        return root.overviewHotCornersForOutput(outputName).includes(cornerName)
    }

    // Schedule a single-window check for a specific workspace after niri settles focus
    function _scheduleSingleWindowCheck(wsId): void {
        if (!CompositorService.isNiri || !root.singleWindowFullWidthEnabled)
            return
        if (GameMode.active || root.inOverview)
            return
        singleWindowCheckTimer.targetWsId = wsId
        singleWindowCheckTimer.restart()
    }

    // Core logic: count tiling windows on workspace, maximize or un-maximize accordingly
    function _applySingleWindowPolicy(wsId): void {
        if (!root.singleWindowFullWidthEnabled || wsId < 0)
            return
        if (GameMode.active || root.inOverview)
            return

        // Use the freshest window data available
        const winList = root._windowsDirty ? root._pendingWindows : root._rawWindows
        const tilingWins = winList.filter(w => w.workspace_id === wsId && !w.is_floating)
        const isAutoMaxed = root._autoMaximizedWs[wsId] !== undefined

        if (tilingWins.length === 1) {
            const win = tilingWins[0]
            if (GameMode.isWindowFullscreen(win))
                return
            if (isAutoMaxed && root._autoMaximizedWs[wsId] === win.id)
                return

            // Window is already focused by niri (it's the only one), just maximize
            root.maximizeColumn()
            const next = Object.assign({}, root._autoMaximizedWs)
            next[wsId] = win.id
            root._autoMaximizedWs = next
        } else if (isAutoMaxed && tilingWins.length > 1) {
            // More than one window now -- un-maximize by focusing the tracked one and toggling
            const trackedId = root._autoMaximizedWs[wsId]
            root.focusWindow(trackedId)
            root.maximizeColumn()

            const next = Object.assign({}, root._autoMaximizedWs)
            delete next[wsId]
            root._autoMaximizedWs = next
        } else if (isAutoMaxed && tilingWins.length === 0) {
            // All windows gone, just clean up tracking
            const next = Object.assign({}, root._autoMaximizedWs)
            delete next[wsId]
            root._autoMaximizedWs = next
        }
    }

    function updateDisplayScales() {
        if (!outputs || Object.keys(outputs).length === 0)
            return

        const scales = {}
        for (const outputName in outputs) {
            const output = outputs[outputName]
            if (output.logical && output.logical.scale !== undefined) {
                scales[outputName] = output.logical.scale
            }
        }

        displayScales = scales
    }

    function sortWindowsByLayout(windowList) {
        const enriched = windowList.map(w => {
            const ws = workspaces[w.workspace_id]
            if (!ws) {
                return {
                    window: w,
                    outputX: 999999,
                    outputY: 999999,
                    wsIdx: 999999,
                    col: 999999,
                    row: 999999
                }
            }

            const outputInfo = outputs[ws.output]
            const outputX = (outputInfo && outputInfo.logical) ? outputInfo.logical.x : 999999
            const outputY = (outputInfo && outputInfo.logical) ? outputInfo.logical.y : 999999

            const pos = w.layout?.pos_in_scrolling_layout
            const col = (pos && pos.length >= 2) ? pos[0] : 999999
            const row = (pos && pos.length >= 2) ? pos[1] : 999999

            return {
                window: w,
                outputX: outputX,
                outputY: outputY,
                wsIdx: ws.idx,
                col: col,
                row: row
            }
        })

        enriched.sort((a, b) => {
            if (a.outputX !== b.outputX) return a.outputX - b.outputX
            if (a.outputY !== b.outputY) return a.outputY - b.outputY
            if (a.wsIdx !== b.wsIdx) return a.wsIdx - b.wsIdx
            if (a.col !== b.col) return a.col - b.col
            if (a.row !== b.row) return a.row - b.row
            return a.window.id - b.window.id
        })

        return enriched.map(e => e.window)
    }

    function handleNiriEvent(event) {
        const eventType = Object.keys(event)[0]

        // During GameMode, skip non-essential events to reduce CPU usage.
        // WindowsChanged and WindowLayoutsChanged MUST remain — they carry the
        // window size updates that GameMode needs to detect fullscreen exit.
        if (GameMode.active) {
            const criticalEvents = [
                'WindowFocusChanged',
                'WindowClosed',
                'WindowOpenedOrChanged',
                'WindowsChanged',
                'WindowLayoutsChanged',
                'WorkspaceActivated',
                'WorkspaceActiveWindowChanged',
                'WorkspacesChanged',
                'OutputsChanged',
                'ConfigLoaded',
                'KeyboardLayoutsChanged',
                'KeyboardLayoutSwitched',
                'TouchpadToggled',
            ]
            if (!criticalEvents.includes(eventType)) {
                return
            }
        }

        switch (eventType) {
        case 'WorkspacesChanged':
            handleWorkspacesChanged(event.WorkspacesChanged)
            break
        case 'WorkspaceActivated':
            handleWorkspaceActivated(event.WorkspaceActivated)
            break
        case 'WorkspaceActiveWindowChanged':
            handleWorkspaceActiveWindowChanged(event.WorkspaceActiveWindowChanged)
            break
        case 'WindowFocusChanged':
            handleWindowFocusChanged(event.WindowFocusChanged)
            break
        case 'WindowsChanged':
            handleWindowsChanged(event.WindowsChanged)
            break
        case 'WindowClosed':
            handleWindowClosed(event.WindowClosed)
            break
        case 'WindowOpenedOrChanged':
            handleWindowOpenedOrChanged(event.WindowOpenedOrChanged)
            break
        case 'WindowLayoutsChanged':
            handleWindowLayoutsChanged(event.WindowLayoutsChanged)
            break
        case 'OutputsChanged':
            handleOutputsChanged(event.OutputsChanged)
            break
        case 'OverviewOpenedOrClosed':
            handleOverviewChanged(event.OverviewOpenedOrClosed)
            break
        case 'ConfigLoaded':
            handleConfigLoaded(event.ConfigLoaded)
            break
        case 'KeyboardLayoutsChanged':
            handleKeyboardLayoutsChanged(event.KeyboardLayoutsChanged)
            break
        case 'KeyboardLayoutSwitched':
            handleKeyboardLayoutSwitched(event.KeyboardLayoutSwitched)
            break
        case 'WorkspaceUrgencyChanged':
            handleWorkspaceUrgencyChanged(event.WorkspaceUrgencyChanged)
            break
        case 'TouchpadToggled':
            handleTouchpadToggled(event.TouchpadToggled)
            break
        }
    }

    function handleWorkspacesChanged(data) {
        const newWorkspaces = {}

        for (const ws of data.workspaces) {
            const oldWs = root.workspaces[ws.id]
            newWorkspaces[ws.id] = ws
            if (ws.active_window_id === undefined && oldWs && oldWs.active_window_id !== undefined) {
                newWorkspaces[ws.id].active_window_id = oldWs.active_window_id
            }
        }

        root.workspaces = newWorkspaces
        allWorkspaces = Object.values(newWorkspaces).sort((a, b) => a.idx - b.idx)

        focusedWorkspaceIndex = allWorkspaces.findIndex(w => w.is_focused)
        if (focusedWorkspaceIndex >= 0) {
            const focusedWs = allWorkspaces[focusedWorkspaceIndex]
            focusedWorkspaceId = focusedWs.id
            currentOutput = focusedWs.output || ""
        } else {
            focusedWorkspaceIndex = 0
            focusedWorkspaceId = ""
        }

        updateCurrentOutputWorkspaces()
        windowOrderChanged()
    }

    function handleWorkspaceActivated(data) {
        const ws = root.workspaces[data.id]
        if (!ws) {
            return
        }
        const output = ws.output

        const updatedWorkspaces = {}
        let hasChanges = false

        for (const id in root.workspaces) {
            const workspace = root.workspaces[id]
            const got_activated = workspace.id === data.id
            const needsUpdate = (workspace.output === output) || data.focused

            if (!needsUpdate) {
                updatedWorkspaces[id] = workspace
                continue
            }

            const updatedWs = {}
            for (let prop in workspace) {
                updatedWs[prop] = workspace[prop]
            }

            if (workspace.output === output) {
                updatedWs.is_active = got_activated
            }

            if (data.focused) {
                updatedWs.is_focused = got_activated
            }

            updatedWorkspaces[id] = updatedWs
            hasChanges = true
        }

        if (!hasChanges) return
        root.workspaces = updatedWorkspaces

        allWorkspaces = Object.values(updatedWorkspaces).sort((a, b) => a.idx - b.idx)

        focusedWorkspaceIndex = allWorkspaces.findIndex(w => w.is_focused)
        if (focusedWorkspaceIndex >= 0) {
            const focusedWs = allWorkspaces[focusedWorkspaceIndex]
            focusedWorkspaceId = focusedWs.id
            currentOutput = focusedWs.output || ""
        } else {
            focusedWorkspaceIndex = 0
            focusedWorkspaceId = ""
        }

        updateCurrentOutputWorkspaces()

        // When switching to a workspace, check single-window policy
        if (data.focused) {
            _scheduleSingleWindowCheck(data.id)
        }
        root.workspaceActivatedImmediate(data.id, String(output ?? ""))
    }

    function handleWindowFocusChanged(data) {
        const focusedWindowId = data.id
        root._latestFocusedWindowId = focusedWindowId

        if (focusedWindowId !== null && focusedWindowId !== undefined) {
            const newOrder = []
            for (let i = 0; i < mruWindowIds.length; i++) {
                const id = mruWindowIds[i]
                if (id !== focusedWindowId) {
                    newOrder.push(id)
                }
            }
            newOrder.unshift(focusedWindowId)
            mruWindowIds = newOrder
        }

        const currentList = root._windowsDirty ? root._pendingWindows : root._rawWindows
        scheduleWindowsUpdate(currentList)
        const focusedWindow = currentList.find(window => window.id === focusedWindowId)

        if (focusedWindow) {
            const ws = root.workspaces[focusedWindow.workspace_id]
            if (ws && ws.active_window_id !== focusedWindowId) {
                const updatedWs = {}
                for (let prop in ws) {
                    updatedWs[prop] = ws[prop]
                }
                updatedWs.active_window_id = focusedWindowId

                const updatedWorkspaces = {}
                for (const id in root.workspaces) {
                    updatedWorkspaces[id] = String(id) === String(focusedWindow.workspace_id) ? updatedWs : root.workspaces[id]
                }
                root.workspaces = updatedWorkspaces
            }
        }
        root.windowFocusImmediate(focusedWindowId, focusedWindow ?? null)
    }

    function handleWorkspaceActiveWindowChanged(data) {
        const ws = root.workspaces[data.workspace_id]
        if (!ws || ws.active_window_id === data.active_window_id)
            return

        const updatedWs = {}
        for (let prop in ws)
            updatedWs[prop] = ws[prop]
        updatedWs.active_window_id = data.active_window_id

        const updatedWorkspaces = {}
        for (const id in root.workspaces)
            updatedWorkspaces[id] = String(id) === String(data.workspace_id) ? updatedWs : root.workspaces[id]
        root.workspaces = updatedWorkspaces
    }

    function handleWindowsChanged(data) {
        scheduleWindowsUpdate(data.windows)
        windowListReady = true
    }

    function handleWindowClosed(data) {
        const currentList = _windowsDirty ? _pendingWindows : _rawWindows
        const updatedWindows = []
        let closedWin = null
        for (let i = 0; i < currentList.length; ++i) {
            const window = currentList[i]
            if (window.id === data.id) {
                if (closedWin === null)
                    closedWin = window
                continue
            }
            updatedWindows.push(window)
        }
        const closedWsId = closedWin?.workspace_id
        scheduleWindowsUpdate(updatedWindows)

        if (mruWindowIds && mruWindowIds.length > 0) {
            mruWindowIds = mruWindowIds.filter(id => id !== data.id)
        }

        // Check if the workspace now has a single tiling window
        if (closedWsId !== undefined) {
            _scheduleSingleWindowCheck(closedWsId)
        }
        if (root.windowListReady && closedWin !== null) {
            root.windowClosed(closedWin)
        }
    }

    function handleWindowOpenedOrChanged(data) {
        if (!data.window)
            return

        const window = data.window
        const currentList = _windowsDirty ? _pendingWindows : _rawWindows
        const existingIndex = currentList.findIndex(w => w.id === window.id)
        let updatedWindows

        if (existingIndex >= 0) {
            const prevWin = currentList[existingIndex]
            updatedWindows = [...currentList]
            updatedWindows[existingIndex] = window
            if (root.windowListReady
                    && String(prevWin?.title ?? "") !== String(window?.title ?? "")
                    && (window.is_focused || window.id === root._latestFocusedWindowId)) {
                root.windowTitleChangedImmediate(window)
            }
        } else {
            updatedWindows = [...currentList, window]
        }
        
        scheduleWindowsUpdate(updatedWindows)

        // New window opened -- check if workspace needs un-maximize or maximize
        if (existingIndex < 0 && window.workspace_id !== undefined) {
            _scheduleSingleWindowCheck(window.workspace_id)
        }
        if (root.windowListReady && existingIndex < 0) {
            root.windowOpened(window)
        }
    }

    // Batching para actualizaciones de ventanas
    property bool _windowsDirty: false
    property var _pendingWindows: []
    property bool _windowOrderDirty: false
    property var _latestFocusedWindowId

    function _flushWindowsUpdateNow(): void {
        windowsUpdateTimer.stop()
        if (!_windowsDirty)
            return
        const nextWindows = sortWindowsByLayout(_pendingWindows)
        const orderChanged = _windowOrderDirty
        root._rawWindows = nextWindows
        _windowsDirty = false
        _windowOrderDirty = false
        _publishVisibleWindows(orderChanged)
    }

    function _windowCoversOutput(window): bool {
        if (!window)
            return false
        if (window.is_fullscreen === true)
            return true
        const winSize = window.layout?.window_size
        if (!winSize || winSize.length < 2)
            return false
        const ws = root.workspaces ? root.workspaces[window.workspace_id] : null
        let output = ws && root.outputs ? root.outputs[ws.output] : null
        if (!output && root.outputs) {
            const keys = Object.keys(root.outputs)
            if (keys.length === 1)
                output = root.outputs[keys[0]]
        }
        if (!output?.logical)
            return false
        return Math.abs(Number(winSize[0]) - Number(output.logical.width)) <= 2
            && Math.abs(Number(winSize[1]) - Number(output.logical.height)) <= 2
    }

    function _fullscreenCoverageSignature(windowList): string {
        if (!Array.isArray(windowList) || windowList.length === 0)
            return ""
        const hits = []
        for (let i = 0; i < windowList.length; ++i) {
            const w = windowList[i]
            if (root._windowCoversOutput(w))
                hits.push(String(w.id ?? "") + ":" + String(w.workspace_id ?? ""))
        }
        hits.sort()
        return hits.join("|")
    }

    Timer {
        id: windowsUpdateTimer
        interval: root.windowListUpdateIntervalMs
        repeat: false
        onTriggered: root._flushWindowsUpdateNow()
    }

    function scheduleWindowsUpdate(newWindowsList) {
        const normalizedWindows = root._normalizeWindowFocus(newWindowsList)
        const polkitWin = Array.isArray(normalizedWindows)
            ? (normalizedWindows.find(w => {
                const appId = String(w?.app_id ?? "").toLowerCase()
                return appId.includes("polkit") || appId.includes("policykit")
            }) ?? null)
            : null
        const nextPolkitOpen = polkitWin !== null
        if (root.polkitDialogWindowOpen !== nextPolkitOpen)
            root.polkitDialogWindowOpen = nextPolkitOpen
        if (polkitWin && !polkitWin.is_focused && polkitWin.id !== undefined)
            Qt.callLater(() => root.focusWindow(polkitWin.id))
        const prevCoverage = root._fullscreenCoverageSignature(root._rawWindows)
        const nextCoverage = root._fullscreenCoverageSignature(normalizedWindows)
        _windowOrderDirty = _windowOrderDirty
            || _windowOrderDiffers(_windowsDirty ? _pendingWindows : root._rawWindows, normalizedWindows)
        _pendingWindows = normalizedWindows
        _windowsDirty = true
        if (prevCoverage !== nextCoverage) {
            root._flushWindowsUpdateNow()
        } else if (!windowsUpdateTimer.running) {
            windowsUpdateTimer.restart()
        }
    }

    function _normalizeWindowFocus(windowList) {
        if (!Array.isArray(windowList) || root._latestFocusedWindowId === undefined)
            return windowList

        let changed = false
        const normalizedWindows = windowList.map(window => {
            const shouldBeFocused = root._latestFocusedWindowId !== null
                && window.id === root._latestFocusedWindowId
            if (window.is_focused === shouldBeFocused)
                return window

            changed = true
            const normalizedWindow = {}
            for (const prop in window)
                normalizedWindow[prop] = window[prop]
            normalizedWindow.is_focused = shouldBeFocused
            return normalizedWindow
        })
        return changed ? normalizedWindows : windowList
    }

    function _windowOrderDiffers(previousWindows, nextWindows) {
        if (!Array.isArray(previousWindows) || !Array.isArray(nextWindows))
            return true
        if (previousWindows.length !== nextWindows.length)
            return true

        const previousById = new Map()
        for (const window of previousWindows)
            previousById.set(window.id, window)

        for (const window of nextWindows) {
            const previous = previousById.get(window.id)
            if (!previous)
                return true
            if (previous.app_id !== window.app_id
                    || previous.workspace_id !== window.workspace_id
                    || !!previous.is_floating !== !!window.is_floating)
                return true

            const previousPos = previous.layout?.pos_in_scrolling_layout
            const nextPos = window.layout?.pos_in_scrolling_layout
            const previousColumn = Array.isArray(previousPos) ? previousPos[0] : undefined
            const previousRow = Array.isArray(previousPos) ? previousPos[1] : undefined
            const nextColumn = Array.isArray(nextPos) ? nextPos[0] : undefined
            const nextRow = Array.isArray(nextPos) ? nextPos[1] : undefined
            if (previousColumn !== nextColumn || previousRow !== nextRow)
                return true
        }

        return false
    }

    Timer {
        id: windowLayoutsEmitTimer
        interval: 16
        repeat: false
        onTriggered: root.windowLayoutsChanged()
    }

    function _layoutSlotChanged(oldLayout, newLayout): bool {
        const oldPos = oldLayout?.pos_in_scrolling_layout
        const newPos = newLayout?.pos_in_scrolling_layout
        const oldHas = Array.isArray(oldPos) && oldPos.length >= 2
        const newHas = Array.isArray(newPos) && newPos.length >= 2
        if (oldHas !== newHas)
            return true
        if (oldHas && (oldPos[0] !== newPos[0] || oldPos[1] !== newPos[1]))
            return true
        // Preserve fullscreen / maximized edge detection when tile_size changes significantly
        const oldTs = oldLayout?.tile_size
        const newTs = newLayout?.tile_size
        const oldWs = oldLayout?.window_size
        const newWs = newLayout?.window_size
        if (Array.isArray(oldTs) !== Array.isArray(newTs))
            return true
        if (Array.isArray(oldTs) && oldTs.length >= 2 && newTs.length >= 2) {
            if (Math.abs(Number(oldTs[0]) - Number(newTs[0])) > 1 || Math.abs(Number(oldTs[1]) - Number(newTs[1])) > 1)
                return true
        }
        if (Array.isArray(oldWs) && Array.isArray(newWs) && oldWs.length >= 2 && newWs.length >= 2) {
            if (Math.abs(Number(oldWs[0]) - Number(newWs[0])) > 1 || Math.abs(Number(oldWs[1]) - Number(newWs[1])) > 1)
                return true
        }
        return false
    }

    function handleWindowLayoutsChanged(data) {
        if (!data.changes)
            return

        // Usar _pendingWindows si hay cambios pendientes, o _rawWindows actual
        const currentList = _windowsDirty ? _pendingWindows : _rawWindows
        const firstIndexById = new Map()
        for (let i = 0; i < currentList.length; ++i) {
            const windowId = currentList[i].id
            if (!firstIndexById.has(windowId))
                firstIndexById.set(windowId, i)
        }
        let hasChanges = false
        let structuralChange = false

        for (const change of data.changes) {
            const windowId = change[0]
            const layoutData = change[1]
            const windowIndex = firstIndexById.get(windowId)
            if (windowIndex === undefined)
                continue
            hasChanges = true
            if (root._layoutSlotChanged(currentList[windowIndex]?.layout, layoutData)) {
                structuralChange = true
                break
            }
        }

        if (!hasChanges)
            return

        if (!structuralChange) {
            // Geometry-only viewport/scroll move: update layout in place without
            // emitting windowsChanged so AltSwitcher/Taskbar/WindowPreview don't rebuild.
            for (const change of data.changes) {
                const windowIndex = firstIndexById.get(change[0])
                if (windowIndex !== undefined && currentList[windowIndex])
                    currentList[windowIndex].layout = change[1]
            }
            if (!windowLayoutsEmitTimer.running)
                windowLayoutsEmitTimer.start()
            return
        }

        const updatedWindows = [...currentList]
        for (const change of data.changes) {
            const windowId = change[0]
            const layoutData = change[1]

            const windowIndex = firstIndexById.get(windowId)
            if (windowIndex === undefined)
                continue

            const updatedWindow = {}
            for (var prop in updatedWindows[windowIndex]) {
                updatedWindow[prop] = updatedWindows[windowIndex][prop]
            }
            updatedWindow.layout = layoutData
            updatedWindows[windowIndex] = updatedWindow
        }

        scheduleWindowsUpdate(updatedWindows)
        if (!windowLayoutsEmitTimer.running)
            windowLayoutsEmitTimer.start()
    }

    function handleOutputsChanged(data) {
        const nextOutputs = data?.outputs ?? {}
        outputs = nextOutputs
        updateDisplayScales()

        const outputNames = Object.keys(nextOutputs)
        let nextCurrentOutput = ""

        if (focusedWorkspaceIndex >= 0 && focusedWorkspaceIndex < allWorkspaces.length) {
            nextCurrentOutput = allWorkspaces[focusedWorkspaceIndex]?.output ?? ""
        }

        if ((!nextCurrentOutput || nextOutputs[nextCurrentOutput] === undefined) && outputNames.length > 0) {
            nextCurrentOutput = outputNames[0]
        }

        currentOutput = nextCurrentOutput
        updateCurrentOutputWorkspaces()

        // OutputsChanged already carries the authoritative output map. Re-querying
        // `niri msg -j outputs` here duplicates compositor IPC and a process spawn.
        root._rawWindows = sortWindowsByLayout(root._rawWindows)
        _publishVisibleWindows(true)
    }

    function handleOverviewChanged(data) {
        inOverview = data.is_open
    }

    function handleConfigLoaded(data) {
        const failed = data && data.failed
        configLoaded = !failed
        configLoadFailed = !!failed
        configError = (failed && data && data.error) ? data.error : ""

        if (!failed) {
            refreshOverviewHotCorners()
            if (!syncPowerTransitionProcess.running)
                refreshAnimationState()
        }

        configLoadFinished(!failed, configError)
    }

    function applyKeyboardLayouts(data) {
        const layouts = data?.keyboard_layouts ?? data
        const names = Array.isArray(layouts?.names) ? layouts.names : []
        const index = Number(layouts?.current_idx ?? 0)

        keyboardLayoutNames = names
        currentKeyboardLayoutIndex = isNaN(index) ? 0 : index
    }

    function handleKeyboardLayoutsChanged(data) {
        applyKeyboardLayouts(data)
    }

    function handleKeyboardLayoutSwitched(data) {
        currentKeyboardLayoutIndex = data.idx
    }

    function handleWorkspaceUrgencyChanged(data) {
        const ws = root.workspaces[data.id]
        if (!ws)
            return

        const updatedWs = {}
        for (let prop in ws) {
            updatedWs[prop] = ws[prop]
        }
        updatedWs.is_urgent = data.urgent

        const updatedWorkspaces = {}
        for (const id in root.workspaces) {
            updatedWorkspaces[id] = String(id) === String(data.id) ? updatedWs : root.workspaces[id]
        }
        root.workspaces = updatedWorkspaces

        allWorkspaces = Object.values(updatedWorkspaces).sort((a, b) => a.idx - b.idx)

        windowUrgentChanged()
    }

    function handleTouchpadToggled(data): void {
        if (!data || typeof data !== "object")
            return
        const enabled = Boolean(data.on)
        root.touchpadRuntimeDisabled = !enabled
        root.touchpadRuntimeKnown = true
        root.touchpadToggled(enabled)
    }

    function forceSendFrameCallbacks(): bool {
        if (!CompositorService.isNiri || !root.niriV2612Compositor)
            return false
        if (requestSocket.connected)
            return send({ "Action": { "ForceSendFrameCallbacks": {} } })
        Quickshell.execDetached(["niri", "msg", "action", "force-send-frame-callbacks"])
        return true
    }

    function updateCurrentOutputWorkspaces() {
        if (!currentOutput) {
            currentOutputWorkspaces = allWorkspaces
            return
        }

        const outputWs = allWorkspaces.filter(w => w.output === currentOutput)
        currentOutputWorkspaces = outputWs
    }

    function send(request) {
        if (!CompositorService.isNiri || !requestSocket.connected)
            return false
        requestSocket.send(request)
        return true
    }

    function toggleOverview() {
        return send({
                        "Action": {
                            "ToggleOverview": {}
                        }
                    })
    }

    function switchToWorkspace(workspaceIndex) {
        return send({
                        "Action": {
                            "FocusWorkspace": {
                                "reference": {
                                    "Index": workspaceIndex
                                }
                            }
                        }
                    })
    }

    // Focus a workspace by its stable id rather than by per-output index. An
    // Index reference resolves against the *focused* output, so it cannot
    // address a workspace on a different monitor; the id reference can. Used by
    // multi-monitor surfaces (e.g. the workspace strip) to switch to the exact
    // workspace under the pointer regardless of which output owns it.
    function switchToWorkspaceById(workspaceId) {
        return send({
                        "Action": {
                            "FocusWorkspace": {
                                "reference": {
                                    "Id": workspaceId
                                }
                            }
                        }
                    })
    }

    function focusWindow(windowId) {
        return send({
                        "Action": {
                            "FocusWindow": {
                                "id": windowId
                            }
                        }
                    })
    }

    function moveWindowToWorkspace(windowId, workspaceIndex, focus) {
        // Target the window directly by id so the move never has to focus it
        // first. Passing window_id avoids stealing the current view when
        // focus === false (e.g. reorganizing windows from the workspace strip).
        return send({
                        "Action": {
                            "MoveWindowToWorkspace": {
                                "window_id": windowId,
                                "reference": {
                                    "Index": workspaceIndex
                                },
                                "focus": focus === undefined ? false : focus
                            }
                        }
                    })
    }

    // Move a window onto a workspace addressed by its stable id. Like
    // switchToWorkspaceById, this is output-agnostic — an Index reference would
    // resolve against the focused output and could land the window on the wrong
    // monitor in a multi-output setup.
    function moveWindowToWorkspaceById(windowId, workspaceId, focus) {
        return send({
                        "Action": {
                            "MoveWindowToWorkspace": {
                                "window_id": windowId,
                                "reference": {
                                    "Id": workspaceId
                                },
                                "focus": focus === undefined ? false : focus
                            }
                        }
                    })
    }

    function closeWindow(windowId) {
        return send({
                        "Action": {
                            "CloseWindow": {
                                "id": windowId
                            }
                        }
                    })
    }

    function powerOffMonitors() {
        return send({
                        "Action": {
                            "PowerOffMonitors": {}
                        }
                    })
    }

    function powerOnMonitors() {
        return send({
                        "Action": {
                            "PowerOnMonitors": {}
                        }
                    })
    }

    function quit() {
        return send({
                        "Action": {
                            "Quit": {
                                "skip_confirmation": true
                            }
                        }
                    })
    }

    // ========== WORKSPACE NAVIGATION ==========
    function focusWorkspaceUp() {
        return send({ "Action": { "FocusWorkspaceUp": {} } })
    }
    function focusWorkspaceDown() {
        return send({ "Action": { "FocusWorkspaceDown": {} } })
    }

    // ========== COLUMN/WINDOW FOCUS ==========
    function focusColumnLeft() {
        return send({ "Action": { "FocusColumnLeft": {} } })
    }
    function focusColumnRight() {
        return send({ "Action": { "FocusColumnRight": {} } })
    }
    function focusColumnFirst() {
        return send({ "Action": { "FocusColumnFirst": {} } })
    }
    function focusColumnLast() {
        return send({ "Action": { "FocusColumnLast": {} } })
    }

    // ========== COLUMN MOVEMENT ==========
    function moveColumnToFirst() {
        return send({ "Action": { "MoveColumnToFirst": {} } })
    }
    function moveColumnToLast() {
        return send({ "Action": { "MoveColumnToLast": {} } })
    }

    // ========== COLUMN STATE ==========
    function maximizeColumn() {
        return send({ "Action": { "MaximizeColumn": {} } })
    }
    function consumeWindowIntoColumn() {
        return send({ "Action": { "ConsumeWindowIntoColumn": {} } })
    }
    function expelWindowFromColumn() {
        return send({ "Action": { "ExpelWindowFromColumn": {} } })
    }

    // ========== SIZING ==========
    function setColumnWidth(change) {
        return send({ "Action": { "SetColumnWidth": change } })
    }

    // ========== KEYBOARD ==========
    function switchLayout() {
        return send({ "Action": { "SwitchLayout": { "layout": "Next" } } })
    }
    function switchLayoutPrevious() {
        return send({ "Action": { "SwitchLayout": { "layout": "Prev" } } })
    }

    function getCurrentOutputWorkspaceNumbers() {
        // Niri workspaces already expose a 1-based idx for their position on the monitor.
        // Use idx directly as the workspace number for the current output.
        return currentOutputWorkspaces.map(w => w.idx)
    }

    function getCurrentWorkspaceNumber() {
        // Return the 1-based idx of the focused workspace on the current output.
        if (focusedWorkspaceIndex >= 0 && focusedWorkspaceIndex < allWorkspaces.length) {
            return allWorkspaces[focusedWorkspaceIndex].idx
        }
        // Fallback to the first workspace index if nothing is focused.
        return 1
    }

    function getCurrentKeyboardLayoutName() {
        if (currentKeyboardLayoutIndex >= 0 && currentKeyboardLayoutIndex < keyboardLayoutNames.length) {
            return keyboardLayoutNames[currentKeyboardLayoutIndex]
        }
        return ""
    }

    function findNiriWindow(toplevel) {
        if (!toplevel.appId)
            return null

        for (var j = 0; j < windows.length; j++) {
            const niriWindow = windows[j]
            if (niriWindow.app_id === toplevel.appId) {
                if (!niriWindow.title || niriWindow.title === toplevel.title) {
                    return {
                        "niriIndex": j,
                        "niriWindow": niriWindow
                    }
                }
            }
        }
        return null
    }

    // Map ToplevelManager's wayland-foreign-toplevel handles to Niri's authoritative
    // window list. Niri's `windows` is the source of truth: if a window isn't in
    // it, it doesn't exist, even if Wayland still has a stale handle for it (which
    // happens for apps that don't release the handle cleanly on close — zen,
    // electron, etc.). Returning the unmatched handles unenriched would surface
    // those ghosts in the dock/taskbar, which is exactly the persistence bug we
    // want to avoid.
    function _bucketToplevelsByAppId(toplevels) {
        const byAppId = new Map()
        for (const toplevel of toplevels) {
            const key = toplevel.appId
            let bucket = byAppId.get(key)
            if (!bucket) {
                bucket = []
                byAppId.set(key, bucket)
            }
            bucket.push(toplevel)
        }
        return byAppId
    }

    function sortToplevels(toplevels) {
        if (!toplevels || !CompositorService.isNiri)
            return toplevels ? [...toplevels] : []

        // Niri authoritative: 0 windows => 0 toplevels, regardless of stale handles.
        if (windows.length === 0)
            return []

        const toplevelsByAppId = _bucketToplevelsByAppId(toplevels)
        const usedToplevels = new Set()
        const enrichedToplevels = []

        for (const niriWindow of sortWindowsByLayout(windows)) {
            const candidates = toplevelsByAppId.get(niriWindow.app_id)
            if (!candidates)
                continue

            let bestMatch = null
            let bestScore = -1

            for (const toplevel of candidates) {
                if (usedToplevels.has(toplevel))
                    continue

                const score = matchToplevelToWindow(toplevel, niriWindow)
                if (score > bestScore) {
                    bestScore = score
                    bestMatch = toplevel
                    if (score === 3)
                        break
                }
            }

            if (!bestMatch || bestScore <= 0)
                continue

            usedToplevels.add(bestMatch)
            enrichedToplevels.push(enrichToplevel(bestMatch, niriWindow))
        }

        // Intentionally DO NOT append unmatched toplevels: any toplevel without a
        // Niri window counterpart is a stale Wayland handle (ghost) and including
        // it would resurrect closed apps in the dock.
        return enrichedToplevels
    }

    function matchToplevelToWindow(toplevel, niriWindow) {
        if (toplevel.appId !== niriWindow.app_id)
            return 0

        let score = 1
        if (niriWindow.title && toplevel.title) {
            if (toplevel.title === niriWindow.title) {
                score = 3
            } else if (toplevel.title.includes(niriWindow.title) || niriWindow.title.includes(toplevel.title)) {
                score = 2
            }
        }
        return score
    }

    function enrichToplevel(toplevel, niriWindow) {
        const workspace = workspaces[niriWindow.workspace_id]
        const isFocused = niriWindow.is_focused ?? (workspace && workspace.active_window_id === niriWindow.id) ?? false
        const windowId = niriWindow.id

        const enriched = {
            "appId": toplevel.appId,
            "title": toplevel.title,
            "activated": isFocused,
            "niriWindowId": windowId,
            "niriWorkspaceId": niriWindow.workspace_id,
            "_sourceKey": `niri:${windowId}`,
            "_sourceToplevel": toplevel,
            "activate": function () {
                return NiriService.focusWindow(windowId)
            },
            "close": function () {
                if (toplevel.close) {
                    return toplevel.close()
                }
                return false
            }
        }

        for (let prop in toplevel) {
            if (!(prop in enriched)) {
                enriched[prop] = toplevel[prop]
            }
        }

        return enriched
    }

    function filterCurrentWorkspace(toplevels, screenName) {
        let currentWorkspaceId = null

        for (const workspace of allWorkspaces) {
            if (workspace.output === screenName && workspace.is_active) {
                currentWorkspaceId = workspace.id
                break
            }
        }

        if (currentWorkspaceId === null)
            return toplevels

        const workspaceWindows = windows.filter(window =>
            window.workspace_id === currentWorkspaceId)
        const toplevelsByAppId = _bucketToplevelsByAppId(toplevels)
        const usedToplevels = new Set()
        const result = []

        for (const niriWindow of workspaceWindows) {
            const candidates = toplevelsByAppId.get(niriWindow.app_id)
            if (!candidates)
                continue

            let bestMatch = null
            let bestScore = -1

            for (const toplevel of candidates) {
                if (usedToplevels.has(toplevel))
                    continue

                const score = matchToplevelToWindow(toplevel, niriWindow)
                if (score > bestScore) {
                    bestScore = score
                    bestMatch = toplevel
                    if (score === 3)
                        break
                }
            }

            if (!bestMatch || bestScore <= 0)
                continue

            usedToplevels.add(bestMatch)
            result.push(enrichToplevel(bestMatch, niriWindow))
        }

        return result
    }

    // ========== TILING LAYOUTS ==========

    property string currentLayout: "off"
    readonly property var layouts: ["off", "master-left", "master-right", "columns", "monocle"]
    readonly property int tilingWindowCount: _currentWorkspaceWindows.length
    readonly property var _currentWorkspaceWindows: {
        const focusedWs = allWorkspaces.find(ws => ws.is_focused)
        if (!focusedWs) return []
        return windows.filter(w => w.workspace_id === focusedWs.id && !w.is_floating)
    }

    signal layoutChanged(string layout)
    signal layoutApplied(string layout, int windowCount)

    function cycleLayout(): void {
        const idx = layouts.indexOf(currentLayout)
        const nextIdx = (idx + 1) % layouts.length
        applyLayout(layouts[nextIdx])
    }

    function applyLayout(layoutName): void {
        if (!CompositorService.isNiri) return
        const wins = _currentWorkspaceWindows
        if (wins.length === 0) {
            currentLayout = layoutName
            layoutChanged(layoutName)
            return
        }

        // Reset: expel all windows to separate columns
        _resetLayout(wins.length)

        // Apply layout after reset
        _layoutTimer.layoutName = layoutName
        _layoutTimer.windowCount = wins.length
        _layoutTimer.start()
    }

    function _resetLayout(count): void {
        focusColumnFirst()
        for (let i = 0; i < count + 2; i++) {
            expelWindowFromColumn()
        }
    }

    Timer {
        id: _layoutTimer
        interval: 100
        property string layoutName: "off"
        property int windowCount: 0
        onTriggered: {
            switch (layoutName) {
                case "master-left": root._applyMasterLeft(windowCount); break
                case "master-right": root._applyMasterRight(windowCount); break
                case "columns": root._applyColumns(windowCount); break
                case "monocle": root._applyMonocle(windowCount); break
                default: break // "off" - already reset
            }
            root.currentLayout = layoutName
            root.layoutChanged(layoutName)
            root.layoutApplied(layoutName, windowCount)
        }
    }

    function _applyMasterLeft(count): void {
        if (count < 2) return
        // Master en col 0 (50%), stack en col 1
        focusColumnFirst()
        setColumnWidth("50%")
        focusColumnRight()
        // Consume todas las ventanas restantes hacia col 1
        for (let i = 0; i < count - 2; i++) {
            consumeWindowIntoColumn()
        }
    }

    function _applyMasterRight(count): void {
        if (count < 2) return
        // Stack en col 0, Master en col 1 (50%)
        // Primero: consumir todas excepto la última en col 0
        focusColumnFirst()
        for (let i = 0; i < count - 2; i++) {
            consumeWindowIntoColumn()
        }
        // Ahora tenemos 2 columnas: stack (col 0) y master (col 1)
        focusColumnRight()
        setColumnWidth("50%")
    }

    function _applyColumns(count): void {
        if (count < 1) return
        const width = Math.floor(100 / count) + "%"
        focusColumnFirst()
        for (let i = 0; i < count; i++) {
            setColumnWidth(width)
            focusColumnRight()
        }
    }

    function _applyMonocle(count): void {
        if (count < 1) return
        focusColumnFirst()
        setColumnWidth("100%")
        for (let i = 0; i < count - 1; i++) {
            consumeWindowIntoColumn()
        }
    }

    function promoteToMaster(): void {
        if (!CompositorService.isNiri) return
        if (currentLayout === "master-left") {
            moveColumnToFirst()
        } else if (currentLayout === "master-right") {
            moveColumnToLast()
        }
    }

    IpcHandler {
        target: "keyboard"

        function switchLayout(): void {
            NiriService.switchLayout()
        }

        function switchLayoutPrevious(): void {
            NiriService.switchLayoutPrevious()
        }

        function getCurrentLayout(): string {
            return NiriService.getCurrentKeyboardLayoutName()
        }

        function getLayouts(): string {
            return JSON.stringify(NiriService.keyboardLayoutNames)
        }
    }

}
