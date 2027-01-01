#version 440
// Instant Alis Auto-Theme recoloring shader for cached CartoDB / OSM map tiles.
// Maps perceptual luminance & water/park chroma onto Alis theme tokens with zero
// tile re-downloads when wallpaper or Light/Dark mode changes.

layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 colLand;    // Alis colLayer1Base
    vec4 colRoad;    // Alis colLayer2 / elevated road tint
    vec4 colWater;   // Subtle cool/primary-tinted water surface
    vec4 colInk;     // Alis colOnLayer1 (labels & highways)
    vec4 colAccent;  // Alis colPrimary (subtle arterial accent)
    float darkMode;  // 1.0 = Dark theme, 0.0 = Light theme
    float tintStrength; // 0.0 = original tile, 1.0 = full Alis auto-theme
};

layout(binding = 1) uniform sampler2D source;

void main() {
    vec4 tex = texture(source, qt_TexCoord0);
    vec3 rgb = tex.rgb / max(tex.a, 0.0001);

    // Perceptual luminance
    float lum = dot(rgb, vec3(0.299, 0.587, 0.114));

    // Detect cool water & warm/green park hints from the raster tile
    float blueBias = clamp((rgb.b - max(rgb.r, rgb.g)) * 4.5, 0.0, 1.0);
    float greenBias = clamp((rgb.g - max(rgb.r, rgb.b)) * 3.5, 0.0, 1.0);

    vec3 themed;
    if (darkMode > 0.5) {
        // CartoDB dark_all: water ~0.098, land ~0.149, roads ~0.188..0.28, labels ~0.45..0.80
        float waterT = clamp((1.0 - smoothstep(0.092, 0.138, lum)) + blueBias * 0.85, 0.0, 1.0);
        float roadT = smoothstep(0.155, 0.275, lum);
        float labelT = smoothstep(0.30, 0.66, lum);

        vec3 base = mix(colLand.rgb, colRoad.rgb, roadT);
        base = mix(base, colWater.rgb, waterT * 0.92);
        base = mix(base, mix(colLand.rgb, colAccent.rgb, 0.16), greenBias * 0.35);
        themed = mix(base, colInk.rgb, labelT * 0.90);
    } else {
        // CartoDB light_all (Positron): water ~0.84 (#d4dadc, b>r), land ~0.945,
        // highways ~0.99 (#ffffff), road casings/minor ~0.78..0.90, labels ~0.25..0.55
        float darkFeature = 1.0 - lum;
        float coolWater = smoothstep(0.012, 0.042, rgb.b - rgb.r)
            * smoothstep(0.68, 0.78, lum)
            * (1.0 - smoothstep(0.89, 0.935, lum));
        float waterT = clamp(max(coolWater, blueBias * 1.45), 0.0, 1.0);
        float whiteRoadT = smoothstep(0.962, 0.992, lum) * (1.0 - waterT);
        float casingRoadT = smoothstep(0.075, 0.22, darkFeature) * (1.0 - waterT);
        float roadT = clamp(max(whiteRoadT * 0.88, casingRoadT * 0.75), 0.0, 1.0);
        float labelT = smoothstep(0.32, 0.68, darkFeature);

        vec3 base = mix(colLand.rgb, colRoad.rgb, roadT);
        base = mix(base, colWater.rgb, waterT * 0.92);
        base = mix(base, mix(colLand.rgb, colAccent.rgb, 0.14), greenBias * 0.32);
        themed = mix(base, colInk.rgb, labelT * 0.90);
    }

    vec3 outRgb = mix(rgb, themed, clamp(tintStrength, 0.0, 1.0));
    fragColor = vec4(outRgb * tex.a, tex.a) * qt_Opacity;
}
