import QtQuick
import QtQuick.Effects
import QtQuick.Window
import QtQml.Models
import Qt5Compat.GraphicalEffects as GE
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
    property var floatingPopupResolver: null
    property string wallpaperUrlOverride: ""
    readonly property bool _floatingHardwareEffectsReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool _floatingBlurPolicyAllowed: root.floatingPopup
        ? AbyssStyle.islandPopupBlurPolicyAllowed
        : AbyssStyle.panelBlurPolicyAllowed
    readonly property real _floatingEffectiveOpacity: AbyssStyle.contentOpacity
    readonly property real _floatingEffectiveBlurRadius: root._floatingBlurPolicyAllowed ? AbyssStyle.contentBlurRadius : 0
    readonly property color _floatingBaseSurfaceColor: (Config.options?.abyss?.content?.opacity ?? -1) < 0
        ? AbyssStyle.surface
        : (root._floatingEffectiveOpacity >= 0.999
            ? AbyssStyle.surfaceDeep
            : Qt.alpha(AbyssStyle.surfaceDeep, root._floatingEffectiveOpacity))
    readonly property string _floatingWallpaperPath: root.wallpaperUrlOverride.length > 0
        ? ""
        : WallpaperListener.wallpaperPathForScreen(root.hostWindow?.screen ?? root.Window.window?.screen ?? null)
    readonly property string _floatingWallpaperUrl: root.wallpaperUrlOverride.length > 0
        ? root.wallpaperUrlOverride
        : WallpaperListener.wallpaperUrlForScreen(root.hostWindow?.screen ?? root.Window.window?.screen ?? null)
    readonly property bool _floatingFrostedAllowed: root._live
        && (root.floatingPopup || root.useFadePresentation)
        && root.floatingFadeOpacity > 0.001
        && root._fadeSurfaceRect.width > 0 && root._fadeSurfaceRect.height > 0
        && Appearance.effectsEnabled
        && root._floatingEffectiveBlurRadius > 0
        && root._floatingEffectiveOpacity > 0.001
        && AbyssStyle.quality !== "performance"
        && !Boolean(Appearance.gameModeMinimal)
        && root._floatingHardwareEffectsReady
        && root._floatingWallpaperUrl.length > 0
    readonly property real _floatingBackdropBlurAmount: Math.max(0.0, Math.min(1.0, root._floatingEffectiveBlurRadius / 24.0))
    readonly property real _floatingBackdropPresenceOpacity: Math.max(0.0, Math.min(1.0, root._floatingEffectiveOpacity / 0.12))
    readonly property bool _floatingFrostedReady: root._floatingFrostedAllowed
        && floatingBlurredWallpaper.status === Image.Ready
    readonly property bool _useSharedLiquidBackdrop: root.wallpaperUrlOverride.length === 0
        && root.controller !== null
        && Boolean(root.controller.sharedFrostedBackdropReady)
        && root.controller.sharedFrostedBackdropTex !== null
        && root.controller.sharedFrostedWallpaperUrl === root._floatingWallpaperUrl
        && Math.abs(Number(root.controller.sharedFrostedBlurAmount ?? -1) - root._floatingBackdropBlurAmount) < 0.001
    // Match AbyssDetachedIslandSurface & AbyssField.frag (~14.5% blurred wallpaper glass wash even at 100% opacity when blur > 0)
    readonly property color _floatingRenderedFillColor: (root._floatingFrostedReady && root._floatingEffectiveOpacity > 0.855)
        ? Qt.alpha(AbyssStyle.surfaceDeep, 0.855)
        : root._floatingBaseSurfaceColor
    readonly property real _floatingSurfacePresence: root._floatingFrostedAllowed
        ? root._floatingBackdropPresenceOpacity
        : Math.max(0, Math.min(1, root._floatingEffectiveOpacity))
    function _isEffectivelyFloating(): bool {
        if (typeof root.floatingPopupResolver === "function")
            return Boolean(root.floatingPopupResolver())
        return root.floatingPopup
    }
    property bool useFloatingSourceBridge: true
    property bool allowFloatingInwardStack: false
    property rect connectionSourceRect: Qt.rect(0,0,0,0)
    property rect connectionPillRect: Qt.rect(0,0,0,0)
    property real connectionPillRadius: 0
    property var incomingLiquidBridges: []
    property int fastCloseDurationMs: 0
    property bool fastCloseActive: false
    property bool animatePresentation: true
    // Notification Center already supplies a monotonic revealProgress from
    // StyledPopup. Suppress this host's second availability tween for that
    // explicitly opted-in surface, without changing loading/readiness gates.
    property bool singleExternalReveal: false
    readonly property bool effectiveSingleExternalReveal:
        root.singleExternalReveal || (root.floatingPopup && root.externalProgress >= 0)
    // Canonical 3-tier Power-Profile Animation Policy:
    // - power-saver: ALL surfaces pure-fade (zero SDF slide / liquid morph / FBO churn)
    // - balanced: large overlays pure-fade; Screen Edge surfaces slide; Island popups liquid morph
    // - performance: keeps every current animation unchanged
    readonly property string _animationProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? String(AbyssRenderPolicy.animationProfile ?? (AbyssRenderPolicy.powerSaver ? "power-saver" : "balanced"))
        : "balanced"
    readonly property bool fadeOnlyProfile: root._animationProfile === "power-saver"
    readonly property bool _largeFadeEligible: root.largeSurface
        && root._animationProfile === "balanced"
        && !root.floatingPopup
        && !root.includeEdgeConnection
        && root.stackPolicy !== "pyramid"
        && root.identity !== "edgeEditor"
        && root.identity !== "editorPreview"
    readonly property bool useFadePresentation: (root.fadeOnlyProfile && root.identity !== "editorPreview") || root._largeFadeEligible
    readonly property bool _islandLiquidAllowed: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? (AbyssRenderPolicy.islandLiquidMorphAllowed !== undefined
            ? Boolean(AbyssRenderPolicy.islandLiquidMorphAllowed)
            : !Boolean(AbyssRenderPolicy.powerSaver))
        : true
    readonly property int _fadeDurationMs: root.fadeOnlyProfile ? 150 : 180
    readonly property real floatingFadeOpacity: Math.max(0, Math.min(1, root.progress))
    property bool suppressLiquidMorph: false
    property bool _liquidSuppressedForCycle: root.suppressLiquidMorph
    readonly property bool _floatingLiquidInFlight: root.floatingLiquidLinearProgress > 0.005
        && root.floatingLiquidLinearProgress < 0.995
    onSuppressLiquidMorphChanged: {
        if (root.suppressLiquidMorph)
            root._liquidSuppressedForCycle = true
        else if (!root._floatingLiquidInFlight)
            root._liquidSuppressedForCycle = false
    }
    on_FloatingLiquidInFlightChanged: {
        if (!root._floatingLiquidInFlight && !root.suppressLiquidMorph)
            root._liquidSuppressedForCycle = false
    }
    readonly property bool floatingLiquidEnvSupported: root.floatingPopup
        && !root.suppressLiquidMorph
        && !root._liquidSuppressedForCycle
        && root._islandLiquidAllowed
        && Appearance.animationsEnabled
        && AbyssStyle.motionEnabled
        && Appearance.effectsEnabled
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
    readonly property real floatingCardRadius: floatingCardBg.radius
    readonly property var floatingLiquidBridgeInfo: {
        if (!root.floatingLiquidActive || root._floatingEffectiveOpacity >= 0.995)
            return null
        const pill = (root.connectionPillRect.width > 0.5 && root.connectionPillRect.height > 0.5)
            ? root.connectionPillRect
            : root.connectionSourceRect
        if (pill.width <= 0.5 || pill.height <= 0.5)
            return null
        const pLin = root.floatingLiquidLinearProgress
        const closing = !root.semanticOpen
        let strength = 0
        if (!closing) {
            const rampIn = Math.max(0, Math.min(1, (pLin - 0.01) / 0.07))
            const fadeOut = 1.0 - Math.max(0, Math.min(1, (pLin - 0.36) / 0.18))
            strength = rampIn * fadeOut
        } else {
            const pClose = 1.0 - pLin
            const rampIn = Math.max(0, Math.min(1, (pClose - 0.28) / 0.18))
            const fadeOut = 1.0 - Math.max(0, Math.min(1, (pClose - 0.84) / 0.12))
            strength = rampIn * fadeOut
        }
        if (strength <= 0.001)
            return null
        const horiz = root.edge === "top" || root.edge === "bottom"
        const s = (root.connectionSourceRect.width > 0.5 && root.connectionSourceRect.height > 0.5)
            ? root.connectionSourceRect : pill
        const rawCx = s.x + s.width * 0.5
        const rawCy = s.y + s.height * 0.5
        const clampedX = Math.max(pill.x, Math.min(pill.x + pill.width, rawCx))
        const clampedY = Math.max(pill.y, Math.min(pill.y + pill.height, rawCy))
        const cardSpan = horiz ? root.floatingCardRect.width : root.floatingCardRect.height
        return {
            active: true,
            sourceIdentity: root.identity,
            edge: root.edge,
            x: clampedX,
            y: clampedY,
            halfWidth: Math.max(48, Math.min(96, cardSpan * 0.34)),
            strength: strength,
            pillX: pill.x,
            pillY: pill.y,
            pillW: pill.width,
            pillH: pill.height
        }
    }
    readonly property real _settledShadowMix: root.floatingLiquidActive
        ? Math.max(0, Math.min(1, (root.floatingLiquidLinearProgress - 0.89) / 0.105))
        : 1.0
    // Transient notifications do not need the generic spring/settle tail:
    // one monotonic pass has fewer animation frames and avoids the visible
    // change of direction at the end of a small notification banner.
    property bool monotonicNotificationReveal: false
    property bool pureSlideReveal: false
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
    function evictNow(): void {
        if (!root._live)
            return
        root._idleEvicted = true
        root.backgroundPreload = false
        root.openedOnce = false
        root.warmHeld = false
        warmExpiry.stop()
        idleUnloadTimer.stop()
        // Never activate/load content or cancel teardown inside evictNow():
        // only enter teardown synchronously when the host is already active and
        // no longer wanted; if still visualResident during a closing slide,
        // on_ContentWantedChanged -> _queueContentSync() will drain teardown as
        // soon as visualResident clears.
        if (!root._contentWanted && root._contentActive)
            root._syncContentActive()
    }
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
            if (retainAfterFirstOpen && content.status === Loader.Ready && !root._contentTeardownPending)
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
        running: (root.idleUnloadEnabled || root.warmIdleUnloadMs > 0) && !root.visualResident && !root.residentContent && root._contentWanted && content.active
        onTriggered: {
            if (!root._live)
                return
            root._idleEvicted = true
            root.backgroundPreload = false
            root.openedOnce = false
            root.warmHeld = false
            warmExpiry.stop()
            MemoryPressureService.requestIdleGc()
        }
    }
    Connections {
        target: MemoryPressureService
        function onPressureExceeded(): void {
            if (!root._live)
                return
            if ((root.idleUnloadEnabled || root.evictOnMemoryPressure)
                    && !root.visualResident && !root.residentContent
                    && (content.active || root._contentWanted)) {
                root._idleEvicted = true
                root.backgroundPreload = false
                root.openedOnce = false
                root.warmHeld = false
                warmExpiry.stop()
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
    property real maxCrossRatio: 0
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
    property bool pyramidAnchor: !floatingPopup && identity !== "edgeEditor" && identity !== "editorPreview" && identity !== "widgetEditor"
    // Pyramid grouping follows the allocator's normal content-clearance scale.
    // Same-Edge popup intervals that overlap or come within this many logical
    // pixels participate in one visual neighborhood.
    property real stackProximity: 24
    property int activationOrder: 0
    property real placementOrderOverride: -1
    property bool preserveAspect: false
    readonly property bool contentFocused: contentFrame.activeFocus
    property real placementPriority: identity === "dialog" ? 4
        : ["dashboard","utility","edgeEditor","settings","nexus","files","spacedRepetition","localMusic","exercisesTracker","planner","clipboard","wallpaper"].includes(identity) ? 3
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
        && !root.useFadePresentation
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
    readonly property real defaultStackZ: {
        const baseZ = root.stackedInward
            ? Math.max(0.001, 0.9 - Math.min(0.89, root._effectiveInward / 4000.0))
            : 1
        if (root.floatingPopup && root.floatingLiquidActive && root.stackedInward && root.connectionPillRadius > 0.5)
            return 1.05
        if (root.floatingPopup && !root.semanticOpen && root.progress > 0.001)
            return Math.max(0.001, baseZ - 0.15)
        return baseZ
    }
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
    property string loadingSkeletonKind: ""
    readonly property int _loadingRevealMs: root.fadeOnlyProfile ? 150 : 180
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
    readonly property string _placementJoinedEdge: (!root._isEffectivelyFloating() && root.joinedEdge.length > 0) ? root.joinedEdge : ""
    readonly property var requestedRecord: Geometry.panel(width,height,_stableEdgeInsets,edge,requestedAlong,span,depth,1,padding,[],largeSurface,_placementJoinedEdge,maxCrossRatio)
    // Resting geometry is still produced by AbyssGeometry from allocator output.
    // Pyramid motion only snapshots/interpolates this already-resolved record.
    readonly property var pyramidRestingRecord: Geometry.placedPanel(
        width,height,_stableEdgeInsets,edge,requestedAlong,span,depth,1,padding,
        visualPlacement ? null : (!controller ? obstacles : null),
        largeSurface,visualPlacement,_placementJoinedEdge,maxCrossRatio)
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
                root.pyramidAllocatorPlacement,_placementJoinedEdge,maxCrossRatio)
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
        let baseOrigin = root.pyramidOriginRecord
        if (!baseOrigin && root.semanticOpen
                && !root.pyramidClosing && !root.pyramidReopening
                && root.pyramidCoordinator && root.pyramidAllocatorPlacement
                && root.pyramidAllocatorRecord) {
            baseOrigin = root.pyramidCoordinator.entryOrigin(
                root.identity, participant.placementRequest,
                root.pyramidAllocatorPlacement, root.pyramidAllocatorRecord)
        }
        if (root.semanticOpen && !root.pyramidClosing && !root.pyramidReopening
                && root.progress < 0.999 && root.pyramidCoordinator
                && root.visualPlacement && root.pyramidFullRecord) {
            return root.pyramidCoordinator.liveEntryOriginFor(
                root.identity, participant.placementRequest,
                root.visualPlacement, root.pyramidFullRecord, baseOrigin)
        }
        return baseOrigin
    }
    readonly property var rawPresentationRecord:
        root.pyramidPresentationActive && root.pyramidFullRecord
            ? PyramidMotion.interpolateRecord(
                root._effectivePyramidOrigin
                    ?? PyramidMotion.collapsedRecord(
                        root.pyramidFullRecord,null),
                root.pyramidFullRecord,root.progress)
            : Geometry.placedPanel(width,height,_stableEdgeInsets,edge,requestedAlong,span,
                depth,(root.floatingPopup || root.useFadePresentation) ? 1 : progress,padding,
                visualPlacement ? null : (!controller ? obstacles : null),
                largeSurface,visualPlacement,_placementJoinedEdge,maxCrossRatio)
    readonly property var effectiveJoinedEdges: {
        void root.floatingPopup
        if (root._isEffectivelyFloating())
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
        void root.floatingPopup
        const edges = effectiveJoinedEdges
        let rec = rawPresentationRecord
        const applied = []
        for (let i = 0; i < edges.length; ++i) {
            const next = Geometry.joinCorner(rec, edges[i], width, height, _stableEdgeInsets)
            if (next !== rec && next.joinedEdge)
                applied.push(String(next.joinedEdge))
            rec = next
        }
        const isFloating = root._isEffectivelyFloating()
        if (applied.length > 0 || isFloating || root.useFadePresentation) {
            const extra = {}
            if (applied.length > 0) {
                extra.joinedEdge = applied[0]
                extra.joinedEdges = applied
            }
            if (isFloating)
                extra.floating = true
            if (root.useFadePresentation && !isFloating)
                extra.fadeSurface = true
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
    readonly property bool _attachedFlushFade: root.useFadePresentation && !root.floatingPopup
    readonly property var _fadeJoinedEdges: {
        if (!root._attachedFlushFade)
            return []
        const welded = root.record?.joinedEdges
        if (Array.isArray(welded) && welded.length > 0)
            return welded
        if (root.appliedJoinedEdge.length > 0)
            return [root.appliedJoinedEdge]
        return []
    }
    readonly property bool _flushTop: root._attachedFlushFade && ((!root.stackedInward && root.edge === "top") || root._fadeJoinedEdges.includes("top"))
    readonly property bool _flushBottom: root._attachedFlushFade && ((!root.stackedInward && root.edge === "bottom") || root._fadeJoinedEdges.includes("bottom"))
    readonly property bool _flushLeft: root._attachedFlushFade && ((!root.stackedInward && root.edge === "left") || root._fadeJoinedEdges.includes("left"))
    readonly property bool _flushRight: root._attachedFlushFade && ((!root.stackedInward && root.edge === "right") || root._fadeJoinedEdges.includes("right"))
    // Own-geometry flush rect (never reads sibling participants -> strictly acyclic).
    readonly property rect _baseFadeRect: {
        const cr = root.floatingCardRect
        if (!root._attachedFlushFade || cr.width <= 0 || cr.height <= 0)
            return cr
        const conn = root.connectionInsets
        // Overlap 1px into opaque Screen Edges to prevent fractional-DPI subpixel seams,
        // while stopping cleanly at the inner Screen Edge boundary when translucent to avoid double-alpha.
        const seamOverlap = AbyssStyle.surfaceOpacity >= 0.995 ? 1 : 0
        let x0 = cr.x
        let y0 = cr.y
        let x1 = cr.x + cr.width
        let y1 = cr.y + cr.height
        if (root._flushLeft) {
            const leftInset = Math.max(0, Number(conn?.left ?? 0))
            x0 = Math.min(x0, leftInset > 0 ? Math.max(0, leftInset - seamOverlap) : 0)
        }
        if (root._flushTop) {
            const topInset = Math.max(0, Number(conn?.top ?? 0))
            y0 = Math.min(y0, topInset > 0 ? Math.max(0, topInset - seamOverlap) : 0)
        }
        if (root._flushRight) {
            const rightInset = Math.max(0, Number(conn?.right ?? 0))
            x1 = Math.max(x1, rightInset > 0 ? Math.min(root.width, root.width - rightInset + seamOverlap) : root.width)
        }
        if (root._flushBottom) {
            const bottomInset = Math.max(0, Number(conn?.bottom ?? 0))
            y1 = Math.max(y1, bottomInset > 0 ? Math.min(root.height, root.height - bottomInset + seamOverlap) : root.height)
        }
        return Qt.rect(x0, y0, Math.max(0, x1 - x0), Math.max(0, y1 - y0))
    }
    readonly property real _fadeBaseRadius: Math.max(12, Math.min(24, AbyssStyle.perimeterRadius))
    readonly property var _connectedFadeLayout: {
        const br = root._baseFadeRect
        const r = root._fadeBaseRadius
        if (!root._attachedFlushFade || br.width <= 0 || br.height <= 0) {
            return {
                rect: br,
                radii: { topLeft: r, topRight: r, bottomLeft: r, bottomRight: r }
            }
        }
        const peers = []
        const parts = root.controller?.participants ?? null
        if (parts) {
            const keys = Object.keys(parts)
            for (let i = 0; i < keys.length; ++i) {
                const k = keys[i]
                if (k === root.identity)
                    continue
                const p = parts[k]
                if (!p)
                    continue
                const g = p.geometry
                if (!g || g.floating === true || String(g.edge ?? "") !== root.edge)
                    continue
                const fb = p.fadeBaseRect
                const peerClosing = !(p.placementRequest?.open === true)
                if (fb && fb.width > 0 && fb.height > 0) {
                    peers.push({ x: fb.x, y: fb.y, width: fb.width, height: fb.height, closing: peerClosing })
                } else if (g.content && g.content.width > 0 && g.content.height > 0) {
                    const pad = Math.max(0, Number(p.placementRequest?.padding ?? root.padding))
                    const px0 = Geometry.clamp(g.content.x - pad, 0, root.width)
                    const py0 = Geometry.clamp(g.content.y - pad, 0, root.height)
                    const px1 = Geometry.clamp(g.content.x + g.content.width + pad, px0, root.width)
                    const py1 = Geometry.clamp(g.content.y + g.content.height + pad, py0, root.height)
                    peers.push({
                        x: px0,
                        y: py0,
                        width: px1 - px0,
                        height: py1 - py0,
                        closing: peerClosing
                    })
                }
            }
        }
        const seamOverlap = AbyssStyle.surfaceOpacity >= 0.995 ? 1 : 0
        const insets = root._stableEdgeInsets ?? ({ left: 0, top: 0, right: 0, bottom: 0 })
        const conn = root.connectionInsets ?? ({ left: 0, top: 0, right: 0, bottom: 0 })
        const horiz = Geometry.horizontal(root.edge)
        const insetDelta = horiz
            ? Math.max(Math.abs((insets.left ?? 0) - (conn.left ?? 0)), Math.abs((insets.right ?? 0) - (conn.right ?? 0)))
            : Math.max(Math.abs((insets.top ?? 0) - (conn.top ?? 0)), Math.abs((insets.bottom ?? 0) - (conn.bottom ?? 0)))
        const extendMargin = Math.max(root.padding + 8, insetDelta + root.padding + 6)
        const contactEdges = Geometry.physicalContactMask(
            root.controller?.cornerWidthInsets ?? conn,
            root.controller?.roundZeroCorners ?? ({})
        )
        return Geometry.connectedFadeSurface(
            { x: br.x, y: br.y, width: br.width, height: br.height },
            root.edge,
            root.stackedInward,
            root._fadeJoinedEdges,
            peers,
            r,
            seamOverlap,
            conn,
            root.width,
            root.height,
            extendMargin,
            AbyssStyle.perimeterRadius,
            contactEdges
        )
    }
    readonly property rect _fadeSurfaceRect: {
        const sr = root._connectedFadeLayout?.rect
        return sr ? Qt.rect(sr.x, sr.y, sr.width, sr.height) : root._baseFadeRect
    }
    readonly property bool _useBackdropLayer: root._live
        && root._attachedFlushFade
        && root.controller?.fadeBackdropParent !== null
        && root.controller?.fadeBackdropParent !== undefined
        && root.z <= 1.05
        && root.placementIntent !== "modal"
        && root.identity !== "dialog"
        && root.identity !== "polkit"
    // A requested join can be rejected when the popup is too far away.
    // Input follows only the weld actually present in the painted record.
    readonly property string appliedJoinedEdge: record.joinedEdge ?? ""
    readonly property var targetRecord: Geometry.placedPanel(width,height,_stableEdgeInsets,edge,requestedAlong,span,depth,1,padding,
        layoutPlacement ? null : (!controller ? obstacles : null),
        largeSurface,layoutPlacement,_placementJoinedEdge,maxCrossRatio)
    readonly property Item contentItem: content
    readonly property bool _rawContentReady: embeddedItem !== null
        || (!root._contentTeardownPending && content.status === Loader.Ready && (content.item?.contentReady ?? true))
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
        if (root.floatingPopup && !root.useFloatingSourceBridge)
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
        if (root.floatingPopup || root.useFadePresentation || !root.includeEdgeConnection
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
    // Pure-fade bodies start at progress === 0 on frame 0; wait until fade
    // begins painting (> 0.001) before claiming a placement slot so peers
    // never jump leaving a 1-frame empty hole. Latched one-way until semantic
    // close completes so eviction (placement.visible -> false) stays acyclic.
    property bool _fadePlacementArmed: false
    function _syncFadePlacementArmed(): void {
        if (!root.semanticOpen) {
            if (root._fadePlacementArmed && root.progress <= 0.001)
                root._fadePlacementArmed = false
            return
        }
        if (!root._fadePlacementArmed && root.progress > 0.001)
            root._fadePlacementArmed = true
    }
    function _buildPlacementRequest(): var {
        const effectiveOrder = root.placementOrderOverride >= 0
            ? root.placementOrderOverride : root.activationOrder
        if (!root.semanticOpen || (root.controller?.nextPresentationOrder && effectiveOrder <= 0))
            return null
        const loadingReady = root.showLoadingSurface && GlobalStates.deferredPanelsReady
        if (root.source.length > 0 && !root.embeddedItem && !root.ready && !loadingReady)
            return null
        if (root.span <= root.padding * 2 + 1 || root.depth <= root.padding * 2 + 1)
            return null
        if (root.useFadePresentation && !loadingReady && !root._fadePlacementArmed)
            return null
        const resolvedPriority = typeof root.placementPriorityResolver === "function"
            ? Number(root.placementPriorityResolver())
            : root.placementPriority
        const effectivePriority = Number.isFinite(resolvedPriority)
            ? resolvedPriority : root.placementPriority
        return {
            id:root.identity,open:root.semanticOpen,order:effectiveOrder,
            priority:effectivePriority,intentWeight:root.intentWeight,padding:root.padding,
            joinedEdge:root._placementJoinedEdge,
            minSpan:root.minimumSpan,minDepth:root.minimumDepth,
            allowInward:root.placementCanStackInward && (!root.floatingPopup || root.allowFloatingInwardStack),
            allowLateralShift:root.placementCanShiftLaterally,
            allowPerpendicularShift:root.placementCanShiftPerpendicular,
            maxLateralShift:root.maxLateralShift,
            cooperativeShrink:root.cooperativeShrink,
            cooperativePeer:root.cooperativePeer,
            intent:root.placementIntent,
            minimumInward:root.minimumInward,
            oppositeClearance:root.oppositeClearance,
            stackPolicy:root.stackPolicy,
            pyramidAnchor:root.pyramidAnchor && !root.floatingPopup,
            floatingPopup:root.floatingPopup,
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
        fadeBaseRect: (root._attachedFlushFade && root.progress > 0.001
            && (root.visualResident || root.semanticOpen)
            && root._baseFadeRect.width > 0 && root._baseFadeRect.height > 0)
            ? root._baseFadeRect
            : Qt.rect(0, 0, 0, 0)
        nativeInputRegion: (root.includeEdgeConnection || root.floatingPopup) ? root.nativeInputRegion : null
        mass: root.mass
    }
    property bool _openedAsFloating: false
    property bool _openWaveEmitted: false
    property string _openWaveEdge: ""
    property real _openWaveAlong: 0
    property real _openWaveSpan: 0
    property real _openWaveMass: 1
    property int _reactWaveGen: 0
    onFloatingPopupChanged: {
        if (root.floatingPopup) {
            root._openedAsFloating = true
            root._openWaveEmitted = false
            root._openWaveEdge = ""
            root._openWaveAlong = 0
            root._openWaveSpan = 0
            root._openWaveMass = 1
            ++root._reactWaveGen
        }
    }
    function react(opening): void {
        const gen = ++root._reactWaveGen
        if (root.useFadePresentation) {
            if (!opening) {
                root._openedAsFloating = false
                root._openWaveEmitted = false
                root._openWaveEdge = ""
                root._openWaveAlong = 0
                root._openWaveSpan = 0
                root._openWaveMass = 1
            }
            return
        }
        if (opening) {
            const isFloating = root._isEffectivelyFloating()
            root._openedAsFloating = isFloating
            root._openWaveEmitted = false
            root._openWaveEdge = ""
            root._openWaveAlong = 0
            root._openWaveSpan = 0
            root._openWaveMass = 1
            if (isFloating)
                return
            // Defer open wave by one micro-turn so sibling bindings on reused
            // popup hosts (floatingPopup, edge, along, span, mass) settle
            // before disturbing the Screen Edge wave solver.
            Qt.callLater(() => {
                if (!root._live || gen !== root._reactWaveGen || !root.open || root.useFadePresentation)
                    return
                if (root._isEffectivelyFloating()) {
                    root._openedAsFloating = true
                    root._openWaveEmitted = false
                    return
                }
                root._openWaveEmitted = true
                root._openWaveEdge = root.edge
                root._openWaveAlong = root.along + root.span / 2
                root._openWaveSpan = root.span
                root._openWaveMass = root.mass
                if (root.controller)
                    root.controller.impulse(root._openWaveEdge, root._openWaveAlong, root._openWaveSpan, 0.85 * root.waveInfluence, root._openWaveMass, "open")
            })
            return
        }
        const wasFloating = root._openedAsFloating || (!root._openWaveEmitted && root._isEffectivelyFloating())
        const hadOpenWave = root._openWaveEmitted
        const closeEdge = root._openWaveEdge.length > 0 ? root._openWaveEdge : root.edge
        const closeAlong = root._openWaveSpan > 0 ? root._openWaveAlong : (root.along + root.span / 2)
        const closeSpan = root._openWaveSpan > 0 ? root._openWaveSpan : root.span
        const closeMass = root._openWaveSpan > 0 ? root._openWaveMass : root.mass
        root._openedAsFloating = false
        root._openWaveEmitted = false
        root._openWaveEdge = ""
        root._openWaveAlong = 0
        root._openWaveSpan = 0
        root._openWaveMass = 1
        if (wasFloating || !hadOpenWave)
            return
        if (root.controller)
            root.controller.impulse(closeEdge, closeAlong, closeSpan, -0.65 * root.waveInfluence, closeMass, "close")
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
        root._openedAsFloating = false
        root._openWaveEmitted = false
        root._openWaveEdge = ""
        root._openWaveAlong = 0
        root._openWaveSpan = 0
        root._openWaveMass = 1
        ++root._reactWaveGen
        root._fadePlacementArmed = false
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
        root._syncFadePlacementArmed()
        markOpened(false)
        root.syncPyramidSemanticState()
    }
    onVacancyHoveredChanged: root.refreshVacancyInteraction()
    onVacancyRoleChanged: root.refreshVacancyInteraction()
    onInputBoundsChanged: if (includeEdgeConnection) nativeInputRegion.changed()
    onSourceBridgeChanged: if (includeEdgeConnection) nativeInputRegion.changed()
    onConnectionRegionsChanged: if (includeEdgeConnection) nativeInputRegion.changed()
    onProgressChanged: {
        root._syncFadePlacementArmed()
        root._syncFreezeSnapshot()
        if (!placement && progress <= 0.001 && retainedPlacement !== null)
            retainedPlacement = null
        root.finishPyramidCloseIfDone()
        root.finishPyramidReopenIfDone()
        if (!root.semanticOpen && root.progress <= 0.015 && root.controller?._onClosingSurfaceSettled)
            root.controller._onClosingSurfaceSettled(root.identity)
    }
    onOpenChanged: {
        if (open) {
            if (_idleEvicted)
                _idleEvicted = false
            idleUnloadTimer.stop()
            warmExpiry.stop()
            if (content.status === Loader.Ready && !root._contentTeardownPending) {
                if (retainAfterFirstOpen)
                    openedOnce = true
                if (warmContent)
                    warmHeld = true
            }
        }
        if (initialized) { markOpened(); react(open) }
    }
    onEmbeddedItemChanged: if (initialized) markOpened(false)
    onContentKindChanged: if (initialized) markOpened(false)
    onControllerChanged: if (initialized) {
        root.resetPyramidMotion()
        markOpened(true)
        root.refreshVacancyInteraction()
    }
    Component.onCompleted: {
        initialized = true
        root._syncContentActive()
        root._syncColdRevealSettle()
        root._syncFadePlacementArmed()
        markOpened()
        root.refreshVacancyInteraction()
        if (semanticOpen) {
            root.capturePyramidRestingState()
            root.syncPyramidEntryOrigin()
        }
        if (open) Qt.callLater(() => { if (root.open) root.react(true) })
    }
    Component.onDestruction: {
        root._live = false
        contentTeardownTimer.stop()
        idleUnloadTimer.stop()
        warmExpiry.stop()
        if (content.item && typeof content.item.prepareForTeardown === "function")
            content.item.prepareForTeardown()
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
            && !root._closingFreezeDesired
            && !root.fadeOnlyProfile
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
            && !root._closingFreezeDesired
            && !root.fadeOnlyProfile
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
            && !root._closingFreezeDesired
            && !root.fadeOnlyProfile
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
            && !root._closingFreezeDesired
            && !root.fadeOnlyProfile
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
                        + ((root.monotonicNotificationReveal || root.floatingPopup || root.symmetricSlideMotion || root.useFadePresentation) ? 0 : AbyssStyle.motionOvershoot)
                    : 0
                duration: (!root.presented && root.fastCloseActive && root.fastCloseDurationMs > 0)
                    ? root.fastCloseDurationMs
                    : (root.useFadePresentation
                        ? root._fadeDurationMs
                        : (root.floatingPopup
                            ? Math.max(600, AbyssStyle.motionNormal)
                            : ((root.monotonicNotificationReveal || root.symmetricSlideMotion)
                                ? AbyssStyle.motionNormal
                                : Math.round(AbyssStyle.motionNormal
                                    *(1+Math.min(0.5,Math.sqrt(root.mass)*0.1))))))
                // Fade mode uses snappy OutCubic open / InOutQuad close with zero
                // overshoot; short notification banners get InOutSine retract;
                // floating Island popups and symmetric slide hosts stay locked to
                // InOutCubic; fastCloseActive retracts quickly with OutCubic.
                easing.type: (!root.presented && root.fastCloseActive && root.fastCloseDurationMs > 0)
                    ? Easing.OutCubic
                    : (root.useFadePresentation
                        ? (availabilityMotion.targetValue > 0 ? Easing.OutCubic : Easing.InOutQuad)
                        : ((root.symmetricSlideMotion || root.floatingPopup)
                            ? Easing.InOutCubic
                            : (root.monotonicNotificationReveal && availabilityMotion.targetValue <= 0
                                ? Easing.InOutSine
                                : (availabilityMotion.targetValue > 0 ? Easing.OutCubic : Easing.InCubic))))
            }
            NumberAnimation {
                to: availabilityMotion.targetValue
                duration: !(root.monotonicNotificationReveal || root.floatingPopup || root.symmetricSlideMotion || root.useFadePresentation)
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
    readonly property int _floatingCardShadowBlur: Math.max(4, Math.min(20, Math.round((Config.options?.appearance?.screenEdge?.physicalShadow?.size ?? 15) * 0.75)))
    readonly property real _floatingCardShadowPad: Math.ceil(root._floatingCardShadowBlur + 6)
    readonly property bool _floatingCardShadowVisible: root.floatingPopup
        && !root.fadeOnlyProfile
        && root.floatingFadeOpacity > 0.001
        && root._settledShadowMix > 0.001
        && root._floatingSurfacePresence > 0.02
        && root.floatingCardRect.width > 0 && root.floatingCardRect.height > 0
        && !Boolean(Appearance.gameModeMinimal)
        && Appearance.effectsEnabled
        && AbyssStyle.quality !== "performance"
        && (Config.options?.appearance?.screenEdge?.physicalShadow?.enabled ?? true)
    readonly property var _activeIncomingBridges: {
        const list = root.incomingLiquidBridges
        if (!Array.isArray(list) || list.length === 0)
            return []
        const out = []
        for (let i = 0; i < list.length && out.length < 2; ++i) {
            const b = list[i]
            if (b && b.active && Number(b.strength ?? 0) > 0.001)
                out.push(b)
        }
        return out
    }
    function _incomingBridgeEdgeCode(b): real {
        const e = String(b?.edge ?? "top")
        return e === "top" ? 1.0 : e === "right" ? 2.0 : e === "left" ? 3.0 : 0.0
    }
    function _incomingBridgeVec(b, pad): vector4d {
        if (!b || !b.active)
            return Qt.vector4d(0, 54, 0, 0)
        const strength = Math.max(0, Math.min(1, Number(b.strength ?? 0)))
        if (strength <= 0.001)
            return Qt.vector4d(0, 54, 0, 0)
        const e = String(b.edge ?? "top")
        const horiz = e === "top" || e === "bottom"
        const cr = root.floatingCardRect
        const alongLocal = (horiz ? (Number(b.x ?? (cr.x + cr.width * 0.5)) - cr.x)
            : (Number(b.y ?? (cr.y + cr.height * 0.5)) - cr.y)) + pad
        const px = Number(b.pillX ?? cr.x)
        const py = Number(b.pillY ?? cr.y)
        const pw = Number(b.pillW ?? cr.width)
        const ph = Number(b.pillH ?? cr.height)
        const faceLocal = e === "bottom"
            ? ((py - cr.y) + pad)
            : e === "top"
                ? (((py + ph) - cr.y) + pad)
                : e === "right"
                    ? ((px - cr.x) + pad)
                    : (((px + pw) - cr.x) + pad)
        return Qt.vector4d(alongLocal, Math.max(16, Number(b.halfWidth ?? 54)), faceLocal, strength)
    }
    readonly property var _incomingBridge0: root._activeIncomingBridges.length > 0 ? root._activeIncomingBridges[0] : null
    readonly property var _incomingBridge1: root._activeIncomingBridges.length > 1 ? root._activeIncomingBridges[1] : null
    readonly property bool _floatingCardShadowMaskActive: root._floatingCardShadowVisible
        && root._floatingEffectiveOpacity < 0.995
        && root._activeIncomingBridges.length > 0
        && GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null

    Item {
        id: floatingCardShadowWrap
        objectName: "abyssFloatingPopupShadowWrap"
        parent: root.includeEdgeConnection ? inputFrame : root
        z: -2
        x: floatingCardBg.x - root._floatingCardShadowPad
        y: floatingCardBg.y - root._floatingCardShadowPad
        width: floatingCardBg.width + root._floatingCardShadowPad * 2
        height: floatingCardBg.height + root._floatingCardShadowPad * 2
        visible: root._floatingCardShadowVisible
        layer.enabled: root._floatingCardShadowMaskActive
        layer.smooth: true
        layer.effect: ShaderEffect {
            property variant source
            property vector4d itemBounds: Qt.vector4d(
                Math.max(1, floatingCardShadowWrap.width),
                Math.max(1, floatingCardShadowWrap.height),
                root._incomingBridgeEdgeCode(root._incomingBridge0),
                root._incomingBridgeEdgeCode(root._incomingBridge1))
            property vector4d bridge0: root._incomingBridgeVec(root._incomingBridge0, root._floatingCardShadowPad)
            property vector4d bridge1: root._incomingBridgeVec(root._incomingBridge1, root._floatingCardShadowPad)
            property vector4d extraParams: Qt.vector4d(0.0, 0.0, 0.0, 0.0)
            fragmentShader: Qt.resolvedUrl("looks/AbyssIslandShadowMask.frag.qsb")
        }

        Item {
            id: floatingCardShadowProxy
            x: root._floatingCardShadowPad
            y: root._floatingCardShadowPad
            width: floatingCardBg.width
            height: floatingCardBg.height
            property real radius: floatingCardBg.radius
        }

        StyledRectangularShadow {
            id: floatingCardShadow
            objectName: "abyssFloatingPopupShadow"
            target: floatingCardShadowProxy
            radius: floatingCardBg.radius
            visible: floatingCardShadowWrap.visible
            blur: root._floatingCardShadowBlur
            spread: 0
            offset: Qt.vector2d(0, 2)
            color: Qt.alpha(
                Appearance.m3colors.m3shadow,
                Math.max(0.18, Math.min(0.65, Number(Config.options?.appearance?.screenEdge?.physicalShadow?.opacity ?? 0.70) * 0.65))
                    * root.floatingFadeOpacity
                    * root._settledShadowMix
                    * root._floatingSurfacePresence
            )
        }
    }

    Rectangle {
        id: floatingCardBg
        objectName: "abyssFloatingPopupSurface"
        parent: root._useBackdropLayer ? root.controller.fadeBackdropParent : (root.includeEdgeConnection ? inputFrame : root)
        z: root._useBackdropLayer ? root.z : -1
        x: root._fadeSurfaceRect.x - (!root._useBackdropLayer && root.includeEdgeConnection ? inputFrame.x : 0)
        y: root._fadeSurfaceRect.y - (!root._useBackdropLayer && root.includeEdgeConnection ? inputFrame.y : 0)
        width: root._fadeSurfaceRect.width
        height: root._fadeSurfaceRect.height
        readonly property real _baseRadius: root._fadeBaseRadius
        radius: _baseRadius
        topLeftRadius: Number(root._connectedFadeLayout?.radii?.topLeft ?? _baseRadius)
        topRightRadius: Number(root._connectedFadeLayout?.radii?.topRight ?? _baseRadius)
        bottomLeftRadius: Number(root._connectedFadeLayout?.radii?.bottomLeft ?? _baseRadius)
        bottomRightRadius: Number(root._connectedFadeLayout?.radii?.bottomRight ?? _baseRadius)
        color: root._floatingFrostedReady ? "transparent" : root._floatingBaseSurfaceColor
        border.width: 0
        border.color: "transparent"
        visible: root._live
            && (root.floatingPopup || root.useFadePresentation)
            && !root.floatingLiquidActive
            && root.floatingFadeOpacity > 0.001
            && width > 0 && height > 0
        opacity: root.floatingFadeOpacity
        layer.enabled: root._floatingFrostedReady
            && floatingCardBg.visible
            && !root.fadeOnlyProfile
            && root.floatingFadeOpacity > 0.001
            && root.floatingFadeOpacity < 0.999
        layer.smooth: true

        Item {
            id: floatingFrostedBackdrop
            objectName: "abyssFloatingPopupFrostedBackdrop"
            anchors.fill: parent
            visible: floatingCardBg.visible && root._floatingFrostedAllowed && width > 0 && height > 0
            clip: true
            layer.enabled: visible
            layer.smooth: true
            layer.effect: GE.OpacityMask {
                maskSource: Rectangle {
                    width: floatingFrostedBackdrop.width
                    height: floatingFrostedBackdrop.height
                    radius: floatingCardBg.radius
                    topLeftRadius: floatingCardBg.topLeftRadius
                    topRightRadius: floatingCardBg.topRightRadius
                    bottomLeftRadius: floatingCardBg.bottomLeftRadius
                    bottomRightRadius: floatingCardBg.bottomRightRadius
                    color: Qt.rgba(1, 1, 1, 1)
                }
            }

            SyncedWallpaperView {
                id: floatingBlurredWallpaper
                x: -root._fadeSurfaceRect.x
                y: -root._fadeSurfaceRect.y
                width: Math.max(1, root.width)
                height: Math.max(1, root.height)
                visible: floatingFrostedBackdrop.visible && status === Image.Ready
                opacity: root._floatingBackdropPresenceOpacity
                wallpaperPath: root._floatingWallpaperPath
                source: root._floatingFrostedAllowed ? root._floatingWallpaperUrl : ""
                cache: true
                asynchronous: true
                sourceSize: Qt.size(512, 512)

                layer.enabled: visible
                layer.smooth: true
                layer.textureSize: Qt.size(
                    Math.min(512, Math.max(64, Math.round(Math.max(1, root.width) * 0.25))),
                    Math.min(320, Math.max(64, Math.round(Math.max(1, root.height) * 0.25)))
                )
                layer.effect: MultiEffect {
                    autoPaddingEnabled: false
                    saturation: 0.14
                    blurEnabled: true
                    blurMax: 64
                    blur: root._floatingBackdropBlurAmount
                }
            }

            // Composite tint over blurred wallpaper inside the same OpacityMask
            // FBO so rounded Island popups have zero bright/white anti-aliased rim.
            Rectangle {
                id: floatingFrostedTintFill
                objectName: "abyssFloatingPopupTintFill"
                anchors.fill: parent
                anchors.margins: -2
                visible: root._floatingFrostedReady
                color: root._floatingRenderedFillColor
                border.width: 0
                border.color: "transparent"
            }
        }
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
                pillRect: root.connectionPillRect
                pillRadiusOverride: root.connectionPillRadius
                hostWidth: root.width
                hostHeight: root.height
                progress: root.progress
                closing: !root.semanticOpen
                cardRadius: floatingCardBg.radius
                wallpaperPath: root._floatingWallpaperPath
                wallpaperUrl: root._floatingWallpaperUrl
                preloadBackdrop: root._floatingFrostedAllowed
                externalBackdropTex: root._useSharedLiquidBackdrop ? root.controller.sharedFrostedBackdropTex : null
                externalBackdropReady: root._useSharedLiquidBackdrop
                frostedAllowed: root._floatingBlurPolicyAllowed
            }
        }
    }

    Item {
        id: contentFrame
        // The body/bridge hover plane must be an ancestor of interactive
        // contents. A sibling behind MouseAreas loses hover when they consume
        // it, incorrectly starting the popup's dismissal timer.
        parent: root.includeEdgeConnection ? inputFrame : root
        readonly property real _baseSceneX: root.record.content.x
        readonly property real _baseSceneY: root.record.content.y
        readonly property real _baseWidth: root.pyramidPresentationActive
            ? root.record.content.width
            : (root.placementVisible
                ? root.record.content.width : root.targetRecord.content.width)
        readonly property real _baseHeight: root.pyramidPresentationActive
            ? root.record.content.height
            : (root.placementVisible
                ? root.record.content.height : root.targetRecord.content.height)
        readonly property var _lowerPeerClip: (!root.floatingPopup
                && !root.useFadePresentation
                && root.stackedInward
                && root.pyramidCoordinator !== null
                && (root.visualResident || root.pyramidPresentationActive))
            ? root.pyramidCoordinator.lowerPeerBoundary(
                root.identity, participant.placementRequest, root.visualPlacement)
            : null
        readonly property real _clipTrimLeft: (_lowerPeerClip?.active === true
                && _lowerPeerClip.edge === "left"
                && _lowerPeerClip.boundary > _baseSceneX + 0.5)
            ? Math.min(_baseWidth, _lowerPeerClip.boundary - _baseSceneX) : 0
        readonly property real _clipTrimRight: (_lowerPeerClip?.active === true
                && _lowerPeerClip.edge === "right"
                && _lowerPeerClip.boundary < _baseSceneX + _baseWidth - 0.5)
            ? Math.min(_baseWidth, (_baseSceneX + _baseWidth) - _lowerPeerClip.boundary) : 0
        readonly property real _clipTrimTop: (_lowerPeerClip?.active === true
                && _lowerPeerClip.edge === "top"
                && _lowerPeerClip.boundary > _baseSceneY + 0.5)
            ? Math.min(_baseHeight, _lowerPeerClip.boundary - _baseSceneY) : 0
        readonly property real _clipTrimBottom: (_lowerPeerClip?.active === true
                && _lowerPeerClip.edge === "bottom"
                && _lowerPeerClip.boundary < _baseSceneY + _baseHeight - 0.5)
            ? Math.min(_baseHeight, (_baseSceneY + _baseHeight) - _lowerPeerClip.boundary) : 0
        x: (_baseSceneX + _clipTrimLeft) - (root.includeEdgeConnection ? inputFrame.x : 0)
        y: (_baseSceneY + _clipTrimTop) - (root.includeEdgeConnection ? inputFrame.y : 0)
        width: Math.max(0, _baseWidth - _clipTrimLeft - _clipTrimRight)
        height: Math.max(0, _baseHeight - _clipTrimTop - _clipTrimBottom)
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
            : (root.useFadePresentation
                ? root.floatingFadeOpacity
                : (root.pyramidPresentationActive || root.monotonicNotificationReveal || root.pureSlideReveal || root.symmetricSlideMotion || root.largeSurface
                    ? 1 : Math.min(1,root.progress*1.5)))
        layer.enabled: root.floatingPopup
            && !root.fadeOnlyProfile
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
            x: (root.floatingPopup || root.useFadePresentation) ? 0
                : (root.edge === "left" ? (contentFrame.width - contentCanvas.width) : 0)
            y: (root.floatingPopup || root.useFadePresentation) ? 0
                : (root.edge === "top" ? (contentFrame.height - contentCanvas.height) : 0)
            // Reparented dialogs use this canvas directly instead of the
            // Loader. Both paths must keep their final dimensions behind the
            // reveal clip; otherwise the dialog form reflows on every frame.
            width: root.pyramidPresentationActive
                ? fullRect.width : (root.stableContentSize
                    ? root.targetRecord.content.width : contentFrame._baseWidth)
            height: root.pyramidPresentationActive
                ? fullRect.height : (root.stableContentSize
                    ? root.targetRecord.content.height : contentFrame._baseHeight)
            opacity: root.loadingPresentationActive ? 0 : 1
            Behavior on opacity {
                enabled: root.showLoadingSurface && Appearance.animationsEnabled
                NumberAnimation { duration: root._loadingRevealMs; easing.type: Easing.OutCubic }
            }
            transform: Translate {
                y: (root.showLoadingSurface && !root.fadeOnlyProfile && Appearance.animationsEnabled && root.loadingPresentationActive) ? 6 : 0
                Behavior on y {
                    enabled: root.showLoadingSurface && !root.fadeOnlyProfile && Appearance.animationsEnabled
                    NumberAnimation { duration: root._loadingRevealMs; easing.type: Easing.OutCubic }
                }
            }
        }

        Loader {
            id: bodyLoadingScreen
            property bool _retainDuringExit: false
            x: contentCanvas.x
            y: contentCanvas.y
            width: contentCanvas.width
            height: contentCanvas.height
            z: 40
            asynchronous: false
            active: root.showLoadingSurface && (root.loadingPresentationActive || _retainDuringExit)
            enabled: root.loadingPresentationActive
            Component.onCompleted: {
                if (root.showLoadingSurface && root.loadingPresentationActive)
                    bodyLoadingScreen._retainDuringExit = true
            }
            Timer {
                id: loadingFadeOutTimer
                interval: root._loadingRevealMs + 30
                repeat: false
                onTriggered: bodyLoadingScreen._retainDuringExit = false
            }
            Connections {
                target: root
                function onShowLoadingSurfaceChanged(): void {
                    if (!root.showLoadingSurface) {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._retainDuringExit = false
                    } else if (root.loadingPresentationActive) {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._retainDuringExit = true
                    }
                }
                function onLoadingPresentationActiveChanged(): void {
                    if (!root.showLoadingSurface) {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._retainDuringExit = false
                        return
                    }
                    if (root.loadingPresentationActive) {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._retainDuringExit = true
                    } else if (Appearance.animationsEnabled && bodyLoadingScreen._retainDuringExit) {
                        loadingFadeOutTimer.restart()
                    } else {
                        loadingFadeOutTimer.stop()
                        bodyLoadingScreen._retainDuringExit = false
                    }
                }
            }
            sourceComponent: AlisLoadingScreen {
                objectName: "abyssBodyLoadingScreen"
                anchors.fill: parent
                loading: root.loadingPresentationActive
                title: root.loadingTitle
                icon: root.loadingIcon
                skeletonKind: root.loadingSkeletonKind.length > 0 ? root.loadingSkeletonKind : root.identity
                fillSurface: false
                opacity: root.loadingPresentationActive ? 1 : 0
                scale: (!root.fadeOnlyProfile && Appearance.animationsEnabled && !root.loadingPresentationActive) ? 0.992 : 1.0
                visible: root.showLoadingSurface && (root.loadingPresentationActive || opacity > 0.001)
                Behavior on opacity {
                    enabled: root.showLoadingSurface && Appearance.animationsEnabled
                    NumberAnimation { duration: Math.max(120, root._loadingRevealMs - 20); easing.type: Easing.OutCubic }
                }
                Behavior on scale {
                    enabled: root.showLoadingSurface && !root.fadeOnlyProfile && Appearance.animationsEnabled
                    NumberAnimation { duration: Math.max(120, root._loadingRevealMs - 20); easing.type: Easing.OutCubic }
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
    // On a cold showLoadingSurface open, always keep a strictly positive frame-0
    // gate (>= 0.05) so AlisLoadingScreen paints its first frame cleanly before
    // QML incubation begins (never 0.0, which bypasses frame-0 readiness checks
    // and stalls the opening fade on the main GUI thread). Non-wrapper heavy
    // fade overlays (e.g. Settings/Overview) gate at 0.20 (~2 fade frames) while
    // Performance slide overlays preserve 0.60.
    readonly property real _coldOpenProgressGate: (!root.largeSurface
            || root.identity === "utility"
            || root.identity === "files"
            || root.identity === "dashboard"
            || root.syncWrapperLoad)
        ? 0.05
        : (root.useFadePresentation ? 0.20 : 0.60)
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
    // Defer unloading wrappers that own nested async workspace Loaders
    // (AbyssNexusContent / AbyssFilesContent / AbyssWorkspaceOverlayContent)
    // until their inner Loader clears, preventing Qt6 incubation warnings
    // ("Cannot create delegate" / "Object or context destroyed during incubation").
    property bool _contentActive: false
    property bool _contentTeardownPending: false
    readonly property bool _contentWanted: !root.embeddedItem
        && (root.residentContent
            || (root.visualResident && root._coldOpenSlideReady)
            || (!root._idleEvicted && (root.warmHeld || root.backgroundPreload
                || (root.retainAfterFirstOpen === true && root.openedOnce === true))))
        && GlobalStates.deferredPanelsReady
    Timer {
        id: contentTeardownTimer
        interval: 56
        repeat: false
        onTriggered: {
            if (!root._live)
                return
            if (!root._contentWanted) {
                root._contentTeardownPending = false
                root._contentActive = false
            } else {
                root._syncContentActive()
            }
        }
    }
    property bool _live: true
    property bool _contentSyncQueued: false
    function _queueContentSync(): void {
        if (!root._live || root._contentSyncQueued)
            return
        root._contentSyncQueued = true
        Qt.callLater(() => {
            if (typeof root === "undefined" || !root || !root._live)
                return
            root._contentSyncQueued = false
            root._syncContentActive()
        })
    }
    function _syncContentActive(): void {
        if (!root._live)
            return
        if (root._contentWanted) {
            contentTeardownTimer.stop()
            if (root._contentTeardownPending) {
                root._contentTeardownPending = false
                if (typeof content !== "undefined" && content && content.item
                        && typeof content.item.cancelTeardown === "function")
                    content.item.cancelTeardown()
                if (root.open && content.status === Loader.Ready) {
                    if (root.retainAfterFirstOpen)
                        root.openedOnce = true
                    if (root.warmContent)
                        root.warmHeld = true
                }
            }
            if (!root._contentActive)
                root._contentActive = true
            return
        }
        if (root._contentActive && typeof content !== "undefined" && content && content.item
                && typeof content.item.prepareForTeardown === "function") {
            if (!root._contentTeardownPending) {
                root._contentTeardownPending = true
                const drainMs = Number(content.item.prepareForTeardown() ?? 56)
                if (!Number.isFinite(drainMs) || drainMs <= 0) {
                    root._contentTeardownPending = false
                    root._contentActive = false
                    return
                }
                contentTeardownTimer.interval = Math.max(24, Math.round(drainMs))
                contentTeardownTimer.restart()
            }
            return
        }
        contentTeardownTimer.stop()
        root._contentTeardownPending = false
        if (root._contentActive)
            root._contentActive = false
    }
    // Always defer _syncContentActive() out of _contentWanted's binding
    // evaluation/notify turn: synchronous Loader activation (e.g. syncWrapperLoad
    // hosts such as filesBody/nexusBody) fires content.onLoaded immediately,
    // which updates openedOnce/warmHeld (direct _contentWanted dependencies) and
    // triggers a Qt6 binding loop warning on "_contentWanted".
    on_ContentWantedChanged: root._queueContentSync()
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
        active: root._contentActive
        source: root.source
        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software")
            && !root.syncWrapperLoad
            && status !== Loader.Ready
            && !root.residentContent
            && (root.backgroundPreload || root.largeSurface || root.showLoadingSurface)
        clip: true
        opacity: 1
        enabled: root.acceptsInput
        onActiveChanged: {
            if (!active && root.largeSurface && root.initialized
                    && typeof MemoryPressureService !== "undefined" && MemoryPressureService
                    && typeof MemoryPressureService.requestAppReclaimGc === "function") {
                MemoryPressureService.requestAppReclaimGc()
            }
        }
        onLoaded: {
            if (!root._live || !item)
                return
            if (root.retainAfterFirstOpen && !root._idleEvicted && !root._contentTeardownPending)
                root.openedOnce = true
            root.warmHeld = root.warmContent && root.visualResident && !root._idleEvicted && !root._contentTeardownPending
            if (item.participant !== undefined && item.participant !== root) item.participant = root
            if (item.outputName !== undefined) item.outputName = Qt.binding(() => root.outputName)
            if (item.kind !== undefined) item.kind = Qt.binding(() => root.contentKind)
            if (item.edge !== undefined) item.edge = Qt.binding(() => root.edge)
            if (item.closeRequested !== undefined) item.closeRequested.connect(root.closeRequested)
        }
    }
}
