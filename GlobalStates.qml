pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import "modules/common/PanelFamilyPolicy.js" as FamilyPolicy
import qs.services
import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

Singleton {
    id: root
    // Shell entry animation gate — starts false, set true after delay so panels slide in
    property bool shellEntryReady: false
    // Deferred panel loading gate — non-critical panels wait for this before activating
    property bool deferredPanelsReady: false
    // Captured once per shell root at Config.ready: only a cold Abyss/Niri
    // session should perform the empirically validated perimeter recreation.
    // Cleared before the recreation, and on manual family changes.
    property bool abyssColdPerimeterRecreatePending: false
    property bool abyssPerimeterActive: false
    // Startup lifecycle — singleton preserves one-shot state across hot reloads.
    property bool bootGreetingOpen: false
    property bool bootGreetingDone: false
    property bool startupLockDone: false
    property bool barOpen: true
    // Each connected Bar popup holds its output's auto-hide Bar until its
    // retract animation finishes. A keyed lease keeps simultaneous popups on
    // different outputs from releasing one another's hold.
    property int _nextBarPopupLeaseId: 0
    property var _barPopupHoverLeases: ({})

    function allocateBarPopupHoverLease(): int {
        root._nextBarPopupLeaseId++
        return root._nextBarPopupLeaseId
    }

    function setBarPopupHoverLease(leaseId: int, outputName: string, held: bool): void {
        if (leaseId <= 0)
            return
        const key = String(leaseId)
        const name = held ? String(outputName ?? "") : ""
        const previous = root._barPopupHoverLeases[key] ?? ""
        if (previous === name)
            return
        const next = Object.assign({}, root._barPopupHoverLeases)
        if (name.length > 0)
            next[key] = name
        else
            delete next[key]
        root._barPopupHoverLeases = next
    }

    function barPopupHoverHeld(outputName: string): bool {
        const name = String(outputName ?? "")
        if (!name)
            return false
        const leases = root._barPopupHoverLeases
        for (const key in leases) {
            if (leases[key] === name)
                return true
        }
        return false
    }
    property bool sidebarLeftOpen: false
    property string sidebarLeftTargetOutput: ""
    // Hover/clickless opens are leases, not sticky semantic opens. Abyss uses
    // this to slide a sidebar away after the pointer leaves while shortcuts,
    // clicks and IPC keep their existing explicit lifetime.
    property bool sidebarLeftTransient: false
    property bool sidebarLeftExpanded: false
    // A left-sidebar feature requests the panel stay open through implicit closes
    // (backdrop click / focus loss) and yield keyboard focus — e.g. the InnerTune
    // device-flow login, where the user must type a code into an external browser.
    property bool sidebarLeftHoldOpen: false
    property bool aiChatDetached: false
    property bool sidebarRightOpen: false
    property string sidebarRightTargetOutput: ""
    property bool sidebarRightTransient: false
    property var _iiSidebarInputBounds: ({})

    function setSidebarInputBounds(edge: string, outputName: string, bounds: rect): void {
        const edgeKey = String(edge ?? "")
        const outKey = String(outputName ?? "")
        if (!edgeKey || !outKey)
            return
        const mapKey = `${edgeKey}:${outKey}`
        const current = root._iiSidebarInputBounds ?? ({})
        const existing = current[mapKey]
        const valid = bounds && bounds.width > 0 && bounds.height > 0
        if (!valid) {
            if (!(mapKey in current))
                return
            const next = Object.assign({}, current)
            delete next[mapKey]
            root._iiSidebarInputBounds = next
            return
        }
        if (existing && existing.x === bounds.x && existing.y === bounds.y
                && existing.width === bounds.width && existing.height === bounds.height)
            return
        const next = Object.assign({}, current)
        next[mapKey] = Qt.rect(bounds.x, bounds.y, bounds.width, bounds.height)
        root._iiSidebarInputBounds = next
    }

    function sidebarInputBounds(edge: string, outputName: string): rect {
        const edgeKey = String(edge ?? "")
        const outKey = String(outputName ?? "")
        if (!edgeKey || !outKey)
            return Qt.rect(0, 0, 0, 0)
        return (root._iiSidebarInputBounds ?? ({}))[`${edgeKey}:${outKey}`] ?? Qt.rect(0, 0, 0, 0)
    }
    // Material notification center: explicit opens are held independently
    // from transient bottom-right hover ownership published by the popup.
    property bool notificationCenterExplicitOpen: false
    property string notificationCenterTargetOutput: ""
    property string notificationCenterHoverOutput: ""
    readonly property bool notificationCenterAvailable:
        (Config.options?.notificationCenter?.enable ?? true)
        && ((Config.options?.panelFamily === "abyss")
            ? (Config.options?.enabledPanels ?? []).includes("abyssNotificationCenter")
            : (Config.options?.enabledPanels ?? []).includes("iiScreenCorners"))
    readonly property bool notificationCenterOpen:
        root.notificationCenterAvailable
        && (root.notificationCenterExplicitOpen
            || root.notificationCenterHoverOutput.length > 0)

    // Hover ownership is tied to a concrete output. If that monitor disappears
    // while the pointer-owned popup is alive, do not leave a stale lease that
    // keeps notificationCenterOpen true and suppresses transient toasts.
    Connections {
        target: Quickshell
        function onScreensChanged(): void {
            const hoverOutput = root.notificationCenterHoverOutput
            const connected = Quickshell.screens.map(
                screen => String(screen?.name ?? ""))
            if (hoverOutput && !connected.includes(hoverOutput))
                root.notificationCenterHoverOutput = ""

            const oldLeases = root._barPopupHoverLeases
            const nextLeases = {}
            for (const key in oldLeases) {
                if (connected.includes(oldLeases[key]))
                    nextLeases[key] = oldLeases[key]
            }
            if (Object.keys(nextLeases).length !== Object.keys(oldLeases).length)
                root._barPopupHoverLeases = nextLeases

            const obstacleKeys = Object.keys(root.abyssDesktopObstacles ?? ({}))
            for (let oi = 0; oi < obstacleKeys.length; ++oi) {
                const key = obstacleKeys[oi]
                if (!connected.includes(key))
                    root.clearAbyssDesktopObstacles(key)
            }
            const sidebarBoundsKeys = Object.keys(root._iiSidebarInputBounds ?? ({}))
            if (sidebarBoundsKeys.length > 0) {
                const nextSidebarBounds = Object.assign({}, root._iiSidebarInputBounds)
                let sidebarChanged = false
                for (let si = 0; si < sidebarBoundsKeys.length; ++si) {
                    const key = sidebarBoundsKeys[si]
                    const sep = key.indexOf(":")
                    const output = sep >= 0 ? key.slice(sep + 1) : ""
                    if (output && !connected.includes(output)) {
                        delete nextSidebarBounds[key]
                        sidebarChanged = true
                    }
                }
                if (sidebarChanged)
                    root._iiSidebarInputBounds = nextSidebarBounds
            }
            if (root.desktopEditMode && root.desktopEditTargetOutput
                    && !connected.includes(root.desktopEditTargetOutput)) {
                root.cancelDesktopEditing()
            } else if (root.abyssEditing && root.abyssEditorTargetOutput
                    && !connected.includes(root.abyssEditorTargetOutput)) {
                root.abyssEditing = false
                root.abyssEditorTargetOutput = ""
            }
        }
    }

    // Shell-lifetime ToastManager publishes itself here only as a presentation
    // bridge. Queue/debounce/cooldown ownership remains in ToastManager.
    property var toastManager: null

    property string abyssPopupKind: ""
    property bool abyssPopupTransient: false
    property string abyssPopupTargetOutput: ""
    property string abyssPopupEdge: ""
    property real abyssPopupAlong: 0
    // Dock application menus are rehosted by the same connected Abyss popup
    // body as Bar popups. The model intentionally stays runtime-only because
    // its actions are live function closures owned by DockAppButton.
    property var abyssDockMenuModel: []
    property string abyssDockMenuOwnerId: ""
    property string abyssDockMenuModuleId: ""
    property bool abyssDockMenuTriggerHovered: false
    property string abyssClipboardTargetOutput: ""
    property bool abyssEditing: false
    property string abyssEditorTargetOutput: ""
    // Unified Edit Desktop mode: combines Edit Layout (bottom/right), Edit Widgets
    // + Widget Settings (vertical left), and Change Wallpaper (top) into one stage.
    property bool desktopEditMode: false
    property bool desktopEditDiscardConfirmOpen: false
    property string desktopEditTargetOutput: ""
    property string desktopEditEntryFocus: "all" // "all" | "wallpaper" | "widgets"
    property bool stageTopDockExpanded: true
    property bool stageBottomDockExpanded: true
    property bool stageLeftDockExpanded: true
    property bool stageRightDockExpanded: true
    property bool stageTopDockVisualExpanded: true
    property bool stageBottomDockVisualExpanded: true
    property bool stageLeftDockVisualExpanded: true
    property bool stageRightDockVisualExpanded: true
    property string desktopEditFocusedDock: "" // "", "top", "left", "right", "bottom", "bottom+right"
    property bool desktopEditCompactAutoCollapsed: false
    property bool desktopWidgetPointerActive: false
    property var _animatedStageHosts: ({})
    readonly property bool _hasAnimatedStageHost: Object.keys(_animatedStageHosts).length > 0
    function setAnimatedStageHost(outputName: string, active: bool): void {
        const key = String(outputName ?? "").trim()
        if (!key)
            return
        const cur = Boolean(root._animatedStageHosts[key])
        if (cur === active)
            return
        const next = Object.assign({}, root._animatedStageHosts)
        if (active)
            next[key] = true
        else
            delete next[key]
        root._animatedStageHosts = next
        if (!active && Object.keys(next).length === 0)
            syncStageDockVisualStates()
    }
    function syncStageDockVisualStates(): void {
        if (root.stageTopDockVisualExpanded !== root.stageTopDockExpanded)
            root.stageTopDockVisualExpanded = root.stageTopDockExpanded
        if (root.stageBottomDockVisualExpanded !== root.stageBottomDockExpanded)
            root.stageBottomDockVisualExpanded = root.stageBottomDockExpanded
        if (root.stageLeftDockVisualExpanded !== root.stageLeftDockExpanded)
            root.stageLeftDockVisualExpanded = root.stageLeftDockExpanded
        if (root.stageRightDockVisualExpanded !== root.stageRightDockExpanded)
            root.stageRightDockVisualExpanded = root.stageRightDockExpanded
    }
    onStageTopDockExpandedChanged: if (!root._hasAnimatedStageHost) root.stageTopDockVisualExpanded = root.stageTopDockExpanded
    onStageBottomDockExpandedChanged: if (!root._hasAnimatedStageHost) root.stageBottomDockVisualExpanded = root.stageBottomDockExpanded
    onStageLeftDockExpandedChanged: if (!root._hasAnimatedStageHost) root.stageLeftDockVisualExpanded = root.stageLeftDockExpanded
    onStageRightDockExpandedChanged: if (!root._hasAnimatedStageHost) root.stageRightDockVisualExpanded = root.stageRightDockExpanded
    property bool _syncingUnifiedDesktopEdit: false
    property bool _desktopEditCommitBlocked: false
    signal desktopEditCommitPrepare(bool layoutAlreadySaved)
    signal desktopEditCommitRequested(bool layoutAlreadySaved)
    signal desktopEditCancelRequested()

    // Live per-output Screen Edge insets & module obstacle geometry published
    // by AbyssPerimeter while Edit Desktop / Edit Widgets is active so floating
    // per-widget controls dodge physical Screen Edges, attached/local modules,
    // corner-wrap L-bends, detached Island modules, Dock, and Companion.
    property var abyssDesktopObstacles: ({})
    property var _abyssDesktopObstaclesDigest: ({})

    function setAbyssDesktopObstacles(outputName: string, payload: var): void {
        const key = String(outputName ?? "").trim()
        if (!key)
            return
        const digest = payload ? JSON.stringify(payload) : ""
        if (root._abyssDesktopObstaclesDigest[key] === digest)
            return
        const nextDigest = Object.assign({}, root._abyssDesktopObstaclesDigest)
        const nextMap = Object.assign({}, root.abyssDesktopObstacles)
        if (!payload) {
            delete nextDigest[key]
            delete nextMap[key]
        } else {
            nextDigest[key] = digest
            nextMap[key] = payload
        }
        root._abyssDesktopObstaclesDigest = nextDigest
        root.abyssDesktopObstacles = nextMap
    }

    function clearAbyssDesktopObstacles(outputName: string): void {
        root.setAbyssDesktopObstacles(outputName, null)
    }

    function abyssDesktopObstaclesFor(outputName: string): var {
        const key = String(outputName ?? "").trim()
        if (!key)
            return null
        return root.abyssDesktopObstacles[key] ?? null
    }

    function focusDesktopEditDock(target: string): void {
        if (!root.desktopEditMode || root._syncingUnifiedDesktopEdit)
            return
        const clean = String(target ?? "")
        if (clean !== "top" && clean !== "left" && clean !== "right"
                && clean !== "bottom" && clean !== "bottom+right")
            return
        if (clean === "top" && !DesktopEditStage.wallpaperStageEnabled)
            return
        root.desktopEditFocusedDock = clean
        root.stageTopDockExpanded = (clean === "top") && DesktopEditStage.wallpaperStageEnabled
        root.stageLeftDockExpanded = (clean === "left")
        root.stageRightDockExpanded = (clean === "right" || clean === "bottom+right")
        root.stageBottomDockExpanded = (clean === "bottom" || clean === "bottom+right")
    }

    function restoreDesktopEditDocks(): bool {
        if (!root.desktopEditMode)
            return false
        if (root.desktopEditEntryFocus === "wallpaper"
                && (root.desktopEditFocusedDock.length === 0 || root.desktopEditFocusedDock === "top")
                && root.stageTopDockExpanded
                && !root.stageLeftDockExpanded
                && !root.stageRightDockExpanded
                && !root.stageBottomDockExpanded)
            return false
        if (root.desktopEditCompactAutoCollapsed) {
            const targetTop = false
            const targetLeft = root.desktopEditEntryFocus === "widgets"
            const targetRight = false
            const targetBottom = root.desktopEditEntryFocus !== "widgets"
            const matchesCompactDefault = root.stageTopDockExpanded === targetTop
                && root.stageLeftDockExpanded === targetLeft
                && root.stageRightDockExpanded === targetRight
                && root.stageBottomDockExpanded === targetBottom
            if (root.desktopEditFocusedDock.length > 0 || !matchesCompactDefault) {
                root.desktopEditFocusedDock = ""
                root.stageTopDockExpanded = targetTop
                root.stageLeftDockExpanded = targetLeft
                root.stageRightDockExpanded = targetRight
                root.stageBottomDockExpanded = targetBottom
                return true
            }
            return false
        }
        const topCollapsed = DesktopEditStage.wallpaperStageEnabled && !root.stageTopDockExpanded
        const anyCollapsed = topCollapsed || !root.stageLeftDockExpanded
            || !root.stageRightDockExpanded || !root.stageBottomDockExpanded
        if (!anyCollapsed && root.desktopEditFocusedDock.length === 0)
            return false
        root.desktopEditFocusedDock = ""
        root.stageTopDockExpanded = DesktopEditStage.wallpaperStageEnabled
        root.stageLeftDockExpanded = true
        root.stageRightDockExpanded = true
        root.stageBottomDockExpanded = true
        return true
    }

    function toggleStageDock(edge: string): void {
        const clean = String(edge ?? "")
        let wasExpanded = false
        switch (clean) {
        case "top": wasExpanded = root.stageTopDockExpanded; break
        case "bottom": wasExpanded = root.stageBottomDockExpanded; break
        case "left": wasExpanded = root.stageLeftDockExpanded; break
        case "right": wasExpanded = root.stageRightDockExpanded; break
        default: return
        }
        if (!wasExpanded) {
            if (root.desktopEditMode && root.desktopEditFocusedDock.length > 0) {
                root.focusDesktopEditDock(clean)
                return
            }
            switch (clean) {
            case "top": root.stageTopDockExpanded = true; break
            case "bottom": root.stageBottomDockExpanded = true; break
            case "left": root.stageLeftDockExpanded = true; break
            case "right": root.stageRightDockExpanded = true; break
            }
            return
        }
        switch (clean) {
        case "top": root.stageTopDockExpanded = false; break
        case "bottom": root.stageBottomDockExpanded = false; break
        case "left": root.stageLeftDockExpanded = false; break
        case "right": root.stageRightDockExpanded = false; break
        }
        if (root.desktopEditFocusedDock === clean) {
            root.desktopEditFocusedDock = ""
        } else if (root.desktopEditFocusedDock === "bottom+right") {
            if (clean === "bottom")
                root.desktopEditFocusedDock = "right"
            else if (clean === "right")
                root.desktopEditFocusedDock = "bottom"
        }
    }

    function _captureWidgetEditSnapshot(): void {
        if (root._widgetEditSnapshot !== null)
            return
        root._widgetEditSnapshot = {
            configRevision: Config.revision,
            backgroundWidgets: Config.options?.background?.widgets !== undefined
                ? _cloneWidgetConfigValue(Config.options.background.widgets)
                : undefined,
            backgroundPowerSaving: Config.options?.background?.widgets?.powerSaving !== undefined
                ? _cloneWidgetConfigValue(Config.options.background.widgets.powerSaving)
                : undefined,
            customWidgetData: _cloneWidgetConfigValue(Config.customWidgetData ?? ({})),
            activePresetId: String(Config.options?.abyss?.activePresetId ?? "")
        }
    }

    function hasUnsavedWidgetEdits(): bool {
        const snap = root._widgetEditSnapshot
        if (!snap)
            return false
        if (snap.configRevision !== undefined && snap.configRevision === Config.revision)
            return false
        if (snap.backgroundWidgets !== undefined) {
            const cur = _cloneWidgetConfigValue(Config.options?.background?.widgets)
            if (JSON.stringify(cur) !== JSON.stringify(snap.backgroundWidgets))
                return true
        }
        if (snap.backgroundPowerSaving !== undefined) {
            const cur = _cloneWidgetConfigValue(Config.options?.background?.widgets?.powerSaving)
            if (JSON.stringify(cur) !== JSON.stringify(snap.backgroundPowerSaving))
                return true
        }
        const curCustom = _cloneWidgetConfigValue(Config.customWidgetData ?? ({}))
        if (snap.customWidgetData !== undefined && JSON.stringify(curCustom) !== JSON.stringify(snap.customWidgetData))
            return true
        return false
    }

    function _rollbackWidgetEditSnapshot(): void {
        const snap = root._widgetEditSnapshot
        root._widgetEditSnapshot = null
        if (!snap)
            return
        if (snap.configRevision !== undefined && snap.configRevision === Config.revision)
            return
        const updates = {}
        if (snap.backgroundWidgets !== undefined) {
            const cur = _cloneWidgetConfigValue(Config.options?.background?.widgets)
            if (JSON.stringify(cur) !== JSON.stringify(snap.backgroundWidgets))
                updates["background.widgets"] = snap.backgroundWidgets
        }
        if (snap.backgroundPowerSaving !== undefined) {
            const cur = _cloneWidgetConfigValue(Config.options?.background?.widgets?.powerSaving)
            if (JSON.stringify(cur) !== JSON.stringify(snap.backgroundPowerSaving))
                updates["background.widgets.powerSaving"] = snap.backgroundPowerSaving
        }
        const curCustom = _cloneWidgetConfigValue(Config.customWidgetData ?? ({}))
        if (snap.customWidgetData !== undefined && JSON.stringify(curCustom) !== JSON.stringify(snap.customWidgetData))
            updates["background.widgets.custom"] = snap.customWidgetData
        if (snap.activePresetId !== undefined
                && String(Config.options?.abyss?.activePresetId ?? "") !== snap.activePresetId)
            updates["abyss.activePresetId"] = snap.activePresetId
        if (Object.keys(updates).length > 0)
            Config.setNestedValues(updates)
    }

    function startDesktopEditing(outputName = "", entryFocus = "all", wallpaperMode = ""): void {
        if (Config.options?.panelFamily !== "abyss" || root.screenLocked)
            return
        const resolved = root.resolveOutputName(String(outputName ?? ""), [])
        if (root.desktopEditMode && root.desktopEditTargetOutput
                && root.desktopEditTargetOutput !== resolved) {
            root.cancelDesktopEditing()
        }
        const focusKind = ["all", "wallpaper", "widgets"].includes(String(entryFocus ?? ""))
            ? String(entryFocus)
            : "all"
        const useUnifiedStage = DesktopEditStage.stageEnabled && DesktopEditStage.hosted(resolved)

        root.setShellLayoutEditMode(false)
        root.sessionOpen = false
        root.cheatsheetOpen = false
        ShellUpdates.closeOverlay()
        root.wallpaperSelectorOpen = false
        root.coverflowSelectorOpen = false
        root.settingsOverlayOpen = false
        root.dashboardOpen = false
        if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
            AlisIntergration.nexus.close()
        if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
            AlisIntergration.spacedRepetition.close()
        if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
            AlisIntergration.localMusic.close()
        if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
            AlisIntergration.exercisesTracker.close()
        if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
            AlisIntergration.planner.close()
        if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
            AlisIntergration.alisFiles.close()
        root.overviewOpen = false
        root.clipboardOpen = false
        root.closeSidebarLeft()
        root.closeSidebarRight()
        root.closeNotificationCenter()
        root.abyssPopupKind = ""
        root.abyssPopupTransient = false
        root.mediaControlsOpen = false

        if (!useUnifiedStage) {
            if (focusKind === "widgets") {
                root.setWidgetEditMode(true)
            } else if (focusKind === "wallpaper") {
                root.setWidgetEditMode(false)
                root.wallpaperSelectorTargetMonitor = resolved
                root.wallpaperLauncherOpen = true
            } else {
                root.setWidgetEditMode(false)
                root.abyssEditorTargetOutput = resolved
                root.abyssEditing = true
            }
            return
        }

        const compactViewport = DesktopEditStage.hostIsCompactOrPortrait(resolved)
        root.desktopEditFocusedDock = ""
        root.desktopWidgetPointerActive = false
        root.desktopEditCompactAutoCollapsed = false
        if (focusKind === "wallpaper") {
            root.stageTopDockExpanded = true
            root.stageLeftDockExpanded = false
            root.stageRightDockExpanded = false
            root.stageBottomDockExpanded = false
        } else if (compactViewport) {
            root.desktopEditCompactAutoCollapsed = true
            if (focusKind === "widgets") {
                root.stageTopDockExpanded = false
                root.stageLeftDockExpanded = true
                root.stageRightDockExpanded = false
                root.stageBottomDockExpanded = false
            } else {
                root.stageTopDockExpanded = false
                root.stageLeftDockExpanded = false
                root.stageRightDockExpanded = false
                root.stageBottomDockExpanded = true
            }
        } else {
            root.stageTopDockExpanded = true
            root.stageLeftDockExpanded = true
            root.stageRightDockExpanded = true
            root.stageBottomDockExpanded = true
        }
        if (!root.desktopEditMode)
            root.syncStageDockVisualStates()

        root._syncingUnifiedDesktopEdit = true
        try {
            const _perfOn = PerfProbeService.active
            const _t0 = _perfOn ? Date.now() : 0
            root._captureWidgetEditSnapshot()
            const _tSnap = _perfOn ? Date.now() : 0
            root.desktopEditTargetOutput = resolved
            root.desktopEditEntryFocus = focusKind
            root.abyssEditorTargetOutput = resolved
            root.wallpaperSelectorTargetMonitor = resolved
            if (wallpaperMode === "static" || wallpaperMode === "animated") {
                root.wallpaperLauncherMode = wallpaperMode
            } else {
                const curWp = Wallpapers.currentWallpaperPathForTarget(
                    Wallpapers.currentSelectionTarget(),
                    (Config.options?.background?.multiMonitor?.enable ?? false) ? resolved : "")
                root.wallpaperLauncherMode = WallpaperListener.isAnimatedPath(curWp) ? "animated" : "static"
            }
            const _tPrep = _perfOn ? Date.now() : 0
            root.desktopEditDiscardConfirmOpen = false
            root.desktopEditMode = true
            const _tMode = _perfOn ? Date.now() : 0
            root.abyssEditing = true
            const _tAbyss = _perfOn ? Date.now() : 0
            root.widgetEditMode = true
            const _tWidget = _perfOn ? Date.now() : 0
            if (DesktopEditStage.wallpaperStageEnabled)
                root.wallpaperLauncherOpen = true
            if (_perfOn) {
                const _tEnd = Date.now()
                PerfProbeService._appendSpan("editDesktop", "start_snapshot", _tSnap - _t0, "lifecycle")
                PerfProbeService._appendSpan("editDesktop", "start_prep", _tPrep - _tSnap, "lifecycle")
                PerfProbeService._appendSpan("editDesktop", "start_desktopEditMode", _tMode - _tPrep, "lifecycle")
                PerfProbeService._appendSpan("editDesktop", "start_abyssEditing", _tAbyss - _tMode, "lifecycle")
                PerfProbeService._appendSpan("editDesktop", "start_widgetEditMode", _tWidget - _tAbyss, "lifecycle")
                PerfProbeService._appendSpan("editDesktop", "start_wallpaperLauncherOpen", _tEnd - _tWidget, "lifecycle")
                PerfProbeService._appendSpan("editDesktop", "start_total", _tEnd - _t0, "lifecycle")
            }
        } finally {
            root._syncingUnifiedDesktopEdit = false
        }
    }

    function commitDesktopEditing(layoutAlreadySaved = false): void {
        if (root._syncingUnifiedDesktopEdit)
            return
        root._syncingUnifiedDesktopEdit = true
        try {
            root._desktopEditCommitBlocked = false
            const alreadySaved = Boolean(layoutAlreadySaved)
            if (!alreadySaved)
                root.desktopEditCommitPrepare(false)
            if (root._desktopEditCommitBlocked) {
                root._desktopEditCommitBlocked = false
                return
            }
            root.desktopEditCommitRequested(true)
            root._widgetEditSnapshot = null
            root.selectedDesktopWidget = ""
            root.selectedDesktopItem = ""
            root.desktopWidgetInspectorTarget = ""
            root.wallpaperLauncherOpen = false
            root.widgetEditMode = false
            root.abyssEditing = false
            root.desktopEditFocusedDock = ""
            root.desktopEditCompactAutoCollapsed = false
            root.desktopWidgetPointerActive = false
            root.desktopEditDiscardConfirmOpen = false
            root.desktopEditMode = false
            root.desktopEditTargetOutput = ""
        } finally {
            root._syncingUnifiedDesktopEdit = false
        }
    }

    function cancelDesktopEditing(): void {
        if (root._syncingUnifiedDesktopEdit)
            return
        root._syncingUnifiedDesktopEdit = true
        try {
            root.desktopEditCancelRequested()
            root._rollbackWidgetEditSnapshot()
            root.selectedDesktopWidget = ""
            root.selectedDesktopItem = ""
            root.desktopWidgetInspectorTarget = ""
            root.wallpaperLauncherOpen = false
            root.widgetEditMode = false
            root.abyssEditing = false
            root.desktopEditFocusedDock = ""
            root.desktopEditCompactAutoCollapsed = false
            root.desktopWidgetPointerActive = false
            root.desktopEditDiscardConfirmOpen = false
            root.desktopEditMode = false
            root.desktopEditTargetOutput = ""
        } finally {
            root._syncingUnifiedDesktopEdit = false
        }
    }

    onAbyssEditingChanged: {
        if (!root.abyssEditing && root.desktopEditMode && !root._syncingUnifiedDesktopEdit)
            root.cancelDesktopEditing()
    }

    function startAbyssEditing(outputName): void {
        root.startDesktopEditing(outputName, "all")
    }
    property bool mediaControlsOpen: false
    signal osdRequested(string kind)
    signal osdDismissed()
    property string abyssOsdKind: "volume"
    property string abyssOsdMessage: ""
    property string abyssOsdHoverOutput: ""
    property bool osdBrightnessOpen: false
    property bool osdVolumeOpen: false
    property bool osdMicOpen: false
    property bool osdMediaOpen: false
    property string osdMediaAction: "play" // "play", "pause", "next", "previous"
    signal osdMediaActionTriggered(string action)

    function showMediaAction(action: string): void {
        const normalized = String(action ?? "")
        if (!["play", "pause", "next", "previous"].includes(normalized))
            return
        root.osdMediaAction = normalized
        root.osdMediaOpen = true
        root.osdMediaActionTriggered(normalized)
    }

    property bool osdKeyboardLayoutOpen: false
    property bool oskOpen: false
    property string oskTargetMonitor: ""
    onOskOpenChanged: if (oskOpen)
        oskTargetMonitor=focusedScreen?.name ?? primaryScreen?.name ?? ""
    property bool overviewOpen: false
    property string overviewMode: "default"
    property string overviewTargetOutput: ""
    property string overviewSearchPrefix: ""
    property bool altSwitcherOpen: false
    signal altSwitcherCommand(string command)
    property int activeContextMenuCount: 0
    property var activeContextMenu: null
    property bool clipboardOpen: false
    property bool settingsOverlayOpen: false
    property string settingsOverlayTargetOutput: ""
    readonly property string settingsOverlayPresentationOutput: root.resolveOutputName(settingsOverlayTargetOutput,[])
    property int settingsOverlayRequestedPage: -1 // Set before opening to navigate to a specific page
    property string settingsOverlayRequestedSection: "" // Optional deep-link target inside the requested page
    property int settingsOverlayCurrentPage: -1 // Published by whichever overlay chrome is loaded
    property var _settingsNativeDialogs: ({})
    property bool _settingsNativeDialogHasKeys: false
    property bool _settingsNativeDialogUpdating: false
    property bool _settingsNativeDialogSyncQueued: false
    readonly property bool settingsNativeDialogOpen:
        root._settingsNativeDialogHasKeys
        || (NiriService.polkitDialogWindowOpen ?? false)
        || (AlisIntergration.authorizationPending ?? false)

    function useSettingsOverlay(): bool {
        if (Config.options?.panelFamily === "abyss")
            return true
        return Config.options?.settingsUi?.overlayMode ?? false
    }

    function openSettingsPage(index: int): void {
        root.openSettingsSection(index, "")
    }

    function openSettingsSection(index: int, section: string): void {
        const route = FamilyPolicy.settingsRoute(Config.options?.panelFamily,index,section)
        index = route.pageIndex
        const targetSection = route.section.trim()
        if (root.useSettingsOverlay()) {
            root.settingsOverlayTargetOutput = root.resolveOutputName("",[])
            root.settingsOverlayRequestedSection = targetSection
            root.settingsOverlayRequestedPage = index
            root.settingsOverlayOpen = true
        } else {
            const command = ["/usr/bin/env", `QS_SETTINGS_PAGE=${index}`]
            if (targetSection.length > 0)
                command.push("QS_SETTINGS_SECTION=" + targetSection)
            command.push(Quickshell.shellPath("scripts/alis"), "settings-window")
            Quickshell.execDetached(command)
        }
    }

    function _flushSettingsNativeDialogState(): void {
        if (root._settingsNativeDialogUpdating) {
            root._settingsNativeDialogSyncQueued = true
            return
        }
        root._settingsNativeDialogUpdating = true
        try {
            root._settingsNativeDialogSyncQueued = false
            const hasKeys = Object.keys(root._settingsNativeDialogs ?? {}).length > 0
            if (root._settingsNativeDialogHasKeys !== hasKeys)
                root._settingsNativeDialogHasKeys = hasKeys
        } finally {
            root._settingsNativeDialogUpdating = false
        }
        if (root._settingsNativeDialogSyncQueued) {
            root._settingsNativeDialogSyncQueued = false
            Qt.callLater(root._flushSettingsNativeDialogState)
        }
    }

    function setSettingsNativeDialogVisible(dialogKey: string, visible: bool): void {
        const key = String(dialogKey ?? "").trim()
        if (!key) return
        const next = Object.assign({}, root._settingsNativeDialogs)
        if (visible)
            next[key] = true
        else
            delete next[key]
        root._settingsNativeDialogs = next
        root._flushSettingsNativeDialogState()
    }

    property bool regionSelectorOpen: false
    property bool regionSelectorPreparing: false
    onRegionSelectorOpenChanged: {
        if (root.regionSelectorOpen)
            root.regionSelectorPreparing = false
    }
    property var regionSelectorAction: 0
    property var regionSelectorMode: 0
    // Explicit screenshot callers must remain deterministic. The dedicated
    // Niri binds for screenshot, OCR and visual search are separate contracts;
    // opening one must never inherit state left by another tool.
    function openRegionScreenshot(): void {
        regionSelectorAction = 0
        regionSelectorMode = 0
        regionSelectorOpen = true
    }

    // The unified snip menu may restore the last toolbar choice. Raw ordinals
    // mirror RegionSelection's enums: action 0 Shot, 1 Edit, 2 Search, 3 OCR
    // (record is never restored); mode 0 rectangle, 1 circle.
    function openRememberedRegionTool(): void {
        let action = 0
        let mode = 0
        if (Config.options?.regionSelector?.rememberSnipChoice ?? true) {
            const savedAction = Config.options?.regionSelector?.lastAction ?? 0
            const savedMode = Config.options?.regionSelector?.lastMode ?? 0
            if (savedAction >= 0 && savedAction <= 3) action = savedAction
            if (savedMode === 1) mode = savedMode
        }
        regionSelectorAction = action
        regionSelectorMode = mode
        regionSelectorOpen = true
    }
    // Native screenshot annotation editor (Edit action)
    property bool annotationEditorOpen: false
    property string annotationEditorPath: ""
    property bool screenLocked: false
    property bool screenLockContainsCharacters: false
    property bool screenUnlockFailed: false
    property bool sessionOpen: false
    property bool superDown: false
    property bool superReleaseMightTrigger: true
    property bool wallpaperSelectorOpen: false
    property bool wallpaperLauncherOpen: false
    property string wallpaperLauncherMode: "static"
    property string wallpaperLauncherSearchText: ""
    property bool widgetEditMode: false
    property var _widgetEditSnapshot: null

    function _cloneWidgetConfigValue(val) {
        if (val === null || val === undefined)
            return val
        const t = typeof val
        if (t === "boolean" || t === "number" || t === "string")
            return val
        if (t !== "object")
            return undefined
        if (Array.isArray(val) || (typeof val.length === "number" && val.objectName === undefined)) {
            const arr = []
            for (let i = 0; i < val.length; ++i) {
                const item = _cloneWidgetConfigValue(val[i])
                if (item !== undefined)
                    arr.push(item)
            }
            return arr
        }
        const out = {}
        const keys = Object.keys(val)
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i]
            if (k === "objectName" || k.endsWith("Changed"))
                continue
            const prop = val[k]
            if (typeof prop === "function")
                continue
            const cloned = _cloneWidgetConfigValue(prop)
            if (cloned !== undefined)
                out[k] = cloned
        }
        return out
    }
    property string selectedDesktopWidget: ""
    property string selectedDesktopItem: ""
    property string desktopWidgetInspectorTarget: ""
    property int desktopWidgetInspectorSerial: 0
    property bool shellLayoutEditMode: false

    // Per-output controls retain their Background context while the existing
    // Abyss body host owns painting, clipping and input. Identity checks protect
    // a replacement output from a retiring window's unregister callback.
    property var desktopWidgetEditors: ({})
    function registerDesktopWidgetEditor(outputName: string, item: var): void {
        if (!outputName || !item || desktopWidgetEditors[outputName] === item) return
        const next = Object.assign({}, desktopWidgetEditors)
        next[outputName] = item
        desktopWidgetEditors = next
    }
    function unregisterDesktopWidgetEditor(outputName: string, item: var): void {
        if (!outputName || desktopWidgetEditors[outputName] !== item) return
        const next = Object.assign({}, desktopWidgetEditors)
        delete next[outputName]
        desktopWidgetEditors = next
    }

    property var desktopEditEscapeHandlers: ({})
    function registerDesktopEditEscapeHandler(outputName: string, handler: var): void {
        if (!outputName || !handler || desktopEditEscapeHandlers[outputName] === handler) return
        const next = Object.assign({}, desktopEditEscapeHandlers)
        next[outputName] = handler
        desktopEditEscapeHandlers = next
    }
    function unregisterDesktopEditEscapeHandler(outputName: string, handler: var): void {
        if (!outputName || desktopEditEscapeHandlers[outputName] !== handler) return
        const next = Object.assign({}, desktopEditEscapeHandlers)
        delete next[outputName]
        desktopEditEscapeHandlers = next
    }
    function handleDesktopEditEscape(outputName = ""): bool {
        if (!root.desktopEditMode)
            return false
        const key = String(outputName || root.desktopEditTargetOutput || root.abyssEditorTargetOutput || "")
        let handler = key.length > 0 ? root.desktopEditEscapeHandlers[key] : null
        if (!handler) {
            const keys = Object.keys(root.desktopEditEscapeHandlers || {})
            for (let i = 0; i < keys.length; ++i) {
                const cand = root.desktopEditEscapeHandlers[keys[i]]
                if (cand && typeof cand.handleDesktopEditEscape === "function") {
                    handler = cand
                    break
                }
            }
        }
        if (handler && typeof handler.handleDesktopEditEscape === "function")
            return Boolean(handler.handleDesktopEditEscape())
        return false
    }

    function setWidgetEditMode(enabled: bool): void {
        if (enabled && !root._syncingUnifiedDesktopEdit
                && Config.options?.panelFamily === "abyss"
                && DesktopEditStage.stageEnabled
                && DesktopEditStage.hosted(root.resolveOutputName("", []))) {
            root.startDesktopEditing("", "all")
            return
        }
        if (!enabled && root.desktopEditMode && !root._syncingUnifiedDesktopEdit) {
            root.commitDesktopEditing()
            return
        }
        if (enabled) {
            if (!widgetEditMode)
                root._captureWidgetEditSnapshot()
            shellLayoutEditMode = false
        } else {
            _widgetEditSnapshot = null
            selectedDesktopWidget = ""
            selectedDesktopItem = ""
            desktopWidgetInspectorTarget = ""
        }
        widgetEditMode = enabled
    }

    function commitWidgetEditMode(): void {
        if (root.desktopEditMode && !root._syncingUnifiedDesktopEdit) {
            root.commitDesktopEditing()
            return
        }
        _widgetEditSnapshot = null
        setWidgetEditMode(false)
    }

    function cancelWidgetEditMode(): void {
        if (root.desktopEditMode && !root._syncingUnifiedDesktopEdit) {
            root.cancelDesktopEditing()
            return
        }
        root._rollbackWidgetEditSnapshot()
        setWidgetEditMode(false)
    }

    function selectDesktopWidget(instanceKey: string): void {
        if (!widgetEditMode)
            return
        selectedDesktopWidget = String(instanceKey ?? "")
        selectedDesktopItem = ""
    }

    function clearDesktopWidgetSelection(): void {
        selectedDesktopWidget = ""
        selectedDesktopItem = ""
    }

    function selectDesktopItem(instanceKey: string): void {
        selectedDesktopItem = String(instanceKey ?? "")
        selectedDesktopWidget = ""
    }

    function clearDesktopItemSelection(): void {
        selectedDesktopItem = ""
    }

    function requestDesktopWidgetInspector(outputName: string, layoutKey: string): void {
        if (!widgetEditMode)
            setWidgetEditMode(true)
        const key = String(outputName ?? "") + "::" + String(layoutKey ?? "")
        selectedDesktopWidget = key
        selectedDesktopItem = ""
        desktopWidgetInspectorTarget = key
        desktopWidgetInspectorSerial += 1
    }

    function setShellLayoutEditMode(enabled: bool): void {
        if (enabled) {
            widgetEditMode = false
            selectedDesktopWidget = ""
            selectedDesktopItem = ""
        }
        shellLayoutEditMode = enabled
    }
    // Navigate sidebar right to a specific widget by type (e.g. "notepad", "calendar")
    property string sidebarRightRequestedWidget: ""
    // Dialog requests from other panels (e.g. left sidebar → right sidebar)
    property bool requestWifiDialog: false
    property bool requestBluetoothDialog: false
    // Selection targets: "main", "backdrop"
    property string wallpaperSelectionTarget: "main"
    // Target monitor for wallpaper selector (set before opening, avoids config timing issues)
    property string wallpaperSelectorTargetMonitor: ""
    onWallpaperSelectorOpenChanged: {
        if (wallpaperSelectorOpen) {
            // Old callers retain target/output before reaching the one picker.
            wallpaperSelectorOpen=false
            wallpaperLauncherMode=WallpaperListener.isAnimatedPath(Wallpapers.currentWallpaperPathForTarget(Wallpapers.currentSelectionTarget(),wallpaperSelectorTargetMonitor)) ? "animated" : "static"
            wallpaperLauncherOpen=true
        }
    }
    onWallpaperLauncherOpenChanged: {
        if (!wallpaperLauncherOpen) {
            // Restore the configured wallpaper if the user browsed away without applying.
            Wallpapers.cancelWallpaperPreview()
            wallpaperSelectionTarget = "main"
            wallpaperSelectorTargetMonitor = ""
            if (Config.options?.wallpaperSelector?.selectionTarget
                    && Config.options.wallpaperSelector.selectionTarget !== "main")
                Config.setNestedValue("wallpaperSelector.selectionTarget", "main")
            if (Config.options?.wallpaperSelector?.targetMonitor)
                Config.setNestedValue("wallpaperSelector.targetMonitor", "")
        }
    }
    property bool cheatsheetOpen: false
    property bool coverflowSelectorOpen: false
    onCoverflowSelectorOpenChanged: {
        if (coverflowSelectorOpen) {
            // Old callers retain target/output before reaching the one picker.
            coverflowSelectorOpen=false
            wallpaperLauncherMode=WallpaperListener.isAnimatedPath(Wallpapers.currentWallpaperPathForTarget(Wallpapers.currentSelectionTarget(),wallpaperSelectorTargetMonitor)) ? "animated" : "static"
            wallpaperLauncherOpen=true
        }
    }
    property bool dashboardOpen: false
    property bool dashboardEditRequested: false
    property int dashboardPage: 0
    property string dashboardPageId: "dashboard"
    property bool dashboardSelectionRestored: false
    // Lightweight browsing identity survives the bounded Dashboard UI cache.
    property var dashboardMusicBrowser: ({})
    property var dashboardPlannerBrowser: ({})
    property var dashboardSpacedRepetitionBrowser: ({})
    property var githubContributionCache: ({})
    property bool workspaceShowNumbers: false
    property var activeTaskViewMenu: null
    // Panel family transition animation state
    property string familyTransitionTarget: "abyss"
    property bool familyTransitionActive: false
    property string familyTransitionDirection: "left" // "left" = current exits left, new enters from right

    signal requestRipple(real x, real y, string screenName)

    // User-configured fallback for singular panels such as wallpaper pickers.
    // Empty string uses the first available Quickshell screen.
    readonly property var primaryScreen: {
        const name = Config.options?.display?.primaryMonitor ?? ""
        if (name.length > 0) {
            const s = Quickshell.screens.find(scr => scr.name === name)
            if (s) return s
        }
        return Quickshell.screens[0]
    }

    // Focus-following screen for singular interactive surfaces. Keep this
    // separate from primaryScreen: the latter is a user fallback, while this
    // follows the compositor and only falls back when focus cannot be resolved.
    readonly property var focusedScreen: {
        let name = ""
        if (CompositorService.isNiri)
            name = NiriService.currentOutput ?? ""
        else if (CompositorService.isHyprland)
            name = Hyprland.focusedMonitor?.name ?? ""
        return Quickshell.screens.find(screen => (screen?.name ?? "") === name)
            ?? root.primaryScreen
            ?? Quickshell.screens[0]
            ?? null
    }

    function connectedOutputNames(allowedOutputs): var {
        const connected = Quickshell.screens
            .map(screen => String(screen?.name ?? ""))
            .filter(name => name.length > 0)
        const allowed = Array.isArray(allowedOutputs)
            ? allowedOutputs
            : (allowedOutputs && typeof allowedOutputs === "object" && typeof allowedOutputs.length === "number" && allowedOutputs.objectName === undefined
                ? Array.from(allowedOutputs) : [])
        if (allowed.length === 0)
            return connected
        const enabled = connected.filter(name => allowed.includes(name))
        return enabled.length > 0 ? enabled : connected
    }

    function resolveOutputName(requestedOutput, allowedOutputs): string {
        const names = root.connectedOutputNames(allowedOutputs)
        if (names.length === 0)
            return ""
        const requested = String(requestedOutput ?? "")
        if (requested.length > 0 && names.includes(requested))
            return requested
        const focused = String(root.focusedScreen?.name ?? "")
        if (focused.length > 0 && names.includes(focused))
            return focused
        const primary = String(root.primaryScreen?.name ?? "")
        if (primary.length > 0 && names.includes(primary))
            return primary
        return names[0]
    }

    readonly property string overviewPresentationOutput:
        root.resolveOutputName(root.overviewTargetOutput, [])
    readonly property string sidebarLeftPresentationOutput:
        root.resolveOutputName(root.sidebarLeftTargetOutput,
            Config.options?.sidebar?.screenList ?? [])
    readonly property string sidebarRightPresentationOutput:
        root.resolveOutputName(root.sidebarRightTargetOutput,
            Config.options?.sidebar?.screenList ?? [])

    readonly property string notificationCenterPresentationOutput:
        root.resolveOutputName(root.notificationCenterTargetOutput,
            Config.options?.notificationCenter?.screenList ?? [])

    function openOverview(outputName): void {
        overviewMode = "default"
        overviewTargetOutput = root.resolveOutputName(outputName, [])
        overviewOpen = true
    }

    function closeOverview(): void {
        overviewOpen = false
    }

    function toggleOverview(outputName): void {
        const resolved = root.resolveOutputName(outputName, [])
        if (overviewOpen && overviewMode === "default" && overviewPresentationOutput === resolved)
            root.closeOverview()
        else
            root.openOverview(resolved)
    }

    function openTaskView(outputName): void {
        overviewMode = "taskview"
        overviewSearchPrefix = ""
        overviewTargetOutput = root.resolveOutputName(outputName, [])
        overviewOpen = true
    }

    function toggleTaskView(outputName): void {
        const resolved = root.resolveOutputName(outputName, [])
        if (overviewOpen && overviewMode === "taskview" && overviewPresentationOutput === resolved)
            root.closeOverview()
        else
            root.openTaskView(resolved)
    }

    function openSidebarLeft(outputName, isTransient): void {
        sidebarLeftTargetOutput = root.resolveOutputName(outputName,
            Config.options?.sidebar?.screenList ?? [])
        sidebarLeftTransient = isTransient === true
        sidebarLeftOpen = true
    }

    function closeSidebarLeft(): void {
        sidebarLeftOpen = false
        sidebarLeftTransient = false
    }

    function toggleSidebarLeft(outputName): void {
        const resolved = root.resolveOutputName(outputName,
            Config.options?.sidebar?.screenList ?? [])
        if (sidebarLeftOpen && sidebarLeftPresentationOutput === resolved)
            root.closeSidebarLeft()
        else
            root.openSidebarLeft(resolved, false)
    }

    function openSidebarRight(outputName, isTransient): void {
        sidebarRightTargetOutput = root.resolveOutputName(outputName,
            Config.options?.sidebar?.screenList ?? [])
        sidebarRightTransient = isTransient === true
        sidebarRightOpen = true
    }

    function openNotificationCenter(outputName): bool {
        if (!root.notificationCenterAvailable)
            return false
        notificationCenterTargetOutput = root.resolveOutputName(outputName,
            Config.options?.notificationCenter?.screenList ?? [])
        notificationCenterExplicitOpen = true
        return true
    }

    function closeNotificationCenter(): void {
        notificationCenterExplicitOpen = false
        notificationCenterTargetOutput = ""
        notificationCenterHoverOutput = ""
    }

    function toggleNotificationCenter(outputName): bool {
        if (!root.notificationCenterAvailable)
            return false
        const resolved = root.resolveOutputName(outputName,
            Config.options?.notificationCenter?.screenList ?? [])
        if (notificationCenterExplicitOpen
                && notificationCenterPresentationOutput === resolved) {
            root.closeNotificationCenter()
            return false
        }
        return root.openNotificationCenter(resolved)
    }

    function setNotificationCenterHoverOutput(outputName, open): void {
        const name = String(outputName ?? "")
        if (!open) {
            if (notificationCenterHoverOutput === name)
                notificationCenterHoverOutput = ""
            return
        }
        if (!root.notificationCenterAvailable || name.length === 0)
            return
        notificationCenterHoverOutput = name
    }

    function closeSidebarRight(): void {
        sidebarRightOpen = false
        sidebarRightTransient = false
    }

    function toggleSidebarRight(outputName): void {
        const resolved = root.resolveOutputName(outputName,
            Config.options?.sidebar?.screenList ?? [])
        if (sidebarRightOpen && sidebarRightPresentationOutput === resolved)
            root.closeSidebarRight()
        else
            root.openSidebarRight(resolved, false)
    }

    onOverviewOpenChanged: {
        if (overviewOpen && overviewTargetOutput.length === 0)
            overviewTargetOutput = root.resolveOutputName("", [])
    }

    onSidebarLeftOpenChanged: {
        if (sidebarLeftOpen && sidebarLeftTargetOutput.length === 0)
            sidebarLeftTargetOutput = root.resolveOutputName("",
                Config.options?.sidebar?.screenList ?? [])
    }

    onSidebarRightOpenChanged: {
        if (sidebarRightOpen && sidebarRightTargetOutput.length === 0)
            sidebarRightTargetOutput = root.resolveOutputName("",
                Config.options?.sidebar?.screenList ?? [])
    }

    onNotificationCenterAvailableChanged: {
        if (!notificationCenterAvailable)
            root.closeNotificationCenter()
    }

    onNotificationCenterOpenChanged: {
        if (!notificationCenterOpen)
            return
        // Let output policy settle first. An explicit request can be rejected
        // immediately by the target ScreenCorners host (for example while a
        // fullscreen app owns that output); such an invisible request must not
        // consume unread state.
        Qt.callLater(() => {
            if (!root.notificationCenterOpen
                    || !(Config.options?.notificationCenter?.markReadOnOpen ?? true))
                return
            // The current backend models unread state as the transient popup flag.
            // Preserve the legacy "viewing history consumes the toast" behavior as
            // one truthful setting rather than exposing two controls that cannot be
            // independent without a separate persisted read-state model.
            Notifications.timeoutAll()
            Notifications.markAllRead()
        })
    }

    onScreenLockedChanged: {
        if (screenLocked)
            root.closeNotificationCenter()
    }

    property real screenZoom: 1
    onScreenZoomChanged: {
        // Niri doesn't have native zoom support like Hyprland's cursor:zoom_factor
        // The IPC handler still works but zoom is Hyprland-only for now
        if (!CompositorService.isHyprland)
            return;
        Quickshell.execDetached(["hyprctl", "keyword", "cursor:zoom_factor", root.screenZoom.toString()]);
    }
    Behavior on screenZoom {
        animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
    }

    Loader {
        active: CompositorService.isHyprland
        sourceComponent: GlobalShortcut {
            name: "workspaceNumber"
            description: "Hold to show workspace numbers, release to show icons"

            onPressed: {
                root.superDown = true
            }
            onReleased: {
                root.superDown = false
            }
        }
    }

    IpcHandler {
		target: "zoom"

		function zoomIn(): void {
            screenZoom = Math.min(screenZoom + 0.4, 3.0)
        }

        function zoomOut(): void {
            screenZoom = Math.max(screenZoom - 0.4, 1)
        }
	}
}
