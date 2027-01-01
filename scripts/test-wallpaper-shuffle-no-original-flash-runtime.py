#!/usr/bin/env python3
"""Silent OpenGL GPU pixel-verification suite ensuring wallpaper shuffle and
direct wallpaper switching NEVER flash the outgoing wallpaper's original
ungraded or unflipped pixels before or during transitions.

Covers:
  1. Manual shuffle (`Wallpapers.randomFromCurrentFolder`) with `randomizeEffects: true`
     across `alisMelt`, `crossfade`, and `wallfx` (Favourite contagion transition).
  2. Per-wallpaper override A (grayscale + flipH) switching to neutral Wallpaper B
     (`randomizeEffects: false`), restoring strict 0-FBO bypass once settled.
  3. Rapid back-to-back wallpaper switches converging cleanly with zero stuck freeze state.
"""
from __future__ import annotations

import json
import sys
import tempfile
from pathlib import Path

from PySide6.QtGui import QColor, QImage, QPainter

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402


def _make_red_cyan_split_png(path: Path, w: int = 640, h: int = 360) -> None:
    """Left half vivid dark red (luma ~66), right half vivid bright cyan (luma ~178).
    When grayscale (sat=0) + flipH=true: LEFT is bright gray (~170), RIGHT is dark gray (~60).
    If grading drops or flipH resets even for 1 frame, pixels fail immediately."""
    img = QImage(w, h, QImage.Format.Format_RGB32)
    p = QPainter(img)
    p.fillRect(0, 0, w // 2, h, QColor(220, 25, 25))
    p.fillRect(w // 2, 0, w - w // 2, h, QColor(50, 210, 245))
    p.end()
    assert img.save(str(path), "PNG")


def _make_solid_png(path: Path, color: QColor, w: int = 640, h: int = 360) -> None:
    img = QImage(w, h, QImage.Format.Format_RGB32)
    img.fill(color)
    assert img.save(str(path), "PNG")


def _rgb(png_path: Path, x: int, y: int) -> tuple[int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load captured frame: {png_path}"
    c = im.pixelColor(max(0, min(im.width() - 1, x)), max(0, min(im.height() - 1, y)))
    return (c.red(), c.green(), c.blue())


def _luma(rgb: tuple[int, int, int]) -> float:
    return 0.2126 * rgb[0] + 0.7152 * rgb[1] + 0.0722 * rgb[2]


def _assert_never_ungraded_or_unflipped_a(png_path: Path, label: str) -> None:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Missing frame {png_path}"
    w, h = im.width(), im.height()
    left = _rgb(png_path, w // 4, h // 2)
    right = _rgb(png_path, (w * 3) // 4, h // 2)

    # Raw red half (ungraded A left: R-G=195, R-B=195) or raw cyan half (ungraded A right: B-R=195, G-R=160)
    # must NEVER appear! Solid green B under any GradingRandomizer profile cannot reach these chroma spreads.
    for side_name, rgb in (("left", left), ("right", right)):
        is_raw_red = (rgb[0] - rgb[1] > 90) and (rgb[0] - rgb[2] > 90)
        is_raw_cyan = (rgb[2] - rgb[0] > 100) and (rgb[1] - rgb[0] > 80)
        assert not (is_raw_red or is_raw_cyan), (
            f"[{label}] FLASHED original ungraded A on {side_name}: rgb={rgb}"
        )

    # Unflipped grayscale A would make LEFT dark (~60) and RIGHT bright (~170).
    # Solid green B has uniform luma across left & right (~160 both sides).
    # So right being significantly brighter than left proves unflipped A flashed!
    l_luma = _luma(left)
    r_luma = _luma(right)
    assert not (r_luma > l_luma + 35 and l_luma < 110), (
        f"[{label}] FLASHED unflipped A (left dark / right bright): left={left} ({l_luma:.1f}), right={right} ({r_luma:.1f})"
    )


def _assert_initial_graded_flipped_a(png_path: Path, label: str) -> None:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Missing baseline frame {png_path}"
    w, h = im.width(), im.height()
    left = _rgb(png_path, w // 4, h // 2)
    right = _rgb(png_path, (w * 3) // 4, h // 2)
    assert max(left) - min(left) <= 10 and max(right) - min(right) <= 10, (
        f"[{label}] initial baseline not grayscale: left={left} right={right}"
    )
    assert _luma(left) > 135 and _luma(right) < 100 and _luma(left) > _luma(right) + 50, (
        f"[{label}] initial baseline not flipH=true grayscale: left={left} right={right}"
    )


def _build_qml(wp_a: Path, wp_b: Path, wp_c: Path, shuffle_dir: Path, multi_dir: Path, fav_file: Path, cap_dir: Path) -> str:
    return f"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.background
import qs.services

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int captures: 0

    Background {{ id: background }}

    TestCase {{
        id: tc
        when: false
        optional: true

        function check(ok, msg) {{
            if (!ok) throw new Error(msg)
        }}

        function grab(item, label) {{
            const before = root.captures
            check(item.grabToImage(res => {{
                res.saveToFile("{cap_dir}/" + label + ".png")
                root.captures++
            }}), "grabToImage rejected for " + label)
            tryVerify(() => root.captures > before, 4000)
        }}

        function sampleHandoffFrames(desktopStage, wall, tag) {{
            // Sample across async selectProc + image decode + wallfx resolve + shader prime + early transition
            for (const ms of [8, 20, 25, 35, 50, 75]) {{
                wait(ms)
                grab(desktopStage, tag + "_s" + ms)
            }}
        }}

        function runAll() {{
            try {{
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)
                GlobalStates.deferredPanelsReady = true

                const variants = qtest_results.findChild(background, "desktopBackgroundOutputs")
                check(variants, "missing desktopBackgroundOutputs")
                tryVerify(() => variants.instances.length > 0, 4000)
                const win = variants.instances[0]
                const desktopStage = findChild(win.contentItem, "backgroundDesktopStage")
                const gradedHost = findChild(win.contentItem, "desktopWallpaperGradedHost")
                const wall = findChild(win.contentItem, "desktopWallpaper")
                check(desktopStage && gradedHost && wall, "missing Background internals")

                tryVerify(() => win.wallpaperPath === "{wp_a}" && wall.ready && !wall.transitionBusy, 4000)
                wait(120)

                // Mark wp_b as Favourite for Test 1c (`wallfx`)
                Wallpapers.favouritesDb = ({{ "{wp_b}": true }})
                Wallpapers.favouritesRevision++

                // ── Test 1: Manual Shuffle with randomizeEffects=true across alisMelt, crossfade, wallfx ──
                for (const tType of ["alisMelt", "crossfade", "wallfx"]) {{
                    WallpaperOverrides.clearAll()
                    Config.setNestedValues({{
                        "background.transition.enable": true,
                        "background.transition.type": tType,
                        "background.transition.duration": 750,
                        "background.autoWallpaper.enable": true,
                        "background.autoWallpaper.source": "custom",
                        "background.autoWallpaper.folder": "{shuffle_dir}",
                        "background.autoWallpaper.generateColors": false,
                        "background.autoWallpaper.randomizeEffects": true,
                        "background.wallpaperPath": "{wp_a}",
                        "background.transform.flipH": true,
                        "background.transform.flipV": false,
                        "background.grading.brightness": 0.0,
                        "background.grading.contrast": 1.0,
                        "background.grading.saturation": 0.0,
                        "background.grading.hue": 0.0,
                        "background.grading.tintStrength": 0.0,
                        "background.grading.vignette": 0.0
                    }})
                    tryVerify(() => win.wallpaperPath === "{wp_a}" && !wall.transitionBusy && win.hasActiveGrading && win.flipH, 5000)
                    wait(120)
                    check(!wall.perSlotEffectsActive, tType + ": perSlotEffectsActive should be false at idle before shuffle")
                    grab(desktopStage, "t1_" + tType + "_before")

                    Wallpapers.randomFromCurrentFolder(true, "", "main")
                    // Wait only long enough for _randomPickerProc to fire _applyPickedRandomPath (typically ~15-50ms)
                    // OR start sampling right away so we catch BOTH pre-select and transition frames!
                    tc.sampleHandoffFrames(desktopStage, wall, "t1_" + tType)

                    tryVerify(() => win.wallpaperPath === "{wp_b}" && !wall.transitionBusy, 6000)
                    wait(120)
                    check(!wall.perSlotEffectsActive, tType + ": perSlotEffectsActive stuck true after settle")
                    check(gradedHost.layer.enabled === win.gradeShaderAllowed, tType + ": gradedHost.layer.enabled mismatch after settle")
                    check(win.flipH === WallpaperOverrides.globalDefaults().flipH, tType + ": win.flipH mismatch after shuffle")
                }}

                // ── Test 2: Per-wallpaper override A (grayscale + flipH) -> neutral Wallpaper B ──
                WallpaperOverrides.clearAll()
                WallpaperOverrides.setOverride("{wp_a}", {{
                    grading: {{ brightness: 0.0, contrast: 1.0, saturation: 0.0, hue: 0.0, tintStrength: 0.0, vignette: 0.0 }},
                    flipH: true,
                    flipV: false
                }})
                Config.setNestedValues({{
                    "background.autoWallpaper.enable": false,
                    "background.autoWallpaper.randomizeEffects": false,
                    "background.perWallpaperOverrides.enable": true,
                    "background.transition.enable": true,
                    "background.transition.type": "alisMelt",
                    "background.transition.duration": 700,
                    "background.wallpaperPath": "{wp_a}",
                    "background.transform.flipH": false,
                    "background.transform.flipV": false,
                    "background.grading.brightness": 0.0,
                    "background.grading.contrast": 1.0,
                    "background.grading.saturation": 1.0,
                    "background.grading.hue": 0.0,
                    "background.grading.tintStrength": 0.0,
                    "background.grading.vignette": 0.0
                }})
                tryVerify(() => win.wallpaperPath === "{wp_a}" && !wall.transitionBusy && win.hasActiveGrading && win.flipH && gradedHost.layer.enabled, 5000)
                wait(120)
                grab(desktopStage, "t2_before")

                Config.setNestedValue("background.wallpaperPath", "{wp_b}")
                tc.sampleHandoffFrames(desktopStage, wall, "t2_switch")

                tryVerify(() => win.wallpaperPath === "{wp_b}" && !wall.transitionBusy, 6000)
                wait(120)
                check(!wall.perSlotEffectsActive, "t2: perSlotEffectsActive remained true on neutral B")
                check(!win.hasActiveGrading && !gradedHost.layer.enabled && !win.flipH, "t2: neutral B failed to restore 0-FBO bypass")
                grab(desktopStage, "t2_after_b")

                // ── Test 3: Rapid back-to-back shuffles (A -> B -> C) converge cleanly ──
                WallpaperOverrides.clearAll()
                Config.setNestedValues({{
                    "background.autoWallpaper.enable": true,
                    "background.autoWallpaper.source": "custom",
                    "background.autoWallpaper.folder": "{multi_dir}",
                    "background.autoWallpaper.generateColors": false,
                    "background.autoWallpaper.randomizeEffects": true,
                    "background.transition.enable": true,
                    "background.transition.type": "alisMelt",
                    "background.transition.duration": 600,
                    "background.wallpaperPath": "{wp_a}",
                    "background.transform.flipH": true,
                    "background.grading.saturation": 0.0
                }})
                tryVerify(() => win.wallpaperPath === "{wp_a}" && !wall.transitionBusy, 5000)
                wait(100)

                Wallpapers._cycleAutoWallpaper()
                wait(55)
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => !wall.transitionBusy && wall.ready, 7000)
                wait(150)
                check(!wall.perSlotEffectsActive, "t3: perSlotEffectsActive stuck true after rapid double shuffle")
                check(gradedHost.layer.enabled === win.gradeShaderAllowed, "t3: gradedHost mismatch after rapid double shuffle")

                console.info("WP_SHUFFLE_NO_ORIGINAL_FLASH_PASS")
            }} catch (e) {{
                console.error("WP_SHUFFLE_NO_ORIGINAL_FLASH_FAIL", e.message, e.stack)
            }}
            Qt.quit()
        }}
    }}

    Timer {{
        interval: 100
        running: true
        onTriggered: tc.runAll()
    }}
}}
"""


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-wp-shuffle-flash-") as td:
        tmp = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (tmp / entry).symlink_to(ROOT / entry)

        shuffle_dir = tmp / "shuffle_two"
        shuffle_dir.mkdir()
        multi_dir = tmp / "shuffle_three"
        multi_dir.mkdir()
        cap_dir = tmp / "captures"
        cap_dir.mkdir()

        wp_a = shuffle_dir / "wp_a.png"
        wp_b = shuffle_dir / "wp_b.png"
        wp_c = multi_dir / "wp_c.png"
        _make_red_cyan_split_png(wp_a)
        _make_solid_png(wp_b, QColor(30, 210, 60))
        _make_solid_png(wp_c, QColor(215, 45, 215))
        # Also place wp_a & wp_b copies or links? Wait: symlinks inside multi_dir let wp_a/b/c live there,
        # or write real PNG files for wp_a_m/wp_b_m. Better: include wp_b and wp_c in multi_dir, while
        # starting on wp_a -> cycle 1 picks from multi_dir (b or c), cycle 2 picks another.
        (multi_dir / "wp_a.png").symlink_to(wp_a)
        (multi_dir / "wp_b.png").symlink_to(wp_b)
        state_fw_dir = tmp / "state/alis-framework/alis/wallpaper-selector"
        state_leg_dir = tmp / "state/alis/wallpaper-selector"
        state_fw_dir.mkdir(parents=True, exist_ok=True)
        state_leg_dir.mkdir(parents=True, exist_ok=True)
        fav_payload = json.dumps({str(wp_b): True})
        fav_file = state_fw_dir / "favourites.json"
        fav_file.write_text(fav_payload, encoding="utf-8")
        (state_leg_dir / "favourites.json").write_text(fav_payload, encoding="utf-8")

        with private_wayland(tmp) as env:
            if env is None:
                print("SKIP: private Niri unavailable")
                return 0

            cfg_dir = tmp / "config/alis"
            cfg_fw_dir = tmp / "config/alis-framework/alis"
            cfg_dir.mkdir(parents=True, exist_ok=True)
            cfg_fw_dir.mkdir(parents=True, exist_ok=True)

            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["background"]["wallpaperPath"] = str(wp_a)
            data["background"]["transition"]["enable"] = True
            data["background"]["transition"]["type"] = "alisMelt"
            data["background"]["effects"]["enableBlur"] = False
            data["background"]["effects"]["dim"] = 0
            data["background"]["effects"]["dynamicDim"] = 0
            data["background"]["widgets"] = {"clock": {"enable": False}}
            data["appearance"] = data.get("appearance", {})
            data["appearance"]["extraBackgroundTint"] = False
            data["performance"] = data.get("performance", {})
            data["performance"]["reduceAnimations"] = False

            cfg_payload = json.dumps(data)
            (cfg_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
            (cfg_fw_dir / "config.json").write_text(cfg_payload, encoding="utf-8")

            env.update(QSG_RHI_BACKEND="opengl")
            env.pop("QT_QUICK_BACKEND", None)
            (tmp / "shell.qml").write_text(
                _build_qml(wp_a, wp_b, wp_c, shuffle_dir, multi_dir, fav_file, cap_dir),
                encoding="utf-8",
            )

            res = run_qs(tmp, env, timeout=70)
            log = res.stdout
            bad = (
                "WP_SHUFFLE_NO_ORIGINAL_FLASH_FAIL",
                "TypeError:",
                "ReferenceError:",
                "Binding loop",
                "QSGPlainTexture",
                "Texture t",
            )
            if res.returncode or "WP_SHUFFLE_NO_ORIGINAL_FLASH_PASS" not in log or any(b in log for b in bad):
                print("SHUFFLE FLASH TEST FAILED:\n", log)
                return 1

            for t_type in ("alisMelt", "crossfade", "wallfx"):
                _assert_initial_graded_flipped_a(cap_dir / f"t1_{t_type}_before.png", f"t1_{t_type}_before")
                for ms in (8, 20, 25, 35, 50, 75):
                    _assert_never_ungraded_or_unflipped_a(
                        cap_dir / f"t1_{t_type}_s{ms}.png",
                        f"t1_{t_type}_s{ms}",
                    )

            _assert_initial_graded_flipped_a(cap_dir / "t2_before.png", "t2_before")
            for ms in (8, 20, 25, 35, 50, 75):
                _assert_never_ungraded_or_unflipped_a(cap_dir / f"t2_switch_s{ms}.png", f"t2_switch_s{ms}")

            rgb_b = _rgb(cap_dir / "t2_after_b.png", 320, 180)
            assert rgb_b[1] > rgb_b[0] + 100 and rgb_b[1] > rgb_b[2] + 80, (
                f"t2_after_b expected solid vivid green, got {rgb_b}"
            )

    print("WALLPAPER_SHUFFLE_NO_ORIGINAL_FLASH_PASS (alisMelt + crossfade + wallfx + perOverride + rapidShuffle)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
