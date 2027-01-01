pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.modules.common.functions
import qs.services
import qs.services.deferred
import "../modules/abyss/looks/AbyssLayout.js" as AbyssLayout
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io

/**
 * GlobalActions — Modular action registry for keyboard-driven workflows.
 *
 * Provides a unified, categorized catalog of shell actions that can be:
 * - Searched via the overview launcher (action prefix)
 * - Invoked via IPC: `alis globalActions run <actionId> [args]`
 * - Extended by users via scripts in ~/.config/illogical-impulse/actions/
 *
 * Architecture:
 *   Built-in providers (system, appearance, tools, settings) are defined as
 *   JS arrays inside this singleton. User scripts are loaded from disk.
 *   `allActions` is the merged, sorted list consumed by LauncherSearch and SearchWidget.
 *
 * Each action object: { id, name, description, icon, category, keywords[], execute(args) }
 */
Singleton {
    id: root

    // ── Public API ──────────────────────────────────────────────────────
    readonly property var allActions: _rebuildActions()

    function runLauncher(args): void {
        Quickshell.execDetached([Quickshell.shellPath("scripts/alis")].concat(args ?? []))
    }

    function fuzzyQuery(query: string): list<var> {
        if (!query || query.trim() === "") return allActions
        const q = query.toLowerCase().trim()
        let words = null
        const scored = allActions.map(action => {
            let score = 0
            const name = (action.name ?? "").toLowerCase()
            const desc = (action.description ?? "").toLowerCase()
            const id = (action.id ?? "").toLowerCase()
            const kw = (action.keywords ?? []).join(" ").toLowerCase()
            // Exact id match
            if (id === q) score += 100
            // Starts with
            if (name.startsWith(q)) score += 60
            if (id.startsWith(q)) score += 50
            // Contains
            if (name.includes(q)) score += 30
            if (desc.includes(q)) score += 15
            if (id.includes(q)) score += 20
            if (kw.includes(q)) score += 10
            // Per-word matching for multi-word queries
            // Every action scores the same query. Keep the original first-use
            // read order and allocate nothing when the catalog is empty.
            if (words === null) words = q.split(/\s+/)
            if (words.length > 1) {
                const combined = `${name} ${desc} ${id} ${kw}`
                const matchCount = words.filter(w => combined.includes(w)).length
                score += matchCount * 8
            }
            return { action, score }
        }).filter(item => item.score > 0)
        scored.sort((a, b) => b.score - a.score)
        return scored.map(item => item.action)
    }

    function runById(actionId: string, args: string): bool {
        const resolvedId = actionId === "wallpaper-coverflow" ? "change-wallpaper" : actionId
        const action = allActions.find(a => a.id === resolvedId)
        if (action) {
            action.execute(args ?? "")
            return true
        }
        return false
    }

    function listByCategory(category: string): list<var> {
        if (!category || category === "all") return allActions
        return allActions.filter(a => a.category === category)
    }

    readonly property list<string> categories: [
        "system", "appearance", "tools", "settings", "media", "setup", "custom"
    ]

    // ── IPC ─────────────────────────────────────────────────────────────
    IpcHandler {
        target: "globalActions"

        function run(actionId: string): string {
            if (root.runById(actionId, ""))
                return "ok"
            return "error: action not found: " + actionId
        }

        function runWithArgs(actionId: string, args: string): string {
            if (root.runById(actionId, args ?? ""))
                return "ok"
            return "error: action not found: " + actionId
        }

        function list(category: string): string {
            const actions = root.listByCategory(category ?? "all")
            return actions.map(a => `${a.id}\t${a.category}\t${a.name}`).join("\n")
        }

        function search(query: string): string {
            const results = root.fuzzyQuery(query ?? "")
            return results.map(a => `${a.id}\t${a.category}\t${a.name}`).join("\n")
        }

        function open(): void {
            root.runLauncher(["overview", "actionOpen"])
        }
    }

    // ── Built-in Providers ──────────────────────────────────────────────

    // SYSTEM: WiFi, Bluetooth, Night Light, Game Mode, DND, Lock, Session
    readonly property var _systemActions: [
        {
            id: "toggle-wifi",
            name: Translation.tr("Toggle WiFi"),
            description: Translation.tr("Enable or disable WiFi"),
            icon: "wifi",
            category: "system",
            keywords: ["network", "wireless", "internet", "wifi"],
            execute: () => { Network.toggleWifi() }
        },
        {
            id: "toggle-bluetooth",
            name: Translation.tr("Toggle Bluetooth"),
            description: Translation.tr("Open Bluetooth manager"),
            icon: "bluetooth",
            category: "system",
            keywords: ["bt", "wireless", "devices"],
            execute: () => {
                AppLauncher.launch("bluetooth")
            }
        },
        {
            id: "toggle-nightlight",
            name: Translation.tr("Toggle Night Light"),
            description: Translation.tr("Toggle blue light filter"),
            icon: "nightlight",
            category: "system",
            keywords: ["night", "light", "blue", "filter", "hyprsunset", "redshift"],
            execute: () => { Hyprsunset.toggle() }
        },
        {
            id: "toggle-gamemode",
            name: Translation.tr("Toggle Game Mode"),
            description: Translation.tr("Enable or disable game mode"),
            icon: "sports_esports",
            category: "system",
            keywords: ["game", "performance", "fps"],
            execute: () => { GameMode.toggle() }
        },
        {
            id: "toggle-dnd",
            name: Translation.tr("Toggle Do Not Disturb"),
            description: Translation.tr("Silence notifications"),
            icon: "do_not_disturb_on",
            category: "system",
            keywords: ["dnd", "silent", "notifications", "quiet", "mute"],
            execute: () => { Notifications.toggleSilent() }
        },
        {
            id: "lock-screen",
            name: Translation.tr("Lock Screen"),
            description: Translation.tr("Lock the screen"),
            icon: "lock",
            category: "system",
            keywords: ["lock", "security", "screen"],
            execute: () => {
                root.runLauncher(["lock", "activate"])
            }
        },
        {
            id: "open-session",
            name: Translation.tr("Session Menu"),
            description: Translation.tr("Power off, reboot, logout, suspend"),
            icon: "power_settings_new",
            category: "system",
            keywords: ["power", "shutdown", "reboot", "logout", "suspend", "session"],
            execute: () => {
                root.runLauncher(["session", "open"])
            }
        },
        {
            id: "open-settings",
            name: Translation.tr("Open Settings"),
            description: Translation.tr("Open the shell settings panel"),
            icon: "settings",
            category: "system",
            keywords: ["settings", "config", "preferences", "configure"],
            execute: () => { GlobalStates.settingsOverlayOpen = true }
        },
        {
            id: "toggle-dashboard",
            name: Translation.tr("Dashboard"),
            description: Translation.tr("Open the welcome hub: clock, notifications, media, to-do and more"),
            icon: "space_dashboard",
            category: "system",
            keywords: ["dashboard", "hub", "home", "welcome", "widgets", "overview"],
            execute: () => { GlobalStates.dashboardOpen = !GlobalStates.dashboardOpen }
        },
        {
            id: "open-network-settings",
            name: Translation.tr("Network Settings"),
            description: Translation.tr("Open network connection manager"),
            icon: "lan",
            category: "system",
            keywords: ["network", "wifi", "ethernet", "connection", "nm"],
            execute: () => {
                AppLauncher.launchNetworkSettings(Network.ethernet)
            }
        },
        {
            id: "open-volume-mixer",
            name: Translation.tr("Volume Mixer"),
            description: Translation.tr("Open the system volume mixer"),
            icon: "tune",
            category: "system",
            keywords: ["audio", "sound", "volume", "mixer", "pavucontrol"],
            execute: () => {
                AppLauncher.launch("volumeMixer")
            }
        },
        {
            id: "open-task-manager",
            name: Translation.tr("Task Manager"),
            description: Translation.tr("Open system monitor"),
            icon: "monitoring",
            category: "system",
            keywords: ["task", "process", "monitor", "cpu", "ram", "htop"],
            execute: () => {
                AppLauncher.launch("taskManager")
            }
        },
    ]

    // APPEARANCE: Theme, Dark/Light, Wallpaper, Accent Color, Style
    readonly property var _appearanceActions: [
        {
            id: "dark-mode",
            name: Translation.tr("Switch to Dark Mode"),
            description: Translation.tr("Apply dark color scheme"),
            icon: "dark_mode",
            category: "appearance",
            keywords: ["dark", "theme", "night", "mode"],
            execute: () => MaterialThemeLoader.setDarkMode(true)
        },
        {
            id: "light-mode",
            name: Translation.tr("Switch to Light Mode"),
            description: Translation.tr("Apply light color scheme"),
            icon: "light_mode",
            category: "appearance",
            keywords: ["light", "theme", "day", "mode"],
            execute: () => MaterialThemeLoader.setDarkMode(false)
        },
        {
            id: "accent-color",
            name: Translation.tr("Change Accent Color"),
            description: Translation.tr("Set a custom accent color (pass hex code as argument)"),
            icon: "palette",
            category: "appearance",
            keywords: ["accent", "color", "tint", "hue"],
            execute: args => {
                Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--noswitch", "--color", ...(args !== '' ? [`${args}`] : [])])
            }
        },
        {
            id: "change-wallpaper",
            name: Translation.tr("Change Wallpaper"),
            description: Translation.tr("Open the wallpaper selector"),
            icon: "wallpaper",
            category: "appearance",
            keywords: ["wallpaper", "background", "wall", "image", "carousel"],
            execute: () => {
                root.runLauncher(["wallpaperSelector", "open"])
            }
        },
        {
            id: "random-wallpaper",
            name: Translation.tr("Random Wallpaper"),
            description: Translation.tr("Apply a random wallpaper from the current wallpaper folder"),
            icon: "casino",
            category: "appearance",
            keywords: ["wallpaper", "random", "shuffle"],
            execute: () => {
                Wallpapers.randomFromCurrentFolder()
            }
        },
    ]

    // TOOLS: Screenshot, Screen Record, Color Picker, Clipboard
    readonly property var _toolActions: [
        {
            id: "screenshot",
            name: Translation.tr("Take Screenshot"),
            description: Translation.tr("Capture a region of the screen"),
            icon: "screenshot_region",
            category: "tools",
            keywords: ["screenshot", "snip", "capture", "screen", "region"],
            execute: () => {
                root.runLauncher(["region", "screenshot"])
            }
        },
        {
            id: "color-picker",
            name: Translation.tr("Color Picker"),
            description: Translation.tr("Pick a color from the screen"),
            icon: "colorize",
            category: "tools",
            keywords: ["color", "picker", "eyedropper", "hex"],
            execute: () => {
                ColorPickerService.start()
            }
        },
        {
            id: "screen-record",
            name: Translation.tr("Toggle Screen Recording"),
            description: Translation.tr("Start or stop fullscreen recording with the configured audio profile"),
            icon: "videocam",
            category: "tools",
            keywords: ["record", "screen", "video", "capture", "wf-recorder", "audio", "microphone", "mic"],
            execute: () => {
                const args = ["/usr/bin/bash", Directories.recordScriptPath]
                if (RecorderStatus.isRecording)
                    args.push("--stop")
                else
                    args.push("--fullscreen", "--sound")
                Quickshell.execDetached(args)
                RecorderStatus.scheduleQuickCheck()
            }
        },
        {
            id: "open-clipboard",
            name: Translation.tr("Clipboard History"),
            description: Translation.tr("Open clipboard history manager"),
            icon: "content_paste",
            category: "tools",
            keywords: ["clipboard", "paste", "history", "cliphist", "copy"],
            execute: () => {
                root.runLauncher(["clipboard", "open"])
            }
        },
        {
            id: "wipe-clipboard",
            name: Translation.tr("Wipe Clipboard"),
            description: Translation.tr("Clear all clipboard history"),
            icon: "delete_sweep",
            category: "tools",
            keywords: ["clipboard", "clear", "wipe", "history", "cliphist"],
            execute: () => { Cliphist.wipe() }
        },
        {
            id: "superpaste",
            name: Translation.tr("Superpaste"),
            description: Translation.tr("Paste multiple clipboard entries (args: NUM[i] — e.g. 4i for images)"),
            icon: "content_paste_go",
            category: "tools",
            keywords: ["paste", "clipboard", "multi", "superpaste"],
            execute: args => {
                if (!args || !/^(\d+)/.test(args.trim())) {
                    Quickshell.execDetached(["/usr/bin/notify-send", Translation.tr("Superpaste"),
                        Translation.tr("Usage: superpaste NUM[i]\nExamples: superpaste 4i (last 4 images), superpaste 7 (last 7 entries)"),
                        "-a", "Shell"])
                    return
                }
                const match = /^(?:(\d+)(i)?)/.exec(args.trim())
                const count = match[1] ? parseInt(match[1]) : 1
                const isImage = !!match[2]
                Cliphist.superpaste(count, isImage)
            }
        },
        {
            id: "todo",
            name: Translation.tr("Add Todo"),
            description: Translation.tr("Add a task to the todo list (pass task text as argument)"),
            icon: "checklist",
            category: "tools",
            keywords: ["todo", "task", "add", "note", "reminder"],
            execute: args => {
                if (!args || args.trim() === "") {
                    Quickshell.execDetached(["/usr/bin/notify-send", Translation.tr("Add Todo"),
                        Translation.tr("Usage: todo <task description>"), "-a", "Shell"])
                    return
                }
                Todo.addTask(args.trim())
                Quickshell.execDetached(["/usr/bin/notify-send", Translation.tr("Todo Added"),
                    args.trim(), "-a", "Shell", "-i", "checkbox-checked-symbolic"])
            }
        },
        {
            id: "open-cheatsheet",
            name: Translation.tr("Keyboard Shortcuts"),
            description: Translation.tr("Show keyboard shortcut cheatsheet"),
            icon: "keyboard",
            category: "tools",
            keywords: ["keyboard", "shortcuts", "cheatsheet", "keybinds", "hotkeys"],
            execute: () => {
                root.runLauncher(["cheatsheet", "open"])
            }
        },
        {
            id: "open-nexus",
            name: Translation.tr("Alis Nexus"),
            description: Translation.tr("Open Alis Nexus workspace (overlay or window)"),
            icon: "hub",
            category: "tools",
            keywords: ["nexus", "notes", "vault", "obsidian", "journal", "graph"],
            execute: args => {
                const mode = String(args ?? "").trim().toLowerCase()
                if (mode === "window") AlisIntergration._dispatchNexusIpc("openWindow")
                else if (mode === "overlay") AlisIntergration._dispatchNexusIpc("openOverlay")
                else if (mode === "quit") AlisIntergration._dispatchNexusIpc("quit")
                else AlisIntergration._dispatchNexusIpc("toggle")
            }
        },
        {
            id: "open-spaced-repetition",
            name: Translation.tr("Alis Spaced Repetition"),
            description: Translation.tr("Open Spaced Repetition flashcards (overlay or window)"),
            icon: "school",
            category: "tools",
            keywords: ["spaced", "repetition", "flashcard", "vocab", "study", "cefr"],
            execute: args => {
                const mode = String(args ?? "").trim().toLowerCase()
                if (mode === "window") AlisIntergration._dispatchSpacedRepetitionIpc("openWindow")
                else if (mode === "overlay") AlisIntergration._dispatchSpacedRepetitionIpc("openOverlay")
                else if (mode === "quit") AlisIntergration._dispatchSpacedRepetitionIpc("quit")
                else AlisIntergration._dispatchSpacedRepetitionIpc("toggle")
            }
        },
        {
            id: "open-local-music",
            name: Translation.tr("Alis Local Music"),
            description: Translation.tr("Open Local Music player (overlay or window)"),
            icon: "library_music",
            category: "tools",
            keywords: ["music", "mpd", "audio", "player", "songs", "lyrics"],
            execute: args => {
                const mode = String(args ?? "").trim().toLowerCase()
                if (mode === "window") AlisIntergration._dispatchLocalMusicIpc("openWindow")
                else if (mode === "overlay") AlisIntergration._dispatchLocalMusicIpc("openOverlay")
                else if (mode === "quit") AlisIntergration._dispatchLocalMusicIpc("quit")
                else AlisIntergration._dispatchLocalMusicIpc("toggle")
            }
        },
        {
            id: "open-exercises-tracker",
            name: Translation.tr("Alis Exercises Tracker"),
            description: Translation.tr("Open Exercises Tracker workouts & 3D demos (overlay or window)"),
            icon: "fitness_center",
            category: "tools",
            keywords: ["exercises", "workout", "fitness", "gym", "body", "tracker"],
            execute: args => {
                const mode = String(args ?? "").trim().toLowerCase()
                if (mode === "window") AlisIntergration._dispatchExercisesTrackerIpc("openWindow")
                else if (mode === "overlay") AlisIntergration._dispatchExercisesTrackerIpc("openOverlay")
                else if (mode === "quit") AlisIntergration._dispatchExercisesTrackerIpc("quit")
                else AlisIntergration._dispatchExercisesTrackerIpc("toggle")
            }
        },
        {
            id: "open-planner",
            name: Translation.tr("Alis Planner"),
            description: Translation.tr("Open Weekly & Yearly Planner with Google Calendar & Route Maps (overlay or window)"),
            icon: "calendar_month",
            category: "tools",
            keywords: ["planner", "calendar", "weekly", "yearly", "schedule", "events", "agenda", "google", "map"],
            execute: args => {
                const mode = String(args ?? "").trim().toLowerCase()
                if (mode === "window") AlisIntergration._dispatchPlannerIpc("openWindow")
                else if (mode === "overlay") AlisIntergration._dispatchPlannerIpc("openOverlay")
                else if (mode === "week") AlisIntergration._dispatchPlannerIpc("openWeek")
                else if (mode === "year") AlisIntergration._dispatchPlannerIpc("openYear")
                else if (mode === "quit") AlisIntergration._dispatchPlannerIpc("quit")
                else AlisIntergration._dispatchPlannerIpc("toggle")
            }
        }
    ]

    // MEDIA: Volume, Mute, Brightness, Playback
    readonly property var _mediaActions: [
        {
            id: "media-play-pause",
            name: Translation.tr("Play / Pause"),
            description: Translation.tr("Toggle media playback"),
            icon: "play_pause",
            category: "media",
            keywords: ["play", "pause", "media", "music", "player", "mpris"],
            execute: () => {
                root.runLauncher(["mpris", "playPause"])
            }
        },
        {
            id: "media-next",
            name: Translation.tr("Next Track"),
            description: Translation.tr("Skip to the next track"),
            icon: "skip_next",
            category: "media",
            keywords: ["next", "skip", "track", "media", "forward"],
            execute: () => {
                root.runLauncher(["mpris", "next"])
            }
        },
        {
            id: "media-previous",
            name: Translation.tr("Previous Track"),
            description: Translation.tr("Go to the previous track"),
            icon: "skip_previous",
            category: "media",
            keywords: ["previous", "back", "track", "media", "rewind"],
            execute: () => {
                root.runLauncher(["mpris", "previous"])
            }
        },
        {
            id: "toggle-mute",
            name: Translation.tr("Toggle Mute"),
            description: Translation.tr("Mute or unmute audio output"),
            icon: "volume_off",
            category: "media",
            keywords: ["mute", "audio", "sound", "volume", "speaker"],
            execute: () => { Audio.toggleMute() }
        },
        {
            id: "toggle-mic-mute",
            name: Translation.tr("Toggle Microphone Mute"),
            description: Translation.tr("Mute or unmute microphone"),
            icon: "mic_off",
            category: "media",
            keywords: ["mic", "microphone", "mute", "input"],
            execute: () => { Audio.toggleMicMute() }
        },
        {
            id: "volume-up",
            name: Translation.tr("Volume Up"),
            description: Translation.tr("Increase audio volume"),
            icon: "volume_up",
            category: "media",
            keywords: ["volume", "up", "increase", "louder", "audio"],
            execute: () => { Audio.incrementVolume() }
        },
        {
            id: "volume-down",
            name: Translation.tr("Volume Down"),
            description: Translation.tr("Decrease audio volume"),
            icon: "volume_down",
            category: "media",
            keywords: ["volume", "down", "decrease", "quieter", "audio"],
            execute: () => { Audio.decrementVolume() }
        },
        {
            id: "brightness-up",
            name: Translation.tr("Increase Brightness"),
            description: Translation.tr("Increase screen brightness"),
            icon: "brightness_high",
            category: "media",
            keywords: ["brightness", "screen", "display", "increase"],
            execute: () => { Brightness.increaseBrightness() }
        },
        {
            id: "brightness-down",
            name: Translation.tr("Decrease Brightness"),
            description: Translation.tr("Decrease screen brightness"),
            icon: "brightness_low",
            category: "media",
            keywords: ["brightness", "screen", "display", "decrease"],
            execute: () => { Brightness.decreaseBrightness() }
        },
        {
            id: "toggle-easyeffects",
            name: Translation.tr("Toggle EasyEffects"),
            description: Translation.tr("Enable or disable audio effects"),
            icon: "equalizer",
            category: "media",
            keywords: ["easyeffects", "equalizer", "audio", "effects", "eq"],
            execute: () => { EasyEffects.toggle() }
        },
    ]

    // SETTINGS: Quick config toggles
    readonly property var _settingsActions: [
        {
            id: "edit-abyss-layout",
            name: Translation.tr("Edit Desktop"),
            description: Translation.tr("Arrange screen edge modules, desktop widgets, and wallpaper"),
            icon: "tune",
            category: "settings",
            keywords: ["desktop", "widgets", "wallpaper", "edge", "layout", "edit", "bar", "autohide", "abyss", "modules"],
            execute: () => {
                GlobalStates.startAbyssEditing("")
            }
        },
        {
            id: "toggle-dock",
            name: Translation.tr("Toggle Dock"),
            description: Translation.tr("Enable or disable the dock"),
            icon: "dock_to_bottom",
            category: "settings",
            keywords: ["dock", "taskbar", "bottom", "panel"],
            execute: () => {
                if ((Config.options?.panelFamily ?? "abyss") === "abyss") {
                    const baseMods = Config.options?.abyss?.modules ?? ({})
                    const modOpts = Object.assign({}, baseMods, {
                        legacyDock: AbyssLayout.legacyDockSnapshot(Config.options)
                    })
                    const currentPlacements = AbyssLayout.resolve(modOpts, "", [])
                    const docks = currentPlacements.filter(p => p && p.kind === "dock")
                    let nextPlacements
                    if (docks.length > 0) {
                        const anyEnabled = docks.some(p => p.enabled !== false)
                        const targetEnabled = !anyEnabled
                        nextPlacements = currentPlacements.map(p =>
                            (p && p.kind === "dock") ? Object.assign({}, p, { enabled: targetEnabled }) : p)
                    } else {
                        nextPlacements = AbyssLayout.normalize(currentPlacements.concat([{
                            id: "dock",
                            kind: "dock",
                            edge: "bottom",
                            position: 0.5,
                            alignment: "center",
                            enabled: true,
                            autoHide: true,
                            autoHidePushWindows: false,
                            detached: false
                        }]), "top")
                    }
                    const baseProfiles = Array.from(baseMods.outputLayouts ?? [])
                    const updatedProfiles = baseProfiles.map(pr => {
                        if (!pr || !Array.isArray(pr.placements))
                            return pr
                        const prDocks = pr.placements.filter(p => p && p.kind === "dock")
                        const targetEnabled = prDocks.length > 0 ? !prDocks.some(p => p.enabled !== false) : true
                        const prNext = prDocks.length > 0
                            ? pr.placements.map(p => (p && p.kind === "dock") ? Object.assign({}, p, { enabled: targetEnabled }) : p)
                            : AbyssLayout.normalize(pr.placements.concat([{
                                id: "dock", kind: "dock", edge: "bottom", position: 0.5, alignment: "center",
                                enabled: true, autoHide: true, autoHidePushWindows: false, detached: false
                            }]), "top")
                        return Object.assign({}, pr, { placements: prNext, dockModuleMigrated: true })
                    })
                    Config.setNestedValues({
                        "abyss.modules.configured": true,
                        "abyss.modules.dockModuleMigrated": true,
                        "abyss.modules.placements": nextPlacements,
                        "abyss.modules.outputLayouts": updatedProfiles
                    })
                    return
                }
                const current = Config.options?.dock?.enable ?? true
                Config.setNestedValue("dock.enable", !current)
            }
        },
        {
            id: "toggle-low-power",
            name: Translation.tr("Toggle Power Saver"),
            description: Translation.tr("Switch between Power Saver and Balanced power profiles"),
            icon: "battery_saver",
            category: "settings",
            keywords: ["power", "battery", "low", "save", "efficiency", "profile"],
            execute: () => {
                PowerProfileBridge.togglePowerSaver()
            }
        },
        {
            id: "toggle-overview",
            name: Translation.tr("Toggle Overview"),
            description: Translation.tr("Open or close the overview"),
            icon: "overview",
            category: "settings",
            keywords: ["overview", "windows", "workspace"],
            execute: () => {
                root.runLauncher(["overview", "toggle"])
            }
        },
        {
            id: "open-sidebar-left",
            name: Translation.tr("Open Left Sidebar"),
            description: Translation.tr("Open the left sidebar"),
            icon: "side_navigation",
            category: "settings",
            keywords: ["sidebar", "left", "panel"],
            execute: () => {
                root.runLauncher(["sidebarLeft", "open"])
            }
        },
        {
            id: "open-sidebar-right",
            name: Translation.tr("Open Right Sidebar"),
            description: Translation.tr("Open the right sidebar"),
            icon: "right_panel_open",
            category: "settings",
            keywords: ["sidebar", "right", "panel"],
            execute: () => {
                root.runLauncher(["sidebarRight", "open"])
            }
        },
        {
            id: "toggle-osk",
            name: Translation.tr("Toggle On-Screen Keyboard"),
            description: Translation.tr("Show or hide the on-screen keyboard"),
            icon: "keyboard",
            category: "settings",
            keywords: ["osk", "keyboard", "onscreen", "virtual"],
            execute: () => {
                root.runLauncher(["osk", "toggle"])
            }
        },
    ]

    // PACKAGES: Run package manager commands (supports yay, paru, pacman)
    readonly property var _packageActions: [
        {
            id: "install-package",
            name: Translation.tr("Install Package"),
            description: Translation.tr("Install a package with yay/paru/pacman (pass package name as argument)"),
            icon: "download",
            category: "system",
            keywords: ["install", "package", "yay", "paru", "pacman", "aur", "setup"],
            execute: args => {
                if (!args || args.trim() === "") {
                    Quickshell.execDetached(["/usr/bin/notify-send", Translation.tr("Install Package"),
                        Translation.tr("Usage: install-package <package-name>"),
                        "-a", "Shell"])
                    return
                }
                const pkg = args.trim()
                PackageSearch.installPackage(pkg, true)
            }
        },
        {
            id: "remove-package",
            name: Translation.tr("Remove Package"),
            description: Translation.tr("Remove a package with pacman (pass package name as argument)"),
            icon: "delete",
            category: "system",
            keywords: ["remove", "uninstall", "package", "pacman"],
            execute: args => {
                if (!args || args.trim() === "") {
                    Quickshell.execDetached(["/usr/bin/notify-send", Translation.tr("Remove Package"),
                        Translation.tr("Usage: remove-package <package-name>"),
                        "-a", "Shell"])
                    return
                }
                const pkg = args.trim()
                PackageSearch.removePackage(pkg)
            }
        },
        {
            id: "update-system",
            name: Translation.tr("Update System"),
            description: Translation.tr("Run a full system update"),
            icon: "system_update_alt",
            category: "system",
            keywords: ["update", "upgrade", "system", "pacman", "yay", "paru"],
            execute: () => { PackageSearch.updateSystem() }
        },
    ]

    // ── SETUP: One-shot recipes auto-discovered from scripts/setup/*.sh ─
    //
    // Maintainers add, edit or remove a script in scripts/setup/; the
    // launcher rebuilds itself reactively. No QML edits required.
    // See scripts/setup/README.md for the @meta header contract and the
    // _scan.sh JSON output format.
    property var _setupTargets: []
    property bool _setupScanEnabled: false

    function refreshSetupActions(): void {
        root._setupScanEnabled = true
        setupScanner.running = false
        setupScanner.running = true
    }

    FolderListModel {
        id: setupScriptsFolder
        folder: Qt.resolvedUrl(`file://${Directories.scriptsPath}/setup`)
        nameFilters: ["*.sh"]
        showDirs: false; showHidden: false; sortField: FolderListModel.Name
        onCountChanged: {
            if (root._setupScanEnabled)
                root.refreshSetupActions()
        }
    }

    Process {
        id: setupScanner
        command: ["/usr/bin/bash", `${Directories.scriptsPath}/setup/_scan.sh`]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root._setupTargets = JSON.parse(this.text || "[]") }
                catch (e) { root._setupTargets = [] }
            }
        }
    }

    function _safeTerminal(): string {
        const t = (Config.options?.apps?.terminal ?? "kitty").trim()
        return /^[A-Za-z0-9._+-]+$/.test(t) ? t : "kitty"
    }

    function _runSetup(target): void {
        const path = `${Directories.scriptsPath}/setup/${target.slug}.sh`
        const term = root._safeTerminal()
        const termBase = term.split("/").pop().toLowerCase()
        const launchArgs = termBase === "wezterm"
            ? [term, "start", "--always-new-process", "--", "/usr/bin/bash", path]
            : (termBase === "gnome-terminal" || termBase === "ptyxis")
                ? [term, "--", "/usr/bin/bash", path]
                : [term, "-e", "/usr/bin/bash", path]
        ShellExec.execDetachedArgs(launchArgs, `Setup ${target.name}`)
        Quickshell.execDetached(["/usr/bin/notify-send",
            "-a", "Setup", "-i", target.icon || "download",
            "-h", `string:x-canonical-private-synchronous:setup-${target.slug}`,
            "--", target.name, Translation.tr("Starting setup in terminal…")])
    }

    readonly property var _setupActions: _setupTargets.map(t => {
        const display = t.slug.charAt(0).toUpperCase() + t.slug.slice(1)
        const name = t.name || Translation.tr("Setup %1").arg(display)
        const target = { slug: t.slug, name: name, icon: t.icon || "download" }
        return {
            id: `setup-${t.slug}`,
            name: name,
            description: t.description || Translation.tr("Run the %1 setup recipe").arg(t.slug),
            icon: target.icon,
            category: "setup",
            keywords: ["setup", "install", t.slug].concat(t.keywords ? t.keywords.split(/\s+/) : []),
            execute: () => root._runSetup(target)
        }
    })

    // ── User Script Provider ────────────────────────────────────────────
    property var _userScriptActions: {
        const actions = []
        for (let i = 0; i < userActionsFolder.count; i++) {
            const fileName = userActionsFolder.get(i, "fileName")
            const filePath = userActionsFolder.get(i, "filePath")
            if (fileName && filePath) {
                const actionName = fileName.replace(/\.[^/.]+$/, "")
                const resolvedPath = FileUtils.trimFileProtocol(filePath.toString())
                actions.push({
                    id: `custom-${actionName}`,
                    name: actionName,
                    description: Translation.tr("User script: %1").arg(fileName),
                    icon: "code",
                    category: "custom",
                    keywords: ["custom", "script", "user", actionName],
                    execute: ((path, label) => (args) => {
                        ShellExec.execDetachedArgs([path, ...(args ? args.split(" ") : [])], `Run ${label}`)
                    })(resolvedPath, actionName)
                })
            }
        }
        return actions
    }

    FolderListModel {
        id: userActionsFolder
        folder: Qt.resolvedUrl(Directories.userActions)
        showDirs: false
        showHidden: false
        sortField: FolderListModel.Name
    }

    // ── Merge All Providers ─────────────────────────────────────────────
    function _rebuildActions(): list<var> {
        const cfg = Config.options?.search?.globalActions
        const result = []
        function append(provider) {
            const n = provider.length
            const offset = result.length
            result.length = offset + n
            for (let i = 0; i < n; i++) {
                if (i in provider)
                    result[offset + i] = provider[i]
            }
        }
        if (cfg?.enableSystem ?? true)     append(_systemActions)
        if (cfg?.enableAppearance ?? true) append(_appearanceActions)
        if (cfg?.enableTools ?? true)      append(_toolActions)
        if (cfg?.enableMedia ?? true)      append(_mediaActions)
        if (cfg?.enableSettings ?? true)   append(_settingsActions)
        if (cfg?.enablePackages ?? true)   append(_packageActions)
        if (cfg?.enableSetup ?? true)      append(_setupActions)
        if (cfg?.enableCustom ?? true)     append(_userScriptActions)
        return result
    }

    // ── Legacy compatibility: action name → execute mapping ─────────────
    // This bridges the old `searchActions` format used by LauncherSearch/SearchWidget
    // so they can consume GlobalActions without rewriting their result building.
    readonly property var searchActions: {
        return allActions.map(a => ({
            action: a.id,
            name: a.name,
            description: a.description,
            icon: a.icon,
            category: a.category,
            keywords: a.keywords,
            execute: a.execute
        }))
    }
}
