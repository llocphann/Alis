pragma Singleton
pragma ComponentBehavior: Bound

// From https://github.com/caelestia-dots/shell with modifications.
// License: GPLv3

import qs
import qs.modules.common
import qs.modules.common.functions
import qs.services
import Quickshell
import Quickshell.Io
import Quickshell.Hyprland
import QtQuick
import "brightnessPolicy.js" as BrightnessPolicy
import "antiFlashbangPolicy.js" as AntiFlashbangPolicy

/**
 * For managing brightness of monitors. Supports both brightnessctl and ddcutil.
 */
Singleton {
    id: root
    signal brightnessChanged()

    property var ddcMonitors: []
    property list<BrightnessMonitor> monitors: []
    property var _antiFlashbangScopes: ({})
    property var _antiFlashbangScopeList: []
    function getAntiFlashbangScopeForScreen(screen: ShellScreen): var {
        const name = screen?.name ?? ""
        if (name && root._antiFlashbangScopes[name])
            return root._antiFlashbangScopes[name]
        for (let i = 0; i < root._antiFlashbangScopeList.length; ++i) {
            const sc = root._antiFlashbangScopeList[i]
            if (sc && sc.modelData === screen)
                return sc
        }
        return (!name && root._antiFlashbangScopeList.length === 1)
            ? root._antiFlashbangScopeList[0]
            : null
    }
    property string backlightDevice: ""
    property bool backlightDetectionReady: false
    property int _bestBacklightMax: 0
    // last >0 level per screen.name; survives monitor recreation after dpms
    property var lastValidBrightness: ({})
    property bool asleep: false
    property bool _antiFlashbangResumeFromLockOrSleep: false
    readonly property bool antiFlashbangCapturePaused: GlobalStates.regionSelectorPreparing
        || GlobalStates.regionSelectorOpen || GlobalStates.annotationEditorOpen
    function hasActivelyPaintingVeil(): bool {
        for (let i = 0; i < root.monitors.length; ++i) {
            const m = root.monitors[i]
            if (m && (m.veilOpacity ?? 0) > 0.005 && !m.deferVeilPaint)
                return true
        }
        return false
    }
    readonly property bool _darkShellOverlayCovering: GlobalStates.settingsOverlayOpen
        || GlobalStates.sidebarRightOpen
        || GlobalStates.sidebarLeftOpen
        || GlobalStates.dashboardOpen
        || GlobalStates.overviewOpen
        || Boolean(AlisIntergration.nexus?.isOpen)
        || Boolean(AlisIntergration.alisFiles?.isOpen)
    readonly property bool antiFlashbangActive: Config.ready
        && (Config.options?.light?.antiFlashbang?.enable ?? false)
        && !root.asleep && !GlobalStates.screenLocked
        && (!(Config.options?.light?.antiFlashbang?.darkOnly ?? true) || Appearance.m3colors.darkmode)
        && (CompositorService.isNiri || CompositorService.isHyprland)

    onAsleepChanged: {
        if (root.asleep && (Config.options?.light?.antiFlashbang?.enable ?? false))
            root._antiFlashbangResumeFromLockOrSleep = true
    }
    Connections {
        target: GlobalStates
        function onScreenLockedChanged(): void {
            if (GlobalStates.screenLocked && (Config.options?.light?.antiFlashbang?.enable ?? false))
                root._antiFlashbangResumeFromLockOrSleep = true
        }
    }

    // Reconcile against the live screen list rather than binding to
    // Quickshell.screens: createObject() parents each monitor to root, so a
    // binding would strand a whole generation of BrightnessMonitors on every
    // screen change (hotplug, DPMS, mode switch). Still-connected screens keep
    // their existing BrightnessMonitor (and its running Timers/Processes);
    // disconnected ones are destroyed so they don't react to a dead screen.
    function _syncMonitors(): void {
        // Array.from is load-bearing: list<T> is a live view of the property, not
        // a snapshot, so holding it directly would alias the *new* list after the
        // assignment below and destroy the monitors we just built/kept.
        const prev = Array.from(root.monitors);
        const next = Quickshell.screens.map(screen => {
            const existing = prev.find(m => m.screen === screen)
                ?? prev.find(m => m.screen?.name && m.screen.name === screen?.name);
            if (existing) {
                existing.screen = screen;
                return existing;
            }
            return monitorComp.createObject(root, { screen });
        });
        root.monitors = next;
        for (const m of prev) {
            if (!next.includes(m)) m.destroy();
        }
    }

    function _detectBacklight(): void {
        root.backlightDetectionReady = false
        root.backlightDevice = ""
        root._bestBacklightMax = 0
        backlightDetectProc.running = false
        backlightDetectProc.running = true
    }

    function sleepBegin(): void {
        root.asleep = true
    }

    function restoreAfterWake(): void {
        root.asleep = false
        for (let i = 0; i < root.monitors.length; ++i)
            root.monitors[i].restoreLastGood();
    }

    Component.onCompleted: {
        root._syncMonitors()
        root._detectBacklight()
    }

    Connections {
        target: Quickshell
        function onScreensChanged(): void {
            if (root.asleep)
                return
            root._syncMonitors();
            root._detectBacklight();
        }
    }

    function getMonitorForScreen(screen: ShellScreen): var {
        return monitors.find(m => m.screen === screen);
    }

    function _targetMonitor(): var {
        const focusedName = CompositorService.isNiri
            ? (NiriService.currentOutput || GlobalStates.primaryScreen?.name || "")
            : (Hyprland.focusedMonitor?.name || GlobalStates.primaryScreen?.name || "");
        if (focusedName) {
            const matched = monitors.find(m => focusedName === m.screen?.name);
            if (matched)
                return matched;
        }
        return monitors.length > 0 ? monitors[0] : null;
    }

    function increaseBrightness(): void {
        const monitor = root._targetMonitor();
        if (!monitor) return;
        if (!monitor.ready)
            monitor.initialize();
        const cur = Number.isFinite(monitor.brightness) ? monitor.brightness : 0.5;
        monitor.setBrightness(cur + 0.05);
    }

    function decreaseBrightness(): void {
        const monitor = root._targetMonitor();
        if (!monitor) return;
        if (!monitor.ready)
            monitor.initialize();
        const cur = Number.isFinite(monitor.brightness) ? monitor.brightness : 0.5;
        monitor.setBrightness(cur - 0.05);
    }

    reloadableId: "brightness"
    readonly property string _nativeDispatch: NativeBin.dispatchPath
    readonly property string _nativeBin: NativeBin.directPath
    readonly property bool _preferDirectNative: NativeBin.ready && NativeBin.directAvailable
    property bool _directDaemonFailed: false
    property bool _backlightDaemonUnavailable: false

    property var _ddcNext: []

    onMonitorsChanged: {
        if (root.asleep)
            return
        if (ddcProc.running) {
            ddcProc.cancelledForRestart = true
            ddcProc.restartPending = true
            ddcProc.running = false
            return
        }
        ddcProc.cancelledForRestart = false
        ddcProc.restartPending = false
        ddcProc.running = true
    }

    Process {
        id: backlightDetectProc
        property bool timedOut: false
        property bool startObserved: false
        command: [root._nativeDispatch, "backlight", "list"]
        onRunningChanged: {
            if (backlightDetectProc.running) {
                backlightDetectProc.startObserved = false
                return
            }
            if (backlightDetectProc.startObserved)
                return

            backlightDetectTimeout.stop()
            root.backlightDetectionReady = true
            root.monitors.forEach(monitor => {
                if (!monitor.isDdc)
                    monitor.initialize()
            })
            console.warn("[Brightness] Failed to start brightnessctl backlight detection")
        }
        onStarted: {
            backlightDetectProc.startObserved = true
            backlightDetectProc.timedOut = false
            backlightDetectTimeout.restart()
        }
        stdout: SplitParser {
            splitMarker: "\n"
            onRead: line => {
                // brightnessctl machine format:
                // device,class,current,current-percent,max
                const parts = line.trim().split(",")
                if (parts.length < 5 || parts[1] !== "backlight")
                    return
                const name = parts[0]
                const max = Number(parts[parts.length - 1])
                if (!name || !Number.isFinite(max) || max <= 0)
                    return
                // Multi-backlight AMD laptops commonly expose a tiny stub and
                // the real panel device. The useful panel has the larger range.
                if (max > root._bestBacklightMax) {
                    root._bestBacklightMax = max
                    root.backlightDevice = name
                }
            }
        }
        onExited: {
            backlightDetectTimeout.stop()
            if (backlightDetectProc.timedOut)
                console.warn("[Brightness] brightnessctl backlight detection timed out")
            root.backlightDetectionReady = true
            root.monitors.forEach(monitor => {
                if (!monitor.isDdc)
                    monitor.initialize()
            })
        }
    }

    Timer {
        id: backlightDetectTimeout
        interval: 5000
        repeat: false
        onTriggered: {
            if (!backlightDetectProc.running)
                return
            backlightDetectProc.timedOut = true
            backlightDetectProc.running = false
        }
    }

    Process {
        id: ddcProc
        property bool timedOut: false
        property bool startObserved: false
        property bool cancelledForRestart: false
        property bool restartPending: false

        command: ["sh", "-c", "set -- /dev/i2c-*; [ -e \"$1\" ] || exit 0; exec ddcutil detect --brief"]
        stdout: SplitParser {
            splitMarker: "\n\n"
            onRead: data => {
                if (!data.startsWith("Display "))
                    return

                const lines = data.split("\n").map(l => l.trim())
                const monitorLine = lines.find(l => l.startsWith("Monitor:"))
                const busLine = lines.find(l => l.startsWith("I2C bus:"))
                if (!monitorLine || !busLine) {
                    console.warn("[Brightness] Ignoring malformed ddcutil display block")
                    return
                }

                const monitorParts = monitorLine.split(":")
                const model = (monitorParts.length >= 3
                    ? monitorParts.slice(2).join(":")
                    : monitorParts.slice(1).join(":"))
                    .trim()
                const busMarker = "/dev/i2c-"
                const busIndex = busLine.indexOf(busMarker)
                const busNum = busIndex >= 0
                    ? busLine.slice(busIndex + busMarker.length).trim()
                    : ""
                if (!model || !/^\d+$/.test(busNum)) {
                    console.warn("[Brightness] Ignoring invalid ddcutil monitor fields")
                    return
                }

                root._ddcNext.push({ model: model, busNum: busNum })
            }
        }
        onRunningChanged: {
            if (ddcProc.running) {
                ddcProc.startObserved = false
                root._ddcNext = []
                return
            }
            if (ddcProc.startObserved)
                return

            ddcTimeout.stop()
            root._ddcNext = []
            if (ddcProc.cancelledForRestart) {
                const shouldRestart = ddcProc.restartPending
                ddcProc.cancelledForRestart = false
                ddcProc.restartPending = false
                if (shouldRestart && !root.asleep) {
                    Qt.callLater(() => {
                        if (!root.asleep && !ddcProc.running)
                            ddcProc.running = true
                    })
                }
                return
            }
            console.warn("[Brightness] Failed to start ddcutil detection; keeping previous monitor snapshot")
        }
        onStarted: {
            ddcProc.startObserved = true
            ddcProc.timedOut = false
            ddcTimeout.restart()
        }
        onExited: (exitCode, exitStatus) => {
            ddcTimeout.stop()
            const wasCancelled = ddcProc.cancelledForRestart
            const shouldRestart = ddcProc.restartPending
            ddcProc.cancelledForRestart = false
            ddcProc.restartPending = false
            if (wasCancelled) {
                // Intentionally stopped for a fresh monitor probe after screen topology change.
            } else if (ddcProc.timedOut) {
                console.warn("[Brightness] ddcutil detection timed out; keeping previous monitor snapshot")
            } else if (exitCode === 0) {
                // A successful empty probe means all DDC displays disappeared.
                // Replace the snapshot even when no blocks were parsed so stale
                // model/bus mappings cannot survive a hot-unplug.
                root.ddcMonitors = root._ddcNext
                root.ddcMonitorsChanged()
            } else {
                // Preserve the last known-good mapping on transient probe errors.
                console.warn("[Brightness] ddcutil detect failed; keeping previous monitor snapshot", exitCode, exitStatus)
            }
            root._ddcNext = []
            if (shouldRestart && !root.asleep) {
                Qt.callLater(() => {
                    if (!root.asleep && !ddcProc.running)
                        ddcProc.running = true
                })
            }
        }
    }

    Timer {
        id: ddcTimeout
        interval: 30000
        repeat: false
        onTriggered: {
            if (!ddcProc.running)
                return
            ddcProc.timedOut = true
            ddcProc.running = false
        }
    }

    Process {
        id: setProc
    }

    component BrightnessMonitor: QtObject {
        id: monitor

        required property ShellScreen screen
        readonly property bool isDdc: {
            const match = root.ddcMonitors.find(m => screen?.model?.includes(m.model) && !root.monitors.slice(0, root.monitors.indexOf(this)).some(mon => mon.busNum === m.busNum));
            return !!match;
        }
        readonly property string busNum: {
            const match = root.ddcMonitors.find(m => screen?.model?.includes(m.model) && !root.monitors.slice(0, root.monitors.indexOf(this)).some(mon => mon.busNum === m.busNum));
            return match?.busNum ?? "";
        }
        property int rawMaxBrightness: 100
        property real brightness
        property real brightnessMultiplier: 1.0
        property real speculativeVeilMultiplier: 1.0
        property bool _dimmingDrop: false
        property bool _hwTrackingAnim: true
        property real _hwTargetMultiplier: 1.0
        property real _hwSettledMultiplier: 1.0
        property bool _hwWriteFailed: false
        property bool _sysfsPaintGraceElapsed: false
        property var sysfsVeilGraceTimer: Timer {
            id: sysfsVeilGraceTimer
            interval: 22
            repeat: false
            onTriggered: monitor._sysfsPaintGraceElapsed = true
        }
        readonly property bool _expectedFloorDeficit: {
            if (!monitor.hasHardwareBacklightControl || monitor.rawMaxBrightness <= 0 || !Number.isFinite(monitor.brightness))
                return false
            const plannedRaw = Math.max(Math.floor(monitor.brightness * monitor._effectiveVeilTarget * monitor.rawMaxBrightness), 1)
            const expectedHw = AntiFlashbangPolicy.actualHardwareMultiplier(plannedRaw, monitor.rawMaxBrightness, monitor.brightness)
            return expectedHw > monitor._effectiveVeilTarget + 0.02
        }
        readonly property bool hasHardwareBacklightControl: monitor.isDdc || root.backlightDevice.length > 0
        readonly property real _effectiveVeilTarget: Math.min(monitor.brightnessMultiplier, monitor.speculativeVeilMultiplier)
        readonly property real veilOpacity: (root && root.antiFlashbangActive && !root.antiFlashbangCapturePaused)
            ? (AntiFlashbangPolicy.veilOpacityForTarget(
                monitor._effectiveVeilTarget,
                monitor.hasHardwareBacklightControl ? monitor._hwSettledMultiplier : 1.0,
                0.85
            ) ?? 0.0)
            : 0.0
        readonly property bool deferVeilPaint: monitor.veilOpacity > 0.002
            && !monitor.isDdc
            && monitor.hasHardwareBacklightControl
            && !monitor._hwWriteFailed
            && !monitor._sysfsPaintGraceElapsed
            && monitor.speculativeVeilMultiplier >= 0.999
            && !monitor._expectedFloorDeficit
        onVeilOpacityChanged: {
            if (monitor.veilOpacity > 0.002 && !monitor.isDdc && monitor.hasHardwareBacklightControl && !monitor._hwWriteFailed) {
                if (!monitor._sysfsPaintGraceElapsed && !sysfsVeilGraceTimer.running)
                    sysfsVeilGraceTimer.restart()
            } else {
                sysfsVeilGraceTimer.stop()
                monitor._sysfsPaintGraceElapsed = false
            }
        }
        property real multipliedBrightness: Math.max(0, Math.min(1, brightness * (root.antiFlashbangActive ? brightnessMultiplier : 1)))
        property bool ready: false
        property bool animateChanges: !monitor.isDdc
        property bool writePending: false
        property int _lastSyncedRaw: -1

        Behavior on _hwSettledMultiplier {
            // Sysfs backlight writes commit physically before hwWriteProc exits;
            // lingering a 45ms animation double-dims under the veil and causes a
            // visible flash-bounce. Keep the smooth fade for slow DDC monitors only.
            enabled: monitor._hwTrackingAnim && root.antiFlashbangActive && monitor.isDdc
            NumberAnimation {
                duration: 140
                easing.type: Easing.OutCubic
            }
        }

        onBrightnessChanged: {
            if (!monitor.ready) return;
            root.brightnessChanged();
        }

        Behavior on multipliedBrightness {
            // Instant attack on flashbang dimming drops; smooth ease-out on recovery
            // and normal user brightness adjustments.
            enabled: monitor.animateChanges && !(root.antiFlashbangActive && monitor._dimmingDrop)
            NumberAnimation {
                duration: root.antiFlashbangActive
                    ? AntiFlashbangPolicy.bounded(Config.options?.light?.antiFlashbang?.responseMs, 80, 40, 500) : 200
                easing.type: Easing.BezierSpline
                easing.bezierCurve: Appearance.animationCurves.expressiveEffects
            }
        }
        onMultipliedBrightnessChanged: {
            if (!monitor.ready) return
            // Leading-edge flush for immediate 0ms hardware attack (even during an
            // active coalesce window on urgent flashbang drops), followed by
            // trailing-edge coalescing during recovery and normal user drags.
            if (!setTimer.running || (monitor._dimmingDrop && !monitor.isDdc)) {
                monitor.writePending = false
                syncBrightness()
                setTimer.restart()
            } else {
                monitor.writePending = true
            }
        }

        function restoreLastGood(): void {
            monitor._lastSyncedRaw = -1
            const screenName = monitor.screen?.name ?? ""
            const value = BrightnessPolicy.pickRestoreValue(
                root.lastValidBrightness[screenName],
                monitor.brightness
            )
            if (!Number.isFinite(value)) {
                initialize()
                return
            }
            if (screenName)
                root.lastValidBrightness[screenName] = value
            monitor.ready = false
            monitor.brightness = value
            monitor.ready = true
            syncBrightness()
            if (monitor.isDdc)
                ddcRetryTimer.restart()
        }

        function initialize() {
            monitor.ready = false;
            monitor._lastSyncedRaw = -1;
            if (isDdc) {
                initProc.command = ["ddcutil", "-b", busNum, "getvcp", "10", "--brief"]
            } else if (!root.backlightDetectionReady) {
                return
            } else if (root.backlightDevice.length > 0) {
                initProc.command = [root._nativeDispatch, "backlight", "get", root.backlightDevice]
            } else {
                const screenName = monitor.screen?.name ?? ""
                const lastGood = root.lastValidBrightness[screenName]
                const resolved = BrightnessPolicy.resolveHardwareBrightness(Number.NaN, 0, lastGood)
                monitor.brightness = Number.isFinite(resolved.value) ? resolved.value : Number.NaN
                monitor.ready = true
                return
            }
            initProc.running = true;
        }

        function _finishInitialization(): void {
            if (monitor.ready)
                return
            const screenName = monitor.screen?.name ?? ""
            const value = BrightnessPolicy.pickRestoreValue(
                root.lastValidBrightness[screenName],
                monitor.brightness
            )
            if (Number.isFinite(value)) {
                if (screenName)
                    root.lastValidBrightness[screenName] = value
                monitor.brightness = value
                monitor.ready = true
                syncBrightness()
                return
            }
            monitor.ready = true
        }

        readonly property Process initProc: Process {
            property bool startObserved: false
            property bool timedOut: false
            stdout: SplitParser {
                onRead: data => {
                    const parts = data.trim().split(/\s+/)
                    const current = Number(parts[parts.length - 2])
                    const max = Number(parts[parts.length - 1])
                    const screenName = monitor.screen?.name ?? ""
                    const lastGood = root.lastValidBrightness[screenName]
                    const resolved = BrightnessPolicy.resolveHardwareBrightness(current, max, lastGood)
                    if (Number.isFinite(resolved.rawMax))
                        monitor.rawMaxBrightness = resolved.rawMax
                    if (Number.isFinite(resolved.value)) {
                        monitor.brightness = resolved.value
                        if (screenName && resolved.value >= 0.01)
                            root.lastValidBrightness[screenName] = resolved.value
                    }
                    monitor.ready = true
                    if (resolved.restore)
                        monitor.syncBrightness()
                }
            }
            onRunningChanged: {
                if (initProc.running) {
                    initProc.startObserved = false
                    return
                }
                if (initProc.startObserved)
                    return

                initTimeout.stop()
                console.warn("[Brightness] Failed to start monitor brightness initialization")
                monitor._finishInitialization()
            }
            onStarted: {
                initProc.startObserved = true
                initProc.timedOut = false
                initTimeout.restart()
            }
            onExited: {
                initTimeout.stop()
                if (initProc.timedOut)
                    console.warn("[Brightness] Monitor brightness initialization timed out")
                monitor._finishInitialization()
            }
        }

        property var initTimeout: Timer {
            interval: 30000
            repeat: false
            onTriggered: {
                if (!initProc.running)
                    return
                initProc.timedOut = true
                initProc.running = false
            }
        }

        property var ddcRetryTimer: Timer {
            interval: 800
            onTriggered: monitor.syncBrightness()
        }

        // Coalesce animation frames. DDC needs a longer debounce; backlight
        // devices are capped near 30 writes/second so high-range AMD devices do
        // not spawn a process for every QML animation frame. Fixes #188.
        property var setTimer: Timer {
            id: setTimer
            interval: monitor.isDdc ? 300 : 32
            onTriggered: {
                if (!monitor.writePending) return
                monitor.writePending = false
                syncBrightness();
            }
        }

        property bool _destroyed: false
        property bool _manualBrightnessPending: false

        function _completeHwWrite(ok: bool, writtenRaw: int, writtenBase: real): void {
            if (ok && writtenRaw > 0) {
                monitor._hwWriteFailed = false
                if (monitor.hasHardwareBacklightControl) {
                    const achievedMult = AntiFlashbangPolicy.actualHardwareMultiplier(
                        writtenRaw, monitor.rawMaxBrightness, writtenBase)
                    monitor._hwTargetMultiplier = achievedMult
                    monitor._hwSettledMultiplier = achievedMult
                }
            } else {
                monitor._hwWriteFailed = true
            }
        }

        function _drainQueuedHwWrite(): void {
            if (monitor._destroyed || hwWriteProc.running || backlightDaemon._inFlightRaw >= 0 || hwWriteProc._queuedRaw < 0)
                return
            const nextRaw = hwWriteProc._queuedRaw
            const nextBase = hwWriteProc._queuedBase
            hwWriteProc._queuedRaw = -1
            monitor._dispatchHwWrite(nextRaw, nextBase)
        }

        // Persistent stdin backlight daemon (0 forks/s): direct sysfs fast path +
        // persistent systemd-logind D-Bus fallback inside `alis-native backlight daemon`.
        readonly property Process backlightDaemon: Process {
            id: backlightDaemon
            property int _inFlightRaw: -1
            property real _inFlightBase: 1.0
            property bool _startObserved: false
            stdinEnabled: true
            running: false
            stdout: SplitParser {
                splitMarker: "\n"
                onRead: line => {
                    const trimmed = String(line ?? "").trim()
                    if (!trimmed.length)
                        return
                    backlightDaemonWatchdog.stop()
                    const writtenRaw = backlightDaemon._inFlightRaw
                    const writtenBase = backlightDaemon._inFlightBase
                    backlightDaemon._inFlightRaw = -1
                    const ok = trimmed.startsWith("ok")
                    if (writtenRaw > 0)
                        monitor._completeHwWrite(ok, writtenRaw, writtenBase)
                    if (hwWriteProc._queuedRaw >= 0 && !monitor._destroyed)
                        Qt.callLater(monitor._drainQueuedHwWrite)
                }
            }
            onStarted: {
                _startObserved = true
                if (_inFlightRaw > 0) {
                    backlightDaemonWatchdog.restart()
                    backlightDaemon.write(`set ${_inFlightRaw} ${root.backlightDevice}\n`)
                }
            }
            onRunningChanged: {
                if (running) {
                    _startObserved = false
                    return
                }
                if (!_startObserved) {
                    backlightDaemonWatchdog.stop()
                    const pendingRaw = _inFlightRaw
                    const pendingBase = _inFlightBase
                    _inFlightRaw = -1
                    if (root._preferDirectNative && !root._directDaemonFailed) {
                        root._directDaemonFailed = true
                        if (pendingRaw > 0 && !monitor._destroyed)
                            monitor._dispatchHwWrite(pendingRaw, pendingBase)
                        return
                    }
                    root._backlightDaemonUnavailable = true
                    if (pendingRaw > 0 && !monitor._destroyed)
                        monitor._dispatchHwWriteViaProc(pendingRaw, pendingBase)
                }
            }
            onExited: (exitCode, _exitStatus) => {
                backlightDaemonWatchdog.stop()
                const pendingRaw = _inFlightRaw
                const pendingBase = _inFlightBase
                _inFlightRaw = -1
                if (exitCode !== 0 && root._preferDirectNative && !root._directDaemonFailed) {
                    root._directDaemonFailed = true
                    if (pendingRaw > 0 && !monitor._destroyed)
                        monitor._dispatchHwWrite(pendingRaw, pendingBase)
                    return
                }
                if (pendingRaw > 0 && !monitor._destroyed) {
                    root._backlightDaemonUnavailable = true
                    monitor._dispatchHwWriteViaProc(pendingRaw, pendingBase)
                }
            }
        }

        property var backlightDaemonWatchdog: Timer {
            id: backlightDaemonWatchdog
            interval: 1500
            repeat: false
            onTriggered: {
                if (backlightDaemon._inFlightRaw < 0)
                    return
                const raw = backlightDaemon._inFlightRaw
                const base = backlightDaemon._inFlightBase
                backlightDaemon._inFlightRaw = -1
                backlightDaemon.running = false
                root._backlightDaemonUnavailable = true
                if (!monitor._destroyed)
                    monitor._dispatchHwWriteViaProc(raw, base)
            }
        }

        // Serialized closed-loop hardware writer (used for DDC monitors and fallback).
        readonly property Process hwWriteProc: Process {
            id: hwWriteProc
            property int _inFlightRaw: -1
            property real _inFlightBase: 1.0
            property int _queuedRaw: -1
            property real _queuedBase: 1.0
            property bool _startObserved: false
            property bool _timedOut: false
            onStarted: {
                _startObserved = true
                _timedOut = false
                hwWriteWatchdog.restart()
            }
            onRunningChanged: {
                if (running) {
                    _startObserved = false
                    return
                }
                if (!_startObserved && _inFlightRaw >= 0) {
                    hwWriteWatchdog.stop()
                    _inFlightRaw = -1
                    monitor._hwWriteFailed = true
                }
                if (_queuedRaw >= 0 && !monitor._destroyed)
                    Qt.callLater(monitor._drainQueuedHwWrite)
            }
            onExited: (exitCode, exitStatus) => {
                hwWriteWatchdog.stop()
                const writtenRaw = _inFlightRaw
                const writtenBase = _inFlightBase
                _inFlightRaw = -1
                monitor._completeHwWrite(exitCode === 0 && !_timedOut, writtenRaw, writtenBase)
                if (_queuedRaw >= 0 && !monitor._destroyed)
                    Qt.callLater(monitor._drainQueuedHwWrite)
            }
        }

        property var hwWriteWatchdog: Timer {
            id: hwWriteWatchdog
            interval: monitor.isDdc ? 3500 : 1500
            repeat: false
            onTriggered: {
                if (!hwWriteProc.running)
                    return
                hwWriteProc._timedOut = true
                hwWriteProc.running = false
            }
        }

        function _dispatchHwWriteViaProc(rawVal: int, baseBri: real): void {
            let cmd = null
            if (isDdc) {
                if (!busNum)
                    return
                cmd = ["ddcutil", "-b", busNum, "setvcp", "10", `${rawVal}`]
            } else if (root.backlightDevice.length > 0) {
                cmd = [
                    root._nativeDispatch, "backlight", "set", `${rawVal}`, "--device", root.backlightDevice
                ]
            }
            if (!cmd)
                return
            if (hwWriteProc.running) {
                hwWriteProc._queuedRaw = rawVal
                hwWriteProc._queuedBase = baseBri
                return
            }
            hwWriteProc._queuedRaw = -1
            hwWriteProc._inFlightRaw = rawVal
            hwWriteProc._inFlightBase = baseBri
            hwWriteProc._startObserved = false
            hwWriteProc._timedOut = false
            hwWriteProc.command = cmd
            hwWriteProc.running = true
        }

        function _dispatchHwWrite(rawVal: int, baseBri: real): void {
            if (!isDdc && root.backlightDevice.length > 0 && !root._backlightDaemonUnavailable) {
                if (backlightDaemon._inFlightRaw >= 0 || hwWriteProc.running) {
                    hwWriteProc._queuedRaw = rawVal
                    hwWriteProc._queuedBase = baseBri
                    return
                }
                hwWriteProc._queuedRaw = -1
                backlightDaemon._inFlightRaw = rawVal
                backlightDaemon._inFlightBase = baseBri
                if (backlightDaemon.running) {
                    backlightDaemonWatchdog.restart()
                    backlightDaemon.write(`set ${rawVal} ${root.backlightDevice}\n`)
                } else {
                    const exe = (root._preferDirectNative && !root._directDaemonFailed)
                        ? root._nativeBin
                        : root._nativeDispatch
                    backlightDaemon.command = [exe, "backlight", "daemon", "--device", root.backlightDevice]
                    backlightDaemon.running = true
                }
                return
            }
            monitor._dispatchHwWriteViaProc(rawVal, baseBri)
        }

        function syncBrightness() {
            const brightnessValue = monitor.multipliedBrightness
            if (!Number.isFinite(brightnessValue) || !Number.isFinite(monitor.brightness) || monitor.brightness < 0.005)
                return
            const rawValueRounded = Math.max(Math.floor(brightnessValue * monitor.rawMaxBrightness), 1);
            const isManual = monitor._manualBrightnessPending
            monitor._manualBrightnessPending = false
            // Weber JND deadband for continuous anti-flashbang tracking on high-resolution
            // backlights: suppress sub-perceptual raw writes while always allowing explicit
            // user changes, urgent dimming attacks, exact full-brightness restoration, and endpoints.
            const restoringFull = Math.abs(monitor.brightnessMultiplier - 1.0) < 0.005
            const jndRawStep = (!isDdc && !isManual && !monitor._dimmingDrop && !restoringFull
                && monitor._lastSyncedRaw > 0
                && monitor.rawMaxBrightness >= 100 && rawValueRounded > 1
                && rawValueRounded < monitor.rawMaxBrightness)
                ? Math.max(1, Math.round(monitor._lastSyncedRaw * 0.006))
                : 1
            if (!isDdc && monitor._lastSyncedRaw > 0 && Math.abs(rawValueRounded - monitor._lastSyncedRaw) < jndRawStep) {
                if (monitor.hasHardwareBacklightControl && !monitor._hwWriteFailed
                        && hwWriteProc._inFlightRaw < 0 && backlightDaemon._inFlightRaw < 0) {
                    const floorMult = AntiFlashbangPolicy.actualHardwareMultiplier(
                        monitor._lastSyncedRaw, monitor.rawMaxBrightness, monitor.brightness)
                    monitor._hwTargetMultiplier = floorMult
                    monitor._hwSettledMultiplier = floorMult
                }
                return
            }
            monitor._lastSyncedRaw = rawValueRounded
            monitor._dispatchHwWrite(rawValueRounded, monitor.brightness)
        }

        function setBrightness(value: real): void {
            value = Math.max(0, Math.min(1, value));
            monitor._dimmingDrop = false;
            monitor._manualBrightnessPending = true;
            const screenName = monitor.screen?.name ?? ""
            if (screenName && value >= 0.01)
                root.lastValidBrightness[screenName] = value
            monitor.brightness = value;
        }

        function setBrightnessMultiplier(value: real, instantDrop = true): void {
            const next = AntiFlashbangPolicy.bounded(value, 1, .05, 1);
            monitor._dimmingDrop = root.antiFlashbangActive && instantDrop && (next < monitor.brightnessMultiplier - 0.004);
            if (root.antiFlashbangActive && !instantDrop && !monitor.isDdc && monitor.hasHardwareBacklightControl && next < monitor.brightnessMultiplier) {
                // Smooth manual toggle-ON settle: let hardware brightness ease without
                // slamming a transient black compositor veil on top of sysfs updates,
                // while retaining any unachievable raw=1 floor deficit as smooth optical veil.
                const plannedRaw = Math.max(Math.floor(monitor.brightness * next * monitor.rawMaxBrightness), 1);
                const expectedHw = AntiFlashbangPolicy.actualHardwareMultiplier(
                    plannedRaw, monitor.rawMaxBrightness, monitor.brightness);
                const floorTracked = Math.max(next, expectedHw);
                monitor._hwTargetMultiplier = floorTracked;
                monitor._hwSettledMultiplier = floorTracked;
            }
            monitor.brightnessMultiplier = next;
        }

        function setSpeculativeVeil(value: real): void {
            monitor.speculativeVeilMultiplier = AntiFlashbangPolicy.bounded(value, 1, .05, 1);
        }

        function resetAntiFlashbang(): void {
            monitor._dimmingDrop = false;
            monitor._manualBrightnessPending = true;
            monitor.speculativeVeilMultiplier = 1.0;
            monitor._hwWriteFailed = false;
            monitor._hwTrackingAnim = false;
            monitor._hwTargetMultiplier = 1.0;
            monitor._hwSettledMultiplier = 1.0;
            monitor._hwTrackingAnim = true;
            monitor.brightnessMultiplier = 1.0;
        }

        Component.onCompleted: {
            initialize();
        }
        Component.onDestruction: {
            monitor._destroyed = true
            setTimer.stop()
            sysfsVeilGraceTimer.stop()
            hwWriteWatchdog.stop()
            backlightDaemonWatchdog.stop()
            if (backlightDaemon.running)
                backlightDaemon.running = false
            ddcRetryTimer.stop()
        }

        onBusNumChanged: {
            initialize();
        }
    }

    Component {
        id: monitorComp

        BrightnessMonitor {}
    }

    readonly property var _sharedLuminanceMemory: AntiFlashbangPolicy.createLuminanceMemory(128)
    readonly property string _luminanceMemoryPath: `${Directories.stateUserPath}/anti-flashbang-memory.json`
    property bool _memoryLoadRequested: false
    property bool _memoryLoaded: false
    property bool _memoryDirty: false

    function _ensureLuminanceMemoryLoaded(): void {
        if (root._memoryLoadRequested)
            return
        root._memoryLoadRequested = true
        luminanceMemoryFile.path = FileUtils.trimFileProtocol(root._luminanceMemoryPath)
    }

    function _markLuminanceMemoryDirty(): void {
        root._memoryDirty = true
        if (!memorySaveTimer.running)
            memorySaveTimer.restart()
    }

    function flushLuminanceMemory(): void {
        if (!root._memoryDirty)
            return
        root._memoryDirty = false
        memorySaveTimer.stop()
        const payload = JSON.stringify(root._sharedLuminanceMemory.exportPersistent())
        if (!memoryDirReady) {
            memoryDirProc._pendingPayload = payload
            memoryDirProc.command = ["/bin/mkdir", "-p", Directories.stateUserPath]
            memoryDirProc.running = true
            return
        }
        const plainPath = FileUtils.trimFileProtocol(root._luminanceMemoryPath)
        if (luminanceMemoryFile.path !== plainPath)
            luminanceMemoryFile.path = plainPath
        luminanceMemoryFile.setText(payload)
    }

    property bool memoryDirReady: false
    Process {
        id: memoryDirProc
        property string _pendingPayload: ""
        onExited: exitCode => {
            if (exitCode === 0) {
                root.memoryDirReady = true
                if (_pendingPayload.length > 0) {
                    const p = _pendingPayload
                    _pendingPayload = ""
                    const plainPath = FileUtils.trimFileProtocol(root._luminanceMemoryPath)
                    if (luminanceMemoryFile.path !== plainPath)
                        luminanceMemoryFile.path = plainPath
                    luminanceMemoryFile.setText(p)
                }
            } else {
                _pendingPayload = ""
            }
        }
    }

    FileView {
        id: luminanceMemoryFile
        path: ""
        watchChanges: false
        atomicWrites: true
        printErrors: false
        onLoaded: {
            if (root._memoryLoaded)
                return
            root._memoryLoaded = true
            const raw = luminanceMemoryFile.text()
            if (!raw || raw.trim().length === 0)
                return
            try {
                const parsed = JSON.parse(raw)
                root._sharedLuminanceMemory.importPersistent(parsed)
            } catch (_e) {}
        }
        onLoadFailed: {
            root._memoryLoaded = true
        }
    }

    Timer {
        id: memorySaveTimer
        interval: 4000
        repeat: false
        onTriggered: root.flushLuminanceMemory()
    }

    onAntiFlashbangActiveChanged: {
        if (root.antiFlashbangActive)
            root._ensureLuminanceMemoryLoaded()
        else if (root._memoryDirty)
            root.flushLuminanceMemory()
    }

    // Pre-emptive + real-time damage-driven Anti-Flashbang per screen.
    // Combines: (1) hashed persistent + session per-window/tab/app/workspace luminance
    // memory for 0ms pre-dimming before bright transitions finish rendering, (2) speculative
    // veil-only micro-shield for unseen high-risk openings/tabs/workspaces, (3) pre-mapped
    // click-through Wayland Overlay veil with closed-loop hardware handoff, and (4) 16ms
    // damage-driven Rust screencopy for sub-frame in-app catches.
    Variants {
        model: Quickshell.screens
        Scope {
            id: screenScope
            required property var modelData
            readonly property var monitor: root.getMonitorForScreen(screenScope.modelData)
            readonly property bool samplingEnabled: root.antiFlashbangActive
            readonly property bool captureActive: screenScope.samplingEnabled
                && !root.antiFlashbangCapturePaused
                && !captureResumeGuardTimer.running
            readonly property var luminanceMemory: root._sharedLuminanceMemory

            Timer {
                id: captureResumeGuardTimer
                interval: 280
                repeat: false
            }

            Connections {
                target: root
                function onAntiFlashbangCapturePausedChanged(): void {
                    if (root.antiFlashbangCapturePaused) {
                        captureResumeGuardTimer.stop()
                        releaseHoldTimer.stop()
                        screenScope._clearSpeculativeShield()
                    } else if (screenScope.samplingEnabled) {
                        screenScope._lastTransitionMs = Date.now()
                        captureResumeGuardTimer.restart()
                        if (!root._darkShellOverlayCovering)
                            screenScope._preemptForCurrentContext(260)
                    }
                }
            }
            property real _renderedVeilAlpha: 0.0
            property real _lastKnownVeilAlpha: 0.0
            property var _veilHistory: []
            property double _veilCommitGuardUntilMs: 0
            property real _preemptiveMultiplier: 1.0
            property double _preemptiveUntilMs: 0
            property double _lastTransitionMs: 0
            property double _manualEnableAtMs: 0
            property bool _baselineApplied: true
            property real _pendingReleaseMultiplier: 1.0

            function _policySettings(): var {
                return {
                    threshold: Config.options?.light?.antiFlashbang?.threshold,
                    strength: Config.options?.light?.antiFlashbang?.strength,
                    minMultiplier: Config.options?.light?.antiFlashbang?.minMultiplier
                }
            }

            function _windowBelongsToScreen(win): bool {
                if (!win)
                    return Quickshell.screens.length <= 1
                        || !NiriService.currentOutput
                        || NiriService.currentOutput === screenScope.modelData.name
                const ws = (win.workspace_id !== undefined && win.workspace_id !== null)
                    ? NiriService.workspaces?.[win.workspace_id]
                    : null
                const out = String(ws?.output ?? "")
                if (out.length > 0)
                    return out === screenScope.modelData.name
                return Quickshell.screens.length <= 1
                    || !NiriService.currentOutput
                    || NiriService.currentOutput === screenScope.modelData.name
            }

            function _recordVeilPoint(tsMs: double, alpha: real): void {
                const a = AntiFlashbangPolicy.bounded(alpha, 0, 0, 0.88)
                const hist = screenScope._veilHistory.slice()
                // Keep chronological order even when a real frameCommitted arrives
                // slightly earlier than a predicted +16ms entry.
                while (hist.length > 0 && hist[hist.length - 1].t >= tsMs)
                    hist.pop()
                hist.push({ t: tsMs, alpha: a })
                if (hist.length > 24)
                    hist.splice(0, hist.length - 24)
                screenScope._veilHistory = hist
            }

            function _clearSpeculativeShield(): void {
                speculativeShieldTimer.stop()
                if (screenScope.monitor && screenScope.monitor.speculativeVeilMultiplier < 0.999)
                    screenScope.monitor.setSpeculativeVeil(1.0)
            }

            function _armSpeculativeShield(durationMs: int): void {
                if (!screenScope.samplingEnabled || !screenScope.monitor)
                    return
                const specMult = AntiFlashbangPolicy.speculativeShieldMultiplier(screenScope._policySettings())
                if (specMult < 0.98 && specMult < screenScope.monitor.brightnessMultiplier - 0.01) {
                    screenScope.monitor.setSpeculativeVeil(specMult)
                    speculativeShieldTimer.interval = Math.max(80, Number(durationMs) || 180)
                    speculativeShieldTimer.restart()
                }
            }

            function _applyTargetMultiplier(nextMult: real, immediateRelease: bool, instantDrop = true): void {
                const mon = screenScope.monitor
                if (!mon || !screenScope.samplingEnabled)
                    return
                const boundedNext = AntiFlashbangPolicy.bounded(nextMult, 1, 0.05, 1)
                const cur = mon.brightnessMultiplier
                const reachingFullRecovery = boundedNext > 0.999 && cur < 0.999
                if (Math.abs(boundedNext - cur) <= 0.004 && !reachingFullRecovery) {
                    releaseHoldTimer.stop()
                    screenScope._pendingReleaseMultiplier = cur
                    return
                }
                if (boundedNext < cur - 0.004) {
                    // Attack (dimming down) is instant unless manually settling baseline on toggle-ON.
                    releaseHoldTimer.stop()
                    screenScope._pendingReleaseMultiplier = boundedNext
                    mon.setBrightnessMultiplier(boundedNext, instantDrop)
                    return
                }
                if (immediateRelease) {
                    releaseHoldTimer.stop()
                    screenScope._pendingReleaseMultiplier = boundedNext
                    mon.setBrightnessMultiplier(boundedNext, true)
                    return
                }
                // Release (brightening up) uses a brief anti-flicker hold so
                // transient loading/strobe frames never flash through.
                screenScope._pendingReleaseMultiplier = boundedNext
                if (!releaseHoldTimer.running)
                    releaseHoldTimer.restart()
            }

            function _preemptForLightness(predictedLightness: real, lockMs: int): void {
                if (!screenScope.samplingEnabled || !Number.isFinite(predictedLightness))
                    return
                const mult = AntiFlashbangPolicy.multiplier(predictedLightness, screenScope._policySettings())
                const mon = screenScope.monitor
                if (!mon)
                    return
                if (mult < mon.brightnessMultiplier - 0.01) {
                    screenScope._clearSpeculativeShield()
                    screenScope._preemptiveMultiplier = mult
                    screenScope._preemptiveUntilMs = Date.now() + Math.max(80, Number(lockMs) || 260)
                    screenScope._applyTargetMultiplier(mult, false)
                } else if (mult >= 0.98) {
                    // Known dark target: clear speculative shield & stale pre-emptive lock promptly.
                    screenScope._clearSpeculativeShield()
                    screenScope._preemptiveUntilMs = 0
                    screenScope._preemptiveMultiplier = 1.0
                }
            }

            function _windowForWorkspace(wsId): var {
                const ws = NiriService.workspaces?.[wsId]
                if (!ws)
                    return null
                const list = NiriService.windows ?? []
                if (ws.active_window_id !== undefined && ws.active_window_id !== null) {
                    const found = list.find(w => w.id === ws.active_window_id)
                    if (found)
                        return found
                }
                return list.find(w => String(w.workspace_id) === String(wsId)) ?? null
            }

            function _preemptForCurrentContext(lockMs: int): void {
                if (!screenScope.samplingEnabled || !CompositorService.isNiri)
                    return
                const win = NiriService.activeWindow
                if (win && screenScope._windowBelongsToScreen(win)) {
                    const hit = screenScope.luminanceMemory.lookupWindow(win.id, win.app_id, win.title)
                    if (Number.isFinite(hit)) {
                        screenScope._preemptForLightness(hit, lockMs)
                        return
                    }
                }
                const wsId = NiriService.focusedWorkspaceId
                if (wsId) {
                    const ws = NiriService.workspaces?.[wsId]
                    if (ws?.output && ws.output !== screenScope.modelData.name)
                        return
                    const hitWs = screenScope.luminanceMemory.lookupWorkspace(wsId, win)
                    if (Number.isFinite(hitWs))
                        screenScope._preemptForLightness(hitWs, lockMs)
                }
            }

            function _handleMeasuredSample(rawLightness: real): void {
                if (!screenScope.captureActive || sampler.consecutiveFailures > 2)
                    return
                const nowMs = Date.now()
                // During a steep veil RISE (attack / speculative shield ON), skip ambiguous
                // low/mid samples captured mid-swap — never drop an emergency bright flash,
                // and schedule a quick follow-up in oneshot mode so static screens don't stall.
                if (nowMs < screenScope._veilCommitGuardUntilMs && rawLightness < 45) {
                    sampler.request(32)
                    return
                }
                const hist = screenScope._veilHistory
                const useHistory = hist.length > 0 && (nowMs - hist[hist.length - 1].t) < 400
                const effectiveVeil = useHistory
                    ? AntiFlashbangPolicy.lookupVeilAlphaAt(
                        hist, nowMs - 10, screenScope._renderedVeilAlpha)
                    : screenScope._renderedVeilAlpha
                const trueLightness = AntiFlashbangPolicy.compensateVeilLightness(
                    rawLightness, effectiveVeil)
                if (!Number.isFinite(trueLightness))
                    return

                let target = AntiFlashbangPolicy.multiplier(trueLightness, screenScope._policySettings())
                if (nowMs < screenScope._preemptiveUntilMs) {
                    // During the pre-emptive transition window, real samples may tighten dimming
                    // immediately, but cannot prematurely release from a stale pre-transition frame.
                    target = Math.min(target, screenScope._preemptiveMultiplier)
                }

                // First real post-transition sample resolves any speculative veil cleanly:
                // real bright detections hand off straight into brightnessMultiplier at 0ms,
                // while dark frames before 28ms wait out frame-0 painting before clearing.
                const isManualToggleBaseline = !screenScope._baselineApplied
                    && screenScope._lastTransitionMs >= screenScope._manualEnableAtMs
                    && (nowMs - screenScope._manualEnableAtMs) < 900
                screenScope._baselineApplied = true
                const transitionAgeMs = nowMs - screenScope._lastTransitionMs
                if (screenScope.monitor && screenScope.monitor.speculativeVeilMultiplier < 0.999) {
                    if (target < screenScope.monitor.speculativeVeilMultiplier - 0.01 || transitionAgeMs >= 28) {
                        screenScope._applyTargetMultiplier(target, false, true)
                        screenScope._clearSpeculativeShield()
                    }
                } else {
                    screenScope._applyTargetMultiplier(target, isManualToggleBaseline, !isManualToggleBaseline)
                }

                // Record ground-truth lightness once transition animation and veil are stable
                // (works on BOTH hardware-backlight and software-veil / low-brightness monitors!).
                const curVeil = screenScope.monitor?.veilOpacity ?? 0
                const veilStable = Math.abs(curVeil - effectiveVeil) < 0.04
                    && nowMs >= screenScope._veilCommitGuardUntilMs
                if (CompositorService.isNiri && veilStable && (nowMs - screenScope._lastTransitionMs) >= 200) {
                    const win = NiriService.activeWindow
                    if (screenScope._windowBelongsToScreen(win)) {
                        const wsId = win?.workspace_id ?? NiriService.focusedWorkspaceId
                        const changed = screenScope.luminanceMemory.record(
                            win?.id, win?.app_id, win?.title, wsId, trueLightness)
                        if (changed)
                            root._markLuminanceMemoryDirty()
                    }
                }
            }

            // Expose read-only targetMultiplier for diagnostics / legacy observers.
            readonly property real targetMultiplier: {
                if (sampler.consecutiveFailures > 2)
                    return 1
                const trueLuma = AntiFlashbangPolicy.compensateVeilLightness(
                    sampler.lastLightness, screenScope._renderedVeilAlpha)
                return AntiFlashbangPolicy.multiplier(trueLuma, screenScope._policySettings())
            }

            Timer {
                id: releaseHoldTimer
                interval: 140
                repeat: false
                onTriggered: {
                    if (screenScope.samplingEnabled && screenScope.monitor)
                        screenScope.monitor.setBrightnessMultiplier(screenScope._pendingReleaseMultiplier)
                }
            }

            Timer {
                id: speculativeShieldTimer
                interval: 180
                repeat: false
                onTriggered: screenScope._clearSpeculativeShield()
            }

            readonly property real _effectivePaintedVeilAlpha: (screenScope.samplingEnabled
                && screenScope.monitor && !screenScope.monitor.deferVeilPaint)
                ? (screenScope.monitor.veilOpacity ?? 0)
                : 0

            // Non-starving 20ms fallback sync so _renderedVeilAlpha keeps pace during
            // continuous hardware handoff ramps even when frameSwapped isn't delivered.
            Timer {
                id: veilSyncTimer
                interval: 20
                repeat: false
                onTriggered: {
                    const live = screenScope._effectivePaintedVeilAlpha
                    screenScope._renderedVeilAlpha = live
                    screenScope._recordVeilPoint(Date.now(), live)
                }
            }

            on_EffectivePaintedVeilAlphaChanged: {
                if (!screenScope.samplingEnabled) {
                    veilSyncTimer.stop()
                    screenScope._renderedVeilAlpha = 0
                    screenScope._lastKnownVeilAlpha = 0
                    screenScope._veilHistory = []
                    screenScope._veilCommitGuardUntilMs = 0
                    return
                }
                const nowMs = Date.now()
                const nextAlpha = screenScope._effectivePaintedVeilAlpha
                const prevAlpha = screenScope._lastKnownVeilAlpha
                screenScope._lastKnownVeilAlpha = nextAlpha
                if (screenScope._veilHistory.length === 0)
                    screenScope._recordVeilPoint(nowMs - 1, prevAlpha)
                // A painted alpha change at nowMs commits on the next compositor frame (~16ms);
                // AntiFlashbangVeil.frameCommitted refines this with the exact swap time.
                screenScope._recordVeilPoint(nowMs + 16, nextAlpha)
                // Guard only steep painted veil RISES (never deferVeilPaint=true where alpha is 0).
                if (nextAlpha - prevAlpha > 0.12)
                    screenScope._veilCommitGuardUntilMs = nowMs + 26
                if (!veilSyncTimer.running)
                    veilSyncTimer.start()
            }

            Connections {
                target: Config.options?.light?.antiFlashbang ?? null
                enabled: screenScope.samplingEnabled
                function onThresholdChanged(): void {
                    if (Number.isFinite(sampler.lastLightness))
                        screenScope._applyTargetMultiplier(screenScope.targetMultiplier, true)
                }
                function onStrengthChanged(): void {
                    if (Number.isFinite(sampler.lastLightness))
                        screenScope._applyTargetMultiplier(screenScope.targetMultiplier, true)
                }
                function onMinMultiplierChanged(): void {
                    if (Number.isFinite(sampler.lastLightness))
                        screenScope._applyTargetMultiplier(screenScope.targetMultiplier, true)
                }
            }

            Component.onCompleted: {
                if (!root._antiFlashbangScopeList.includes(screenScope))
                    root._antiFlashbangScopeList.push(screenScope)
                if (screenScope.modelData?.name)
                    root._antiFlashbangScopes[screenScope.modelData.name] = screenScope
                if (root.antiFlashbangActive)
                    root._ensureLuminanceMemoryLoaded()
            }
            Component.onDestruction: {
                const idx = root._antiFlashbangScopeList.indexOf(screenScope)
                if (idx >= 0)
                    root._antiFlashbangScopeList.splice(idx, 1)
                if (screenScope.modelData?.name && root._antiFlashbangScopes[screenScope.modelData.name] === screenScope)
                    delete root._antiFlashbangScopes[screenScope.modelData.name]
            }

            onSamplingEnabledChanged: {
                releaseHoldTimer.stop()
                speculativeShieldTimer.stop()
                veilSyncTimer.stop()
                screenScope._renderedVeilAlpha = 0
                screenScope._lastKnownVeilAlpha = 0
                screenScope._veilHistory = []
                screenScope._veilCommitGuardUntilMs = 0
                screenScope._preemptiveUntilMs = 0
                screenScope._preemptiveMultiplier = 1.0
                screenScope.monitor?.resetAntiFlashbang()
                if (screenScope.samplingEnabled) {
                    const resumePreempt = root._antiFlashbangResumeFromLockOrSleep && !root._darkShellOverlayCovering
                    root._antiFlashbangResumeFromLockOrSleep = false
                    const nowMs = Date.now()
                    screenScope._lastTransitionMs = nowMs
                    screenScope._manualEnableAtMs = nowMs
                    screenScope._baselineApplied = resumePreempt
                    if (resumePreempt)
                        screenScope._preemptForCurrentContext(260)
                } else {
                    screenScope._baselineApplied = true
                }
            }

            readonly property alias sampler: sampler
            AntiFlashbangSampler {
                id: sampler
                active: screenScope.captureActive
                outputName: screenScope.modelData.name
                sampleInterval: Config.options?.light?.antiFlashbang?.sampleInterval ?? 500
                sampleScale: Config.options?.light?.antiFlashbang?.sampleScale ?? .10
                onSampled: lightness => screenScope._handleMeasuredSample(lightness)
                onConsecutiveFailuresChanged: {
                    if (screenScope.captureActive && consecutiveFailures > 2) {
                        screenScope._clearSpeculativeShield()
                        screenScope._applyTargetMultiplier(1, true)
                    }
                }
            }

            Connections {
                enabled: screenScope.captureActive && CompositorService.isHyprland
                target: CompositorService.isHyprland ? Hyprland : null
                function onRawEvent(event) {
                    if (["activewindowv2", "windowtitlev2"].includes(event.name)) {
                        screenScope._lastTransitionMs = Date.now()
                        sampler.request(0)
                    } else if (event.name === "workspacev2") {
                        screenScope._lastTransitionMs = Date.now()
                        sampler.request(0)
                    }
                }
            }
            Connections {
                enabled: screenScope.captureActive && CompositorService.isNiri
                target: CompositorService.isNiri ? NiriService : null
                function onWindowFocusImmediate(windowId, win) {
                    if (!screenScope._windowBelongsToScreen(win))
                        return
                    screenScope._baselineApplied = true
                    screenScope._lastTransitionMs = Date.now()
                    const hit = screenScope.luminanceMemory.lookupWindow(
                        windowId, win?.app_id, win?.title)
                    if (Number.isFinite(hit))
                        screenScope._preemptForLightness(hit, 280)
                    sampler.request(0)
                }
                function onWindowOpened(win) {
                    if (!screenScope._windowBelongsToScreen(win))
                        return
                    screenScope._lastTransitionMs = Date.now()
                    const hit = screenScope.luminanceMemory.lookupWindow(
                        win?.id, win?.app_id, win?.title)
                    if (Number.isFinite(hit)) {
                        screenScope._preemptForLightness(hit, 320)
                        sampler.request(0)
                    } else {
                        screenScope._armSpeculativeShield(180)
                        sampler.request(36)
                    }
                }
                function onWindowTitleChangedImmediate(win) {
                    if (!screenScope._windowBelongsToScreen(win))
                        return
                    screenScope._lastTransitionMs = Date.now()
                    // Never fall back to stale byWindowId from the previous tab/page!
                    const hit = screenScope.luminanceMemory.lookupForTitleChange(
                        win?.app_id, win?.title)
                    if (Number.isFinite(hit)) {
                        screenScope._preemptForLightness(hit, 220)
                        sampler.request(0)
                    } else if (screenScope.luminanceMemory.isAppBrightCapable(
                            win?.app_id, screenScope._policySettings().threshold)) {
                        screenScope._armSpeculativeShield(160)
                        sampler.request(36)
                    } else {
                        sampler.request(0)
                    }
                }
                function onWorkspaceActivatedImmediate(wsId, outputName) {
                    if (outputName && outputName !== screenScope.modelData.name)
                        return
                    screenScope._lastTransitionMs = Date.now()
                    const activeWin = screenScope._windowForWorkspace(wsId)
                    const hit = screenScope.luminanceMemory.lookupWorkspace(wsId, activeWin)
                    if (Number.isFinite(hit)) {
                        screenScope._preemptForLightness(hit, 320)
                        sampler.request(0)
                    } else if (activeWin) {
                        screenScope._armSpeculativeShield(180)
                        sampler.request(36)
                    } else {
                        sampler.request(0)
                    }
                }
                function onWindowClosed(win) {
                    if (win && win.id !== undefined)
                        screenScope.luminanceMemory.pruneWindow(win.id)
                }
            }
            Connections {
                enabled: screenScope.captureActive
                target: GlobalStates
                function _onDarkOverlayClosed(): void {
                    if (GlobalStates.regionSelectorPreparing || GlobalStates.regionSelectorOpen || GlobalStates.annotationEditorOpen)
                        return
                    screenScope._baselineApplied = true
                    screenScope._lastTransitionMs = Date.now()
                    screenScope._preemptForCurrentContext(260)
                }
                function onDashboardOpenChanged(): void {
                    if (!GlobalStates.dashboardOpen) _onDarkOverlayClosed()
                }
                function onOverviewOpenChanged(): void {
                    if (!GlobalStates.overviewOpen) _onDarkOverlayClosed()
                }
                function onSettingsOverlayOpenChanged(): void {
                    if (!GlobalStates.settingsOverlayOpen) _onDarkOverlayClosed()
                }
                function onSidebarLeftOpenChanged(): void {
                    if (!GlobalStates.sidebarLeftOpen) _onDarkOverlayClosed()
                }
                function onSidebarRightOpenChanged(): void {
                    if (!GlobalStates.sidebarRightOpen) _onDarkOverlayClosed()
                }
            }
            Connections {
                enabled: screenScope.captureActive
                target: AlisIntergration.nexus ?? null
                ignoreUnknownSignals: true
                function onIsOpenChanged(): void {
                    if (!AlisIntergration.nexus?.isOpen) {
                        screenScope._lastTransitionMs = Date.now()
                        screenScope._preemptForCurrentContext(260)
                    }
                }
            }
            Connections {
                enabled: screenScope.captureActive
                target: AlisIntergration.alisFiles ?? null
                ignoreUnknownSignals: true
                function onIsOpenChanged(): void {
                    if (!AlisIntergration.alisFiles?.isOpen) {
                        screenScope._lastTransitionMs = Date.now()
                        screenScope._preemptForCurrentContext(260)
                    }
                }
            }

            // Zero-latency click-through compositor optical shield (`WlrLayer.Overlay`).
            // Loaded lazily via LazyLoader only when Anti-Flashbang is active on Wayland so
            // offscreen QML sessions and disabled configs never load PanelWindow.
            readonly property var veilWindow: veilLoader.item ?? null
            LazyLoader {
                id: veilLoader
                readonly property bool shouldLoad: screenScope.samplingEnabled
                    && String(Quickshell.env("QT_QPA_PLATFORM") ?? "") !== "offscreen"
                loading: shouldLoad
                active: shouldLoad
                source: Qt.resolvedUrl("AntiFlashbangVeil.qml")
                onItemChanged: {
                    if (!item) return
                    item.targetScreen = Qt.binding(() => screenScope.modelData)
                    item.veilOpacity = Qt.binding(() => screenScope.monitor?.veilOpacity ?? 0)
                    item.paintDeferred = Qt.binding(() => screenScope.monitor?.deferVeilPaint ?? false)
                }
            }
            Connections {
                target: screenScope.veilWindow
                enabled: screenScope.samplingEnabled && screenScope.veilWindow !== null
                ignoreUnknownSignals: true
                function onFrameCommitted(committedAlpha: real): void {
                    const nowMs = Date.now()
                    screenScope._renderedVeilAlpha = committedAlpha
                    screenScope._recordVeilPoint(nowMs, committedAlpha)
                    if (Math.abs(committedAlpha - screenScope._lastKnownVeilAlpha) < 0.02)
                        screenScope._veilCommitGuardUntilMs = Math.min(screenScope._veilCommitGuardUntilMs, nowMs + 12)
                }
            }
        }
    }

    // External trigger points

    IpcHandler {
        target: "brightness"

        function increment(): void {
            root.increaseBrightness();
        }

        function decrement(): void {
            root.decreaseBrightness();
        }

        function sleepBegin(): void {
            root.sleepBegin();
        }

        function restoreAfterWake(): void {
            root.restoreAfterWake();
        }
    }

    Loader {
        active: CompositorService.isHyprland
        sourceComponent: Item {
            GlobalShortcut {
                name: "brightnessIncrease"
                description: "Increase brightness"
                onPressed: root.increaseBrightness()
            }

            GlobalShortcut {
                name: "brightnessDecrease"
                description: "Decrease brightness"
                onPressed: root.decreaseBrightness()
            }
        }
    }
}
