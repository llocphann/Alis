#version 440
// Abyss Liquid droplet emergence / re-absorption shader for Island (detached)
// module popups across all 4 screen edges (bottom=0, top=1, right=2, left=3).
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 quadRect;      // (x, y, w, h) ShaderEffect bounds in host space
    vec4 cardRect;      // (x, y, w, h) popup floatingCardRect in host space
    vec4 contentRect;   // (x, y, w, h) contentFrame bounds in host space
    vec4 sourceRect;    // (x, y, w, h) Island Module bounds in host space
    vec4 animState;     // (progress, closeMix, edgeCode, phaseSeed)
    vec4 styleParams;   // (cardRadius, surfaceOpacity, shadowStrength, unused)
    vec4 themeSurface;  // (r, g, b, 1.0) AbyssStyle.surfaceDeep
    vec4 themeAccent;   // (r, g, b, 1.0) Appearance.colors.colPrimary
};

layout(binding = 1) uniform sampler2D contentTex;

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
    float tail = clamp((relN + 0.22) / 1.22, 0.0, 1.0);
    float tailCurve = tail * tail * (0.65 + 0.35 * tail);
    float wobble = sin(relN * 4.4 - phase) * 0.022 * m2 * (1.0 - edgeContact * 0.55);
    float pin = (0.50 + 0.20 * stretch) * (1.0 - edgeContact * 0.35);
    return clamp(1.0 - m2 * pin * tailCurve + wobble, 0.28, 1.08);
}

float abyss_close_taper(float relN, float morph, float stretch, float edgeContact, float phase) {
    float m2 = morph * morph;
    float m3 = m2 * morph;
    float tail = clamp((-relN + 0.22) / 1.22, 0.0, 1.0);
    float tailCurve = tail * tail * (0.65 + 0.35 * tail);
    float pourPhase = morph * (1.0 - morph) * 4.0;
    float pourBot = clamp((relN + 0.15) / 1.15, 0.0, 1.0);
    float pourCurve = pourBot * pourBot;
    float wobble = sin(relN * 4.4 + phase) * 0.022 * m2 * (1.0 - edgeContact * 0.60);
    float taperDrop = m3 * (0.52 + 0.20 * stretch) * tailCurve;
    float taperPour = pourPhase * 0.26 * pourCurve;
    return clamp(1.0 - taperDrop - taperPour + wobble, 0.28, 1.08);
}

float abyss_meniscus(
    vec2 p,
    float centerT,
    float floorN,
    float edgeContact,
    float cuspRise,
    float spread,
    float sinkLo,
    float sinkHi
) {
    float dx = (p.x - centerT) / max(spread, 1.0);
    float env = exp(-dx * dx * 1.35);
    float baseSink = 9.0;
    float surfaceN = floorN + baseSink
        - env * (cuspRise + baseSink * smoothstep(sinkLo, sinkHi, edgeContact));
    return surfaceN - p.y;
}

float abyss_open_sdf(
    vec2 p,
    vec2 center,
    vec2 halfSz,
    float radius,
    float morph,
    float stretch,
    float floorN,
    float edgeContact,
    float phase,
    float dropR,
    float tilt,
    float cuspRise,
    float spread
) {
    vec2 q = p - center;
    float relN = clamp(q.y / max(halfSz.y, 1.0), -1.0, 1.0);
    float taper = abyss_open_taper(relN, morph, stretch, edgeContact, phase);
    vec2 qDrop = vec2((q.x + q.y * tilt * 0.45) / taper, q.y);
    float dDrop = abyss_rbox(qDrop, halfSz, radius) * mix(1.0, taper, 0.72);

    if (edgeContact > 0.001) {
        float dCusp = abyss_meniscus(p, center.x, floorN, edgeContact, cuspRise, spread, 0.18, 0.48);
        float neckK = clamp(dropR * 1.65, 22.0, 34.0) * smoothstep(0.0, 0.36, edgeContact);
        return abyss_smin(dDrop, dCusp, neckK);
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
    float floorN,
    float edgeContact,
    float phase,
    float dropR,
    float tilt,
    float cuspRise,
    float spread
) {
    vec2 q = p - center;
    float relN = clamp(q.y / max(halfSz.y, 1.0), -1.0, 1.0);
    float taper = abyss_close_taper(relN, morph, stretch, edgeContact, phase);
    vec2 qDrop = vec2((q.x - q.y * tilt * 0.45) / taper, q.y);
    float dDrop = abyss_rbox(qDrop, halfSz, radius) * mix(1.0, taper, 0.72);

    if (edgeContact > 0.001) {
        float dCusp = abyss_meniscus(p, center.x, floorN, edgeContact, cuspRise, spread, 0.12, 0.42);
        float neckK = clamp(dropR * 1.65, 22.0, 34.0) * smoothstep(0.0, 0.36, edgeContact);
        return abyss_smin(dDrop, dCusp, neckK);
    }
    return dDrop;
}

// Premultiplied Porter-Duff composite of contentTex over cardBg in host space.
vec4 sampleCard(vec2 sampleHostPos, float surfAlpha) {
    vec2 uv = (sampleHostPos - contentRect.xy) / max(contentRect.zw, vec2(1.0));
    float inContent = step(0.0, uv.x) * step(uv.x, 1.0) * step(0.0, uv.y) * step(uv.y, 1.0);
    vec4 fg = inContent > 0.5
        ? texture(contentTex, clamp(uv, vec2(0.0005), vec2(0.9995)))
        : vec4(0.0);
    vec4 cardBg = vec4(themeSurface.rgb * surfAlpha, surfAlpha);
    return fg + cardBg * (1.0 - clamp(fg.a, 0.0, 1.0));
}

vec4 shadeLiquid(
    vec2 px,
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
    float surfAlpha
) {
    float blendSpan = max(dropR * 0.95, 14.0);
    float inDrop = 1.0 - smoothstep(-blendSpan, blendSpan * 0.85, dDropOnly);
    float meniscusWeight = (1.0 - inDrop) * smoothstep(0.0, 0.08, edgeContact);

    vec2 localNorm = vec2(qDrop.x / max(halfSz.x, 1.0), q.y / max(halfSz.y, 1.0));
    float r2 = clamp(dot(localNorm, localNorm), 0.0, 1.6);
    vec2 lensNorm = localNorm * (1.0 - 0.16 * morph * max(0.0, 1.0 - r2 * 0.62));
    vec2 sampleTN = clamp(lensNorm * 0.5 + 0.5, vec2(0.0), vec2(1.0)) * sz;
    vec2 sampleHostPos = origin + sampleTN.x * axisT + sampleTN.y * axisN;
    vec4 texCol = sampleCard(sampleHostPos, surfAlpha);

    float nLen = length(grad);
    vec2 normal = nLen > 0.0001 ? (grad / nLen) : vec2(0.0, -1.0);

    // Auto-themed Abyss Screen Edges material (zero harsh white reflection)
    float facing = clamp(dot(normal, lightDir) * 0.5 + 0.5, 0.0, 1.0);
    float f2 = facing * facing;
    float f3 = f2 * facing;
    float innerDepth = max(-d, 0.0);
    float contour = exp(-innerDepth * 0.30) * (0.08 + 0.30 * f2);
    float softSheen = exp(-innerDepth * 0.78) * f3;

    float bodyFillMix = smoothstep(0.18, 0.68, morph);
    float dropletOpacity = surfAlpha > 0.02 ? min(0.96, surfAlpha + 0.14) : 0.0;
    float meniscusOpacity = surfAlpha > 0.02 ? min(1.0, surfAlpha + 0.18) : 0.0;
    float baseAlpha = mix(
        texCol.a,
        max(texCol.a, mix(dropletOpacity, meniscusOpacity, meniscusWeight)),
        max(bodyFillMix, meniscusWeight)
    );

    vec3 surfRgb = themeSurface.rgb;
    vec3 accRgb = themeAccent.rgb;
    float surfaceLuma = dot(surfRgb, vec3(0.2126, 0.7152, 0.0722));

    vec2 refTN0 = vec2(0.30, 0.70) * sz;
    vec2 refTN1 = vec2(0.70, 0.70) * sz;
    vec4 refSum = sampleCard(origin + refTN0.x * axisT + refTN0.y * axisN, surfAlpha)
        + sampleCard(origin + refTN1.x * axisT + refTN1.y * axisN, surfAlpha);
    vec3 winTone = refSum.a > 0.008 ? (refSum.rgb / refSum.a) : surfRgb;
    float toneLuma = dot(winTone, vec3(0.2126, 0.7152, 0.0722));
    vec3 mutedTone = mix(vec3(toneLuma), winTone, 0.28);

    vec3 surfaceLifted = mix(surfRgb, accRgb, mix(0.10, 0.14, smoothstep(0.15, 0.65, surfaceLuma)));
    vec3 rimTint = mix(surfRgb, accRgb, 0.36);
    vec3 abyssLiquidBody = mix(surfRgb, mutedTone * 0.18 + surfRgb * 0.86, 0.18 * (1.0 - meniscusWeight));

    float surfacePresence = smoothstep(0.02, 0.18, surfAlpha);
    float texValid = smoothstep(0.004, 0.08, texCol.a);
    vec3 unpremul = mix(winTone, texCol.rgb / max(texCol.a, 0.004), texValid);

    float liquidPresence = smoothstep(0.10, 0.64, morph);
    float dropTint = clamp(liquidPresence * 0.78 + edgeContact * 0.42, 0.0, 1.0);
    float tintMix = mix(dropTint, 1.0, meniscusWeight) * surfacePresence;
    float glassWeight = max(liquidPresence, meniscusWeight) * surfacePresence;
    float rimFade = 1.0 - meniscusWeight * 0.78;
    vec3 shaded = mix(unpremul, abyssLiquidBody, tintMix);
    shaded = mix(shaded, surfaceLifted, contour * 0.32 * glassWeight);
    shaded *= 1.0 - exp(-innerDepth * 0.16) * (1.0 - facing) * 0.14 * glassWeight;
    shaded += rimTint * (softSheen * 0.09 + contour * 0.04) * glassWeight * rimFade;
    shaded = clamp(shaded, 0.0, 1.0);

    float bodyAlpha = clamp(baseAlpha * shapeMask, 0.0, 1.0);
    float finalAlpha = clamp(bodyAlpha + shadowAlpha * (1.0 - bodyAlpha), 0.0, 1.0);
    return vec4(shaded * bodyAlpha, finalAlpha);
}

vec4 evalOpen(
    float p,
    vec2 px,
    vec2 origin,
    vec2 axisT,
    vec2 axisN,
    vec2 sz,
    vec2 lightDir,
    float anchorT,
    float floorN,
    float gap,
    float dropR,
    float baseRadius,
    float padT,
    float padN,
    float spread,
    float surfAlpha,
    float shadowStrength,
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

    float invMorph = smoothstep(0.26, 0.78, p);
    float morph = 1.0 - (invMorph * invMorph * (3.0 - 2.0 * invMorph));

    float ovT = clamp((p - 0.58) / 0.37, 0.0, 1.0);
    float overshoot = sin(ovT * 3.14159265);
    overshoot = overshoot * overshoot;

    float stretch = sin(clamp(p / 0.76, 0.0, 1.0) * 3.14159265) * (1.0 - smoothstep(0.40, 0.76, p));
    float dropHH = dropR * (1.04 + 0.44 * stretch);

    float startBotN = floorN + dropR * 0.10 + dropHH;
    float riseT = clamp(p / 0.76, 0.0, 1.0);
    float riseSmooth = riseT * riseT * (3.0 - 2.0 * riseT);
    float liftBell = sin(clamp(p / 0.65, 0.0, 1.0) * 3.14159265);
    liftBell = liftBell * liftBell;
    float extraLift = clamp(gap * 0.65, 4.0, 12.0) * liftBell;

    float botN = mix(startBotN, sz.y, riseSmooth) - extraLift + padN * overshoot;
    float curH = mix(sz.y, 2.0 * dropHH, morph) + 2.0 * padN * overshoot;
    float topN = botN - curH;

    float hw = mix(sz.x * 0.5, dropR * 0.76, morph) + padT * overshoot;
    float hh = max(0.5 * (botN - topN), dropHH);
    float radiusBlend = sqrt(max(morph, 0.0)) * mix(1.0, morph, 0.30);
    float radius = mix(baseRadius, min(hw, hh), radiusBlend);

    float xT = clamp((p - 0.14) / 0.66, 0.0, 1.0);
    float riseEaseX = xT * xT * (3.0 - 2.0 * xT);
    float centerT = mix(anchorT, sz.x * 0.5, riseEaseX);
    float centerN = 0.5 * (topN + botN);
    vec2 center = vec2(centerT, centerN);

    float gapToFloor = max(floorN - (centerN + hh), 0.0);
    float nearFloor = 1.0 - smoothstep(0.0, max(dropR * 1.15, 16.0), gapToFloor);
    float edgeContact = nearFloor * smoothstep(0.0, 0.05, p) * (1.0 - smoothstep(0.24, 0.44, p));
    float cuspRise = edgeContact * clamp(gap * 0.85 + dropR * 0.35, 6.0, 14.0);

    float velT = (sz.x * 0.5 - anchorT) * (6.0 * xT * (1.0 - xT) / 0.66);
    float velN = max((floorN + dropR * 0.10) - sz.y * 0.5, 48.0) * 1.15;
    float tilt = clamp(velT / max(velN, 96.0), -0.45, 0.45) * morph * (1.0 - edgeContact * 0.85);
    float phase = p * 7.5 + phaseSeed * 6.2831853;

    float d = abyss_open_sdf(
        px, center, vec2(hw, hh), radius, morph, stretch,
        floorN, edgeContact, phase, dropR, tilt, cuspRise, spread
    );
    if (d > 12.0) {
        return exactCol * settleMix;
    }

    float aa = mix(0.65, 1.15, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    // Strict Island clip so meniscus/droplet never paints over the Island Module
    float aboveFloor = 1.0 - smoothstep(floorN - 1.5, floorN + 1.5, px.y);
    float fadeIn = smoothstep(0.0, 0.06, p);
    float shapeMask = coverage * aboveFloor * fadeIn;

    float liquidPresence = smoothstep(0.10, 0.64, morph);
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * aboveFloor * fadeIn * liquidPresence;
    float shadowAlpha = shadowMask * shadowStrength;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        vec2 q = px - center;
        float relN = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
        float taper = abyss_open_taper(relN, morph, stretch, edgeContact, phase);
        vec2 qDrop = vec2((q.x + q.y * tilt * 0.45) / taper, q.y);
        float dDropOnly = abyss_rbox(qDrop, vec2(hw, hh), radius) * mix(1.0, taper, 0.72);
        float dx = abyss_open_sdf(
            px + vec2(1.5, 0.0), center, vec2(hw, hh), radius, morph, stretch,
            floorN, edgeContact, phase, dropR, tilt, cuspRise, spread
        ) - d;
        float dy = abyss_open_sdf(
            px + vec2(0.0, 1.5), center, vec2(hw, hh), radius, morph, stretch,
            floorN, edgeContact, phase, dropR, tilt, cuspRise, spread
        ) - d;
        liquidCol = shadeLiquid(
            px, origin, axisT, axisN, sz, lightDir, center, vec2(hw, hh), radius,
            morph, edgeContact, dropR, d, dDropOnly, qDrop, q, vec2(dx, dy),
            shapeMask, shadowAlpha, surfAlpha
        );
    }

    return mix(liquidCol, exactCol, settleMix);
}

vec4 evalClose(
    float p,
    vec2 px,
    vec2 origin,
    vec2 axisT,
    vec2 axisN,
    vec2 sz,
    vec2 lightDir,
    float anchorT,
    float floorN,
    float gap,
    float dropR,
    float baseRadius,
    float padT,
    float padN,
    float spread,
    float surfAlpha,
    float shadowStrength,
    float phaseSeed,
    vec4 exactCol
) {
    if (p >= 0.932) {
        return vec4(0.0);
    }
    if (p <= 0.001) {
        return exactCol;
    }

    float startMix = 1.0 - smoothstep(0.0, 0.035, p);

    float swT = clamp(p / 0.16, 0.0, 1.0);
    float swell = sin(swT * 3.14159265);
    swell = swell * swell;

    float morphRaw = smoothstep(0.07, 0.55, p);
    float morph = morphRaw * morphRaw * (3.0 - 2.0 * morphRaw);

    float stretch = sin(clamp((p - 0.09) / 0.74, 0.0, 1.0) * 3.14159265)
        * smoothstep(0.14, 0.42, p) * (1.0 - smoothstep(0.72, 0.91, p));
    float dropHH = dropR * (1.04 + 0.44 * stretch);

    float endCenterN = floorN + dropR * 0.92;
    float endBotN = endCenterN + dropHH;
    float bt = clamp((p - 0.09) / 0.74, 0.0, 1.0);
    float botEase = bt * bt * (0.28 + 0.72 * bt);
    float botN = mix(sz.y, endBotN, botEase) + padN * swell;
    float curH = mix(sz.y, 2.0 * dropHH, morph) + 2.0 * padN * swell;
    float topN = botN - curH;

    float hw = mix(sz.x * 0.5, dropR * 0.76, morph) + padT * swell;
    float hh = max(0.5 * (botN - topN), dropHH);
    float radiusBlend = sqrt(max(morph, 0.0)) * mix(1.0, morph, 0.30);
    float radius = mix(baseRadius, min(hw, hh), radiusBlend);

    float xT = clamp((p - 0.09) / 0.64, 0.0, 1.0);
    float fallEaseX = xT * xT * (3.0 - 2.0 * xT);
    float centerT = mix(sz.x * 0.5, anchorT, fallEaseX);
    float centerN = 0.5 * (topN + botN);
    vec2 center = vec2(centerT, centerN);

    float gapToFloor = max(floorN - (centerN + hh), 0.0);
    float nearFloor = 1.0 - smoothstep(0.0, max(dropR * 0.85, 13.0), gapToFloor);
    // Complete touchdown and fade-out cleanly before p=0.937 (offsetScale=0.999
    // under InOutCubic, where StyledPopup terminates _lingerVisible).
    float edgeContact = nearFloor * smoothstep(0.62, 0.92, morph)
        * smoothstep(0.48, 0.66, p) * (1.0 - smoothstep(0.83, 0.928, p));
    float cuspRise = edgeContact * clamp(gap * 0.85 + dropR * 0.35, 6.0, 14.0);

    float velT = (anchorT - sz.x * 0.5) * (6.0 * xT * (1.0 - xT) / 0.64);
    float velN = max(endCenterN - sz.y * 0.5, 48.0) * (1.25 * max(bt, 0.15));
    float tilt = clamp(velT / max(velN, 96.0), -0.45, 0.45) * morph * (1.0 - edgeContact * 0.85);
    float phase = p * 7.5 + phaseSeed * 6.2831853;

    float d = abyss_close_sdf(
        px, center, vec2(hw, hh), radius, morph, stretch,
        floorN, edgeContact, phase, dropR, tilt, cuspRise, spread
    );
    if (d > 12.0) {
        return exactCol * startMix;
    }

    float aa = mix(0.65, 1.15, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    float aboveFloor = 1.0 - smoothstep(floorN - 1.5, floorN + 1.5, px.y);
    float fadeOut = 1.0 - smoothstep(0.83, 0.928, p);
    float shapeMask = coverage * aboveFloor * fadeOut;

    float liquidPresence = smoothstep(0.10, 0.64, morph);
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * aboveFloor * fadeOut * liquidPresence;
    float shadowAlpha = shadowMask * shadowStrength;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        vec2 q = px - center;
        float relN = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
        float taper = abyss_close_taper(relN, morph, stretch, edgeContact, phase);
        vec2 qDrop = vec2((q.x - q.y * tilt * 0.45) / taper, q.y);
        float dDropOnly = abyss_rbox(qDrop, vec2(hw, hh), radius) * mix(1.0, taper, 0.72);
        float dx = abyss_close_sdf(
            px + vec2(1.5, 0.0), center, vec2(hw, hh), radius, morph, stretch,
            floorN, edgeContact, phase, dropR, tilt, cuspRise, spread
        ) - d;
        float dy = abyss_close_sdf(
            px + vec2(0.0, 1.5), center, vec2(hw, hh), radius, morph, stretch,
            floorN, edgeContact, phase, dropR, tilt, cuspRise, spread
        ) - d;
        liquidCol = shadeLiquid(
            px, origin, axisT, axisN, sz, lightDir, center, vec2(hw, hh), radius,
            morph, edgeContact, dropR, d, dDropOnly, qDrop, q, vec2(dx, dy),
            shapeMask, shadowAlpha, surfAlpha
        );
    }

    return mix(liquidCol, exactCol, startMix);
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

    vec2 hostPos = quadRect.xy + qt_TexCoord0 * quadRect.zw;

    // 4-edge canonical (T, N) basis:
    // Popup occupies [0, sz.x] x [0, sz.y]; Island inward face sits at N = floorN = sz.y + gap.
    vec2 origin;
    vec2 axisT;
    vec2 axisN;
    vec2 sz;
    float rawSrcCenterT;
    float rawSrcFaceN;
    float rawSrcSpan;

    if (edgeCode < 0.5) {
        // 0 = bottom edge (Island below popup, +N points down)
        origin = cardRect.xy;
        axisT = vec2(1.0, 0.0);
        axisN = vec2(0.0, 1.0);
        sz = max(cardRect.zw, vec2(1.0));
        rawSrcCenterT = (sourceRect.x + sourceRect.z * 0.5) - cardRect.x;
        rawSrcFaceN = sourceRect.y - cardRect.y;
        rawSrcSpan = sourceRect.z;
    } else if (edgeCode < 1.5) {
        // 1 = top edge (Island above popup, +N points up)
        origin = vec2(cardRect.x, cardRect.y + cardRect.w);
        axisT = vec2(1.0, 0.0);
        axisN = vec2(0.0, -1.0);
        sz = max(cardRect.zw, vec2(1.0));
        rawSrcCenterT = (sourceRect.x + sourceRect.z * 0.5) - cardRect.x;
        rawSrcFaceN = (cardRect.y + cardRect.w) - (sourceRect.y + sourceRect.w);
        rawSrcSpan = sourceRect.z;
    } else if (edgeCode < 2.5) {
        // 2 = right edge (Island right of popup, +N points right)
        origin = cardRect.xy;
        axisT = vec2(0.0, 1.0);
        axisN = vec2(1.0, 0.0);
        sz = max(vec2(cardRect.w, cardRect.z), vec2(1.0));
        rawSrcCenterT = (sourceRect.y + sourceRect.w * 0.5) - cardRect.y;
        rawSrcFaceN = sourceRect.x - cardRect.x;
        rawSrcSpan = sourceRect.w;
    } else {
        // 3 = left edge (Island left of popup, +N points left)
        origin = vec2(cardRect.x + cardRect.z, cardRect.y);
        axisT = vec2(0.0, 1.0);
        axisN = vec2(-1.0, 0.0);
        sz = max(vec2(cardRect.w, cardRect.z), vec2(1.0));
        rawSrcCenterT = (sourceRect.y + sourceRect.w * 0.5) - cardRect.y;
        rawSrcFaceN = (cardRect.x + cardRect.z) - (sourceRect.x + sourceRect.z);
        rawSrcSpan = sourceRect.w;
    }

    vec2 delta = hostPos - origin;
    vec2 px = vec2(dot(delta, axisT), dot(delta, axisN));

    vec2 screenLight = vec2(-0.4678, -0.8838);
    vec2 lightDir = vec2(dot(screenLight, axisT), dot(screenLight, axisN));

    bool hasSource = sourceRect.z > 0.5 && sourceRect.w > 0.5;
    float gap = hasSource ? clamp(rawSrcFaceN - sz.y, 0.0, 420.0) : 8.0;
    float floorN = sz.y + gap;
    float anchorT = hasSource ? clamp(rawSrcCenterT, -48.0, sz.x + 48.0) : (sz.x * 0.5);
    float srcSpan = hasSource ? max(rawSrcSpan, 16.0) : min(sz.x, 64.0);

    float minDim = min(sz.x, sz.y);
    float dropR = clamp(minDim * 0.055, 9.0, 18.0);
    float baseRadius = min(cardRadius, minDim * 0.5);
    float spread = clamp(srcSpan * 0.42, 14.0, max(dropR * 2.4, 28.0));
    float padT = clamp(sz.x * 0.014, 3.0, 8.0);
    float padN = min(clamp(sz.y * 0.014, 3.0, 8.0), max(gap - 1.5, 0.0));

    // Exact settled card color for seamless handoff at settleMix / startMix
    vec4 exactCol = vec4(0.0);
    bool needExact = (closeMix < 0.999 && pOpen >= 0.935) || (closeMix > 0.001 && pClose <= 0.040);
    if (needExact) {
        float dExact = abyss_rbox(px - sz * 0.5, sz * 0.5, baseRadius);
        float cardCov = 1.0 - smoothstep(-0.75, 0.75, dExact);
        if (cardCov > 0.001) {
            exactCol = sampleCard(hostPos, surfAlpha) * cardCov;
        }
    }

    vec4 outCol;
    if (closeMix <= 0.001) {
        outCol = evalOpen(
            pOpen, px, origin, axisT, axisN, sz, lightDir, anchorT, floorN, gap,
            dropR, baseRadius, padT, padN, spread, surfAlpha, shadowStrength, phaseSeed, exactCol
        );
    } else if (closeMix >= 0.999) {
        outCol = evalClose(
            pClose, px, origin, axisT, axisN, sz, lightDir, anchorT, floorN, gap,
            dropR, baseRadius, padT, padN, spread, surfAlpha, shadowStrength, phaseSeed, exactCol
        );
    } else {
        vec4 openCol = evalOpen(
            pOpen, px, origin, axisT, axisN, sz, lightDir, anchorT, floorN, gap,
            dropR, baseRadius, padT, padN, spread, surfAlpha, shadowStrength, phaseSeed, exactCol
        );
        vec4 closeCol = evalClose(
            pClose, px, origin, axisT, axisN, sz, lightDir, anchorT, floorN, gap,
            dropR, baseRadius, padT, padN, spread, surfAlpha, shadowStrength, phaseSeed, exactCol
        );
        outCol = mix(openCol, closeCol, closeMix);
    }

    fragColor = outCol * qt_Opacity;
}
