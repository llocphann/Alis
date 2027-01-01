.pragma library
// Persist normalized positions; derive pixel geometry independently per output.
var catalog = ["distroIcon","activeWindow","resources","media","cava",
    "workspaces","clock","utilButtons","battery","tray",
    "timer","shellUpdate","weather","dock","notesTimers","notificationActivity"];
var labels = {distroIcon:"Launcher",activeWindow:"Active window",
    resources:"System resources",media:"Media",cava:"Cava Equalizer",workspaces:"Workspaces",clock:"Clock",
    utilButtons:"Quick actions",battery:"Battery",tray:"System tray",
    timer:"Timer",shellUpdate:"Updates",weather:"Weather",dock:"Dock",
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
// input window. Classic surface behavior remains unchanged.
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
        activeWindow:178,resources:178,media:180,cava:120,workspaces:192,clock:104,battery:72,
        tray:72,timer:68,shellUpdate:86,weather:80,dock:160,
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
function _transferredRotation(placement, destEdge) {
    if (!placement) return undefined;
    if (isUnifiedKind(placement.kind))
        return defaultRotationForEdge(destEdge);
    var curRot = effectiveRotation(placement);
    if (!destEdge || destEdge === placement.edge)
        return hasExplicitRotation(placement.rotation) ? curRot : undefined;
    if (!isParallelToEdge(placement.edge, curRot))
        return curRot;
    if (!hasExplicitRotation(placement.rotation))
        return undefined;
    var bothHoriz = (placement.edge === "top" || placement.edge === "bottom")
        && (destEdge === "top" || destEdge === "bottom");
    if (bothHoriz && curRot === 180)
        return 180;
    return defaultRotationForEdge(destEdge);
}
function _orientBucket(placement) {
    if (!placement) return "h";
    if (placement.cornerWrap === true) return "cw";
    var rot = normalizeRotation(placement.rotation, placement.edge);
    return isVerticalRotation(rot) ? "v" : "h";
}
function _measuredExtent(placement, options) {
    if (!placement) return undefined;
    var bucket = _orientBucket(placement);
    var byOrient = options?.extentsByOrient?.[bucket];
    if (byOrient && Object.prototype.hasOwnProperty.call(byOrient, placement.id)) {
        var bucketVal = Number(byOrient[placement.id]);
        if (Number.isFinite(bucketVal))
            return bucketVal;
    }
    var lastOrient = options?.lastOrientById?.[placement.id];
    if (lastOrient && lastOrient !== bucket)
        return undefined;
    return options?.extents?.[placement.id];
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
function cornerWrapInheritedWidth(placement, options) {
    if (placement?.kind === "dock") return 16;
    var flags = cornerWrapEdgeFlags(placement, options);
    if (!flags.a1 && !flags.a2) {
        // Decoupled bent modules stay at unit scale (100% === 1.0x) independent
        // of bare Screen Edge thickness so bent Custom Size 100% === Edge Span 100%.
        return 16;
    }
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
    return cornerWrapEdgeSize(nonCustom[0], options);
}
function cornerWrapGroupScale(groupItems, options) {
    var nonCustom = (groupItems || []).filter(function(p) { return p && p.customSize !== true; });
    var sharedEdgeSize = cornerWrapGroupBaseScale(groupItems, options);
    if (nonCustom.length <= 1) {
        var single = nonCustom[0] || groupItems[0];
        var singleW = cornerWrapInheritedWidth(single, options);
        if (single?.detached === true && singleW <= 0) singleW = 16;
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
    var allDock = nonCustom.every(function(p) { return p.kind === "dock"; });
    var sharedW = 16;
    if (affected.length && !allDock) {
        var widths = affected.map(function(edge) { return edgeThickness(options, edge, defaultW); });
        var positiveW = widths.filter(function(w) { return w > 0; });
        var nonDefaultPosW = positiveW.filter(function(w) { return Math.abs(w - defaultW) > 0.001; });
        var sourceW = nonDefaultPosW.length ? nonDefaultPosW : (positiveW.length ? positiveW : widths);
        sharedW = sourceW.reduce(function(sum, w) { return sum + w; }, 0) / sourceW.length;
    }
    if (sharedW <= 0 && nonCustom.some(function(p) { return p.detached === true; }))
        sharedW = 16;
    return sharedEdgeSize * (sharedW / 16);
}
function resolveCornerWrapSizes(placements, options) {
    var result = {};
    var active = (placements || []).filter(function(p) {
        if (!p || !p.enabled || p.cornerWrap !== true || moduleSize(p, options) <= 0) return false;
        var measured = _measuredExtent(p, options);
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
        var hasGroupSize = comp.some(function(p) {
            return p.customSize !== true && Number.isFinite(Number(p.cornerWrapGroupSize)) && Number(p.cornerWrapGroupSize) > 0;
        });
        var sharedScale = hasGroupSize ? cornerWrapGroupScale(comp, options) * globalScale : NaN;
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
            : bounded(Math.round(cornerWrapEdgeSize(placement, options) * 100) / 100, 1, .6, 1.8);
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
    var hasGroupSize = comp.some(function(p) {
        return p.customSize !== true && Number.isFinite(Number(p.cornerWrapGroupSize)) && Number(p.cornerWrapGroupSize) > 0;
    });
    if (!hasGroupSize)
        return bounded(Math.round(cornerWrapEdgeSize(placement, options) * 100) / 100, 1, .6, 1.8);
    return bounded(Math.round(cornerWrapGroupBaseScale(comp, options) * 100) / 100, 1, .6, 1.8);
}
function applyCornerWrapGroupSize(placements, targetIds, value, width, height, options, fontScale) {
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
    if (!changed) return list;
    if (width > 0 && height > 0 && options) {
        var preEditOpts = Object.assign({}, options, { editing: true });
        var preRecs = geometry(list, width, height, preEditOpts, fontScale);
        var preGroups = moduleGroups(preRecs, width, height, preEditOpts).filter(function(g) {
            return (g.memberIds || []).some(function(id) { return !!updateIds[id]; });
        });
        if (preGroups.length > 0) {
            var repacked = repackGroupsPreservingLinks(next, preGroups, preRecs, width, height, options, fontScale);
            if (!conflicts(geometry(repacked, width, height, options, fontScale)).length)
                return repacked;
        }
    }
    return next;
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
var MODULE_SETTINGS_UTIL_ORDER = [
    "screenSnip", "screenRecord", "colorPicker", "keyboard",
    "keyboardLayout", "mic", "screenCast", "darkMode", "performance", "utilities"
];
var MODULE_SETTINGS_UTIL_BOOL_KEYS = [
    "showScreenSnip", "showScreenRecord", "showColorPicker", "showKeyboardToggle",
    "showKeyboardLayoutSwitch", "showMicToggle", "showScreenCast",
    "showDarkModeToggle", "showPerformanceProfileToggle", "showUtilitiesLauncher"
];
var CONFIGURABLE_MODULE_KINDS = [
    "cava", "activeWindow", "media", "workspaces", "tray", "resources", "utilButtons", "dock"
];
function dockSlotSize(p, options) {
    var ld = options?.legacyDock;
    var rawH = (p && p.settings && p.settings.height !== undefined) ? p.settings.height : ld?.height;
    var rawIco = (p && p.settings && p.settings.iconSize !== undefined) ? p.settings.iconSize : ld?.iconSize;
    var h = bounded(rawH, 60, 40, 100);
    var ico = bounded(rawIco, 35, 20, 60);
    return Math.max(Math.round(ico + 14), Math.round(h - 10));
}
function moduleCrossBase(p, options, fs) {
    if (p && p.kind === "dock")
        return dockSlotSize(p, options);
    return 32 * fs;
}
function isListLike(v) {
    return v !== null && v !== undefined && typeof v !== "string"
        && (Array.isArray(v) || (typeof v === "object" && typeof v.length === "number" && v.length >= 0 && v.objectName === undefined));
}
function toListArray(v) {
    if (!isListLike(v)) return null;
    if (Array.isArray(v)) return v.slice();
    var out = [];
    for (var i = 0; i < v.length; i++) out.push(v[i]);
    return out;
}
function normalizeModuleSettingsForKind(kind, raw) {
    if (!raw || typeof raw !== "object" || isListLike(raw))
        return undefined;
    var k = String(kind || "");
    if (CONFIGURABLE_MODULE_KINDS.indexOf(k) < 0)
        return undefined;
    var out = {};
    if (k === "cava") {
        if (_hasNumericSetting(raw.width))
            out.width = Math.round(bounded(raw.width, 120, 48, 480));
        if (raw.barSpacing !== undefined && raw.barSpacing !== null && Number.isFinite(Number(raw.barSpacing)))
            out.barSpacing = Math.round(bounded(raw.barSpacing, 2, 1, 6));
        if (raw.colorSource === "theme" || raw.colorSource === "vibrant" || raw.colorSource === "cover")
            out.colorSource = raw.colorSource;
        if (raw.gradientCount !== undefined && raw.gradientCount !== null && Number.isFinite(Number(raw.gradientCount)))
            out.gradientCount = Math.round(bounded(raw.gradientCount, 8, 1, 8));
        if (raw.bars !== undefined && raw.bars !== null && Number.isFinite(Number(raw.bars)))
            out.bars = Math.round(bounded(raw.bars, 0, 0, 200));
        if (raw.waveOpacity !== undefined && raw.waveOpacity !== null && Number.isFinite(Number(raw.waveOpacity)))
            out.waveOpacity = Math.round(bounded(raw.waveOpacity, 30, 5, 100));
        if (typeof raw.stereo === "boolean")
            out.stereo = raw.stereo;
    } else if (k === "activeWindow") {
        if (_hasNumericSetting(raw.width))
            out.width = Math.round(bounded(raw.width, 220, 120, 420));
    } else if (k === "media") {
        if (_hasNumericSetting(raw.width))
            out.width = Math.round(bounded(raw.width, 180, 120, 320));
    } else if (k === "workspaces") {
        if (_hasNumericSetting(raw.width))
            out.width = Math.round(bounded(raw.width, 192, 104, 320));
        if (raw.scrollBehavior === "column" || raw.scrollBehavior === "workspace")
            out.scrollBehavior = raw.scrollBehavior;
        if (raw.style === "pacman" || raw.style === "default")
            out.style = raw.style;
        if (typeof raw.alwaysShowNumbers === "boolean")
            out.alwaysShowNumbers = raw.alwaysShowNumbers;
        if (typeof raw.showAppIcons === "boolean")
            out.showAppIcons = raw.showAppIcons;
        if (typeof raw.monochromeIcons === "boolean")
            out.monochromeIcons = raw.monochromeIcons;
        if (typeof raw.dynamicCount === "boolean")
            out.dynamicCount = raw.dynamicCount;
    } else if (k === "tray") {
        if (typeof raw.monochromeIcons === "boolean")
            out.monochromeIcons = raw.monochromeIcons;
        if (typeof raw.filterPassive === "boolean")
            out.filterPassive = raw.filterPassive;
    } else if (k === "resources") {
        if (typeof raw.showMemoryIndicator === "boolean")
            out.showMemoryIndicator = raw.showMemoryIndicator;
        if (typeof raw.showCpuIndicator === "boolean")
            out.showCpuIndicator = raw.showCpuIndicator;
        if (typeof raw.showGpuIndicator === "boolean")
            out.showGpuIndicator = raw.showGpuIndicator;
    } else if (k === "utilButtons") {
        var rawOrder = toListArray(raw.order);
        if (rawOrder) {
            var seen = {};
            var order = [];
            for (var i = 0; i < rawOrder.length; i++) {
                var uid = String(rawOrder[i] || "");
                if (MODULE_SETTINGS_UTIL_ORDER.indexOf(uid) >= 0 && !seen[uid]) {
                    seen[uid] = true;
                    order.push(uid);
                }
            }
            for (var j = 0; j < MODULE_SETTINGS_UTIL_ORDER.length; j++) {
                var defId = MODULE_SETTINGS_UTIL_ORDER[j];
                if (!seen[defId]) {
                    seen[defId] = true;
                    order.push(defId);
                }
            }
            out.order = order;
        }
        for (var b = 0; b < MODULE_SETTINGS_UTIL_BOOL_KEYS.length; b++) {
            var bKey = MODULE_SETTINGS_UTIL_BOOL_KEYS[b];
            if (typeof raw[bKey] === "boolean")
                out[bKey] = raw[bKey];
        }
    } else if (k === "dock") {
        if (raw.height !== undefined && raw.height !== null && Number.isFinite(Number(raw.height)))
            out.height = Math.round(bounded(raw.height, 60, 40, 100));
        if (raw.iconSize !== undefined && raw.iconSize !== null && Number.isFinite(Number(raw.iconSize)))
            out.iconSize = Math.round(bounded(raw.iconSize, 35, 20, 60));
        if (typeof raw.showDashboardButton === "boolean")
            out.showDashboardButton = raw.showDashboardButton;
        if (typeof raw.showRunningApps === "boolean")
            out.showRunningApps = raw.showRunningApps;
        if (typeof raw.monochromeIcons === "boolean")
            out.monochromeIcons = raw.monochromeIcons;
        if (typeof raw.separatePinnedFromRunning === "boolean")
            out.separatePinnedFromRunning = raw.separatePinnedFromRunning;
        if (typeof raw.notificationBadge === "boolean")
            out.notificationBadge = raw.notificationBadge;
        if (typeof raw.smartIndicator === "boolean")
            out.smartIndicator = raw.smartIndicator;
        if (typeof raw.showAllWindowDots === "boolean")
            out.showAllWindowDots = raw.showAllWindowDots;
        if (raw.maxIndicatorDots !== undefined && raw.maxIndicatorDots !== null && Number.isFinite(Number(raw.maxIndicatorDots)))
            out.maxIndicatorDots = Math.round(bounded(raw.maxIndicatorDots, 5, 1, 10));
        if (typeof raw.showOnDesktop === "boolean")
            out.showOnDesktop = raw.showOnDesktop;
        var rawPins = toListArray(raw.pinnedApps);
        if (rawPins) {
            var seenPins = {};
            var cleanPins = [];
            for (var pi = 0; pi < rawPins.length; pi++) {
                var pid = String(rawPins[pi] || "").trim();
                var lowPin = pid.toLowerCase();
                if (pid && !seenPins[lowPin]) {
                    seenPins[lowPin] = true;
                    cleanPins.push(pid);
                }
            }
            out.pinnedApps = cleanPins;
        }
        var rawHidden = toListArray(raw.hiddenPinnedApps);
        if (rawHidden) {
            var seenHid = {};
            var cleanHid = [];
            for (var hi = 0; hi < rawHidden.length; hi++) {
                var hid = String(rawHidden[hi] || "").trim();
                var lowHid = hid.toLowerCase();
                if (hid && !seenHid[lowHid]) {
                    seenHid[lowHid] = true;
                    cleanHid.push(hid);
                }
            }
            if (cleanHid.length > 0)
                out.hiddenPinnedApps = cleanHid;
        }
    }
    return Object.keys(out).length > 0 ? out : undefined;
}
function _hasNumericSetting(value) {
    return value !== undefined && value !== null && typeof value !== "boolean"
        && String(value).trim() !== "" && Number.isFinite(Number(value));
}
function placementDefaultExtent(p, options, vertical) {
    if (p && p.kind === "cava") {
        var pw = _hasNumericSetting(p.settings?.width)
            ? p.settings.width
            : (_hasNumericSetting(options?.cavaWidth) ? options.cavaWidth : undefined);
        return bounded(pw, extent("cava", false), 48, 480);
    }
    if (p && p.kind === "media") {
        var mw = _hasNumericSetting(p.settings?.width)
            ? p.settings.width
            : (_hasNumericSetting(options?.mediaWidth) ? options.mediaWidth : undefined);
        return bounded(mw, extent("media", false), 120, 320);
    }
    if (p && p.kind === "activeWindow" && _hasNumericSetting(p.settings?.width))
        return bounded(p.settings.width, extent("activeWindow", false), 120, 420);
    if (p && p.kind === "workspaces" && _hasNumericSetting(p.settings?.width))
        return bounded(p.settings.width, extent("workspaces", false), 104, 320);
    return extent(p ? p.kind : "", vertical);
}
var ELASTIC_MODULE_BOUNDS = {
    activeWindow: { min: 96, preferred: 178, max: 420 },
    media: { min: 108, preferred: 180, max: 320 },
    cava: { min: 64, preferred: 120, max: 480 },
    workspaces: { min: 104, preferred: 192, max: 320 }
};
function elasticBounds(kind, placement, options) {
    var k = String(kind || placement?.kind || "");
    var base = ELASTIC_MODULE_BOUNDS[k];
    if (!base) return null;
    var rawPref = base.preferred;
    if (placement && _hasNumericSetting(placement.settings?.width)) {
        rawPref = Number(placement.settings.width);
    } else if (k === "cava" && _hasNumericSetting(options?.cavaWidth)) {
        rawPref = Number(options.cavaWidth);
    } else if (k === "media" && _hasNumericSetting(options?.mediaWidth)) {
        rawPref = Number(options.mediaWidth);
    } else if (k === "activeWindow" && _hasNumericSetting(options?.activeWindowWidth)) {
        rawPref = Number(options.activeWindowWidth);
    } else if (k === "workspaces" && _hasNumericSetting(options?.workspacesWidth)) {
        rawPref = Number(options.workspacesWidth);
    }
    var preferred = bounded(rawPref, base.preferred, base.min, base.max);
    return { min: base.min, preferred: preferred, max: base.max };
}
function isDefaultAutoHideKind(kind) {
    return kind === "timer" || kind === "shellUpdate";
}
function effectiveModuleAutoHide(placement, legacyEnable) {
    if (!placement) return false;
    if (typeof placement.autoHide === "boolean")
        return placement.autoHide;
    if (isDefaultAutoHideKind(placement.kind))
        return true;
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
    if (kind === "dock") return false;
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
    var measured = _measuredExtent(p, options);
    if (Number.isFinite(measured) && !(options?.editing && measured < 1))
        return Math.max(0, measured);
    if (isUnifiedKind(p.kind) || p.kind === "distroIcon")
        return 32 * fs;
    var rotVert = isVerticalRotation(normalizeRotation(p.rotation, p.edge));
    return placementDefaultExtent(p, options, rotVert) * fs;
}
function detachedEdgeOffset(edge, options, fontScale, attachedStripDepth) {
    var fs = bounded(fontScale, 1, 0.7, 2);
    var bare = edgeThickness(options, edge);
    var strip = Math.max(bare, Number(attachedStripDepth) || 0);
    var gap = Math.round((strip > 0 ? 8 : 10) * fs);
    return strip + gap;
}
function barMinimumDepth(options) {
    var m = Number(options?.barThickness);
    return Number.isFinite(m) && m > 0 ? m : 48;
}
function scaledMinimumDepth(minimum, scale) {
    var base = Number(minimum) || 0;
    if (!(base > 0)) return 0;
    var s = Number(scale);
    if (!Number.isFinite(s) || s <= 0) return 0;
    return s < 1 ? Math.round(base * s) : base;
}
function stripMinimumDepth(placements, edge, options, minimum) {
    var base = Number(minimum) || 0;
    if (!(base > 0)) return 0;
    var maxScale = 0;
    (placements || []).forEach(function(p) {
        if (!p || !p.enabled || p.edge !== edge || p.detached === true || p.cornerWrap === true || isUnifiedKind(p.kind))
            return;
        var s = moduleSize(p, options);
        if (s > maxScale) maxScale = s;
    });
    return maxScale > 0 ? scaledMinimumDepth(base, maxScale) : base;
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
        var measured = _measuredExtent(p, options);
        return options?.editing || !Number.isFinite(measured) || measured > 0;
    });
    if (attachedEnabled.length > 0 && (attachedEnabled.length !== 1 || options?.singleModuleExpansion?.[edge] !== "local"))
        return Math.max(bare, stripMinimumDepth(attachedEnabled, edge, options, barMinimumDepth(options)), stripDepth(attachedEnabled, edge, options, fontScale));
    return 0;
}
function cornerWrapMetrics(p, width, height, options, fontScale, sizeOverride, insetXOverride, insetYOverride) {
    var fs = bounded(fontScale, 1, 0.7, 2);
    var isCava = p.kind === "cava";
    var isDetached = p.detached === true;
    var size = Number.isFinite(sizeOverride) ? sizeOverride : moduleSize(p, options);
    var measured = _measuredExtent(p, options);
    var natural = (isCava || p.kind === "media")
        ? placementDefaultExtent(p, options, false) * fs
        : (Number.isFinite(measured) && !(options?.editing && measured < 1)
            ? Math.max(0, measured)
            : placementDefaultExtent(p, options, false) * fs);
    var designSpan = Math.max((isCava ? 48 : (p.kind === "distroIcon" ? 32 : 40)) * fs * size, natural * size);
    var innerThickness = isCava
        ? Math.max(8, (bounded(options?.cavaHeight, 22, 10, 30) + 10) * fs * size)
        : (p.kind === "dock"
            ? Math.max(36, dockSlotSize(p, options) * size)
            : Math.max(8, 32 * fs * size));
    var padCross = isDetached ? Math.max(4, Math.round(5 * fs * size)) : 0;
    var thickness = innerThickness + padCross * 2;
    var contentScale = Math.max(0.25, Math.min(2.6, size));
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
    var minGeomArm = Math.ceil(thickness + Math.max(8, Math.round(6 * fs * size)) + padCross);
    var rawDesiredArm = Math.ceil((designSpan + 2 * (endPad + halfT) + (2 - Math.PI * 0.5) * baseArc) * 0.5);
    var desiredArm = Math.max(minGeomArm, minLabelArm, minDetachedArm, rawDesiredArm);
    var armHSym = Math.min(maxArmH, desiredArm);
    var armVSym = Math.min(maxArmV, desiredArm);
    var slide = Number.isFinite(Number(p.cornerSlide)) ? bounded(p.cornerSlide, 0.5, 0.04, 0.96) : 0.5;
    var armH = armHSym;
    var armV = armVSym;
    if (Math.abs(slide - 0.5) > 0.001) {
        var sumArms = armHSym + armVSym;
        var minStubArm = Math.min(armHSym, armVSym, Math.ceil(thickness + Math.max(4, Math.round(thickness * 0.22))));
        var travel = Math.max(0, sumArms - 2 * minStubArm);
        var normT = bounded((slide - 0.04) / 0.92, 0.5, 0, 1);
        armV = Math.round(bounded(minStubArm + travel * normT, armVSym, minStubArm, maxArmV));
        armH = Math.round(bounded(sumArms - armV, armHSym, minStubArm, maxArmH));
    }
    var arcRadius = Math.max(6, Math.min(Math.min(armH, armV) - thickness * 0.5, baseArc));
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
        armHSym: armHSym,
        armVSym: armVSym,
        arcRadius: arcRadius,
        cornerSlide: slide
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
        // Extending a Screen Edge Module's local surface to an adjacent corner is
        // always enabled by default (attached, non-cornerWrap modules only); legacy
        // configs/presets storing joinCorner:false upgrade automatically on read.
        var joinCorner = !cornerWrap && !detached;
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
            if (Number.isFinite(Number(p.cornerSlide))) {
                var cs = bounded(p.cornerSlide, 0.5, 0.04, 0.96);
                if (Math.abs(cs - 0.5) > 0.001)
                    item.cornerSlide = Math.round(cs * 1000) / 1000;
            }
            if (Number.isFinite(Number(p.cornerWrapGroupSize)) && Number(p.cornerWrapGroupSize) > 0)
                item.cornerWrapGroupSize = bounded(p.cornerWrapGroupSize, 1, 0.6, 1.8);
        }
        if (detached) item.detached = true;
        var gid = (typeof p.groupId === "string") ? p.groupId.trim() : "";
        if (gid.length > 0) item.groupId = gid;
        if (p.ungrouped === true) item.ungrouped = true;
        if (item.kind === "cava" && p.cavaStyle !== undefined && p.cavaStyle !== null && String(p.cavaStyle).length > 0) {
            var cs = normalizeCavaStyle(p.cavaStyle);
            if (cs !== "bars") item.cavaStyle = cs;
        }
        if (typeof p.autoHide === "boolean")
            item.autoHide = p.autoHide;
        if (typeof p.autoHidePushWindows === "boolean")
            item.autoHidePushWindows = p.autoHidePushWindows;
        var normSettings = normalizeModuleSettingsForKind(item.kind, p.settings);
        if (normSettings)
            item.settings = normSettings;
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
function withMigratedDockModule(placements, shouldAdd, options, outputName, legacyDock) {
    var normalized = normalize(placements, "top");
    if (!shouldAdd) return normalized;
    var ld = legacyDock || options?.legacyDock;
    if (!ld || ld.enabled !== true) return normalized;
    var screens = toListArray(ld.screenList) || [];
    if (screens.length > 0 && outputName && screens.indexOf(outputName) < 0)
        return normalized;
    if (normalized.some(function(entry) { return entry && entry.kind === "dock"; }) || normalized.length >= 24)
        return normalized;
    var rawPos = String(ld.position || "bottom");
    var edge = ["top", "bottom", "left", "right"].indexOf(rawPos) >= 0 ? rawPos : "bottom";
    var dockSettings = normalizeModuleSettingsForKind("dock", {
        height: ld.height,
        iconSize: ld.iconSize,
        showDashboardButton: ld.showDashboardButton,
        showRunningApps: true,
        monochromeIcons: ld.monochromeIcons,
        separatePinnedFromRunning: ld.separatePinnedFromRunning,
        notificationBadge: ld.notificationBadge,
        smartIndicator: ld.smartIndicator,
        showAllWindowDots: ld.showAllWindowDots,
        maxIndicatorDots: ld.maxIndicatorDots,
        showOnDesktop: ld.showOnDesktop,
        pinnedApps: toListArray(ld.pinnedApps) || ["org.alis.Files", "firefox", "kitty"],
        hiddenPinnedApps: toListArray(ld.hiddenPinnedApps) || []
    });
    normalized.push({
        id: "dock",
        kind: "dock",
        edge: edge,
        position: 0.5,
        alignment: "center",
        enabled: true,
        autoHide: Boolean(ld.hoverToReveal === true || ld.pinnedOnStartup === false),
        autoHidePushWindows: false,
        detached: false,
        rotation: defaultRotationForEdge(edge),
        settings: dockSettings
    });
    return normalize(normalized, "top");
}
function updatePlacementSettings(options, outputName, placementId, settingsPatch, fallbackPlacements, legacyDock) {
    var id = String(placementId || "");
    if (!id) return null;
    var current = resolve(options, outputName, toListArray(fallbackPlacements) || [], legacyDock);
    var found = false;
    var next = current.map(function(p) {
        if (!p || p.id !== id) return p;
        found = true;
        var merged = (p.settings && typeof p.settings === "object" && !Array.isArray(p.settings))
            ? Object.assign({}, p.settings)
            : {};
        if (settingsPatch && typeof settingsPatch === "object" && !Array.isArray(settingsPatch)) {
            Object.keys(settingsPatch).forEach(function(pk) {
                if (settingsPatch[pk] === undefined) delete merged[pk];
                else merged[pk] = settingsPatch[pk];
            });
        }
        var cp = Object.assign({}, p);
        var normS = normalizeModuleSettingsForKind(p.kind, merged);
        if (normS) cp.settings = normS;
        else delete cp.settings;
        return cp;
    });
    if (!found) return null;
    var normalized = normalize(next, "top");
    var profiles = Array.from(options?.outputLayouts || []);
    var existing = profiles.find(function(pr) { return pr && pr.outputName === outputName; });
    if (existing) {
        var nextProfiles = profiles.filter(function(pr) { return pr && pr.outputName !== outputName; });
        nextProfiles.push(Object.assign({}, existing, {
            outputName: outputName,
            placements: normalized,
            unifiedLaunchersConfigured: true,
            dockModuleMigrated: true
        }));
        return { "abyss.modules.outputLayouts": nextProfiles };
    }
    return {
        "abyss.modules.configured": true,
        "abyss.modules.unifiedLaunchersConfigured": true,
        "abyss.modules.dockModuleMigrated": true,
        "abyss.modules.placements": normalized
    };
}
function legacyDockSnapshot(configOptions) {
    var ld = (configOptions && configOptions.dock && typeof configOptions.dock === "object")
        ? configOptions.dock
        : {};
    var panels = toListArray(configOptions?.enabledPanels) || ["abyssDock"];
    return {
        enabled: panels.indexOf("abyssDock") >= 0 && ld.enable !== false,
        position: ld.position,
        height: ld.height,
        iconSize: ld.iconSize,
        hoverToReveal: ld.hoverToReveal,
        pinnedOnStartup: ld.pinnedOnStartup,
        showOnDesktop: ld.showOnDesktop,
        showDashboardButton: ld.showDashboardButton,
        monochromeIcons: ld.monochromeIcons,
        separatePinnedFromRunning: ld.separatePinnedFromRunning,
        notificationBadge: ld.notificationBadge,
        smartIndicator: ld.smartIndicator,
        showAllWindowDots: ld.showAllWindowDots,
        maxIndicatorDots: ld.maxIndicatorDots,
        pinnedApps: toListArray(ld.pinnedApps) || ["org.alis.Files", "firefox", "kitty"],
        hiddenPinnedApps: toListArray(ld.hiddenPinnedApps) || [],
        screenList: toListArray(ld.screenList) || []
    };
}
function resolve(options, outputName, fallback, legacyDock) {
    var profiles = Array.from(options?.outputLayouts || []);
    var profile = profiles.find(function(p) { return p.outputName === outputName; });
    var autoUnified = options?.autoUnifiedEdgeLaunchers===true
        && outputName!=="A" && outputName!=="B" && outputName!=="fixture";
    var autoDock = options?.autoDockModule===true
        && outputName!=="A" && outputName!=="B" && outputName!=="fixture";
    // Output-specific overrides independently remember completed migrations.
    // A global editor save must not accidentally suppress first-run launchers
    // on an unrelated output with its own older legacy profile.
    if (profile) {
        var profResolved = withUnifiedEdgeModules(profile.placements,
            autoUnified
            && profile.unifiedLaunchersConfigured!==true);
        profResolved = withMigratedDockModule(profResolved,
            autoDock
            && profile.dockModuleMigrated!==true,
            options, outputName, legacyDock);
        return withSettingsIconVisibility(profResolved, options);
    }
    var globalResolved = withUnifiedEdgeModules(options?.configured
        ? options.placements : fallback,
        autoUnified
        && options?.unifiedLaunchersConfigured!==true);
    globalResolved = withMigratedDockModule(globalResolved,
        autoDock
        && options?.dockModuleMigrated!==true,
        options, outputName, legacyDock);
    return withSettingsIconVisibility(globalResolved, options);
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
    var edgeW = edgeThickness(options, placement.edge);
    var inheritedWidth;
    if (placement.kind === "dock") {
        inheritedWidth = 16;
    } else if (placement.cornerWrap === true) {
        var cwWidth = cornerWrapInheritedWidth(placement, options);
        inheritedWidth = (placement.detached === true && cwWidth <= 0) ? 16 : cwWidth;
    } else if (options?.edgeWidthAffectsModules?.[placement.edge] === false) {
        // Edge-only width decouples inherited modules from bare Screen Edge
        // thickness so Edge Span 100% matches Custom Size 100% (1.0x).
        inheritedWidth = 16;
    } else if (placement.detached === true) {
        inheritedWidth = edgeW > 0 ? edgeW : 16;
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
                : cornerWrapEdgeSize(placement, options))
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
        if (location.edge!==p.edge && next.ungrouped===true)
            next.ungrouped = false;
        if (p.cornerWrap !== true) {
            var nextRot = _transferredRotation(p, location.edge);
            if (nextRot === undefined)
                delete next.rotation;
            else
                next.rotation = nextRot;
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
    var measured=_measuredExtent(p, options);
    var rotVert=isVerticalRotation(normalizeRotation(p.rotation,p.edge));
    var natural=p.detached===true
        ? detachedNaturalSpan(p,options,fs,horizontal)
        : (Number.isFinite(measured) && !(options?.editing && measured<1) ? Math.max(0,measured)
            : placementDefaultExtent(p,options,rotVert)*fs);
    var size=moduleSize(p,options);
    var parallel=isParallelToEdge(p.edge,p.rotation);
    var crossBase = moduleCrossBase(p, options, fs);
    var rawAlong=(parallel ? natural : crossBase)*size;
    var rawCross=(parallel ? crossBase : natural)*size;
    var base = (p.detached === true && record && Number.isFinite(record.padStart) && Number.isFinite(record.padEnd))
        ? Math.max(1, Math.round(rawAlong + record.padStart + record.padEnd))
        : (p.detached === true
            ? detachedOuterSize(p.kind, rawAlong, rawCross, parallel, fs, size).along
            : rawAlong);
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

function hasExplicitGroup(p) {
    return !!(p && typeof p.groupId === "string" && p.groupId.trim().length > 0);
}
function explicitGroupId(p) {
    return hasExplicitGroup(p) ? p.groupId.trim() : "";
}
function cleanupOrphanGroupIds(placements) {
    var counts = {};
    (placements || []).forEach(function(p) {
        var gid = explicitGroupId(p);
        if (gid) counts[gid] = (counts[gid] || 0) + 1;
    });
    var changed = false;
    var next = (placements || []).map(function(p) {
        var gid = explicitGroupId(p);
        if (gid && (counts[gid] || 0) < 2) {
            changed = true;
            var copy = Object.assign({}, p);
            delete copy.groupId;
            return copy;
        }
        return p;
    });
    return changed ? next : placements;
}
function reconcileExplicitGroups(placements, affectedGroupIds, width, height, options, fontScale) {
    var cleaned = cleanupOrphanGroupIds(placements);
    var affSet = {};
    var hasAff = false;
    (affectedGroupIds || []).forEach(function(gid) {
        var s = typeof gid === "string" ? gid.trim() : "";
        if (s.length > 0) {
            affSet[s] = true;
            hasAff = true;
        }
    });
    if (!hasAff || !(width > 0 && height > 0))
        return cleaned;
    var recOpts = Object.assign({}, options || {}, { editing: true });
    var recs = geometry(cleaned, width, height, recOpts, fontScale);
    var liveGroups = moduleGroups(recs, width, height, recOpts);
    var compsByGid = {};
    liveGroups.forEach(function(g) {
        if (!g || !g.groupId || !affSet[g.groupId]) return;
        if (!compsByGid[g.groupId]) compsByGid[g.groupId] = [];
        compsByGid[g.groupId].push(g.memberIds || []);
    });
    var working = cleaned.slice();
    var assignedGidById = {};
    Object.keys(affSet).forEach(function(gid) {
        var comps = compsByGid[gid] || [];
        comps.forEach(function(memberIds, ci) {
            if (memberIds.length < 2) return;
            var useGid = ci === 0 ? gid : _nextExplicitGroupId(working);
            memberIds.forEach(function(mid) { assignedGidById[mid] = useGid; });
            if (ci > 0) {
                working = working.map(function(p) {
                    return (p && assignedGidById[p.id] === useGid) ? Object.assign({}, p, { groupId: useGid }) : p;
                });
            }
        });
    });
    var changed = false;
    var result = cleaned.map(function(p) {
        if (!p) return p;
        var gid = explicitGroupId(p);
        if (!gid || !affSet[gid]) return p;
        if (p.enabled === false) return p;
        var nextGid = assignedGidById[p.id] || "";
        if (nextGid === gid) return p;
        changed = true;
        var copy = Object.assign({}, p);
        if (nextGid) copy.groupId = nextGid;
        else delete copy.groupId;
        return copy;
    });
    return changed ? cleanupOrphanGroupIds(result) : cleaned;
}
var _explicitGroupSeq = 0;
function _nextExplicitGroupId(placements) {
    var used = {};
    (placements || []).forEach(function(p) {
        var gid = explicitGroupId(p);
        if (gid) used[gid] = true;
    });
    var cand = "";
    do {
        _explicitGroupSeq += 1;
        cand = "grp-" + _explicitGroupSeq;
    } while (used[cand]);
    return cand;
}
function materializeLegacyEdgeGroups(placements, edgeName, width, height, options, fontScale) {
    if (!edgeName || options?.edgeJoinModules?.[edgeName] !== true)
        return { placements: placements, changed: false };
    var matOpts = Object.assign({}, options, { editing: true });
    var recs = geometry(placements, width, height, matOpts, fontScale);
    var groups = moduleGroups(recs, width, height, matOpts);
    var assignById = {};
    var working = placements.slice();
    groups.forEach(function(g) {
        if (!g || g.edge !== edgeName) return;
        var members = g.memberIds || [];
        if (members.length < 2) return;
        var hasExplicit = members.some(function(id) {
            var pl = working.find(function(p) { return p && p.id === id; });
            return hasExplicitGroup(pl);
        });
        if (hasExplicit) return;
        var gid = _nextExplicitGroupId(working);
        members.forEach(function(id) { assignById[id] = gid; });
        working = working.map(function(p) {
            return (p && assignById[p.id]) ? Object.assign({}, p, { groupId: assignById[p.id] }) : p;
        });
    });
    var next = normalize(placements.map(function(p) {
        if (!p || p.edge !== edgeName) return p;
        var copy = Object.assign({}, p);
        if (assignById[p.id]) copy.groupId = assignById[p.id];
        if (copy.ungrouped === true) delete copy.ungrouped;
        return copy;
    }), "top");
    return { placements: cleanupOrphanGroupIds(next), changed: true };
}
function groupSelectedModules(placements, targetIds, width, height, options, fontScale) {
    function deny(msg) { return { placements: placements, groupId: "", clearedEdgeJoinEdges: [], rejected: msg }; }
    var selection = selectedModules(placements, targetIds);
    var items = selection.items;
    if (items.length < 2)
        return deny("Select at least 2 modules to group");
    if (items.some(function(p) { return !p; }))
        return deny("The selection changed. Select the modules again.");
    if (items.some(function(p) { return p.enabled === false; }))
        return deny("Enable every selected module before grouping");
    if (items.some(function(p) { return p.locked; }))
        return deny("Unlock every selected module before grouping");
    var cwItems = items.filter(function(p) { return p.cornerWrap === true; });
    if (cwItems.length > 1)
        return deny("Select at most one bent module per group");

    if (cwItems.length === 1) {
        var cwItem = cwItems[0];
        var cwCorner = cornerWrapCorner(cwItem);
        var ce = cornerEdges(cwCorner);
        var armItems = items.filter(function(p) { return p.id !== cwItem.id; });
        if (armItems.some(function(p) { return p.edge !== ce.horizontal && p.edge !== ce.vertical; }))
            return deny("Select modules adjacent to the bent module's corner to group");
        var cwDetached = cwItem.detached === true;
        if (cwDetached && armItems.some(function(p) { return !canDetachModule(p.kind); }))
            return deny("A selected module cannot become an Island Module");

        var cwWorking = placements;
        var cwClearedEdges = [];
        var cwWorkingOpts = options;
        [ce.horizontal, ce.vertical].forEach(function(armEdge) {
            if (cwWorkingOpts?.edgeJoinModules?.[armEdge] === true) {
                var cwMat = materializeLegacyEdgeGroups(cwWorking, armEdge, width, height, cwWorkingOpts, fontScale);
                cwWorking = cwMat.placements;
                cwClearedEdges.push(armEdge);
                var nextJoinMap = Object.assign({}, cwWorkingOpts.edgeJoinModules);
                nextJoinMap[armEdge] = false;
                cwWorkingOpts = Object.assign({}, cwWorkingOpts, { edgeJoinModules: nextJoinMap });
            }
        });

        var cwNewGroupId = _nextExplicitGroupId(cwWorking);
        var cwSelSet = {};
        selection.ids.forEach(function(id) { cwSelSet[id] = true; });
        var cwEditOpts = Object.assign({}, cwWorkingOpts, { editing: true });
        var cwPreRecs = geometry(cwWorking, width, height, cwEditOpts, fontScale);
        var cwPreRecMap = {};
        cwPreRecs.forEach(function(r) {
            if (r && r.id) cwPreRecMap[r.id] = r;
        });

        var cwAffectedPriorGids = [];
        cwWorking.forEach(function(p) {
            if (p && cwSelSet[p.id]) {
                var oldG = explicitGroupId(p);
                if (oldG && cwAffectedPriorGids.indexOf(oldG) < 0)
                    cwAffectedPriorGids.push(oldG);
            }
        });

        var cwTagged = cwWorking.map(function(p) {
            if (!p || !cwSelSet[p.id]) return p;
            if (p.id === cwItem.id) {
                var keepCw = Object.assign({}, p, { groupId: cwNewGroupId });
                delete keepCw.ungrouped;
                return keepCw;
            }
            var nextArm = Object.assign({}, p, {
                groupId: cwNewGroupId,
                detached: cwDetached,
                cornerWrap: false,
                alignment: "free"
            });
            if (cwDetached) nextArm.joinCorner = false;
            delete nextArm.ungrouped;
            delete nextArm.cornerSlide;
            return nextArm;
        });
        cwTagged = normalize(reconcileExplicitGroups(cwTagged, cwAffectedPriorGids, width, height, cwWorkingOpts, fontScale), "top");

        var sortArmIds = function(armEdge) {
            return armItems
                .filter(function(p) { return p.edge === armEdge; })
                .sort(function(a, b) {
                    var ra = cwPreRecMap[a.id];
                    var rb = cwPreRecMap[b.id];
                    var aa = ra ? ra.along : (a.position * (armEdge === "top" || armEdge === "bottom" ? Math.max(1, width) : Math.max(1, height)));
                    var ab = rb ? rb.along : (b.position * (armEdge === "top" || armEdge === "bottom" ? Math.max(1, width) : Math.max(1, height)));
                    return aa - ab || String(a.id).localeCompare(String(b.id));
                })
                .map(function(p) { return p.id; });
        };
        var hArmIds = sortArmIds(ce.horizontal);
        var vArmIds = sortArmIds(ce.vertical);
        var cwWorkingPacked = cwTagged;
        var cwGapOpt = bounded(cwWorkingOpts?.gap, 8, 0, 32);

        if (width > 0 && height > 0) {
            for (var cwPass = 0; cwPass < 3; ++cwPass) {
                var curRecs = geometry(cwWorkingPacked, width, height, cwEditOpts, fontScale);
                var cwRec = curRecs.find(function(r) { return r && r.id === cwItem.id; });
                if (!cwRec || cwRec.capacityConflict)
                    return deny(cwRec?.capacityConflict || "Not enough space at this corner");
                var curMap = {};
                curRecs.forEach(function(r) {
                    if (r && r.id) curMap[r.id] = r;
                });
                var cwPosUpdates = {};

                if (hArmIds.length > 0) {
                    var hr = cwRec.wrapHorizontalRect;
                    if (!hr) return deny("Not enough space at this corner");
                    var hRecs = hArmIds.map(function(id) { return curMap[id]; });
                    if (hRecs.some(function(r) { return !r || !(r.span > 0); }))
                        return deny("Selected modules cannot fit as a group on this Edge");
                    var lowH = Number.isFinite(hRecs[0].edgeStart) ? hRecs[0].edgeStart : cornerInset(cwWorkingOpts, fontScale, width);
                    var highH = Number.isFinite(hRecs[0].edgeEnd) ? hRecs[0].edgeEnd : (width - cornerInset(cwWorkingOpts, fontScale, width));
                    var hTotal = hRecs.reduce(function(s, r) { return s + r.span; }, 0) + cwGapOpt * (hRecs.length - 1);
                    if (ce.hStart) {
                        var cwStartH = Math.max(hr.x + hr.width + cwGapOpt, cwRec.wrapReserveH > 0 ? cwRec.wrapReserveH : 0);
                        if (cwStartH + hTotal > highH + 0.5)
                            return deny("Selected modules cannot fit together on this Edge");
                        var curH = cwStartH;
                        for (var hi = 0; hi < hRecs.length; ++hi) {
                            cwPosUpdates[hRecs[hi].id] = bounded((curH + hRecs[hi].span * 0.5) / width, 0.5, 0, 1);
                            curH += hRecs[hi].span + cwGapOpt;
                        }
                    } else {
                        var cwEndH = Math.min(hr.x - cwGapOpt, cwRec.wrapReserveH > 0 ? (width - cwRec.wrapReserveH) : hr.x);
                        if (cwEndH - hTotal < lowH - 0.5)
                            return deny("Selected modules cannot fit together on this Edge");
                        var curEndH = cwEndH;
                        for (var hj = hRecs.length - 1; hj >= 0; --hj) {
                            cwPosUpdates[hRecs[hj].id] = bounded((curEndH - hRecs[hj].span * 0.5) / width, 0.5, 0, 1);
                            curEndH -= (hRecs[hj].span + cwGapOpt);
                        }
                    }
                }

                if (vArmIds.length > 0) {
                    var vr = cwRec.wrapVerticalRect;
                    if (!vr) return deny("Not enough space at this corner");
                    var vRecs = vArmIds.map(function(id) { return curMap[id]; });
                    if (vRecs.some(function(r) { return !r || !(r.span > 0); }))
                        return deny("Selected modules cannot fit as a group on this Edge");
                    var lowV = Number.isFinite(vRecs[0].edgeStart) ? vRecs[0].edgeStart : cornerInset(cwWorkingOpts, fontScale, height);
                    var highV = Number.isFinite(vRecs[0].edgeEnd) ? vRecs[0].edgeEnd : (height - cornerInset(cwWorkingOpts, fontScale, height));
                    var vTotal = vRecs.reduce(function(s, r) { return s + r.span; }, 0) + cwGapOpt * (vRecs.length - 1);
                    if (ce.vStart) {
                        var cwStartV = Math.max(vr.y + vr.height + cwGapOpt, cwRec.wrapReserveV > 0 ? cwRec.wrapReserveV : 0);
                        if (cwStartV + vTotal > highV + 0.5)
                            return deny("Selected modules cannot fit together on this Edge");
                        var curV = cwStartV;
                        for (var vi = 0; vi < vRecs.length; ++vi) {
                            cwPosUpdates[vRecs[vi].id] = bounded((curV + vRecs[vi].span * 0.5) / height, 0.5, 0, 1);
                            curV += vRecs[vi].span + cwGapOpt;
                        }
                    } else {
                        var cwEndV = Math.min(vr.y - cwGapOpt, cwRec.wrapReserveV > 0 ? (height - cwRec.wrapReserveV) : vr.y);
                        if (cwEndV - vTotal < lowV - 0.5)
                            return deny("Selected modules cannot fit together on this Edge");
                        var curEndV = cwEndV;
                        for (var vj = vRecs.length - 1; vj >= 0; --vj) {
                            cwPosUpdates[vRecs[vj].id] = bounded((curEndV - vRecs[vj].span * 0.5) / height, 0.5, 0, 1);
                            curEndV -= (vRecs[vj].span + cwGapOpt);
                        }
                    }
                }

                var cwUpdateKeys = Object.keys(cwPosUpdates);
                if (!cwUpdateKeys.length) break;
                var cwMaxDelta = 0;
                cwWorkingPacked = normalize(cwWorkingPacked.map(function(p) {
                    if (!p || cwPosUpdates[p.id] === undefined) return p;
                    var oldPos = Number(p.position);
                    var nextPos = cwPosUpdates[p.id];
                    if (Number.isFinite(oldPos))
                        cwMaxDelta = Math.max(cwMaxDelta, Math.abs(nextPos - oldPos));
                    return Object.assign({}, p, { position: nextPos, alignment: "free" });
                }), "top");
                if (cwMaxDelta < 1e-6) break;
            }
        }

        cwWorkingPacked = normalize(reconcileExplicitGroups(cwWorkingPacked, cwAffectedPriorGids, width, height, cwWorkingOpts, fontScale), "top");
        var cwFinalRecs = geometry(cwWorkingPacked, width, height, cwEditOpts, fontScale);
        var cwFailures = conflicts(cwFinalRecs);
        if (cwFailures.length)
            return deny(cwFailures[0]);
        if (width > 0 && height > 0) {
            var cwGroups = moduleGroups(cwFinalRecs, width, height, cwEditOpts);
            var matchedGrp = cwGroups.find(function(g) {
                return g && g.cornerWrap === true && g.groupId === cwNewGroupId
                    && (g.memberIds || []).length === selection.ids.length;
            });
            if (!matchedGrp)
                return deny("Selected modules cannot form a corner-bent group here");
        }
        return { placements: cwWorkingPacked, groupId: cwNewGroupId, clearedEdgeJoinEdges: cwClearedEdges, rejected: "" };
    }

    var targetEdge = items[0].edge;
    if (items.some(function(p) { return p.edge !== targetEdge; }))
        return deny("Select modules on one Edge to group");
    var wantDetached = items[0].detached === true;
    if (wantDetached && items.some(function(p) { return !canDetachModule(p.kind); }))
        return deny("A selected module cannot become an Island Module");

    var working = placements;
    var clearedEdges = [];
    var workingOpts = options;
    if (options?.edgeJoinModules?.[targetEdge] === true) {
        var mat = materializeLegacyEdgeGroups(working, targetEdge, width, height, options, fontScale);
        working = mat.placements;
        clearedEdges.push(targetEdge);
        workingOpts = Object.assign({}, options, {
            edgeJoinModules: Object.assign({}, options.edgeJoinModules, (function() { var m = {}; m[targetEdge] = false; return m; })())
        });
    }

    var newGroupId = _nextExplicitGroupId(working);
    var selSet = {};
    selection.ids.forEach(function(id) { selSet[id] = true; });
    var preRecs = geometry(working, width, height, Object.assign({}, workingOpts, { editing: true }), fontScale);
    var preEdgeRecs = preRecs.filter(function(r) {
        return r && !r.capacityConflict && r.edge === targetEdge && r.cornerWrap !== true && r.span > 0;
    }).sort(function(a, b) { return a.along - b.along || a.id.localeCompare(b.id); });
    var selRecs = preEdgeRecs.filter(function(r) { return !!selSet[r.id]; });
    var gapOpt = bounded(workingOpts?.gap, 8, 0, 32);
    var nearbyGap = gapOpt + 16;

    // Check if already contiguous with matching detached state and no outsider in between
    // (either visually in preEdgeRecs or by persisted position order).
    var alreadyContiguous = selRecs.length === selection.ids.length
        && items.every(function(p) { return p.cornerWrap !== true && (p.detached === true) === wantDetached; });
    if (alreadyContiguous) {
        var firstIdx = preEdgeRecs.findIndex(function(r) { return r.id === selRecs[0].id; });
        var lastIdx = preEdgeRecs.findIndex(function(r) { return r.id === selRecs[selRecs.length - 1].id; });
        if (firstIdx < 0 || lastIdx - firstIdx + 1 !== selRecs.length) {
            alreadyContiguous = false;
        } else {
            for (var ci = 1; ci < selRecs.length; ++ci) {
                if (selRecs[ci].along - (selRecs[ci - 1].along + selRecs[ci - 1].span) > nearbyGap) {
                    alreadyContiguous = false;
                    break;
                }
            }
            if (alreadyContiguous) {
                var minSelPos = Infinity, maxSelPos = -Infinity;
                items.forEach(function(p) {
                    if (p.position < minSelPos) minSelPos = p.position;
                    if (p.position > maxSelPos) maxSelPos = p.position;
                });
                var hasPosOutsider = working.some(function(p) {
                    return p && p.enabled !== false && p.edge === targetEdge && p.cornerWrap !== true
                        && !selSet[p.id] && p.position > minSelPos + 1e-6 && p.position < maxSelPos - 1e-6;
                });
                if (hasPosOutsider) alreadyContiguous = false;
            }
        }
    }

    var affectedPriorGids = [];
    working.forEach(function(p) {
        if (p && selSet[p.id]) {
            var oldG = explicitGroupId(p);
            if (oldG && affectedPriorGids.indexOf(oldG) < 0)
                affectedPriorGids.push(oldG);
        }
    });
    var tagged = working.map(function(p) {
        if (!p || !selSet[p.id]) return p;
        var next = Object.assign({}, p, {
            groupId: newGroupId,
            detached: wantDetached,
            cornerWrap: false
        });
        if (wantDetached) next.joinCorner = false;
        delete next.ungrouped;
        return next;
    });
    tagged = normalize(reconcileExplicitGroups(tagged, affectedPriorGids, width, height, workingOpts, fontScale), "top");

    var horiz = targetEdge === "top" || targetEdge === "bottom";
    var edgeLen = horiz ? width : height;
    if (alreadyContiguous) {
        var checkSame = conflicts(geometry(tagged, width, height, Object.assign({}, workingOpts, { editing: true }), fontScale));
        if (!checkSame.length)
            return { placements: tagged, groupId: newGroupId, clearedEdgeJoinEdges: clearedEdges, rejected: "" };
    }

    // Pack ONLY the selected modules contiguously into the nearest free band around their midpoint.
    if (!(edgeLen > 0))
        return { placements: tagged, groupId: newGroupId, clearedEdgeJoinEdges: clearedEdges, rejected: "" };

    var orderedSelIds = selRecs.length === selection.ids.length
        ? selRecs.map(function(r) { return r.id; })
        : selection.ids.slice().sort(function(a, b) {
            var pa = tagged.find(function(p) { return p.id === a; });
            var pb = tagged.find(function(p) { return p.id === b; });
            return (pa?.position ?? 0.5) - (pb?.position ?? 0.5) || a.localeCompare(b);
        });
    var cwOutsiders = tagged.filter(function(p) {
        return p && p.enabled !== false && p.cornerWrap === true && !selSet[p.id];
    });
    var probePls = cwOutsiders.concat(orderedSelIds.map(function(id, idx) {
        var orig = tagged.find(function(p) { return p.id === id; });
        return Object.assign({}, orig, { alignment: "start", position: bounded(0.01 + idx * 0.02, 0.5, 0.01, 0.99) });
    }));
    var probeRecs = geometry(probePls, width, height, Object.assign({}, workingOpts, { editing: true }), fontScale);
    var spans = [];
    var totalSpan = 0;
    var low = cornerInset(workingOpts, fontScale, edgeLen);
    var high = edgeLen - low;
    for (var si = 0; si < orderedSelIds.length; ++si) {
        var pr = probeRecs.find(function(r) { return r && r.id === orderedSelIds[si]; });
        if (!pr || !(pr.span > 0))
            return deny("Selected modules cannot fit as a group on this Edge");
        if (si === 0) {
            low = pr.edgeStart ?? low;
            high = pr.edgeEnd ?? high;
        }
        spans.push(pr.span);
        totalSpan += pr.span + (si > 0 ? gapOpt : 0);
    }
    if (totalSpan > high - low + 0.5)
        return deny("Selected modules cannot fit together on this Edge");

    var desiredCenter = selRecs.length > 0
        ? (selRecs[0].along + selRecs[selRecs.length - 1].along + selRecs[selRecs.length - 1].span) * 0.5
        : (items[0].position * edgeLen);
    var desiredStart = Math.max(low, Math.min(high - totalSpan, desiredCenter - totalSpan * 0.5));
    var outsiderRecs = geometry(tagged.filter(function(p) { return !selSet[p.id]; }), width, height, Object.assign({}, workingOpts, { editing: true }), fontScale)
        .filter(function(r) { return r && r.edge === targetEdge && r.cornerWrap !== true && !r.capacityConflict && r.span > 0; })
        .sort(function(a, b) { return a.along - b.along; });

    var bands = [];
    var bandCursor = low;
    outsiderRecs.forEach(function(r) {
        var s = Math.max(bandCursor, low);
        var e = Math.min(high, Math.max(s, r.along - gapOpt));
        bands.push({ start: s, end: e });
        bandCursor = Math.max(bandCursor, r.along + r.span + gapOpt);
    });
    bands.push({ start: Math.max(bandCursor, low), end: high });
    var validStarts = bands.filter(function(b) { return b.end - b.start >= totalSpan - 0.5; })
        .map(function(b) { return Math.max(b.start, Math.min(b.end - totalSpan, desiredStart)); })
        .sort(function(a, b) { return Math.abs(a - desiredStart) - Math.abs(b - desiredStart) || a - b; });
    var chosenStart = validStarts.length ? validStarts[0] : desiredStart;

    var posUpdates = {};
    var cur = chosenStart;
    for (var pi = 0; pi < orderedSelIds.length; ++pi) {
        posUpdates[orderedSelIds[pi]] = bounded((cur + spans[pi] * 0.5) / edgeLen, 0.5, 0, 1);
        cur += spans[pi] + gapOpt;
    }
    var packed = normalize(tagged.map(function(p) {
        if (!p || posUpdates[p.id] === undefined) return p;
        return Object.assign({}, p, { position: posUpdates[p.id], alignment: "free" });
    }), "top");
    packed = normalize(reconcileExplicitGroups(packed, affectedPriorGids, width, height, workingOpts, fontScale), "top");
    var failures = conflicts(geometry(packed, width, height, Object.assign({}, workingOpts, { editing: true }), fontScale));
    if (failures.length)
        return deny(failures[0]);
    return { placements: packed, groupId: newGroupId, clearedEdgeJoinEdges: clearedEdges, rejected: "" };
}
function ungroupSelectedModules(placements, targetIds, width, height, options, fontScale) {
    function deny(msg) { return { placements: placements, clearedEdgeJoinEdges: [], rejected: msg }; }
    var selection = selectedModules(placements, targetIds);
    var items = selection.items;
    if (!items.length)
        return deny("Select modules to ungroup");
    if (items.some(function(p) { return !p; }))
        return deny("The selection changed. Select the modules again.");

    var working = placements;
    var workingOpts = options;
    var clearedEdges = [];
    var seenEdges = {};
    items.forEach(function(p) {
        var edgesToCheck = [p.edge];
        if (p.cornerWrap === true) {
            var ce = cornerEdges(cornerWrapCorner(p));
            edgesToCheck = [ce.horizontal, ce.vertical];
        }
        edgesToCheck.forEach(function(ek) {
            if (!ek || seenEdges[ek]) return;
            seenEdges[ek] = true;
            if (workingOpts?.edgeJoinModules?.[ek] === true) {
                var mat = materializeLegacyEdgeGroups(working, ek, width, height, workingOpts, fontScale);
                working = mat.placements;
                clearedEdges.push(ek);
                var nextJoin = Object.assign({}, workingOpts.edgeJoinModules);
                nextJoin[ek] = false;
                workingOpts = Object.assign({}, workingOpts, { edgeJoinModules: nextJoin });
            }
        });
    });

    var selSet = {};
    selection.ids.forEach(function(id) { selSet[id] = true; });
    var affectedGids = [];
    var updated = working.map(function(p) {
        if (!p || !selSet[p.id]) return p;
        var oldG = explicitGroupId(p);
        if (oldG && affectedGids.indexOf(oldG) < 0)
            affectedGids.push(oldG);
        var copy = Object.assign({}, p);
        delete copy.groupId;
        delete copy.ungrouped;
        return copy;
    });
    updated = normalize(reconcileExplicitGroups(updated, affectedGids, width, height, workingOpts, fontScale), "top");
    return { placements: updated, clearedEdgeJoinEdges: clearedEdges, rejected: "" };
}
function detectCornerZone(x, y, width, height, fontScale, enterRadius, exitRadius, currentCorner) {
    if (!(width > 0 && height > 0) || !Number.isFinite(x) || !Number.isFinite(y))
        return "";
    var fs = bounded(fontScale, 1, 0.7, 2);
    var enterR = Number.isFinite(enterRadius) ? enterRadius : Math.round(68 * fs);
    var exitR = Number.isFinite(exitRadius) ? exitRadius : Math.max(enterR + 40 * fs, Math.round(116 * fs));
    var corners = [
        { name: "topLeft", dist: Math.max(x, y) },
        { name: "topRight", dist: Math.max(width - x, y) },
        { name: "bottomLeft", dist: Math.max(x, height - y) },
        { name: "bottomRight", dist: Math.max(width - x, height - y) }
    ];
    corners.sort(function(a, b) { return a.dist - b.dist; });
    var nearest = corners[0];
    if (currentCorner) {
        if (nearest.name !== currentCorner && nearest.dist <= enterR)
            return nearest.name;
        var cur = corners.find(function(c) { return c.name === currentCorner; });
        if (cur && cur.dist <= exitR)
            return currentCorner;
        return "";
    }
    return nearest.dist <= enterR ? nearest.name : "";
}
function bendModuleAtCorner(placements, id, corner, width, height, options, fontScale, cornerSlide) {
    var originalPlacements = placements;
    function deny(msg) { return { placements: originalPlacements, rejected: msg }; }
    var target = (placements || []).find(function(p) { return p && p.id === id; });
    if (!target) return deny("This module is no longer available");
    if (target.locked) return deny("Unlock this module before moving it");
    if (!canCornerWrap(target.kind)) return deny("This module type cannot bend around a corner");
    var occupied = (placements || []).some(function(p) {
        return p && p.id !== id && p.enabled !== false && p.cornerWrap === true && cornerWrapCorner(p) === corner;
    });
    if (occupied) return deny("Only one corner-wrapped module can occupy each corner");
    var oldGid = explicitGroupId(target);
    if (oldGid && width > 0 && height > 0) {
        var preBendRec = normalize(reconcileExplicitGroups(placements, [oldGid], width, height, options, fontScale), "top");
        if (preBendRec !== placements) {
            placements = preBendRec;
            target = placements.find(function(p) { return p && p.id === id; });
            oldGid = explicitGroupId(target);
        }
    }
    var ct = cornerTargetPlacement(corner);
    var slideVal = Number.isFinite(Number(cornerSlide)) ? bounded(cornerSlide, 0.5, 0.04, 0.96) : 0.5;
    var proposed = normalize(placements.map(function(p) {
        if (!p || p.id !== id) return p;
        var next = Object.assign({}, p, {
            cornerWrap: true,
            joinCorner: false,
            alignment: "free",
            edge: ct.edge,
            position: ct.position,
            cornerSlide: slideVal
        });
        if (canRotateCornerWrap(p.kind))
            next.rotation = effectiveRotation(p) === 180 ? 180 : 0;
        return next;
    }), "top");
    if (oldGid && width > 0 && height > 0)
        proposed = normalize(reconcileExplicitGroups(proposed, [oldGid], width, height, options, fontScale), "top");
    var failures = conflicts(geometry(proposed, width, height, options, fontScale));
    if (failures.length) return deny(failures[0]);
    return { placements: proposed, cornerSlide: slideVal, rejected: "" };
}
function straightenModuleToPoint(placements, id, x, y, width, height, options, fontScale, snap) {
    var originalPlacements = placements;
    function deny(msg) { return { placements: originalPlacements, guides: [], rejected: msg }; }
    var target = (placements || []).find(function(p) { return p && p.id === id; });
    if (!target) return deny("This module is no longer available");
    if (target.locked) return deny("Unlock this module before moving it");
    var oldGid = explicitGroupId(target);
    if (oldGid && width > 0 && height > 0) {
        var preStrRec = normalize(reconcileExplicitGroups(placements, [oldGid], width, height, options, fontScale), "top");
        if (preStrRec !== placements) {
            placements = preStrRec;
            target = placements.find(function(p) { return p && p.id === id; });
        }
    }
    var loc = project(x, y, width, height, options?.dragEdge);
    var straight = normalize(placements.map(function(p) {
        if (!p || p.id !== id) return p;
        var next = Object.assign({}, p, {
            cornerWrap: false,
            edge: loc.edge,
            position: loc.position,
            alignment: "free"
        });
        delete next.cornerSlide;
        next.rotation = defaultRotationForEdge(loc.edge);
        return next;
    }), "top");
    var res = checkedMove(straight, id, x, y, width, height, options, fontScale, snap);
    if (res.rejected) return deny(res.rejected);
    return Object.assign({ rejected: "" }, res, { rejected: "" });
}
function cornerLocalCoords(corner, x, y, width, height) {
    var ce = cornerEdges(corner);
    var lx = ce.hStart ? x : (width - x);
    var ly = ce.vStart ? y : (height - y);
    return { lx: lx, ly: ly, u: ly - lx };
}
function cornerTrainOrder(placements, orderedIds, corner, records) {
    var ids = Array.from(new Set(Array.from(orderedIds || [])));
    if (ids.length <= 1) return ids;
    var items = ids.map(function(id) { return placements.find(function(p) { return p && p.id === id; }); })
        .filter(function(p) { return !!p; });
    if (items.length <= 1) return ids;
    var ce = cornerEdges(corner);
    var recMap = {};
    (records || []).forEach(function(r) { if (r && r.id) recMap[r.id] = r; });
    var cwItem = items.find(function(p) { return p.cornerWrap === true && cornerWrapCorner(p) === corner; }) || null;
    if (cwItem) {
        var vArm = items.filter(function(p) { return p.id !== cwItem.id && !p.cornerWrap && p.edge === ce.vertical; })
            .sort(function(a, b) {
                var aa = recMap[a.id]?.along ?? a.position;
                var ab = recMap[b.id]?.along ?? b.position;
                return ce.vStart ? (ab - aa) : (aa - ab);
            });
        var hArm = items.filter(function(p) { return p.id !== cwItem.id && !p.cornerWrap && p.edge === ce.horizontal; })
            .sort(function(a, b) {
                var aa = recMap[a.id]?.along ?? a.position;
                var ab = recMap[b.id]?.along ?? b.position;
                return ce.hStart ? (aa - ab) : (ab - aa);
            });
        var rest = items.filter(function(p) {
            return p.id !== cwItem.id && p.edge !== ce.vertical && p.edge !== ce.horizontal;
        });
        return vArm.concat([cwItem], hArm, rest).map(function(p) { return p.id; });
    }
    var onV = items.every(function(p) { return !p.cornerWrap && p.edge === ce.vertical; });
    if (onV) {
        return items.slice().sort(function(a, b) {
            var aa = recMap[a.id]?.along ?? a.position;
            var ab = recMap[b.id]?.along ?? b.position;
            return ce.vStart ? (ab - aa) : (aa - ab);
        }).map(function(p) { return p.id; });
    }
    return items.slice().sort(function(a, b) {
        var aa = recMap[a.id]?.along ?? a.position;
        var ab = recMap[b.id]?.along ?? b.position;
        return ce.hStart ? (aa - ab) : (ab - aa);
    }).map(function(p) { return p.id; });
}
function measureCornerTrainSpans(placements, orderedIds, corner, width, height, options, fontScale) {
    function fail(msg) { return { error: msg }; }
    var ids = Array.from(new Set(Array.from(orderedIds || [])));
    if (!ids.length) return fail("Select a module first");
    var selSet = {};
    ids.forEach(function(id) { selSet[id] = true; });
    var items = ids.map(function(id) { return (placements || []).find(function(p) { return p && p.id === id; }); });
    if (items.some(function(p) { return !p || p.enabled === false || p.locked; }))
        return fail("Unlock and enable every module in this selection");
    var occupied = (placements || []).some(function(p) {
        return p && !selSet[p.id] && p.enabled !== false && p.cornerWrap === true && cornerWrapCorner(p) === corner;
    });
    if (occupied) return fail("Only one corner-wrapped module can occupy each corner");
    var existingCw = items.find(function(p) { return p.cornerWrap === true; }) || null;
    if (!existingCw && items.some(function(p) { return p.edge !== items[0].edge; }))
        return fail("Select modules on one Edge to bend together");
    if (items.some(function(p) { return (p.detached === true) !== (items[0].detached === true); }))
        return fail("Match attached or Island state before bending modules together");
    if (ids.length === 1 && !canCornerWrap(items[0].kind))
        return fail("This module type cannot bend around a corner");
    if (ids.length >= 2 && !items.some(function(p) { return canCornerWrap(p.kind); }))
        return fail("No module in this group can bend around a corner");

    var ce = cornerEdges(corner);
    var gapOpt = bounded(options?.gap, 8, 0, 32);
    var fs = bounded(fontScale, 1, 0.7, 2);
    var workingPls = placements;
    if (ids.length >= 2) {
        var firstGid = explicitGroupId(items[0]);
        var allSameGid = firstGid.length > 0 && items.every(function(p) { return explicitGroupId(p) === firstGid; });
        var outsiderSharesFirst = firstGid.length > 0 && placements.some(function(p) {
            return p && p.enabled !== false && !selSet[p.id] && explicitGroupId(p) === firstGid;
        });
        var reuseExistingGid = allSameGid && !outsiderSharesFirst;
        var sharedGid = reuseExistingGid ? firstGid : _nextExplicitGroupId(placements);
        workingPls = normalize(placements.map(function(p) {
            if (!p || !selSet[p.id]) return p;
            var cp = Object.assign({}, p, { groupId: sharedGid });
            delete cp.ungrouped;
            return cp;
        }), "top");
        if (!reuseExistingGid) {
            var affected = [];
            items.forEach(function(p) {
                var g = explicitGroupId(p);
                if (g && affected.indexOf(g) < 0) affected.push(g);
            });
            if (affected.length)
                workingPls = normalize(reconcileExplicitGroups(workingPls, affected, width, height, Object.assign({}, options, { editing: true }), fs), "top");
        }
    }

    var isDet = items[0].detached === true;
    var insetX = isDet
        ? detachedEdgeOffset(ce.vertical, options, fs, attachedStripDepthForEdge(workingPls, ce.vertical, options, fs))
        : (ids.length === 1 && items[0].kind === "cava" ? 2 : 8);
    var insetY = isDet
        ? detachedEdgeOffset(ce.horizontal, options, fs, attachedStripDepthForEdge(workingPls, ce.horizontal, options, fs))
        : (ids.length === 1 && items[0].kind === "cava" ? 2 : 8);
    var hLow = isDet ? Math.max(8, cornerInset(options, fs, width)) : 8;
    var hHigh = width - hLow;
    var vLow = isDet ? Math.max(8, cornerInset(options, fs, height)) : 8;
    var vHigh = height - vLow;
    var baseInsetH = ce.hStart ? Math.max(insetX, hLow) : Math.max(insetX, width - hHigh);
    var baseInsetV = ce.vStart ? Math.max(insetY, vLow) : Math.max(insetY, height - vHigh);

    // Measure straight horizontal spans in canonical order [train[0] ... train[N-1]].
    var measurePls = workingPls.filter(function(p) { return p && p.enabled !== false && selSet[p.id]; }).map(function(p) {
        var idx = ids.indexOf(p.id);
        return Object.assign({}, p, {
            cornerWrap: false,
            joinCorner: false,
            edge: ce.horizontal,
            rotation: defaultRotationForEdge(ce.horizontal),
            alignment: "start",
            position: bounded(0.05 + idx * 0.04, 0.5, 0.01, 0.99)
        });
    });
    var probeOrder = ce.hStart ? ids.slice() : ids.slice().reverse();
    probeOrder.forEach(function(mid, pi) {
        var mp = measurePls.find(function(p) { return p.id === mid; });
        if (mp) mp.position = bounded(0.05 + pi * 0.05, 0.5, 0.01, 0.99);
    });
    var probeMap = {};
    geometry(measurePls, width, height, Object.assign({}, options, { editing: true }), fs).forEach(function(r) {
        if (r && r.id) probeMap[r.id] = r;
    });
    var spans = ids.map(function(mid) {
        var r = probeMap[mid];
        return Math.max(24, Number(r?.span ?? (placementDefaultExtent({ kind: workingPls.find(function(p) { return p.id === mid; })?.kind }, options, false) * fs)));
    });
    var totalSpan = spans.reduce(function(sum, s) { return sum + s; }, 0) + Math.max(0, ids.length - 1) * gapOpt;
    var canBendFlags = items.map(function(p) { return canCornerWrap(p.kind); });
    return {
        error: "",
        workingPls: workingPls,
        selSet: selSet,
        ids: ids,
        items: items,
        measurePls: measurePls,
        spans: spans,
        totalSpan: totalSpan,
        gapOpt: gapOpt,
        fs: fs,
        ce: ce,
        isDet: isDet,
        hLow: hLow,
        hHigh: hHigh,
        vLow: vLow,
        vHigh: vHigh,
        baseInsetH: baseInsetH,
        baseInsetV: baseInsetV,
        canBendFlags: canBendFlags
    };
}
function applyCornerSlideDetent(placements, orderedIds, corner, rawOffsetPx, width, height, options, fontScale, detentOptions) {
    var m = measureCornerTrainSpans(placements, orderedIds, corner, width, height, options, fontScale);
    if (m.error) {
        return {
            offsetPx: rawOffsetPx,
            totalSpan: 0,
            phase: "bent",
            snappedCenter: false,
            centerTargetPx: NaN,
            centerKind: "",
            guides: []
        };
    }
    var enabled = detentOptions?.enabled !== false;
    var totalSpan = m.totalSpan;
    if (!enabled) {
        return {
            offsetPx: rawOffsetPx,
            totalSpan: totalSpan,
            phase: rawOffsetPx <= 0 ? "releaseH" : (rawOffsetPx >= totalSpan ? "releaseV" : "bent"),
            snappedCenter: false,
            centerTargetPx: NaN,
            centerKind: "",
            centerMemberId: "",
            guides: []
        };
    }
    var fs = m.fs;
    var ce = m.ce;
    var exitDetentPx = Math.max(0, Number(detentOptions?.exitDetentPx ?? Math.round(18 * fs)));
    var lockR = Math.max(0, Number(detentOptions?.centerLockPx ?? Math.round(10 * fs)));
    var blendR = Math.max(lockR + 4, Number(detentOptions?.centerBlendPx ?? Math.round(24 * fs)));
    var hBoundary = ce.hStart ? m.baseInsetH : (width - m.baseInsetH);
    var vBoundary = ce.vStart ? m.baseInsetV : (height - m.baseInsetV);

    if (rawOffsetPx <= 0) {
        if (exitDetentPx > 0 && rawOffsetPx > -exitDetentPx) {
            return {
                offsetPx: Math.min(1, Math.max(0.5, totalSpan * 0.1)),
                totalSpan: totalSpan,
                phase: "exitDetentH",
                snappedCenter: false,
                centerTargetPx: NaN,
                centerKind: "",
                centerMemberId: "",
                guides: [{ horizontal: true, along: hBoundary, label: "Corner" }]
            };
        }
        return {
            offsetPx: rawOffsetPx + exitDetentPx,
            totalSpan: totalSpan,
            phase: "releaseH",
            snappedCenter: false,
            centerTargetPx: NaN,
            centerKind: "",
            centerMemberId: "",
            guides: []
        };
    }
    if (rawOffsetPx >= totalSpan) {
        if (exitDetentPx > 0 && rawOffsetPx < totalSpan + exitDetentPx) {
            return {
                offsetPx: Math.max(1, totalSpan - Math.min(1, totalSpan * 0.1)),
                totalSpan: totalSpan,
                phase: "exitDetentV",
                snappedCenter: false,
                centerTargetPx: NaN,
                centerKind: "",
                centerMemberId: "",
                guides: [{ horizontal: false, along: vBoundary, label: "Corner" }]
            };
        }
        return {
            offsetPx: rawOffsetPx - exitDetentPx,
            totalSpan: totalSpan,
            phase: "releaseV",
            snappedCenter: false,
            centerTargetPx: NaN,
            centerKind: "",
            centerMemberId: "",
            guides: []
        };
    }

    var targets = [];
    if (m.ids.length === 1) {
        if (m.canBendFlags[0])
            targets.push({ offset: m.spans[0] * 0.5, kind: "singleCenter", memberId: m.ids[0], priority: 0 });
    } else {
        var prefix = 0;
        for (var mk = 0; mk < m.ids.length; ++mk) {
            var midOff = prefix + m.spans[mk] * 0.5;
            if (m.canBendFlags[mk])
                targets.push({ offset: midOff, kind: "memberCenter", memberId: m.ids[mk], priority: 0 });
            prefix += m.spans[mk] + m.gapOpt;
        }
    }

    var best = null;
    var bestIdx = -1;
    var bestDist = Infinity;
    targets.forEach(function(t, ti) {
        var dist = Math.abs(rawOffsetPx - t.offset);
        if (!best || dist < bestDist - 0.5 || (Math.abs(dist - bestDist) <= 0.5 && t.priority < best.priority)) {
            best = t;
            bestIdx = ti;
            bestDist = dist;
        }
    });

    if (best) {
        var distToPrev = bestIdx > 0 ? (best.offset - targets[bestIdx - 1].offset) * 0.5 : Infinity;
        var distToNext = bestIdx + 1 < targets.length ? (targets[bestIdx + 1].offset - best.offset) * 0.5 : Infinity;
        var halfRoom = Math.min(best.offset, totalSpan - best.offset, distToPrev, distToNext);
        var effLockR = Math.min(lockR, Math.max(3, halfRoom * 0.45));
        var effBlendR = Math.min(blendR, Math.max(effLockR + 3, halfRoom * 0.85));
        var d = rawOffsetPx - best.offset;
        var ad = Math.abs(d);
        if (ad <= effLockR) {
            return {
                offsetPx: best.offset,
                totalSpan: totalSpan,
                phase: "center",
                snappedCenter: true,
                centerTargetPx: best.offset,
                centerKind: best.kind,
                centerMemberId: best.memberId || "",
                guides: [{ kind: "cornerCenter", corner: corner, label: "Center" }]
            };
        }
        if (ad < effBlendR) {
            var tRamp = (ad - effLockR) / Math.max(1e-4, effBlendR - effLockR);
            var blendedOffset = best.offset + (d < 0 ? -1 : 1) * (tRamp * effBlendR);
            return {
                offsetPx: blendedOffset,
                totalSpan: totalSpan,
                phase: "bent",
                snappedCenter: false,
                centerTargetPx: best.offset,
                centerKind: best.kind,
                centerMemberId: best.memberId || "",
                guides: []
            };
        }
    }

    return {
        offsetPx: rawOffsetPx,
        totalSpan: totalSpan,
        phase: "bent",
        snappedCenter: false,
        centerTargetPx: NaN,
        centerKind: "",
        centerMemberId: "",
        guides: []
    };
}
function slideTrainAroundCorner(placements, orderedIds, corner, trainOffsetPx, width, height, options, fontScale) {
    function deny(msg) { return { state: "rejected", placements: placements, cornerMemberId: "", cornerSlide: 0.5, armEdge: "", rejected: msg }; }
    var m = measureCornerTrainSpans(placements, orderedIds, corner, width, height, options, fontScale);
    if (m.error) return deny(m.error);
    var ids = m.ids;
    var selSet = m.selSet;
    var workingPls = m.workingPls;
    var ce = m.ce;
    var gapOpt = m.gapOpt;
    var fs = m.fs;
    var hLow = m.hLow, hHigh = m.hHigh;
    var vLow = m.vLow, vHigh = m.vHigh;
    var baseInsetH = m.baseInsetH, baseInsetV = m.baseInsetV;
    var measurePls = m.measurePls;
    var spans = m.spans;
    var singleOldGid = ids.length === 1 ? explicitGroupId(m.items[0]) : "";
    if (singleOldGid && width > 0 && height > 0) {
        var preSlideRec = normalize(reconcileExplicitGroups(workingPls, [singleOldGid], width, height, options, fs), "top");
        if (preSlideRec !== workingPls) {
            workingPls = preSlideRec;
            singleOldGid = explicitGroupId(workingPls.find(function(p) { return p && p.id === ids[0]; }));
        }
    }

    // Compute 1D intervals along perimeter coordinate u (u <= 0 horizontal, u >= 0 vertical).
    var uStarts = new Array(ids.length);
    var uEnds = new Array(ids.length);
    var curEnd = trainOffsetPx;
    for (var i = 0; i < ids.length; ++i) {
        uEnds[i] = curEnd;
        uStarts[i] = curEnd - spans[i];
        curEnd = uStarts[i] - gapOpt;
    }

    // Case 1: entire train lies straight along ce.horizontal
    if (uEnds[0] <= 0) {
        var hUpdates = {};
        for (var hi = 0; hi < ids.length; ++hi) {
            var hCenterFromEdge = baseInsetH - (uStarts[hi] + uEnds[hi]) * 0.5;
            var hCenterX = ce.hStart ? hCenterFromEdge : (width - hCenterFromEdge);
            hCenterX = Math.max(hLow + spans[hi] * 0.5, Math.min(hHigh - spans[hi] * 0.5, hCenterX));
            hUpdates[ids[hi]] = {
                cornerWrap: false,
                edge: ce.horizontal,
                rotation: defaultRotationForEdge(ce.horizontal),
                alignment: "free",
                position: bounded(hCenterX / Math.max(1, width), 0.5, 0, 1)
            };
        }
        var hProp = normalize(workingPls.map(function(p) {
            if (!p || !hUpdates[p.id]) return p;
            var np = Object.assign({}, p, hUpdates[p.id]);
            delete np.cornerSlide;
            return np;
        }), "top");
        if (singleOldGid && width > 0 && height > 0)
            hProp = normalize(reconcileExplicitGroups(hProp, [singleOldGid], width, height, options, fs), "top");
        var hFail = conflicts(geometry(hProp, width, height, options, fs));
        if (hFail.length) return deny(hFail[0]);
        return { state: "straight", edge: ce.horizontal, placements: hProp, cornerMemberId: "", cornerSlide: 0, armEdge: ce.horizontal, rejected: "" };
    }

    // Case 2: entire train lies straight along ce.vertical
    if (uStarts[ids.length - 1] >= 0) {
        var vMeasurePls = measurePls.map(function(mp) {
            return Object.assign({}, mp, { edge: ce.vertical, rotation: defaultRotationForEdge(ce.vertical) });
        });
        var vProbeMap = {};
        geometry(vMeasurePls, width, height, Object.assign({}, options, { editing: true }), fs).forEach(function(r) {
            if (r && r.id) vProbeMap[r.id] = r;
        });
        var vUpdates = {};
        var vCursor = Math.max(0, uStarts[ids.length - 1]);
        for (var vi = ids.length - 1; vi >= 0; --vi) {
            var vSpan = Math.max(24, Number(vProbeMap[ids[vi]]?.span ?? spans[vi]));
            var vCenterFromEdge = baseInsetV + vCursor + vSpan * 0.5;
            var vCenterY = ce.vStart ? vCenterFromEdge : (height - vCenterFromEdge);
            vCenterY = Math.max(vLow + vSpan * 0.5, Math.min(vHigh - vSpan * 0.5, vCenterY));
            vUpdates[ids[vi]] = {
                cornerWrap: false,
                edge: ce.vertical,
                rotation: defaultRotationForEdge(ce.vertical),
                alignment: "free",
                position: bounded(vCenterY / Math.max(1, height), 0.5, 0, 1)
            };
            vCursor += vSpan + gapOpt;
        }
        var vProp = normalize(workingPls.map(function(p) {
            if (!p || !vUpdates[p.id]) return p;
            var np = Object.assign({}, p, vUpdates[p.id]);
            delete np.cornerSlide;
            return np;
        }), "top");
        if (singleOldGid && width > 0 && height > 0)
            vProp = normalize(reconcileExplicitGroups(vProp, [singleOldGid], width, height, options, fs), "top");
        var vFail = conflicts(geometry(vProp, width, height, options, fs));
        if (vFail.length) return deny(vFail[0]);
        return { state: "straight", edge: ce.vertical, placements: vProp, cornerMemberId: "", cornerSlide: 1, armEdge: ce.vertical, rejected: "" };
    }

    // Case 3: straddling corner 0 -> pick the unique corner member + continuous cornerSlide
    var cwIdx = -1;
    var cwSlide = 0.5;
    for (var si = 0; si < ids.length; ++si) {
        if (uStarts[si] < 0 && uEnds[si] > 0) {
            cwIdx = si;
            cwSlide = bounded(uEnds[si] / Math.max(1, spans[si]), 0.5, 0.04, 0.96);
            break;
        }
    }
    if (cwIdx < 0) {
        for (var gi = 0; gi < ids.length - 1; ++gi) {
            if (uStarts[gi] >= 0 && uEnds[gi + 1] <= 0) {
                var preferNext = Math.abs(uEnds[gi + 1]) < Math.abs(uStarts[gi]);
                if (preferNext && canCornerWrap(workingPls.find(function(p) { return p.id === ids[gi + 1]; })?.kind)) {
                    cwIdx = gi + 1;
                    cwSlide = 0.04;
                } else {
                    cwIdx = gi;
                    cwSlide = 0.96;
                }
                break;
            }
        }
    }
    if (cwIdx < 0) { cwIdx = 0; cwSlide = 0.5; }
    var cwId = ids[cwIdx];
    var cwPlacement = workingPls.find(function(p) { return p && p.id === cwId; });
    if (!cwPlacement || !canCornerWrap(cwPlacement.kind)) {
        var altIdx = ids.findIndex(function(mid) {
            return canCornerWrap(workingPls.find(function(p) { return p.id === mid; })?.kind);
        });
        if (altIdx < 0)
            return deny("This module type cannot bend around a corner");
        cwIdx = altIdx;
        cwId = ids[cwIdx];
        cwPlacement = workingPls.find(function(p) { return p && p.id === cwId; });
        cwSlide = cwIdx === 0 ? 0.96 : 0.04;
    }

    var ct = cornerTargetPlacement(corner);
    var baseWithCw = normalize(workingPls.map(function(p) {
        if (!p || !selSet[p.id]) return p;
        var pIdx = ids.indexOf(p.id);
        if (pIdx === cwIdx) {
            var nextCw = Object.assign({}, p, {
                cornerWrap: true,
                cornerSlide: cwSlide,
                joinCorner: false,
                alignment: "free",
                edge: ct.edge,
                position: ct.position
            });
            if (canRotateCornerWrap(p.kind))
                nextCw.rotation = effectiveRotation(p) === 180 ? 180 : 0;
            return nextCw;
        }
        var armEdge = pIdx > cwIdx ? ce.horizontal : ce.vertical;
        var nextArm = Object.assign({}, p, {
            cornerWrap: false,
            joinCorner: false,
            edge: armEdge,
            alignment: "free",
            rotation: defaultRotationForEdge(armEdge)
        });
        delete nextArm.cornerSlide;
        return nextArm;
    }), "top");

    var probeCwRecs = geometry(baseWithCw, width, height, Object.assign({}, options, { editing: true }), fs);
    var cwRec = probeCwRecs.find(function(r) { return r && r.id === cwId; });
    if (!cwRec || cwRec.capacityConflict)
        return deny(cwRec?.capacityConflict || "Not enough space at this corner");
    var posUpdates = {};
    var hr = cwRec.wrapHorizontalRect;
    var vr = cwRec.wrapVerticalRect;
    var hRes = Number(cwRec.wrapReserveH) || 0;
    var vRes = Number(cwRec.wrapReserveV) || 0;
    var hCursor = ce.hStart
        ? Math.max(hr.x + hr.width + gapOpt, hRes)
        : Math.min(hr.x - gapOpt, hRes > 0 ? (width - hRes) : (hr.x - gapOpt));
    for (var hj = cwIdx + 1; hj < ids.length; ++hj) {
        var rH = probeCwRecs.find(function(r) { return r && r.id === ids[hj]; });
        var spH = Math.max(24, Number(rH?.span ?? spans[hj]));
        posUpdates[ids[hj]] = bounded((ce.hStart ? (hCursor + spH * 0.5) : (hCursor - spH * 0.5)) / Math.max(1, width), 0.5, 0, 1);
        hCursor += ce.hStart ? (spH + gapOpt) : -(spH + gapOpt);
    }
    var vCursor2 = ce.vStart
        ? Math.max(vr.y + vr.height + gapOpt, vRes)
        : Math.min(vr.y - gapOpt, vRes > 0 ? (height - vRes) : (vr.y - gapOpt));
    for (var vj = cwIdx - 1; vj >= 0; --vj) {
        var rV = probeCwRecs.find(function(r) { return r && r.id === ids[vj]; });
        var spV = Math.max(24, Number(rV?.span ?? spans[vj]));
        posUpdates[ids[vj]] = bounded((ce.vStart ? (vCursor2 + spV * 0.5) : (vCursor2 - spV * 0.5)) / Math.max(1, height), 0.5, 0, 1);
        vCursor2 += ce.vStart ? (spV + gapOpt) : -(spV + gapOpt);
    }

    var proposed = normalize(baseWithCw.map(function(p) {
        return (p && posUpdates[p.id] !== undefined)
            ? Object.assign({}, p, { position: posUpdates[p.id], alignment: "free" })
            : p;
    }), "top");
    if (singleOldGid && width > 0 && height > 0)
        proposed = normalize(reconcileExplicitGroups(proposed, [singleOldGid], width, height, options, fs), "top");
    var failures = conflicts(geometry(proposed, width, height, options, fs));
    if (failures.length) return deny(failures[0]);
    var primaryArmEdge = cwIdx < ids.length - 1 ? ce.horizontal : ce.vertical;
    return { state: "bent", placements: proposed, cornerMemberId: cwId, cornerSlide: cwSlide, armEdge: primaryArmEdge, rejected: "" };
}
function bendGroupAtCorner(placements, orderedIds, corner, preferredArmEdge, width, height, options, fontScale, cornerSlide) {
    function deny(msg) { return { placements: placements, cornerMemberId: "", armEdge: "", rejected: msg }; }
    var ids = Array.from(new Set(Array.from(orderedIds || [])));
    if (ids.length < 2)
        return deny("Need at least 2 modules for corner-bent group");
    var selSet = {};
    ids.forEach(function(id) { selSet[id] = true; });
    var items = ids.map(function(id) { return placements.find(function(p) { return p && p.id === id; }); });
    if (items.some(function(p) { return !p || p.enabled === false || p.locked; }))
        return deny("Unlock and enable every module in this group");
    var occupied = placements.some(function(p) {
        return p && !selSet[p.id] && p.enabled !== false && p.cornerWrap === true && cornerWrapCorner(p) === corner;
    });
    if (occupied) return deny("Only one corner-wrapped module can occupy each corner");

    var ce = cornerEdges(corner);
    var primaryArm = (preferredArmEdge === ce.horizontal || preferredArmEdge === ce.vertical)
        ? preferredArmEdge
        : ce.horizontal;
    var altArm = primaryArm === ce.horizontal ? ce.vertical : ce.horizontal;
    var armCandidates = [primaryArm, altArm];

    // Pick corner-most eligible module in group order (existing cornerWrap member preferred).
    var existingCw = items.find(function(p) { return p.cornerWrap === true && canCornerWrap(p.kind); });
    if (!existingCw && items.some(function(p) { return p.edge !== items[0].edge; }))
        return deny("Select modules on one Edge to bend together");
    if (items.some(function(p) { return (p.detached === true) !== (items[0].detached === true); }))
        return deny("Match attached or Island state before bending modules together");
    var cornerMember = existingCw || null;
    if (!cornerMember) {
        var preferEnd = (primaryArm === ce.horizontal && !ce.hStart) || (primaryArm === ce.vertical && !ce.vStart);
        var scanOrder = preferEnd ? items.slice().reverse() : items;
        cornerMember = scanOrder.find(function(p) { return canCornerWrap(p.kind); }) || null;
    }
    if (!cornerMember)
        return deny("No module in this group can bend around a corner");

    var firstGid = explicitGroupId(items[0]);
    var allSameGid = firstGid.length > 0 && items.every(function(p) { return explicitGroupId(p) === firstGid; });
    var outsiderSharesFirst = firstGid.length > 0 && placements.some(function(p) {
        return p && p.enabled !== false && !selSet[p.id] && explicitGroupId(p) === firstGid;
    });
    var reuseExistingGid = allSameGid && !outsiderSharesFirst;
    var sharedGid = reuseExistingGid ? firstGid : _nextExplicitGroupId(placements);
    var affectedPriorGids = [];
    if (!reuseExistingGid) {
        items.forEach(function(p) {
            var g = explicitGroupId(p);
            if (g && affectedPriorGids.indexOf(g) < 0) affectedPriorGids.push(g);
        });
    }
    var slideVal = Number.isFinite(Number(cornerSlide)) ? bounded(cornerSlide, 0.5, 0.04, 0.96) : 0.5;
    var ct = cornerTargetPlacement(corner);
    var restIds = ids.filter(function(id) { return id !== cornerMember.id; });
    var gapOpt = bounded(options?.gap, 8, 0, 32);

    for (var ai = 0; ai < armCandidates.length; ++ai) {
        var armEdge = armCandidates[ai];
        var armHoriz = armEdge === "top" || armEdge === "bottom";
        var armLen = armHoriz ? width : height;
        var armAtStart = armHoriz ? ce.hStart : ce.vStart;
        if (!(armLen > 0)) continue;

        // First lay out the corner-wrap module + outsider context to read exact arm reservation.
        var baseWithCw = normalize(placements.map(function(p) {
            if (!p) return p;
            if (p.id === cornerMember.id) {
                var nextCw = Object.assign({}, p, {
                    groupId: sharedGid,
                    cornerWrap: true,
                    cornerSlide: slideVal,
                    joinCorner: false,
                    alignment: "free",
                    edge: ct.edge,
                    position: ct.position
                });
                delete nextCw.ungrouped;
                if (canRotateCornerWrap(p.kind))
                    nextCw.rotation = effectiveRotation(p) === 180 ? 180 : 0;
                return nextCw;
            }
            if (selSet[p.id]) {
                var nextArm = Object.assign({}, p, {
                    groupId: sharedGid,
                    cornerWrap: false,
                    joinCorner: false,
                    edge: armEdge,
                    alignment: "free",
                    rotation: defaultRotationForEdge(armEdge)
                });
                delete nextArm.ungrouped;
                delete nextArm.cornerSlide;
                return nextArm;
            }
            return p;
        }), "top");

        var probeRecs = geometry(baseWithCw, width, height, Object.assign({}, options, { editing: true }), fontScale);
        var cwRec = probeRecs.find(function(r) { return r && r.id === cornerMember.id; });
        if (!cwRec || cwRec.capacityConflict) continue;
        var restRecs = restIds.map(function(id) { return probeRecs.find(function(r) { return r && r.id === id; }); });
        if (restRecs.some(function(r) { return !r || !(r.span > 0); })) continue;

        var armStartBound = armAtStart
            ? (armHoriz ? (cwRec.wrapHorizontalRect.x + cwRec.wrapHorizontalRect.width + gapOpt)
                        : (cwRec.wrapVerticalRect.y + cwRec.wrapVerticalRect.height + gapOpt))
            : (armHoriz ? (cwRec.wrapHorizontalRect.x - gapOpt)
                        : (cwRec.wrapVerticalRect.y - gapOpt));
        var posUpdates = {};
        if (armAtStart) {
            var cur = armStartBound;
            for (var ri = 0; ri < restIds.length; ++ri) {
                var sp = restRecs[ri].span;
                posUpdates[restIds[ri]] = bounded((cur + sp * 0.5) / armLen, 0.5, 0, 1);
                cur += sp + gapOpt;
            }
        } else {
            var curEnd = armStartBound;
            for (var rj = restIds.length - 1; rj >= 0; --rj) {
                var spE = restRecs[rj].span;
                posUpdates[restIds[rj]] = bounded((curEnd - spE * 0.5) / armLen, 0.5, 0, 1);
                curEnd -= (spE + gapOpt);
            }
        }
        var proposed = normalize(baseWithCw.map(function(p) {
            return (p && posUpdates[p.id] !== undefined)
                ? Object.assign({}, p, { position: posUpdates[p.id], alignment: "free" })
                : p;
        }), "top");
        if (affectedPriorGids.length > 0 && width > 0 && height > 0)
            proposed = normalize(reconcileExplicitGroups(proposed, affectedPriorGids, width, height, Object.assign({}, options, { editing: true }), fontScale), "top");
        var failures = conflicts(geometry(proposed, width, height, options, fontScale));
        if (!failures.length)
            return { placements: proposed, cornerMemberId: cornerMember.id, armEdge: armEdge, rejected: "" };
    }
    return deny("Not enough space beside this corner for the group");
}
function straightenGroupToPoint(placements, orderedIds, primaryId, x, y, width, height, options, fontScale, snap) {
    function deny(msg) { return { placements: placements, guides: [], rejected: msg }; }
    var ids = Array.from(new Set(Array.from(orderedIds || [])));
    if (ids.length < 2) return deny("Need at least 2 modules");
    var selSet = {};
    ids.forEach(function(id) { selSet[id] = true; });
    var loc = project(x, y, width, height, options?.dragEdge);
    var destEdge = loc.edge;
    var straight = normalize(placements.map(function(p) {
        if (!p || !selSet[p.id]) return p;
        return Object.assign({}, p, {
            cornerWrap: false,
            edge: destEdge,
            alignment: "free",
            rotation: defaultRotationForEdge(destEdge)
        });
    }), "top");
    var probePls = ids.map(function(id, idx) {
        var orig = straight.find(function(p) { return p && p.id === id; });
        return Object.assign({}, orig, { alignment: "start", position: bounded(0.01 + idx * 0.02, 0.5, 0.01, 0.99) });
    });
    var syntheticOrigin = geometry(probePls, width, height, Object.assign({}, options, { editing: true }), fontScale);
    var usePrimary = selSet[primaryId] ? primaryId : ids[0];
    var res = checkedGroupMove(straight, ids, usePrimary, x, y, width, height,
        Object.assign({}, options, { dragEdge: destEdge, preserveGroupTightGap: true }),
        fontScale, snap, syntheticOrigin);
    return Object.assign({ rejected: "" }, res, { rejected: res.rejected || "" });
}
function checkedMove(placements,id,x,y,width,height,options,fontScale,snap) {
    var originalPlacements=placements;
    var p=placements.find(function(p) {return p.id===id;});
    if(!p)return {placements:originalPlacements,guides:[],rejected:"This module is no longer available"};
    if(p?.locked)return {placements:originalPlacements,guides:[],rejected:"Unlock this module before moving it"};
    var oldGid=explicitGroupId(p);
    if (oldGid && width > 0 && height > 0) {
        var preReconciled=normalize(reconcileExplicitGroups(placements,[oldGid],width,height,options,fontScale),"top");
        if (preReconciled !== placements) {
            placements=preReconciled;
            p=placements.find(function(item) {return item && item.id===id;});
            oldGid=explicitGroupId(p);
        }
    }
    var result=snap ? snapMove(placements,id,x,y,width,height,options,fontScale) : {placements:move(placements,id,x,y,width,height,options?.dragEdge),guides:[]};
    if (oldGid && width > 0 && height > 0) {
        var reconciled=normalize(reconcileExplicitGroups(result.placements,[oldGid],width,height,options,fontScale),"top");
        if (reconciled !== result.placements)
            result = Object.assign({}, result, { placements: reconciled });
    }
    var failures=conflicts(geometry(result.placements,width,height,options,fontScale));
    if(failures.length)return {placements:originalPlacements,guides:[],rejected:failures[0]};
    return result;
}
// Selection is editor state, never persisted with a placement. Every batch is
// validated in full before changing any target; stale IDs cannot become a
// partial transaction after a concurrent remove or a reset.
function selectedModules(placements,ids) {
    var unique=Array.from(new Set(Array.from(ids || [])));
    return {ids:unique,items:unique.map(function(id) {return placements.find(function(p) {return p.id===id;});})};
}
function repackGroupsPreservingLinks(placements, preGroups, preRecords, width, height, options, fontScale) {
    if (!preGroups || !preGroups.length || !(width > 0 && height > 0))
        return placements;
    var optGap = bounded(options?.gap, 8, 0, 32);
    var editOpts = Object.assign({}, options || {}, { editing: true });
    var preRecMap = {};
    (preRecords || []).forEach(function(r) {
        if (r && r.id) preRecMap[r.id] = r;
    });
    var working = placements;

    function _packArm(armMembers, armEdge, atStart, cwStartBound, cwEndBound, armLen, postMap, posUpdates) {
        if (!armMembers || !armMembers.length || !(armLen > 0)) return;
        var armRecs = armMembers.map(function(m) { return m ? postMap[m.id] : null; })
            .filter(function(r) { return r && !r.cornerWrap && r.edge === armEdge && r.span > 0; })
            .sort(function(a, b) {
                var aa = preRecMap[a.id]?.along ?? a.along;
                var ab = preRecMap[b.id]?.along ?? b.along;
                return aa - ab || String(a.id).localeCompare(String(b.id));
            });
        if (!armRecs.length) return;
        if (armRecs.some(function(r) { return r.locked; })) {
            if (atStart) {
                var firstLocked = armRecs.findIndex(function(r) { return r.locked; });
                if (firstLocked > 0) {
                    var pref = armRecs.slice(0, firstLocked);
                    var prefSpan = pref.reduce(function(s, r) { return s + r.span; }, 0) + optGap * (pref.length - 1);
                    if (cwStartBound + prefSpan <= armRecs[firstLocked].along - optGap + 0.5) {
                        var pCur = cwStartBound;
                        for (var pi = 0; pi < pref.length; ++pi) {
                            posUpdates[pref[pi].id] = bounded((pCur + pref[pi].span * 0.5) / armLen, 0.5, 0, 1);
                            pCur += pref[pi].span + optGap;
                        }
                    }
                }
            } else {
                var lastLocked = -1;
                for (var li = armRecs.length - 1; li >= 0; --li) {
                    if (armRecs[li].locked) { lastLocked = li; break; }
                }
                if (lastLocked >= 0 && lastLocked < armRecs.length - 1) {
                    var suff = armRecs.slice(lastLocked + 1);
                    var suffSpan = suff.reduce(function(s, r) { return s + r.span; }, 0) + optGap * (suff.length - 1);
                    var lAnchor = armRecs[lastLocked];
                    if (lAnchor.along + lAnchor.span + optGap <= cwEndBound - suffSpan + 0.5) {
                        var sEnd = cwEndBound;
                        for (var si = suff.length - 1; si >= 0; --si) {
                            posUpdates[suff[si].id] = bounded((sEnd - suff[si].span * 0.5) / armLen, 0.5, 0, 1);
                            sEnd -= (suff[si].span + optGap);
                        }
                    }
                }
            }
            return;
        }
        if (atStart) {
            var curH = cwStartBound;
            for (var hi = 0; hi < armRecs.length; ++hi) {
                posUpdates[armRecs[hi].id] = bounded((curH + armRecs[hi].span * 0.5) / armLen, 0.5, 0, 1);
                curH += armRecs[hi].span + optGap;
            }
        } else {
            var curEnd = cwEndBound;
            for (var hj = armRecs.length - 1; hj >= 0; --hj) {
                posUpdates[armRecs[hj].id] = bounded((curEnd - armRecs[hj].span * 0.5) / armLen, 0.5, 0, 1);
                curEnd -= (armRecs[hj].span + optGap);
            }
        }
    }

    for (var pass = 0; pass < 3; ++pass) {
        var postRecs = geometry(working, width, height, editOpts, fontScale);
        var postMap = {};
        postRecs.forEach(function(r) {
            if (r && r.id) postMap[r.id] = r;
        });
        var posUpdates = {};

        preGroups.forEach(function(g) {
            if (!g) return;
            if (g.cornerWrap === true) {
                var grpRecs = (g.memberIds || []).map(function(id) { return postMap[id]; }).filter(function(r) { return !!r; });
                var cwRec = grpRecs.find(function(r) { return r.cornerWrap === true; }) || null;
                if (!cwRec || cwRec.cornerWrap !== true) return;
                var ce = cornerEdges(cwRec.wrapCorner || g.wrapCorner);
                var hArmList = grpRecs.filter(function(r) { return !r.cornerWrap && r.edge === ce.horizontal; });
                var vArmList = grpRecs.filter(function(r) { return !r.cornerWrap && r.edge === ce.vertical; });
                var hr = cwRec.wrapHorizontalRect;
                if (hr && hArmList.length) {
                    var cwStartH = Math.max(hr.x + hr.width + optGap, cwRec.wrapReserveH > 0 ? cwRec.wrapReserveH : 0);
                    var cwEndH = Math.min(hr.x - optGap, cwRec.wrapReserveH > 0 ? (width - cwRec.wrapReserveH) : hr.x);
                    _packArm(hArmList, ce.horizontal, ce.hStart, cwStartH, cwEndH, width, postMap, posUpdates);
                }
                var vr = cwRec.wrapVerticalRect;
                if (vr && vArmList.length) {
                    var cwStartV = Math.max(vr.y + vr.height + optGap, cwRec.wrapReserveV > 0 ? cwRec.wrapReserveV : 0);
                    var cwEndV = Math.min(vr.y - optGap, cwRec.wrapReserveV > 0 ? (height - cwRec.wrapReserveV) : vr.y);
                    _packArm(vArmList, ce.vertical, ce.vStart, cwStartV, cwEndV, height, postMap, posUpdates);
                }
                return;
            }
            var mIds = g.memberIds || [];
            if (mIds.length < 2) return;
            var edgeKey = g.edge;
            var horiz = edgeKey === "top" || edgeKey === "bottom";
            var edgeLen = horiz ? width : height;
            if (!(edgeLen > 0)) return;
            var postList = mIds.map(function(id) { return postMap[id]; })
                .filter(function(r) { return r && !r.cornerWrap && r.edge === edgeKey && r.span > 0; })
                .sort(function(a, b) {
                    var aa = preRecMap[a.id]?.along ?? a.along;
                    var ab = preRecMap[b.id]?.along ?? b.along;
                    return aa - ab || String(a.id).localeCompare(String(b.id));
                });
            if (postList.length < 2) return;
            var lowB = Infinity, highB = -Infinity;
            postList.forEach(function(r) {
                if (Number.isFinite(r.edgeStart)) lowB = Math.min(lowB, r.edgeStart);
                if (Number.isFinite(r.edgeEnd)) highB = Math.max(highB, r.edgeEnd);
            });
            if (!(highB > lowB)) { lowB = 0; highB = edgeLen; }

            if (!postList.some(function(r) { return r.locked; })) {
                var totalNewSpan = postList.reduce(function(s, r) { return s + r.span; }, 0)
                    + optGap * (postList.length - 1);
                if (totalNewSpan > highB - lowB) return;
                var preList = postList.map(function(r) { return preRecMap[r.id] || r; });
                var preStart = preList[0].along;
                var preLast = preList[preList.length - 1];
                var preEnd = preLast.along + preLast.span;
                var preCenter = (preStart + preEnd) * 0.5;
                var startPos;
                if (preStart <= lowB + 12 || postList[0].alignment === "start")
                    startPos = preStart;
                else if (preEnd >= highB - 12 || postList[postList.length - 1].alignment === "end")
                    startPos = preEnd - totalNewSpan;
                else
                    startPos = preCenter - totalNewSpan * 0.5;
                startPos = Math.max(lowB, Math.min(highB - totalNewSpan, startPos));
                var curL = startPos;
                for (var pi = 0; pi < postList.length; ++pi) {
                    posUpdates[postList[pi].id] = bounded((curL + postList[pi].span * 0.5) / edgeLen, 0.5, 0, 1);
                    curL += postList[pi].span + optGap;
                }
            } else {
                var ui = 0;
                while (ui < postList.length) {
                    if (postList[ui].locked) { ui++; continue; }
                    var uStart = ui;
                    while (ui < postList.length && !postList[ui].locked) ui++;
                    var uEnd = ui - 1;
                    var slice = postList.slice(uStart, uEnd + 1);
                    var sliceSpan = slice.reduce(function(s, r) { return s + r.span; }, 0)
                        + optGap * (slice.length - 1);
                    var leftAnchor = uStart > 0 ? postList[uStart - 1] : null;
                    var rightAnchor = uEnd + 1 < postList.length ? postList[uEnd + 1] : null;
                    if (rightAnchor) {
                        var prevBound = leftAnchor ? (leftAnchor.along + leftAnchor.span + optGap) : lowB;
                        var rBound = rightAnchor.along - optGap;
                        if (rBound - prevBound + 0.5 >= sliceSpan) {
                            var cEnd = rBound;
                            for (var si = slice.length - 1; si >= 0; --si) {
                                posUpdates[slice[si].id] = bounded((cEnd - slice[si].span * 0.5) / edgeLen, 0.5, 0, 1);
                                cEnd -= (slice[si].span + optGap);
                            }
                        }
                    } else if (leftAnchor) {
                        var lBound = leftAnchor.along + leftAnchor.span + optGap;
                        if (highB - lBound + 0.5 >= sliceSpan) {
                            var cStart = lBound;
                            for (var sj = 0; sj < slice.length; ++sj) {
                                posUpdates[slice[sj].id] = bounded((cStart + slice[sj].span * 0.5) / edgeLen, 0.5, 0, 1);
                                cStart += slice[sj].span + optGap;
                            }
                        }
                    }
                }
            }
        });

        var updKeys = Object.keys(posUpdates);
        if (!updKeys.length) break;
        var maxDelta = 0;
        working = normalize(working.map(function(p) {
            if (!p || posUpdates[p.id] === undefined) return p;
            var oldPos = Number(p.position);
            var nextPos = posUpdates[p.id];
            if (Number.isFinite(oldPos))
                maxDelta = Math.max(maxDelta, Math.abs(nextPos - oldPos));
            return Object.assign({}, p, { position: nextPos });
        }), "top");
        if (maxDelta < 1e-6) break;
    }
    return working;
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
    if(["remove","locked","enabled","joinCorner"].concat(placementKeys).indexOf(action)<0 && action!=="rotation" && action!=="cavaStyle" && action!=="autoHide" && action!=="autoHidePushWindows" && action!=="ungrouped" && action!=="moduleSetting" && action!=="resetModuleSettings")
        return deny("This action cannot be applied to modules");
    if(action==="moduleSetting" || action==="resetModuleSettings") {
        var firstKind = items[0].kind;
        if (CONFIGURABLE_MODULE_KINDS.indexOf(firstKind) < 0 || items.some(function(p) { return p.kind !== firstKind; }))
            return deny("Select module instances of the same configurable type");
        if (action === "moduleSetting") {
            var hasKey = value && typeof value === "object" && !Array.isArray(value) && typeof value.key === "string" && value.key.length > 0;
            var hasPatch = value && typeof value === "object" && !Array.isArray(value) && value.patch && typeof value.patch === "object" && !Array.isArray(value.patch);
            if (!hasKey && !hasPatch)
                return deny("Provide a valid module setting update");
        }
    }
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
        return deny("This module type cannot become an Island Module");
    var preRecords=(action==="rotation" && selection.ids.length>=2 && width>0 && height>0)
        ? (displayedRecords || geometry(placements,width,height,options,fontScale))
        : null;
    var isSizeChangeAction=(action==="size" || action==="customSize") && width>0 && height>0;
    var sizeEditOpts=isSizeChangeAction ? Object.assign({},options || {},{editing:true}) : null;
    var preSizeRecs=isSizeChangeAction ? geometry(placements,width,height,sizeEditOpts,fontScale) : null;
    var preSizeGroups=isSizeChangeAction
        ? moduleGroups(preSizeRecs,width,height,sizeEditOpts).filter(function(g) {
            return (g.memberIds || []).some(function(id) { return selection.ids.indexOf(id)>=0; });
        })
        : null;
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
                    var globalScale = Math.max(0.01, bounded(options?.size, 1, .6, 1.8));
                    update.size = p.cornerWrap === true
                        ? effectiveCornerWrapScale(p, placements, options)
                        : bounded(Math.round((moduleSize(p, options) / globalScale) * 100) / 100, 1, .6, 1.8);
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
                if (value !== p.edge && p.ungrouped === true)
                    update.ungrouped = false;
                var nextEdgeRot = _transferredRotation(p, value);
                if (nextEdgeRot === undefined)
                    update.rotation = undefined;
                else
                    update.rotation = nextEdgeRot;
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
                if (p.ungrouped === true)
                    update.ungrouped = false;
                if (value) {
                    update.detached = true;
                    update.joinCorner = false;
                } else {
                    update.detached = false;
                }
            }
            if(action==="ungrouped") {
                update.ungrouped = !!value;
            }
            if(action==="moduleSetting") {
                var mergedSettings = p.settings && typeof p.settings === "object" && !Array.isArray(p.settings)
                    ? Object.assign({}, p.settings)
                    : {};
                if (value.patch && typeof value.patch === "object" && !Array.isArray(value.patch)) {
                    Object.keys(value.patch).forEach(function(pk) {
                        if (value.patch[pk] === undefined) delete mergedSettings[pk];
                        else mergedSettings[pk] = value.patch[pk];
                    });
                } else {
                    if (value.value === undefined) delete mergedSettings[value.key];
                    else mergedSettings[value.key] = value.value;
                }
                update.settings = normalizeModuleSettingsForKind(p.kind, mergedSettings);
            }
            if(action==="resetModuleSettings") {
                if (value && typeof value === "object" && !Array.isArray(value))
                    update.settings = normalizeModuleSettingsForKind(p.kind, value);
                else
                    update.settings = undefined;
                if (p.kind === "dock") {
                    var preservedPins = Object.assign({}, update.settings || {});
                    var prevPins = toListArray(p.settings?.pinnedApps);
                    if (prevPins)
                        preservedPins.pinnedApps = prevPins;
                    var prevHidden = toListArray(p.settings?.hiddenPinnedApps);
                    if (prevHidden && prevHidden.length > 0)
                        preservedPins.hiddenPinnedApps = prevHidden;
                    update.settings = normalizeModuleSettingsForKind("dock", preservedPins);
                }
                if (p.kind === "cava")
                    update.cavaStyle = "bars";
            }
            return Object.assign({},p,update);
        });
    proposed=normalize(proposed,"top");
    var affectedBatchGids=[];
    items.forEach(function(p) {
        var g=explicitGroupId(p);
        if(g && affectedBatchGids.indexOf(g)<0) affectedBatchGids.push(g);
    });
    if(action==="remove" || action==="corner" || action==="cornerWrap" || action==="alignment") {
        if(affectedBatchGids.length>0 && width>0 && height>0)
            proposed=normalize(reconcileExplicitGroups(proposed,affectedBatchGids,width,height,options,fontScale),"top");
    } else if(action==="edge" || action==="detached") {
        // If only a subset of an explicit group is moved to another edge or toggled
        // detached/attached, detach that subset from its old groupId cleanly.
        var selLookup={};
        selection.ids.forEach(function(id) { selLookup[id]=true; });
        var partialBreak=false;
        var grpTotals={}, grpSelected={};
        proposed.forEach(function(p) {
            var gid=explicitGroupId(p);
            if(!gid)return;
            grpTotals[gid]=(grpTotals[gid]||0)+1;
            if(selLookup[p.id])grpSelected[gid]=(grpSelected[gid]||0)+1;
        });
        proposed=proposed.map(function(p) {
            var gid=explicitGroupId(p);
            if(gid && selLookup[p.id] && grpSelected[gid] < grpTotals[gid]) {
                partialBreak=true;
                var copy=Object.assign({},p);
                delete copy.groupId;
                return copy;
            }
            return p;
        });
        if(partialBreak) proposed=normalize(reconcileExplicitGroups(proposed,affectedBatchGids,width,height,options,fontScale),"top");
        // When moving a complete corner-bent group via action="edge", keep its linear arm
        // members packed beside the moved corner-wrap module on the destination edge.
        if(action==="edge" && !partialBreak && selection.ids.length>=2 && width>0 && height>0) {
            var movedSel=selection.ids.map(function(id) { return proposed.find(function(p) { return p && p.id===id; }); }).filter(function(p) { return !!p; });
            var movedCw=movedSel.find(function(p) { return p.cornerWrap===true; });
            if(movedCw && movedSel.some(function(p) { return p.cornerWrap!==true; })
                    && hasExplicitGroup(movedCw)
                    && movedSel.every(function(p) { return explicitGroupId(p)===explicitGroupId(movedCw); })) {
                var movedCorner=cornerWrapCorner(movedCw);
                var bentMove=bendGroupAtCorner(proposed,selection.ids,movedCorner,String(value),width,height,options,fontScale);
                if(!bentMove.rejected) proposed=bentMove.placements;
            }
        }
    }
    if(action==="rotation" && selection.ids.length>=2 && width>0 && height>0 && preRecords) {
        var optGap=bounded(options?.gap,8,0,32);
        var nearbyGap=optGap+16;
        var postRecords=geometry(proposed,width,height,options,fontScale);
        var preByEdge={};
        preRecords.forEach(function(r) {
            if(!r || selection.ids.indexOf(r.id)<0 || r.cornerWrap===true || r.span<=0)return;
            if(!preByEdge[r.edge])preByEdge[r.edge]=[];
            preByEdge[r.edge].push(r);
        });
        var posUpdates={};
        Object.keys(preByEdge).forEach(function(edgeKey) {
            var groupRecs=preByEdge[edgeKey].sort(function(a,b) {
                return a.along-b.along || a.id.localeCompare(b.id);
            });
            if(groupRecs.length<2)return;
            if(groupRecs.some(function(r) { return r.locked; }))return;
            var horizEdge=edgeKey==="top" || edgeKey==="bottom";
            var edgeLen=horizEdge ? width : height;
            if(!(edgeLen>0))return;
            var postMap={};
            postRecords.forEach(function(r) { if(r) postMap[r.id]=r; });
            var postList=[], preGaps=[], lowB=Infinity, highB=-Infinity;
            for(var gi=0; gi<groupRecs.length; gi++) {
                var gr=groupRecs[gi];
                var pr=postMap[gr.id];
                if(!pr || pr.edge!==edgeKey || !(pr.span>0))return;
                postList.push(pr);
                if(Number.isFinite(pr.edgeStart)) lowB=Math.min(lowB,pr.edgeStart);
                if(Number.isFinite(pr.edgeEnd)) highB=Math.max(highB,pr.edgeEnd);
                if(gi>0) {
                    var prevGr=groupRecs[gi-1];
                    var rawGap=Math.max(0,gr.along-(prevGr.along+prevGr.span));
                    preGaps.push(rawGap<=nearbyGap ? optGap : rawGap);
                }
            }
            if(!(highB>lowB)) { lowB=0; highB=edgeLen; }
            var totalNewSpan=postList.reduce(function(s,r) { return s+r.span; },0)
                + preGaps.reduce(function(s,g) { return s+g; },0);
            if(totalNewSpan>highB-lowB) {
                preGaps=preGaps.map(function() { return optGap; });
                totalNewSpan=postList.reduce(function(s,r) { return s+r.span; },0)+optGap*(postList.length-1);
            }
            var preCenter=(groupRecs[0].along+groupRecs[groupRecs.length-1].along+groupRecs[groupRecs.length-1].span)*0.5;
            var startPos=Math.max(lowB,Math.min(highB-totalNewSpan,preCenter-totalNewSpan*0.5));
            var cur=startPos;
            for(var pi=0; pi<postList.length; pi++) {
                var pRec=postList[pi];
                posUpdates[pRec.id]=bounded((cur+pRec.span*0.5)/edgeLen,0.5,0,1);
                if(pi<preGaps.length) cur+=pRec.span+preGaps[pi];
            }
        });
        if(Object.keys(posUpdates).length>0) {
            proposed=normalize(proposed.map(function(p) {
                return posUpdates[p.id]!==undefined ? Object.assign({},p,{position:posUpdates[p.id]}) : p;
            }),"top");
        }
    }
    if(isSizeChangeAction && preSizeGroups && preSizeGroups.length>0)
        proposed=repackGroupsPreservingLinks(proposed,preSizeGroups,preSizeRecs,width,height,options,fontScale);
    var failures=conflicts(geometry(proposed,width,height,options,fontScale));
    // A saved overfull layout can be repaired in several steps. Removing,
    // disabling or unlocking must remain available until the final layout fits.
    var repair=action==="remove" || (action==="enabled" && !value) || (action==="locked" && !value) || action==="cavaStyle" || action==="autoHide" || action==="autoHidePushWindows" || action==="ungrouped" || action==="moduleSetting" || action==="resetModuleSettings";
    if(failures.length && !repair)return deny(failures[0]);
    return {placements:proposed,rejected:""};
}
// Move a same-Edge group as one transaction using the production geometry.
// Preserve rendered offsets on that Edge. Across Edges, retain ordering and
// visible gaps while adapting spans to the destination's orientation/scale.
// A mixed-Edge selection has batch controls but cannot be dragged as one row.
function checkedGroupMove(placements,ids,primaryId,x,y,width,height,options,fontScale,snap,originRecords) {
    var originalPlacements=placements;
    var selection=selectedModules(placements,ids),items=selection.items;
    function deny(message) {return {placements:originalPlacements,guides:[],rejected:message};}
    if(!items.length || selection.ids.indexOf(primaryId)<0 || items.some(function(p) {return !p;}))
        return deny("The selection changed. Select the modules again.");
    if(items.length===1)return checkedMove(placements,primaryId,x,y,width,height,options,fontScale,snap);
    if(items.some(function(p) {return p.locked;}))return deny("Unlock every selected module before dragging the group");
    if(items.some(function(p) {return p.cornerWrap===true;}))return deny("Straighten bent corner modules before dragging the group.");
    var sourceEdge=items[0].edge;
    if(items.some(function(p) {return p.edge!==sourceEdge;}))return deny("Select modules on one Edge to drag together. Batch controls work across Edges.");
    var selSet={};
    selection.ids.forEach(function(id) { selSet[id]=true; });
    var sharedOutsiderGids=[];
    var selGidSet={};
    items.forEach(function(p) {
        var gid=explicitGroupId(p);
        if(gid) selGidSet[gid]=true;
    });
    placements.forEach(function(p) {
        if(!p || p.enabled===false || selSet[p.id]) return;
        var gid=explicitGroupId(p);
        if(gid && selGidSet[gid] && sharedOutsiderGids.indexOf(gid)<0)
            sharedOutsiderGids.push(gid);
    });
    if(sharedOutsiderGids.length>0 && width>0 && height>0) {
        var preReconciled=normalize(reconcileExplicitGroups(placements,sharedOutsiderGids,width,height,options,fontScale),"top");
        if(preReconciled!==placements) {
            placements=preReconciled;
            selection=selectedModules(placements,ids);
            items=selection.items;
        }
    }
    var source=(originRecords || geometry(placements,width,height,options,fontScale)).filter(function(r) {return selection.ids.indexOf(r.id)>=0;})
        .sort(function(a,b) {return a.along-b.along || a.id.localeCompare(b.id);});
    if(source.length!==items.length || source.some(function(p) {return p.span<=0;}))
        return deny("Enable and show every selected module before dragging the group");
    var location=project(x,y,width,height,options?.dragEdge),horizontal=location.edge==="top" || location.edge==="bottom";
    var length=horizontal ? width : height;
    var gapOpt=bounded(options?.gap,8,0,32),nearbyGap=gapOpt+16,preserveTight=options?.preserveGroupTightGap===true;
    function _sameIslandAdj(prevRec, curRec) {
        return Boolean(
            prevRec && curRec
            && prevRec.detached===true && curRec.detached===true
            && typeof prevRec.islandClusterKey==="string" && prevRec.islandClusterKey.length>0
            && prevRec.islandClusterKey===curRec.islandClusterKey
            && curRec.islandClusterIndex===prevRec.islandClusterIndex+1
        );
    }
    var subRuns=[];
    for (var sIdx=0; sIdx<source.length; sIdx++) {
        var prevSrc=sIdx>0 ? source[sIdx-1] : null;
        var curSrc=source[sIdx];
        var sGap=prevSrc ? Math.max(0,curSrc.along-prevSrc.along-prevSrc.span) : 0;
        if (!subRuns.length || (!_sameIslandAdj(prevSrc, curSrc) && sGap>nearbyGap)) subRuns.push([curSrc]);
        else subRuns[subRuns.length-1].push(curSrc);
    }
    var destinationById={};
    var candidateById={};
    subRuns.forEach(function(run) {
        var runPls=run.map(function(sr, ri) {
            var orig=placements.find(function(p) {return p && p.id===sr.id;});
            var next=Object.assign({},orig,{edge:location.edge,alignment:"start",position:bounded(0.01+ri*0.02,0.5,0.01,0.99)});
            if(location.edge!==orig.edge && orig.ungrouped===true)next.ungrouped=false;
            var nextGrpRot=_transferredRotation(orig, location.edge);
            if(nextGrpRot===undefined) delete next.rotation;
            else next.rotation=nextGrpRot;
            return next;
        });
        var runRecs=geometry(runPls,width,height,options,fontScale);
        runPls.forEach(function(np) {
            var r=runRecs.find(function(rec) {return rec && rec.id===np.id;});
            if (r) destinationById[np.id]=r;
            candidateById[np.id]=Object.assign({},np,{alignment:"free"});
        });
    });
    var offsets=[],cursor=0;
    for(var i=0;i<source.length;i++) {
        var record=destinationById[source[i].id];
        if(!record)return deny("This Edge hides a selected module. Adjust its width or size first.");
        if(i) {
            var rawMemberGap=Math.max(0,source[i].along-source[i-1].along-source[i-1].span);
            cursor+=(preserveTight && (_sameIslandAdj(source[i-1], source[i]) || rawMemberGap<=nearbyGap)) ? gapOpt : rawMemberGap;
        }
        offsets.push({id:source[i].id,along:cursor,span:record.span,padStart:Number(record.padStart)||0,padEnd:Number(record.padEnd)||0});cursor+=record.span;
    }
    var candidate=placements.map(function(p) {
        return candidateById[p.id] ? candidateById[p.id] : p;
    });
    var bounds=destinationById[primaryId];
    var low=bounds?.edgeStart ?? cornerInset(options,fontScale,length),high=bounds?.edgeEnd ?? length-low;
    if(cursor>high-low+1e-6)return deny("The selected group cannot fit on this Edge");
    var otherRecords=geometry(placements.filter(function(p) {return selection.ids.indexOf(p.id)<0;}),width,height,options,fontScale);
    var cwStartArmEnd=null,cwEndArmStart=null;
    otherRecords.forEach(function(r) {
        if(!r || r.capacityConflict)return;
        if(r.cornerWrap===true) {
            var cwCe=cornerEdges(r.wrapCorner || cornerWrapCorner(r));
            if(cwCe.horizontal===location.edge && Number(r.wrapReserveH)>0) {
                var hRect=r.wrapHorizontalRect;
                if(cwCe.hStart) {
                    low=Math.max(low,Number(r.wrapReserveH));
                    if(hRect) cwStartArmEnd=cwStartArmEnd===null ? (hRect.x+hRect.width) : Math.max(cwStartArmEnd,hRect.x+hRect.width);
                } else {
                    high=Math.min(high,length-Number(r.wrapReserveH));
                    if(hRect) cwEndArmStart=cwEndArmStart===null ? hRect.x : Math.min(cwEndArmStart,hRect.x);
                }
            }
            if(cwCe.vertical===location.edge && Number(r.wrapReserveV)>0) {
                var vRect=r.wrapVerticalRect;
                if(cwCe.vStart) {
                    low=Math.max(low,Number(r.wrapReserveV));
                    if(vRect) cwStartArmEnd=cwStartArmEnd===null ? (vRect.y+vRect.height) : Math.max(cwStartArmEnd,vRect.y+vRect.height);
                } else {
                    high=Math.min(high,length-Number(r.wrapReserveV));
                    if(vRect) cwEndArmStart=cwEndArmStart===null ? vRect.y : Math.min(cwEndArmStart,vRect.y);
                }
            }
        } else if(r.edge===location.edge) {
            if(Number.isFinite(r.edgeStart)) low=Math.max(low,r.edgeStart);
            if(Number.isFinite(r.edgeEnd)) high=Math.min(high,r.edgeEnd);
        }
    });
    var primary=offsets.find(function(p) {return p.id===primaryId;});
    var start=Math.max(low,Math.min(high-cursor,location.position*length-primary.along-primary.span/2)),guides=[];
    var outsiders=otherRecords
        .filter(function(r) {return r.edge===location.edge&&r.cornerWrap!==true&&!r.capacityConflict;})
        .sort(function(a,b) {return a.along-b.along;});
    if(snap) {
        var gap=bounded(options?.gap,8,0,32);
        var targets=[
            {start:(length-cursor)/2,line:length/2,label:"Center",priority:0},
            {start:low,line:low,label:cwStartArmEnd!==null ? (Math.round(gap)+" px gap") : "Start",priority:1},
            {start:high-cursor,line:high,label:cwEndArmStart!==null ? (Math.round(gap)+" px gap") : "End",priority:1},
            {start:length*0.25-cursor/2,line:length*0.25,label:"25%",priority:3},
            {start:length*0.75-cursor/2,line:length*0.75,label:"75%",priority:3}
        ];
        outsiders.forEach(function(p) {
            targets.push({start:p.along-gap-cursor,line:p.along-gap,label:Math.round(gap)+" px gap",priority:2});
            targets.push({start:p.along+p.span+gap,line:p.along+p.span+gap,label:Math.round(gap)+" px gap",priority:2});
        });
        var bandPeers=[];
        if(cwStartArmEnd!==null) bandPeers.push({along:0,span:cwStartArmEnd});
        outsiders.forEach(function(p) { bandPeers.push(p); });
        if(cwEndArmStart!==null) bandPeers.push({along:cwEndArmStart,span:Math.max(0,length-cwEndArmStart)});
        for (var sIdx = 0; sIdx + 1 < bandPeers.length; sIdx++) {
            var prevMod = bandPeers[sIdx], nextMod = bandPeers[sIdx + 1];
            var freeBand = nextMod.along - (prevMod.along + prevMod.span);
            if (freeBand >= cursor + 4) {
                var eqCenter = (prevMod.along + prevMod.span + nextMod.along) / 2;
                var halfGap = Math.round((freeBand - cursor) / 2);
                targets.push({start:eqCenter-cursor/2,line:eqCenter,label:"Equal "+halfGap+" px",priority:1});
            }
        }
        var opposite = location.edge==="top" ? "bottom" : location.edge==="bottom" ? "top" : location.edge==="left" ? "right" : "left";
        otherRecords.filter(function(p) {return p.edge===opposite && !p.capacityConflict;}).forEach(function(p) {
            var oppCenter = p.along + p.span/2;
            targets.push({start:oppCenter-cursor/2,line:oppCenter,label:"Mirror",priority:2});
        });
        var target=targets.filter(function(t) {return t.start>=low-0.5 && t.start+cursor<=high+0.5;})
            .sort(function(a,b) {
                var da=Math.abs(a.start-start), db=Math.abs(b.start-start);
                if (Math.abs(da-db) < 0.75) return (a.priority ?? 2) - (b.priority ?? 2);
                return da - db;
            })[0];
        if(target && Math.abs(target.start-start)<=10){start=target.start;guides=[{horizontal:horizontal,along:target.line,label:target.label}];}
    }
    // Fit the whole group into one free band rather than letting a neighbor
    // split its members during the normal collision pass. Keep every outsider's
    // placement/lock intent intact; reject if no contiguous band is available.
    var spacing=bounded(options?.gap,8,0,32);
    function _bestBandStart(lowB, highB, desired, bandOutsiders, bandCursor, bandSpacing) {
        var useOutsiders = bandOutsiders || outsiders;
        var useCursor = bandCursor !== undefined ? bandCursor : cursor;
        var useSpacing = bandSpacing !== undefined ? bandSpacing : spacing;
        if (useCursor > highB - lowB + 1e-6) return null;
        var bds=[],cEnd=lowB;
        useOutsiders.forEach(function(r) {
            var s=Math.max(cEnd,lowB);
            var e=Math.min(highB,Math.max(s,r.along-useSpacing));
            bds.push({start:s,end:e});
            cEnd=Math.max(cEnd,r.along+r.span+useSpacing);
        });
        bds.push({start:Math.max(cEnd,lowB),end:highB});
        var valid=bds.filter(function(b) {return b.end-b.start>=useCursor-1e-7;})
            .map(function(b) {return Math.max(b.start,Math.min(b.end-useCursor,desired));})
            .sort(function(a,b) {return Math.abs(a-desired)-Math.abs(b-desired) || a-b;});
        return valid.length ? valid[0] : null;
    }
    function _placeAtStart(sVal) {
        return normalize(candidate.map(function(p) {
            var offset=offsets.find(function(r) {return r.id===p.id;});
            return offset ? Object.assign({},p,{position:(sVal+offset.along+offset.span/2)/length}) : p;
        }),"top");
    }
    var fit0=_bestBandStart(low,high,start);
    if(fit0===null) {
        var probeCandidate=_placeAtStart(Math.max(low,Math.min(Math.max(low,high-cursor),start)));
        var probeActual=geometry(probeCandidate,width,height,options,fontScale);
        if (!conflicts(probeActual).length) {
            var probeEdgeRecs=probeActual.filter(function(r) {return r && r.edge===location.edge && r.cornerWrap!==true;});
            var probeScale=probeEdgeRecs[0]?.layoutScale ?? 1;
            var effSpacing=spacing*probeScale;
            var probeOuts=probeEdgeRecs.filter(function(r) {return selection.ids.indexOf(r.id)<0;}).sort(function(a,b) {return a.along-b.along;});
            var effOffsets=[],effCursor=0;
            for (var oi=0; oi<offsets.length; oi++) {
                var pr=probeEdgeRecs.find(function(r) {return r.id===offsets[oi].id;});
                if (!pr) { effCursor=Infinity; break; }
                if (oi>0) {
                    var rawG=Math.max(0,offsets[oi].along-offsets[oi-1].along-offsets[oi-1].span);
                    effCursor+=(preserveTight ? effSpacing : rawG*probeScale);
                }
                effOffsets.push({id:offsets[oi].id,along:effCursor,span:pr.span,padStart:Number(pr.padStart)||0,padEnd:Number(pr.padEnd)||0});
                effCursor+=pr.span;
            }
            var compPrimary=effOffsets.find(function(p) {return p.id===primaryId;});
            if (compPrimary && Number.isFinite(effCursor)) {
                var compDesired=Math.max(low,Math.min(high-effCursor,location.position*length-compPrimary.along-compPrimary.span/2));
                var compFit=_bestBandStart(low,high,compDesired,probeOuts,effCursor,effSpacing);
                if (compFit!==null) {
                    offsets=effOffsets;
                    cursor=effCursor;
                    outsiders=probeOuts;
                    spacing=effSpacing;
                    fit0=compFit;
                }
            }
        }
    }
    if(fit0===null)return deny("The group is blocked here. Move it to free space or move modules separately.");
    if(Math.abs(fit0-start)>.05)guides=[];
    start=fit0;
    candidate=_placeAtStart(start);
    var actual=geometry(candidate,width,height,options,fontScale);
    for(var conv=0; conv<2; conv++) {
        var ap=actual.find(function(r) {return r.id===primaryId;});
        if(!ap || !(ap.edgeStart>low+0.05 || ap.edgeEnd<high-0.05))
            break;
        low=Math.max(low,ap.edgeStart);
        high=Math.min(high,ap.edgeEnd);
        var nextFit=_bestBandStart(low,high,start);
        if(nextFit===null)return deny("The group is blocked here. Move it to free space or move modules separately.");
        if(Math.abs(nextFit-start)>.05)guides=[];
        start=nextFit;
        candidate=_placeAtStart(start);
        actual=geometry(candidate,width,height,options,fontScale);
    }
    var failures=conflicts(actual);
    if(failures.length)return deny(failures[0]);
    if(offsets.some(function(p) {
        var r=actual.find(function(r) {return r.id===p.id;});
        if (!r) return true;
        if (Math.abs(r.span-p.span)<=.05)
            return Math.abs(r.along-start-p.along)>.05;
        if (r.span < p.span && ((r.layoutScale ?? 1) < 1 - 1e-6 || r.elasticCompressed === true)) {
            if (r.along < low - 0.5 || r.along + r.span > high + 0.5) return true;
            var actualOutsiders = actual.filter(function(ar) {
                return ar && ar.edge === location.edge && ar.cornerWrap !== true && selection.ids.indexOf(ar.id) < 0;
            });
            var groupRecs = offsets.map(function(o) { return actual.find(function(ar) { return ar.id === o.id; }); }).filter(Boolean);
            var gMin = Math.min.apply(null, groupRecs.map(function(gr) { return gr.along; }));
            var gMax = Math.max.apply(null, groupRecs.map(function(gr) { return gr.along + gr.span; }));
            return actualOutsiders.some(function(ao) { return ao.along + ao.span > gMin + 0.5 && ao.along < gMax - 0.5; });
        }
        // Allow non-overlapping cap trimming only when placing next to an adjacent joined peer
        // reduces boundary padStart/padEnd without displacing the module's center or slot bounds.
        var maxCapTrim=(p.padStart||0)+(p.padEnd||0);
        if (!(r.detached===true && maxCapTrim>0 && r.span<p.span && (p.span-r.span)<=maxCapTrim+0.5))
            return true;
        var expectedCenter=start+p.along+p.span*0.5;
        var actualCenter=r.along+r.span*0.5;
        return Math.abs(actualCenter-expectedCenter)>0.5
            || r.along<start+p.along-0.5
            || r.along+r.span>start+p.along+p.span+0.5;
    }))return deny("The group is blocked here. Move it to free space or move modules separately.");
    if(sharedOutsiderGids.length>0 && width>0 && height>0) {
        var postReconciled=normalize(reconcileExplicitGroups(candidate,sharedOutsiderGids,width,height,options,fontScale),"top");
        if(postReconciled!==candidate) {
            var postFailures=conflicts(geometry(postReconciled,width,height,options,fontScale));
            if(!postFailures.length)
                candidate=postReconciled;
        }
    }
    if(snap && guides.length) {
        var leftNeighbor = null, rightNeighbor = null;
        outsiders.forEach(function(r) {
            if (r.along + r.span <= start + 0.5) leftNeighbor = r;
            else if (!rightNeighbor && r.along >= start + cursor - 0.5) rightNeighbor = r;
        });
        var leftEdgeEnd = leftNeighbor ? (leftNeighbor.along + leftNeighbor.span) : cwStartArmEnd;
        var rightEdgeStart = rightNeighbor ? rightNeighbor.along : cwEndArmStart;
        if (leftEdgeEnd !== null) {
            var lGap = Math.round(start - leftEdgeEnd);
            if (lGap >= 2 && lGap <= 360)
                guides.push({kind:"spacing",horizontal:horizontal,edge:location.edge,from:leftEdgeEnd,to:start,gapPx:lGap,label:lGap+" px"});
        }
        if (rightEdgeStart !== null) {
            var rGap = Math.round(rightEdgeStart - (start + cursor));
            if (rGap >= 2 && rGap <= 360)
                guides.push({kind:"spacing",horizontal:horizontal,edge:location.edge,from:start+cursor,to:rightEdgeStart,gapPx:rGap,label:rGap+" px"});
        }
    }
    return {placements:candidate,guides:guides,rejected:""};
}
function reorderGroupMember(placements, memberId, groupMemberIds, pointerCoord, width, height, options, fontScale) {
    function deny(message) { return { placements: placements, order: groupMemberIds || [], movedIndex: -1, changed: false, guides: [], rejected: message }; }
    var ids = Array.from(new Set(Array.from(groupMemberIds || [])));
    if (!memberId || ids.indexOf(memberId) < 0 || ids.length < 2)
        return deny("Select a module inside a group to reorder it");
    var members = ids.map(function(id) { return placements.find(function(p) { return p && p.id === id; }); });
    if (members.some(function(p) { return !p; }))
        return deny("The group changed. Select the module again.");
    var dragged = members.find(function(p) { return p.id === memberId; });
    if (dragged.locked)
        return deny("Unlock this module before moving it");
    if (members.some(function(p) { return p.locked; }))
        return deny("Unlock every module in this group before reordering");
    var edge = dragged.edge;
    var horizontal = edge === "top" || edge === "bottom";
    var length = horizontal ? width : height;
    if (!(length > 0)) return deny("Output geometry is not ready");
    var records = geometry(placements, width, height, options, fontScale);
    var recMap = {};
    records.forEach(function(r) { recMap[r.id] = r; });
    var ordered = ids.map(function(id) { return recMap[id]; })
        .filter(function(r) { return !!r && r.span > 0; })
        .sort(function(a, b) { return a.along - b.along || a.id.localeCompare(b.id); });
    if (ordered.length !== ids.length)
        return deny("Every grouped module must be visible to reorder");
    var gap = bounded(options?.gap, 8, 0, 32);
    var low = ordered[0].edgeStart;
    var high = ordered[0].edgeEnd;
    var groupStart = ordered[0].along;
    var totalSpan = ordered.reduce(function(sum, r) { return sum + r.span; }, 0) + gap * (ordered.length - 1);
    var anchorStart = Math.max(low, Math.min(high - totalSpan, groupStart));
    var draggedRec = recMap[memberId];
    var peers = ordered.filter(function(r) { return r.id !== memberId; });
    var currentIndex = ordered.findIndex(function(r) { return r.id === memberId; });
    var bestIdx = currentIndex;
    var bestDist = Infinity;
    for (var k = 0; k <= peers.length; k++) {
        var c = anchorStart;
        for (var j = 0; j < k; j++)
            c += peers[j].span + gap;
        var candCenter = c + draggedRec.span * 0.5;
        var dist = Math.abs(candCenter - pointerCoord);
        if (dist < bestDist - 0.5) {
            bestDist = dist;
            bestIdx = k;
        }
    }
    var newOrderRecs = peers.slice(0, bestIdx).concat([draggedRec], peers.slice(bestIdx));
    var newOrderIds = newOrderRecs.map(function(r) { return r.id; });
    var changed = newOrderIds.some(function(id, idx) { return id !== ordered[idx].id; });
    if (!changed)
        return { placements: placements, order: newOrderIds, movedIndex: bestIdx, changed: false, guides: [], rejected: "" };
    var sharedAlign = members.every(function(p) { return p.alignment === members[0].alignment; })
        ? members[0].alignment : "free";
    var isJoinedIslandOrder = (options?.edgeJoinModules?.[edge] === true
            || (hasExplicitGroup(members[0]) && members.every(function(p) { return explicitGroupId(p) === explicitGroupId(members[0]); })))
        && newOrderRecs.every(function(r) { return r.detached === true && r.cornerWrap !== true; });
    function reorderedSpanFor(r, idx) {
        if (!isJoinedIslandOrder || !Number.isFinite(r.padStart))
            return r.span;
        var capStart = r.padStart + (Number(r.soloPadStart) || 0);
        var capEnd = r.padEnd + (Number(r.soloPadEnd) || 0);
        var inner = Number.isFinite(r.innerSpan) ? r.innerSpan : Math.max(1, r.span - r.padStart - r.padEnd);
        return Math.max(1, Math.round(inner + (idx === 0 ? capStart : 0) + (idx === newOrderRecs.length - 1 ? capEnd : 0)));
    }
    var newTotalSpan = newOrderRecs.reduce(function(sum, r, idx) { return sum + reorderedSpanFor(r, idx); }, 0) + gap * (newOrderRecs.length - 1);
    var cursor = Math.max(low, Math.min(high - newTotalSpan, anchorStart));
    var posById = {};
    newOrderRecs.forEach(function(r, idx) {
        var nextSpan = reorderedSpanFor(r, idx);
        posById[r.id] = bounded((cursor + nextSpan * 0.5) / length, 0.5, 0, 1);
        cursor += nextSpan + gap;
    });
    // Also reorder group slots in the placements array so shared "start"/"center"/"end"
    // alignments (which pack in placement order) preserve the exact new member order.
    var slotIndices = [];
    var updatedById = {};
    placements.forEach(function(p, idx) {
        if (posById[p.id] !== undefined) {
            slotIndices.push(idx);
            updatedById[p.id] = Object.assign({}, p, { position: posById[p.id], alignment: sharedAlign });
        }
    });
    var reorderedList = placements.slice();
    for (var sIdx = 0; sIdx < slotIndices.length && sIdx < newOrderIds.length; sIdx++) {
        reorderedList[slotIndices[sIdx]] = updatedById[newOrderIds[sIdx]];
    }
    var proposed = normalize(reorderedList, "top");
    var failures = conflicts(geometry(proposed, width, height, options, fontScale));
    if (failures.length)
        return deny(failures[0]);
    return { placements: proposed, order: newOrderIds, movedIndex: bestIdx, changed: true, guides: [], rejected: "" };
}
function detachFromGroup(placements, memberId, groupMemberIds, pointerX, pointerY, width, height, options, fontScale) {
    function deny(message) { return { placements: placements, detachedEdge: "", rejected: message }; }
    var ids = Array.from(new Set(Array.from(groupMemberIds || [])));
    var target = placements.find(function(p) { return p && p.id === memberId; });
    if (!target) return deny("This module is no longer available");
    if (target.locked) return deny("Unlock this module before detaching it from the group");
    var sourceEdge = target.edge;
    var horizontal = sourceEdge === "top" || sourceEdge === "bottom";
    var length = horizontal ? width : height;
    var records = geometry(placements, width, height, options, fontScale);
    var recMap = {};
    records.forEach(function(r) { recMap[r.id] = r; });
    var ordered = ids.map(function(id) { return recMap[id]; })
        .filter(function(r) { return !!r && r.span > 0; })
        .sort(function(a, b) { return a.along - b.along || a.id.localeCompare(b.id); });
    var targetRec = recMap[memberId];
    var remaining = ordered.filter(function(r) { return r.id !== memberId; });
    var remainingUpdates = {};
    var gap = bounded(options?.gap, 8, 0, 32);
    var remStart = 0, remTotal = 0, low = 0, high = length;
    if (remaining.length >= 1 && ordered.length >= 2 && length > 0) {
        low = ordered[0].edgeStart;
        high = ordered[0].edgeEnd;
        var oldCenter = (ordered[0].along + ordered[ordered.length - 1].along + ordered[ordered.length - 1].span) * 0.5;
        remTotal = remaining.reduce(function(sum, r) { return sum + r.span; }, 0) + gap * Math.max(0, remaining.length - 1);
        remStart = Math.max(low, Math.min(high - remTotal, oldCenter - remTotal * 0.5));
        var cur = remStart;
        remaining.forEach(function(r) {
            var orig = placements.find(function(p) { return p && p.id === r.id; });
            if (orig && !orig.locked) {
                remainingUpdates[r.id] = { position: bounded((cur + r.span * 0.5) / length, 0.5, 0, 1) };
            }
            cur += r.span + gap;
        });
    }
    var loc = Number.isFinite(pointerX) && Number.isFinite(pointerY)
        ? project(pointerX, pointerY, width, height)
        : { edge: sourceEdge, position: target.position };
    // When pulled perpendicular off the same edge while still over the remaining group's
    // span, pop the detached module cleanly to the nearer side outside the group rather
    // than splitting the remaining group in two.
    if (loc.edge === sourceEdge && remaining.length >= 1 && length > 0 && targetRec && targetRec.span > 0) {
        var ptrCoord = horizontal ? pointerX : pointerY;
        var sepGap = Math.max(gap + 24, 36);
        var remEnd = remStart + remTotal;
        var remCenter = (remStart + remEnd) * 0.5;
        var halfT = targetRec.span * 0.5;
        if (Number.isFinite(ptrCoord) && ptrCoord >= remStart - halfT - sepGap * 0.5 && ptrCoord <= remEnd + halfT + sepGap * 0.5) {
            var leftCenter = remStart - sepGap - halfT;
            var rightCenter = remEnd + sepGap + halfT;
            var fitsLeft = leftCenter - halfT >= low;
            var fitsRight = rightCenter + halfT <= high;
            if (ptrCoord < remCenter && fitsLeft)
                loc = { edge: sourceEdge, position: bounded(leftCenter / length, 0.5, 0, 1) };
            else if (fitsRight)
                loc = { edge: sourceEdge, position: bounded(rightCenter / length, 0.5, 0, 1) };
            else if (fitsLeft)
                loc = { edge: sourceEdge, position: bounded(leftCenter / length, 0.5, 0, 1) };
        }
    }
    var targetHadExplicitGroup = hasExplicitGroup(target);
    var targetOldGid = explicitGroupId(target);
    var targetUpdate = { edge: loc.edge, position: loc.position, alignment: "free" };
    if (options?.edgeJoinModules?.[loc.edge] === true || !targetHadExplicitGroup)
        targetUpdate.ungrouped = true;
    if (target.cornerWrap !== true) {
        var nextDetachRot = _transferredRotation(target, loc.edge);
        if (nextDetachRot === undefined)
            delete targetUpdate.rotation;
        else
            targetUpdate.rotation = nextDetachRot;
    }
    var proposed = normalize(placements.map(function(p) {
        if (p.id === memberId) {
            var updated = Object.assign({}, p, targetUpdate);
            if (targetHadExplicitGroup) delete updated.groupId;
            return updated;
        }
        if (remainingUpdates[p.id]) return Object.assign({}, p, remainingUpdates[p.id]);
        return p;
    }), "top");
    proposed = normalize(reconcileExplicitGroups(proposed, targetOldGid ? [targetOldGid] : [], width, height, options, fontScale), "top");
    var failures = conflicts(geometry(proposed, width, height, options, fontScale));
    if (failures.length) {
        // Fallback: keep detached flag in place on source edge if destination edge is full.
        var fallbackProposed = normalize(placements.map(function(p) {
            if (p.id === memberId) {
                var fb = Object.assign({}, p, { alignment: "free" });
                if (options?.edgeJoinModules?.[sourceEdge] === true || !targetHadExplicitGroup)
                    fb.ungrouped = true;
                if (targetHadExplicitGroup) delete fb.groupId;
                return fb;
            }
            return p;
        }), "top");
        fallbackProposed = normalize(reconcileExplicitGroups(fallbackProposed, targetOldGid ? [targetOldGid] : [], width, height, options, fontScale), "top");
        var fbFailures = conflicts(geometry(fallbackProposed, width, height, options, fontScale));
        if (fbFailures.length) return deny(failures[0]);
        return { placements: fallbackProposed, detachedEdge: sourceEdge, rejected: "" };
    }
    return { placements: proposed, detachedEdge: loc.edge, rejected: "" };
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
        profiles.push(Object.assign({},existing,{outputName:outputName,placements:normalized,unifiedLaunchersConfigured:true,dockModuleMigrated:true,gap:bounded(gap,8,0,32),
            edgeSizes:edgeMap(edgeSizes ?? current.edgeSizes),singleModuleExpansion:expansion,size:scale,edgeThicknesses:thicknesses,edgeWidthAffectsModules:affects,edgeJoinModules:joins,edgeModuleRadii:radii,edgeRoundZeroCorners:zeroCorners}));
        return {"abyss.modules.outputLayouts":profiles};
    }
    return {"abyss.modules.configured":true,"abyss.modules.unifiedLaunchersConfigured":true,"abyss.modules.dockModuleMigrated":true,"abyss.modules.placements":normalized,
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
        var measured = _measuredExtent(p, options);
        if (!options?.editing && Number.isFinite(measured) && measured <= 0) return depth;
        var rot = normalizeRotation(p.rotation,edge);
        var parallel = isParallelToEdge(edge,rot);
        var rotVert = isVerticalRotation(rot);
        var natural = Number.isFinite(measured) && !(options?.editing && measured<1) ? Math.max(0,measured)
            : placementDefaultExtent(p,options,rotVert)*bounded(fontScale,1,.7,2);
        var fs = bounded(fontScale,1,.7,2);
        var crossBase = parallel ? moduleCrossBase(p,options,fs)*size : natural*size;
        return Math.max(depth,crossBase*p.depth+16);
    },0);
}
function cornerWrapBandDepth(p, options, fontScale, minimum, sizeOverride) {
    var fs = bounded(fontScale, 1, 0.7, 2);
    var size = Number.isFinite(sizeOverride) ? sizeOverride : moduleSize(p, options);
    if (size <= 0) return 0;
    if (p.kind === "cava")
        return Math.max(14, Math.round(bounded(options?.cavaHeight, 22, 10, 30) * fs * size + 10));
    var effMin = scaledMinimumDepth(minimum, size);
    if (p.kind === "dock")
        return Math.max(effMin, Math.round(dockSlotSize(p, options) * size) + 16);
    return Math.max(effMin, Math.max(8, 32 * fs * size) + 16);
}
function modulePaintedDepth(p, edge, options, fontScale, thickness, minimum, attachedStripDepth, sizeOverride) {
    if (!p || !p.enabled) return 0;
    var size = Number.isFinite(sizeOverride) ? sizeOverride : moduleSize(p, options);
    if (size <= 0) return 0;
    var measured = _measuredExtent(p, options);
    if (!options?.editing && Number.isFinite(measured) && measured <= 0) return 0;
    var fs = bounded(fontScale, 1, .7, 2);
    if (p.cornerWrap === true) {
        var ce = cornerEdges(cornerWrapCorner(p));
        if (ce.horizontal !== edge && ce.vertical !== edge) return 0;
        if (p.detached === true) {
            var cwPadCross = Math.max(4, Math.round(5 * fs * size));
            var cwInnerT = p.kind === "cava"
                ? Math.max(8, (bounded(options?.cavaHeight, 22, 10, 30) + 10) * fs * size)
                : (p.kind === "dock"
                    ? Math.max(36, dockSlotSize(p, options) * size)
                    : Math.max(8, 32 * fs * size));
            var cwOuterT = cwInnerT + cwPadCross * 2;
            var cwFloatOffset = detachedEdgeOffset(edge, options, fontScale, attachedStripDepth);
            return Math.ceil(cwFloatOffset + cwOuterT + 6);
        }
        return Math.ceil(cornerWrapBandDepth(p, options, fontScale, minimum, size));
    }
    if (p.edge !== edge) return 0;
    var unified = isUnifiedKind(p.kind);
    if (unified && unifiedLauncherMode(options, p.kind) !== "module") return 0;
    var rot = normalizeRotation(p.rotation, edge);
    var horizontal = edge === "top" || edge === "bottom";
    var parallel = isParallelToEdge(edge, rot);
    var rotVert = isVerticalRotation(rot);
    var natural = p.detached === true
        ? detachedNaturalSpan(p, options, fs, horizontal)
        : (Number.isFinite(measured) && !(options?.editing && measured < 1)
            ? Math.max(0, measured)
            : placementDefaultExtent(p, options, rotVert) * fs);
    var cross = parallel ? moduleCrossBase(p, options, fs) * size : natural * size;
    var protrude = Math.max(0, Number(p.protrudeOffset) || 0);
    if (p.detached === true) {
        var along = parallel ? natural * size : moduleCrossBase(p, options, fs) * size;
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
    var effMin = scaledMinimumDepth(minimum, size);
    return Math.ceil(Math.max(effMin, cross * depthMul + 16, cross + 16) + protrude);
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
            var measured = _measuredExtent(p, options);
            return options?.editing || !Number.isFinite(measured) || measured > 0;
        });
        var effMin = stripMinimumDepth(enabled, edge, options, minimum);
        var attachedStrip = insets[edge];
        if (enabled.length && (options?.edgeWidthAffectsModules?.[edge]!==false
                && (enabled.length!==1 || options?.singleModuleExpansion?.[edge]!=="local")))
            attachedStrip = Math.max(attachedStrip, effMin, stripDepth(enabled,edge,options,fontScale));
        if (enabled.length && (reservation || (options?.edgeWidthAffectsModules?.[edge]!==false
                && (enabled.length!==1 || options?.singleModuleExpansion?.[edge]!=="local"))))
            insets[edge] = Math.max(insets[edge],effMin,stripDepth(enabled,edge,options,fontScale));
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
    var allValidRecords = records.filter(function(p) {return !p.capacityConflict && (!isUnifiedKind(p.kind) || options?.editing || unifiedLauncherMode(options,p.kind)==="module");});
    records=allValidRecords.filter(function(p) {return p.detached !== true;});
    function _surfaceOverlapsDetached(surf) {
        if (!surf) return false;
        for (var di = 0; di < allValidRecords.length; ++di) {
            var dp = allValidRecords[di];
            if (!dp || dp.detached !== true) continue;
            var boxes = dp.cornerWrap === true
                ? [dp.wrapHorizontalRect, dp.wrapVerticalRect]
                : (dp.content ? [dp.content] : []);
            for (var bi = 0; bi < boxes.length; ++bi) {
                var b = boxes[bi];
                if (!b) continue;
                if (surf.x + surf.width > b.x + 0.5 && b.x + b.width > surf.x + 0.5
                        && surf.y + surf.height > b.y + 0.5 && b.y + b.height > surf.y + 0.5)
                    return true;
            }
        }
        return false;
    }
    var fsRev = (options?.fullscreenRevealProgress !== undefined && options?.fullscreenRevealProgress !== null)
        ? bounded(options.fullscreenRevealProgress, 1, 0, 1)
        : 1;
    function moduleRevealFor(p) {
        if (options?.editing && !options?.animateEditReveal)
            return 1;
        var autoHidden = effectiveModuleAutoHide(p, options?.legacyBarAutoHide);
        if (options?.revealProgressById) {
            var raw = options.revealProgressById[p.id];
            if (raw === undefined || raw === null)
                return options?.editing ? 1 : (autoHidden ? (options?.autoHideRevealedById?.[p.id] ? 1 : 0) : 1);
            return bounded(raw, 1, 0, 1);
        }
        return 1;
    }
    function revealProgressFor(p) {
        return moduleRevealFor(p) * fsRev;
    }
    var cornerWrapSurfaces = [];
    records.forEach(function(p) {
        if (p.cornerWrap !== true) return;
        var rev = revealProgressFor(p);
        if (rev <= 0.001) return;
        var isAutoHidden = effectiveModuleAutoHide(p, options?.legacyBarAutoHide) && (!options?.editing || rev < 0.999);
        var ce = cornerEdges(p.wrapCorner || cornerWrapCorner(p));
        var isCava = p.kind === "cava";
        var pad = isCava ? 4 : 8;
        var bandDepth = cornerWrapBandDepth(p, options, fontScale, minimum, p.cornerWrapSize);
        if (!(bandDepth > 0)) return;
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
        var resolvedWrapCorner = p.wrapCorner || cornerWrapCorner(p);
        var hRec = {ownerId: p.id, kind: p.kind, edge: ce.horizontal, surface: hSurface, content: p.wrapHorizontalRect || p.content,
            span: armH, along: ce.hStart ? 0 : width - armH, depth: bandDepth * rev, progress: rev, mass: 1, cornerWrapArm: true,
            wrapCorner: resolvedWrapCorner,
            autoHide: isAutoHidden, groupId: explicitGroupId(p),
            radius: Math.min(rawHRad, maxTipH)};
        var vRec = {ownerId: p.id, kind: p.kind, edge: ce.vertical, surface: vSurface, content: p.wrapVerticalRect || p.content,
            span: armV, along: ce.vStart ? 0 : height - armV, depth: bandDepth * rev, progress: rev, mass: 1, cornerWrapArm: true,
            wrapCorner: resolvedWrapCorner,
            autoHide: isAutoHidden, groupId: explicitGroupId(p),
            radius: Math.min(rawVRad, maxTipV)};
        cornerWrapSurfaces.push(hRec, vRec);
    });
    var visibleCornerWraps = allValidRecords.filter(function(r) { return r && r.cornerWrap === true && revealProgressFor(r) > 0.001; });
    var linearRecords = records.filter(function(p) { return p.cornerWrap !== true; });
    var cornerContextRecords = linearRecords.concat(visibleCornerWraps);
    var surfaces=linearRecords.filter(function(p) {
        return isUnifiedKind(p.kind) || edgeThickness(options,p.edge)===0 || ((!options?.editing || options?.animateEditReveal) && (effectiveModuleAutoHide(p, options?.legacyBarAutoHide) || moduleRevealFor(p) < 0.999)) || Number(p.protrudeOffset)>.5 || options?.edgeWidthAffectsModules?.[p.edge]===false || options?.singleModuleExpansion?.[p.edge]==="local"
            && linearRecords.filter(function(other) {
                return other.edge===p.edge && !isUnifiedKind(other.kind)
                    && (options?.editing || !effectiveModuleAutoHide(other, options?.legacyBarAutoHide));
            }).length===1;
    }).filter(function(p) {
        return revealProgressFor(p) > 0.001;
    }).map(function(p) {
        // Geometry records express depth in pixels, unlike placement depth's
        // multiplier. Derive the paint extent from the packed foreground so
        // resizing unified launchers scales both their icon and local bump.
        var rev = revealProgressFor(p);
        var isAutoHidden = effectiveModuleAutoHide(p, options?.legacyBarAutoHide) && (!options?.editing || rev < 0.999);
        var isSlidingReveal = isAutoHidden || ((!options?.editing || options?.animateEditReveal) && rev < 0.999);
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
            : (isCava ? Math.max(edgeThickness(options, p.edge), cavaSidebarProtruding ? 12 : 14) : scaledMinimumDepth(minimum, moduleSize(p, options)));
        var fullDepth = cavaSidebarProtruding
            ? Math.max(edgeFloor, cross + pad * 2) + protrude
            : ((isCava && cavaParallel)
                ? Math.max(edgeFloor, Math.ceil(8 + (rawCross + cross) * 0.5 + 5)) + protrude
                : Math.max(edgeFloor, cross + (isCava ? 16 : pad * 2)) + protrude);
        var depth = isSlidingReveal ? (fullDepth * rev) : fullDepth;
        // Slide auto-hidden and conditional linear surfaces smoothly past
        // AbyssField's fillet support so they never pop into/out of existence at rev ~ 0.001.
        var linearHideShift = (isSlidingReveal && rev < 0.999) ? (1 - rev) * (fullDepth + 48) : 0;
        var effDepth = isSlidingReveal ? fullDepth : depth;
        var padStart = pad, padEnd = pad;
        for (var di = 0; di < allValidRecords.length; ++di) {
            var dp = allValidRecords[di];
            if (!dp || dp.id === p.id || dp.detached !== true)
                continue;
            var dpBox = null, dpStart = 0, dpEnd = 0;
            if (dp.cornerWrap === true) {
                var dce = cornerEdges(dp.wrapCorner || cornerWrapCorner(dp));
                if (dce.horizontal === p.edge && dp.wrapHorizontalRect) {
                    dpBox = dp.wrapHorizontalRect;
                    dpStart = dpBox.x;
                    dpEnd = dpBox.x + dpBox.width;
                } else if (dce.vertical === p.edge && dp.wrapVerticalRect) {
                    dpBox = dp.wrapVerticalRect;
                    dpStart = dpBox.y;
                    dpEnd = dpBox.y + dpBox.height;
                }
            } else if (dp.edge === p.edge && dp.span > 0 && dp.content) {
                dpBox = dp.content;
                dpStart = dp.along;
                dpEnd = dp.along + dp.span;
            }
            if (!dpBox) continue;
            var dpNearCross = p.edge === "top" ? dpBox.y
                : p.edge === "bottom" ? (height - dpBox.y - dpBox.height)
                : p.edge === "left" ? dpBox.x
                : (width - dpBox.x - dpBox.width);
            if (dpNearCross >= effDepth - 0.5) continue;
            if (dpEnd <= p.along + 0.5 && p.along - dpEnd < padStart)
                padStart = Math.max(0, Math.floor(p.along - dpEnd));
            if (dpStart >= p.along + p.span - 0.5 && dpStart - (p.along + p.span) < padEnd)
                padEnd = Math.max(0, Math.floor(dpStart - (p.along + p.span)));
        }
        var surface = p.edge==="top" ? {x:p.along-padStart,y:-50-linearHideShift,width:p.span+padStart+padEnd,height:effDepth+50}
            : p.edge==="bottom" ? {x:p.along-padStart,y:height-effDepth+linearHideShift,width:p.span+padStart+padEnd,height:effDepth+50}
            : p.edge==="left" ? {x:-50-linearHideShift,y:p.along-padStart,width:effDepth+50,height:p.span+padStart+padEnd}
            : {x:width-effDepth+linearHideShift,y:p.along-padStart,width:effDepth+50,height:p.span+padStart+padEnd};
        var along=p.along,span=p.span;
        var corner=p.joinCorner !== false ? cornerForModule(cornerContextRecords,p.id,width,height) : "";
        if(corner) {
            var horizontal=p.edge==="top" || p.edge==="bottom";
            var length=horizontal ? width : height;
            var start=corner==="left" || corner==="top";
            var joinedSurf=Object.assign({},surface);
            if(horizontal) {
                if(start) { joinedSurf.width+=joinedSurf.x+50;joinedSurf.x=-50; }
                else joinedSurf.width=width+50-joinedSurf.x;
            } else {
                if(start) { joinedSurf.height+=joinedSurf.y+50;joinedSurf.y=-50; }
                else joinedSurf.height=height+50-joinedSurf.y;
            }
            if(!_surfaceOverlapsDetached(joinedSurf)) {
                surface=joinedSurf;
                span=start ? p.along+p.span : length-p.along;
                along=start ? 0 : p.along;
            }
        }
        var record={kind:p.kind,edge:p.edge,surface:surface,content:p.content,span:span,along:along,depth:depth,progress:rev,mass:1,autoHide:isAutoHidden,ungrouped:p.ungrouped===true,groupId:explicitGroupId(p),ownerId:p.id};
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
        var prevGid = previous ? explicitGroupId(previous) : "";
        var curGid = explicitGroupId(record);
        var groupMatch = (prevGid || curGid)
            ? (prevGid.length > 0 && prevGid === curGid)
            : (options?.edgeJoinModules?.[record.edge]===true);
        var canMerge = (options?.edgeWidthAffectsModules?.[record.edge]===false || edgeThickness(options,record.edge)===0)
            && groupMatch
            && previous?.edge===record.edge
            && !previous.ungrouped && !record.ungrouped
            && Math.abs((previous.progress ?? 1) - (record.progress ?? 1)) < 0.015
            && record.along-previous.along-previous.span<=nearby;
        if (canMerge) {
            var a=previous.surface,b=record.surface;
            var x=Math.min(a.x,b.x),y=Math.min(a.y,b.y);
            var mergedSurf={x:x,y:y,width:Math.max(a.x+a.width,b.x+b.width)-x,height:Math.max(a.y+a.height,b.y+b.height)-y};
            if (!_surfaceOverlapsDetached(mergedSurf)) {
                // Only paint is joined. Packed module items and their input bounds
                // keep their identities and dimensions, including mixed depths.
                previous.span=Math.max(previous.span,record.along+record.span-previous.along);
                previous.depth=Math.max(previous.depth,record.depth);
                previous.surface=mergedSurf;
                if ((previous.progress ?? 1) >= 0.985 && (record.progress ?? 1) >= 0.985)
                    previous.progress = Math.max(previous.progress ?? 1, record.progress ?? 1);
                return;
            }
        }
        result.push(record);
    });
    // Weld nearby joined linear strips seamlessly onto matching corner-wrap arms.
    var remaining = [];
    result.forEach(function(record) {
        var recGid = explicitGroupId(record);
        var allowJoin = !record.ungrouped
            && (options?.edgeWidthAffectsModules?.[record.edge]===false || edgeThickness(options,record.edge)===0)
            && (recGid.length > 0 || options?.edgeJoinModules?.[record.edge]===true);
        var arm = allowJoin ? cornerWrapSurfaces.find(function(cw) {
            if (!cw || cw.cornerWrapArm !== true || cw.edge !== record.edge) return false;
            var cwGid = explicitGroupId(cw);
            if (recGid || cwGid) {
                if (recGid !== cwGid) return false;
            } else if (options?.edgeJoinModules?.[record.edge] !== true) {
                return false;
            }
            if (Math.abs((cw.progress ?? 1) - (record.progress ?? 1)) >= 0.015) return false;
            var gapA = record.along - (cw.along + cw.span);
            var gapB = cw.along - (record.along + record.span);
            if (!((record.along >= cw.along - 4 && gapA <= nearby)
                    || (cw.along >= record.along - 4 && gapB <= nearby)))
                return false;
            var sa = cw.surface, sb = record.surface;
            var sx = Math.min(sa.x, sb.x), sy = Math.min(sa.y, sb.y);
            var mergedArm = {x: sx, y: sy, width: Math.max(sa.x + sa.width, sb.x + sb.width) - sx, height: Math.max(sa.y + sa.height, sb.y + sb.height) - sy};
            return !_surfaceOverlapsDetached(mergedArm);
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
function clearanceInsets(insets, localRecords, edge, along, span, popupOwnerKind, joinedEdge) {
    var result=Object.assign({left:0,top:0,right:0,bottom:0},insets || {});
    var recs = Array.from(localRecords || []);
    function _isExcluded(record) {
        if (!record) return true;
        // Corner-wrapped modules (including Cava) are anchored to screen corners
        // and never protrude into sidebars; popups must always clear both of
        // their arms instead of painting over them. Only straight protruding Cava
        // is excluded so Sidebars keep stable flush edges without circular feedback.
        if (record.kind === "cava" && record.cornerWrapArm === true)
            return false;
        if (popupOwnerKind) {
            if (Array.isArray(popupOwnerKind)) {
                if (popupOwnerKind.indexOf(record.kind) >= 0) return true;
            } else if (record.kind === popupOwnerKind) {
                return true;
            }
        }
        return false;
    }
    var matchedOwners = {};
    var matchedCorners = {};
    var hEdge = edge === "top" || edge === "bottom";
    var je = String(joinedEdge || "");
    if ((je === "top" || je === "bottom" || je === "left" || je === "right")
            && (je === "top" || je === "bottom") !== hEdge) {
        var vPart = hEdge ? edge : je;
        var hPart = hEdge ? je : edge;
        matchedCorners[vPart + (hPart === "left" ? "Left" : "Right")] = true;
    }
    // Pass 1: same-edge clearance + identify touched cornerWrap arms/owners.
    recs.forEach(function(record) {
        if (_isExcluded(record)) return;
        if (record.edge === edge && record.along - 8 < along + span && record.along + record.span + 8 > along) {
            result[edge] = Math.max(result[edge], record.depth);
            if (record.cornerWrapArm === true) {
                if (record.ownerId)
                    matchedOwners[String(record.ownerId)] = true;
                if (record.wrapCorner)
                    matchedCorners[String(record.wrapCorner)] = true;
            }
        }
    });
    // Pass 2: clear perpendicular cornerWrap arms belonging to matched owners or joined corner.
    if (Object.keys(matchedOwners).length > 0 || Object.keys(matchedCorners).length > 0) {
        recs.forEach(function(record) {
            if (!record || record.cornerWrapArm !== true || _isExcluded(record)) return;
            var ownerHit = Boolean(record.ownerId && matchedOwners[String(record.ownerId)]);
            var cornerHit = Boolean(record.wrapCorner && matchedCorners[String(record.wrapCorner)]);
            if ((ownerHit || cornerHit) && (record.edge in result))
                result[record.edge] = Math.max(result[record.edge], record.depth);
        });
    }
    return result;
}
function _groupRevealProgress(p, options) {
    if (options?.ignoreReveal === true)
        return 1;
    if (options?.editing && !options?.animateEditReveal)
        return 1;
    var autoHidden = effectiveModuleAutoHide(p, options?.legacyBarAutoHide);
    var raw = options?.revealProgressById ? options.revealProgressById[p.id] : undefined;
    if (raw === undefined || raw === null)
        return options?.editing ? 1 : (autoHidden ? (options?.autoHideRevealedById?.[p.id] ? 1 : 0) : 1);
    return bounded(raw, 1, 0, 1);
}
function moduleGroups(records, width, height, options) {
    if (!records || !records.length) return [];
    var ignoreReveal = Boolean(options?.ignoreReveal === true || (options?.editing && !options?.animateEditReveal));
    var nearby = bounded(options?.gap, 8, 0, 32) + 16;
    var edgeOrder = { top: 0, right: 1, bottom: 2, left: 3 };
    var allLinearByEdge = { top: [], right: [], bottom: [], left: [] };
    var legacyItems = [];
    var explicitBuckets = {};
    var explicitBucketOrder = [];

    function _toMemberItem(p) {
        var c = p.content;
        var horizontal = p.edge === "top" || p.edge === "bottom";
        var itemAlong = Number.isFinite(Number(p.along)) ? Number(p.along) : (horizontal ? c.x : c.y);
        var itemSpan = Number.isFinite(Number(p.span)) ? Number(p.span) : (horizontal ? c.width : c.height);
        var morphVal = Number.isFinite(Number(p.detachMorph)) ? bounded(p.detachMorph, p.detached === true ? 1 : 0, 0, 1) : (p.detached === true ? 1 : 0);
        return {
            id: p.id,
            kind: String(p.kind || ""),
            edge: p.edge,
            groupId: explicitGroupId(p),
            cornerWrap: p.cornerWrap === true,
            wrapCorner: p.cornerWrap === true ? String(p.wrapCorner || cornerWrapCorner(p)) : "",
            wrapThickness: Number(p.wrapThickness) || 0,
            wrapArcRadius: Number(p.wrapArcRadius) || 22,
            wrapHorizontalRect: p.wrapHorizontalRect || null,
            wrapVerticalRect: p.wrapVerticalRect || null,
            wrapReserveH: Number(p.wrapReserveH) || 0,
            wrapReserveV: Number(p.wrapReserveV) || 0,
            detached: p.detached === true || morphVal > 0.005,
            detachMorph: morphVal,
            autoHidden: effectiveModuleAutoHide(p, options?.legacyBarAutoHide),
            revealed: Boolean(options?.autoHideRevealedById?.[p.id]),
            horizontal: horizontal,
            along: itemAlong,
            span: itemSpan,
            endAlong: itemAlong + itemSpan,
            progress: _groupRevealProgress(p, options),
            soloPadStart: Number(p.soloPadStart) || 0,
            soloPadEnd: Number(p.soloPadEnd) || 0,
            islandClusterKey: String(p.islandClusterKey || ""),
            islandClusterIndex: Number.isFinite(Number(p.islandClusterIndex)) ? Number(p.islandClusterIndex) : -1,
            content: c
        };
    }

    Array.from(records).forEach(function(p) {
        if (!p || p.capacityConflict || !p.content)
            return;
        var c = p.content;
        if (!(c.width > 0 && c.height > 0))
            return;
        var recMorph = Number.isFinite(Number(p.detachMorph)) ? bounded(p.detachMorph, p.detached === true ? 1 : 0, 0, 1) : (p.detached === true ? 1 : 0);
        var isDetached = p.detached === true || recMorph > 0.005;
        if (p.cornerWrap !== true && allLinearByEdge[p.edge]) {
            var hLin = p.edge === "top" || p.edge === "bottom";
            var aLin = Number.isFinite(Number(p.along)) ? Number(p.along) : (hLin ? c.x : c.y);
            var sLin = Number.isFinite(Number(p.span)) ? Number(p.span) : (hLin ? c.width : c.height);
            allLinearByEdge[p.edge].push({ id: p.id, detached: isDetached, along: aLin, endAlong: aLin + sLin });
        }
        if (p.ungrouped === true)
            return;
        var gid = explicitGroupId(p);
        if (gid.length > 0) {
            var bKey = gid + "|" + (isDetached ? "1" : "0");
            if (!explicitBuckets[bKey]) {
                explicitBuckets[bKey] = [];
                explicitBucketOrder.push(bKey);
            }
            explicitBuckets[bKey].push(_toMemberItem(p));
            return;
        }
        if (p.cornerWrap === true)
            return;
        if (options?.edgeJoinModules?.[p.edge] !== true)
            return;
        if (!isDetached && options?.edgeWidthAffectsModules?.[p.edge] !== false && edgeThickness(options, p.edge) !== 0)
            return;
        legacyItems.push(_toMemberItem(p));
    });

    function _hasInterveningNonMember(edge, detached, prevEnd, curStart, allowedSet) {
        var list = allLinearByEdge[edge] || [];
        for (var i = 0; i < list.length; ++i) {
            var r = list[i];
            if (r.detached !== detached || allowedSet[r.id]) continue;
            if (r.along >= prevEnd - 0.5 && r.endAlong <= curStart + 0.5)
                return true;
        }
        return false;
    }

    function clusterByNearby(list, allowedSet) {
        var out = [];
        list.forEach(function(cur) {
            var curGrp = out[out.length - 1];
            var prev = curGrp ? curGrp.members[curGrp.members.length - 1] : null;
            var sameIslandAdj = Boolean(
                curGrp && prev
                && curGrp.detached && cur.detached
                && prev.islandClusterKey.length > 0
                && prev.islandClusterKey === cur.islandClusterKey
                && cur.islandClusterIndex === prev.islandClusterIndex + 1
            );
            var blocked = Boolean(curGrp && prev && allowedSet
                && _hasInterveningNonMember(cur.edge, cur.detached, curGrp.endAlong, cur.along, allowedSet));
            if (curGrp && curGrp.edge === cur.edge
                    && curGrp.detached === cur.detached
                    && curGrp.groupId === cur.groupId
                    && !blocked
                    && (sameIslandAdj || (cur.along - curGrp.endAlong) <= nearby)) {
                curGrp.endAlong = Math.max(curGrp.endAlong, cur.endAlong);
                curGrp.members.push(cur);
            } else {
                out.push({
                    edge: cur.edge,
                    groupId: cur.groupId || "",
                    detached: cur.detached,
                    horizontal: cur.horizontal,
                    cornerWrap: false,
                    endAlong: cur.endAlong,
                    members: [cur]
                });
            }
        });
        return out;
    }

    var rawGroups = [];

    // 1. Explicit per-module groupId groups (linear or corner-bent)
    explicitBucketOrder.forEach(function(bKey) {
        var bucket = explicitBuckets[bKey];
        if (!bucket || bucket.length < 2)
            return;
        var cwAttachedIds = {};
        var cwMember = bucket.find(function(m) { return m.cornerWrap === true; }) || null;
        if (cwMember) {
            var ce = cornerEdges(cwMember.wrapCorner);
            var hArm = bucket.filter(function(m) { return !m.cornerWrap && m.edge === ce.horizontal; })
                .sort(function(a, b) { return a.along - b.along || String(a.id).localeCompare(String(b.id)); });
            var vArm = bucket.filter(function(m) { return !m.cornerWrap && m.edge === ce.vertical; })
                .sort(function(a, b) { return a.along - b.along || String(a.id).localeCompare(String(b.id)); });
            var allowedSet = {};
            bucket.forEach(function(m) { allowedSet[m.id] = true; });
            var _armSameIslandAdj = function(a, b) {
                return Boolean(
                    a && b && a.detached && b.detached
                    && a.islandClusterKey.length > 0
                    && a.islandClusterKey === b.islandClusterKey
                    && b.islandClusterIndex === a.islandClusterIndex + 1
                );
            };
            var cwPadGap = cwMember.detached ? 0 : (cwMember.kind === "cava" ? 4 : 8);
            var attachedH = [];
            if (hArm.length && cwMember.wrapHorizontalRect) {
                var hr = cwMember.wrapHorizontalRect;
                if (ce.hStart) {
                    var hCursor = Math.max(hr.x + hr.width + cwPadGap, cwMember.wrapReserveH > 0 ? cwMember.wrapReserveH : 0);
                    for (var hi = 0; hi < hArm.length; ++hi) {
                        var hPrev = attachedH.length > 0 ? attachedH[attachedH.length - 1] : null;
                        var hAdj = hPrev ? _armSameIslandAdj(hPrev, hArm[hi]) : false;
                        if ((hAdj || hArm[hi].along - hCursor <= nearby) && !_hasInterveningNonMember(ce.horizontal, cwMember.detached, hCursor, hArm[hi].along, allowedSet)) {
                            attachedH.push(hArm[hi]);
                            hCursor = Math.max(hCursor, hArm[hi].endAlong);
                        } else break;
                    }
                } else {
                    var hEnd = Math.min(hr.x - cwPadGap, cwMember.wrapReserveH > 0 ? (width - cwMember.wrapReserveH) : hr.x);
                    for (var hj = hArm.length - 1; hj >= 0; --hj) {
                        var hNext = attachedH.length > 0 ? attachedH[0] : null;
                        var hAdjR = hNext ? _armSameIslandAdj(hArm[hj], hNext) : false;
                        if ((hAdjR || hEnd - hArm[hj].endAlong <= nearby) && !_hasInterveningNonMember(ce.horizontal, cwMember.detached, hArm[hj].endAlong, hEnd, allowedSet)) {
                            attachedH.unshift(hArm[hj]);
                            hEnd = Math.min(hEnd, hArm[hj].along);
                        } else break;
                    }
                }
            }
            var attachedV = [];
            if (vArm.length && cwMember.wrapVerticalRect) {
                var vr = cwMember.wrapVerticalRect;
                if (ce.vStart) {
                    var vCursor = Math.max(vr.y + vr.height + cwPadGap, cwMember.wrapReserveV > 0 ? cwMember.wrapReserveV : 0);
                    for (var vi = 0; vi < vArm.length; ++vi) {
                        var vPrev = attachedV.length > 0 ? attachedV[attachedV.length - 1] : null;
                        var vAdj = vPrev ? _armSameIslandAdj(vPrev, vArm[vi]) : false;
                        if ((vAdj || vArm[vi].along - vCursor <= nearby) && !_hasInterveningNonMember(ce.vertical, cwMember.detached, vCursor, vArm[vi].along, allowedSet)) {
                            attachedV.push(vArm[vi]);
                            vCursor = Math.max(vCursor, vArm[vi].endAlong);
                        } else break;
                    }
                } else {
                    var vEnd = Math.min(vr.y - cwPadGap, cwMember.wrapReserveV > 0 ? (height - cwMember.wrapReserveV) : vr.y);
                    for (var vj = vArm.length - 1; vj >= 0; --vj) {
                        var vNext = attachedV.length > 0 ? attachedV[0] : null;
                        var vAdjR = vNext ? _armSameIslandAdj(vArm[vj], vNext) : false;
                        if ((vAdjR || vEnd - vArm[vj].endAlong <= nearby) && !_hasInterveningNonMember(ce.vertical, cwMember.detached, vArm[vj].endAlong, vEnd, allowedSet)) {
                            attachedV.unshift(vArm[vj]);
                            vEnd = Math.min(vEnd, vArm[vj].along);
                        } else break;
                    }
                }
            }
            if (attachedH.length + attachedV.length >= 1) {
                var cwMembers;
                if (ce.hStart && ce.vStart) {
                    cwMembers = [cwMember].concat(attachedH, attachedV);
                } else if (!ce.hStart && ce.vStart) {
                    cwMembers = attachedH.concat([cwMember], attachedV);
                } else if (ce.hStart && !ce.vStart) {
                    cwMembers = attachedV.concat([cwMember], attachedH);
                } else {
                    cwMembers = attachedH.concat(attachedV, [cwMember]);
                }
                cwMembers.forEach(function(m) { cwAttachedIds[m.id] = true; });
                rawGroups.push({
                    edge: cwMember.edge,
                    groupId: cwMember.groupId,
                    detached: cwMember.detached,
                    horizontal: cwMember.horizontal,
                    cornerWrap: true,
                    wrapCorner: cwMember.wrapCorner,
                    cwMember: cwMember,
                    hArmMembers: attachedH,
                    vArmMembers: attachedV,
                    endAlong: cwMember.endAlong,
                    members: cwMembers
                });
            }
        }
        var linMembers = bucket.filter(function(m) { return !m.cornerWrap && !cwAttachedIds[m.id]; });
        if (linMembers.length < 2)
            return;
        linMembers.sort(function(a, b) {
            return (edgeOrder[a.edge] ?? 9) - (edgeOrder[b.edge] ?? 9)
                || a.along - b.along
                || String(a.id || "").localeCompare(String(b.id || ""));
        });
        var linAllowed = {};
        linMembers.forEach(function(m) { linAllowed[m.id] = true; });
        clusterByNearby(linMembers, linAllowed).forEach(function(g) {
            if (g.members.length >= 2)
                rawGroups.push(g);
        });
    });

    // 2. Legacy edgeJoinModules proximity groups (zero regression for existing saved configs/presets)
    if (legacyItems.length >= 2) {
        legacyItems.sort(function(a, b) {
            return (edgeOrder[a.edge] ?? 9) - (edgeOrder[b.edge] ?? 9)
                || (a.detached === b.detached ? 0 : (a.detached ? 1 : -1))
                || a.along - b.along
                || String(a.id || "").localeCompare(String(b.id || ""));
        });
        var legacyAllowed = {};
        legacyItems.forEach(function(m) { legacyAllowed[m.id] = true; });
        clusterByNearby(legacyItems, legacyAllowed).forEach(function(g) {
            if (g.members.length >= 2)
                rawGroups.push(g);
        });
    }

    if (!rawGroups.length)
        return [];

    var groups = [];
    rawGroups.forEach(function(rc) {
        var rcSortedIds = (rc.members || []).map(function(m) { return m.id; }).slice().sort();
        var rcStableKey = (rc.detached ? "island:" : "edge:") + rcSortedIds.join(",");
        if (ignoreReveal) {
            groups.push(Object.assign({}, rc, { _clusterStableKey: rcStableKey }));
            return;
        }
        var isSignalOnly = function(m) {
            return m.kind === "cava" || m.kind === "timer" || m.kind === "shellUpdate";
        };
        var hasAlwaysVisAnchor = rc.members.some(function(m) {
            return !m.autoHidden && m.progress > 0.001;
        });
        var hasActiveHoverAutoHide = rc.members.some(function(m) {
            return m.autoHidden && !isSignalOnly(m) && (m.progress > 0.001 || m.revealed);
        });
        var hasAnyActiveAutoHide = hasActiveHoverAutoHide || rc.members.some(function(m) {
            return m.autoHidden && (m.progress > 0.001 || m.revealed);
        });
        var activeMembers = rc.members.filter(function(m) {
            if (m.progress > 0.001)
                return true;
            if (hasAlwaysVisAnchor && m.autoHidden && (m.revealed || (hasActiveHoverAutoHide && !isSignalOnly(m))))
                return true;
            if (!hasAlwaysVisAnchor && hasAnyActiveAutoHide && m.autoHidden && m.revealed)
                return true;
            return false;
        });
        if (activeMembers.length < 2)
            return;
        if (rc.cornerWrap === true) {
            var activeSet = {};
            activeMembers.forEach(function(m) { activeSet[m.id] = true; });
            if (rc.cwMember && activeSet[rc.cwMember.id]) {
                var rcCe = cornerEdges(rc.cwMember.wrapCorner);
                var rawH = rc.hArmMembers || [];
                var rawV = rc.vArmMembers || [];
                var connectedH = [];
                var connectedV = [];
                var disconnectedLin = [];
                if (rcCe.hStart) {
                    var hGapHit = false;
                    for (var chi = 0; chi < rawH.length; ++chi) {
                        if (!activeSet[rawH[chi].id]) { hGapHit = true; continue; }
                        if (!hGapHit) connectedH.push(rawH[chi]);
                        else disconnectedLin.push(rawH[chi]);
                    }
                } else {
                    var hGapHitR = false;
                    for (var chj = rawH.length - 1; chj >= 0; --chj) {
                        if (!activeSet[rawH[chj].id]) { hGapHitR = true; continue; }
                        if (!hGapHitR) connectedH.unshift(rawH[chj]);
                        else disconnectedLin.unshift(rawH[chj]);
                    }
                }
                if (rcCe.vStart) {
                    var vGapHit = false;
                    for (var cvi = 0; cvi < rawV.length; ++cvi) {
                        if (!activeSet[rawV[cvi].id]) { vGapHit = true; continue; }
                        if (!vGapHit) connectedV.push(rawV[cvi]);
                        else disconnectedLin.push(rawV[cvi]);
                    }
                } else {
                    var vGapHitR = false;
                    for (var cvj = rawV.length - 1; cvj >= 0; --cvj) {
                        if (!activeSet[rawV[cvj].id]) { vGapHitR = true; continue; }
                        if (!vGapHitR) connectedV.unshift(rawV[cvj]);
                        else disconnectedLin.unshift(rawV[cvj]);
                    }
                }
                if (connectedH.length + connectedV.length >= 1) {
                    var connMembers;
                    if (rcCe.hStart && rcCe.vStart)
                        connMembers = [rc.cwMember].concat(connectedH, connectedV);
                    else if (!rcCe.hStart && rcCe.vStart)
                        connMembers = connectedH.concat([rc.cwMember], connectedV);
                    else if (rcCe.hStart && !rcCe.vStart)
                        connMembers = connectedV.concat([rc.cwMember], connectedH);
                    else
                        connMembers = connectedH.concat(connectedV, [rc.cwMember]);
                    groups.push(Object.assign({}, rc, {
                        _clusterStableKey: rcStableKey,
                        members: connMembers,
                        hArmMembers: connectedH,
                        vArmMembers: connectedV
                    }));
                }
                if (disconnectedLin.length >= 2) {
                    disconnectedLin.sort(function(a, b) {
                        return (edgeOrder[a.edge] ?? 9) - (edgeOrder[b.edge] ?? 9)
                            || a.along - b.along
                            || String(a.id || "").localeCompare(String(b.id || ""));
                    });
                    var discAllowed = {};
                    disconnectedLin.forEach(function(m) { discAllowed[m.id] = true; });
                    var discSubs = clusterByNearby(disconnectedLin, discAllowed).filter(function(sub) {
                        return sub.members.length >= 2;
                    });
                    discSubs.forEach(function(sub) {
                        groups.push((connectedH.length + connectedV.length === 0 && discSubs.length === 1)
                            ? Object.assign({}, sub, { _clusterStableKey: rcStableKey })
                            : Object.assign({}, sub, { _parentClusterStableKey: rcStableKey }));
                    });
                }
            } else {
                var activeLin = activeMembers.filter(function(m) { return !m.cornerWrap; });
                if (activeLin.length >= 2) {
                    activeLin.sort(function(a, b) {
                        return (edgeOrder[a.edge] ?? 9) - (edgeOrder[b.edge] ?? 9)
                            || a.along - b.along
                            || String(a.id || "").localeCompare(String(b.id || ""));
                    });
                    var actAllowed = {};
                    activeLin.forEach(function(m) { actAllowed[m.id] = true; });
                    var linSubs = clusterByNearby(activeLin, actAllowed).filter(function(sub) {
                        return sub.members.length >= 2;
                    });
                    linSubs.forEach(function(sub) {
                        groups.push(linSubs.length === 1
                            ? Object.assign({}, sub, { _clusterStableKey: rcStableKey })
                            : Object.assign({}, sub, { _parentClusterStableKey: rcStableKey }));
                    });
                }
            }
            return;
        }
        var subAllowed = {};
        activeMembers.forEach(function(m) { subAllowed[m.id] = true; });
        var subs = clusterByNearby(activeMembers, subAllowed).filter(function(sub) {
            return sub.members.length >= 2;
        });
        subs.forEach(function(sub) {
            groups.push(subs.length === 1
                ? Object.assign({}, sub, { _clusterStableKey: rcStableKey })
                : Object.assign({}, sub, { _parentClusterStableKey: rcStableKey }));
        });
    });

    function _findRevealAnchors(members, minProg, maxProg) {
        var out = members.filter(function(m) {
            if (m.progress < 0.999) return false;
            if (!m.autoHidden) return true;
            return !options?.editing && m.revealed === true;
        });
        if (out.length === 0 && maxProg >= 0.999 && minProg < 0.999) {
            out = members.filter(function(m) {
                return m.progress >= 0.999 && (!m.autoHidden || m.revealed === true || !options?.autoHideRevealedById);
            });
        }
        return out;
    }

    function _collectAnchorRuns(members, anchorSet) {
        var runs = [];
        var i = 0;
        while (i < members.length) {
            if (!anchorSet[members[i].id]) {
                i += 1;
                continue;
            }
            var start = i;
            while (i + 1 < members.length && anchorSet[members[i + 1].id])
                i += 1;
            runs.push({ start: start, end: i });
            i += 1;
        }
        return runs;
    }

    function _memberStats(list, detachedFallback) {
        var minP = 1, maxP = 0, sumP = 0, sumM = 0, alwaysVis = 0, hasAuto = false;
        for (var i = 0; i < list.length; ++i) {
            var m = list[i];
            if (m.progress < minP) minP = m.progress;
            if (m.progress > maxP) maxP = m.progress;
            sumP += m.progress;
            sumM += Number.isFinite(Number(m.detachMorph)) ? m.detachMorph : (m.detached ? 1 : 0);
            if (!m.autoHidden) alwaysVis += 1;
            else hasAuto = true;
        }
        return {
            minProg: minP,
            maxProg: maxP,
            progAvg: list.length > 0 ? (sumP / list.length) : 1,
            detachMorph: list.length > 0 ? Math.max(0, Math.min(1, sumM / list.length)) : (detachedFallback ? 1 : 0),
            alwaysVisibleCount: alwaysVis,
            hasAlwaysVisible: alwaysVis > 0,
            hasAutoHidden: hasAuto
        };
    }

    var outGroups = [];
    groups.forEach(function(g) {
        if (!g.members || g.members.length < 2)
            return;
        var memberIds = g.members.map(function(m) { return m.id; });
        var sortedIds = memberIds.slice().sort();
        var baseStableKey = g._clusterStableKey || ((g.detached ? "island:" : "edge:") + sortedIds.join(","));
        var parentClusterKey = g._clusterStableKey || g._parentClusterStableKey || baseStableKey;
        var gStats = _memberStats(g.members, g.detached);
        var minProg = gStats.minProg, maxProg = gStats.maxProg;

        if (g.cornerWrap === true && g.cwMember) {
            var cw = g.cwMember;
            var ce = cornerEdges(cw.wrapCorner);
            var hMembers = g.hArmMembers || [];
            var vMembers = g.vArmMembers || [];
            var hBase = cw.wrapHorizontalRect || cw.content;
            var vBase = cw.wrapVerticalRect || cw.content;
            var hx0 = hBase.x, hy0 = hBase.y, hx1 = hBase.x + hBase.width, hy1 = hBase.y + hBase.height;
            var vx0 = vBase.x, vy0 = vBase.y, vx1 = vBase.x + vBase.width, vy1 = vBase.y + vBase.height;
            var cwThick = cw.wrapThickness || Math.max(hBase.height, vBase.width, 32);
            var hThick = Math.max(cwThick, hBase.height);
            var vThick = Math.max(cwThick, vBase.width);
            var maxThick = Math.max(hThick, vThick);
            hMembers.forEach(function(m, mi) {
                var c = m.content;
                var padL = (g.detached && mi === 0 && !ce.hStart) ? (m.soloPadStart || 0) : 0;
                var padR = (g.detached && mi === hMembers.length - 1 && ce.hStart) ? (m.soloPadEnd || 0) : 0;
                hx0 = Math.min(hx0, c.x - padL);
                hx1 = Math.max(hx1, c.x + c.width + padR);
                hy0 = Math.min(hy0, c.y);
                hy1 = Math.max(hy1, c.y + c.height);
                hThick = Math.max(hThick, c.height);
                maxThick = Math.max(maxThick, c.height);
            });
            vMembers.forEach(function(m, mi) {
                var c = m.content;
                var padT = (g.detached && mi === 0 && !ce.vStart) ? (m.soloPadStart || 0) : 0;
                var padB = (g.detached && mi === vMembers.length - 1 && ce.vStart) ? (m.soloPadEnd || 0) : 0;
                vy0 = Math.min(vy0, c.y - padT);
                vy1 = Math.max(vy1, c.y + c.height + padB);
                vx0 = Math.min(vx0, c.x);
                vx1 = Math.max(vx1, c.x + c.width);
                vThick = Math.max(vThick, c.width);
                maxThick = Math.max(maxThick, c.width);
            });
            var fullGx0 = Math.min(hx0, vx0);
            var fullGy0 = Math.min(hy0, vy0);
            var fullGx1 = Math.max(hx1, vx1);
            var fullGy1 = Math.max(hy1, vy1);

            var emitCornerGroup = function(segMembers, segHMembers, segVMembers, gx0, gy0, gx1, gy1, segProg, segMixed, segStableKey, segHThickOverride, segVThickOverride) {
                var sIds = segMembers.map(function(m) { return m.id; });
                var st = _memberStats(segMembers, g.detached);
                var gw = Math.max(0, gx1 - gx0);
                var gh = Math.max(0, gy1 - gy0);
                var effHThick = (Number.isFinite(Number(segHThickOverride)) && Number(segHThickOverride) > 0) ? Number(segHThickOverride) : hThick;
                var effVThick = (Number.isFinite(Number(segVThickOverride)) && Number(segVThickOverride) > 0) ? Number(segVThickOverride) : vThick;
                var effMaxThick = Math.max(effHThick, effVThick);
                var hRectOut = {
                    x: gx0,
                    y: ce.horizontal === "top" ? gy0 : Math.max(gy0, gy1 - effHThick),
                    width: gw,
                    height: Math.min(gh, effHThick)
                };
                var vRectOut = {
                    x: ce.vertical === "left" ? gx0 : Math.max(gx0, gx1 - effVThick),
                    y: gy0,
                    width: Math.min(gw, effVThick),
                    height: gh
                };
                outGroups.push({
                    key: "corner:" + cw.wrapCorner + ":" + sIds.join(","),
                    stableKey: segStableKey,
                    clusterStableKey: parentClusterKey,
                    edge: cw.edge,
                    groupId: g.groupId || "",
                    horizontal: cw.horizontal,
                    detached: g.detached,
                    detachMorph: st.detachMorph,
                    cornerWrap: true,
                    wrapCorner: cw.wrapCorner,
                    wrapThickness: effMaxThick,
                    wrapThicknessH: effHThick,
                    wrapThicknessV: effVThick,
                    wrapArcRadius: cw.wrapArcRadius,
                    wrapHorizontalRect: hRectOut,
                    wrapVerticalRect: vRectOut,
                    memberIds: sIds,
                    x: gx0,
                    y: gy0,
                    width: gw,
                    height: gh,
                    along: cw.horizontal ? gx0 : gy0,
                    span: cw.horizontal ? gw : gh,
                    progress: segProg,
                    mixedReveal: segMixed,
                    hasAlwaysVisible: st.hasAlwaysVisible,
                    alwaysVisibleCount: st.alwaysVisibleCount,
                    hasAutoHidden: st.hasAutoHidden
                });
            };

            var emitArmLinearGroup = function(segMembers, armEdge, armHoriz, sx0, sy0, sx1, sy1, segProg, segMixed, segStableKey) {
                var sIds = segMembers.map(function(m) { return m.id; });
                var st = _memberStats(segMembers, g.detached);
                var sw = Math.max(0, sx1 - sx0);
                var sh = Math.max(0, sy1 - sy0);
                outGroups.push({
                    key: armEdge + ":" + sIds.join(","),
                    stableKey: segStableKey,
                    clusterStableKey: parentClusterKey,
                    edge: armEdge,
                    groupId: g.groupId || "",
                    horizontal: armHoriz,
                    detached: g.detached,
                    detachMorph: st.detachMorph,
                    cornerWrap: false,
                    memberIds: sIds,
                    x: sx0,
                    y: sy0,
                    width: sw,
                    height: sh,
                    along: armHoriz ? sx0 : sy0,
                    span: armHoriz ? sw : sh,
                    progress: segProg,
                    mixedReveal: segMixed,
                    hasAlwaysVisible: st.hasAlwaysVisible,
                    alwaysVisibleCount: st.alwaysVisibleCount,
                    hasAutoHidden: st.hasAutoHidden
                });
            };

            if (ignoreReveal || minProg >= 0.999) {
                emitCornerGroup(g.members, hMembers, vMembers, fullGx0, fullGy0, fullGx1, fullGy1, 1, false, baseStableKey);
                return;
            }

            // Canonical 1D L-chain: far V-tip -> near V -> cw -> near H -> far H-tip
            var vChain = ce.vStart ? vMembers.slice().reverse() : vMembers.slice();
            var hChain = ce.hStart ? hMembers.slice() : hMembers.slice().reverse();
            var chain = vChain.concat([cw], hChain);
            var cwIdx = vChain.length;
            var cwAnchors = _findRevealAnchors(chain, minProg, maxProg);

            if (cwAnchors.length === 0) {
                emitCornerGroup(g.members, hMembers, vMembers, fullGx0, fullGy0, fullGx1, fullGy1, gStats.progAvg, false, baseStableKey);
                return;
            }

            var cwAnchorSet = {};
            cwAnchors.forEach(function(am) { cwAnchorSet[am.id] = true; });
            var cwRuns = _collectAnchorRuns(chain, cwAnchorSet);

            // Arc-length positions along chain for balanced multi-anchor gap splitting
            var chainArcStart = new Array(chain.length);
            var chainArcEnd = new Array(chain.length);
            var arcCursor = 0;
            for (var ci = 0; ci < chain.length; ++ci) {
                var cm = chain[ci];
                var cmLen = cm.cornerWrap === true
                    ? Math.max(1, (hBase.width + vBase.height) * 0.5)
                    : Math.max(1, cm.span);
                chainArcStart[ci] = arcCursor;
                chainArcEnd[ci] = arcCursor + cmLen;
                arcCursor += cmLen;
            }

            var cwSegs = cwRuns.map(function(run, ri) {
                var lLoad = 0, rLoad = 0, innerAutoLoad = 0;
                if (ri === 0) {
                    for (var li = 0; li < run.start; ++li)
                        lLoad += (chainArcEnd[li] - chainArcStart[li]);
                }
                if (ri === cwRuns.length - 1) {
                    for (var rj = run.end + 1; rj < chain.length; ++rj)
                        rLoad += (chainArcEnd[rj] - chainArcStart[rj]);
                }
                for (var ak = run.start; ak <= run.end; ++ak) {
                    if (chain[ak].autoHidden)
                        innerAutoLoad += (chainArcEnd[ak] - chainArcStart[ak]);
                }
                return {
                    anchorStart: run.start,
                    anchorEnd: run.end,
                    memStart: ri === 0 ? 0 : run.start,
                    memEnd: ri === cwRuns.length - 1 ? (chain.length - 1) : run.end,
                    firstAnchorId: chain[run.start].id,
                    assignedLoad: lLoad + rLoad + innerAutoLoad,
                    limitLow: null,   // meeting coordinate on lower-chain-index side
                    limitHigh: null   // meeting coordinate on higher-chain-index side
                };
            });

            var _boundaryCoordBetween = function(idxA, idxB) {
                // idxA < idxB are adjacent indices in chain (idxB === idxA + 1)
                var mA = chain[idxA], mB = chain[idxB];
                if (idxB < cwIdx) {
                    // Both on V-arm
                    return ce.vStart
                        ? (mA.along + mB.endAlong) * 0.5
                        : (mA.endAlong + mB.along) * 0.5;
                }
                if (idxA > cwIdx) {
                    // Both on H-arm
                    return ce.hStart
                        ? (mA.endAlong + mB.along) * 0.5
                        : (mA.along + mB.endAlong) * 0.5;
                }
                if (idxB === cwIdx) {
                    // V-arm member mA meeting cw's V-arm edge
                    var cwVEdge = ce.vStart ? (vBase.y + vBase.height) : vBase.y;
                    return ce.vStart
                        ? (mA.along + cwVEdge) * 0.5
                        : (mA.endAlong + cwVEdge) * 0.5;
                }
                // idxA === cwIdx: cw's H-arm edge meeting H-arm member mB
                var cwHEdge = ce.hStart ? (hBase.x + hBase.width) : hBase.x;
                return ce.hStart
                    ? (cwHEdge + mB.along) * 0.5
                    : (cwHEdge + mB.endAlong) * 0.5;
            };

            for (var cgi = 0; cgi < cwRuns.length - 1; ++cgi) {
                var cgStart = cwRuns[cgi].end + 1;
                var cgEnd = cwRuns[cgi + 1].start - 1;
                var cgLen = cgEnd - cgStart + 1;
                if (cgLen >= 2) {
                    var cgMid = (chainArcEnd[cwRuns[cgi].end] + chainArcStart[cwRuns[cgi + 1].start]) * 0.5;
                    var bestSplit = cgStart + 1;
                    var bestDist = Infinity;
                    for (var cs = cgStart + 1; cs <= cgEnd; ++cs) {
                        var splitArc = (chainArcEnd[cs - 1] + chainArcStart[cs]) * 0.5;
                        var dArc = Math.abs(splitArc - cgMid);
                        if (dArc < bestDist) {
                            bestDist = dArc;
                            bestSplit = cs;
                        }
                    }
                    var cMeet = _boundaryCoordBetween(bestSplit - 1, bestSplit);
                    cwSegs[cgi].memEnd = bestSplit - 1;
                    cwSegs[cgi].limitHigh = cMeet;
                    cwSegs[cgi].assignedLoad += (chainArcEnd[bestSplit - 1] - chainArcStart[cgStart]);
                    cwSegs[cgi + 1].memStart = bestSplit;
                    cwSegs[cgi + 1].limitLow = cMeet;
                    cwSegs[cgi + 1].assignedLoad += (chainArcEnd[cgEnd] - chainArcStart[bestSplit]);
                } else if (cgLen === 1) {
                    var assignHigh = false;
                    if (cwSegs[cgi].assignedLoad > cwSegs[cgi + 1].assignedLoad + 0.5)
                        assignHigh = true;
                    else if (cwSegs[cgi + 1].assignedLoad > cwSegs[cgi].assignedLoad + 0.5)
                        assignHigh = false;
                    else if (cgStart === cwIdx)
                        assignHigh = true; // Prefer H-arm anchor absorbing solo corner wrap cleanly
                    else if (cwRuns.length >= 3 && cgi === cwRuns.length - 2)
                        assignHigh = true;
                    var gArcLen = chainArcEnd[cgStart] - chainArcStart[cgStart];
                    if (assignHigh) {
                        cwSegs[cgi + 1].memStart = cgStart;
                        cwSegs[cgi + 1].limitLow = _boundaryCoordBetween(cgStart - 1, cgStart);
                        cwSegs[cgi + 1].assignedLoad += gArcLen;
                    } else {
                        cwSegs[cgi].memEnd = cgStart;
                        cwSegs[cgi].limitHigh = _boundaryCoordBetween(cgStart, cgStart + 1);
                        cwSegs[cgi].assignedLoad += gArcLen;
                    }
                }
            }

            var maxCwGroupNonAnchorP = 0;
            for (var cgp = 0; cgp < chain.length; ++cgp) {
                if (!cwAnchorSet[chain[cgp].id]) {
                    var cmp = bounded(chain[cgp].progress, 0, 0, 1);
                    if (cmp > maxCwGroupNonAnchorP) maxCwGroupNonAnchorP = cmp;
                }
            }

            var computedCwSegs = cwSegs.map(function(seg, si) {
                var segMembers = chain.slice(seg.memStart, seg.memEnd + 1);
                var segType = (seg.memStart <= cwIdx && seg.memEnd >= cwIdx)
                    ? "L"
                    : (seg.memEnd < cwIdx ? "V" : "H");
                var segHMembers = segMembers.filter(function(m) { return !m.cornerWrap && m.edge === ce.horizontal; })
                    .sort(function(a, b) { return a.along - b.along || String(a.id).localeCompare(String(b.id)); });
                var segVMembers = segMembers.filter(function(m) { return !m.cornerWrap && m.edge === ce.vertical; })
                    .sort(function(a, b) { return a.along - b.along || String(a.id).localeCompare(String(b.id)); });

                if (segType === "V" || segType === "H") {
                    var isH = segType === "H";
                    var sortedMems = isH ? segHMembers : segVMembers;
                    var anchorMems = sortedMems.filter(function(m) { return !!cwAnchorSet[m.id]; });
                    var aFirst = anchorMems[0];
                    var aLast = anchorMems[anchorMems.length - 1];
                    var aStartPad = g.detached ? (aFirst.soloPadStart || 0) : 0;
                    var aEndPad = g.detached ? (aLast.soloPadEnd || 0) : 0;
                    var aAlong0 = aFirst.along - aStartPad;
                    var aAlong1 = aLast.endAlong + aEndPad;
                    if (isH) {
                        if (seg.limitLow !== null) {
                            if (ce.hStart) aAlong0 = Math.max(aAlong0, seg.limitLow);
                            else aAlong1 = Math.min(aAlong1, seg.limitLow);
                        }
                        if (seg.limitHigh !== null) {
                            if (ce.hStart) aAlong1 = Math.min(aAlong1, seg.limitHigh);
                            else aAlong0 = Math.max(aAlong0, seg.limitHigh);
                        }
                    } else {
                        if (seg.limitLow !== null) {
                            if (ce.vStart) aAlong1 = Math.min(aAlong1, seg.limitLow);
                            else aAlong0 = Math.max(aAlong0, seg.limitLow);
                        }
                        if (seg.limitHigh !== null) {
                            if (ce.vStart) aAlong0 = Math.max(aAlong0, seg.limitHigh);
                            else aAlong1 = Math.min(aAlong1, seg.limitHigh);
                        }
                    }
                    var aCross0 = Infinity, aCross1 = -Infinity;
                    anchorMems.forEach(function(am) {
                        var ac = am.content;
                        var c0 = isH ? ac.y : ac.x;
                        var c1 = isH ? (ac.y + ac.height) : (ac.x + ac.width);
                        if (c0 < aCross0) aCross0 = c0;
                        if (c1 > aCross1) aCross1 = c1;
                    });
                    var fullArmCross0 = isH ? hy0 : vx0;
                    var fullArmCross1 = isH ? hy1 : vx1;
                    var sAlong0 = aAlong0, sAlong1 = aAlong1;
                    var maxNonAnchorP = 0;
                    for (var mi = seg.memStart; mi <= seg.memEnd; ++mi) {
                        var mm = chain[mi];
                        var mp = bounded(mm.progress, 0, 0, 1);
                        if (!cwAnchorSet[mm.id] && mp > maxNonAnchorP) maxNonAnchorP = mp;
                        var mA0 = mm.along;
                        var mA1 = mm.endAlong;
                        if (isH) {
                            if (mi === seg.memStart && seg.limitLow !== null) {
                                if (ce.hStart) mA0 = Math.min(mA0, seg.limitLow);
                                else mA1 = Math.max(mA1, seg.limitLow);
                            }
                            if (mi === seg.memEnd && seg.limitHigh !== null) {
                                if (ce.hStart) mA1 = Math.max(mA1, seg.limitHigh);
                                else mA0 = Math.min(mA0, seg.limitHigh);
                            }
                            if (mi === chain.length - 1 && g.detached) {
                                if (ce.hStart) mA1 = Math.max(mA1, mm.endAlong + (mm.soloPadEnd || 0));
                                else mA0 = Math.min(mA0, mm.along - (mm.soloPadStart || 0));
                            }
                        } else {
                            if (mi === seg.memStart && seg.limitLow !== null) {
                                if (ce.vStart) mA1 = Math.max(mA1, seg.limitLow);
                                else mA0 = Math.min(mA0, seg.limitLow);
                            }
                            if (mi === seg.memEnd && seg.limitHigh !== null) {
                                if (ce.vStart) mA0 = Math.min(mA0, seg.limitHigh);
                                else mA1 = Math.max(mA1, seg.limitHigh);
                            }
                            if (mi === 0 && g.detached) {
                                if (ce.vStart) mA1 = Math.max(mA1, mm.endAlong + (mm.soloPadEnd || 0));
                                else mA0 = Math.min(mA0, mm.along - (mm.soloPadStart || 0));
                            }
                        }
                        if (mA0 < aAlong0) sAlong0 = Math.min(sAlong0, aAlong0 + (mA0 - aAlong0) * mp);
                        if (mA1 > aAlong1) sAlong1 = Math.max(sAlong1, aAlong1 + (mA1 - aAlong1) * mp);
                    }
                    var pureAnchorArmSeg = (seg.memStart === seg.anchorStart && seg.memEnd === seg.anchorEnd);
                    var armCrossP = pureAnchorArmSeg ? maxCwGroupNonAnchorP : maxNonAnchorP;
                    var sCross0 = aCross0 + (fullArmCross0 - aCross0) * armCrossP;
                    var sCross1 = aCross1 + (fullArmCross1 - aCross1) * armCrossP;
                    var armNeedsCrossSync = Boolean(
                        g.detached && sortedMems.length === 1
                        && (Math.abs(aCross0 - fullArmCross0) > 0.5 || Math.abs(aCross1 - fullArmCross1) > 0.5)
                        && maxCwGroupNonAnchorP > 0.001
                    );
                    return {
                        segType: segType,
                        firstAnchorId: seg.firstAnchorId,
                        members: sortedMems,
                        hMembers: segHMembers,
                        vMembers: segVMembers,
                        x0: isH ? sAlong0 : sCross0,
                        y0: isH ? sCross0 : sAlong0,
                        x1: isH ? sAlong1 : sCross1,
                        y1: isH ? sCross1 : sAlong1,
                        segHThick: isH ? Math.max(0, sCross1 - sCross0) : 0,
                        segVThick: isH ? 0 : Math.max(0, sCross1 - sCross0),
                        needsCrossSync: armNeedsCrossSync,
                        cornerReached: false
                    };
                }

                // Type L segment (contains cw at cwIdx)
                var cwIsAnchorInSeg = Boolean(cwAnchorSet[cw.id]);
                var segAnchorMems = chain.slice(seg.anchorStart, seg.anchorEnd + 1);
                var segAnchorH = segAnchorMems.filter(function(m) { return !m.cornerWrap && m.edge === ce.horizontal; })
                    .sort(function(a, b) { return a.along - b.along || String(a.id).localeCompare(String(b.id)); });
                var segAnchorV = segAnchorMems.filter(function(m) { return !m.cornerWrap && m.edge === ce.vertical; })
                    .sort(function(a, b) { return a.along - b.along || String(a.id).localeCompare(String(b.id)); });
                var cax0 = Infinity, cay0 = Infinity, cax1 = -Infinity, cay1 = -Infinity;
                var aHThick = 0, aVThick = 0;
                segAnchorMems.forEach(function(am) {
                    var ab;
                    if (am.cornerWrap === true) {
                        ab = {
                            x0: Math.min(hBase.x, vBase.x),
                            y0: Math.min(hBase.y, vBase.y),
                            x1: Math.max(hBase.x + hBase.width, vBase.x + vBase.width),
                            y1: Math.max(hBase.y + hBase.height, vBase.y + vBase.height)
                        };
                        aHThick = Math.max(aHThick, cwThick, hBase.height);
                        aVThick = Math.max(aVThick, cwThick, vBase.width);
                    } else if (am.edge === ce.horizontal) {
                        var ahIdx = segAnchorH.indexOf(am);
                        var padL = (g.detached && ahIdx === 0 && (!ce.hStart || !cwIsAnchorInSeg)) ? (am.soloPadStart || 0) : 0;
                        var padR = (g.detached && ahIdx === segAnchorH.length - 1 && (ce.hStart || !cwIsAnchorInSeg)) ? (am.soloPadEnd || 0) : 0;
                        ab = { x0: am.content.x - padL, y0: am.content.y, x1: am.content.x + am.content.width + padR, y1: am.content.y + am.content.height };
                        aHThick = Math.max(aHThick, am.content.height);
                    } else {
                        var avIdx = segAnchorV.indexOf(am);
                        var padT = (g.detached && avIdx === 0 && (!ce.vStart || !cwIsAnchorInSeg)) ? (am.soloPadStart || 0) : 0;
                        var padB = (g.detached && avIdx === segAnchorV.length - 1 && (ce.vStart || !cwIsAnchorInSeg)) ? (am.soloPadEnd || 0) : 0;
                        ab = { x0: am.content.x, y0: am.content.y - padT, x1: am.content.x + am.content.width, y1: am.content.y + am.content.height + padB };
                        aVThick = Math.max(aVThick, am.content.width);
                    }
                    if (ab.x0 < cax0) cax0 = ab.x0;
                    if (ab.y0 < cay0) cay0 = ab.y0;
                    if (ab.x1 > cax1) cax1 = ab.x1;
                    if (ab.y1 > cay1) cay1 = ab.y1;
                });
                if (seg.limitLow !== null) {
                    if (ce.vStart) cay1 = Math.min(cay1, seg.limitLow);
                    else cay0 = Math.max(cay0, seg.limitLow);
                }
                if (seg.limitHigh !== null) {
                    if (ce.hStart) cax1 = Math.min(cax1, seg.limitHigh);
                    else cax0 = Math.max(cax0, seg.limitHigh);
                }
                if (aHThick <= 0) aHThick = Math.max(cwThick, hBase.height);
                if (aVThick <= 0) aVThick = Math.max(cwThick, vBase.width);

                var memberBoxes = {};
                var maxLNonAnchorP = 0;
                for (var bIdx = seg.memStart; bIdx <= seg.memEnd; ++bIdx) {
                    var bm = chain[bIdx];
                    var bmp = bounded(bm.progress, 0, 0, 1);
                    if (!cwAnchorSet[bm.id] && bmp > maxLNonAnchorP) maxLNonAnchorP = bmp;
                    var mbox;
                    if (bm.cornerWrap === true) {
                        mbox = {
                            x0: Math.min(hBase.x, vBase.x),
                            y0: Math.min(hBase.y, vBase.y),
                            x1: Math.max(hBase.x + hBase.width, vBase.x + vBase.width),
                            y1: Math.max(hBase.y + hBase.height, vBase.y + vBase.height)
                        };
                        if (bIdx === seg.memStart && seg.limitLow !== null) {
                            if (ce.vStart) mbox.y1 = Math.max(mbox.y1, seg.limitLow);
                            else mbox.y0 = Math.min(mbox.y0, seg.limitLow);
                        }
                        if (bIdx === seg.memEnd && seg.limitHigh !== null) {
                            if (ce.hStart) mbox.x1 = Math.max(mbox.x1, seg.limitHigh);
                            else mbox.x0 = Math.min(mbox.x0, seg.limitHigh);
                        }
                    } else if (bm.edge === ce.horizontal) {
                        var hOuterPadL = (g.detached && bIdx === chain.length - 1 && !ce.hStart) ? (bm.soloPadStart || 0) : 0;
                        var hOuterPadR = (g.detached && bIdx === chain.length - 1 && ce.hStart) ? (bm.soloPadEnd || 0) : 0;
                        mbox = {
                            x0: bm.content.x - hOuterPadL,
                            y0: bm.content.y,
                            x1: bm.content.x + bm.content.width + hOuterPadR,
                            y1: bm.content.y + bm.content.height
                        };
                        if (bIdx === seg.memEnd && seg.limitHigh !== null) {
                            if (ce.hStart) mbox.x1 = Math.max(mbox.x1, seg.limitHigh);
                            else mbox.x0 = Math.min(mbox.x0, seg.limitHigh);
                        }
                    } else {
                        var vOuterPadT = (g.detached && bIdx === 0 && !ce.vStart) ? (bm.soloPadStart || 0) : 0;
                        var vOuterPadB = (g.detached && bIdx === 0 && ce.vStart) ? (bm.soloPadEnd || 0) : 0;
                        mbox = {
                            x0: bm.content.x,
                            y0: bm.content.y - vOuterPadT,
                            x1: bm.content.x + bm.content.width,
                            y1: bm.content.y + bm.content.height + vOuterPadB
                        };
                        if (bIdx === seg.memStart && seg.limitLow !== null) {
                            if (ce.vStart) mbox.y1 = Math.max(mbox.y1, seg.limitLow);
                            else mbox.y0 = Math.min(mbox.y0, seg.limitLow);
                        }
                    }
                    memberBoxes[bIdx] = mbox;
                }

                // True 2-stage corner bend whenever the anchor sits purely on one arm
                // while cw itself is auto-hide AND either there are multiple anchor runs
                // (e.g., opposing-arm anchor bracketing cw), a separated gap before cw,
                // or perpendicular arm members beyond cw: Stage 1 sweeps straight along
                // the anchor's arm all the way to the corner outer edge; Stage 2 bends
                // perpendicularly along the corner edge with zero floating mid-air leg.
                // Single adjacent arm anchors with no beyond-corner arm (e.g. cavaCw +
                // distroCw) preserve smooth simultaneous L-growth.
                var anchorOnHOnly = !cwIsAnchorInSeg && seg.anchorStart > cwIdx;
                var anchorOnVOnly = !cwIsAnchorInSeg && seg.anchorEnd < cwIdx;
                var needsTwoStageH = anchorOnHOnly && (cwRuns.length >= 2 || seg.anchorStart > cwIdx + 1 || seg.memStart < cwIdx);
                var needsTwoStageV = anchorOnVOnly && (cwRuns.length >= 2 || seg.anchorEnd < cwIdx - 1 || seg.memEnd > cwIdx);
                var fullCornerX = ce.hStart ? Math.min(hBase.x, vBase.x) : Math.max(hBase.x + hBase.width, vBase.x + vBase.width);
                var fullCornerY = ce.vStart ? Math.min(hBase.y, vBase.y) : Math.max(hBase.y + hBase.height, vBase.y + vBase.height);
                var pCornerH = 0, pCornerV = 0;
                if (needsTwoStageH) {
                    var primX = Math.abs((ce.hStart ? cax0 : cax1) - fullCornerX);
                    var perpY = 0;
                    for (var pyi = seg.memStart; pyi <= cwIdx; ++pyi) {
                        var pyb = memberBoxes[pyi];
                        var dpy = ce.vStart ? (pyb.y1 - cay1) : (cay0 - pyb.y0);
                        if (dpy > perpY) perpY = dpy;
                    }
                    if (primX > 0.5 && perpY > 0.5)
                        pCornerH = bounded(primX / (primX + perpY), 0.5, 0.22, 0.78);
                }
                if (needsTwoStageV) {
                    var primY = Math.abs((ce.vStart ? cay0 : cay1) - fullCornerY);
                    var perpX = 0;
                    for (var pxi = cwIdx; pxi <= seg.memEnd; ++pxi) {
                        var pxb = memberBoxes[pxi];
                        var dpx = ce.hStart ? (pxb.x1 - cax1) : (cax0 - pxb.x0);
                        if (dpx > perpX) perpX = dpx;
                    }
                    if (primY > 0.5 && perpX > 0.5)
                        pCornerV = bounded(primY / (primY + perpX), 0.5, 0.22, 0.78);
                }

                var cwProg = bounded(cw.progress, 0, 0, 1);
                var lx0 = cax0, ly0 = cay0, lx1 = cax1, ly1 = cay1;
                var maxStage1H = 0, maxStage1V = 0;
                for (var lmi = seg.memStart; lmi <= seg.memEnd; ++lmi) {
                    var lm = chain[lmi];
                    var lmp = bounded(lm.progress, 0, 0, 1);
                    var mb = memberBoxes[lmi];
                    var mpX = lmp, mpY = lmp;
                    if (anchorOnHOnly && pCornerH > 0 && lmi < seg.anchorStart) {
                        var effHP = lmi < cwIdx ? Math.min(lmp, cwProg) : lmp;
                        var st1H = Math.min(1, effHP / pCornerH);
                        var st2H = effHP <= pCornerH ? 0 : ((effHP - pCornerH) / Math.max(0.001, 1 - pCornerH));
                        if (st1H > maxStage1H) maxStage1H = st1H;
                        mpX = st1H;
                        mpY = (lmi <= cwIdx) ? st2H : st1H;
                    } else if (anchorOnVOnly && pCornerV > 0 && lmi > seg.anchorEnd) {
                        var effVP = lmi > cwIdx ? Math.min(lmp, cwProg) : lmp;
                        var st1V = Math.min(1, effVP / pCornerV);
                        var st2V = effVP <= pCornerV ? 0 : ((effVP - pCornerV) / Math.max(0.001, 1 - pCornerV));
                        if (st1V > maxStage1V) maxStage1V = st1V;
                        mpY = st1V;
                        mpX = (lmi >= cwIdx) ? st2V : st1V;
                    }
                    lx0 = Math.min(lx0, cax0 + (mb.x0 - cax0) * mpX);
                    lx1 = Math.max(lx1, cax1 + (mb.x1 - cax1) * mpX);
                    ly0 = Math.min(ly0, cay0 + (mb.y0 - cay0) * mpY);
                    ly1 = Math.max(ly1, cay1 + (mb.y1 - cay1) * mpY);
                }

                var pureAnchorLSeg = (seg.memStart === seg.anchorStart && seg.memEnd === seg.anchorEnd);
                var thickHP = pureAnchorLSeg ? maxCwGroupNonAnchorP : ((anchorOnHOnly && pCornerH > 0) ? maxStage1H : maxLNonAnchorP);
                var thickVP = pureAnchorLSeg ? maxCwGroupNonAnchorP : ((anchorOnVOnly && pCornerV > 0) ? maxStage1V : maxLNonAnchorP);
                var segHThick = aHThick + (hThick - aHThick) * thickHP;
                var segVThick = aVThick + (vThick - aVThick) * thickVP;
                var lNeedsCrossSync = Boolean(
                    g.detached && segMembers.length === 1
                    && (Math.abs(aHThick - hThick) > 0.5 || Math.abs(aVThick - vThick) > 0.5)
                    && maxCwGroupNonAnchorP > 0.001
                );

                var cornerReachedH = ce.hStart ? (lx0 <= fullCornerX + 0.5) : (lx1 >= fullCornerX - 0.5);
                var cornerReachedV = ce.vStart ? (ly0 <= fullCornerY + 0.5) : (ly1 >= fullCornerY - 0.5);
                return {
                    segType: "L",
                    firstAnchorId: seg.firstAnchorId,
                    members: segMembers,
                    hMembers: segHMembers,
                    vMembers: segVMembers,
                    x0: lx0,
                    y0: ly0,
                    x1: lx1,
                    y1: ly1,
                    segHThick: segHThick,
                    segVThick: segVThick,
                    needsCrossSync: lNeedsCrossSync,
                    cornerReached: cornerReachedH && cornerReachedV
                };
            });

            // Merge adjacent segments along the L-chain once their growing pill caps touch
            var mergedCwSegs = [];
            for (var msi = 0; msi < computedCwSegs.length; ++msi) {
                var curS = computedCwSegs[msi];
                var prevS = mergedCwSegs.length > 0 ? mergedCwSegs[mergedCwSegs.length - 1] : null;
                var touches = false;
                if (prevS) {
                    if (prevS.segType === "V" && curS.segType === "V") {
                        touches = ce.vStart ? (prevS.y0 <= curS.y1 + 0.5) : (prevS.y1 >= curS.y0 - 0.5);
                    } else if (prevS.segType === "V" && curS.segType === "L") {
                        touches = curS.cornerReached
                            && (ce.vStart ? (prevS.y0 <= curS.y1 + 0.5) : (prevS.y1 >= curS.y0 - 0.5));
                    } else if (prevS.segType === "L" && curS.segType === "H") {
                        touches = prevS.cornerReached
                            && (ce.hStart ? (prevS.x1 >= curS.x0 - 0.5) : (prevS.x0 <= curS.x1 + 0.5));
                    } else if (prevS.segType === "H" && curS.segType === "H") {
                        touches = ce.hStart ? (prevS.x1 >= curS.x0 - 0.5) : (prevS.x0 <= curS.x1 + 0.5);
                    }
                }
                if (touches) {
                    prevS.segType = (prevS.segType === "L" || curS.segType === "L") ? "L" : prevS.segType;
                    prevS.cornerReached = prevS.cornerReached || curS.cornerReached;
                    prevS.x0 = Math.min(prevS.x0, curS.x0);
                    prevS.y0 = Math.min(prevS.y0, curS.y0);
                    prevS.x1 = Math.max(prevS.x1, curS.x1);
                    prevS.y1 = Math.max(prevS.y1, curS.y1);
                    prevS.segHThick = Math.max(prevS.segHThick || 0, curS.segHThick || 0);
                    prevS.segVThick = Math.max(prevS.segVThick || 0, curS.segVThick || 0);
                    prevS.needsCrossSync = prevS.needsCrossSync || curS.needsCrossSync;
                    prevS.members = prevS.members.concat(curS.members);
                    prevS.hMembers = prevS.hMembers.concat(curS.hMembers).sort(function(a, b) {
                        return a.along - b.along || String(a.id).localeCompare(String(b.id));
                    });
                    prevS.vMembers = prevS.vMembers.concat(curS.vMembers).sort(function(a, b) {
                        return a.along - b.along || String(a.id).localeCompare(String(b.id));
                    });
                } else {
                    mergedCwSegs.push(curS);
                }
            }

            var primaryCwSegIdx = mergedCwSegs.findIndex(function(s) { return s.segType === "L" && s.members.length >= 2; });
            if (primaryCwSegIdx < 0)
                primaryCwSegIdx = mergedCwSegs.findIndex(function(s) { return s.members.length >= 2; });
            if (primaryCwSegIdx < 0)
                primaryCwSegIdx = 0;
            mergedCwSegs.forEach(function(seg, si) {
                if (seg.members.length < 2 && !seg.needsCrossSync)
                    return;
                var segKey = si === primaryCwSegIdx ? baseStableKey : (baseStableKey + "#seg:" + seg.firstAnchorId);
                var segStats = _memberStats(seg.members, g.detached);
                var segMixed = segStats.minProg < 0.999 || Boolean(seg.needsCrossSync);
                if (seg.segType === "L") {
                    emitCornerGroup(seg.members, seg.hMembers, seg.vMembers, seg.x0, seg.y0, seg.x1, seg.y1, 1, segMixed, segKey, seg.segHThick, seg.segVThick);
                } else {
                    var isH = seg.segType === "H";
                    emitArmLinearGroup(seg.members, isH ? ce.horizontal : ce.vertical, isH, seg.x0, seg.y0, seg.x1, seg.y1, 1, segMixed, segKey);
                }
            });
            return;
        }

        // Linear group (horizontal or vertical)
        var fullX0 = Infinity, fullY0 = Infinity, fullX1 = -Infinity, fullY1 = -Infinity;
        g.members.forEach(function(m, mi) {
            var c = m.content;
            var padL = (g.detached && g.horizontal && mi === 0) ? (m.soloPadStart || 0) : 0;
            var padR = (g.detached && g.horizontal && mi === g.members.length - 1) ? (m.soloPadEnd || 0) : 0;
            var padT = (g.detached && !g.horizontal && mi === 0) ? (m.soloPadStart || 0) : 0;
            var padB = (g.detached && !g.horizontal && mi === g.members.length - 1) ? (m.soloPadEnd || 0) : 0;
            if (c.x - padL < fullX0) fullX0 = c.x - padL;
            if (c.y - padT < fullY0) fullY0 = c.y - padT;
            if (c.x + c.width + padR > fullX1) fullX1 = c.x + c.width + padR;
            if (c.y + c.height + padB > fullY1) fullY1 = c.y + c.height + padB;
        });

        var emitLinearGroup = function(segMembers, sx0, sy0, sx1, sy1, segProg, segMixed, segStableKey) {
            var sIds = segMembers.map(function(m) { return m.id; });
            var st = _memberStats(segMembers, g.detached);
            var sw = Math.max(0, sx1 - sx0);
            var sh = Math.max(0, sy1 - sy0);
            outGroups.push({
                key: g.edge + ":" + sIds.join(","),
                stableKey: segStableKey,
                clusterStableKey: parentClusterKey,
                edge: g.edge,
                groupId: g.groupId || "",
                horizontal: g.horizontal,
                detached: g.detached,
                detachMorph: st.detachMorph,
                cornerWrap: false,
                memberIds: sIds,
                x: sx0,
                y: sy0,
                width: sw,
                height: sh,
                along: g.horizontal ? sx0 : sy0,
                span: g.horizontal ? sw : sh,
                progress: segProg,
                mixedReveal: segMixed,
                hasAlwaysVisible: st.hasAlwaysVisible,
                alwaysVisibleCount: st.alwaysVisibleCount,
                hasAutoHidden: st.hasAutoHidden
            });
        };

        if (ignoreReveal || minProg >= 0.999) {
            emitLinearGroup(g.members, fullX0, fullY0, fullX1, fullY1, 1, false, baseStableKey);
            return;
        }

        var anchors = _findRevealAnchors(g.members, minProg, maxProg);
        if (anchors.length === 0) {
            emitLinearGroup(g.members, fullX0, fullY0, fullX1, fullY1, gStats.progAvg, false, baseStableKey);
            return;
        }

        var anchorSet = {};
        anchors.forEach(function(am) { anchorSet[am.id] = true; });
        var runs = _collectAnchorRuns(g.members, anchorSet);

        if (runs.length === 1) {
            var ax0 = Infinity, ay0 = Infinity, ax1 = -Infinity, ay1 = -Infinity;
            anchors.forEach(function(m, ai) {
                var c = m.content;
                var padL = (g.detached && g.horizontal && ai === 0) ? (m.soloPadStart || 0) : 0;
                var padR = (g.detached && g.horizontal && ai === anchors.length - 1) ? (m.soloPadEnd || 0) : 0;
                var padT = (g.detached && !g.horizontal && ai === 0) ? (m.soloPadStart || 0) : 0;
                var padB = (g.detached && !g.horizontal && ai === anchors.length - 1) ? (m.soloPadEnd || 0) : 0;
                if (c.x - padL < ax0) ax0 = c.x - padL;
                if (c.y - padT < ay0) ay0 = c.y - padT;
                if (c.x + c.width + padR > ax1) ax1 = c.x + c.width + padR;
                if (c.y + c.height + padB > ay1) ay1 = c.y + c.height + padB;
            });
            var x0 = ax0, y0 = ay0, x1 = ax1, y1 = ay1;
            g.members.forEach(function(m, mi) {
                var mp = bounded(m.progress, 0, 0, 1);
                var c = m.content;
                var padL = (g.detached && g.horizontal && mi === 0) ? (m.soloPadStart || 0) : 0;
                var padR = (g.detached && g.horizontal && mi === g.members.length - 1) ? (m.soloPadEnd || 0) : 0;
                var padT = (g.detached && !g.horizontal && mi === 0) ? (m.soloPadStart || 0) : 0;
                var padB = (g.detached && !g.horizontal && mi === g.members.length - 1) ? (m.soloPadEnd || 0) : 0;
                var mx0 = c.x - padL, my0 = c.y - padT, mx1 = c.x + c.width + padR, my1 = c.y + c.height + padB;
                x0 = Math.min(x0, ax0 + (mx0 - ax0) * mp);
                y0 = Math.min(y0, ay0 + (my0 - ay0) * mp);
                x1 = Math.max(x1, ax1 + (mx1 - ax1) * mp);
                y1 = Math.max(y1, ay1 + (my1 - ay1) * mp);
            });
            emitLinearGroup(g.members, x0, y0, x1, y1, 1, true, baseStableKey);
            return;
        }

        // Multiple non-contiguous anchor runs bracketing auto-hide gap(s):
        // expand separate pill segments outward from each anchor run toward each
        // gap meeting boundary, and seamlessly merge adjacent segments on contact.
        var horiz = g.horizontal;
        var fullCross0 = horiz ? fullY0 : fullX0;
        var fullCross1 = horiz ? fullY1 : fullX1;
        var nMem = g.members.length;
        var segSpecs = runs.map(function(run, ri) {
            var load = 0;
            if (ri === 0) {
                for (var li = 0; li < run.start; ++li) load += g.members[li].span;
            }
            if (ri === runs.length - 1) {
                for (var rj = run.end + 1; rj < nMem; ++rj) load += g.members[rj].span;
            }
            for (var ak = run.start; ak <= run.end; ++ak) {
                if (g.members[ak].autoHidden) load += g.members[ak].span;
            }
            return {
                anchorStart: run.start,
                anchorEnd: run.end,
                memStart: ri === 0 ? 0 : run.start,
                memEnd: ri === runs.length - 1 ? (nMem - 1) : run.end,
                firstAnchorId: g.members[run.start].id,
                assignedLoad: load,
                targetStartLimit: null,
                targetEndLimit: null
            };
        });

        for (var gi = 0; gi < runs.length - 1; ++gi) {
            var gStart = runs[gi].end + 1;
            var gEnd = runs[gi + 1].start - 1;
            var gLen = gEnd - gStart + 1;
            if (gLen >= 2) {
                var gapMid = (g.members[runs[gi].end].endAlong + g.members[runs[gi + 1].start].along) * 0.5;
                var bestSplit = gStart + 1;
                var bestDist = Infinity;
                for (var s = gStart + 1; s <= gEnd; ++s) {
                    var midS = (g.members[s - 1].endAlong + g.members[s].along) * 0.5;
                    var distS = Math.abs(midS - gapMid);
                    if (distS < bestDist) {
                        bestDist = distS;
                        bestSplit = s;
                    }
                }
                var meetPos = (g.members[bestSplit - 1].endAlong + g.members[bestSplit].along) * 0.5;
                segSpecs[gi].memEnd = bestSplit - 1;
                segSpecs[gi].targetEndLimit = meetPos;
                segSpecs[gi].assignedLoad += (g.members[bestSplit - 1].endAlong - g.members[gStart].along);
                segSpecs[gi + 1].memStart = bestSplit;
                segSpecs[gi + 1].targetStartLimit = meetPos;
                segSpecs[gi + 1].assignedLoad += (g.members[gEnd].endAlong - g.members[bestSplit].along);
            } else if (gLen === 1) {
                var mGap = g.members[gStart];
                var assignRight = false;
                if (segSpecs[gi].assignedLoad > segSpecs[gi + 1].assignedLoad + 0.5)
                    assignRight = true;
                else if (segSpecs[gi + 1].assignedLoad > segSpecs[gi].assignedLoad + 0.5)
                    assignRight = false;
                else if (runs.length >= 3 && gi === runs.length - 2)
                    assignRight = true;
                if (assignRight) {
                    var meetL = (g.members[runs[gi].end].endAlong + mGap.along) * 0.5;
                    segSpecs[gi + 1].memStart = gStart;
                    segSpecs[gi + 1].targetStartLimit = meetL;
                    segSpecs[gi + 1].assignedLoad += mGap.span;
                } else {
                    var meetR = (mGap.endAlong + g.members[runs[gi + 1].start].along) * 0.5;
                    segSpecs[gi].memEnd = gStart;
                    segSpecs[gi].targetEndLimit = meetR;
                    segSpecs[gi].assignedLoad += mGap.span;
                }
            }
        }

        var maxGroupNonAnchorProg = 0;
        for (var gmp = 0; gmp < nMem; ++gmp) {
            if (!anchorSet[g.members[gmp].id]) {
                var gp = bounded(g.members[gmp].progress, 0, 0, 1);
                if (gp > maxGroupNonAnchorProg) maxGroupNonAnchorProg = gp;
            }
        }

        var computedSegs = segSpecs.map(function(spec, si) {
            var aFirst = g.members[spec.anchorStart];
            var aLast = g.members[spec.anchorEnd];
            var aStartPad = g.detached ? (aFirst.soloPadStart || 0) : 0;
            var aEndPad = g.detached ? (aLast.soloPadEnd || 0) : 0;
            var aAlong0 = aFirst.along - aStartPad;
            var aAlong1 = aLast.endAlong + aEndPad;
            if (si > 0) {
                var prevAnchorEnd = g.members[segSpecs[si - 1].anchorEnd].endAlong;
                aAlong0 = Math.max(aAlong0, (prevAnchorEnd + aFirst.along) * 0.5);
            }
            if (spec.targetStartLimit !== null)
                aAlong0 = Math.max(aAlong0, spec.targetStartLimit);
            if (si < segSpecs.length - 1) {
                var nextAnchorStart = g.members[segSpecs[si + 1].anchorStart].along;
                aAlong1 = Math.min(aAlong1, (aLast.endAlong + nextAnchorStart) * 0.5);
            }
            if (spec.targetEndLimit !== null)
                aAlong1 = Math.min(aAlong1, spec.targetEndLimit);
            var aCross0 = Infinity, aCross1 = -Infinity;
            for (var ai = spec.anchorStart; ai <= spec.anchorEnd; ++ai) {
                var ac = g.members[ai].content;
                var c0 = horiz ? ac.y : ac.x;
                var c1 = horiz ? (ac.y + ac.height) : (ac.x + ac.width);
                if (c0 < aCross0) aCross0 = c0;
                if (c1 > aCross1) aCross1 = c1;
            }
            var sAlong0 = aAlong0, sAlong1 = aAlong1;
            var maxNonAnchorProg = 0;
            for (var mi = spec.memStart; mi <= spec.memEnd; ++mi) {
                var m = g.members[mi];
                var mp = bounded(m.progress, 0, 0, 1);
                if (!anchorSet[m.id] && mp > maxNonAnchorProg)
                    maxNonAnchorProg = mp;
                var mAlong0 = (mi === spec.memStart && spec.targetStartLimit !== null)
                    ? Math.min(m.along, spec.targetStartLimit)
                    : ((mi === 0 && g.detached) ? (m.along - (m.soloPadStart || 0)) : m.along);
                var mAlong1 = (mi === spec.memEnd && spec.targetEndLimit !== null)
                    ? Math.max(m.endAlong, spec.targetEndLimit)
                    : ((mi === nMem - 1 && g.detached) ? (m.endAlong + (m.soloPadEnd || 0)) : m.endAlong);
                if (mAlong0 < aAlong0) sAlong0 = Math.min(sAlong0, aAlong0 + (mAlong0 - aAlong0) * mp);
                if (mAlong1 > aAlong1) sAlong1 = Math.max(sAlong1, aAlong1 + (mAlong1 - aAlong1) * mp);
            }
            var segMems = g.members.slice(spec.memStart, spec.memEnd + 1);
            var pureAnchorSeg = (spec.memStart === spec.anchorStart && spec.memEnd === spec.anchorEnd);
            var crossP = pureAnchorSeg ? maxGroupNonAnchorProg : maxNonAnchorProg;
            var sCross0 = aCross0 + (fullCross0 - aCross0) * crossP;
            var sCross1 = aCross1 + (fullCross1 - aCross1) * crossP;
            var needsCrossSync = Boolean(
                g.detached && segMems.length === 1
                && (Math.abs(aCross0 - fullCross0) > 0.5 || Math.abs(aCross1 - fullCross1) > 0.5)
                && maxGroupNonAnchorProg > 0.001
            );
            return {
                firstAnchorId: spec.firstAnchorId,
                members: segMems,
                sAlong0: sAlong0,
                sAlong1: sAlong1,
                sCross0: sCross0,
                sCross1: sCross1,
                needsCrossSync: needsCrossSync
            };
        });

        var mergedSegs = [];
        for (var si = 0; si < computedSegs.length; ++si) {
            var cur = computedSegs[si];
            var prev = mergedSegs.length > 0 ? mergedSegs[mergedSegs.length - 1] : null;
            if (prev && prev.sAlong1 >= cur.sAlong0 - 0.5) {
                prev.sAlong0 = Math.min(prev.sAlong0, cur.sAlong0);
                prev.sAlong1 = Math.max(prev.sAlong1, cur.sAlong1);
                prev.sCross0 = Math.min(prev.sCross0, cur.sCross0);
                prev.sCross1 = Math.max(prev.sCross1, cur.sCross1);
                prev.needsCrossSync = prev.needsCrossSync || cur.needsCrossSync;
                prev.members = prev.members.concat(cur.members);
            } else {
                mergedSegs.push(cur);
            }
        }

        var primarySegIdx = mergedSegs.findIndex(function(s) { return s.members.length >= 2; });
        if (primarySegIdx < 0)
            primarySegIdx = 0;
        mergedSegs.forEach(function(seg, si) {
            if (seg.members.length < 2 && !seg.needsCrossSync)
                return;
            var segKey = si === primarySegIdx ? baseStableKey : (baseStableKey + "#seg:" + seg.firstAnchorId);
            var segStats = _memberStats(seg.members, g.detached);
            var segMixed = segStats.minProg < 0.999 || Boolean(seg.needsCrossSync);
            emitLinearGroup(
                seg.members,
                horiz ? seg.sAlong0 : seg.sCross0,
                horiz ? seg.sCross0 : seg.sAlong0,
                horiz ? seg.sAlong1 : seg.sCross1,
                horiz ? seg.sCross1 : seg.sAlong1,
                1,
                segMixed,
                segKey
            );
        });
    });

    return outGroups;
}
function detachedIslandGroups(records, width, height, options) {
    return moduleGroups(records, width, height, options).filter(function(g) {
        return g.detached === true;
    });
}
function detachedIslandOverlapRect(records, edge, along, span, width, height, options) {
    if (!records || !records.length || !edge || !(span > 0)) return null;
    var horizontal = edge === "top" || edge === "bottom";
    var bodyStart = along;
    var bodyEnd = along + span;
    var bodyCenter = along + span * 0.5;
    var joinedMemberIds = {};
    var candidates = [];

    function pushCandidate(rx, ry, rw, rh, recAlong, recSpan, depth, isGroup, memberIds, hasAlwaysVisible) {
        if (!(rw > 0 && rh > 0)) return;
        if (recAlong - 8 >= bodyEnd || recAlong + recSpan + 8 <= bodyStart) return;
        var directOverlap = Math.max(0, Math.min(bodyEnd, recAlong + recSpan) - Math.max(bodyStart, recAlong));
        var paddedOverlap = Math.max(0, Math.min(bodyEnd, recAlong + recSpan + 8) - Math.max(bodyStart, recAlong - 8));
        var distToCenter = Math.abs((recAlong + recSpan * 0.5) - bodyCenter);
        var centerInside = bodyCenter >= recAlong && bodyCenter <= recAlong + recSpan;
        candidates.push({
            x: rx,
            y: ry,
            width: rw,
            height: rh,
            recAlong: recAlong,
            recSpan: recSpan,
            depth: depth,
            isGroup: isGroup,
            memberIds: memberIds || [],
            hasAlwaysVisible: Boolean(hasAlwaysVisible),
            centerInside: centerInside,
            directOverlap: directOverlap,
            paddedOverlap: paddedOverlap,
            distToCenter: distToCenter
        });
    }

    if (options) {
        detachedIslandGroups(records, width, height, options).forEach(function(g) {
            var members = g.memberIds || [];
            if (g.cornerWrap === true) {
                var gce = cornerEdges(g.wrapCorner);
                for (var cmi = 0; cmi < members.length; ++cmi)
                    joinedMemberIds[members[cmi]] = true;
                if (gce.horizontal === edge && g.wrapHorizontalRect) {
                    var ghr = g.wrapHorizontalRect;
                    var ghd = edge === "top" ? (ghr.y + ghr.height) : (height - ghr.y);
                    pushCandidate(ghr.x, ghr.y, ghr.width, ghr.height, ghr.x, ghr.width, Math.ceil(ghd + 6), true, members.slice(), Boolean(g.hasAlwaysVisible));
                }
                if (gce.vertical === edge && g.wrapVerticalRect) {
                    var gvr = g.wrapVerticalRect;
                    var gvd = edge === "left" ? (gvr.x + gvr.width) : (width - gvr.x);
                    pushCandidate(gvr.x, gvr.y, gvr.width, gvr.height, gvr.y, gvr.height, Math.ceil(gvd + 6), true, members.slice(), Boolean(g.hasAlwaysVisible));
                }
                return;
            }
            if (g.edge !== edge) return;
            for (var mi = 0; mi < members.length; ++mi)
                joinedMemberIds[members[mi]] = true;
            var gd = edge === "top" ? (g.y + g.height)
                : edge === "bottom" ? (height - g.y)
                : edge === "left" ? (g.x + g.width)
                : (width - g.x);
            pushCandidate(g.x, g.y, g.width, g.height, g.along, g.span, Math.ceil(gd + 6), true, members.slice(), Boolean(g.hasAlwaysVisible));
        });
    }

    Array.from(records).forEach(function(p) {
        if (!p || p.capacityConflict || p.detached !== true || !p.content) return;
        if (options && !options.editing && _groupRevealProgress(p, options) <= 0.001) return;
        if (joinedMemberIds[p.id]) return;
        var selfIds = p.id ? [String(p.id)] : [];
        var selfAlwaysVisible = !effectiveModuleAutoHide(p, options?.legacyBarAutoHide);
        if (p.cornerWrap === true) {
            var ce = cornerEdges(p.wrapCorner || cornerWrapCorner(p));
            if (ce.horizontal === edge && p.wrapHorizontalRect) {
                var hr = p.wrapHorizontalRect;
                var hd = edge === "top" ? (hr.y + hr.height) : (height - hr.y);
                pushCandidate(hr.x, hr.y, hr.width, hr.height, hr.x, hr.width, Math.ceil(hd + 6), false, selfIds, selfAlwaysVisible);
            }
            if (ce.vertical === edge && p.wrapVerticalRect) {
                var vr = p.wrapVerticalRect;
                var vd = edge === "left" ? (vr.x + vr.width) : (width - vr.x);
                pushCandidate(vr.x, vr.y, vr.width, vr.height, vr.y, vr.height, Math.ceil(vd + 6), false, selfIds, selfAlwaysVisible);
            }
            return;
        }
        if (p.edge !== edge || joinedMemberIds[p.id]) return;
        var c = p.content;
        var sPad0 = Number(p.soloPadStart) || 0;
        var sPad1 = Number(p.soloPadEnd) || 0;
        var horizEdge = edge === "top" || edge === "bottom";
        var rx = c.x - (horizEdge ? sPad0 : 0);
        var ry = c.y - (horizEdge ? 0 : sPad0);
        var rw = c.width + (horizEdge ? (sPad0 + sPad1) : 0);
        var rh = c.height + (horizEdge ? 0 : (sPad0 + sPad1));
        var d = edge === "top" ? (ry + rh)
            : edge === "bottom" ? (height - ry)
            : edge === "left" ? (rx + rw)
            : (width - rx);
        pushCandidate(rx, ry, rw, rh, p.along - sPad0, p.span + sPad0 + sPad1, Math.ceil(d + 6), false, selfIds, selfAlwaysVisible);
    });

    if (!candidates.length) return null;
    candidates.sort(function(a, b) {
        if (a.centerInside !== b.centerInside) return a.centerInside ? -1 : 1;
        if (Math.abs(a.directOverlap - b.directOverlap) > 0.5) return b.directOverlap - a.directOverlap;
        if (Math.abs(a.paddedOverlap - b.paddedOverlap) > 0.5) return b.paddedOverlap - a.paddedOverlap;
        if (Math.abs(a.distToCenter - b.distToCenter) > 0.5) return a.distToCenter - b.distToCenter;
        if (a.isGroup !== b.isGroup) return a.isGroup ? -1 : 1;
        return b.depth - a.depth;
    });

    var best = candidates[0];
    var maxDepth = best.depth;
    for (var ci = 1; ci < candidates.length; ++ci) {
        if (candidates[ci].depth > maxDepth) maxDepth = candidates[ci].depth;
    }

    // Align the liquid launch anchor onto the best single pill directly facing the body center,
    // staying inside the pill's rounded end-caps whenever the pill has straight interior span.
    var pillR = Math.min(best.width, best.height) * 0.5;
    var pillStart = horizontal ? best.x : best.y;
    var pillLen = horizontal ? best.width : best.height;
    var pillEnd = pillStart + pillLen;
    var ovStart = Math.max(pillStart, bodyStart);
    var ovEnd = Math.min(pillEnd, bodyEnd);
    var anchorStart, anchorLen;
    if (ovEnd - ovStart >= 4) {
        anchorStart = ovStart;
        anchorLen = ovEnd - ovStart;
    } else {
        var inset = Math.min(pillR * 0.65, Math.max(0, pillLen * 0.5 - 2));
        var clampedCenter = Math.max(pillStart + inset, Math.min(pillEnd - inset, bodyCenter));
        var halfW = Math.min(24, Math.max(4, pillLen * 0.25));
        anchorStart = Math.max(pillStart, Math.min(pillEnd - halfW * 2, clampedCenter - halfW));
        anchorLen = Math.min(pillLen, halfW * 2);
    }

    return {
        x: best.x,
        y: best.y,
        width: best.width,
        height: best.height,
        depth: maxDepth,
        isGroup: Boolean(best.isGroup),
        hasAlwaysVisible: Boolean(best.hasAlwaysVisible),
        memberIds: best.memberIds || [],
        anchorX: horizontal ? anchorStart : best.x,
        anchorY: horizontal ? best.y : anchorStart,
        anchorWidth: horizontal ? anchorLen : best.width,
        anchorHeight: horizontal ? best.height : anchorLen
    };
}
function detachedClearanceRecords(records, width, height, options) {
    var out = [];
    Array.from(records || []).forEach(function(p) {
        if (!p || p.capacityConflict || p.detached !== true || !p.content) return;
        if (p.cornerWrap === true) {
            var resolvedCorner = p.wrapCorner || cornerWrapCorner(p);
            var ce = cornerEdges(resolvedCorner);
            var hRect = p.wrapHorizontalRect;
            if (hRect && hRect.width > 0 && hRect.height > 0) {
                var hDepth = ce.horizontal === "top" ? (hRect.y + hRect.height) : (height - hRect.y);
                if (hDepth > 0) {
                    out.push({
                        kind: "",
                        ownerId: p.id,
                        ownerKind: p.kind,
                        cornerWrapArm: true,
                        wrapCorner: resolvedCorner,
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
                        ownerId: p.id,
                        ownerKind: p.kind,
                        cornerWrapArm: true,
                        wrapCorner: resolvedCorner,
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
        var sPad0 = Number(p.soloPadStart) || 0;
        var sPad1 = Number(p.soloPadEnd) || 0;
        var innerDepth = p.edge === "top" ? (c.y + c.height)
            : p.edge === "bottom" ? (height - c.y)
            : p.edge === "left" ? (c.x + c.width)
            : (width - c.x);
        if (!(innerDepth > 0)) return;
        out.push({
            kind: "",
            ownerKind: p.kind,
            edge: p.edge,
            along: p.along - sPad0,
            span: p.span + sPad0 + sPad1,
            depth: Math.ceil(innerDepth + 6),
            detachedClearance: true
        });
    });
    if (options) {
        detachedIslandGroups(records, width, height, options).forEach(function(g) {
            if (g.cornerWrap === true) {
                var gce = cornerEdges(g.wrapCorner);
                var gOwner = String(g.cwMember?.id || g.groupId || g.wrapCorner || "");
                if (g.wrapHorizontalRect && g.wrapHorizontalRect.width > 0 && g.wrapHorizontalRect.height > 0) {
                    var ghd = gce.horizontal === "top" ? (g.wrapHorizontalRect.y + g.wrapHorizontalRect.height) : (height - g.wrapHorizontalRect.y);
                    if (ghd > 0) {
                        out.push({
                            kind: "", ownerId: gOwner, ownerKind: "", cornerWrapArm: true, wrapCorner: g.wrapCorner, edge: gce.horizontal,
                            along: g.wrapHorizontalRect.x, span: g.wrapHorizontalRect.width,
                            depth: Math.ceil(ghd + 6), detachedClearance: true
                        });
                    }
                }
                if (g.wrapVerticalRect && g.wrapVerticalRect.width > 0 && g.wrapVerticalRect.height > 0) {
                    var gvd = gce.vertical === "left" ? (g.wrapVerticalRect.x + g.wrapVerticalRect.width) : (width - g.wrapVerticalRect.x);
                    if (gvd > 0) {
                        out.push({
                            kind: "", ownerId: gOwner, ownerKind: "", cornerWrapArm: true, wrapCorner: g.wrapCorner, edge: gce.vertical,
                            along: g.wrapVerticalRect.y, span: g.wrapVerticalRect.height,
                            depth: Math.ceil(gvd + 6), detachedClearance: true
                        });
                    }
                }
                return;
            }
            var gDepth = g.edge === "top" ? (g.y + g.height)
                : g.edge === "bottom" ? (height - g.y)
                : g.edge === "left" ? (g.x + g.width)
                : (width - g.x);
            if (!(gDepth > 0)) return;
            out.push({
                kind: "",
                ownerKind: "",
                edge: g.edge,
                along: g.along,
                span: g.span,
                depth: Math.ceil(gDepth + 6),
                detachedClearance: true
            });
        });
    }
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
        ? 1 : edgeThickness(options,edgeName)/16)*bounded(options?.size,1,.6,1.8);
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
    function solveFree(useGap,itemScale) {
        if(lockBoundsError)return null;
        var scale=itemScale===undefined ? 1 : itemScale;
        var freeItems=free.map(function(item) {
            return {p:item.p,size:item.size*scale,center:item.center};
        });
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
            var cursor=interval.start;
            var records=group.map(function(item) {
                var span=item.size,start=Math.max(cursor,item.center-span/2);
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
    var solved=solveFree(gap,1);
    if(solved)return {records:solved};
    if(!lockBoundsError && free.length>0 && usable>0) {
        var atFloor=solveFree(gap*0.72,0.72);
        if(atFloor) {
            var loScale=0.72,hiScale=1.0,bestScaled=atFloor;
            for(var sStep=0;sStep<22;sStep++) {
                var midScale=(loScale+hiScale)*0.5;
                var probeScaled=solveFree(gap*midScale,midScale);
                if(probeScaled) {
                    bestScaled=probeScaled;
                    loScale=midScale;
                } else {
                    hiScale=midScale;
                }
            }
            return {records:bestScaled};
        }
    }
    if(flexibleEdge && usable>0) {
        var reducedGap=solveFree(0);
        if(reducedGap)return {records:reducedGap};
        var rawTotal=list.reduce(function(sum,p,i) {
            return sum+sizes[i]*(p.locked ? bounded(p.lockScale,1,.01,1) : 1);
        },0);
        var allowSub72 = edgeScaleFactor > 1 + 1e-6 && baseTotal <= usable + 1e-7;
        var minFitScale = allowSub72 ? 0.05 : 0.72;
        if(rawTotal>0 && (rawTotal<=usable+1e-7 || allowFitScale)) {
            var minGap=list.length>1 ? Math.min(gap,Math.max(0,(usable-rawTotal)/(list.length-1))) : 0;
            var rawFitScale=rawTotal+minGap*Math.max(0,list.length-1)>usable
                ? (usable-Math.min(gap,2)*Math.max(0,list.length-1))/rawTotal : 1;
            if (rawFitScale < minFitScale - 1e-6)
                return {error:"Not enough space around locked modules. Undo this change or unlock a module."};
            var fitScale=Math.max(minFitScale,rawFitScale);
            var flexGap=list.length>1 ? Math.min(gap,Math.max(0,(usable-rawTotal*fitScale)/(list.length-1))) : 0;
            var entries=list.map(function(p,i) {
                var itemScale=(p.locked ? bounded(p.lockScale,1,.01,1) : 1)*fitScale;
                var span=sizes[i]*itemScale;
                var anchor=p.locked ? bounded(p.lockPosition,p.position,0,1) : p.position;
                var target=anchor*length-span/2;
                var startPin=!!(p.locked && i===firstLockIdx && (p.alignment==="start" || (p.joinCorner && anchor<.2)));
                var endPin=!!(p.locked && i===lastLockIdx && (p.alignment==="end" || (p.joinCorner && anchor>.8)));
                if(startPin)target=low;
                else if(endPin)target=high-span;
                var pinRank=startPin ? -1 : endPin ? 1 : 0;
                return {p:p,span:span,scale:itemScale,pinRank:pinRank,target:Math.max(low,Math.min(high-span,target))};
            }).sort(function(a,b) {return a.pinRank-b.pinRank || a.target-b.target || a.p.id.localeCompare(b.p.id);});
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
        var measured = _measuredExtent(p, options);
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
        if (!(wrapSize > 0)) return;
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
            cornerSlide: m.cornerSlide,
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
            var cwPad = p.kind === "cava" ? 4 : 8;
            var cwBand = isDetached ? 0 : cornerWrapBandDepth(p, options, fontScale, barMinimumDepth(options), wrapSize);
            var hReserve = isDetached ? (insetX + armH + gap) : (Math.max(insetX + armH, armH + cwPad * 2, cwBand) + gap);
            var vReserve = isDetached ? (insetY + armV + gap) : (Math.max(insetY + armV, armV + cwPad * 2, cwBand) + gap);
            if (hReserve > bounds[ce.horizontal][ce.hStart ? "start" : "end"])
                bounds[ce.horizontal][ce.hStart ? "start" : "end"] = hReserve;
            if (vReserve > bounds[ce.vertical][ce.vStart ? "start" : "end"])
                bounds[ce.vertical][ce.vStart ? "start" : "end"] = vReserve;
            rec.wrapReserveH = hReserve;
            rec.wrapReserveV = vReserve;
        }
        result.push(rec);
    });
    function armsOverlap(a, b) {
        if (!a || !b) return false;
        return a.x + a.width > b.x + 0.5 && b.x + b.width > a.x + 0.5
            && a.y + a.height > b.y + 0.5 && b.y + b.height > a.y + 0.5;
    }
    for (var ci = 0; ci < result.length; ++ci) {
        var ra = result[ci];
        if (!ra || ra.capacityConflict) continue;
        for (var cj = ci + 1; cj < result.length; ++cj) {
            var rb = result[cj];
            if (!rb || rb.capacityConflict) continue;
            if (armsOverlap(ra.wrapHorizontalRect, rb.wrapHorizontalRect)
                    || armsOverlap(ra.wrapVerticalRect, rb.wrapVerticalRect)
                    || armsOverlap(ra.wrapHorizontalRect, rb.wrapVerticalRect)
                    || armsOverlap(ra.wrapVerticalRect, rb.wrapHorizontalRect)) {
                ra.capacityConflict = "Corner-wrapped modules overlap on this Screen Edge";
                rb.capacityConflict = "Corner-wrapped modules overlap on this Screen Edge";
            }
        }
    }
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
            var measured = _measuredExtent(p, options);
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
                attachedStripDepth = Math.max(edgeThickness(options, edge), stripMinimumDepth(attachedEnabled, edge, options, barMinimumDepth(options)), stripDepth(attachedEnabled, edge, options, fontScale));
        }
        var metrics = list.map(function(p) {
            var measured = _measuredExtent(p, options);
            var rot = normalizeRotation(p.rotation,edge);
            var parallel = isParallelToEdge(edge,rot);
            var rotVert = isVerticalRotation(rot);
            var natural = p.detached === true
                ? detachedNaturalSpan(p, options, fs, horizontal)
                : (Number.isFinite(measured) && !(options?.editing && measured<1) ? Math.max(0,measured)
                    : placementDefaultExtent(p,options,rotVert)*fs);
            var size = moduleSize(p,options);
            var crossUnit = moduleCrossBase(p, options, fs);
            var designSpan = natural*size;
            var designCross = crossUnit*size;
            var rawAlong = parallel ? designSpan : designCross;
            var rawCross = parallel ? designCross : designSpan;
            var eb = parallel ? elasticBounds(p.kind, p, options) : null;
            var elasticMin = eb ? Math.min(rawAlong, eb.min * fs) : rawAlong;
            if (p.detached === true) {
                var outer = detachedOuterSize(p.kind, rawAlong, rawCross, parallel, fs, size);
                var padCross = Math.max(4, Math.round(5 * fs * size));
                var padAlong = Math.max(10, Math.round(12 * fs * size));
                var joinedCross = Math.round(rawCross + (parallel ? padCross : padAlong) * 2);
                var fullPad = Math.max(0, (outer.along - rawAlong) * 0.5);
                return {
                    designSpan: designSpan,
                    naturalSpan: natural,
                    designCross: designCross,
                    innerAlong: rawAlong,
                    baseInnerAlong: rawAlong,
                    elasticMin: elasticMin,
                    innerCross: rawCross,
                    detached: true,
                    detachedShape: outer.shape,
                    rotation: rot,
                    parallel: parallel,
                    soloAlong: outer.along,
                    soloCross: outer.cross,
                    joinedCross: joinedCross,
                    fullPad: fullPad,
                    padStart: fullPad,
                    padEnd: fullPad,
                    soloPadStart: 0,
                    soloPadEnd: 0,
                    clusterKey: "",
                    clusterIndex: -1,
                    alongSize: outer.along,
                    crossSize: outer.cross
                };
            }
            return {
                designSpan: designSpan,
                naturalSpan: natural,
                designCross: designCross,
                innerAlong: rawAlong,
                baseInnerAlong: rawAlong,
                elasticMin: elasticMin,
                rotation: rot,
                parallel: parallel,
                alongSize: rawAlong,
                crossSize: rawCross
            };
        });
        if (!list.length || length < 1) return;
        function _solveResponsiveSizes(rawSizes) {
            var workingSizes = rawSizes.slice();
            var compressedInners = metrics.map(function(m) { return m.baseInnerAlong; });
            var elasticFlags = list.map(function() { return false; });
            var passScale = 1;
            var effectiveGap = gap;
            var usable = Math.max(0, high - low);
            var edgeMargins = Math.max(0, length - usable);
            var totalGaps = gap * Math.max(0, list.length - 1);
            var safeBudget = Math.min(usable, Math.max(0, length * 0.92 - edgeMargins));
            function _effectiveItemSpan(p, sz) {
                return (p && p.locked) ? sz * bounded(p.lockScale, 1, 0.01, 1) : sz;
            }
            var rawTotal = workingSizes.reduce(function(sum, n, idx) { return sum + _effectiveItemSpan(list[idx], n); }, 0);
            if (rawTotal + totalGaps > safeBudget + 1e-7) {
                var slacks = list.map(function(p, i) {
                    var m = metrics[i];
                    if (!m || p.locked || !m.parallel) return 0;
                    return Math.max(0, Math.min(rawSizes[i] - 1, m.baseInnerAlong - m.elasticMin));
                });
                var totalSlack = slacks.reduce(function(sum, s) { return sum + s; }, 0);
                var excess = (rawTotal + totalGaps) - safeBudget;
                if (totalSlack > 1e-7 && excess > 1e-7) {
                    var shrinkRatio = Math.min(1, excess / totalSlack);
                    for (var si = 0; si < list.length; si++) {
                        if (slacks[si] > 1e-7) {
                            var delta = slacks[si] * shrinkRatio;
                            workingSizes[si] = Math.max(1, rawSizes[si] - delta);
                            compressedInners[si] = Math.max(1, metrics[si].baseInnerAlong - delta);
                            elasticFlags[si] = delta > 0.05;
                        }
                    }
                }
            }
            var afterTier1Total = workingSizes.reduce(function(sum, n, idx) { return sum + _effectiveItemSpan(list[idx], n); }, 0);
            var hasLocked = list.some(function(p) { return p.locked; });
            if (!hasLocked && usable > 0 && afterTier1Total + totalGaps > usable + 1e-7) {
                var denom = afterTier1Total + totalGaps;
                if (denom * 0.72 <= usable + 1e-7) {
                    var targetBudget = Math.max(0, usable - 1e-4);
                    passScale = Math.max(0.72, Math.min(1, denom > 1e-7 ? targetBudget / denom : 1));
                    effectiveGap = gap * passScale;
                } else {
                    // Edge cannot fit even at the 0.72 minimum passScale: revert so explicit capacityConflict preserves uncompressed spans.
                    workingSizes = rawSizes.slice();
                    compressedInners = metrics.map(function(m) { return m.baseInnerAlong; });
                    elasticFlags = list.map(function() { return false; });
                    passScale = 1;
                    effectiveGap = gap;
                }
            }
            return {
                passSizes: workingSizes,
                passScale: passScale,
                effectiveGap: effectiveGap,
                compressedInners: compressedInners,
                elasticFlags: elasticFlags
            };
        }
        function _packEdgePass(rawSizes, allowLockFallback) {
            var solved = _solveResponsiveSizes(rawSizes);
            var passSizes = solved.passSizes;
            var passScale = solved.passScale;
            var effectiveGap = solved.effectiveGap;
            var passTotal = passSizes.reduce(function(sum, n) { return sum + n * passScale; }, 0);
            var capSlack = passScale < 1 - 1e-6 ? 1e-4 : 1e-7;
            var passCapError = passTotal + effectiveGap * Math.max(0, list.length - 1) > high - low + capSlack
                ? "Not enough space on this Edge. Move a module or choose a smaller size." : "";
            var passLocked = list.some(function(p) { return p.locked; })
                ? packLockedEdge(list, passSizes, length, effectiveGap, options, horizontal, low, high)
                : null;
            if (passLocked?.records) {
                passCapError = "";
                passLocked.records.forEach(function(lr) {
                    var li = list.findIndex(function(item) { return item && item.id === lr.id; });
                    if (li >= 0) {
                        lr.elasticCompressed = solved.elasticFlags[li];
                        lr.innerAlongSolved = solved.compressedInners[li];
                    }
                });
            } else if (!allowLockFallback && passLocked?.error) {
                // Revert Tier 1 compression on rejected locked layouts so capacityConflict keeps uncompressed spans.
                passSizes = rawSizes.slice();
                solved.compressedInners = metrics.map(function(m) { return m.baseInnerAlong; });
                solved.elasticFlags = list.map(function() { return false; });
                passScale = 1;
                effectiveGap = gap;
                passTotal = passSizes.reduce(function(sum, n) { return sum + n; }, 0);
            }
            var recs = passLocked?.records;
            if (!recs) {
                var targets = list.map(function(p, index) {
                    var pos = (allowLockFallback && p.locked) ? bounded(p.lockPosition, p.position, 0, 1) : p.position;
                    var spanPx = passSizes[index] * passScale;
                    var raw = pos * length - spanPx / 2;
                    return high - spanPx >= low ? Math.max(low, Math.min(high - spanPx, raw)) : raw;
                });
                ["start", "center", "end"].forEach(function(alignment) {
                    var indices = list.map(function(p, i) { return p.alignment === alignment ? i : -1; })
                        .filter(function(i) { return i >= 0; })
                        .sort(function(a, b) { return list[a].position - list[b].position || a - b; });
                    var groupSpan = indices.reduce(function(sum, i) { return sum + passSizes[i] * passScale; }, 0) + Math.max(0, indices.length - 1) * effectiveGap;
                    var start = alignment === "start" ? low : alignment === "end" ? high - groupSpan : (length - groupSpan) / 2;
                    indices.forEach(function(i) { targets[i] = start; start += passSizes[i] * passScale + effectiveGap; });
                });
                function _alignRank(p) {
                    return p.alignment === "start" ? 0 : (p.alignment === "end" ? 2 : 1);
                }
                var order = list.map(function(p, index) { return { placement: p, index: index }; }).sort(function(a, b) {
                    var ra = _alignRank(a.placement), rb = _alignRank(b.placement);
                    if (ra !== rb) return ra - rb;
                    return targets[a.index] - targets[b.index]
                        || a.placement.position - b.placement.position
                        || a.placement.id.localeCompare(b.placement.id);
                });
                var cursor = low;
                recs = order.map(function(entry) {
                    var p = entry.placement, index = entry.index;
                    var size = passSizes[index] * passScale;
                    var start = Math.max(cursor, targets[index]);
                    cursor = start + size + effectiveGap;
                    return Object.assign({}, p, {
                        along: start,
                        span: size,
                        layoutScale: passScale,
                        elasticCompressed: solved.elasticFlags[index],
                        innerAlongSolved: solved.compressedInners[index],
                        vertical: !horizontal,
                        depth: bounded(options?.depth, 36, 22, 64) * p.depth,
                        compact: p.compact
                    });
                });
                var end = high;
                for (var ri = recs.length - 1; ri >= 0; ri--) {
                    recs[ri].along = Math.max(low, Math.min(recs[ri].along, end - recs[ri].span));
                    end = recs[ri].along - effectiveGap;
                }
                if (!passCapError && passTotal + effectiveGap * Math.max(0, list.length - 1) <= high - low + capSlack) {
                    var clampCursor = low;
                    for (var ci = 0; ci < recs.length; ci++) {
                        recs[ci].along = Math.max(clampCursor, Math.min(high - recs[ci].span, recs[ci].along));
                        clampCursor = recs[ci].along + recs[ci].span + effectiveGap;
                    }
                }
                if (!allowLockFallback && passLocked?.error)
                    recs = recs.map(function(p) { return Object.assign({}, p, { lockConflict: passLocked.error }); });
            }
            if (!allowLockFallback && (passCapError || passLocked?.error)) {
                recs = recs.map(function(p) {
                    return Object.assign({}, p, { capacityConflict: passCapError || passLocked.error });
                });
            }
            return recs;
        }
        var soloSizes = metrics.map(function(m) { return m.soloAlong ?? m.alongSize; });
        var records;
        var hasExplicitDetachedGroup = hasDetached && list.some(function(p) {
            return p.detached === true && p.cornerWrap !== true && hasExplicitGroup(p);
        });
        var edgeCwGroupStarts = {};
        var edgeCwGroupEnds = {};
        if (hasExplicitDetachedGroup) {
            (placements || []).forEach(function(cwP) {
                if (!cwP || cwP.enabled === false || cwP.cornerWrap !== true || cwP.detached !== true)
                    return;
                var cwGid = explicitGroupId(cwP);
                if (!cwGid) return;
                var ce = cornerEdges(cornerWrapCorner(cwP));
                if (ce.horizontal === edge) {
                    if (ce.hStart) edgeCwGroupStarts[cwGid] = true;
                    else edgeCwGroupEnds[cwGid] = true;
                } else if (ce.vertical === edge) {
                    if (ce.vStart) edgeCwGroupStarts[cwGid] = true;
                    else edgeCwGroupEnds[cwGid] = true;
                }
            });
        }
        if ((options?.edgeJoinModules?.[edge] === true || hasExplicitDetachedGroup) && hasDetached) {
            // Pass 1 discovers joinable detached clusters using solo bounds; Pass 2 packs with
            // interior padStart/padEnd removed so joined modules sit at exact user/gap spacing.
            var pass1Recs = _packEdgePass(soloSizes, true);
            var legacyJoinOnEdge = options?.edgeJoinModules?.[edge] === true;
            var joinable = pass1Recs.filter(function(r) {
                if (!r || r.detached !== true || r.cornerWrap === true || r.ungrouped === true || !(r.span > 0))
                    return false;
                return hasExplicitGroup(r) || legacyJoinOnEdge;
            }).sort(function(a, b) {
                return a.along - b.along || String(a.id || "").localeCompare(String(b.id || ""));
            });
            var nearbyJoinGap = gap + 16;
            function _pass1HasBlockerBetween(prevEnd, curStart, gid) {
                for (var bi = 0; bi < pass1Recs.length; ++bi) {
                    var br = pass1Recs[bi];
                    if (!br || br.detached !== true || !(br.span > 0)) continue;
                    if (gid ? (explicitGroupId(br) === gid) : (!hasExplicitGroup(br) && br.ungrouped !== true))
                        continue;
                    if (br.along >= prevEnd - 0.5 && br.along + br.span <= curStart + 0.5)
                        return true;
                }
                return false;
            }
            var joinClusters = [];
            joinable.forEach(function(cur) {
                var curGrp = joinClusters[joinClusters.length - 1];
                var curGid = explicitGroupId(cur);
                var sameGid = curGrp && (curGrp.groupId === curGid)
                    && (curGid.length > 0 || legacyJoinOnEdge);
                var blocked = curGrp && _pass1HasBlockerBetween(curGrp.endAlong, cur.along, curGid);
                if (curGrp && sameGid && !blocked && (cur.along - curGrp.endAlong) <= nearbyJoinGap) {
                    curGrp.endAlong = Math.max(curGrp.endAlong, cur.along + cur.span);
                    curGrp.members.push(cur);
                } else {
                    joinClusters.push({ groupId: curGid, endAlong: cur.along + cur.span, members: [cur] });
                }
            });
            function _assignJoinClusters(clusters) {
                metrics.forEach(function(m) {
                    if (!m || !m.detached) return;
                    m.padStart = m.fullPad;
                    m.padEnd = m.fullPad;
                    m.soloPadStart = 0;
                    m.soloPadEnd = 0;
                    m.alongSize = m.soloAlong;
                    m.crossSize = m.soloCross;
                    m.clusterKey = "";
                    m.clusterIndex = -1;
                });
                clusters.forEach(function(grp, cIdx) {
                    var grpGid = grp.groupId || "";
                    var firstMem = grp.members[0];
                    var lastMem = grp.members[grp.members.length - 1];
                    var touchesCwStart = Boolean(!grp.disallowCwStart && grpGid && edgeCwGroupStarts[grpGid] && firstMem && (firstMem.along - low) <= nearbyJoinGap);
                    var touchesCwEnd = Boolean(!grp.disallowCwEnd && grpGid && edgeCwGroupEnds[grpGid] && lastMem && (high - (lastMem.along + lastMem.span)) <= nearbyJoinGap);
                    grp._appliedCwStart = touchesCwStart;
                    grp._appliedCwEnd = touchesCwEnd;
                    if (grp.members.length < 2 && !touchesCwStart && !touchesCwEnd) return;
                    grp.members.forEach(function(mem, mi) {
                        var li = list.findIndex(function(item) { return item.id === mem.id; });
                        var m = li >= 0 ? metrics[li] : null;
                        if (!m || !m.detached) return;
                        var joinPrev = mi > 0 || (mi === 0 && touchesCwStart);
                        var joinNext = mi < grp.members.length - 1 || (mi === grp.members.length - 1 && touchesCwEnd);
                        m.padStart = joinPrev ? 0 : m.fullPad;
                        m.padEnd = joinNext ? 0 : m.fullPad;
                        m.soloPadStart = joinPrev ? m.fullPad : 0;
                        m.soloPadEnd = joinNext ? m.fullPad : 0;
                        m.alongSize = Math.max(1, Math.round(m.baseInnerAlong + m.padStart + m.padEnd));
                        // Joined pill members share uniform pill cross-height so nearly-square
                        // members (utilButtons/distroIcon) never bloat one group taller than peers.
                        m.crossSize = m.joinedCross;
                        m.clusterKey = edge + ":" + cIdx;
                        m.clusterIndex = mi;
                    });
                });
            }
            _assignJoinClusters(joinClusters);
            var pass2Sizes = metrics.map(function(m) { return m.alongSize; });
            records = _packEdgePass(pass2Sizes, false);
            // If solo Pass-1 chain pressure temporarily pushed two separate groups within
            // nearbyJoinGap (e.g. a crowded center block next to a distant right group),
            // split any cluster whose Pass-2 settled gap exceeds nearbyJoinGap + cap slack
            // and repack so detached clusters settle with exact end caps.
            var refinedClusters = [];
            var anySplit = false;
            joinClusters.forEach(function(grp) {
                var mapped = grp.members.map(function(mem) {
                    return records.find(function(r) { return r && r.id === mem.id; }) || mem;
                });
                var curSub = {
                    groupId: grp.groupId || "",
                    disallowCwStart: Boolean(grp.disallowCwStart),
                    disallowCwEnd: false,
                    members: [mapped[0]]
                };
                if (grp._appliedCwStart && mapped.length > 0 && (mapped[0].along - low) > nearbyJoinGap) {
                    anySplit = true;
                    curSub.disallowCwStart = true;
                }
                for (var mi = 1; mi < mapped.length; ++mi) {
                    var prevR = mapped[mi - 1];
                    var curR = mapped[mi];
                    var prevLi = list.findIndex(function(it) { return it.id === prevR.id; });
                    var curLi = list.findIndex(function(it) { return it.id === curR.id; });
                    var maxCapSlack = (prevLi >= 0 ? metrics[prevLi].fullPad : 0) + (curLi >= 0 ? metrics[curLi].fullPad : 0);
                    var settledGap = curR.along - (prevR.along + prevR.span);
                    if (settledGap > Math.max(nearbyJoinGap + maxCapSlack + 12, nearbyJoinGap * 1.5)) {
                        anySplit = true;
                        refinedClusters.push(curSub);
                        curSub = { groupId: grp.groupId || "", disallowCwStart: false, disallowCwEnd: false, members: [curR] };
                    } else {
                        curSub.members.push(curR);
                    }
                }
                if (grp._appliedCwEnd && mapped.length > 0 && (high - (mapped[mapped.length - 1].along + mapped[mapped.length - 1].span)) > nearbyJoinGap) {
                    anySplit = true;
                    curSub.disallowCwEnd = true;
                } else if (grp.disallowCwEnd) {
                    curSub.disallowCwEnd = true;
                }
                refinedClusters.push(curSub);
            });
            if (anySplit) {
                _assignJoinClusters(refinedClusters);
                pass2Sizes = metrics.map(function(m) { return m.alongSize; });
                records = _packEdgePass(pass2Sizes, false);
            }
        } else {
            records = _packEdgePass(soloSizes, false);
        }
        records.forEach(function(p) {
            var m = metrics[list.findIndex(function(item) { return item.id === p.id; })];
            var itemScale = p.layoutScale ?? 1;
            var solvedInner = Number.isFinite(p.innerAlongSolved) ? p.innerAlongSolved : (m ? m.innerAlong : 0);
            delete p.innerAlongSolved;
            p.layoutScale = itemScale;
            p.edgeStart=low;p.edgeEnd=high;
            if (hasExplicitRotation(p.rotation)) p.rotation = m ? m.rotation : normalizeRotation(p.rotation,edge);
            var defaultCross = moduleCrossBase(p, options, fs)*moduleSize(p,options)*itemScale;
            var cross = m ? m.crossSize*itemScale : defaultCross;
            if (m) p.naturalSpan = m.naturalSpan;
            if (m && !m.detached) {
                p.designSpan = m.designSpan*itemScale;
                p.designCross = m.designCross*itemScale;
            }
            var oppName = edge === "top" ? "bottom" : (edge === "bottom" ? "top" : (edge === "left" ? "right" : "left"));
            var oppInset = Math.max(edgeThickness(options, oppName), attachedStripDepthForEdge(placements, oppName, options, fontScale));
            if (p.detached === true && m && m.detached) {
                var detachOff = detachedEdgeOffset(edge, options, fontScale, attachedStripDepth);
                p.detached = true;
                p.detachedShape = m.detachedShape;
                p.detachedRadius = Math.min((solvedInner + m.fullPad * 2) * itemScale, cross) * 0.5;
                p.padStart = m.padStart * itemScale;
                p.padEnd = m.padEnd * itemScale;
                p.soloPadStart = m.soloPadStart * itemScale;
                p.soloPadEnd = m.soloPadEnd * itemScale;
                p.islandClusterKey = m.clusterKey || "";
                p.islandClusterIndex = m.clusterIndex;
                p.innerSpan = solvedInner * itemScale;
                p.innerCross = m.innerCross * itemScale;
                p.designSpan = m.designSpan * itemScale;
                p.designCross = m.designCross * itemScale;
                p.detachOffset = detachOff;
                p.content = horizontal ? {x:p.along,y:edge==="top"?detachOff:height-detachOff-cross,width:p.span,height:cross}
                    : {x:edge==="left"?detachOff:width-detachOff-cross,y:p.along,width:cross,height:p.span};
                var crossDimDet = horizontal ? height : width;
                if (!p.capacityConflict && crossDimDet > 1 && detachOff + cross > crossDimDet - oppInset - 4)
                    p.capacityConflict = "Module is too tall for this Edge. Rotate it or choose a smaller size.";
            } else {
                var inset = isUnifiedKind(p.kind) ? unifiedSurfacePad(p, options) : 8;
                p.content = horizontal ? {x:p.along,y:edge==="top"?inset:height-inset-cross,width:p.span,height:cross}
                    : {x:edge==="left"?inset:width-inset-cross,y:p.along,width:cross,height:p.span};
                var crossDimAtt = horizontal ? height : width;
                if (!p.capacityConflict && crossDimAtt > 1 && inset + cross > crossDimAtt - oppInset - 4)
                    p.capacityConflict = "Module is too tall for this Edge. Rotate it or choose a smaller size.";
            }
            result.push(p);
        });
    });
    // Guard against perpendicular-rotated or oversized modules colliding across opposite Edges.
    var oppositeOf = { top: "bottom", bottom: "top", left: "right", right: "left" };
    for (var ri = 0; ri < result.length; ri++) {
        var a = result[ri];
        if (!a || a.capacityConflict || a.cornerWrap === true || !a.content) continue;
        var oppEdge = oppositeOf[a.edge];
        if (!oppEdge) continue;
        var aRect = a.content;
        for (var rj = ri + 1; rj < result.length; rj++) {
            var b = result[rj];
            if (!b || b.capacityConflict || b.cornerWrap === true || !b.content || b.edge !== oppEdge) continue;
            var bRect = b.content;
            var ox = Math.min(aRect.x + aRect.width, bRect.x + bRect.width) - Math.max(aRect.x, bRect.x);
            var oy = Math.min(aRect.y + aRect.height, bRect.y + bRect.height) - Math.max(aRect.y, bRect.y);
            if (ox > 0.5 && oy > 0.5) {
                var oppMsg = "Modules on opposite Edges overlap. Rotate or resize a module.";
                a.capacityConflict = oppMsg;
                b.capacityConflict = oppMsg;
            }
        }
    }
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
function _screenCornerFromEdgeAndAdj(edge, adj) {
    if (edge === "top") return adj === "left" ? "topLeft" : (adj === "right" ? "topRight" : "");
    if (edge === "bottom") return adj === "left" ? "bottomLeft" : (adj === "right" ? "bottomRight" : "");
    if (edge === "left") return adj === "top" ? "topLeft" : (adj === "bottom" ? "bottomLeft" : "");
    if (edge === "right") return adj === "top" ? "topRight" : (adj === "bottom" ? "bottomRight" : "");
    return "";
}
// Only the visible end-most module can extend its local field to a corner.
// Foreground packing and popup anchors remain independent of this paint weld.
function cornerForModule(records,id,width,height) {
    var own=records.find(function(p) {return p.id===id && p.span>0;});
    if(!own || own.capacityConflict || own.detached === true || own.cornerWrap === true) return "";
    var corner=adjacentEdge(own,width,height);
    if(!corner) return "";
    var screenCorner = _screenCornerFromEdgeAndAdj(own.edge, corner);
    var cornerOccupied = screenCorner.length > 0 && records.some(function(p) {
        return p && p.id !== id && !p.capacityConflict && p.cornerWrap === true
            && (p.wrapCorner || cornerWrapCorner(p)) === screenCorner;
    });
    if (cornerOccupied) return "";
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
    var allLinearAttached = list.filter(function(p) {
        if (!p || p.capacityConflict || p.detached === true || p.cornerWrap === true || !(p.span > 0))
            return false;
        if (isUnifiedKind(p.kind) && !options?.editing && unifiedLauncherMode(options, p.kind) !== "module")
            return false;
        return options?.editing || !effectiveModuleAutoHide(p, options?.legacyBarAutoHide) || Boolean(options?.autoHideRevealedById?.[p.id]);
    });
    var visibleCornerWraps = list.filter(function(p) {
        return p && !p.capacityConflict && p.cornerWrap === true
            && (options?.editing || !effectiveModuleAutoHide(p, options?.legacyBarAutoHide) || Boolean(options?.autoHideRevealedById?.[p.id]));
    });
    var visibleCornerContext = allLinearAttached.concat(visibleCornerWraps);
    var directCorner = own.joinCorner !== false
        ? cornerForModule(visibleCornerContext, own.id, width, height)
        : "";
    if (directCorner) return directCorner;
    var adj = adjacentEdge(own, width, height);
    var edge = own.edge;
    var ownGid = explicitGroupId(own);
    var joinEnabled = (options?.edgeWidthAffectsModules?.[edge] === false || edgeThickness(options, edge) === 0)
        && (ownGid.length > 0 || options?.edgeJoinModules?.[edge] === true);
    if (!joinEnabled || own.ungrouped === true) return "";
    if (!options?.editing && effectiveModuleAutoHide(own, options?.legacyBarAutoHide) && !options?.autoHideRevealedById?.[own.id]) return "";
    var linearRecords = allLinearAttached.filter(function(p) {
        if (p.ungrouped === true) return false;
        return ownGid.length > 0 ? (explicitGroupId(p) === ownGid) : !hasExplicitGroup(p);
    });
    var sameEdge = linearRecords.filter(function(p) {
        return p.edge === edge;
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
    var startConnected = firstMod.joinCorner !== false
        && cornerForModule(visibleCornerContext, firstMod.id, width, height) === startCorner;
    var endConnected = lastMod.joinCorner !== false
        && cornerForModule(visibleCornerContext, lastMod.id, width, height) === endCorner;
    if (!startConnected || !endConnected) {
        list.forEach(function(cw) {
            if (!cw || cw.capacityConflict || cw.detached === true || cw.cornerWrap !== true) return;
            var cwGid = explicitGroupId(cw);
            if (ownGid.length > 0 ? (cwGid !== ownGid) : (cwGid.length > 0)) return;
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
function popupCornerForModule(records, id, width, height, options) {
    var joined = joinedCornerForModule(records, id, width, height, options);
    if (joined) return joined;
    var list = Array.from(records || []);
    if (!list.length || !id || !(width > 0) || !(height > 0)) return "";
    var own = list.find(function(p) { return p && p.id === id && p.span > 0; });
    if (!own || own.capacityConflict || own.detached === true || own.cornerWrap === true || own.joinCorner === false)
        return "";
    if (isUnifiedKind(own.kind) && !options?.editing && unifiedLauncherMode(options, own.kind) !== "module")
        return "";
    if (!options?.editing && effectiveModuleAutoHide(own, options?.legacyBarAutoHide) && !options?.autoHideRevealedById?.[own.id])
        return "";
    var edge = own.edge;
    // On a continuous full-edge Screen Edge bar (edgeWidthAffectsModules !== false
    // and non-zero edgeThickness), all attached linear modules sit inside one
    // uninterrupted edge strip running corner-to-corner, so popups opened near a
    // corner weld cleanly into that adjacent Screen Edge corner.
    var continuousEdge = options?.edgeWidthAffectsModules?.[edge] !== false
        && edgeThickness(options, edge) > 0;
    if (!continuousEdge) return "";
    var adj = adjacentEdge(own, width, height);
    if (!adj) return "";
    var screenCorner = _screenCornerFromEdgeAndAdj(edge, adj);
    var blockedByDetachedCw = screenCorner.length > 0 && list.some(function(p) {
        return p && p.id !== id && !p.capacityConflict && p.cornerWrap === true && p.detached === true
            && (p.wrapCorner || cornerWrapCorner(p)) === screenCorner
            && (options?.editing || !effectiveModuleAutoHide(p, options?.legacyBarAutoHide) || Boolean(options?.autoHideRevealedById?.[p.id]));
    });
    return blockedByDetachedCw ? "" : adj;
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
            var minBarD = barMinimumDepth(options);
            records.filter(function(r) {return r.edge===pair[0]&&!r.capacityConflict;}).forEach(function(a) {
                records.filter(function(r) {return r.edge===pair[1]&&!r.capacityConflict;}).forEach(function(b) {
                    var aPad = (a.detached !== true && b.detached === true) ? (a.kind === "cava" ? 4 : 8) : 0;
                    var bPad = (b.detached !== true && a.detached === true) ? (b.kind === "cava" ? 4 : 8) : 0;
                    var aFloor = (aPad > 0 && !isUnifiedKind(a.kind) && a.kind !== "cava") ? scaledMinimumDepth(minBarD, moduleSize(a, options)) : 0;
                    var bFloor = (bPad > 0 && !isUnifiedKind(b.kind) && b.kind !== "cava") ? scaledMinimumDepth(minBarD, moduleSize(b, options)) : 0;
                    var aDepth = aPad > 0 ? Math.max(aFloor, a.content.height + aPad + (pair[0] === "top" ? a.content.y : (height - a.content.y - a.content.height))) : 0;
                    var bDepth = bPad > 0 ? Math.max(bFloor, b.content.width + bPad + (pair[1] === "left" ? b.content.x : (width - b.content.x - b.content.width))) : 0;
                    var x = aPad > 0
                        ? { x: a.content.x - aPad,
                            y: pair[0] === "top" ? 0 : height - aDepth,
                            width: a.content.width + aPad * 2,
                            height: aDepth }
                        : a.content;
                    var y = bPad > 0
                        ? { x: pair[1] === "left" ? 0 : width - bDepth,
                            y: b.content.y - bPad,
                            width: bDepth,
                            height: b.content.height + bPad * 2 }
                        : b.content;
                    if(x.x>=y.x+y.width+gap || y.x>=x.x+x.width+gap || x.y>=y.y+y.height+gap || y.y>=x.y+x.height+gap)return;
                    var h=Math.max(y.width+8, pair[1]==="left" ? y.x+y.width : width-y.x)+gap;
                    var v=Math.max(x.height+8, pair[0]==="top" ? x.y+x.height : height-x.y)+gap;
                    if(h>bounds[pair[0]][pair[2]]){bounds[pair[0]][pair[2]]=h;changed=true;}
                    if(v>bounds[pair[1]][pair[3]]){bounds[pair[1]][pair[3]]=v;changed=true;}
                });
            });
        });
        ["top","right","bottom","left"].forEach(function(edge) {
            var horiz = edge === "top" || edge === "bottom";
            var len = horiz ? width : height;
            var startAdj = horiz ? "left" : "top";
            var endAdj = horiz ? "right" : "bottom";
            var startStrip = Math.max(edgeThickness(options, startAdj), attachedStripDepthForEdge(placements, startAdj, options, fontScale));
            var endStrip = Math.max(edgeThickness(options, endAdj), attachedStripDepthForEdge(placements, endAdj, options, fontScale));
            var startMin = startStrip > 0 ? detachedEdgeOffset(startAdj, options, fontScale, startStrip) : 0;
            var endMin = endStrip > 0 ? detachedEdgeOffset(endAdj, options, fontScale, endStrip) : 0;
            records.forEach(function(r) {
                if (!r || r.capacityConflict || r.edge !== edge || r.detached !== true || r.cornerWrap === true) return;
                if (startMin > 0 && r.along < startMin - 0.5 && startMin > bounds[edge].start) {
                    bounds[edge].start = startMin;
                    changed = true;
                }
                if (endMin > 0 && r.along + r.span > len - endMin + 0.5 && endMin > bounds[edge].end) {
                    bounds[edge].end = endMin;
                    changed = true;
                }
            });
        });
        if (cornerRecords.length) {
            cornerRecords.forEach(function(cw) {
                if (!cw || cw.capacityConflict) return;
                var arms = [cw.wrapHorizontalRect, cw.wrapVerticalRect].filter(Boolean);
                records.forEach(function(r) {
                    if (!r || r.capacityConflict || !r.content) return;
                    var pad = (cw.detached === true && r.detached !== true) ? (r.kind === "cava" ? 4 : 8) : 0;
                    var rc = {
                        x: r.content.x - pad,
                        y: r.content.y - pad,
                        width: r.content.width + pad * 2,
                        height: r.content.height + pad * 2
                    };
                    for (var ai = 0; ai < arms.length; ai++) {
                        var arm = arms[ai];
                        var ox = Math.min(arm.x + arm.width, rc.x + rc.width) - Math.max(arm.x, rc.x);
                        var oy = Math.min(arm.y + arm.height, rc.y + rc.height) - Math.max(arm.y, rc.y);
                        if (ox > 0.5 && oy > 0.5) {
                            var rHoriz = r.edge === "top" || r.edge === "bottom";
                            var rLen = rHoriz ? width : height;
                            var armStart = rHoriz ? arm.x : arm.y;
                            var armEnd = rHoriz ? (arm.x + arm.width) : (arm.y + arm.height);
                            var cwCe = cornerEdges(cw.wrapCorner || cornerWrapCorner(cw));
                            var reserveStart = (r.edge === cwCe.horizontal) ? cwCe.hStart
                                : ((r.edge === cwCe.vertical) ? cwCe.vStart : ((armStart + armEnd) * 0.5 <= rLen * 0.5));
                            if (reserveStart) {
                                var needStart = armEnd + pad + gap;
                                if (needStart > bounds[r.edge].start + 0.5 && needStart < rLen * 0.75) {
                                    bounds[r.edge].start = needStart;
                                    changed = true;
                                }
                            } else {
                                var needEnd = (rLen - armStart) + pad + gap;
                                if (needEnd > bounds[r.edge].end + 0.5 && needEnd < rLen * 0.75) {
                                    bounds[r.edge].end = needEnd;
                                    changed = true;
                                }
                            }
                        }
                    }
                });
            });
        }
        if(!changed)break;
    }
    var finalRecords = changed ? packGeometry(placements,width,height,options,fontScale,bounds) : records;
    if (cornerRecords.length) {
        var cwConflictMsg = "Corner-wrapped module overlaps another module on this Screen Edge.";
        cornerRecords.forEach(function(cw) {
            if (!cw || cw.capacityConflict) return;
            var arms = [cw.wrapHorizontalRect, cw.wrapVerticalRect].filter(Boolean);
            finalRecords.forEach(function(r) {
                if (!r || r.capacityConflict || !r.content) return;
                var pad = (cw.detached === true && r.detached !== true) ? (r.kind === "cava" ? 4 : 8) : 0;
                var rc = {
                    x: r.content.x - pad,
                    y: r.content.y - pad,
                    width: r.content.width + pad * 2,
                    height: r.content.height + pad * 2
                };
                for (var ai = 0; ai < arms.length; ai++) {
                    var arm = arms[ai];
                    var ox = Math.min(arm.x + arm.width, rc.x + rc.width) - Math.max(arm.x, rc.x);
                    var oy = Math.min(arm.y + arm.height, rc.y + rc.height) - Math.max(arm.y, rc.y);
                    if (ox > 0.5 && oy > 0.5) {
                        cw.capacityConflict = cwConflictMsg;
                        r.capacityConflict = cwConflictMsg;
                        break;
                    }
                }
            });
        });
    }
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
    var edges=["top","right","bottom","left"];
    var normW=Math.max(1,width),normH=Math.max(1,height);
    var normDists=[y/normH,(width-x)/normW,(height-y)/normH,x/normW];
    var nearest=normDists.indexOf(Math.min.apply(null,normDists)),current=edges.indexOf(context.edge);
    var fs=bounded(fontScale,1,.7,2);
    var stationary=Number.isFinite(context.originX) && Math.hypot(x-context.originX,y-context.originY)<4*fs;
    var hyst=(14*fs)/Math.max(1,Math.min(normW,normH));
    var edge=current>=0 && (stationary || normDists[current]<=normDists[nearest]+hyst) ? context.edge : edges[nearest];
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
    if (Number.isFinite(Number(result.designSpan))) result.designSpan = 0;
    if (Number.isFinite(Number(result.designCross))) result.designCross = 0;
    if(surface){result.surface=point;result.radius=0;}
    return result;
}
function _recordDetachMorph(rec) {
    if (!rec) return 0;
    var det = rec.detached === true;
    return Number.isFinite(Number(rec.detachMorph))
        ? bounded(rec.detachMorph, det ? 1 : 0, 0, 1)
        : (det ? 1 : 0);
}
function widthRecord(a,b,t,frame,surface) {
    var result=Object.assign({},b);
    result.content=widthRect(a.content,b.content,t);
    result.along=widthMix(a.along,b.along,t);
    result.span=widthMix(a.span,b.span,t);
    result.depth=widthMix(a.depth,b.depth,t);
    if (!surface) {
        if (a.designSpan !== undefined || b.designSpan !== undefined) {
            var aDS = Number.isFinite(Number(a.designSpan)) ? Number(a.designSpan) : Number(a.span || 0);
            var bDS = Number.isFinite(Number(b.designSpan)) ? Number(b.designSpan) : Number(b.span || 0);
            result.designSpan = widthMix(aDS, bDS, t);
        }
        if (a.designCross !== undefined || b.designCross !== undefined) {
            var aDC = Number.isFinite(Number(a.designCross)) ? Number(a.designCross) : (a.vertical ? a.content.width : a.content.height);
            var bDC = Number.isFinite(Number(b.designCross)) ? Number(b.designCross) : (b.vertical ? b.content.width : b.content.height);
            result.designCross = widthMix(aDC, bDC, t);
        }
        var aDet = a.detached === true;
        var bDet = b.detached === true;
        var aMorph = _recordDetachMorph(a);
        var bMorph = _recordDetachMorph(b);
        result.detachMorph = widthMix(aMorph, bMorph, t);
        var aHasPads = aDet || aMorph > 0.001;
        var bHasPads = bDet || bMorph > 0.001;
        if (aHasPads && !bDet && a.detachedShape && !result.detachedShape)
            result.detachedShape = a.detachedShape;
        var aPad0 = aHasPads ? (Number(a.padStart) || 0) : 0;
        var bPad0 = bHasPads ? (Number(b.padStart) || 0) : 0;
        var aPad1 = aHasPads ? (Number(a.padEnd) || 0) : 0;
        var bPad1 = bHasPads ? (Number(b.padEnd) || 0) : 0;
        var aSolo0 = aHasPads ? (Number(a.soloPadStart) || 0) : 0;
        var bSolo0 = bHasPads ? (Number(b.soloPadStart) || 0) : 0;
        var aSolo1 = aHasPads ? (Number(a.soloPadEnd) || 0) : 0;
        var bSolo1 = bHasPads ? (Number(b.soloPadEnd) || 0) : 0;
        result.padStart = widthMix(aPad0, bPad0, t);
        result.padEnd = widthMix(aPad1, bPad1, t);
        result.soloPadStart = widthMix(aSolo0, bSolo0, t);
        result.soloPadEnd = widthMix(aSolo1, bSolo1, t);
        var aInner = Number.isFinite(Number(a.innerSpan)) ? Number(a.innerSpan) : Math.max(0, Number(a.span || 0) - aPad0 - aPad1);
        var bInner = Number.isFinite(Number(b.innerSpan)) ? Number(b.innerSpan) : Math.max(0, Number(b.span || 0) - bPad0 - bPad1);
        result.innerSpan = widthMix(aInner, bInner, t);
        var aCross = Number.isFinite(Number(a.innerCross)) ? Number(a.innerCross) : (a.vertical ? a.content.width : a.content.height);
        var bCross = Number.isFinite(Number(b.innerCross)) ? Number(b.innerCross) : (b.vertical ? b.content.width : b.content.height);
        result.innerCross = widthMix(aCross, bCross, t);
        if (a.cornerWrap === true && b.cornerWrap === true && a.wrapCorner === b.wrapCorner) {
            result.cornerWrapSize = widthMix(Number(a.cornerWrapSize ?? 1), Number(b.cornerWrapSize ?? 1), t);
            result.wrapInsetX = widthMix(Number(a.wrapInsetX ?? 8), Number(b.wrapInsetX ?? 8), t);
            result.wrapInsetY = widthMix(Number(a.wrapInsetY ?? 8), Number(b.wrapInsetY ?? 8), t);
            result.wrapArmH = widthMix(Number(a.wrapArmH ?? 96), Number(b.wrapArmH ?? 96), t);
            result.wrapArmV = widthMix(Number(a.wrapArmV ?? 96), Number(b.wrapArmV ?? 96), t);
            result.wrapThickness = widthMix(Number(a.wrapThickness ?? 32), Number(b.wrapThickness ?? 32), t);
            result.wrapInnerThickness = widthMix(Number(a.wrapInnerThickness ?? 32), Number(b.wrapInnerThickness ?? 32), t);
            result.wrapArcRadius = widthMix(Number(a.wrapArcRadius ?? 22), Number(b.wrapArcRadius ?? 22), t);
            result.cornerSlide = widthMix(Number(a.cornerSlide ?? 0.5), Number(b.cornerSlide ?? 0.5), t);
            if (a.wrapHorizontalRect && b.wrapHorizontalRect)
                result.wrapHorizontalRect = widthRect(a.wrapHorizontalRect, b.wrapHorizontalRect, t);
            if (a.wrapVerticalRect && b.wrapVerticalRect)
                result.wrapVerticalRect = widthRect(a.wrapVerticalRect, b.wrapVerticalRect, t);
            if (Number(a.wrapReserveH) > 0 || Number(b.wrapReserveH) > 0)
                result.wrapReserveH = widthMix(Number(a.wrapReserveH || b.wrapReserveH || 0), Number(b.wrapReserveH || a.wrapReserveH || 0), t);
            if (Number(a.wrapReserveV) > 0 || Number(b.wrapReserveV) > 0)
                result.wrapReserveV = widthMix(Number(a.wrapReserveV || b.wrapReserveV || 0), Number(b.wrapReserveV || a.wrapReserveV || 0), t);
        }
    }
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
function widthMorphShapeMembers(shape,records) {
    if (shape && shape.cornerWrapArm === true) return [];
    return records.filter(function(r) {
        return r && r.cornerWrap !== true
            && (r.detached !== true || _recordDetachMorph(r) < 0.999)
            && r.edge===shape.edge && r.along+r.span/2>=shape.along-0.01
            && r.along+r.span/2<=shape.along+shape.span+0.01;
    }).map(function(r){return r.id;});
}
function widthExpandSurface(shape,members,records) {
    var s=Object.assign({},shape.surface);
    members.forEach(function(id) {
        var r=records.find(function(rec){return rec.id===id;});
        if(!r || r.edge!==shape.edge || r.detached===true || Number(r.detachMorph) > 0.001 || !(r.content.width>0 && r.content.height>0))return;
        var pad = isUnifiedKind(r.kind) ? Math.min(8, Math.max(4, Math.round(Math.min(r.content.width, r.content.height) * 0.25))) : 8;
        var rx=r.content.x-pad,ry=r.content.y-pad,rr=r.content.x+r.content.width+pad,rb=r.content.y+r.content.height+pad;
        var sx=Math.min(s.x,rx),sy=Math.min(s.y,ry);
        s={x:sx,y:sy,width:Math.max(s.x+s.width,rr)-sx,height:Math.max(s.y+s.height,rb)-sy};
    });
    return Object.assign({},shape,{surface:s});
}
function widthFrameBetween(from,to,t) {
    if(!from || !to)return t<=0 ? from : to;
    if(t>=1)return to;
    if(t<=0) {
        var fromRecs = from.records || [];
        var toRecs = to.records || [];
        var hasDetachDelta = fromRecs.some(function(a) {
            var b = toRecs.find(function(r) { return r && r.id === a.id; });
            if (!b) return false;
            return (a.detached === true) !== (b.detached === true)
                || Math.abs(_recordDetachMorph(a) - _recordDetachMorph(b)) > 0.001;
        });
        if(!hasDetachDelta)return from;
        var zeroIds = fromRecs.map(function(r) { return r.id; });
        toRecs.forEach(function(r) { if(zeroIds.indexOf(r.id)<0)zeroIds.push(r.id); });
        var zeroRecords = zeroIds.map(function(id) {
            var a = fromRecs.find(function(r) { return r.id === id; });
            var b = toRecs.find(function(r) { return r.id === id; });
            if(a && (!b || ((a.detached === true) === (b.detached === true)
                    && Math.abs(_recordDetachMorph(a) - _recordDetachMorph(b)) <= 0.001)))
                return a;
            if(a && b && a.edge !== b.edge)
                return b;
            return widthRecord(a || widthCollapsed(b, to, false), b || widthCollapsed(a, to, false), 0, to, false);
        });
        return Object.assign({}, from, { records: zeroRecords });
    }
    var ids=from.records.map(function(r){return r.id;});
    to.records.forEach(function(r){if(ids.indexOf(r.id)<0)ids.push(r.id);});
    var records=ids.map(function(id) {
        var a=from.records.find(function(r){return r.id===id;});
        var b=to.records.find(function(r){return r.id===id;});
        if(a && b && a.edge!==b.edge)return b;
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
        var matchMembers=members.length > 0 ? members : widthMorphShapeMembers(a,from.records);
        var index=toShapes.findIndex(function(b,i) {
            if (used.indexOf(i) >= 0 || (b && b.cornerWrapArm === true) || b.edge !== a.edge)
                return false;
            var toMembers = widthMembers(b, to.records);
            if (matchMembers.length > 0 && toMembers.some(function(id){return matchMembers.indexOf(id)>=0;}))
                return true;
            return Boolean(a.ownerId && (b.ownerId === a.ownerId || toMembers.indexOf(a.ownerId) >= 0));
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

    var affectedAlignGids = [];
    candidatePool.forEach(function(p) {
        var g = explicitGroupId(p);
        if (g && affectedAlignGids.indexOf(g) < 0) affectedAlignGids.push(g);
    });
    var proposed = normalize(placements.map(function(p) {
        return updates[p.id] ? Object.assign({}, p, updates[p.id]) : p;
    }), "top");
    if (affectedAlignGids.length > 0 && width > 0 && height > 0)
        proposed = normalize(reconcileExplicitGroups(proposed, affectedAlignGids, width, height, options, fontScale), "top");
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
