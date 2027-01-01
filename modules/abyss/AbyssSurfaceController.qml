import QtQuick
import Quickshell
import qs.modules.abyss.looks
import "looks/AbyssBodyPlacement.js" as BodyPlacement
import "looks/AbyssGeometry.js" as Geometry
import "looks/AbyssVacancyBorrowing.js" as VacancyBorrowing

// One controller per output. Content and input are not inferred from pixels.
QtObject {
    id: root
    property string outputName: ""
    property var participants: ({})
    readonly property AbyssPyramidCoordinator pyramidCoordinator:
        AbyssPyramidCoordinator { controller: root }
    property var moduleRecords: []
    // Source modules retain pointer priority over the popup bridge they own.
    property var sourceInputRegions: []
    property int presentationOrder: 0
    function nextPresentationOrder(): int { return ++presentationOrder }
    property int vacancyInteractionOrder: 0
    function nextVacancyInteractionOrder(): int {
        return ++vacancyInteractionOrder
    }

    // ─── Global FIFO Hover-Order Close Sequencer ───
    // Surfaces that coexist via pointer hover (Edgebars, Sidebars, StyledPopups,
    // Generic Popups, Dock, Recording) close in strict first-hovered-first-closed
    // (FIFO) order whenever focus/hover leaves them together.
    property int _fifoHoverSeq: 0
    property var _fifoHoverState: ({})
    property int fifoCloseStepMs: 160
    property int fifoWaitCapMs: 850
    property string _fifoLastClosedId: ""
    property real _fifoLastCloseStartedMs: 0
    property var _externalClosingStartedMs: ({})

    readonly property Timer _fifoStaggerTimer: Timer {
        interval: Math.max(1, root.fifoCloseStepMs)
        repeat: false
        onTriggered: root._drainFifoCloseQueue()
    }
    readonly property Timer _fifoWaitTimer: Timer {
        interval: 50
        repeat: false
        onTriggered: root._drainFifoCloseQueue()
    }
    // 1-frame coalescing batch timer so multiple surfaces losing focus/hover in the
    // same Qt event turn (arbitrary signal order) are always drained in strict FIFO hover order.
    readonly property Timer _fifoBatchTimer: Timer {
        interval: 16
        repeat: false
        onTriggered: root._drainFifoCloseQueue()
    }

    function hoverOrderFor(surfaceId): int {
        const key = String(surfaceId ?? "")
        return key.length > 0 ? Number(root._fifoHoverState[key]?.order ?? 0) : 0
    }

    function noteHoverSurfaceActive(surfaceId, autoClosable = true): void {
        const key = String(surfaceId ?? "")
        if (key.length === 0) return
        const existing = root._fifoHoverState[key]
        const next = Object.assign({}, root._fifoHoverState)
        // Preserve the original first-hover sequence number while the surface remains open.
        next[key] = {
            order: (existing && existing.order > 0 && !existing.closing)
                ? existing.order : (++root._fifoHoverSeq),
            hovered: true,
            autoClosable: Boolean(autoClosable),
            pendingClose: false,
            closing: false,
            closeFn: null,
            pendingSinceMs: 0
        }
        root._fifoHoverState = next
        // Re-activating (or preserving via paired peer) an earlier surface
        // immediately unblocks any later pending surface instead of waiting
        // for the next wait-timer tick.
        root._drainFifoCloseQueue()
    }

    function noteHoverSurfaceLeave(surfaceId, autoClosable = true, createIfMissing = false): void {
        const key = String(surfaceId ?? "")
        if (key.length === 0) return
        const existing = root._fifoHoverState[key] ?? null
        if (!existing) {
            if (!createIfMissing || !autoClosable) return
            const next = Object.assign({}, root._fifoHoverState)
            next[key] = {
                order: (++root._fifoHoverSeq),
                hovered: false,
                autoClosable: true,
                pendingClose: false,
                closing: false,
                closeFn: null,
                pendingSinceMs: 0
            }
            root._fifoHoverState = next
            return
        }
        const next = Object.assign({}, root._fifoHoverState)
        next[key] = Object.assign({}, existing, {
            hovered: false,
            autoClosable: Boolean(autoClosable)
        })
        root._fifoHoverState = next
    }

    function cancelHoverSurfaceClose(surfaceId): void {
        const key = String(surfaceId ?? "")
        const existing = key.length > 0 ? root._fifoHoverState[key] : null
        if (!existing || (!existing.pendingClose && !existing.closing)) return
        const next = Object.assign({}, root._fifoHoverState)
        next[key] = Object.assign({}, existing, {
            pendingClose: false,
            closing: false,
            closeFn: null,
            pendingSinceMs: 0
        })
        root._fifoHoverState = next
        root._drainFifoCloseQueue()
    }

    function clearHoverSurface(surfaceId): void {
        const key = String(surfaceId ?? "")
        if (key.length === 0 || root._fifoHoverState[key] === undefined) return
        const next = Object.assign({}, root._fifoHoverState)
        delete next[key]
        root._fifoHoverState = next
        root._drainFifoCloseQueue()
    }

    function requestHoverSurfaceClose(surfaceId, closeFn): bool {
        const key = String(surfaceId ?? "")
        if (key.length === 0 || typeof closeFn !== "function")
            return false
        const existing = root._fifoHoverState[key]
        const now = Date.now()
        const next = Object.assign({}, root._fifoHoverState)
        next[key] = {
            order: (existing && existing.order > 0) ? existing.order : (++root._fifoHoverSeq),
            hovered: false,
            autoClosable: true,
            pendingClose: true,
            closing: false,
            closeFn: closeFn,
            pendingSinceMs: existing?.pendingSinceMs > 0 ? existing.pendingSinceMs : now
        }
        root._fifoHoverState = next
        if (!root._fifoStaggerTimer.running && !root._fifoBatchTimer.running)
            root._fifoBatchTimer.start()
        return Boolean(root._fifoHoverState[key]?.pendingClose)
    }

    function _surfaceCloseDescriptor(surfaceId, layoutOnly = false): var {
        const key = String(surfaceId ?? "")
        const p = root.participants[key] ?? null
        const tx = root.pyramidCoordinator?.closings?.[key] ?? null
        const edge = layoutOnly
            ? String(tx?.descriptor?.edge ?? p?.placementRequest?.record?.edge ?? p?.edge ?? "")
            : String(tx?.descriptor?.edge ?? p?.geometry?.edge ?? p?.placementRequest?.record?.edge ?? "")
        const placement = layoutOnly
            ? (tx?.placement ?? root.bodyPlacements?.[key] ?? null)
            : (tx?.placement ?? p?.visualPlacement ?? root.bodyPlacements?.[key] ?? null)
        // While an open stacked popup is still animating its inward shift (e.g. frame 0
        // after a larger SysTrayMenu opens beneath Wi-Fi/Bluetooth), preserve the higher
        // allocator inward tier so Pyramid close ordering never treats the outer tip as base.
        const visualInward = placement ? Math.max(0, Number(placement.inward ?? 0)) : 0
        const targetInward = (!tx && p?.placementRequest?.open === true && root.bodyPlacements?.[key])
            ? Math.max(0, Number(root.bodyPlacements[key].inward ?? 0))
            : 0
        const inward = Math.max(visualInward, targetInward)
        const rec = layoutOnly
            ? (tx?.fullRecord ?? p?.placementRequest?.record ?? null)
            : (tx?.fullRecord ?? p?.placementRequest?.record ?? p?.restingRecord ?? p?.geometry ?? null)
        const area = rec ? Math.max(0, Number(rec.span ?? 0)) * Math.max(0, Number(rec.targetDepth ?? rec.depth ?? 0)) : 0
        let descriptor = tx?.descriptor ?? null
        if (!descriptor && p?.placementRequest)
            descriptor = root.pyramidCoordinator?._descriptor(p.placementRequest, placement) ?? null
        if (!descriptor && edge.length > 0 && rec) {
            const horizontal = edge === "top" || edge === "bottom"
            const content = placement?.content ?? rec.content ?? rec.surface ?? ({})
            const startRaw = horizontal
                ? Number(content.x ?? placement?.along ?? rec.along ?? 0)
                : Number(content.y ?? placement?.along ?? rec.along ?? 0)
            const extentRaw = horizontal
                ? Number(content.width ?? placement?.span ?? rec.span ?? 0)
                : Number(content.height ?? placement?.span ?? rec.span ?? 0)
            const start = Number.isFinite(startRaw) ? startRaw : 0
            const extent = Math.max(0, Number.isFinite(extentRaw) ? extentRaw : 0)
            descriptor = {
                edge: edge,
                tangentStart: start,
                tangentEnd: start + extent,
                proximity: Math.max(0, Number(p?.placementRequest?.stackProximity ?? 24))
            }
        }
        const req = p?.placementRequest ?? null
        const isDetachedIsland = Boolean(
            (req?.floatingPopup === true && req?.allowInward === false)
            || (p?.geometry?.floating === true && (!req || req.allowInward === false)))
        const order = Number(root._fifoHoverState[key]?.order ?? 0)
        return {
            key: key,
            edge: edge,
            inward: inward,
            inwardKey: Math.round(inward),
            area: area,
            areaKey: Math.round(area),
            descriptor: descriptor,
            detachedIsland: isDetachedIsland,
            order: order,
            groupMinOrder: order
        }
    }

    function _buildCloseOrderMeta(state): var {
        const stateKeys = Object.keys(state)
        const allMap = ({})
        for (const k of stateKeys)
            allMap[k] = root._surfaceCloseDescriptor(k)
        for (const k of Object.keys(root.participants)) {
            if (!allMap[k])
                allMap[k] = root._surfaceCloseDescriptor(k)
        }
        const closings = root.pyramidCoordinator?.closings ?? ({})
        for (const k of Object.keys(closings)) {
            if (!allMap[k])
                allMap[k] = root._surfaceCloseDescriptor(k)
        }

        const keys = Object.keys(allMap)
        const parent = ({})
        for (const k of keys)
            parent[k] = k
        function find(x) {
            while (parent[x] !== x) {
                parent[x] = parent[parent[x]]
                x = parent[x]
            }
            return x
        }
        function join(a, b) {
            const ra = find(a), rb = find(b)
            if (ra !== rb)
                parent[rb] = ra
        }

        const coord = root.pyramidCoordinator
        if (coord) {
            for (let i = 0; i < keys.length; ++i) {
                const a = allMap[keys[i]]
                if (!a.edge || !a.descriptor || a.detachedIsland) continue
                for (let j = i + 1; j < keys.length; ++j) {
                    const b = allMap[keys[j]]
                    if (a.edge !== b.edge || !b.descriptor || b.detachedIsland) continue
                    if (a.inward <= 0.5 && b.inward <= 0.5) continue
                    if (coord._pyramidDescriptorsRelated(a.descriptor, b.descriptor))
                        join(a.key, b.key)
                }
            }
        }

        const groupMembers = ({})
        for (const k of stateKeys) {
            const rk = find(k)
            if (!groupMembers[rk]) groupMembers[rk] = []
            groupMembers[rk].push(k)
        }
        for (const rk of Object.keys(groupMembers)) {
            const members = groupMembers[rk]
            let minOrd = Infinity
            for (const k of members) {
                const st = state[k]
                if (!st) continue
                if (st.pendingClose || st.closing || (st.autoClosable && !st.hovered)) {
                    const ord = allMap[k].order
                    if (ord > 0 && ord < minOrd)
                        minOrd = ord
                }
            }
            if (minOrd < Infinity) {
                for (const k of members)
                    allMap[k].groupMinOrder = minOrd
            }
        }

        const meta = ({})
        for (const k of stateKeys)
            meta[k] = allMap[k]
        return meta
    }

    function _compareCloseMeta(a, b): int {
        if (!a || !b) return 0
        return (a.groupMinOrder - b.groupMinOrder)
            || (b.inwardKey - a.inwardKey)
            || (a.areaKey - b.areaKey)
            || (a.order - b.order)
            || a.key.localeCompare(b.key)
    }

    function _stackedPeersAbove(surfaceId, layoutOnly = false): var {
        const key = String(surfaceId ?? "")
        if (key.length === 0) return []
        const mine = root._surfaceCloseDescriptor(key, layoutOnly)
        if (!mine.edge || !mine.descriptor || mine.detachedIsland) return []
        const coord = root.pyramidCoordinator
        if (!coord) return []

        const all = ({})
        all[key] = mine
        for (const k of Object.keys(root.participants)) {
            if (!all[k]) all[k] = root._surfaceCloseDescriptor(k, layoutOnly)
        }
        for (const k of Object.keys(coord.closings ?? ({}))) {
            if (!all[k]) all[k] = root._surfaceCloseDescriptor(k, layoutOnly)
        }

        const frontier = [mine.descriptor]
        const inGroup = ({})
        inGroup[key] = true
        let changed = true
        while (changed) {
            changed = false
            for (const otherId of Object.keys(all)) {
                if (inGroup[otherId]) continue
                const other = all[otherId]
                if (other.edge !== mine.edge || !other.descriptor || other.detachedIsland) continue
                if (mine.inward <= 0.5 && other.inward <= 0.5 && frontier.length === 1) continue
                if (!frontier.some(d => coord._pyramidDescriptorsRelated(d, other.descriptor)))
                    continue
                inGroup[otherId] = true
                frontier.push(other.descriptor)
                changed = true
            }
        }

        const above = []
        for (const otherId of Object.keys(inGroup)) {
            if (otherId === key) continue
            const other = all[otherId]
            if (other.inward > mine.inward + 0.5)
                above.push(other)
        }
        return above
    }

    function hasStackedClosePeerAbove(surfaceId): bool {
        const coord = root.pyramidCoordinator
        for (const other of root._stackedPeersAbove(surfaceId, true)) {
            const otherId = other.key
            const h = root._fifoHoverState[otherId]
            if (h && (!h.hovered || h.pendingClose || h.closing))
                return true
            const tx = coord?.closings?.[otherId]
            if (tx && tx.phase === "closing")
                return true
        }
        return false
    }

    function _hasClosingPeerAbove(candidateKey, candMeta, state, now): bool {
        if (!candMeta || !candMeta.edge || !candMeta.descriptor)
            return false
        const coord = root.pyramidCoordinator
        for (const other of root._stackedPeersAbove(candidateKey)) {
            const otherId = other.key
            const h = state[otherId]
            if (h && h.hovered && !h.closing)
                continue
            const op = root.participants[otherId]
            const oGeom = op?.geometry ?? null
            const oProg = Number(oGeom?.progress ?? 0)
            const oEdge = String(oGeom?.edge ?? other.edge)
            if (oEdge !== candMeta.edge || oProg <= 0.015)
                continue
            const isClosing = Boolean(
                (h && h.closing)
                || coord?.closings?.[otherId]?.phase === "closing"
                || (op && !op.placementRequest?.open))
            if (!isClosing)
                continue
            const txStarted = Number(coord?.closings?.[otherId]?.startedMs ?? 0)
            let started = txStarted > 0 ? txStarted
                : (otherId === root._fifoLastClosedId ? root._fifoLastCloseStartedMs : 0)
            if (!(started > 0)) {
                started = Number(root._externalClosingStartedMs[otherId] ?? 0)
                if (!(started > 0)) {
                    started = now
                    root._externalClosingStartedMs[otherId] = now
                }
            }
            const closingWaitCapMs = Math.max(520, (AbyssStyle.motionNormal * 2) + 120)
            if ((now - started) < closingWaitCapMs)
                return true
        }
        return false
    }

    function _onClosingSurfaceSettled(surfaceId): void {
        const key = String(surfaceId ?? "")
        if (key.length > 0 && root._externalClosingStartedMs[key] !== undefined)
            delete root._externalClosingStartedMs[key]
        if (root._fifoWaitTimer.running)
            root._drainFifoCloseQueue()
    }

    function _drainFifoCloseQueue(): void {
        const state = root._fifoHoverState
        const pendingKeys = []
        for (const k of Object.keys(state)) {
            if (state[k]?.pendingClose)
                pendingKeys.push(k)
        }
        if (pendingKeys.length === 0) {
            root._fifoWaitTimer.stop()
            root._fifoWaitTimer.interval = 50
            return
        }
        if (root._fifoStaggerTimer.running)
            return

        const meta = root._buildCloseOrderMeta(state)
        pendingKeys.sort((a, b) => root._compareCloseMeta(meta[a], meta[b]))
        const candidateKey = pendingKeys[0]
        const candidate = state[candidateKey]
        const now = Date.now()

        // If a logically earlier surface (earlier hover group OR smaller/deeper
        // stacked tier in the same Pyramid group) also lost hover and hasn't
        // finished its own short dwell timer yet, wait briefly so it slides closed first.
        // Also never pull a Pyramid base out while an outer stacked peer above it in
        // the same group is still hovered or still waiting on its longer idleDismiss timer.
        const candMeta = meta[candidateKey]
        const stackedAboveSet = ({})
        for (const peer of root._stackedPeersAbove(candidateKey))
            stackedAboveSet[peer.key] = true
        let earlierUnhovered = false
        let stackedUnhoveredTip = false
        let stackedHoveredTip = false
        for (const k of Object.keys(state)) {
            if (k === candidateKey) continue
            const other = state[k]
            if (!other) continue
            const isStackedAbove = Boolean(stackedAboveSet[k])
                && Number(meta[k]?.inward ?? 0) > Number(candMeta?.inward ?? 0) + 0.5
            if (isStackedAbove && other.autoClosable && other.hovered && !other.closing && !other.pendingClose) {
                stackedHoveredTip = true
                break
            }
            if (root._compareCloseMeta(meta[k], candMeta) >= 0) continue
            if (other.autoClosable && !other.hovered && !other.closing && !other.pendingClose) {
                earlierUnhovered = true
                if (isStackedAbove)
                    stackedUnhoveredTip = true
            }
        }
        if (stackedHoveredTip) {
            root._fifoWaitTimer.interval = 50
            root._fifoWaitTimer.restart()
            return
        }
        const effectiveWaitCapMs = stackedUnhoveredTip
            ? Math.max(root.fifoWaitCapMs, 1500)
            : root.fifoWaitCapMs
        if (earlierUnhovered && (now - candidate.pendingSinceMs) < effectiveWaitCapMs) {
            root._fifoWaitTimer.interval = 50
            root._fifoWaitTimer.restart()
            return
        }

        // Wait until the previously closed surface on the same edge (or any
        // stacked peer above this surface, including non-FIFO OSD/Toast/Notification)
        // has visually finished sliding closed (progress <= 0.015) so sequential
        // close beats never overlap or pull away mid-slide.
        const prevId = root._fifoLastClosedId
        const candEdge = String(root.participants[candidateKey]?.geometry?.edge ?? "")
        const closingWaitCapMs = Math.max(520, (AbyssStyle.motionNormal * 2) + 120)
        if (prevId && prevId !== candidateKey && candEdge !== "") {
            const prevEntry = state[prevId]
            const prevReopened = Boolean(prevEntry && prevEntry.hovered && !prevEntry.closing)
            const prevGeom = root.participants[prevId]?.geometry ?? null
            const prevEdge = String(prevGeom?.edge ?? "")
            const prevProg = Number(prevGeom?.progress ?? 0)
            if (!prevReopened && prevEdge === candEdge && prevProg > 0.015
                    && (now - root._fifoLastCloseStartedMs) < closingWaitCapMs) {
                root._fifoWaitTimer.interval = 24
                root._fifoWaitTimer.restart()
                return
            }
        }
        if (root._hasClosingPeerAbove(candidateKey, meta[candidateKey], state, now)) {
            root._fifoWaitTimer.interval = 24
            root._fifoWaitTimer.restart()
            return
        }

        root._fifoWaitTimer.stop()
        root._fifoWaitTimer.interval = 50
        const fn = candidate.closeFn
        const next = Object.assign({}, state)
        next[candidateKey] = Object.assign({}, candidate, {
            pendingClose: false,
            closing: true,
            closeFn: null
        })
        root._fifoHoverState = next
        root._fifoLastClosedId = candidateKey
        root._fifoLastCloseStartedMs = now

        // Arm stagger before invoking callback if additional queued/unhovered later peers exist.
        const hasLaterWaiter = pendingKeys.length > 1 || Object.keys(next).some(k => {
            if (k === candidateKey) return false
            const other = next[k]
            return Boolean(other && root._compareCloseMeta(meta[candidateKey], meta[k]) < 0
                && other.autoClosable && !other.hovered && !other.closing)
        })
        if (hasLaterWaiter)
            root._fifoStaggerTimer.restart()

        if (typeof fn === "function")
            fn()
    }
    readonly property var placementRequests: {
        const mapped = Object.keys(participants)
            .map(key => participants[key]?.placementRequest)
        // Finish all participant reads before the original filter predicates.
        // Only this fresh, unpublished map result is compacted.
        let kept = 0
        for (let i = 0; i < mapped.length; ++i) {
            const request = mapped[i]
            if (request !== null && request !== undefined)
                mapped[kept++] = request
        }
        mapped.length = kept
        return mapped
    }
    // Hover is intentionally absent: vacancy geometry is automatic and must
    // not churn when the pointer crosses a body that is itself moving.
    readonly property var vacancyParticipants: Object.keys(participants)
        .map(key => ({
            id:key,
            role:String(participants[key]?.vacancyRole ?? ""),
            expandHorizontal:Boolean(participants[key]?.vacancyExpandHorizontal),
            expandVertical:Boolean(participants[key]?.vacancyExpandVertical)
        }))
    property var externalBlockers: []
    readonly property bool modalBodyActive: Object.keys(participants).some(key =>
        Boolean(participants[key]?.placementRequest?.open
            && participants[key]?.placementRequest?.intent === "modal"))
    readonly property var _resolvedPlacementRequests: {
        const base = placementRequests
        const keys = Object.keys(participants)
        let hasBuilder = false
        for (let i = 0; i < keys.length; ++i) {
            if (typeof participants[keys[i]]?.requestBuilder === "function") {
                hasBuilder = true
                break
            }
        }
        if (!hasBuilder)
            return base
        const out = []
        for (let i = 0; i < keys.length; ++i) {
            const p = participants[keys[i]]
            const req = typeof p?.requestBuilder === "function"
                ? p.requestBuilder()
                : p?.placementRequest
            if (req !== null && req !== undefined)
                out.push(req)
        }
        return out
    }
    readonly property var baseBodyPlacements: BodyPlacement.arrange(
        _resolvedPlacementRequests,outputWidth,outputHeight,edgeInsets,18,externalBlockers,connectionSoftness)
    readonly property var bodyPlacements: VacancyBorrowing.resolve(
        _resolvedPlacementRequests,vacancyParticipants,baseBodyPlacements,
        outputWidth,outputHeight,edgeInsets,18,externalBlockers,connectionSoftness)
    property real outputWidth: 1920
    property real outputHeight: 1080
    property bool presented: true
    property Item presentationItem: null
    property Item fadeBackdropParent: null
    property Item sharedFrostedBackdropTex: null
    property bool sharedFrostedBackdropReady: false
    property string sharedFrostedWallpaperUrl: ""
    property real sharedFrostedBlurAmount: -1
    property var edgeInsets: ({left:16,top:48,right:16,bottom:16})
    property var cornerWidthInsets: edgeInsets
    property var roundZeroCorners: ({})
    // Backward-compatible single host used by isolated tests/legacy callers.
    // Production Abyss registers stable popup slots instead, allowing several
    // mature StyledPopup instances to coexist without dismissing each other.
    property var popupHost: null
    readonly property int popupCapacity: 6
    property var popupSlots: [null, null, null, null, null, null]
    property var popupHosts: ({})
    property var _pendingPresentPopups: []
    property bool sharedEdgeHoverEnabled: false
    property bool sharedEdgeHoverActive: false
    property bool hoverInteractionsSuppressed: false
    property int popupOrder: 0
    signal floatingIslandPopupPresented(var popup)
    function _isFloatingIslandPopup(popup): bool {
        return Boolean(popup?._liquidAnchor?.detached)
            && !Boolean(popup?._liquidAnchor?.edgebarCornerAnchor)
    }
    function dismissFloatingIslandPopups(exceptPopup = null): void {
        if (_pendingPresentPopups.length > 0) {
            _pendingPresentPopups = _pendingPresentPopups.filter(p =>
                p === exceptPopup || !root._isFloatingIslandPopup(p))
        }
        for (let i = 0; i < popupSlots.length; ++i) {
            const peer = popupSlots[i]?.popup
            if (!peer || peer === exceptPopup || !root._isFloatingIslandPopup(peer))
                continue
            if (!(peer._gracefulDismissal ?? false)) {
                if (typeof peer.retractPresentation === "function")
                    peer.retractPresentation()
                else
                    peer.dismissPresentation()
            }
        }
    }
    readonly property var popupEntries: popupSlots.filter(entry => entry !== null)
        .sort((a,b) => a.order-b.order)
    readonly property var activePopups: popupEntries.map(entry => entry.popup)
    readonly property var activePopup: popupEntries.length > 0
        ? popupEntries[popupEntries.length-1].popup : null
    readonly property Item popupHome: popupEntries.length > 0
        ? popupEntries[popupEntries.length-1].home : null
    readonly property bool popupsOpen: popupEntries.some(entry =>
        entry.popup?.presentationActive ?? false)
    readonly property var popupInputBounds: popupSlots.map((entry,index) => {
        if (!entry) return null
        return participants["styledPopup" + index]?.inputBounds ?? null
    }).filter(rect => rect && rect.width > 0 && rect.height > 0)
    // Match StyledPopup's native focus contract while several mature popups
    // share one layer-shell window. The newest *focus-requesting* visible popup
    // owns the mode; a newer passive popup does not steal an older editor lease.
    // keyboardFocus alone is OnDemand, exactly like StyledPopup. Exclusive is an
    // explicit opt-in through exclusiveKeyboardFocus.
    readonly property var popupFocusOwner: {
        const entries = popupEntries.slice().reverse()
        for (const entry of entries) {
            const popup = entry?.popup ?? null
            if (!popup || (!(popup.keyboardFocus ?? false)
                    && !(popup.keyboardFocusOnDemand ?? false)))
                continue
            const slot = root._popupSlot(popup)
            if (slot < 0) continue
            const rect = participants["styledPopup" + slot]?.inputBounds
            if (rect && rect.width > 0 && rect.height > 0)
                return popup
        }
        return null
    }
    readonly property bool popupExclusiveFocus: popupFocusOwner !== null
        && (popupFocusOwner.keyboardFocus ?? false)
        && (popupFocusOwner.exclusiveKeyboardFocus ?? false)
    readonly property bool popupOnDemandFocus: popupFocusOwner !== null
        && !popupExclusiveFocus

    function _popupSlot(popup): int {
        for (let i=0; i<popupSlots.length; ++i)
            if (popupSlots[i]?.popup === popup) return i
        return -1
    }
    function _popupHost(index): var {
        return popupHosts[String(index)] ?? (index === 0 ? popupHost : null)
    }
    function _rehostPopup(index): void {
        const entry = popupSlots[index]
        const host = _popupHost(index)
        if (!entry || !host || !entry.popup?.contentItem) return
        const popup = entry.popup
        const item = popup.contentItem
        item.parent = host.contentParent
        item.x = 0
        item.y = 0
        item.width = Qt.binding(() => host.contentParent.width)
        item.height = Qt.binding(() => host.contentParent.height)
        item.visible = Qt.binding(() => popup.presentationActive)
        popup.presentationWindow = presentationItem?.QsWindow?.window ?? null
    }
    function registerPopupHost(index, host): void {
        if (index < 0 || index >= popupCapacity || !host) return
        const next = Object.assign({}, popupHosts)
        next[String(index)] = host
        popupHosts = next
        _rehostPopup(index)
    }
    function unregisterPopupHost(index, host): void {
        if (popupHosts[String(index)] !== host) return
        const entry = popupSlots[index]
        if (entry?.popup?.contentItem && entry.home
                && entry.popup.contentItem.parent === host.contentParent) {
            entry.popup.contentItem.parent = entry.home
            entry.popup.contentItem.visible = Qt.binding(() => entry.popup.presentationActive)
        }
        const next = Object.assign({}, popupHosts)
        delete next[String(index)]
        popupHosts = next
    }
    function presentPopup(popup): void {
        if (!popup || !popup.contentItem) return
        const isIsland = root._isFloatingIslandPopup(popup)
        const existing = _popupSlot(popup)
        if (existing >= 0) {
            if (isIsland && popup.requestedVisible) {
                root.dismissFloatingIslandPopups(popup)
                root.floatingIslandPopupPresented(popup)
            }
            _rehostPopup(existing)
            return
        }

        if (isIsland) {
            root.dismissFloatingIslandPopups(popup)
            root.floatingIslandPopupPresented(popup)
        }

        let slot = -1
        for (let i=0; i<popupCapacity; ++i) {
            if (popupSlots[i] === null || popupSlots[i] === undefined) {
                slot = i
                break
            }
        }
        if (slot < 0) {
            // Retract the oldest mature popup smoothly and resume the pending
            // presentation once its slot releases instead of spinning synchronously.
            const oldestEntry = popupEntries.find(entry => !(entry.popup?._gracefulDismissal ?? false))
                ?? popupEntries[0]
            const oldest = oldestEntry?.popup
            if (_pendingPresentPopups.indexOf(popup) < 0)
                _pendingPresentPopups = _pendingPresentPopups.concat([popup])
            if (oldest && oldest !== popup && !(oldest._gracefulDismissal ?? false)) {
                if (typeof oldest.retractPresentation === "function")
                    oldest.retractPresentation()
                else
                    oldest.dismissPresentation()
            }
            return
        }

        if (_pendingPresentPopups.length > 0)
            _pendingPresentPopups = _pendingPresentPopups.filter(p => p !== popup)

        const next = popupSlots.slice()
        next[slot] = {
            popup: popup,
            home: popup.contentItem.parent,
            order: ++popupOrder
        }
        popupSlots = next
        popup.presentationWindow = presentationItem?.QsWindow?.window ?? null
        if (root._popupHost(slot))
            root._rehostPopup(slot)
        else
            Qt.callLater(() => root._rehostPopup(slot))
    }
    property var hoveredPopup: null
    property bool _claimingPopupHover: false
    function claimPopupHover(popup): void {
        if (!popup) return
        _claimingPopupHover = true
        if (hoveredPopup && hoveredPopup !== popup)
            hoveredPopup = null
        if (!root.sharedEdgeHoverEnabled || root._isFloatingIslandPopup(popup)) {
            for (let i = 0; i < popupSlots.length; ++i) {
                const peer = popupSlots[i]?.popup
                if (peer && peer !== popup && peer._cancelSemanticHold
                        && (!root.sharedEdgeHoverEnabled || root._isFloatingIslandPopup(peer)))
                    peer._cancelSemanticHold()
            }
        }
        hoveredPopup = popup
        _claimingPopupHover = false
    }
    function releasePopupHover(popup): void {
        if (hoveredPopup === popup)
            hoveredPopup = null
    }
    function releasePopup(popup, restore = true): void {
        if (hoveredPopup === popup)
            hoveredPopup = null
        if (_pendingPresentPopups.length > 0)
            _pendingPresentPopups = _pendingPresentPopups.filter(p => p && p !== popup && p.presentationActive)
        const slot = _popupSlot(popup)
        if (slot < 0) return
        const entry = popupSlots[slot]
        popup.presentationWindow = null
        popup._bodyHovered = false
        popup._contentHovered = false
        if (restore && popup?.contentItem) {
            popup.contentItem.parent = entry?.home ?? null
            popup.contentItem.visible = Qt.binding(() => popup.presentationActive)
        }
        const next = popupSlots.slice()
        next[slot] = null
        popupSlots = next
        while (_pendingPresentPopups.length > 0) {
            const pending = _pendingPresentPopups[0]
            _pendingPresentPopups = _pendingPresentPopups.slice(1)
            if (pending && pending.presentationActive && root._popupSlot(pending) < 0) {
                Qt.callLater(() => {
                    if (pending && pending.presentationActive && root._popupSlot(pending) < 0)
                        root.presentPopup(pending)
                })
                break
            }
        }
    }
    function dismissPopups(): void {
        _pendingPresentPopups = []
        activePopups.slice().reverse().forEach(popup => popup?.dismissPresentation())
    }
    function _rectsOverlap(a, b, gap = 0): bool {
        if (!a || !b) return false
        return a.x < b.x + b.width + gap
            && a.x + a.width + gap > b.x
            && a.y < b.y + b.height + gap
            && a.y + a.height + gap > b.y
    }
    function participantOverlapsRect(identity, rect, gap = 0): bool {
        const request = participants[identity]?.placementRequest
        if (!(request?.open ?? false)) return false
        return root._rectsOverlap(request?.record?.surface, rect, gap)
    }
    function hasPopupOverlapRect(rect, gap = 0): bool {
        for (let i = 0; i < popupSlots.length; ++i) {
            const entry = popupSlots[i]
            if (!entry || !(entry.popup?.presentationActive ?? false))
                continue
            if (root.participantOverlapsRect("styledPopup" + i, rect, gap))
                return true
        }
        return false
    }
    function hasPopupAnchoredTo(anchor): bool {
        if (!anchor)
            return false
        return popupEntries.some(entry =>
            (entry.popup?.presentationActive ?? false)
            && entry.popup?._liquidAnchor === anchor)
    }
    function hasPopupOnEdge(edge): bool {
        return popupEntries.some(entry => (entry.popup?.presentationActive ?? false)
            && entry.popup?._attachmentEdge === edge)
    }
    onPresentedChanged: if (!presented) { finishClosingDialog(); dismissPopups() }
    property var activeDialog: null
    property Item dialogHome: null
    property var closingDialog: null
    property Item closingDialogHome: null
    property bool closingDialogRestore: true
    readonly property var presentedDialog: activeDialog ?? closingDialog
    property var dialogHost: null
    readonly property Connections _dialogHostConnections: Connections {
        target: root.dialogHost
        ignoreUnknownSignals: true
        function onProgressChanged() {
            if (root.closingDialog && !root.activeDialog
                    && Number(root.dialogHost?.progress ?? 0) <= 0.001) {
                root.finishClosingDialog()
            }
        }
        function onVisualResidentChanged() {
            if (root.closingDialog && !root.activeDialog
                    && !root.dialogHost?.visualResident) {
                root.finishClosingDialog()
            }
        }
    }
    readonly property Timer _dialogCloseFallbackTimer: Timer {
        interval: Math.max(180, AbyssStyle.motionNormal + 240)
        repeat: false
        onTriggered: {
            if (root.closingDialog && !root.activeDialog)
                root.finishClosingDialog()
        }
    }
    function _restoreDialogHome(item, home, restore = true): void {
        if (!item) return
        if (restore && home) {
            item.parent = home
            item.width = Qt.binding(() => home.width)
            item.height = Qt.binding(() => home.height)
        }
    }
    function finishClosingDialog(): void {
        _dialogCloseFallbackTimer.stop()
        if (!closingDialog) return
        const item = closingDialog
        const home = closingDialogHome
        const restore = closingDialogRestore
        closingDialog = null
        closingDialogHome = null
        closingDialogRestore = true
        _restoreDialogHome(item, home, restore)
    }
    function presentDialog(item): void {
        if (!item || !dialogHost || activeDialog === item) return
        if (closingDialog === item) {
            _dialogCloseFallbackTimer.stop()
            dialogHome = closingDialogHome
            activeDialog = item
            closingDialog = null
            closingDialogHome = null
            closingDialogRestore = true
            item.parent = dialogHost.contentParent
            item.x = 0; item.y = 0
            item.width = Qt.binding(() => dialogHost.contentParent.width)
            item.height = Qt.binding(() => dialogHost.contentParent.height)
            item.forceActiveFocus()
            return
        }
        const prev = activeDialog
        const prevHome = dialogHome
        const staleClosing = closingDialog
        const staleClosingHome = closingDialogHome
        const staleClosingRestore = closingDialogRestore
        _dialogCloseFallbackTimer.stop()
        dialogHome = item.parent
        item.parent = dialogHost.contentParent
        item.x = 0; item.y = 0
        item.width = Qt.binding(() => dialogHost.contentParent.width)
        item.height = Qt.binding(() => dialogHost.contentParent.height)
        // Assign activeDialog before clearing closingDialog or dismissing prev
        // so presentedDialog, dialogBody.open, and dialogBody.ready never blip.
        activeDialog = item
        if (staleClosing) {
            closingDialog = null
            closingDialogHome = null
            closingDialogRestore = true
            _restoreDialogHome(staleClosing, staleClosingHome, staleClosingRestore)
        }
        if (prev) {
            _restoreDialogHome(prev, prevHome, true)
            prev.dismiss()
        }
        item.forceActiveFocus()
    }
    function releaseDialog(item, restore = true): void {
        if (closingDialog === item) {
            if (!restore) {
                _dialogCloseFallbackTimer.stop()
                closingDialog = null
                closingDialogHome = null
                closingDialogRestore = true
            } else {
                finishClosingDialog()
            }
            return
        }
        if (activeDialog !== item) return
        const home = dialogHome
        const animateClose = restore && home && dialogHost
            && Boolean(dialogHost.animatePresentation)
            && AbyssStyle.motionEnabled
            && Number(dialogHost.progress ?? 0) > 0.001
        if (animateClose) {
            closingDialogHome = home
            closingDialogRestore = restore
            closingDialog = item
            activeDialog = null
            dialogHome = null
            _dialogCloseFallbackTimer.restart()
            return
        }
        activeDialog = null
        dialogHome = null
        _restoreDialogHome(item, home, restore)
    }
    readonly property AbyssWaveController waves: AbyssWaveController {
        parent: root.presentationItem
        outputWidth: root.outputWidth
        outputHeight: root.outputHeight
        presented: root.presented
        // Disabled Waves do not consume geometry. Keep the reactive
        // subscription to per-frame panel records *off* until the simulation
        // becomes active; enabling it restores the current full record list.
        records: integrationAllowed ? root.records : []
    }
    readonly property int capacity: 40
    property real connectionSoftness: 24
    readonly property bool surfacesSettled: {
        const keys = Object.keys(participants)
        for (let i = 0; i < keys.length; ++i) {
            const p = participants[keys[i]]
            if (!p || p.geometry === null || p.geometry === undefined)
                continue
            if (p.geometry.floating === true || p.geometry.fadeSurface === true)
                continue
            if (!Boolean(p.surfaceSettled))
                return false
        }
        return true
    }
    readonly property var records: moduleRecords.concat((() => {
        const mapped = Object.keys(participants)
            .map(key => participants[key]?.geometry ? Object.assign({},participants[key].geometry,{mass:participants[key].mass}) : null)
        // Finish all participant reads before the original filter predicates.
        // Only this fresh, unpublished map result is compacted.
        let kept = 0
        for (let i = 0; i < mapped.length; ++i) {
            const rec = mapped[i]
            if (rec && rec.floating !== true && rec.fadeSurface !== true && rec.surface.width > 0 && rec.surface.height > 0
                    && (rec.progress === undefined || rec.progress > 0.001)
                    && (rec.depth === undefined || rec.depth > 0.25))
                mapped[kept++] = rec
        }
        mapped.length = kept
        const neckR = (typeof AbyssStyle !== "undefined" && AbyssStyle) ? AbyssStyle.neckRadius : 29
        return Geometry.trimCoplanarOverlap(mapped, root.connectionSoftness, neckR)
    })())
    readonly property var inputBounds: {
        const mapped = Object.keys(participants)
            .map(key => participants[key]?.inputBounds)
        // Finish all participant reads before the original filter predicates.
        // Only this fresh, unpublished map result is compacted.
        let kept = 0
        for (let i = 0; i < mapped.length; ++i) {
            const rect = mapped[i]
            if (rect && rect.width > 0 && rect.height > 0)
                mapped[kept++] = rect
        }
        mapped.length = kept
        return mapped
    }
    readonly property var nativeInputRegions: Object.keys(participants)
        .map(key=>participants[key]?.nativeInputRegion ?? null)
        .filter(region=>region !== null)

    function impulse(edge, along, span, strength, mass = 1, channel = "module"): void {
        waves.impulse(edge,along,span,strength,mass,channel)
    }

    function registerParticipant(key, participant): void {
        if (!key || !participant) return
        if (participants[key] && participants[key] !== participant) {
            console.error("[Abyss] duplicate participant", outputName, key)
            return
        }
        const next = Object.assign({}, participants)
        next[key] = participant
        participants = next
    }
    function unregisterParticipant(key, participant): void {
        if (participants[key] !== participant) return
        const next = Object.assign({}, participants)
        delete next[key]
        participants = next
    }
}
