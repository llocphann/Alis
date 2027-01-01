pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common
import qs.modules.common.functions
import qs.services

Singleton {
    id: root

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(...args);
    }

    property bool ready: false
    readonly property string currentTheme: Config.options?.appearance?.theme ?? "auto"
    readonly property bool isAutoTheme: currentTheme === "auto"
    readonly property bool isStandaloneSettingsWindow: (Quickshell.env("ALIS_STANDALONE_WINDOW") ?? "") === "1"
    readonly property bool defaultApplyExternal: !isStandaloneSettingsWindow
    readonly property bool vesktopEnabled: (Config.options?.appearance?.wallpaperTheming?.enableVesktop ?? true) !== false
    readonly property var wallpaperThemingCfg: Config.options?.appearance?.wallpaperTheming ?? null
    readonly property var terminalAdjCfg: wallpaperThemingCfg?.terminalColorAdjustments ?? null
    readonly property string panelFamily: Config.options?.panelFamily ?? "abyss"
    readonly property string liveRegenSignature: JSON.stringify({
        theme: currentTheme,
        panelFamily: root.panelFamily,
        paletteType: Config.options?.appearance?.palette?.type ?? "auto",
        themingWallpaperPath: Wallpapers.effectiveWallpaperPath ?? "",
        enableAppsAndShell: wallpaperThemingCfg?.enableAppsAndShell ?? true,
        enableTerminal: wallpaperThemingCfg?.enableTerminal ?? true,
        enableVesktop: wallpaperThemingCfg?.enableVesktop ?? true,
        enableChrome: wallpaperThemingCfg?.enableChrome ?? true,
        enableZed: wallpaperThemingCfg?.enableZed ?? true,
        enableVSCode: wallpaperThemingCfg?.enableVSCode ?? true,
        vscodeCode: wallpaperThemingCfg?.vscodeEditors?.code ?? true,
        vscodeCodium: wallpaperThemingCfg?.vscodeEditors?.codium ?? true,
        vscodeCodeOss: wallpaperThemingCfg?.vscodeEditors?.codeOss ?? true,
        vscodeCodeInsiders: wallpaperThemingCfg?.vscodeEditors?.codeInsiders ?? true,
        vscodeCursor: wallpaperThemingCfg?.vscodeEditors?.cursor ?? true,
        vscodeWindsurf: wallpaperThemingCfg?.vscodeEditors?.windsurf ?? true,
        vscodeWindsurfNext: wallpaperThemingCfg?.vscodeEditors?.windsurfNext ?? true,
        vscodeQoder: wallpaperThemingCfg?.vscodeEditors?.qoder ?? true,
        vscodeAntigravity: wallpaperThemingCfg?.vscodeEditors?.antigravity ?? true,
        vscodePositron: wallpaperThemingCfg?.vscodeEditors?.positron ?? true,
        vscodeVoidEditor: wallpaperThemingCfg?.vscodeEditors?.voidEditor ?? true,
        vscodeMelty: wallpaperThemingCfg?.vscodeEditors?.melty ?? true,
        vscodePearai: wallpaperThemingCfg?.vscodeEditors?.pearai ?? true,
        vscodeAide: wallpaperThemingCfg?.vscodeEditors?.aide ?? true,
        termKitty: wallpaperThemingCfg?.terminals?.kitty ?? true,
        termAlacritty: wallpaperThemingCfg?.terminals?.alacritty ?? true,
        termFoot: wallpaperThemingCfg?.terminals?.foot ?? true,
        termWezterm: wallpaperThemingCfg?.terminals?.wezterm ?? true,
        termGhostty: wallpaperThemingCfg?.terminals?.ghostty ?? true,
        termKonsole: wallpaperThemingCfg?.terminals?.konsole ?? true,
        termStarship: wallpaperThemingCfg?.terminals?.starship ?? true,
        termBtop: wallpaperThemingCfg?.terminals?.btop ?? true,
        termLazygit: wallpaperThemingCfg?.terminals?.lazygit ?? true,
        termYazi: wallpaperThemingCfg?.terminals?.yazi ?? true,
        termOmp: wallpaperThemingCfg?.terminals?.omp ?? true,
        enableSpicetify: wallpaperThemingCfg?.enableSpicetify ?? false,
        enableSteam: wallpaperThemingCfg?.enableSteam ?? false,
        enablePearDesktop: wallpaperThemingCfg?.enablePearDesktop ?? true,
        enableOpenCode: wallpaperThemingCfg?.enableOpenCode ?? false,
        enableCodex: wallpaperThemingCfg?.enableCodex ?? true,
        enableClaude: wallpaperThemingCfg?.enableClaude ?? true,
        enableLmStudio: wallpaperThemingCfg?.enableLmStudio ?? true,
        enableNeovim: wallpaperThemingCfg?.enableNeovim ?? false,
        useBackdropForColors: wallpaperThemingCfg?.useBackdropForColors ?? false,
        forceTerminalDarkMode: wallpaperThemingCfg?.terminalGenerationProps?.forceDarkMode ?? false,
        termSaturation: terminalAdjCfg?.saturation ?? 0.65,
        termBrightness: terminalAdjCfg?.brightness ?? 0.6,
        termHarmony: terminalAdjCfg?.harmony ?? 0.4,
        termBackgroundBrightness: terminalAdjCfg?.backgroundBrightness ?? 0.5,
        softenColors: Config.options?.appearance?.softenColors ?? true,
        autoDarkLightMode: wallpaperThemingCfg?.autoDarkLightMode ?? false,
        colorStrength: wallpaperThemingCfg?.colorStrength ?? 1.0,
    })
    property string _lastLiveRegenSignature: ""
    property string _lastPanelFamily: ""
    property real _lastRegenTimestamp: 0
    property bool _regenPending: false
    property bool _bootExternalSyncDone: false
    property string _pendingExternalMode: ""
    property string _pendingExternalThemeId: ""
    readonly property int _regenCooldownMs: 700

    onCurrentThemeChanged: {
        if (Config.ready) {
            root._log("[ThemeService] currentTheme changed to:", currentTheme, "- applying");
            Qt.callLater(() => applyCurrentTheme(defaultApplyExternal));
        }
    }

    function setTheme(themeId, applyExternal = true): void {
        root._log("[ThemeService] setTheme called with:", themeId);
        Config.setNestedValue(["appearance", "theme"], themeId)

        // Update recent themes (max 4, no duplicates)
        let recent = Config.options?.appearance?.recentThemes ?? []
        recent = recent.filter(t => t !== themeId)
        recent.unshift(themeId)
        if (recent.length > 4) recent = recent.slice(0, 4)
        Config.setNestedValue("appearance.recentThemes", recent)

        root._log("[ThemeService] Config updated, now applying theme");
        if (themeId === "auto") {
            root._log("[ThemeService] Auto theme, scheduling wallpaper regeneration");
            // Delay switchwall.sh so Config.setNestedValue flushes to disk first
            // (50ms FileView timer). Without this, switchwall.sh reads the OLD
            // theme from config.json and may erroneously use the accent color.
            setAutoRegenTimer.restart()
        } else {
            root._log("[ThemeService] Manual theme, calling ThemePresets.applyPreset");
            const paletteType = Config.options?.appearance?.palette?.type ?? "auto"
            if (paletteType !== "auto") {
                // Variant active: apply preset instantly, then regenerate variant colors
                ThemePresets.applyPreset(themeId, false, true);
                const seedColor = MaterialThemeLoader.colorToHex(Appearance.m3colors.m3primary)
                const mode = Appearance.m3colors.darkmode ? "dark" : "light"
                root._log("[ThemeService] setTheme with variant", paletteType, "seed", seedColor, "mode", mode);
                MaterialThemeLoader.applySchemeVariant(seedColor, paletteType, mode)
            } else {
                ThemePresets.applyPreset(themeId, applyExternal);
                if (applyExternal && vesktopEnabled) {
                    root._log("[ThemeService] Manual setTheme requesting Vesktop regeneration")
                    root._triggerVesktopThemeGeneration()
                }
            }
        }
        root._log("[ThemeService] setTheme completed");
    }

    // ── Global style ────────────────────────────────────────────────────
    // v1.0 supports Material as the only shell-wide visual language. Keep the
    // public setter as a compatibility boundary for old settings/action callers,
    // but clamp every request and every persisted legacy value to Material.
    // Local component/family presentation options remain independent.
    readonly property string supportedGlobalStyle: "material"

    function normalizeGlobalStyle(): void {
        if (!Config.ready)
            return
        const persisted = Config.options?.appearance?.globalStyle ?? root.supportedGlobalStyle
        if (persisted === root.supportedGlobalStyle)
            return
        root._log("[ThemeService] Normalizing unsupported global style '" + persisted + "' to Material")
        Config.setNestedValue("appearance.globalStyle", root.supportedGlobalStyle)
    }

    function cornerStyleForGlobalStyle(_styleId: string): int {
        return Config.options?.appearance?.globalStyleCornerStyles?.material ?? 1
    }

    function setGlobalStyle(styleId: string): void {
        if (styleId !== root.supportedGlobalStyle)
            root._log("[ThemeService] Ignoring unsupported global style request: " + styleId)
        if ((Config.options?.appearance?.globalStyle ?? "") !== root.supportedGlobalStyle)
            Config.setNestedValue("appearance.globalStyle", root.supportedGlobalStyle)
    }

    function _triggerVesktopThemeGeneration(): void {
        root._log("[ThemeService] Triggering Vesktop theme generation wrapper")
        Qt.callLater(() => {
            Quickshell.execDetached([
                "/usr/bin/bash",
                Directories.scriptsPath + "/colors/system24_palette.sh"
            ]);
        });
    }

    function _runExternalApplyNow(mode: string, themeId: string): void {
        if (mode === "auto") {
            MaterialThemeLoader.requestExternalApply(false, "theme-service");
            if (vesktopEnabled) {
                root._triggerVesktopThemeGeneration()
            }
        } else if (mode === "variant") {
            if (vesktopEnabled) {
                root._triggerVesktopThemeGeneration()
            }
        } else if (mode === "manual") {
            ThemePresets.applyPreset(themeId, true);
            if (vesktopEnabled) {
                root._log("[ThemeService] applyCurrentTheme manual branch requesting Vesktop regeneration")
                root._triggerVesktopThemeGeneration()
            }
        }
    }

    function _scheduleOrRunExternalApply(mode: string, themeId: string): void {
        if (!root._bootExternalSyncDone && !root.isStandaloneSettingsWindow) {
            root._bootExternalSyncDone = true
            root._pendingExternalMode = mode
            root._pendingExternalThemeId = themeId
            bootExternalSyncTimer.restart()
            return
        }
        bootExternalSyncTimer.stop()
        root._runExternalApplyNow(mode, themeId)
    }

    function applyCurrentTheme(applyExternal = defaultApplyExternal): void {
        // Trace startup/theme-switch reapplication separately from wallpaper generation.
        MaterialThemeLoader.themeProfileStage("qml_theme_service_apply_current", 0)
        root.normalizeGlobalStyle()
        root._log("[ThemeService] applyCurrentTheme called, currentTheme:", currentTheme, "isAutoTheme:", isAutoTheme);
        if (isAutoTheme) {
            root._log("[ThemeService] Delegating to MaterialThemeLoader");
            MaterialThemeLoader.reapplyTheme();

            // Apply terminal colors if they exist (from previous generation).
            // MaterialThemeLoader owns the run: spawning applycolor.sh here as
            // well doubled every user action into two parallel module waves.
            if (applyExternal) {
                root._scheduleOrRunExternalApply("auto", currentTheme)
            }
        } else {
            const paletteType = Config.options?.appearance?.palette?.type ?? "auto"
            root._log("[ThemeService] Applying manual theme:", currentTheme, "paletteType:", paletteType);
            if (paletteType !== "auto") {
                // Variant active: apply preset colors instantly (skip colors.json — variant will overwrite)
                ThemePresets.applyPreset(currentTheme, false, true);
                const configAccent = Config.options?.appearance?.palette?.accentColor ?? ""
                const seedColor = configAccent.length > 0
                    ? configAccent
                    : MaterialThemeLoader.colorToHex(Appearance.m3colors.m3primary)
                const mode = Appearance.m3colors.darkmode ? "dark" : "light"
                root._log("[ThemeService] Re-applying variant", paletteType, "with seed", seedColor, "mode", mode);
                MaterialThemeLoader.applySchemeVariant(seedColor, paletteType, mode)
                if (applyExternal) {
                    root._scheduleOrRunExternalApply("variant", currentTheme)
                }
            } else {
                if (applyExternal && !root._bootExternalSyncDone && !root.isStandaloneSettingsWindow) {
                    ThemePresets.applyPreset(currentTheme, false);
                    root._scheduleOrRunExternalApply("manual", currentTheme)
                } else {
                    ThemePresets.applyPreset(currentTheme, applyExternal);
                    if (applyExternal && vesktopEnabled) {
                        root._log("[ThemeService] applyCurrentTheme manual branch requesting Vesktop regeneration")
                        root._triggerVesktopThemeGeneration()
                    }
                }
            }
        }
        root.ready = true;
    }

    function regenerateAutoTheme(reason = "direct"): void {
        // Every pathway keeps its own source identity for profiling. No
        // arguments, settings values or wallpaper paths enter the report.
        const source = ["direct", "live-config", "cooldown", "theme-selection"].includes(reason)
            ? reason : "other"
        MaterialThemeLoader.themeProfileStage("qml_auto_regen_request_" + source, 0)
        root._log("[ThemeService] regenerateAutoTheme called");
        const now = Date.now()
        const elapsed = now - root._lastRegenTimestamp
        if (elapsed < root._regenCooldownMs) {
            root._regenPending = true
            regenCooldownTimer.interval = Math.max(80, root._regenCooldownMs - elapsed)
            regenCooldownTimer.restart()
            root._log("[ThemeService] regenerateAutoTheme deferred — cooldown active");
            return
        }

        // Sync the live-regen signature now so the debounce path that
        // tails an explicit regen call (config write + manual call from a
        // settings widget) doesn't fire a redundant second switchwall.sh
        // once the cooldown lifts.
        root._lastLiveRegenSignature = root.liveRegenSignature
        root._lastPanelFamily = root.panelFamily
        root._regenPending = false
        regenCooldownTimer.stop()
        root._lastRegenTimestamp = now
        if (isAutoTheme) {
            // Force full regeneration from wallpaper (includes terminals, GTK, etc)
            const themingPath = Wallpapers.currentThemingWallpaperPath()
            const paletteType = Config.options?.appearance?.palette?.type ?? "auto"
            const command = MaterialThemeLoader.wallpaperSwitchCommand(["--noswitch"])
            if (paletteType !== "auto")
                command.push("--type", paletteType)
            if (themingPath && themingPath.length > 0) {
                command.push("--image", themingPath)
                const gradeArgs = Wallpapers.gradingArgsForWallpaper(themingPath)
                for (let i = 0; i < gradeArgs.length; ++i)
                    command.push(gradeArgs[i])
            }
            MaterialThemeLoader.themeProfileStage("qml_auto_regen_dispatch_" + source, 0)
            Quickshell.execDetached(command);
        } else {
            // For manual presets, re-apply (variant-aware)
            const paletteType = Config.options?.appearance?.palette?.type ?? "auto"
            if (paletteType !== "auto") {
                ThemePresets.applyPreset(currentTheme, false, true);
                const configAccent = Config.options?.appearance?.palette?.accentColor ?? ""
                const seedColor = configAccent.length > 0
                    ? configAccent
                    : MaterialThemeLoader.colorToHex(Appearance.m3colors.m3primary)
                const mode = Appearance.m3colors.darkmode ? "dark" : "light"
                MaterialThemeLoader.applySchemeVariant(seedColor, paletteType, mode)
            } else {
                ThemePresets.applyPreset(currentTheme, true);
            }
        }
    }

    function _tryLiveRegenerateFromConfig(): void {
        if (!Config.ready) return
        const nextSignature = root.liveRegenSignature
        if (nextSignature === root._lastLiveRegenSignature) return
        // Profile only names of signature fields, never settings values or paths.
        // This reveals what caused a live-config regen without leaking private
        // wallpaper paths, terminals or palette values.
        if (MaterialThemeLoader.themeProfileEnabled) {
            const previousSignature = root._lastLiveRegenSignature
            if (!previousSignature) {
                MaterialThemeLoader.themeProfileStage("qml_live_regen_signature_unprimed", 0)
            } else {
                try {
                    const before = JSON.parse(previousSignature)
                    const after = JSON.parse(nextSignature)
                    for (const key of Object.keys(after)) {
                        if (before[key] !== after[key])
                            MaterialThemeLoader.themeProfileStage("qml_live_regen_changed_" + key, 0)
                    }
                } catch (e) {
                    MaterialThemeLoader.themeProfileStage("qml_live_regen_signature_invalid", 0)
                }
            }
        }
        // Always track the signature — even when not on auto theme.
        // Otherwise switching manual→auto sees the stale auto signature
        // and skips regeneration.
        root._lastLiveRegenSignature = nextSignature

        // Detect family change — switchwall.sh is family-aware so the full
        // pipeline must re-run even for manual themes (different wallpaper
        // resolution, different external-app color targets).
        const familyChanged = root.panelFamily !== root._lastPanelFamily
        root._lastPanelFamily = root.panelFamily

        if (!isAutoTheme && !familyChanged) return
        // Skip if a direct Wallpapers.apply() already launched switchwall.sh
        if (Wallpapers._applyInProgress) return
        root.regenerateAutoTheme("live-config")
    }

    function _acknowledgeHandledWallpaperPath(path: string): void {
        if (!Config.ready || !root._lastLiveRegenSignature)
            return
        const clean = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        if (!clean)
            return
        const effective = FileUtils.trimFileProtocol(String(Wallpapers.effectiveWallpaperPath ?? "")).trim()
        if (effective !== clean)
            return
        try {
            const prev = JSON.parse(root._lastLiveRegenSignature)
            const nextVal = Wallpapers.effectiveWallpaperPath ?? ""
            if (prev && typeof prev === "object" && prev.themingWallpaperPath !== nextVal) {
                prev.themingWallpaperPath = nextVal
                root._lastLiveRegenSignature = JSON.stringify(prev)
            }
        } catch (_e) {}
    }

    Connections {
        target: Wallpapers
        function onWallpaperThemingHandled(path: string): void {
            root._acknowledgeHandledWallpaperPath(path)
        }
    }

    Connections {
        target: Config
        function onConfigChanged() {
            liveRegenerateDebounce.restart()
        }
        function onReadyChanged() {
            if (!Config.ready) return
            root.normalizeGlobalStyle()
            scheduleRefreshTimer.restart()
            // Prime the signature to current value so the first config write
            // doesn't get treated as a delta-from-empty.  The forced regen on
            // shell startup is still done explicitly by shell.qml via
            // ThemeService.applyCurrentTheme() — no need to do it here too.
            // Standalone settings windows must NEVER run a phantom regen on
            // open: they're observers, not orchestrators.
            root._lastLiveRegenSignature = root.liveRegenSignature
            root._lastPanelFamily = root.panelFamily
        }
    }

    Component.onCompleted: {
        if (Config.ready) {
            root.normalizeGlobalStyle()
            scheduleRefreshTimer.restart()
            // A lazily instantiated singleton may miss Config.onReadyChanged.
            // Prime the same snapshot as that signal, otherwise any later
            // unrelated configChanged event appears to be a full live regen.
            root._lastLiveRegenSignature = root.liveRegenSignature
            root._lastPanelFamily = root.panelFamily
        }
    }

    Timer {
        id: liveRegenerateDebounce
        interval: 260
        repeat: false
        running: false
        onTriggered: root._tryLiveRegenerateFromConfig()
    }

    Timer {
        id: regenCooldownTimer
        interval: root._regenCooldownMs
        repeat: false
        running: false
        onTriggered: {
            if (root._regenPending)
                root.regenerateAutoTheme("cooldown")
        }
    }

    Timer {
        id: setAutoRegenTimer
        interval: 100  // > Config FileView 50ms flush timer
        repeat: false
        running: false
        // Route through regenerateAutoTheme so the signature stays in sync —
        // this prevents the configChanged debounce 260ms later from firing a
        // duplicate switchwall.sh.
        onTriggered: root.regenerateAutoTheme("theme-selection")
    }

    Timer {
        id: bootExternalSyncTimer
        interval: 1200
        repeat: false
        running: false
        onTriggered: {
            if (root._pendingExternalMode.length > 0) {
                const mode = root._pendingExternalMode
                const themeId = root._pendingExternalThemeId
                root._pendingExternalMode = ""
                root._pendingExternalThemeId = ""
                root._runExternalApplyNow(mode, themeId)
            }
        }
    }

    // Theme Scheduling
    readonly property bool scheduleEnabled: Config.options?.appearance?.themeSchedule?.enabled ?? false
    readonly property string scheduleDayStart: Config.options?.appearance?.themeSchedule?.dayStart ?? "06:00"
    readonly property string scheduleNightStart: Config.options?.appearance?.themeSchedule?.nightStart ?? "18:00"
    readonly property string scheduleDayTheme: Config.options?.appearance?.themeSchedule?.dayTheme ?? ""
    readonly property string scheduleNightTheme: Config.options?.appearance?.themeSchedule?.nightTheme ?? ""

    function _scheduleMinutes(value: string, fallback: int): int {
        const parts = String(value ?? "").split(":")
        if (parts.length !== 2)
            return fallback
        const hour = Number(parts[0])
        const minute = Number(parts[1])
        if (!Number.isFinite(hour) || !Number.isFinite(minute)
                || hour < 0 || hour > 23 || minute < 0 || minute > 59)
            return fallback
        return Math.floor(hour) * 60 + Math.floor(minute)
    }

    function isNightTime(): bool {
        const now = new Date()
        const currentMinutes = now.getHours() * 60 + now.getMinutes()
        const dayMinutes = root._scheduleMinutes(root.scheduleDayStart, 6 * 60)
        const nightMinutes = root._scheduleMinutes(root.scheduleNightStart, 18 * 60)

        // Night if before day start or after night start
        return currentMinutes < dayMinutes || currentMinutes >= nightMinutes
    }

    function _nextScheduleDelayMs(): int {
        const now = new Date()
        const nowMs = now.getHours() * 60 * 60 * 1000
            + now.getMinutes() * 60 * 1000
            + now.getSeconds() * 1000
            + now.getMilliseconds()
        const dayMs = root._scheduleMinutes(root.scheduleDayStart, 6 * 60) * 60 * 1000
        const nightMs = root._scheduleMinutes(root.scheduleNightStart, 18 * 60) * 60 * 1000
        const dayLengthMs = 24 * 60 * 60 * 1000

        let dayDelay = dayMs - nowMs
        let nightDelay = nightMs - nowMs
        if (dayDelay <= 0) dayDelay += dayLengthMs
        if (nightDelay <= 0) nightDelay += dayLengthMs
        return Math.max(1000, Math.min(dayDelay, nightDelay))
    }

    function _armScheduleTimer(): void {
        scheduleTimer.stop()
        if (!root.scheduleEnabled)
            return
        scheduleTimer.interval = Math.max(1000, Math.round(root._nextScheduleDelayMs()))
        scheduleTimer.restart()
    }

    function _refreshSchedule(): void {
        scheduleTimer.stop()
        if (!root.scheduleEnabled)
            return
        root.applyScheduledTheme()
        root._armScheduleTimer()
    }

    function applyScheduledTheme(): void {
        if (!scheduleEnabled) return

        const targetTheme = isNightTime() ? root.scheduleNightTheme : root.scheduleDayTheme

        if (targetTheme && targetTheme !== currentTheme) {
            root._log("[ThemeService] Schedule: switching to", targetTheme)
            setTheme(targetTheme, true)
        }
    }

    onScheduleEnabledChanged: scheduleRefreshTimer.restart()
    onScheduleDayStartChanged: scheduleRefreshTimer.restart()
    onScheduleNightStartChanged: scheduleRefreshTimer.restart()
    onScheduleDayThemeChanged: scheduleRefreshTimer.restart()
    onScheduleNightThemeChanged: scheduleRefreshTimer.restart()

    Timer {
        id: scheduleRefreshTimer
        interval: 0
        repeat: false
        running: false
        onTriggered: root._refreshSchedule()
    }

    Timer {
        id: scheduleTimer
        repeat: false
        running: false
        onTriggered: {
            root.applyScheduledTheme()
            root._armScheduleTimer()
        }
    }
}
