pragma Singleton
import "SettingsNavigation.js" as Navigation
import QtQuick
import Quickshell
import qs.services
import qs.modules.common

/**
 * Single source of truth for the Settings UI shared between the overlay
 * (modules/settings/SettingsOverlay.qml) and the standalone window
 * (settings.qml): page list, sidebar categories and the static search index.
 * Component paths are relative to the shell root — resolve with
 * Quickshell.shellPath(page.component).
 *
 * Historical numeric slots survive only as null migration gaps so old
 * persisted indices can be migrated without retaining retired Settings pages.
 * Navigation consumes only real, applicable pages.
 */
Singleton {
    id: root

    readonly property var legacyHiddenIndexes: [0, 5, 8, 9, 13, 14, 15, 16, 17, 18, 19, 20, 21, 27, 28, 29, 30, 31, 32, 34, 35, 36]

    readonly property var pages: [
        {
            key: "quick",
            name: Translation.tr("Quick"),
            icon: "instant_mix",
            desc: Translation.tr("Wallpaper & quick tweaks"),
            essential: true,
            component: "modules/settings/QuickConfig.qml"
        },
        {
            key: "system",
            name: Translation.tr("System"),
            icon: "browse",
            desc: Translation.tr("Audio, power, fan control, language, lock"),
            essential: true,
            component: "modules/settings/GeneralConfig.qml"
        },
        {
            key: "bar",
            name: Translation.tr("Bar"),
            icon: "toast",
            iconRotation: 180,
            desc: Translation.tr("Position, tray, modules"),
            essential: true,
            component: "modules/settings/BarConfig.qml"
        },
        {
            key: "wallpaper",
            name: Translation.tr("Wallpaper"),
            icon: "texture",
            desc: Translation.tr("Backend, effects, backdrop"),
            essential: false,
            component: "modules/settings/BackgroundConfig.qml"
        },
        {
            key: "themes",
            name: Translation.tr("Themes"),
            icon: "palette",
            desc: Translation.tr("Material colors, typography and motion"),
            essential: true,
            component: "modules/settings/ThemesConfig.qml",
            subTabs: [
                { value: "colors", name: Translation.tr("Themes & Style"), icon: "palette" },
                { value: "advanced", name: Translation.tr("Custom Theme"), icon: "edit" }
            ]
        },
        {
            key: "panels",
            name: Translation.tr("Panels"),
            icon: "bottom_app_bar",
            desc: Translation.tr("Dock, sidebars, overview"),
            essential: true,
            component: "modules/settings/InterfaceConfig.qml"
        },
        {
            key: "tools",
            name: Translation.tr("Capture & Tools"),
            icon: "build",
            desc: Translation.tr("Screen recording, screenshots and OSD"),
            essential: false,
            component: "modules/settings/ToolsConfig.qml"
        },
        {
            key: "services",
            name: Translation.tr("Search & Services"),
            icon: "settings",
            desc: Translation.tr("Search launcher, weather, network, updates and idle"),
            essential: false,
            component: "modules/settings/ServicesConfig.qml"
        },
        {
            key: "advanced",
            name: Translation.tr("Advanced"),
            icon: "construction",
            desc: Translation.tr("Color gen, performance"),
            essential: false,
            component: "modules/settings/AdvancedConfig.qml"
        },
        null, // Index 9: retired Shortcuts (merged into Cheatsheet Keybinds).
        {
            key: "modules",
            name: "Shell & Interface",
            icon: "extension",
            desc: Translation.tr("Panel style, Settings UI and window switcher"),
            essential: false,
            component: "modules/settings/ModulesConfig.qml"
        },
        {
            key: "waffle-style",
            name: Translation.tr("Waffle Style"),
            icon: "window",
            desc: Translation.tr("Win11-style taskbar"),
            essential: false,
            component: "modules/settings/WaffleConfig.qml"
        },
        {
            key: "compositor",
            name: Translation.tr("Display & Input"),
            icon: "desktop_windows",
            desc: Translation.tr("Displays, touchpad, mouse, window layout and rules"),
            essential: false,
            component: "modules/settings/NiriConfig.qml",
            subTabs: [
                { value: "displays", name: Translation.tr("Displays & Monitors"), icon: "desktop_windows" },
                { value: "windows", name: Translation.tr("Windows & Tiling"), icon: "grid_view" },
                { value: "input", name: Translation.tr("Input"), icon: "mouse" }
            ]
        },
        null, // Index 13: retired About.
        null, // Index 14: retired Desktop Widgets (moved to Edit Widgets Mode).
        {
            key: "monitors",
            name: Translation.tr("Monitors"),
            icon: "display_settings",
            desc: Translation.tr("Per-monitor shell visibility and arrangement"),
            essential: true,
            component: "modules/settings/MonitorVisibilityConfig.qml"
        },
        {
            key: "dashboard",
            name: Translation.tr("Dashboard & Overview"),
            icon: "space_dashboard",
            desc: Translation.tr("Dashboard hub and workspace overview"),
            essential: false,
            component: "modules/settings/DashboardConfig.qml"
        },
        {
            key: "applications",
            name: Translation.tr("Applications"),
            icon: "inventory_2",
            desc: Translation.tr("Manage AppImage, zsync and tar.gz applications"),
            essential: true,
            component: "modules/settings/ApplicationsConfig.qml"
        },
                null,
                null,
                null,
                null,
        {
            key: "dock",
            name: Translation.tr("Dock & Dashboard"),
            icon: "call_to_action",
            desc: Translation.tr("Dock, window indicators and dashboard hub"),
            essential: false,
            component: "modules/settings/DockConfig.qml"
        },
        {
            key: "sidebars",
            name: Translation.tr("Sidebars & Overview"),
            icon: "side_navigation",
            desc: Translation.tr("Sidebars, edgebars and workspace overview"),
            essential: false,
            component: "modules/settings/SidebarsConfig.qml"
        },
        {
            key: "ai",
            name: Translation.tr("AI"),
            icon: "neurology",
            desc: Translation.tr("Providers, models, behavior, voice input"),
            essential: false,
            component: "modules/settings/AiConfig.qml"
        },
        {
            key: "effects",
            name: Translation.tr("Effects & Visuals"),
            icon: "blur_on",
            desc: Translation.tr("Blur, glass, motion, color generation and Cava"),
            essential: true,
            component: "modules/settings/EffectsConfig.qml"
        },
        {
            key: "shell-layout",
            name: Translation.tr("Shell Layout"),
            icon: "dashboard_customize",
            desc: Translation.tr("Move and resize persistent shell surfaces"),
            essential: true,
            component: "modules/settings/ShellLayoutConfig.qml"
        },
                null,
                null,
        {
            key: "overview",
            name: Translation.tr("Overview"),
            icon: "overview_key",
            desc: Translation.tr("Workspace hover and workspace preview layout"),
            essential: false,
            component: "modules/settings/OverviewConfig.qml"
        },
                null,
                null,
        null, // Index 32: merged into Surface & Waves (index 2).
        {key:"abyss-popups",name:"Notifications & Popups",icon:"notifications",desc:"Notifications, Edge Bar popups and placement",component:"modules/settings/AbyssPopupsConfig.qml"},
        {key:"abyss-modules",name:"Bar & Modules",icon:"widgets",desc:"Edge modules and behavior",component:"modules/settings/AbyssModulesConfig.qml"},
        null, // Index 35: retired Automation. Keep persisted route compatibility.
                null,
        {key:"companion",name:Translation.tr("Companion"),icon:"water_drop",desc:Translation.tr("Marine companions (Aqua, Octo, Finn, Moby, Raya & Chomp), wardrobe and movement"),essential:true,component:"modules/settings/CompanionConfig.qml"}
        ,{key: "integrations",name:Translation.tr("Integrations"),icon:"extension",desc:Translation.tr("Modular plugins, helpers and connected workspaces"),essential:false,component:"modules/settings/IntegrationsConfig.qml"}
        ,{key: "default-apps",name:Translation.tr("Applications"),icon:"apps",desc:Translation.tr("Default apps, utilities, portable AppImage/tar.gz and startup apps"),essential:true,component:"modules/settings/DefaultAppsConfig.qml",
            subTabs: [
                { value: "primary", name: Translation.tr("Default & Portable"), icon: "apps" },
                { value: "utilities", name: Translation.tr("System Utilities"), icon: "tune" },
                { value: "autostart", name: Translation.tr("Autostart"), icon: "rocket_launch" }
            ]}
        ,{key: "about",name:Translation.tr("About"),icon:"info",desc:Translation.tr("System, shell version and quick diagnostics"),essential:false,component:"modules/settings/AboutConfig.qml"}
    ]

    // v7 information architecture: navigation reflects the user's intent,
    // not the QML implementation folder or renderer. Historical page slots are
    // stable for saved routes, search results and existing deep links.
    readonly property var defaultCategories: [
        { label: Config.options?.panelFamily === "abyss" ? Translation.tr("Abyss & Bar") : Translation.tr("Bar & Shell"), pages: Config.options?.panelFamily === "abyss" ? [2, 33, 37, 24] : [2, 26, 37, 24] },
        { label: Translation.tr("Appearance"), pages: [4, 3, 25] },
        { label: Translation.tr("Panels & Dock"), pages: [22, 23, 10, 11] },
        { label: Translation.tr("Display & Windows"), pages: [12] },
        { label: Translation.tr("System & Power"), pages: [1, 7, 40] },
        { label: Translation.tr("Integrations"), pages: [38] },
        { label: Translation.tr("Applications"), pages: [39] },
        { label: Translation.tr("Tools"), pages: [6] }
    ]

    readonly property var _arrangement: Navigation.arrange(
        Config.options?.settingsUi?.categories ?? "", defaultCategories,
        pages.length, legacyHiddenIndexes)
    readonly property var categories: _arrangement.groups
    readonly property var hiddenPages: _arrangement.hidden
    readonly property var customPageNames: _arrangement.names ?? ({})

    readonly property var irisClusters: [
        { id: "shell", label: Translation.tr("SHELL"), pages: Config.options?.panelFamily === "abyss" ? [2, 33, 37, 24] : [2, 26, 37, 24] },
        { id: "appearance", label: Translation.tr("APPEARANCE"), pages: [4, 3, 25] },
        { id: "desktop", label: Translation.tr("DESKTOP"), pages: [22, 23, 10, 11, 12] },
        { id: "tools", label: Translation.tr("TOOLS"), pages: [39, 38, 6] },
        { id: "system", label: Translation.tr("SYSTEM"), pages: [1, 7, 40] }
    ]

    function iconForPage(idx) {
        return (idx >= 0 && idx < pages.length) ? (pages[idx]?.icon ?? "settings") : "settings";
    }

    property var _staticSearchIndex: null

    Connections {
        target: Translation
        function onLanguageCodeChanged(): void { root._staticSearchIndex = null }
        function onTranslationsChanged(): void { root._staticSearchIndex = null }
    }

    function searchIndex(): var {
        if (_staticSearchIndex !== null)
            return _staticSearchIndex

        _staticSearchIndex = [
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Customization Stage (Edit Mode)"),
            label: Translation.tr("Shrink desktop in Edit mode"),
            description: Translation.tr("Configure desktop stage zoom scale, empty-workspace parking, and Change Wallpaper stage preview"),
            keywords: ["abyss", "edit mode", "edit live", "layout", "move", "desktop", "shrink", "zoom", "scale", "stage", "customization", "dock", "wallpaper", "widgets", "dashboard", "settings"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Left Edgebar size"),
            label: Translation.tr("Quick Notes & Notifications access modes"),
            description: Translation.tr("Switch each Quick Notes/Timers or Notifications/Activities icon on for Module Icon, off for Edgebar Hover"),
            keywords: ["abyss", "module", "screen edge", "edgebar", "hover",
                "quick notes", "quicknotes", "timers", "notifications", "activities",
                "launcher", "icon", "show", "hide", "mode"]
        },
        {pageIndex:38,pageName:root.pages[38].name,section:"Nexus",label:"Nexus theming",description:"Active theme and vault paths",keywords:["nexus","theme","vault","config","integration"]},
        {pageIndex:37,pageName:root.pages[37].name,section:Translation.tr("Overview"),label:Translation.tr("Enable Companion"),description:Translation.tr("Marine companions (Aqua, Octo, Finn, Moby, Raya & Chomp), wardrobe and movement"),keywords:["aqua","octo","finn","moby","raya","chomp","wardrobe","companion","droplet","pet","mascot","fullscreen","interactive"]},
        {pageIndex:37,pageName:root.pages[37].name,section:Translation.tr("Rendering"),label:Translation.tr("Companion size"),description:Translation.tr("Keep your companion small or give it a little more room."),keywords:["aqua","octo","finn","moby","raya","chomp","wardrobe","companion","size","liquid"]},
        {pageIndex:37,pageName:root.pages[37].name,section:Translation.tr("Behavior"),label:Translation.tr("Personality"),description:Translation.tr("Appearance frequency"),keywords:["aqua","octo","finn","moby","raya","chomp","companion","calm","balanced","energetic","hyperactive","frequency","visits","animations","reflection","bubbles"]},
        {pageIndex:37,pageName:root.pages[37].name,section:Translation.tr("Rendering"),label:Translation.tr("Rendering quality"),description:Translation.tr("Bubbles and floor reflections"),keywords:["aqua","octo","finn","moby","raya","chomp","companion","rendering","performance","balanced","quality","glass","liquid","refraction","reflection","transparency"]},
        {pageIndex:37,pageName:root.pages[37].name,section:Translation.tr("AI"),label:Translation.tr("Enable local AI"),description:Translation.tr("Check-ins and reminders"),keywords:["aqua","octo","finn","moby","raya","chomp","companion","ai","local","llm","ollama","chat","nexus","mood","energy","schedule"]},
        {
            pageIndex: 38, pageName: root.pages[38].name,
            section: Translation.tr("To-do & Quick Notes"),
            label: Translation.tr("To-do & Quick Notes"),
            description: Translation.tr("Shared vault for tasks and Zettelkasten notes"),
            keywords: ["todo", "to-do", "quick notes", "zettelkasten", "nexus", "tasks", "markdown", "vault", "sync", "data"]
        },
        {
            pageIndex: 38, pageName: root.pages[38].name,
            section: "TLP",
            label: Translation.tr("Battery & TLP"),
            description: Translation.tr("Power profiles, processor, disks, PCIe, USB, radios and battery charge thresholds"),
            keywords: ["tlp", "power", "battery", "cpu", "processor", "disk", "pcie", "usb", "radio", "energy", "profile", "charge", "limit", "threshold", "thinkpad", "conservation", "system", "settings"]
        },
        {
            pageIndex: 26, pageName: root.pages[26].name,
            section: Translation.tr("Live shell layout"),
            label: Translation.tr("Edit live"),
            description: Translation.tr("Move bar, dock and sidebars directly on the desktop"),
            keywords: ["layout", "move", "position", "sidebar", "bar", "dock", "output", "edit", "live"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Left sidebar"),
            label: Translation.tr("Sidebar size"),
            description: Translation.tr("Auto-fit and custom sidebar height and width"),
            keywords: ["layout", "sidebar", "size", "height", "width", "auto", "full", "fit", "custom", "resize", "reset"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Audio & Sounds"),
            label: Translation.tr("Earbang protection"),
            description: Translation.tr("Volume protection, maximum limits and sudden spike prevention"),
            keywords: ["audio", "volume", "protection", "earbang", "spike", "loud", "limit", "max", "sound"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Audio & Sounds"),
            label: Translation.tr("Max volume (%)"),
            description: Translation.tr("Maximum allowed volume percentage"),
            keywords: ["volume", "protection", "earbang", "limit", "max", "percent"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Audio & Sounds"),
            label: Translation.tr("Max step (%)"),
            description: Translation.tr("Maximum volume jump allowed per step"),
            keywords: ["volume", "increase", "step", "max", "jump"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Battery & Power"),
            label: Translation.tr("Battery & Power"),
            description: Translation.tr("Battery warnings, full alert, power profile and auto-suspend thresholds"),
            keywords: ["battery", "low", "critical", "suspend", "full", "power", "profile"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Battery & Power"),
            label: Translation.tr("Low battery (%)"),
            description: Translation.tr("Percentage to show low battery warning"),
            keywords: ["battery", "low", "warning", "threshold", "percentage"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Battery & Power"),
            label: Translation.tr("Critical (%)"),
            description: Translation.tr("Percentage for critical battery warning"),
            keywords: ["battery", "critical", "danger", "threshold"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Battery & Power"),
            label: Translation.tr("Full alert (%)"),
            description: Translation.tr("Percentage to notify when battery is full"),
            keywords: ["battery", "full", "notify", "alert", "charge", "threshold"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Battery & Power"),
            label: Translation.tr("Auto-suspend on low battery"),
            description: Translation.tr("Automatically suspend on critical battery"),
            keywords: ["battery", "suspend", "sleep", "auto", "critical"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Battery & Power"),
            label: Translation.tr("Restore power profile on login"),
            description: Translation.tr("Restore the previously active CPU power profile on login"),
            keywords: ["power", "profile", "restore", "login", "balanced", "performance", "saver"]
        },
        {
            pageIndex: 38, pageName: root.pages[38].name,
            section: "TLP",
            label: Translation.tr("Battery & TLP"),
            description: Translation.tr("Hardware-aware TLP battery charge limits to preserve battery health"),
            keywords: ["battery", "charge", "limit", "health", "threshold", "conservation", "sysfs", "tlp"]
        },
        {
            pageIndex: 38, pageName: root.pages[38].name,
            section: "Thinkfan",
            label: Translation.tr("Fan Control"),
            description: Translation.tr("ThinkFan ownership, fan status and cooling controls"),
            keywords: ["fan", "fan control", "thinkfan", "thermal", "cooling", "rpm", "temperature", "system"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Audio & Sounds"),
            label: Translation.tr("System sound volume"),
            description: Translation.tr("Battery, Pomodoro, timer and notification alert sounds"),
            keywords: ["sound", "notification", "pomodoro", "battery", "alert", "audio", "timer"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Audio & Sounds"),
            label: Translation.tr("Notifications"),
            description: Translation.tr("Play sound when a notification arrives"),
            keywords: ["sound", "notification", "alert", "ring", "chime"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Session & Power Actions"),
            label: Translation.tr("Confirm window close"),
            description: Translation.tr("Show a confirmation dialog when pressing Super+Q"),
            keywords: ["session", "window", "close", "confirm", "super+q", "reload", "greeting"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Game Mode"),
            label: Translation.tr("Auto-detect GameMode"),
            description: Translation.tr("Automatically adjust shell visuals, animations, effects and notifications while gaming"),
            keywords: ["gamemode", "game", "game mode", "performance", "alerts", "minimal", "fullscreen", "animations", "effects", "blur", "shadows", "reload", "toasts"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Game Mode"),
            label: Translation.tr("Disable UI animations"),
            description: Translation.tr("Turn off UI animations, visual effects and reload notices while Game Mode is active"),
            keywords: ["gamemode", "game", "animations", "effects", "blur", "shadows", "disable", "reload", "toasts", "minimal", "performance"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Time, Date & Format"),
            label: Translation.tr("Time, Date & Format"),
            description: Translation.tr("Clock format, date format, seconds and Pomodoro durations"),
            keywords: ["time", "clock", "24h", "12h", "am", "pm", "format", "date", "pomodoro"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Time, Date & Format"),
            label: Translation.tr("Show clock seconds"),
            description: Translation.tr("Update clock every second on the bar and lock screen"),
            keywords: ["time", "seconds", "precision", "clock", "update"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Appearance & Layout"),
            label: Translation.tr("Position"),
            description: Translation.tr("Classic Bar screen edge (top, bottom, vertical left/right), rounding, opacity and borderless style"),
            keywords: ["bar", "position", "top", "bottom", "left", "right", "vertical", "orientation", "rounding", "opacity", "borderless", "screen", "edge"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Behavior & clock"),
            label: Translation.tr("Auto hide"),
            description: Translation.tr("Automatically hide the bar and reveal on hover or Super key"),
            keywords: ["bar", "auto", "hide", "show", "hover", "reveal", "super"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Audio spectrum"),
            label: Translation.tr("Bar audio spectrum"),
            description: Translation.tr("Bars, waves, frequency accents and dynamic curve fit"),
            keywords: ["spectrum", "audio", "cava", "width", "equalizer width", "cava width", "bars", "wave", "origin", "bottom", "top", "center", "mirror", "ribbon", "density", "gap", "smoothing", "edge", "curve", "headroom", "profile", "accent", "bass", "warm", "vocal", "treble", "smile"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Screen Edge"),
            label: Translation.tr("Screen edge width (px)"),
            description: Translation.tr("Set the persistent connected screen-edge thickness"),
            keywords: ["screen", "edge", "width", "thickness", "perimeter", "connected", "bar", "gap"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Screen Edge"),
            label: Translation.tr("Corner radius (px)"),
            description: Translation.tr("Set Screen Edge, Bar and outward popup contact radius"),
            keywords: ["screen", "edge", "corner", "radius", "rounding", "popup", "sidebar", "dashboard", "caelestia"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Screen Edge"),
            label: Translation.tr("Screen edge shadow"),
            description: Translation.tr("Configure Screen Edge and connected surface shadows"),
            keywords: ["screen", "edge", "shadow", "popup", "physical", "size", "opacity", "blur", "perimeter", "caelestia"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Workspaces & Tray"),
            label: Translation.tr("System tray"),
            description: Translation.tr("System tray icons behaviour and passive item filtering"),
            keywords: ["tray", "systray", "icons", "pinned", "passive", "monochrome"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Workspaces & Tray"),
            label: Translation.tr("Monochrome icons"),
            description: Translation.tr("Tint system tray icons to match theme"),
            keywords: ["tray", "monochrome", "tint", "icons", "theme", "color", "classic"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Modules"),
            label: Translation.tr("Utility buttons"),
            description: Translation.tr("Screen snip, screen record, color picker, mic and dark/light mode toggles"),
            keywords: ["screen", "snip", "record", "color", "picker", "mic", "dark", "mode", "light", "performance", "screenshot", "video", "keyboard", "button"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Workspaces & Tray"),
            label: Translation.tr("Workspaces"),
            description: Translation.tr("Workspace indicator count, style, numbers, icons and scroll behavior"),
            keywords: ["workspace", "workspaces", "pacman", "ghost", "pellet", "style", "indicator", "numbers", "icons", "delays", "scroll", "column", "behavior", "mouse", "touchpad"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Workspaces & Tray"),
            label: Translation.tr("Show app icons"),
            description: Translation.tr("Show app icons inside workspace indicators"),
            keywords: ["workspace", "app", "icons", "show", "indicator"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Workspaces & Tray"),
            label: Translation.tr("Tint app icons"),
            description: Translation.tr("Tint workspace app icons to match theme"),
            keywords: ["workspace", "monochrome", "icons", "tint", "theme"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Modules"),
            label: Translation.tr("Weather"),
            description: Translation.tr("Show weather in the bar"),
            keywords: ["weather", "bar", "temperature", "enable"]
        },
        {
            pageIndex: 2, pageName: root.pages[2].name,
            section: Translation.tr("Modules"),
            label: Translation.tr("Quick Action Settings"),
            description: Translation.tr("Reorder bar modules and choose Smart or Always elastic layout"),
            keywords: ["bar", "module", "layout", "order", "reorder", "resources", "media", "clock", "vertical", "left", "right", "top", "bottom", "preset"]
        },
        {
            pageIndex: 25, pageName: root.pages[25].name,
            section: Translation.tr("Wallpaper Blur & Dim"),
            label: Translation.tr("Blur behind windows"),
            description: Translation.tr("Blur radius, wallpaper dim, window dim and transparency"),
            keywords: ["blur", "dim", "wallpaper", "effects", "overlay", "radius", "dynamic", "transparency", "opacity", "glass", "translucent"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Wallpaper scaling"),
            label: Translation.tr("Scale mode"),
            description: Translation.tr("Fill, fit, center, pan, zoom and animated wallpapers"),
            keywords: ["wallpaper", "scale", "fill", "fit", "center", "zoom", "pan", "animated", "video", "gif"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Wallpaper Source & Shuffle"),
            label: Translation.tr("Auto-shuffle"),
            description: Translation.tr("Custom wallpapers directory, auto-shuffle interval and shared shuffle/random source"),
            keywords: ["wallpaper", "folder", "directory", "shuffle", "interval", "random", "source", "favourites", "custom"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Wallpaper Transitions"),
            label: Translation.tr("Transition style"),
            description: Translation.tr("Wallpaper transition duration, style, direction and ripple triggers"),
            keywords: ["wallpaper", "transition", "animation", "fade", "wipe", "ripple", "fps"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Multi-Monitor & Fullscreen"),
            label: Translation.tr("Hide in fullscreen"),
            description: Translation.tr("Hide the main wallpaper on fullscreen monitors while keeping the overview backdrop available"),
            keywords: ["fullscreen", "wallpaper", "background", "gaming", "performance", "overview", "backdrop", "hide", "monitor"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Multi-Monitor & Fullscreen"),
            label: Translation.tr("Per-monitor wallpapers"),
            description: Translation.tr("Assign a different wallpaper to each connected monitor"),
            keywords: ["wallpaper", "monitor", "multi-monitor", "display", "screen", "per-monitor"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Overview Backdrop"),
            label: Translation.tr("Enable backdrop layer for overview"),
            description: Translation.tr("Panel backdrop wallpaper, colors and overview layer"),
            keywords: ["backdrop", "panel", "wallpaper", "overview", "layer"]
        },
        {
            pageIndex: 3, pageName: root.pages[3].name,
            section: Translation.tr("Backdrop Fine-Tuning"),
            label: Translation.tr("Backdrop vignette"),
            description: Translation.tr("Vignette darkening effect, animation and picker blur on backdrop"),
            keywords: ["backdrop", "vignette", "darken", "edges", "effect", "blur"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Color Themes"),
            label: Translation.tr("Theme Presets"),
            description: Translation.tr("Predefined color themes like Gruvbox, Catppuccin, Nord, Dracula"),
            keywords: ["theme", "preset", "gruvbox", "catppuccin", "nord", "dracula", "material", "colors", "palette", "monokai", "solarized", "tokyo", "night", "everforest", "rose", "pine"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Color Themes"),
            label: Translation.tr("Auto light/dark from wallpaper"),
            description: Translation.tr("Automatic light/dark and complementary colors from wallpaper"),
            keywords: ["auto", "wallpaper", "dynamic", "colors", "material you", "generate", "light", "dark"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Color Themes"),
            label: Translation.tr("Color strength"),
            description: Translation.tr("Adjust saturation and vibrancy of wallpaper-derived accent colors"),
            keywords: ["color", "strength", "saturation", "vivid", "wallpaper", "accent", "material you", "theme"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Custom Theme Editor"),
            label: Translation.tr("Custom Theme Editor"),
            description: Translation.tr("Create and edit custom color themes"),
            keywords: ["custom", "theme", "editor", "color", "create", "edit", "picker"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Typography"),
            label: Translation.tr("Font Families"),
            description: Translation.tr("Main font, title font, monospace font and quick presets"),
            keywords: ["font", "typography", "size", "family", "main", "title", "monospace", "scale", "presets"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Icon Theme"),
            label: Translation.tr("System (tray, apps)"),
            description: Translation.tr("System icon theme for tray and apps"),
            keywords: ["icon", "theme", "tray", "system", "apps", "gtk"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Icon Theme"),
            label: Translation.tr("Dock"),
            description: Translation.tr("Separate icon theme for the dock"),
            keywords: ["dock", "icon", "theme", "separate", "override"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Scheme Variant & Terminals"),
            label: Translation.tr("Sync colors to terminals & CLI tools"),
            description: Translation.tr("Apply shell palette and wallpaper colors to terminal emulators"),
            keywords: ["terminal", "theme", "kitty", "alacritty", "foot", "wezterm", "ghostty", "konsole", "colors"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Theme Scheduling"),
            label: Translation.tr("Enable automatic theme switching"),
            description: Translation.tr("Automatically switch themes at day/night times"),
            keywords: ["theme", "schedule", "day", "night", "auto", "switch", "time"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Typography"),
            label: Translation.tr("Size scale (%)"),
            description: Translation.tr("Scale the entire shell UI and text size for HiDPI / 4K monitors"),
            keywords: ["scale", "dpi", "hidpi", "4k", "zoom", "size", "display", "monitor", "resolution", "ui"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Panel Style"),
            label: Translation.tr("Active shell architecture"),
            description: Translation.tr("Switch between Abyss, Waffle and Classic Material shell styles"),
            keywords: ["panel", "style", "abyss", "waffle", "material", "family", "shell"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Settings UI"),
            label: Translation.tr("Overlay mode (live preview)"),
            description: Translation.tr("Open Settings as an overlay or window, switch rail/focus layout, and tune backdrop blur/dim"),
            keywords: ["settings", "overlay", "window", "focus", "rail", "backdrop", "blur", "dim", "scrim"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Alt-Tab Behavior & Animation"),
            label: Translation.tr("No visual UI (cycle windows only)"),
            description: Translation.tr("Alt+Tab window switcher behavior, MRU order, Niri overview and slide animation"),
            keywords: ["alt", "tab", "switcher", "window", "mru", "overview", "animation"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Alt-Tab Appearance & Layout"),
            label: Translation.tr("Compact horizontal style (icons only)"),
            description: Translation.tr("Alt+Tab switcher background opacity, blur, icon tint and layout"),
            keywords: ["alt", "tab", "preset", "style", "compact", "opacity", "blur", "list"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Enable"),
            description: Translation.tr("Enable or disable the application dock"),
            keywords: ["dock", "enable", "disable", "show", "hide"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Dock position"),
            description: Translation.tr("Dock position: top, bottom, left, right"),
            keywords: ["dock", "position", "top", "bottom", "left", "right"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Reveal behavior"),
            description: Translation.tr("Choose hover or empty-workspace reveal behavior for the dock"),
            keywords: ["dock", "hover", "reveal", "empty", "workspace", "pinned"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Pinned apps"),
            label: Translation.tr("Add applications"),
            description: Translation.tr("Reorder, hide, add or remove apps pinned to the dock"),
            keywords: ["dock", "pinned", "apps", "pin", "favorite", "reorder"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Show on desktop"),
            description: Translation.tr("Show dock when no window is focused"),
            keywords: ["dock", "desktop", "show", "focus", "window", "empty"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Icon size (px)"),
            description: Translation.tr("Size of dock icons"),
            keywords: ["dock", "icon", "size", "height"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Tint app icons"),
            description: Translation.tr("Tint dock icons to match theme"),
            keywords: ["dock", "monochrome", "icons", "tint", "theme"]
        },
        {
            pageIndex: 22, pageName: root.pages[22].name,
            section: Translation.tr("Dock & Indicators"),
            label: Translation.tr("Highlight focused window"),
            description: Translation.tr("Show which window is focused in the dock"),
            keywords: ["dock", "smart", "indicator", "focused", "window", "dots"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Security & Lock Behavior"),
            label: Translation.tr("Security & Lock Behavior"),
            description: Translation.tr("Lock screen behaviour and style"),
            keywords: ["lock", "screen", "hyprlock", "password", "security"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Lock Screen Appearance"),
            label: Translation.tr("Background blur"),
            description: Translation.tr("Blur effect on the lock screen wallpaper"),
            keywords: ["lock", "blur", "radius", "zoom", "wallpaper"]
        },
        {
            pageIndex: 1, pageName: root.pages[1].name,
            section: Translation.tr("Security & Lock Behavior"),
            label: Translation.tr("Also unlock keyring"),
            description: Translation.tr("Unlock keyring when unlocking the screen"),
            keywords: ["lock", "keyring", "unlock", "security", "password", "gnome"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Notifications"),
            description: Translation.tr("Notification timeouts and popup position"),
            keywords: ["notifications", "timeout", "popup", "position"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Timeout (s)"),
            description: Translation.tr("Duration before notification auto-closes"),
            keywords: ["notification", "timeout", "duration", "auto", "close", "dismiss"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Notification position"),
            description: Translation.tr("Where popup notifications appear on screen"),
            keywords: ["notification", "position", "popup", "corner", "top", "bottom", "left", "right"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Do Not Disturb"),
            description: Translation.tr("Silence all notifications"),
            keywords: ["notification", "dnd", "silent", "mute", "disturb", "quiet", "do not"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Notification badge sync"),
            description: Translation.tr("Auto-sync badge count with popup list"),
            keywords: ["notification", "badge", "sync", "count", "unread", "legacy"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Edge margin"),
            description: Translation.tr("Spacing between notifications and screen edge"),
            keywords: ["notification", "margin", "edge", "spacing", "gap"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Notification center"),
            description: Translation.tr("Bottom-right hover history popup"),
            keywords: ["notification", "center", "history", "bottom", "right", "hover", "corner", "popup"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Notification center hover"),
            description: Translation.tr("Configure hover delay, close grace and corner hit size"),
            keywords: ["notification", "center", "hover", "delay", "grace", "corner", "size"]
        },
        {
            pageIndex: 10, pageName: root.pages[10].name,
            section: Translation.tr("Notifications"),
            label: Translation.tr("Notification center behavior"),
            description: Translation.tr("Configure read state and fullscreen access"),
            keywords: ["notification", "center", "read", "toast", "fullscreen", "behavior"]
        },
        {
            pageIndex: 6, pageName: root.pages[6].name,
            section: Translation.tr("Screen Snipping, OCR & Lens"),
            label: Translation.tr("Screen Snipping, OCR & Lens"),
            description: Translation.tr("Screenshot region selector, target regions and Lens behaviour"),
            keywords: ["region", "selector", "snip", "lens", "screenshot", "google", "ocr", "area", "capture"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Left sidebar"),
            label: Translation.tr("Left sidebar"),
            description: Translation.tr("Left sidebar size and tabs"),
            keywords: ["sidebar", "left", "translator", "news", "tools", "size"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Right sidebar"),
            label: Translation.tr("Right sidebar"),
            description: Translation.tr("Right sidebar size, widgets and quick sliders"),
            keywords: ["sidebar", "right", "widgets", "sliders", "calculator", "sysmon", "brightness", "volume"]
        },
        {
            pageIndex: 6, pageName: root.pages[6].name,
            section: Translation.tr("Screen Snipping, OCR & Lens"),
            label: Translation.tr("Remember last snip choice"),
            description: Translation.tr("Reopen the unified snip menu with the last action and shape picked in its toolbar"),
            keywords: ["screenshot", "snip", "remember", "region", "rectangle", "default", "action", "shape"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Weather & Search"),
            label: Translation.tr("Search surface style"),
            description: Translation.tr("Default or island (gradient card) search surface"),
            keywords: ["search", "style", "island", "card", "gradient", "launcher", "apps"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Edge & Corner Triggers"),
            label: Translation.tr("Edge & Corner Triggers"),
            description: Translation.tr("Open sidebars by hovering screen edges or corners"),
            keywords: ["sidebar", "corner", "open", "hover", "edge", "clickless", "trigger"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Overview Trigger & Grid"),
            label: Translation.tr("Overview Trigger & Grid"),
            description: Translation.tr("Workspace hover popup, overview grid rows and columns"),
            keywords: ["overview", "workspace", "hover", "bar", "popup", "delay", "grid", "rows", "columns", "scale"]
        },
        {
            pageIndex: 23, pageName: root.pages[23].name,
            section: Translation.tr("Overview Appearance"),
            label: Translation.tr("Overview Appearance"),
            description: Translation.tr("Window thumbnails, workspace numbers, blur and dimming in overview"),
            keywords: ["overview", "preview", "window", "thumbnail", "blur", "dim", "appearance"]
        },
        {
            pageIndex: 6, pageName: root.pages[6].name,
            section: Translation.tr("Screen recording"),
            label: Translation.tr("Screen recording"),
            description: Translation.tr("Screen recording settings and shortcuts"),
            keywords: ["screen", "record", "recording", "video", "capture", "wf-recorder", "audio", "system sound", "desktop audio", "microphone", "mic", "mix", "pipewire", "discord", "compress", "10mb"]
        },
        {
            pageIndex: 6, pageName: root.pages[6].name,
            section: Translation.tr("Screen recording"),
            label: Translation.tr("Recording folder"),
            description: Translation.tr("Choose where screen recordings are saved"),
            keywords: ["recording", "video", "save", "path", "folder", "directory", "destination"]
        },
        {
            pageIndex: 6, pageName: root.pages[6].name,
            section: Translation.tr("Screen Snipping, OCR & Lens"),
            label: Translation.tr("Screenshots folder"),
            description: Translation.tr("Choose where Alis screenshots are saved"),
            keywords: ["screenshot", "snip", "capture", "save", "path", "folder", "directory", "destination"]
        },
        {
            pageIndex: 24, pageName: root.pages[24].name,
            section: Translation.tr("Get started"),
            label: Translation.tr("AI"),
            description: Translation.tr("Providers, models, behavior and voice input for the assistant"),
            keywords: ["ai", "assistant", "chat", "llm", "sidebar", "gemini", "ollama", "openai", "claude", "mistral"]
        },
        {
            pageIndex: 24, pageName: root.pages[24].name,
            section: Translation.tr("Prompt & Rules"),
            label: Translation.tr("Prompt & Rules"),
            description: Translation.tr("Custom instructions for the AI assistant"),
            keywords: ["ai", "prompt", "system", "instructions", "custom", "assistant", "personality"]
        },
        {
            pageIndex: 24, pageName: root.pages[24].name,
            section: Translation.tr("Providers & models"),
            label: Translation.tr("Providers & models"),
            description: Translation.tr("Add Ollama, OpenRouter, Gemini, Groq or any compatible endpoint"),
            keywords: ["ai", "provider", "model", "api", "key", "endpoint", "ollama", "openrouter", "gemini", "groq", "local", "add"]
        },
        {
            pageIndex: 24, pageName: root.pages[24].name,
            section: Translation.tr("Tool Mode & Safety"),
            label: Translation.tr("Tool Mode & Safety"),
            description: Translation.tr("Default tool mode (functions, search) and creativity"),
            keywords: ["ai", "tool", "functions", "search", "temperature", "creativity"]
        },
        {
            pageIndex: 24, pageName: root.pages[24].name,
            section: Translation.tr("Get started"),
            label: Translation.tr("Voice input"),
            description: Translation.tr("Dictate messages to the assistant and voice search duration"),
            keywords: ["voice", "mic", "microphone", "dictate", "speech", "transcribe", "recording"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Idle, Sleep & GPU"),
            label: Translation.tr("Resource poll"),
            description: Translation.tr("Polling interval for CPU/RAM/disk monitor"),
            keywords: ["resources", "cpu", "memory", "ram", "disk", "interval", "poll", "monitor"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Weather & Search"),
            label: Translation.tr("Weather & Search"),
            description: Translation.tr("Weather units, GPS, city, search engine and prefix configuration"),
            keywords: ["weather", "gps", "city", "fahrenheit", "celsius", "temperature", "units", "search", "prefix", "engine", "web", "google", "app", "launcher"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Weather & Search"),
            label: Translation.tr("Package actions in Search"),
            description: Translation.tr("Package, setup and custom quick actions and non-app launcher delay"),
            keywords: ["search", "package", "setup", "custom", "actions", "delay", "launcher", "nonAppResultDelay"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Idle, Sleep & GPU"),
            label: Translation.tr("Idle, Sleep & GPU"),
            description: Translation.tr("Screen off, lock and suspend timeouts"),
            keywords: ["idle", "power", "screen", "off", "lock", "suspend", "sleep", "timeout"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Updates"),
            label: Translation.tr("Alis Shell Updates"),
            description: Translation.tr("System package updates and Alis shell update checks"),
            keywords: ["updates", "shell", "system", "pacman", "paru", "yay", "git", "check"]
        },
        {
            pageIndex: 7, pageName: root.pages[7].name,
            section: Translation.tr("Updates"),
            label: Translation.tr("Update command"),
            description: Translation.tr("Custom command run for system package updates"),
            keywords: ["update", "command", "updates", "system", "pacman", "paru", "yay", "upgrade", "terminal"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Night Light & Eye Comfort"),
            label: Translation.tr("Night Light"),
            description: Translation.tr("Blue light filter, color temperature and automatic schedule"),
            keywords: ["night", "light", "blue", "filter", "color", "temperature", "warm", "redshift", "schedule", "sunset", "sunrise"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Default Applications"),
            label: Translation.tr("Default Applications"),
            description: Translation.tr("Preferred terminal, browser, editor, file manager and system utilities"),
            keywords: ["apps", "applications", "terminal", "browser", "editor", "file", "manager", "explorer", "flatpak", "flathub", "default", "xdg", "mime"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Default Applications"),
            label: Translation.tr("Default Terminal"),
            description: Translation.tr("Terminal used by shell actions, tools, keybinds, and package commands"),
            keywords: ["terminal", "kitty", "foot", "ghostty", "alacritty", "wezterm", "konsole", "default", "apps"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Default Applications"),
            label: Translation.tr("Default Web Browser"),
            description: Translation.tr("Web browser for links, search actions and web apps (Native & Flatpak)"),
            keywords: ["browser", "web", "firefox", "zen", "chromium", "brave", "flatpak", "flathub", "xdg", "default"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Default Applications"),
            label: Translation.tr("Default Code / Text Editor"),
            description: Translation.tr("Text and code editor for config files and quick edits"),
            keywords: ["editor", "code", "text", "zed", "vscode", "codium", "kate", "neovide", "flatpak", "default"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Default Applications"),
            label: Translation.tr("Default File Manager"),
            description: Translation.tr("File manager for folders, downloads and Super+E"),
            keywords: ["file", "manager", "explorer", "folders", "nautilus", "dolphin", "thunar", "nemo", "flatpak", "default"]
        },
        {
            pageIndex: 25, pageName: root.pages[25].name,
            section: Translation.tr("App Color Generation"),
            label: Translation.tr("App Color Generation"),
            description: Translation.tr("Wallpaper-based app and terminal color theming"),
            keywords: ["color", "generation", "theming", "wallpaper", "material you", "palette", "gtk", "qt", "spotify"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Color Themes"),
            label: Translation.tr("Palette type"),
            description: Translation.tr("Material You palette algorithm variant"),
            keywords: ["palette", "type", "scheme", "content", "expressive", "fidelity", "tonal", "spot", "monochrome"]
        },
        {
            pageIndex: 25, pageName: root.pages[25].name,
            section: Translation.tr("Cava & Spectrum Options"),
            label: Translation.tr("Cava & Spectrum Options"),
            description: Translation.tr("Theme, vibrant or album-art palettes for internal visualizers and standalone cava"),
            keywords: ["cava", "visualizer", "spectrum", "width", "equalizer width", "cava width", "audio", "palette", "vibrant", "saturated", "album", "cover", "sensitivity", "bars", "framerate", "stereo", "wave", "opacity", "reset"]
        },
        {
            pageIndex: 4, pageName: root.pages[4].name,
            section: Translation.tr("Scheme Variant & Terminals"),
            label: Translation.tr("Terminal color adjustments"),
            description: Translation.tr("Fine-tune terminal theme colors"),
            keywords: ["terminal", "color", "saturation", "brightness", "harmony", "adjustment"]
        },
        {
            pageIndex: 25, pageName: root.pages[25].name,
            section: Translation.tr("Blur, Glass & Power"),
            label: Translation.tr("Low power effects"),
            description: Translation.tr("Reduce resource usage for low-end hardware"),
            keywords: ["performance", "low", "power", "mode", "reduce", "battery", "laptop"]
        },
        {
            pageIndex: 25, pageName: root.pages[25].name,
            section: Translation.tr("Blur, Glass & Power"),
            label: Translation.tr("Allow compositor blur"),
            description: Translation.tr("Allow exact shaped blur regions on supported Niri surfaces"),
            keywords: ["performance", "native", "blur", "niri", "gpu", "compositor", "glass"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Touchpad"),
            label: Translation.tr("Touchpad scroll speed"),
            description: Translation.tr("Touchpad and mouse scroll speed"),
            keywords: ["scroll", "touchpad", "mouse", "speed", "fast", "slow", "sensitivity"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Panels & Switcher"),
            label: Translation.tr("Alt+Tab Switcher"),
            description: Translation.tr("Waffle window switcher style, thumbnails and behavior"),
            keywords: ["waffle", "alt", "tab", "switcher", "windows", "thumbnails", "carousel"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Taskbar"),
            label: Translation.tr("Taskbar"),
            description: Translation.tr("Windows 11 style taskbar settings"),
            keywords: ["waffle", "taskbar", "windows", "bottom", "tray"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Panels & Switcher"),
            label: Translation.tr("Start Menu"),
            description: Translation.tr("Start menu size and behavior"),
            keywords: ["waffle", "start", "menu", "apps", "pinned"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Panels & Switcher"),
            label: Translation.tr("Widgets Panel"),
            description: Translation.tr("Widgets panel settings"),
            keywords: ["waffle", "widgets", "panel", "weather", "calendar"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Style"),
            label: Translation.tr("Theming"),
            description: Translation.tr("Waffle Material colors, font family and scale"),
            keywords: ["waffle", "style", "theme", "theming", "font", "material"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Wallpaper"),
            label: Translation.tr("Wallpaper"),
            description: Translation.tr("Waffle-specific wallpaper and backdrop settings"),
            keywords: ["waffle", "background", "wallpaper", "backdrop", "effects"]
        },
        {
            pageIndex: 11, pageName: root.pages[11].name,
            section: Translation.tr("Wallpaper"),
            label: Translation.tr("Hide main wallpaper in fullscreen"),
            description: Translation.tr("Hide the Waffle wallpaper while keeping the Task View backdrop available"),
            keywords: ["waffle", "fullscreen", "wallpaper", "background", "gaming", "performance", "task view", "backdrop", "hide"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Displays"),
            label: Translation.tr("Displays"),
            description: Translation.tr("Monitor configuration and display outputs"),
            keywords: ["display", "monitor", "output", "screen", "resolution", "refresh", "rate"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Touchpad"),
            label: Translation.tr("Touchpad"),
            description: Translation.tr("Touchpad gestures, tap and scroll"),
            keywords: ["touchpad", "tap", "scroll", "gesture", "natural", "click", "input"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Mouse"),
            label: Translation.tr("Mouse"),
            description: Translation.tr("Mouse acceleration, focus follows mouse and cursor theme"),
            keywords: ["mouse", "acceleration", "speed", "pointer", "input", "focus", "cursor", "theme", "size"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Trackpoint"),
            label: Translation.tr("Trackpoint"),
            description: Translation.tr("Trackpoint speed and acceleration"),
            keywords: ["trackpoint", "speed", "acceleration", "thinkpad", "input"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Keyboard"),
            label: Translation.tr("Keyboard"),
            description: Translation.tr("Keyboard layout, mod keys and workspace auto-back-and-forth"),
            keywords: ["input", "keyboard", "layout", "workspace", "auto", "back", "forth", "mod"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Tiling & Columns"),
            label: Translation.tr("Tiling & Columns"),
            description: Translation.tr("Window gaps, default column width and preset column widths"),
            keywords: ["gap", "gaps", "window", "column", "display", "width", "default", "layout", "proportion"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Borders, Focus Ring & Shadow"),
            label: Translation.tr("Borders, Focus Ring & Shadow"),
            description: Translation.tr("Window border, focus ring and shadow appearance"),
            keywords: ["border", "window", "focus", "ring", "shadow", "active", "inactive", "color", "width"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Window Chrome & Struts"),
            label: Translation.tr("Window Chrome & Struts"),
            description: Translation.tr("Reserved screen edge space for panels and recent windows switcher"),
            keywords: ["struts", "edge", "space", "panel", "reserved", "left", "right", "top", "bottom"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Window Rules"),
            label: Translation.tr("Window Rules"),
            description: Translation.tr("Corner radius, inactive opacity and window geometry clipping"),
            keywords: ["clip", "window", "workspace", "bounds", "corner", "radius", "opacity", "rules"]
        },
        {
            pageIndex: 12, pageName: root.pages[12].name,
            section: Translation.tr("Motion & Animations"),
            label: Translation.tr("Motion & Animations"),
            description: Translation.tr("Global animation slowdown and individual compositor animations"),
            keywords: ["animation", "toggle", "enable", "disable", "compositor", "transition", "slowdown", "liquid", "droplet", "abyss"]
        },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Monitors & Arrangement"), label: Translation.tr("Monitors & Arrangement"), description: Translation.tr("Drag displays to match the physical layout of your desk"), keywords: ["monitor", "display", "arrange", "layout", "position", "drag", "niri", "output", "screen", "snap"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Displays & Monitors"), label: Translation.tr("HDMI & Projection"), description: Translation.tr("External HDMI/DP projection modes, hotplug behavior, mirror scaling and HDMI audio"), keywords: ["hdmi", "displayport", "external", "monitor", "tv", "projector", "projection", "mirror", "duplicate", "extend", "audio", "hotplug", "wl-mirror", "screencast"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Displays & Monitors"), label: Translation.tr("Wireless Display"), description: Translation.tr("Miracast and Chromecast discovery, encoder preference, audio routing and setup self-heal"), keywords: ["wireless", "display", "miracast", "chromecast", "cast", "tv", "p2p", "mdns", "avahi", "firewall", "ufw", "encoder", "x264", "screencast", "repair"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Windows & Tiling"), label: Translation.tr("App Window Rules"), description: Translation.tr("Assign apps to workspaces, monitors, floating mode, opacity or privacy"), keywords: ["niri", "window-rule", "window", "rule", "app", "floating", "maximized", "workspace", "screencast", "opacity", "kdl"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Windows & Tiling"), label: Translation.tr("Named Workspaces"), description: Translation.tr("Create, reorder and pin persistent Niri workspaces to monitors"), keywords: ["niri", "workspace", "named", "monitor", "output", "open-on-output", "kdl"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Windows & Tiling"), label: Translation.tr("Layer Rules"), description: Translation.tr("Control layer-shell surfaces, overview backdrop and screen-capture privacy"), keywords: ["niri", "layer-rule", "layer", "namespace", "backdrop", "screencast", "wallpaper"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Windows & Tiling"), label: Translation.tr("Compositor Core & Config"), description: Translation.tr("Prefer no CSD, screenshot path, hotkey overlay, clipboard and KDL validation"), keywords: ["niri", "csd", "prefer-no-csd", "screenshot", "clipboard", "primary", "hotkey", "overlay", "xdg", "validate", "kdl"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Windows & Tiling"), label: Translation.tr("Environment Variables"), description: Translation.tr("Manage Niri session environment variables for Wayland and Electron apps"), keywords: ["niri", "environment", "env", "wayland", "electron", "ozone", "qt", "kdl"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Windows & Tiling"), label: Translation.tr("Tab indicator"), description: Translation.tr("Configure tab indicator position, width, gap and corner radius"), keywords: ["niri", "tab", "indicator", "tabbed", "column", "preset", "width", "mod+r"] },
        { pageIndex: 12, pageName: root.pages[12].name, section: Translation.tr("Input"), label: Translation.tr("Gestures & Hot Corners"), description: Translation.tr("Configure Niri overview hot corners and pointer warp mode"), keywords: ["niri", "gesture", "hot", "corner", "corners", "overview", "warp", "cursor", "idle"] },
        { pageIndex: 33, pageName: root.pages[33].name, section: Translation.tr("Popups"), label: Translation.tr("Notification surfaces and OSD indicators"), description: Translation.tr("Choose which monitors show transient notifications, the notification center and OSD feedback"), keywords: ["monitor", "visibility", "notifications", "center", "history", "osd", "popups", "secondary", "workspace"] },
        {
            pageIndex: 33, pageName: root.pages[33].name,
            section: Translation.tr("Popups"),
            label: Translation.tr("OSD timeout"),
            description: Translation.tr("How long the volume, brightness and media OSD stays visible"),
            keywords: ["osd", "volume", "brightness", "media", "timeout", "duration"]
        },
        {
            pageIndex: 33, pageName: root.pages[33].name,
            section: Translation.tr("Popups"),
            label: Translation.tr("Media OSD"),
            description: Translation.tr("Control explicit media feedback; automatic changes stay hidden during games"),
            keywords: ["osd", "media", "music", "player", "shortcuts", "track", "fullscreen", "game", "automatic", "skip"]
        },
        {
            pageIndex: 33, pageName: root.pages[33].name,
            section: Translation.tr("Popups"),
            label: Translation.tr("On-screen display"),
            description: Translation.tr("Volume and brightness OSD settings"),
            keywords: ["osd", "on", "screen", "display", "volume", "brightness"]
        },
        { pageIndex: 22, pageName: root.pages[22].name, section: Translation.tr("Dashboard"), label: Translation.tr("Dashboard"), description: Translation.tr("Centered welcome hub panel with configurable widgets"), keywords: ["dashboard", "hub", "welcome", "panel", "home", "greeting"] },
        { pageIndex: 22, pageName: root.pages[22].name, section: Translation.tr("Dashboard"), label: Translation.tr("Panel width"), description: Translation.tr("Dashboard width as a percentage of the screen"), keywords: ["dashboard", "width", "size", "ratio", "screen"] },
        { pageIndex: 22, pageName: root.pages[22].name, section: Translation.tr("Dashboard"), label: Translation.tr("Panel height"), description: Translation.tr("Dashboard height as a percentage of the screen"), keywords: ["dashboard", "height", "size", "ratio", "screen", "scroll"] },
        { pageIndex: 22, pageName: root.pages[22].name, section: Translation.tr("Dashboard"), label: Translation.tr("GitHub username"), description: Translation.tr("GitHub user for the contributions heatmap widget"), keywords: ["dashboard", "github", "contributions", "heatmap", "username", "activity"] },
        { pageIndex: 22, pageName: root.pages[22].name, section: Translation.tr("Canvas & Media Popups"), label: Translation.tr("Canvas & Media Popups"), description: Translation.tr("Dashboard canvas grid style and media popup placement"), keywords: ["dashboard", "widgets", "modules", "canvas", "grid", "snap", "resize", "move", "weather", "media", "calendar"] },
        { pageIndex: 38, pageName: root.pages[38].name, section: Translation.tr("Alis Files"), label: Translation.tr("Alis Files"), description: Translation.tr("Integrated GTK4 file manager, overlay mode, layout and keybindings"), keywords: ["alis files", "files", "file manager", "explorer", "split", "vim", "git", "thumbnails", "integration"] },
        { pageIndex: 38, pageName: root.pages[38].name, section: Translation.tr("Local Music"), label: Translation.tr("Local Music"), description: Translation.tr("Dashboard music page, MPD connection and library folder"), keywords: ["dashboard", "music", "local", "mpd", "host", "port", "library", "folder", "lyrics", "genre"] },
        { pageIndex: 38, pageName: root.pages[38].name, section: Translation.tr("Spaced Repetition"), label: Translation.tr("Spaced Repetition"), description: Translation.tr("Vocabulary flashcards, SM-2+ scheduling, daily limits, CEFR extraction and auto-syntax"), keywords: ["dashboard", "spaced", "repetition", "vocabulary", "flashcards", "anki", "nexus", "cefr", "sm2", "study", "language", "english", "german", "memory"] },
        { pageIndex: 38, pageName: root.pages[38].name, section: Translation.tr("Spaced Repetition"), label: Translation.tr("Daily limits & queue priority"), description: Translation.tr("Configure daily new cards, review limits and CEFR/due queue order"), keywords: ["spaced", "repetition", "daily", "limit", "new", "review", "queue", "priority", "cefr", "boost", "leech"] },
        { pageIndex: 38, pageName: root.pages[38].name, section: Translation.tr("Exercises Tracker"), label: Translation.tr("Exercises Tracker"), description: Translation.tr("Workouts, weekly routine split, body tracker and Weekly Planner sync"), keywords: ["exercises", "tracker", "workout", "body tracker", "fitness", "routine", "split", "planner", "nexus", "integration"] },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Portable Applications"),
            label: Translation.tr("Applications (AppImage & tar.gz)"),
            description: Translation.tr("Add and remove AppImage, zsync and tar.gz applications with desktop icons"),
            keywords: ["applications", "appimage", "zsync", "tar.gz", "tgz", "portable", "desktop", "icon", "install", "remove"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("System Utilities"),
            label: Translation.tr("System Utilities"),
            description: Translation.tr("Default tools for account management, network settings, Bluetooth, volume mixer and task manager"),
            keywords: ["utilities", "system", "network", "bluetooth", "volume", "mixer", "task", "manager", "account"]
        },
        {
            pageIndex: 39, pageName: root.pages[39].name,
            section: Translation.tr("Autostart Applications"),
            label: Translation.tr("Autostart Applications"),
            description: Translation.tr("Launch apps and monitor background user services when Alis starts"),
            keywords: ["autostart", "startup", "launch", "apps", "services", "systemd", "daemon", "boot", "discord", "steam", "telegram"]
        },
        { pageIndex: 25, pageName: root.pages[25].name, section: Translation.tr("Blur, Glass & Power"), label: Translation.tr("Default blur backend"), description: Translation.tr("Let the style choose, use wallpaper glass, compositor blur, or disable blur"), keywords: ["effects", "blur", "backend", "wallpaper", "compositor", "style", "glass"] },
        { pageIndex: 25, pageName: root.pages[25].name, section: Translation.tr("Per-area Overrides"), label: Translation.tr("Per-area Overrides"), description: Translation.tr("Override the blur backend independently for each shell area"), keywords: ["effects", "area", "bar", "dock", "panel", "island", "widget"] },
        { pageIndex: 25, pageName: root.pages[25].name, section: Translation.tr("Blur, Glass & Power"), label: Translation.tr("Reduce animations"), description: Translation.tr("Use immediate reduced-motion state changes"), keywords: ["motion", "animation", "reduce", "accessibility", "performance"] },
        { pageIndex: 40, pageName: root.pages[40].name, section: Translation.tr("Alis Desktop Shell"), label: Translation.tr("Alis Desktop Shell"), description: Translation.tr("Shell version, branch and update status"), keywords: ["about", "version", "alis", "quickshell", "branch", "updates", "info"] },
        { pageIndex: 40, pageName: root.pages[40].name, section: Translation.tr("System & Session"), label: Translation.tr("System & Session"), description: Translation.tr("Distribution, compositor, panel family, kernel, CPU and memory"), keywords: ["about", "system", "session", "niri", "kernel", "cpu", "memory", "diagnostics", "info"] },
        { pageIndex: 40, pageName: root.pages[40].name, section: Translation.tr("Quick Links"), label: Translation.tr("Quick Links"), description: Translation.tr("Shortcuts to Integrations, Keybinds, Display & Input and config folder"), keywords: ["about", "quick", "links", "integrations", "keybinds", "shortcuts", "display", "config"] }
        ]
        return _staticSearchIndex
    }
}
