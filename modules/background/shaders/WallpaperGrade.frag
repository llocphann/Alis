#version 440

// Live non-destructive wallpaper grading shader (0-FBO bypass when all params neutral).
// Supports Brightness, Contrast, Saturation, Hue rotation, Material Theme Tint,
// and smooth radial Vignette. Intentionally omits Dim (owned by EffectsConfig / dimOverlay).
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    float brightness;    // -0.5 .. 0.5 (neutral 0.0)
    float contrast;      //  0.5 .. 1.8 (neutral 1.0)
    float saturation;    //  0.0 .. 2.0 (neutral 1.0)
    float hueRad;        // -pi  .. pi  (neutral 0.0)
    float tintStrength;  //  0.0 .. 1.0 (neutral 0.0)
    float vignette;      //  0.0 .. 1.0 (neutral 0.0)
    vec4 tintColor;      // Premultiplied QColor from Material theme
} ubuf;

layout(binding = 1) uniform sampler2D source;

vec3 rotateHue(vec3 col, float angle) {
    if (abs(angle) < 0.0001)
        return col;
    const vec3 k = vec3(0.57735026919);
    float cosA = cos(angle);
    float sinA = sin(angle);
    return col * cosA + cross(k, col) * sinA + k * dot(k, col) * (1.0 - cosA);
}

void main() {
    vec4 tex = texture(source, qt_TexCoord0);
    float a = tex.a;
    vec3 rgb = a > 0.0001 ? (tex.rgb / a) : vec3(0.0);

    // 1. Brightness
    rgb += vec3(ubuf.brightness);

    // 2. Contrast around neutral mid-gray
    rgb = (rgb - 0.5) * ubuf.contrast + 0.5;

    // 3. Perceptual Rec.709 saturation
    float luma = dot(rgb, vec3(0.2126, 0.7152, 0.0722));
    rgb = mix(vec3(luma), rgb, ubuf.saturation);

    // 4. Branchless Rodrigues hue rotation
    rgb = rotateHue(rgb, ubuf.hueRad);

    // 5. Material theme tint (preserves luminance structure)
    float tStr = clamp(ubuf.tintStrength, 0.0, 1.0);
    if (tStr > 0.0001) {
        float ta = max(ubuf.tintColor.a, 0.0001);
        vec3 tintRgb = ubuf.tintColor.rgb / ta;
        float tLuma = clamp(dot(rgb, vec3(0.2126, 0.7152, 0.0722)), 0.0, 1.0);
        vec3 tinted = mix(tintRgb * (0.28 + 0.72 * tLuma), mix(rgb, tintRgb, 0.45), 0.5);
        rgb = mix(rgb, tinted, tStr * 0.65);
    }

    // 6. Smooth elliptical radial vignette
    float vig = clamp(ubuf.vignette, 0.0, 1.0);
    if (vig > 0.0001) {
        vec2 d = (qt_TexCoord0 - 0.5) * vec2(1.18, 1.04);
        float edge = smoothstep(0.36, 1.12, length(d));
        rgb *= (1.0 - edge * vig * 0.76);
    }

    rgb = clamp(rgb, 0.0, 1.0);
    fragColor = vec4(rgb * a, a) * ubuf.qt_Opacity;
}
