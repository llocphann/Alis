//@ pragma UseQApplication
//@ pragma ShellId alis
// DISABLED: webapps — requires quickshell-webengine rebuild, re-enable when ready
//-@ pragma EnableQtWebEngineQuick
//@ pragma Env QS_NO_RELOAD_POPUP=1
//@ pragma DefaultEnv QT_LOGGING_RULES=quickshell.dbus.properties=false;qt.qpa.wayland.textinput=false;qt.accessibility.atspi.warning=false;qt.qpa.services.warning=false
//@ pragma Env QT_QUICK_CONTROLS_STYLE=Basic
//@ pragma Env QT_QUICK_FLICKABLE_WHEEL_DECELERATION=10000
//@ pragma Env QSG_RENDER_LOOP=threaded
//@ pragma DefaultEnv QS_DROP_EXPENSIVE_FONTS=1
// Launcher keeps QT_SCALE_FACTOR=1; shell scaling lives in appearance.typography.sizeScale
// DISABLED: webapps — requires quickshell-webengine rebuild
//-@ pragma Env QTWEBENGINE_CHROMIUM_FLAGS=--disable-features=ThirdPartyCookieBlocking,StorageAccessAPI

import qs.modules.common
import "modules/common/PanelFamilyPolicy.js" as FamilyPolicy

import QtQuick
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.settings

ShellRoot {
    id: root


    readonly property bool disableHotReload: Quickshell.env("ALIS_DISABLE_HOT_RELOAD") === "1"
        || Quickshell.env("ALIS_DISABLE_HOT_RELOAD") === "true"

    function _log(msg: string): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(msg);
    }

    // Force singleton instantiation — startup-critical only
    property var _idleService: Idle
    property var _powerProfilePersistence: PowerProfilePersistence
    property var _deviceStatePersistence: DeviceStatePersistence
    property var _devNavigationService: DevNavigation
    property var _colorPickerService: ColorPickerService
    property var _shellEditSessionService: ShellEditSession
    // Acquire org.kde.StatusNotifierWatcher before graphical-session.target
    // releases XDG autostart applications. The systemd unit uses Type=dbus.
    property var _trayService: TrayService
    property var _globalActionsService

    // Deferred singletons — initialized after first frame to reduce boot contention
    // Tier 3: T+500ms (display/interaction services)
    property var _gameModeService
    property var _windowPreviewService
    property var _weatherService
    property var _voiceSearchService
    property var _nexusThemeService
    property var _cavaThemeService
    // Keep fan-profile following alive only when ThinkFan integration is enabled.
    property var _thinkFanService
    // Screen Time must exist for the whole enabled session so the Material
    // notification-center Activity tab has history before it is first opened.
    // Waffle keeps the existing explicit Screen Time opt-in.
    property var _screenTimeService
    function _ensureScreenTimeService(): void {
        if (GlobalStates.deferredPanelsReady
                && ((Config.options?.sidebar?.screenTime?.enable ?? false)
                    || (Config.options?.panelFamily === "abyss"
                        && (Config.options?.enabledPanels ?? []).includes("abyssNotificationCenter"))
                    || (Config.options?.panelFamily === "ii"
                        && (Config.options?.enabledPanels ?? []).includes("iiScreenCorners"))))
            root._screenTimeService = ScreenTime
    }
    // Tier 4: T+1500ms (background features - updates, sync, IPC services)
    property var _shellUpdatesService
    property var _alisCompanionHostService
    property var _autostartService
    property var _calendarSyncService
    property var _fontSyncService
    property bool _lateFeaturesReady: false

    // Feature-gated deferred services keep their original startup semantics when
    // enabled, but no longer materialize an otherwise-idle singleton just because
    // the shell reached a timer milestone.
    function _ensureDeferredFeatureServices(): void {
        if (!GlobalStates.deferredPanelsReady)
            return
        if (Config.options?.bar?.weather?.enable ?? false)
            root._weatherService = Weather
        if (Config.options?.integrations?.nexus?.autoTheme ?? false)
            root._nexusThemeService = NexusTheme
        // CavaTheme also owns the optional cover-art -> external CAVA config
        // side effect, so keep it resident when that feature is explicitly enabled.
        if (Config.options?.appearance?.wallpaperTheming?.enableCava ?? false)
            root._cavaThemeService = CavaTheme
        if (AlisIntergration.thinkfanEnabled)
            root._thinkFanService = ThinkFanService
    }

    function _ensureLateFeatureServices(): void {
        if (!root._lateFeaturesReady)
            return
        if (Config.options?.calendar?.externalSync?.enable ?? false)
            root._calendarSyncService = CalendarSync
        if (Config.options?.appearance?.typography?.syncWithSystem ?? true)
            root._fontSyncService = FontSyncService
    }

    Connections {
        target:Config.options?.integrations?.nexus ?? null
        function onAutoThemeChanged():void {root._ensureDeferredFeatureServices()}
    }

    Connections {
        target: AlisIntergration
        function onThinkfanEnabledChanged(): void { root._ensureDeferredFeatureServices() }
    }

    // Boot phase timing (ms since epoch). Written to ~/.cache/alis/last-boot.json
    // when the deferred phase finishes. `alis status` reads this back to show users
    // exactly where their startup time goes — systemd → qs launch → QML completed →
    // Config ready → shell entry → deferred services. Useful for triaging "15-20s startup"
    // reports without asking the user to run journalctl.
    property real _bootCompletedAt: 0
    property real _bootConfigReadyAt: 0
    property real _bootShellEntryAt: 0
    property real _bootDeferredAt: 0
    readonly property string _bootCachePath: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/alis/last-boot.json"

    Component.onCompleted: {
        root._bootCompletedAt = Date.now();
        console.info("[Boot] T+0ms: Component.onCompleted (shell.qml ready)");
        Quickshell.watchFiles = !disableHotReload;

        // Tier 0: startup-critical singletons (no delay)
        root._log("[Boot] Tier 0: startup-critical singletons");
        FirstRunExperience.load();
        ConflictKiller.load();
        // Force MemoryPressureService instantiation for IPC (#164)
        void MemoryPressureService.enabled;
        PerfProbeService.registerShellRoot(root);
        // Same reason: GlobalActions owns the `globalActions` IPC target and is
        // otherwise only constructed when the command palette first opens, so
        // scripts and keybinds got "Target not found" until then. Tier 0 also
        // keeps the gap after a config reload as short as every other handler's.
        root._globalActionsService = GlobalActions;
        DevNavigation.registerSettingsPages(SettingsPageRegistry.pages);

        // Reset shell entry state (hot-reload may preserve singletons)
        GlobalStates.shellEntryReady = false;
        GlobalStates.deferredPanelsReady = false;
        GlobalStates.abyssColdPerimeterRecreatePending = false;

        if (Config.ready) {
            GlobalStates.abyssColdPerimeterRecreatePending =
                root.activePanelFamily === "abyss" && !!Quickshell.env("NIRI_SOCKET");
            root._bootConfigReadyAt = Date.now();
            console.info("[Boot] T+" + (root._bootConfigReadyAt - root._bootCompletedAt) + "ms: Config.ready (immediate)");
            // Config was already ready before this root was (re)built (hot-reload / preserved
            // singletons). onReadyChanged won't fire, so apply theme + icons here too,
            // otherwise the shell comes up with stale/unthemed colors and icons.
            Qt.callLater(() => ThemeService.applyCurrentTheme());
            Qt.callLater(() => IconThemeService.ensureInitialized());
            shellEntryTimer.start();
            Qt.callLater(root.migrateEnabledPanels);
        }
    }

    // Shell entry animation: panels start hidden, slide in after a brief delay
    // 200ms is enough for LazyLoader panels to be created on warm cache;
    // on cold boot the progressive slide-in is better UX than extra blank time
    // Tier 1-2: Implicit — UI-critical services load with panels (Audio, Battery, etc.)
    Timer {
        id: shellEntryTimer
        interval: Appearance.animationsEnabled ? 200 : 0
        repeat: false
        onTriggered: {
            if (!root._bootShellEntryAt) root._bootShellEntryAt = Date.now();
            console.info("[Boot] T+" + (root._bootShellEntryAt - root._bootCompletedAt) + "ms: shellEntryReady (first frame)");
            GlobalStates.shellEntryReady = true;
            deferredInitTimer.start();
        }
    }

    // Deferred initialization: load non-critical services and panels after the first frame
    // is rendered, spreading startup work over time to reduce the boot contention burst
    // Tier 3: T+500ms — display/interaction services needed soon after first frame
    Timer {
        id: deferredInitTimer
        interval: 500
        repeat: false
        onTriggered: {
            root._log("[Boot] T+" + (Date.now() - root._bootCompletedAt) + "ms: Tier 3 (display/interaction)");
            root._gameModeService = GameMode;
            root._windowPreviewService = WindowPreviewService;
            root._voiceSearchService = VoiceSearch;
            root._globalActionsService.refreshSetupActions();
            Hyprsunset.load();
            GlobalStates.deferredPanelsReady = true;
            root._ensureDeferredFeatureServices();
            root._ensureScreenTimeService();
            // Boot greeting: show once per session (singleton preserves bootGreetingDone across hot-reload)
            if (!GlobalStates.bootGreetingDone && (Config.options?.bootGreeting?.enable ?? true)) {
                GlobalStates.bootGreetingOpen = true;
            }
            if (!root._bootDeferredAt) {
                root._bootDeferredAt = Date.now();
            }
            // Kick off Tier 4 loading
            lateFeaturesTimer.start();
        }
    }

    Connections {
        target: Config
        function onConfigChanged(): void {
            root._ensureScreenTimeService()
            root._ensureDeferredFeatureServices()
            root._ensureLateFeatureServices()
        }
    }

    // Tier 4: T+1500ms — background features that can wait (updates, sync, content)
    // These services do background work (network requests, file I/O) that doesn't affect UX
    property real _bootLateFeaturesAt: 0
    Timer {
        id: lateFeaturesTimer
        interval: 1000  // +1000ms after Tier 3 = T+1500ms total
        repeat: false
        onTriggered: {
            root._log("[Boot] T+" + (Date.now() - root._bootCompletedAt) + "ms: Tier 4 (background features)");
            root._alisCompanionHostService = AlisCompanion;
            root._shellUpdatesService = ShellUpdates;
            root._autostartService = Autostart;
            root._lateFeaturesReady = true;
            root._ensureLateFeatureServices();
            // Todo/Notepad are pure content storage. Their real UI consumers
            // instantiate the singletons on first use, so do not force file
            // reads/watchers into every shell startup.
            root._bootLateFeaturesAt = Date.now();
            root._writeBootPhase();
        }
    }

    // Persist boot phase timestamps so `alis status` can report startup breakdown
    // without asking the user to run journalctl. Only written once per boot — hot-reloads
    // overwrite (which is intentional, latest run is what matters for diagnostics).
    function _writeBootPhase(): void {
        if (!root._bootCompletedAt) return;
        const data = {
            componentCompletedAt: Math.floor(root._bootCompletedAt),
            configReadyAt: Math.floor(root._bootConfigReadyAt),
            shellEntryAt: Math.floor(root._bootShellEntryAt),
            deferredReadyAt: Math.floor(root._bootDeferredAt),
            lateFeaturesAt: Math.floor(root._bootLateFeaturesAt),
            // Deltas for easier analysis
            deltas: {
                configReady: Math.floor(root._bootConfigReadyAt - root._bootCompletedAt),
                shellEntry: Math.floor(root._bootShellEntryAt - root._bootConfigReadyAt),
                deferred: Math.floor(root._bootDeferredAt - root._bootShellEntryAt),
                lateFeatures: Math.floor(root._bootLateFeaturesAt - root._bootDeferredAt)
            },
            shellPid: Quickshell.processId,
            writtenAt: Math.floor(Date.now())
        };
        bootPhaseWriter.setText(JSON.stringify(data, null, 2));
    }

    FileView {
        id: bootPhaseWriter
        path: root._bootCachePath
        printErrors: false
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) {
                GlobalStates.abyssColdPerimeterRecreatePending =
                    root.activePanelFamily === "abyss" && !!Quickshell.env("NIRI_SOCKET");
                if (!root._bootConfigReadyAt) {
                    root._bootConfigReadyAt = Date.now();
                    console.info("[Boot] T+" + (root._bootConfigReadyAt - root._bootCompletedAt) + "ms: Config.ready (async)");
                }
                root._log("[Boot] Applying theme and icon theme");
                Qt.callLater(() => ThemeService.applyCurrentTheme());
                Qt.callLater(() => IconThemeService.ensureInitialized());
                // Kick off shell entry animation after panels have been created.
                // Tier 3 is scheduled by shellEntryTimer so its 500 ms delay is
                // measured from the first frame, not concurrently with it.
                shellEntryTimer.start();
                // Only reset enabledPanels if it's empty or undefined (first run / corrupted config)
                if (!Config.options?.enabledPanels || Config.options.enabledPanels.length === 0) {
                    const family = Config.options?.panelFamily ?? "ii"
                    if (root.families.includes(family)) {
                        Config.setNestedValue("enabledPanels", root.panelFamilies[family])
                    }
                }
                // Migration: Ensure waffle family has wBackdrop instead of iiBackdrop
                root.migrateEnabledPanels();
            }
        }
    }

    // Migrate enabledPanels for users upgrading from older versions
    property bool _migrationDone: false
    function migrateEnabledPanels() {
        if (_migrationDone) return;
        _migrationDone = true;

        const configuredFamily = Config.options?.panelFamily ?? "ii";
        const family = FamilyPolicy.normalize(configuredFamily);
        if (configuredFamily !== family) Config.setNestedValue("panelFamily", family);
        let panels = [...(Config.options?.enabledPanels ?? [])];
        let changed = false;
        const hasAnyWafflePanel = panels.some(p => typeof p === "string" && p.indexOf("w") === 0);
        if ((Config.options?.visitedPanelFamilies ?? []).length === 0
                && !(family === "waffle" && !hasAnyWafflePanel))
            Config.setNestedValue("visitedPanelFamilies", [family]);

        // Only add genuinely NEW panels (from updates), not panels the user deliberately disabled.
        // knownPanels tracks what the user has seen. If a panel is in knownPanels but not in
        // enabledPanels, the user removed it — don't re-add.
        const basePanels = root.panelFamilies[family] ?? [];
        let known = [...(Config.options?.knownPanels ?? [])];
        const isFirstRun = known.length === 0;

        if (isFirstRun) {
            // Seed existing families; Abyss is initialized only on its first visit.
            // This prevents re-adding panels that existing users already disabled,
            // including across family switches.
            const allPanels = [];
            for (const fam of ["ii", "waffle"]) {
                for (const p of (root.panelFamilies[fam] ?? [])) {
                    if (!allPanels.includes(p)) allPanels.push(p);
                }
            }
            Config.setNestedValue("knownPanels", allPanels);
        } else {
            // Subsequent boots: only add panels that are new (not in knownPanels)
            let knownChanged = false;
            for (const panel of basePanels) {
                if (!known.includes(panel)) {
                    // Genuinely new panel from an update
                    if (!panels.includes(panel)) {
                        root._log("[Shell] Adding new panel to enabledPanels: " + panel);
                        panels.push(panel);
                        changed = true;
                    }
                    known.push(panel);
                    knownChanged = true;
                }
            }
            if (knownChanged) {
                Config.setNestedValue("knownPanels", known);
            }
        }

        if (family === "waffle") {
            // If waffle family has iiBackdrop but not wBackdrop, migrate
            const hasIiBackdrop = panels.includes("iiBackdrop");
            const hasWBackdrop = panels.includes("wBackdrop");

            if (hasIiBackdrop && !hasWBackdrop) {
                root._log("[Shell] Migrating enabledPanels: replacing iiBackdrop with wBackdrop for waffle family");
                panels = panels.filter(p => p !== "iiBackdrop");
                panels.push("wBackdrop");
                changed = true;
            }
        }

        const legacyPinnedApps = ["org.gnome.Nautilus", "firefox", "foot"];
        const currentPinnedApps = Config.options?.dock?.pinnedApps ?? [];
        if (currentPinnedApps.length === legacyPinnedApps.length
                && currentPinnedApps.every((panel, idx) => panel === legacyPinnedApps[idx])) {
            root._log("[Shell] Migrating dock.pinnedApps default terminal from foot to kitty");
            Config.setNestedValue("dock.pinnedApps", ["org.alis.Files", "firefox", "kitty"])
        }

        if (changed)
            Config.setNestedValue("enabledPanels", panels)
        const waffleCriticalPanels = ["wBar", "wBackground", "wBackdrop"]
        if (family === "waffle" && (!hasAnyWafflePanel || !waffleCriticalPanels.some(id => panels.includes(id)))) {
            // Self-heal Waffle cold-boot or previously stranded configs that have no critical Waffle surfaces enabled.
            const visitedWithoutWaffle = (Config.options?.visitedPanelFamilies ?? []).filter(v => v !== "waffle")
            if (visitedWithoutWaffle.length !== (Config.options?.visitedPanelFamilies ?? []).length)
                Config.setNestedValue("visitedPanelFamilies", visitedWithoutWaffle)
        }
        if (family === "abyss" || family === "waffle") root._ensureFamilyPanels(family)
    }

    // Presentation-independent OSD routes survive family teardown.
    IpcHandler {
        target: "osdVolume"
        function trigger(): void { GlobalStates.osdRequested("current") }
        function hide(): void { GlobalStates.osdDismissed() }
        function toggle(): void { GlobalStates.osdVolumeOpen = !GlobalStates.osdVolumeOpen }
    }
    IpcHandler {
        target: "osdInput"
        function touchpad(state: string): void {
            const normalized = state.trim().toLowerCase()
            if (normalized === "on" || normalized === "off")
                KeyboardIndicators.syncTouchpadFromIpc(normalized)
        }
    }
    IpcHandler {
        target: "osd"
        function trigger(): void { GlobalStates.osdRequested("volume") }
    }

    // IPC target "bar" — registered once here (always loaded) instead of inside
    // Bar.qml / VerticalBar.qml. Both ii bars are instantiated together, so a
    // per-bar handler collided and Quickshell dropped one with a warning. All
    // three bars only toggle GlobalStates.barOpen, so a single shared handler is
    // family-agnostic and serves the horizontal bar, vertical bar and waffle.
    IpcHandler {
        target: "bar"
        function toggle(): void {
            GlobalStates.barOpen = !GlobalStates.barOpen
        }
        function close(): void {
            GlobalStates.barOpen = false
        }
        function open(): void {
            GlobalStates.barOpen = true
        }
    }

    // ii interaction routers stay resident with the root so commands remain
    // available while the heavier family panel tree is deferred.
    IpcHandler {
        target: "controlPanel"
        function toggle(): void { GlobalStates.controlPanelOpen = !GlobalStates.controlPanelOpen }
        function close(): void { GlobalStates.controlPanelOpen = false }
        function open(): void { GlobalStates.controlPanelOpen = true }
    }

    IpcHandler {
        target: "dashboard"
        function toggle(): void { GlobalStates.dashboardOpen = !GlobalStates.dashboardOpen }
        function close(): void { GlobalStates.dashboardOpen = false }
        function open(): void { GlobalStates.dashboardOpen = true }
        function openMusic(filesJson: string): string {
            try {
                const files = JSON.parse(filesJson)
                if (!Array.isArray(files) || files.some(path => typeof path !== "string"))
                    return "error: expected a JSON list of audio paths"
                return AppLauncher.openLocalMusic(files)
            } catch (e) {
                return "error: invalid audio paths"
            }
        }
    }

    IpcHandler {
        target: "sidebarLeft"
        function _isWaffle(): bool {
            return (Config.options?.panelFamily ?? "ii") === "waffle"
                && !(Config.options?.waffles?.modules?.sidebarLeft ?? false)
        }
        function toggle(): void {
            if (_isWaffle()) { GlobalStates.waffleWidgetsOpen = !GlobalStates.waffleWidgetsOpen; return }
            GlobalStates.toggleSidebarLeft("")
        }
        function close(): void {
            if (_isWaffle()) { GlobalStates.waffleWidgetsOpen = false; return }
            GlobalStates.closeSidebarLeft()
        }
        function open(): void {
            if (_isWaffle()) { GlobalStates.waffleWidgetsOpen = true; return }
            GlobalStates.openSidebarLeft("")
        }
        function expand(): void {
            if (_isWaffle()) { GlobalStates.waffleWidgetsOpen = true; return }
            GlobalStates.aiChatDetached = false
            GlobalStates.openSidebarLeft("")
            GlobalStates.sidebarLeftExpanded = true
        }
        function compact(): void { GlobalStates.sidebarLeftExpanded = false }
        function status(): string {
            return JSON.stringify({
                open: _isWaffle() ? GlobalStates.waffleWidgetsOpen : GlobalStates.sidebarLeftOpen,
                expanded: GlobalStates.sidebarLeftExpanded,
                detached: GlobalStates.aiChatDetached,
            })
        }
        function detach(): void {
            GlobalStates.sidebarLeftOpen = false
            GlobalStates.sidebarLeftExpanded = false
            GlobalStates.aiChatDetached = true
        }
        function attach(): void {
            GlobalStates.aiChatDetached = false
            GlobalStates.sidebarLeftExpanded = false
            GlobalStates.openSidebarLeft("")
        }
    }

    IpcHandler {
        target: "sidebarRight"
        function _isWaffle(): bool {
            return (Config.options?.panelFamily ?? "ii") === "waffle"
                && !(Config.options?.waffles?.modules?.sidebarRight ?? false)
        }
        function toggle(): void {
            if (_isWaffle()) { GlobalStates.waffleActionCenterOpen = !GlobalStates.waffleActionCenterOpen; return }
            GlobalStates.toggleSidebarRight("")
        }
        function close(): void {
            if (_isWaffle()) { GlobalStates.waffleActionCenterOpen = false; return }
            GlobalStates.closeSidebarRight()
        }
        function open(): void {
            if (_isWaffle()) { GlobalStates.waffleActionCenterOpen = true; return }
            GlobalStates.openSidebarRight("")
        }
    }

    IpcHandler {
        target: "notificationCenter"

        function _isWaffle(): bool {
            return (Config.options?.panelFamily ?? "ii") === "waffle"
        }

        function toggle(): string {
            if (_isWaffle()) {
                GlobalStates.waffleNotificationCenterOpen =
                    !GlobalStates.waffleNotificationCenterOpen
                return GlobalStates.waffleNotificationCenterOpen
                    ? "ok:open-waffle" : "ok:closed-waffle"
            }
            if (!GlobalStates.notificationCenterAvailable)
                return "error:unavailable"
            const opened = GlobalStates.toggleNotificationCenter("")
            return opened ? "ok:open-ii" : "ok:closed-ii"
        }

        function close(): string {
            GlobalStates.closeNotificationCenter()
            GlobalStates.waffleNotificationCenterOpen = false
            return "ok:closed"
        }

        function open(): string {
            if (_isWaffle()) {
                GlobalStates.waffleNotificationCenterOpen = true
                return "ok:open-waffle"
            }
            return GlobalStates.openNotificationCenter("")
                ? "ok:open-ii" : "error:unavailable"
        }

        function status(): string {
            return JSON.stringify({
                family: Config.options?.panelFamily ?? "ii",
                open: _isWaffle()
                    ? GlobalStates.waffleNotificationCenterOpen
                    : GlobalStates.notificationCenterOpen,
                available: _isWaffle()
                    ? true : GlobalStates.notificationCenterAvailable,
                output: _isWaffle()
                    ? "" : GlobalStates.notificationCenterPresentationOutput,
            })
        }
    }

    IpcHandler {
        target: "mediaControls"
        function _isAbyss(): bool {
            return (Config.options?.panelFamily ?? "ii") === "abyss"
        }
        function toggle(): void {
            if (_isAbyss()) {
                const opening = GlobalStates.abyssPopupKind !== "media"
                GlobalStates.abyssPopupKind = opening ? "media" : ""
                if (opening) Notifications.timeoutAll()
                return
            }
            GlobalStates.mediaControlsOpen = !GlobalStates.mediaControlsOpen
            if (GlobalStates.mediaControlsOpen) Notifications.timeoutAll()
        }
        function close(): void {
            if (GlobalStates.abyssPopupKind === "media")
                GlobalStates.abyssPopupKind = ""
            GlobalStates.mediaControlsOpen = false
        }
        function open(): void {
            if (_isAbyss())
                GlobalStates.abyssPopupKind = "media"
            else
                GlobalStates.mediaControlsOpen = true
            Notifications.timeoutAll()
        }
    }

    // Waffle interaction routers are also root-owned so commands remain
    // available while the heavier Waffle host is deferred.
    IpcHandler {
        target: "search"
        function toggle(): void { GlobalStates.searchOpen = !GlobalStates.searchOpen }
        function close(): void { GlobalStates.searchOpen = false }
        function open(): void { GlobalStates.searchOpen = true }
    }

    IpcHandler {
        target: "wactionCenter"
        function toggle(): void { GlobalStates.waffleActionCenterOpen = !GlobalStates.waffleActionCenterOpen }
        function close(): void { GlobalStates.waffleActionCenterOpen = false }
        function open(): void { GlobalStates.waffleActionCenterOpen = true }
    }

    IpcHandler {
        target: "wnotificationCenter"
        function toggle(): void { GlobalStates.waffleNotificationCenterOpen = !GlobalStates.waffleNotificationCenterOpen }
        function close(): void { GlobalStates.waffleNotificationCenterOpen = false }
        function open(): void { GlobalStates.waffleNotificationCenterOpen = true }
    }

    IpcHandler {
        target: "wwidgets"
        function toggle(): void { GlobalStates.waffleWidgetsOpen = !GlobalStates.waffleWidgetsOpen }
        function close(): void { GlobalStates.waffleWidgetsOpen = false }
        function open(): void { GlobalStates.waffleWidgetsOpen = true }
    }

    IpcHandler {
        target: "taskview"
        function _isWaffle(): bool { return (Config.options?.panelFamily ?? "ii") === "waffle" }
        function toggle(): void {
            if (_isWaffle()) { GlobalStates.waffleTaskViewOpen = !GlobalStates.waffleTaskViewOpen; return }
            GlobalStates.toggleTaskView("")
        }
        function close(): void {
            if (_isWaffle()) { GlobalStates.waffleTaskViewOpen = false; return }
            if (GlobalStates.overviewMode === "taskview") GlobalStates.closeOverview()
        }
        function open(): void {
            if (_isWaffle()) { GlobalStates.waffleTaskViewOpen = true; return }
            GlobalStates.openTaskView("")
        }
    }


    // Detect standalone Settings windows so Super+, never spawns a duplicate
    // Settings overlay while a Settings window is already open.
    function _closeRunningSettingsWindow(): bool {
        if (!CompositorService.isNiri)
            return false
        const wins = NiriService.windows ?? []
        for (let i = 0; i < wins.length; ++i) {
            const win = wins[i]
            const title = String(win?.title ?? "")
            const appId = String(win?.app_id ?? "").toLowerCase()
            const appMatches = appId.length === 0 || appId.includes("quickshell") || appId === "qs"
            if (appMatches && (title === "alis Settings" || title === "Settings — Alis")) {
                if (win?.id !== undefined && win?.id !== null) {
                    NiriService.closeWindow(win.id)
                    return true
                }
            }
        }
        return false
    }

    // IPC for settings - overlay mode or separate window based on config
    IpcHandler {
        target: "settings"
        function open(): void {
            if (!GlobalStates.settingsOverlayOpen && root._closeRunningSettingsWindow())
                return
            if (GlobalStates.useSettingsOverlay()) {
                // inline overlay panel
                GlobalStates.settingsOverlayTargetOutput = GlobalStates.resolveOutputName("",[])
                GlobalStates.settingsOverlayOpen = !GlobalStates.settingsOverlayOpen
            } else {
                // window mode (default) — launch separate process
                Quickshell.execDetached([Quickshell.shellPath("scripts/alis"),
                    "settings-window"])
            }
        }
        function openOverlay(): void {
            GlobalStates.settingsOverlayTargetOutput = GlobalStates.resolveOutputName("",[])
            GlobalStates.settingsOverlayOpen = true
        }
        function toggle(): void {
            open()
        }
    }

    // One owner for settingsNav, here rather than inside a chrome. Both overlay
    // layouts used to declare this target themselves; switching layouts leaves
    // the outgoing host alive for a moment, so Quickshell saw two registrations
    // and silently dropped one — the caller then hit whichever survived. Routing
    // through GlobalStates keeps the target valid no matter which chrome, or
    // none, is loaded.
    IpcHandler {
        target: "settingsNav"
        function page(index: int): void {
            GlobalStates.openSettingsPage(index)
        }
        function count(): int { return SettingsPageRegistry.pages.length }
        function current(): int { return GlobalStates.settingsOverlayCurrentPage }
    }

    // Qt's Loader responds to both mode and URL changes. The URL-based
    // Quickshell LazyLoader can activate before its new source is available
    // when switching families, leaving the Settings request without a host.
    Loader {
        id: settingsOverlayLoader
        active: Config.ready
            && Config.options?.panelFamily !== "abyss"
            && GlobalStates.useSettingsOverlay()
        source: (Config.options?.settingsUi?.overlayStyle ?? "rail") === "focus"
            ? "modules/settings/SettingsFocus.qml" : "modules/settings/SettingsOverlay.qml"
    }

    // === Panel Loaders ===
    // Keep one permanent IPC router so mode/family changes never overlap two
    // `altSwitcher` handlers during Loader teardown. The heavy ii visual tree is
    // present only for visual ii presets; the router handles no-UI cycling and
    // forwards visual commands to ii internally or to Waffle's family module.
    readonly property bool iiAltSwitcherNoVisual:
        (Config.options?.altSwitcher?.noVisualUi ?? false)
        && (Config.options?.altSwitcher?.preset ?? "default") !== "skew"

    LazyLoader {
        id: altSwitcherRouterLoader
        loading: Config.ready && GlobalStates.shellEntryReady
        activeAsync: Config.ready && GlobalStates.shellEntryReady
        source: "modules/altSwitcher/AltSwitcherNoVisual.qml"
    }

    LazyLoader {
        id: iiAltSwitcherLoader
        readonly property bool loaderConfigured: Config.ready
            && root.activePanelFamily === "ii"
            && !root.iiAltSwitcherNoVisual
        active: loaderConfigured
        source: loaderConfigured ? "modules/altSwitcher/AltSwitcher.qml" : ""
    }

    // Load ONLY the active family panels to reduce startup time.
    // Using `source:` instead of `component:` to avoid parsing inactive family at compile time.
    // This saves ~135 file parses when using ii family (waffle not parsed) and vice versa.
    // Family-agnostic IPC routers. Both panel files used to instantiate their
    // own copy, so during a family switch — when the outgoing loader is still
    // being torn down — two instances existed and Quickshell dropped one
    // handler per target (region, tiling, wallpaperSelector, coverflowSelector).
    // One owner here is valid whichever family is loaded.
    LazyLoader {
        id: regionSelectorRouterLoader
        loading: Config.ready && GlobalStates.shellEntryReady
        activeAsync: Config.ready && GlobalStates.shellEntryReady
        source: "modules/regionSelector/RegionSelectorRouter.qml"
    }
    LazyLoader {
        id: tilingOverlayRouterLoader
        loading: Config.ready && GlobalStates.shellEntryReady
        activeAsync: Config.ready && GlobalStates.shellEntryReady
        source: "modules/tilingOverlay/TilingOverlayRouter.qml"
    }
    LazyLoader {
        id: wallpaperSelectorRouterLoader
        loading: Config.ready && GlobalStates.shellEntryReady
        activeAsync: Config.ready && GlobalStates.shellEntryReady
        source: "modules/wallpaperSelector/WallpaperSelectorRouter.qml"
    }

    // Same reason as the routers: both panel files declared these, so every
    // family switch registered them twice and Quickshell kept whichever won the
    // race — sometimes the handler belonging to the family being torn down.
    // The four below were byte-identical in both files; only overview differs,
    // so it branches here instead of existing twice.
    IpcHandler {
        target: "osk"
        function toggle(): void { GlobalStates.oskOpen = !GlobalStates.oskOpen }
        function close(): void { GlobalStates.oskOpen = false }
        function open(): void { GlobalStates.oskOpen = true }
    }

    IpcHandler {
        target: "session"
        function toggle(): void { GlobalStates.sessionOpen = !GlobalStates.sessionOpen }
        function close(): void { GlobalStates.sessionOpen = false }
        function open(): void { GlobalStates.sessionOpen = true }
    }

    IpcHandler {
        target: "cheatsheet"
        function toggle(): void { GlobalStates.cheatsheetOpen = !GlobalStates.cheatsheetOpen }
        function close(): void { GlobalStates.cheatsheetOpen = false }
        function open(): void { GlobalStates.cheatsheetOpen = true }
        function openKeybinds(action: string, label: string): void {
            if (Persistent.states?.cheatsheet)
                Persistent.states.cheatsheet.tabIndex = 0
            if (GlobalStates.settingsOverlayOpen)
                GlobalStates.settingsOverlayOpen = false
            const act = String(action ?? "").trim()
            if (act.length > 0) {
                AppLauncher.pendingShortcutAction = act
                AppLauncher.pendingShortcutLabel = String(label ?? "").trim()
                AppLauncher._shortcutRequestNonce++
            }
            GlobalStates.cheatsheetOpen = true
        }
    }

    IpcHandler {
        target: "clipboard"
        function _isWaffle(): bool { return (Config.options?.panelFamily ?? "ii") === "waffle" }
        function open(): void {
            if (_isWaffle()) GlobalStates.waffleClipboardOpen = true
            else GlobalStates.clipboardOpen = true
        }
        function close(): void {
            if (_isWaffle()) GlobalStates.waffleClipboardOpen = false
            else GlobalStates.clipboardOpen = false
        }
        function toggle(): void {
            if (_isWaffle()) GlobalStates.waffleClipboardOpen = !GlobalStates.waffleClipboardOpen
            else GlobalStates.clipboardOpen = !GlobalStates.clipboardOpen
        }
    }

    IpcHandler {
        target: "overview"
        function _isWaffle(): bool { return (Config.options?.panelFamily ?? "ii") === "waffle" }
        function toggle(): void {
            if (_isWaffle()) { GlobalStates.searchOpen = !GlobalStates.searchOpen; return }
            GlobalStates.overviewSearchPrefix = ""
            GlobalStates.toggleOverview("")
        }
        function close(): void {
            if (_isWaffle()) { GlobalStates.searchOpen = false; return }
            GlobalStates.overviewOpen = false
        }
        function open(): void {
            if (_isWaffle()) { GlobalStates.searchOpen = true; return }
            GlobalStates.overviewSearchPrefix = ""
            GlobalStates.openOverview("")
        }
        function toggleReleaseInterrupt(): void { GlobalStates.superReleaseMightTrigger = false }
        function clipboardToggle(): void {
            const prefix = Config.options?.search?.prefix?.clipboard ?? ";"
            if (_isWaffle()) {
                LauncherSearch.ensurePrefix(prefix)
                GlobalStates.searchOpen = true
                return
            }
            if (GlobalStates.overviewOpen && GlobalStates.overviewSearchPrefix.length > 0) {
                GlobalStates.overviewOpen = false
            } else {
                GlobalStates.overviewSearchPrefix = prefix
                GlobalStates.openOverview("")
            }
        }
        function actionOpen(): void {
            const prefix = Config.options?.search?.prefix?.action ?? "/"
            if (_isWaffle()) {
                LauncherSearch.ensurePrefix(prefix)
                GlobalStates.searchOpen = true
                return
            }
            GlobalStates.overviewSearchPrefix = prefix
            GlobalStates.openOverview("")
        }
    }

    LazyLoader {
        id: iiCriticalHostLoader
        readonly property bool loaderConfigured:
            Config.ready && root.activePanelFamily === "ii" && root.familyMountReady
        readonly property var target: ({ source: "modules/ii/critical/ShellIiCriticalPanels.qml" })
        property string latchedSource: ""
        onLoaderConfiguredChanged: if (loaderConfigured) latchedSource = target.source
        Component.onCompleted: if (loaderConfigured) latchedSource = target.source
        loading: loaderConfigured && latchedSource !== ""
        activeAsync: loaderConfigured && latchedSource !== ""
        source: loaderConfigured ? target.source : latchedSource
    }

    LazyLoader {
        id: iiDeferredHostLoader
        readonly property bool enabled: Config.ready
            && GlobalStates.deferredPanelsReady
            && root.activePanelFamily === "ii"
            && root.familyMountReady
        readonly property var target: ({ source: "ShellIiPanels.qml" })
        property string latchedSource: ""
        onEnabledChanged: if (enabled) latchedSource = target.source
        Component.onCompleted: if (enabled) latchedSource = target.source
        loading: enabled && latchedSource !== ""
        activeAsync: enabled && latchedSource !== ""
        source: enabled ? target.source : latchedSource
    }

    LazyLoader {
        id: waffleCriticalHostLoader
        readonly property bool loaderConfigured:
            Config.ready && (Config.options?.panelFamily ?? "ii") === "waffle" && root.familyMountReady
        readonly property var target: ({ source: "modules/waffle/critical/ShellWaffleCriticalPanels.qml" })
        property string latchedSource: ""
        onLoaderConfiguredChanged: if (loaderConfigured) latchedSource = target.source
        Component.onCompleted: if (loaderConfigured) latchedSource = target.source
        loading: loaderConfigured && latchedSource !== ""
        activeAsync: loaderConfigured && latchedSource !== ""
        source: loaderConfigured ? target.source : latchedSource
    }

    LazyLoader {
        id: waffleDeferredHostLoader
        readonly property bool enabled: Config.ready
            && GlobalStates.deferredPanelsReady
            && (Config.options?.panelFamily ?? "ii") === "waffle"
            && root.familyMountReady
        readonly property var target: ({ source: "ShellWafflePanels.qml" })
        property string latchedSource: ""
        onEnabledChanged: if (enabled) latchedSource = target.source
        Component.onCompleted: if (enabled) latchedSource = target.source
        loading: enabled && latchedSource !== ""
        activeAsync: enabled && latchedSource !== ""
        source: enabled ? target.source : latchedSource
    }

    LazyLoader {
        id: abyssCriticalHostLoader
        readonly property bool loaderConfigured:
            Config.ready && root.activePanelFamily === "abyss" && root.familyMountReady
        readonly property var target: ({ source: "modules/abyss/critical/ShellAbyssCriticalPanels.qml" })
        property string latchedSource: ""
        onLoaderConfiguredChanged: if (loaderConfigured) latchedSource = target.source
        Component.onCompleted: if (loaderConfigured) latchedSource = target.source
        loading: loaderConfigured && latchedSource !== ""
        activeAsync: loaderConfigured && latchedSource !== ""
        source: loaderConfigured ? target.source : latchedSource
    }
    LazyLoader {
        id: abyssDeferredHostLoader
        readonly property bool enabled: Config.ready
            && root.activePanelFamily === "abyss"
            && root.familyMountReady
        readonly property var target: ({ source: "ShellAbyssPanels.qml" })
        property string latchedSource: ""
        onEnabledChanged: if (enabled) latchedSource = target.source
        Component.onCompleted: if (enabled) latchedSource = target.source
        loading: enabled && latchedSource !== ""
        activeAsync: enabled && latchedSource !== ""
        source: enabled ? target.source : latchedSource
    }

    // Boot/session lock must mount immediately at Config.ready rather than
    // waiting on deferredPanelsReady so launchOnStartup locks before desktop frames.
    readonly property bool lockPanelEnabled: Config.ready && (
        root.activePanelFamily === "waffle"
            ? (Config.options?.enabledPanels ?? []).includes("wLock")
            : ((Config.options?.enabledPanels ?? []).includes("abyssLock")
                || (Config.options?.enabledPanels ?? []).includes("iiLock"))
    )
    LazyLoader {
        id: earlyLockLoader
        active: root.lockPanelEnabled
        source: "modules/lock/Lock.qml"
    }

    // Close confirmation dialog (always loaded, handles IPC)
    LazyLoader {
        id: closeConfirmLoader
        loading: Config.ready && GlobalStates.shellEntryReady
        activeAsync: Config.ready && GlobalStates.shellEntryReady
        source: "modules/closeConfirm/CloseConfirm.qml"
    }

    // Shared (always loaded via ToastManager)
    ToastManager {}

    readonly property string activePanelFamily: FamilyPolicy.normalize(Config.options?.panelFamily ?? "ii")
    // Unmount the outgoing tree before constructing the next family. Shared
    // presentation components (e.g. Background) otherwise register their IPC
    // target while its old owner is still alive; the new handler is discarded.
    property string mountedPanelFamily: ""
    readonly property bool familyMountReady: mountedPanelFamily === activePanelFamily
    Loader {
        id: familyWorkAreaGuardLoader
        // PanelWindow requires a native backend. Keep headless contracts usable.
        active: Config.ready && !["offscreen","minimal"].includes((Quickshell.env("QT_QPA_PLATFORM") ?? "").split(":")[0])
        source: "FamilyWorkAreaGuard.qml"
        onLoaded: item.guarded = Qt.binding(() => !GlobalStates.shellEntryReady || GlobalStates.familyTransitionActive || !root.familyMountReady)
    }
    Timer {
        id: familyMountTimer
        interval: 1
        running: Config.ready && !root.familyMountReady
        onTriggered: root.mountedPanelFamily = root.activePanelFamily
    }

    // Direct config edits and IPC switching share migration and transient cleanup.
    onActivePanelFamilyChanged: {
        if (!Config.ready || !root._migrationDone) return
        GlobalStates.abyssColdPerimeterRecreatePending = false
        root.closeFamilySurfaces()
        root._ensureFamilyPanels(root.activePanelFamily)
        if (Config.options.panelFamily !== root.activePanelFamily)
            Config.setNestedValue("panelFamily",root.activePanelFamily)
    }
    function closeFamilySurfaces(): void {
        GlobalStates.abyssEditing = false
        GlobalStates.closeSidebarLeft()
        GlobalStates.closeSidebarRight()
        GlobalStates.closeNotificationCenter()
        GlobalStates.waffleNotificationCenterOpen = false
        GlobalStates.waffleActionCenterOpen = false
        GlobalStates.searchOpen = false
        GlobalStates.waffleWidgetsOpen = false
        GlobalStates.waffleTaskViewOpen = false
        GlobalStates.waffleClipboardOpen = false
        GlobalStates.waffleAltSwitcherOpen = false
        GlobalStates.mediaControlsOpen = false
        GlobalStates.abyssPopupKind = ""
        GlobalStates.clipboardOpen = false
        GlobalStates.overviewOpen = false
        GlobalStates.altSwitcherOpen = false
        GlobalStates.controlPanelOpen = false
        GlobalStates.dashboardOpen = false
        GlobalStates.settingsOverlayOpen = false
        if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
            AlisIntergration.nexus.close()
        if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
            AlisIntergration.alisFiles.close()
        GlobalStates.osdVolumeOpen = false
        GlobalStates.osdBrightnessOpen = false
        GlobalStates.osdMicOpen = false
        GlobalStates.osdMediaOpen = false
        GlobalStates.osdKeyboardLayoutOpen = false
        GlobalStates.osdDismissed()
    }

    // === Panel Families ===
    // AltSwitcher controller selection lives above the family loaders. Waffle
    // receives the lightweight shared router; ii receives either that controller
    // or the full visual tree according to its no-visual setting.
    property list<string> families: ["abyss", "waffle"]
    property var panelFamilies: ({
        "ii": [
            "iiBar", "iiBackground", "iiBackdrop", "iiBootGreeting", "iiCheatsheet", "iiControlPanel", "iiDock", "iiLock",
            "iiMediaControls", "iiNotificationPopup", "iiOnScreenDisplay", "iiOnScreenKeyboard",
            "iiOverview", "iiPolkit", "iiRegionSelector", "iiScreenCorners",
            "iiSessionScreen", "iiSidebarLeft", "iiSidebarRight", "iiTilingOverlay", "iiVerticalBar",
            "iiWallpaperSelector", "iiWallpaperLauncher", "iiCoverflowSelector", "iiClipboard", "iiShellUpdate", "iiRecordingOsd", "iiDashboard"
        ],
        "abyss": FamilyPolicy.abyssPanels,
        "waffle": [
            "wBar", "wBackground", "wBackdrop", "wStartMenu", "wActionCenter", "wNotificationCenter", "wNotificationPopup", "wOnScreenDisplay", "wWidgets", "wTaskView", "wLock", "wPolkit", "wSessionScreen",
            // Shared modules that work with waffle
            // WaffleAltSwitcher is family-local and loaded by ShellWafflePanels;
            // the shared `altSwitcher` target reaches it through the lightweight router.
            "iiBootGreeting", "iiCheatsheet", "iiDashboard", "iiOnScreenKeyboard", "iiOverview",
            "iiRecordingOsd", "iiRegionSelector", "iiScreenCorners", "iiTilingOverlay", "iiWallpaperSelector", "iiWallpaperLauncher", "iiCoverflowSelector", "iiClipboard"
        ]
    })

    // === Panel Family Transition ===
    property string _pendingFamily: ""
    property bool _transitionInProgress: false

    function _ensureFamilyPanels(family: string): void {
        const currentEnabled = [...(Config.options?.enabledPanels ?? [])]
        let currentVisited = [...(Config.options?.visitedPanelFamilies ?? [])]
        const waffleCriticalPanels = ["wBar", "wBackground", "wBackdrop"]
        if (family === "waffle" && !waffleCriticalPanels.some(id => currentEnabled.includes(id)))
            currentVisited = currentVisited.filter(v => v !== "waffle")
        const result = FamilyPolicy.ensure(family, root.panelFamilies[family] ?? [],
            currentEnabled, [...(Config.options?.knownPanels ?? [])],
            currentVisited)
        const updates = {}
        if (JSON.stringify(result.enabled) !== JSON.stringify(Config.options?.enabledPanels ?? []))
            updates.enabledPanels = result.enabled
        if (JSON.stringify(result.known) !== JSON.stringify(Config.options?.knownPanels ?? []))
            updates.knownPanels = result.known
        if (JSON.stringify(result.visited) !== JSON.stringify(Config.options?.visitedPanelFamilies ?? []))
            updates.visitedPanelFamilies = result.visited
        if (Object.keys(updates).length > 0) Config.setNestedValues(updates)
    }

    function cyclePanelFamily() {
        const currentFamily = Config.options?.panelFamily ?? "ii"
        const currentIndex = families.indexOf(currentFamily)
        const nextIndex = (currentIndex + 1) % families.length
        const nextFamily = families[nextIndex]
        root.startFamilyTransition(nextFamily, "")
    }

    function setPanelFamily(family: string) {
        if (!["abyss","waffle","ii"].includes(family)) return
        family = FamilyPolicy.normalize(family)
        const currentFamily = Config.options?.panelFamily ?? "ii"
        if (families.includes(family) && family !== currentFamily) {
            root.startFamilyTransition(family, "")
        }
    }

    function startFamilyTransition(targetFamily: string, direction: string) {
        if (_transitionInProgress && !GlobalStates.familyTransitionActive) {
            console.warn("[FamilyTransition] stale in-progress flag cleared")
            _transitionInProgress = false
        }
        // Panel style switches apply immediately without a fullscreen transition overlay.
        _pendingFamily = ""
        _transitionInProgress = false
        GlobalStates.familyTransitionTarget = ""
        GlobalStates.familyTransitionDirection = direction ?? ""
        GlobalStates.familyTransitionActive = false
        Config.setNestedValue("panelFamily", targetFamily)
        root._ensureFamilyPanels(targetFamily)
    }

    function applyPendingFamily() {
        if (_pendingFamily && families.includes(_pendingFamily)) {
            Config.setNestedValue("panelFamily", _pendingFamily)
            root._ensureFamilyPanels(_pendingFamily)
        }
        _pendingFamily = ""
    }

    function finishFamilyTransition() {
        _transitionInProgress = false
        GlobalStates.familyTransitionActive = false
    }

    IpcHandler {
        target: "panelFamily"
        function cycle(): void { root.cyclePanelFamily() }
        function set(family: string): void { root.setPanelFamily(family) }
    }
    IpcHandler {
        target: "abyss"
        function editLayout(): void { GlobalStates.startAbyssEditing() }
        function cancelEdit(): void { GlobalStates.abyssEditing = false }
    }
}
