// An invalid sample is neutral. Anti-flashbang can dim, never amplify.
function bounded(value, fallback, low, high) {
    var number = Number(value);
    return Number.isFinite(number) ? Math.max(low, Math.min(high, number)) : fallback;
}
function multiplier(lightness, settings) {
    var sample = Number(lightness);
    if (!Number.isFinite(sample) || sample < 0 || sample > 100) return 1;
    settings = settings || {};
    var threshold = bounded(settings.threshold, .30, 0, .95);
    var strength = bounded(settings.strength, .90, 0, 1);
    var floor = bounded(settings.minMultiplier, .12, .05, 1);
    var exposure = Math.max(0, Math.min(1, (sample / 100 - threshold) / (1 - threshold)));
    var response = exposure * exposure * (3 - 2 * exposure);
    return Math.max(floor, Math.min(1, 1 - strength * (1 - floor) * response));
}

// Recover underlying screen lightness (0..100) when a black compositor veil
// of opacity `veilAlpha` is active over the captured output.
function compensateVeilLightness(capturedLightness, veilAlpha) {
    var sample = Number(capturedLightness);
    if (!Number.isFinite(sample) || sample < 0 || sample > 100) return Number.NaN;
    var alpha = bounded(veilAlpha, 0, 0, 0.88);
    var transmittance = Math.max(0.12, 1 - alpha);
    return Math.max(0, Math.min(100, sample / transmittance));
}

// Compute the exact black overlay veil opacity needed so total optical output
// `hardwareMultiplier * (1 - veilOpacity)` matches `targetMultiplier` during
// fast flash onset and smoothly hands off to 0 as hardware backlight settles.
function veilOpacityForTarget(targetMultiplier, hardwareMultiplier, maxVeil) {
    var target = bounded(targetMultiplier, 1, 0.05, 1);
    var hw = bounded(hardwareMultiplier, 1, 0.05, 1);
    var cap = bounded(maxVeil, 0.85, 0, 0.88);
    if (target >= hw - 0.004) return 0;
    var neededTransmittance = Math.max(1 - cap, Math.min(1, target / hw));
    return Math.max(0, Math.min(cap, 1 - neededTransmittance));
}

// Compute the REAL achieved hardware dimming ratio after integer raw quantization
// and min-raw=1 clamping. When night-time base brightness is already low (e.g. 5%),
// hardware hits raw=1 early and the veil automatically retains the remaining drop.
function actualHardwareMultiplier(rawWritten, rawMax, baseBrightness) {
    var rw = Number(rawWritten);
    var rm = Number(rawMax);
    var base = Number(baseBrightness);
    if (!Number.isFinite(rw) || !Number.isFinite(rm) || rm <= 0 || !Number.isFinite(base) || base <= 0.001)
        return 1.0;
    var achievedFraction = Math.max(0, Math.min(1, rw / rm));
    return bounded(achievedFraction / base, 1.0, 0.05, 1.0);
}

// Conservative veil-only micro-shield for unseen high-risk transitions (new window,
// unseen non-empty workspace, or unseen tab in a bright-capable app). Takes the
// blinding edge off on frame 0 without touching hardware until pixels confirm.
function speculativeShieldMultiplier(settings) {
    settings = settings || {};
    var strength = bounded(settings.strength, .90, 0, 1);
    if (strength <= 0.01) return 1.0;
    var floor = bounded(settings.minMultiplier, .12, .05, 1);
    return Math.max(floor, Math.min(1.0, 1.0 - 0.55 * strength));
}

// Query the veil opacity committed on screen at `targetMs` from a small
// chronologically ordered ring buffer `[{ t, alpha }]`. Prevents timer
// starvation during continuous hardware handoff ramps.
function lookupVeilAlphaAt(history, targetMs, fallbackAlpha) {
    var fb = bounded(fallbackAlpha, 0, 0, 0.88);
    if (!Array.isArray(history) || history.length === 0)
        return fb;
    var t = Number(targetMs);
    if (!Number.isFinite(t))
        return fb;
    if (t < history[0].t)
        return fb;
    var chosen = history[0].alpha;
    for (var i = 0; i < history.length; ++i) {
        if (history[i].t <= t)
            chosen = history[i].alpha;
        else
            break;
    }
    return bounded(chosen, fb, 0, 0.88);
}

function normalizeTitleKey(appId, title) {
    var a = String(appId || "").trim().toLowerCase();
    var t = String(title || "").trim().toLowerCase();
    if (!a || !t) return "";
    return a + "::" + t.slice(0, 120);
}

// Privacy-preserving 64-bit FNV-1a hex digest of normalized `appId::title`
// so persisted luminance memory NEVER writes plaintext window titles/URLs to disk.
function hashTitleKey(appId, title) {
    var key = normalizeTitleKey(appId, title);
    if (!key) return "";
    var h1 = 0x811c9dc5 >>> 0;
    var h2 = 0x9e3779b9 >>> 0;
    for (var i = 0; i < key.length; ++i) {
        var c = key.charCodeAt(i);
        h1 ^= c;
        h1 = Math.imul(h1, 0x01000193) >>> 0;
        h2 ^= (c + ((i & 0xff) * 31));
        h2 = Math.imul(h2, 0x85ebca6b) >>> 0;
    }
    var s1 = ("00000000" + h1.toString(16)).slice(-8);
    var s2 = ("00000000" + h2.toString(16)).slice(-8);
    return s1 + s2;
}

// Bounded session + persistable memory of measured screen lightness keyed by exact
// window ID, browser/document (appId + title / hashed title), workspace ID, and
// per-app EMA + peak. Enables 0ms pre-emptive dimming BEFORE bright renders.
function createLuminanceMemory(maxEntries) {
    var limit = Math.max(16, Math.min(512, Math.floor(Number(maxEntries) || 128)));
    var byWindowId = {};
    var byTitleKey = {};
    var byHashedTitle = {};
    var byWorkspaceId = {};
    var byAppId = {};
    var byAppPeak = {};
    var winOrder = [];
    var titleOrder = [];
    var hashOrder = [];
    var wsOrder = [];
    var appOrder = [];

    function touch(map, order, key, val) {
        if (!key) return;
        var idx = order.indexOf(key);
        if (idx >= 0) order.splice(idx, 1);
        order.push(key);
        map[key] = val;
        while (order.length > limit) {
            var evict = order.shift();
            delete map[evict];
        }
    }

    function finiteOrNaN(v) {
        var n = Number(v);
        return (Number.isFinite(n) && n >= 0 && n <= 100) ? n : Number.NaN;
    }

    return {
        record: function(windowId, appId, title, workspaceId, lightness) {
            var luma = finiteOrNaN(lightness);
            if (!Number.isFinite(luma)) return false;
            var wid = (windowId !== undefined && windowId !== null && String(windowId).length > 0)
                ? String(windowId) : "";
            var aid = String(appId || "").trim().toLowerCase();
            var tkey = normalizeTitleKey(aid, title);
            var hkey = hashTitleKey(aid, title);
            var wsid = (workspaceId !== undefined && workspaceId !== null && String(workspaceId).length > 0)
                ? String(workspaceId) : "";
            var persistentChanged = false;
            if (wid) touch(byWindowId, winOrder, wid, luma);
            if (tkey) touch(byTitleKey, titleOrder, tkey, luma);
            if (hkey) {
                var prevHash = byHashedTitle[hkey];
                if (!Number.isFinite(prevHash) || Math.abs(luma - prevHash) >= 1.5)
                    persistentChanged = true;
                touch(byHashedTitle, hashOrder, hkey, luma);
            }
            if (wsid) touch(byWorkspaceId, wsOrder, wsid, luma);
            if (aid) {
                var prev = byAppId[aid];
                var next = Number.isFinite(prev) ? (prev * 0.65 + luma * 0.35) : luma;
                if (!Number.isFinite(prev) || Math.abs(next - prev) >= 1.5)
                    persistentChanged = true;
                touch(byAppId, appOrder, aid, next);
                var prevPeak = byAppPeak[aid];
                var nextPeak = Number.isFinite(prevPeak)
                    ? Math.max(luma, prevPeak * 0.92 + luma * 0.08)
                    : luma;
                if (!Number.isFinite(prevPeak) || Math.abs(nextPeak - prevPeak) >= 1.5)
                    persistentChanged = true;
                byAppPeak[aid] = nextPeak;
            }
            return persistentChanged;
        },
        lookupWindow: function(windowId, appId, title) {
            var aid = String(appId || "").trim().toLowerCase();
            var tkey = normalizeTitleKey(aid, title);
            if (tkey && Number.isFinite(byTitleKey[tkey])) return byTitleKey[tkey];
            var hkey = hashTitleKey(aid, title);
            if (hkey && Number.isFinite(byHashedTitle[hkey])) return byHashedTitle[hkey];
            var wid = (windowId !== undefined && windowId !== null && String(windowId).length > 0)
                ? String(windowId) : "";
            if (wid && Number.isFinite(byWindowId[wid])) return byWindowId[wid];
            if (aid && Number.isFinite(byAppId[aid])) return byAppId[aid];
            return Number.NaN;
        },
        // When a window's title just changed (e.g. switching browser tabs or navigating
        // to a new page), NEVER fall back to stale byWindowId from the previous tab.
        lookupForTitleChange: function(appId, title) {
            var aid = String(appId || "").trim().toLowerCase();
            var tkey = normalizeTitleKey(aid, title);
            if (tkey && Number.isFinite(byTitleKey[tkey])) return byTitleKey[tkey];
            var hkey = hashTitleKey(aid, title);
            if (hkey && Number.isFinite(byHashedTitle[hkey])) return byHashedTitle[hkey];
            return Number.NaN;
        },
        isAppBrightCapable: function(appId, threshold) {
            var aid = String(appId || "").trim().toLowerCase();
            if (!aid) return false;
            var threshPct = bounded(threshold, 0.30, 0, 0.95) * 100;
            var peak = byAppPeak[aid];
            var ema = byAppId[aid];
            return (Number.isFinite(peak) && peak > threshPct + 5)
                || (Number.isFinite(ema) && ema > threshPct + 5);
        },
        lookupWorkspace: function(workspaceId, activeWindow) {
            if (activeWindow) {
                var winHit = this.lookupWindow(activeWindow.id, activeWindow.app_id, activeWindow.title);
                if (Number.isFinite(winHit)) return winHit;
            }
            var wsid = (workspaceId !== undefined && workspaceId !== null && String(workspaceId).length > 0)
                ? String(workspaceId) : "";
            if (wsid && Number.isFinite(byWorkspaceId[wsid])) return byWorkspaceId[wsid];
            return Number.NaN;
        },
        pruneWindow: function(windowId) {
            var wid = (windowId !== undefined && windowId !== null && String(windowId).length > 0)
                ? String(windowId) : "";
            if (!wid) return;
            delete byWindowId[wid];
            var idx = winOrder.indexOf(wid);
            if (idx >= 0) winOrder.splice(idx, 1);
        },
        exportPersistent: function() {
            var apps = {};
            var appSlice = appOrder.slice(-64);
            for (var i = 0; i < appSlice.length; ++i) {
                var aid = appSlice[i];
                var ema = finiteOrNaN(byAppId[aid]);
                if (!Number.isFinite(ema)) continue;
                var pk = finiteOrNaN(byAppPeak[aid]);
                apps[aid] = {
                    ema: Math.round(ema * 10) / 10,
                    peak: Math.round((Number.isFinite(pk) ? pk : ema) * 10) / 10
                };
            }
            var hashedTitles = {};
            var hashSlice = hashOrder.slice(-limit);
            for (var j = 0; j < hashSlice.length; ++j) {
                var hk = hashSlice[j];
                var lv = finiteOrNaN(byHashedTitle[hk]);
                if (!Number.isFinite(lv)) continue;
                hashedTitles[hk] = Math.round(lv * 10) / 10;
            }
            return { version: 1, apps: apps, hashedTitles: hashedTitles };
        },
        importPersistent: function(data) {
            if (!data || typeof data !== "object") return;
            if (data.apps && typeof data.apps === "object") {
                var appKeys = Object.keys(data.apps);
                for (var i = 0; i < appKeys.length; ++i) {
                    var aid = String(appKeys[i] || "").trim().toLowerCase();
                    var entry = data.apps[appKeys[i]];
                    if (!aid || !entry || typeof entry !== "object") continue;
                    var ema = finiteOrNaN(entry.ema);
                    if (!Number.isFinite(ema)) continue;
                    var pk = finiteOrNaN(entry.peak);
                    touch(byAppId, appOrder, aid, ema);
                    byAppPeak[aid] = Number.isFinite(pk) ? Math.max(ema, pk) : ema;
                }
            }
            if (data.hashedTitles && typeof data.hashedTitles === "object") {
                var hKeys = Object.keys(data.hashedTitles);
                for (var j = 0; j < hKeys.length; ++j) {
                    var hk = String(hKeys[j] || "").trim();
                    if (!/^[0-9a-f]{16}$/.test(hk)) continue;
                    var lv = finiteOrNaN(data.hashedTitles[hKeys[j]]);
                    if (!Number.isFinite(lv)) continue;
                    touch(byHashedTitle, hashOrder, hk, lv);
                }
            }
        },
        clear: function() {
            byWindowId = {}; byTitleKey = {}; byHashedTitle = {}; byWorkspaceId = {};
            byAppId = {}; byAppPeak = {};
            winOrder = []; titleOrder = []; hashOrder = []; wsOrder = []; appOrder = [];
        }
    };
}
