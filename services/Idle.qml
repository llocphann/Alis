pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions
import qs.services

Singleton {
    id: root

    signal prepareForSleep(bool goingToSleep)
    signal resumed()

    property bool inhibit: false
    property bool sleeping: false
    readonly property bool _isStandaloneWindow: Quickshell.env("ALIS_STANDALONE_WINDOW") === "1"

    function _nonNegativeInt(value, fallback: int): int {
        const parsed = Number(value)
        return Number.isFinite(parsed) && parsed >= 0
            ? Math.max(0, Math.round(parsed)) : fallback
    }

    // Battery profile: only meaningful on a laptop that is actually unplugged.
    readonly property bool batteryProfileActive: (Config.options?.idle?.onBattery?.enable ?? false)
        && Battery.onBattery

    readonly property int screenOffTimeout: batteryProfileActive
        ? root._nonNegativeInt(Config.options?.idle?.onBattery?.screenOffTimeout, 120)
        : root._nonNegativeInt(Config.options?.idle?.screenOffTimeout, 300)
    readonly property int lockTimeout: batteryProfileActive
        ? root._nonNegativeInt(Config.options?.idle?.onBattery?.lockTimeout, 300)
        : root._nonNegativeInt(Config.options?.idle?.lockTimeout, 600)
    readonly property int suspendTimeout: batteryProfileActive
        ? root._nonNegativeInt(Config.options?.idle?.onBattery?.suspendTimeout, 600)
        : root._nonNegativeInt(Config.options?.idle?.suspendTimeout, 0)
    readonly property bool lockBeforeSleep: Config.options?.idle?.lockBeforeSleep !== false
    readonly property string launcherPath: Quickshell.shellPath("scripts/alis")

    onScreenOffTimeoutChanged: _restartSwayidle()
    onLockTimeoutChanged: _restartSwayidle()
    onSuspendTimeoutChanged: _restartSwayidle()
    onLockBeforeSleepChanged: _restartSwayidle()
    onInhibitChanged: _restartSwayidle()
    // Plugging in with identical timeouts on both profiles changes no timeout
    // property, so swayidle would keep the old command line without this.
    onBatteryProfileActiveChanged: _restartSwayidle()

    function toggleInhibit(active = null): void {
        const next = active !== null ? Boolean(active) : !inhibit;
        if (inhibit !== next)
            inhibit = next;
        if (Persistent.states?.idle && Persistent.states.idle.inhibit !== next)
            Persistent.states.idle.inhibit = next;
    }

    function _syncInhibitFromPersistent(): void {
        if (!Persistent.ready)
            return
        const persisted = Boolean(Persistent.states?.idle?.inhibit)
        if (root.inhibit !== persisted)
            root.inhibit = persisted
    }

    function notifyResumed(): void {
        root.resumed()
    }

    function _restartSwayidle() {
        _stopSwayidle()
        if (!root._isStandaloneWindow && !inhibit) _startSwayidleDelayed.start()
    }

    function _stopSwayidle() {
        _startSwayidleDelayed.stop()
        swayidleRestartTimer.stop()
        swayidleProcess.stopRequested = true
        swayidleProcess.running = false
    }

    function _startSwayidle() {
        if (root._isStandaloneWindow || inhibit) return

        const cmd = [Quickshell.shellPath("scripts/native-dispatch"), "idle", "-w"]

        if (screenOffTimeout > 0 && CompositorService.isNiri) {
            const alis = StringUtils.shellSingleQuoteEscape(root.launcherPath);
            const offCmd = `'${alis}' brightness sleepBegin; /usr/bin/niri msg action power-off-monitors`;
            const resumeCmd = `/usr/bin/niri msg action power-on-monitors && /usr/bin/sleep 0.5 && '${alis}' brightness restoreAfterWake`;
            cmd.push("timeout", screenOffTimeout.toString(), offCmd, "resume", resumeCmd)
        }

        // Determine effective lock timeout
        // If suspend is configured and lockBeforeSleep is enabled, ensure lock happens before suspend
        let effectiveLockTimeout = lockTimeout
        if (suspendTimeout > 0 && root.lockBeforeSleep) {
            // Lock should happen before suspend - use 5 seconds before suspend if lockTimeout is 0 or > suspendTimeout
            const lockBeforeSuspendTime = Math.max(1, suspendTimeout - 5)
            if (lockTimeout <= 0 || lockTimeout > lockBeforeSuspendTime) {
                effectiveLockTimeout = lockBeforeSuspendTime
            }
        }

        if (effectiveLockTimeout > 0) {
            cmd.push("timeout", effectiveLockTimeout.toString(), `'${StringUtils.shellSingleQuoteEscape(root.launcherPath)}' lock activate`)
        }

        if (suspendTimeout > 0) {
            cmd.push("timeout", suspendTimeout.toString(), "/usr/bin/systemctl suspend -i")
        }

        if (root.lockBeforeSleep) {
            cmd.push("before-sleep", `'${StringUtils.shellSingleQuoteEscape(root.launcherPath)}' lock activate`)
        }

        // Re-focus the lock surface and broadcast a shell-wide resume event.
        // The latter lets persistent layer-shell hosts renegotiate native state
        // after logind resumes without restarting the whole shell.
        cmd.push("after-resume", `'${StringUtils.shellSingleQuoteEscape(root.launcherPath)}' lock focus`)

        if (Quickshell.env("QS_DEBUG") === "1") console.log("[Idle] Starting swayidle")
        swayidleProcess.command = cmd
        swayidleProcess.stopRequested = false
        swayidleProcess.running = true
    }

    Process {
        id: swayidleProcess
        property bool startObserved: false
        property bool stopRequested: false

        onRunningChanged: {
            if (swayidleProcess.running) {
                swayidleProcess.startObserved = false
                return
            }
            if (swayidleProcess.stopRequested || root.inhibit)
                return

            console.warn(swayidleProcess.startObserved
                ? "[Idle] swayidle exited unexpectedly; retrying in 30s"
                : "[Idle] Failed to start swayidle; retrying in 30s")
            swayidleRestartTimer.restart()
        }

        onStarted: swayidleProcess.startObserved = true
    }

    Timer {
        id: _startSwayidleDelayed
        interval: 200
        onTriggered: root._startSwayidle()
    }

    Timer {
        id: swayidleRestartTimer
        interval: 30000
        repeat: false
        onTriggered: {
            if (!root.inhibit)
                root._startSwayidle()
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) root._restartSwayidle()
        }
    }

    Connections {
        target: Persistent
        function onReadyChanged() {
            root._syncInhibitFromPersistent()
        }
    }

    Connections {
        target: Persistent.states?.idle ?? null
        function onInhibitChanged() {
            root._syncInhibitFromPersistent()
        }
    }

    Component.onCompleted: {
        root._syncInhibitFromPersistent()
        if (Config.ready && !root.inhibit)
            root._restartSwayidle()
    }

    readonly property bool _sleepMonitorEnabled: !root._isStandaloneWindow
        && Quickshell.env("QT_QPA_PLATFORM") !== "offscreen"
        && Quickshell.env("ALIS_TEST_SILENT") !== "1"

    Process {
        id: logindSleepMonitor
        property bool awaitingSleepArg: false
        property bool binaryMissing: false
        running: root._sleepMonitorEnabled && !logindSleepMonitor.binaryMissing
        command: [
            "/bin/sh", "-c",
            "command -v dbus-monitor >/dev/null 2>&1 || exit 127; exec dbus-monitor --system \"type='signal',interface='org.freedesktop.login1.Manager',member='PrepareForSleep'\""
        ]
        stdout: SplitParser {
            onRead: data => {
                const line = String(data ?? "").trim()
                if (line.includes("member=PrepareForSleep")) {
                    logindSleepMonitor.awaitingSleepArg = true
                    return
                }
                if (!logindSleepMonitor.awaitingSleepArg)
                    return
                if (line === "boolean true") {
                    logindSleepMonitor.awaitingSleepArg = false
                    root.sleeping = true
                    root.prepareForSleep(true)
                } else if (line === "boolean false") {
                    logindSleepMonitor.awaitingSleepArg = false
                    root.sleeping = false
                    root.prepareForSleep(false)
                    root.notifyResumed()
                }
            }
        }
        onExited: (exitCode, _exitStatus) => {
            logindSleepMonitor.awaitingSleepArg = false
            if (exitCode === 127) {
                logindSleepMonitor.binaryMissing = true
                return
            }
            if (root._sleepMonitorEnabled)
                logindSleepRestartTimer.restart()
        }
    }

    Timer {
        id: logindSleepRestartTimer
        interval: 10000
        repeat: false
        onTriggered: {
            if (root._sleepMonitorEnabled && !logindSleepMonitor.running && !logindSleepMonitor.binaryMissing)
                logindSleepMonitor.running = true
        }
    }

    Component.onDestruction: {
        _stopSwayidle()
        logindSleepRestartTimer.stop()
        logindSleepMonitor.running = false
    }
}
