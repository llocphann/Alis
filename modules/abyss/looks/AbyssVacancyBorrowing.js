.pragma library
// Unified semantic & multi-tier vacancy borrowing for Abyss surfaces.
// The base allocator remains authoritative; this post-pass may only enlarge
// already-visible content into geometry proven free on this output.
var _sidebarRoles = ["featureSidebar", "systemSidebar"];
var _edgebarRoles = ["quickNotes", "notificationCenter"];
var _legacyElasticRoles = {
    featureSidebar: true,
    systemSidebar: true,
    quickNotes: true,
    notificationCenter: true,
    connectivityDialog: true
};
var _staticVacancyPairs = [
    // Controls-owned connectivity dialogs are WindowDialog surfaces, not
    // StyledPopups. They fill the free strip parallel to the logical system
    // sidebar while preserving the already-resolved gap between both bodies.
    {role:"systemSidebar", peer:"connectivityDialog",
        automatic:"connectivityDialog", parallelEnvelope:true}
];

function _oppositeEdges(a, b) {
    return (a === "left" && b === "right")
        || (a === "right" && b === "left")
        || (a === "top" && b === "bottom")
        || (a === "bottom" && b === "top");
}
function _perpendicularAxisSeparation(sidebar, edgebar) {
    var eEdge = String(edgebar?.request?.record?.edge ?? "");
    var sRect = _vacancyRect(sidebar?.placement?.content);
    var eRect = _vacancyRect(edgebar?.placement?.content);
    if (_vacancyHorizontal(eEdge))
        return Math.max(0, Math.max(sRect.x - (eRect.x + eRect.width), eRect.x - (sRect.x + sRect.width)));
    return Math.max(0, Math.max(sRect.y - (eRect.y + eRect.height), eRect.y - (sRect.y + sRect.height)));
}
function _sidebarEdgebarPaired(sidebar, edgebar, allSidebars) {
    var sEdge = String(sidebar?.request?.record?.edge ?? "");
    var eEdge = String(edgebar?.request?.record?.edge ?? "");
    if (!sEdge || !eEdge) return false;
    if (sEdge === eEdge) return true;
    if (_oppositeEdges(sEdge, eEdge)) return false;
    // Perpendicular edges (e.g. left/right sidebar + top/bottom edgebar module or legacy corner):
    // pair only when within local side-by-side proximity and closer than any competing opposite sidebar.
    var sep = _perpendicularAxisSeparation(sidebar, edgebar);
    if (sep > 220) return false;
    for (var i = 0; i < (allSidebars || []).length; i++) {
        var other = allSidebars[i];
        if (!other || other.id === sidebar.id) continue;
        var oEdge = String(other?.request?.record?.edge ?? "");
        if (oEdge === eEdge) return false;
        if (_oppositeEdges(oEdge, sEdge)) {
            var oSep = _perpendicularAxisSeparation(other, edgebar);
            if (oSep < sep - 0.5) return false;
        }
    }
    return true;
}

function _vacancyNumber(value, fallback) {
    var n=Number(value);
    return Number.isFinite(n) ? n : fallback;
}
function _vacancyRect(value) {
    return {
        x:_vacancyNumber(value?.x,0),
        y:_vacancyNumber(value?.y,0),
        width:Math.max(0,_vacancyNumber(value?.width,0)),
        height:Math.max(0,_vacancyNumber(value?.height,0))
    };
}
function _vacancyHorizontal(edge) {
    return edge === "top" || edge === "bottom";
}
function _vacancyCanExpandTangent(meta, edge) {
    if (!meta) return false;
    var h = _vacancyHorizontal(edge);
    var hasExplicit = meta.expandHorizontal !== undefined || meta.expandVertical !== undefined;
    if (hasExplicit)
        return h ? meta.expandHorizontal === true : meta.expandVertical === true;
    return Boolean(_legacyElasticRoles[String(meta.role ?? "")]);
}
function _vacancyCanExpandCross(meta, edge) {
    if (!meta) return false;
    var h = _vacancyHorizontal(edge);
    var hasExplicit = meta.expandHorizontal !== undefined || meta.expandVertical !== undefined;
    if (hasExplicit)
        return h ? meta.expandVertical === true : meta.expandHorizontal === true;
    return Boolean(_legacyElasticRoles[String(meta.role ?? "")]);
}
function _vacancyInwardDir(edge) {
    if (edge === "top") return "bottom";
    if (edge === "bottom") return "top";
    if (edge === "left") return "right";
    return "left";
}
function _vacancyUnionOverlap(intervals, start, end) {
    var clipped = [];
    for (var i = 0; i < intervals.length; i++) {
        var s = Math.max(start, intervals[i].start);
        var e = Math.min(end, intervals[i].end);
        if (e > s + .5) clipped.push({ start: s, end: e });
    }
    if (!clipped.length) return 0;
    clipped.sort(function(a, b) { return a.start - b.start; });
    var total = 0, curS = clipped[0].start, curE = clipped[0].end;
    for (var j = 1; j < clipped.length; j++) {
        if (clipped[j].start <= curE) {
            if (clipped[j].end > curE) curE = clipped[j].end;
        } else {
            total += (curE - curS);
            curS = clipped[j].start;
            curE = clipped[j].end;
        }
    }
    return total + (curE - curS);
}
function _vacancyCrossSpan(edge, rect, width, height) {
    if (edge === "left") return { start: rect.x, end: rect.x + rect.width };
    if (edge === "right") return { start: width - (rect.x + rect.width), end: width - rect.x };
    if (edge === "top") return { start: rect.y, end: rect.y + rect.height };
    return { start: height - (rect.y + rect.height), end: height - rect.y };
}
function _vacancyTangentSpan(edge, rect) {
    if (_vacancyHorizontal(edge)) return { start: rect.x, end: rect.x + rect.width };
    return { start: rect.y, end: rect.y + rect.height };
}
function _vacancyPadding(request,width,height,insets) {
    var edge=String(request?.record?.edge ?? "");
    var h=_vacancyHorizontal(edge);
    var first=h ? _vacancyNumber(insets?.left,0) : _vacancyNumber(insets?.top,0);
    var last=h ? width-_vacancyNumber(insets?.right,0)
        : height-_vacancyNumber(insets?.bottom,0);
    return Math.max(0,Math.min(_vacancyNumber(request?.padding,0),
        Math.max(0,last-first)/8));
}
function _vacancyPanelRect(request,placement,width,height,insets) {
    var reqInsets=(request && request.edgeInsets) ? request.edgeInsets : insets;
    var edge=String(request?.record?.edge ?? "");
    var h=_vacancyHorizontal(edge);
    var along=_vacancyNumber(placement?.along,0);
    var span=Math.max(0,_vacancyNumber(placement?.span,0));
    var depth=Math.max(0,_vacancyNumber(placement?.depth,0));
    var inward=Math.max(0,_vacancyNumber(placement?.inward,0));
    if (h) {
        return {x:along,
            y:edge === "top" ? _vacancyNumber(reqInsets?.top,0)+inward
                : height-_vacancyNumber(reqInsets?.bottom,0)-depth-inward,
            width:span,height:depth};
    }
    return {
        x:edge === "left" ? _vacancyNumber(reqInsets?.left,0)+inward
            : width-_vacancyNumber(reqInsets?.right,0)-depth-inward,
        y:along,width:depth,height:span
    };
}
function _vacancySafeBounds(request,width,height,insets) {
    var reqInsets=(request && request.edgeInsets) ? request.edgeInsets : insets;
    var edge=String(request?.record?.edge ?? "");
    var h=_vacancyHorizontal(edge);
    var p=_vacancyPadding(request,width,height,reqInsets);
    var je=String(request?.joinedEdge ?? "");
    var firstPad=(h ? je === "left" : je === "top") ? 0 : p;
    var lastPad=(h ? je === "right" : je === "bottom") ? 0 : p;
    return {
        left:_vacancyNumber(reqInsets?.left,0)+(h ? firstPad : 0),
        top:_vacancyNumber(reqInsets?.top,0)+(h ? 0 : firstPad),
        right:width-_vacancyNumber(reqInsets?.right,0)-(h ? lastPad : 0),
        bottom:height-_vacancyNumber(reqInsets?.bottom,0)-(h ? 0 : lastPad)
    };
}
function _vacancyReqPadding(request) {
    var rec=request?.record;
    if (!rec) return _vacancyNumber(request?.padding,0);
    var h=_vacancyHorizontal(String(rec.edge ?? ""));
    var fullContent=h ? rec.content?.width : rec.content?.height;
    var inferred=Math.max(0,(_vacancyNumber(rec.span,0)-_vacancyNumber(fullContent,0))/2);
    return Math.max(0,_vacancyNumber(request?.padding,inferred));
}
function _vacancyGapFor(ownerReq, blockerReq, baseGap, softness) {
    var m1=ownerReq && ownerReq.intent === "modal";
    var m2=blockerReq && blockerReq.intent === "modal";
    if (!m1 && !m2) return baseGap;
    var surfaceGap=Math.max(baseGap,_vacancyNumber(softness,24)+8);
    return Math.max(baseGap,_vacancyReqPadding(ownerReq)+_vacancyReqPadding(blockerReq)+surfaceGap);
}
function _vacancyDirectionAllowed(edge,direction) {
    if (edge === "top" && direction === "top") return false;
    if (edge === "bottom" && direction === "bottom") return false;
    if (edge === "left" && direction === "left") return false;
    if (edge === "right" && direction === "right") return false;
    return true;
}
function _vacancyTowardPeer(owner,peer,direction) {
    // A direction is eligible only when the two final content rectangles are
    // actually separated on that axis. Center-to-center heuristics are wrong
    // for side-by-side panels whose vertical centers differ: they can turn a
    // narrow horizontal vacancy into a near-full-height expansion.
    var ownerRight=owner.x+owner.width;
    var ownerBottom=owner.y+owner.height;
    var peerRight=peer.x+peer.width;
    var peerBottom=peer.y+peer.height;
    if (direction === "top")
        return peerBottom <= owner.y+.01
            ? Math.max(0,owner.y-peerBottom) : 0;
    if (direction === "bottom")
        return peer.y >= ownerBottom-.01
            ? Math.max(0,peer.y-ownerBottom) : 0;
    if (direction === "left")
        return peerRight <= owner.x+.01
            ? Math.max(0,owner.x-peerRight) : 0;
    return peer.x >= ownerRight-.01
        ? Math.max(0,peer.x-ownerRight) : 0;
}
function _vacancyParallelEnvelopeExtent(owner,peer,direction) {
    var ownerRight=owner.x+owner.width, peerRight=peer.x+peer.width;
    var ownerBottom=owner.y+owner.height, peerBottom=peer.y+peer.height;
    // Parallel growth is valid only when the semantic peers occupy separate
    // columns/rows. It preserves their existing orthogonal separation instead
    // of consuming the literal gap between them.
    if (direction === "top" || direction === "bottom") {
        if (!(ownerRight <= peer.x+.01 || peerRight <= owner.x+.01)) return 0;
        if (direction === "top")
            return peer.y < owner.y-.01 ? owner.y-peer.y : 0;
        return peerBottom > ownerBottom+.01 ? peerBottom-ownerBottom : 0;
    }
    if (!(ownerBottom <= peer.y+.01 || peerBottom <= owner.y+.01)) return 0;
    if (direction === "left")
        return peer.x < owner.x-.01 ? owner.x-peer.x : 0;
    return peerRight > ownerRight+.01 ? peerRight-ownerRight : 0;
}
function _vacancySafeExtent(panel,bounds,direction) {
    if (direction === "top") return Math.max(0,panel.y-bounds.top);
    if (direction === "bottom") return Math.max(0,bounds.bottom-(panel.y+panel.height));
    if (direction === "left") return Math.max(0,panel.x-bounds.left);
    return Math.max(0,bounds.right-(panel.x+panel.width));
}
function _vacancyProjectionOverlaps(a,b,direction,gap) {
    var projGap=Math.max(0,gap-.01);
    if (direction === "top" || direction === "bottom")
        return a.x < b.x+b.width+projGap && a.x+a.width+projGap > b.x;
    return a.y < b.y+b.height+projGap && a.y+a.height+projGap > b.y;
}
function _vacancyBlockerExtent(content,blocker,direction,gap) {
    if (!_vacancyProjectionOverlaps(content,blocker,direction,gap)) return Infinity;
    if (direction === "top") {
        var bb=blocker.y+blocker.height;
        return bb <= content.y+.01 ? Math.max(0,content.y-bb-gap) : Infinity;
    }
    if (direction === "bottom") {
        var cb=content.y+content.height;
        return blocker.y >= cb-.01 ? Math.max(0,blocker.y-cb-gap) : Infinity;
    }
    if (direction === "left") {
        var br=blocker.x+blocker.width;
        return br <= content.x+.01 ? Math.max(0,content.x-br-gap) : Infinity;
    }
    var cr=content.x+content.width;
    return blocker.x >= cr-.01 ? Math.max(0,blocker.x-cr-gap) : Infinity;
}
function _vacancyGrow(rect,direction,delta) {
    var r=_vacancyRect(rect);
    if (direction === "top") { r.y-=delta; r.height+=delta; }
    else if (direction === "bottom") r.height+=delta;
    else if (direction === "left") { r.x-=delta; r.width+=delta; }
    else r.width+=delta;
    return r;
}
function _vacancyCollides(a,b,gap) {
    return a.x < b.x+b.width+gap && a.x+a.width+gap > b.x
        && a.y < b.y+b.height+gap && a.y+a.height+gap > b.y;
}
function _vacancyClampDirection(ownerId,ownerReq,content,panel,bounds,direction,want,placements,requestById,externalBlockers,gap,softness,skipId) {
    if (want < .5) return { max: 0, baseCollision: false };
    var max=Math.min(want,_vacancySafeExtent(panel,bounds,direction));
    if (max < .5) return { max: 0, baseCollision: false };
    var baseCollision=false;
    for (var id in placements) {
        if (String(id) === String(ownerId)
                || (skipId !== null && String(id) === String(skipId))) continue;
        var p=placements[id];
        if (!p || p.visible === false || !p.content) continue;
        var blocker=_vacancyRect(p.content);
        var effGap=_vacancyGapFor(ownerReq,requestById?.[String(id)] ?? null,gap,softness);
        max=Math.min(max,_vacancyBlockerExtent(content,blocker,direction,effGap));
        if (max < .5) break;
        if (!baseCollision && _vacancyCollides(content,blocker,effGap-.01))
            baseCollision=true;
    }
    if (max >= .5 && !baseCollision && externalBlockers?.length) {
        for (var eb=0; eb<externalBlockers.length; eb++) {
            var ext=_vacancyRect(externalBlockers[eb]);
            if (ext.width <= 0 || ext.height <= 0) continue;
            max=Math.min(max,_vacancyBlockerExtent(content,ext,direction,gap));
            if (max < .5) break;
        }
    }
    if (max < .5 || baseCollision) return { max: 0, baseCollision: baseCollision };
    return { max: max, baseCollision: false };
}
function _vacancyExpandedPlacement(request,base,content,direction,delta,startDelta,endDelta) {
    var edge=String(request?.record?.edge ?? "");
    var h=_vacancyHorizontal(edge);
    var out=Object.assign({},base,{
        content:content,vacancyBorrowed:true,
        vacancyDirection:direction,vacancyDelta:delta
    });
    if (direction === "both") {
        var sd = Math.max(0, _vacancyNumber(startDelta, 0));
        var ed = Math.max(0, _vacancyNumber(endDelta, 0));
        out.along = base.along - sd;
        out.span = base.span + sd + ed;
        out.startDelta = sd;
        out.endDelta = ed;
        return out;
    }
    if (h) {
        if (direction === "left") { out.along=base.along-delta; out.span=base.span+delta; }
        else if (direction === "right") out.span=base.span+delta;
        else out.depth=base.depth+delta;
    } else {
        if (direction === "top") { out.along=base.along-delta; out.span=base.span+delta; }
        else if (direction === "bottom") out.span=base.span+delta;
        else out.depth=base.depth+delta;
    }
    return out;
}
function _vacancyBestCandidate(owner,peer,placements,width,height,insets,gap,pair,externalBlockers,requestById,softness) {
    var panel=_vacancyPanelRect(owner.request,owner.placement,width,height,insets);
    var content=_vacancyRect(owner.placement.content);
    var peerContent=_vacancyRect(peer.placement.content);
    var bounds=_vacancySafeBounds(owner.request,width,height,insets);
    var edge=String(owner.request?.record?.edge ?? "");
    var preferParallel=pair?.parallelEnvelope === true;
    var dirs=["top","bottom","left","right"], best=null;
    for (var i=0;i<dirs.length;i++) {
        var dir=dirs[i];
        if (!_vacancyDirectionAllowed(edge,dir)) continue;
        var parallelGap=preferParallel
            ? _vacancyParallelEnvelopeExtent(content,peerContent,dir) : 0;
        var parallel=parallelGap >= .5;
        var peerGap=parallel ? parallelGap
            : _vacancyTowardPeer(content,peerContent,dir);
        if (peerGap < .5) continue;
        var clampRes=_vacancyClampDirection(
            owner.id,owner.request,content,panel,bounds,dir,peerGap,
            placements,requestById,externalBlockers,gap,softness,
            parallel ? peer.id : null);
        if (clampRes.max < .5 || clampRes.baseCollision) continue;
        var max=clampRes.max;
        var grown=_vacancyGrow(content,dir,max);
        var gain=max*((dir === "top" || dir === "bottom") ? content.width : content.height);
        // The vacancy between semantic peers is their nearest separated side.
        // For diagonal layouts, prefer that nearest side; only use area gain as
        // a tie-breaker. This prevents a long vertical detour from winning over
        // the small horizontal gap visibly connecting two side-by-side panels.
        if (!best || Number(parallel)-Number(best.parallel) > 0
                || (parallel === best.parallel && peerGap < best.peerGap-.01)
                || (parallel === best.parallel
                    && Math.abs(peerGap-best.peerGap) <= .01
                    && gain > best.gain+.01))
            best={direction:dir,delta:max,content:grown,gain:gain,
                peerGap:peerGap,parallel:parallel};
    }
    return best;
}

function resolve(requests,metadata,placements,width,height,insets,gap,externalBlockers,softness) {
    if (!placements || !requests?.length || !metadata?.length) return placements;
    if (requests.length < 2) {
        var single=requests[0];
        var singlePlacement=single && single.id !== undefined ? placements[String(single.id)] : null;
        if (!singlePlacement || singlePlacement.shrunk !== true) return placements;
    }
    width=Math.max(0,_vacancyNumber(width,0));
    height=Math.max(0,_vacancyNumber(height,0));
    if (width <= 0 || height <= 0) return placements;
    gap=gap === undefined ? 24 : Math.max(0,_vacancyNumber(gap,24));
    var effSoftness=_vacancyNumber(softness,24);

    var requestById={};
    requests.forEach(function(req) {
        if (req?.id !== undefined && req?.id !== null)
            requestById[String(req.id)]=req;
    });
    var metaById={};
    metadata.forEach(function(item) {
        if (item?.id !== undefined && item?.id !== null)
            metaById[String(item.id)]=item;
    });

    var result=null;
    var working=placements;
    function commit(id, nextPlacement) {
        if (!result) {
            result=Object.assign({},placements);
            working=result;
        }
        result[id]=nextPlacement;
    }

    // Pass 1A / 1B / 1C: Generalized same-edge outer-strip cascade (innermost -> outermost).
    // Pass 1A aligns tangent-elastic outer bodies with fused deeper SDF clusters.
    // Pass 1B expands cross-axis depth up to deeper same-edge peers when covered meaningfully.
    // Pass 1C re-sweeps tangent alignment if Pass 1B changed any peer's depth silhouette.
    var fuseGap=Math.max(4,effSoftness*0.5);
    function runTangentPass() {
        var changed=false;
        var owners=[];
        requests.forEach(function(req) {
            var id=String(req?.id ?? "");
            if (!id || req?.open !== true) return;
            var p=working[id];
            if (!p || p.visible === false || !p.content) return;
            var edge=String(req?.record?.edge ?? "");
            if (!["top","bottom","left","right"].includes(edge)) return;
            var meta=metaById[id];
            if (req?.preserveAspect === true) {
                var hEdge=_vacancyHorizontal(edge);
                if (!(meta && (hEdge ? meta.expandHorizontal === true : meta.expandVertical === true)))
                    return;
            } else if (!_vacancyCanExpandTangent(meta,edge)) {
                return;
            }
            var panel=_vacancyPanelRect(req,p,width,height,insets);
            var panelCross=_vacancyCrossSpan(edge,panel,width,height);
            owners.push({
                id:id,
                edge:edge,
                request:req,
                tierDepth:panelCross.start,
                priority:_vacancyNumber(req.priority,0),
                intentWeight:_vacancyNumber(req.intentWeight,0),
                order:_vacancyNumber(req.order,0)
            });
        });
        owners.sort(function(a,b) {
            if (Math.abs(b.tierDepth-a.tierDepth) > .5)
                return b.tierDepth-a.tierDepth;
            return (b.priority-a.priority)
                || (b.intentWeight-a.intentWeight)
                || (b.order-a.order)
                || a.id.localeCompare(b.id);
        });
        owners.forEach(function(entry) {
            var id=entry.id;
            var req=entry.request;
            var edge=entry.edge;
            var p=working[id];
            if (!p || p.visible === false || !p.content) return;
            var h=_vacancyHorizontal(edge);
            var content=_vacancyRect(p.content);
            var panel=_vacancyPanelRect(req,p,width,height,insets);
            var oc=_vacancyCrossSpan(edge,content,width,height);
            var ot=_vacancyTangentSpan(edge,panel);

            var ownerRole=String(metaById[id]?.role ?? "");
            var ownerCrossAllowed=req?.preserveAspect !== true
                && req?.floatingPopup !== true && req?.intent !== "modal";
            var deeper=[];
            for (var otherId in working) {
                if (String(otherId) === id) continue;
                var op=working[otherId];
                if (!op || op.visible === false || !op.content) continue;
                var oreq=requestById[String(otherId)];
                if (!oreq || oreq.open !== true) continue;
                var oEdge=String(oreq.record?.edge ?? "");
                var sameEdge=(oEdge === edge);
                if (!sameEdge) {
                    if (!ownerCrossAllowed || !oEdge || _vacancyHorizontal(oEdge) === h)
                        continue;
                    if (oreq.floatingPopup === true || oreq.intent === "modal")
                        continue;
                    // Leave perpendicular Pass-2 semantic pairs (Sidebar <-> Edgebar / Connectivity)
                    // to Pass 2's dedicated newest-opened ownership rules.
                    var otherRole=String(metaById[String(otherId)]?.role ?? "");
                    var isSemanticPair=(_sidebarRoles.indexOf(ownerRole) >= 0
                            && (_edgebarRoles.indexOf(otherRole) >= 0 || otherRole === "connectivityDialog"))
                        || (_edgebarRoles.indexOf(ownerRole) >= 0 && _sidebarRoles.indexOf(otherRole) >= 0)
                        || (ownerRole === "connectivityDialog" && otherRole === "systemSidebar");
                    if (isSemanticPair) continue;
                }
                var ocontent=_vacancyRect(op.content);
                var ic=_vacancyCrossSpan(edge,ocontent,width,height);
                var pairGap=_vacancyGapFor(req,oreq,gap,effSoftness);
                if (!(ic.start >= oc.end+pairGap-.01 && ic.end > oc.end+.5)) continue;
                if (!sameEdge && ic.start > oc.end+pairGap+fuseGap) continue;
                var opanel=_vacancyPanelRect(oreq,op,width,height,insets);
                var it=_vacancyTangentSpan(edge,opanel);
                deeper.push({id:String(otherId),start:it.start,end:it.end});
            }
            if (!deeper.length) return;

            // Seed with deeper peers overlapping owner's painted panel span ± fuseGap,
            // then BFS-expand through contiguous fused deeper peers.
            var inCluster=new Array(deeper.length);
            var queue=[];
            for (var d=0;d<deeper.length;d++) {
                if (deeper[d].start <= ot.end+fuseGap && deeper[d].end >= ot.start-fuseGap) {
                    inCluster[d]=true;
                    queue.push(d);
                }
            }
            if (!queue.length) return;
            for (var qi=0;qi<queue.length;qi++) {
                var cur=deeper[queue[qi]];
                for (var dj=0;dj<deeper.length;dj++) {
                    if (inCluster[dj]) continue;
                    if (deeper[dj].start <= cur.end+fuseGap && deeper[dj].end >= cur.start-fuseGap) {
                        inCluster[dj]=true;
                        queue.push(dj);
                    }
                }
            }

            var minStart=ot.start;
            var maxEnd=ot.end;
            var clusterMin=Infinity;
            var clusterMax=-Infinity;
            for (var ck=0;ck<queue.length;ck++) {
                var member=deeper[queue[ck]];
                if (member.start < minStart) minStart=member.start;
                if (member.end > maxEnd) maxEnd=member.end;
                if (member.start < clusterMin) clusterMin=member.start;
                if (member.end > clusterMax) clusterMax=member.end;
            }
            var wantStart=Math.max(0,ot.start-minStart);
            var wantEnd=Math.max(0,maxEnd-ot.end);

            var bounds=_vacancySafeBounds(req,width,height,insets);
            var startDir=h ? "left" : "top";
            var endDir=h ? "right" : "bottom";
            var startRes=wantStart >= .5
                ? _vacancyClampDirection(
                    id,req,content,panel,bounds,startDir,wantStart,
                    working,requestById,externalBlockers,gap,effSoftness,null)
                : { max: 0, baseCollision: false };
            var endRes=wantEnd >= .5
                ? _vacancyClampDirection(
                    id,req,content,panel,bounds,endDir,wantEnd,
                    working,requestById,externalBlockers,gap,effSoftness,null)
                : { max: 0, baseCollision: false };
            if (startRes.baseCollision || endRes.baseCollision) return;
            var sd=startRes.max;
            var ed=endRes.max;

            // When a preserveAspect body (e.g. Workspaces Overview) was shrunk on its
            // cross axis while keeping its wider unscaled tangent span, trim any unused
            // outer overhang that extends past every deeper fused peer (including directly
            // abutting perpendicular peers like Sidebars beneath Workspaces) without
            // violating req.minSpan, req.joinedEdge, or its aspect-matched content span.
            var trimStart=0, trimEnd=0;
            if (req?.preserveAspect === true && p.shrunk === true
                    && Number.isFinite(clusterMin) && Number.isFinite(clusterMax)) {
                var supportMin=clusterMin;
                var supportMax=clusterMax;
                for (var perpId in working) {
                    if (String(perpId) === id) continue;
                    var pp2=working[perpId];
                    if (!pp2 || pp2.visible === false || !pp2.content) continue;
                    var preq2=requestById[String(perpId)];
                    if (!preq2 || preq2.open !== true) continue;
                    if (preq2.floatingPopup === true || preq2.intent === "modal") continue;
                    var pEdge2=String(preq2.record?.edge ?? "");
                    if (!pEdge2 || _vacancyHorizontal(pEdge2) === h) continue;
                    var pContent2=_vacancyRect(pp2.content);
                    var pCross2=_vacancyCrossSpan(edge,pContent2,width,height);
                    var pGap2=_vacancyGapFor(req,preq2,gap,effSoftness);
                    if (!(pCross2.start >= oc.end+pGap2-.01 && pCross2.start <= oc.end+pGap2+fuseGap && pCross2.end > oc.end+.5))
                        continue;
                    var pPanel2=_vacancyPanelRect(preq2,pp2,width,height,insets);
                    var pTan2=_vacancyTangentSpan(edge,pPanel2);
                    if (pTan2.start <= ot.end+fuseGap && pTan2.end >= ot.start-fuseGap) {
                        if (pTan2.start < supportMin) supportMin=pTan2.start;
                        if (pTan2.end > supportMax) supportMax=pTan2.end;
                    }
                }
                var fullSpan=_vacancyNumber(req?.record?.span,0);
                var fullDepth=_vacancyNumber(req?.record?.targetDepth,req?.record?.depth || 0);
                var curDepth=_vacancyNumber(p.depth,0);
                var aspectSpan=(fullSpan > 0 && fullDepth > 0 && curDepth > 0 && curDepth < fullDepth - 0.5)
                    ? Math.ceil(fullSpan * (curDepth / fullDepth))
                    : fullSpan;
                var minKeepSpan=Math.max(aspectSpan, _vacancyNumber(req?.minSpan, 0));
                var actualStart=ot.start - sd;
                var actualEnd=ot.end + ed;
                var availExcess=Math.max(0, (actualEnd - actualStart) - minKeepSpan);
                var je=String(req?.joinedEdge || req?.record?.joinedEdge || "");
                if (availExcess >= 4) {
                    if (ed < 0.5 && je !== endDir && ot.end > supportMax + 4) {
                        trimEnd=Math.min(availExcess, ot.end - supportMax);
                        availExcess -= trimEnd;
                    }
                    if (availExcess >= 4 && sd < 0.5 && je !== startDir && ot.start < supportMin - 4) {
                        trimStart=Math.min(availExcess, supportMin - ot.start);
                    }
                }
            }
            if (sd < .5 && ed < .5 && trimStart < 4 && trimEnd < 4) return;
            changed=true;

            var prevBorrowed=p.vacancyBorrowed === true;
            var prevDir=prevBorrowed ? String(p.vacancyDirection ?? "") : "";
            var prevStart=prevBorrowed
                ? (prevDir === "both" ? Math.max(0,_vacancyNumber(p.startDelta,0))
                    : (prevDir === startDir ? Math.max(0,_vacancyNumber(p.vacancyDelta,0)) : 0))
                : 0;
            var prevEnd=prevBorrowed
                ? (prevDir === "both" ? Math.max(0,_vacancyNumber(p.endDelta,0))
                    : (prevDir === endDir ? Math.max(0,_vacancyNumber(p.vacancyDelta,0)) : 0))
                : 0;
            var netStart=(sd >= .5 ? sd : 0) - (trimStart >= 4 ? trimStart : 0);
            var netEnd=(ed >= .5 ? ed : 0) - (trimEnd >= 4 ? trimEnd : 0);
            var totS=Math.max(0, prevStart + (sd >= .5 ? sd : 0));
            var totE=Math.max(0, prevEnd + (ed >= .5 ? ed : 0));
            var nextContent=_vacancyRect(content);
            if (h) {
                nextContent.x -= netStart;
                nextContent.width = Math.max(1, nextContent.width + netStart + netEnd);
            } else {
                nextContent.y -= netStart;
                nextContent.height = Math.max(1, nextContent.height + netStart + netEnd);
            }
            var didBorrow=prevBorrowed || sd >= .5 || ed >= .5;
            var nextDir=(totS >= .5 && totE >= .5) ? "both"
                : (totS >= .5 ? startDir : (totE >= .5 ? endDir : prevDir));
            var patch={
                content:nextContent,
                along:p.along - netStart,
                span:Math.max(1, p.span + netStart + netEnd)
            };
            if (didBorrow) {
                patch.vacancyBorrowed=true;
                patch.vacancyDirection=nextDir;
                patch.vacancyDelta=totS+totE;
                if (nextDir === "both") {
                    patch.startDelta=totS;
                    patch.endDelta=totE;
                }
            }
            var next=Object.assign({},p,patch);
            commit(id,next);
        });
        return changed;
    }

    function runCrossDepthPass() {
        var changed=false;
        var owners=[];
        requests.forEach(function(req) {
            var id=String(req?.id ?? "");
            if (!id || req?.open !== true || req?.preserveAspect === true) return;
            var p=working[id];
            if (!p || p.visible === false || !p.content) return;
            var edge=String(req?.record?.edge ?? "");
            if (!["top","bottom","left","right"].includes(edge)) return;
            if (!_vacancyCanExpandCross(metaById[id],edge)) return;
            var panel=_vacancyPanelRect(req,p,width,height,insets);
            var panelCross=_vacancyCrossSpan(edge,panel,width,height);
            owners.push({
                id:id,
                edge:edge,
                request:req,
                tierDepth:panelCross.start,
                priority:_vacancyNumber(req.priority,0),
                intentWeight:_vacancyNumber(req.intentWeight,0),
                order:_vacancyNumber(req.order,0)
            });
        });
        owners.sort(function(a,b) {
            if (Math.abs(b.tierDepth-a.tierDepth) > .5)
                return b.tierDepth-a.tierDepth;
            return (b.priority-a.priority)
                || (b.intentWeight-a.intentWeight)
                || (b.order-a.order)
                || a.id.localeCompare(b.id);
        });
        owners.forEach(function(entry) {
            var id=entry.id;
            var req=entry.request;
            var edge=entry.edge;
            var p=working[id];
            if (!p || p.visible === false || !p.content) return;
            var content=_vacancyRect(p.content);
            var panel=_vacancyPanelRect(req,p,width,height,insets);
            var oc=_vacancyCrossSpan(edge,content,width,height);
            var ot=_vacancyTangentSpan(edge,panel);
            var otLen=Math.max(1,ot.end-ot.start);
            var ownerRole=String(metaById[id]?.role ?? "");
            var ownerCrossAllowed=req?.floatingPopup !== true && req?.intent !== "modal";
            var hEdge=_vacancyHorizontal(edge);
            var crossSeamCap=Math.max(48,effSoftness*2.5);
            var overlapping=[];
            var minGapToDeeper=Infinity;
            var nearestDeeperStart=Infinity;
            var nearestPairGap=gap;
            var nearestPadSum=_vacancyReqPadding(req)*2;
            for (var otherId in working) {
                if (String(otherId) === id) continue;
                var op=working[otherId];
                if (!op || op.visible === false || !op.content) continue;
                var oreq=requestById[String(otherId)];
                if (!oreq || oreq.open !== true) continue;
                var oEdge=String(oreq.record?.edge ?? "");
                var sameEdge=(oEdge === edge);
                if (!sameEdge) {
                    if (!ownerCrossAllowed || !oEdge || _vacancyHorizontal(oEdge) === hEdge)
                        continue;
                    if (oreq.floatingPopup === true || oreq.intent === "modal")
                        continue;
                    var otherRole=String(metaById[String(otherId)]?.role ?? "");
                    var isSemanticPair=(_sidebarRoles.indexOf(ownerRole) >= 0
                            && (_edgebarRoles.indexOf(otherRole) >= 0 || otherRole === "connectivityDialog"))
                        || (_edgebarRoles.indexOf(ownerRole) >= 0 && _sidebarRoles.indexOf(otherRole) >= 0)
                        || (ownerRole === "connectivityDialog" && otherRole === "systemSidebar");
                    if (isSemanticPair) continue;
                }
                var ocontent=_vacancyRect(op.content);
                var ic=_vacancyCrossSpan(edge,ocontent,width,height);
                var pairGap=_vacancyGapFor(req,oreq,gap,effSoftness);
                if (!(ic.start >= oc.end+pairGap-.01 && ic.end > oc.end+.5)) continue;
                var dGap=ic.start-oc.end-pairGap;
                if (!sameEdge && dGap > crossSeamCap) continue;
                var opanel=_vacancyPanelRect(oreq,op,width,height,insets);
                var it=_vacancyTangentSpan(edge,opanel);
                if (!(it.start < ot.end-.5 && it.end > ot.start+.5)) continue;
                overlapping.push({start:it.start,end:it.end});
                if (dGap < minGapToDeeper) {
                    minGapToDeeper=dGap;
                    nearestDeeperStart=ic.start;
                    nearestPairGap=pairGap;
                    nearestPadSum=_vacancyReqPadding(req)+_vacancyReqPadding(oreq);
                }
            }
            if (!overlapping.length || !Number.isFinite(minGapToDeeper) || minGapToDeeper < 4)
                return;
            var cover=_vacancyUnionOverlap(overlapping,ot.start,ot.end);
            if (cover < Math.min(80,otLen*0.35)) return;

            var targetCrossEnd=nearestDeeperStart-nearestPairGap;
            var hasRecessingPeer=false;
            for (var peerId in working) {
                if (String(peerId) === id) continue;
                var pp=working[peerId];
                if (!pp || pp.visible === false || !pp.content) continue;
                var preq=requestById[String(peerId)];
                if (!preq || preq.open !== true) continue;
                var pc=_vacancyCrossSpan(edge,_vacancyRect(pp.content),width,height);
                if (pc.end > oc.end+4 && pc.start < targetCrossEnd-.5) {
                    hasRecessingPeer=true;
                    break;
                }
            }
            if (!hasRecessingPeer && minGapToDeeper <= nearestPadSum+8)
                return;

            var bounds=_vacancySafeBounds(req,width,height,insets);
            var inwardDir=_vacancyInwardDir(edge);
            var clampRes=_vacancyClampDirection(
                id,req,content,panel,bounds,inwardDir,minGapToDeeper,
                working,requestById,externalBlockers,gap,effSoftness,null);
            if (clampRes.baseCollision || clampRes.max < 4) return;
            var dd=clampRes.max;
            changed=true;
            var grown=_vacancyGrow(content,inwardDir,dd);
            var next=Object.assign({},p,{
                content:grown,
                depth:p.depth+dd,
                vacancyBorrowed:true,
                vacancyDepthDelta:_vacancyNumber(p.vacancyDepthDelta,0)+dd
            });
            if (p.vacancyBorrowed !== true) {
                next.vacancyDirection=inwardDir;
                next.vacancyDelta=dd;
            }
            commit(id,next);
        });
        return changed;
    }

    if (runTangentPass())
        runTangentPass();
    if (runCrossDepthPass()) {
        if (runTangentPass())
            runTangentPass();
    }

    // Pass 2: Cross-edge semantic pairs (connectivityDialog parallelEnvelope &
    // perpendicular Sidebar + Edgebar pairs) evaluated against live `working`.
    var winners={
        featureSidebar:null,
        quickNotes:null,
        systemSidebar:null,
        notificationCenter:null,
        connectivityDialog:null
    };
    metadata.forEach(function(item) {
        var role=String(item?.role ?? "");
        if (!Object.prototype.hasOwnProperty.call(winners,role)) return;
        var id=String(item?.id ?? "");
        var req=requestById[id], p=working?.[id];
        if (!(req?.open === true && p && p.visible !== false && p.content)) return;
        var order=_vacancyNumber(req.order,0);
        var current=winners[role];
        if (!current || order > current.order
                || (order === current.order
                    && id.localeCompare(current.id) < 0))
            winners[role]={id:id,meta:item,request:req,placement:p,order:order};
    });

    var activeSidebars=[];
    _sidebarRoles.forEach(function(r) {
        if (winners[r]) {
            activeSidebars.push({
                id:winners[r].id,role:r,meta:winners[r].meta,
                request:winners[r].request,placement:winners[r].placement
            });
        }
    });

    var activePairs=_staticVacancyPairs.slice();
    _sidebarRoles.forEach(function(sRole) {
        var sw=winners[sRole];
        if (!sw) return;
        var sEdge=String(sw.request?.record?.edge ?? "");
        var sObj={id:sw.id,role:sRole,meta:sw.meta,request:sw.request,placement:sw.placement};
        _edgebarRoles.forEach(function(eRole) {
            var ew=winners[eRole];
            if (!ew) return;
            var eEdge=String(ew.request?.record?.edge ?? "");
            if (sEdge === eEdge) return;
            var eObj={id:ew.id,role:eRole,meta:ew.meta,request:ew.request,placement:ew.placement};
            if (_sidebarEdgebarPaired(sObj,eObj,activeSidebars)) {
                activePairs.push({role:sRole,peer:eRole,automatic:eRole,newest:true});
            }
        });
    });

    var plans=[];
    activePairs.forEach(function(pair) {
        var firstWinner=winners[pair.role];
        var secondWinner=winners[pair.peer];
        var first=firstWinner ? {
            id:firstWinner.id,role:pair.role,meta:firstWinner.meta,
            request:firstWinner.request,placement:working[firstWinner.id]
        } : null;
        var second=secondWinner ? {
            id:secondWinner.id,role:pair.peer,meta:secondWinner.meta,
            request:secondWinner.request,placement:working[secondWinner.id]
        } : null;
        if (!first || !second) return;

        var choices=[first,second].map(function(owner) {
            if (working[owner.id]?.vacancyBorrowed === true
                    || owner.request?.preserveAspect === true) return null;
            var peer=owner.id === first.id ? second : first;
            var candidate=_vacancyBestCandidate(owner,peer,working,width,height,insets,gap,pair,externalBlockers,requestById,effSoftness);
            return candidate ? {
                owner:owner,peer:peer,candidate:candidate,
                requestOrder:_vacancyNumber(owner.request?.order,0)
            } : null;
        }).filter(function(x) { return x !== null; });
        if (!choices.length) return;

        // Geometry ownership is automatic and stable. Pointer hover is not an
        // allocator input: entering a moving body must never switch owners,
        // restart placement animation, or be required to obtain the vacancy.
        var ordered=[];
        var preferred=choices.find(function(x) {
            return x.owner.role === pair.automatic;
        });
        // The last opened Sidebar/Edgebar owns the free strip. Keep the
        // connectivity-dialog policy and safe fallback unchanged.
        if (pair.newest === true) {
            preferred=choices.slice().sort(function(a,b) {
                return b.requestOrder-a.requestOrder
                    || Number(b.owner.role === pair.automatic)-Number(a.owner.role === pair.automatic);
            })[0];
        }
        if (preferred) ordered.push(preferred);
        choices.slice().sort(function(a,b) {
            return b.requestOrder-a.requestOrder || b.candidate.gain-a.candidate.gain
                || String(a.owner.id).localeCompare(String(b.owner.id));
        }).forEach(function(x) {
            if (ordered.indexOf(x) < 0) ordered.push(x);
        });

        plans.push({
            pairRole:pair.role + ":" + pair.peer,choices:ordered,
            pairOrder:Math.max(_vacancyNumber(first.request?.order,0),
                _vacancyNumber(second.request?.order,0))
        });
    });

    // Priority matters only when expanded rectangles compete. Independent pairs
    // remain expanded together.
    plans.sort(function(a,b) {
        return b.pairOrder-a.pairOrder
            || String(a.pairRole).localeCompare(String(b.pairRole));
    });

    var accepted=[];
    plans.forEach(function(plan) {
        var chosen=null;
        for (var i=0;i<plan.choices.length;i++) {
            var candidate=plan.choices[i];
            if (working[candidate.owner.id]?.vacancyBorrowed === true) continue;
            var sameOwner=accepted.some(function(other) {
                return String(other.owner.id) === String(candidate.owner.id);
            });
            if (sameOwner) continue;
            var conflict=accepted.some(function(other) {
                var cGap=_vacancyGapFor(candidate.owner.request,other.owner.request,gap,effSoftness);
                return _vacancyCollides(candidate.candidate.content,
                    other.candidate.content,cGap-.01);
            });
            if (!conflict) { chosen=candidate; break; }
        }
        if (!chosen) return;
        commit(chosen.owner.id,_vacancyExpandedPlacement(
            chosen.owner.request,chosen.owner.placement,
            chosen.candidate.content,chosen.candidate.direction,chosen.candidate.delta,
            chosen.candidate.startDelta,chosen.candidate.endDelta));
        accepted.push(chosen);
    });

    // Pass 3: When a body was shrunk symmetrically around its anchorCenter by a
    // one-sided perpendicular blocker (e.g. a sidebar shrunk below an overview
    // popup), restore the unblocked side back toward its requested [along, along + span].
    requests.forEach(function(req) {
        var id=String(req?.id ?? "");
        if (!id || req?.open !== true || req?.preserveAspect === true) return;
        var p=working[id];
        if (!p || p.visible === false || !p.content || p.shrunk !== true)
            return;
        var edge=String(req?.record?.edge ?? "");
        var h=_vacancyHorizontal(edge);
        var depthBorrowOnly=p.vacancyBorrowed === true
            && _vacancyNumber(p.vacancyDepthDelta,0) > 0
            && String(p.vacancyDirection ?? "") === _vacancyInwardDir(edge);
        if (p.vacancyBorrowed === true
                && !depthBorrowOnly
                && p.vacancyDirection !== "both"
                && _vacancyHorizontal(String(p.vacancyDirection ?? "")) === h)
            return;
        var reqAlong=_vacancyNumber(req?.record?.along,NaN);
        var reqSpan=_vacancyNumber(req?.record?.span,NaN);
        if (!Number.isFinite(reqAlong) || !Number.isFinite(reqSpan) || p.span >= reqSpan-.5)
            return;
        var panel=_vacancyPanelRect(req,p,width,height,insets);
        var content=_vacancyRect(p.content);
        var bounds=_vacancySafeBounds(req,width,height,insets);
        var startDir=h ? "left" : "top";
        var endDir=h ? "right" : "bottom";
        var dirs=[startDir,endDir];
        var best=null;
        dirs.forEach(function(dir) {
            var baseWant=dir === "left" ? Math.max(0,panel.x-reqAlong)
                : dir === "right" ? Math.max(0,(reqAlong+reqSpan)-(panel.x+panel.width))
                : dir === "top" ? Math.max(0,panel.y-reqAlong)
                : Math.max(0,(reqAlong+reqSpan)-(panel.y+panel.height));
            var oppositeShift=dir === "left" ? Math.max(0,(panel.x+panel.width)-(reqAlong+reqSpan))
                : dir === "right" ? Math.max(0,panel.x-reqAlong)
                : dir === "top" ? Math.max(0,(panel.y+panel.height)-(reqAlong+reqSpan))
                : Math.max(0,panel.y-reqAlong);
            var want=Math.min(Math.max(0,reqSpan-p.span),baseWant+oppositeShift*.5);
            var clampRes=_vacancyClampDirection(
                id,req,content,panel,bounds,dir,want,
                working,requestById,externalBlockers,gap,effSoftness,null);
            if (clampRes.max < .5 || clampRes.baseCollision) return;
            var grown=_vacancyGrow(content,dir,clampRes.max);
            if (!best || clampRes.max > best.delta)
                best={direction:dir,delta:clampRes.max,content:grown};
        });
        if (!best) return;
        if (p.vacancyBorrowed === true && !depthBorrowOnly) {
            var prevDir=String(p.vacancyDirection ?? "");
            var prevDelta=Math.max(0,_vacancyNumber(p.vacancyDelta,0));
            var nextDir=best.direction;
            var nextDelta=best.delta;
            var nextStartDelta=0, nextEndDelta=0;
            if (prevDir === best.direction) {
                nextDir=prevDir;
                nextDelta=prevDelta+best.delta;
            } else if (prevDir === "both") {
                nextDir="both";
                nextStartDelta=Math.max(0,_vacancyNumber(p.startDelta,0))
                    +(best.direction === startDir ? best.delta : 0);
                nextEndDelta=Math.max(0,_vacancyNumber(p.endDelta,0))
                    +(best.direction === endDir ? best.delta : 0);
                nextDelta=nextStartDelta+nextEndDelta;
            } else if (_oppositeEdges(prevDir,best.direction)) {
                nextDir="both";
                nextStartDelta=prevDir === startDir ? prevDelta : best.delta;
                nextEndDelta=prevDir === startDir ? best.delta : prevDelta;
                nextDelta=nextStartDelta+nextEndDelta;
            }
            var merged=Object.assign({},p,{
                content:best.content,
                along:best.direction === startDir ? (p.along-best.delta) : p.along,
                span:p.span+best.delta,
                vacancyBorrowed:true,
                vacancyDirection:nextDir,
                vacancyDelta:nextDelta
            });
            if (nextDir === "both") {
                merged.startDelta=nextStartDelta;
                merged.endDelta=nextEndDelta;
            }
            commit(id,merged);
            return;
        }
        var nextRestored=_vacancyExpandedPlacement(req,p,best.content,best.direction,best.delta);
        if (depthBorrowOnly)
            nextRestored.vacancyDepthDelta=p.vacancyDepthDelta;
        commit(id,nextRestored);
    });
    return result || placements;
}
