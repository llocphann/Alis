.pragma library

// Curated, perceptually balanced wallpaper color & grading randomizer.
// Generates harmonious looks for WallpaperGrade.frag.qsb without extreme
// darkening, highlight clipping, neon over-saturation, or jarring hue shifts.

const SLIDER_STEP = 0.02;
const HUE_STEP = 5;

const MOOD_PROFILES = [
    {
        id: "natural_crisp",
        label: "Crisp Editorial",
        weightDark: 1.2,
        weightLight: 1.3,
        brightness: [-0.02, 0.04],
        contrast: [1.06, 1.18],
        saturation: [1.06, 1.20],
        hue: [-5, 5],
        tintStrength: [0.0, 0.08],
        vignette: [0.08, 0.20]
    },
    {
        id: "cinematic_mood",
        label: "Cinematic Film",
        weightDark: 1.4,
        weightLight: 0.7,
        brightness: [-0.10, -0.02],
        contrast: [1.14, 1.28],
        saturation: [0.84, 1.02],
        hue: [-15, 15],
        tintStrength: [0.06, 0.18],
        vignette: [0.24, 0.40]
    },
    {
        id: "soft_matte",
        label: "Soft Matte",
        weightDark: 1.1,
        weightLight: 1.3,
        brightness: [0.02, 0.08],
        contrast: [0.86, 0.94],
        saturation: [0.76, 0.92],
        hue: [-10, 10],
        tintStrength: [0.04, 0.16],
        vignette: [0.08, 0.22]
    },
    {
        id: "theme_harmony",
        label: "Theme Harmony",
        weightDark: 1.3,
        weightLight: 1.2,
        brightness: [-0.06, 0.02],
        contrast: [1.00, 1.14],
        saturation: [0.68, 0.90],
        hue: [-10, 10],
        tintStrength: [0.24, 0.42],
        vignette: [0.14, 0.30]
    },
    {
        id: "golden_warmth",
        label: "Golden Hour",
        weightDark: 1.1,
        weightLight: 1.2,
        brightness: [-0.02, 0.06],
        contrast: [1.04, 1.18],
        saturation: [1.04, 1.22],
        hue: [-20, -5],
        tintStrength: [0.04, 0.14],
        vignette: [0.14, 0.28]
    },
    {
        id: "cool_twilight",
        label: "Cool Twilight",
        weightDark: 1.3,
        weightLight: 0.8,
        brightness: [-0.12, -0.04],
        contrast: [1.06, 1.22],
        saturation: [0.86, 1.06],
        hue: [10, 25],
        tintStrength: [0.10, 0.24],
        vignette: [0.22, 0.38]
    },
    {
        id: "vivid_pop",
        label: "Vivid Pop",
        weightDark: 1.0,
        weightLight: 1.1,
        brightness: [0.0, 0.04],
        contrast: [1.10, 1.22],
        saturation: [1.18, 1.36],
        hue: [-10, 10],
        tintStrength: [0.0, 0.08],
        vignette: [0.10, 0.24]
    },
    {
        id: "noir_mono",
        label: "Silver Noir",
        weightDark: 0.8,
        weightLight: 0.6,
        brightness: [-0.06, 0.02],
        contrast: [1.14, 1.30],
        saturation: [0.0, 0.14],
        hue: [0, 0],
        tintStrength: [0.0, 0.16],
        vignette: [0.22, 0.38]
    },
    {
        id: "pastel_airy",
        label: "Airy Pastel",
        weightDark: 0.7,
        weightLight: 1.4,
        brightness: [0.04, 0.10],
        contrast: [0.86, 0.96],
        saturation: [0.80, 0.98],
        hue: [-15, 15],
        tintStrength: [0.12, 0.26],
        vignette: [0.0, 0.12]
    },
    {
        id: "dreamy_duotone",
        label: "Dreamy Theme",
        weightDark: 1.1,
        weightLight: 1.0,
        brightness: [-0.08, 0.0],
        contrast: [0.96, 1.12],
        saturation: [0.64, 0.88],
        hueRanges: [[-35, -20], [20, 35]],
        tintStrength: [0.28, 0.46],
        vignette: [0.18, 0.34]
    }
];

function _clamp(val, lo, hi) {
    const n = Number(val);
    if (!Number.isFinite(n))
        return lo;
    return Math.max(lo, Math.min(hi, n));
}

function _snap(val, step) {
    const snapped = Math.round(val / step) * step;
    return Math.round(snapped * 1000) / 1000;
}

function _randInRange(lo, hi, rng) {
    if (hi <= lo)
        return lo;
    return lo + (hi - lo) * rng();
}

function _pickWeightedProfile(isDarkMode, lastMoodId, rng) {
    const pool = MOOD_PROFILES.filter(p => p.id !== lastMoodId);
    const candidates = pool.length > 0 ? pool : MOOD_PROFILES;
    let total = 0;
    for (let i = 0; i < candidates.length; ++i)
        total += isDarkMode ? candidates[i].weightDark : candidates[i].weightLight;
    let target = rng() * total;
    for (let i = 0; i < candidates.length; ++i) {
        target -= isDarkMode ? candidates[i].weightDark : candidates[i].weightLight;
        if (target <= 0)
            return candidates[i];
    }
    return candidates[candidates.length - 1];
}

function _perceptualDistance(a, b) {
    if (!a || !b)
        return 1.0;
    const dB = Math.abs((Number(a.brightness) || 0) - (Number(b.brightness) || 0)) / 0.16;
    const dC = Math.abs((Number(a.contrast) || 1) - (Number(b.contrast) || 1)) / 0.24;
    const dS = Math.abs((Number(a.saturation) || 1) - (Number(b.saturation) || 1)) / 0.50;
    const dH = Math.abs((Number(a.hue) || 0) - (Number(b.hue) || 0)) / 30.0;
    const dT = Math.abs((Number(a.tintStrength) || 0) - (Number(b.tintStrength) || 0)) / 0.28;
    const dV = Math.abs((Number(a.vignette) || 0) - (Number(b.vignette) || 0)) / 0.28;
    return Math.max(dB, dC, dS, dH, dT, dV);
}

function _enforceAestheticGuardrails(raw, isDarkMode) {
    // 1. Strict safe per-slider ceilings so results stay attractive
    const minBright = isDarkMode ? -0.14 : -0.06;
    const maxBright = isDarkMode ? 0.08 : 0.12;
    const maxVig = isDarkMode ? 0.44 : 0.30;

    let brightness = _clamp(raw.brightness, minBright, maxBright);
    let contrast = _clamp(raw.contrast, 0.84, 1.32);
    let saturation = _clamp(raw.saturation, 0.0, 1.38);
    let hue = _clamp(raw.hue, -35, 35);
    let tintStrength = _clamp(raw.tintStrength, 0.0, 0.46);
    let vignette = _clamp(raw.vignette, 0.0, maxVig);

    // 2. Keep saturation either intentional mono (<= 0.16) or balanced color (>= 0.56)
    if (saturation > 0.16 && saturation < 0.56)
        saturation = saturation < 0.36 ? 0.12 : 0.62;

    // 3. Hue-saturation coupling: strong hue offsets stay restrained in saturation
    if (Math.abs(hue) > 20 && saturation > 1.10)
        saturation = 1.10;
    if (saturation <= 0.16)
        hue = 0;

    // 4. Tint-saturation coupling: prevent oversaturated tint clash
    const maxSatForTint = Math.max(0.56, 1.50 - tintStrength * 0.85);
    if (saturation > 0.16 && saturation > maxSatForTint)
        saturation = maxSatForTint;

    // 5. Shadow-crush guard: never stack dark brightness + heavy vignette or high contrast
    const darkExposure = Math.max(0, -brightness);
    const maxVigForExposure = Math.max(0.0, (0.28 - darkExposure) / 0.36);
    if (vignette > maxVigForExposure)
        vignette = maxVigForExposure;

    // 6. Tonal-clip guard: never stack exposure shift (bright lift OR dark drop) + high contrast
    const exposureShift = Math.abs(brightness);
    const maxContrastForExposure = Math.max(0.94, 1.0 + (0.18 - exposureShift) / 0.36);
    if (contrast > maxContrastForExposure)
        contrast = maxContrastForExposure;

    // 7. Snap cleanly to UI slider increments
    brightness = _snap(brightness, SLIDER_STEP);
    contrast = _snap(contrast, SLIDER_STEP);
    saturation = _snap(saturation, SLIDER_STEP);
    hue = Math.round(hue / HUE_STEP) * HUE_STEP;
    tintStrength = _snap(tintStrength, SLIDER_STEP);
    vignette = _snap(vignette, SLIDER_STEP);

    // 8. Re-verify coupled guards after rounding (floor towards safer side)
    if (Math.max(0, -brightness) + vignette * 0.36 > 0.29)
        vignette = Math.max(0.0, _snap(Math.floor(((0.28 - Math.max(0, -brightness)) / 0.36) / SLIDER_STEP) * SLIDER_STEP, SLIDER_STEP));
    if (Math.abs(brightness) + Math.max(0, contrast - 1.0) * 0.36 > 0.19)
        contrast = Math.max(0.90, _snap(Math.floor((1.0 + (0.18 - Math.abs(brightness)) / 0.36) / SLIDER_STEP) * SLIDER_STEP, SLIDER_STEP));

    // Normalize -0
    if (Object.is(brightness, -0)) brightness = 0;
    if (Object.is(hue, -0)) hue = 0;
    if (Object.is(tintStrength, -0)) tintStrength = 0;
    if (Object.is(vignette, -0)) vignette = 0;

    return {
        brightness: brightness,
        contrast: contrast,
        saturation: saturation,
        hue: hue,
        tintStrength: tintStrength,
        vignette: vignette
    };
}

function generateHarmoniousGrading(options) {
    const opts = (options && typeof options === "object") ? options : {};
    const isDarkMode = opts.isDarkMode !== false;
    const includeFlipH = opts.includeFlipH !== false;
    const lastMoodId = String(opts.lastMoodId ?? "");
    const previousGrading = opts.previousGrading ?? null;
    const rng = typeof opts.rng === "function" ? opts.rng : Math.random;

    let best = null;
    let bestDist = -1;

    for (let attempt = 0; attempt < 5; ++attempt) {
        const profile = _pickWeightedProfile(isDarkMode, lastMoodId, rng);
        const lightShift = isDarkMode ? 0.0 : 0.04;
        const vigScale = isDarkMode ? 1.0 : 0.72;

        let hueVal = 0;
        if (Array.isArray(profile.hueRanges) && profile.hueRanges.length > 0) {
            const band = profile.hueRanges[Math.floor(rng() * profile.hueRanges.length) % profile.hueRanges.length];
            hueVal = _randInRange(band[0], band[1], rng);
        } else {
            hueVal = _randInRange(profile.hue[0], profile.hue[1], rng);
        }

        const candidate = _enforceAestheticGuardrails({
            brightness: _randInRange(profile.brightness[0], profile.brightness[1], rng) + lightShift,
            contrast: _randInRange(profile.contrast[0], profile.contrast[1], rng),
            saturation: _randInRange(profile.saturation[0], profile.saturation[1], rng),
            hue: hueVal,
            tintStrength: _randInRange(profile.tintStrength[0], profile.tintStrength[1], rng),
            vignette: _randInRange(profile.vignette[0], profile.vignette[1], rng) * vigScale
        }, isDarkMode);

        const dist = _perceptualDistance(candidate, previousGrading);
        if (dist > bestDist) {
            bestDist = dist;
            best = {
                moodId: profile.id,
                moodLabel: profile.label,
                grading: candidate
            };
        }
        if (dist >= 0.45)
            break;
    }

    if (best)
        best.flipH = includeFlipH ? (rng() < 0.5) : Boolean(opts.previousFlipH ?? false);

    return best;
}

function validateAestheticGrading(grading, isDarkMode) {
    const g = grading || {};
    const violations = [];
    const dark = isDarkMode !== false;
    const b = Number(g.brightness);
    const c = Number(g.contrast);
    const s = Number(g.saturation);
    const h = Number(g.hue);
    const t = Number(g.tintStrength);
    const v = Number(g.vignette);

    if (!Number.isFinite(b) || b < (dark ? -0.15 : -0.07) || b > (dark ? 0.09 : 0.13))
        violations.push("brightness_out_of_aesthetic_bounds:" + b);
    if (!Number.isFinite(c) || c < 0.83 || c > 1.33)
        violations.push("contrast_out_of_aesthetic_bounds:" + c);
    if (!Number.isFinite(s) || s < 0.0 || s > 1.39 || (s > 0.17 && s < 0.55))
        violations.push("saturation_out_of_aesthetic_bounds:" + s);
    if (!Number.isFinite(h) || Math.abs(h) > 35.1)
        violations.push("hue_out_of_aesthetic_bounds:" + h);
    if (Math.abs(h) > 20.1 && s > 1.13)
        violations.push("hue_saturation_clash:" + h + "/" + s);
    if (!Number.isFinite(t) || t < 0.0 || t > 0.47)
        violations.push("tint_out_of_aesthetic_bounds:" + t);
    if (s > 0.17 && s + t * 0.85 > 1.54)
        violations.push("tint_saturation_clash:" + s + "/" + t);
    if (!Number.isFinite(v) || v < 0.0 || v > (dark ? 0.45 : 0.31))
        violations.push("vignette_out_of_aesthetic_bounds:" + v);
    if (Math.max(0, -b) + v * 0.36 > 0.30)
        violations.push("shadow_crush_budget_exceeded:" + b + "/" + v);
    if (Math.max(0, -b) + Math.max(0, c - 1.0) * 0.36 > 0.20)
        violations.push("shadow_contrast_crush_exceeded:" + b + "/" + c);
    if (Math.max(0, b) + Math.max(0, c - 1.0) * 0.36 > 0.20)
        violations.push("highlight_clip_budget_exceeded:" + b + "/" + c);

    return { ok: violations.length === 0, violations: violations };
}
