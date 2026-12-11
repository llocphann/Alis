pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as Controls
import QtQuick.Window
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets as Widgets
import qs.modules.settings
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "looks/AbyssGeometry.js" as Geometry
import "looks/AbyssLayout.js" as ModuleLayout
import "looks/AbyssPresentation.js" as Presentation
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
        const baseOpts = live?.layoutOptions ?? Object.assign({},ModuleLayout.optionsForOutput(Config.options?.abyss?.modules,name),{edgeThickness:AbyssStyle.perimeterThickness})
        const options = Object.assign({}, baseOpts, {
            legacyBarAutoHide: legacyAutoHide,
            legacyBarAutoHidePushWindows: legacyPush,
            autoHideRevealedById: live?.autoHideRevealedById ?? ({})
        })
        const result = ModuleLayout.edgeInsetsForModules([],options,Appearance.fontSizeScale,AbyssStyle.perimeterThickness,AbyssStyle.barThickness,false)
        if (!root.barEnabledOnOutput(name)) return result
        const screen = Quickshell.screens.find(s => s.name === name)
        const vertical = !Geometry.horizontal(root.barEdge)
        const zones = Geometry.barZones((vertical ? Config.options?.bar?.verticalLayout : Config.options?.bar?.layout) ?? {},vertical,Config.options?.bar?.modules ?? {})
        const placements = live?.placements ?? ModuleLayout.resolve(Config.options?.abyss?.modules,name,ModuleLayout.seed(zones,root.barEdge,screen?.width ?? 1920,screen?.height ?? 1080))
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
    // Mutual exclusion among heavy overlays (Dashboard / Settings / Nexus / Overview / Control Panel)
    function closeOtherHeavyOverlays(exceptKind: string): void {
        if (root._closingHeavyOverlays)
            return
        root._closingHeavyOverlays = true
        try {
            if (exceptKind !== "dashboard" && GlobalStates.dashboardOpen)
                GlobalStates.dashboardOpen = false
            if (exceptKind !== "settings" && GlobalStates.settingsOverlayOpen)
                GlobalStates.settingsOverlayOpen = false
            if (exceptKind !== "controls" && GlobalStates.controlPanelOpen)
                GlobalStates.controlPanelOpen = false
            if (exceptKind !== "overview" && GlobalStates.overviewOpen)
                GlobalStates.overviewOpen = false
            if (exceptKind !== "utility" && GlobalStates.cheatsheetOpen)
                GlobalStates.cheatsheetOpen = false
            if (exceptKind !== "nexus" && AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                AlisIntergration.nexus.close()
            if (exceptKind !== "files" && AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                AlisIntergration.alisFiles.close()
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
            if (GlobalStates.wallpaperSelectorOpen && AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                AlisIntergration.nexus.close()
            if (GlobalStates.wallpaperSelectorOpen && AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                AlisIntergration.alisFiles.close()
        }
        function onWallpaperLauncherOpenChanged(): void {
            if (GlobalStates.wallpaperLauncherOpen && AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                AlisIntergration.nexus.close()
            if (GlobalStates.wallpaperLauncherOpen && AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                AlisIntergration.alisFiles.close()
        }
        function onCoverflowSelectorOpenChanged(): void {
            if (GlobalStates.coverflowSelectorOpen && AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                AlisIntergration.nexus.close()
            if (GlobalStates.coverflowSelectorOpen && AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                AlisIntergration.alisFiles.close()
        }
        function onControlPanelOpenChanged(): void {
            if (GlobalStates.controlPanelOpen) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("controls")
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
        function onIsOpenChanged(): void {
            if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                root.closeOtherHeavyOverlays("nexus")
            }
        }
    }
    Connections {
        target: AlisIntergration.alisFiles
        ignoreUnknownSignals: true
        function onIsOpenChanged(): void {
            if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true)) {
                root.largeTargetOutput = GlobalStates.resolveOutputName("",[])
                if (!Boolean(AlisIntergration.alisFiles?.portalActive))
                    root.closeOtherHeavyOverlays("files")
                else
                    root.yieldCompanionOnAllOutputs()
            }
        }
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
                        Number(controls.progress ?? 0),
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
                                controlPanelProgress:controls.progress,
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
                if (["clock","resources","battery","media","weather","workspaces","timer","shellUpdate","taskbar","notesTimers","notificationActivity"].includes(k))
                    return k
                return ""
            }
            function popupSourceModule(kind,edge,along,allowAnyEdge = false) {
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
            function bodyInsets(edge,along,span,ownLauncherKind = "") {
                return ModuleLayout.clearanceInsets(nativeInsets,
                    bar.visible ? bar.clearanceDeformations : [],edge,along,span,ownLauncherKind)
            }
            readonly property bool fullscreenCovered: GameMode.hasFullscreenOnOutput(outputName)
            readonly property bool presented: !GlobalStates.screenLocked
                && (!fullscreenCovered || (Config.options?.abyss?.perimeter?.visibleInFullscreen ?? false))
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
            readonly property var physicalInsets: ({left:0,top:0,right:0,bottom:0})
            readonly property var paintInsets: (physicalOsdResident || physicalPolkitResident) ? physicalInsets : nativeInsets
            readonly property bool editorOpen: GlobalStates.abyssEditing && GlobalStates.abyssEditorTargetOutput === outputName
            readonly property bool nexusOpen: nexusBody.open
            readonly property bool filesOpen: filesBody.open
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
            readonly property bool wallpaperLauncherTargetOpen: window.presented && field.ready
                && GlobalStates.wallpaperLauncherOpen
                && (Config.options?.enabledPanels ?? []).includes("iiWallpaperSelector")
                && GlobalStates.resolveOutputName(GlobalStates.wallpaperSelectorTargetMonitor, []) === window.outputName
            readonly property bool wallpaperStageEditing: window.wallpaperLauncherTargetOpen
                && DesktopEditStage.wallpaperStageEnabled
            readonly property string editStageMode: !window.presented || !field.ready || !DesktopEditStage.stageEnabled ? ""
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
                if (mode === "abyss")
                    return editorLoader.item?.desiredDockWidth ?? 960
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredDockWidth ?? 960
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editDockWidth ?? 940
                if (mode === "settings")
                    return settings.contentItem.item?.editDockWidth ?? 960
                if (mode === "wallpaper")
                    return stageWallpaperLoader.item?.desiredDockWidth ?? 980
                return 960
            }
            readonly property real rawStageDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "abyss")
                    return editorLoader.item?.desiredDockHeight ?? 218
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredDockHeight ?? 168
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editDockHeight ?? 168
                if (mode === "settings")
                    return settings.contentItem.item?.editDockHeight ?? 168
                if (mode === "wallpaper")
                    return stageWallpaperLoader.item?.desiredDockHeight ?? 176
                return 168
            }
            property real latchedStageDockWidth: 960
            property real latchedStageDockHeight: 209
            property real latchedStageLeftDockWidth: 244
            property real latchedStageLeftDockHeight: 252
            property real latchedStageRightDockWidth: 262
            property real latchedStageRightDockHeight: 394
            readonly property bool widgetManagerRightOpen: window.editStageMode === "widgets"
            readonly property real rawStageLeftDockWidth: {
                const mode = window.displayEditStageMode
                if (mode === "abyss")
                    return editorLoader.item?.desiredLeftDockWidth ?? 0
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editLeftDockWidth ?? 0
                return 0
            }
            readonly property real rawStageLeftDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "abyss")
                    return editorLoader.item?.desiredLeftDockHeight ?? 0
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editLeftDockHeight ?? 0
                return 0
            }
            readonly property real rawStageRightDockWidth: {
                const mode = window.displayEditStageMode
                if (mode === "abyss")
                    return editorLoader.item?.desiredRightDockWidth ?? 0
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredRightDockWidth ?? 380
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editRightDockWidth ?? 0
                return 0
            }
            readonly property real rawStageRightDockHeight: {
                const mode = window.displayEditStageMode
                if (mode === "abyss")
                    return editorLoader.item?.desiredRightDockHeight ?? 0
                if (mode === "widgets")
                    return window.externalWidgetEditor?.desiredRightDockHeight ?? 560
                if (mode === "dashboard")
                    return window.activeDashboardEditItem?.editRightDockHeight ?? 0
                return 0
            }
            onRawStageDockWidthChanged: {
                if (window.editStageMode.length > 0 && window.rawStageDockWidth > 200)
                    window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
            }
            onRawStageDockHeightChanged: {
                if (window.editStageMode.length > 0 && window.rawStageDockHeight > 40)
                    window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
            }
            onRawStageLeftDockWidthChanged: {
                if ((window.editStageMode === "abyss" || window.editStageMode === "dashboard") && window.rawStageLeftDockWidth > 160) {
                    window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageLeftDockHeightChanged: {
                if ((window.editStageMode === "abyss" || window.editStageMode === "dashboard") && window.rawStageLeftDockHeight > 120)
                    window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
            }
            onRawStageRightDockWidthChanged: {
                if ((window.editStageMode === "abyss" || window.editStageMode === "dashboard" || window.widgetManagerRightOpen) && window.rawStageRightDockWidth > 160) {
                    window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                    if (window.editStageProgress > 0.0001 && !window._coalescingStageSync)
                        window.scheduleDesktopEditStageSync()
                }
            }
            onRawStageRightDockHeightChanged: {
                if ((window.editStageMode === "abyss" || window.editStageMode === "dashboard" || window.widgetManagerRightOpen) && window.rawStageRightDockHeight > 120)
                    window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
            }
            property real animatedStageDockWidth: window.latchedStageDockWidth
            Behavior on animatedStageDockWidth {
                enabled: AbyssStyle.motionEnabled && window.editStageProgress >= 0.98 && window.editStageMode.length > 0
                NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
            }
            property real animatedStageDockHeight: window.latchedStageDockHeight
            Behavior on animatedStageDockHeight {
                enabled: AbyssStyle.motionEnabled && window.editStageProgress >= 0.98 && window.editStageMode.length > 0
                NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
            }
            property real animatedStageLeftDockWidth: window.latchedStageLeftDockWidth
            Behavior on animatedStageLeftDockWidth {
                enabled: AbyssStyle.motionEnabled && window.editStageProgress >= 0.98 && window.editStageMode.length > 0
                NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
            }
            property real animatedStageLeftDockHeight: window.latchedStageLeftDockHeight
            Behavior on animatedStageLeftDockHeight {
                enabled: AbyssStyle.motionEnabled && window.editStageProgress >= 0.98 && window.editStageMode.length > 0
                NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
            }
            property real animatedStageRightDockWidth: window.latchedStageRightDockWidth
            Behavior on animatedStageRightDockWidth {
                enabled: AbyssStyle.motionEnabled && window.editStageProgress >= 0.98 && window.editStageMode.length > 0
                NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
            }
            property real animatedStageRightDockHeight: window.latchedStageRightDockHeight
            Behavior on animatedStageRightDockHeight {
                enabled: AbyssStyle.motionEnabled && window.editStageProgress >= 0.98 && window.editStageMode.length > 0
                NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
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
            property real editStageProgress: (window.editStageMode.length > 0 && window._stageAnimArmed) ? 1 : 0
            Behavior on editStageProgress {
                enabled: AbyssStyle.motionEnabled
                NumberAnimation { duration: AbyssStyle.motionNormal; easing.type: Easing.OutCubic }
            }
            property real stageRightOpenProgress: (window.editStageMode === "abyss" || window.editStageMode === "dashboard" || window.widgetManagerRightOpen) ? 1 : 0
            Behavior on stageRightOpenProgress {
                enabled: AbyssStyle.motionEnabled
                NumberAnimation { duration: AbyssStyle.motionNormal; easing.type: Easing.OutCubic }
            }
            property bool _coalescingStageSync: false
            property bool _stageSyncQueued: false
            function scheduleDesktopEditStageSync(): void {
                if (window._stageSyncQueued)
                    return
                window._stageSyncQueued = true
                Qt.callLater(() => {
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
                    if (window.editStageMode.length > 0) {
                        if (window.rawStageDockWidth > 200)
                            window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
                        if (window.rawStageDockHeight > 40)
                            window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
                        if (window.editStageMode === "abyss" || window.editStageMode === "dashboard") {
                            if (window.rawStageLeftDockWidth > 160)
                                window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                            if (window.rawStageLeftDockHeight > 120)
                                window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
                            if (window.rawStageRightDockWidth > 160)
                                window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                            if (window.rawStageRightDockHeight > 120)
                                window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                        } else if (window.widgetManagerRightOpen) {
                            if (window.rawStageRightDockWidth > 160)
                                window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                            if (window.rawStageRightDockHeight > 120)
                                window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                        }
                    }
                    const mode = window.displayEditStageMode
                    const hasLeft = mode === "abyss"
                        || (mode === "dashboard" && window.rawStageLeftDockWidth > 160)
                    const hasRight = mode === "abyss"
                        || (mode === "dashboard" && window.rawStageRightDockWidth > 160)
                        || (mode === "widgets" && (window.widgetManagerRightOpen || window.stageRightOpenProgress > 0.001))
                    const leftProg = hasLeft ? window.editStageProgress : 0
                    const rightProg = (mode === "abyss" || (mode === "dashboard" && hasRight))
                        ? window.editStageProgress
                        : (hasRight ? Math.min(window.editStageProgress, window.stageRightOpenProgress) : 0)
                    DesktopEditStage.setStage(
                        window.outputName,
                        mode,
                        window.editStageProgress,
                        window.animatedStageDockWidth,
                        window.animatedStageDockHeight,
                        hasLeft ? window.animatedStageLeftDockWidth : 0,
                        hasLeft ? window.animatedStageLeftDockHeight : 0,
                        hasRight ? window.animatedStageRightDockWidth : 0,
                        hasRight ? window.animatedStageRightDockHeight : 0,
                        leftProg,
                        rightProg
                    )
                } finally {
                    window._coalescingStageSync = false
                }
            }
            onEditStageModeChanged: {
                window._coalescingStageSync = true
                if (window.editStageMode.length > 0) {
                    const freshEntry = window.retainedEditStageMode.length === 0 && window.editStageProgress <= 0.0001
                    window.retainedEditStageMode = window.editStageMode
                    if (window.rawStageDockWidth > 200)
                        window.latchedStageDockWidth = Math.round(window.rawStageDockWidth)
                    if (window.rawStageDockHeight > 40)
                        window.latchedStageDockHeight = Math.round(window.rawStageDockHeight)
                    if (window.rawStageLeftDockWidth > 160)
                        window.latchedStageLeftDockWidth = Math.round(window.rawStageLeftDockWidth)
                    if (window.rawStageLeftDockHeight > 120)
                        window.latchedStageLeftDockHeight = Math.round(window.rawStageLeftDockHeight)
                    if (window.rawStageRightDockWidth > 160)
                        window.latchedStageRightDockWidth = Math.round(window.rawStageRightDockWidth)
                    if (window.rawStageRightDockHeight > 120)
                        window.latchedStageRightDockHeight = Math.round(window.rawStageRightDockHeight)
                    if (freshEntry && AbyssStyle.motionEnabled) {
                        const willParkWidgets = window.editStageMode === "widgets" && DesktopEditStage.parkEmptyWorkspace
                        const waitStageCapture = window.editStageMode.length > 0
                            && !willParkWidgets
                            && window.desktopHasApps
                            && window.stageCleanScreenAvailable
                            && !(stageActiveWindowsLoader.item?.captureReady ?? false)
                            && !(stageActiveWindowsLoader.item?.captureFailed ?? false)
                        window._stageAnimArmed = false
                        stageAnimArmTimer.interval = waitStageCapture ? 220 : 16
                        stageAnimArmTimer.restart()
                    } else {
                        stageAnimArmTimer.stop()
                        window._stageAnimArmed = true
                    }
                } else {
                    stageAnimArmTimer.stop()
                    window._stageAnimArmed = false
                }
                if (window.editStageMode === "widgets")
                    DesktopEditStage.park(window.outputName)
                else if (DesktopEditStage.parkedOutput === window.outputName)
                    DesktopEditStage.unpark()
                window._coalescingStageSync = false
                window.syncDesktopEditStage()
            }
            onWidgetManagerRightOpenChanged: window.scheduleDesktopEditStageSync()
            onEditStageProgressChanged: window.syncDesktopEditStage()
            onStageRightOpenProgressChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageLeftDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageLeftDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageRightDockWidthChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            onAnimatedStageRightDockHeightChanged: if (window.editStageProgress > 0.0001) window.scheduleDesktopEditStageSync()
            readonly property var editCard: DesktopEditStage.cardFor(window.outputName, window.width, window.height)
            readonly property bool editStageVisible: window.editCard.p > 0.001
            readonly property bool stageCapturesDesktop: window.editStageMode === "abyss"
                || window.editStageMode === "dashboard"
                || window.editStageMode === "settings"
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
                && !controls.visualResident
                && !wallpaperBody.visualResident
                && !popup.visualResident
                && !utility.visualResident
                && !dialogBody.visualResident
            readonly property bool stageHostActive: window.visible && window.presented && Config.ready && DesktopEditStage.stageEnabled
            onStageHostActiveChanged: DesktopEditStage.setHost(window.outputName, window.stageHostActive)
            onOutputNameChanged: {
                if (window.stageHostActive)
                    DesktopEditStage.setHost(window.outputName, true)
            }
            Component.onCompleted: {
                window.adoptDesktopStageChildren()
                DesktopEditStage.setHost(window.outputName, window.stageHostActive)
            }
            Component.onDestruction: {
                window._disposeTypeCacheComponents()
                DesktopEditStage.setHost(window.outputName, false)
                DesktopEditStage.clearStage(window.outputName)
                if (DesktopEditStage.parkedOutput === window.outputName)
                    DesktopEditStage.unpark()
            }
            readonly property Item stageAbyssDockHost: DesktopEditStage.stageEnabled ? stageAbyssDockContainer : null
            readonly property Item stageDashboardDockHost: DesktopEditStage.stageEnabled ? stageDashboardDockContainer : null
            readonly property Item stageLeftDashboardDockHost: DesktopEditStage.stageEnabled ? stageLeftDashboardDockContainer : null
            readonly property Item stageRightDashboardDockHost: DesktopEditStage.stageEnabled ? stageRightDashboardDockContainer : null
            readonly property Item stageSettingsDockHost: DesktopEditStage.stageEnabled ? stageSettingsDockContainer : null
            onPresentedChanged: {
                if (!presented) {
                    window.clearScreenEdgeHoverBridge()
                    if (editorOpen) GlobalStates.abyssEditing = false
                }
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
            WlrLayershell.layer: GlobalStates.settingsNativeDialogOpen ? WlrLayer.Bottom : (PolkitService.active && !polkitBody.open) ? WlrLayer.Top : (window.physicalOsdResident || window.physicalPolkitResident || (CompositorService.isNiri && window.presented) || window.editorOpen || Boolean(window.editStageVisible) || wallpaperBody.open || (keyboardBody.open && (Config.options?.osk?.keepOnTop ?? false)) || utility.open || liquid.popupsOpen || toastBody.open || polkitBody.open || dialogBody.open || companionExtension.editing || settings.open || dashboardBody.open || Boolean(window.nexusOpen) || Boolean(window.filesOpen) || controls.open || (window.fullscreenCovered && window.presented)) ? WlrLayer.Overlay : WlrLayer.Top
            WlrLayershell.keyboardFocus: !(window.presented || polkitBody.open) || !field.ready || GlobalStates.regionSelectorOpen || GlobalStates.settingsNativeDialogOpen || (PolkitService.active && !polkitBody.open) || window.overviewDragging || (companionExtension.curiosityOwned && !filesBody.presented)
                ? WlrKeyboardFocus.None
                : (window.editorOpen || window.wallpaperStageEditing || (utility.presented && (utility.ready || utility.loadingPresentationActive)) || liquid.popupExclusiveFocus || (popup.presented && (popup.contentItem.item?.keyboardFocus ?? false)) || (polkitBody.presented && (polkitBody.ready || polkitBody.loadingPresentationActive)) || (dialogBody.presented && dialogBody.ready) || (aux.presented && (aux.ready || aux.loadingPresentationActive)) || (wallpaperBody.presented && (wallpaperBody.ready || wallpaperBody.loadingPresentationActive)) || (clipboardBody.presented && (clipboardBody.ready || clipboardBody.loadingPresentationActive)) || (settings.presented && (settings.ready || settings.loadingPresentationActive)) || (dashboardBody.presented && (dashboardBody.ready || dashboardBody.loadingPresentationActive)) || (nexusBody.presented && (nexusBody.ready || nexusBody.loadingPresentationActive)) || (filesBody.presented && (filesBody.ready || filesBody.loadingPresentationActive)) || (controls.presented && (controls.ready || controls.loadingPresentationActive)) || (companionExtension.editing && !companionExtension.keyboardFocusOnDemand)) ? WlrKeyboardFocus.Exclusive
                : (window.widgetStageEditing || companionExtension.keyboardFocusOnDemand || liquid.popupOnDemandFocus || (leftPanel.presented && (leftPanel.ready || leftPanel.loadingPresentationActive)) || (rightPanel.presented && (rightPanel.ready || rightPanel.loadingPresentationActive)) || (popup.presented && popup.ready && !(popup.activeKind === "dockAppMenu" && (GlobalStates.abyssPopupTransient || !popup.requestedOpen))) || (notification.presented && notification.ready && notification.contentKind === "center"))
                    ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
            anchors { top: true; bottom: true; left: true; right: true }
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
                Region { x: window.overlayPopupBounds.x; y: window.overlayPopupBounds.y; width: window.presented && field.ready && window.overlayPopupActive ? window.overlayPopupBounds.width : 0; height: window.overlayPopupBounds.height }
                Region { regions: window.presented && field.ready && bar.visible ? bar.inputRegions : [] }
                Region { regions: window.presented && field.ready && bar.visible && !window.editStageVisible && !window.editorOpen ? bar.autoHideTriggerRegions : [] }
                Region { regions: companionExtension.inputRegions }
                Region { regions: window.presented && field.ready && (editorLoader.item?.visible ?? false) ? (editorLoader.item?.regions ?? []) : [] }
                Region { item: window.presented && revealTrigger.visible ? revealTrigger : emptyInput }
                Region { item: window.presented && dockTrigger.visible ? dockTrigger : emptyInput }
                Region { x: widgetEditorBody.inputBounds.x; y: widgetEditorBody.inputBounds.y; width: window.presented && field.ready ? widgetEditorBody.inputBounds.width : 0; height: widgetEditorBody.inputBounds.height }
                Region { x: leftReveal.x; y: leftReveal.y; width: leftReveal.available ? leftReveal.width : 0; height: leftReveal.height }
                Region { x: rightReveal.x; y: rightReveal.y; width: rightReveal.available ? rightReveal.width : 0; height: rightReveal.height }
                Region { x: leftPanel.inputBounds.x; y: leftPanel.inputBounds.y; width: window.presented && field.ready ? leftPanel.inputBounds.width : 0; height: leftPanel.inputBounds.height }
                Region { x: rightPanel.inputBounds.x; y: rightPanel.inputBounds.y; width: window.presented && field.ready ? rightPanel.inputBounds.width : 0; height: rightPanel.inputBounds.height }
                Region { x: dialogBody.inputBounds.x; y: dialogBody.inputBounds.y; width: window.presented && field.ready ? dialogBody.inputBounds.width : 0; height: dialogBody.inputBounds.height }
                Region { regions: window.presented && field.ready ? liquid.nativeInputRegions : [] }
                Region { x: dock.inputBounds.x; y: dock.inputBounds.y; width: window.presented && field.ready && !window.widgetStageEditing ? dock.inputBounds.width : 0; height: dock.inputBounds.height }
                Region { item:corners.notesAvailable ? corners.notesAnchor : emptyInput }
                Region { item:corners.centerAvailable ? corners.centerAnchor : emptyInput }
                Region { regions:corners.sidebarRegions }
                Region { x: notification.inputBounds.x; y: notification.inputBounds.y; width: window.presented && field.ready ? notification.inputBounds.width : 0; height: notification.inputBounds.height }
                Region { x: toastBody.inputBounds.x; y: toastBody.inputBounds.y; width: window.presented && field.ready ? toastBody.inputBounds.width : 0; height: toastBody.inputBounds.height }
                Region { x: osd.inputBounds.x; y: osd.inputBounds.y; width: (window.presented || window.physicalOsdResident) && field.ready ? osd.inputBounds.width : 0; height: osd.inputBounds.height }
                Region { x: dashboardBody.inputBounds.x; y: dashboardBody.inputBounds.y; width: window.presented && field.ready && !PolkitService.active ? dashboardBody.inputBounds.width : 0; height: dashboardBody.inputBounds.height }
                Region { x: nexusBody.inputBounds.x; y: nexusBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? nexusBody.inputBounds.width : 0; height: nexusBody.inputBounds.height }
                Region { x: filesBody.inputBounds.x; y: filesBody.inputBounds.y; width: window.presented && field.ready && !GlobalStates.settingsNativeDialogOpen && !GlobalStates.regionSelectorOpen && !GlobalStates.annotationEditorOpen && !PolkitService.active ? filesBody.inputBounds.width : 0; height: filesBody.inputBounds.height }
                Region { x: controls.inputBounds.x; y: controls.inputBounds.y; width: window.presented && field.ready && !PolkitService.active ? controls.inputBounds.width : 0; height: controls.inputBounds.height }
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
                Region { x: Math.floor(window.editCard.right); y: 0; width: window.presented && field.ready && window.editStageVisible && window.editStageProgress >= 0.999 ? Math.max(0, window.width - Math.floor(window.editCard.right)) : 0; height: window.height }
                Region { x: 0; y: 0; width: window.presented && field.ready && window.editStageVisible && window.editStageProgress >= 0.999 ? window.width : 0; height: Math.max(0, Math.ceil(window.editCard.y)) }
                Region { x: 0; y: Math.floor(window.editCard.bottom); width: window.presented && field.ready && window.editStageVisible && window.editStageProgress >= 0.999 ? window.width : 0; height: Math.max(0, window.height - Math.floor(window.editCard.bottom)) }
                Region { x: Math.floor(window.editCard.x); y: Math.floor(window.editCard.y); width: window.presented && field.ready && window.stageCapturesDesktop && window.editStageProgress >= 0.999 ? Math.ceil(window.editCard.width) : 0; height: Math.ceil(window.editCard.height) }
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
                    GlobalStates.abyssDockMenuTriggerHovered = false
                }
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = ""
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
                || nexusBody.presented || filesBody.presented || settings.presented || controls.presented || wallpaperBody.presented
                || window.wallpaperStageEditing
                || window.widgetStageEditing
                || utility.presented || polkitBody.presented || dialogBody.presented || window.editorOpen
                || companionExtension.popupOpen
            readonly property bool anyBodyVisualResident: aux.visualResident
                || clipboardBody.visualResident || leftPanel.visualResident
                || rightPanel.visualResident || popup.visualResident || dashboardBody.visualResident
                || nexusBody.visualResident || filesBody.visualResident || settings.visualResident || controls.visualResident || wallpaperBody.visualResident
                || window.wallpaperStageEditing
                || utility.visualResident || polkitBody.visualResident || dialogBody.visualResident || notification.visualResident || osd.visualResident
            function presentedBodyHostForItem(item: Item): var {
                if (!item || item === window.contentItem || item === perimeterEscapeFallback)
                    return null
                const popupHosts = window._popupHosts()
                    .filter(h => h.presented)
                const activeRoots = [
                    polkitBody.presented ? polkitBody : null,
                    aux.presented ? aux : null,
                    dashboardBody.presented ? dashboardBody : null,
                    nexusBody.presented ? nexusBody : null,
                    filesBody.presented ? filesBody : null,
                    settings.presented ? settings : null,
                    controls.presented ? controls : null,
                    leftPanel.presented ? leftPanel : null,
                    rightPanel.presented ? rightPanel : null,
                    clipboardBody.presented ? clipboardBody : null,
                    wallpaperBody.presented ? wallpaperBody : null,
                    window.wallpaperStageEditing ? stageWallpaperDockContainer : null,
                    utility.presented ? utility : null,
                    dialogBody.presented ? dialogBody : null,
                    popup.presented ? popup : null,
                    (editorLoader.item?.visible ?? false) ? editorLoader.item : null,
                    window.editStageVisible ? stageEditDock : null,
                    window.editStageVisible ? stageLeftEditDock : null,
                    window.editStageVisible ? stageRightEditDock : null,
                    window.widgetStageEditing ? stageWidgetDockContainer : null,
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
            function isFocusInsidePresentedBody(item: Item): bool {
                return window.presentedBodyHostForItem(item) !== null
            }
            function ensureEscapeFocus(): void {
                if (!(window.presented || polkitBody.open) || !field.ready || !window.anyInteractiveBodyPresented
                        || GlobalStates.regionSelectorOpen || GlobalStates.annotationEditorOpen)
                    return
                if (polkitBody.presented && polkitBody.acceptsInput && polkitBody.ready) {
                    if (window.presentedBodyHostForItem(window.activeWindowFocusItem) === polkitBody)
                        return
                } else if (window.isFocusInsidePresentedBody(window.activeWindowFocusItem)) {
                    return
                }
                if ((editorLoader.item?.visible ?? false) && editorLoader.item.enabled) {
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
                const candidateHosts = [
                    polkitBody,
                    dialogBody,
                    utility,
                    wallpaperBody,
                    clipboardBody,
                    aux,
                    settings,
                    nexusBody,
                    filesBody,
                    dashboardBody,
                    controls,
                    popup
                ].concat(sidebarAndPopupPeers)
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
                enabled: window.presented && field.ready
                    && !GlobalStates.settingsNativeDialogOpen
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
                    if (event.key === Qt.Key_Escape && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier)) {
                        perimeterEscapeFallback.triggerEscape(event)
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
                    if (GlobalStates.settingsNativeDialogOpen) {
                        if (event) event.accepted = true
                        return
                    }
                    window.dashboardEscapeFallbackCount++
                    if (polkitBody.presented) {
                        PolkitService.cancel()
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
                    if (filesBody.presented
                            && Boolean(AlisIntergration.alisFiles?.portalActive)
                            && typeof filesBody.contentItem?.item?.handleEscape === "function"
                            && filesBody.contentItem.item.handleEscape()) {
                        if (event) event.accepted = true
                        window.ensureEscapeFocus()
                        return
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
                    if (editorLoader.item?.visible ?? false) {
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
                        GlobalStates.cancelWidgetEditMode()
                        if (event) event.accepted = true
                        return
                    }
                    const closingDockAppMenu = popup.activeKind === "dockAppMenu"
                    window.closePopup()
                    if (root.utilityKind) root.closeUtility()
                    GlobalStates.closeSidebarLeft()
                    GlobalStates.closeSidebarRight()
                    if ((dock.fifoAutoClosable
                            || (closingDockAppMenu && Boolean(Config.options?.dock?.hoverToReveal ?? false)))
                        && !window.dockDirectInteracting) {
                        dockClose.stop()
                        window.dockHovered = false
                        liquid.clearHoverSurface("dock")
                    }
                    GlobalStates.dashboardOpen = false
                    GlobalStates.controlPanelOpen = false
                    GlobalStates.settingsOverlayOpen = false
                    if (AlisIntergration.nexus?.isOpen && (AlisIntergration.nexus?.overlayMode ?? true))
                        AlisIntergration.nexus.close()
                    if (AlisIntergration.alisFiles?.isOpen && (AlisIntergration.alisFiles?.overlayMode ?? true))
                        AlisIntergration.alisFiles.close()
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
            readonly property bool _editorRetainedForClose: window._editorOpenedOnce
                && window.displayEditStageMode === "abyss" && window.editStageVisible
            onEditorOpenChanged: {
                if (editorOpen) {
                    window._editorOpenedOnce = true
                    window._editorWarmEvicted = false
                }
            }
            Loader {
                id: editorLoader
                z: 30
                anchors.fill: parent
                asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && !item
                active: window.editorOpen || window._editorRetainedForClose
                    || (window._keepPanelsWarm && window._editorOpenedOnce && !window._editorWarmEvicted)
                function _syncEditor(): void {
                    if (active) {
                        if (!item && status !== Loader.Loading) {
                            asynchronous = (Quickshell.env("QT_QUICK_BACKEND") !== "software") && !item
                            setSource("AbyssEdgeEditor.qml", {
                                outputName: window.outputName,
                                moduleLayer: bar,
                                controller: liquid,
                                visible: window.editorOpen && window.presented && field.ready,
                                edgeInsets: window.nativeInsets,
                                externalDockParent: DesktopEditStage.stageEnabled ? stageAbyssDockContainer : null,
                                externalLeftDockParent: DesktopEditStage.stageEnabled ? stageLeftAbyssDockContainer : null,
                                externalRightDockParent: DesktopEditStage.stageEnabled ? stageRightAbyssDockContainer : null
                            })
                        }
                    } else if (source.toString().length > 0) {
                        source = ""
                    }
                }
                Component.onCompleted: _syncEditor()
                onActiveChanged: _syncEditor()
                onLoaded: if (window.editorOpen) Qt.callLater(() => { if (typeof window !== "undefined" && window) window.ensureEscapeFocus() })
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "visible"; value: window.editorOpen && window.presented && field.ready }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "outputName"; value: window.outputName }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "edgeInsets"; value: window.nativeInsets }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "externalDockParent"; value: DesktopEditStage.stageEnabled ? stageAbyssDockContainer : null }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "externalLeftDockParent"; value: DesktopEditStage.stageEnabled ? stageLeftAbyssDockContainer : null }
                Binding { target: editorLoader.item; when: editorLoader.item !== null; property: "externalRightDockParent"; value: DesktopEditStage.stageEnabled ? stageRightAbyssDockContainer : null }
            }
            property string transientPopupHoverKind: ""
            AbyssBar {
                id: bar
                outputName: window.outputName
                liquidController: liquid
                stageScale: window.editCard.s
                stageOffsetX: window.editCard.x
                stageOffsetY: window.editCard.y
                leftSidebarRecord: leftPanel.progress > 0.001 ? leftPanel.record : null
                rightSidebarRecord: rightPanel.progress > 0.001 ? rightPanel.record : null
                popupObstacleRects: window.popupObstacleRects
                basePaintInsets: window.paintInsets
                edge: root.barEdge
                editing: window.editorOpen || (editorLoader.item?.visible ?? false) || window.widgetStageEditing
                edgebarBlocked: corners.blocked
                edgeHoverSessionActive: window.screenEdgeHoverSessionActive
                forceRevealAll: Boolean(root.revealedBars[window.outputName])
                draggedIds: (editorLoader.item?._dragging ?? false) ? (editorLoader.item?.targetIds ?? []) : []
                draftPlacements: (editorLoader.item?.visible ?? false) ? (editorLoader.item?.draft ?? null) : null
                draftOptions: (editorLoader.item?.visible ?? false) ? (editorLoader.item?.draftOptions ?? null) : null
                visible: window.presented && field.ready && (window.editorOpen || root.barEnabledOnOutput(window.outputName))
                deferModules: GlobalStates.abyssColdPerimeterRecreatePending
                opacity: GlobalStates.abyssColdPerimeterRecreatePending ? 0 : 1
                anchors.fill: parent
                HoverHandler {
                    id: barHover
                    blocking: false
                    onHoveredChanged: {
                        const autoHideEnabled = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
                        if (hovered) {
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
                    companionExtension.yieldToUser()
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
                    // Explicit/clicked generic popups outrank transient hover sweeps (A2 #3).
                    if (GlobalStates.abyssPopupKind.length > 0 && !GlobalStates.abyssPopupTransient
                            && GlobalStates.abyssPopupTargetOutput === window.outputName)
                        return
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
                    if (hovered) {
                        window.transientPopupHoverKind = kind
                        return
                    }
                    if (window.transientPopupHoverKind === kind)
                        window.transientPopupHoverKind = ""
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
                enabled: AbyssStyle.motionEnabled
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
            AbyssSurfaceController {
                id: liquid
                outputName: window.outputName
                outputWidth: window.width
                outputHeight: window.height
                sharedEdgeHoverEnabled: true
                sharedEdgeHoverActive: window.screenEdgeHoverSessionActive
                fifoWaitCapMs: Math.max(850, (Config.options?.notificationCenter?.closeGraceMs ?? 280) * 2 + 260)
                presented: window.presented
                presentationItem: field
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
                    (editorLoader.item?.visible ?? false) ? (editorLoader.item?.inputRegions ?? []) : [])
            }
            property var _pendingWindowCloseSplashes: []
            function _resolveWindowBottomSplash(win, isOpen): var {
                const active = isOpen
                    ? NiriService.abyssLiquidWindowOpenActive
                    : NiriService.abyssLiquidWindowCloseActive
                if (!window.presented || !active
                        || !liquid.waves.motionAllowed || Number(window.paintInsets?.bottom ?? 0) <= 0.001)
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
                function onAbyssLiquidWindowCloseActiveChanged(): void {
                    if (!NiriService.abyssLiquidWindowCloseActive) {
                        window._pendingWindowCloseSplashes = []
                        windowCloseSplashTimer.stop()
                    }
                }
                function onWindowOpened(win): void {
                    const hit = window._resolveWindowBottomSplash(win, true)
                    if (!hit) return
                    liquid.impulse("bottom", hit.along, hit.span, 0.42, 1.4, "open")
                }
                function onWindowClosed(win): void {
                    const hit = window._resolveWindowBottomSplash(win, false)
                    if (!hit) return
                    const slowdown = Math.max(0.5, Math.min(5.0, Number(NiriService.animationSlowdown) || 1.0))
                    const dueAt = Date.now() + Math.round(255 * slowdown)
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
            function dockBlockedByPopups(dockSurface): bool {
                if (!dockSurface) return false
                const genericSurface = popup.targetRecord?.surface ?? popup.record?.surface ?? null
                if (popup.requestedOpen && popup.activeKind !== "dockAppMenu"
                        && genericSurface && liquid._rectsOverlap(genericSurface, dockSurface, 10))
                    return true
                for (const h of window._popupHosts()) {
                    const hostSurface = h.requestedRecord?.surface ?? h.targetRecord?.surface ?? h.record?.surface ?? null
                    if (h.open && hostSurface && liquid._rectsOverlap(hostSurface, dockSurface, 10))
                        return true
                }
                return false
            }
            AbyssSpectrumController {
                waves:liquid.waves
                outputName:window.outputName
                barEdge:root.barEdge
                presented:window.presented && field.ready && !window.editorOpen
            }
            readonly property bool sidebarRevealAvailable: window.presented && field.ready && !window.editorOpen && !window.editStageVisible
                && (Config.options?.abyss?.sidebars?.hoverEnabled ?? true)
                && Geometry.targets(window.outputName,Config.options?.sidebar?.screenList ?? [],Quickshell.screens.map(s=>s.name))
            readonly property bool sidebarOpeningAllowed: !utility.open
                && !controls.open && !clipboardBody.open && !(dialogBody.open && !dialogBody._pairedWithRightPanel) && !GlobalStates.settingsNativeDialogOpen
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
                Boolean(h.hostedPopup?._lingerVisible) && (h.directHovered
                    || h.contentFocused
                    || Boolean(h.hostedPopup?.entryBridgeHeld)
                    || Boolean(h.hostedPopup?.editorFocused)))
            readonly property bool genericPopupDirectInteracting: window.transientPopupHoverKind.length > 0
                || (popup.open && (popup.bodyHovered || popup.triggerHovered || popup.contentFocused))
            readonly property bool dockDirectInteracting: dockHover.hovered || dockRevealHover.hovered
            readonly property bool companionDirectInteracting: Boolean(companionExtension.directInteracting)
            readonly property bool barSurfaceDirectInteracting: revealHover.hovered
                || bar.anyAutoHideTriggerHovered
                || bar.anyAutoHideModuleHovered
                || (Boolean(Config.options?.bar?.autoHide?.enable ?? false) && barHover.hovered)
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
                || window.dockDirectInteracting
                || window.companionDirectInteracting
                || window.barSurfaceDirectInteracting
            readonly property bool edgeOverlayBlocked: !window.presented || !field.ready || window.editorOpen || window.editStageVisible
                || settings.open || dashboardBody.open || nexusBody.open || filesBody.open
                || utility.open || controls.open || aux.open || clipboardBody.open
                || GlobalStates.settingsNativeDialogOpen || PolkitService.active || GlobalStates.regionSelectorOpen
            readonly property bool hasHoverableEdgeSurfaceOpen:
                window.dockHovered
                || Boolean(root.revealedBars[window.outputName])
                || bar.anyHoverAutoHideModuleRevealed
                || leftPanel.open || rightPanel.open || dialogBody.open
                || popup.open || corners.notesOpen || corners.centerOpen
                || window._popupHosts().some(h => Boolean(h.hostedPopup?._lingerVisible))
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
                    if (window.dockHovered && dock.fifoAutoClosable) {
                        dockClose.stop()
                        liquid.cancelHoverSurfaceClose("dock")
                        liquid.noteHoverSurfaceActive("dock", true)
                    }
                    return
                }
                if (Boolean(root.revealedBars[window.outputName]) && !barHover.hovered && !revealHover.hovered) {
                    if (autoHideEnabled)
                        liquid.noteHoverSurfaceLeave("abyssBar", true)
                    barClose.restart()
                }
                if (window.dockHovered && !dockHover.hovered && !dockRevealHover.hovered) {
                    if (dock.fifoAutoClosable)
                        liquid.noteHoverSurfaceLeave("dock", true)
                    dockClose.restart()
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
                closeBlocked: GlobalStates.activeContextMenuCount>0 || window.overlayPopupActive || polkitBody.open || window.dialogBlocksSidebarClose || GlobalStates.settingsNativeDialogOpen || Boolean(AlisIntergration.alisFiles?.portalActive)
                z: 220
            }
            SidebarReveal {
                id: leftReveal
                attachedEdge: leftPanel.edge
                sidebarBody: leftPanel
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
                blocked:settings.open || dashboardBody.open || nexusBody.open || filesBody.open || utility.open || controls.open || aux.open || clipboardBody.open
                    || GlobalStates.settingsNativeDialogOpen || PolkitService.active || GlobalStates.regionSelectorOpen
                onQuickNotesEditorLeaseChanged:(outputName,focused)=>
                    root.setQuickNotesEditorOutput(outputName,focused)
            }
            AbyssBodyHost {
                id: widgetEditorBody
                identity: "widgetEditor"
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
                readonly property real minBodyWidth: Math.max(320, Number(contentItem.item?.minimumUsefulWidth ?? 320))
                readonly property real minBodyHeight: Math.max(320, Number(contentItem.item?.minimumUsefulHeight ?? 320))
                minimumSpan: Math.min(span, Geometry.horizontal(edge) ? minBodyWidth : minBodyHeight)
                minimumDepth: Math.min(depth, Geometry.horizontal(edge) ? minBodyHeight : minBodyWidth)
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
                readonly property var sizeState:ShellLayoutController.currentState("featureSidebar",window.outputName)
                readonly property real bodyWidth:Math.min(window.width*.8,(sizeState.width ?? 460)+(GlobalStates.sidebarLeftExpanded ? 190 : 0))
                readonly property real bodyHeight:Math.min(window.height-window.nativeInsets.top-window.nativeInsets.bottom-72,
                    sizeState.sizeMode === "custom" ? sizeState.customHeight : Math.max(320,contentItem.item?.preferredContentHeight ?? window.height*.7))
                span:Geometry.horizontal(edge) ? bodyWidth : bodyHeight
                depth:Geometry.horizontal(edge) ? bodyHeight : bodyWidth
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
                readonly property real minBodyWidth: Math.max(360, Number(contentItem.item?.minimumUsefulWidth ?? 360))
                readonly property real minBodyHeight: Math.max(420, Number(contentItem.item?.minimumUsefulHeight ?? 420))
                minimumSpan: Math.min(span, Geometry.horizontal(edge) ? minBodyWidth : minBodyHeight)
                minimumDepth: Math.min(depth, Geometry.horizontal(edge) ? minBodyHeight : minBodyWidth)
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
                readonly property var sizeState:ShellLayoutController.currentState("systemSidebar",window.outputName)
                readonly property real bodyWidth:Math.min(window.width*.8,sizeState.width ?? 460)
                readonly property real bodyHeight:Math.min(window.height-window.nativeInsets.top-window.nativeInsets.bottom-72,
                    sizeState.sizeMode === "custom" ? sizeState.customHeight : Math.max(420,contentItem.item?.preferredContentHeight ?? window.height*.7))
                span:Geometry.horizontal(edge) ? bodyWidth : bodyHeight
                depth:Geometry.horizontal(edge) ? bodyHeight : bodyWidth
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
                transientOpen: GlobalStates.abyssPopupTransient
                requestedOpen: window.presented && field.ready
                    && (Config.options?.enabledPanels ?? []).includes("abyssPopup")
                    && requestedKind.length > 0
                    && GlobalStates.resolveOutputName(
                        GlobalStates.abyssPopupTargetOutput,[]) === window.outputName
                readonly property var requestedSourceModule:
                    requestedKind.length > 0 && requestedKind !== "dockAppMenu"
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
                    requestedSourceModule?.geometry
                        ? (Number(requestedSourceModule.geometry.along ?? 0)
                            + Number(requestedSourceModule.geometry.span ?? 0) * 0.5)
                        : GlobalStates.abyssPopupAlong
                hoverKind: window.transientPopupHoverKind
                connectionSourceRect: window.popupSourceRect(
                    activeKind,activeFallbackEdge,activeAlongCenter)
                sourceJoinedEdge: window.popupSourceModule(
                    activeKind,activeFallbackEdge,activeAlongCenter)?.popupJoinedEdge ?? ""
                sourceDetached: Boolean(window.popupSourceModule(
                    activeKind.length > 0 ? activeKind : requestedKind,
                    activeKind.length > 0 ? activeFallbackEdge : requestedFallbackEdge,
                    activeKind.length > 0 ? activeAlongCenter : requestedAlongCenter)?.detached)
                sourceModuleHovered: Boolean(window.popupSourceModule(
                    activeKind,activeFallbackEdge,activeAlongCenter)?.hovered)
                companionVisitActive: companionExtension.utilitiesVisitActive
                peerHovered: window.screenEdgeHoverSessionActive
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
                model: liquid.popupCapacity

                delegate: AbyssBodyHost {
                    id: styledPopupHost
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
                    stableContentSize: true
                    includeEdgeConnection: true
                    readonly property bool followEdgebarCornerAnchor:
                        Boolean(hostedPopup?._liquidAnchor?.edgebarCornerAnchor)
                    readonly property bool followModuleAnchor:
                        !followEdgebarCornerAnchor && Boolean(hostedPopup?._liquidAnchor)
                    floatingPopup: !followEdgebarCornerAnchor
                        && Boolean(hostedPopup?._liquidAnchor?.detached)
                    stackPolicy: "pyramid"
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
                    vacancyExpandHorizontal: vacancyRole.length > 0
                        || (presentationKind === "workspaces" && Geometry.horizontal(edge))
                        || ["clock", "weather", "media", "battery", "resources"].includes(presentationKind)
                    vacancyExpandVertical: vacancyRole.length > 0
                        || (presentationKind === "workspaces" && !Geometry.horizontal(edge))
                        || ["clock", "weather", "media", "battery"].includes(presentationKind)
                        || (presentationKind === "resources" && !Geometry.horizontal(edge))
                    open: window.presented && field.ready
                        && (hostedPopup?.presentationActive ?? false)
                        && ((hostedPopup?.requestedVisible ?? false)
                            || (((hostedPopup?.hoverActivates ?? false) || floatingPopup)
                                && (hostedPopup?._lingerVisible ?? false)))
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
                    externalProgress: hostedPopup?.revealProgress ?? 0
                    embeddedItem: hostedPopup?.contentItem ?? null
                    // Unified popups originate from local mini-launchers.
                    // Exclude the SAME launcher from clearance, otherwise its
                    // own local surface displaces the popup away from the Edge
                    // and makes the inward left/right rim visibly thicker.
                    edgeInsets: window?.bodyInsets(edge,along,span,
                        (presentationKind === "notesTimers"
                         || presentationKind === "notificationActivity")
                            ? presentationKind : "")
                        ?? ({left:0,top:0,right:0,bottom:0})
                    padding: 14
                    span: (Geometry.horizontal(edge)
                        ? (embeddedItem?.implicitWidth ?? 1)
                        : (embeddedItem?.implicitHeight ?? 1))+padding*2
                    depth: (Geometry.horizontal(edge)
                        ? (embeddedItem?.implicitHeight ?? 1)
                        : (embeddedItem?.implicitWidth ?? 1))+padding*2
                    readonly property bool popupCanShrink:
                        presentationKind === "workspaces" || isEdgebarRole
                    minimumSpan: popupCanShrink
                        ? Math.min(span, presentationKind === "workspaces" ? 420 : 240)
                        : span
                    minimumDepth: popupCanShrink
                        ? Math.min(depth, presentationKind === "workspaces" ? 140 : 180)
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
                        // Visual anchors intentionally include the Bar's full
                        // thickness. Only its real, output-owned source pixels
                        // bound the hover corridor across the remaining gap.
                        return region
                            ? Qt.rect(region.x,region.y,region.width,region.height)
                            : Qt.rect(0,0,0,0)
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
                        retainedPlacement = null
                        activationOrder = 0
                        resetPyramidMotion()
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
                        open && window.screenEdgeHoverSessionActive
                    readonly property bool _directContentHovered:
                        popupContentHover.hovered || pairedSidebarHovered
                    readonly property bool effectiveContentHovered:
                        _directContentHovered || sharedPeerHovered
                    function _syncFifoHover(): void {
                        if (!liquid) return
                        if (directHovered || (open && effectiveContentHovered)) {
                            liquid.noteHoverSurfaceActive(identity, popupFifoAutoClosable)
                        } else if (!open) {
                            liquid.clearHoverSurface(identity)
                        } else {
                            liquid.noteHoverSurfaceLeave(identity, popupFifoAutoClosable)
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
            property bool dockHovered: false
            readonly property bool desktopHasApps: {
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
                    window._editStageWarmEvicted = false
                } else {
                    stageWsTransitionTimer.stop()
                    window._stageWsTransitioning = false
                    window._stageWsMaskHold = false
                }
                window._stageWsTrackedId = window._stageActiveWsId
                window._stageWsTrackedIdx = window._stageActiveWsIdx
                window._stageWsPrevHadApps = window.desktopHasApps
            }
            // Retain the source/arrival water during a visit and its final dive.
            // This reads semantic placement and the actor's presentation, not
            // the derived scene/permission, so Dock geometry cannot bind back
            // into its own open decision. Policy reset removes the hold at once.

            readonly property string dockEdge: ["top","bottom","left","right"].includes(Config.options?.dock?.position) ? Config.options.dock.position : "bottom"
            AbyssBodyHost {
                id: dock
                stableContentSize: true
                residentContent: !GlobalStates.abyssColdPerimeterRecreatePending
                includeEdgeConnection: true
                property real cachedSpan: 220
                readonly property real measuredSpan: contentItem.item?.desiredSpan ?? cachedSpan
                readonly property bool _rawRequestDockShow: Boolean(contentItem.item?.requestDockShow)
                property bool latchedRequestDockShow: false
                on_RawRequestDockShowChanged: {
                    if (_rawRequestDockShow === latchedRequestDockShow)
                        return
                    const nextReq = _rawRequestDockShow
                    Qt.callLater(() => {
                        if (dock)
                            dock.latchedRequestDockShow = nextReq
                    })
                }
                readonly property bool attachedPopupHold:
                    liquid.hasPopupAnchoredTo(dock)
                readonly property bool dockAppMenuRetractHold:
                    popup.resident && popup.activeKind === "dockAppMenu"
                onMeasuredSpanChanged: {
                    if (contentItem.item && measuredSpan > 0 && Math.abs(cachedSpan - measuredSpan) > 0.5) {
                        const nextSpan = measuredSpan
                        Qt.callLater(() => {
                            if (dock && nextSpan > 0)
                                dock.cachedSpan = nextSpan
                        })
                    }
                }
                readonly property rect popupCheckSurface: {
                    const checkSpan = Math.min((Geometry.horizontal(edge) ? window.width : window.height) - 80,
                        Math.max(140, cachedSpan))
                    const checkAlong = (Geometry.horizontal(edge) ? window.width : window.height) / 2 - checkSpan / 2
                    return Geometry.panel(window.width, window.height, window.nativeInsets,
                        edge, checkAlong, checkSpan, depth, 1, padding, [], false).surface
                }
                identity: "dock"
                controller: liquid
                anchors.fill: parent
                edge: window.dockEdge
                outputName: window.outputName
                placementPriority: window.dockHovered ? 2 : -1
                placementIntent: window.dockHovered ? "explicit" : "hover"
                open: window.presented && field.ready && GlobalStates.shellEntryReady && (!GlobalStates.widgetEditMode || DesktopEditStage.hosted(window.outputName))
                    && (Config.options?.enabledPanels ?? []).includes("abyssDock") && (Config.options?.dock?.enable ?? true)
                    && Geometry.targets(window.outputName,Config.options?.dock?.screenList ?? [],Quickshell.screens.map(s => s.name))
                    && !window.editorOpen && !settings.visualResident && !dashboardBody.visualResident && !nexusBody.visualResident && !filesBody.visualResident && !controls.visualResident
                    && !aux.visualResident && !clipboardBody.visualResident && !utility.visualResident
                    && (GlobalStates.abyssPopupKind === "dockAppMenu"
                        || popup.activeKind === "dockAppMenu"
                        || attachedPopupHold
                        || latchedRequestDockShow
                        || window.dockHovered
                        || !window.dockBlockedByPopups(popupCheckSurface))
                    && (((Config.options?.dock?.pinnedOnStartup ?? false) && !(Config.options?.dock?.hoverToReveal ?? false)) || window.dockHovered
                        || (!window.desktopHasApps && companionExtension.dockHeld)
                        || attachedPopupHold
                        || dockAppMenuRetractHold
                        || latchedRequestDockShow
                        || (GlobalStates.widgetEditMode && DesktopEditStage.hosted(window.outputName))
                        || ((Config.options?.dock?.showOnDesktop ?? true) && !window.desktopHasApps && !ToplevelManager.activeToplevel?.activated))
                edgeInsets: window.bodyInsets(edge,along,span)
                span: Math.min((Geometry.horizontal(edge) ? window.width : window.height)-80,
                    Math.max(140,measuredSpan))
                along: (Geometry.horizontal(edge) ? window.width : window.height)/2-span/2
                depth: AbyssStyle.dockThickness
                padding: 12
                obstacles: {
                    // Keep the first concat's evaluation/copy phase intact.
                    const result = window.sideObstacles.concat(notification.progress > 0.001 ? [notification.record] : [])
                    if (popup.progress > 0.001 && popup.activeKind !== "dockAppMenu") result.push(popup.record)
                    return result
                }
                readonly property bool fifoAutoClosable:
                    Boolean(Config.options?.dock?.hoverToReveal ?? false)
                    && !dock.attachedPopupHold
                    && !dock.dockAppMenuRetractHold
                    && !dock.latchedRequestDockShow
                    && !((Config.options?.dock?.showOnDesktop ?? true) && !window.desktopHasApps && !ToplevelManager.activeToplevel?.activated)
                    && !(GlobalStates.widgetEditMode && DesktopEditStage.hosted(window.outputName))
                onOpenChanged: {
                    if (!open && liquid)
                        liquid.clearHoverSurface("dock")
                }
                source: "content/AbyssDockContent.qml"
                HoverHandler {
                    id: dockHover
                    parent: dock.hoverParent
                    onHoveredChanged: {
                        if (hovered) {
                            dockClose.stop()
                            liquid.cancelHoverSurfaceClose("dock")
                            window.dockHovered = true
                            if (dock.fifoAutoClosable)
                                liquid.noteHoverSurfaceActive("dock", true)
                            else
                                liquid.clearHoverSurface("dock")
                        } else if (!dockRevealHover.hovered) {
                            if (window.screenEdgeHoverSessionActive) {
                                if (dock.fifoAutoClosable)
                                    liquid.noteHoverSurfaceActive("dock", true)
                            } else {
                                if (dock.fifoAutoClosable)
                                    liquid.noteHoverSurfaceLeave("dock", true)
                                dockClose.restart()
                            }
                        }
                    }
                }
            }
            Item {
                id: dockTrigger
                visible: window.presented && field.ready && !window.editStageVisible && (Config.options?.dock?.hoverToReveal ?? false)
                    && (Config.options?.dock?.enable ?? true) && (Config.options?.enabledPanels ?? []).includes("abyssDock")
                    && Geometry.targets(window.outputName,Config.options?.dock?.screenList ?? [],Quickshell.screens.map(s => s.name))
                width: Geometry.horizontal(window.dockEdge) ? dock.span : AbyssStyle.perimeterThickness
                height: Geometry.horizontal(window.dockEdge) ? AbyssStyle.perimeterThickness : dock.span
                x: Geometry.horizontal(window.dockEdge) ? (window.width-width)/2 : window.dockEdge === "left" ? 0 : window.width-width
                y: Geometry.horizontal(window.dockEdge) ? window.dockEdge === "top" ? 0 : window.height-height : (window.height-height)/2
                HoverHandler {
                    id: dockRevealHover
                    onHoveredChanged: {
                        if (hovered) {
                            dockClose.stop()
                            liquid.cancelHoverSurfaceClose("dock")
                            window.dockHovered = true
                            if (dock.fifoAutoClosable)
                                liquid.noteHoverSurfaceActive("dock", true)
                            else
                                liquid.clearHoverSurface("dock")
                        } else if (!dockHover.hovered) {
                            if (window.screenEdgeHoverSessionActive) {
                                if (dock.fifoAutoClosable)
                                    liquid.noteHoverSurfaceActive("dock", true)
                            } else {
                                if (dock.fifoAutoClosable)
                                    liquid.noteHoverSurfaceLeave("dock", true)
                                dockClose.restart()
                            }
                        }
                    }
                }
            }
            Timer {
                id: dockClose
                interval: 260
                repeat: false
                onTriggered: {
                    if (dockRevealHover.hovered || dockHover.hovered || window.screenEdgeHoverSessionActive)
                        return
                    if (dock.fifoAutoClosable) {
                        liquid.requestHoverSurfaceClose("dock", () => {
                            if (!dockRevealHover.hovered && !dockHover.hovered && !window.screenEdgeHoverSessionActive) {
                                window.dockHovered = false
                                liquid.clearHoverSurface("dock")
                            }
                        })
                    } else {
                        window.dockHovered = false
                        liquid.clearHoverSurface("dock")
                    }
                }
            }
            AbyssBodyHost {
                id:keyboardBody;identity:"keyboard"
                stableContentSize:true
                controller:liquid;anchors.fill:parent;outputName:window.outputName
                z:(Config.options?.osk?.keepOnTop ?? false) ? 10000 : defaultStackZ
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
                controller:liquid;anchors.fill:parent;outputName:window.outputName
                edge:window.positionEdge(identity,"bottom")
                open:window.wallpaperLauncherTargetOpen && !DesktopEditStage.wallpaperStageEnabled
                edgeInsets:window.bodyInsets(edge,along,span)
                readonly property real contentWidth:Math.min(1080,window.width*.92)
                readonly property real contentHeight:Math.min(Math.max(176,(contentItem.item?.desiredDockHeight ?? 176)+padding*2),window.height*.66)
                span:Geometry.horizontal(edge) ? contentWidth : contentHeight
                depth:Geometry.horizontal(edge) ? contentHeight : contentWidth
                along:window.positionAlong(identity,edge,span,(Geometry.horizontal(edge) ? window.width : window.height)/2-span/2)
                minimumSpan:Math.min(span,420);minimumDepth:Math.min(depth,120)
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
                identity: "clipboard"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready && GlobalStates.clipboardOpen
                    && (Config.options?.enabledPanels ?? []).includes("abyssClipboard")
                    && GlobalStates.resolveOutputName(GlobalStates.abyssClipboardTargetOutput,[]) === window.outputName
                edgeInsets: window.bodyInsets(edge,along,span)
                readonly property real contentWidth: 640
                readonly property real contentHeight: window.height*.42
                span: Geometry.horizontal(edge) ? contentWidth : contentHeight
                along: window.positionAlong(identity,edge,span,(Geometry.horizontal(edge) ? window.width : window.height)/2-span/2)
                depth: Geometry.horizontal(edge) ? contentHeight : contentWidth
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
                warmContent: true
                retainAfterFirstOpen: true
                idleUnloadEnabled: !window._keepPanelsWarm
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
                minimumSpan: Math.min(span, GlobalStates.overviewMode === "taskview"
                    ? 520 : (Geometry.horizontal(edge) ? Math.max(680, Math.round(window.width * 0.48)) : Math.max(460, Math.round(window.height * 0.56))))
                minimumDepth: Math.min(depth, GlobalStates.overviewMode === "taskview"
                    ? 140 : (Geometry.horizontal(edge) ? Math.max(460, Math.round(window.height * 0.56)) : Math.max(680, Math.round(window.width * 0.48))))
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
                largeSurface: true
                readonly property real contentWidth: GlobalStates.overviewMode === "taskview" ? window.width*.9 : window.width*(Config.options?.dashboard?.widthRatio ?? .72)+40
                readonly property real contentHeight: (contentItem.item?.desiredHeight ?? window.height*.72)+padding*2
                span: Geometry.horizontal(edge) ? contentWidth : contentHeight
                along: window.positionAlong(presentationKind,edge,span,(Geometry.horizontal(edge) ? window.width : window.height)/2-span/2)
                depth: Geometry.horizontal(edge) ? contentHeight : contentWidth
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
                idleUnloadEnabled: !window._keepPanelsWarm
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
                minimumSpan: Math.min(span, Geometry.horizontal(edge)
                    ? Math.max(680, Math.round(window.width * 0.48))
                    : Math.max(460, Math.round(window.height * 0.56)))
                minimumDepth: Math.min(depth, Geometry.horizontal(edge)
                    ? Math.max(460, Math.round(window.height * 0.56))
                    : Math.max(680, Math.round(window.width * 0.48)))
                edgeInsets: window.bodyInsets(edge,along,span)
                readonly property real _dashSpan: Geometry.horizontal(edge)
                    ? Math.round(window.width * (Config.options?.dashboard?.widthRatio ?? 0.72) + 40)
                    : Math.round(window.height * (Config.options?.dashboard?.heightRatio ?? 0.72) + 40)
                readonly property real _dashDepth: Geometry.horizontal(edge)
                    ? Math.round(window.height * (Config.options?.dashboard?.heightRatio ?? 0.72) + 40)
                    : Math.round(window.width * (Config.options?.dashboard?.widthRatio ?? 0.72) + 40)
                span: _dashSpan
                along: window.positionAlong(identity,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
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
                loadingTitle: {
                    const pid = dashboardBody._loadingPageId
                    if (pid === "music") return Translation.tr("Local Music")
                    if (pid === "weeklyPlanner") return Translation.tr("Planner")
                    if (pid === "spacedRepetition") return Translation.tr("Spaced Repetition")
                    if (pid === "exercisesTracker") return Translation.tr("Exercises")
                    return Translation.tr("Dashboard")
                }
                loadingIcon: {
                    const pid = dashboardBody._loadingPageId
                    if (pid === "music") return "music_note"
                    if (pid === "weeklyPlanner") return "calendar_month"
                    if (pid === "spacedRepetition") return "school"
                    if (pid === "exercisesTracker") return "fitness_center"
                    return "dashboard"
                }
                warmContent: true
                retainAfterFirstOpen: true
                idleUnloadEnabled: !window._keepPanelsWarm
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
                minimumSpan: Math.min(span, Geometry.horizontal(edge)
                    ? Math.max(680, Math.round(window.width * 0.48))
                    : Math.max(460, Math.round(window.height * 0.56)))
                minimumDepth: Math.min(depth, Geometry.horizontal(edge)
                    ? Math.max(460, Math.round(window.height * 0.56))
                    : Math.max(680, Math.round(window.width * 0.48)))
                edgeInsets: window.bodyInsets(edge,along,span)
                span: Geometry.horizontal(edge) ? window.width*(Config.options?.dashboard?.widthRatio ?? .72)+40 : window.height*(Config.options?.dashboard?.heightRatio ?? .72)+40
                along: window.positionAlong(identity,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
                depth: Geometry.horizontal(edge) ? window.height*(Config.options?.dashboard?.heightRatio ?? .72)+40 : window.width*(Config.options?.dashboard?.widthRatio ?? .72)+40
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
                warmContent: Boolean(AlisIntergration.nexusEnabled)
                retainAfterFirstOpen: Boolean(AlisIntergration.nexusEnabled)
                idleUnloadEnabled: !window._keepPanelsWarm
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
                    && Boolean(AlisIntergration.nexus?.isOpen)
                    && Boolean(AlisIntergration.nexus?.overlayMode ?? true)
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                minimumSpan: Math.min(span, Geometry.horizontal(edge)
                    ? Math.max(760, Math.round(window.width * 0.52))
                    : Math.max(520, Math.round(window.height * 0.6)))
                minimumDepth: Math.min(depth, Geometry.horizontal(edge)
                    ? Math.max(520, Math.round(window.height * 0.6))
                    : Math.max(760, Math.round(window.width * 0.52)))
                edgeInsets: window.bodyInsets(edge,along,span)
                span: Geometry.horizontal(edge) ? Math.min(1680,Math.max(960,window.width*.9)) : Math.min(1080,Math.max(720,window.height*.9))
                along: window.positionAlong(identity,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
                depth: Geometry.horizontal(edge) ? Math.min(1080,Math.max(720,window.height*.9)) : Math.min(1680,Math.max(960,window.width*.9))
                source: "content/AbyssNexusContent.qml"
                onCloseRequested: if (AlisIntergration.nexus) AlisIntergration.nexus.close()
            }
            AbyssBodyHost {
                id: filesBody
                z: Boolean(AlisIntergration.alisFiles?.portalActive) ? 260 : defaultStackZ
                stableContentSize: true
                showLoadingSurface: true
                syncWrapperLoad: true
                loadingTitle: Translation.tr("Files")
                loadingIcon: "folder_open"
                warmContent: Boolean(AlisIntergration.alisFilesEnabled)
                retainAfterFirstOpen: Boolean(AlisIntergration.alisFilesEnabled)
                idleUnloadEnabled: !window._keepPanelsWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 480000
                monotonicNotificationReveal: true
                identity: "files"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"bottom")
                outputName: window.outputName
                open: window.presented && field.ready
                    && Boolean(AlisIntergration.alisFilesEnabled)
                    && Boolean(AlisIntergration.alisFiles?.isOpen)
                    && Boolean(AlisIntergration.alisFiles?.overlayMode ?? true)
                    && root.largeTargetOutput === window.outputName
                largeSurface: true
                cooperativeShrink: true
                placementIntent: "overlay"
                minimumSpan: Math.min(span, Geometry.horizontal(edge)
                    ? Math.max(760, Math.round(window.width * 0.52))
                    : Math.max(520, Math.round(window.height * 0.6)))
                minimumDepth: Math.min(depth, Geometry.horizontal(edge)
                    ? Math.max(520, Math.round(window.height * 0.6))
                    : Math.max(760, Math.round(window.width * 0.52)))
                edgeInsets: window.bodyInsets(edge,along,span)
                span: Geometry.horizontal(edge) ? Math.min(1680,Math.max(960,window.width*.9)) : Math.min(1080,Math.max(720,window.height*.9))
                along: window.positionAlong(identity,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
                depth: Geometry.horizontal(edge) ? Math.min(1080,Math.max(720,window.height*.9)) : Math.min(1680,Math.max(960,window.width*.9))
                source: "content/AbyssFilesContent.qml"
                onCloseRequested: if (AlisIntergration.alisFiles) AlisIntergration.alisFiles.close()
            }
            AbyssBodyHost {
                id: controls
                stableContentSize: true
                showLoadingSurface: true
                monotonicNotificationReveal: true
                loadingTitle: Translation.tr("Control Panel")
                loadingIcon: "tune"
                retainAfterFirstOpen: true
                idleUnloadEnabled: !window._keepPanelsWarm
                evictOnMemoryPressure: true
                warmIdleUnloadMs: 360000
                identity: "controls"
                controller: liquid
                anchors.fill: parent
                edge: window.positionEdge(identity,"right")
                outputName: window.outputName
                cooperativeShrink: true
                placementIntent: "overlay"
                minimumSpan: Math.min(span, Geometry.horizontal(edge) ? 360 : 480)
                minimumDepth: Math.min(depth, Geometry.horizontal(edge) ? 480 : 360)
                open: window.presented && field.ready && GlobalStates.controlPanelOpen
                    && root.largeTargetOutput === window.outputName && (Config.options?.enabledPanels ?? []).includes("iiControlPanel")
                edgeInsets: window.bodyInsets(edge,along,span)
                span: Geometry.horizontal(edge)
                    ? Math.max(380,window.width*.23)
                    : Math.min(window.height - 100, Math.max(480, (controls.contentItem?.item?.implicitHeight ?? 0) > 0 ? controls.contentItem.item.implicitHeight + 16 : Math.min(780, window.height - 100)))
                along: window.positionAlong(identity,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
                depth: Geometry.horizontal(edge) ? Math.min(950,window.height-100) : Math.max(380,window.width*.23)
                source: "content/AbyssControlContent.qml"
                onCloseRequested: GlobalStates.controlPanelOpen = false
            }
            AbyssBodyHost {
                id: notification
                identity: "notification"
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
                externalProgress: 1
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
                readonly property string position: Config.options?.notifications?.position ?? "topRight"
                readonly property string presentationKind: "notifications"
                edge: window.positionEdge(presentationKind,
                    position.startsWith("bottom") ? "bottom" : "top")
                joinedEdge: window.presentation(presentationKind).joinCorner===true
                    ? ModuleLayout.adjacentEdge({edge:edge,along:along,span:span},window.width,window.height) : ""
                outputName: window.outputName
                open: window.presented && field.ready && (!GlobalStates.notificationCenterOpen
                        && !Notifications.popupInhibited && Notifications.popupList.length > 0
                        && (contentItem.item?.popupLayoutReady ?? false)
                        && (Config.options?.enabledPanels ?? []).includes("abyssNotificationPopup")
                        && Geometry.targets(window.outputName,Config.options?.notifications?.screenList ?? [],Quickshell.screens.map(s => s.name)))
                edgeInsets: window.bodyInsets(edge,along,span)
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
                controller: liquid
                anchors.fill: parent
                edge: "top"
                joinedEdge: "right"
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
                edgeInsets: window.bodyInsets(edge,along,span)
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
                controller: liquid
                anchors.fill: parent
                // IPC/OSD joins the same output-level Pyramid neighborhood as
                // connected popups. The existing availability animation remains
                // its only reveal driver (no extra timer or independent window).
                stackPolicy: "pyramid"
                externalProgress: 1
                readonly property string presentationKind: GlobalStates.abyssOsdKind === "media" ? "mediaOsd" : GlobalStates.abyssOsdKind
                edge: window.positionEdge(presentationKind,root.barEdge)
                joinedEdge: window.presentation(presentationKind).joinCorner===true
                    ? ModuleLayout.adjacentEdge({edge:edge,along:along,span:span},window.width,window.height) : ""
                outputName: window.outputName
                open: (window.presented || window.physicalOsdRequested) && field.ready && (Config.options?.enabledPanels ?? []).includes("abyssOnScreenDisplay")
                    && !((editorLoader.item?.visible ?? false) && (editorLoader.item?.editingPopups ?? false))
                    && (GlobalStates.osdVolumeOpen || GlobalStates.osdBrightnessOpen || GlobalStates.osdMicOpen || GlobalStates.osdMediaOpen || GlobalStates.osdKeyboardLayoutOpen)
                    && Geometry.targets(window.outputName,Config.options?.osd?.screenList ?? [],Quickshell.screens.map(s => s.name))
                edgeInsets: window.physicalOsdResident ? window.physicalInsets : window.bodyInsets(edge,along,span)
                padding: 12
                span: (Geometry.horizontal(edge) ? (contentItem.item?.desiredWidth ?? Appearance.sizes.osdWidth) : (contentItem.item?.desiredHeight ?? 48))+padding*2
                along: Presentation.along(window.presentation(presentationKind),edge,span,window.width,window.height,
                    (Geometry.horizontal(edge) ? window.width : window.height)/2-span/2,
                    window.physicalOsdResident ? window.physicalInsets : window.nativeInsets)
                depth: (Geometry.horizontal(edge) ? (contentItem.item?.desiredHeight ?? 48) : (contentItem.item?.desiredWidth ?? Appearance.sizes.osdWidth))+padding*2
                source: "content/AbyssOsdContent.qml"
                HoverHandler {
                    parent: osd.contentItem
                    enabled: osd.open
                    onHoveredChanged: {
                        if (GlobalStates.abyssOsdKind === "media") {
                            if (hovered) GlobalStates.abyssOsdHoverOutput = window.outputName
                            else if (GlobalStates.abyssOsdHoverOutput === window.outputName) GlobalStates.abyssOsdHoverOutput = ""
                        } else if (hovered && GlobalStates.abyssOsdKind !== "voiceSearch") GlobalStates.osdDismissed()
                    }
                }
            }
            AbyssRecordingBody {
                id: recording
                anchors.fill: parent
                controller: liquid
                outputName: window.outputName
                targetOutput: GlobalStates.primaryScreen?.name === window.outputName
                available: window.presented && field.ready && GlobalStates.deferredPanelsReady
                enabledPanel: (Config.options?.enabledPanels ?? []).includes("iiRecordingOsd")
                edgeInsets: window.bodyInsets(edge,along,span)
            }
            AbyssBodyHost {
                id: utility
                stableContentSize: true
                monotonicNotificationReveal: true
                showLoadingSurface: true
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
                readonly property real fallbackWidth: contentKind === "cheatsheet" ? 1100 : contentKind === "session" ? 550 : 640
                readonly property real fallbackHeight: contentKind === "cheatsheet" ? 750 : contentKind === "session" ? 600 : 700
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
                edgeInsets: window.bodyInsets(edge,along,span)
                span: (Geometry.horizontal(edge) ? (contentItem.item?.desiredWidth ?? fallbackWidth) : (contentItem.item?.desiredHeight ?? fallbackHeight))+padding*2
                along: window.positionAlong(contentKind,edge,span,((Geometry.horizontal(edge) ? window.width : window.height)-span)/2)
                depth: (Geometry.horizontal(edge) ? (contentItem.item?.desiredHeight ?? fallbackHeight) : (contentItem.item?.desiredWidth ?? fallbackWidth))+padding*2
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
                joinedEdge: Presentation.joinedEdge(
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
                edgeInsets: window.physicalPolkitResident ? window.physicalInsets : window.bodyInsets(edge, along, span)
                source: "content/AbyssPolkitContent.qml"
                onCloseRequested: PolkitService.cancel()
            }
            AbyssBodyHost {
                id: dialogBody
                stableContentSize: true
                monotonicNotificationReveal: true
                symmetricSlideMotion: true
                padding: 14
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
            // Control Panel, Wallpaper Launcher, or Clipboard is instantaneous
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
            readonly property bool _keepPanelsWarm: Boolean(Config.options?.performance?.keepPanelsWarm ?? false)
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
                || MemoryPressureService.currentCommittedAnonMb < 650
            readonly property var _warmupQueue: [
                { host: leftPanel, enabled: (Config.options?.enabledPanels ?? []).includes("abyssSidebarLeft") },
                { host: rightPanel, enabled: (Config.options?.enabledPanels ?? []).includes("abyssSidebarRight") },
                { host: dashboardBody, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget && (Config.options?.enabledPanels ?? []).includes("iiDashboard") },
                { host: settings, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget },
                { host: nexusBody, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget && Boolean(AlisIntergration.nexusEnabled) },
                { host: filesBody, enabled: window._keepPanelsWarm && window._heavyWarmupWithinBudget && Boolean(AlisIntergration.alisFilesEnabled) }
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
            // Zero-RSS .qmlc type-cache pre-compilation: compiles heavy panel
            // QML files asynchronously while idle without instantiating any
            // QQuickItem (so !body.ready and zero hidden leases are preserved).
            property var _typeCacheComponents: ({})
            property var _typeCacheAttempted: ({})
            property var _typeCachePendingComp: null
            property string _typeCachePendingUrl: ""
            property int _typeCacheRevision: 0
            property bool _typeCacheEvicted: false
            function _normalizeLocalQmlUrl(pathOrUrl): string {
                const s = String(pathOrUrl ?? "").trim()
                if (s.length === 0)
                    return ""
                return s.startsWith("/") ? ("file://" + s) : s
            }
            readonly property var _typeCacheUrls: {
                void window._typeCacheRevision
                const urls = []
                if ((Config.options?.enabledPanels ?? []).includes("iiDashboard")
                        && !dashboardBody.backgroundPreload && !dashboardBody.ready) {
                    urls.push(String(Qt.resolvedUrl("content/AbyssDashboardContent.qml")))
                    urls.push(String(Qt.resolvedUrl("../dashboard/DashboardContent.qml")))
                    const dashTabUrls = ({
                        dashboard: String(Qt.resolvedUrl("../dashboard/DashboardCanvas.qml")),
                        weeklyPlanner: String(Qt.resolvedUrl("../dashboard/DashboardWeeklyPlanner.qml")),
                        exercisesTracker: (AlisIntergration.exercisesTrackerEnabled && (Config.options?.dashboard?.exercisesTracker?.enable ?? true))
                            ? window._normalizeLocalQmlUrl(AlisIntergration.exercisesTrackerDashboardSource()) : "",
                        spacedRepetition: (AlisIntergration.spacedRepetitionEnabled && (Config.options?.dashboard?.spacedRepetition?.enable ?? true))
                            ? window._normalizeLocalQmlUrl(AlisIntergration.spacedRepetitionDashboardSource()) : "",
                        music: (AlisIntergration.localMusicEnabled && (Config.options?.dashboard?.music?.enable ?? true))
                            ? window._normalizeLocalQmlUrl(AlisIntergration.localMusicDashboardSource()) : ""
                    })
                    const defaultDashTab = String(Config.options?.dashboard?.defaultTabId ?? "dashboard").trim()
                    const tabOrder = [defaultDashTab, "dashboard", "weeklyPlanner", "exercisesTracker", "spacedRepetition", "music"]
                    const pushedTabs = ({})
                    for (let ti = 0; ti < tabOrder.length; ++ti) {
                        const tid = tabOrder[ti]
                        const tUrl = dashTabUrls[tid] ?? ""
                        if (tUrl.length > 0 && !pushedTabs[tUrl]) {
                            pushedTabs[tUrl] = true
                            urls.push(tUrl)
                        }
                    }
                }
                if (!settings.backgroundPreload && !settings.ready) {
                    urls.push(String(Qt.resolvedUrl("content/AbyssSettingsContent.qml")))
                    const settingsIdx = SettingsPageRegistry.safePageIndex(Persistent.states?.settings?.iiPage ?? 0)
                    const settingsComp = String(SettingsPageRegistry.pages?.[settingsIdx]?.component ?? "")
                    if (settingsComp.length > 0)
                        urls.push(window._normalizeLocalQmlUrl(Quickshell.shellPath(settingsComp)))
                }
                if (!aux.backgroundPreload && !aux.ready) {
                    urls.push(String(Qt.resolvedUrl("content/AbyssOverviewContent.qml")))
                    urls.push(String(Qt.resolvedUrl("../overview/OverviewDashboard.qml")))
                }
                if (!utility.backgroundPreload && !utility.ready)
                    urls.push(String(Qt.resolvedUrl("content/AbyssUtilityContent.qml")))
                if (!controls.backgroundPreload && !controls.ready)
                    urls.push(String(Qt.resolvedUrl("content/AbyssControlContent.qml")))
                if (!wallpaperBody.backgroundPreload && !wallpaperBody.ready)
                    urls.push(String(Qt.resolvedUrl("content/AbyssWallpaperContent.qml")))
                if (!clipboardBody.backgroundPreload && !clipboardBody.ready)
                    urls.push(String(Qt.resolvedUrl("content/AbyssClipboardContent.qml")))
                if (!editorLoader.item)
                    urls.push(String(Qt.resolvedUrl("AbyssEdgeEditor.qml")))
                if (AlisIntergration.nexusEnabled
                        && !nexusBody.backgroundPreload && !nexusBody.ready) {
                    const nexusUrl = window._normalizeLocalQmlUrl(AlisIntergration.nexusWorkspaceSource())
                    if (nexusUrl.length > 0)
                        urls.push(nexusUrl)
                }
                if (AlisIntergration.alisFilesEnabled
                        && !filesBody.backgroundPreload && !filesBody.ready) {
                    const filesUrl = window._normalizeLocalQmlUrl(AlisIntergration.alisFilesWorkspaceSource())
                    if (filesUrl.length > 0)
                        urls.push(filesUrl)
                }
                return urls
            }
            readonly property bool _typeCachePending: {
                void window._typeCacheRevision
                if (window._typeCacheEvicted || !window._heavyWarmupWithinBudget)
                    return false
                if (window._typeCachePendingComp !== null)
                    return true
                const urls = window._typeCacheUrls
                for (let i = 0; i < urls.length; ++i) {
                    if (!window._typeCacheAttempted[urls[i]])
                        return true
                }
                return false
            }
            function _finalizePendingTypeCacheComp(): void {
                const comp = window._typeCachePendingComp
                if (!comp)
                    return
                if (comp.status === Component.Loading)
                    return
                window._typeCachePendingComp = null
                window._typeCachePendingUrl = ""
                // Qt's QQmlTypeLoader has already persisted the .qmlc bytecode cache
                // upon reaching Ready; destroy the wrapper instead of pinning all 18
                // compiled QQmlComponent trees in memory indefinitely.
                if (typeof comp.destroy === "function")
                    comp.destroy()
                window._typeCacheRevision++
            }
            function _stepTypeCachePrecompile(): bool {
                if (window._typeCacheEvicted || !window._heavyWarmupWithinBudget)
                    return false
                if (window._typeCachePendingComp !== null) {
                    window._finalizePendingTypeCacheComp()
                    if (window._typeCachePendingComp !== null)
                        return true
                }
                const urls = window._typeCacheUrls
                for (let i = 0; i < urls.length; ++i) {
                    const url = urls[i]
                    if (window._typeCacheAttempted[url])
                        continue
                    window._typeCacheAttempted[url] = true
                    const comp = Qt.createComponent(url, Component.Asynchronous)
                    if (!comp) {
                        window._typeCacheRevision++
                        return true
                    }
                    if (comp.status === Component.Ready) {
                        if (typeof comp.destroy === "function")
                            comp.destroy()
                        window._typeCacheRevision++
                        return true
                    }
                    if (comp.status === Component.Loading) {
                        window._typeCachePendingComp = comp
                        window._typeCachePendingUrl = url
                        comp.statusChanged.connect(() => {
                            if (typeof window !== "undefined" && window && window._typeCachePendingComp === comp)
                                window._finalizePendingTypeCacheComp()
                        })
                        window._typeCacheRevision++
                        return true
                    }
                    if (typeof comp.destroy === "function")
                        comp.destroy()
                    window._typeCacheRevision++
                    return true
                }
                return false
            }
            function _disposeTypeCacheComponents(): void {
                if (window._typeCachePendingComp) {
                    const pending = window._typeCachePendingComp
                    window._typeCachePendingComp = null
                    window._typeCachePendingUrl = ""
                    if (typeof pending.destroy === "function")
                        pending.destroy()
                }
                const cache = window._typeCacheComponents
                window._typeCacheComponents = ({})
                for (const key in cache) {
                    if (cache[key] && typeof cache[key].destroy === "function")
                        cache[key].destroy()
                }
            }
            Timer {
                id: backgroundWarmupTimer
                interval: window._warmupCursor >= window._warmupQueue.length ? 350
                    : (window._keepPanelsWarm && window._warmupCursor >= 2 ? 500
                        : (window._warmupCursor === 0 ? 350
                            : (window._warmupCursor === 1 ? 450 : 1200)))
                repeat: true
                running: (window._warmupSidebarsPending ? window.sidebarWarmupIdle : window.warmupIdle)
                    && (window._warmupCursor < window._warmupQueue.length
                        || window._typeCachePending
                        || (window._keepPanelsWarm && window._heavyWarmupWithinBudget && !window._editStageWarmReady && !window._editStageWarmEvicted))
                onTriggered: {
                    if (!(window._warmupSidebarsPending ? window.sidebarWarmupIdle : window.warmupIdle))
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
                    if (window._typeCachePending) {
                        window._stepTypeCachePrecompile()
                        return
                    }
                    if (window._keepPanelsWarm && !window._editStageWarmEvicted && window._heavyWarmupWithinBudget)
                        window._editStageWarmReady = true
                }
            }
            Item {
                id: stageDesktopWallpaperFallback
                z: -2
                anchors.fill: parent
                visible: window.editStageVisible
                opacity: (window.desktopHasApps || window._stageWsMaskHold) ? 1.0 : 0.0
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled && stageDesktopWallpaperFallback.visible
                        && !window.desktopHasApps && !window._stageWsMaskHold
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                readonly property string targetSource: {
                    if (!visible)
                        return "";
                    if (Wallpapers.internalPreviewActive && Wallpapers.internalPreviewPath.length > 0
                            && (Wallpapers.internalPreviewMonitor.length === 0 || Wallpapers.internalPreviewMonitor === window.outputName)) {
                        const preview = Wallpapers.internalPreviewPath;
                        if (Wallpapers.isVideoFile(preview)) {
                            void Wallpapers.videoFirstFrames;
                            const ff = Wallpapers.getVideoFirstFramePath(preview);
                            if (ff)
                                return (ff.startsWith("file://") ? ff : "file://" + ff) + "?ff=1";
                            Wallpapers.ensureVideoFirstFrame(preview);
                            return "";
                        }
                        const encoded = preview.split("/").map(seg => encodeURIComponent(seg)).join("/");
                        return "file://" + encoded;
                    }
                    return WallpaperListener.wallpaperUrlForScreen(window.screen);
                }
                property int _activeSlot: 0
                property string _displayedSource: ""
                onTargetSourceChanged: {
                    const nextUrl = String(targetSource ?? "");
                    if (!nextUrl || !visible)
                        return;
                    if (_displayedSource === "") {
                        const activeImg = _activeSlot === 0 ? fallbackImg0 : fallbackImg1;
                        activeImg.source = nextUrl;
                        _displayedSource = nextUrl;
                        return;
                    }
                    if (nextUrl === _displayedSource)
                        return;
                    const standbySlot = _activeSlot === 0 ? 1 : 0;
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
                        const activeImg = _activeSlot === 0 ? fallbackImg0 : fallbackImg1;
                        activeImg.source = targetSource;
                        _displayedSource = targetSource;
                    }
                }
                Image {
                    id: fallbackImg0
                    anchors.fill: parent
                    asynchronous: true
                    cache: false
                    smooth: true
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(Math.min(1920, Math.max(1, window.width)), Math.min(1080, Math.max(1, window.height)))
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
                Image {
                    id: fallbackImg1
                    anchors.fill: parent
                    asynchronous: true
                    cache: false
                    smooth: true
                    fillMode: Image.PreserveAspectCrop
                    sourceSize: Qt.size(Math.min(1920, Math.max(1, window.width)), Math.min(1080, Math.max(1, window.height)))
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
                active: (window.editStageMode.length > 0 || window.editStageVisible)
                    && (window.desktopHasApps || window._stageWsTransitioning)
                sourceComponent: Component {
                    AbyssStageActiveWindows {
                        captureScreen: window.screen
                        outputName: window.outputName
                        edgeInsets: window.nativeInsets
                        stageVisible: window.editStageVisible
                        activeSession: window.wallpaperStageEditing
                        allowScreenCapture: window.stageCleanScreenAvailable
                        wsSlideDir: window._stageWsSlideDir
                        wsTransitioning: window._stageWsTransitioning
                    }
                }
            }
            AbyssField {
                id: field
                boundInterior: true
                outputName: window.outputName
                renderScale: window.modelData?.devicePixelRatio ?? 1
                z: -1
                anchors.fill: parent
                visible: window.presented || window.physicalOsdResident || window.physicalPolkitResident || GlobalStates.screenLocked || GlobalStates.abyssColdPerimeterRecreatePending
                opacity: (GlobalStates.abyssColdPerimeterRecreatePending || GlobalStates.screenLocked) ? 0.001 : 1
                edgeInsets: window.paintInsets
                roundZeroCorners: window.presented ? bar.layoutOptions.edgeRoundZeroCorners ?? {} : {}
                cornerWidthInsets: window.configuredInsets
                records: window.presented ? liquid.records : window.physicalPolkitResident ? [polkitBody.record] : window.physicalOsdResident ? [osd.record] : []
                waveTexture: liquid.waves.texture
                waterLink: companionExtension.waterLink
                // Cache the full-output SDF/shadow FBO strictly when perimeter
                // geometry, panel transitions, waves, and Companion rim contact
                // are static (e.g. rotating Companion bubbles in Performance mode).
                layer.enabled: field.ready
                    && field.visible
                    && window.presented
                    && !GlobalStates.screenLocked
                    && !GlobalStates.abyssColdPerimeterRecreatePending
                    && !window.editStageVisible
                    && !window.editorOpen
                    && !window.physicalOsdResident
                    && !window.physicalPolkitResident
                    && (window.barProgress <= 0.001 || window.barProgress >= 0.999)
                    && !bar.motionActive
                    && liquid.surfacesSettled
                    && (!liquid.waves.running || liquid.waves.idleDisturbance)
                    && (!Boolean(liquid.waves.texture?.activeProfile) || liquid.waves.idleDisturbance)
                    && !(companionExtension.waterLink?.running ?? false)
                    && !((companionExtension.waterLink?.neck ?? 0) > 0.001)
            }
            Item {
                id: abyssDesktopStage
                objectName: "abyssDesktopStage"
                width: window.width
                height: window.height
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
                    stageLeftEditDock,
                    stageRightEditDock,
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
                card: window.editCard
                warmBackdrop: window.editStageVisible || (window._keepPanelsWarm && window._editStageWarmReady)
            }
            Item {
                id: stageLeftEditDock
                objectName: "abyssStageLeftEditDock"
                z: 505
                visible: window.editStageVisible
                    && window.editCard.leftDockWidth > 0
                    && window.editCard.leftDockHeight > 0
                    && window.editCard.leftProgress > 0.001
                x: window.editCard.leftDockX
                y: window.editCard.leftDockY
                width: window.editCard.leftDockWidth
                height: window.editCard.leftDockHeight
                clip: true
                layer.enabled: window.editStageProgress > 0.001 && window.editStageProgress < 0.999

                Item {
                    id: stageLeftAbyssDockContainer
                    objectName: "stageLeftAbyssDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "abyss" && stageLeftEditDock.visible
                }
                Item {
                    id: stageLeftDashboardDockContainer
                    objectName: "stageLeftDashboardDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "dashboard" && stageLeftEditDock.visible
                }
            }
            Item {
                id: stageRightEditDock
                objectName: "abyssStageRightEditDock"
                z: 505
                visible: window.editStageVisible
                    && window.editCard.rightDockWidth > 0
                    && window.editCard.rightDockHeight > 0
                    && window.editCard.rightProgress > 0.001
                x: window.editCard.rightDockX
                y: window.editCard.rightDockY
                width: window.editCard.rightDockWidth
                height: window.editCard.rightDockHeight
                clip: true
                layer.enabled: window.editStageProgress > 0.001 && window.editStageProgress < 0.999

                Item {
                    id: stageRightAbyssDockContainer
                    objectName: "stageRightAbyssDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "abyss" && stageRightEditDock.visible
                }
                Item {
                    id: stageRightDashboardDockContainer
                    objectName: "stageRightDashboardDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "dashboard" && stageRightEditDock.visible
                }
                Item {
                    id: stageRightWidgetManagerContainer
                    objectName: "stageRightWidgetManagerHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "widgets" && stageRightEditDock.visible
                    Binding {
                        target: window.externalWidgetEditor
                        property: "abyssRightHost"
                        value: stageRightWidgetManagerContainer
                        when: window.externalWidgetEditor !== null && DesktopEditStage.hosted(window.outputName)
                        restoreMode: Binding.RestoreBindingOrValue
                    }
                }
            }
            property bool _stageWallpaperOpenedOnce: false
            Timer {
                id: editStageWarmDormantTimer
                interval: 900000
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
                interval: window._keepPanelsWarm ? 900000 : 240000
                repeat: false
                running: window._stageWallpaperOpenedOnce && !window.wallpaperStageEditing
                onTriggered: {
                    window._stageWallpaperOpenedOnce = false
                    MemoryPressureService.requestIdleGc()
                }
            }
            Connections {
                target: MemoryPressureService
                function onPressureExceeded(): void {
                    let evicted = false
                    if (!window._typeCacheEvicted)
                        window._typeCacheEvicted = true
                    if (Object.keys(window._typeCacheComponents).length > 0 || window._typeCachePendingComp !== null) {
                        window._disposeTypeCacheComponents()
                        evicted = true
                    }
                    if (window._stageWallpaperOpenedOnce && !window.wallpaperStageEditing) {
                        window._stageWallpaperOpenedOnce = false
                        evicted = true
                    }
                    if (window._editStageWarmReady && !window.editStageVisible) {
                        window._editStageWarmEvicted = true
                        window._editStageWarmReady = false
                        evicted = true
                    }
                    if (!window.editorOpen && !window._editorRetainedForClose && editorLoader.active) {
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
                visible: window.editStageVisible
                x: window.editCard.dockX
                y: window.editCard.dockY
                width: window.editCard.dockWidth
                height: window.editCard.dockHeight
                clip: true
                layer.enabled: window.editStageProgress > 0.001 && window.editStageProgress < 0.999

                Item {
                    id: stageAbyssDockContainer
                    objectName: "stageAbyssDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "abyss" && window.editStageVisible
                }
                Item {
                    id: stageWidgetDockContainer
                    objectName: "stageWidgetDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "widgets" && window.editStageVisible
                    QtObject {
                        id: stageWidgetDockAdapter
                        readonly property real padding: 4
                        readonly property Item contentParent: stageWidgetDockContainer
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
                        when: window.externalWidgetEditor !== null && DesktopEditStage.hosted(window.outputName)
                        restoreMode: Binding.RestoreBindingOrValue
                    }
                }
                Item {
                    id: stageDashboardDockContainer
                    objectName: "stageDashboardDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "dashboard" && window.editStageVisible
                }
                Item {
                    id: stageSettingsDockContainer
                    objectName: "stageSettingsDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "settings" && window.editStageVisible
                }
                Item {
                    id: stageWallpaperDockContainer
                    objectName: "stageWallpaperDockHost"
                    anchors.fill: parent
                    visible: window.displayEditStageMode === "wallpaper" && window.editStageVisible
                    Widgets.AlisLoadingScreen {
                        objectName: "stageWallpaperLoadingScreen"
                        anchors.fill: parent
                        z: 20
                        loading: stageWallpaperDockContainer.visible && stageWallpaperLoader.status !== Loader.Ready
                        title: Translation.tr("Wallpaper")
                        icon: "wallpaper"
                        fillSurface: false
                    }
                    Loader {
                        id: stageWallpaperLoader
                        anchors.fill: parent
                        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && status !== Loader.Ready
                        active: DesktopEditStage.wallpaperStageEnabled
                            && GlobalStates.deferredPanelsReady
                            && (window._stageWallpaperOpenedOnce
                                || ((window.wallpaperStageEditing || (window.displayEditStageMode === "wallpaper" && window.editStageVisible))
                                    && (window.editStageProgress >= 0.10 || !AbyssStyle.motionEnabled || Quickshell.env("QT_QUICK_BACKEND") === "software")))
                        source: "content/AbyssWallpaperContent.qml"
                        onLoaded: {
                            window._stageWallpaperOpenedOnce = true
                            if (item) {
                                item.embedded = true
                                item.outputName = Qt.binding(() => window.outputName)
                                item.closeRequested.connect(() => { GlobalStates.wallpaperLauncherOpen = false })
                                Qt.callLater(window.ensureEscapeFocus)
                            }
                        }
                    }
                }
            }
        }
    }
    component Reservation: PanelWindow {
        id: reservation
        required property var modelData
        required property string edge
        readonly property bool horizontal: Geometry.horizontal(edge)
        readonly property bool mapped: Config.ready && !GlobalStates.screenLocked
            && !GlobalStates.abyssColdPerimeterRecreatePending
            && !GameMode.hasFullscreenOnOutput(modelData?.name ?? "")
        readonly property bool persistentDock: (Config.options?.enabledPanels ?? []).includes("abyssDock")
            && (Config.options?.dock?.enable ?? true) && (Config.options?.dock?.pinnedOnStartup ?? false)
            && !(Config.options?.dock?.hoverToReveal ?? false) && !GlobalStates.widgetEditMode
            && Geometry.targets(modelData?.name ?? "",Config.options?.dock?.screenList ?? [],Quickshell.screens.map(s => s.name))
        readonly property string dockEdge: ["top","bottom","left","right"].includes(Config.options?.dock?.position) ? Config.options.dock.position : "bottom"
        readonly property real thickness: root.outputInsets(modelData?.name ?? "",true)[edge]
            + (persistentDock && edge === dockEdge ? AbyssStyle.dockThickness : 0)
        screen: modelData
        visible: mapped && thickness > 0
        color: "transparent"
        exclusiveZone: mapped ? thickness : 0
        implicitWidth: horizontal ? 1 : thickness
        implicitHeight: horizontal ? thickness : 1
        WlrLayershell.namespace: "alis:abyss-reservation-" + edge
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        anchors {
            top: edge !== "bottom"
            bottom: edge !== "top"
            left: edge !== "right"
            right: edge !== "left"
        }
        mask: Region {}
    }
    Variants { model: Quickshell.screens; Reservation { edge: "top" } }
    Variants { model: Quickshell.screens; Reservation { edge: "bottom" } }
    Variants { model: Quickshell.screens; Reservation { edge: "left" } }
    Variants { model: Quickshell.screens; Reservation { edge: "right" } }
}
