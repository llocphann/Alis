.pragma library

// Shared viewport, display transform, overlay clamping, and texture budgeting
// helpers for single-monitor, multi-monitor, rotated, compact, and 4K/ultrawide setups.

function _finiteNumber(value, fallback) {
    if (value === null || value === undefined || typeof value === "boolean")
        return fallback
    if (typeof value === "string" && value.trim().length === 0)
        return fallback
    const n = Number(value)
    return Number.isFinite(n) ? n : fallback
}

function _firstNonNegative(candidates, fallback) {
    for (let i = 0; i < candidates.length; i++) {
        const val = _finiteNumber(candidates[i], -1)
        if (val >= 0)
            return val
    }
    return fallback
}

function _clamp(value, minValue, maxValue) {
    return Math.max(minValue, Math.min(maxValue, value))
}

function _wlOutputTransform(index) {
    switch (index) {
    case 0: return { degrees: 0, flipped: false, swapsAxes: false, label: "Normal" }
    case 1: return { degrees: 90, flipped: false, swapsAxes: true, label: "90" }
    case 2: return { degrees: 180, flipped: false, swapsAxes: false, label: "180" }
    case 3: return { degrees: 270, flipped: false, swapsAxes: true, label: "270" }
    case 4: return { degrees: 0, flipped: true, swapsAxes: false, label: "Flipped" }
    case 5: return { degrees: 90, flipped: true, swapsAxes: true, label: "Flipped90" }
    case 6: return { degrees: 180, flipped: true, swapsAxes: false, label: "Flipped180" }
    case 7: return { degrees: 270, flipped: true, swapsAxes: true, label: "Flipped270" }
    default: return { degrees: 0, flipped: false, swapsAxes: false, label: "Normal" }
    }
}

function _canonicalTransform(degrees, flipped) {
    const normalized = ((Math.round(degrees) % 360) + 360) % 360
    const isFlipped = !!flipped
    if (normalized === 0)
        return { degrees: 0, flipped: isFlipped, swapsAxes: false, label: isFlipped ? "Flipped" : "Normal" }
    if (normalized === 90)
        return { degrees: 90, flipped: isFlipped, swapsAxes: true, label: isFlipped ? "Flipped90" : "90" }
    if (normalized === 180)
        return { degrees: 180, flipped: isFlipped, swapsAxes: false, label: isFlipped ? "Flipped180" : "180" }
    if (normalized === 270)
        return { degrees: 270, flipped: isFlipped, swapsAxes: true, label: isFlipped ? "Flipped270" : "270" }
    return { degrees: 0, flipped: isFlipped, swapsAxes: false, label: isFlipped ? "Flipped" : "Normal" }
}

/**
 * Normalize Niri, KDL, degree-string, or Wayland wl_output (0..7) transforms
 * into a canonical descriptor: { degrees, flipped, swapsAxes, label }.
 *
 * Contract:
 * - Numeric integers 0..7 follow Wayland wl_output::transform (0=Normal, 1=90,
 *   2=180, 3=270, 4=Flipped, 5=Flipped90, 6=Flipped180, 7=Flipped270).
 * - Strings "1".."7" without degree suffix also map to wl_output 1..7; "0" and
 *   "360" (or 360) normalize to 0° ("Normal").
 * - Recognized Niri/KDL strings ("Normal", "normal", "Flipped", "flipped",
 *   "Flipped90", "flipped-90", etc.) and signed 90° multiples map to canonical
 *   degrees in {0, 90, 180, 270}. Unknown values fall back to Normal.
 */
function normalizeTransform(raw) {
    if (raw === null || raw === undefined || raw === "")
        return _wlOutputTransform(0)

    if (typeof raw === "object") {
        if (raw.degrees !== undefined && raw.degrees !== null) {
            const deg = _finiteNumber(raw.degrees, NaN)
            if (Number.isFinite(deg)) {
                const rounded = Math.round(deg)
                if (Math.abs(deg - rounded) < 1e-6) {
                    const mod = ((rounded % 360) + 360) % 360
                    if (mod === 0 || mod === 90 || mod === 180 || mod === 270)
                        return _canonicalTransform(mod, Boolean(raw.flipped))
                }
            }
            return _wlOutputTransform(0)
        }
        if (typeof raw.label === "string" && raw.label.length > 0)
            return normalizeTransform(raw.label)
        if (typeof raw.transform === "string" || typeof raw.transform === "number")
            return normalizeTransform(raw.transform)
        return _wlOutputTransform(0)
    }

    if (typeof raw === "number") {
        if (!Number.isFinite(raw))
            return _wlOutputTransform(0)
        if (Number.isInteger(raw) && raw >= 0 && raw <= 7)
            return _wlOutputTransform(raw)
        const rounded = Math.round(raw)
        if (Math.abs(raw - rounded) < 1e-6) {
            const mod = ((rounded % 360) + 360) % 360
            if (mod === 0 || mod === 90 || mod === 180 || mod === 270)
                return _canonicalTransform(mod, false)
        }
        return _wlOutputTransform(0)
    }

    let text = String(raw).trim().toLowerCase()
    if (!text)
        return _wlOutputTransform(0)

    // Strip optional degree suffix ("90°", "90deg", "90 degrees") while
    // remembering whether explicit degree units were present so "1°".."7°" are
    // never misread as Wayland wl_output indices.
    const stripped = text.replace(/(?:\u00b0|deg(?:rees?)?)$/i, "").trim()
    const hasDegreeUnit = stripped.length !== text.length
    text = stripped

    if (!hasDegreeUnit && /^[0-7]$/.test(text))
        return _wlOutputTransform(Number(text))

    const compact = text.replace(/[\s_]+/g, "-")
    if (compact === "normal")
        return _wlOutputTransform(0)
    if (compact === "flipped")
        return _wlOutputTransform(4)

    let flipped = false
    let anglePart = compact
    if (anglePart.startsWith("flipped")) {
        flipped = true
        // Strip at most a single separator so "flipped -90" keeps "-90" -> 270°
        // while KDL "flipped-90" yields "90" -> 90°.
        anglePart = anglePart.slice("flipped".length).replace(/^-/, "")
        if (!anglePart || anglePart === "normal")
            return _wlOutputTransform(4)
    }

    if (/^[+-]?\d+$/.test(anglePart)) {
        const numericAngle = Number(anglePart)
        const mod = ((numericAngle % 360) + 360) % 360
        if (mod === 0 || mod === 90 || mod === 180 || mod === 270)
            return _canonicalTransform(mod, flipped)
    }

    return _wlOutputTransform(0)
}

/**
 * Compute logical { width, height } from physical mode dimensions, compositor
 * scale, and output transform (swapping axes for 90°/270° rotations).
 */
function logicalDimensionsForMode(physW, physH, scale, transform) {
    const pw = _finiteNumber(physW, 0)
    const ph = _finiteNumber(physH, 0)
    if (pw <= 0 || ph <= 0)
        return { width: 0, height: 0 }

    const rawScale = _finiteNumber(scale, 1.0)
    const safeScale = rawScale > 0 ? rawScale : 1.0
    const norm = normalizeTransform(transform)
    const orientedW = norm.swapsAxes ? ph : pw
    const orientedH = norm.swapsAxes ? pw : ph

    return {
        width: Math.max(1, Math.round(orientedW / safeScale)),
        height: Math.max(1, Math.round(orientedH / safeScale))
    }
}

/**
 * Classify a logical viewport into responsive profile tokens.
 */
function viewportProfile(width, height, dpr) {
    const w = Math.max(0, _finiteNumber(width, 0))
    const h = Math.max(0, _finiteNumber(height, 0))
    const rawDpr = _finiteNumber(dpr, 1.0)
    const safeDpr = rawDpr > 0 ? rawDpr : 1.0

    const aspectRatio = (w > 0 && h > 0) ? (w / h) : 0
    const isPortrait = w > 0 && h > w
    const isUltrawide = !isPortrait && aspectRatio >= 2.1
    const isCompactWidth = w <= 1366
    const isCompactHeight = h <= 800

    let sizeClass = "regular"
    if (isPortrait)
        sizeClass = "portrait"
    else if (isCompactWidth || isCompactHeight)
        sizeClass = "compact"
    else if (w > 2048)
        sizeClass = "expanded"

    const densityScale = sizeClass === "compact" ? 0.90 : 1.0

    return {
        width: w,
        height: h,
        dpr: safeDpr,
        aspectRatio: aspectRatio,
        isPortrait: isPortrait,
        isUltrawide: isUltrawide,
        isCompactWidth: isCompactWidth,
        isCompactHeight: isCompactHeight,
        sizeClass: sizeClass,
        densityScale: densityScale
    }
}

/**
 * Compute bounded overlay geometry inside the screen's inset available area
 * using a 3-point clamp(min, ratio * available, max).
 * Never overflows available bounds (including 1280x720, 720x1280, 1080x1920)
 * and enforces ergonomic caps on 4K/Ultrawide (default 1680x1080).
 */
function clampOverlaySize(screenW, screenH, insets, spec) {
    const sw = Math.max(0, _finiteNumber(screenW, 0))
    const sh = Math.max(0, _finiteNumber(screenH, 0))

    const ins = (insets && typeof insets === "object") ? insets : null
    const uniformInset = typeof insets === "number" ? Math.max(0, _finiteNumber(insets, 0)) : 0
    const left = Math.max(0, _finiteNumber(ins ? ins.left : uniformInset, 0))
    const top = Math.max(0, _finiteNumber(ins ? ins.top : uniformInset, 0))
    const right = Math.max(0, _finiteNumber(ins ? ins.right : uniformInset, 0))
    const bottom = Math.max(0, _finiteNumber(ins ? ins.bottom : uniformInset, 0))

    const cfg = (spec && typeof spec === "object") ? spec : ({})
    const marginX = _firstNonNegative([cfg.marginX, cfg.margin, ins ? ins.marginX : undefined, ins ? ins.margin : undefined], 0)
    const marginY = _firstNonNegative([cfg.marginY, cfg.margin, ins ? ins.marginY : undefined, ins ? ins.margin : undefined], 0)

    const availWidth = Math.max(0, Math.floor(sw - left - right - marginX))
    const availHeight = Math.max(0, Math.floor(sh - top - bottom - marginY))

    const wRatio = _firstNonNegative([cfg.widthRatio, cfg.ratio], 0.90)
    const hRatio = _firstNonNegative([cfg.heightRatio, cfg.ratio], 0.90)

    let rawMaxW = 1680
    if (cfg.maxWidth === Infinity) {
        rawMaxW = Infinity
    } else {
        const parsedMaxW = _finiteNumber(cfg.maxWidth, 1680)
        rawMaxW = parsedMaxW >= 0 ? parsedMaxW : 1680
    }
    let rawMaxH = 1080
    if (cfg.maxHeight === Infinity) {
        rawMaxH = Infinity
    } else {
        const parsedMaxH = _finiteNumber(cfg.maxHeight, 1080)
        rawMaxH = parsedMaxH >= 0 ? parsedMaxH : 1080
    }
    const rawMinW = Math.max(0, _finiteNumber(cfg.minWidth, 0))
    const rawMinH = Math.max(0, _finiteNumber(cfg.minHeight, 0))

    const capW = Number.isFinite(rawMaxW) ? Math.max(0, Math.floor(Math.min(availWidth, rawMaxW))) : availWidth
    const capH = Number.isFinite(rawMaxH) ? Math.max(0, Math.floor(Math.min(availHeight, rawMaxH))) : availHeight
    const minWidth = Math.min(capW, Math.round(rawMinW))
    const minHeight = Math.min(capH, Math.round(rawMinH))

    const prefW = _firstNonNegative([cfg.preferredWidth], -1)
    const prefH = _firstNonNegative([cfg.preferredHeight], -1)
    const targetW = prefW >= 0 ? prefW : (availWidth * wRatio)
    const targetH = prefH >= 0 ? prefH : (availHeight * hRatio)

    const width = Math.round(_clamp(targetW, minWidth, capW))
    const height = Math.round(_clamp(targetH, minHeight, capH))

    return {
        width: width,
        height: height,
        minWidth: minWidth,
        minHeight: minHeight,
        availWidth: availWidth,
        availHeight: availHeight
    }
}

/**
 * Compute an aspect-ratio-preserving texture/decode size bounded by maxEdge.
 * Returns Qt.size(w, h) in QML/Qt contexts (or { width, height } outside Qt).
 */
function clampTextureSize(logicalW, logicalH, dpr, maxEdge, scaleHint) {
    const lw = _finiteNumber(logicalW, 0)
    const lh = _finiteNumber(logicalH, 0)

    let w = 1
    let h = 1

    if (lw > 0 && lh > 0) {
        const safeDpr = _finiteNumber(dpr, 1.0) > 0 ? _finiteNumber(dpr, 1.0) : 1.0
        const safeScale = _finiteNumber(scaleHint, 1.0) > 0 ? _finiteNumber(scaleHint, 1.0) : 1.0
        const rawW = lw * safeDpr * safeScale
        const rawH = lh * safeDpr * safeScale

        let cap = Infinity
        if (maxEdge === undefined || maxEdge === null) {
            cap = 2048
        } else if (maxEdge !== Infinity) {
            const parsedCap = _finiteNumber(maxEdge, 2048)
            cap = parsedCap > 0 ? Math.max(1, Math.floor(parsedCap)) : 2048
        }

        const longest = Math.max(rawW, rawH)
        const fit = (Number.isFinite(cap) && longest > cap) ? (cap / longest) : 1.0

        w = Math.max(1, Math.round(rawW * fit))
        h = Math.max(1, Math.round(rawH * fit))
        if (Number.isFinite(cap)) {
            w = Math.min(cap, w)
            h = Math.min(cap, h)
        }
    }

    if (typeof Qt !== "undefined" && typeof Qt.size === "function")
        return Qt.size(w, h)
    return { width: w, height: h }
}
