#!/usr/bin/env python3
"""Silent Wayland GPU regression test for WallpaperCrossfader wallfx Outline mode.

Reproduces the two-instance Backdrop + Background QSB reflection-cache layout
where a secondary WallpaperCrossfader keeps ShaderEffect.status === Uncompiled (1),
and verifies:
  1. Both Backdrop and Desktop WallpaperCrossfader instances present wallfx (perfil)
     with shaderSuccessCount >= 1 and shaderFallbackCount === 0.
  2. Mid-transition GPU pixel readback shows spatial Outline mask + seam ink
     (left inside != seam != right outside), proving wallfx.frag.qsb rendered rather
     than falling back to uniform crossfade.
  3. Repeated consecutive wallfx transitions and non-favourite alisMelt fallback succeed.
  4. Forced unavailable QSB triggers shader_compile_error fallback cleanly, and
     QT_QUICK_BACKEND=software bypasses shaders with software_renderer cleanly.
"""
from __future__ import annotations

import hashlib
import json
import os
import struct
import sys
import tempfile
import time
import zlib
from pathlib import Path

from PySide6.QtGui import QImage

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402


def _write_rgb_png(path: Path, width: int, height: int, rgb_bytes: bytes | bytearray) -> None:
    stride = width * 3
    raw = bytearray((stride + 1) * height)
    mv = memoryview(rgb_bytes)
    for y in range(height):
        off = y * (stride + 1)
        raw[off] = 0
        raw[off + 1 : off + 1 + stride] = mv[y * stride : (y + 1) * stride]

    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 1)) + chunk(b"IEND", b""))


def _write_solid_png(path: Path, width: int, height: int, rgb: tuple[int, int, int]) -> None:
    _write_rgb_png(path, width, height, bytes(rgb) * (width * height))


def _key_for_image(img_path: Path) -> str:
    real = os.path.realpath(img_path)
    st = os.stat(real)
    raw = f"{real}|{st.st_size}|{int(st.st_mtime)}".encode("utf-8")
    return hashlib.sha1(raw).hexdigest()[:16]


def _seed_perfil_maps(cache_dir: Path, img_path: Path) -> None:
    perfil_dir = cache_dir / "alis-framework" / "alis" / "wallfx" / "perfil"
    perfil_dir.mkdir(parents=True, exist_ok=True)
    key = _key_for_image(img_path)
    w, h = 320, 180
    field_raw = bytearray(w * h * 3)
    line_raw = bytearray(w * h * 3)
    cx = w // 2
    p = 0
    for _y in range(h):
        for x in range(w):
            # Signed distance encoded in B channel around x=160 (sdRange=16 -> <=127 inside)
            sd = max(-1.0, min(1.0, (x - cx) / 16.0))
            b_val = int((sd * 0.5 + 0.5) * 255)
            # Inside threshold (G channel): low on left so character reveals early, high on right
            g_field = 10 if x < cx else 245
            field_raw[p] = g_field
            field_raw[p + 1] = g_field
            field_raw[p + 2] = b_val
            # Contour timing in line R channel near center seam; G=245 keeps outer surface late
            line_raw[p] = 40 if abs(x - cx) <= 24 else 0
            line_raw[p + 1] = 245
            line_raw[p + 2] = 0
            p += 3
    campo = perfil_dir / f"{key}-campo.png"
    linea = perfil_dir / f"{key}-linea.png"
    _write_rgb_png(campo, w, h, field_raw)
    _write_rgb_png(linea, w, h, line_raw)
    (perfil_dir / f"{key}.json").write_text(json.dumps({"ok": True, "img": str(img_path)}), encoding="utf-8")


def _sample_rgb(png_path: Path, x: int, y: int) -> tuple[int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load captured image: {png_path}"
    return im.pixelColor(x, y).getRgb()[:3]


def _build_shell_qml(wp_a: Path, wp_b: Path, wp_c: Path, wp_nonfav: Path, tmp: Path) -> str:
    return f"""
import QtQuick
import QtTest
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services

Window {{
    id: win
    visible: true
    width: 640
    height: 360
    color: "#05070a"

    property int checks: 0
    property int captures: 0

    // Simulates Backdrop WallpaperCrossfader compiling wallfx.frag.qsb first
    WallpaperCrossfader {{
        id: cfBackdrop
        width: 320
        height: 180
        source: "file://{wp_a}"
        enableTransitions: true
        transitionType: "wallfx"
        transitionBaseDuration: 600
        sourceSize: Qt.size(320, 180)
    }}

    // Simulates Background WallpaperCrossfader inheriting Qt's QSB reflection cache
    WallpaperCrossfader {{
        id: cfDesktop
        anchors.fill: parent
        source: "file://{wp_a}"
        enableTransitions: true
        transitionType: "wallfx"
        transitionBaseDuration: 1800
        sourceSize: Qt.size(640, 360)
    }}

    TestCase {{
        id: test
        when: false
        optional: true

        function check(cond, msg) {{
            win.checks++
            if (!cond) {{
                throw new Error(msg
                    + " | backdrop=" + JSON.stringify(cfBackdrop.renderState())
                    + " | desktop=" + JSON.stringify(cfDesktop.renderState()))
            }}
        }}

        function waitSettled(cf, targetPath) {{
            tryVerify(() => !cf.transitionBusy && cf.ready
                && String(cf.renderState().displayedSource).endsWith(targetPath), 6000)
            check(!cf.transitionBusy && String(cf.renderState().displayedSource).endsWith(targetPath),
                  "did not settle on " + targetPath)
        }}

        function grab(item, label) {{
            const prev = win.captures
            check(item.grabToImage(res => {{
                check(res && res.saveToFile({json.dumps(str(tmp))} + "/" + label + ".png"), "save failed " + label)
                win.captures++
            }}), "grabToImage rejected " + label)
            tryVerify(() => win.captures > prev, 4000)
            check(win.captures > prev, "grabToImage timeout " + label)
        }}

        function shaderNode(cf) {{
            return cf.children.find(c => c.samplerFromIndex !== undefined)
        }}

        function runChecks() {{
            try {{
                Quickshell.watchFiles = false
                tryCompare(Config, "ready", true, 5000)
                Config.blockWrites = true

                const db = Object.assign({{}}, Wallpapers.favouritesDb)
                db[{json.dumps(str(wp_b))}] = true
                db[{json.dumps(str(wp_c))}] = true
                Wallpapers.favouritesDb = db

                waitSettled(cfBackdrop, "/a.png")
                waitSettled(cfDesktop, "/a.png")

                const mode = Quickshell.env("TEST_BACKEND_MODE")
                if (mode === "software") {{
                    cfDesktop.source = "file://{wp_b}"
                    waitSettled(cfDesktop, "/b.png")
                    const stSw = cfDesktop.renderState()
                    check(stSw.shaderFallbackCount >= 1 && stSw.lastShaderFallback === "software_renderer",
                          "expected software_renderer fallback")
                    console.info("WALLFX_OUTLINE_RUNTIME_SW_PASS", win.checks, JSON.stringify(stSw))
                    Qt.quit()
                    return
                }}

                // 1. Switch BOTH instances to favourite wp_b with wallfx Outline maps
                cfBackdrop.source = "file://{wp_b}"
                cfDesktop.source = "file://{wp_b}"

                const deskShader = shaderNode(cfDesktop)
                check(deskShader !== undefined, "missing desktop ShaderEffect")

                // Capture mid-transition outline frame once wallfx shader is actively presented
                tryVerify(() => cfDesktop._shaderRenderActive && deskShader.progress >= 0.42, 6000)
                check(cfDesktop.renderState().shader === "wallfx", "expected wallfx shader on favourite")
                check(cfDesktop._wallfxMode > 0.5, "expected perfil modeId=1 on baked favourite")
                grab(cfDesktop, "outline_mid")

                waitSettled(cfBackdrop, "/b.png")
                waitSettled(cfDesktop, "/b.png")
                const st1 = cfDesktop.renderState()
                const stB1 = cfBackdrop.renderState()
                check(stB1.shaderSuccessCount >= 1 && stB1.shaderFallbackCount === 0,
                      "backdrop wallfx failed")
                check(st1.shaderSuccessCount >= 1 && st1.shaderFallbackCount === 0 && st1.lastShaderFallback === "",
                      "desktop wallfx fell back instead of presenting")

                // 2. Second consecutive favourite wallfx switch (reused ShaderEffect)
                cfDesktop.transitionBaseDuration = 350
                cfDesktop.source = "file://{wp_c}"
                waitSettled(cfDesktop, "/c.png")
                const st2 = cfDesktop.renderState()
                check(st2.shaderSuccessCount >= 2 && st2.shaderFallbackCount === 0,
                      "second consecutive wallfx switch failed")

                // 3. Non-favourite under wallfx falls back immediately to alisMelt shader
                cfDesktop.source = "file://{wp_nonfav}"
                tryVerify(() => cfDesktop._shaderRenderActive, 5000)
                check(cfDesktop.renderState().shader === "alisMelt", "expected alisMelt on non-favourite")
                waitSettled(cfDesktop, "/nonfav.png")
                const st3 = cfDesktop.renderState()
                check(st3.shaderSuccessCount >= 3 && st3.shaderFallbackCount === 0,
                      "non-favourite alisMelt transition failed")

                // 4. Missing/unavailable QSB must still detect ShaderEffect.Error and recover cleanly
                deskShader.fragmentShader = Qt.binding(() =>
                    cfDesktop._activeShader !== "" ? "file://{tmp}/unavailable.frag.qsb" : "")
                cfDesktop.source = "file://{wp_b}"
                waitSettled(cfDesktop, "/b.png")
                const stErr = cfDesktop.renderState()
                check(stErr.shaderFallbackCount >= 1 && stErr.lastShaderFallback === "shader_compile_error",
                      "missing QSB did not fall back with shader_compile_error")

                console.info("WALLFX_OUTLINE_RUNTIME_GL_PASS", win.checks, win.captures, JSON.stringify(stErr))
            }} catch (e) {{
                console.error("WALLFX_OUTLINE_RUNTIME_FAIL", e.message, e.stack)
            }}
            Qt.quit()
        }}
    }}

    Timer {{
        interval: 80
        running: true
        onTriggered: test.runChecks()
    }}
}}
"""


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-wallfx-outline-test-") as tmp_str:
        tmp = Path(tmp_str)
        for item in ("modules", "services", "translations", "assets", "scripts", "GlobalStates.qml", "qmldir", "defaults"):
            src = ROOT / item
            if src.exists():
                (tmp / item).symlink_to(src)

        wp_a = tmp / "a.png"
        wp_b = tmp / "b.png"
        wp_c = tmp / "c.png"
        wp_nonfav = tmp / "nonfav.png"
        _write_solid_png(wp_a, 640, 360, (220, 42, 42))
        _write_solid_png(wp_b, 640, 360, (40, 82, 220))
        _write_solid_png(wp_c, 640, 360, (38, 196, 92))
        _write_solid_png(wp_nonfav, 640, 360, (225, 200, 40))

        cache_dir = tmp / "cache"
        state_dir = tmp / "state"
        config_dir = tmp / "config" / "alis"
        config_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["background"]["transition"]["type"] = "wallfx"
        cfg["background"]["transition"]["enable"] = True
        cfg["performance"]["reduceAnimations"] = False
        (config_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        _seed_perfil_maps(cache_dir, wp_b)
        _seed_perfil_maps(cache_dir, wp_c)
        fav_file = state_dir / "alis-framework" / "alis" / "wallpaper-selector" / "favourites.json"
        fav_file.parent.mkdir(parents=True, exist_ok=True)
        fav_file.write_text(json.dumps({str(wp_b): True, str(wp_c): True}), encoding="utf-8")

        (tmp / "shell.qml").write_text(_build_shell_qml(wp_a, wp_b, wp_c, wp_nonfav, tmp), encoding="utf-8")

        with private_wayland(tmp) as wl_env:
            if wl_env is None:
                print("SKIP: virtual Wayland unavailable")
                return 0

            run_env = dict(
                wl_env,
                XDG_CACHE_HOME=str(cache_dir),
                XDG_STATE_HOME=str(state_dir),
                QSG_RHI_BACKEND="opengl",
                TEST_BACKEND_MODE="opengl",
            )
            res_gl = run_qs(tmp, run_env, timeout=35)
            if res_gl.returncode != 0 or "WALLFX_OUTLINE_RUNTIME_GL_PASS" not in res_gl.stdout:
                print(res_gl.stdout)
                raise AssertionError(f"OpenGL wallfx outline test failed (exit={res_gl.returncode})")

            mid_png = tmp / "outline_mid.png"
            left = _sample_rgb(mid_png, 80, 180)
            seam = _sample_rgb(mid_png, 320, 180)
            right = _sample_rgb(mid_png, 560, 180)
            # Inside (left) must show incoming blue wallpaper, outside (right) outgoing red wallpaper,
            # and the contour seam (center) must differ visually from both (ink stroke mixed over edge).
            assert left[2] > left[0] + 60, f"Expected inside mask to reveal incoming blue, got left={left}"
            assert right[0] > right[2] + 40, f"Expected outside region to retain outgoing red, got right={right}"
            assert seam != left and seam != right, f"Expected contour seam ink to differ from left/right: seam={seam} left={left} right={right}"

            sw_env = dict(run_env, QT_QUICK_BACKEND="software", TEST_BACKEND_MODE="software")
            res_sw = run_qs(tmp, sw_env, timeout=25)
            if res_sw.returncode != 0 or "WALLFX_OUTLINE_RUNTIME_SW_PASS" not in res_sw.stdout:
                print(res_sw.stdout)
                raise AssertionError(f"Software fallback test failed (exit={res_sw.returncode})")

        print(f"WALLFX_OUTLINE_RUNTIME_PASS: GL outline pixels verified (left={left}, seam={seam}, right={right}) + software fallback verified")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
