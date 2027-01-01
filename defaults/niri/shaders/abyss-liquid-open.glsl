/* alis:window-transition=abyss-liquid */
float abyss_open_screen_width() { return 0.0; }
float abyss_open_screen_height() { return 0.0; }
float abyss_bottom_edge_inset() { return 0.0; }
vec3 abyss_theme_surface() { return vec3(0.039, 0.047, 0.055); }
vec3 abyss_theme_accent() { return vec3(0.490, 0.722, 0.820); }
float abyss_theme_surface_opacity() { return 1.000; }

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

float abyss_open_taper(float relY, float morph, float stretch, float edgeContact, float phase) {
    float m2 = morph * morph;
    float tail = clamp((relY + 0.20) / 1.20, 0.0, 1.0);
    float tailCurve = tail * tail * (0.55 + 0.45 * tail);
    float wobble = sin(relY * 4.4 - phase) * 0.018 * m2 * (1.0 - edgeContact * 0.75);
    float pin = (0.26 + 0.10 * stretch) * (1.0 - edgeContact * 0.82);
    return clamp(1.0 - m2 * pin * tailCurve + wobble, 0.62, 1.06);
}

float abyss_edge_plane(vec2 p, float centerX, float floorY, float dropR, float edgeContact) {
    float spread = max(dropR * 3.4, 54.0);
    float dx = (p.x - centerX) / spread;
    float env = exp(-dx * dx * 1.25);
    float recede = 14.0 * (1.0 - smoothstep(0.0, 0.36, edgeContact));
    float surfaceY = floorY + 14.0 * (1.0 - env) + recede;
    return surfaceY - p.y;
}

float abyss_open_sdf(
    vec2 p,
    vec2 center,
    vec2 halfSz,
    float radius,
    float morph,
    float stretch,
    float floorY,
    float neckK,
    float edgeContact,
    float phase,
    float dropR,
    float tilt
) {
    vec2 q = p - center;
    float relY = clamp(q.y / max(halfSz.y, 1.0), -1.0, 1.0);
    float taper = abyss_open_taper(relY, morph, stretch, edgeContact, phase);
    vec2 qDrop = vec2((q.x + q.y * tilt * 0.45) / taper, q.y);
    float dDrop = abyss_rbox(qDrop, halfSz, radius) * mix(1.0, taper, 0.72);

    if (neckK > 0.01) {
        float dEdge = abyss_edge_plane(p, center.x, floorY, dropR, edgeContact);
        return abyss_smin(dDrop, dEdge, neckK);
    }
    return dDrop;
}

vec4 open_color(vec3 coords_geo, vec3 size_geo) {
    float p = clamp(niri_clamped_progress, 0.0, 1.0);
    if (p <= 0.001) {
        return vec4(0.0);
    }

    float settleMix = smoothstep(0.95, 0.995, p);
    vec4 exactCol = vec4(0.0);
    if (p >= 0.999 || settleMix > 0.0) {
        vec3 base_tex = niri_geo_to_tex * coords_geo;
        if (base_tex.x >= 0.0 && base_tex.x <= 1.0 && base_tex.y >= 0.0 && base_tex.y <= 1.0) {
            exactCol = texture2D(niri_tex, base_tex.st);
        }
        if (p >= 0.999) {
            return exactCol;
        }
    }

    vec2 sz = max(size_geo.xy, vec2(1.0));
    vec2 px = coords_geo.xy * sz;
    float minDim = min(sz.x, sz.y);
    float dropR = clamp(minDim * 0.048, 10.0, 21.0);

    /* Anchor floorY directly on the visible inner face of the bottom Screen Edge
     * (screenH - bottomInset), while extending coverage 4px underneath the Screen Edge
     * so zero seam or air gap can ever separate the liquid neck from the Screen Edge. */
    float quadTopY = (niri_input_to_geo * vec3(0.5, 0.0, 1.0)).y * sz.y;
    float quadBottomY = (niri_input_to_geo * vec3(0.5, 1.0, 1.0)).y * sz.y;
    float topExcess = max(-quadTopY, 0.0);
    float bottomExcess = max(quadBottomY - sz.y, 0.0);
    float symmetricPad = step(450.0, min(topExcess, bottomExcess))
        * (1.0 - step(8.0, abs(topExcess - bottomExcess)));
    float shortWin = 1.0 - smoothstep(320.0, 560.0, sz.y);
    float openPadBelow = mix(44.0, 96.0, shortWin);
    float screenH = abyss_open_screen_height();
    float bottomInset = clamp(abyss_bottom_edge_inset(), 0.0, 160.0);
    float winY = gl_FragCoord.y / max(niri_scale, 0.001) - px.y;
    float validScreenH = step(240.0, screenH)
        * step(-sz.y - 1024.0, winY)
        * step(winY, screenH + 1024.0);
    float physicalBottomY = screenH - winY;
    float exactBottomY = physicalBottomY - bottomInset;
    float fallbackFloorY = mix(quadBottomY, min(quadBottomY, sz.y + openPadBelow), symmetricPad);
    float rawFloorY = mix(fallbackFloorY, min(quadBottomY, exactBottomY), validScreenH);
    float maxFloorY = max(sz.y * 0.5 + 48.0, min(quadBottomY, sz.y + 2400.0));
    float floorY = clamp(rawFloorY, sz.y * 0.5 + 48.0, maxFloorY);

    float quadLeftX = (niri_input_to_geo * vec3(0.0, 0.5, 1.0)).x * sz.x;
    float quadRightX = (niri_input_to_geo * vec3(1.0, 0.5, 1.0)).x * sz.x;
    float screenW = abyss_open_screen_width();
    float winX = gl_FragCoord.x / max(niri_scale, 0.001) - px.x;
    float padMargin = max(dropR * 3.0, 44.0);
    float validScreenW = step(320.0, screenW)
        * step(-sz.x - 1024.0, winX)
        * step(winX, screenW + 1024.0);
    float desiredAnchorX = screenW * 0.5 - winX;
    float clampedAnchorX = clamp(desiredAnchorX, quadLeftX + padMargin, quadRightX - padMargin);
    float anchorX = mix(sz.x * 0.5, clampedAnchorX, validScreenW);
    float fullWidthLock = validScreenW * smoothstep(screenW * 0.68, screenW * 0.86, sz.x);
    float availGapX = max((screenW - sz.x) * 0.5, 0.0);
    float hasOuterSpace = mix(1.0, smoothstep(0.0, 10.0, availGapX), validScreenW);
    float padX = min(clamp(sz.x * 0.011, 8.0, 15.0), mix(15.0, max(availGapX - 1.0, 0.0), validScreenW));
    float padY = clamp(sz.y * 0.013, 8.0, 14.0) * hasOuterSpace;

    /* Spend ~62% of duration detaching smoothly from bottom screen center and rising into poise,
     * then morph briskly into the full window with crisp outer-spacing overshoot and settle */
    float invMorph = smoothstep(0.58, 0.90, p);
    float morph = 1.0 - (invMorph * invMorph * (3.0 - 2.0 * invMorph));

    float ovT = clamp((p - 0.78) / 0.19, 0.0, 1.0);
    float overshoot = sin(ovT * 3.14159265);
    overshoot = overshoot * overshoot;

    float stretch = smoothstep(0.06, 0.44, p) * (1.0 - smoothstep(0.62, 0.90, p));
    float dropHH = dropR * (1.00 + 0.30 * stretch);

    float startBotY = floorY + dropR * 0.78 + dropHH;
    float riseT = clamp(p / 0.88, 0.0, 1.0);
    float riseSmooth = riseT * riseT * (3.0 - 2.0 * riseT);
    float liftBell = smoothstep(0.08, 0.62, p) * morph;
    float extraLift = (1.0 - shortWin) * 68.0 * liftBell;
    float botY = mix(startBotY, sz.y, riseSmooth) - extraLift + padY * overshoot;
    float curH = mix(sz.y, 2.0 * dropHH, morph) + 2.0 * padY * overshoot;
    float topY = botY - curH;

    float baseRadius = min(12.0, minDim * 0.25);
    float hw = mix(sz.x * 0.5, dropR * 0.84, morph) + padX * overshoot;
    float hh = max(0.5 * (botY - topY), dropHH);
    float radiusBlend = sqrt(max(morph, 0.0)) * mix(1.0, morph, 0.30);
    float radius = mix(baseRadius, min(hw, hh), radiusBlend);

    float xT = clamp((p - 0.24) / 0.62, 0.0, 1.0);
    float riseEaseX = xT * xT * (3.0 - 2.0 * xT);
    float endCenterX = mix(sz.x * 0.5, clampedAnchorX, fullWidthLock * (1.0 - smoothstep(0.76, 0.94, p)));
    float centerX = mix(anchorX, endCenterX, riseEaseX);
    float centerY = 0.5 * (topY + botY);
    vec2 center = vec2(centerX, centerY);

    float gapToFloor = max(floorY - (centerY + hh), 0.0);
    float nearFloor = 1.0 - smoothstep(0.0, max(dropR * 2.05, 36.0), gapToFloor);
    float edgeContact = nearFloor * smoothstep(0.0, 0.08, p) * (1.0 - smoothstep(0.38, 0.52, p));
    float neckK = clamp(dropR * 2.25, 26.0, 46.0) * edgeContact;
    float velX = (endCenterX - anchorX) * (6.0 * xT * (1.0 - xT) / 0.62);
    float velY = max((floorY + dropR * 1.15) - sz.y * 0.5, 60.0) * 1.15;
    float tilt = clamp(velX / max(velY, 120.0), -0.46, 0.46) * morph * (1.0 - edgeContact * 0.88);
    float phase = p * 9.0 + niri_random_seed * 6.2831853;

    float d = abyss_open_sdf(px, center, vec2(hw, hh), radius, morph, stretch, floorY, neckK, edgeContact, phase, dropR, tilt);
    if (d > 12.0) {
        return exactCol * settleMix;
    }

    float surfOpacity = clamp(abyss_theme_surface_opacity(), 0.0, 1.0);
    float dropletOpacity = mix(1.0, surfOpacity, smoothstep(0.02, 0.18, surfOpacity));
    float opaqueEdgeSeal = smoothstep(0.92, 0.99, dropletOpacity);

    float aa = mix(0.65, 1.10, smoothstep(0.0, 0.22, morph));
    float coverage = 1.0 - smoothstep(-aa, aa, d);
    float underEdgeOverlap = min(bottomInset, 4.0) * validScreenH * opaqueEdgeSeal;
    float clipFloorY = min(floorY + underEdgeOverlap, mix(quadBottomY, physicalBottomY, validScreenH));
    float exactFloorClip = validScreenH * step(exactBottomY, quadBottomY - 2.0);
    float floorSoft = mix(mix(2.0, 6.0, shortWin * symmetricPad), mix(0.5, 1.5, opaqueEdgeSeal), exactFloorClip);
    float floorHi = mix(0.5, 1.5, opaqueEdgeSeal);
    float floorMask = 1.0 - smoothstep(clipFloorY - floorSoft, clipFloorY + floorHi, px.y);
    float aboveFloor = mix(floorMask, 1.0, smoothstep(0.48, 0.62, p));
    float fadeIn = smoothstep(0.0, 0.025, p);
    float shapeMask = coverage * aboveFloor * fadeIn;

    float liquidPresence = smoothstep(0.08, 0.56, morph);
    float nearFloorShadowFade = 1.0 - edgeContact * 0.72 * (1.0 - smoothstep(6.0, 38.0, max(floorY - px.y, 0.0)));
    float shadowFloorClip = (1.0 - smoothstep(floorY - 14.0, floorY - 2.0, px.y)) * nearFloorShadowFade;
    float shadowMask = exp(-max(d, 0.0) * 0.28) * smoothstep(-aa, aa, d)
        * (1.0 - smoothstep(6.0, 11.0, d)) * aboveFloor * shadowFloorClip * fadeIn * liquidPresence;
    float shadowAlpha = shadowMask * 0.24;

    vec4 liquidCol = vec4(0.0);
    if (shapeMask > 0.001 || shadowAlpha > 0.001) {
        vec2 q = px - center;
        float relY = clamp(q.y / max(hh, 1.0), -1.0, 1.0);
        float taper = abyss_open_taper(relY, morph, stretch, edgeContact, phase);
        vec2 qDrop = vec2((q.x + q.y * tilt * 0.45) / taper, q.y);
        float dDropOnly = abyss_rbox(qDrop, vec2(hw, hh), radius) * mix(1.0, taper, 0.72);
        float blendSpan = max(dropR * 0.95, 14.0);
        float inDrop = 1.0 - smoothstep(-blendSpan, blendSpan * 0.85, dDropOnly);
        float meniscusWeight = (1.0 - inDrop) * smoothstep(0.0, 0.08, edgeContact);

        vec2 localNorm = vec2(qDrop.x / max(hw, 1.0), q.y / max(hh, 1.0));
        float r2 = clamp(dot(localNorm, localNorm), 0.0, 1.6);
        vec2 lensNorm = localNorm * (1.0 - 0.14 * morph * max(0.0, 1.0 - r2 * 0.62));
        vec2 sampleGeo = clamp(lensNorm * 0.5 + 0.5, vec2(0.0), vec2(1.0));
        vec3 coords_tex = niri_geo_to_tex * vec3(sampleGeo, 1.0);

        vec4 texCol = vec4(0.0);
        if (coords_tex.x >= 0.0 && coords_tex.x <= 1.0 && coords_tex.y >= 0.0 && coords_tex.y <= 1.0) {
            texCol = texture2D(niri_tex, coords_tex.st);
        }

        float dx = abyss_open_sdf(px + vec2(1.5, 0.0), center, vec2(hw, hh), radius, morph, stretch, floorY, neckK, edgeContact, phase, dropR, tilt) - d;
        float dy = abyss_open_sdf(px + vec2(0.0, 1.5), center, vec2(hw, hh), radius, morph, stretch, floorY, neckK, edgeContact, phase, dropR, tilt) - d;
        vec2 normal = vec2(dx, dy);
        float nLen = length(normal);
        normal = nLen > 0.0001 ? (normal / nLen) : vec2(0.0, -1.0);

        /* Match Abyss Screen Edges flat matte material seamlessly across the junction */
        vec2 lightDir = vec2(-0.4678, -0.8838);
        float facing = clamp(dot(normal, lightDir) * 0.5 + 0.5, 0.0, 1.0);
        float f2 = facing * facing;
        float f3 = f2 * facing;
        float innerDepth = max(-d, 0.0);
        float contour = exp(-innerDepth * 0.30) * (0.08 + 0.30 * f2);
        float softSheen = exp(-innerDepth * 0.78) * f3;

        float bodyFillMix = smoothstep(0.14, 0.56, morph);
        float baseAlpha = mix(texCol.a, dropletOpacity, max(bodyFillMix, meniscusWeight));
        vec3 themeSurface = abyss_theme_surface();
        vec3 themeAccent = abyss_theme_accent();
        float surfaceLuma = dot(themeSurface, vec3(0.2126, 0.7152, 0.0722));

        float texValid = smoothstep(0.004, 0.35, texCol.a);
        vec3 unpremul = mix(themeSurface, texCol.rgb / max(texCol.a, 0.004), texValid);

        float seamPure = (1.0 - smoothstep(4.0, 34.0, max(floorY - px.y, 0.0))) * smoothstep(0.0, 0.16, edgeContact);
        float dropTint = clamp(liquidPresence * 1.02 + edgeContact * 0.55, 0.0, 1.0);
        float tintMix = mix(mix(dropTint, 1.0, meniscusWeight), 1.0, seamPure);
        vec3 shaded = mix(unpremul, themeSurface, tintMix);

        float relief = (1.0 - seamPure) * (1.0 - edgeContact * 0.85) * (1.0 - meniscusWeight) * liquidPresence;
        vec3 surfaceLifted = mix(themeSurface, themeAccent, mix(0.08, 0.12, smoothstep(0.15, 0.65, surfaceLuma)));
        vec3 rimTint = mix(themeSurface, themeAccent, 0.28);
        shaded = mix(shaded, surfaceLifted, contour * 0.12 * relief);
        shaded *= 1.0 - exp(-innerDepth * 0.18) * (1.0 - facing) * 0.04 * relief;
        shaded += rimTint * (softSheen * 0.03 + contour * 0.015) * relief;
        shaded = clamp(shaded, 0.0, 1.0);

        float bodyAlpha = clamp(baseAlpha * shapeMask, 0.0, 1.0);
        float finalAlpha = clamp(bodyAlpha + shadowAlpha * (1.0 - bodyAlpha), 0.0, 1.0);
        liquidCol = vec4(shaded * bodyAlpha, finalAlpha);
    }

    return mix(liquidCol, exactCol, settleMix);
}
