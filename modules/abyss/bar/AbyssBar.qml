pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks
import "../looks/AbyssGeometry.js" as Geometry
import "../looks/AbyssLayout.js" as Layout

// Foreground modules embedded in the reservoir; this Item never paints a bar.
Item {
    id: root
    clip: true
    required property string outputName
    required property string edge
    property var draftState: null
    property var draftPlacements: null
    property var draftOptions: null
    readonly property var _effectiveDraftPlacements: draftState ? draftState.placements : draftPlacements
    readonly property var _effectiveDraftOptions: draftState ? draftState.options : draftOptions
    property bool editing: false
    property bool _exitingEditSnap: false
    readonly property bool _fadeOnlyPowerProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
        : false
    readonly property bool _islandLiquidAllowed: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? (AbyssRenderPolicy.islandLiquidMorphAllowed !== undefined
            ? Boolean(AbyssRenderPolicy.islandLiquidMorphAllowed)
            : !Boolean(AbyssRenderPolicy.powerSaver))
        : true
    property real fullscreenRevealProgress: 1
    readonly property real _fullscreenSlideFrac: root._fadeOnlyPowerProfile
        ? 0
        : Math.max(0, Math.min(1, 1 - root.fullscreenRevealProgress))
    property real stageScale: 1
    property real stageOffsetX: 0
    property real stageOffsetY: 0
    property bool edgebarBlocked: false
    property bool deferModules: false
    property bool edgeHoverSessionActive: false
    property bool forceRevealAll: false
    property string activeGenericPopupKind: ""
    property string activeGenericPopupEdge: ""
    property real activeGenericPopupAlong: 0
    property var activeFloatingBodyModuleIds: ({})
    property var activeFloatingLiquidBridges: []
    property bool hasActiveWindow: false
    property bool desktopEmptyForDock: false
    property bool dockSuppressedByOverlay: false
    property bool companionDockHeld: false
    property bool windowOpenDockFastHide: false
    property var onCommitDockPinnedApps: null
    property var dockMenuAnchorRoot: null
    function liquidBridgesForRect(rx, ry, rw, rh) {
        const list = root.activeFloatingLiquidBridges
        if (!Array.isArray(list) || list.length === 0 || rw <= 0 || rh <= 0)
            return []
        const matched = []
        for (let i = 0; i < list.length; ++i) {
            const b = list[i]
            if (!b || !b.active || !(b.strength > 0.001))
                continue
            if (rx < b.pillX + b.pillW + 2 && rx + rw > b.pillX - 2
                    && ry < b.pillY + b.pillH + 2 && ry + rh > b.pillY - 2)
                matched.push(b)
        }
        if (matched.length > 2) {
            matched.sort((a, b) => Number(b.strength ?? 0) - Number(a.strength ?? 0))
            return matched.slice(0, 2)
        }
        return matched
    }
    function liquidBridgeForRect(rx, ry, rw, rh) {
        const matched = root.liquidBridgesForRect(rx, ry, rw, rh)
        return matched.length > 0 ? matched[0] : null
    }
    property bool suppressLiquidMorph: false
    readonly property bool legacyBarAutoHide: Boolean(Config.options?.bar?.autoHide?.enable ?? false)
    readonly property bool legacyBarAutoHidePushWindows: Boolean(Config.options?.bar?.autoHide?.pushWindows ?? false)
    readonly property bool superRevealEnabled: Config.options?.bar?.autoHide?.showWhenPressingSuper?.enable ?? true
    readonly property real autoHideTriggerThickness: Math.max(4, Number(Config.options?.bar?.autoHide?.hoverRegionWidth ?? 4))
    readonly property real activeWindowEdgeTriggerThickness: Math.max(2, Math.min(4, Number(Config.options?.bar?.autoHide?.hoverRegionWidth ?? 2)))
    property var autoHideTriggerRegions: []
    property var autoHideTriggerHoveredById: ({})
    property var autoHideHoveredById: ({})
    property var autoHideRevealedById: ({})
    property var _autoHideHoverRevealedById: ({})
    property var autoHideProgressById: ({})
    function _setAutoHideTriggerHovered(id, hovered): void {
        if (!id) return
        const flag = Boolean(hovered)
        if (Boolean(autoHideTriggerHoveredById[id]) === flag) return
        const next = Object.assign({}, autoHideTriggerHoveredById)
        if (flag) next[id] = true
        else delete next[id]
        autoHideTriggerHoveredById = next
    }
    property bool _autoHideResyncQueued: false
    function _scheduleAutoHideResync(): void {
        if (root._autoHideResyncQueued)
            return
        root._autoHideResyncQueued = true
        Qt.callLater(() => {
            if (typeof root !== "undefined" && root && root._autoHideResyncQueued)
                root._resyncAutoHideStateFromDelegates()
        })
    }
    function _setAutoHideModuleHovered(id, hovered): void {
        if (!id || root._exitingEditSnap) return
        const flag = Boolean(hovered)
        if (Boolean(autoHideHoveredById[id]) === flag) return
        const next = Object.assign({}, autoHideHoveredById)
        if (flag) next[id] = true
        else delete next[id]
        autoHideHoveredById = next
    }
    function _setAutoHideRevealed(id, revealed, active, hoverHeld): void {
        if (!id || root._exitingEditSnap) return
        const keep = Boolean(active) && Boolean(revealed)
        if (Boolean(autoHideRevealedById[id]) !== keep) {
            const next = Object.assign({}, autoHideRevealedById)
            if (keep) next[id] = true
            else delete next[id]
            autoHideRevealedById = next
        }
        const keepHover = keep && (hoverHeld === undefined ? true : Boolean(hoverHeld))
        if (Boolean(_autoHideHoverRevealedById[id]) !== keepHover) {
            const nextHover = Object.assign({}, _autoHideHoverRevealedById)
            if (keepHover) nextHover[id] = true
            else delete nextHover[id]
            _autoHideHoverRevealedById = nextHover
        }
    }
    function _setAutoHideProgress(id, value, active): void {
        if (!id || root._exitingEditSnap) return
        if (!active) {
            if (autoHideProgressById[id] === undefined) return
            const cleared = Object.assign({}, autoHideProgressById)
            delete cleared[id]
            autoHideProgressById = cleared
            return
        }
        const clamped = Math.max(0, Math.min(1, Number(value) || 0))
        const prev = autoHideProgressById[id]
        if (prev !== undefined && clamped !== 0 && clamped !== 1 && Math.abs(prev - clamped) < 0.0005) return
        if (prev === clamped) return
        const next = Object.assign({}, autoHideProgressById)
        next[id] = clamped
        autoHideProgressById = next
    }
    function _syncDictionariesEqual(a, b): bool {
        const ka = Object.keys(a ?? ({}))
        const kb = Object.keys(b ?? ({}))
        if (ka.length !== kb.length)
            return false
        for (let i = 0; i < ka.length; ++i) {
            const k = ka[i]
            if (a[k] !== b[k])
                return false
        }
        return true
    }
    function _resyncAutoHideStateFromDelegates(): void {
        root._autoHideResyncQueued = false
        const nextRevealed = ({})
        const nextHoverRevealed = ({})
        const nextProgress = ({})
        const nextHovered = ({})
        for (let i = 0; i < modules.count; ++i) {
            const item = modules.itemAt(i)
            if (!item || item._destroyed)
                continue
            const id = item.modelData
            if (!id)
                continue
            if (item.autoHideConfigured) {
                const rev = Boolean(item.autoHideActive ? item.autoHideRevealed : true)
                if (item.autoHideActive && rev) {
                    nextRevealed[id] = true
                    if (item.autoHidePointerHeld)
                        nextHoverRevealed[id] = true
                }
                nextProgress[id] = Math.max(0, Math.min(1, Number(item.effectiveRevealProgress ?? item.autoHideProgress) || 0))
                if (item.autoHideActive && item.hovered)
                    nextHovered[id] = true
            } else if (item._conditionalManaged) {
                nextProgress[id] = Math.max(0, Math.min(1, Number(item.effectiveRevealProgress) || 0))
            }
        }
        if (!root._syncDictionariesEqual(root.autoHideRevealedById, nextRevealed))
            root.autoHideRevealedById = nextRevealed
        if (!root._syncDictionariesEqual(root._autoHideHoverRevealedById, nextHoverRevealed))
            root._autoHideHoverRevealedById = nextHoverRevealed
        if (!root._syncDictionariesEqual(root.autoHideProgressById, nextProgress))
            root.autoHideProgressById = nextProgress
        if (!root._syncDictionariesEqual(root.autoHideHoveredById, nextHovered))
            root.autoHideHoveredById = nextHovered
        root._syncModuleMotionState()
    }
    readonly property bool hasAnyAutoHideModule: !root.editing
        && activePlacements.some(p => p && p.enabled && Layout.effectiveModuleAutoHide(p, root.legacyBarAutoHide))
    property var autoHideModuleIds: []
    function syncAutoHideModuleIds(): void {
        const next = root.deferModules
            ? []
            : (root.activePlacements ?? [])
                // Silent Cava and idle Timer/Update modules reveal automatically
                // from their live signal (or Edit Mode) rather than edge hover.
                .filter(p => p && p.enabled
                    && p.kind !== "cava" && p.kind !== "timer" && p.kind !== "shellUpdate"
                    && Layout.effectiveModuleAutoHide(p, root.legacyBarAutoHide))
                .map(p => p.id)
        let changed = next.length !== autoHideModuleIds.length
        if (!changed) {
            for (let i = 0; i < next.length; ++i) {
                if (next[i] !== autoHideModuleIds[i]) {
                    changed = true
                    break
                }
            }
        }
        if (changed) autoHideModuleIds = next
    }
    onLegacyBarAutoHideChanged: syncAutoHideModuleIds()
    function _isDetachedPlacementId(id): bool {
        if (!id) return false
        const p = (root.placements ?? []).find(it => it && it.id === id)
        if (!p || p.detached !== true) return false
        const g = (root.presentedLayoutRecords ?? []).find(rec => rec && rec.id === id)
        return g === undefined || g.detached === true
    }
    readonly property bool anyAutoHideTriggerHovered: Object.keys(autoHideTriggerHoveredById ?? ({})).some(k => Boolean(autoHideTriggerHoveredById[k]))
    readonly property bool anyAutoHideModuleHovered: Object.keys(autoHideHoveredById ?? ({})).some(k => Boolean(autoHideHoveredById[k]))
    readonly property bool anyAutoHideModuleRevealed: Object.keys(autoHideRevealedById ?? ({})).some(k => Boolean(autoHideRevealedById[k]))
    readonly property bool anyHoverAutoHideModuleRevealed: Object.keys(_autoHideHoverRevealedById ?? ({})).some(k => Boolean(_autoHideHoverRevealedById[k]))
    // Edge-only aggregates keep Screen Edge hover sessions/vacancy borrowing decoupled from floating Island modules.
    readonly property bool anyEdgeAutoHideTriggerHovered: Object.keys(autoHideTriggerHoveredById ?? ({})).some(k => Boolean(autoHideTriggerHoveredById[k]) && !root._isDetachedPlacementId(k))
    readonly property bool anyEdgeAutoHideModuleHovered: Object.keys(autoHideHoveredById ?? ({})).some(k => Boolean(autoHideHoveredById[k]) && !root._isDetachedPlacementId(k))
    readonly property bool anyEdgeHoverAutoHideModuleRevealed: Object.keys(_autoHideHoverRevealedById ?? ({})).some(k => Boolean(_autoHideHoverRevealedById[k]) && !root._isDetachedPlacementId(k))
    readonly property bool anyDetachedModuleHovered: Object.keys(hoveredModuleIds ?? ({})).some(k => Boolean(hoveredModuleIds[k]) && root._isDetachedPlacementId(k))
    readonly property bool anyDockHovered: Boolean(hoveredModuleKinds["dock"])
    readonly property real bottomAutoHideDockMaxProgress: {
        let maxP = 0
        const list = activePlacements ?? []
        for (let i = 0; i < list.length; ++i) {
            const p = list[i]
            if (!p || p.enabled === false || p.kind !== "dock" || p.edge !== "bottom")
                continue
            if (!Layout.effectiveModuleAutoHide(p, root.legacyBarAutoHide))
                continue
            if (p.settings?.showOnDesktop === false)
                continue
            const prog = Number(autoHideProgressById?.[p.id] ?? (autoHideRevealedById?.[p.id] ? 1 : 0))
            if (prog > maxP)
                maxP = prog
        }
        return maxP
    }
    readonly property var _discreteAutoHideRevealProgressById: {
        const out = ({})
        if (root.editing) return out
        const list = activePlacements ?? []
        for (let i = 0; i < list.length; ++i) {
            const p = list[i]
            if (p && p.enabled && Layout.effectiveModuleAutoHide(p, root.legacyBarAutoHide))
                out[p.id] = root.autoHideRevealedById[p.id] ? 1 : 0
        }
        return out
    }
    // Selection is owned by Alis Settings, not the layout editor. The editor
    // can still display and reposition dormant modules in Edgebar Hover mode.
    readonly property var launcherModes: ({
        launcherMode: Config.options?.abyss?.modules?.launcherMode,
        notesTimersMode: Config.options?.abyss?.modules?.notesTimersMode,
        notificationActivityMode: Config.options?.abyss?.modules?.notificationActivityMode,
        // Include and track old hide preferences so legacy users do not get
        // a module AND corner hover source during migration.
        iconVisibility: ({
            notesTimers: Config.options?.abyss?.modules?.iconVisibility?.notesTimers,
            notificationActivity: Config.options?.abyss?.modules?.iconVisibility?.notificationActivity
        })
    })
    property var draggedIds: []
    property var liquidController: null
    property var leftSidebarRecord: null
    property var rightSidebarRecord: null
    property var popupObstacleRects: []
    property var basePaintInsets: ({left:0,top:0,right:0,bottom:0})
    function cavaAdjustedGeometry(rec): var {
        const baseAlong = Number(rec?.along ?? 0)
        const baseSpan = Number(rec?.span ?? 0)
        if (root.editing || !rec || rec.kind !== "cava" || rec.cornerWrap === true || rec.detached === true)
            return { protrudeOffset: 0, along: baseAlong, span: baseSpan }
        if ((rec.edge !== "left" && rec.edge !== "right") || baseSpan <= 0)
            return { protrudeOffset: 0, along: baseAlong, span: baseSpan }
        let matchedSb = null
        let offset = 0
        let bandLeft = 0
        let bandRight = 0
        for (const sb of [root.leftSidebarRecord, root.rightSidebarRecord]) {
            if (!sb || sb.edge !== rec.edge || !sb.surface)
                continue
            if (sb.surface.width <= 0 || sb.surface.height <= 0)
                continue
            if (sb.progress !== undefined && sb.progress <= 0.001)
                continue
            const sbTop = Number(sb.surface.y ?? 0)
            const sbBottom = sbTop + Number(sb.surface.height ?? 0)
            if (baseAlong + baseSpan <= sbTop + 8 || baseAlong >= sbBottom - 8)
                continue
            const progressClamp = (sb.progress !== undefined && sb.progress > 1.0) ? (1.0 / sb.progress) : 1.0
            if (rec.edge === "left") {
                const innerRight = Number(sb.surface.x ?? 0) + Number(sb.surface.width ?? 0)
                const cand = (innerRight - Number(root.basePaintInsets?.left ?? 0)) * progressClamp
                if (cand > offset) {
                    offset = cand
                    matchedSb = sb
                    bandLeft = innerRight - 6
                    bandRight = innerRight + 58
                }
            } else {
                const innerLeft = Number(sb.surface.x ?? root.width)
                const cand = ((root.width - Number(root.basePaintInsets?.right ?? 0)) - innerLeft) * progressClamp
                if (cand > offset) {
                    offset = cand
                    matchedSb = sb
                    bandLeft = innerLeft - 58
                    bandRight = innerLeft + 6
                }
            }
        }
        if (!(offset > 0) || !matchedSb)
            return { protrudeOffset: 0, along: baseAlong, span: baseSpan }

        const minY = Number(matchedSb.surface.y ?? 0) + 16
        const maxY = Number(matchedSb.surface.y ?? 0) + Number(matchedSb.surface.height ?? 0) - 16
        if (maxY - minY < 72)
            return { protrudeOffset: 0, along: baseAlong, span: baseSpan }

        const blockers = []
        const obsList = root.popupObstacleRects ?? []
        for (let i = 0; i < obsList.length; ++i) {
            const obs = obsList[i]
            if (!obs || !(obs.width > 0 && obs.height > 0))
                continue
            const ox1 = Number(obs.x ?? 0)
            const ox2 = ox1 + Number(obs.width ?? 0)
            if (ox2 <= bandLeft || ox1 >= bandRight)
                continue
            const oy1 = Math.max(minY, Number(obs.y ?? 0) - 14)
            const oy2 = Math.min(maxY, Number(obs.y ?? 0) + Number(obs.height ?? 0) + 14)
            if (oy2 > oy1)
                blockers.push([oy1, oy2])
        }
        if (blockers.length === 0)
            return { protrudeOffset: offset, along: baseAlong, span: baseSpan }

        blockers.sort((a, b) => a[0] - b[0])
        const freeSegs = []
        let cursor = minY
        for (let i = 0; i < blockers.length; ++i) {
            const bStart = blockers[i][0]
            const bEnd = blockers[i][1]
            if (bStart > cursor + 0.5)
                freeSegs.push([cursor, bStart])
            cursor = Math.max(cursor, bEnd)
        }
        if (maxY > cursor + 0.5)
            freeSegs.push([cursor, maxY])

        for (let i = 0; i < freeSegs.length; ++i) {
            if (baseAlong >= freeSegs[i][0] - 0.5 && baseAlong + baseSpan <= freeSegs[i][1] + 0.5)
                return { protrudeOffset: offset, along: baseAlong, span: baseSpan }
        }

        let bestFull = null
        let bestDist = Infinity
        let largestSeg = null
        let largestLen = 0
        for (let i = 0; i < freeSegs.length; ++i) {
            const s0 = freeSegs[i][0]
            const s1 = freeSegs[i][1]
            const len = s1 - s0
            if (len > largestLen) {
                largestLen = len
                largestSeg = freeSegs[i]
            }
            if (len >= baseSpan) {
                const candidateAlong = Math.max(s0, Math.min(s1 - baseSpan, baseAlong))
                const dist = Math.abs(candidateAlong - baseAlong)
                if (dist < bestDist) {
                    bestDist = dist
                    bestFull = { protrudeOffset: offset, along: candidateAlong, span: baseSpan }
                }
            }
        }
        if (bestFull)
            return bestFull
        if (largestSeg && largestLen >= 96)
            return { protrudeOffset: offset, along: largestSeg[0], span: largestLen }
        return { protrudeOffset: 0, along: baseAlong, span: baseSpan }
    }
    function cavaProtrusionForRecord(rec): real {
        if (root.editing || !rec || rec.kind !== "cava")
            return 0
        return root.cavaAdjustedGeometry(rec).protrudeOffset
    }
    property var measuredExtents: ({})
    property var _measuredExtentsByOrient: ({ h: {}, v: {}, cw: {} })
    property var _lastOrientById: ({})
    property bool _syncingExtents: false
    function _orientBucketForPlacement(p): string {
        if (!p)
            return "h"
        if (p.cornerWrap === true)
            return "cw"
        const rot = Layout.normalizeRotation(p.rotation, p.edge)
        return (rot === 90 || rot === 270) ? "v" : "h"
    }
    function syncExtentsForPlacements(): void {
        const list = root.placements ?? []
        let orientChanged = false
        const nextOrientById = Object.assign({}, root._lastOrientById)
        const nextExtents = Object.assign({}, root.measuredExtents)
        let extentsChanged = false
        const nextByOrient = {
            h: Object.assign({}, root._measuredExtentsByOrient.h ?? {}),
            v: Object.assign({}, root._measuredExtentsByOrient.v ?? {}),
            cw: Object.assign({}, root._measuredExtentsByOrient.cw ?? {})
        }
        let byOrientChanged = false
        let pendingCleaned = null
        for (let i = 0; i < list.length; ++i) {
            const p = list[i]
            if (!p || !p.id)
                continue
            const id = String(p.id)
            const bucket = root._orientBucketForPlacement(p)
            const prevBucket = root._lastOrientById[id]
            if (prevBucket !== undefined && prevBucket !== bucket) {
                if (nextExtents[id] !== undefined && nextByOrient[prevBucket][id] === undefined) {
                    nextByOrient[prevBucket][id] = nextExtents[id]
                    byOrientChanged = true
                }
                const cachedSpan = nextByOrient[bucket][id]
                if (cachedSpan !== undefined) {
                    if (nextExtents[id] !== cachedSpan) {
                        nextExtents[id] = cachedSpan
                        extentsChanged = true
                    }
                } else if (nextExtents[id] !== undefined) {
                    delete nextExtents[id]
                    extentsChanged = true
                }
                if (pendingMeasurements[id] !== undefined && pendingMeasurements[id]?.bucket !== bucket) {
                    if (pendingCleaned === null)
                        pendingCleaned = Object.assign({}, pendingMeasurements)
                    delete pendingCleaned[id]
                }
                orientChanged = true
                nextOrientById[id] = bucket
            } else if (prevBucket === undefined) {
                orientChanged = true
                nextOrientById[id] = bucket
            }
        }
        if (pendingCleaned !== null)
            pendingMeasurements = pendingCleaned
        if (orientChanged)
            root._lastOrientById = nextOrientById
        if (byOrientChanged)
            root._measuredExtentsByOrient = nextByOrient
        if (extentsChanged) {
            root._syncingExtents = true
            try {
                root.measuredExtents = nextExtents
            } finally {
                root._syncingExtents = false
            }
        }
    }
    readonly property var configuredLayoutOptions: Object.assign({},launcherModes,_effectiveDraftOptions ?? Layout.optionsForOutput(Config.options?.abyss?.modules,outputName),{extents:measuredExtents,editing:editing,edgeThickness:AbyssStyle.perimeterThickness,barThickness:AbyssStyle.barThickness,cornerRadius:AbyssStyle.perimeterRadius,legacyBarAutoHide:legacyBarAutoHide,legacyBarAutoHidePushWindows:legacyBarAutoHidePushWindows,legacyDock:Layout.legacyDockSnapshot(Config.options),cavaWidth:Math.max(48,Math.min(480,Number(Config.options?.bar?.cava?.width ?? 120))),cavaHeight:Math.max(10,Math.min(30,Number(Config.options?.bar?.cava?.height ?? 22))),mediaWidth:Math.max(120,Math.min(320,Number(Config.options?.bar?.media?.width ?? 180)))})
    readonly property var layoutOptions: Object.assign({},configuredLayoutOptions,
        widthMorphActive ? {_widthFrame:presentedFrame} : {})
    property var targetFrame: null
    property var fromFrame: null
    property real widthProgress: 1
    property bool frameReady: false
    property string widthModeKey: ""
    property string detachedModeKey: ""
    property string widthContextKey: ""
    readonly property bool widthMorphActive: fromFrame!==null && widthProgress<1
    property bool _anyModuleAnimating: false
    function _syncModuleMotionState(): void {
        let active = false
        for (let i = 0; i < modules.count; ++i) {
            const item = modules.itemAt(i)
            if (item && !item._destroyed && (item.autoHideAnimating || item.placementAnimating)) {
                active = true
                break
            }
        }
        if (root._anyModuleAnimating !== active)
            root._anyModuleAnimating = active
    }
    readonly property bool motionActive: widthMorphActive || _anyModuleAnimating
    readonly property var presentedFrame: widthMorphActive
        ? Layout.widthFrameBetween(fromFrame,targetFrame,widthProgress) : targetFrame
    readonly property var presentedLayoutRecords: presentedFrame?.records ?? layoutRecords
    function captureWidthFrame(): var {
        return Object.assign({},presentedFrame,{
            records:renderedRecords,
            deformations:deformations,
            morphDeformations:presentedFrame?.morphDeformations ?? deformations
        })
    }
    function _clearBulkLayoutReset(): void {
        root._bulkLayoutResetting = false
    }
    property bool _bulkLayoutResetting: false
    property string _lastWidthFrameSig: ""
    function _widthFrameSignature(frame): string {
        if (!frame)
            return ""
        const rectSig = r => r
            ? (Math.round((Number(r.x) || 0) * 4) + "," + Math.round((Number(r.y) || 0) * 4)
                + "," + Math.round((Number(r.width) || 0) * 4) + "," + Math.round((Number(r.height) || 0) * 4))
            : ""
        const insetSig = ins => ins
            ? (Math.round((Number(ins.top) || 0) * 4) + "," + Math.round((Number(ins.right) || 0) * 4)
                + "," + Math.round((Number(ins.bottom) || 0) * 4) + "," + Math.round((Number(ins.left) || 0) * 4))
            : ""
        const opt = frame.options ?? ({})
        const edgeMapSig = (m, defVal) => {
            const o = m ?? ({})
            return String(o.top ?? defVal) + "," + String(o.right ?? defVal)
                + "," + String(o.bottom ?? defVal) + "," + String(o.left ?? defVal)
        }
        let sig = "O:" + Math.round((Number(opt.gap) || 0) * 4)
            + ":" + Math.round((Number(opt.size) || 1) * 100)
            + ":" + (opt.legacyBarAutoHide ? 1 : 0)
            + "|ej:" + edgeMapSig(opt.edgeJoinModules, false)
            + "|er:" + edgeMapSig(opt.edgeModuleRadii, -1)
            + "|ez:" + edgeMapSig(opt.edgeRoundZeroCorners, false)
            + "|ex:" + edgeMapSig(opt.singleModuleExpansion, "edge")
            + "|es:" + edgeMapSig(opt.edgeSizes, 1)
            + "|pi:" + insetSig(frame.paintInsets)
            + "|ri:" + insetSig(frame.reservationInsets)
        const settingsSig = s => {
            if (!s || typeof s !== "object")
                return ""
            let out = ""
            const keys = Object.keys(s)
            for (let ki = 0; ki < keys.length; ++ki) {
                const k = keys[ki]
                const v = s[k]
                out += (ki > 0 ? "," : "") + k + "=" + (Array.isArray(v) ? v.join(";") : String(v ?? ""))
            }
            return out
        }
        const recs = frame.records ?? []
        sig += "#R" + recs.length
        for (let i = 0; i < recs.length; ++i) {
            const r = recs[i]
            if (!r) continue
            sig += "|" + String(r.id) + ":" + String(r.edge) + ":" + String(r.alignment ?? "")
                + ":" + Math.round((Number(r.along) || 0) * 4)
                + ":" + Math.round((Number(r.span) || 0) * 4)
                + ":" + Math.round((Number(r.depth) || 0) * 4)
                + ":" + rectSig(r.content)
                + ":" + Math.round((Number(r.padStart) || 0) * 4)
                + ":" + Math.round((Number(r.padEnd) || 0) * 4)
                + ":" + Math.round((Number(r.soloPadStart) || 0) * 4)
                + ":" + Math.round((Number(r.soloPadEnd) || 0) * 4)
                + ":" + (r.detached ? 1 : 0) + (r.cornerWrap ? 1 : 0) + (r.joinCorner ? 1 : 0)
                + (r.compact ? 1 : 0) + (r.showIcon === false ? 0 : 1)
                + (r.autoHide ? 1 : 0) + (r.autoHidePushWindows ? 1 : 0)
                + (r.locked ? 1 : 0) + (r.ungrouped ? 1 : 0) + (r.enabled === false ? 0 : 1)
                + ":" + String(r.capacityConflict ?? "") + ":" + String(r.lockConflict ?? "")
                + ":" + String(r.rotation ?? "") + ":" + String(r.islandClusterKey ?? "") + ":" + String(r.groupId ?? "")
                + ":" + String(r.wrapCorner ?? "") + ":" + Math.round((Number(r.cornerSlide ?? 0.5)) * 1000) + ":" + String(r.cavaStyle ?? "") + ":" + String(r.detachedShape ?? "")
                + ":" + Math.round((Number(r.radius) || 0) * 2)
                + ":" + Math.round((Number(r.detachedRadius) || 0) * 2)
                + ":" + Math.round((Number(r.influence) || 1) * 100)
                + ":" + Math.round((Number(r.lockScale) || 1) * 100)
                + ":" + Math.round((Number(r.wrapArmH) || 0) * 2) + ":" + Math.round((Number(r.wrapArmV) || 0) * 2)
                + ":" + rectSig(r.wrapHorizontalRect) + ":" + rectSig(r.wrapVerticalRect)
                + ":" + settingsSig(r.settings)
        }
        const defs = frame.deformations ?? []
        sig += "#D" + defs.length
        for (let i = 0; i < defs.length; ++i) {
            const d = defs[i]
            if (!d) continue
            sig += "|" + String(d.ownerId ?? "") + ":" + String(d.edge) + ":" + String(d.joinedEdge ?? "")
                + ":" + (d.cornerWrap ? 1 : 0) + (d.roundZeroCorners ? 1 : 0) + (d.outerRound ? 1 : 0)
                + ":" + String(d.wrapCorner ?? "")
                + ":" + Math.round((Number(d.along) || 0) * 4) + ":" + Math.round((Number(d.span) || 0) * 4)
                + ":" + Math.round((Number(d.depth) || 0) * 4) + ":" + Math.round((Number(d.radius ?? -1)) * 2)
                + ":" + Math.round((Number(d.progress ?? 1)) * 100)
                + ":" + rectSig(d.surface) + ":" + rectSig(d.wrapHorizontalRect) + ":" + rectSig(d.wrapVerticalRect)
        }
        return sig
    }
    function refreshWidthFrame(): void {
        if(width<=0 || height<=0)return
        root.syncExtentsForPlacements()
        const frameOpts = Object.assign({}, configuredLayoutOptions, {
            revealProgressById: root.autoHideProgressById,
            autoHideRevealedById: root.autoHideRevealedById
        })
        const next=Layout.widthFrame(activePlacements,width,height,frameOpts,
            Appearance.fontSizeScale,AbyssStyle.barThickness,AbyssStyle.neckRadius,
            AbyssStyle.perimeterRadius+AbyssStyle.neckRadius+AbyssStyle.connectionDepth+32)
        const affects = configuredLayoutOptions.edgeWidthAffectsModules
        const key = (affects?.top !== false ? "1" : "0")
            + (affects?.right !== false ? "1" : "0")
            + (affects?.bottom !== false ? "1" : "0")
            + (affects?.left !== false ? "1" : "0")
        const list = activePlacements ?? []
        let structureSig = ""
        let detachedSig = ""
        for (let i = 0; i < list.length; ++i) {
            const p = list[i]
            if (!p) continue
            structureSig += (structureSig.length > 0 ? "," : "")
                + String(p.id) + ":" + String(p.edge) + ":"
                + (p.cornerWrap === true ? "1" : "0") + ":"
                + String(Layout.normalizeRotation(p.rotation, p.edge)) + ":"
                + String(p.groupId ?? "")
            detachedSig += (detachedSig.length > 0 ? "," : "")
                + String(p.id) + ":" + (p.detached === true ? "1" : "0")
        }
        const snapToken = Number(configuredLayoutOptions?._snapToken ?? 0)
        const contextKey = outputName + "|" + edge + "|" + width + "|" + height + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "top") + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "right") + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "bottom") + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "left") + "|"
            + (root.editing ? "E" : "N") + "|" + snapToken + "|" + structureSig
        const hadContext = widthContextKey.length > 0
        const sameContext=contextKey===widthContextKey
        const detachedChanged = hadContext && sameContext && detachedModeKey.length > 0 && detachedSig !== detachedModeKey
        widthContextKey=contextKey
        const nextSig = root._widthFrameSignature(next)
        if (targetFrame !== null && sameContext && key === widthModeKey && !detachedChanged && !widthMorphActive
                && nextSig === root._lastWidthFrameSig) {
            return
        }
        root._lastWidthFrameSig = nextSig
        if (hadContext && !sameContext) {
            root._bulkLayoutResetting = true
            for (let i = 0; i < modules.count; ++i)
                modules.itemAt(i)?.snapPlacementMotion()
            Qt.callLater(root._clearBulkLayoutReset)
        }
        if((widthMorphActive || (root.editing && root.draggedIds.length > 0)) && sameContext && key===widthModeKey && !detachedChanged) {
            targetFrame=next
            return
        }
        const canAnimateMorph = frameReady && Config.ready && visible && AbyssStyle.motionEnabled && targetFrame !== null && sameContext
            && !(configuredLayoutOptions?._sliderDragging === true)
        const animateWidth = canAnimateMorph && !root._fadeOnlyPowerProfile && key !== widthModeKey
        const animate = animateWidth || (canAnimateMorph && detachedChanged)
        const previous=animate ? captureWidthFrame() : null
        widthMotion.stop()
        widthModeKey=key
        detachedModeKey=detachedSig
        if(animate){
            widthMotion.duration = (detachedChanged && !animateWidth)
                ? (root._fadeOnlyPowerProfile ? 150 : Math.max(240, AbyssStyle.motionNormal))
                : AbyssStyle.motionNormal
            fromFrame=previous;widthProgress=0;targetFrame=next;widthMotion.restart()
        }
        else {fromFrame=null;widthProgress=1;targetFrame=next}
    }
    function finishWidthMorph(): void {
        if(widthMorphActive){widthMotion.complete();widthProgress=1;fromFrame=null}
    }
    NumberAnimation {
        id:widthMotion;target:root;property:"widthProgress";from:0;to:1
        duration:AbyssStyle.motionNormal;easing.type:Easing.OutCubic
        onFinished:root.fromFrame=null
    }
    onConfiguredLayoutOptionsChanged: if (!_syncingExtents) refreshWidthFrame()
    onWidthChanged:refreshWidthFrame()
    onHeightChanged:refreshWidthFrame()
    onVisibleChanged:if(!visible)finishWidthMorph()
    Connections {
        target:Appearance
        function onAnimationsEnabledChanged(){if(!Appearance.animationsEnabled)root.finishWidthMorph()}
        function onFontSizeScaleChanged(){
            for (let i = 0; i < modules.count; ++i)
                modules.itemAt(i)?.syncMeasuredSpan()
            root.refreshWidthFrame()
        }
    }
    Connections {
        target:AbyssStyle
        function onMotionEnabledChanged(){if(!AbyssStyle.motionEnabled)root.finishWidthMorph()}
    }
    property var pendingMeasurements: ({})
    property bool measurementQueued: false
    function _flushPendingMeasurements(): void {
        if (typeof root === "undefined" || !root)
            return
        root.measurementQueued = false
        const next = Object.assign({}, root.measuredExtents)
        let anyChanged = false
        const nextByOrient = {
            h: Object.assign({}, root._measuredExtentsByOrient.h ?? {}),
            v: Object.assign({}, root._measuredExtentsByOrient.v ?? {}),
            cw: Object.assign({}, root._measuredExtentsByOrient.cw ?? {})
        }
        let byOrientChanged = false
        const keys = Object.keys(root.pendingMeasurements)
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i]
            const item = root.pendingMeasurements[k]
            const p = (root.placements ?? []).find(pl => pl && String(pl.id) === k)
            const b = p ? root._orientBucketForPlacement(p) : item.bucket
            if (item.bucket === b) {
                if (next[k] !== item.span) {
                    next[k] = item.span
                    anyChanged = true
                }
                const bMap = nextByOrient[b]
                if (bMap && (bMap[k] === undefined || Math.abs(bMap[k] - item.span) >= 0.05)) {
                    bMap[k] = item.span
                    byOrientChanged = true
                }
            }
        }
        root.pendingMeasurements = {}
        if (byOrientChanged)
            root._measuredExtentsByOrient = nextByOrient
        if (anyChanged)
            root.measuredExtents = next
    }
    function measure(id, span, orient = ""): void {
        if (!Number.isFinite(span))
            return
        const key = String(id)
        const placement = (root.placements ?? []).find(p => p && String(p.id) === key)
        const currentBucket = placement ? root._orientBucketForPlacement(placement) : (orient || "h")
        if (orient.length > 0 && orient !== currentBucket)
            return
        const bucketMap = root._measuredExtentsByOrient[currentBucket] ?? ({})
        const curBucketSpan = bucketMap[key]
        const pendingItem = pendingMeasurements[key]
        const queuedSpan = (pendingItem && pendingItem.bucket === currentBucket) ? pendingItem.span : undefined
        const activeSpan = root.measuredExtents[key]
        const baseline = queuedSpan !== undefined ? queuedSpan : (activeSpan !== undefined ? activeSpan : -1)
        if (Math.abs(baseline - span) < 0.05) {
            if (queuedSpan === undefined && curBucketSpan === undefined) {
                const nextBucketMap = Object.assign({}, bucketMap, { [key]: span })
                root._measuredExtentsByOrient = Object.assign({}, root._measuredExtentsByOrient, { [currentBucket]: nextBucketMap })
            }
            return
        }
        pendingMeasurements = Object.assign({}, pendingMeasurements, { [key]: { span: span, bucket: currentBucket } })
        if (measurementQueued)
            return
        measurementQueued = true
        Qt.callLater(root._flushPendingMeasurements)
    }
    readonly property bool vertical: edge === "left" || edge === "right"
    signal popupRequested(string kind, string edge, real along)
    signal popupHoveredRequested(string kind, string edge, real along)
    signal popupHoverStateChanged(string kind, string edge, real along, bool hovered)
    signal interaction(string edge, real along, real span, real strength)
    signal layoutRepairRequested()
    signal notesEditorFocusChanged(string outputName, bool focused)
    readonly property var zones: Geometry.barZones(
        (root.vertical ? Config.options?.bar?.verticalLayout : Config.options?.bar?.layout) ?? {},
        root.vertical, Config.options?.bar?.modules ?? {})
    readonly property var placements: {
        void Config.revision
        return _effectiveDraftPlacements ?? Layout.resolve(
            Config.options?.abyss?.modules,
            outputName,
            Layout.seed(zones,edge,width,height),
            Layout.legacyDockSnapshot(Config.options))
    }
    readonly property var activePlacements: Layout.livePlacements(
        placements,launcherModes,editing)
    readonly property var fallbackLayoutRecords: Layout.geometry(activePlacements,width,height,configuredLayoutOptions,Appearance.fontSizeScale)
    readonly property var layoutRecords: targetFrame?.records ?? fallbackLayoutRecords
    function _canUseLiveItemGeometry(record, item): bool {
        if (!item || root._bulkLayoutResetting)
            return false
        if (item.attachedEdge !== record.edge || item.vertical !== (record.vertical === true))
            return false
        if (record.kind !== "cava" && (Math.abs(item.width - record.content.width) > 0.5 || Math.abs(item.height - record.content.height) > 0.5))
            return false
        return true
    }
    readonly property var baseRenderedRecords: {
        const revision=root.revision
        return presentedLayoutRecords.map(record=>{
            if(record.cornerWrap===true)return record
            if(!root.editing && record.kind==="cava")return record
            const item=itemForId(record.id)
            if(!_canUseLiveItemGeometry(record, item))return record
            return Object.assign({},record,{along:record.vertical ? item.y : item.x,
                content:{x:item.x,y:item.y,width:item.width,height:item.height}})
        })
    }
    readonly property var renderedRecords: {
        const revision=root.revision
        return presentedLayoutRecords.map(record=>{
            if(record.cornerWrap===true)return record
            const item=itemForId(record.id)
            if(!root.editing && record.kind==="cava" && record.detached !== true) {
                const adj=root.cavaAdjustedGeometry(record)
                const liveCava = (item && !root._bulkLayoutResetting && item.attachedEdge === record.edge && item.vertical === (record.vertical === true)) ? item : null
                const along=liveCava ? (record.vertical ? liveCava.y : liveCava.x) : adj.along
                const span=liveCava ? (record.vertical ? liveCava.height : liveCava.width) : adj.span
                const content=liveCava
                    ? {x:liveCava.x,y:liveCava.y,width:liveCava.width,height:liveCava.height}
                    : Object.assign({},record.content,record.vertical ? {y:adj.along,height:adj.span} : {x:adj.along,width:adj.span})
                return adj.protrudeOffset > 0
                    ? Object.assign({},record,{along:along,span:span,content:content,protrudeOffset:adj.protrudeOffset})
                    : Object.assign({},record,{along:along,span:span,content:content})
            }
            if(!_canUseLiveItemGeometry(record, item))return record
            return Object.assign({},record,{along:record.vertical ? item.y : item.x,
                content:{x:item.x,y:item.y,width:item.width,height:item.height}})
        })
    }
    property var inputRegions: []
    property int revision: 0
    // Optional local expansion shares the output field; it has no extra painter.
    readonly property var capacityNotices: editing ? [] : Layout.capacityNotices(layoutRecords,width,height,Appearance.fontSizeScale)
    readonly property var _deformationsOptions: root.editing
        ? Object.assign({}, targetFrame?.options ?? configuredLayoutOptions, {
            animateEditReveal: !root._fadeOnlyPowerProfile,
            revealProgressById: root._fadeOnlyPowerProfile ? ({}) : root.autoHideProgressById,
            autoHideRevealedById: root.autoHideRevealedById
        })
        : Object.assign({}, targetFrame?.options ?? configuredLayoutOptions, {
            revealProgressById: root._fadeOnlyPowerProfile ? root._discreteAutoHideRevealProgressById : root.autoHideProgressById,
            autoHideRevealedById: root.autoHideRevealedById,
            fullscreenRevealProgress: root._fadeOnlyPowerProfile ? 1 : root.fullscreenRevealProgress
        })
    readonly property var _clearanceOptions: root.editing
        ? (targetFrame?.options ?? configuredLayoutOptions)
        : Object.assign({}, targetFrame?.options ?? configuredLayoutOptions, {
            revealProgressById: root._discreteAutoHideRevealProgressById,
            autoHideRevealedById: root.autoHideRevealedById
        })
    readonly property var clearanceDeformations: (widthMorphActive ? presentedFrame.deformations : (root.editing ? deformations : Layout.localSurfaces(baseRenderedRecords.concat(capacityNotices),width,height,root._clearanceOptions,Appearance.fontSizeScale,AbyssStyle.barThickness)))
        .concat(Layout.detachedClearanceRecords(baseRenderedRecords.filter(r => root._isRecordOrRetainedVisible(r) && (root.editing || !Layout.effectiveModuleAutoHide(r, root.legacyBarAutoHide) || Boolean(root.autoHideRevealedById[r.id]))), width, height, root._clearanceOptions))
    readonly property var deformations: widthMorphActive ? presentedFrame.deformations : Layout.localSurfaces(renderedRecords.concat(capacityNotices),width,height,root._deformationsOptions,Appearance.fontSizeScale,AbyssStyle.barThickness)

    property var moduleIds: []
    property var _itemById: ({})
    ListModel { id: moduleIdsModel }
    property var hoveredModuleKinds: ({})
    property var hoveredModuleIds: ({})
    function setModuleKindHovered(kind, hovered): void {
        if (!kind) return
        const current = Boolean(hoveredModuleKinds[kind])
        if (current === Boolean(hovered)) return
        const next = Object.assign({}, hoveredModuleKinds)
        if (hovered) next[kind] = true
        else delete next[kind]
        hoveredModuleKinds = next
    }
    function setModuleIdHovered(id, hovered): void {
        if (!id) return
        const current = Boolean(hoveredModuleIds[id])
        if (current === Boolean(hovered)) return
        const next = Object.assign({}, hoveredModuleIds)
        if (hovered) next[id] = true
        else delete next[id]
        hoveredModuleIds = next
    }
    function _isRecordOrRetainedVisible(record): bool {
        if (root.editing) return true
        const it = root.itemForId(record.id)
        if (!it) return true
        return Boolean(it.contentAvailable || it._conditionalRetainingClose)
    }
    readonly property var joinedStaticGroups: {
        const _rev = root.revision
        return Layout.moduleGroups(
            presentedLayoutRecords.filter(r => root._isRecordOrRetainedVisible(r)),
            width,
            height,
            Object.assign({}, targetFrame?.options ?? configuredLayoutOptions, { ignoreReveal: true })
        )
    }
    readonly property var joinedStaticPeersById: {
        const map = {}
        for (const grp of root.joinedStaticGroups) {
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = grp.memberIds ?? []
        }
        return map
    }
    readonly property var joinedIslandStaticGroups: root.joinedStaticGroups.filter(g => g.detached === true)
    readonly property var joinedIslandStaticPeersById: {
        const map = {}
        for (const grp of root.joinedIslandStaticGroups) {
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = grp.memberIds ?? []
        }
        return map
    }
    readonly property var joinedMixedIslandMemberIds: {
        const map = {}
        for (const grp of root.joinedIslandStaticGroups) {
            if (!grp?.hasAlwaysVisible || !grp?.hasAutoHidden)
                continue
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = true
        }
        return map
    }
    readonly property var joinedSoloAnchorIslandMemberIds: {
        const map = {}
        for (const grp of root.joinedIslandStaticGroups) {
            if (Number(grp?.alwaysVisibleCount ?? 0) !== 1 || !grp?.hasAutoHidden)
                continue
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = true
        }
        return map
    }
    readonly property int mixedIslandExpandDurationMs: !AbyssStyle.motionEnabled
        ? 0
        : (root._fadeOnlyPowerProfile
            ? 150
            : Math.max(360, Math.round(AbyssStyle.motionNormal * 1.65)))
    readonly property int soloAnchorIslandExpandDurationMs: !AbyssStyle.motionEnabled
        ? 0
        : (root._fadeOnlyPowerProfile
            ? 150
            : Math.max(450, Math.round(AbyssStyle.motionNormal * 2.0)))
    function _joinedPeerDirectHeld(id): bool {
        const peers = root.joinedStaticPeersById[id] ?? []
        if (peers.length < 2)
            return false
        for (let i = 0; i < peers.length; ++i) {
            const pid = peers[i]
            if (!pid || pid === id)
                continue
            if (Boolean(root.autoHideTriggerHoveredById[pid])
                    || Boolean(root.autoHideHoveredById[pid])
                    || Boolean(root.hoveredModuleIds[pid]))
                return true
            const pItem = root.itemForId(pid)
            if (pItem && !pItem._destroyed && (pItem.autoHidePopupHeld || pItem.autoHideFloatingBodyHeld))
                return true
        }
        return false
    }
    readonly property var joinedIslandLayoutGroups: {
        const _rev = root.revision
        return Layout.detachedIslandGroups(
            presentedLayoutRecords.filter(r => root._isRecordOrRetainedVisible(r)),
            width,
            height,
            root._deformationsOptions
        )
    }
    readonly property var joinedAttachedMemberMap: {
        const map = {}
        for (const grp of root.joinedStaticGroups) {
            if (grp.detached === true) continue
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = grp
        }
        return map
    }
    readonly property var joinedIslandMemberMap: {
        const map = {}
        for (const grp of root.joinedIslandLayoutGroups) {
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = grp
        }
        return map
    }
    readonly property var joinedIslandPaintGroups: Layout.detachedIslandGroups(
        renderedRecords.filter(r => root._isRecordOrRetainedVisible(r)),
        width,
        height,
        root._deformationsOptions
    )
    readonly property var joinedIslandPaintMap: {
        const map = {}
        for (const grp of root.joinedIslandPaintGroups)
            map[grp.stableKey || grp.key] = grp
        return map
    }
    readonly property var joinedIslandPaintMemberMap: {
        const map = {}
        for (const grp of root.joinedIslandPaintGroups) {
            for (const memberId of (grp.memberIds ?? []))
                map[memberId] = grp
        }
        return map
    }
    property var joinedIslandKeys: []
    ListModel { id: joinedIslandKeysModel }
    function syncJoinedIslandKeys(): void {
        const next = root.joinedIslandPaintGroups.map(g => String(g.stableKey || g.key))
        const nextSet = {}
        for (let i = 0; i < next.length; ++i)
            nextSet[next[i]] = true
        let changed = false
        for (let i = joinedIslandKeysModel.count - 1; i >= 0; --i) {
            const curKey = String(joinedIslandKeysModel.get(i).groupKey)
            if (!nextSet[curKey]) {
                joinedIslandKeysModel.remove(i)
                changed = true
            }
        }
        const presentSet = {}
        for (let i = 0; i < joinedIslandKeysModel.count; ++i)
            presentSet[String(joinedIslandKeysModel.get(i).groupKey)] = true
        for (let i = 0; i < next.length; ++i) {
            if (!presentSet[next[i]]) {
                joinedIslandKeysModel.append({ groupKey: next[i] })
                presentSet[next[i]] = true
                changed = true
            }
        }
        if (changed || joinedIslandKeys.length !== joinedIslandKeysModel.count) {
            const synced = []
            for (let i = 0; i < joinedIslandKeysModel.count; ++i)
                synced.push(String(joinedIslandKeysModel.get(i).groupKey))
            joinedIslandKeys = synced
        }
    }
    onJoinedIslandPaintGroupsChanged: syncJoinedIslandKeys()
    function syncModuleIds(): void {
        const next = root.deferModules ? [] : activePlacements.filter(p => p.enabled).map(p => String(p.id))
        const nextSet = {}
        for (let i = 0; i < next.length; ++i)
            nextSet[next[i]] = true
        let changed = false
        for (let i = moduleIdsModel.count - 1; i >= 0; --i) {
            const curId = String(moduleIdsModel.get(i).moduleId)
            if (!nextSet[curId]) {
                moduleIdsModel.remove(i)
                changed = true
            }
        }
        const presentSet = {}
        for (let i = 0; i < moduleIdsModel.count; ++i)
            presentSet[String(moduleIdsModel.get(i).moduleId)] = true
        for (let i = 0; i < next.length; ++i) {
            if (!presentSet[next[i]]) {
                moduleIdsModel.append({ moduleId: next[i] })
                presentSet[next[i]] = true
                changed = true
            }
        }
        if (changed || moduleIds.length !== moduleIdsModel.count) {
            const synced = []
            for (let i = 0; i < moduleIdsModel.count; ++i)
                synced.push(String(moduleIdsModel.get(i).moduleId))
            moduleIds = synced
            Qt.callLater(root._resyncAutoHideStateFromDelegates)
        }
        syncExtentsForPlacements()
        syncAutoHideModuleIds()
        if (Boolean(configuredLayoutOptions?.editing) === root.editing)
            refreshWidthFrame()
    }
    onDeferModulesChanged: syncModuleIds()
    onEditingChanged: {
        if (!editing) {
            const snapInstant = !AbyssStyle.motionEnabled || !Appearance.animationsEnabled
            if (snapInstant)
                root._exitingEditSnap = true
            for (let i = 0; i < modules.count; ++i)
                modules.itemAt(i)?.snapAutoHideFromEditExit?.()
            root._resyncAutoHideStateFromDelegates()
            Qt.callLater(() => {
                if (typeof root === "undefined" || !root)
                    return
                root._exitingEditSnap = false
                root._resyncAutoHideStateFromDelegates()
                if (!root.editing) {
                    for (let i = 0; i < modules.count; ++i)
                        modules.itemAt(i)?.invalidateInputRegion()
                }
            })
        } else {
            root._exitingEditSnap = false
            Qt.callLater(root._resyncAutoHideStateFromDelegates)
        }
        syncAutoHideModuleIds()
    }
    function itemForId(id): var {
        const mapped = root._itemById[String(id)]
        if (mapped && !mapped._destroyed)
            return mapped
        const idx = moduleIds.indexOf(String(id))
        return idx >= 0 ? modules.itemAt(idx) : null
    }
    onActivePlacementsChanged: syncModuleIds()
    Component.onCompleted: {syncModuleIds();syncJoinedIslandKeys();frameReady=true}
    Repeater {
        id: joinedIslands
        model: joinedIslandKeysModel
        delegate: Item {
            id: joinedIslandDelegate
            objectName: "abyssJoinedIslandSurface"
            z: -1
            required property string groupKey
            readonly property string modelData: groupKey
            readonly property var groupData: root.joinedIslandPaintMap[modelData] ?? null
            readonly property bool active: groupData !== null && width > 0 && height > 0
            readonly property bool isCornerWrap: Boolean(groupData?.cornerWrap)
            readonly property string shape: isCornerWrap ? "cornerWrap" : "pill"
            readonly property string wrapCorner: String(groupData?.wrapCorner ?? "topLeft")
            readonly property real wrapThickness: Number(groupData?.wrapThickness ?? (32 * Appearance.fontSizeScale))
            readonly property real wrapThicknessH: Number(groupData?.wrapThicknessH ?? wrapThickness)
            readonly property real wrapThicknessV: Number(groupData?.wrapThicknessV ?? wrapThickness)
            readonly property real wrapArcRadius: Number(groupData?.wrapArcRadius ?? 22)
            readonly property bool hovered: (groupData?.memberIds ?? []).some(id => Boolean(root.hoveredModuleIds[id]))
            readonly property bool mixedReveal: Boolean(groupData?.mixedReveal)
            readonly property bool hasAlwaysVisible: Boolean(groupData?.hasAlwaysVisible)
            readonly property real revealProgress: Number(groupData?.progress ?? 1)
            readonly property real detachMorph: groupData?.detachMorph !== undefined ? Number(groupData.detachMorph) : 1
            property bool _liquidSuppressedForCycle: root.suppressLiquidMorph
            readonly property bool _revealProgressInFlight: revealProgress > 0.005 && revealProgress < 0.995
            Connections {
                target: root
                function onSuppressLiquidMorphChanged(): void {
                    if (root.suppressLiquidMorph)
                        joinedIslandDelegate._liquidSuppressedForCycle = true
                    else if (!joinedIslandDelegate._revealProgressInFlight)
                        joinedIslandDelegate._liquidSuppressedForCycle = false
                }
            }
            on_RevealProgressInFlightChanged: {
                if (!joinedIslandDelegate._revealProgressInFlight && !root.suppressLiquidMorph)
                    joinedIslandDelegate._liquidSuppressedForCycle = false
            }
            readonly property bool liquidEnvSupported: !root.suppressLiquidMorph
                && !joinedIslandDelegate._liquidSuppressedForCycle
                && root._islandLiquidAllowed
                && Appearance.animationsEnabled
                && AbyssStyle.motionEnabled
                && Appearance.effectsEnabled
                && !Boolean(Appearance.gameModeMinimal)
                && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                && GraphicsInfo.api !== GraphicsInfo.Software
                && GraphicsInfo.api !== GraphicsInfo.Null
            readonly property bool liquidTargetOpen: (groupData?.memberIds ?? []).every(id => root.itemForId(id)?.islandRevealTargetOpen !== false)
            readonly property bool liquidActive: liquidEnvSupported
                && !hasAlwaysVisible
                && !mixedReveal
                && Boolean(joinedIslandLiquidLoader.item?.shaderReady)
                && active
                && revealProgress > 0.005 && revealProgress < 0.995
            x: Number(groupData?.x ?? 0)
            y: Number(groupData?.y ?? 0)
            width: Number(groupData?.width ?? 0)
            height: Number(groupData?.height ?? 0)
            readonly property string _groupEdge: String(groupData?.edge ?? root.edge)
            transform: Translate {
                x: root._fullscreenSlideFrac <= 0.0001 ? 0
                    : (joinedIslandDelegate._groupEdge === "left"
                        ? -root._fullscreenSlideFrac * (joinedIslandDelegate.x + joinedIslandDelegate.width + 24)
                        : (joinedIslandDelegate._groupEdge === "right"
                            ? root._fullscreenSlideFrac * (root.width - joinedIslandDelegate.x + 24)
                            : 0))
                y: root._fullscreenSlideFrac <= 0.0001 ? 0
                    : (joinedIslandDelegate._groupEdge === "top"
                        ? -root._fullscreenSlideFrac * (joinedIslandDelegate.y + joinedIslandDelegate.height + 24)
                        : (joinedIslandDelegate._groupEdge === "bottom"
                            ? root._fullscreenSlideFrac * (root.height - joinedIslandDelegate.y + 24)
                            : 0))
            }
            visible: active && revealProgress > 0.001 && root.fullscreenRevealProgress > 0.001

            AbyssDetachedIslandSurface {
                id: joinedIslandBody
                objectName: "abyssJoinedIslandBody"
                anchors.fill: parent
                active: joinedIslandDelegate.visible
                shape: joinedIslandDelegate.shape
                wrapCorner: joinedIslandDelegate.wrapCorner
                wrapThickness: joinedIslandDelegate.wrapThickness
                wrapThicknessH: joinedIslandDelegate.wrapThicknessH
                wrapThicknessV: joinedIslandDelegate.wrapThicknessV
                wrapArcRadius: joinedIslandDelegate.wrapArcRadius
                hovered: joinedIslandDelegate.hovered
                revealProgress: 1
                morphProgress: Math.max(0, Math.min(1, joinedIslandDelegate.detachMorph))
                screenX: joinedIslandDelegate.x
                screenY: joinedIslandDelegate.y
                screenWidth: Math.max(1, root.width)
                screenHeight: Math.max(1, root.height)
                readonly property bool _useSharedBackdrop: root.liquidController !== null
                    && Boolean(root.liquidController.sharedFrostedBackdropReady)
                    && root.liquidController.sharedFrostedBackdropTex !== null
                    && root.liquidController.sharedFrostedWallpaperUrl === joinedIslandBody.wallpaperUrl
                    && Math.abs(Number(root.liquidController.sharedFrostedBlurAmount ?? -1) - joinedIslandBody.backdropBlurAmount) < 0.001
                externalBackdropTex: _useSharedBackdrop ? root.liquidController.sharedFrostedBackdropTex : null
                externalBackdropReady: _useSharedBackdrop
                liquidBridges: {
                    if (joinedIslandDelegate.isCornerWrap && joinedIslandDelegate.groupData) {
                        const gd = joinedIslandDelegate.groupData
                        const out = []
                        const addRectBridges = rect => {
                            if (!rect || !(Number(rect.width) > 0 && Number(rect.height) > 0))
                                return
                            const hits = root.liquidBridgesForRect(rect.x, rect.y, rect.width, rect.height)
                            for (let i = 0; i < hits.length && out.length < 2; ++i) {
                                if (out.indexOf(hits[i]) < 0)
                                    out.push(hits[i])
                            }
                        }
                        addRectBridges(gd.wrapHorizontalRect)
                        addRectBridges(gd.wrapVerticalRect)
                        return out
                    }
                    return root.liquidBridgesForRect(
                        joinedIslandDelegate.x, joinedIslandDelegate.y,
                        joinedIslandDelegate.width, joinedIslandDelegate.height)
                }
                liquidBridge: liquidBridges.length > 0 ? liquidBridges[0] : null
                opacity: (joinedIslandDelegate.liquidActive
                    ? 1.0
                    : Math.max(0, Math.min(1, joinedIslandDelegate.revealProgress)))
                    * (joinedIslandDelegate.detachMorph >= 0.999 ? 1.0 : Math.min(1.0, joinedIslandDelegate.detachMorph * 1.55))
                scale: (!joinedIslandDelegate.liquidActive && !root._fadeOnlyPowerProfile && joinedIslandDelegate.revealProgress < 0.999)
                    ? (0.86 + 0.14 * Math.max(0, Math.min(1, joinedIslandDelegate.revealProgress)))
                    : 1.0
            }

            Loader {
                id: joinedIslandLiquidLoader
                objectName: "abyssJoinedIslandLiquidLoader"
                x: -16
                y: -16
                width: joinedIslandDelegate.width + 32
                height: joinedIslandDelegate.height + 32
                active: joinedIslandDelegate.liquidEnvSupported
                    && !joinedIslandDelegate.hasAlwaysVisible
                    && !joinedIslandDelegate.mixedReveal
                asynchronous: false
                z: 1
                sourceComponent: Component {
                    AbyssFloatingLiquidPopup {
                        anchors.fill: parent
                        active: joinedIslandDelegate.liquidActive
                        contentItem: joinedIslandBody
                        morphMode: joinedIslandDelegate.isCornerWrap ? 2 : 1
                        edge: String(joinedIslandDelegate.groupData?.edge ?? root.edge)
                        cardRect: Qt.rect(16, 16, Math.max(1, joinedIslandDelegate.width), Math.max(1, joinedIslandDelegate.height))
                        contentRect: Qt.rect(16, 16, Math.max(1, joinedIslandDelegate.width), Math.max(1, joinedIslandDelegate.height))
                        sourceRect: joinedIslandDelegate.isCornerWrap
                            ? Qt.rect(
                                16 + ((joinedIslandDelegate.wrapCorner === "topRight" || joinedIslandDelegate.wrapCorner === "bottomRight")
                                    ? Math.max(0, joinedIslandDelegate.width - joinedIslandDelegate.wrapThicknessV * 0.5)
                                    : joinedIslandDelegate.wrapThicknessV * 0.5),
                                16 + ((joinedIslandDelegate.wrapCorner === "bottomLeft" || joinedIslandDelegate.wrapCorner === "bottomRight")
                                    ? Math.max(0, joinedIslandDelegate.height - joinedIslandDelegate.wrapThicknessH * 0.5)
                                    : joinedIslandDelegate.wrapThicknessH * 0.5),
                                1, 1)
                            : Qt.rect(0, 0, 0, 0)
                        hostWidth: width
                        hostHeight: height
                        progress: joinedIslandDelegate.revealProgress
                        closing: !joinedIslandDelegate.liquidTargetOpen
                        cardRadius: Math.min(joinedIslandDelegate.width, joinedIslandDelegate.height) * 0.5
                        frostedAllowed: AbyssStyle.islandBlurPolicyAllowed
                        wallpaperPath: joinedIslandBody.wallpaperPath
                        wallpaperUrl: joinedIslandBody.wallpaperUrl
                        preloadBackdrop: false
                        readonly property bool _useSharedBackdrop: root.liquidController !== null
                            && Boolean(root.liquidController.sharedFrostedBackdropReady)
                            && root.liquidController.sharedFrostedBackdropTex !== null
                            && root.liquidController.sharedFrostedWallpaperUrl === joinedIslandBody.wallpaperUrl
                            && Math.abs(Number(root.liquidController.sharedFrostedBlurAmount ?? -1) - joinedIslandBody.backdropBlurAmount) < 0.001
                        externalBackdropTex: _useSharedBackdrop ? root.liquidController.sharedFrostedBackdropTex : null
                        externalBackdropReady: _useSharedBackdrop
                        backdropScreenX: joinedIslandDelegate.x - 16
                        backdropScreenY: joinedIslandDelegate.y - 16
                        backdropScreenWidth: Math.max(1, root.width)
                        backdropScreenHeight: Math.max(1, root.height)
                    }
                }
            }
        }
    }
    Repeater {
        id: modules
        model: moduleIdsModel
        onItemAdded: (index,item) => {
            root._itemById[item.modelData] = item
            root.inputRegions = root.inputRegions.concat([item.inputRegion])
            root._syncModuleMotionState()
            root.revision++
        }
        onItemRemoved: (index,item) => {
            if (root._itemById[item.modelData] === item)
                delete root._itemById[item.modelData]
            root.inputRegions = root.inputRegions.filter(region => region !== item.inputRegion)
            root._syncModuleMotionState()
            root.revision++
        }
        AbyssBarModule {
            id: module
            required property string moduleId
            readonly property string modelData: moduleId
            required property int index
            property bool _destroyed: false
            function _isActiveDelegate(): bool {
                return !module._destroyed && root !== null && root.itemForId(modelData) === module
            }
            readonly property var placement: root.placements.find(p=>p.id===modelData)
            // The full-output PanelWindow and this bar share item coordinates.
            // Bind the compositor hit box to the *computed* module geometry,
            // not an item-backed Region whose transformed position may remain
            // stale after dynamic placement/scale changes. Round outwards so
            // fractional DPI never clips the first/last hover pixel.
            // Edit Mode uses its own dedicated handle regions instead.
            readonly property bool unifiedEdgeLauncher:
                (module.kind === "notesTimers" || module.kind === "notificationActivity")
            readonly property bool moduleIconHitOnly:
                module.unifiedEdgeLauncher && module.showIcon && !module.detached
            readonly property real moduleIconHitSize: Math.max(1,
                Math.min(module.width,module.height,
                    30*Appearance.fontSizeScale*module.contentScale))
            readonly property bool _isConditionalIndicator:
                module.kind === "timer" || module.kind === "shellUpdate"
            readonly property bool autoHideConfigured:
                Layout.effectiveModuleAutoHide(module.placement, root.legacyBarAutoHide)
            readonly property bool autoHideActive: !root.editing && module.autoHideConfigured
            autoHideEnabled: module.autoHideConfigured
            readonly property bool _supportsEditPreviewRetention: module._conditionalManaged
                || (module.kind === "cava" && module.autoHideConfigured)
            property bool _retainEditPreviewOnClose: root.editing
            retainEditPreview: module._retainEditPreviewOnClose
                && module.effectiveRevealProgress > 0.001
                && ((module._conditionalManaged && !module._conditionalSourceActive)
                    || (module.kind === "cava" && module.autoHideConfigured && !module.cavaAudioSignalActive))
            readonly property bool autoHideTriggerHovered: Boolean(root.autoHideTriggerHoveredById[modelData])
            function _genericPopupMatchesKind(popupKind: string, modKind: string): bool {
                if (!popupKind || !modKind)
                    return false
                if (popupKind === modKind)
                    return true
                if (modKind === "tray" && (popupKind === "wifi" || popupKind === "bluetooth" || popupKind === "trayOverflow"))
                    return true
                if (modKind === "utilButtons" && popupKind === "utilities")
                    return true
                if (modKind === "clock" && popupKind === "calendar")
                    return true
                if (modKind === "dock" && popupKind === "dockAppMenu")
                    return true
                return false
            }
            function _genericPopupMatchesModule(popupKind: string, edgeOverride = "", alongOverride = -1): bool {
                if (!module._genericPopupMatchesKind(popupKind, module.kind))
                    return false
                if (popupKind === "dockAppMenu" && module.kind === "dock"
                        && GlobalStates.abyssDockMenuModuleId.length > 0)
                    return GlobalStates.abyssDockMenuModuleId === modelData
                const pEdge = String(edgeOverride.length > 0 ? edgeOverride : (GlobalStates.abyssPopupEdge ?? ""))
                if (pEdge.length > 0 && module.geometry) {
                    if (module.cornerWrap) {
                        const ce = Layout.cornerEdges(module.wrapCorner)
                        if (pEdge !== ce.horizontal && pEdge !== ce.vertical)
                            return false
                    } else if (pEdge !== module.geometry.edge) {
                        return false
                    }
                    const pAlong = Number(alongOverride >= 0 ? alongOverride : (GlobalStates.abyssPopupAlong ?? 0))
                    if (pAlong > 0 && !module.cornerWrap) {
                        const center = Number(module.geometry.along ?? 0) + Number(module.geometry.span ?? 0) * 0.5
                        if (Math.abs(pAlong - center) > Math.max(48, Number(module.geometry.span ?? 0) * 0.75))
                            return false
                    }
                }
                return true
            }
            readonly property bool autoHideFloatingBodyHeld: module.autoHideActive
                && Boolean(root.activeFloatingBodyModuleIds?.[modelData])
            readonly property bool autoHidePopupHeld:
                Boolean(root.liquidController?.hasPopupAnchoredTo(module))
                || Boolean(module.companionPopup && (
                    Boolean(module.companionPopup.presentationActive)
                    || Boolean(module.companionPopup.requestedVisible)
                    || Boolean(module.companionPopup._lingerVisible)
                ))
                || (root.activeGenericPopupKind.length > 0
                    && module._genericPopupMatchesModule(
                        root.activeGenericPopupKind,
                        root.activeGenericPopupEdge,
                        root.activeGenericPopupAlong))
                || (GlobalStates.abyssPopupKind.length > 0
                    && GlobalStates.resolveOutputName(GlobalStates.abyssPopupTargetOutput, []) === root.outputName
                    && module._genericPopupMatchesModule(GlobalStates.abyssPopupKind))
                || (module.kind === "notificationActivity"
                    && GlobalStates.notificationCenterExplicitOpen
                    && GlobalStates.notificationCenterPresentationOutput === root.outputName)
                || (!module.detached && root.legacyBarAutoHide && GlobalStates.barPopupHoverHeld(root.outputName))
            // Break all synchronous enabled -> hovered -> autoHideRevealed / autoHidePopupHeld -> enabled
            // binding loops by decoupling the auto-hide interactivity gate via a coalesced Qt.callLater latch.
            readonly property bool _desiredAutoHideInteractiveGate: !module.autoHideActive
                || (module.autoHideRevealed && (
                    module.effectiveRevealProgress >= 0.90
                    || module.autoHidePopupHeld
                    || ((module.inMixedAutoHideIslandGroup || module.joinedIslandMixedReveal)
                        && module._mixedIslandCoverFraction >= 0.85
                        && module.effectiveRevealProgress >= 0.25)))
            property bool _autoHideInteractiveGate: false
            property bool _autoHideGateSyncQueued: false
            function _flushAutoHideInteractiveGate(): void {
                module._autoHideGateSyncQueued = false
                if (!module._isActiveDelegate())
                    return
                module._autoHideInteractiveGate = module._desiredAutoHideInteractiveGate
            }
            function _scheduleAutoHideInteractiveGate(): void {
                if (module._autoHideGateSyncQueued || module._destroyed)
                    return
                module._autoHideGateSyncQueued = true
                Qt.callLater(module._flushAutoHideInteractiveGate)
            }
            on_DesiredAutoHideInteractiveGateChanged: module._scheduleAutoHideInteractiveGate()
            readonly property bool cavaPlaybackWanted: module.kind === "cava"
                && module.autoHideActive
                && !root.editing
                && !Appearance.gameModeMinimal
                && (MprisController.anyAudioPlaying || Audio.hasActivePlayback)
            audioWakeProbe: module.cavaPlaybackWanted
            readonly property bool _dockShowOnDesktopHeld: module.kind === "dock"
                && module.autoHideActive
                && (module.moduleSettings?.showOnDesktop ?? true)
                && !root.dockSuppressedByOverlay
                && (root.desktopEmptyForDock || root.companionDockHeld)
            readonly property bool _dockInteractionHeld: module.kind === "dock"
                && module.autoHideActive
                && !root.dockSuppressedByOverlay
                && module.dockRequestShow
            readonly property bool autoHidePointerHeld: module._isConditionalIndicator
                ? (module.autoHidePopupHeld || module.autoHideFloatingBodyHeld)
                : (((module.kind !== "cava" && (module.autoHideTriggerHovered || module.hovered))
                        && !(module.kind === "dock" && root.dockSuppressedByOverlay))
                    || (!module.detached && root.legacyBarAutoHide && root.forceRevealAll)
                    || (GlobalStates.superDown && root.superRevealEnabled)
                    || module.autoHidePopupHeld
                    || module.autoHideFloatingBodyHeld
                    || module._dockShowOnDesktopHeld
                    || module._dockInteractionHeld
                    || (module.kind !== "cava" && root._joinedPeerDirectHeld(modelData)))
            readonly property bool cavaAudioHeld: module.kind === "cava"
                && module.autoHideActive
                && module.cavaAudioSignalActive
            readonly property bool conditionalSignalHeld: module._isConditionalIndicator
                && module.autoHideActive
                && module.conditionalLiveActive
            readonly property bool autoHideDirectHeld:
                module.autoHidePointerHeld || module.cavaAudioHeld || module.conditionalSignalHeld
            property bool _revealedByAudioOnly: false
            property bool autoHideRevealed: !module.autoHideActive || module.autoHideDirectHeld
            function _syncAutoHideRevealState(): void {
                if (!module._isActiveDelegate())
                    return
                if (!module.autoHideActive) {
                    autoHideCloseTimer.stop()
                    cavaAudioCloseTimer.stop()
                    module._revealedByAudioOnly = false
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                    module.autoHideRevealed = true
                    if (root)
                        root._setAutoHideRevealed(modelData, true, false, false)
                    return
                }
                const audioHeldNow = module.kind === "cava" && module.autoHideActive && module.cavaAudioSignalActive
                const signalHeldNow = audioHeldNow || module.conditionalSignalHeld
                if (module.autoHidePointerHeld) {
                    autoHideCloseTimer.stop()
                    cavaAudioCloseTimer.stop()
                    module._revealedByAudioOnly = false
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    if (!module.detached)
                        root.liquidController?.noteHoverSurfaceActive("abyssModule:" + modelData, true)
                    else
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                    module.autoHideRevealed = true
                    if (root)
                        root._setAutoHideRevealed(modelData, true, true, true)
                } else if (signalHeldNow) {
                    autoHideCloseTimer.stop()
                    cavaAudioCloseTimer.stop()
                    module._revealedByAudioOnly = true
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                    module.autoHideRevealed = true
                    if (root)
                        root._setAutoHideRevealed(modelData, true, true, false)
                } else if (module.autoHideRevealed) {
                    if (module.kind === "cava") {
                        autoHideCloseTimer.stop()
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        if (module._revealedByAudioOnly) {
                            cavaAudioCloseTimer.restart()
                        } else {
                            cavaAudioCloseTimer.stop()
                            module.autoHideRevealed = false
                        }
                    } else if (module._isConditionalIndicator) {
                        autoHideCloseTimer.stop()
                        cavaAudioCloseTimer.stop()
                        module._revealedByAudioOnly = false
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        module.autoHideRevealed = false
                    } else if (module.kind === "dock" && (root.dockSuppressedByOverlay || root.windowOpenDockFastHide)) {
                        autoHideCloseTimer.stop()
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        module.autoHideRevealed = false
                    } else if (!module.detached && root.edgeHoverSessionActive) {
                        autoHideCloseTimer.stop()
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.noteHoverSurfaceActive("abyssModule:" + modelData, true)
                    } else {
                        if (!module.detached)
                            root.liquidController?.noteHoverSurfaceLeave("abyssModule:" + modelData, true)
                        else {
                            root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                            root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        }
                        autoHideCloseTimer.restart()
                    }
                }
            }
            Timer {
                id: autoHideCloseTimer
                interval: 220
                repeat: false
                onTriggered: {
                    if (!module._isActiveDelegate())
                        return
                    if (!module.autoHideActive || module.autoHideDirectHeld)
                        return
                    if (module.detached) {
                        module._revealedByAudioOnly = false
                        module.autoHideRevealed = false
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        return
                    }
                    if (root.edgeHoverSessionActive)
                        return
                    if (root.liquidController) {
                        root.liquidController.requestHoverSurfaceClose("abyssModule:" + modelData, () => {
                            if (!module || !module._isActiveDelegate()) return
                            if (module.autoHideActive && !module.autoHideDirectHeld && !module.detached && !root.edgeHoverSessionActive) {
                                module._revealedByAudioOnly = false
                                module.autoHideRevealed = false
                                root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                            } else if (module.autoHideActive && !module.detached && root.edgeHoverSessionActive && module.autoHideRevealed) {
                                root.liquidController?.noteHoverSurfaceActive("abyssModule:" + modelData, true)
                            } else {
                                root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                            }
                        })
                    } else {
                        module._revealedByAudioOnly = false
                        module.autoHideRevealed = false
                    }
                }
            }
            Timer {
                id: cavaAudioCloseTimer
                interval: module.cavaPlaybackWanted ? 220 : 800
                repeat: false
                onTriggered: {
                    if (!module._isActiveDelegate())
                        return
                    if (!module.autoHideActive || module.cavaAudioHeld || module.autoHidePointerHeld)
                        return
                    module._revealedByAudioOnly = false
                    module.autoHideRevealed = false
                }
            }
            property bool _wasEditingForAutoHide: root.editing
            property bool _suppressAutoHideSnap: false
            onAutoHideActiveChanged: {
                if (!module._isActiveDelegate())
                    return
                const fromEditExit = module._wasEditingForAutoHide && !root.editing
                module._wasEditingForAutoHide = root.editing
                const audioHeldNow = module.kind === "cava" && module.autoHideActive && module.cavaAudioSignalActive
                const signalHeldNow = audioHeldNow || module.conditionalSignalHeld
                const directHeldNow = module.autoHidePointerHeld || signalHeldNow
                const snapOnEditExit = fromEditExit && (!AbyssStyle.motionEnabled || !Appearance.animationsEnabled)
                if (module.autoHideActive && !directHeldNow) {
                    autoHideCloseTimer.stop()
                    cavaAudioCloseTimer.stop()
                    module._revealedByAudioOnly = false
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                    if (snapOnEditExit)
                        module._suppressAutoHideSnap = true
                    module.autoHideRevealed = false
                    if (snapOnEditExit) {
                        if (autoHideSlideAnim.running)
                            autoHideSlideAnim.complete()
                        module._suppressAutoHideSnap = false
                    }
                } else {
                    if (module.autoHideActive && !module.autoHidePointerHeld && signalHeldNow)
                        module._revealedByAudioOnly = true
                    _syncAutoHideRevealState()
                }
                if (root) {
                    if (fromEditExit || root.editing || root._exitingEditSnap) {
                        root._scheduleAutoHideResync()
                    } else {
                        const directRev = (module.autoHideConfigured && module._conditionalManaged)
                            ? Math.min(module.autoHideProgress, module._conditionalProgress)
                            : (module.autoHideConfigured
                                ? module.autoHideProgress
                                : (module._conditionalManaged ? module._conditionalProgress : 1))
                        root._setAutoHideRevealed(modelData, module.autoHideRevealed, module.autoHideActive, module.autoHidePointerHeld)
                        root._setAutoHideProgress(modelData, directRev, module.autoHideConfigured || module._conditionalManaged)
                        root._setAutoHideModuleHovered(modelData, module.autoHideActive && module.hovered)
                    }
                }
                invalidateInputRegion()
            }
            onAutoHideDirectHeldChanged: if (module._isActiveDelegate()) _syncAutoHideRevealState()
            onAutoHidePointerHeldChanged: if (module._isActiveDelegate()) _syncAutoHideRevealState()
            onAutoHideRevealedChanged: {
                if (!module._isActiveDelegate())
                    return
                if (root)
                    root._setAutoHideRevealed(modelData, module.autoHideRevealed, module.autoHideActive, module.autoHidePointerHeld)
                invalidateInputRegion()
            }
            Connections {
                target: root
                function onEdgeHoverSessionActiveChanged(): void {
                    if (!module._isActiveDelegate() || module.detached)
                        return
                    if (module.autoHideActive && module.autoHideRevealed && !module.autoHideDirectHeld && !module._revealedByAudioOnly)
                        module._syncAutoHideRevealState()
                }
                function onEditingChanged(): void {
                    if (!module._isActiveDelegate())
                        return
                    if (root.editing) {
                        module._wasEditingForAutoHide = true
                        module._retainEditPreviewOnClose = true
                    } else {
                        const keepPreview = module._supportsEditPreviewRetention
                            && AbyssStyle.motionEnabled && Appearance.animationsEnabled
                            && (module._conditionalManaged ? !module._conditionalSourceActive : !module.cavaAudioSignalActive)
                        if (!keepPreview)
                            module._retainEditPreviewOnClose = false
                    }
                    module._snapConditionalState()
                }
                function onDockSuppressedByOverlayChanged(): void {
                    if (!module._isActiveDelegate() || module.kind !== "dock" || !module.autoHideActive)
                        return
                    if (root.dockSuppressedByOverlay) {
                        autoHideCloseTimer.stop()
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        module.autoHideRevealed = false
                    } else {
                        module._syncAutoHideRevealState()
                    }
                }
                function onWindowOpenDockFastHideChanged(): void {
                    if (!module._isActiveDelegate() || module.kind !== "dock" || !module.autoHideActive)
                        return
                    if (root.windowOpenDockFastHide && !module.autoHideDirectHeld) {
                        autoHideCloseTimer.stop()
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                        module.autoHideRevealed = false
                    }
                }
            }
            readonly property bool _conditionalManaged: module._isConditionalIndicator && module.autoHideConfigured
            readonly property bool _conditionalSourceActive: !module._conditionalManaged ? true
                : Boolean(module.conditionalLiveActive)
            property bool _conditionalOpen: !module._conditionalManaged || root.editing || module._conditionalSourceActive
            property bool _conditionalClosing: false
            property bool _conditionalSuppressAnim: false
            property real _conditionalLastSpan: 0
            property real _conditionalLastCornerSpan: 0
            readonly property bool _conditionalRetainingClose: module._conditionalManaged
                && !root.editing
                && (module._conditionalOpen || module._conditionalClosing || module._conditionalProgress > 0.001)
            readonly property bool _conditionalTargetOpen: !module._conditionalManaged || root.editing || module._conditionalOpen
            property real _conditionalProgress: module._conditionalTargetOpen ? 1 : 0
            Behavior on _conditionalProgress {
                enabled: module._conditionalManaged
                    && !root.suppressLiquidMorph
                    && !module._conditionalSuppressAnim
                    && AbyssStyle.motionEnabled
                    && Appearance.animationsEnabled
                NumberAnimation {
                    id: conditionalRevealAnim
                    duration: root._fadeOnlyPowerProfile
                        ? 150
                        : (module.inSoloAnchorAutoHideIslandGroup
                            ? root.soloAnchorIslandExpandDurationMs
                            : (module.inMixedAutoHideIslandGroup
                                ? root.mixedIslandExpandDurationMs
                                : AbyssStyle.motionNormal))
                    easing.type: root._fadeOnlyPowerProfile
                        ? Easing.OutCubic
                        : (module.inMixedAutoHideIslandGroup ? Easing.InOutSine : Easing.InOutCubic)
                }
            }
            function _snapConditionalState(): void {
                if (!module._conditionalManaged)
                    return
                const targetOpen = Boolean(root.editing || module._conditionalSourceActive)
                const canAnimate = AbyssStyle.motionEnabled && Appearance.animationsEnabled && !root.suppressLiquidMorph
                if (canAnimate && ((targetOpen && module._conditionalProgress < 0.999)
                        || (!targetOpen && module._conditionalProgress > 0.001))) {
                    module._conditionalClosing = !targetOpen
                    module._conditionalOpen = targetOpen
                } else {
                    module._conditionalSuppressAnim = true
                    module._conditionalClosing = false
                    module._conditionalOpen = targetOpen
                    module._conditionalSuppressAnim = false
                    module.syncMeasuredSpan()
                }
                if (module._isActiveDelegate() && root)
                    root._setAutoHideProgress(modelData, module.effectiveRevealProgress, module.autoHideConfigured || module._conditionalManaged)
            }
            on_ConditionalManagedChanged: {
                if (!module._isActiveDelegate())
                    return
                if (!module._conditionalManaged) {
                    module._conditionalSuppressAnim = true
                    module._conditionalClosing = false
                    module._conditionalOpen = true
                    module._conditionalSuppressAnim = false
                    module.syncMeasuredSpan()
                } else {
                    module._snapConditionalState()
                }
                if (root)
                    root._scheduleAutoHideResync()
            }
            on_ConditionalSourceActiveChanged: {
                if (!module._isActiveDelegate() || !module._conditionalManaged)
                    return
                if (root.editing) {
                    module._conditionalClosing = false
                    module._conditionalOpen = true
                    return
                }
                if (module._conditionalSourceActive) {
                    module._conditionalClosing = false
                    module._conditionalOpen = true
                } else if (module._conditionalProgress > 0.001) {
                    module._conditionalClosing = true
                    module._conditionalOpen = false
                } else {
                    module._conditionalClosing = false
                    module._conditionalOpen = false
                    module.syncMeasuredSpan()
                }
            }
            on_ConditionalProgressChanged: {
                if (module._conditionalManaged && !module._conditionalOpen && module._conditionalProgress <= 0.001 && module.effectiveRevealProgress <= 0.001) {
                    module._conditionalClosing = false
                    module._retainEditPreviewOnClose = false
                    module.syncMeasuredSpan()
                }
                invalidateInputRegion()
            }
            function snapAutoHideFromEditExit(): void {
                module._wasEditingForAutoHide = false
                if (!module._isActiveDelegate() || !module.autoHideActive)
                    return
                autoHideCloseTimer.stop()
                cavaAudioCloseTimer.stop()
                const audioHeldNow = module.kind === "cava" && module.cavaAudioSignalActive
                const directHeldNow = module.autoHidePointerHeld || audioHeldNow || module.conditionalSignalHeld
                if (!directHeldNow) {
                    module._revealedByAudioOnly = false
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                    const snapInstant = !AbyssStyle.motionEnabled || !Appearance.animationsEnabled
                    if (snapInstant)
                        module._suppressAutoHideSnap = true
                    module.autoHideRevealed = false
                    if (snapInstant) {
                        if (autoHideSlideAnim.running)
                            autoHideSlideAnim.complete()
                        module._suppressAutoHideSnap = false
                    }
                }
            }
            readonly property bool inMixedAutoHideIslandGroup: module.detached
                && Boolean(root.joinedMixedIslandMemberIds[modelData])
            readonly property bool inSoloAnchorAutoHideIslandGroup: module.detached
                && Boolean(root.joinedSoloAnchorIslandMemberIds[modelData])
            readonly property int autoHideAnimDurationMs: root._fadeOnlyPowerProfile
                ? 150
                : ((module.kind === "dock" && !module.autoHideRevealed && module.attachedEdge === "bottom" && root.windowOpenDockFastHide)
                    ? 34
                    : (module.inSoloAnchorAutoHideIslandGroup
                        ? root.soloAnchorIslandExpandDurationMs
                        : (module.inMixedAutoHideIslandGroup
                            ? root.mixedIslandExpandDurationMs
                            : ((module.kind === "cava" && module._revealedByAudioOnly)
                                ? Math.max(260, AbyssStyle.motionNormal)
                                : AbyssStyle.motionNormal))))
            property real autoHideProgress: (!module.autoHideActive || module.autoHideRevealed) ? 1 : 0
            Behavior on autoHideProgress {
                enabled: AbyssStyle.motionEnabled && Appearance.animationsEnabled && module.autoHideConfigured && !root._exitingEditSnap && !module._suppressAutoHideSnap && !root.suppressLiquidMorph
                NumberAnimation {
                    id: autoHideSlideAnim
                    duration: module.autoHideAnimDurationMs
                    easing.type: root._fadeOnlyPowerProfile
                        ? Easing.OutCubic
                        : (module.inMixedAutoHideIslandGroup ? Easing.InOutSine : Easing.InOutCubic)
                }
            }
            readonly property real effectiveRevealProgress: (module.autoHideConfigured && module._conditionalManaged)
                ? Math.min(module.autoHideProgress, module._conditionalProgress)
                : (module.autoHideConfigured
                    ? module.autoHideProgress
                    : (module._conditionalManaged ? module._conditionalProgress : 1))
            readonly property bool autoHideAnimating: autoHideSlideAnim.running || conditionalRevealAnim.running
            onAutoHideAnimatingChanged: if (root) root._syncModuleMotionState()
            onEffectiveRevealProgressChanged: {
                if (module._conditionalManaged && !module._conditionalOpen && module.effectiveRevealProgress <= 0.001 && module._conditionalProgress <= 0.001) {
                    if (module._conditionalClosing || module._retainEditPreviewOnClose) {
                        module._conditionalClosing = false
                        module._retainEditPreviewOnClose = false
                        module.syncMeasuredSpan()
                    }
                } else if (!root.editing && module._retainEditPreviewOnClose && module.effectiveRevealProgress <= 0.001) {
                    module._retainEditPreviewOnClose = false
                }
                if (module._isActiveDelegate() && root)
                    root._setAutoHideProgress(modelData, module.effectiveRevealProgress, module.autoHideConfigured || module._conditionalManaged)
            }
            autoHideRevealProgress: (module.autoHideConfigured || module._conditionalManaged) ? module.effectiveRevealProgress : 1
            islandRevealProgress: module.detached ? module.effectiveRevealProgress : 1
            suppressLiquidMorph: root.suppressLiquidMorph
            islandRevealTargetOpen: !module.detached ? true
                : ((module.autoHideActive ? module.autoHideRevealed : true)
                    && (!module._conditionalManaged || root.editing || module._conditionalOpen))
            islandCanAnimateReveal: module.autoHideConfigured || module._conditionalManaged
            readonly property real _autoHideFrac: (module.autoHideConfigured || module._conditionalManaged)
                ? Math.max(0, Math.min(1, 1 - module.effectiveRevealProgress))
                : 0
            readonly property real _cornerHidePad: Math.max(48, Math.round(AbyssStyle.perimeterRadius + 28))
            readonly property real _fullscreenSlideX: {
                if (root._fullscreenSlideFrac <= 0.0001) return 0
                if (module.cornerWrap) {
                    const ce = Layout.cornerEdges(module.wrapCorner)
                    return (ce.vertical === "left" ? -1 : 1) * root._fullscreenSlideFrac * (module.wrapThickness + module._cornerHidePad)
                }
                if (module.attachedEdge === "left")
                    return -root._fullscreenSlideFrac * (module.x + module.width + 24)
                if (module.attachedEdge === "right")
                    return root._fullscreenSlideFrac * (root.width - module.x + 24)
                return 0
            }
            readonly property real _fullscreenSlideY: {
                if (root._fullscreenSlideFrac <= 0.0001) return 0
                if (module.cornerWrap) {
                    const ce = Layout.cornerEdges(module.wrapCorner)
                    return (ce.horizontal === "top" ? -1 : 1) * root._fullscreenSlideFrac * (module.wrapThickness + module._cornerHidePad)
                }
                if (module.attachedEdge === "top")
                    return -root._fullscreenSlideFrac * (module.y + module.height + 24)
                if (module.attachedEdge === "bottom")
                    return root._fullscreenSlideFrac * (root.height - module.y + 24)
                return 0
            }
            autoHideSlideX: {
                const dx = module._fullscreenSlideX
                if (module.detached || root._fadeOnlyPowerProfile || module._autoHideFrac <= 0.0001) return dx
                if (module.cornerWrap) {
                    const ce = Layout.cornerEdges(module.wrapCorner)
                    const dist = module.wrapThickness + module._cornerHidePad
                    return dx + (ce.vertical === "left" ? -1 : 1) * module._autoHideFrac * dist
                }
                if (module.attachedEdge === "left")
                    return dx - module._autoHideFrac * (module.x + module.width + 48)
                if (module.attachedEdge === "right")
                    return dx + module._autoHideFrac * (root.width - module.x + 48)
                return dx
            }
            autoHideSlideY: {
                const dy = module._fullscreenSlideY
                if (module.detached || root._fadeOnlyPowerProfile || module._autoHideFrac <= 0.0001) return dy
                if (module.cornerWrap) {
                    const ce = Layout.cornerEdges(module.wrapCorner)
                    const dist = module.wrapThickness + module._cornerHidePad
                    return dy + (ce.horizontal === "top" ? -1 : 1) * module._autoHideFrac * dist
                }
                if (module.attachedEdge === "top")
                    return dy - module._autoHideFrac * (module.y + module.height + 48)
                if (module.attachedEdge === "bottom")
                    return dy + module._autoHideFrac * (root.height - module.y + 48)
                return dy
            }
            readonly property bool inputRegionActive: geometry !== undefined
                && !geometry.capacityConflict
                && !(root?.editing ?? false)
                && (!module.autoHideActive || module.autoHideRevealed)
                && (!module._conditionalManaged || module._conditionalOpen)
            // Unified launchers always paint their icons while the module
            // owns the source. Edgebar mode removes these live instances;
            // there must never be an invisible module edge hover trigger.
            readonly property Region inputRegion: Region {
                // Module Icon mode owns only the painted glyph, never the
                // physical screen strip. A hidden module gets zero input;
                // Corner-wrapped modules own strictly their two arm strips so
                // the inner workspace quadrant remains 100% click-through.
                readonly property real _rawX: module.moduleIconHitOnly
                    ? (module.x + (module.width - module.moduleIconHitSize) / 2)
                    : (module.x + module._soloX)
                readonly property real _rawY: module.moduleIconHitOnly
                    ? (module.y + (module.height - module.moduleIconHitSize) / 2)
                    : (module.y + module._soloY)
                readonly property real _rawW: module.moduleIconHitOnly ? module.moduleIconHitSize : module._soloW
                readonly property real _rawH: module.moduleIconHitOnly ? module.moduleIconHitSize : module._soloH
                x: Math.floor(_rawX * root.stageScale + root.stageOffsetX)
                y: Math.floor(_rawY * root.stageScale + root.stageOffsetY)
                width: !module.cornerWrap && module.inputRegionActive
                        && (!module.unifiedEdgeLauncher || module.showIcon)
                    ? Math.max(0, Math.ceil((_rawX + _rawW) * root.stageScale + root.stageOffsetX) - x) : 0
                height: !module.cornerWrap && module.inputRegionActive
                        && (!module.unifiedEdgeLauncher || module.showIcon)
                    ? Math.max(0, Math.ceil((_rawY + _rawH) * root.stageScale + root.stageOffsetY) - y) : 0
                Region {
                    readonly property var hr: module.geometry?.wrapHorizontalRect ?? null
                    x: hr ? Math.floor(hr.x * root.stageScale + root.stageOffsetX) : 0
                    y: hr ? Math.floor(hr.y * root.stageScale + root.stageOffsetY) : 0
                    width: module.cornerWrap && module.inputRegionActive && hr
                        ? Math.max(0, Math.ceil((hr.x + hr.width) * root.stageScale + root.stageOffsetX) - x) : 0
                    height: module.cornerWrap && module.inputRegionActive && hr
                        ? Math.max(0, Math.ceil((hr.y + hr.height) * root.stageScale + root.stageOffsetY) - y) : 0
                }
                Region {
                    readonly property var vr: module.geometry?.wrapVerticalRect ?? null
                    x: vr ? Math.floor(vr.x * root.stageScale + root.stageOffsetX) : 0
                    y: vr ? Math.floor(vr.y * root.stageScale + root.stageOffsetY) : 0
                    width: module.cornerWrap && module.inputRegionActive && vr
                        ? Math.max(0, Math.ceil((vr.x + vr.width) * root.stageScale + root.stageOffsetX) - x) : 0
                    height: module.cornerWrap && module.inputRegionActive && vr
                        ? Math.max(0, Math.ceil((vr.y + vr.height) * root.stageScale + root.stageOffsetY) - y) : 0
                }
            }
            // Quickshell Region documents cases where geometry does not
            // invalidate its compositor mask automatically. Explicitly
            // announce source-bound changes, including same-pixel fractional
            // moves. Do not broaden the region to the full-output host.
            function invalidateInputRegion(): void {
                if (!root || root.editing)
                    return
                if (inputRegion) inputRegion.changed()
            }
            onXChanged: invalidateInputRegion()
            onYChanged: invalidateInputRegion()
            onWidthChanged: {invalidateInputRegion();settleDimensionChange()}
            onHeightChanged: {invalidateInputRegion();settleDimensionChange()}
            onInputRegionActiveChanged: invalidateInputRegion()
            onCornerWrapChanged: {invalidateInputRegion();settleDimensionChange();syncMeasuredSpan()}
            onDetachedChanged: {
                invalidateInputRegion()
                if (!root.widthMorphActive)
                    settleDimensionChange()
                syncMeasuredSpan()
                if (module._isActiveDelegate()) {
                    if (module.detached)
                        root.setModuleKindHovered(module.kind, false)
                    else
                        root.setModuleKindHovered(module.kind, module.hovered)
                    module._syncAutoHideRevealState()
                }
            }
            on_SoloPadActiveChanged: invalidateInputRegion()
            onJoinedInIslandChanged: invalidateInputRegion()
            onGeometryChanged: if (module.cornerWrap) invalidateInputRegion()
            onUnifiedEdgeLauncherChanged: invalidateInputRegion()
            onModuleIconHitOnlyChanged: invalidateInputRegion()
            onModuleIconHitSizeChanged: invalidateInputRegion()
            readonly property var geometry: root.presentedLayoutRecords.find(rec => rec.id === modelData)
            editing: root.editing
            edgebarBlocked: root.edgebarBlocked
            liquidController: root.liquidController
            attachedEdge: placement?.edge ?? "top"
            cornerWrap: placement?.cornerWrap === true && (geometry === undefined || geometry.cornerWrap === true)
            wrapCorner: String(geometry?.wrapCorner ?? Layout.cornerWrapCorner(placement) ?? "topLeft")
            cornerSlide: Number(geometry?.cornerSlide ?? placement?.cornerSlide ?? 0.5)
            wrapThickness: Number(geometry?.wrapThickness ?? (32 * Appearance.fontSizeScale))
            wrapArcRadius: Number(geometry?.wrapArcRadius ?? 22)
            wrapInsetX: Number(geometry?.wrapInsetX ?? 0)
            wrapInsetY: Number(geometry?.wrapInsetY ?? 0)
            detached: placement?.detached === true && (geometry === undefined || geometry.detached === true)
            detachMorph: geometry?.detachMorph !== undefined ? Number(geometry.detachMorph) : (module.detached ? 1 : 0)
            liquidBridges: (module.detached && !module.joinedInIsland)
                ? root.liquidBridgesForRect(
                    module.x + module._soloX + module.autoHideSlideX, module.y + module._soloY + module.autoHideSlideY,
                    module._soloW, module._soloH)
                : []
            liquidBridge: module.liquidBridges.length > 0 ? module.liquidBridges[0] : null
            readonly property var joinedAttachedGroup: root.joinedAttachedMemberMap[modelData] ?? null
            readonly property var _crossCenterGroup: module.joinedIslandGroup ?? module.joinedAttachedGroup
            readonly property var joinedIslandGroup: root.joinedIslandMemberMap[modelData] ?? null
            readonly property var joinedIslandPaintGroup: root.joinedIslandPaintMemberMap[modelData] ?? joinedIslandGroup
            joinedInIsland: joinedIslandGroup !== null
            joinedIslandCornerWrap: Boolean(joinedIslandGroup?.cornerWrap)
            joinedIslandMixedReveal: Boolean(joinedIslandPaintGroup?.mixedReveal ?? joinedIslandGroup?.mixedReveal)
            joinedIslandHorizontalRect: (joinedIslandPaintGroup?.cornerWrap === true
                    && joinedIslandPaintGroup?.wrapHorizontalRect
                    && Number(joinedIslandPaintGroup.wrapHorizontalRect.width ?? 0) > 0
                    && Number(joinedIslandPaintGroup.wrapHorizontalRect.height ?? 0) > 0)
                ? Qt.rect(
                    Number(joinedIslandPaintGroup.wrapHorizontalRect.x ?? 0),
                    Number(joinedIslandPaintGroup.wrapHorizontalRect.y ?? 0),
                    Number(joinedIslandPaintGroup.wrapHorizontalRect.width ?? 0),
                    Number(joinedIslandPaintGroup.wrapHorizontalRect.height ?? 0))
                : Qt.rect(0, 0, 0, 0)
            joinedIslandVerticalRect: (joinedIslandPaintGroup?.cornerWrap === true
                    && joinedIslandPaintGroup?.wrapVerticalRect
                    && Number(joinedIslandPaintGroup.wrapVerticalRect.width ?? 0) > 0
                    && Number(joinedIslandPaintGroup.wrapVerticalRect.height ?? 0) > 0)
                ? Qt.rect(
                    Number(joinedIslandPaintGroup.wrapVerticalRect.x ?? 0),
                    Number(joinedIslandPaintGroup.wrapVerticalRect.y ?? 0),
                    Number(joinedIslandPaintGroup.wrapVerticalRect.width ?? 0),
                    Number(joinedIslandPaintGroup.wrapVerticalRect.height ?? 0))
                : Qt.rect(0, 0, 0, 0)
            joinedIslandRect: {
                if (!joinedIslandPaintGroup)
                    return Qt.rect(0, 0, 0, 0)
                if (joinedIslandPaintGroup.cornerWrap === true && !module.cornerWrap) {
                    const horiz = module.attachedEdge === "top" || module.attachedEdge === "bottom"
                    const arm = horiz ? joinedIslandPaintGroup.wrapHorizontalRect : joinedIslandPaintGroup.wrapVerticalRect
                    if (arm && Number(arm.width ?? 0) > 0 && Number(arm.height ?? 0) > 0) {
                        return Qt.rect(
                            Number(arm.x ?? 0),
                            Number(arm.y ?? 0),
                            Number(arm.width ?? 0),
                            Number(arm.height ?? 0))
                    }
                }
                return Qt.rect(
                    Number(joinedIslandPaintGroup.x ?? 0),
                    Number(joinedIslandPaintGroup.y ?? 0),
                    Number(joinedIslandPaintGroup.width ?? 0),
                    Number(joinedIslandPaintGroup.height ?? 0))
            }
            detachedShape: String(geometry?.detachedShape ?? "pill")
            innerSpan: Number(geometry?.innerSpan ?? 0)
            innerCross: Number(geometry?.innerCross ?? 0)
            padStart: Number.isFinite(Number(geometry?.padStart)) ? Number(geometry.padStart) : -1
            padEnd: Number.isFinite(Number(geometry?.padEnd)) ? Number(geometry.padEnd) : -1
            soloPadStart: Number(geometry?.soloPadStart ?? 0)
            soloPadEnd: Number(geometry?.soloPadEnd ?? 0)
            moduleRotation: placement?.rotation !== undefined ? Layout.normalizeRotation(placement.rotation, attachedEdge) : -1
            popupJoinedEdge: Layout.popupCornerForModule(root.presentedLayoutRecords,modelData,root.width,root.height,root._clearanceOptions)
            contentScale: cornerWrap
                ? Math.max(0.25, Math.min(2.6, Number(geometry?.cornerWrapSize ?? (Number(geometry?.wrapInnerThickness ?? wrapThickness) / Math.max(1, 32 * Appearance.fontSizeScale)))))
                : (Number(geometry?.naturalSpan ?? 0) > 0 ? (((geometry?.designSpan ?? geometry?.span) ?? 0) / Number(geometry.naturalSpan)) : 1)
            readonly property string _measuredOrient: (module.cornerWrap || placement?.cornerWrap === true)
                ? "cw"
                : (module.contentVertical ? "v" : "h")
            property bool _orientSyncPending: false
            on_MeasuredOrientChanged: {
                _orientSyncPending = true
                Qt.callLater(() => {
                    if (!module || module._destroyed)
                        return
                    module._orientSyncPending = false
                    module.syncMeasuredSpan()
                })
            }
            function syncMeasuredSpan(): void {
                if (!root)
                    return
                if (module._orientSyncPending && module.contentAvailable)
                    return
                const orient = module._measuredOrient
                if (module.cornerWrap || placement?.cornerWrap === true) {
                    const fallbackExtent = Layout.placementDefaultExtent(placement ?? { kind: module.kind }, root.configuredLayoutOptions, false) * Appearance.fontSizeScale
                    const measuredH = !["cava", "media", "activeWindow"].includes(module.kind)
                        ? Number(root._measuredExtentsByOrient?.h?.[modelData] ?? 0)
                        : 0
                    const cwExtent = module.cornerNaturalSpan > 0
                        ? module.cornerNaturalSpan
                        : (measuredH > 0 ? measuredH : fallbackExtent)
                    if (module.contentAvailable && cwExtent > 0)
                        module._conditionalLastCornerSpan = cwExtent
                    if (root.editing) {
                        root.measure(modelData, module.contentAvailable ? cwExtent : 0, orient)
                    } else if (module._conditionalManaged && !module.contentAvailable) {
                        root.measure(modelData, module._conditionalRetainingClose ? module._conditionalLastCornerSpan : 0, orient)
                    } else if (!module.contentAvailable) {
                        root.measure(modelData, 0, orient)
                    } else {
                        root.measure(modelData, cwExtent, orient)
                    }
                    return
                }
                if (module.contentAvailable && naturalSpan > 0)
                    module._conditionalLastSpan = naturalSpan
                if (!root.editing && module._conditionalManaged && !module.contentAvailable) {
                    root.measure(modelData, module._conditionalRetainingClose ? Math.max(naturalSpan, module._conditionalLastSpan) : 0, orient)
                    return
                }
                if (!module.feature && module.contentAvailable)
                    return
                root.measure(modelData, naturalSpan, orient)
            }
            onNaturalSpanChanged: syncMeasuredSpan()
            onCornerNaturalSpanChanged: syncMeasuredSpan()
            onContentAvailableChanged: {syncMeasuredSpan();invalidateInputRegion()}
            onFeatureChanged: syncMeasuredSpan()
            onPlacementChanged: syncMeasuredSpan()
            Component.onCompleted: {
                module._autoHideInteractiveGate = module._desiredAutoHideInteractiveGate
                syncMeasuredSpan()
                if (module._isActiveDelegate()) {
                    root._setAutoHideRevealed(modelData, module.autoHideRevealed, module.autoHideActive, module.autoHidePointerHeld)
                    root._setAutoHideProgress(modelData, module.effectiveRevealProgress, module.autoHideConfigured || module._conditionalManaged)
                }
                Qt.callLater(rearmMotion)
            }
            kind: placement?.kind ?? "clock"
            placementId: modelData
            cavaStyle: Layout.normalizeCavaStyle(placement?.cavaStyle)
            moduleSettings: placement?.settings ?? null
            outputName: root.outputName
            onCommitDockPinnedApps: root.onCommitDockPinnedApps
            dockMenuAnchorRoot: root.dockMenuAnchorRoot
            vertical: placement?.edge === "left" || placement?.edge === "right"
            compact: placement?.compact ?? false
            // No invisible module source: a unified launcher that survives
            // livePlacements is in Module Icon mode and always paints its icon.
            // Stale per-output showIcon=false remains stored for rollback only.
            showIcon: module.unifiedEdgeLauncher ? true : placement?.showIcon !== false
            onNotesEditorFocusChanged: (outputName, focused) => root.notesEditorFocusChanged(outputName, focused)
            visible: geometry !== undefined && !geometry.capacityConflict && ((!module.autoHideConfigured && !module._conditionalManaged) || module.effectiveRevealProgress > 0.001)
            // Prevent mid-slide popup mis-anchoring while auto-hide or conditional reveal slides in.
            // Mixed auto-hide island peers sit at fixed coordinates (zero slide offset), so they
            // become interactive once cleanly uncovered by the expanding pill.
            enabled: !(root?.editing ?? false) && !GlobalStates.desktopEditMode && !GlobalStates.widgetEditMode && visible
                && (!module.autoHideActive || module._autoHideInteractiveGate)
                && (!module._conditionalManaged || module._conditionalProgress >= 0.90)
            property bool motionReady: false
            property string motionEdge: ""
            property real motionWidth: -1
            property real motionHeight: -1
            readonly property string layoutEdge: geometry?.edge ?? attachedEdge
            readonly property real layoutWidth: geometry?.content.width ?? width
            readonly property real layoutHeight: geometry?.content.height ?? height
            function rearmMotion(): void {
                if (typeof module === "undefined" || !module || module._destroyed)
                    return
                motionEdge=layoutEdge;motionWidth=layoutWidth;motionHeight=layoutHeight;motionReady=true
            }
            function settleDimensionChange(): void {
                motionReady=false
                xMotion.complete();yMotion.complete()
                Qt.callLater(rearmMotion)
            }
            function snapPlacementMotion(): void {
                settleDimensionChange()
            }
            onLayoutEdgeChanged:settleDimensionChange()
            onLayoutWidthChanged:settleDimensionChange()
            onLayoutHeightChanged:settleDimensionChange()
            onAttachedEdgeChanged:settleDimensionChange()
            onModuleRotationChanged:settleDimensionChange()
            readonly property var cavaAdjusted: module.kind === "cava" ? root.cavaAdjustedGeometry(geometry) : null
            readonly property real cavaProtrusion: cavaAdjusted?.protrudeOffset ?? 0
            readonly property real cavaShiftX: module.attachedEdge === "left" ? cavaProtrusion
                : module.attachedEdge === "right" ? -cavaProtrusion : 0
            readonly property bool animatePlacement: !!root && !root._fadeOnlyPowerProfile && !root.widthMorphActive && !root._bulkLayoutResetting && module.visible && motionReady && motionEdge===attachedEdge && motionWidth===width && Appearance.animationsEnabled
                && !placement?.locked && !(root.draggedIds ?? []).includes(modelData)
                && !(root.configuredLayoutOptions?._sliderDragging === true)
            Behavior on x { enabled:module.animatePlacement && module.motionHeight===module.height && module.cavaProtrusion < 0.01 && !(module.detached && module.vertical); NumberAnimation { id:xMotion;duration:(root?.draggedIds?.length ?? 0) > 0 ? 75 : Math.min(140,Appearance.animation.elementMove.duration);easing.type:(root?.draggedIds?.length ?? 0) > 0 ? Easing.OutQuad : Easing.OutCubic } }
            Behavior on y { enabled:module.animatePlacement && (module.motionHeight===module.height || module.kind==="cava") && !(module.detached && !module.vertical); NumberAnimation { id:yMotion;duration:(root?.draggedIds?.length ?? 0) > 0 ? 75 : Math.min(140,Appearance.animation.elementMove.duration);easing.type:(root?.draggedIds?.length ?? 0) > 0 ? Easing.OutQuad : Easing.OutCubic } }
            readonly property bool placementAnimating: xMotion.running || yMotion.running
            onPlacementAnimatingChanged: if (root) root._syncModuleMotionState()
            readonly property real joinedCrossShiftX: {
                if (!module._crossCenterGroup || !module.vertical || module.cornerWrap || !geometry?.content)
                    return 0
                if (module._crossCenterGroup.cornerWrap === true) {
                    const vr = module._crossCenterGroup.wrapVerticalRect
                    if (!vr) return 0
                    return (vr.x + vr.width * 0.5) - (geometry.content.x + geometry.content.width * 0.5)
                }
                return (module._crossCenterGroup.x + module._crossCenterGroup.width * 0.5) - (geometry.content.x + geometry.content.width * 0.5)
            }
            readonly property real joinedCrossShiftY: {
                if (!module._crossCenterGroup || module.vertical || module.cornerWrap || !geometry?.content)
                    return 0
                if (module._crossCenterGroup.cornerWrap === true) {
                    const hr = module._crossCenterGroup.wrapHorizontalRect
                    if (!hr) return 0
                    return (hr.y + hr.height * 0.5) - (geometry.content.y + geometry.content.height * 0.5)
                }
                return (module._crossCenterGroup.y + module._crossCenterGroup.height * 0.5) - (geometry.content.y + geometry.content.height * 0.5)
            }
            x: (geometry?.content.x ?? 0) + cavaShiftX + joinedCrossShiftX
            y: (module.kind === "cava" && module.vertical && cavaAdjusted
                ? cavaAdjusted.along
                : (geometry?.content.y ?? 0)) + joinedCrossShiftY
            width: geometry?.content.width ?? 0
            height: module.kind === "cava" && module.vertical && cavaAdjusted ? cavaAdjusted.span : (geometry?.content.height ?? 0)
            onInteraction: strength => {
                if (geometry && !module.detached && geometry.detached !== true)
                    root.interaction(geometry.edge,geometry.along+geometry.span/2,geometry.span,strength*geometry.influence)
            }
            Loader {
                anchors.right:parent.right;anchors.top:parent.top
                active:!!root && !root.editing && !!module.geometry?.lockConflict
                sourceComponent:MaterialSymbol {text:"warning";iconSize:14;color:Appearance.colors.colError;Accessible.name:module.geometry?.lockConflict || ""}
            }
            readonly property real _popupAlong: (geometry && geometry.detached === true && Number.isFinite(geometry.padStart) && Number(geometry.innerSpan) > 0)
                ? (geometry.along + Number(geometry.padStart) + Number(geometry.innerSpan) * 0.5)
                : (geometry ? (geometry.along + geometry.span * 0.5) : 0)
            onRequest: kind => {
                if (geometry && !root.editing && !GlobalStates.desktopEditMode && !GlobalStates.widgetEditMode)
                    root.popupRequested(kind,geometry.edge,module._popupAlong)
            }
            onHoverRequest: kind => {
                if (geometry && !root.editing && !GlobalStates.desktopEditMode && !GlobalStates.widgetEditMode)
                    root.popupHoveredRequested(kind,geometry.edge,module._popupAlong)
            }
            onHoverState: (kind, hovered) => {
                if (geometry) {
                    const blocked = root.editing || GlobalStates.desktopEditMode || GlobalStates.widgetEditMode
                    root.popupHoverStateChanged(kind,geometry.edge,module._popupAlong, blocked ? false : hovered)
                }
            }
            onHoveredChanged: if (module._isActiveDelegate()) {
                const suppressed = Boolean(root.liquidController?.hoverInteractionsSuppressed)
                root.setModuleKindHovered(module.kind, !suppressed && !module.detached && module.hovered)
                root.setModuleIdHovered(modelData, !suppressed && module.hovered)
                root._setAutoHideModuleHovered(modelData, !suppressed && module.autoHideActive && module.hovered)
            }
            Component.onDestruction: {
                module._destroyed = true
                autoHideCloseTimer.stop()
                cavaAudioCloseTimer.stop()
                if (!root) return
                const currentItem = root.itemForId(modelData)
                if (!currentItem || currentItem === module) {
                    root.setModuleKindHovered(module.kind, false)
                    root.setModuleIdHovered(modelData, false)
                    root._setAutoHideModuleHovered(modelData, false)
                    root._setAutoHideTriggerHovered(modelData, false)
                    root._setAutoHideRevealed(modelData, false, false, false)
                    root._setAutoHideProgress(modelData, 1, false)
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                }
                root._syncModuleMotionState()
            }
        }
    }
    // Per-module hover reveal strips for auto-hidden modules (kept strictly
    // separate from bar.inputRegions so popup hit-testing never treats thin edge
    // reveal strips as blocking source pixels).
    Repeater {
        id: autoHideTriggers
        model: root.autoHideModuleIds
        onItemAdded: (index, item) => {
            root.autoHideTriggerRegions = root.autoHideTriggerRegions.concat([item.triggerRegion])
        }
        onItemRemoved: (index, item) => {
            root.autoHideTriggerRegions = root.autoHideTriggerRegions.filter(region => region !== item.triggerRegion)
        }
        Item {
            id: ahTrigger
            objectName: "abyssAutoHideTrigger_" + modelData
            z: -2
            required property string modelData
            property bool _destroyed: false
            function _isActiveTrigger(): bool {
                return !ahTrigger._destroyed && root !== null && autoHideTriggers.itemAt(root.autoHideModuleIds.indexOf(modelData)) === ahTrigger
            }
            readonly property var placement: root.placements.find(p => p.id === modelData)
            readonly property var geometry: root.presentedLayoutRecords.find(rec => rec.id === modelData)
            readonly property bool triggerActive: !root.editing
                && geometry !== undefined && !geometry.capacityConflict
                && Layout.effectiveModuleAutoHide(placement, root.legacyBarAutoHide)
            readonly property bool isCornerWrap: placement?.cornerWrap === true && geometry?.cornerWrap === true
            readonly property bool isDetached: placement?.detached === true && (geometry === undefined || geometry.detached === true)
            readonly property bool isDock: placement?.kind === "dock"
            readonly property var ce: isCornerWrap
                ? Layout.cornerEdges(String(geometry?.wrapCorner ?? Layout.cornerWrapCorner(placement) ?? "topLeft"))
                : null
            readonly property string edgeName: String(geometry?.edge ?? placement?.edge ?? "top")
            readonly property bool horizontal: edgeName === "top" || edgeName === "bottom"
            readonly property real edgeLen: horizontal ? root.width : root.height
            readonly property bool isRevealed: Boolean(root.autoHideRevealedById[modelData])
            readonly property var staticGroup: root.joinedStaticGroups.find(g => (g.memberIds ?? []).includes(modelData)) ?? null
            readonly property real revealedBridgeThick: {
                if (!isRevealed || isCornerWrap || isDetached || !geometry?.content)
                    return 0
                const c = geometry.content
                if (edgeName === "top") return Math.max(0, Number(c.y ?? 0) + 2)
                if (edgeName === "bottom") return Math.max(0, root.height - (Number(c.y ?? 0) + Number(c.height ?? 0)) + 2)
                if (edgeName === "left") return Math.max(0, Number(c.x ?? 0) + 2)
                return Math.max(0, root.width - (Number(c.x ?? 0) + Number(c.width ?? 0)) + 2)
            }
            readonly property real stripThick: isRevealed
                ? Math.max(
                    root.autoHideTriggerThickness,
                    Layout.edgeThickness(root.configuredLayoutOptions, edgeName),
                    revealedBridgeThick
                )
                : _hiddenEdgeTriggerThick(edgeName)
            readonly property bool _useRevealedEdgeGroupSpan: isRevealed && !isDetached && !isCornerWrap
                && staticGroup !== null && staticGroup.detached !== true && Number(staticGroup.span ?? 0) > 0
            readonly property real alongStart: Math.max(
                0,
                (_useRevealedEdgeGroupSpan ? Number(staticGroup.along ?? 0) : Number(geometry?.along ?? 0)) - 12
            )
            readonly property real alongEnd: Math.min(
                edgeLen,
                (_useRevealedEdgeGroupSpan
                    ? (Number(staticGroup.along ?? 0) + Number(staticGroup.span ?? 0))
                    : (Number(geometry?.along ?? 0) + Number(geometry?.span ?? 0))) + 12
            )
            readonly property real linearSpan: Math.max(0, alongEnd - alongStart)

            function _hiddenEdgeTriggerThick(edgeKey): real {
                if (isDetached) {
                    if (root.hasActiveWindow)
                        return root.activeWindowEdgeTriggerThickness
                    if (isDock)
                        return root.autoHideTriggerThickness
                    return Math.max(root.autoHideTriggerThickness, Layout.edgeThickness(root.configuredLayoutOptions, edgeKey))
                }
                if (root.hasActiveWindow && isDock)
                    return Math.max(root.activeWindowEdgeTriggerThickness, Layout.edgeThickness(root.configuredLayoutOptions, edgeKey))
                return Math.max(root.autoHideTriggerThickness, Layout.edgeThickness(root.configuredLayoutOptions, edgeKey))
            }

            function _detachedTriggerRect(box, edgeOverride, extendCornerStart, extendCornerEnd): rect {
                const targetEdge = String(edgeOverride ?? edgeName)
                const horiz = targetEdge === "top" || targetEdge === "bottom"
                const maxAlong = horiz ? root.width : root.height
                const maxCross = horiz ? root.height : root.width
                const fallbackStart = Math.max(0, Math.min(maxAlong, Number(geometry?.along ?? 0)))
                const fallbackEnd = Math.max(fallbackStart, Math.min(maxAlong, Number(geometry?.along ?? 0) + Number(geometry?.span ?? 0)))
                const hasBox = box && Number(box.width ?? 0) > 0 && Number(box.height ?? 0) > 0
                let a0 = hasBox
                    ? Math.max(0, Math.min(maxAlong, Number(horiz ? (box.x ?? 0) : (box.y ?? 0))))
                    : fallbackStart
                let a1 = hasBox
                    ? Math.max(a0, Math.min(maxAlong, Number(horiz ? ((box.x ?? 0) + (box.width ?? 0)) : ((box.y ?? 0) + (box.height ?? 0)))))
                    : fallbackEnd
                if (extendCornerStart)
                    a0 = 0
                if (extendCornerEnd)
                    a1 = maxAlong
                const aSpan = Math.max(0, a1 - a0)
                if (!(aSpan > 0 && maxCross > 0))
                    return Qt.rect(0, 0, 0, 0)
                if (!isRevealed) {
                    const thick = Math.min(maxCross, _hiddenEdgeTriggerThick(targetEdge))
                    if (targetEdge === "top")
                        return Qt.rect(a0, 0, aSpan, thick)
                    if (targetEdge === "bottom")
                        return Qt.rect(a0, Math.max(0, root.height - thick), aSpan, thick)
                    if (targetEdge === "left")
                        return Qt.rect(0, a0, thick, aSpan)
                    return Qt.rect(Math.max(0, root.width - thick), a0, thick, aSpan)
                }
                if (!hasBox)
                    return Qt.rect(0, 0, 0, 0)
                const bx = Math.max(0, Number(box.x ?? 0))
                const by = Math.max(0, Number(box.y ?? 0))
                const br = Math.min(root.width, Number(box.x ?? 0) + Number(box.width ?? 0))
                const bb = Math.min(root.height, Number(box.y ?? 0) + Number(box.height ?? 0))
                if (targetEdge === "top")
                    return Qt.rect(a0, 0, aSpan, Math.max(0, bb))
                if (targetEdge === "bottom")
                    return Qt.rect(a0, Math.min(root.height, by), aSpan, Math.max(0, root.height - Math.min(root.height, by)))
                if (targetEdge === "left")
                    return Qt.rect(0, a0, Math.max(0, br), aSpan)
                return Qt.rect(Math.min(root.width, bx), a0, Math.max(0, root.width - Math.min(root.width, bx)), aSpan)
            }
            readonly property rect detachedLinearRect: {
                if (!isDetached || isCornerWrap)
                    return Qt.rect(0, 0, 0, 0)
                if (isRevealed && staticGroup && staticGroup.detached === true) {
                    const armBox = staticGroup.cornerWrap === true
                        ? (horizontal ? staticGroup.wrapHorizontalRect : staticGroup.wrapVerticalRect)
                        : staticGroup
                    if (armBox && Number(armBox.width ?? 0) > 0 && Number(armBox.height ?? 0) > 0) {
                        return _detachedTriggerRect({
                            x: armBox.x,
                            y: armBox.y,
                            width: armBox.width,
                            height: armBox.height
                        }, edgeName, false, false)
                    }
                }
                return _detachedTriggerRect(geometry?.content ?? null, edgeName, false, false)
            }
            readonly property rect detachedCwHRect: (isDetached && isCornerWrap && ce && geometry?.wrapHorizontalRect)
                ? _detachedTriggerRect(geometry.wrapHorizontalRect, ce.horizontal, ce.hStart, !ce.hStart)
                : Qt.rect(0, 0, 0, 0)
            readonly property rect detachedCwVRect: (isDetached && isCornerWrap && ce && geometry?.wrapVerticalRect)
                ? _detachedTriggerRect(geometry.wrapVerticalRect, ce.vertical, ce.vStart, !ce.vStart)
                : Qt.rect(0, 0, 0, 0)

            readonly property real cwHThick: isDetached
                ? detachedCwHRect.height
                : (isCornerWrap
                    ? (isRevealed
                        ? Math.max(
                            root.autoHideTriggerThickness,
                            Layout.edgeThickness(root.configuredLayoutOptions, ce.horizontal)
                        )
                        : _hiddenEdgeTriggerThick(ce.horizontal))
                    : 0)
            readonly property real cwVThick: isDetached
                ? detachedCwVRect.width
                : (isCornerWrap
                    ? (isRevealed
                        ? Math.max(
                            root.autoHideTriggerThickness,
                            Layout.edgeThickness(root.configuredLayoutOptions, ce.vertical)
                        )
                        : _hiddenEdgeTriggerThick(ce.vertical))
                    : 0)
            readonly property real cwArmH: isDetached
                ? detachedCwHRect.width
                : (isCornerWrap ? Math.min(root.width, Number(geometry?.wrapArmH ?? 96) + 16) : 0)
            readonly property real cwArmV: isDetached
                ? detachedCwVRect.height
                : (isCornerWrap ? Math.min(root.height, Number(geometry?.wrapArmV ?? 96) + 16) : 0)
            readonly property real cwHX: isDetached
                ? detachedCwHRect.x
                : (isCornerWrap ? (ce.hStart ? 0 : Math.max(0, root.width - cwArmH)) : 0)
            readonly property real cwHY: isDetached
                ? detachedCwHRect.y
                : (isCornerWrap ? (ce.horizontal === "top" ? 0 : Math.max(0, root.height - cwHThick)) : 0)
            readonly property real cwVX: isDetached
                ? detachedCwVRect.x
                : (isCornerWrap ? (ce.vertical === "left" ? 0 : Math.max(0, root.width - cwVThick)) : 0)
            readonly property real cwVY: isDetached
                ? detachedCwVRect.y
                : (isCornerWrap ? (ce.vStart ? 0 : Math.max(0, root.height - cwArmV)) : 0)

            visible: triggerActive
            x: 0; y: 0; width: root.width; height: root.height

            Item {
                id: linearStrip
                visible: ahTrigger.triggerActive && !ahTrigger.isCornerWrap
                    && (ahTrigger.isDetached
                        ? (ahTrigger.detachedLinearRect.width > 0 && ahTrigger.detachedLinearRect.height > 0)
                        : ahTrigger.linearSpan > 0)
                x: ahTrigger.isDetached
                    ? ahTrigger.detachedLinearRect.x
                    : (ahTrigger.horizontal ? ahTrigger.alongStart : (ahTrigger.edgeName === "right" ? Math.max(0, root.width - ahTrigger.stripThick) : 0))
                y: ahTrigger.isDetached
                    ? ahTrigger.detachedLinearRect.y
                    : (ahTrigger.horizontal ? (ahTrigger.edgeName === "bottom" ? Math.max(0, root.height - ahTrigger.stripThick) : 0) : ahTrigger.alongStart)
                width: ahTrigger.isDetached
                    ? ahTrigger.detachedLinearRect.width
                    : (ahTrigger.horizontal ? ahTrigger.linearSpan : ahTrigger.stripThick)
                height: ahTrigger.isDetached
                    ? ahTrigger.detachedLinearRect.height
                    : (ahTrigger.horizontal ? ahTrigger.stripThick : ahTrigger.linearSpan)
                HoverHandler {
                    id: linearHover
                    blocking: false
                }
            }
            Item {
                id: cwHStrip
                visible: ahTrigger.triggerActive && ahTrigger.isCornerWrap && ahTrigger.cwArmH > 0
                x: ahTrigger.cwHX; y: ahTrigger.cwHY; width: ahTrigger.cwArmH; height: ahTrigger.cwHThick
                HoverHandler {
                    id: cwHHover
                    blocking: false
                }
            }
            Item {
                id: cwVStrip
                visible: ahTrigger.triggerActive && ahTrigger.isCornerWrap && ahTrigger.cwArmV > 0
                x: ahTrigger.cwVX; y: ahTrigger.cwVY; width: ahTrigger.cwVThick; height: ahTrigger.cwArmV
                HoverHandler {
                    id: cwVHover
                    blocking: false
                }
            }
            readonly property bool hovered: ahTrigger.triggerActive
                && !(root.liquidController?.hoverInteractionsSuppressed ?? false)
                && (linearHover.hovered || cwHHover.hovered || cwVHover.hovered)
            onHoveredChanged: if (ahTrigger._isActiveTrigger()) root._setAutoHideTriggerHovered(modelData, hovered)
            readonly property Region triggerRegion: Region {
                x: Math.floor(linearStrip.x)
                y: Math.floor(linearStrip.y)
                width: linearStrip.visible ? Math.max(0, Math.ceil(linearStrip.x + linearStrip.width) - Math.floor(linearStrip.x)) : 0
                height: linearStrip.visible ? Math.max(0, Math.ceil(linearStrip.y + linearStrip.height) - Math.floor(linearStrip.y)) : 0
                Region {
                    x: Math.floor(cwHStrip.x)
                    y: Math.floor(cwHStrip.y)
                    width: cwHStrip.visible ? Math.max(0, Math.ceil(cwHStrip.x + cwHStrip.width) - Math.floor(cwHStrip.x)) : 0
                    height: cwHStrip.visible ? Math.max(0, Math.ceil(cwHStrip.y + cwHStrip.height) - Math.floor(cwHStrip.y)) : 0
                }
                Region {
                    x: Math.floor(cwVStrip.x)
                    y: Math.floor(cwVStrip.y)
                    width: cwVStrip.visible ? Math.max(0, Math.ceil(cwVStrip.x + cwVStrip.width) - Math.floor(cwVStrip.x)) : 0
                    height: cwVStrip.visible ? Math.max(0, Math.ceil(cwVStrip.y + cwVStrip.height) - Math.floor(cwVStrip.y)) : 0
                }
            }
            function _invalidateTrigger(): void {
                if (triggerRegion) triggerRegion.changed()
            }
            onTriggerActiveChanged: _invalidateTrigger()
            onIsCornerWrapChanged: _invalidateTrigger()
            onIsDetachedChanged: _invalidateTrigger()
            onEdgeNameChanged: _invalidateTrigger()
            onIsRevealedChanged: _invalidateTrigger()
            onAlongStartChanged: _invalidateTrigger()
            onAlongEndChanged: _invalidateTrigger()
            onStripThickChanged: _invalidateTrigger()
            onCwArmHChanged: _invalidateTrigger()
            onCwArmVChanged: _invalidateTrigger()
            onCwHThickChanged: _invalidateTrigger()
            onCwVThickChanged: _invalidateTrigger()
            onCwHXChanged: _invalidateTrigger()
            onCwHYChanged: _invalidateTrigger()
            onCwVXChanged: _invalidateTrigger()
            onCwVYChanged: _invalidateTrigger()
            onDetachedLinearRectChanged: _invalidateTrigger()
            onDetachedCwHRectChanged: _invalidateTrigger()
            onDetachedCwVRectChanged: _invalidateTrigger()
            Connections {
                target: root
                function onWidthChanged(): void { ahTrigger._invalidateTrigger() }
                function onHeightChanged(): void { ahTrigger._invalidateTrigger() }
                function onHasActiveWindowChanged(): void { ahTrigger._invalidateTrigger() }
                function onAutoHideTriggerThicknessChanged(): void { ahTrigger._invalidateTrigger() }
                function onActiveWindowEdgeTriggerThicknessChanged(): void { ahTrigger._invalidateTrigger() }
            }
            Component.onDestruction: {
                ahTrigger._destroyed = true
                if (!root) return
                const cur = autoHideTriggers.itemAt(root.autoHideModuleIds.indexOf(modelData))
                if (!cur || cur === ahTrigger)
                    root._setAutoHideTriggerHovered(modelData, false)
            }
        }
    }
    Repeater {
        model: root.capacityNotices
        onItemAdded: (index,item) => {
            root.inputRegions=root.inputRegions.concat([item.inputRegion]);root.revision++
        }
        onItemRemoved: (index,item) => {
            root.inputRegions=root.inputRegions.filter(region=>region!==item.inputRegion);root.revision++
        }
        RippleButton {
            id: notice
            required property var modelData
            objectName: "abyssCapacityNotice_"+modelData.edge
            x: modelData.content.x; y: modelData.content.y
            width: modelData.content.width; height: modelData.content.height
            buttonRadius: Appearance.rounding.small
            padding: 0
            focusPolicy: Qt.StrongFocus
            Accessible.name: Translation.tr(modelData.message)+" "+Translation.tr("Edit Desktop")
            readonly property Region inputRegion: Region {
                x: Math.floor(notice.x); y: Math.floor(notice.y)
                width: notice.visible ? Math.ceil(notice.x+notice.width)-Math.floor(notice.x) : 0
                height: notice.visible ? Math.ceil(notice.y+notice.height)-Math.floor(notice.y) : 0
            }
            onClicked: root.layoutRepairRequested()
            contentItem: MaterialSymbol {
                text: "warning"
                color: Appearance.colors.colError
                iconSize: Math.min(20*Appearance.fontSizeScale,notice.width-4)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
            }
            StyledToolTip {text:notice.Accessible.name}
        }
    }
}
