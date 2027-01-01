#!/usr/bin/env python3
"""Focused silent runtime + OpenGL pixel regression suite for Wallpaper Studio & Grading:
  - Live Color & Grading (WallpaperGrade.frag.qsb, 0-FBO neutral bypass, Blur & Lock Blur sync)
  - 0-FBO Scale Flip H/V + Scale Fill / Fit / Center / Tile (desktop <-> preview parity on both large & small images)
  - Zoom + Wallpaper Position desktop <-> preview parity + post-drag Binding integrity
  - Per-wallpaper overrides persistence (Global | This wallpaper via wallpaper-overrides.json)
  - Curated harmonious Auto-shuffle color & effects randomization (including single-wallpaper diversity)
  - Removal of Ambient GPU Effects, 2.5D Subject Depth Parallax, Backdrop Fine-Tuning & duplicate Gowall Effects
  - Software backend safety & cross-restart persistence
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from PySide6.QtGui import QColor, QImage, QPainter

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402


def _make_split_png(path: Path, w: int = 320, h: int = 180) -> None:
    """Asymmetric 4-quadrant test image for deterministic Flip H/V, Grading, Zoom+Pan, and Tile checks."""
    img = QImage(w, h, QImage.Format.Format_RGB32)
    p = QPainter(img)
    p.fillRect(0, 0, w // 2, h // 2, QColor(36, 178, 72))            # TL: vivid green
    p.fillRect(w // 2, 0, w - w // 2, h // 2, QColor(220, 110, 30)) # TR: vivid orange
    p.fillRect(0, h // 2, w // 2, h - h // 2, QColor(42, 95, 210))  # BL: vivid blue
    p.fillRect(w // 2, h // 2, w - w // 2, h - h // 2, QColor(175, 55, 185))  # BR: magenta
    p.end()
    assert img.save(str(path), "PNG")


def _make_tile_png(path: Path) -> None:
    """32x32 red/cyan checkerboard to verify native 1:1 Image.Tile rendering without upscaling."""
    img = QImage(32, 32, QImage.Format.Format_RGB32)
    p = QPainter(img)
    p.fillRect(0, 0, 16, 16, QColor(230, 30, 30))
    p.fillRect(16, 0, 16, 16, QColor(30, 220, 220))
    p.fillRect(0, 16, 16, 16, QColor(30, 220, 220))
    p.fillRect(16, 16, 16, 16, QColor(230, 30, 30))
    p.end()
    assert img.save(str(path), "PNG")


def _make_split_gif(path: Path, w: int, h: int) -> bool:
    """Generate a real animated .gif with asymmetric 4-quadrant colors when ffmpeg is available."""
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        return False
    frame_png = path.with_suffix(".frame.png")
    _make_split_png(frame_png, w, h)
    subprocess.run([
        ffmpeg, "-y", "-loglevel", "error", "-loop", "1", "-t", "0.5",
        "-i", str(frame_png),
        "-vf", "fps=2,split[a][b];[a]palettegen[p];[b][p]paletteuse",
        str(path),
    ], check=True)
    frame_png.unlink(missing_ok=True)
    return path.is_file()


def _make_non16x9_mp4(path: Path) -> bool:
    """Generate a real 480x360 (4:3) .MP4 clip when ffmpeg is available."""
    ffmpeg = shutil.which("ffmpeg")
    if not ffmpeg:
        return False
    subprocess.run([
        ffmpeg, "-y", "-f", "lavfi", "-i", "color=c=0x22cc66:s=480x360:d=1:r=10",
        "-c:v", "libx264", "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(path),
    ], check=True, capture_output=True)
    return path.is_file()


def _rgb(png_path: Path, x: int, y: int) -> tuple[int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load {png_path}"
    c = im.pixelColor(max(0, min(im.width() - 1, x)), max(0, min(im.height() - 1, y)))
    return (c.red(), c.green(), c.blue())


def _rgba(png_path: Path, x: int, y: int) -> tuple[int, int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load {png_path}"
    c = im.pixelColor(max(0, min(im.width() - 1, x)), max(0, min(im.height() - 1, y)))
    return (c.red(), c.green(), c.blue(), c.alpha())


def check_contracts_and_shaders() -> None:
    # 1. Removed features & files must stay completely absent
    for removed in (
        "modules/background/NowPlayingWallpaperLayer.qml",
        "modules/background/shaders/NowPlayingAmbient.frag",
        "modules/background/shaders/NowPlayingAmbient.frag.qsb",
        "modules/background/WallpaperPlaybackPolicy.js",
        "modules/background/WallpaperCavaBridge.qml",
        "modules/background/WallpaperEffectsLayer.qml",
        "modules/background/shaders/WallpaperAmbientFx.frag",
        "modules/background/shaders/WallpaperAmbientFx.frag.qsb",
        "services/WallpaperPlayback.qml",
        "services/WallpaperPlaylists.qml",
        "scripts/wallpaper-import.py",
    ):
        assert not (ROOT / removed).exists(), f"Removed file still exists: {removed}"

    # 2. Config & VideoCrossfader scope boundaries
    cfg = (ROOT / "modules/common/Config.qml").read_text(encoding="utf-8")
    defaults = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    bg_def = defaults["background"]
    assert "playback" not in bg_def and "nowPlaying" not in bg_def, "Out-of-scope config sections present"
    assert "ambientFx" not in bg_def, "ambientFx must be completely removed from defaults/config.json"
    assert "depthParallax" not in bg_def["parallax"] and "depthStrength" not in bg_def["parallax"], (
        "2.5D depthParallax keys must be completely removed from defaults/config.json"
    )
    assert "ambientFx" not in cfg and "depthParallax" not in cfg and "depthStrength" not in cfg, (
        "ambientFx / depthParallax must be removed from Config.qml"
    )
    assert "randomizeEffects" in bg_def["autoWallpaper"] and "property bool randomizeEffects:" in cfg, (
        "autoWallpaper.randomizeEffects missing from Config/defaults"
    )
    assert "mode" not in bg_def["multiMonitor"], "Multi-Monitor Span mode must stay reverted"
    assert "playlistId" not in bg_def["autoWallpaper"], "Playlist autoWallpaper field must stay reverted"
    for key in ("transform", "grading", "parallax", "perWallpaperOverrides"):
        assert key in bg_def, f"Missing expected config section background.{key}"

    vc = (ROOT / "modules/common/widgets/VideoCrossfader.qml").read_text(encoding="utf-8")
    assert "readonly property size videoSize:" in vc
    for forbidden in ("AudioOutput", "playbackRate", "audioEnabled", "idleReleaseMs", "resumePosition"):
        assert forbidden not in vc, f"Out-of-scope VideoCrossfader symbol present: {forbidden}"

    # 3. BackgroundConfig, GowallWallpaperEditor, wallfx_helper, Weather, shell contracts
    bg_cfg = (ROOT / "modules/settings/BackgroundConfig.qml").read_text(encoding="utf-8")
    assert "showTabBar: false" in bg_cfg
    for card_title in (
        "Wallpaper scaling",
        "Color & Effects",
        "Wallpaper Source & Shuffle",
        "Wallpaper Transitions",
        "Multi-Monitor & Fullscreen",
        "Gowall Wallpaper Editor",
    ):
        assert f'Translation.tr("{card_title}")' in bg_cfg, f"Missing BackgroundConfig card: {card_title}"
    for removed_ui in (
        "Backdrop Fine-Tuning",
        "backdropTuningCard",
        "Widget Power & Motion",
        "widgetPowerCard",
        "Color, Effects & Depth",
        "Ambient GPU effects",
        "2.5D subject depth parallax",
        "wallpaperAmbientFxSelector",
        "wallpaperDepthParallaxSwitch",
    ):
        assert removed_ui not in bg_cfg, f"Removed UI symbol still present in BackgroundConfig.qml: {removed_ui}"
    ed_block = bg_cfg.split("id: effectsDepthCard", 1)[1].split("id: sourceShuffleCard", 1)[0]
    assert 'Translation.tr("Dim")' not in ed_block, "Dim must remain owned by EffectsConfig, not BackgroundConfig"

    gowall_ed = (ROOT / "modules/settings/GowallWallpaperEditor.qml").read_text(encoding="utf-8")
    for dup_tok in ('value: "effects"', 'value: "grayscale"', 'value: "flip"', 'value: "mirror"', 'case "effects":'):
        assert dup_tok not in gowall_ed, f"Duplicate Gowall effect still present: {dup_tok}"
    for kept_tok in ('value: "convert"', 'value: "invert"', 'value: "pixelate"', 'value: "upscale"'):
        assert kept_tok in gowall_ed, f"Expected Gowall operation missing: {kept_tok}"

    gowall_svc = (ROOT / "services/deferred/GowallService.qml").read_text(encoding="utf-8")
    for dead_gowall in ("function effectSimple(", "function effectBrightness("):
        assert dead_gowall not in gowall_svc, f"Dead GowallService method still present: {dead_gowall}"

    wallpapers_svc = (ROOT / "services/Wallpapers.qml").read_text(encoding="utf-8")
    assert "function tilePreviewSizeFor(" not in wallpapers_svc, "Dead Wallpapers.tilePreviewSizeFor method still present"
    assert 'Quickshell.env("ALIS_STANDALONE_WINDOW") !== "1"' in wallpapers_svc, (
        "autoWallpaperTimer in Wallpapers.qml must not run inside standalone settings/welcome processes"
    )

    bg_qml = (ROOT / "modules/background/Background.qml").read_text(encoding="utf-8")
    for removed_sym in ("ambientFx", "WallpaperEffectsLayer", "depthParallax", "depthInfillImage", "standaloneDepthCutout", "subjectBgPlate"):
        assert removed_sym not in bg_qml, f"Removed symbol still in Background.qml: {removed_sym}"

    helper_py = (ROOT / "scripts/wallfx/wallfx_helper.py").read_text(encoding="utf-8")
    assert "_ensure_subject_bg_plate" not in helper_py and "--with-bg" not in helper_py and '"bgPlate"' not in helper_py, (
        "2.5D bgPlate code must be removed from wallfx_helper.py"
    )
    assert "def subject_mask_for_wallpaper(" in helper_py, "subject_mask_for_wallpaper must stay intact for behindSubject widgets"

    reg_data = (ROOT / "modules/settingsRegistry/SettingsPageRegistryData.qml").read_text(encoding="utf-8")
    assert "Backdrop Fine-Tuning" not in reg_data and "Color, Effects & Depth" not in reg_data
    assert 'Translation.tr("Color & Effects")' in reg_data
    assert (
        'pageIndex: 25, pageName: root.pages[25].name,\n'
        '            section: Translation.tr("Overview Backdrop"),'
    ) in reg_data, "Overview Backdrop search entry must route to Effects & Visuals (pageIndex 25), not Wallpaper (pageIndex 3)"

    # 3b. Removed translation strings must stay cleaned out of translations/en_US.json
    en_us = json.loads((ROOT / "translations/en_US.json").read_text(encoding="utf-8"))
    for removed_tr in (
        "Color, Effects & Depth",
        "Ambient GPU effects",
        "2.5D subject depth parallax",
        "Depth strength",
        "Sync with weather",
        "Animate backdrop",
        "Backdrop Fine-Tuning",
        "Backdrop vignette",
        "Picker blur (%)",
        "Vignette (%)",
        "Effect",
        "Flip",
        "Grayscale",
    ):
        assert removed_tr not in en_us, f"Orphaned removed translation key still in en_US.json: {removed_tr}"

    # 3c. AnimatedImage GIF sources on Background, Backdrop & LockSurface MUST reset sourceSize via
    # `undefined` (never `Qt.size(0, 0)`, which scales QMovie frames to 0x0 solid black in Qt 6!).
    backdrop_qml = (ROOT / "modules/background/Backdrop.qml").read_text(encoding="utf-8")
    lock_qml = (ROOT / "modules/lock/LockSurface.qml").read_text(encoding="utf-8")
    assert bg_qml.count('bgRoot.tileSourceSize.width > 0 && bgRoot.tileSourceSize.height > 0)\n                        ? bgRoot.tileSourceSize\n                        : undefined') == 1, (
        "Background gifWallpaper must reset AnimatedImage.sourceSize via undefined"
    )
    assert backdrop_qml.count('backdropWindow.backdropTileSize.width > 0 && backdropWindow.backdropTileSize.height > 0)\n                    ? backdropWindow.backdropTileSize\n                    : undefined') == 2, (
        "Backdrop gifWallpaper & auroraGifWallpaper must reset AnimatedImage.sourceSize via undefined"
    )
    assert " ".join(lock_qml.split()).count(
        "root._tileSourceSize.width > 0 && root._tileSourceSize.height > 0) ? root._tileSourceSize : undefined"
    ) == 2, (
        "LockSurface gifWallpaper & gifWallpaperSource must reset AnimatedImage.sourceSize via undefined"
    )

    # 3d. End-to-end native gowall verification for retained operations (Recolor, Invert, Pixelate, Upscale, Extract)
    native_dispatch = ROOT / "scripts/native-dispatch"
    with tempfile.TemporaryDirectory(prefix="alis-wp-gowall-") as gd:
        gp = Path(gd)
        g_src = gp / "src.png"
        _make_split_png(g_src, 160, 90)
        for op_name, op_args, out_file in (
            ("convert", ["convert", str(g_src), "--theme", "catppuccin", "--output", str(gp / "conv.png"), "--format", "png"], gp / "conv.png"),
            ("invert", ["invert", str(g_src), "--output", str(gp / "inv.png")], gp / "inv.png"),
            ("pixelate", ["pixelate", str(g_src), "--scale", "10", "--output", str(gp / "pix.png")], gp / "pix.png"),
            ("upscale", ["upscale", str(g_src), "--scale", "2", "--model", "realesr-animevideov3", "--output", str(gp / "up.png")], gp / "up.png"),
        ):
            r = subprocess.run([str(native_dispatch), "gowall", *op_args], capture_output=True, text=True, check=False)
            assert r.returncode == 0, f"gowall {op_name} failed: {r.stderr}"
            out_im = QImage(str(out_file))
            assert not out_im.isNull() and out_im.width() >= 160, f"gowall {op_name} invalid output"
            if op_name == "upscale":
                assert out_im.width() == 320 and out_im.height() == 180, f"gowall upscale wrong size: {out_im.width()}x{out_im.height()}"
        r_ext = subprocess.run([str(native_dispatch), "gowall", "extract", str(g_src), "-c", "4"], capture_output=True, text=True, check=False)
        assert r_ext.returncode == 0 and any(line.strip().startswith("#") for line in r_ext.stdout.splitlines()), (
            f"gowall extract failed: {r_ext.stdout} {r_ext.stderr}"
        )

    # 4. Verify compiled WallpaperGrade.frag.qsb matches .frag source byte-for-byte
    qsb = Path("/usr/lib/qt6/bin/qsb")
    assert qsb.is_file(), "qsb compiler missing"
    with tempfile.TemporaryDirectory(prefix="alis-wp-qsb-") as td:
        frag = ROOT / "modules/background/shaders/WallpaperGrade.frag"
        compiled = ROOT / "modules/background/shaders/WallpaperGrade.frag.qsb"
        rebuilt = Path(td) / "WallpaperGrade.frag.qsb"
        subprocess.run(
            [str(qsb), "--glsl", "100 es,120,150", "--hlsl", "50", "--msl", "12", "-o", str(rebuilt), str(frag)],
            check=True,
            capture_output=True,
        )
        assert rebuilt.read_bytes() == compiled.read_bytes(), "WallpaperGrade.frag.qsb is out of date"


def _build_runtime_qml(
    split_wp: Path,
    large_split_wp: Path,
    portrait_wp: Path,
    ultrawide_wp: Path,
    tile_wp: Path,
    tile_fresh_wp: Path,
    large_gif_wp: Path | None,
    small_gif_wp: Path | None,
    single_dir: Path,
    single_wp: Path,
    mp4_wp: Path | None,
    capture_dir: Path,
    is_software: bool,
) -> str:
    mp4_str = str(mp4_wp) if mp4_wp else ""
    large_gif_str = str(large_gif_wp) if large_gif_wp else ""
    small_gif_str = str(small_gif_wp) if small_gif_wp else ""
    return f"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.abyss.looks
import qs.modules.background
import qs.modules.settings
import qs.services
import "services/WallpaperGradingRandomizer.js" as GradingRandomizer

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int captures: 0

    Background {{ id: background }}
    Backdrop {{ id: backdrop }}

    Window {{
        id: studioWin
        visible: true
        width: 960
        height: 920
        color: "#11161b"
        Loader {{
            id: bgConfigLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("modules/settings/BackgroundConfig.qml")
        }}
        TestCase {{
            id: studioTc
            when: false
            optional: true
        }}
    }}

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
                res.saveToFile("{capture_dir}/" + label + ".png")
                root.captures++
            }}), "grabToImage rejected for " + label)
            tryVerify(() => root.captures > before, 4000)
        }}

        function runAll() {{
            try {{
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)
                GlobalStates.deferredPanelsReady = true

                // Case-insensitive video/gif detection
                check(WallpaperListener.isVideoPath("/tmp/DEMO.MP4"), "MP4 uppercase failed")
                check(WallpaperListener.isVideoPath("/tmp/clip.MkV"), "MkV mixed-case failed")
                check(WallpaperListener.isVideoPath("/tmp/anim.WEBM"), "WEBM uppercase failed")
                check(WallpaperListener.isGifPath("/tmp/loop.GIF"), "GIF uppercase failed")
                check(!WallpaperListener.isVideoPath("/tmp/pic.PNG"), "PNG misclassified as video")

                // Stress-test curated aesthetic grading randomizer (500 iterations: Dark + Light mode)
                for (const darkFlag of [true, false]) {{
                    let lastMood = ""
                    let prevGr = null
                    let flipTrueCount = 0
                    const seenMoods = ({{}})
                    for (let iter = 0; iter < 250; ++iter) {{
                        const res = GradingRandomizer.generateHarmoniousGrading({{
                            isDarkMode: darkFlag,
                            lastMoodId: lastMood,
                            previousGrading: prevGr
                        }})
                        check(res && res.moodId && res.grading, "randomizer returned null on iter " + iter)
                        check(typeof res.flipH === "boolean", "randomizer missing boolean flipH on iter " + iter)
                        if (res.flipH)
                            flipTrueCount++
                        check(res.moodId !== lastMood, "randomizer repeated consecutive moodId: " + res.moodId)
                        const v = GradingRandomizer.validateAestheticGrading(res.grading, darkFlag)
                        check(v.ok, "aesthetic invariant violated (dark=" + darkFlag + ", mood=" + res.moodId + "): " + JSON.stringify(v.violations) + " / " + JSON.stringify(res.grading))
                        seenMoods[res.moodId] = true
                        lastMood = res.moodId
                        prevGr = res.grading
                    }}
                    check(flipTrueCount >= 75 && flipTrueCount <= 175,
                          "flipH distribution skewed (dark=" + darkFlag + "): flipTrue=" + flipTrueCount + "/250")
                    check(Object.keys(seenMoods).length >= 8,
                          "insufficient mood diversity (dark=" + darkFlag + "): " + Object.keys(seenMoods).join(","))
                }}

                const variants = qtest_results.findChild(background, "desktopBackgroundOutputs")
                check(variants, "missing desktopBackgroundOutputs")
                tryVerify(() => variants.instances.length > 0, 4000)
                const win = variants.instances[0]
                const container = findChild(win.contentItem, "desktopWallpaperContainer")
                const gradedHost = findChild(win.contentItem, "desktopWallpaperGradedHost")
                const wall = findChild(win.contentItem, "desktopWallpaper")
                check(container && gradedHost && wall, "missing wallpaper container/gradedHost/crossfader")
                tryCompare(wall, "ready", true, 4000)
                tryVerify(() => !wall.transitionBusy, 4000)
                wait(150)

                // Verify legacy wallpaper-overrides.json containing stale ambientFx & depthParallax keys loads cleanly
                if ({str(is_software).lower()}) {{
                    const reloaded = WallpaperOverrides.resolvedFor("{split_wp}")
                    check(WallpaperOverrides.hasOverride("{split_wp}"), "Persisted override missing after restart")
                    check(reloaded.flipH === true && Math.abs(reloaded.grading.contrast - 1.25) < 0.001,
                          "Persisted override values corrupted after restart: " + JSON.stringify(reloaded))
                    check(reloaded.ambientFx === undefined && reloaded.depthParallax === undefined,
                          "Stale ambientFx/depthParallax leaked into resolvedFor: " + JSON.stringify(reloaded))
                    WallpaperOverrides.clearOverride("{split_wp}")
                    WallpaperOverrides.flushSave()
                    wait(80)
                    check(!win.hasActiveGrading && !gradedHost.layer.enabled, "Cleared override did not restore neutral")

                    Config.setNestedValue("background.grading.brightness", 0.3)
                    wait(120)
                    check(!win.gradeShaderAllowed && !gradedHost.layer.enabled, "software backend enabled grading shader")
                    console.info("WP_STUDIO_SW_PASS")
                    Qt.quit()
                    return
                }}

                // 1. Strict 0-FBO bypass when neutral (OpenGL)
                check(!win.hasActiveGrading, "neutral grading reported active")
                check(!container.layer.enabled && !gradedHost.layer.enabled, "neutral wallpaper unexpectedly allocated FBO layer")

                // Studio neutral + clean card checks
                tryVerify(() => bgConfigLoader.status === Loader.Ready && bgConfigLoader.item !== null, 5000)
                const bgConfig = bgConfigLoader.item
                const studioPreview = findChild(bgConfig, "wallpaperStudioPreviewImage")
                const panViewport = findChild(bgConfig, "wallpaperPanViewport")
                const panDragArea = findChild(bgConfig, "wallpaperPanDragArea")
                check(studioPreview && panViewport && panDragArea, "missing Studio preview / viewport / drag area")
                tryCompare(studioPreview, "visible", true, 4000)
                check(!studioPreview.layer.enabled, "neutral Studio preview unexpectedly allocated FBO layer")
                const scaleSel = findChild(bgConfig, "wallpaperScaleModeSelector")
                check(scaleSel && scaleSel.options.length === 4 && scaleSel.options[3].value === "tile",
                      "Scale mode selector missing Tile option")

                // Verify Color & Effects card has exactly the 6 grading sliders + Randomize button (0 Ambient FX / 0 Depth controls)
                const effectsCard = findChild(bgConfig, "wallpaperEffectsDepthCard")
                check(effectsCard, "missing wallpaperEffectsDepthCard")
                check(findChild(effectsCard, "wallpaperAmbientFxSelector") === null, "Ambient FX selector must be removed")
                check(findChild(effectsCard, "wallpaperDepthParallaxSwitch") === null, "Depth parallax switch must be removed")
                const randBtn = findChild(effectsCard, "wallpaperRandomizeGradingButton")
                check(randBtn !== null, "missing wallpaperRandomizeGradingButton")
                const autoRandSwitch = findChild(bgConfig, "autoWallpaperRandomizeEffectsSwitch")
                check(autoRandSwitch !== null, "missing autoWallpaperRandomizeEffectsSwitch")

                function collectSliderRows(node, out) {{
                    if (!node) return
                    if (node.hasOwnProperty("valueText") && node.hasOwnProperty("displayValue") && node.hasOwnProperty("stepSize"))
                        out.push(node)
                    const kids = node.children || []
                    for (let i = 0; i < kids.length; ++i)
                        collectSliderRows(kids[i], out)
                }}
                const sliderRows = []
                collectSliderRows(effectsCard, sliderRows)
                check(sliderRows.length === 6, "Expected 6 SettingsSliderRow controls in Color & Effects card, got " + sliderRows.length)
                const validNumPillRe = /^[+-]?\\d+(?:\\.\\d+)?(?:%|°)$/
                for (let i = 0; i < sliderRows.length; ++i) {{
                    const row = sliderRows[i]
                    const vt = String(row.valueText ?? "")
                    check(row.visible === true, "Slider row should be visible: " + row.objectName)
                    check(validNumPillRe.test(vt), "Malformed numeric pill for " + row.objectName + ": " + vt)
                }}

                const expectedDefaults = {{
                    "wallpaperGradeBrightnessSlider": "+0%",
                    "wallpaperGradeContrastSlider": "100%",
                    "wallpaperGradeSaturationSlider": "100%",
                    "wallpaperGradeHueSlider": "0°",
                    "wallpaperGradeTintSlider": "0%",
                    "wallpaperGradeVignetteSlider": "0%"
                }}
                for (const name in expectedDefaults) {{
                    const sliderRow = findChild(effectsCard, name)
                    check(sliderRow && sliderRow.valueText === expectedDefaults[name],
                          name + " expected '" + expectedDefaults[name] + "', got '" + (sliderRow ? sliderRow.valueText : "null") + "'")
                }}

                // Verify Gowall Editor removed duplicate Effects op while keeping Recolor/Invert/Pixelate/Upscale
                tryVerify(() => findChild(bgConfig, "gowallOperationSelector") !== null, 4000)
                const gowallOps = findChild(bgConfig, "gowallOperationSelector")
                const gowallVals = gowallOps.options.map(o => o.value)
                check(JSON.stringify(gowallVals) === JSON.stringify(["convert", "invert", "pixelate", "upscale"]),
                      "Unexpected Gowall operations: " + JSON.stringify(gowallVals))

                // Verify manual Randomize harmonious look button works in both Global and This wallpaper scope
                // AND verify mood badge stays strictly scoped to the randomized scope/wallpaper!
                const moodBadge = findChild(effectsCard, "wallpaperRandomizedMoodBadge")
                check(moodBadge !== null, "missing wallpaperRandomizedMoodBadge")
                randBtn.clicked()
                wait(80)
                const randGlobal = WallpaperOverrides.globalDefaults().grading
                const randCheckGlobal = GradingRandomizer.validateAestheticGrading(randGlobal, Appearance.m3colors.darkmode)
                check(randCheckGlobal.ok, "Randomize button produced invalid global grading: " + JSON.stringify(randCheckGlobal.violations))
                check(bgConfig.studioHasActiveGrading, "Randomize button left grading neutral")
                check(moodBadge.visible === true, "Mood badge should be visible in Global scope after Global randomize")

                const scopeSel = findChild(bgConfig, "wallpaperEditScopeSelector")
                scopeSel.selected("wallpaper")
                wait(60)
                check(moodBadge.visible === false, "Global randomized mood badge leaked into This wallpaper scope")
                randBtn.clicked()
                wait(80)
                check(WallpaperOverrides.hasOverride(bgConfig.studioWallpaperPath), "This-wallpaper randomize did not create override")
                check(moodBadge.visible === true, "Mood badge should be visible in This wallpaper scope after wallpaper randomize")
                scopeSel.selected("global")
                wait(60)
                check(moodBadge.visible === false, "This-wallpaper randomized mood badge leaked into Global scope")
                scopeSel.selected("wallpaper")
                wait(60)
                const randWp = WallpaperOverrides.resolvedFor(bgConfig.studioWallpaperPath).grading
                check(GradingRandomizer.validateAestheticGrading(randWp, Appearance.m3colors.darkmode).ok,
                      "This-wallpaper randomize failed aesthetic validation")
                check(typeof WallpaperOverrides.getOverride(bgConfig.studioWallpaperPath)?.flipH === "boolean",
                      "This-wallpaper randomize did not persist flipH override")
                check(WallpaperOverrides.resolvedFor(bgConfig.studioWallpaperPath).flipV === false,
                      "Randomize must never flip vertically")
                // Verify manual Randomize harmonious look button triggers auto-theming when appearance.theme === "auto"
                const prevThemeVal = Config.options?.appearance?.theme ?? "auto"
                Config.setNestedValue("appearance.theme", "auto")
                wait(40)
                randBtn.clicked()
                wait(30)
                check(MaterialThemeLoader.isAutoTheme, "Expected MaterialThemeLoader.isAutoTheme when appearance.theme === auto")
                check(Wallpapers.reapplyAutoThemeForGradedWallpaper(bgConfig.studioWallpaperPath, Appearance.m3colors.darkmode) === true
                      || Wallpapers._applyInProgress === true,
                      "Randomize button did not trigger auto-theming for active wallpaper")
                tryVerify(() => !Wallpapers._applyInProgress, 12000)
                Config.setNestedValue("appearance.theme", prevThemeVal)
                WallpaperOverrides.clearOverride(bgConfig.studioWallpaperPath)
                Wallpapers.clearRandomizedMoodLabel()
                WallpaperOverrides.flushSave()
                scopeSel.selected("global")
                Config.setNestedValue("background.transform.flipH", false)
                bgConfig.resetStudioGrading()
                tryVerify(() => !Wallpapers._applyInProgress, 12000)
                wait(80)
                check(!win.hasActiveGrading && !gradedHost.layer.enabled && !win.flipH, "Reset grading/flip did not restore neutral")
                check(moodBadge.visible === false, "Mood badge remained visible after reset")

                // Verify slider drag + scope switching keeps bindings synced
                const brRow = findChild(effectsCard, "wallpaperGradeBrightnessSlider")
                function findInnerSlider(n) {{
                    if (!n) return null
                    if (n.hasOwnProperty("visualPosition") && n.hasOwnProperty("handleMargins"))
                        return n
                    const kids = n.children || []
                    for (let i = 0; i < kids.length; ++i) {{
                        const r = findInnerSlider(kids[i])
                        if (r) return r
                    }}
                    return null
                }}
                const cardTop = effectsCard.mapToItem(bgConfig.contentItem ? bgConfig.contentItem : bgConfig, 0, 0).y
                if (bgConfig.hasOwnProperty("contentY")) {{
                    bgConfig.contentY = Math.max(0, cardTop - 20)
                    wait(80)
                }}
                const brWidget = findInnerSlider(brRow)
                check(brWidget, "missing inner StyledSlider")
                studioTc.waitForRendering(studioWin.contentItem)
                const dragY = Math.round(brWidget.height / 2)
                const dragStartX = Math.round(brWidget.leftPadding + brWidget.visualPosition * brWidget.effectiveDraggingWidth)
                const dragEndX = Math.round(brWidget.leftPadding + 0.88 * brWidget.effectiveDraggingWidth)
                studioTc.mousePress(brWidget, dragStartX, dragY, Qt.LeftButton)
                wait(30)
                studioTc.mouseMove(brWidget, dragEndX, dragY, 20)
                wait(30)
                studioTc.mouseRelease(brWidget, dragEndX, dragY, Qt.LeftButton)
                wait(80)
                const draggedVal = bgConfig.studioBrightness
                check(draggedVal > 0.25, "Brightness drag did not commit: " + draggedVal)
                bgConfig.resetStudioGrading()
                wait(80)
                if (bgConfig.hasOwnProperty("contentY")) {{
                    bgConfig.contentY = 0
                    wait(80)
                }}

                // 2. Capture neutral baseline
                const desktopStage = findChild(win.contentItem, "backgroundDesktopStage")
                check(desktopStage, "missing backgroundDesktopStage")
                grab(desktopStage, "neutral")

                // 3. 0-FBO Flip H & Flip V pixel proof
                Config.setNestedValue("background.transform.flipH", true)
                wait(160)
                check(!gradedHost.layer.enabled, "Flip H must remain 0-FBO when grading is neutral")
                grab(desktopStage, "flip_h")
                Config.setNestedValue("background.transform.flipH", false)
                Config.setNestedValue("background.transform.flipV", true)
                wait(160)
                check(!gradedHost.layer.enabled, "Flip V must remain 0-FBO when grading is neutral")
                grab(desktopStage, "flip_v")
                Config.setNestedValue("background.transform.flipV", false)
                wait(120)

                // 4. Live Color & Grading (Brightness, Grayscale, Hue/Tint/Vignette)
                Config.setNestedValue("background.grading.brightness", 0.28)
                wait(160)
                check(win.hasActiveGrading && gradedHost.layer.enabled && studioPreview.layer.enabled, "Brightness did not activate grading shader")
                grab(desktopStage, "grade_bright")

                Config.setNestedValue("background.grading.brightness", 0.0)
                Config.setNestedValue("background.grading.saturation", 0.0)
                wait(160)
                grab(desktopStage, "grade_gray")

                Config.setNestedValue("background.grading.saturation", 1.0)
                Config.setNestedValue("background.grading.hue", 120)
                Config.setNestedValue("background.grading.tintStrength", 0.6)
                Config.setNestedValue("background.grading.vignette", 0.95)
                wait(160)
                grab(desktopStage, "grade_vignette")

                bgConfig.resetStudioGrading()
                wait(160)
                check(!win.hasActiveGrading && !gradedHost.layer.enabled && !studioPreview.layer.enabled, "Reset did not restore 0-FBO bypass")

                // 5. Zoom + Wallpaper Position desktop <-> preview parity + post-drag Binding integrity!
                // Use full-size 1280x720 asymmetric 4-quadrant wallpaper
                Config.setNestedValue("background.wallpaperPath", "{large_split_wp}")
                tryVerify(() => win.wallpaperPath === "{large_split_wp}" && !wall.transitionBusy, 4000)
                wait(120)

                // 5a. Zoom 2.0x centered (panX=0, panY=0): ALL 4 quadrants meet at exact center!
                Config.setNestedValues({{
                    "background.pan.zoom": 2.0,
                    "background.pan.x": 0.0,
                    "background.pan.y": 0.0
                }})
                tryVerify(() => win.effectiveHasPan && Math.abs(container.x + win.panTotalX / 2) < 1.5 && Math.abs(container.y + win.panTotalY / 2) < 1.5, 3000)
                wait(260)
                grab(desktopStage, "zoom2_center_desktop")
                grab(panViewport, "zoom2_center_preview")

                // 5b. Zoom 2.0x top-left (panX=+1, panY=+1): entire view is vivid green TL quadrant (ZERO black gap!)
                Config.setNestedValues({{
                    "background.pan.x": 1.0,
                    "background.pan.y": 1.0
                }})
                tryVerify(() => Math.abs(container.x) < 1.5 && Math.abs(container.y) < 1.5, 3000)
                wait(260)
                grab(desktopStage, "zoom2_tl_desktop")
                grab(panViewport, "zoom2_tl_preview")

                // 5c. Zoom 2.0x bottom-right (panX=-1, panY=-1): entire view is magenta BR quadrant (ZERO black gap!)
                Config.setNestedValues({{
                    "background.pan.x": -1.0,
                    "background.pan.y": -1.0
                }})
                tryVerify(() => Math.abs(container.x + win.panTotalX) < 1.5 && Math.abs(container.y + win.panTotalY) < 1.5, 3000)
                wait(260)
                grab(desktopStage, "zoom2_br_desktop")
                grab(panViewport, "zoom2_br_preview")

                // 5d. Zoom 2.0x mixed offset (panX=+0.5, panY=-0.5): quadrant boundary shifts identically on desktop & preview!
                Config.setNestedValues({{
                    "background.pan.x": 0.5,
                    "background.pan.y": -0.5
                }})
                tryVerify(() => Math.abs(container.x - (-win.panTotalX / 2 + 0.5 * win.panTotalX / 2)) < 2.0, 3000)
                wait(260)
                grab(desktopStage, "zoom2_mixed_desktop")
                grab(panViewport, "zoom2_mixed_preview")

                // 5e. Real mouse drag in Studio preview followed by Zoom change & Reset MUST preserve Binding!
                Config.setNestedValues({{
                    "background.pan.zoom": 2.0,
                    "background.pan.x": 0.0,
                    "background.pan.y": 0.0
                }})
                wait(260)
                studioTc.waitForRendering(studioWin.contentItem)
                const cxPrev = Math.round(panDragArea.width * 0.35)
                const cyPrev = Math.round(panDragArea.height * 0.35)
                studioTc.mousePress(panDragArea, cxPrev, cyPrev, Qt.LeftButton)
                wait(40)
                studioTc.mouseMove(panDragArea, cxPrev + 45, cyPrev + 30, 20)
                wait(40)
                studioTc.mouseRelease(panDragArea, cxPrev + 45, cyPrev + 30, Qt.LeftButton)
                wait(140)
                const draggedPanX = Number(Config.options.background.pan.x)
                const draggedPanY = Number(Config.options.background.pan.y)
                check(draggedPanX > 0.15 && draggedPanY > 0.15,
                      "Preview drag did not update pan.x/pan.y: " + draggedPanX + ", " + draggedPanY)
                // Now zoom out & reset -> preview x/y MUST still follow restX/restY (binding intact!)
                Config.setNestedValue("background.pan.zoom", 1.5)
                wait(280)
                check(Math.abs(studioPreview.x - studioPreview.restX) < 2.0 && Math.abs(studioPreview.y - studioPreview.restY) < 2.0,
                      "Preview x/y binding broke after drag + zoom change: x=" + studioPreview.x + " vs restX=" + studioPreview.restX)
                bgConfig.resetStudioPan()
                wait(280)
                check(Math.abs(studioPreview.x) < 1.5 && Math.abs(studioPreview.y) < 1.5,
                      "Preview x/y did not reset cleanly after drag: x=" + studioPreview.x + ", y=" + studioPreview.y)

                // 5f. Simple click without drag in "This wallpaper" scope MUST NOT create an override!
                scopeSel.selected("wallpaper")
                wait(60)
                check(!WallpaperOverrides.hasOverride("{large_split_wp}"), "pre-click override precondition failed")
                studioTc.mouseClick(panDragArea, Math.round(panDragArea.width / 2), Math.round(panDragArea.height / 2), Qt.LeftButton)
                wait(100)
                check(!WallpaperOverrides.hasOverride("{large_split_wp}"), "Clicking preview without dragging created a per-wallpaper override")
                scopeSel.selected("global")
                wait(60)

                // 5g. Mid-animation Zoom + Pan edge containment (no exposed gap even with slow transition duration!)
                Config.setNestedValues({{
                    "background.transition.duration": 2000,
                    "background.pan.zoom": 1.5,
                    "background.pan.x": 0.8,
                    "background.pan.y": 0.0
                }})
                wait(320)
                Config.setNestedValues({{ "background.pan.zoom": 2.8, "background.pan.x": -1.0 }})
                for (let step = 0; step < 5; ++step) {{
                    wait(50)
                    check(container.x <= 0.5 && container.x + container.width >= win.screen.width - 0.5,
                          "Desktop mid-zoom exposed edge gap: x=" + container.x + " w=" + container.width)
                    check(studioPreview.x <= 0.5 && studioPreview.x + studioPreview.width >= panViewport.width - 0.5,
                          "Preview mid-zoom exposed edge gap: x=" + studioPreview.x + " w=" + studioPreview.width)
                }}
                Config.setNestedValues({{
                    "background.transition.duration": 300,
                    "background.pan.zoom": 1.0,
                    "background.pan.x": 0.0,
                    "background.pan.y": 0.0
                }})
                wait(260)

                // 5h. Portrait (720x1280) & Ultrawide (2560x720) Zoom + Position + Flip H/V desktop <-> preview parity!
                Config.setNestedValues({{
                    "background.wallpaperPath": "{portrait_wp}",
                    "background.pan.zoom": 2.0,
                    "background.pan.x": 0.5,
                    "background.pan.y": -0.5
                }})
                tryVerify(() => win.wallpaperPath === "{portrait_wp}" && win.wallpaperWidth === 720 && win.wallpaperHeight === 1280 && !wall.transitionBusy, 4000)
                wait(300)
                grab(desktopStage, "portrait_z2_mixed_desktop")
                grab(panViewport, "portrait_z2_mixed_preview")

                Config.setNestedValues({{
                    "background.wallpaperPath": "{ultrawide_wp}",
                    "background.pan.zoom": 1.0,
                    "background.pan.x": -1.0,
                    "background.pan.y": 0.0
                }})
                tryVerify(() => win.wallpaperPath === "{ultrawide_wp}" && win.wallpaperWidth === 2560 && win.wallpaperHeight === 720 && !wall.transitionBusy, 4000)
                wait(300)
                grab(desktopStage, "uw_z1_right_desktop")
                grab(panViewport, "uw_z1_right_preview")

                Config.setNestedValues({{
                    "background.wallpaperPath": "{large_split_wp}",
                    "background.pan.zoom": 2.0,
                    "background.pan.x": 0.5,
                    "background.pan.y": -0.5,
                    "background.transform.flipH": true,
                    "background.transform.flipV": true
                }})
                tryVerify(() => win.wallpaperPath === "{large_split_wp}" && win.wallpaperWidth === 1280 && !wall.transitionBusy, 4000)
                wait(300)
                grab(desktopStage, "fliphv_z2_mixed_desktop")
                grab(panViewport, "fliphv_z2_mixed_preview")

                Config.setNestedValues({{
                    "background.transform.flipH": false,
                    "background.transform.flipV": false,
                    "background.pan.zoom": 1.0,
                    "background.pan.x": 0.0,
                    "background.pan.y": 0.0
                }})
                wait(220)

                // 6. Scale Mode: Tile desktop <-> preview parity on large (1280x720), portrait (720x1280) + Flip H + Grading, AND small (32x32) incl. alisMelt & internalPreview commit!
                Config.setNestedValue("background.fillMode", "tile")
                tryVerify(() => win.fillMode === "tile" && win.wallpaperWidth === 1280 && win.wallpaperHeight === 720, 4000)
                tryVerify(() => win.tileSourceSize.width === Math.round(win.screen.width * 0.4), 3000)
                tryVerify(() => studioPreview.fillMode === Image.Tile && studioPreview.status === Image.Ready && studioPreview.opacity > 0.99, 4000)
                wait(220)
                grab(desktopStage, "tile_large_desktop")
                grab(panViewport, "tile_large_preview")

                // Portrait Tile + Flip H + Grading parity with alisMelt transitions enabled!
                Config.setNestedValue("background.transition.enable", true)
                Config.setNestedValues({{
                    "background.wallpaperPath": "{portrait_wp}",
                    "background.transform.flipH": true,
                    "background.grading.brightness": 0.16
                }})
                tryVerify(() => win.wallpaperPath === "{portrait_wp}" && !wall.transitionBusy && win.wallpaperWidth === 720, 5000)
                wait(260)
                grab(desktopStage, "tile_portrait_fliph_desktop")
                grab(panViewport, "tile_portrait_fliph_preview")
                Config.setNestedValues({{
                    "background.transform.flipH": false,
                    "background.grading.brightness": 0.0
                }})
                wait(120)

                // Uncached fresh 32x32 tile committed from internalPreviewActive must resolve native 1:1 (0x0 sourceSize)!
                Wallpapers.internalPreviewPath = "{tile_fresh_wp}"
                tryVerify(() => win.wallpaperPath === "{tile_fresh_wp}" && !wall.transitionBusy && win.wallpaperWidth === 32, 5000)
                Config.setNestedValue("background.wallpaperPath", "{tile_fresh_wp}")
                Wallpapers.internalPreviewPath = ""
                tryVerify(() => win.tileSourceSize.width === 0 && win.tileSourceSize.height === 0, 3000)
                wait(220)
                grab(desktopStage, "bg_tile_native")

                // Rapid back-to-back getWallpaperSizeProc queue must complete without deadlocking
                win.queueWallpaperMetricsUpdate("{tile_wp}")
                win.queueWallpaperMetricsUpdate("{split_wp}")
                tryVerify(() => win.activeWallpaperMetricsPath === "" && win.pendingWallpaperMetricsPath === ""
                    && Wallpapers.wallpaperDimensionsFor("{tile_wp}") !== null, 3000)

                Config.setNestedValue("background.transition.enable", false)

                // 6b. Real Animated GIF Fill / Tile / return-to-Fill + small 32x32 GIF Tile (guards against Qt6 QMovie 0x0 black regression!)
                if ("{large_gif_str}".length > 0 && "{small_gif_str}".length > 0) {{
                    Config.setNestedValues({{
                        "background.fillMode": "fill",
                        "background.wallpaperPath": "{large_gif_str}"
                    }})
                    tryVerify(() => win.wallpaperIsGif && win.wallpaperPath === "{large_gif_str}", 4000)
                    wait(320)
                    grab(desktopStage, "gif_fill_large")

                    Config.setNestedValue("background.fillMode", "tile")
                    tryVerify(() => win.fillMode === "tile" && win.wallpaperWidth === 1280 && win.tileSourceSize.width === Math.round(win.screen.width * 0.4), 4000)
                    wait(320)
                    grab(desktopStage, "gif_tile_large_desktop")
                    grab(panViewport, "gif_tile_large_preview")

                    Config.setNestedValue("background.fillMode", "fill")
                    wait(320)
                    grab(desktopStage, "gif_fill_after_tile")

                    Config.setNestedValues({{
                        "background.fillMode": "tile",
                        "background.wallpaperPath": "{small_gif_str}"
                    }})
                    tryVerify(() => win.wallpaperIsGif && win.wallpaperWidth === 32 && win.tileSourceSize.width === 0, 4000)
                    wait(320)
                    grab(desktopStage, "gif_tile_small_desktop")
                }}

                // Backdrop native gate for tile/center
                const bdScope = backdrop.instances[0]
                check(bdScope, "missing backdrop instance")
                Config.setNestedValue("background.backdrop.fillMode", "tile")
                tryCompare(bdScope, "useNativeBackdrop", false, 1500)
                Config.setNestedValue("background.backdrop.fillMode", "center")
                tryCompare(bdScope, "useNativeBackdrop", false, 1500)
                Config.setNestedValue("background.backdrop.fillMode", "fill")
                Config.setNestedValue("background.fillMode", "fill")
                Config.setNestedValue("background.wallpaperPath", "{split_wp}")
                tryVerify(() => win.wallpaperPath === "{split_wp}" && !wall.transitionBusy, 4000)

                // 7. Workspace Blur & Lock Blur sync with Flip H + Grading
                Config.setNestedValue("background.transform.flipH", true)
                Config.setNestedValue("background.grading.brightness", 0.25)
                Config.setNestedValue("background.effects.enableBlur", true)
                Config.setNestedValue("background.effects.blurRadius", 16)
                win.hasWindowsOnCurrentWorkspace = true
                const blurLoader = findChild(win.contentItem, "desktopWallpaperBlurLoader")
                check(blurLoader, "missing desktopWallpaperBlurLoader")
                tryVerify(() => blurLoader.active && blurLoader.status === Loader.Ready && win.blurProgress > 0.9, 3000)
                wait(180)
                grab(blurLoader, "blur_flipped_bright")
                win.hasWindowsOnCurrentWorkspace = false
                Config.setNestedValue("background.effects.enableBlur", false)
                wait(120)

                Config.setNestedValues({{
                    "lock.blur.enable": true,
                    "lock.blur.radius": 20,
                    "lock.blur.extraZoom": 1.0
                }})
                GlobalStates.screenLocked = true
                const lockBlurLoader = findChild(win.contentItem, "desktopLockBlurLoader")
                check(lockBlurLoader, "missing desktopLockBlurLoader")
                tryVerify(() => lockBlurLoader.active && lockBlurLoader.status === Loader.Ready, 3000)
                wait(220)
                grab(lockBlurLoader, "lock_blur_flipped_bright")
                GlobalStates.screenLocked = false
                Config.setNestedValue("lock.blur.enable", false)
                tryCompare(lockBlurLoader, "active", false, 2000)
                Config.setNestedValue("background.transform.flipH", false)
                Config.setNestedValue("background.grading.brightness", 0.0)
                wait(150)

                // 8. Auto-shuffle smart aesthetic randomization on a SINGLE-WALLPAPER folder!
                Config.setNestedValues({{
                    "background.wallpaperPath": "{single_wp}",
                    "background.autoWallpaper.enable": true,
                    "background.autoWallpaper.source": "custom",
                    "background.autoWallpaper.folder": "{single_dir}",
                    "background.autoWallpaper.generateColors": false,
                    "background.autoWallpaper.randomizeEffects": false
                }})
                tryVerify(() => win.wallpaperPath === "{single_wp}" && !wall.transitionBusy, 4000)
                bgConfig.resetStudioGrading()
                wait(80)
                // When randomizeEffects=false, auto-shuffle must NOT touch grading
                Wallpapers._cycleAutoWallpaper()
                wait(260)
                check(!win.hasActiveGrading, "Auto-shuffle modified grading while randomizeEffects was disabled")

                // Enable randomizeEffects=true -> single wallpaper gets curated harmonious looks on every cycle!
                Config.setNestedValue("background.autoWallpaper.randomizeEffects", true)
                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => win.hasActiveGrading && Wallpapers._lastAutoMoodId.length > 0, 3000)
                const mood1 = Wallpapers._lastAutoMoodId
                const gr1 = Object.assign({{}}, WallpaperOverrides.globalDefaults().grading)
                check(GradingRandomizer.validateAestheticGrading(gr1, Appearance.m3colors.darkmode).ok,
                      "Auto-shuffle cycle 1 produced invalid grading: " + JSON.stringify(gr1))
                check(win.wallpaperPath === "{single_wp}", "Single-wallpaper shuffle lost wallpaper path")

                Wallpapers._cycleAutoWallpaper()
                tryVerify(() => Wallpapers._lastAutoMoodId !== mood1, 3000)
                const mood2 = Wallpapers._lastAutoMoodId
                const gr2 = Object.assign({{}}, WallpaperOverrides.globalDefaults().grading)
                check(mood2 !== mood1, "Auto-shuffle repeated same mood on single wallpaper")
                check(GradingRandomizer.validateAestheticGrading(gr2, Appearance.m3colors.darkmode).ok,
                      "Auto-shuffle cycle 2 produced invalid grading: " + JSON.stringify(gr2))

                // Manual Random trigger with Auto-shuffle + Randomize effects ON also varies single-wallpaper look!
                // Also verify stale selectionTarget="backdrop" never mutates main grading when target is implicit!
                Config.setNestedValue("wallpaperSelector.selectionTarget", "backdrop")
                wait(40)
                check(Wallpapers._shouldRandomizeEffectsForShuffle(false, "", "") === false,
                      "Implicit random shuffle must not randomize main grading when selectionTarget is backdrop")
                check(Wallpapers._shouldRandomizeEffectsForShuffle(false, "main", "") === true,
                      "Explicit main random shuffle must randomize grading even when selectionTarget is backdrop")
                Config.setNestedValue("wallpaperSelector.selectionTarget", "main")
                wait(40)
                Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, "", "main")
                tryVerify(() => Wallpapers._lastAutoMoodId !== mood2, 3000)
                const mood3 = Wallpapers._lastAutoMoodId
                check(mood3 !== mood2 && Wallpapers.lastRandomizedMoodLabel.length > 0,
                      "Manual Random with autoWallpaperRandomizeEffects did not cycle harmonious look")

                // Repeated shuffles vary Flip H across true/false, propagate to win.flipH, and never mutate flipV
                let sawFlipTrue = Boolean(win.flipH)
                let sawFlipFalse = !Boolean(win.flipH)
                for (let step = 0; step < 24 && (!sawFlipTrue || !sawFlipFalse); ++step) {{
                    const prevMoodStep = Wallpapers._lastAutoMoodId
                    Wallpapers._cycleAutoWallpaper()
                    tryVerify(() => Wallpapers._lastAutoMoodId !== prevMoodStep, 3000)
                    wait(20)
                    check(win.flipH === WallpaperOverrides.globalDefaults().flipH,
                          "win.flipH out of sync with randomized global flipH")
                    check(win.flipV === false, "Auto-shuffle must never randomize flipV")
                    if (win.flipH) sawFlipTrue = true
                    else sawFlipFalse = true
                }}
                check(sawFlipTrue && sawFlipFalse,
                      "Auto-shuffle did not vary flipH across cycles (true=" + sawFlipTrue + ", false=" + sawFlipFalse + ")")

                // Per-wallpaper auto scope also randomizes flipH alongside grading
                WallpaperOverrides.setOverride("{single_wp}", {{ flipH: false }})
                let ovSawTrue = false
                let ovSawFalse = false
                for (let step = 0; step < 24 && (!ovSawTrue || !ovSawFalse); ++step) {{
                    const genOv = Wallpapers.randomizeWallpaperGrading("{single_wp}", "auto", Appearance.m3colors.darkmode)
                    const resolvedOv = WallpaperOverrides.resolvedFor("{single_wp}")
                    check(genOv && typeof genOv.flipH === "boolean" && resolvedOv.flipH === genOv.flipH,
                          "Per-wallpaper auto randomize did not persist flipH")
                    check(resolvedOv.flipV === false, "Per-wallpaper randomize mutated flipV")
                    if (resolvedOv.flipH) ovSawTrue = true
                    else ovSawFalse = true
                }}
                check(ovSawTrue && ovSawFalse,
                      "Per-wallpaper auto randomize did not vary flipH (true=" + ovSawTrue + ", false=" + ovSawFalse + ")")
                WallpaperOverrides.clearOverride("{single_wp}")
                Wallpapers.clearRandomizedMoodLabel()

                Config.setNestedValues({{
                    "background.autoWallpaper.enable": false,
                    "background.autoWallpaper.randomizeEffects": false,
                    "background.autoWallpaper.source": "",
                    "background.autoWallpaper.folder": "",
                    "background.transform.flipH": false,
                    "background.wallpaperPath": "{split_wp}"
                }})
                bgConfig.resetStudioGrading()
                tryVerify(() => win.wallpaperPath === "{split_wp}" && !wall.transitionBusy, 4000)

                // 9. awww handoff + real .MP4 videoSize + Per-Wallpaper Overrides + 500-LRU
                Config.setNestedValue("background.transition.type", "fade")
                Config.setNestedValue("background.backend.provider", "awww")
                wait(250)
                AwwwBackend.clientAvailable = true
                AwwwBackend.daemonAvailable = true
                tryCompare(win, "externalMainWallpaperEligible", true, 1500)
                WallpaperOverrides.setOverride("{split_wp}", {{ fillMode: "fit" }})
                tryCompare(win, "externalMainWallpaperEligible", false, 1500)
                WallpaperOverrides.clearOverride("{split_wp}")
                tryCompare(win, "externalMainWallpaperEligible", true, 1500)
                Config.setNestedValue("background.backend.provider", "internal")
                Config.setNestedValue("background.transition.type", "alisMelt")
                wait(80)

                if ("{mp4_str}".length > 0) {{
                    Config.setNestedValue("background.wallpaperPath", "{mp4_str}")
                    tryVerify(() => win.wallpaperIsVideo && win.wallpaperWidth === 480 && win.wallpaperHeight === 360, 6000)
                    Config.setNestedValue("background.pan.zoom", 1.5)
                    tryVerify(() => win.panTotalX > 100 && win.panTotalY > 100, 2000)
                    Config.setNestedValue("background.pan.zoom", 1.0)
                    Config.setNestedValue("background.wallpaperPath", "{split_wp}")
                    tryVerify(() => !win.wallpaperIsVideo && !wall.transitionBusy, 4000)
                }}

                WallpaperOverrides.setOverride("{split_wp}", {{
                    fillMode: "tile",
                    flipH: true,
                    grading: {{ brightness: 0.22 }}
                }})
                WallpaperOverrides.flushSave()
                const resSplit = WallpaperOverrides.resolvedFor("{split_wp}")
                const resOther = WallpaperOverrides.resolvedFor("{large_split_wp}")
                check(resSplit.fillMode === "tile" && resSplit.flipH === true && Math.abs(resSplit.grading.brightness - 0.22) < 0.001,
                      "Per-wallpaper override not applied")
                check(resOther.fillMode === "fill" && resOther.flipH === false && Math.abs(resOther.grading.brightness) < 0.001,
                      "Per-wallpaper override leaked")
                check(win.fillMode === "tile" && win.flipH === true, "Background did not react to WallpaperOverrides")
                WallpaperOverrides.clearOverride("{split_wp}")
                WallpaperOverrides.flushSave()

                for (let i = 0; i < 510; ++i)
                    WallpaperOverrides.setField("/tmp/lru_probe_" + i + ".png", "flipH", true)
                check(WallpaperOverrides._order.length === 500 && Object.keys(WallpaperOverrides._entries).length === 500,
                      "LRU cap exceeded 500 entries")
                WallpaperOverrides.clearAll()
                WallpaperOverrides.flushSave()

                // Persist an override to disk for cross-restart reload verification in Run 2
                WallpaperOverrides.setOverride("{split_wp}", {{
                    flipH: true,
                    grading: {{ contrast: 1.25 }}
                }})
                WallpaperOverrides.flushSave()
                wait(100)

                console.info("WP_STUDIO_GL_PASS")
            }} catch (e) {{
                console.error("WP_STUDIO_FAIL", e.message, e.stack)
            }}
            Qt.quit()
        }}
    }}

    Timer {{ interval: 150; running: true; onTriggered: tc.runAll() }}
}}
"""


def _is_green(rgb: tuple[int, int, int]) -> bool:
    return rgb[1] > rgb[0] + 55 and rgb[1] > rgb[2] + 40


def _is_orange(rgb: tuple[int, int, int]) -> bool:
    return rgb[0] > rgb[2] + 100 and rgb[0] > rgb[1] + 40


def _is_blue(rgb: tuple[int, int, int]) -> bool:
    return rgb[2] > rgb[0] + 80 and rgb[2] > rgb[1] + 50


def _is_magenta(rgb: tuple[int, int, int]) -> bool:
    return rgb[0] > rgb[1] + 60 and rgb[2] > rgb[1] + 60


def main() -> int:
    check_contracts_and_shaders()
    print("CONTRACTS_AND_QSB_PASS")

    with tempfile.TemporaryDirectory(prefix="alis-wp-studio-") as td:
        tmp = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (tmp / entry).symlink_to(ROOT / entry)

        wp_dir = tmp / "wallpapers"
        wp_dir.mkdir()
        single_dir = tmp / "single_wp_folder"
        single_dir.mkdir()
        split_wp = wp_dir / "split.png"
        large_split_wp = wp_dir / "large_split_1280x720.png"
        portrait_wp = wp_dir / "portrait_720x1280.png"
        ultrawide_wp = wp_dir / "ultrawide_2560x720.png"
        tile_wp = wp_dir / "TILE32.png"
        tile_fresh_wp = wp_dir / "TILE32_FRESH.png"
        large_gif_wp = wp_dir / "large_1280x720.gif"
        small_gif_wp = wp_dir / "small_32x32.gif"
        single_wp = single_dir / "only_one.png"
        mp4_wp = wp_dir / "CLIP_4X3.MP4"
        _make_split_png(split_wp, 320, 180)
        _make_split_png(large_split_wp, 1280, 720)
        _make_split_png(portrait_wp, 720, 1280)
        _make_split_png(ultrawide_wp, 2560, 720)
        _make_split_png(single_wp, 640, 360)
        _make_tile_png(tile_wp)
        _make_tile_png(tile_fresh_wp)
        has_gifs = _make_split_gif(large_gif_wp, 1280, 720) and _make_split_gif(small_gif_wp, 32, 32)
        has_mp4 = _make_non16x9_mp4(mp4_wp)

        cap_dir = tmp / "captures"
        cap_dir.mkdir()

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
            data["background"]["wallpaperPath"] = str(split_wp)
            data["background"]["transition"]["enable"] = False
            data["background"]["effects"]["enableBlur"] = False
            data["background"]["effects"]["dim"] = 0
            data["background"]["effects"]["dynamicDim"] = 0
            data["background"]["widgets"] = {"clock": {"enable": False}}
            data["appearance"] = data.get("appearance", {})
            data["appearance"]["extraBackgroundTint"] = False

            env.update(QSG_RHI_BACKEND="opengl")

            # 1. OpenGL full pixel + state run
            cfg_payload = json.dumps(data)
            (cfg_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
            (cfg_fw_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
            (tmp / "shell.qml").write_text(
                _build_runtime_qml(
                    split_wp, large_split_wp, portrait_wp, ultrawide_wp,
                    tile_wp, tile_fresh_wp,
                    large_gif_wp if has_gifs else None, small_gif_wp if has_gifs else None,
                    single_dir, single_wp,
                    mp4_wp if has_mp4 else None, cap_dir, is_software=False,
                ),
                encoding="utf-8",
            )
            env.pop("QT_QUICK_BACKEND", None)
            res_gl = run_qs(tmp, env, timeout=65)
            log_gl = res_gl.stdout
            if res_gl.returncode or "WP_STUDIO_GL_PASS" not in log_gl or any(
                err in log_gl for err in ("WP_STUDIO_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "QSGPlainTexture")
            ):
                print("OPENGL RUN FAILED:\n", log_gl)
                return 1

            # Verify OpenGL grabbed pixels!
            neutral_im = QImage(str(cap_dir / "neutral.png"))
            w, h = neutral_im.width(), neutral_im.height()
            qx1, qx2 = w // 4, (w * 3) // 4
            qy1, qy2 = h // 4, (h * 3) // 4

            # Neutral, Flip H, Flip V, Grading, Blur, Lock Blur
            tl_n = _rgb(cap_dir / "neutral.png", qx1, qy1)
            tr_n = _rgb(cap_dir / "neutral.png", qx2, qy1)
            bl_n = _rgb(cap_dir / "neutral.png", qx1, qy2)
            assert _is_green(tl_n), f"Neutral TL expected green, got {tl_n}"
            assert _is_orange(tr_n), f"Neutral TR expected orange, got {tr_n}"
            assert _is_blue(bl_n), f"Neutral BL expected blue, got {bl_n}"

            assert _is_orange(_rgb(cap_dir / "flip_h.png", qx1, qy1))
            assert _is_green(_rgb(cap_dir / "flip_h.png", qx2, qy1))
            assert _is_blue(_rgb(cap_dir / "flip_v.png", qx1, qy1))

            tl_br = _rgb(cap_dir / "grade_bright.png", qx1, qy1)
            assert tl_br[0] > tl_n[0] + 45 and tl_br[1] > tl_n[1] + 40, f"Brightness failed: {tl_n} -> {tl_br}"

            tl_gr = _rgb(cap_dir / "grade_gray.png", qx1, qy1)
            assert max(tl_gr) - min(tl_gr) <= 4, f"Grayscale saturation failed: {tl_gr}"

            corner_v = sum(_rgb(cap_dir / "grade_vignette.png", 6, 6))
            inner_v = sum(_rgb(cap_dir / "grade_vignette.png", qx1, qy1))
            assert corner_v < inner_v - 40, f"Vignette failed: corner={corner_v}, inner={inner_v}"

            tl_blur = _rgb(cap_dir / "blur_flipped_bright.png", qx1, qy1)
            assert tl_blur[0] > tl_blur[2] + 60 and tl_blur[0] > tr_n[0] + 20, f"Blur failed Flip H + Brightness: {tl_blur}"

            lb_r, lb_g, lb_b, lb_a = _rgba(cap_dir / "lock_blur_flipped_bright.png", qx1, qy1)
            assert lb_a >= 250 and lb_r > lb_b + 40, f"Lock blur failed: {(lb_r, lb_g, lb_b, lb_a)}"

            # Zoom 2.0x + Position parity checks (BOTH Desktop AND Preview must match pixel-for-pixel in normalized coordinates!)
            for surface in ("desktop", "preview"):
                im_c = QImage(str(cap_dir / f"zoom2_center_{surface}.png"))
                sw, sh = im_c.width(), im_c.height()
                # Centered 2x zoom: quadrants STILL meet at center!
                assert _is_green(_rgb(cap_dir / f"zoom2_center_{surface}.png", sw // 4, sh // 4)), f"{surface} zoom2 center TL not green"
                assert _is_orange(_rgb(cap_dir / f"zoom2_center_{surface}.png", (sw * 3) // 4, sh // 4)), f"{surface} zoom2 center TR not orange"
                assert _is_blue(_rgb(cap_dir / f"zoom2_center_{surface}.png", sw // 4, (sh * 3) // 4)), f"{surface} zoom2 center BL not blue"
                assert _is_magenta(_rgb(cap_dir / f"zoom2_center_{surface}.png", (sw * 3) // 4, (sh * 3) // 4)), f"{surface} zoom2 center BR not magenta"

                # Top-left (panX=+1, panY=+1): ALL 4 quadrants MUST be vivid green (zero black gap!)
                # Avoid top-right (0.9, 0.1) where the 2.0x zoom badge sits on preview
                for fx, fy in ((0.1, 0.1), (0.85, 0.30), (0.1, 0.9), (0.9, 0.9)):
                    c = _rgb(cap_dir / f"zoom2_tl_{surface}.png", int(sw * fx), int(sh * fy))
                    assert _is_green(c), f"{surface} zoom2 TL ({fx},{fy}) expected green, got {c}"

                # Bottom-right (panX=-1, panY=-1): ALL 4 quadrants MUST be magenta (zero black gap!)
                for fx, fy in ((0.1, 0.1), (0.85, 0.30), (0.1, 0.9), (0.9, 0.9)):
                    c = _rgb(cap_dir / f"zoom2_br_{surface}.png", int(sw * fx), int(sh * fy))
                    assert _is_magenta(c), f"{surface} zoom2 BR ({fx},{fy}) expected magenta, got {c}"

                # Mixed (panX=+0.5, panY=-0.5) at zoom 2.0x:
                # Image center sits at normalized x = 0.75, y = 0.25!
                # So (0.35, 0.12) is TL green, (0.88, 0.20) is TR orange (below badge), (0.35, 0.65) is BL blue, (0.88, 0.65) is BR magenta!
                assert _is_green(_rgb(cap_dir / f"zoom2_mixed_{surface}.png", int(sw * 0.35), int(sh * 0.12))), f"{surface} mixed TL mismatch"
                assert _is_orange(_rgb(cap_dir / f"zoom2_mixed_{surface}.png", int(sw * 0.88), int(sh * 0.22))), f"{surface} mixed TR mismatch"
                assert _is_blue(_rgb(cap_dir / f"zoom2_mixed_{surface}.png", int(sw * 0.35), int(sh * 0.65))), f"{surface} mixed BL mismatch"
                assert _is_magenta(_rgb(cap_dir / f"zoom2_mixed_{surface}.png", int(sw * 0.88), int(sh * 0.65))), f"{surface} mixed BR mismatch"

            # Tile mode parity on LARGE 1280x720 wallpaper (tiles at 0.4x screen width -> 2.5 x 2.5 grid on BOTH desktop & preview!)
            for surface in ("desktop", "preview"):
                im_t = QImage(str(cap_dir / f"tile_large_{surface}.png"))
                tw, th = im_t.width(), im_t.height()
                # Tile 0 spans x=[0, 0.4*tw), y=[0, 0.4*th); Tile 1 spans x=[0.4*tw, 0.8*tw), y=[0, 0.4*th)
                # Inside Tile 0: TL green at (0.10, 0.10), TR orange at (0.30, 0.10), BL blue at (0.10, 0.30)
                # Inside Tile 1 (repeated!): TL green at (0.50, 0.10), TR orange at (0.70, 0.10)
                # Inside Row 1 Tile 0 (repeated vertically!): TL green at (0.10, 0.50)
                c_00_tl = _rgb(cap_dir / f"tile_large_{surface}.png", int(tw * 0.10), int(th * 0.10))
                c_00_tr = _rgb(cap_dir / f"tile_large_{surface}.png", int(tw * 0.30), int(th * 0.10))
                c_00_bl = _rgb(cap_dir / f"tile_large_{surface}.png", int(tw * 0.10), int(th * 0.30))
                c_10_tl = _rgb(cap_dir / f"tile_large_{surface}.png", int(tw * 0.50), int(th * 0.10))
                c_10_tr = _rgb(cap_dir / f"tile_large_{surface}.png", int(tw * 0.70), int(th * 0.10))
                c_01_tl = _rgb(cap_dir / f"tile_large_{surface}.png", int(tw * 0.10), int(th * 0.50))
                assert _is_green(c_00_tl), f"{surface} tile(0,0) TL not green: {c_00_tl} ({tw}x{th})"
                assert _is_orange(c_00_tr), f"{surface} tile(0,0) TR not orange: {c_00_tr}"
                assert _is_blue(c_00_bl), f"{surface} tile(0,0) BL not blue: {c_00_bl}"
                assert _is_green(c_10_tl), f"{surface} tile(1,0) TL did NOT repeat horizontally: {c_10_tl}"
                assert _is_orange(c_10_tr), f"{surface} tile(1,0) TR did NOT repeat horizontally: {c_10_tr}"
                assert _is_green(c_01_tl), f"{surface} tile(0,1) TL did NOT repeat vertically: {c_01_tl}"

            # Portrait, Ultrawide, Flip H/V + Zoom+Pan, and Portrait Tile + Flip H + Grading desktop <-> preview parity!
            def _quad_class(rgb: tuple[int, int, int]) -> str:
                if _is_green(rgb): return "GREEN"
                if _is_orange(rgb): return "ORANGE"
                if _is_blue(rgb): return "BLUE"
                if _is_magenta(rgb): return "MAGENTA"
                return f"OTHER{rgb}"

            parity_pts = ((0.15, 0.15), (0.82, 0.30), (0.15, 0.85), (0.85, 0.85), (0.35, 0.12), (0.88, 0.22), (0.35, 0.65), (0.88, 0.65))
            for pair in ("portrait_z2_mixed", "uw_z1_right", "fliphv_z2_mixed", "tile_portrait_fliph"):
                im_d = QImage(str(cap_dir / f"{pair}_desktop.png"))
                im_p = QImage(str(cap_dir / f"{pair}_preview.png"))
                for fx, fy in parity_pts:
                    cd = _quad_class(_rgb(cap_dir / f"{pair}_desktop.png", int(im_d.width() * fx), int(im_d.height() * fy)))
                    cp = _quad_class(_rgb(cap_dir / f"{pair}_preview.png", int(im_p.width() * fx), int(im_p.height() * fy)))
                    assert cd == cp and not cd.startswith("OTHER"), f"{pair} mismatch at ({fx},{fy}): desktop={cd} preview={cp}"

            # Small 32x32 checkerboard stays native 1:1 on desktop
            t_r1 = _rgb(cap_dir / "bg_tile_native.png", 8, 8)
            t_c1 = _rgb(cap_dir / "bg_tile_native.png", 24, 8)
            t_r2 = _rgb(cap_dir / "bg_tile_native.png", 40, 8)
            assert t_r1[0] > 180 and t_r1[2] < 80, f"Tile (8,8) expected red, got {t_r1}"
            assert t_c1[1] > 180 and t_c1[0] < 80, f"Tile (24,8) expected cyan, got {t_c1}"
            assert t_r2[0] > 180 and t_r2[2] < 80, f"Tile (40,8) expected repeated red, got {t_r2}"

            # Real animated GIF Fill, Tile (large desktop <-> preview), return-to-Fill, and small 32x32 Tile checks!
            if has_gifs:
                for label in ("gif_fill_large", "gif_fill_after_tile"):
                    im_g = QImage(str(cap_dir / f"{label}.png"))
                    gw, gh = im_g.width(), im_g.height()
                    assert _is_green(_rgb(cap_dir / f"{label}.png", gw // 4, gh // 4)), f"{label} TL not green"
                    assert _is_orange(_rgb(cap_dir / f"{label}.png", (gw * 3) // 4, gh // 4)), f"{label} TR not orange"
                    assert _is_blue(_rgb(cap_dir / f"{label}.png", gw // 4, (gh * 3) // 4)), f"{label} BL not blue"
                for surface in ("desktop", "preview"):
                    im_gt = QImage(str(cap_dir / f"gif_tile_large_{surface}.png"))
                    gtw, gth = im_gt.width(), im_gt.height()
                    assert _is_green(_rgb(cap_dir / f"gif_tile_large_{surface}.png", int(gtw * 0.10), int(gth * 0.10))), f"gif_tile_large_{surface} tile(0,0) TL not green"
                    assert _is_orange(_rgb(cap_dir / f"gif_tile_large_{surface}.png", int(gtw * 0.30), int(gth * 0.10))), f"gif_tile_large_{surface} tile(0,0) TR not orange"
                    assert _is_green(_rgb(cap_dir / f"gif_tile_large_{surface}.png", int(gtw * 0.50), int(gth * 0.10))), f"gif_tile_large_{surface} tile(1,0) TL not green"
                    assert _is_green(_rgb(cap_dir / f"gif_tile_large_{surface}.png", int(gtw * 0.10), int(gth * 0.50))), f"gif_tile_large_{surface} tile(0,1) TL not green"
                assert _is_green(_rgb(cap_dir / "gif_tile_small_desktop.png", 8, 8)), "small 32x32 GIF tile (8,8) not green (black 0x0 bug!)"
                assert _is_orange(_rgb(cap_dir / "gif_tile_small_desktop.png", 24, 8)), "small 32x32 GIF tile (24,8) not orange"
                assert _is_green(_rgb(cap_dir / "gif_tile_small_desktop.png", 40, 8)), "small 32x32 GIF tile (40,8) did not repeat"

            # Verify wallpaper-overrides.json file was written cleanly on disk,
            # then inject legacy pre-patch ambientFx & depthParallax keys to prove backward-compatible load on restart
            ov_path = tmp / "state/alis-framework/alis/wallpaper-overrides.json"
            if not ov_path.is_file():
                ov_path = tmp / "state/alis/wallpaper-overrides.json"
            assert ov_path.is_file(), f"wallpaper-overrides.json not persisted under {tmp / 'state'}"
            ov_json = json.loads(ov_path.read_text(encoding="utf-8"))
            assert ov_json.get("version") == 1 and isinstance(ov_json.get("entries"), dict), ov_json
            ov_json["entries"][str(split_wp)]["ambientFx"] = {"preset": "aurora", "syncWithWeather": True}
            ov_json["entries"][str(split_wp)]["depthParallax"] = {"enable": True, "strength": 0.8}
            ov_path.write_text(json.dumps(ov_json, indent=2), encoding="utf-8")

            # 2. Software backend safety + cross-restart WallpaperOverrides reload run
            (cfg_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
            (cfg_fw_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
            (tmp / "shell.qml").write_text(
                _build_runtime_qml(
                    split_wp, large_split_wp, portrait_wp, ultrawide_wp,
                    tile_wp, tile_fresh_wp, None, None, single_dir, single_wp,
                    None, cap_dir, is_software=True,
                ),
                encoding="utf-8",
            )
            env["QT_QUICK_BACKEND"] = "software"
            res_sw = run_qs(tmp, env, timeout=45)
            log_sw = res_sw.stdout
            if res_sw.returncode or "WP_STUDIO_SW_PASS" not in log_sw or any(
                err in log_sw for err in ("WP_STUDIO_FAIL", "ReferenceError:", "TypeError:", "Binding loop")
            ):
                print("SOFTWARE RUN FAILED:\n", log_sw)
                return 1

    print("WALLPAPER_STUDIO_ALL_PASS opengl+pixels+tileParity+zoomPanParity+dragBinding+autoShuffleGrading+overrides+gowallCleanup+software")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
