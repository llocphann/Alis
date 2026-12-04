#version 440

// Pocket-Dots Wallpaper Transition (`contagio` mode 0 & `perfil` Outline Character mode 1),
// ported from diegoMalagrida/pocket-dots (`shaders/wallfx.frag`) for Alis WallpaperCrossfader.
// In Alis, `source1` and `source2` are pre-cropped screen-aspect ShaderEffectSource textures,
// while `fieldTex` and `lineTex` for `perfil` live in the uncropped new image space (`mapCrop`).

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float progress;
    float wallfxMode;
    float sw;
    float sh;
    float fw;
    float fh;
    float lw;
    float lh;
    float wallfxGlow;
    float wallfxLineW;
    float wallfxSdRange;
    float wallfxSeed;
    vec4 mapCrop;
    vec4 wallfxEmber;
    vec4 wallfxInk;
} ubuf;

layout(binding = 1) uniform sampler2D source1;
layout(binding = 2) uniform sampler2D source2;
layout(binding = 3) uniform sampler2D fieldTex;
layout(binding = 4) uniform sampler2D lineTex;

const float PI = 3.14159265;

float escena(float x) {
    x = clamp(x, 0.0, 1.0);
    return x * x * (3.0 - 2.0 * x);
}

float hash(vec2 p) {
    return fract(sin(dot(p, vec2(127.1, 311.7)) + ubuf.wallfxSeed * 13.17) * 43758.5453);
}

float luma(vec3 c) {
    return dot(c, vec3(0.299, 0.587, 0.114));
}

vec2 cam(vec2 uv, float z) {
    return clamp(0.5 + (uv - 0.5) / max(z, 0.001), 0.0, 1.0);
}

vec3 oldAt(vec2 uv) {
    return texture(source1, clamp(uv, 0.0, 1.0)).rgb;
}

vec3 newAt(vec2 uv, float z) {
    return texture(source2, cam(uv, z)).rgb;
}

vec2 mapUv(vec2 uv, float z) {
    return clamp(ubuf.mapCrop.xy + cam(uv, z) * ubuf.mapCrop.zw, 0.0, 1.0);
}

float s16(vec2 texel) {
    vec2 lSize = max(vec2(ubuf.lw, ubuf.lh), vec2(1.0));
    texel = clamp(texel, vec2(0.0), lSize - 1.0);
    vec4 f = texture(lineTex, (texel + 0.5) / lSize);
    return (floor(f.g * 255.0 + 0.5) * 256.0 + floor(f.b * 255.0 + 0.5)) / 65535.0;
}

float surface(vec2 tuv) {
    vec2 lSize = max(vec2(ubuf.lw, ubuf.lh), vec2(1.0));
    vec2 p = tuv * lSize - 0.5;
    vec2 i = floor(p);
    vec2 f = p - i;
    return mix(
        mix(s16(i), s16(i + vec2(1.0, 0.0)), f.x),
        mix(s16(i + vec2(0.0, 1.0)), s16(i + vec2(1.0, 1.0)), f.x),
        f.y
    );
}

float lineParamAt(vec2 texel) {
    vec2 lSize = max(vec2(ubuf.lw, ubuf.lh), vec2(1.0));
    texel = clamp(texel, vec2(0.0), lSize - 1.0);
    return texture(lineTex, (texel + 0.5) / lSize).r;
}

// 4-tap coherent masked bilinear sample for lineTex.r while keeping wallfxLineImg.smooth == false
// (required so G/B 16-bit surface scalar in s16() stays bit-exact).
// Rejecting taps across Voronoi medial-seam parameter discontinuities prevents phantom contour dots.
float lineParamSmooth(vec2 tuv) {
    vec2 lSize = max(vec2(ubuf.lw, ubuf.lh), vec2(1.0));
    vec2 p = tuv * lSize - 0.5;
    vec2 i = floor(p);
    vec2 f = clamp(p - i, 0.0, 1.0);
    float r00 = lineParamAt(i);
    float r10 = lineParamAt(i + vec2(1.0, 0.0));
    float r01 = lineParamAt(i + vec2(0.0, 1.0));
    float r11 = lineParamAt(i + vec2(1.0, 1.0));
    float w00 = (1.0 - f.x) * (1.0 - f.y) * step(0.002, r00);
    float w10 = f.x * (1.0 - f.y) * step(0.002, r10);
    float w01 = (1.0 - f.x) * f.y * step(0.002, r01);
    float w11 = f.x * f.y * step(0.002, r11);
    float maxW = 0.0;
    float rRef = 0.0;
    if (w00 > maxW) { maxW = w00; rRef = r00; }
    if (w10 > maxW) { maxW = w10; rRef = r10; }
    if (w01 > maxW) { maxW = w01; rRef = r01; }
    if (w11 > maxW) { maxW = w11; rRef = r11; }
    if (maxW <= 0.0)
        return 0.0;
    w00 *= step(abs(r00 - rRef), 0.10);
    w10 *= step(abs(r10 - rRef), 0.10);
    w01 *= step(abs(r01 - rRef), 0.10);
    w11 *= step(abs(r11 - rRef), 0.10);
    float wSum = w00 + w10 + w01 + w11;
    if (wSum <= 0.0001)
        return 0.0;
    return (r00 * w00 + r10 * w10 + r01 * w01 + r11 * w11) / wSum;
}

float arrivalAt(vec2 c) {
    vec2 fSize = max(vec2(ubuf.fw, ubuf.fh), vec2(1.0));
    c = clamp(c, vec2(0.0), fSize - 1.0);
    vec4 f = texture(fieldTex, (c + 0.5) / fSize);
    return (floor(f.r * 255.0 + 0.5) * 256.0 + floor(f.g * 255.0 + 0.5)) / 65535.0;
}

vec3 contagion(vec2 uv, float t) {
    const float LIFE = 0.05;
    vec2 fSize = max(vec2(ubuf.fw, ubuf.fh), vec2(1.0));
    float energy = sin(PI * t);
    float T = escena(t) * (1.0 + LIFE + 0.01) - 0.01;
    float s = surface(uv);
    vec2 cell = floor(uv * fSize);
    float a = arrivalAt(cell);
    float flick = hash(cell);
    float eAlpha = max(0.0001, ubuf.wallfxEmber.a);
    vec3 emberRgb = ubuf.wallfxEmber.rgb / eAlpha;
    vec3 hot = mix(emberRgb, vec3(1.0), 0.18);
    vec3 c;
    if (a > T) {
        c = oldAt(uv);
        float ahead = a - T;
        if (flick > 0.985 && ahead < 0.02)
            c = mix(c, hot, (1.0 - ahead / 0.02) * 0.8 * ubuf.wallfxGlow * step(0.0, T));
    } else {
        c = newAt(uv, 1.0 + 0.025 * (1.0 - escena(t)));
        bool edge = max(
            max(arrivalAt(cell + vec2(1.0, 0.0)), arrivalAt(cell - vec2(1.0, 0.0))),
            max(arrivalAt(cell + vec2(0.0, 1.0)), arrivalAt(cell - vec2(0.0, 1.0)))
        ) > T;
        float life = clamp((T - a) / LIFE, 0.0, 1.0);
        float burn = (1.0 - life) * (1.0 - life) * (edge ? 1.0 : 0.55);
        c = mix(c, hot, burn * (0.55 + 0.45 * flick) * 0.85 * ubuf.wallfxGlow);
    }
    return c + emberRgb * 0.22 * ubuf.wallfxGlow * energy * exp(-abs(s - T) / 0.006);
}

vec3 outline(vec2 uv, float t) {
    float zCh = 1.0 + 0.03 * (1.0 - escena(t));
    float zBg = 1.0 + 0.015 * (1.0 - escena(t));
    vec2 uvCh = mapUv(uv, zCh);
    vec2 uvBg = mapUv(uv, zBg);
    vec4 f = texture(fieldTex, uvCh);
    float denom = max(ubuf.fw * max(ubuf.mapCrop.z, 0.001), 1.0);
    float sdPx = (f.b * 2.0 - 1.0) * ubuf.wallfxSdRange * max(ubuf.sw, 1.0) * zCh / denom;
    float fwSd = max(fwidth(sdPx), 0.75);
    float inside = clamp(0.5 - sdPx / fwSd, 0.0, 1.0);

    float back = escena(t / 0.18);
    vec3 st = oldAt(uv);
    st = mix(st, vec3(luma(st)), 0.25 * back) * (1.0 - 0.2 * back);

    // Act 2 (0.30..0.56): Cohesive subject materialization FIRST while background stays dimmed
    float Ti = escena((t - 0.30) / 0.26) * 1.08 - 0.04;
    float inReveal = 1.0 - smoothstep(Ti - 0.06, Ti + 0.06, f.g);
    vec3 cIn = mix(st, newAt(uv, zCh), inReveal);

    // Act 3 (0.54..0.98): Outward organic shockwave reveals background with subtle ember leading edge
    float To = escena((t - 0.54) / 0.44) * 1.06 - 0.03;
    float sOut = surface(uvBg);
    float outReveal = 1.0 - smoothstep(To - 0.018, To + 0.018, sOut);
    vec3 cOut = mix(st, newAt(uv, zBg), outReveal);
    vec3 c = mix(cOut, cIn, inside);

    float eAlpha = max(0.0001, ubuf.wallfxEmber.a);
    vec3 emberRgb = ubuf.wallfxEmber.rgb / eAlpha;
    float waveEnv = smoothstep(0.02, 0.14, To) * (1.0 - smoothstep(0.86, 1.02, To));
    float waveRim = exp(-abs(sOut - To) / 0.014) * waveEnv * 0.22 * ubuf.wallfxGlow * (1.0 - inside);
    c += emberRgb * waveRim;

    // Act 1 (0.02..0.34): Crisp silhouette sketch + comet pen-tip head, fading smoothly into Act 3
    float drawP = escena((t - 0.02) / 0.32);
    float lp = lineParamSmooth(uvCh);
    float fade = 1.0 - escena((t - 0.56) / 0.24);
    float iAlpha = max(0.0001, ubuf.wallfxInk.a);
    vec3 inkRgb = ubuf.wallfxInk.rgb / iAlpha;

    if (lp > 0.002 && fade > 0.001 && drawP > 0.001) {
        float revealFront = 1.0 - smoothstep(drawP - 0.018, drawP + 0.004, lp);
        if (revealFront > 0.001) {
            float halfW = max(ubuf.wallfxLineW * 0.55, 1.15);
            float dist = abs(sdPx);
            float core = 1.0 - smoothstep(halfW - fwSd * 0.65, halfW + fwSd * 0.65, dist);
            float haloBand = 1.0 - smoothstep(halfW + 0.4, halfW + 2.2 + fwSd * 0.6, dist);

            // Adaptive subtle contrast halo so the contour reads clearly on both bright snow and dark nights
            float bgL = luma(c);
            float inkL = luma(inkRgb);
            float lowContrast = 1.0 - smoothstep(0.16, 0.42, abs(inkL - bgL));
            vec3 haloCol = inkL > 0.5 ? vec3(0.04, 0.05, 0.07) : vec3(0.96, 0.97, 0.99);
            float haloStrength = haloBand * (1.0 - core * 0.6) * lowContrast * 0.36 * revealFront * fade;
            c = mix(c, haloCol, haloStrength);

            // Subtle illuminated pen-tip head while actively tracing
            float tipWindow = exp(-max(0.0, drawP - lp) / 0.042)
                * smoothstep(0.0, 0.06, drawP)
                * (1.0 - smoothstep(0.92, 1.0, drawP));
            vec3 penRgb = mix(inkRgb, vec3(1.0), 0.48 * tipWindow * ubuf.wallfxGlow);
            float tipHalo = (1.0 - smoothstep(halfW, halfW + 4.0, dist))
                * tipWindow * revealFront * 0.28 * ubuf.wallfxGlow * fade;

            c = mix(c, penRgb, clamp(core * 0.84 * revealFront * fade, 0.0, 1.0));
            c += penRgb * tipHalo;
        }
    }
    return c;
}

void main() {
    vec2 uv = qt_TexCoord0;
    float p = clamp(ubuf.progress, 0.0, 1.0);
    if (p <= 0.0001) {
        fragColor = texture(source1, uv) * ubuf.qt_Opacity;
        return;
    }
    if (p >= 0.9999) {
        fragColor = texture(source2, uv) * ubuf.qt_Opacity;
        return;
    }
    vec3 c = ubuf.wallfxMode < 0.5 ? contagion(uv, p) : outline(uv, p);
    fragColor = vec4(clamp(c, 0.0, 1.0), 1.0) * ubuf.qt_Opacity;
}
