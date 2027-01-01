#version 440
// Local shadow-bridge mask for AbyssDetachedIslandSurface (linear/circle pills &
// detached cornerWrap L-bends) and outer floating AbyssBodyHost cards during
// translucent Island Popup / OSD liquid neck attachment. Supports up to 2
// simultaneous necks and optional pure-shadow white-caster stripping.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;

layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec4 itemBounds;   // (w, h, edge0: 0=bottom,1=top,2=right,3=left, edge1)
    vec4 bridge0;      // (centerAlongLocal, halfWidth, faceCoordLocal, strength)
    vec4 bridge1;      // (centerAlongLocal, halfWidth, faceCoordLocal, strength)
    vec4 extraParams;  // (stripWhiteCaster, 0, 0, 0)
};

layout(binding = 1) uniform sampler2D source;

float bridgeCut(vec2 p, float edgeCode, vec4 br) {
    float strength = clamp(br.w, 0.0, 1.0);
    if (strength <= 0.001) {
        return 0.0;
    }
    float alongCoord;
    float inwardDist;
    if (edgeCode < 0.5) {
        // bottom edge: popup is ABOVE face -> suppress shadow at p.y <= face + 4
        alongCoord = p.x;
        inwardDist = (br.z + 4.0) - p.y;
    } else if (edgeCode < 1.5) {
        // top edge: popup is BELOW face -> suppress shadow at p.y >= face - 4
        alongCoord = p.x;
        inwardDist = p.y - (br.z - 4.0);
    } else if (edgeCode < 2.5) {
        // right edge: popup is LEFT of face -> suppress shadow at p.x <= face + 4
        alongCoord = p.y;
        inwardDist = (br.z + 4.0) - p.x;
    } else {
        // left edge: popup is RIGHT of face -> suppress shadow at p.x >= face - 4
        alongCoord = p.y;
        inwardDist = p.x - (br.z - 4.0);
    }
    float halfW = max(br.y, 16.0);
    float alongZone = 1.0 - smoothstep(halfW * 0.45, halfW, abs(alongCoord - br.x));
    float sideZone = smoothstep(-4.0, 2.0, inwardDist);
    return strength * alongZone * sideZone;
}

void main() {
    vec4 col = texture(source, qt_TexCoord0);
    if (extraParams.x > 0.5) {
        // Strip opaque white shadow-caster interior so MultiEffect emits pure
        // exterior shadow without darkening translucent Shapes underneath.
        float shadowOnlyA = clamp(col.a - max(col.r, max(col.g, col.b)), 0.0, 1.0);
        col = vec4(0.0, 0.0, 0.0, shadowOnlyA);
    }
    if (col.a <= 0.001) {
        fragColor = vec4(0.0);
        return;
    }
    vec2 p = qt_TexCoord0 * itemBounds.xy;
    float cut = clamp(
        max(bridgeCut(p, itemBounds.z, bridge0), bridgeCut(p, itemBounds.w, bridge1)),
        0.0, 1.0
    );
    fragColor = col * (1.0 - cut) * qt_Opacity;
}
