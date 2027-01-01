/* alis:window-transition=fade */
vec4 open_color(vec3 coords_geo, vec3 size_geo) {
    float p = clamp(niri_clamped_progress, 0.0, 1.0);
    if (p <= 0.001) {
        return vec4(0.0);
    }
    vec3 coords_tex = niri_geo_to_tex * coords_geo;
    if (coords_tex.x < 0.0 || coords_tex.x > 1.0 || coords_tex.y < 0.0 || coords_tex.y > 1.0) {
        return vec4(0.0);
    }
    return texture2D(niri_tex, coords_tex.st) * p;
}
