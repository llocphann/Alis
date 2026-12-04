// Persist normalized positions; derive pixel geometry independently per output.
var catalog = ["distroIcon","activeWindow","resources","media","cava",
    "workspaces","clock","utilButtons","battery","tray",
    "timer","shellUpdate","weather","taskbar","notesTimers","notificationActivity"];
var labels = {distroIcon:"Launcher",activeWindow:"Active window",
    resources:"System resources",media:"Media",cava:"Cava Equalizer",workspaces:"Workspaces",clock:"Clock",
    utilButtons:"Quick actions",battery:"Battery",tray:"System tray",
    timer:"Timer",shellUpdate:"Updates",weather:"Weather",taskbar:"Taskbar",
    notesTimers:"QuickNotes & Timers",notificationActivity:"Notifications & Activities"};
function isUnifiedKind(kind) { return kind === "notesTimers" || kind === "notificationActivity"; }
function unifiedLauncherMode(options,kind) {
    // Legacy one-switch profiles keep their chosen mode until the user
    // explicitly changes either feature in Settings.
    var value=kind==="notesTimers" ? options?.notesTimersMode
        : kind==="notificationActivity" ? options?.notificationActivityMode
        : options?.launcherMode;
    if(value!=="module" && value!=="edgebar") {
        // Old Settings "Hide icon" was saved separately from the mode.
        // Migrate that intent into a real legacy Edgebar source only when
        // the user has not selected an explicit per-feature presentation.
        value=isUnifiedKind(kind) && iconVisibilityPreference(options,kind)===false
            ? "edgebar" : options?.launcherMode;
    }
    return value==="edgebar" ? "edgebar" : "module";
}
// Edgebar is a separate ScreenCorners layer. The chosen mode must gate
// that layer even while the Abyss Bar is auto-hidden, transitioning, closed,
// not mounted on this output, or temporarily lacking an enabled launcher.
// Checking barOpen/available placements caused both popup hosts to coexist.
// The classic ii Bar has no Abyss unified module and must retain its corners.
function moduleOwnsCornerHover(options,panelFamily,kind) {
    return panelFamily==="abyss" && isUnifiedKind(kind)
        && unifiedLauncherMode(options,kind)==="module";
}
// The settings mode is the only hover switch for an Abyss launcher.
// Legacy quickNotes.enable, notificationCenter.enable/hoverEnable and old
// per-monitor eligibility may have been disabled before the Panels Quick
// Notes controls were removed. They must not strand Edgebar mode with no
// input window. The classic ii and Waffle behavior remains unchanged.
function edgebarOwnsCornerHover(options,panelFamily,kind) {
    return panelFamily==="abyss" && isUnifiedKind(kind)
        && unifiedLauncherMode(options,kind)==="edgebar";
}
// Mode selects popup *ownership* without rewriting placement or icon state.
function livePlacements(placements, options, editing) {
    var all=normalize(placements,"top");
    return editing ? all : all.filter(function(p) {
        return !isUnifiedKind(p.kind) || unifiedLauncherMode(options,p.kind)==="module";
    });
}
// Legacy corner launchers stay available until an enabled replacement is
// actually installed on this output. No mutation or destructive migration.
function hasEnabledModule(options,outputName,kind) {
    return resolve(options,outputName,[]).some(function(p) {
        return p.enabled && p.kind === kind;
    });
}
function label(kind) { return labels[kind] || kind; }
function bounded(value, fallback, low, high) {
    var number = Number(value);
    return Number.isFinite(number) ? Math.max(low,Math.min(high,number)) : fallback;
}
function extent(kind, vertical) {
    var sizes = {utilButtons:36,distroIcon:88,
        activeWindow:178,resources:178,media:166,cava:120,workspaces:192,clock:104,battery:72,
        tray:72,timer:68,shellUpdate:86,weather:80,taskbar:40,
        notesTimers:36,notificationActivity:36};
    // A side Edge rotates this same full design, so its along-axis extent
    // remains the horizontal width. It never chooses a compact substitute.
    return sizes[kind] || 48;
}
function defaultRotationForEdge(edge) {
    return edge === "left" ? 270 : edge === "right" ? 90 : 0;
}
function hasExplicitRotation(value) {
    return value !== undefined && value !== null && value !== "" && Number.isFinite(Number(value));
}
function normalizeRotation(value, fallbackEdge) {
    if (!hasExplicitRotation(value)) return defaultRotationForEdge(fallbackEdge);
    return ((Math.round(Number(value) / 90) * 90) % 360 + 360) % 360;
}
function effectiveRotation(placement) {
    return normalizeRotation(placement?.rotation, placement?.edge);
}
function nextRotation(rotation) {
    return (normalizeRotation(rotation, "top") + 90) % 360;
}
function canRotateModule(kind) {
    return catalog.indexOf(String(kind)) >= 0;
}
function isVerticalRotation(rotation) {
    var r = normalizeRotation(rotation, "top");
    return r === 90 || r === 270;
}
function isParallelToEdge(edge, rotation) {
    var horizontal = edge === "top" || edge === "bottom";
    var verticalRot = isVerticalRotation(normalizeRotation(rotation, edge));
    return horizontal ? !verticalRot : verticalRot;
}
function isCornerPosition(pos, alignment) {
    var p = Number(pos);
    return alignment === "start" || alignment === "end"
        || (Number.isFinite(p) && (p <= 0.095 || p >= 0.905));
}
function resolveCornerEdge(edge, pos, rotation) {
    var p = bounded(pos, 0.5, 0, 1);
    var nearStart = p < 0.5;
    var corner = edge === "top" ? (nearStart ? "topLeft" : "topRight")
        : edge === "bottom" ? (nearStart ? "bottomLeft" : "bottomRight")
        : edge === "left" ? (nearStart ? "topLeft" : "bottomLeft")
        : (nearStart ? "topRight" : "bottomRight");
    var ce = cornerEdges(corner);
    var verticalRot = isVerticalRotation(normalizeRotation(rotation, edge));
    var nextEdge = verticalRot ? ce.vertical : ce.horizontal;
    if (nextEdge === edge) return { edge: edge, position: p, changed: false };
    var oldStart = (edge === "top" || edge === "bottom") ? ce.hStart : ce.vStart;
    var newStart = verticalRot ? ce.vStart : ce.hStart;
    var distFromTip = bounded(oldStart ? p : (1 - p), 0.04, 0, 0.095);
    return {
        edge: nextEdge,
        position: newStart ? distFromTip : (1 - distFromTip),
        startSide: newStart,
        changed: true
    };
}
function edgeHasExplicitThickness(options, edge) {
    var raw = options?.edgeThicknesses?.[edge];
    return raw !== undefined && raw !== null && raw !== "" && Number.isFinite(Number(raw)) && Number(raw) >= 0;
}
function cornerWrapEdgeFlags(placement, options) {
    var ce = cornerEdges(cornerWrapCorner(placement));
    var e1 = placement.edge;
    var e2 = (e1 === ce.horizontal) ? ce.vertical : ce.horizontal;
    var m1 = options?.edgeWidthAffectsModules?.[e1];
    var m2 = options?.edgeWidthAffectsModules?.[e2];
    var a1 = m1 === true || (m1 !== false && (edgeHasExplicitThickness(options, e1) || (edgeThickness(options, e1) > 0 && m2 !== false)));
    var a2 = m2 === true || (m2 !== false && m1 !== false && (edgeHasExplicitThickness(options, e2) || edgeThickness(options, e2) > 0));
    return { e1: e1, e2: e2, a1: a1, a2: a2 };
}
function cornerWrapInheritedWidth(placement, options, fallbackWidth) {
    var flags = cornerWrapEdgeFlags(placement, options);
    if (!flags.a1 && !flags.a2) return 16;
    if (flags.a1 && !flags.a2) return edgeThickness(options, flags.e1);
    if (flags.a2 && !flags.a1) return edgeThickness(options, flags.e2);
    var exp1 = edgeHasExplicitThickness(options, flags.e1);
    var exp2 = edgeHasExplicitThickness(options, flags.e2);
    if (exp1 && exp2) return (edgeThickness(options, flags.e1) + edgeThickness(options, flags.e2)) * 0.5;
    if (exp1) return edgeThickness(options, flags.e1);
    if (exp2) return edgeThickness(options, flags.e2);
    return edgeThickness(options, flags.e1);
}
function cornerWrapEdgeSize(placement, options) {
    var flags = cornerWrapEdgeFlags(placement, options);
    var s1 = edgeSize(options, flags.e1);
    var s2 = edgeSize(options, flags.e2);
    if (Math.abs(s1 - 1) > 0.001) return s1;
    if (Math.abs(s2 - 1) > 0.001) return s2;
    return s1;
}
function cornersAdjacent(cornerA, cornerB) {
    if (!cornerA || !cornerB || cornerA === cornerB) return false;
    var ea = cornerEdges(cornerA), eb = cornerEdges(cornerB);
    return ea.horizontal === eb.horizontal || ea.vertical === eb.vertical;
}
function cornerWrapGroupBaseScale(groupItems, options) {
    var nonCustom = (groupItems || []).filter(function(p) { return p && p.customSize !== true; });
    if (!nonCustom.length) return 1;
    var explicit = nonCustom.map(function(p) { return Number(p.cornerWrapGroupSize); })
        .filter(function(v) { return Number.isFinite(v) && v > 0; });
    if (explicit.length)
        return bounded(explicit.reduce(function(sum, v) { return sum + v; }, 0) / explicit.length, 1, .6, 1.8);
    return 1;
}
function cornerWrapGroupScale(groupItems, options) {
    var nonCustom = (groupItems || []).filter(function(p) { return p && p.customSize !== true; });
    var sharedEdgeSize = cornerWrapGroupBaseScale(groupItems, options);
    if (nonCustom.length <= 1) {
        var single = nonCustom[0] || groupItems[0];
        var fallbackW = Number(options?.edgeThickness) > 0 ? bounded(options?.edgeThickness, 16, 10, 40) : 16;
        var singleW = cornerWrapInheritedWidth(single, options, fallbackW);
        if (single?.detached === true && singleW <= 0) singleW = fallbackW;
        return sharedEdgeSize * (singleW / 16);
    }
    var seen = {}, groupEdges = [];
    nonCustom.forEach(function(p) {
        var ce = cornerEdges(cornerWrapCorner(p));
        [ce.horizontal, ce.vertical].forEach(function(edge) {
            if (!seen[edge]) {
                seen[edge] = true;
                groupEdges.push(edge);
            }
        });
    });
    var defaultW = Number(options?.edgeThickness) > 0
        ? bounded(options?.edgeThickness, 16, 10, 40) : 16;
    var affected = groupEdges.filter(function(edge) {
        return options?.edgeWidthAffectsModules?.[edge] !== false;
    });
    var sharedW = 16;
    if (affected.length) {
        var widths = affected.map(function(edge) { return edgeThickness(options, edge, defaultW); });
        var nonDefaultW = widths.filter(function(w) { return Math.abs(w - defaultW) > 0.001; });
        var sourceW = nonDefaultW.length ? nonDefaultW : widths;
        sharedW = sourceW.reduce(function(sum, w) { return sum + w; }, 0) / sourceW.length;
    }
    if (sharedW <= 0 && nonCustom.some(function(p) { return p.detached === true; }))
        sharedW = defaultW;
    return sharedEdgeSize * (sharedW / 16);
}
function resolveCornerWrapSizes(placements, options) {
    var result = {};
    var active = (placements || []).filter(function(p) {
        if (!p || !p.enabled || p.cornerWrap !== true || moduleSize(p, options) <= 0) return false;
        var measured = options?.extents?.[p.id];
        return options?.editing || !Number.isFinite(measured) || measured > 0;
    });
    var globalScale = bounded(options?.size, 1, .6, 1.8);
    var visited = {};
    for (var i = 0; i < active.length; i++) {
        if (visited[i]) continue;
        visited[i] = true;
        var queue = [i];
        var comp = [];
        while (queue.length) {
            var idx = queue.shift();
            var cur = active[idx];
            comp.push(cur);
            var curCorner = cornerWrapCorner(cur);
            for (var j = 0; j < active.length; j++) {
                if (!visited[j] && cornersAdjacent(curCorner, cornerWrapCorner(active[j]))) {
                    visited[j] = true;
                    queue.push(j);
                }
            }
        }
        var nonCustomCount = comp.filter(function(p) { return p.customSize !== true; }).length;
        var hasGroupSize = comp.some(function(p) {
            return p.customSize !== true && Number.isFinite(Number(p.cornerWrapGroupSize)) && Number(p.cornerWrapGroupSize) > 0;
        });
        var sharedScale = (nonCustomCount >= 2 || hasGroupSize) ? cornerWrapGroupScale(comp, options) * globalScale : NaN;
        comp.forEach(function(p) {
            result[p.id] = (p.customSize === true || !Number.isFinite(sharedScale))
                ? moduleSize(p, options)
                : sharedScale;
        });
    }
    return result;
}
function effectiveCornerWrapScale(placement, placements, options) {
    if (!placement) return 1;
    if (placement.customSize === true)
        return bounded(placement.size, 1, .6, 1.8);
    var globalScale = Math.max(0.01, bounded(options?.size, 1, .6, 1.8));
    var sizeMap = resolveCornerWrapSizes(placements && placements.length ? placements : [placement], options);
    var resolved = Number.isFinite(sizeMap[placement.id])
        ? sizeMap[placement.id]
        : moduleSize(placement, options);
    return bounded(Math.round((resolved / globalScale) * 100) / 100, 1, .6, 1.8);
}
function effectiveCornerWrapBaseScale(placement, placements, options) {
    if (!placement) return 1;
    if (placement.customSize === true)
        return bounded(placement.size, 1, .6, 1.8);
    var active = (placements && placements.length ? placements : [placement]).filter(function(p) {
        return p && p.enabled !== false && p.cornerWrap === true;
    });
    var startIdx = active.findIndex(function(p) { return p.id === placement.id; });
    if (startIdx < 0) {
        var soloVal = Number(placement.cornerWrapGroupSize);
        return (Number.isFinite(soloVal) && soloVal > 0)
            ? bounded(Math.round(soloVal * 100) / 100, 1, .6, 1.8)
            : 1;
    }
    var visited = {};
    visited[startIdx] = true;
    var queue = [startIdx], comp = [];
    while (queue.length) {
        var idx = queue.shift();
        var cur = active[idx];
        comp.push(cur);
        var curCorner = cornerWrapCorner(cur);
        for (var j = 0; j < active.length; j++) {
            if (!visited[j] && cornersAdjacent(curCorner, cornerWrapCorner(active[j]))) {
                visited[j] = true;
                queue.push(j);
            }
        }
    }
    return bounded(Math.round(cornerWrapGroupBaseScale(comp, options) * 100) / 100, 1, .6, 1.8);
}
function applyCornerWrapGroupSize(placements, targetIds, value) {
    var nextSize = bounded(Math.round(Number(value) * 100) / 100, 1, .6, 1.8);
    var list = placements || [];
    if (!targetIds || !targetIds.length) return list;
    var active = list.filter(function(p) {
        return p && p.enabled !== false && p.cornerWrap === true;
    });
    if (!active.length) return list;
    var selectedSet = {};
    targetIds.forEach(function(id) { selectedSet[id] = true; });
    var visited = {};
    var updateIds = {};
    for (var i = 0; i < active.length; i++) {
        if (visited[i]) continue;
        visited[i] = true;
        var queue = [i], comp = [];
        while (queue.length) {
            var idx = queue.shift();
            var cur = active[idx];
            comp.push(cur);
            var curCorner = cornerWrapCorner(cur);
            for (var j = 0; j < active.length; j++) {
                if (!visited[j] && cornersAdjacent(curCorner, cornerWrapCorner(active[j]))) {
                    visited[j] = true;
                    queue.push(j);
                }
            }
        }
        var nonCustom = comp.filter(function(p) { return p.customSize !== true; });
        if (!nonCustom.length) continue;
        if (nonCustom.some(function(p) { return !!selectedSet[p.id]; })) {
            nonCustom.forEach(function(p) { updateIds[p.id] = true; });
        }
    }
    var changed = false;
    var next = list.map(function(p) {
        if (!p || !updateIds[p.id]) return p;
        if (Number(p.cornerWrapGroupSize) === nextSize) return p;
        changed = true;
        return Object.assign({}, p, { cornerWrapGroupSize: nextSize });
    });
    return changed ? next : list;
}
function canCornerWrap(kind) {
    return catalog.indexOf(String(kind)) >= 0 && !isUnifiedKind(kind);
}
function canRotateCornerWrap(kind) {
    return String(kind) === "cava";
}
var cavaStyles = ["bars", "line", "wave", "ribbon", "dots"];
function normalizeCavaStyle(value) {
    var s = String(value || "").trim().toLowerCase();
    return cavaStyles.indexOf(s) >= 0 ? s : "bars";
}
function effectiveModuleAutoHide(placement, legacyEnable) {
    if (!placement) return false;
    if (typeof placement.autoHide === "boolean")
        return placement.autoHide;
    return legacyEnable === true;
}
function effectiveModuleAutoHidePushWindows(placement, legacyPush) {
    if (!placement) return false;
    if (typeof placement.autoHidePushWindows === "boolean")
        return placement.autoHidePushWindows;
    return legacyPush === true;
}
function canDetachModule(kind) {
    return catalog.indexOf(String(kind)) >= 0;
}
function cornerWrapCorner(placement) {
    if (!placement) return "";
    var pos = bounded(placement.position, 0.5, 0, 1);
    if (placement.edge === "top") return pos < 0.5 ? "topLeft" : "topRight";
    if (placement.edge === "bottom") return pos < 0.5 ? "bottomLeft" : "bottomRight";
    if (placement.edge === "left") return pos < 0.5 ? "topLeft" : "bottomLeft";
    if (placement.edge === "right") return pos < 0.5 ? "topRight" : "bottomRight";
    return "topLeft";
}
function cornerEdges(corner) {
    if (corner === "topRight") return { horizontal: "top", vertical: "right", hStart: false, vStart: true };
    if (corner === "bottomLeft") return { horizontal: "bottom", vertical: "left", hStart: true, vStart: false };
    if (corner === "bottomRight") return { horizontal: "bottom", vertical: "right", hStart: false, vStart: false };
    return { horizontal: "top", vertical: "left", hStart: true, vStart: true };
}
function cornerTargetPlacement(corner) {
    if (corner === "topRight") return { edge: "top", position: 0.95 };
    if (corner === "bottomLeft") return { edge: "bottom", position: 0.05 };
    if (corner === "bottomRight") return { edge: "bottom", position: 0.95 };
    return { edge: "top", position: 0.05 };
}
function edgeCornerList(edge) {
    if (edge === "bottom") return ["bottomLeft", "bottomRight"];
    if (edge === "left") return ["topLeft", "bottomLeft"];
    if (edge === "right") return ["topRight", "bottomRight"];
    return ["topLeft", "topRight"];
}
function isCircleDetachedKind(kind, span, cross) {
    if (isUnifiedKind(kind) || kind === "distroIcon") return true;
    return Math.max(span, cross) <= Math.min(span, cross) * 1.18;
}
function detachedOuterSize(kind, rawAlong, rawCross, parallel, fs, size) {
    var padCross = Math.max(4, Math.round(5 * fs * size));
    if (isCircleDetachedKind(kind, rawAlong, rawCross)) {
        var diameter = Math.max(Math.round(rawCross + padCross * 2), Math.round(rawAlong + padCross * 2));
        return { shape: "circle", along: diameter, cross: diameter };
    }
    var padAlong = Math.max(10, Math.round(12 * fs * size));
    return {
        shape: "pill",
        along: Math.round(rawAlong + (parallel ? padAlong : padCross) * 2),
        cross: Math.round(rawCross + (parallel ? padCross : padAlong) * 2)
    };
}
function detachedNaturalSpan(p, options, fs, horizontal) {
    var measured = options?.extents?.[p.id];
    if (Number.isFinite(measured) && !(options?.editing && measured < 1))
        return Math.max(0, measured);
    if (isUnifiedKind(p.kind) || p.kind === "distroIcon")
        return 32 * fs;
    return extent(p.kind, !horizontal) * fs;
}
function detachedEdgeOffset(edge, options, fontScale, attachedStripDepth) {
    var fs = bounded(fontScale, 1, 0.7, 2);
    var bare = edgeThickness(options, edge);
    var strip = Math.max(bare, Number(attachedStripDepth) || 0);
    var gap = Math.round((strip > 0 ? 8 : 10) * fs);
    return strip + gap;
}
function attachedStripDepthForEdge(placements, edge, options, fontScale) {
    var bare = edgeThickness(options, edge);
    if (!(bare > 0) || options?.edgeWidthAffectsModules?.[edge] === false) return 0;
    var attachedEnabled = (placements || []).filter(function(p) {
        if (!p || !p.enabled || p.edge !== edge || p.detached === true || p.cornerWrap === true
                || isUnifiedKind(p.kind) || moduleSize(p, options) <= 0)
            return false;
        if (!options?.editing && effectiveModuleAutoHide(p, options?.legacyBarAutoHide))
            return false;
        var measured = options?.extents?.[p.id];
        return options?.editing || !Number.isFinite(measured) || measured > 0;
    });
    if (attachedEnabled.length > 0 && (attachedEnabled.length !== 1 || options?.singleModuleExpansion?.[edge] !== "local"))
        return Math.max(bare, stripDepth(attachedEnabled, edge, options, fontScale));
    return 0;
}
function cornerWrapMetrics(p, width, height, options, fontScale, sizeOverride, insetXOverride, insetYOverride) {
    var fs = bounded(fontScale, 1, 0.7, 2);
    var isCava = p.kind === "cava";
    var isDetached = p.detached === true;
    var size = Number.isFinite(sizeOverride) ? sizeOverride : moduleSize(p, options);
    var measured = options?.extents?.[p.id];
    var natural = isCava
        ? bounded(options?.cavaWidth, extent("cava", false), 48, 480) * fs
        : (Number.isFinite(measured) && !(options?.editing && measured < 1)
            ? Math.max(0, measured)
            : extent(p.kind, false) * fs);
    var designSpan = Math.max((isCava ? 48 : 40) * fs * size, natural * size);
    var innerThickness = isCava
        ? Math.max(8, (bounded(options?.cavaHeight, 22, 10, 30) + 10) * fs * size)
        : Math.max(8, 32 * fs * size);
    var padCross = isDetached ? Math.max(4, Math.round(5 * fs * size)) : 0;
    var thickness = innerThickness + padCross * 2;
    var contentScale = Math.max(0.25, Math.min(2.6, innerThickness / Math.max(1, 32 * fs)));
    var inset = isCava ? 2 : 8;
    var effInsetX = Number.isFinite(insetXOverride) ? insetXOverride : inset;
    var effInsetY = Number.isFinite(insetYOverride) ? insetYOverride : inset;
    var maxArmH = Math.max(thickness + 16, Math.min(width * 0.46, width - effInsetX * 2));
    var maxArmV = Math.max(thickness + 16, Math.min(height * 0.46, height - effInsetY * 2));
    var baseArc = Math.max(14, bounded(options?.cornerRadius, 28, 12, 64) * 0.72);
    var halfT = Math.max(4, thickness * 0.5);
    var endPad = Math.max(4, halfT * 0.55);
    var minLabelArm = p.kind === "timer"
        ? Math.max(70 + padCross * 2, Math.ceil(halfT + baseArc + endPad * 0.5 + 35 * fs * contentScale + 8 + padCross))
        : (p.kind === "shellUpdate"
            ? Math.max(74 + padCross * 2, Math.ceil(halfT + baseArc + endPad * 0.5 + 40 * fs * contentScale + 8 + padCross))
            : (p.kind === "clock"
                ? Math.max(74 + padCross * 2, Math.ceil(halfT + baseArc + endPad * 0.5 + 46 * fs * contentScale + 8 + padCross))
                : ((p.kind === "battery" || p.kind === "weather")
                    ? Math.max(68 + padCross * 2, Math.ceil(halfT + baseArc + endPad * 0.5 + 34 * fs * contentScale + 6 + padCross))
                    : 0)));
    var minDetachedArm = isDetached
        ? Math.ceil(thickness + Math.min(baseArc, thickness * 0.65) + thickness * 0.5 + padCross)
        : 0;
    var minCleanArm = Math.max(Math.round(64 * Math.min(1.0, size)) + padCross * 2, Math.ceil(thickness + 12 + 20 * Math.min(1.0, size)));
    var rawDesiredArm = isCava
        ? Math.ceil((designSpan + 2 * (endPad + halfT) + (2 - Math.PI * 0.5) * baseArc) * 0.5)
        : Math.round(designSpan * 0.56 + thickness * 0.48 + padCross);
    var desiredArm = Math.max(thickness + 24 * fs * size, minCleanArm, minLabelArm, minDetachedArm, rawDesiredArm);
    var armH = Math.min(maxArmH, desiredArm);
    var armV = Math.min(maxArmV, desiredArm);
    var arcRadius = Math.max(10, Math.min(Math.min(armH, armV) - thickness * 0.5, baseArc));
    return {
        designSpan: designSpan,
        innerThickness: innerThickness,
        padCross: padCross,
        thickness: thickness,
        inset: inset,
        insetX: effInsetX,
        insetY: effInsetY,
        armH: armH,
        armV: armV,
        arcRadius: arcRadius
    };
}
function normalize(list, fallbackEdge) {
    var seen = {};
    var unique = Array.from(list || []).filter(function(p) {
        if (!p || catalog.indexOf(String(p.kind)) < 0) return false;
        var id = String(p.id || p.kind);
        if (seen[id]) return false;
        seen[id] = true;
        return true;
    }).slice(0,24);
    var occupiedCornerWrapCorners = {};
    unique.forEach(function(p) {
        if (p && p.enabled !== false && p.cornerWrap === true && canCornerWrap(p.kind)) {
            var e = ["top","right","bottom","left"].indexOf(p.edge) >= 0 ? p.edge : fallbackEdge;
            occupiedCornerWrapCorners[cornerWrapCorner({ edge: e, position: bounded(p.position, 0.5, 0, 1) })] = true;
        }
    });
    return unique.map(function(p) {
        var edge = ["top","right","bottom","left"].indexOf(p.edge)>=0 ? p.edge : fallbackEdge;
        var cornerWrap = p.cornerWrap === true && canCornerWrap(p.kind);
        var detached = p.detached === true && canDetachModule(p.kind);
        var joinCorner = !cornerWrap && !detached && p.joinCorner === true;
        var item = {id:String(p.id || p.kind),kind:String(p.kind),
            edge:edge,
            position:bounded(p.position,0.5,0,1),enabled:p.enabled !== false,
            alignment:["start","center","end"].indexOf(p.alignment)>=0 ? p.alignment : "free",
            customSize:p.customSize === true || (p.customSize === undefined && Number.isFinite(Number(p.size)) && Number(p.size)!==1),
            size:bounded(p.size,1,0.6,1.8),depth:bounded(p.depth,1,0.5,2),
            influence:bounded(p.influence,1,0,2),compact:p.compact === true,joinCorner:joinCorner,
            showIcon:p.showIcon !== false,
            locked:p.locked === true,
            lockPosition:p.locked === true ? bounded(p.lockPosition,bounded(p.position,.5,0,1),0,1) : undefined,
            lockScale:p.locked === true ? bounded(p.lockScale,1,.01,1) : undefined};
        if (hasExplicitRotation(p.rotation)) item.rotation = normalizeRotation(p.rotation, edge);
        if (!cornerWrap && !isUnifiedKind(item.kind)
                && !occupiedCornerWrapCorners[cornerWrapCorner(item)]
                && hasExplicitRotation(p.rotation)
                && isCornerPosition(item.position, item.alignment)) {
            var resolvedCorner = resolveCornerEdge(item.edge, item.position, item.rotation);
            if (resolvedCorner.changed) {
                item.edge = resolvedCorner.edge;
                item.position = resolvedCorner.position;
                if (item.alignment === "start" || item.alignment === "end")
                    item.alignment = resolvedCorner.startSide ? "start" : "end";
            }
        }
        if (cornerWrap) {
            item.cornerWrap = true;
            if (Number.isFinite(Number(p.cornerWrapGroupSize)) && Number(p.cornerWrapGroupSize) > 0)
                item.cornerWrapGroupSize = bounded(p.cornerWrapGroupSize, 1, 0.6, 1.8);
        }
        if (detached) item.detached = true;
        if (item.kind === "cava" && p.cavaStyle !== undefined && p.cavaStyle !== null && String(p.cavaStyle).length > 0) {
            var cs = normalizeCavaStyle(p.cavaStyle);
            if (cs !== "bars") item.cavaStyle = cs;
        }
        if (typeof p.autoHide === "boolean")
            item.autoHide = p.autoHide;
        if (typeof p.autoHidePushWindows === "boolean")
            item.autoHidePushWindows = p.autoHidePushWindows;
        return item;
    });
}
function seed(zones, edge, width, height) {
    var vertical = edge === "left" || edge === "right";
    var length = vertical ? height : width;
    var result = [];
    zones.forEach(function(ids, group) {
        var total = ids.reduce(function(sum,kind) { return sum+extent(kind,vertical)+8; },0)-8;
        var cursor = (group+0.5)*length/5-total/2;
        ids.forEach(function(kind) {
            var size = extent(kind,vertical);
            result.push({id:kind,kind:kind,edge:edge,position:(cursor+size/2)/Math.max(1,length)});
            cursor += size+8;
        });
    });
    return normalize(result,edge);
}
// New installations and existing layouts opt into these two launchers by
// default, without changing stored placements. Explicit per-output or global
// Done records a durable migration marker, so removing an entry never causes
// it to reappear after restart. With autoUnifiedEdgeLaunchers disabled, callers
// that construct temporary/baseline layout objects remain unchanged.
function withUnifiedEdgeModules(placements, shouldAdd) {
    var normalized = normalize(placements,"top");
    if (!shouldAdd) return normalized;
    var defaults=[
        {id:"notesTimers",kind:"notesTimers",edge:"bottom",position:.065,showIcon:true},
        {id:"notificationActivity",kind:"notificationActivity",edge:"bottom",position:.935,showIcon:true}
    ];
    defaults.forEach(function(p) {
        if (!normalized.some(function(entry) { return entry.kind===p.kind; })
                && normalized.length<24)
            normalized.push(p);
    });
    return normalize(normalized,"top");
}
// Stored icon preference is independent of the physical module position.
// JsonAdapter requires a declared property, so the "inherit" sentinel
// preserves every pre-existing per-output showIcon choice until Settings
// explicitly writes "show" or "hide". Read earlier boolean/string drafts.
function iconVisibilityPreference(options,kind) {
    var raw=options?.iconVisibility?.[kind];
    if (raw===true || raw==="true" || raw==="show") return true;
    if (raw===false || raw==="false" || raw==="hide") return false;
    return null;
}
function withSettingsIconVisibility(placements, options) {
    return placements.map(function(p) {
        var preference=iconVisibilityPreference(options,p.kind);
        return isUnifiedKind(p.kind) && preference!==null
            ? Object.assign({},p,{showIcon:preference}) : p;
    });
}
function resolve(options, outputName, fallback) {
    var profiles = Array.from(options?.outputLayouts || []);
    var profile = profiles.find(function(p) { return p.outputName === outputName; });
    var autoUnified = options?.autoUnifiedEdgeLaunchers===true
        && outputName!=="A" && outputName!=="B" && outputName!=="fixture";
    // Output-specific overrides independently remember completed migrations.
    // A global editor save must not accidentally suppress first-run launchers
    // on an unrelated output with its own older legacy profile.
    if (profile) return withSettingsIconVisibility(withUnifiedEdgeModules(profile.placements,
        autoUnified
        && profile.unifiedLaunchersConfigured!==true),options);
    return withSettingsIconVisibility(withUnifiedEdgeModules(options?.configured
        ? options.placements : fallback,
        autoUnified
        && options?.unifiedLaunchersConfigured!==true),options);
}
// QML JsonObject also enumerates QObject signals. Persist only the four owned
// Edge fields, never objectNameChanged/destroyed or other QObject internals.
function edgeMap(base,overrides) {
    var result={};
    ["top","right","bottom","left"].forEach(function(edge) {
        var value=overrides?.[edge]!==undefined ? overrides[edge] : base?.[edge];
        if(value!==undefined)result[edge]=value;
    });
    return result;
}
function optionsForOutput(options, outputName) {
    var profile = Array.from(options?.outputLayouts || []).find(function(p) { return p.outputName === outputName; });
    return Object.assign({},options,{gap:profile?.gap ?? options?.gap ?? 8,
        size:bounded(profile?.size ?? options?.size,1,.6,1.8),
        edgeSizes:edgeMap(options?.edgeSizes,profile?.edgeSizes),
        edgeThicknesses:edgeMap(options?.edgeThicknesses,profile?.edgeThicknesses),
        edgeWidthAffectsModules:edgeMap(options?.edgeWidthAffectsModules,profile?.edgeWidthAffectsModules),
        edgeJoinModules:edgeMap(options?.edgeJoinModules,profile?.edgeJoinModules),
        edgeModuleRadii:edgeMap(options?.edgeModuleRadii,profile?.edgeModuleRadii),
        edgeRoundZeroCorners:edgeMap(options?.edgeRoundZeroCorners,profile?.edgeRoundZeroCorners),
        singleModuleExpansion:edgeMap(options?.singleModuleExpansion,profile?.singleModuleExpansion)});
}
function edgeSize(options, edge) { return bounded(options?.edgeSizes?.[edge],1,.6,1.8); }
function edgeThickness(options, edge, fallback) {
    var inherited=bounded(fallback ?? options?.edgeThickness,16,0,40);
    var value=options?.edgeThicknesses?.[edge];
    return Number.isFinite(Number(value)) && Number(value)>=0 ? bounded(value,inherited,0,40) : inherited;
}
function moduleSize(placement, options) {
    var fallbackWidth = Number(options?.edgeThickness) > 0
        ? bounded(options?.edgeThickness, 16, 10, 40) : 16;
    var edgeW = edgeThickness(options, placement.edge);
    var inheritedWidth;
    if (placement.cornerWrap === true) {
        var cwWidth = cornerWrapInheritedWidth(placement, options, fallbackWidth);
        inheritedWidth = (placement.detached === true && cwWidth <= 0) ? fallbackWidth : cwWidth;
    } else if (placement.detached === true) {
        inheritedWidth = options?.edgeWidthAffectsModules?.[placement.edge] === false
            ? fallbackWidth
            : (edgeW > 0 ? edgeW : fallbackWidth);
    } else if (options?.edgeWidthAffectsModules?.[placement.edge] === false) {
        inheritedWidth = bounded(options?.edgeThickness, 16, 10, 40);
    } else {
        inheritedWidth = edgeW;
    }
    // Unified launchers must retain a bounded physical hover target when the
    // decorative Edge is 0px. Hiding their icon never removes the hit zone.
    var width = isUnifiedKind(placement.kind) ? Math.max(12,inheritedWidth) : inheritedWidth;
    var sizeBase = placement.customSize ? placement.size
        : (placement.cornerWrap === true
            ? (Number.isFinite(Number(placement.cornerWrapGroupSize)) && Number(placement.cornerWrapGroupSize) > 0
                ? bounded(placement.cornerWrapGroupSize, 1, .6, 1.8)
                : 1)
            : edgeSize(options,placement.edge));
    return (placement.customSize ? sizeBase : sizeBase*width/16)*bounded(options?.size,1,.6,1.8);
}
function unifiedSurfacePad(placement, options) {
    return Math.max(4, Math.round(8 * Math.min(1.5, Math.max(0.5, moduleSize(placement, options)))));
}
function project(x, y, width, height, preferredEdge) {
    var distances = [y,width-x,height-y,x];
    var index = distances.indexOf(Math.min.apply(null,distances));
    var edge = ["top","right","bottom","left"].indexOf(preferredEdge)>=0 ? preferredEdge : ["top","right","bottom","left"][index];
    index=["top","right","bottom","left"].indexOf(edge);
    return {edge:edge,position:bounded((index%2===0 ? x : y)/Math.max(1,index%2===0 ? width : height),.5,0,1)};
}
function projectCorner(x, y, width, height) {
    var isTop = y <= height * 0.5;
    var isLeft = x <= width * 0.5;
    return {
        edge: isTop ? "top" : "bottom",
        position: isLeft ? 0.05 : 0.95
    };
}
function move(placements, id, x, y, width, height, preferredEdge) {
    if (placements.some(function(p) { return p.id===id && p.locked; })) return normalize(placements,"top");
    var targetItem = placements.find(function(p) { return p.id===id; });
    var location = targetItem?.cornerWrap === true
        ? projectCorner(x, y, width, height)
        : project(x,y,width,height,preferredEdge);
    return normalize(placements.map(function(p) {
        if (p.id!==id) return p;
        var next = Object.assign({},p,location,{alignment:"free"});
        if (p.cornerWrap !== true) {
            if (isUnifiedKind(p.kind))
                next.rotation = defaultRotationForEdge(location.edge);
            else if (hasExplicitRotation(p.rotation) || location.edge!==p.edge)
                next.rotation = effectiveRotation(p);
        }
        return next;
    }),"top");
}
// Snap to the output center, end margins, and adjacent modules at the configured gap.
// Guides are presentation data only; positions stay normalized for other resolutions.
function snapMove(placements, id, x, y, width, height, options, fontScale) {
    if (placements.some(function(p) { return p.id===id && p.locked; })) return {placements:normalize(placements,"top"),guides:[],rejected:"Unlock this module before moving it"};
    var moved = move(placements,id,x,y,width,height,options?.dragEdge);
    var selected = moved.find(function(p) { return p.id===id; });
    if (!selected || selected.cornerWrap === true) return {placements:moved,guides:[]};
    var horizontal = selected.edge==="top" || selected.edge==="bottom";
    var length = horizontal ? width : height;
    var usable = length;
    var records = geometry(moved,width,height,options,fontScale);
    var own = records.find(function(p) { return p.id===id; });
    if (!own || usable<=0) return {placements:moved,guides:[]};
    var low=own.edgeStart,high=own.edgeEnd;
    var center = selected.position*usable;
    var gap = bounded(options?.gap,8,0,32);
    var targets = [
        {center:length/2,line:length/2,label:"Center",priority:0},
        {center:low+own.span/2,line:low,label:"Start",priority:1},
        {center:high-own.span/2,line:high,label:"End",priority:1},
        {center:length*0.25,line:length*0.25,label:"25%",priority:3},
        {center:length*0.75,line:length*0.75,label:"75%",priority:3}
    ];
    var otherRecords = geometry(moved.filter(function(p) { return p.id!==id; }),width,height,options,fontScale);
    var sameEdge = otherRecords.filter(function(p) { return p.edge===selected.edge; })
        .sort(function(a,b) { return a.along-b.along; });
    sameEdge.forEach(function(p) {
        targets.push({center:p.along-gap-own.span/2,line:p.along-gap,label:Math.round(gap)+" px gap",priority:2});
        targets.push({center:p.along+p.span+gap+own.span/2,line:p.along+p.span+gap,label:Math.round(gap)+" px gap",priority:2});
    });
    for (var sIdx = 0; sIdx + 1 < sameEdge.length; sIdx++) {
        var prevMod = sameEdge[sIdx], nextMod = sameEdge[sIdx + 1];
        var freeBand = nextMod.along - (prevMod.along + prevMod.span);
        if (freeBand >= own.span + 4) {
            var eqCenter = (prevMod.along + prevMod.span + nextMod.along) / 2;
            var halfGap = Math.round((freeBand - own.span) / 2);
            targets.push({center:eqCenter,line:eqCenter,label:"Equal "+halfGap+" px",priority:1});
        }
    }
    var opposite = selected.edge==="top" ? "bottom" : selected.edge==="bottom" ? "top" : selected.edge==="left" ? "right" : "left";
    otherRecords.filter(function(p) { return p.edge===opposite; }).forEach(function(p) {
        var oppCenter = p.along + p.span/2;
        targets.push({center:oppCenter,line:oppCenter,label:"Mirror",priority:2});
    });
    var target = targets.filter(function(t) { return t.center-own.span/2>=low-0.5 && t.center+own.span/2<=high+0.5; })
        .sort(function(a,b) {
            var da = Math.abs(a.center-center), db = Math.abs(b.center-center);
            if (Math.abs(da-db) < 0.75) return (a.priority ?? 2) - (b.priority ?? 2);
            return da - db;
        })[0];
    if (!target || Math.abs(target.center-center)>10) return {placements:moved,guides:[]};
    moved = moved.map(function(p) { return p.id===id ? Object.assign({},p,{position:target.center/usable}) : p; });
    var actualRecords = geometry(moved,width,height,options,fontScale);
    var actual = actualRecords.find(function(p) { return p.id===id; });
    if (!actual || Math.abs(actual.along+actual.span/2-target.center)>=1)
        return {placements:moved,guides:[]};
    var outGuides = [{horizontal:horizontal,along:target.line,label:target.label}];
    var settledEdge = actualRecords.filter(function(p) { return p.edge===selected.edge && p.id!==id; })
        .sort(function(a,b) { return a.along-b.along; });
    var leftNeighbor = null, rightNeighbor = null;
    settledEdge.forEach(function(r) {
        if (r.along + r.span <= actual.along + 0.5) leftNeighbor = r;
        else if (!rightNeighbor && r.along >= actual.along + actual.span - 0.5) rightNeighbor = r;
    });
    if (leftNeighbor) {
        var lGap = Math.round(actual.along - (leftNeighbor.along + leftNeighbor.span));
        if (lGap >= 2 && lGap <= 360)
            outGuides.push({kind:"spacing",horizontal:horizontal,edge:selected.edge,from:leftNeighbor.along+leftNeighbor.span,to:actual.along,gapPx:lGap,label:lGap+" px"});
    }
    if (rightNeighbor) {
        var rGap = Math.round(rightNeighbor.along - (actual.along + actual.span));
        if (rGap >= 2 && rGap <= 360)
            outGuides.push({kind:"spacing",horizontal:horizontal,edge:selected.edge,from:actual.along+actual.span,to:rightNeighbor.along,gapPx:rGap,label:rGap+" px"});
    }
    return {placements:moved,guides:outGuides};
}
// Capture the displayed center and compression, not a neighbor-dependent aligned
// group's future position. Anchors are normalized independently on each output.
function setLocked(placements,id,locked,width,height,options,fontScale,displayedRecords) {
    var records=locked ? (displayedRecords || geometry(placements,width,height,options,fontScale)) : [];
    return normalize(placements.map(function(p) {
        if(p.id!==id) return p;
        var record=records.find(function(r) {return r.id===id;});
        return lockPlacement(p,record,locked,width,height,options,fontScale);
    }),"top");
}
function lockPlacement(p,record,locked,width,height,options,fontScale) {
    if(!locked)return Object.assign({},p,{locked:false});
    if(p.locked)return p;
    var horizontal=p.edge==="top" || p.edge==="bottom",length=horizontal ? width : height;
    var fs=bounded(fontScale,1,.7,2);
    var measured=options?.extents?.[p.id];
    var natural=p.detached===true
        ? detachedNaturalSpan(p,options,fs,horizontal)
        : (Number.isFinite(measured) && !(options?.editing && measured<1) ? Math.max(0,measured)
            : extent(p.kind,!horizontal)*fs);
    var size=moduleSize(p,options);
    var parallel=isParallelToEdge(p.edge,p.rotation);
    var rawAlong=(parallel ? natural : 32*fs)*size;
    var rawCross=(parallel ? 32*fs : natural)*size;
    var base=p.detached===true
        ? detachedOuterSize(p.kind,rawAlong,rawCross,parallel,fs,size).along
        : rawAlong;
    return Object.assign({},p,{locked:true,
        lockPosition:record && length>0 ? (record.along+record.span/2)/length : p.position,
        lockScale:record && base>0 ? record.span/base : 1});
}
function conflicts(records) {
    var result=[];
    records.forEach(function(p) {
        var message=p.capacityConflict || p.lockConflict;
        if(message && result.indexOf(message)<0)result.push(message);
    });
    return result;
}
// The editor relocates for a real geometric obstruction, not for a change in
// selected/edited Edge or the number of modules elsewhere on that Edge.
// A 3px intersection on each axis is ignored to avoid one-pixel drag jitter.
function toolbarOverlapArea(a,b) {
    if (!a || !b || !(a.width>0 && a.height>0 && b.width>0 && b.height>0)) return 0;
    var width=Math.max(0,Math.min(a.x+a.width,b.x+b.width)-Math.max(a.x,b.x));
    var height=Math.max(0,Math.min(a.y+a.height,b.y+b.height)-Math.max(a.y,b.y));
    return width>3 && height>3 ? width*height : 0;
}
function toolbarObstruction(footprint,records,previewRects) {
    if (!footprint) return 0;
    var area=0;
    (records || []).forEach(function(record) {
        if (record && record.enabled!==false && !record.capacityConflict && record.content)
            area+=toolbarOverlapArea(footprint,record.content);
    });
    (previewRects || []).forEach(function(rect) {
        area+=toolbarOverlapArea(footprint,rect);
    });
    return area;
}
function toolbarEdgeForRects(currentEdge,footprints,records,previewRects) {
    var edges=["bottom","top","right","left"];
    if (edges.indexOf(currentEdge)<0 || !footprints?.[currentEdge]) return "bottom";
    var currentArea=toolbarObstruction(footprints[currentEdge],records,previewRects);
    // Empty (or merely adjacent) stays put, even if other Edges are emptier.
    if (currentArea<=0) return currentEdge;
    var best=currentEdge,bestArea=currentArea;
    edges.forEach(function(edge) {
        if (edge===currentEdge || !footprints[edge]) return;
        var area=toolbarObstruction(footprints[edge],records,previewRects);
        // A small improvement alone must not cause an edge-to-edge oscillation.
        if (area+4<bestArea) {best=edge;bestArea=area;}
    });
    return best;
}

function checkedMove(placements,id,x,y,width,height,options,fontScale,snap) {
    var p=placements.find(function(p) {return p.id===id;});
    if(!p)return {placements:placements,guides:[],rejected:"This module is no longer available"};
    if(p?.locked)return {placements:placements,guides:[],rejected:"Unlock this module before moving it"};
    var result=snap ? snapMove(placements,id,x,y,width,height,options,fontScale) : {placements:move(placements,id,x,y,width,height,options?.dragEdge),guides:[]};
    var failures=conflicts(geometry(result.placements,width,height,options,fontScale));
    if(failures.length)return {placements:placements,guides:[],rejected:failures[0]};
    return result;
}
// Selection is editor state, never persisted with a placement. Every batch is
// validated in full before changing any target; stale IDs cannot become a
// partial transaction after a concurrent remove or a reset.
function selectedModules(placements,ids) {
    var unique=Array.from(new Set(Array.from(ids || [])));
    return {ids:unique,items:unique.map(function(id) {return placements.find(function(p) {return p.id===id;});})};
}
function checkedBatch(placements,ids,action,value,width,height,options,fontScale,displayedRecords) {
    var selection=selectedModules(placements,ids),items=selection.items;
    function deny(message) {return {placements:placements,rejected:message};}
    if(!items.length)return deny("Select a module first");
    if(items.some(function(p) {return !p;}))return deny("The selection changed. Select the modules again.");
    var placementKeys=["edge","position","alignment","size","customSize","depth","cornerWrap","detached","corner"];
    if(placementKeys.indexOf(action)>=0 && items.some(function(p) {return p.locked;}))
        return deny("Unlock every selected module before changing its placement or size");
    // Icon appearance is only adjustable in Settings > Module behavior.
    if(["remove","locked","enabled","joinCorner"].concat(placementKeys).indexOf(action)<0 && action!=="rotation" && action!=="cavaStyle" && action!=="autoHide" && action!=="autoHidePushWindows")
        return deny("This action cannot be applied to modules");
    if(action==="cavaStyle") {
        if(items.some(function(p) {return p.kind !== "cava";}))
            return deny("Only Cava modules support visualization styles");
        if(cavaStyles.indexOf(String(value || "").trim().toLowerCase())<0)
            return deny("Choose a valid Cava visualization style");
    }
    if(action==="corner" && ["topLeft","topRight","bottomLeft","bottomRight"].indexOf(String(value))<0)
        return deny("Choose a valid screen corner");
    if(action==="rotation" && items.some(function(p) {return !canRotateModule(p.kind);}))
        return deny("This module type does not support manual rotation");
    if(action==="rotation" && items.some(function(p) {return p.cornerWrap===true && !canRotateCornerWrap(p.kind);}))
        return deny("Straighten corner-wrapped modules before rotating");
    if(action==="cornerWrap" && value && items.some(function(p) {return !canCornerWrap(p.kind);}))
        return deny("This module type cannot bend around a corner");
    if(action==="detached" && value && items.some(function(p) {return !canDetachModule(p.kind);}))
        return deny("This module type cannot detach from the Screen Edge");
    var records=(action==="locked" || action==="joinCorner") && value ? (displayedRecords || geometry(placements,width,height,options,fontScale)) : [];
    if(action==="locked" && value && conflicts(records).length)return deny(conflicts(records)[0]);
    if(action==="joinCorner" && value && items.some(function(p) {
        return p.detached === true || p.cornerWrap === true || !cornerForModule(records,p.id,width,height);
    }))return deny("Every selected module must be beside a corner to connect the group");
    var occupiedCorners = {};
    if ((action === "cornerWrap" && value) || action === "edge" || action === "corner") {
        placements.forEach(function(item) {
            if (item && item.enabled && item.cornerWrap === true && selection.ids.indexOf(item.id) < 0)
                occupiedCorners[cornerWrapCorner(item)] = true;
        });
    }
    var proposed=placements.filter(function(p) {return action!=="remove" || selection.ids.indexOf(p.id)<0;})
        .map(function(p) {
            if(selection.ids.indexOf(p.id)<0)return p;
            if(action==="locked") {
                // Capture all anchors from the same rendered layout.
                var own=records.find(function(r) {return r.id===p.id;});
                return lockPlacement(p,own,!!value,width,height,options,fontScale);
            }
            var update={};
            if (action !== "corner") update[action] = value;
            if(action==="customSize") {
                if (value && !p.customSize) {
                    update.size = p.cornerWrap === true
                        ? effectiveCornerWrapScale(p, placements, options)
                        : edgeSize(options,p.edge);
                } else if (!value && p.cornerWrap === true) {
                    update.cornerWrapGroupSize = undefined;
                }
            }
            if(action==="corner") {
                var chosenTarget = cornerTargetPlacement(String(value));
                update.edge = chosenTarget.edge;
                update.position = chosenTarget.position;
                update.alignment = "free";
                occupiedCorners[String(value)] = true;
            }
            if(action==="edge") {
                if (hasExplicitRotation(p.rotation) || value !== p.edge)
                    update.rotation = effectiveRotation(p);
                if (p.cornerWrap === true) {
                    var targetEdge = String(value);
                    var edgeCorners = edgeCornerList(targetEdge);
                    var preferFirst = bounded(p.position, 0.5, 0, 1) < 0.5;
                    var primaryCorner = preferFirst ? edgeCorners[0] : edgeCorners[1];
                    var alternateCorner = preferFirst ? edgeCorners[1] : edgeCorners[0];
                    var pickedCorner = !occupiedCorners[primaryCorner]
                        ? primaryCorner
                        : (!occupiedCorners[alternateCorner] ? alternateCorner : primaryCorner);
                    update.edge = targetEdge;
                    update.position = pickedCorner === edgeCorners[0] ? 0.05 : 0.95;
                    update.alignment = "free";
                    occupiedCorners[pickedCorner] = true;
                }
            }
            if(action==="rotation") {
                if (p.cornerWrap === true && canRotateCornerWrap(p.kind)) {
                    if (value === "step" || value === undefined || value === null)
                        update.rotation = effectiveRotation(p) === 180 ? 0 : 180;
                    else
                        update.rotation = normalizeRotation(value, p.edge) === 180 ? 180 : 0;
                } else {
                    update.rotation = (value==="step" || value===undefined || value===null)
                        ? nextRotation(effectiveRotation(p)) : normalizeRotation(value,p.edge);
                    if (!isUnifiedKind(p.kind) && isCornerPosition(p.position, p.alignment)) {
                        var cornerTarget = resolveCornerEdge(p.edge, p.position, update.rotation);
                        if (cornerTarget.changed) {
                            update.edge = cornerTarget.edge;
                            update.position = cornerTarget.position;
                            if (p.alignment === "start" || p.alignment === "end")
                                update.alignment = cornerTarget.startSide ? "start" : "end";
                        }
                    }
                }
            }
            if(action==="cornerWrap") {
                if (value) {
                    update.cornerWrap = true;
                    update.joinCorner = false;
                    update.alignment = "free";
                    if (canRotateCornerWrap(p.kind))
                        update.rotation = effectiveRotation(p) === 180 ? 180 : 0;
                    if (Math.abs((p.position ?? 0.5) - 0.5) < 0.05) {
                        var chosenEdge = p.edge;
                        var chosenPos = 0.05;
                        var edgeCandidates = [
                            { edge: p.edge, position: 0.05 },
                            { edge: p.edge, position: 0.95 },
                            { edge: "top", position: 0.05 },
                            { edge: "top", position: 0.95 },
                            { edge: "bottom", position: 0.05 },
                            { edge: "bottom", position: 0.95 }
                        ];
                        for (var cIdx = 0; cIdx < edgeCandidates.length; cIdx++) {
                            var cand = edgeCandidates[cIdx];
                            var candCorner = cornerWrapCorner(cand);
                            if (!occupiedCorners[candCorner]) {
                                chosenEdge = cand.edge;
                                chosenPos = cand.position;
                                break;
                            }
                        }
                        if (chosenEdge !== p.edge) update.edge = chosenEdge;
                        update.position = chosenPos;
                    }
                    occupiedCorners[cornerWrapCorner({
                        edge: update.edge || p.edge,
                        position: update.position !== undefined ? update.position : p.position
                    })] = true;
                } else {
                    update.cornerWrap = false;
                }
            }
            if(action==="cavaStyle") {
                update.cavaStyle = normalizeCavaStyle(value);
            }
            if(action==="autoHide") {
                update.autoHide = !!value;
            }
            if(action==="autoHidePushWindows") {
                update.autoHidePushWindows = !!value;
            }
            if(action==="detached") {
                if (value) {
                    update.detached = true;
                    update.joinCorner = false;
                } else {
                    update.detached = false;
                }
            }
            return Object.assign({},p,update);
        });
    proposed=normalize(proposed,"top");
    var failures=conflicts(geometry(proposed,width,height,options,fontScale));
    // A saved overfull layout can be repaired in several steps. Removing,
    // disabling or unlocking must remain available until the final layout fits.
    var repair=action==="remove" || (action==="enabled" && !value) || (action==="locked" && !value) || action==="cavaStyle" || action==="autoHide" || action==="autoHidePushWindows";
    if(failures.length && !repair)return deny(failures[0]);
    return {placements:proposed,rejected:""};
}
// Move a same-Edge group as one transaction using the production geometry.
// Preserve rendered offsets on that Edge. Across Edges, retain ordering and
// visible gaps while adapting spans to the destination's orientation/scale.
// A mixed-Edge selection has batch controls but cannot be dragged as one row.
function checkedGroupMove(placements,ids,primaryId,x,y,width,height,options,fontScale,snap,originRecords) {
    var selection=selectedModules(placements,ids),items=selection.items;
    function deny(message) {return {placements:placements,guides:[],rejected:message};}
    if(!items.length || selection.ids.indexOf(primaryId)<0 || items.some(function(p) {return !p;}))
        return deny("The selection changed. Select the modules again.");
    if(items.length===1)return checkedMove(placements,primaryId,x,y,width,height,options,fontScale,snap);
    if(items.some(function(p) {return p.locked;}))return deny("Unlock every selected module before dragging the group");
    var sourceEdge=items[0].edge;
    if(items.some(function(p) {return p.edge!==sourceEdge;}))return deny("Select modules on one Edge to drag together. Batch controls work across Edges.");
    var source=(originRecords || geometry(placements,width,height,options,fontScale)).filter(function(r) {return selection.ids.indexOf(r.id)>=0;})
        .sort(function(a,b) {return a.along-b.along || a.id.localeCompare(b.id);});
    if(source.length!==items.length || source.some(function(p) {return p.span<=0;}))
        return deny("Enable and show every selected module before dragging the group");
    var location=project(x,y,width,height,options?.dragEdge),horizontal=location.edge==="top" || location.edge==="bottom";
    var length=horizontal ? width : height;
    var candidate=placements.map(function(p) {
        if(selection.ids.indexOf(p.id)<0)return p;
        var next=Object.assign({},p,{edge:location.edge,alignment:"free",position:(source.findIndex(function(r) {return r.id===p.id;})+1)/(items.length+1)});
        if(hasExplicitRotation(p.rotation) || location.edge!==p.edge)next.rotation=effectiveRotation(p);
        return next;
    });
    var destination=geometry(candidate,width,height,options,fontScale);
    var offsets=[],cursor=0;
    for(var i=0;i<source.length;i++) {
        var record=destination.find(function(r) {return r.id===source[i].id;});
        if(!record)return deny("This Edge hides a selected module. Adjust its width or size first.");
        if(i)cursor+=Math.max(0,source[i].along-source[i-1].along-source[i-1].span);
        offsets.push({id:source[i].id,along:cursor,span:record.span});cursor+=record.span;
    }
    var bounds=destination.find(function(r) {return r.id===primaryId;});
    var low=bounds?.edgeStart ?? cornerInset(options,fontScale,length),high=bounds?.edgeEnd ?? length-low;
    if(cursor>high-low+1e-6)return deny("The selected group cannot fit on this Edge");
    var primary=offsets.find(function(p) {return p.id===primaryId;});
    var start=Math.max(low,Math.min(high-cursor,location.position*length-primary.along-primary.span/2)),guides=[];
    if(snap) {
        var targets=[{start:low,line:low,label:"Start"},{start:(length-cursor)/2,line:length/2,label:"Center"},
            {start:high-cursor,line:high,label:"End"}];
        var gap=bounded(options?.gap,8,0,32);
        geometry(placements.filter(function(p) {return selection.ids.indexOf(p.id)<0;}),width,height,options,fontScale)
            .filter(function(p) {return p.edge===location.edge;}).forEach(function(p) {
                targets.push({start:p.along-gap-cursor,line:p.along-gap,label:Math.round(gap)+" px gap"});
                targets.push({start:p.along+p.span+gap,line:p.along+p.span+gap,label:Math.round(gap)+" px gap"});
            });
        var target=targets.filter(function(t) {return t.start>=low && t.start+cursor<=high;})
            .sort(function(a,b) {return Math.abs(a.start-start)-Math.abs(b.start-start);})[0];
        if(target && Math.abs(target.start-start)<=10){start=target.start;guides=[{horizontal:horizontal,along:target.line,label:target.label}];}
    }
    // Fit the whole group into one free band rather than letting a neighbor
    // split its members during the normal collision pass. Keep every outsider's
    // placement/lock intent intact; reject if no contiguous band is available.
    var outsiders=geometry(placements.filter(function(p) {return selection.ids.indexOf(p.id)<0;}),width,height,options,fontScale)
        .filter(function(r) {return r.edge===location.edge&&!r.capacityConflict;})
        .sort(function(a,b) {return a.along-b.along;});
    var bands=[],cursorEnd=low,spacing=bounded(options?.gap,8,0,32);
    outsiders.forEach(function(r) {bands.push({start:cursorEnd,end:Math.max(cursorEnd,r.along-spacing)});cursorEnd=Math.max(cursorEnd,r.along+r.span+spacing);});
    bands.push({start:cursorEnd,end:high});
    var fits=bands.filter(function(b) {return b.end-b.start>=cursor-1e-7;})
        .map(function(b) {return Math.max(b.start,Math.min(b.end-cursor,start));})
        .sort(function(a,b) {return Math.abs(a-start)-Math.abs(b-start) || a-b;});
    if(!fits.length)return deny("The group is blocked here. Move it to free space or move modules separately.");
    if(Math.abs(fits[0]-start)>.05)guides=[];
    start=fits[0];
    candidate=normalize(candidate.map(function(p) {
        var offset=offsets.find(function(r) {return r.id===p.id;});
        return offset ? Object.assign({},p,{position:(start+offset.along+offset.span/2)/length}) : p;
    }),"top");
    var actual=geometry(candidate,width,height,options,fontScale),failures=conflicts(actual);
    if(failures.length)return deny(failures[0]);
    if(offsets.some(function(p) {
        var r=actual.find(function(r) {return r.id===p.id;});
        return !r || Math.abs(r.along-start-p.along)>.05 || Math.abs(r.span-p.span)>.05;
    }))return deny("The group is blocked here. Move it to free space or move modules separately.");
    return {placements:candidate,guides:guides,rejected:""};
}
function saveProfile(options, outputName, placements, gap, outputOnly, edgeSizes, singleModuleExpansion, size, edgeThicknesses, edgeWidthAffectsModules, edgeJoinModules, edgeModuleRadii, edgeRoundZeroCorners) {
    var normalized = normalize(placements,"top");
    var profiles = Array.from(options?.outputLayouts || []);
    var current = optionsForOutput(options,outputName);
    var expansion = edgeMap(singleModuleExpansion ?? current.singleModuleExpansion);
    var scale = bounded(size ?? current.size,1,.6,1.8);
    var thicknesses = edgeMap(edgeThicknesses ?? current.edgeThicknesses);
    var affects = edgeMap(edgeWidthAffectsModules ?? current.edgeWidthAffectsModules);
    var joins = edgeMap(edgeJoinModules ?? current.edgeJoinModules);
    var radii = edgeMap(edgeModuleRadii ?? current.edgeModuleRadii);
    var zeroCorners=edgeMap(edgeRoundZeroCorners ?? current.edgeRoundZeroCorners);
    if (outputOnly) {
        var existing = profiles.find(function(p) { return p.outputName===outputName; });
        profiles = profiles.filter(function(p) { return p.outputName!==outputName; });
        profiles.push(Object.assign({},existing,{outputName:outputName,placements:normalized,unifiedLaunchersConfigured:true,gap:bounded(gap,8,0,32),
            edgeSizes:edgeMap(edgeSizes ?? current.edgeSizes),singleModuleExpansion:expansion,size:scale,edgeThicknesses:thicknesses,edgeWidthAffectsModules:affects,edgeJoinModules:joins,edgeModuleRadii:radii,edgeRoundZeroCorners:zeroCorners}));
        return {"abyss.modules.outputLayouts":profiles};
    }
    return {"abyss.modules.configured":true,"abyss.modules.unifiedLaunchersConfigured":true,"abyss.modules.placements":normalized,
        "abyss.modules.gap":bounded(gap,8,0,32),"abyss.modules.outputLayouts":profiles.filter(function(p) { return p.outputName!==outputName; }),
        "abyss.modules.edgeSizes":edgeMap(edgeSizes ?? options?.edgeSizes),
        "abyss.modules.singleModuleExpansion":expansion,"abyss.modules.size":scale,
        "abyss.modules.edgeThicknesses":thicknesses,"abyss.modules.edgeWidthAffectsModules":affects,"abyss.modules.edgeJoinModules":joins,"abyss.modules.edgeModuleRadii":radii,"abyss.modules.edgeRoundZeroCorners":zeroCorners};
}
function stripDepth(placements, edge, options, fontScale) {
    var horizontal = edge === "top" || edge === "bottom";
    return placements.filter(function(p) { return p.enabled && p.edge===edge && p.detached!==true && p.cornerWrap!==true; }).reduce(function(depth,p) {
        var size = moduleSize(p,options);
        if (size <= 0) return depth;
        var measured = options?.extents?.[p.id];
        if (!options?.editing && Number.isFinite(measured) && measured <= 0) return depth;
        var rot = normalizeRotation(p.rotation,edge);
        var parallel = isParallelToEdge(edge,rot);
        var natural = Number.isFinite(measured) && !(options?.editing && measured<1) ? Math.max(0,measured)
            : extent(p.kind,!horizontal)*bounded(fontScale,1,.7,2);
        var crossBase = parallel ? 32*bounded(fontScale,1,.7,2)*size : natural*size;
        return Math.max(depth,crossBase*p.depth+16);
    },0);
}
function cornerWrapBandDepth(p, options, fontScale, minimum, sizeOverride) {
    var fs = bounded(fontScale, 1, 0.7, 2);
    var size = Number.isFinite(sizeOverride) ? sizeOverride : moduleSize(p, options);
    if (size <= 0) return 0;
    if (p.kind === "cava")
        return Math.max(14, Math.round(bounded(options?.cavaHeight, 22, 10, 30) * fs * size + 10));
    return Math.max(minimum || 0, Math.max(8, 32 * fs * size) + 16);
}
function modulePaintedDepth(p, edge, options, fontScale, thickness, minimum, attachedStripDepth, sizeOverride) {
    if (!p || !p.enabled) return 0;
    var size = Number.isFinite(sizeOverride) ? sizeOverride : moduleSize(p, options);
    if (size <= 0) return 0;
    var measured = options?.extents?.[p.id];
    if (!options?.editing && Number.isFinite(measured) && measured <= 0) return 0;
    var fs = bounded(fontScale, 1, .7, 2);
    if (p.cornerWrap === true) {
        var ce = cornerEdges(cornerWrapCorner(p));
        if (ce.horizontal !== edge && ce.vertical !== edge) return 0;
        if (p.detached === true) {
            var cwPadCross = Math.max(4, Math.round(5 * fs * size));
            var cwInnerT = p.kind === "cava"
                ? Math.max(8, (bounded(options?.cavaHeight, 22, 10, 30) + 10) * fs * size)
                : Math.max(8, 32 * fs * size);
            var cwOuterT = cwInnerT + cwPadCross * 2;
            var cwFloatOffset = detachedEdgeOffset(edge, options, fontScale, attachedStripDepth);
            return Math.ceil(cwFloatOffset + cwOuterT + 6);
        }
        return Math.ceil(cornerWrapBandDepth(p, options, fontScale, minimum, size));
    }
    if (p.edge !== edge) return 0;
    var unified = isUnifiedKind(p.kind);
    if (unified && unifiedLauncherMode(options, p.kind) !== "module") return 0;
    var horizontal = edge === "top" || edge === "bottom";
    var natural = p.detached === true
        ? detachedNaturalSpan(p, options, fs, horizontal)
        : (Number.isFinite(measured) && !(options?.editing && measured < 1)
            ? Math.max(0, measured)
            : extent(p.kind, !horizontal) * fs);
    var rot = normalizeRotation(p.rotation, edge);
    var parallel = isParallelToEdge(edge, rot);
    var cross = parallel ? 32 * fs * size : natural * size;
    var protrude = Math.max(0, Number(p.protrudeOffset) || 0);
    if (p.detached === true) {
        var along = parallel ? natural * size : 32 * fs * size;
        var outer = detachedOuterSize(p.kind, along, cross, parallel, fs, size);
        var offset = detachedEdgeOffset(edge, options, fontScale, attachedStripDepth);
        return Math.ceil(offset + outer.cross + 6 + protrude);
    }
    if (unified) {
        var pad = unifiedSurfacePad(p, options);
        var edgeFloor = edgeThickness(options, edge, thickness) + 4;
        return Math.ceil(Math.max(edgeFloor, cross + pad * 2) + protrude);
    }
    var depthMul = Number(p.depth) > 0 ? Number(p.depth) : 1;
    return Math.ceil(Math.max(minimum || 0, cross * depthMul + 16, cross + 16) + protrude);
}
function edgeInsetsForModules(placements, options, fontScale, thickness, minimum, reservation) {
    if (placements.length && options?._widthFrame)
        return Object.assign({},reservation ? options._widthFrame.reservationInsets : options._widthFrame.paintInsets);
    var insets = {};
    var wrapSizes = reservation ? resolveCornerWrapSizes(placements, options) : {};
    ["top","right","bottom","left"].forEach(function(edge) {
        insets[edge]=edgeThickness(options,edge,thickness);
        // A configured 0px Edge has no continuous paint strip. Its modules
        // already supply localSurfaces; only Wayland reservations span the
        // whole side to keep application windows clear of that foreground.
        if(!reservation && insets[edge]===0)return;
        // Tiny feature launchers, detached floating pills, and corner-wrapped
        // modules keep the painted edge strip thin; Wayland reservations still
        // protect them so application windows never overlap them.
        var enabled = placements.filter(function(p) {
            if (!p.enabled || p.edge!==edge || isUnifiedKind(p.kind)
                || p.detached===true || p.cornerWrap===true
                || moduleSize(p,options)<=0) return false;
            if (!options?.editing && effectiveModuleAutoHide(p, options?.legacyBarAutoHide))
                return false;
            var measured = options?.extents?.[p.id];
            return options?.editing || !Number.isFinite(measured) || measured > 0;
        });
        var attachedStrip = insets[edge];
        if (enabled.length && (options?.edgeWidthAffectsModules?.[edge]!==false
                && (enabled.length!==1 || options?.singleModuleExpansion?.[edge]!=="local")))
            attachedStrip = Math.max(attachedStrip, minimum, stripDepth(enabled,edge,options,fontScale));
        if (enabled.length && (reservation || (options?.edgeWidthAffectsModules?.[edge]!==false
                && (enabled.length!==1 || options?.singleModuleExpansion?.[edge]!=="local"))))
            insets[edge] = Math.max(insets[edge],minimum,stripDepth(enabled,edge,options,fontScale));
        if (reservation) {
            placements.forEach(function(p) {
                if (!options?.editing && effectiveModuleAutoHide(p, options?.legacyBarAutoHide)) {
                    if (!effectiveModuleAutoHidePushWindows(p, options?.legacyBarAutoHidePushWindows))
                        return;
                    if (!options?.autoHideRevealedById?.[p.id])
                        return;
                }
                var painted = modulePaintedDepth(p, edge, options, fontScale, thickness, minimum, attachedStrip, wrapSizes[p.id]);
                if (painted > insets[edge])
                    insets[edge] = painted;
            });
        }
    });
    return insets;
}
function localSurfaces(records, width, height, options, fontScale, minimum) {
    records=records.filter(function(p) {return !p.capacityConflict && p.detached !== true && (!isUnifiedKind(p.kind) || options?.editing || unifiedLauncherMode(options,p.kind)==="module");});
    function revealProgressFor(p) {
        if (options?.editing || !effectiveModuleAutoHide(p, options?.legacyBarAutoHide))
            return 1;
        if (!options?.revealProgressById)
            return 1;
        var raw = options.revealProgressById[p.id];
        if (raw === undefined || raw === null)
            return options?.autoHideRevealedById?.[p.id] ? 1 : 0;
        return bounded(raw, 1, 0, 1);
    }
    var cornerWrapSurfaces = [];
    records.forEach(function(p) {
        if (p.cornerWrap !== true) return;
        var isAutoHidden = !options?.editing && effectiveModuleAutoHide(p, options?.legacyBarAutoHide);
        var rev = revealProgressFor(p);
        if (rev <= 0.001) return;
        var ce = cornerEdges(p.wrapCorner || cornerWrapCorner(p));
        var isCava = p.kind === "cava";
        var pad = isCava ? 4 : 8;
        var bandDepth = cornerWrapBandDepth(p, options, fontScale, minimum, p.cornerWrapSize);
        var armH = (p.wrapArmH || 96) + pad * 2;
        var armV = (p.wrapArmV || 96) + pad * 2;
        // Shift far enough past the screen edge at rev -> 0 so AbyssField's
        // smooth-min connectionDepth + perimeterRadius support produces 0px
        // pop-in/pop-out and slides smoothly from/to completely off-screen.
        var cornerHidePad = Math.max(48, Math.round(bounded(options?.cornerRadius, 28, 12, 64) + 28));
        var hideShift = rev < 0.999 ? (1 - rev) * (bandDepth + cornerHidePad) : 0;
        var shiftX = ce.vertical === "left" ? -hideShift : hideShift;
        var shiftY = ce.horizontal === "top" ? -hideShift : hideShift;
        var hSurface = ce.horizontal === "top"
            ? {x: (ce.hStart ? -50 : width - armH) + shiftX, y: -50 + shiftY, width: armH + 50, height: bandDepth + 50}
            : {x: (ce.hStart ? -50 : width - armH) + shiftX, y: height - bandDepth + shiftY, width: armH + 50, height: bandDepth + 50};
        var vSurface = ce.vertical === "left"
            ? {x: -50 + shiftX, y: (ce.vStart ? -50 : height - armV) + shiftY, width: bandDepth + 50, height: armV + 50}
            : {x: width - bandDepth + shiftX, y: (ce.vStart ? -50 : height - armV) + shiftY, width: bandDepth + 50, height: armV + 50};
        var defaultTipR = Math.round(bounded(options?.cornerRadius, 28, 12, 64) * 0.68);
        var hRadius = options?.edgeModuleRadii?.[ce.horizontal];
        var vRadius = options?.edgeModuleRadii?.[ce.vertical];
        var rawHRad = (Number.isFinite(Number(hRadius)) && Number(hRadius) >= 0) ? bounded(hRadius, 0, 0, 64) : defaultTipR;
        var rawVRad = (Number.isFinite(Number(vRadius)) && Number(vRadius) >= 0) ? bounded(vRadius, 0, 0, 64) : defaultTipR;
        var maxTipH = Math.max(8, Math.floor((armH - bandDepth) * 0.62));
        var maxTipV = Math.max(8, Math.floor((armV - bandDepth) * 0.62));
        var hRec = {ownerId: p.id, kind: p.kind, edge: ce.horizontal, surface: hSurface, content: p.wrapHorizontalRect || p.content,
            span: armH, along: ce.hStart ? 0 : width - armH, depth: bandDepth * rev, progress: rev, mass: 1, cornerWrapArm: true,
            autoHide: isAutoHidden,
            radius: Math.min(rawHRad, maxTipH)};
        var vRec = {ownerId: p.id, kind: p.kind, edge: ce.vertical, surface: vSurface, content: p.wrapVerticalRect || p.content,
            span: armV, along: ce.vStart ? 0 : height - armV, depth: bandDepth * rev, progress: rev, mass: 1, cornerWrapArm: true,
            autoHide: isAutoHidden,
            radius: Math.min(rawVRad, maxTipV)};
        cornerWrapSurfaces.push(hRec, vRec);
    });
    var linearRecords = records.filter(function(p) { return p.cornerWrap !== true; });
    var surfaces=linearRecords.filter(function(p) {
        return isUnifiedKind(p.kind) || edgeThickness(options,p.edge)===0 || (!options?.editing && effectiveModuleAutoHide(p, options?.legacyBarAutoHide)) || Number(p.protrudeOffset)>.5 || options?.edgeWidthAffectsModules?.[p.edge]===false || options?.singleModuleExpansion?.[p.edge]==="local"
            && linearRecords.filter(function(other) { return other.edge===p.edge && !isUnifiedKind(other.kind); }).length===1;
    }).filter(function(p) {
        return revealProgressFor(p) > 0.001;
    }).map(function(p) {
        // Geometry records express depth in pixels, unlike placement depth's
        // multiplier. Derive the paint extent from the packed foreground so
        // resizing unified launchers scales both their icon and local bump.
        var isAutoHidden = !options?.editing && effectiveModuleAutoHide(p, options?.legacyBarAutoHide);
        var rev = revealProgressFor(p);
        var unified = isUnifiedKind(p.kind);
        var isCava = p.kind === "cava";
        var fs = bounded(fontScale, 1, 0.7, 2);
        var protrude = Math.max(0, Number(p.protrudeOffset) || 0);
        var rawCross = p.vertical ? p.content.width : p.content.height;
        var cavaParallel = isCava ? isParallelToEdge(p.edge, normalizeRotation(p.rotation, p.edge)) : true;
        var cavaSidebarProtruding = isCava && cavaParallel && protrude > 0.5;
        var pad = isCava ? (cavaSidebarProtruding ? 2 : 4) : (unified ? unifiedSurfacePad(p, options) : 8);
        var cross = (isCava && cavaParallel)
            ? Math.min(rawCross, (bounded(options?.cavaHeight, 22, 10, 30) + (cavaSidebarProtruding ? 4 : 0)) * fs * moduleSize(p, options))
            : rawCross;
        var edgeFloor = unified ? edgeThickness(options, p.edge) + 4
            : (isCava ? Math.max(edgeThickness(options, p.edge), cavaSidebarProtruding ? 12 : 14) : minimum);
        var fullDepth = cavaSidebarProtruding
            ? Math.max(edgeFloor, cross + pad * 2) + protrude
            : ((isCava && cavaParallel)
                ? Math.max(edgeFloor, Math.ceil(8 + (rawCross + cross) * 0.5 + 5)) + protrude
                : Math.max(edgeFloor, cross + (isCava ? 16 : pad * 2)) + protrude);
        var depth = isAutoHidden ? (fullDepth * rev) : fullDepth;
        // Slide auto-hidden linear surfaces smoothly past AbyssField's fillet
        // support so they never pop into/out of existence at rev ~ 0.001.
        var linearHideShift = (isAutoHidden && rev < 0.999) ? (1 - rev) * (fullDepth + 48) : 0;
        var effDepth = isAutoHidden ? fullDepth : depth;
        var surface = p.edge==="top" ? {x:p.along-pad,y:-50-linearHideShift,width:p.span+pad*2,height:effDepth+50}
            : p.edge==="bottom" ? {x:p.along-pad,y:height-effDepth+linearHideShift,width:p.span+pad*2,height:effDepth+50}
            : p.edge==="left" ? {x:-50-linearHideShift,y:p.along-pad,width:effDepth+50,height:p.span+pad*2}
            : {x:width-effDepth+linearHideShift,y:p.along-pad,width:effDepth+50,height:p.span+pad*2};
        var along=p.along,span=p.span;
        var corner=p.joinCorner ? cornerForModule(linearRecords,p.id,width,height) : "";
        if(corner) {
            var horizontal=p.edge==="top" || p.edge==="bottom";
            var length=horizontal ? width : height;
            var start=corner==="left" || corner==="top";
            if(horizontal) {
                if(start) { surface.width+=surface.x+50;surface.x=-50; }
                else surface.width=width+50-surface.x;
            } else {
                if(start) { surface.height+=surface.y+50;surface.y=-50; }
                else surface.height=height+50-surface.y;
            }
            span=start ? p.along+p.span : length-p.along;
            along=start ? 0 : p.along;
        }
        var record={kind:p.kind,edge:p.edge,surface:surface,content:p.content,span:span,along:along,depth:depth,progress:rev,mass:1,autoHide:isAutoHidden,ownerId:p.id};
        var radius=options?.edgeModuleRadii?.[p.edge];
        if((options?.edgeWidthAffectsModules?.[p.edge]===false || edgeThickness(options,p.edge)===0) && Number.isFinite(Number(radius)) && Number(radius)>=0)
            record.radius=bounded(radius,0,0,64);
        else if(unified && depth < minimum)
            record.radius=Math.max(4,Math.round(depth * 0.42));
        return record;
    });
    var edgeOrder = { top: 0, right: 1, bottom: 2, left: 3 };
    surfaces.sort(function(a, b) {
        return (edgeOrder[a.edge] ?? 9) - (edgeOrder[b.edge] ?? 9)
            || a.along - b.along
            || String(a.ownerId || a.kind || "").localeCompare(String(b.ownerId || b.kind || ""));
    });
    var result=[],nearby=bounded(options?.gap,8,0,32)+16;
    surfaces.forEach(function(record) {
        var previous=result[result.length-1];
        if((options?.edgeWidthAffectsModules?.[record.edge]===false || edgeThickness(options,record.edge)===0) && options?.edgeJoinModules?.[record.edge]===true
                && previous?.edge===record.edge
                && !previous.autoHide && !record.autoHide
                && Math.abs((previous.progress ?? 1) - (record.progress ?? 1)) < 0.001
                && record.along-previous.along-previous.span<=nearby) {
            // Only paint is joined. Packed module items and their input bounds
            // keep their identities and dimensions, including mixed depths.
            previous.span=Math.max(previous.span,record.along+record.span-previous.along);
            previous.depth=Math.max(previous.depth,record.depth);
            var a=previous.surface,b=record.surface;
            var x=Math.min(a.x,b.x),y=Math.min(a.y,b.y);
            previous.surface={x:x,y:y,width:Math.max(a.x+a.width,b.x+b.width)-x,height:Math.max(a.y+a.height,b.y+b.height)-y};
        } else result.push(record);
    });
    // Weld nearby joined linear strips seamlessly onto matching corner-wrap arms.
    var remaining = [];
    result.forEach(function(record) {
        var allowJoin = !record.autoHide
            && (options?.edgeWidthAffectsModules?.[record.edge]===false || edgeThickness(options,record.edge)===0)
            && options?.edgeJoinModules?.[record.edge]===true;
        var arm = allowJoin ? cornerWrapSurfaces.find(function(cw) {
            if (!cw || cw.cornerWrapArm !== true || cw.edge !== record.edge || cw.autoHide) return false;
            var gapA = record.along - (cw.along + cw.span);
            var gapB = cw.along - (record.along + record.span);
            return (record.along >= cw.along - 4 && gapA <= nearby)
                || (cw.along >= record.along - 4 && gapB <= nearby);
        }) : null;
        if (arm) {
            var newAlong = Math.min(arm.along, record.along);
            arm.span = Math.max(arm.along + arm.span, record.along + record.span) - newAlong;
            arm.along = newAlong;
            arm.depth = Math.max(arm.depth, record.depth);
            var sa = arm.surface, sb = record.surface;
            var sx = Math.min(sa.x, sb.x), sy = Math.min(sa.y, sb.y);
            arm.surface = {x: sx, y: sy, width: Math.max(sa.x + sa.width, sb.x + sb.width) - sx, height: Math.max(sa.y + sa.height, sb.y + sb.height) - sy};
            var rawEdgeRad = (Number.isFinite(Number(record.radius)) && Number(record.radius) >= 0)
                ? bounded(record.radius, 0, 0, 64)
                : Math.round(bounded(options?.cornerRadius, 28, 12, 64) * 0.68);
            arm.radius = Math.min(rawEdgeRad, Math.max(8, Math.floor((arm.span - arm.depth) * 0.62)));
        } else {
            remaining.push(record);
        }
    });
    return cornerWrapSurfaces.concat(remaining);
}
function clearanceInsets(insets, localRecords, edge, along, span, popupOwnerKind) {
    var result=Object.assign({},insets);
    localRecords.forEach(function(record) {
        // A popup must not clear its OWN localized launcher: that creates
        // a ~48px blank bridge beside the mature panel on either corner.
        // Other, unrelated module surfaces remain respected.
        if (popupOwnerKind && record.kind===popupOwnerKind) return;
        if(record.edge===edge && record.along-8<along+span && record.along+record.span+8>along)
            result[edge]=Math.max(result[edge],record.depth);
    });
    return result;
}
function detachedClearanceRecords(records, width, height) {
    var out = [];
    Array.from(records || []).forEach(function(p) {
        if (!p || p.capacityConflict || p.detached !== true || !p.content) return;
        if (p.cornerWrap === true) {
            var ce = cornerEdges(p.wrapCorner || cornerWrapCorner(p));
            var hRect = p.wrapHorizontalRect;
            if (hRect && hRect.width > 0 && hRect.height > 0) {
                var hDepth = ce.horizontal === "top" ? (hRect.y + hRect.height) : (height - hRect.y);
                if (hDepth > 0) {
                    out.push({
                        kind: "",
                        ownerKind: p.kind,
                        edge: ce.horizontal,
                        along: hRect.x,
                        span: hRect.width,
                        depth: Math.ceil(hDepth + 6),
                        detachedClearance: true
                    });
                }
            }
            var vRect = p.wrapVerticalRect;
            if (vRect && vRect.width > 0 && vRect.height > 0) {
                var vDepth = ce.vertical === "left" ? (vRect.x + vRect.width) : (width - vRect.x);
                if (vDepth > 0) {
                    out.push({
                        kind: "",
                        ownerKind: p.kind,
                        edge: ce.vertical,
                        along: vRect.y,
                        span: vRect.height,
                        depth: Math.ceil(vDepth + 6),
                        detachedClearance: true
                    });
                }
            }
            return;
        }
        var c = p.content;
        if (!(c.width > 0 && c.height > 0)) return;
        var innerDepth = p.edge === "top" ? (c.y + c.height)
            : p.edge === "bottom" ? (height - c.y)
            : p.edge === "left" ? (c.x + c.width)
            : (width - c.x);
        if (!(innerDepth > 0)) return;
        out.push({
            kind: "",
            ownerKind: p.kind,
            edge: p.edge,
            along: p.along,
            span: p.span,
            depth: Math.ceil(innerDepth + 6),
            detachedClearance: true
        });
    });
    return out;
}
// Solve contiguous unlocked groups in the free intervals between immutable
// reservations. A bounded dynamic program preserves their relative order and
// chooses the closest feasible full-size packing, without automatic shrinking.
function packLockedEdge(list,sizes,length,gap,options,horizontal,low,high) {
    low=low ?? 0;high=high ?? length;
    var usable=Math.max(0,high-low);
    function record(p,start,span,scale) {
        return Object.assign({},p,{along:start,span:span,layoutScale:scale,vertical:!horizontal,
            depth:bounded(options?.depth,36,22,64)*p.depth,
            compact:p.compact});
    }
    var locked=[],free=[],boundaryAdapted=false;
    var lockIndices=list.map(function(p,i) {return p.locked ? i : -1;}).filter(function(i) {return i>=0;});
    var firstLockIdx=lockIndices.length ? lockIndices[0] : -1;
    var lastLockIdx=lockIndices.length ? lockIndices[lockIndices.length-1] : -1;
    list.forEach(function(p,i) {
        if(p.locked) {
            var scale=bounded(p.lockScale,1,.01,1),span=sizes[i]*scale;
            var anchor=bounded(p.lockPosition,p.position,0,1);
            var raw=anchor*length-span/2;
            if(i===firstLockIdx && p.joinCorner && anchor<.05) {
                if(Math.abs(raw-low)>1e-7)boundaryAdapted=true;
                raw=low;
            } else if(i===lastLockIdx && p.joinCorner && anchor>.95) {
                if(Math.abs(raw-(high-span))>1e-7)boundaryAdapted=true;
                raw=high-span;
            }
            var clamped= usable>=span ? Math.max(low,Math.min(high-span,raw)) : raw;
            if(Math.abs(clamped-raw)>1e-7)boundaryAdapted=true;
            locked.push(record(p,clamped,span,scale));
        } else free.push({p:p,size:sizes[i],center:p.position*length});
    });
    locked.sort(function(a,b) {return a.along-b.along || a.id.localeCompare(b.id);});
    var lockedSpan=locked.reduce(function(sum,p) {return sum+p.span;},0);
    if(lockedSpan<=usable+1e-7) {
        var fwd=low;
        for(var j=0;j<locked.length;j++) {
            if(locked[j].along<fwd-1e-7){locked[j].along=fwd;boundaryAdapted=true;}
            fwd=locked[j].along+locked[j].span;
        }
        var bwd=high;
        for(var k=locked.length-1;k>=0;k--) {
            if(locked[k].along+locked[k].span>bwd+1e-7){locked[k].along=Math.max(low,bwd-locked[k].span);boundaryAdapted=true;}
            bwd=locked[k].along;
        }
    }
    var edgeName=list[0]?.edge || "top";
    var edgeScaleFactor=edgeSize(options,edgeName)*(options?.edgeWidthAffectsModules?.[edgeName]===false
        ? bounded(options?.edgeThickness,16,10,40)/16 : edgeThickness(options,edgeName)/16)*bounded(options?.size,1,.6,1.8);
    var hasEdgeCustomization=edgeThickness(options,edgeName)!==16
        || bounded(options?.edgeThickness,16,0,40)!==16
        || Math.abs(edgeSize(options,edgeName)-1)>1e-6
        || Math.abs(bounded(options?.size,1,.6,1.8)-1)>1e-6
        || Math.abs(bounded(options?.cornerRadius,28,0,80)-28)>1e-6
        || (Number.isFinite(Number(options?.edgeModuleRadii?.[edgeName])) && Number(options.edgeModuleRadii[edgeName])>=0);
    var rawTotal=list.reduce(function(sum,p,i) {
        return sum+sizes[i]*(p.locked ? bounded(p.lockScale,1,.01,1) : 1);
    },0);
    var baseTotal=rawTotal/Math.max(1,edgeScaleFactor);
    var flexibleEdge=boundaryAdapted || !options?.editing || hasEdgeCustomization;
    var allowFitScale=!options?.editing || (edgeScaleFactor>1+1e-6 && baseTotal<=usable+1e-7);
    var lockBoundsError="";
    var end=low-gap;
    for(var i=0;i<locked.length;i++) {
        var own=locked[i];
        if(own.along<low-1e-7 || own.along+own.span>high+1e-7) {
            lockBoundsError="A locked module no longer fits this output. Undo the size change or unlock it.";
            break;
        }
        if(own.along<end-1e-7) {
            lockBoundsError="Locked modules overlap at this size. Undo the size change or unlock them.";
            break;
        }
        if(i>0)gap=Math.min(gap,Math.max(0,own.along-end));
        end=own.along+own.span;
    }
    if(lockBoundsError && !allowFitScale)return {error:lockBoundsError};
    function solveFree(useGap) {
        if(lockBoundsError)return null;
        var freeItems=free.map(function(item) {return Object.assign({},item);});
        ["start","center","end"].forEach(function(alignment) {
            var group=freeItems.filter(function(item) {return item.p.alignment===alignment;});
            var span=group.reduce(function(sum,item) {return sum+item.size;},0)+Math.max(0,group.length-1)*useGap;
            var cursor=alignment==="start" ? low : alignment==="end" ? high-span : (length-span)/2;
            group.forEach(function(item) {item.center=cursor+item.size/2;cursor+=item.size+useGap;});
        });
        freeItems.sort(function(a,b) {return a.center-b.center || a.p.id.localeCompare(b.p.id);});
        var intervals=[],cursor=low;
        locked.forEach(function(p) {intervals.push({start:cursor,end:Math.max(cursor,p.along-useGap)});cursor=p.along+p.span+useGap;});
        intervals.push({start:Math.min(high,cursor),end:high});
        function pack(start,count,interval) {
            if(!count)return {records:[],cost:0};
            var group=freeItems.slice(start,start+count),total=group.reduce(function(sum,p) {return sum+p.size;},0);
            var available=interval.end-interval.start-useGap*(count-1);
            if(available<total-1e-7)return null;
            var scale=1;
            var cursor=interval.start;
            var records=group.map(function(item) {
                var span=item.size*scale,start=Math.max(cursor,item.center-span/2);
                cursor=start+span+useGap;return record(item.p,start,span,scale);
            });
            var end=interval.end,cost=0;
            for(var i=records.length-1;i>=0;i--) {
                var p=records[i];p.along=Math.max(interval.start,Math.min(p.along,end-p.span));end=p.along-useGap;
                cost+=Math.abs(p.along+p.span/2-group[i].center);
            }
            return {records:records,cost:cost};
        }
        var states=[{cost:0,records:[]}];
        intervals.forEach(function(interval) {
            var next=[];
            states.forEach(function(state,used) {
                for(var count=0;count<=freeItems.length-used;count++) {
                    var candidate=pack(used,count,interval);
                    if(!candidate)break;
                    var at=used+count,cost=state.cost+candidate.cost;
                    if(!next[at] || cost<next[at].cost-1e-7)next[at]={cost:cost,records:state.records.concat(candidate.records)};
                }
            });
            states=next;
        });
        return states[freeItems.length] ? locked.concat(states[freeItems.length].records).sort(function(a,b) {return a.along-b.along || a.id.localeCompare(b.id);}) : null;
    }
    var solved=solveFree(gap);
    if(solved)return {records:solved};
    if(flexibleEdge && usable>0) {
        var reducedGap=solveFree(0);
        if(reducedGap)return {records:reducedGap};
        var rawTotal=list.reduce(function(sum,p,i) {
            return sum+sizes[i]*(p.locked ? bounded(p.lockScale,1,.01,1) : 1);
        },0);
        if(rawTotal>0 && (rawTotal<=usable+1e-7 || allowFitScale)) {
            var minGap=list.length>1 ? Math.min(gap,Math.max(0,(usable-rawTotal)/(list.length-1))) : 0;
            var fitScale=rawTotal+minGap*Math.max(0,list.length-1)>usable
                ? Math.max(.05,(usable-Math.min(gap,2)*Math.max(0,list.length-1))/rawTotal) : 1;
            var flexGap=list.length>1 ? Math.min(gap,Math.max(0,(usable-rawTotal*fitScale)/(list.length-1))) : 0;
            var entries=list.map(function(p,i) {
                var itemScale=(p.locked ? bounded(p.lockScale,1,.01,1) : 1)*fitScale;
                var span=sizes[i]*itemScale;
                var anchor=p.locked ? bounded(p.lockPosition,p.position,0,1) : p.position;
                var target=anchor*length-span/2;
                if(p.locked && i===firstLockIdx && (p.alignment==="start" || (p.joinCorner && anchor<.2)))target=low;
                else if(p.locked && i===lastLockIdx && (p.alignment==="end" || (p.joinCorner && anchor>.8)))target=high-span;
                return {p:p,span:span,scale:itemScale,target:Math.max(low,Math.min(high-span,target))};
            }).sort(function(a,b) {return a.target-b.target || a.p.id.localeCompare(b.p.id);});
            var cur=low;
            var flexRecords=entries.map(function(e) {
                var start=Math.max(cur,e.target);
                cur=start+e.span+flexGap;
                return record(e.p,start,e.span,e.scale);
            });
            var lim=high;
            for(var m=flexRecords.length-1;m>=0;m--) {
                flexRecords[m].along=Math.max(low,Math.min(flexRecords[m].along,lim-flexRecords[m].span));
                lim=flexRecords[m].along-flexGap;
            }
            return {records:flexRecords};
        }
    }
    return {error:"Not enough space around locked modules. Undo this change or unlock a module."};
}
function packCornerWrapRecords(placements, width, height, options, fontScale, bounds) {
    var result = [];
    var gap = bounded(options?.gap, 8, 0, 32);
    var cornerOwners = {};
    var cornerList = placements.filter(function(p) {
        if (!p.enabled || p.cornerWrap !== true || moduleSize(p, options) <= 0) return false;
        var measured = options?.extents?.[p.id];
        return options?.editing || !Number.isFinite(measured) || measured > 0;
    });
    cornerList.forEach(function(p) {
        var corner = cornerWrapCorner(p);
        cornerOwners[corner] = (cornerOwners[corner] || 0) + 1;
    });
    var wrapSizes = resolveCornerWrapSizes(cornerList, options);
    cornerList.forEach(function(p) {
        var corner = cornerWrapCorner(p);
        var ce = cornerEdges(corner);
        var wrapSize = wrapSizes[p.id];
        var isDetached = p.detached === true;
        var insetXOverride = isDetached
            ? detachedEdgeOffset(ce.vertical, options, fontScale, attachedStripDepthForEdge(placements, ce.vertical, options, fontScale))
            : undefined;
        var insetYOverride = isDetached
            ? detachedEdgeOffset(ce.horizontal, options, fontScale, attachedStripDepthForEdge(placements, ce.horizontal, options, fontScale))
            : undefined;
        var m = cornerWrapMetrics(p, width, height, options, fontScale, wrapSize, insetXOverride, insetYOverride);
        var insetX = m.insetX, insetY = m.insetY, armH = m.armH, armV = m.armV, thickness = m.thickness;
        var content, hRect, vRect;
        if (corner === "topLeft") {
            content = { x: insetX, y: insetY, width: armH, height: armV };
            hRect = { x: insetX, y: insetY, width: armH, height: thickness };
            vRect = { x: insetX, y: insetY, width: thickness, height: armV };
        } else if (corner === "topRight") {
            content = { x: width - insetX - armH, y: insetY, width: armH, height: armV };
            hRect = { x: width - insetX - armH, y: insetY, width: armH, height: thickness };
            vRect = { x: width - insetX - thickness, y: insetY, width: thickness, height: armV };
        } else if (corner === "bottomLeft") {
            content = { x: insetX, y: height - insetY - armV, width: armH, height: armV };
            hRect = { x: insetX, y: height - insetY - thickness, width: armH, height: thickness };
            vRect = { x: insetX, y: height - insetY - armV, width: thickness, height: armV };
        } else {
            content = { x: width - insetX - armH, y: height - insetY - armV, width: armH, height: armV };
            hRect = { x: width - insetX - armH, y: height - insetY - thickness, width: armH, height: thickness };
            vRect = { x: width - insetX - thickness, y: height - insetY - armV, width: thickness, height: armV };
        }
        var horizontal = p.edge === "top" || p.edge === "bottom";
        var rec = Object.assign({}, p, {
            cornerWrap: true,
            cornerWrapSize: wrapSize,
            wrapCorner: corner,
            wrapThickness: thickness,
            wrapInnerThickness: m.innerThickness,
            wrapPadCross: m.padCross,
            wrapInsetX: insetX,
            wrapInsetY: insetY,
            wrapArmH: armH,
            wrapArmV: armV,
            wrapArcRadius: m.arcRadius,
            wrapHorizontalRect: hRect,
            wrapVerticalRect: vRect,
            vertical: !horizontal,
            along: horizontal ? content.x : content.y,
            span: horizontal ? armH : armV,
            designSpan: m.designSpan,
            designCross: thickness,
            depth: thickness,
            edgeStart: horizontal ? insetX : insetY,
            edgeEnd: (horizontal ? width - insetX : height - insetY),
            content: content
        });
        if (isDetached) {
            rec.detached = true;
            rec.detachedShape = "cornerWrap";
        }
        if (cornerOwners[corner] > 1) {
            rec.capacityConflict = "Only one corner-wrapped module can occupy each corner";
        } else if (bounds) {
            var hReserve = insetX + armH + gap;
            var vReserve = insetY + armV + gap;
            if (hReserve > bounds[ce.horizontal][ce.hStart ? "start" : "end"])
                bounds[ce.horizontal][ce.hStart ? "start" : "end"] = hReserve;
            if (vReserve > bounds[ce.vertical][ce.vStart ? "start" : "end"])
                bounds[ce.vertical][ce.vStart ? "start" : "end"] = vReserve;
        }
        result.push(rec);
    });
    return result;
}
function packGeometry(placements, width, height, options, fontScale, bounds) {
    var result = [];
    ["top","right","bottom","left"].forEach(function(edge) {
        var horizontal = edge === "top" || edge === "bottom";
        var length = horizontal ? width : height;
        var low=bounds[edge].start,high=length-bounds[edge].end;
        var gap = bounded(options?.gap,8,0,32);
        var fs = bounded(fontScale,1,0.7,2);
        // A measured empty module must not keep a zero-span placement:
        // even a zero-sized record consumes gaps and can leave a tiny
        // deformation at Screen Edges. Preserve edit-mode placeholders.
        var list = placements.filter(function(p) {
            if (!p.enabled || p.edge !== edge || p.cornerWrap === true || moduleSize(p,options) <= 0) return false;
            var measured = options?.extents?.[p.id];
            return options?.editing || !Number.isFinite(measured) || measured > 0;
        })
            .sort(function(a,b) { return a.position-b.position || a.id.localeCompare(b.id); });
        var hasDetached = list.some(function(p) { return p.detached === true; });
        var attachedStripDepth = 0;
        if (hasDetached && edgeThickness(options, edge) > 0 && options?.edgeWidthAffectsModules?.[edge] !== false) {
            var attachedEnabled = list.filter(function(p) {
                return p.detached !== true && !isUnifiedKind(p.kind)
                    && (options?.editing || !effectiveModuleAutoHide(p, options?.legacyBarAutoHide));
            });
            if (attachedEnabled.length > 0 && (attachedEnabled.length !== 1 || options?.singleModuleExpansion?.[edge] !== "local"))
                attachedStripDepth = Math.max(edgeThickness(options, edge), stripDepth(attachedEnabled, edge, options, fontScale));
        }
        var metrics = list.map(function(p) {
            var measured = options?.extents?.[p.id];
            var natural = p.detached === true
                ? detachedNaturalSpan(p, options, fs, horizontal)
                : (Number.isFinite(measured) && !(options?.editing && measured<1) ? Math.max(0,measured)
                    : extent(p.kind,!horizontal)*fs);
            var size = moduleSize(p,options);
            var designSpan = natural*size;
            var designCross = 32*fs*size;
            var rot = normalizeRotation(p.rotation,edge);
            var parallel = isParallelToEdge(edge,rot);
            var rawAlong = parallel ? designSpan : designCross;
            var rawCross = parallel ? designCross : designSpan;
            if (p.detached === true) {
                var outer = detachedOuterSize(p.kind, rawAlong, rawCross, parallel, fs, size);
                return {
                    designSpan: designSpan,
                    designCross: designCross,
                    innerAlong: rawAlong,
                    innerCross: rawCross,
                    detached: true,
                    detachedShape: outer.shape,
                    rotation: rot,
                    parallel: parallel,
                    alongSize: outer.along,
                    crossSize: outer.cross
                };
            }
            return {
                designSpan: designSpan,
                designCross: designCross,
                rotation: rot,
                parallel: parallel,
                alongSize: rawAlong,
                crossSize: rawCross
            };
        });
        var sizes = metrics.map(function(m) { return m.alongSize; });
        var total = sizes.reduce(function(sum,n) { return sum+n; },0);
        if (!list.length || length < 1) return;
        // Capacity is an explicit placement constraint, never a font/icon
        // scaling policy. A failed layout preserves its saved placements.
        var scale = 1;
        var capacityError=total+gap*(list.length-1)>high-low+1e-7
            ? "Not enough space on this Edge. Move a module or choose a smaller size." : "";
        var lockedResult=list.some(function(p) {return p.locked;}) ? packLockedEdge(list,sizes,length,gap,options,horizontal,low,high) : null;
        if(lockedResult?.records)capacityError="";
        var records=lockedResult?.records;
        if(!records) {
        // Each aligned group keeps its internal order; free placements keep their
        // requested position. Resolve collisions once across the entire edge.
        var targets = list.map(function(p,index) { return p.position*length-sizes[index]*scale/2; });
        ["start","center","end"].forEach(function(alignment) {
            var indices = list.map(function(p,i) { return p.alignment===alignment ? i : -1; })
                .filter(function(i) { return i>=0; })
                .sort(function(a,b) { return list[a].position - list[b].position || a - b; });
            var groupSpan = indices.reduce(function(sum,i) { return sum+sizes[i]*scale; },0)+Math.max(0,indices.length-1)*gap;
            var start = alignment==="start" ? low : alignment==="end" ? high-groupSpan : (length-groupSpan)/2;
            indices.forEach(function(i) { targets[i]=start;start+=sizes[i]*scale+gap; });
        });
        var order = list.map(function(p,index) { return {placement:p,index:index}; }).sort(function(a,b) {
            return targets[a.index]-targets[b.index] || a.placement.id.localeCompare(b.placement.id);
        });
        var cursor = low;
        records = order.map(function(entry) {
            var p=entry.placement,index=entry.index;
            var size = sizes[index]*scale;
            var start = Math.max(cursor,targets[index]);
            cursor = start+size+gap;
            return Object.assign({},p,{along:start,span:size,vertical:!horizontal,
                depth:bounded(options?.depth,36,22,64)*p.depth,
                compact:p.compact});
        });
        var end = high;
        for (var i=records.length-1;i>=0;i--) {
            records[i].along = Math.max(low,Math.min(records[i].along,end-records[i].span));
            end = records[i].along-gap;
        }
        // Infeasible output changes retain anchors/lock flags in saved data.
        // Reject the Edge as a whole with one repair notice, never silently
        // shrink, overlap or drop arbitrary members from the saved layout.
        if(lockedResult?.error)records=records.map(function(p) {return Object.assign({},p,{lockConflict:lockedResult.error});});
        }
        if(capacityError || lockedResult?.error)records=records.map(function(p) {
            return Object.assign({},p,{capacityConflict:capacityError || lockedResult.error});
        });
        records.forEach(function(p) {
            var m = metrics[list.findIndex(function(item) { return item.id === p.id; })];
            var itemScale = p.layoutScale ?? scale;
            p.edgeStart=low;p.edgeEnd=high;
            if (hasExplicitRotation(p.rotation)) p.rotation = m ? m.rotation : normalizeRotation(p.rotation,edge);
            var defaultCross = 32*fs*moduleSize(p,options)*itemScale;
            var cross = m ? m.crossSize*itemScale : defaultCross;
            if (m && !m.parallel) {
                p.designSpan = m.designSpan*itemScale;
                p.designCross = m.designCross*itemScale;
            }
            if (p.detached === true && m && m.detached) {
                var detachOff = detachedEdgeOffset(edge, options, fontScale, attachedStripDepth);
                p.detached = true;
                p.detachedShape = m.detachedShape;
                p.detachedRadius = Math.min(p.span, cross) * 0.5;
                p.innerSpan = m.innerAlong * itemScale;
                p.innerCross = m.innerCross * itemScale;
                p.designSpan = m.designSpan * itemScale;
                p.designCross = m.designCross * itemScale;
                p.detachOffset = detachOff;
                p.content = horizontal ? {x:p.along,y:edge==="top"?detachOff:height-detachOff-cross,width:p.span,height:cross}
                    : {x:edge==="left"?detachOff:width-detachOff-cross,y:p.along,width:cross,height:p.span};
            } else {
                var inset = isUnifiedKind(p.kind) ? unifiedSurfacePad(p, options) : 8;
                p.content = horizontal ? {x:p.along,y:edge==="top"?inset:height-inset-cross,width:p.span,height:cross}
                    : {x:edge==="left"?inset:width-inset-cross,y:p.along,width:cross,height:p.span};
            }
            result.push(p);
        });
    });
    return result;
}

// Rejected saved layouts keep every module in the editor inventory. A single
// exact input/paint footprint on the affected Edge opens that existing editor.
function capacityNotices(records,width,height,fontScale) {
    var result=[],seen={};
    records.forEach(function(p) {
        if(!p.capacityConflict || seen[p.edge])return;
        seen[p.edge]=true;
        var horizontal=p.edge==="top" || p.edge==="bottom",length=horizontal?width:height;
        var crossLength=horizontal?height:width;
        var size=Math.min(32*bounded(fontScale,1,.7,2),Math.max(1,length-16),Math.max(1,crossLength-16));
        var along=(length-size)/2,inset=Math.min(8,Math.max(0,(crossLength-size)/2));
        var content=horizontal?{x:along,y:p.edge==="top"?inset:height-inset-size,width:size,height:size}
            :{x:p.edge==="left"?inset:width-inset-size,y:along,width:size,height:size};
        result.push({id:"capacity_"+p.edge,edge:p.edge,vertical:!horizontal,along:along,span:size,
            content:content,customSize:true,size:1,joinCorner:false,message:p.capacityConflict});
    });
    return result;
}

// Only modules within a short distance of a physical corner offer a second weld.
function adjacentEdge(record,width,height) {
    if (!record) return "";
    var horizontal = record.edge === "top" || record.edge === "bottom";
    var length = horizontal ? width : height;
    var first = Math.max(0,record.along);
    var last = Math.max(0,length-record.along-record.span);
    if (Math.min(first,last)>160) return "";
    return horizontal ? (first<=last ? "left" : "right") : (first<=last ? "top" : "bottom");
}
// Only the visible end-most module can extend its local field to a corner.
// Foreground packing and popup anchors remain independent of this paint weld.
function cornerForModule(records,id,width,height) {
    var own=records.find(function(p) {return p.id===id && p.span>0;});
    if(!own || own.capacityConflict || own.detached === true || own.cornerWrap === true) return "";
    var corner=adjacentEdge(own,width,height);
    if(!corner) return "";
    var start=corner==="left" || corner==="top";
    var closer=records.some(function(p) {
        return p.id!==id && p.edge===own.edge && p.span>0
            && !p.capacityConflict && p.cornerWrap !== true && p.detached !== true
            && (start ? p.along<own.along : p.along+p.span>own.along+own.span);
    });
    return closer ? "" : corner;
}
function joinedCornerForModule(records, id, width, height, options) {
    var list = Array.from(records || []);
    if (!list.length || !id || !(width > 0) || !(height > 0)) return "";
    var own = list.find(function(p) { return p && p.id === id && p.span > 0; });
    if (!own || own.capacityConflict || own.detached === true) return "";
    if (own.cornerWrap === true) {
        var ceOwn = cornerEdges(own.wrapCorner || cornerWrapCorner(own));
        return (own.edge === "top" || own.edge === "bottom") ? ceOwn.vertical : ceOwn.horizontal;
    }
    var adj = adjacentEdge(own, width, height);
    if (own.joinCorner === true) return adj;
    var edge = own.edge;
    var joinEnabled = (options?.edgeWidthAffectsModules?.[edge] === false || edgeThickness(options, edge) === 0)
        && options?.edgeJoinModules?.[edge] === true;
    if (!joinEnabled) return "";
    if (!options?.editing && effectiveModuleAutoHide(own, options?.legacyBarAutoHide)) return "";
    var linearRecords = list.filter(function(p) {
        return p && !p.capacityConflict && p.detached !== true && p.cornerWrap !== true && p.span > 0
            && (!isUnifiedKind(p.kind) || options?.editing || unifiedLauncherMode(options, p.kind) === "module");
    });
    var sameEdge = linearRecords.filter(function(p) {
        if (p.edge !== edge) return false;
        return options?.editing || !effectiveModuleAutoHide(p, options?.legacyBarAutoHide);
    }).sort(function(a, b) {
        return a.along - b.along || String(a.id || "").localeCompare(String(b.id || ""));
    });
    if (!sameEdge.length) return "";
    var nearby = bounded(options?.gap, 8, 0, 32) + 16;
    var runs = [];
    sameEdge.forEach(function(rec) {
        var cur = runs[runs.length - 1];
        if (cur && rec.along - cur.endAlong <= nearby) {
            cur.endAlong = Math.max(cur.endAlong, rec.along + rec.span);
            cur.members.push(rec);
        } else {
            runs.push({
                first: rec,
                endAlong: rec.along + rec.span,
                members: [rec]
            });
        }
    });
    var strip = runs.find(function(run) {
        return run.members.some(function(m) { return m.id === id; });
    });
    if (!strip) return "";
    var firstMod = strip.first;
    var lastMod = strip.members.reduce(function(best, m) {
        return (m.along + m.span > best.along + best.span) ? m : best;
    }, strip.first);
    var horizontal = edge === "top" || edge === "bottom";
    var length = horizontal ? width : height;
    var startCorner = horizontal ? "left" : "top";
    var endCorner = horizontal ? "right" : "bottom";
    var startConnected = firstMod.joinCorner === true
        && cornerForModule(linearRecords, firstMod.id, width, height) === startCorner;
    var endConnected = lastMod.joinCorner === true
        && cornerForModule(linearRecords, lastMod.id, width, height) === endCorner;
    if (!startConnected || !endConnected) {
        list.forEach(function(cw) {
            if (!cw || cw.capacityConflict || cw.detached === true || cw.cornerWrap !== true) return;
            if (!options?.editing && effectiveModuleAutoHide(cw, options?.legacyBarAutoHide)) return;
            var ce = cornerEdges(cw.wrapCorner || cornerWrapCorner(cw));
            if (ce.horizontal !== edge && ce.vertical !== edge) return;
            var cwIsHoriz = ce.horizontal === edge;
            var cwPad = cw.kind === "cava" ? 2 : 8;
            var cwArmLen = (cwIsHoriz ? (cw.wrapArmH || 96) : (cw.wrapArmV || 96)) + cwPad * 2;
            var cwAtStart = cwIsHoriz ? ce.hStart : ce.vStart;
            var cwAlong = cwAtStart ? 0 : (length - cwArmLen);
            if (!startConnected && cwAtStart && firstMod.along >= cwAlong - 4
                    && (firstMod.along - (cwAlong + cwArmLen)) <= nearby) {
                startConnected = true;
            }
            if (!endConnected && !cwAtStart && cwAlong >= lastMod.along - 4
                    && (cwAlong - (lastMod.along + lastMod.span)) <= nearby) {
                endConnected = true;
            }
        });
    }
    if (!startConnected && !endConnected) return "";
    if (adj && ((adj === startCorner && startConnected) || (adj === endCorner && endConnected)))
        return adj;
    var distStart = Math.max(0, own.along);
    var distEnd = Math.max(0, length - own.along - own.span);
    var maxReach = 260;
    if (startConnected && endConnected) {
        if (Math.min(distStart, distEnd) > maxReach) return "";
        return distStart <= distEnd ? startCorner : endCorner;
    }
    if (startConnected && distStart <= maxReach) return startCorner;
    if (endConnected && distEnd <= maxReach) return endCorner;
    return "";
}

// Small corner token, derived from the existing curvature and type scale.
// Additional clearance is allocated only when perpendicular controls collide.
function cornerInset(options,fontScale,length) {
    return Math.min(Math.max(0,length)/8,bounded(Math.min(
        bounded(options?.cornerRadius,28,0,80)/4,8*bounded(fontScale,1,.7,2)),7,4,12));
}
function geometry(placements,width,height,options,fontScale) {
    var bounds={};
    ["top","right","bottom","left"].forEach(function(edge) {
        var inset=cornerInset(options,fontScale,edge==="top"||edge==="bottom" ? width : height);
        bounds[edge]={start:inset,end:inset};
    });
    var cornerRecords = packCornerWrapRecords(placements,width,height,options,fontScale,bounds);
    var corners=[["top","left","start","start"],["top","right","end","start"],
        ["bottom","left","start","end"],["bottom","right","end","end"]];
    var gap=bounded(options?.gap,8,0,32),records=[];
    for(var pass=0;pass<8;pass++) {
        records=packGeometry(placements,width,height,options,fontScale,bounds);
        var changed=false;
        corners.forEach(function(pair) {
            records.filter(function(r) {return r.edge===pair[0]&&!r.capacityConflict;}).forEach(function(a) {
                records.filter(function(r) {return r.edge===pair[1]&&!r.capacityConflict;}).forEach(function(b) {
                    var x=a.content,y=b.content;
                    if(x.x>=y.x+y.width+gap || y.x>=x.x+x.width+gap || x.y>=y.y+y.height+gap || y.y>=x.y+x.height+gap)return;
                    var h=Math.max(y.width+8, pair[1]==="left" ? y.x+y.width : width-y.x)+gap;
                    var v=Math.max(x.height+8, pair[0]==="top" ? x.y+x.height : height-x.y)+gap;
                    if(h>bounds[pair[0]][pair[2]]){bounds[pair[0]][pair[2]]=h;changed=true;}
                    if(v>bounds[pair[1]][pair[3]]){bounds[pair[1]][pair[3]]=v;changed=true;}
                });
            });
        });
        if(!changed)return cornerRecords.length ? cornerRecords.concat(records) : records;
    }
    var finalRecords = packGeometry(placements,width,height,options,fontScale,bounds);
    return cornerRecords.length ? cornerRecords.concat(finalRecords) : finalRecords;
}
// Preserve the grab point in the full component's coordinates across edges.
// The active Edge has a small hysteresis band, avoiding corner tie oscillation.
function dragContext(record,x,y) {
    if (record && record.cornerWrap === true)
        return {edge:record.edge,originX:x,originY:y,dx:0,dy:0,along:0,cross:0,cornerWrap:true};
    var c=record.content,dx=x-c.x-c.width/2,dy=y-c.y-c.height/2;
    return {edge:record.edge,originX:x,originY:y,dx:dx,dy:dy,
        along:record.vertical ? (record.edge==="left"?-dy:dy) : dx,
        cross:record.vertical ? (record.edge==="left"?dx:-dx) : dy};
}
function dragPoint(context,x,y,width,height,fontScale) {
    if (context && context.cornerWrap === true)
        return {edge: y <= height * 0.5 ? "top" : "bottom", x: x, y: y};
    var edges=["top","right","bottom","left"],distances=[y,width-x,height-y,x];
    var nearest=distances.indexOf(Math.min.apply(null,distances)),current=edges.indexOf(context.edge);
    var stationary=Number.isFinite(context.originX) && Math.hypot(x-context.originX,y-context.originY)<4*bounded(fontScale,1,.7,2);
    var edge=current>=0 && (stationary || distances[current]<=distances[nearest]+14*bounded(fontScale,1,.7,2)) ? context.edge : edges[nearest];
    var dx=Number.isFinite(context.dx) ? context.dx : (edge==="left"?context.cross:edge==="right"?-context.cross:context.along);
    var dy=Number.isFinite(context.dy) ? context.dy : (edge==="left"?-context.along:edge==="right"?context.along:context.cross);
    return {edge:edge,x:x-dx,y:y-dy};
}

// Width-mode animation owns one plain-data frame. Configuration and the physical
// zero-width corner gate remain separate from its transient foreground geometry.
function widthFrame(placements,width,height,options,fontScale,minimum,radius,support) {
    var saved=Object.assign({},options);
    delete saved._widthFrame;
    var records=geometry(placements,width,height,saved,fontScale);
    var morphOptions=Object.assign({},saved,{edgeWidthAffectsModules:{top:false,right:false,bottom:false,left:false}});
    return {records:records,deformations:localSurfaces(records,width,height,saved,fontScale,minimum),
        morphDeformations:localSurfaces(records,width,height,morphOptions,fontScale,minimum),
        paintInsets:edgeInsetsForModules(placements,saved,fontScale,saved.edgeThickness,minimum,false),
        reservationInsets:edgeInsetsForModules(placements,saved,fontScale,saved.edgeThickness,minimum,true),
        options:saved,width:width,height:height,radius:radius,support:support};
}
function widthMix(a,b,t) { return a+(b-a)*t; }
function widthRect(a,b,t) {
    return {x:widthMix(a.x,b.x,t),y:widthMix(a.y,b.y,t),
        width:widthMix(a.width,b.width,t),height:widthMix(a.height,b.height,t)};
}
function widthPoint(record,frame,surface) {
    var r=surface ? record.surface : record.content;
    var x=r.x+r.width/2,y=r.y+r.height/2,d=surface ? frame.support : 0;
    if(record.edge==="top")y=-d;
    else if(record.edge==="bottom")y=frame.height+d;
    else if(record.edge==="left")x=-d;
    else x=frame.width+d;
    return {x:x,y:y,width:0,height:0};
}
function widthCollapsed(record,frame,surface) {
    var result=Object.assign({},record),point=widthPoint(record,frame,surface);
    result.content=point;result.span=0;result.depth=0;
    result.along=record.edge==="top" || record.edge==="bottom" ? point.x : point.y;
    if(surface){result.surface=point;result.radius=0;}
    return result;
}
function widthRecord(a,b,t,frame,surface) {
    var result=Object.assign({},b);
    result.content=widthRect(a.content,b.content,t);
    result.along=widthMix(a.along,b.along,t);
    result.span=widthMix(a.span,b.span,t);
    result.depth=widthMix(a.depth,b.depth,t);
    if(surface) {
        result.surface=widthRect(a.surface,b.surface,t);
        result.radius=widthMix(a.radius ?? frame.radius,b.radius ?? frame.radius,t);
    }
    return result;
}
function widthMembers(shape,records) {
    if (shape && shape.cornerWrapArm === true) return [];
    return records.filter(function(r) {
        return r.detached !== true && r.cornerWrap !== true
            && r.edge===shape.edge && r.along+r.span/2>=shape.along-0.01
            && r.along+r.span/2<=shape.along+shape.span+0.01;
    }).map(function(r){return r.id;});
}
function widthExpandSurface(shape,members,records) {
    var s=Object.assign({},shape.surface);
    members.forEach(function(id) {
        var r=records.find(function(rec){return rec.id===id;});
        if(!r || !(r.content.width>0 && r.content.height>0))return;
        var pad = isUnifiedKind(r.kind) ? Math.min(8, Math.max(4, Math.round(Math.min(r.content.width, r.content.height) * 0.25))) : 8;
        var rx=r.content.x-pad,ry=r.content.y-pad,rr=r.content.x+r.content.width+pad,rb=r.content.y+r.content.height+pad;
        var sx=Math.min(s.x,rx),sy=Math.min(s.y,ry);
        s={x:sx,y:sy,width:Math.max(s.x+s.width,rr)-sx,height:Math.max(s.y+s.height,rb)-sy};
    });
    return Object.assign({},shape,{surface:s});
}
function widthFrameBetween(from,to,t) {
    if(t<=0)return from;
    if(t>=1)return to;
    var ids=from.records.map(function(r){return r.id;});
    to.records.forEach(function(r){if(ids.indexOf(r.id)<0)ids.push(r.id);});
    var records=ids.map(function(id) {
        var a=from.records.find(function(r){return r.id===id;});
        var b=to.records.find(function(r){return r.id===id;});
        return widthRecord(a || widthCollapsed(b,to,false),b || widthCollapsed(a,to,false),t,to,false);
    });
    function morphingEdge(edge) {
        return Math.abs((from.paintInsets?.[edge] ?? 0)-(to.paintInsets?.[edge] ?? 0))>0.01
            || (from.options?.edgeWidthAffectsModules?.[edge]!==false)!==(to.options?.edgeWidthAffectsModules?.[edge]!==false);
    }
    var fromShapes=(from.morphDeformations || from.deformations).filter(function(d){return morphingEdge(d.edge);})
        .concat(from.deformations.filter(function(d){return !morphingEdge(d.edge);}));
    var toShapes=(to.morphDeformations || to.deformations).filter(function(d){return morphingEdge(d.edge);})
        .concat(to.deformations.filter(function(d){return !morphingEdge(d.edge);}));
    // One source owner per backing: duplicating a joined shape changes the
    // ordered smooth union even when the duplicate rectangles are identical.
    var used=[],shapes=fromShapes.map(function(a) {
        if (a && a.cornerWrapArm === true) {
            var cwIdx = toShapes.findIndex(function(b, i) {
                return used.indexOf(i) < 0 && b && b.cornerWrapArm === true
                    && b.ownerId === a.ownerId && b.edge === a.edge;
            });
            if (cwIdx >= 0) used.push(cwIdx);
            var cwB = cwIdx >= 0 ? toShapes[cwIdx] : widthCollapsed(a, to, true);
            return widthRecord(a, cwB, t, to, true);
        }
        var members=widthMembers(a,from.records);
        var index=toShapes.findIndex(function(b,i) {
            return used.indexOf(i)<0 && !(b && b.cornerWrapArm === true)
                && widthMembers(b,to.records).some(function(id){return members.indexOf(id)>=0;});
        });
        if(index>=0) {
            used.push(index);
            widthMembers(toShapes[index],to.records).forEach(function(id){if(members.indexOf(id)<0)members.push(id);});
        }
        var b=index>=0 ? toShapes[index] : widthCollapsed(a,to,true);
        return widthExpandSurface(widthRecord(a,b,t,to,true),members,records);
    });
    toShapes.forEach(function(b,i) {
        if(used.indexOf(i)<0) {
            if (b && b.cornerWrapArm === true) {
                shapes.push(widthRecord(widthCollapsed(b,to,true),b,t,to,true));
                return;
            }
            var members=widthMembers(b,to.records);
            shapes.push(widthExpandSurface(widthRecord(widthCollapsed(b,to,true),b,t,to,true),members,records));
        }
    });
    var paint={},reservation={};
    ["top","right","bottom","left"].forEach(function(edge) {
        paint[edge]=widthMix(from.paintInsets[edge],to.paintInsets[edge],t);
        reservation[edge]=widthMix(from.reservationInsets[edge],to.reservationInsets[edge],t);
    });
    return {records:records,deformations:shapes,morphDeformations:shapes,paintInsets:paint,reservationInsets:reservation,
        options:to.options,width:to.width,height:to.height,radius:to.radius,support:to.support};
}

function alignEdgeModules(placements, targetIds, fallbackEdge, mode, width, height, options, fontScale) {
    function deny(msg) { return { placements: placements, rejected: msg }; }
    var ids = Array.from(new Set(Array.from(targetIds || [])));
    var targetPlacements = ids.map(function(id) { return placements.find(function(p) { return p.id === id; }); })
        .filter(function(p) { return !!p && p.enabled !== false; });
    var activeEdge = targetPlacements.length > 0 && targetPlacements.every(function(p) { return p.edge === targetPlacements[0].edge; })
        ? targetPlacements[0].edge
        : (["top","right","bottom","left"].indexOf(fallbackEdge) >= 0 ? fallbackEdge : "top");

    if (targetPlacements.length > 0 && targetPlacements.some(function(p) { return p.edge !== activeEdge; }))
        return deny("Select modules on one Edge to auto-align");

    var useWholeEdge = (mode === "distribute" || mode === "packStart" || mode === "packEnd")
        ? targetPlacements.length < 2
        : targetPlacements.length === 0;
    if (!useWholeEdge && targetPlacements.some(function(p) { return p.cornerWrap === true; }))
        return deny("Straighten corner-wrapped modules before auto-aligning");
    var candidatePool = useWholeEdge
        ? placements.filter(function(p) { return p.enabled !== false && p.edge === activeEdge && !p.locked && p.cornerWrap !== true; })
        : targetPlacements;
    if (candidatePool.length === 0)
        return deny("No unlocked modules available on this Edge");
    if (candidatePool.some(function(p) { return p.locked; }))
        return deny("Unlock every selected module before auto-aligning");

    var horizontal = activeEdge === "top" || activeEdge === "bottom";
    var length = horizontal ? width : height;
    if (length <= 0)
        return deny("Output geometry is not ready");

    var records = geometry(placements, width, height, options, fontScale);
    var recMap = {};
    records.forEach(function(r) { recMap[r.id] = r; });

    var items = candidatePool.map(function(p) { return recMap[p.id]; })
        .filter(function(r) { return !!r && r.span > 0; })
        .sort(function(a, b) { return a.along - b.along || a.id.localeCompare(b.id); });
    if (items.length === 0)
        return deny("Select visible modules on this Edge");

    var low = items[0].edgeStart;
    var high = items[0].edgeEnd;
    var gap = bounded(options?.gap, 8, 0, 32);
    var totalSpan = items.reduce(function(sum, r) { return sum + r.span; }, 0);
    var selectedSet = {};
    candidatePool.forEach(function(p) { selectedSet[p.id] = true; });
    var hasUnselectedWithAlignment = function(alignName) {
        return placements.some(function(p) {
            return p && p.enabled !== false && p.edge === activeEdge
                && !selectedSet[p.id] && p.alignment === alignName;
        });
    };
    var updates = {};

    if (mode === "center") {
        if (items.length === 1) {
            updates[items[0].id] = { position: 0.5, alignment: "center" };
        } else {
            var canPersistCenter = !hasUnselectedWithAlignment("center");
            var groupWidth = totalSpan + gap * (items.length - 1);
            var start = Math.max(low, Math.min(high - groupWidth, (low + high - groupWidth) / 2));
            var cursor = start;
            items.forEach(function(r) {
                updates[r.id] = { position: (cursor + r.span / 2) / length, alignment: canPersistCenter ? "center" : "free" };
                cursor += r.span + gap;
            });
        }
    } else if (mode === "distribute") {
        if (items.length < 2) {
            updates[items[0].id] = { position: 0.5, alignment: "center" };
        } else {
            var freeSpace = Math.max(0, (high - low) - totalSpan);
            var stepGap = freeSpace / (items.length + 1);
            var distCursor = low + stepGap;
            items.forEach(function(r) {
                updates[r.id] = { position: (distCursor + r.span / 2) / length, alignment: "free" };
                distCursor += r.span + stepGap;
            });
        }
    } else if (mode === "packStart") {
        var canPersistStart = items.length === 1 || !hasUnselectedWithAlignment("start");
        var sCursor = low;
        items.forEach(function(r) {
            updates[r.id] = { position: (sCursor + r.span / 2) / length, alignment: canPersistStart ? "start" : "free" };
            sCursor += r.span + gap;
        });
    } else if (mode === "packEnd") {
        var canPersistEnd = items.length === 1 || !hasUnselectedWithAlignment("end");
        var eCursor = high;
        for (var k = items.length - 1; k >= 0; k--) {
            var r = items[k];
            updates[r.id] = { position: (eCursor - r.span / 2) / length, alignment: canPersistEnd ? "end" : "free" };
            eCursor -= (r.span + gap);
        }
    } else if (mode === "mirror") {
        var oppositeEdge = activeEdge === "top" ? "bottom" : activeEdge === "bottom" ? "top" : activeEdge === "left" ? "right" : "left";
        var oppCenters = records.filter(function(r) { return r.edge === oppositeEdge && r.span > 0; })
            .map(function(r) { return r.along + r.span / 2; });
        items.forEach(function(r) {
            var curCenter = r.along + r.span / 2;
            var nextCenter = length - curCenter;
            if (oppCenters.length > 0 && items.length === 1) {
                oppCenters.sort(function(a, b) { return Math.abs(a - curCenter) - Math.abs(b - curCenter); });
                nextCenter = oppCenters[0];
            }
            nextCenter = Math.max(low + r.span / 2, Math.min(high - r.span / 2, nextCenter));
            updates[r.id] = { position: nextCenter / length, alignment: "free" };
        });
    } else {
        return deny("Unsupported align mode");
    }

    var proposed = normalize(placements.map(function(p) {
        return updates[p.id] ? Object.assign({}, p, updates[p.id]) : p;
    }), "top");
    var failures = conflicts(geometry(proposed, width, height, options, fontScale));
    if (failures.length)
        return deny(failures[0]);
    return { placements: proposed, rejected: "" };
}
// Expand or contract adjacent "free" module clusters when the user adjusts the
// editor Gap slider so snapped clusters stay uniformly spaced instead of only
// pushing apart on overlap or stranding free members at stale positions.
function reflowGapClusters(placements, oldGap, newGap, width, height, options, fontScale) {
    var oGap = bounded(oldGap, 8, 0, 32);
    var nGap = bounded(newGap, 8, 0, 32);
    if (!Array.isArray(placements) || placements.length === 0 || Math.abs(nGap - oGap) < 0.001 || width <= 0 || height <= 0)
        return placements;

    var oldOpts = Object.assign({}, options, { gap: oGap });
    var newOpts = Object.assign({}, options, { gap: nGap });
    var records = geometry(placements, width, height, oldOpts, fontScale);
    if (!records || records.length === 0)
        return placements;

    var placementById = {};
    placements.forEach(function(p) {
        if (p && p.id) placementById[p.id] = p;
    });

    var current = placements.slice();
    ["top", "right", "bottom", "left"].forEach(function(edge) {
        var edgeRecs = records.filter(function(r) {
            var p = placementById[r.id];
            return r && r.edge === edge && r.span > 0 && r.cornerWrap !== true && p && p.enabled !== false;
        }).sort(function(a, b) {
            return a.along - b.along || a.id.localeCompare(b.id);
        });
        if (edgeRecs.length < 2)
            return;

        var clusters = [];
        var curCluster = [edgeRecs[0]];
        for (var i = 1; i < edgeRecs.length; i++) {
            var prev = curCluster[curCluster.length - 1];
            var next = edgeRecs[i];
            var pairGap = next.along - (prev.along + prev.span);
            if (Math.abs(pairGap - oGap) <= 1.75) {
                curCluster.push(next);
            } else {
                clusters.push(curCluster);
                curCluster = [next];
            }
        }
        clusters.push(curCluster);

        var horizontal = edge === "top" || edge === "bottom";
        var length = horizontal ? width : height;
        if (length <= 0)
            return;

        var edgeUpdates = {};
        clusters.forEach(function(cluster) {
            if (cluster.length < 2)
                return;
            var hasFree = cluster.some(function(r) { return placementById[r.id]?.alignment === "free"; });
            var hasLocked = cluster.some(function(r) { return placementById[r.id]?.locked === true; });
            if (!hasFree || hasLocked)
                return;

            var low = cluster[0].edgeStart;
            var high = cluster[0].edgeEnd;
            var sumSpan = cluster.reduce(function(s, r) { return s + r.span; }, 0);
            var newTotalWidth = sumSpan + nGap * (cluster.length - 1);
            if (newTotalWidth > (high - low) + 0.5)
                return;

            var firstAlign = placementById[cluster[0].id]?.alignment;
            var lastAlign = placementById[cluster[cluster.length - 1].id]?.alignment;
            var start;
            if (firstAlign === "start" || (Math.abs(cluster[0].along - low) <= 1.75 && lastAlign !== "end")) {
                start = low;
            } else if (lastAlign === "end" || Math.abs((cluster[cluster.length - 1].along + cluster[cluster.length - 1].span) - high) <= 1.75) {
                start = high - newTotalWidth;
            } else {
                var oldCenter = (cluster[0].along + cluster[cluster.length - 1].along + cluster[cluster.length - 1].span) * 0.5;
                start = Math.max(low, Math.min(high - newTotalWidth, oldCenter - newTotalWidth * 0.5));
            }

            var cursor = start;
            cluster.forEach(function(r) {
                var p = placementById[r.id];
                if (p && p.alignment === "free" && !p.locked) {
                    edgeUpdates[r.id] = {
                        position: bounded((cursor + r.span * 0.5) / length, 0.5, 0, 1)
                    };
                }
                cursor += r.span + nGap;
            });
        });

        if (Object.keys(edgeUpdates).length === 0)
            return;

        var proposed = normalize(current.map(function(p) {
            return edgeUpdates[p.id] ? Object.assign({}, p, edgeUpdates[p.id]) : p;
        }), "top");
        var edgeFailures = conflicts(geometry(proposed, width, height, newOpts, fontScale))
            .filter(function(msg) { return typeof msg === "string" && msg.length > 0; });
        if (edgeFailures.length === 0)
            current = proposed;
    });
    return current;
}
function edgebarAnchorPlacement(options, outputName, kind, width, height, cornerSize) {
    var fallbackEdge = "bottom";
    var fallbackPos = kind === "notificationActivity" ? 1.0 : 0.0;
    var list = resolve(options, outputName, []);
    var entry = list.find(function(p) { return p && p.kind === kind; });
    var rawEdge = entry && ["top", "right", "bottom", "left"].indexOf(entry.edge) >= 0
        ? entry.edge : fallbackEdge;
    var rawPos = entry
        ? (entry.alignment === "start" ? 0.0
            : (entry.alignment === "end" ? 1.0 : bounded(entry.position, fallbackPos, 0, 1)))
        : fallbackPos;
    var corner = cornerWrapCorner({ edge: rawEdge, position: rawPos });
    var ce = cornerEdges(corner);
    var edge = ce.vertical;
    var pos = ce.vStart ? 0.0 : 1.0;
    var w = Math.max(1, Number(width) || 1920);
    var h = Math.max(1, Number(height) || 1080);
    var depth = bounded(cornerSize, 14, 8, 48);
    var rw = depth;
    var rh = depth;
    var rx = ce.hStart ? 0 : Math.max(0, w - rw);
    var ry = ce.vStart ? 0 : Math.max(0, h - rh);
    return {
        edge: edge,
        position: pos,
        corner: corner,
        tangentEdge: ce.vStart ? "start" : "end",
        x: rx,
        y: ry,
        width: rw,
        height: rh,
        joinEdge: ce.horizontal,
        niriCorner: corner
    };
}
