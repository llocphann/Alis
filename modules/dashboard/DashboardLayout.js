// Project requested cards into the finite Dashboard body, once per saved
// layout/viewport change. Pointer previews never re-pack neighbours.
var DEFAULT_WIDGET_IDS = [
    "welcome", "clock", "system", "github", "notifications",
    "todo", "media", "weather", "calendar", "notes"
];
var DEFAULT_WIDGET_GEOMETRY = {
    welcome:       { x: 0.00, y: 0.00, w: 0.295, h: 0.17, visible: true },
    clock:         { x: 0.00, y: 0.19, w: 0.295, h: 0.13, visible: true },
    system:        { x: 0.00, y: 0.34, w: 0.295, h: 0.16, visible: true },
    github:        { x: 0.00, y: 0.52, w: 0.295, h: 0.11, visible: true },
    notifications: { x: 0.31, y: 0.00, w: 0.345, h: 0.24, visible: true },
    todo:          { x: 0.31, y: 0.26, w: 0.345, h: 0.37, visible: true },
    media:         { x: 0.67, y: 0.00, w: 0.33,  h: 0.63, visible: true },
    weather:       { x: 0.67, y: 0.65, w: 0.33,  h: 0.35, visible: true },
    calendar:      { x: 0.00, y: 0.65, w: 0.655, h: 0.35, visible: true },
    notes:         { x: 0.67, y: 0.77, w: 0.33,  h: 0.23, visible: false }
};
var RETIRED_WIDGET_IDS = { agenda: true };

function collisionGap(gridSize) {
    var g = Math.max(8, Number(gridSize) || 24);
    return Math.max(8, Math.min(16, Math.round(g / 3)));
}

function minimumSize(viewportWidth, viewportHeight) {
    return {
        width: Math.max(1, Math.min(Math.max(1, Number(viewportWidth) || 1), 36)),
        height: Math.max(1, Math.min(Math.max(1, Number(viewportHeight) || 1), 32))
    };
}

function resolveCanvasEntries(storedWidgets, isCustomTab, allIds, defaultGeometry) {
    var ids = (allIds && typeof allIds.length === "number") ? allIds : DEFAULT_WIDGET_IDS;
    var defaults = defaultGeometry || DEFAULT_WIDGET_GEOMETRY;
    var storedById = {};
    var len = (storedWidgets && typeof storedWidgets !== "string" && typeof storedWidgets.length === "number")
        ? storedWidgets.length : 0;
    for (var i = 0; i < len; ++i) {
        var entry = storedWidgets[i];
        var eid = String((entry && entry.id) || "").trim();
        if (eid.length > 0 && !RETIRED_WIDGET_IDS[eid] && storedById[eid] === undefined)
            storedById[eid] = entry;
    }
    var entries = [];
    for (var j = 0; j < ids.length; ++j) {
        var id = String(ids[j] || "").trim();
        if (id.length === 0 || RETIRED_WIDGET_IDS[id])
            continue;
        var defG = defaults[id] || { x: 0.10, y: 0.10, w: 0.30, h: 0.24, visible: false };
        var s = storedById[id];
        entries.push({
            id: id,
            x: Number(s && s.x !== undefined ? s.x : defG.x),
            y: Number(s && s.y !== undefined ? s.y : defG.y),
            w: Number(s && s.w !== undefined ? s.w : defG.w),
            h: Number(s && s.h !== undefined ? s.h : defG.h),
            visible: s ? (s.visible !== false) : (!isCustomTab && defG.visible !== false)
        });
    }
    return entries;
}

function resolveCanvasLayout(storedWidgets, viewportWidth, viewportHeight, gridSize, options) {
    var opts = options || {};
    var width = Math.max(1, Number(viewportWidth) || 1);
    var height = Math.max(1, Number(viewportHeight) || 1);
    var entries = resolveCanvasEntries(
        storedWidgets,
        opts.isCustomTab === true,
        opts.allIds || DEFAULT_WIDGET_IDS,
        opts.defaultGeometry || DEFAULT_WIDGET_GEOMETRY
    );
    var min = minimumSize(width, height);
    var minimums = {};
    for (var i = 0; i < entries.length; ++i)
        minimums[entries[i].id] = min;
    var gap = opts.gap !== undefined ? Number(opts.gap) : collisionGap(gridSize);
    var ref = {
        width: Number(opts.referenceWidth) || 0,
        height: Number(opts.referenceHeight) || 0
    };
    return project(entries, width, height, minimums, gap, ref);
}

function bounded(value, fallback, low, high) {
    return Number.isFinite(Number(value)) ? Math.max(low,Math.min(high,Number(value))) : fallback;
}
function overlaps(a,b,gap) {
    return a.x < b.x+b.width+gap-.001 && b.x < a.x+a.width+gap-.001
        && a.y < b.y+b.height+gap-.001 && b.y < a.y+a.height+gap-.001;
}
function freeRect(desired, minimum, width, height, obstacles, gap, shrink, plainSnapshot) {
    if (minimum.width > width || minimum.height > height) return null;
    var widths=shrink ? [desired.width,minimum.width] : [desired.width];
    var heights=shrink ? [desired.height,minimum.height] : [desired.height];
    var best=null, score=Infinity;
    var fastObstacles=plainSnapshot === true && typeof gap === "number";
    if (fastObstacles) {
        for (var oi=0;oi<obstacles.length;oi++) {
            var obstacle=obstacles[oi];
            if (!obstacle || typeof obstacle.x !== "number"
                    || typeof obstacle.y !== "number"
                    || typeof obstacle.width !== "number"
                    || typeof obstacle.height !== "number") {
                fastObstacles=false;
                break;
            }
        }
    }
    widths.forEach(function(w) { heights.forEach(function(h) {
        var xs=[desired.x,0,width-w], ys=[desired.y,0,height-h];
        obstacles.forEach(function(other) {
            xs.push(other.x-w-gap,other.x+other.width+gap);
            ys.push(other.y-h-gap,other.y+other.height+gap);
        });
        xs.forEach(function(x) {
            var xMatches=null;
            var fastX=fastObstacles && typeof w === "number"
                && typeof h === "number" && typeof x === "number";
            ys.forEach(function(y) {
                var r={x:x,y:y,width:w,height:h};
                if(x<0 || y<0 || x+w>width+.001 || y+h>height+.001) return;
                var blocked=false;
                if (fastX && typeof y === "number") {
                    if (xMatches === null) {
                        xMatches=[];
                        for (var xi=0;xi<obstacles.length;xi++) {
                            var xOther=obstacles[xi];
                            if (r.x < xOther.x+xOther.width+gap-.001
                                    && xOther.x < r.x+r.width+gap-.001)
                                xMatches.push(xi);
                        }
                    }
                    for (var yi=0;yi<xMatches.length;yi++) {
                        var yOther=obstacles[xMatches[yi]];
                        if (r.y < yOther.y+yOther.height+gap-.001
                                && yOther.y < r.y+r.height+gap-.001) {
                            blocked=true;
                            break;
                        }
                    }
                } else {
                    blocked=obstacles.some(function(other) { return overlaps(r,other,gap); });
                }
                if(blocked) return;
                // Prefer retaining size, then the nearest safe location.
                var cost=Math.pow(x-desired.x,2)+Math.pow(y-desired.y,2)
                    +4*(Math.pow(w-desired.width,2)+Math.pow(h-desired.height,2));
                if(cost<score) { best=r;score=cost; }
            });
        });
    }); });
    return best;
}
function fitAvailableSlot(desired, minimum, width, height, obstacles, gap) {
    if (minimum.width > width || minimum.height > height) return null;
    var g = typeof gap === "number" && Number.isFinite(gap) ? Math.max(0, gap) : 0;
    var xs = [desired.x, 0], ys = [desired.y, 0];
    obstacles.forEach(function(other) {
        xs.push(other.x + other.width + g);
        ys.push(other.y + other.height + g);
    });
    function uniq(arr) {
        var out = [], seen = {};
        for (var i = 0; i < arr.length; i++) {
            var v = Math.round(arr[i] * 1000) / 1000;
            if (!seen[v]) { seen[v] = true; out.push(arr[i]); }
        }
        return out;
    }
    xs = uniq(xs);
    ys = uniq(ys);
    var best = null, score = Infinity;
    for (var xi = 0; xi < xs.length; xi++) {
        var x = xs[xi];
        if (x < 0 || x + minimum.width > width + .001) continue;
        var ws = [desired.width, width - x];
        for (var oi = 0; oi < obstacles.length; oi++) {
            var availW = obstacles[oi].x - g - x;
            if (availW >= minimum.width - .001) ws.push(availW);
        }
        ws = uniq(ws);
        for (var yi = 0; yi < ys.length; yi++) {
            var y = ys[yi];
            if (y < 0 || y + minimum.height > height + .001) continue;
            var hs = [desired.height, height - y];
            for (var oj = 0; oj < obstacles.length; oj++) {
                var availH = obstacles[oj].y - g - y;
                if (availH >= minimum.height - .001) hs.push(availH);
            }
            hs = uniq(hs);
            for (var wi = 0; wi < ws.length; wi++) {
                var w = Math.min(desired.width, Math.max(minimum.width, Math.min(width - x, ws[wi])));
                if (w < minimum.width - .001 || x + w > width + .001) continue;
                for (var hi = 0; hi < hs.length; hi++) {
                    var h = Math.min(desired.height, Math.max(minimum.height, Math.min(height - y, hs[hi])));
                    if (h < minimum.height - .001 || y + h > height + .001) continue;
                    var r = { x: x, y: y, width: w, height: h };
                    if (obstacles.some(function(other) { return overlaps(r, other, g); })) continue;
                    var cost = Math.pow(x - desired.x, 2) + Math.pow(y - desired.y, 2)
                        + 4 * (Math.pow(w - desired.width, 2) + Math.pow(h - desired.height, 2));
                    if (cost < score) { best = r; score = cost; }
                }
            }
        }
    }
    return best;
}
function project(entries, viewportWidth, viewportHeight, minimums, gap, reference) {
    // The live viewport bounds the layout; never write projections back into
    // the user's saved percentages. Reuse the saved positions before trying
    // a grid, letting modules shrink together when space is constrained.
    var width=Math.max(1,viewportWidth), height=Math.max(1,viewportHeight);
    var shown=entries.filter(function(e) {return e.visible !== false;});
    function pack(factor) {
        var rects={},obstacles=[],overflow=[];
        shown.forEach(function(entry) {
            var min=minimums[entry.id] || {width:200,height:80};
            var w=Math.min(width,Math.max(min.width,
                bounded(entry.w,.3,.001,1)*width*factor));
            var h=Math.min(height,Math.max(min.height,
                bounded(entry.h,.2,.001,1)*height*factor));
            var desired={x:Math.min(width-w,bounded(entry.x,0,0,1)*width),
                y:Math.min(height-h,bounded(entry.y,0,0,1)*height),
                width:w,height:h};
            var best=freeRect(desired,min,width,height,obstacles,gap,false,true);
            if(!best || Math.abs(best.x-desired.x)>1 || Math.abs(best.y-desired.y)>1) {
                var slot=fitAvailableSlot(desired,min,width,height,obstacles,gap);
                if(slot) {
                    if(!best) {
                        best=slot;
                    } else {
                        var bestCost=Math.pow(best.x-desired.x,2)+Math.pow(best.y-desired.y,2)
                            +4*(Math.pow(best.width-desired.width,2)+Math.pow(best.height-desired.height,2));
                        var slotCost=Math.pow(slot.x-desired.x,2)+Math.pow(slot.y-desired.y,2)
                            +4*(Math.pow(slot.width-desired.width,2)+Math.pow(slot.height-desired.height,2));
                        if(slotCost<bestCost) best=slot;
                    }
                }
            }
            if(!best) best=freeRect(desired,min,width,height,obstacles,gap,true,true);
            if(!best){overflow.push(entry.id);return;}
            rects[entry.id]=best;obstacles.push(best);
        });
        return {width:width,height:height,rects:rects,overflow:overflow};
    }
    var projected=pack(1);
    if (!projected.overflow.length) return projected;
    if (shown.some(function(e) {
        var min=minimums[e.id];
        return min && (min.width > 36 || min.height > 32);
    })) return projected;
    // Proportional shrink preserves the location of all saved modules in most
    // cramped dashboards; it never changes Config.canvas.widgets.
    for (var factor of [.92,.82,.72,.62,.52,.42,.32]) {
        var candidate=pack(factor);
        if (!candidate.overflow.length) return candidate;
    }
    // Only the worst-case window/packing constraints trigger a full layout
    // fallback. Every active module remains visible and non-overlapping.
    return responsiveGrid(entries,width,height,minimums,gap);
}
function responsiveGrid(entries, width, height, minimums, gap) {
    var shown=entries.filter(function(entry) { return entry.visible !== false; });
    var n=shown.length, rects={}, best=null;
    if (!n) return {width:width,height:height,rects:rects,overflow:[]};
    var requestedGap=Math.max(0,Number(gap)||0);
    for (var cols=1;cols<=n;cols++) {
        var rows=Math.ceil(n/cols), gapX=Math.min(requestedGap,width/Math.max(2,cols*3));
        var gapY=Math.min(requestedGap,height/Math.max(2,rows*3));
        var cellW=(width-(cols-1)*gapX)/cols;
        var cellH=(height-(rows-1)*gapY)/rows;
        if (cellW <= 0 || cellH <= 0) continue;
        var allowsMin=shown.every(function(e) {
            var min=minimums[e.id] || {width:1,height:1};
            return cellW+0.001 >= Math.min(width,Math.max(1,min.width))
                && cellH+0.001 >= Math.min(height,Math.max(1,min.height));
        });
        if (!allowsMin) continue;
        var ratio=cellW/cellH;
        // Prefer useful card aspect ratios without bias toward columns based
        // on widget identities. Responsive packing is deterministic.
        var score=Math.abs(Math.log(ratio/1.45)) + Math.abs(cols-rows)*0.025;
        if (!best || score<best.score) best={cols:cols,rows:rows,
            width:cellW,height:cellH,gapX:gapX,gapY:gapY,score:score};
    }
    if (!best) {
        // Extremely small windows still show the available modules; at this
        // point the safety hit-target can only be relaxed visually.
        var cols=Math.max(1,Math.min(n,Math.round(Math.sqrt(n*width/Math.max(1,height)))));
        var rows=Math.ceil(n/cols), gapX=Math.min(requestedGap,width/Math.max(2,cols*3));
        var gapY=Math.min(requestedGap,height/Math.max(2,rows*3));
        best={cols:cols,rows:rows,
            width:Math.max(1,(width-(cols-1)*gapX)/cols),
            height:Math.max(1,(height-(rows-1)*gapY)/rows),
            gapX:gapX,gapY:gapY};
    }
    // Keep approximate reading order rather than arbitrarily rearranging
    // cards by service type. All sorting happens only in the fallback view.
    shown=shown.slice().sort(function(a,b) {
        var ay=bounded(a.y,0,0,1),by=bounded(b.y,0,0,1);
        return Math.abs(ay-by) > .06 ? ay-by
            : bounded(a.x,0,0,1)-bounded(b.x,0,0,1);
    });
    shown.forEach(function(entry,i) {
        var col=i%best.cols, row=Math.floor(i/best.cols);
        rects[entry.id]={x:col*(best.width+best.gapX),
            y:row*(best.height+best.gapY),
            width:best.width,height:best.height};
    });
    return {width:width,height:height,rects:rects,overflow:[]};
}
