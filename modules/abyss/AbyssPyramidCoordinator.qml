pragma ComponentBehavior: Bound
import QtQuick
import "looks/AbyssPyramidMotion.js" as Motion

// Pyramid Popup v2 presentation coordinator.
//
// AbyssBodyPlacement remains the only resting-layout allocator. This object owns
// only visual transactions: closing-popup snapshots, popup-to-popup reveal
// origins, immediate semantic/input revocation, concurrent survivor reflow,
// and reversible closing tails.
QtObject {
    id: root
    required property var controller

    property var closings: ({})
    property int revision: 0

    function _number(value, fallback = 0) {
        const n=Number(value)
        return Number.isFinite(n) ? n : fallback
    }
    function _descriptor(request, placement = null) {
        const record=request?.record
        if (!record) return null
        const horizontal=record.edge === "top" || record.edge === "bottom"
        const placementContent=placement?.content ?? null
        const hasPlacementContent=placementContent
            && (root._number(placementContent.width,0) > 0
                || root._number(placementContent.height,0) > 0)
        const content=hasPlacementContent ? placementContent : (record.content ?? ({}))
        const fallbackStart=placement && Number.isFinite(Number(placement.along))
            ? root._number(placement.along) : root._number(record.along)
        const fallbackExtent=placement && Number.isFinite(Number(placement.span))
            ? root._number(placement.span) : root._number(record.span)
        const start=horizontal
            ? root._number(content.x,fallbackStart)
            : root._number(content.y,fallbackStart)
        const extent=Math.max(0,horizontal
            ? root._number(content.width,fallbackExtent)
            : root._number(content.height,fallbackExtent))
        return {
            edge:String(record.edge ?? ""),
            tangentStart:start,
            tangentEnd:start+extent,
            proximity:Math.max(0,
                root._number(request?.stackProximity,24))
        }
    }
    function _descriptorGap(a,b) {
        if (!a || !b || a.edge !== b.edge)
            return Infinity
        if (a.tangentEnd < b.tangentStart)
            return b.tangentStart-a.tangentEnd
        if (b.tangentEnd < a.tangentStart)
            return a.tangentStart-b.tangentEnd
        return 0
    }
    function _pyramidDescriptorsRelated(a,b): bool {
        if (!a || !b || a.edge !== b.edge)
            return false
        return root._descriptorGap(a,b)
            <= Math.max(root._number(a.proximity,24),
                root._number(b.proximity,24))
    }
    function _candidate(identity, participant, maxInward = Infinity) {
        if (!participant) return null
        const request=participant.placementRequest
        // A visual-only anchor can supply a lower contour without joining
        // the allocator's area-ordered Pyramid placement neighborhood.
        if (request?.floatingPopup === true
                || (request?.stackPolicy !== "pyramid"
                    && request?.pyramidAnchor !== true)
                || !(request?.open ?? false))
            return null
        const livePlacement=root.controller?.bodyPlacements?.[identity] ?? null
        if (livePlacement && livePlacement.visible !== false
                && root._number(livePlacement.inward,0) >= maxInward)
            return null
        const placement=participant.visualPlacement ?? livePlacement ?? null
        if (!placement || placement.visible === false)
            return null
        if (root._number(placement.inward,0) >= maxInward)
            return null
        // Published geometry is the current visible boundary during
        // overlapping opens/reversals; restingRecord is the fallback.
        const record=participant.geometry
            ?? participant.restingRecord ?? null
        if (!record)
            return null
        return {
            identity:String(identity),
            descriptor:root._descriptor(request, placement),
            placement:Motion.clonePlacement(placement),
            record:Motion.cloneRecord(record),
            source:"participant"
        }
    }
    function _candidatePool(identity, includeClosings = true, maxInward = Infinity) {
        const result=[]
        for (const key of Object.keys(root.controller?.participants ?? {})) {
            if (String(key) === String(identity)) continue
            const candidate=root._candidate(
                key,root.controller.participants[key],maxInward)
            if (candidate)
                result.push(candidate)
        }
        if (includeClosings) {
            for (const key of Object.keys(root.closings)) {
                if (String(key) === String(identity)) continue
                const closing=root.closings[key]
                // A reopening transaction is semantically open and therefore
                // already represented by the participant candidates above.
                if (root.controller?.participants?.[key]
                        ?.placementRequest?.open === true)
                    continue
                if (root._number(closing.placement?.inward,0) >= maxInward)
                    continue
                const liveRecord=
                    root.controller?.participants?.[key]?.geometry ?? null
                if (liveRecord
                        && root._number(liveRecord.progress,1) <= .001)
                    continue
                result.push({
                    identity:String(key),
                    descriptor:closing.descriptor,
                    placement:Motion.clonePlacement(closing.placement),
                    record:Motion.cloneRecord(
                        liveRecord ?? closing.fullRecord),
                    source:"closing"
                })
            }
        }
        return result
    }
    function _pyramidGroupCandidates(identity, request,
            includeClosings = true, subjectPlacement = null, maxInward = Infinity) {
        const wanted=root._descriptor(request, subjectPlacement)
        if (!wanted) return []
        const pool=root._candidatePool(identity,includeClosings,maxInward)
        const result=[]
        const descriptors=[wanted]
        const used=({})

        // Match AbyssBodyPlacement's union-find semantics: a neighborhood may
        // be transitive (A overlaps B, B overlaps C) even when A and C do not.
        let changed=true
        while (changed) {
            changed=false
            for (let i=0;i<pool.length;i++) {
                if (used[i]) continue
                const candidate=pool[i]
                if (!descriptors.some(descriptor =>
                        root._pyramidDescriptorsRelated(
                            descriptor,candidate.descriptor)))
                    continue
                used[i]=true
                result.push(candidate)
                descriptors.push(candidate.descriptor)
                changed=true
            }
        }
        return result
    }
    function _lowerPeer(identity, request, placement) {
        if (!placement) return null
        const inward=root._number(placement.inward)
        if (!(inward > .5)) return null
        const wanted=root._descriptor(request,placement)
        const candidates=[]
        const directMatches=[]
        for (const candidate of root._pyramidGroupCandidates(
                identity,request,true,placement,inward-.5)) {
            const candidateInward=root._number(
                candidate.placement?.inward,-1)
            if (candidateInward < 0
                    || candidateInward >= inward-.5)
                continue
            candidates.push(candidate)
            if (wanted && root._pyramidDescriptorsRelated(
                    wanted,candidate.descriptor))
                directMatches.push(candidate)
        }
        const eligible=directMatches.length > 0 ? directMatches : candidates
        let best=null
        let bestInward=-1
        let bestReach=-1
        for (const candidate of eligible) {
            const candidateInward=root._number(
                candidate.placement?.inward,-1)
            const candidateReach=candidateInward
                + Math.max(0,root._number(candidate.placement?.depth,0))
            if (candidateInward > bestInward+.5
                    || (Math.abs(candidateInward-bestInward) <= .5
                        && candidateReach > bestReach)) {
                best=candidate
                bestInward=candidateInward
                bestReach=candidateReach
            }
        }
        return best
    }
    function _allocatorInward(identity, placement) {
        const liveInward = root._number(
            root.controller?.bodyPlacements?.[String(identity)]?.inward, NaN)
        if (Number.isFinite(liveInward))
            return liveInward
        return root._number(placement?.inward, 0)
    }
    function entryOrigin(identity, request, placement, fullRecord) {
        if (!placement || !fullRecord) return null
        const lower=root._lowerPeer(identity,request,placement)
        return Motion.collapsedRecord(
            fullRecord,lower?.record ?? null)
    }
    function liveEntryOriginFor(identity, request, placement, fullRecord, fallbackOrigin) {
        if (!placement || !fullRecord)
            return fallbackOrigin ?? null
        const myInward = root._allocatorInward(identity, placement)
        if (!(myInward > 0.5))
            return fallbackOrigin ?? null
        const boundedPlacement = Object.assign({}, placement, { inward: myInward })
        const lower = root._lowerPeer(identity, request, boundedPlacement)
        if (!lower || !lower.record || !lower.record.surface)
            return fallbackOrigin ?? null
        if (root._number(lower.record.progress, 1) <= 0.001)
            return fallbackOrigin ?? null
        const liveCollapsed = Motion.collapsedRecord(fullRecord, lower.record)
        if (!fallbackOrigin || !fallbackOrigin.content || !liveCollapsed?.content)
            return liveCollapsed ?? fallbackOrigin ?? null
        const edge = String(fullRecord.edge ?? "")
        // Advance the reveal origin monotonically outward when a strictly lower
        // peer expands or inserts beneath an in-flight opening popup so stacked
        // popups never paint foreground over a lower tier.
        let useLive = false
        if (edge === "left")
            useLive = liveCollapsed.content.x > fallbackOrigin.content.x + 0.5
        else if (edge === "right")
            useLive = liveCollapsed.content.x < fallbackOrigin.content.x - 0.5
        else if (edge === "top")
            useLive = liveCollapsed.content.y > fallbackOrigin.content.y + 0.5
        else if (edge === "bottom")
            useLive = liveCollapsed.content.y < fallbackOrigin.content.y - 0.5
        return useLive ? liveCollapsed : fallbackOrigin
    }
    function lowerPeerBoundary(identity, request, placement) {
        const empty = { active: false, edge: "", boundary: 0 }
        if (!placement)
            return empty
        const myInward = root._allocatorInward(identity, placement)
        if (!(myInward > 0.5))
            return empty
        const wanted = root._descriptor(request, placement)
        if (!wanted || !wanted.edge)
            return empty
        const edge = wanted.edge
        const candidates = root._pyramidGroupCandidates(
            identity, request, true, placement, myInward - 0.5)
        let active = false
        let boundary = 0
        for (let i = 0; i < candidates.length; ++i) {
            const c = candidates[i]
            if (!c || !c.record || !c.record.surface || !c.descriptor)
                continue
            if (root._number(c.record.progress, 1) <= 0.001)
                continue
            const cInward = root._allocatorInward(c.identity, c.placement)
            if (cInward < 0 || cInward >= myInward - 0.5)
                continue
            // Only clip against strictly lower peers whose tangent extent
            // actually overlaps this popup's tangent extent.
            if (c.descriptor.tangentEnd <= wanted.tangentStart + 0.5
                    || wanted.tangentEnd <= c.descriptor.tangentStart + 0.5)
                continue
            const s = c.record.surface
            if (!(s.width > 0 && s.height > 0))
                continue
            let edgePos = 0
            if (edge === "left") edgePos = s.x + s.width
            else if (edge === "right") edgePos = s.x
            else if (edge === "top") edgePos = s.y + s.height
            else if (edge === "bottom") edgePos = s.y
            else continue
            if (!active) {
                active = true
                boundary = edgePos
            } else if (edge === "left" || edge === "top") {
                if (edgePos > boundary) boundary = edgePos
            } else {
                if (edgePos < boundary) boundary = edgePos
            }
        }
        return active ? { active: true, edge: edge, boundary: boundary } : empty
    }
    function _publishClosings(next): void {
        root.closings=next
        root.revision += 1
    }
    function targetFor(identity, livePlacement) {
        // Only the popup that is itself closing/reopening keeps its transaction
        // snapshot. Surviving peers follow allocator truth immediately, so their
        // existing placement Behaviors begin reflow in the same close frame.
        root.revision
        const transaction=root.closings[String(identity)]
        return transaction?.placement ?? livePlacement ?? null
    }
    function liveOriginFor(identity, fallbackOrigin) {
        identity=String(identity ?? "")
        const tx=root.closings[identity]
        if (!tx || tx.phase !== "closing")
            return fallbackOrigin ?? tx?.originRecord ?? null
        if (tx.lowerIdentity && tx.lowerIdentity !== identity) {
            // Pure-data cycle + strictly-decreasing-inward guard: guarantee
            // reactive geometry reads form a strict DAG even across mid-reversal
            // role swaps.
            let cursor=tx.lowerIdentity
            const seen=({})
            seen[identity]=true
            while (cursor) {
                if (seen[cursor])
                    return fallbackOrigin ?? tx.originRecord ?? null
                seen[cursor]=true
                const peerTx=root.closings[cursor]
                cursor=(peerTx && peerTx.phase === "closing")
                    ? String(peerTx.lowerIdentity ?? "") : ""
            }
            const myInward=root._number(tx.placement?.inward,0)
            const lowerTx=root.closings[tx.lowerIdentity]
            const lowerParticipant=
                root.controller?.participants?.[tx.lowerIdentity] ?? null
            const lowerInward=(lowerTx && lowerTx.phase === "closing")
                ? root._number(lowerTx.placement?.inward,Infinity)
                : root._number(lowerParticipant?.visualPlacement?.inward
                    ?? root.controller?.bodyPlacements?.[tx.lowerIdentity]?.inward,Infinity)
            if (!(lowerInward < myInward-.5))
                return fallbackOrigin ?? tx.originRecord ?? null
            const lowerGeom=lowerParticipant?.geometry ?? null
            if (lowerGeom && root._number(lowerGeom.progress,1) > .001)
                return Motion.collapsedRecord(tx.fullRecord,lowerGeom)
            const nextLower=root._lowerPeer(identity,{
                stackProximity:tx.descriptor?.proximity ?? 24,
                record:tx.fullRecord
            },tx.placement)
            return Motion.collapsedRecord(
                tx.fullRecord,nextLower?.record ?? null)
        }
        return fallbackOrigin ?? tx.originRecord ?? null
    }
    function beginClose(identity, request, placement, fullRecord) {
        identity=String(identity ?? "")
        if (!identity || !placement || !fullRecord)
            return Motion.collapsedRecord(fullRecord,null)

        const descriptor=root._descriptor(request,placement)
        const lower=root._lowerPeer(identity,request,placement)
        const next=Object.assign({},root.closings)
        next[identity]={
            phase:"closing",
            descriptor:descriptor,
            lowerIdentity:lower ? String(lower.identity) : "",
            startedMs:Date.now(),
            placement:Motion.clonePlacement(placement),
            fullRecord:Motion.cloneRecord(fullRecord),
            originRecord:Motion.collapsedRecord(
                fullRecord,lower?.record ?? null)
        }
        root._publishClosings(next)
        return Motion.cloneRecord(next[identity].originRecord)
    }
    function _setPhase(identity, phase): void {
        identity=String(identity ?? "")
        const current=root.closings[identity]
        if (!identity || !current || current.phase === phase)
            return
        const next=Object.assign({},root.closings)
        next[identity]=Object.assign({},current,{phase:String(phase)})
        root._publishClosings(next)
    }
    function beginReopen(identity): void {
        root._setPhase(identity,"reopening")
    }
    function resumeClose(identity): void {
        root._setPhase(identity,"closing")
    }
    function cancelClose(identity): void {
        identity=String(identity ?? "")
        if (!identity || root.closings[identity] === undefined)
            return
        const next=Object.assign({},root.closings)
        delete next[identity]
        root._publishClosings(next)
    }
    function finishClose(identity): void {
        root.cancelClose(identity)
    }
    function finishReopen(identity): void {
        root.cancelClose(identity)
    }
    function resetIdentity(identity): void {
        identity=String(identity ?? "")
        if (!identity || root.closings[identity] === undefined)
            return
        const next=Object.assign({},root.closings)
        delete next[identity]
        root._publishClosings(next)
    }
}
