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
    property var draftPlacements: null
    property var draftOptions: null
    property bool editing: false
    property real stageScale: 1
    property real stageOffsetX: 0
    property real stageOffsetY: 0
    property bool edgebarBlocked: false
    property bool deferModules: false
    property bool edgeHoverSessionActive: false
    property bool forceRevealAll: false
    readonly property bool legacyBarAutoHide: Boolean(Config.options?.bar?.autoHide?.enable ?? false)
    readonly property bool legacyBarAutoHidePushWindows: Boolean(Config.options?.bar?.autoHide?.pushWindows ?? false)
    readonly property bool superRevealEnabled: Config.options?.bar?.autoHide?.showWhenPressingSuper?.enable ?? true
    readonly property real autoHideTriggerThickness: Math.max(4, Number(Config.options?.bar?.autoHide?.hoverRegionWidth ?? 4))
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
    function _setAutoHideModuleHovered(id, hovered): void {
        if (!id) return
        const flag = Boolean(hovered)
        if (Boolean(autoHideHoveredById[id]) === flag) return
        const next = Object.assign({}, autoHideHoveredById)
        if (flag) next[id] = true
        else delete next[id]
        autoHideHoveredById = next
    }
    function _setAutoHideRevealed(id, revealed, active, hoverHeld): void {
        if (!id) return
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
        if (!id) return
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
        const nextRevealed = ({})
        const nextHoverRevealed = ({})
        const nextProgress = ({})
        const nextHovered = ({})
        for (let i = 0; i < modules.count; ++i) {
            const item = modules.itemAt(i)
            if (!item || item._destroyed || !item.autoHideActive)
                continue
            const id = item.modelData
            if (!id)
                continue
            const rev = Boolean(item.autoHideRevealed)
            if (rev) {
                nextRevealed[id] = true
                if (item.autoHidePointerHeld)
                    nextHoverRevealed[id] = true
            }
            nextProgress[id] = Math.max(0, Math.min(1, Number(item.autoHideProgress) || 0))
            if (item.hovered)
                nextHovered[id] = true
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
        const next = (root.deferModules || root.editing)
            ? []
            : (root.activePlacements ?? [])
                // Silent Cava modules reveal automatically from audio playback
                // (or Super/Edit Mode) rather than accidental corner-brush hover.
                .filter(p => p && p.enabled && p.kind !== "cava"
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
    readonly property bool anyAutoHideTriggerHovered: Object.keys(autoHideTriggerHoveredById ?? ({})).some(k => Boolean(autoHideTriggerHoveredById[k]))
    readonly property bool anyAutoHideModuleHovered: Object.keys(autoHideHoveredById ?? ({})).some(k => Boolean(autoHideHoveredById[k]))
    readonly property bool anyAutoHideModuleRevealed: Object.keys(autoHideRevealedById ?? ({})).some(k => Boolean(autoHideRevealedById[k]))
    readonly property bool anyHoverAutoHideModuleRevealed: Object.keys(_autoHideHoverRevealedById ?? ({})).some(k => Boolean(_autoHideHoverRevealedById[k]))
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
    readonly property var configuredLayoutOptions: Object.assign({},launcherModes,draftOptions ?? Layout.optionsForOutput(Config.options?.abyss?.modules,outputName),{extents:measuredExtents,editing:editing,edgeThickness:AbyssStyle.perimeterThickness,cornerRadius:AbyssStyle.perimeterRadius,legacyBarAutoHide:legacyBarAutoHide,legacyBarAutoHidePushWindows:legacyBarAutoHidePushWindows,cavaWidth:Math.max(48,Math.min(480,Number(Config.options?.bar?.cava?.width ?? 120))),cavaHeight:Math.max(10,Math.min(30,Number(Config.options?.bar?.cava?.height ?? 22)))})
    readonly property var layoutOptions: Object.assign({},configuredLayoutOptions,
        widthMorphActive ? {_widthFrame:presentedFrame} : {})
    property var targetFrame: null
    property var fromFrame: null
    property real widthProgress: 1
    property bool frameReady: false
    property string widthModeKey: ""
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
    function refreshWidthFrame(): void {
        if(width<=0 || height<=0)return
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
        const contextKey = outputName + "|" + edge + "|" + width + "|" + height + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "top") + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "right") + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "bottom") + "|"
            + Layout.edgeThickness(configuredLayoutOptions, "left")
        const sameContext=contextKey===widthContextKey
        widthContextKey=contextKey
        if((widthMorphActive || (root.editing && root.draggedIds.length > 0)) && sameContext && key===widthModeKey) {
            targetFrame=next
            return
        }
        const animate=frameReady && Config.ready && visible && AbyssStyle.motionEnabled
            && targetFrame!==null && sameContext && key!==widthModeKey
        const previous=animate ? captureWidthFrame() : null
        widthMotion.stop()
        widthModeKey=key
        if(animate){fromFrame=previous;widthProgress=0;targetFrame=next;widthMotion.restart()}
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
    onConfiguredLayoutOptionsChanged:refreshWidthFrame()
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
    function measure(id, span): void {
        if (!Number.isFinite(span) || Math.abs((pendingMeasurements[id] ?? measuredExtents[id] ?? -1)-span)<.05) return
        pendingMeasurements=Object.assign({},pendingMeasurements,{[id]:span})
        if(measurementQueued)return
        measurementQueued=true
        Qt.callLater(()=>{
            measurementQueued=false
            measuredExtents=Object.assign({},measuredExtents,pendingMeasurements)
            pendingMeasurements={}
        })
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
    readonly property var placements: draftPlacements ?? Layout.resolve(Config.options?.abyss?.modules,outputName,
        Layout.seed(zones,edge,width,height))
    readonly property var activePlacements: Layout.livePlacements(
        placements,launcherModes,editing)
    readonly property var fallbackLayoutRecords: Layout.geometry(activePlacements,width,height,configuredLayoutOptions,Appearance.fontSizeScale)
    readonly property var layoutRecords: targetFrame?.records ?? fallbackLayoutRecords
    readonly property var baseRenderedRecords: {
        const revision=root.revision
        return presentedLayoutRecords.map(record=>{
            if(record.cornerWrap===true)return record
            if(!root.editing && record.kind==="cava")return record
            const item=itemForId(record.id)
            if(!item)return record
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
                const along=item ? (record.vertical ? item.y : item.x) : adj.along
                const span=item ? (record.vertical ? item.height : item.width) : adj.span
                const content=item
                    ? {x:item.x,y:item.y,width:item.width,height:item.height}
                    : Object.assign({},record.content,record.vertical ? {y:adj.along,height:adj.span} : {x:adj.along,width:adj.span})
                return adj.protrudeOffset > 0
                    ? Object.assign({},record,{along:along,span:span,content:content,protrudeOffset:adj.protrudeOffset})
                    : Object.assign({},record,{along:along,span:span,content:content})
            }
            if(!item)return record
            return Object.assign({},record,{along:record.vertical ? item.y : item.x,
                content:{x:item.x,y:item.y,width:item.width,height:item.height}})
        })
    }
    property var inputRegions: []
    property int revision: 0
    // Optional local expansion shares the output field; it has no extra painter.
    readonly property var capacityNotices: editing ? [] : Layout.capacityNotices(layoutRecords,width,height,Appearance.fontSizeScale)
    readonly property var _deformationsOptions: Object.assign({}, targetFrame?.options ?? configuredLayoutOptions, {
        revealProgressById: root.autoHideProgressById,
        autoHideRevealedById: root.autoHideRevealedById
    })
    readonly property var _clearanceOptions: Object.assign({}, targetFrame?.options ?? configuredLayoutOptions, {
        revealProgressById: root._discreteAutoHideRevealProgressById,
        autoHideRevealedById: root.autoHideRevealedById
    })
    readonly property var clearanceDeformations: (widthMorphActive ? presentedFrame.deformations : (root.editing ? deformations : Layout.localSurfaces(baseRenderedRecords.concat(capacityNotices),width,height,root._clearanceOptions,Appearance.fontSizeScale,AbyssStyle.barThickness)))
        .concat(Layout.detachedClearanceRecords(baseRenderedRecords.filter(r => root.editing || !Layout.effectiveModuleAutoHide(r, root.legacyBarAutoHide) || Boolean(root.autoHideRevealedById[r.id])), width, height))
    readonly property var deformations: widthMorphActive ? presentedFrame.deformations : Layout.localSurfaces(renderedRecords.concat(capacityNotices),width,height,root._deformationsOptions,Appearance.fontSizeScale,AbyssStyle.barThickness)

    property var moduleIds: []
    property var hoveredModuleKinds: ({})
    function setModuleKindHovered(kind, hovered): void {
        if (!kind) return
        const current = Boolean(hoveredModuleKinds[kind])
        if (current === Boolean(hovered)) return
        const next = Object.assign({}, hoveredModuleKinds)
        if (hovered) next[kind] = true
        else delete next[kind]
        hoveredModuleKinds = next
    }
    function syncModuleIds(): void {
        const next = root.deferModules ? [] : activePlacements.filter(p=>p.enabled).map(p=>p.id)
        let changed = next.length !== moduleIds.length
        if (!changed) {
            for (let i = 0; i < next.length; ++i) {
                if (next[i] !== moduleIds[i]) {
                    changed = true
                    break
                }
            }
        }
        if (changed) {
            moduleIds=next
            Qt.callLater(root._resyncAutoHideStateFromDelegates)
        }
        syncAutoHideModuleIds()
        refreshWidthFrame()
    }
    onDeferModulesChanged: syncModuleIds()
    onEditingChanged: {
        syncAutoHideModuleIds()
        Qt.callLater(root._resyncAutoHideStateFromDelegates)
        if (!editing) {
            for (let i = 0; i < modules.count; ++i)
                modules.itemAt(i)?.invalidateInputRegion()
        }
    }
    function itemForId(id): var { return modules.itemAt(moduleIds.indexOf(id)) }
    onActivePlacementsChanged: syncModuleIds()
    Component.onCompleted: {syncModuleIds();frameReady=true}
    Repeater {
        id: modules
        model: root.moduleIds
        onItemAdded: (index,item) => {
            root.inputRegions = root.inputRegions.concat([item.inputRegion])
            root._syncModuleMotionState()
            root.revision++
        }
        onItemRemoved: (index,item) => {
            root.inputRegions = root.inputRegions.filter(region => region !== item.inputRegion)
            root._syncModuleMotionState()
            root.revision++
        }
        AbyssBarModule {
            id: module
            required property string modelData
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
            readonly property bool autoHideActive: !root.editing
                && Layout.effectiveModuleAutoHide(module.placement, root.legacyBarAutoHide)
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
                if (modKind === "taskbar" && popupKind === "dockAppMenu")
                    return true
                return false
            }
            function _genericPopupMatchesModule(popupKind: string): bool {
                if (!module._genericPopupMatchesKind(popupKind, module.kind))
                    return false
                const pEdge = String(GlobalStates.abyssPopupEdge ?? "")
                if (pEdge.length > 0 && module.geometry) {
                    if (module.cornerWrap) {
                        const ce = Layout.cornerEdges(module.wrapCorner)
                        if (pEdge !== ce.horizontal && pEdge !== ce.vertical)
                            return false
                    } else if (pEdge !== module.geometry.edge) {
                        return false
                    }
                    const pAlong = Number(GlobalStates.abyssPopupAlong ?? 0)
                    if (pAlong > 0 && !module.cornerWrap) {
                        const center = Number(module.geometry.along ?? 0) + Number(module.geometry.span ?? 0) * 0.5
                        if (Math.abs(pAlong - center) > Math.max(48, Number(module.geometry.span ?? 0) * 0.75))
                            return false
                    }
                }
                return true
            }
            readonly property bool autoHidePopupHeld:
                Boolean(root.liquidController?.hasPopupAnchoredTo(module))
                || Boolean(module.companionPopup && (
                    Boolean(module.companionPopup.presentationActive)
                    || Boolean(module.companionPopup.requestedVisible)
                    || Boolean(module.companionPopup._lingerVisible)
                ))
                || (GlobalStates.abyssPopupKind.length > 0
                    && GlobalStates.resolveOutputName(GlobalStates.abyssPopupTargetOutput, []) === root.outputName
                    && module._genericPopupMatchesModule(GlobalStates.abyssPopupKind))
                || (module.kind === "notificationActivity"
                    && GlobalStates.notificationCenterExplicitOpen
                    && GlobalStates.notificationCenterPresentationOutput === root.outputName)
                || (root.legacyBarAutoHide && GlobalStates.barPopupHoverHeld(root.outputName))
            readonly property bool cavaPlaybackWanted: module.kind === "cava"
                && module.autoHideActive
                && !root.editing
                && !Appearance.gameModeMinimal
                && (MprisController.anyAudioPlaying || Audio.hasActivePlayback)
            audioWakeProbe: module.cavaPlaybackWanted
            readonly property bool autoHidePointerHeld:
                (module.kind !== "cava" && (module.autoHideTriggerHovered || module.hovered))
                || (root.legacyBarAutoHide && root.forceRevealAll)
                || (GlobalStates.superDown && root.superRevealEnabled)
                || module.autoHidePopupHeld
            readonly property bool cavaAudioHeld: module.kind === "cava"
                && module.autoHideActive
                && module.cavaAudioSignalActive
            readonly property bool autoHideDirectHeld:
                module.autoHidePointerHeld || module.cavaAudioHeld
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
                if (module.autoHidePointerHeld) {
                    autoHideCloseTimer.stop()
                    cavaAudioCloseTimer.stop()
                    module._revealedByAudioOnly = false
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.noteHoverSurfaceActive("abyssModule:" + modelData, true)
                    module.autoHideRevealed = true
                    if (root)
                        root._setAutoHideRevealed(modelData, true, true, true)
                } else if (audioHeldNow) {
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
                    } else if (root.edgeHoverSessionActive) {
                        autoHideCloseTimer.stop()
                        root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                        root.liquidController?.noteHoverSurfaceActive("abyssModule:" + modelData, true)
                    } else {
                        root.liquidController?.noteHoverSurfaceLeave("abyssModule:" + modelData, true)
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
                    if (!module.autoHideActive || module.autoHideDirectHeld || root.edgeHoverSessionActive)
                        return
                    if (root.liquidController) {
                        root.liquidController.requestHoverSurfaceClose("abyssModule:" + modelData, () => {
                            if (!module || !module._isActiveDelegate()) return
                            if (module.autoHideActive && !module.autoHideDirectHeld && !root.edgeHoverSessionActive) {
                                module._revealedByAudioOnly = false
                                module.autoHideRevealed = false
                                root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                            } else if (module.autoHideActive && root.edgeHoverSessionActive && module.autoHideRevealed) {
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
            onAutoHideActiveChanged: {
                if (!module._isActiveDelegate())
                    return
                const audioHeldNow = module.kind === "cava" && module.autoHideActive && module.cavaAudioSignalActive
                const directHeldNow = module.autoHidePointerHeld || audioHeldNow
                if (module.autoHideActive && !directHeldNow) {
                    autoHideCloseTimer.stop()
                    cavaAudioCloseTimer.stop()
                    module._revealedByAudioOnly = false
                    root.liquidController?.cancelHoverSurfaceClose("abyssModule:" + modelData)
                    root.liquidController?.clearHoverSurface("abyssModule:" + modelData)
                    module.autoHideRevealed = false
                } else {
                    if (module.autoHideActive && !module.autoHidePointerHeld && audioHeldNow)
                        module._revealedByAudioOnly = true
                    _syncAutoHideRevealState()
                }
                if (root) {
                    root._setAutoHideRevealed(modelData, module.autoHideRevealed, module.autoHideActive, module.autoHidePointerHeld)
                    root._setAutoHideProgress(modelData, module.autoHideProgress, module.autoHideActive)
                    root._setAutoHideModuleHovered(modelData, module.autoHideActive && module.hovered)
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
                    if (!module._isActiveDelegate())
                        return
                    if (module.autoHideActive && module.autoHideRevealed && !module.autoHideDirectHeld && !module._revealedByAudioOnly)
                        module._syncAutoHideRevealState()
                }
            }
            property real autoHideProgress: (!module.autoHideActive || module.autoHideRevealed) ? 1 : 0
            Behavior on autoHideProgress {
                enabled: AbyssStyle.motionEnabled && Appearance.animationsEnabled && module.autoHideActive
                NumberAnimation {
                    id: autoHideSlideAnim
                    duration: module.kind === "cava" ? Math.max(260, AbyssStyle.motionNormal) : AbyssStyle.motionNormal
                    easing.type: Easing.InOutCubic
                }
            }
            readonly property bool autoHideAnimating: autoHideSlideAnim.running
            onAutoHideAnimatingChanged: if (root) root._syncModuleMotionState()
            onAutoHideProgressChanged: if (module._isActiveDelegate()) root._setAutoHideProgress(modelData, module.autoHideProgress, module.autoHideActive)
            autoHideRevealProgress: module.autoHideActive ? module.autoHideProgress : 1
            readonly property real _autoHideFrac: module.autoHideActive ? Math.max(0, Math.min(1, 1 - module.autoHideProgress)) : 0
            readonly property real _cornerHidePad: Math.max(48, Math.round(AbyssStyle.perimeterRadius + 28))
            autoHideSlideX: {
                if (module._autoHideFrac <= 0.0001) return 0
                if (module.cornerWrap) {
                    const ce = Layout.cornerEdges(module.wrapCorner)
                    const extraInset = module.detached ? Math.max(module.wrapInsetX, module.wrapInsetY) : 0
                    const dist = module.wrapThickness + module._cornerHidePad + extraInset
                    return (ce.vertical === "left" ? -1 : 1) * module._autoHideFrac * dist
                }
                if (module.attachedEdge === "left")
                    return -module._autoHideFrac * (module.x + module.width + 48)
                if (module.attachedEdge === "right")
                    return module._autoHideFrac * (root.width - module.x + 48)
                return 0
            }
            autoHideSlideY: {
                if (module._autoHideFrac <= 0.0001) return 0
                if (module.cornerWrap) {
                    const ce = Layout.cornerEdges(module.wrapCorner)
                    const extraInset = module.detached ? Math.max(module.wrapInsetX, module.wrapInsetY) : 0
                    const dist = module.wrapThickness + module._cornerHidePad + extraInset
                    return (ce.horizontal === "top" ? -1 : 1) * module._autoHideFrac * dist
                }
                if (module.attachedEdge === "top")
                    return -module._autoHideFrac * (module.y + module.height + 48)
                if (module.attachedEdge === "bottom")
                    return module._autoHideFrac * (root.height - module.y + 48)
                return 0
            }
            readonly property bool inputRegionActive: geometry !== undefined
                && !geometry.capacityConflict
                && !(root?.editing ?? false)
                && (!module.autoHideActive || module.autoHideRevealed)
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
                    : module.x
                readonly property real _rawY: module.moduleIconHitOnly
                    ? (module.y + (module.height - module.moduleIconHitSize) / 2)
                    : module.y
                readonly property real _rawW: module.moduleIconHitOnly ? module.moduleIconHitSize : module.width
                readonly property real _rawH: module.moduleIconHitOnly ? module.moduleIconHitSize : module.height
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
            onDetachedChanged: {invalidateInputRegion();settleDimensionChange();syncMeasuredSpan()}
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
            wrapThickness: Number(geometry?.wrapThickness ?? (32 * Appearance.fontSizeScale))
            wrapArcRadius: Number(geometry?.wrapArcRadius ?? 22)
            wrapInsetX: Number(geometry?.wrapInsetX ?? 0)
            wrapInsetY: Number(geometry?.wrapInsetY ?? 0)
            detached: placement?.detached === true && geometry?.detached === true
            detachedShape: String(geometry?.detachedShape ?? "pill")
            innerSpan: Number(geometry?.innerSpan ?? 0)
            innerCross: Number(geometry?.innerCross ?? 0)
            moduleRotation: placement?.rotation !== undefined ? Layout.normalizeRotation(placement.rotation, attachedEdge) : -1
            popupJoinedEdge: placement?.joinCorner && !detached ? Layout.adjacentEdge(geometry,root.width,root.height)
                : (cornerWrap && !detached
                    ? ((attachedEdge === "top" || attachedEdge === "bottom")
                        ? Layout.cornerEdges(wrapCorner).vertical
                        : Layout.cornerEdges(wrapCorner).horizontal)
                    : Layout.joinedCornerForModule(root.presentedLayoutRecords,modelData,root.width,root.height,root.configuredLayoutOptions))
            contentScale: cornerWrap
                ? Math.max(0.25, Math.min(2.6, Number(geometry?.wrapInnerThickness ?? wrapThickness) / Math.max(1, 32 * Appearance.fontSizeScale)))
                : (naturalSpan > 0 ? (((geometry?.designSpan ?? geometry?.span) ?? 0) / naturalSpan) : 1)
            function syncMeasuredSpan(): void {
                if (!root)
                    return
                if (module.cornerWrap || placement?.cornerWrap === true) {
                    if (!module.contentAvailable)
                        root.measure(modelData, 0)
                    else
                        root.measure(modelData, Layout.extent(module.kind, false) * Appearance.fontSizeScale)
                    return
                }
                if (!module.feature && module.contentAvailable)
                    return
                root.measure(modelData, naturalSpan)
            }
            onNaturalSpanChanged: syncMeasuredSpan()
            onContentAvailableChanged: syncMeasuredSpan()
            onFeatureChanged: syncMeasuredSpan()
            onPlacementChanged: syncMeasuredSpan()
            Component.onCompleted: {
                syncMeasuredSpan()
                if (module._isActiveDelegate()) {
                    root._setAutoHideRevealed(modelData, module.autoHideRevealed, module.autoHideActive, module.autoHidePointerHeld)
                    root._setAutoHideProgress(modelData, module.autoHideProgress, module.autoHideActive)
                }
                Qt.callLater(rearmMotion)
            }
            kind: placement?.kind ?? "clock"
            cavaStyle: Layout.normalizeCavaStyle(placement?.cavaStyle)
            outputName: root.outputName
            vertical: placement?.edge === "left" || placement?.edge === "right"
            compact: placement?.compact ?? false
            // No invisible module source: a unified launcher that survives
            // livePlacements is in Module Icon mode and always paints its icon.
            // Stale per-output showIcon=false remains stored for rollback only.
            showIcon: module.unifiedEdgeLauncher ? true : placement?.showIcon !== false
            onNotesEditorFocusChanged: (outputName, focused) => root.notesEditorFocusChanged(outputName, focused)
            visible: geometry !== undefined && !geometry.capacityConflict && (!module.autoHideActive || module.autoHideProgress > 0.001)
            // Prevent mid-slide popup mis-anchoring while auto-hide slides in.
            enabled: !(root?.editing ?? false) && visible && (!module.autoHideActive || (module.autoHideRevealed && (module.autoHideProgress >= 0.90 || module.autoHidePopupHeld)))
            property bool motionReady: false
            property string motionEdge: ""
            property real motionWidth: -1
            property real motionHeight: -1
            readonly property string layoutEdge: geometry?.edge ?? attachedEdge
            readonly property real layoutWidth: geometry?.content.width ?? width
            readonly property real layoutHeight: geometry?.content.height ?? height
            function rearmMotion(): void {
                motionEdge=layoutEdge;motionWidth=layoutWidth;motionHeight=layoutHeight;motionReady=true
            }
            function settleDimensionChange(): void {
                motionReady=false
                xMotion.complete();yMotion.complete()
                Qt.callLater(rearmMotion)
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
            readonly property bool animatePlacement: !root.widthMorphActive && motionReady && motionEdge===attachedEdge && motionWidth===width && Appearance.animationsEnabled
                && !placement?.locked && !root.draggedIds.includes(modelData)
            Behavior on x { enabled:module.animatePlacement && module.motionHeight===module.height && module.cavaProtrusion < 0.01; NumberAnimation { id:xMotion;duration:root.draggedIds.length > 0 ? 75 : Math.min(140,Appearance.animation.elementMove.duration);easing.type:root.draggedIds.length > 0 ? Easing.OutQuad : Easing.OutCubic } }
            Behavior on y { enabled:module.animatePlacement && (module.motionHeight===module.height || module.kind==="cava"); NumberAnimation { id:yMotion;duration:root.draggedIds.length > 0 ? 75 : Math.min(140,Appearance.animation.elementMove.duration);easing.type:root.draggedIds.length > 0 ? Easing.OutQuad : Easing.OutCubic } }
            readonly property bool placementAnimating: xMotion.running || yMotion.running
            onPlacementAnimatingChanged: if (root) root._syncModuleMotionState()
            x: ((module.cavaProtrusion < 0.01 && !root.widthMorphActive) ? Math.round(geometry?.content.x ?? 0) : (geometry?.content.x ?? 0)) + cavaShiftX
            y: module.kind === "cava" && module.vertical && cavaAdjusted
                ? cavaAdjusted.along
                : (!root.widthMorphActive ? Math.round(geometry?.content.y ?? 0) : (geometry?.content.y ?? 0))
            width: geometry?.content.width ?? 0
            height: module.kind === "cava" && module.vertical && cavaAdjusted ? cavaAdjusted.span : (geometry?.content.height ?? 0)
            onInteraction: strength => { if (geometry) root.interaction(geometry.edge,geometry.along+geometry.span/2,geometry.span,strength*geometry.influence) }
            Loader {
                anchors.right:parent.right;anchors.top:parent.top
                active:!root.editing && !!module.geometry?.lockConflict
                sourceComponent:MaterialSymbol {text:"warning";iconSize:14;color:Appearance.colors.colError;Accessible.name:module.geometry?.lockConflict || ""}
            }
            onRequest: kind => { if (geometry) root.popupRequested(kind,geometry.edge,geometry.along+geometry.span/2) }
            onHoverRequest: kind => { if (geometry) root.popupHoveredRequested(kind,geometry.edge,geometry.along+geometry.span/2) }
            onHoverState: (kind, hovered) => {
                if (geometry)
                    root.popupHoverStateChanged(kind,geometry.edge,geometry.along+geometry.span/2,hovered)
            }
            onHoveredChanged: if (module._isActiveDelegate()) {
                root.setModuleKindHovered(module.kind, module.hovered)
                root._setAutoHideModuleHovered(modelData, module.autoHideActive && module.hovered)
            }
            Component.onDestruction: {
                module._destroyed = true
                autoHideCloseTimer.stop()
                cavaAudioCloseTimer.stop()
                if (!root) return
                const currentItem = root.itemForId(modelData)
                if (!currentItem || currentItem === module) {
                    root.setModuleKindHovered(module.kind, false)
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
            readonly property bool isDetached: placement?.detached === true && geometry?.detached === true
            readonly property var ce: isCornerWrap
                ? Layout.cornerEdges(String(geometry?.wrapCorner ?? Layout.cornerWrapCorner(placement) ?? "topLeft"))
                : null
            readonly property string edgeName: String(geometry?.edge ?? placement?.edge ?? "top")
            readonly property bool horizontal: edgeName === "top" || edgeName === "bottom"
            readonly property real edgeLen: horizontal ? root.width : root.height
            readonly property bool isRevealed: Boolean(root.autoHideRevealedById[modelData])
            readonly property real revealedBridgeThick: {
                if (!isRevealed || isCornerWrap || isDetached || !geometry?.content)
                    return 0
                const c = geometry.content
                if (edgeName === "top") return Math.max(0, Number(c.y ?? 0) + 2)
                if (edgeName === "bottom") return Math.max(0, root.height - (Number(c.y ?? 0) + Number(c.height ?? 0)) + 2)
                if (edgeName === "left") return Math.max(0, Number(c.x ?? 0) + 2)
                return Math.max(0, root.width - (Number(c.x ?? 0) + Number(c.width ?? 0)) + 2)
            }
            readonly property real stripThick: Math.max(
                root.autoHideTriggerThickness,
                Layout.edgeThickness(root.configuredLayoutOptions, edgeName),
                revealedBridgeThick
            )
            readonly property real alongStart: Math.max(0, Number(geometry?.along ?? 0) - 12)
            readonly property real alongEnd: Math.min(edgeLen, Number(geometry?.along ?? 0) + Number(geometry?.span ?? 0) + 12)
            readonly property real linearSpan: Math.max(0, alongEnd - alongStart)

            readonly property real cwHThick: isCornerWrap
                ? Math.max(
                    root.autoHideTriggerThickness,
                    Layout.edgeThickness(root.configuredLayoutOptions, ce.horizontal),
                    (isRevealed && isDetached) ? (Number(geometry?.wrapInsetY ?? 0) + 4) : 0
                )
                : 0
            readonly property real cwVThick: isCornerWrap
                ? Math.max(
                    root.autoHideTriggerThickness,
                    Layout.edgeThickness(root.configuredLayoutOptions, ce.vertical),
                    (isRevealed && isDetached) ? (Number(geometry?.wrapInsetX ?? 0) + 4) : 0
                )
                : 0
            readonly property real cwArmH: isCornerWrap ? Math.min(root.width, Number(geometry?.wrapArmH ?? 96) + (isDetached ? Number(geometry?.wrapInsetX ?? 0) : 0) + 16) : 0
            readonly property real cwArmV: isCornerWrap ? Math.min(root.height, Number(geometry?.wrapArmV ?? 96) + (isDetached ? Number(geometry?.wrapInsetY ?? 0) : 0) + 16) : 0
            readonly property real cwHX: isCornerWrap ? (ce.hStart ? 0 : Math.max(0, root.width - cwArmH)) : 0
            readonly property real cwHY: isCornerWrap ? (ce.horizontal === "top" ? 0 : Math.max(0, root.height - cwHThick)) : 0
            readonly property real cwVX: isCornerWrap ? (ce.vertical === "left" ? 0 : Math.max(0, root.width - cwVThick)) : 0
            readonly property real cwVY: isCornerWrap ? (ce.vStart ? 0 : Math.max(0, root.height - cwArmV)) : 0

            visible: triggerActive
            x: 0; y: 0; width: root.width; height: root.height

            Item {
                id: linearStrip
                visible: ahTrigger.triggerActive && !ahTrigger.isCornerWrap && ahTrigger.linearSpan > 0
                x: ahTrigger.horizontal ? ahTrigger.alongStart : (ahTrigger.edgeName === "right" ? Math.max(0, root.width - ahTrigger.stripThick) : 0)
                y: ahTrigger.horizontal ? (ahTrigger.edgeName === "bottom" ? Math.max(0, root.height - ahTrigger.stripThick) : 0) : ahTrigger.alongStart
                width: ahTrigger.horizontal ? ahTrigger.linearSpan : ahTrigger.stripThick
                height: ahTrigger.horizontal ? ahTrigger.stripThick : ahTrigger.linearSpan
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
            Connections {
                target: root
                function onWidthChanged(): void { ahTrigger._invalidateTrigger() }
                function onHeightChanged(): void { ahTrigger._invalidateTrigger() }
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
            Accessible.name: Translation.tr(modelData.message)+" "+Translation.tr("Edit layout")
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
