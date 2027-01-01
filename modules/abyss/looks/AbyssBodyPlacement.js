.pragma library
// Smart Abyss Popup & Surface Yielding Allocator.
//
// Resolution hierarchy for every open participant:
//   0. Pre-pass cooperative negotiation: heavy overlays (`cooperativeShrink: true`)
//      and perpendicular sidebars (`cooperativePeer: true`) share available width/height
//      above their readable minimums before either side is evicted.
//   1. Exact requested anchor at full size (`inward = minimumInward`, `lateralShift = 0`).
//   2. Bounded tangential lateral shift along the same Screen Edge (`|shift| <= maxLateralShift`)
//      at full size before shrinking or stacking inward.
//   3. Readable reflow/shrinking at `inward = minimumInward` (center first, then bounded shift).
//   4. Pyramid inward stacking (same-edge peers first, then cross-edge) with priority strictly
//      outranking resting area so explicit/pinned/typing surfaces beat hover-only peers.
//   5. Clean eviction (`visible: false, evicted: true`) when readable minima cannot fit.
//
// External blockers (e.g. Alis-Companion TalkCloud / Pocket) participate in collision avoidance
// whenever their priority >= the candidate request's priority.

function _number(value, fallback) {
    var number = Number(value);
    return Number.isFinite(number) ? number : fallback;
}
function _dedupeSteps(values) {
    return values.filter(function(value, index, list) {
        return list.findIndex(function(other) { return Math.abs(other - value) < .5; }) === index;
    });
}
function _steps(full, minimum, extra) {
    full = Math.max(0, _number(full, 0));
    minimum = Math.max(0, Math.min(full, _number(minimum, full)));
    if (full <= 0) return [0];
    var values = [full, Math.max(minimum, full * .88),
        Math.max(minimum, full * .74), minimum];
    (extra || []).forEach(function(v) {
        var n = _number(v, NaN);
        if (Number.isFinite(n) && n >= minimum - .01 && n <= full + .01)
            values.push(Math.max(minimum, Math.min(full, n)));
    });
    values.sort(function(a, b) { return b - a; });
    return _dedupeSteps(values);
}
function _paddingFor(request) {
    var record = request.record, edge = record.edge;
    var horizontal = edge === "top" || edge === "bottom";
    var fullContentSpan = horizontal ? record.content.width : record.content.height;
    var inferredPadding = Math.max(0, (record.span - fullContentSpan) / 2);
    return Math.max(0, _number(request.padding, inferredPadding));
}
function _insetsFor(request, fallback) {
    return (request && request.edgeInsets) ? request.edgeInsets : fallback;
}
function _pairGap(request, other, baseGap, softness) {
    var reqModal = request && request.intent === "modal";
    var otherModal = other && other.isModal === true;
    if (!reqModal && !otherModal) {
        var reqFloat = request && request.floatingPopup === true;
        var otherFloat = other && other.floatingPopup === true;
        if (reqFloat || otherFloat) {
            var fReqPad = request ? _paddingFor(request) : 0;
            var fOtherPad = Math.max(0, _number(other && other.padding, 0));
            return Math.max(baseGap, fReqPad + fOtherPad + 8);
        }
        return baseGap;
    }
    var reqPad = request ? _paddingFor(request) : 0;
    var otherPad = Math.max(0, _number(other && other.padding, 0));
    var surfaceGap = Math.max(baseGap, _number(softness, 24) + 8);
    return Math.max(baseGap, reqPad + otherPad + surfaceGap);
}
function _maxLateralShift(request, fullSpan) {
    if (request.allowLateralShift === false) return 0;
    if (request.maxLateralShift !== undefined && request.maxLateralShift !== null)
        return Math.max(0, _number(request.maxLateralShift, 0));
    if (request.allowLateralShift === true)
        return Math.min(240, Math.max(120, fullSpan * 0.6));
    return 0;
}
function _blockerFitSteps(request, fullSpan, fullDepth, minSpan, minDepth, accepted, baseGap, width, height, insets, softness) {
    var extraSpans = [], extraDepths = [];
    if (!request || !request.record)
        return {spans: extraSpans, depths: extraDepths};
    var record = request.record, edge = record.edge;
    var reqInsets = _insetsFor(request, insets);
    var horizontal = edge === "top" || edge === "bottom";
    var padding = _paddingFor(request);
    var anchorCenter = record.along + record.span / 2;
    var minimumInward = Math.max(0, _number(request.minimumInward, 0));
    var oppositeClearance = Math.max(0, _number(request.oppositeClearance, 0));
    if (minimumInward > 0 || oppositeClearance > 0) {
        var viewportFitDepth = (horizontal
            ? height - reqInsets.top - reqInsets.bottom
            : width - reqInsets.left - reqInsets.right) - minimumInward - oppositeClearance;
        if (viewportFitDepth >= minDepth && viewportFitDepth <= fullDepth) {
            extraDepths.push(viewportFitDepth);
            if (request.preserveAspect === true && fullDepth > 0)
                extraSpans.push(Math.max(minSpan, Math.min(fullSpan, fullSpan * (viewportFitDepth / fullDepth))));
        }
    }
    if (!accepted || !accepted.length)
        return {spans: extraSpans, depths: extraDepths};
    accepted.forEach(function(other) {
        var gap = _pairGap(request, other, baseGap, softness);
        var maxContentDepth;
        if (horizontal) {
            maxContentDepth = edge === "top"
                ? other.y - gap - (reqInsets.top + padding + minimumInward)
                : (height - reqInsets.bottom - padding - minimumInward) - (other.y + other.height + gap);
        } else {
            maxContentDepth = edge === "left"
                ? other.x - gap - (reqInsets.left + padding + minimumInward)
                : (width - reqInsets.right - padding - minimumInward) - (other.x + other.width + gap);
        }
        var fitDepth = maxContentDepth + 2 * padding;
        if (fitDepth >= minDepth && fitDepth <= fullDepth) {
            extraDepths.push(fitDepth);
            if (request.preserveAspect === true && fullDepth > 0)
                extraSpans.push(Math.max(minSpan, Math.min(fullSpan, fullSpan * (fitDepth / fullDepth))));
        }
        if (request.allowInward !== false && other.edge === edge) {
            var tierShift = horizontal
                ? (edge === "top"
                    ? (other.y + other.height + gap) - (reqInsets.top + padding)
                    : (height - reqInsets.bottom - padding) - (other.y - gap))
                : (edge === "left"
                    ? (other.x + other.width + gap) - (reqInsets.left + padding)
                    : (width - reqInsets.right - padding) - (other.x - gap));
            if (tierShift > minimumInward) {
                var axisBudget = horizontal
                    ? (height - reqInsets.top - reqInsets.bottom)
                    : (width - reqInsets.left - reqInsets.right);
                var tierFitDepth = axisBudget - tierShift + (oppositeClearance > 0 ? -oppositeClearance : padding);
                if (tierFitDepth >= minDepth && tierFitDepth <= fullDepth) {
                    extraDepths.push(tierFitDepth);
                    if (request.preserveAspect === true && fullDepth > 0)
                        extraSpans.push(Math.max(minSpan, Math.min(fullSpan, fullSpan * (tierFitDepth / fullDepth))));
                }
            }
        }
        var otherStart = horizontal ? other.x : other.y;
        var otherEnd = otherStart + (horizontal ? other.width : other.height);
        if (otherEnd + gap <= anchorCenter) {
            var fitSpanBefore = 2 * ((anchorCenter - (otherEnd + gap)) + padding);
            if (fitSpanBefore >= minSpan && fitSpanBefore <= fullSpan)
                extraSpans.push(fitSpanBefore);
        }
        if (otherStart - gap >= anchorCenter) {
            var fitSpanAfter = 2 * (((otherStart - gap) - anchorCenter) + padding);
            if (fitSpanAfter >= minSpan && fitSpanAfter <= fullSpan)
                extraSpans.push(fitSpanAfter);
        }
        var maxShift = _maxLateralShift(request, fullSpan);
        if (other.edge && (request.allowPerpendicularShift === true || maxShift > .5)) {
            var otherH = other.edge === "top" || other.edge === "bottom";
            if (otherH !== horizontal) {
                var axisFirst = horizontal ? reqInsets.left : reqInsets.top;
                var axisLast = horizontal ? (width - reqInsets.right) : (height - reqInsets.bottom);
                var availAfter = axisLast - (otherEnd + gap);
                if (availAfter > 0) {
                    var oneSideAfter = availAfter;
                    if (request.allowPerpendicularShift !== true)
                        oneSideAfter = Math.min(oneSideAfter, 2 * ((anchorCenter + maxShift) - (otherEnd + gap - padding)));
                    if (oneSideAfter >= minSpan && oneSideAfter <= fullSpan)
                        extraSpans.push(oneSideAfter);
                }
                var availBefore = (otherStart - gap) - axisFirst;
                if (availBefore > 0) {
                    var oneSideBefore = availBefore;
                    if (request.allowPerpendicularShift !== true)
                        oneSideBefore = Math.min(oneSideBefore, 2 * ((otherStart - gap + padding) - (anchorCenter - maxShift)));
                    if (oneSideBefore >= minSpan && oneSideBefore <= fullSpan)
                        extraSpans.push(oneSideBefore);
                }
            }
        }
    });
    return {spans: extraSpans, depths: extraDepths};
}
function _candidateSizes(fullSpan, fullDepth, minSpan, minDepth, extraSpans, extraDepths, preserveAspect) {
    var spans = _steps(fullSpan, minSpan, extraSpans), depths = _steps(fullDepth, minDepth, extraDepths);
    var result = [];
    spans.forEach(function(span) {
        depths.forEach(function(depth) {
            var spanRatio = fullSpan > 0 ? span / fullSpan : 1;
            var depthRatio = fullDepth > 0 ? depth / fullDepth : 1;
            var aspectPenalty = preserveAspect === true ? Math.abs(spanRatio - depthRatio) * .35 : 0;
            result.push({span: span, depth: depth,
                cost: (1 - spanRatio) + (1 - depthRatio) + aspectPenalty});
        });
    });
    result.sort(function(a, b) {
        return a.cost - b.cost || (b.span * b.depth) - (a.span * a.depth);
    });
    return result;
}
function _contentRect(request, span, depth, inward, width, height, insets, lateralShift) {
    var record = request.record, edge = record.edge;
    var reqInsets = _insetsFor(request, insets);
    var horizontal = edge === "top" || edge === "bottom";
    var padding = _paddingFor(request);
    var alongPadding = Math.min(padding, span / 2);
    var crossPadding = Math.min(padding, depth / 2);
    var anchorCenter = record.along + record.span / 2 + _number(lateralShift, 0);
    var along = anchorCenter - span / 2;
    var contentSpan = Math.max(0, span - 2 * alongPadding);
    var contentDepth = Math.max(0, depth - 2 * crossPadding);
    var x, y;
    if (horizontal) {
        x = along + alongPadding;
        y = edge === "top"
            ? reqInsets.top + crossPadding + inward
            : height - reqInsets.bottom - depth + crossPadding - inward;
        return {x: x, y: y, width: contentSpan, height: contentDepth};
    }
    x = edge === "left"
        ? reqInsets.left + crossPadding + inward
        : width - reqInsets.right - depth + crossPadding - inward;
    y = along + alongPadding;
    return {x: x, y: y, width: contentDepth, height: contentSpan};
}
function _within(rect, width, height, insets, request) {
    var reqInsets = _insetsFor(request, insets);
    return rect.width > 0 && rect.height > 0
        && rect.x >= reqInsets.left - .01 && rect.y >= reqInsets.top - .01
        && rect.x + rect.width <= width - reqInsets.right + .01
        && rect.y + rect.height <= height - reqInsets.bottom + .01;
}
function _withinOpposite(rect, request, depth, width, height, insets) {
    var oppositeClearance = Math.max(0, _number(request && request.oppositeClearance, 0));
    if (oppositeClearance <= 0) return true;
    var reqInsets = _insetsFor(request, insets);
    var record = request.record, edge = record.edge;
    var padding = _paddingFor(request);
    var crossPadding = Math.min(padding, depth / 2);
    if (edge === "top")
        return rect.y + rect.height + crossPadding <= height - reqInsets.bottom - oppositeClearance + .01;
    if (edge === "bottom")
        return rect.y - crossPadding >= reqInsets.top + oppositeClearance - .01;
    if (edge === "left")
        return rect.x + rect.width + crossPadding <= width - reqInsets.right - oppositeClearance + .01;
    if (edge === "right")
        return rect.x - crossPadding >= reqInsets.left + oppositeClearance - .01;
    return true;
}
function _collides(rect, accepted, baseGap, request, softness) {
    return accepted.some(function(other) {
        var gap = _pairGap(request, other, baseGap, softness);
        return rect.x < other.x + other.width + gap - 1e-4
            && rect.x + rect.width + gap > other.x + 1e-4
            && rect.y < other.y + other.height + gap - 1e-4
            && rect.y + rect.height + gap > other.y + 1e-4;
    });
}
function _hasSameEdgeCollision(rect, accepted, baseGap, request, softness) {
    var edge = request && request.record ? request.record.edge : "";
    if (!edge) return false;
    return accepted.some(function(other) {
        if (!other || other.edge !== edge) return false;
        var gap = _pairGap(request, other, baseGap, softness);
        return rect.x < other.x + other.width + gap - 1e-4
            && rect.x + rect.width + gap > other.x + 1e-4
            && rect.y < other.y + other.height + gap - 1e-4
            && rect.y + rect.height + gap > other.y + 1e-4;
    });
}
function _isPyramidInwardCandidate(request) {
    return Boolean(request && request.stackPolicy === "pyramid"
        && request.floatingPopup !== true
        && request.allowInward !== false);
}
function _hasSameEdgeSurfaceCollision(rect, accepted, baseGap, request, softness) {
    var edge = request && request.record ? request.record.edge : "";
    if (!edge) return false;
    return accepted.some(function(other) {
        if (!other || other.edge !== edge || other.detachedIslandPopup === true)
            return false;
        var gap = _pairGap(request, other, baseGap, softness);
        return rect.x < other.x + other.width + gap - 1e-4
            && rect.x + rect.width + gap > other.x + 1e-4
            && rect.y < other.y + other.height + gap - 1e-4
            && rect.y + rect.height + gap > other.y + 1e-4;
    });
}
// Returns true when `rect` collides with a same-edge Screen Edge body in the
// same Pyramid column (shared joined corner, either tangent center inside the
// peer's interval, or >= 50% overlap of the narrower body's tangent span).
// Those peers must stack inward as a Pyramid before wide lateral shifting.
function _hasSameEdgePyramidColumnCollision(request, rect, accepted, baseGap, softness) {
    var edge = request && request.record ? request.record.edge : "";
    if (!edge) return false;
    var horizontal = edge === "top" || edge === "bottom";
    var bStart = horizontal ? rect.x : rect.y;
    var bLen = horizontal ? rect.width : rect.height;
    var bEnd = bStart + bLen;
    var bCenter = bStart + bLen * 0.5;
    var reqJoin = String(request.joinedEdge || "");
    return accepted.some(function(other) {
        if (!other || other.edge !== edge || other.detachedIslandPopup === true)
            return false;
        var gap = _pairGap(request, other, baseGap, softness);
        if (!(rect.x < other.x + other.width + gap - 1e-4
                && rect.x + rect.width + gap > other.x + 1e-4
                && rect.y < other.y + other.height + gap - 1e-4
                && rect.y + rect.height + gap > other.y + 1e-4))
            return false;
        var oStart = horizontal ? other.x : other.y;
        var oLen = horizontal ? other.width : other.height;
        var oEnd = oStart + oLen;
        var oCenter = oStart + oLen * 0.5;
        if (reqJoin && other.joinedEdge && reqJoin === other.joinedEdge)
            return true;
        if ((bCenter >= oStart - 1e-4 && bCenter <= oEnd + 1e-4)
                || (oCenter >= bStart - 1e-4 && oCenter <= bEnd + 1e-4))
            return true;
        var overlap = Math.min(bEnd, oEnd) - Math.max(bStart, oStart);
        var minLen = Math.max(1, Math.min(bLen, oLen));
        return overlap >= minLen * 0.5 - 1e-4;
    });
}
// Returns true when `rect` at an inward tier (> minimumInward) collides with
// adjacent same-edge peer(s) that do not share its joined corner and either
// would leave it overhanging empty space (< 85% coverage) at a deeper tier OR
// are offset away from the peer's center so tucking alongside the peer on this
// tier (backed by tier-1 upper support) forms a tighter Pyramid without a
// superfluous extra column.
function _canTuckBesideTierPeer(request, rect, accepted, baseGap, softness) {
    var edge = request && request.record ? request.record.edge : "";
    if (!edge) return false;
    var horizontal = edge === "top" || edge === "bottom";
    var bStart = horizontal ? rect.x : rect.y;
    var bLen = Math.max(1, horizontal ? rect.width : rect.height);
    var bEnd = bStart + bLen;
    var bCenter = bStart + bLen * 0.5;
    var reqJoin = String(request.joinedEdge || "");
    var clipped = [];
    var hitCount = 0;
    var allOffCenter = true;
    for (var i = 0; i < accepted.length; i++) {
        var other = accepted[i];
        if (!other || other.edge !== edge || other.detachedIslandPopup === true || other.floatingPopup === true)
            continue;
        var gap = _pairGap(request, other, baseGap, softness);
        if (!(rect.x < other.x + other.width + gap - 1e-4
                && rect.x + rect.width + gap > other.x + 1e-4
                && rect.y < other.y + other.height + gap - 1e-4
                && rect.y + rect.height + gap > other.y + 1e-4))
            continue;
        hitCount++;
        if (reqJoin && other.joinedEdge && reqJoin === other.joinedEdge)
            return false;
        var oStart = horizontal ? other.x : other.y;
        var oLen = Math.max(1, horizontal ? other.width : other.height);
        if (bLen > oLen + 0.5)
            return false;
        var oEnd = oStart + oLen;
        var oCenter = oStart + oLen * 0.5;
        if (Math.abs(bCenter - oCenter) < oLen * 0.2 - 0.5)
            allOffCenter = false;
        var s = Math.max(bStart, oStart);
        var e = Math.min(bEnd, oEnd);
        if (e > s + 0.5)
            clipped.push({start: s, end: e});
    }
    if (hitCount === 0) return false;
    if (!clipped.length) return true;
    clipped.sort(function(a, b) { return a.start - b.start; });
    var covered = 0, curS = clipped[0].start, curE = clipped[0].end;
    for (var j = 1; j < clipped.length; j++) {
        if (clipped[j].start <= curE) {
            if (clipped[j].end > curE) curE = clipped[j].end;
        } else {
            covered += (curE - curS);
            curS = clipped[j].start;
            curE = clipped[j].end;
        }
    }
    covered += (curE - curS);
    return covered < bLen * 0.85 - 0.5 || allOffCenter;
}
// Returns true when an attached (non-floating) Screen Edge body placed at an
// inward tier > minimumInward has direct same-edge upper-tier support covering
// >= 85% of its tangent span, preventing a hanging empty SDF pillar over open
// desktop (and preventing its extruded stalk from piercing adjacent outer peers).
function _hasUpperTierSupport(request, rect, blockers, baseGap, softness) {
    var edge = request && request.record ? request.record.edge : "";
    if (!edge) return false;
    var horizontal = edge === "top" || edge === "bottom";
    var reverse = edge === "bottom" || edge === "right";
    var tStart = horizontal ? rect.x : rect.y;
    var tLen = Math.max(1, horizontal ? rect.width : rect.height);
    var tEnd = tStart + tLen;
    var rectOuter = horizontal
        ? (reverse ? rect.y + rect.height : rect.y)
        : (reverse ? rect.x + rect.width : rect.x);
    var clipped = [];
    for (var i = 0; i < blockers.length; i++) {
        var other = blockers[i];
        if (!other || other.edge !== edge || other.detachedIslandPopup === true || other.floatingPopup === true)
            continue;
        var otherInner = horizontal
            ? (reverse ? other.y : other.y + other.height)
            : (reverse ? other.x : other.x + other.width);
        var dist = reverse ? (otherInner - rectOuter) : (rectOuter - otherInner);
        var pairGap = _pairGap(request, other, baseGap, softness);
        if (dist < -1 || dist > pairGap + 2)
            continue;
        var oStart = horizontal ? other.x : other.y;
        var oEnd = oStart + (horizontal ? other.width : other.height);
        var s = Math.max(tStart, oStart);
        var e = Math.min(tEnd, oEnd);
        if (e > s + 0.5)
            clipped.push({start: s, end: e});
    }
    if (!clipped.length) return false;
    clipped.sort(function(a, b) { return a.start - b.start; });
    var covered = 0, curS = clipped[0].start, curE = clipped[0].end;
    for (var j = 1; j < clipped.length; j++) {
        if (clipped[j].start <= curE) {
            if (clipped[j].end > curE) curE = clipped[j].end;
        } else {
            covered += (curE - curS);
            curS = clipped[j].start;
            curE = clipped[j].end;
        }
    }
    covered += (curE - curS);
    return covered >= tLen * 0.85 - 0.5;
}
function _lateralShifts(request, span, depth, inward, blockers, baseGap, width, height, insets, maxShift, softness) {
    if (!(maxShift > .5)) return [];
    var base = _contentRect(request, span, depth, inward, width, height, insets, 0);
    var edge = request.record.edge;
    var reqInsets = _insetsFor(request, insets);
    var horizontal = edge === "top" || edge === "bottom";
    var minBound = horizontal ? reqInsets.left : reqInsets.top;
    var maxBound = horizontal ? (width - reqInsets.right) : (height - reqInsets.bottom);
    var baseStart = horizontal ? base.x : base.y;
    var baseLen = horizontal ? base.width : base.height;
    var baseEnd = baseStart + baseLen;
    var baseCrossStart = horizontal ? base.y : base.x;
    var baseCrossEnd = baseCrossStart + (horizontal ? base.height : base.width);
    var reverse = edge === "bottom" || edge === "right";
    var minimumInward = Math.max(0, _number(request.minimumInward, 0));
    var rectOuter = horizontal
        ? (reverse ? base.y + base.height : base.y)
        : (reverse ? base.x + base.width : base.x);
    var allowSupportFlush = inward > minimumInward + 0.5 && !request.floatingPopup;
    var raw = [];
    // Include viewport edge clamp shifts if base slightly overhangs a screen edge
    if (baseStart < minBound - .01) raw.push(minBound - baseStart);
    if (baseEnd > maxBound + .01) raw.push(maxBound - baseEnd);
    blockers.forEach(function(other) {
        var gap = _pairGap(request, other, baseGap, softness);
        var oStart = horizontal ? other.x : other.y;
        var oEnd = oStart + (horizontal ? other.width : other.height);
        if (allowSupportFlush && other && other.edge === edge
                && !other.floatingPopup && !other.detachedIslandPopup) {
            var otherInner = horizontal
                ? (reverse ? other.y : other.y + other.height)
                : (reverse ? other.x : other.x + other.width);
            var dist = reverse ? (otherInner - rectOuter) : (rectOuter - otherInner);
            if (dist >= -1 && dist <= gap + 2) {
                raw.push(oStart - baseStart);
                raw.push(oEnd - baseEnd);
                raw.push((oStart + oEnd - baseLen) * 0.5 - baseStart);
            }
        }
        var oCrossStart = horizontal ? other.y : other.x;
        var oCrossEnd = oCrossStart + (horizontal ? other.height : other.width);
        if (baseCrossStart >= oCrossEnd + gap || baseCrossEnd + gap <= oCrossStart)
            return;
        raw.push((oStart - gap) - baseEnd);
        raw.push((oEnd + gap) - baseStart);
    });
    var filtered = raw.filter(function(s) {
        return Number.isFinite(s) && Math.abs(s) > .5 && Math.abs(s) <= maxShift + .01;
    });
    var deduped = _dedupeSteps(filtered);
    deduped.sort(function(a, b) {
        var d = Math.abs(a) - Math.abs(b);
        return Math.abs(d) > .25 ? d : a - b;
    });
    return deduped;
}
function _perpendicularBlockersOnly(request, span, depth, inward, blockers, baseGap, width, height, insets, softness) {
    var rect = _contentRect(request, span, depth, inward, width, height, insets, 0);
    var edge = request.record.edge;
    var horizontal = edge === "top" || edge === "bottom";
    var hitAny = false;
    for (var i = 0; i < blockers.length; i++) {
        var other = blockers[i];
        var gap = _pairGap(request, other, baseGap, softness);
        if (rect.x < other.x + other.width + gap - 1e-4
                && rect.x + rect.width + gap > other.x + 1e-4
                && rect.y < other.y + other.height + gap - 1e-4
                && rect.y + rect.height + gap > other.y + 1e-4) {
            hitAny = true;
            if (!other.edge) return false;
            var otherH = other.edge === "top" || other.edge === "bottom";
            if (otherH === horizontal) return false;
        }
    }
    return hitAny;
}
function _withinPanelAxis(request, span, shift, width, height, insets) {
    var edge = request.record.edge;
    var reqInsets = _insetsFor(request, insets);
    var horizontal = edge === "top" || edge === "bottom";
    var first = horizontal ? reqInsets.left : reqInsets.top;
    var last = horizontal ? (width - reqInsets.right) : (height - reqInsets.bottom);
    var pad = _paddingFor(request);
    var je = String(request.joinedEdge || "");
    var firstPad = (horizontal ? je === "left" : je === "top") ? 0 : pad;
    var lastPad = (horizontal ? je === "right" : je === "bottom") ? 0 : pad;
    var along = (request.record.along + request.record.span / 2 + _number(shift, 0)) - span / 2;
    return along >= first + firstPad - .01 && along + span <= last - lastPad + .01;
}
function _isDetachedIslandPopup(request) {
    return Boolean(request && request.floatingPopup === true && request.allowInward === false);
}
function _tiers(request, span, depth, accepted, baseGap, width, height, insets, sameEdgeOnly, softness) {
    var base = _contentRect(request, span, depth, 0, width, height, insets, 0);
    var edge = request.record.edge;
    var horizontal = edge === "top" || edge === "bottom";
    var reverse = edge === "bottom" || edge === "right";
    var minimumInward = Math.max(0, _number(request.minimumInward, 0));
    var tiers = [minimumInward];
    if (request.allowInward === false) return tiers;
    accepted.forEach(function(other) {
        if (sameEdgeOnly && other.edge && other.edge !== edge)
            return;
        // Detached Island popups never form a Pyramid base under a Screen Edge
        // surface; stacking an attached Screen Edge body inward beneath a
        // floating Island popup stretches an unwanted SDF stalk across the gap.
        if (!request.floatingPopup && other.detachedIslandPopup === true)
            return;
        var gap = _pairGap(request, other, baseGap, softness);
        var baseAlongStart = horizontal ? base.x : base.y;
        var baseAlongEnd = baseAlongStart + (horizontal ? base.width : base.height);
        var otherAlongStart = horizontal ? other.x : other.y;
        var otherAlongEnd = otherAlongStart + (horizontal ? other.width : other.height);
        if (baseAlongStart >= otherAlongEnd + gap || baseAlongEnd + gap <= otherAlongStart)
            return;
        var baseCrossStart = horizontal ? base.y : base.x;
        var baseCrossEnd = baseCrossStart + (horizontal ? base.height : base.width);
        var otherCrossStart = horizontal ? other.y : other.x;
        var otherCrossEnd = otherCrossStart + (horizontal ? other.height : other.width);
        var tier = reverse
            ? baseCrossEnd - otherCrossStart + gap
            : otherCrossEnd - baseCrossStart + gap;
        if (tier > minimumInward) tiers.push(tier);
    });
    return tiers.filter(function(value, index, list) {
        return list.findIndex(function(other) { return Math.abs(other - value) < .5; }) === index;
    }).sort(function(a, b) { return a - b; });
}
function _pyramidDescriptor(request) {
    var record = request?.record;
    if (!record) return null;
    var horizontal = record.edge === "top" || record.edge === "bottom";
    var content = record.content || {};
    var start = horizontal
        ? _number(content.x, _number(record.along, 0))
        : _number(content.y, _number(record.along, 0));
    var extent = horizontal
        ? _number(content.width, _number(record.span, 0))
        : _number(content.height, _number(record.span, 0));
    extent = Math.max(0, extent);
    return {
        edge: String(record.edge || ""),
        tangentStart: start,
        tangentEnd: start + extent,
        proximity: Math.max(0, _number(request?.stackProximity, 24))
    };
}
function _pyramidDescriptorGap(a, b) {
    if (!a || !b || a.edge !== b.edge) return Infinity;
    if (a.tangentEnd < b.tangentStart)
        return b.tangentStart - a.tangentEnd;
    if (b.tangentEnd < a.tangentStart)
        return a.tangentStart - b.tangentEnd;
    return 0;
}
function _pyramidDescriptorsRelated(a,b) {
    if (!a || !b || a.edge !== b.edge) return false;
    return _pyramidDescriptorGap(a, b)
        <= Math.max(_number(a.proximity, 24), _number(b.proximity, 24));
}
function _samePyramidNeighborhood(a,b) {
    // Only same-intent Pyramid peers reorder by resting area (keeping Recording +
    // Notification Pyramid contour intact while explicit/pinned/typing surfaces
    // strictly outrank hover-only peers).
    return a?.stackPolicy === "pyramid"
        && b?.stackPolicy === "pyramid"
        && !a?.floatingPopup
        && !b?.floatingPopup
        && (a.intentWeight || 0) === (b.intentWeight || 0)
        && _pyramidDescriptorsRelated(
            _pyramidDescriptor(a), _pyramidDescriptor(b));
}
function _requestedArea(request) {
    var record = request?.record;
    if (!record) return 0;
    return Math.max(0, _number(record.span, 0))
        * Math.max(0, _number(record.targetDepth, record.depth || 0));
}
function _legacyCompare(a, b) {
    var aIsland = _isDetachedIslandPopup(a) ? 1 : 0;
    var bIsland = _isDetachedIslandPopup(b) ? 1 : 0;
    return (b.priority || 0) - (a.priority || 0)
        || (b.intentWeight || 0) - (a.intentWeight || 0)
        || (aIsland - bIsland)
        || (b.order || 0) - (a.order || 0)
        || String(a.id).localeCompare(String(b.id));
}
function _orderedRequests(requests) {
    var ordered = Array.from(requests || []).filter(function(request) {
        return request && request.open && request.record;
    }).sort(_legacyCompare);
    if (ordered.length < 2) return ordered;
    var parent = ordered.map(function(_, index) { return index; });
    function find(index) {
        while (parent[index] !== index) {
            parent[index] = parent[parent[index]];
            index = parent[index];
        }
        return index;
    }
    function join(first, second) {
        var a = find(first), b = find(second);
        if (a !== b) parent[b] = a;
    }
    for (var i = 0; i < ordered.length; i++) {
        for (var j = i + 1; j < ordered.length; j++) {
            if (_samePyramidNeighborhood(ordered[i], ordered[j]))
                join(i, j);
        }
    }
    var groups = {};
    for (var index = 0; index < ordered.length; index++) {
        var key = String(find(index));
        if (!groups[key]) groups[key] = [];
        groups[key].push(index);
    }
    Object.keys(groups).forEach(function(key) {
        var slots = groups[key];
        if (slots.length < 2) return;
        var members = slots.map(function(index) { return ordered[index]; });
        members.sort(function(a, b) {
            var intentDelta = (b.intentWeight || 0) - (a.intentWeight || 0);
            if (intentDelta !== 0) return intentDelta;
            var areaDelta = _requestedArea(b)-_requestedArea(a);
            return Math.abs(areaDelta) > .5 ? areaDelta : _legacyCompare(a, b);
        });
        for (var n = 0; n < slots.length; n++)
            ordered[slots[n]] = members[n];
    });
    return ordered;
}

function _normalizeExternalBlockers(externalBlockers) {
    if (!externalBlockers || typeof externalBlockers.length !== "number" || !externalBlockers.length) return [];
    var out = [];
    for (var i = 0; i < externalBlockers.length; i++) {
        var b = externalBlockers[i];
        if (!b || typeof b !== "object") continue;
        var w = Math.max(0, _number(b.width, 0));
        var h = Math.max(0, _number(b.height, 0));
        if (w <= 0 || h <= 0) continue;
        out.push({
            x: _number(b.x, 0),
            y: _number(b.y, 0),
            width: w,
            height: h,
            edge: String(b.edge || ""),
            priority: _number(b.priority, 1),
            intentWeight: _number(b.intentWeight, 0),
            isExternal: true
        });
    }
    return out;
}

function _activeExternalBlockersFor(request, extBlockers) {
    if (!extBlockers || !extBlockers.length) return [];
    var reqPrio = _number(request && request.priority, 0);
    var reqIntent = _number(request && request.intentWeight, 0);
    return extBlockers.filter(function(b) {
        return b.priority > reqPrio || (b.priority === reqPrio && b.intentWeight >= reqIntent);
    });
}

// Pre-pass cooperative shrinking (A1): when an open heavy overlay (`cooperativeShrink: true`)
// collides laterally with one or two perpendicular sidebars (`cooperativePeer: true`),
// cooperatively size both within their readable minimums so they coexist cleanly instead of
// crushing sidebars or prematurely evicting.
function _negotiateCooperative(ordered, width, height, insets, gap, extBlockers, softness) {
    var empty = { overlayId: "", entries: {} };
    var overrides = {};
    var overlay = ordered.find(function(r) { return r.cooperativeShrink === true; });
    if (!overlay || !overlay.record) return empty;

    var ovEdge = overlay.record.edge;
    var ovInsets = _insetsFor(overlay, insets);
    var ovHorizontal = ovEdge === "top" || ovEdge === "bottom";
    var startEdge = ovHorizontal ? "left" : "top";
    var endEdge = ovHorizontal ? "right" : "bottom";
    var ovMinInward = Math.max(0, _number(overlay.minimumInward, 0));
    var ovFullSpan = Math.max(0, _number(overlay.record.span, 0));
    var ovFullDepth = Math.max(0, _number(overlay.record.targetDepth, overlay.record.depth || 0));
    var ovMinSpan = Math.max(0, Math.min(ovFullSpan, _number(overlay.minSpan, ovFullSpan)));
    var ovPad = _paddingFor(overlay);
    var ovBase = _contentRect(overlay, ovFullSpan, ovFullDepth, ovMinInward, width, height, ovInsets, 0);

    var peers = ordered.filter(function(r) {
        if (r.id === overlay.id || r.cooperativePeer !== true || !r.record) return false;
        var pe = r.record.edge;
        if (pe !== startEdge && pe !== endEdge) return false;
        var pDepth = Math.max(0, _number(r.record.targetDepth, r.record.depth || 0));
        var pMinDepth = Math.max(0, Math.min(pDepth, _number(r.minDepth, pDepth)));
        var pSpan = Math.max(0, _number(r.record.span, 0));
        var pInward = Math.max(0, _number(r.minimumInward, 0));
        var pRect = _contentRect(r, pSpan, pDepth, pInward, width, height, insets, 0);
        // Skip peers already blocked at their minimum size by a higher-or-equal external blocker
        var peerExt = _activeExternalBlockersFor(r, extBlockers);
        if (peerExt.length) {
            var pMinRect = _contentRect(r, pSpan, pMinDepth, pInward, width, height, insets, 0);
            if (_collides(pMinRect, peerExt, gap, r, softness)) return false;
        }
        // Only negotiate if the peer actually overlaps the overlay on the overlay's depth axis
        var ovCross0 = ovHorizontal ? ovBase.y : ovBase.x;
        var ovCross1 = ovCross0 + (ovHorizontal ? ovBase.height : ovBase.width);
        var pCross0 = ovHorizontal ? pRect.y : pRect.x;
        var pCross1 = pCross0 + (ovHorizontal ? pRect.height : pRect.width);
        return pCross0 < ovCross1 + gap && pCross1 + gap > ovCross0;
    });
    if (!peers.length) return empty;

    // Pick at most one start-side peer and one end-side peer (highest priority/order first)
    var startPeer = peers.find(function(r) { return r.record.edge === startEdge; }) || null;
    var endPeer = peers.find(function(r) { return r.record.edge === endEdge; }) || null;

    var boundStart = ovHorizontal ? ovInsets.left : ovInsets.top;
    var boundEnd = ovHorizontal ? (width - ovInsets.right) : (height - ovInsets.bottom);
    var usableAxis = Math.max(0, boundEnd - boundStart);

    function solveSet(sp, ep) {
        var spPad = sp ? _paddingFor(sp) : 0;
        var epPad = ep ? _paddingFor(ep) : 0;
        var spInward = sp ? Math.max(0, _number(sp.minimumInward, 0)) : 0;
        var epInward = ep ? Math.max(0, _number(ep.minimumInward, 0)) : 0;
        var spFull = sp ? Math.max(0, _number(sp.record.targetDepth, sp.record.depth || 0)) : 0;
        var spMin = sp ? Math.max(0, Math.min(spFull, _number(sp.minDepth, spFull))) : 0;
        var epFull = ep ? Math.max(0, _number(ep.record.targetDepth, ep.record.depth || 0)) : 0;
        var epMin = ep ? Math.max(0, Math.min(epFull, _number(ep.minDepth, epFull))) : 0;

        // Exact content-axis budget (including any minimumInward offsets on peers):
        // startOccupied = sp ? (spInward + spDepth - spPad + gap) : ovPad
        // endOccupied   = ep ? (epInward + epDepth - epPad + gap) : ovPad
        // ovContentW    = ovSpan - 2 * ovPad
        // Total needed  = startOccupied + (ovSpan - 2*ovPad) + endOccupied <= usableAxis
        var fixedOverhead = (sp ? (spInward - spPad + gap) : ovPad)
            + (ep ? (epInward - epPad + gap) : ovPad) - 2 * ovPad;
        var minTotal = spMin + ovMinSpan + epMin + fixedOverhead;
        if (minTotal > usableAxis + .01) return null;

        var wantTotal = spFull + ovFullSpan + epFull + fixedOverhead;
        var allocStart = spFull, allocOv = ovFullSpan, allocEnd = epFull;
        if (wantTotal > usableAxis + .01) {
            var extra = Math.max(0, usableAxis - minTotal);
            var hStart = Math.max(0, spFull - spMin);
            var hOv = Math.max(0, ovFullSpan - ovMinSpan);
            var hEnd = Math.max(0, epFull - epMin);
            // Weight overlay headroom 1.35x so heavy overlays keep generous room while
            // sidebars stay comfortably above their readable minimums.
            var wStart = hStart, wOv = hOv * 1.35, wEnd = hEnd;
            var wSum = wStart + wOv + wEnd;
            allocStart = spMin;
            allocOv = ovMinSpan;
            allocEnd = epMin;
            if (wSum > 0 && extra > 0) {
                var addStart = Math.min(hStart, extra * (wStart / wSum));
                var addOv = Math.min(hOv, extra * (wOv / wSum));
                var addEnd = Math.min(hEnd, extra * (wEnd / wSum));
                allocStart += addStart;
                allocOv += addOv;
                allocEnd += addEnd;
                // Second pass distributes any capped remainder cleanly
                var leftover = Math.max(0, extra - (addStart + addOv + addEnd));
                if (leftover > .5) {
                    var remStart = Math.max(0, spFull - allocStart);
                    var remOv = Math.max(0, ovFullSpan - allocOv);
                    var remEnd = Math.max(0, epFull - allocEnd);
                    var remSum = remStart + remOv + remEnd;
                    if (remSum > 0) {
                        allocStart += Math.min(remStart, leftover * (remStart / remSum));
                        allocOv += Math.min(remOv, leftover * (remOv / remSum));
                        allocEnd += Math.min(remEnd, leftover * (remEnd / remSum));
                    }
                }
            }
            allocStart = sp ? Math.floor(allocStart) : 0;
            allocEnd = ep ? Math.floor(allocEnd) : 0;
            allocOv = Math.min(ovFullSpan, Math.max(ovMinSpan, Math.floor(usableAxis - fixedOverhead - allocStart - allocEnd)));
        }

        // Compute exact safe tangent slot [slotMinAlong .. slotMaxAlong] for overlay
        var slotContentLeft = boundStart + (sp ? (spInward + allocStart - spPad + gap) : ovPad);
        var slotContentRight = boundEnd - (ep ? (epInward + allocEnd - epPad + gap) : ovPad);
        var ovContentW = Math.max(0, allocOv - 2 * ovPad);
        var minAlong = slotContentLeft - ovPad;
        var maxAlong = Math.max(minAlong, (slotContentRight - ovContentW) - ovPad);
        var idealAlong = (overlay.record.along + ovFullSpan / 2) - allocOv / 2;
        var chosenAlong = Math.max(minAlong, Math.min(maxAlong, idealAlong));

        return {
            sp: sp, ep: ep,
            allocStart: allocStart, allocEnd: allocEnd,
            allocOv: allocOv, chosenAlong: chosenAlong
        };
    }

    var solution = solveSet(startPeer, endPeer);
    if (!solution && startPeer && endPeer) {
        // Both sidebars cannot coexist with the overlay at readable minimums.
        // Prefer the higher-priority (or more recently opened) sidebar; the other falls through to eviction.
        var keepStartFirst = _legacyCompare(startPeer, endPeer) <= 0;
        solution = keepStartFirst
            ? (solveSet(startPeer, null) || solveSet(null, endPeer))
            : (solveSet(null, endPeer) || solveSet(startPeer, null));
    }
    if (!solution) return empty;

    // Only apply overrides if at least one body actually needed adaptation (collision exists at full sizes)
    var needAdaptation = false;
    var checkPeers = [solution.sp, solution.ep].filter(Boolean);
    for (var i = 0; i < checkPeers.length; i++) {
        var p = checkPeers[i];
        var pr = _contentRect(p, _number(p.record.span, 0), _number(p.record.targetDepth, p.record.depth || 0),
            Math.max(0, _number(p.minimumInward, 0)), width, height, insets, 0);
        if (_collides(ovBase, [pr], gap)) {
            needAdaptation = true;
            break;
        }
    }
    if (!needAdaptation) return empty;

    var ovShift = (solution.chosenAlong + solution.allocOv / 2) - (overlay.record.along + ovFullSpan / 2);
    var ovRect = _contentRect(overlay, solution.allocOv, ovFullDepth, ovMinInward, width, height, insets, ovShift);
    if (!_within(ovRect, width, height, insets, overlay) || !_withinOpposite(ovRect, overlay, ovFullDepth, width, height, insets))
        return empty;

    overrides[overlay.id] = {
        visible: true,
        evicted: false,
        along: solution.chosenAlong,
        inward: ovMinInward,
        span: solution.allocOv,
        depth: ovFullDepth,
        shrunk: solution.allocOv < ovFullSpan - .5,
        cooperativeShrunk: solution.allocOv < ovFullSpan - .5,
        lateralShift: Math.abs(ovShift) > .5 ? ovShift : 0,
        content: ovRect
    };

    if (solution.sp) {
        var spSpan = Math.max(0, _number(solution.sp.record.span, 0));
        var spInward = Math.max(0, _number(solution.sp.minimumInward, 0));
        var spFullD = Math.max(0, _number(solution.sp.record.targetDepth, solution.sp.record.depth || 0));
        var spRect = _contentRect(solution.sp, spSpan, solution.allocStart, spInward, width, height, insets, 0);
        if (_within(spRect, width, height, insets, solution.sp)) {
            overrides[solution.sp.id] = {
                visible: true,
                evicted: false,
                along: solution.sp.record.along,
                inward: spInward,
                span: spSpan,
                depth: solution.allocStart,
                shrunk: solution.allocStart < spFullD - .5,
                cooperativeShrunk: solution.allocStart < spFullD - .5,
                lateralShift: 0,
                content: spRect
            };
        }
    }
    if (solution.ep) {
        var epSpan = Math.max(0, _number(solution.ep.record.span, 0));
        var epInward = Math.max(0, _number(solution.ep.minimumInward, 0));
        var epFullD = Math.max(0, _number(solution.ep.record.targetDepth, solution.ep.record.depth || 0));
        var epRect = _contentRect(solution.ep, epSpan, solution.allocEnd, epInward, width, height, insets, 0);
        if (_within(epRect, width, height, insets, solution.ep)) {
            overrides[solution.ep.id] = {
                visible: true,
                evicted: false,
                along: solution.ep.record.along,
                inward: epInward,
                span: epSpan,
                depth: solution.allocEnd,
                shrunk: solution.allocEnd < epFullD - .5,
                cooperativeShrunk: solution.allocEnd < epFullD - .5,
                lateralShift: 0,
                content: epRect
            };
        }
    }
    return { overlayId: overlay.id, entries: overrides };
}

function _violatesPyramidMonotonicity(request, rect, curBlockers) {
    if (!_isPyramidInwardCandidate(request) || !curBlockers || !curBlockers.length)
        return false;
    var record = request.record;
    var edge = record.edge;
    var horizontal = edge === "top" || edge === "bottom";
    var bStart = horizontal ? rect.x : rect.y;
    var bLen = horizontal ? rect.width : rect.height;
    var bEnd = bStart + bLen;
    var reqJoin = String(request.joinedEdge || "");
    for (var i = 0; i < curBlockers.length; i++) {
        var other = curBlockers[i];
        if (!other || other.edge !== edge || other.stackPolicy !== "pyramid"
                || other.floatingPopup === true || other.detachedIslandPopup === true)
            continue;
        var oStart = horizontal ? other.x : other.y;
        var oLen = horizontal ? other.width : other.height;
        var oEnd = oStart + oLen;
        var sameJoined = Boolean(reqJoin && other.joinedEdge && reqJoin === other.joinedEdge);
        var tanOverlap = Math.min(bEnd, oEnd) > Math.max(bStart, oStart) + 0.5;
        if (!sameJoined && !tanOverlap)
            continue;
        var strictlyDeeper = horizontal
            ? (edge === "top"
                ? other.y > rect.y + 0.5
                : (other.y + other.height) < (rect.y + rect.height) - 0.5)
            : (edge === "left"
                ? other.x > rect.x + 0.5
                : (other.x + other.width) < (rect.x + rect.width) - 0.5);
        if (strictlyDeeper)
            return true;
    }
    return false;
}
function _solveOrdered1dIntervals(items, gap) {
    var n = items.length;
    if (!n) return [];
    var offsets = new Array(n);
    var blocks = [];
    var acc = 0;
    for (var i = 0; i < n; i++) {
        offsets[i] = acc;
        var it = items[i];
        var t = it.ideal - acc;
        var lo = it.minPos - acc;
        var hi = it.maxPos - acc;
        if (lo > hi + 0.5) return null;
        if (lo > hi) {
            var midBound = (lo + hi) * 0.5;
            lo = midBound;
            hi = midBound;
        }
        var clamped = Math.max(lo, Math.min(hi, t));
        blocks.push({ sum: t, count: 1, lo: lo, hi: hi, val: clamped });
        while (blocks.length >= 2) {
            var last = blocks[blocks.length - 1];
            var prev = blocks[blocks.length - 2];
            if (prev.val <= last.val + 1e-6) break;
            blocks.pop();
            var mLo = Math.max(prev.lo, last.lo);
            var mHi = Math.min(prev.hi, last.hi);
            if (mLo > mHi + 0.5) return null;
            if (mLo > mHi) {
                var mMid = (mLo + mHi) * 0.5;
                mLo = mMid;
                mHi = mMid;
            }
            var mSum = prev.sum + last.sum;
            var mCount = prev.count + last.count;
            prev.sum = mSum;
            prev.count = mCount;
            prev.lo = mLo;
            prev.hi = mHi;
            prev.val = Math.max(mLo, Math.min(mHi, mSum / mCount));
        }
        acc += it.len + gap;
    }
    var positions = [];
    for (var bi = 0; bi < blocks.length; bi++) {
        var blk = blocks[bi];
        for (var c = 0; c < blk.count; c++) {
            var idx = positions.length;
            positions.push(blk.val + offsets[idx]);
        }
    }
    return positions;
}

function arrange(requests, width, height, insets, gap, externalBlockers, softness) {
    gap = gap === undefined ? 24 : Math.max(0, gap);
    softness = softness === undefined ? gap : Math.max(0, _number(softness, gap));
    var result = {}, accepted = [];
    var ordered = _orderedRequests(requests);
    var extBlockers = _normalizeExternalBlockers(externalBlockers);
    var coopState = _negotiateCooperative(ordered, width, height, insets, gap, extBlockers, softness);
    var cooperativeOverrides = coopState.entries;
    var coopOverlayAccepted = false;

    function blockersFor(request) {
        var activeExt = _activeExternalBlockersFor(request, extBlockers);
        return activeExt.length ? accepted.concat(activeExt) : accepted;
    }

    function acceptPlacement(request, span, depth, inward, shift, fullSpan, fullDepth, rect) {
        var anchorCenter = request.record.along + request.record.span / 2 + shift;
        accepted.push({
            id: request.id,
            x: rect.x, y: rect.y, width: rect.width, height: rect.height,
            edge: request.record.edge,
            inward: inward,
            span: span,
            depth: depth,
            fullSpan: fullSpan,
            fullDepth: fullDepth,
            stackPolicy: String(request.stackPolicy || ""),
            area: _requestedArea(request),
            requestRef: request,
            joinedEdge: Math.abs(shift) <= 160 ? String(request.joinedEdge || "") : "",
            padding: _paddingFor(request),
            priority: _number(request.priority, 0),
            intentWeight: _number(request.intentWeight, 0),
            isModal: request.intent === "modal",
            floatingPopup: request.floatingPopup === true,
            detachedIslandPopup: _isDetachedIslandPopup(request)
        });
        return {
            visible: true,
            evicted: false,
            along: anchorCenter - span / 2,
            inward: inward,
            span: span,
            depth: depth,
            shrunk: span < fullSpan - .5 || depth < fullDepth - .5,
            lateralShift: Math.abs(shift) > .5 ? shift : 0,
            content: rect
        };
    }

    function cloneAcceptedList() {
        return accepted.map(function(entry) { return Object.assign({}, entry); });
    }
    function cloneResultMap() {
        var copy = {};
        Object.keys(result).forEach(function(k) {
            var p = result[k];
            if (!p) {
                copy[k] = p;
                return;
            }
            var pc = Object.assign({}, p);
            if (p.content) pc.content = Object.assign({}, p.content);
            copy[k] = pc;
        });
        return copy;
    }
    function restoreSnapshot(snapAccepted, snapResult) {
        accepted.length = 0;
        for (var i = 0; i < snapAccepted.length; i++)
            accepted.push(snapAccepted[i]);
        Object.keys(result).forEach(function(k) { delete result[k]; });
        Object.keys(snapResult).forEach(function(k) { result[k] = snapResult[k]; });
    }

    function placeSingleRequest(request, allowRepack) {
        var record = request.record;
        var fullSpan = Math.max(0, _number(record.span, 0));
        var fullDepth = Math.max(0, _number(record.targetDepth, record.depth || 0));
        var minSpan = Math.max(0, Math.min(fullSpan, _number(request.minSpan, fullSpan)));
        var minDepth = Math.max(0, Math.min(fullDepth, _number(request.minDepth, fullDepth)));
        var minimumInward = Math.max(0, _number(request.minimumInward, 0));
        var maxShift = _maxLateralShift(request, fullSpan);
        var preferFloatingInward = request.floatingPopup === true && request.allowInward === true;
        var preferPyramidInward = _isPyramidInwardCandidate(request);
        var blockers = blockersFor(request);
        var placement = null;

        function tryCoTierPyramidRepack(span, depth, tier) {
            if (!allowRepack || !preferPyramidInward || !(tier > minimumInward + 0.5))
                return null;
            var edge = record.edge;
            var horizontal = edge === "top" || edge === "bottom";
            var reverse = edge === "bottom" || edge === "right";
            var reqInsets = _insetsFor(request, insets);
            var reqRect0 = _contentRect(request, span, depth, tier, width, height, insets, 0);
            var reqOuter = horizontal
                ? (reverse ? reqRect0.y + reqRect0.height : reqRect0.y)
                : (reverse ? reqRect0.x + reqRect0.width : reqRect0.x);

            // Collect direct upper-tier supports whose inner boundary feeds this tier
            var rawSupports = [];
            for (var si = 0; si < accepted.length; si++) {
                var sb = accepted[si];
                if (!sb || sb.edge !== edge || sb.floatingPopup === true || sb.detachedIslandPopup === true)
                    continue;
                if (!(sb.inward < tier - 0.5))
                    continue;
                var sbInner = horizontal
                    ? (reverse ? sb.y : sb.y + sb.height)
                    : (reverse ? sb.x : sb.x + sb.width);
                var sDist = reverse ? (sbInner - reqOuter) : (reqOuter - sbInner);
                var sGap = _pairGap(request, sb, gap, softness);
                if (sDist < -1 || sDist > sGap + 2)
                    continue;
                var s0 = horizontal ? sb.x : sb.y;
                var s1 = s0 + (horizontal ? sb.width : sb.height);
                if (s1 > s0 + 0.5)
                    rawSupports.push({ start: s0, end: s1 });
            }
            if (!rawSupports.length) return null;
            rawSupports.sort(function(a, b) { return a.start - b.start; });
            var mergedSupports = [rawSupports[0]];
            for (var mi = 1; mi < rawSupports.length; mi++) {
                var cur = rawSupports[mi];
                var last = mergedSupports[mergedSupports.length - 1];
                if (cur.start <= last.end + 2.0) {
                    if (cur.end > last.end) last.end = cur.end;
                } else {
                    mergedSupports.push(cur);
                }
            }

            // Pick support interval covering request's shifted range
            var axMin = horizontal ? reqInsets.left : reqInsets.top;
            var axMax = horizontal ? (width - reqInsets.right) : (height - reqInsets.bottom);
            var reqC0 = horizontal ? reqRect0.x : reqRect0.y;
            var reqLen = horizontal ? reqRect0.width : reqRect0.height;
            var reqMinReach = reqC0 - maxShift;
            var reqMaxReach = reqC0 + reqLen + maxShift;
            var chosenSup = null;
            for (var ci = 0; ci < mergedSupports.length; ci++) {
                var sup = mergedSupports[ci];
                var cs = Math.max(axMin, sup.start);
                var ce = Math.min(axMax, sup.end);
                if (ce - cs < reqLen - 0.5) continue;
                if (reqC0 + reqLen * 0.5 >= cs - 1 && reqC0 + reqLen * 0.5 <= ce + 1) {
                    chosenSup = { start: cs, end: ce };
                    break;
                }
                if (!chosenSup && Math.min(reqMaxReach, ce) > Math.max(reqMinReach, cs))
                    chosenSup = { start: cs, end: ce };
            }
            if (!chosenSup) return null;

            // Collect same-tier Pyramid peers inside this support interval
            var coTierEntries = [];
            var fixedObstacles = [];
            var allBlockers = blockers;
            var reqCrossStart = horizontal ? reqRect0.y : reqRect0.x;
            var reqCrossEnd = reqCrossStart + (horizontal ? reqRect0.height : reqRect0.width);
            for (var bi = 0; bi < allBlockers.length; bi++) {
                var b = allBlockers[bi];
                if (!b) continue;
                var bStart = horizontal ? b.x : b.y;
                var bLen = horizontal ? b.width : b.height;
                var bEnd = bStart + bLen;
                var isSameTierPyr = !b.isExternal && b.edge === edge
                    && b.stackPolicy === "pyramid" && b.floatingPopup !== true
                    && b.detachedIslandPopup !== true
                    && b.inward !== undefined && Math.abs(b.inward - tier) <= 2.0
                    && b.requestRef
                    && bStart >= chosenSup.start - gap && bEnd <= chosenSup.end + gap
                    && _maxLateralShift(b.requestRef, b.fullSpan) > 0.5;
                if (isSameTierPyr) {
                    coTierEntries.push(b);
                    continue;
                }
                // Check if blocker overlaps this row/column on the cross axis
                var bCrossStart = horizontal ? b.y : b.x;
                var bCrossEnd = bCrossStart + (horizontal ? b.height : b.width);
                var pGap = _pairGap(request, b, gap, softness);
                var maxCoCrossEnd = reqCrossEnd;
                for (var cj = 0; cj < coTierEntries.length; cj++) {
                    var ceCross = (horizontal ? coTierEntries[cj].y : coTierEntries[cj].x)
                        + (horizontal ? coTierEntries[cj].height : coTierEntries[cj].width);
                    if (ceCross > maxCoCrossEnd) maxCoCrossEnd = ceCross;
                }
                if (b.edge === edge && b.inward !== undefined && b.inward > tier + 2.0)
                    continue; // deeper same-edge peers will be re-solved cleanly
                if (b.edge === edge && b.inward !== undefined && b.inward < tier - 0.5)
                    continue; // upper supports already bound us from outside
                if (bCrossStart < maxCoCrossEnd + pGap - 1e-4 && bCrossEnd + pGap > reqCrossStart + 1e-4) {
                    fixedObstacles.push({ start: bStart - pGap, end: bEnd + pGap });
                }
            }
            if (!coTierEntries.length) return null;

            // Carve usable free slots inside chosenSup subtracting fixedObstacles
            var slots = [{ start: chosenSup.start, end: chosenSup.end }];
            fixedObstacles.sort(function(a, b) { return a.start - b.start; });
            fixedObstacles.forEach(function(obs) {
                var nextSlots = [];
                slots.forEach(function(sl) {
                    if (obs.end <= sl.start + 0.5 || obs.start >= sl.end - 0.5) {
                        nextSlots.push(sl);
                        return;
                    }
                    if (obs.start > sl.start + 0.5)
                        nextSlots.push({ start: sl.start, end: obs.start });
                    if (obs.end < sl.end - 0.5)
                        nextSlots.push({ start: obs.end, end: sl.end });
                });
                slots = nextSlots;
            });
            var chosenSlot = null;
            for (var si2 = 0; si2 < slots.length; si2++) {
                var sl2 = slots[si2];
                if (sl2.end - sl2.start < reqLen - 0.5) continue;
                if (reqC0 + reqLen * 0.5 >= sl2.start - 1 && reqC0 + reqLen * 0.5 <= sl2.end + 1) {
                    chosenSlot = sl2;
                    break;
                }
                if (!chosenSlot && Math.min(reqMaxReach, sl2.end) > Math.max(reqMinReach, sl2.start))
                    chosenSlot = sl2;
            }
            if (!chosenSlot) return null;

            var movablePeers = coTierEntries.filter(function(b) {
                var bs = horizontal ? b.x : b.y;
                var be = bs + (horizontal ? b.width : b.height);
                return bs >= chosenSlot.start - 0.5 && be <= chosenSlot.end + 0.5;
            });
            if (!movablePeers.length) return null;

            function makePackItem(reqObj, mSpan, mDepth, isNew) {
                var mIn = _insetsFor(reqObj, insets);
                var mr0 = _contentRect(reqObj, mSpan, mDepth, tier, width, height, insets, 0);
                var mc0 = horizontal ? mr0.x : mr0.y;
                var mLen = horizontal ? mr0.width : mr0.height;
                var mPad = _paddingFor(reqObj);
                var mMaxShift = _maxLateralShift(reqObj, _number(reqObj.record.span, 0));
                var mAlongPad = Math.min(mPad, mSpan / 2);
                var je = String(reqObj.joinedEdge || "");
                var firstPad = (horizontal ? je === "left" : je === "top") ? 0 : mPad;
                var lastPad = (horizontal ? je === "right" : je === "bottom") ? 0 : mPad;
                var axF = (horizontal ? mIn.left : mIn.top) + firstPad + mAlongPad;
                var axL = (horizontal ? (width - mIn.right) : (height - mIn.bottom)) - lastPad - mSpan + mAlongPad;
                var jRank = (horizontal ? je === "left" : je === "top") ? -1
                    : ((horizontal ? je === "right" : je === "bottom") ? 1 : 0);
                return {
                    isNew: isNew,
                    requestRef: reqObj,
                    span: mSpan,
                    depth: mDepth,
                    fullSpan: _number(reqObj.record.span, 0),
                    fullDepth: _number(reqObj.record.targetDepth, reqObj.record.depth || 0),
                    anchorCenter: reqObj.record.along + reqObj.record.span / 2,
                    jRank: jRank,
                    ideal: mc0,
                    len: mLen,
                    minPos: Math.max(chosenSlot.start, mc0 - mMaxShift, axF),
                    maxPos: Math.min(chosenSlot.end - mLen, mc0 + mMaxShift, axL),
                };
            }

            var group = movablePeers.map(function(p) {
                return makePackItem(p.requestRef, p.span, p.depth, false);
            });
            group.push(makePackItem(request, span, depth, true));

            var totalNeeded = group.reduce(function(acc, g) { return acc + g.len; }, 0)
                + gap * (group.length - 1);
            if (totalNeeded > (chosenSlot.end - chosenSlot.start) + 0.5)
                return null;

            group.sort(function(a, b) {
                var cDiff = a.anchorCenter - b.anchorCenter;
                if (Math.abs(cDiff) > 0.5) return cDiff;
                if (a.jRank !== b.jRank) return a.jRank - b.jRank;
                return (a.requestRef.order || 0) - (b.requestRef.order || 0);
            });

            var solvedPos = _solveOrdered1dIntervals(group, gap);
            if (!solvedPos) return null;

            var snapAcc = cloneAcceptedList();
            var snapRes = cloneResultMap();

            // Remove repacked peers + any deeper same-edge Pyramid peers so deeper
            // peers re-seat cleanly beneath the updated Tier-1 footprint.
            var repackedIds = {};
            movablePeers.forEach(function(p) { repackedIds[p.id] = true; });
            var deeperPeers = [];
            var nextAccepted = [];
            for (var ai = 0; ai < accepted.length; ai++) {
                var a = accepted[ai];
                if (repackedIds[a.id]) continue;
                var isDeeperPyr = !a.isExternal && a.edge === edge
                    && a.stackPolicy === "pyramid" && a.floatingPopup !== true
                    && a.detachedIslandPopup !== true
                    && a.inward !== undefined && a.inward > tier + 2.0
                    && a.requestRef;
                if (isDeeperPyr) {
                    deeperPeers.push({
                        requestRef: a.requestRef,
                        wasShrunk: Boolean(result[a.id] && result[a.id].shrunk),
                    });
                    delete result[a.id];
                    continue;
                }
                nextAccepted.push(a);
            }
            accepted.length = 0;
            for (var ni = 0; ni < nextAccepted.length; ni++)
                accepted.push(nextAccepted[ni]);

            // Validate and apply all repacked placements in order
            for (var gi = 0; gi < group.length; gi++) {
                var g = group[gi];
                var shift = solvedPos[gi] - g.ideal;
                var rRect = _contentRect(g.requestRef, g.span, g.depth, tier, width, height, insets, shift);
                var rBlockers = blockersFor(g.requestRef);
                if (!_within(rRect, width, height, insets, g.requestRef)
                        || !_withinPanelAxis(g.requestRef, g.span, shift, width, height, insets)
                        || !_withinOpposite(rRect, g.requestRef, g.depth, width, height, insets)
                        || !_hasUpperTierSupport(g.requestRef, rRect, rBlockers, gap, softness)
                        || _violatesPyramidMonotonicity(g.requestRef, rRect, rBlockers)
                        || _collides(rRect, rBlockers, gap, g.requestRef, softness)) {
                    restoreSnapshot(snapAcc, snapRes);
                    return null;
                }
                result[g.requestRef.id] = acceptPlacement(
                    g.requestRef, g.span, g.depth, tier, shift, g.fullSpan, g.fullDepth, rRect
                );
            }

            // Re-solve removed deeper peers cleanly beneath updated upper tier
            deeperPeers.sort(function(a, b) {
                return _requestedArea(b.requestRef) - _requestedArea(a.requestRef);
            });
            var newReqFinalRect = result[request.id].content;
            for (var di = 0; di < deeperPeers.length; di++) {
                var dp = deeperPeers[di];
                var rePlaced = placeSingleRequest(dp.requestRef, false);
                if (!rePlaced || rePlaced.evicted || !rePlaced.visible
                        || (rePlaced.shrunk && !dp.wasShrunk)) {
                    restoreSnapshot(snapAcc, snapRes);
                    return null;
                }
            }
            var otherAccepted = accepted.filter(function(a) { return a.id !== request.id; });
            if (_violatesPyramidMonotonicity(request, newReqFinalRect, otherAccepted)) {
                restoreSnapshot(snapAcc, snapRes);
                return null;
            }
            return result[request.id];
        }

        function tryShiftsAtTier(span, depth, tier, curBlockers, allowWideSameEdge, maxShiftLimit) {
            var effectiveMaxShift = (maxShiftLimit !== undefined && maxShiftLimit !== null)
                ? Math.min(maxShift, Math.max(0, _number(maxShiftLimit, maxShift)))
                : maxShift;
            if (!(effectiveMaxShift > .5)) return null;
            var rect = _contentRect(request, span, depth, tier, width, height, insets, 0);
            if (tier === minimumInward && preferFloatingInward
                    && _hasSameEdgeCollision(rect, curBlockers, gap, request, softness))
                return null;
            if (!allowWideSameEdge && preferPyramidInward
                    && _hasSameEdgePyramidColumnCollision(request, rect, curBlockers, gap, softness))
                return null;
            var shifts = _lateralShifts(request, span, depth, tier, curBlockers, gap, width, height, insets, effectiveMaxShift, softness);
            var sameEdgeHit = !allowWideSameEdge && preferPyramidInward
                && _hasSameEdgeSurfaceCollision(rect, curBlockers, gap, request, softness);
            var horizontal = record.edge === "top" || record.edge === "bottom";
            var contentLen = horizontal ? rect.width : rect.height;
            var needsUpperSupport = !request.floatingPopup && tier > minimumInward + 0.5;
            for (var si = 0; si < shifts.length; si++) {
                // At tier 0 (minimumInward), keep grazing nudges tightly bound to
                // anchor ownership. At inward tiers (> minimumInward), upper-tier
                // support already constrains the slot to the parent tier's footprint,
                // so small popups (e.g. Active Window) can clear a sibling's gap.
                if (sameEdgeHit && !needsUpperSupport && Math.abs(shifts[si]) > contentLen * 0.5 + 0.5)
                    continue;
                var sRect = _contentRect(request, span, depth, tier, width, height, insets, shifts[si]);
                if (_within(sRect, width, height, insets, request)
                        && _withinPanelAxis(request, span, shifts[si], width, height, insets)
                        && _withinOpposite(sRect, request, depth, width, height, insets)
                        && (!needsUpperSupport || _hasUpperTierSupport(request, sRect, curBlockers, gap, softness))
                        && !_violatesPyramidMonotonicity(request, sRect, curBlockers)
                        && !_collides(sRect, curBlockers, gap, request, softness)) {
                    return acceptPlacement(request, span, depth, tier, shifts[si], fullSpan, fullDepth, sRect);
                }
            }
            return null;
        }

        function solveInwardAndFallback(curBlockers, allowPerpPass) {
            var fit = _blockerFitSteps(request, fullSpan, fullDepth, minSpan, minDepth, curBlockers, gap, width, height, insets, softness);
            var sizes = _candidateSizes(fullSpan, fullDepth, minSpan, minDepth, fit.spans, fit.depths, request.preserveAspect === true);
            var passes = [true, false];
            for (var p = 0; p < passes.length; p++) {
                // Before cross-edge inward stacking, allow perpendicular-shift opted-in
                // bodies (e.g. Sidebars blocked only by a perpendicular top/bottom popup)
                // to slide cleanly along their own Screen Edge at inward = minimumInward.
                if (allowPerpPass && p === 1 && request.allowPerpendicularShift === true
                        && _perpendicularBlockersOnly(request, fullSpan, fullDepth, minimumInward, curBlockers, gap, width, height, insets, softness)) {
                    var perpH = record.edge === "top" || record.edge === "bottom";
                    var perpMaxShift = Math.max(240, (perpH ? width : height) * 0.45);
                    for (var ps = 0; ps < sizes.length; ps++) {
                        var pSize = sizes[ps];
                        var pShifts = _lateralShifts(request, pSize.span, pSize.depth, minimumInward, curBlockers, gap, width, height, insets, perpMaxShift, softness);
                        for (var psi = 0; psi < pShifts.length; psi++) {
                            var pRect = _contentRect(request, pSize.span, pSize.depth, minimumInward, width, height, insets, pShifts[psi]);
                            if (_within(pRect, width, height, insets, request)
                                    && _withinPanelAxis(request, pSize.span, pShifts[psi], width, height, insets)
                                    && _withinOpposite(pRect, request, pSize.depth, width, height, insets)
                                    && !_violatesPyramidMonotonicity(request, pRect, curBlockers)
                                    && !_collides(pRect, curBlockers, gap, request, softness)) {
                                return acceptPlacement(request, pSize.span, pSize.depth, minimumInward, pShifts[psi], fullSpan, fullDepth, pRect);
                            }
                        }
                    }
                }
                // Before a Pyramid body plunges into cross-edge inward stacking beneath
                // a tall perpendicular sidebar (creating a deep cross-edge stalk with no
                // same-edge upper-tier support), try shifting laterally clear of the
                // perpendicular blocker on any supported same-edge tier first.
                if (p === 1 && preferPyramidInward && request.allowLateralShift !== false) {
                    var pyrPerpH = record.edge === "top" || record.edge === "bottom";
                    var pyrPerpRev = record.edge === "bottom" || record.edge === "right";
                    var pyrPerpMaxShift = Math.max(maxShift, (pyrPerpH ? width : height) * 0.55);
                    for (var pps = 0; pps < sizes.length; pps++) {
                        var ppSize = sizes[pps];
                        var ppBase0 = _contentRect(request, ppSize.span, ppSize.depth, 0, width, height, insets, 0);
                        var ppBaseCS = pyrPerpH ? ppBase0.y : ppBase0.x;
                        var ppBaseCE = ppBaseCS + (pyrPerpH ? ppBase0.height : ppBase0.width);
                        var ppTiers = _tiers(request, ppSize.span, ppSize.depth, curBlockers, gap, width, height, insets, true, softness).slice();
                        for (var bti = 0; bti < curBlockers.length; bti++) {
                            var btb = curBlockers[bti];
                            if (!btb || btb.edge !== record.edge || btb.detachedIslandPopup === true || btb.floatingPopup === true)
                                continue;
                            var bGap = _pairGap(request, btb, gap, softness);
                            var bCS = pyrPerpH ? btb.y : btb.x;
                            var bCE = bCS + (pyrPerpH ? btb.height : btb.width);
                            var btEdge = pyrPerpRev ? (ppBaseCE - bCS + bGap) : (bCE - ppBaseCS + bGap);
                            if (btEdge >= minimumInward - 0.5 && !ppTiers.some(function(tv) { return Math.abs(tv - btEdge) < 1; }))
                                ppTiers.push(btEdge);
                        }
                        ppTiers.sort(function(a, b) { return a - b; });
                        for (var ppt = 0; ppt < ppTiers.length; ppt++) {
                            var ppTier = ppTiers[ppt];
                            if (!_perpendicularBlockersOnly(request, ppSize.span, ppSize.depth, ppTier, curBlockers, gap, width, height, insets, softness))
                                continue;
                            var ppNeedsSup = !request.floatingPopup && ppTier > minimumInward + 0.5;
                            var ppShifts = _lateralShifts(request, ppSize.span, ppSize.depth, ppTier, curBlockers, gap, width, height, insets, pyrPerpMaxShift, softness).slice();
                            var ppBaseRect = _contentRect(request, ppSize.span, ppSize.depth, ppTier, width, height, insets, 0);
                            var ppBaseStart = pyrPerpH ? ppBaseRect.x : ppBaseRect.y;
                            for (var sbi = 0; sbi < curBlockers.length; sbi++) {
                                var sb = curBlockers[sbi];
                                if (!sb || sb.edge !== record.edge || sb.detachedIslandPopup === true || sb.floatingPopup === true)
                                    continue;
                                var sbGap = _pairGap(request, sb, gap, softness);
                                var sbCS = pyrPerpH ? sb.y : sb.x;
                                var sbCE = sbCS + (pyrPerpH ? sb.height : sb.width);
                                var sbTier = pyrPerpRev ? (ppBaseCE - sbCS + sbGap) : (sbCE - ppBaseCS + sbGap);
                                if (Math.abs(sbTier - ppTier) > 2)
                                    continue;
                                var sbStart = pyrPerpH ? sb.x : sb.y;
                                var sbStop = sbStart + (pyrPerpH ? sb.width : sb.height);
                                var alignStarts = [sbStart, sbStop - ppSize.span, (sbStart + sbStop - ppSize.span) * 0.5];
                                for (var ai = 0; ai < alignStarts.length; ai++) {
                                    var ash = alignStarts[ai] - ppBaseStart;
                                    if (Math.abs(ash) <= pyrPerpMaxShift + 0.5 && !ppShifts.some(function(sv) { return Math.abs(sv - ash) < 1; }))
                                        ppShifts.push(ash);
                                }
                            }
                            ppShifts.sort(function(a, b) { return Math.abs(a) - Math.abs(b); });
                            for (var ppi = 0; ppi < ppShifts.length; ppi++) {
                                var ppRect = _contentRect(request, ppSize.span, ppSize.depth, ppTier, width, height, insets, ppShifts[ppi]);
                                if (_within(ppRect, width, height, insets, request)
                                        && _withinPanelAxis(request, ppSize.span, ppShifts[ppi], width, height, insets)
                                        && _withinOpposite(ppRect, request, ppSize.depth, width, height, insets)
                                        && (!ppNeedsSup || _hasUpperTierSupport(request, ppRect, curBlockers, gap, softness))
                                        && !_violatesPyramidMonotonicity(request, ppRect, curBlockers)
                                        && !_collides(ppRect, curBlockers, gap, request, softness)) {
                                    return acceptPlacement(request, ppSize.span, ppSize.depth, ppTier, ppShifts[ppi], fullSpan, fullDepth, ppRect);
                                }
                            }
                        }
                    }
                }
                for (var s = 0; s < sizes.length; s++) {
                    var size = sizes[s];
                    var tiers = _tiers(request, size.span, size.depth, curBlockers, gap, width, height, insets, passes[p], softness);
                    for (var t = 0; t < tiers.length; t++) {
                        var tier = tiers[t];
                        var rect = _contentRect(request, size.span, size.depth, tier, width, height, insets, 0);
                        if (_within(rect, width, height, insets, request)
                                && _withinOpposite(rect, request, size.depth, width, height, insets)
                                && !_violatesPyramidMonotonicity(request, rect, curBlockers)
                                && !_collides(rect, curBlockers, gap, request, softness)) {
                            return acceptPlacement(request, size.span, size.depth, tier, 0, fullSpan, fullDepth, rect);
                        }
                        if (!preferPyramidInward) {
                            var nonPyr = tryShiftsAtTier(size.span, size.depth, tier, curBlockers, false);
                            if (nonPyr) return nonPyr;
                        } else if (tier > minimumInward + 0.5 && maxShift > .5) {
                            // Before pushing a smaller popup out into a deeper tier
                            // (where it would jut over open desktop), pack it into an
                            // adjacent supported slot on this tier (e.g. directly below
                            // Launcher beside Resources) whenever it is not a co-located
                            // column stack or would overhang the colliding tier peer.
                            var tierPack = tryShiftsAtTier(size.span, size.depth, tier, curBlockers, false);
                            if (tierPack) return tierPack;
                            if (_canTuckBesideTierPeer(request, rect, curBlockers, gap, softness)) {
                                var tuckLimit = Math.min(maxShift, size.span + gap + 48);
                                var overhangPack = tryShiftsAtTier(size.span, size.depth, tier, curBlockers, true, tuckLimit);
                                if (overhangPack) return overhangPack;
                            }
                            if (curBlockers === blockers) {
                                var repacked = tryCoTierPyramidRepack(size.span, size.depth, tier);
                                if (repacked) return repacked;
                            }
                        }
                    }
                }
            }
            // Post-exhaustion fallback for Pyramid bodies: only after every unshifted
            // inward tier and readable shrink step failed, try bounded lateral shifts
            // (with upper-tier support checks for tier > minimumInward so no dead
            // hanging SDF slab is ever created over empty desktop).
            if (preferPyramidInward && maxShift > .5) {
                for (var fp = 0; fp < passes.length; fp++) {
                    for (var fs = 0; fs < sizes.length; fs++) {
                        var fSize = sizes[fs];
                        var fTiers = _tiers(request, fSize.span, fSize.depth, curBlockers, gap, width, height, insets, passes[fp], softness);
                        for (var ft = 0; ft < fTiers.length; ft++) {
                            var shifted = tryShiftsAtTier(fSize.span, fSize.depth, fTiers[ft], curBlockers, true);
                            if (shifted) return shifted;
                        }
                    }
                }
            }
            return null;
        }

        // 0. Cooperative pre-negotiated slot (peers only accept if the overlay's cooperative slot succeeded)
        var coopAllowed = request.id === coopState.overlayId || coopOverlayAccepted;
        var coop = coopAllowed ? cooperativeOverrides[request.id] : null;
        if (coop && coop.content && _within(coop.content, width, height, insets, request)
                && _withinOpposite(coop.content, request, coop.depth, width, height, insets)
                && !_collides(coop.content, blockers, gap, request, softness)) {
            placement = coop;
            if (request.id === coopState.overlayId)
                coopOverlayAccepted = true;
            accepted.push({
                id: request.id,
                x: coop.content.x, y: coop.content.y,
                width: coop.content.width, height: coop.content.height,
                edge: record.edge,
                inward: coop.inward,
                span: coop.span,
                depth: coop.depth,
                fullSpan: fullSpan,
                fullDepth: fullDepth,
                stackPolicy: String(request.stackPolicy || ""),
                area: _requestedArea(request),
                requestRef: request,
                joinedEdge: Math.abs(_number(coop.lateralShift, 0)) <= 160 ? String(request.joinedEdge || "") : "",
                padding: _paddingFor(request),
                priority: _number(request.priority, 0),
                intentWeight: _number(request.intentWeight, 0),
                isModal: request.intent === "modal",
                floatingPopup: request.floatingPopup === true,
                detachedIslandPopup: _isDetachedIslandPopup(request)
            });
        }

        // 1. Exact requested anchor at full size
        if (!placement) {
            var baseRect = _contentRect(request, fullSpan, fullDepth, minimumInward, width, height, insets, 0);
            if (_within(baseRect, width, height, insets, request)
                    && _withinOpposite(baseRect, request, fullDepth, width, height, insets)
                    && !_violatesPyramidMonotonicity(request, baseRect, blockers)
                    && !_collides(baseRect, blockers, gap, request, softness)) {
                placement = acceptPlacement(request, fullSpan, fullDepth, minimumInward, 0, fullSpan, fullDepth, baseRect);
            }
        }

        // 2. Bounded tangential lateral shift along the same Screen Edge at full size (A2 #1).
        // Co-located same-edge Pyramid peers defer to Step 4 inward stacking first
        // so wide popups (e.g. Tailscale, ShellUpdate, Resources, Media) stay in
        // their Pyramid column instead of being shoved sideways off their anchor.
        if (!placement) {
            placement = tryShiftsAtTier(fullSpan, fullDepth, minimumInward, blockers, false);
        }

        // 3 & 4. Shrink / Reflow & Pyramid Inward Stacking (same-edge tiers first, then cross-edge)
        if (!placement) {
            placement = solveInwardAndFallback(blockers, true);
        }

        // 5. Floating Island layer isolation:
        //    a) Detached Island popup fallback: when a Screen Edge popup/Pyramid
        //       already occupies the same edge region, keep the Screen Edge
        //       Pyramid untouched and let the detached Island popup float
        //       cleanly at its clamped viewport anchor unless a higher-priority
        //       /modal surface or another floating body blocks it.
        //    b) Screen Edge body fallback: when an explicit/pinned detached
        //       Island popup sorted ahead of a non-floating Screen Edge body
        //       and prevented it from fitting without eviction, retry placing
        //       the Screen Edge body against non-island blockers so an Island
        //       popup can never evict a Screen Edge popup or break a Pyramid.
        if (!placement && _isDetachedIslandPopup(request)) {
            var reqPrio = _number(request.priority, 0);
            var reqIntent = _number(request.intentWeight, 0);
            var hardBlockers = blockers.filter(function(other) {
                if (other.isExternal || other.isModal || other.floatingPopup)
                    return true;
                var oPrio = _number(other.priority, 0);
                var oIntent = _number(other.intentWeight, 0);
                return oPrio > reqPrio || (oPrio === reqPrio && oIntent > reqIntent);
            });
            var fallbackRect = _contentRect(request, fullSpan, fullDepth, minimumInward, width, height, insets, 0);
            var reqInsets = _insetsFor(request, insets);
            var fbHorizontal = record.edge === "top" || record.edge === "bottom";
            var fbMin = fbHorizontal ? reqInsets.left : reqInsets.top;
            var fbMax = fbHorizontal ? (width - reqInsets.right) : (height - reqInsets.bottom);
            var fbStart = fbHorizontal ? fallbackRect.x : fallbackRect.y;
            var fbLen = fbHorizontal ? fallbackRect.width : fallbackRect.height;
            var fbShift = 0;
            if (fbStart < fbMin) fbShift = fbMin - fbStart;
            else if (fbStart + fbLen > fbMax) fbShift = fbMax - (fbStart + fbLen);
            var clampedRect = Math.abs(fbShift) > .5
                ? _contentRect(request, fullSpan, fullDepth, minimumInward, width, height, insets, fbShift)
                : fallbackRect;
            if (_within(clampedRect, width, height, insets, request)
                    && _withinOpposite(clampedRect, request, fullDepth, width, height, insets)
                    && !_collides(clampedRect, hardBlockers, gap, request, softness)) {
                placement = acceptPlacement(request, fullSpan, fullDepth, minimumInward, fbShift, fullSpan, fullDepth, clampedRect);
            }
        } else if (!placement && !request.floatingPopup
                && blockers.some(function(other) { return other.detachedIslandPopup === true; })) {
            var edgeBlockers = blockers.filter(function(other) { return other.detachedIslandPopup !== true; });
            var edgeBase = _contentRect(request, fullSpan, fullDepth, minimumInward, width, height, insets, 0);
            if (_within(edgeBase, width, height, insets, request)
                    && _withinOpposite(edgeBase, request, fullDepth, width, height, insets)
                    && !_collides(edgeBase, edgeBlockers, gap, request, softness)) {
                placement = acceptPlacement(request, fullSpan, fullDepth, minimumInward, 0, fullSpan, fullDepth, edgeBase);
            }
            if (!placement) {
                placement = tryShiftsAtTier(fullSpan, fullDepth, minimumInward, edgeBlockers, false);
            }
            if (!placement) {
                placement = solveInwardAndFallback(edgeBlockers, false);
            }
        }

        result[request.id] = placement || {
            visible: false,
            evicted: true,
            along: record.along,
            inward: 0,
            span: fullSpan,
            depth: fullDepth,
            shrunk: false,
            lateralShift: 0
        };
        return result[request.id];
    }

    ordered.forEach(function(request) {
        placeSingleRequest(request, true);
    });
    return result;
}
