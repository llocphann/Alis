.pragma library
// Pure policy shared by family routing, migration and behavioral tests.
function normalize(family) {
    return "abyss";
}
function next(family) {
    return "abyss";
}
var abyssPanels = [
    "abyssPerimeter", "abyssBackground", "abyssBar", "abyssDock",
    "abyssSidebarLeft", "abyssSidebarRight", "abyssPopup",
    "abyssNotificationPopup", "abyssNotificationCenter", "abyssOnScreenDisplay",
    "abyssClipboard", "abyssOverview", "abyssLock", "abyssPolkit",
    "abyssSessionScreen", "iiCheatsheet", "iiOnScreenKeyboard",
    "iiDashboard", "iiRegionSelector", "iiWallpaperSelector",
    "iiWallpaperLauncher", "iiCoverflowSelector", "iiShellUpdate", "iiRecordingOsd"
];
function mandatoryPanels(family) { return ["abyssPerimeter"]; }
function reconcileMandatory(family,enabled) {
    var result=Array.from(enabled || []);
    mandatoryPanels(family).forEach(function(id) {if(result.indexOf(id)<0)result.push(id);});
    return result;
}
// Seen-but-disabled optional panels remain disabled on subsequent visits. A family's
// first explicit visit enables its own defaults, without reviving shared panels
// the user disabled previously.
function ensure(family, base, enabled, known, visited) {
    family = normalize(family);
    var result = { enabled: enabled.slice(), known: known.slice(), visited: visited.slice() };
    var firstVisit = result.visited.indexOf(family) < 0;
    if (firstVisit) result.visited.push(family);
    for (var i = 0; i < base.length; ++i) {
        var id = base[i];
        var unseen = result.known.indexOf(id) < 0;
        var own = id.indexOf("abyss") === 0;
        if ((unseen || (firstVisit && own)) && result.enabled.indexOf(id) < 0)
            result.enabled.push(id);
        if (unseen) result.known.push(id);
    }
    result.enabled=reconcileMandatory(family,result.enabled);
    mandatoryPanels(family).forEach(function(id) {if(result.known.indexOf(id)<0)result.known.push(id);});
    return result;
}

// Historical style pages still accept IPC/search routes; their controls live once
// in the dedicated Abyss page. Common pages keep their stable numeric slots.
function settingsRoute(family, index, section) {
    var value = String(section || "");
    if (index === 11 || index === 16 || index === 22) return {pageIndex:23,section:""};
    if (index === 26 || index === 32) return {pageIndex:2,section:value || "surface"};
    if (index === 37 && value.toLowerCase().trim() === "ai") return {pageIndex:24,section:"ai"};
    var tabs={waves:2,spectrum:2,interaction:2,performance:2,modules:34,bar:34,dock:23,dashboard:23,sidebars:23,edgebars:41,corners:41,overview:29,popups:33};
    if (index === 2 && tabs[value.toLowerCase()])
        return {pageIndex:tabs[value.toLowerCase()],section:value};
    if ((index === 10 || index === 22 || index === 23) && ["modules", "bar modules"].includes(value.toLowerCase().trim()))
        return {pageIndex:34,section:"modules"};
    if ((index === 10 || index === 22 || index === 23) && value.toLowerCase() === "abyss")
        return {pageIndex:2,section:"surface"};
    if ((index === 10 || index === 22 || index === 23) && ["alt", "alttab", "alt-tab", "mru", "switcher"].some(function(k) { return value.toLowerCase().indexOf(k) >= 0; }))
        return {pageIndex:12,section:"windows"};
    if (index === 10)
        return {pageIndex:23,section:""};
    return {pageIndex:index,section:value};
}

// Public Material & Waffle -> Abyss cutover. Shared specialist panels remain
// available, while old Material and Waffle presentation IDs migrate to Abyss.
var materialPanelMap = {
    iiBar:"abyssBar",iiVerticalBar:"abyssBar",iiBackground:"abyssBackground",
    iiBackdrop:"abyssBackground",iiDock:"abyssDock",iiSidebarLeft:"abyssSidebarLeft",
    iiSidebarRight:"abyssSidebarRight",iiNotificationPopup:"abyssNotificationPopup",
    iiOnScreenDisplay:"abyssOnScreenDisplay",iiClipboard:"abyssClipboard",
    iiOverview:"abyssOverview",iiLock:"abyssLock",iiPolkit:"abyssPolkit",
    iiSessionScreen:"abyssSessionScreen",iiScreenCorners:"abyssNotificationCenter",
    iiMediaControls:"abyssPopup"
};
var materialSharedPanels = ["iiBootGreeting","iiCheatsheet",
    "iiOnScreenKeyboard","iiRegionSelector",
    "iiWallpaperSelector","iiWallpaperLauncher","iiCoverflowSelector","iiShellUpdate",
    "iiRecordingOsd","iiDashboard","iiClipboard","iiOverview"];
function isRetiredWafflePanel(id) {
    return typeof id === "string" && /^w[A-Z]/.test(id);
}
function migrateMaterial(options) {
    options = options || {};
    var result = {};
    var family = normalize(options.panelFamily);
    if (family !== options.panelFamily) result.panelFamily = family;
    if (options.waffles && typeof options.waffles === "object"
            && options.waffles.widgetsPanel && typeof options.waffles.widgetsPanel === "object"
            && options.waffles.widgetsPanel.weatherHideLocation === true
            && !(options.bar && options.bar.weather && Object.prototype.hasOwnProperty.call(options.bar.weather, "hideLocation"))) {
        result["bar.weather.hideLocation"] = true;
    }
    var styleVersion = Number(options.panelStyleVersion || 0);
    var hasArrayPanels = Array.isArray(options.enabledPanels);
    var rawEnabled = hasArrayPanels ? options.enabledPanels.slice() : [];
    var rawKnown = Array.from(options.knownPanels || []);
    var rawVisited = Array.from(options.visitedPanelFamilies || []);
    var hasWaffleResidue = options.panelFamily === "waffle"
        || rawEnabled.some(isRetiredWafflePanel)
        || rawKnown.some(isRetiredWafflePanel)
        || rawVisited.indexOf("waffle") >= 0;
    if (styleVersion >= 2 && !hasWaffleResidue) return result;
    if (styleVersion < 2) result.panelStyleVersion = 2;
    if (!hasArrayPanels) {
        if (hasWaffleResidue && rawVisited.indexOf("waffle") >= 0) {
            result.visitedPanelFamilies = Array.from(new Set(rawVisited.map(normalize)));
        }
        return result;
    }
    var enabled = rawEnabled;
    var known = rawKnown;
    var visited = rawVisited;
    var oldIds = Object.keys(materialPanelMap);
    var legacyMaterial = styleVersion < 1 && (options.panelFamily === "ii" || options.panelFamily === undefined
        || oldIds.some(function(id) { return enabled.indexOf(id) >= 0 || known.indexOf(id) >= 0; }));
    if (legacyMaterial) {
        if (!known.length) known = oldIds.concat(materialSharedPanels);
        var successors = Array.from(new Set(Object.values(materialPanelMap)));
        successors.forEach(function(id) {
            // Previously visited Abyss preferences win over dormant Material IDs.
            if (known.indexOf(id) >= 0) return;
            var sources = oldIds.filter(function(old) { return materialPanelMap[old] === id; });
            if (sources.some(function(old) { return enabled.indexOf(old) >= 0; }) && enabled.indexOf(id) < 0)
                enabled.push(id);
            known.push(id);
        });
        enabled = enabled.filter(function(id) { return !materialPanelMap[id] || materialSharedPanels.indexOf(id) >= 0; });
    }
    if (legacyMaterial || hasWaffleResidue) {
        enabled = enabled.filter(function(id) { return !isRetiredWafflePanel(id); });
        known = known.filter(function(id) { return !isRetiredWafflePanel(id); });
        if (known.indexOf("abyssPerimeter") < 0) {
            known.push("abyssPerimeter");
        }
        if (enabled.indexOf("abyssPerimeter") < 0) {
            enabled.push("abyssPerimeter");
        }
        visited = visited.map(function(id) { return normalize(id); });
        if (visited.indexOf("abyss") < 0) visited.push("abyss");
        // If migrating from Waffle without any previously enabled Abyss surfaces,
        // ensure core Abyss panels are enabled cleanly on cutover.
        var hasAnyAbyssSurface = enabled.some(function(id) { return id !== "abyssPerimeter" && id.indexOf("abyss") === 0; });
        if (options.panelFamily === "waffle" && !hasAnyAbyssSurface) {
            var ensured = ensure("abyss", abyssPanels, enabled, known, []);
            enabled = ensured.enabled;
            known = ensured.known;
            visited = ensured.visited;
        }
        result.enabledPanels = Array.from(new Set(enabled));
        result.knownPanels = Array.from(new Set(known));
        result.visitedPanelFamilies = Array.from(new Set(visited));
    }
    return result;
}

// Read the raw saved object, not adapter defaults. Explicit Panel opacity
// (including 0 and inheritance) wins; a card-only legacy choice is adopted once.
// Keep retired/unknown keys so optional packages and newer schemas survive.
function migrateContentOpacity(options) {
    var content = options?.abyss?.content || {};
    if (Number(content.opacityVersion || 0) >= 1) return {};
    var result = {"abyss.content.opacityVersion":1};
    if (!Object.prototype.hasOwnProperty.call(content, "opacity")) {
        var legacy = content.cardOpacity;
        result["abyss.content.opacity"] = typeof legacy === "number" && Number.isFinite(legacy)
            ? Math.max(0, Math.min(1, legacy)) : -1;
    }
    return result;
}

// Strip retired toggle identifiers ("musicRecognition") from persisted user
// quick-toggle layouts and reset persisted retired lowPower / reduceAnimations
// flags on startup load so system Power Profiles drive them automatically.
function migrateRetiredToggles(options, isStartupLoad) {
    options = options || {};
    var result = {};
    var androidToggles = options?.sidebar?.quickToggles?.android?.toggles;
    if (Array.isArray(androidToggles) && androidToggles.some(function(item) { return item && item.type === "musicRecognition"; })) {
        result["sidebar.quickToggles.android.toggles"] = androidToggles.filter(function(item) {
            return !item || item.type !== "musicRecognition";
        });
    }
    var perf = options?.performance;
    if (perf && typeof perf === "object") {
        var shouldResetRetiredPower = (isStartupLoad !== false) || perf.powerProfileManagedMigrated !== true;
        if (shouldResetRetiredPower) {
            if (perf.powerProfileManagedMigrated !== true)
                result["performance.powerProfileManagedMigrated"] = true;
            if (perf.lowPower === true)
                result["performance.lowPower"] = false;
            if (perf.reduceAnimations === true)
                result["performance.reduceAnimations"] = false;
        }
    }
    if (options?.abyss?.spectrum?.enabled === true)
        result["abyss.spectrum.enabled"] = false;
    if (options?.bar?.visualizer?.enable === true)
        result["bar.visualizer.enable"] = false;
    return result;
}

// Preserve legacy apps.fileExplorer values by backfilling apps.fileManager once
// when a pre-SET-F01 config had fileExplorer without fileManager.
function migrateDefaultApps(options) {
    options = options || {};
    var apps = options.apps;
    if (!apps || typeof apps !== "object") return {};
    var result = {};
    if (!Object.prototype.hasOwnProperty.call(apps, "fileManager")
            && typeof apps.fileExplorer === "string"
            && apps.fileExplorer.trim().length > 0) {
        result["apps.fileManager"] = apps.fileExplorer.trim();
    }
    return result;
}

function migrateNexusConfig(options) {
    var out = {};
    if (!options || typeof options !== "object")
        return out;
    var legacyKey = "ob" + "sidian";
    var legacyEnabledKey = legacyKey + "Enabled";

    if (options.abyss && typeof options.abyss === "object"
            && options.abyss.companionMind && typeof options.abyss.companionMind === "object"
            && Object.prototype.hasOwnProperty.call(options.abyss.companionMind, legacyEnabledKey)) {
        var curMindVal = options.abyss.companionMind.nexusEnabled;
        out["abyss.companionMind.nexusEnabled"] = (curMindVal !== undefined)
            ? (curMindVal === true)
            : (options.abyss.companionMind[legacyEnabledKey] === true);
        delete options.abyss.companionMind[legacyEnabledKey];
    }

    if (options.integrations && typeof options.integrations === "object") {
        if (options.integrations.hadalird && typeof options.integrations.hadalird === "object") {
            var legacyHadalird = options.integrations.hadalird;
            if (!options.integrations.alisIntergration || typeof options.integrations.alisIntergration !== "object")
                options.integrations.alisIntergration = {};
            var aiOpts = options.integrations.alisIntergration;
            if (!Object.prototype.hasOwnProperty.call(aiOpts, "nexus")) {
                var hadalirdNexus = legacyHadalird.nexus !== undefined
                    ? legacyHadalird.nexus
                    : legacyHadalird[legacyKey];
                if (hadalirdNexus !== undefined) {
                    aiOpts.nexus = (hadalirdNexus === true);
                    out["integrations.alisIntergration.nexus"] = aiOpts.nexus;
                }
            }
            var hwKeys = ["tlp", "thinkfan"];
            for (var h = 0; h < hwKeys.length; ++h) {
                var hk = hwKeys[h];
                if (!Object.prototype.hasOwnProperty.call(aiOpts, hk) && legacyHadalird[hk] !== undefined) {
                    aiOpts[hk] = (legacyHadalird[hk] === true);
                    out["integrations.alisIntergration." + hk] = aiOpts[hk];
                }
            }
            delete options.integrations.hadalird;
        }
        if (options.integrations.alisIntergration && typeof options.integrations.alisIntergration === "object"
                && Object.prototype.hasOwnProperty.call(options.integrations.alisIntergration, legacyKey)) {
            var curPluginVal = options.integrations.alisIntergration.nexus;
            out["integrations.alisIntergration.nexus"] = (curPluginVal !== undefined)
                ? (curPluginVal === true)
                : (options.integrations.alisIntergration[legacyKey] === true);
            delete options.integrations.alisIntergration[legacyKey];
        }
        if (Object.prototype.hasOwnProperty.call(options.integrations, legacyKey)) {
            var legacyInt = options.integrations[legacyKey];
            var curInt = (options.integrations.nexus && typeof options.integrations.nexus === "object")
                ? options.integrations.nexus : {};
            if (legacyInt && typeof legacyInt === "object") {
                var intKeys = ["autoTheme", "configPath", "applicationConfigPath", "applicationPath"];
                for (var i = 0; i < intKeys.length; ++i) {
                    var k = intKeys[i];
                    var curVal = curInt[k];
                    if (legacyInt[k] !== undefined && (curVal === undefined || curVal === "" || (k === "configPath" && curVal === "." + legacyKey) || (k === "applicationPath" && curVal === legacyKey))) {
                        var val = legacyInt[k];
                        if (k === "applicationPath" && val === legacyKey)
                            val = "nexus";
                        if (k === "configPath" && val === "." + legacyKey)
                            val = ".nexus";
                        out["integrations.nexus." + k] = val;
                    }
                }
            }
            if (out["integrations.nexus.autoTheme"] === undefined && curInt.autoTheme !== undefined)
                out["integrations.nexus.autoTheme"] = curInt.autoTheme === true;
            delete options.integrations[legacyKey];
        } else if (options.integrations.nexus && typeof options.integrations.nexus === "object") {
            if (options.integrations.nexus.configPath === "." + legacyKey)
                out["integrations.nexus.configPath"] = ".nexus";
            if (options.integrations.nexus.applicationPath === legacyKey)
                out["integrations.nexus.applicationPath"] = "nexus";
        }
    }

    if (options.todo && typeof options.todo === "object") {
        if (options.todo.backend === legacyKey)
            out["todo.backend"] = "nexus";
        if (Object.prototype.hasOwnProperty.call(options.todo, legacyKey)) {
            var legacyTodo = options.todo[legacyKey];
            var curTodo = (options.todo.nexus && typeof options.todo.nexus === "object")
                ? options.todo.nexus : {};
            if (legacyTodo && typeof legacyTodo === "object") {
                var todoKeys = ["vaultPath", "sourceMode", "notePath", "scope", "preferTasksPlugin", "allowBasicOfflineMutation"];
                for (var j = 0; j < todoKeys.length; ++j) {
                    var tk = todoKeys[j];
                    if (legacyTodo[tk] !== undefined && (curTodo[tk] === undefined || curTodo[tk] === ""))
                        out["todo.nexus." + tk] = legacyTodo[tk];
                }
                if (legacyTodo.dailyNote && typeof legacyTodo.dailyNote === "object") {
                    var curDaily = (curTodo.dailyNote && typeof curTodo.dailyNote === "object")
                        ? curTodo.dailyNote : {};
                    var dailyKeys = ["folder", "format", "plannerHeading", "plannerHeadingLevel", "defaultDurationMinutes"];
                    for (var d = 0; d < dailyKeys.length; ++d) {
                        var dk = dailyKeys[d];
                        if (legacyTodo.dailyNote[dk] !== undefined && (curDaily[dk] === undefined || curDaily[dk] === ""))
                            out["todo.nexus.dailyNote." + dk] = legacyTodo.dailyNote[dk];
                    }
                }
            }
            if (out["todo.nexus.vaultPath"] === undefined && curTodo.vaultPath !== undefined)
                out["todo.nexus.vaultPath"] = curTodo.vaultPath;
            delete options.todo[legacyKey];
        }
    }

    return out;
}

// Upgrade desktop widget surface backgroundOpacity from legacy compressed v1
// (0.72 + v * 0.24) to true linear v2 (0.0..1.0) without darkening existing
// user cards. Preserves 0 (bare/transparent) and explicit > 0.30 values.
function migrateWidgetSurfaceOpacity(options) {
    options = options || {};
    var widgets = options?.background?.widgets;
    if (!widgets || typeof widgets !== "object")
        return {};
    if (Number(widgets.surfaceSchemaVersion || 0) >= 2)
        return {};

    var result = { "background.widgets.surfaceSchemaVersion": 2 };
    var skipKeys = {
        style: true, dynamicOpacity: true, adaptColorsToWallpaperPosition: true,
        powerSaving: true, screenList: true, outputOverrides: true,
        layerOrder: true, editGrid: true, custom: true, surfaceSchemaVersion: true
    };
    var keys = Object.keys(widgets);
    for (var i = 0; i < keys.length; ++i) {
        var key = keys[i];
        if (skipKeys[key])
            continue;
        var entry = widgets[key];
        if (!entry || typeof entry !== "object")
            continue;
        var raw = entry.backgroundOpacity;
        if (typeof raw === "number" && Number.isFinite(raw) && raw > 0 && raw <= 0.30) {
            result["background.widgets." + key + ".backgroundOpacity"] =
                Math.round((0.72 + raw * 0.24) * 100) / 100;
        }
    }
    var custom = widgets.custom;
    if (custom && typeof custom === "object") {
        var ckeys = Object.keys(custom);
        for (var j = 0; j < ckeys.length; ++j) {
            var cid = ckeys[j];
            var centry = custom[cid];
            if (!centry || typeof centry !== "object")
                continue;
            var craw = centry.backgroundOpacity;
            if (typeof craw === "number" && Number.isFinite(craw) && craw > 0 && craw <= 0.30) {
                result["background.widgets.custom." + cid + ".backgroundOpacity"] =
                    Math.round((0.72 + craw * 0.24) * 100) / 100;
            }
        }
    }
    var overrides = widgets.outputOverrides;
    if (Array.isArray(overrides) && overrides.length > 0) {
        var overridesChanged = false;
        var clonedOverrides = JSON.parse(JSON.stringify(overrides));
        for (var oi = 0; oi < clonedOverrides.length; ++oi) {
            var rec = clonedOverrides[oi];
            if (!rec || typeof rec !== "object" || !rec.widgets || typeof rec.widgets !== "object")
                continue;
            var wkeys = Object.keys(rec.widgets);
            for (var wk = 0; wk < wkeys.length; ++wk) {
                var wobj = rec.widgets[wkeys[wk]];
                if (!wobj || typeof wobj !== "object")
                    continue;
                var oraw = wobj.backgroundOpacity;
                if (typeof oraw === "number" && Number.isFinite(oraw) && oraw > 0 && oraw <= 0.30) {
                    wobj.backgroundOpacity = Math.round((0.72 + oraw * 0.24) * 100) / 100;
                    overridesChanged = true;
                }
            }
        }
        if (overridesChanged)
            result["background.widgets.outputOverrides"] = clonedOverrides;
    }
    return result;
}

// Upgrade pre-patch configs when Clipboard & On-Screen Keyboard quick-tool
// toggles become always-enabled defaults (removed from Settings → Tools).
// Versioned and idempotent so explicit post-migration choices (e.g. toggling
// Keep OSK on top from the OSK rail) are preserved across restarts.
// Accepts optional overrideEnabledPanels from an immediately preceding
// migrateMaterial() patch so legacy ii/waffle cutovers compose cleanly without
// skipping new defaults or resurrecting stripped Waffle panels.
function migrateAlwaysEnabledQuickTools(options, overrideEnabledPanels) {
    options = options || {};
    var osk = options.osk;
    if (osk && typeof osk === "object" && Number(osk.defaultsMigratedVersion || 0) >= 1)
        return {};

    var result = {
        "osk.defaultsMigratedVersion": 1,
        "osk.pinnedOnStartup": true,
        "osk.keepOnTop": true,
        "modules.clipboard": true,
        "modules.onScreenKeyboard": true
    };
    var enabled = Array.isArray(overrideEnabledPanels) ? overrideEnabledPanels : options.enabledPanels;
    if (Array.isArray(enabled) && enabled.indexOf("abyssPerimeter") >= 0) {
        var nextEnabled = enabled.slice();
        var changed = false;
        if (nextEnabled.indexOf("abyssClipboard") < 0) {
            nextEnabled.push("abyssClipboard");
            changed = true;
        }
        if (nextEnabled.indexOf("iiOnScreenKeyboard") < 0) {
            nextEnabled.push("iiOnScreenKeyboard");
            changed = true;
        }
        if (changed)
            result.enabledPanels = nextEnabled;
    }
    return result;
}

// Strip retired Dashboard widget IDs ("agenda", unified into To-Do & Events)
// from persisted built-in canvas and custom tab layouts while preserving all
// other widget geometries, visibility flags, and unrelated fields.
function migrateRetiredDashboardWidgets(options) {
    options = options || {};
    var result = {};
    var retired = { agenda: true };
    var widgets = options?.dashboard?.canvas?.widgets;
    if (Array.isArray(widgets) && widgets.some(function(w) { return w && retired[String(w.id || "")]; })) {
        result["dashboard.canvas.widgets"] = widgets.filter(function(w) {
            return !w || !retired[String(w.id || "")];
        });
    }
    var customLayouts = options?.dashboard?.customTabLayouts;
    if (Array.isArray(customLayouts) && customLayouts.some(function(tab) {
        return tab && Array.isArray(tab.widgets)
            && tab.widgets.some(function(w) { return w && retired[String(w.id || "")]; });
    })) {
        result["dashboard.customTabLayouts"] = customLayouts.map(function(tab) {
            if (!tab || typeof tab !== "object" || !Array.isArray(tab.widgets))
                return tab;
            var filtered = tab.widgets.filter(function(w) {
                return !w || !retired[String(w.id || "")];
            });
            return Object.assign({}, tab, { widgets: filtered });
        });
    }
    return result;
}
