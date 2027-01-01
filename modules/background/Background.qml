pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.widgets.widgetCanvas
import qs.modules.common.functions as CF
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Layouts
import QtQuick.Effects
import Qt5Compat.GraphicalEffects
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland

import qs.modules.background.desktopItems
import "widgets/DesktopWidgetGridPlacement.js" as GridPlacement

Scope {
    id: backgroundScope

    // Bounded diagnostics for the desktop clock. They are inert unless the
    // supervised shell is loaded with ALIS_REGION_DEBUG=1.
    property bool clockDebugRegionActive: false
    property color clockDebugRegionColor: "transparent"
    property real clockDebugRegionBrightness: -1
    property real clockDebugRegionSpread: 0
    property bool clockDebugLayoutProbeActive: false
    property int clockDebugLayoutProbeX: 0
    property int clockDebugLayoutProbeY: 0
    property var _clockDebugSnapshot: null
    property bool _clockDebugEditModeSnapshot: false
    property bool _clockDebugEditModeSnapshotValid: false
    property string clockDebugPaletteReport: "{}"
    property string clockDebugControlsReport: "{}"

    function promoteDesktopWidgetKey(instanceKey: string): var {
        const key = String(instanceKey ?? "")
        if (key.length === 0)
            return Config.getNestedValue("background.widgets.layerOrder", []) ?? []
        const stored = Config.getNestedValue("background.widgets.layerOrder", []) ?? []
        const order = []
        for (let i = 0; i < stored.length; ++i) {
            const candidate = String(stored[i] ?? "")
            if (candidate.length > 0 && candidate !== key
                    && order.indexOf(candidate) === -1)
                order.push(candidate)
        }
        order.push(key)
        Config.setNestedValue("background.widgets.layerOrder", order)
        return order
    }

    IpcHandler {
        target: "background"
        function toggleEditMode(): string {
            GlobalStates.setWidgetEditMode(!GlobalStates.widgetEditMode)
            return GlobalStates.widgetEditMode ? "edit mode on" : "edit mode off"
        }

        function setEditMode(enabled: bool): string {
            GlobalStates.setWidgetEditMode(enabled)
            return GlobalStates.widgetEditMode ? "edit mode on" : "edit mode off"
        }

        function editState(): string {
            return JSON.stringify({
                active: GlobalStates.widgetEditMode,
                selected: GlobalStates.selectedDesktopWidget,
                layerOrder: Config.getNestedValue("background.widgets.layerOrder", []) ?? [],
                outputOverrides: Config.options?.background?.widgets?.outputOverrides ?? [],
                outputs: Quickshell.screens.map(screen => ({
                    name: screen?.name ?? "",
                    width: screen?.width ?? 0,
                    height: screen?.height ?? 0,
                    widgetsAllowed: DesktopWidgetLayout.outputAllowed(screen?.name ?? ""),
                    insets: ShellLayoutController.desktopInsets(screen?.name ?? ""),
                    workArea: ShellLayoutController.desktopWorkArea(
                        screen?.name ?? "", screen?.width ?? 0,
                        screen?.height ?? 0),
                    zoneWorkArea: ShellLayoutController.desktopZoneWorkArea(
                        screen?.name ?? "", screen?.width ?? 0,
                        screen?.height ?? 0)
                }))
            })
        }

        function desktopItemsState(): string {
            return DesktopItems.diagnostics()
        }

        function focusWidget(widgetName: string, openControls: bool): string {
            const name = String(widgetName ?? "").trim()
            if (name.length === 0)
                return "widget name is required"

            const builtinDefaults = ({
                weather: false, clock: true, customImage: false,
                imageConverter: false, mediaControls: false,
                visualizer: false, systemMonitor: false, battery: false,
                notes: false, calendarUpcoming: false, uptime: false,
                newsTicker: false, japaneseTypography: false,
                worldClock: false, userCard: false, github: false
            })
            let known = builtinDefaults[name] !== undefined
            let baseEnabled = known
                ? Boolean(Config.getNestedValue(
                    "background.widgets." + name + ".enable",
                    builtinDefaults[name]))
                : false

            if (name.startsWith("custom.")) {
                const customId = name.slice("custom.".length)
                known = CustomWidgets.ready
                    && CustomWidgets.widgets.some(widget => widget.id === customId)
                baseEnabled = known && Boolean(Config.getNestedValue(
                    "background.widgets.custom." + customId + ".enable", false))
            }

            if (!known)
                return "unknown widget: " + name
            if (name === "battery" && !Battery.available)
                return "widget unavailable: " + name

            const screen = GlobalStates.focusedScreen ?? Quickshell.screens[0]
            if (!screen)
                return "no output available"
            if (!DesktopWidgetLayout.enabled(screen.name ?? "", name, baseEnabled))
                return "widget disabled on output: " + (screen.name ?? "")

            const key = (screen.name ?? "") + "::" + name
            GlobalStates.setWidgetEditMode(true)
            if (openControls)
                GlobalStates.requestDesktopWidgetInspector(screen.name ?? "", name)
            else
                GlobalStates.selectDesktopWidget(key)
            return key
        }

        function promoteWidget(widgetName: string): string {
            const name = String(widgetName ?? "").trim()
            if (name.length === 0)
                return "widget name is required"
            const screen = GlobalStates.focusedScreen ?? Quickshell.screens[0]
            if (!screen)
                return "no output available"
            const key = (screen.name ?? "") + "::" + name
            return JSON.stringify({
                promoted: key,
                layerOrder: backgroundScope.promoteDesktopWidgetKey(key)
            })
        }

        function resetLayerOrder(): string {
            Config.setNestedValue("background.widgets.layerOrder", [])
            return "widget layer order reset"
        }

        function setWidgetEnabled(widgetName: string, enabled: bool): string {
            const knownWidgets = ["weather", "clock", "customImage", "imageConverter",
                "mediaControls", "visualizer", "systemMonitor", "battery", "notes",
                "calendarUpcoming", "uptime", "newsTicker", "japaneseTypography",
                "worldClock", "userCard", "github"];
            if (!knownWidgets.includes(widgetName))
                return "unknown widget: " + widgetName;
            DesktopWidgetLayout.setGloballyEnabled(widgetName, enabled);
            return widgetName + (enabled ? " enabled" : " disabled");
        }

        function clockDebugState(): string {
            return JSON.stringify({
                enabled: Quickshell.env("ALIS_REGION_DEBUG") === "1",
                config: {
                    style: Config.getNestedValue("background.widgets.clock.style", "digital"),
                    adaptToWallpaper: Config.getNestedValue("background.widgets.clock.digital.adaptToWallpaper", true),
                    placementStrategy: Config.getNestedValue("background.widgets.clock.placementStrategy", "free"),
                    x: Config.getNestedValue("background.widgets.clock.x", 0),
                    y: Config.getNestedValue("background.widgets.clock.y", 0)
                },
                injectedRegion: {
                    active: backgroundScope.clockDebugRegionActive,
                    color: String(backgroundScope.clockDebugRegionColor),
                    brightness: backgroundScope.clockDebugRegionBrightness,
                    spread: backgroundScope.clockDebugRegionSpread
                },
                palette: backgroundScope.clockDebugPaletteReport,
                controls: backgroundScope.clockDebugControlsReport,
                snapshotActive: backgroundScope._clockDebugSnapshot !== null
                    || backgroundScope._clockDebugEditModeSnapshotValid
            });
        }

        function wallpaperState(): string {
            return JSON.stringify(root.instances.map(window => window.wallpaperRenderState()))
        }

        function clockDebugSetMode(style: string, adaptToWallpaper: bool): string {
            if (Quickshell.env("ALIS_REGION_DEBUG") !== "1")
                return "clock diagnostics disabled; load with ALIS_REGION_DEBUG=1";
            if (style !== "digital")
                return "invalid clock style: " + style;
            backgroundScope._captureClockDebugSnapshot();
            let updates = {};
            updates["background.widgets.clock.style"] = "digital";
            updates["background.widgets.clock.digital.adaptToWallpaper"] = adaptToWallpaper;
            Config.setNestedValues(updates);
            return "digital" + (adaptToWallpaper ? " adaptive" : " static");
        }

        function clockDebugSetRegion(color: string, brightness: real, spread: real): string {
            if (Quickshell.env("ALIS_REGION_DEBUG") !== "1")
                return "clock diagnostics disabled; load with ALIS_REGION_DEBUG=1";
            const parsed = Qt.color(color);
            if (!parsed.valid)
                return "invalid color: " + color;
            backgroundScope.clockDebugRegionColor = parsed;
            backgroundScope.clockDebugRegionBrightness = Math.max(0, Math.min(1, brightness));
            backgroundScope.clockDebugRegionSpread = Math.max(0, Math.min(1, spread));
            backgroundScope.clockDebugRegionActive = true;
            return "region injected";
        }

        function clockDebugSetLayout(x: int, y: int, quickControlsOpen: bool): string {
            if (Quickshell.env("ALIS_REGION_DEBUG") !== "1")
                return "clock diagnostics disabled; load with ALIS_REGION_DEBUG=1";
            if (!backgroundScope._clockDebugEditModeSnapshotValid) {
                backgroundScope._clockDebugEditModeSnapshot = GlobalStates.widgetEditMode;
                backgroundScope._clockDebugEditModeSnapshotValid = true;
            }
            backgroundScope.clockDebugLayoutProbeX = x;
            backgroundScope.clockDebugLayoutProbeY = y;
            backgroundScope.clockDebugLayoutProbeActive = true;
            GlobalStates.setWidgetEditMode(true);
            return "layout probe requested";
        }

        function clockDebugRestore(): string {
            backgroundScope.clockDebugRegionActive = false;
            backgroundScope.clockDebugLayoutProbeActive = false;
            if (backgroundScope._clockDebugSnapshot !== null) {
                Config.setNestedValues(backgroundScope._clockDebugSnapshot);
                backgroundScope._clockDebugSnapshot = null;
            }
            if (backgroundScope._clockDebugEditModeSnapshotValid) {
                GlobalStates.setWidgetEditMode(backgroundScope._clockDebugEditModeSnapshot);
                backgroundScope._clockDebugEditModeSnapshotValid = false;
            }
            return "clock diagnostics restored";
        }
    }

    function _captureClockDebugSnapshot(): void {
        if (backgroundScope._clockDebugSnapshot !== null)
            return;
        const prefix = "background.widgets.clock";
        let snapshot = {};
        snapshot[prefix + ".style"] = Config.getNestedValue(prefix + ".style", "digital");
        snapshot[prefix + ".digital.adaptToWallpaper"] = Config.getNestedValue(prefix + ".digital.adaptToWallpaper", true);
        backgroundScope._clockDebugSnapshot = snapshot;
    }

    Variants {
        id: root
        objectName: "desktopBackgroundOutputs"
        model: Quickshell.screens

        // Shared cache for magick identify results across all monitor instances.
        // Avoids re-running the subprocess for previously-seen wallpapers.
        property var _wallpaperSizeCache: ({})
        property var _wallpaperSizeCacheKeys: []
        readonly property int _wallpaperSizeCacheLimit: 64

        // Shared cache for subject cutout masks used by behindSubject desktop widgets
        property var _subjectMaskCache: ({})
        property var _subjectMaskCacheKeys: []
        readonly property int _subjectMaskCacheLimit: 64

        function cacheSubjectMask(path, result) {
            const next = Object.assign({}, root._subjectMaskCache)
            const keys = root._subjectMaskCacheKeys.slice()
            const idx = keys.indexOf(path)
            if (idx >= 0)
                keys.splice(idx, 1)
            next[path] = result
            keys.push(path)
            while (keys.length > root._subjectMaskCacheLimit) {
                const oldest = keys.shift()
                delete next[oldest]
            }
            root._subjectMaskCacheKeys = keys
            root._subjectMaskCache = next
        }

        function cacheWallpaperSize(path, width, height) {
            const cache = Object.assign({}, root._wallpaperSizeCache)
            const keys = root._wallpaperSizeCacheKeys.slice()
            const existingIndex = keys.indexOf(path)
            if (existingIndex >= 0)
                keys.splice(existingIndex, 1)

            cache[path] = { width: width, height: height }
            keys.push(path)
            while (keys.length > root._wallpaperSizeCacheLimit) {
                const oldestPath = keys.shift()
                delete cache[oldestPath]
            }

            root._wallpaperSizeCache = cache
            root._wallpaperSizeCacheKeys = keys
        }

    PanelWindow {
        id: bgRoot

        required property var modelData

        // Hide when fullscreen
        property list<HyprlandWorkspace> workspacesForMonitor: CompositorService.isHyprland ? Hyprland.workspaces.values.filter(workspace => workspace.monitor && workspace.monitor.name == monitor.name) : []
        property var activeWorkspaceWithFullscreen: workspacesForMonitor.filter(workspace => ((workspace.toplevels.values.filter(window => window.wayland?.fullscreen)[0] != undefined) && workspace.active))[0]
        property bool hasFullscreenWindow: {
            if (CompositorService.isHyprland) {
                return activeWorkspaceWithFullscreen != undefined
            }
            if (CompositorService.isNiri) {
                return GameMode.hasFullscreenOnOutput(modelData?.name ?? "")
            }
            return false
        }
        visible: GlobalStates.screenLocked
            || !hasFullscreenWindow
            || !(Config.options?.background?.hideWhenFullscreen ?? false)

        // Workspaces
        property HyprlandMonitor monitor: CompositorService.isHyprland ? Hyprland.monitorFor(modelData) : null
        property list<var> relevantWindows: CompositorService.isHyprland ? HyprlandData.windowList.filter(win => win.monitor == monitor?.id && win.workspace.id >= 0).sort((a, b) => a.workspace.id - b.workspace.id) : []
        property int firstWorkspaceId: relevantWindows[0]?.workspace.id || 1
        property int lastWorkspaceId: relevantWindows[relevantWindows.length - 1]?.workspace.id || 10
        readonly property string screenName: screen?.name ?? ""
        readonly property var editCard: DesktopEditStage.cardFor(bgRoot.screenName, bgRoot.width, bgRoot.height)
        readonly property bool editStageVisible: editCard.p > 0.001
        readonly property real _editStageFadeOpacity: DesktopEditStage.fadeOpacityFor(bgRoot.screenName)
        readonly property var backgroundOptions: Config.options?.background ?? {}
        function wallpaperRenderState(): var {
            return {output: monitorName, configuredPath: wallpaperPathRaw,
                visible: visible, external: externalMainWallpaperActive,
                backdrop: backdropActive, fillMode: fillMode,
                flipH: flipH, flipV: flipV,
                gradingActive: hasActiveGrading,
                gradeLayerEnabled: wallpaperGradedHost.layer.enabled,
                wallpaper: wallpaper.renderState()}
        }
        readonly property var effectsOptions: backgroundOptions.effects ?? {}
        readonly property var lockBlurOptions: Config.options?.lock?.blur ?? {}
        readonly property var desktopFreeWorkArea: ShellLayoutController.desktopWorkArea(
            screen?.name ?? "", screen?.width ?? 0, screen?.height ?? 0)
        readonly property var desktopItemsWorkArea: ShellLayoutController.desktopZoneWorkArea(
            screen?.name ?? "", screen?.width ?? 0, screen?.height ?? 0)
        readonly property var desktopMenuSafeArea: {
            const w = Math.max(1, bgRoot.width)
            const h = Math.max(1, bgRoot.height)
            const work = bgRoot.desktopFreeWorkArea ?? ({ left: 0, top: 0, right: w, bottom: h })
            let left = Math.max(12, Number(work.left ?? 0))
            let top = Math.max(12, Number(work.top ?? 0))
            let right = Math.min(w - 12, Number(work.right ?? w))
            let bottom = Math.min(h - 12, Number(work.bottom ?? h))

            const toArr = v => Array.isArray(v) ? v : (v && typeof v === "object" && typeof v.length === "number" ? Array.from(v) : [])
            const family = Config.options?.panelFamily ?? "abyss"
            const enabledPanels = toArr(Config.options?.enabledPanels)
            const isAbyss = family === "abyss"
            const edgeThickBase = isAbyss
                ? Math.max(0, Math.min(32, Number(Config.options?.abyss?.perimeter?.thickness ?? Config.options?.appearance?.screenEdge?.width ?? 10) || 10))
                : 0
            const edgeReserves = { top: edgeThickBase + 12, bottom: edgeThickBase + 12, left: edgeThickBase + 12, right: edgeThickBase + 12 }

            // Reserve Abyss Screen Edge & detached Island Module clearance on edges hosting enabled modules
            // (respecting per-output layout overrides when present).
            if (isAbyss) {
                const modOpts = Config.options?.abyss?.modules ?? ({})
                const outLayouts = toArr(modOpts.outputLayouts)
                const outProfile = outLayouts.find(o => o && o.outputName === bgRoot.screenName) ?? null
                const edgeThicks = (outProfile?.edgeThicknesses && typeof outProfile.edgeThicknesses === "object")
                    ? outProfile.edgeThicknesses
                    : (modOpts.edgeThicknesses ?? ({}))
                for (const side of ["top", "bottom", "left", "right"]) {
                    const customT = Number(edgeThicks[side])
                    if (Number.isFinite(customT) && customT >= 0)
                        edgeReserves[side] = Math.max(12, Math.min(44, customT + 12))
                }
                const outPlacements = toArr(outProfile?.placements)
                const placements = outPlacements.length > 0
                    ? outPlacements
                    : toArr(modOpts.placements)
                const barReserve = Math.round(52 * Appearance.fontSizeScale)
                const islandReserve = Math.round(68 * Appearance.fontSizeScale)
                const applyEdge = (side, amount) => {
                    if (edgeReserves[side] !== undefined)
                        edgeReserves[side] = Math.max(edgeReserves[side], amount)
                }
                for (let i = 0; i < placements.length; ++i) {
                    const p = placements[i]
                    if (!p || p.enabled === false) continue
                    let amt = p.detached === true ? islandReserve : barReserve
                    if (p.kind === "dock") {
                        const dh = Number(p.settings?.height ?? Config.options?.dock?.height ?? 60) || 60
                        const dico = Number(p.settings?.iconSize ?? Config.options?.dock?.iconSize ?? 35) || 35
                        const slot = Math.max(Math.round(Math.max(20, Math.min(60, dico)) + 14), Math.round(Math.max(40, Math.min(100, dh)) - 10))
                        amt = Math.max(amt, Math.round(slot + edgeThickBase + 22))
                    }
                    if (p.cornerWrap === true) {
                        const c = String(p.wrapCorner ?? p.corner ?? "")
                        if (c === "topLeft") { applyEdge("top", amt); applyEdge("left", amt) }
                        else if (c === "topRight") { applyEdge("top", amt); applyEdge("right", amt) }
                        else if (c === "bottomLeft") { applyEdge("bottom", amt); applyEdge("left", amt) }
                        else if (c === "bottomRight") { applyEdge("bottom", amt); applyEdge("right", amt) }
                        else if (p.edge) applyEdge(p.edge, amt)
                    } else if (p.edge) {
                        applyEdge(p.edge, amt)
                    }
                }
                const dockOpts = Config.options?.dock
                const hasExplicitDock = placements.some(p => p && p.kind === "dock")
                const unmigratedDockEnabled = !hasExplicitDock
                    && !modOpts.dockModuleMigrated
                    && !(outProfile?.dockModuleMigrated)
                    && Boolean(dockOpts?.enable ?? true)
                    && (enabledPanels.length === 0 || enabledPanels.includes("abyssDock"))
                if (unmigratedDockEnabled) {
                    const dockPos = ["top", "bottom", "left", "right"].includes(dockOpts?.position)
                        ? String(dockOpts.position) : "bottom"
                    const rawDockH = Number(dockOpts?.height ?? 60) || 60
                    const dockThickness = Math.max(74, Math.min(100, rawDockH))
                    const dockEdgeBase = Math.max(12, edgeReserves[dockPos] - 12)
                    applyEdge(dockPos, Math.round(dockThickness + dockEdgeBase + 22))
                }
                top = Math.max(top, edgeReserves.top)
                bottom = Math.min(bottom, h - edgeReserves.bottom)
                left = Math.max(left, edgeReserves.left)
                right = Math.min(right, w - edgeReserves.right)
            }

            // Always reserve Dock clearance even when Dock is floating or auto-hidden,
            // since desktop PopupWindows sit on WlrLayer.Background below Top/Overlay Dock.
            if (!isAbyss) {
                const dockOpts = Config.options?.dock
                const dockEnabled = Boolean(dockOpts?.enable ?? false)
                    && (enabledPanels.length === 0 || enabledPanels.includes("iiDock"))
                if (dockEnabled) {
                    const dockPos = ["top", "bottom", "left", "right"].includes(dockOpts?.position)
                        ? String(dockOpts.position) : "bottom"
                    const rawDockH = Number(dockOpts?.height ?? 70) || 70
                    const dockThickness = Math.max(48, Math.min(100, rawDockH))
                    const dockReserve = Math.round(dockThickness + 10 + 22)
                    if (dockPos === "bottom")
                        bottom = Math.min(bottom, h - dockReserve)
                    else if (dockPos === "top")
                        top = Math.max(top, dockReserve)
                    else if (dockPos === "left")
                        left = Math.max(left, dockReserve)
                    else if (dockPos === "right")
                        right = Math.min(right, w - dockReserve)
                }
            }

            if (right - left < 180) { left = 8; right = Math.max(188, w - 8) }
            if (bottom - top < 140) { top = 8; bottom = Math.max(148, h - 8) }
            return { left: left, top: top, right: right, bottom: bottom }
        }
        function _widgetConfigValue(widgetKey: string, key: string, fallback: var): var {
            return DesktopWidgetLayout.value(bgRoot.screenName, widgetKey, key, fallback);
        }
        function _widgetEnabled(widgetKey: string, fallback: bool): bool {
            return DesktopWidgetLayout.enabled(bgRoot.screenName, widgetKey, fallback);
        }

        property int _imageRouteRevision: 0
        property var _pendingImageConversion: null
        property var _conversionPlacement: null
        property int _imageConversionRouteAttempts: 0
        readonly property int _imageConversionRouteMaxAttempts: 40

        function _loadedWidget(widgetName: string): var {
            if (!widgetCanvas || typeof widgetCanvas._loadedDesktopWidgets !== "function")
                return null
            return widgetCanvas._loadedDesktopWidgets().find(item =>
                String(item?.configEntryName ?? "") === widgetName) ?? null
        }

        function _routeDecorativeImage(paths, x, y): void {
            const path = String(paths?.[0] ?? "").trim()
            if (path.length === 0)
                return
            const work = bgRoot.desktopFreeWorkArea
            const size = Math.max(80, Number(Config.getNestedValue(
                "background.widgets.customImage.size", 220)))
            const maxX = Math.max(Number(work.left ?? 0), Number(work.right ?? bgRoot.screen.width) - size)
            const maxY = Math.max(Number(work.top ?? 0), Number(work.bottom ?? bgRoot.screen.height) - size)
            const finalX = Math.round(Math.max(Number(work.left ?? 0), Math.min(maxX, x - size / 2)))
            const finalY = Math.round(Math.max(Number(work.top ?? 0), Math.min(maxY, y - size / 2)))
            const ratios = DesktopWidgetLayout.computeFreeRatios(finalX, finalY, size, size, work)
            Config.setNestedValues({
                "background.widgets.customImage.sourceMode": "file",
                "background.widgets.customImage.path": path
            })
            DesktopWidgetLayout.setValues(bgRoot.screenName, "customImage", {
                enable: true,
                placementStrategy: "free",
                x: finalX,
                y: finalY,
                xRatio: ratios.xRatio,
                yRatio: ratios.yRatio,
                refWidth: Math.round(Number(bgRoot.width) || 0),
                refHeight: Math.round(Number(bgRoot.height) || 0)
            })
            imageChoice.showNotice(paths.length > 1
                ? Translation.tr("Decorative image uses the first dropped image.")
                : Translation.tr("Decorative image added."), x, y)
        }

        function _routeImageConversion(paths, x, y): void {
            const valid = Array.from(paths ?? [])
            let writeCount = 0
            for (let i = 0; i < valid.length; i++) {
                const path = valid[i]
                if (Images.isValidImageByName(String(path)))
                    valid[writeCount++] = path
            }
            valid.length = writeCount
            if (valid.length === 0)
                return
            bgRoot._conversionPlacement = { x: x, y: y }
            bgRoot._pendingImageConversion = valid
            bgRoot._imageConversionRouteAttempts = 0
            DesktopWidgetLayout.setEnabled(bgRoot.screenName, "imageConverter", true)
            imageConversionRouteTimer.restart()
        }

        function _handleImageChoice(action): void {
            const paths = imageChoice.imagePaths.slice()
            const resultPaths = imageChoice.resultPaths.slice()
            const x = imageChoice.requestedX
            const y = imageChoice.requestedY
            imageChoice.open = false
            if (action === "access")
                desktopDropCoordinator.createAccesses(paths, x, y)
            else if (action === "decorative")
                bgRoot._routeDecorativeImage(paths, x, y)
            else if (action === "convert")
                bgRoot._routeImageConversion(paths, x, y)
            else if (action === "place-results")
                desktopDropCoordinator.createAccesses(resultPaths, x, y)
        }

        Timer {
            id: imageConversionRouteTimer
            interval: 50
            repeat: true
            onTriggered: {
                bgRoot._imageConversionRouteAttempts++
                const converter = bgRoot._loadedWidget("imageConverter")
                if (!converter || typeof converter.enqueueFiles !== "function") {
                    if (bgRoot._imageConversionRouteAttempts < bgRoot._imageConversionRouteMaxAttempts)
                        return
                    const placement = bgRoot._conversionPlacement
                    bgRoot._pendingImageConversion = null
                    bgRoot._conversionPlacement = null
                    bgRoot._imageConversionRouteAttempts = 0
                    imageConversionRouteTimer.stop()
                    if (placement)
                        imageChoice.showNotice(Translation.tr("Could not open the image converter."), placement.x, placement.y)
                    return
                }
                const paths = bgRoot._pendingImageConversion
                bgRoot._pendingImageConversion = null
                bgRoot._imageConversionRouteAttempts = 0
                imageConversionRouteTimer.stop()
                converter.enqueueFiles(paths)
            }
        }

        Connections {
            target: Config
            function onRevisionChanged() { bgRoot._imageRouteRevision++ }
        }

        Connections {
            target: {
                void bgRoot._imageRouteRevision
                return bgRoot._loadedWidget("imageConverter")
            }
            function onConversionFinished(paths) {
                if (!bgRoot._conversionPlacement || !paths || paths.length === 0)
                    return
                const placement = bgRoot._conversionPlacement
                bgRoot._conversionPlacement = null
                imageChoice.showResults(paths, placement.x, placement.y)
            }
        }

        // Notes need text input; click-driven desktop menus need Escape.
        // Both use the desktop's on-demand focus, never a global selection
        // flag or the grabbed xdg-popup pointer path.
        readonly property bool _needsKeyboardFocus: !GlobalStates.desktopEditDiscardConfirmOpen
            && (bgRoot._widgetEnabled("notes", false)
                || desktopContextHitArea.enabled
                || GlobalStates.widgetEditMode)

        // Zone occupancy: map zone name → array of widget names
        readonly property var _builtinWidgets: [
            { key: "weather",            defaultOn: false, icon: "cloud" },
            { key: "clock",              defaultOn: true,  icon: "schedule" },
            { key: "customImage",        defaultOn: false, icon: "add_photo_alternate" },
            { key: "imageConverter",     defaultOn: false, icon: "transform" },
            { key: "mediaControls",      defaultOn: false, icon: "album" },
            { key: "visualizer",         defaultOn: false, icon: "graphic_eq" },
            { key: "systemMonitor",      defaultOn: false, icon: "monitor_heart" },
            { key: "battery",            defaultOn: false, icon: "battery_full" },
            { key: "notes",              defaultOn: false, icon: "sticky_note_2" },
            { key: "calendarUpcoming",   defaultOn: false, icon: "event" },
            { key: "uptime",             defaultOn: false, icon: "avg_pace" },
            { key: "newsTicker",         defaultOn: false, icon: "newspaper" },
            { key: "japaneseTypography", defaultOn: false, icon: "translate" },
            { key: "worldClock",         defaultOn: false, icon: "public" },
            { key: "userCard",           defaultOn: false, icon: "account_circle" },
            { key: "github",             defaultOn: false, icon: "deployed_code" }
        ]

        // Per-output depth layering state for widgets placed behind the wallpaper subject
        readonly property bool hasBehindSubjectWidget: {
            void Config.revision
            for (const w of bgRoot._builtinWidgets) {
                if (!bgRoot._widgetEnabled(w.key, w.defaultOn)) continue
                if (Boolean(bgRoot._widgetConfigValue(w.key, "behindSubject", false)))
                    return true
            }
            if (typeof CustomWidgets !== "undefined" && CustomWidgets.ready) {
                const list = CustomWidgets.widgets
                for (let i = 0; i < list.length; ++i) {
                    const key = "custom." + list[i].id
                    if (!bgRoot._widgetEnabled(key, false)) continue
                    if (Boolean(bgRoot._widgetConfigValue(key, "behindSubject", false)))
                        return true
                }
            }
            return false
        }
        readonly property bool _hasSelectedWidgetOnOutput: GlobalStates.selectedDesktopWidget.startsWith(bgRoot.screenName + "::")
        readonly property bool selectedWidgetBehindSubject: {
            void Config.revision
            const sel = String(GlobalStates.selectedDesktopWidget ?? "")
            const prefix = bgRoot.screenName + "::"
            if (!sel.startsWith(prefix))
                return false
            const key = sel.slice(prefix.length)
            return Boolean(bgRoot._widgetConfigValue(key, "behindSubject", false))
        }
        property string subjectMaskPath: ""
        property bool subjectMaskReady: false
        property bool subjectMaskPending: false
        property string subjectMaskReason: ""
        property string _subjectMaskTargetPath: ""
        property int _subjectMaskReqSeq: 0
        property bool _subjectMaskRelaunchQueued: false
        readonly property string _subjectMaskWallpaperClean: {
            const raw = String(bgRoot.wallpaperPathRaw ?? "")
            return raw.startsWith("file://") ? raw.slice(7) : raw
        }
        readonly property bool _editStageDelayOrMorphing: DesktopEditStage.hosted(bgRoot.screenName)
            && (GlobalStates.widgetEditMode || GlobalStates.desktopEditMode || bgRoot.editStageVisible)
            && (bgRoot.editCard.p < 0.999 || bgRoot._editStageFadeOpacity < 0.999)
        readonly property bool _subjectMaskEligible: (bgRoot.hasBehindSubjectWidget || GlobalStates.widgetEditMode)
            && (!Wallpapers.internalPreviewActive || bgRoot.hasBehindSubjectWidget)
            && !bgRoot.backdropActive
            && !bgRoot.wallpaperIsVideo
            && !bgRoot.wallpaperIsGif
            && bgRoot._subjectMaskWallpaperClean.length > 0

        function _launchSubjectMask(clean: string): void {
            const seq = ++bgRoot._subjectMaskReqSeq
            bgRoot._subjectMaskTargetPath = clean
            bgRoot._subjectMaskRelaunchQueued = false
            bgRoot.subjectMaskReady = false
            bgRoot.subjectMaskPath = ""
            bgRoot.subjectMaskPending = true
            bgRoot.subjectMaskReason = ""
            subjectMaskProc.reqSeq = seq
            subjectMaskProc.targetPath = clean
            subjectMaskProc.command = [
                "/usr/bin/python3",
                Quickshell.shellPath("scripts/wallfx/wallfx_helper.py"),
                "subject-mask",
                clean
            ]
            subjectMaskProc.running = true
        }

        function _syncSubjectMask(): void {
            if (!bgRoot._subjectMaskEligible) {
                bgRoot._subjectMaskReqSeq++
                bgRoot._subjectMaskRelaunchQueued = false
                bgRoot.subjectMaskPath = ""
                bgRoot.subjectMaskReady = false
                bgRoot.subjectMaskPending = false
                bgRoot.subjectMaskReason = (bgRoot.wallpaperIsVideo || bgRoot.wallpaperIsGif) ? "unsupported" : ""
                bgRoot._subjectMaskTargetPath = ""
                if (subjectMaskProc.running)
                    subjectMaskProc.running = false
                return
            }
            const clean = bgRoot._subjectMaskWallpaperClean
            const cached = root._subjectMaskCache[clean]
            if (cached) {
                bgRoot._subjectMaskReqSeq++
                bgRoot._subjectMaskRelaunchQueued = false
                bgRoot._subjectMaskTargetPath = clean
                bgRoot.subjectMaskPending = false
                bgRoot.subjectMaskReady = Boolean(cached.ok && cached.mask)
                bgRoot.subjectMaskPath = cached.ok && cached.mask ? String(cached.mask) : ""
                bgRoot.subjectMaskReason = String(cached.reason ?? "")
                if (subjectMaskProc.running && subjectMaskProc.targetPath !== clean)
                    subjectMaskProc.running = false
                return
            }
            if (bgRoot._subjectMaskTargetPath === clean
                    && subjectMaskProc.running
                    && subjectMaskProc.targetPath === clean)
                return
            // Do not spawn a heavy BiRefNet subprocess mid-animation while the edit stage morphs;
            // cached masks remain usable immediately and uncached ones launch once settled.
            if (bgRoot._editStageDelayOrMorphing)
                return
            // During fast wallpaper preview scrolling, wait briefly for selection to settle
            // before launching an uncached BiRefNet subprocess.
            if (Wallpapers.internalPreviewActive && !_subjectMaskPreviewSettled) {
                bgRoot.subjectMaskReady = false
                bgRoot.subjectMaskPath = ""
                bgRoot.subjectMaskPending = true
                bgRoot.subjectMaskReason = ""
                _subjectMaskPreviewDebounce.restart()
                return
            }
            // If a stale request is still running for another wallpaper,
            // invalidate its sequence WITHOUT overwriting subjectMaskProc.targetPath/reqSeq,
            // stop it, and relaunch on exit.
            if (subjectMaskProc.running) {
                bgRoot._subjectMaskReqSeq++
                bgRoot._subjectMaskTargetPath = clean
                bgRoot._subjectMaskRelaunchQueued = true
                bgRoot.subjectMaskReady = false
                bgRoot.subjectMaskPath = ""
                bgRoot.subjectMaskPending = true
                bgRoot.subjectMaskReason = ""
                subjectMaskProc.running = false
                return
            }
            bgRoot._launchSubjectMask(clean)
        }

        property bool _subjectMaskPreviewSettled: false
        Timer {
            id: _subjectMaskPreviewDebounce
            interval: 420
            repeat: false
            onTriggered: {
                bgRoot._subjectMaskPreviewSettled = true
                bgRoot._syncSubjectMask()
            }
        }
        Timer {
            id: _subjectMaskPostSettleTimer
            interval: bgRoot.hasBehindSubjectWidget ? 120 : 350
            repeat: false
            onTriggered: bgRoot._syncSubjectMask()
        }
        on_SubjectMaskEligibleChanged: {
            bgRoot._subjectMaskPreviewSettled = !Wallpapers.internalPreviewActive
            _subjectMaskPreviewDebounce.stop()
            bgRoot._syncSubjectMask()
        }
        on_SubjectMaskWallpaperCleanChanged: {
            bgRoot._subjectMaskPreviewSettled = !Wallpapers.internalPreviewActive
            _subjectMaskPreviewDebounce.stop()
            bgRoot._syncSubjectMask()
        }
        on_EditStageDelayOrMorphingChanged: {
            if (!bgRoot._editStageDelayOrMorphing)
                _subjectMaskPostSettleTimer.restart()
            else
                _subjectMaskPostSettleTimer.stop()
        }
        Component.onCompleted: {
            Qt.callLater(bgRoot._syncSubjectMask)
            if (bgRoot.hasPan || bgRoot.fillMode === "tile")
                Qt.callLater(bgRoot.updateZoomScale)
        }

        Process {
            id: subjectMaskProc
            property int reqSeq: 0
            property string targetPath: ""
            stdout: StdioCollector {
                onStreamFinished: {
                    const req = subjectMaskProc.targetPath
                    const seq = subjectMaskProc.reqSeq
                    // Discard output from any cancelled/superseded request so it can never poison cache
                    if (seq !== bgRoot._subjectMaskReqSeq || req !== bgRoot._subjectMaskTargetPath)
                        return
                    const rawText = String(text ?? "").trim()
                    if (rawText.length === 0)
                        return
                    let parsed = null
                    try {
                        parsed = JSON.parse(rawText)
                    } catch (_e) {
                        parsed = null
                    }
                    if (!parsed || typeof parsed !== "object") {
                        bgRoot.subjectMaskPending = false
                        bgRoot.subjectMaskReady = false
                        bgRoot.subjectMaskPath = ""
                        bgRoot.subjectMaskReason = "parse_error"
                        return
                    }
                    const reason = String(parsed.reason ?? (parsed.ok ? "" : "no_subject"))
                    // Only cache deterministic outcomes; transient/aborted failures must remain retryable
                    if (parsed.ok && parsed.mask) {
                        root.cacheSubjectMask(req, { ok: true, mask: String(parsed.mask), reason: "" })
                    } else if (reason === "no_subject" || reason === "unsupported") {
                        root.cacheSubjectMask(req, { ok: false, mask: "", reason: reason })
                    }
                    bgRoot.subjectMaskPending = false
                    if (parsed.ok && parsed.mask) {
                        bgRoot.subjectMaskPath = String(parsed.mask)
                        bgRoot.subjectMaskReady = true
                        bgRoot.subjectMaskReason = ""
                    } else {
                        bgRoot.subjectMaskPath = ""
                        bgRoot.subjectMaskReady = false
                        bgRoot.subjectMaskReason = reason
                    }
                }
            }
            onExited: exitCode => {
                if (bgRoot._subjectMaskRelaunchQueued) {
                    bgRoot._subjectMaskRelaunchQueued = false
                    Qt.callLater(bgRoot._syncSubjectMask)
                    return
                }
                if (subjectMaskProc.reqSeq === bgRoot._subjectMaskReqSeq
                        && subjectMaskProc.targetPath === bgRoot._subjectMaskTargetPath
                        && bgRoot.subjectMaskPending) {
                    bgRoot.subjectMaskPending = false
                    bgRoot.subjectMaskReady = false
                    bgRoot.subjectMaskPath = ""
                    bgRoot.subjectMaskReason = exitCode !== 0 ? "helper_error" : "no_subject"
                }
            }
        }
        // Revision counter to force re-evaluation
        property int _zoneRevision: 0
        Connections {
            target: Config
            function onConfigChanged() { bgRoot._zoneRevision++ }
        }
        function _computeZoneOccupants(): var {
            void bgRoot._zoneRevision; // bind to revision
            const zones = ["topLeft", "topCenter", "topRight", "centerLeft", "center", "centerRight", "bottomLeft", "bottomCenter", "bottomRight"];
            let occ = {};
            for (const z of zones) occ[z] = [];
            for (const w of bgRoot._builtinWidgets) {
                if (!bgRoot._widgetEnabled(w.key, w.defaultOn)) continue;
                const strat = bgRoot._widgetConfigValue(w.key, "placementStrategy", "free");
                if (zones.indexOf(strat) >= 0)
                    occ[strat].push({ name: w.key, icon: w.icon, locked: Boolean(bgRoot._widgetConfigValue(w.key, "locked", false)) });
            }
            // Custom widgets
            if (typeof CustomWidgets !== "undefined" && CustomWidgets.ready) {
                const list = CustomWidgets.widgets;
                for (let i = 0; i < list.length; i++) {
                    const cw = list[i];
                    const cwKey = "custom." + cw.id;
                    const enabled = DesktopWidgetLayout.enabled(
                        bgRoot.screenName, cwKey,
                        Config.getNestedValue("background.widgets." + cwKey + ".enable", false));
                    if (!enabled) continue;
                    const strat = String(DesktopWidgetLayout.value(
                        bgRoot.screenName, cwKey, "placementStrategy",
                        Config.getNestedValue("background.widgets." + cwKey + ".placementStrategy", "free")));
                    if (zones.indexOf(strat) >= 0) {
                        const isLocked = Boolean(DesktopWidgetLayout.value(
                            bgRoot.screenName, cwKey, "locked",
                            Config.getNestedValue("background.widgets." + cwKey + ".locked", false)));
                        occ[strat].push({ name: cw.name || cw.id, icon: cw.icon || "widgets", locked: isLocked });
                    }
                }
            }
            return occ;
        }
        readonly property var zoneOccupants: _computeZoneOccupants()

        // Multi-monitor wallpaper support
        // IMPORTANT: Only use WallpaperListener when multi-monitor is enabled.
        // When disabled, use direct config path to preserve QML reactive bindings
        // that Aurora glass/blur depends on.
        readonly property bool _multiMonEnabled: WallpaperListener.multiMonitorEnabled
        readonly property string monitorName: {
            if (CompositorService.isNiri) {
                return modelData.name ?? ""
            } else if (CompositorService.isHyprland && bgRoot.monitor) {
                return bgRoot.monitor.name ?? ""
            }
            return modelData.name ?? ""
        }
        readonly property var wallpaperData: _multiMonEnabled
            ? (WallpaperListener.effectivePerMonitor[monitorName] ?? { path: "" })
            : ({ path: "" })

        // Wallpaper — use per-monitor path when multi-monitor enabled, otherwise direct config
        readonly property string wallpaperPathRaw: {
            const configuredPath = (_multiMonEnabled && wallpaperData.path)
                ? wallpaperData.path
                : (bgRoot.backgroundOptions.wallpaperPath ?? "")
            // Supplies the preview path only. awww eligibility is untouched, so
            // whichever engine already owns this wallpaper keeps owning it.
            return Wallpapers.internalPreviewFor(monitorName, configuredPath)
        }
        readonly property string wallpaperThumbnailPath: bgRoot.backgroundOptions.thumbnailPath ?? bgRoot.wallpaperPathRaw
        readonly property bool enableAnimation: bgRoot.backgroundOptions.enableAnimation ?? true
        // True while ii is the family actually painting the screen. The family
        // LazyLoader can retain the inactive tree, so every heavy source in here
        // has to ask, not assume.
        readonly property bool _familyOwnsScreen: true
        readonly property bool wallpaperIsVideo: WallpaperListener.isVideoPath(wallpaperPathRaw)
        readonly property bool wallpaperIsGif: WallpaperListener.isGifPath(wallpaperPathRaw)
        property string wallpaperPath: bgRoot.wallpaperPathRaw
        readonly property bool wallpaperSafetyTriggered: false

        // Per-wallpaper resolved overrides (Global fallback via WallpaperOverrides)
        readonly property var effectiveOverrides: WallpaperOverrides.resolvedFor(bgRoot.wallpaperPathRaw)
        readonly property string fillMode: String(bgRoot.effectiveOverrides.fillMode ?? "fill")
        readonly property var panOptions: bgRoot.effectiveOverrides.pan ?? ({})
        readonly property real panX: bgRoot.panOptions.x ?? 0.0
        readonly property real panY: bgRoot.panOptions.y ?? 0.0
        readonly property real panZoom: Math.max(1.0, Math.min(3.0, bgRoot.panOptions.zoom ?? 1.0))
        readonly property bool hasPan: bgRoot.fillMode === "fill"
            && (bgRoot.panX !== 0.0 || bgRoot.panY !== 0.0 || bgRoot.panZoom !== 1.0)

        // 0-FBO Flip H/V & Live Color Grading (strict 0-FBO bypass when all params neutral)
        readonly property bool flipH: Boolean(bgRoot.effectiveOverrides.flipH ?? false)
        readonly property bool flipV: Boolean(bgRoot.effectiveOverrides.flipV ?? false)
        readonly property var gradingOpts: bgRoot.effectiveOverrides.grading ?? ({})
        readonly property real gradeBrightness: Math.max(-0.5, Math.min(0.5, Number(bgRoot.gradingOpts.brightness ?? 0.0)))
        readonly property real gradeContrast: Math.max(0.5, Math.min(1.8, Number(bgRoot.gradingOpts.contrast ?? 1.0)))
        readonly property real gradeSaturation: Math.max(0.0, Math.min(2.0, Number(bgRoot.gradingOpts.saturation ?? 1.0)))
        readonly property real gradeHue: Math.max(-180.0, Math.min(180.0, Number(bgRoot.gradingOpts.hue ?? 0.0)))
        readonly property real gradeTintStrength: Math.max(0.0, Math.min(1.0, Number(bgRoot.gradingOpts.tintStrength ?? 0.0)))
        readonly property real gradeVignette: Math.max(0.0, Math.min(1.0, Number(bgRoot.gradingOpts.vignette ?? 0.0)))
        readonly property bool hasActiveGrading: Math.abs(bgRoot.gradeBrightness) > 0.001
            || Math.abs(bgRoot.gradeContrast - 1.0) > 0.001
            || Math.abs(bgRoot.gradeSaturation - 1.0) > 0.001
            || Math.abs(bgRoot.gradeHue) > 0.05
            || bgRoot.gradeTintStrength > 0.001
            || bgRoot.gradeVignette > 0.001
        readonly property bool gradeShaderBackendAllowed: Quickshell.env("QT_QUICK_BACKEND") !== "software"
            && bgRoot.GraphicsInfo.api !== GraphicsInfo.Software
        readonly property bool gradeShaderAllowed: bgRoot.hasActiveGrading && bgRoot.gradeShaderBackendAllowed
        readonly property var currentEffectsSnapshot: {
            const p = bgRoot.wallpaperPathRaw
            const ov = WallpaperOverrides.resolvedFor(p) ?? ({})
            const gr = ov.grading ?? ({})
            const clampNum = (v, lo, hi, fb) => {
                const n = Number(v)
                return Number.isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fb
            }
            return {
                path: p,
                brightness: clampNum(gr.brightness, -0.5, 0.5, 0.0),
                contrast: clampNum(gr.contrast, 0.5, 1.8, 1.0),
                saturation: clampNum(gr.saturation, 0.0, 2.0, 1.0),
                hue: clampNum(gr.hue, -180.0, 180.0, 0.0),
                tintStrength: clampNum(gr.tintStrength, 0.0, 1.0, 0.0),
                vignette: clampNum(gr.vignette, 0.0, 1.0, 0.0),
                flipH: Boolean(ov.flipH ?? false),
                flipV: Boolean(ov.flipV ?? false),
                tintColor: Appearance.colors.colPrimary,
                shaderAllowed: bgRoot.gradeShaderBackendAllowed
            }
        }
        readonly property bool _staticPerSlotEffectsActive: wallpaper.visible && !wallpaper.showingExternalMedia && wallpaper.perSlotEffectsActive

        Component {
            id: wallpaperGradeEffectComponent
            ShaderEffect {
                property variant source
                property real brightness: bgRoot.gradeBrightness
                property real contrast: bgRoot.gradeContrast
                property real saturation: bgRoot.gradeSaturation
                property real hueRad: bgRoot.gradeHue * Math.PI / 180.0
                property real tintStrength: bgRoot.gradeTintStrength
                property real vignette: bgRoot.gradeVignette
                property color tintColor: Appearance.colors.colPrimary
                fragmentShader: Qt.resolvedUrl("shaders/WallpaperGrade.frag.qsb")
            }
        }

        property string _panReadyWallpaperPath: bgRoot.wallpaperPath
        readonly property bool externalMainWallpaperEligible: !((bgRoot.backgroundOptions.backdrop?.enable ?? false) && (bgRoot.backgroundOptions.backdrop?.hideWallpaper ?? false))
            && !bgRoot.hasActiveGrading
            && !bgRoot.flipH
            && !bgRoot.flipV
            && bgRoot.fillMode === AwwwBackend.fillMode
            && AwwwBackend.supportsVisibleMainWallpaper(
                bgRoot.wallpaperPathRaw,
                bgRoot.fillMode,
                false,
                bgRoot.effectsOptions.enableAnimatedBlur ?? false
            )
        readonly property bool effectiveHasPan: bgRoot.hasPan
            && (!bgRoot.externalMainWallpaperEligible || bgRoot._panReadyWallpaperPath === bgRoot.wallpaperPath)
        readonly property bool externalMainWallpaperActive: bgRoot.externalMainWallpaperEligible
            && !bgRoot.effectiveHasPan
            && !bgRoot._staticPerSlotEffectsActive
        property real _manualWallpaperScaleOverride: 0
        property int wallpaperWidth: modelData.width
        property int wallpaperHeight: modelData.height
        readonly property real _wallpaperRenderScale: {
            const sName = String(bgRoot.screenName ?? "")
            const niriScale = Number(NiriService.displayScales?.[sName] ?? NiriService.outputs?.[sName]?.logical?.scale ?? 0)
            if (Number.isFinite(niriScale) && niriScale > 0)
                return niriScale
            const hyprScale = Number(bgRoot.monitor?.scale ?? 0)
            if (Number.isFinite(hyprScale) && hyprScale > 0)
                return hyprScale
            const winDpr = Number(bgRoot.devicePixelRatio ?? 0)
            if (Number.isFinite(winDpr) && winDpr > 0)
                return winDpr
            const scrDpr = Number(bgRoot.screen?.devicePixelRatio ?? 0)
            return (Number.isFinite(scrDpr) && scrDpr > 0) ? scrDpr : 1.0
        }
        readonly property bool _needsWallpaperDimensions: bgRoot.hasPan || bgRoot.fillMode === "tile"
        readonly property size tileSourceSize: Wallpapers.tileSourceSizeFor(
            bgRoot.wallpaperWidth, bgRoot.wallpaperHeight,
            bgRoot.screen?.width ?? 1920, bgRoot.screen?.height ?? 1080, true)
        readonly property size wallpaperSourceSize: bgRoot.fillMode === "tile"
            ? bgRoot.tileSourceSize
            : (bgRoot.fillMode === "center"
                ? Qt.size(0, 0)
                : (((Wallpapers.internalPreviewActive && bgRoot.editStageVisible)
                        || (bgRoot.externalMainWallpaperActive && (bgRoot.editStageVisible || (DesktopEditStage.hosted(bgRoot.screenName) && (GlobalStates.desktopEditMode || GlobalStates.widgetEditMode)))))
                    ? CF.DisplayMetrics.clampTextureSize(
                        bgRoot.screen?.width ?? 1920,
                        bgRoot.screen?.height ?? 1080,
                        bgRoot._wallpaperRenderScale,
                        1600, 0.85)
                    : CF.DisplayMetrics.clampTextureSize(
                        bgRoot.screen?.width ?? 1920,
                        bgRoot.screen?.height ?? 1080,
                        bgRoot._wallpaperRenderScale,
                        4096)))
        readonly property real baseWallpaperScale: Math.max(
            screen.width / Math.max(1, wallpaperWidth),
            screen.height / Math.max(1, wallpaperHeight)
        )
        readonly property real effectiveWallpaperScale: {
            const overrideScale = Number(bgRoot._manualWallpaperScaleOverride)
            const baseScale = Number.isFinite(overrideScale) && overrideScale > 0 ? overrideScale : bgRoot.baseWallpaperScale
            return bgRoot.effectiveHasPan ? baseScale * bgRoot.panZoom : baseScale
        }
        readonly property real scaledWallpaperWidth: bgRoot.wallpaperWidth * bgRoot.effectiveWallpaperScale
        readonly property real scaledWallpaperHeight: bgRoot.wallpaperHeight * bgRoot.effectiveWallpaperScale
        readonly property real panTotalX: Math.max(0, bgRoot.scaledWallpaperWidth - bgRoot.screen.width)
        readonly property real panTotalY: Math.max(0, bgRoot.scaledWallpaperHeight - bgRoot.screen.height)

        // Backdrop mode
        readonly property bool backdropActive: (bgRoot.backgroundOptions.backdrop?.enable ?? false) && (bgRoot.backgroundOptions.backdrop?.hideWallpaper ?? false)

        readonly property int _wallpaperTransitionDurationMs: {
            const transitionBaseDuration = Config.options?.background?.transition?.duration ?? 800
            const qmlTransitionDuration = (Config.options?.background?.transition?.enable ?? true)
                ? Appearance.calcEffectiveDuration(transitionBaseDuration)
                : 0
            const awwwTransitionDuration = AwwwBackend.active ? AwwwBackend.transitionDurationMs : 0
            return Math.max(qmlTransitionDuration, awwwTransitionDuration)
        }
        property string pendingWallpaperMetricsPath: ""
        property string activeWallpaperMetricsPath: ""

        function queueWallpaperMetricsUpdate(path: string): void {
            const normalizedPath = String(path ?? "")
            if (!normalizedPath || normalizedPath.length === 0)
                return
            if (bgRoot.wallpaperIsVideo)
                return

            bgRoot.pendingWallpaperMetricsPath = normalizedPath
            if (bgRoot.activeWallpaperMetricsPath.length === 0)
                bgRoot.startNextWallpaperMetricsRequest()
        }

        function startNextWallpaperMetricsRequest(): void {
            if (bgRoot.pendingWallpaperMetricsPath.length === 0 || getWallpaperSizeProc.running)
                return

            const nextPath = bgRoot.pendingWallpaperMetricsPath
            bgRoot.pendingWallpaperMetricsPath = ""
            bgRoot.activeWallpaperMetricsPath = nextPath
            getWallpaperSizeProc.path = nextPath
            getWallpaperSizeProc.running = true
        }

        function finishWallpaperMetricsRequest(): void {
            bgRoot.activeWallpaperMetricsPath = ""
            if (bgRoot.pendingWallpaperMetricsPath.length > 0)
                bgRoot.startNextWallpaperMetricsRequest()

            if (bgRoot.pendingWallpaperMetricsPath.length === 0)
                bgRoot._manualWallpaperScaleOverride = 0
        }

        // Colors
        property bool shouldBlur: (GlobalStates.screenLocked && (bgRoot.lockBlurOptions.enable ?? false))
        property color dominantColor: Appearance.colors.colPrimary
        property bool dominantColorIsDark: dominantColor.hslLightness < 0.5
        property color colText: {
            if (wallpaperSafetyTriggered)
                return CF.ColorUtils.mix(Appearance.colors.colOnLayer0, Appearance.colors.colPrimary, 0.75);
            return (GlobalStates.screenLocked && shouldBlur) ? Appearance.colors.colOnLayer0 : CF.ColorUtils.colorWithLightness(Appearance.colors.colPrimary, (dominantColorIsDark ? 0.8 : 0.12));
        }
        Behavior on colText {
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        // Dynamic focus based on windows
        property bool hasWindowsOnCurrentWorkspace: {
            try {
                if (CompositorService.isNiri && typeof NiriService !== "undefined" && NiriService.windows && NiriService.workspaces) {
                    const allWs = Object.values(NiriService.workspaces);
                    if (!allWs || allWs.length === 0) return false;
                    const outputName = bgRoot.modelData?.name ?? "";
                    const currentWs = allWs.find(ws => ws.output === outputName
                        && ws.is_active);
                    if (!currentWs) return false;
                    return NiriService.windows.some(w => w.workspace_id === currentWs.id);
                }
                if (CompositorService.isHyprland && monitor && monitor.activeWorkspace) {
                    const wsId = monitor.activeWorkspace.id;
                    return relevantWindows.some(w => w.workspace.id === wsId);
                }
                return relevantWindows.length > 0;
            } catch (e) { return false; }
        }

        property bool focusWindowsPresent: !GlobalStates.screenLocked && hasWindowsOnCurrentWorkspace
        property real focusPresenceProgress: focusWindowsPresent ? 1 : 0
        Behavior on focusPresenceProgress {
            enabled: Appearance.animationsEnabled
            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        // Per-widget window fade factor (applied to widget contentLayer + desktop items,
        // NEVER to widgetCanvas or widgetEditChromeOverlay so edit controls stay 100% opaque).
        readonly property real widgetWindowFadeOpacity: {
            const dynOp = Math.max(0, Math.min(100, Number(Config.options?.background?.widgets?.dynamicOpacity) || 0))
            if (dynOp <= 0 || !bgRoot.focusWindowsPresent)
                return 1
            return 1 - (dynOp / 100) * bgRoot.focusPresenceProgress
        }

        // Runtime invariant:
        // - _manualWallpaperScaleOverride is temporary and must return to 0 after reveal/metrics settle.
        // - _awwwRevealOpacity must return to 1 after each wallpaper transition.
        // - _blurTransitionFactor must return to 1 even if transitions overlap.
        // This avoids stale zoom/overlay artifacts during rapid wallpaper changes.

        // Blur suppression during wallpaper transitions — briefly fades blur out
        // so awww/crossfader transitions are visible, then fades back in.
        property real _blurTransitionFactor: 1
        property int _blurHoldDurationMs: 0
        function beginBlurSuppression(totalTransitionMs: int): void {
            if (!bgRoot.blurRequestedByWorkspace)
                return
            const holdMs = Math.max(0, totalTransitionMs)
            _blurTransitionAnimation.stop()
            bgRoot._blurHoldDurationMs = holdMs
            _blurTransitionAnimation.restart()
            _blurTransitionSafetyTimer.interval = holdMs + Appearance.calcEffectiveDuration(800)
            _blurTransitionSafetyTimer.restart()
        }
        SequentialAnimation {
            id: _blurTransitionAnimation
            NumberAnimation {
                target: bgRoot; property: "_blurTransitionFactor"
                to: 0; duration: Math.round(Appearance.calcEffectiveDuration(200) * bgRoot._blurTransitionFactor); easing.type: Easing.OutQuad
            }
            PauseAnimation {
                duration: bgRoot._blurHoldDurationMs
            }
            NumberAnimation {
                target: bgRoot; property: "_blurTransitionFactor"
                to: 1; duration: Appearance.calcEffectiveDuration(400); easing.type: Easing.InOutQuad
            }
        }
        Timer {
            id: _blurTransitionSafetyTimer
            interval: bgRoot._wallpaperTransitionDurationMs + Appearance.calcEffectiveDuration(1200)
            repeat: false
            onTriggered: bgRoot._blurTransitionFactor = 1
        }

        readonly property bool blurRequestedByWorkspace: {
            const effects = bgRoot.effectsOptions;
            return Boolean(effects?.enableBlur && (effects?.blurRadius ?? 0) > 0 && bgRoot.focusPresenceProgress > 0 && !GlobalStates.widgetEditMode && !bgRoot.editStageVisible);
        }

        property real blurProgress: {
            if (!bgRoot.blurRequestedByWorkspace) return 0;
            return focusPresenceProgress * _blurTransitionFactor;
        }

        Connections {
            target: Wallpapers
            function onWallpaperBlurTransitionRequested(targetMonitors, durationMs): void {
                if (!targetMonitors || targetMonitors.length === 0 || targetMonitors.indexOf(bgRoot.monitorName) >= 0)
                    bgRoot.beginBlurSuppression(durationMs)
            }
            function onInternalPreviewActiveChanged(): void {
                if (!Wallpapers.internalPreviewActive && bgRoot._needsWallpaperDimensions)
                    bgRoot.updateZoomScale()
            }
        }

        // Layer props
        screen: modelData
        exclusionMode: ExclusionMode.Ignore
        // Keep background behind the lock surface. Moving this to Overlay can capture input.
        WlrLayershell.layer: WlrLayer.Bottom
        WlrLayershell.namespace: "quickshell:background"
        // Desktop cursor menus do not use Qt's pointer/keyboard popup grab.
        // OnDemand routes Escape to this owner after a desktop click, without
        // taking focus from apps merely because the background is visible.
        WlrLayershell.keyboardFocus: bgRoot._needsKeyboardFocus
            ? WlrKeyboardFocus.OnDemand
            : WlrKeyboardFocus.None
        anchors { top: true; bottom: true; left: true; right: true }
        color: {
            if (!bgRoot.wallpaperSafetyTriggered || bgRoot.wallpaperIsVideo) return "transparent";
            return CF.ColorUtils.mix(Appearance.colors.colLayer0, Appearance.colors.colPrimary, 0.75);
        }
        Behavior on color {
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        onWallpaperPathChanged: {
            const normalizedPath = String(bgRoot.wallpaperPath ?? "")
            const cleanPath = CF.FileUtils.trimFileProtocol(normalizedPath)
            const cachedDim = root._wallpaperSizeCache[normalizedPath] ?? Wallpapers.wallpaperDimensionsFor(cleanPath)
            if (cachedDim && cachedDim.width > 0 && cachedDim.height > 0) {
                bgRoot.wallpaperWidth = cachedDim.width
                bgRoot.wallpaperHeight = cachedDim.height
            } else if (!bgRoot.wallpaperIsVideo) {
                bgRoot.wallpaperWidth = modelData.width
                bgRoot.wallpaperHeight = modelData.height
            }
            if (bgRoot.hasPan && bgRoot.externalMainWallpaperEligible) {
                bgRoot._panReadyWallpaperPath = ""
                panActivationTimer.restart()
            } else {
                bgRoot._panReadyWallpaperPath = normalizedPath
                panActivationTimer.stop()
            }
            bgRoot._manualWallpaperScaleOverride = 0
            if (!Wallpapers._applyInProgress) {
                if (bgRoot.blurRequestedByWorkspace) {
                    bgRoot.beginBlurSuppression(bgRoot._wallpaperTransitionDurationMs)
                } else {
                    _blurTransitionAnimation.stop()
                    _blurTransitionSafetyTimer.stop()
                    bgRoot._blurTransitionFactor = 1
                }
            }
            bgRoot.updateZoomScale()
        }

        onFillModeChanged: {
            if (bgRoot.fillMode === "tile" || bgRoot.hasPan)
                bgRoot.updateZoomScale()
        }

        onHasPanChanged: {
            if (bgRoot.hasPan) {
                bgRoot.updateZoomScale()
                return
            }
            bgRoot._panReadyWallpaperPath = String(bgRoot.wallpaperPath ?? "")
            panActivationTimer.stop()
            if (bgRoot.fillMode !== "tile")
                wallpaperSizeDebounce.stop()
        }

        onPanZoomChanged: {
            const normalizedPath = String(bgRoot.wallpaperPath ?? "")
            if (!bgRoot.hasPan) {
                bgRoot._panReadyWallpaperPath = normalizedPath
                panActivationTimer.stop()
                if (bgRoot.fillMode !== "tile")
                    wallpaperSizeDebounce.stop()
                return
            }

            if (bgRoot.externalMainWallpaperEligible && bgRoot._panReadyWallpaperPath !== normalizedPath)
                return

            bgRoot._panReadyWallpaperPath = normalizedPath
            bgRoot.updateZoomScale()
        }

        on_NeedsWallpaperDimensionsChanged: {
            if (bgRoot._needsWallpaperDimensions)
                bgRoot.updateZoomScale()
            else
                wallpaperSizeDebounce.stop()
        }

        function updateZoomScale(): void {
            const needsDims = bgRoot.hasPan || bgRoot.fillMode === "tile"
            if (!needsDims) {
                wallpaperSizeDebounce.stop()
                return
            }
            const cleanPath = CF.FileUtils.trimFileProtocol(String(bgRoot.wallpaperPath ?? ""))
            const cached = root._wallpaperSizeCache[bgRoot.wallpaperPath] ?? Wallpapers.wallpaperDimensionsFor(cleanPath)
            if (cached && cached.width > 0 && cached.height > 0) {
                bgRoot.wallpaperWidth = cached.width
                bgRoot.wallpaperHeight = cached.height
                bgRoot._manualWallpaperScaleOverride = 0
                wallpaperSizeDebounce.stop()
                return
            }
            wallpaperSizeDebounce.restart()
        }

        Timer {
            id: panActivationTimer
            interval: bgRoot._wallpaperTransitionDurationMs + 120
            repeat: false
            onTriggered: {
                const normalizedPath = String(bgRoot.wallpaperPath ?? "")
                bgRoot._panReadyWallpaperPath = normalizedPath
                if (bgRoot._needsWallpaperDimensions)
                    bgRoot.updateZoomScale()
            }
        }

        Timer {
            id: wallpaperSizeDebounce
            // Probe image header quickly so pan/zoom & tile metrics settle
            // immediately without stalling transitions.
            interval: 16
            repeat: false
            onTriggered: {
                if (!(bgRoot.hasPan || bgRoot.fillMode === "tile")) return;
                if (!bgRoot.wallpaperPath || bgRoot.wallpaperPath.length === 0) return;
                if (bgRoot.wallpaperIsVideo) return;
                if (bgRoot.wallpaperSafetyTriggered) return;

                // Check shared cache before spawning a subprocess
                const cleanPath = CF.FileUtils.trimFileProtocol(String(bgRoot.wallpaperPath ?? ""))
                const cached = root._wallpaperSizeCache[bgRoot.wallpaperPath] ?? Wallpapers.wallpaperDimensionsFor(cleanPath)
                if (cached && cached.width > 0 && cached.height > 0) {
                    bgRoot.wallpaperWidth = cached.width
                    bgRoot.wallpaperHeight = cached.height
                    bgRoot._manualWallpaperScaleOverride = 0
                    return
                }

                bgRoot.queueWallpaperMetricsUpdate(bgRoot.wallpaperPath)
            }
        }

        Process {
            id: getWallpaperSizeProc
            property string path: bgRoot.wallpaperPath
            // Reads only image dimensions via Alis's native Rust image header probe.
            command: [Quickshell.shellPath("scripts/native-dispatch"), "image", "identify", CF.FileUtils.trimFileProtocol(String(path ?? ""))]
            stdout: StdioCollector {
                id: wallpaperSizeOutputCollector
                onStreamFinished: {
                    const requestPath = bgRoot.activeWallpaperMetricsPath || getWallpaperSizeProc.path
                    const output = (wallpaperSizeOutputCollector.text ?? "").trim();
                    const parts = output.split(/\s+/).filter(Boolean);
                    const width = Number(parts[0]);
                    const height = Number(parts[1]);
                    const screenWidth = bgRoot.screen?.width ?? 0;
                    const screenHeight = bgRoot.screen?.height ?? 0;

                    if (!Number.isFinite(width) || !Number.isFinite(height) || width <= 0 || height <= 0 || screenWidth <= 0 || screenHeight <= 0) {
                        console.warn("[Background] Failed to parse wallpaper size:", output);
                        bgRoot._manualWallpaperScaleOverride = 0
                        return;
                    }

                    const cleanReq = CF.FileUtils.trimFileProtocol(String(requestPath ?? ""))
                    root.cacheWallpaperSize(requestPath, Math.round(width), Math.round(height))
                    Wallpapers._cacheWallpaperDimensions(cleanReq, Math.round(width), Math.round(height))

                    if (requestPath !== bgRoot.wallpaperPath)
                        return

                    bgRoot.wallpaperWidth = Math.round(width);
                    bgRoot.wallpaperHeight = Math.round(height);
                    bgRoot._manualWallpaperScaleOverride = 0
                }
            }
            onExited: bgRoot.finishWallpaperMetricsRequest()
            onRunningChanged: {
                if (!running && bgRoot.activeWallpaperMetricsPath.length > 0)
                    Qt.callLater(bgRoot.finishWallpaperMetricsRequest)
            }
        }

        Item {
            id: backgroundSceneRoot
            anchors.fill: parent

            Rectangle {
                anchors.fill: parent
                z: -5
                visible: bgRoot.editStageVisible && (wallpaper.ready || bgRoot.wallpaperIsGif || bgRoot.wallpaperIsVideo)
                color: Qt.rgba(0.025, 0.035, 0.05, 0.92 * bgRoot.editCard.p * bgRoot._editStageFadeOpacity)
            }

            Item {
                id: desktopStage
                objectName: "backgroundDesktopStage"
                width: parent.width
                height: parent.height
                clip: bgRoot.effectiveHasPan || bgRoot.editStageVisible
                opacity: bgRoot.editStageVisible ? (bgRoot.externalMainWallpaperActive ? bgRoot._editStageFadeOpacity : (0.55 + 0.45 * bgRoot._editStageFadeOpacity)) : 1
                transform: [
                    Scale {
                        xScale: bgRoot.editCard.s
                        yScale: bgRoot.editCard.s
                    },
                    Translate {
                        x: bgRoot.editCard.x
                        y: bgRoot.editCard.y
                    }
                ]

            // Wallpaper container - used as reference for blur and widgets
            Item {
                id: wallpaperContainer
                objectName: "desktopWallpaperContainer"

                readonly property bool showInternalStaticWallpaper: !bgRoot.externalMainWallpaperActive
                    || bgRoot.editStageVisible
                    || (DesktopEditStage.hosted(bgRoot.screenName) && (GlobalStates.desktopEditMode || GlobalStates.widgetEditMode))
                readonly property bool localBlurNeedsStaticTexture: Appearance.effectsEnabled
                    && bgRoot.blurRequestedByWorkspace
                    && !Appearance.lowPowerMode
                readonly property bool lockBlurNeedsStaticTexture: (bgRoot.lockBlurOptions.enable ?? false)
                    && (GlobalStates.screenLocked || scaleAnim.running)
                readonly property bool needsStaticTexture: !bgRoot.backdropActive
                    && !bgRoot.wallpaperIsGif && !bgRoot.wallpaperIsVideo
                    && (showInternalStaticWallpaper || localBlurNeedsStaticTexture
                        || lockBlurNeedsStaticTexture)
                readonly property bool needsWallpaperLayer: !bgRoot.backdropActive
                    && (showInternalStaticWallpaper || localBlurNeedsStaticTexture
                        || lockBlurNeedsStaticTexture
                        || bgRoot.wallpaperIsGif || bgRoot.wallpaperIsVideo
                        || wallpaper.transitionBusy)
                property string _gifHandoffSource: ""
                readonly property var _gifSecondaryTileSourceSize: (bgRoot.fillMode === "tile" && bgRoot.tileSourceSize.width > 0 && bgRoot.tileSourceSize.height > 0)
                    ? bgRoot.tileSourceSize
                    : undefined

                function _cleanMediaPath(p): string {
                    return CF.FileUtils.trimFileProtocol(String(p ?? "")).trim()
                }

                function _mediaFileUrl(p): string {
                    const s = String(p ?? "")
                    if (!s) return ""
                    return s.startsWith("file://") ? s : (s.startsWith("/") ? ("file://" + s) : s)
                }

                Timer {
                    id: gifHandoffClearTimer
                    interval: 1500
                    repeat: false
                    onTriggered: wallpaperContainer._gifHandoffSource = ""
                }
                property real _animPanX: bgRoot.panX
                property real _animPanY: bgRoot.panY
                Behavior on _animPanX {
                    enabled: Appearance.animationsEnabled && bgRoot.effectiveHasPan
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }
                Behavior on _animPanY {
                    enabled: Appearance.animationsEnabled && bgRoot.effectiveHasPan
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }
                readonly property real _clampedAnimPanX: Math.max(-1.0, Math.min(1.0, _animPanX))
                readonly property real _clampedAnimPanY: Math.max(-1.0, Math.min(1.0, _animPanY))
                readonly property real _liveExcessX: Math.max(0, width - bgRoot.screen.width)
                readonly property real _liveExcessY: Math.max(0, height - bgRoot.screen.height)
                readonly property real panOffsetX: bgRoot.effectiveHasPan
                    ? (-(_liveExcessX / 2) + (_clampedAnimPanX * (_liveExcessX / 2)))
                    : 0
                readonly property real panOffsetY: bgRoot.effectiveHasPan
                    ? (-(_liveExcessY / 2) + (_clampedAnimPanY * (_liveExcessY / 2)))
                    : 0
                readonly property real targetX: bgRoot.effectiveHasPan
                    ? (-(bgRoot.panTotalX / 2) + (bgRoot.panX * (bgRoot.panTotalX / 2)))
                    : 0
                readonly property real targetY: bgRoot.effectiveHasPan
                    ? (-(bgRoot.panTotalY / 2) + (bgRoot.panY * (bgRoot.panTotalY / 2)))
                    : 0
                readonly property real targetWidth: bgRoot.effectiveHasPan ? bgRoot.scaledWallpaperWidth : bgRoot.screen.width
                readonly property real targetHeight: bgRoot.effectiveHasPan ? bgRoot.scaledWallpaperHeight : bgRoot.screen.height
                x: panOffsetX
                y: panOffsetY
                width: targetWidth
                height: targetHeight
                Behavior on width {
                    enabled: Appearance.animationsEnabled && bgRoot.effectiveHasPan
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }
                Behavior on height {
                    enabled: Appearance.animationsEnabled && bgRoot.effectiveHasPan
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }

                // Inner graded host owns WallpaperGrade.frag.qsb as a child of wallpaperContainer
                // so sibling GaussianBlur (blurAlwaysLoader & lock blurLoader) sampling
                // wallpaperContainer always receives the post-grading + flipped pixels, while
                // keeping strict 0-FBO bypass whenever all grading params are neutral.
                Item {
                    id: wallpaperGradedHost
                    objectName: "desktopWallpaperGradedHost"
                    anchors.fill: parent
                    layer.enabled: bgRoot.gradeShaderAllowed && !bgRoot._staticPerSlotEffectsActive
                    layer.smooth: true
                    layer.effect: wallpaperGradeEffectComponent

                // Inner media host owns 0-FBO Scale Flip H/V
                Item {
                    id: wallpaperMediaHost
                    objectName: "desktopWallpaperMediaHost"
                    anchors.fill: parent
                    transform: Scale {
                        origin.x: wallpaperMediaHost.width / 2
                        origin.y: wallpaperMediaHost.height / 2
                        xScale: (bgRoot.flipH && !bgRoot._staticPerSlotEffectsActive) ? -1 : 1
                        yScale: (bgRoot.flipV && !bgRoot._staticPerSlotEffectsActive) ? -1 : 1
                    }

                // Unified wallpaper crossfader (static images + animated video/GIF proxy transitions)
                WallpaperCrossfader {
                    id: wallpaper
                    objectName: "desktopWallpaper"
                    anchors.fill: parent
                    z: 10
                    visible: !bgRoot.backdropActive
                    opacity: (wallpaperContainer.showInternalStaticWallpaper
                        || bgRoot.wallpaperIsGif || bgRoot.wallpaperIsVideo
                        || wallpaper.transitionBusy) ? 1 : 0
                    layer.enabled: wallpaperContainer.needsStaticTexture
                        && !wallpaperContainer.showInternalStaticWallpaper
                        && !wallpaper.showingExternalMedia
                        && !wallpaper.transitionBusy
                    enableAnimatedMedia: true
                    source: (!wallpaperContainer.needsWallpaperLayer || bgRoot.wallpaperSafetyTriggered)
                        ? "" : bgRoot.wallpaperPath
                    incomingEffects: bgRoot.currentEffectsSnapshot
                    enableTransitions: (!AwwwBackend.active || wallpaperContainer.showInternalStaticWallpaper || bgRoot.wallpaperIsGif || bgRoot.wallpaperIsVideo)
                        && (Config.options?.background?.transition?.enable ?? true)
                    transitionType: Config.options?.background?.transition?.type ?? "alisMelt"
                    transitionDirection: Config.options?.background?.transition?.direction ?? "right"
                    transitionBaseDuration: Config.options?.background?.transition?.duration ?? 800
                    fillMode: bgRoot.fillMode === "fit" ? Image.PreserveAspectFit
                            : bgRoot.fillMode === "tile" ? Image.Tile
                            : bgRoot.fillMode === "center" ? Image.Pad
                            : Image.PreserveAspectCrop
                    sourceSize: bgRoot.wallpaperSourceSize
                    resolveExternalMediaItem: function(path) {
                        const clean = wallpaperContainer._cleanMediaPath(path)
                        if (!clean) return null
                        if (WallpaperListener.isVideoPath(clean))
                            return videoWallpaper.outputForSource(clean)
                        if (WallpaperListener.isGifPath(clean)) {
                            const secItem = gifSecondaryLoader.item
                            if (secItem && wallpaperContainer._cleanMediaPath(secItem.source) === clean)
                                return secItem
                            if (wallpaperContainer._cleanMediaPath(gifWallpaper.source) === clean)
                                return gifWallpaper
                        }
                        return null
                    }
                    isExternalMediaReady: function(path) {
                        const clean = wallpaperContainer._cleanMediaPath(path)
                        if (!clean) return false
                        if (WallpaperListener.isVideoPath(clean))
                            return videoWallpaper.isSourceReady(clean)
                        if (WallpaperListener.isGifPath(clean)) {
                            const secItem = gifSecondaryLoader.item
                            if (secItem && wallpaperContainer._cleanMediaPath(secItem.source) === clean)
                                return secItem.status === AnimatedImage.Ready
                            if (wallpaperContainer._cleanMediaPath(gifWallpaper.source) === clean)
                                return gifWallpaper.status === AnimatedImage.Ready
                        }
                        return false
                    }
                    externalMediaSizeFor: function(path) {
                        const clean = wallpaperContainer._cleanMediaPath(path)
                        if (!clean) return Qt.size(0, 0)
                        if (WallpaperListener.isVideoPath(clean))
                            return videoWallpaper.videoSizeForSource(clean)
                        if (WallpaperListener.isGifPath(clean)) {
                            const secItem = gifSecondaryLoader.item
                            if (secItem && wallpaperContainer._cleanMediaPath(secItem.source) === clean)
                                return Qt.size(secItem.implicitWidth, secItem.implicitHeight)
                            if (wallpaperContainer._cleanMediaPath(gifWallpaper.source) === clean)
                                return Qt.size(gifWallpaper.implicitWidth, gifWallpaper.implicitHeight)
                        }
                        return Qt.size(0, 0)
                    }

                    onTransitionStarted: {
                        const state = wallpaper.renderState()
                        Wallpapers.publishTransitionMeta(wallpaper.activeTransitionDescriptor())
                        Wallpapers.liquidWallpaperTransitionFinished(state.pendingSource || state.source)
                    }

                    onExternalMediaCommitted: (committedSource) => {
                        const cleanDisp = wallpaperContainer._cleanMediaPath(committedSource)
                        if (WallpaperListener.isVideoPath(cleanDisp))
                            videoWallpaper.commitExternalTransition(committedSource)
                        if (WallpaperListener.isGifPath(cleanDisp)) {
                            if (wallpaperContainer._cleanMediaPath(gifWallpaper.source) !== cleanDisp) {
                                wallpaperContainer._gifHandoffSource = committedSource
                                gifHandoffClearTimer.restart()
                            } else {
                                wallpaperContainer._gifHandoffSource = ""
                                gifHandoffClearTimer.stop()
                            }
                        } else {
                            wallpaperContainer._gifHandoffSource = ""
                            gifHandoffClearTimer.stop()
                        }
                    }

                    onTransitionFinished: {
                        Wallpapers.liquidWallpaperTransitionFinished(wallpaper.renderState().displayedSource)
                    }
                }

                Connections {
                    target: Wallpapers
                    function onPrepareWallpaperTransition(_fromPath, toPath, targetMonitor): void {
                        if (targetMonitor && targetMonitor.length > 0 && targetMonitor !== bgRoot.monitorName)
                            return
                        if (!bgRoot.backdropActive && wallpaper.visible)
                            wallpaper.freezeOutgoingEffects(bgRoot.currentEffectsSnapshot, toPath)
                    }
                }

                // Animated GIF wallpaper
                // Always loaded for GIFs: plays when animation enabled, frozen (first frame) when disabled
                AnimatedImage {
                    id: gifWallpaper
                    anchors.fill: parent
                    z: 1
                    visible: opacity > 0 && !bgRoot.backdropActive && (bgRoot.wallpaperIsGif || wallpaper.retainedGifSource !== "") && (!bgRoot.externalMainWallpaperActive || bgRoot.editStageVisible)
                    opacity: (status === AnimatedImage.Ready && (bgRoot.wallpaperIsGif || wallpaper.retainedGifSource !== "")) ? 1 : 0
                    cache: false
                    playing: visible && bgRoot.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive
                        && !(wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                    asynchronous: true
                    source: (bgRoot.wallpaperSafetyTriggered || bgRoot.backdropActive)
                        ? ""
                        : (wallpaper.secondaryGifSource !== "" && wallpaper.retainedGifSource !== "")
                            ? wallpaperContainer._mediaFileUrl(wallpaper.retainedGifSource)
                            : (bgRoot.wallpaperIsGif && bgRoot.wallpaperPathRaw)
                                ? (bgRoot.wallpaperPathRaw.startsWith("/") ? ("file://" + bgRoot.wallpaperPathRaw) : bgRoot.wallpaperPathRaw)
                                : wallpaperContainer._mediaFileUrl(wallpaper.retainedGifSource)
                    fillMode: bgRoot.fillMode === "fit" ? Image.PreserveAspectFit
                            : bgRoot.fillMode === "tile" ? Image.Tile
                            : bgRoot.fillMode === "center" ? Image.Pad
                            : Image.PreserveAspectCrop
                    horizontalAlignment: bgRoot.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                    verticalAlignment: bgRoot.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                    sourceSize: (bgRoot.fillMode === "tile" && bgRoot.tileSourceSize.width > 0 && bgRoot.tileSourceSize.height > 0)
                        ? bgRoot.tileSourceSize
                        : undefined

                    onStatusChanged: {
                        if (status === AnimatedImage.Ready) {
                            wallpaper.notifyExternalMediaReady(String(source))
                            if (wallpaperContainer._gifHandoffSource !== ""
                                    && wallpaperContainer._cleanMediaPath(source) === wallpaperContainer._cleanMediaPath(wallpaperContainer._gifHandoffSource)) {
                                wallpaperContainer._gifHandoffSource = ""
                                gifHandoffClearTimer.stop()
                            }
                        } else if (status === AnimatedImage.Error) {
                            wallpaper.notifyExternalMediaError(String(source))
                        }
                    }

                    onPlayingChanged: {
                        if (!playing && wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                            currentFrame = 0
                    }

                    layer.enabled: visible && Appearance.effectsEnabled
                        && (bgRoot.effectsOptions.enableAnimatedBlur ?? false)
                        && (bgRoot.effectsOptions.blurRadius ?? 0) > 0
                    layer.effect: GaussianBlur {
                        radius: Math.round((bgRoot.effectsOptions.blurRadius ?? 32) * Math.max(0, Math.min(1, (bgRoot.effectsOptions.thumbnailBlurStrength ?? 50) / 100)))
                        // Cap samples — beyond ~33 the visual difference is imperceptible
                        // but the fragment shader cost grows linearly. See #159.
                        samples: Math.min(33, radius * 2 + 1)
                    }
                }

                // Secondary GIF decoder strictly active while transitioning GIF -> GIF (plus 1-frame handoff)
                Loader {
                    id: gifSecondaryLoader
                    anchors.fill: parent
                    z: 0
                    active: !bgRoot.backdropActive && !bgRoot.wallpaperSafetyTriggered
                        && (wallpaper.secondaryGifSource !== "" || wallpaperContainer._gifHandoffSource !== "")
                    asynchronous: false
                    sourceComponent: AnimatedImage {
                        id: gifSecondaryWallpaper
                        anchors.fill: parent
                        visible: opacity > 0
                        opacity: status === AnimatedImage.Ready ? 1 : 0
                        cache: false
                        asynchronous: true
                        playing: visible && bgRoot.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive
                            && !(wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                        source: wallpaperContainer._mediaFileUrl(
                            wallpaper.secondaryGifSource !== "" ? wallpaper.secondaryGifSource : wallpaperContainer._gifHandoffSource)
                        fillMode: bgRoot.fillMode === "fit" ? Image.PreserveAspectFit
                                : bgRoot.fillMode === "tile" ? Image.Tile
                                : bgRoot.fillMode === "center" ? Image.Pad
                                : Image.PreserveAspectCrop
                        horizontalAlignment: bgRoot.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                        verticalAlignment: bgRoot.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                        sourceSize: wallpaperContainer._gifSecondaryTileSourceSize

                        onStatusChanged: {
                            if (status === AnimatedImage.Ready)
                                wallpaper.notifyExternalMediaReady(String(source))
                            else if (status === AnimatedImage.Error)
                                wallpaper.notifyExternalMediaError(String(source))
                        }

                        onPlayingChanged: {
                            if (!playing && wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                                currentFrame = 0
                        }

                        layer.enabled: visible && Appearance.effectsEnabled
                            && (bgRoot.effectsOptions.enableAnimatedBlur ?? false)
                            && (bgRoot.effectsOptions.blurRadius ?? 0) > 0
                        layer.effect: GaussianBlur {
                            radius: Math.round((bgRoot.effectsOptions.blurRadius ?? 32) * Math.max(0, Math.min(1, (bgRoot.effectsOptions.thumbnailBlurStrength ?? 50) / 100)))
                            samples: Math.min(33, radius * 2 + 1)
                        }
                    }
                }

                // Video wallpaper (Qt Multimedia)
                // Two-slot crossfader: a single Video tears down its pipeline on
                // every source change, so switching between two videos went black
                // and popped. This keeps the outgoing clip playing until the new
                // one has decoded a frame.
                VideoCrossfader {
                    id: videoWallpaper
                    anchors.fill: parent
                    externalTransitionOwned: !bgRoot.backdropActive && wallpaper.enableAnimatedMedia
                    holdIncomingFrameZero: wallpaper.holdIncomingVideoFrameZero
                    visible: opacity > 0 && !bgRoot.backdropActive && bgRoot._familyOwnsScreen && (bgRoot.wallpaperIsVideo || wallpaper.retainedVideoSource !== "")
                    opacity: (bgRoot.wallpaperIsVideo || wallpaper.retainedVideoSource !== "") ? 1 : 0
                    // The family loader can keep this whole tree alive after a
                    // switch, and nothing else in these gates knows which family
                    // owns the screen — so both backgrounds kept a 4K video
                    // decoding at once and every switch added another. Clearing
                    // the source releases the decoder outright instead of only
                    // pausing it; the transition overlay covers the swap.
                    source: {
                        if (bgRoot.wallpaperSafetyTriggered || bgRoot.backdropActive) return "";
                        if (!bgRoot._familyOwnsScreen) return "";
                        if (bgRoot.wallpaperIsVideo) return bgRoot.wallpaperPathRaw;
                        return wallpaper.retainedVideoSource;
                    }
                    fillMode: bgRoot.fillMode === "fit" ? VideoOutput.PreserveAspectFit : VideoOutput.PreserveAspectCrop
                    enableTransitions: Config.options?.background?.transition?.enable ?? true
                    transitionBaseDuration: Config.options?.background?.transition?.duration ?? 800
                    shouldPlay: bgRoot.enableAnimation && !GlobalStates.screenLocked
                        && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive
                        && bgRoot._familyOwnsScreen
                        && visible
                    onSlotFrameReady: (normalizedSource, _slotIndex, _frameSize) => wallpaper.notifyExternalMediaReady(normalizedSource)
                    onSlotMediaError: (normalizedSource) => wallpaper.notifyExternalMediaError(normalizedSource)
                    onVideoSizeChanged: {
                        if (bgRoot.wallpaperIsVideo && videoSize.width > 0 && videoSize.height > 0) {
                            bgRoot.wallpaperWidth = Math.round(videoSize.width)
                            bgRoot.wallpaperHeight = Math.round(videoSize.height)
                            bgRoot._manualWallpaperScaleOverride = 0
                        }
                    }

                    layer.enabled: visible && Appearance.effectsEnabled
                        && (bgRoot.effectsOptions.enableAnimatedBlur ?? false)
                        && (bgRoot.effectsOptions.blurRadius ?? 0) > 0
                    layer.effect: GaussianBlur {
                        radius: Math.round((bgRoot.effectsOptions.blurRadius ?? 32) * Math.max(0, Math.min(1, (bgRoot.effectsOptions.thumbnailBlurStrength ?? 50) / 100)))
                        // See #159 — cap samples to bound fragment shader cost
                        samples: Math.min(33, radius * 2 + 1)
                    }
                }
                }
                }
            }

            // Always-on wallpaper blur — reads wallpaperContainer when internal (inheriting
            // Flip H/V & Live Grading), or hidden wallpaper texture when awww owns main display.
            Loader {
                id: blurAlwaysLoader
                objectName: "desktopWallpaperBlurLoader"
                z: 1
                asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                active: Appearance.effectsEnabled
                        && bgRoot.blurRequestedByWorkspace
                        && !Appearance.lowPowerMode
                        && !blurLoader.active
                        && !bgRoot.backdropActive
                        && !bgRoot.wallpaperIsGif
                        && !bgRoot.wallpaperIsVideo
                visible: bgRoot.blurProgress > 0
                anchors.fill: wallpaperContainer
                sourceComponent: Item {
                    anchors.fill: parent
                    opacity: bgRoot.blurProgress

                    GaussianBlur {
                        anchors.fill: parent
                        source: wallpaperContainer.showInternalStaticWallpaper ? wallpaperContainer : wallpaper
                        radius: bgRoot.effectsOptions.blurRadius ?? 32
                        // See #159 — cap samples to bound fragment shader cost
                        samples: Math.min(33, radius * 2 + 1)
                    }
                }
            }

            Loader {
                id: blurLoader
                objectName: "desktopLockBlurLoader"
                z: 2
                asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                active: (bgRoot.lockBlurOptions.enable ?? false) && (GlobalStates.screenLocked || scaleAnim.running)
                anchors.fill: wallpaperContainer
                scale: GlobalStates.screenLocked ? (bgRoot.lockBlurOptions.extraZoom ?? 1) : 1
                Behavior on scale {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        id: scaleAnim
                        duration: Appearance.animation.elementMoveEnter.duration
                        easing.type: Appearance.animation.elementMoveEnter.type
                        easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve
                    }
                }
                sourceComponent: GaussianBlur {
                    source: wallpaperContainer.showInternalStaticWallpaper ? wallpaperContainer : wallpaper
                    radius: GlobalStates.screenLocked ? (bgRoot.lockBlurOptions.radius ?? 0) : 0
                    // See #159 — cap samples to bound fragment shader cost
                    samples: Math.min(33, radius * 2 + 1)
                    Rectangle {
                        opacity: GlobalStates.screenLocked ? 1 : 0
                        anchors.fill: parent
                        color: CF.ColorUtils.transparentize(Appearance.colors.colLayer0, 0.7)
                    }
                }
            }

            // Dimming overlay
            Rectangle {
                id: dimOverlay
                anchors.fill: parent
                visible: !bgRoot.backdropActive
                z: 10
                color: {
                    const effects = bgRoot.effectsOptions;
                    const baseSafe = Math.max(0, Math.min(100, Number(effects?.dim) || 0));
                    const dynSafe = Number(effects?.dynamicDim) || 0;
                    const extra = (!GlobalStates.screenLocked && bgRoot.focusPresenceProgress > 0) ? dynSafe * bgRoot.focusPresenceProgress : 0;
                    const total = Math.max(0, Math.min(100, baseSafe + extra));
                    return Qt.rgba(0, 0, 0, total / 100);
                }
                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }

            // Vignette overlays over the workspace wallpaper. Mirrors the dim
            // pattern (dimOverlay here ↔ backdropDim in Backdrop.qml): this group
            // covers normal mode (gated !backdropActive) while Backdrop.qml keeps
            // drawing the same vignette in backdrop-only mode. Mutually exclusive,
            // so the effects now apply over the workspace whether or not the main
            // wallpaper is hidden, with no double-render.
            Item {
                id: vignetteOverlay
                anchors.fill: parent
                z: 11
                visible: !bgRoot.backdropActive

                // Bar-level vignette (darkens the edge under the bar)
                Rectangle {
                    id: barVignette
                    readonly property bool isVertical: Config.options?.bar?.vertical ?? false
                    readonly property bool isBarAtTop: !isVertical && !(Config.options?.bar?.bottom ?? false)
                    readonly property bool isBarAtLeft: isVertical && !(Config.options?.bar?.bottom ?? false)
                    readonly property bool barVignetteEnabled: Config.options?.bar?.vignette?.enabled ?? false
                    readonly property real barVignetteIntensity: Config.options?.bar?.vignette?.intensity ?? 0.6
                    readonly property real barVignetteRadius: Config.options?.bar?.vignette?.radius ?? 0.5

                    anchors {
                        left: isVertical ? (isBarAtLeft ? parent.left : undefined) : parent.left
                        right: isVertical ? (isBarAtLeft ? undefined : parent.right) : parent.right
                        top: isVertical ? parent.top : (isBarAtTop ? parent.top : undefined)
                        bottom: isVertical ? parent.bottom : (isBarAtTop ? undefined : parent.bottom)
                    }
                    width: isVertical ? Math.max(200, vignetteOverlay.width * barVignetteRadius) : undefined
                    height: isVertical ? undefined : Math.max(200, vignetteOverlay.height * barVignetteRadius)
                    visible: barVignetteEnabled

                    gradient: Gradient {
                        orientation: barVignette.isVertical ? Gradient.Horizontal : Gradient.Vertical
                        GradientStop {
                            position: 0.0
                            color: (barVignette.isBarAtTop || barVignette.isBarAtLeft)
                                ? Qt.rgba(0, 0, 0, barVignette.barVignetteIntensity)
                                : "transparent"
                        }
                        GradientStop {
                            position: barVignette.barVignetteRadius
                            color: "transparent"
                        }
                        GradientStop {
                            position: 1.0
                            color: (barVignette.isBarAtTop || barVignette.isBarAtLeft)
                                ? "transparent"
                                : Qt.rgba(0, 0, 0, barVignette.barVignetteIntensity)
                        }
                    }
                }

                // Background-effects vignette (bottom gradient)
                Rectangle {
                    anchors.fill: parent
                    visible: bgRoot.backgroundOptions.backdrop?.vignetteEnabled ?? false
                    gradient: Gradient {
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: bgRoot.backgroundOptions.backdrop?.vignetteRadius ?? 0.7; color: "transparent" }
                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, bgRoot.backgroundOptions.backdrop?.vignetteIntensity ?? 0.5) }
                    }
                }
            }

            FocusScope {
                id: desktopFocusSink
                width: 0
                height: 0
                focus: false
                function _handleWidgetEditEscape(): void {
                    if (GlobalStates.desktopEditMode && GlobalStates.handleDesktopEditEscape(bgRoot.screenName))
                        return
                    if (editToolbarLoader.item
                            && typeof editToolbarLoader.item.handleSubEscape === "function"
                            && editToolbarLoader.item.handleSubEscape())
                        return
                    if (String(GlobalStates.selectedDesktopWidget ?? "").length > 0
                            || String(GlobalStates.selectedDesktopItem ?? "").length > 0
                            || String(GlobalStates.desktopWidgetInspectorTarget ?? "").length > 0
                            || widgetManagerPanel.shown) {
                        GlobalStates.clearDesktopWidgetSelection()
                        GlobalStates.desktopWidgetInspectorTarget = ""
                        widgetManagerPanel.shown = false
                        return
                    }
                    widgetManagerPanel.shown = false
                    GlobalStates.cancelWidgetEditMode()
                }
                Keys.onEscapePressed: event => {
                    if (desktopContextMenu.active || desktopItemContextMenu.active) {
                        desktopContextMenu.close()
                        desktopItemContextMenu.close()
                        event.accepted = true
                    } else if (GlobalStates.widgetEditMode) {
                        desktopFocusSink._handleWidgetEditEscape()
                        event.accepted = true
                    } else event.accepted = false
                }
                Shortcut {
                    sequences: ["Escape"]
                    context: Qt.WindowShortcut
                    autoRepeat: false
                    enabled: GlobalStates.widgetEditMode && !(desktopContextMenu.active || desktopItemContextMenu.active)
                    onActivated: desktopFocusSink._handleWidgetEditEscape()
                }
            }
            Connections {
                target: GlobalStates
                function onWidgetEditModeChanged(): void {
                    if (!GlobalStates.widgetEditMode)
                        widgetManagerPanel.shown = false
                }
            }

            // Desktop right-click context menu
            MouseArea {
                id: desktopContextHitArea
                anchors.fill: parent
                z: 15  // Below WidgetCanvas (z: 20) so widgets can receive input
                // Left button too, so a click on the bare desktop closes an
                // already-open menu — ContextMenu's own closeOnFocusLost
                // backdrop (a separate fullscreen layer-surface on Niri) sits
                // above the popup's own surface and swallows clicks meant for
                // the menu items, so that path stays off; this MouseArea
                // already reliably gets right-clicks regardless, so reuse it.
                acceptedButtons: Qt.RightButton | Qt.LeftButton
                onClicked: function(mouse) {
                    if (mouse.button === Qt.LeftButton) {
                        desktopFocusSink.forceActiveFocus()
                        GlobalStates.clearDesktopItemSelection()
                        if (desktopContextMenu.active) desktopContextMenu.close()
                        if (desktopItemContextMenu.active) desktopItemContextMenu.close()
                        return
                    }
                    if (desktopItemContextMenu.active) desktopItemContextMenu.close()
                    desktopFocusSink.forceActiveFocus()
                    // Map to window-local scene coordinates. Unlike an Item
                    // anchor, these are stable across PopupWindow remapping.
                    const point = desktopContextHitArea.mapToItem(
                        null, mouse.x, mouse.y)
                    desktopContextMenu.requestOpenAt(point.x, point.y)
                }
            }
            }

            Item {
                id: desktopMenuAnchor
                z: 26
                width: 1; height: 1
            }

            ContextMenu {
                id: desktopContextMenu
                z: 27
                anchorItem: desktopMenuAnchor
                cursorAnchorWindow: bgRoot
                // Left as false: ContextMenu's own closeOnFocusLost backdrop
                // (see the desktop MouseArea above) blocks clicks on the menu's
                // own items on Niri. Left-click-to-close is handled by that
                // MouseArea directly instead.
                closeOnFocusLost: false
                // A desktop context menu is click-initiated, not a hover
                // preview. Retracted Abyss Edge gaps allow clicks at points
                // where the popup's entrance animation temporarily sweeps
                // across the stationary pointer. A hover-loss timer would
                // dismiss that menu even though the user never left it.
                // Close on desktop left-click, action selection or Escape.
                closeOnHoverLost: false
                // Follow the pointer with a slide-only context menu. The
                // explicit horizontal anchor in ContextMenu fixes the former
                // half-menu-width drift; Flip keeps corner clicks close to
                // the pointer while Slide avoids clipping or resizing rows.
                popupAdjustment: PopupAdjustment.FlipX | PopupAdjustment.FlipY
                    | PopupAdjustment.SlideX | PopupAdjustment.SlideY
                cursorSafeArea: bgRoot.desktopMenuSafeArea
                popupAbove: desktopContextMenu.smartPopupAbove
                cursorSlide: true
                scaleContent: false
                modernDesktopStyle: true
                menuHeaderText: (GlobalStates.desktopEditMode || GlobalStates.widgetEditMode) ? Translation.tr("EDIT DESKTOP") : ""
                menuHeaderBadge: bgRoot.screenName
                wallpaperHero: (GlobalStates.desktopEditMode || GlobalStates.widgetEditMode) ? null : ({
                    visible: true,
                    title: Translation.tr("Wallpaper"),
                    subtitle: Translation.tr("Change"),
                    imageSource: WallpaperListener.wallpaperUrlForScreen(bgRoot.screen),
                    action: () => { GlobalActions.runLauncher(["wallpaperSelector", "toggle"]) },
                    shuffleTooltip: Translation.tr("Random wallpaper"),
                    shuffleAction: () => {
                        const targetMonitor = bgRoot._multiMonEnabled ? bgRoot.screenName : ""
                        Wallpapers.randomWallpaper(Appearance.m3colors.darkmode, targetMonitor, "main")
                    }
                })
                model: (GlobalStates.desktopEditMode || GlobalStates.widgetEditMode) ? [
                    { text: Config.getNestedValue("background.widgets.editGrid.snap", true)
                            ? Translation.tr("Disable grid snap") : Translation.tr("Enable grid snap"),
                        iconName: "grid_3x3", monochromeIcon: true, accentTone: "primary",
                        action: () => Config.setNestedValue("background.widgets.editGrid.snap",
                            !Config.getNestedValue("background.widgets.editGrid.snap", true)) },
                    { text: Translation.tr("Grid size: %1 px").arg(
                            Config.getNestedValue("background.widgets.editGrid.size", 32)),
                        iconName: "grid_4x4", monochromeIcon: true, accentTone: "secondary",
                        action: () => {
                            const sizes = [16, 32, 48, 64]
                            const current = Config.getNestedValue("background.widgets.editGrid.size", 32)
                            const index = sizes.indexOf(current)
                            Config.setNestedValue("background.widgets.editGrid.size",
                                sizes[(index + 1) % sizes.length])
                        } },
                    { type: "separator" },
                    { text: Translation.tr("Done editing"), iconName: "check", monochromeIcon: true, accentTone: "primary",
                        action: () => {
                            widgetManagerPanel.shown = false
                            if (GlobalStates.desktopEditMode)
                                GlobalStates.commitDesktopEditing(false)
                            else
                                GlobalStates.commitWidgetEditMode()
                        } }
                ] : [
                    { text: Translation.tr("Edit Desktop"),
                        iconName: "dashboard_customize", monochromeIcon: true, accentTone: "primary",
                        action: () => {
                            GlobalStates.startDesktopEditing(bgRoot.screenName, "all")
                        } },
                    { type: "separator" },
                    { text: Translation.tr("Settings"), iconName: "settings", monochromeIcon: true, accentTone: "primary",
                        action: () => { Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "settings"]) } },
                    { text: Translation.tr("Reload shell"), iconName: "refresh", monochromeIcon: true, accentTone: "danger",
                        action: () => { Quickshell.execDetached(["/usr/bin/bash", Quickshell.shellPath("scripts/restart-shell.sh")]) } }
                ]
            }

            // Managed items use the same stable screen-level popup path as the
            // proven bare-desktop menu. Do not anchor a PopupWindow inside the
            // transformed WidgetCanvas delegate tree.
            ContextMenu {
                id: desktopItemContextMenu
                z: 27
                anchorItem: desktopMenuAnchor
                cursorAnchorWindow: bgRoot
                closeOnFocusLost: false
                // Same click-initiated lifecycle as the bare-desktop menu.
                // Do not let pointer transitions across edge gaps cancel it.
                closeOnHoverLost: false
                // Follow the pointer with a slide-only context menu. The
                // explicit horizontal anchor in ContextMenu fixes the former
                // half-menu-width drift; Flip keeps corner clicks close to
                // the pointer while Slide avoids clipping or resizing rows.
                popupAdjustment: PopupAdjustment.FlipX | PopupAdjustment.FlipY
                    | PopupAdjustment.SlideX | PopupAdjustment.SlideY
                cursorSafeArea: bgRoot.desktopMenuSafeArea
                popupAbove: desktopItemContextMenu.smartPopupAbove
                cursorSlide: true
                scaleContent: false
                modernDesktopStyle: true
                menuHeaderText: Translation.tr("DESKTOP ITEM")
                menuHeaderBadge: bgRoot.screenName
            }

            WidgetCanvas {
                id: widgetCanvas
                objectName: "backgroundWidgetCanvas"
                z: 20
                transform: [
                    Scale {
                        xScale: bgRoot.editCard.s
                        yScale: bgRoot.editCard.s
                    },
                    Translate {
                        x: bgRoot.editCard.x
                        y: bgRoot.editCard.y
                    }
                ]
                visible: !GlobalStates.shellLayoutEditMode
                    && DesktopWidgetLayout.outputAllowed(modelData?.name ?? "")
                clip: bgRoot.editCard.p > 0.001
                enabled: visible && !GlobalStates.screenLocked  // Disable all widget input during lock
                opacity: bgRoot.editStageVisible ? bgRoot._editStageFadeOpacity : 1
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    bottom: parent.bottom
                }
                width: parent.width
                height: parent.height

                // Foreground subject cutout layer (z: 500, 100% click-through)
                // Sits between behindSubject widgets (z: 10..490) and normal widgets (z: 1000..4999).
                // Works across both internal QML wallpaper and awww external wallpaper modes.
                // Disabled during lockscreen/lock-blur and Pad/Tile fill modes (where unscaled masks diverge),
                // fades seamlessly with workspace blurProgress, and mirrors dimOverlay.color.
                Loader {
                    id: subjectCutoutLayer
                    objectName: "desktopSubjectCutoutLayer"
                    anchors.fill: parent
                    z: 500
                    enabled: false
                    asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                    active: widgetCanvas.visible
                        && bgRoot.hasBehindSubjectWidget
                        && bgRoot._subjectMaskEligible
                        && bgRoot.subjectMaskReady
                        && bgRoot.subjectMaskPath.length > 0
                        && !GlobalStates.screenLocked
                        && !blurLoader.active
                        && bgRoot.fillMode !== "tile"
                        && bgRoot.fillMode !== "center"
                    sourceComponent: subjectCutoutComponent
                }

                // Foreground subject cutout component interleaved inside widgetCanvas
                // (z: 500, between behindSubject widgets and normal widgets).
                Component {
                    id: subjectCutoutComponent
                    Item {
                        id: cutoutRoot
                        anchors.fill: parent
                        enabled: false
                        clip: true

                        function _safeFileUrl(rawPath: string): string {
                            const clean = CF.FileUtils.trimFileProtocol(String(rawPath ?? ""))
                            if (!clean) return ""
                            return "file://" + clean.split("/").map(seg => encodeURIComponent(seg)).join("/")
                        }
                        readonly property string _wpUrl: cutoutRoot._safeFileUrl(bgRoot._subjectMaskWallpaperClean)
                        readonly property string _maskUrl: cutoutRoot._safeFileUrl(bgRoot.subjectMaskPath)
                        readonly property bool _ready: subjectSourceImg.status === Image.Ready
                            && subjectMaskImg.status === Image.Ready
                            && !wallpaper.transitionBusy

                        opacity: !cutoutRoot._ready ? 0
                            : (GlobalStates.widgetEditMode ? 1.0 : Math.max(0, 1 - bgRoot.blurProgress))
                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }

                        Item {
                            id: cutoutAlignedHost
                            objectName: "desktopSubjectCutoutAlignedHost"
                            x: wallpaperContainer.x
                            y: wallpaperContainer.y
                            width: wallpaperContainer.width
                            height: wallpaperContainer.height
                            transform: Scale {
                                origin.x: cutoutAlignedHost.width / 2
                                origin.y: cutoutAlignedHost.height / 2
                                xScale: bgRoot.flipH ? -1 : 1
                                yScale: bgRoot.flipV ? -1 : 1
                            }

                            // Qt 6.12 skips nested layer FBO updates (such as WallpaperGrade.frag.qsb on
                            // subjectSourceImg) inside visible:false subtrees. Keep both texture providers
                            // inside a 0x0 clipped visible:true host so graded & flipped cutouts render reliably.
                            Item {
                                id: subjectOffscreenHost
                                width: 0
                                height: 0
                                clip: true
                                enabled: false
                                visible: true

                                Item {
                                    id: subjectSourceComposite
                                    width: cutoutAlignedHost.width
                                    height: cutoutAlignedHost.height
                                    visible: true
                                    layer.enabled: true
                                    layer.smooth: true

                                    Image {
                                        id: subjectSourceImg
                                        objectName: "desktopSubjectSourceImg"
                                        anchors.fill: parent
                                        source: cutoutRoot._wpUrl
                                        fillMode: wallpaper.fillMode
                                        cache: true
                                        asynchronous: true
                                        smooth: true
                                        sourceSize: wallpaper.sourceSize
                                        // Sync live color grading with main wallpaper (strict 0-FBO bypass when neutral)
                                        layer.enabled: bgRoot.gradeShaderAllowed
                                        layer.smooth: true
                                        layer.effect: wallpaperGradeEffectComponent
                                    }

                                    Rectangle {
                                        anchors.fill: parent
                                        visible: dimOverlay.color.a > 0.001
                                        color: dimOverlay.color
                                    }

                                    Rectangle {
                                        anchors.fill: parent
                                        visible: editModeScrim.opacity > 0.001
                                        opacity: editModeScrim.opacity
                                        color: editModeScrim.color
                                    }
                                }

                                Image {
                                    id: subjectMaskImg
                                    width: cutoutAlignedHost.width
                                    height: cutoutAlignedHost.height
                                    visible: true
                                    layer.enabled: true
                                    layer.smooth: true
                                    source: cutoutRoot._maskUrl
                                    fillMode: wallpaper.fillMode
                                    cache: false
                                    asynchronous: true
                                    smooth: true
                                    sourceSize: wallpaper.sourceSize
                                }
                            }

                            MultiEffect {
                                anchors.fill: parent
                                source: subjectSourceComposite
                                maskEnabled: true
                                maskSource: subjectMaskImg
                                maskThresholdMin: 0.5
                                maskSpreadAtMin: 1.0
                                visible: cutoutRoot._ready
                            }
                        }
                    }
                }

                // Decoupled edit chrome overlay (z: 10000, always opacity: 1)
                // Hosts widget outlines, 8 resize handles, size badge, name label,
                // and edit toolbar above every widget and above subjectCutoutLayer.
                Item {
                    id: widgetEditChromeOverlay
                    objectName: "widgetEditChromeOverlay"
                    anchors.fill: parent
                    z: 10000
                    opacity: 1
                }

                // Managed desktop items are a separate, lightweight canvas model.
                // The coordinator is deliberately beneath widget receivers so
                // CustomImage/ImageConverter keep ownership of their drops.
                DesktopDropCoordinator {
                    id: desktopDropCoordinator
                    z: -100
                    outputName: bgRoot.screen?.name ?? ""
                    canvasWidth: widgetCanvas.width
                    canvasHeight: widgetCanvas.height
                    workArea: bgRoot.desktopItemsWorkArea
                    gridSize: Number(Config.getNestedValue("background.widgets.editGrid.size", 16))
                    gridSnap: Boolean(Config.getNestedValue("background.widgets.editGrid.snap", true))
                    interactive: !GlobalStates.screenLocked && !GlobalStates.shellLayoutEditMode
                    onImageChoiceRequested: (paths, x, y) => imageChoice.openAt(paths, x, y)
                }

                Repeater {
                    id: desktopItemsRepeater
                    model: widgetCanvas._desktopItemsForOutput(bgRoot.screen?.name ?? "")
                    delegate: DesktopItemDelegate {
                        id: desktopItemDelegate
                        required property var modelData
                        z: 600 + Math.max(0, Math.min(299, Number(modelData?.layer ?? 0)))
                        opacity: bgRoot.widgetWindowFadeOpacity
                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                        itemId: String(modelData.id ?? "")
                        itemData: modelData
                        outputName: bgRoot.screen?.name ?? ""
                        canvasWidth: widgetCanvas.width
                        canvasHeight: widgetCanvas.height
                        workArea: bgRoot.desktopItemsWorkArea
                        gridSize: Number(Config.getNestedValue("background.widgets.editGrid.size", 16))
                        gridSnap: Boolean(Config.getNestedValue("background.widgets.editGrid.snap", true))
                        dragEnabled: !GlobalStates.screenLocked && !GlobalStates.shellLayoutEditMode
                        onContextMenuRequested: (menuModel, anchorX, anchorY) => {
                            desktopFocusSink.forceActiveFocus()
                            const position = desktopItemDelegate.mapToItem(
                                null, anchorX, anchorY)
                            if (desktopContextMenu.active) desktopContextMenu.close()
                            desktopItemContextMenu.requestOpenAt(position.x, position.y, menuModel)
                        }
                        onContextMenuCloseRequested: {
                            if (desktopItemContextMenu.active)
                                desktopItemContextMenu.close()
                        }
                    }
                }

                DesktopImageChoice {
                    id: imageChoice
                    anchors.fill: parent
                    z: 6000
                    onChosen: action => bgRoot._handleImageChoice(action)
                }

                function _desktopItemsForOutput(outputName: string): var {
                    const output = String(outputName ?? "")
                    const screens = Quickshell.screens.map(screen => String(screen?.name ?? ""))
                    const focused = String(GlobalStates.focusedScreen?.name ?? screens[0] ?? "")
                    return DesktopItems.listItems().filter(item =>
                        String(item.output ?? "") === output
                        || (!screens.includes(String(item.output ?? "")) && output === focused))
                }

                // The canvas owns layer discovery. Individual widgets should not
                // walk the visual tree themselves: loaders, repeater delegates and
                // custom widgets all live here, and this is the only place with a
                // complete view of the current output.
                function _loadedDesktopWidgets(): var {
                    const widgets = []
                    for (let i = 0; i < widgetCanvas.children.length; ++i) {
                        const holder = widgetCanvas.children[i]
                        const item = holder?.item ?? holder
                        if (!item || item.editInstanceKey === undefined || !item.visible)
                            continue
                        widgets.push(item)
                    }
                    return widgets
                }

                function _rectOverlaps(a, b, gap): bool {
                    return a.x < b.x + b.width + gap
                        && a.x + a.width + gap > b.x
                        && a.y < b.y + b.height + gap
                        && a.y + a.height + gap > b.y
                }

                function _positionIsFree(x, y, width, height, placed, gap): bool {
                    const candidate = { x: x, y: y, width: width, height: height }
                    for (const rect of placed) {
                        if (widgetCanvas._rectOverlaps(candidate, rect, gap))
                            return false
                    }
                    return true
                }

                function _nearestFreePosition(item, desiredX, desiredY, placed, work): var {
                    const left = Number(work.left ?? 0)
                    const top = Number(work.top ?? 0)
                    const right = Number(work.right ?? widgetCanvas.width)
                    const bottom = Number(work.bottom ?? widgetCanvas.height)
                    const maxX = Math.max(left, right - item.width)
                    const maxY = Math.max(top, bottom - item.height)
                    const startX = Math.max(left, Math.min(maxX, desiredX))
                    const startY = Math.max(top, Math.min(maxY, desiredY))
                    const gap = 14
                    if (widgetCanvas._positionIsFree(
                            startX, startY, item.width, item.height, placed, gap))
                        return { x: Math.round(startX), y: Math.round(startY) }

                    const step = 24
                    let best = null
                    let bestDistance = Infinity
                    function consider(x, y): void {
                        const px = Math.max(left, Math.min(maxX, x))
                        const py = Math.max(top, Math.min(maxY, y))
                        if (!widgetCanvas._positionIsFree(
                                px, py, item.width, item.height, placed, gap))
                            return
                        const dx = px - startX
                        const dy = py - startY
                        const distance = dx * dx + dy * dy
                        if (distance < bestDistance) {
                            bestDistance = distance
                            best = { x: Math.round(px), y: Math.round(py) }
                        }
                    }
                    for (let y = top; y <= maxY; y += step) {
                        for (let x = left; x <= maxX; x += step)
                            consider(x, y)
                    }
                    consider(maxX, top)
                    consider(left, maxY)
                    consider(maxX, maxY)
                    return best ?? { x: Math.round(startX), y: Math.round(startY) }
                }

                function initializeOutputWidgetLayout(): void {
                    if (!Config.ready || !widgetCanvas.visible)
                        return
                    if (GlobalStates.widgetEditMode) {
                        outputLayoutTimer.restart()
                        return
                    }
                    const outputName = String(bgRoot.screen?.name ?? "")
                    const outputWidth = Math.round(widgetCanvas.width)
                    const outputHeight = Math.round(widgetCanvas.height)
                    if (!outputName || outputWidth <= 0 || outputHeight <= 0)
                        return

                    const widgets = widgetCanvas._loadedDesktopWidgets()
                        .filter(item => item.width > 0 && item.height > 0)
                    if (widgets.some(item => item.isDragging || item._isResizing || item.containsPress)) {
                        outputLayoutTimer.restart()
                        return
                    }
                    if (widgets.length === 0) {
                        if (widgetCanvas._outputLayoutAttempts < 8) {
                            widgetCanvas._outputLayoutAttempts++
                            outputLayoutTimer.restart()
                        }
                        return
                    }

                    const outputInitialized = DesktopWidgetLayout.hasInitializedOutput(outputName)
                    const rec = DesktopWidgetLayout.outputRecord(outputName)
                    const hasLegacyWidgets = rec !== null && rec.widgets
                        && typeof rec.widgets === "object"
                        && Object.keys(rec.widgets).length > 0
                    let missingGeometry = false
                    for (const item of widgets) {
                        const strategy = String(item.placementStrategy ?? "free")
                        if (strategy === "free"
                                && (!DesktopWidgetLayout.hasValue(outputName,
                                        item.configEntryName, "x")
                                    || !DesktopWidgetLayout.hasValue(outputName,
                                        item.configEntryName, "y"))) {
                            missingGeometry = true
                            break
                        }
                    }
                    // Already-initialized or legacy outputs resolve existing free-mode widgets
                    // read-only via xRatio/yRatio or outputRecord dimensions without
                    // rewriting outputOverrides on transient resolution/rotation changes.
                    if ((outputInitialized || hasLegacyWidgets) && !missingGeometry) {
                        widgetCanvas._outputLayoutAttempts = 0
                        return
                    }

                    const work = bgRoot.desktopItemsWorkArea
                    const safeWork = bgRoot.desktopFreeWorkArea
                    const ordered = widgets.slice().sort((a, b) => {
                        const aNonFree = String(a.placementStrategy ?? "free") !== "free" ? 0 : 1
                        const bNonFree = String(b.placementStrategy ?? "free") !== "free" ? 0 : 1
                        if (aNonFree !== bNonFree)
                            return aNonFree - bNonFree
                        const aLocal = DesktopWidgetLayout.hasValue(
                            outputName, a.configEntryName, "x") ? 1 : 0
                        const bLocal = DesktopWidgetLayout.hasValue(
                            outputName, b.configEntryName, "x") ? 1 : 0
                        if (outputInitialized && aLocal !== bLocal)
                            return bLocal - aLocal
                        if (Boolean(a.locked) !== Boolean(b.locked))
                            return a.locked ? -1 : 1
                        return b.width * b.height - a.width * a.height
                    })
                    const placed = []
                    const updates = ({})
                    const left = Number(work.left ?? 0)
                    const top = Number(work.top ?? 0)
                    const right = Number(work.right ?? outputWidth)
                    const bottom = Number(work.bottom ?? outputHeight)

                    for (const item of ordered) {
                        const strategy = String(item.placementStrategy ?? "free")
                        if (strategy !== "free") {
                            placed.push({
                                x: Math.round(Number(item.x) || 0),
                                y: Math.round(Number(item.y) || 0),
                                width: item.width,
                                height: item.height
                            })
                            continue
                        }
                        const maxX = Math.max(left, right - item.width)
                        const maxY = Math.max(top, bottom - item.height)
                        const desiredX = Math.max(left, Math.min(maxX, Number(item.x) || 0))
                        const desiredY = Math.max(top, Math.min(maxY, Number(item.y) || 0))
                        const localX = DesktopWidgetLayout.hasValue(
                            outputName, item.configEntryName, "x")
                        const localY = DesktopWidgetLayout.hasValue(
                            outputName, item.configEntryName, "y")
                        const needsLocal = !outputInitialized || !localX || !localY
                        let position = { x: Math.round(desiredX), y: Math.round(desiredY) }
                        const collides = needsLocal && !widgetCanvas._positionIsFree(
                            position.x, position.y, item.width, item.height, placed, 14)
                        if (collides && !item.locked)
                            position = widgetCanvas._nearestFreePosition(
                                item, desiredX, desiredY, placed, work)

                        const moved = needsLocal && (Math.round(position.x) !== Math.round(item.x)
                            || Math.round(position.y) !== Math.round(item.y))
                        if (needsLocal || moved) {
                            const ratios = DesktopWidgetLayout.computeFreeRatios(
                                position.x, position.y, item.width, item.height, safeWork)
                            updates[item.configEntryName] = {
                                x: position.x,
                                y: position.y,
                                xRatio: ratios.xRatio,
                                yRatio: ratios.yRatio,
                                refWidth: outputWidth,
                                refHeight: outputHeight,
                                placementStrategy: "free"
                            }
                        }
                        placed.push({
                            x: position.x,
                            y: position.y,
                            width: item.width,
                            height: item.height
                        })
                    }

                    widgetCanvas._outputLayoutAttempts = 0
                    if (!outputInitialized) {
                        DesktopWidgetLayout.initializeOutputLayout(
                            outputName, outputWidth, outputHeight, updates)
                    } else {
                        for (const widgetKey of Object.keys(updates)) {
                            DesktopWidgetLayout.setValues(outputName, widgetKey, updates[widgetKey])
                        }
                    }
                }

                property int _outputLayoutAttempts: 0

                Timer {
                    id: outputLayoutTimer
                    interval: 1400
                    repeat: false
                    onTriggered: widgetCanvas.initializeOutputWidgetLayout()
                }

                Component.onCompleted: outputLayoutTimer.restart()

                Connections {
                    target: GlobalStates
                    function onWidgetEditModeChanged(): void {
                        if (!GlobalStates.widgetEditMode)
                            outputLayoutTimer.restart()
                    }
                }

                Connections {
                    target: Config
                    function onRevisionChanged(): void {
                        if (!outputLayoutTimer.running)
                            outputLayoutTimer.restart()
                    }
                }

                Connections {
                    target: bgRoot.screen
                    function onWidthChanged(): void { outputLayoutTimer.restart() }
                    function onHeightChanged(): void { outputLayoutTimer.restart() }
                }

                function overlappingDesktopWidgets(instanceKey: string): var {
                    const widgets = widgetCanvas._loadedDesktopWidgets()
                    const current = widgets.find(item => item.editInstanceKey === instanceKey)
                    if (!current || current.width <= 0 || current.height <= 0)
                        return []
                    const matches = widgets.filter(item => item.width > 0 && item.height > 0
                        && item.x < current.x + current.width
                        && item.x + item.width > current.x
                        && item.y < current.y + current.height
                        && item.y + item.height > current.y)
                    // Topmost first. The selected widget has a temporary edit z,
                    // so use the persistent z when deciding which underlying
                    // widget should be promoted next.
                    matches.sort((a, b) => {
                        const order = Number(b.desktopPersistentZ ?? b.widgetIndex ?? 0)
                            - Number(a.desktopPersistentZ ?? a.widgetIndex ?? 0)
                        return order !== 0 ? order
                            : String(a.editInstanceKey).localeCompare(String(b.editInstanceKey))
                    })
                    return matches
                }

                function overlappingDesktopWidgetCount(instanceKey: string): int {
                    return widgetCanvas.overlappingDesktopWidgets(instanceKey).length
                }

                function cycleOverlappingDesktopWidget(instanceKey: string): string {
                    const matches = widgetCanvas.overlappingDesktopWidgets(instanceKey)
                    if (matches.length < 2)
                        return instanceKey
                    const current = matches.findIndex(item => item.editInstanceKey === instanceKey)
                    if (current < 0)
                        return instanceKey
                    const next = matches[(current + 1) % matches.length]
                    const nextKey = String(next?.editInstanceKey ?? instanceKey)
                    backgroundScope.promoteDesktopWidgetKey(nextKey)
                    GlobalStates.selectDesktopWidget(nextKey)
                    if (Quickshell.env("ALIS_REGION_DEBUG") === "1")
                        console.debug("[WidgetEdit] layer promote", instanceKey, "->", nextKey,
                            "overlaps=", matches.length)
                    return nextKey
                }

                function promoteDesktopWidget(instanceKey: string): string {
                    const key = String(instanceKey ?? "")
                    if (!key)
                        return ""
                    backgroundScope.promoteDesktopWidgetKey(key)
                    GlobalStates.selectDesktopWidget(key)
                    return key
                }

                // ── Smart Coordinated Multi-Widget Placement Solver ──────────
                // Ensures widgets sharing the same placement mode (mostBusy,
                // leastBusy, or the same zone) never overlap each other or
                // occupied Abyss modules/islands/dock — assigning ranked
                // non-overlapping slots (1st/2nd/3rd most/least, or adjacent
                // zone slots) in stable priority order.
                property var _smartPlacementPriority: ({})
                property var _newlyAddedWidgetKeys: ({})
                property bool _initialHydrationDone: false
                property int _smartPlacementGen: 0
                property var _smartAutoQueue: []
                property int _smartAutoIndex: 0
                property var _smartAutoOccupied: []
                property var _smartAutoBounds: ({ left: 0, top: 0, right: 1920, bottom: 1080 })
                property string _smartAutoWallpaperPath: ""
                property string _smartAutoStdout: ""

                Timer {
                    id: _initialHydrationTimer
                    interval: 900
                    running: true
                    repeat: false
                    onTriggered: widgetCanvas._initialHydrationDone = true
                }

                function _markWidgetNewlyAdded(instanceKey: string): void {
                    const k = String(instanceKey ?? "")
                    if (!k)
                        return
                    const next = Object.assign({}, widgetCanvas._newlyAddedWidgetKeys)
                    next[k] = true
                    widgetCanvas._newlyAddedWidgetKeys = next
                }

                function _unmarkWidgetNewlyAdded(instanceKey: string): void {
                    const k = String(instanceKey ?? "")
                    if (!k || !widgetCanvas._newlyAddedWidgetKeys[k])
                        return
                    const next = Object.assign({}, widgetCanvas._newlyAddedWidgetKeys)
                    delete next[k]
                    widgetCanvas._newlyAddedWidgetKeys = next
                }

                function _otherWidgetRects(excludeInstanceKey: string): var {
                    const widgets = widgetCanvas._loadedDesktopWidgets()
                    const exclude = String(excludeInstanceKey ?? "")
                    const out = []
                    for (let i = 0; i < widgets.length; ++i) {
                        const w = widgets[i]
                        if (!w || w.width <= 1 || w.height <= 1)
                            continue
                        if (exclude && String(w.editInstanceKey ?? "") === exclude)
                            continue
                        out.push({
                            x: Math.round(Number(w.x) || 0),
                            y: Math.round(Number(w.y) || 0),
                            width: Math.round(w.width),
                            height: Math.round(w.height)
                        })
                    }
                    return out
                }

                function _smartBoundsAndObstacles(): var {
                    const sw = Math.max(1, Math.round(widgetCanvas.width > 0 ? widgetCanvas.width : (bgRoot.screen?.width ?? 1920)))
                    const sh = Math.max(1, Math.round(widgetCanvas.height > 0 ? widgetCanvas.height : (bgRoot.screen?.height ?? 1080)))
                    const obsPayload = GlobalStates.abyssDesktopObstaclesFor(bgRoot.screen?.name ?? "")
                    const bounds = obsPayload?.insets
                        ? GridPlacement.computeGridBounds(sw, sh, obsPayload.insets, 8)
                        : ShellLayoutController.desktopZoneWorkArea(bgRoot.screen?.name ?? "", sw, sh)
                    const surfaceObstacles = GridPlacement.normalizeObstacles(
                        obsPayload?.surfaceObstacles ?? [], sw, sh)
                    return { bounds: bounds, surfaceObstacles: surfaceObstacles, sw: sw, sh: sh }
                }

                function _updateStrategyOrder(widgets): void {
                    const nextOrder = Object.assign({}, widgetCanvas._smartPlacementPriority)
                    const byStrategy = ({})
                    for (let i = 0; i < widgets.length; ++i) {
                        const w = widgets[i]
                        const st = String(w.placementStrategy ?? "free")
                        if (st === "free") continue
                        if (!byStrategy[st]) byStrategy[st] = []
                        byStrategy[st].push(w)
                    }
                    const strategies = Object.keys(byStrategy)
                    for (let si = 0; si < strategies.length; ++si) {
                        const st = strategies[si]
                        const group = byStrategy[st]
                        const existing = Array.isArray(nextOrder[st]) ? nextOrder[st] : []
                        const activeKeys = group.map(w => String(w.editInstanceKey))
                        // Keep existing members in their prior rank order so 1st stays 1st
                        const kept = existing.filter(k => activeKeys.indexOf(k) >= 0)
                        // Append newly arrived widgets in deterministic widgetIndex order
                        const newcomers = group
                            .filter(w => kept.indexOf(String(w.editInstanceKey)) < 0)
                            .sort((a, b) => Number(a.widgetIndex ?? 0) - Number(b.widgetIndex ?? 0))
                            .map(w => String(w.editInstanceKey))
                        nextOrder[st] = kept.concat(newcomers)
                    }
                    // Prune empty strategies
                    const allKeys = Object.keys(nextOrder)
                    for (let ki = 0; ki < allKeys.length; ++ki) {
                        const k = allKeys[ki]
                        if (!byStrategy[k] || byStrategy[k].length === 0)
                            delete nextOrder[k]
                    }
                    widgetCanvas._smartPlacementPriority = nextOrder
                }

                function _rankForWidget(item): int {
                    const st = String(item?.placementStrategy ?? "free")
                    const list = widgetCanvas._smartPlacementPriority[st]
                    if (!Array.isArray(list)) return 9999
                    const idx = list.indexOf(String(item?.editInstanceKey ?? ""))
                    return idx >= 0 ? idx : 9999
                }

                function scheduleSmartPlacement(triggerKey: string, delayMs = -1): void {
                    if (!Config.ready || !widgetCanvas.visible)
                        return
                    const targetDelay = Number(delayMs) >= 0
                        ? Number(delayMs)
                        : (Wallpapers.internalPreviewActive ? 260 : 120)
                    smartPlacementDebounce.interval = Math.max(40, Math.round(targetDelay))
                    smartPlacementDebounce.restart()
                }

                function runSmartPlacementNow(): void {
                    if (!Config.ready || !widgetCanvas.visible)
                        return
                    const widgets = widgetCanvas._loadedDesktopWidgets()
                        .filter(item => item.width > 1 && item.height > 1)
                    if (widgets.length === 0)
                        return
                    if (widgets.some(item => item.isDragging || item._isResizing || item.containsPress)) {
                        smartPlacementDebounce.restart()
                        return
                    }

                    widgetCanvas._updateStrategyOrder(widgets)
                    const env = widgetCanvas._smartBoundsAndObstacles()
                    if (env.sw <= 100 || env.sh <= 100) {
                        smartPlacementDebounce.restart()
                        return
                    }
                    const bounds = env.bounds
                    const surfaceObstacles = env.surfaceObstacles
                    const snapOn = Boolean(Config.getNestedValue("background.widgets.editGrid.snap", true))
                    const gridSize = Math.max(8, Number(Config.getNestedValue("background.widgets.editGrid.size", 32)) || 32)
                    const outputName = String(bgRoot.screen?.name ?? "")

                    const fixedOrFreeWidgets = []
                    const zoneWidgets = []
                    const autoWidgets = []
                    const existingNonFreeRects = []

                    for (let i = 0; i < widgets.length; ++i) {
                        const w = widgets[i]
                        const st = String(w.placementStrategy ?? "free")
                        const key = String(w.editInstanceKey ?? "")
                        const isNew = Boolean(widgetCanvas._newlyAddedWidgetKeys[key])
                        const isAuto = st === "mostBusy" || st === "leastBusy"
                        const isLocked = Boolean(w.locked)
                        const hasLockedAnchor = isLocked && (
                            st === "free"
                            || (isAuto ? Boolean(w._hasAutoPlaceResult) : Number.isFinite(w._coordinatedZoneX))
                        )
                        if (st === "free" || hasLockedAnchor) {
                            if (st === "free" && typeof w.clearCoordinatedZonePosition === "function")
                                w.clearCoordinatedZonePosition()
                            fixedOrFreeWidgets.push(w)
                        } else if (isAuto) {
                            if (typeof w.clearCoordinatedZonePosition === "function")
                                w.clearCoordinatedZonePosition()
                            autoWidgets.push(w)
                            if (!isNew && Boolean(w._hasAutoPlaceResult)) {
                                existingNonFreeRects.push({
                                    x: Math.round(Number(w.x) || 0),
                                    y: Math.round(Number(w.y) || 0),
                                    width: Math.round(w.width),
                                    height: Math.round(w.height)
                                })
                            }
                        } else {
                            zoneWidgets.push(w)
                            if (!isNew && Number.isFinite(w._coordinatedZoneX) && Number.isFinite(w._coordinatedZoneY)) {
                                existingNonFreeRects.push({
                                    x: Math.round(Number(w.x) || 0),
                                    y: Math.round(Number(w.y) || 0),
                                    width: Math.round(w.width),
                                    height: Math.round(w.height)
                                })
                            }
                        }
                    }

                    // Order fixed/free widgets: locked first -> established overrides -> established defaults -> newly added
                    fixedOrFreeWidgets.sort((a, b) => {
                        const la = Boolean(a.locked) ? 0 : 1
                        const lb = Boolean(b.locked) ? 0 : 1
                        if (la !== lb) return la - lb
                        const na = widgetCanvas._newlyAddedWidgetKeys[String(a.editInstanceKey ?? "")] ? 1 : 0
                        const nb = widgetCanvas._newlyAddedWidgetKeys[String(b.editInstanceKey ?? "")] ? 1 : 0
                        if (na !== nb) return na - nb
                        const ha = DesktopWidgetLayout.hasValue(outputName, String(a.configEntryName ?? ""), "x") ? 0 : 1
                        const hb = DesktopWidgetLayout.hasValue(outputName, String(b.configEntryName ?? ""), "x") ? 0 : 1
                        if (ha !== hb) return ha - hb
                        return Number(a.widgetIndex ?? 0) - Number(b.widgetIndex ?? 0)
                    })

                    const occupiedWidgets = []
                    for (let i = 0; i < fixedOrFreeWidgets.length; ++i) {
                        const w = fixedOrFreeWidgets[i]
                        const st = String(w.placementStrategy ?? "free")
                        const key = String(w.editInstanceKey ?? "")
                        const isNew = Boolean(widgetCanvas._newlyAddedWidgetKeys[key])
                        const curX = Math.round(Number(w.x) || 0)
                        const curY = Math.round(Number(w.y) || 0)
                        const curW = Math.round(w.width)
                        const curH = Math.round(w.height)
                        if (Boolean(w.locked) || st !== "free") {
                            occupiedWidgets.push({ x: curX, y: curY, width: curW, height: curH })
                            continue
                        }
                        const blockForThis = isNew
                            ? occupiedWidgets.concat(existingNonFreeRects)
                            : occupiedWidgets
                        const curRect = { x: curX, y: curY, width: curW, height: curH }
                        const hitsWidget = !GridPlacement.rectIsFree(curX, curY, curW, curH, blockForThis, 12)
                        const hitsSurface = !GridPlacement.rectIsFree(curX, curY, curW, curH, surfaceObstacles, 8)
                        const outOfBounds = curX < bounds.left || curY < bounds.top
                            || (curX + curW) > bounds.right || (curY + curH) > bounds.bottom
                        let finalX = curX
                        let finalY = curY
                        if (isNew && (hitsWidget || hitsSurface || outOfBounds)) {
                            const nextPos = GridPlacement.findNonOverlappingFreePosition(
                                curX, curY, curW, curH, bounds,
                                surfaceObstacles, blockForThis, gridSize, snapOn,
                                Math.max(6, Math.min(18, gridSize * 0.4)), 12)
                            finalX = nextPos.x
                            finalY = nextPos.y
                            if (finalX !== curX || finalY !== curY) {
                                w.x = finalX
                                w.y = finalY
                                if (typeof w._persistFreePosition === "function")
                                    w._persistFreePosition(finalX, finalY)
                                else if (typeof w._setOutputValues === "function")
                                    w._setOutputValues({ x: finalX, y: finalY })
                            }
                        }
                        if (isNew)
                            widgetCanvas._unmarkWidgetNewlyAdded(key)
                        occupiedWidgets.push({ x: finalX, y: finalY, width: curW, height: curH })
                    }

                    // Phase 1: Solve all zone widgets in stable priority order without overlap
                    // (unplaced locked zone widgets on fresh boot/strategy switch take priority first)
                    zoneWidgets.sort((a, b) => {
                        const la = Boolean(a.locked) ? 0 : 1
                        const lb = Boolean(b.locked) ? 0 : 1
                        if (la !== lb) return la - lb
                        const ra = widgetCanvas._rankForWidget(a)
                        const rb = widgetCanvas._rankForWidget(b)
                        if (ra !== rb) return ra - rb
                        return Number(a.widgetIndex ?? 0) - Number(b.widgetIndex ?? 0)
                    })
                    for (let i = 0; i < zoneWidgets.length; ++i) {
                        const w = zoneWidgets[i]
                        const pos = GridPlacement.resolveZoneSlot(
                            w.placementStrategy,
                            Math.max(1, Math.round(w.width)),
                            Math.max(1, Math.round(w.height)),
                            bounds,
                            surfaceObstacles,
                            occupiedWidgets,
                            12,
                            12
                        )
                        if (typeof w.setCoordinatedZonePosition === "function")
                            w.setCoordinatedZonePosition(pos.x, pos.y)
                        occupiedWidgets.push({
                            x: pos.x,
                            y: pos.y,
                            width: Math.round(w.width),
                            height: Math.round(w.height)
                        })
                    }

                    // Phase 2: Solve mostBusy / leastBusy widgets serially with --exclude
                    // so 1st gets 1st most/least, 2nd gets 2nd most/least, 3rd gets 3rd, etc.
                    widgetCanvas._smartPlacementGen += 1
                    const rawWpPath = bgRoot.wallpaperIsVideo ? bgRoot.wallpaperThumbnailPath : bgRoot.wallpaperPathRaw
                    const wpPath = CF.FileUtils.trimFileProtocol(String(rawWpPath ?? ""))
                    if (autoWidgets.length === 0 || !wpPath || wpPath.length === 0) {
                        widgetCanvas._smartAutoQueue = []
                        widgetCanvas._smartAutoIndex = 0
                        return
                    }

                    autoWidgets.sort((a, b) => {
                        const la = Boolean(a.locked) ? 0 : 1
                        const lb = Boolean(b.locked) ? 0 : 1
                        if (la !== lb) return la - lb
                        const ra = widgetCanvas._rankForWidget(a)
                        const rb = widgetCanvas._rankForWidget(b)
                        if (ra !== rb) return ra - rb
                        const sa = String(a.placementStrategy ?? "")
                        const sb = String(b.placementStrategy ?? "")
                        if (sa !== sb) return sa.localeCompare(sb)
                        return Number(a.widgetIndex ?? 0) - Number(b.widgetIndex ?? 0)
                    })

                    widgetCanvas._smartAutoBounds = bounds
                    widgetCanvas._smartAutoWallpaperPath = wpPath
                    widgetCanvas._smartAutoOccupied = surfaceObstacles.concat(occupiedWidgets)
                    widgetCanvas._smartAutoQueue = autoWidgets
                    widgetCanvas._smartAutoIndex = 0
                    if (!smartRegionProc.running)
                        widgetCanvas._launchNextSmartAutoJob()
                }

                function _launchNextSmartAutoJob(): void {
                    if (smartRegionProc.running)
                        return
                    while (widgetCanvas._smartAutoIndex < widgetCanvas._smartAutoQueue.length) {
                        const item = widgetCanvas._smartAutoQueue[widgetCanvas._smartAutoIndex]
                        if (!item || !item.visible || item.width <= 0 || item.height <= 0
                                || (item.placementStrategy !== "mostBusy" && item.placementStrategy !== "leastBusy")) {
                            widgetCanvas._smartAutoIndex += 1
                            continue
                        }
                        const scale = Math.max(Number(item.wallpaperScale) || 1, 0.001)
                        const sw = Math.max(1, Math.round(bgRoot.screen.width))
                        const sh = Math.max(1, Math.round(bgRoot.screen.height))
                        const flipH = Boolean(bgRoot.flipH)
                        const flipV = Boolean(bgRoot.flipV)
                        const cw = Math.max(1, Math.round(item.width / scale))
                        const ch = Math.max(1, Math.round(item.height / scale))
                        const b = widgetCanvas._smartAutoBounds
                        const bLeft = Math.max(0, Math.round((b.left ?? 0) / scale))
                        const bTop = Math.max(0, Math.round((b.top ?? 0) / scale))
                        const bRight = Math.max(1, Math.round((b.right ?? sw) / scale))
                        const bBottom = Math.max(1, Math.round((b.bottom ?? sh) / scale))
                        const imgMinX = flipH ? Math.max(0, sw - bRight) : bLeft
                        const imgMaxX = flipH ? Math.max(imgMinX + 1, sw - bLeft) : bRight
                        const imgMinY = flipV ? Math.max(0, sh - bBottom) : bTop
                        const imgMaxY = flipV ? Math.max(imgMinY + 1, sh - bTop) : bBottom
                        const cmd = [
                            Quickshell.shellPath("scripts/images/least-busy-region-venv.sh"),
                            "--screen-width", String(sw),
                            "--screen-height", String(sh),
                            "--width", String(cw),
                            "--height", String(ch),
                            "--min-x", String(imgMinX),
                            "--min-y", String(imgMinY),
                            "--max-x", String(imgMaxX),
                            "--max-y", String(imgMaxY),
                            "--exclude-gap", "12"
                        ]
                        const occ = widgetCanvas._smartAutoOccupied ?? []
                        for (let oi = 0; oi < occ.length; ++oi) {
                            const r = occ[oi]
                            if (!r || r.width <= 0 || r.height <= 0) continue
                            const rw = Math.round(r.width / scale)
                            const rh = Math.round(r.height / scale)
                            const rx = flipH ? Math.round(sw - (r.x + r.width) / scale) : Math.round(r.x / scale)
                            const ry = flipV ? Math.round(sh - (r.y + r.height) / scale) : Math.round(r.y / scale)
                            cmd.push("--exclude")
                            cmd.push(rx + "," + ry + "," + rw + "," + rh)
                        }
                        cmd.push(widgetCanvas._smartAutoWallpaperPath)
                        if (item.placementStrategy === "mostBusy")
                            cmd.push("--busiest")

                        widgetCanvas._smartAutoStdout = ""
                        smartRegionProc.jobGen = widgetCanvas._smartPlacementGen
                        smartRegionProc.jobItem = item
                        smartRegionProc.jobFlipH = flipH
                        smartRegionProc.jobFlipV = flipV
                        smartRegionProc.jobScreenW = sw
                        smartRegionProc.jobScreenH = sh
                        smartRegionProc.command = cmd
                        smartRegionProc.running = true
                        return
                    }
                }

                Timer {
                    id: smartPlacementDebounce
                    interval: 120
                    repeat: false
                    onTriggered: widgetCanvas.runSmartPlacementNow()
                }

                Process {
                    id: smartRegionProc
                    property int jobGen: 0
                    property var jobItem: null
                    property bool jobFlipH: false
                    property bool jobFlipV: false
                    property int jobScreenW: 1920
                    property int jobScreenH: 1080
                    stdout: StdioCollector {
                        id: smartRegionCollector
                        onStreamFinished: widgetCanvas._smartAutoStdout = smartRegionCollector.text
                    }
                    onExited: {
                        const stale = smartRegionProc.jobGen !== widgetCanvas._smartPlacementGen
                        const item = smartRegionProc.jobItem
                        const raw = String(widgetCanvas._smartAutoStdout ?? "").trim()
                        smartRegionProc.jobItem = null
                        if (stale) {
                            if (widgetCanvas._smartAutoIndex < widgetCanvas._smartAutoQueue.length)
                                Qt.callLater(widgetCanvas._launchNextSmartAutoJob)
                            return
                        }
                        if (item && raw.length > 0) {
                            try {
                                const parsed = JSON.parse(raw)
                                const scale = Math.max(Number(item.wallpaperScale) || 1, 0.001)
                                const rawCx = Number(parsed.center_x) * scale
                                const rawCy = Number(parsed.center_y) * scale
                                const screenCx = smartRegionProc.jobFlipH ? (smartRegionProc.jobScreenW * scale - rawCx) : rawCx
                                const screenCy = smartRegionProc.jobFlipV ? (smartRegionProc.jobScreenH * scale - rawCy) : rawCy
                                const px = Math.round(screenCx - item.width / 2)
                                const py = Math.round(screenCy - item.height / 2)
                                if (typeof item.setCoordinatedAutoPlacement === "function") {
                                    item.setCoordinatedAutoPlacement(
                                        px, py,
                                        String(parsed.dominant_color ?? ""),
                                        parsed.brightness !== undefined ? Number(parsed.brightness) : -1,
                                        parsed.brightness_std !== undefined ? Number(parsed.brightness_std) : -1
                                    )
                                }
                                const nextOcc = widgetCanvas._smartAutoOccupied.slice()
                                nextOcc.push({
                                    x: Math.round(item.targetX ?? px),
                                    y: Math.round(item.targetY ?? py),
                                    width: Math.round(item.width),
                                    height: Math.round(item.height)
                                })
                                widgetCanvas._smartAutoOccupied = nextOcc
                            } catch (e) {
                                console.warn("[Widgets] Failed to parse coordinated placement output:", e)
                            }
                        }
                        widgetCanvas._smartAutoIndex += 1
                        Qt.callLater(widgetCanvas._launchNextSmartAutoJob)
                    }
                }

                Connections {
                    target: GlobalStates
                    function onAbyssDesktopObstaclesChanged(): void {
                        widgetCanvas.scheduleSmartPlacement("")
                    }
                }

                Connections {
                    target: bgRoot
                    function onWallpaperPathRawChanged(): void {
                        widgetCanvas.scheduleSmartPlacement("")
                    }
                    function onFlipHChanged(): void {
                        widgetCanvas.scheduleSmartPlacement("")
                    }
                    function onFlipVChanged(): void {
                        widgetCanvas.scheduleSmartPlacement("")
                    }
                }

                Connections {
                    target: Wallpapers
                    function onInternalPreviewActiveChanged(): void {
                        widgetCanvas.scheduleSmartPlacement("")
                    }
                }

                // ── Edit Mode Scrim ──────────────────────────────
                Rectangle {
                    id: editModeScrim
                    anchors.fill: parent
                    z: -2
                    visible: opacity > 0
                    opacity: GlobalStates.widgetEditMode ? 1 : 0
                    color: Qt.rgba(0, 0, 0, 0.15)
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        NumberAnimation { duration: Appearance.animation.elementMoveEnter.duration; easing.type: Appearance.animation.elementMoveEnter.type; easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve }
                    }
                }

                // ── Edit Mode Overlay ─────────────────────────────
                Item {
                    id: editGridOverlay
                    anchors.fill: parent
                    visible: opacity > 0
                    opacity: GlobalStates.widgetEditMode ? 1 : 0
                    z: -1

                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        NumberAnimation { duration: Appearance.animation.elementMoveEnter.duration; easing.type: Appearance.animation.elementMoveEnter.type; easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve }
                    }

                    readonly property int gridSize: Config.getNestedValue("background.widgets.editGrid.size", 32)
                    readonly property bool gridVisible: Config.getNestedValue("background.widgets.editGrid.snap", true)
                    readonly property color gridColor: Appearance.angelEverywhere ? Appearance.angel.colPrimary
                        : Appearance.alisEverywhere ? Appearance.alis.colAccent
                        : Appearance.auroraEverywhere ? Appearance.colors.colPrimary
                        : Appearance.colors.colPrimary
                    readonly property color crosshairColor: Appearance.angelEverywhere ? Appearance.angel.colTertiary
                        : Appearance.alisEverywhere ? Appearance.alis.colTertiary
                        : Appearance.auroraEverywhere ? Appearance.colors.colTertiary
                        : Appearance.colors.colTertiary
                    readonly property var workArea: ShellLayoutController.desktopWorkArea(
                        bgRoot.screen?.name ?? "", width, height)
                    readonly property var zoneWorkArea: ShellLayoutController.desktopZoneWorkArea(
                        bgRoot.screen?.name ?? "", width, height)
                    readonly property var abyssObstaclesPayload: GlobalStates.abyssDesktopObstaclesFor(
                        bgRoot.screen?.name ?? "")
                    readonly property var surfaceObstacles: GridPlacement.normalizeObstacles(
                        abyssObstaclesPayload?.surfaceObstacles ?? [], width, height)
                    readonly property string surfaceObstaclesDigest: {
                        const list = editGridOverlay.surfaceObstacles
                        if (!list || list.length === 0) return ""
                        const parts = []
                        for (let i = 0; i < list.length; ++i) {
                            const o = list[i]
                            parts.push(Math.round(o.x) + "," + Math.round(o.y) + "," + Math.round(o.width) + "," + Math.round(o.height))
                        }
                        return parts.join(";")
                    }
                    readonly property var smartGridBounds: abyssObstaclesPayload?.insets
                        ? GridPlacement.computeGridBounds(width, height, abyssObstaclesPayload.insets, 8)
                        : zoneWorkArea
                    readonly property int zoneMargin: 12
                    readonly property real safeLeft: workArea.left ?? 0
                    readonly property real safeTop: workArea.top ?? 0
                    readonly property real safeRight: workArea.right ?? width
                    readonly property real safeBottom: workArea.bottom ?? height
                    readonly property real safeWidth: workArea.width ?? 0
                    readonly property real safeHeight: workArea.height ?? 0
                    readonly property real zoneLeft: smartGridBounds.left ?? safeLeft
                    readonly property real zoneTop: smartGridBounds.top ?? safeTop
                    readonly property real zoneWidth: smartGridBounds.width ?? safeWidth
                    readonly property real zoneHeight: smartGridBounds.height ?? safeHeight
                    readonly property bool hasSelection: GlobalStates.selectedDesktopWidget
                        .startsWith((bgRoot.screen?.name ?? "") + "::")

                    // Grid dots at intersections spanning all free space around
                    // actual localized modules/islands/dock, carving out only
                    // occupied module footprints.
                    readonly property bool gridNonDefault: gridSize !== 32
                    Canvas {
                        id: editGridCanvas
                        x: editGridOverlay.zoneLeft
                        y: editGridOverlay.zoneTop
                        width: editGridOverlay.zoneWidth
                        height: editGridOverlay.zoneHeight
                        visible: editGridOverlay.gridVisible && !_stageAnimatingIn
                        opacity: _stageAnimatingIn ? 0 : 1
                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }
                        property string _lastPaintedSig: ""
                        property bool _paintQueued: false
                        readonly property bool _stageAnimatingIn: bgRoot._editStageDelayOrMorphing
                        function _flushQueuedPaint(): void {
                            editGridCanvas._paintQueued = false
                            if (!GlobalStates.widgetEditMode || !editGridOverlay.visible || !visible || !available || _stageAnimatingIn || width <= 0 || height <= 0)
                                return;
                            const sig = `${Math.round(x)}|${Math.round(y)}|${Math.round(width)}|${Math.round(height)}|${editGridOverlay.gridSize}|${editGridOverlay.gridNonDefault ? 1 : 0}|${String(editGridOverlay.gridColor)}|${editGridOverlay.surfaceObstaclesDigest}`;
                            if (sig === _lastPaintedSig)
                                return;
                            _lastPaintedSig = sig;
                            requestPaint();
                        }
                        function requestPaintIfNeeded(): void {
                            if (!GlobalStates.widgetEditMode || !editGridOverlay.visible || !visible || !available || _stageAnimatingIn || width <= 0 || height <= 0)
                                return;
                            if (editGridCanvas._paintQueued)
                                return;
                            editGridCanvas._paintQueued = true;
                            Qt.callLater(editGridCanvas._flushQueuedPaint);
                        }
                        onPaint: {
                            if (!editGridOverlay.visible || !visible || _stageAnimatingIn)
                                return;
                            const ctx = getContext("2d");
                            ctx.clearRect(0, 0, width, height);
                            if (width <= 0 || height <= 0) return;
                            const gs = Math.max(8, editGridOverlay.gridSize);
                            const dotColor = editGridOverlay.gridColor;
                            const custom = editGridOverlay.gridNonDefault;
                            const alpha = custom ? 0.18 : 0.10;
                            const dotSize = custom ? 3.2 : 2.6;
                            const halfDot = dotSize * 0.5;
                            const cols = Math.floor(width / gs) + 1;
                            const rows = Math.floor(height / gs) + 1;
                            // Convert screen-space surface obstacles into canvas-local coordinates
                            const rawObs = editGridOverlay.surfaceObstacles ?? [];
                            const localObs = [];
                            for (let i = 0; i < rawObs.length; ++i) {
                                const o = rawObs[i];
                                const lx = o.x - editGridOverlay.zoneLeft;
                                const ly = o.y - editGridOverlay.zoneTop;
                                if (lx + o.width > 0 && ly + o.height > 0 && lx < width && ly < height)
                                    localObs.push({ x: lx, y: ly, width: o.width, height: o.height });
                            }
                            // Batch dots in chunked single-path rect primitives, carving out occupied modules
                            ctx.fillStyle = Qt.rgba(dotColor.r, dotColor.g, dotColor.b, alpha);
                            let batchOps = 0;
                            ctx.beginPath();
                            for (let r = 0; r < rows; ++r) {
                                const gy = r * gs;
                                const y = gy - halfDot;
                                for (let c = 0; c < cols; ++c) {
                                    const gx = c * gs;
                                    if (localObs.length > 0 && GridPlacement.pointInObstacles(gx, gy, localObs, 4))
                                        continue;
                                    ctx.rect(gx - halfDot, y, dotSize, dotSize);
                                    if (++batchOps >= 512) {
                                        ctx.fill();
                                        ctx.beginPath();
                                        batchOps = 0;
                                    }
                                }
                            }
                            if (batchOps > 0)
                                ctx.fill();
                            // Subtle grid lines in one batched stroke path
                            if (custom) {
                                ctx.strokeStyle = Qt.rgba(dotColor.r, dotColor.g, dotColor.b, 0.05);
                                ctx.lineWidth = 0.5;
                                ctx.beginPath();
                                for (let c = 0; c < cols; ++c) {
                                    const gx = c * gs;
                                    ctx.moveTo(gx, 0);
                                    ctx.lineTo(gx, height);
                                }
                                for (let r = 0; r < rows; ++r) {
                                    const gy = r * gs;
                                    ctx.moveTo(0, gy);
                                    ctx.lineTo(width, gy);
                                }
                                ctx.stroke();
                                // Clear line strokes inside occupied module footprints
                                for (let i = 0; i < localObs.length; ++i) {
                                    const o = localObs[i];
                                    ctx.clearRect(o.x - 4, o.y - 4, o.width + 8, o.height + 8);
                                }
                            }
                            // Subtle exclusion-zone outlines around occupied localized modules/islands/dock
                            if (localObs.length > 0) {
                                ctx.fillStyle = Qt.rgba(dotColor.r, dotColor.g, dotColor.b, 0.04);
                                ctx.strokeStyle = Qt.rgba(dotColor.r, dotColor.g, dotColor.b, 0.18);
                                ctx.lineWidth = 1;
                                for (let i = 0; i < localObs.length; ++i) {
                                    const o = localObs[i];
                                    const rx = Math.max(0.5, o.x - 2);
                                    const ry = Math.max(0.5, o.y - 2);
                                    const rw = Math.min(width - rx - 0.5, o.width + 4);
                                    const rh = Math.min(height - ry - 0.5, o.height + 4);
                                    if (rw > 4 && rh > 4) {
                                        ctx.fillRect(rx, ry, rw, rh);
                                        ctx.strokeRect(rx, ry, rw, rh);
                                    }
                                }
                            }
                        }
                        Timer {
                            id: _gridPaintStaggerTimer
                            interval: 88
                            repeat: false
                            onTriggered: editGridCanvas.requestPaintIfNeeded()
                        }
                        on_StageAnimatingInChanged: {
                            if (!_stageAnimatingIn)
                                _gridPaintStaggerTimer.restart()
                            else
                                _gridPaintStaggerTimer.stop()
                        }
                        onVisibleChanged: requestPaintIfNeeded()
                        onXChanged: requestPaintIfNeeded()
                        onYChanged: requestPaintIfNeeded()
                        onWidthChanged: requestPaintIfNeeded()
                        onHeightChanged: requestPaintIfNeeded()
                        Component.onCompleted: requestPaintIfNeeded()
                        Connections {
                            target: editGridOverlay
                            function onGridSizeChanged() { editGridCanvas.requestPaintIfNeeded() }
                            function onGridNonDefaultChanged() { editGridCanvas.requestPaintIfNeeded() }
                            function onGridColorChanged() { editGridCanvas.requestPaintIfNeeded() }
                            function onSurfaceObstaclesDigestChanged() { editGridCanvas.requestPaintIfNeeded() }
                            function onWidthChanged() { editGridCanvas.requestPaintIfNeeded() }
                            function onHeightChanged() { editGridCanvas.requestPaintIfNeeded() }
                        }
                        Connections {
                            target: GlobalStates
                            function onWidgetEditModeChanged() {
                                if (GlobalStates.widgetEditMode)
                                    editGridCanvas.requestPaintIfNeeded();
                            }
                        }
                    }

                    Rectangle {
                        x: editGridOverlay.zoneLeft
                        y: editGridOverlay.zoneTop
                        width: editGridOverlay.zoneWidth
                        height: editGridOverlay.zoneHeight
                        color: "transparent"
                        radius: Appearance.rounding.small
                        border.width: 1
                        border.color: CF.ColorUtils.applyAlpha(editGridOverlay.gridColor, 0.18)
                    }

                    // Crosshair follows the adaptive panel-safe widget area.
                    Rectangle {
                        x: Math.floor(editGridOverlay.zoneLeft + editGridOverlay.zoneWidth / 2)
                        y: editGridOverlay.zoneTop
                        width: 1; height: editGridOverlay.zoneHeight
                        color: CF.ColorUtils.applyAlpha(editGridOverlay.crosshairColor, 0.08)
                    }
                    Rectangle {
                        x: editGridOverlay.zoneLeft
                        y: Math.floor(editGridOverlay.zoneTop + editGridOverlay.zoneHeight / 2)
                        width: editGridOverlay.zoneWidth; height: 1
                        color: CF.ColorUtils.applyAlpha(editGridOverlay.crosshairColor, 0.08)
                    }
                    // Center dot
                    Rectangle {
                        x: Math.floor(editGridOverlay.zoneLeft + editGridOverlay.zoneWidth / 2) - 3
                        y: Math.floor(editGridOverlay.zoneTop + editGridOverlay.zoneHeight / 2) - 3
                        width: 6; height: 6; radius: 3
                        color: CF.ColorUtils.applyAlpha(editGridOverlay.crosshairColor, 0.25)
                    }

                    // ── Snap Zone Indicators (3x3 grid) ──────────────
                    Repeater {
                        model: [
                            { zone: "topLeft",      col: 0, row: 0 },
                            { zone: "topCenter",    col: 1, row: 0 },
                            { zone: "topRight",     col: 2, row: 0 },
                            { zone: "centerLeft",   col: 0, row: 1 },
                            { zone: "center",       col: 1, row: 1 },
                            { zone: "centerRight",  col: 2, row: 1 },
                            { zone: "bottomLeft",   col: 0, row: 2 },
                            { zone: "bottomCenter", col: 1, row: 2 },
                            { zone: "bottomRight",  col: 2, row: 2 }
                        ]
                        delegate: Rectangle {
                            id: zoneRect
                            required property var modelData
                            readonly property int col: modelData.col
                            readonly property int row: modelData.row
                            readonly property real zw: (editGridOverlay.zoneWidth - editGridOverlay.zoneMargin * 2) / 3
                            readonly property real zh: (editGridOverlay.zoneHeight - editGridOverlay.zoneMargin * 2) / 3
                            readonly property var occupants: bgRoot.zoneOccupants[modelData.zone] ?? []
                            readonly property bool occupied: occupants.length > 0
                            readonly property bool hasLocked: {
                                for (let i = 0; i < occupants.length; i++)
                                    if (occupants[i].locked) return true;
                                return false;
                            }

                            x: editGridOverlay.zoneLeft + editGridOverlay.zoneMargin + col * zw + 4
                            y: editGridOverlay.zoneTop + editGridOverlay.zoneMargin + row * zh + 4
                            width: zw - 8
                            height: zh - 8
                            radius: Appearance.rounding.small
                            opacity: editGridOverlay.hasSelection ? 1 : 0.32
                            color: occupied
                                ? CF.ColorUtils.applyAlpha(hasLocked ? Appearance.colors.colError : editGridOverlay.gridColor, 0.04)
                                : "transparent"
                            border {
                                width: occupied ? 1.5 : 1
                                color: CF.ColorUtils.applyAlpha(
                                    hasLocked ? Appearance.colors.colError : editGridOverlay.gridColor,
                                    occupied ? 0.25 : 0.10)
                            }
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
                            }
                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 200 } }
                            Behavior on border.color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: 200 } }

                            // Zone content: arrow + occupant icons
                            Column {
                                anchors.centerIn: parent
                                spacing: 4

                                // Direction arrow
                                Text {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: {
                                        const labels = {
                                            topLeft: "↖", topCenter: "↑", topRight: "↗",
                                            centerLeft: "←", center: "⊙", centerRight: "→",
                                            bottomLeft: "↙", bottomCenter: "↓", bottomRight: "↘"
                                        };
                                        return labels[zoneRect.modelData.zone] ?? "";
                                    }
                                    font.pixelSize: zoneRect.occupied ? 14 : 16
                                    color: CF.ColorUtils.applyAlpha(editGridOverlay.gridColor, zoneRect.occupied ? 0.35 : 0.20)
                                }

                                // Occupant widget icons
                                Row {
                                    visible: zoneRect.occupied
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    spacing: 4
                                    Repeater {
                                        model: zoneRect.occupants
                                        MaterialSymbol {
                                            required property var modelData
                                            text: modelData.icon
                                            iconSize: 14
                                            color: CF.ColorUtils.applyAlpha(
                                                modelData.locked ? Appearance.colors.colError : editGridOverlay.gridColor, 0.45)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    z: 0
                    enabled: GlobalStates.widgetEditMode
                    acceptedButtons: Qt.LeftButton
                    onClicked: GlobalStates.clearDesktopWidgetSelection()
                }

                Item {
                    id: editControlsOverlay
                    anchors.fill: parent
                    visible: opacity > 0
                    opacity: GlobalStates.widgetEditMode ? 1 : 0
                    z: 12000

                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        NumberAnimation { duration: Appearance.animation.elementMoveEnter.duration; easing.type: Appearance.animation.elementMoveEnter.type; easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve }
                    }

                    property bool _warmWidgetsReady: false
                    property bool _editToolbarExitHold: false
                    property bool _widgetManagerExitHold: false
                    readonly property bool _editToolbarActiveNow: GlobalStates.widgetEditMode
                        || bgRoot.editStageVisible || editControlsOverlay.visible
                    readonly property bool _widgetManagerActiveNow: widgetManagerPanel.shown
                        || (widgetManagerPanel.externallyDocked
                            && (GlobalStates.widgetEditMode || bgRoot.editStageVisible)
                            && (bgRoot._hasSelectedWidgetOnOutput || (widgetManagerPanel.externalDockParent?.visible ?? false)))
                    on_EditToolbarActiveNowChanged: {
                        if (editControlsOverlay._editToolbarActiveNow) {
                            editToolbarPostExitUnloadTimer.stop()
                            if (editToolbarLoader.item || editToolbarLoader.status === Loader.Loading)
                                editControlsOverlay._editToolbarExitHold = true
                        } else if (editToolbarLoader.item || editToolbarLoader.status === Loader.Loading) {
                            editControlsOverlay._editToolbarExitHold = true
                            editToolbarPostExitUnloadTimer.restart()
                        } else {
                            editControlsOverlay._editToolbarExitHold = false
                        }
                    }
                    on_WidgetManagerActiveNowChanged: {
                        if (editControlsOverlay._widgetManagerActiveNow) {
                            widgetManagerPostExitUnloadTimer.stop()
                            editControlsOverlay._widgetManagerExitHold = true
                        } else if (widgetManagerPanel.item) {
                            widgetManagerPostExitUnloadTimer.restart()
                        } else {
                            editControlsOverlay._widgetManagerExitHold = false
                        }
                    }
                    Timer {
                        id: widgetManagerPostExitUnloadTimer
                        interval: 1200
                        repeat: false
                        onTriggered: {
                            if (!editControlsOverlay._widgetManagerActiveNow)
                                editControlsOverlay._widgetManagerExitHold = false
                        }
                    }
                    Timer {
                        id: editToolbarPostExitUnloadTimer
                        interval: 2600
                        repeat: false
                        onTriggered: {
                            if (!editControlsOverlay._editToolbarActiveNow)
                                editControlsOverlay._editToolbarExitHold = false
                        }
                    }
                    Timer {
                        id: widgetStageWarmupTimer
                        interval: 2600
                        repeat: false
                        running: (Config.options?.performance?.keepPanelsWarm ?? false)
                            && PowerProfileBridge.profileName !== "power-saver"
                            && !(Config.options?.performance?.lowPower ?? false)
                            && !editControlsOverlay._warmWidgetsReady
                            && GlobalStates.deferredPanelsReady
                            && !GlobalStates.screenLocked
                            && (!MemoryPressureService.enabled || MemoryPressureService.currentCommittedAnonMb < 650)
                        onTriggered: editControlsOverlay._warmWidgetsReady = true
                    }
                    Connections {
                        target: Config.options?.performance ?? null
                        function onKeepPanelsWarmChanged(): void {
                            if (!(Config.options?.performance?.keepPanelsWarm ?? false)
                                    && !GlobalStates.widgetEditMode && !widgetManagerPanel.shown)
                                editControlsOverlay._warmWidgetsReady = false
                        }
                    }
                    Connections {
                        target: PowerProfileBridge
                        function onProfileNameChanged(): void {
                            if (PowerProfileBridge.profileName === "power-saver"
                                    && !GlobalStates.widgetEditMode && !widgetManagerPanel.shown)
                                editControlsOverlay._warmWidgetsReady = false
                        }
                    }
                    Connections {
                        target: MemoryPressureService
                        function onPressureExceeded(): void {
                            if (!GlobalStates.widgetEditMode && !widgetManagerPanel.shown) {
                                editControlsOverlay._warmWidgetsReady = false
                                editControlsOverlay._widgetManagerExitHold = false
                                editControlsOverlay._editToolbarExitHold = false
                                editToolbarLoader._toolbarOpenedOnce = false
                                widgetManagerPostExitUnloadTimer.stop()
                                editToolbarPostExitUnloadTimer.stop()
                            }
                        }
                    }

                    Loader {
                        id: editToolbarLoader
                        property bool _toolbarOpenedOnce: false
                        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && !editToolbarLoader._toolbarOpenedOnce
                        readonly property bool _coldStageDeferred: !editToolbarLoader._toolbarOpenedOnce
                            && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                            && Appearance.animationsEnabled
                            && GlobalStates.desktopEditMode
                            && bgRoot._editStageDelayOrMorphing
                        active: (editControlsOverlay._editToolbarActiveNow && !editToolbarLoader._coldStageDeferred)
                            || editControlsOverlay._editToolbarExitHold
                            || editControlsOverlay._warmWidgetsReady
                            || ((Config.options?.performance?.keepPanelsWarm ?? false)
                                && PowerProfileBridge.profileName !== "power-saver"
                                && editToolbarLoader._toolbarOpenedOnce)
                        Timer {
                            id: _deferredToolbarLoadTimer
                            interval: 72
                            repeat: false
                            onTriggered: editToolbarLoader._loadToolbarNow()
                        }
                        function _loadToolbarNow(): void {
                            if (!editToolbarLoader.active || editToolbarLoader.item || editToolbarLoader.status === Loader.Loading)
                                return
                            editToolbarLoader.setSource(Qt.resolvedUrl("widgets/DesktopWidgetEditToolbar.qml"), {
                                windowContext: bgRoot,
                                safeBounds: editGridOverlay,
                                manager: widgetManagerPanel,
                                fallbackParent: editControlsOverlay
                            })
                        }
                        function _syncToolbar(): void {
                            if (active) {
                                if (!item && status !== Loader.Loading) {
                                    if (Quickshell.env("QT_QUICK_BACKEND") !== "software" && GlobalStates.desktopEditMode) {
                                        _deferredToolbarLoadTimer.restart()
                                    } else {
                                        _deferredToolbarLoadTimer.stop()
                                        editToolbarLoader._loadToolbarNow()
                                    }
                                }
                            } else if (source.toString().length > 0 && !editControlsOverlay._warmWidgetsReady) {
                                _deferredToolbarLoadTimer.stop()
                                editToolbarLoader._toolbarOpenedOnce = false
                                source = ""
                            } else {
                                _deferredToolbarLoadTimer.stop()
                            }
                        }
                        Component.onCompleted: _syncToolbar()
                        onActiveChanged: _syncToolbar()
                        onLoaded: {
                            editToolbarLoader._toolbarOpenedOnce = true
                            if (editControlsOverlay._editToolbarActiveNow)
                                editControlsOverlay._editToolbarExitHold = true
                            if (PerfProbeService.active)
                                PerfProbeService._appendSpan("editDesktop", "editToolbarLoader_loaded", 0, "lifecycle")
                            if (!item) return
                            item.obstacles = Qt.binding(() => GlobalStates.widgetEditMode
                                ? widgetCanvas._loadedDesktopWidgets().map(w => ({
                                    key: w.editInstanceKey, x: w.x, y: w.y,
                                    width: w.width, height: w.height})) : [])
                        }
                    }

                    // ── Widget Manager Panel ─────────────────────────
                    Loader {
                        id: widgetManagerPanel
                        objectName: "desktopWidgetManagerLoader"
                        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software")
                            && status !== Loader.Ready
                            && !shown
                            && !bgRoot._hasSelectedWidgetOnOutput
                        property bool shown: false
                        property Item externalDockParent: null
                        readonly property bool externallyDocked: externalDockParent !== null
                        readonly property real desiredDockWidth: item?.desiredDockWidth ?? Math.round(284 * Appearance.fontSizeScale)
                        readonly property real desiredDockHeight: item?.desiredDockHeight ?? Math.round(520 * Appearance.fontSizeScale)
                        parent: externallyDocked ? externalDockParent : editControlsOverlay
                        active: editControlsOverlay._widgetManagerActiveNow
                            || editControlsOverlay._widgetManagerExitHold
                            || editControlsOverlay._warmWidgetsReady
                        visible: shown || (externallyDocked && GlobalStates.widgetEditMode && bgRoot._hasSelectedWidgetOnOutput && (externalDockParent?.visible ?? false))
                        Connections {
                            target: GlobalStates
                            function onDesktopWidgetInspectorSerialChanged(): void {
                                if (!widgetManagerPanel.externallyDocked && GlobalStates.desktopWidgetInspectorTarget.length > 0)
                                    widgetManagerPanel.shown = true
                            }
                        }
                        z: 150
                        x: externallyDocked ? 0 : _floatingX
                        y: externallyDocked ? 0 : _floatingY
                        width: externallyDocked ? (externalDockParent?.width ?? 380) : (item?.width ?? 440)
                        height: externallyDocked ? (externalDockParent?.height ?? 560) : (item?.height ?? 520)
                        property real _floatingX: 0
                        property real _floatingY: 0

                        function _syncManagerSource(): void {
                            if (widgetManagerPanel.active) {
                                if (!widgetManagerPanel.item && widgetManagerPanel.status !== Loader.Loading) {
                                    setSource(Qt.resolvedUrl("widgets/WidgetManagerPanel.qml"), {
                                        outputName: bgRoot.screen?.name ?? "",
                                        embeddedSurface: widgetManagerPanel.externallyDocked,
                                        compactEmbeddedHeader: GlobalStates.desktopEditMode,
                                        subjectMaskPending: bgRoot.subjectMaskPending,
                                        subjectMaskAvailable: bgRoot.subjectMaskReady,
                                        canvasWidth: widgetManagerPanel.parent?.width ?? 800,
                                        canvasHeight: widgetManagerPanel.parent?.height ?? 600,
                                        screenWidth: bgRoot.screen.width,
                                        screenHeight: bgRoot.screen.height
                                    })
                                } else if (widgetManagerPanel.item) {
                                    widgetManagerPanel.item.embeddedSurface = Qt.binding(() => widgetManagerPanel.externallyDocked)
                                }
                                restoreGeometry()
                            } else if (source.toString().length > 0) {
                                source = ""
                            }
                        }

                        function restoreGeometry(): void {
                            if (!widgetManagerPanel.shown || widgetManagerPanel.externallyDocked)
                                return
                            Qt.callLater(() => {
                                const panel = widgetManagerPanel.item
                                if (!panel || widgetManagerPanel.externallyDocked)
                                    return
                                const maxX = Math.max(0,
                                    (widgetManagerPanel.parent?.width ?? 0) - panel.width)
                                const maxY = Math.max(0,
                                    (widgetManagerPanel.parent?.height ?? 0) - panel.height)
                                const rx = Math.max(0, Math.min(1,
                                    Number(Persistent.states?.desktopWidgets?.managerXRatio ?? 0.76)))
                                const ry = Math.max(0, Math.min(1,
                                    Number(Persistent.states?.desktopWidgets?.managerYRatio ?? 0.42)))
                                widgetManagerPanel._floatingX = Math.round(maxX * rx)
                                widgetManagerPanel._floatingY = Math.round(maxY * ry)
                            })
                        }

                        onActiveChanged: _syncManagerSource()
                        onShownChanged: _syncManagerSource()
                        onExternallyDockedChanged: _syncManagerSource()

                        onLoaded: {
                            if (widgetManagerPanel.item) {
                                widgetManagerPanel.item.embeddedSurface = Qt.binding(() => widgetManagerPanel.externallyDocked)
                                if (widgetManagerPanel.item.compactEmbeddedHeader !== undefined)
                                    widgetManagerPanel.item.compactEmbeddedHeader = Qt.binding(() => GlobalStates.desktopEditMode)
                                if (widgetManagerPanel.item.subjectMaskPending !== undefined)
                                    widgetManagerPanel.item.subjectMaskPending = Qt.binding(() => bgRoot.subjectMaskPending)
                                if (widgetManagerPanel.item.subjectMaskAvailable !== undefined)
                                    widgetManagerPanel.item.subjectMaskAvailable = Qt.binding(() => bgRoot.subjectMaskReady)
                            }
                            restoreGeometry()
                        }

                        Connections {
                            target: widgetManagerPanel.item
                            function onCloseRequested(): void {
                                if (widgetManagerPanel.externallyDocked)
                                    GlobalStates.clearDesktopWidgetSelection()
                                else
                                    widgetManagerPanel.shown = false
                            }
                            function onFocusWidgetRequested(layoutKey: string): void {
                                GlobalStates.selectDesktopWidget(
                                    bgRoot.screenName + "::" + layoutKey)
                            }
                        }

                        Connections {
                            target: widgetManagerPanel.parent
                            function onWidthChanged(): void {
                                if (widgetManagerPanel.item)
                                    widgetManagerPanel.item.canvasWidth = widgetManagerPanel.parent?.width ?? 800
                            }
                            function onHeightChanged(): void {
                                if (widgetManagerPanel.item)
                                    widgetManagerPanel.item.canvasHeight = widgetManagerPanel.parent?.height ?? 600
                            }
                        }

                        Connections {
                            target: bgRoot.screen
                            function onWidthChanged(): void {
                                if (widgetManagerPanel.item)
                                    widgetManagerPanel.item.screenWidth = bgRoot.screen.width
                            }
                            function onHeightChanged(): void {
                                if (widgetManagerPanel.item)
                                    widgetManagerPanel.item.screenHeight = bgRoot.screen.height
                            }
                        }
                    }
                }

                component DesktopWidgetLoader: FadeLoader {
                    id: dwLoader
                    asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                    required property string widgetSource
                    required property int widgetIndex
                    z: item?.desktopStackZ ?? 0
                    containmentMask: GlobalStates.widgetEditMode ? _dwHitMask : null
                    Item {
                        id: _dwHitMask
                        x: (parent?.item?.x ?? 0) + (parent?.item?.editInputX ?? -8)
                        y: (parent?.item?.y ?? 0) + (parent?.item?.editInputY ?? -8)
                        width: parent?.item?.editInputWidth ?? ((parent?.width ?? 0) + 16)
                        height: parent?.item?.editInputHeight ?? ((parent?.height ?? 0) + 16)
                    }
                    function _syncSource(): void {
                        if (active) {
                            if (!item) {
                                setSource(Qt.resolvedUrl(widgetSource), {
                                    widgetIndex: dwLoader.widgetIndex,
                                    outputName: bgRoot.screen?.name ?? "",
                                    screenWidth: bgRoot.screen.width,
                                    screenHeight: bgRoot.screen.height,
                                    scaledScreenWidth: bgRoot.screen.width,
                                    scaledScreenHeight: bgRoot.screen.height,
                                    wallpaperScale: 1,
                                    editChromeOverlay: widgetEditChromeOverlay,
                                    placementCoordinator: widgetCanvas,
                                    wallpaperSourceItem: wallpaperContainer
                                })
                            }
                        } else if (source.toString().length > 0) {
                            if (item?.editInstanceKey)
                                widgetCanvas._unmarkWidgetNewlyAdded(item.editInstanceKey)
                            source = ""
                            widgetCanvas.scheduleSmartPlacement("")
                        }
                    }
                    onLoaded: {
                        if (widgetCanvas._initialHydrationDone && item?.editInstanceKey)
                            widgetCanvas._markWidgetNewlyAdded(item.editInstanceKey)
                        widgetCanvas.scheduleSmartPlacement(item?.editInstanceKey ?? "")
                    }
                    Binding {
                        target: dwLoader.item
                        property: "placementCoordinator"
                        value: widgetCanvas
                        when: dwLoader.item !== null && dwLoader.item.placementCoordinator !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "windowFadeOpacity"
                        value: bgRoot.widgetWindowFadeOpacity
                        when: dwLoader.item !== null && dwLoader.item.windowFadeOpacity !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "editChromeOverlay"
                        value: widgetEditChromeOverlay
                        when: dwLoader.item !== null && dwLoader.item.editChromeOverlay !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "wallpaperSourceItem"
                        value: wallpaperContainer
                        when: dwLoader.item !== null && dwLoader.item.wallpaperSourceItem !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "outputWallpaperPath"
                        value: bgRoot.wallpaperIsVideo ? bgRoot.wallpaperThumbnailPath : bgRoot.wallpaperPathRaw
                        when: dwLoader.item !== null && dwLoader.item.outputWallpaperPath !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "wallpaperSourceReady"
                        value: wallpaperContainer.showInternalStaticWallpaper && (wallpaper.ready || bgRoot.wallpaperIsGif || bgRoot.wallpaperIsVideo)
                        when: dwLoader.item !== null && dwLoader.item.wallpaperSourceReady !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "subjectMaskAvailable"
                        value: bgRoot.subjectMaskReady
                        when: dwLoader.item !== null && dwLoader.item.subjectMaskAvailable !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "subjectMaskPending"
                        value: bgRoot.subjectMaskPending
                        when: dwLoader.item !== null && dwLoader.item.subjectMaskPending !== undefined
                    }
                    Binding {
                        target: dwLoader.item
                        property: "subjectMaskUnsupportedMedia"
                        value: bgRoot.wallpaperIsVideo || bgRoot.wallpaperIsGif
                        when: dwLoader.item !== null && dwLoader.item.subjectMaskUnsupportedMedia !== undefined
                    }
                    Component.onCompleted: _syncSource()
                    onActiveChanged: _syncSource()
                    Connections {
                        target: bgRoot.screen
                        function onWidthChanged(): void {
                            if (!dwLoader.item) return
                            dwLoader.item.screenWidth = bgRoot.screen.width
                            dwLoader.item.scaledScreenWidth = bgRoot.screen.width
                        }
                        function onHeightChanged(): void {
                            if (!dwLoader.item) return
                            dwLoader.item.screenHeight = bgRoot.screen.height
                            dwLoader.item.scaledScreenHeight = bgRoot.screen.height
                        }
                    }
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("weather", false)
                    widgetSource: "widgets/weather/WeatherWidget.qml"
                    widgetIndex: 0
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("customImage", false)
                    widgetSource: "widgets/CustomImageWidget.qml"
                    widgetIndex: 16
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("imageConverter", false)
                    widgetSource: "widgets/imageConverter/ImageConverterWidget.qml"
                    widgetIndex: 17
                }

                DesktopWidgetLoader {
                    id: clockDesktopWidgetLoader
                    shown: bgRoot._widgetEnabled("clock", true)
                    widgetSource: "widgets/clock/ClockWidget.qml"
                    widgetIndex: 1
                    onLoaded: {
                        if (!item) return
                        item.wallpaperSafetyTriggered = Qt.binding(() => bgRoot.wallpaperSafetyTriggered)
                        item.debugRegionActive = Qt.binding(() => backgroundScope.clockDebugRegionActive)
                        item.debugRegionColor = Qt.binding(() => backgroundScope.clockDebugRegionColor)
                        item.debugRegionBrightness = Qt.binding(() => backgroundScope.clockDebugRegionBrightness)
                        item.debugRegionSpread = Qt.binding(() => backgroundScope.clockDebugRegionSpread)
                        item.debugLayoutProbeActive = Qt.binding(() => backgroundScope.clockDebugLayoutProbeActive)
                        item.debugLayoutProbeX = Qt.binding(() => backgroundScope.clockDebugLayoutProbeX)
                        item.debugLayoutProbeY = Qt.binding(() => backgroundScope.clockDebugLayoutProbeY)
                        backgroundScope.clockDebugPaletteReport = item.debugPaletteReport
                        backgroundScope.clockDebugControlsReport = item.editControlsGeometryReport
                    }
                    Connections {
                        target: clockDesktopWidgetLoader.item
                        function onDebugPaletteReportChanged(): void {
                            if (clockDesktopWidgetLoader.item)
                                backgroundScope.clockDebugPaletteReport = clockDesktopWidgetLoader.item.debugPaletteReport
                        }
                        function onEditControlsGeometryReportChanged(): void {
                            if (clockDesktopWidgetLoader.item)
                                backgroundScope.clockDebugControlsReport = clockDesktopWidgetLoader.item.editControlsGeometryReport
                        }
                    }
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("mediaControls", false)
                    widgetSource: "widgets/mediaControls/MediaControlsWidget.qml"
                    widgetIndex: 2
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("visualizer", false)
                    widgetSource: "widgets/visualizer/VisualizerWidget.qml"
                    widgetIndex: 3
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("systemMonitor", false)
                    widgetSource: "widgets/systemMonitor/SystemMonitorWidget.qml"
                    widgetIndex: 4
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("battery", false) && Battery.available
                    widgetSource: "widgets/battery/BatteryWidget.qml"
                    widgetIndex: 5
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("notes", false)
                    widgetSource: "widgets/notes/NotesWidget.qml"
                    widgetIndex: 6
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("calendarUpcoming", false)
                    widgetSource: "widgets/calendar/CalendarUpcomingWidget.qml"
                    widgetIndex: 7
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("uptime", false)
                    widgetSource: "widgets/uptime/UptimeWidget.qml"
                    widgetIndex: 9
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("worldClock", false)
                    widgetSource: "widgets/worldClock/WorldClockWidget.qml"
                    widgetIndex: 14
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("userCard", false)
                    widgetSource: "widgets/userCard/UserCardWidget.qml"
                    widgetIndex: 15
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("newsTicker", false)
                    widgetSource: "widgets/newsTicker/NewsTickerWidget.qml"
                    widgetIndex: 11
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("japaneseTypography", false)
                    widgetSource: "widgets/japaneseTypography/JapaneseTypographyWidget.qml"
                    widgetIndex: 13
                }

                DesktopWidgetLoader {
                    shown: bgRoot._widgetEnabled("github", false)
                    widgetSource: "widgets/github/GithubWidget.qml"
                    widgetIndex: 18
                }

                // Custom user widgets from ~/.config/alis/widgets/
                Repeater {
                    model: CustomWidgets.ready ? CustomWidgets.widgets : []

                    Loader {
                        id: customWidgetLoader
                        asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                        z: item?.desktopStackZ ?? 0
                        containmentMask: GlobalStates.widgetEditMode ? _customHitMask : null
                        Item {
                            id: _customHitMask
                            x: (parent?.item?.x ?? 0) + (parent?.item?.editInputX ?? -8)
                            y: (parent?.item?.y ?? 0) + (parent?.item?.editInputY ?? -8)
                            width: parent?.item?.editInputWidth ?? ((parent?.width ?? 0) + 16)
                            height: parent?.item?.editInputHeight ?? ((parent?.height ?? 0) + 16)
                        }
                        required property var modelData
                        required property int index

                        active: false

                        function _configEnabled(): bool {
                            return DesktopWidgetLayout.enabled(bgRoot.screenName,
                                "custom." + modelData.id,
                                Config.getNestedValue("background.widgets.custom." + modelData.id + ".enable", false));
                        }

                        // setSource passes required properties at construction time
                        function _load(): void {
                            const props = {
                                widgetIndex: 40 + index,
                                outputName: bgRoot.screen?.name ?? "",
                                screenWidth: bgRoot.screen.width,
                                screenHeight: bgRoot.screen.height,
                                scaledScreenWidth: bgRoot.screen.width,
                                scaledScreenHeight: bgRoot.screen.height,
                                wallpaperScale: 1,
                                editChromeOverlay: widgetEditChromeOverlay,
                                placementCoordinator: widgetCanvas,
                                wallpaperSourceItem: wallpaperContainer
                            };
                            // Default to uniform resize via widgetScale for all custom widgets
                            const axes = (modelData.resizableAxes && Object.keys(modelData.resizableAxes).length > 0)
                                ? modelData.resizableAxes : { uniform: "widgetScale" };
                            props.resizableAxes = axes;
                            active = true;
                            setSource(modelData.qmlPath, props);
                        }
                        onLoaded: {
                            if (widgetCanvas._initialHydrationDone && item?.editInstanceKey)
                                widgetCanvas._markWidgetNewlyAdded(item.editInstanceKey)
                            widgetCanvas.scheduleSmartPlacement(item?.editInstanceKey ?? "")
                        }
                        onActiveChanged: if (!active) {
                            widgetCanvas._unmarkWidgetNewlyAdded(bgRoot.screenName + "::custom." + modelData.id)
                            widgetCanvas.scheduleSmartPlacement("")
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "placementCoordinator"
                            value: widgetCanvas
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.placementCoordinator !== undefined
                        }

                        Binding {
                            target: customWidgetLoader.item
                            property: "windowFadeOpacity"
                            value: bgRoot.widgetWindowFadeOpacity
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.windowFadeOpacity !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "editChromeOverlay"
                            value: widgetEditChromeOverlay
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.editChromeOverlay !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "wallpaperSourceItem"
                            value: wallpaperContainer
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.wallpaperSourceItem !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "outputWallpaperPath"
                            value: bgRoot.wallpaperIsVideo ? bgRoot.wallpaperThumbnailPath : bgRoot.wallpaperPathRaw
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.outputWallpaperPath !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "wallpaperSourceReady"
                            value: wallpaperContainer.showInternalStaticWallpaper && (wallpaper.ready || bgRoot.wallpaperIsGif || bgRoot.wallpaperIsVideo)
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.wallpaperSourceReady !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "subjectMaskAvailable"
                            value: bgRoot.subjectMaskReady
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.subjectMaskAvailable !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "subjectMaskPending"
                            value: bgRoot.subjectMaskPending
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.subjectMaskPending !== undefined
                        }
                        Binding {
                            target: customWidgetLoader.item
                            property: "subjectMaskUnsupportedMedia"
                            value: bgRoot.wallpaperIsVideo || bgRoot.wallpaperIsGif
                            when: customWidgetLoader.item !== null && customWidgetLoader.item.subjectMaskUnsupportedMedia !== undefined
                        }

                        function _unload(): void {
                            active = false;
                            source = "";
                        }

                        function _syncLoaded(): void {
                            if (_configEnabled()) {
                                if (!item)
                                    _load();
                            } else if (item || active) {
                                _unload();
                            }
                        }

                        Component.onCompleted: Qt.callLater(_syncLoaded)

                        Connections {
                            target: Config
                            function onConfigChanged() {
                                Qt.callLater(customWidgetLoader._syncLoaded);
                            }
                        }

                        Connections {
                            target: bgRoot.screen
                            function onWidthChanged() {
                                if (!customWidgetLoader.item) return;
                                customWidgetLoader.item.screenWidth = bgRoot.screen.width;
                                customWidgetLoader.item.scaledScreenWidth = bgRoot.screen.width;
                            }
                            function onHeightChanged() {
                                if (!customWidgetLoader.item) return;
                                customWidgetLoader.item.screenHeight = bgRoot.screen.height;
                                customWidgetLoader.item.scaledScreenHeight = bgRoot.screen.height;
                            }
                        }
                    }
                }

            }
        }
    }
    }
}
