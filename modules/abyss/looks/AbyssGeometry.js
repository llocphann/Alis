.pragma library
// Output-local geometry, shared by presentation, reservations and tests.
function clamp(v, lo, hi) { return Math.max(lo, Math.min(hi, Number(v) || 0)); }
function edge(vertical, bottom) { return vertical ? (bottom ? "right" : "left") : (bottom ? "bottom" : "top"); }
function horizontal(edge) { return edge === "top" || edge === "bottom"; }
// A source can end just before the painted perimeter's inner seam. Keep only
// that source's overlap with its popup interactive across this narrow gap.
// The corridor lies inside the already-painted Edge band, never the workspace.
function popupSourceBridge(source,body,width,height,insets,edge) {
    var empty={x:0,y:0,width:0,height:0};
    if (!source || !body || !insets || !["top","right","bottom","left"].includes(edge)
            || ![width,height,source.x,source.y,source.width,source.height,
                body.x,body.y,body.width,body.height,insets[edge]].every(Number.isFinite)
            || width<=0 || height<=0 || source.width<=0 || source.height<=0
            || body.width<=0 || body.height<=0) return empty;
    var h=horizontal(edge);
    var start=Math.max(0,h ? source.x : source.y,h ? body.x : body.y);
    var end=Math.min(h ? width : height,
        h ? source.x+source.width : source.y+source.height,
        h ? body.x+body.width : body.y+body.height);
    var near,far;
    if (edge==="top") { near=source.y+source.height;far=Math.min(insets.top,body.y); }
    else if (edge==="left") { near=source.x+source.width;far=Math.min(insets.left,body.x); }
    else if (edge==="bottom") { near=Math.max(height-insets.bottom,body.y+body.height);far=source.y; }
    else { near=Math.max(width-insets.right,body.x+body.width);far=source.x; }
    near=Math.max(0,near);far=Math.min(h ? height : width,far);
    if (end<=start || far<=near) return empty;
    return h ? {x:start,y:near,width:end-start,height:far-near}
        : {x:near,y:start,width:far-near,height:end-start};
}
function floatingPopupSourceBridge(source,body,width,height,edge) {
    var empty={x:0,y:0,width:0,height:0};
    if (!source || !body || !["top","right","bottom","left"].includes(edge)
            || ![width,height,source.x,source.y,source.width,source.height,
                body.x,body.y,body.width,body.height].every(Number.isFinite)
            || width<=0 || height<=0 || source.width<=0 || source.height<=0
            || body.width<=0 || body.height<=0) return empty;
    var h=horizontal(edge);
    var start=Math.max(0,h ? source.x : source.y,h ? body.x : body.y);
    var end=Math.min(h ? width : height,
        h ? source.x+source.width : source.y+source.height,
        h ? body.x+body.width : body.y+body.height);
    var near,far;
    if (edge==="top") { near=source.y+source.height;far=body.y; }
    else if (edge==="left") { near=source.x+source.width;far=body.x; }
    else if (edge==="bottom") { near=body.y+body.height;far=source.y; }
    else { near=body.x+body.width;far=source.x; }
    near=Math.max(0,near);far=Math.min(h ? height : width,far);
    if (end<=start || far<=near || (far-near)>48) return empty;
    return h ? {x:start,y:near,width:end-start,height:far-near}
        : {x:near,y:start,width:far-near,height:end-start};
}
// Only the popup's tangent footprint reaches its owning inner Edge. Never
// capture the output-wide strip or the full content canvas hidden by reveal.
function popupInput(content,width,height,insets,edge,paintedSurface,inward) {
    if (!content || content.width <= 0 || content.height <= 0)
        return {x:0,y:0,width:0,height:0};
    var x=content.x,y=content.y,right=x+content.width,bottom=y+content.height;
    var h=horizontal(edge);
    var pad=0;
    // Feature bounds exclude the body's visual padding. The caller supplies
    // the actual painted footprint, including an applied adjacent-Edge weld.
    // Trim its off-output extrusion at the owner seam below.
    if (paintedSurface && paintedSurface.width > 0 && paintedSurface.height > 0) {
        pad=Math.max(0,h
            ? Math.min(content.x-paintedSurface.x,
                paintedSurface.x+paintedSurface.width-content.x-content.width)
            : Math.min(content.y-paintedSurface.y,
                paintedSurface.y+paintedSurface.height-content.y-content.height));
        if (h) {
            x=paintedSurface.x;right=x+paintedSurface.width;
            if (edge === "top") bottom=paintedSurface.y+paintedSurface.height;
            else y=paintedSurface.y;
        } else {
            y=paintedSurface.y;bottom=y+paintedSurface.height;
            if (edge === "left") right=paintedSurface.x+paintedSurface.width;
            else x=paintedSurface.x;
        }
    }
    var joined=Boolean(paintedSurface && (h
        ? (paintedSurface.x < 0 || paintedSurface.x+paintedSurface.width > width)
        : (paintedSurface.y < 0 || paintedSurface.y+paintedSurface.height > height)));
    if (edge === "top") y=joined ? 0 : Math.min(y,insets.top);
    else if (edge === "bottom") bottom=joined ? height : Math.max(bottom,height-insets.bottom);
    else if (edge === "left") x=joined ? 0 : Math.min(x,insets.left);
    else if (edge === "right") right=joined ? width : Math.max(right,width-insets.right);
    x=clamp(x,0,width);y=clamp(y,0,height);
    right=clamp(right,x,width);bottom=clamp(bottom,y,height);
    return {x:x,y:y,width:right-x,height:bottom-y};
}
// The smooth union paints two concave shoulders beyond the body's tangent
// bounds. Rasterize only those small shoulder strips, using the same SDF as
// the field. Expanding the entire body rectangle would capture blank desktop.
// BodyHost produces plain numeric geometry records locally. Only that path
// opts into scalar preparation; external callers retain the original reads.
function popupShouldersSnapshot(width,height,insets,edge,record,radius,softness,recordRadius,roundZeroCorners,cornerWidthInsets) {
    return _popupShoulders(width,height,insets,edge,record,radius,softness,recordRadius,roundZeroCorners,cornerWidthInsets,true);
}
function _shoulderSnapshotNumber(value) {
    return typeof value === "number" && Number.isFinite(value) && Math.abs(value)<=32768;
}
function popupShoulders(width,height,insets,edge,record,radius,softness,recordRadius,roundZeroCorners,cornerWidthInsets) {
    return _popupShoulders(width,height,insets,edge,record,radius,softness,recordRadius,roundZeroCorners,cornerWidthInsets,false);
}
function _popupShoulders(width,height,insets,edge,record,radius,softness,recordRadius,roundZeroCorners,cornerWidthInsets,numericSnapshot) {
    if (!record || !record.surface || record.surface.width <= 0
            || record.surface.height <= 0) return [];
    var h=horizontal(edge),leading=edge === "top" || edge === "left";
    var surface=record.surface;
    var start=Math.floor(h ? surface.x : surface.y);
    var end=Math.ceil(h ? surface.x+surface.width : surface.y+surface.height);
    var extent=Math.floor(h ? width : height);
    var seam=leading ? insets[edge]
        : (h ? height : width)-insets[edge];
    var popupRadius=record.radius ?? recordRadius ?? radius;
    var contactEdges=physicalContactMask(cornerWidthInsets ?? insets,roundZeroCorners);
    var contactEnabled=contactEdges[{top:0,right:1,bottom:2,left:3}[edge]];
    var physicalDepth=leading ? (h ? surface.y+surface.height : surface.x+surface.width)
        : (h ? height-surface.y : width-surface.x);
    var touches=leading ? (h ? surface.y : surface.x)<=0
        : (h ? surface.y+surface.height>=height : surface.x+surface.width>=width);
    var contactRadius=touches && contactEnabled ? physicalContactRadius(
        surface,radius,popupRadius,h ? surface.width : surface.height,physicalDepth) : 0;
    var reach=Math.max(0,softness,contactRadius);
    if(reach<=0)return [];
    var normalReach=Math.max(0,softness,contactRadius-Math.max(0,insets[edge]));
    // 0px Edges still own the bounded contact of a local body with the screen.
    if (insets[edge] <= 0 && contactRadius<=0) return [];
    var firstCross=leading ? Math.floor(seam) : Math.ceil(seam)-1;
    var rows=[];
    // This function has exactly one non-empty record. The old distance()
    // path allocated a new workspace rectangle and walked the same record
    // array for each pixel-center SDF sample (many times per animation frame).
    // Hoist invariant geometry, retain the identical arithmetic/paint oracle.
    var left=insets.left>0 ? insets.left : -64;
    var top=insets.top>0 ? insets.top : -64;
    var right=insets.right>0 ? insets.right : -64;
    var bottom=insets.bottom>0 ? insets.bottom : -64;
    var workspaceRect={x:left,y:top,width:width-left-right,height:height-top-bottom};
    // An adjacent real Edge can make the workspace boundary non-monotone.
    // Scan its finite support exactly instead of bridging an empty pixel gap.
    var cornerSupport=radius+softness;
    var cornerStart=(h ? insets.left : insets.top)+cornerSupport;
    var cornerEnd=extent-(h ? insets.right : insets.bottom)-cornerSupport;
    var painted;
    if (numericSnapshot === true && _shoulderSnapshotNumber(width) && _shoulderSnapshotNumber(height)
            && _shoulderSnapshotNumber(radius) && _shoulderSnapshotNumber(softness)
            && _shoulderSnapshotNumber(popupRadius) && _shoulderSnapshotNumber(surface.x)
            && _shoulderSnapshotNumber(surface.y) && _shoulderSnapshotNumber(surface.width)
            && _shoulderSnapshotNumber(surface.height)) {
        // Reuse scalar geometry only for the caller-owned numeric snapshot.
        var wx=workspaceRect.x,wy=workspaceRect.y,ww=workspaceRect.width/2,wh=workspaceRect.height/2;
        var wr=Math.min(radius,ww,wh);
        var sx=surface.x,sy=surface.y,sw=surface.width/2,sh=surface.height/2;
        var sr=Math.min(popupRadius,sw,sh),sxEnd=surface.x+surface.width,syEnd=surface.y+surface.height;
        var rt=contactEdges[0] && sy<=0 && syEnd>0 ? physicalContactRadius(surface,radius,popupRadius,surface.width,syEnd) : 0;
        var rb=contactEdges[2] && syEnd>=height && sy<height ? physicalContactRadius(surface,radius,popupRadius,surface.width,height-sy) : 0;
        var rl=contactEdges[3] && sx<=0 && sxEnd>0 ? physicalContactRadius(surface,radius,popupRadius,surface.height,sxEnd) : 0;
        var rr=contactEdges[1] && sxEnd>=width && sx<width ? physicalContactRadius(surface,radius,popupRadius,surface.height,width-sx) : 0;
        // Each strip has one fixed cross coordinate. Prepare that axis once
        // inside this numeric snapshot, retaining the original SDF arithmetic.
        // Nothing is retained across calls or shared between different bodies.
        var lastCross=NaN,workspaceCross=0,surfaceCross=0;
        painted=function(tangent,cross) {
            if (cross!==lastCross) {
                lastCross=cross;
                workspaceCross=h ? Math.abs(cross+.5-wy-wh)-wh+wr : Math.abs(cross+.5-wx-ww)-ww+wr;
                surfaceCross=h ? Math.abs(cross+.5-sy-sh)-sh+sr : Math.abs(cross+.5-sx-sw)-sw+sr;
            }
            var x=h ? tangent+.5 : cross+.5;
            var y=h ? cross+.5 : tangent+.5;
            var qx=h ? Math.abs(x-wx-ww)-ww+wr : workspaceCross;
            var qy=h ? workspaceCross : Math.abs(y-wy-wh)-wh+wr;
            var d=Math.min(-(Math.hypot(Math.max(qx,0),Math.max(qy,0))+Math.min(Math.max(qx,qy),0)-wr),
                perimeterContactDistance(x,y,width,height,insets,radius,contactEdges));
            qx=h ? Math.abs(x-sx-sw)-sw+sr : surfaceCross;
            qy=h ? surfaceCross : Math.abs(y-sy-sh)-sh+sr;
            var bd=Math.hypot(Math.max(qx,0),Math.max(qy,0))+Math.min(Math.max(qx,qy),0)-sr;
            var cd=Infinity;
            if(rt>0)cd=Math.min(cd,contactCornerDistance(x,y,sx,sxEnd,rt));
            if(rb>0)cd=Math.min(cd,contactCornerDistance(x,height-y,sx,sxEnd,rb));
            if(rl>0)cd=Math.min(cd,contactCornerDistance(y,x,sy,syEnd,rl));
            if(rr>0)cd=Math.min(cd,contactCornerDistance(y,width-x,sy,syEnd,rr));
            d=smoothUnion(d,Math.min(bd,cd),softness);
            return d<0;
        };
    } else {
        painted=function(tangent,cross) {
            var x=h ? tangent+.5 : cross+.5;
            var y=h ? cross+.5 : tangent+.5;
            var d=Math.min(-roundedDistance(x,y,workspaceRect,radius),
                perimeterContactDistance(x,y,width,height,insets,radius,contactEdges));
            d=smoothUnion(d,surfaceDistance(x,y,width,height,surface,popupRadius,contactEdges,radius),softness);
            return d<0;
        };
    }
    var append=function(first,last,cross) {
        rows.push(h ? {x:first,y:cross,width:Math.max(0,last-first),height:1}
            : {x:cross,y:first,width:1,height:Math.max(0,last-first)});
    };
    var scan=function(first,last,cross) {
        // A nearby physical corner can make the SDF non-monotone. Preserve
        // each filled interval instead of bridging an empty pixel gap.
        var segment=-1,before=rows.length;
        for (var t=first;t<last;t++) {
            if (painted(t,cross)) { if (segment < 0) segment=t; }
            else if (segment >= 0) { append(segment,t,cross);segment=-1; }
        }
        if (segment >= 0) append(segment,last,cross);
        if (rows.length === before) append(first,first,cross);
    };
    var firstStep=record.joinedEdge ? -Math.ceil(Math.max(0,insets[edge])) : 0;
    for (var i=firstStep;i<Math.ceil(normalReach)+1;i++) {
        var cross=firstCross+(leading ? i : -i);
        if (cross < 0 || cross >= Math.floor(h ? height : width)) continue;
        var lo=Math.max(0,Math.floor(start-reach)),hi=Math.max(0,Math.min(extent,start));
        var first=lo,last=hi;
        while (lo < hi) {
            var middle=Math.floor((lo+hi)/2);
            if (painted(middle,cross)) hi=middle; else lo=middle+1;
        }
        if (first < cornerStart) scan(first,last,cross);
        else append(lo,last,cross);
        lo=Math.min(extent,end);hi=Math.min(extent,Math.ceil(end+reach));
        first=Math.max(0,lo);last=hi;
        while (lo < hi) {
            var middle=Math.floor((lo+hi)/2);
            if (painted(middle,cross)) lo=middle+1; else hi=middle;
        }
        if (last > cornerEnd) scan(first,last,cross);
        else append(first,lo,cross);
    }
    return rows;
}
function rectContains(rect,x,y) {
    return rect && rect.width > 0 && rect.height > 0 && x >= rect.x && y >= rect.y
        && x < rect.x+rect.width && y < rect.y+rect.height;
}
function insets(thickness, barEdge, barThickness, barShown) {
    var result = {left: thickness, top: thickness, right: thickness, bottom: thickness};
    if (barShown && barEdge in result) result[barEdge] = Math.max(thickness, barThickness);
    return result;
}
function targets(name, list, connected) {
    if (!list || !list.length) return true;
    return list.indexOf(name) >= 0 || !connected.some(function(n) { return list.indexOf(n) >= 0; });
}
function _alongEdgePads(edge, pad, joinedEdge) {
    var h = horizontal(edge);
    var je = String(joinedEdge || "");
    return {
        first: (h ? je === "left" : je === "top") ? 0 : pad,
        last: (h ? je === "right" : je === "bottom") ? 0 : pad
    };
}
function clampedPanelAlong(width, height, insets, edge, along, span, padding, joinedEdge) {
    var h = horizontal(edge);
    var first = h ? Number(insets?.left ?? 0) : Number(insets?.top ?? 0);
    var last = h ? (Number(width) - Number(insets?.right ?? 0)) : (Number(height) - Number(insets?.bottom ?? 0));
    var p = clamp(padding, 0, Math.max(0, (last - first) / 8));
    var ep = _alongEdgePads(edge, p, joinedEdge);
    var clampedSpan = clamp(span, 0, Math.max(0, last - first - ep.first - ep.last));
    return clamp(along, first + ep.first, Math.max(first + ep.first, last - ep.last - clampedSpan));
}
function panel(width, height, insets, edge, along, span, depth, progress, padding, obstacles, largeSurface, joinedEdge, maxCrossRatio) {
    insets = insets || {left: 0, top: 0, right: 0, bottom: 0};
    var h = horizontal(edge);
    var first = h ? (insets.left ?? 0) : (insets.top ?? 0);
    var last = h ? width - (insets.right ?? 0) : height - (insets.bottom ?? 0);
    var firstBound=first, lastBound=last;
    // Keep content out of perpendicular panels. Besides avoiding overlapping
    // controls this prevents a popup and sidebar sealing a second workspace
    // pocket at their corner. The final painter still computes one true union.
    for (var i=0;i<(obstacles || []).length;i++) {
        var other=obstacles[i];
        if (horizontal(other.edge) === h) continue;
        if (other.edge === "left" || other.edge === "top") first += other.depth + 48 * (other.progress ?? 1);
        else last -= other.depth + 48 * (other.progress ?? 1);
    }
    first = clamp(first,firstBound,lastBound);
    last = Math.max(first,Math.min(last,lastBound));
    var p = clamp(padding, 0, Math.max(0, (last-first)/8));
    var ep = _alongEdgePads(edge, p, joinedEdge);
    span = clamp(span, 0, Math.max(0, last-first-ep.first-ep.last));
    along = clamp(along, first+ep.first, Math.max(first+ep.first, last-ep.last-span));
    // Opposing panels can never close the workspace opening.
    var crossRatio = (typeof maxCrossRatio === "number" && maxCrossRatio > 0) ? maxCrossRatio : (largeSurface ? 0.92 : 0.42);
    depth = clamp(depth, 0, (h ? height-insets.top-insets.bottom : width-insets.left-insets.right)*crossRatio);
    var d = depth * clamp(progress, 0, 1.035);
    var x = h ? along : edge === "left" ? insets.left : width-insets.right-d;
    var y = h ? edge === "top" ? insets.top : height-insets.bottom-d : along;
    var crossPad = Math.min(p,d/2);
    var content = {x:x+(h?p:crossPad), y:y+(h?crossPad:p), width:Math.max(0,h?span-2*p:d-2*crossPad), height:Math.max(0,h?d-2*crossPad:span-2*p)};
    // The geometry extends through its owner to the physical screen boundary.
    // There is no detached component fill, endpoint patch or alpha overlap.
    var surface = h ? {x:along, y:edge==="top"?-50:y, width:span, height:d+insets[edge]+50}
        : {x:edge==="left"?-50:x, y:along, width:d+insets[edge]+50, height:span};
    if (d <= 0) surface = {x:0,y:0,width:0,height:0};
    return {edge:edge, content:content, surface:surface, depth:d, targetDepth:depth, progress:clamp(progress,0,1.035), span:span, along:along};
}
// Keep each body's readable contents at its requested size while its one union
// record reaches through the inner tier to the physical Edge.
function placedPanel(width,height,insets,edge,along,span,depth,progress,padding,obstacles,largeSurface,placement,joinedEdge,maxCrossRatio) {
    if (!placement) return panel(width,height,insets,edge,along,span,depth,progress,padding,obstacles,largeSurface,joinedEdge,maxCrossRatio);

    // A resolved placement has already passed the allocator (and any temporary
    // vacancy post-pass). Trust that placement up to the output's hard safe
    // bounds instead of reapplying panel()'s normal 42/92% resting-depth cap.
    // Base allocator placements are already capped by their requested record, so
    // this is byte-for-byte equivalent while borrowing is inactive and lets the
    // existing placement Behavior restore a borrowed depth without a clamp snap.
    var h=horizontal(edge);
    var first=h ? insets.left : insets.top;
    var last=h ? width-insets.right : height-insets.bottom;
    var pad=clamp(padding,0,Math.max(0,(last-first)/8));
    var ep=_alongEdgePads(edge,pad,joinedEdge);
    var placedAlong=Number.isFinite(Number(placement.along))
        ? Number(placement.along) : along;
    var placedSpan=Number.isFinite(Number(placement.span))
        ? Number(placement.span) : span;
    var placedDepth=Number.isFinite(Number(placement.depth))
        ? Number(placement.depth) : depth;
    var placedInward=Number.isFinite(Number(placement.inward))
        ? Math.max(0,Number(placement.inward)) : 0;

    placedSpan=clamp(placedSpan,0,Math.max(0,last-first-ep.first-ep.last));
    placedAlong=clamp(placedAlong,first+ep.first,
        Math.max(first+ep.first,last-ep.last-placedSpan));

    var crossExtent=Math.max(0,h
        ? height-insets.top-insets.bottom
        : width-insets.left-insets.right);
    placedInward=clamp(placedInward,0,crossExtent);
    // Content/input safety is enforced by the allocator/resolver. Do not
    // subtract inward from the panel depth here: legacy resting placements may
    // legitimately carry their padding beyond the inner safe-content bound,
    // and doing so changes inactive geometry. Depth itself still cannot exceed
    // one full output cross-axis.
    placedDepth=clamp(placedDepth,0,crossExtent);

    var reveal=clamp(progress,0,1.035);
    var currentDepth=placedDepth*reveal;
    var offset=placedInward*reveal;
    var x=h ? placedAlong
        : edge === "left"
            ? insets.left+offset
            : width-insets.right-currentDepth-offset;
    var y=h
        ? edge === "top"
            ? insets.top+offset
            : height-insets.bottom-currentDepth-offset
        : placedAlong;
    var crossPad=Math.min(pad,currentDepth/2);
    var content={
        x:x+(h ? pad : crossPad),
        y:y+(h ? crossPad : pad),
        width:Math.max(0,h
            ? placedSpan-2*pad
            : currentDepth-2*crossPad),
        height:Math.max(0,h
            ? currentDepth-2*crossPad
            : placedSpan-2*pad)
    };
    var reach=currentDepth+offset;
    var surface=h
        ? {
            x:placedAlong,
            y:edge === "top" ? -50 : y,
            width:placedSpan,
            height:reach+insets[edge]+50
        }
        : {
            x:edge === "left" ? -50 : x,
            y:placedAlong,
            width:reach+insets[edge]+50,
            height:placedSpan
        };
    if (reach <= 0 || placement.visible === false)
        surface={x:0,y:0,width:0,height:0};
    return {
        edge:edge,
        content:content,
        surface:surface,
        depth:reach,
        targetDepth:placedDepth+placedInward,
        progress:reveal,
        span:placedSpan,
        along:placedAlong
    };
}
function roundedDistance(x, y, rect, radius) {
    var r = Math.min(radius, rect.width/2, rect.height/2);
    var qx = Math.abs(x-rect.x-rect.width/2)-rect.width/2+r;
    var qy = Math.abs(y-rect.y-rect.height/2)-rect.height/2+r;
    return Math.hypot(Math.max(qx,0),Math.max(qy,0))+Math.min(Math.max(qx,qy),0)-r;
}
function smoothUnion(a, b, k) {
    if (k <= 0) return Math.min(a,b);
    var h = Math.max(k-Math.abs(a-b),0)/k;
    return Math.min(a,b)-h*h*k*0.25;
}
// A contact follows the actual rectangle crossing the physical boundary.
// Its concave quarter circle meets that boundary and the body's side with
// continuous tangents; no output-wide strip or fixed screen-corner patch.
function contactCornerDistance(tangent,normal,start,end,radius) {
    if(!(radius>0))return Infinity;
    var q=Math.min(tangent-start+radius,end+radius-tangent);
    // Finite distance outside the two endpoints keeps AA and shadow attached
    // to the actual contour rather than cutting them off at an invisible box.
    if(normal<0)return Math.hypot(Math.min(q,0),normal);
    if(normal>radius)return Math.min(Math.hypot(Math.min(q,0),normal),
        Math.hypot(Math.max(radius-q,0),normal-radius));
    if(q<0)return Math.hypot(q,normal);
    var circle=radius-Math.hypot(q,normal-radius);
    var clip=Math.max(-q,-normal,normal-radius);
    return Math.max(circle,clip);
}
function physicalContactRadius(rect,radius,bodyRadius,span,depth) {
    // The concave contact must end on the body's straight side, before the
    // inherited/custom bottom rounding begins. Otherwise their union produces
    // a protruding tip and a different shadow near the module's lower corner.
    var rounded=Math.max(0,Math.min(bodyRadius,rect.width/2,rect.height/2));
    return Math.max(0,Math.min(radius,span/2,depth-rounded));
}
function physicalContactDistance(x,y,width,height,rect,radius,enabledEdges,bodyRadius) {
    if(!enabledEdges)return Infinity;
    var d=Infinity;
    if(enabledEdges[0] && rect.y<=0 && rect.y+rect.height>0)
        d=Math.min(d,contactCornerDistance(x,y,rect.x,rect.x+rect.width,
            physicalContactRadius(rect,radius,bodyRadius ?? 0,rect.width,rect.y+rect.height)));
    if(enabledEdges[2] && rect.y+rect.height>=height && rect.y<height)
        d=Math.min(d,contactCornerDistance(x,height-y,rect.x,rect.x+rect.width,
            physicalContactRadius(rect,radius,bodyRadius ?? 0,rect.width,height-rect.y)));
    if(enabledEdges[3] && rect.x<=0 && rect.x+rect.width>0)
        d=Math.min(d,contactCornerDistance(y,x,rect.y,rect.y+rect.height,
            physicalContactRadius(rect,radius,bodyRadius ?? 0,rect.height,rect.x+rect.width)));
    if(enabledEdges[1] && rect.x+rect.width>=width && rect.x<width)
        d=Math.min(d,contactCornerDistance(y,width-x,rect.y,rect.y+rect.height,
            physicalContactRadius(rect,radius,bodyRadius ?? 0,rect.height,width-rect.x)));
    return d;
}
function surfaceDistance(x,y,width,height,rect,radius,enabledEdges,contactRadius) {
    return Math.min(roundedDistance(x,y,rect,radius),
        physicalContactDistance(x,y,width,height,rect,contactRadius ?? radius,enabledEdges,radius));
}
function perimeterContactDistance(x,y,width,height,insets,radius,enabledEdges) {
    if (!enabledEdges || !(enabledEdges[0] || enabledEdges[1] || enabledEdges[2] || enabledEdges[3]))
        return Infinity;
    var left=Math.max(0,insets.left),top=Math.max(0,insets.top);
    var right=Math.max(0,insets.right),bottom=Math.max(0,insets.bottom);
    var r=Math.max(0,Math.min(radius,(width-left-right)/2,(height-top-bottom)/2));
    if (!(r>0)) return Infinity;
    var d=Infinity;
    if (enabledEdges[0] && insets.top<=0.001) {
        if (insets.left>0.001) d=Math.min(d,contactCornerDistance(x,y,-width,insets.left,r));
        if (insets.right>0.001) d=Math.min(d,contactCornerDistance(x,y,width-insets.right,width*2,r));
    }
    if (enabledEdges[2] && insets.bottom<=0.001) {
        if (insets.left>0.001) d=Math.min(d,contactCornerDistance(x,height-y,-width,insets.left,r));
        if (insets.right>0.001) d=Math.min(d,contactCornerDistance(x,height-y,width-insets.right,width*2,r));
    }
    if (enabledEdges[3] && insets.left<=0.001) {
        if (insets.top>0.001) d=Math.min(d,contactCornerDistance(y,x,-height,insets.top,r));
        if (insets.bottom>0.001) d=Math.min(d,contactCornerDistance(y,x,height-insets.bottom,height*2,r));
    }
    if (enabledEdges[1] && insets.right<=0.001) {
        if (insets.top>0.001) d=Math.min(d,contactCornerDistance(y,width-x,-height,insets.top,r));
        if (insets.bottom>0.001) d=Math.min(d,contactCornerDistance(y,width-x,height-insets.bottom,height*2,r));
    }
    return d;
}
function distance(x, y, width, height, insets, radius, records, softness, recordRadius, roundZeroCorners, cornerWidthInsets) {
    var left=insets.left>0 ? insets.left : -64, top=insets.top>0 ? insets.top : -64;
    var right=insets.right>0 ? insets.right : -64, bottom=insets.bottom>0 ? insets.bottom : -64;
    var contactEdges=physicalContactMask(cornerWidthInsets ?? insets,roundZeroCorners);
    var d = Math.min(-roundedDistance(x,y,{x:left,y:top,width:width-left-right,height:height-top-bottom},radius),
        perimeterContactDistance(x,y,width,height,insets,radius,contactEdges));
    for (var i=0;i<records.length;i++) {
        var rec=records[i];
        if (rec.surface.width>0 && rec.surface.height>0)
            d=smoothUnion(d,surfaceDistance(x,y,width,height,rec.surface,rec.radius ?? recordRadius ?? radius,contactEdges,radius),softness);
    }
    return d;
}

function barZones(layout, vertical, modules) {
    var keys=vertical ? ["top","centerTop","center","centerBottom","bottom"] : ["left","centerLeft","center","centerRight","right"];
    var seen={};
    return keys.map(function(key) {
        return (layout[key] || []).map(function(id) { return id === "sysTray" ? "tray" : id; })
            .filter(function(id) {
                if (id === "spacer" || id === "taskbar" || seen[id]) return false;
                seen[id]=true;
                return modules[id === "tray" ? "sysTray" : id] !== false;
            });
    });
}

// Extend the same union record through a nearby adjacent Edge. Content geometry
// and input bounds stay unchanged; no second connector/painter is constructed.
function joinCorner(record, adjacent, width, height, insets) {
    if (!record || !record.surface || record.surface.width<=0 || record.surface.height<=0
            || (record.progress !== undefined && record.progress <= 0)
            || (record.depth !== undefined && record.depth <= 0)
            || !["left","right","top","bottom"].includes(adjacent)
            || horizontal(record.edge)===horizontal(adjacent)) return record;
    var surface = record.surface;
    var gap = adjacent==="left" ? surface.x-insets.left
        : adjacent==="right" ? width-insets.right-surface.x-surface.width
        : adjacent==="top" ? surface.y-insets.top
        : height-insets.bottom-surface.y-surface.height;
    if (gap>160) return record; // A separately positioned popup cannot bridge the workspace.
    surface = Object.assign({},surface);
    if (adjacent==="left") { surface.width += surface.x+50;surface.x=-50; }
    else if (adjacent==="right") surface.width=width+50-surface.x;
    else if (adjacent==="top") { surface.height += surface.y+50;surface.y=-50; }
    else surface.height=height+50-surface.y;
    return Object.assign({},record,{surface:surface,joinedEdge:adjacent});
}

// Trim coplanar overlapping painted surfaces along the same Screen Edge before
// SDF union so stacked L-shaped pairs (e.g. Sidebar + expanded Edgebar) do not
// suffer smooth-union contour inflation along their shared top/bottom seam, AND
// weld tangent seams (equal-depth coplanar peers, asymmetric-depth Tier-1/Tier-0
// neighbors, and perpendicular cross-edge L-junctions) so abutting corners form
// 90-degree concave fillets instead of inward/pinched rounding.
function trimCoplanarOverlap(records, softness, defaultRadius) {
    if (!records || records.length < 2 || !(softness > 0)) return records;
    var out = records.slice();
    var cloned = {};
    var recededStart = {};
    var recededEnd = {};
    function cloneSurface(idx) {
        if (cloned[idx]) return out[idx].surface;
        var orig = out[idx];
        var nextSurf = orig && orig.surface ? Object.assign({}, orig.surface) : {x:0,y:0,width:0,height:0};
        out[idx] = Object.assign({}, orig, {surface: nextSurf});
        cloned[idx] = true;
        return out[idx].surface;
    }
    for (var i = 0; i < records.length; i++) {
        var aRec = records[i];
        if (!aRec || !aRec.surface || aRec.surface.width <= 0 || aRec.surface.height <= 0) continue;
        var edge = String(aRec.edge || "");
        if (!["top", "bottom", "left", "right"].includes(edge)) continue;
        var h = horizontal(edge);
        var as = aRec.surface;
        var aC0 = h ? as.y : as.x;
        var aC1 = aC0 + (h ? as.height : as.width);
        var aCW = aC1 - aC0;
        var aT0 = h ? as.x : as.y;
        var aT1 = aT0 + (h ? as.width : as.height);

        for (var j = 0; j < records.length; j++) {
            if (i === j) continue;
            var bRec = records[j];
            if (!bRec || String(bRec.edge || "") !== edge) continue;
            var bsOrig = bRec.surface;
            if (!bsOrig || bsOrig.width <= 0 || bsOrig.height <= 0) continue;
            var bC0 = h ? bsOrig.y : bsOrig.x;
            var bC1 = bC0 + (h ? bsOrig.height : bsOrig.width);
            var bCW = bC1 - bC0;
            if (aC0 > bC0 + 1 || aC1 < bC1 - 1) continue;

            var bT0Orig = h ? bsOrig.x : bsOrig.y;
            var bT1Orig = bT0Orig + (h ? bsOrig.width : bsOrig.height);
            var wider = aCW > bCW + 1;
            var bs = out[j].surface;
            var bT0 = h ? bs.x : bs.y;
            var bT1 = bT0 + (h ? bs.width : bs.height);
            if (bs.width <= 0 || bs.height <= 0) continue;

            // Case 1: B is wholly inside A's footprint -> suppress duplicate SDF box.
            if (aT0 <= bT0Orig + 1.5 && aT1 >= bT1Orig - 1.5
                    && (wider || (Math.abs(aT0 - bT0Orig) <= 1.5 && Math.abs(aT1 - bT1Orig) <= 1.5 && i < j))) {
                var zeroSurf = cloneSurface(j);
                zeroSurf.width = 0;
                zeroSurf.height = 0;
                continue;
            }
            // Case 2: Coplanar start seam with B extending past A's end -> recede B start inside A.
            if ((wider || bT1Orig > aT1 + 1.5)
                    && bT0 >= aT0 - 1.5 && bT0 < aT0 + softness
                    && bT1Orig > aT1 + 1.5 && aT1 > aT0 + softness + 2) {
                var nextStart = Math.min(aT0 + softness + 0.5, aT1 - 2);
                if (bT1 > nextStart + 2 && nextStart > bT0) {
                    var startSurf = cloneSurface(j);
                    if (h) { startSurf.x = nextStart; startSurf.width = bT1 - nextStart; }
                    else { startSurf.y = nextStart; startSurf.height = bT1 - nextStart; }
                    recededStart[j] = true;
                }
                continue;
            }
            // Case 3: Coplanar end seam with B extending past A's start -> recede B end inside A.
            if ((wider || bT0Orig < aT0 - 1.5)
                    && bT1 <= aT1 + 1.5 && bT1 > aT1 - softness
                    && bT0Orig < aT0 - 1.5 && aT0 < aT1 - softness - 2) {
                var nextEnd = Math.max(aT1 - softness - 0.5, aT0 + 2);
                if (nextEnd > bT0 + 2 && nextEnd < bT1) {
                    var endSurf = cloneSurface(j);
                    if (h) endSurf.width = nextEnd - bT0;
                    else endSurf.height = nextEnd - bT0;
                    recededEnd[j] = true;
                }
            }
        }
    }

    // Phase 2: Weld abutting/pinched tangent & cross-edge L-junction seams.
    var baseR = (Number.isFinite(Number(defaultRadius)) && Number(defaultRadius) > 0)
        ? Number(defaultRadius) : Math.max(20, softness);
    var directBridgeGap = Math.max(10, softness * 0.55);
    var backedBridgeGap = Math.max(18, softness + 2);

    function isActive(idx) {
        var r = out[idx];
        return Boolean(r && r.surface && r.surface.width > 0 && r.surface.height > 0);
    }
    function effRadius(rec) {
        var r = Number(rec && rec.radius);
        return Number.isFinite(r) ? r : baseR;
    }
    function sameEdgeAnchor(edge, aC0, aC1, bC0, bC1) {
        return (edge === "left" || edge === "top")
            ? Math.abs(aC0 - bC0) <= 2
            : Math.abs(aC1 - bC1) <= 2;
    }
    function isBackedAcrossGap(edge, h, tStart, tEnd, minCrossWidth, skipI, skipJ) {
        var aRef = out[skipI];
        var asRef = aRef ? aRef.surface : null;
        if (!asRef) return false;
        var refC0 = h ? asRef.y : asRef.x;
        var refC1 = refC0 + (h ? asRef.height : asRef.width);
        for (var p = 0; p < out.length; p++) {
            if (p === skipI || p === skipJ || !isActive(p)) continue;
            var pRec = out[p];
            if (String(pRec.edge || "") !== edge) continue;
            var ps = pRec.surface;
            var pC0 = h ? ps.y : ps.x;
            var pC1 = pC0 + (h ? ps.height : ps.width);
            var pCW = pC1 - pC0;
            if (pCW >= minCrossWidth - 1.5) continue;
            if (!sameEdgeAnchor(edge, refC0, refC1, pC0, pC1)) continue;
            var pT0 = h ? ps.x : ps.y;
            var pT1 = pT0 + (h ? ps.width : ps.height);
            if (pT0 <= tStart + 1.5 && pT1 >= tEnd - 1.5)
                return true;
        }
        return false;
    }

    // Phase 2a: Merge adjacent/grazing equal-depth coplanar same-edge peers.
    var mergedAny = true;
    while (mergedAny) {
        mergedAny = false;
        for (var mI = 0; mI < out.length && !mergedAny; mI++) {
            if (!isActive(mI)) continue;
            var mA = out[mI];
            var mEdge = String(mA.edge || "");
            if (!["top", "bottom", "left", "right"].includes(mEdge)) continue;
            var mH = horizontal(mEdge);
            var mAs = mA.surface;
            var mAC0 = mH ? mAs.y : mAs.x;
            var mAC1 = mAC0 + (mH ? mAs.height : mAs.width);
            var mACW = mAC1 - mAC0;
            var mAT0 = mH ? mAs.x : mAs.y;
            var mAT1 = mAT0 + (mH ? mAs.width : mAs.height);
            var mRA = effRadius(mA);

            for (var mJ = mI + 1; mJ < out.length; mJ++) {
                if (!isActive(mJ)) continue;
                var mB = out[mJ];
                if (String(mB.edge || "") !== mEdge) continue;
                var mBs = mB.surface;
                var mBC0 = mH ? mBs.y : mBs.x;
                var mBC1 = mBC0 + (mH ? mBs.height : mBs.width);
                if (Math.abs(mAC0 - mBC0) > 1.5 || Math.abs(mAC1 - mBC1) > 1.5) continue;
                if (Math.abs(mRA - effRadius(mB)) > 1.5) continue;
                var mBT0 = mH ? mBs.x : mBs.y;
                var mBT1 = mBT0 + (mH ? mBs.width : mBs.height);

                var firstIdx = mAT0 <= mBT0 ? mI : mJ;
                var secondIdx = firstIdx === mI ? mJ : mI;
                var fT0 = Math.min(mAT0, mBT0);
                var fT1 = firstIdx === mI ? mAT1 : mBT1;
                var sT0 = firstIdx === mI ? mBT0 : mAT0;
                var sT1 = firstIdx === mI ? mBT1 : mAT1;
                var mGap = sT0 - fT1;
                var gapS = Math.min(fT1, sT0), gapE = Math.max(fT1, sT0);
                var mLimit = isBackedAcrossGap(mEdge, mH, gapS, gapE, mACW, mI, mJ)
                    ? backedBridgeGap : directBridgeGap;
                if (mGap <= mLimit) {
                    var keepSurf = cloneSurface(firstIdx);
                    var killSurf = cloneSurface(secondIdx);
                    var mergedT0 = Math.min(fT0, sT0);
                    var mergedT1 = Math.max(fT1, sT1);
                    if (mH) { keepSurf.x = mergedT0; keepSurf.width = mergedT1 - mergedT0; }
                    else { keepSurf.y = mergedT0; keepSurf.height = mergedT1 - mergedT0; }
                    killSurf.width = 0;
                    killSurf.height = 0;
                    mergedAny = true;
                    break;
                }
            }
        }
    }

    // Phase 2b: Same-edge asymmetric-depth perpendicular tangent seam weld
    // (sorted descending by cross-width so multi-tier staircases propagate cleanly).
    var ordered = [];
    for (var oIdx = 0; oIdx < out.length; oIdx++) {
        if (!isActive(oIdx)) continue;
        var oRec = out[oIdx];
        var oEdge = String(oRec.edge || "");
        if (!["top", "bottom", "left", "right"].includes(oEdge)) continue;
        var oH = horizontal(oEdge);
        var oCW = oH ? oRec.surface.height : oRec.surface.width;
        ordered.push({ idx: oIdx, cw: oCW });
    }
    ordered.sort(function(u, v) { return v.cw - u.cw; });

    for (var pIdx = 0; pIdx < ordered.length; pIdx++) {
        var idxA = ordered[pIdx].idx;
        if (!isActive(idxA)) continue;
        var recA = out[idxA];
        var pEdge = String(recA.edge);
        var pH = horizontal(pEdge);
        var sA = recA.surface;
        var pAC0 = pH ? sA.y : sA.x;
        var pAC1 = pAC0 + (pH ? sA.height : sA.width);
        var pACW = pAC1 - pAC0;
        var pAT0 = pH ? sA.x : sA.y;
        var pAT1 = pAT0 + (pH ? sA.width : sA.height);

        for (var qIdx = pIdx + 1; qIdx < ordered.length; qIdx++) {
            var idxB = ordered[qIdx].idx;
            if (!isActive(idxB)) continue;
            var recB = out[idxB];
            if (String(recB.edge || "") !== pEdge) continue;
            var sB = recB.surface;
            var pBC0 = pH ? sB.y : sB.x;
            var pBC1 = pBC0 + (pH ? sB.height : sB.width);
            var pBCW = pBC1 - pBC0;
            if (pACW <= pBCW + 1.5) continue;
            if (!sameEdgeAnchor(pEdge, pAC0, pAC1, pBC0, pBC1)) continue;

            var pBT0 = pH ? sB.x : sB.y;
            var pBT1 = pBT0 + (pH ? sB.width : sB.height);
            var pen = Math.min(effRadius(recB), pBCW * 0.5) + 1;
            var farGuard = Math.min(softness + 1, Math.max(2, (pAT1 - pAT0) * 0.5));

            // Case 2b-i: Shallower B extends past A's end -> extend B's start inside A.
            if (pBT1 > pAT1 + 1.5 && !recededStart[idxB]) {
                var gapAfter = pBT0 - pAT1;
                var limAfter = isBackedAcrossGap(pEdge, pH, Math.min(pAT1, pBT0), Math.max(pAT1, pBT0), pBCW, idxA, idxB)
                    ? backedBridgeGap : directBridgeGap;
                if (gapAfter <= limAfter && pBT0 > pAT1 - pen) {
                    var farSafeAfter = pAT0 + farGuard;
                    var targetStart = Math.max(farSafeAfter, pAT1 - pen);
                    if (targetStart < pBT0 - 0.25) {
                        var extBStart = cloneSurface(idxB);
                        if (pH) { extBStart.x = targetStart; extBStart.width = pBT1 - targetStart; }
                        else { extBStart.y = targetStart; extBStart.height = pBT1 - targetStart; }
                    }
                }
            }
            // Case 2b-ii: Shallower B extends before A's start -> extend B's end inside A.
            if (pBT0 < pAT0 - 1.5 && !recededEnd[idxB]) {
                var gapBefore = pAT0 - pBT1;
                var limBefore = isBackedAcrossGap(pEdge, pH, Math.min(pBT1, pAT0), Math.max(pBT1, pAT0), pBCW, idxA, idxB)
                    ? backedBridgeGap : directBridgeGap;
                if (gapBefore <= limBefore && pBT1 < pAT0 + pen) {
                    var farSafeBefore = pAT1 - farGuard;
                    var targetEnd = Math.min(farSafeBefore, pAT0 + pen);
                    if (targetEnd > pBT1 + 0.25) {
                        var extBEnd = cloneSurface(idxB);
                        if (pH) extBEnd.width = targetEnd - pBT0;
                        else extBEnd.height = targetEnd - pBT0;
                    }
                }
            }
        }
    }

    // Phase 2c: Perpendicular cross-edge L-junction weld (non-corner-joined adjacent peers).
    for (var xI = 0; xI < out.length; xI++) {
        if (!isActive(xI)) continue;
        var wRec = out[xI];
        var wEdge = String(wRec.edge || "");
        if (!["top", "bottom", "left", "right"].includes(wEdge)) continue;
        var wH = horizontal(wEdge);
        var wS = wRec.surface;
        var wC0 = wH ? wS.y : wS.x;
        var wC1 = wC0 + (wH ? wS.height : wS.width);
        var wCW = wC1 - wC0;
        if (wCW <= softness + 4) continue;
        var wT0 = wH ? wS.x : wS.y;
        var wT1 = wT0 + (wH ? wS.width : wS.height);
        var wallAtEnd = (wEdge === "left" || wEdge === "top");
        var wallCoord = wallAtEnd ? wC1 : wC0;
        var crossSafe = Math.min(softness + 1, Math.max(2, wCW * 0.5));

        for (var xJ = 0; xJ < out.length; xJ++) {
            if (xI === xJ || !isActive(xJ)) continue;
            var mRec = out[xJ];
            var mEd = String(mRec.edge || "");
            if (!["top", "bottom", "left", "right"].includes(mEd)) continue;
            var mHoriz = horizontal(mEd);
            if (mHoriz === wH) continue;
            var mS = mRec.surface;
            var mCross0 = mHoriz ? mS.y : mS.x;
            var mCross1 = mCross0 + (mHoriz ? mS.height : mS.width);
            var mCrossW = mCross1 - mCross0;
            var meetsOuterStart = (mEd === "top" || mEd === "left");
            var spansWall = meetsOuterStart
                ? (wT0 <= mCross0 + 2 && wT1 >= mCross1 + softness + 1)
                : (wT1 >= mCross1 - 2 && wT0 <= mCross0 - softness - 1);
            if (!spansWall) continue;

            var mTan0 = mHoriz ? mS.x : mS.y;
            var mTan1 = mTan0 + (mHoriz ? mS.width : mS.height);
            var mPen = Math.min(effRadius(mRec), mCrossW * 0.5) + 1;
            if (wallAtEnd) {
                var cGapStart = mTan0 - wallCoord;
                if (cGapStart <= directBridgeGap && mTan0 > wallCoord - mPen && mTan1 > wallCoord + 1.5) {
                    var cTargetStart = Math.max(wC0 + crossSafe, wallCoord - mPen);
                    if (cTargetStart < mTan0 - 0.25) {
                        var csSurf = cloneSurface(xJ);
                        if (mHoriz) { csSurf.x = cTargetStart; csSurf.width = mTan1 - cTargetStart; }
                        else { csSurf.y = cTargetStart; csSurf.height = mTan1 - cTargetStart; }
                    }
                }
            } else {
                var cGapEnd = wallCoord - mTan1;
                if (cGapEnd <= directBridgeGap && mTan1 < wallCoord + mPen && mTan0 < wallCoord - 1.5) {
                    var cTargetEnd = Math.min(wC1 - crossSafe, wallCoord + mPen);
                    if (cTargetEnd > mTan1 + 0.25) {
                        var ceSurf = cloneSurface(xJ);
                        if (mHoriz) ceSurf.width = cTargetEnd - mTan0;
                        else ceSurf.height = cTargetEnd - mTan0;
                    }
                }
            }
        }
    }

    return out;
}

// Corner ownership is OR: either enabled zero-width adjoining Edge owns one arc.
// This changes only the workspace-facing quarter curve, never the outer boundary.
function physicalContactMask(insets,choices) {
    return ["top","right","bottom","left"].map(function(edge) {
        return choices?.[edge]===true && insets?.[edge]===0;
    });
}
function zeroCornerMask(insets,choices) {
    var on=function(edge) {return choices?.[edge]===true && insets[edge]===0;};
    return [on("top")||on("left"),on("top")||on("right"),
        on("bottom")||on("right"),on("bottom")||on("left")];
}

// Compute connected fade surface bounds and per-corner radii for attached
// Screen Edge fade surfaces (both tier-0 and inward-stacked Pyramid tiers) so
// Power Saver pure-fade popups stay flush-connected to the Screen Edge and to
// one another with zero gaps, zero pinched notches, and zero double-alpha seams.
function connectedFadeSurface(baseRect, edge, stackedInward, joinedEdges, peers, baseRadius, seamOverlap, connectionInsets, outputWidth, outputHeight, edgeExtendMargin, perimeterRadius, contactEdges) {
    var r = Math.max(0, Number(baseRadius) || 0);
    if (!baseRect || !(baseRect.width > 0) || !(baseRect.height > 0)) {
        return {
            rect: { x: 0, y: 0, width: 0, height: 0 },
            radii: { topLeft: r, topRight: r, bottomLeft: r, bottomRight: r }
        };
    }
    var h = horizontal(edge);
    var rev = edge === "bottom" || edge === "right";
    var overlap = Math.max(0, Number(seamOverlap) || 0);
    var conn = connectionInsets || { left: 0, top: 0, right: 0, bottom: 0 };
    var outW = Math.max(0, Number(outputWidth) || 0);
    var outH = Math.max(0, Number(outputHeight) || 0);
    var extendMargin = Math.max(0, Number(edgeExtendMargin) || 0);
    var joined = Array.isArray(joinedEdges) ? joinedEdges : [];

    var x0 = Number(baseRect.x) || 0;
    var y0 = Number(baseRect.y) || 0;
    var x1 = x0 + (Number(baseRect.width) || 0);
    var y1 = y0 + (Number(baseRect.height) || 0);

    var startEdge = h ? "left" : "top";
    var endEdge = h ? "right" : "bottom";
    var outerStart = r;
    var outerEnd = r;
    var innerStart = r;
    var innerEnd = r;

    if (!stackedInward) {
        outerStart = 0;
        outerEnd = 0;
    }
    if (joined.indexOf(startEdge) >= 0) {
        outerStart = 0;
        innerStart = 0;
    }
    if (joined.indexOf(endEdge) >= 0) {
        outerEnd = 0;
        innerEnd = 0;
    }

    var myT0 = h ? x0 : y0;
    var myT1 = h ? x1 : y1;
    var myOuter = edge === "top" ? y0 : edge === "bottom" ? y1 : edge === "left" ? x0 : x1;
    var myInner = edge === "top" ? y1 : edge === "bottom" ? y0 : edge === "left" ? x1 : x0;
    var myCMin = Math.min(myOuter, myInner);
    var myCMax = Math.max(myOuter, myInner);
    var rawList = Array.isArray(peers) ? peers : [];
    var list = [];
    for (var ri = 0; ri < rawList.length; ri++) {
        var rp = rawList[ri];
        if (!rp || !(rp.width > 0) || !(rp.height > 0)) continue;
        if (rp.closing === true) {
            var rpT0 = h ? rp.x : rp.y;
            var rpT1 = h ? (rp.x + rp.width) : (rp.y + rp.height);
            var rpC0 = h ? rp.y : rp.x;
            var rpC1 = h ? (rp.y + rp.height) : (rp.x + rp.width);
            var cOv = Math.min(myCMax, rpC1) - Math.max(myCMin, rpC0);
            var tOv = Math.min(myT1, rpT1) - Math.max(myT0, rpT0);
            // Ignore a fading-out ghost peer that overlaps the exact same slot a live survivor moved into.
            if (cOv > 4 && tOv > 4)
                continue;
        }
        list.push(rp);
    }

    var startInset = Math.max(0, Number(conn[startEdge] || 0));
    var endInset = Math.max(0, Number(conn[endEdge] || 0));
    var axisLen = h ? outW : outH;
    var endBound = axisLen - endInset;
    var snappedStart = startInset > 0 ? Math.max(0, startInset - overlap) : 0;
    var snappedEnd = endInset > 0 ? Math.min(axisLen, endBound + overlap) : axisLen;

    // Detect whether any peer in our connected vertical/horizontal stack chain touches start/end Screen Edge
    // (propagating both downward from tier-0 and upward from a corner-joined stacked child).
    var chainTouchesStart = joined.indexOf(startEdge) >= 0 || (axisLen > 0 && myT0 <= startInset + 1.5);
    var chainTouchesEnd = joined.indexOf(endEdge) >= 0 || (axisLen > 0 && myT1 >= endBound - 1.5);
    if (extendMargin > 0 && axisLen > 0 && list.length > 0 && (!chainTouchesStart || !chainTouchesEnd)) {
        var visited = {};
        var queue = [{ t0: myT0, t1: myT1, cMin: myCMin, cMax: myCMax }];
        while (queue.length > 0 && (!chainTouchesStart || !chainTouchesEnd)) {
            var cur = queue.shift();
            for (var ci = 0; ci < list.length; ci++) {
                if (visited[ci]) continue;
                var cp = list[ci];
                var cpT0 = h ? cp.x : cp.y;
                var cpT1 = h ? (cp.x + cp.width) : (cp.y + cp.height);
                if (Math.min(cur.t1, cpT1) - Math.max(cur.t0, cpT0) <= 4) continue;
                var cpC0 = h ? cp.y : cp.x;
                var cpC1 = h ? (cp.y + cp.height) : (cp.x + cp.width);
                var adjacentAbove = Math.abs(cur.cMin - cpC1) <= 36;
                var adjacentBelow = Math.abs(cpC0 - cur.cMax) <= 36;
                if (!adjacentAbove && !adjacentBelow) continue;
                visited[ci] = true;
                if (cpT0 <= startInset + 1.5) chainTouchesStart = true;
                if (cpT1 >= endBound - 1.5) chainTouchesEnd = true;
                queue.push({ t0: cpT0, t1: cpT1, cMin: cpC0, cMax: cpC1 });
            }
        }
    }

    function _effPeerT0(rawT0) {
        return (extendMargin > 0 && axisLen > 0 && chainTouchesStart && rawT0 - startInset <= extendMargin)
            ? Math.min(rawT0, snappedStart) : rawT0;
    }
    function _effPeerT1(rawT1) {
        return (extendMargin > 0 && axisLen > 0 && chainTouchesEnd && endBound - rawT1 <= extendMargin)
            ? Math.max(rawT1, snappedEnd) : rawT1;
    }

    // Apply inherited flush Screen Edge alignment across the entire connected stack (tier-0 and stacked tiers).
    if (extendMargin > 0 && axisLen > 0) {
        if (chainTouchesStart && myT0 - startInset <= extendMargin) {
            if (h) x0 = Math.min(x0, snappedStart);
            else y0 = Math.min(y0, snappedStart);
            myT0 = h ? x0 : y0;
            outerStart = 0;
            innerStart = 0;
        }
        if (chainTouchesEnd && endBound - myT1 <= extendMargin) {
            if (h) x1 = Math.max(x1, snappedEnd);
            else y1 = Math.max(y1, snappedEnd);
            myT1 = h ? x1 : y1;
            outerEnd = 0;
            innerEnd = 0;
        }
    }

    // Pass A: Snap stacked inward surface flush against upper-tier supporting peer(s).
    if (stackedInward && list.length > 0) {
        var upperCandidates = [];
        for (var i = 0; i < list.length; i++) {
            var p = list[i];
            var pT0 = _effPeerT0(h ? p.x : p.y);
            var pT1 = _effPeerT1(h ? (p.x + p.width) : (p.y + p.height));
            var tOverlap = Math.min(myT1, pT1) - Math.max(myT0, pT0);
            if (tOverlap <= 4) continue;
            var pInner = edge === "top" ? (p.y + p.height)
                : edge === "bottom" ? p.y
                : edge === "left" ? (p.x + p.width)
                : p.x;
            var dist = rev ? (pInner - myOuter) : (myOuter - pInner);
            if (dist >= -36 && dist <= 36) {
                upperCandidates.push({
                    pT0: pT0,
                    pT1: pT1,
                    pInner: pInner,
                    absDist: Math.abs(dist),
                    tOverlap: tOverlap
                });
            }
        }
        if (upperCandidates.length > 0) {
            upperCandidates.sort(function(a, b) {
                return (a.absDist - b.absDist) || (b.tOverlap - a.tOverlap);
            });
            var best = upperCandidates[0];
            var seam = best.pInner;
            if (edge === "top") y0 = Math.min(y1 - 1, seam - overlap);
            else if (edge === "bottom") y1 = Math.max(y0 + 1, seam + overlap);
            else if (edge === "left") x0 = Math.min(x1 - 1, seam - overlap);
            else x1 = Math.max(x0 + 1, seam + overlap);
            myOuter = edge === "top" ? y0 : edge === "bottom" ? y1 : edge === "left" ? x0 : x1;
            myCMin = Math.min(myOuter, myInner);
            myCMax = Math.max(myOuter, myInner);

            var supT0 = Infinity;
            var supT1 = -Infinity;
            for (var u = 0; u < upperCandidates.length; u++) {
                var cand = upperCandidates[u];
                if (Math.abs(cand.pInner - seam) <= 2.5) {
                    if (cand.pT0 < supT0) supT0 = cand.pT0;
                    if (cand.pT1 > supT1) supT1 = cand.pT1;
                }
            }
            if (supT0 <= myT0 + 1.5) outerStart = 0;
            else outerStart = Math.min(outerStart, Math.max(0, supT0 - myT0));
            if (supT1 >= myT1 - 1.5) outerEnd = 0;
            else outerEnd = Math.min(outerEnd, Math.max(0, myT1 - supT1));
        }
    }

    // Pass B: Clamp inner corners where lower-tier peer(s) connect directly beneath us.
    for (var j = 0; j < list.length; j++) {
        var c = list[j];
        var cT0 = _effPeerT0(h ? c.x : c.y);
        var cT1 = _effPeerT1(h ? (c.x + c.width) : (c.y + c.height));
        if (Math.min(myT1, cT1) - Math.max(myT0, cT0) <= 4) continue;
        var cOuter = edge === "top" ? c.y
            : edge === "bottom" ? (c.y + c.height)
            : edge === "left" ? c.x
            : (c.x + c.width);
        var cDist = rev ? (myInner - cOuter) : (cOuter - myInner);
        if (cDist >= -36 && cDist <= 36) {
            if (cT0 <= myT0 + 1.5) innerStart = 0;
            else innerStart = Math.min(innerStart, Math.max(0, cT0 - myT0));
            if (cT1 >= myT1 - 1.5) innerEnd = 0;
            else innerEnd = Math.min(innerEnd, Math.max(0, myT1 - cT1));
        }
    }

    // Pass C: Flatten & snap co-tier side-by-side peers on the same edge across small backed/tangent gaps.
    var coTierSnapLimit = stackedInward ? Math.max(12, Math.min(26, extendMargin || 24)) : 12;
    var coTierOuterTol = stackedInward ? 24 : 1.5;
    for (var k = 0; k < list.length; k++) {
        var s = list[k];
        var sOuter = edge === "top" ? s.y : edge === "bottom" ? (s.y + s.height) : edge === "left" ? s.x : (s.x + s.width);
        var sInner = edge === "top" ? (s.y + s.height) : edge === "bottom" ? s.y : edge === "left" ? (s.x + s.width) : s.x;
        var sCMin = Math.min(sOuter, sInner);
        var sCMax = Math.max(sOuter, sInner);
        if (Math.min(myCMax, sCMax) - Math.max(myCMin, sCMin) <= 4) continue;
        var sT0 = _effPeerT0(h ? s.x : s.y);
        var sT1 = _effPeerT1(h ? (s.x + s.width) : (s.y + s.height));
        var innerStep = rev ? (sInner - myInner) : (myInner - sInner);
        var outerFlush = rev ? sOuter >= myOuter - coTierOuterTol : sOuter <= myOuter + coTierOuterTol;
        if (myT0 >= sT1 - 4 && myT0 - sT1 <= coTierSnapLimit) {
            if (outerFlush)
                outerStart = 0;
            if (innerStep <= 1.5) {
                var snapStart = Math.min(myT0, sT1 - overlap);
                if (h) { x0 = Math.min(x1 - 1, snapStart); myT0 = x0; }
                else { y0 = Math.min(y1 - 1, snapStart); myT0 = y0; }
                innerStart = 0;
            } else {
                innerStart = Math.min(innerStart, innerStep);
            }
        }
        if (sT0 >= myT1 - 4 && sT0 - myT1 <= coTierSnapLimit) {
            if (outerFlush)
                outerEnd = 0;
            if (innerStep < -1.5) {
                var snapEnd = Math.max(myT1, sT0 + overlap);
                if (h) { x1 = Math.max(x0 + 1, snapEnd); myT1 = x1; }
                else { y1 = Math.max(y0 + 1, snapEnd); myT1 = y1; }
                innerEnd = 0;
            } else if (Math.abs(innerStep) <= 1.5) {
                innerEnd = 0;
            } else {
                innerEnd = Math.min(innerEnd, innerStep);
            }
        }
    }

    var radii = edge === "top"
        ? { topLeft: outerStart, topRight: outerEnd, bottomLeft: innerStart, bottomRight: innerEnd }
        : edge === "bottom"
            ? { topLeft: innerStart, topRight: innerEnd, bottomLeft: outerStart, bottomRight: outerEnd }
            : edge === "left"
                ? { topLeft: outerStart, topRight: innerStart, bottomLeft: outerEnd, bottomRight: innerEnd }
                : { topLeft: innerStart, topRight: outerStart, bottomLeft: innerEnd, bottomRight: outerEnd };
    var w = Math.max(0, x1 - x0);
    var ht = Math.max(0, y1 - y0);
    // In translucent mode (seamOverlap === 0), match the Screen Edge perimeter's
    // interior corner radius where a corner coincides with an AbyssField concave
    // corner fillet (either two non-zero Screen Edges, or one non-zero edge meeting
    // an adjacent 0px edge with roundZeroCorners enabled) so AbyssField's fillet
    // never double-blends underneath.
    var perimR = overlap <= 0 ? Math.max(0, Number(perimeterRadius) || 0) : 0;
    if (perimR > 0 && w > 0 && ht > 0 && outW > 0 && outH > 0) {
        var cLeft = Math.max(0, Number(conn.left || 0));
        var cTop = Math.max(0, Number(conn.top || 0));
        var cRight = Math.max(0, Number(conn.right || 0));
        var cBottom = Math.max(0, Number(conn.bottom || 0));
        var ct = Array.isArray(contactEdges) ? contactEdges : [false, false, false, false];
        var ctTop = Boolean(ct[0]);
        var ctRight = Boolean(ct[1]);
        var ctBottom = Boolean(ct[2]);
        var ctLeft = Boolean(ct[3]);
        var hasTopLeftFillet = (cLeft > 0.001 && cTop > 0.001)
            || (cLeft > 0.001 && cTop <= 0.001 && ctTop)
            || (cTop > 0.001 && cLeft <= 0.001 && ctLeft);
        var hasTopRightFillet = (cRight > 0.001 && cTop > 0.001)
            || (cRight > 0.001 && cTop <= 0.001 && ctTop)
            || (cTop > 0.001 && cRight <= 0.001 && ctRight);
        var hasBottomLeftFillet = (cLeft > 0.001 && cBottom > 0.001)
            || (cLeft > 0.001 && cBottom <= 0.001 && ctBottom)
            || (cBottom > 0.001 && cLeft <= 0.001 && ctLeft);
        var hasBottomRightFillet = (cRight > 0.001 && cBottom > 0.001)
            || (cRight > 0.001 && cBottom <= 0.001 && ctBottom)
            || (cBottom > 0.001 && cRight <= 0.001 && ctRight);
        var maxCornerR = Math.min(perimR, w * 0.5, ht * 0.5,
            Math.max(0, (outW - cLeft - cRight) * 0.5),
            Math.max(0, (outH - cTop - cBottom) * 0.5));
        if (maxCornerR > 0) {
            if (hasTopLeftFillet && Math.abs(x0 - cLeft) <= 1.5 && Math.abs(y0 - cTop) <= 1.5 && radii.topLeft === 0)
                radii.topLeft = maxCornerR;
            if (hasTopRightFillet && Math.abs(x1 - (outW - cRight)) <= 1.5 && Math.abs(y0 - cTop) <= 1.5 && radii.topRight === 0)
                radii.topRight = maxCornerR;
            if (hasBottomLeftFillet && Math.abs(x0 - cLeft) <= 1.5 && Math.abs(y1 - (outH - cBottom)) <= 1.5 && radii.bottomLeft === 0)
                radii.bottomLeft = maxCornerR;
            if (hasBottomRightFillet && Math.abs(x1 - (outW - cRight)) <= 1.5 && Math.abs(y1 - (outH - cBottom)) <= 1.5 && radii.bottomRight === 0)
                radii.bottomRight = maxCornerR;
        }
    }
    return {
        rect: { x: x0, y: y0, width: w, height: ht },
        radii: radii
    };
}
