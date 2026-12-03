// Content-aware 2D Smart Fit layout engine for Dashboard modules.
//
// Each Dashboard module has distinct natural horizontal and vertical needs:
// - Compact glance cards (clock, welcome, agenda, github) need modest width and
//   short/bounded height, and should never be inflated merely to fill space.
// - Fixed-height cards (system with Fan Control, media with 10-band Equalizer)
//   must preserve their unclipped content height without growing dead margins.
// - Aspect-coupled visuals (calendar, github heatmap, orbital weather) pair
//   their preferred height to their allocated column width.
// - Elastic scrollable surfaces (notes, todo, notifications) gracefully absorb
//   spare width and height so multi-column dashboards align flush at the bottom.

var _canonicalOrder = [
    "welcome", "clock", "system", "github", "notifications",
    "todo", "media", "weather", "calendar", "agenda", "notes"
];

function _clamp(value, low, high) {
    var n = Number(value);
    if (!Number.isFinite(n)) return low;
    return Math.max(low, Math.min(high, n));
}

function _buildProfiles(options) {
    var opts = options || {};
    var fs = _clamp(opts.fontSizeScale !== undefined ? opts.fontSizeScale : 1.0, 0.85, 1.25);
    var sc = function(v) { return Math.round(v * fs); };
    var hasSubtitle = opts.hasWelcomeSubtitle === true
        || (Number(opts.welcomeSubtitleWidth) > 0);
    var comfort = opts.comfortSizes || {};
    var mediaPlayerH = Math.round(
        Number(opts.mediaControlsHeight) > 0 ? Number(opts.mediaControlsHeight) : (150 * fs)
    );
    var mediaEqExtra = Math.max(0, Math.min(60, Math.ceil(Number(opts.mediaEqExtraHeight) || 0)));

    function withComfort(id, spec) {
        var c = comfort[id];
        if (c) {
            if (Number(c.width) > spec.minW) spec.minW = Math.ceil(Number(c.width));
            if (Number(c.height) > spec.minH) spec.minH = Math.ceil(Number(c.height));
        }
        if (spec.prefW < spec.minW) spec.prefW = spec.minW;
        if (spec.maxW < spec.prefW) spec.maxW = spec.prefW;
        if (spec.prefH < spec.minH) spec.prefH = spec.minH;
        if (spec.maxH < spec.prefH) spec.maxH = spec.prefH;
        return spec;
    }

    // DashWelcome: 72px avatar + pad/margins + greeting (+ optional wrapped subtitle).
    // Honor measured greeting pixel width when provided so usernames never elide.
    var measuredGreetingW = Number(opts.welcomeGreetingWidth) > 0
        ? Math.ceil(Number(opts.welcomeGreetingWidth)) + 28
        : sc(278);
    var welcomeMinW = Math.max(sc(220), Math.min(sc(345), measuredGreetingW));
    var welcomePrefW = Math.max(welcomeMinW + 6, Math.min(sc(355), welcomeMinW + 10));
    var welcomeMaxW = Math.max(welcomePrefW + 16, sc(308));
    var welcomeBaseH = Math.round(118 + 30 * fs);
    var welcomeMinH = welcomeBaseH + (hasSubtitle ? Math.round(24 * fs) : 0);

    // DashSystem: header + 3 MetricTiles + 3 StatusChips + FanControl bar.
    // 3 side-by-side MetricTiles with 3-digit "100%" readings need ~336px at fs=1.0
    // (308px at fs=0.85, 396px at fs=1.25) so "CPU"/"RAM"/"GPU" never elide.
    var systemMinW = Math.round(118 + 224 * fs);
    var systemPrefW = Math.max(systemMinW + 10, sc(352));
    var systemMinH = Math.round(212 + 32 * fs);

    // DashClock: stays ultra-compact for standard 24h "hh:mm", but automatically widens
    // when configured with 12-hour AM/PM, seconds ("hh:mm:ss AP"), or long dates so
    // huge split-digit blocks never clip at DashCard edges.
    var measuredClockW = Math.max(
        Number(opts.clockTimeWidth) > 0 ? Math.ceil(Number(opts.clockTimeWidth)) + 28 : 0,
        Number(opts.clockDateWidth) > 0 ? Math.ceil(Number(opts.clockDateWidth)) + 28 : 0
    );
    var clockMinW = Math.max(sc(185), Math.min(sc(345), measuredClockW));
    var clockPrefW = Math.max(sc(215), clockMinW + 12);
    var clockMaxW = Math.max(sc(275), clockPrefW + 28);

    // DashNotifications: DashCard pad(24) + 2 icon GroupButtons (2*(22*fs+46)) + spacing(8)
    // + middle "0 notifications" pill (~116*fs) so text never overflows outside its pill.
    var notifMinW = Math.round(124 + 162 * fs);
    var notifPrefW = Math.max(notifMinW + 34, sc(330));

    // DashGithub: heatmap scales smoothly down to ~235px on cramped canvases,
    // while prefW honors configured username subtitle width so normal canvases never elide.
    var measuredGhSubW = Number(opts.githubSubtitleWidth) > 0
        ? Math.ceil(Number(opts.githubSubtitleWidth)) + 28
        : sc(268);
    var githubMinW = sc(235);
    var githubPrefW = Math.max(Math.min(sc(330), measuredGhSubW) + 12, sc(292));
    var githubMaxH = Math.max(sc(224), Math.round(74 + 48 * fs + 98 + 8));

    // DashMedia: PlayerControl + spacing(6) + 184px compact EqualizerPanel (with status banner) + pad(24).
    // Exact full height is mediaPlayerH + 214; anchoring minH at +214 makes Smart Fit 100% deterministic
    // across async EqualizerService boot and hidden->visible fitAll transitions without clipping EQ presets.
    var mediaMinH = Math.max(185, mediaPlayerH + 214 + Math.min(22, mediaEqExtra));
    var mediaPrefH = Math.max(mediaMinH, mediaPlayerH + 216);
    var mediaMaxH = Math.max(mediaPrefH + 20, mediaPlayerH + 240);

    return {
        welcome: withComfort("welcome", {
            minW: welcomeMinW, prefW: welcomePrefW, maxW: welcomeMaxW,
            minH: welcomeMinH, prefH: welcomeMinH + 10, maxH: welcomeMinH + 24,
            wGrow: 0.40, hGrow: 0.15, scrollableH: false, pairable: true, topBias: 1, colHint: 0.0
        }),
        clock: withComfort("clock", {
            minW: clockMinW, prefW: clockPrefW, maxW: clockMaxW,
            minH: sc(108), prefH: sc(116), maxH: sc(132),
            wGrow: 0.25, hGrow: 0.10, scrollableH: false, pairable: true, topBias: 1, colHint: 0.1
        }),
        agenda: withComfort("agenda", {
            minW: sc(220), prefW: sc(260), maxW: sc(340),
            minH: sc(126), prefH: sc(160), maxH: sc(232),
            wGrow: 1.00, hGrow: 1.40, scrollableH: false, pairable: true, topBias: 3, colHint: 1.0
        }),
        github: withComfort("github", {
            minW: githubMinW, prefW: githubPrefW, maxW: Math.max(githubPrefW + 48, sc(355)),
            minH: sc(172), prefH: Math.max(sc(196), Math.round(74 + 48 * fs + 74)), maxH: githubMaxH,
            wGrow: 0.85, hGrow: 0.55, scrollableH: false, pairable: true, topBias: 3, colHint: 0.7
        }),
        calendar: withComfort("calendar", {
            minW: sc(245), prefW: sc(288), maxW: sc(342),
            minH: sc(246), prefH: sc(286), maxH: sc(332),
            wGrow: 1.15, hGrow: 1.50, scrollableH: false, pairable: false, topBias: 2, colHint: 0.3
        }),
        system: withComfort("system", {
            minW: systemMinW, prefW: systemPrefW, maxW: Math.max(systemPrefW + 44, sc(400)),
            minH: systemMinH, prefH: systemMinH + 12, maxH: systemMinH + 28,
            wGrow: 1.40, hGrow: 0.25, scrollableH: false, pairable: false, topBias: 2, colHint: 0.5
        }),
        todo: withComfort("todo", {
            minW: sc(270), prefW: sc(300), maxW: sc(400),
            minH: sc(215), prefH: sc(295), maxH: sc(435),
            wGrow: 2.00, hGrow: 4.50, scrollableH: true, pairable: false, topBias: 4, colHint: 1.1
        }),
        weather: withComfort("weather", {
            minW: sc(278), prefW: sc(320), maxW: sc(400),
            minH: sc(246), prefH: sc(282), maxH: sc(368),
            wGrow: 1.90, hGrow: 2.20, scrollableH: false, pairable: false, topBias: 2, colHint: 1.5
        }),
        notifications: withComfort("notifications", {
            minW: notifMinW, prefW: notifPrefW, maxW: Math.max(notifPrefW + 85, sc(430)),
            minH: sc(218), prefH: sc(278), maxH: sc(420),
            wGrow: 2.80, hGrow: 4.50, scrollableH: true, pairable: false, topBias: 1, colHint: 1.2
        }),
        media: withComfort("media", {
            minW: sc(322), prefW: sc(356), maxW: sc(435),
            minH: mediaMinH, prefH: mediaPrefH, maxH: mediaMaxH,
            wGrow: 2.30, hGrow: 0.30, scrollableH: false, pairable: false, topBias: 2, colHint: 2.0
        }),
        notes: withComfort("notes", {
            minW: sc(268), prefW: sc(348), maxW: sc(480),
            minH: sc(220), prefH: sc(320), maxH: sc(465),
            wGrow: 4.00, hGrow: 5.00, scrollableH: true, pairable: false, topBias: 5, colHint: 1.3
        })
    };
}

function _welcomeWrappedHeight(p, w, opts) {
    var fs = _clamp(opts && opts.fontSizeScale !== undefined ? opts.fontSizeScale : 1.0, 0.85, 1.25);
    var subW = Number(opts && opts.welcomeSubtitleWidth) || 0;
    if (subW <= 0) return { minH: p.minH, prefH: p.prefH, maxH: p.maxH };
    var innerW = Math.max(120, w - 26);
    var lines = Math.max(1, Math.min(4, Math.ceil((subW * 1.06) / innerW)));
    var baseH = Math.round(118 + 30 * fs);
    var neededMinH = baseH + Math.ceil(lines * 21 * fs + 8);
    var minH = Math.max(p.minH, neededMinH);
    return {
        minH: minH,
        prefH: minH + 10,
        maxH: minH + 22
    };
}

function _idealHeightForWidth(id, p, w, opts) {
    if (id === "welcome") {
        return _welcomeWrappedHeight(p, w, opts).prefH;
    }
    if (id === "calendar") {
        // DashCard pad (24) + margins (16) + 6 inter-cell spacings (36) = 76px horizontal overhead.
        // CalendarWidget passes responsiveAvailableHeight = cardH - 32 into NexusMonthCalendar
        // (fixedHeight = 78) -> cellFromH = (cardH - 110) / 6.
        var cell = Math.max(24, Math.min(44, (w - 76) / 7));
        return Math.max(p.minH, Math.min(p.maxH, Math.round(110 + 6 * cell)));
    }
    if (id === "github") {
        // 26-week × 7-day heatmap where cell pitch = min(14, (w - 36) / 26).
        // Header + total number + subtitle text overhead scales with fontSizeScale.
        var fsGh = _clamp(opts && opts.fontSizeScale !== undefined ? opts.fontSizeScale : 1.0, 0.85, 1.25);
        var pitch = Math.max(6, Math.min(14, (w - 36) / 26));
        return Math.max(p.minH, Math.min(p.maxH, Math.round(74 + 48 * fsGh + 7 * pitch)));
    }
    if (id === "weather") {
        return Math.max(p.minH, Math.min(p.maxH, Math.round(w * 0.86)));
    }
    return p.prefH;
}

function _fitToBudget(values, floors, budget) {
    var count = values.length;
    var floorSum = 0;
    var sum = 0;
    for (var i = 0; i < count; ++i) {
        floorSum += floors[i];
        sum += values[i];
    }
    if (floorSum > budget + 0.001) return null;
    var out = values.slice();
    if (sum <= budget + 0.001) return out;
    var excessSum = sum - floorSum;
    var targetExcess = Math.max(0, budget - floorSum);
    var ratio = excessSum > 0 ? (targetExcess / excessSum) : 0;
    for (var j = 0; j < count; ++j) {
        out[j] = floors[j] + Math.max(0, out[j] - floors[j]) * ratio;
    }
    return out;
}

function computeLayout(targetIds, canvasWidth, canvasHeight, gapPx, options) {
    var rawIds = Array.from(targetIds || [])
        .map(function(id) { return String(id || ""); })
        .filter(function(id) { return id.length > 0; });
    if (rawIds.length === 0) return [];

    // Deduplicate & canonicalize order so layout is 100% deterministic and idempotent.
    var seen = {};
    var ids = [];
    for (var ri = 0; ri < rawIds.length; ++ri) {
        var rid = rawIds[ri];
        if (!seen[rid]) {
            seen[rid] = true;
            ids.push(rid);
        }
    }
    ids.sort(function(a, b) {
        var ia = _canonicalOrder.indexOf(a);
        var ib = _canonicalOrder.indexOf(b);
        if (ia >= 0 && ib >= 0) return ia - ib;
        if (ia >= 0) return -1;
        if (ib >= 0) return 1;
        return a < b ? -1 : (a > b ? 1 : 0);
    });

    var n = ids.length;
    var cw = Number(canvasWidth);
    var ch = Number(canvasHeight);
    if (!Number.isFinite(cw) || !Number.isFinite(ch) || cw < 40 || ch < 40) return null;

    var gap = Math.max(0, Number.isFinite(Number(gapPx)) ? Number(gapPx) : 8);
    var opts = options || {};
    var fs = _clamp(opts.fontSizeScale !== undefined ? opts.fontSizeScale : 1.0, 0.85, 1.25);
    var sc = function(v) { return Math.round(v * fs); };
    var floorW = Math.max(1, Math.min(cw, Number(opts.floorWidth) || 36));
    var floorH = Math.max(1, Math.min(ch, Number(opts.floorHeight) || 32));

    var baseProfiles = _buildProfiles(opts);
    var profMap = {};
    for (var pi = 0; pi < n; ++pi) {
        var pid = ids[pi];
        if (baseProfiles[pid]) {
            profMap[pid] = baseProfiles[pid];
        } else {
            var c = (opts.comfortSizes || {})[pid];
            var mw = Math.max(sc(180), c ? Math.ceil(Number(c.width) || 0) : 0);
            var mh = Math.max(sc(120), c ? Math.ceil(Number(c.height) || 0) : 0);
            profMap[pid] = {
                minW: mw, prefW: Math.max(mw, sc(280)), maxW: Math.max(mw, sc(380)),
                minH: mh, prefH: Math.max(mh, sc(200)), maxH: Math.max(mh, sc(320)),
                wGrow: 1.5, hGrow: 2.0, scrollableH: false, pairable: false, topBias: 3, colHint: 1.0
            };
        }
    }

    function buildRowsForLane(laneIds, allowPairing, maxPairW) {
        var ordered = laneIds.slice().sort(function(a, b) {
            var pa = profMap[a], pb = profMap[b];
            if (pa.topBias !== pb.topBias) return pa.topBias - pb.topBias;
            return pa.prefH - pb.prefH;
        });
        // Pairing 2 cards side-by-side only makes sense inside a column that ALSO has
        // another stacked card (>= 3 items); otherwise separate columns give each card
        // its own independent natural height without forcing them equal.
        if (!allowPairing || ordered.length < 3) {
            var singleRows = new Array(ordered.length);
            for (var s = 0; s < ordered.length; ++s) singleRows[s] = [ordered[s]];
            return singleRows;
        }
        var used = {};
        var rows = [];
        for (var i = 0; i < ordered.length; ++i) {
            var id = ordered[i];
            if (used[id]) continue;
            var pa = profMap[id];
            var partner = null;
            if (pa.pairable) {
                var bestDiff = Infinity;
                for (var j = i + 1; j < ordered.length; ++j) {
                    var cand = ordered[j];
                    if (used[cand]) continue;
                    var pb = profMap[cand];
                    if (!pb.pairable) continue;
                    if (pa.minW + gap + pb.minW <= maxPairW + 1) {
                        var diff = Math.abs(pa.prefH - pb.prefH);
                        if (diff < bestDiff) {
                            bestDiff = diff;
                            partner = cand;
                        }
                    }
                }
            }
            used[id] = true;
            if (partner !== null) {
                used[partner] = true;
                rows.push([id, partner]);
            } else {
                rows.push([id]);
            }
        }
        return rows;
    }

    function evaluatePartition(rawLanes, allowPairing, buildEntries) {
        var activeLanes = [];
        for (var i = 0; i < rawLanes.length; ++i) {
            if (rawLanes[i].length > 0) activeLanes.push(rawLanes[i]);
        }
        var k = activeLanes.length;
        if (k === 0) return null;
        var usableW = cw - gap * (k - 1);
        if (usableW < k * floorW - 0.001) return null;

        var maxLaneBudget = k === 1
            ? Math.min(usableW, sc(620))
            : Math.min(usableW - (k - 1) * sc(240), sc(580));

        var laneRows = new Array(k);
        var minWidths = new Array(k);
        var prefWidths = new Array(k);
        var maxWidths = new Array(k);
        var wGrows = new Array(k);
        var sumPrefW = 0;
        var sumMinW = 0;

        for (var c = 0; c < k; ++c) {
            var rows = buildRowsForLane(activeLanes[c], allowPairing, maxLaneBudget);
            laneRows[c] = rows;
            var mn = 0, pr = 0, mx = 0, wg = 0;
            var tightMaxW = Infinity;
            var hasElasticW = false;
            for (var r = 0; r < rows.length; ++r) {
                var row = rows[r];
                if (row.length === 1) {
                    var p = profMap[row[0]];
                    if (p.minW > mn) mn = p.minW;
                    if (p.prefW > pr) pr = p.prefW;
                    if (p.maxW > mx) mx = p.maxW;
                    if (p.wGrow > wg) wg = p.wGrow;
                    if (p.maxW < tightMaxW) tightMaxW = p.maxW;
                    if (p.wGrow >= 1.4) hasElasticW = true;
                } else {
                    var pa = profMap[row[0]], pb = profMap[row[1]];
                    var pmn = pa.minW + gap + pb.minW;
                    var ppr = pa.prefW + gap + pb.prefW;
                    var pmx = pa.maxW + gap + pb.maxW;
                    var pwg = pa.wGrow + pb.wGrow;
                    if (pmn > mn) mn = pmn;
                    if (ppr > pr) pr = ppr;
                    if (pmx > mx) mx = pmx;
                    if (pwg > wg) wg = pwg;
                    hasElasticW = true;
                }
            }
            minWidths[c] = mn;
            prefWidths[c] = pr;
            // Compact-only columns (e.g. [clock, welcome]) stay near their preferred width
            // instead of bloating past the tightest card's maxW and incurring width waste.
            maxWidths[c] = hasElasticW
                ? Math.max(pr, mx)
                : Math.max(pr, Math.min(mx, tightMaxW));
            wGrows[c] = Math.max(0.2, wg);
            sumMinW += mn;
            sumPrefW += pr;
        }

        // Allocate horizontal widths across columns
        var widths = prefWidths.slice();
        var hardWidthClip = 0;
        var softWidthShrink = 0;
        if (sumMinW > usableW) {
            var overW = sumMinW - usableW;
            hardWidthClip = overW * (1 + overW / Math.max(1, usableW));
            var wFloors = new Array(k);
            for (var wf = 0; wf < k; ++wf) wFloors[wf] = floorW;
            var fittedW = _fitToBudget(minWidths, wFloors, usableW);
            if (!fittedW) return null;
            widths = fittedW;
        } else if (sumPrefW > usableW) {
            softWidthShrink = sumPrefW - usableW;
            var shrunkW = _fitToBudget(prefWidths, minWidths, usableW);
            if (!shrunkW) return null;
            widths = shrunkW;
        } else if (sumPrefW < usableW) {
            var extraW = usableW - sumPrefW;
            for (var wp = 0; wp < 4 && extraW > 0.5; ++wp) {
                var activeWeightW = 0;
                for (var wc = 0; wc < k; ++wc) {
                    if (maxWidths[wc] - widths[wc] > 0.5) activeWeightW += wGrows[wc];
                }
                if (activeWeightW <= 0) break;
                var usedExtraW = 0;
                for (var wc2 = 0; wc2 < k; ++wc2) {
                    var roomW = Math.max(0, maxWidths[wc2] - widths[wc2]);
                    if (roomW <= 0.5) continue;
                    var addW = Math.min(roomW, extraW * (wGrows[wc2] / activeWeightW));
                    widths[wc2] += addW;
                    usedExtraW += addW;
                }
                extraW -= usedExtraW;
                if (usedExtraW <= 0.1) break;
            }
            // Gently close small remaining right-edge margin on multi-widget dashboards
            // using ONLY truly scrollable wide-elastic lanes (never inflating small
            // 2–4 card subsets or stretching fixed-width media past maxW).
            if (extraW > 0.5 && extraW <= cw * 0.14 && k >= 2 && n >= 5) {
                var elasticW = 0;
                var laneScrollable = new Array(k);
                for (var ew = 0; ew < k; ++ew) {
                    var hasScroll = false;
                    for (var er = 0; er < laneRows[ew].length; ++er) {
                        var erow = laneRows[ew][er];
                        if (erow.length === 1 && profMap[erow[0]].scrollableH) {
                            hasScroll = true;
                            break;
                        }
                    }
                    laneScrollable[ew] = hasScroll;
                    if (hasScroll && wGrows[ew] >= 1.5) elasticW += wGrows[ew];
                }
                if (elasticW > 0) {
                    for (var ew2 = 0; ew2 < k; ++ew2) {
                        if (laneScrollable[ew2] && wGrows[ew2] >= 1.5)
                            widths[ew2] += extraW * (wGrows[ew2] / elasticW);
                    }
                }
            }
        }

        // Allocate vertical heights per column (Pass 1: natural bounds up to maxH)
        var hardHeightClip = 0;
        var softHeightShrink = 0;
        var widthWaste = 0;
        var heightWaste = 0;
        var lanePlans = new Array(k);
        var laneHeights = new Array(k);

        for (var c2 = 0; c2 < k; ++c2) {
            var rows2 = laneRows[c2];
            var laneW = widths[c2];
            var rowCount = rows2.length;
            var rowGapTotal = gap * (rowCount - 1);
            if (rowGapTotal + rowCount * floorH > ch + 0.001) return null;

            var rowSpecs = new Array(rowCount);
            var sumMinH = rowGapTotal;
            var sumPrefH = rowGapTotal;
            for (var r2 = 0; r2 < rowCount; ++r2) {
                var row2 = rows2[r2];
                if (row2.length === 1) {
                    var id2 = row2[0];
                    var p2 = profMap[id2];
                    var ih = _idealHeightForWidth(id2, p2, laneW, opts);
                    var rowMinH = p2.minH;
                    var rowMaxH = Math.max(ih, p2.maxH);
                    if (id2 === "welcome") {
                        var wh = _welcomeWrappedHeight(p2, laneW, opts);
                        rowMinH = wh.minH;
                        ih = wh.prefH;
                        rowMaxH = wh.maxH;
                    }
                    if (laneW > p2.maxW) {
                        var overMaxW = laneW - p2.maxW;
                        var isCompactW = p2.wGrow <= 0.8;
                        var isFixedVisualW = !p2.scrollableH && !isCompactW;
                        widthWaste += overMaxW * (isCompactW ? 1.8 : (isFixedVisualW ? 1.35 : 0.7))
                            + Math.max(0, overMaxW - 24) * (isCompactW ? 1.2 : (isFixedVisualW ? 0.95 : 0.4));
                    }
                    rowSpecs[r2] = {
                        ids: row2,
                        widths: [laneW],
                        minH: rowMinH,
                        prefH: ih,
                        maxH: rowMaxH,
                        hGrow: p2.hGrow,
                        scrollableH: p2.scrollableH === true
                    };
                    sumMinH += rowMinH;
                    sumPrefH += ih;
                } else {
                    var pa2 = profMap[row2[0]], pb2 = profMap[row2[1]];
                    var availPairW = laneW - gap;
                    if (availPairW < 2 * floorW - 0.001) return null;
                    var wa, wb;
                    if (pa2.minW + pb2.minW > availPairW) {
                        var pairFitted = _fitToBudget([pa2.minW, pb2.minW], [floorW, floorW], availPairW);
                        if (!pairFitted) return null;
                        wa = pairFitted[0];
                        wb = pairFitted[1];
                    } else {
                        // Guarantee both partners' minW first, then distribute spare width cleanly.
                        var pairExtra = availPairW - (pa2.minW + pb2.minW);
                        var wantA = Math.max(0, pa2.prefW - pa2.minW);
                        var wantB = Math.max(0, pb2.prefW - pb2.minW);
                        var wantSum = wantA + wantB;
                        if (wantSum > 0 && pairExtra <= wantSum) {
                            wa = pa2.minW + pairExtra * (wantA / wantSum);
                        } else {
                            var afterPref = Math.max(0, pairExtra - wantSum);
                            var growSum = Math.max(0.1, pa2.wGrow + pb2.wGrow);
                            wa = pa2.minW + wantA + afterPref * (pa2.wGrow / growSum);
                        }
                        wa = Math.max(pa2.minW, Math.min(availPairW - pb2.minW, wa));
                        wb = availPairW - wa;
                    }
                    if (wa > pa2.maxW) widthWaste += (wa - pa2.maxW) * 1.6;
                    if (wb > pb2.maxW) widthWaste += (wb - pb2.maxW) * 1.6;
                    var whA = row2[0] === "welcome" ? _welcomeWrappedHeight(pa2, wa, opts) : pa2;
                    var whB = row2[1] === "welcome" ? _welcomeWrappedHeight(pb2, wb, opts) : pb2;
                    var ihA = row2[0] === "welcome" ? whA.prefH : _idealHeightForWidth(row2[0], pa2, wa, opts);
                    var ihB = row2[1] === "welcome" ? whB.prefH : _idealHeightForWidth(row2[1], pb2, wb, opts);
                    var mnH = Math.max(whA.minH, whB.minH);
                    var prH = Math.max(ihA, ihB);
                    var minPartnerMaxH = Math.min(whA.maxH, whB.maxH);
                    var mxH = prH >= minPartnerMaxH
                        ? prH
                        : Math.max(prH, Math.min(minPartnerMaxH, prH + 16));
                    heightWaste += Math.abs(ihA - ihB) * 0.35;
                    if (prH > whA.maxH) heightWaste += (prH - whA.maxH) * 1.8;
                    if (prH > whB.maxH) heightWaste += (prH - whB.maxH) * 1.8;
                    rowSpecs[r2] = {
                        ids: row2,
                        widths: [wa, wb],
                        minH: mnH,
                        prefH: prH,
                        maxH: mxH,
                        hGrow: Math.min(pa2.hGrow, pb2.hGrow),
                        scrollableH: false
                    };
                    sumMinH += mnH;
                    sumPrefH += prH;
                }
            }

            var heights = new Array(rowCount);
            var minHs = new Array(rowCount);
            for (var hi = 0; hi < rowCount; ++hi) {
                heights[hi] = rowSpecs[hi].prefH;
                minHs[hi] = rowSpecs[hi].minH;
            }
            var availH = ch - rowGapTotal;

            if (sumMinH > ch) {
                // Strictly convex per-lane overflow penalty distributes cramped compression evenly.
                var overH = sumMinH - ch;
                hardHeightClip += overH * (1 + overH / Math.max(1, ch));
                var hFloors = new Array(rowCount);
                for (var hf = 0; hf < rowCount; ++hf) hFloors[hf] = floorH;
                var fittedH = _fitToBudget(minHs, hFloors, availH);
                if (!fittedH) return null;
                heights = fittedH;
            } else if (sumPrefH > ch) {
                softHeightShrink += (sumPrefH - ch);
                var rem = sumPrefH - ch;
                for (var sp = 0; sp < 3 && rem > 0.5; ++sp) {
                    var wSumS = 0;
                    for (var si = 0; si < rowCount; ++si) {
                        if (heights[si] - rowSpecs[si].minH > 0.5)
                            wSumS += (0.4 + rowSpecs[si].hGrow);
                    }
                    if (wSumS <= 0) break;
                    var taken = 0;
                    for (var si2 = 0; si2 < rowCount; ++si2) {
                        var roomS = Math.max(0, heights[si2] - rowSpecs[si2].minH);
                        if (roomS <= 0.5) continue;
                        var take = Math.min(roomS, rem * ((0.4 + rowSpecs[si2].hGrow) / wSumS));
                        heights[si2] -= take;
                        taken += take;
                    }
                    rem -= taken;
                    if (taken <= 0.1) break;
                }
                var fittedHS = _fitToBudget(heights, minHs, availH);
                if (fittedHS) heights = fittedHS;
            } else if (sumPrefH < ch) {
                var extraH = ch - sumPrefH;
                for (var gp = 0; gp < 4 && extraH > 0.5; ++gp) {
                    var wSumG = 0;
                    for (var gi = 0; gi < rowCount; ++gi) {
                        if (rowSpecs[gi].maxH - heights[gi] > 0.5) wSumG += rowSpecs[gi].hGrow;
                    }
                    if (wSumG <= 0) break;
                    var usedG = 0;
                    for (var gi2 = 0; gi2 < rowCount; ++gi2) {
                        var roomG = Math.max(0, rowSpecs[gi2].maxH - heights[gi2]);
                        if (roomG <= 0.5) continue;
                        var addG = Math.min(roomG, extraH * (rowSpecs[gi2].hGrow / wSumG));
                        heights[gi2] += addG;
                        usedG += addG;
                    }
                    extraH -= usedG;
                    if (usedG <= 0.1) break;
                }
            }

            var usedH = rowGapTotal;
            for (var ui = 0; ui < rowCount; ++ui) usedH += heights[ui];
            laneHeights[c2] = usedH;
            lanePlans[c2] = { rowSpecs: rowSpecs, heights: heights, laneW: laneW };
        }

        // Pass 2: align multi-column bottoms cleanly using ONLY truly scrollable cards
        // (notes, todo, notifications). Never stretch fixed or aspect-coupled visuals
        // like weather, system, media, clock, or welcome past their natural ceiling,
        // and strongly discourage isolating a single scrollable card as a giant pillar.
        var pass2Stretch = 0;
        var pass2ExcessStretch = 0;
        if (k >= 2) {
            var maxNaturalH = 0;
            for (var m1 = 0; m1 < k; ++m1) {
                if (laneHeights[m1] > maxNaturalH) maxNaturalH = laneHeights[m1];
            }
            var targetAlignH = maxNaturalH >= ch * 0.85 ? ch : maxNaturalH;
            for (var m2 = 0; m2 < k; ++m2) {
                var gapToTarget = targetAlignH - laneHeights[m2];
                if (gapToTarget <= 0.5) continue;
                var plan2 = lanePlans[m2];
                var elWeight = 0;
                for (var ei = 0; ei < plan2.rowSpecs.length; ++ei) {
                    if (plan2.rowSpecs[ei].scrollableH) elWeight += plan2.rowSpecs[ei].hGrow;
                }
                if (elWeight <= 0) continue;
                var addTotal = Math.min(gapToTarget, ch - laneHeights[m2]);
                if (addTotal <= 0.5) continue;
                var appliedTotal = 0;
                for (var ei2 = 0; ei2 < plan2.rowSpecs.length; ++ei2) {
                    if (plan2.rowSpecs[ei2].scrollableH) {
                        var maxPass2Cap = plan2.rowSpecs[ei2].maxH + Math.max(160, ch * 0.24);
                        var roomP2 = Math.max(0, maxPass2Cap - plan2.heights[ei2]);
                        var deltaH = Math.min(roomP2, addTotal * (plan2.rowSpecs[ei2].hGrow / elWeight));
                        plan2.heights[ei2] += deltaH;
                        appliedTotal += deltaH;
                        var overMax = Math.max(0, plan2.heights[ei2] - plan2.rowSpecs[ei2].maxH);
                        pass2Stretch += Math.min(deltaH, overMax);
                        pass2ExcessStretch += Math.max(0, overMax - 140);
                    }
                }
                laneHeights[m2] += appliedTotal;
            }
        }

        var maxLH = 0, minLH = Infinity, usedWOnly = 0;
        for (var s1 = 0; s1 < k; ++s1) {
            if (laneHeights[s1] > maxLH) maxLH = laneHeights[s1];
            if (laneHeights[s1] < minLH) minLH = laneHeights[s1];
            usedWOnly += widths[s1];
        }
        var imbalance = maxLH - minLH;
        var usedTotalW = usedWOnly + gap * (k - 1);
        var unusedW = Math.max(0, cw - usedTotalW);
        var excessUnusedW = Math.max(0, unusedW - cw * 0.10);
        var unusedWPenalty = (n >= 6) ? (unusedW * 0.18 + excessUnusedW * 0.65) : 0;
        var imbalanceCost = imbalance * (n >= 3 ? 0.90 : 0.22)
            + (n >= 3 ? Math.max(0, imbalance - 150) * 0.75 : 0);
        // Prevent collapsing 2+ widgets into a tall skinny totem pole on landscape canvases.
        var totemPenalty = (k === 1 && n >= 2 && cw >= ch * 1.1 && maxLH > usedTotalW * 1.35)
            ? (maxLH - usedTotalW) * 0.45 : 0;

        var score =
            hardHeightClip * 80.0 +
            hardWidthClip * 70.0 +
            widthWaste * 1.9 +
            heightWaste * 1.4 +
            pass2Stretch * 0.32 +
            pass2ExcessStretch * 1.25 +
            softHeightShrink * 1.8 +
            softWidthShrink * 1.6 +
            imbalanceCost +
            unusedWPenalty +
            totemPenalty;

        if (!buildEntries) {
            return { score: score, allowPairing: allowPairing };
        }

        // Order columns left-to-right by semantic reading flow (glance -> productivity -> media)
        var colOrder = [];
        for (var co = 0; co < k; ++co) {
            var hintSum = 0;
            for (var ci = 0; ci < activeLanes[co].length; ++ci)
                hintSum += profMap[activeLanes[co][ci]].colHint;
            colOrder.push({ c: co, hint: hintSum / activeLanes[co].length });
        }
        colOrder.sort(function(a, b) {
            if (Math.abs(a.hint - b.hint) > 0.001) return a.hint - b.hint;
            return widths[a.c] - widths[b.c];
        });

        var sharedTopY = Math.max(0, Math.min(24, (ch - maxLH) / 2));
        var curX = Math.max(0, (cw - usedTotalW) / 2);
        var entries = [];

        for (var oi = 0; oi < colOrder.length; ++oi) {
            var laneIdx = colOrder[oi].c;
            var finalPlan = lanePlans[laneIdx];
            var curY = sharedTopY;
            for (var fr = 0; fr < finalPlan.rowSpecs.length; ++fr) {
                var spec = finalPlan.rowSpecs[fr];
                var hPx = finalPlan.heights[fr];
                if (spec.ids.length === 1) {
                    entries.push({
                        id: spec.ids[0],
                        x: curX / cw,
                        y: curY / ch,
                        w: finalPlan.laneW / cw,
                        h: hPx / ch,
                        visible: true
                    });
                } else {
                    entries.push({
                        id: spec.ids[0],
                        x: curX / cw,
                        y: curY / ch,
                        w: spec.widths[0] / cw,
                        h: hPx / ch,
                        visible: true
                    });
                    entries.push({
                        id: spec.ids[1],
                        x: (curX + spec.widths[0] + gap) / cw,
                        y: curY / ch,
                        w: spec.widths[1] / cw,
                        h: hPx / ch,
                        visible: true
                    });
                }
                curY += hPx + gap;
            }
            curX += finalPlan.laneW + gap;
        }

        return entries;
    }

    function cloneLanes(lanes) {
        var copy = new Array(lanes.length);
        for (var i = 0; i < lanes.length; ++i) copy[i] = lanes[i].slice();
        return copy;
    }

    function optimizeForK(k, allowPairing) {
        if (k === 1) {
            var single = [ids.slice()];
            var ev1 = evaluatePartition(single, allowPairing, false);
            return ev1 ? { lanes: single, score: ev1.score, allowPairing: allowPairing } : null;
        }

        // Seed A: width-quantile buckets balanced by preferred height
        var byW = ids.slice().sort(function(a, b) {
            var pa = profMap[a], pb = profMap[b];
            if (pa.prefW !== pb.prefW) return pa.prefW - pb.prefW;
            return pb.prefH - pa.prefH;
        });
        var seedA = [], laneHA = [];
        for (var ca = 0; ca < k; ++ca) { seedA.push([]); laneHA.push(0); }
        for (var i = 0; i < byW.length; ++i) {
            var wid = byW[i];
            var targetC = Math.min(k - 1, Math.floor(i * k / byW.length));
            var bestCA = targetC, bestCostA = Infinity;
            for (var c = 0; c < k; ++c) {
                var costA = laneHA[c] + Math.abs(c - targetC) * 140;
                if (costA < bestCostA) { bestCostA = costA; bestCA = c; }
            }
            seedA[bestCA].push(wid);
            laneHA[bestCA] += profMap[wid].prefH + gap;
        }

        // Seed B: pure height LPT
        var byH = ids.slice().sort(function(a, b) {
            var pa = profMap[a], pb = profMap[b];
            if (pb.prefH !== pa.prefH) return pb.prefH - pa.prefH;
            return pa.prefW - pb.prefW;
        });
        var seedB = [], laneHB = [];
        for (var cb = 0; cb < k; ++cb) { seedB.push([]); laneHB.push(0); }
        for (var j = 0; j < byH.length; ++j) {
            var hid = byH[j];
            var bestCB = 0;
            for (var c2 = 1; c2 < k; ++c2) {
                if (laneHB[c2] < laneHB[bestCB]) bestCB = c2;
            }
            seedB[bestCB].push(hid);
            laneHB[bestCB] += profMap[hid].prefH + gap;
        }

        var seeds = [seedA, seedB];
        var globalBest = null;

        for (var si = 0; si < seeds.length; ++si) {
            var cur = seeds[si];
            var curEval = evaluatePartition(cur, allowPairing, false);
            if (!curEval) continue;
            var curScore = curEval.score;

            for (var iter = 0; iter < 6; ++iter) {
                var improved = false;
                var bestNext = cur;
                var bestScore = curScore;

                // 1-moves between lanes
                for (var a = 0; a < cur.length; ++a) {
                    if (cur[a].length <= 1) continue;
                    for (var idx = 0; idx < cur[a].length; ++idx) {
                        for (var b = 0; b < cur.length; ++b) {
                            if (a === b) continue;
                            var candM = cloneLanes(cur);
                            candM[b].push(candM[a].splice(idx, 1)[0]);
                            var evM = evaluatePartition(candM, allowPairing, false);
                            if (evM && evM.score < bestScore - 0.5) {
                                bestScore = evM.score;
                                bestNext = candM;
                                improved = true;
                            }
                        }
                    }
                }
                // 2-swaps across lanes
                for (var a2 = 0; a2 < cur.length; ++a2) {
                    for (var b2 = a2 + 1; b2 < cur.length; ++b2) {
                        for (var ia = 0; ia < cur[a2].length; ++ia) {
                            for (var ib = 0; ib < cur[b2].length; ++ib) {
                                var candS = cloneLanes(cur);
                                var tmp = candS[a2][ia];
                                candS[a2][ia] = candS[b2][ib];
                                candS[b2][ib] = tmp;
                                var evS = evaluatePartition(candS, allowPairing, false);
                                if (evS && evS.score < bestScore - 0.5) {
                                    bestScore = evS.score;
                                    bestNext = candS;
                                    improved = true;
                                }
                            }
                        }
                    }
                }
                if (!improved) break;
                cur = bestNext;
                curScore = bestScore;
            }

            if (!globalBest || curScore < globalBest.score) {
                globalBest = { lanes: cur, score: curScore, allowPairing: allowPairing };
            }
        }
        return globalBest;
    }

    var pairableCount = 0;
    for (var pc = 0; pc < n; ++pc) {
        if (profMap[ids[pc]].pairable) pairableCount++;
    }

    var maxK = Math.min(n,
        cw >= sc(1900) ? 6 :
        (cw >= sc(1450) ? 5 :
        (cw >= sc(1020) ? 4 :
        (cw >= sc(700) ? 3 :
        (cw >= sc(440) ? 2 : 1)))));
    var minK = n >= 8
        ? Math.max(1, Math.min(3, maxK - 1))
        : (n >= 5 ? Math.min(2, maxK) : 1);
    var bestWin = null;

    for (var k = minK; k <= maxK; ++k) {
        var res = optimizeForK(k, false);
        if (res && (!bestWin || res.score < bestWin.score - 0.5)) {
            bestWin = res;
        }
        // Only evaluate sub-row pairing when enough pairable cards exist and a column can be wide enough
        if (pairableCount >= 2 && n >= 4 && (cw - gap * (k - 1)) / k >= sc(360)) {
            var resP = optimizeForK(k, true);
            if (resP && (!bestWin || resP.score < bestWin.score - 0.5)) {
                bestWin = resP;
            }
        }
    }

    if (!bestWin) return null;
    return evaluatePartition(bestWin.lanes, bestWin.allowPairing, true);
}
