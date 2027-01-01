pragma Singleton
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import "../common/PanelFamilyPolicy.js" as FamilyPolicy

/**
 * Public Settings registry facade.
 *
 * SettingsPageRegistryData keeps historical numeric gaps as null migration
 * markers only. Retired Settings components are not retained or instantiated.
 */
Singleton {
    id: root

    // Numeric compatibility gaps are defined once in SettingsPageRegistryData.
    // They remain migration inputs only and never become Settings pages.
    readonly property int retiredTlpPageIndex: 28
    readonly property int systemPageIndex: 1
    readonly property int barPageIndex: 2
    readonly property int panelsPageIndex: 23

    // Abyss is the sole active panel family.
    // Keep historical slots in the registry so stored indices remain stable.
    readonly property bool abyssFamily: true
    function isPageApplicable(index: int): bool {
        if (index < 0 || index >= root.pages.length
                || root.isHiddenLegacyIndex(index) || !root.pages[index]) return false
        if (index === 38 || index === 39 || index === 40) return true
        return ![11, 26, 32, 34].includes(index)
    }

    // Retired, missing and out-of-range persisted page IDs must not reach a
    // Loader. Use the same live Panels page as the legacy-index migration.
    function safePageIndex(index: int): int {
        if (index === 0)
            return root.isPageApplicable(root.barPageIndex) ? root.barPageIndex : 4
        if (index === 5 || index === 10 || index === 11 || index === 16 || index === 22)
            return root.panelsPageIndex
        if (index === 13 && root.isPageApplicable(40))
            return 40
        if (index === 26 || index === 32 || index === 34)
            return root.barPageIndex
        if (index === 8)
            return 25
        if (index === 9)
            return root.isPageApplicable(6) ? 6 : (root.isPageApplicable(root.barPageIndex) ? root.barPageIndex : 4)
        if (index === 14)
            return root.isPageApplicable(12) ? 12 : (root.isPageApplicable(root.barPageIndex) ? root.barPageIndex : 4)
        if (index === 15)
            return root.isPageApplicable(12) ? 12 : (root.isPageApplicable(root.barPageIndex) ? root.barPageIndex : 4)
        if (index === 17)
            return 39
        if (root.isPageApplicable(index)) return index
        return root.isPageApplicable(root.barPageIndex) ? root.barPageIndex : 4
    }

    // Stable route keys survive page reordering and legacy numeric slot
    // retirement. The active Settings chrome navigates inside its own window
    // instead of spawning a second instance when a related-settings link runs.
    signal navigateRequested(int pageIndex, string section)
    signal homeRequested()
    function pageIndexForKey(key: string): int {
        const value = String(key ?? "").trim()
        if (!value) return -1
        if (value === "about") return root.isPageApplicable(40) ? 40 : -1
        if (value === "autostart" || value === "applications") return 39
        if (value === "advanced") return 25
        if (value === "widgets" || value === "monitors") return 12
        if (value === "panels" || value === "modules") return root.isPageApplicable(root.panelsPageIndex) ? root.panelsPageIndex : -1
        if (value === "dashboard" || value === "dock") return -1
        if (value === "edgebars" || value === "corners") return root.isPageApplicable(41) ? 41 : -1
        if (value === "overview") return root.isPageApplicable(29) ? 29 : -1
        if (root.abyssFamily && ["shell-layout","bar"].includes(value)) return root.barPageIndex
        return root.pages.findIndex((page, index) => page?.key === value
            && page?.devNavigationHidden !== true
            && root.isPageApplicable(index))
    }
    function navigateToKey(key: string, section: string): bool {
        const normalizedKey = String(key ?? "").trim().toLowerCase()
        if (normalizedKey === "home") {
            root.homeRequested()
            return true
        }
        if (normalizedKey === "shortcuts" || normalizedKey === "keybinds")
            return typeof root.openKeybindsPopup === "function" ? root.openKeybindsPopup() : false
        if (normalizedKey === "abyss-layout" || normalizedKey === "abyss-edit-layout" || normalizedKey === "dock")
            return typeof root.openAbyssLayoutEditor === "function" ? root.openAbyssLayoutEditor() : false
        if (normalizedKey === "dashboard" || normalizedKey === "dashboard-edit")
            return typeof root.openDashboardEditor === "function" ? root.openDashboardEditor() : false
        // Resolve moved Services sections before a lazy page is loaded. An old
        // deep link must not depend on that page's retired search controls.
        const label = String(section ?? "").toLowerCase()
        const integration = key === "services" && (label.includes("todo")
            || label.includes("to-do") || label.includes("nexus")
            || label.includes("zettelkasten") || label.includes("quick note"))
        const optionalPower = key === "system" && (label.includes("tlp") || label.includes("fan")
            || label.includes("cooling") || label.includes("thermal"))
        const defaultApps = (key === "compositor" && (label.includes("application") || label.includes("default app")))
            || (key === "modules" && (label === "terminal" || label.includes("default terminal")))
        const windowsTab = key === "modules" && (label.includes("alt") || label.includes("switcher") || label.includes("mru"))
        const targetKey = defaultApps ? "default-apps" : (windowsTab ? "compositor" : (integration || optionalPower ? "integrations" : key))
        const targetSection = defaultApps ? "" : (windowsTab ? "windows" : String(section ?? ""))
        const index = root.pageIndexForKey(targetKey)
        if (index < 0) return false
        const route = FamilyPolicy.settingsRoute(Config.options?.panelFamily, index,
            !targetSection
                ? (targetKey === "autostart" ? "autostart"
                    : (root.abyssFamily ? ({"shell-layout":"surface",bar:"bar"}[targetKey] ?? "") : ""))
                : targetSection)
        const targetIndex = typeof root.isPageApplicable === "function"
            ? (root.isPageApplicable(route.pageIndex) ? route.pageIndex : root.safePageIndex(route.pageIndex))
            : route.pageIndex
        root.navigateRequested(targetIndex, route.section)
        return true
    }
    function openKeybindsPopup(): bool {
        const pendingAction = String(AppLauncher.pendingShortcutAction ?? "")
        const pendingLabel = String(AppLauncher.pendingShortcutLabel ?? "")
        if (Quickshell.env("ALIS_STANDALONE_WINDOW") === "1") {
            AppLauncher.clearPendingShortcut()
            Quickshell.execDetached([
                Quickshell.shellPath("scripts/alis"),
                "cheatsheet", "openKeybinds",
                pendingAction,
                pendingLabel
            ])
            return true
        }
        if (Persistent.states?.cheatsheet)
            Persistent.states.cheatsheet.tabIndex = 0
        if (GlobalStates.settingsOverlayOpen)
            GlobalStates.settingsOverlayOpen = false
        GlobalStates.cheatsheetOpen = true
        return true
    }
    function openAbyssLayoutEditor(): bool {
        if (Quickshell.env("ALIS_STANDALONE_WINDOW") === "1") {
            Quickshell.execDetached([
                Quickshell.shellPath("scripts/alis"),
                "abyss", "editLayout"
            ])
            return true
        }
        if (GlobalStates.settingsOverlayOpen)
            GlobalStates.settingsOverlayOpen = false
        if (typeof GlobalStates.startAbyssEditing === "function") {
            GlobalStates.startAbyssEditing()
            return true
        }
        GlobalStates.abyssEditing = true
        return true
    }
    function openDashboardEditor(): bool {
        if (Quickshell.env("ALIS_STANDALONE_WINDOW") === "1") {
            Quickshell.execDetached([
                Quickshell.shellPath("scripts/alis"),
                "dashboard", "edit"
            ])
            return true
        }
        if (GlobalStates.settingsOverlayOpen)
            GlobalStates.settingsOverlayOpen = false
        GlobalStates.dashboardEditRequested = true
        GlobalStates.dashboardOpen = true
        return true
    }
    function invokeSearchAction(actionKey: string): bool {
        const normalized = String(actionKey ?? "").trim().toLowerCase()
        if (normalized === "shortcuts" || normalized === "keybinds")
            return root.openKeybindsPopup()
        if (normalized === "abyss-layout" || normalized === "abyss-edit-layout")
            return root.openAbyssLayoutEditor()
        if (normalized === "dashboard-edit" || normalized === "dashboard")
            return root.openDashboardEditor()
        return false
    }
    property bool _legacyTlpPowerRedirectPending: false
    property bool _legacyDockStyleMigrationDone: false
    property bool _legacyUiLocaleMigrationDone: false
    property bool _legacyBarCornerStyleMigrationDone: false
    property bool _legacyBarBackgroundMigrationDone: false
    property bool _legacySidebarSurfaceMigrationDone: false
    property bool _legacyScreenEdgeShadowMigrationDone: false

    readonly property var customPageNames: SettingsPageRegistryData.customPageNames

    readonly property var pages: SettingsPageRegistryData.pages.map((page, index) => {
        if (!page)
            return null
        const base = (root.abyssFamily && index === root.barPageIndex)
            ? Object.assign({},page,{key:"abyss",name:Translation.tr("Screen Edges"),icon:"water",iconRotation:0,
                desc:Translation.tr("Perimeter frame, waves, transitions and edit stage"),
                component:"modules/settings/AbyssConfig.qml"})
            : page
        return Object.assign({}, base, { defaultName: base.name })
    })

    function isHiddenLegacyIndex(index: int): bool {
        return SettingsPageRegistryData.legacyHiddenIndexes.includes(index)
            || (root.abyssFamily && (index === 26 || index === 32 || index === 34))
    }

    readonly property var defaultCategories: SettingsPageRegistryData.defaultCategories.map(category => ({
        label:category.label,pages:category.pages.filter(index=>root.isPageApplicable(index))
    })).filter(category=>category.pages.length > 0)

    readonly property var categories: SettingsPageRegistryData.categories.map(category => ({
        label:category.label,pages:category.pages.filter(index=>root.isPageApplicable(index))
    })).filter(category=>!["More","Abyss"].includes(category.label) || category.pages.length > 0)

    readonly property var hiddenPages: SettingsPageRegistryData.hiddenPages.filter(
        index => !root.isHiddenLegacyIndex(index))

    // Canonical flat page order for shortcuts, Focus mode and search.
    // Ignores legacy hidden-page overrides now that Edit Navigation is removed.
    function navigationPageIndexes(essentialOnly = false): var {
        const order = []
        const seen = new Set()
        for (const category of root.defaultCategories) {
            for (const index of category.pages) {
                const page = root.pages[index]
                if (!page || seen.has(index) || !root.isPageApplicable(index)
                        || (essentialOnly && page.essential !== true))
                    continue
                seen.add(index)
                order.push(index)
            }
        }
        return order
    }

    readonly property var _arrangement: ({ groups: root.categories, hidden: root.hiddenPages })

    function _migrateLegacyPersistentPage(): void {
        if (!Persistent.ready || !Persistent.states?.settings)
            return

        const current = Number(Persistent.states.settings.iiPage ?? -1)
        if (current === 0) {
            Persistent.states.settings.iiPage = root.isPageApplicable(root.barPageIndex) ? root.barPageIndex : 4
            return
        }
        if (root.abyssFamily && (current === 26 || current === 32 || current === 34)) {
            Persistent.states.settings.iiPage = root.barPageIndex
            return
        }
        if (current === 5 || current === 10 || current === 11 || current === 16 || current === 22) {
            Persistent.states.settings.iiPage = root.panelsPageIndex
            return
        }
        if (current === 8) {
            Persistent.states.settings.iiPage = 25
            return
        }
        if (current === 9) {
            Persistent.states.settings.iiPage = 6
            return
        }
        if (current === 14 || current === 15) {
            Persistent.states.settings.iiPage = 12
            return
        }
        if (current === 17) {
            Persistent.states.settings.iiPage = 39
            return
        }
        if (current === root.retiredTlpPageIndex) {
            Persistent.states.settings.iiPage = root.systemPageIndex
            root._legacyTlpPowerRedirectPending = true
            return
        }
        if (SettingsPageRegistryData.legacyHiddenIndexes.includes(current)) {
            Persistent.states.settings.iiPage = root.panelsPageIndex
            return
        }
    }

    function _migrateLegacyDockStyle(): void {
        if (root._legacyDockStyleMigrationDone || !Config.ready)
            return

        root._legacyDockStyleMigrationDone = true
        if ((Config.options?.dock?.style ?? "panel") !== "panel")
            Config.setNestedValue("dock.style", "panel")
    }

    function _migrateLegacyUiLocale(): void {
        if (root._legacyUiLocaleMigrationDone || !Config.ready)
            return

        root._legacyUiLocaleMigrationDone = true
        if ((Config.options?.language?.ui ?? "en_US") !== "en_US")
            Config.setNestedValue("language.ui", "en_US")
    }

    function _migrateLegacyBarCornerStyle(): void {
        if (root._legacyBarCornerStyleMigrationDone || !Config.ready)
            return

        root._legacyBarCornerStyleMigrationDone = true
        // cornerStyle is retained only as a compatibility field for persisted
        // configs. Hug is the sole supported Classic Bar surface geometry.
        if ((Config.options?.bar?.cornerStyle ?? 0) !== 0)
            Config.setNestedValue("bar.cornerStyle", 0)
    }

    function _migrateLegacyBarBackground(): void {
        if (root._legacyBarBackgroundMigrationDone || !Config.ready)
            return

        root._legacyBarBackgroundMigrationDone = true
        // The supported Hug Bar is a structural connected surface. A legacy
        // transparent-bar value removes both its endpoint shoulders and the
        // shared inward shadow, leaving popups visually detached.
        if (!(Config.options?.bar?.showBackground ?? true))
            Config.setNestedValue("bar.showBackground", true)
    }

    function _migrateLegacySidebarSurface(): void {
        if (root._legacySidebarSurfaceMigrationDone || !Config.ready)
            return

        root._legacySidebarSurfaceMigrationDone = true
        // Panel is the sole public Sidebar surface for v1.0. Keep the old
        // fields readable so persisted configs load, then normalize them away.
        if ((Config.options?.sidebar?.style ?? "panel") !== "panel")
            Config.setNestedValue("sidebar.style", "panel")
        if (Config.options?.sidebar?.cardStyle ?? false)
            Config.setNestedValue("sidebar.cardStyle", false)
        if ((Config.options?.sidebar?.right?.headerStyle ?? "classic") !== "classic")
            Config.setNestedValue("sidebar.right.headerStyle", "classic")
        if ((Config.options?.sidebar?.quickToggles?.style ?? "classic") !== "classic")
            Config.setNestedValue("sidebar.quickToggles.style", "classic")
    }

    function _migrateLegacyScreenEdgeShadow(): void {
        if (root._legacyScreenEdgeShadowMigrationDone || !Config.ready)
            return

        root._legacyScreenEdgeShadowMigrationDone = true
        const size = Number(Config.options?.appearance?.screenEdge?.shadow?.size ?? 15)
        const opacity = Number(Config.options?.appearance?.screenEdge?.shadow?.opacity ?? 0.70)

        // 12px / 24% was Alis' provisional shadow and is too weak to read on
        // dark wallpapers. Migrate only that exact legacy pair; any user-tuned
        // value is preserved. Caelestia's current ContentWindow uses blurMax=15
        // with 0.7 shadow alpha.
        if (size === 12 && Math.abs(opacity - 0.24) < 0.001) {
            Config.setNestedValue("appearance.screenEdge.shadow.size", 15)
            Config.setNestedValue("appearance.screenEdge.shadow.opacity", 0.70)
        }
    }

    function consumeLegacyTlpPowerRedirect(): bool {
        if (!root._legacyTlpPowerRedirectPending)
            return false
        root._legacyTlpPowerRedirectPending = false
        return true
    }

    function iconForPage(idx) {
        return (idx >= 0 && idx < root.pages.length)
            ? (root.pages[idx]?.icon || "settings") : "settings"
    }

    function searchIndex(): var {
        return SettingsPageRegistryData.searchIndex()
            .filter(entry => !root.isHiddenLegacyIndex(entry.pageIndex))
            .filter(entry => !(root.abyssFamily && entry.pageIndex === root.barPageIndex
                && (entry.section === Translation.tr("Appearance & Layout")
                    || entry.section === Translation.tr("Behavior & clock")
                    || (entry.section === Translation.tr("Modules") && entry.label === Translation.tr("Weather")))))
            .map(entry => {
                let adapted = entry
                if (root.abyssFamily && entry.pageIndex === root.barPageIndex) {
                    if (entry.section === Translation.tr("Modules"))
                        adapted = Object.assign({}, entry, { section: Translation.tr("Quick Actions") })
                }
                const route = FamilyPolicy.settingsRoute(Config.options?.panelFamily, adapted.pageIndex, adapted.section)
                const targetIndex = root.isPageApplicable(route.pageIndex)
                    ? route.pageIndex
                    : root.safePageIndex(route.pageIndex)
                if (targetIndex !== adapted.pageIndex || route.section !== adapted.section)
                    return Object.assign({}, adapted, route, {
                        pageIndex: targetIndex,
                        pageName: root.pages[targetIndex]?.name ?? Translation.tr("Screen Edges")
                    })
                if (root.abyssFamily && adapted.pageIndex === root.barPageIndex)
                    return Object.assign({}, adapted, { pageName: root.pages[root.barPageIndex]?.name ?? Translation.tr("Screen Edges") })
                return adapted
            }).concat([
                {
                    pageIndex: -1,
                    actionKey: "keybinds",
                    icon: "keyboard",
                    pageName: Translation.tr("Cheatsheet"),
                    section: Translation.tr("Quick Jump"),
                    label: Translation.tr("Keyboard Shortcuts & Keybinds"),
                    description: Translation.tr("Open the interactive Keybinds popup to view, search, and edit Niri shortcuts"),
                    keywords: ["keybinds", "keybind", "shortcuts", "shortcut", "hotkeys", "hotkey", "bindings", "cheatsheet", "niri", "keys"]
                },
                {
                    pageIndex: -1,
                    actionKey: "dashboard-edit",
                    icon: "space_dashboard",
                    pageName: Translation.tr("Dashboard"),
                    section: Translation.tr("Quick Jump"),
                    label: Translation.tr("Dashboard & Edit Widgets"),
                    description: Translation.tr("Open Dashboard Edit Widgets to customize tabs, icons, layout, grid, size, card opacity and header"),
                    keywords: ["dashboard", "widgets", "canvas", "grid", "snap", "width", "height", "opacity", "github", "subtitle", "tab icon", "edit widgets", "default tab"]
                }
            ], root.abyssFamily ? [
                {
                    pageIndex: -1,
                    actionKey: "abyss-layout",
                    icon: "dashboard_customize",
                    pageName: Translation.tr("Edit Desktop"),
                    section: Translation.tr("Quick Jump"),
                    label: Translation.tr("Edit Desktop, Widgets & Wallpaper"),
                    description: Translation.tr("Open Edit Desktop to arrange screen edge modules, desktop widgets, wallpaper, and auto-hide rules"),
                    keywords: ["edit desktop", "desktop", "widgets", "wallpaper", "auto hide", "auto-hide", "autohide", "bar hide", "hide bar", "hide module", "edit layout", "edit abyss layout", "screen edge", "push windows", "corner wrap", "island", "island module", "detached"]
                },
                {
                    pageIndex: -1,
                    actionKey: "abyss-layout",
                    icon: "call_to_action",
                    pageName: Translation.tr("Edit Desktop"),
                    section: Translation.tr("Dock"),
                    label: Translation.tr("Dock settings"),
                    description: Translation.tr("Configure dock size, running apps, indicators and visibility in Edit Desktop"),
                    keywords: ["dock", "height", "icon size", "show on desktop", "running apps", "tint", "indicators", "autohide"]
                },
                {
                    pageIndex: -1,
                    actionKey: "abyss-layout",
                    icon: "filter_alt",
                    pageName: Translation.tr("Edit Desktop"),
                    section: Translation.tr("Media"),
                    label: Translation.tr("Filter duplicate players"),
                    description: Translation.tr("Filter duplicate MPRIS media players in the Media module"),
                    keywords: ["media", "popup", "dock", "music", "player", "duplicate", "filter"]
                }
            ] : [])
    }

    Component.onCompleted: {
        root._migrateLegacyPersistentPage()
        root._migrateLegacyDockStyle()
        root._migrateLegacyUiLocale()
        root._migrateLegacyBarCornerStyle()
        root._migrateLegacyBarBackground()
        root._migrateLegacySidebarSurface()
        root._migrateLegacyScreenEdgeShadow()
    }

    Connections {
        target: Persistent
        function onReadyChanged(): void {
            if (Persistent.ready)
                root._migrateLegacyPersistentPage()
        }
    }

    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready) {
                root._migrateLegacyDockStyle()
                root._migrateLegacyUiLocale()
                root._migrateLegacyBarCornerStyle()
                root._migrateLegacyBarBackground()
                root._migrateLegacySidebarSurface()
                root._migrateLegacyScreenEdgeShadow()
            }
        }
    }
}
