pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions as CF
import qs.modules.common.widgets as Widgets
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "looks/AbyssGeometry.js" as Geometry
import "looks/AbyssLayout.js" as ModuleLayout
import "looks/AbyssPresentation.js" as Presentation
import "looks/PowerRenderQuality.js" as PowerQuality
import "../common/functions/PopupFocus.js" as PopupFocus

Scope {
    id: root
    readonly property var outputHosts:outputWindows.instances
    // First native output frame, not merely Loader completion. The critical
    // host uses this to perform its one-time cold input recovery *after* Wayland
    // has had a real Perimeter frame to configure.
    readonly property bool nativeInputFramesReady: {
        let presented = 0
        for (const output of (root.outputHosts ?? [])) {
            if (!output?.presented) continue
            presented++
            if (!output.nativeFieldReady) return false
        }
        return presented > 0
    }
    property string largeTargetOutput: GlobalStates.resolveOutputName("",[])
    property string polkitTargetOutput: PolkitService.active ? GlobalStates.resolveOutputName("",[]) : ""
    Connections {
        target: PolkitService
        function onActiveChanged(): void {
            root.polkitTargetOutput = PolkitService.active ? GlobalStates.resolveOutputName("",[]) : ""
        }
    }
    // Match the mature ScreenCorners keyboard lease: hover previews may exist on
    // several outputs, but only one Quick Notes editor may own keyboard focus.
    property string quickNotesEditorOutput: ""
    function setQuickNotesEditorOutput(outputName, focused): void {
        const name = String(outputName ?? "")
        if (focused) {
            if (name && (!root.quickNotesEditorOutput
                    || root.quickNotesEditorOutput === name))
                root.quickNotesEditorOutput = name
            return
        }
        if (root.quickNotesEditorOutput === name)
            root.quickNotesEditorOutput = ""
    }
    readonly property string utilityKind: GlobalStates.sessionOpen ? "session" : GlobalStates.cheatsheetOpen ? "cheatsheet" : ShellUpdates.overlayOpen ? "update" : ""
    readonly property string utilityIdentifier: utilityKind === "session" ? "abyssSessionScreen" : utilityKind === "cheatsheet" ? "iiCheatsheet" : "iiShellUpdate"
    function closeUtility(): void {
        if (utilityKind === "session") GlobalStates.sessionOpen = false
        else if (utilityKind === "cheatsheet") GlobalStates.cheatsheetOpen = false
        else ShellUpdates.closeOverlay()
    }
    onUtilityKindChanged: {
        if (utilityKind)
            largeTargetOutput = GlobalStates.resolveOutputName("",[])
        if (utilityKind === "cheatsheet")
            root.closeOtherHeavyOverlays("utility")
    }
    property var revealedBars: ({})
    function setBarRevealed(name, value): void {
        const next = Object.assign({},revealedBars)
        if (value) next[name] = true
        else delete next[name]
        revealedBars = next
    }
    readonly property string barEdge: Geometry.edge(Config.options?.bar?.vertical ?? false, Config.options?.bar?.bottom ?? false)
    function barEnabledOnOutput(name): bool {
        return (Config.options?.enabledPanels ?? []).includes("abyssBar")
            && GlobalStates.barOpen
            && Geometry.targets(name, Config.options?.bar?.screenList ?? [], Quickshell.screens.map(s => s.name))
    }
    function barOnOutput(name): bool {
        return root.barEnabledOnOutput(name)
            && (!(Config.options?.bar?.autoHide?.enable ?? false)
                || root.revealedBars[name]
                || GlobalStates.barPopupHoverHeld(name)
                // The explicit notification hotkey must still mount its
                // existing mature popup when the unified launcher replaces
                // the legacy corner and Abyss Bar is normally auto-hidden.
                || (ModuleLayout.unifiedLauncherMode(Config.options?.abyss?.modules,
                        "notificationActivity") === "module"
                    && GlobalStates.notificationCenterExplicitOpen
                    && GlobalStates.notificationCenterPresentationOutput === name
                    && ModuleLayout.hasEnabledModule(
                        Config.options?.abyss?.modules,name,"notificationActivity"))
                || (GlobalStates.superDown && (Config.options?.bar?.autoHide?.showWhenPressingSuper?.enable ?? true))
                || (GlobalStates.abyssPopupKind.length > 0
                    && GlobalStates.resolveOutputName(GlobalStates.abyssPopupTargetOutput,[]) === name))
    }
    function outputInsets(name, reservation = false) {
        const live=outputWindows.instances.find(window=>window?.outputName===name)?.widthModuleLayer
        const legacyAutoHide = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
        const legacyPush = Boolean(Config.options?.bar?.autoHide?.pushWindows ?? false)
        const baseOpts = live?.layoutOptions ?? Object.assign({},ModuleLayout.optionsForOutput(Config.options?.abyss?.modules,name),{edgeThickness:AbyssStyle.perimeterThickness,legacyDock:ModuleLayout.legacyDockSnapshot(Config.options)})
        const options = Object.assign({}, baseOpts, {
            legacyBarAutoHide: legacyAutoHide,
            legacyBarAutoHidePushWindows: legacyPush,
            legacyDock: baseOpts.legacyDock ?? ModuleLayout.legacyDockSnapshot(Config.options),
            autoHideRevealedById: live?.autoHideRevealedById ?? ({})
        })
        const result = ModuleLayout.edgeInsetsForModules([],options,Appearance.fontSizeScale,AbyssStyle.perimeterThickness,AbyssStyle.barThickness,false)
        if (!root.barEnabledOnOutput(name)) return result
        const screen = Quickshell.screens.find(s => s.name === name)
        const vertical = !Geometry.horizontal(root.barEdge)
        const zones = Geometry.barZones((vertical ? Config.options?.bar?.verticalLayout : Config.options?.bar?.layout) ?? {},vertical,Config.options?.bar?.modules ?? {})
        const placements = live?.placements ?? ModuleLayout.resolve(Config.options?.abyss?.modules,name,ModuleLayout.seed(zones,root.barEdge,screen?.width ?? 1920,screen?.height ?? 1080),ModuleLayout.legacyDockSnapshot(Config.options))
        return ModuleLayout.edgeInsetsForModules(
            ModuleLayout.livePlacements(placements,Config.options?.abyss?.modules,false),
            options,Appearance.fontSizeScale,AbyssStyle.perimeterThickness,
            AbyssStyle.barThickness,reservation)
    }
    Connections {
        target: Quickshell
        function onScreensChanged(): void {
            const owner = root.quickNotesEditorOutput
            if (!owner) return
            if (!Quickshell.screens.some(screen =>
                    String(screen?.name ?? "") === owner))
                root.quickNotesEditorOutput = ""
        }
    }
    property bool _closingHeavyOverlays: false
    function yieldCompanionOnAllOutputs(): void {
        for (const host of (root.outputHosts ?? [])) {
            try {
                if (host && typeof host.yieldCompanion === "function")
                    host.yieldCompanion()
            } catch (_e) {}
        }
    }
    // Mutual exclusion among heavy overlays (Dashboard / Settings / Nexus / Overview)
    function closeOtherHeavyOverlays(exceptKind: string): void {
        if (root._closingHeavyOverlays)
            return
        root._closingHeavyOverlays = true
        try {
            if (exceptKind !== "dashboard" && GlobalStates.dashboardOpen)
                GlobalStates.dashboardOpen = false
            if (exceptKind !== "settings" && GlobalStates.settingsOverlayOpen)
                GlobalStates.settingsOverlayOpen = false
            if (exceptKind !== "overview" && GlobalStates.overviewOpen)
                GlobalStates.overviewOpen = false
            if (exceptKind !== "utility" && GlobalStates.cheatsheetOpen)
                GlobalStates.cheatsheetOpen = false
            if (exceptKind !== "nexus" && AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                AlisIntergration.nexus.close()
            if (exceptKind !== "files" && AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                AlisIntergration.alisFiles.close()
            if (exceptKind !== "spacedRepetition") {
                AlisIntergration.cancelPendingOverlay("spacedRepetition")
                if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
                    AlisIntergration.spacedRepetition.close()
            }
            if (exceptKind !== "localMusic") {
                AlisIntergration.cancelPendingOverlay("localMusic")
                if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
                    AlisIntergration.localMusic.close()
            }
            if (exceptKind !== "exercisesTracker") {
                AlisIntergration.cancelPendingOverlay("exercisesTracker")
                if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
                    AlisIntergration.exercisesTracker.close()
            }
            if (exceptKind !== "planner") {
                AlisIntergration.cancelPendingOverlay("planner")
                if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
                    AlisIntergration.planner.close()
            }
            root.yieldCompanionOnAllOutputs()
        } finally {
            root._closingHeavyOverlays = false
        }
    }
    Connections {
        target: GlobalStates
        function onDashboardOpenChanged(): void {
            if (GlobalStates.dashboardOpen) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("dashboard")
            }
        }
        function onSettingsOverlayOpenChanged(): void {
            if (GlobalStates.settingsOverlayOpen)
                root.closeOtherHeavyOverlays("settings")
        }
        function onWallpaperSelectorOpenChanged(): void {
            if (GlobalStates.wallpaperSelectorOpen) {
                AlisIntergration.cancelPendingOverlay("spacedRepetition")
                AlisIntergration.cancelPendingOverlay("localMusic")
                AlisIntergration.cancelPendingOverlay("exercisesTracker")
                AlisIntergration.cancelPendingOverlay("planner")
                if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                    AlisIntergration.nexus.close()
                if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                    AlisIntergration.alisFiles.close()
                if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
                    AlisIntergration.spacedRepetition.close()
                if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
                    AlisIntergration.localMusic.close()
                if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
                    AlisIntergration.exercisesTracker.close()
                if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
                    AlisIntergration.planner.close()
            }
        }
        function onWallpaperLauncherOpenChanged(): void {
            if (GlobalStates.wallpaperLauncherOpen) {
                AlisIntergration.cancelPendingOverlay("spacedRepetition")
                AlisIntergration.cancelPendingOverlay("localMusic")
                AlisIntergration.cancelPendingOverlay("exercisesTracker")
                AlisIntergration.cancelPendingOverlay("planner")
                if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                    AlisIntergration.nexus.close()
                if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                    AlisIntergration.alisFiles.close()
                if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
                    AlisIntergration.spacedRepetition.close()
                if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
                    AlisIntergration.localMusic.close()
                if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
                    AlisIntergration.exercisesTracker.close()
                if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
                    AlisIntergration.planner.close()
            }
        }
        function onCoverflowSelectorOpenChanged(): void {
            if (GlobalStates.coverflowSelectorOpen) {
                AlisIntergration.cancelPendingOverlay("spacedRepetition")
                AlisIntergration.cancelPendingOverlay("localMusic")
                AlisIntergration.cancelPendingOverlay("exercisesTracker")
                AlisIntergration.cancelPendingOverlay("planner")
                if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                    AlisIntergration.nexus.close()
                if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                    AlisIntergration.alisFiles.close()
                if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
                    AlisIntergration.spacedRepetition.close()
                if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
                    AlisIntergration.localMusic.close()
                if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
                    AlisIntergration.exercisesTracker.close()
                if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
                    AlisIntergration.planner.close()
            }
        }
        function onOverviewOpenChanged(): void {
            if (GlobalStates.overviewOpen) {
                GlobalStates.clipboardOpen = false
                root.closeOtherHeavyOverlays("overview")
            }
        }
        function onClipboardOpenChanged(): void {
            if (GlobalStates.clipboardOpen) {
                GlobalStates.abyssClipboardTargetOutput = GlobalStates.resolveOutputName("",[])
                GlobalStates.overviewOpen = false
            }
        }
    }
    Connections {
        target: AlisIntergration.nexus
        ignoreUnknownSignals: true
        function _handleOverlayEntry(): void {
            if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("nexus")
            }
        }
        function onTargetChanged(): void { _handleOverlayEntry() }
        function onIsOpenChanged(): void { _handleOverlayEntry() }
        function onOverlayModeChanged(): void { _handleOverlayEntry() }
    }
    Connections {
        target: AlisIntergration.alisFiles
        ignoreUnknownSignals: true
        function _handleOverlayEntry(): void {
            if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true)) {
                const preferSettingsOutput = Boolean(AlisIntergration.alisFiles?.portalActive)
                    && GlobalStates.settingsOverlayOpen
                    && String(GlobalStates.settingsOverlayPresentationOutput ?? "").length > 0
                root.largeTargetOutput = GlobalStates.resolveOutputName(
                    preferSettingsOutput ? GlobalStates.settingsOverlayPresentationOutput : "", [])
                if (!Boolean(AlisIntergration.alisFiles?.portalActive))
                    root.closeOtherHeavyOverlays("files")
                else
                    root.yieldCompanionOnAllOutputs()
            }
        }
        function onTargetChanged(): void { _handleOverlayEntry() }
        function onIsOpenChanged(): void { _handleOverlayEntry() }
        function onOverlayModeChanged(): void { _handleOverlayEntry() }
        function onPortalActiveChanged(): void { _handleOverlayEntry() }
    }
    Connections {
        target: AlisIntergration
        ignoreUnknownSignals: true
        function onNexusOpeningOverlayChanged(): void {
            if (AlisIntergration.nexusOpeningOverlay) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("nexus")
            }
        }
        function onAlisFilesOpeningOverlayChanged(): void {
            if (AlisIntergration.alisFilesOpeningOverlay) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("files")
            }
        }
        function onSpacedRepetitionOpeningOverlayChanged(): void {
            if (AlisIntergration.spacedRepetitionOpeningOverlay) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("spacedRepetition")
            }
        }
        function onLocalMusicOpeningOverlayChanged(): void {
            if (AlisIntergration.localMusicOpeningOverlay) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("localMusic")
            }
        }
        function onExercisesTrackerOpeningOverlayChanged(): void {
            if (AlisIntergration.exercisesTrackerOpeningOverlay) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("exercisesTracker")
            }
        }
        function onPlannerOpeningOverlayChanged(): void {
            if (AlisIntergration.plannerOpeningOverlay) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("planner")
            }
        }
    }
    Connections {
        target: AlisIntergration.spacedRepetition
        ignoreUnknownSignals: true
        function _handleOverlayEntry(): void {
            if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("spacedRepetition")
            }
        }
        function onTargetChanged(): void { _handleOverlayEntry() }
        function onIsOpenChanged(): void { _handleOverlayEntry() }
        function onOverlayModeChanged(): void { _handleOverlayEntry() }
    }
    Connections {
        target: AlisIntergration.localMusic
        ignoreUnknownSignals: true
        function _handleOverlayEntry(): void {
            if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("localMusic")
            }
        }
        function onTargetChanged(): void { _handleOverlayEntry() }
        function onIsOpenChanged(): void { _handleOverlayEntry() }
        function onOverlayModeChanged(): void { _handleOverlayEntry() }
    }
    Connections {
        target: AlisIntergration.exercisesTracker
        ignoreUnknownSignals: true
        function _handleOverlayEntry(): void {
            if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("exercisesTracker")
            }
        }
        function onTargetChanged(): void { _handleOverlayEntry() }
        function onIsOpenChanged(): void { _handleOverlayEntry() }
        function onOverlayModeChanged(): void { _handleOverlayEntry() }
    }
    Connections {
        target: AlisIntergration.planner
        ignoreUnknownSignals: true
        function _handleOverlayEntry(): void {
            if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("planner")
            }
        }
        function onTargetChanged(): void { _handleOverlayEntry() }
        function onIsOpenChanged(): void { _handleOverlayEntry() }
        function onOverlayModeChanged(): void { _handleOverlayEntry() }
    }
    AbyssOsdController {}
    // Diagnostic only: no input mutations, popup leases, or timers. The
    // single read-only IPC snapshot is deliberately tied to the production
    // PanelWindow, not an isolated hover fixture.
    function hoverProbeSnapshot(): string {
        const outputs = []
        for (const host of (root.outputHosts ?? [])) {
            try {
                outputs.push(host?.hoverProbeOutput ? host.hoverProbeOutput()
                    : { unavailable: true })
            } catch (error) {
                outputs.push({ probeError: String(error) })
            }
        }
        return JSON.stringify({
            timestamp: Date.now(),
            family: String(Config.options?.panelFamily ?? ""),
            shellEntryReady: GlobalStates.shellEntryReady,
            deferredPanelsReady: GlobalStates.deferredPanelsReady,
            compositorNiri: CompositorService.isNiri,
            outputCount: outputs.length,
            outputs: outputs
        })
    }
    // Read-only, on-demand diagnostic for Dashboard Escape ownership.
    // It never changes focus, edits data, or installs a background timer.
    IpcHandler {
        target: "dashboardEscProbe"
        function snapshot(): string {
            return JSON.stringify({
                timestamp: Date.now(),
                family: String(Config.options?.panelFamily ?? ""),
                outputs: (root.outputHosts ?? []).map(host =>
                    host?.dashboardEscapeProbe ? host.dashboardEscapeProbe()
                        : {unavailable: true})
            })
        }
    }
    IpcHandler {
        target: "abyssHoverProbe"
        function snapshot(): string { return root.hoverProbeSnapshot() }
        // Opt-in bounded present-interval capture. No sampling timer or
        // telemetry workload exists until explicitly requested over IPC.
        function startFrames(): string {
            return JSON.stringify((root.outputHosts ?? []).map(host =>
                host?.startFrameProbe ? host.startFrameProbe()
                    : {unavailable:true}))
        }
        function stopFrames(): string {
            return JSON.stringify((root.outputHosts ?? []).map(host =>
                host?.stopFrameProbe ? host.stopFrameProbe()
                    : {unavailable:true}))
        }
        // One-shot diagnostic experiment: request a compositor input-mask
        // rebuild without remounting Abyss or changing any configuration.
        // Do not use as an automatic startup workaround: first determine
        // whether this alone restores native pointer delivery.
        function swapMask(): string {
            const results = []
            for (const host of (root.outputHosts ?? [])) {
                try {
                    results.push(host?.hoverProbeSwapMask
                        ? host.hoverProbeSwapMask()
                        : { unavailable: true })
                } catch (e) { results.push({ error: String(e) }) }
            }
            return JSON.stringify({ diagnostic: "identity-swap", outputs: results })
        }
        function remapWindow(): string {
            const results = []
            for (const host of (root.outputHosts ?? [])) {
                try {
                    results.push(host?.hoverProbeRemapWindow
                        ? host.hoverProbeRemapWindow()
                        : { unavailable: true })
                } catch (e) { results.push({ error: String(e) }) }
            }
            return JSON.stringify({ diagnostic: "one-shot-remap", outputs: results })
        }
        function refreshMask(): string {
            const results = []
            for (const host of (root.outputHosts ?? [])) {
                try {
                    results.push(host?.hoverProbeRefreshMask
                        ? host.hoverProbeRefreshMask()
                        : { unavailable: true })
                } catch (error) {
                    results.push({ error: String(error) })
                }
            }
            return JSON.stringify({ timestamp: Date.now(),
                experimentalOneShot: true, outputs: results })
        }
    }
    Component.onCompleted: {
        GlobalStates.abyssPerimeterActive = true
        Notifications.ensureInitialized()
    }
    Component.onDestruction: {
        GlobalStates.abyssPerimeterActive = false
    }
    Variants {
        id: outputWindows
        model: Quickshell.screens
        PanelWindow {
            id: window
            property alias widthModuleLayer: bar
            objectName:"abyssOutputHost_"+modelData.name
            required property var modelData
            readonly property string outputName: modelData?.name ?? ""
            readonly property real effectiveDisplayScale: {
                const niriScale = Number(NiriService.displayScales?.[window.outputName] ?? NiriService.outputs?.[window.outputName]?.logical?.scale ?? 0)
                if (Number.isFinite(niriScale) && niriScale > 0)
                    return niriScale
                const winDpr = Number(window.devicePixelRatio ?? 0)
                if (Number.isFinite(winDpr) && winDpr > 0)
                    return winDpr
                const scrDpr = Number(window.screen?.devicePixelRatio ?? 0)
                if (Number.isFinite(scrDpr) && scrDpr > 0)
                    return scrDpr
                const mdDpr = Number(window.modelData?.devicePixelRatio ?? 0)
                return (Number.isFinite(mdDpr) && mdDpr > 0) ? mdDpr : 1.0
            }
            readonly property bool nativeFieldReady: field.ready
            property bool _probeMaskProxy: false
            property bool _probeUnmapped: false
            // Quiescent by default: these fields are only touched by the
            // abyssHoverProbe.startFrames/stopFrames diagnostic IPC.
            property bool _frameProbeEnabled: false
            // Date.now() is epoch milliseconds (~1.8e12), far beyond QML
            // int's 32-bit range. A wrapped previous timestamp produces
            // fictitious trillion-millisecond frame intervals.
            property real _frameProbePreviousMs: 0
            property var _frameProbeIntervals: []
            // Bounded, opt-in traces of slow intervals. The per-frame hot path
            // reads existing clock/array state only; surface-state snapshots
            // are taken ONLY if an interval actually exceeds 33.3ms.
            property var _frameProbeSlowEvents: []
            // Bounded frameSwapped-correlated Notification geometry samples.
            // Never sample text, icons, filenames, processes or pixels.
            property var _frameProbeNotificationFrames: []
            property int _frameProbeNotificationFrameLimit: 160
            property int _frameProbeNotificationDropped: 0
            property real _frameProbePreviousNotificationProgress: 0
            property int _frameProbeNotificationRecordChanges: 0
            property int _frameProbeFieldRecordChanges: 0
            property int _frameProbeAllocatorChanges: 0
            property int _frameProbePrevNotificationRecordChanges: 0
            property int _frameProbePrevFieldRecordChanges: 0
            property int _frameProbePrevAllocatorChanges: 0
            // Cheap, opt-in presence/motion counters: if every Panel is zero
            // through the entire six-second window, slow frames cannot be
            // attributed to an observed Panel animation. Never run at idle.
            property var _frameProbePreviousPanelProgress: null
            property int _frameProbePanelNonzeroFrames: 0
            property int _frameProbePanelChangedFrames: 0
            property int _frameProbePopupOpenFrames: 0
            // Timer and frameSwapped use the same Qt event loop. Large timer
            // gaps overlapping large swap gaps suggest scheduling stalls;
            // normal timer cadence with sparse swaps suggests no render/present.
            // They are correlations, not a profiler or compositor timestamps.
            property real _frameProbeHeartbeatPrevMs: 0
            property int _frameProbeHeartbeatCount: 0
            property int _frameProbeHeartbeatOver100Ms: 0
            property real _frameProbeHeartbeatMaxMs: 0
            property var _frameProbeHeartbeatLateEvents: []
            // At most 160 ticks (~8s at 50ms). Retain the FULL opt-in
            // heartbeat chronology so a sparse frame-swapped gap can be
            // compared to actual event-loop deliveries within that gap.
            property var _frameProbeHeartbeatHistory: []
            property real _frameProbeBarPrevProgress: -1
            property int _frameProbeBarChangedFrames: 0
            function recordProbeHeartbeat(now): void {
                const previous=window._frameProbeHeartbeatPrevMs
                const intervalMs=previous > 0 ? Math.max(0,now-previous) : null
                if (window._frameProbeHeartbeatHistory.length < 160)
                    window._frameProbeHeartbeatHistory.push({
                        timestampMs:now,intervalMs:intervalMs})
                if (previous > 0) {
                    window._frameProbeHeartbeatCount++
                    window._frameProbeHeartbeatMaxMs=Math.max(
                        window._frameProbeHeartbeatMaxMs,intervalMs)
                    if (intervalMs > 100) {
                        window._frameProbeHeartbeatOver100Ms++
                        if (window._frameProbeHeartbeatLateEvents.length < 30)
                            window._frameProbeHeartbeatLateEvents.push({
                                timestampMs:now,intervalMs:intervalMs})
                    }
                }
                window._frameProbeHeartbeatPrevMs=now
            }
            function startFrameProbe(): var {
                window._frameProbeIntervals = []
                window._frameProbeSlowEvents = []
                window._frameProbeNotificationFrames = []
                window._frameProbeNotificationDropped = 0
                window._frameProbePreviousNotificationProgress = 0
                window._frameProbeNotificationRecordChanges = 0
                window._frameProbeFieldRecordChanges = 0
                window._frameProbeAllocatorChanges = 0
                window._frameProbePrevNotificationRecordChanges = 0
                window._frameProbePrevFieldRecordChanges = 0
                window._frameProbePrevAllocatorChanges = 0
                window._frameProbePreviousPanelProgress = null
                window._frameProbePanelNonzeroFrames = 0
                window._frameProbePanelChangedFrames = 0
                window._frameProbePopupOpenFrames = 0
                window._frameProbeHeartbeatPrevMs = 0
                window._frameProbeHeartbeatCount = 0
                window._frameProbeHeartbeatOver100Ms = 0
                window._frameProbeHeartbeatMaxMs = 0
                window._frameProbeHeartbeatLateEvents = []
                window._frameProbeHeartbeatHistory = []
                window._frameProbeBarPrevProgress = -1
                window._frameProbeBarChangedFrames = 0
                window._frameProbePreviousMs = 0
                window._frameProbeEnabled = true
                return {output:window.outputName,started:true,maxIntervals:600,
                    notificationFrameLimit:window._frameProbeNotificationFrameLimit}
            }
            function stopFrameProbe(): var {
                window._frameProbeEnabled = false
                const intervals=window._frameProbeIntervals.slice()
                intervals.sort((a,b)=>a-b)
                const n=intervals.length
                const percentile=p=>n ? intervals[Math.min(n-1,
                    Math.max(0,Math.ceil(n*p)-1))] : null
                const sum=intervals.reduce((a,b)=>a+b,0)
                return {
                    output:window.outputName,
                    sample:"QQuickWindow frameSwapped wall-clock intervals (ms)",
                    count:n,exhausted:n>=600,
                    min:n?intervals[0]:null,
                    p50:percentile(.5),p95:percentile(.95),
                    p99:percentile(.99),max:n?intervals[n-1]:null,
                    mean:n?sum/n:null,
                    over16ms:intervals.filter(ms=>ms>16.7).length,
                    over33ms:intervals.filter(ms=>ms>33.3).length,
                    idleGapsOver100ms:intervals.filter(ms=>ms>100).length,
                    slowEvents:window._frameProbeSlowEvents.slice(),
                    notificationFrames:window._frameProbeNotificationFrames.slice(),
                    notificationFramesDropped:window._frameProbeNotificationDropped,
                    notificationFrameLimit:window._frameProbeNotificationFrameLimit,
                    notificationRecordUpdates:window._frameProbeNotificationRecordChanges,
                    fieldRecordUpdates:window._frameProbeFieldRecordChanges,
                    allocatorUpdates:window._frameProbeAllocatorChanges,
                    panelNonzeroFrames:window._frameProbePanelNonzeroFrames,
                    panelProgressChangedFrames:window._frameProbePanelChangedFrames,
                    popupOpenFrames:window._frameProbePopupOpenFrames,
                    barProgressChangedFrames:window._frameProbeBarChangedFrames,
                    heartbeatSampleCount:window._frameProbeHeartbeatCount,
                    heartbeatOver100Ms:window._frameProbeHeartbeatOver100Ms,
                    heartbeatMaxIntervalMs:window._frameProbeHeartbeatMaxMs,
                    heartbeatLateEvents:window._frameProbeHeartbeatLateEvents.slice(),
                    heartbeatHistory:window._frameProbeHeartbeatHistory.slice(),
                    heartbeatHistoryExhausted:window._frameProbeHeartbeatHistory.length>=160,
                    caveat:"swap wall-clock gaps include idle gaps; 50ms Qt timer lateness is only event-loop correlation, not GPU/compositor proof"
                }
            }
            // Signal counts are enabled only during explicit IPC capture.
            // No Date.now() calls are placed inside geometry bindings.
            Connections {
                target: notification
                enabled: window._frameProbeEnabled
                function onRecordChanged(): void {
                    window._frameProbeNotificationRecordChanges++
                }
            }
            Connections {
                target: liquid
                enabled: window._frameProbeEnabled
                function onRecordsChanged(): void {
                    window._frameProbeFieldRecordChanges++
                }
                function onBodyPlacementsChanged(): void {
                    window._frameProbeAllocatorChanges++
                }
            }
            function recordProbeNotificationFrame(now, intervalMs): void {
                const progress=Number(notification.progress ?? 0)
                const active=Boolean(notification.visualResident)
                    || progress > .001
                    || window._frameProbePreviousNotificationProgress > .001
                const geometryDelta=window._frameProbeNotificationRecordChanges
                    -window._frameProbePrevNotificationRecordChanges
                const fieldDelta=window._frameProbeFieldRecordChanges
                    -window._frameProbePrevFieldRecordChanges
                const allocatorDelta=window._frameProbeAllocatorChanges
                    -window._frameProbePrevAllocatorChanges
                if (active) {
                    const trace=window._frameProbeNotificationFrames
                    if (trace.length < window._frameProbeNotificationFrameLimit) {
                        trace.push({
                            timestampMs:now, intervalMs:intervalMs,
                            progress:progress,
                            progressDelta:progress-window._frameProbePreviousNotificationProgress,
                            paintDepth:Number(notification.record?.depth ?? 0),
                            targetDepth:Number(notification.targetRecord?.depth ?? 0),
                            visualInward:Number(notification.visualPlacementInward ?? 0),
                            pyramidActive:Boolean(notification.pyramidPresentationActive),
                            pyramidClosing:Boolean(notification.pyramidClosing),
                            pyramidReopening:Boolean(notification.pyramidReopening),
                            recordingVisible:Boolean(recording.visualResident),
                            notificationRecordChanges:geometryDelta,
                            fieldRecordChanges:fieldDelta,
                            allocatorChanges:allocatorDelta,
                            fieldRecordCount:Number(liquid.records?.length ?? 0)
                        })
                    } else window._frameProbeNotificationDropped++
                }
                window._frameProbePreviousNotificationProgress=progress
                window._frameProbePrevNotificationRecordChanges
                    =window._frameProbeNotificationRecordChanges
                window._frameProbePrevFieldRecordChanges
                    =window._frameProbeFieldRecordChanges
                window._frameProbePrevAllocatorChanges
                    =window._frameProbeAllocatorChanges
            }
            Timer {
                id: frameHeartbeat
                interval: 50
                repeat: true
                running: window._frameProbeEnabled
                onTriggered: window.recordProbeHeartbeat(Date.now())
            }
            Connections {
                target: field.Window.window
                enabled: window._frameProbeEnabled
                function onFrameSwapped(): void {
                    const now=Date.now()
                    // Five reused numeric state reads per sampled frame;
                    // this instrumentation is off unless startFrames ran.
                    const panels=[
                        Number(leftPanel.progress ?? 0),
                        Number(rightPanel.progress ?? 0),
                        Number(dashboardBody.progress ?? 0),
                        Number(settings.progress ?? 0)
                    ]
                    if (panels.some(value=>value>0.001))
                        window._frameProbePanelNonzeroFrames++
                    const previous=window._frameProbePreviousPanelProgress
                    if (previous && panels.some((value,i)=>Math.abs(value-previous[i])>0.001))
                        window._frameProbePanelChangedFrames++
                    window._frameProbePreviousPanelProgress=panels
                    if (liquid.popupsOpen) window._frameProbePopupOpenFrames++
                    const currentBarProgress=Number(window.barProgress ?? 0)
                    if (window._frameProbeBarPrevProgress >= 0
                            && Math.abs(currentBarProgress
                                - window._frameProbeBarPrevProgress) > 0.001)
                        window._frameProbeBarChangedFrames++
                    window._frameProbeBarPrevProgress=currentBarProgress
                    if (window._frameProbePreviousMs > 0
                            && window._frameProbeIntervals.length < 600) {
                        const intervalMs = Math.max(0,now-window._frameProbePreviousMs)
                        window._frameProbeIntervals.push(intervalMs)
                        if (intervalMs > 33.3
                                && window._frameProbeSlowEvents.length < 40) {
                            // Occurs only for slow intervals, not every frame.
                            // Correlation hints, not compositor present proof.
                            window._frameProbeSlowEvents.push({
                                timestampMs:now, intervalMs:intervalMs,
                                barVisible:Boolean(bar.visible),
                                barProgress:Number(window.barProgress ?? 0),
                                liquidPopupsOpen:Boolean(liquid.popupsOpen),
                                popupMotion:liquid.popupSlots.filter(slot=>slot?.popup)
                                    .map(slot=>({
                                        kind:String(slot.popup?._liquidAnchor?.kind ?? ""),
                                        revealProgress:Number(slot.popup?.revealProgress ?? 0),
                                        requestedVisible:Boolean(slot.popup?.requestedVisible)
                                    })),
                                leftPanelProgress:leftPanel.progress,
                                rightPanelProgress:rightPanel.progress,
                                dashboardProgress:dashboardBody.progress,
                                settingsProgress:settings.progress
                            })
                        }
                    }
                    window.recordProbeNotificationFrame(now,
                        window._frameProbePreviousMs > 0
                            ? Math.max(0,now-window._frameProbePreviousMs)
                            : null)
                    window._frameProbePreviousMs=now
                    if (window._frameProbeIntervals.length >= 600)
                        window._frameProbeEnabled=false
                }
            }
            Timer {
                id: probeRemapTimer
                interval: 260
                repeat: false
                onTriggered: window._probeUnmapped = false
            }
            function _probeNormalIdle(): bool {
                return window.presented && !window.editorOpen && field.ready
                    && !liquid.activeDialog && !utility.open
                    && !window.overviewDragging
            }
            function hoverProbeSwapMask(): var {
                if (!window._probeNormalIdle())
                    return { output: window.outputName, skipped: true,
                        reason: "not normal idle" }
                window._probeMaskProxy = !window._probeMaskProxy
                return { output: window.outputName, skipped: false,
                    maskProxy: window._probeMaskProxy }
            }
            function hoverProbeRemapWindow(): var {
                if (!window._probeNormalIdle() || window._probeUnmapped)
                    return { output: window.outputName, skipped: true,
                        reason: "not safe to remap" }
                window._probeUnmapped = true
                probeRemapTimer.restart()
                return { output: window.outputName, skipped: false,
                    remapDurationMs: 260 }
            }
            // Diagnostic only: force a one-shot Region.changed notification
            // while preserving the same mapped PanelWindow, layer and family.
            // This is not an automatically scheduled fix.
            function hoverProbeRefreshMask(): var {
                if (!window.presented || window.editorOpen || !field.ready
                        || liquid.activeDialog || utility.open
                        || window.overviewDragging)
                    return { output: window.outputName,
                        skipped: true, reason: "mask mode not normal idle" }
                let count = 0
                for (const region of (bar.inputRegions ?? [])) {
                    if (region) {
                        region.changed()
                        count++
                    }
                }
                nativeInputMask.changed()
                return { output: window.outputName, skipped: false,
                    regionSignals: count, barVisible: bar.visible,
                    fieldReady: field.ready,
                    popupOpen: liquid.popupsOpen }
            }
            // This function is evaluated only by abyssHoverProbe.snapshot.
            // Read-only hit test of the current Perimeter pointer coordinates.
            // Source anchor QQuickWindow scene coordinates are NOT passed here.
            // Only valid when the existing hosted HoverHandler has a point;
            // null after leave is intentionally not treated as (0,0).
            function hoverProbeGeometry(host, scenePoint): var {
                if (!host) return null
                const bounds=host.inputBounds
                const raw=host.rawPresentationRecord?.surface ?? null
                const joined=host.record?.surface ?? null
                const strips=host.connectionRects ?? []
                const rect=r=>r ? {x:r.x,y:r.y,w:r.width,h:r.height} : null
                return {
                    edge:String(host.edge ?? ""),
                    joinedEdge:String(host.joinedEdge ?? ""),
                    outputWidth:window.width,
                    outputHeight:window.height,
                    connectionInsets:host.connectionInsets ?? null,
                    sourceBounds:rect(host.connectionSourceRect),
                    sourceBridge:rect(host.sourceBridge),
                    rawSurface:rect(raw),
                    joinedSurface:rect(joined),
                    pointHit:scenePoint ? {
                        inInputBounds:Geometry.rectContains(bounds,
                            scenePoint.x,scenePoint.y),
                        inSourceBridge:Geometry.rectContains(host.sourceBridge,
                            scenePoint.x,scenePoint.y),
                        inShoulderStrip:strips.some(r=>Geometry.rectContains(r,
                            scenePoint.x,scenePoint.y)),
                        inSourceRegion:(host.controller?.sourceInputRegions ?? [])
                            .some(r=>Geometry.rectContains(r,scenePoint.x,scenePoint.y)),
                        inRawSurfaceBounds:Geometry.rectContains(raw,
                            scenePoint.x,scenePoint.y)
                    } : null
                }
            }
            // No perpetual logging, pointer handlers or geometry changes.
            function hoverProbeOutput(): var {
                const modules = []
                for (const id of (bar.moduleIds ?? [])) {
                    const item = bar.itemForId(id)
                    if (!item) {
                        modules.push({ id: String(id), constructed: false })
                        continue
                    }
                    const region = item.inputRegion
                    const popup = item.companionPopup
                    modules.push({
                        id: String(id),
                        kind: String(item.kind ?? ""),
                        constructed: true,
                        visible: Boolean(item.visible),
                        enabled: Boolean(item.enabled),
                        hovered: Boolean(item.hovered),
                        featureHovered: item.feature?.hovered ?? null,
                        featureContainsMouse: item.feature?.containsMouse ?? null,
                        rect: { x: item.x, y: item.y, w: item.width, h: item.height },
                        input: region ? { x: region.x, y: region.y,
                            w: region.width, h: region.height } : null,
                        popup: popup ? {
                            anchorReady: Boolean(popup._anchorReady),
                            liquidOwner: Boolean(popup._liquidAnchor),
                            liquidControllerMatches: popup._liquidController === liquid,
                            windowBound: Boolean(popup._anchorWindow),
                            screenBound: Boolean(popup._anchorScreen),
                            moduleHoverActive: Boolean(popup.moduleHoverActive),
                            anchorHover: Boolean(popup._anchorHover?.hovered),
                            requestedVisible: Boolean(popup.requestedVisible),
                            presentationActive: Boolean(popup.presentationActive),
                            hosted: popup._hostedController === liquid
                        } : null
                    })
                }
                return {
                    output: window.outputName,
                    windowVisible: Boolean(window.visible),
                    presented: Boolean(window.presented),
                    editorOpen: Boolean(window.editorOpen),
                    fullscreenCovered: Boolean(window.fullscreenCovered),
                    fieldReady: Boolean(field.ready),
                    framePresented: Boolean(field.framePresented),
                    barVisible: Boolean(bar.visible),
                    barEnabled: Boolean(bar.enabled),
                    barOnOutput: root.barOnOutput(window.outputName),
                    barEditing: Boolean(bar.editing),
                    barHover: Boolean(barHover.hovered),
                    probeMaskProxy: window._probeMaskProxy,
                    probeUnmapped: window._probeUnmapped,
                    barInputRegionCount: bar.inputRegions.length,
                    editorRegionCount: editorLoader.item?.regions?.length ?? 0,
                    liquidPresented: Boolean(liquid.presented),
                    liquidPopupsOpen: Boolean(liquid.popupsOpen),
                    // Read only on explicit IPC snapshot: distinguish lost
                    // source hover, lost body hover, a visible compositor
                    // mask, and a timed semantic retract. Never log each
                    // frame or force a repaint while diagnosing.
                    barPopupHoverLease: GlobalStates.barPopupHoverHeld(window.outputName),
                    popupSlots: liquid.popupSlots.map((slot,index) => {
                        if (!slot) return null
                        const p=slot.popup
                        const host=liquid._popupHost(index)
                        const bounds=host?.inputBounds ?? null
                        const content=host?.record?.content ?? null
                        return {
                            kind:String(p?._liquidAnchor?.kind ?? ""),
                            order:slot.order,
                            active:Boolean(p?.presentationActive),
                            requestedVisible:Boolean(p?.requestedVisible),
                            semanticHold:Boolean(p?._liquidSemanticHold),
                            lingerVisible:Boolean(p?._lingerVisible),
                            // Read-only ownership inputs help distinguish
                            // actual hover loss from configured grace holds.
                            humanVisibleRequest:Boolean(p?.humanVisibleRequest),
                            rawVisibleRequest:Boolean(p?._rawVisibleRequest),
                            hoverActivates:Boolean(p?.hoverActivates),
                            notificationHover: String(p?._liquidAnchor?.kind ?? "") === "notificationCenter"
                                ? {
                                    anchorHovered:Boolean(p?._anchorHovered),
                                    entryBridgeHeld:Boolean(p?.entryBridgeHeld),
                                    exitGraceHeld:Boolean(p?.exitGraceHeld),
                                    hoverLeaseRequested:Boolean(p?.hoverLeaseRequested),
                                    hoverSessionArmed:Boolean(p?.hoverSessionArmed),
                                    hoverAllowed:Boolean(p?.hoverAllowed),
                                    explicitForThisOutput:Boolean(p?.explicitForThisOutput)
                                  } : null,
                            moduleHover:Boolean(p?.moduleHoverActive),
                            anchorHover:Boolean(p?._anchorHover?.hovered),
                            // These points are each local to THEIR OWN
                            // QQuickWindow. Never compare corner-source
                            // coordinates directly to Perimeter coordinates.
                            anchorScenePoint:p?._anchorHover?.hoverProbeScenePoint ?? null,
                            bodyHover:Boolean(p?._bodyHovered),
                            contentHover:Boolean(p?._contentHovered),
                            contentScenePoint:host?.hoverProbeContentScenePoint ?? null,
                            hoverGeometry:window.hoverProbeGeometry(host,
                                host?.hoverProbeContentScenePoint ?? null),
                            hosted:p?._hostedController === liquid,
                            bodyAcceptsInput:Boolean(host?.acceptsInput),
                            bodyReady:Boolean(host?.ready),
                            hoverParentEnabled:Boolean(host?.hoverParent?.enabled),
                            nativeRegionRegistered:Boolean(host?.nativeInputRegion
                                && liquid.nativeInputRegions.includes(host.nativeInputRegion)),
                            stripCount:host?.connectionRects?.length ?? 0,
                            bounds:bounds ? {x:bounds.x,y:bounds.y,
                                w:bounds.width,h:bounds.height} : null,
                            content:content ? {x:content.x,y:content.y,
                                w:content.width,h:content.height} : null
                        }
                    }),
                    // NOTIF-I01/I02: sampled only on explicit opt-in IPC.
                    // No notification text, filename, image, process command,
                    // screenshot pixels or other user contents are exposed.
                    notificationPresentation:{
                        toastCount:Notifications.popupList.length,
                        inhibited:Boolean(Notifications.popupInhibited),
                        recording:Boolean(RecorderStatus.isRecording),
                        centerOpen:Boolean(GlobalStates.notificationCenterOpen),
                        toastOpen:Boolean(notification.open),
                        toastResident:Boolean(notification.visualResident),
                        toastRevealProgress:Number(notification.progress ?? 0),
                        toastEdge:String(notification.edge ?? ""),
                        toastSpan:Number(notification.span ?? 0),
                        toastDepth:Number(notification.depth ?? 0),
                        toastPaintDepth:Number(notification.record?.depth ?? 0),
                        toastTargetDepth:Number(notification.targetRecord?.depth ?? 0),
                        toastAlong:Number(notification.along ?? 0),
                        toastDesiredHeight:Number(notification.contentItem.item?.desiredHeight ?? 0),
                        toastMeasuredHeight:Number(notification.contentItem.item?.measuredPopupHeight ?? 0),
                        toastLayoutReady:Boolean(notification.contentItem.item?.popupLayoutReady)
                    },
                    genericPopup:{
                        activeKind:String(popup.activeKind ?? ""),
                        desiredKind:String(popup.desiredKind ?? ""),
                        resident:Boolean(popup.resident),
                        requestedOpen:Boolean(popup.requestedOpen),
                        progress:Number(popup.progress ?? 0),
                        inputBounds:{x:popup.inputBounds.x,y:popup.inputBounds.y,
                            w:popup.inputBounds.width,h:popup.inputBounds.height},
                        triggerHover:Boolean(popup.contentItem.item?.triggerHovered),
                        anchorScenePoint:popup.contentItem.item?.triggerHovered && barHover.hovered
                            ? ({x:barHover.point.scenePosition.x,y:barHover.point.scenePosition.y}) : null,
                        contentScenePoint:popup.contentItem.item?.hoverProbePoint?.() ?? null,
                        focusHeld:Boolean(popup.contentItem.item?.editorFocusHeld)
                    },
                    modules: modules
                }
            }
            function presentation(kind) { return Presentation.resolve(Config.options?.abyss?.positions,kind,outputName) }
            function popupModuleKind(kind): string {
                const k = String(kind ?? "")
                if (k === "utilities") return "utilButtons"
                if (k === "wifi" || k === "bluetooth" || k === "tray") return "tray"
                if (k === "launcher") return "distroIcon"
                if (k === "calendar") return "clock"
                if (k === "dockAppMenu") return "dock"
                if (["clock","resources","battery","media","weather","workspaces","timer","shellUpdate","dock","notesTimers","notificationActivity"].includes(k))
                    return k
                return ""
            }
            function popupSourceModule(kind,edge,along,allowAnyEdge = false) {
                if (kind === "dockAppMenu" && GlobalStates.abyssDockMenuModuleId.length > 0 && bar.visible) {
                    const exactDock = bar.itemForId(GlobalStates.abyssDockMenuModuleId)
                    if (exactDock && exactDock.visible && (exactDock.inputRegion || exactDock.cornerWrap))
                        return exactDock
                }
                const moduleKind=popupModuleKind(kind)
                if (!moduleKind || !bar.visible) return null
                let fallback = null
                let bestDist = Infinity
                let anyEdgeFallback = null
                for (const id of bar.moduleIds) {
                    const module=bar.itemForId(id),g=module?.geometry
                    if (module?.kind!==moduleKind || !module.visible || !g) continue
                    if (!anyEdgeFallback && (module.inputRegion || module.cornerWrap))
                        anyEdgeFallback = module
                    const edgeMatches = g.edge===edge
                        || (module.cornerWrap===true && (g.wrapCorner ?? "").toLowerCase().includes(edge))
                    if (!edgeMatches) continue
                    if (Math.abs(g.along+g.span/2-along)<.5 && (module.inputRegion || module.cornerWrap))
                        return module
                    const d = Math.abs(g.along+g.span/2-along)
                    if (d < bestDist && (module.inputRegion || module.cornerWrap)) {
                        bestDist = d
                        fallback = module
                    }
                }
                return fallback ?? (allowAnyEdge ? anyEdgeFallback : null)
            }
            function _joinedIslandArmRect(source, edge): rect {
                if (!source || source.joinedInIsland !== true)
                    return Qt.rect(0, 0, 0, 0)
                if (source.joinedIslandCornerWrap === true) {
                    const arm = Geometry.horizontal(edge)
                        ? source.joinedIslandHorizontalRect
                        : source.joinedIslandVerticalRect
                    if (arm && arm.width > 0 && arm.height > 0)
                        return arm
                }
                const j = source.joinedIslandRect
                return (j && j.width > 0 && j.height > 0) ? j : Qt.rect(0, 0, 0, 0)
            }
            function popupSourceRect(kind,edge,along): rect {
                const m=popupSourceModule(kind,edge,along)
                if (!m) return Qt.rect(0,0,0,0)
                if (m.cornerWrap === true) {
                    const arm = Geometry.horizontal(edge)
                        ? m.geometry?.wrapHorizontalRect
                        : m.geometry?.wrapVerticalRect
                    if (arm && arm.width > 0 && arm.height > 0)
                        return Qt.rect(arm.x, arm.y, arm.width, arm.height)
                    return Qt.rect(m.x, m.y, m.width, m.height)
                }
                const r=m.inputRegion
                const hasRegion = r && r.width > 0 && r.height > 0
                const bx = hasRegion ? r.x : m.x
                const by = hasRegion ? r.y : m.y
                const bw = hasRegion ? r.width : m.width
                const bh = hasRegion ? r.height : m.height
                if (!(bw > 0 && bh > 0)) return Qt.rect(0,0,0,0)
                const j = window._joinedIslandArmRect(m, edge)
                if (j.width > 0 && j.height > 0) {
                    return Geometry.horizontal(edge)
                        ? Qt.rect(bx, j.y, bw, j.height)
                        : Qt.rect(j.x, by, j.width, bh)
                }
                return Qt.rect(bx, by, bw, bh)
            }
            function popupSourcePillRect(kind,edge,along): rect {
                const m=popupSourceModule(kind,edge,along)
                if (!m) return Qt.rect(0,0,0,0)
                if (m.cornerWrap === true) {
                    const jArm = window._joinedIslandArmRect(m, edge)
                    if (jArm.width > 0 && jArm.height > 0)
                        return jArm
                    const arm = Geometry.horizontal(edge)
                        ? m.geometry?.wrapHorizontalRect
                        : m.geometry?.wrapVerticalRect
                    if (arm && arm.width > 0 && arm.height > 0)
                        return Qt.rect(arm.x, arm.y, arm.width, arm.height)
                    return Qt.rect(m.x, m.y, m.width, m.height)
                }
                const j = window._joinedIslandArmRect(m, edge)
                if (j.width > 0 && j.height > 0)
                    return j
                if (m.width > 0 && m.height > 0)
                    return Qt.rect(m.x, m.y, m.width, m.height)
                const r=m.inputRegion
                return r ? Qt.rect(r.x,r.y,r.width,r.height) : Qt.rect(0,0,0,0)
            }
            function positionEdge(kind,fallback) { return Presentation.edge(presentation(kind),fallback) }
            function positionAlong(kind,edge,span,fallback) { return Presentation.along(presentation(kind),edge,span,width,height,fallback,nativeInsets) }
            function sidebarAlong(kind,edge,span) {
                const pos=presentation(kind)
                const center=((Geometry.horizontal(edge) ? width : height)-span)/2
                const fallback=pos?.joinCorner===true && (!pos?.alignment || pos.alignment==="source")
                    ? ((Geometry.horizontal(edge) ? nativeInsets.left : nativeInsets.top) ?? 16)
                    : center
                // Center is physical-output centering. Unequal Edge thickness
                // must not shift a Sidebar; explicit start/end/custom stay saved.
                return pos?.alignment === "center"
                    ? center : positionAlong(kind,edge,span,fallback)
            }
            function bodyInsets(edge,along,span,ownLauncherKind = "",joinedEdge = "") {
                return ModuleLayout.clearanceInsets(nativeInsets,
                    bar.visible ? bar.clearanceDeformations : [],edge,along,span,ownLauncherKind,joinedEdge)
            }
            readonly property var viewportProfile: CF.DisplayMetrics.viewportProfile(
                window.width,
                window.height,
                window.effectiveDisplayScale
            )
            readonly property bool compactDisplay: (viewportProfile?.sizeClass ?? "") === "compact"
            readonly property bool portraitDisplay: Boolean(viewportProfile?.isPortrait)
            readonly property bool compactEditStageViewport: window.compactDisplay || window.portraitDisplay
            readonly property real compactDensityScale: Number(viewportProfile?.densityScale ?? 1.0)
            function overlayHostMetrics(hostEdge, hostPadding, spec, insetsOverride = null) {
                const ins = insetsOverride ?? window.nativeInsets ?? ({ left: 0, top: 0, right: 0, bottom: 0 })
                const cfg = (spec && typeof spec === "object") ? spec : ({})
                const horiz = Geometry.horizontal(hostEdge)
                const pad = Math.max(0, Number(hostPadding ?? 0))
                const left = Math.max(0, Number(ins.left ?? 0))
                const top = Math.max(0, Number(ins.top ?? 0))
                const right = Math.max(0, Number(ins.right ?? 0))
                const bottom = Math.max(0, Number(ins.bottom ?? 0))
                const safeAlongPad = Math.max(pad * 2, Number(cfg.alongMargin ?? 0))
                const safeCrossPad = Math.max(0, Number(cfg.crossMargin ?? 0))
                const hasLarge = cfg.largeSurface !== false
                const rawMaxCrossRatio = Number(cfg.maxCrossRatio ?? (hasLarge ? 0.92 : 0.42))
                const maxCrossRatio = Number.isFinite(rawMaxCrossRatio) && rawMaxCrossRatio > 0
                    ? Math.min(1.0, rawMaxCrossRatio)
                    : (hasLarge ? 0.92 : 0.42)
                const availW = Math.max(0, Math.floor(window.width - left - right - (horiz ? safeAlongPad : safeCrossPad)))
                const availH = Math.max(0, Math.floor(window.height - top - bottom - (horiz ? safeCrossPad : safeAlongPad)))
                const reqMaxW = cfg.maxWidth !== undefined ? Number(cfg.maxWidth) : 1680
                const reqMaxH = cfg.maxHeight !== undefined ? Number(cfg.maxHeight) : 1080
                const maxCrossW = horiz ? reqMaxW : Math.floor(availW * maxCrossRatio)
                const maxCrossH = horiz ? Math.floor(availH * maxCrossRatio) : reqMaxH
                const clamped = CF.DisplayMetrics.clampOverlaySize(window.width, window.height, ins, {
                    marginX: horiz ? safeAlongPad : safeCrossPad,
                    marginY: horiz ? safeCrossPad : safeAlongPad,
                    widthRatio: cfg.widthRatio ?? 0.90,
                    heightRatio: cfg.heightRatio ?? 0.90,
                    preferredWidth: cfg.preferredWidth,
                    preferredHeight: cfg.preferredHeight,
                    minWidth: cfg.minWidth ?? 0,
                    minHeight: cfg.minHeight ?? 0,
                    maxWidth: Math.min(reqMaxW, maxCrossW),
                    maxHeight: Math.min(reqMaxH, maxCrossH)
                })
                const span = horiz ? clamped.width : clamped.height
                const depth = horiz ? clamped.height : clamped.width
                const rawMinW = Number(cfg.minSpanWidth ?? cfg.minWidth ?? 0)
                const rawMinH = Number(cfg.minSpanHeight ?? cfg.minHeight ?? 0)
                const minSpan = Math.min(span, horiz ? Math.min(clamped.width, Math.max(0, rawMinW)) : Math.min(clamped.height, Math.max(0, rawMinH)))
                const minDepth = Math.min(depth, horiz ? Math.min(clamped.height, Math.max(0, rawMinH)) : Math.min(clamped.width, Math.max(0, rawMinW)))
                return {
                    width: clamped.width,
                    height: clamped.height,
                    availWidth: clamped.availWidth,
                    availHeight: clamped.availHeight,
                    span: span,
                    depth: depth,
                    minSpan: minSpan,
                    minDepth: minDepth
                }
            }
            function detachedIslandOverlap(edge, placedAlong, span) {
                if (!window.presented || !bar.visible)
                    return null
                return ModuleLayout.detachedIslandOverlapRect(
                    bar.renderedRecords.filter(r => bar._isRecordOrRetainedVisible(r)
                        && (!ModuleLayout.effectiveModuleAutoHide(r, bar.legacyBarAutoHide)
                            || (!bar.editing && !bar._exitingEditSnap
                                && (Boolean(bar.autoHideRevealedById[r.id])
                                    || Number(bar.autoHideProgressById[r.id] ?? 0) > 0.001)))),
                    edge, placedAlong, span, window.width, window.height, bar._deformationsOptions)
            }
            function floatingInwardParent(host) {
                if (!host || !host.floatingPopup || !host.stackedInward)
                    return null
                const hRect = host.floatingCardRect
                if (hRect.width <= 0.5 || hRect.height <= 0.5)
                    return null
                const edge = host.edge
                const horiz = Geometry.horizontal(edge)
                const peers = [recording, osd, notification, toastBody, polkitBody]
                let best = null
                let bestMetric = (edge === "top" || edge === "left") ? -1e9 : 1e9
                for (let i = 0; i < peers.length; ++i) {
                    const peer = peers[i]
                    if (!peer || peer === host || !peer.floatingPopup || peer.edge !== edge)
                        continue
                    if (!(peer.open || peer.progress > 0.25))
                        continue
                    const pRect = peer.floatingCardRect
                    if (pRect.width <= 0.5 || pRect.height <= 0.5)
                        continue
                    if (horiz) {
                        if (pRect.x >= hRect.x + hRect.width + 12 || pRect.x + pRect.width <= hRect.x - 12)
                            continue
                        if (edge === "top") {
                            const bottom = pRect.y + pRect.height
                            if (bottom <= hRect.y + 4 && bottom > bestMetric) {
                                bestMetric = bottom
                                best = { rect: pRect, radius: peer.floatingCardRadius }
                            }
                        } else {
                            if (pRect.y >= hRect.y + hRect.height - 4 && pRect.y < bestMetric) {
                                bestMetric = pRect.y
                                best = { rect: pRect, radius: peer.floatingCardRadius }
                            }
                        }
                    } else {
                        if (pRect.y >= hRect.y + hRect.height + 12 || pRect.y + pRect.height <= hRect.y - 12)
                            continue
                        if (edge === "left") {
                            const right = pRect.x + pRect.width
                            if (right <= hRect.x + 4 && right > bestMetric) {
                                bestMetric = right
                                best = { rect: pRect, radius: peer.floatingCardRadius }
                            }
                        } else {
                            if (pRect.x >= hRect.x + hRect.width - 4 && pRect.x < bestMetric) {
                                bestMetric = pRect.x
                                best = { rect: pRect, radius: peer.floatingCardRadius }
                            }
                        }
                    }
                }
                if (!best)
                    return null
                const pr = best.rect
                let srcRect = pr
                if (horiz) {
                    const ovStart = Math.max(pr.x, hRect.x)
                    const ovEnd = Math.min(pr.x + pr.width, hRect.x + hRect.width)
                    if (ovEnd - ovStart >= 4)
                        srcRect = Qt.rect(ovStart, pr.y, ovEnd - ovStart, pr.height)
                } else {
                    const ovStart = Math.max(pr.y, hRect.y)
                    const ovEnd = Math.min(pr.y + pr.height, hRect.y + hRect.height)
                    if (ovEnd - ovStart >= 4)
                        srcRect = Qt.rect(pr.x, ovStart, pr.width, ovEnd - ovStart)
                }
                return { pillRect: pr, sourceRect: srcRect, radius: best.radius }
            }
            readonly property var _activeFloatingLiquidBridges: {
                if (AbyssStyle.contentOpacity >= 0.995)
                    return []
                const out = []
                const push = (b) => { if (b && b.active && b.strength > 0.001) out.push(b) }
                push(popup.floatingLiquidBridgeInfo)
                push(osd.floatingLiquidBridgeInfo)
                push(notification.floatingLiquidBridgeInfo)
                push(toastBody.floatingLiquidBridgeInfo)
                push(recording.floatingLiquidBridgeInfo)
                push(polkitBody.floatingLiquidBridgeInfo)
                for (let i = 0; i < styledPopupHosts.count; ++i)
                    push(styledPopupHosts.itemAt(i)?.floatingLiquidBridgeInfo)
                return out
            }
            function incomingLiquidBridgesForHost(host) {
                if (!host || !host.floatingPopup || AbyssStyle.contentOpacity >= 0.995)
                    return []
                const list = window._activeFloatingLiquidBridges
                if (!Array.isArray(list) || list.length === 0)
                    return []
                const cr = host.floatingCardRect
                if (cr.width <= 0.5 || cr.height <= 0.5)
                    return []
                const out = []
                for (let i = 0; i < list.length && out.length < 2; ++i) {
                    const b = list[i]
                    if (!b || !b.active || !(b.strength > 0.001))
                        continue
                    if (String(b.sourceIdentity ?? "") === String(host.identity ?? ""))
                        continue
                    if (Math.abs(b.pillX - cr.x) <= 2 && Math.abs(b.pillY - cr.y) <= 2
                            && Math.abs(b.pillW - cr.width) <= 2 && Math.abs(b.pillH - cr.height) <= 2)
                        out.push(b)
                }
                return out
            }
            readonly property bool fullscreenCovered: GameMode.hasFullscreenOnOutput(outputName)
            readonly property bool presented: !GlobalStates.screenLocked
                && (!fullscreenCovered || (Config.options?.abyss?.perimeter?.visibleInFullscreen ?? false))
            // Smooth slide-out / slide-in of Screen Edges and Modules across fullscreen transitions
            // without being cut off by GameMode's auto-detected animation suppression.
            readonly property bool _fullscreenSlideEnabled: !GlobalStates.screenLocked
                && !(Config.options?.performance?.reduceAnimations ?? false)
                && (Config.options?.appearance?.animations?.enable ?? true)
                && AbyssStyle.motionIntensity > 0
            property real fullscreenRevealProgress: window.presented ? 1 : 0
            Behavior on fullscreenRevealProgress {
                enabled: window._fullscreenSlideEnabled
                NumberAnimation {
                    duration: AbyssRenderPolicy.fadeOnlyAnimations
                        ? 150
                        : Math.max(220, Math.round(280 + 60 * AbyssStyle.motionIntensity))
                    easing.type: Easing.OutCubic
                }
            }
            readonly property bool fullscreenChromeSliding: !window.presented
                && window.fullscreenRevealProgress > 0.001
                && !GlobalStates.screenLocked
                && !window.physicalOsdResident
                && !window.physicalPolkitResident
                && !window.physicalFilesPortalResident
            readonly property bool chromePresented: window.presented || window.fullscreenChromeSliding
            // Fullscreen feedback owns only this transient body, never the
            // suppressed Screen Edges, popup leases or keyboard focus.
            readonly property bool physicalOsdKind: osd.presentationKind === "volume" || osd.presentationKind === "brightness"
            readonly property bool physicalOsdRequested: !presented && fullscreenCovered && physicalOsdKind
                && !GlobalStates.screenLocked
                && (Config.options?.enabledPanels ?? []).includes("abyssOnScreenDisplay")
                && (GlobalStates.osdVolumeOpen || GlobalStates.osdBrightnessOpen)
                && Geometry.targets(outputName,Config.options?.osd?.screenList ?? [],Quickshell.screens.map(s => s.name))
            readonly property bool physicalOsdResident: !presented && fullscreenCovered && physicalOsdKind
                && !GlobalStates.screenLocked && (physicalOsdRequested || osd.visualResident)
            readonly property bool physicalPolkitResident: !presented && fullscreenCovered
                && !GlobalStates.screenLocked && window.abyssOwnsPolkit
                && (polkitBody.open || polkitBody.visualResident)
            property bool _physicalFilesPortalClosing: false
            readonly property bool physicalFilesPortalResident: !presented && fullscreenCovered
                && !GlobalStates.screenLocked
                && (window.inShellFilesPortalActive
                    || (filesBody.visualResident && window._physicalFilesPortalClosing))
            readonly property var physicalInsets: ({left:0,top:0,right:0,bottom:0})
            readonly property var paintInsets: (physicalOsdResident || physicalPolkitResident || physicalFilesPortalResident)
                ? physicalInsets
                : ((window.fullscreenRevealProgress >= 0.999 || AbyssRenderPolicy.fadeOnlyAnimations)
                    ? nativeInsets
                    : ({
                        left: Number(nativeInsets?.left ?? 0) * window.fullscreenRevealProgress,
                        top: Number(nativeInsets?.top ?? 0) * window.fullscreenRevealProgress,
                        right: Number(nativeInsets?.right ?? 0) * window.fullscreenRevealProgress,
                        bottom: Number(nativeInsets?.bottom ?? 0) * window.fullscreenRevealProgress
                    }))
            readonly property bool desktopEditStageActive: window.presented && field.ready
                && GlobalStates.desktopEditMode
                && GlobalStates.desktopEditTargetOutput === window.outputName
            property bool editDiscardConfirmOpen: false
            onDesktopEditStageActiveChanged: {
                if (!window.desktopEditStageActive && window.editDiscardConfirmOpen)
                    window.editDiscardConfirmOpen = false
            }
            onEditDiscardConfirmOpenChanged: {
                GlobalStates.desktopEditDiscardConfirmOpen = window.editDiscardConfirmOpen
                if (window.presented && field.ready)
                    nativeInputMask.changed()
                if (window.editDiscardConfirmOpen) {
                    editDiscardConfirmPopup.focusDialog()
                    Qt.callLater(window.ensureEscapeFocus)
                } else {
                    Qt.callLater(window.ensureEscapeFocus)
                }
            }
            readonly property bool _stageWillParkApps: DesktopEditStage.parkEmptyWorkspace
                && CompositorService.isNiri
                && (window.editStageMode === "widgets"
                    || (window.editStageMode === "desktop" && GlobalStates.desktopEditEntryFocus !== "wallpaper"))
            property bool _stageParkFailedOnEntry: false
            readonly property bool editorOpen: GlobalStates.abyssEditing && GlobalStates.abyssEditorTargetOutput === outputName
            readonly property bool nexusOpen: nexusBody.open
            readonly property bool filesOpen: filesBody.open
            readonly property bool spacedRepetitionOpen: spacedRepetitionBody.open
            readonly property bool localMusicOpen: localMusicBody.open
            readonly property bool exercisesTrackerOpen: exercisesTrackerBody.open
            readonly property bool plannerOpen: plannerBody.open
            readonly property bool dashboardStageEditing: (dashboardBody.open
                    && ((dashboardBody.contentItem.item?.editMode ?? false)
                        || (dashboardBody.contentItem.item?.tabNamingActive ?? false)))
                || (aux.open
                    && ((aux.contentItem.item?.editMode ?? false)
                        || (aux.contentItem.item?.tabNamingActive ?? false)))
            readonly property bool settingsStageEditing: settings.open
                && (settings.contentItem.item?.editMode ?? false)
            readonly property bool widgetStageEditing: window.presented && field.ready
                && GlobalStates.widgetEditMode
                && DesktopWidgetLayout.outputAllowed(window.outputName)
            onWidgetStageEditingChanged: {
                if (window.widgetStageEditing)
                    window.closePopup()
            }
            readonly property bool wallpaperLauncherTargetOpen: window.presented && field.ready
                && GlobalStates.wallpaperLauncherOpen
                && (Config.options?.enabledPanels ?? []).includes("iiWallpaperSelector")
                && GlobalStates.resolveOutputName(GlobalStates.wallpaperSelectorTargetMonitor, []) === window.outputName
            readonly property bool wallpaperStageEditing: window.wallpaperLauncherTargetOpen
                && (window.desktopEditStageActive || DesktopEditStage.wallpaperStageEnabled)
            readonly property string editStageMode: !window.presented || !field.ready || !DesktopEditStage.stageEnabled ? ""
                : window.desktopEditStageActive ? "desktop"
                : window.editorOpen ? "abyss"
                : window.settingsStageEditing ? "settings"
                : window.dashboardStageEditing ? "dashboard"
                : window.widgetStageEditing ? "widgets"
                : window.wallpaperStageEditing ? "wallpaper"
                : ""
            property string retainedEditStageMode: ""
            readonly property string displayEditStageMode: window.editStageMode.length > 0
                ? window.editStageMode : window.retainedEditStageMode
            readonly property var externalWidgetEditor: GlobalStates.desktopWidgetEditors[window.outputName] ?? null
            readonly property var activeDashboardEditItem: {
                if (dashboardBody.open && ((dashboardBody.contentItem.item?.editMode ?? false)
                        || (dashboardBody.contentItem.item?.tabNamingActive ?? false)))
                    return dashboardBody.contentItem.item
                if (aux.open && ((aux.contentItem.item?.editMode ?? false)
                        || (aux.contentItem.item?.tabNamingActive ?? false)))
                    return aux.contentItem.item
                return dashboardBody.contentItem.item ?? aux.contentItem.item ?? null
            }
            readonly property real rawStageDockWidth: {
                const mode = window.displayEditStageMode
                if (mode === "desktop" || mode === "abyss")
                    return editorLoader.item?.desiredDockWidth ?? (GlobalStates.stageBottomDockVisualExpanded ? 960 : 420)
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredDockWidth ?? 960
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editDockWidth ?? 940
                if (mode === "settings")
                    return settings.contentItem.item?.editDockWidth ?? 960
                if (mode === "wallpaper")
                    return 0
                return 960
            }
            readonly property real rawStageDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "desktop" || mode === "abyss")
                    return editorLoader.item?.desiredDockHeight ?? (GlobalStates.stageBottomDockVisualExpanded ? 218 : 58)
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredDockHeight ?? 168
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editDockHeight ?? 168
                if (mode === "settings")
                    return settings.contentItem.item?.editDockHeight ?? 168
                if (mode === "wallpaper")
                    return 0
                return 168
            }
            readonly property real rawStageTopDockWidth: {
                const mode = window.displayEditStageMode
                if (mode === "desktop")
                    return stageWallpaperLoader.item?.desiredDockWidth ?? (GlobalStates.stageTopDockVisualExpanded ? 1120 : 420)
                if (mode === "wallpaper")
                    return stageWallpaperLoader.item?.desiredDockWidth ?? 1120
                return 0
            }
            readonly property real rawStageTopDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "desktop")
                    return stageWallpaperLoader.item?.desiredDockHeight ?? (GlobalStates.stageTopDockVisualExpanded ? 182 : 58)
                if (mode === "wallpaper")
                    return stageWallpaperLoader.item?.desiredDockHeight ?? 182
                return 0
            }
            property real latchedStageDockWidth: 960
            property real latchedStageDockHeight: 209
            property real latchedStageTopDockWidth: 1120
            property real latchedStageTopDockHeight: 182
            property real latchedStageLeftDockWidth: 296
            property real latchedStageLeftDockHeight: 560
            property real latchedStageRightDockWidth: 276
            property real latchedStageRightDockHeight: 394
            readonly property string selectedDesktopWidgetKeyOnOutput: {
                const raw = String(GlobalStates.selectedDesktopWidget ?? "").trim()
                if (raw.length === 0)
                    return ""
                const sep = raw.indexOf("::")
                if (sep < 0)
                    return raw
                const targetOut = raw.slice(0, sep)
                if (targetOut.length > 0 && targetOut !== window.outputName)
                    return ""
                return raw.slice(sep + 2)
            }
            readonly property bool widgetManagerRightOpen: window.editStageMode === "widgets"
                && window.selectedDesktopWidgetKeyOnOutput.length > 0
            readonly property real rawStageLeftDockWidth: {
                const mode = window.displayEditStageMode
                if (mode === "desktop" && DesktopWidgetLayout.outputAllowed(window.outputName))
                    return window.externalWidgetEditor?.desiredLeftDockWidth ?? (GlobalStates.stageLeftDockVisualExpanded ? 296 : 44)
                if (mode === "abyss")
                    return editorLoader.item?.desiredLeftDockWidth ?? 0
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editLeftDockWidth ?? 0
                return 0
            }
            readonly property real rawStageLeftDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "desktop" && DesktopWidgetLayout.outputAllowed(window.outputName))
                    return window.externalWidgetEditor?.desiredLeftDockHeight ?? (GlobalStates.stageLeftDockVisualExpanded ? 560 : 116)
                if (mode === "abyss")
                    return editorLoader.item?.desiredLeftDockHeight ?? 0
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editLeftDockHeight ?? 0
                return 0
            }
            readonly property real rawStageRightDockWidth: {
                const mode = window.displayEditStageMode
                if (mode === "desktop" || mode === "abyss")
                    return editorLoader.item?.desiredRightDockWidth ?? (GlobalStates.stageRightDockVisualExpanded ? 276 : 44)
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredRightDockWidth ?? 380
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editRightDockWidth ?? 0
                return 0
            }
            readonly property real rawStageRightDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "desktop" || mode === "abyss")
                    return editorLoader.item?.desiredRightDockHeight ?? (GlobalStates.stageRightDockVisualExpanded ? 394 : 116)
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredRightDockHeight ?? 560
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editRightDockHeight ?? 0
                return 0
            }
            onRawStageDockWidthChanged: {
                if (window.editStageMode.length > 0 && !window._editStageMorphing && window.rawStageDockWidth > 120) {
                    window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageDockHeightChanged: {
                if (window.editStageMode.length > 0 && !window._editStageMorphing && window.rawStageDockHeight > 36) {
                    window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageTopDockWidthChanged: {
                if ((window.editStageMode === "desktop" || window.editStageMode === "wallpaper") && !window._editStageMorphing && window.rawStageTopDockWidth > 120) {
                    window.latchedStageTopDockWidth = Math.round(window.rawStageTopDockWidth)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageTopDockHeightChanged: {
                if ((window.editStageMode === "desktop" || window.editStageMode === "wallpaper") && !window._editStageMorphing && window.rawStageTopDockHeight > 36) {
                    window.latchedStageTopDockHeight = Math.round(window.rawStageTopDockHeight)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageLeftDockWidthChanged: {
                if ((window.editStageMode === "desktop" || window.editStageMode === "abyss" || window.editStageMode === "dashboard") && !window._editStageMorphing && window.rawStageLeftDockWidth > 36) {
                    window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageLeftDockHeightChanged: {
                if ((window.editStageMode === "desktop" || window.editStageMode === "abyss" || window.editStageMode === "dashboard") && !window._editStageMorphing && window.rawStageLeftDockHeight > 40) {
                    window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageRightDockWidthChanged: {
                if ((window.editStageMode === "desktop" || window.editStageMode === "abyss" || window.editStageMode === "dashboard" || window.widgetManagerRightOpen) && !window._editStageMorphing && window.rawStageRightDockWidth > 36) {
                    window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageRightDockHeightChanged: {
                if ((window.editStageMode === "desktop" || window.editStageMode === "abyss" || window.editStageMode === "dashboard" || window.widgetManagerRightOpen) && !window._editStageMorphing && window.rawStageRightDockHeight > 40) {
                    window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            // Suppress LiquidMorph droplet dots during shell boot & hot-reload settle
            // (extends past ToastManager's 800ms reload notification debounce).
            property bool _bootLiquidSettled: false
            Timer {
                id: bootLiquidSettleTimer
                interval: 1600
                repeat: false
                running: window.presented
                    && field.ready
                    && GlobalStates.shellEntryReady
                    && GlobalStates.deferredPanelsReady
                    && !GlobalStates.abyssColdPerimeterRecreatePending
                    && !window._bootLiquidSettled
                onTriggered: window._bootLiquidSettled = true
            }
            // Control bars in Edit Desktop Mode use pure edge-slide motion only (zero width/height shrink-expand).
            readonly property bool _barPopupsBlockedByEdit: window.editorOpen
                || window.editStageMode.length > 0
                || GlobalStates.desktopEditMode
                || GlobalStates.widgetEditMode
            on_BarPopupsBlockedByEditChanged: {
                if (window._barPopupsBlockedByEdit) {
                    window.transientPopupHoverKind = ""
                    window.transientPopupHoverDetached = false
                    if (GlobalStates.abyssPopupKind.length > 0)
                        window.closeGenericPopup()
                }
            }
            property real animatedStageDockWidth: window.latchedStageDockWidth
            property real animatedStageDockHeight: window.latchedStageDockHeight
            property real animatedStageTopDockWidth: window.latchedStageTopDockWidth
            property real animatedStageTopDockHeight: window.latchedStageTopDockHeight
            property real animatedStageLeftDockWidth: window.latchedStageLeftDockWidth
            property real animatedStageLeftDockHeight: window.latchedStageLeftDockHeight
            property real animatedStageRightDockWidth: window.latchedStageRightDockWidth
            property real animatedStageRightDockHeight: window.latchedStageRightDockHeight
            readonly property bool _dockSlideEligible: AbyssStyle.motionEnabled
                && !AbyssRenderPolicy.fadeOnlyAnimations
                && window.editStageProgress >= 0.98
                && window.editStageMode.length > 0
            on_DockSlideEligibleChanged: {
                GlobalStates.setAnimatedStageHost(window.outputName, window._dockSlideEligible)
                if (!window._dockSlideEligible) {
                    stageBottomSlideSeq.stop()
                    stageTopSlideSeq.stop()
                    stageLeftSlideSeq.stop()
                    stageRightSlideSeq.stop()
                    stageBottomSlideAnim.stop()
                    stageTopSlideAnim.stop()
                    stageLeftSlideAnim.stop()
                    stageRightSlideAnim.stop()
                    window._stageBottomSlideY = 0
                    window._stageTopSlideY = 0
                    window._stageLeftSlideX = 0
                    window._stageRightSlideX = 0
                }
            }
            property real _stageBottomSlideY: 0
            property real _stageTopSlideY: 0
            property real _stageLeftSlideX: 0
            property real _stageRightSlideX: 0
            function _inwardSlideOffset(edge: string): real {
                const c = window.editCard
                const bezel = Math.max(0, Number(c?.bezel ?? 5))
                if (edge === "bottom") {
                    const dh = Math.max(44, Number(c?.dockHeight ?? 120))
                    return -(dh + bezel + 4)
                }
                if (edge === "top") {
                    const th = Math.max(44, Number(c?.topDockHeight ?? 120))
                    return th + bezel + 4
                }
                if (edge === "left") {
                    const lw = Math.max(44, Number(c?.leftDockWidth ?? 120))
                    return lw + bezel + 4
                }
                const rw = Math.max(44, Number(c?.rightDockWidth ?? 120))
                return -(rw + bezel + 4)
            }
            function _commitDockVisualSwap(edge: string): void {
                window._coalescingStageSync = true
                if (edge === "bottom") {
                    GlobalStates.stageBottomDockVisualExpanded = GlobalStates.stageBottomDockExpanded
                    if (window.rawStageDockWidth > 120) window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
                    if (window.rawStageDockHeight > 36) window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
                } else if (edge === "top") {
                    GlobalStates.stageTopDockVisualExpanded = GlobalStates.stageTopDockExpanded
                    if (window.rawStageTopDockWidth > 120) window.latchedStageTopDockWidth = Math.round(window.rawStageTopDockWidth)
                    if (window.rawStageTopDockHeight > 36) window.latchedStageTopDockHeight = Math.round(window.rawStageTopDockHeight)
                } else if (edge === "left") {
                    GlobalStates.stageLeftDockVisualExpanded = GlobalStates.stageLeftDockExpanded
                    if (window.rawStageLeftDockWidth > 36) window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                    if (window.rawStageLeftDockHeight > 40) window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
                } else if (edge === "right") {
                    GlobalStates.stageRightDockVisualExpanded = GlobalStates.stageRightDockExpanded
                    if (window.rawStageRightDockWidth > 36) window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                    if (window.rawStageRightDockHeight > 40) window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                }
                window._coalescingStageSync = false
                window.syncDesktopEditStage()
            }
            SequentialAnimation {
                id: stageBottomSlideSeq
                property real outTarget: -240
                NumberAnimation { id: stageBottomOutAnim; target: window; property: "_stageBottomSlideY"; to: stageBottomSlideSeq.outTarget; duration: Appearance.calcEffectiveDuration(240); easing.type: Easing.InOutCubic }
                ScriptAction {
                    script: {
                        window._commitDockVisualSwap("bottom")
                        window._stageBottomSlideY = window._inwardSlideOffset("bottom")
                    }
                }
                NumberAnimation { target: window; property: "_stageBottomSlideY"; to: 0; duration: Appearance.calcEffectiveDuration(380); easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                id: stageTopSlideSeq
                property real outTarget: 240
                NumberAnimation { id: stageTopOutAnim; target: window; property: "_stageTopSlideY"; to: stageTopSlideSeq.outTarget; duration: Appearance.calcEffectiveDuration(240); easing.type: Easing.InOutCubic }
                ScriptAction {
                    script: {
                        window._commitDockVisualSwap("top")
                        window._stageTopSlideY = window._inwardSlideOffset("top")
                    }
                }
                NumberAnimation { target: window; property: "_stageTopSlideY"; to: 0; duration: Appearance.calcEffectiveDuration(380); easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                id: stageLeftSlideSeq
                property real outTarget: 340
                NumberAnimation { id: stageLeftOutAnim; target: window; property: "_stageLeftSlideX"; to: stageLeftSlideSeq.outTarget; duration: Appearance.calcEffectiveDuration(240); easing.type: Easing.InOutCubic }
                ScriptAction {
                    script: {
                        window._commitDockVisualSwap("left")
                        window._stageLeftSlideX = window._inwardSlideOffset("left")
                    }
                }
                NumberAnimation { target: window; property: "_stageLeftSlideX"; to: 0; duration: Appearance.calcEffectiveDuration(380); easing.type: Easing.OutCubic }
            }
            SequentialAnimation {
                id: stageRightSlideSeq
                property real outTarget: -340
                NumberAnimation { id: stageRightOutAnim; target: window; property: "_stageRightSlideX"; to: stageRightSlideSeq.outTarget; duration: Appearance.calcEffectiveDuration(240); easing.type: Easing.InOutCubic }
                ScriptAction {
                    script: {
                        window._commitDockVisualSwap("right")
                        window._stageRightSlideX = window._inwardSlideOffset("right")
                    }
                }
                NumberAnimation { target: window; property: "_stageRightSlideX"; to: 0; duration: Appearance.calcEffectiveDuration(380); easing.type: Easing.OutCubic }
            }
            NumberAnimation { id: stageBottomSlideAnim; target: window; property: "_stageBottomSlideY"; to: 0; duration: Appearance.calcEffectiveDuration(340); easing.type: Easing.OutCubic }
            NumberAnimation { id: stageTopSlideAnim; target: window; property: "_stageTopSlideY"; to: 0; duration: Appearance.calcEffectiveDuration(340); easing.type: Easing.OutCubic }
            NumberAnimation { id: stageLeftSlideAnim; target: window; property: "_stageLeftSlideX"; to: 0; duration: Appearance.calcEffectiveDuration(340); easing.type: Easing.OutCubic }
            NumberAnimation { id: stageRightSlideAnim; target: window; property: "_stageRightSlideX"; to: 0; duration: Appearance.calcEffectiveDuration(340); easing.type: Easing.OutCubic }
            function _triggerStageDockSlide(edge: string, expanded: bool): void {
                const seq = edge === "bottom" ? stageBottomSlideSeq
                    : edge === "top" ? stageTopSlideSeq
                    : edge === "left" ? stageLeftSlideSeq
                    : stageRightSlideSeq
                const inAnim = edge === "bottom" ? stageBottomSlideAnim
                    : edge === "top" ? stageTopSlideAnim
                    : edge === "left" ? stageLeftSlideAnim
                    : stageRightSlideAnim
                const curVisual = edge === "bottom" ? GlobalStates.stageBottomDockVisualExpanded
                    : edge === "top" ? GlobalStates.stageTopDockVisualExpanded
                    : edge === "left" ? GlobalStates.stageLeftDockVisualExpanded
                    : GlobalStates.stageRightDockVisualExpanded
                seq.stop()
                inAnim.stop()
                if (!window._dockSlideEligible) {
                    window._commitDockVisualSwap(edge)
                    window._stageBottomSlideY = 0
                    window._stageTopSlideY = 0
                    window._stageLeftSlideX = 0
                    window._stageRightSlideX = 0
                    return
                }
                if (curVisual === expanded) {
                    // Rapid toggle back before swap: slide smoothly back to rest without re-hiding.
                    inAnim.start()
                    return
                }
                seq.outTarget = window._inwardSlideOffset(edge)
                seq.start()
            }
            Connections {
                target: GlobalStates
                function onStageBottomDockExpandedChanged(): void { window._triggerStageDockSlide("bottom", GlobalStates.stageBottomDockExpanded) }
                function onStageTopDockExpandedChanged(): void { window._triggerStageDockSlide("top", GlobalStates.stageTopDockExpanded) }
                function onStageLeftDockExpandedChanged(): void { window._triggerStageDockSlide("left", GlobalStates.stageLeftDockExpanded) }
                function onStageRightDockExpandedChanged(): void { window._triggerStageDockSlide("right", GlobalStates.stageRightDockExpanded) }
            }
            property bool _stageAnimArmed: false
            Timer {
                id: stageAnimArmTimer
                interval: 16
                repeat: false
                onTriggered: {
                    if (window.editStageMode.length > 0)
                        window._stageAnimArmed = true
                }
            }
            Connections {
                target: stageActiveWindowsLoader.item ?? null
                ignoreUnknownSignals: true
                function onCaptureReadyChanged(): void {
                    if (window.editStageMode.length > 0
                            && (stageActiveWindowsLoader.item?.captureReady ?? false)
                            && !window._stageAnimArmed) {
                        stageAnimArmTimer.stop()
                        window._stageAnimArmed = true
                    }
                }
                function onCaptureFailedChanged(): void {
                    if (window.editStageMode.length > 0
                            && (stageActiveWindowsLoader.item?.captureFailed ?? false)
                            && !window._stageAnimArmed) {
                        stageAnimArmTimer.stop()
                        window._stageAnimArmed = true
                    }
                }
            }
            readonly property int _editStageFadeDurationMs: AbyssRenderPolicy.surfaceFadeDuration(240)
            readonly property int _editStageMotionDurationMs: {
                if (!AbyssStyle.motionEnabled || AbyssRenderPolicy.fadeOnlyAnimations)
                    return 0
                const entering = window.editStageMode.length > 0
                if (AbyssRenderPolicy.animationProfile === "performance")
                    return Appearance.calcEffectiveDuration(entering ? 360 : 300)
                return Appearance.calcEffectiveDuration(entering ? 300 : 250)
            }
            property bool _editStageFadeClosing: false
            Timer {
                id: editStageFadeCloseTimer
                interval: Math.max(16, window._editStageFadeDurationMs + 10)
                repeat: false
                onTriggered: window._editStageFadeClosing = false
            }
            property real editStageProgress: ((window.editStageMode.length > 0 && window._stageAnimArmed) || window._editStageFadeClosing) ? 1 : 0
            Behavior on editStageProgress {
                enabled: AbyssStyle.motionEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                NumberAnimation { duration: window._editStageMotionDurationMs; easing.type: Easing.OutCubic }
            }
            property real stageRightOpenProgress: (window.editStageMode === "desktop" || window.editStageMode === "abyss" || window.editStageMode === "dashboard" || window.widgetManagerRightOpen) ? 1 : 0
            Behavior on stageRightOpenProgress {
                enabled: AbyssStyle.motionEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                NumberAnimation { duration: window._editStageMotionDurationMs; easing.type: Easing.OutCubic }
            }
            property bool _coalescingStageSync: false
            property bool _stageSyncQueued: false
            function scheduleDesktopEditStageSync(): void {
                if (window._stageSyncQueued)
                    return
                window._stageSyncQueued = true
                Qt.callLater(() => {
                    if (typeof window === "undefined" || !window)
                        return
                    window._stageSyncQueued = false
                    window.syncDesktopEditStage()
                })
            }
            function syncDesktopEditStage(): void {
                if (window._coalescingStageSync)
                    return
                window._coalescingStageSync = true
                try {
                    if (window.editStageProgress <= 0.0001 && window.editStageMode.length === 0) {
                        DesktopEditStage.clearStage(window.outputName)
                        window.retainedEditStageMode = ""
                        return
                    }
                    if (window.editStageMode.length > 0 && !window._editStageMorphing) {
                        if (window.rawStageDockWidth > 120)
                            window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
                        if (window.rawStageDockHeight > 36)
                            window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
                        if (window.editStageMode === "desktop" || window.editStageMode === "wallpaper") {
                            if (window.rawStageTopDockWidth > 120)
                                window.latchedStageTopDockWidth = Math.round(window.rawStageTopDockWidth)
                            if (window.rawStageTopDockHeight > 36)
                                window.latchedStageTopDockHeight = Math.round(window.rawStageTopDockHeight)
                        }
                        if (window.editStageMode === "desktop" || window.editStageMode === "abyss" || window.editStageMode === "dashboard") {
                            if (window.rawStageLeftDockWidth > 36)
                                window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                            if (window.rawStageLeftDockHeight > 40)
                                window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
                            if (window.rawStageRightDockWidth > 36)
                                window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                            if (window.rawStageRightDockHeight > 40)
                                window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                        } else if (window.widgetManagerRightOpen) {
                            if (window.rawStageRightDockWidth > 36)
                                window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                            if (window.rawStageRightDockHeight > 40)
                                window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                        }
                    }
                    const mode = window.displayEditStageMode
                    const hasTop = (mode === "desktop" && DesktopEditStage.wallpaperStageEnabled) || mode === "wallpaper"
                    const hasBottom = mode.length > 0 && mode !== "wallpaper"
                    const hasLeft = (mode === "desktop" && DesktopWidgetLayout.outputAllowed(window.outputName))
                        || (mode === "dashboard" && window.rawStageLeftDockWidth > 36)
                    const hasRight = mode === "desktop"
                        || mode === "abyss"
                        || (mode === "dashboard" && window.rawStageRightDockWidth > 36)
                        || (mode === "widgets" && (window.widgetManagerRightOpen || window.stageRightOpenProgress > 0.001))
                    const topProg = hasTop ? window.editStageProgress : 0
                    const leftProg = hasLeft ? window.editStageProgress : 0
                    const rightProg = (mode === "desktop" || mode === "abyss" || (mode === "dashboard" && hasRight))
                        ? window.editStageProgress
                        : (hasRight ? Math.min(window.editStageProgress, window.stageRightOpenProgress) : 0)
                    DesktopEditStage.setStage(
                        window.outputName,
                        mode,
                        window.editStageProgress,
                        hasBottom ? window.animatedStageDockWidth : 0,
                        hasBottom ? window.animatedStageDockHeight : 0,
                        hasLeft ? window.animatedStageLeftDockWidth : 0,
                        hasLeft ? window.animatedStageLeftDockHeight : 0,
                        hasRight ? window.animatedStageRightDockWidth : 0,
                        hasRight ? window.animatedStageRightDockHeight : 0,
                        leftProg,
                        rightProg,
                        hasTop ? window.animatedStageTopDockWidth : 0,
                        hasTop ? window.animatedStageTopDockHeight : 0,
                        topProg,
                        window._dockSlideEligible
                    )
                } finally {
                    window._coalescingStageSync = false
                }
            }
            onEditStageModeChanged: {
                window._coalescingStageSync = true
                if (window.editStageMode.length > 0) {
                    editStageFadeCloseTimer.stop()
                    window._editStageFadeClosing = false
                    const freshEntry = window.retainedEditStageMode.length === 0 && window.editStageProgress <= 0.0001
                    window.retainedEditStageMode = window.editStageMode
                    if (window.rawStageDockWidth > 120)
                        window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
                    if (window.rawStageDockHeight > 36)
                        window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
                    if (window.rawStageTopDockWidth > 120)
                        window.latchedStageTopDockWidth = Math.round(window.rawStageTopDockWidth)
                    if (window.rawStageTopDockHeight > 36)
                        window.latchedStageTopDockHeight = Math.round(window.rawStageTopDockHeight)
                    if (window.rawStageLeftDockWidth > 36)
                        window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                    if (window.rawStageLeftDockHeight > 40)
                        window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
                    if (window.rawStageRightDockWidth > 36)
                        window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                    if (window.rawStageRightDockHeight > 40)
                        window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                    if (freshEntry && AbyssStyle.motionEnabled) {
                        const willParkWidgets = (window.editStageMode === "widgets"
                                || (window.editStageMode === "desktop" && GlobalStates.desktopEditEntryFocus !== "wallpaper"))
                            && DesktopEditStage.parkEmptyWorkspace
                        const waitStageCapture = window.editStageMode.length > 0
                            && !willParkWidgets
                            && window.desktopHasApps
                            && window.stageCleanScreenAvailable
                            && !(stageActiveWindowsLoader.item?.captureReady ?? false)
                            && !(stageActiveWindowsLoader.item?.captureFailed ?? false)
                        if (AbyssRenderPolicy.fadeOnlyAnimations)
                            DesktopEditStage.setStageFadeOpacity(window.outputName, 0.0)
                        window._stageAnimArmed = false
                        // Start the zoom-out cleanly after layout settle / desktop park / wallpaper pre-arm;
                        // lightweight dock skeletons render on frame 0 and heavy loaders mount post-settle.
                        stageAnimArmTimer.interval = waitStageCapture
                            ? 240
                            : (AbyssRenderPolicy.fadeOnlyAnimations ? 16 : 32)
                        stageAnimArmTimer.restart()
                    } else {
                        stageAnimArmTimer.stop()
                        window._stageAnimArmed = true
                    }
                } else {
                    stageAnimArmTimer.stop()
                    window._stageAnimArmed = false
                    if (AbyssRenderPolicy.fadeOnlyAnimations && AbyssStyle.motionEnabled && window.editStageVisible) {
                        window._editStageFadeClosing = true
                        editStageFadeCloseTimer.restart()
                    } else {
                        editStageFadeCloseTimer.stop()
                        window._editStageFadeClosing = false
                    }
                }
                if (window.editStageMode === "widgets"
                        || (window.editStageMode === "desktop" && GlobalStates.desktopEditEntryFocus !== "wallpaper")) {
                    DesktopEditStage.park(window.outputName)
                    window._stageParkFailedOnEntry = (DesktopEditStage.parkedOutput !== window.outputName && window.desktopHasApps)
                } else {
                    window._stageParkFailedOnEntry = false
                    if (DesktopEditStage.parkedOutput === window.outputName
                            && (window.editStageMode.length > 0 || !window.editStageVisible || !AbyssStyle.motionEnabled)) {
                        DesktopEditStage.unpark()
                    }
                }
                window._coalescingStageSync = false
                window.syncDesktopEditStage()
            }
            Connections {
                target: GlobalStates
                function onStageLeftDockExpandedChanged(): void {
                    if (window.desktopEditStageActive
                            && GlobalStates.stageLeftDockExpanded
                            && window.desktopHasApps
                            && DesktopEditStage.parkEmptyWorkspace) {
                        DesktopEditStage.park(window.outputName)
                    }
                }
            }
            onWidgetManagerRightOpenChanged: window.scheduleDesktopEditStageSync()
            onEditStageProgressChanged: window.syncDesktopEditStage()
            onStageRightOpenProgressChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageTopDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageTopDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageLeftDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageLeftDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageRightDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageRightDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            readonly property var editCard: DesktopEditStage.cardFor(window.outputName, window.width, window.height)
            readonly property bool editStageVisible: window.editCard.p > 0.001
            property bool _editStageExitEditorHold: false
            property bool _editStageExitBarHold: false
            Connections {
                target: Appearance
                function onAnimationsEnabledChanged(): void {
                    if (!Appearance.animationsEnabled) {
                        window._editStageExitEditorHold = false
                        window._editStageExitBarHold = false
                    }
                }
            }
            property real _editStageFadeOpacity: (window.editStageMode.length > 0 && window.editStageVisible) ? 1 : 0
            Behavior on _editStageFadeOpacity {
                enabled: AbyssStyle.motionEnabled && AbyssRenderPolicy.fadeOnlyAnimations
                NumberAnimation { duration: Appearance.calcEffectiveDuration(window._editStageFadeDurationMs); easing.type: Easing.OutCubic }
            }
            on_EditStageFadeOpacityChanged: {
                DesktopEditStage.setStageFadeOpacity(
                    window.outputName,
                    (AbyssRenderPolicy.fadeOnlyAnimations && window.editStageVisible) ? window._editStageFadeOpacity : 1.0
                )
            }
            Connections {
                target: AbyssRenderPolicy
                function onFadeOnlyAnimationsChanged(): void {
                    if (!AbyssRenderPolicy.fadeOnlyAnimations)
                        DesktopEditStage.setStageFadeOpacity(window.outputName, 1.0)
                }
            }
            property real _stageRightFadeOpacity: window.stageRightOpenProgress > 0.5 ? 1 : 0
            Behavior on _stageRightFadeOpacity {
                enabled: AbyssStyle.motionEnabled && AbyssRenderPolicy.fadeOnlyAnimations
                NumberAnimation { duration: Appearance.calcEffectiveDuration(window._editStageFadeDurationMs); easing.type: Easing.OutCubic }
            }
            readonly property bool _editStageMorphing: window.editStageProgress > 0.001
                && window.editStageProgress < 0.999
            readonly property bool _editStageFadeActive: AbyssRenderPolicy.fadeOnlyAnimations
                && AbyssStyle.motionEnabled
                && window.editStageVisible
                && window._editStageFadeOpacity < 0.999
            readonly property bool _staggerEditStageEntry: DesktopEditStage.stageEnabled
                && Appearance.animationsEnabled
                && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                && window.editStageMode.length > 0
            property bool _editStageBarEditingReady: false
            property bool _editStageEditorReady: false
            property bool _editStageWallpaperReady: false
            Timer {
                id: editStageBarReadyTimer
                interval: 16
                repeat: false
                onTriggered: {
                    if (window.editStageSettled)
                        window._editStageBarEditingReady = true
                }
            }
            Timer {
                id: editStageEditorReadyTimer
                interval: 56
                repeat: false
                onTriggered: {
                    if (window.editStageSettled)
                        window._editStageEditorReady = true
                }
            }
            Timer {
                id: editStageWallpaperReadyTimer
                interval: 112
                repeat: false
                onTriggered: {
                    if (window.editStageSettled)
                        window._editStageWallpaperReady = true
                }
            }
            readonly property bool editStageSettled: window.editStageVisible
                && window.editStageProgress >= 0.999
                && !window._editStageFadeActive
            onEditStageSettledChanged: {
                if (window.editStageSettled) {
                    if (PerfProbeService.active)
                        PerfProbeService._appendSpan("editDesktop", "stage_settled", 0, "lifecycle")
                    if (window._staggerEditStageEntry) {
                        editStageBarReadyTimer.restart()
                        editStageEditorReadyTimer.restart()
                        editStageWallpaperReadyTimer.restart()
                    } else {
                        window._editStageBarEditingReady = true
                        window._editStageEditorReady = true
                        window._editStageWallpaperReady = true
                    }
                    window.scheduleDesktopEditStageSync()
                } else if (window.editStageMode.length === 0) {
                    editStageBarReadyTimer.stop()
                    editStageEditorReadyTimer.stop()
                    editStageWallpaperReadyTimer.stop()
                    window._editStageBarEditingReady = false
                    window._editStageEditorReady = false
                    window._editStageWallpaperReady = false
                }
            }
            on_EditStageEditorReadyChanged: {
                if (window._editStageEditorReady && window.editorOpen
                        && editorLoader.item && !editorLoader.item._historyReady
                        && !editorLoader.item._pendingDeferredBegin) {
                    Qt.callLater(() => {
                        if (window.editorOpen && editorLoader.item && !editorLoader.item._historyReady
                                && !editorLoader.item._pendingDeferredBegin)
                            editorLoader.item.begin()
                    })
                }
            }
            readonly property bool stageCapturesDesktop: window.editStageMode === "abyss"
                || window.editStageMode === "dashboard"
                || window.editStageMode === "settings"
                || (window.editStageMode === "desktop" && (
                    window.desktopHasApps
                    || Boolean(editorLoader.item?._dragging)
                    || Boolean(editorLoader.item?._draggingCompanion)
                    || Boolean(editorLoader.item?.editingPopups)
                ))
                || (window.editStageMode === "wallpaper" && window.desktopHasApps)
                || (window.editStageMode === "widgets" && window.desktopHasApps)
            readonly property bool stageCleanScreenAvailable: !window.editStageVisible
                && window.editStageProgress <= 0.0001
                && !dashboardBody.visualResident
                && !aux.visualResident
                && !settings.visualResident
                && !leftPanel.visualResident
                && !rightPanel.visualResident
                && !nexusBody.visualResident
                && !filesBody.visualResident
                && !spacedRepetitionBody.visualResident
                && !localMusicBody.visualResident
                && !exercisesTrackerBody.visualResident
                && !plannerBody.visualResident
                && !wallpaperBody.visualResident
                && !popup.visualResident
                && !utility.visualResident
                && !dialogBody.visualResident
            readonly property bool stageHostActive: window.visible && window.presented && Config.ready && DesktopEditStage.stageEnabled
            function _syncDesktopEditHost(): void {
                DesktopEditStage.setHost(window.outputName, window.stageHostActive, window.width, window.height)
            }
            onStageHostActiveChanged: window._syncDesktopEditHost()
            onWidthChanged: if (window.stageHostActive) window._syncDesktopEditHost()
            onHeightChanged: if (window.stageHostActive) window._syncDesktopEditHost()
            onCompactEditStageViewportChanged: {
                if (window.desktopEditStageActive && window.compactEditStageViewport
                        && GlobalStates.desktopEditEntryFocus === "all"
                        && !GlobalStates.desktopEditCompactAutoCollapsed
                        && GlobalStates.desktopEditFocusedDock.length === 0
                        && GlobalStates.stageTopDockExpanded
                        && GlobalStates.stageLeftDockExpanded
                        && GlobalStates.stageRightDockExpanded
                        && GlobalStates.stageBottomDockExpanded) {
                    GlobalStates.desktopEditCompactAutoCollapsed = true
                    GlobalStates.stageTopDockExpanded = false
                    GlobalStates.stageLeftDockExpanded = false
                    GlobalStates.stageRightDockExpanded = false
                    GlobalStates.stageBottomDockExpanded = true
                }
            }
            onOutputNameChanged: {
                if (window.outputName)
                    GlobalStates.registerDesktopEditEscapeHandler(window.outputName, window)
                if (window.stageHostActive)
                    window._syncDesktopEditHost()
            }
            readonly property bool _obstacleStageMorphing: window._editStageMorphing
                || (window.editStageMode.length > 0 && !window.editStageSettled)
                || (window.editStageMode.length === 0 && window.editStageVisible)
            readonly property bool _publishDesktopEditObstacles: window.visible
                && window.presented
                && window.width > 0
                && window.height > 0
            property bool _desktopEditObstaclesQueued: false
            function _computeDesktopEditObstaclePayload(): var {
                if (!window._publishDesktopEditObstacles)
                    return null
                const w = window.width
                const h = window.height
                const ins = window.nativeInsets ?? ({ left: 0, top: 0, right: 0, bottom: 0 })
                const insets = {
                    left: Math.max(0, Math.round(Number(ins.left ?? 0))),
                    top: Math.max(0, Math.round(Number(ins.top ?? 0))),
                    right: Math.max(0, Math.round(Number(ins.right ?? 0))),
                    bottom: Math.max(0, Math.round(Number(ins.bottom ?? 0)))
                }
                const contactEdges = Geometry.physicalContactMask(
                    window.configuredInsets ?? insets,
                    bar.layoutOptions?.edgeRoundZeroCorners ?? ({})
                )
                const perimR = Math.max(0, Math.min(
                    Number(AbyssStyle.perimeterRadius) || 0,
                    (w - insets.left - insets.right) * 0.5,
                    (h - insets.top - insets.bottom) * 0.5
                ))
                const cornerRadii = {
                    topLeft: ((insets.left > 0 && insets.top > 0)
                        || (insets.left <= 0 && insets.top > 0 && contactEdges[3])
                        || (insets.top <= 0 && insets.left > 0 && contactEdges[0])) ? perimR : 0,
                    topRight: ((insets.right > 0 && insets.top > 0)
                        || (insets.right <= 0 && insets.top > 0 && contactEdges[1])
                        || (insets.top <= 0 && insets.right > 0 && contactEdges[0])) ? perimR : 0,
                    bottomLeft: ((insets.left > 0 && insets.bottom > 0)
                        || (insets.left <= 0 && insets.bottom > 0 && contactEdges[3])
                        || (insets.bottom <= 0 && insets.left > 0 && contactEdges[2])) ? perimR : 0,
                    bottomRight: ((insets.right > 0 && insets.bottom > 0)
                        || (insets.right <= 0 && insets.bottom > 0 && contactEdges[1])
                        || (insets.bottom <= 0 && insets.right > 0 && contactEdges[2])) ? perimR : 0
                }
                const editMode = GlobalStates.widgetEditMode || GlobalStates.desktopEditMode || window.editorOpen
                // Use constant resting scale (never animated editCard.s) so obstacles
                // never recompute per frame during Edit Desktop zoom transitions.
                const editorHandlePad = window.editorOpen
                    ? Math.max(4, Math.ceil(4 / Math.max(0.5, Number(window.editCard?.rest ?? 1))))
                    : 2
                const obstacles = []
                const surfaceObstacles = []
                function pushRectTo(target, rx, ry, rw, rh, pad) {
                    const p = Number(pad) || 0
                    const x0 = Math.max(0, Math.floor(Number(rx) - p))
                    const y0 = Math.max(0, Math.floor(Number(ry) - p))
                    const x1 = Math.min(w, Math.ceil(Number(rx) + Number(rw) + p))
                    const y1 = Math.min(h, Math.ceil(Number(ry) + Number(rh) + p))
                    if (Number.isFinite(x0) && Number.isFinite(y0) && x1 - x0 > 1 && y1 - y0 > 1)
                        target.push({ x: x0, y: y0, width: x1 - x0, height: y1 - y0 })
                }
                function pushRect(rx, ry, rw, rh, pad) {
                    pushRectTo(obstacles, rx, ry, rw, rh, pad)
                }
                if (bar.visible) {
                    const defs = bar.deformations ?? []
                    for (let i = 0; i < defs.length; ++i) {
                        const d = defs[i]
                        if (!d || !d.surface) continue
                        if (d.progress !== undefined && Number(d.progress) <= 0.01) continue
                        pushRect(d.surface.x, d.surface.y, d.surface.width, d.surface.height, 2)
                        pushRectTo(surfaceObstacles, d.surface.x, d.surface.y, d.surface.width, d.surface.height, 0)
                    }
                    const recs = bar.renderedRecords ?? []
                    for (let i = 0; i < recs.length; ++i) {
                        const r = recs[i]
                        if (!r || r.capacityConflict || r.enabled === false) continue
                        const isAutoHide = ModuleLayout.effectiveModuleAutoHide(r, bar.legacyBarAutoHide)
                        if (!bar.editing && isAutoHide
                                && Number(bar.autoHideProgressById?.[r.id] ?? 0) <= 0.01)
                            continue
                        if (r.cornerWrap === true) {
                            const pad = Math.max(editorHandlePad, r.detached === true ? 4 : 2)
                            if (r.wrapHorizontalRect) {
                                pushRect(r.wrapHorizontalRect.x, r.wrapHorizontalRect.y, r.wrapHorizontalRect.width, r.wrapHorizontalRect.height, pad)
                                if (!isAutoHide)
                                    pushRectTo(surfaceObstacles, r.wrapHorizontalRect.x, r.wrapHorizontalRect.y, r.wrapHorizontalRect.width, r.wrapHorizontalRect.height, 2)
                            }
                            if (r.wrapVerticalRect) {
                                pushRect(r.wrapVerticalRect.x, r.wrapVerticalRect.y, r.wrapVerticalRect.width, r.wrapVerticalRect.height, pad)
                                if (!isAutoHide)
                                    pushRectTo(surfaceObstacles, r.wrapVerticalRect.x, r.wrapVerticalRect.y, r.wrapVerticalRect.width, r.wrapVerticalRect.height, 2)
                            }
                            continue
                        }
                        if (!r.content) continue
                        const pad = Math.max(editorHandlePad, r.detached === true ? 4 : 2)
                        pushRect(r.content.x, r.content.y, r.content.width, r.content.height, pad)
                        const inJoinedIsland = Boolean(bar.joinedIslandPaintMemberMap?.[r.id])
                        if (!isAutoHide && !inJoinedIsland) {
                            const edgePad = r.detached === true ? 4 : 2
                            pushRectTo(surfaceObstacles, r.content.x, r.content.y, r.content.width, r.content.height, edgePad)
                        }
                    }
                    const islandGroups = bar.joinedIslandPaintGroups ?? []
                    for (let i = 0; i < islandGroups.length; ++i) {
                        const g = islandGroups[i]
                        if (!g) continue
                        const grpPad = Math.max(4, editorHandlePad)
                        if (g.cornerWrap === true) {
                            if (g.wrapHorizontalRect && g.wrapHorizontalRect.width > 0 && g.wrapHorizontalRect.height > 0) {
                                pushRect(g.wrapHorizontalRect.x, g.wrapHorizontalRect.y, g.wrapHorizontalRect.width, g.wrapHorizontalRect.height, grpPad)
                                pushRectTo(surfaceObstacles, g.wrapHorizontalRect.x, g.wrapHorizontalRect.y, g.wrapHorizontalRect.width, g.wrapHorizontalRect.height, 2)
                            }
                            if (g.wrapVerticalRect && g.wrapVerticalRect.width > 0 && g.wrapVerticalRect.height > 0) {
                                pushRect(g.wrapVerticalRect.x, g.wrapVerticalRect.y, g.wrapVerticalRect.width, g.wrapVerticalRect.height, grpPad)
                                pushRectTo(surfaceObstacles, g.wrapVerticalRect.x, g.wrapVerticalRect.y, g.wrapVerticalRect.width, g.wrapVerticalRect.height, 2)
                            }
                            continue
                        }
                        pushRect(g.x, g.y, g.width, g.height, grpPad)
                        pushRectTo(surfaceObstacles, g.x, g.y, g.width, g.height, 2)
                    }
                }
                if (editMode && window.editorOpen && editorLoader.item) {
                    const cm = editorLoader.item.companionMannequinRect
                    if (cm && cm.width > 0 && cm.height > 0)
                        pushRect(cm.x, cm.y, cm.width, cm.height, 4)
                    const pr = editorLoader.item.previewRect
                    if (pr && pr.width > 0 && pr.height > 0)
                        pushRect(pr.x, pr.y, pr.width, pr.height, 4)
                    const eb = editorLoader.item.editorBodyRect
                    if (eb && eb.width > 0 && eb.height > 0)
                        pushRect(eb.x, eb.y, eb.width, eb.height, 4)
                }
                return {
                    insets: insets,
                    cornerRadii: cornerRadii,
                    obstacles: obstacles,
                    surfaceObstacles: surfaceObstacles
                }
            }
            function _publishDesktopEditObstaclesNow(): void {
                window._desktopEditObstaclesQueued = false
                if (window._obstacleStageMorphing)
                    return
                GlobalStates.setAbyssDesktopObstacles(window.outputName, window._computeDesktopEditObstaclePayload())
            }
            function _scheduleDesktopEditObstaclesPublish(): void {
                if (window._obstacleStageMorphing || window._desktopEditObstaclesQueued)
                    return
                window._desktopEditObstaclesQueued = true
                Qt.callLater(() => {
                    if (typeof window !== "undefined" && window && window._desktopEditObstaclesQueued)
                        window._publishDesktopEditObstaclesNow()
                })
            }
            Connections {
                target: window
                function on_ObstacleStageMorphingChanged() {
                    if (!window._obstacleStageMorphing)
                        window._scheduleDesktopEditObstaclesPublish()
                }
                function on_PublishDesktopEditObstaclesChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onWidthChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onHeightChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onNativeInsetsChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onConfiguredInsetsChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onEditorOpenChanged() { window._scheduleDesktopEditObstaclesPublish() }
            }
            Connections {
                target: bar
                function onVisibleChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onEditingChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onDeformationsChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onRenderedRecordsChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onJoinedIslandPaintGroupsChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onAutoHideProgressByIdChanged() { window._scheduleDesktopEditObstaclesPublish() }
            }
            Connections {
                target: editorLoader.item
                enabled: editorLoader.item !== null
                ignoreUnknownSignals: true
                function onEditorBodyRectChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onCompanionMannequinRectChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onPreviewRectChanged() { window._scheduleDesktopEditObstaclesPublish() }
            }
            Connections {
                target: GlobalStates
                function onWidgetEditModeChanged() { window._scheduleDesktopEditObstaclesPublish() }
                function onDesktopEditModeChanged() { window._scheduleDesktopEditObstaclesPublish() }
            }
            Component.onCompleted: {
                window.adoptDesktopStageChildren()
                if (window.outputName)
                    GlobalStates.registerDesktopEditEscapeHandler(window.outputName, window)
                DesktopEditStage.setHost(window.outputName, window.stageHostActive, window.width, window.height)
                window._publishDesktopEditObstaclesNow()
                if (typeof NiriService !== "undefined" && NiriService && typeof NiriService.reportAbyssBottomEdgeInset === "function")
                    NiriService.reportAbyssBottomEdgeInset(window.outputName, window._restingBottomEdgeInset)
            }
            Component.onDestruction: {
                GlobalStates.unregisterDesktopEditEscapeHandler(window.outputName, window)
                GlobalStates.setAnimatedStageHost(window.outputName, false)
                GlobalStates.clearAbyssDesktopObstacles(window.outputName)
                DesktopEditStage.setHost(window.outputName, false)
                DesktopEditStage.clearStage(window.outputName)
                if (DesktopEditStage.parkedOutput === window.outputName)
                    DesktopEditStage.unpark()
            }
            readonly property Item stageAbyssDockHost: DesktopEditStage.stageEnabled ? stageAbyssDockContentHost : null
            readonly property Item stageDashboardDockHost: DesktopEditStage.stageEnabled ? stageDashboardDockContentHost : null
            readonly property Item stageLeftDashboardDockHost: DesktopEditStage.stageEnabled ? stageLeftDashboardDockContentHost : null
            readonly property Item stageRightDashboardDockHost: DesktopEditStage.stageEnabled ? stageRightDashboardDockContentHost : null
            readonly property Item stageSettingsDockHost: DesktopEditStage.stageEnabled ? stageSettingsDockContainer : null
            onPresentedChanged: {
                if (presented) {
                    window._physicalFilesPortalClosing = false
                } else {
                    if (window.fullscreenCovered && window.inShellFilesPortalActive)
                        window._physicalFilesPortalClosing = true
                    window.clearScreenEdgeHoverBridge()
                    if (GlobalStates.desktopEditMode && GlobalStates.desktopEditTargetOutput === window.outputName)
                        GlobalStates.cancelDesktopEditing()
                    else if (editorOpen)
                        GlobalStates.abyssEditing = false
                }
            }
            onFullscreenCoveredChanged: {
                if (!window.presented && window.fullscreenCovered && window.inShellFilesPortalActive)
                    window._physicalFilesPortalClosing = true
                else if (!window.fullscreenCovered)
                    window._physicalFilesPortalClosing = false
            }
            screen: modelData
            // Keep the Top surface mapped across fullscreen and behind WlSessionLock so cold boot completes while locked.
            visible: Config.ready && !window._probeUnmapped
            color: "transparent"
            exclusionMode: ExclusionMode.Ignore
            readonly property bool hasPerimeterEscapeRouter: true
            exclusiveZone: 0
            WlrLayershell.namespace: "alis:abyss-perimeter"
            // Niri needs a stable overlay for hit-tested Screen Edge modules
            // when the output is presented, even before the first hover popup.
            // Hidden/covered outputs retain the old Top fallback. Otherwise liquid.popupsOpen
            // switches Top -> Overlay at pointer entry, which can invalidate
            // hover just as the popup begins opening. Keep native-dialog/
            // Polkit overrides and the existing shaped input mask.
            readonly property bool abyssOwnsPolkit: Config.ready
                && (Config.options?.enabledPanels ?? []).includes("abyssPolkit")
            readonly property bool inShellFilesPortalActive: Boolean(AlisIntergration.alisFilesEnabled)
                && Boolean(AlisIntergration.alisFiles?.portalActive)
                && Boolean(AlisIntergration.alisFiles?.isOpen)
                && Boolean(AlisIntergration.alisFiles?.overlayMode ?? true)
                && root.largeTargetOutput === window.outputName
                && !(NiriService.polkitDialogWindowOpen ?? false)
                && !(AlisIntergration.authorizationPending ?? false)
            readonly property bool externalNativeDialogOpen: GlobalStates.settingsNativeDialogOpen
                && !window.inShellFilesPortalActive
            WlrLayershell.layer: window.externalNativeDialogOpen ? WlrLayer.Bottom : (PolkitService.active && !polkitBody.open) ? WlrLayer.Top : (window.physicalOsdResident || window.physicalPolkitResident || window.physicalFilesPortalResident || (CompositorService.isNiri && window.chromePresented) || window.editorOpen || Boolean(window.editStageVisible) || wallpaperBody.open || (keyboardBody.open && (Config.options?.osk?.keepOnTop ?? true)) || utility.open || liquid.popupsOpen || toastBody.open || polkitBody.open || dialogBody.open || companionExtension.editing || settings.open || dashboardBody.open || Boolean(window.nexusOpen) || Boolean(window.filesOpen) || Boolean(window.spacedRepetitionOpen) || Boolean(window.localMusicOpen) || Boolean(window.exercisesTrackerOpen) || Boolean(window.plannerOpen) || (window.fullscreenCovered && window.chromePresented)) ? WlrLayer.Overlay : WlrLayer.Top
            WlrLayershell.keyboardFocus: !(window.presented || polkitBody.open || window.physicalFilesPortalResident) || !field.ready || GlobalStates.regionSelectorOpen || window.externalNativeDialogOpen || (PolkitService.active && !polkitBody.open) || window.overviewDragging || (companionExtension.curiosityOwned && !filesBody.presented)
                ? WlrKeyboardFocus.None
                : (window.editDiscardConfirmOpen || window.editorOpen || window.wallpaperStageEditing || (utility.presented && (utility.ready || utility.loadingPresentationActive)) || liquid.popupExclusiveFocus || (popup.presented && (popup.contentItem.item?.keyboardFocus ?? false)) || (polkitBody.presented && (polkitBody.ready || polkitBody.loadingPresentationActive)) || (dialogBody.presented && dialogBody.ready) || (aux.presented && (aux.ready || aux.loadingPresentationActive)) || (wallpaperBody.presented && (wallpaperBody.ready || wallpaperBody.loadingPresentationActive)) || (clipboardBody.presented && (clipboardBody.ready || clipboardBody.loadingPresentationActive)) || (settings.presented && (settings.ready || settings.loadingPresentationActive)) || (dashboardBody.presented && (dashboardBody.ready || dashboardBody.loadingPresentationActive)) || (nexusBody.presented && (nexusBody.ready || nexusBody.loadingPresentationActive)) || (filesBody.presented && (filesBody.ready || filesBody.loadingPresentationActive)) || (spacedRepetitionBody.presented && (spacedRepetitionBody.ready || spacedRepetitionBody.loadingPresentationActive)) || (localMusicBody.presented && (localMusicBody.ready || localMusicBody.loadingPresentationActive)) || (exercisesTrackerBody.presented && (exercisesTrackerBody.ready || exercisesTrackerBody.loadingPresentationActive)) || (plannerBody.presented && (plannerBody.ready || plannerBody.loadingPresentationActive)) || (companionExtension.editing && !companionExtension.keyboardFocusOnDemand)) ? WlrKeyboardFocus.Exclusive
                : (window.widgetStageEditing || companionExtension.keyboardFocusOnDemand || liquid.popupOnDemandFocus || (leftPanel.presented && (leftPanel.ready || leftPanel.loadingPresentationActive)) || (rightPanel.presented && (rightPanel.ready || rightPanel.loadingPresentationActive)) || (popup.presented && popup.ready && !(popup.activeKind === "dockAppMenu" && (GlobalStates.abyssPopupTransient || !popup.requestedOpen))) || (notification.presented && notification.ready && notification.contentKind === "center"))
                    ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }
            onInShellFilesPortalActiveChanged: {
                if (window.inShellFilesPortalActive && !window.presented && window.fullscreenCovered && !GlobalStates.screenLocked)
                    window._physicalFilesPortalClosing = true
                else if (!window.inShellFilesPortalActive && !filesBody.visualResident)
                    window._physicalFilesPortalClosing = false
                if ((window.presented || window.physicalFilesPortalResident) && field.ready) {
                    nativeInputMask.changed()
                    Qt.callLater(window.ensureEscapeFocus)
                }
            }
            onExternalNativeDialogOpenChanged: {
                if (!window.externalNativeDialogOpen && window.presented && field.ready) {
                    nativeInputMask.changed()
                    Qt.callLater(() => {
                        if (window.presented && field.ready) {
                            nativeInputMask.changed()
                            window.ensureEscapeFocus()
                        }
                    })
                }
            }
            Item { id: emptyInput; width: 0; height: 0 }
            readonly property bool overviewDragging: aux.open && (aux.contentItem.item?.applicationDragActive ?? false)
            readonly property Region dragPassThrough: Region {}
            mask: window.overviewDragging ? dragPassThrough : polkitBody.visualResident ? polkitInputMask : (liquid.activeDialog && !dialogBody._pairedWithRightPanel) ? dialogInputMask : utility.open ? utilityInputMask : (window._probeMaskProxy ? probeProxyInputMask : nativeInputMask)
            // Equally shaped alternative Region identity. An explicit IPC
            // toggle tests re-binding QWindow.mask instead of only sending
            // Region.changed. No full-output/unmasked pointer interception.
            readonly property Region probeProxyInputMask: Region {
                regions: [nativeInputMask]
            }
            readonly property Region polkitInputMask: Region {
                x: polkitBody.inputBounds.x; y: polkitBody.inputBounds.y
                width: (window.presented || window.physicalPolkitResident) && field.ready ? polkitBody.inputBounds.width : 0
                height: polkitBody.inputBounds.height
            }
            readonly property Region dialogInputMask: Region {
                Region {
                    x: window.overlayPopupBounds.x; y: window.overlayPopupBounds.y
                    width: window.presented && field.ready && window.overlayPopupActive ? window.overlayPopupBounds.width : 0
                    height: window.overlayPopupBounds.height
                }
                Region {
                    x: dialogBody.inputBounds.x; y: dialogBody.inputBounds.y
                    width: window.presented && field.ready ? dialogBody.inputBounds.width : 0
                    height: dialogBody.inputBounds.height
                }
            }
            readonly property Region utilityInputMask: Region {
                Region {
                    x: utility.inputBounds.x; y: utility.inputBounds.y
                    width: window.presented && field.ready ? utility.inputBounds.width : 0
                    height: utility.inputBounds.height
                }
                Region { regions: companionExtension.inputRegions }
            }
            readonly property Region nativeInputMask: Region {
                Region { x: window.overlayPopupBounds.x; y: window.overlayPopupBounds.y; width: (window.presented || window.physicalFilesPortalResident) && field.ready && window.overlayPopupActive ? window.overlayPopupBounds.width : 0; height: window.overlayPopupBounds.height }
                Region { regions: window.presented && field.ready && bar.visible && !window.editStageVisible ? bar.inputRegions : [] }
                Region { regions: window.presented && field.ready && bar.visible && !window.editStageVisible && !window.editorOpen ? bar.autoHideTriggerRegions : [] }
                Region { regions: window.presented && field.ready && !window.editStageVisible ? companionExtension.inputRegions : [] }
                Region { regions: window.presented && field.ready && (window.editorOpen && (!window.editStageVisible || window.editStageSettled) && (editorLoader.item?.visible ?? false)) ? (editorLoader.item?.regions ?? []) : [] }
                Region { item: window.presented && revealTrigger.visible ? revealTrigger : emptyInput }
                Region { x: widgetEditorBody.inputBounds.x; y: widgetEditorBody.inputBounds.y; width: window.presented && field.ready ? widgetEditorBody.inputBounds.width : 0; height: widgetEditorBody.inputBounds.height }
                Region { x: leftReveal.x; y: leftReveal.y; width: leftReveal.available ? leftReveal.width : 0; height: leftReveal.height }
                Region { x: rightReveal.x; y: rightReveal.y; width: rightReveal.available ? rightReveal.width : 0; height: rightReveal.height }
                Region { x: leftPanel.inputBounds.x; y: leftPanel.inputBounds.y; width: window.presented && field.ready ? leftPanel.inputBounds.width : 0; height: leftPanel.inputBounds.height }
                Region { x: rightPanel.inputBounds.x; y: rightPanel.inputBounds.y; width: window.presented && field.ready ? rightPanel.inputBounds.width : 0; height: rightPanel.inputBounds.height }
                Region { x: dialogBody.inputBounds.x; y: dialogBody.inputBounds.y; width: window.presented && field.ready ? dialogBody.inputBounds.width : 0; height: dialogBody.inputBounds.height }
                Region { regions: window.presented && field.ready ? liquid.nativeInputRegions : [] }
                Region { item:corners.notesAvailable ? corners.notesAnchor : emptyInput }
                Region { item:corners.centerAvailable ? corners.centerAnchor : emptyInput }
                Region { regions:corners.sidebarRegions }
                Region { x: notification.inputBounds.x; y: notification.inputBounds.y; width: window.presented && field.ready ? notification.inputBounds.width : 0; height: notification.inputBounds.height }
                Region { x: toastBody.inputBounds.x; y: toastBody.inputBounds.y; width: window.presented && field.ready ? toastBody.inputBounds.width : 0; height: toastBody.inputBounds.height }
                Region { x: osd.inputBounds.x; y: osd.inputBounds.y; width: (window.presented || window.physicalOsdResident) && field.ready ? osd.inputBounds.width : 0; height: osd.inputBounds.height }
                Region { x: dashboardBody.inputBounds.x; y: dashboardBody.inputBounds.y; width: window.presented && field.ready && !PolkitService.active ? dashboardBody.inputBounds.width : 0; height: dashboardBody.inputBounds.height }
                Region { x: nexusBody.inputBounds.x; y: nexusBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? nexusBody.inputBounds.width : 0; height: nexusBody.inputBounds.height }
                Region { x: filesBody.inputBounds.x; y: filesBody.inputBounds.y; width: (window.presented || window.physicalFilesPortalResident) && field.ready && !window.externalNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? filesBody.inputBounds.width : 0; height: filesBody.inputBounds.height }
                Region { x: spacedRepetitionBody.inputBounds.x; y: spacedRepetitionBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? spacedRepetitionBody.inputBounds.width : 0; height: spacedRepetitionBody.inputBounds.height }
                Region { x: localMusicBody.inputBounds.x; y: localMusicBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? localMusicBody.inputBounds.width : 0; height: localMusicBody.inputBounds.height }
                Region { x: exercisesTrackerBody.inputBounds.x; y: exercisesTrackerBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? exercisesTrackerBody.inputBounds.width : 0; height: exercisesTrackerBody.inputBounds.height }
                Region { x: plannerBody.inputBounds.x; y: plannerBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? plannerBody.inputBounds.width : 0; height: plannerBody.inputBounds.height }
                Region { x: settings.inputBounds.x; y: settings.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !PolkitService.active ? settings.inputBounds.width : 0; height: settings.inputBounds.height }
                Region { x: aux.inputBounds.x; y: aux.inputBounds.y; width: window.presented && field.ready && !PolkitService.active ? aux.inputBounds.width : 0; height: aux.inputBounds.height }
                Region {x:keyboardBody.inputBounds.x;y:keyboardBody.inputBounds.y;width:window.presented && field.ready ? keyboardBody.inputBounds.width : 0;height:keyboardBody.inputBounds.height}
                Region { x:wallpaperBody.inputBounds.x;y:wallpaperBody.inputBounds.y;width:window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !PolkitService.active ? wallpaperBody.inputBounds.width : 0;height:wallpaperBody.inputBounds.height }
                Region { x: clipboardBody.inputBounds.x; y: clipboardBody.inputBounds.y; width: window.presented && field.ready && !PolkitService.active ? clipboardBody.inputBounds.width : 0; height: clipboardBody.inputBounds.height }
                Region { x: polkitBody.inputBounds.x; y: polkitBody.inputBounds.y; width: window.presented && field.ready ? polkitBody.inputBounds.width : 0; height: polkitBody.inputBounds.height }
                Region {
                    readonly property bool morphingStage: window.editStageVisible && window.editStageProgress < 0.999
                    x: 0; y: 0
                    width: window.presented && field.ready && window.editStageVisible
                        ? (morphingStage ? window.width : Math.max(0, Math.ceil(window.editCard.x))) : 0
                    height: window.height
                }
                Region { x: window.editStageSettled ? Math.floor(window.editCard.right) : 0; y: 0; width: window.presented && field.ready && window.editStageSettled ? Math.max(0, window.width - Math.floor(window.editCard.right)) : 0; height: window.height }
                Region { x: 0; y: 0; width: window.presented && field.ready && window.editStageSettled ? window.width : 0; height: window.editStageSettled ? Math.max(0, Math.ceil(window.editCard.y)) : 0 }
                Region { x: 0; y: window.editStageSettled ? Math.floor(window.editCard.bottom) : 0; width: window.presented && field.ready && window.editStageSettled ? window.width : 0; height: window.editStageSettled ? Math.max(0, window.height - Math.floor(window.editCard.bottom)) : 0 }
                Region { x: window.editStageSettled ? Math.floor(window.editCard.x) : 0; y: window.editStageSettled ? Math.floor(window.editCard.y) : 0; width: window.presented && field.ready && window.stageCapturesDesktop && window.editStageSettled ? Math.ceil(window.editCard.width) : 0; height: window.editStageSettled ? Math.ceil(window.editCard.height) : 0 }
                Region { x: 0; y: 0; width: window.presented && field.ready && window.editDiscardConfirmOpen ? window.width : 0; height: window.editDiscardConfirmOpen ? window.height : 0 }
            }
            function yieldCompanion(): void {
                companionExtension.yieldToUser()
                if (companionExtension.popupOpen && !companionExtension.editing
                        && !Boolean(AlisIntergration.alisFiles?.portalActive))
                    companionExtension.handleEscape()
            }
            function closeGenericPopup(expectedKind = ""): void {
                const expected = String(expectedKind ?? "")

                // Hover-owned generic surfaces (Wi-Fi/Bluetooth/Utilities/etc.)
                // must never dismiss a newer mature StyledPopup. A stale idle
                // timer may only close the generic popup it originally owned.
                const current = String(GlobalStates.abyssPopupKind ?? "")
                if (expected && current !== expected)
                    return
                if (current === "dockAppMenu") {
                    GlobalStates.abyssDockMenuOwnerId = ""
                    GlobalStates.abyssDockMenuModuleId = ""
                    GlobalStates.abyssDockMenuTriggerHovered = false
                }
                GlobalStates.abyssPopupKind = ""
                GlobalStates.abyssPopupTransient = false
            }
            function closePopup(): void {
                // Semantic "close all" remains reserved for Escape/backdrop
                // and explicit global transitions.
                window._suppressEdgeSessionBridge = true
                window.clearScreenEdgeHoverBridge()
                liquid.dismissPopups()
                window.closeGenericPopup()
                Qt.callLater(() => { window._suppressEdgeSessionBridge = false })
            }
            function _popupHosts(): var {
                const hosts = []
                for (let i = 0; i < liquid.popupCapacity; ++i) {
                    const h = liquid.popupHosts[String(i)]
                    if (h) hosts.push(h)
                }
                return hosts
            }
            // An edit Escape must be handled by the active Window, not by an
            // editor sub-item: Quick Notes, drag handles and toolbar buttons
            // can all own QQuickItem focus. Keep only ONE shortcut per output.
            property bool dashboardEscapeCancelPending: false
            property int dashboardEscapeCancelCount: 0
            property int dashboardEscapeFallbackCount: 0
            property real dashboardEscapeLastCancelMs: 0
            readonly property Item activeWindowFocusItem: window.contentItem?.Window.activeFocusItem
                ?? perimeterEscapeFallback.Window.activeFocusItem
                ?? null
            function dashboardEscapeProbe(): var {
                return {
                    output: window.outputName,
                    presented: Boolean(window.presented),
                    active: Boolean(window.active),
                    focusItem: String(window.activeWindowFocusItem?.objectName ?? ""),
                    fallbackActiveFocus: Boolean(perimeterEscapeFallback.activeFocus),
                    requestedKeyboardFocus: Number(window.WlrLayershell.keyboardFocus),
                    dashboardOpen: Boolean(dashboardBody.open),
                    dashboardReady: Boolean(dashboardBody.ready),
                    dashboardEditMode: Boolean(dashboardBody.contentItem?.item?.editMode),
                    bodyEscapeCount: dashboardBody.escapeKeyCount,
                    fallbackEscapeCount: window.dashboardEscapeFallbackCount,
                    ownerShortcutEnabled: dashboardEditEscapeShortcut.enabled,
                    cancelCount: window.dashboardEscapeCancelCount,
                    lastCancelMs: window.dashboardEscapeLastCancelMs
                }
            }
            function cancelDashboardEditFromEscape(): bool {
                if (window.dashboardEscapeCancelPending)
                    return true
                const dashboard = dashboardBody.presented ? dashboardBody.contentItem?.item : null
                const overview = aux.presented ? aux.contentItem?.item : null
                const target = (dashboard?.editMode || dashboard?.tabNamingActive) ? dashboard
                    : (overview?.editMode || overview?.tabNamingActive) ? overview : null
                if (!target || typeof target.handleEscape !== "function")
                    return false
                window.dashboardEscapeCancelPending = true
                try {
                    target.handleEscape()
                    window.dashboardEscapeCancelCount++
                    window.dashboardEscapeLastCancelMs = Date.now()
                    // Preserve keyboard ownership for the next physical press.
                    window.ensureEscapeFocus()
                    console.info("[DashboardEscape] edit canceled; surface="
                        + (target === dashboard ? "dashboard" : "overview"))
                } finally {
                    Qt.callLater(() => window.dashboardEscapeCancelPending = false)
                }
                return true
            }
            readonly property bool anyInteractiveBodyPresented: aux.presented
                || clipboardBody.presented || leftPanel.presented
                || rightPanel.presented || popup.presented || dashboardBody.presented
                || nexusBody.presented || filesBody.presented || spacedRepetitionBody.presented || localMusicBody.presented || exercisesTrackerBody.presented || plannerBody.presented || settings.presented || wallpaperBody.presented
                || window.wallpaperStageEditing
                || window.widgetStageEditing
                || utility.presented || polkitBody.presented || dialogBody.presented || window.editorOpen
                || window.editDiscardConfirmOpen
                || companionExtension.popupOpen
            readonly property bool anyBodyVisualResident: aux.visualResident
                || clipboardBody.visualResident || leftPanel.visualResident
                || rightPanel.visualResident || popup.visualResident || dashboardBody.visualResident
                || nexusBody.visualResident || filesBody.visualResident || spacedRepetitionBody.visualResident || localMusicBody.visualResident || exercisesTrackerBody.visualResident || plannerBody.visualResident || settings.visualResident || wallpaperBody.visualResident
                || window.wallpaperStageEditing
                || window.editDiscardConfirmOpen
                || editDiscardConfirmPopup.visible
                || utility.visualResident || polkitBody.visualResident || dialogBody.visualResident || notification.visualResident || osd.visualResident
            function presentedBodyHostForItem(item: Item): var {
                if (!item || item === window.contentItem || item === perimeterEscapeFallback)
                    return null
                const popupHosts = window._popupHosts()
                    .filter(h => h.presented)
                const activeRoots = [
                    polkitBody.presented ? polkitBody : null,
                    window.editDiscardConfirmOpen ? editDiscardConfirmPopup : null,
                    aux.presented ? aux : null,
                    dashboardBody.presented ? dashboardBody : null,
                    nexusBody.presented ? nexusBody : null,
                    filesBody.presented ? filesBody : null,
                    spacedRepetitionBody.presented ? spacedRepetitionBody : null,
                    localMusicBody.presented ? localMusicBody : null,
                    exercisesTrackerBody.presented ? exercisesTrackerBody : null,
                    plannerBody.presented ? plannerBody : null,
                    settings.presented ? settings : null,
                    leftPanel.presented ? leftPanel : null,
                    rightPanel.presented ? rightPanel : null,
                    clipboardBody.presented ? clipboardBody : null,
                    wallpaperBody.presented ? wallpaperBody : null,
                    window.wallpaperStageEditing ? stageWallpaperDockContainer : null,
                    utility.presented ? utility : null,
                    dialogBody.presented ? dialogBody : null,
                    popup.presented ? popup : null,
                    (window.editorOpen && (editorLoader.item?.visible ?? false)) ? editorLoader.item : null,
                    window.editStageVisible ? stageEditDock : null,
                    window.editStageVisible ? stageTopEditDock : null,
                    window.editStageVisible ? stageLeftEditDock : null,
                    window.editStageVisible ? stageRightEditDock : null,
                    window.widgetStageEditing ? stageWidgetDockContainer : null,
                    window.desktopEditStageActive ? stageLeftWidgetDockContainer : null,
                    window.windowOverlay ?? null,
                    companionExtension.extension ?? null,
                    companionExtension.talkCloudItem ?? null,
                    companionExtension.pocketPaneItem ?? null
                ].concat(popupHosts)
                let node = item
                while (node && node !== window.contentItem) {
                    if (!node.visible || !node.enabled)
                        return null
                    if (activeRoots.includes(node))
                        return node
                    if ((node.objectName === "abyssDashboardEditPopup"
                            || node.objectName === "abyssSettingsEditPopup")
                            && activeRoots.includes(node.body))
                        return node.body
                    if (node.objectName === "abyssEdgeEditorToolbar"
                            && activeRoots.includes(node.editorOwner))
                        return node.editorOwner
                    for (const ph of popupHosts) {
                        if (ph.embeddedItem === node)
                            return ph
                    }
                    node = node.parent
                }
                return null
            }
            function hasUnsavedDesktopEdits(): bool {
                if (window.editorOpen && editorLoader.item
                        && typeof editorLoader.item.hasUnsavedChanges === "function"
                        && editorLoader.item.hasUnsavedChanges())
                    return true
                if (GlobalStates.hasUnsavedWidgetEdits())
                    return true
                if (window.wallpaperStageEditing && stageWallpaperLoader.item
                        && typeof stageWallpaperLoader.item.hasUnsavedChanges === "function"
                        && stageWallpaperLoader.item.hasUnsavedChanges())
                    return true
                return false
            }
            function openEditDiscardConfirm(): void {
                if (!window.desktopEditStageActive)
                    return
                window.editDiscardConfirmOpen = true
            }
            function dismissEditDiscardConfirm(): void {
                if (!window.editDiscardConfirmOpen)
                    return
                window.editDiscardConfirmOpen = false
            }
            function _isExemptFromDockFocus(container: Item, px: real, py: real): bool {
                if (!container)
                    return false
                const exemptNames = {
                    wallpaperDockCollapseButton: true,
                    wallpaperCancelButton: true,
                    wallpaperDoneButton: true,
                    abyssLayoutCollapseButton: true,
                    abyssLayoutCancel: true,
                    abyssLayoutDone: true,
                    abyssRightDockCollapseButton: true,
                    abyssRightDockExpandButton: true,
                    abyssRightMinimizedRail: true,
                    widgetLeftDockCollapseButton: true,
                    widgetLeftDockExpandButton: true,
                    widgetLeftMinimizedRail: true,
                    widgetDockCancelButton: true,
                    widgetDockDoneButton: true
                }
                let found = false
                function visit(node, lx, ly, depth) {
                    if (found || !node || depth > 32 || !node.visible || node.opacity <= 0.001)
                        return
                    if (node.clip && (lx < 0 || ly < 0 || lx > node.width || ly > node.height))
                        return
                    if (exemptNames[String(node.objectName ?? "")]
                            && lx >= 0 && ly >= 0 && lx <= node.width && ly <= node.height) {
                        found = true
                        return
                    }
                    const ch = node.children
                    if (!ch || ch.length === 0)
                        return
                    for (let i = ch.length - 1; i >= 0; --i) {
                        const child = ch[i]
                        if (!child || !child.visible || child.opacity <= 0.001)
                            continue
                        const pt = node.mapToItem(child, lx, ly)
                        if (child.width > 0 && child.height > 0 && child.clip
                                && (pt.x < 0 || pt.y < 0 || pt.x > child.width || pt.y > child.height))
                            continue
                        visit(child, pt.x, pt.y, depth + 1)
                        if (found)
                            return
                    }
                }
                visit(container, px, py, 0)
                return found
            }
            function _resolveDockFocusTarget(edge: string): string {
                const clean = String(edge ?? "")
                if (clean === "top")
                    return "top"
                if (clean === "left")
                    return "left"
                const ed = editorLoader.item ?? null
                if (clean === "right") {
                    if (GlobalStates.desktopEditFocusedDock === "bottom+right"
                            && ed?.rightDockTab === "module"
                            && Boolean(ed?.selectedModuleHasSettings)) {
                        return "bottom+right"
                    }
                    return "right"
                }
                if (clean === "bottom") {
                    if (ed?.editorSection !== "presets"
                            && !Boolean(ed?.editingPopups)
                            && Boolean(ed?.selectedModuleHasSettings)
                            && Boolean(ed?.splitSideDocks)) {
                        return "bottom+right"
                    }
                    return "bottom"
                }
                return clean
            }
            function confirmEditDiscardAndExit(): void {
                window.editDiscardConfirmOpen = false
                GlobalStates.cancelDesktopEditing()
            }
            function handleDesktopEditEscape(event = null): bool {
                if (!window.desktopEditStageActive)
                    return false
                if (window.editDiscardConfirmOpen) {
                    window.dismissEditDiscardConfirm()
                    if (event) event.accepted = true
                    return true
                }
                if (window.externalWidgetEditor
                        && typeof window.externalWidgetEditor.handleInputSubEscape === "function"
                        && window.externalWidgetEditor.handleInputSubEscape()) {
                    if (event) event.accepted = true
                    window.ensureEscapeFocus()
                    return true
                }
                if (window.editorOpen && editorLoader.item?.visible
                        && typeof editorLoader.item.handleInputSubEscape === "function"
                        && editorLoader.item.handleInputSubEscape()) {
                    if (event) event.accepted = true
                    window.ensureEscapeFocus()
                    return true
                }
                if (window.wallpaperStageEditing
                        && typeof stageWallpaperLoader.item?.handleSubEscape === "function"
                        && stageWallpaperLoader.item.handleSubEscape()) {
                    if (event) event.accepted = true
                    window.ensureEscapeFocus()
                    return true
                }
                let clearedSelection = false
                if (window.externalWidgetEditor
                        && typeof window.externalWidgetEditor.clearEditSelection === "function") {
                    if (window.externalWidgetEditor.clearEditSelection())
                        clearedSelection = true
                } else if (String(GlobalStates.selectedDesktopWidget ?? "").length > 0
                        || String(GlobalStates.selectedDesktopItem ?? "").length > 0
                        || String(GlobalStates.desktopWidgetInspectorTarget ?? "").length > 0) {
                    GlobalStates.clearDesktopWidgetSelection()
                    GlobalStates.desktopWidgetInspectorTarget = ""
                    clearedSelection = true
                }
                if (window.editorOpen && editorLoader.item?.visible
                        && typeof editorLoader.item.clearEditSelection === "function"
                        && editorLoader.item.clearEditSelection()) {
                    clearedSelection = true
                }
                if (clearedSelection) {
                    if (event) event.accepted = true
                    window.ensureEscapeFocus()
                    return true
                }
                if (GlobalStates.restoreDesktopEditDocks()) {
                    if (event) event.accepted = true
                    window.ensureEscapeFocus()
                    return true
                }
                if (window.hasUnsavedDesktopEdits()) {
                    window.openEditDiscardConfirm()
                    if (event) event.accepted = true
                    return true
                }
                GlobalStates.cancelDesktopEditing()
                if (event) event.accepted = true
                return true
            }
            function isFocusInsidePresentedBody(item: Item): bool {
                return window.presentedBodyHostForItem(item) !== null
            }
            function ensureEscapeFocus(): void {
                if (!(window.presented || polkitBody.open || window.physicalFilesPortalResident) || !field.ready || !window.anyInteractiveBodyPresented
                        || GlobalStates.regionSelectorOpen || GlobalStates.annotationEditorOpen)
                    return
                if (polkitBody.presented && polkitBody.acceptsInput && polkitBody.ready) {
                    if (window.presentedBodyHostForItem(window.activeWindowFocusItem) === polkitBody)
                        return
                } else if (window.editDiscardConfirmOpen) {
                    if (window.presentedBodyHostForItem(window.activeWindowFocusItem) === editDiscardConfirmPopup)
                        return
                    editDiscardConfirmPopup.focusDialog()
                    return
                } else if (window.inShellFilesPortalActive && filesBody.presented && filesBody.acceptsInput
                        && (filesBody.ready || filesBody.loadingPresentationActive)) {
                    if (window.presentedBodyHostForItem(window.activeWindowFocusItem) === filesBody)
                        return
                    const portalItem = filesBody.ready ? (filesBody.embeddedItem ?? filesBody.contentItem?.item ?? null) : null
                    if (portalItem && typeof portalItem.focusPrimarySurface === "function")
                        portalItem.focusPrimarySurface()
                    else if (portalItem && portalItem.visible && portalItem.enabled)
                        portalItem.forceActiveFocus()
                    else
                        filesBody.forceActiveFocus()
                    if (window.presentedBodyHostForItem(window.activeWindowFocusItem) === filesBody)
                        return
                } else if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem)) {
                    return
                }
                if (window.desktopEditStageActive && GlobalStates.desktopEditEntryFocus === "wallpaper"
                        && window.wallpaperStageEditing && stageWallpaperLoader.item) {
                    if (typeof stageWallpaperLoader.item.focusPrimarySurface === "function")
                        stageWallpaperLoader.item.focusPrimarySurface()
                    else
                        stageWallpaperLoader.item.forceActiveFocus()
                    if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem))
                        return
                }
                if (window.editorOpen && (editorLoader.item?.visible ?? false) && editorLoader.item.enabled) {
                    editorLoader.item.forceActiveFocus()
                    if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem))
                        return
                }
                if (window.wallpaperStageEditing && stageWallpaperLoader.item) {
                    if (typeof stageWallpaperLoader.item.focusPrimarySurface === "function")
                        stageWallpaperLoader.item.focusPrimarySurface()
                    else
                        stageWallpaperLoader.item.forceActiveFocus()
                    if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem))
                        return
                }
                if (companionExtension.popupOpen && companionExtension.editing && companionExtension.talkCloudItem) {
                    if (typeof companionExtension.talkCloudItem.requestKeyboardFocus === "function")
                        companionExtension.talkCloudItem.requestKeyboardFocus()
                    if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem))
                        return
                }
                const interactivePopupHosts = window._popupHosts()
                    .filter(h => Boolean(h.presented && h.acceptsInput && h.ready
                        && !h._hoverExitFreeze
                        && ((h.hostedPopup?.keyboardFocus ?? false)
                            || (h.hostedPopup?.keyboardFocusOnDemand ?? false))))
                const sidebarAndPopupPeers = interactivePopupHosts
                    .concat([leftPanel, rightPanel])
                    .sort((a, b) => Number(b?.activationOrder ?? 0) - Number(a?.activationOrder ?? 0))
                const candidateHosts = (window.inShellFilesPortalActive
                    ? [polkitBody, filesBody, dialogBody, utility, wallpaperBody, clipboardBody, aux, settings, nexusBody, spacedRepetitionBody, localMusicBody, exercisesTrackerBody, plannerBody, dashboardBody, popup]
                    : [polkitBody, dialogBody, utility, wallpaperBody, clipboardBody, aux, settings, nexusBody, filesBody, spacedRepetitionBody, localMusicBody, exercisesTrackerBody, plannerBody, dashboardBody, popup]
                ).concat(sidebarAndPopupPeers)
                for (const host of candidateHosts) {
                    if (!host || !host.presented || !host.acceptsInput || !(host.ready || host.loadingPresentationActive))
                        continue
                    if (Boolean(host._hoverExitFreeze)
                            || (host === leftPanel && (leftReveal.ownedOpen || leftReveal.transientOpen) && !window.screenEdgeHoverSessionActive)
                            || (host === rightPanel && (rightReveal.ownedOpen || rightReveal.transientOpen) && !window.screenEdgeHoverSessionActive))
                        continue
                    const item = host.ready ? (host.embeddedItem ?? host.contentItem?.item ?? null) : null
                    if (item && typeof item.focusPrimarySurface === "function") {
                        item.focusPrimarySurface()
                    } else if (item && item.visible && item.enabled) {
                        item.forceActiveFocus()
                    } else {
                        host.forceActiveFocus()
                    }
                    if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem))
                        return
                }
                perimeterEscapeFallback.forceActiveFocus()
            }
            readonly property var currentFocusItem: window.activeWindowFocusItem ?? null
            onCurrentFocusItemChanged: {
                Qt.callLater(window.ensureEscapeFocus)
            }
            onAnyInteractiveBodyPresentedChanged: {
                window.ensureEscapeFocus()
                Qt.callLater(window.ensureEscapeFocus)
            }
            Shortcut {
                id: dashboardEditEscapeShortcut
                sequences: ["Escape"]
                context: Qt.WindowShortcut
                autoRepeat: false
                enabled: window.presented && field.ready
                    && ((dashboardBody.presented
                        && ((dashboardBody.contentItem?.item?.editMode ?? false)
                            || (dashboardBody.contentItem?.item?.tabNamingActive ?? false)))
                        || (aux.presented
                            && ((aux.contentItem?.item?.editMode ?? false)
                                || (aux.contentItem?.item?.tabNamingActive ?? false))))
                onActivated: window.cancelDashboardEditFromEscape()
                onActivatedAmbiguously: console.warn(
                    "[DashboardEscape] ambiguous Escape shortcut in Abyss output")
            }
            Shortcut {
                id: dialogBodyEscapeShortcut
                sequences: ["Escape"]
                context: Qt.WindowShortcut
                autoRepeat: false
                enabled: window.presented && field.ready
                    && !GlobalStates.settingsNativeDialogOpen
                    && dialogBody.presented
                    && !dashboardEditEscapeShortcut.enabled
                    && liquid.popupExclusiveFocus
                onActivated: perimeterEscapeFallback.triggerEscape()
                onActivatedAmbiguously: perimeterEscapeFallback.triggerEscape()
            }
            Shortcut {
                id: perimeterInteractiveEscapeShortcut
                sequences: ["Escape"]
                context: Qt.WindowShortcut
                autoRepeat: false
                enabled: (window.presented || window.physicalFilesPortalResident) && field.ready
                    && !window.externalNativeDialogOpen
                    && (window.anyInteractiveBodyPresented || window.widgetStageEditing)
                    && !dashboardEditEscapeShortcut.enabled
                    && !liquid.popupExclusiveFocus
                onActivated: perimeterEscapeFallback.triggerEscape()
                onActivatedAmbiguously: perimeterEscapeFallback.triggerEscape()
            }
            Item {
                id: perimeterEscapeFallback
                objectName: "perimeterEscapeFallback"
                anchors.fill: parent
                focus: window.anyInteractiveBodyPresented
                Keys.onEscapePressed: event => {
                    perimeterEscapeFallback.triggerEscape(event)
                }
                Keys.onPressed: event => {
                    if (window.editDiscardConfirmOpen) {
                        if (editDiscardConfirmPopup.handleKeyEvent(event))
                            return
                        editDiscardConfirmPopup.focusDialog()
                    }
                    if (event.key === Qt.Key_Escape && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier)) {
                        perimeterEscapeFallback.triggerEscape(event)
                        return
                    }
                    if (GlobalStates.desktopEditMode && !window.editDiscardConfirmOpen
                            && (event.modifiers & (Qt.AltModifier | Qt.ControlModifier | Qt.MetaModifier)) === Qt.AltModifier) {
                        if (event.key === Qt.Key_Q) {
                            GlobalStates.toggleStageDock("left")
                            event.accepted = true
                            return
                        }
                        if (event.key === Qt.Key_E) {
                            GlobalStates.toggleStageDock("right")
                            event.accepted = true
                            return
                        }
                        if (event.key === Qt.Key_H) {
                            GlobalStates.focusDesktopEditDock("left")
                            event.accepted = true
                            return
                        }
                        if (event.key === Qt.Key_L) {
                            GlobalStates.focusDesktopEditDock("right")
                            event.accepted = true
                            return
                        }
                        if (event.key === Qt.Key_K) {
                            GlobalStates.focusDesktopEditDock("top")
                            event.accepted = true
                            return
                        }
                        if (event.key === Qt.Key_J) {
                            GlobalStates.focusDesktopEditDock("bottom")
                            event.accepted = true
                            return
                        }
                    }
                    if (filesBody.presented && Boolean(AlisIntergration.alisFiles?.portalActive)
                            && typeof filesBody.contentItem?.item?.forwardKeyEvent === "function"
                            && filesBody.contentItem.item.forwardKeyEvent(event)) {
                        window.ensureEscapeFocus()
                        return
                    }
                    if (nexusBody.presented
                            && typeof nexusBody.contentItem?.item?.forwardKeyEvent === "function"
                            && nexusBody.contentItem.item.forwardKeyEvent(event)) {
                        window.ensureEscapeFocus()
                        return
                    }
                    if (filesBody.presented
                            && typeof filesBody.contentItem?.item?.forwardKeyEvent === "function"
                            && filesBody.contentItem.item.forwardKeyEvent(event)) {
                        window.ensureEscapeFocus()
                        return
                    }
                }
                function triggerEscape(event = null): void {
                    if (window.externalNativeDialogOpen) {
                        if (event) event.accepted = true
                        return
                    }
                    window.dashboardEscapeFallbackCount++
                    if (polkitBody.presented) {
                        PolkitService.cancel()
                        if (event) event.accepted = true
                        return
                    }
                    if (window.editDiscardConfirmOpen) {
                        window.dismissEditDiscardConfirm()
                        if (event) event.accepted = true
                        return
                    }
                    if (window.closeActiveOverlayPopups()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (dialogBody.presented && liquid.activeDialog) {
                        liquid.activeDialog.dismiss()
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (filesBody.presented && Boolean(AlisIntergration.alisFiles?.portalActive)) {
                        if (typeof filesBody.contentItem?.item?.handleEscape === "function"
                                && filesBody.contentItem.item.handleEscape()) {
                            if (event) event.accepted = true
                            window.ensureEscapeFocus()
                            return
                        }
                        if (typeof AlisIntergration.alisFiles?.cancelPortalPicker === "function") {
                            AlisIntergration.alisFiles.cancelPortalPicker()
                            if (event) event.accepted = true
                            window.ensureEscapeFocus()
                            return
                        }
                    }
                    if (companionExtension.popupOpen && companionExtension.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (window.cancelDashboardEditFromEscape()) {
                        if (event) event.accepted = true
                        return
                    }
                    if (dashboardBody.presented
                            && typeof dashboardBody.contentItem?.item?.handleEscape === "function"
                            && dashboardBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (leftPanel.presented
                            && typeof leftPanel.contentItem?.item?.handleEscape === "function"
                            && leftPanel.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (rightPanel.presented
                            && typeof rightPanel.contentItem?.item?.handleEscape === "function"
                            && rightPanel.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (nexusBody.presented
                            && typeof nexusBody.contentItem?.item?.handleEscape === "function"
                            && nexusBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (filesBody.presented
                            && typeof filesBody.contentItem?.item?.handleEscape === "function"
                            && filesBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (spacedRepetitionBody.presented
                            && typeof spacedRepetitionBody.contentItem?.item?.handleEscape === "function"
                            && spacedRepetitionBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (localMusicBody.presented
                            && typeof localMusicBody.contentItem?.item?.handleEscape === "function"
                            && localMusicBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (exercisesTrackerBody.presented
                            && typeof exercisesTrackerBody.contentItem?.item?.handleEscape === "function"
                            && exercisesTrackerBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (plannerBody.presented
                            && typeof plannerBody.contentItem?.item?.handleEscape === "function"
                            && plannerBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (aux.presented
                            && typeof aux.contentItem?.item?.handleEscape === "function"
                            && aux.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (settings.presented
                            && typeof settings.contentItem?.item?.handleEscape === "function"
                            && settings.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (clipboardBody.presented
                            && typeof clipboardBody.contentItem?.item?.handleEscape === "function"
                            && clipboardBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (window.desktopEditStageActive) {
                        window.handleDesktopEditEscape(event)
                        return
                    }
                    if (window.wallpaperStageEditing
                            && typeof stageWallpaperLoader.item?.handleEscape === "function"
                            && stageWallpaperLoader.item.handleEscape()) {
                        if (event) event.accepted = true
                        if (GlobalStates.wallpaperLauncherOpen)
                            window.ensureEscapeFocus()
                        return
                    }
                    if (wallpaperBody.presented
                            && typeof wallpaperBody.contentItem?.item?.handleEscape === "function"
                            && wallpaperBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        if (GlobalStates.wallpaperLauncherOpen)
                            window.ensureEscapeFocus()
                        return
                    }
                    if (utility.presented
                            && typeof utility.contentItem?.item?.handleEscape === "function"
                            && utility.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
                    }
                    if (window.editorOpen && (editorLoader.item?.visible ?? false)) {
                        if (editorLoader.item.handleEscape)
                            editorLoader.item.handleEscape()
                        else
                            editorLoader.item.finish(false)
                        if (event) event.accepted = true
                        return
                    }
                    if (window.editorOpen) {
                        GlobalStates.abyssEditing = false
                        if (event) event.accepted = true
                        return
                    }
                    if (window.widgetStageEditing) {
                        if (window.externalWidgetEditor
                                && typeof window.externalWidgetEditor.handleSubEscape === "function"
                                && window.externalWidgetEditor.handleSubEscape()) {
                            if (event) event.accepted = true
                            window.ensureEscapeFocus()
                            return
                        }
                        if (String(GlobalStates.selectedDesktopWidget ?? "").length > 0
                                || String(GlobalStates.selectedDesktopItem ?? "").length > 0
                                || String(GlobalStates.desktopWidgetInspectorTarget ?? "").length > 0) {
                            GlobalStates.clearDesktopWidgetSelection()
                            GlobalStates.desktopWidgetInspectorTarget = ""
                            if (event) event.accepted = true
                            window.ensureEscapeFocus()
                            return
                        }
                        GlobalStates.cancelWidgetEditMode()
                        if (event) event.accepted = true
                        return
                    }
                    window.closePopup()
                    if (root.utilityKind) root.closeUtility()
                    GlobalStates.closeSidebarLeft()
                    GlobalStates.closeSidebarRight()
                    GlobalStates.dashboardOpen = false
                    GlobalStates.settingsOverlayOpen = false
                    if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                        AlisIntergration.nexus.close()
                    if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                        AlisIntergration.alisFiles.close()
                    if (AlisIntergration.spacedRepetition?.isOpen && (AlisIntergration.spacedRepetition?.overlayMode ?? true))
                        AlisIntergration.spacedRepetition.close()
                    if (AlisIntergration.localMusic?.isOpen && (AlisIntergration.localMusic?.overlayMode ?? true))
                        AlisIntergration.localMusic.close()
                    if (AlisIntergration.exercisesTracker?.isOpen && (AlisIntergration.exercisesTracker?.overlayMode ?? true))
                        AlisIntergration.exercisesTracker.close()
                    if (AlisIntergration.planner?.isOpen && (AlisIntergration.planner?.overlayMode ?? true))
                        AlisIntergration.planner.close()
                    GlobalStates.clipboardOpen = false
                    GlobalStates.overviewOpen = false
                    GlobalStates.wallpaperLauncherOpen = false
                    GlobalStates.oskOpen = false
                    if (liquid.activeDialog) liquid.activeDialog.dismiss()
                    GlobalStates.closeNotificationCenter()
                    if (event) event.accepted = true
                }
            }
            readonly property var edgeEditor: editorLoader.item
            property bool _editorOpenedOnce: false
            property bool _editorWarmEvicted: false
            property bool _editorExitHold: false
            readonly property bool _editorRetainedForClose: window._editorOpenedOnce
                && (window.displayEditStageMode === "abyss" || window.displayEditStageMode === "desktop")
                && window.editStageVisible
            readonly property bool _editorLiveUse: window.editorOpen || window._editorRetainedForClose
            on_EditorLiveUseChanged: {
                if (window._editorLiveUse) {
                    editorPostExitUnloadTimer.stop()
                    if (editorLoader.item || editorLoader.status === Loader.Loading)
                        window._editorExitHold = true
                } else if (editorLoader.item || editorLoader.status === Loader.Loading) {
                    // Retain exit hold during in-flight async compilation so hitting Esc early
                    // never synchronously aborts a 7,800-line QML incubator on the main thread.
                    window._editorExitHold = true
                    editorPostExitUnloadTimer.restart()
                } else {
                    window._editorExitHold = false
                }
            }
            Timer {
                id: editorPostExitUnloadTimer
                interval: 1800
                repeat: false
                onTriggered: {
                    if (!window._editorLiveUse)
                        window._editorExitHold = false
                }
            }
            onEditorOpenChanged: {
                if (editorOpen) {
                    window._editStageExitEditorHold = false
                    window._editStageExitBarHold = false
                    window.closePopup()
                    window._editorWarmEvicted = false
                    if (!window._staggerEditStageEntry || window._editStageEditorReady) {
                        if (editorLoader.item && !editorLoader.item._historyReady
                                && !editorLoader.item._pendingDeferredBegin) {
                            Qt.callLater(() => {
                                if (window.editorOpen && editorLoader.item && !editorLoader.item._historyReady
                                        && !editorLoader.item._pendingDeferredBegin)
                                    editorLoader.item.begin()
                            })
                        }
                    }
                } else if (DesktopEditStage.stageEnabled && Appearance.animationsEnabled
                        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                        && window.editStageVisible && Boolean(editorLoader.item?._draftInitialized)) {
                    window._editStageExitEditorHold = true
                    window._editStageExitBarHold = true
                } else {
                    window._editStageExitEditorHold = false
                    window._editStageExitBarHold = false
                }
            }
            Loader {
                id: editorLoader
                z: 30
                anchors.fill: parent
                asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && !item
                readonly property bool _coldStageReady: window._editorOpenedOnce
                    || !window._staggerEditStageEntry
                    || window._editStageEditorReady
                active: (window._editorLiveUse && editorLoader._coldStageReady)
                    || window._editorExitHold
                    || (window._keepPanelsWarm && (window._editorOpenedOnce || window._editStageWarmReady) && !window._editorWarmEvicted)
                function _syncEditor(): void {
                    if (active) {
                        if (!item && status !== Loader.Loading) {
                            asynchronous = (Quickshell.env("QT_QUICK_BACKEND") !== "software") && !item
                            setSource("AbyssEdgeEditor.qml", {
                                outputName: window.outputName,
                                moduleLayer: bar,
                                controller: liquid,
                                visible: (window.editorOpen || window._editStageExitEditorHold) && window.presented && field.ready,
                                enabled: window.editorOpen,
                                editorInteractive: window.editorOpen,
                                stageProgress: DesktopEditStage.stageEnabled ? (AbyssRenderPolicy.fadeOnlyAnimations ? Math.min(window.editStageProgress, window._editStageFadeOpacity) : window.editStageProgress) : 1,
                                edgeInsets: window.nativeInsets,
                                liveObstacleRects: window.editorLiveObstacleRects,
                                externalDockParent: DesktopEditStage.stageEnabled ? stageAbyssDockContentHost : null,
                                externalLeftDockParent: DesktopEditStage.stageEnabled ? stageLeftAbyssDockContentHost : null,
                                externalRightDockParent: DesktopEditStage.stageEnabled ? stageRightAbyssDockContentHost : null
                            })
                        }
                    } else if (source.toString().length > 0) {
                        source = ""
                    }
                }
                Component.onCompleted: _syncEditor()
                onActiveChanged: _syncEditor()
                onLoaded: {
                    window._editorOpenedOnce = true
                    if (window._editorLiveUse)
                        window._editorExitHold = true
                    if (PerfProbeService.active)
                        PerfProbeService._appendSpan("editDesktop", "editorLoader_loaded", 0, "lifecycle")
                    if (window.editorOpen && editorLoader.item && !editorLoader.item._historyReady
                            && (!window._staggerEditStageEntry || window._editStageBarEditingReady)) {
                        Qt.callLater(() => {
                            if (window.editorOpen && editorLoader.item && !editorLoader.item._historyReady)
                                editorLoader.item.begin()
                        })
                    }
                    if (window.editorOpen)
                        Qt.callLater(() => { if (typeof window !== "undefined" && window) window.ensureEscapeFocus() })
                }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "visible"; value: (window.editorOpen || window._editStageExitEditorHold) && window.presented && field.ready }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "enabled"; value: window.editorOpen }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "editorInteractive"; value: window.editorOpen }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "outputName"; value: window.outputName }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "edgeInsets"; value: window.nativeInsets }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "stageCardScale"; value: window.editStageSettled ? window.editCard.s : 1 }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "stageCardX"; value: window.editStageSettled ? window.editCard.x : 0 }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "stageCardY"; value: window.editStageSettled ? window.editCard.y : 0 }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "stageProgress"; value: DesktopEditStage.stageEnabled ? (AbyssRenderPolicy.fadeOnlyAnimations ? Math.min(window.editStageProgress, window._editStageFadeOpacity) : window.editStageProgress) : 1 }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "externalDockParent"; value: DesktopEditStage.stageEnabled ? stageAbyssDockContentHost : null }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "externalLeftDockParent"; value: DesktopEditStage.stageEnabled ? stageLeftAbyssDockContentHost : null }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "externalRightDockParent"; value: DesktopEditStage.stageEnabled ? stageRightAbyssDockContentHost : null }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "liveObstacleRects"; value: window.editorLiveObstacleRects }
            }
            readonly property var editorLiveObstacleRects: {
                if (!window.editorOpen)
                    return []
                const out = []
                const pickRect = r => (r && Number(r.width) > 0 && Number(r.height) > 0) ? r : null
                const pushHost = host => {
                    if (!host || (!host.open && !host.visualResident))
                        return
                    const rect = (host.floatingPopup ? pickRect(host.floatingCardRect) : null)
                        ?? pickRect(host.record?.surface)
                        ?? pickRect(host.targetRecord?.surface)
                        ?? pickRect(host.inputBounds)
                    if (rect) {
                        out.push({
                            x: Number(rect.x),
                            y: Number(rect.y),
                            width: Number(rect.width),
                            height: Number(rect.height)
                        })
                    }
                }
                pushHost(recording)
                if (recording && recording.recoverable) {
                    const horiz = Geometry.horizontal(recording.edge)
                    const rc = recording.targetRecord?.content
                    const center = rc
                        ? (horiz ? (rc.x + rc.width * 0.5) : (rc.y + rc.height * 0.5))
                        : (horiz ? window.width * 0.5 : window.height * 0.5)
                    out.push({
                        x: horiz ? (center - 18) : (recording.edge === "left" ? 0 : window.width - 12),
                        y: horiz ? (recording.edge === "top" ? 0 : window.height - 12) : (center - 18),
                        width: horiz ? 36 : 12,
                        height: horiz ? 12 : 36
                    })
                }
                pushHost(osd)
                pushHost(notification)
                pushHost(toastBody)
                return out
            }
            property string transientPopupHoverKind: ""
            property bool transientPopupHoverDetached: false
            readonly property bool _barEditActive: window._editStageExitBarHold
                || ((!window._staggerEditStageEntry || window._editStageBarEditingReady)
                    && ((window.editorOpen && (!editorLoader.asynchronous || Boolean(editorLoader.item?._draftInitialized)))
                        || (window.widgetStageEditing && !window.editorOpen)))
            AbyssBar {
                id: bar
                outputName: window.outputName
                liquidController: liquid
                stageScale: window.editStageSettled ? window.editCard.s : 1
                stageOffsetX: window.editStageSettled ? window.editCard.x : 0
                stageOffsetY: window.editStageSettled ? window.editCard.y : 0
                leftSidebarRecord: leftPanel.progress > 0.001 ? leftPanel.record : null
                rightSidebarRecord: rightPanel.progress > 0.001 ? rightPanel.record : null
                popupObstacleRects: window.popupObstacleRects
                basePaintInsets: window.paintInsets
                edge: root.barEdge
                editing: window._barEditActive
                edgebarBlocked: corners.blocked
                edgeHoverSessionActive: window.screenEdgeHoverSessionActive
                forceRevealAll: Boolean(root.revealedBars[window.outputName])
                activeGenericPopupKind: popup.resident ? popup.activeKind : ""
                activeGenericPopupEdge: popup.activeFallbackEdge
                activeGenericPopupAlong: popup.activeAlongCenter
                activeFloatingBodyModuleIds: {
                    const ids = {}
                    if (bar.editing || bar._exitingEditSnap)
                        return ids
                    const add = (ov) => {
                        // Joined islands that already have an always-visible anchor (e.g. Workspaces)
                        // must not freeze their auto-hide peers open while a floating body overlaps them.
                        if (!ov || ov.hasAlwaysVisible === true)
                            return
                        const list = ov.memberIds
                        if (!Array.isArray(list)) return
                        for (let i = 0; i < list.length; ++i)
                            ids[String(list[i])] = true
                    }
                    if (osd.open || osd.visualResident) add(osd._effectiveDetachedOverlapRect)
                    if (notification.open || notification.visualResident) add(notification._effectiveDetachedOverlapRect)
                    if (toastBody.open || toastBody.visualResident) add(toastBody._effectiveDetachedOverlapRect)
                    if (recording.open || recording.visualResident) add(recording.effectiveDetachedOverlapRect)
                    if (polkitBody.open || polkitBody.visualResident) add(polkitBody._effectiveDetachedOverlapRect)
                    return ids
                }
                activeFloatingLiquidBridges: window._activeFloatingLiquidBridges
                hasActiveWindow: !(Config.options?.screenRecord?.hideWorkspaceWindows ?? false) && (window.desktopHasApps || Boolean(ToplevelManager.activeToplevel?.activated))
                desktopEmptyForDock: (Config.options?.screenRecord?.hideWorkspaceWindows ?? false) || (!window.desktopHasApps && !ToplevelManager.activeToplevel?.activated && !window._windowCloseDockHold && !window._windowOpenDockFastHide)
                dockSuppressedByOverlay: window.dockSuppressedByOverlay
                companionDockHeld: !window.desktopHasApps && companionExtension.dockHeld
                windowOpenDockFastHide: window._windowOpenDockFastHide
                onCommitDockPinnedApps: (placementId, nextPinned, nextHidden) => window.commitDockPinnedApps(placementId, nextPinned, nextHidden)
                dockMenuAnchorRoot: bar
                draggedIds: (editorLoader.item?._dragging ?? false) ? (editorLoader.item?.targetIds ?? []) : []
                draftState: (window._barEditActive && (window.editorOpen || window._editStageExitBarHold) && editorLoader.item?._draftInitialized) ? (editorLoader.item?.publishedDraftState ?? null) : null
                fullscreenRevealProgress: window.fullscreenRevealProgress
                suppressLiquidMorph: !window._bootLiquidSettled
                visible: window.chromePresented && field.ready && (window.editorOpen || root.barEnabledOnOutput(window.outputName))
                deferModules: GlobalStates.abyssColdPerimeterRecreatePending
                opacity: GlobalStates.abyssColdPerimeterRecreatePending
                    ? 0
                    : (AbyssRenderPolicy.fadeOnlyAnimations ? window.fullscreenRevealProgress : 1)
                anchors.fill: parent
                HoverHandler {
                    id: barHover
                    enabled: !recording.dragging
                    blocking: false
                    onHoveredChanged: {
                        const autoHideEnabled = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
                        if (hovered) {
                            if ((bar.anyDetachedModuleHovered || bar.anyAutoHideTriggerHovered)
                                    && !bar.anyEdgeAutoHideModuleHovered
                                    && !bar.anyEdgeAutoHideTriggerHovered)
                                return
                            barClose.stop()
                            liquid.cancelHoverSurfaceClose("abyssBar")
                            if (autoHideEnabled) liquid.noteHoverSurfaceActive("abyssBar", true)
                            root.setBarRevealed(window.outputName, true)
                        } else if (!revealHover.hovered) {
                            if (window.screenEdgeHoverSessionActive) {
                                if (autoHideEnabled) liquid.noteHoverSurfaceActive("abyssBar", true)
                            } else {
                                if (autoHideEnabled) liquid.noteHoverSurfaceLeave("abyssBar", true)
                                barClose.restart()
                            }
                        }
                    }
                }
                onInteraction: (edge,along,span,strength) => liquid.impulse(edge,along,span,strength)
                onLayoutRepairRequested: GlobalStates.startAbyssEditing(window.outputName)
                onNotesEditorFocusChanged: (outputName, focused) => root.setQuickNotesEditorOutput(outputName, focused)
                onPopupRequested: (kind,edge,along) => {
                    if (window._barPopupsBlockedByEdit) return
                    companionExtension.yieldToUser()
                    if (Boolean(window.popupSourceModule(kind, edge, along, true)?.detached))
                        liquid.dismissFloatingIslandPopups()
                    const same = GlobalStates.abyssPopupKind === kind
                        && GlobalStates.abyssPopupTargetOutput === window.outputName
                    // Utilities is hover-owned. A click while it is already open
                    // is an idempotent keep-open action that promotes intent to explicit.
                    if (kind === "utilities" && same) {
                        GlobalStates.abyssPopupTransient = false
                        return
                    }
                    window.closeGenericPopup()
                    if (!same) {
                        GlobalStates.abyssPopupTargetOutput = window.outputName
                        GlobalStates.abyssPopupAlong = along
                        GlobalStates.abyssPopupEdge = edge
                        GlobalStates.abyssPopupTransient = false
                        GlobalStates.abyssPopupKind = kind
                    }
                }
                onPopupHoveredRequested: (kind,edge,along) => {
                    if (recording.dragging || window._barPopupsBlockedByEdit) return
                    companionExtension.yieldToUser()
                    const same = GlobalStates.abyssPopupKind === kind
                        && GlobalStates.abyssPopupTargetOutput === window.outputName
                    if (same) {
                        if (GlobalStates.abyssPopupEdge !== edge)
                            GlobalStates.abyssPopupEdge = edge
                        if (Math.abs(Number(GlobalStates.abyssPopupAlong ?? 0) - Number(along ?? 0)) > 0.5)
                            GlobalStates.abyssPopupAlong = along
                        return
                    }
                    // Explicit/clicked generic popups outrank transient hover sweeps, except
                    // hover-switching between generic Island Popups (Rule 3 / Island #4).
                    const hoveredDetached = Boolean(window.popupSourceModule(kind, edge, along, true)?.detached)
                    if (GlobalStates.abyssPopupKind.length > 0 && !GlobalStates.abyssPopupTransient
                            && GlobalStates.abyssPopupTargetOutput === window.outputName
                            && !(hoveredDetached && popup.floatingPopup))
                        return
                    if (hoveredDetached)
                        liquid.dismissFloatingIslandPopups()
                    if (GlobalStates.abyssPopupKind === "dockAppMenu" || !liquid.sharedEdgeHoverEnabled)
                        window.closeGenericPopup()
                    GlobalStates.abyssPopupTargetOutput = window.outputName
                    GlobalStates.abyssPopupAlong = along
                    GlobalStates.abyssPopupEdge = edge
                    GlobalStates.abyssPopupTransient = true
                    GlobalStates.abyssPopupKind = kind
                }
                onPopupHoverStateChanged: (kind,edge,along,hovered) => {
                    if (!["wifi","bluetooth","utilities"].includes(kind))
                        return
                    if (hovered && !window._barPopupsBlockedByEdit) {
                        window.transientPopupHoverKind = kind
                        window.transientPopupHoverDetached = Boolean(window.popupSourceModule(kind, edge, along, true)?.detached)
                        return
                    }
                    if (window.transientPopupHoverKind === kind) {
                        window.transientPopupHoverKind = ""
                        window.transientPopupHoverDetached = false
                    }
                }
            }
            AlisCompanionSurface {
                id: companionExtension
                anchors.fill: parent
                host: window
                hostLiquid: liquid
                hostField: field
                hostBar: bar
                hostLeftPanel: leftPanel
                hostRightPanel: rightPanel
                hostCorners: corners
                hostUtility: utility
                hostBarHover: barHover
                hostRevealHover: revealHover
            }
            Item {
                id: revealTrigger
                visible: window.presented && field.ready && !window.editStageVisible && (Config.options?.bar?.autoHide?.enable ?? false)
                    && bar.hasAnyAutoHideModule
                    && GlobalStates.barOpen && (Config.options?.enabledPanels ?? []).includes("abyssBar")
                    && Geometry.targets(window.outputName,Config.options?.bar?.screenList ?? [],Quickshell.screens.map(s => s.name))
                x: root.barEdge === "right" ? window.width-width : 0
                y: root.barEdge === "bottom" ? window.height-height : 0
                width: Geometry.horizontal(root.barEdge) ? window.width : AbyssStyle.perimeterThickness
                height: Geometry.horizontal(root.barEdge) ? AbyssStyle.perimeterThickness : window.height
                HoverHandler {
                    id: revealHover
                    onHoveredChanged: {
                        const autoHideEnabled = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
                        if (hovered) {
                            barClose.stop()
                            liquid.cancelHoverSurfaceClose("abyssBar")
                            if (autoHideEnabled) liquid.noteHoverSurfaceActive("abyssBar", true)
                            root.setBarRevealed(window.outputName, true)
                        } else if (!barHover.hovered) {
                            if (window.screenEdgeHoverSessionActive) {
                                if (autoHideEnabled) liquid.noteHoverSurfaceActive("abyssBar", true)
                            } else {
                                if (autoHideEnabled) liquid.noteHoverSurfaceLeave("abyssBar", true)
                                barClose.restart()
                            }
                        }
                    }
                }
            }
            Timer {
                id: barClose; interval: 220; repeat: false
                // Hover state is transient; popup ownership has its own leases.
                // Route auto-hide retraction through the shared FIFO close queue so
                // an earlier-hovered Bar retracts before later-hovered peer surfaces.
                onTriggered: {
                    if (barHover.hovered || revealHover.hovered || window.screenEdgeHoverSessionActive) return
                    const autoHideEnabled = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
                    if (autoHideEnabled) {
                        liquid.requestHoverSurfaceClose("abyssBar", () => {
                            if (!barHover.hovered && !revealHover.hovered && !window.screenEdgeHoverSessionActive) {
                                root.setBarRevealed(window.outputName, false)
                                liquid.clearHoverSurface("abyssBar")
                            }
                        })
                    } else {
                        root.setBarRevealed(window.outputName, false)
                    }
                }
            }
            property real barProgress: root.barEnabledOnOutput(window.outputName)
                && (!bar.hasAnyAutoHideModule || bar.anyAutoHideModuleRevealed || root.barOnOutput(window.outputName)) ? 1 : 0
            Behavior on barProgress {
                enabled: AbyssStyle.motionEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                NumberAnimation { duration: AbyssStyle.motionNormal; easing.type: Easing.OutCubic }
            }
            // Module strips can expand the painted inset without changing the
            // user's physical Edge width. R02 corner ownership reads the latter.
            readonly property var configuredInsets: ModuleLayout.edgeInsetsForModules(
                [],bar.layoutOptions,Appearance.fontSizeScale,
                AbyssStyle.perimeterThickness,AbyssStyle.barThickness,false)
            readonly property var nativeInsets: bar.visible
                ? ModuleLayout.edgeInsetsForModules(bar.activePlacements,bar.layoutOptions,
                    Appearance.fontSizeScale,AbyssStyle.perimeterThickness,
                    AbyssStyle.barThickness,false)
                : configuredInsets
            // Resting bottom Screen Edge thickness at screen center for Niri Abyss Liquid window shaders
            // (excludes auto-hide Dock and floating Island Modules).
            readonly property real _restingBottomEdgeInset: {
                let inset = Math.max(0, Number(window.configuredInsets?.bottom ?? 0))
                if (bar.visible && window.width > 0) {
                    const cx = window.width * 0.5
                    const defs = bar.clearanceDeformations ?? []
                    for (let i = 0; i < defs.length; ++i) {
                        const d = defs[i]
                        if (!d || d.edge !== "bottom" || d.detachedClearance === true)
                            continue
                        const along = Number(d.along ?? 0)
                        const span = Number(d.span ?? 0)
                        if (cx >= along - 16 && cx <= along + span + 16)
                            inset = Math.max(inset, Number(d.depth ?? 0))
                    }
                }
                return Math.max(0, Math.min(160, inset))
            }
            on_RestingBottomEdgeInsetChanged: {
                if (typeof NiriService !== "undefined" && NiriService && typeof NiriService.reportAbyssBottomEdgeInset === "function")
                    NiriService.reportAbyssBottomEdgeInset(window.outputName, window._restingBottomEdgeInset)
            }
            AbyssSurfaceController {
                id: liquid
                outputName: window.outputName
                outputWidth: window.width
                outputHeight: window.height
                sharedEdgeHoverEnabled: true
                sharedEdgeHoverActive: window.screenEdgeHoverSessionActive
                hoverInteractionsSuppressed: recording.dragging
                fifoWaitCapMs: Math.max(850, (Config.options?.notificationCenter?.closeGraceMs ?? 280) * 2 + 260)
                presented: window.presented
                presentationItem: field
                fadeBackdropParent: fadeBackdropLayer
                sharedFrostedBackdropTex: sharedOutputFrostedLoader.effectTex
                sharedFrostedBackdropReady: sharedOutputFrostedLoader.ready
                sharedFrostedWallpaperUrl: sharedOutputFrostedLoader.resolvedUrl
                sharedFrostedBlurAmount: sharedOutputFrostedLoader.blurAmount
                dialogHost: dialogBody
                fifoCloseStepMs: AbyssStyle.motionEnabled ? 160 : 1
                connectionSoftness: AbyssStyle.connectionDepth
                edgeInsets: window.paintInsets
                externalBlockers: companionExtension.obstacleRects
                moduleRecords: bar.visible ? bar.deformations : []
                cornerWidthInsets: window.configuredInsets
                roundZeroCorners: bar.layoutOptions.edgeRoundZeroCorners ?? {}
                // Editing disables the mature module's input, but its handle
                // still owns the same source pixels. Do not let a popup behind
                // that handle acquire body hover and keep itself alive during
                // the gesture. Pin/keyboard requests remain independent.
                sourceInputRegions: (bar.visible ? bar.inputRegions : []).concat(
                    (window.editorOpen && (editorLoader.item?.visible ?? false)) ? (editorLoader.item?.inputRegions ?? []) : [])
                onFloatingIslandPopupPresented: _presentedPopup => {
                    if ((popup.resident
                            || (GlobalStates.abyssPopupKind.length > 0
                                && GlobalStates.resolveOutputName(GlobalStates.abyssPopupTargetOutput, []) === window.outputName))
                            && (popup.latchedFloatingPopup || popup.sourceDetached)) {
                        window.closeGenericPopup()
                    }
                }
            }
            property var _pendingWindowCloseSplashes: []
            property real _windowOpenBridgeStrength: 0
            property real _windowCloseBridgeStrength: 0
            readonly property real _windowLiquidBridgeStrength: Math.max(
                window._windowOpenBridgeStrength,
                window._windowCloseBridgeStrength
            )
            readonly property bool _windowLiquidBridgeActive: window._windowLiquidBridgeStrength > 0.001
            readonly property real _windowLiquidBridgeHalfWidth: Math.max(115, Math.min(165, window.width * 0.075))
            property bool _windowCloseDockHold: false
            property bool _windowOpenDockFastHide: false
            property int _openBridgeHoldMs: 273
            property int _openBridgeFadeOutMs: 91
            property int _closeBridgeDelayMs: 169
            property int _closeBridgeRampInMs: 52
            property int _closeBridgeHoldMs: 364
            property int _closeBridgeFadeOutMs: 65
            SequentialAnimation {
                id: windowOpenBridgeAnim
                PropertyAction {
                    target: window
                    property: "_windowOpenBridgeStrength"
                    value: 1.0
                }
                PauseAnimation { duration: window._openBridgeHoldMs }
                NumberAnimation {
                    target: window
                    property: "_windowOpenBridgeStrength"
                    to: 0.0
                    duration: window._openBridgeFadeOutMs
                    easing.type: Easing.InOutQuad
                }
            }
            SequentialAnimation {
                id: windowCloseBridgeAnim
                PauseAnimation { duration: window._closeBridgeDelayMs }
                NumberAnimation {
                    target: window
                    property: "_windowCloseBridgeStrength"
                    to: 1.0
                    duration: window._closeBridgeRampInMs
                    easing.type: Easing.OutQuad
                }
                PauseAnimation { duration: window._closeBridgeHoldMs }
                NumberAnimation {
                    target: window
                    property: "_windowCloseBridgeStrength"
                    to: 0.0
                    duration: window._closeBridgeFadeOutMs
                    easing.type: Easing.InOutQuad
                }
            }
            Timer {
                id: windowCloseDockHoldTimer
                interval: 620
                repeat: false
                onTriggered: window._windowCloseDockHold = false
            }
            Timer {
                id: windowOpenDockFastHideTimer
                interval: 160
                repeat: false
                onTriggered: window._windowOpenDockFastHide = false
            }
            function _resolveWindowBottomBridge(win, isOpen): var {
                const active = isOpen
                    ? NiriService.abyssLiquidWindowOpenActive
                    : NiriService.abyssLiquidWindowCloseActive
                if (!window.presented || !active || Number(window.paintInsets?.bottom ?? 0) <= 0.001)
                    return null
                if (String(win?.app_id ?? "").toLowerCase() === "xembedsniproxy")
                    return null
                const ws = win?.workspace_id !== undefined ? NiriService.workspaces?.[win.workspace_id] : null
                if (!ws || String(ws.output ?? "") !== window.outputName || !ws.is_active)
                    return null
                return {
                    along: window.width * 0.5,
                    span: Math.max(64, Math.min(148, window.width * 0.085))
                }
            }
            function _resolveWindowBottomSplash(win, isOpen): var {
                if (!liquid.waves.motionAllowed)
                    return null
                return window._resolveWindowBottomBridge(win, isOpen)
            }
            function _scheduleNextWindowCloseSplash(): void {
                const queue = window._pendingWindowCloseSplashes
                if (!Array.isArray(queue) || queue.length === 0) {
                    windowCloseSplashTimer.stop()
                    return
                }
                const delay = Math.max(16, queue[0].dueAt - Date.now())
                windowCloseSplashTimer.interval = delay
                windowCloseSplashTimer.restart()
            }
            Timer {
                id: windowCloseSplashTimer
                repeat: false
                onTriggered: {
                    const now = Date.now()
                    const remaining = []
                    const queue = window._pendingWindowCloseSplashes ?? []
                    for (let i = 0; i < queue.length; ++i) {
                        const entry = queue[i]
                        if (entry.dueAt <= now + 8) {
                            if (window.presented && NiriService.abyssLiquidWindowCloseActive
                                    && liquid.waves.motionAllowed && Number(window.paintInsets?.bottom ?? 0) > 0.001)
                                liquid.impulse("bottom", entry.along, entry.span, -0.46, 1.5, "close")
                        } else {
                            remaining.push(entry)
                        }
                    }
                    window._pendingWindowCloseSplashes = remaining
                    window._scheduleNextWindowCloseSplash()
                }
            }
            Connections {
                target: NiriService
                function onAbyssLiquidWindowOpenActiveChanged(): void {
                    if (!NiriService.abyssLiquidWindowOpenActive) {
                        windowOpenBridgeAnim.stop()
                        window._windowOpenBridgeStrength = 0
                        windowOpenDockFastHideTimer.stop()
                        window._windowOpenDockFastHide = false
                    }
                }
                function onAbyssLiquidWindowCloseActiveChanged(): void {
                    if (!NiriService.abyssLiquidWindowCloseActive) {
                        window._pendingWindowCloseSplashes = []
                        windowCloseSplashTimer.stop()
                        windowCloseBridgeAnim.stop()
                        window._windowCloseBridgeStrength = 0
                        windowCloseDockHoldTimer.stop()
                        window._windowCloseDockHold = false
                    }
                }
                function onWindowOpened(win): void {
                    windowCloseDockHoldTimer.stop()
                    window._windowCloseDockHold = false
                    const bridge = window._resolveWindowBottomBridge(win, true)
                    if (bridge) {
                        const sd = Math.max(0.5, Math.min(5.0, Number(NiriService.animationSlowdown) || 1.0))
                        const openDur = Math.max(120, Math.min(2000, Number(NiriService.windowOpenDurationMs) || 950))
                        window._openBridgeHoldMs = Math.max(60, Math.round(openDur * 0.42 * sd))
                        window._openBridgeFadeOutMs = Math.max(32, Math.round(openDur * 0.14 * sd))
                        window._windowOpenBridgeStrength = 1.0
                        windowOpenBridgeAnim.restart()
                        if (bar.bottomAutoHideDockMaxProgress > 0.01 && !window.dockHovered) {
                            window._windowOpenDockFastHide = true
                            windowOpenDockFastHideTimer.interval = Math.max(90, Math.round(160 * sd))
                            windowOpenDockFastHideTimer.restart()
                        }
                    }
                    const hit = window._resolveWindowBottomSplash(win, true)
                    if (!hit) return
                    liquid.impulse("bottom", hit.along, hit.span, 0.42, 1.4, "open")
                }
                function onWindowClosed(win): void {
                    const bridge = window._resolveWindowBottomBridge(win, false)
                    const sd = Math.max(0.5, Math.min(5.0, Number(NiriService.animationSlowdown) || 1.0))
                    const closeDur = Math.max(120, Math.min(2000, Number(NiriService.windowCloseDurationMs) || 950))
                    if (bridge) {
                        window._closeBridgeDelayMs = Math.max(32, Math.round(closeDur * 0.26 * sd))
                        window._closeBridgeRampInMs = Math.max(20, Math.round(closeDur * 0.08 * sd))
                        window._closeBridgeHoldMs = Math.max(80, Math.round(closeDur * 0.56 * sd))
                        window._closeBridgeFadeOutMs = Math.max(24, Math.round(closeDur * 0.10 * sd))
                        windowCloseBridgeAnim.restart()
                        if (!window.dockHovered) {
                            window._windowCloseDockHold = true
                            windowCloseDockHoldTimer.interval = Math.max(120, Math.round(closeDur * 0.94 * sd))
                            windowCloseDockHoldTimer.restart()
                        }
                    }
                    const hit = window._resolveWindowBottomSplash(win, false)
                    if (!hit) return
                    const dueAt = Date.now() + Math.round(closeDur * 0.66 * sd)
                    const next = (window._pendingWindowCloseSplashes ?? []).slice(-3)
                    next.push({ dueAt: dueAt, along: hit.along, span: hit.span })
                    next.sort((a, b) => a.dueAt - b.dueAt)
                    window._pendingWindowCloseSplashes = next
                    window._scheduleNextWindowCloseSplash()
                }
            }
            readonly property var sideObstacles: {
                // Keep the filter phase before either selected record read.
                const leftVisible = leftPanel.progress > 0.001
                const rightVisible = rightPanel.progress > 0.001
                const result = []
                if (leftVisible) result.push(leftPanel.record)
                if (rightVisible) result.push(rightPanel.record)
                return result
            }
            readonly property var popupObstacleRects: {
                const rects = []
                for (const h of window._popupHosts()) {
                    if (h.progress > 0.001 && h.record?.surface)
                        rects.push(h.record.surface)
                }
                if (popup.progress > 0.001 && popup.record?.surface)
                    rects.push(popup.record.surface)
                if (notification.progress > 0.001 && notification.record?.surface)
                    rects.push(notification.record.surface)
                if (aux.progress > 0.001 && aux.record?.surface)
                    rects.push(aux.record.surface)
                return rects
            }
            readonly property bool sidebarRevealAvailable: window.presented && field.ready && !window.editorOpen && !window.editStageVisible
                && !recording.dragging
                && (Config.options?.abyss?.sidebars?.hoverEnabled ?? true)
                && Geometry.targets(window.outputName,Config.options?.sidebar?.screenList ?? [],Quickshell.screens.map(s=>s.name))
            readonly property bool sidebarOpeningAllowed: !utility.open && !recording.dragging
                && !clipboardBody.open && !(dialogBody.open && !dialogBody._pairedWithRightPanel) && !GlobalStates.settingsNativeDialogOpen
                && !PolkitService.active && !GlobalStates.regionSelectorOpen
            function edgebarLocation(role): var {
                const targetRole = String(role ?? "")
                for (const h of window._popupHosts()) {
                    if (h.open && h.vacancyRole === targetRole) {
                        const e = String(h.edge ?? "")
                        const horiz = Geometry.horizontal(e)
                        const sp = Math.max(1, Number(h.span ?? 420))
                        const center = Number(h.along ?? 0) + sp * 0.5
                        return {
                            edge: e,
                            span: sp,
                            cx: horiz ? center : (e === "left" ? 0 : window.width),
                            cy: horiz ? (e === "top" ? 0 : window.height) : center
                        }
                    }
                }
                const isNotes = targetRole === "quickNotes"
                const moduleKind = isNotes ? "notesTimers" : "notificationActivity"
                const cfgWidth = isNotes
                    ? Number(Config.options?.quickNotes?.popupWidth ?? 420)
                    : Number(Config.options?.notificationCenter?.popupWidth ?? 420)
                const cfgHeight = isNotes
                    ? Number(Config.options?.quickNotes?.popupHeight ?? 300)
                    : Number(Config.options?.notificationCenter?.popupHeight ?? 560)
                const edgebarMode = isNotes ? corners.notesEdgebarMode : corners.centerEdgebarMode
                if (edgebarMode) {
                    const p = isNotes ? corners.notesPlacement : corners.centerPlacement
                    const e = String(p?.edge ?? (isNotes ? "left" : "right"))
                    return {
                        edge: e,
                        span: Geometry.horizontal(e) ? cfgWidth : cfgHeight,
                        cx: Number(p?.x ?? 0) + Number(p?.width ?? 14) * 0.5,
                        cy: Number(p?.y ?? 0) + Number(p?.height ?? 14) * 0.5
                    }
                }
                const rec = (bar.layoutRecords ?? []).find(r => r && r.kind === moduleKind)
                if (rec) {
                    const e = String(rec.edge ?? root.barEdge ?? "top")
                    const horiz = Geometry.horizontal(e)
                    const recH = Geometry.horizontal(String(rec.edge ?? e))
                    const cx = rec.content ? Number(rec.content.x ?? 0) + Number(rec.content.width ?? 0) * 0.5
                        : (recH ? window.width * Number(rec.position ?? 0.5) : (e === "left" ? 0 : window.width))
                    const cy = rec.content ? Number(rec.content.y ?? 0) + Number(rec.content.height ?? 0) * 0.5
                        : (!recH ? window.height * Number(rec.position ?? 0.5) : (e === "top" ? 0 : window.height))
                    return {
                        edge: e,
                        span: horiz ? cfgWidth : cfgHeight,
                        cx: horiz ? cx : (e === "left" ? 0 : window.width),
                        cy: horiz ? (e === "top" ? 0 : window.height) : cy
                    }
                }
                const fallbackEdge = isNotes ? "left" : "right"
                return {
                    edge: fallbackEdge,
                    span: cfgHeight,
                    cx: fallbackEdge === "left" ? 0 : window.width,
                    cy: window.height * 0.5
                }
            }
            function edgebarLocationPairsWithEdge(loc, sidebarEdge, sidebarDepth = 460): bool {
                const e = String(loc?.edge ?? "")
                const se = String(sidebarEdge ?? "")
                if (!e || !se) return false
                if (e === se) return true
                if (Geometry.horizontal(e) === Geometry.horizontal(se)) return false
                if (window.width <= 0 || window.height <= 0) return false
                const depth = Math.max(320, Number(sidebarDepth ?? 460))
                const halfSpan = Math.max(120, Number(loc?.span ?? 420) * 0.5)
                const inset = Number(window.nativeInsets?.[se] ?? 10)
                if (se === "left" || se === "right") {
                    const cx = Number(loc?.cx ?? (window.width * 0.5))
                    const nearDist = se === "left"
                        ? Math.max(0, (cx - halfSpan) - (inset + depth))
                        : Math.max(0, (window.width - inset - depth) - (cx + halfSpan))
                    return nearDist <= 220
                }
                const cy = Number(loc?.cy ?? (window.height * 0.5))
                const nearDist = se === "top"
                    ? Math.max(0, (cy - halfSpan) - (inset + depth))
                    : Math.max(0, (window.height - inset - depth) - (cy + halfSpan))
                return nearDist <= 220
            }
            readonly property var quickNotesLocation: window.edgebarLocation("quickNotes")
            readonly property var notificationCenterLocation: window.edgebarLocation("notificationCenter")
            readonly property bool quickNotesPairsLeft: window.edgebarLocationPairsWithEdge(window.quickNotesLocation, leftPanel.edge, leftPanel.depth)
            readonly property bool quickNotesPairsRight: window.edgebarLocationPairsWithEdge(window.quickNotesLocation, rightPanel.edge, rightPanel.depth)
            readonly property bool notificationCenterPairsLeft: window.edgebarLocationPairsWithEdge(window.notificationCenterLocation, leftPanel.edge, leftPanel.depth)
            readonly property bool notificationCenterPairsRight: window.edgebarLocationPairsWithEdge(window.notificationCenterLocation, rightPanel.edge, rightPanel.depth)
            readonly property bool quickNotesPopupOpen: corners.notesOpen
                || window._popupHosts().some(h => h.open && h.vacancyRole === "quickNotes")
            readonly property bool notificationCenterPopupOpen: corners.centerOpen
                || window._popupHosts().some(h => h.open && h.vacancyRole === "notificationCenter")
            readonly property bool leftEdgebarPopupOpen:
                (window.quickNotesPairsLeft && window.quickNotesPopupOpen)
                || (window.notificationCenterPairsLeft && window.notificationCenterPopupOpen)
            readonly property bool rightEdgebarPopupOpen:
                (window.quickNotesPairsRight && window.quickNotesPopupOpen)
                || (window.notificationCenterPairsRight && window.notificationCenterPopupOpen)
            readonly property bool overviewPopupOpen: (aux.open && GlobalStates.overviewMode === "taskview")
                || window._popupHosts().some(h => h.open && h.presentationKind === "workspaces")
            readonly property bool quickNotesDirectInteracting: corners.notesDirectInteracting
                || Boolean(bar.hoveredModuleKinds["notesTimers"])
                || window._popupHosts().some(h => Boolean(h.hostedPopup?._lingerVisible) && h.vacancyRole === "quickNotes"
                    && (h.directHovered || h.contentFocused
                        || Boolean(h.hostedPopup?.entryBridgeHeld)
                        || Boolean(h.hostedPopup?.popupPinned)
                        || Boolean(h.hostedPopup?.editorFocused)))
            readonly property bool notificationCenterDirectInteracting: corners.centerDirectInteracting
                || Boolean(bar.hoveredModuleKinds["notificationActivity"])
                || window._popupHosts().some(h => Boolean(h.hostedPopup?._lingerVisible) && h.vacancyRole === "notificationCenter"
                    && (h.directHovered || h.contentFocused
                        || Boolean(h.hostedPopup?.entryBridgeHeld)
                        || Boolean(h.hostedPopup?.exitGraceHeld)))
            readonly property bool leftEdgebarDirectInteracting:
                (window.quickNotesPairsLeft && window.quickNotesDirectInteracting)
                || (window.notificationCenterPairsLeft && window.notificationCenterDirectInteracting)
            readonly property bool rightEdgebarDirectInteracting:
                (window.quickNotesPairsRight && window.quickNotesDirectInteracting)
                || (window.notificationCenterPairsRight && window.notificationCenterDirectInteracting)
            readonly property bool overviewDirectInteracting: Boolean(bar.hoveredModuleKinds["workspaces"])
                || (aux.open && GlobalStates.overviewMode === "taskview" && (aux.vacancyHovered || aux.contentFocused))
                || window._popupHosts().some(h => Boolean(h.hostedPopup?._lingerVisible) && h.presentationKind === "workspaces" && (h.directHovered || h.contentFocused))
            readonly property bool leftSidebarDirectInteracting: leftReveal.edgeHovered
                || leftReveal.bodyHovered
                || (leftPanel.open && leftPanel.contentFocused)
            readonly property bool dialogEditorFocusHeld: dialogBody.presented
                && PopupFocus.editableDescendant(window.activeWindowFocusItem, dialogBody.contentParent)
            readonly property bool dialogDirectInteracting: dialogBody.presented
                && (dialogBodyHover.hovered || window.dialogEditorFocusHeld)
            readonly property bool rightSidebarDirectInteracting: rightReveal.edgeHovered
                || rightReveal.bodyHovered
                || (rightPanel.open && rightPanel.contentFocused)
                || (dialogBody._pairedWithRightPanel && window.dialogDirectInteracting)
            // Acyclic direct-hover union for the shared per-output Screen Edge session.
            // Must never read derived holds (peerHovered, _sharedPeerHeld, exitGraceHeld,
            // effectiveContentHovered, h.open, or edgeSessionBridgeHeld).
            readonly property bool anyBarModuleDirectHovered:
                Object.keys(bar.hoveredModuleKinds ?? ({})).some(k => Boolean(bar.hoveredModuleKinds[k]))
            readonly property bool anyStyledPopupDirectInteracting: window._popupHosts().some(h =>
                Boolean(h.hostedPopup?._lingerVisible) && !Boolean(h.floatingPopup) && (h.directHovered
                    || h.contentFocused
                    || Boolean(h.hostedPopup?.entryBridgeHeld)
                    || Boolean(h.hostedPopup?.editorFocused)))
            readonly property bool genericPopupDirectInteracting: !popup.floatingPopup && ((window.transientPopupHoverKind.length > 0 && !window.transientPopupHoverDetached)
                || (popup.open && (popup.bodyHovered || popup.triggerHovered || popup.contentFocused)))
            readonly property bool companionDirectInteracting: Boolean(companionExtension.directInteracting)
            readonly property bool barSurfaceDirectInteracting: revealHover.hovered
                || bar.anyEdgeAutoHideTriggerHovered
                || bar.anyEdgeAutoHideModuleHovered
                || (Boolean(Config.options?.bar?.autoHide?.enable ?? false) && barHover.hovered && !bar.anyDetachedModuleHovered)
            readonly property bool screenEdgeDirectHoverActive:
                window.anyBarModuleDirectHovered
                || window.anyStyledPopupDirectInteracting
                || window.leftSidebarDirectInteracting
                || window.rightSidebarDirectInteracting
                || window.dialogDirectInteracting
                || corners.notesHoverDirectInteracting
                || corners.centerHoverDirectInteracting
                || window.overviewDirectInteracting
                || window.genericPopupDirectInteracting
                || window.companionDirectInteracting
                || window.barSurfaceDirectInteracting
            readonly property bool edgeOverlayBlocked: !window.presented || !field.ready || window.editorOpen || window.editStageVisible
                || settings.open || dashboardBody.open || nexusBody.open || filesBody.open || spacedRepetitionBody.open || localMusicBody.open || exercisesTrackerBody.open || plannerBody.open
                || utility.open || aux.open || clipboardBody.open
                || GlobalStates.settingsNativeDialogOpen || PolkitService.active || GlobalStates.regionSelectorOpen
            readonly property bool hasHoverableEdgeSurfaceOpen:
                Boolean(root.revealedBars[window.outputName])
                || bar.anyEdgeHoverAutoHideModuleRevealed
                || leftPanel.open || rightPanel.open || dialogBody.open
                || (popup.open && !popup.floatingPopup) || corners.notesOpen || corners.centerOpen
                || window._popupHosts().some(h => Boolean(h.hostedPopup?._lingerVisible) && !Boolean(h.floatingPopup))
            property bool _edgeSessionBridgeLatch: false
            property bool _suppressEdgeSessionBridge: false
            readonly property bool edgeSessionBridgeHeld:
                window._edgeSessionBridgeLatch
                && !window.screenEdgeDirectHoverActive
                && !window.edgeOverlayBlocked
            readonly property bool screenEdgeHoverSessionActive:
                !window.edgeOverlayBlocked
                && (window.screenEdgeDirectHoverActive || window._edgeSessionBridgeLatch)
            function clearScreenEdgeHoverBridge(): void {
                edgeSessionBridgeTimer.stop()
                window._edgeSessionBridgeLatch = false
            }
            Timer {
                id: edgeSessionBridgeTimer
                interval: 180
                repeat: false
                onTriggered: window._edgeSessionBridgeLatch = false
            }
            onScreenEdgeDirectHoverActiveChanged: {
                if (window.screenEdgeDirectHoverActive) {
                    edgeSessionBridgeTimer.stop()
                    if (!window._suppressEdgeSessionBridge && !window.edgeOverlayBlocked)
                        window._edgeSessionBridgeLatch = true
                    return
                }
                if (window._suppressEdgeSessionBridge || window.edgeOverlayBlocked || !window.hasHoverableEdgeSurfaceOpen) {
                    window.clearScreenEdgeHoverBridge()
                    return
                }
                window._edgeSessionBridgeLatch = true
                edgeSessionBridgeTimer.restart()
            }
            onEdgeOverlayBlockedChanged: {
                if (window.edgeOverlayBlocked)
                    window.clearScreenEdgeHoverBridge()
            }
            onHasHoverableEdgeSurfaceOpenChanged: {
                if (!window.hasHoverableEdgeSurfaceOpen)
                    window.clearScreenEdgeHoverBridge()
            }
            onScreenEdgeHoverSessionActiveChanged: {
                window.syncDialogHoverSession()
                const autoHideEnabled = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
                if (window.screenEdgeHoverSessionActive) {
                    if (autoHideEnabled && Boolean(root.revealedBars[window.outputName])) {
                        barClose.stop()
                        liquid.cancelHoverSurfaceClose("abyssBar")
                        liquid.noteHoverSurfaceActive("abyssBar", true)
                    }
                    return
                }
                if (Boolean(root.revealedBars[window.outputName]) && !barHover.hovered && !revealHover.hovered) {
                    if (autoHideEnabled)
                        liquid.noteHoverSurfaceLeave("abyssBar", true)
                    barClose.restart()
                }
            }
            property bool _dialogSawHoverSession: false
            readonly property bool dialogHoverAutoClosable: dialogBody._pairedWithRightPanel
                && dialogBody.open
                && !window.dialogEditorFocusHeld
                && GlobalStates.activeContextMenuCount === 0
                && !window.overlayPopupActive
                && !polkitBody.open
                && !GlobalStates.settingsNativeDialogOpen
            readonly property bool dialogBlocksSidebarClose: dialogBody.open
                && (!window.dialogHoverAutoClosable || !window._dialogSawHoverSession)
            Timer {
                id: dialogHoverHideTimer
                interval: 240
                repeat: false
                onTriggered: {
                    if (!dialogBody.open || !window.dialogHoverAutoClosable
                            || !window._dialogSawHoverSession
                            || window.screenEdgeHoverSessionActive
                            || window.dialogDirectInteracting)
                        return
                    liquid.requestHoverSurfaceClose("dialog", () => {
                        if (!dialogBody.open || !window.dialogHoverAutoClosable
                                || !window._dialogSawHoverSession
                                || window.screenEdgeHoverSessionActive
                                || window.dialogDirectInteracting) {
                            liquid.cancelHoverSurfaceClose("dialog")
                            return
                        }
                        if (liquid.activeDialog)
                            liquid.activeDialog.dismiss()
                    })
                }
            }
            function syncDialogHoverSession(): void {
                if (!dialogBody.open || !dialogBody._pairedWithRightPanel) {
                    dialogHoverHideTimer.stop()
                    window._dialogSawHoverSession = false
                    liquid.clearHoverSurface("dialog")
                    return
                }
                if (window.screenEdgeHoverSessionActive || window.dialogDirectInteracting) {
                    window._dialogSawHoverSession = true
                    dialogHoverHideTimer.stop()
                    liquid.cancelHoverSurfaceClose("dialog")
                    liquid.noteHoverSurfaceActive("dialog", window.dialogHoverAutoClosable)
                    return
                }
                if (!window._dialogSawHoverSession) {
                    dialogHoverHideTimer.stop()
                    liquid.cancelHoverSurfaceClose("dialog")
                    return
                }
                if (!window.dialogHoverAutoClosable) {
                    dialogHoverHideTimer.stop()
                    liquid.cancelHoverSurfaceClose("dialog")
                    liquid.noteHoverSurfaceLeave("dialog", false)
                    return
                }
                liquid.noteHoverSurfaceLeave("dialog", true)
                const fifoEntry = liquid._fifoHoverState?.["dialog"]
                if (!fifoEntry?.pendingClose && !fifoEntry?.closing && !dialogHoverHideTimer.running)
                    dialogHoverHideTimer.restart()
            }
            onDialogDirectInteractingChanged: window.syncDialogHoverSession()
            onDialogHoverAutoClosableChanged: window.syncDialogHoverSession()
            Connections {
                target: liquid
                function onActiveDialogChanged(): void {
                    dialogHoverHideTimer.stop()
                    liquid.cancelHoverSurfaceClose("dialog")
                    window._dialogSawHoverSession = Boolean(liquid.activeDialog)
                        && dialogBody._pairedWithRightPanel
                        && (window.screenEdgeHoverSessionActive || window.dialogDirectInteracting)
                    window.syncDialogHoverSession()
                }
            }
            readonly property int earliestSidebarOrder: {
                const l = leftPanel.open && leftPanel.activationOrder > 0 ? leftPanel.activationOrder : 0
                const r = rightPanel.open && rightPanel.activationOrder > 0 ? rightPanel.activationOrder : 0
                if (l > 0 && r > 0) return Math.min(l, r)
                return l > 0 ? l : r
            }
            readonly property int earliestOverviewOrder: {
                let minOrder = aux.open && GlobalStates.overviewMode === "taskview" && aux.activationOrder > 0
                    ? aux.activationOrder : 0
                for (const h of window._popupHosts()) {
                    if (h.open && h.presentationKind === "workspaces" && h.activationOrder > 0)
                        minOrder = minOrder > 0 ? Math.min(minOrder, h.activationOrder) : h.activationOrder
                }
                return minOrder
            }
            function liveOverviewPopupOpen(): bool {
                return (aux.open && GlobalStates.overviewMode === "taskview")
                    || window._popupHosts().some(h => h.open && h.presentationKind === "workspaces")
            }
            function liveEarliestSidebarOrder(): int {
                const l = leftPanel.open && leftPanel.activationOrder > 0 ? leftPanel.activationOrder : 0
                const r = rightPanel.open && rightPanel.activationOrder > 0 ? rightPanel.activationOrder : 0
                if (l > 0 && r > 0) return Math.min(l, r)
                return l > 0 ? l : r
            }
            function liveEarliestOverviewOrder(): int {
                let minOrder = aux.open && GlobalStates.overviewMode === "taskview" && aux.activationOrder > 0
                    ? aux.activationOrder : 0
                for (const h of window._popupHosts()) {
                    if (h.open && h.presentationKind === "workspaces" && h.activationOrder > 0)
                        minOrder = minOrder > 0 ? Math.min(minOrder, h.activationOrder) : h.activationOrder
                }
                return minOrder
            }
            function liveSidebarPlacementPriority(panel): int {
                const ovOrder = window.liveEarliestOverviewOrder()
                return window.liveOverviewPopupOpen()
                    && ((leftPanel.open && rightPanel.open)
                        || (ovOrder > 0
                            && (panel.activationOrder <= 0 || ovOrder < panel.activationOrder)))
                    ? 1 : 2
            }
            function liveOverviewPlacementPriority(orderValue): int {
                const sbOrder = window.liveEarliestSidebarOrder()
                return (leftPanel.open && rightPanel.open)
                    || !(sbOrder > 0
                        && (orderValue <= 0 || sbOrder < orderValue))
                    ? 2 : 1
            }
            component SidebarReveal: AbyssSidebarReveal {
                required property string attachedEdge
                required property var sidebarBody
                controller: liquid
                surfaceId: sidebarBody.identity
                property bool peerOpen: false
                readonly property bool horizontal: Geometry.horizontal(attachedEdge)
                readonly property real triggerThickness: Math.max(AbyssStyle.perimeterThickness,
                    Config.options?.sidebar?.edgeOpen?.regionWidth ?? 2)
                readonly property var restingContent: sidebarBody.targetRecord.content
                readonly property real axisExtent: horizontal ? window.width : window.height
                // Closed trigger is strictly a ~180px band (~16.7% of 1080p) at the exact
                // physical center of the Screen Edge, unaffected by Quick Notes / popups.
                readonly property real closedSpan: Math.round(Math.min(220,
                    Math.max(140, axisExtent * (180 / 1080))))
                readonly property real openStart: horizontal
                    ? Math.max(0, restingContent.x)
                    : Math.max(0, restingContent.y)
                readonly property real openSpan: Math.max(closedSpan,
                    horizontal ? restingContent.width : restingContent.height)
                readonly property bool expandedEdgeSpan: sidebarBody.open
                readonly property real triggerSpan: expandedEdgeSpan
                    ? openSpan
                    : closedSpan
                readonly property real triggerCenter: axisExtent / 2
                x: attachedEdge === "right" ? window.width-width
                    : horizontal ? (expandedEdgeSpan
                        ? Math.max(0, Math.min(window.width-width, openStart))
                        : Math.max(0, Math.min(window.width-width, triggerCenter-width/2))) : 0
                y: attachedEdge === "bottom" ? window.height-height
                    : horizontal ? 0 : (expandedEdgeSpan
                        ? Math.max(0, Math.min(window.height-height, openStart))
                        : Math.max(0, Math.min(window.height-height, triggerCenter-height/2)))
                width: horizontal ? triggerSpan : triggerThickness
                height: horizontal ? triggerThickness : triggerSpan
                openingAllowed: window.sidebarOpeningAllowed
                property bool holdOpen: false
                closeBlocked: holdOpen || GlobalStates.activeContextMenuCount>0 || window.overlayPopupActive || polkitBody.open || window.dialogBlocksSidebarClose || GlobalStates.settingsNativeDialogOpen || Boolean(AlisIntergration.alisFiles?.portalActive)
                z: 220
            }
            SidebarReveal {
                id: leftReveal
                attachedEdge: leftPanel.edge
                sidebarBody: leftPanel
                holdOpen: GlobalStates.sidebarLeftHoldOpen
                available: window.sidebarRevealAvailable && (Config.options?.enabledPanels ?? []).includes("abyssSidebarLeft")
                open: leftPanel.open
                transientOpen: GlobalStates.sidebarLeftTransient
                bodyItem: leftPanel.hoverParent
                peerOpen: window.leftEdgebarPopupOpen || window.overviewPopupOpen
                peerHovered: window.screenEdgeHoverSessionActive
                onRevealRequested: GlobalStates.openSidebarLeft(window.outputName, true)
                onHideRequested: if (GlobalStates.sidebarLeftPresentationOutput===window.outputName) GlobalStates.closeSidebarLeft()
                onEdgeHoveredChanged: if (edgeHovered && !leftPanel.backgroundPreload) leftPanel.backgroundPreload = true
            }
            SidebarReveal {
                id: rightReveal
                attachedEdge: rightPanel.edge
                sidebarBody: rightPanel
                available: window.sidebarRevealAvailable && (Config.options?.enabledPanels ?? []).includes("abyssSidebarRight")
                open: rightPanel.open
                transientOpen: GlobalStates.sidebarRightTransient
                bodyItem: rightPanel.hoverParent
                peerOpen: window.rightEdgebarPopupOpen || window.overviewPopupOpen
                peerHovered: window.screenEdgeHoverSessionActive
                onRevealRequested: GlobalStates.openSidebarRight(window.outputName, true)
                onHideRequested: if (GlobalStates.sidebarRightPresentationOutput===window.outputName) GlobalStates.closeSidebarRight()
                onEdgeHoveredChanged: if (edgeHovered && !rightPanel.backgroundPreload) rightPanel.backgroundPreload = true
            }
            AbyssCorners {
                id:corners;anchors.fill:parent;controller:liquid;outputName:window.outputName
                attachmentThickness:window.nativeInsets.bottom
                edgeInsets:window.nativeInsets
                quickNotesEditorOutput: root.quickNotesEditorOutput
                presentationEnabled:window.presented && field.ready && !window.editorOpen && !window.editStageVisible
                blocked:settings.open || dashboardBody.open || nexusBody.open || filesBody.open || spacedRepetitionBody.open || localMusicBody.open || exercisesTrackerBody.open || plannerBody.open || utility.open || aux.open || clipboardBody.open
                    || GlobalStates.settingsNativeDialogOpen || PolkitService.active || GlobalStates.regionSelectorOpen || recording.dragging
                onQuickNotesEditorLeaseChanged:(outputName,focused)=>
                    root.setQuickNotesEditorOutput(outputName,focused)
            }
            AbyssBodyHost {
                id: widgetEditorBody
                identity: "widgetEditor"
                pureSlideReveal: true
                controller: liquid
                anchors.fill: parent
                outputName: window.outputName
                embeddedItem: GlobalStates.desktopWidgetEditors[window.outputName] ?? null
                readonly property var editorWorkArea: ({
                    left:window.nativeInsets.left, top:window.nativeInsets.top,
                    right:window.width-window.nativeInsets.right,
                    bottom:window.height-window.nativeInsets.bottom})
                readonly property var editorPlacement: embeddedItem?.placement ?? {edge:"bottom",along:0,span:900,depth:64}
                edge: editorPlacement.edge
                along: editorPlacement.along
                span: editorPlacement.span
                depth: editorPlacement.depth
                padding: 6
                edgeInsets: window.bodyInsets(edge,along,span)
                placementPriority: 1
                placementCanResize: false
                placementCanStackInward: false
                animatePlacementChanges: false
                stableContentSize: true
                open: window.presented && field.ready && embeddedItem !== null && GlobalStates.widgetEditMode && !DesktopEditStage.hosted(window.outputName)
                Binding {
                    target: widgetEditorBody.embeddedItem
                    property: "abyssHost"
                    value: widgetEditorBody
                    when: widgetEditorBody.embeddedItem !== null && !DesktopEditStage.hosted(window.outputName)
                    restoreMode: Binding.RestoreBindingOrValue
                }
            }
            AbyssBodyHost {
                id: leftPanel
                // Reveal clips a final-size Sidebar; controls never reflow per frame.
                stableContentSize: true
                monotonicNotificationReveal: true
                showLoadingSurface: false
                warmContent: true
                retainAfterFirstOpen: true
                // Its painted padding/shoulders also retain the hover lease.
                includeEdgeConnection: true
                identity: "leftPanel"
                // Only the actual reveal strip bridges a thicker painted Edge.
                connectionSourceRect: leftReveal.available
                    ? Qt.rect(leftReveal.x,leftReveal.y,leftReveal.width,leftReveal.height)
                    : Qt.rect(0,0,0,0)
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,ShellLayoutController.sidebarAssignments().featureSidebar)
                joinedEdge: Presentation.joinedEdge(identity,
                    window.presentation(identity),edge,along,span,
                    window.width,window.height)
                outputName: window.outputName
                vacancyRole: "featureSidebar"
                cooperativePeer: true
                placementCanShiftLaterally: false
                placementCanShiftPerpendicular: true
                readonly property bool explicitOrFocused:
                    !GlobalStates.sidebarLeftTransient || GlobalStates.sidebarLeftHoldOpen
                property bool _latchedExplicitIntent: false
                onSemanticOpenChanged: _latchedExplicitIntent = semanticOpen ? explicitOrFocused : false
                Component.onCompleted: _latchedExplicitIntent = semanticOpen ? explicitOrFocused : false
                placementIntent: _latchedExplicitIntent ? "explicit" : "hover"
                readonly property var sizeState:ShellLayoutController.currentState("featureSidebar",window.outputName)
                readonly property real minBodyWidth: Math.max(320, Number(contentItem.item?.minimumUsefulWidth ?? 320))
                readonly property real minBodyHeight: Math.max(320, Number(contentItem.item?.minimumUsefulHeight ?? 320))
                readonly property real _scaledBaseWidth: Math.round((sizeState.width ?? 460) * window.compactDensityScale)
                readonly property real _expandedDelta: GlobalStates.sidebarLeftExpanded
                    ? (window.width < 1000 ? 64 : (window.compactDisplay ? 140 : 190))
                    : 0
                readonly property real _preferredHeight: sizeState.sizeMode === "custom"
                    ? sizeState.customHeight
                    : Math.max(320, contentItem.item?.preferredContentHeight ?? window.height * 0.7)
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: false,
                    maxCrossRatio: 0.80,
                    alongMargin: Geometry.horizontal(edge) ? padding * 2 : 72,
                    crossMargin: Geometry.horizontal(edge) ? 72 : 0,
                    preferredWidth: _scaledBaseWidth + _expandedDelta,
                    preferredHeight: _preferredHeight,
                    minWidth: 260,
                    minHeight: 300,
                    minSpanWidth: minBodyWidth,
                    minSpanHeight: minBodyHeight,
                    maxWidth: GlobalStates.sidebarLeftExpanded ? 900 : 760,
                    maxHeight: 1440
                })
                maxCrossRatio: 0.80
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                placementPriority: window.overviewPopupOpen
                    && ((leftPanel.open && rightPanel.open)
                        || (window.earliestOverviewOrder > 0
                            && (leftPanel.activationOrder <= 0 || window.earliestOverviewOrder < leftPanel.activationOrder)))
                    ? 1 : 2
                placementPriorityResolver: () => window.liveSidebarPlacementPriority(leftPanel)
                open: window.presented && field.ready && (Config.options?.enabledPanels ?? []).includes("abyssSidebarLeft")
                    && GlobalStates.sidebarLeftOpen && GlobalStates.sidebarLeftPresentationOutput === window.outputName

                edgeInsets: window.bodyInsets(edge,along,span,"cava")
                along: window.sidebarAlong(identity,edge,span)
                readonly property real bodyWidth: hostMetrics.width
                readonly property real bodyHeight: hostMetrics.height
                span: hostMetrics.span
                depth: hostMetrics.depth
                source: "content/AbyssLeftContent.qml"
                onPlacementVisibleChanged: {
                    if (leftPanel.open && !leftPanel.placementVisible && !leftPanel.explicitOrFocused) {
                        Qt.callLater(() => {
                            if (leftPanel.open && !leftPanel.placementVisible && !leftPanel.explicitOrFocused) {
                                leftReveal.release()
                                GlobalStates.closeSidebarLeft()
                            }
                        })
                    }
                }
                onCloseRequested: GlobalStates.closeSidebarLeft()
            }
            AbyssBodyHost {
                id: rightPanel
                // Reveal clips a final-size Sidebar; controls never reflow per frame.
                stableContentSize: true
                monotonicNotificationReveal: true
                showLoadingSurface: false
                warmContent: true
                retainAfterFirstOpen: true
                includeEdgeConnection: true
                identity: "rightPanel"
                connectionSourceRect: rightReveal.available
                    ? Qt.rect(rightReveal.x,rightReveal.y,rightReveal.width,rightReveal.height)
                    : Qt.rect(0,0,0,0)
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,ShellLayoutController.sidebarAssignments().systemSidebar)
                joinedEdge: Presentation.joinedEdge(identity,
                    window.presentation(identity),edge,along,span,
                    window.width,window.height)
                outputName: window.outputName
                vacancyRole: "systemSidebar"
                cooperativePeer: true
                placementCanShiftLaterally: false
                placementCanShiftPerpendicular: true
                readonly property bool explicitOrFocused:
                    !GlobalStates.sidebarRightTransient
                property bool _latchedExplicitIntent: false
                onSemanticOpenChanged: _latchedExplicitIntent = semanticOpen ? explicitOrFocused : false
                Component.onCompleted: _latchedExplicitIntent = semanticOpen ? explicitOrFocused : false
                placementIntent: _latchedExplicitIntent ? "explicit" : "hover"
                readonly property var sizeState:ShellLayoutController.currentState("systemSidebar",window.outputName)
                readonly property real minBodyWidth: Math.max(360, Number(contentItem.item?.minimumUsefulWidth ?? 360))
                readonly property real minBodyHeight: Math.max(420, Number(contentItem.item?.minimumUsefulHeight ?? 420))
                readonly property real _scaledBaseWidth: Math.round((sizeState.width ?? 460) * window.compactDensityScale)
                readonly property real _preferredHeight: sizeState.sizeMode === "custom"
                    ? sizeState.customHeight
                    : Math.max(420, contentItem.item?.preferredContentHeight ?? window.height * 0.7)
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: false,
                    maxCrossRatio: 0.80,
                    alongMargin: Geometry.horizontal(edge) ? padding * 2 : 72,
                    crossMargin: Geometry.horizontal(edge) ? 72 : 0,
                    preferredWidth: _scaledBaseWidth,
                    preferredHeight: _preferredHeight,
                    minWidth: 260,
                    minHeight: 360,
                    minSpanWidth: minBodyWidth,
                    minSpanHeight: minBodyHeight,
                    maxWidth: 760,
                    maxHeight: 1440
                })
                maxCrossRatio: 0.80
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                placementPriority: window.overviewPopupOpen
                    && ((leftPanel.open && rightPanel.open)
                        || (window.earliestOverviewOrder > 0
                            && (rightPanel.activationOrder <= 0 || window.earliestOverviewOrder < rightPanel.activationOrder)))
                    ? 1 : 2
                placementPriorityResolver: () => window.liveSidebarPlacementPriority(rightPanel)
                open: window.presented && field.ready && (Config.options?.enabledPanels ?? []).includes("abyssSidebarRight")
                    && GlobalStates.sidebarRightOpen && GlobalStates.sidebarRightPresentationOutput === window.outputName

                edgeInsets: window.bodyInsets(edge,along,span,"cava")
                along: window.sidebarAlong(identity,edge,span)
                readonly property real bodyWidth: hostMetrics.width
                readonly property real bodyHeight: hostMetrics.height
                span: hostMetrics.span
                depth: hostMetrics.depth
                source: "content/AbyssRightContent.qml"
                onPlacementVisibleChanged: {
                    if (rightPanel.open && !rightPanel.placementVisible && !rightPanel.explicitOrFocused) {
                        Qt.callLater(() => {
                            if (rightPanel.open && !rightPanel.placementVisible && !rightPanel.explicitOrFocused) {
                                rightReveal.release()
                                GlobalStates.closeSidebarRight()
                            }
                        })
                    }
                }
                onCloseRequested: GlobalStates.closeSidebarRight()
            }
            AbyssGenericPopupPresenter {
                id: popup
                anchors.fill: parent
                controller: liquid
                outputName: window.outputName
                outputWidth: window.width
                outputHeight: window.height
                positions: Config.options?.abyss?.positions ?? []
                presentationInsets: window.nativeInsets
                obstacles: window.sideObstacles

                requestedKind: GlobalStates.abyssPopupKind
                suppressLiquidMorph: !window._bootLiquidSettled
                transientOpen: GlobalStates.abyssPopupTransient
                requestedOpen: window.presented && field.ready
                    && !window._barPopupsBlockedByEdit
                    && (Config.options?.enabledPanels ?? []).includes("abyssPopup")
                    && requestedKind.length > 0
                    && !(requestedKind === "dockAppMenu" && window.dockSuppressedByOverlay)
                    && GlobalStates.resolveOutputName(
                        GlobalStates.abyssPopupTargetOutput,[]) === window.outputName
                readonly property var requestedSourceModule:
                    requestedKind.length > 0
                        ? window.popupSourceModule(
                            requestedKind,
                            GlobalStates.abyssPopupEdge || root.barEdge,
                            GlobalStates.abyssPopupAlong,
                            true)
                        : null
                requestedFallbackEdge:
                    requestedSourceModule?.geometry?.edge
                        || GlobalStates.abyssPopupEdge || root.barEdge
                requestedAlongCenter:
                    requestedKind === "dockAppMenu"
                        ? GlobalStates.abyssPopupAlong
                        : (requestedSourceModule?.geometry
                            ? (Number(requestedSourceModule.geometry.along ?? 0)
                                + Number(requestedSourceModule.geometry.span ?? 0) * 0.5)
                            : GlobalStates.abyssPopupAlong)
                hoverKind: window.transientPopupHoverKind
                connectionSourceRect: window.popupSourceRect(
                    activeKind,activeFallbackEdge,activeAlongCenter)
                connectionPillRect: window.popupSourcePillRect(
                    activeKind,activeFallbackEdge,activeAlongCenter)
                sourceJoinedEdge: window.popupSourceModule(
                    activeKind,activeFallbackEdge,activeAlongCenter)?.popupJoinedEdge ?? ""
                sourceDetached: Boolean((activeKind.length > 0
                    ? window.popupSourceModule(activeKind, activeFallbackEdge, activeAlongCenter, true)
                    : requestedSourceModule)?.detached)
                requestedSourceDetached: Boolean(requestedSourceModule?.detached)
                sourceModuleHovered: Boolean(window.popupSourceModule(
                    activeKind,activeFallbackEdge,activeAlongCenter)?.hovered)
                companionVisitActive: companionExtension.utilitiesVisitActive
                peerHovered: !floatingPopup && window.screenEdgeHoverSessionActive
                bodyInsetsResolver: (edge,along,span) =>
                    window.bodyInsets(edge,along,span)

                onCloseRequested: kind => window.closeGenericPopup(kind)
            }
            // Stable slots avoid destroying/recreating a mature popup's visual
            // content when another popup opens. The controller owns slot
            // assignment; every host remains an ordinary Abyss participant so
            // anchor-preserving composition, input masks and focus arbitration
            // apply to all simultaneous popups.
            Repeater {
                id: styledPopupHosts
                model: GlobalStates.abyssColdPerimeterRecreatePending ? 0 : liquid.popupCapacity

                delegate: AbyssBodyHost {
                    id: styledPopupHost
                    suppressLiquidMorph: !window._bootLiquidSettled
                    required property int index
                    readonly property var popupEntry: liquid.popupSlots[index] ?? null
                    readonly property var hostedPopup: popupEntry?.popup ?? null
                    // Existing content HoverHandler exposes scene position only
                    // while hovered. No additional handlers or input regions.
                    readonly property var hoverProbeContentScenePoint:
                        popupContentHover.hovered
                            ? ({ x: popupContentHover.point.scenePosition.x,
                                 y: popupContentHover.point.scenePosition.y })
                            : null
                    readonly property string presentationKind: {
                        const explicitKind = String(
                            hostedPopup?.liquidPresentationKind ?? "")
                        return explicitKind.length > 0
                            ? explicitKind
                            : (hostedPopup?._liquidAnchor?.kind ?? "popup")
                    }

                    identity: "styledPopup" + index
                    // Expose Bar-module-compatible anchor metadata so nested popups opened
                    // from inside a hosted popup (e.g. unpinned SysTray overflow items) inherit
                    // the parent popup's corner join and floating Island mode instead of resetting.
                    readonly property string popupJoinedEdge:
                        appliedJoinedEdge.length > 0 ? appliedJoinedEdge : joinedEdge
                    readonly property bool detached: floatingPopup
                    stableContentSize: true
                    includeEdgeConnection: true
                    readonly property bool followEdgebarCornerAnchor:
                        Boolean(hostedPopup?._liquidAnchor?.edgebarCornerAnchor)
                    readonly property bool followModuleAnchor:
                        !followEdgebarCornerAnchor && Boolean(hostedPopup?._liquidAnchor)
                    floatingPopup: !followEdgebarCornerAnchor
                        && Boolean(hostedPopup?._liquidAnchor?.detached)
                    floatingPopupResolver: () => !styledPopupHost.followEdgebarCornerAnchor
                        && Boolean(styledPopupHost.hostedPopup?._liquidAnchor?.detached)
                    stackPolicy: "pyramid"
                    placementCanStackInward: !floatingPopup
                    pyramidAnchor: !floatingPopup
                    semanticOpenOverride:
                        hostedPopup?.liquidSemanticVisible ?? false
                    readonly property var configuredPresentation:
                        window?.presentation(presentationKind) ?? ({})
                    readonly property string configuredJoinedEdge:
                        Presentation.joinedEdge(presentationKind,
                            configuredPresentation,edge,along,span,
                            window?.width ?? 0,window?.height ?? 0)
                    readonly property string unifiedConfiguredJoinedEdge:
                        presentationKind === "notesTimers"
                            ? Presentation.joinedEdge("quickNotes",
                                window?.presentation("quickNotes") ?? ({}),edge,along,span,
                                window?.width ?? 0,window?.height ?? 0)
                            : presentationKind === "notificationActivity"
                                ? Presentation.joinedEdge("notificationCenter",
                                    window?.presentation("notificationCenter") ?? ({}),edge,along,span,
                                    window?.width ?? 0,window?.height ?? 0)
                                : ""
                    joinedEdge: (followEdgebarCornerAnchor || followModuleAnchor)
                        ? (hostedPopup?._liquidAnchor?.popupJoinedEdge ?? "")
                        : (configuredJoinedEdge.length > 0
                            ? configuredJoinedEdge
                            : unifiedConfiguredJoinedEdge.length > 0
                                ? unifiedConfiguredJoinedEdge
                                : (hostedPopup?._liquidAnchor?.popupJoinedEdge ?? ""))
                    controller: liquid
                    anchors.fill: parent
                    edge: followEdgebarCornerAnchor
                        ? (hostedPopup?._attachmentEdge ?? root?.barEdge ?? "bottom")
                        : followModuleAnchor
                            ? (hostedPopup?._attachmentEdge ?? root?.barEdge ?? "top")
                            : (window?.positionEdge(presentationKind,
                                hostedPopup?._attachmentEdge ?? root?.barEdge ?? "top") ?? "top")
                    outputName: window.outputName
                    preserveAspect: presentationKind === "workspaces"
                    readonly property bool isEdgebarRole:
                        (vacancyRole === "quickNotes" || vacancyRole === "notificationCenter")
                    readonly property bool pairsWithLeftSidebar:
                        vacancyRole === "quickNotes" ? window.quickNotesPairsLeft
                        : vacancyRole === "notificationCenter" ? window.notificationCenterPairsLeft
                        : false
                    readonly property bool pairsWithRightSidebar:
                        vacancyRole === "quickNotes" ? window.quickNotesPairsRight
                        : vacancyRole === "notificationCenter" ? window.notificationCenterPairsRight
                        : false
                    readonly property bool sameEdgeAsPairedSidebar:
                        (pairsWithLeftSidebar && edge === leftPanel.edge)
                        || (pairsWithRightSidebar && edge === rightPanel.edge)
                    placementCanShiftLaterally: !isEdgebarRole || !sameEdgeAsPairedSidebar
                    maxLateralShift: {
                        if (!placementCanShiftLaterally) return 0
                        const axisLen = Geometry.horizontal(edge) ? window.width : window.height
                        const baseShift = Math.min(
                            Math.max(240, Math.round(axisLen * 0.24)),
                            Math.max(160, Math.round(span * 0.85)))
                        if (!isEdgebarRole) return baseShift
                        const peerDepth = Math.max(
                            pairsWithLeftSidebar ? Number(leftPanel.depth ?? 0) : 0,
                            pairsWithRightSidebar ? Number(rightPanel.depth ?? 0) : 0)
                        return Math.min(Math.max(baseShift, axisLen * 0.45), Math.max(baseShift, peerDepth + 64))
                    }
                    readonly property bool explicitOrFocusedPopup:
                        !popupFifoAutoClosable
                        || Boolean(hostedPopup?.popupPinned)
                        || Boolean(hostedPopup?.editorFocused)
                        || Boolean(hostedPopup?.todoDialogOpen)
                        || Boolean(hostedPopup?.explicitForThisOutput)
                        || Boolean(hostedPopup?.keyboardInteraction)
                    property bool _latchedExplicitIntent: false
                    onSemanticOpenChanged: _latchedExplicitIntent = semanticOpen ? explicitOrFocusedPopup : false
                    onExplicitOrFocusedPopupChanged: {
                        if (semanticOpen && explicitOrFocusedPopup)
                            _latchedExplicitIntent = true
                    }
                    placementIntent: _latchedExplicitIntent ? "explicit" : "hover"
                    placementPriority: presentationKind === "workspaces"
                        ? ((leftPanel.open && rightPanel.open)
                            || !(window.earliestSidebarOrder > 0
                                && (styledPopupHost.activationOrder <= 0 || window.earliestSidebarOrder < styledPopupHost.activationOrder))
                            ? 2 : 1)
                        : isEdgebarRole
                            ? (pairsWithLeftSidebar && !pairsWithRightSidebar
                                ? leftPanel.placementPriority
                                : pairsWithRightSidebar && !pairsWithLeftSidebar
                                    ? rightPanel.placementPriority
                                    : (leftPanel.open && !rightPanel.open
                                        ? leftPanel.placementPriority
                                        : rightPanel.open && !leftPanel.open
                                            ? rightPanel.placementPriority
                                            : Math.max(leftPanel.placementPriority, rightPanel.placementPriority)))
                            : (_latchedExplicitIntent ? 1 : 0)
                    placementPriorityResolver: () => {
                        if (presentationKind === "workspaces")
                            return window.liveOverviewPlacementPriority(styledPopupHost.activationOrder)
                        if (isEdgebarRole) {
                            if (pairsWithLeftSidebar && !pairsWithRightSidebar)
                                return window.liveSidebarPlacementPriority(leftPanel)
                            if (pairsWithRightSidebar && !pairsWithLeftSidebar)
                                return window.liveSidebarPlacementPriority(rightPanel)
                            if (leftPanel.open && !rightPanel.open)
                                return window.liveSidebarPlacementPriority(leftPanel)
                            if (rightPanel.open && !leftPanel.open)
                                return window.liveSidebarPlacementPriority(rightPanel)
                            return Math.max(
                                window.liveSidebarPlacementPriority(leftPanel),
                                window.liveSidebarPlacementPriority(rightPanel))
                        }
                        return _latchedExplicitIntent ? 1 : 0
                    }
                    vacancyRole: (presentationKind === "quickNotes" || presentationKind === "notesTimers")
                        ? "quickNotes"
                        : ((presentationKind === "notificationCenter" || presentationKind === "notificationActivity")
                            ? "notificationCenter" : "")
                    vacancyExpandHorizontal: !floatingPopup && (vacancyRole.length > 0
                        || (presentationKind === "workspaces" && Geometry.horizontal(edge))
                        || ["clock", "weather", "media", "battery", "resources", "timer"].includes(presentationKind))
                    vacancyExpandVertical: !floatingPopup && (vacancyRole.length > 0
                        || (presentationKind === "workspaces" && !Geometry.horizontal(edge))
                        || ["clock", "weather", "media", "battery", "timer"].includes(presentationKind)
                        || (presentationKind === "resources" && !Geometry.horizontal(edge)))
                    open: window.presented && field.ready
                        && !window._barPopupsBlockedByEdit
                        && (hostedPopup?.presentationActive ?? false)
                        && ((hostedPopup?.requestedVisible ?? false)
                            || (((hostedPopup?.hoverActivates ?? false) || (hostedPopup?.fifoAutoClosable ?? false) || floatingPopup)
                                && (hostedPopup?._lingerVisible ?? false))
                            || (singleExternalReveal && (hostedPopup?._lingerVisible ?? false)))
                    animatePresentation: true
                    // The notification/history surface already animates
                    // StyledPopup.revealProgress on open, close and reversal.
                    // Do not multiply it by a second host availability tween:
                    // that creates an uneven double-eased slide. Other popup
                    // kinds continue to use their established host motion.
                    singleExternalReveal: presentationKind === "notificationCenter"
                        || presentationKind === "notificationActivity"
                        || presentationKind === "quickNotes"
                        || presentationKind === "notesTimers"
                        || presentationKind === "tray"
                        || presentationKind === "battery"
                        || presentationKind === "timer"
                        || presentationKind === "barContextMenu"
                    externalProgress: hostedPopup?.revealProgress ?? 0
                    embeddedItem: hostedPopup?.contentItem ?? null
                    // Unified popups originate from local mini-launchers.
                    // Exclude the SAME launcher from clearance, otherwise its
                    // own local surface displaces the popup away from the Edge
                    // and makes the inward left/right rim visibly thicker.
                    edgeInsets: window?.bodyInsets(edge,along,span,
                        (presentationKind === "notesTimers"
                         || presentationKind === "notificationActivity")
                            ? [presentationKind, "cava"]
                            : (isEdgebarRole ? "cava" : ""),
                        joinedEdge)
                        ?? ({left:0,top:0,right:0,bottom:0})
                    padding: AbyssStyle.popupPadding
                    span: (Geometry.horizontal(edge)
                        ? (embeddedItem?.implicitWidth ?? 1)
                        : (embeddedItem?.implicitHeight ?? 1))+padding*2
                    depth: (Geometry.horizontal(edge)
                        ? (embeddedItem?.implicitHeight ?? 1)
                        : (embeddedItem?.implicitWidth ?? 1))+padding*2
                    readonly property bool popupCanShrink:
                        presentationKind === "workspaces" || isEdgebarRole || presentationKind === "timer"
                    minimumSpan: popupCanShrink
                        ? Math.min(span, presentationKind === "workspaces" ? 420
                            : (presentationKind === "timer" ? (Geometry.horizontal(edge) ? 280 : 300) : 240))
                        : span
                    minimumDepth: popupCanShrink
                        ? Math.min(depth, presentationKind === "workspaces" ? 140
                            : (presentationKind === "timer" ? (Geometry.horizontal(edge) ? 300 : 280) : 180))
                        : depth
                    largeSurface: depth
                        > (Geometry.horizontal(edge) ? window.height : window.width)*.42
                    readonly property rect anchorBounds:
                        hostedPopup?._anchorRect(window?.width ?? 0,window?.height ?? 0)
                            ?? Qt.rect(0,0,0,0)
                    connectionSourceRect: {
                        const source=hostedPopup?._liquidAnchor
                        if (source?.liquidController !== liquid)
                            return Qt.rect(0,0,0,0)
                        if (source?.cornerWrap === true) {
                            const arm = Geometry.horizontal(edge)
                                ? source.geometry?.wrapHorizontalRect
                                : source.geometry?.wrapVerticalRect
                            if (arm && arm.width > 0 && arm.height > 0)
                                return Qt.rect(arm.x, arm.y, arm.width, arm.height)
                            return Qt.rect(source.x, source.y, source.width, source.height)
                        }
                        const region=source?.inputRegion
                            ?? (source?.inputBounds && source.inputBounds.width > 0 && source.inputBounds.height > 0
                                ? source.inputBounds : null)
                        // Visual anchors intentionally include the Bar's full
                        // thickness. Only its real, output-owned source pixels
                        // bound the hover corridor across the remaining gap.
                        const hasRegion = region && region.width > 0 && region.height > 0
                        const isBodyHostAnchor = source?.inputBounds !== undefined && source?.inputRegion === undefined
                        const bx = hasRegion ? region.x : (isBodyHostAnchor ? 0 : Number(source?.x ?? 0))
                        const by = hasRegion ? region.y : (isBodyHostAnchor ? 0 : Number(source?.y ?? 0))
                        const bw = hasRegion ? region.width : (isBodyHostAnchor ? 0 : Number(source?.width ?? 0))
                        const bh = hasRegion ? region.height : (isBodyHostAnchor ? 0 : Number(source?.height ?? 0))
                        if (!(bw > 0 && bh > 0))
                            return Qt.rect(0,0,0,0)
                        const jSrc = window._joinedIslandArmRect(source, edge)
                        if (jSrc.width > 0 && jSrc.height > 0) {
                            return Geometry.horizontal(edge)
                                ? Qt.rect(bx, jSrc.y, bw, jSrc.height)
                                : Qt.rect(jSrc.x, by, jSrc.width, bh)
                        }
                        return Qt.rect(bx, by, bw, bh)
                    }
                    connectionPillRect: {
                        const source=hostedPopup?._liquidAnchor
                        if (source?.liquidController !== liquid)
                            return Qt.rect(0,0,0,0)
                        if (source?.cornerWrap === true) {
                            const jArm = window._joinedIslandArmRect(source, edge)
                            if (jArm.width > 0 && jArm.height > 0)
                                return jArm
                            const arm = Geometry.horizontal(edge)
                                ? source.geometry?.wrapHorizontalRect
                                : source.geometry?.wrapVerticalRect
                            if (arm && arm.width > 0 && arm.height > 0)
                                return Qt.rect(arm.x, arm.y, arm.width, arm.height)
                            return Qt.rect(source.x, source.y, source.width, source.height)
                        }
                        const jPill = window._joinedIslandArmRect(source, edge)
                        if (jPill.width > 0 && jPill.height > 0)
                            return jPill
                        if (source?.inputBounds !== undefined && source?.inputRegion === undefined) {
                            const hostCard = source?.floatingPopup === true && source?.floatingCardRect?.width > 0
                                ? source.floatingCardRect : source.inputBounds
                            return (hostCard && hostCard.width > 0 && hostCard.height > 0)
                                ? Qt.rect(hostCard.x, hostCard.y, hostCard.width, hostCard.height)
                                : Qt.rect(0,0,0,0)
                        }
                        if (source && source.width > 0 && source.height > 0)
                            return Qt.rect(source.x, source.y, source.width, source.height)
                        const region=source?.inputRegion
                        return region ? Qt.rect(region.x,region.y,region.width,region.height) : Qt.rect(0,0,0,0)
                    }
                    along: {
                        const fallbackAlong = (Geometry.horizontal(edge)
                            ? anchorBounds.x+anchorBounds.width/2
                            : anchorBounds.y+anchorBounds.height/2)-span/2
                        return (followEdgebarCornerAnchor || followModuleAnchor)
                            ? fallbackAlong
                            : (window?.positionAlong(presentationKind,edge,span,fallbackAlong) ?? 0)
                    }
                    obstacles: window.sideObstacles

                    onPopupEntryChanged: {
                        if (!open || _isEffectivelyFloating())
                            ++_reactWaveGen
                        _fadePlacementArmed = false
                        retainedPlacement = null
                        activationOrder = 0
                        resetPyramidMotion()
                        _syncFadePlacementArmed()
                        _latchedExplicitIntent = semanticOpen ? explicitOrFocusedPopup : false
                        if (semanticOpen) markOpened(true)
                    }
                    readonly property bool hostPlacementEvicted:
                        styledPopupHost.semanticOpen && !styledPopupHost.placementVisible
                    property var _evictionTrackedPopup: null
                    function _syncPopupEvictionState(): void {
                        const current = styledPopupHost.hostedPopup
                        if (styledPopupHost._evictionTrackedPopup
                                && styledPopupHost._evictionTrackedPopup !== current) {
                            if (styledPopupHost._evictionTrackedPopup._placementEvicted !== undefined)
                                styledPopupHost._evictionTrackedPopup._placementEvicted = false
                        }
                        styledPopupHost._evictionTrackedPopup = current
                        if (current && current._placementEvicted !== undefined)
                            current._placementEvicted = styledPopupHost.hostPlacementEvicted
                    }
                    onHostPlacementEvictedChanged: styledPopupHost._syncPopupEvictionState()
                    onPlacementVisibleChanged: {
                        styledPopupHost._syncPopupEvictionState()
                        // Evicted hover-only StyledPopups close cleanly so they never resurrect later.
                        // Pinned, explicit, or text-focused popups stay temporarily hidden and auto-restore.
                        if (styledPopupHost.semanticOpen && !styledPopupHost.placementVisible
                                && !styledPopupHost.explicitOrFocusedPopup && hostedPopup) {
                            const evictedPopup = hostedPopup
                            Qt.callLater(() => {
                                if (styledPopupHost.semanticOpen && !styledPopupHost.placementVisible
                                        && !styledPopupHost.explicitOrFocusedPopup && styledPopupHost.hostedPopup === evictedPopup)
                                    evictedPopup.dismissPresentation()
                            })
                        }
                    }
                    onCloseRequested: {
                        if (floatingPopup && typeof hostedPopup?.retractPresentation === "function")
                            hostedPopup.retractPresentation()
                        else
                            hostedPopup?.dismissPresentation()
                    }
                    Component.onCompleted: {
                        _latchedExplicitIntent = semanticOpen ? explicitOrFocusedPopup : false
                        liquid.registerPopupHost(index,styledPopupHost)
                    }
                    Component.onDestruction: {
                        if (styledPopupHost._evictionTrackedPopup
                                && styledPopupHost._evictionTrackedPopup._placementEvicted !== undefined)
                            styledPopupHost._evictionTrackedPopup._placementEvicted = false
                        styledPopupHost._evictionTrackedPopup = null
                        liquid.unregisterPopupHost(index,styledPopupHost)
                    }

                    readonly property bool directHovered:
                        popupContentHover.hovered
                        || (hostedPopup?._anchorHovered ?? false)
                        || (hostedPopup?._anchorHover?.hovered ?? false)
                        || (hostedPopup?.hoverTarget?.containsMouse ?? false)
                        || (hostedPopup?.moduleHoverActive ?? false)
                    readonly property bool popupFifoAutoClosable:
                        Boolean(hostedPopup?.fifoAutoClosable
                            ?? (Boolean(hostedPopup?.hoverActivates ?? true)
                                && !(hostedPopup?.alternativeVisibleCondition ?? false)))
                    readonly property bool pairedSidebarHovered:
                        open && ((pairsWithLeftSidebar && window.leftSidebarDirectInteracting)
                            || (pairsWithRightSidebar && window.rightSidebarDirectInteracting)
                            || (presentationKind === "workspaces" && (window.leftSidebarDirectInteracting || window.rightSidebarDirectInteracting)))
                    readonly property bool sharedPeerHovered:
                        open && !floatingPopup && window.screenEdgeHoverSessionActive
                    readonly property bool _directContentHovered:
                        popupContentHover.hovered || pairedSidebarHovered
                    readonly property bool effectiveContentHovered:
                        _directContentHovered || sharedPeerHovered
                    function _syncFifoHover(): void {
                        if (!liquid) return
                        if (!open) {
                            liquid.clearHoverSurface(identity)
                            return
                        }
                        const canHoverActivate = Boolean((hostedPopup?.hoverActivates ?? false)
                            || (hostedPopup?.requestedVisible ?? false))
                        if (!canHoverActivate) {
                            liquid.noteHoverSurfaceLeave(identity, popupFifoAutoClosable)
                            return
                        }
                        if (directHovered || (open && effectiveContentHovered)) {
                            liquid.noteHoverSurfaceActive(identity, popupFifoAutoClosable)
                        } else {
                            liquid.noteHoverSurfaceLeave(identity, popupFifoAutoClosable, popupFifoAutoClosable)
                        }
                    }
                    onDirectHoveredChanged: _syncFifoHover()
                    onPopupFifoAutoClosableChanged: if (open) _syncFifoHover()
                    onOpenChanged: _syncFifoHover()
                    on_DirectContentHoveredChanged: {
                        if (hostedPopup)
                            hostedPopup._contentHovered = _directContentHovered
                    }
                    onEffectiveContentHoveredChanged: _syncFifoHover()
                    onHostedPopupChanged: {
                        styledPopupHost._syncPopupEvictionState()
                        if (hostedPopup)
                            hostedPopup._contentHovered = _directContentHovered
                        _syncFifoHover()
                    }
                    HoverHandler {
                        id: popupContentHover
                        parent: styledPopupHost.hoverParent
                        enabled: Boolean(styledPopupHost.hostedPopup?._lingerVisible)
                    }
                }
            }
            readonly property bool dockHovered: bar.anyDockHovered
            onDockHoveredChanged: {
                if (window.dockHovered && window._windowCloseDockHold) {
                    windowCloseDockHoldTimer.stop()
                    window._windowCloseDockHold = false
                }
                if (window.dockHovered && window._windowOpenDockFastHide) {
                    windowOpenDockFastHideTimer.stop()
                    window._windowOpenDockFastHide = false
                }
            }
            readonly property bool desktopHasApps: {
                if (Config.options?.screenRecord?.hideWorkspaceWindows === true)
                    return false
                if (CompositorService.isNiri) {
                    const spaces = NiriService.allWorkspaces ?? []
                    if (spaces.length > 0) {
                        const activeWs = spaces.find(ws => ws && ws.output === window.outputName && ws.is_active)
                        if (activeWs)
                            return (activeWs.active_window_id !== null && activeWs.active_window_id !== undefined)
                                || (NiriService.windows ?? []).some(w => w && w.workspace_id === activeWs.id)
                    }
                    if (ToplevelManager.activeToplevel?.activated)
                        return true
                    return !!NiriService.activeWindow
                }
                if (ToplevelManager.activeToplevel?.activated)
                    return true
                return (ToplevelManager.toplevels?.values ?? []).length > 0
            }
            readonly property int _stageActiveWsId: {
                if (!CompositorService.isNiri)
                    return -1
                const ws = (NiriService.allWorkspaces ?? []).find(w => w && w.output === window.outputName && w.is_active)
                return ws ? Number(ws.id) : -1
            }
            readonly property int _stageActiveWsIdx: {
                if (!CompositorService.isNiri)
                    return -1
                const ws = (NiriService.allWorkspaces ?? []).find(w => w && w.output === window.outputName && w.is_active)
                return ws ? Number(ws.idx ?? -1) : -1
            }
            property int _stageWsTrackedId: -1
            property int _stageWsTrackedIdx: -1
            property bool _stageWsPrevHadApps: false
            property int _stageWsSlideDir: 0
            property bool _stageWsTransitioning: false
            property bool _stageWsMaskHold: false
            Timer {
                id: stageWsTransitionTimer
                interval: 520
                repeat: false
                onTriggered: {
                    window._stageWsTransitioning = false
                    window._stageWsMaskHold = false
                }
            }
            on_StageActiveWsIdChanged: {
                if (window._windowCloseDockHold) {
                    windowCloseDockHoldTimer.stop()
                    window._windowCloseDockHold = false
                }
                if (window._windowOpenDockFastHide) {
                    windowOpenDockFastHideTimer.stop()
                    window._windowOpenDockFastHide = false
                }
                if (!window.editStageVisible && window.editStageMode.length === 0) {
                    window._stageWsTrackedId = window._stageActiveWsId
                    window._stageWsTrackedIdx = window._stageActiveWsIdx
                    window._stageWsPrevHadApps = window.desktopHasApps
                    return
                }
                if (window._stageWsTrackedId >= 0 && window._stageActiveWsId >= 0 && window._stageActiveWsId !== window._stageWsTrackedId) {
                    const prevIdx = window._stageWsTrackedIdx
                    const nextIdx = window._stageActiveWsIdx
                    window._stageWsSlideDir = (nextIdx >= 0 && prevIdx >= 0 && nextIdx !== prevIdx) ? (nextIdx > prevIdx ? 1 : -1) : 1
                    window._stageWsTransitioning = true
                    if (window._stageWsPrevHadApps || window.desktopHasApps)
                        window._stageWsMaskHold = true
                    stageWsTransitionTimer.restart()
                }
                window._stageWsTrackedId = window._stageActiveWsId
                window._stageWsTrackedIdx = window._stageActiveWsIdx
                Qt.callLater(() => {
                    if (window)
                        window._stageWsPrevHadApps = window.desktopHasApps
                })
            }
            onDesktopHasAppsChanged: {
                if (!window._stageWsTransitioning)
                    window._stageWsPrevHadApps = window.desktopHasApps
            }
            onEditStageVisibleChanged: {
                if (window.editStageVisible) {
                    window.closePopup()
                    window._editStageWarmEvicted = false
                    window._stageWallpaperWarmEvicted = false
                } else {
                    DesktopEditStage.setStageFadeOpacity(window.outputName, 1.0)
                    if (window._editStageExitEditorHold)
                        window._editStageExitEditorHold = false
                    if (window._editStageExitBarHold) {
                        Qt.callLater(() => {
                            if (typeof window !== "undefined" && window && !window.editStageVisible && !window.editorOpen)
                                window._editStageExitBarHold = false
                        })
                    }
                    stageWsTransitionTimer.stop()
                    window._stageWsTransitioning = false
                    window._stageWsMaskHold = false
                    if (window.editStageMode.length === 0 && DesktopEditStage.parkedOutput === window.outputName) {
                        Qt.callLater(() => {
                            if (typeof window !== "undefined" && window
                                    && window.editStageMode.length === 0
                                    && !window.editStageVisible
                                    && DesktopEditStage.parkedOutput === window.outputName)
                                DesktopEditStage.unpark()
                        })
                    }
                }
                window._stageWsTrackedId = window._stageActiveWsId
                window._stageWsTrackedIdx = window._stageActiveWsIdx
                window._stageWsPrevHadApps = window.desktopHasApps
            }
            // Retain the source/arrival water during a visit and its final dive.
            // This reads semantic placement and the actor's presentation, not
            // the derived scene/permission, so Dock geometry cannot bind back
            // into its own open decision. Policy reset removes the hold at once.

            function commitDockPinnedApps(placementId, nextPinned, nextHidden): void {
                const settingsPatch = { pinnedApps: nextPinned }
                if (nextHidden !== undefined)
                    settingsPatch.hiddenPinnedApps = nextHidden
                const patch = ModuleLayout.updatePlacementSettings(
                    Config.options?.abyss?.modules,
                    window.outputName,
                    placementId,
                    settingsPatch,
                    bar.placements,
                    ModuleLayout.legacyDockSnapshot(Config.options))
                if (patch)
                    Config.setNestedValues(patch)
            }
            readonly property bool dockSuppressedByOverlay: settings.open || settings.visualResident
                || dashboardBody.open || dashboardBody.visualResident
                || nexusBody.open || nexusBody.visualResident
                || filesBody.open || filesBody.visualResident
                || aux.open || aux.visualResident
                || clipboardBody.open || clipboardBody.visualResident
                || utility.open || utility.visualResident
                || wallpaperBody.open || wallpaperBody.visualResident
                || spacedRepetitionBody.open || spacedRepetitionBody.visualResident
                || localMusicBody.open || localMusicBody.visualResident
                || exercisesTrackerBody.open || exercisesTrackerBody.visualResident
                || plannerBody.open || plannerBody.visualResident
                || polkitBody.open || dialogBody.open
                || window.editorOpen || Boolean(window.editStageVisible)
                || window.desktopEditStageActive || window.wallpaperStageEditing || window.widgetStageEditing
            onDockSuppressedByOverlayChanged: {
                if (!window.dockSuppressedByOverlay)
                    return
                if (GlobalStates.abyssPopupKind === "dockAppMenu"
                        && GlobalStates.resolveOutputName(GlobalStates.abyssPopupTargetOutput, []) === window.outputName) {
                    window.closeGenericPopup("dockAppMenu")
                }
            }
            AbyssBodyHost {
                id:keyboardBody;identity:"keyboard"
                pureSlideReveal:true
                stableContentSize:true
                controller:liquid;anchors.fill:parent;outputName:window.outputName
                z:(Config.options?.osk?.keepOnTop ?? true) ? 10000 : defaultStackZ
                property string draftEdge:""
                property real draftAlong:NaN
                property real dragOriginX:0
                property real dragOriginY:0
                property bool dragActive:false
                edge:draftEdge || (["top","bottom"].includes(window.positionEdge(identity,"bottom")) ? window.positionEdge(identity,"bottom") : "bottom")
                open:window.presented && field.ready && GlobalStates.oskOpen
                    && (Config.options?.enabledPanels ?? []).includes("iiOnScreenKeyboard")
                    && GlobalStates.resolveOutputName(GlobalStates.oskTargetMonitor,[])===window.outputName
                edgeInsets:window.bodyInsets(edge,along,span)
                readonly property real naturalWidth:Math.max(1,contentItem.item?.implicitWidth ?? 970)
                readonly property real naturalHeight:Math.max(1,contentItem.item?.implicitHeight ?? 300)
                readonly property real fitScale:Math.max(.01,Math.min(1,
                    (Math.min(1010,window.width*.94)-2*padding)/naturalWidth,
                    (window.height*.72-2*padding)/naturalHeight))
                span:naturalWidth*fitScale+2*padding
                depth:naturalHeight*fitScale+2*padding
                placementCanResize:false
                along:Number.isFinite(draftAlong) ? draftAlong : window.positionAlong(identity,edge,span,window.width/2-span/2)
                source:"../onScreenKeyboard/AbyssKeyboardContent.qml"
                function beginKeyboardDrag():void {
                    dragActive=true;animatePlacementChanges=false
                    dragOriginX=inputBounds.x+inputBounds.width/2
                    dragOriginY=inputBounds.y+inputBounds.height/2
                }
                function moveKeyboardDrag(dx,dy):void {
                    if(!dragActive)return
                    draftEdge=dragOriginY+dy<window.height/2 ? "top" : "bottom"
                    draftAlong=Math.max(window.nativeInsets.left,Math.min(window.width-window.nativeInsets.right-span,dragOriginX+dx-span/2))
                }
                function finishKeyboardDrag():void {
                    if(!dragActive)return
                    dragActive=false;animatePlacementChanges=true
                    const start=window.nativeInsets.left,end=Math.max(start,window.width-window.nativeInsets.right-span)
                    Config.setNestedValue("abyss.positions",Presentation.save(Config.options?.abyss?.positions,identity,outputName,
                        {edge:edge,alignment:"custom",position:end>start ? Math.max(0,Math.min(1,(along-start)/(end-start))) : .5}))
                    draftEdge="";draftAlong=NaN
                }
                onOpenChanged:if(!open){dragActive=false;draftEdge="";draftAlong=NaN;animatePlacementChanges=true}
                onCloseRequested:GlobalStates.oskOpen=false
            }
            AbyssBodyHost {
                id:wallpaperBody;identity:"wallpaper"
                // Reveal clips the customization dock instead of resizing its cards and search row.
                stableContentSize:true
                showLoadingSurface:true
                monotonicNotificationReveal:true
                loadingTitle:Translation.tr("Wallpaper")
                loadingIcon:"wallpaper"
                loadingSkeletonKind:"wallpaper"
                controller:liquid;anchors.fill:parent;outputName:window.outputName
                edge:window.positionEdge(identity,"bottom")
                open:window.wallpaperLauncherTargetOpen && !window.desktopEditStageActive && !DesktopEditStage.wallpaperStageEnabled
                edgeInsets: window.bodyInsets(edge, along, span)
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: false,
                    widthRatio: 0.92,
                    preferredHeight: Math.max(176, (contentItem.item?.desiredDockHeight ?? 176) + padding * 2),
                    minWidth: 360,
                    minHeight: 176,
                    minSpanWidth: 420,
                    minSpanHeight: 120,
                    maxWidth: 1260,
                    maxHeight: 680
                })
                readonly property real contentWidth: hostMetrics.width
                readonly property real contentHeight: hostMetrics.height
                span: hostMetrics.span
                depth: hostMetrics.depth
                along: window.positionAlong(identity, edge, span, (Geometry.horizontal(edge) ? window.width : window.height) / 2 - span / 2)
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                source:"content/AbyssWallpaperContent.qml"
                onReadyChanged:if(ready && contentItem.item)contentItem.item.embedded=true
                onCloseRequested:GlobalStates.wallpaperLauncherOpen=false
            }
            // Distinct hosts retain their own content until retraction ends.
            // Switching the aux Loader to Overview on clipboard close briefly
            // rendered Dashboard inside the still-visible Clipboard silhouette.
            AbyssBodyHost {
                id: clipboardBody
                stableContentSize: true
                showLoadingSurface: true
                monotonicNotificationReveal: true
                loadingTitle: Translation.tr("Clipboard")
                loadingIcon: "content_paste"
                loadingSkeletonKind: "clipboard"
                identity: "clipboard"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready && GlobalStates.clipboardOpen
                    && (Config.options?.enabledPanels ?? []).includes("abyssClipboard")
                    && GlobalStates.resolveOutputName(GlobalStates.abyssClipboardTargetOutput,[]) === window.outputName
                edgeInsets: window.bodyInsets(edge, along, span)
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: false,
                    preferredWidth: Math.round(640 * window.compactDensityScale),
                    heightRatio: 0.42,
                    minWidth: 320,
                    minHeight: 220,
                    minSpanWidth: 320,
                    minSpanHeight: 220,
                    maxWidth: 680,
                    maxHeight: 540
                })
                readonly property real contentWidth: hostMetrics.width
                readonly property real contentHeight: hostMetrics.height
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, (Geometry.horizontal(edge) ? window.width : window.height) / 2 - span / 2)
                depth: hostMetrics.depth
                obstacles: window.sideObstacles
                source: "content/AbyssClipboardContent.qml"
                onCloseRequested: GlobalStates.clipboardOpen = false
            }
            AbyssBodyHost {
                id: aux
                stableContentSize: true
                showLoadingSurface: true
                monotonicNotificationReveal: true
                loadingTitle: GlobalStates.overviewMode === "taskview"
                    ? Translation.tr("Task View")
                    : Translation.tr("Overview")
                loadingIcon: "space_dashboard"
                loadingSkeletonKind: GlobalStates.overviewMode === "taskview" ? "taskview" : "overview"
                warmContent: true
                retainAfterFirstOpen: true
                idleUnloadEnabled: window._boundedIdleUnload
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 360000
                identity: "aux"
                controller: liquid
                anchors.fill: parent
                readonly property string presentationKind: "overview"
                edge: window.positionEdge(presentationKind,"bottom")
                outputName: window.outputName
                preserveAspect: GlobalStates.overviewMode === "taskview"
                cooperativeShrink: GlobalStates.overviewMode !== "taskview"
                placementIntent: "overlay"
                readonly property bool _taskViewMode: GlobalStates.overviewMode === "taskview"
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, _taskViewMode ? {
                    largeSurface: true,
                    widthRatio: 0.90,
                    preferredHeight: (contentItem.item?.desiredHeight ?? Math.min(650, window.height * 0.5)) + padding * 2,
                    minWidth: 520,
                    minHeight: 140,
                    minSpanWidth: 520,
                    minSpanHeight: 140,
                    maxWidth: 1920,
                    maxHeight: 1080
                } : {
                    largeSurface: true,
                    preferredWidth: Math.round(window.width * (Config.options?.dashboard?.widthRatio ?? 0.72)) + padding * 2,
                    preferredHeight: (contentItem.item?.desiredHeight ?? Math.round(window.height * (Config.options?.dashboard?.heightRatio ?? 0.72))) + padding * 2,
                    minWidth: 560,
                    minHeight: 104,
                    minSpanWidth: 560,
                    minSpanHeight: 380,
                    maxWidth: 1680,
                    maxHeight: 1080
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                placementPriority: GlobalStates.overviewMode !== "taskview"
                    ? 3
                    : ((leftPanel.open && rightPanel.open)
                        || !(window.earliestSidebarOrder > 0
                            && (aux.activationOrder <= 0 || window.earliestSidebarOrder < aux.activationOrder))
                        ? 2 : 1)
                placementPriorityResolver: () => GlobalStates.overviewMode !== "taskview"
                    ? 3
                    : window.liveOverviewPlacementPriority(aux.activationOrder)
                open: window.presented && field.ready && GlobalStates.overviewOpen
                    && (Config.options?.enabledPanels ?? []).includes("abyssOverview")
                    && GlobalStates.overviewPresentationOutput === window.outputName
                edgeInsets: window.bodyInsets(edge,along,span)
                padding: AbyssStyle.popupPadding
                largeSurface: true
                readonly property real contentWidth: hostMetrics.width
                readonly property real contentHeight: hostMetrics.height
                span: hostMetrics.span
                along: window.positionAlong(presentationKind,edge,span,(Geometry.horizontal(edge) ? window.width : window.height)/2-span/2)
                depth: hostMetrics.depth
                source: "content/AbyssOverviewContent.qml"
                onCloseRequested: GlobalStates.overviewOpen = false
            }
            AbyssBodyHost {
                id: settings
                stableContentSize: true
                showLoadingSurface: true
                loadingTitle: Translation.tr("Settings")
                loadingIcon: "tune"
                warmContent: true
                retainAfterFirstOpen: true
                idleUnloadEnabled: window._boundedIdleUnload
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 360000
                monotonicNotificationReveal: true
                identity: "settings"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready && GlobalStates.settingsOverlayOpen
                    && GlobalStates.settingsOverlayPresentationOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    preferredWidth: Math.round(window.width * (Config.options?.dashboard?.widthRatio ?? 0.72)) + padding * 2,
                    preferredHeight: Math.round(window.height * (Config.options?.dashboard?.heightRatio ?? 0.72)) + padding * 2,
                    minWidth: 640,
                    minHeight: 460,
                    minSpanWidth: 520,
                    minSpanHeight: 420,
                    maxWidth: 1680,
                    maxHeight: 1080
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                readonly property real _dashSpan: hostMetrics.span
                readonly property real _dashDepth: hostMetrics.depth
                span: _dashSpan
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: _dashDepth
                source: "content/AbyssSettingsContent.qml"
                onCloseRequested: GlobalStates.settingsOverlayOpen = false
            }
            AbyssBodyHost {
                id: dashboardBody
                stableContentSize: true
                showLoadingSurface: true
                readonly property string _loadingPageId: {
                    if (!GlobalStates.dashboardSelectionRestored && Config.ready) {
                        const configured = String(Config.options?.dashboard?.defaultTabId ?? "").trim()
                        if (configured.length > 0)
                            return configured
                    }
                    return String(GlobalStates.dashboardPageId ?? "dashboard")
                }
                loadingTitle: Translation.tr("Dashboard")
                loadingIcon: "dashboard"
                warmContent: true
                retainAfterFirstOpen: true
                idleUnloadEnabled: window._boundedIdleUnload
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "dashboard"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready && GlobalStates.dashboardOpen
                    && root.largeTargetOutput === window.outputName && (Config.options?.enabledPanels ?? []).includes("iiDashboard")
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: AbyssStyle.popupPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    preferredWidth: Math.round(window.width * (Config.options?.dashboard?.widthRatio ?? 0.72)) + padding * 2,
                    preferredHeight: Math.round(window.height * (Config.options?.dashboard?.heightRatio ?? 0.72)) + padding * 2,
                    minWidth: 640,
                    minHeight: 460,
                    minSpanWidth: 520,
                    minSpanHeight: 420,
                    maxWidth: 1680,
                    maxHeight: 1080
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssDashboardContent.qml"
                onCloseRequested: GlobalStates.dashboardOpen = false
            }
            AbyssBodyHost {
                id: nexusBody
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Nexus")
                loadingIcon: "hub"
                readonly property bool _keepOverlayWarm: Boolean(AlisIntergration.nexusEnabled)
                    && Boolean(AlisIntergration.nexus?.keepInTray ?? true)
                    && Boolean(AlisIntergration.nexus?.overlayMode ?? true)
                    && Boolean(AlisIntergration.nexus?.isOpen || AlisIntergration.nexus?.runningInBackground)
                warmContent: _keepOverlayWarm
                retainAfterFirstOpen: _keepOverlayWarm
                idleUnloadEnabled: window._boundedIdleUnload || !_keepOverlayWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "nexus"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready
                    && Boolean(AlisIntergration.nexusEnabled)
                    && ((Boolean(AlisIntergration.nexus?.isOpen)
                        && Boolean(AlisIntergration.nexus?.overlayMode ?? true))
                        || Boolean(AlisIntergration.nexusOpeningOverlay))
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    widthRatio: 0.90,
                    heightRatio: 0.90,
                    minWidth: 560,
                    minHeight: 420,
                    minSpanWidth: 560,
                    minSpanHeight: 420,
                    maxWidth: 1680,
                    maxHeight: 1080
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssNexusContent.qml"
                onCloseRequested: {
                    AlisIntergration.cancelPendingOverlay("nexus")
                    if (AlisIntergration.nexus) AlisIntergration.nexus.close()
                }
            }
            AbyssBodyHost {
                id: filesBody
                z: Boolean(AlisIntergration.alisFiles?.portalActive) ? 260 : defaultStackZ
                placementPriority: Boolean(AlisIntergration.alisFiles?.portalActive) ? 4.5 : 3
                placementPriorityResolver: () => Boolean(AlisIntergration.alisFiles?.portalActive) ? 4.5 : 3
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Files")
                loadingIcon: "folder_open"
                warmContent: Boolean(AlisIntergration.alisFilesEnabled) && Boolean(AlisIntergration.alisFiles)
                retainAfterFirstOpen: Boolean(AlisIntergration.alisFilesEnabled)
                idleUnloadEnabled: window._boundedIdleUnload
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "files"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: (window.presented || (window.fullscreenCovered && !GlobalStates.screenLocked && Boolean(AlisIntergration.alisFiles?.portalActive))) && field.ready
                    && Boolean(AlisIntergration.alisFilesEnabled)
                    && ((Boolean(AlisIntergration.alisFiles?.isOpen)
                        && Boolean(AlisIntergration.alisFiles?.overlayMode ?? true))
                        || Boolean(AlisIntergration.alisFilesOpeningOverlay))
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(
                    edge,
                    padding,
                    {
                        largeSurface: true,
                        widthRatio: 0.90,
                        heightRatio: 0.90,
                        minWidth: 560,
                        minHeight: 420,
                        minSpanWidth: 560,
                        minSpanHeight: 420,
                        maxWidth: 1680,
                        maxHeight: 1080
                    },
                    window.physicalFilesPortalResident ? window.physicalInsets : window.nativeInsets
                )
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.physicalFilesPortalResident ? window.physicalInsets : window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssFilesContent.qml"
                onCloseRequested: {
                    AlisIntergration.cancelPendingOverlay("alisFiles")
                    if (AlisIntergration.alisFiles) AlisIntergration.alisFiles.close()
                }
                onVisualResidentChanged: {
                    if (!filesBody.visualResident && !window.inShellFilesPortalActive)
                        window._physicalFilesPortalClosing = false
                }
                onInputBoundsChanged: {
                    if (window.inShellFilesPortalActive && (window.presented || window.physicalFilesPortalResident) && field.ready)
                        nativeInputMask.changed()
                }
                onReadyChanged: {
                    if (filesBody.ready && window.inShellFilesPortalActive && (window.presented || window.physicalFilesPortalResident) && field.ready) {
                        nativeInputMask.changed()
                        Qt.callLater(window.ensureEscapeFocus)
                    }
                }
            }
            AbyssBodyHost {
                id: spacedRepetitionBody
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Spaced Repetition")
                loadingIcon: "school"
                contentKind: "spacedRepetition"
                readonly property bool _keepOverlayWarm: Boolean(AlisIntergration.spacedRepetitionEnabled)
                    && Boolean(AlisIntergration.spacedRepetition?.keepInTray ?? false)
                    && Boolean(AlisIntergration.spacedRepetition?.overlayMode ?? true)
                    && Boolean(AlisIntergration.spacedRepetition?.isOpen || AlisIntergration.spacedRepetition?.runningInBackground)
                warmContent: _keepOverlayWarm
                retainAfterFirstOpen: _keepOverlayWarm
                idleUnloadEnabled: window._boundedIdleUnload || !_keepOverlayWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "spacedRepetition"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready
                    && Boolean(AlisIntergration.spacedRepetitionEnabled)
                    && ((Boolean(AlisIntergration.spacedRepetition?.isOpen)
                        && Boolean(AlisIntergration.spacedRepetition?.overlayMode ?? true))
                        || Boolean(AlisIntergration.spacedRepetitionOpeningOverlay))
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    widthRatio: 0.88,
                    heightRatio: 0.86,
                    minWidth: 560,
                    minHeight: 420,
                    minSpanWidth: 560,
                    minSpanHeight: 420,
                    maxWidth: 1560,
                    maxHeight: 1020
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssWorkspaceOverlayContent.qml"
                onCloseRequested: {
                    AlisIntergration.cancelPendingOverlay("spacedRepetition")
                    if (AlisIntergration.spacedRepetition) AlisIntergration.spacedRepetition.close()
                }
            }
            AbyssBodyHost {
                id: localMusicBody
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Local Music")
                loadingIcon: "library_music"
                contentKind: "localMusic"
                readonly property bool _keepOverlayWarm: Boolean(AlisIntergration.localMusicEnabled)
                    && Boolean(AlisIntergration.localMusic?.keepInTray ?? false)
                    && Boolean(AlisIntergration.localMusic?.overlayMode ?? true)
                    && Boolean(AlisIntergration.localMusic?.isOpen || AlisIntergration.localMusic?.runningInBackground)
                warmContent: _keepOverlayWarm
                retainAfterFirstOpen: _keepOverlayWarm
                idleUnloadEnabled: window._boundedIdleUnload || !_keepOverlayWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "localMusic"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready
                    && Boolean(AlisIntergration.localMusicEnabled)
                    && ((Boolean(AlisIntergration.localMusic?.isOpen)
                        && Boolean(AlisIntergration.localMusic?.overlayMode ?? true))
                        || Boolean(AlisIntergration.localMusicOpeningOverlay))
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    widthRatio: 0.88,
                    heightRatio: 0.86,
                    minWidth: 560,
                    minHeight: 420,
                    minSpanWidth: 560,
                    minSpanHeight: 420,
                    maxWidth: 1560,
                    maxHeight: 1020
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssWorkspaceOverlayContent.qml"
                onCloseRequested: {
                    AlisIntergration.cancelPendingOverlay("localMusic")
                    if (AlisIntergration.localMusic) AlisIntergration.localMusic.close()
                }
            }
            AbyssBodyHost {
                id: exercisesTrackerBody
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Exercises Tracker")
                loadingIcon: "fitness_center"
                contentKind: "exercisesTracker"
                readonly property bool _keepOverlayWarm: Boolean(AlisIntergration.exercisesTrackerEnabled)
                    && Boolean(AlisIntergration.exercisesTracker?.keepInTray ?? false)
                    && Boolean(AlisIntergration.exercisesTracker?.overlayMode ?? true)
                    && Boolean(AlisIntergration.exercisesTracker?.isOpen || AlisIntergration.exercisesTracker?.runningInBackground)
                warmContent: _keepOverlayWarm
                retainAfterFirstOpen: _keepOverlayWarm
                idleUnloadEnabled: window._boundedIdleUnload || !_keepOverlayWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "exercisesTracker"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready
                    && Boolean(AlisIntergration.exercisesTrackerEnabled)
                    && ((Boolean(AlisIntergration.exercisesTracker?.isOpen)
                        && Boolean(AlisIntergration.exercisesTracker?.overlayMode ?? true))
                        || Boolean(AlisIntergration.exercisesTrackerOpeningOverlay))
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    widthRatio: 0.90,
                    heightRatio: 0.88,
                    minWidth: 560,
                    minHeight: 420,
                    minSpanWidth: 560,
                    minSpanHeight: 420,
                    maxWidth: 1640,
                    maxHeight: 1060
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssWorkspaceOverlayContent.qml"
                onCloseRequested: {
                    AlisIntergration.cancelPendingOverlay("exercisesTracker")
                    if (AlisIntergration.exercisesTracker) AlisIntergration.exercisesTracker.close()
                }
            }
            AbyssBodyHost {
                id: plannerBody
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Planner")
                loadingIcon: "calendar_month"
                contentKind: "planner"
                readonly property bool _keepOverlayWarm: Boolean(AlisIntergration.plannerEnabled)
                    && Boolean(AlisIntergration.planner?.keepInTray ?? false)
                    && Boolean(AlisIntergration.planner?.overlayMode ?? true)
                    && Boolean(AlisIntergration.planner?.isOpen || AlisIntergration.planner?.runningInBackground)
                warmContent: _keepOverlayWarm
                retainAfterFirstOpen: _keepOverlayWarm
                idleUnloadEnabled: window._boundedIdleUnload || !_keepOverlayWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "planner"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready
                    && Boolean(AlisIntergration.plannerEnabled)
                    && ((Boolean(AlisIntergration.planner?.isOpen)
                        && Boolean(AlisIntergration.planner?.overlayMode ?? true))
                        || Boolean(AlisIntergration.plannerOpeningOverlay))
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    widthRatio: 0.90,
                    heightRatio: 0.88,
                    minWidth: 560,
                    minHeight: 420,
                    minSpanWidth: 560,
                    minSpanHeight: 420,
                    maxWidth: 1640,
                    maxHeight: 1060
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(identity, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                source: "content/AbyssWorkspaceOverlayContent.qml"
                onCloseRequested: {
                    AlisIntergration.cancelPendingOverlay("planner")
                    if (AlisIntergration.planner) AlisIntergration.planner.close()
                }
            }
            Connections {
                target: AlisIntergration
                ignoreUnknownSignals: true
                function onWorkerReleaseRequested(pluginId: string): void {
                    if (pluginId === "nexus" && (!nexusBody.open || !Boolean(AlisIntergration.nexus?.isOpen)))
                        nexusBody.evictNow()
                    else if (pluginId === "spaced_repetition" && (!spacedRepetitionBody.open || !Boolean(AlisIntergration.spacedRepetition?.isOpen)))
                        spacedRepetitionBody.evictNow()
                    else if (pluginId === "local_music" && (!localMusicBody.open || !Boolean(AlisIntergration.localMusic?.isOpen)))
                        localMusicBody.evictNow()
                    else if (pluginId === "exercises_tracker" && (!exercisesTrackerBody.open || !Boolean(AlisIntergration.exercisesTracker?.isOpen)))
                        exercisesTrackerBody.evictNow()
                    else if (pluginId === "planner" && (!plannerBody.open || !Boolean(AlisIntergration.planner?.isOpen)))
                        plannerBody.evictNow()
                }
            }
            AbyssBodyHost {
                id: notification
                identity: "notification"
                suppressLiquidMorph: !window._bootLiquidSettled
                controller: liquid
                anchors.fill: parent
                // Keep toast labels/cards at their full resting dimensions
                // behind the shrinking reveal clip. Its closing surface must
                // not relayout content as the Notification Center opens.
                stableContentSize: true
                // A short toast should glide out and back in without the
                // generic popup's second overshoot/settle animation pass.
                // Keep the existing content-size settle and timeout gates.
                monotonicNotificationReveal: true
                // Pyramid reveal/close uses the Recording pill as a visual
                // origin when nearby, while preserving the existing allocator.
                // The constant external factor reuses availabilityProgress.
                stackPolicy: "pyramid"
                externalProgress: notification.floatingPopup ? -1 : 1
                // Recording has priority over this banner when their Edge
                // anchors overlap. Snap the banner to the allocator's chosen
                // inward tier BEFORE its first reveal pixel. Animating that
                // initial reflow at the same time as the slide creates a
                // visible sideways/downward kink. Once visible, peer-induced
                // placement changes still animate as before.
                animatePlacementChanges: progress > 0.001
                // Keep the banner's ListView loaded at target size while its
                // delegates settle, before the visible reveal and allocator
                // begin. On recording stop the saved-file-path card can require
                // multiple layout passes; opening at a provisional height
                // caused repeated field/placement work during animation.
                residentContent: Notifications.popupList.length > 0
                    && !Notifications.popupInhibited
                // This host ONLY owns transient notification banners. An open
                // Notification Center has its own mature StyledPopup slot.
                // Do not repurpose a closing banner into "center" content:
                // the prior branch changed its requested height/edge while
                // its animated surface was still visually resident.
                readonly property real _placedAlong: Geometry.clampedPanelAlong(window.width, window.height,
                    window.nativeInsets, edge, along, span, padding)
                readonly property var _rawDetachedOverlapRect: window.detachedIslandOverlap(edge, _placedAlong, span)
                property var _latchedDetachedOverlapRect: null
                readonly property var _effectiveDetachedOverlapRect: notification._rawDetachedOverlapRect
                    ?? ((!notification.open && notification.visualResident) ? notification._latchedDetachedOverlapRect : null)
                on_RawDetachedOverlapRectChanged: {
                    if (notification._rawDetachedOverlapRect !== null)
                        notification._latchedDetachedOverlapRect = notification._rawDetachedOverlapRect
                    else if (notification.open || !notification.visualResident)
                        notification._latchedDetachedOverlapRect = null
                }
                readonly property var _rawInwardParent: window.floatingInwardParent(notification)
                property var _latchedInwardParent: null
                readonly property var _effectiveInwardParent: notification.stackedInward
                    ? (notification._rawInwardParent
                        ?? ((!notification.open && notification.visualResident) ? notification._latchedInwardParent : null))
                    : null
                on_RawInwardParentChanged: {
                    if (notification._rawInwardParent !== null)
                        notification._latchedInwardParent = notification._rawInwardParent
                    else if (notification.open || !notification.visualResident)
                        notification._latchedInwardParent = null
                }
                onVisualResidentChanged: {
                    if (!notification.visualResident && !notification.open) {
                        if (notification._rawDetachedOverlapRect === null)
                            notification._latchedDetachedOverlapRect = null
                        notification._latchedInwardParent = null
                    }
                }
                floatingPopup: notification._effectiveDetachedOverlapRect !== null
                useFloatingSourceBridge: false
                allowFloatingInwardStack: true
                connectionSourceRect: notification._effectiveInwardParent
                    ? notification._effectiveInwardParent.sourceRect
                    : (notification._effectiveDetachedOverlapRect
                        ? Qt.rect(
                            notification._effectiveDetachedOverlapRect.anchorX ?? notification._effectiveDetachedOverlapRect.x,
                            notification._effectiveDetachedOverlapRect.anchorY ?? notification._effectiveDetachedOverlapRect.y,
                            notification._effectiveDetachedOverlapRect.anchorWidth ?? notification._effectiveDetachedOverlapRect.width,
                            notification._effectiveDetachedOverlapRect.anchorHeight ?? notification._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRect: notification._effectiveInwardParent
                    ? notification._effectiveInwardParent.pillRect
                    : (notification._effectiveDetachedOverlapRect
                        ? Qt.rect(notification._effectiveDetachedOverlapRect.x, notification._effectiveDetachedOverlapRect.y, notification._effectiveDetachedOverlapRect.width, notification._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRadius: notification._effectiveInwardParent ? notification._effectiveInwardParent.radius : 0
                incomingLiquidBridges: window.incomingLiquidBridgesForHost(notification)
                readonly property string position: Config.options?.notifications?.position ?? "topRight"
                readonly property string presentationKind: "notifications"
                edge: window.positionEdge(presentationKind,
                    position.startsWith("bottom") ? "bottom" : "top")
                joinedEdge: (!notification.floatingPopup && window.presentation(presentationKind).joinCorner===true)
                    ? ModuleLayout.adjacentEdge({edge:edge,along:along,span:span},window.width,window.height) : ""
                outputName: window.outputName
                open: window.presented && field.ready && (!GlobalStates.notificationCenterOpen
                        && !Notifications.popupInhibited && Notifications.popupList.length > 0
                        && (contentItem.item?.popupLayoutReady ?? false)
                        && (Config.options?.enabledPanels ?? []).includes("abyssNotificationPopup")
                        && Geometry.targets(window.outputName,Config.options?.notifications?.screenList ?? [],Quickshell.screens.map(s => s.name)))
                edgeInsets: window.bodyInsets(edge,_placedAlong,span)
                readonly property real contentWidth:
                    (contentItem.item?.desiredWidth
                        ?? Appearance.sizes.notificationPopupWidth)+padding*2
                readonly property real contentHeight: Math.min(window.height*.42,
                    Math.max(100,(contentItem.item?.desiredHeight ?? 130)+padding*2))
                span: Geometry.horizontal(edge) ? contentWidth : contentHeight
                along: window.positionAlong(presentationKind,edge,span,
                    position.endsWith("Left") ? 40
                        : (Geometry.horizontal(edge) ? window.width : window.height)-span-40)
                depth: Geometry.horizontal(edge) ? contentHeight : contentWidth
                obstacles: window.sideObstacles.concat(popup.progress > 0.001 ? [popup.record] : [])
                contentKind: "popup"
                source: "content/AbyssNotificationsContent.qml"
                onCloseRequested: GlobalStates.closeNotificationCenter()
            }
            // Reload/system toasts reuse the same output-owned Abyss field.
            // ToastManager remains the single queue/timer owner; the legacy
            // independent PanelWindow is never loaded while Abyss is active.
            AbyssBodyHost {
                id: toastBody
                stableContentSize: true
                identity: "toast"
                suppressLiquidMorph: !window._bootLiquidSettled
                controller: liquid
                anchors.fill: parent
                edge: "top"
                readonly property real _placedAlong: Geometry.clampedPanelAlong(window.width, window.height,
                    window.nativeInsets, edge, along, span, padding)
                readonly property var _rawDetachedOverlapRect: window.detachedIslandOverlap(edge, _placedAlong, span)
                property var _latchedDetachedOverlapRect: null
                readonly property var _effectiveDetachedOverlapRect: toastBody._rawDetachedOverlapRect
                    ?? ((!toastBody.open && toastBody.visualResident) ? toastBody._latchedDetachedOverlapRect : null)
                on_RawDetachedOverlapRectChanged: {
                    if (toastBody._rawDetachedOverlapRect !== null)
                        toastBody._latchedDetachedOverlapRect = toastBody._rawDetachedOverlapRect
                    else if (toastBody.open || !toastBody.visualResident)
                        toastBody._latchedDetachedOverlapRect = null
                }
                readonly property var _rawInwardParent: window.floatingInwardParent(toastBody)
                property var _latchedInwardParent: null
                readonly property var _effectiveInwardParent: toastBody.stackedInward
                    ? (toastBody._rawInwardParent
                        ?? ((!toastBody.open && toastBody.visualResident) ? toastBody._latchedInwardParent : null))
                    : null
                on_RawInwardParentChanged: {
                    if (toastBody._rawInwardParent !== null)
                        toastBody._latchedInwardParent = toastBody._rawInwardParent
                    else if (toastBody.open || !toastBody.visualResident)
                        toastBody._latchedInwardParent = null
                }
                onVisualResidentChanged: {
                    if (!toastBody.visualResident && !toastBody.open) {
                        if (toastBody._rawDetachedOverlapRect === null)
                            toastBody._latchedDetachedOverlapRect = null
                        toastBody._latchedInwardParent = null
                    }
                }
                floatingPopup: toastBody._effectiveDetachedOverlapRect !== null
                useFloatingSourceBridge: false
                allowFloatingInwardStack: true
                connectionSourceRect: toastBody._effectiveInwardParent
                    ? toastBody._effectiveInwardParent.sourceRect
                    : (toastBody._effectiveDetachedOverlapRect
                        ? Qt.rect(
                            toastBody._effectiveDetachedOverlapRect.anchorX ?? toastBody._effectiveDetachedOverlapRect.x,
                            toastBody._effectiveDetachedOverlapRect.anchorY ?? toastBody._effectiveDetachedOverlapRect.y,
                            toastBody._effectiveDetachedOverlapRect.anchorWidth ?? toastBody._effectiveDetachedOverlapRect.width,
                            toastBody._effectiveDetachedOverlapRect.anchorHeight ?? toastBody._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRect: toastBody._effectiveInwardParent
                    ? toastBody._effectiveInwardParent.pillRect
                    : (toastBody._effectiveDetachedOverlapRect
                        ? Qt.rect(toastBody._effectiveDetachedOverlapRect.x, toastBody._effectiveDetachedOverlapRect.y, toastBody._effectiveDetachedOverlapRect.width, toastBody._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRadius: toastBody._effectiveInwardParent ? toastBody._effectiveInwardParent.radius : 0
                incomingLiquidBridges: window.incomingLiquidBridgesForHost(toastBody)
                joinedEdge: toastBody.floatingPopup ? "" : "right"
                stackPolicy: "pyramid"
                outputName: window.outputName
                open: window.presented && field.ready
                    && (GlobalStates.toastManager?.useAbyssPresentation ?? false)
                    && !(GlobalStates.toastManager?.suppressOnScreenToasts ?? false)
                    && (GlobalStates.toastManager?.toasts?.length ?? 0) > 0
                    && GlobalStates.toastManager?.presentationOutputName === window.outputName
                semanticOpenOverride: open && (GlobalStates.toastManager?._pendingSurfaceRemovalId ?? null) === null
                animatePresentation: false
                externalProgress: GlobalStates.toastManager?.surfaceRevealProgress ?? 0
                placementPriority: 1
                edgeInsets: window.bodyInsets(edge,_placedAlong,span)
                padding: 8
                span: (contentItem.item?.desiredWidth ?? 180)+padding*2
                depth: (contentItem.item?.desiredHeight ?? 54)+padding*2
                along: Math.max(window.nativeInsets.left,
                    window.width-window.nativeInsets.right-span)
                source: "content/AbyssToastContent.qml"
            }
            AbyssBodyHost {
                id: osd
                stableContentSize: true
                identity: "osd"
                suppressLiquidMorph: !window._bootLiquidSettled
                controller: liquid
                anchors.fill: parent
                readonly property bool _largeOverlayResident: settings.visualResident
                    || dashboardBody.visualResident
                    || nexusBody.visualResident
                    || filesBody.visualResident
                    || spacedRepetitionBody.visualResident
                    || localMusicBody.visualResident
                    || exercisesTrackerBody.visualResident
                    || plannerBody.visualResident
                    || wallpaperBody.visualResident
                    || clipboardBody.visualResident
                    || utility.visualResident
                // When a large overlay (Files, Nexus, SR, Local Music, Exercises Tracker,
                // Dashboard, Settings, etc.) is active, elevate OSD priority so the overlay
                // yields space smoothly instead of evicting Brightness/Volume OSD.
                // When no large overlay is resident, keep default priority/intent to preserve
                // Pyramid v2 neighborhood grouping with Recording/Notification popups.
                placementPriority: osd._largeOverlayResident ? 3.5 : 0
                placementPriorityResolver: () => osd._largeOverlayResident ? 3.5 : 0
                placementIntent: osd._largeOverlayResident ? "explicit" : "hover"
                // IPC/OSD joins the same output-level Pyramid neighborhood as
                // connected popups. The existing availability animation remains
                // its only reveal driver (no extra timer or independent window).
                stackPolicy: "pyramid"
                externalProgress: 1
                readonly property string presentationKind: GlobalStates.abyssOsdKind === "media" ? "mediaOsd" : GlobalStates.abyssOsdKind
                readonly property real _placedAlong: Geometry.clampedPanelAlong(window.width, window.height,
                    window.physicalOsdResident ? window.physicalInsets : window.nativeInsets,
                    edge, along, span, padding)
                readonly property var _rawDetachedOverlapRect: !window.physicalOsdResident
                    ? window.detachedIslandOverlap(edge, _placedAlong, span)
                    : null
                property var _latchedDetachedOverlapRect: null
                readonly property var _effectiveDetachedOverlapRect: window.physicalOsdResident
                    ? null
                    : (osd._rawDetachedOverlapRect
                        ?? ((!osd.open && osd.visualResident) ? osd._latchedDetachedOverlapRect : null))
                on_RawDetachedOverlapRectChanged: {
                    if (osd._rawDetachedOverlapRect !== null)
                        osd._latchedDetachedOverlapRect = osd._rawDetachedOverlapRect
                    else if (osd.open || !osd.visualResident)
                        osd._latchedDetachedOverlapRect = null
                }
                readonly property var _rawInwardParent: window.floatingInwardParent(osd)
                property var _latchedInwardParent: null
                readonly property var _effectiveInwardParent: osd.stackedInward
                    ? (osd._rawInwardParent
                        ?? ((!osd.open && osd.visualResident) ? osd._latchedInwardParent : null))
                    : null
                on_RawInwardParentChanged: {
                    if (osd._rawInwardParent !== null)
                        osd._latchedInwardParent = osd._rawInwardParent
                    else if (osd.open || !osd.visualResident)
                        osd._latchedInwardParent = null
                }
                onVisualResidentChanged: {
                    if (!osd.visualResident && !osd.open) {
                        if (osd._rawDetachedOverlapRect === null)
                            osd._latchedDetachedOverlapRect = null
                        osd._latchedInwardParent = null
                    }
                }
                floatingPopup: osd._effectiveDetachedOverlapRect !== null
                useFloatingSourceBridge: false
                allowFloatingInwardStack: true
                Binding {
                    target: osd
                    property: "externalProgress"
                    value: -1
                    when: osd.floatingPopup
                    restoreMode: Binding.RestoreBindingOrValue
                }
                connectionSourceRect: osd._effectiveInwardParent
                    ? osd._effectiveInwardParent.sourceRect
                    : (osd._effectiveDetachedOverlapRect
                        ? Qt.rect(
                            osd._effectiveDetachedOverlapRect.anchorX ?? osd._effectiveDetachedOverlapRect.x,
                            osd._effectiveDetachedOverlapRect.anchorY ?? osd._effectiveDetachedOverlapRect.y,
                            osd._effectiveDetachedOverlapRect.anchorWidth ?? osd._effectiveDetachedOverlapRect.width,
                            osd._effectiveDetachedOverlapRect.anchorHeight ?? osd._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRect: osd._effectiveInwardParent
                    ? osd._effectiveInwardParent.pillRect
                    : (osd._effectiveDetachedOverlapRect
                        ? Qt.rect(osd._effectiveDetachedOverlapRect.x, osd._effectiveDetachedOverlapRect.y, osd._effectiveDetachedOverlapRect.width, osd._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRadius: osd._effectiveInwardParent ? osd._effectiveInwardParent.radius : 0
                incomingLiquidBridges: window.incomingLiquidBridgesForHost(osd)
                edge: window.positionEdge(presentationKind,root.barEdge)
                joinedEdge: (!osd.floatingPopup && window.presentation(presentationKind).joinCorner===true)
                    ? ModuleLayout.adjacentEdge({edge:edge,along:along,span:span},window.width,window.height) : ""
                outputName: window.outputName
                open: (window.presented || window.physicalOsdRequested) && field.ready && (Config.options?.enabledPanels ?? []).includes("abyssOnScreenDisplay")
                    && !((editorLoader.item?.visible ?? false) && (editorLoader.item?.editingPopups ?? false))
                    && (GlobalStates.osdVolumeOpen || GlobalStates.osdBrightnessOpen || GlobalStates.osdMicOpen || GlobalStates.osdMediaOpen || GlobalStates.osdKeyboardLayoutOpen)
                    && Geometry.targets(window.outputName,Config.options?.osd?.screenList ?? [],Quickshell.screens.map(s => s.name))
                edgeInsets: window.physicalOsdResident ? window.physicalInsets : window.bodyInsets(edge,_placedAlong,span)
                padding: 10
                readonly property real _osdDesiredWidth: (contentItem.item?.desiredWidth ?? 0) > 0
                    ? contentItem.item.desiredWidth : Appearance.sizes.osdWidth
                readonly property real _osdDesiredHeight: (contentItem.item?.desiredHeight ?? 0) > 0
                    ? contentItem.item.desiredHeight : 48
                span: (Geometry.horizontal(edge) ? _osdDesiredWidth : _osdDesiredHeight)+padding*2
                along: Presentation.along(window.presentation(presentationKind),edge,span,window.width,window.height,
                    (Geometry.horizontal(edge) ? window.width : window.height)/2-span/2,
                    window.physicalOsdResident ? window.physicalInsets : window.nativeInsets)
                depth: (Geometry.horizontal(edge) ? _osdDesiredHeight : _osdDesiredWidth)+padding*2
                source: "content/AbyssOsdContent.qml"
                HoverHandler {
                    parent: osd.contentItem
                    enabled: osd.open
                    onHoveredChanged: {
                        if (!hovered) {
                            if (GlobalStates.abyssOsdHoverOutput === window.outputName)
                                GlobalStates.abyssOsdHoverOutput = ""
                            return
                        }
                        if (GlobalStates.abyssOsdKind === "media")
                            GlobalStates.abyssOsdHoverOutput = window.outputName
                        else if (GlobalStates.abyssOsdKind !== "voiceSearch")
                            GlobalStates.osdDismissed()
                    }
                    onEnabledChanged: {
                        if (!enabled && GlobalStates.abyssOsdHoverOutput === window.outputName)
                            GlobalStates.abyssOsdHoverOutput = ""
                    }
                }
            }
            AbyssRecordingBody {
                id: recording
                anchors.fill: parent
                controller: liquid
                suppressLiquidMorph: !window._bootLiquidSettled
                outputName: window.outputName
                targetOutput: GlobalStates.primaryScreen?.name === window.outputName
                available: window.presented && field.ready && GlobalStates.deferredPanelsReady
                enabledPanel: (Config.options?.enabledPanels ?? []).includes("iiRecordingOsd")
                nativeInsets: window.nativeInsets
                detachedOverlapRect: window.detachedIslandOverlap(edge, _placedAlong, span)
                incomingLiquidBridges: window.incomingLiquidBridgesForHost(recording)
                edgeInsets: window.bodyInsets(edge,_placedAlong,span)
            }
            AbyssBodyHost {
                id: utility
                stableContentSize: true
                monotonicNotificationReveal: true
                showLoadingSurface: true
                loadingSkeletonKind: contentKind === "session" ? "session"
                    : (contentKind === "update" ? "update"
                    : (contentKind === "cheatsheet"
                        ? ((Persistent.states?.cheatsheet?.tabIndex ?? 0) === 1 ? "elements" : "cheatsheet")
                        : "cheatsheet"))
                loadingTitle: contentKind === "cheatsheet"
                    ? ((Persistent.states?.cheatsheet?.tabIndex ?? 0) === 1 ? Translation.tr("Elements") : Translation.tr("Keybinds"))
                    : contentKind === "session" ? Translation.tr("Session")
                    : contentKind === "update" ? Translation.tr("Updates")
                    : Translation.tr("Utilities")
                loadingIcon: contentKind === "cheatsheet"
                    ? ((Persistent.states?.cheatsheet?.tabIndex ?? 0) === 1 ? "experiment" : "keyboard")
                    : contentKind === "session" ? "power_settings_new"
                    : contentKind === "update" ? "system_update"
                    : "widgets"
                property string retainedKind: "session"
                readonly property real fallbackWidth: contentKind === "cheatsheet" ? 1100 : contentKind === "session" ? 660 : 640
                readonly property real fallbackHeight: contentKind === "cheatsheet" ? 750 : contentKind === "session" ? 448 : 740
                z: 15
                identity: "utility"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(contentKind,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready && root.utilityKind.length > 0
                    && root.largeTargetOutput === window.outputName
                    && (Config.options?.enabledPanels ?? []).includes(root.utilityIdentifier)
                largeSurface: true
                padding: window.compactDisplay ? AbyssStyle.popupPadding : AbyssStyle.contentPadding
                readonly property var hostMetrics: window.overlayHostMetrics(edge, padding, {
                    largeSurface: true,
                    preferredWidth: (contentItem.item?.desiredWidth ?? fallbackWidth) + padding * 2,
                    preferredHeight: (contentItem.item?.desiredHeight ?? fallbackHeight) + padding * 2,
                    minWidth: 360,
                    minHeight: 240,
                    minSpanWidth: 360,
                    minSpanHeight: 240,
                    maxWidth: 1680,
                    maxHeight: 1080
                })
                minimumSpan: hostMetrics.minSpan
                minimumDepth: hostMetrics.minDepth
                edgeInsets: window.bodyInsets(edge, along, span)
                span: hostMetrics.span
                along: window.positionAlong(contentKind, edge, span, ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2)
                depth: hostMetrics.depth
                // A closing host still paints its previous feature. Empty
                // utilityKind must not select the Update fallback mid-slide.
                contentKind: root.utilityKind || retainedKind
                onContentKindChanged: if(contentKind) retainedKind=contentKind
                onReadyChanged: if (ready && presented && typeof contentItem?.item?.focusPrimarySurface === "function") Qt.callLater(() => utility?.contentItem?.item?.focusPrimarySurface?.())
                source: "content/AbyssUtilityContent.qml"
                onCloseRequested: root.closeUtility()
            }
            AbyssBodyHost {
                id: polkitBody
                pureSlideReveal: true
                suppressLiquidMorph: !window._bootLiquidSettled
                stableContentSize: true
                placementCanResize: false
                z: 25
                placementPriority: 5
                placementIntent: "modal"
                identity: "polkit"
                objectName: "abyssPolkitBody"
                controller: liquid
                anchors.fill: parent
                outputName: window.outputName
                edge: window.positionEdge(identity, "top")
                readonly property real _placedAlong: Geometry.clampedPanelAlong(window.width, window.height,
                    window.physicalPolkitResident ? window.physicalInsets : window.nativeInsets,
                    edge, along, span, padding)
                readonly property var _rawDetachedOverlapRect: !window.physicalPolkitResident
                    ? window.detachedIslandOverlap(edge, _placedAlong, span)
                    : null
                property var _latchedDetachedOverlapRect: null
                readonly property var _effectiveDetachedOverlapRect: window.physicalPolkitResident
                    ? null
                    : (polkitBody._rawDetachedOverlapRect
                        ?? ((!polkitBody.open && polkitBody.visualResident) ? polkitBody._latchedDetachedOverlapRect : null))
                on_RawDetachedOverlapRectChanged: {
                    if (polkitBody._rawDetachedOverlapRect !== null)
                        polkitBody._latchedDetachedOverlapRect = polkitBody._rawDetachedOverlapRect
                    else if (polkitBody.open || !polkitBody.visualResident)
                        polkitBody._latchedDetachedOverlapRect = null
                }
                readonly property var _rawInwardParent: window.floatingInwardParent(polkitBody)
                property var _latchedInwardParent: null
                readonly property var _effectiveInwardParent: polkitBody.stackedInward
                    ? (polkitBody._rawInwardParent
                        ?? ((!polkitBody.open && polkitBody.visualResident) ? polkitBody._latchedInwardParent : null))
                    : null
                on_RawInwardParentChanged: {
                    if (polkitBody._rawInwardParent !== null)
                        polkitBody._latchedInwardParent = polkitBody._rawInwardParent
                    else if (polkitBody.open || !polkitBody.visualResident)
                        polkitBody._latchedInwardParent = null
                }
                onVisualResidentChanged: {
                    if (!polkitBody.visualResident && !polkitBody.open) {
                        if (polkitBody._rawDetachedOverlapRect === null)
                            polkitBody._latchedDetachedOverlapRect = null
                        polkitBody._latchedInwardParent = null
                    }
                }
                floatingPopup: polkitBody._effectiveDetachedOverlapRect !== null
                useFloatingSourceBridge: false
                allowFloatingInwardStack: true
                connectionSourceRect: polkitBody._effectiveInwardParent
                    ? polkitBody._effectiveInwardParent.sourceRect
                    : (polkitBody._effectiveDetachedOverlapRect
                        ? Qt.rect(
                            polkitBody._effectiveDetachedOverlapRect.anchorX ?? polkitBody._effectiveDetachedOverlapRect.x,
                            polkitBody._effectiveDetachedOverlapRect.anchorY ?? polkitBody._effectiveDetachedOverlapRect.y,
                            polkitBody._effectiveDetachedOverlapRect.anchorWidth ?? polkitBody._effectiveDetachedOverlapRect.width,
                            polkitBody._effectiveDetachedOverlapRect.anchorHeight ?? polkitBody._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRect: polkitBody._effectiveInwardParent
                    ? polkitBody._effectiveInwardParent.pillRect
                    : (polkitBody._effectiveDetachedOverlapRect
                        ? Qt.rect(polkitBody._effectiveDetachedOverlapRect.x, polkitBody._effectiveDetachedOverlapRect.y, polkitBody._effectiveDetachedOverlapRect.width, polkitBody._effectiveDetachedOverlapRect.height)
                        : Qt.rect(0, 0, 0, 0))
                connectionPillRadius: polkitBody._effectiveInwardParent ? polkitBody._effectiveInwardParent.radius : 0
                incomingLiquidBridges: window.incomingLiquidBridgesForHost(polkitBody)
                joinedEdge: polkitBody.floatingPopup ? "" : Presentation.joinedEdge(
                    identity, window.presentation(identity), edge, along, span, window.width, window.height)
                open: !GlobalStates.screenLocked && (window.presented || window.fullscreenCovered) && field.ready
                    && PolkitService.available && PolkitService.active
                    && window.abyssOwnsPolkit
                    && (root.polkitTargetOutput.length > 0
                        ? root.polkitTargetOutput === window.outputName
                        : root.largeTargetOutput === window.outputName)
                span: (Geometry.horizontal(edge)
                    ? (contentItem.item?.desiredWidth ?? 400)
                    : (contentItem.item?.desiredHeight ?? 240)) + padding * 2
                depth: (Geometry.horizontal(edge)
                    ? (contentItem.item?.desiredHeight ?? 240)
                    : (contentItem.item?.desiredWidth ?? 400)) + padding * 2
                along: Presentation.along(
                    window.presentation(identity), edge, span, window.width, window.height,
                    ((Geometry.horizontal(edge) ? window.width : window.height) - span) / 2,
                    window.physicalPolkitResident ? window.physicalInsets : window.nativeInsets)
                edgeInsets: window.physicalPolkitResident ? window.physicalInsets : window.bodyInsets(edge, _placedAlong, span)
                source: "content/AbyssPolkitContent.qml"
                onCloseRequested: PolkitService.cancel()
            }
            AbyssBodyHost {
                id: dialogBody
                stableContentSize: true
                monotonicNotificationReveal: true
                symmetricSlideMotion: true
                padding: AbyssStyle.popupPadding
                readonly property bool _pairedWithRightPanel:
                    (rightPanel.open || rightPanel.visualResident) && dialogBody.edge === rightPanel.edge
                z: _pairedWithRightPanel ? defaultStackZ : 20
                placementPriority: _pairedWithRightPanel ? rightPanel.placementPriority : 4
                placementPriorityResolver: () => dialogBody._pairedWithRightPanel
                    ? window.liveSidebarPlacementPriority(rightPanel) : 4
                placementIntent: _pairedWithRightPanel ? rightPanel.placementIntent : "hover"
                placementOrderOverride: _pairedWithRightPanel && rightPanel.activationOrder > 0
                    ? (rightPanel.activationOrder - 0.5) : -1
                placementCanShiftLaterally: !_pairedWithRightPanel
                identity: "dialog"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity, rightPanel.edge)
                joinedEdge: _pairedWithRightPanel ? rightPanel.joinedEdge : ""
                outputName: window.outputName
                vacancyRole: _pairedWithRightPanel
                    ? ""
                    : ((liquid.activeDialog?.liquidVacancyExpandable ?? true)
                        ? String(liquid.activeDialog?.liquidVacancyRole ?? "")
                        : "")
                vacancyExpandHorizontal: _pairedWithRightPanel
                    ? Geometry.horizontal(edge)
                    : (vacancyRole.length > 0 && !floatingPopup)
                vacancyExpandVertical: _pairedWithRightPanel
                    ? !Geometry.horizontal(edge)
                    : (vacancyRole.length > 0 && !floatingPopup)
                open: window.presented && field.ready && liquid.activeDialog !== null
                embeddedItem: liquid.presentedDialog
                readonly property real _dialogWidth: Math.min(
                    Math.max(280, window.width - window.nativeInsets.left - window.nativeInsets.right - 72),
                    Math.round(liquid.presentedDialog?.liquidWidth ?? 370))
                readonly property real _dialogHeight: Math.min(
                    Math.max(220, window.height - window.nativeInsets.top - window.nativeInsets.bottom - 72),
                    Math.round(liquid.presentedDialog?.liquidHeight ?? 440))
                readonly property real _rightPanelSpan: Number(rightPanel.requestedRecord?.span ?? 0) > 0
                    ? Number(rightPanel.requestedRecord.span) : Number(rightPanel.span)
                readonly property real _rightPanelDepth: Number(rightPanel.requestedRecord?.targetDepth ?? 0) > 0
                    ? Number(rightPanel.requestedRecord.targetDepth) : Number(rightPanel.depth)
                readonly property real _rightPanelAlong: Number(rightPanel.requestedRecord?.span ?? 0) > 0
                    ? Number(rightPanel.requestedRecord.along) : Number(rightPanel.along)
                readonly property real _matchedSpan: Math.min(
                    Math.max(220, (Geometry.horizontal(edge)
                        ? (window.width - window.nativeInsets.left - window.nativeInsets.right)
                        : (window.height - window.nativeInsets.top - window.nativeInsets.bottom)) - padding * 2),
                    _rightPanelSpan)
                readonly property real _matchedDepth: Math.min(
                    Math.max(220, (Geometry.horizontal(edge)
                        ? (window.height - window.nativeInsets.top - window.nativeInsets.bottom)
                        : (window.width - window.nativeInsets.left - window.nativeInsets.right)) * 0.42),
                    _rightPanelDepth)
                span: _pairedWithRightPanel
                    ? _matchedSpan
                    : ((Geometry.horizontal(edge) ? _dialogWidth : _dialogHeight)+padding*2)
                depth: _pairedWithRightPanel
                    ? _matchedDepth
                    : ((Geometry.horizontal(edge) ? _dialogHeight : _dialogWidth)+padding*2)
                minimumDepth: _pairedWithRightPanel ? Math.min(depth, 340) : depth
                along: _pairedWithRightPanel
                    ? _rightPanelAlong
                    : window.positionAlong(identity,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
                edgeInsets: _pairedWithRightPanel ? rightPanel.edgeInsets : window.bodyInsets(edge,along,span)
                onOpenChanged: window.syncDialogHoverSession()
                on_PairedWithRightPanelChanged: window.syncDialogHoverSession()
                onPresentedChanged: Qt.callLater(window.ensureEscapeFocus)
                onCloseRequested: if (liquid.activeDialog) liquid.activeDialog.dismiss()
                readonly property bool directHovered: dialogBodyHover.hovered
                HoverHandler {
                    id: dialogBodyHover
                    parent: dialogBody.hoverParent
                    enabled: dialogBody.presented
                }
            }
            // Sequential, idle-gated background warmup after startup so the
            // user's very first open of Dashboard, Settings, Nexus, Sidebars,
            // Wallpaper Launcher, or Clipboard is instantaneous
            // without causing any startup or active-interaction frame drops.
            readonly property bool warmupTargetOutput: window.presented && field.ready
                && GlobalStates.shellEntryReady && GlobalStates.deferredPanelsReady
                && !GlobalStates.abyssColdPerimeterRecreatePending
                && !GlobalStates.screenLocked
                && root.largeTargetOutput === window.outputName
            readonly property bool sidebarWarmupIdle: warmupTargetOutput
                && !window.anyInteractiveBodyPresented
                && !window.anyBodyVisualResident
                && !liquid.popupsOpen
            readonly property bool warmupIdle: sidebarWarmupIdle
                && !companionExtension.motionBusy
            readonly property bool _warmupSidebarsPending: window._warmupCursor < 2
            readonly property bool _keepPanelsWarm: PowerQuality.keepPanelsWarmAllowed(
                AbyssRenderPolicy.animationProfile,
                Boolean(Config.options?.performance?.keepPanelsWarm ?? false))
            // Keep bounded idle unload active in Balanced & Power Saver even when
            // keepPanelsWarm is enabled; only Performance pins warm panels indefinitely.
            readonly property bool _boundedIdleUnload: !window._keepPanelsWarm
                || AbyssRenderPolicy.animationProfile !== "performance"
            property int _warmupCursor: 0
            property bool _editStageWarmReady: false
            property bool _editStageWarmEvicted: false
            on_KeepPanelsWarmChanged: {
                if (_keepPanelsWarm) {
                    window._editStageWarmEvicted = false
                    for (const entry of window._warmupQueue) {
                        if (entry?.host)
                            entry.host._idleEvicted = false
                    }
                    const idx = window._warmupQueue.findIndex(e => e.enabled && e.host && !e.host.backgroundPreload)
                    if (idx >= 0 && window._warmupCursor > idx)
                        window._warmupCursor = idx
                } else if (!window.editStageVisible) {
                    window._editStageWarmReady = false
                }
            }
            property bool _warmupMemoryRefreshRequested: false
            property int _warmupMemoryProbeCursor: -1
            property int _warmupMemoryProbeBaseRev: -1
            readonly property bool _heavyWarmupWithinBudget: !MemoryPressureService.enabled
                || (MemoryPressureService.currentCommittedAnonMb < 650
                    && (MemoryPressureService.currentVramTotalMb <= 0
                        || MemoryPressureService.currentVramRatio < MemoryPressureService.vramRatioThreshold))
            // Zero-RSS .qmlc bytecode precompilation destroys each QQmlComponent wrapper
            // as soon as Ready is reached, so it only pauses near the actual memory-pressure
            // ceiling rather than the lower keepPanelsWarm QQuickItem residency budget.
            readonly property bool _typeCacheWithinBudget: !MemoryPressureService.enabled
                || (MemoryPressureService.currentCommittedAnonMb < MemoryPressureService.pssAnonThresholdMb
                    && (MemoryPressureService.currentVramTotalMb <= 0
                        || MemoryPressureService.currentVramRatio < MemoryPressureService.vramRatioThreshold))
            readonly property var _warmupQueue: [
                { host: leftPanel, enabled: (Config.options?.enabledPanels ?? []).includes("abyssSidebarLeft") },
                { host: rightPanel, enabled: (Config.options?.enabledPanels ?? []).includes("abyssSidebarRight") },
                { host: dashboardBody, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget && (Config.options?.enabledPanels ?? []).includes("iiDashboard") },
                { host: settings, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget },
                { host: nexusBody, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget && Boolean(AlisIntergration.nexusEnabled) && Boolean(AlisIntergration.nexus?.runningInBackground) },
                { host: filesBody, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget && Boolean(AlisIntergration.alisFilesEnabled) && Boolean(AlisIntergration.alisFiles?.isOpen) }
            ]
            Connections {
                target: AlisIntergration
                function onNexusEnabledChanged() {
                    if (window._keepPanelsWarm && AlisIntergration.nexusEnabled && !nexusBody.backgroundPreload && !nexusBody._idleEvicted) {
                        const nexusIdx = window._warmupQueue.findIndex(e => e.host === nexusBody);
                        if (nexusIdx >= 0 && window._warmupCursor > nexusIdx)
                            window._warmupCursor = nexusIdx;
                    }
                }
                function onAlisFilesEnabledChanged() {
                    if (window._keepPanelsWarm && AlisIntergration.alisFilesEnabled && !filesBody.backgroundPreload && !filesBody._idleEvicted) {
                        const filesIdx = window._warmupQueue.findIndex(e => e.host === filesBody);
                        if (filesIdx >= 0 && window._warmupCursor > filesIdx)
                            window._warmupCursor = filesIdx;
                    }
                }
            }
            Connections {
                target: DesktopEditStage
                function onWallpaperStageEnabledChanged() {
                    if (DesktopEditStage.wallpaperStageEnabled)
                        wallpaperBody.backgroundPreload = false
                }
            }
            // Out-of-process .qmlc bytecode precompilation (`scripts/lib/precompile-qmlcache.py`)
            // writes disk caches post-install/update without pinning 40+ compiled QQmlComponent
            // trees inside the live qs process's QQmlTypeLoader memory.
            Timer {
                id: backgroundWarmupTimer
                interval: window._warmupCursor >= 2 && window._keepPanelsWarm ? 500
                    : (window._warmupCursor === 0 ? 350
                        : (window._warmupCursor === 1 ? 450 : 1200))
                repeat: true
                readonly property bool _useSidebarIdleGate: window._warmupSidebarsPending
                running: (_useSidebarIdleGate ? window.sidebarWarmupIdle : window.warmupIdle)
                    && (window._warmupCursor < window._warmupQueue.length
                        || (window._keepPanelsWarm && window._heavyWarmupWithinBudget && !window._editStageWarmReady && !window._editStageWarmEvicted))
                onTriggered: {
                    if (!(_useSidebarIdleGate ? window.sidebarWarmupIdle : window.warmupIdle))
                        return
                    while (window._warmupCursor < window._warmupQueue.length) {
                        const entry = window._warmupQueue[window._warmupCursor]
                        const host = entry?.host ?? null
                        if (!host || !entry.enabled || host._idleEvicted) {
                            window._warmupMemoryProbeCursor = -1
                            window._warmupCursor++
                            continue
                        }
                        if ((host === dashboardBody || host === settings || host === nexusBody || host === filesBody)
                                && MemoryPressureService.enabled) {
                            if (window._warmupMemoryProbeCursor !== window._warmupCursor) {
                                window._warmupMemoryProbeCursor = window._warmupCursor
                                window._warmupMemoryProbeBaseRev = MemoryPressureService.smapsRevision
                                window._warmupMemoryRefreshRequested = true
                                MemoryPressureService.refreshStats()
                                return
                            }
                            if (MemoryPressureService.smapsRevision === window._warmupMemoryProbeBaseRev)
                                return
                            if (!window._heavyWarmupWithinBudget) {
                                window._warmupMemoryProbeCursor = -1
                                window._warmupCursor++
                                continue
                            }
                        }
                        if (!host.backgroundPreload) {
                            host.backgroundPreload = true
                            return
                        }
                        if (host.contentItem.status === Loader.Loading || !host._rawContentReady) {
                            return
                        }
                        window._warmupMemoryProbeCursor = -1
                        window._warmupCursor++
                        continue
                    }
                    if (window._keepPanelsWarm && !window._editStageWarmEvicted && window._heavyWarmupWithinBudget)
                        window._editStageWarmReady = true
                }
            }
            Item {
                id: stageDesktopWallpaperFallback
                z: -2
                anchors.fill: parent
                clip: true
                visible: window.editStageVisible && (window.desktopHasApps || window._stageWsMaskHold)
                opacity: (window.desktopHasApps || window._stageWsMaskHold) ? 1.0 : 0.0
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled && stageDesktopWallpaperFallback.visible
                        && !window.desktopHasApps && !window._stageWsMaskHold
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                readonly property string targetLogicalPath: {
                    if (!visible || (!window.desktopHasApps && !window._stageWsMaskHold))
                        return "";
                    if (window._stageWillParkApps && !window._stageParkFailedOnEntry && !window._stageWsMaskHold)
                        return "";
                    if (window.editStageMode.length === 0 && _displayedSource === "")
                        return "";
                    if (Wallpapers.internalPreviewActive && Wallpapers.internalPreviewPath.length > 0
                            && (Wallpapers.internalPreviewMonitor.length === 0 || Wallpapers.internalPreviewMonitor === window.outputName)) {
                        return String(Wallpapers.internalPreviewPath);
                    }
                    return WallpaperListener.wallpaperPathForScreen(window.screen);
                }
                readonly property string targetSource: {
                    const p = stageDesktopWallpaperFallback.targetLogicalPath;
                    if (!p)
                        return "";
                    if (Wallpapers.isVideoFile(p)) {
                        void Wallpapers.videoFirstFrames;
                        const ff = Wallpapers.getVideoFirstFramePath(p);
                        if (ff)
                            return (ff.startsWith("file://") ? ff : "file://" + ff) + "?ff=1";
                        Wallpapers.ensureVideoFirstFrame(p);
                        return "";
                    }
                    const encoded = FileUtils.trimFileProtocol(p).split("/").map(seg => encodeURIComponent(seg)).join("/");
                    return encoded.length > 0 ? ("file://" + encoded) : "";
                }
                property int _activeSlot: 0
                property string _displayedSource: ""
                property string _slot0LogicalPath: ""
                property string _slot1LogicalPath: ""
                onTargetSourceChanged: {
                    const nextUrl = String(targetSource ?? "");
                    if (!nextUrl || !visible) {
                        fallbackImg0.source = "";
                        fallbackImg1.source = "";
                        _displayedSource = "";
                        return;
                    }
                    if (_displayedSource === "") {
                        if (_activeSlot === 0)
                            _slot0LogicalPath = targetLogicalPath;
                        else
                            _slot1LogicalPath = targetLogicalPath;
                        const activeImg = _activeSlot === 0 ? fallbackImg0 : fallbackImg1;
                        activeImg.source = nextUrl;
                        _displayedSource = nextUrl;
                        return;
                    }
                    if (nextUrl === _displayedSource)
                        return;
                    const standbySlot = _activeSlot === 0 ? 1 : 0;
                    if (standbySlot === 0)
                        _slot0LogicalPath = targetLogicalPath;
                    else
                        _slot1LogicalPath = targetLogicalPath;
                    const standbyImg = standbySlot === 0 ? fallbackImg0 : fallbackImg1;
                    if (String(standbyImg.source) === nextUrl && standbyImg.status === Image.Ready) {
                        _displayedSource = nextUrl;
                        _activeSlot = standbySlot;
                    } else {
                        standbyImg.source = nextUrl;
                    }
                }
                onVisibleChanged: {
                    if (!visible) {
                        fallbackImg0.source = "";
                        fallbackImg1.source = "";
                        _displayedSource = "";
                        return;
                    }
                    if (targetSource && _displayedSource !== targetSource) {
                        if (_activeSlot === 0)
                            _slot0LogicalPath = targetLogicalPath;
                        else
                            _slot1LogicalPath = targetLogicalPath;
                        const activeImg = _activeSlot === 0 ? fallbackImg0 : fallbackImg1;
                        activeImg.source = targetSource;
                        _displayedSource = targetSource;
                    }
                }
                Widgets.SyncedWallpaperView {
                    id: fallbackImg0
                    anchors.fill: parent
                    asynchronous: true
                    cache: false
                    smooth: true
                    wallpaperPath: stageDesktopWallpaperFallback._slot0LogicalPath || stageDesktopWallpaperFallback.targetLogicalPath
                    sourceSize: CF.DisplayMetrics.clampTextureSize(
                        window.width, window.height,
                        window.effectiveDisplayScale,
                        1600, 0.85)
                    opacity: stageDesktopWallpaperFallback._activeSlot === 0 ? 1 : 0
                    z: stageDesktopWallpaperFallback._activeSlot === 0 ? 1 : 0
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && stageDesktopWallpaperFallback.visible
                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                    }
                    onStatusChanged: {
                        if (status === Image.Ready && stageDesktopWallpaperFallback._activeSlot === 1
                                && String(source) === stageDesktopWallpaperFallback.targetSource) {
                            stageDesktopWallpaperFallback._displayedSource = String(source);
                            stageDesktopWallpaperFallback._activeSlot = 0;
                        }
                    }
                }
                Widgets.SyncedWallpaperView {
                    id: fallbackImg1
                    anchors.fill: parent
                    asynchronous: true
                    cache: false
                    smooth: true
                    wallpaperPath: stageDesktopWallpaperFallback._slot1LogicalPath || stageDesktopWallpaperFallback.targetLogicalPath
                    sourceSize: CF.DisplayMetrics.clampTextureSize(
                        window.width, window.height,
                        window.effectiveDisplayScale,
                        1600, 0.85)
                    opacity: stageDesktopWallpaperFallback._activeSlot === 1 ? 1 : 0
                    z: stageDesktopWallpaperFallback._activeSlot === 1 ? 1 : 0
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && stageDesktopWallpaperFallback.visible
                        NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                    }
                    onStatusChanged: {
                        if (status === Image.Ready && stageDesktopWallpaperFallback._activeSlot === 0
                                && String(source) === stageDesktopWallpaperFallback.targetSource) {
                            stageDesktopWallpaperFallback._displayedSource = String(source);
                            stageDesktopWallpaperFallback._activeSlot = 1;
                        }
                    }
                }
            }
            Loader {
                id: stageActiveWindowsLoader
                objectName: "stageActiveWindowsLoader"
                z: -1.5
                anchors.fill: parent
                property bool _hadStageItem: false
                onLoaded: _hadStageItem = true
                onStatusChanged: {
                    if (status === Loader.Null)
                        Qt.callLater(() => { if (stageActiveWindowsLoader) stageActiveWindowsLoader._hadStageItem = false })
                }
                active: (window.editStageMode.length > 0
                        && (!window._stageWillParkApps || window._stageParkFailedOnEntry)
                        && (window.desktopHasApps || window._stageWsTransitioning))
                    || (window.editStageVisible && _hadStageItem && (window.desktopHasApps || window._stageWsTransitioning))
                sourceComponent: Component {
                    AbyssStageActiveWindows {
                        captureScreen: window.screen
                        outputName: window.outputName
                        edgeInsets: window.nativeInsets
                        stageVisible: window.editStageVisible
                        activeSession: window.wallpaperStageEditing || window.desktopEditStageActive
                        allowScreenCapture: window.stageCleanScreenAvailable
                        wsSlideDir: window._stageWsSlideDir
                        wsTransitioning: window._stageWsTransitioning
                    }
                }
            }
            Item {
                id: fadeBackdropLayer
                objectName: "abyssFadeBackdropLayer"
                anchors.fill: parent
                z: -0.5
                visible: (window.chromePresented || window.physicalOsdResident || window.physicalPolkitResident || window.physicalFilesPortalResident)
                    && !GlobalStates.screenLocked
                    && !GlobalStates.abyssColdPerimeterRecreatePending
            }
            // Shared output-wide 0.25x MultiEffect wallpaper backdrop so floating
            // Island popups open frosted on frame 0 with zero cold-open flash and
            // exact <=1/255 liquid-to-settled parity. Completely disabled (zero
            // FBO/VRAM) whenever blur is off, in Power Saver, or in performance tier.
            Item {
                id: sharedFrostedOffscreenHost
                width: 0
                height: 0
                clip: true
                enabled: false
                visible: sharedOutputFrostedLoader.wantsActive

                Loader {
                    id: sharedOutputFrostedLoader
                    objectName: "abyssSharedOutputFrostedLoader"
                    readonly property string logicalPath: WallpaperListener.wallpaperPathForScreen(window.screen ?? null)
                    readonly property string resolvedUrl: WallpaperListener.wallpaperUrlForScreen(window.screen ?? null)
                    readonly property bool wantsActive: window.presented
                        && !GlobalStates.screenLocked
                        && Appearance.effectsEnabled
                        && !Boolean(Appearance.gameModeMinimal)
                        && AbyssStyle.quality !== "performance"
                        && AbyssStyle.contentBlurRadius > 0
                        && AbyssStyle.contentOpacity > 0.001
                        && (AbyssStyle.islandBlurPolicyAllowed || AbyssStyle.panelBlurPolicyAllowed)
                        && GraphicsInfo.api !== GraphicsInfo.Software
                        && GraphicsInfo.api !== GraphicsInfo.Null
                        && window.width > 0 && window.height > 0
                        && resolvedUrl.length > 0
                    readonly property real blurAmount: Math.max(0.0, Math.min(1.0, AbyssStyle.contentBlurRadius / 24.0))
                    readonly property Item effectTex: item ? item.effectItem : null
                    readonly property bool ready: Boolean(item && item.ready)
                    active: wantsActive
                    asynchronous: false
                    sourceComponent: Component {
                        Item {
                            id: frostedHost
                            property alias effectItem: sharedOutputFrostedEffect
                            readonly property bool ready: sharedOutputFrostedWallpaper.status === Image.Ready
                            readonly property int texW: Math.min(512, Math.max(64, Math.round(Math.max(1, window.width) * 0.25)))
                            readonly property int texH: Math.min(320, Math.max(64, Math.round(Math.max(1, window.height) * 0.25)))
                            width: Math.max(1, window.width)
                            height: Math.max(1, window.height)
                            visible: true

                            Widgets.SyncedWallpaperView {
                                id: sharedOutputFrostedWallpaper
                                objectName: "abyssSharedOutputFrostedWallpaper"
                                width: frostedHost.width
                                height: frostedHost.height
                                visible: frostedHost.ready && width > 0 && height > 0
                                wallpaperPath: sharedOutputFrostedLoader.logicalPath
                                source: sharedOutputFrostedLoader.resolvedUrl
                                cache: true
                                asynchronous: true
                                smooth: true
                                // Keep a constant ceiling sourceSize so output resolution
                                // switches never force an async Image reload mid-effect.
                                sourceSize: Qt.size(512, 512)
                                layer.enabled: visible
                                layer.smooth: true
                                layer.textureSize: Qt.size(frostedHost.texW, frostedHost.texH)
                            }

                            MultiEffect {
                                id: sharedOutputFrostedEffect
                                objectName: "abyssSharedOutputFrostedEffect"
                                visible: frostedHost.ready
                                    && sharedOutputFrostedWallpaper.width > 0
                                    && sharedOutputFrostedWallpaper.height > 0
                                width: sharedOutputFrostedWallpaper.width
                                height: sharedOutputFrostedWallpaper.height
                                source: visible ? sharedOutputFrostedWallpaper : null
                                autoPaddingEnabled: false
                                saturation: 0.14
                                blurEnabled: true
                                blurMax: 64
                                blur: sharedOutputFrostedLoader.blurAmount
                                layer.enabled: visible
                                layer.smooth: true
                                layer.textureSize: Qt.size(frostedHost.texW, frostedHost.texH)
                            }
                        }
                    }
                }
            }
            AbyssField {
                id: field
                boundInterior: true
                outputName: window.outputName
                renderScale: window.effectiveDisplayScale
                z: -1
                anchors.fill: parent
                visible: window.chromePresented || window.physicalOsdResident || window.physicalPolkitResident || window.physicalFilesPortalResident || GlobalStates.screenLocked || GlobalStates.abyssColdPerimeterRecreatePending
                opacity: (GlobalStates.abyssColdPerimeterRecreatePending || GlobalStates.screenLocked)
                    ? 0.001
                    : (AbyssRenderPolicy.fadeOnlyAnimations && !window.physicalOsdResident && !window.physicalPolkitResident && !window.physicalFilesPortalResident
                        ? window.fullscreenRevealProgress : 1)
                edgeInsets: window.paintInsets
                roundZeroCorners: window.chromePresented ? bar.layoutOptions.edgeRoundZeroCorners ?? {} : {}
                cornerWidthInsets: window.configuredInsets
                records: window.chromePresented
                    ? liquid.records
                    : (window.physicalPolkitResident
                        ? (polkitBody.useFadePresentation ? [] : [polkitBody.record])
                        : (window.physicalFilesPortalResident
                            ? (filesBody.useFadePresentation ? [] : [filesBody.record])
                            : (window.physicalOsdResident
                                ? (osd.useFadePresentation ? [] : [osd.record])
                                : [])))
                waveTexture: liquid.waves.texture
                waterLink: companionExtension.waterLink
                bottomBridgeStrength: window._windowLiquidBridgeStrength
                bottomBridgeCenterX: window.width * 0.5
                bottomBridgeHalfWidth: window._windowLiquidBridgeHalfWidth
                // Cache the full-output SDF/shadow FBO strictly when perimeter
                // geometry, panel transitions, waves, and Companion rim contact
                // are static (e.g. rotating Companion bubbles in Performance mode).
                layer.enabled: field.ready
                    && field.visible
                    && (window.presented || (AbyssRenderPolicy.fadeOnlyAnimations && window.fullscreenChromeSliding))
                    && (AbyssRenderPolicy.fadeOnlyAnimations || window.fullscreenRevealProgress >= 0.999)
                    && !GlobalStates.screenLocked
                    && !GlobalStates.abyssColdPerimeterRecreatePending
                    && !(window.editorOpen && (!window.editStageMode.length || window.editStageSettled))
                    && !window.physicalOsdResident
                    && !window.physicalPolkitResident
                    && !window.physicalFilesPortalResident
                    && !window._windowLiquidBridgeActive
                    && (window.barProgress <= 0.001 || window.barProgress >= 0.999)
                    && !bar.motionActive
                    && liquid.surfacesSettled
                    && (!liquid.waves.running || liquid.waves.idleDisturbance)
                    && (!Boolean(liquid.waves.texture?.activeProfile) || liquid.waves.idleDisturbance)
                    && !(companionExtension.waterLink?.running ?? false)
                    && !((companionExtension.waterLink?.neck ?? 0) > 0.001)
                layer.smooth: true
            }
            Item {
                id: abyssDesktopStage
                objectName: "abyssDesktopStage"
                width: window.width
                height: window.height
                opacity: (AbyssRenderPolicy.fadeOnlyAnimations && window.editStageVisible) ? window._editStageFadeOpacity : 1
                transform: [
                    Scale {
                        xScale: window.editCard.s
                        yScale: window.editCard.s
                    },
                    Translate {
                        x: window.editCard.x
                        y: window.editCard.y
                    }
                ]
            }
            readonly property Item windowOverlay: stageEditDock.Controls.Overlay.overlay ?? null
            onWindowOverlayChanged: {
                if (!window.windowOverlay)
                    return
                if (window.windowOverlay.parent && window.windowOverlay.parent !== window.contentItem)
                    window.windowOverlay.parent = window.contentItem
                if (window.windowOverlay.z < 2000)
                    window.windowOverlay.z = 2000
            }
            property var _activeOverlayPopups: []
            property int _overlayBoundsEpoch: 0
            readonly property bool overlayPopupActive: _activeOverlayPopups.length > 0
            readonly property rect overlayPopupBounds: {
                void window._overlayBoundsEpoch
                const entries = window._activeOverlayPopups ?? []
                let minX = 1e9
                let minY = 1e9
                let maxX = -1e9
                let maxY = -1e9
                for (let i = 0; i < entries.length; ++i) {
                    const entry = entries[i]
                    const popupObj = entry?.popup ?? null
                    const item = entry?.item ?? null
                    if (!popupObj || !popupObj.visible || !item || !item.visible
                            || item.width <= 0 || item.height <= 0)
                        continue
                    const tl = item.mapToItem(window.contentItem, 0, 0)
                    minX = Math.min(minX, tl.x)
                    minY = Math.min(minY, tl.y)
                    maxX = Math.max(maxX, tl.x + item.width)
                    maxY = Math.max(maxY, tl.y + item.height)
                }
                if (maxX <= minX || maxY <= minY)
                    return Qt.rect(0, 0, 0, 0)
                return Qt.rect(
                    Math.floor(minX) - 4,
                    Math.floor(minY) - 4,
                    Math.ceil(maxX - minX) + 8,
                    Math.ceil(maxY - minY) + 8
                )
            }
            function bumpOverlayBounds(): void {
                window._overlayBoundsEpoch++
            }
            function registerOverlayPopup(popupObj, popupItem): void {
                if (!popupObj)
                    return
                const next = (window._activeOverlayPopups ?? []).filter(
                    entry => entry && entry.popup && entry.popup !== popupObj)
                next.push({ popup: popupObj, item: popupItem ?? popupObj.background ?? popupObj.contentItem ?? null })
                window._activeOverlayPopups = next
                window._overlayBoundsEpoch++
            }
            function unregisterOverlayPopup(popupObj): void {
                const cur = window._activeOverlayPopups ?? []
                const next = cur.filter(entry => entry && entry.popup && entry.popup !== popupObj && entry.popup.visible)
                if (next.length !== cur.length) {
                    window._activeOverlayPopups = next
                    window._overlayBoundsEpoch++
                }
            }
            function closeActiveOverlayPopups(): bool {
                const entries = (window._activeOverlayPopups ?? []).slice()
                let closed = false
                for (let i = 0; i < entries.length; ++i) {
                    const popupObj = entries[i]?.popup ?? null
                    if (popupObj && popupObj.visible && typeof popupObj.close === "function") {
                        popupObj.close()
                        closed = true
                    }
                }
                if (window.windowOverlay) {
                    const kids = window.windowOverlay.children ?? []
                    for (let i = 0; i < kids.length; ++i) {
                        const kid = kids[i]
                        if (kid && kid.visible && typeof kid.close === "function") {
                            kid.close()
                            closed = true
                        }
                    }
                }
                if (closed) {
                    window._activeOverlayPopups = []
                    window._overlayBoundsEpoch++
                }
                return closed
            }
            property bool _adoptingStageChildren: false
            function adoptDesktopStageChildren(): void {
                if (window._adoptingStageChildren)
                    return
                const rootContent = window.contentItem
                if (!rootContent)
                    return
                window._adoptingStageChildren = true
                const overlay = window.windowOverlay
                if (overlay) {
                    if (overlay.parent && overlay.parent !== rootContent)
                        overlay.parent = rootContent
                    if (overlay.z < 2000)
                        overlay.z = 2000
                }
                const excluded = [
                    perimeterEscapeFallback,
                    abyssDesktopStage,
                    editStageFrame,
                    stageEditDock,
                    stageTopEditDock,
                    stageLeftEditDock,
                    stageRightEditDock,
                    editDiscardConfirmPopup,
                    overlay
                ]
                const kids = Array.from(rootContent.children)
                for (let i = 0; i < kids.length; ++i) {
                    const child = kids[i]
                    if (!child || excluded.includes(child))
                        continue
                    const childType = String(child)
                    if (Number(child.z ?? 0) >= 900 || childType.startsWith("QQuickOverlay") || childType.startsWith("QQuickShaderEffectSource"))
                        continue
                    child.parent = abyssDesktopStage
                }
                window._adoptingStageChildren = false
            }
            Connections {
                target: window.contentItem
                function onChildrenChanged() {
                    window.adoptDesktopStageChildren()
                }
            }
            AbyssEditStageFrame {
                id: editStageFrame
                objectName: "abyssEditStageFrame"
                z: 500
                anchors.fill: parent
                opacity: AbyssRenderPolicy.fadeOnlyAnimations ? window._editStageFadeOpacity : 1
                card: window.editCard
                dockSlideOffsets: Qt.vector4d(
                    window._stageBottomSlideY,
                    window._stageTopSlideY,
                    window._stageLeftSlideX,
                    window._stageRightSlideX
                )
                warmBackdrop: window.editStageVisible
                    || window.editStageMode.length > 0
                    || (window.presented && !GlobalStates.screenLocked && DesktopEditStage.stageEnabled && GlobalStates.deferredPanelsReady)
            }
            Item {
                id: stageTopEditDock
                objectName: "abyssStageTopEditDock"
                z: 505
                opacity: AbyssRenderPolicy.fadeOnlyAnimations ? window._editStageFadeOpacity : 1
                enabled: window.editStageMode.length > 0
                visible: window.editStageVisible
                    && window.editCard.topDockWidth > 0
                    && window.editCard.topDockHeight > 0
                    && window.editCard.topProgress > 0.001
                x: window.editCard.topDockX
                y: window.editCard.topDockY
                width: window.editCard.topDockWidth
                height: window.editCard.topDockHeight
                clip: true

                Item {
                    id: topDockFocusObserver
                    anchors.fill: parent
                    z: 999
                    property bool _pendingFocus: false
                    PointHandler {
                        enabled: window.desktopEditStageActive && window.displayEditStageMode === "desktop"
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        grabPermissions: PointerHandler.CanTakeOverFromNothing | PointerHandler.ApprovesTakeOverByAnything
                        onActiveChanged: {
                            if (active) {
                                const pt = topDockFocusObserver.mapToItem(stageTopEditDockSlideContent, point.position.x, point.position.y)
                                topDockFocusObserver._pendingFocus = !window._isExemptFromDockFocus(stageTopEditDockSlideContent, pt.x, pt.y)
                            } else if (topDockFocusObserver._pendingFocus) {
                                topDockFocusObserver._pendingFocus = false
                                if (window.desktopEditStageActive && window.displayEditStageMode === "desktop")
                                    GlobalStates.focusDesktopEditDock(window._resolveDockFocusTarget("top"))
                            }
                        }
                    }
                }

                Item {
                    id: stageTopEditDockSlideContent
                    objectName: "abyssStageTopEditDockSlideContent"
                    x: 0
                    y: window._stageTopSlideY
                    width: parent.width
                    height: parent.height

                    Item {
                        id: stageWallpaperDockContainer
                        objectName: "stageWallpaperDockHost"
                        anchors.fill: parent
                        visible: (window.displayEditStageMode === "desktop" || window.displayEditStageMode === "wallpaper")
                            && stageTopEditDock.visible
                        Widgets.AlisLoadingScreen {
                            id: stageWallpaperLoadingScreen
                            objectName: "stageWallpaperLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageWallpaperDockContainer.visible
                                && (stageWallpaperLoader.status !== Loader.Ready
                                    || Boolean(stageWallpaperLoader.item?.initialScanPending))
                            title: Translation.tr("Wallpaper")
                            icon: "wallpaper"
                            skeletonKind: "editStageTop"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                        Loader {
                            id: stageWallpaperLoader
                            anchors.fill: parent
                            opacity: (status === Loader.Ready && !Boolean(item?.initialScanPending)) ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation {
                                    duration: AbyssRenderPolicy.powerSaver ? 140 : 160
                                    easing.type: Easing.OutCubic
                                }
                            }
                            transform: Translate {
                                y: (stageWallpaperLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled) ? 6 : 0
                                Behavior on y {
                                    enabled: !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled
                                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                }
                            }
                            asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && status !== Loader.Ready
                            readonly property bool _coldStageReady: window._stageWallpaperOpenedOnce
                                || !window._staggerEditStageEntry
                                || window._editStageWallpaperReady
                            active: (DesktopEditStage.wallpaperStageEnabled
                                    || window.desktopEditStageActive
                                    || window.displayEditStageMode === "desktop")
                                && GlobalStates.deferredPanelsReady
                                && (window._stageWallpaperOpenedOnce
                                    || (stageWallpaperLoader._coldStageReady
                                        && (window.wallpaperStageEditing
                                            || window.desktopEditStageActive
                                            || ((window.displayEditStageMode === "wallpaper" || window.displayEditStageMode === "desktop") && window.editStageVisible)))
                                    || (window._keepPanelsWarm && window._editStageWarmReady && !window._stageWallpaperWarmEvicted))
                            source: "content/AbyssWallpaperContent.qml"
                            onLoaded: {
                                if (PerfProbeService.active)
                                    PerfProbeService._appendSpan("editDesktop", "stageWallpaperLoader_loaded", 0, "lifecycle")
                                window._stageWallpaperOpenedOnce = true
                                if (item) {
                                    item.embedded = true
                                    item.dockEdge = "top"
                                    item.outputName = Qt.binding(() => window.outputName)
                                    if (item.stageMorphing !== undefined) {
                                        item.stageMorphing = Qt.binding(() =>
                                            window._staggerEditStageEntry && !window._editStageWallpaperReady)
                                    }
                                    item.closeRequested.connect(() => {
                                        if (!GlobalStates.desktopEditMode)
                                            GlobalStates.wallpaperLauncherOpen = false
                                    })
                                    Qt.callLater(window.ensureEscapeFocus)
                                }
                            }
                        }
                    }
                }
            }
            Item {
                id: stageLeftEditDock
                objectName: "abyssStageLeftEditDock"
                z: 505
                opacity: AbyssRenderPolicy.fadeOnlyAnimations ? window._editStageFadeOpacity : 1
                enabled: window.editStageMode.length > 0
                visible: window.editStageVisible
                    && window.editCard.leftDockWidth > 0
                    && window.editCard.leftDockHeight > 0
                    && window.editCard.leftProgress > 0.001
                x: window.editCard.leftDockX
                y: window.editCard.leftDockY
                width: window.editCard.leftDockWidth
                height: window.editCard.leftDockHeight
                clip: true

                Item {
                    id: leftDockFocusObserver
                    anchors.fill: parent
                    z: 999
                    property bool _pendingFocus: false
                    PointHandler {
                        enabled: window.desktopEditStageActive && window.displayEditStageMode === "desktop"
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        grabPermissions: PointerHandler.CanTakeOverFromNothing | PointerHandler.ApprovesTakeOverByAnything
                        onActiveChanged: {
                            if (active) {
                                const pt = leftDockFocusObserver.mapToItem(stageLeftEditDockSlideContent, point.position.x, point.position.y)
                                leftDockFocusObserver._pendingFocus = !window._isExemptFromDockFocus(stageLeftEditDockSlideContent, pt.x, pt.y)
                            } else if (leftDockFocusObserver._pendingFocus) {
                                leftDockFocusObserver._pendingFocus = false
                                if (window.desktopEditStageActive && window.displayEditStageMode === "desktop")
                                    GlobalStates.focusDesktopEditDock(window._resolveDockFocusTarget("left"))
                            }
                        }
                    }
                }

                Item {
                    id: stageLeftEditDockSlideContent
                    objectName: "abyssStageLeftEditDockSlideContent"
                    x: window._stageLeftSlideX
                    y: 0
                    width: parent.width
                    height: parent.height

                    Item {
                        id: stageLeftAbyssDockContainer
                        objectName: "stageLeftAbyssDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "abyss" && stageLeftEditDock.visible
                        Item {
                            id: stageLeftAbyssDockContentHost
                            anchors.fill: parent
                            opacity: !stageLeftAbyssLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                            transform: Translate {
                                y: (stageLeftAbyssLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled) ? 6 : 0
                                Behavior on y {
                                    enabled: !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled
                                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageLeftAbyssLoadingScreen
                            objectName: "stageLeftAbyssLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageLeftAbyssDockContainer.visible
                                && (editorLoader.status !== Loader.Ready
                                    || editorLoader.item === null
                                    || !Boolean(editorLoader.item._draftInitialized)
                                    || stageLeftAbyssDockContentHost.children.length === 0)
                            title: Translation.tr("Modules")
                            icon: "widgets"
                            skeletonKind: "editStageLeftAbyss"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                    }
                    Item {
                        id: stageLeftWidgetDockContainer
                        objectName: "stageLeftWidgetDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "desktop" && stageLeftEditDock.visible
                        Item {
                            id: stageLeftWidgetDockContentHost
                            anchors.fill: parent
                            opacity: !stageLeftWidgetLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                            transform: Translate {
                                y: (stageLeftWidgetLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled) ? 6 : 0
                                Behavior on y {
                                    enabled: !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled
                                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageLeftWidgetLoadingScreen
                            objectName: "stageLeftWidgetLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageLeftWidgetDockContainer.visible
                                && (window.externalWidgetEditor === null
                                    || !Boolean(window.externalWidgetEditor.verticalLeftReady)
                                    || stageLeftWidgetDockContentHost.children.length === 0)
                            title: Translation.tr("Widgets")
                            icon: "widgets"
                            skeletonKind: "editStageLeft"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                        QtObject {
                            id: stageLeftWidgetDockAdapter
                            readonly property real padding: 4
                            readonly property Item contentParent: stageLeftWidgetDockContentHost
                            readonly property bool visualResident: stageLeftWidgetDockContainer.visible
                            readonly property var editorWorkArea: ({
                                left: 0,
                                top: 0,
                                right: Math.max(1, stageLeftWidgetDockContainer.width),
                                bottom: Math.max(1, stageLeftWidgetDockContainer.height)
                            })
                            readonly property var targetRecord: ({
                                content: Qt.rect(
                                    0,
                                    0,
                                    Math.max(1, stageLeftWidgetDockContainer.width),
                                    Math.max(1, stageLeftWidgetDockContainer.height)
                                )
                            })
                        }
                        Binding {
                            target: window.externalWidgetEditor
                            property: "abyssLeftHost"
                            value: stageLeftWidgetDockAdapter
                            when: window.externalWidgetEditor !== null
                                && DesktopEditStage.hosted(window.outputName)
                                && window.displayEditStageMode !== "widgets"
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                    }
                    Item {
                        id: stageLeftDashboardDockContainer
                        objectName: "stageLeftDashboardDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "dashboard" && stageLeftEditDock.visible
                        Item {
                            id: stageLeftDashboardDockContentHost
                            anchors.fill: parent
                            opacity: !stageLeftDashboardLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageLeftDashboardLoadingScreen
                            objectName: "stageLeftDashboardLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageLeftDashboardDockContainer.visible
                                && stageLeftDashboardDockContentHost.children.length === 0
                            title: Translation.tr("Dashboard")
                            icon: "dashboard"
                            skeletonKind: "editStageLeftDashboard"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                    }
                }
            }
            Item {
                id: stageRightEditDock
                objectName: "abyssStageRightEditDock"
                z: 505
                opacity: AbyssRenderPolicy.fadeOnlyAnimations
                    ? Math.min(window._editStageFadeOpacity, window._stageRightFadeOpacity) : 1
                enabled: window.editStageMode.length > 0
                visible: window.editStageVisible
                    && window.editCard.rightDockWidth > 0
                    && window.editCard.rightDockHeight > 0
                    && window.editCard.rightProgress > 0.001
                x: window.editCard.rightDockX
                y: window.editCard.rightDockY
                width: window.editCard.rightDockWidth
                height: window.editCard.rightDockHeight
                clip: true

                Item {
                    id: rightDockFocusObserver
                    anchors.fill: parent
                    z: 999
                    property bool _pendingFocus: false
                    PointHandler {
                        enabled: window.desktopEditStageActive && window.displayEditStageMode === "desktop"
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        grabPermissions: PointerHandler.CanTakeOverFromNothing | PointerHandler.ApprovesTakeOverByAnything
                        onActiveChanged: {
                            if (active) {
                                const pt = rightDockFocusObserver.mapToItem(stageRightEditDockSlideContent, point.position.x, point.position.y)
                                rightDockFocusObserver._pendingFocus = !window._isExemptFromDockFocus(stageRightEditDockSlideContent, pt.x, pt.y)
                            } else if (rightDockFocusObserver._pendingFocus) {
                                rightDockFocusObserver._pendingFocus = false
                                if (window.desktopEditStageActive && window.displayEditStageMode === "desktop")
                                    GlobalStates.focusDesktopEditDock(window._resolveDockFocusTarget("right"))
                            }
                        }
                    }
                }

                Item {
                    id: stageRightEditDockSlideContent
                    objectName: "abyssStageRightEditDockSlideContent"
                    x: window._stageRightSlideX
                    y: 0
                    width: parent.width
                    height: parent.height

                    Item {
                        id: stageRightAbyssDockContainer
                        objectName: "stageRightAbyssDockHost"
                        anchors.fill: parent
                        visible: (window.displayEditStageMode === "abyss" || window.displayEditStageMode === "desktop")
                            && stageRightEditDock.visible
                        Item {
                            id: stageRightAbyssDockContentHost
                            anchors.fill: parent
                            opacity: !stageRightAbyssLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                            transform: Translate {
                                y: (stageRightAbyssLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled) ? 6 : 0
                                Behavior on y {
                                    enabled: !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled
                                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageRightAbyssLoadingScreen
                            objectName: "stageRightAbyssLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageRightAbyssDockContainer.visible
                                && (editorLoader.status !== Loader.Ready
                                    || editorLoader.item === null
                                    || !Boolean(editorLoader.item._draftInitialized)
                                    || stageRightAbyssDockContentHost.children.length === 0)
                            title: Translation.tr("Screen Edge")
                            icon: "border_outer"
                            skeletonKind: "editStageRight"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                    }
                    Item {
                        id: stageRightDashboardDockContainer
                        objectName: "stageRightDashboardDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "dashboard" && stageRightEditDock.visible
                        Item {
                            id: stageRightDashboardDockContentHost
                            anchors.fill: parent
                            opacity: !stageRightDashboardLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageRightDashboardLoadingScreen
                            objectName: "stageRightDashboardLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageRightDashboardDockContainer.visible
                                && stageRightDashboardDockContentHost.children.length === 0
                            title: Translation.tr("Layout")
                            icon: "dashboard"
                            skeletonKind: "editStageRightDashboard"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                    }
                    Item {
                        id: stageRightWidgetManagerContainer
                        objectName: "stageRightWidgetManagerHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "widgets" && stageRightEditDock.visible
                        Item {
                            id: stageRightWidgetManagerContentHost
                            anchors.fill: parent
                            opacity: !stageRightWidgetLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageRightWidgetLoadingScreen
                            objectName: "stageRightWidgetLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageRightWidgetManagerContainer.visible
                                && (window.externalWidgetEditor === null
                                    || !Boolean(window.externalWidgetEditor.managerReady))
                            title: Translation.tr("Widget Settings")
                            icon: "tune"
                            skeletonKind: "editStageRightWidget"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                        Binding {
                            target: window.externalWidgetEditor
                            property: "abyssRightHost"
                            value: stageRightWidgetManagerContentHost
                            when: window.externalWidgetEditor !== null
                                && DesktopEditStage.hosted(window.outputName)
                                && window.displayEditStageMode === "widgets"
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                    }
                }
            }
            property bool _stageWallpaperOpenedOnce: false
            property bool _stageWallpaperWarmEvicted: false
            Timer {
                id: editStageWarmDormantTimer
                interval: 120000
                repeat: false
                running: window._keepPanelsWarm && window._editStageWarmReady && !window.editStageVisible
                onTriggered: {
                    if (!window.editStageVisible) {
                        window._editStageWarmEvicted = true
                        window._editStageWarmReady = false
                        MemoryPressureService.requestIdleGc()
                    }
                }
            }
            Timer {
                id: stageWallpaperIdleUnloadTimer
                interval: 120000
                repeat: false
                running: window._stageWallpaperOpenedOnce && !window.wallpaperStageEditing && !window.desktopEditStageActive
                onTriggered: {
                    window._stageWallpaperOpenedOnce = false
                    MemoryPressureService.requestIdleGc()
                }
            }
            Connections {
                target: MemoryPressureService
                function onPressureExceeded(): void {
                    let evicted = false
                    if (!window.wallpaperStageEditing && !window.desktopEditStageActive) {
                        window._stageWallpaperOpenedOnce = false
                        window._stageWallpaperWarmEvicted = true
                        evicted = true
                    }
                    if (window._editStageWarmReady && !window.editStageVisible) {
                        window._editStageWarmEvicted = true
                        window._editStageWarmReady = false
                        evicted = true
                    }
                    if (!window.editorOpen && !window._editorRetainedForClose && editorLoader.active) {
                        editorPostExitUnloadTimer.stop()
                        window._editorExitHold = false
                        window._editorWarmEvicted = true
                        evicted = true
                    }
                    if (evicted)
                        MemoryPressureService.requestIdleGc()
                }
            }
            Item {
                id: stageEditDock
                objectName: "abyssStageEditDock"
                z: 505
                opacity: AbyssRenderPolicy.fadeOnlyAnimations ? window._editStageFadeOpacity : 1
                enabled: window.editStageMode.length > 0
                visible: window.editStageVisible
                    && window.editCard.dockWidth > 0
                    && window.editCard.dockHeight > 0
                x: window.editCard.dockX
                y: window.editCard.dockY
                width: window.editCard.dockWidth
                height: window.editCard.dockHeight
                clip: true

                Item {
                    id: bottomDockFocusObserver
                    anchors.fill: parent
                    z: 999
                    property bool _pendingFocus: false
                    PointHandler {
                        enabled: window.desktopEditStageActive && window.displayEditStageMode === "desktop"
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        grabPermissions: PointerHandler.CanTakeOverFromNothing | PointerHandler.ApprovesTakeOverByAnything
                        onActiveChanged: {
                            if (active) {
                                const pt = bottomDockFocusObserver.mapToItem(stageEditDockSlideContent, point.position.x, point.position.y)
                                bottomDockFocusObserver._pendingFocus = !window._isExemptFromDockFocus(stageEditDockSlideContent, pt.x, pt.y)
                            } else if (bottomDockFocusObserver._pendingFocus) {
                                bottomDockFocusObserver._pendingFocus = false
                                if (window.desktopEditStageActive && window.displayEditStageMode === "desktop")
                                    GlobalStates.focusDesktopEditDock(window._resolveDockFocusTarget("bottom"))
                            }
                        }
                    }
                }

                Item {
                    id: stageEditDockSlideContent
                    objectName: "abyssStageEditDockSlideContent"
                    x: 0
                    y: window._stageBottomSlideY
                    width: parent.width
                    height: parent.height

                    Item {
                        id: stageAbyssDockContainer
                        objectName: "stageAbyssDockHost"
                        anchors.fill: parent
                        visible: (window.displayEditStageMode === "abyss" || window.displayEditStageMode === "desktop")
                            && stageEditDock.visible
                        Item {
                            id: stageAbyssDockContentHost
                            anchors.fill: parent
                            opacity: !stageBottomAbyssLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                            transform: Translate {
                                y: (stageBottomAbyssLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled) ? 6 : 0
                                Behavior on y {
                                    enabled: !AbyssRenderPolicy.fadeOnlyAnimations && Appearance.animationsEnabled
                                    NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageBottomAbyssLoadingScreen
                            objectName: "stageBottomAbyssLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageAbyssDockContainer.visible
                                && (editorLoader.status !== Loader.Ready
                                    || editorLoader.item === null
                                    || !Boolean(editorLoader.item._draftInitialized)
                                    || stageAbyssDockContentHost.children.length === 0)
                            title: Translation.tr("Modules")
                            icon: "widgets"
                            skeletonKind: "editStageBottom"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                    }
                    Item {
                        id: stageWidgetDockContainer
                        objectName: "stageWidgetDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "widgets" && stageEditDock.visible
                        Item {
                            id: stageWidgetDockContentHost
                            anchors.fill: parent
                            opacity: !stageBottomWidgetLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageBottomWidgetLoadingScreen
                            objectName: "stageBottomWidgetLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageWidgetDockContainer.visible
                                && (window.externalWidgetEditor === null
                                    || !Boolean(window.externalWidgetEditor.horizontalDockReady))
                            title: Translation.tr("Widgets")
                            icon: "widgets"
                            skeletonKind: "editStageBottomWidget"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                        QtObject {
                            id: stageWidgetDockAdapter
                            readonly property real padding: 4
                            readonly property Item contentParent: stageWidgetDockContentHost
                            readonly property bool visualResident: stageWidgetDockContainer.visible
                            readonly property var editorWorkArea: ({
                                left: 0,
                                top: 0,
                                right: Math.max(1, stageWidgetDockContainer.width),
                                bottom: Math.max(1, stageWidgetDockContainer.height)
                            })
                            readonly property var targetRecord: ({
                                content: Qt.rect(
                                    0,
                                    0,
                                    Math.max(1, stageWidgetDockContainer.width),
                                    Math.max(1, stageWidgetDockContainer.height)
                                )
                            })
                        }
                        Binding {
                            target: window.externalWidgetEditor
                            property: "abyssHost"
                            value: stageWidgetDockAdapter
                            when: window.externalWidgetEditor !== null
                                && DesktopEditStage.hosted(window.outputName)
                                && window.displayEditStageMode === "widgets"
                            restoreMode: Binding.RestoreBindingOrValue
                        }
                    }
                    Item {
                        id: stageDashboardDockContainer
                        objectName: "stageDashboardDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "dashboard" && stageEditDock.visible
                        Item {
                            id: stageDashboardDockContentHost
                            anchors.fill: parent
                            opacity: !stageBottomDashboardLoadingScreen.loading ? 1 : 0
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                            }
                        }
                        Widgets.AlisLoadingScreen {
                            id: stageBottomDashboardLoadingScreen
                            objectName: "stageBottomDashboardLoadingScreen"
                            anchors.fill: parent
                            z: 20
                            loading: stageDashboardDockContainer.visible
                                && stageDashboardDockContentHost.children.length === 0
                            title: Translation.tr("Dashboard")
                            icon: "dashboard"
                            skeletonKind: "editStageBottomDashboard"
                            smoothExit: true
                            subtleScaleExit: false
                            fillSurface: false
                            deferAnimation: window._editStageMorphing || window._editStageFadeActive
                        }
                    }
                    Item {
                        id: stageSettingsDockContainer
                        objectName: "stageSettingsDockHost"
                        anchors.fill: parent
                        visible: window.displayEditStageMode === "settings" && stageEditDock.visible
                    }
                }
            }
            AbyssEditDiscardConfirmPopup {
                id: editDiscardConfirmPopup
                z: 650
                anchors.fill: parent
                open: window.editDiscardConfirmOpen
                wallpaperPath: WallpaperListener.wallpaperPathForScreen(window.screen ?? null)
                wallpaperUrl: WallpaperListener.wallpaperUrlForScreen(window.screen ?? null)
                externalBackdropTex: {
                    const popupBlur = AbyssStyle.islandPopupBlurPolicyAllowed ? AbyssStyle.contentBlurRadius : 0
                    const popupBlurAmount = Math.max(0.0, Math.min(1.0, popupBlur / 24.0))
                    const match = sharedOutputFrostedLoader.ready
                        && sharedOutputFrostedLoader.effectTex !== null
                        && sharedOutputFrostedLoader.resolvedUrl === wallpaperUrl
                        && Math.abs(Number(sharedOutputFrostedLoader.blurAmount ?? -1) - popupBlurAmount) < 0.001
                    return match ? sharedOutputFrostedLoader.effectTex : null
                }
                externalBackdropReady: externalBackdropTex !== null
                onConfirmedDiscard: window.confirmEditDiscardAndExit()
                onCancelled: window.dismissEditDiscardConfirm()
            }
        }
    }
    component Reservation: Scope {
        id: reservation
        required property var modelData
        required property string edge
        readonly property string outputName: String(modelData?.name ?? "")
        readonly property string surfaceId: "res:" + outputName + ":" + edge
        readonly property bool horizontal: Geometry.horizontal(edge)
        readonly property bool mapped: Config.ready && !GlobalStates.screenLocked
            && !GlobalStates.abyssColdPerimeterRecreatePending
            && (CompositorService.isNiri || !GameMode.hasFullscreenOnOutput(outputName))
        readonly property real thickness: root.outputInsets(outputName,true)[edge]
        readonly property bool useNativeLayer: NativeLayerBridge.enabled && outputName.length > 0

        function _syncNative(): void {
            if (!useNativeLayer)
                return
            const t = Math.round(thickness)
            NativeLayerBridge.upsert({
                id: surfaceId,
                kind: "reservation",
                output: outputName,
                namespace: "alis:abyss-reservation-" + edge,
                layer: "top",
                edge: edge,
                thickness: Math.max(0, t),
                exclusiveZone: mapped ? Math.max(0, t) : 0,
                ignoreExclusion: false,
                visible: mapped && t > 0
            })
        }

        onUseNativeLayerChanged: {
            if (useNativeLayer) _syncNative()
            else if (surfaceId.length > 0) NativeLayerBridge.remove(surfaceId)
        }
        onMappedChanged: _syncNative()
        onThicknessChanged: _syncNative()
        onOutputNameChanged: _syncNative()
        Component.onCompleted: _syncNative()
        Component.onDestruction: {
            if (surfaceId.length > 0)
                NativeLayerBridge.remove(surfaceId)
        }

        Loader {
            active: !reservation.useNativeLayer
            sourceComponent: PanelWindow {
                screen: reservation.modelData
                visible: reservation.mapped && reservation.thickness > 0
                color: "transparent"
                exclusiveZone: reservation.mapped ? reservation.thickness : 0
                implicitWidth: reservation.horizontal ? 1 : reservation.thickness
                implicitHeight: reservation.horizontal ? reservation.thickness : 1
                WlrLayershell.namespace: "alis:abyss-reservation-" + reservation.edge
                WlrLayershell.layer: WlrLayer.Top
                WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
                anchors {
                    top: reservation.edge !== "bottom"
                    bottom: reservation.edge !== "top"
                    left: reservation.edge !== "right"
                    right: reservation.edge !== "left"
                }
                mask: Region {}
            }
        }
    }
    Variants { model: Quickshell.screens; Reservation { edge: "top" } }
    Variants { model: Quickshell.screens; Reservation { edge: "bottom" } }
    Variants { model: Quickshell.screens; Reservation { edge: "left" } }
    Variants { model: Quickshell.screens; Reservation { edge: "right" } }
}
