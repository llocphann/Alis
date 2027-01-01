#!/usr/bin/env python3
"""Silent pixel-readback runtime test verifying Workspace Overview <-> Desktop wallpaper sync.

Covers horizontal/vertical flips (global & per-wallpaper override precedence),
blurred Overview parity, zoom+pan cropping, fillMode: fit letterboxing,
tile repetition, live WallpaperGrade shader parity (in OpenGL), and
clearOverride / restart restoration.

Runs 100% silently in both:
  1) Direct headless offscreen mode (`env -u WAYLAND_DISPLAY -u DISPLAY python3 ...`)
  2) Virtual Wayland + OpenGL (`env -u WAYLAND_DISPLAY -u DISPLAY python3 scripts/native_test_session.py -- python3 ...`)
"""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

from PySide6.QtGui import QColor, QImage, QPainter

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import run_qs  # noqa: E402


def _make_quad_png(path: Path, w: int = 320, h: int = 180) -> None:
    """Create asymmetric 4-quadrant PNG: TL=RED, TR=BLUE, BL=GREEN, BR=YELLOW."""
    img = QImage(w, h, QImage.Format.Format_RGB32)
    p = QPainter(img)
    p.fillRect(0, 0, w // 2, h // 2, QColor(239, 40, 40))           # TL: RED
    p.fillRect(w // 2, 0, w - w // 2, h // 2, QColor(40, 80, 239))   # TR: BLUE
    p.fillRect(0, h // 2, w // 2, h - h // 2, QColor(40, 207, 60))   # BL: GREEN
    p.fillRect(w // 2, h // 2, w - w // 2, h - h // 2, QColor(239, 239, 40))  # BR: YELLOW
    p.end()
    assert img.save(str(path), "PNG")


def _make_portrait_fit_png(path: Path, w: int = 120, h: int = 360) -> None:
    """Create narrow portrait CYAN image to verify Fit letterboxing."""
    img = QImage(w, h, QImage.Format.Format_RGB32)
    img.fill(QColor(30, 220, 220))
    assert img.save(str(path), "PNG")


def _make_tile_png(path: Path, w: int = 1280, h: int = 720) -> None:
    """Create large asymmetric 4-quadrant image for Tile mode (scales to 0.4x screen -> 2.5x2.5 grid)."""
    _make_quad_png(path, w=w, h=h)


def _rgb(png_path: Path, x: int, y: int) -> tuple[int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load {png_path}"
    c = im.pixelColor(max(0, min(im.width() - 1, x)), max(0, min(im.height() - 1, y)))
    return (c.red(), c.green(), c.blue())


def _sample_quadrants(png_path: Path) -> tuple[tuple[int, int, int], tuple[int, int, int], tuple[int, int, int], tuple[int, int, int]]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load {png_path}"
    w, h = im.width(), im.height()
    return (
        _rgb(png_path, w // 4, h // 4),
        _rgb(png_path, (w * 3) // 4, h // 4),
        _rgb(png_path, w // 4, (h * 3) // 4),
        _rgb(png_path, (w * 3) // 4, (h * 3) // 4),
    )


def _classify(rgb: tuple[int, int, int]) -> str:
    r, g, b = rgb
    if r > g + 70 and r > b + 70:
        return "RED"
    if b > r + 70 and b > g + 45:
        return "BLUE"
    if g > r + 70 and g > b + 45:
        return "GREEN"
    if r > b + 70 and g > b + 70 and abs(r - g) < 55:
        return "YELLOW"
    if g > r + 70 and b > r + 70:
        return "CYAN"
    return f"OTHER({r},{g},{b})"


def _assert_quads(png_path: Path, expected: tuple[str, str, str, str], label: str) -> None:
    quads = _sample_quadrants(png_path)
    actual = tuple(_classify(c) for c in quads)
    assert actual == expected, f"{label}: expected quadrants {expected}, got {actual} (raw RGB={quads})"


def _build_main_qml(quad_wp: Path, fit_wp: Path, tile_wp: Path, cap_dir: Path) -> str:
    return f"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.overview
import qs.services

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int captures: 0

    Window {{
        id: hostWin
        visible: true
        width: 1200
        height: 420
        color: "#101418"

        OverviewNiriWidget {{
            id: ov
            x: 20
            y: 20
            width: 1120
            height: 280
            panelWindow: hostWin
            embeddedSurface: true
            taskViewMode: true
            presentationActive: true
        }}
    }}

    TestCase {{
        id: tc
        when: false
        optional: true

        function check(ok, msg) {{
            if (!ok) throw new Error(msg)
        }}

        function findImage(rootItem, name) {{
            return findChild(rootItem, name)
        }}

        function findActiveSlot() {{
            const stack = [ov]
            while (stack.length > 0) {{
                const n = stack.pop()
                if (!n) continue
                if (n.hasOwnProperty("workspaceObj") && n.workspaceObj && n.workspaceObj.is_active)
                    return n
                const kids = n.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }}
            return null
        }}

        function waitImgReady(wpPath) {{
            const img = findImage(ov, "overviewSharedWallpaperImage")
            check(img, "missing overviewSharedWallpaperImage")
            tryVerify(() => img.status === Image.Ready && String(ov.wallpaperPath).indexOf(wpPath) >= 0, 5000)
        }}

        function settleAndGrab(slot, label) {{
            wait(160)
            const before = root.captures
            check(slot.grabToImage(res => {{
                res.saveToFile("{cap_dir}/" + label + ".png")
                root.captures++
            }}), "grabToImage rejected for " + label)
            tryVerify(() => root.captures > before, 5000)
        }}

        function runAll() {{
            try {{
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)

                const outName = hostWin.screen ? hostWin.screen.name : ""
                NiriService.outputs = ({{
                    [outName]: {{ logical: {{ width: 1920, height: 1080, scale: 1.0 }} }}
                }})
                NiriService.allWorkspaces = [
                    {{ id: 101, idx: 1, output: outName, is_active: true, is_focused: true }},
                    {{ id: 102, idx: 2, output: outName, is_active: false, is_focused: false }},
                    {{ id: 103, idx: 3, output: outName, is_active: false, is_focused: false }}
                ]

                Config.setNestedValues({{
                    "bar.weather.enable": false,
                    "performance.lowPower": false,
                    "overview.backgroundDim": 0,
                    "overview.backgroundBlurEnable": false,
                    "overview.showWorkspaceNumbers": false,
                    "background.perWallpaperOverrides.enable": true,
                    "background.wallpaperPath": "{quad_wp}",
                    "background.fillMode": "fill",
                    "background.transform.flipH": false,
                    "background.transform.flipV": false,
                    "background.pan.x": 0.0,
                    "background.pan.y": 0.0,
                    "background.pan.zoom": 1.0
                }})
                WallpaperOverrides.clearAll()
                waitImgReady("split.png")

                const slot = findActiveSlot()
                check(slot, "failed to locate active workspace slot")

                // 1. Neutral baseline
                settleAndGrab(slot, "neutral")

                // 2. Global flipH = true
                Config.setNestedValue("background.transform.flipH", true)
                tryCompare(ov, "wallpaperFlipH", true, 2000)
                settleAndGrab(slot, "global_fliph")

                // 3. Per-wallpaper override takes precedence over global AND updates live!
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: false, flipV: true }})
                tryVerify(() => ov.wallpaperFlipH === false && ov.wallpaperFlipV === true, 2000)
                settleAndGrab(slot, "override_flipv")

                // 4. Both flipH + flipV true via override
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: true }})
                tryVerify(() => ov.wallpaperFlipH === true && ov.wallpaperFlipV === true, 2000)
                settleAndGrab(slot, "override_fliphv")

                // 5. Blur enabled + flipH = true keeps flipped orientation
                Config.setNestedValue("overview.backgroundBlurEnable", true)
                Config.setNestedValue("overview.backgroundBlurRadius", 16)
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: false }})
                tryVerify(() => ov.wallpaperFlipH && !ov.wallpaperFlipV && (ov.GraphicsInfo.api === GraphicsInfo.Software || ov._useOverviewWallpaperBlur), 2000)
                settleAndGrab(slot, "blur_fliph")
                Config.setNestedValue("overview.backgroundBlurEnable", false)
                tryCompare(ov, "_useOverviewWallpaperBlur", false, 2000)

                // 6. Zoom 2.0x + Pan (-1.0, 0.0) -> right half of split.png fills viewport (BLUE/YELLOW)
                WallpaperOverrides.setOverride("{quad_wp}", {{
                    flipH: false,
                    flipV: false,
                    pan: {{ x: -1.0, y: 0.0, zoom: 2.0 }}
                }})
                tryVerify(() => ov.wallpaperHasPan && ov._wallpaperDims && ov._wallpaperDims.width > 0, 5000)
                settleAndGrab(slot, "pan_right_half")

                // 7. fillMode: "fit" on tall portrait image -> center cyan, left/right dark letterbox
                Config.setNestedValue("background.wallpaperPath", "{fit_wp}")
                WallpaperOverrides.setOverride("{fit_wp}", {{ fillMode: "fit", flipH: false, flipV: false }})
                waitImgReady("portrait_fit.png")
                tryCompare(ov, "wallpaperFillMode", "fit", 2000)
                settleAndGrab(slot, "fit_letterbox")

                // 8. fillMode: "tile" on 1280x720 image -> tiled 2.5x2.5 grid matching Desktop
                Config.setNestedValue("background.wallpaperPath", "{tile_wp}")
                WallpaperOverrides.setOverride("{tile_wp}", {{ fillMode: "tile", flipH: false, flipV: false }})
                waitImgReady("tile_quad.png")
                tryVerify(() => ov.wallpaperFillMode === "tile" && ov._wallpaperDims && ov._wallpaperDims.width === 1280, 5000)
                settleAndGrab(slot, "tile_grid")

                // 9. Live WallpaperGrade grading parity (active whenever backend is not Software)
                Config.setNestedValue("background.wallpaperPath", "{quad_wp}")
                WallpaperOverrides.setOverride("{quad_wp}", {{
                    fillMode: "fill",
                    pan: {{ x: 0.0, y: 0.0, zoom: 1.0 }},
                    flipH: false,
                    flipV: false,
                    grading: {{ brightness: 0.0, saturation: 0.0 }}
                }})
                waitImgReady("split.png")
                tryVerify(() => !ov.wallpaperHasPan && ov.wallpaperHasActiveGrading, 3000)
                if (ov.wallpaperGradeShaderAllowed) {{
                    settleAndGrab(slot, "grade_gray")
                    WallpaperOverrides.setOverride("{quad_wp}", {{
                        grading: {{ brightness: 0.35, saturation: 1.0 }}
                    }})
                    tryVerify(() => Math.abs(ov.wallpaperGradeBrightness - 0.35) < 0.01, 2000)
                    settleAndGrab(slot, "grade_bright")
                }} else {{
                    console.info("OVERVIEW_SYNC_GRADING_SKIPPED_SOFTWARE")
                }}

                // 10. clearOverride restores global background.transform.flipH = true, then clearing global restores neutral
                WallpaperOverrides.clearOverride("{quad_wp}")
                tryVerify(() => ov.wallpaperFlipH === true && ov.wallpaperFlipV === false && !ov.wallpaperHasActiveGrading, 2000)
                settleAndGrab(slot, "after_clear_override")

                Config.setNestedValue("background.transform.flipH", false)
                tryCompare(ov, "wallpaperFlipH", false, 2000)
                settleAndGrab(slot, "after_global_reset")

                // Leave a persisted override for restart check
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: true }})
                WallpaperOverrides.flushSave()
                wait(80)

                console.info("OVERVIEW_WALLPAPER_SYNC_PASS", ov.GraphicsInfo.api === GraphicsInfo.Software ? "software" : "rhi")
                Qt.quit()
            }} catch (e) {{
                console.error("OVERVIEW_WALLPAPER_SYNC_FAIL", e && e.stack ? e.stack : String(e))
                Qt.exit(1)
            }}
        }}

        Timer {{
            interval: 60
            running: true
            repeat: false
            onTriggered: tc.runAll()
        }}
    }}
}}
"""


def _build_restart_qml(quad_wp: Path, cap_dir: Path) -> str:
    return f"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.overview
import qs.services

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int captures: 0

    Window {{
        id: hostWin
        visible: true
        width: 1200
        height: 420
        color: "#101418"

        OverviewNiriWidget {{
            id: ov
            x: 20
            y: 20
            width: 1120
            height: 280
            panelWindow: hostWin
            embeddedSurface: true
            taskViewMode: true
            presentationActive: true
        }}
    }}

    TestCase {{
        id: tc
        when: false
        optional: true

        function check(ok, msg) {{
            if (!ok) throw new Error(msg)
        }}

        function findActiveSlot() {{
            const stack = [ov]
            while (stack.length > 0) {{
                const n = stack.pop()
                if (!n) continue
                if (n.hasOwnProperty("workspaceObj") && n.workspaceObj && n.workspaceObj.is_active)
                    return n
                const kids = n.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }}
            return null
        }}

        function runRestart() {{
            try {{
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)

                const outName = hostWin.screen ? hostWin.screen.name : ""
                NiriService.outputs = ({{
                    [outName]: {{ logical: {{ width: 1920, height: 1080, scale: 1.0 }} }}
                }})
                NiriService.allWorkspaces = [
                    {{ id: 101, idx: 1, output: outName, is_active: true, is_focused: true }},
                    {{ id: 102, idx: 2, output: outName, is_active: false, is_focused: false }}
                ]

                const img = findChild(ov, "overviewSharedWallpaperImage")
                check(img, "missing overviewSharedWallpaperImage")
                tryVerify(() => img.status === Image.Ready && String(ov.wallpaperPath).indexOf("split.png") >= 0, 5000)
                tryVerify(() => ov.wallpaperFlipH === true && ov.wallpaperFlipV === true, 3000)

                const slot = findActiveSlot()
                check(slot, "missing active slot after restart")
                wait(160)
                check(slot.grabToImage(res => {{
                    res.saveToFile("{cap_dir}/restart_fliphv.png")
                    root.captures++
                }}), "restart grabToImage rejected")
                tryVerify(() => root.captures >= 1, 5000)

                WallpaperOverrides.clearOverride("{quad_wp}")
                WallpaperOverrides.flushSave()
                tryVerify(() => ov.wallpaperFlipH === false && ov.wallpaperFlipV === false, 2000)
                wait(160)
                check(slot.grabToImage(res => {{
                    res.saveToFile("{cap_dir}/restart_cleared.png")
                    root.captures++
                }}), "restart clear grabToImage rejected")
                tryVerify(() => root.captures >= 2, 5000)

                console.info("OVERVIEW_WALLPAPER_RESTART_PASS")
                Qt.quit()
            }} catch (e) {{
                console.error("OVERVIEW_WALLPAPER_SYNC_FAIL", e && e.stack ? e.stack : String(e))
                Qt.exit(1)
            }}
        }}

        Timer {{
            interval: 60
            running: true
            repeat: false
            onTriggered: tc.runRestart()
        }}
    }}
}}
"""


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-ov-wp-sync-") as td:
        tmp = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (tmp / entry).symlink_to(ROOT / entry)

        wp_dir = tmp / "wallpapers"
        wp_dir.mkdir()
        quad_wp = wp_dir / "split.png"
        fit_wp = wp_dir / "portrait_fit.png"
        tile_wp = wp_dir / "tile_quad.png"
        _make_quad_png(quad_wp, 320, 180)
        _make_portrait_fit_png(fit_wp, 120, 360)
        _make_tile_png(tile_wp, 1280, 720)

        cap_dir = tmp / "captures"
        cap_dir.mkdir()

        cfg_dir = tmp / "config/alis"
        cfg_fw_dir = tmp / "config/alis-framework/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg_fw_dir.mkdir(parents=True, exist_ok=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["panelFamily"] = "abyss"
        data["performance"] = data.get("performance", {})
        data["performance"]["lowPower"] = False
        data["bar"] = data.get("bar", {})
        data["bar"]["weather"] = {"enable": False}
        data["background"]["wallpaperPath"] = str(quad_wp)
        data["background"]["transition"]["enable"] = False
        data["background"]["effects"]["enableBlur"] = False
        data["background"]["effects"]["dim"] = 0
        data["background"]["effects"]["dynamicDim"] = 0
        data["overview"]["backgroundDim"] = 0
        data["overview"]["backgroundBlurEnable"] = False
        data["overview"]["showWorkspaceNumbers"] = False
        cfg_payload = json.dumps(data)
        (cfg_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
        (cfg_fw_dir / "config.json").write_text(cfg_payload, encoding="utf-8")

        env = dict(os.environ)
        has_virtual_wl = bool(env.get("ALIS_TEST_WAYLAND_SOCKET")) and bool(env.get("WAYLAND_DISPLAY"))
        env.pop("QT_QUICK_BACKEND", None)
        if has_virtual_wl:
            env["QT_QPA_PLATFORM"] = "wayland"
            env["QSG_RHI_BACKEND"] = "opengl"
        else:
            env["QT_QPA_PLATFORM"] = "offscreen"

        (tmp / "shell.qml").write_text(_build_main_qml(quad_wp, fit_wp, tile_wp, cap_dir), encoding="utf-8")
        res1 = run_qs(tmp, env, timeout=45)
        if res1.returncode or "OVERVIEW_WALLPAPER_SYNC_PASS" not in res1.stdout or any(
            err in res1.stdout for err in ("OVERVIEW_WALLPAPER_SYNC_FAIL", "ReferenceError:", "TypeError:", "Binding loop")
        ):
            print(f"MAIN RUN FAILED (rc={res1.returncode}):\n", res1.stdout)
            return 1

        # Verify pixel readbacks
        _assert_quads(cap_dir / "neutral.png", ("RED", "BLUE", "GREEN", "YELLOW"), "neutral")
        _assert_quads(cap_dir / "global_fliph.png", ("BLUE", "RED", "YELLOW", "GREEN"), "global_fliph")
        _assert_quads(cap_dir / "override_flipv.png", ("GREEN", "YELLOW", "RED", "BLUE"), "override_flipv")
        _assert_quads(cap_dir / "override_fliphv.png", ("YELLOW", "GREEN", "BLUE", "RED"), "override_fliphv")

        # Blurred + flipH orientation check (when blur is active in RHI OpenGL; skipped in Software)
        if not has_virtual_wl and "OVERVIEW_SYNC_GRADING_SKIPPED_SOFTWARE" in res1.stdout:
            _assert_quads(cap_dir / "blur_fliph.png", ("BLUE", "RED", "YELLOW", "GREEN"), "software_no_blur_fliph")
        else:
            blur_tl, blur_tr, _, _ = _sample_quadrants(cap_dir / "blur_fliph.png")
            assert blur_tl[2] > blur_tl[0] + 60, f"blur_fliph TL expected blue-dominant, got {blur_tl}"
            assert blur_tr[0] > blur_tr[2] + 60, f"blur_fliph TR expected red-dominant, got {blur_tr}"

        # Zoom 2.0x + Pan (-1.0, 0.0): right half (BLUE/YELLOW) fills entire preview
        _assert_quads(cap_dir / "pan_right_half.png", ("BLUE", "BLUE", "YELLOW", "YELLOW"), "pan_right_half")

        # Fit letterbox: center is CYAN, left/right edges at y=h/2 are dark background (not cyan)
        im_fit = QImage(str(cap_dir / "fit_letterbox.png"))
        fw, fh = im_fit.width(), im_fit.height()
        fit_center = _classify(_rgb(cap_dir / "fit_letterbox.png", fw // 2, fh // 2))
        fit_left = _rgb(cap_dir / "fit_letterbox.png", 6, fh // 2)
        fit_right = _rgb(cap_dir / "fit_letterbox.png", fw - 7, fh // 2)
        assert fit_center == "CYAN", f"fit_letterbox center expected CYAN, got {fit_center}"
        assert max(fit_left) < 75 and max(fit_right) < 75, f"fit_letterbox edges not letterboxed: L={fit_left}, R={fit_right}"

        # Tile 2.5x2.5 grid check (Tile 0: 0..0.4, Tile 1: 0.4..0.8)
        im_tile = QImage(str(cap_dir / "tile_grid.png"))
        tw, th = im_tile.width(), im_tile.height()
        assert _classify(_rgb(cap_dir / "tile_grid.png", int(tw * 0.10), int(th * 0.10))) == "RED", "tile(0,0) TL not RED"
        assert _classify(_rgb(cap_dir / "tile_grid.png", int(tw * 0.30), int(th * 0.10))) == "BLUE", "tile(0,0) TR not BLUE"
        assert _classify(_rgb(cap_dir / "tile_grid.png", int(tw * 0.50), int(th * 0.10))) == "RED", "tile(1,0) TL did not repeat horizontally"
        assert _classify(_rgb(cap_dir / "tile_grid.png", int(tw * 0.10), int(th * 0.50))) == "RED", "tile(0,1) TL did not repeat vertically"

        # Grading check (guaranteed in OpenGL / virtual Wayland)
        if "OVERVIEW_SYNC_GRADING_SKIPPED_SOFTWARE" not in res1.stdout:
            gray_rgb = _rgb(cap_dir / "grade_gray.png", fw // 4, fh // 4)
            assert sum(gray_rgb) > 60, f"grade_gray unexpectedly rendered black: {gray_rgb}"
            assert max(gray_rgb) - min(gray_rgb) <= 10, f"grade_gray saturation=0.0 not grayscale: {gray_rgb}"
            bright_tr = _rgb(cap_dir / "grade_bright.png", (fw * 3) // 4, fh // 4)
            neutral_tr = _sample_quadrants(cap_dir / "neutral.png")[1]
            assert sum(bright_tr) > sum(neutral_tr) + 60, f"grade_bright did not brighten TR: {neutral_tr} -> {bright_tr}"
        elif has_virtual_wl:
            print("ERROR: grading shader unexpectedly skipped under virtual Wayland OpenGL")
            return 1

        _assert_quads(cap_dir / "after_clear_override.png", ("BLUE", "RED", "YELLOW", "GREEN"), "after_clear_override")
        _assert_quads(cap_dir / "after_global_reset.png", ("RED", "BLUE", "GREEN", "YELLOW"), "after_global_reset")

        # Restart persistence + clear check
        (tmp / "shell.qml").write_text(_build_restart_qml(quad_wp, cap_dir), encoding="utf-8")
        res2 = run_qs(tmp, env, timeout=35)
        if res2.returncode or "OVERVIEW_WALLPAPER_RESTART_PASS" not in res2.stdout or any(
            err in res2.stdout for err in ("OVERVIEW_WALLPAPER_SYNC_FAIL", "ReferenceError:", "TypeError:", "Binding loop")
        ):
            print("RESTART RUN FAILED:\n", res2.stdout)
            return 1

        _assert_quads(cap_dir / "restart_fliphv.png", ("YELLOW", "GREEN", "BLUE", "RED"), "restart_fliphv")
        _assert_quads(cap_dir / "restart_cleared.png", ("RED", "BLUE", "GREEN", "YELLOW"), "restart_cleared")

        mode_tag = "virtual-wayland-gl" if has_virtual_wl else "offscreen"
        print(f"OVERVIEW_WALLPAPER_SYNC_ALL_PASS ({mode_tag})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
