#!/usr/bin/env python3
"""Comprehensive silent regression suite for Desktop Widgets Overhaul (Part 1).

Covers:
1. Pure-Python TTF GSUB ligature guard over assets/fonts/MaterialSymbolsRounded.ttf
   scanning all modules/background/widgets/**/*.qml (prevents broken ASCII glyphs like 'IS DS').
2. Wallfx v2 smarter outline pipeline (Stage A focal-subject + distractor rejection + hole fill,
   Stage B CV horizon/saliency fallback without AI venv, legacy v1 fast-path & upgrade)
   and `subject-mask` LRU cache (max 16 entries, isolated from prune_non_favourites, video/GIF rejection).
3. Versioned v1 -> v2 backgroundOpacity migration (`PanelFamilyPolicy.migrateWidgetSurfaceOpacity`)
   both via Node unit cases and live Config.qml disk load/readback.
4. Headless Quickshell OpenGL runtime & pixel verification:
   - Appearance.blurBackendFor("widgets") == "wallpaper" in "auto" mode
   - WidgetSurface linear _plateAlpha, live 0.5x ShaderEffectSource blur, z: 5 border overlay across Panel/Island/Glass
   - Shared GithubContributions singleton + DashGithub + GithubWidget (streak/totals/cache/min-default-max sizes)
   - Edit-chrome decoupling (widgetOpacity/dim/windowFadeOpacity/paused MultiEffect do NOT affect edit chrome)
   - behindSubject z-stacking (< 500 even when editSelected) occluded by subjectCutoutLayer (z: 500)
     with widgetEditChromeOverlay (z: 10000) remaining above both.
   - DesktopWidgetEditToolbar Grid & Style tab clean render (zero 'IS DS' / zero QML errors).
"""
from __future__ import annotations

import json
import math
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

if os.environ.get("ALIS_SILENT_TEST_MODE") != "1":
    raise SystemExit(
        subprocess.call(
            [
                sys.executable,
                str(Path(__file__).resolve().parent / "native_test_session.py"),
                "--",
                sys.executable,
                __file__,
                *sys.argv[1:],
            ]
        )
    )

REPO = Path(__file__).resolve().parents[1]
WALLFX_HELPER = REPO / "scripts" / "wallfx" / "wallfx_helper.py"
DEFAULT_WALLFX_VENV = Path.home() / ".local" / "share" / "alis-framework" / "alis" / "wallfx-venv" / "venv" / "bin" / "python"
FONT_PATH = REPO / "assets" / "fonts" / "MaterialSymbolsRounded.ttf"


# ---------------------------------------------------------------------------
# Pure-Python minimal PNG writer & reader (no external PIL required in host py)
# ---------------------------------------------------------------------------
def _png_chunk(tag: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(tag + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)


def write_png(path: Path, width: int, height: int, pixels: bytes, color_type: int = 2) -> None:
    """Write an 8-bit PNG (color_type: 0=L, 2=RGB, 6=RGBA)."""
    bpp = {0: 1, 2: 3, 6: 4}[color_type]
    assert len(pixels) == width * height * bpp
    raw = bytearray()
    stride = width * bpp
    for y in range(height):
        raw.append(0)
        raw.extend(pixels[y * stride : (y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", width, height, 8, color_type, 0, 0, 0)
    data = (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(bytes(raw), 6))
        + _png_chunk(b"IEND", b"")
    )
    path.write_bytes(data)


def read_png_rgba(path: Path) -> tuple[int, int, bytes]:
    """Decode an 8-bit non-interlaced RGB/RGBA/L PNG into raw RGBA bytes."""
    buf = path.read_bytes()
    assert buf[:8] == b"\x89PNG\r\n\x1a\n", f"Not a PNG: {path}"
    pos = 8
    w = h = ct = bit_depth = 0
    idat = bytearray()
    while pos < len(buf):
        length = struct.unpack(">I", buf[pos : pos + 4])[0]
        tag = buf[pos + 4 : pos + 8]
        chunk = buf[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if tag == b"IHDR":
            w, h, bit_depth, ct, _, _, interlace = struct.unpack(">IIBBBBB", chunk)
            assert bit_depth == 8 and interlace == 0, f"Unsupported PNG format {bit_depth}/{interlace}"
        elif tag == b"IDAT":
            idat.extend(chunk)
        elif tag == b"IEND":
            break
    raw = zlib.decompress(bytes(idat))
    bpp = {0: 1, 2: 3, 4: 2, 6: 4}[ct]
    stride = w * bpp
    recon = bytearray(h * stride)
    for y in range(h):
        ftype = raw[y * (stride + 1)]
        row_in = raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)]
        out_off = y * stride
        prev_off = (y - 1) * stride
        for i in range(stride):
            x = row_in[i]
            a = recon[out_off + i - bpp] if i >= bpp else 0
            b = recon[prev_off + i] if y > 0 else 0
            c = recon[prev_off + i - bpp] if (y > 0 and i >= bpp) else 0
            if ftype == 0:
                v = x
            elif ftype == 1:
                v = (x + a) & 0xFF
            elif ftype == 2:
                v = (x + b) & 0xFF
            elif ftype == 3:
                v = (x + ((a + b) >> 1)) & 0xFF
            elif ftype == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                v = (x + pr) & 0xFF
            else:
                raise AssertionError(f"Unknown PNG filter {ftype}")
            recon[out_off + i] = v
    if ct == 6:
        return w, h, bytes(recon)
    rgba = bytearray(w * h * 4)
    for idx in range(w * h):
        if ct == 2:
            rgba[idx * 4 : idx * 4 + 3] = recon[idx * 3 : idx * 3 + 3]
            rgba[idx * 4 + 3] = 255
        elif ct == 0:
            v = recon[idx]
            rgba[idx * 4 : idx * 4 + 4] = bytes((v, v, v, 255))
        elif ct == 4:
            v = recon[idx * 2]
            a = recon[idx * 2 + 1]
            rgba[idx * 4 : idx * 4 + 4] = bytes((v, v, v, a))
    return w, h, bytes(rgba)


# ---------------------------------------------------------------------------
# 1. Pure-Python OpenType GSUB ligature guard for MaterialSymbolsRounded.ttf
# ---------------------------------------------------------------------------
def extract_ttf_ligatures(font_path: Path) -> set[str]:
    data = font_path.read_bytes()
    num_tables = struct.unpack(">H", data[4:6])[0]
    tables: dict[str, tuple[int, int]] = {}
    for i in range(num_tables):
        off = 12 + i * 16
        tag = data[off : off + 4].decode("ascii")
        t_off, t_len = struct.unpack(">II", data[off + 8 : off + 16])
        tables[tag] = (t_off, t_len)

    # Parse cmap (format 4 / 12) to map glyph id -> ASCII char
    cmap_off, _ = tables["cmap"]
    num_sub = struct.unpack(">H", data[cmap_off + 2 : cmap_off + 4])[0]
    gid_to_char: dict[int, str] = {}
    for i in range(num_sub):
        rec = cmap_off + 4 + i * 8
        pid, eid, sub_rel = struct.unpack(">HHI", data[rec : rec + 8])
        sub_off = cmap_off + sub_rel
        fmt = struct.unpack(">H", data[sub_off : sub_off + 2])[0]
        if fmt == 4:
            seg_count = struct.unpack(">H", data[sub_off + 6 : sub_off + 8])[0] // 2
            end_off = sub_off + 14
            start_off = end_off + seg_count * 2 + 2
            delta_off = start_off + seg_count * 2
            range_off = delta_off + seg_count * 2
            for s in range(seg_count):
                end_c = struct.unpack(">H", data[end_off + s * 2 : end_off + s * 2 + 2])[0]
                start_c = struct.unpack(">H", data[start_off + s * 2 : start_off + s * 2 + 2])[0]
                delta = struct.unpack(">h", data[delta_off + s * 2 : delta_off + s * 2 + 2])[0]
                ro = struct.unpack(">H", data[range_off + s * 2 : range_off + s * 2 + 2])[0]
                if start_c > 127:
                    continue
                for cp in range(start_c, min(end_c, 127) + 1):
                    if ro == 0:
                        gid = (cp + delta) & 0xFFFF
                    else:
                        addr = range_off + s * 2 + ro + (cp - start_c) * 2
                        gid = struct.unpack(">H", data[addr : addr + 2])[0]
                        if gid != 0:
                            gid = (gid + delta) & 0xFFFF
                    if gid != 0 and 32 <= cp <= 126:
                        gid_to_char[gid] = chr(cp)
        elif fmt == 12:
            n_groups = struct.unpack(">I", data[sub_off + 12 : sub_off + 16])[0]
            for g in range(n_groups):
                go = sub_off + 16 + g * 12
                sc, ec, sg = struct.unpack(">III", data[go : go + 12])
                if sc > 127:
                    continue
                for cp in range(sc, min(ec, 127) + 1):
                    if 32 <= cp <= 126:
                        gid_to_char[sg + (cp - sc)] = chr(cp)

    def read_coverage(cov_off: int) -> list[int]:
        fmt = struct.unpack(">H", data[cov_off : cov_off + 2])[0]
        if fmt == 1:
            cnt = struct.unpack(">H", data[cov_off + 2 : cov_off + 4])[0]
            return list(struct.unpack(f">{cnt}H", data[cov_off + 4 : cov_off + 4 + cnt * 2]))
        if fmt == 2:
            cnt = struct.unpack(">H", data[cov_off + 2 : cov_off + 4])[0]
            out: list[int] = []
            for r in range(cnt):
                ro = cov_off + 4 + r * 6
                sg, eg, _ = struct.unpack(">HHH", data[ro : ro + 6])
                out.extend(range(sg, eg + 1))
            return out
        return []

    gsub_off, _ = tables["GSUB"]
    lookup_list_off = gsub_off + struct.unpack(">H", data[gsub_off + 8 : gsub_off + 10])[0]
    lookup_count = struct.unpack(">H", data[lookup_list_off : lookup_list_off + 2])[0]
    ligatures: set[str] = set()

    for li in range(lookup_count):
        lo = lookup_list_off + struct.unpack(
            ">H", data[lookup_list_off + 2 + li * 2 : lookup_list_off + 4 + li * 2]
        )[0]
        ltype, _, sub_cnt = struct.unpack(">HHH", data[lo : lo + 6])
        for si in range(sub_cnt):
            so = lo + struct.unpack(">H", data[lo + 6 + si * 2 : lo + 8 + si * 2])[0]
            real_type = ltype
            real_so = so
            if ltype == 7:  # Extension substitution
                ext_type = struct.unpack(">H", data[so + 2 : so + 4])[0]
                ext_off = struct.unpack(">I", data[so + 4 : so + 8])[0]
                real_type = ext_type
                real_so = so + ext_off
            if real_type != 4:
                continue
            sfmt = struct.unpack(">H", data[real_so : real_so + 2])[0]
            if sfmt != 1:
                continue
            cov_rel, ligset_cnt = struct.unpack(">HH", data[real_so + 2 : real_so + 6])
            first_gids = read_coverage(real_so + cov_rel)
            for idx, fgid in enumerate(first_gids[:ligset_cnt]):
                fc = gid_to_char.get(fgid)
                if not fc:
                    continue
                ls_off = real_so + struct.unpack(
                    ">H", data[real_so + 6 + idx * 2 : real_so + 8 + idx * 2]
                )[0]
                lig_cnt = struct.unpack(">H", data[ls_off : ls_off + 2])[0]
                for lgi in range(lig_cnt):
                    lg_off = ls_off + struct.unpack(
                        ">H", data[ls_off + 2 + lgi * 2 : ls_off + 4 + lgi * 2]
                    )[0]
                    comp_cnt = struct.unpack(">H", data[lg_off + 2 : lg_off + 4])[0]
                    if comp_cnt < 2:
                        continue
                    comp_gids = struct.unpack(
                        f">{comp_cnt - 1}H",
                        data[lg_off + 4 : lg_off + 4 + (comp_cnt - 1) * 2],
                    )
                    chars = [fc]
                    ok = True
                    for cg in comp_gids:
                        ch = gid_to_char.get(cg)
                        if not ch:
                            ok = False
                            break
                        chars.append(ch)
                    if ok:
                        ligatures.add("".join(chars))
    return ligatures


def test_material_symbols_ligatures() -> None:
    assert FONT_PATH.is_file(), f"Missing font {FONT_PATH}"
    ligs = extract_ttf_ligatures(FONT_PATH)
    assert len(ligs) > 3500, f"Unexpectedly few ligatures parsed: {len(ligs)}"
    assert "layers" in ligs and "flip_to_back" in ligs and "islands" not in ligs

    # Collect all icon string literals assigned to MaterialSymbol or icon properties across
    # desktop widgets, bar modules, vertical bar modules, and Abyss Screen Edge modules.
    scan_dirs = [
        REPO / "modules" / "background" / "widgets",
        REPO / "modules" / "bar",
        REPO / "modules" / "verticalBar",
        REPO / "modules" / "abyss",
    ]
    icon_prop_re = re.compile(r"""\b(?:buttonIcon|icon|materialIcon|iconName|symbol|glyph)\s*:\s*""")
    mat_sym_re = re.compile(r"MaterialSymbol\s*\{")
    text_prop_re = re.compile(r"""\btext\s*:\s*""")
    str_lit_re = re.compile(r'"([a-z][a-z0-9_]{1,40})"')

    def slice_value_expr(text: str, start: int) -> str:
        """Read a single QML/JS property value expression up to top-level ',', ';', '}', or newline."""
        depth_p = depth_b = 0
        in_str = None
        i = start
        while i < len(text):
            ch = text[i]
            if in_str:
                if ch == "\\" and i + 1 < len(text):
                    i += 2
                    continue
                if ch == in_str:
                    in_str = None
                i += 1
                continue
            if ch in ('"', "'"):
                in_str = ch
            elif ch == "(":
                depth_p += 1
            elif ch == ")":
                depth_p = max(0, depth_p - 1)
            elif ch == "[":
                depth_b += 1
            elif ch == "]":
                depth_b = max(0, depth_b - 1)
            elif depth_p == 0 and depth_b == 0 and ch in (",", ";", "}", "\n"):
                break
            i += 1
        return text[start:i]

    def extract_result_strings(expr: str) -> list[str]:
        """Extract string literals that can be produced as icon names (excluding comparison operands)."""
        cleaned = re.sub(r'[!=]==?\s*"[^"]*"', "", expr)
        # Skip function call arguments like Config.getNestedValue("...")
        cleaned = re.sub(r'\b[A-Za-z0-9_.]+\s*\([^()]*\)', "", cleaned)
        return str_lit_re.findall(cleaned)

    bad: list[tuple[str, int, str]] = []
    files_scanned = 0
    for scan_dir in scan_dirs:
        for qml_file in sorted(scan_dir.rglob("*.qml")):
            files_scanned += 1
            src = qml_file.read_text(encoding="utf-8")
            lines = src.splitlines()
            # 1. Check icon:/iconName:/buttonIcon:/materialIcon:/symbol:/glyph: property lines
            for lineno, line in enumerate(lines, 1):
                stripped = line.strip()
                if stripped.startswith("//"):
                    continue
                for m in icon_prop_re.finditer(line):
                    expr = slice_value_expr(line, m.end())
                    for tok in extract_result_strings(expr):
                        if tok not in ligs:
                            bad.append((str(qml_file.relative_to(REPO)), lineno, tok))
            # 2. Check MaterialSymbol { ... text: ... } blocks
            for m in mat_sym_re.finditer(src):
                start = m.end()
                depth = 1
                pos = start
                while pos < len(src) and depth > 0:
                    ch = src[pos]
                    if ch == "{":
                        depth += 1
                    elif ch == "}":
                        depth -= 1
                    pos += 1
                block = src[start : pos - 1]
                base_line = src[:start].count("\n") + 1
                for tm in text_prop_re.finditer(block):
                    expr = slice_value_expr(block, tm.end())
                    for tok in extract_result_strings(expr):
                        if tok not in ligs:
                            lineno = base_line + block[: tm.start()].count("\n")
                            bad.append((str(qml_file.relative_to(REPO)), lineno, tok))

    assert not bad, f"Invalid MaterialSymbol ligatures found across widgets/bar/abyss: {bad}"
    print(f"LIGATURE_GUARD_PASS scanned={files_scanned} files, ligatures={len(ligs)}")


# ---------------------------------------------------------------------------
# 2. Wallfx v2 smarter outline + subject-mask LRU tests
# ---------------------------------------------------------------------------
def _make_portrait_and_mock_mask(img_path: Path, mask_path: Path, w: int = 320, h: int = 200) -> None:
    """Create a synthetic wallpaper + noisy raw AI probability map containing:
    - A large focal foreground subject (right-center, ~19% area) with an interior small hole (< 1%)
    - A tiny bright moon distractor in the top-left corner (~0.5% area)
    """
    rgb = bytearray(w * h * 3)
    mask = bytearray(w * h)
    for y in range(h):
        for x in range(w):
            # Smooth twilight sky background
            bg_r = int(20 + 25 * (y / h))
            bg_g = int(32 + 38 * (y / h))
            bg_b = int(68 + 45 * (y / h))
            r, g, b = bg_r, bg_g, bg_b
            m_val = 4

            # Tiny moon distractor at (36, 30), radius 10 (~0.49% of 320x200)
            dm = math.hypot(x - 36, y - 30)
            if dm <= 10.0:
                r, g, b = 245, 240, 210
                m_val = 235

            # Main focal subject (rounded tall silhouette) centered at (195, 115), rx=52, ry=74
            dx = (x - 195) / 52.0
            dy = (y - 115) / 74.0
            d_main = math.hypot(dx, dy)
            if d_main <= 1.0:
                r, g, b = 215, 92, 68
                # Soft probability edge + high confidence interior
                if d_main < 0.90:
                    m_val = 242
                else:
                    m_val = int(242 * max(0.0, (1.0 - d_main) / 0.10))
                # Small interior hole (< 0.6% area) at (195, 108), radius 7
                if math.hypot(x - 195, y - 108) <= 7.0:
                    m_val = 12

            idx = y * w + x
            rgb[idx * 3] = r
            rgb[idx * 3 + 1] = g
            rgb[idx * 3 + 2] = b
            mask[idx] = max(0, min(255, m_val))
    write_png(img_path, w, h, bytes(rgb), color_type=2)
    write_png(mask_path, w, h, bytes(mask), color_type=0)


def _make_landscape_mountain_png(img_path: Path, seed: int = 0, w: int = 320, h: int = 200) -> None:
    """Create a synthetic landscape wallpaper with clear sky upper half + mountain ridge foreground."""
    rgb = bytearray(w * h * 3)
    peak1_x = 95 + (seed * 17) % 60
    peak2_x = 220 + (seed * 13) % 50
    for y in range(h):
        for x in range(w):
            # Mountain horizon curve around y = 95..135
            ridge = (
                122
                - 42 * math.exp(-((x - peak1_x) / 48.0) ** 2)
                - 34 * math.exp(-((x - peak2_x) / 55.0) ** 2)
                + 6 * math.sin(x * 0.04 + seed)
            )
            if y < ridge:
                # Clear light sky gradient
                t = y / max(1.0, ridge)
                r = int(155 + 55 * t)
                g = int(195 + 35 * t)
                b = int(238 + 12 * t)
            else:
                # Dark forest/rock foreground mountain with distinct contrast
                depth = min(1.0, (y - ridge) / 60.0)
                r = int(24 + 14 * (1.0 - depth) + (seed % 9))
                g = int(34 + 18 * (1.0 - depth))
                b = int(42 + 12 * (1.0 - depth))
            idx = (y * w + x) * 3
            rgb[idx] = max(0, min(255, r))
            rgb[idx + 1] = max(0, min(255, g))
            rgb[idx + 2] = max(0, min(255, b))
    write_png(img_path, w, h, bytes(rgb), color_type=2)


def _make_flat_png(img_path: Path, w: int = 240, h: int = 150) -> None:
    rgb = bytes([112, 118, 126] * (w * h))
    write_png(img_path, w, h, rgb, color_type=2)


def test_wallfx_v2_and_subject_mask() -> None:
    py = str(DEFAULT_WALLFX_VENV) if DEFAULT_WALLFX_VENV.is_file() else sys.executable
    if not DEFAULT_WALLFX_VENV.is_file():
        raise AssertionError(f"Expected wallfx venv python at {DEFAULT_WALLFX_VENV} for real OpenCV v2 tests")

    with tempfile.TemporaryDirectory(prefix="alis-wallfx-v2-") as td:
        tmp = Path(td)
        cache_dir = tmp / "cache"
        fav_file = tmp / "favourites.json"
        portrait = tmp / "portrait.png"
        mock_mask = tmp / "mock-mask.png"
        _make_portrait_and_mock_mask(portrait, mock_mask)

        base_env = os.environ.copy()
        base_env["ALIS_WALLFX_CACHE_DIR"] = str(cache_dir)
        base_env["ALIS_WALLFX_NO_BG_SPAWN"] = "1"
        base_env["ALIS_WALLFX_VENV_DIR"] = "/nonexistent-wallfx-venv"

        # 2a. Stage A smart focal subject: distractor rejection + hole fill + RGBA -subject.png + raw -mascara.png preserved
        env_mock = base_env.copy()
        env_mock["ALIS_WALLFX_MOCK_MASK"] = str(mock_mask)
        res = subprocess.run(
            [py, str(WALLFX_HELPER), "bake", str(portrait), "--force"],
            env=env_mock,
            capture_output=True,
            text=True,
            timeout=30,
        )
        assert res.returncode == 0, f"wallfx bake failed: {res.stderr}\n{res.stdout}"
        out = json.loads(res.stdout.strip().splitlines()[-1])
        assert out.get("ok") is True, f"Stage A bake not ok: {out}"

        perfil_dir = cache_dir / "perfil"
        metas = list(perfil_dir.glob("*.json"))
        assert len(metas) == 1, f"Expected 1 perfil meta, got {metas}"
        meta = json.loads(metas[0].read_text())
        key = metas[0].stem
        assert int(meta.get("v", 0)) == 5, f"Expected schema v5, got {meta}"
        assert meta.get("ok") is True and meta.get("source") == "ai", f"Unexpected Stage A meta: {meta}"
        assert re.match(r"^#[0-9a-fA-F]{6}$", str(meta.get("inkHex", ""))), f"Missing inkHex in v3 meta: {meta}"
        assert re.match(r"^#[0-9a-fA-F]{6}$", str(meta.get("emberHex", ""))), f"Missing emberHex in v3 meta: {meta}"
        assert float(meta.get("score", 0)) > 0.3, f"Expected strong focal subject score: {meta}"
        assert (perfil_dir / f"{key}-mascara.png").is_file(), "Raw AI mascara must be preserved"
        subject_png = perfil_dir / f"{key}-subject.png"
        assert subject_png.is_file(), "Clean RGBA -subject.png must be written"
        sw, sh, srgba = read_png_rgba(subject_png)
        assert (sw, sh) == (320, 200)
        # Main subject interior opaque
        alpha_main = srgba[(125 * sw + 195) * 4 + 3]
        assert alpha_main >= 200, f"Main subject interior alpha too low: {alpha_main}"
        # Small interior hole filled
        alpha_hole = srgba[(108 * sw + 195) * 4 + 3]
        assert alpha_hole >= 170, f"Small interior hole not filled: {alpha_hole}"
        # Tiny corner moon distractor rejected
        alpha_moon = srgba[(30 * sw + 36) * 4 + 3]
        assert alpha_moon <= 30, f"Corner moon distractor leaked into subject mask: {alpha_moon}"

        # Reuse perfil subject mask immediately via `subject-mask`
        res_sm_reuse = subprocess.run(
            [py, str(WALLFX_HELPER), "subject-mask", str(portrait)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        assert res_sm_reuse.returncode == 0
        sm_reuse = json.loads(res_sm_reuse.stdout.strip().splitlines()[-1])
        assert sm_reuse.get("ok") is True and sm_reuse.get("source") == "perfil", f"Expected perfil reuse: {sm_reuse}"
        assert Path(sm_reuse["mask"]) == subject_png

        # 2b. Legacy v1 cache fast-path compatibility (resolve returns perfil immediately without blocking)
        v1_meta = dict(meta)
        v1_meta["v"] = 1
        metas[0].write_text(json.dumps(v1_meta), encoding="utf-8")
        fav_file.write_text(json.dumps({str(portrait): True}), encoding="utf-8")
        res_v1 = subprocess.run(
            [py, str(WALLFX_HELPER), "resolve", str(portrait), "--favourites-file", str(fav_file)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        assert res_v1.returncode == 0
        r_v1 = json.loads(res_v1.stdout.strip().splitlines()[-1])
        assert r_v1.get("mode") == "perfil", f"Legacy v1 cache failed to resolve as perfil: {r_v1}"
        assert abs(float(r_v1.get("sdRange", 0)) - 16.0) < 0.01
        assert abs(float(r_v1.get("lineW", 0)) - 2.2) < 0.01

        # 2c. Stage B CV fallback with NO AI venv: mountain horizon succeeds, flat image cleanly rejects
        mountain = tmp / "mountain.png"
        flat = tmp / "flat.png"
        _make_landscape_mountain_png(mountain, seed=1)
        _make_flat_png(flat)

        res_mtn = subprocess.run(
            [py, str(WALLFX_HELPER), "subject-mask", str(mountain)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        assert res_mtn.returncode == 0, res_mtn.stderr
        mtn_out = json.loads(res_mtn.stdout.strip().splitlines()[-1])
        assert mtn_out.get("ok") is True, f"Stage B mountain fallback failed: {mtn_out}"
        mw, mh, mrgba = read_png_rgba(Path(mtn_out["mask"]))
        # Sky near top should be transparent, mountain base near bottom should be opaque
        sky_a = mrgba[(18 * mw + mw // 2) * 4 + 3]
        base_a = mrgba[((mh - 16) * mw + mw // 2) * 4 + 3]
        assert sky_a <= 35, f"Sky mistakenly marked as foreground (alpha={sky_a})"
        assert base_a >= 190, f"Mountain foreground missing at bottom (alpha={base_a})"

        res_flat = subprocess.run(
            [py, str(WALLFX_HELPER), "subject-mask", str(flat)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        assert res_flat.returncode == 0
        flat_out = json.loads(res_flat.stdout.strip().splitlines()[-1])
        assert flat_out.get("ok") is False, f"Flat uniform image should have no subject: {flat_out}"

        # 2d. Unsupported video/GIF rejection
        fake_gif = tmp / "anim.gif"
        fake_mp4 = tmp / "clip.mp4"
        fake_gif.write_bytes(b"GIF89a")
        fake_mp4.write_bytes(b"\x00\x00\x00\x18ftypmp42")
        for media in (fake_gif, fake_mp4):
            rm = subprocess.run(
                [py, str(WALLFX_HELPER), "subject-mask", str(media)],
                env=base_env,
                capture_output=True,
                text=True,
                timeout=15,
            )
            assert rm.returncode == 0
            mo = json.loads(rm.stdout.strip().splitlines()[-1])
            assert mo.get("ok") is False and mo.get("reason") == "unsupported", f"Expected unsupported for {media.name}: {mo}"

        # 2d-extra: Smooth radial gradient (zero real edges) MUST be rejected cleanly by Stage B
        rad_wp = tmp / "radial_gradient.png"
        rad_rgb = bytearray(320 * 180 * 3)
        for y in range(180):
            for x in range(320):
                d = math.hypot((x - 160) / 160.0, (y - 90) / 90.0)
                r_v = int(max(0, min(255, 220 * math.exp(-d * 1.4))))
                g_v = int(max(0, min(255, 140 * math.exp(-d * 1.2) + 20)))
                b_v = int(max(0, min(255, 60 + 90 * d)))
                off = (y * 320 + x) * 3
                rad_rgb[off : off + 3] = bytes((r_v, g_v, b_v))
        write_png(rad_wp, 320, 180, bytes(rad_rgb), color_type=2)
        rrad = subprocess.run(
            [py, str(WALLFX_HELPER), "subject-mask", str(rad_wp)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        assert rrad.returncode == 0, rrad.stderr
        rad_out = json.loads(rrad.stdout.strip().splitlines()[-1])
        assert rad_out.get("ok") is False, f"Smooth radial gradient should not hallucinate a subject: {rad_out}"

        # 2d-corrupt: Corrupt cached mascara.png must not crash bake (falls back cleanly to regenerating mask)
        corrupt_wp = tmp / "corrupt_mascara_scene.png"
        corrupt_wp.write_bytes(portrait.read_bytes())
        ckey = subprocess.run(
            [py, "-c", f"import sys; sys.path.insert(0, {json.dumps(str(WALLFX_HELPER.parent))}); import wallfx_helper as w; print(w._key_for_image({json.dumps(str(corrupt_wp))}))"],
            capture_output=True,
            text=True,
            check=True,
        ).stdout.strip()
        (perfil_dir / f"{ckey}-mascara.png").write_bytes(b"NOT_A_VALID_PNG")
        rcor = subprocess.run(
            [py, str(WALLFX_HELPER), "bake", str(corrupt_wp), "--force"],
            env=env_mock,
            capture_output=True,
            text=True,
            timeout=30,
        )
        assert rcor.returncode == 0, f"Corrupt mascara crashed bake: {rcor.stderr}\n{rcor.stdout}"

        # 2e. LRU cap (16 max) across 18 distinct wallpapers + survival across prune_non_favourites
        for i in range(18):
            wp = tmp / f"lru-{i:02d}.png"
            _make_landscape_mountain_png(wp, seed=i + 10)
            rl = subprocess.run(
                [py, str(WALLFX_HELPER), "subject-mask", str(wp)],
                env=base_env,
                capture_output=True,
                text=True,
                timeout=20,
            )
            assert rl.returncode == 0, rl.stderr
        sm_dir = cache_dir / "subject-masks"
        sm_jsons = list(sm_dir.glob("*.json"))
        sm_pngs = list(sm_dir.glob("*.png"))
        assert len(sm_jsons) <= 16, f"subject-masks LRU cap exceeded: {len(sm_jsons)} metas"
        assert len(sm_pngs) <= 16 and len(sm_pngs) >= 12, f"Unexpected subject-masks PNG count: {len(sm_pngs)}"

        # Prune non-favourites with empty favourites list -> perfil pruned, subject-masks MUST survive!
        empty_fav = tmp / "empty-favs.json"
        empty_fav.write_text("{}", encoding="utf-8")
        rp = subprocess.run(
            [py, str(WALLFX_HELPER), "prune", str(empty_fav)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        assert rp.returncode == 0, rp.stderr
        after_pngs = list(sm_dir.glob("*.png"))
        assert len(after_pngs) == len(sm_pngs), (
            f"prune_non_favourites deleted subject-masks! before={len(sm_pngs)}, after={len(after_pngs)}"
        )
        assert len(list(perfil_dir.glob("*.json"))) == 0, "Non-favourite perfil should have been pruned"

        # 2f. v3 horizon+corner fusion, bottom-border notch fill, interior polyline maxP >= 0.95 & Edit-Mode WYSIWYG contracts
        hole_check = subprocess.run(
            [
                py,
                "-c",
                (
                    f"import sys, numpy as np; sys.path.insert(0, {json.dumps(str(WALLFX_HELPER.parent))}); "
                    "import wallfx_helper as w; "
                    "m = np.zeros((100, 140), np.uint8); m[40:, :] = 1; m[75:, 60:80] = 0; "
                    "filled = w._fill_small_holes(m, fill_bottom_notches=True); "
                    "assert int(filled[85, 70]) == 1 and int(filled[10, 70]) == 0"
                ),
            ],
            capture_output=True,
            text=True,
            timeout=15,
        )
        assert hole_check.returncode == 0, hole_check.stderr

        mtn_fav = tmp / "mtn-fav.json"
        mtn_fav.write_text(json.dumps({str(mountain): True}), encoding="utf-8")
        rmtn_bake = subprocess.run(
            [py, str(WALLFX_HELPER), "bake", str(mountain), "--force"],
            env=env_mock,
            capture_output=True,
            text=True,
            timeout=30,
        )
        assert rmtn_bake.returncode == 0, rmtn_bake.stderr
        mtn_bake_out = json.loads(rmtn_bake.stdout.strip().splitlines()[-1])
        assert mtn_bake_out.get("ok") is True and len(mtn_bake_out.get("paths", [])) == 2
        lw_p, lh_p, lrgba_p = read_png_rgba(Path(mtn_bake_out["paths"][1]))
        lmax = max(lrgba_p[i] for i in range(0, len(lrgba_p), 4)) / 255.0
        assert lmax >= 0.95, f"Horizon interior polyline maxP dropped below 0.95 ({lmax:.3f})"

        r_mtn_res = subprocess.run(
            [py, str(WALLFX_HELPER), "resolve", str(mountain), "--favourites-file", str(mtn_fav)],
            env=base_env,
            capture_output=True,
            text=True,
            timeout=15,
        )
        assert r_mtn_res.returncode == 0
        mtn_r = json.loads(r_mtn_res.stdout.strip().splitlines()[-1])
        assert re.match(r"^#[0-9a-fA-F]{6}$", str(mtn_r.get("inkHex", ""))), f"Missing inkHex in resolve: {mtn_r}"
        assert re.match(r"^#[0-9a-fA-F]{6}$", str(mtn_r.get("emberHex", ""))), f"Missing emberHex in resolve: {mtn_r}"

        frag_src = (REPO / "modules/common/widgets/wallpaperTransitions/wallfx.frag").read_text(encoding="utf-8")
        assert "step(abs(r00 - rRef), 0.10)" in frag_src, "wallfx.frag missing Voronoi seam discontinuity guard"

        bg_src = (REPO / "modules/background/Background.qml").read_text(encoding="utf-8")
        abw_src = (REPO / "modules/background/widgets/AbstractBackgroundWidget.qml").read_text(encoding="utf-8")
        wmp_src = (REPO / "modules/background/widgets/WidgetManagerPanel.qml").read_text(encoding="utf-8")
        dws_src = (REPO / "modules/background/widgets/DesktopWidgetSettingsBody.qml").read_text(encoding="utf-8")
        assert "(bgRoot.hasBehindSubjectWidget || GlobalStates.widgetEditMode)" in bg_src, "Background missing Edit Mode mask pre-warm"
        assert "GlobalStates.widgetEditMode ? 1.0 : Math.max(0, 1 - bgRoot.blurProgress)" in bg_src, "Background cutout must stay 1.0 WYSIWYG in Edit Mode"
        assert "0.72" not in bg_src, "Background must not dim subjectCutoutLayer to 0.72 in Edit Mode"
        assert "editModeScrim.opacity" in bg_src and "editModeScrim.color" in bg_src, "subjectSourceComposite missing Edit Mode scrim parity"
        assert "!GlobalStates.widgetEditMode" in bg_src, "blurRequestedByWorkspace must gate off during widgetEditMode"
        cutout_block = bg_src.split("id: subjectCutoutLayer", 1)[1].split("id: widgetEditChromeOverlay", 1)[0]
        assert "maskThresholdMin: 0.5" in cutout_block and "maskSpreadAtMin: 1.0" in cutout_block, "subjectCutoutLayer must use smoothstep maskThresholdMin: 0.5 / maskSpreadAtMin: 1.0"
        assert "maskThresholdMin: 0.0" not in cutout_block, "subjectCutoutLayer must NOT use maskThresholdMin: 0.0 (occludes entire sky)"
        assert '"subjectMaskPending"' in bg_src and "property bool subjectMaskPending: false" in abw_src
        assert "Detecting wallpaper subject cutout..." in abw_src and "Detecting wallpaper subject cutout..." in dws_src
        assert "subjectMaskPending: root.subjectMaskPending" in wmp_src
        assert "function _syncFreePositionIfIdle()" in abw_src, "Missing free-position resync helper in AbstractBackgroundWidget"
        assert 'if (v === "zone")' in dws_src and 'isZone ? cur : "center"' in dws_src, "DesktopWidgetSettingsBody must map zone selection fallback to center"
        assert "clearEnableOverrides(widgetKey)" in (REPO / "services/DesktopWidgetLayout.qml").read_text(encoding="utf-8")

        # 2g. v5 pure-AI hero (no blind horizon fusion), cloud-top veto, delicate extension hysteresis & side scrap veto
        v4_venv = Path.home() / ".local/share/alis-framework/alis/wallfx-venv/venv/bin/python"
        if not v4_venv.is_file():
            v4_venv = Path.home() / ".local/share/alis/wallfx-venv/venv/bin/python"
        if v4_venv.is_file():
            v4_probe = r"""
import sys, numpy as np
sys.path.insert(0, """ + json.dumps(str(WALLFX_HELPER.parent)) + r""")
import wallfx_helper as w

h, w_px = 180, 320
edge_map_fn = w._compute_edge_strength

# 1. Pure centered hero on a landscape horizon MUST keep source == "ai" (never glue full lower terrain)
im1 = np.zeros((h, w_px, 3), np.uint8)
im1[:95, :] = (25, 35, 65)      # sky
im1[95:, :] = (55, 75, 45)      # darker green horizon terrain
yy, xx = np.ogrid[:h, :w_px]
hero_mask = (((xx - 160) / 30.0) ** 2 + ((yy - 110) / 44.0) ** 2) <= 1.0
im1[hero_mask] = (230, 120, 70) # elliptical focal hero straddling horizon
prob1 = np.where(hero_mask, 0.96, 0.0).astype(np.float32)
_, _, cov1, _, _, ok1, src1 = w._stage_v5_segment(im1, prob1, edge_map_fn(im1))
assert ok1 and src1 == "ai" and cov1 < 0.25, f"Expected pure AI hero without horizon fusion, got src={src1} cov={cov1:.3f}"

# 2. Bright glowing cloud over dark bottom terrain MUST veto cloud top and find lower treeline
im2 = np.zeros((h, w_px, 3), np.uint8)
im2[:45, :] = (18, 18, 42)      # dark night zenith
im2[45:, :] = (70, 210, 230)    # glowing turquoise cloud deck
ridge2 = 125 + (10 * np.sin(xx / 28.0)).astype(int)
im2[(yy >= ridge2)[..., None].repeat(3, axis=2)] = 0
im2[yy >= ridge2] = (16, 18, 28) # dark foreground treeline silhouette
res2 = w._dp_horizon_candidate(im2, edge_map_fn(im2))
assert res2 is not None, "Expected DP horizon to detect lower dark terrain"
cb2, _, cov2, _ = res2
assert cov2 < 0.45 and int(cb2[80, 160]) == 0 and int(cb2[150, 160]) == 1, (
    f"DP horizon mistook bright cloud deck for foreground! cov={cov2:.3f}, y80={cb2[80,160]}, y150={cb2[150,160]}"
)

# 3. Tiny stubby side-corner scrap yields to strong horizon; tall vertical foreground stays AI
im3 = np.zeros((h, w_px, 3), np.uint8)
im3[:, :] = (200, 140, 95)      # warm sunset sky
ridge3 = 88 + (12 * np.sin(xx / 34.0)).astype(int)
im3[yy >= ridge3] = (32, 36, 44) # dark mountain range
scrap_mask = (((xx - 308) / 14.0) ** 2 + ((yy - 172) / 12.0) ** 2) <= 1.0
im3[scrap_mask] = (240, 220, 160)
prob3 = np.where(scrap_mask, 0.95, 0.0).astype(np.float32)
_, _, cov3, _, _, ok3, src3 = w._stage_v5_segment(im3, prob3, edge_map_fn(im3))
assert ok3 and src3 == "cv_horizon" and cov3 > 0.35, f"Tiny corner scrap should yield to horizon, got src={src3} cov={cov3:.3f}"

im4 = im3.copy()
im4[scrap_mask] = (32, 36, 44)
tower_mask = (((xx - 48) / 22.0) ** 2 + ((yy - 95) / 76.0) ** 2) <= 1.0  # tall structure (bh >= 0.35*h)
im4[tower_mask] = (15, 22, 32)
prob4 = np.where(tower_mask, 0.96, 0.0).astype(np.float32)
_, _, _, _, _, ok4, src4 = w._stage_v5_segment(im4, prob4, edge_map_fn(im4))
assert ok4 and src4 == "ai", f"Tall articulated left structure should remain AI, got src={src4}"

# 4. Delicate extension recovery (attached antler/branch recovered, detached low-prob noise stays zero)
ext_line = (np.abs(xx - 160) <= 2) & (yy >= 44) & (yy <= 95)
detached_speck = (np.abs(xx - 280) <= 2) & (np.abs(yy - 28) <= 2)
prob5 = np.where(hero_mask, 0.92, np.where(ext_line | detached_speck, 0.36, 0.0)).astype(np.float32)
hyst5 = w._hysteresis_from_prob(prob5)
assert hyst5[55, 160] > 0.5, "Connected delicate extension must be recovered by hysteresis"
assert hyst5[28, 280] < 0.2, "Detached dim corner speck must not survive hysteresis"
print("V5_SEG_PROBES_PASS")
"""
            rv4 = subprocess.run([str(v4_venv), "-c", v4_probe], capture_output=True, text=True, timeout=20)
            assert rv4.returncode == 0 and "V5_SEG_PROBES_PASS" in rv4.stdout, f"v5 segmentation probe failed:\n{rv4.stdout}\n{rv4.stderr}"

    print("WALLFX_V3_AND_SUBJECT_MASK_PASS stageA+horizonFusion+notch+maxP+editWysiwyg+lru16+pruneIsolation")


# ---------------------------------------------------------------------------
# 3. Direct JS unit test of PanelFamilyPolicy.migrateWidgetSurfaceOpacity
# ---------------------------------------------------------------------------
def test_surface_opacity_migration_js() -> None:
    policy_path = REPO / "modules" / "common" / "PanelFamilyPolicy.js"
    js_test = f"""
const fs = require('fs');
let code = fs.readFileSync({json.dumps(str(policy_path))}, 'utf8').replace(/^\.pragma\s+library\s*$/m, "");
code = code.replace(/^\\.pragma\\s+library\\s*$/m, '');
const fn = new Function(code + '; return {{ migrateWidgetSurfaceOpacity }};');
const {{ migrateWidgetSurfaceOpacity }} = fn();

function assertEq(actual, expected, msg) {{
    if (actual !== expected) {{
        throw new Error(msg + ': got ' + JSON.stringify(actual) + ', expected ' + JSON.stringify(expected));
    }}
}}

// Case 1: Legacy v1 config (no surfaceSchemaVersion)
const legacy = {{
    background: {{
        widgets: {{
            clock: {{ backgroundOpacity: 0 }},
            weather: {{ backgroundOpacity: 0.16 }},
            notes: {{ backgroundOpacity: 0.10 }},
            mediaControls: {{ backgroundOpacity: 0.22 }},
            battery: {{ backgroundOpacity: 0.30 }},
            uptime: {{ backgroundOpacity: 0.31 }},
            newsTicker: {{ backgroundOpacity: 0.85 }},
            custom: {{
                myCard: {{ backgroundOpacity: 0.15 }},
                myBare: {{ backgroundOpacity: 0 }},
                myOpaque: {{ backgroundOpacity: 0.92 }}
            }},
            outputOverrides: [
                {{
                    output: 'DP-1',
                    widgets: {{
                        uptime: {{ backgroundOpacity: 0.12, x: 42 }},
                        notes: {{ backgroundOpacity: 0 }},
                        'custom.myCard': {{ backgroundOpacity: 0.08 }}
                    }}
                }}
            ]
        }}
    }}
}};
const updates1 = migrateWidgetSurfaceOpacity(legacy);
assertEq(Object.keys(updates1).length, 7, 'legacy migration returns exact 7-key update map including outputOverrides');
assertEq(updates1['background.widgets.surfaceSchemaVersion'], 2, 'schema version set to 2');
assertEq(updates1['background.widgets.clock.backgroundOpacity'], undefined, '0 not remapped');
assertEq(updates1['background.widgets.weather.backgroundOpacity'], 0.76, '0.16 -> 0.76');
assertEq(updates1['background.widgets.notes.backgroundOpacity'], 0.74, '0.10 -> 0.74');
assertEq(updates1['background.widgets.mediaControls.backgroundOpacity'], 0.77, '0.22 -> 0.77');
assertEq(updates1['background.widgets.battery.backgroundOpacity'], 0.79, '0.30 -> 0.79');
assertEq(updates1['background.widgets.uptime.backgroundOpacity'], undefined, '>0.30 preserved');
assertEq(updates1['background.widgets.newsTicker.backgroundOpacity'], undefined, '0.85 preserved');
assertEq(updates1['background.widgets.custom.myCard.backgroundOpacity'], 0.76, 'custom 0.15 -> 0.76');
assertEq(updates1['background.widgets.custom.myBare.backgroundOpacity'], undefined, 'custom 0 stays 0');
assertEq(updates1['background.widgets.custom.myOpaque.backgroundOpacity'], undefined, 'custom 0.92 preserved');
const ovOut = updates1['background.widgets.outputOverrides'];
assertEq(Array.isArray(ovOut) && ovOut.length === 1, true, 'outputOverrides array emitted');
assertEq(ovOut[0].widgets.uptime.backgroundOpacity, 0.75, 'outputOverride uptime 0.12 -> 0.75');
assertEq(ovOut[0].widgets.uptime.x, 42, 'outputOverride unrelated fields preserved');
assertEq(ovOut[0].widgets.notes.backgroundOpacity, 0, 'outputOverride 0 stays 0');
assertEq(ovOut[0].widgets['custom.myCard'].backgroundOpacity, 0.74, 'outputOverride custom 0.08 -> 0.74');

// Case 2: Idempotency on second run (including newly user-chosen low opacity 0.20 in v2)
legacy.background.widgets.surfaceSchemaVersion = 2;
legacy.background.widgets.weather.backgroundOpacity = 0.20;
const updates2 = migrateWidgetSurfaceOpacity(legacy);
assertEq(Object.keys(updates2).length, 0, 'v2 config must return empty updates');

// Case 3: Missing background/widgets object safe no-op
assertEq(Object.keys(migrateWidgetSurfaceOpacity({{}})).length, 0, 'empty root safe');
assertEq(Object.keys(migrateWidgetSurfaceOpacity(null)).length, 0, 'null root safe');
console.log('SURFACE_MIGRATION_JS_PASS');
"""
    res = subprocess.run(["node", "-e", js_test], capture_output=True, text=True, timeout=15)
    assert res.returncode == 0, f"Node surface migration test failed: {res.stderr}\n{res.stdout}"
    assert "SURFACE_MIGRATION_JS_PASS" in res.stdout
    print("SURFACE_MIGRATION_JS_PASS legacy+custom+boundaries+idempotency")


# ---------------------------------------------------------------------------
# 4. Headless Quickshell OpenGL runtime + pixel verification + screenshots
# ---------------------------------------------------------------------------
def _make_colorful_wallpaper(path: Path, w: int = 1200, h: int = 760) -> None:
    rgb = bytearray(w * h * 3)
    for y in range(h):
        ny = y / float(max(1, h - 1))
        for x in range(w):
            nx = x / float(max(1, w - 1))
            # Vibrant twilight horizon + glowing teal/coral accents for blur visibility
            r = int(18 + 90 * math.sin(nx * 3.14) ** 2 * (0.4 + 0.6 * ny) + 70 * math.exp(-((nx - 0.78) ** 2 + (ny - 0.30) ** 2) / 0.045))
            g = int(28 + 110 * (1.0 - ny) * (0.3 + 0.7 * nx) + 85 * math.exp(-((nx - 0.28) ** 2 + (ny - 0.42) ** 2) / 0.06))
            b = int(58 + 125 * (1.0 - 0.5 * ny) + 45 * math.sin(nx * 6.28) * 0.5)
            idx = (y * w + x) * 3
            rgb[idx] = max(0, min(255, r))
            rgb[idx + 1] = max(0, min(255, g))
            rgb[idx + 2] = max(0, min(255, b))
    write_png(path, w, h, bytes(rgb), color_type=2)


def _make_foreground_subject_assets(fg_path: Path, mask_path: Path, w: int = 1200, h: int = 760) -> None:
    """Create a bright coral/gold foreground sculpture on the right-center + matching RGBA cutout mask."""
    fg = bytearray(w * h * 3)
    mask = bytearray(w * h * 4)
    # Foreground silhouette covers x in [310..530], y in [90..560] (deliberately overlaps widget at x=120..480!)
    for y in range(h):
        for x in range(w):
            dx = (x - 430) / 105.0
            dy = (y - 310) / 220.0
            d = math.hypot(dx, dy)
            idx3 = (y * w + x) * 3
            idx4 = (y * w + x) * 4
            if d <= 1.0:
                fg[idx3] = 242
                fg[idx3 + 1] = 174
                fg[idx3 + 2] = 68
                a = 255 if d < 0.94 else int(255 * max(0.0, (1.0 - d) / 0.06))
                mask[idx4] = 255
                mask[idx4 + 1] = 255
                mask[idx4 + 2] = 255
                mask[idx4 + 3] = a
            else:
                fg[idx3] = 18
                fg[idx3 + 1] = 28
                fg[idx3 + 2] = 52
                mask[idx4 : idx4 + 4] = b"\xff\xff\xff\x00"
    write_png(fg_path, w, h, bytes(fg), color_type=2)
    write_png(mask_path, w, h, bytes(mask), color_type=6)


def test_quickshell_runtime_and_visuals() -> None:
    if not shutil.which("qs") or not os.environ.get("WAYLAND_DISPLAY"):
        raise AssertionError("Quickshell or private WAYLAND_DISPLAY unavailable in silent session")

    capture_dir_env = os.environ.get("ALIS_WIDGET_VERIFY_CAPTURE_DIR", "").strip()
    with tempfile.TemporaryDirectory(prefix="alis-widgets-overhaul-qs-") as td:
        root = Path(td)
        capture_dir = Path(capture_dir_env) if capture_dir_env else (root / "captures")
        capture_dir.mkdir(parents=True, exist_ok=True)

        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (root / name).symlink_to(REPO / name)

        wp_path = root / "wallpaper.png"
        fg_path = root / "subject-fg.png"
        fg_mask_path = root / "subject-mask.png"
        _make_colorful_wallpaper(wp_path)
        _make_foreground_subject_assets(fg_path, fg_mask_path)

        # Seed a legacy v1 config (NO surfaceSchemaVersion) to prove real Config.qml migration on load!
        cfg_dir = root / "config" / "illogical-impulse"
        cfg_dir.mkdir(parents=True)
        cfg = json.loads((REPO / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["appearance"]["globalStyle"] = "material"
        cfg.setdefault("performance", {})["blurBackend"] = "auto"
        cfg["background"]["effects"]["enableBlur"] = True
        cfg["background"]["wallpaperPath"] = str(wp_path)
        cfg["background"]["widgets"].pop("surfaceSchemaVersion", None)
        cfg["background"]["widgets"]["clock"]["backgroundOpacity"] = 0
        cfg["background"]["widgets"]["weather"]["backgroundOpacity"] = 0.16
        cfg["background"]["widgets"]["weather"]["useBlur"] = True
        cfg["background"]["widgets"]["weather"]["style"] = "detail"
        cfg["background"]["widgets"]["weather"]["x"] = 470
        cfg["background"]["widgets"]["weather"]["y"] = 70
        cfg["background"]["widgets"]["notes"]["backgroundOpacity"] = 0.10
        cfg["background"]["widgets"]["uptime"]["backgroundOpacity"] = 0.16
        cfg["background"]["widgets"]["uptime"]["useBlur"] = True
        cfg["background"]["widgets"]["uptime"]["x"] = 60
        cfg["background"]["widgets"]["uptime"]["y"] = 300
        cfg["background"]["widgets"]["github"]["username"] = ""
        cfg["background"]["widgets"]["github"]["range"] = "6m"
        cfg["background"]["widgets"]["github"]["showStats"] = True
        cfg["background"]["widgets"]["github"]["useBlur"] = True
        cfg["background"]["widgets"]["github"]["backgroundOpacity"] = 0.78
        cfg["background"]["widgets"]["github"]["behindSubject"] = True
        cfg["background"]["widgets"]["github"]["widgetOpacity"] = 20
        cfg["background"]["widgets"]["github"]["dim"] = 70
        cfg["background"]["widgets"]["github"]["x"] = 60
        cfg["background"]["widgets"]["github"]["y"] = 70
        cfg["background"]["widgets"]["custom"] = {
            "legacyDemo": {"enable": False, "backgroundOpacity": 0.15}
        }
        cfg["dashboard"]["github"]["username"] = ""
        (cfg_dir / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        qml = r'''
import QtQuick
import QtQuick.Effects
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.background.widgets
import qs.modules.background.widgets.github
import qs.modules.background.widgets.uptime
import qs.modules.background.widgets.weather
import qs.modules.dashboard

ShellRoot {
    id: testRoot
    property bool failed: false
    property int phase: 0

    function check(cond, msg): bool {
        if (cond) return true
        console.error("OVERHAUL_FAIL:", msg)
        testRoot.failed = true
        Qt.quit()
        return false
    }

    function findByObjectName(item, targetName) {
        if (!item) return null
        if (item.objectName === targetName) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const found = findByObjectName(kids[i], targetName)
            if (found) return found
        }
        return null
    }

    function buildMockDays(todayCount) {
        const out = []
        const now = new Date()
        for (let i = 364; i >= 0; --i) {
            const d = new Date(now.getTime() - i * 86400000)
            const y = d.getFullYear()
            const m = String(d.getMonth() + 1).padStart(2, "0")
            const day = String(d.getDate()).padStart(2, "0")
            let cnt = 0
            if (i === 0) cnt = todayCount
            else if (i <= 5) cnt = (i % 3) + 2
            else if (i === 6 || i === 19 || i === 32) cnt = 0
            else if (i >= 20 && i <= 31) cnt = 4 + (i % 5)
            else if (i % 4 === 0) cnt = (i % 7) + 1
            const level = cnt === 0 ? 0 : cnt <= 2 ? 1 : cnt <= 4 ? 2 : cnt <= 6 ? 3 : 4
            out.push({ date: `${y}-${m}-${day}`, count: cnt, level: level })
        }
        return out
    }

    function capture(item, fileName, nextFn) {
        const ok = item.grabToImage(res => {
            if (!testRoot.check(res.saveToFile(CAPTURE_DIR + "/" + fileName), "save " + fileName))
                return
            nextFn()
        })
        testRoot.check(ok, "grabToImage accepted for " + fileName)
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1200
        implicitHeight: 760
        color: "#091016"

        // ─── Scene 1: Modernized Widgets Showcase ─────────────────────
        Item {
            id: showcaseScene
            anchors.fill: parent
            visible: true

            Image {
                id: showcaseWp
                anchors.fill: parent
                source: "file://" + WP_PATH
                fillMode: Image.PreserveAspectCrop
                cache: false
            }

            // Explicit WidgetSurface contract probe
            WidgetSurface {
                id: probeSurface
                x: 24; y: 24; width: 220; height: 90
                screenX: x; screenY: y; screenWidth: win.width; screenHeight: win.height
                wallpaperSourceItem: showcaseWp
                wallpaperSourceReady: showcaseWp.status === Image.Ready
                powerActive: true
                surfaceOpacity: 0.45
                surfaceUseBlur: true
                surfaceBorderWidth: 1
                surfaceBorderOpacity: 0.24
                visible: false
            }

            GithubWidget {
                id: showcaseGithub
                widgetIndex: 18
                outputName: "TEST"
                screenWidth: win.width; screenHeight: win.height
                scaledScreenWidth: win.width; scaledScreenHeight: win.height
                wallpaperSourceItem: showcaseWp
                wallpaperSourceReady: showcaseWp.status === Image.Ready
                x: 60; y: 80
            }

            UptimeWidget {
                id: showcaseUptime
                widgetIndex: 10
                outputName: "TEST"
                screenWidth: win.width; screenHeight: win.height
                scaledScreenWidth: win.width; scaledScreenHeight: win.height
                wallpaperSourceItem: showcaseWp
                wallpaperSourceReady: showcaseWp.status === Image.Ready
                x: 60; y: 310
            }

            WeatherWidget {
                id: showcaseWeather
                widgetIndex: 0
                outputName: "TEST"
                screenWidth: win.width; screenHeight: win.height
                scaledScreenWidth: win.width; scaledScreenHeight: win.height
                wallpaperSourceItem: showcaseWp
                wallpaperSourceReady: showcaseWp.status === Image.Ready
                x: 470; y: 80
            }

            DashGithub {
                id: dashGithubCard
                x: 470; y: 370
                width: 440; height: 210
            }
        }

        // ─── Scene 2: Edit Chrome Decoupling + behindSubject Depth ────
        Item {
            id: depthScene
            anchors.fill: parent
            visible: false

            Image {
                id: depthWp
                anchors.fill: parent
                source: "file://" + WP_PATH
                fillMode: Image.PreserveAspectCrop
                z: 0
            }

            // Behind-subject low-opacity dimmed widget (z <= 490 even when selected!)
            GithubWidget {
                id: behindGithub
                widgetIndex: 18
                outputName: "DEPTH"
                screenWidth: win.width; screenHeight: win.height
                scaledScreenWidth: win.width; scaledScreenHeight: win.height
                editChromeOverlay: depthEditChromeOverlay
                wallpaperSourceItem: depthWp
                wallpaperSourceReady: depthWp.status === Image.Ready
                subjectMaskAvailable: true
                subjectMaskUnsupportedMedia: false
                windowFadeOpacity: 0.4
                z: desktopStackZ
                x: 140; y: 180
            }

            // Normal foreground widget (z >= 1000, in front of subject!)
            UptimeWidget {
                id: frontUptime
                widgetIndex: 10
                outputName: "DEPTH"
                screenWidth: win.width; screenHeight: win.height
                scaledScreenWidth: win.width; scaledScreenHeight: win.height
                editChromeOverlay: depthEditChromeOverlay
                wallpaperSourceItem: depthWp
                wallpaperSourceReady: depthWp.status === Image.Ready
                windowFadeOpacity: 1.0
                z: desktopStackZ
                x: 460; y: 420
            }

            // Subject Cutout Layer at z: 500 (occludes behindGithub, stays behind frontUptime & editChromeOverlay!)
            Item {
                id: depthSubjectLayer
                anchors.fill: parent
                z: 500
                enabled: false

                Image {
                    id: fgSrc
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    source: "file://" + FG_PATH
                    fillMode: Image.PreserveAspectCrop
                }
                Image {
                    id: fgMask
                    anchors.fill: parent
                    visible: false
                    layer.enabled: true
                    source: "file://" + FG_MASK_PATH
                    fillMode: Image.PreserveAspectCrop
                }
                MultiEffect {
                    anchors.fill: parent
                    source: fgSrc
                    maskEnabled: true
                    maskSource: fgMask
                    maskThresholdMin: 0.5
                    maskSpreadAtMin: 1.0
                }
            }

            // Decoupled Edit Chrome Overlay at z: 10000, opacity: 1
            Item {
                id: depthEditChromeOverlay
                objectName: "widgetEditChromeOverlay"
                anchors.fill: parent
                z: 10000
                opacity: 1
            }
        }

        // ─── Scene 3: Edit Widgets Toolbar Grid & Style Tab ───────────
        Item {
            id: toolbarScene
            anchors.fill: parent
            visible: false

            QtObject {
                id: tbContext
                property string screenName: "TB"
                function _widgetEnabled(key, fallback) {
                    return DesktopWidgetLayout.enabled(tbContext.screenName, key, fallback)
                }
            }
            QtObject { id: tbManager; property bool shown: false }

            Item {
                id: tbBounds
                anchors.fill: parent
                property var abyssHost: null
                property real safeLeft: 16
                property real safeTop: 16
                property real safeRight: parent.width - 16
                property real safeBottom: parent.height - 16
                property real safeWidth: safeRight - safeLeft

                DesktopWidgetEditToolbar {
                    id: editDock
                    windowContext: tbContext
                    safeBounds: tbBounds
                    manager: tbManager
                    fallbackParent: tbBounds
                }
            }
        }

        // ─── Scene 4: GithubWidget Min / Default / Max Boundary Sizes ─
        Item {
            id: sizesScene
            anchors.fill: parent
            visible: false

            Image {
                id: sizesWp
                anchors.fill: parent
                source: "file://" + WP_PATH
                fillMode: Image.PreserveAspectCrop
            }

            Item {
                x: 40; y: 50; width: 280; height: 170
                GithubWidget {
                    id: ghMin
                    widgetIndex: 51
                    outputName: "SZ_MIN"
                    screenWidth: win.width; screenHeight: win.height
                    scaledScreenWidth: win.width; scaledScreenHeight: win.height
                    wallpaperSourceItem: sizesWp
                    wallpaperSourceReady: sizesWp.status === Image.Ready
                }
            }
            Item {
                x: 350; y: 50; width: 380; height: 210
                GithubWidget {
                    id: ghDef
                    widgetIndex: 52
                    outputName: "SZ_DEF"
                    screenWidth: win.width; screenHeight: win.height
                    scaledScreenWidth: win.width; scaledScreenHeight: win.height
                    wallpaperSourceItem: sizesWp
                    wallpaperSourceReady: sizesWp.status === Image.Ready
                }
            }
            Item {
                x: 40; y: 290; width: 740; height: 340
                GithubWidget {
                    id: ghMax
                    widgetIndex: 53
                    outputName: "SZ_MAX"
                    screenWidth: win.width; screenHeight: win.height
                    scaledScreenWidth: win.width; scaledScreenHeight: win.height
                    wallpaperSourceItem: sizesWp
                    wallpaperSourceReady: sizesWp.status === Image.Ready
                }
            }
        }
    }

    Timer {
        id: runner
        interval: 450
        repeat: false
        running: true
        onTriggered: testRoot.runStep()
    }

    function runStep() {
        try {
            _runStepBody()
        } catch (err) {
            console.error("OVERHAUL_FAIL: exception", err, err?.stack ?? "")
            testRoot.failed = true
            Qt.quit()
        }
    }

    function _runStepBody() {
        if (testRoot.failed) return

        if (phase === 0) {
            // Wait until Config ready and images loaded
            if (!Config.ready || showcaseWp.status !== Image.Ready || fgMask.status !== Image.Ready) {
                runner.interval = 200
                runner.restart()
                return
            }

            // 1. Verify Config v1 -> v2 migration on live startup load!
            testRoot.check(Config.options.background.widgets.surfaceSchemaVersion === 2,
                "surfaceSchemaVersion expected 2, got " + Config.options.background.widgets.surfaceSchemaVersion)
            testRoot.check(Math.abs(Config.options.background.widgets.weather.backgroundOpacity - 0.76) < 0.001,
                "weather migrated opacity expected 0.76, got " + Config.options.background.widgets.weather.backgroundOpacity)
            testRoot.check(Math.abs(Config.options.background.widgets.notes.backgroundOpacity - 0.74) < 0.001,
                "notes migrated opacity expected 0.74, got " + Config.options.background.widgets.notes.backgroundOpacity)
            testRoot.check(Config.options.background.widgets.clock.backgroundOpacity === 0,
                "clock opacity 0 must stay 0")
            const customOp = Number(Config.getNestedValue("background.widgets.custom.legacyDemo.backgroundOpacity", -1))
            testRoot.check(Math.abs(customOp - 0.76) < 0.001,
                "custom widget migrated opacity expected 0.76, got " + customOp)

            // 2. Verify Appearance.blurBackendFor("widgets") in "auto" mode
            testRoot.check(Appearance.blurBackendFor("widgets", Appearance.blurTopology.unsupported) === "wallpaper",
                "widgets blur backend in auto mode must be 'wallpaper'")

            // 3. Verify WidgetSurface linear _plateAlpha, _glass, liveWallpaperCrop, borderOverlay
            probeSurface.visible = true
            testRoot.check(Math.abs(probeSurface._plateAlpha - 0.45) < 0.001,
                "panel _plateAlpha expected 0.45, got " + probeSurface._plateAlpha)
            testRoot.check(probeSurface._glass === true, "probeSurface._glass should be true in auto mode")
            testRoot.check(probeSurface._useLiveWallpaperCapture === true, "probeSurface should use live wallpaper capture")
            const borderRect = probeSurface.children.find(c => c && c.z === 5 && c.border && c.border.width > 0)
            testRoot.check(borderRect !== undefined && borderRect.visible === true, "z: 5 borderOverlay should be visible")
            Config.setNestedValue("background.widgets.style", "island")
            testRoot.check(probeSurface._island === true, "probeSurface should switch to island mode")
            testRoot.check(Math.abs(probeSurface._plateAlpha - 0.45) < 0.001,
                "island _plateAlpha must also be linear 0.45, got " + probeSurface._plateAlpha)
            testRoot.check(borderRect.visible === true, "borderOverlay must stay visible in island mode")
            probeSurface.surfaceOpacity = 0
            testRoot.check(probeSurface._plateAlpha === 0, "0 opacity -> 0 _plateAlpha")
            probeSurface.surfaceOpacity = 0.85
            testRoot.check(Math.abs(probeSurface._plateAlpha - 0.85) < 0.001, "0.85 opacity -> 0.85 _plateAlpha")
            Config.setNestedValue("background.widgets.style", "panel")
            probeSurface.visible = false

            // 4. Populate shared GithubContributions service BEFORE assigning username (avoids live network race)
            const daysZeroToday = buildMockDays(0)
            GithubContributions._applyContributions("Alis_Mock_User", daysZeroToday, Date.now(), true)
            const s0 = GithubContributions.summaryFor("alis_mock_user")
            testRoot.check(s0.todayCount === 0, "todayCount expected 0")
            testRoot.check(s0.currentStreak === 5, "currentStreak with today=0, yesterday..5d active expected 5, got " + s0.currentStreak)
            testRoot.check(s0.longestStreak === 12, "longestStreak expected 12, got " + s0.longestStreak)
            testRoot.check(s0.total1y > s0.total6m && s0.total6m >= s0.total3m, "range totals monotonic")

            // Case-insensitive and @-prefixed lookups MUST share the exact same entry
            const sAt = GithubContributions.summaryFor("@ALIS_MOCK_USER")
            testRoot.check(sAt.hasData === true && sAt.total1y === s0.total1y,
                "case-insensitive/@-prefixed lookup must share cache")

            // Stale multi-day offline cache must report todayCount=0 and currentStreak=0
            GithubContributions._applyContributions("stale_offline_user", [
                { date: "2025-01-01", count: 4, level: 2 },
                { date: "2025-01-02", count: 7, level: 3 }
            ], Date.now(), false)
            const sStale = GithubContributions.summaryFor("stale_offline_user")
            testRoot.check(sStale.todayCount === 0 && sStale.currentStreak === 0 && sStale.longestStreak === 2,
                "stale offline cache must zero todayCount/currentStreak while keeping longestStreak: " + JSON.stringify(sStale))

            const daysActiveToday = buildMockDays(6)
            GithubContributions._applyContributions("alis_mock_user", daysActiveToday, Date.now(), true)
            const s1 = GithubContributions.summaryFor("alis_mock_user")
            testRoot.check(s1.todayCount === 6, "todayCount expected 6")
            testRoot.check(s1.currentStreak === 6, "currentStreak expected 6, got " + s1.currentStreak)
            testRoot.check(GlobalStates.githubContributionCache["alis_mock_user"] !== undefined,
                "GlobalStates.githubContributionCache synced")
            testRoot.check(GithubContributions.summaryFor("").total1y === 0,
                "empty username summary returns zeroed defaults safely")
            testRoot.check(GithubContributions.daysFor("alis_mock_user").length === 365, "365 days stored")

            // Now bind both Dashboard and Desktop Widget to the shared user (with different casing / @ prefix)
            // Must hit fresh TTL cache with 0 network requests!
            Config.setNestedValue("dashboard.github.username", "Alis_Mock_User")
            Config.setNestedValue("background.widgets.github.username", "@alis_mock_user")
            testRoot.check(Object.keys(GithubContributions._inFlight ?? {}).length === 0,
                "Fresh cache hit should not spawn duplicate network fetches")

            // Position showcaseGithub cleanly on showcase scene (with normal opacity for showcase screenshot)
            Config.setNestedValue("background.widgets.github.widgetOpacity", 100)
            Config.setNestedValue("background.widgets.github.dim", 0)
            Config.setNestedValue("background.widgets.github.behindSubject", false)
            DesktopWidgetLayout.setValue("TEST", "github", "x", 60)
            DesktopWidgetLayout.setValue("TEST", "github", "y", 70)
            DesktopWidgetLayout.setValue("TEST", "uptime", "x", 60)
            DesktopWidgetLayout.setValue("TEST", "uptime", "y", 300)
            DesktopWidgetLayout.setValue("TEST", "weather", "x", 470)
            DesktopWidgetLayout.setValue("TEST", "weather", "y", 70)

            phase = 1
            runner.interval = 350
            runner.restart()
            return
        }

        if (phase === 1) {
            // Verify BOTH DashGithub and GithubWidget share the exact same populated data immediately
            testRoot.check(dashGithubCard.hasData === true,
                "DashGithub must sync shared cached data immediately when username becomes set")
            testRoot.check(dashGithubCard.total === showcaseGithub.rangeTotal && dashGithubCard.total > 0,
                "DashGithub and GithubWidget 6M totals must match: " + dashGithubCard.total + " vs " + showcaseGithub.rangeTotal)
            // Capture Scene 1: modernized widgets showcase + DashGithub shared view
            capture(showcaseScene, "01-widgets-showcase.png", () => {
                // Prepare Scene 2: Edit-chrome decoupling + behindSubject depth stacking
                showcaseScene.visible = false
                depthScene.visible = true
                Config.setNestedValue("background.widgets.github.widgetOpacity", 20)
                Config.setNestedValue("background.widgets.github.dim", 70)
                Config.setNestedValue("background.widgets.github.behindSubject", true)
                DesktopWidgetLayout.setValue("DEPTH", "github", "x", 140)
                DesktopWidgetLayout.setValue("DEPTH", "github", "y", 180)
                DesktopWidgetLayout.setValue("DEPTH", "uptime", "x", 460)
                DesktopWidgetLayout.setValue("DEPTH", "uptime", "y", 420)
                GlobalStates.setWidgetEditMode(true)
                GlobalStates.selectDesktopWidget(behindGithub.editInstanceKey)
                phase = 2
                runner.interval = 450
                runner.restart()
            })
            return
        }

        if (phase === 2) {
            // Assert edit-chrome decoupling & behindSubject z-stacking!
            testRoot.check(behindGithub.behindSubject === true, "behindGithub.behindSubject must be true")
            testRoot.check(behindGithub.editSelected === true, "behindGithub must be editSelected")
            testRoot.check(behindGithub.desktopStackZ <= 490 && behindGithub.desktopStackZ >= 10,
                "behindSubject widget z must stay in [10..490] even when selected, got " + behindGithub.desktopStackZ)
            testRoot.check(frontUptime.desktopStackZ >= 1000,
                "normal widget z must be >= 1000, got " + frontUptime.desktopStackZ)
            testRoot.check(behindGithub.opacity === 1,
                "root widget opacity must remain 1, got " + behindGithub.opacity)
            testRoot.check(behindGithub.contentLayer.opacity < 0.10,
                "contentLayer opacity must reflect widgetOpacity*dim*windowFade (<0.10), got " + behindGithub.contentLayer.opacity)

            let chrome = null
            for (let i = 0; i < depthEditChromeOverlay.children.length; ++i) {
                const ch = depthEditChromeOverlay.children[i]
                if (ch && ch.objectName === "widgetEditChromeContainer" && ch.ownerKey === behindGithub.editInstanceKey) {
                    chrome = ch
                    break
                }
            }
            testRoot.check(chrome !== null, "editChromeContainer for behindGithub must be reparented inside depthEditChromeOverlay")
            testRoot.check(chrome.opacity === 1, "editChromeContainer.opacity must be 1")
            testRoot.check(chrome.visible === true, "editChromeContainer must be visible")
            const outline = findByObjectName(chrome, "widgetSelectionOutline")
            const toolbar = findByObjectName(chrome, "widgetEditToolbar")
            const behindBtn = findByObjectName(chrome, "widgetEditBehindSubjectButton")
            testRoot.check(outline !== null && outline.visible, "selectionOutline must be visible in editChromeOverlay")
            testRoot.check(toolbar !== null && toolbar.opacity > 0.9, "editToolbar must be opaque in editChromeOverlay")
            testRoot.check(behindBtn !== null && behindBtn.toggled === true, "behindSubject button must be toggled")
            console.info("DEPTH_WIDGET_RECT", Math.round(behindGithub.x), Math.round(behindGithub.y), Math.round(behindGithub.width), Math.round(behindGithub.height))

            capture(depthScene, "03-edit-chrome-decoupled-and-behind-subject.png", () => {
                // Prepare Scene 3: DesktopWidgetEditToolbar Grid & Style tab (no 'IS DS' bug!)
                depthScene.visible = false
                toolbarScene.visible = true
                editDock.activeTab = "grid"
                phase = 3
                runner.interval = 450
                runner.restart()
            })
            return
        }

        if (phase === 3) {
            capture(toolbarScene, "02-edit-toolbar-style-tab.png", () => {
                // Prepare Scene 4: GithubWidget min / default / max boundary sizes
                GlobalStates.setWidgetEditMode(false)
                toolbarScene.visible = false
                sizesScene.visible = true
                Config.setNestedValue("background.widgets.github.widgetOpacity", 100)
                Config.setNestedValue("background.widgets.github.dim", 0)
                Config.setNestedValue("background.widgets.github.behindSubject", false)
                DesktopWidgetLayout.setValue("SZ_MIN", "github", "contentWidth", 260)
                DesktopWidgetLayout.setValue("SZ_MIN", "github", "contentHeight", 150)
                DesktopWidgetLayout.setValue("SZ_DEF", "github", "contentWidth", 360)
                DesktopWidgetLayout.setValue("SZ_DEF", "github", "contentHeight", 196)
                DesktopWidgetLayout.setValue("SZ_MAX", "github", "contentWidth", 720)
                DesktopWidgetLayout.setValue("SZ_MAX", "github", "contentHeight", 320)
                DesktopWidgetLayout.setValue("SZ_MAX", "github", "range", "1y")
                DesktopWidgetLayout.setValue("SZ_MIN", "github", "x", 0)
                DesktopWidgetLayout.setValue("SZ_MIN", "github", "y", 0)
                DesktopWidgetLayout.setValue("SZ_DEF", "github", "x", 0)
                DesktopWidgetLayout.setValue("SZ_DEF", "github", "y", 0)
                DesktopWidgetLayout.setValue("SZ_MAX", "github", "x", 0)
                DesktopWidgetLayout.setValue("SZ_MAX", "github", "y", 0)
                phase = 4
                runner.interval = 400
                runner.restart()
            })
            return
        }

        if (phase === 4) {
            testRoot.check(ghMin.width >= 250 && ghMin.width <= 270 && ghMin.height >= 145 && ghMin.height <= 160,
                "ghMin size mismatch: " + ghMin.width + "x" + ghMin.height)
            testRoot.check(ghDef.width >= 350 && ghDef.width <= 370 && ghDef.height >= 190 && ghDef.height <= 205,
                "ghDef size mismatch: " + ghDef.width + "x" + ghDef.height)
            testRoot.check(ghMax.width >= 700 && ghMax.width <= 730 && ghMax.height >= 310 && ghMax.height <= 330,
                "ghMax size mismatch: " + ghMax.width + "x" + ghMax.height)

            capture(sizesScene, "04-github-widget-sizes.png", () => {
                console.info("OVERHAUL_QS_PASS")
                Qt.quit()
            })
            return
        }
    }
}
'''
        qml = (
            qml.replace("CAPTURE_DIR", json.dumps(str(capture_dir)))
            .replace("WP_PATH", json.dumps(str(wp_path)))
            .replace("FG_PATH", json.dumps(str(fg_path)))
            .replace("FG_MASK_PATH", json.dumps(str(fg_mask_path)))
        )
        (root / "shell.qml").write_text(qml, encoding="utf-8")

        env = os.environ.copy()
        env["XDG_CONFIG_HOME"] = str(root / "config")
        env["XDG_CACHE_HOME"] = str(root / "cache")
        env["XDG_STATE_HOME"] = str(root / "state")
        env["QSG_RHI_BACKEND"] = "opengl"
        env["QT_QUICK_CONTROLS_STYLE"] = "Basic"
        env["QT_QPA_PLATFORMTHEME"] = "generic"
        env.pop("QT_QUICK_BACKEND", None)

        try:
            res = subprocess.run(
                ["qs", "-p", str(root)],
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
        except subprocess.TimeoutExpired as exc:
            out_s = (exc.stdout or b"").decode("utf-8", "replace") if isinstance(exc.stdout, bytes) else (exc.stdout or "")
            err_s = (exc.stderr or b"").decode("utf-8", "replace") if isinstance(exc.stderr, bytes) else (exc.stderr or "")
            print("=== TIMEOUT STDOUT ===\n" + out_s + "\n=== TIMEOUT STDERR ===\n" + err_s)
            raise
        combined = res.stdout + "\n" + res.stderr
        bad_markers = [
            "OVERHAUL_FAIL:",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "Component is not ready",
            "Detected anchors on an item that is managed by a layout",
        ]
        found_bad = [m for m in bad_markers if m in combined]
        if res.returncode != 0 or "OVERHAUL_QS_PASS" not in combined or found_bad:
            print(combined)
            raise AssertionError(f"Quickshell overhaul runtime failed (rc={res.returncode}, markers={found_bad})")

        # Verify disk cache file was persisted by GithubContributions singleton
        gh_cache = root / "cache" / "alis-framework" / "alis" / "github-contributions.json"
        assert gh_cache.is_file(), f"GithubContributions disk cache missing at {gh_cache}"
        gh_cache_json = json.loads(gh_cache.read_text(encoding="utf-8"))
        assert int(gh_cache_json.get("v", 0)) == 1
        assert "alis_mock_user" in gh_cache_json.get("users", {})
        assert len(gh_cache_json["users"]["alis_mock_user"]["days"]) == 365

        # Pixel verification on Scene 3 (03-edit-chrome-decoupled-and-behind-subject.png):
        m_rect = re.search(r"DEPTH_WIDGET_RECT\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", combined)
        assert m_rect is not None, "Missing DEPTH_WIDGET_RECT diagnostic"
        wx, wy, ww, wh = map(int, m_rect.groups())

        # Verify foreground gold subject (242, 174, 68) occludes the right side of behindGithub
        depth_img = capture_dir / "03-edit-chrome-decoupled-and-behind-subject.png"
        dw, dh, drgba = read_png_rgba(depth_img)
        assert (dw, dh) == (1200, 760)
        # Overlap sample point inside both behindGithub [wx..wx+ww, wy..wy+wh] and subject oval (center 430,310 rx=105 ry=220)
        sx = min(wx + ww - 20, 420)
        sy = max(wy + 30, 180)
        ov_off = (sy * dw + sx) * 4
        ov_r, ov_g, ov_b = drgba[ov_off], drgba[ov_off + 1], drgba[ov_off + 2]
        assert ov_r > 190 and ov_g > 130 and ov_b < 110, (
            f"Subject cutout failed to occlude behindSubject widget at ({sx},{sy}): rgb=({ov_r},{ov_g},{ov_b})"
        )

        # Verify pure sky (40,40) is NOT occluded by the subject cutout gold fill
        sky_off = (40 * dw + 40) * 4
        sky_r, sky_g, sky_b = drgba[sky_off], drgba[sky_off + 1], drgba[sky_off + 2]
        assert not (sky_r > 180 and sky_g > 120 and sky_b < 110), (
            f"Subject cutout leaked opaque gold onto sky at (40,40): rgb=({sky_r},{sky_g},{sky_b})"
        )

        # Verify exposed left side of behindGithub (wx+24, wy+30) outside the subject oval is NOT occluded by gold
        ex_x, ex_y = wx + 24, wy + 30
        ex_off = (ex_y * dw + ex_x) * 4
        exp_r, exp_g, exp_b = drgba[ex_off], drgba[ex_off + 1], drgba[ex_off + 2]
        assert not (exp_r > 190 and exp_g > 130 and exp_b < 110), (
            f"Subject cutout occluded exposed left side of behindSubject widget at ({ex_x},{ex_y}): rgb=({exp_r},{exp_g},{exp_b})"
        )

        # Verify selection outline / resize handle at top-left corner of behindGithub (wx, wy) is crisp & opaque
        bg_x = max(4, wx - 40)
        bg_y = max(4, wy - 30)
        bg_off = (bg_y * dw + bg_x) * 4
        bg_r, bg_g, bg_b = drgba[bg_off], drgba[bg_off + 1], drgba[bg_off + 2]
        bg_lum = 0.299 * bg_r + 0.587 * bg_g + 0.114 * bg_b
        max_handle_diff = 0.0
        max_rgb_diff = 0.0
        for yy in range(max(0, wy - 10), min(dh, wy + 10)):
            for xx in range(max(0, wx - 10), min(dw, wx + 10)):
                o = (yy * dw + xx) * 4
                r, g, b = drgba[o], drgba[o + 1], drgba[o + 2]
                lum = 0.299 * r + 0.587 * g + 0.114 * b
                max_handle_diff = max(max_handle_diff, abs(lum - bg_lum))
                max_rgb_diff = max(max_rgb_diff, math.sqrt((r - bg_r) ** 2 + (g - bg_g) ** 2 + (b - bg_b) ** 2))
        assert max_handle_diff > 25.0 and max_rgb_diff > 50.0, (
            f"Edit chrome handle at ({wx},{wy}) looks faded/dimmed (max_lum_diff={max_handle_diff:.1f}, max_rgb_diff={max_rgb_diff:.1f})"
        )

    print("QUICKSHELL_RUNTIME_AND_VISUALS_PASS migration+blur+github+editChromeDecoupled+behindSubject+toolbar")


def main() -> None:
    test_material_symbols_ligatures()
    test_wallfx_v2_and_subject_mask()
    test_surface_opacity_migration_js()
    test_quickshell_runtime_and_visuals()
    print("DESKTOP_WIDGETS_OVERHAUL_ALL_PASS")


if __name__ == "__main__":
    main()
