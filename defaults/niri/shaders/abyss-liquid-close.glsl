/* alis:window-transition=abyss-liquid */
vec3 abyss_theme_surface() { return vec3(0.039, 0.047, 0.055); }
vec3 abyss_theme_accent() { return vec3(0.490, 0.722, 0.820); }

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

float abyss_close_taper(float relY, float morph, float stretch, float edgeContact, float phase) {
    float m2 = morph * morph;
    float m3 = m2 * morph;
    float tail = clamp((-relY + 0.22) / 1.22, 0.0, 1.0);
    float tailCurve = tail * tail * (0.65 + 0.35 * tail);
    float pourPhase = morph * (1.0 - morph) * 4.0;
    float pourBot = clamp((relY + 0.15) / 1.15, 0.0, 1.0);
    float pourCurve = pourBot * pourBot;
    float wobble = sin(relY * 4.4 + phase) * 0.022 * m2 * (1.0 - edgeContact * 0.60);
    float taperDrop = m3 * (0.52 + 0.20 * stretch) * tailCurve;
    float taperPour = pourPhase * 0.26 * pourCurve;
    return clamp(1.0 - taperDrop - taperPour + wobble, 0.28, 1.08);
}

float abyss_close_meniscus(vec2 p, float centerX, float floorY, float edgeContact, float dropR) {
    float cuspRise = edgeContact * clamp(dropR * 0.72, 9.0, 16.0);
    float spread = max(dropR * 2.85, 44.0);
    float dx = (p.x - centerX) / spread;
    float env = exp(-dx * dx * 1.35);
    float baseSink = 10.0;
    float surfaceY = floorY + baseSink - env * (cuspRise + baseSink * smoothstep(0.12, 0.42, edgeContact));
    return surfaceY - p.y;
}

float abyss_close_sdf(
    vec2 p,
    vec2 center,
    vec2 halfSz,
    float radius,
    float morph,
    float stretch,
    float floorY,
    float edgeContact,
    float phase,
    float dropR,
    float tilt
) {
    vec2 q = p - center;
    float relY = clamp(q.y / max(halfSz.y, 1.0), -1.0, 1.0);
    float taper = abyss_close_taper(relY, morph, stretch, edgeContact, phase);
    vec2 qDrop = vec2((q.x - q.y * tilt * 0.45) / taper, q.y);
    float dDrop = abyss_rbox(qDrop, halfSz, radius) * mix(1.0, taper, 0.72);

    if (edgeContact > 0.001) {
        float dCusp = abyss_close_meniscus(p, center.x, floorY, edgeContact, dropR);
        float neckK = clamp(dropR * 1.65, 22.0, 36.0) * smoothstep(0.0, 0.36, edgeContact);
        return abyss_smin(dDrop, dCusp, neckK);
    }
    return dDrop;
}

vec4 close_color(vec3 coords_geo, vec3 size_geo) {
    float p = clamp(niri_clamped_progress, 0.0, 1.0);
    if (p >= 0.999) {
        return vec4(0.0);
    }

    vec2 sz = max(size_geo.xy, vec2(1.0));
    vec2 px = coords_geo.xy * sz;

    /* Exact physical output viewport bounds in window-local logical pixels */
    vec2 viewLeftTop = (niri_input_to_geo * vec3(0.0, 0.0, 1.0)).xy * sz;
    vec2 viewRightBottom = (niri_input_to_geo * vec3(1.0, 1.0, 1.0)).xy * sz;
    float viewLeftX = viewLeftTop.x;
    float viewRightX = viewRightBottom.x;
    float viewW = max(viewRightX - viewLeftX, 1.0);
    float viewTopY = viewLeftTop.y;
    float anchorX = clamp((viewLeftX + viewRightX) * 0.5, -2400.0, sz.x + 2400.0);
    float floorY = clamp(viewRightBottom.y, sz.y * 0.5 + 48.0, sz.y + 2400.0);

    /* Cancel Niri horizontal-view-movement scroll drift while closing:
     * lock wide/full columns to exact screen center and keep narrower columns inside viewport bounds */
    float halfFit = min(sz.x * 0.5, viewW * 0.5);
    float clampedScreenCX = clamp(sz.x * 0.5 - viewLeftX, halfFit, viewW - halfFit);
    float fullWidthLock = smoothstep(viewW * 0.68, viewW * 0.86, sz.x);
    float startScreenCX = mix(clampedScreenCX, viewW * 0.5, fullWidthLock);
    float startCenterX = viewLeftX + startScreenCX;

    float startMix = 1.0 - smoothstep(0.0, 0.035, p);
    vec4 exactCol = vec4(0.0);
    if (p <= 0.001 || startMix > 0.0) {
        vec2 exactGeo = vec2((px.x - startCenterX) / sz.x + 0.5, coords_geo.y);
        vec3 base_tex = niri_geo_to_tex * vec3(exactGeo, 1.0);
        if (base_tex.x >= 0.0 && base_tex.x <= 1.0 && base_tex.y >= 0.0 && base_tex.y <= 1.0) {
            exactCol = texture2D(niri_tex, base_tex.st);
        }
        if (p <= 0.001) {
            return exactCol;
        }
    }

    float minDim = min(sz.x, sz.y);
    float dropR = clamp(minDim * 0.048, 10.0, 21.0);
    float baseRadius = min(12.0, minDim * 0.25);

    /* Available outer spacing between window and screen edges */
    float availGapX = max((viewW - sz.x) * 0.5, 0.0);
    float availGapY = min(max(-viewTopY, 0.0), max(floorY - sz.y, 0.0));
    float padX = min(clamp(sz.x * 0.011, 8.0, 15.0), max(availGapX - 1.0, 0.0));
    float padY = min(clamp(sz.y * 0.013, 8.0, 14.0), max(availGapY - 1.0, 0.0));

    /* Phase 1: elastic anticipation swell outward into outer spacing (0..0.18, peak at 0.09) */
    float swT = clamp(p / 0.18, 0.0, 1.0);
    float swell = sin(swT * 3.14159265);
    swell = swell * swell;

    /* Phase 2: direct downward pour/condensation into compact teardrop (0.08..0.60) */
    float morphRaw = smoothstep(0.08, 0.60, p);
    float morph = morphRaw * morphRaw * (3.0 - 2.0 * morphRaw);

    float stretch = sin(clamp((p - 0.10) / 0.80, 0.0, 1.0) * 3.14159265)
        * smoothstep(0.16, 0.46, p) * (1.0 - smoothstep(0.76, 0.98, p));
    float dropHH = dropR * (1.04 + 0.44 * stretch);

    /* Anchor botY down at/below window bottom (never retreating up into mid-window) while topY drains down */
    float endCenterY = floorY + dropR * 0.45;
    float endBotY = endCenterY + dropHH;
    float bt = clamp((p - 0.10) / 0.75, 0.0, 1.0);
    float botEase = bt * bt * (0.28 + 0.72 * bt);
    float botY = mix(sz.y, endBotY, botEase) + padY * swell;
    float curH = mix(sz.y, 2.0 * dropHH, morph) + 2.0 * padY * swell;
    float topY = botY - curH;

    float hw = mix(sz.x * 0.5, dropR * 0.76, morph) + padX * swell;
    float hh = max(0.5 * (botY - topY), dropHH);
    float radiusBlend = sqrt(max(morph, 0.0)) * mix(1.0, morph, 0.30);
    float radius = mix(baseRadius, min(hw, hh), radiusBlend);

    float xT = clamp((p - 0.10) / 0.68, 0.0, 1.0);
    float fallEaseX = xT * xT * (3.0 - 2.0 * xT);
    float centerX = mix(startCenterX, anchorX, fallEaseX);
    float centerY = 0.5 * (topY + botY);
    vec2 center = vec2(centerX, centerY);

    float gapToFloor = max(floorY - (centerY + hh), 0.0);
    float nearFloor = 1.0 - smoothstep(0.0, max(dropR * 0.85, 14.0), gapToFloor);
    float edgeContact = nearFloor * smoothstep(0.65, 0.94, morph)
        * smoothstep(0.52, 0.70, p) * (1.0 - smoothstep(0.90, 0.995, p));
    float velX = (anchorX - startCenterX) * (6.0 * xT * (1.0 - xT) / 0.68);
    float velY = max(endCenterY - sz.y * 0.5, 60.0) * (1.25 * max(bt, 0.15));
    float tilt = clamp(velX / max(velY, 120.0), -0.50, 0.50) * morph * (1.0 - edgeContact * 0.85);
    float phase = p * 7.5 + niri_random_seed * 6.2831853;

    float d = abyss_close_sdf(px, center, vec2(hw, hh), radius, morph, stretch, floorY, edgeContact, phase, dropR, tilt);
    if (d > 12.0) {
        return exactCol * startMix;
    }

    float aa = mix(0.65, 1.15, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    float aboveFloor = 1.0 - smoothstep(floorY - 1.5, floorY + 1.5, px.y);
    float fadeOut = 1.0 - smoothstep(0.90, 0.995, p);
    float shapeMask = coverage * aboveFloor * fadeOut;

    float liquidPresence = smoothstep(0.10, 0.64, morph);
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * aboveFloor * fadeOut * liquidPresence;
    float shadowAlpha = shadowMask * 0.28;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        vec2 q = px - center;
        float relY = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
        float taper = abyss_close_taper(relY, morph, stretch, edgeContact, phase);
        vec2 qDrop = vec2((q.x - q.y * tilt * 0.45) / taper, q.y);
        float dDropOnly = abyss_rbox(qDrop, vec2(hw, hh), radius) * mix(1.0, taper, 0.72);
        float blendSpan = max(dropR * 0.95, 14.0);
        float inDrop = 1.0 - smoothstep(-blendSpan, blendSpan * 0.85, dDropOnly);
        float meniscusWeight = (1.0 - inDrop) * smoothstep(0.0, 0.08, edgeContact);

        vec2 localNorm = vec2(qDrop.x / max(hw, 1.0), q.y / max(hh, 1.0));
        float r2 = clamp(dot(localNorm, localNorm), 0.0, 1.6);
        vec2 lensNorm = localNorm * (1.0 - 0.16 * morph * max(0.0, 1.0 - r2 * 0.62));
        vec2 sampleGeo = clamp(lensNorm * 0.5 + 0.5, vec2(0.0), vec2(1.0));
        vec3 coords_tex = niri_geo_to_tex * vec3(sampleGeo, 1.0);

        vec4 texCol = vec4(0.0);
        if (coords_tex.x >= 0.0 && coords_tex.x <= 1.0 && coords_tex.y >= 0.0 && coords_tex.y <= 1.0) {
            texCol = texture2D(niri_tex, coords_tex.st);
        }

        float dx = abyss_close_sdf(px + vec2(1.5, 0.0), center, vec2(hw, hh), radius, morph, stretch, floorY, edgeContact, phase, dropR, tilt) - d;
        float dy = abyss_close_sdf(px + vec2(0.0, 1.5), center, vec2(hw, hh), radius, morph, stretch, floorY, edgeContact, phase, dropR, tilt) - d;
        vec2 normal = vec2(dx, dy);
        float nLen = length(normal);
        normal = nLen > 0.0001 ? (normal / nLen) : vec2(0.0, -1.0);

        /* Auto-themed Abyss Screen Edges material with subtle theme-tinted contour (no harsh white glare) */
        vec2 lightDir = vec2(-0.4678, -0.8838);
        float facing = clamp(dot(normal, lightDir) * 0.5 + 0.5, 0.0, 1.0);
        float f2 = facing * facing;
        float f3 = f2 * facing;
        float innerDepth = max(-d, 0.0);
        float contour = exp(-innerDepth * 0.30) * (0.08 + 0.30 * f2);
        float softSheen = exp(-innerDepth * 0.78) * f3;

        float bodyFillMix = smoothstep(0.18, 0.68, morph);
        float baseAlpha = mix(texCol.a, max(texCol.a, mix(0.94, 1.0, meniscusWeight)), max(bodyFillMix, meniscusWeight));
        vec3 themeSurface = abyss_theme_surface();
        vec3 themeAccent = abyss_theme_accent();
        float surfaceLuma = dot(themeSurface, vec3(0.2126, 0.7152, 0.0722));

        vec3 refCoord0 = niri_geo_to_tex * vec3(0.30, 0.70, 1.0);
        vec3 refCoord1 = niri_geo_to_tex * vec3(0.70, 0.70, 1.0);
        vec4 refS0 = (refCoord0.x >= 0.0 && refCoord0.x <= 1.0 && refCoord0.y >= 0.0 && refCoord0.y <= 1.0)
            ? texture2D(niri_tex, refCoord0.st) : vec4(0.0);
        vec4 refS1 = (refCoord1.x >= 0.0 && refCoord1.x <= 1.0 && refCoord1.y >= 0.0 && refCoord1.y <= 1.0)
            ? texture2D(niri_tex, refCoord1.st) : vec4(0.0);
        vec4 refSum = refS0 + refS1;
        vec3 winTone = refSum.a > 0.008 ? (refSum.rgb / refSum.a) : themeSurface;
        float toneLuma = dot(winTone, vec3(0.2126, 0.7152, 0.0722));
        vec3 mutedTone = mix(vec3(toneLuma), winTone, 0.28);

        vec3 surfaceLifted = mix(themeSurface, themeAccent, mix(0.10, 0.14, smoothstep(0.15, 0.65, surfaceLuma)));
        vec3 rimTint = mix(themeSurface, themeAccent, 0.36);
        vec3 abyssLiquidBody = mix(themeSurface, mutedTone * 0.18 + themeSurface * 0.86, 0.18 * (1.0 - meniscusWeight));

        float texValid = smoothstep(0.004, 0.35, texCol.a);
        vec3 unpremul = mix(winTone, texCol.rgb / max(texCol.a, 0.004), texValid);

        float dropTint = clamp(liquidPresence * 0.78 + edgeContact * 0.42, 0.0, 1.0);
        float tintMix = mix(dropTint, 1.0, meniscusWeight);
        float glassWeight = max(liquidPresence, meniscusWeight);
        float rimFade = 1.0 - meniscusWeight * 0.78;
        vec3 shaded = mix(unpremul, abyssLiquidBody, tintMix);
        shaded = mix(shaded, surfaceLifted, contour * 0.32 * glassWeight);
        shaded *= 1.0 - exp(-innerDepth * 0.16) * (1.0 - facing) * 0.14 * glassWeight;
        shaded += rimTint * (softSheen * 0.09 + contour * 0.04) * glassWeight * rimFade;
        shaded = clamp(shaded, 0.0, 1.0);

        float bodyAlpha = clamp(baseAlpha * shapeMask, 0.0, 1.0);
        float finalAlpha = clamp(bodyAlpha + shadowAlpha * (1.0 - bodyAlpha), 0.0, 1.0);
        liquidCol = vec4(shaded * bodyAlpha, finalAlpha);
    }

    return mix(liquidCol, exactCol, startMix);
}
