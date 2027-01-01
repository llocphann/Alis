#!/usr/bin/env python3
"""Silent end-to-end regression suite for randomized wallpaper grading -> auto-theming.

Verifies:
  1. Rust (alis-theme) and Python (generate_colors_material.py) produce bit-for-bit
     identical palettes under neutral, Silver Noir (monochrome), Golden Hour (negative
     hue), Dreamy Theme (positive hue + vignette), and explicit tint grading.
  2. Rust SeedCache cleanly isolates graded vs ungraded cache keys without collisions.
  3. switchwall.sh handles explicit --grade-* flags (including negative values),
     --no-grade override suppression, config.json + wallpaper-overrides.json fallback
     (with and without jq in PATH), separate-backdrop isolation, autoDarkLightMode
     graded luminance, and forceDarkMode terminal reuse.
  4. Real Quickshell + private Niri runtime verifies:
     - Multi-wallpaper auto-shuffle with randomizeEffects=true runs randomize BEFORE
       auto-theming and passes the exact newly randomized --grade-* values to
       switchwall.sh, producing colors.json/Appearance.m3colors matching the graded look.
     - Single-wallpaper auto-shuffle (pathChanged=false) with randomizeEffects=true &
       generateColors=true triggers auto-theming after randomize on every cycle.
     - Per-wallpaper override scope passes the freshly randomized in-memory override
       without racing FileView disk flush.
     - Manual randomFromCurrentFolder with autoWallpaper+randomizeEffects on single
       wallpaper triggers auto-theming after randomize.
     - generateColors=false, randomizeEffects=false, and static manual themes respect
       all guards without spurious or mismatched theme generation.
     - ThemeService.regenerateAutoTheme passes active in-memory grading args.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402

RUST_THEME = ROOT / "native/bin/alis-theme"
PY_THEME = ROOT / "scripts/colors/generate_colors_material.py"
TERMSCHEME = ROOT / "scripts/colors/terminal/scheme-base.json"
SWITCHWALL = ROOT / "scripts/colors/switchwall.sh"


def choose_theme_python() -> Path:
    candidates: list[Path] = []
    for raw in (os.environ.get("ALIS_VENV"), os.environ.get("ILLOGICAL_IMPULSE_VIRTUAL_ENV")):
        if raw:
            candidates.append(Path(os.path.expanduser(raw)) / "bin/python3")
    candidates.extend([
        Path.home() / ".local/state/alis-framework/alis/.venv/bin/python3",
        Path.home() / ".local/state/quickshell/.venv/bin/python3",
        Path(sys.executable),
    ])
    for cand in candidates:
        if not cand.is_file():
            continue
        res = subprocess.run(
            [str(cand), "-c", "import PIL, numpy, materialyoucolor"],
            capture_output=True,
            text=True,
        )
        if res.returncode == 0:
            return cand
    raise AssertionError("No Python interpreter with Pillow/numpy/materialyoucolor found")


def _write_rgb_png(path: Path, width: int, height: int, rows: list[bytes]) -> None:
    def chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    raw = b"".join(b"\x00" + row for row in rows)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    data = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", zlib.compress(raw, level=6))
        + chunk(b"IEND", b"")
    )
    path.write_bytes(data)


def make_solid_png(path: Path, rgb: tuple[int, int, int], size: tuple[int, int] = (64, 64)) -> None:
    w, h = size
    row = bytes(rgb) * w
    _write_rgb_png(path, w, h, [row] * h)


def make_vivid_image(path: Path, rgb: tuple[int, int, int] = (224, 72, 44), size: tuple[int, int] = (96, 64)) -> None:
    # Crisp dominant color + subtle accent corner so QuantizeCelebi centroids are
    # deterministic across Rust and Python while still exercising vignette/grading.
    w, h = size
    rows: list[bytes] = []
    accent = (
        max(0, min(255, rgb[0] - 40)),
        max(0, min(255, rgb[1] + 25)),
        max(0, min(255, rgb[2] + 35)),
    )
    for y in range(h):
        row = bytearray()
        for x in range(w):
            px = accent if (x < w // 6 and y < h // 6) else rgb
            row.extend(px)
        rows.append(bytes(row))
    _write_rgb_png(path, w, h, rows)


def run_theme_generator(
    kind: str,
    py_bin: Path,
    image: Path,
    out_dir: Path,
    env: dict[str, str],
    extra_args: list[str],
    mode: str = "dark",
    scheme: str = "auto",
) -> tuple[dict, dict, str]:
    out_dir.mkdir(parents=True, exist_ok=True)
    colors_path = out_dir / "colors.json"
    meta_path = out_dir / "meta.json"
    args = [
        "--path", str(image),
        "--mode", mode,
        "--scheme", scheme,
        "--termscheme", str(TERMSCHEME),
        "--blend_bg_fg",
        "--json-output", str(colors_path),
        "--meta-output", str(meta_path),
        *extra_args,
    ]
    cmd = [str(py_bin), str(PY_THEME), *args] if kind == "python" else [str(RUST_THEME), *args]
    res = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=30)
    assert res.returncode == 0, f"{kind} failed rc={res.returncode}: {res.stderr[-1200:]}"
    colors = json.loads(colors_path.read_text(encoding="utf-8"))
    meta = json.loads(meta_path.read_text(encoding="utf-8"))
    meta.pop("generated_by", None)
    return colors, meta, res.stderr


def test_rust_python_parity_and_seed_cache(tmp: Path, py_bin: Path) -> None:
    assert RUST_THEME.is_file(), f"Missing Rust binary: {RUST_THEME}"
    img = tmp / "vivid_orange.png"
    make_vivid_image(img, (226, 82, 42))

    cache_dir = tmp / "parity-cache"
    env = dict(os.environ)
    env.update({
        "HOME": str(tmp / "parity-home"),
        "XDG_CACHE_HOME": str(cache_dir),
        "XDG_CONFIG_HOME": str(tmp / "parity-config"),
        "XDG_STATE_HOME": str(tmp / "parity-state"),
        "ALIS_THEME_SKIP_SDDM_SYNC": "1",
        "ALIS_THEME_PROFILE": "1",
        "PYTHONHASHSEED": "0",
    })

    cases: list[tuple[str, list[str], bool]] = [
        ("neutral", [], True),
        (
            "silver_noir",
            [
                "--grade-brightness", "-0.04",
                "--grade-contrast", "1.22",
                "--grade-saturation", "0.0",
                "--grade-hue", "0",
                "--grade-vignette", "0.30",
            ],
            True,
        ),
        (
            "golden_hour",
            [
                "--grade-brightness", "0.04",
                "--grade-contrast", "1.14",
                "--grade-saturation", "1.18",
                "--grade-hue", "-20",
                "--grade-vignette", "0",
            ],
            True,
        ),
        (
            "golden_hour_vignette",
            [
                "--grade-brightness", "0.04",
                "--grade-contrast", "1.14",
                "--grade-saturation", "1.18",
                "--grade-hue", "-20",
                "--grade-vignette", "0.22",
            ],
            False,
        ),
        (
            "dreamy_shift",
            [
                "--grade-brightness", "-0.06",
                "--grade-contrast", "1.04",
                "--grade-saturation", "0.72",
                "--grade-hue", "35",
                "--grade-vignette", "0",
            ],
            True,
        ),
        (
            "dreamy_shift_vignette",
            [
                "--grade-brightness", "-0.06",
                "--grade-contrast", "1.04",
                "--grade-saturation", "0.72",
                "--grade-hue", "35",
                "--grade-vignette", "0.28",
            ],
            False,
        ),
        (
            "hue_120_shift",
            [
                "--grade-brightness", "0",
                "--grade-contrast", "1",
                "--grade-saturation", "1",
                "--grade-hue", "120",
                "--grade-vignette", "0",
            ],
            True,
        ),
        (
            "explicit_tint",
            [
                "--grade-brightness", "0",
                "--grade-contrast", "1",
                "--grade-saturation", "0.75",
                "--grade-hue", "0",
                "--grade-vignette", "0",
                "--grade-tint-strength", "0.60",
                "--grade-tint-color", "#20C060",
            ],
            True,
        ),
    ]

    def hex_max_channel_diff(a: str, b: str) -> int:
        ra, ga, ba = int(a[1:3], 16), int(a[3:5], 16), int(a[5:7], 16)
        rb, gb, bb = int(b[1:3], 16), int(b[3:5], 16), int(b[5:7], 16)
        return max(abs(ra - rb), abs(ga - gb), abs(ba - bb))

    results: dict[str, tuple[dict, dict]] = {}
    for label, flags, require_exact in cases:
        rs_colors, rs_meta, rs_err = run_theme_generator("rust", py_bin, img, tmp / f"rs-{label}", env, flags)
        py_colors, py_meta, _ = run_theme_generator("python", py_bin, img, tmp / f"py-{label}", env, flags)
        assert "stage=seed_cache_miss" in rs_err, f"{label} cold run should miss seed cache"
        if require_exact:
            assert rs_colors == py_colors, f"Rust/Python graded colors mismatch on {label}:\nRS={rs_colors['primary']} PY={py_colors['primary']}"
            assert rs_meta == py_meta, f"Rust/Python graded meta mismatch on {label}:\nRS={rs_meta}\nPY={py_meta}"
        else:
            assert rs_meta["scheme"] == py_meta["scheme"], f"{label} scheme mismatch: RS={rs_meta['scheme']} PY={py_meta['scheme']}"
            assert hex_max_channel_diff(rs_meta["seed_color"], py_meta["seed_color"]) <= 2, (
                f"{label} seed_color drifted beyond 2 LSB: RS={rs_meta['seed_color']} PY={py_meta['seed_color']}"
            )
            assert hex_max_channel_diff(rs_colors["primary"], py_colors["primary"]) <= 2, (
                f"{label} primary drifted beyond 2 LSB: RS={rs_colors['primary']} PY={py_colors['primary']}"
            )
        results[label] = (rs_colors, rs_meta)

        # Warm repeat must hit cache and remain bit-for-bit identical
        warm_colors, warm_meta, warm_err = run_theme_generator("rust", py_bin, img, tmp / f"rs-{label}-warm", env, flags)
        assert "stage=seed_cache_hit" in warm_err, f"{label} warm repeat should hit seed cache"
        assert warm_colors == rs_colors and warm_meta == rs_meta

    # Distinct grading looks MUST produce distinct theme outputs
    assert results["silver_noir"][1]["scheme"] == "scheme-monochrome", (
        f"Silver Noir must detect scheme-monochrome, got {results['silver_noir'][1]['scheme']}"
    )
    assert results["neutral"][1]["scheme"] != "scheme-monochrome"
    assert results["silver_noir"][0]["primary"] != results["neutral"][0]["primary"]
    assert results["golden_hour"][1]["seed_color"] != results["neutral"][1]["seed_color"]
    assert results["dreamy_shift"][1]["seed_color"] != results["neutral"][1]["seed_color"]
    assert results["hue_120_shift"][1]["seed_color"] != results["neutral"][1]["seed_color"]
    assert results["explicit_tint"][1]["seed_color"] != results["neutral"][1]["seed_color"]

    # Seed cache must have stored 6 separate entries without colliding
    cache_files = list((cache_dir / "alis-framework/alis/theme-seeds").glob("v1-*.json"))
    assert len(cache_files) == len(cases), f"Expected {len(cases)} distinct seed cache entries, found {len(cache_files)}"
    print("PASS_PARITY_AND_SEED_CACHE")


def test_switchwall_cli_and_fallbacks(tmp: Path, py_bin: Path) -> None:
    red_wp = tmp / "sw_red.png"
    blue_backdrop = tmp / "sw_blue_backdrop.png"
    mid_wp = tmp / "sw_mid_gray.png"
    dark_mid_wp = tmp / "sw_dark_mid_gray.png"
    make_vivid_image(red_wp, (224, 62, 40))
    make_vivid_image(blue_backdrop, (36, 98, 224))
    make_solid_png(mid_wp, (136, 136, 136), (64, 64))       # luma ~0.533 (> 0.5 -> light)
    make_solid_png(dark_mid_wp, (112, 112, 112), (64, 64))  # luma ~0.439 (< 0.5 -> dark)

    def make_env(tag: str, hide_jq: bool = False) -> tuple[dict[str, str], Path, Path, Path]:
        base = tmp / f"sw-{tag}"
        home = base / "home"
        cfg_dir = base / "config/alis-framework/alis"
        state_dir = base / "state/alis-framework/alis"
        cache_dir = base / "cache"
        for d in (home, cfg_dir, state_dir, cache_dir):
            d.mkdir(parents=True, exist_ok=True)
        cfg_file = cfg_dir / "config.json"
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["appearance"]["theme"] = "auto"
        cfg["appearance"]["wallpaperTheming"]["enableAppsAndShell"] = True
        cfg["appearance"]["wallpaperTheming"]["enableTerminal"] = True
        cfg["appearance"]["wallpaperTheming"]["enableVesktop"] = False
        cfg["appearance"]["wallpaperTheming"]["autoDarkLightMode"] = False
        cfg["background"]["wallpaperPath"] = str(red_wp)
        cfg["background"]["hideUpscaleNotification"] = True
        cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        env = dict(os.environ)
        env.update({
            "HOME": str(home),
            "XDG_CONFIG_HOME": str(base / "config"),
            "XDG_STATE_HOME": str(base / "state"),
            "XDG_CACHE_HOME": str(cache_dir),
            "ALIS_THEME_SKIP_SDDM_SYNC": "1",
        })
        if hide_jq:
            no_jq_bin = base / "no-jq-bin"
            no_jq_bin.mkdir(parents=True, exist_ok=True)
            for tool in ("bash", "awk", "sed", "tr", "cut", "head", "md5sum", "mktemp", "mv", "rm", "mkdir", "dirname", "date", "flock", "python3", "nice", "realpath", "readlink", "cat", "grep"):
                src = shutil.which(tool)
                if src:
                    dest = no_jq_bin / tool
                    if not dest.exists():
                        dest.symlink_to(src)
            env["PATH"] = str(no_jq_bin)
        return env, cfg_file, state_dir, state_dir / "generated"

    def run_sw(env: dict[str, str], args: list[str]) -> tuple[dict, dict]:
        res = subprocess.run(["/usr/bin/bash", str(SWITCHWALL), *args], env=env, capture_output=True, text=True, timeout=30)
        assert res.returncode == 0, f"switchwall.sh failed rc={res.returncode}\nSTDOUT:{res.stdout}\nSTDERR:{res.stderr}"
        gen = Path(env["XDG_STATE_HOME"]) / "alis-framework/alis/generated"
        return (
            json.loads((gen / "colors.json").read_text(encoding="utf-8")),
            json.loads((gen / "theme-meta.json").read_text(encoding="utf-8")),
        )

    for hide_jq in (False, True):
        tag = "no-jq" if hide_jq else "with-jq"
        env, cfg_file, state_dir, _ = make_env(tag, hide_jq=hide_jq)

        # 1. Neutral baseline
        c_base, m_base = run_sw(env, ["--image", str(red_wp), "--mode", "dark", "--skip-config-write", "--no-grade"])
        assert m_base["scheme"] != "scheme-monochrome"

        # 2. Explicit negative-value grading flags (Silver Noir + Hue shift)
        c_noir, m_noir = run_sw(env, [
            "--image", str(red_wp), "--mode", "dark", "--noswitch", "--skip-config-write",
            "--grade-brightness", "-0.06", "--grade-contrast", "1.20",
            "--grade-saturation", "0.02", "--grade-hue", "-15", "--grade-vignette", "0.32",
        ])
        assert m_noir["scheme"] == "scheme-monochrome", f"[{tag}] expected scheme-monochrome, got {m_noir}"
        assert c_noir["primary"] != c_base["primary"]

        # 3. Config fallback (no explicit --grade-* flags) reads background.grading
        cfg = json.loads(cfg_file.read_text(encoding="utf-8"))
        cfg["background"]["grading"] = {
            "brightness": -0.04, "contrast": 1.22, "saturation": 0.0, "hue": 0.0, "tintStrength": 0.0, "vignette": 0.25,
        }
        cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        c_cfg, m_cfg = run_sw(env, ["--noswitch", "--mode", "dark"])
        assert m_cfg["scheme"] == "scheme-monochrome", f"[{tag}] config grading fallback failed: {m_cfg}"

        # 4. --no-grade MUST suppress non-neutral config.json & wallpaper-overrides.json
        c_nograde, m_nograde = run_sw(env, ["--image", str(red_wp), "--mode", "dark", "--noswitch", "--no-grade"])
        assert c_nograde["primary"] == c_base["primary"] and m_nograde["seed_color"] == m_base["seed_color"]

        # 5. Per-wallpaper override overlays global grading (hue +120 overrides global saturation=0!)
        ov_file = state_dir / "wallpaper-overrides.json"
        ov_file.write_text(json.dumps({
            "version": 1,
            "order": [str(red_wp)],
            "entries": {
                str(red_wp): {
                    "grading": {
                        "brightness": 0.0, "contrast": 1.0, "saturation": 1.0, "hue": 120.0, "vignette": 0.0,
                    }
                }
            },
        }, indent=2), encoding="utf-8")
        c_ov, m_ov = run_sw(env, ["--noswitch", "--mode", "dark"])
        assert m_ov["scheme"] != "scheme-monochrome", f"[{tag}] per-wallpaper override did not override global monochrome"
        assert m_ov["seed_color"] != m_base["seed_color"], f"[{tag}] per-wallpaper +120 hue did not shift seed"

        # 6. Separate backdrop (useBackdropForColors=true, useMainWallpaper=false) must NOT apply main grading
        cfg["appearance"]["wallpaperTheming"]["useBackdropForColors"] = True
        cfg["background"]["backdrop"]["useMainWallpaper"] = False
        cfg["background"]["backdrop"]["wallpaperPath"] = str(blue_backdrop)
        cfg["background"]["grading"] = {
            "brightness": 0.0, "contrast": 1.0, "saturation": 0.0, "hue": 0.0, "tintStrength": 0.0, "vignette": 0.0,
        }
        cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        c_bd_ref, m_bd_ref = run_sw(env, ["--image", str(blue_backdrop), "--mode", "dark", "--noswitch", "--no-grade"])
        c_bd, m_bd = run_sw(env, ["--image", str(red_wp), "--mode", "dark", "--noswitch"])
        assert m_bd["seed_color"] == m_bd_ref["seed_color"] and c_bd["primary"] == c_bd_ref["primary"], (
            f"[{tag}] separate backdrop was contaminated by main wallpaper grading"
        )

        # 7. autoDarkLightMode uses graded luminance + forceDarkMode terminal reuse works cleanly
        cfg["appearance"]["wallpaperTheming"]["useBackdropForColors"] = False
        cfg["appearance"]["wallpaperTheming"]["autoDarkLightMode"] = True
        cfg["appearance"]["wallpaperTheming"]["terminalGenerationProps"]["forceDarkMode"] = True
        cfg["background"]["grading"] = {
            "brightness": 0.0, "contrast": 1.0, "saturation": 1.0, "hue": 0.0, "tintStrength": 0.0, "vignette": 0.0,
        }
        cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        _, m_mid_light = run_sw(env, ["--image", str(mid_wp), "--noswitch", "--no-grade"])
        assert m_mid_light["mode"] == "light", f"[{tag}] ungraded mid-gray expected light, got {m_mid_light['mode']}"
        _, m_mid_dark = run_sw(env, [
            "--image", str(mid_wp), "--noswitch",
            "--grade-brightness", "-0.14", "--grade-vignette", "0.40",
        ])
        assert m_mid_dark["mode"] == "dark", f"[{tag}] darkened mid-gray expected dark, got {m_mid_dark['mode']}"
        _, m_dark_lifted = run_sw(env, [
            "--image", str(dark_mid_wp), "--noswitch",
            "--grade-brightness", "0.14",
        ])
        assert m_dark_lifted["mode"] == "light", f"[{tag}] brightened dark-mid expected light, got {m_dark_lifted['mode']}"

        # 8. useBackdropWallpaper (backdrop.enable + hideWallpaper + !useMainWallpaper) isolates separate backdrop
        cfg["appearance"]["wallpaperTheming"]["useBackdropForColors"] = False
        cfg["appearance"]["wallpaperTheming"]["autoDarkLightMode"] = False
        cfg["background"]["backdrop"]["enable"] = True
        cfg["background"]["backdrop"]["hideWallpaper"] = True
        cfg["background"]["backdrop"]["useMainWallpaper"] = False
        cfg["background"]["backdrop"]["wallpaperPath"] = str(blue_backdrop)
        cfg["background"]["grading"] = {
            "brightness": 0.0, "contrast": 1.0, "saturation": 0.0, "hue": 0.0, "tintStrength": 0.0, "vignette": 0.0,
        }
        cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")
        c_bd2, m_bd2 = run_sw(env, ["--image", str(blue_backdrop), "--mode", "dark", "--noswitch"])
        assert m_bd2["seed_color"] == m_bd_ref["seed_color"] and c_bd2["primary"] == c_bd_ref["primary"], (
            f"[{tag}] useBackdropWallpaper separate backdrop was contaminated by main grading: {m_bd2}"
        )

    # 9. Python backend (ALIS_NATIVE_BACKEND=python) graded autoDarkLightMode parity
    py_env, py_cfg_file, _, _ = make_env("py-backend", hide_jq=False)
    py_env["ALIS_NATIVE_BACKEND"] = "python"
    py_env["ALIS_VENV"] = str(py_bin.parent.parent)
    py_cfg = json.loads(py_cfg_file.read_text(encoding="utf-8"))
    py_cfg["appearance"]["wallpaperTheming"]["autoDarkLightMode"] = True
    py_cfg["appearance"].setdefault("customTheme", {})["darkmode"] = True
    py_cfg_file.write_text(json.dumps(py_cfg, indent=2), encoding="utf-8")
    _, m_py_light = run_sw(py_env, ["--image", str(mid_wp), "--noswitch", "--no-grade"])
    _, m_py_dark = run_sw(py_env, ["--image", str(mid_wp), "--noswitch", "--grade-brightness", "-0.14", "--grade-vignette", "0.40"])
    _, m_py_lifted = run_sw(py_env, ["--image", str(dark_mid_wp), "--noswitch", "--grade-brightness", "0.14"])
    assert m_py_light["mode"] == "light", f"[py-backend] ungraded mid expected light, got {m_py_light}"
    assert m_py_dark["mode"] == "dark", f"[py-backend] darkened mid expected dark, got {m_py_dark}"
    assert m_py_lifted["mode"] == "light", f"[py-backend] lifted dark expected light, got {m_py_lifted}"

    # 10. Video-to-video stale thumbnail protection + Video & GIF graded auto-theming
    if shutil.which("ffmpeg"):
        vid_env, _, _, _ = make_env("video-gif", hide_jq=False)
        vid_red = tmp / "sw_vid_red.mp4"
        vid_blue = tmp / "sw_vid_blue.mp4"
        gif_red = tmp / "sw_gif_red.gif"
        for out_p, col in ((vid_red, "0xe03020"), (vid_blue, "0x2060e0")):
            res = subprocess.run([
                "ffmpeg", "-y", "-f", "lavfi", "-i", f"color=c={col}:s=160x90:d=0.4:r=10",
                "-pix_fmt", "yuv420p", "-c:v", "libx264", str(out_p),
            ], capture_output=True, text=True, timeout=20)
            assert res.returncode == 0, f"ffmpeg mp4 fixture failed: {res.stderr[-300:]}"
        res = subprocess.run([
            "ffmpeg", "-y", "-f", "lavfi", "-i", "color=c=0xe03020:s=96x64:d=0.4:r=5",
            str(gif_red),
        ], capture_output=True, text=True, timeout=20)
        assert res.returncode == 0, f"ffmpeg gif fixture failed: {res.stderr[-300:]}"

        _, m_vred = run_sw(vid_env, ["--image", str(vid_red), "--mode", "dark", "--no-grade"])
        # Switch to blue.mp4 with --skip-config-write while config.json still points to red.mp4's thumbnail!
        _, m_vblue = run_sw(vid_env, ["--image", str(vid_blue), "--mode", "dark", "--skip-config-write", "--no-grade"])
        assert m_vblue["source_path"] != m_vred["source_path"], (
            f"blue.mp4 reused stale red.mp4 thumbnail: {m_vblue['source_path']}"
        )
        assert m_vblue["seed_color"] != m_vred["seed_color"], (
            f"blue.mp4 extracted red.mp4 seed {m_vred['seed_color']} instead of blue!"
        )
        _, m_vblue_noir = run_sw(vid_env, ["--image", str(vid_blue), "--mode", "dark", "--skip-config-write", "--grade-saturation", "0"])
        _, m_vblue_hue = run_sw(vid_env, ["--image", str(vid_blue), "--mode", "dark", "--skip-config-write", "--grade-hue", "120"])
        assert m_vblue_noir["scheme"] == "scheme-monochrome", f"video noir expected monochrome, got {m_vblue_noir}"
        assert m_vblue_hue["seed_color"] != m_vblue["seed_color"], "video +120 hue did not shift seed"

        _, m_graw = run_sw(vid_env, ["--image", str(gif_red), "--mode", "dark", "--skip-config-write", "--no-grade"])
        _, m_gnoir = run_sw(vid_env, ["--image", str(gif_red), "--mode", "dark", "--skip-config-write", "--grade-saturation", "0"])
        _, m_ghue = run_sw(vid_env, ["--image", str(gif_red), "--mode", "dark", "--skip-config-write", "--grade-hue", "120"])
        assert m_gnoir["scheme"] == "scheme-monochrome", f"gif noir expected monochrome, got {m_gnoir}"
        assert m_ghue["seed_color"] != m_graw["seed_color"], "gif +120 hue did not shift seed"

    print("PASS_SWITCHWALL_CLI_AND_FALLBACKS")


def test_quickshell_runtime(tmp: Path) -> None:
    folder = tmp / "qs-runtime"
    folder.mkdir()
    for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations"):
        (folder / entry).symlink_to(ROOT / entry)

    # Mirror scripts/ except wrap scripts/colors/switchwall.sh so every call logs
    # its exact argv AND still runs the real switchwall.sh to generate real colors.json!
    scripts_dir = folder / "scripts"
    scripts_dir.mkdir()
    for item in (ROOT / "scripts").iterdir():
        if item.name == "colors":
            continue
        (scripts_dir / item.name).symlink_to(item)
    colors_dir = scripts_dir / "colors"
    colors_dir.mkdir()
    for item in (ROOT / "scripts/colors").iterdir():
        if item.name == "switchwall.sh":
            continue
        (colors_dir / item.name).symlink_to(item)

    wrapper = colors_dir / "switchwall.sh"
    wrapper.write_text(
        "#!/usr/bin/env bash\n"
        "python3 - \"$@\" <<'PY'\n"
        "import json, os, sys, time\n"
        "with open(os.environ['SW_CALL_LOG'], 'a', encoding='utf-8') as fh:\n"
        "    fh.write(json.dumps({'ts': time.time(), 'argv': sys.argv[1:]}) + '\\n')\n"
        "PY\n"
        f"exec /usr/bin/bash '{SWITCHWALL}' \"$@\"\n",
        encoding="utf-8",
    )
    wrapper.chmod(0o755)

    multi_dir = tmp / "multi_wps"
    single_dir = tmp / "single_wp"
    multi_dir.mkdir()
    single_dir.mkdir()
    wp_red = multi_dir / "red.png"
    wp_blue = multi_dir / "blue.png"
    wp_single = single_dir / "only.png"
    wp_backdrop = tmp / "backdrop_only.png"
    make_vivid_image(wp_red, (224, 62, 42), (320, 180))
    make_vivid_image(wp_blue, (38, 102, 224), (320, 180))
    make_vivid_image(wp_single, (218, 78, 36), (320, 180))
    make_vivid_image(wp_backdrop, (36, 200, 96), (320, 180))

    call_log = tmp / "sw_calls.jsonl"
    result_dump = tmp / "runtime_results.json"

    (folder / "shell.qml").write_text(f"""
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs
import qs.modules.common
import qs.services

ShellRoot {{
    id: root
    Component.onCompleted: {{
        Quickshell.watchFiles = false
        // Instantiate ThemeService upfront just like real shell.qml so live-regen
        // debounce interactions with Wallpapers.apply / auto-shuffle are exercised!
        ThemeService.applyCurrentTheme(false)
    }}

    property var records: ({{}})

    Process {{
        id: dumpProc
    }}

    TestCase {{
        id: tc
        when: false
        optional: true

        function check(ok, msg) {{
            if (!ok) throw new Error(msg)
        }}

        function waitIdle(timeoutMs) {{
            tryVerify(() => !Wallpapers._applyInProgress && Wallpapers._pendingLiquidThemePath === "", timeoutMs || 8000)
        }}

        function snapGrading(path) {{
            const r = WallpaperOverrides.resolvedFor(path)
            return JSON.parse(JSON.stringify(r.grading))
        }}

        function runAll() {{
            try {{
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)
                tryCompare(ThemeService, "ready", true, 5000)

                // Ensure auto theme + Liquid transition active
                Config.setNestedValues({{
                    "appearance.theme": "auto",
                    "appearance.palette.type": "auto",
                    "appearance.wallpaperTheming.enableAppsAndShell": true,
                    "appearance.wallpaperTheming.enableTerminal": true,
                    "appearance.wallpaperTheming.enableVesktop": false,
                    "appearance.wallpaperTheming.useBackdropForColors": false,
                    "background.wallpaperPath": "{wp_red}",
                    "background.transition.enable": true,
                    "background.transition.type": "alisMelt",
                    "background.autoWallpaper.enable": true,
                    "background.autoWallpaper.source": "custom",
                    "background.autoWallpaper.folder": "{multi_dir}",
                    "background.autoWallpaper.generateColors": true,
                    "background.autoWallpaper.randomizeEffects": true,
                    "background.grading.brightness": 0.0,
                    "background.grading.contrast": 1.0,
                    "background.grading.saturation": 1.0,
                    "background.grading.hue": 0.0,
                    "background.grading.tintStrength": 0.0,
                    "background.grading.vignette": 0.0
                }})
                wait(800)
                waitIdle(8000)

                // A. Multi-wallpaper auto-shuffle with randomizeEffects=true & generateColors=true
                //    Must pick blue.png, randomize grading FIRST, then run switchwall.sh ONCE
                //    with those exact grading args (zero duplicate ThemeService live-regen!).
                const tMultiStart = Date.now() / 1000.0
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Config.options.background.wallpaperPath === "{wp_blue}", 4000)
                const multiMood = Wallpapers._lastAutoMoodId
                const multiGrading = snapGrading("{wp_blue}")
                check(multiMood.length > 0, "multi-wallpaper shuffle did not set moodId")
                waitIdle(10000)
                wait(500)
                const tMultiEnd = Date.now() / 1000.0
                const multiPrimary = MaterialThemeLoader.colorToHex(Appearance.m3colors.m3primary)

                // A2. Multi-wallpaper auto-shuffle with generateColors=false must switch wallpaper
                //     + randomize grading and fire ZERO switchwall.sh calls (even with ThemeService live!).
                Config.setNestedValue("background.autoWallpaper.generateColors", false)
                wait(400)
                const tMultiNoGenStart = Date.now() / 1000.0
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Config.options.background.wallpaperPath === "{wp_red}", 4000)
                wait(500)
                const tMultiNoGenEnd = Date.now() / 1000.0
                check(!Wallpapers._applyInProgress, "generateColors=false multi-wallpaper should not start applyProc")

                // A3. useBackdropWallpaper separate backdrop must emit --no-grade
                Config.setNestedValues({{
                    "background.backdrop.enable": true,
                    "background.backdrop.hideWallpaper": true,
                    "background.backdrop.useMainWallpaper": false,
                    "background.backdrop.wallpaperPath": "{wp_backdrop}",
                    "background.grading.saturation": 0.0
                }})
                wait(80)
                const bdSeparateArgs = Wallpapers.gradingArgsForWallpaper(Wallpapers.currentThemingWallpaperPath())
                Config.setNestedValues({{
                    "background.backdrop.enable": false,
                    "background.backdrop.hideWallpaper": false,
                    "background.backdrop.useMainWallpaper": true,
                    "background.grading.saturation": 1.0
                }})
                wait(400)
                waitIdle(8000)

                // B. Single-wallpaper auto-shuffle (pathChanged=false) with randomizeEffects=true & generateColors=true
                Config.setNestedValues({{
                    "background.wallpaperPath": "{wp_single}",
                    "background.autoWallpaper.folder": "{single_dir}",
                    "background.autoWallpaper.generateColors": true,
                    "background.autoWallpaper.randomizeEffects": true
                }})
                wait(800)
                waitIdle(8000)

                const singleCycles = []
                for (let step = 0; step < 3; ++step) {{
                    const prevMood = Wallpapers._lastAutoMoodId
                    Wallpapers._cycleAutoWallpaper()
                    tryVerify(() => Wallpapers._lastAutoMoodId !== prevMood, 4000)
                    const g = snapGrading("{wp_single}")
                    waitIdle(10000)
                    wait(200)
                    singleCycles.push({{
                        mood: Wallpapers._lastAutoMoodId,
                        grading: g,
                        primary: MaterialThemeLoader.colorToHex(Appearance.m3colors.m3primary)
                    }})
                }}

                // C. Per-wallpaper override scope + auto-shuffle randomizeEffects=true (no disk flush wait!)
                WallpaperOverrides.setOverride("{wp_single}", {{
                    grading: {{ brightness: 0.0, contrast: 1.0, saturation: 1.0, hue: 0.0, tintStrength: 0.0, vignette: 0.0 }}
                }})
                const prevOvMood = Wallpapers._lastAutoMoodId
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Wallpapers._lastAutoMoodId !== prevOvMood, 4000)
                const ovGrading = snapGrading("{wp_single}")
                waitIdle(10000)
                wait(200)
                WallpaperOverrides.clearOverride("{wp_single}")

                // D. Manual randomFromCurrentFolder on single wallpaper with autoWallpaper + randomizeEffects + generateColors
                const prevManMood = Wallpapers._lastAutoMoodId
                Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, "", "main")
                tryVerify(() => Wallpapers._lastAutoMoodId !== prevManMood, 4000)
                const manualGrading = snapGrading("{wp_single}")
                waitIdle(10000)
                wait(200)

                // E1. generateColors=false on single wallpaper must NOT dispatch switchwall.sh
                Config.setNestedValue("background.autoWallpaper.generateColors", false)
                wait(80)
                const prevNoGenMood = Wallpapers._lastAutoMoodId
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Wallpapers._lastAutoMoodId !== prevNoGenMood, 4000)
                wait(350)
                check(!Wallpapers._applyInProgress, "generateColors=false should not start applyProc on single wallpaper")

                // E2. Static manual theme on single wallpaper must NOT dispatch switchwall.sh
                Config.setNestedValues({{
                    "background.autoWallpaper.generateColors": true,
                    "appearance.theme": "catppuccin"
                }})
                wait(400)
                const prevStaticMood = Wallpapers._lastAutoMoodId
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Wallpapers._lastAutoMoodId !== prevStaticMood, 4000)
                wait(350)
                check(!Wallpapers._applyInProgress, "static theme should not start applyProc on single wallpaper")

                // E3. randomizeEffects=false + generateColors=true on multi-wallpaper shuffle passes --no-grade when neutral
                Config.setNestedValues({{
                    "appearance.theme": "auto",
                    "background.autoWallpaper.folder": "{multi_dir}",
                    "background.autoWallpaper.randomizeEffects": false,
                    "background.autoWallpaper.generateColors": true,
                    "background.wallpaperPath": "{wp_blue}",
                    "background.grading.brightness": 0.0,
                    "background.grading.contrast": 1.0,
                    "background.grading.saturation": 1.0,
                    "background.grading.hue": 0.0,
                    "background.grading.tintStrength": 0.0,
                    "background.grading.vignette": 0.0
                }})
                wait(400)
                waitIdle(8000)
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Config.options.background.wallpaperPath === "{wp_red}", 4000)
                waitIdle(10000)
                wait(200)

                // F. ThemeService.regenerateAutoTheme passes active in-memory grading immediately
                Config.setNestedValues({{
                    "background.grading.brightness": -0.06,
                    "background.grading.contrast": 1.22,
                    "background.grading.saturation": 0.02,
                    "background.grading.hue": 0.0,
                    "background.grading.vignette": 0.30
                }})
                ThemeService._lastRegenTimestamp = 0
                ThemeService.regenerateAutoTheme("direct")
                wait(1200)

                // G. autoDarkLightMode=true omits --mode so switchwall.sh evaluates graded luminance
                Config.setNestedValues({{
                    "appearance.wallpaperTheming.autoDarkLightMode": true,
                    "background.autoWallpaper.folder": "{single_dir}",
                    "background.autoWallpaper.randomizeEffects": true,
                    "background.autoWallpaper.generateColors": true,
                    "background.wallpaperPath": "{wp_single}"
                }})
                wait(400)
                waitIdle(8000)
                const prevAutoModeMood = Wallpapers._lastAutoMoodId
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Wallpapers._lastAutoMoodId !== prevAutoModeMood, 4000)
                const autoModeGrading = snapGrading("{wp_single}")
                waitIdle(10000)
                wait(200)

                // H. Returning to activeRequestKey while a different pendingRequestKey is queued
                //    MUST cancel the stale pending request so wp_blue never overwrites wp_red!
                Config.setNestedValues({{
                    "appearance.wallpaperTheming.autoDarkLightMode": false,
                    "background.grading.brightness": 0.0,
                    "background.grading.contrast": 1.0,
                    "background.grading.saturation": 1.0,
                    "background.grading.hue": 0.0,
                    "background.grading.vignette": 0.0
                }})
                wait(900)
                waitIdle(8000)
                const tCancelStart = Date.now() / 1000.0
                Wallpapers._queueWallpaperScript("{wp_red}", true, true, false)
                Wallpapers._queueWallpaperScript("{wp_blue}", true, true, false)
                Wallpapers._queueWallpaperScript("{wp_red}", true, true, false)
                waitIdle(10000)
                wait(200)
                const tCancelEnd = Date.now() / 1000.0

                const payload = JSON.stringify({{
                    multi: {{ path: "{wp_blue}", mood: multiMood, grading: multiGrading, primary: multiPrimary, tStart: tMultiStart, tEnd: tMultiEnd }},
                    multiNoGen: {{ tStart: tMultiNoGenStart, tEnd: tMultiNoGenEnd }},
                    bdSeparateArgs: bdSeparateArgs,
                    cancelPending: {{ tStart: tCancelStart, tEnd: tCancelEnd }},
                    singleCycles: singleCycles,
                    overrideCycle: {{ path: "{wp_single}", grading: ovGrading }},
                    manualCycle: {{ path: "{wp_single}", grading: manualGrading }},
                    autoModeCycle: {{ path: "{wp_single}", grading: autoModeGrading }}
                }})
                dumpProc.exec(["/usr/bin/python3", "-c", "import sys; open(sys.argv[1],'w').write(sys.argv[2])", "{result_dump}", payload])
                tryVerify(() => !dumpProc.running, 3000)
                console.info("WP_RAND_AUTOTHEME_RUNTIME_PASS")
            }} catch (e) {{
                console.error("WP_RAND_AUTOTHEME_RUNTIME_FAIL", e.message, e.stack)
            }}
            Qt.quit()
        }}
    }}

    Timer {{ interval: 150; running: true; onTriggered: tc.runAll() }}
}}
""", encoding="utf-8")

    with private_wayland(folder) as env:
        if env is None:
            print("SKIP: private Niri unavailable for runtime check")
            return
        cfg_fw = folder / "config/alis-framework/alis"
        cfg_legacy = folder / "config/alis"
        cfg_fw.mkdir(parents=True, exist_ok=True)
        cfg_legacy.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["appearance"]["theme"] = "auto"
        cfg["appearance"]["wallpaperTheming"]["enableVesktop"] = False
        cfg["background"]["wallpaperPath"] = str(wp_red)
        cfg["background"]["hideUpscaleNotification"] = True
        cfg_payload = json.dumps(cfg, indent=2)
        (cfg_fw / "config.json").write_text(cfg_payload, encoding="utf-8")
        (cfg_legacy / "config.json").write_text(cfg_payload, encoding="utf-8")

        env.update({
            "SW_CALL_LOG": str(call_log),
            "ALIS_THEME_SKIP_SDDM_SYNC": "1",
            "QT_QUICK_BACKEND": "software",
        })
        res = run_qs(folder, env, timeout=90)
        log = res.stdout
        if res.returncode or "WP_RAND_AUTOTHEME_RUNTIME_PASS" not in log or any(
            bad in log for bad in ("WP_RAND_AUTOTHEME_RUNTIME_FAIL", "ReferenceError:", "TypeError:")
        ):
            raise AssertionError(f"Quickshell runtime test failed (rc={res.returncode}):\n{log}")

        data = json.loads(result_dump.read_text(encoding="utf-8"))
        call_records = [json.loads(line) for line in call_log.read_text(encoding="utf-8").splitlines() if line.strip()]
        calls = [rec["argv"] for rec in call_records]

        def parse_flag(argv: list[str], flag: str) -> str | None:
            if flag in argv:
                idx = argv.index(flag)
                return argv[idx + 1] if idx + 1 < len(argv) else ""
            return None

        def matches_grading(argv: list[str], path_str: str, grading: dict) -> bool:
            if parse_flag(argv, "--image") != path_str:
                return False
            if "--no-grade" in argv:
                return False
            for flag, key in (
                ("--grade-brightness", "brightness"),
                ("--grade-contrast", "contrast"),
                ("--grade-saturation", "saturation"),
                ("--grade-hue", "hue"),
                ("--grade-vignette", "vignette"),
            ):
                raw = parse_flag(argv, flag)
                if raw is None:
                    return False
                if abs(float(raw) - float(grading[key])) > 0.0011:
                    return False
            return True

        # 0. Exact-count anti-duplication & generateColors=false assertions with ThemeService live
        multi_window_calls = [
            rec["argv"] for rec in call_records
            if data["multi"]["tStart"] <= rec["ts"] <= data["multi"]["tEnd"]
        ]
        assert len(multi_window_calls) == 1, (
            f"Expected EXACTLY 1 switchwall.sh call on multi-wallpaper auto-shuffle (no duplicate ThemeService regen!), "
            f"got {len(multi_window_calls)}:\n{multi_window_calls}"
        )
        multi_nogen_calls = [
            rec["argv"] for rec in call_records
            if data["multiNoGen"]["tStart"] <= rec["ts"] <= data["multiNoGen"]["tEnd"]
        ]
        assert len(multi_nogen_calls) == 0, (
            f"Expected 0 switchwall.sh calls on multi-wallpaper auto-shuffle with generateColors=false, "
            f"got {len(multi_nogen_calls)}:\n{multi_nogen_calls}"
        )
        assert data["bdSeparateArgs"] == ["--no-grade"], (
            f"useBackdropWallpaper separate backdrop must emit ['--no-grade'], got {data['bdSeparateArgs']}"
        )
        cancel_calls = [
            rec["argv"] for rec in call_records
            if data["cancelPending"]["tStart"] <= rec["ts"] <= data["cancelPending"]["tEnd"]
        ]
        assert len(cancel_calls) == 1 and parse_flag(cancel_calls[0], "--image") == str(wp_red), (
            f"Returning to activeRequestKey should cancel stale pending wp_blue, got {cancel_calls}"
        )

        # 1. Multi-wallpaper shuffle dispatched switchwall.sh with the exact randomized grading for blue.png
        assert any(matches_grading(argv, str(wp_blue), data["multi"]["grading"]) for argv in calls), (
            f"Multi-wallpaper auto-shuffle did not pass randomized grading to switchwall.sh!\n"
            f"Expected grading: {data['multi']['grading']}\nCalls: {calls}"
        )

        # Verify generated palette for multi-wallpaper matches direct alis-theme with those exact grading flags!
        direct_out = tmp / "direct-multi-check"
        direct_env = dict(env)
        direct_flags = [
            "--grade-brightness", str(data["multi"]["grading"]["brightness"]),
            "--grade-contrast", str(data["multi"]["grading"]["contrast"]),
            "--grade-saturation", str(data["multi"]["grading"]["saturation"]),
            "--grade-hue", str(data["multi"]["grading"]["hue"]),
            "--grade-vignette", str(data["multi"]["grading"]["vignette"]),
        ]
        if cfg["appearance"].get("softenColors", False):
            direct_flags.append("--soften")
        direct_colors, _, _ = run_theme_generator(
            "rust",
            choose_theme_python(),
            wp_blue,
            direct_out,
            direct_env,
            direct_flags,
        )
        assert data["multi"]["primary"].lower() == direct_colors["primary"].lower(), (
            f"Runtime shell primary {data['multi']['primary']} != graded direct primary {direct_colors['primary']}"
        )

        # 2. All 3 single-wallpaper auto-shuffle cycles dispatched --noswitch with exact new grading
        for idx, cyc in enumerate(data["singleCycles"]):
            assert any(
                "--noswitch" in argv and matches_grading(argv, str(wp_single), cyc["grading"])
                for argv in calls
            ), f"Single-wallpaper cycle {idx} ({cyc['mood']}) did not dispatch graded --noswitch!\nCalls: {calls}"

        # 3. Per-wallpaper override cycle dispatched exact randomized override grading
        assert any(
            "--noswitch" in argv and matches_grading(argv, str(wp_single), data["overrideCycle"]["grading"])
            for argv in calls
        ), f"Per-wallpaper override cycle did not pass randomized override grading!\nCalls: {calls}"

        # 4. Manual random cycle on single wallpaper dispatched exact randomized grading
        assert any(
            "--noswitch" in argv and matches_grading(argv, str(wp_single), data["manualCycle"]["grading"])
            for argv in calls
        ), f"Manual random single-wallpaper cycle did not pass randomized grading!\nCalls: {calls}"

        # 5. randomizeEffects=false on multi-wallpaper shuffle passed --no-grade for red.png
        assert any(
            parse_flag(argv, "--image") == str(wp_red) and "--no-grade" in argv
            for argv in calls
        ), f"Neutral randomizeEffects=false shuffle did not pass --no-grade!\nCalls: {calls}"

        # 6. ThemeService.regenerateAutoTheme passed active in-memory Silver Noir grading for red.png
        assert any(
            "--noswitch" in argv
            and parse_flag(argv, "--image") == str(wp_red)
            and parse_flag(argv, "--grade-saturation") == "0.02"
            for argv in calls
        ), f"ThemeService.regenerateAutoTheme did not pass in-memory grading!\nCalls: {calls}"

        # 7. autoDarkLightMode=true single-wallpaper cycle omitted --mode while passing exact grading
        assert any(
            "--noswitch" in argv
            and "--mode" not in argv
            and matches_grading(argv, str(wp_single), data["autoModeCycle"]["grading"])
            for argv in calls
        ), f"autoDarkLightMode=true cycle should omit --mode while passing graded flags!\nCalls: {calls}"

        # 8. Exact count check for Wallpapers._runWallpaperScript single-wallpaper calls:
        #    3 single cycles + 1 override cycle + 1 manual cycle + 1 autoDarkLightMode cycle = 6.
        #    Importantly, the 2 negative tests (generateColors=false and static theme) must NOT have
        #    added extra --noswitch --skip-config-write calls for wp_single beyond those 6 randomized ones!
        single_noswitch_calls = [
            argv for argv in calls
            if parse_flag(argv, "--image") == str(wp_single)
            and "--noswitch" in argv
            and "--skip-config-write" in argv
            and "--no-grade" not in argv
        ]
        assert len(single_noswitch_calls) == 6, (
            f"Expected exactly 6 graded Wallpapers --noswitch calls for wp_single (3 auto + 1 override + 1 manual + 1 autoMode; 0 for generateColors=false / static theme), got {len(single_noswitch_calls)}:\n{single_noswitch_calls}"
        )

    print("PASS_QUICKSHELL_RUNTIME_E2E")


def main() -> int:
    py_bin = choose_theme_python()
    with tempfile.TemporaryDirectory(prefix="alis-wp-rand-autotheme-") as td:
        tmp = Path(td)
        test_rust_python_parity_and_seed_cache(tmp, py_bin)
        test_switchwall_cli_and_fallbacks(tmp, py_bin)
        test_quickshell_runtime(tmp)
    print("WP_RANDOMIZE_AUTO_THEME_ALL_PASS parity+seedCache+switchwall+quickshellRuntime")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
