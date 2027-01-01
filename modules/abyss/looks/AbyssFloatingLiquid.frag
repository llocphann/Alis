#version 440
// Abyss Liquid droplet emergence / re-absorption shader for Island (detached)
// module popups and OSDs across all 4 screen edges (bottom=0, top=1, right=2, left=3).
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 quadRect;       // (x, y, w, h) ShaderEffect bounds in host space
    vec4 cardRect;       // (x, y, w, h) popup floatingCardRect in host space
    vec4 contentRect;    // (x, y, w, h) contentFrame bounds in host space
    vec4 sourceRect;     // (x, y, w, h) launch anchor bounds in host space
    vec4 pillRect;       // (x, y, w, h) exact painted Island pill bounds in host space
    vec4 animState;      // (progress, closeMix, edgeCode, phaseSeed)
    vec4 styleParams;    // (cardRadius, contentOpacity, shadowStrength, morphMode: 0=popup, 1=island, 2=cornerIsland)
    vec4 materialParams; // (highlightStrength, pillFrosted, pillRadiusOverride, backdropBlurPx)
    vec4 backdropParams; // (screenW, screenH, backdropReady, backdropTexW)
    vec4 wallpaperCrop;  // (cropX, cropY, cropW, cropH) PreserveAspectCrop mapping into backdropTex
    vec4 themeSurface;   // (r, g, b, 1.0) AbyssStyle.surfaceDeep
    vec4 themeAccent;    // (r, g, b, 1.0) Appearance.colors.colPrimary
    vec4 screenOffset;   // (backdropScreenX, backdropScreenY, 0.0, 0.0) local-to-screen offset for morphMode 1/2
};

layout(binding = 1) uniform sampler2D contentTex;
layout(binding = 2) uniform sampler2D backdropTex;

float invInOutCubic(float c) {
    float x = clamp(c, 0.0, 1.0);
    return x < 0.5
        ? pow(max(x * 0.25, 0.0), 1.0 / 3.0)
        : 1.0 - pow(max((1.0 - x) * 0.25, 0.0), 1.0 / 3.0);
}

float abyss_rbox(vec2 p, vec2 b, float r) {
    float rr = min(r, min(b.x, b.y));
    vec2 q = abs(p) - (b - vec2(rr));
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - rr;
}

float abyss_smin(float a, float b, float k) {
    float kk = max(k, 0.001);
    float h = clamp(0.5 + 0.5 * (b - a) / kk, 0.0, 1.0);
    return mix(b, a, h) - kk * h * (1.0 - h);
}

float abyss_open_taper(float relN, float morph, float stretch, float edgeContact, float phase) {
    float m2 = morph * morph;
    float tail = clamp((relN + 0.18) / 1.18, 0.0, 1.0);
    float tailCurve = tail * tail * (0.55 + 0.45 * tail);
    float wobble = sin(relN * 4.2 - phase) * 0.016 * m2 * (1.0 - edgeContact * 0.75);
    float pin = (0.20 + 0.08 * stretch) * (1.0 - edgeContact * 0.85);
    return clamp(1.0 - m2 * pin * tailCurve + wobble, 0.68, 1.06);
}

float abyss_close_taper(float relN, float morph, float stretch, float coalesce, float phase) {
    float m2 = morph * morph;
    float m3 = m2 * morph;
    float tail = clamp((-relN + 0.18) / 1.18, 0.0, 1.0);
    float tailCurve = tail * tail * (0.55 + 0.45 * tail);
    float pourPhase = morph * (1.0 - morph) * 4.0;
    float pourBot = clamp((relN + 0.15) / 1.15, 0.0, 1.0);
    float pourCurve = pourBot * pourBot;
    float wobble = sin(relN * 4.2 + phase) * 0.016 * m2 * (1.0 - coalesce * 0.85);
    // Keep top cap smoothly rounded (never a sharp needle or flat trapezoid)
    float taperDrop = m3 * (0.16 + 0.07 * stretch) * (1.0 - coalesce * 0.96) * tailCurve;
    float taperPour = pourPhase * 0.18 * pourCurve;
    return clamp(1.0 - taperDrop - taperPour + wobble, 0.70, 1.06);
}

float abyss_pill_sdf(vec2 p, vec2 pillCenter, vec2 pillHalf, float pillRadius) {
    return abyss_rbox(p - pillCenter, pillHalf, pillRadius);
}

float abyss_open_sdf(
    vec2 p,
    vec2 center,
    vec2 halfSz,
    float radius,
    float morph,
    float stretch,
    vec2 pillCenter,
    vec2 pillHalf,
    float pillRadius,
    float neckK,
    float edgeContact,
    float phase,
    float tilt
) {
    vec2 q = p - center;
    float relN = clamp(q.y / max(halfSz.y, 1.0), -1.0, 1.0);
    float taper = abyss_open_taper(relN, morph, stretch, edgeContact, phase);
    vec2 qDrop = vec2((q.x + q.y * tilt * 0.42) / taper, q.y);
    float dDrop = abyss_rbox(qDrop, halfSz, radius) * mix(1.0, taper, 0.72);

    if (neckK > 0.01) {
        float dPill = abyss_pill_sdf(p, pillCenter, pillHalf, pillRadius);
        float neckReach = max(neckK * 1.25, 10.0);
        float recedeOut = 14.0 * smoothstep(neckReach * 0.45, neckReach * 1.15, dDrop);
        float recedeDetach = 14.0 * (1.0 - smoothstep(0.08, 0.52, edgeContact));
        float recedeBack = 18.0 * smoothstep(pillCenter.y - pillHalf.y * 0.72, pillCenter.y - pillHalf.y * 0.05, p.y);
        return abyss_smin(dDrop, dPill + max(max(recedeOut, recedeDetach), recedeBack), neckK);
    }
    return dDrop;
}

float abyss_close_sdf(
    vec2 p,
    vec2 center,
    vec2 halfSz,
    float radius,
    float morph,
    float stretch,
    vec2 pillCenter,
    vec2 pillHalf,
    float pillRadius,
    float neckK,
    float coalesce,
    float edgeContact,
    float phase,
    float tilt
) {
    vec2 q = p - center;
    float relN = clamp(q.y / max(halfSz.y, 1.0), -1.0, 1.0);
    float taper = abyss_close_taper(relN, morph, stretch, coalesce, phase);
    vec2 qDrop = vec2((q.x - q.y * tilt * 0.42) / taper, q.y);
    float dDrop = abyss_rbox(qDrop, halfSz, radius) * mix(1.0, taper, 0.72);

    if (neckK > 0.01) {
        float dPill = abyss_pill_sdf(p, pillCenter, pillHalf, pillRadius);
        float neckReach = max(neckK * 1.25, 10.0);
        float recedeOut = 14.0 * smoothstep(neckReach * 0.45, neckReach * 1.15, dDrop);
        float recedeDetach = 14.0 * (1.0 - smoothstep(0.08, 0.52, edgeContact));
        float recedeBack = 18.0 * smoothstep(pillCenter.y - pillHalf.y * 0.72, pillCenter.y - pillHalf.y * 0.05, p.y);
        return abyss_smin(dDrop, dPill + max(max(recedeOut, recedeDetach), recedeBack), neckK);
    }
    return dDrop;
}

vec3 sampleFrostedWallpaper(vec2 hostPos, float blurPx) {
    vec2 screenPos = hostPos + screenOffset.xy;
    vec2 screenSz = max(backdropParams.xy, vec2(1.0));
    vec2 normUv = clamp(screenPos / screenSz, vec2(0.001), vec2(0.999));
    // Pre-blurred screen-space MultiEffect texture (exact match with floatingCardBg &
    // AbyssDetachedIslandSurface: already PreserveAspectCrop'd, saturated +0.14 & blurred).
    if (blurPx < -0.5) {
        return texture(backdropTex, normUv).rgb;
    }
    vec2 baseUv = clamp(wallpaperCrop.xy + normUv * wallpaperCrop.zw, vec2(0.002), vec2(0.998));
    vec3 acc;
    if (blurPx <= 0.1) {
        acc = texture(backdropTex, baseUv).rgb;
    } else {
        vec2 stepUv = (blurPx / screenSz) * wallpaperCrop.zw;
        vec2 d1 = stepUv * 0.55;
        vec2 d2 = stepUv * 1.15;
        vec2 minUv = vec2(0.002);
        vec2 maxUv = vec2(0.998);
        acc = texture(backdropTex, baseUv).rgb * 0.20;
        acc += texture(backdropTex, clamp(baseUv + vec2( d1.x,  d1.y), minUv, maxUv)).rgb * 0.125;
        acc += texture(backdropTex, clamp(baseUv + vec2(-d1.x,  d1.y), minUv, maxUv)).rgb * 0.125;
        acc += texture(backdropTex, clamp(baseUv + vec2( d1.x, -d1.y), minUv, maxUv)).rgb * 0.125;
        acc += texture(backdropTex, clamp(baseUv + vec2(-d1.x, -d1.y), minUv, maxUv)).rgb * 0.125;
        acc += texture(backdropTex, clamp(baseUv + vec2( d2.x,  0.0 ), minUv, maxUv)).rgb * 0.075;
        acc += texture(backdropTex, clamp(baseUv + vec2(-d2.x,  0.0 ), minUv, maxUv)).rgb * 0.075;
        acc += texture(backdropTex, clamp(baseUv + vec2( 0.0,   d2.y), minUv, maxUv)).rgb * 0.075;
        acc += texture(backdropTex, clamp(baseUv + vec2( 0.0,  -d2.y), minUv, maxUv)).rgb * 0.075;
    }
    float luma = dot(acc, vec3(0.2126, 0.7152, 0.0722));
    return clamp(mix(vec3(luma), acc, 1.14), 0.0, 1.0);
}

// Match AbyssDetachedIslandSurface & floatingCardBg frosted wallpaper glass wash
// (~14.5% blurred wallpaper even at 100% opacity when blur > 0).
vec4 evalCardBg(vec2 hostPos, float surfAlpha, float backdropReady, float blurPx) {
    if (backdropReady > 0.5 && surfAlpha > 0.001) {
        float bgPresence = clamp(surfAlpha / 0.12, 0.0, 1.0);
        float fillAlpha = min(surfAlpha, 0.855);
        vec3 wallRgb = sampleFrostedWallpaper(hostPos, blurPx);
        vec3 rgb = themeSurface.rgb * fillAlpha + wallRgb * bgPresence * (1.0 - fillAlpha);
        float a = clamp(fillAlpha + bgPresence * (1.0 - fillAlpha), 0.0, 1.0);
        return vec4(rgb, a);
    }
    return vec4(themeSurface.rgb * surfAlpha, surfAlpha);
}

// Premultiplied Porter-Duff composite of contentTex over cardBg in host space.
vec4 sampleCard(vec2 sampleHostPos, vec2 screenHostPos, float surfAlpha, float directContent, float backdropReady, float blurPx) {
    vec2 uv = (sampleHostPos - contentRect.xy) / max(contentRect.zw, vec2(1.0));
    float inContent = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
    vec4 fg = inContent > 0.5
        ? texture(contentTex, clamp(uv, vec2(0.0005), vec2(0.9995)))
        : vec4(0.0);
    if (directContent > 0.5)
        return fg;
    vec4 cardBg = evalCardBg(screenHostPos, surfAlpha, backdropReady, blurPx);
    return fg + cardBg * (1.0 - clamp(fg.a, 0.0, 1.0));
}

vec4 shadeLiquid(
    vec2 px,
    vec2 hostPos,
    vec2 origin,
    vec2 axisT,
    vec2 axisN,
    vec2 sz,
    vec2 lightDir,
    vec2 center,
    vec2 halfSz,
    float radius,
    float morph,
    float edgeContact,
    float dropR,
    float d,
    float dDropOnly,
    vec2 qDrop,
    vec2 q,
    vec2 grad,
    float shapeMask,
    float shadowAlpha,
    float surfAlpha,
    float highlightStrength,
    float directContent,
    float seamBlend,
    float frostedSeamAlpha,
    float backdropReady,
    float backdropBlurPx
) {
    float blendSpan = max(dropR * 0.95, 12.0);
    float inDrop = 1.0 - smoothstep(-blendSpan, blendSpan * 0.85, dDropOnly);
    float meniscusWeight = (1.0 - inDrop) * smoothstep(0.0, 0.08, edgeContact);

    vec2 localNorm = vec2(qDrop.x / max(halfSz.x, 1.0), q.y / max(halfSz.y, 1.0));
    float r2 = clamp(dot(localNorm, localNorm), 0.0, 1.6);
    vec2 lensNorm = localNorm * (1.0 - 0.14 * morph * max(0.0, 1.0 - r2 * 0.62));
    vec2 sampleTN = clamp(lensNorm * 0.5 + 0.5, vec2(0.0), vec2(1.0)) * sz;
    vec2 sampleHostPos = origin + sampleTN.x * axisT + sampleTN.y * axisN;
    vec4 texCol = sampleCard(sampleHostPos, hostPos, surfAlpha, directContent, backdropReady, backdropBlurPx);

    float nLen = length(grad);
    vec2 normal = nLen > 0.0001 ? (grad / nLen) : vec2(0.0, -1.0);

    // Match the Island Module's exact AbyssStyle material (frosted glass when blur > 0,
    // pure flat matte when highlightStrength == 0, 100% seamless across the neck).
    float facing = clamp(dot(normal, lightDir) * 0.5 + 0.5, 0.0, 1.0);
    float f2 = facing * facing;
    float f3 = f2 * facing;
    float innerDepth = max(-d, 0.0);
    float contour = exp(-innerDepth * 0.30) * (0.08 + 0.30 * f2);
    float softSheen = exp(-innerDepth * 0.78) * f3;

    vec4 surfaceCol = (backdropReady > 0.5)
        ? evalCardBg(hostPos, surfAlpha, backdropReady, backdropBlurPx)
        : vec4(themeSurface.rgb * surfAlpha, surfAlpha);
    float effSurfAlpha = surfaceCol.a;
    vec3 surfRgb = effSurfAlpha > 0.001 ? (surfaceCol.rgb / effSurfAlpha) : themeSurface.rgb;

    float bodyFillMix = smoothstep(0.14, 0.56, morph);
    float surfacePresence = smoothstep(0.02, 0.18, effSurfAlpha);
    float dropletOpacity = effSurfAlpha > 0.02 ? effSurfAlpha : 0.0;
    float targetAlpha = mix(texCol.a, dropletOpacity, surfacePresence);
    float baseAlpha = mix(
        texCol.a,
        targetAlpha,
        max(bodyFillMix, meniscusWeight)
    );
    baseAlpha = mix(baseAlpha, effSurfAlpha, seamBlend);
    baseAlpha = mix(baseAlpha, 1.0, frostedSeamAlpha * surfacePresence);

    vec3 accRgb = themeAccent.rgb;
    float surfaceLuma = dot(surfRgb, vec3(0.2126, 0.7152, 0.0722));

    float texValid = smoothstep(0.004, 0.08, texCol.a);
    vec3 unpremul = mix(surfRgb, texCol.rgb / max(texCol.a, 0.004), texValid);

    // Pure surface material on liquid droplet & neck (zero dark mutedTone bleed or shadow seam)
    float liquidPresence = smoothstep(0.08, 0.56, morph);
    float dropTint = clamp(liquidPresence * 1.02 + edgeContact * 0.55, 0.0, 1.0);
    float tintMix = mix(mix(dropTint, 1.0, meniscusWeight), 1.0, seamBlend) * surfacePresence;
    vec3 shaded = mix(unpremul, surfRgb, tintMix);

    float reliefScale = clamp(highlightStrength, 0.0, 1.0)
        * (1.0 - seamBlend)
        * (1.0 - edgeContact * 0.88)
        * (1.0 - meniscusWeight)
        * liquidPresence
        * surfacePresence;
    if (reliefScale > 0.001) {
        vec3 surfaceLifted = mix(surfRgb, accRgb, mix(0.08, 0.12, smoothstep(0.15, 0.65, surfaceLuma)));
        vec3 rimTint = mix(surfRgb, accRgb, 0.28);
        shaded = mix(shaded, surfaceLifted, contour * 0.16 * reliefScale);
        shaded *= 1.0 - exp(-innerDepth * 0.18) * (1.0 - facing) * 0.05 * reliefScale;
        shaded += rimTint * (softSheen * 0.04 + contour * 0.02) * reliefScale;
        shaded = clamp(shaded, 0.0, 1.0);
    }

    float bodyAlpha = clamp(baseAlpha * shapeMask, 0.0, 1.0);
    float finalAlpha = clamp(bodyAlpha + shadowAlpha * (1.0 - bodyAlpha), 0.0, 1.0);
    return vec4(shaded * bodyAlpha, finalAlpha);
}

vec4 evalOpen(
    float p,
    vec2 px,
    vec2 hostPos,
    vec2 origin,
    vec2 axisT,
    vec2 axisN,
    vec2 sz,
    vec2 lightDir,
    float anchorT,
    bool hasPill,
    vec2 pillCenter,
    vec2 pillHalf,
    float pillRadius,
    float floorN,
    float anchorFloorN,
    float capInset,
    float gap,
    float dropR,
    float baseRadius,
    float padT,
    float padN,
    float surfAlpha,
    float shadowStrength,
    float highlightStrength,
    float pillFrosted,
    float backdropReady,
    float backdropBlurPx,
    float phaseSeed,
    vec4 exactCol
) {
    if (p <= 0.001) {
        return vec4(0.0);
    }
    if (p >= 0.999) {
        return exactCol;
    }

    float settleMix = smoothstep(0.94, 0.995, p);

    // Phase 1 (0..0.46): emerge from inside real Island pill contour (including curved endcaps)
    //                    with continuous supple hourglass neck & pinch-off
    // Phase 2 (0.42..0.88): morph briskly from poised droplet into full card (card top never hits pill)
    float invMorph = smoothstep(0.42, 0.88, p);
    float morph = 1.0 - (invMorph * invMorph * (3.0 - 2.0 * invMorph));

    float ovT = clamp((p - 0.64) / 0.31, 0.0, 1.0);
    float overshoot = sin(ovT * 3.14159265);
    overshoot = overshoot * overshoot;

    float stretch = sin(clamp(p / 0.52, 0.0, 1.0) * 3.14159265) * (1.0 - smoothstep(0.32, 0.54, p));
    float minRScale = clamp(max(pillHalf.y - capInset, 3.0) * 0.54 / max(dropR, 1.0), 0.28, 0.48);
    float rScale = mix(minRScale, 1.0, smoothstep(0.0, 0.18, p));
    float dropRe = dropR * rScale;
    float dropHH = dropRe * (1.00 + 0.24 * stretch);

    float travelDepth = clamp(sz.y * 0.28, min(sz.y * 0.44, dropR * 1.40), 42.0);
    float startCenterN = min(pillCenter.y, anchorFloorN + max(pillHalf.y * 0.62, dropR * 0.68));
    float poiseCenterN = sz.y - travelDepth;
    float pullT = smoothstep(0.0, 0.52, p);
    float dropCenterN = mix(startCenterN, poiseCenterN, pullT);

    float xT = clamp((p - 0.18) / 0.62, 0.0, 1.0);
    float riseEaseX = xT * xT * (3.0 - 2.0 * xT);
    float centerT = mix(anchorT, sz.x * 0.5, riseEaseX);
    float centerN = mix(sz.y * 0.5, dropCenterN, morph);
    vec2 center = vec2(centerT, centerN);

    float hw = mix(sz.x * 0.5 + padT * overshoot, dropRe * 0.86, morph);
    float hh = mix(sz.y * 0.5 + padN * overshoot, dropHH, morph);
    float radiusBlend = sqrt(max(morph, 0.0)) * mix(1.0, morph, 0.30);
    float radius = mix(baseRadius, min(hw, hh), radiusBlend);

    float maxNeckK = clamp(min(dropR * 1.75, pillHalf.y * 1.50), 15.0, 28.0);
    float dPillCenter = abyss_pill_sdf(center, pillCenter, pillHalf, pillRadius);
    float distToPill = max(dPillCenter - hh, 0.0);
    float nearPill = 1.0 - smoothstep(0.0, max(maxNeckK * 0.82, 16.0), distToPill);
    float edgeContact = nearPill * smoothstep(0.0, 0.06, p) * (1.0 - smoothstep(0.38, 0.52, p));
    float neckK = maxNeckK * edgeContact;

    float velT = (sz.x * 0.5 - anchorT) * (6.0 * xT * (1.0 - xT) / 0.62);
    float velN = max(startCenterN - poiseCenterN, 36.0) * 1.35;
    float tilt = clamp(velT / max(velN, 88.0), -0.42, 0.42) * morph * (1.0 - edgeContact * 0.88);
    float phase = p * 7.5 + phaseSeed * 6.2831853;

    float d = abyss_open_sdf(
        px, center, vec2(hw, hh), radius, morph, stretch,
        pillCenter, pillHalf, pillRadius, neckK, edgeContact, phase, tilt
    );
    if (d > 12.0) {
        return exactCol * settleMix;
    }

    vec2 q = px - center;
    float relN = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
    float taper = abyss_open_taper(relN, morph, stretch, edgeContact, phase);
    vec2 qDrop = vec2((q.x + q.y * tilt * 0.42) / taper, q.y);
    float dDropOnly = abyss_rbox(qDrop, vec2(hw, hh), radius) * mix(1.0, taper, 0.72);
    float dPillPx = abyss_pill_sdf(px, pillCenter, pillHalf, pillRadius);

    // Analytical Porter-Duff complement prevents double-alpha bright stripes at
    // partial opacities (0.55..0.90), while opaque/frosted pills seal Qt's 1px AA rim
    // across the full meniscus foot (icons at dPill <= -2.4px stay 100% crisp).
    float effPillAlpha = (backdropReady > 0.5 && surfAlpha > 0.001)
        ? clamp(min(surfAlpha, 0.855) + clamp(surfAlpha / 0.12, 0.0, 1.0) * (1.0 - min(surfAlpha, 0.855)), 0.0, 1.0)
        : surfAlpha;
    float pillCov = 1.0 - smoothstep(-0.5, 0.5, dPillPx);
    float exactPillCut = clamp((1.0 - pillCov) / max(1.0 - pillCov * effPillAlpha, 0.001), 0.0, 1.0);
    float opaqueSeal = smoothstep(0.92, 0.99, effPillAlpha);
    float inNeckFootprint = smoothstep(max(neckK * 2.25, 16.0), max(neckK * 0.35, 3.0), dDropOnly)
        * (1.0 - smoothstep(1.5, 4.5, d));
    float opaqueSealMask = smoothstep(-2.2, -0.75, dPillPx);
    float pillCutMask = hasPill
        ? mix(exactPillCut, max(exactPillCut, opaqueSealMask), opaqueSeal * inNeckFootprint)
        : 1.0;

    float aa = mix(0.65, 1.10, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    float shapeMask = coverage * pillCutMask;

    float liquidPresence = smoothstep(0.08, 0.56, morph);
    float shadowPillClip = hasPill
        ? smoothstep(0.5, 4.5, dPillPx) * (1.0 - edgeContact * 0.35 * (1.0 - smoothstep(2.0, 14.0, max(dPillPx, 0.0))))
        : 1.0;
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * shadowPillClip * liquidPresence;
    float shadowAlpha = shadowMask * shadowStrength;

    float nearPillSeam = hasPill ? (1.0 - smoothstep(2.0, 22.0, max(dPillPx, 0.0))) : 0.0;
    float seamBlend = clamp(
        max(nearPillSeam * smoothstep(0.0, 0.16, edgeContact), smoothstep(1.5, -0.5, dPillPx) * inNeckFootprint),
        0.0, 1.0
    );
    float frostedSeamAlpha = 0.0;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        float dx = abyss_open_sdf(
            px + vec2(1.5, 0.0), center, vec2(hw, hh), radius, morph, stretch,
            pillCenter, pillHalf, pillRadius, neckK, edgeContact, phase, tilt
        ) - d;
        float dy = abyss_open_sdf(
            px + vec2(0.0, 1.5), center, vec2(hw, hh), radius, morph, stretch,
            pillCenter, pillHalf, pillRadius, neckK, edgeContact, phase, tilt
        ) - d;
        liquidCol = shadeLiquid(
            px, hostPos, origin, axisT, axisN, sz, lightDir, center, vec2(hw, hh), radius,
            morph, edgeContact, dropR, d, dDropOnly, qDrop, q, vec2(dx, dy),
            shapeMask, shadowAlpha, surfAlpha, highlightStrength, 0.0, seamBlend, frostedSeamAlpha,
            backdropReady, backdropBlurPx
        );
    }

    return mix(liquidCol, exactCol, settleMix);
}

vec4 evalClose(
    float p,
    vec2 px,
    vec2 hostPos,
    vec2 origin,
    vec2 axisT,
    vec2 axisN,
    vec2 sz,
    vec2 lightDir,
    float anchorT,
    bool hasPill,
    vec2 pillCenter,
    vec2 pillHalf,
    float pillRadius,
    float floorN,
    float anchorFloorN,
    float capInset,
    float gap,
    float dropR,
    float baseRadius,
    float padT,
    float padN,
    float surfAlpha,
    float shadowStrength,
    float highlightStrength,
    float pillFrosted,
    float backdropReady,
    float backdropBlurPx,
    float phaseSeed,
    vec4 exactCol
) {
    if (p >= 0.915) {
        return vec4(0.0);
    }
    if (p <= 0.001) {
        return exactCol;
    }

    float startMix = 1.0 - smoothstep(0.0, 0.035, p);

    float swT = clamp(p / 0.14, 0.0, 1.0);
    float swell = sin(swT * 3.14159265);
    swell = swell * swell;

    float morphRaw = smoothstep(0.06, 0.44, p);
    float morph = morphRaw * morphRaw * (3.0 - 2.0 * morphRaw);

    float endRScale = clamp(max(pillHalf.y - capInset, 3.0) * 0.50 / max(dropR, 1.0), 0.26, 0.44);
    float rScale = mix(1.0, endRScale, smoothstep(0.76, 0.905, p));
    float dropRe = dropR * rScale;

    float travelDepth = clamp(sz.y * 0.28, min(sz.y * 0.44, dropR * 1.40), 42.0);
    float poiseCenterN = sz.y - travelDepth;
    float endCenterN = min(pillCenter.y + pillHalf.y * 0.16, anchorFloorN + max(pillHalf.y * 0.84, dropR * 1.05));
    float sinkT = smoothstep(0.40, 0.90, p);
    float dropCenterN = mix(poiseCenterN, endCenterN, sinkT);

    float xT = clamp((p - 0.06) / 0.56, 0.0, 1.0);
    float fallEaseX = xT * xT * (3.0 - 2.0 * xT);
    float centerT = mix(sz.x * 0.5, anchorT, fallEaseX);
    float centerN = mix(sz.y * 0.5, dropCenterN, morph);
    vec2 center = vec2(centerT, centerN);

    float rawStretch = smoothstep(0.10, 0.40, p) * (1.0 - smoothstep(0.66, 0.86, p));
    float hhEst = dropRe * (1.00 + 0.20 * rawStretch);
    float maxNeckK = clamp(min(dropR * 1.75, pillHalf.y * 1.50), 15.0, 28.0);
    float dPillCenter = abyss_pill_sdf(center, pillCenter, pillHalf, pillRadius);
    float distToPill = max(dPillCenter - hhEst, 0.0);
    float nearPill = 1.0 - smoothstep(0.0, max(maxNeckK * 0.82, 16.0), distToPill);
    float coalesce = nearPill * smoothstep(0.58, 0.92, morph) * smoothstep(0.32, 0.48, p);
    // Complete full geometric absorption inside the pill BEFORE StyledPopup's p=0.933 cutoff
    // (zero semi-transparent ghost dome fading out in place).
    float edgeContact = coalesce * (1.0 - smoothstep(0.78, 0.905, p));
    float neckK = maxNeckK * edgeContact;

    float stretch = rawStretch * (1.0 - coalesce * 0.85);
    float dropHH = dropRe * (1.00 + 0.22 * stretch);
    float hw = mix(sz.x * 0.5 + padT * swell, dropRe * 0.86, morph);
    float hh = mix(sz.y * 0.5 + padN * swell, dropHH, morph);
    float radiusBlend = sqrt(max(morph, 0.0)) * mix(1.0, morph, 0.30);
    float radius = mix(baseRadius, min(hw, hh), radiusBlend);

    float velT = (anchorT - sz.x * 0.5) * (6.0 * xT * (1.0 - xT) / 0.56);
    float velN = max(endCenterN - poiseCenterN, 36.0) * 1.35;
    float tilt = clamp(velT / max(velN, 88.0), -0.42, 0.42) * morph * (1.0 - edgeContact * 0.88);
    float phase = p * 7.5 + phaseSeed * 6.2831853;

    float d = abyss_close_sdf(
        px, center, vec2(hw, hh), radius, morph, stretch,
        pillCenter, pillHalf, pillRadius, neckK, coalesce, edgeContact, phase, tilt
    );
    if (d > 12.0) {
        return exactCol * startMix;
    }

    vec2 q = px - center;
    float relN = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
    float taper = abyss_close_taper(relN, morph, stretch, coalesce, phase);
    vec2 qDrop = vec2((q.x - q.y * tilt * 0.42) / taper, q.y);
    float dDropOnly = abyss_rbox(qDrop, vec2(hw, hh), radius) * mix(1.0, taper, 0.72);
    float dPillPx = abyss_pill_sdf(px, pillCenter, pillHalf, pillRadius);

    float effPillAlpha = (backdropReady > 0.5 && surfAlpha > 0.001)
        ? clamp(min(surfAlpha, 0.855) + clamp(surfAlpha / 0.12, 0.0, 1.0) * (1.0 - min(surfAlpha, 0.855)), 0.0, 1.0)
        : surfAlpha;
    float pillCov = 1.0 - smoothstep(-0.5, 0.5, dPillPx);
    float exactPillCut = clamp((1.0 - pillCov) / max(1.0 - pillCov * effPillAlpha, 0.001), 0.0, 1.0);
    float opaqueSeal = smoothstep(0.92, 0.99, effPillAlpha);
    float inNeckFootprint = smoothstep(max(neckK * 2.25, 16.0), max(neckK * 0.35, 3.0), dDropOnly)
        * (1.0 - smoothstep(1.5, 4.5, d));
    float opaqueSealMask = smoothstep(-2.2, -0.75, dPillPx);
    float pillCutMask = hasPill
        ? mix(exactPillCut, max(exactPillCut, opaqueSealMask), opaqueSeal * inNeckFootprint)
        : 1.0;

    float aa = mix(0.65, 1.10, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    // Geometry is already 100% submerged inside dPill < 0 by p=0.905; safety fade only for no-pill fallback
    float fallbackFade = hasPill ? 1.0 : (1.0 - smoothstep(0.84, 0.91, p));
    float shapeMask = coverage * pillCutMask * fallbackFade;

    float liquidPresence = smoothstep(0.08, 0.56, morph);
    float shadowPillClip = hasPill
        ? smoothstep(0.5, 4.5, dPillPx) * (1.0 - edgeContact * 0.35 * (1.0 - smoothstep(2.0, 14.0, max(dPillPx, 0.0))))
        : 1.0;
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * shadowPillClip * fallbackFade * liquidPresence;
    float shadowAlpha = shadowMask * shadowStrength;

    float nearPillSeam = hasPill ? (1.0 - smoothstep(2.0, 22.0, max(dPillPx, 0.0))) : 0.0;
    float seamBlend = clamp(
        max(nearPillSeam * smoothstep(0.0, 0.16, edgeContact), smoothstep(1.5, -0.5, dPillPx) * inNeckFootprint),
        0.0, 1.0
    );
    float frostedSeamAlpha = 0.0;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        float dx = abyss_close_sdf(
            px + vec2(1.5, 0.0), center, vec2(hw, hh), radius, morph, stretch,
            pillCenter, pillHalf, pillRadius, neckK, coalesce, edgeContact, phase, tilt
        ) - d;
        float dy = abyss_close_sdf(
            px + vec2(0.0, 1.5), center, vec2(hw, hh), radius, morph, stretch,
            pillCenter, pillHalf, pillRadius, neckK, coalesce, edgeContact, phase, tilt
        ) - d;
        liquidCol = shadeLiquid(
            px, hostPos, origin, axisT, axisN, sz, lightDir, center, vec2(hw, hh), radius,
            morph, edgeContact, dropR, d, dDropOnly, qDrop, q, vec2(dx, dy),
            shapeMask, shadowAlpha, surfAlpha, highlightStrength, 0.0, seamBlend, frostedSeamAlpha,
            backdropReady, backdropBlurPx
        );
    }

    return mix(liquidCol, exactCol, startMix);
}

// In-place Island Module liquid morph (morphMode == 1.0) centered at sz * 0.5.
vec4 evalIslandPillMorph(
    float p,
    float isClose,
    vec2 px,
    vec2 hostPos,
    vec2 origin,
    vec2 axisT,
    vec2 axisN,
    vec2 sz,
    vec2 lightDir,
    float baseRadius,
    float padT,
    float padN,
    float surfAlpha,
    float shadowStrength,
    float highlightStrength,
    float backdropReady,
    float backdropBlurPx,
    float phaseSeed,
    vec4 exactCol
) {
    if (isClose < 0.5) {
        if (p <= 0.001) return vec4(0.0);
        if (p >= 0.999) return exactCol;
    } else {
        if (p >= 0.94) return vec4(0.0);
        if (p <= 0.001) return exactCol;
    }

    float u = isClose < 0.5 ? p : (1.0 - p);
    float handoffMix = isClose < 0.5
        ? smoothstep(0.92, 0.995, p)
        : (1.0 - smoothstep(0.0, 0.04, p));

    float morphRaw = smoothstep(0.18, 0.78, u);
    float morph = 1.0 - morphRaw * morphRaw * (3.0 - 2.0 * morphRaw);

    float bell = sin(clamp(u / 0.76, 0.0, 1.0) * 3.14159265) * (1.0 - smoothstep(0.45, 0.80, u));
    float ovOpen = sin(clamp((u - 0.58) / 0.36, 0.0, 1.0) * 3.14159265);
    float ovClose = sin(clamp((p - 0.02) / 0.18, 0.0, 1.0) * 3.14159265);
    float overshoot = isClose < 0.5 ? (ovOpen * ovOpen) : (ovClose * ovClose);

    float minDim = min(sz.x, sz.y);
    float rCap = clamp(minDim * 0.42, 6.0, 15.0);
    float seedScale = mix(0.32, 1.0, smoothstep(0.0, 0.34, u));
    float seedR = max(3.0, rCap * seedScale);
    float hw = mix(sz.x * 0.5, seedR * (1.0 + 0.22 * bell), morph) + padT * overshoot;
    float hh = mix(sz.y * 0.5, seedR * (1.0 - 0.08 * bell), morph) + padN * overshoot;
    float radius = mix(baseRadius, min(hw, hh), morph);

    vec2 center = sz * 0.5;
    vec2 q = px - center;
    float relN = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
    float phase = u * 7.5 + phaseSeed * 6.2831853;
    float wobble = sin(relN * 4.2 + phase) * 0.032 * morph * (1.0 - smoothstep(0.55, 0.85, u));
    vec2 qDrop = vec2(q.x / clamp(1.0 + wobble, 0.85, 1.15), q.y);
    float d = abyss_rbox(qDrop, vec2(hw, hh), radius);
    if (d > 12.0)
        return exactCol * handoffMix;

    float aa = mix(0.65, 1.15, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    float visEnv = smoothstep(0.0, 0.10, u);
    float shapeMask = coverage * visEnv;

    float liquidPresence = smoothstep(0.08, 0.62, morph);
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * visEnv * liquidPresence;
    float shadowAlpha = shadowMask * shadowStrength;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        float dx = abyss_rbox(qDrop + vec2(1.5, 0.0), vec2(hw, hh), radius) - d;
        float dy = abyss_rbox(qDrop + vec2(0.0, 1.5), vec2(hw, hh), radius) - d;
        liquidCol = shadeLiquid(
            px, hostPos, origin, axisT, axisN, sz, lightDir, center, vec2(hw, hh), radius,
            morph, 0.0, rCap, d, d, qDrop, q, vec2(dx, dy),
            shapeMask, shadowAlpha, surfAlpha, highlightStrength, 1.0, 0.0, 0.0,
            backdropReady, backdropBlurPx
        );
    }

    return mix(liquidCol, exactCol, handoffMix);
}

// In-place Detached L-Bend Corner Island morph (morphMode == 2.0), preserving
// transparent inner desktop quadrant while flowing radially around corner apex.
vec4 evalIslandCornerMorph(
    float p,
    float isClose,
    vec2 hostPos,
    vec2 lightDir,
    vec2 apexHost,
    float minDim,
    float surfAlpha,
    float shadowStrength,
    float highlightStrength,
    float backdropReady,
    float backdropBlurPx,
    float phaseSeed
) {
    vec4 exactCol = sampleCard(hostPos, hostPos, surfAlpha, 1.0, 0.0, 0.0);
    if (isClose < 0.5) {
        if (p <= 0.001) return vec4(0.0);
        if (p >= 0.999) return exactCol;
    } else {
        if (p >= 0.94) return vec4(0.0);
        if (p <= 0.001) return exactCol;
    }

    float u = isClose < 0.5 ? p : (1.0 - p);
    float handoffMix = isClose < 0.5
        ? smoothstep(0.92, 0.995, p)
        : (1.0 - smoothstep(0.0, 0.04, p));

    float morphRaw = smoothstep(0.16, 0.78, u);
    float morph = 1.0 - morphRaw * morphRaw * (3.0 - 2.0 * morphRaw);
    float bell = sin(clamp(u / 0.76, 0.0, 1.0) * 3.14159265) * (1.0 - smoothstep(0.45, 0.80, u));
    float expand = mix(0.22, 1.0, smoothstep(0.12, 0.90, u)) + 0.028 * bell;

    vec2 rel = hostPos - apexHost;
    float dist = length(rel);
    vec2 dir = dist > 0.001 ? (rel / dist) : vec2(0.0, 1.0);
    float wave = sin(dist * 0.08 - u * 7.5 + phaseSeed * 6.2831853) * 3.2 * morph * (1.0 - morph * 0.4);
    vec2 samplePos = apexHost + rel / max(expand, 0.16) + vec2(-dir.y, dir.x) * wave;
    vec4 armSample = sampleCard(samplePos, hostPos, surfAlpha, 1.0, 0.0, 0.0);
    float armFade = smoothstep(0.10, 0.52, u);
    vec4 armCol = armSample * armFade;

    float dropMax = clamp(minDim * 0.16, 10.0, 18.0);
    float dropRad = max(3.0, dropMax * mix(0.32, 1.0, smoothstep(0.0, 0.30, u)));
    float dDrop = dist - dropRad;
    float aa = 0.95;
    float visEnv = smoothstep(0.0, 0.10, u);
    vec4 dropSurfCol = backdropReady > 0.5
        ? evalCardBg(hostPos, surfAlpha, backdropReady, backdropBlurPx)
        : vec4(themeSurface.rgb * surfAlpha, surfAlpha);
    float effDropSurfAlpha = dropSurfCol.a;
    float dropAlpha = (1.0 - smoothstep(-aa, aa, dDrop)) * morph * visEnv * (effDropSurfAlpha > 0.02 ? effDropSurfAlpha : 0.0);
    float dropShadow = exp(-max(dDrop, 0.0) * 0.28) * smoothstep(-aa, aa, dDrop)
        * (1.0 - smoothstep(6.0, 11.0, dDrop)) * morph * visEnv * shadowStrength;

    vec2 normal = dist > 0.001 ? dir : vec2(0.0, -1.0);
    float facing = clamp(dot(normal, lightDir) * 0.5 + 0.5, 0.0, 1.0);
    float innerDepth = max(-dDrop, 0.0);
    float contour = exp(-innerDepth * 0.30) * (0.08 + 0.30 * facing * facing);
    vec3 surfRgb = effDropSurfAlpha > 0.001 ? (dropSurfCol.rgb / effDropSurfAlpha) : themeSurface.rgb;
    vec3 accRgb = themeAccent.rgb;
    float surfaceLuma = dot(surfRgb, vec3(0.2126, 0.7152, 0.0722));
    float relief = clamp(highlightStrength, 0.0, 1.0);
    vec3 surfLifted = mix(surfRgb, accRgb, mix(0.08, 0.12, smoothstep(0.15, 0.65, surfaceLuma)));
    vec3 dropRgb = mix(surfRgb, surfLifted, contour * 0.16 * relief);
    dropRgb += mix(surfRgb, accRgb, 0.28) * (exp(-innerDepth * 0.78) * facing * facing * facing * 0.04 * relief);
    float totalDropA = clamp(dropAlpha + dropShadow * (1.0 - dropAlpha), 0.0, 1.0);
    vec4 dropCol = vec4(dropRgb * dropAlpha, totalDropA);

    vec4 blended = armCol + dropCol * (1.0 - clamp(armCol.a, 0.0, 1.0));
    return mix(blended, exactCol, handoffMix);
}

void main() {
    float pOpen = invInOutCubic(animState.x);
    float pClose = 1.0 - pOpen;
    float closeMix = clamp(animState.y, 0.0, 1.0);
    float edgeCode = animState.z;
    float phaseSeed = animState.w;

    float cardRadius = max(styleParams.x, 0.0);
    float surfAlpha = clamp(styleParams.y, 0.0, 1.0);
    float shadowStrength = surfAlpha > 0.02 ? max(styleParams.z, 0.0) : 0.0;
    float morphMode = styleParams.w;
    float highlightStrength = clamp(materialParams.x, 0.0, 1.0);
    float pillFrosted = clamp(materialParams.y, 0.0, 1.0);
    float pillRadiusOverride = max(materialParams.z, 0.0);
    float backdropBlurPx = materialParams.w;
    float backdropReady = clamp(backdropParams.z, 0.0, 1.0);

    vec2 hostPos = quadRect.xy + qt_TexCoord0 * quadRect.zw;

    // Resolve real Island pill rect (fall back to sourceRect when pillRect is omitted)
    bool hasExplicitPill = pillRect.z > 0.5 && pillRect.w > 0.5;
    bool hasSource = sourceRect.z > 0.5 && sourceRect.w > 0.5;
    vec4 effPill = hasExplicitPill ? pillRect : sourceRect;
    bool hasPill = effPill.z > 0.5 && effPill.w > 0.5;

    // 4-edge canonical (T, N) basis:
    // Popup occupies [0, sz.x] x [0, sz.y]; +N points TOWARD/INTO the Island pill.
    vec2 origin;
    vec2 axisT;
    vec2 axisN;
    vec2 sz;
    float rawSrcCenterT;
    vec2 pillCenterTN;
    vec2 pillHalfTN;

    if (edgeCode < 0.5) {
        // 0 = bottom edge (Island below popup, +N points down)
        origin = cardRect.xy;
        axisT = vec2(1.0, 0.0);
        axisN = vec2(0.0, 1.0);
        sz = max(cardRect.zw, vec2(1.0));
        rawSrcCenterT = (sourceRect.x + sourceRect.z * 0.5) - cardRect.x;
        pillCenterTN = vec2((effPill.x + effPill.z * 0.5) - cardRect.x,
                            (effPill.y + effPill.w * 0.5) - cardRect.y);
        pillHalfTN = vec2(effPill.z * 0.5, effPill.w * 0.5);
    } else if (edgeCode < 1.5) {
        // 1 = top edge (Island above popup, +N points up)
        origin = vec2(cardRect.x, cardRect.y + cardRect.w);
        axisT = vec2(1.0, 0.0);
        axisN = vec2(0.0, -1.0);
        sz = max(cardRect.zw, vec2(1.0));
        rawSrcCenterT = (sourceRect.x + sourceRect.z * 0.5) - cardRect.x;
        pillCenterTN = vec2((effPill.x + effPill.z * 0.5) - cardRect.x,
                            (cardRect.y + cardRect.w) - (effPill.y + effPill.w * 0.5));
        pillHalfTN = vec2(effPill.z * 0.5, effPill.w * 0.5);
    } else if (edgeCode < 2.5) {
        // 2 = right edge (Island right of popup, +N points right)
        origin = cardRect.xy;
        axisT = vec2(0.0, 1.0);
        axisN = vec2(1.0, 0.0);
        sz = max(vec2(cardRect.w, cardRect.z), vec2(1.0));
        rawSrcCenterT = (sourceRect.y + sourceRect.w * 0.5) - cardRect.y;
        pillCenterTN = vec2((effPill.y + effPill.w * 0.5) - cardRect.y,
                            (effPill.x + effPill.z * 0.5) - cardRect.x);
        pillHalfTN = vec2(effPill.w * 0.5, effPill.z * 0.5);
    } else {
        // 3 = left edge (Island left of popup, +N points left)
        origin = vec2(cardRect.x + cardRect.z, cardRect.y);
        axisT = vec2(0.0, 1.0);
        axisN = vec2(-1.0, 0.0);
        sz = max(vec2(cardRect.w, cardRect.z), vec2(1.0));
        rawSrcCenterT = (sourceRect.y + sourceRect.w * 0.5) - cardRect.y;
        pillCenterTN = vec2((effPill.y + effPill.w * 0.5) - cardRect.y,
                            (cardRect.x + cardRect.z) - (effPill.x + effPill.z * 0.5));
        pillHalfTN = vec2(effPill.w * 0.5, effPill.z * 0.5);
    }

    vec2 delta = hostPos - origin;
    vec2 px = vec2(dot(delta, axisT), dot(delta, axisN));

    vec2 screenLight = vec2(-0.4678, -0.8838);
    vec2 lightDir = vec2(dot(screenLight, axisT), dot(screenLight, axisN));

    float rawPillFaceN = hasPill ? (pillCenterTN.y - pillHalfTN.y) : (sz.y + 8.0);
    float gap = hasPill ? clamp(rawPillFaceN - sz.y, 0.0, 420.0) : 8.0;
    float floorN = hasPill ? rawPillFaceN : (sz.y + gap);
    if (!hasPill) {
        pillHalfTN = vec2(min(sz.x * 0.35, 32.0), 14.0);
        pillCenterTN = vec2(sz.x * 0.5, floorN + pillHalfTN.y);
    }
    float pillRadius = pillRadiusOverride > 0.5
        ? min(pillRadiusOverride, min(pillHalfTN.x, pillHalfTN.y))
        : min(pillHalfTN.x, pillHalfTN.y);

    float minDim = min(sz.x, sz.y);
    float dropR = clamp(minDim * 0.075, 8.5, 16.0);
    float rawAnchorT = hasSource ? rawSrcCenterT : (hasPill ? pillCenterTN.x : sz.x * 0.5);
    float isLinearPill = hasPill ? step(pillRadius + 4.0, pillHalfTN.x) : 0.0;
    float circleMargin = min(max(pillRadius * 0.82, dropR * 0.65), max(pillHalfTN.x - 0.5, 0.0));
    float linearMargin = min(max(pillRadius + dropR * 0.32, dropR * 0.85), max(pillHalfTN.x - 1.0, 0.0));
    float pillSafeMargin = mix(circleMargin, linearMargin, isLinearPill);
    float pillMinT = pillCenterTN.x - max(pillHalfTN.x - pillSafeMargin, 0.0);
    float pillMaxT = pillCenterTN.x + max(pillHalfTN.x - pillSafeMargin, 0.0);
    float anchorT = hasPill
        ? clamp(rawAnchorT, pillMinT, pillMaxT)
        : clamp(rawAnchorT, -48.0, sz.x + 48.0);
    float capDx = hasPill
        ? max(abs(anchorT - pillCenterTN.x) - max(pillHalfTN.x - pillRadius, 0.0), 0.0)
        : 0.0;
    float capInset = hasPill
        ? (pillRadius - sqrt(max(pillRadius * pillRadius - capDx * capDx, 0.0)))
        : 0.0;
    float anchorFloorN = floorN + capInset;

    float baseRadius = min(cardRadius, minDim * 0.5);
    float padT = clamp(sz.x * 0.014, 3.0, 8.0);
    float padN = min(clamp(sz.y * 0.014, 3.0, 8.0), max(gap - 2.0, 0.0));
    float directContent = morphMode >= 0.5 ? 1.0 : 0.0;

    // Exact settled card color for seamless handoff at settleMix / startMix
    vec4 exactCol = vec4(0.0);
    bool needExact = (closeMix < 0.999 && pOpen >= 0.920) || (closeMix > 0.001 && pClose <= 0.045);
    if (needExact) {
        if (directContent > 0.5) {
            exactCol = sampleCard(hostPos, hostPos, surfAlpha, 1.0, 0.0, 0.0);
        } else {
            float dExact = abyss_rbox(px - sz * 0.5, sz * 0.5, baseRadius);
            float cardCov = 1.0 - smoothstep(-0.75, 0.75, dExact);
            if (cardCov > 0.001) {
                exactCol = sampleCard(hostPos, hostPos, surfAlpha, 0.0, backdropReady, backdropBlurPx) * cardCov;
            }
        }
    }

    vec4 outCol;
    if (morphMode >= 1.5) {
        vec2 apexHost = hasSource
            ? clamp(sourceRect.xy, cardRect.xy, cardRect.xy + cardRect.zw)
            : (cardRect.xy + cardRect.zw * 0.5);
        if (closeMix <= 0.001) {
            outCol = evalIslandCornerMorph(pOpen, 0.0, hostPos, lightDir, apexHost, minDim, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed);
        } else if (closeMix >= 0.999) {
            outCol = evalIslandCornerMorph(pClose, 1.0, hostPos, lightDir, apexHost, minDim, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed);
        } else {
            vec4 oCol = evalIslandCornerMorph(pOpen, 0.0, hostPos, lightDir, apexHost, minDim, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed);
            vec4 cCol = evalIslandCornerMorph(pClose, 1.0, hostPos, lightDir, apexHost, minDim, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed);
            outCol = mix(oCol, cCol, closeMix);
        }
    } else if (morphMode >= 0.5) {
        float islandPadT = clamp(sz.x * 0.014, 2.0, 6.0);
        float islandPadN = clamp(sz.y * 0.014, 2.0, 6.0);
        if (closeMix <= 0.001) {
            outCol = evalIslandPillMorph(
                pOpen, 0.0, px, hostPos, origin, axisT, axisN, sz, lightDir,
                baseRadius, islandPadT, islandPadN, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed, exactCol
            );
        } else if (closeMix >= 0.999) {
            outCol = evalIslandPillMorph(
                pClose, 1.0, px, hostPos, origin, axisT, axisN, sz, lightDir,
                baseRadius, islandPadT, islandPadN, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed, exactCol
            );
        } else {
            vec4 oCol = evalIslandPillMorph(
                pOpen, 0.0, px, hostPos, origin, axisT, axisN, sz, lightDir,
                baseRadius, islandPadT, islandPadN, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed, exactCol
            );
            vec4 cCol = evalIslandPillMorph(
                pClose, 1.0, px, hostPos, origin, axisT, axisN, sz, lightDir,
                baseRadius, islandPadT, islandPadN, surfAlpha, shadowStrength, highlightStrength, backdropReady, backdropBlurPx, phaseSeed, exactCol
            );
            outCol = mix(oCol, cCol, closeMix);
        }
    } else if (closeMix <= 0.001) {
        outCol = evalOpen(
            pOpen, px, hostPos, origin, axisT, axisN, sz, lightDir, anchorT,
            hasPill, pillCenterTN, pillHalfTN, pillRadius, floorN, anchorFloorN, capInset, gap,
            dropR, baseRadius, padT, padN, surfAlpha, shadowStrength, highlightStrength, pillFrosted,
            backdropReady, backdropBlurPx, phaseSeed, exactCol
        );
    } else if (closeMix >= 0.999) {
        outCol = evalClose(
            pClose, px, hostPos, origin, axisT, axisN, sz, lightDir, anchorT,
            hasPill, pillCenterTN, pillHalfTN, pillRadius, floorN, anchorFloorN, capInset, gap,
            dropR, baseRadius, padT, padN, surfAlpha, shadowStrength, highlightStrength, pillFrosted,
            backdropReady, backdropBlurPx, phaseSeed, exactCol
        );
    } else {
        vec4 openCol = evalOpen(
            pOpen, px, hostPos, origin, axisT, axisN, sz, lightDir, anchorT,
            hasPill, pillCenterTN, pillHalfTN, pillRadius, floorN, anchorFloorN, capInset, gap,
            dropR, baseRadius, padT, padN, surfAlpha, shadowStrength, highlightStrength, pillFrosted,
            backdropReady, backdropBlurPx, phaseSeed, exactCol
        );
        vec4 closeCol = evalClose(
            pClose, px, hostPos, origin, axisT, axisN, sz, lightDir, anchorT,
            hasPill, pillCenterTN, pillHalfTN, pillRadius, floorN, anchorFloorN, capInset, gap,
            dropR, baseRadius, padT, padN, surfAlpha, shadowStrength, highlightStrength, pillFrosted,
            backdropReady, backdropBlurPx, phaseSeed, exactCol
        );
        outCol = mix(openCol, closeCol, closeMix);
    }

    fragColor = outCol * qt_Opacity;
}
