.pragma library

function abyss(manual, automatic, profile) {
    if (automatic)
        return profile === "power-saver" ? "performance"
            : profile === "performance" ? "quality" : "balanced";
    return ["performance","balanced","quality"].includes(manual)
        ? manual : "balanced";
}

function aqua(manual, automatic, profile, shellQuality) {
    if (automatic)
        return profile === "power-saver" ? "performance"
            : profile === "performance" ? "detailed" : "quality";
    return manual === "performance" ? "performance"
        : manual === "detailed" ? "detailed" : "quality";
}

function aquaLabel(quality) {
    return quality === "performance" ? "Performance"
        : quality === "detailed" ? "Quality" : "Balanced";
}

// Canonical 3-tier Power-Profile Animation Policy:
// - power-saver (or manual lowPower): ALL animations use lightweight pure Fade
//   while attached Screen Edge surfaces & stacked Pyramid Popups stay seamlessly
//   connected to the Screen Edges and to one another (zero detached gaps/notches).
// - balanced: balanced mix of Fade (large overlays), Slide (Screen Edge modules,
//   sidebars, dock, notifications, OSD, Screen Edge popups, Edit Stage), and
//   Liquid Morph (Island modules, Island popups, Niri windows).
// - performance: keeps every current animation unchanged (Slide for large
//   overlays & Screen Edge surfaces, Liquid Morph for Islands & Niri windows,
//   full shaders & edge waves).
function animationProfile(profile, lowPower) {
    if (lowPower || profile === "power-saver")
        return "power-saver";
    if (profile === "performance")
        return "performance";
    return "balanced";
}

function surfaceAnimationMode(animProfile, surfaceKind) {
    const tier = animationProfile(animProfile, false);
    if (tier === "power-saver")
        return "fade";
    if (tier === "performance") {
        if (surfaceKind === "island" || surfaceKind === "window")
            return "liquid";
        if (surfaceKind === "wallpaper")
            return "configured";
        return "slide";
    }
    // balanced
    if (surfaceKind === "largeOverlay")
        return "fade";
    if (surfaceKind === "island" || surfaceKind === "window")
        return "liquid";
    if (surfaceKind === "wallpaper")
        return "configured";
    return "slide";
}

function surfaceFadeDuration(animProfile, baseMs) {
    const tier = animationProfile(animProfile, false);
    const raw = Number(baseMs);
    if (tier === "power-saver")
        return Number.isFinite(raw) && raw > 0 ? Math.max(120, Math.min(160, Math.round(raw * 0.72))) : 150;
    if (tier === "balanced")
        return Number.isFinite(raw) && raw > 0 ? Math.max(150, Math.min(200, Math.round(raw * 0.85))) : 180;
    return Number.isFinite(raw) && raw >= 0 ? Math.round(raw) : 220;
}

// 3-tier Power-Profile background cadence policy (Anti-Flashbang, ResourceUsage, CAVA, panel warmth).
function antiFlashbangSteadyIntervalMs(animProfile) {
    const tier = animationProfile(animProfile, false);
    if (tier === "power-saver") return 180;
    if (tier === "performance") return 80;
    return 120;
}

function antiFlashbangBurstIntervalMs(animProfile) {
    const tier = animationProfile(animProfile, false);
    return tier === "power-saver" ? 50 : 33;
}

function resourceUsageIntervalMs(animProfile, configuredMs, expandedDemand) {
    const tier = animationProfile(animProfile, false);
    const base = Number.isFinite(Number(configuredMs)) ? Math.max(100, Math.round(Number(configuredMs))) : 3000;
    if (tier === "power-saver")
        return Math.max(6000, base);
    if (tier === "balanced")
        return expandedDemand ? base : Math.max(2000, base);
    return base;
}

function cavaMaxFramerate(animProfile, requestedFps) {
    const tier = animationProfile(animProfile, false);
    const req = Math.max(15, Math.min(165, Math.round(Number(requestedFps) || 30)));
    if (tier === "power-saver")
        return Math.min(24, req);
    if (tier === "balanced")
        return Math.min(30, req);
    return req;
}

function keepPanelsWarmAllowed(animProfile, configuredKeepWarm) {
    const tier = animationProfile(animProfile, false);
    if (tier === "power-saver")
        return false;
    return Boolean(configuredKeepWarm);
}
