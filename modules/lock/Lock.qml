pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.functions
import qs.modules.lock
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

Scope {
    id: root

    readonly property bool _lockActivating: lockActivateDelay.running
    property bool _immediateActivation: false
    property bool _lockSurfaceReady: false

    Timer {
        id: lockActivateDelay
        interval: 150
        repeat: false
        onTriggered: {
            GlobalStates.screenLocked = true;
        }
    }

    function _syncSleepLockReady(): void {
        if (!GlobalStates.screenLocked)
            return;
        if (Config.options?.lock?.useHyprlock ?? false) {
            Idle.notifyLockReady();
            return;
        }
        if (root._lockSurfaceReady) {
            Idle.notifyLockReady();
        }
    }

    function activateImmediate(): void {
        if (Config.options?.lock?.useHyprlock ?? false) {
            Quickshell.execDetached(["/usr/bin/bash", "-lc", "/usr/bin/pidof hyprlock || /usr/bin/hyprlock"]);
            Idle.notifyLockReady();
            return;
        }
        lockActivateDelay.stop();
        root._immediateActivation = true;
        if (!GlobalStates.screenLocked)
            GlobalStates.screenLocked = true;
        root._syncSleepLockReady();
    }

    Connections {
        target: Idle
        function onPrepareForSleep(goingToSleep) {
            if (goingToSleep && Idle.lockBeforeSleep)
                root.activateImmediate();
        }
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            if (!GlobalStates.screenLocked) {
                root._immediateActivation = false;
                root._lockSurfaceReady = false;
            } else {
                root._syncSleepLockReady();
            }
        }
    }

    Process {
        id: unlockKeyringProc
        stdinEnabled: true
        property string _pendingPassword: ""
        onStarted: {
            const secret = _pendingPassword;
            _pendingPassword = "";
            unlockKeyringProc.write(secret);
            unlockKeyringProc.stdinEnabled = false;
        }
        onExited: (exitCode, exitStatus) => {
            _pendingPassword = "";
            unlockKeyringProc.stdinEnabled = true;
            KeyringStorage.fetchKeyringData();
        }
    }
    function unlockKeyring() {
        if (unlockKeyringProc.running)
            return;
        const secret = String(lockContext.currentText ?? "");
        if (secret.length === 0)
            return;
        // Note: unlock.sh is a bash script, so we run it directly via stdin (never process env).
        unlockKeyringProc._pendingPassword = secret;
        unlockKeyringProc.stdinEnabled = true;
        unlockKeyringProc.command = ["/usr/bin/bash", Quickshell.shellPath("scripts/keyring/unlock.sh")];
        unlockKeyringProc.running = true;
    }

    property var windowData: []
    
    // Fallback lock screen when QS lock fails
    function useFallbackLock(): void {
        console.warn("[Lock] Activating fallback lock screen")
        // Release QS lock first
        GlobalStates.screenLocked = false
        // Try swaylock first (works on both Niri and Hyprland), then hyprlock
        // Using shell to check existence and run
        Quickshell.execDetached(["/usr/bin/bash", "-c", 
            "command -v swaylock && exec swaylock -f -c 1a1a2e || " +
            "command -v hyprlock && exec hyprlock || " +
            "notify-send -u critical 'Lock Failed' 'Install swaylock or hyprlock as fallback'"
        ])
    }
    
    function saveWindowPositionAndTile() {
        if (!CompositorService.isHyprland) return;
        Quickshell.execDetached(["/usr/bin/hyprctl", "keyword", "dwindle:pseudotile", "true"])
        root.windowData = HyprlandData.windowList.filter(w => (w.floating && w.workspace.id === HyprlandData.activeWorkspace.id))
        root.windowData.forEach(w => {
			Hyprland.dispatch(`pseudo address:${w.address}`)
            Hyprland.dispatch(`settiled address:${w.address}`)
			Hyprland.dispatch(`movetoworkspacesilent ${w.workspace.id},address:${w.address}`)
        })
    }
    function restoreWindowPositionAndTile() {
        if (!CompositorService.isHyprland) return;
        root.windowData.forEach(w => {
            Hyprland.dispatch(`setfloating address:${w.address}`)
            Hyprland.dispatch(`movewindowpixel exact ${w.at[0]} ${w.at[1]}, address:${w.address}`)
			Hyprland.dispatch(`pseudo address:${w.address}`)
        })
		Quickshell.execDetached(["/usr/bin/hyprctl", "keyword", "dwindle:pseudotile", "false"])
    }

    // This stores all the information shared between the lock surfaces on each screen.
    // https://github.com/quickshell-mirror/quickshell-examples/tree/master/lockscreen
    LockContext {
        id: lockContext

        Connections {
            target: GlobalStates
            function onScreenLockedChanged() {
                if (GlobalStates.screenLocked) {
                    SystemInfo.refreshIdentity();
                    lockContext.reset();
                    lockContext.tryFingerUnlock();
                }
            }
        }

        onUnlocked: (targetAction) => {
            // Perform the target action if it's not just unlocking
            if (targetAction == LockContext.ActionEnum.Poweroff) {
                Session.poweroff();
                return;
            } else if (targetAction == LockContext.ActionEnum.Reboot) {
                Session.reboot();
                return;
            }

            // Unlock the keyring if configured to do so
            if (Config.options?.lock?.security?.unlockKeyring ?? true) root.unlockKeyring(); // Async

            // Unlock the screen before exiting, or the compositor will display a
            // fallback lock you can't interact with.
            if (Persistent.ready && Persistent.currentSessionSignature.length > 0) {
                Persistent.states.unlockedSessionSignature = Persistent.currentSessionSignature;
            }
            GlobalStates.screenLocked = false;
            
            // Refocus last focused window on unlock (hack)
            if (CompositorService.isHyprland) {
                Quickshell.execDetached(["/usr/bin/bash", "-lc", "/usr/bin/sleep 0.2; /usr/bin/hyprctl --batch 'dispatch togglespecialworkspace; dispatch togglespecialworkspace'"])
            }

            // Reset
            lockContext.reset();

            // Post-unlock actions: activate idle inhibitor if requested
            if (lockContext.alsoInhibitIdle) {
                lockContext.alsoInhibitIdle = false;
                Idle.toggleInhibit(true);
            }
        }
    }

    Component.onCompleted: {
        root.initIfReady()
    }

    readonly property string _lockSurfaceSource: Qt.resolvedUrl("LockSurface.qml")
    
    WlSessionLock {
        id: lock
        locked: GlobalStates.screenLocked

        WlSessionLockSurface {
            id: lockSurface
            // Use colLayer0 as transitional background - actual lock surface has its own bg
            color: Appearance.colors.colLayer0
            
            // Fallback timer - if lock surface doesn't load properly, use swaylock
            Timer {
                id: fallbackTimer
                interval: 6000
                running: GlobalStates.screenLocked && !lockSurfaceLoader.item
                onTriggered: {
                    console.warn("[Lock] Lock surface failed to load after 6s — status:",
                                 lockSurfaceLoader.status, "active:", lockSurfaceLoader.active,
                                 "Config.ready:", Config.ready,
                                 "isNiri:", CompositorService.isNiri)
                    root.useFallbackLock()
                }
            }
            
            Loader {
                id: lockSurfaceLoader
                active: GlobalStates.screenLocked && Config.ready
                asynchronous: !root._immediateActivation && !["offscreen", "minimal"].includes((Quickshell.env("QT_QPA_PLATFORM") ?? "").split(":")[0])
                anchors.fill: parent
                // Don't animate opacity - causes issues during hot-reload
                opacity: active ? 1 : 0

                function _syncSource(): void {
                    if (active) {
                        setSource(root._lockSurfaceSource, { context: lockContext })
                    } else if (source.toString().length > 0) {
                        source = ""
                    }
                }

                Component.onCompleted: _syncSource()
                
                // Detect load errors
                onStatusChanged: {
                    if (status === Loader.Error) {
                        console.error("[Lock] Lock surface failed to load:", sourceComponent ? sourceComponent.errorString() : source)
                        root.useFallbackLock()
                    } else if (status === Loader.Loading) {
                        console.info("[Lock] Lock surface loading...")
                    } else if (status === Loader.Ready) {
                        console.info("[Lock] Lock surface loaded successfully")
                        root._lockSurfaceReady = true
                        root._syncSleepLockReady()
                    }
                }
                
                // Force focus to loaded item
                onLoaded: {
                    if (item) {
                        item.forceActiveFocus()
                        fallbackTimer.stop()
                    }
                }
                
                // Re-focus when becoming active
                onActiveChanged: {
                    _syncSource()
                    if (active && item) {
                        Qt.callLater(() => {
                            if (item) item.forceActiveFocus()
                        })
                    }
                }
            }
            
            // Ensure focus is given to lock surface when screen locks
            Connections {
                target: GlobalStates
                function onScreenLockedChanged() {
                    if (GlobalStates.screenLocked && lockSurfaceLoader.item) {
                        Qt.callLater(() => {
                            if (lockSurfaceLoader.item) {
                                lockSurfaceLoader.item.forceActiveFocus()
                            }
                        })
                    }
                }
            }
        }
    }

    // Blur layer hack (Hyprland only)
    // This pushes windows off-screen to create a blur effect behind the lock screen.
    // On Niri, use layer-rule { blur; } in config.kdl for the "quickshell:lock" namespace instead.
    Variants {
        model: Quickshell.screens
        delegate: Scope {
            required property ShellScreen modelData
            property bool shouldPush: GlobalStates.screenLocked && CompositorService.isHyprland
            property string targetMonitorName: modelData ? modelData.name : ""
            property int verticalMovementDistance: modelData ? modelData.height : 0
            property int horizontalSqueeze: modelData ? modelData.width * 0.2 : 0
            onShouldPushChanged: {
                if (!modelData) return;
                if (shouldPush) {
                    root.saveWindowPositionAndTile();
                    Quickshell.execDetached(["hyprctl", "keyword", "monitor", `${targetMonitorName}, addreserved, ${verticalMovementDistance}, ${-verticalMovementDistance}, ${horizontalSqueeze}, ${horizontalSqueeze}`])
                } else {
                    Quickshell.execDetached(["hyprctl", "keyword", "monitor", `${targetMonitorName}, addreserved, 0, 0, 0, 0`])
                    root.restoreWindowPositionAndTile();
                }
            }
        }
    }

    // Heartbeat re-focus while locked. Niri sometimes drops keyboard focus on the
    // ext-session-lock surface after suspend/resume — the surface stays visible but
    // input goes nowhere until something forces a re-grab. We just nudge it back.
    // 2s cadence is cheap and only runs while locked.
    Timer {
        id: lockFocusHeartbeat
        interval: 2000
        repeat: true
        running: GlobalStates.screenLocked
        onTriggered: lockContext.shouldReFocus()
    }

    // Re-focus immediately when monitor topology changes (a common signal of wake-up).
    Connections {
        target: Quickshell
        function onScreensChanged() {
            if (GlobalStates.screenLocked) {
                Qt.callLater(() => lockContext.shouldReFocus())
            }
        }
    }

    IpcHandler {
        target: "lock"

        function activate(): void {
            if (Config.options?.lock?.useHyprlock ?? false) {
                Quickshell.execDetached(["/usr/bin/bash", "-lc", "/usr/bin/pidof hyprlock || /usr/bin/hyprlock"]);
                return;
            }
            if (GlobalStates.screenLocked || root._lockActivating)
                return;
            lockActivateDelay.restart();
        }

        function activateNow(): void {
            root.activateImmediate();
        }

        function deactivate(): void {
            lockActivateDelay.stop();
            GlobalStates.screenLocked = false;
        }

        function status(): string {
            if (GlobalStates.screenLocked)
                return "locked";
            if (root._lockActivating)
                return "activating";
            return "unlocked";
        }

        function focus(): void {
            // swayidle calls this after logind resumes. Besides restoring lock
            // focus, broadcast the lifecycle event so persistent layer-shell
            // hosts can renegotiate native focus/input state.
            Idle.notifyResumed();
            lockContext.shouldReFocus();
        }
    }

    Loader {
        active: CompositorService.isHyprland
        sourceComponent: Item {
            GlobalShortcut {
                name: "lock"
                description: "Locks the screen"

                onPressed: {
                    if (Config.options?.lock?.useHyprlock ?? false) {
                        Quickshell.execDetached(["/usr/bin/bash", "-lc", "/usr/bin/pidof hyprlock || /usr/bin/hyprlock"]);
                        return;
                    }
                    if (!GlobalStates.screenLocked && !root._lockActivating)
                        lockActivateDelay.restart();
                }
            }

            GlobalShortcut {
                name: "lockFocus"
                description: "Re-focuses the lock screen."

                onPressed: {
                    lockContext.shouldReFocus();
                }
            }
        }
    }

    function initIfReady() {
        if (!Config.ready || !Persistent.ready || GlobalStates.startupLockDone)
            return;

        const currentSig = Persistent.currentSessionSignature;
        const alreadyUnlockedThisSession = currentSig.length > 0
            && Persistent.states.unlockedSessionSignature === currentSig;

        if ((Config.options?.lock?.launchOnStartup ?? false) && !alreadyUnlockedThisSession) {
            GlobalStates.startupLockDone = true;
            if (Config.options?.lock?.useHyprlock ?? false) {
                if (currentSig.length > 0)
                    Persistent.states.unlockedSessionSignature = currentSig;
                Quickshell.execDetached(["/usr/bin/bash", "-lc", "/usr/bin/pidof hyprlock || /usr/bin/hyprlock"]);
            } else {
                GlobalStates.screenLocked = true;
            }
            return;
        }

        GlobalStates.startupLockDone = true;
        if (currentSig.length > 0 && Persistent.states.unlockedSessionSignature !== currentSig) {
            Persistent.states.unlockedSessionSignature = currentSig;
        }
        KeyringStorage.fetchKeyringData();
    }

    Connections {
        target: Config
        function onReadyChanged() {
            root.initIfReady();
        }
    }
    Connections {
        target: Persistent
        function onReadyChanged() {
            root.initIfReady();
        }
    }
}
