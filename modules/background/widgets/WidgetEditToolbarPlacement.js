.pragma library
// Smart obstacle-aware placement for per-widget Edit Controls
// (floating editToolbar, editPopoverPanel, and widgetNameLabel).
//
// Avoids physical Screen Edges (0..40px+), attached Screen Edge Modules,
// local module bulges, corner-wrap L-bends, detached Island Modules,
// joined Island groups, Dock, and Companion Mannequin while keeping controls
// visually anchored to the target widget.

function _num(value, fallback) {
    var n = Number(value);
    return Number.isFinite(n) ? n : fallback;
}

function _clamp(value, low, high) {
    if (high < low) return low;
    return Math.max(low, Math.min(high, value));
}

function _rectOverlapArea(a, b) {
    if (!a || !b) return 0;
    var ox = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
    if (ox <= 0) return 0;
    var oy = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
    return oy > 0 ? ox * oy : 0;
}

function _inflateRect(r, pad) {
    return {
        x: r.x - pad,
        y: r.y - pad,
        width: r.width + pad * 2,
        height: r.height + pad * 2
    };
}

function _oobArea(r, bounds) {
    if (!r || r.width <= 0 || r.height <= 0) return 0;
    var total = r.width * r.height;
    var insideW = Math.max(0, Math.min(r.x + r.width, bounds.right) - Math.max(r.x, bounds.left));
    var insideH = Math.max(0, Math.min(r.y + r.height, bounds.bottom) - Math.max(r.y, bounds.top));
    return Math.max(0, total - insideW * insideH);
}

function _totalOverlapArea(r, rects) {
    var sum = 0;
    for (var i = 0; i < rects.length; ++i)
        sum += _rectOverlapArea(r, rects[i]);
    return sum;
}

function _distToRect(r, target) {
    var rcx = r.x + r.width * 0.5;
    var rcy = r.y + r.height * 0.5;
    var nx = _clamp(rcx, target.x, target.x + target.width);
    var ny = _clamp(rcy, target.y, target.y + target.height);
    var dx = rcx - nx;
    var dy = rcy - ny;
    return Math.sqrt(dx * dx + dy * dy);
}

function _dedupeNumbers(values) {
    var out = [];
    for (var i = 0; i < values.length; ++i) {
        var v = values[i];
        if (!Number.isFinite(v)) continue;
        var dup = false;
        for (var j = 0; j < out.length; ++j) {
            if (Math.abs(out[j] - v) < 0.5) {
                dup = true;
                break;
            }
        }
        if (!dup) out.push(v);
    }
    return out;
}

function _sanitizeObstacles(rawObstacles, screenW, screenH, edgeInsets) {
    var hard = [];
    var eL = Math.max(0, _num(edgeInsets?.left, 0));
    var eT = Math.max(0, _num(edgeInsets?.top, 0));
    var eR = Math.max(0, _num(edgeInsets?.right, 0));
    var eB = Math.max(0, _num(edgeInsets?.bottom, 0));
    if (eT > 0.5) hard.push({ x: 0, y: 0, width: screenW, height: Math.min(screenH, eT) });
    if (eB > 0.5) hard.push({ x: 0, y: Math.max(0, screenH - eB), width: screenW, height: Math.min(screenH, eB) });
    if (eL > 0.5) hard.push({ x: 0, y: 0, width: Math.min(screenW, eL), height: screenH });
    if (eR > 0.5) hard.push({ x: Math.max(0, screenW - eR), y: 0, width: Math.min(screenW, eR), height: screenH });

    var list = rawObstacles || [];
    for (var i = 0; i < list.length; ++i) {
        var item = list[i];
        if (!item) continue;
        var rx = _num(item.x, NaN);
        var ry = _num(item.y, NaN);
        var rw = _num(item.width, NaN);
        var rh = _num(item.height, NaN);
        if (!Number.isFinite(rx) || !Number.isFinite(ry) || !Number.isFinite(rw) || !Number.isFinite(rh))
            continue;
        var x0 = Math.max(0, rx);
        var y0 = Math.max(0, ry);
        var x1 = Math.min(screenW, rx + rw);
        var y1 = Math.min(screenH, ry + rh);
        if (x1 - x0 <= 0.5 || y1 - y0 <= 0.5)
            continue;
        hard.push({ x: x0, y: y0, width: x1 - x0, height: y1 - y0 });
    }
    return hard;
}

function _sanitizeCornerRadii(raw, screenW, screenH) {
    var cap = Math.max(0, Math.min(screenW, screenH) * 0.45);
    return {
        topLeft: _clamp(_num(raw?.topLeft, 0), 0, cap),
        topRight: _clamp(_num(raw?.topRight, 0), 0, cap),
        bottomLeft: _clamp(_num(raw?.bottomLeft, 0), 0, cap),
        bottomRight: _clamp(_num(raw?.bottomRight, 0), 0, cap)
    };
}

function _cornerFilletPenalty(r, screenW, screenH, edgeInsets, cornerRadii, pad) {
    if (!r || !cornerRadii || r.width <= 0 || r.height <= 0) return 0;
    var eL = Math.max(0, _num(edgeInsets?.left, 0));
    var eT = Math.max(0, _num(edgeInsets?.top, 0));
    var eR = Math.max(0, _num(edgeInsets?.right, 0));
    var eB = Math.max(0, _num(edgeInsets?.bottom, 0));
    var p = Math.max(0, _num(pad, 0));
    var total = 0;

    function testCorner(rad, cx, cy, px, py, inQuad) {
        if (!(rad > 0.5) || !inQuad) return;
        var effR = Math.max(0, rad - p);
        var dist = Math.hypot(px - cx, py - cy);
        if (dist > effR + 0.05) {
            var pen = dist - effR;
            total += pen * pen + pen * 16;
        }
    }

    var rTL = cornerRadii.topLeft;
    if (rTL > 0.5) testCorner(rTL, eL + rTL, eT + rTL, r.x, r.y, r.x < eL + rTL && r.y < eT + rTL);
    var rTR = cornerRadii.topRight;
    if (rTR > 0.5) testCorner(rTR, screenW - eR - rTR, eT + rTR, r.x + r.width, r.y, r.x + r.width > screenW - eR - rTR && r.y < eT + rTR);
    var rBL = cornerRadii.bottomLeft;
    if (rBL > 0.5) testCorner(rBL, eL + rBL, screenH - eB - rBL, r.x, r.y + r.height, r.x < eL + rBL && r.y + r.height > screenH - eB - rBL);
    var rBR = cornerRadii.bottomRight;
    if (rBR > 0.5) testCorner(rBR, screenW - eR - rBR, screenH - eB - rBR, r.x + r.width, r.y + r.height, r.x + r.width > screenW - eR - rBR && r.y + r.height > screenH - eB - rBR);
    return total;
}

function _rectDist(a, b) {
    if (!a || !b) return 0;
    var dx = Math.max(0, Math.max(b.x - (a.x + a.width), a.x - (b.x + b.width)));
    var dy = Math.max(0, Math.max(b.y - (a.y + a.height), a.y - (b.y + b.height)));
    return Math.hypot(dx, dy);
}

function _isBetterScore(cand, best) {
    if (!best) return true;
    var eps = 0.25;
    if (Math.abs(cand.oob - best.oob) > eps)
        return cand.oob < best.oob;
    if (Math.abs(cand.hardOverlap - best.hardOverlap) > eps)
        return cand.hardOverlap < best.hardOverlap;
    var candDet = (cand.popDetached || 0) > eps;
    var bestDet = (best.popDetached || 0) > eps;
    if (candDet !== bestDet)
        return !candDet;
    if (candDet && Math.abs((cand.popDetached || 0) - (best.popDetached || 0)) > 1.0)
        return cand.popDetached < best.popDetached;
    var candHitsWidget = cand.widgetOverlap > eps;
    var bestHitsWidget = best.widgetOverlap > eps;
    if (candHitsWidget !== bestHitsWidget)
        return !candHitsWidget;
    if (Math.abs(cand.marginOverlap - best.marginOverlap) > eps)
        return cand.marginOverlap < best.marginOverlap;
    if (Math.abs(cand.rank - best.rank) > 0.01)
        return cand.rank < best.rank;
    if (Math.abs(cand.dist - best.dist) > 1.0)
        return cand.dist < best.dist;
    if (Math.abs(cand.widgetOverlap - best.widgetOverlap) > eps)
        return cand.widgetOverlap < best.widgetOverlap;
    return cand.alignOffset < best.alignOffset - 0.5;
}

function resolve(params) {
    var screenW = Math.max(1, _num(params?.screenWidth, 1280));
    var screenH = Math.max(1, _num(params?.screenHeight, 800));
    var safe = params?.safeBounds || {};
    var safeLeft = _clamp(_num(safe.left, 0), 0, screenW);
    var safeTop = _clamp(_num(safe.top, 0), 0, screenH);
    var safeRight = _clamp(_num(safe.right, screenW), safeLeft, screenW);
    var safeBottom = _clamp(_num(safe.bottom, screenH), safeTop, screenH);
    var safeBox = { left: safeLeft, top: safeTop, right: safeRight, bottom: safeBottom };

    var margin = Math.max(0, _num(params?.margin, 8));
    var gap = Math.max(0, _num(params?.gap, 12));
    var popGap = Math.max(0, _num(params?.popoverGap, 6));
    var labelGap = Math.max(0, _num(params?.labelGap, 6));

    var edgeInsets = params?.edgeInsets || {};
    var eL = Math.max(0, _num(edgeInsets.left, 0));
    var eT = Math.max(0, _num(edgeInsets.top, 0));
    var eR = Math.max(0, _num(edgeInsets.right, 0));
    var eB = Math.max(0, _num(edgeInsets.bottom, 0));

    var innerLeft = Math.min(safeRight, Math.max(safeLeft + margin, eL + margin));
    var innerTop = Math.min(safeBottom, Math.max(safeTop + margin, eT + margin));
    var innerRight = Math.max(innerLeft, Math.min(safeRight - margin, screenW - eR - margin));
    var innerBottom = Math.max(innerTop, Math.min(safeBottom - margin, screenH - eB - margin));
    var innerBox = { left: innerLeft, top: innerTop, right: innerRight, bottom: innerBottom };

    var widget = params?.widget || {};
    var wx = _num(widget.x, 0);
    var wy = _num(widget.y, 0);
    var ww = Math.max(1, _num(widget.width, 100));
    var wh = Math.max(1, _num(widget.height, 80));
    var widgetRect = { x: wx, y: wy, width: ww, height: wh };
    var wcx = wx + ww * 0.5;
    var wcy = wy + wh * 0.5;

    var tb = params?.toolbar || {};
    var tbW = Math.max(1, _num(tb.width, 200));
    var tbH = Math.max(1, _num(tb.height, 40));

    var pop = params?.popover || {};
    var popVisible = Boolean(pop.visible) && _num(pop.width, 0) > 0 && _num(pop.height, 0) > 0;
    var popW = Math.max(0, _num(pop.width, 0));
    var popH = Math.max(0, _num(pop.height, 0));

    var lbl = params?.label || {};
    var lblW = Math.max(0, _num(lbl.width, 0));
    var lblH = Math.max(0, _num(lbl.height, 0));
    var controlsVisible = params?.controlsVisible !== false;

    var hardObstacles = _sanitizeObstacles(params?.obstacles, screenW, screenH, edgeInsets);
    var paddedObstacles = [];
    for (var i = 0; i < hardObstacles.length; ++i)
        paddedObstacles.push(_inflateRect(hardObstacles[i], margin));
    var cornerRadii = _sanitizeCornerRadii(params?.cornerRadii, screenW, screenH);
    var hasCornerFillet = cornerRadii.topLeft > 0.5 || cornerRadii.topRight > 0.5
        || cornerRadii.bottomLeft > 0.5 || cornerRadii.bottomRight > 0.5;

    function clampXInner(x, w) {
        return _clamp(x, innerLeft, Math.max(innerLeft, innerRight - w));
    }
    function clampYInner(y, h) {
        return _clamp(y, innerTop, Math.max(innerTop, innerBottom - h));
    }
    function clampXSafe(x, w) {
        return _clamp(x, safeLeft + margin, Math.max(safeLeft + margin, safeRight - margin - w));
    }
    function clampYSafe(y, h) {
        return _clamp(y, safeTop + margin, Math.max(safeTop + margin, safeBottom - margin - h));
    }

    function pushCornerClearX(out, y, h, w, pad) {
        if (!hasCornerFillet) return;
        var p = Math.max(0, pad);
        var rad, effR, cx, cy, dy, dx;
        rad = cornerRadii.topLeft;
        if (rad > 0.5 && y < eT + rad) {
            effR = Math.max(0, rad - p);
            cx = eL + rad;
            cy = eT + rad;
            dy = cy - y;
            dx = dy < effR ? Math.sqrt(Math.max(0, effR * effR - dy * dy)) : 0;
            out.push(clampXInner(Math.ceil(cx - dx + 0.5), w));
        }
        rad = cornerRadii.topRight;
        if (rad > 0.5 && y < eT + rad) {
            effR = Math.max(0, rad - p);
            cx = screenW - eR - rad;
            cy = eT + rad;
            dy = cy - y;
            dx = dy < effR ? Math.sqrt(Math.max(0, effR * effR - dy * dy)) : 0;
            out.push(clampXInner(Math.floor(cx + dx - w - 0.5), w));
        }
        rad = cornerRadii.bottomLeft;
        if (rad > 0.5 && y + h > screenH - eB - rad) {
            effR = Math.max(0, rad - p);
            cx = eL + rad;
            cy = screenH - eB - rad;
            dy = (y + h) - cy;
            dx = dy < effR ? Math.sqrt(Math.max(0, effR * effR - dy * dy)) : 0;
            out.push(clampXInner(Math.ceil(cx - dx + 0.5), w));
        }
        rad = cornerRadii.bottomRight;
        if (rad > 0.5 && y + h > screenH - eB - rad) {
            effR = Math.max(0, rad - p);
            cx = screenW - eR - rad;
            cy = screenH - eB - rad;
            dy = (y + h) - cy;
            dx = dy < effR ? Math.sqrt(Math.max(0, effR * effR - dy * dy)) : 0;
            out.push(clampXInner(Math.floor(cx + dx - w - 0.5), w));
        }
    }

    function pushCornerClearY(out, x, w, h, pad) {
        if (!hasCornerFillet) return;
        var p = Math.max(0, pad);
        var rad, effR, cx, cy, dx, dy;
        rad = cornerRadii.topLeft;
        if (rad > 0.5 && x < eL + rad) {
            effR = Math.max(0, rad - p);
            cx = eL + rad;
            cy = eT + rad;
            dx = cx - x;
            dy = dx < effR ? Math.sqrt(Math.max(0, effR * effR - dx * dx)) : 0;
            out.push(clampYInner(Math.ceil(cy - dy + 0.5), h));
        }
        rad = cornerRadii.topRight;
        if (rad > 0.5 && x + w > screenW - eR - rad) {
            effR = Math.max(0, rad - p);
            cx = screenW - eR - rad;
            cy = eT + rad;
            dx = (x + w) - cx;
            dy = dx < effR ? Math.sqrt(Math.max(0, effR * effR - dx * dx)) : 0;
            out.push(clampYInner(Math.ceil(cy - dy + 0.5), h));
        }
        rad = cornerRadii.bottomLeft;
        if (rad > 0.5 && x < eL + rad) {
            effR = Math.max(0, rad - p);
            cx = eL + rad;
            cy = screenH - eB - rad;
            dx = cx - x;
            dy = dx < effR ? Math.sqrt(Math.max(0, effR * effR - dx * dx)) : 0;
            out.push(clampYInner(Math.floor(cy + dy - h - 0.5), h));
        }
        rad = cornerRadii.bottomRight;
        if (rad > 0.5 && x + w > screenW - eR - rad) {
            effR = Math.max(0, rad - p);
            cx = screenW - eR - rad;
            cy = screenH - eB - rad;
            dx = (x + w) - cx;
            dy = dx < effR ? Math.sqrt(Math.max(0, effR * effR - dx * dx)) : 0;
            out.push(clampYInner(Math.floor(cy + dy - h - 0.5), h));
        }
    }

    function xCandidatesForBand(y, h, w, anchored) {
        var raw = [
            clampXInner(wcx - w * 0.5, w),
            clampXSafe(wcx - w * 0.5, w),
            clampXInner(wx, w),
            clampXInner(wx + ww - w, w)
        ];
        pushCornerClearX(raw, y, h, w, margin);
        pushCornerClearX(raw, y, h, w, 0);
        for (var k = 0; k < paddedObstacles.length; ++k) {
            var po = paddedObstacles[k];
            if (y < po.y + po.height && y + h > po.y) {
                raw.push(clampXInner(po.x + po.width, w));
                raw.push(clampXInner(po.x - w, w));
            }
        }
        for (var k2 = 0; k2 < hardObstacles.length; ++k2) {
            var ho = hardObstacles[k2];
            if (y < ho.y + ho.height && y + h > ho.y) {
                raw.push(clampXSafe(ho.x + ho.width, w));
                raw.push(clampXSafe(ho.x - w, w));
            }
        }
        var deduped = _dedupeNumbers(raw);
        if (!anchored) return deduped;
        return deduped.filter(function(x) {
            return x + w >= wx - gap && x <= wx + ww + gap;
        });
    }

    function yCandidatesForBand(x, w, h, anchored) {
        var raw = [
            clampYInner(wcy - h * 0.5, h),
            clampYSafe(wcy - h * 0.5, h),
            clampYInner(wy, h),
            clampYInner(wy + wh - h, h)
        ];
        pushCornerClearY(raw, x, w, h, margin);
        pushCornerClearY(raw, x, w, h, 0);
        for (var k = 0; k < paddedObstacles.length; ++k) {
            var po = paddedObstacles[k];
            if (x < po.x + po.width && x + w > po.x) {
                raw.push(clampYInner(po.y + po.height, h));
                raw.push(clampYInner(po.y - h, h));
            }
        }
        for (var k2 = 0; k2 < hardObstacles.length; ++k2) {
            var ho = hardObstacles[k2];
            if (x < ho.x + ho.width && x + w > ho.x) {
                raw.push(clampYSafe(ho.y + ho.height, h));
                raw.push(clampYSafe(ho.y - h, h));
            }
        }
        var deduped = _dedupeNumbers(raw);
        if (!anchored) return deduped;
        return deduped.filter(function(y) {
            return y + h >= wy - gap && y <= wy + wh + gap;
        });
    }

    var popAttachMax = popGap + 12;

    function resolvePopover(tbRect, side) {
        var defaultBelow = side === "below";
        var defaultPx = clampXInner(tbRect.x + (tbRect.width - popW) * 0.5, popW);
        var defaultPy = defaultBelow
            ? tbRect.y + tbRect.height + popGap
            : tbRect.y - popGap - popH;
        if (!popVisible) {
            return {
                x: defaultPx,
                y: clampYInner(defaultPy, popH),
                oob: 0,
                hardOverlap: 0,
                marginOverlap: 0,
                widgetOverlap: 0,
                popDetached: 0,
                rank: 0,
                below: defaultBelow
            };
        }

        var tbCx = tbRect.x + tbRect.width * 0.5;
        var bestPop = null;

        function tryPop(px, py, pRank, isBelow) {
            var pr = { x: px, y: py, width: popW, height: popH };
            var popDist = _rectDist(pr, tbRect);
            var popDetached = popDist > popAttachMax ? (popDist - popAttachMax) : 0;
            var score = {
                x: px,
                y: py,
                below: isBelow,
                oob: _oobArea(pr, safeBox),
                hardOverlap: _totalOverlapArea(pr, hardObstacles)
                    + _cornerFilletPenalty(pr, screenW, screenH, edgeInsets, cornerRadii, 0)
                    + _rectOverlapArea(pr, tbRect) * 10,
                marginOverlap: _oobArea(pr, innerBox)
                    + _totalOverlapArea(pr, paddedObstacles)
                    + _cornerFilletPenalty(pr, screenW, screenH, edgeInsets, cornerRadii, margin),
                widgetOverlap: _rectOverlapArea(pr, widgetRect),
                popDetached: popDetached,
                rank: pRank,
                dist: popDist,
                alignOffset: Math.abs((px + popW * 0.5) - tbCx)
            };
            if (_isBetterScore(score, bestPop))
                bestPop = score;
        }

        var ySlots = [];
        if (side === "above") {
            ySlots.push({ y: tbRect.y - popGap - popH, rank: 0, below: false });
            ySlots.push({ y: tbRect.y + tbRect.height + popGap, rank: 2.0, below: true });
        } else if (side === "below") {
            ySlots.push({ y: tbRect.y + tbRect.height + popGap, rank: 0, below: true });
            ySlots.push({ y: tbRect.y - popGap - popH, rank: 2.0, below: false });
        } else {
            ySlots.push({ y: tbRect.y + tbRect.height + popGap, rank: 0, below: true });
            ySlots.push({ y: tbRect.y - popGap - popH, rank: 0.4, below: false });
        }

        for (var si = 0; si < ySlots.length; ++si) {
            var slot = ySlots[si];
            var xs = [
                clampXInner(tbCx - popW * 0.5, popW),
                clampXInner(tbRect.x, popW),
                clampXInner(tbRect.x + tbRect.width - popW, popW)
            ];
            pushCornerClearX(xs, slot.y, popH, popW, margin);
            pushCornerClearX(xs, slot.y, popH, popW, 0);
            for (var oi = 0; oi < paddedObstacles.length; ++oi) {
                var po = paddedObstacles[oi];
                if (slot.y < po.y + po.height && slot.y + popH > po.y) {
                    xs.push(clampXInner(po.x + po.width, popW));
                    xs.push(clampXInner(po.x - popW, popW));
                }
            }
            xs = _dedupeNumbers(xs);
            for (var xi = 0; xi < xs.length; ++xi)
                tryPop(xs[xi], slot.y, slot.rank + (xi === 0 ? 0 : 0.25), slot.below);
        }

        // Also allow popover directly beside toolbar on right/left if vertical slots collide
        var besideXs = [
            { x: tbRect.x + tbRect.width + popGap, rank: 1.5 },
            { x: tbRect.x - popGap - popW, rank: 1.6 }
        ];
        for (var bi = 0; bi < besideXs.length; ++bi) {
            var bx = besideXs[bi].x;
            var rawBys = [
                clampYInner(tbRect.y, popH),
                clampYInner(tbRect.y + tbRect.height - popH, popH),
                clampYInner(wcy - popH * 0.5, popH)
            ];
            pushCornerClearY(rawBys, bx, popW, popH, margin);
            pushCornerClearY(rawBys, bx, popW, popH, 0);
            for (var oiB = 0; oiB < paddedObstacles.length; ++oiB) {
                var poB = paddedObstacles[oiB];
                if (bx < poB.x + poB.width && bx + popW > poB.x) {
                    rawBys.push(clampYInner(poB.y + poB.height, popH));
                    rawBys.push(clampYInner(poB.y - popH, popH));
                }
            }
            var bys = _dedupeNumbers(rawBys);
            for (var byi = 0; byi < bys.length; ++byi)
                tryPop(bx, bys[byi], besideXs[bi].rank + (byi === 0 ? 0 : 0.15), defaultBelow);
        }

        return bestPop || {
            x: defaultPx,
            y: clampYInner(defaultPy, popH),
            oob: 0,
            hardOverlap: 0,
            marginOverlap: 0,
            widgetOverlap: 0,
            popDetached: 0,
            rank: 0,
            below: defaultBelow
        };
    }

    var best = null;
    var seenKeys = {};

    function evaluateCandidate(tx, ty, side, rank) {
        var key = Math.round(tx * 2) + "," + Math.round(ty * 2) + "," + side;
        var prevRank = seenKeys[key];
        if (prevRank !== undefined && prevRank <= rank)
            return;
        seenKeys[key] = rank;

        var tbRect = { x: tx, y: ty, width: tbW, height: tbH };
        var popRes = resolvePopover(tbRect, side);
        var oob = _oobArea(tbRect, safeBox) + popRes.oob;
        var hardOverlap = _totalOverlapArea(tbRect, hardObstacles)
            + _cornerFilletPenalty(tbRect, screenW, screenH, edgeInsets, cornerRadii, 0)
            + popRes.hardOverlap;
        var marginOverlap = _oobArea(tbRect, innerBox)
            + _totalOverlapArea(tbRect, paddedObstacles)
            + _cornerFilletPenalty(tbRect, screenW, screenH, edgeInsets, cornerRadii, margin)
            + popRes.marginOverlap;
        var widgetOverlap = _rectOverlapArea(tbRect, widgetRect) + popRes.widgetOverlap;
        var dist = _distToRect(tbRect, widgetRect);
        var alignOffset = Math.abs((tx + tbW * 0.5) - wcx) + Math.abs((ty + tbH * 0.5) - wcy) * 0.1;

        var cand = {
            tx: tx,
            ty: ty,
            px: popRes.x,
            py: popRes.y,
            side: side,
            below: side === "below" ? true : (side === "above" ? false : (ty + tbH * 0.5 > wcy)),
            oob: oob,
            hardOverlap: hardOverlap,
            marginOverlap: marginOverlap,
            widgetOverlap: widgetOverlap,
            popDetached: popRes.popDetached || 0,
            rank: rank + (popVisible ? (popRes.rank || 0) : 0),
            dist: dist,
            alignOffset: alignOffset
        };
        if (_isBetterScore(cand, best))
            best = cand;
    }

    var aboveY = wy - gap - tbH;
    var belowY = wy + wh + gap;
    var rightX = wx + ww + gap;
    var leftX = wx - gap - tbW;
    var centerX = clampXInner(wcx - tbW * 0.5, tbW);

    // Rank 0: Above widget centered
    evaluateCandidate(centerX, aboveY, "above", 0);
    // Rank 1: Below widget centered (natural symmetric flip when top edge / top module blocks above)
    evaluateCandidate(centerX, belowY, "below", 1);

    // Rank 2: Above widget horizontally shifted while staying anchored to widget X span
    var aboveAnchoredXs = xCandidatesForBand(aboveY, tbH, tbW, true);
    for (var ai = 0; ai < aboveAnchoredXs.length; ++ai)
        evaluateCandidate(aboveAnchoredXs[ai], aboveY, "above", 2);

    // Rank 3: Below widget horizontally shifted while staying anchored to widget X span
    var belowAnchoredXs = xCandidatesForBand(belowY, tbH, tbW, true);
    for (var bi2 = 0; bi2 < belowAnchoredXs.length; ++bi2)
        evaluateCandidate(belowAnchoredXs[bi2], belowY, "below", 3);

    // Rank 4: Right of widget (centered first, then vertically shifted along widget)
    var rightCenterY = clampYInner(wcy - tbH * 0.5, tbH);
    evaluateCandidate(rightX, rightCenterY, "right", 4.0);
    var rightYs = yCandidatesForBand(rightX, tbW, tbH, true);
    for (var ri = 0; ri < rightYs.length; ++ri)
        evaluateCandidate(rightX, rightYs[ri], "right", 4.2);

    // Rank 5: Left of widget (centered first, then vertically shifted along widget)
    var leftCenterY = clampYInner(wcy - tbH * 0.5, tbH);
    evaluateCandidate(leftX, leftCenterY, "left", 5.0);
    var leftYs = yCandidatesForBand(leftX, tbW, tbH, true);
    for (var li = 0; li < leftYs.length; ++li)
        evaluateCandidate(leftX, leftYs[li], "left", 5.2);

    // Rank 6: Wider shifts & obstacle-pushed exterior candidates
    // Handles floating Island modules positioned right above/below/beside the widget
    // or wide top/bottom module strips where shifting slightly further clears them cleanly.
    var aboveWideXs = xCandidatesForBand(aboveY, tbH, tbW, false);
    for (var aw = 0; aw < aboveWideXs.length; ++aw)
        evaluateCandidate(aboveWideXs[aw], aboveY, "above", 6.0);
    var belowWideXs = xCandidatesForBand(belowY, tbH, tbW, false);
    for (var bw = 0; bw < belowWideXs.length; ++bw)
        evaluateCandidate(belowWideXs[bw], belowY, "below", 6.1);

    // Try pushing toolbar just past obstacles that overlap above/below/left/right slots
    for (var oi2 = 0; oi2 < paddedObstacles.length; ++oi2) {
        var po2 = paddedObstacles[oi2];
        // Above widget blocked by floating Island -> try above that obstacle
        if (po2.y - tbH >= innerTop - 0.5 && po2.y <= wy) {
            var pushUpY = clampYInner(po2.y - tbH, tbH);
            evaluateCandidate(centerX, pushUpY, "above", 6.2);
        }
        // Below widget blocked by floating Island -> try below that obstacle
        if (po2.y + po2.height + tbH <= innerBottom + 0.5 && po2.y + po2.height >= wy + wh) {
            var pushDownY = clampYInner(po2.y + po2.height, tbH);
            evaluateCandidate(centerX, pushDownY, "below", 6.3);
        }
        // Right of widget blocked -> try past obstacle to the right
        if (po2.x + po2.width + tbW <= innerRight + 0.5 && po2.x + po2.width >= wx + ww) {
            evaluateCandidate(clampXInner(po2.x + po2.width, tbW), rightCenterY, "right", 6.4);
        }
        // Left of widget blocked -> try past obstacle to the left
        if (po2.x - tbW >= innerLeft - 0.5 && po2.x <= wx) {
            evaluateCandidate(clampXInner(po2.x - tbW, tbW), leftCenterY, "left", 6.5);
        }
    }

    // Rank 7: Inside widget / clear-viewport fallback (only selected when NO exterior slot clears Screen Edges & modules)
    var insideYs = _dedupeNumbers([
        clampYInner(wy + gap, tbH),
        clampYInner(wy + wh - gap - tbH, tbH),
        clampYInner(wcy - tbH * 0.5, tbH),
        innerTop,
        Math.max(innerTop, innerBottom - tbH)
    ]);
    for (var oi3 = 0; oi3 < paddedObstacles.length; ++oi3) {
        var po3 = paddedObstacles[oi3];
        if (po3.y + po3.height >= innerTop && po3.y + po3.height + tbH <= innerBottom + 0.5)
            insideYs.push(clampYInner(po3.y + po3.height, tbH));
        if (po3.y - tbH >= innerTop - 0.5 && po3.y <= innerBottom)
            insideYs.push(clampYInner(po3.y - tbH, tbH));
    }
    insideYs = _dedupeNumbers(insideYs);
    for (var iy = 0; iy < insideYs.length; ++iy) {
        var yCand = insideYs[iy];
        var xsCand = xCandidatesForBand(yCand, tbH, tbW, false);
        for (var ix = 0; ix < xsCand.length; ++ix)
            evaluateCandidate(xsCand[ix], yCand, "inside", 7.0 + iy * 0.05);
    }

    var toolbarRect = { x: best.tx, y: best.ty, width: tbW, height: tbH };
    var popoverRect = { x: best.px, y: best.py, width: popW, height: popH };

    // Resolve smart widgetNameLabel position avoiding Screen Edges, modules, AND visible toolbar/popover
    var labelX = clampXInner(wcx - lblW * 0.5, lblW);
    var labelY = clampYInner(best.below ? (wy - labelGap - lblH) : (wy + wh + labelGap), lblH);
    if (lblW > 0.5 && lblH > 0.5) {
        var lblHard = hardObstacles.slice();
        var lblPad = paddedObstacles.slice();
        if (controlsVisible) {
            lblHard.push(toolbarRect);
            lblPad.push(_inflateRect(toolbarRect, 4));
            if (popVisible) {
                lblHard.push(popoverRect);
                lblPad.push(_inflateRect(popoverRect, 4));
            }
        }
        var bestLbl = null;
        function tryLabel(lx, ly, lRank) {
            var lr = { x: lx, y: ly, width: lblW, height: lblH };
            var sc = {
                x: lx,
                y: ly,
                oob: _oobArea(lr, safeBox),
                hardOverlap: _totalOverlapArea(lr, lblHard)
                    + _cornerFilletPenalty(lr, screenW, screenH, edgeInsets, cornerRadii, 0),
                marginOverlap: _oobArea(lr, innerBox)
                    + _totalOverlapArea(lr, lblPad)
                    + _cornerFilletPenalty(lr, screenW, screenH, edgeInsets, cornerRadii, margin),
                widgetOverlap: _rectOverlapArea(lr, widgetRect),
                popDetached: 0,
                rank: lRank,
                dist: _distToRect(lr, widgetRect),
                alignOffset: Math.abs((lx + lblW * 0.5) - wcx)
            };
            if (_isBetterScore(sc, bestLbl))
                bestLbl = sc;
        }

        var lblAboveY = wy - labelGap - lblH;
        var lblBelowY = wy + wh + labelGap;
        var lblSlots = best.below
            ? [
                { y: lblAboveY, rank: 0 },
                { y: lblBelowY, rank: 1 },
                { y: best.ty + tbH + 4, rank: 2 },
                { y: best.ty - lblH - 4, rank: 2.2 }
            ]
            : [
                { y: lblBelowY, rank: 0 },
                { y: lblAboveY, rank: 1 },
                { y: best.ty - lblH - 4, rank: 2 },
                { y: best.ty + tbH + 4, rank: 2.2 }
            ];
        for (var lsi = 0; lsi < lblSlots.length; ++lsi) {
            var lSlot = lblSlots[lsi];
            var lxs = _dedupeNumbers([
                clampXInner(wcx - lblW * 0.5, lblW),
                clampXInner(wx, lblW),
                clampXInner(wx + ww - lblW, lblW)
            ].concat(xCandidatesForBand(lSlot.y, lblH, lblW, true)));
            for (var lxi = 0; lxi < lxs.length; ++lxi)
                tryLabel(lxs[lxi], lSlot.y, lSlot.rank + (lxi === 0 ? 0 : 0.25));
            var lxsCorner = [];
            pushCornerClearX(lxsCorner, lSlot.y, lblH, lblW, margin);
            pushCornerClearX(lxsCorner, lSlot.y, lblH, lblW, 0);
            lxsCorner = _dedupeNumbers(lxsCorner);
            for (var lci = 0; lci < lxsCorner.length; ++lci)
                tryLabel(lxsCorner[lci], lSlot.y, lSlot.rank + 0.5);
        }
        // Side slots for label
        var lblRightX = clampXInner(wx + ww + labelGap, lblW);
        var lblLeftX = clampXInner(wx - labelGap - lblW, lblW);
        var lblRightYs = yCandidatesForBand(lblRightX, lblW, lblH, true);
        for (var lry = 0; lry < lblRightYs.length; ++lry)
            tryLabel(lblRightX, lblRightYs[lry], 3.0 + (lry === 0 ? 0 : 0.1));
        var lblLeftYs = yCandidatesForBand(lblLeftX, lblW, lblH, true);
        for (var lly = 0; lly < lblLeftYs.length; ++lly)
            tryLabel(lblLeftX, lblLeftYs[lly], 3.2 + (lly === 0 ? 0 : 0.1));
        // Inside widget fallback for label
        var insideLblYs = _dedupeNumbers([
            clampYInner(wy + 6, lblH),
            clampYInner(wy + wh - lblH - 6, lblH)
        ]);
        for (var ili = 0; ili < insideLblYs.length; ++ili) {
            var ilxs = xCandidatesForBand(insideLblYs[ili], lblH, lblW, false);
            for (var ilx = 0; ilx < ilxs.length; ++ilx)
                tryLabel(ilxs[ilx], insideLblYs[ili], 4.0 + ili * 0.1);
        }
        if (bestLbl) {
            labelX = bestLbl.x;
            labelY = bestLbl.y;
        }
    }

    var toolbarInBounds = best.tx >= safeLeft - 0.5 && best.ty >= safeTop - 0.5
        && best.tx + tbW <= safeRight + 0.5 && best.ty + tbH <= safeBottom + 0.5;
    var popoverInBounds = !popVisible || (best.px >= safeLeft - 0.5 && best.py >= safeTop - 0.5
        && best.px + popW <= safeRight + 0.5 && best.py + popH <= safeBottom + 0.5);

    return {
        widgetX: wx,
        widgetY: wy,
        below: best.below,
        placement: best.side,
        toolbarX: best.tx,
        toolbarY: best.ty,
        popoverX: best.px,
        popoverY: best.py,
        labelX: labelX,
        labelY: labelY,
        inBounds: toolbarInBounds && popoverInBounds,
        edgeClear: best.hardOverlap <= 0.25 && best.oob <= 0.25,
        popoverAttached: !popVisible || (best.popDetached || 0) <= 0.25,
        edgeOverlapArea: best.hardOverlap
    };
}
