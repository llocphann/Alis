pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.services.deferred
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property var baseDestinations: [
        { id: "sidebar-left/ai", family: "shared", surface: "sidebar-left", view: "ai", safe: true, settleMs: 500 },
        { id: "sidebar-left/translator", family: "shared", surface: "sidebar-left", view: "translator", safe: true, settleMs: 350 },
        { id: "sidebar-left/news", family: "shared", surface: "sidebar-left", view: "news", safe: true, settleMs: 500 },
        { id: "sidebar-left/music", family: "shared", surface: "local-music", view: "", safe: true, settleMs: 450 },
        { id: "sidebar-left/tools", family: "shared", surface: "sidebar-left", view: "tools", safe: true, settleMs: 350 },
        { id: "sidebar-right/controls", family: "shared", surface: "sidebar-right", view: "controls", safe: true, settleMs: 350 },
        { id: "sidebar-right/calendar", family: "shared", surface: "sidebar-right", view: "calendar", safe: true, settleMs: 350 },
        { id: "sidebar-right/events", family: "shared", surface: "sidebar-right", view: "events", safe: true, settleMs: 350 },
        { id: "sidebar-right/todo", family: "shared", surface: "sidebar-right", view: "todo", safe: true, settleMs: 350 },
        { id: "sidebar-right/notepad", family: "shared", surface: "sidebar-right", view: "notepad", safe: true, settleMs: 350 },
        { id: "sidebar-right/calculator", family: "shared", surface: "sidebar-right", view: "calculator", safe: true, settleMs: 350 },
        { id: "sidebar-right/sysmon", family: "shared", surface: "sidebar-right", view: "sysmon", safe: true, settleMs: 350 },
        { id: "sidebar-right/weather", family: "shared", surface: "sidebar-right", view: "weather", safe: true, settleMs: 450 },
        { id: "sidebar-right/timer", family: "shared", surface: "sidebar-right", view: "timer", safe: true, settleMs: 350 },
        { id: "dashboard", family: "ii", surface: "dashboard", view: "", safe: true, settleMs: 450 },
        { id: "dashboard/music", family: "shared", surface: "local-music", view: "", safe: true, settleMs: 450 },
        { id: "local-music", family: "shared", surface: "local-music", view: "", safe: true, settleMs: 450 },
        { id: "spaced-repetition", family: "shared", surface: "spaced-repetition", view: "", safe: true, settleMs: 450 },
        { id: "exercises-tracker", family: "shared", surface: "exercises-tracker", view: "", safe: true, settleMs: 450 },
        { id: "planner", family: "shared", surface: "planner", view: "", safe: true, settleMs: 450 },
        { id: "nexus", family: "shared", surface: "nexus", view: "", safe: true, settleMs: 450 },
        { id: "notification-center", family: "ii", surface: "notification-center", view: "", safe: true, settleMs: 350 },
        { id: "media-controls", family: "shared", surface: "media-controls", view: "", safe: true, settleMs: 350 },
        { id: "weather-popup", family: "shared", surface: "weather-popup", view: "", safe: true, settleMs: 350 },
        { id: "calendar-popup", family: "shared", surface: "calendar-popup", view: "", safe: true, settleMs: 350 },
        { id: "utilities-popup", family: "shared", surface: "utilities-popup", view: "", safe: true, settleMs: 350 },
        { id: "resources-popup", family: "shared", surface: "resources-popup", view: "", safe: true, settleMs: 350 },
        { id: "battery-popup", family: "shared", surface: "battery-popup", view: "", safe: true, settleMs: 350 },
        { id: "audio-popup", family: "shared", surface: "audio-popup", view: "", safe: true, settleMs: 350 },
        { id: "boot-greeting", family: "shared", surface: "boot-greeting", view: "", safe: true, settleMs: 450 },
        { id: "clipboard", family: "shared", surface: "clipboard", view: "", safe: true, settleMs: 350 },
        { id: "cheatsheet", family: "shared", surface: "cheatsheet", view: "", safe: true, settleMs: 350 },
        { id: "overview", family: "shared", surface: "overview", view: "", safe: true, settleMs: 450 },
        { id: "overview/actions", family: "shared", surface: "overview", view: "actions", safe: true, settleMs: 450 },
        { id: "overview/clipboard", family: "shared", surface: "overview", view: "clipboard", safe: true, settleMs: 450 },
        { id: "wallpaper/grid", family: "ii", surface: "wallpaper-grid", view: "", safe: true, settleMs: 500 },
        { id: "wallpaper/coverflow", family: "ii", surface: "wallpaper-coverflow", view: "", safe: true, settleMs: 500 }
    ]
    property var settingsDestinations: []
    readonly property var destinations: baseDestinations.concat(settingsDestinations)
    property string currentDestination: ""

    function registerSettingsPages(pages): void {
        const out = []
        const list = pages ?? []
        for (let index = 0; index < list.length; index++) {
            const page = list[index]
            if (page?.devNavigationHidden === true) continue
            const key = String(page?.key ?? "")
            if (key.length === 0) continue
            out.push({ id: "settings/" + key, family: "shared", surface: "settings", view: key, pageIndex: index, safe: true, settleMs: 300 })
        }
        settingsDestinations = out
    }

    function entryFor(destination: string): var {
        if (destination === "sidebar-left/ytmusic")
            return destinations.find(entry => entry.id === "sidebar-left/music") ?? null
        return destinations.find(entry => entry.id === destination) ?? null
    }

    function closeAll(): void {
        GlobalStates.sidebarLeftOpen = false
        GlobalStates.sidebarRightOpen = false
        GlobalStates.closeNotificationCenter()
        GlobalStates.dashboardOpen = false
        if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
            AlisIntergration.nexus.close()
        if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
            AlisIntergration.localMusic.close()
        if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
            AlisIntergration.spacedRepetition.close()
        if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
            AlisIntergration.exercisesTracker.close()
        if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
            AlisIntergration.planner.close()
        GlobalStates.mediaControlsOpen = false
        GlobalStates.clipboardOpen = false
        GlobalStates.cheatsheetOpen = false
        GlobalStates.overviewOpen = false
        if (GlobalStates.desktopEditMode)
            GlobalStates.cancelDesktopEditing()
        GlobalStates.wallpaperSelectorOpen = false
        GlobalStates.wallpaperLauncherOpen = false
        GlobalStates.coverflowSelectorOpen = false
        GlobalStates.abyssLayoutEditing = false
        GlobalStates.abyssPopupKind = ""
        GlobalStates.bootGreetingOpen = false
        GlobalStates.settingsOverlayOpen = false
        GlobalStates.sidebarRightRequestedWidget = ""
        LauncherSearch.query = ""
        currentDestination = ""
    }

    function request(destination: string): string {
        const entry = entryFor(destination)
        if (!entry) return "error:unknown-destination"
        const family = Config.options?.panelFamily ?? "ii"
        if (entry.family !== "shared" && entry.family !== family
                && !(entry.family === "ii" && family === "abyss"))
            return "error:requires-family-" + entry.family

        const switchingSettings = entry.surface === "settings" && GlobalStates.settingsOverlayOpen
        if (!switchingSettings)
            closeAll()
        currentDestination = destination
        switch (entry.surface) {
        case "sidebar-left": GlobalStates.openSidebarLeft(""); break
        case "sidebar-right":
            GlobalStates.sidebarRightRequestedWidget = entry.view
            GlobalStates.openSidebarRight("")
            break
        case "notification-center":
            if (!GlobalStates.openNotificationCenter("")) {
                currentDestination = ""
                return "error:notification-center-unavailable"
            }
            break
        case "dashboard":
            GlobalStates.dashboardPageId = "dashboard"
            GlobalStates.dashboardPage = 0
            GlobalStates.dashboardOpen = true
            break
        case "planner":
            AlisIntergration._dispatchPlannerIpc("open")
            break
        case "local-music":
            AlisIntergration._dispatchLocalMusicIpc("open")
            break
        case "spaced-repetition":
            AlisIntergration._dispatchSpacedRepetitionIpc("open")
            break
        case "exercises-tracker":
            AlisIntergration._dispatchExercisesTrackerIpc("open")
            break
        case "nexus":
            AlisIntergration._dispatchNexusIpc("open")
            break
        case "media-controls":
            if (family === "abyss") GlobalStates.abyssPopupKind = "media"
            else GlobalStates.mediaControlsOpen = true
            break
        case "weather-popup":
            if (family === "abyss") {
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "weather"
            }
            break
        case "calendar-popup":
            if (family === "abyss") {
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "clock"
            }
            break
        case "utilities-popup":
            if (family === "abyss") {
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "utilities"
            }
            break
        case "resources-popup":
            if (family === "abyss") {
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "resources"
            }
            break
        case "battery-popup":
            if (family === "abyss") {
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "battery"
            }
            break
        case "audio-popup":
            if (family === "abyss") {
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "audio"
            }
            break
        case "boot-greeting":
            GlobalStates.bootGreetingDone = false
            GlobalStates.bootGreetingOpen = true
            break
        case "clipboard": GlobalStates.clipboardOpen = true; break
        case "cheatsheet": GlobalStates.cheatsheetOpen = true; break
        case "overview":
            GlobalStates.overviewSearchPrefix = entry.view === "actions"
                ? (Config.options?.search?.prefix?.action ?? "/")
                : entry.view === "clipboard" ? (Config.options?.search?.prefix?.clipboard ?? ";") : ""
            GlobalStates.openOverview("")
            break
        case "wallpaper-grid": GlobalStates.wallpaperSelectorOpen = true; break
        case "wallpaper-coverflow": GlobalStates.coverflowSelectorOpen = true; break
        case "settings":
            GlobalStates.openSettingsPage(entry.pageIndex ?? -1)
            break
        default: currentDestination = ""; return "error:unsupported-surface"
        }
        return "ok:" + destination
    }

    IpcHandler {
        target: "dev"
        function list(): string { return JSON.stringify(root.destinations) }
        function open(destination: string): string { return root.request(destination) }
        function close(): void { root.closeAll() }
        function current(): string { return root.currentDestination.length > 0 ? root.currentDestination : "closed" }
    }
}
