pragma Singleton

import qs.modules.common
import qs.modules.common.functions
import qs.services
import qs.services.deferred
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.SystemTray
import Quickshell.Wayland

Singleton {
    id: root

    property bool _xembedProxyStartRequested: false
    property bool _xembedProxyCheckedOnce: false
    property int _xembedProxyWaitRetries: 0

    property bool smartTray: Config.options?.tray?.filterPassive ?? true

    // Apps that don't implement DBus Activate properly (libappindicator issue)
    // These apps need workarounds: gtk-launch or window focus
    // matches: array of substrings to match in tray id/title OR window app_id/title
    // focusOnly: true = only focus, don't minimize (for apps that crash when minimized)
    readonly property var problematicApps: [
        { matches: ["spotify"], launch: "spotify-launcher" },
        { matches: ["discord canary", "canary"], launch: "discord-canary", focusOnly: true, fixedIcon: "discord-canary" },
        { matches: ["discord ptb", "ptb"], launch: "discord-ptb", focusOnly: true, fixedIcon: "discord-ptb" },
        { matches: ["discord", "com.discordapp.discord"], launch: "discord", focusOnly: true, fixedIcon: "discord" },
        { matches: ["vesktop", "Vesktop"], launch: "vesktop" },
        { matches: ["armcord", "ArmCord"], launch: "armcord" },
        { matches: ["slack", "Slack"], launch: "slack" },
        { matches: ["teams", "Teams"], launch: "teams-for-linux" },
        { matches: ["telegram", "Telegram", "org.telegram"], launch: "org.telegram.desktop" },
        { matches: ["signal", "Signal"], launch: "signal-desktop" },
        { matches: ["element", "Element"], launch: "element-desktop" },
        { matches: ["steam", "Steam"], launch: "steam" },
        { matches: ["skype", "Skype"], launch: "skypeforlinux" },
        { matches: ["viber", "Viber"], launch: "viber" },
        { matches: ["zoom", "Zoom"], launch: "zoom" },
        { matches: ["easyeffects", "EasyEffects", "com.github.wwmm.easyeffects"], launch: "easyeffects" },
    ]

    // Check if an item is a problematic app
    function getProblematicAppInfo(item): var {
        if (!item) return null;
        const id = (item.id ?? "").toLowerCase();
        const title = (item.title ?? "").toLowerCase();
        const tooltipTitle = (item.tooltipTitle ?? "").toLowerCase();

        // Console log for debugging
        root._log(`[TrayService] Checking problematic app: ID='${id}' Title='${title}' Tooltip='${tooltipTitle}'`);

        for (const app of problematicApps) {
            for (const pattern of app.matches) {
                const p = pattern.toLowerCase();
                if (id.includes(p) || title.includes(p) || tooltipTitle.includes(p)) {
                    return app;
                }
            }
        }
        return null;
    }

    // Check if a string matches any pattern from an app's matches array
    function matchesApp(str, app): bool {
        if (!str || !app?.matches) return false;
        const s = str.toLowerCase();
        for (const pattern of app.matches) {
            if (s.includes(pattern.toLowerCase())) return true;
        }
        return false;
    }

    // Smart activate: tries to focus existing window or launch app
    // Returns true if handled, false if should fall back to item.activate()
    function smartActivate(item): bool {
        if (!item) return false;
        if (item.isInternalApp === true) {
            if (typeof item.activate === "function")
                item.activate();
            return true;
        }

        const appInfo = getProblematicAppInfo(item);
        if (!appInfo) return false;  // Not a problematic app, use normal activate

        // Try to find and focus existing window using ToplevelManager
        let toplevel = null;
        for (const tl of ToplevelManager.toplevels.values) {
            const appId = (tl.appId ?? "").toLowerCase();
            const tlTitle = (tl.title ?? "").toLowerCase();
            if (matchesApp(appId, appInfo) || matchesApp(tlTitle, appInfo)) {
                toplevel = tl;
                break;
            }
        }

        if (toplevel) {
            toplevel.activate();
            return true;
        }

        // No window found - launch app (use login shell for proper PATH including ~/.local/bin)
        ShellExec.execCmd(appInfo.launch);
        return true;
    }

    // Smart toggle: click to focus existing window or launch app
    // Always focuses/activates, never closes (user expectation for tray click)
    function smartToggle(item): bool {
        if (!item) return false;
        if (item.isInternalApp === true) {
            if (typeof item.activate === "function")
                item.activate();
            return true;
        }

        const id = (item.id ?? "").toLowerCase();
        root._log(`[TrayService] smartToggle called for: ${id}`);
        const appInfo = getProblematicAppInfo(item);

        // Find window using ToplevelManager
        let toplevel = null;
        for (const tl of ToplevelManager.toplevels.values) {
            const appId = (tl.appId ?? "").toLowerCase();
            const tlTitle = (tl.title ?? "").toLowerCase();

            let isMatch = false;
            if (appInfo) {
                isMatch = matchesApp(appId, appInfo) || matchesApp(tlTitle, appInfo);
            } else {
                isMatch = appId.includes(id) || id.includes(appId) ||
                          tlTitle.includes(id) || appId === id;
            }

            if (isMatch) {
                root._log(`[TrayService] Match found for ${id}: ${appId} / ${tlTitle}`);
                toplevel = tl;
                break;
            }
        }

        if (toplevel) {
            toplevel.activate();
            return true;
        }

        // No window found
        if (appInfo) {
            if (appInfo.focusOnly) {
                root._log(`[TrayService] Window not found for ${id}, but focusOnly is true. Falling back to item.activate().`);
                return false; // Fallback to item.activate()
            }

            // For harmless apps (like Spotify usually), try launching to restore
            root._log(`[TrayService] Window not found for ${id}, executing launch: ${appInfo.launch}`);
            ShellExec.execCmd(appInfo.launch);
            return true;
        }

        return false;
    }

    // Filter out invalid items (null or missing id)
    function isValidItem(item) {
        return Boolean(item && String(item.id ?? "").trim().length > 0);
    }

    function _normalizeTrayMatchKey(value): string {
        const raw = String(value ?? "").trim().toLowerCase().replace(/\.desktop$/i, "")
        const stripped = /^chrome[_.-]?status[_.-]?icon/i.test(raw)
            ? raw
            : raw.replace(/^(.+?)(?:[_.-]+status[_.-]?icon[_.-]?\d+)$/i, "$1")
        return stripped.replace(/[^a-z0-9]+/g, "")
    }

    function _isGenericTrayId(idKey): bool {
        if (!idKey)
            return true
        return idKey.startsWith("chromestatusicon")
            || idKey.startsWith("statusicon")
            || idKey.startsWith("sniqt")
            || idKey.startsWith("xembed")
            || idKey.startsWith("statusnotifieritem")
            || idKey.startsWith("ayatana")
            || idKey === "systemtray"
            || idKey === "trayicon"
    }

    function getItemDedupKey(item): string {
        if (!isValidItem(item))
            return ""
        const appInfo = getProblematicAppInfo(item)
        if (appInfo && appInfo.launch)
            return "app:" + String(appInfo.launch).toLowerCase()

        const idKey = _normalizeTrayMatchKey(item.id)
        const titleKey = _normalizeTrayMatchKey(item.title)
        const tooltipKey = _normalizeTrayMatchKey(item.tooltipTitle)
        const rawIcon = String(item.icon ?? "").trim().toLowerCase()
        const iconKey = rawIcon.startsWith("image://") ? "" : rawIcon

        if (!_isGenericTrayId(idKey))
            return "id:" + idKey
        if (titleKey.length > 0)
            return "title:" + titleKey
        if (tooltipKey.length > 0)
            return "tooltip:" + tooltipKey
        if (iconKey.length > 0)
            return "icon:" + iconKey
        return "id:" + (idKey || String(item.id ?? "").trim().toLowerCase())
    }

    function _getItemAliasKeys(item): var {
        if (!isValidItem(item))
            return []
        const keys = []
        const pushUnique = key => {
            if (key.length > 0 && !keys.includes(key))
                keys.push(key)
        }

        const primary = getItemDedupKey(item)
        pushUnique(primary)

        const idKey = _normalizeTrayMatchKey(item.id)
        if (!_isGenericTrayId(idKey) && idKey.length >= 3) {
            pushUnique("id:" + idKey)
            pushUnique("key:" + idKey)
        }

        const titleKey = _normalizeTrayMatchKey(item.title)
        if (titleKey.length >= 3 && !_isGenericTrayId(titleKey)) {
            pushUnique("title:" + titleKey)
            pushUnique("key:" + titleKey)
        }

        const tooltipKey = _normalizeTrayMatchKey(item.tooltipTitle)
        if (tooltipKey.length >= 3 && !_isGenericTrayId(tooltipKey)) {
            pushUnique("tooltip:" + tooltipKey)
            pushUnique("key:" + tooltipKey)
        }

        const rawIcon = String(item.icon ?? "").trim().toLowerCase()
        const iconKey = rawIcon.startsWith("image://") ? "" : rawIcon
        const labelKey = titleKey || tooltipKey
        if (labelKey.length >= 3 && iconKey.length > 0)
            pushUnique("visual:" + labelKey + "|" + iconKey)

        return keys
    }

    function _getItemDedupRank(item): int {
        if (!isValidItem(item))
            return -1
        let rank = 0
        if (item.status !== undefined && item.status !== null && item.status !== Status.Passive)
            rank += 32
        const idKey = _normalizeTrayMatchKey(item.id)
        if (!_isGenericTrayId(idKey))
            rank += 16
        const pinned = Array.isArray(root._pinnedItems)
            ? root._pinnedItems
            : (root._pinnedItems && typeof root._pinnedItems === "object" && typeof root._pinnedItems.length === "number" && root._pinnedItems.objectName === undefined
                ? Array.from(root._pinnedItems) : [])
        if (pinned.includes(item.id))
            rank += 8
        if (item.hasMenu)
            rank += 4
        if (String(item.icon ?? "").trim().length > 0)
            rank += 2
        if (String(item.tooltipTitle || item.title || "").trim().length > 0)
            rank += 1
        return rank
    }

    function _canMergeTrayEntries(existing, candidate): bool {
        if (!existing || !candidate)
            return false
        if (existing.primaryKey === candidate.primaryKey && existing.primaryKey.length > 0)
            return true
        if (existing.isGenericId || candidate.isGenericId)
            return true
        if (existing.idKey === candidate.idKey && existing.idKey.length > 0)
            return true
        if (existing.idKey.length >= 3 && candidate.idKey.length >= 3
                && (existing.idKey.endsWith(candidate.idKey) || candidate.idKey.endsWith(existing.idKey)))
            return true
        if (existing.idKey.length >= 3
                && (existing.idKey === candidate.titleKey || existing.idKey === candidate.tooltipKey))
            return true
        if (candidate.idKey.length >= 3
                && (candidate.idKey === existing.titleKey || candidate.idKey === existing.tooltipKey))
            return true
        return false
    }

    function deduplicateItems(items): var {
        if (!items || typeof items.length !== "number")
            return []
        const result = []
        const seenByKey = {}

        for (let i = 0; i < items.length; i++) {
            const item = items[i]
            if (!isValidItem(item))
                continue

            const aliasKeys = _getItemAliasKeys(item)
            if (aliasKeys.length === 0)
                continue

            const idKey = _normalizeTrayMatchKey(item.id)
            const candidateMeta = {
                primaryKey: getItemDedupKey(item),
                idKey: idKey,
                isGenericId: _isGenericTrayId(idKey),
                titleKey: _normalizeTrayMatchKey(item.title),
                tooltipKey: _normalizeTrayMatchKey(item.tooltipTitle)
            }

            let existing = null
            for (let k = 0; k < aliasKeys.length; k++) {
                const found = seenByKey[aliasKeys[k]]
                if (found !== undefined && _canMergeTrayEntries(found, candidateMeta)) {
                    existing = found
                    break
                }
            }

            const candidateRank = _getItemDedupRank(item)
            if (!existing) {
                const entry = {
                    index: result.length,
                    rank: candidateRank,
                    item: item,
                    primaryKey: candidateMeta.primaryKey,
                    idKey: candidateMeta.idKey,
                    isGenericId: candidateMeta.isGenericId,
                    titleKey: candidateMeta.titleKey,
                    tooltipKey: candidateMeta.tooltipKey
                }
                result.push(item)
                for (let k = 0; k < aliasKeys.length; k++) {
                    if (seenByKey[aliasKeys[k]] === undefined)
                        seenByKey[aliasKeys[k]] = entry
                }
                continue
            }

            if (candidateRank >= existing.rank) {
                existing.item = item
                existing.rank = candidateRank
                result[existing.index] = item
                if (!candidateMeta.isGenericId) {
                    existing.idKey = candidateMeta.idKey
                    existing.isGenericId = false
                    existing.primaryKey = candidateMeta.primaryKey
                }
                if (candidateMeta.titleKey.length > 0)
                    existing.titleKey = candidateMeta.titleKey
                if (candidateMeta.tooltipKey.length > 0)
                    existing.tooltipKey = candidateMeta.tooltipKey
            }
            for (let k = 0; k < aliasKeys.length; k++) {
                if (seenByKey[aliasKeys[k]] === undefined || seenByKey[aliasKeys[k]] === existing)
                    seenByKey[aliasKeys[k]] = existing
            }
        }

        return result
    }

    function isAutostartTrayItem(item): bool {
        if (!item)
            return false
        const itemKeys = [
            _normalizeTrayMatchKey(item.id),
            _normalizeTrayMatchKey(item.title)
        ].filter(k => k.length >= 3)
        if (itemKeys.length === 0)
            return false

        const managed = Autostart.entries ?? []
        for (let i = 0; i < managed.length; i++) {
            const e = managed[i]
            if (!e || !e.enabled)
                continue
            const rawTarget = e.type === "app"
                ? String(e.desktopId ?? "")
                : String(e.command ?? "").trim().split(/\s+/)[0]
            const targetKey = _normalizeTrayMatchKey(rawTarget.split("/").pop())
            if (targetKey.length < 3)
                continue
            if (itemKeys.some(ik => ik === targetKey || ik.endsWith(targetKey) || targetKey.endsWith(ik)))
                return true
        }
        return false
    }

    property var _pinnedItems: {
        const value = Config.options?.bar?.tray?.pinnedItems ?? Config.options?.tray?.pinnedItems
        return Array.isArray(value)
            ? value
            : (value && typeof value === "object" && typeof value.length === "number" && value.objectName === undefined
                ? Array.from(value) : [])
    }
    // Stable descriptor objects keep ScriptModel/Repeater identity across
    // sibling internal-app tray visibility transitions (preventing menu/hover resets).
    readonly property var _nexusTrayItem: ({
        isInternalApp: true,
        id: "alis-nexus",
        appKey: "nexus",
        title: "Alis Nexus",
        tooltipTitle: "Alis Nexus",
        tooltipDescription: "",
        getTooltipDescription: () => {
            const s = AlisIntergration.nexus
            if (!s) return ""
            return s.isOpen
                ? (s.overlayMode ? Translation.tr("Overlay Mode") : Translation.tr("Window Mode"))
                : Translation.tr("Running in background")
        },
        icon: Quickshell.shellPath("assets/icons/alis-nexus.svg"),
        status: Status.Active,
        hasMenu: true,
        menu: null,
        buildMenuItems: () => {
            const s = AlisIntergration.nexus
            if (!s) return []
            const openNow = Boolean(s.isOpen)
            const overlayNow = Boolean(s.overlayMode)
            return [
                { label: openNow ? Translation.tr("Hide to Tray") : Translation.tr("Open Nexus"), icon: openNow ? "visibility_off" : "hub", action: () => (!s.isOpen && s.runningInBackground ? s.openWindow() : s.toggle()) },
                { label: Translation.tr("Overlay Mode"), icon: "layers", checked: openNow && overlayNow, action: () => { if (typeof s.setOverlayMode === "function") s.setOverlayMode(true); s.openOverlay() } },
                { label: Translation.tr("Window Mode"), icon: "open_in_new", checked: openNow && !overlayNow, action: () => s.openWindow() },
                { label: Translation.tr("Today's Journal"), icon: "today", action: () => { s.open(); if (typeof s.openDailyNote === "function") s.openDailyNote() } },
                { isSeparator: true },
                { label: Translation.tr("Quit & Free RAM"), icon: "power_settings_new", destructive: true, action: () => { if (typeof s.quit === "function") s.quit(); else s.close() } }
            ]
        },
        activate: () => { const s = AlisIntergration.nexus; if (!s) return; if (!s.isOpen && s.runningInBackground) s.openWindow(); else s.toggle() },
        secondaryActivate: () => { if (typeof AlisIntergration.nexus?.toggleOverlayMode === "function") AlisIntergration.nexus.toggleOverlayMode() }
    })

    readonly property var _spacedRepetitionTrayItem: ({
        isInternalApp: true,
        id: "alis-spaced-repetition",
        appKey: "spaced_repetition",
        title: "Alis Spaced Repetition",
        tooltipTitle: "Alis Spaced Repetition",
        tooltipDescription: "",
        getTooltipDescription: () => {
            const s = AlisIntergration.spacedRepetition
            if (!s) return ""
            const due = Number(s.dueCount ?? 0)
            if (due > 0) return Translation.tr("%1 due cards").arg(due)
            return s.isOpen
                ? (s.overlayMode ? Translation.tr("Overlay Mode") : Translation.tr("Window Mode"))
                : Translation.tr("Running in background")
        },
        icon: Quickshell.shellPath("assets/icons/alis-spaced-repetition.svg"),
        status: Status.Active,
        hasMenu: true,
        menu: null,
        buildMenuItems: () => {
            const s = AlisIntergration.spacedRepetition
            if (!s) return []
            const openNow = Boolean(s.isOpen)
            const overlayNow = Boolean(s.overlayMode)
            return [
                { label: openNow ? Translation.tr("Hide to Tray") : Translation.tr("Open Spaced Repetition"), icon: openNow ? "visibility_off" : "school", action: () => s.toggle() },
                { label: Translation.tr("Overlay Mode"), icon: "layers", checked: openNow && overlayNow, action: () => { if (typeof s.setOverlayMode === "function") s.setOverlayMode(true); s.openOverlay() } },
                { label: Translation.tr("Window Mode"), icon: "open_in_new", checked: openNow && !overlayNow, action: () => s.openWindow() },
                { isSeparator: true },
                { label: Translation.tr("Quit & Free RAM"), icon: "power_settings_new", destructive: true, action: () => s.quit() }
            ]
        },
        activate: () => { if (AlisIntergration.spacedRepetition) AlisIntergration.spacedRepetition.toggle() },
        secondaryActivate: () => { if (AlisIntergration.spacedRepetition) AlisIntergration.spacedRepetition.toggleOverlayMode() }
    })

    readonly property var _localMusicTrayItem: ({
        isInternalApp: true,
        id: "alis-local-music",
        appKey: "local_music",
        title: "Alis Local Music",
        tooltipTitle: "Alis Local Music",
        tooltipDescription: "",
        getTooltipDescription: () => {
            const s = AlisIntergration.localMusic
            if (!s) return ""
            const playing = Boolean(s.playing)
            const trackTitle = String(s.currentTitle ?? "").trim()
            const trackArtist = String(s.currentArtist ?? "").trim()
            if (trackTitle.length > 0) {
                const line = trackArtist.length > 0 ? (trackTitle + " — " + trackArtist) : trackTitle
                return (playing ? Translation.tr("Playing: ") : Translation.tr("Paused: ")) + line
            }
            return s.isOpen
                ? (s.overlayMode ? Translation.tr("Overlay Mode") : Translation.tr("Window Mode"))
                : Translation.tr("Running in background")
        },
        icon: Quickshell.shellPath("assets/icons/alis-local-music.svg"),
        status: Status.Active,
        hasMenu: true,
        menu: null,
        buildMenuItems: () => {
            const s = AlisIntergration.localMusic
            if (!s) return []
            const openNow = Boolean(s.isOpen)
            const overlayNow = Boolean(s.overlayMode)
            const playing = Boolean(s.playing)
            const entries = []
            if (Boolean(s.hasCurrentTrack) || playing) {
                entries.push(
                    { label: playing ? Translation.tr("Pause") : Translation.tr("Play"), icon: playing ? "pause" : "play_arrow", action: () => s.togglePlaying() },
                    { label: Translation.tr("Previous Track"), icon: "skip_previous", action: () => s.previous() },
                    { label: Translation.tr("Next Track"), icon: "skip_next", action: () => s.next() },
                    { isSeparator: true }
                )
            }
            entries.push(
                { label: openNow ? Translation.tr("Hide to Tray") : Translation.tr("Open Local Music"), icon: openNow ? "visibility_off" : "library_music", action: () => s.toggle() },
                { label: Translation.tr("Overlay Mode"), icon: "layers", checked: openNow && overlayNow, action: () => { if (typeof s.setOverlayMode === "function") s.setOverlayMode(true); s.openOverlay() } },
                { label: Translation.tr("Window Mode"), icon: "open_in_new", checked: openNow && !overlayNow, action: () => s.openWindow() },
                { isSeparator: true },
                { label: Translation.tr("Quit, Stop & Free RAM"), icon: "power_settings_new", destructive: true, action: () => s.quit() }
            )
            return entries
        },
        activate: () => { if (AlisIntergration.localMusic) AlisIntergration.localMusic.toggle() },
        secondaryActivate: () => { if (AlisIntergration.localMusic) AlisIntergration.localMusic.togglePlaying() }
    })

    readonly property var _exercisesTrackerTrayItem: ({
        isInternalApp: true,
        id: "alis-exercises-tracker",
        appKey: "exercises_tracker",
        title: "Alis Exercises Tracker",
        tooltipTitle: "Alis Exercises Tracker",
        tooltipDescription: "",
        getTooltipDescription: () => {
            const s = AlisIntergration.exercisesTracker
            if (!s) return ""
            if (Boolean(s.restRunning)) {
                const sec = Math.max(0, Math.round(Number(s.restRemainingSec ?? 0)))
                const label = Math.floor(sec / 60) + ":" + ((sec % 60) < 10 ? ("0" + (sec % 60)) : String(sec % 60))
                return Translation.tr("Rest timer: %1").arg(label)
            }
            return s.isOpen
                ? (s.overlayMode ? Translation.tr("Overlay Mode") : Translation.tr("Window Mode"))
                : Translation.tr("Running in background")
        },
        icon: Quickshell.shellPath("assets/icons/alis-exercises-tracker.svg"),
        status: Status.Active,
        hasMenu: true,
        menu: null,
        buildMenuItems: () => {
            const s = AlisIntergration.exercisesTracker
            if (!s) return []
            const openNow = Boolean(s.isOpen)
            const overlayNow = Boolean(s.overlayMode)
            return [
                { label: openNow ? Translation.tr("Hide to Tray") : Translation.tr("Open Exercises Tracker"), icon: openNow ? "visibility_off" : "fitness_center", action: () => s.toggle() },
                { label: Translation.tr("Overlay Mode"), icon: "layers", checked: openNow && overlayNow, action: () => { if (typeof s.setOverlayMode === "function") s.setOverlayMode(true); s.openOverlay() } },
                { label: Translation.tr("Window Mode"), icon: "open_in_new", checked: openNow && !overlayNow, action: () => s.openWindow() },
                { isSeparator: true },
                { label: Translation.tr("Quit & Free RAM"), icon: "power_settings_new", destructive: true, action: () => s.quit() }
            ]
        },
        activate: () => { if (AlisIntergration.exercisesTracker) AlisIntergration.exercisesTracker.toggle() },
        secondaryActivate: () => { if (AlisIntergration.exercisesTracker) AlisIntergration.exercisesTracker.toggleOverlayMode() }
    })

    readonly property var _plannerTrayItem: ({
        isInternalApp: true,
        id: "alis-planner",
        appKey: "planner",
        title: "Alis Planner",
        tooltipTitle: "Alis Planner",
        tooltipDescription: "",
        getTooltipDescription: () => {
            const s = AlisIntergration.planner
            if (!s) return ""
            const count = Number(s.todayEventCount ?? 0)
            const modeText = s.isOpen
                ? (s.overlayMode ? Translation.tr("Overlay Mode") : Translation.tr("Window Mode"))
                : Translation.tr("Running in background")
            if (count > 0)
                return Translation.tr("%1 today • %2").arg(count).arg(modeText)
            return modeText
        },
        icon: Quickshell.shellPath("assets/icons/alis-planner.svg"),
        status: Status.Active,
        hasMenu: true,
        menu: null,
        buildMenuItems: () => {
            const s = AlisIntergration.planner
            if (!s) return []
            const openNow = Boolean(s.isOpen)
            const overlayNow = Boolean(s.overlayMode)
            const viewMode = String(s.activeViewMode ?? "week")
            return [
                { label: openNow ? Translation.tr("Hide to Tray") : Translation.tr("Open Planner"), icon: openNow ? "visibility_off" : "calendar_month", action: () => s.toggle() },
                { label: Translation.tr("Weekly View"), icon: "view_week", checked: viewMode === "week", action: () => s.openWeek() },
                { label: Translation.tr("Yearly View"), icon: "calendar_view_month", checked: viewMode === "year", action: () => s.openYear() },
                { isSeparator: true },
                { label: Translation.tr("Overlay Mode"), icon: "layers", checked: openNow && overlayNow, action: () => { if (typeof s.setOverlayMode === "function") s.setOverlayMode(true); s.openOverlay() } },
                { label: Translation.tr("Window Mode"), icon: "open_in_new", checked: openNow && !overlayNow, action: () => s.openWindow() },
                { label: Translation.tr("Sync Calendars"), icon: "sync", action: () => { if (typeof CalendarSync !== "undefined" && CalendarSync) CalendarSync.syncAll() } },
                { isSeparator: true },
                { label: Translation.tr("Quit & Free RAM"), icon: "power_settings_new", destructive: true, action: () => s.quit() }
            ]
        },
        activate: () => { if (AlisIntergration.planner) AlisIntergration.planner.toggle() },
        secondaryActivate: () => { if (AlisIntergration.planner) AlisIntergration.planner.toggleOverlayMode() }
    })

    readonly property var _tailscaleTrayItem: ({
        isInternalApp: true,
        id: "alis-tailscale",
        appKey: "tailscale",
        title: "Tailscale",
        tooltipTitle: "Tailscale",
        tooltipDescription: "",
        preferCustomPopupOnClick: true,
        getCustomPopupUrl: () => {
            const p = AlisIntergration.tailscaleTrayPopupSource()
            if (!p) return ""
            return (p.startsWith("file://") || p.startsWith("qs:")) ? p : ("file://" + p)
        },
        getTooltipDescription: () => {
            const s = AlisIntergration.tailscale
            if (!s) return ""
            if (!s.installed) return Translation.tr("CLI not installed")
            if (s.needsLogin) return Translation.tr("Sign in required")
            if (!s.running) return Translation.tr("Disconnected")
            const ip = String(s.status?.selfIp ?? "")
            const exitName = s.hasActiveExitNode ? String(s.activeExitNodeLabel ?? "") : ""
            if (exitName.length > 0)
                return Translation.tr("Exit: %1").arg(exitName)
            return ip.length > 0 ? ip : Translation.tr("Connected")
        },
        icon: Quickshell.shellPath("assets/icons/alis-tailscale.svg"),
        status: Status.Active,
        hasMenu: true,
        menu: null,
        buildMenuItems: () => {
            const s = AlisIntergration.tailscale
            if (!s) return []
            const items = []
            if (s.installed) {
                items.push({
                    label: s.needsLogin
                        ? Translation.tr("Sign in to Tailscale")
                        : (s.running ? Translation.tr("Disconnect") : Translation.tr("Connect")),
                    icon: s.needsLogin ? "login" : "power_settings_new",
                    action: () => s.toggleRunning()
                })
                if (s.running && String(s.status?.selfIp ?? "").length > 0) {
                    items.push({
                        label: Translation.tr("Copy IP (%1)").arg(s.status.selfIp),
                        icon: "content_copy",
                        action: () => s.copyText(s.status.selfIp, "IP")
                    })
                }
                if (s.running && s.hasActiveExitNode) {
                    items.push({
                        label: Translation.tr("Use Direct Connection"),
                        icon: "public_off",
                        action: () => s.clearExitNode()
                    })
                }
                items.push(
                    { label: Translation.tr("Refresh"), icon: "refresh", action: () => s.refresh(true) },
                    { label: Translation.tr("Admin Console"), icon: "open_in_new", action: () => s.openAdmin() }
                )
            } else {
                items.push({
                    label: Translation.tr("Tailscale CLI not installed"),
                    icon: "download",
                    action: () => {}
                })
            }
            return items
        },
        activate: () => { if (AlisIntergration.tailscale) AlisIntergration.tailscale.refresh(true) },
        secondaryActivate: () => { if (AlisIntergration.tailscale) AlisIntergration.tailscale.refresh(true) }
    })

    readonly property var internalAppItems: {
        const list = []
        if (typeof AlisIntergration === "undefined" || !AlisIntergration)
            return list

        const nx = AlisIntergration.nexus
        if (AlisIntergration.nexusEnabled && nx && Boolean(nx.trayVisible))
            list.push(root._nexusTrayItem)

        const sr = AlisIntergration.spacedRepetition
        if (AlisIntergration.spacedRepetitionEnabled && sr && Boolean(sr.trayVisible))
            list.push(root._spacedRepetitionTrayItem)

        const lm = AlisIntergration.localMusic
        if (AlisIntergration.localMusicEnabled && lm && Boolean(lm.trayVisible))
            list.push(root._localMusicTrayItem)

        const et = AlisIntergration.exercisesTracker
        if (AlisIntergration.exercisesTrackerEnabled && et && Boolean(et.trayVisible))
            list.push(root._exercisesTrackerTrayItem)

        const pl = AlisIntergration.planner
        if (AlisIntergration.plannerEnabled && pl && Boolean(pl.trayVisible))
            list.push(root._plannerTrayItem)

        const ts = AlisIntergration.tailscale
        if (AlisIntergration.tailscaleEnabled && ts && Boolean(ts.trayVisible))
            list.push(root._tailscaleTrayItem)

        return list
    }

    readonly property var uniqueItems: {
        try {
            const sysVals = (typeof SystemTray !== "undefined" && SystemTray && SystemTray.items)
                ? SystemTray.items.values
                : null
            const base = sysVals ? Array.from(sysVals) : []
            const extra = (typeof root !== "undefined" && root && Array.isArray(root.internalAppItems))
                ? root.internalAppItems
                : []
            const deduped = deduplicateItems(base.concat(extra))
            return Array.isArray(deduped) ? deduped : []
        } catch (_err) {
            return []
        }
    }
    property var itemsInUserList: Array.isArray(root.uniqueItems)
        ? root.uniqueItems.filter(i => isValidItem(i) && _pinnedItems.includes(i.id))
        : []
    property var itemsNotInUserList: Array.isArray(root.uniqueItems)
        ? root.uniqueItems.filter(i =>
            isValidItem(i) && !_pinnedItems.includes(i.id)
            && (!smartTray || i.status !== Status.Passive || isAutostartTrayItem(i)))
        : []

    property bool invertPins: Config.options?.bar?.tray?.invertPinnedItems ?? Config.options?.tray?.invertPinnedItems ?? true
    property var pinnedItems: invertPins ? itemsNotInUserList : itemsInUserList
    property var unpinnedItems: invertPins ? itemsInUserList : itemsNotInUserList

    function getSafeIcon(item): string {
        if (!item) return "";
        const app = getProblematicAppInfo(item);
        if (app && app.fixedIcon) return Quickshell.iconPath(app.fixedIcon, "application-x-executable");
        const rawIcon = String(item.icon ?? "");
        if (rawIcon.length > 0) {
            if (rawIcon.startsWith("image://") || rawIcon.startsWith("file://") || rawIcon.startsWith("qrc:"))
                return rawIcon;
            if (rawIcon.startsWith("/"))
                return "file://" + rawIcon;
            const themed = Quickshell.iconPath(rawIcon, true);
            if (themed.length > 0)
                return themed;
        }
        const fallbackKey = String(item.id || item.title || item.tooltipTitle || "");
        if (fallbackKey.length > 0)
            return AppSearch.getIconSource(fallbackKey, "application-x-executable");
        return Quickshell.iconPath("application-x-executable", true);
    }

    function getTooltipForItem(item) {
        if (!item) return "";
        const tooltipTitle = item.tooltipTitle ?? "";
        const title = item.title ?? "";
        const id = item.id ?? "";
        const tooltipDescription = (typeof item.getTooltipDescription === "function")
            ? String(item.getTooltipDescription() ?? "")
            : (item.tooltipDescription ?? "");

        var result = tooltipTitle.length > 0 ? tooltipTitle
                : (title.length > 0 ? title : id);
        if (tooltipDescription.length > 0) result += " • " + tooltipDescription;
        if (Config.options?.tray?.showItemId) result += "\n[" + id + "]";
        return result;
    }

    // Pinning
    function pin(itemId) {
        if (!itemId) return;
        const pins = root._pinnedItems.slice();
        if (pins.includes(itemId)) return;
        pins.push(itemId);
        Config.setNestedValue("tray.pinnedItems", pins);
    }
    function unpin(itemId) {
        if (!itemId) return;
        const pins = root._pinnedItems.slice();
        Config.setNestedValue("tray.pinnedItems", pins.filter(id => id !== itemId));
    }
    function togglePin(itemId) {
        if (!itemId) return;
        const pins = root._pinnedItems;
        if (pins.includes(itemId)) {
            unpin(itemId)
        } else {
            pin(itemId)
        }
    }

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(...args);
    }

    function requestXembedProxyIfNeeded(): void {
        if (!CompositorService.isNiri || !Config.ready)
            return;
        root.ensureXembedSniProxy();
    }

    function ensureXembedSniProxy(): void {
        if (!CompositorService.isNiri)
            return;
        if (root._xembedProxyStartRequested)
            return;
        root._xembedProxyStartRequested = true;
        root._xembedProxyWaitRetries = 0;
        xembedProxyDelayedStartTimer.interval = 1500;
        xembedProxyDelayedStartTimer.restart();
    }

    Timer {
        id: xembedProxyDelayedStartTimer
        // Wait for org.kde.StatusNotifierWatcher + already-running SNI daemons
        // (e.g. dual-mode SNI clients) to re-register over D-Bus on shell restart before
        // xembedsniproxy claims X11 _NET_SYSTEM_TRAY_S0, preventing dual-mode
        // apps from spawning fallback XEmbed dock windows under xwayland-satellite.
        interval: 1500
        repeat: false
        onTriggered: {
            xembedProxyCheckProc.running = false;
            xembedProxyCheckProc.running = true;
        }
    }

    Process {
        id: xembedProxyCheckProc
        property bool startObserved: false
        command: [
            "/usr/bin/bash",
            "-c",
            "pgrep -x xembedsniproxy >/dev/null 2>&1 && exit 0; if command -v busctl >/dev/null 2>&1 && ! busctl --user status org.kde.StatusNotifierWatcher >/dev/null 2>&1; then exit 2; fi; exit 1"
        ]

        onRunningChanged: {
            if (xembedProxyCheckProc.running) {
                xembedProxyCheckProc.startObserved = false;
                return;
            }
            if (xembedProxyCheckProc.startObserved)
                return;

            root._xembedProxyCheckedOnce = true;
            root._log("[xembedsniproxy] readiness check could not start; attempting proxy launch")
            xembedProxyStartProc.running = false;
            xembedProxyStartProc.running = true;
        }

        onStarted: xembedProxyCheckProc.startObserved = true

        onExited: (exitCode, exitStatus) => {
            root._xembedProxyCheckedOnce = true;
            if (exitCode === 0)
                return;
            if (exitCode === 2 && root._xembedProxyWaitRetries < 8) {
                root._xembedProxyWaitRetries += 1;
                xembedProxyDelayedStartTimer.interval = 500;
                xembedProxyDelayedStartTimer.restart();
                return;
            }
            xembedProxyStartProc.running = false;
            xembedProxyStartProc.running = true;
        }
    }

    Process {
        id: xembedProxyStartProc
        property bool startObserved: false
        stdout: SplitParser {
            onRead: (line) => root._log("[xembedsniproxy]", line)
        }
        stderr: SplitParser {
            onRead: (line) => root._log("[xembedsniproxy]", line)
        }
        command: [
            "/usr/bin/systemd-run",
            "--user",
            "--quiet",
            "--unit=alis-xembedsniproxy",
            "--collect",
            "--service-type=exec",
            "--property=BindsTo=alis.service",
            "--property=After=alis.service",
            "--property=Restart=on-failure",
            "--property=RestartSec=1s",
            "--setenv=QT_NO_XDG_DESKTOP_PORTAL=1",
            "--setenv=QT_QPA_PLATFORM=xcb",
            "/usr/bin/xembedsniproxy"
        ]

        onRunningChanged: {
            if (xembedProxyStartProc.running) {
                xembedProxyStartProc.startObserved = false;
                return;
            }
            if (xembedProxyStartProc.startObserved)
                return;

            root._xembedProxyStartRequested = false;
            root._log("[xembedsniproxy] systemd-run could not start")
        }

        onStarted: xembedProxyStartProc.startObserved = true

        onExited: (exitCode, exitStatus) => {
            root._log("[xembedsniproxy] exited", exitCode, exitStatus)
            if (exitCode !== 0)
                root._xembedProxyStartRequested = false;
        }
    }

    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready) {
                // Core behavior: start on Niri, but defer via timer to keep startup smooth.
                root.requestXembedProxyIfNeeded();
            }
        }
    }

    Connections {
        target: CompositorService
        function onIsNiriChanged() {
            root.requestXembedProxyIfNeeded();
        }
    }

    Component.onCompleted: {
        if (Config.ready)
            root.requestXembedProxyIfNeeded();
    }

}
