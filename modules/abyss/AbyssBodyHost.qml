import QtQuick
import QtQuick.Window
import QtQml.Models
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks
import "looks/AbyssGeometry.js" as Geometry
import "looks/AbyssPyramidMotion.js" as PyramidMotion
import "looks/AbyssWave.js" as Wave
import "looks/AbyssPlacementMemo.js" as PlacementMemo

// This host never paints a panel. Its geometry record is consumed by the one
// output field. Hover popups may include their drawn connection to the Edge;
// other bodies retain only the clipped content rectangle as their input region.
Item {
    id: root
    required property string edge
    property string joinedEdge: ""
    readonly property string attachedEdge: edge
    property string outputName: ""
    property string identity: ""
    property var controller: null
    readonly property var liquidController: controller
    readonly property var hostWindow: QsWindow.window ?? Window.window
    // Presentation-only semantic metadata for vacancy borrowing.
    property string vacancyRole: ""
    property bool vacancyExpandHorizontal: root.vacancyRole.length > 0 && !root.floatingPopup
    property bool vacancyExpandVertical: root.vacancyRole.length > 0 && !root.floatingPopup
    property bool vacancyHovered: root.vacancyRole.length > 0
        && vacancyBodyHover.hovered
    property int vacancyHoverOrder: 0
    property Item embeddedItem: null
    property bool includeEdgeConnection: false
    property bool floatingPopup: false
    property rect connectionSourceRect: Qt.rect(0,0,0,0)
    property bool animatePresentation: true
    // Notification Center already supplies a monotonic revealProgress from
    // StyledPopup. Suppress this host's second availability tween for that
    // explicitly opted-in surface, without changing loading/readiness gates.
    property bool singleExternalReveal: false
    readonly property bool effectiveSingleExternalReveal:
        root.singleExternalReveal || (root.floatingPopup && root.externalProgress >= 0)
    readonly property real floatingFadeOpacity: Math.max(0, Math.min(1, root.progress))
    readonly property bool floatingLiquidEnvSupported: root.floatingPopup
        && Appearance.animationsEnabled
        && AbyssStyle.motionEnabled
        && Appearance.effectsEnabled
        && AbyssStyle.quality !== "performance"
        && !Boolean(Appearance.gameModeMinimal)
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool floatingLiquidSupported: root.floatingLiquidEnvSupported
        && Boolean(floatingLiquidLoader.item?.shaderReady)
    readonly property real floatingLiquidLinearProgress: {
        const c = Math.max(0, Math.min(1, root.progress))
        if (c <= 0)
            return 0
        if (c >= 1)
            return 1
        return c < 0.5
            ? Math.pow(c * 0.25, 1.0 / 3.0)
            : 1.0 - Math.pow((1.0 - c) * 0.25, 1.0 / 3.0)
    }
    readonly property bool floatingLiquidActive: root.floatingLiquidSupported
        && root.ready
        && !root.loadingPresentationActive
        && contentFrame.visible
        && contentFrame.width > 0 && contentFrame.height > 0
        && root.floatingCardRect.width > 0 && root.floatingCardRect.height > 0
        && root.floatingLiquidLinearProgress > 0.005
        && root.floatingLiquidLinearProgress < 0.995
    readonly property real _settledShadowMix: root.floatingLiquidActive
        ? Math.max(0, Math.min(1, (root.floatingLiquidLinearProgress - 0.89) / 0.105))
        : 1.0
    // Transient notifications do not need the generic spring/settle tail:
    // one monotonic pass has fewer animation frames and avoids the visible
    // change of direction at the end of a small notification banner.
    property bool monotonicNotificationReveal: false
    // Symmetric InOutCubic slide easing (open, close, and placement reflow)
    // matching AbyssGenericPopupPresenter and stacked-inward sidebar shifts so
    // co-animating bodies (e.g. dialogBody alongside rightPanel) never overlap.
    property bool symmetricSlideMotion: false
    property bool stableContentSize: false
    // Some owners need content-owned hold-open state even while visually closed.
    // Keep those contents resident so open never depends on a Loader whose
    // activation itself depends on open.
    property bool residentContent: false
    // Large canvases get a short reuse window, never a permanent residency.
    // Warm content is hidden and has no input after the final closing pixel.
    property bool warmContent: false
    property bool warmHeld: false
    // Lazy until first open, then retained hidden/idle across close and suspend/resume
    // so heavy workspaces (e.g. Nexus) reopen instantaneously without cold-boot cost.
    property bool retainAfterFirstOpen: false
    property bool openedOnce: false
    // Idle-gated staggered warmup after startup: activates the Loader with
    // asynchronous: true while closed so the first open never stutters.
    property bool backgroundPreload: false
    property bool idleUnloadEnabled: false
    property int idleUnloadMs: 240000
    // Optional bounded dormancy eviction & memory-pressure reclamation for heavy
    // surfaces even when keepPanelsWarm is enabled.
    property bool evictOnMemoryPressure: false
    property int warmIdleUnloadMs: 0
    property bool _idleEvicted: false
    onRetainAfterFirstOpenChanged: if (!retainAfterFirstOpen) openedOnce = false
    onIdleUnloadEnabledChanged: {
        if (!idleUnloadEnabled && warmIdleUnloadMs <= 0) {
            _idleEvicted = false
            idleUnloadTimer.stop()
        }
    }
    onWarmContentChanged: if (!warmContent) { warmExpiry.stop(); warmHeld=false }
    onVisualResidentChanged: {
        if (visualResident) {
            _idleEvicted = false
            idleUnloadTimer.stop()
            warmExpiry.stop()
            // Latch openedOnce only after content is already loaded so a cold
            // showLoadingSurface open never bypasses _coldOpenSlideReady on frame 0.
            if (retainAfterFirstOpen && content.status === Loader.Ready)
                openedOnce = true
        } else {
            if (!semanticOpen && !open) activationOrder = 0
            if (warmHeld && !retainAfterFirstOpen && !backgroundPreload) warmExpiry.restart()
        }
    }
    Timer {
        id: idleUnloadTimer
        interval: root.idleUnloadEnabled ? root.idleUnloadMs : Math.max(60000, root.warmIdleUnloadMs)
        repeat: false
        running: (root.idleUnloadEnabled || root.warmIdleUnloadMs > 0) && !root.visualResident && !root.residentContent && content.active
        onTriggered: {
            root._idleEvicted = true
            root.backgroundPreload = false
            root.openedOnce = false
            MemoryPressureService.requestIdleGc()
        }
    }
    Connections {
        target: MemoryPressureService
        function onPressureExceeded(): void {
            if ((root.idleUnloadEnabled || root.evictOnMemoryPressure) && !root.visualResident && !root.residentContent && content.active) {
                root._idleEvicted = true
                root.backgroundPreload = false
                root.openedOnce = false
                MemoryPressureService.requestIdleGc()
            }
        }
    }
    Timer {
        id: warmExpiry
        interval: 1200
        onTriggered: root.warmHeld=false
    }
    // Allocator changes (another popup/body entering, leaving, or reflowing)
    // should travel to their new tier instead of snapping the shared field to a
    // larger silhouette in one frame. Editor/Dock geometry stays immediate.
    property bool animatePlacementChanges:
        identity !== "dock" && identity !== "edgeEditor" && identity !== "editorPreview"
    property bool largeSurface: false
    // Content may place a compact control surface above or below itself.
    // Top/bottom-attached bodies move inward; side-attached bodies move along
    // their physical Edge. Both leave widget canvas dimensions unchanged when
    // room permits.
    readonly property bool _editingReserveActive:
        (contentItem.item?.editMode ?? false) || (contentItem.item?.tabNamingActive ?? false)
    readonly property real minimumInward: !_editingReserveActive ? 0
        : edge === "top" ? Math.max(0, Number(contentItem.item?.topControlReserve ?? 0))
        : edge === "bottom" ? Math.max(0, Number(contentItem.item?.bottomControlReserve ?? 0))
        : 0
    readonly property real oppositeClearance: !_editingReserveActive ? 0
        : edge === "top" ? Math.max(0, Number(contentItem.item?.bottomControlReserve ?? 0))
        : edge === "bottom" ? Math.max(0, Number(contentItem.item?.topControlReserve ?? 0))
        : 0
    readonly property real requestedAlong: !Geometry.horizontal(edge) && _editingReserveActive
        ? (Number(contentItem.item?.topControlReserve ?? 0) > 0
            ? Math.max(along, Number(contentItem.item?.topControlReserve ?? 0))
            : (Number(contentItem.item?.bottomControlReserve ?? 0) > 0
                ? Math.min(along, Math.max(Math.max(0, (edgeInsets?.top ?? 0) - padding),
                    height - (edgeInsets?.bottom ?? 0) - Number(contentItem.item?.bottomControlReserve ?? 0) - span))
                : along))
        : along
    // Keep Dock/icon geometry fixed, but let panel content reflow before any
    // lower-priority body is evicted. These are panel dimensions including
    // padding; hosts may raise them for feature-specific readability.
    // Dock is a physical-edge affordance. If another higher-priority surface
    // makes that edge slot unavailable, retract it instead of turning it into
    // a floating inner-tier panel.
    property bool placementCanStackInward: identity !== "dock"
    property bool placementCanResize: identity !== "dock"
    property bool placementCanShiftLaterally:
        identity !== "dock" && identity !== "edgeEditor" && identity !== "editorPreview"
    property bool placementCanShiftPerpendicular: false
    property real maxLateralShift: placementCanShiftLaterally
        ? Math.min(240, Math.max(120, span * 0.6)) : 0
    property bool cooperativeShrink: false
    property bool cooperativePeer: false
    property string placementIntent: "hover"
    readonly property int intentWeight: placementIntent === "modal" || placementIntent === "overlay" ? 2
        : placementIntent === "explicit" ? 1
        : placementIntent === "passive" ? -1 : 0
    property real minimumSpan: Math.min(span, placementCanResize
        ? (largeSurface ? 520 : 220) : span)
    property real minimumDepth: Math.min(depth, placementCanResize
        ? (largeSurface ? 360 : 120) : depth)
    readonly property real waveInfluence: Wave.bodyStrength(Config.options?.abyss?.waves)
    readonly property real mass: Math.max(1,span*depth/90000)
    property bool initialized: false
    property bool open: false
    // Pyramid v2 keeps semantic/input ownership separate from visual residency.
    // Non-popup bodies leave this undefined and retain the original open contract.
    property var semanticOpenOverride: undefined
    readonly property bool semanticOpen:
        semanticOpenOverride === undefined
            ? root.open : Boolean(semanticOpenOverride)
    readonly property bool visualResident:
        root.open || root.progress > 0.001
    readonly property bool acceptsInput:
        root.semanticOpen && root.placementVisible
    // Presentation policy only. The allocator remains a deterministic resting
    // layout producer; animation state is owned outside AbyssBodyPlacement.
    property string stackPolicy: ""
    // Visual origin for nearby Pyramid popups across all Screen-Edge modules,
    // without entering their area-sorted allocator group unless stackPolicy === "pyramid".
    property bool pyramidAnchor: identity !== "edgeEditor" && identity !== "editorPreview" && identity !== "widgetEditor"
    // Pyramid grouping follows the allocator's normal content-clearance scale.
    // Same-Edge popup intervals that overlap or come within this many logical
    // pixels participate in one visual neighborhood.
    property real stackProximity: 24
    property int activationOrder: 0
    property real placementOrderOverride: -1
    property bool preserveAspect: false
    readonly property bool contentFocused: contentFrame.activeFocus
    property real placementPriority: identity === "dialog" ? 4
        : ["dashboard","utility","edgeEditor","settings","nexus","files","controls","clipboard","wallpaper"].includes(identity) ? 3
        : ["leftPanel","rightPanel"].includes(identity) ? 2
        : identity === "dock" ? -1 : 0
    property var placementPriorityResolver: null
    readonly property var placementMemo: ({})
    readonly property var placement: PlacementMemo.stable(placementMemo,
        controller?.bodyPlacements?.[identity] ?? null)
    readonly property bool placementVisible: placement?.visible !== false
    readonly property bool hasVisiblePlacement:
        placement !== null && placementVisible
    // A temporarily evicted or closing body retracts using its last valid
    // geometry, keeps its loaded feature/draft, and can reopen in place when
    // space returns.
    property var retainedPlacement: null
    readonly property bool _hoverExitFreeze: {
        const entry = root.controller?._fifoHoverState?.[root.identity]
        return Boolean(entry && entry.autoClosable
            && (!entry.hovered || entry.pendingClose || entry.closing))
    }
    readonly property bool _closingFreezeDesired: !root.semanticOpen && (root.progress > 0.001 || root.floatingLiquidActive)
    readonly property bool _hoverFreezeDesired: root.semanticOpen && root._hoverExitFreeze
    readonly property bool _stackedClosePeerFreeze: root.semanticOpen
        && root._hoverExitFreeze
        && Boolean(root.controller?.hasStackedClosePeerAbove?.(root.identity))
    property var _frozenPlacementSnapshot: null
    readonly property bool placementFrozenForExit: _frozenPlacementSnapshot !== null
    function _syncFreezeSnapshot(): void {
        if (_closingFreezeDesired) {
            if (_frozenPlacementSnapshot === null && retainedPlacement !== null)
                _frozenPlacementSnapshot = retainedPlacement
            return
        }
        if (_hoverFreezeDesired) {
            if (_frozenPlacementSnapshot === null && retainedPlacement !== null) {
                _frozenPlacementSnapshot = retainedPlacement
            } else if (_frozenPlacementSnapshot !== null && placement && placement.visible !== false
                    && Number(placement.inward ?? 0) > Number(_frozenPlacementSnapshot.inward ?? 0) + 0.5) {
                retainedPlacement = placement
                _frozenPlacementSnapshot = placement
            }
            return
        }
        if (_frozenPlacementSnapshot !== null)
            _frozenPlacementSnapshot = null
        if (placement && placement.visible !== false)
            retainedPlacement = placement
        else if (!placement && progress <= 0.001)
            retainedPlacement = null
    }
    onRetainedPlacementChanged: {
        if (retainedPlacement === null && _frozenPlacementSnapshot !== null)
            _frozenPlacementSnapshot = null
    }
    on_ClosingFreezeDesiredChanged: root._syncFreezeSnapshot()
    on_HoverFreezeDesiredChanged: root._syncFreezeSnapshot()
    on_StackedClosePeerFreezeChanged: root._syncFreezeSnapshot()
    readonly property var layoutPlacement: placementFrozenForExit
        ? _frozenPlacementSnapshot
        : (hasVisiblePlacement
            ? placement
            : ((placement !== null || progress > 0.001)
                ? (retainedPlacement ?? placement) : placement))
    readonly property var effectivePlacement: placementFrozenForExit
        ? _frozenPlacementSnapshot
        : (hasVisiblePlacement
            ? placement : (progress > 0.001 ? retainedPlacement : placement))
    readonly property var pyramidCoordinator:
        root.controller?.pyramidCoordinator ?? null
    // When a non-pyramid screen-edge module is pushed inward behind an outer
    // peer (effectivePlacement.inward > 0.5), collapse it cleanly into its
    // outer peer's boundary instead of jumping behind it to the screen edge.
    // Reads effectivePlacement (never coordinatedPlacement/stackedInward) to
    // keep pyramidMotionEnabled acyclic.
    readonly property bool _sidebarStackedInward:
        root.pyramidAnchor
        && (root.effectivePlacement?.inward ?? 0) > 0.5
    readonly property bool pyramidMotionEnabled:
        !root.floatingPopup
        && ((root.stackPolicy === "pyramid" && root.externalProgress >= 0)
            || root._sidebarStackedInward
            || root.pyramidClosing
            || root.pyramidReopening)
        && root.pyramidCoordinator !== null
    property bool pyramidClosing: false
    property bool pyramidReopening: false
    property var pyramidOriginRecord: null
    property var pyramidLatchedFullRecord: null
    // Last semantic-open resting state is the close snapshot authority. A QML
    // binding turn may remove the live allocator entry before the semantic
    // change handler runs, so close animation must never depend on that race.
    property var pyramidLastPlacement: null
    property var pyramidLastFullRecord: null
    readonly property var coordinatedPlacement:
        root.pyramidMotionEnabled
            ? root.pyramidCoordinator.targetFor(
                root.identity,root.effectivePlacement)
            : root.effectivePlacement
    // Keep allocator truth discrete, but interpolate its visible geometry. The
    // first placement snaps into place; later peer-induced tier/size changes
    // slide/reflow from the current frame and naturally reverse mid-flight.
    readonly property bool placementMotionReady: retainedPlacement !== null
    property real visualPlacementAlong: Number.isFinite(Number(coordinatedPlacement?.along))
        ? Number(coordinatedPlacement.along) : requestedAlong
    property real visualPlacementSpan: Number.isFinite(Number(coordinatedPlacement?.span))
        ? Number(coordinatedPlacement.span) : span
    property real visualPlacementDepth: Number.isFinite(Number(coordinatedPlacement?.depth))
        ? Number(coordinatedPlacement.depth) : depth
    property real visualPlacementInward: Number.isFinite(Number(coordinatedPlacement?.inward))
        ? Number(coordinatedPlacement.inward) : 0
    readonly property var visualPlacement: coordinatedPlacement
        ? Object.assign({},coordinatedPlacement,{
            along:visualPlacementAlong,
            span:visualPlacementSpan,
            depth:visualPlacementDepth,
            inward:visualPlacementInward
        }) : null
    readonly property real _effectiveInward: Math.max(
        Number(root.coordinatedPlacement?.inward ?? 0),
        Number(root.visualPlacement?.inward ?? 0))
    readonly property bool stackedInward: _effectiveInward > 0.5
    readonly property real defaultStackZ: root.stackedInward
        ? Math.max(0.001, 0.9 - Math.min(0.89, root._effectiveInward / 4000.0))
        : 1
    z: defaultStackZ
    readonly property bool presented: open && placementVisible
    property real along: 0
    property real span: 380
    property real depth: 320
    property real padding: AbyssStyle.contentPadding
    property var edgeInsets: ({left:8,top:8,right:8,bottom:8})
    readonly property var _edgeInsetsMemo: ({})
    readonly property var _stableEdgeInsets: PlacementMemo.stable(_edgeInsetsMemo, edgeInsets)
    property var obstacles: []
    property string source: ""
    property string contentKind: ""
    // Opt-in immediate popup reveal with AlisLoadingScreen while heavy async
    // content is still incubating (Dashboard, Settings, Nexus, etc.).
    property bool showLoadingSurface: false
    // Load lightweight wrapper hosts (e.g. AbyssFilesContent / AbyssNexusContent)
    // synchronously once _coldOpenSlideReady flips so their inner async
    // workspaceLoader starts on the same frame without a 2-stage incubation hop.
    property bool syncWrapperLoad: false
    property string loadingTitle: ""
    property string loadingIcon: "waves"
    readonly property bool loadingPresentationActive: root.showLoadingSurface
        && root.presented && GlobalStates.deferredPanelsReady && !root.ready
    // External presenters such as StyledPopup own their own reveal fraction.
    // Keep that motion independent from allocator availability: otherwise the
    // host's Behavior would re-animate every incoming reveal frame.
    property real externalProgress: -1
    // Loading is driven by semantic open below. Wait for its content before
    // starting reveal unless showLoadingSurface opts into an immediate loading
    // screen presentation while async incubation completes.
    property real availabilityProgress: presented && (ready || (showLoadingSurface && GlobalStates.deferredPanelsReady)) ? 1 : 0
    property real progress: (externalProgress >= 0
        ? Math.max(0,Math.min(1,externalProgress)) : 1) * availabilityProgress
    readonly property var requestedRecord: Geometry.panel(width,height,_stableEdgeInsets,edge,requestedAlong,span,depth,1,padding,[],largeSurface)
    // Resting geometry is still produced by AbyssGeometry from allocator output.
    // Pyramid motion only snapshots/interpolates this already-resolved record.
    readonly property var pyramidRestingRecord: Geometry.placedPanel(
        width,height,_stableEdgeInsets,edge,requestedAlong,span,depth,1,padding,
        visualPlacement ? null : (!controller ? obstacles : null),
        largeSurface,visualPlacement)
    readonly property bool pyramidPresentationActive:
        root.pyramidMotionEnabled
        && (root.semanticOpen || root.pyramidClosing
            || root.pyramidReopening || root.progress > 0.001)
    // Entry animation is armed from the allocator's final target, not from
    // visualPlacement while its peer-reflow Behavior may still be in flight.
    // This closes the one-event-loop race where reveal could start from the
    // physical Edge before the lower popup origin had been resolved.
    readonly property var pyramidAllocatorPlacement:
        root.semanticOpen && root.placement?.visible !== false
            ? root.placement : null
    readonly property var pyramidAllocatorRecord:
        root.pyramidAllocatorPlacement
            ? Geometry.placedPanel(width,height,_stableEdgeInsets,edge,requestedAlong,span,
                depth,1,padding,null,largeSurface,
                root.pyramidAllocatorPlacement)
            : null
    readonly property var pyramidFullRecord:
        (root.pyramidClosing || root.pyramidReopening)
                && root.pyramidLatchedFullRecord
            ? root.pyramidLatchedFullRecord
            : (!root.semanticOpen && root.pyramidLastFullRecord
                ? root.pyramidLastFullRecord : root.pyramidRestingRecord)
    readonly property var _effectivePyramidOrigin: {
        if (root.pyramidClosing && root.pyramidCoordinator)
            return root.pyramidCoordinator.liveOriginFor(root.identity, root.pyramidOriginRecord)
                ?? root.pyramidOriginRecord
        if (root.contentKind === "dockAppMenu" && root.semanticOpen
                && !root.pyramidClosing && !root.pyramidReopening
                && root.pyramidOriginRecord && root.pyramidRestingRecord) {
            const aligned = PyramidMotion.cloneRecord(root.pyramidOriginRecord)
            const rest = root.pyramidRestingRecord
            if (root.edge === "top" || root.edge === "bottom") {
                aligned.surface.x = rest.surface.x
                aligned.surface.width = rest.surface.width
                aligned.content.x = rest.content.x
                aligned.content.width = rest.content.width
            } else {
                aligned.surface.y = rest.surface.y
                aligned.surface.height = rest.surface.height
                aligned.content.y = rest.content.y
                aligned.content.height = rest.content.height
            }
            aligned.along = rest.along
            aligned.span = rest.span
            return aligned
        }
        if (!root.pyramidOriginRecord && root.semanticOpen
                && !root.pyramidClosing && !root.pyramidReopening
                && root.pyramidCoordinator && root.pyramidAllocatorPlacement
                && root.pyramidAllocatorRecord) {
            return root.pyramidCoordinator.entryOrigin(
                root.identity, participant.placementRequest,
                root.pyramidAllocatorPlacement, root.pyramidAllocatorRecord)
        }
        return root.pyramidOriginRecord
    }
    readonly property var rawPresentationRecord:
        root.pyramidPresentationActive && root.pyramidFullRecord
            ? PyramidMotion.interpolateRecord(
                root._effectivePyramidOrigin
                    ?? PyramidMotion.collapsedRecord(
                        root.pyramidFullRecord,null),
                root.pyramidFullRecord,root.progress)
            : Geometry.placedPanel(width,height,_stableEdgeInsets,edge,requestedAlong,span,
                depth,root.floatingPopup ? 1 : progress,padding,
                visualPlacement ? null : (!controller ? obstacles : null),
                largeSurface,visualPlacement)
    readonly property var effectiveJoinedEdges: {
        if (root.floatingPopup)
            return []
        const out = joinedEdge.length > 0 ? [joinedEdge] : []
        if (root.visualPlacement?.vacancyBorrowed !== true)
            return out
        const dir = String(root.visualPlacement?.vacancyDirection ?? "")
        const h = Geometry.horizontal(root.edge)
        const dirs = dir === "both"
            ? (h ? ["left", "right"] : ["top", "bottom"])
            : (["top", "bottom", "left", "right"].includes(dir)
                && Geometry.horizontal(dir) !== h ? [dir] : [])
        if (dirs.length === 0)
            return out
        const surf = root.rawPresentationRecord?.surface
        if (!surf || surf.width <= 0 || surf.height <= 0)
            return out
        const insets = root._stableEdgeInsets
        for (let i = 0; i < dirs.length; ++i) {
            const d = dirs[i]
            if (out.indexOf(d) >= 0)
                continue
            const gap = d === "left" ? surf.x - (insets?.left ?? 0)
                : d === "right" ? root.width - (insets?.right ?? 0) - surf.x - surf.width
                : d === "top" ? surf.y - (insets?.top ?? 0)
                : root.height - (insets?.bottom ?? 0) - surf.y - surf.height
            if (gap <= root.padding + 12)
                out.push(d)
        }
        return out
    }
    readonly property string effectiveJoinedEdge: effectiveJoinedEdges.length > 0 ? effectiveJoinedEdges[0] : ""
    readonly property var record: {
        const edges = effectiveJoinedEdges
        let rec = rawPresentationRecord
        const applied = []
        for (let i = 0; i < edges.length; ++i) {
            const next = Geometry.joinCorner(rec, edges[i], width, height, _stableEdgeInsets)
            if (next !== rec && next.joinedEdge)
                applied.push(String(next.joinedEdge))
            rec = next
        }
        if (applied.length > 0 || root.floatingPopup) {
            const extra = {}
            if (applied.length > 0) {
                extra.joinedEdge = applied[0]
                extra.joinedEdges = applied
            }
            if (root.floatingPopup)
                extra.floating = true
            rec = Object.assign({}, rec, extra)
        }
        return rec
    }
    readonly property rect floatingCardRect: {
        const c = (!root.placementVisible ? root.targetRecord?.content : root.record?.content) ?? null
        if (!c || c.width <= 0 || c.height <= 0)
            return Qt.rect(0, 0, 0, 0)
        const pad = Math.max(0, root.padding)
        const x0 = Geometry.clamp(c.x - pad, 0, root.width)
        const y0 = Geometry.clamp(c.y - pad, 0, root.height)
        const x1 = Geometry.clamp(c.x + c.width + pad, x0, root.width)
        const y1 = Geometry.clamp(c.y + c.height + pad, y0, root.height)
        return Qt.rect(x0, y0, x1 - x0, y1 - y0)
    }
    // A requested join can be rejected when the popup is too far away.
    // Input follows only the weld actually present in the painted record.
    readonly property string appliedJoinedEdge: record.joinedEdge ?? ""
    readonly property var targetRecord: Geometry.placedPanel(width,height,_stableEdgeInsets,edge,requestedAlong,span,depth,1,padding,
        layoutPlacement ? null : (!controller ? obstacles : null),
        largeSurface,layoutPlacement)
    readonly property Item contentItem: content
    readonly property bool _rawContentReady: embeddedItem !== null
        || (content.status === Loader.Ready && (content.item?.contentReady ?? true))
    property bool _coldRevealSettled: false
    property int _coldSettleGen: 0
    function _syncColdRevealSettle(): void {
        const gen = ++root._coldSettleGen
        if (!root._rawContentReady) {
            root._coldRevealSettled = false
            return
        }
        if (root.embeddedItem !== null || !root.largeSurface
                || !AbyssStyle.motionEnabled || root.showLoadingSurface || root._coldRevealSettled) {
            root._coldRevealSettled = true
            return
        }
        Qt.callLater(() => {
            if (gen === root._coldSettleGen && root._rawContentReady)
                root._coldRevealSettled = true
        })
    }
    on_RawContentReadyChanged: root._syncColdRevealSettle()
    readonly property bool ready: root._rawContentReady && root._coldRevealSettled
    readonly property Item contentParent: contentCanvas
    readonly property Item hoverParent: root.includeEdgeConnection ? inputFrame : contentCanvas
    // Placement clearance includes module depth; the painted field's actual
    // seam stays at the physical Edge. Keep the bridge between both interactive.
    readonly property var connectionInsets: root.controller?.edgeInsets ?? root._stableEdgeInsets
    readonly property rect inputBounds: {
        if (!root.acceptsInput || !(root.ready || root.loadingPresentationActive)) return Qt.rect(0,0,0,0)
        if (root.floatingPopup)
            return root.floatingCardRect
        const c=(root.largeSurface && !root.includeEdgeConnection && root.semanticOpen)
            ? root.targetRecord.content
            : root.record.content
        const contentRect=Qt.rect(c.x,c.y,c.width,c.height)
        if (!root.includeEdgeConnection) return contentRect
        const region=Geometry.popupInput(contentRect,root.width,root.height,
            root.connectionInsets,root.edge,root.appliedJoinedEdge.length > 0
                ? root.record.surface : root.rawPresentationRecord.surface,
            Math.max(root.coordinatedPlacement?.inward ?? 0,
                root.visualPlacement?.inward ?? 0))
        return Qt.rect(region.x,region.y,region.width,region.height)
    }
    readonly property rect sourceBridge: {
        if (!root.includeEdgeConnection || !root.acceptsInput || !(root.ready || root.loadingPresentationActive))
            return Qt.rect(0,0,0,0)
        const r = root.floatingPopup
            ? Geometry.floatingPopupSourceBridge(root.connectionSourceRect,root.inputBounds,root.width,root.height,root.edge)
            : Geometry.popupSourceBridge(root.connectionSourceRect,root.inputBounds,
                root.width,root.height,root.connectionInsets,root.edge)
        return Qt.rect(r.x,r.y,r.width,r.height)
    }
    readonly property rect hoverBounds: {
        const body=root.inputBounds,bridge=root.sourceBridge
        if (bridge.width<=0 || bridge.height<=0) return body
        const x=Math.min(body.x,bridge.x),y=Math.min(body.y,bridge.y)
        return Qt.rect(x,y,Math.max(body.x+body.width,bridge.x+bridge.width)-x,
            Math.max(body.y+body.height,bridge.y+bridge.height)-y)
    }
    readonly property var connectionRects: {
        if (root.floatingPopup || !root.includeEdgeConnection
                || root.inputBounds.width <= 0 || root.inputBounds.height <= 0) return []
        const joined=root.appliedJoinedEdge.length > 0
        const shape=joined ? root.record : root.rawPresentationRecord
        const primary=Geometry.popupShouldersSnapshot(root.width,root.height,root.connectionInsets,root.edge,
            shape,AbyssStyle.perimeterRadius,
            AbyssStyle.connectionDepth,AbyssStyle.neckRadius,
            root.controller?.roundZeroCorners,root.controller?.cornerWidthInsets)
        if (!joined) return primary
        let out = primary
        const welded = root.record?.joinedEdges ?? (root.appliedJoinedEdge.length > 0 ? [root.appliedJoinedEdge] : [])
        for (let i = 0; i < welded.length; ++i) {
            if (!welded[i]) continue
            out = out.concat(Geometry.popupShouldersSnapshot(root.width,root.height,
                root.connectionInsets,welded[i],shape,AbyssStyle.perimeterRadius,
                AbyssStyle.connectionDepth,AbyssStyle.neckRadius,
                root.controller?.roundZeroCorners,root.controller?.cornerWidthInsets))
        }
        return out
    }
    property var connectionRegions: []
    // Instantiator creates/removes a synchronous cohort. Publish its complete
    // native region list once, before returning to input dispatch, rather than
    // rebuilding the composite mask after each individual shoulder strip.
    readonly property var connectionRegionState: ({objects: []})
    function publishConnectionRegions(): void {
        const objects=root.connectionRegionState.objects
        if(objects.length!==root.connectionRects.length)return
        for(let i=0;i<objects.length;i++)if(!objects[i])return
        root.connectionRegions=objects.slice()
    }
    readonly property Region nativeInputRegion: Region {
        Region {
            x: Math.floor(root.inputBounds.x); y: Math.floor(root.inputBounds.y)
            width: root.inputBounds.width > 0
                ? Math.ceil(root.inputBounds.x+root.inputBounds.width)-x : 0
            height: root.inputBounds.height > 0
                ? Math.ceil(root.inputBounds.y+root.inputBounds.height)-y : 0
        }
        Region { regions: root.connectionRegions }
        Region {
            x: Math.floor(root.sourceBridge.x); y: Math.floor(root.sourceBridge.y)
            width: root.sourceBridge.width>0 ? Math.ceil(root.sourceBridge.x+root.sourceBridge.width)-x : 0
            height: root.sourceBridge.height>0 ? Math.ceil(root.sourceBridge.y+root.sourceBridge.height)-y : 0
        }
    }
    Instantiator {
        // Reuse Region identities while the strip count is stable; unload on close.
        model: root.connectionRects.length
        delegate: Region {
            required property int index
            readonly property var rect: root.connectionRects[index] ?? null
            x: rect?.x ?? 0; y: rect?.y ?? 0
            width: rect?.width ?? 0; height: rect?.height ?? 0
        }
        onObjectAdded: (index,object) => {
            root.connectionRegionState.objects[index]=object
            root.publishConnectionRegions()
        }
        onObjectRemoved: (index,object) => {
            const objects=root.connectionRegionState.objects
            const at=objects.indexOf(object)
            if(at>=0)objects.splice(at,1)
            root.publishConnectionRegions()
        }
    }
    signal closeRequested()
    function _buildPlacementRequest(): var {
        const effectiveOrder = root.placementOrderOverride >= 0
            ? root.placementOrderOverride : root.activationOrder
        if (!root.semanticOpen || (root.controller?.nextPresentationOrder && effectiveOrder <= 0))
            return null
        const resolvedPriority = typeof root.placementPriorityResolver === "function"
            ? Number(root.placementPriorityResolver())
            : root.placementPriority
        const effectivePriority = Number.isFinite(resolvedPriority)
            ? resolvedPriority : root.placementPriority
        return {
            id:root.identity,open:root.semanticOpen,order:effectiveOrder,
            priority:effectivePriority,intentWeight:root.intentWeight,padding:root.padding,
            minSpan:root.minimumSpan,minDepth:root.minimumDepth,
            allowInward:root.placementCanStackInward,
            allowLateralShift:root.placementCanShiftLaterally,
            allowPerpendicularShift:root.placementCanShiftPerpendicular,
            maxLateralShift:root.maxLateralShift,
            cooperativeShrink:root.cooperativeShrink,
            cooperativePeer:root.cooperativePeer,
            intent:root.placementIntent,
            minimumInward:root.minimumInward,
            oppositeClearance:root.oppositeClearance,
            stackPolicy:root.stackPolicy,
            pyramidAnchor:root.pyramidAnchor,
            stackProximity:root.stackProximity,
            preserveAspect:root.preserveAspect,
            edgeInsets:root._stableEdgeInsets,
            record:root.requestedRecord
        }
    }
    AbyssParticipant {
        id: participant
        identity: root.identity
        controller: root.controller
        geometry: root.progress > 0.001
            && (root.visualResident || root.semanticOpen
                || root.pyramidClosing || root.pyramidReopening)
            ? root.record : null
        restingRecord: (root.visualResident || root.semanticOpen
            || root.pyramidClosing || root.pyramidReopening
            || root.identity === "dock")
            ? root.pyramidRestingRecord : null
        visualPlacement: root.visualPlacement
        surfaceSettled: root.presented && root.ready && Math.abs(root.progress-1) < .001
            && !root.pyramidClosing && !root.pyramidReopening
            && Math.abs(root.visualPlacementAlong-(root.coordinatedPlacement?.along ?? root.requestedAlong))<.1
            && Math.abs(root.visualPlacementSpan-(root.coordinatedPlacement?.span ?? root.span))<.1
            && Math.abs(root.visualPlacementDepth-(root.coordinatedPlacement?.depth ?? root.depth))<.1
            && Math.abs(root.visualPlacementInward-(root.coordinatedPlacement?.inward ?? 0))<.1
        vacancyRole: root.vacancyRole
        vacancyExpandHorizontal: root.vacancyExpandHorizontal
        vacancyExpandVertical: root.vacancyExpandVertical
        vacancyHovered: root.vacancyHovered
        vacancyHoverOrder: root.vacancyHoverOrder
        placementRequest: root._buildPlacementRequest()
        requestBuilder: root._buildPlacementRequest
        inputBounds: root.inputBounds
        nativeInputRegion: root.includeEdgeConnection ? root.nativeInputRegion : null
        mass: root.mass
    }
    function react(opening): void {
        if (root.floatingPopup)
            return
        if (controller) controller.impulse(edge,along+span/2,span,(opening ? 0.85 : -0.65)*waveInfluence,mass,opening ? "open" : "close")
    }
    function markOpened(forceNewOrder = false): void {
        if (!semanticOpen) {
            if (!open && !visualResident)
                activationOrder = 0
            return
        }
        if (controller?.nextPresentationOrder && (forceNewOrder || activationOrder <= 0))
            activationOrder = controller.nextPresentationOrder()
    }
    function promoteInteractionOrder(fromHover = false): void {
        if (!root.semanticOpen || !root.presented || !root.ready)
            return
        if (fromHover && !participant.surfaceSettled)
            return
        if (root.controller?.nextPresentationOrder
                && root.activationOrder < root.controller.presentationOrder)
            root.activationOrder = root.controller.nextPresentationOrder()
    }
    function refreshVacancyInteraction(): void {
        if (!root.vacancyHovered || root.vacancyRole.length === 0) {
            root.vacancyHoverOrder = 0
            return
        }
        if (root.controller?.nextVacancyInteractionOrder)
            root.vacancyHoverOrder = root.controller.nextVacancyInteractionOrder()
    }
    function resetPyramidMotion(): void {
        root.pyramidCoordinator?.resetIdentity(root.identity)
        root.pyramidClosing=false
        root.pyramidReopening=false
        root.pyramidOriginRecord=null
        root.pyramidLatchedFullRecord=null
        root.pyramidLastPlacement=null
        root.pyramidLastFullRecord=null
    }
    function capturePyramidRestingState(): void {
        if (!root.pyramidMotionEnabled || !root.semanticOpen
                || root.pyramidClosing || root.pyramidReopening
                || !root.visualPlacement || !root.pyramidRestingRecord)
            return
        root.pyramidLastPlacement=
            PyramidMotion.clonePlacement(root.visualPlacement)
        root.pyramidLastFullRecord=
            PyramidMotion.cloneRecord(root.pyramidRestingRecord)
    }
    function resetPresentationOwner(): void {
        // Stable hosts may be reused by a different semantic popup owner.
        // Clear the previous allocator snapshot while the old owner is hidden so
        // the next owner snaps to its own tangent anchor before reveal starts.
        root._frozenPlacementSnapshot=null
        root.retainedPlacement=null
        root.resetPyramidMotion()
    }
    function syncPyramidEntryOrigin(): void {
        if (!root.pyramidMotionEnabled || !root.semanticOpen
                || root.pyramidClosing || root.pyramidReopening
                || !root.pyramidAllocatorPlacement
                || !root.pyramidAllocatorRecord)
            return
        // Once reveal has actually started, the origin is part of that visual
        // transaction. Peer reflow may change the final resting placement, but
        // rewriting the origin mid-flight would create a visible discontinuity.
        if (root.pyramidOriginRecord && root.progress > 0.001)
            return
        const origin=root.pyramidCoordinator?.entryOrigin(
            root.identity,participant.placementRequest,
            root.pyramidAllocatorPlacement,root.pyramidAllocatorRecord)
        if (origin)
            root.pyramidOriginRecord=origin
    }
    function _releaseDockAppMenuReopenIfRetargeted(): void {
        if (root.contentKind !== "dockAppMenu" || !root.semanticOpen || !root.pyramidReopening)
            return
        const latched = root.pyramidLatchedFullRecord
        if (latched
                && Math.abs(Number(latched.along ?? 0) - Number(root.requestedAlong ?? 0)) <= 1.0
                && Math.abs(Number(latched.span ?? 0) - Number(root.span ?? 0)) <= 1.0
                && Math.abs(Number(latched.depth ?? 0) - Number(root.depth ?? 0)) <= 1.0)
            return
        root.pyramidCoordinator?.cancelClose(root.identity)
        root.pyramidReopening = false
        root.pyramidLatchedFullRecord = null
        root.capturePyramidRestingState()
    }
    function syncPyramidSemanticState(): void {
        if (!root.pyramidMotionEnabled)
            return
        if (root.semanticOpen) {
            if (root.pyramidClosing) {
                // Reopen is a phase reversal of this exact visual transaction.
                // Keep this popup's O/F snapshots until progress returns to 1.
                // Surviving peers independently follow live allocator targets.
                root.pyramidCoordinator?.beginReopen(root.identity)
                root.pyramidClosing=false
                root.pyramidReopening=true
                root._releaseDockAppMenuReopenIfRetargeted()
                root.finishPyramidReopenIfDone()
                return
            }
            root.syncPyramidEntryOrigin()
            return
        }
        if (root.pyramidReopening) {
            // A second close during reversal flips phase only. The same O/F
            // snapshots remain authoritative, so no visible path can jump.
            root.pyramidCoordinator?.resumeClose(root.identity)
            root.pyramidReopening=false
            root.pyramidClosing=true
            root.finishPyramidCloseIfDone()
            return
        }
        const closingPlacement=root.pyramidLastPlacement
            ?? root.visualPlacement
        const closingRecord=root.pyramidLastFullRecord
            ?? root.pyramidRestingRecord
        if (!closingPlacement || !closingRecord)
            return
        root.pyramidLatchedFullRecord=
            PyramidMotion.cloneRecord(closingRecord)
        const closingRequest=participant.placementRequest
            ?? ({stackProximity:root.stackProximity,record:root.requestedRecord})
        root.pyramidOriginRecord=root.pyramidCoordinator?.beginClose(
            root.identity,closingRequest,
            closingPlacement,root.pyramidLatchedFullRecord)
            ?? PyramidMotion.collapsedRecord(
                root.pyramidLatchedFullRecord,null)
        root.pyramidClosing=true
        // With reduced/disabled motion the owner may already have driven
        // externalProgress to zero before this semantic handler runs. Finish
        // synchronously so the group freeze cannot survive without another
        // progress change to wake it.
        root.finishPyramidCloseIfDone()
    }
    function finishPyramidCloseIfDone(): void {
        if (!root.initialized || !root.pyramidClosing
                || root.semanticOpen || root.progress > 0.001)
            return
        root.pyramidCoordinator?.finishClose(root.identity)
        root.pyramidClosing=false
        root.pyramidLatchedFullRecord=null
        root.pyramidOriginRecord=null
    }
    function finishPyramidReopenIfDone(): void {
        if (!root.initialized || !root.pyramidReopening
                || !root.semanticOpen || root.progress < 0.999)
            return
        root.pyramidCoordinator?.finishReopen(root.identity)
        root.pyramidReopening=false
        root.pyramidLatchedFullRecord=null
        root.pyramidOriginRecord=null
        root.capturePyramidRestingState()
    }
    onPlacementChanged: {
        if (!placementFrozenForExit) {
            if (placement && placement.visible !== false)
                retainedPlacement = placement
            else if (!placement && progress <= 0.001)
                retainedPlacement = null
        }
        root._syncFreezeSnapshot()
        if (initialized && semanticOpen && pyramidMotionEnabled
                && !pyramidClosing && !pyramidReopening) {
            root.capturePyramidRestingState()
            root.syncPyramidEntryOrigin()
        }
    }
    onPyramidAllocatorRecordChanged: if (initialized
            && semanticOpen && !pyramidClosing && !pyramidReopening)
        root.syncPyramidEntryOrigin()
    onPyramidRestingRecordChanged: if (initialized)
        root.capturePyramidRestingState()
    onPyramidMotionEnabledChanged: if (initialized) {
        if (!pyramidMotionEnabled) {
            root.resetPyramidMotion()
            return
        }
        if (semanticOpen && !pyramidClosing && !pyramidReopening) {
            root.capturePyramidRestingState()
            root.syncPyramidEntryOrigin()
        }
    }
    onVisualPlacementChanged: if (initialized)
        root.capturePyramidRestingState()
    onRequestedAlongChanged: if (initialized)
        root._releaseDockAppMenuReopenIfRetargeted()
    onSpanChanged: if (initialized)
        root._releaseDockAppMenuReopenIfRetargeted()
    onDepthChanged: if (initialized)
        root._releaseDockAppMenuReopenIfRetargeted()
    onSemanticOpenChanged: if (initialized) {
        markOpened(false)
        root.syncPyramidSemanticState()
    }
    onVacancyHoveredChanged: root.refreshVacancyInteraction()
    onVacancyRoleChanged: root.refreshVacancyInteraction()
    onInputBoundsChanged: if (includeEdgeConnection) nativeInputRegion.changed()
    onSourceBridgeChanged: if (includeEdgeConnection) nativeInputRegion.changed()
    onConnectionRegionsChanged: if (includeEdgeConnection) nativeInputRegion.changed()
    onProgressChanged: {
        root._syncFreezeSnapshot()
        if (!placement && progress <= 0.001 && retainedPlacement !== null)
            retainedPlacement = null
        root.finishPyramidCloseIfDone()
        root.finishPyramidReopenIfDone()
        if (!root.semanticOpen && root.progress <= 0.015 && root.controller?._onClosingSurfaceSettled)
            root.controller._onClosingSurfaceSettled(root.identity)
    }
    onOpenChanged: if (initialized) { markOpened();react(open) }
    onEmbeddedItemChanged: if (initialized) markOpened(false)
    onContentKindChanged: if (initialized) markOpened(false)
    onControllerChanged: if (initialized) {
        root.resetPyramidMotion()
        markOpened(true)
        root.refreshVacancyInteraction()
    }
    Component.onCompleted: {
        initialized = true
        root._syncColdRevealSettle()
        markOpened()
        root.refreshVacancyInteraction()
        if (semanticOpen) {
            root.capturePyramidRestingState()
            root.syncPyramidEntryOrigin()
        }
        if (open) Qt.callLater(() => { if (root.open) root.react(true) })
    }
    onAcceptsInputChanged: if (typeof root.QsWindow?.window?.ensureEscapeFocus === "function")
        Qt.callLater(root.QsWindow.window.ensureEscapeFocus)
    onReadyChanged: if (typeof root.QsWindow?.window?.ensureEscapeFocus === "function")
        Qt.callLater(root.QsWindow.window.ensureEscapeFocus)
    onLoadingPresentationActiveChanged: if (typeof root.QsWindow?.window?.ensureEscapeFocus === "function")
        Qt.callLater(root.QsWindow.window.ensureEscapeFocus)
    property int escapeKeyCount: 0
    Keys.onEscapePressed: event => {
        root.escapeKeyCount++
        // Escape bubbling out of a Dashboard widget must cancel its editable
        // draft before the generic body host requests a window close. A child
        // can own activeFocus, bypassing the perimeter's outer key handler.
        const dashboard = root.identity === "dashboard" ? content.item : null
        if ((dashboard?.editMode ?? false)
                && typeof dashboard.handleEscape === "function"
                && dashboard.handleEscape()) {
            event.accepted = true
            return
        }
        if (typeof content.item?.handleEscape === "function"
                && content.item.handleEscape()) {
            event.accepted = true
            return
        }
        root.closeRequested()
        event.accepted = true
    }
    Keys.onPressed: event => {
        if (event.key === Qt.Key_Escape && (event.modifiers === Qt.NoModifier || event.modifiers === Qt.KeypadModifier))
            return
        if (typeof content.item?.forwardKeyEvent === "function"
                && content.item.forwardKeyEvent(event)) {
            event.accepted = true
        }
    }
    // Keep pyramid-anchor hosts on InOutCubic across the entire return from
    // inward > 0 to 0 (and let symmetricSlideMotion hosts match on depth/span
    // handoffs) without switching easing mid-animation.
    readonly property bool _synchronizedInwardMotion:
        root.symmetricSlideMotion
        || (root.pyramidAnchor && (root.stackedInward || visualPlacementInwardMotion.running))
    Behavior on visualPlacementAlong {
        enabled: root.animatePlacementChanges && root.placementMotionReady
            && !root.placementFrozenForExit
            && ((!root.animatePresentation && root.externalProgress < 0) || root.progress > 0.001)
            && AbyssStyle.motionEnabled
        NumberAnimation {
            duration: AbyssStyle.motionNormal
            easing.type: (root.pyramidMotionEnabled || root._synchronizedInwardMotion)
                ? Easing.InOutCubic : Easing.OutCubic
        }
    }
    Behavior on visualPlacementSpan {
        enabled: root.animatePlacementChanges && root.placementMotionReady
            && !root.placementFrozenForExit
            && ((!root.animatePresentation && root.externalProgress < 0) || root.progress > 0.001)
            && AbyssStyle.motionEnabled
        NumberAnimation {
            duration: AbyssStyle.motionNormal
            easing.type: (root.pyramidMotionEnabled || root._synchronizedInwardMotion)
                ? Easing.InOutCubic : Easing.OutCubic
        }
    }
    Behavior on visualPlacementDepth {
        enabled: root.animatePlacementChanges && root.placementMotionReady
            && !root.placementFrozenForExit
            && ((!root.animatePresentation && root.externalProgress < 0) || root.progress > 0.001)
            && AbyssStyle.motionEnabled
        NumberAnimation {
            duration: AbyssStyle.motionNormal
            easing.type: (root.pyramidMotionEnabled || root._synchronizedInwardMotion)
                ? Easing.InOutCubic : Easing.OutCubic
        }
    }
    Behavior on visualPlacementInward {
        enabled: root.animatePlacementChanges && root.placementMotionReady
            && !root.placementFrozenForExit
            && ((!root.animatePresentation && root.externalProgress < 0) || root.progress > 0.001)
            && AbyssStyle.motionEnabled
        NumberAnimation {
            id: visualPlacementInwardMotion
            duration: AbyssStyle.motionNormal
            easing.type: (root.pyramidMotionEnabled || root._synchronizedInwardMotion)
                ? Easing.InOutCubic : Easing.OutCubic
        }
    }
    Behavior on availabilityProgress {
        id: availabilityMotion
        enabled: root.animatePresentation && AbyssStyle.motionEnabled
            && !root.effectiveSingleExternalReveal
        SequentialAnimation {
            NumberAnimation {
                to: availabilityMotion.targetValue > 0
                    ? availabilityMotion.targetValue
                        + ((root.monotonicNotificationReveal || root.floatingPopup || root.symmetricSlideMotion) ? 0 : AbyssStyle.motionOvershoot)
                    : 0
                duration: (root.monotonicNotificationReveal || root.floatingPopup || root.symmetricSlideMotion)
                    ? AbyssStyle.motionNormal
                    : Math.round(AbyssStyle.motionNormal
                        *(1+Math.min(0.5,Math.sqrt(root.mass)*0.1)))
                // An accelerating InCubic retract has maximum velocity at its
                // last pixel and then stops abruptly. Only short notification
                // banners and floating popups get a zero-velocity exit; symmetric
                // slide hosts stay locked to InOutCubic on both open and close;
                // every other body keeps its existing easing and duration.
                easing.type: root.symmetricSlideMotion
                    ? Easing.InOutCubic
                    : ((root.monotonicNotificationReveal || root.floatingPopup) && availabilityMotion.targetValue <= 0
                        ? Easing.InOutSine
                        : (availabilityMotion.targetValue > 0 ? Easing.OutCubic : Easing.InCubic))
            }
            NumberAnimation {
                to: availabilityMotion.targetValue
                duration: !(root.monotonicNotificationReveal || root.floatingPopup || root.symmetricSlideMotion)
                    && availabilityMotion.targetValue > 0 && AbyssStyle.motionOvershoot > 0
                    ? Math.round(AbyssStyle.motionSettle
                        *(1+Math.min(0.5,Math.sqrt(root.mass)*0.1))) : 0
                easing.type: Easing.OutCubic
            }
        }
    }
    Item {
        id: inputFrame
        readonly property real shoulderReach: root.connectionRects.length > 0
            ? Math.ceil(Math.max(AbyssStyle.connectionDepth,
                root.rawPresentationRecord.radius ?? AbyssStyle.neckRadius))+1 : 0
        readonly property rect bounds: {
            const body=root.hoverBounds
            if (root.appliedJoinedEdge.length === 0)
                return Qt.rect(body.x-(Geometry.horizontal(root.edge) ? shoulderReach : 0),
                    body.y-(Geometry.horizontal(root.edge) ? 0 : shoulderReach),
                    body.width+(Geometry.horizontal(root.edge) ? 2*shoulderReach : 0),
                    body.height+(Geometry.horizontal(root.edge) ? 0 : 2*shoulderReach))
            let x=body.x,y=body.y,right=x+body.width,bottom=y+body.height
            // A joined popup has shoulders on two perpendicular Edges.
            // Bound their union here; the mask below still tests each strip.
            for (const rect of root.connectionRects) {
                if (rect.width <= 0 || rect.height <= 0) continue
                x=Math.min(x,rect.x);y=Math.min(y,rect.y)
                right=Math.max(right,rect.x+rect.width)
                bottom=Math.max(bottom,rect.y+rect.height)
            }
            return Qt.rect(x,y,right-x,bottom-y)
        }
        x: bounds.x; y: bounds.y
        width: bounds.width; height: bounds.height
        enabled: root.acceptsInput && (root.ready || root.loadingPresentationActive)
        containmentMask: QtObject {
            function contains(point: point): bool {
                const x=point.x+inputFrame.x,y=point.y+inputFrame.y
                if ((root.controller?.sourceInputRegions ?? []).some(
                        rect=>Geometry.rectContains(rect,x,y))) return false
                return Geometry.rectContains(root.inputBounds,x,y)
                    || Geometry.rectContains(root.sourceBridge,x,y)
                    || root.connectionRects.some(rect=>Geometry.rectContains(rect,x,y))
            }
        }
    }
    // Grounded borderless floating card & sibling shadow for popups anchored to detached modules.
    // Positioned explicitly from floatingCardRect so fade-out never jumps when inputFrame collapses.
    StyledRectangularShadow {
        id: floatingCardShadow
        objectName: "abyssFloatingPopupShadow"
        parent: root.includeEdgeConnection ? inputFrame : root
        z: -2
        target: floatingCardBg
        radius: floatingCardBg.radius
        visible: root.floatingPopup
            && root.floatingFadeOpacity > 0.001
            && root._settledShadowMix > 0.001
            && AbyssStyle.surfaceOpacity > 0.02
            && root.floatingCardRect.width > 0 && root.floatingCardRect.height > 0
            && !Boolean(Appearance.gameModeMinimal)
            && Appearance.effectsEnabled
            && AbyssStyle.quality !== "performance"
            && (Config.options?.appearance?.screenEdge?.physicalShadow?.enabled ?? true)
        blur: Math.max(4, Math.min(20, Math.round((Config.options?.appearance?.screenEdge?.physicalShadow?.size ?? 15) * 0.75)))
        spread: 0
        offset: Qt.vector2d(0, 2)
        color: Qt.alpha(
            Appearance.m3colors.m3shadow,
            Math.max(0.18, Math.min(0.65, Number(Config.options?.appearance?.screenEdge?.physicalShadow?.opacity ?? 0.70) * 0.65))
                * root.floatingFadeOpacity
                * root._settledShadowMix
        )
    }

    Rectangle {
        id: floatingCardBg
        objectName: "abyssFloatingPopupSurface"
        parent: root.includeEdgeConnection ? inputFrame : root
        z: -1
        x: root.floatingCardRect.x - (root.includeEdgeConnection ? inputFrame.x : 0)
        y: root.floatingCardRect.y - (root.includeEdgeConnection ? inputFrame.y : 0)
        width: root.floatingCardRect.width
        height: root.floatingCardRect.height
        radius: Math.max(12, Math.min(24, AbyssStyle.perimeterRadius))
        color: AbyssStyle.surface
        border.width: 0
        border.color: "transparent"
        visible: root.floatingPopup
            && !root.floatingLiquidActive
            && root.floatingFadeOpacity > 0.001
            && width > 0 && height > 0
        opacity: root.floatingFadeOpacity
    }

    Loader {
        id: floatingLiquidLoader
        objectName: "abyssFloatingLiquidLoader"
        anchors.fill: parent
        z: 5
        active: root.floatingLiquidEnvSupported
        asynchronous: false
        sourceComponent: Component {
            AbyssFloatingLiquidPopup {
                anchors.fill: parent
                active: root.floatingLiquidActive
                contentItem: contentFrame
                edge: root.edge
                cardRect: root.floatingCardRect
                contentRect: Qt.rect(
                    contentFrame.x + (root.includeEdgeConnection ? inputFrame.x : 0),
                    contentFrame.y + (root.includeEdgeConnection ? inputFrame.y : 0),
                    contentFrame.width,
                    contentFrame.height)
                sourceRect: root.connectionSourceRect
                hostWidth: root.width
                hostHeight: root.height
                progress: root.progress
                closing: !root.semanticOpen
                cardRadius: floatingCardBg.radius
            }
        }
    }

    Item {
        id: contentFrame
        // The body/bridge hover plane must be an ancestor of interactive
        // contents. A sibling behind MouseAreas loses hover when they consume
        // it, incorrectly starting the popup's dismissal timer.
        parent: root.includeEdgeConnection ? inputFrame : root
        x: root.record.content.x-(root.includeEdgeConnection ? inputFrame.x : 0)
        y: root.record.content.y-(root.includeEdgeConnection ? inputFrame.y : 0)
        width: root.pyramidPresentationActive
            ? root.record.content.width
            : (root.placementVisible
                ? root.record.content.width : root.targetRecord.content.width)
        height: root.pyramidPresentationActive
            ? root.record.content.height
            : (root.placementVisible
                ? root.record.content.height : root.targetRecord.content.height)
        clip: true
        visible: (root.visualResident || root.pyramidPresentationActive) && (root.pyramidPresentationActive
            ? (root.semanticOpen || root.progress > 0.001)
            : (root.placementVisible || root.progress > 0.001))
        // Pyramid uses the same pure slide-under principle as StyledPopup:
        // content remains full-size behind a moving clip; it never fades/shrinks.
        // Transient notifications slide under the Edge clip without the
        // separate end-loaded fade (previously ~70ms at default settings).
        readonly property bool blockedByModal: Boolean(root.controller?.modalBodyActive) && root.placementIntent !== "modal"
        opacity: root.floatingPopup
            ? (root.floatingLiquidActive ? 1.0 : root.floatingFadeOpacity)
            : (root.pyramidPresentationActive || root.monotonicNotificationReveal || root.symmetricSlideMotion || root.largeSurface
                ? 1 : Math.min(1,root.progress*1.5))
        layer.enabled: root.floatingPopup
            && !root.floatingLiquidActive
            && !root.loadingPresentationActive
            && root.ready
            && (Quickshell.env("QT_QUICK_BACKEND") !== "software")
            && GraphicsInfo.api !== GraphicsInfo.Software
            && root.floatingFadeOpacity > 0.001 && root.floatingFadeOpacity < 0.999
        layer.smooth: true
        readonly property bool _retainingEmbeddedClose: root.embeddedItem !== null
            && !root.semanticOpen && root.visualResident
        enabled: (root.acceptsInput || contentFrame._retainingEmbeddedClose)
            && !contentFrame.blockedByModal

        // Actual rendered-body hover; source anchors/physical edges never grant
        // vacancy ownership.
        HoverHandler {
            id: vacancyBodyHover
            parent: contentFrame
            enabled: root.vacancyRole.length > 0
                && contentFrame.visible && root.acceptsInput && !contentFrame.blockedByModal
        }

        // Block pointer events during a closing slide of an embedded item
        // without propagating enabled=false dimming onto its controls.
        MouseArea {
            anchors.fill: parent
            z: 999
            visible: contentFrame._retainingEmbeddedClose
            enabled: visible
            acceptedButtons: Qt.AllButtons
            hoverEnabled: true
            onPressed: event => event.accepted = true
        }

        Item {
            id: contentCanvas
            readonly property var fullRect:
                root.pyramidFullRecord?.content ?? root.targetRecord.content
            // Slide content rigidly like a solid drawer instead of a
            // stationary curtain-clip slice when left/top frames retract.
            x: root.floatingPopup ? 0
                : (root.edge === "left" ? (contentFrame.width - contentCanvas.width) : 0)
            y: root.floatingPopup ? 0
                : (root.edge === "top" ? (contentFrame.height - contentCanvas.height) : 0)
            // Reparented dialogs use this canvas directly instead of the
            // Loader. Both paths must keep their final dimensions behind the
            // reveal clip; otherwise the dialog form reflows on every frame.
            width: root.pyramidPresentationActive
                ? fullRect.width : (root.stableContentSize
                    ? root.targetRecord.content.width : contentFrame.width)
            height: root.pyramidPresentationActive
                ? fullRect.height : (root.stableContentSize
                    ? root.targetRecord.content.height : contentFrame.height)
            opacity: root.loadingPresentationActive ? 0 : 1
            Behavior on opacity {
                enabled: root.showLoadingSurface && Appearance.animationsEnabled
                NumberAnimation { duration: 50; easing.type: Easing.OutCubic }
            }
            layer.enabled: root.largeSurface
                && !root.loadingPresentationActive
                && root.ready
                && (Quickshell.env("QT_QUICK_BACKEND") !== "software")
                && GraphicsInfo.api !== GraphicsInfo.Software
                && root.progress > 0.001 && root.progress < 0.999
            layer.smooth: true
        }

        Loader {
            id: bodyLoadingScreen
            property bool _fadingOut: false
            anchors.fill: parent
            z: 40
            asynchronous: false
            active: root.showLoadingSurface && (root.loadingPresentationActive || _fadingOut)
            Timer {
                id: loadingFadeOutTimer
                interval: 60
                repeat: false
                onTriggered: bodyLoadingScreen._fadingOut = false
            }
            Connections {
                target: root
                function onLoadingPresentationActiveChanged(): void {
                    if (!root.showLoadingSurface) {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._fadingOut = false
                        return
                    }
                    if (root.loadingPresentationActive) {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._fadingOut = false
                    } else if (bodyLoadingScreen.item && Appearance.animationsEnabled) {
                        bodyLoadingScreen._fadingOut = true
                        loadingFadeOutTimer.restart()
                    }
                }
            }
            sourceComponent: AlisLoadingScreen {
                objectName: "abyssBodyLoadingScreen"
                anchors.fill: parent
                loading: root.loadingPresentationActive
                title: root.loadingTitle
                icon: root.loadingIcon
                fillSurface: false
                opacity: root.loadingPresentationActive ? 1 : 0
                visible: root.showLoadingSurface && (root.loadingPresentationActive || opacity > 0.001)
                Behavior on opacity {
                    enabled: root.showLoadingSurface && Appearance.animationsEnabled
                    NumberAnimation { duration: 45; easing.type: Easing.OutCubic }
                }
            }
        }
    }
    // On a cold showLoadingSurface open, overlap async incubation smoothly
    // with the reveal slide (early for light/wrapper hosts and Dashboard whose
    // default tab incubates asynchronously) instead of stalling until 60%.
    // Keep _coldOpenSlideReady strictly one-way (latched from progress/visualResident
    // only, never reading content.status/openedOnce/warmHeld) to prevent QML
    // binding loops when content.active activates the Loader.
    readonly property real _coldOpenProgressGate: (!root.largeSurface
            || root.identity === "utility"
            || root.identity === "files"
            || root.identity === "dashboard")
        ? 0.05
        : 0.60
    property bool _coldOpenGateLatched: false
    function _syncColdOpenGate(): void {
        if (!root.visualResident) {
            if (root._coldOpenGateLatched)
                root._coldOpenGateLatched = false
        } else if (!root._coldOpenGateLatched && root.progress >= root._coldOpenProgressGate) {
            root._coldOpenGateLatched = true
        }
    }
    Connections {
        target: root
        function onVisualResidentChanged(): void { root._syncColdOpenGate() }
        function onProgressChanged(): void { root._syncColdOpenGate() }
    }
    readonly property bool _coldOpenSlideReady: !root.showLoadingSurface
        || !root.animatePresentation
        || !AbyssStyle.motionEnabled
        || root.progress >= root._coldOpenProgressGate
        || root._coldOpenGateLatched
        || Quickshell.env("QT_QUICK_BACKEND") === "software"
    Loader {
        id: content
        readonly property var hostParticipant: root
        parent: contentCanvas
        x: 0; y: 0
        // Reveal clips/slides a fixed-size content canvas. Icons, labels and
        // controls retain their dimensions throughout opening/closing/reversal.
        width: root.pyramidPresentationActive
            ? contentCanvas.width
            : (root.stableContentSize
                ? root.targetRecord.content.width : contentFrame.width)
        height: root.pyramidPresentationActive
            ? contentCanvas.height
            : (root.stableContentSize
                ? root.targetRecord.content.height : contentFrame.height)
        // A space-constrained body retains drafts/focus state while hidden. It
        // unloads only after a semantic close and completion of the reveal.
        active: !root.embeddedItem
            && (root.residentContent
                || (root.visualResident && root._coldOpenSlideReady)
                || (!root._idleEvicted && (root.warmHeld || root.backgroundPreload
                    || (root.retainAfterFirstOpen === true && root.openedOnce === true))))
            && GlobalStates.deferredPanelsReady
        source: root.source
        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software")
            && !root.syncWrapperLoad
            && status !== Loader.Ready
            && !root.residentContent
            && (root.backgroundPreload || root.largeSurface || root.showLoadingSurface)
        clip: true
        opacity: 1
        enabled: root.acceptsInput
        onLoaded: {
            if (root.retainAfterFirstOpen && !root._idleEvicted)
                root.openedOnce = true
            root.warmHeld = root.warmContent && root.visualResident
            if (item.participant !== undefined && item.participant !== root) item.participant = root
            if (item.outputName !== undefined) item.outputName = Qt.binding(() => root.outputName)
            if (item.kind !== undefined) item.kind = Qt.binding(() => root.contentKind)
            if (item.edge !== undefined) item.edge = Qt.binding(() => root.edge)
            if (item.closeRequested !== undefined) item.closeRequested.connect(root.closeRequested)
        }
    }
}
