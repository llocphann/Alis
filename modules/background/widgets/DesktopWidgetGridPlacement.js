.pragma library

// Smart obstacle-aware desktop widget grid bounds, snapping, and multi-widget
// zone placement. Pure JS so QML runtime and Node unit tests share one oracle.

function _finite(value, fallback) {
    const n = Number(value)
    return Number.isFinite(n) ? n : fallback
}

function computeGridBounds(screenWidth, screenHeight, insets, outerMargin) {
    const sw = Math.max(0, _finite(screenWidth, 0))
    const sh = Math.max(0, _finite(screenHeight, 0))
    const pad = Math.max(0, _finite(outerMargin, 8))
    const ins = insets || {}
    const left = Math.max(0, Math.min(sw, Math.round(Math.max(0, _finite(ins.left, 0)) + pad)))
    const top = Math.max(0, Math.min(sh, Math.round(Math.max(0, _finite(ins.top, 0)) + pad)))
    const right = Math.max(left, Math.min(sw, Math.round(sw - Math.max(0, _finite(ins.right, 0)) - pad)))
    const bottom = Math.max(top, Math.min(sh, Math.round(sh - Math.max(0, _finite(ins.bottom, 0)) - pad)))
    return {
        left: left,
        top: top,
        right: right,
        bottom: bottom,
        width: Math.max(0, right - left),
        height: Math.max(0, bottom - top)
    }
}

function normalizeObstacles(obstacles, screenWidth, screenHeight) {
    const list = Array.isArray(obstacles) ? obstacles : []
    const sw = Math.max(0, _finite(screenWidth, 0))
    const sh = Math.max(0, _finite(screenHeight, 0))
    const clipped = []
    for (let i = 0; i < list.length; ++i) {
        const r = list[i]
        if (!r || typeof r !== "object")
            continue
        const rx = _finite(r.x, NaN)
        const ry = _finite(r.y, NaN)
        const rw = _finite(r.width, NaN)
        const rh = _finite(r.height, NaN)
        if (!Number.isFinite(rx) || !Number.isFinite(ry) || !Number.isFinite(rw) || !Number.isFinite(rh))
            continue
        if (rw <= 1 || rh <= 1)
            continue
        const x0 = sw > 0 ? Math.max(0, Math.min(sw, rx)) : rx
        const y0 = sh > 0 ? Math.max(0, Math.min(sh, ry)) : ry
        const x1 = sw > 0 ? Math.max(x0, Math.min(sw, rx + rw)) : (rx + rw)
        const y1 = sh > 0 ? Math.max(y0, Math.min(sh, ry + rh)) : (ry + rh)
        if (x1 - x0 > 1 && y1 - y0 > 1)
            clipped.push({ x: x0, y: y0, width: x1 - x0, height: y1 - y0 })
    }
    // Deduplicate rects fully subsumed by another rect (within 2px tolerance) so
    // deformation + module boxes never double-paint overlapping exclusion frames.
    const out = []
    for (let i = 0; i < clipped.length; ++i) {
        const a = clipped[i]
        let subsumed = false
        for (let j = 0; j < clipped.length; ++j) {
            if (i === j) continue
            const b = clipped[j]
            const containsA = b.x <= a.x + 2
                && b.y <= a.y + 2
                && b.x + b.width >= a.x + a.width - 2
                && b.y + b.height >= a.y + a.height - 2
            if (!containsA) continue
            const aArea = a.width * a.height
            const bArea = b.width * b.height
            if (bArea > aArea + 1 || (Math.abs(bArea - aArea) <= 1 && j < i)) {
                subsumed = true
                break
            }
        }
        if (!subsumed)
            out.push(a)
    }
    return out
}

function rectOverlaps(a, b, gap) {
    const g = Math.max(0, _finite(gap, 0))
    return a.x < b.x + b.width + g
        && a.x + a.width + g > b.x
        && a.y < b.y + b.height + g
        && a.y + a.height + g > b.y
}

function overlapArea(a, b, gap) {
    const g = Math.max(0, _finite(gap, 0))
    const ix = Math.max(0, Math.min(a.x + a.width + g, b.x + b.width + g) - Math.max(a.x, b.x))
    const iy = Math.max(0, Math.min(a.y + a.height + g, b.y + b.height + g) - Math.max(a.y, b.y))
    return ix * iy
}

function totalOverlapArea(rect, obstacles, gap) {
    let total = 0
    for (let i = 0; i < obstacles.length; ++i)
        total += overlapArea(rect, obstacles[i], gap)
    return total
}

function rectIsFree(x, y, w, h, obstacles, gap) {
    const cand = { x: x, y: y, width: w, height: h }
    for (let i = 0; i < obstacles.length; ++i) {
        if (rectOverlaps(cand, obstacles[i], gap))
            return false
    }
    return true
}

function pointInObstacles(x, y, obstacles, pad) {
    const p = Math.max(0, _finite(pad, 0))
    for (let i = 0; i < obstacles.length; ++i) {
        const o = obstacles[i]
        if (x >= o.x - p && x <= o.x + o.width + p
                && y >= o.y - p && y <= o.y + o.height + p)
            return true
    }
    return false
}

function clampRectToBounds(x, y, w, h, bounds) {
    const left = _finite(bounds?.left, 0)
    const top = _finite(bounds?.top, 0)
    const right = Math.max(left, _finite(bounds?.right, left + w))
    const bottom = Math.max(top, _finite(bounds?.bottom, top + h))
    const maxX = Math.max(left, right - w)
    const maxY = Math.max(top, bottom - h)
    return {
        x: Math.max(left, Math.min(maxX, _finite(x, left))),
        y: Math.max(top, Math.min(maxY, _finite(y, top)))
    }
}

function _snapAxisWithObstacles(raw, extent, start, end, gridSize, threshold, obstacleAnchors) {
    const minVal = _finite(start, 0)
    const maxVal = Math.max(minVal, _finite(end, minVal + extent) - extent)
    const clamped = Math.max(minVal, Math.min(maxVal, _finite(raw, minVal)))
    const t = Math.max(0, _finite(threshold, 10))
    const gs = Math.max(8, _finite(gridSize, 32))

    if (Math.abs(clamped - minVal) <= t)
        return Math.round(minVal)
    if (Math.abs(clamped - maxVal) <= t)
        return Math.round(maxVal)

    let bestAnchor = null
    let bestAnchorDist = t + 0.001
    for (let i = 0; i < obstacleAnchors.length; ++i) {
        const a = obstacleAnchors[i]
        if (a < minVal - 0.5 || a > maxVal + 0.5)
            continue
        const d = Math.abs(clamped - a)
        if (d < bestAnchorDist) {
            bestAnchorDist = d
            bestAnchor = a
        }
    }
    if (bestAnchor !== null)
        return Math.round(Math.max(minVal, Math.min(maxVal, bestAnchor)))

    const center = minVal + Math.max(0, maxVal - minVal) / 2
    if (Math.abs(clamped - center) <= t)
        return Math.round(center)

    const lattice = minVal + Math.round((clamped - minVal) / gs) * gs
    return Math.round(Math.max(minVal, Math.min(maxVal, lattice)))
}

function _isInsideBounds(x, y, w, h, bounds) {
    return x >= bounds.left - 0.5
        && y >= bounds.top - 0.5
        && x + w <= bounds.right + 0.5
        && y + h <= bounds.bottom + 0.5
}

function snapAndAvoidObstacles(rawX, rawY, width, height, bounds, obstacles, gridSize, snapEnabled, magnetThreshold, gap) {
    const w = Math.max(1, _finite(width, 1))
    const h = Math.max(1, _finite(height, 1))
    const b = bounds || { left: 0, top: 0, right: w, bottom: h }
    const obs = Array.isArray(obstacles) ? obstacles : []
    const g = Math.max(0, _finite(gap, 8))
    const gs = Math.max(8, _finite(gridSize, 32))
    const threshold = Math.max(6, _finite(magnetThreshold, Math.min(18, gs * 0.4)))

    const clampedRaw = clampRectToBounds(rawX, rawY, w, h, b)
    let sx = Math.round(clampedRaw.x)
    let sy = Math.round(clampedRaw.y)

    if (snapEnabled) {
        // Offer magnetic alignment right next to adjacent obstacle edges along the
        // perpendicular band so widgets snap cleanly beside Islands/Dock without
        // leaving awkward gaps.
        const xAnchors = []
        const yAnchors = []
        for (let i = 0; i < obs.length; ++i) {
            const o = obs[i]
            if (clampedRaw.y < o.y + o.height + g && clampedRaw.y + h + g > o.y) {
                xAnchors.push(o.x - g - w)
                xAnchors.push(o.x + o.width + g)
            }
            if (clampedRaw.x < o.x + o.width + g && clampedRaw.x + w + g > o.x) {
                yAnchors.push(o.y - g - h)
                yAnchors.push(o.y + o.height + g)
            }
        }
        sx = _snapAxisWithObstacles(clampedRaw.x, w, b.left, b.right, gs, threshold, xAnchors)
        sy = _snapAxisWithObstacles(clampedRaw.y, h, b.top, b.bottom, gs, threshold, yAnchors)
    }

    if (obs.length === 0 || rectIsFree(sx, sy, w, h, obs, g))
        return { x: sx, y: sy, avoided: false }

    // Generate clean edge-push candidates around every obstacle so dragging near
    // a top/bottom/side Island cleanly slides just outside the occupied module.
    const candidates = []
    function pushCandidate(cx, cy) {
        const c = clampRectToBounds(cx, cy, w, h, b)
        candidates.push({ x: Math.round(c.x), y: Math.round(c.y) })
    }

    const basePoints = [{ x: sx, y: sy }, { x: clampedRaw.x, y: clampedRaw.y }]
    for (let bi = 0; bi < basePoints.length; ++bi) {
        const bp = basePoints[bi]
        for (let i = 0; i < obs.length; ++i) {
            const o = obs[i]
            // 4 cardinal clear positions around each obstacle
            pushCandidate(o.x - g - w, bp.y)
            pushCandidate(o.x + o.width + g, bp.y)
            pushCandidate(bp.x, o.y - g - h)
            pushCandidate(bp.x, o.y + o.height + g)
            // 4 corner-hugging clear positions around each obstacle
            pushCandidate(o.x - g - w, o.y)
            pushCandidate(o.x + o.width + g, o.y)
            pushCandidate(o.x - g - w, o.y + o.height - h)
            pushCandidate(o.x + o.width + g, o.y + o.height - h)
            pushCandidate(o.x, o.y - g - h)
            pushCandidate(o.x, o.y + o.height + g)
            pushCandidate(o.x + o.width - w, o.y - g - h)
            pushCandidate(o.x + o.width - w, o.y + o.height + g)
        }
    }

    // Check tight gap first, then zero gap if tight gap can't clear
    const gapPasses = g > 0 ? [g, 0] : [0]
    for (let gp = 0; gp < gapPasses.length; ++gp) {
        const passGap = gapPasses[gp]
        let best = null
        let bestDist = Infinity
        for (let i = 0; i < candidates.length; ++i) {
            const c = candidates[i]
            if (!rectIsFree(c.x, c.y, w, h, obs, passGap))
                continue
            const dx = c.x - clampedRaw.x
            const dy = c.y - clampedRaw.y
            const dist = dx * dx + dy * dy
            if (dist < bestDist) {
                bestDist = dist
                best = c
            }
        }
        if (best)
            return { x: best.x, y: best.y, avoided: true }
    }

    // Coarse grid sweep fallback across the full bounds
    const maxX = Math.max(b.left, b.right - w)
    const maxY = Math.max(b.top, b.bottom - h)
    const step = Math.max(16, Math.min(32, gs))
    let sweepBest = null
    let sweepBestDist = Infinity
    let fallbackBest = { x: sx, y: sy }
    let fallbackMinArea = totalOverlapArea({ x: sx, y: sy, width: w, height: h }, obs, 0)
    let fallbackBestDist = 0

    for (let y = b.top; y <= maxY + 0.5; y += step) {
        const py = Math.round(Math.min(maxY, y))
        for (let x = b.left; x <= maxX + 0.5; x += step) {
            const px = Math.round(Math.min(maxX, x))
            const dx = px - clampedRaw.x
            const dy = py - clampedRaw.y
            const dist = dx * dx + dy * dy
            if (rectIsFree(px, py, w, h, obs, g)) {
                if (dist < sweepBestDist) {
                    sweepBestDist = dist
                    sweepBest = { x: px, y: py }
                }
            } else {
                const area = totalOverlapArea({ x: px, y: py, width: w, height: h }, obs, 0)
                if (area < fallbackMinArea - 0.5
                        || (Math.abs(area - fallbackMinArea) <= 0.5 && dist < fallbackBestDist)) {
                    fallbackMinArea = area
                    fallbackBestDist = dist
                    fallbackBest = { x: px, y: py }
                }
            }
        }
    }

    if (sweepBest)
        return { x: sweepBest.x, y: sweepBest.y, avoided: true }
    return { x: fallbackBest.x, y: fallbackBest.y, avoided: true }
}

function findNonOverlappingFreePosition(preferredX, preferredY, width, height, bounds, surfaceObstacles, occupiedWidgets, gridSize, snapEnabled, magnetThreshold, gap) {
    const w = Math.max(1, _finite(width, 1))
    const h = Math.max(1, _finite(height, 1))
    const b = bounds || { left: 0, top: 0, right: w, bottom: h }
    const g = Math.max(0, _finite(gap, 12))
    const surf = Array.isArray(surfaceObstacles) ? surfaceObstacles : []
    const occ = Array.isArray(occupiedWidgets) ? occupiedWidgets : []
    const blocked = surf.concat(occ)

    const clamped = clampRectToBounds(preferredX, preferredY, w, h, b)
    const cx = Math.round(clamped.x)
    const cy = Math.round(clamped.y)

    if (blocked.length === 0 || rectIsFree(cx, cy, w, h, blocked, g))
        return { x: cx, y: cy, moved: false }

    const res = snapAndAvoidObstacles(
        cx, cy, w, h, b, blocked,
        _finite(gridSize, 32), Boolean(snapEnabled), magnetThreshold, g)
    return {
        x: Math.round(res.x),
        y: Math.round(res.y),
        moved: Math.round(res.x) !== cx || Math.round(res.y) !== cy || Boolean(res.avoided)
    }
}

function zoneAnchorPosition(zone, width, height, bounds, margin) {
    const w = Math.max(1, _finite(width, 1))
    const h = Math.max(1, _finite(height, 1))
    const m = Math.max(0, _finite(margin, 12))
    const left = _finite(bounds?.left, 0) + m
    const top = _finite(bounds?.top, 0) + m
    const right = Math.max(left, _finite(bounds?.right, left + w) - m - w)
    const bottom = Math.max(top, _finite(bounds?.bottom, top + h) - m - h)
    const cx = left + (right - left) / 2
    const cy = top + (bottom - top) / 2
    switch (String(zone || "center")) {
    case "topLeft":      return { x: Math.round(left), y: Math.round(top) }
    case "topCenter":    return { x: Math.round(cx), y: Math.round(top) }
    case "topRight":     return { x: Math.round(right), y: Math.round(top) }
    case "centerLeft":   return { x: Math.round(left), y: Math.round(cy) }
    case "centerRight":  return { x: Math.round(right), y: Math.round(cy) }
    case "bottomLeft":   return { x: Math.round(left), y: Math.round(bottom) }
    case "bottomCenter": return { x: Math.round(cx), y: Math.round(bottom) }
    case "bottomRight":  return { x: Math.round(right), y: Math.round(bottom) }
    default:             return { x: Math.round(cx), y: Math.round(cy) }
    }
}

function resolveZoneSlot(zone, width, height, bounds, surfaceObstacles, occupiedWidgets, margin, gap) {
    const w = Math.max(1, _finite(width, 1))
    const h = Math.max(1, _finite(height, 1))
    const m = Math.max(0, _finite(margin, 12))
    const g = Math.max(4, _finite(gap, 12))
    const b = bounds || { left: 0, top: 0, right: w + 2 * m, bottom: h + 2 * m }
    const innerBounds = {
        left: Math.min(b.right, b.left + m),
        top: Math.min(b.bottom, b.top + m),
        right: Math.max(b.left, b.right - m),
        bottom: Math.max(b.top, b.bottom - m)
    }
    const workBounds = (innerBounds.right - innerBounds.left >= w && innerBounds.bottom - innerBounds.top >= h)
        ? innerBounds : b

    const anchor = zoneAnchorPosition(zone, w, h, b, m)
    const surf = Array.isArray(surfaceObstacles) ? surfaceObstacles : []
    const occ = Array.isArray(occupiedWidgets) ? occupiedWidgets : []
    const blocked = surf.concat(occ)

    if (blocked.length === 0 || rectIsFree(anchor.x, anchor.y, w, h, blocked, g))
        return { x: anchor.x, y: anchor.y, shifted: false }

    const zoneStr = String(zone || "center")
    const isTop = zoneStr.startsWith("top")
    const isBottom = zoneStr.startsWith("bottom")
    const isLeft = zoneStr.endsWith("Left")
    const isRight = zoneStr.endsWith("Right")
    const isCenterH = !isLeft && !isRight
    const isCenterV = !isTop && !isBottom

    // Collect exact adjacency candidates around all blocking rects (both surface
    // obstacles and already-placed widgets) plus multi-step expansion rings.
    const candidates = []
    const seen = {}
    function addCand(cx, cy) {
        const clamped = clampRectToBounds(cx, cy, w, h, workBounds)
        const px = Math.round(clamped.x)
        const py = Math.round(clamped.y)
        const key = px + "," + py
        if (seen[key])
            return
        seen[key] = true
        candidates.push({ x: px, y: py })
    }

    // Adjacency against every blocking rect (handles stacked widgets of arbitrary sizes!)
    for (let i = 0; i < blocked.length; ++i) {
        const o = blocked[i]
        // Align with anchor axis first (stay neatly tucked along the zone edge)
        addCand(anchor.x, o.y + o.height + g)
        addCand(anchor.x, o.y - g - h)
        addCand(o.x + o.width + g, anchor.y)
        addCand(o.x - g - w, anchor.y)
        // Align with the blocking rect's own edge (neat columns/rows of widgets!)
        addCand(o.x, o.y + o.height + g)
        addCand(o.x, o.y - g - h)
        addCand(o.x + o.width - w, o.y + o.height + g)
        addCand(o.x + o.width - w, o.y - g - h)
        addCand(o.x + o.width + g, o.y)
        addCand(o.x - g - w, o.y)
        addCand(o.x + o.width + g, o.y + o.height - h)
        addCand(o.x - g - w, o.y + o.height - h)
        // Diagonal corners around blocking rect
        addCand(o.x + o.width + g, o.y + o.height + g)
        addCand(o.x - g - w, o.y + o.height + g)
        addCand(o.x + o.width + g, o.y - g - h)
        addCand(o.x - g - w, o.y - g - h)
    }

    // Also evaluate grid sweep across workBounds to handle multi-widget chains
    const maxX = Math.max(workBounds.left, workBounds.right - w)
    const maxY = Math.max(workBounds.top, workBounds.bottom - h)
    const step = 24
    for (let y = workBounds.top; y <= maxY + 0.5; y += step) {
        for (let x = workBounds.left; x <= maxX + 0.5; x += step)
            addCand(x, y)
    }
    addCand(maxX, workBounds.top)
    addCand(workBounds.left, maxY)
    addCand(maxX, maxY)

    // Score free candidates: prefer staying closest to the requested zone anchor,
    // with a gentle tie-breaker favoring staying on the zone's edge / column.
    function scoreCandidate(c) {
        const dx = c.x - anchor.x
        const dy = c.y - anchor.y
        let weightX = 1.0
        let weightY = 1.0
        if (isCenterH && (isTop || isBottom)) {
            // topCenter / bottomCenter: prefer shifting straight inward slightly over drifting far sideways
            weightX = 1.15
            weightY = 0.95
        } else if (isCenterV && (isLeft || isRight)) {
            weightX = 0.95
            weightY = 1.15
        }
        return dx * dx * weightX + dy * dy * weightY
    }

    const gapPasses = [g, Math.floor(g / 2), 0]
    for (let gp = 0; gp < gapPasses.length; ++gp) {
        const passGap = gapPasses[gp]
        let best = null
        let bestScore = Infinity
        for (let i = 0; i < candidates.length; ++i) {
            const c = candidates[i]
            if (!rectIsFree(c.x, c.y, w, h, blocked, passGap))
                continue
            const s = scoreCandidate(c)
            if (s < bestScore) {
                bestScore = s
                best = c
            }
        }
        if (best)
            return { x: best.x, y: best.y, shifted: true }
    }

    // Extreme fallback: screen is completely packed — minimize overlap area
    let bestFb = anchor
    let minArea = totalOverlapArea({ x: anchor.x, y: anchor.y, width: w, height: h }, blocked, 0)
    let bestFbScore = 0
    for (let i = 0; i < candidates.length; ++i) {
        const c = candidates[i]
        const area = totalOverlapArea({ x: c.x, y: c.y, width: w, height: h }, blocked, 0)
        const s = scoreCandidate(c)
        if (area < minArea - 0.5 || (Math.abs(area - minArea) <= 0.5 && s < bestFbScore)) {
            minArea = area
            bestFbScore = s
            bestFb = c
        }
    }
    return { x: bestFb.x, y: bestFb.y, shifted: true }
}
