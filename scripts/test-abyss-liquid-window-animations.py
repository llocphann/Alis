#!/usr/bin/env python3
"""Silent end-to-end verification for Abyss Liquid window open/close animations.

Covers:
1. GLSL ES 1.00 (GLES2) compilation of open/close shaders via glslangValidator
   (using Niri 26.04's exact uniform preamble), numerical trajectory/boundary
   invariants across tiled & floating window positions, AND real silent nested
   Niri 26.04 (`kwin_wayland --virtual` + `niri`) Smithay GLES2 shader compile
   and open/close frame render verification.
2. Real `niri validate -c` on defaults/niri/config.kdl and every mutated state.
3. Byte-for-byte Python (`scripts/niri-config.py`) vs Rust (`native/bin/alis-native`)
   parity across fresh, legacy spring-only, partial, `off`-flagged, raw-string
   custom, double-quoted multiline custom, inline semicolon KDL, slashdash,
   monolithic `config.kdl` (with & without `animations {}`), and GameMode fixtures.
4. Silent private-Wayland QML runtime verification for NiriService lifecycle &
   per-event animation flags, AbyssWaveController, and NiriConfig selector layout
   at boundary widths (360/640/1000px) for both 2-option and 3-option states.
"""

from __future__ import annotations

import json
import math
import os
from pathlib import Path
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import time
import zlib

SCRIPT_DIR = Path(__file__).resolve().parent
if str(SCRIPT_DIR) not in sys.path:
    sys.path.insert(0, str(SCRIPT_DIR))
from native_test_session import private_wayland, run_qs

ROOT = SCRIPT_DIR.parent
PYTHON_HELPER = ROOT / "scripts" / "niri-config.py"
RUST_BINARY = ROOT / "native" / "bin" / "alis-native"
OPEN_SHADER = ROOT / "defaults" / "niri" / "shaders" / "abyss-liquid-open.glsl"
CLOSE_SHADER = ROOT / "defaults" / "niri" / "shaders" / "abyss-liquid-close.glsl"
DEFAULT_ANIM = ROOT / "defaults" / "niri" / "config.d" / "60-animations.kdl"
MARKER = "alis:window-transition=abyss-liquid"


def clamp(v: float, lo: float, hi: float) -> float:
    return max(lo, min(hi, v))


def smoothstep(e0: float, e1: float, x: float) -> float:
    t = clamp((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def read_png_rgba(path: Path) -> tuple[int, int, int, bytearray]:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"Invalid PNG header in {path}"
    pos = 8
    w = h = color_type = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        ctype = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            w, h, _, color_type = struct.unpack(">IIBB", chunk[:10])
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    raw = zlib.decompress(bytes(idat))
    bpp = 4 if color_type == 6 else 3
    stride = w * bpp
    out = bytearray(h * stride)
    for y in range(h):
        ftype = raw[y * (stride + 1)]
        row = bytearray(raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)])
        prev = out[(y - 1) * stride : y * stride] if y > 0 else bytes(stride)
        if ftype == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        out[y * stride : (y + 1) * stride] = row
    return w, h, bpp, out


def analyze_liquid_frame(path: Path) -> dict[str, float | int]:
    w, h, bpp, buf = read_png_rgba(path)
    bg_off = (4 * w + 4) * bpp
    bg = (buf[bg_off], buf[bg_off + 1], buf[bg_off + 2])
    non_bg = 0
    bottom_band = 0
    bezel_band = 0
    far_edge = 0
    max_y = -1
    bot_sum_x = 0
    bot_cnt = 0
    bez_sum_x = 0
    bez_cnt = 0
    lower_max_row_w = 0
    lower_y_start = h // 2 + 30
    bot_y_start = max(0, h - 140)
    bez_y_start = max(0, h - 22)
    for y in range(h):
        row_off = y * w * bpp
        row_min_x = w
        row_max_x = -1
        for x in range(w):
            off = row_off + x * bpp
            if abs(buf[off] - bg[0]) + abs(buf[off + 1] - bg[1]) + abs(buf[off + 2] - bg[2]) > 10:
                non_bg += 1
                if y > max_y:
                    max_y = y
                if y >= h - 100:
                    bottom_band += 1
                if y >= bez_y_start:
                    bezel_band += 1
                    bez_sum_x += x
                    bez_cnt += 1
                if y >= bot_y_start:
                    bot_sum_x += x
                    bot_cnt += 1
                if x < 100 or x > w - 100:
                    far_edge += 1
                if x < row_min_x:
                    row_min_x = x
                if x > row_max_x:
                    row_max_x = x
        if y >= lower_y_start and row_max_x >= row_min_x:
            row_w = row_max_x - row_min_x + 1
            if row_w > lower_max_row_w:
                lower_max_row_w = row_w
    bottom_centroid_x = (bot_sum_x / bot_cnt) if bot_cnt > 0 else -1.0
    bezel_centroid_x = (bez_sum_x / bez_cnt) if bez_cnt > 0 else -1.0
    return {
        "w": w,
        "h": h,
        "non_bg": non_bg,
        "bottom_band": bottom_band,
        "bezel_band": bezel_band,
        "far_edge": far_edge,
        "max_y": max_y,
        "bottom_centroid_x": bottom_centroid_x,
        "bezel_centroid_x": bezel_centroid_x,
        "lower_max_row_w": lower_max_row_w,
    }


def analyze_border_vignette(path: Path) -> tuple[float, float]:
    """Compare window interior luminance vs 6px-inside left/right border luminance."""
    w, h, bpp, buf = read_png_rgba(path)
    bg_off = (4 * w + 4) * bpp
    bg = (buf[bg_off], buf[bg_off + 1], buf[bg_off + 2])
    y_mid = h // 2
    xs = [
        x
        for x in range(w)
        if abs(buf[(y_mid * w + x) * bpp] - bg[0])
        + abs(buf[(y_mid * w + x) * bpp + 1] - bg[1])
        + abs(buf[(y_mid * w + x) * bpp + 2] - bg[2])
        > 25
    ]
    assert len(xs) >= 200, f"Window not visible in {path} (span={len(xs)})"
    x0, x1 = xs[0], xs[-1]
    y_body = max(90, y_mid - 160)

    def luma_at(x: int, y: int) -> float:
        o = (y * w + x) * bpp
        return 0.2126 * buf[o] + 0.7152 * buf[o + 1] + 0.0722 * buf[o + 2]

    interior = luma_at((x0 + x1) // 2, y_body)
    edge_min = min(luma_at(x0 + 6, y_body), luma_at(x1 - 6, y_body))
    return interior, interior - edge_min


def analyze_meniscus_continuity(path: Path) -> float:
    """Return max 2px horizontal luminance jump across the central bottom meniscus core."""
    w, h, bpp, buf = read_png_rgba(path)
    y = h - 4
    cx = w // 2
    vals = []
    for x in range(cx - 12, cx + 13):
        o = (y * w + x) * bpp
        vals.append(0.2126 * buf[o] + 0.7152 * buf[o + 1] + 0.0722 * buf[o + 2])
    return max(abs(vals[i + 2] - vals[i]) for i in range(len(vals) - 2))


def analyze_lower_vertical_gap(path: Path) -> tuple[int, int]:
    """Return (active_row_count, max_vertical_gap_px) below the center cursor."""
    w, h, bpp, buf = read_png_rgba(path)
    bg_off = (4 * w + 4) * bpp
    bg = (buf[bg_off], buf[bg_off + 1], buf[bg_off + 2])
    rows = []
    for y in range(h // 2 + 50, h):
        row_off = y * w * bpp
        cnt = 0
        for x in range(w):
            o = row_off + x * bpp
            if abs(buf[o] - bg[0]) + abs(buf[o + 1] - bg[1]) + abs(buf[o + 2] - bg[2]) > 10:
                cnt += 1
        if cnt >= 6:
            rows.append(y)
    max_gap = max((rows[i + 1] - rows[i] - 1 for i in range(len(rows) - 1)), default=0)
    return len(rows), max_gap


def analyze_fg_bounds(path: Path, bg_thresh: int = 42, y_min: int = 0) -> dict[str, float | int]:
    """Measure bounding box and centroids of pixels brighter than bg_thresh."""
    w, h, bpp, buf = read_png_rgba(path)
    cnt = 0
    min_x, max_x = w, -1
    min_y, max_y = h, -1
    sum_x = 0
    sum_y = 0
    bez_cnt = 0
    bez_sum_x = 0
    bez_y_start = max(0, h - 22)
    for y in range(max(0, y_min), h):
        row_off = y * w * bpp
        for x in range(w):
            o = row_off + x * bpp
            if max(buf[o], buf[o + 1], buf[o + 2]) > bg_thresh:
                cnt += 1
                sum_x += x
                sum_y += y
                if x < min_x:
                    min_x = x
                if x > max_x:
                    max_x = x
                if y < min_y:
                    min_y = y
                if y > max_y:
                    max_y = y
                if y >= bez_y_start:
                    bez_cnt += 1
                    bez_sum_x += x
    return {
        "w": w,
        "h": h,
        "cnt": cnt,
        "min_x": min_x,
        "max_x": max_x,
        "min_y": min_y,
        "max_y": max_y,
        "box_w": (max_x - min_x + 1) if max_x >= min_x else 0,
        "box_h": (max_y - min_y + 1) if max_y >= min_y else 0,
        "cx": (sum_x / cnt) if cnt > 0 else -1.0,
        "cy": (sum_y / cnt) if cnt > 0 else -1.0,
        "bez_cnt": bez_cnt,
        "bez_cx": (bez_sum_x / bez_cnt) if bez_cnt > 0 else -1.0,
    }


def analyze_fg_diff_bounds(path: Path, ref_rgb: tuple[int, int, int], thresh: int = 24, x_min: int = 0, x_max: int | None = None, y_min: int = 0, y_max: int | None = None) -> dict[str, float | int]:
    """Measure bounding box and centroids of pixels differing from ref_rgb inside a ROI."""
    w, h, bpp, buf = read_png_rgba(path)
    x0 = max(0, x_min)
    x1 = min(w, w if x_max is None else x_max)
    y0 = max(0, y_min)
    y1 = min(h, h if y_max is None else y_max)
    cnt = 0
    sum_x = sum_y = 0
    for y in range(y0, y1):
        row_off = y * w * bpp
        for x in range(x0, x1):
            o = row_off + x * bpp
            if abs(buf[o] - ref_rgb[0]) + abs(buf[o + 1] - ref_rgb[1]) + abs(buf[o + 2] - ref_rgb[2]) > thresh:
                cnt += 1
                sum_x += x
                sum_y += y
    return {
        "w": w,
        "h": h,
        "cnt": cnt,
        "cx": (sum_x / cnt) if cnt > 0 else -1.0,
        "cy": (sum_y / cnt) if cnt > 0 else -1.0,
    }


def analyze_meniscus_tint_and_glare(path: Path, band_h: int = 75) -> dict[str, float | int]:
    """Measure average RGB channels and peak luminance of bottom droplet/meniscus pixels."""
    w, h, bpp, buf = read_png_rgba(path)
    bg_off = (4 * w + 4) * bpp
    bg = (buf[bg_off], buf[bg_off + 1], buf[bg_off + 2])
    cnt = 0
    sum_r = sum_g = sum_b = 0.0
    max_luma = 0.0
    for y in range(max(0, h - band_h), h):
        row_off = y * w * bpp
        for x in range(w):
            o = row_off + x * bpp
            r, g, b = buf[o], buf[o + 1], buf[o + 2]
            if abs(r - bg[0]) + abs(g - bg[1]) + abs(b - bg[2]) > 10:
                cnt += 1
                sum_r += r
                sum_g += g
                sum_b += b
                luma = 0.2126 * r + 0.7152 * g + 0.0722 * b
                if luma > max_luma:
                    max_luma = luma
    return {
        "cnt": cnt,
        "mean_r": (sum_r / cnt) if cnt > 0 else 0.0,
        "mean_g": (sum_g / cnt) if cnt > 0 else 0.0,
        "mean_b": (sum_b / cnt) if cnt > 0 else 0.0,
        "max_luma": max_luma,
    }


def verify_shaders_and_nested_niri() -> None:
    # Exact Niri 26.04 custom open/close shader uniform prelude
    preamble = """#version 100
precision highp float;
varying vec2 niri_v_coords;
uniform vec2 niri_size;
uniform mat3 niri_input_to_geo;
uniform vec2 niri_geo_size;
uniform sampler2D niri_tex;
uniform mat3 niri_geo_to_tex;
uniform float niri_progress;
uniform float niri_clamped_progress;
uniform float niri_random_seed;
uniform float niri_alpha;
uniform float niri_scale;
"""
    for kind, path, fn in (
        ("open", OPEN_SHADER, "open_color"),
        ("close", CLOSE_SHADER, "close_color"),
    ):
        src = path.read_text(encoding="utf-8")
        assert MARKER in src, f"{path} missing transition marker"
        assert f"vec4 {fn}(vec3 coords_geo, vec3 size_geo)" in src, f"{path} missing {fn}"
        assert "niri_input_to_geo" in src, f"{path} must resolve physical bottom edge via niri_input_to_geo"
        assert "abyss_theme_surface" in src and "abyss_theme_accent" in src, (
            f"{path} must expose auto-theming helpers abyss_theme_surface/abyss_theme_accent"
        )
        assert "pow(" not in src, f"{path} must avoid pow() for GLES2 zero safety"
        assert "dFdx" not in src and "fwidth" not in src, f"{path} must not require derivatives extension"
        assert "//" not in src, f"{path} must not contain // line comments inside KDL raw string"
        assert '"' not in src, f"{path} must not contain double quotes"

        if shutil.which("glslangValidator"):
            with tempfile.TemporaryDirectory(prefix=f"alis-glsl-{kind}-") as td:
                frag = Path(td) / f"{kind}.frag"
                main_fn = (
                    "void main() {\n"
                    "    vec3 coords_geo = niri_input_to_geo * vec3(niri_v_coords, 1.0);\n"
                    "    vec3 size_geo = vec3(niri_geo_size, 1.0);\n"
                    f"    gl_FragColor = {fn}(coords_geo, size_geo) * niri_alpha;\n"
                    "}\n"
                )
                frag.write_text(preamble + "\n" + src + "\n" + main_fn, encoding="utf-8")
                res = subprocess.run(["glslangValidator", "-S", "frag", str(frag)], capture_output=True, text=True)
                assert res.returncode == 0, f"glslangValidator failed for {kind}:\n{res.stdout}\n{res.stderr}"

    # Verify close (view_rect) and open (Niri 26.04 symmetric expanded quad + view_rect fallback) trajectory math,
    # outer-spacing overshoot/swell, bottom-drain monotonicity, and scroll-drift lock
    scenarios = [
        # (w, h, win_top_y, screen_h, view_w)
        (0.0, 0.0, 0.0, 1080.0, 1920.0),
        (240.0, 140.0, 40.0, 1440.0, 2560.0),    # tiny floating window near top of 1440p screen
        (320.0, 200.0, 820.0, 1080.0, 1920.0),   # floating window near bottom
        (602.0, 642.0, 39.0, 720.0, 1280.0),     # half-width tiled window on 720p
        (920.0, 1030.0, 25.0, 1080.0, 1920.0),   # half-width tiled window on 1080p
        (1870.0, 1112.0, 46.0, 1200.0, 1920.0),  # full-column tiled window with 25px outer gaps
        (1920.0, 1080.0, 0.0, 1080.0, 1920.0),   # fullscreen window touching bottom
        (2560.0, 1390.0, 25.0, 1440.0, 2560.0),  # ultrawide / 1440p 0-horizontal-gap
    ]
    for w, h, top_y, screen_h, view_w in scenarios:
        sx, sy = max(w, 1.0), max(h, 1.0)
        raw_bottom_y = screen_h - top_y
        close_floor_y = clamp(raw_bottom_y, sy * 0.5 + 48.0, sy + 2400.0)
        if h >= 100.0 and raw_bottom_y >= sy * 0.5 + 48.0:
            assert abs(close_floor_y - raw_bottom_y) < 1e-6, (
                f"close floorY must land on exact screen bottom for {w}x{h}@{top_y}/{screen_h}"
            )
        pad_y_quad = max(sy * 0.25, 500.0)
        quad_bottom_y = sy + pad_y_quad
        short_win = 1.0 - smoothstep(320.0, 560.0, sy)
        open_pad_below = 44.0 * (1.0 - short_win) + 96.0 * short_win
        max_floor_y = max(sy * 0.5 + 48.0, min(quad_bottom_y, sy + 2400.0))
        fallback_open_floor_y = clamp(min(quad_bottom_y, sy + open_pad_below), sy * 0.5 + 48.0, max_floor_y)
        exact_open_floor_y = clamp(min(quad_bottom_y, raw_bottom_y), sy * 0.5 + 48.0, max_floor_y)
        if h >= 600.0:
            assert abs(fallback_open_floor_y - (sy + 44.0)) < 1e-6, (
                f"open fallback floorY must anchor near bottom screen edge for tiled {w}x{h}, got {fallback_open_floor_y}"
            )
            assert abs(exact_open_floor_y - close_floor_y) < 1e-6, (
                f"open exact screenH floorY must match physical screen bottom for tiled {w}x{h}, got {exact_open_floor_y}"
            )
        assert fallback_open_floor_y <= quad_bottom_y + 1e-6 and exact_open_floor_y <= quad_bottom_y + 1e-6

        drop_r = clamp(min(sx, sy) * 0.048, 10.0, 21.0)
        avail_gap_x = max((view_w - sx) * 0.5, 0.0)
        avail_gap_y = min(max(top_y, 0.0), max(close_floor_y - sy, 0.0))
        c_pad_x = min(clamp(sx * 0.011, 8.0, 15.0), max(avail_gap_x - 1.0, 0.0))
        c_pad_y = min(clamp(sy * 0.013, 8.0, 14.0), max(avail_gap_y - 1.0, 0.0))
        has_outer_space = smoothstep(0.0, 10.0, avail_gap_x)
        o_pad_x = min(clamp(sx * 0.011, 8.0, 15.0), max(avail_gap_x - 1.0, 0.0))
        o_pad_y = clamp(sy * 0.013, 8.0, 14.0) * has_outer_space

        if w >= 100.0 and avail_gap_x >= 10.0 and avail_gap_y >= 10.0:
            assert c_pad_x >= 7.0 and c_pad_y >= 7.0 and o_pad_x >= 7.0 and o_pad_y >= 7.0, (
                f"Outer-spacing pads must activate for {w}x{h} in {view_w}x{screen_h}"
            )
        elif w >= view_w - 1.0:
            assert c_pad_x == 0.0 and o_pad_x == 0.0, (
                f"Full-width window {w} in {view_w} must not horizontally overshoot off-screen"
            )

        # Full-width scrolling close center lock check: screen X stays centered as winX scrolls off right
        if w >= view_w * 0.88:
            full_lock = smoothstep(view_w * 0.68, view_w * 0.86, sx)
            assert abs(full_lock - 1.0) < 1e-6
            for scrolled_win_x in (25.0, 600.0, 1910.0):
                view_left_x = -scrolled_win_x
                anchor_x = view_left_x + view_w * 0.5
                half_fit = min(sx * 0.5, view_w * 0.5)
                clamped_scx = clamp(sx * 0.5 - view_left_x, half_fit, view_w - half_fit)
                start_scx = clamped_scx * (1.0 - full_lock) + (view_w * 0.5) * full_lock
                start_cx = view_left_x + start_scx
                assert abs((start_cx + scrolled_win_x) - view_w * 0.5) < 1e-6
                assert abs(anchor_x - start_cx) < 1e-6

        max_close_contact = 0.0
        prev_close_cy = -1e9
        max_close_hw = max_close_hh = 0.0
        for step in range(0, 201):
            p = step / 200.0
            sw_t = clamp(p / 0.14, 0.0, 1.0)
            swell = math.sin(sw_t * 3.14159265)
            swell = swell * swell
            morph_raw = smoothstep(0.06, 0.38, p)
            morph = morph_raw * morph_raw * (3.0 - 2.0 * morph_raw)
            raw_stretch = smoothstep(0.10, 0.38, p) * (1.0 - smoothstep(0.72, 0.96, p))
            end_cy = close_floor_y + drop_r * 0.78
            end_bot_y = end_cy + drop_r * 1.02
            bt = clamp((p - 0.10) / 0.86, 0.0, 1.0)
            bt_s = bt * bt * (3.0 - 2.0 * bt)
            bot_ease = bt_s * (0.55 + 0.45 * bt_s)
            close_bot_y = sy * (1.0 - bot_ease) + end_bot_y * bot_ease + c_pad_y * swell

            gap_to_floor = max(close_floor_y - close_bot_y, 0.0)
            contact_radius = max(drop_r * 0.85, 14.0)
            near_floor = 1.0 - smoothstep(0.0, contact_radius, gap_to_floor)
            coalesce = near_floor * smoothstep(0.65, 0.94, morph) * smoothstep(0.34, 0.50, p)
            edge_contact = coalesce * (1.0 - smoothstep(0.91, 0.995, p))

            close_stretch = raw_stretch * (1.0 - coalesce * 0.82)
            close_drop_hh = drop_r * (1.02 + 0.36 * close_stretch) * (1.0 - coalesce * 0.10)
            cur_h = sy * (1.0 - morph) + (2.0 * close_drop_hh) * morph + 2.0 * c_pad_y * swell
            close_top_y = close_bot_y - cur_h
            close_hw = (sx * 0.5) * (1.0 - morph) + (drop_r * (0.80 + 0.42 * coalesce)) * morph + c_pad_x * swell
            close_hh = max(0.5 * (close_bot_y - close_top_y), close_drop_hh)
            close_center_y = 0.5 * (close_top_y + close_bot_y)
            max_close_hw = max(max_close_hw, close_hw)
            max_close_hh = max(max_close_hh, close_hh)

            if w >= 100.0 and h >= 100.0:
                assert close_center_y >= prev_close_cy - 1e-6, f"Close centerY retreated upward at p={p}"
                assert close_bot_y >= sy - 1e-6, f"Close botY retreated above bottom edge ({w}x{h}, p={p})"
                if step == 76:
                    assert morph >= 0.99, f"Close must finish morphing into droplet by p=0.38 (morph={morph:.3f})"
            prev_close_cy = close_center_y

            max_close_contact = max(max_close_contact, edge_contact)
            if gap_to_floor >= contact_radius:
                assert edge_contact == 0.0, (
                    f"Close meniscus must stay inactive while droplet is >={contact_radius:.1f}px above floor "
                    f"({w}x{h}@{top_y}/{screen_h}, p={p:.3f}, gap={gap_to_floor:.1f}, ec={edge_contact:.3f})"
                )
            if w >= 100.0 and h >= 100.0 and edge_contact > 0.001 and p < 0.91:
                cusp_rise = edge_contact * clamp(drop_r * 0.46, 6.0, 10.5)
                surface_y = close_floor_y + 9.0 - (cusp_rise + 9.0 * smoothstep(0.12, 0.42, edge_contact))
                if surface_y <= close_floor_y:
                    neck_k = clamp(drop_r * 1.45, 20.0, 30.0) * smoothstep(0.0, 0.36, edge_contact)
                    body_gap = max(close_floor_y - (close_center_y + close_hh), 0.0)
                    mid_d = 0.5 * (body_gap + (surface_y - close_floor_y)) - 0.25 * neck_k
                    assert mid_d < 1.0, (
                        f"Close meniscus emerged above floor before smin could bridge "
                        f"({w}x{h}@{top_y}/{screen_h}, p={p:.3f}, gap={body_gap:.1f}, neckK={neck_k:.1f}, mid_d={mid_d:.2f})"
                    )
            assert math.isfinite(morph) and math.isfinite(close_center_y)

        for open_floor_y in (exact_open_floor_y, fallback_open_floor_y):
            prev_open_cy = 1e9
            max_open_hw = max_open_hh = 0.0
            for step in range(0, 201):
                p = step / 200.0
                inv_m = smoothstep(0.58, 0.90, p)
                open_morph = 1.0 - inv_m * inv_m * (3.0 - 2.0 * inv_m)
                ov_t = clamp((p - 0.78) / 0.19, 0.0, 1.0)
                overshoot = math.sin(ov_t * 3.14159265)
                overshoot = overshoot * overshoot
                open_stretch = smoothstep(0.06, 0.44, p) * (1.0 - smoothstep(0.62, 0.90, p))
                open_drop_hh = drop_r * (1.02 + 0.36 * open_stretch)
                start_bot_y = open_floor_y + drop_r * 0.48 + open_drop_hh
                rise_t = clamp(p / 0.88, 0.0, 1.0)
                rise_smooth = rise_t * rise_t * (3.0 - 2.0 * rise_t)
                lift_bell = smoothstep(0.04, 0.58, p) * open_morph
                extra_lift = (1.0 - short_win) * 86.0 * lift_bell
                open_bot_y = start_bot_y * (1.0 - rise_smooth) + sy * rise_smooth - extra_lift + o_pad_y * overshoot
                open_cur_h = sy * (1.0 - open_morph) + (2.0 * open_drop_hh) * open_morph + 2.0 * o_pad_y * overshoot
                open_top_y = open_bot_y - open_cur_h
                open_hw = (sx * 0.5) * (1.0 - open_morph) + (drop_r * 0.80) * open_morph + o_pad_x * overshoot
                open_hh = max(0.5 * (open_bot_y - open_top_y), open_drop_hh)
                open_center_y = 0.5 * (open_top_y + open_bot_y)
                max_open_hw = max(max_open_hw, open_hw)
                max_open_hh = max(max_open_hh, open_hh)

                if w >= 100.0 and h >= 100.0:
                    assert open_center_y <= prev_open_cy + 1e-6, f"Open centerY dropped downward at p={p}"
                    if step == 116:
                        assert open_morph >= 0.99, f"Open must stay in droplet detach/poise through p=0.58 (open_morph={open_morph:.3f})"
                prev_open_cy = open_center_y

                open_gap = max(open_floor_y - (open_center_y + open_hh), 0.0)
                open_ec = (
                    (1.0 - smoothstep(0.0, max(drop_r * 1.15, 18.0), open_gap))
                    * smoothstep(0.0, 0.06, p)
                    * (1.0 - smoothstep(0.36, 0.54, p))
                )
                if w >= 100.0 and h >= 100.0 and open_ec > 0.001:
                    open_cusp = open_ec * clamp(drop_r * 0.62, 8.0, 14.0)
                    open_surf_y = open_floor_y + 9.0 - (open_cusp + 9.0 * smoothstep(0.18, 0.48, open_ec))
                    if open_surf_y <= open_floor_y:
                        open_neck_k = clamp(drop_r * 1.55, 21.0, 33.0) * smoothstep(0.0, 0.36, open_ec)
                        open_mid_d = 0.5 * (open_gap + (open_surf_y - open_floor_y)) - 0.25 * open_neck_k
                        assert open_mid_d < 0.0, (
                            f"Open meniscus split from rising droplet ({w}x{h}@{top_y}/{screen_h}, "
                            f"floorY={open_floor_y:.1f}, p={p:.3f}, gap={open_gap:.1f}, neckK={open_neck_k:.1f}, mid_d={open_mid_d:.2f})"
                        )
                assert math.isfinite(open_center_y)
            if w >= 100.0 and avail_gap_x >= 10.0 and avail_gap_y >= 10.0:
                assert max_open_hw > sx * 0.5 + 5.0 and max_open_hh > sy * 0.5 + 5.0
        if w >= 100.0 and h >= 100.0:
            assert max_close_contact >= 0.90, (
                f"Close touchdown must reach full meniscus contact before fade-out for {w}x{h}@{top_y}/{screen_h}, "
                f"got max_ec={max_close_contact:.3f}"
            )
        if w >= 100.0 and avail_gap_x >= 10.0 and avail_gap_y >= 10.0:
            assert max_close_hw > sx * 0.5 + 5.0 and max_close_hh > sy * 0.5 + 5.0

    # Real silent nested Niri 26.04 Smithay GLES2 shader compilation + live GPU pixel verification
    if shutil.which("kwin_wayland") and shutil.which("niri") and shutil.which("qs"):
        with tempfile.TemporaryDirectory(prefix="alis-niri-shader-runtime-") as td:
            tmp = Path(td)
            kwin_rt = tmp / "kwin-rt"
            kwin_rt.mkdir(mode=0o700)
            niri_rt = tmp / "niri-rt"
            niri_rt.mkdir(mode=0o700)
            base_env = dict(os.environ, LC_ALL="C.UTF-8")
            for k in ("WAYLAND_DISPLAY", "DISPLAY", "NIRI_SOCKET", "HYPRLAND_INSTANCE_SIGNATURE"):
                base_env.pop(k, None)

            kwin_proc = subprocess.Popen(
                [
                    "kwin_wayland",
                    "--virtual",
                    "--no-lockscreen",
                    "--no-global-shortcuts",
                    "--width",
                    "1280",
                    "--height",
                    "720",
                    "--socket",
                    "wayland-liquid-test-0",
                ],
                env=dict(base_env, XDG_RUNTIME_DIR=str(kwin_rt), QT_QPA_PLATFORM="wayland"),
                stdout=subprocess.DEVNULL,
                stderr=subprocess.DEVNULL,
                start_new_session=True,
            )
            niri_proc = None
            app_proc = None
            float_proc = None
            half_l_proc = None
            half_r_proc = None
            full_l_proc = None
            full_r_proc = None
            theme_proc = None
            try:
                sock_path = kwin_rt / "wayland-liquid-test-0"
                for _ in range(200):
                    if sock_path.exists():
                        break
                    time.sleep(0.05)
                assert sock_path.exists(), "Headless kwin_wayland failed to publish socket"

                cfg_dir = tmp / ".config" / "niri"
                shutil.copytree(ROOT / "defaults" / "niri", cfg_dir)
                anim_kdl = (cfg_dir / "config.d" / "60-animations.kdl").read_text(encoding="utf-8")
                anim_kdl = anim_kdl.replace("// slowdown 3.0", "slowdown 3.0")
                anim_kdl = anim_kdl.replace(
                    "float abyss_open_screen_width() { return 0.0; }",
                    "float abyss_open_screen_width() { return 1280.0; }",
                )
                (cfg_dir / "config.d" / "60-animations.kdl").write_text(anim_kdl, encoding="utf-8")
                (cfg_dir / "config.kdl").write_text(
                    'prefer-no-csd\n'
                    'hotkey-overlay { skip-at-startup; }\n'
                    'include "config.d/20-layout-and-overview.kdl"\n'
                    'include "config.d/30-window-rules.kdl"\n'
                    'include "config.d/60-animations.kdl"\n'
                    'window-rule { match title="FloatLiquidProbe"; open-floating true; }\n'
                    'window-rule { match title="ThemeProbe"; open-floating true; }\n'
                    'window-rule { match title="HalfLeftProbe"; default-column-width { proportion 0.45; }; }\n'
                    'window-rule { match title="HalfRightProbe"; default-column-width { proportion 0.45; }; }\n'
                    'window-rule { match title="FullScroll.*"; default-column-width { proportion 1.0; }; }\n',
                    encoding="utf-8",
                )
                niri_log = tmp / "niri.log"
                niri_proc = subprocess.Popen(
                    ["niri"],
                    env=dict(
                        base_env,
                        HOME=str(tmp),
                        XDG_CONFIG_HOME=str(tmp / ".config"),
                        XDG_RUNTIME_DIR=str(niri_rt),
                        WAYLAND_DISPLAY=str(sock_path),
                        NIRI_CONFIG=str(cfg_dir / "config.kdl"),
                        RUST_LOG="niri=warn",
                    ),
                    stdout=niri_log.open("wb"),
                    stderr=subprocess.STDOUT,
                    start_new_session=True,
                )
                wl_disp = ipc_sock = None
                for _ in range(200):
                    if niri_proc.poll() is not None:
                        raise AssertionError("Nested niri exited: " + niri_log.read_text(errors="replace"))
                    for s in niri_rt.glob("wayland-*"):
                        if s.is_socket():
                            wl_disp = s.name
                    for s in niri_rt.glob("niri.*.sock"):
                        if s.is_socket():
                            ipc_sock = str(s)
                    if wl_disp and ipc_sock:
                        break
                    time.sleep(0.05)
                assert wl_disp and ipc_sock, "Nested niri did not publish Wayland/IPC sockets"

                cenv = dict(
                    base_env,
                    HOME=str(tmp),
                    XDG_CONFIG_HOME=str(tmp / ".config"),
                    XDG_RUNTIME_DIR=str(niri_rt),
                    WAYLAND_DISPLAY=wl_disp,
                    NIRI_SOCKET=ipc_sock,
                    QT_QPA_PLATFORM="wayland",
                )
                outputs_json = json.loads(
                    subprocess.check_output(["niri", "msg", "-j", "outputs"], env=cenv, text=True)
                )
                first_out = (
                    next(iter(outputs_json.values()))
                    if isinstance(outputs_json, dict)
                    else outputs_json[0]
                )
                nested_h = int(round(float(first_out["logical"]["height"])))
                subprocess.check_call(
                    [str(RUST_BINARY), "niri", "set", "animations", "open-screen-height", str(nested_h)],
                    env=cenv,
                )
                subprocess.check_call(["niri", "msg", "action", "load-config-file"], env=cenv)
                time.sleep(0.15)
                # 1. Light tiled window: verify early bottom-edge emergence, smooth seam-free meniscus,
                #    zero 36px dark border vignette at late open & early close, and clean close touchdown
                app_dir = tmp / "app"
                app_dir.mkdir()
                (app_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 600; height: 640; title: "LiquidProbe"; color: "#f8fafc"\n'
                    '  Rectangle { anchors.centerIn: parent; width: 320; height: 140; radius: 16; color: "#d97757" }\n'
                    '}\n',
                    encoding="utf-8",
                )
                app_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(app_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                t0 = None
                for _ in range(250):
                    if "LiquidProbe" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        t0 = time.monotonic()
                        break
                    time.sleep(0.01)
                assert t0 is not None, "LiquidProbe window never registered in nested Niri"
                rem = 0.57 - (time.monotonic() - t0)
                if rem > 0:
                    time.sleep(rem)
                open_shot = tmp / "early-open.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(open_shot)], env=cenv, check=True)
                rem = 2.50 - (time.monotonic() - t0)
                if rem > 0:
                    time.sleep(rem)
                open_overshoot_shot = tmp / "open-overshoot.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(open_overshoot_shot)], env=cenv, check=True)
                rem = 2.65 - (time.monotonic() - t0)
                if rem > 0:
                    time.sleep(rem)
                open_late_shot = tmp / "late-open.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(open_late_shot)], env=cenv, check=True)
                rem = 3.05 - (time.monotonic() - t0)
                if rem > 0:
                    time.sleep(rem)
                open_settled_shot = tmp / "settled-open.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(open_settled_shot)], env=cenv, check=True)

                tc = time.monotonic()
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                rem = 0.20 - (time.monotonic() - tc)
                if rem > 0:
                    time.sleep(rem)
                close_swell_shot = tmp / "close-swell.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(close_swell_shot)], env=cenv, check=True)
                rem = 0.34 - (time.monotonic() - tc)
                if rem > 0:
                    time.sleep(rem)
                close_early_shot = tmp / "early-close.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(close_early_shot)], env=cenv, check=True)
                rem = 2.05 - (time.monotonic() - tc)
                if rem > 0:
                    time.sleep(rem)
                close_shot = tmp / "touchdown-close.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(close_shot)], env=cenv, check=True)
                time.sleep(1.00)

                # 2. Floating window: verify early emergence AND clean pinch-off (zero disembodied dome below droplet)
                float_dir = tmp / "float-app"
                float_dir.mkdir()
                (float_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 420; height: 280; title: "FloatLiquidProbe"; color: "#152920"\n'
                    '  Rectangle { anchors.centerIn: parent; width: 220; height: 110; radius: 14; color: "#34d399" }\n'
                    '}\n',
                    encoding="utf-8",
                )
                float_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(float_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                tf = None
                for _ in range(250):
                    if "FloatLiquidProbe" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        tf = time.monotonic()
                        break
                    time.sleep(0.01)
                assert tf is not None, "FloatLiquidProbe window never registered in nested Niri"
                rem = 0.51 - (time.monotonic() - tf)
                if rem > 0:
                    time.sleep(rem)
                float_shot = tmp / "float-open.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(float_shot)], env=cenv, check=True)
                rem = 1.20 - (time.monotonic() - tf)
                if rem > 0:
                    time.sleep(rem)
                float_pull_shot = tmp / "float-open-pull.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(float_pull_shot)], env=cenv, check=True)
                rem = 3.05 - (time.monotonic() - tf)
                if rem > 0:
                    time.sleep(rem)

                tfc = time.monotonic()
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                rem = 1.83 - (time.monotonic() - tfc)
                if rem > 0:
                    time.sleep(rem)
                float_close_approach_shot = tmp / "float-close-approach.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(float_close_approach_shot)], env=cenv, check=True)
                rem = 2.40 - (time.monotonic() - tfc)
                if rem > 0:
                    time.sleep(rem)
                float_close_touchdown_shot = tmp / "float-close-touchdown.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(float_close_touchdown_shot)], env=cenv, check=True)
                time.sleep(0.65)

                # 3. Half-width side-by-side windows (open-screen-width=1280):
                #    verify off-center right-side window opens AND closes centered at the bottom screen edge
                hl_dir = tmp / "half-left"
                hl_dir.mkdir()
                (hl_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 500; height: 640; title: "HalfLeftProbe"; color: "#151d26"\n'
                    '  Rectangle { anchors.centerIn: parent; width: 200; height: 100; radius: 14; color: "#38bdf8" }\n'
                    '}\n',
                    encoding="utf-8",
                )
                half_l_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(hl_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                for _ in range(250):
                    if "HalfLeftProbe" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        break
                    time.sleep(0.01)
                time.sleep(3.05)

                hr_dir = tmp / "half-right"
                hr_dir.mkdir()
                (hr_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 500; height: 640; title: "HalfRightProbe"; color: "#1a202c"\n'
                    '  Rectangle { anchors.centerIn: parent; width: 200; height: 100; radius: 14; color: "#f59e0b" }\n'
                    '}\n',
                    encoding="utf-8",
                )
                half_r_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(hr_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                thr = None
                for _ in range(250):
                    if "HalfRightProbe" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        thr = time.monotonic()
                        break
                    time.sleep(0.01)
                assert thr is not None, "HalfRightProbe window never registered in nested Niri"
                rem = 0.57 - (time.monotonic() - thr)
                if rem > 0:
                    time.sleep(rem)
                right_open_shot = tmp / "right-open-early.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(right_open_shot)], env=cenv, check=True)
                rem = 3.05 - (time.monotonic() - thr)
                if rem > 0:
                    time.sleep(rem)

                thc = time.monotonic()
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                rem = 2.10 - (time.monotonic() - thc)
                if rem > 0:
                    time.sleep(rem)
                right_close_shot = tmp / "right-close-touchdown.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(right_close_shot)], env=cenv, check=True)
                time.sleep(0.95)

                # Clear HalfLeftProbe so Scenario 4 runs on a clean full-column strip
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                time.sleep(3.05)

                # 4. Full-width scrolling multi-column close (user video regression check):
                #    closing FullScrollRight triggers Niri horizontal-view-movement scroll while closing;
                #    verify zero rightward drift and bottom-half direct downward flow into bottom center
                fl_dir = tmp / "full-left"
                fl_dir.mkdir()
                (fl_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 1200; height: 680; title: "FullScrollLeft"; color: "#334155" }\n',
                    encoding="utf-8",
                )
                full_l_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(fl_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                for _ in range(250):
                    if "FullScrollLeft" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        break
                    time.sleep(0.01)
                time.sleep(3.05)

                fr_dir = tmp / "full-right"
                fr_dir.mkdir()
                (fr_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 1200; height: 680; title: "FullScrollRight"; color: "#f8fafc" }\n',
                    encoding="utf-8",
                )
                full_r_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(fr_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                for _ in range(250):
                    if "FullScrollRight" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        break
                    time.sleep(0.01)
                time.sleep(3.05)

                ts_close = time.monotonic()
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                rem = 0.69 - (time.monotonic() - ts_close)
                if rem > 0:
                    time.sleep(rem)
                scroll_close_mid_shot = tmp / "scroll-close-mid.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(scroll_close_mid_shot)], env=cenv, check=True)
                rem = 1.26 - (time.monotonic() - ts_close)
                if rem > 0:
                    time.sleep(rem)
                scroll_close_drop_shot = tmp / "scroll-close-drop.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(scroll_close_drop_shot)], env=cenv, check=True)
                rem = 2.00 - (time.monotonic() - ts_close)
                if rem > 0:
                    time.sleep(rem)
                scroll_close_touch_shot = tmp / "scroll-close-touchdown.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(scroll_close_touch_shot)], env=cenv, check=True)
                time.sleep(1.05)

                # Clear FullScrollLeft so Scenario 5 tests live auto-themed Screen Edges colors cleanly
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                time.sleep(3.05)

                # 5. Live theme injection test via alis-native set animations liquid-theme:
                #    inject distinct warm burgundy surface (#240c14) + rose accent (#e8799a),
                #    hot-reload Niri, and verify GPU pixels shift warm with zero white glare
                subprocess.run(
                    [str(RUST_BINARY), "niri", "set", "animations", "liquid-theme", "#240c14,#e8799a"],
                    env=cenv,
                    check=True,
                )
                subprocess.run(["niri", "msg", "action", "load-config-file"], env=cenv, check=True)
                time.sleep(0.15)

                th_dir = tmp / "theme-probe"
                th_dir.mkdir()
                (th_dir / "shell.qml").write_text(
                    'import QtQuick\nWindow { visible: true; width: 420; height: 280; title: "ThemeProbe"; color: "#6b4c57" }\n',
                    encoding="utf-8",
                )
                theme_proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(th_dir), "--no-color"],
                    env=cenv,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    start_new_session=True,
                )
                for _ in range(250):
                    if "ThemeProbe" in subprocess.check_output(["niri", "msg", "-j", "windows"], env=cenv, text=True):
                        break
                    time.sleep(0.01)
                time.sleep(3.05)

                t_thc = time.monotonic()
                subprocess.run(["niri", "msg", "action", "close-window"], env=cenv, check=True)
                rem = 2.40 - (time.monotonic() - t_thc)
                if rem > 0:
                    time.sleep(rem)
                themed_close_touch_shot = tmp / "themed-close-touchdown.png"
                subprocess.run(["niri", "msg", "action", "screenshot-screen", "--path", str(themed_close_touch_shot)], env=cenv, check=True)
                time.sleep(0.65)

                dump_dir = os.environ.get("ALIS_LIQUID_DUMP_DIR")
                if dump_dir:
                    dpath = Path(dump_dir)
                    dpath.mkdir(parents=True, exist_ok=True)
                    for png in tmp.glob("*.png"):
                        shutil.copy2(png, dpath / png.name)

                log_text = niri_log.read_text(errors="replace")
                bad_log = [
                    line
                    for line in log_text.splitlines()
                    if any(tok in line.lower() for tok in ("error compiling custom", "open shader", "close shader", "shader"))
                ]
                assert not bad_log, "Real Niri 26.04 reported shader warnings/errors:\n" + "\n".join(bad_log)
                for pshot in (
                    open_shot,
                    open_overshoot_shot,
                    open_late_shot,
                    open_settled_shot,
                    close_swell_shot,
                    close_early_shot,
                    close_shot,
                    float_shot,
                    float_pull_shot,
                    float_close_approach_shot,
                    float_close_touchdown_shot,
                    right_open_shot,
                    right_close_shot,
                    scroll_close_mid_shot,
                    scroll_close_drop_shot,
                    scroll_close_touch_shot,
                    themed_close_touch_shot,
                ):
                    assert pshot.is_file() and pshot.stat().st_size > 1000, f"Missing/empty GPU screenshot: {pshot}"

                open_metrics = analyze_liquid_frame(open_shot)
                close_metrics = analyze_liquid_frame(close_shot)
                float_metrics = analyze_liquid_frame(float_shot)
                float_close_approach_metrics = analyze_liquid_frame(float_close_approach_shot)
                float_close_touchdown_metrics = analyze_liquid_frame(float_close_touchdown_shot)
                right_open_metrics = analyze_liquid_frame(right_open_shot)
                right_close_metrics = analyze_liquid_frame(right_close_shot)

                # Outer-spacing elastic overshoot/swell expansion check on LiquidProbe
                settled_fg = analyze_fg_bounds(open_settled_shot, bg_thresh=160)
                overshoot_fg = analyze_fg_bounds(open_overshoot_shot, bg_thresh=160)
                swell_fg = analyze_fg_bounds(close_swell_shot, bg_thresh=160)
                assert overshoot_fg["box_w"] >= settled_fg["box_w"] + 8 and overshoot_fg["box_h"] >= settled_fg["box_h"] + 8, (
                    f"Open overshoot must expand outward into screen-edge spacing (settled={settled_fg}, overshoot={overshoot_fg})"
                )
                assert swell_fg["box_w"] >= settled_fg["box_w"] + 8 and swell_fg["box_h"] >= settled_fg["box_h"] + 8, (
                    f"Close anticipation swell must expand outward into screen-edge spacing (settled={settled_fg}, swell={swell_fg})"
                )

                # Full-width scrolling close lock + bottom-drain checks (Scenario 4)
                scroll_mid_fg = analyze_fg_diff_bounds(
                    scroll_close_mid_shot, (51, 65, 85), thresh=20, x_min=300, x_max=980, y_min=300, y_max=685
                )
                scroll_drop_fg = analyze_fg_diff_bounds(
                    scroll_close_drop_shot, (51, 65, 85), thresh=20, x_min=300, x_max=980, y_min=346, y_max=675
                )
                scroll_touch_metrics = analyze_liquid_frame(scroll_close_touch_shot)
                assert scroll_mid_fg["cnt"] >= 2000 and abs(scroll_mid_fg["cx"] - scroll_mid_fg["w"] * 0.5) <= 45.0, (
                    f"Full-width scrolling mid-close must stay horizontally centered (no rightward drift): {scroll_mid_fg}"
                )
                assert scroll_mid_fg["cy"] > scroll_mid_fg["h"] * 0.52, (
                    f"Full-width mid-close must drain straight toward bottom edge rather than shrinking around mid-screen: {scroll_mid_fg}"
                )
                assert scroll_drop_fg["cnt"] >= 150 and abs(scroll_drop_fg["cx"] - scroll_drop_fg["w"] * 0.5) <= 45.0, (
                    f"Full-width scrolling droplet must stay centered horizontally: {scroll_drop_fg}"
                )
                assert scroll_drop_fg["cy"] > scroll_drop_fg["h"] * 0.62, (
                    f"Full-width scrolling droplet must fall cleanly in lower screen: {scroll_drop_fg}"
                )
                assert scroll_touch_metrics["bezel_band"] >= 160 and abs(scroll_touch_metrics["bezel_centroid_x"] - scroll_touch_metrics["w"] * 0.5) <= 45.0, (
                    f"Full-width scrolling touchdown must land centered at bottom screen edge: {scroll_touch_metrics}"
                )

                # Theme injection & matte no-white-glare verification (Scenario 5 + light close touchdown)
                themed_tint = analyze_meniscus_tint_and_glare(themed_close_touch_shot, band_h=75)
                assert themed_tint["cnt"] >= 200, f"Themed close touchdown meniscus not visible: {themed_tint}"
                assert themed_tint["mean_r"] > themed_tint["mean_g"] + 8.0, (
                    f"Injected warm theme (#240c14,#e8799a) must tint GPU meniscus pixels warm: {themed_tint}"
                )
                assert themed_tint["max_luma"] < 115.0, (
                    f"Themed meniscus must stay soft/matte without bright white specular glare: {themed_tint}"
                )
                light_close_tint = analyze_meniscus_tint_and_glare(close_shot, band_h=75)
                assert light_close_tint["cnt"] >= 200 and light_close_tint["max_luma"] < 115.0, (
                    f"Default Screen-Edges close meniscus on white window must avoid harsh white reflection: {light_close_tint}"
                )
                assert open_metrics["bottom_band"] >= 500 and open_metrics["max_y"] >= open_metrics["h"] - 4, (
                    f"Early tiled window-open must show visible liquid/meniscus at bottom screen edge, got {open_metrics}"
                )
                assert open_metrics["far_edge"] == 0, f"Unexpected horizontal artifact in tiled open: {open_metrics}"
                assert close_metrics["bottom_band"] >= 220 and close_metrics["max_y"] >= close_metrics["h"] - 4, (
                    f"Tiled window-close touchdown must reach bottom screen edge, got {close_metrics}"
                )
                assert close_metrics["far_edge"] == 0, f"Unexpected horizontal artifact in tiled close: {close_metrics}"
                assert float_metrics["non_bg"] >= 500, f"Floating window-open must render visible liquid, got {float_metrics}"
                assert float_metrics["far_edge"] == 0, f"Unexpected full-width meniscus seam in floating open: {float_metrics}"
                assert float_close_approach_metrics["non_bg"] >= 350 and float_close_approach_metrics["max_y"] < float_close_approach_metrics["h"] - 8, (
                    f"Floating close mid/late approach must stay cleanly above bottom edge with zero premature bump, got {float_close_approach_metrics}"
                )
                assert 10 <= float_close_approach_metrics["lower_max_row_w"] <= 52, (
                    f"Floating droplet must be compact/smaller than old scale, got {float_close_approach_metrics}"
                )
                assert float_close_approach_metrics["far_edge"] == 0, (
                    f"Unexpected horizontal artifact in floating close approach: {float_close_approach_metrics}"
                )
                assert float_close_touchdown_metrics["bottom_band"] >= 220 and float_close_touchdown_metrics["max_y"] >= float_close_touchdown_metrics["h"] - 4, (
                    f"Floating window-close touchdown must reach bottom screen edge, got {float_close_touchdown_metrics}"
                )
                assert float_close_touchdown_metrics["far_edge"] == 0, (
                    f"Unexpected horizontal artifact in floating close touchdown: {float_close_touchdown_metrics}"
                )
                assert right_open_metrics["bezel_band"] >= 180 and right_open_metrics["max_y"] >= right_open_metrics["h"] - 4, (
                    f"Off-center right tiled window-open must emerge at bottom screen edge, got {right_open_metrics}"
                )
                assert abs(right_open_metrics["bezel_centroid_x"] - right_open_metrics["w"] * 0.5) <= 40.0, (
                    f"Off-center right window-open must emerge near bottom screen center (w/2={right_open_metrics['w']*0.5:.1f}), got {right_open_metrics}"
                )
                assert right_close_metrics["bezel_band"] >= 180 and right_close_metrics["max_y"] >= right_close_metrics["h"] - 4, (
                    f"Off-center right tiled window-close touchdown must reach bottom screen edge, got {right_close_metrics}"
                )
                assert abs(right_close_metrics["bezel_centroid_x"] - right_close_metrics["w"] * 0.5) <= 40.0, (
                    f"Off-center right window-close must land near bottom screen center (w/2={right_close_metrics['w']*0.5:.1f}), got {right_close_metrics}"
                )

                # Regression guards: zero dark 36px vignette frame on settling/departing light windows
                open_int, open_drop = analyze_border_vignette(open_late_shot)
                close_int, close_drop = analyze_border_vignette(close_early_shot)
                assert open_int > 220 and open_drop < 12.0, (
                    f"Late window-open must not paint a dark border vignette (int={open_int:.1f}, drop={open_drop:.1f})"
                )
                assert close_int > 220 and close_drop < 12.0, (
                    f"Early window-close must not paint a dark border vignette (int={close_int:.1f}, drop={close_drop:.1f})"
                )

                # Regression guards: zero rounded-corner black cutout step inside meniscus collar
                open_jump = analyze_meniscus_continuity(open_shot)
                close_jump = analyze_meniscus_continuity(close_shot)
                float_close_jump = analyze_meniscus_continuity(float_close_touchdown_shot)
                right_close_jump = analyze_meniscus_continuity(right_close_shot)
                assert open_jump < 16.0, f"Early open meniscus has abrupt color cutout jump={open_jump:.1f}"
                assert close_jump < 16.0, f"Close touchdown meniscus has abrupt color cutout jump={close_jump:.1f}"
                assert float_close_jump < 16.0, f"Floating close touchdown meniscus has abrupt color cutout jump={float_close_jump:.1f}"
                assert right_close_jump < 16.0, f"Right-column close touchdown meniscus has abrupt color cutout jump={right_close_jump:.1f}"

                # Regression guards: zero detached meniscus bump during floating open & close approach/touchdown
                float_open_rows, float_open_gap = analyze_lower_vertical_gap(float_shot)
                assert float_open_rows >= 20 and float_open_gap == 0, (
                    f"Floating early open must bridge cleanly with zero detached crescent (rows={float_open_rows}, gap={float_open_gap})"
                )
                pull_rows, pull_gap = analyze_lower_vertical_gap(float_pull_shot)
                assert pull_rows >= 25 and pull_gap == 0, (
                    f"Floating open after pinch-off must be a single droplet with zero detached dome (rows={pull_rows}, gap={pull_gap})"
                )
                approach_rows, approach_gap = analyze_lower_vertical_gap(float_close_approach_shot)
                assert approach_rows >= 18 and approach_gap == 0, (
                    f"Floating close mid/late approach must have zero detached premature bump (rows={approach_rows}, gap={approach_gap})"
                )
                float_touch_rows, float_touch_gap = analyze_lower_vertical_gap(float_close_touchdown_shot)
                assert float_touch_rows >= 10 and float_touch_gap == 0, (
                    f"Floating close touchdown must bridge cleanly with zero vertical air gap (rows={float_touch_rows}, gap={float_touch_gap})"
                )
                tiled_touch_rows, tiled_touch_gap = analyze_lower_vertical_gap(close_shot)
                assert tiled_touch_rows >= 10 and tiled_touch_gap == 0, (
                    f"Tiled close touchdown must bridge cleanly with zero vertical air gap (rows={tiled_touch_rows}, gap={tiled_touch_gap})"
                )
            finally:
                for p in (theme_proc, full_r_proc, full_l_proc, half_r_proc, half_l_proc, float_proc, app_proc, niri_proc, kwin_proc):
                    if p and p.poll() is None:
                        try:
                            os.killpg(p.pid, signal.SIGTERM)
                            p.wait(timeout=2.0)
                        except Exception:
                            try:
                                os.killpg(p.pid, signal.SIGKILL)
                            except Exception:
                                pass
        print("PASS [1/4]: GLES2 glslangValidator + trajectory bounds + real nested Niri 26.04 GPU open/close/float pixel verification")
    else:
        print("PASS [1/4]: GLES2 glslangValidator + trajectory bounds (nested Niri skipped: binary unavailable)")


def niri_validate(config_path: Path) -> None:
    if not shutil.which("niri"):
        print("SKIP: niri binary not available for KDL validation")
        return
    res = subprocess.run(["niri", "validate", "-c", str(config_path)], capture_output=True, text=True)
    assert res.returncode == 0, f"niri validate failed for {config_path}:\n{res.stdout}\n{res.stderr}"


def run_backend(kind: str, home: Path, cmd: list[str]) -> tuple[int, dict, str]:
    env = os.environ.copy()
    env.pop("WAYLAND_DISPLAY", None)
    env.pop("DISPLAY", None)
    env["HOME"] = str(home)
    env["XDG_CONFIG_HOME"] = str(home / ".config")
    argv = (
        [sys.executable, str(PYTHON_HELPER), *cmd]
        if kind == "python"
        else [str(RUST_BINARY), "niri", *cmd]
    )
    res = subprocess.run(argv, env=env, text=True, capture_output=True)
    payload = json.loads(res.stdout.strip()) if res.stdout.strip() else {}
    return res.returncode, payload, res.stderr


def normalize_home(val, home: Path):
    if isinstance(val, dict):
        return {k: normalize_home(v, home) for k, v in val.items()}
    if isinstance(val, list):
        return [normalize_home(v, home) for v in val]
    if isinstance(val, str):
        return val.replace(str(home), "<HOME>")
    return val


def assert_parity(py_home: Path, rs_home: Path, cmd: list[str], expect_rc: int = 0, target_rel: str = "config.d/60-animations.kdl") -> dict:
    py_rc, py_json, py_err = run_backend("python", py_home, cmd)
    rs_rc, rs_json, rs_err = run_backend("rust", rs_home, cmd)
    assert py_rc == expect_rc, f"python {cmd} rc={py_rc} expected={expect_rc} out={py_json} err={py_err}"
    assert rs_rc == expect_rc, f"rust {cmd} rc={rs_rc} expected={expect_rc} out={rs_json} err={rs_err}"
    if expect_rc == 0:
        py_norm = normalize_home(py_json, py_home)
        rs_norm = normalize_home(rs_json, rs_home)
        assert py_norm == rs_norm, f"JSON mismatch for {cmd}:\nPY={py_norm}\nRS={rs_norm}"
    py_anim = (py_home / ".config/niri" / target_rel).read_text(encoding="utf-8")
    rs_anim = (rs_home / ".config/niri" / target_rel).read_text(encoding="utf-8")
    assert py_anim == rs_anim, f"{target_rel} file mismatch after {cmd}!"
    niri_validate(py_home / ".config/niri/config.kdl")
    return py_json


def verify_defaults_and_parity() -> None:
    assert RUST_BINARY.is_file(), f"Missing built Rust binary at {RUST_BINARY}"
    niri_validate(ROOT / "defaults" / "niri" / "config.kdl")

    default_text = DEFAULT_ANIM.read_text(encoding="utf-8")
    assert MARKER in default_text, "defaults/niri/config.d/60-animations.kdl must ship Abyss Liquid marker"
    for kind, shader_path in (("window-open", OPEN_SHADER), ("window-close", CLOSE_SHADER)):
        shader_src = shader_path.read_text(encoding="utf-8").strip("\n")
        indented_shader = "\n".join(("            " + line) if line else "" for line in shader_src.splitlines())
        expected_block = f'        custom-shader r#"\n{indented_shader}\n        "#\n'
        assert expected_block in default_text, (
            f"defaults/niri/config.d/60-animations.kdl embedded {kind} shader does not match {shader_path.name} byte-for-byte"
        )
    assert "window-movement" in default_text
    mv_start = default_text.index("window-movement {")
    mv_end = default_text.index("}", mv_start)
    assert "custom-shader" not in default_text[mv_start:mv_end], "window-movement must NOT have a custom-shader"

    with tempfile.TemporaryDirectory(prefix="alis-liquid-parity-") as td:
        tmp = Path(td)
        py_home = tmp / "py"
        rs_home = tmp / "rs"

        # Case A: Fresh shipped defaults (and idempotent re-apply matches shipped KDL byte-for-byte)
        for home in (py_home, rs_home):
            shutil.copytree(ROOT / "defaults" / "niri", home / ".config" / "niri")
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid", data
        assert abs(data["open_screen_width"] - 0.0) < 1e-6, data
        assert abs(data["open_screen_height"] - 0.0) < 1e-6, data
        assert data["types"]["window-open"]["duration_ms"] == 950, data
        assert data["types"]["window-close"]["duration_ms"] == 950, data
        assert data["types"]["window-movement"]["mode"] == "spring", data
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == default_text, (
            "Re-applying abyss-liquid to defaults/niri/config.d/60-animations.kdl must be byte-for-byte identical"
        )

        # Case A2: open-screen-width & open-screen-height Python/Rust parity, idempotency, preservation & validation
        res = assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert res.get("success") is True and "changed" not in res, res
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["open_screen_width"] - 1920.0) < 1e-6, data
        res_h = assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", "1200"])
        assert res_h.get("success") is True and "changed" not in res_h, res_h
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["open_screen_height"] - 1200.0) < 1e-6, data
        res_idem = assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert res_idem == {"success": True, "changed": False}, res_idem
        res_h_idem = assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", "1200"])
        assert res_h_idem == {"success": True, "changed": False}, res_h_idem
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["open_screen_width"] - 1920.0) < 1e-6, "Re-applying abyss-liquid must preserve open_screen_width"
        assert abs(data["open_screen_height"] - 1200.0) < 1e-6, "Re-applying abyss-liquid must preserve open_screen_height"
        before_width_kdl = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        for bad_val in ("100", "-5", "abc"):
            assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", bad_val], expect_rc=1)
            assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_width_kdl
            assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", bad_val], expect_rc=1)
            assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_width_kdl
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "0"])
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", "0"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["open_screen_width"] - 0.0) < 1e-6, data
        assert abs(data["open_screen_height"] - 0.0) < 1e-6, data

        # Case A3: liquid-theme Python/Rust parity, idempotency, preservation across style/width/height updates & validation
        assert data["liquid_surface_color"] == "#0a0c0e" and data["liquid_accent_color"] == "#7db8d1", data
        res_lt = assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", "#0a0f0e,#82d6c8"])
        assert res_lt.get("success") is True and "changed" not in res_lt, res_lt
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["liquid_surface_color"] == "#0a0f0e" and data["liquid_accent_color"] == "#82d6c8", data
        res_lt_idem = assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", "#0A0F0E, #82D6C8"])
        assert res_lt_idem == {"success": True, "changed": False}, res_lt_idem
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", "1200"])
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["liquid_surface_color"] == "#0a0f0e" and data["liquid_accent_color"] == "#82d6c8", (
            "open-screen-width/height and window-transition re-apply must preserve liquid_theme colors"
        )
        assert abs(data["open_screen_width"] - 1920.0) < 1e-6 and abs(data["open_screen_height"] - 1200.0) < 1e-6, data
        before_lt_kdl = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        for bad_theme in ("#123", "#0a0f0e", "#zzzzzz,#82d6c8", "#0a0f0e,#82d6c8,#ffffff", ""):
            assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", bad_theme], expect_rc=1)
            assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_lt_kdl
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "standard"])
        data_std = assert_parity(py_home, rs_home, ["get-animations"])
        assert data_std["liquid_surface_color"] == "" and data_std["liquid_accent_color"] == "", data_std
        skip_lt = assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", "#0a0f0e,#82d6c8"])
        assert skip_lt == {"success": True, "changed": False, "skipped": True}, skip_lt

        # Case B: Legacy pre-patch spring-only 60-animations.kdl (like existing user installs)
        legacy_kdl = """animations {
    // slowdown 3.0
    workspace-switch {
        spring damping-ratio=0.98 stiffness=150 epsilon=0.0001
    }
    window-open {
        spring damping-ratio=0.98 stiffness=850 epsilon=0.0001
    }
    window-close {
        spring damping-ratio=0.18 stiffness=1250 epsilon=0.0001
    }
    window-movement {
        spring damping-ratio=0.98 stiffness=2000 epsilon=0.0001
    }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(legacy_kdl, encoding="utf-8")
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "standard", data
        assert data["types"]["window-movement"]["stiffness"] == 2000.0, data

        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid", data
        assert data["types"]["window-movement"]["stiffness"] == 2000.0
        assert data["types"]["workspace-switch"]["stiffness"] == 150.0

        # Toggle window-close off while abyss-liquid is active, then switch standard -> abyss-liquid -> on
        assert_parity(py_home, rs_home, ["set", "animations", "window-close.enabled", "off"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid", data
        assert data["types"]["window-close"].get("off") is True, data

        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "standard"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "standard", data
        assert data["types"]["window-close"].get("off") is True

        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid", data
        assert data["types"]["window-close"].get("off") is True

        assert_parity(py_home, rs_home, ["set", "animations", "window-close.enabled", "on"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid", data
        assert not data["types"]["window-close"].get("off", False), data

        # Invalid style fails cleanly without mutating file
        before = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "invalid-style"], expect_rc=1)
        assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before

        # Case C: Missing window-close block
        partial_kdl = """animations {
    slowdown 1.25
    window-open {
        spring damping-ratio=0.9 stiffness=900 epsilon=0.0001
    }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(partial_kdl, encoding="utf-8")
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid", data
        assert data["slowdown"] == 1.25, data

        # Case D: User raw-string custom shader with // comments, braces, and keywords inside raw string
        custom_kdl = """animations {
    window-open {
        duration-ms 250
        curve "linear"
        custom-shader r#"
            // spring off { } comment inside user raw string
            vec4 open_color(vec3 coords_geo, vec3 size_geo) {
                vec3 coords_tex = niri_geo_to_tex * coords_geo;
                return texture2D(niri_tex, coords_tex.st) * niri_clamped_progress;
            }
        "#
    }
    window-close {
        duration-ms 180
        curve "ease-out-quad"
    }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(custom_kdl, encoding="utf-8")
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "custom", data
        assert not data["types"]["window-open"].get("off", False), data
        assert data["types"]["window-open"]["mode"] == "easing", data
        assert data["types"]["window-open"]["duration_ms"] == 250, data
        before_custom = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        skip_custom = assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert skip_custom == {"success": True, "changed": False, "skipped": True}, skip_custom
        assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_custom

        # Case E: User double-quoted multiline custom-shader with spring/off inside string
        quoted_custom_kdl = """animations {
    window-open {
        duration-ms 240
        curve "linear"
        custom-shader "
            /* off
            spring damping-ratio=0.5 stiffness=100 epsilon=0.01
            */
            vec4 open_color(vec3 coords_geo, vec3 size_geo) {
                return vec4(0.0);
            }
        "
    }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(quoted_custom_kdl, encoding="utf-8")
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "custom", data
        assert data["types"]["window-open"]["mode"] == "easing", data
        assert data["types"]["window-open"]["duration_ms"] == 240, data
        assert data["types"]["window-open"]["curve"] == "linear", data
        assert not data["types"]["window-open"].get("off", False), data

        # Case F: Inline semicolon KDL with off + custom-shader on one line
        inline_kdl = """animations {
    window-open { off; duration-ms 215; curve "linear"; custom-shader r#"vec4 open_color(vec3 c, vec3 s) { return vec4(0.0); }"#; }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(inline_kdl, encoding="utf-8")
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "custom", data
        assert data["types"]["window-open"].get("off") is True, data
        assert data["types"]["window-open"]["mode"] == "easing", data
        assert data["types"]["window-open"]["duration_ms"] == 215, data
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "standard"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "standard", data
        assert data["types"]["window-open"].get("off") is True, "Inline off flag must survive style switch"
        before_std = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        skip_std = assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert skip_std == {"success": True, "changed": False, "skipped": True}, skip_std
        assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_std

        # Case G: Slashdashed /-custom-shader must be treated as standard
        slash_kdl = """animations {
    window-open {
        duration-ms 200
        curve "ease-out-quad"
        /-custom-shader r#"
            /* alis:window-transition=abyss-liquid */
            vec4 open_color(vec3 c, vec3 s) { return vec4(0.0); }
        "#
    }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(slash_kdl, encoding="utf-8")
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "standard", data

        # Case H: Monolithic config.kdl (both with existing animations {} and without animations {})
        for mono_name, mono_kdl in (
            ("mono-with-anim", 'prefer-no-csd\nlayout { gaps 16; }\nanimations {\n    window-open {\n        duration-ms 150\n        curve "ease-out-expo"\n    }\n}\n'),
            ("mono-no-anim", 'prefer-no-csd\nlayout { gaps 16; }\n'),
        ):
            m_py = tmp / f"{mono_name}-py"
            m_rs = tmp / f"{mono_name}-rs"
            for home in (m_py, m_rs):
                (home / ".config/niri").mkdir(parents=True)
                (home / ".config/niri/config.kdl").write_text(mono_kdl, encoding="utf-8")
            assert_parity(m_py, m_rs, ["set", "animations", "window-transition", "abyss-liquid"], target_rel="config.kdl")
            data = assert_parity(m_py, m_rs, ["get-animations"], target_rel="config.kdl")
            assert data["window_transition"] == "abyss-liquid", data

        # Case I: GameMode sed toggle on Abyss Liquid config must preserve shaders & stay valid KDL
        gm_file = py_home / ".config/niri/config.d/60-animations.kdl"
        gm_file.write_text(DEFAULT_ANIM.read_text(encoding="utf-8"), encoding="utf-8")
        for sed_expr in (
            r"sed -i '/^animations {/,/^}/ s/^\([ \t]*\)\/\/off$/\1off/'",
            r"sed -i '/^animations {/,/^}/ s/^\([ \t]*\)off$/\1\/\/off/'",
        ):
            subprocess.run(["bash", "-c", f'{sed_expr} "{gm_file}"'], check=True)
            niri_validate(py_home / ".config/niri/config.kdl")
            assert MARKER in gm_file.read_text(encoding="utf-8")

        # Case J: Legacy pre-patch abyss-liquid fixture (without abyss_open_screen_width) upgrades cleanly
        legacy_liquid_kdl = """animations {
    window-open {
        off
        duration-ms 360
        curve "linear"
        custom-shader r#"
            /* alis:window-transition=abyss-liquid */
            vec4 open_color(vec3 coords_geo, vec3 size_geo) {
                return vec4(0.0);
            }
        "#
    }
    window-close {
        duration-ms 330
        curve "linear"
        custom-shader r#"
            /* alis:window-transition=abyss-liquid */
            vec4 close_color(vec3 coords_geo, vec3 size_geo) {
                return vec4(0.0);
            }
        "#
    }
}
"""
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(legacy_liquid_kdl, encoding="utf-8")
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid" and abs(data["open_screen_width"] - 1920.0) < 1e-6, data
        assert data["types"]["window-open"]["duration_ms"] == 950 and data["types"]["window-close"]["duration_ms"] == 950, data
        assert data["types"]["window-open"].get("off") is True, data

        # Case J2: Legacy pre-patch abyss-liquid fixture missing theme helpers upgrades cleanly via liquid-theme
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(legacy_liquid_kdl, encoding="utf-8")
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", "#121820,#44aaff"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid" and abs(data["open_screen_width"] - 1920.0) < 1e-6, data
        assert data["types"]["window-open"]["duration_ms"] == 950 and data["types"]["window-close"]["duration_ms"] == 950, data
        assert data["liquid_surface_color"] == "#121820" and data["liquid_accent_color"] == "#44aaff", data
        assert data["types"]["window-open"].get("off") is True, data

        # Case J3: bottom-edge-inset parity, invalid-value rejection, preservation across updates,
        # and legacy pre-patch upgrade (abyss-liquid KDL without abyss_bottom_edge_inset helper)
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(legacy_liquid_kdl, encoding="utf-8")
        assert_parity(py_home, rs_home, ["set", "animations", "bottom-edge-inset", "10"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid" and abs(data["bottom_edge_inset"] - 10.0) < 1e-6, data
        assert data["types"]["window-open"]["duration_ms"] == 950 and data["types"]["window-close"]["duration_ms"] == 950, data
        assert data["types"]["window-open"].get("off") is True, data
        # Idempotent re-apply + update to 48 + preservation across width/height/theme/transition syncs
        assert_parity(py_home, rs_home, ["set", "animations", "bottom-edge-inset", "10"])
        assert_parity(py_home, rs_home, ["set", "animations", "bottom-edge-inset", "48"])
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", "1200"])
        assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", "#8fc9c2,#006b64"])
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["bottom_edge_inset"] - 48.0) < 1e-6, data
        assert abs(data["open_screen_width"] - 1920.0) < 1e-6 and abs(data["open_screen_height"] - 1200.0) < 1e-6, data
        assert data["liquid_surface_color"] == "#8fc9c2" and data["liquid_accent_color"] == "#006b64", data
        assert_parity(py_home, rs_home, ["set", "animations", "bottom-edge-inset", "0"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["bottom_edge_inset"]) < 1e-6, data
        before_bi_kdl = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        for bad_val in ("-1", "161", "notanumber"):
            assert_parity(py_home, rs_home, ["set", "animations", "bottom-edge-inset", bad_val], expect_rc=1)
            assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_bi_kdl

        # Case J4: liquid-opacity parity, invalid-value rejection, preservation across updates,
        # standard-mode skip, and legacy pre-patch upgrade (abyss-liquid KDL without abyss_theme_surface_opacity)
        for home in (py_home, rs_home):
            (home / ".config/niri/config.d/60-animations.kdl").write_text(legacy_liquid_kdl, encoding="utf-8")
        assert_parity(py_home, rs_home, ["set", "animations", "liquid-opacity", "0.78"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert data["window_transition"] == "abyss-liquid" and abs(data["liquid_surface_opacity"] - 0.78) < 1e-6, data
        assert data["types"]["window-open"].get("off") is True, data
        res_lo_idem = assert_parity(py_home, rs_home, ["set", "animations", "liquid-opacity", "0.780"])
        assert res_lo_idem == {"success": True, "changed": False}, res_lo_idem
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-width", "1920"])
        assert_parity(py_home, rs_home, ["set", "animations", "open-screen-height", "1200"])
        assert_parity(py_home, rs_home, ["set", "animations", "bottom-edge-inset", "10"])
        assert_parity(py_home, rs_home, ["set", "animations", "liquid-theme", "#8fc9c2,#006b64"])
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "abyss-liquid"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["liquid_surface_opacity"] - 0.78) < 1e-6, data
        assert abs(data["bottom_edge_inset"] - 10.0) < 1e-6, data
        assert data["liquid_surface_color"] == "#8fc9c2" and data["liquid_accent_color"] == "#006b64", data
        assert_parity(py_home, rs_home, ["set", "animations", "liquid-opacity", "1.0"])
        data = assert_parity(py_home, rs_home, ["get-animations"])
        assert abs(data["liquid_surface_opacity"] - 1.0) < 1e-6, data
        before_lo_kdl = (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8")
        for bad_op in ("-0.1", "1.01", "abc", "0_5", ""):
            assert_parity(py_home, rs_home, ["set", "animations", "liquid-opacity", bad_op], expect_rc=1)
            assert (py_home / ".config/niri/config.d/60-animations.kdl").read_text(encoding="utf-8") == before_lo_kdl
        assert_parity(py_home, rs_home, ["set", "animations", "window-transition", "standard"])
        skip_lo = assert_parity(py_home, rs_home, ["set", "animations", "liquid-opacity", "0.78"])
        assert skip_lo == {"success": True, "changed": False, "skipped": True}, skip_lo

    print("PASS [2/4]: Default KDL + Python/Rust parity across modular/monolithic/quoted/inline/slashdash/off/GameMode")


def verify_source_contracts() -> None:
    en_us = json.loads((ROOT / "translations/en_US.json").read_text(encoding="utf-8"))
    for key in (
        "Standard",
        "Abyss Liquid",
        "Custom",
        "Window open & close style",
        "Morph windows into Abyss droplets rising from and falling into the bottom screen edge.",
    ):
        assert en_us.get(key) == key, f"translations/en_US.json missing or mismatched key: {key}"

    niri_cfg = (ROOT / "modules/settings/NiriConfig.qml").read_text(encoding="utf-8")
    assert 'id: windowTransitionArray' in niri_cfg
    assert 'root.setConfig("animations", "window-transition", newValue)' in niri_cfg
    assert 'NiriService.refreshAnimationState()' in niri_cfg

    reg = (ROOT / "modules/settings/SettingsPageRegistryData.qml").read_text(encoding="utf-8")
    assert '"liquid", "droplet", "abyss"' in reg

    niri_svc = (ROOT / "services/NiriService.qml").read_text(encoding="utf-8")
    assert "signal windowOpened(var window)" in niri_svc
    assert "signal windowClosed(var window)" in niri_svc
    assert "readonly property bool abyssLiquidWindowOpenActive:" in niri_svc
    assert "readonly property bool abyssLiquidWindowCloseActive:" in niri_svc
    assert "function desiredOpenScreenWidth()" in niri_svc
    assert "function syncOpenScreenWidth()" in niri_svc
    assert "function desiredLiquidThemeKey()" in niri_svc
    assert "function syncLiquidThemeColors()" in niri_svc
    assert "property real bottomEdgeInset:" in niri_svc
    assert "property int windowOpenDurationMs:" in niri_svc
    assert "function reportAbyssBottomEdgeInset(outputName: string, inset: real): void" in niri_svc
    assert "function syncBottomEdgeInset(): void" in niri_svc
    assert "property string liquidSurfaceColor:" in niri_svc
    assert "property string liquidAccentColor:" in niri_svc
    assert "property real liquidSurfaceOpacity:" in niri_svc
    assert "function syncLiquidOpacity(): void" in niri_svc

    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    assert "function _resolveTiledWindowCenterX" not in perim
    assert "along: window.width * 0.5" in perim
    assert "function _resolveWindowBottomSplash(win, isOpen)" in perim
    assert "readonly property real _restingBottomEdgeInset:" in perim
    assert "NiriService.reportAbyssBottomEdgeInset(" in perim
    assert "id: windowOpenBridgeAnim" in perim
    assert "id: windowCloseBridgeAnim" in perim
    assert "PropertyAction {" in perim
    assert "window._windowOpenBridgeStrength = 1.0" in perim
    assert "bottomBridgeStrength: window._windowLiquidBridgeStrength" in perim
    assert "!window._windowCloseDockHold" in perim
    assert "!window._windowOpenDockFastHide" in perim
    assert "_dockEmptyDesktopVisible" in perim
    assert "window._dockEmptyDesktopVisible = window._dockCurrentlyShowOnDesktop" in perim
    assert "function floatingInwardParent(host)" in perim
    assert "function incomingLiquidBridgesForHost(host)" in perim
    assert "activeFloatingBodyModuleIds:" in perim
    assert "activeFloatingLiquidBridges:" in perim
    assert 'xembedsniproxy' in perim
    assert "function onWindowOpened(win)" in perim
    assert "function onWindowClosed(win)" in perim

    field_frag = (ROOT / "modules/abyss/looks/AbyssField.frag").read_text(encoding="utf-8")
    assert "if(effects.w>0.001 && contentMaterial.w>1.0 && insets.w>0.001)" in field_frag
    assert "float effectiveHighlight=material.w*(1.0-bridgeMask);" in field_frag
    assert "float breaker=wave.y*waveMaterial.z*exp(-abs(d+1.2)/2.8)*(1.0-bridgeMask);" in field_frag
    assert "outside*=1.0-bridgeMask;" in field_frag

    for frag_rel in (
        "modules/abyss/looks/AbyssField.frag",
        "modules/abyss/looks/AbyssFloatingLiquid.frag",
        "modules/abyss/looks/AbyssIslandShadowMask.frag",
    ):
        frag_p = ROOT / frag_rel
        qsb_p = ROOT / (frag_rel + ".qsb")
        assert frag_p.is_file() and qsb_p.is_file(), f"Missing compiled shader pair for {frag_rel}"
        assert qsb_p.stat().st_mtime >= frag_p.stat().st_mtime - 1.0, f"Stale compiled shader: {qsb_p}"

    island_surf = (ROOT / "modules/abyss/bar/AbyssDetachedIslandSurface.qml").read_text(encoding="utf-8")
    assert "AbyssIslandShadowMask.frag.qsb" in island_surf
    assert "readonly property real effectiveOpacity: AbyssStyle.contentOpacity" in island_surf
    assert "root.effectiveOpacity < 0.995" in island_surf
    assert "property var liquidBridges: []" in island_surf
    assert "id: cornerWrapShadowWrap" in island_surf

    body_host = (ROOT / "modules/abyss/AbyssBodyHost.qml").read_text(encoding="utf-8")
    assert "property var incomingLiquidBridges: []" in body_host
    assert 'objectName: "abyssFloatingPopupShadowWrap"' in body_host
    assert "AbyssIslandShadowMask.frag.qsb" in body_host

    media_popup = (ROOT / "modules/mediaControls/BarMediaPopup.qml").read_text(encoding="utf-8")
    assert "readonly property bool isCurrentTab:" in media_popup

    generic_pres = (ROOT / "modules/abyss/AbyssGenericPopupPresenter.qml").read_text(encoding="utf-8")
    assert "_latchedSourceRect" in generic_pres
    assert "_latchedPillRect" in generic_pres

    abyss_bar = (ROOT / "modules/abyss/bar/AbyssBar.qml").read_text(encoding="utf-8")
    assert "readonly property bool autoHideFloatingBodyHeld:" in abyss_bar
    assert "function liquidBridgesForRect(" in abyss_bar
    print("PASS [3/4]: Source, search registry & localization contracts")


def verify_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP [4/4]: qs binary unavailable for silent QML runtime check")
        return

    qml_code = """import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssWave.js" as AbyssWave

Window {
    id: root
    visible: true
    width: 1080
    height: 900
    color: "#111820"
    Component.onCompleted: Quickshell.watchFiles = false

    property int openedCount: 0
    property int closedCount: 0
    property var lastOpened: null
    property var lastClosed: null
    property var errors: []

    function check(cond, msg) {
        if (!cond) errors.push(msg)
    }

    Connections {
        target: NiriService
        function onWindowOpened(win) {
            root.openedCount++
            root.lastOpened = win
        }
        function onWindowClosed(win) {
            root.closedCount++
            root.lastClosed = win
        }
    }

    AbyssWaveController {
        id: waves
        outputWidth: 1920
        outputHeight: 1080
        presented: true
        wavesEnabled: true
    }

    Item {
        id: niriHost
        width: 640
        height: 900
        Loader {
            id: niriLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("modules/settings/NiriConfig.qml")
            onLoaded: {
                if (item) item.activeSection = "windows"
            }
        }
    }

    function findChild(item, predicate) {
        if (!item) return null
        if (predicate(item)) return item
        if (item.contentItem && item.contentItem !== item) {
            const insideContent = findChild(item.contentItem, predicate)
            if (insideContent) return insideContent
        }
        const kids = item.children || []
        for (let i = 0; i < kids.length; ++i) {
            const found = findChild(kids[i], predicate)
            if (found) return found
        }
        return null
    }

    Timer {
        interval: 260
        running: true
        repeat: false
        onTriggered: {
            // 1. Pre-ready WindowsChanged / WindowOpenedOrChanged must NOT emit splash signals
            NiriService.windowListReady = false
            NiriService.handleWindowOpenedOrChanged({ window: { id: 10, workspace_id: 1, title: "Init" } })
            root.check(root.openedCount === 0, "windowOpened must not fire before windowListReady")

            // 2. Snapshot marks ready without emitting windowOpened
            NiriService.handleWindowsChanged({ windows: [{ id: 10, workspace_id: 1, title: "Init" }] })
            root.check(NiriService.windowListReady === true, "windowListReady should be true after WindowsChanged")
            root.check(root.openedCount === 0, "WindowsChanged must not fire windowOpened")

            // 3. Updating existing window must NOT emit windowOpened
            NiriService.handleWindowOpenedOrChanged({ window: { id: 10, workspace_id: 1, title: "Renamed" } })
            root.check(root.openedCount === 0, "Title/change update must not fire windowOpened")

            // 4. Newly opened window MUST emit windowOpened
            NiriService.handleWindowOpenedOrChanged({
                window: {
                    id: 20,
                    workspace_id: 1,
                    is_floating: false,
                    layout: { pos_in_scrolling_layout: [2, 1], tile_pos_in_workspace_view: null, tile_size: [900, 960] }
                }
            })
            root.check(root.openedCount === 1 && root.lastOpened?.id === 20, "New window must emit windowOpened(id=20)")

            // 5. Closing existing window MUST emit windowClosed with prior window metadata
            NiriService.handleWindowClosed({ id: 20 })
            root.check(root.closedCount === 1 && root.lastClosed?.id === 20, "Closing window must emit windowClosed(id=20)")

            // 6. Closing unknown id must NOT emit windowClosed
            NiriService.handleWindowClosed({ id: 9999 })
            root.check(root.closedCount === 1, "Unknown id close must not emit windowClosed")

            // 7. Per-event active flags track animationsEnabled, windowTransitionStyle, and per-event off state
            NiriService.animationsEnabled = true
            NiriService.windowTransitionStyle = "abyss-liquid"
            NiriService.windowOpenAnimationEnabled = true
            NiriService.windowCloseAnimationEnabled = true
            root.check(NiriService.abyssLiquidWindowOpenActive === true && NiriService.abyssLiquidWindowCloseActive === true,
                "Both open and close liquid flags must be true")
            NiriService.windowCloseAnimationEnabled = false
            root.check(NiriService.abyssLiquidWindowOpenActive === true && NiriService.abyssLiquidWindowCloseActive === false,
                "Disabling window-close must gate only close active flag")
            NiriService.windowOpenAnimationEnabled = false
            root.check(NiriService.abyssLiquidWindowOpenActive === false && NiriService.abyssLiquidWindowCloseActive === false,
                "Disabling both open & close must gate both active flags")
            NiriService.windowOpenAnimationEnabled = true
            NiriService.windowCloseAnimationEnabled = true
            NiriService.animationsEnabled = false
            root.check(NiriService.abyssLiquidWindowTransition === false && !NiriService.abyssLiquidWindowOpenActive && !NiriService.abyssLiquidWindowCloseActive,
                "Disabling animations globally must disable all liquid flags")
            NiriService.animationsEnabled = true
            NiriService.windowTransitionStyle = "standard"
            root.check(NiriService.abyssLiquidWindowTransition === false, "standard mode must disable liquid flag")

            // 7b. desiredOpenScreenWidth() across empty, uniform, mismatched, and rotated outputs
            NiriService.outputs = ({})
            root.check(NiriService.desiredOpenScreenWidth() === -1, "Empty outputs must return -1")
            NiriService.outputs = ({ "eDP-1": { logical: { width: 1920, height: 1200, transform: "Normal" } } })
            root.check(NiriService.desiredOpenScreenWidth() === 1920, "Single 1920 output must return 1920")
            NiriService.outputs = ({
                "eDP-1": { logical: { width: 1920, height: 1080, transform: "Normal" } },
                "HDMI-A-1": { logical: { width: 1920, height: 1200, transform: "Normal" } }
            })
            root.check(NiriService.desiredOpenScreenWidth() === 1920, "Uniform dual 1920 outputs must return 1920")
            NiriService.outputs = ({
                "eDP-1": { logical: { width: 1920, height: 1200, transform: "Normal" } },
                "DP-1": { logical: { width: 2560, height: 1440, transform: "Normal" } }
            })
            root.check(NiriService.desiredOpenScreenWidth() === 0, "Mismatched dual widths must fall back to 0")
            NiriService.outputs = ({ "DP-1": { logical: { width: 1080, height: 1920, transform: "90" } } })
            root.check(NiriService.desiredOpenScreenWidth() === 0, "Rotated output must fall back to 0")

            // 7c. desiredLiquidThemeKey() tracks live Screen Edges palette & handles m3colors.transparent fallback
            const prevTrans = Appearance.m3colors.transparent
            const prevBg = Appearance.m3colors.m3background
            const prevPrim = Appearance.m3colors.m3primary
            Appearance.m3colors.transparent = false
            Appearance.m3colors.m3background = "#0a0f0e"
            Appearance.m3colors.m3primary = "#82d6c8"
            root.check(NiriService.desiredLiquidThemeKey().toLowerCase().endsWith(",#82d6c8"),
                "desiredLiquidThemeKey must track primary accent, got " + NiriService.desiredLiquidThemeKey())
            Appearance.m3colors.transparent = true
            root.check(NiriService.desiredLiquidThemeKey() === "#0a0f0e,#82d6c8",
                "desiredLiquidThemeKey must fall back to m3background when colLayer0Base is transparent, got " + NiriService.desiredLiquidThemeKey())
            Appearance.m3colors.transparent = false
            Appearance.m3colors.m3background = "#240c14"
            Appearance.m3colors.m3primary = "#e8799a"
            root.check(NiriService.desiredLiquidThemeKey().endsWith(",#e8799a"),
                "desiredLiquidThemeKey must react to theme color change, got " + NiriService.desiredLiquidThemeKey())
            Appearance.m3colors.m3background = prevBg
            Appearance.m3colors.m3primary = prevPrim
            Appearance.m3colors.transparent = prevTrans

            // 8. Bottom-edge AbyssWave physics + power-saver gate verification
            const sim = AbyssWave.create(128, 1920, 1080, AbyssWave.parameters({ preset: "balanced" }))
            AbyssWave.impulse(sim, "bottom", 485, 220, 0.52, 1.4)
            AbyssWave.travel(sim, "bottom", 485, 220, 0.52, 1.4)
            root.check(sim.mode === "ACTIVE" && sim.traveling.length === 2,
                "Bottom-edge AbyssWave impulse+travel must activate solver and emit 2 wave packets")
            waves.impulse("bottom", 850, 220, 0.52, 1.4, "open")
            waves.impulse("bottom", 850, 220, -0.58, 1.6, "close")
            if (waves.motionAllowed) {
                root.check(waves.mode === "ACTIVE", "Bottom-edge window impulse must wake AbyssWaveController when motionAllowed, got " + waves.mode)
            } else {
                root.check(waves.mode === "SLEEPING", "AbyssWaveController must respect power-saver/motionAllowed gate when disallowed, got " + waves.mode)
            }

            // 9. Real NiriConfig.qml windowTransitionOptions & boundary widths (360 / 640 / 1000) in BOTH 3-option and 4-option modes
            root.check(niriLoader.status === Loader.Ready && niriLoader.item !== null, "Real NiriConfig.qml failed to load: status=" + niriLoader.status)
            const niriPage = niriLoader.item
            if (niriPage) {
                niriPage.activeSection = "windows"
                const selector = root.findChild(niriPage, it => it && it.objectName === "niriWindowTransitionArray")
                root.check(selector !== null, "windowTransitionArray must mount inside real NiriConfig.qml")
                if (selector) {
                    for (const mode of ["standard", "fade", "abyss-liquid", "custom"]) {
                        niriPage.animationsData = { enabled: true, slowdown: 1.0, window_transition: mode, types: {} }
                        const expectedOpts = mode === "custom" ? 4 : 3
                        root.check(niriPage.windowTransitionOptions.length === expectedOpts,
                            "Expected " + expectedOpts + " options in " + mode + " mode, got " + niriPage.windowTransitionOptions.length)
                        const values = niriPage.windowTransitionOptions.map(o => o.value)
                        root.check(values.includes("standard") && values.includes("fade") && values.includes("abyss-liquid"),
                            "Base transition options missing in " + mode + " mode: " + JSON.stringify(values))
                        root.check(selector.currentValue === mode, "currentValue mismatch for " + mode)
                        for (const w of [360, 640, 1000]) {
                            niriHost.width = w
                            selector.forceLayout()
                            root.check(selector.implicitHeight > 0 && selector.width <= w + 1,
                                "windowTransitionArray bounds invalid mode=" + mode + " w=" + w + " actualW=" + selector.width + " h=" + selector.implicitHeight)
                            const kids = selector.children || []
                            for (let k = 0; k < kids.length; ++k) {
                                const child = kids[k]
                                if (child && child.visible && child.width > 0) {
                                    root.check(child.x + child.width <= selector.width + 2,
                                        "Segment clipped right edge mode=" + mode + " hostW=" + w + " childRight=" + (child.x + child.width) + " selW=" + selector.width)
                                }
                            }
                        }
                    }
                }
            }

            if (root.errors.length > 0) {
                console.error("FAIL:", JSON.stringify(root.errors))
                Qt.exit(1)
            } else {
                console.log("QML_RUNTIME_PASS")
                Qt.exit(0)
            }
        }
    }
}
"""

    with tempfile.TemporaryDirectory(prefix="alis-liquid-qml-") as td:
        tmp = Path(td)
        shell_dir = tmp / "shell"
        shell_dir.mkdir()
        for entry in (
            "modules",
            "services",
            "GlobalStates.qml",
            "qmldir",
            "assets",
            "scripts",
            "defaults",
            "translations",
        ):
            (shell_dir / entry).symlink_to(ROOT / entry)
        (shell_dir / "shell.qml").write_text(qml_code, encoding="utf-8")

        with private_wayland(shell_dir) as session_env:
            if session_env is None:
                print("SKIP [4/4]: private_wayland unavailable for QML runtime check")
                return
            session_env.pop("NIRI_SOCKET", None)
            session_env["QT_QUICK_BACKEND"] = "software"
            res = run_qs(shell_dir, session_env, timeout=30)
            combined = res.stdout + "\n" + res.stderr
            bad_tokens = ("ReferenceError:", "TypeError:", "Unable to assign", "Binding loop", "Failed to load configuration")
            assert res.returncode == 0 and "QML_RUNTIME_PASS" in combined and not any(tok in combined for tok in bad_tokens), (
                f"Silent private-Wayland QML runtime failed (rc={res.returncode}):\n{combined}"
            )
    print("PASS [4/4]: Silent private-Wayland QML runtime (real NiriConfig.qml 3/4-option bounds + NiriService + AbyssWaveController)")


def main() -> int:
    verify_shaders_and_nested_niri()
    verify_defaults_and_parity()
    verify_source_contracts()
    verify_qml_runtime()
    print("ALL ABYSS LIQUID WINDOW ANIMATION CHECKS PASSED!")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
