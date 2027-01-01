#!/usr/bin/env python3
"""Silent runtime & pixel-readback test verifying system-wide wallpaper sync.

Covers:
  1. Static contracts across BootGreeting, LockSurface, Backdrop, AbyssPerimeter,
     AbyssField, AbyssEditStageFrame, AbyssDetachedIslandSurface, AbyssBodyHost,
     AbyssFloatingLiquidPopup, WidgetSurface, SidebarProfileHeader, SessionScreen,
     ShellUpdateOverlay, WallpaperCoverflow, and Dock.
  2. WallpaperOverrides.canonicalPath (file:// + %20 + ?ff=1) and cropRectFor
     composition (combined pan + flipH/flipV matching Background.qml).
  3. Pixel readbacks for SyncedWallpaperView, BootGreeting backdrop (unblurred &
     graded), AbyssEditStageFrame shader output, AbyssField shader output (OpenGL),
     and SidebarProfileHeader (wallpaper mode synced vs custom banner isolated).

Runs silently in both:
  - env -u WAYLAND_DISPLAY -u DISPLAY python3 scripts/test-wallpaper-surfaces-sync-runtime.py
  - env -u WAYLAND_DISPLAY -u DISPLAY python3 scripts/native_test_session.py -- python3 scripts/test-wallpaper-surfaces-sync-runtime.py
"""
from __future__ import annotations

import json
import os
import re
import sys
import tempfile
from pathlib import Path

from PySide6.QtGui import QColor, QImage, QPainter

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import run_qs  # noqa: E402


def _make_quad_png(path: Path, w: int = 320, h: int = 180) -> None:
    """Asymmetric 4-quadrant PNG: TL=RED, TR=BLUE, BL=GREEN, BR=YELLOW."""
    img = QImage(w, h, QImage.Format.Format_RGB32)
    p = QPainter(img)
    p.fillRect(0, 0, w // 2, h // 2, QColor(239, 40, 40))           # TL: RED
    p.fillRect(w // 2, 0, w - w // 2, h // 2, QColor(40, 80, 239))   # TR: BLUE
    p.fillRect(0, h // 2, w // 2, h - h // 2, QColor(40, 207, 60))   # BL: GREEN
    p.fillRect(w // 2, h // 2, w - w // 2, h - h // 2, QColor(239, 239, 40))  # BR: YELLOW
    p.end()
    assert img.save(str(path), "PNG")


def _make_portrait_fit_png(path: Path, w: int = 120, h: int = 360) -> None:
    img = QImage(w, h, QImage.Format.Format_RGB32)
    img.fill(QColor(30, 220, 220))
    assert img.save(str(path), "PNG")


def _make_custom_banner_png(path: Path, w: int = 320, h: int = 120) -> None:
    """Magenta-left / Cyan-right custom banner to verify custom mode ignores desktop overrides."""
    img = QImage(w, h, QImage.Format.Format_RGB32)
    p = QPainter(img)
    p.fillRect(0, 0, w // 2, h, QColor(230, 40, 220))   # LEFT: MAGENTA
    p.fillRect(w // 2, 0, w - w // 2, h, QColor(30, 220, 220))  # RIGHT: CYAN
    p.end()
    assert img.save(str(path), "PNG")


def _rgb(png_path: Path, x: int, y: int) -> tuple[int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load {png_path}"
    c = im.pixelColor(max(0, min(im.width() - 1, x)), max(0, min(im.height() - 1, y)))
    return (c.red(), c.green(), c.blue())


def _sample_quadrants(png_path: Path, y_top_frac: float = 0.25, y_bot_frac: float = 0.75) -> tuple[tuple[int, int, int], tuple[int, int, int], tuple[int, int, int], tuple[int, int, int]]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load {png_path}"
    w, h = im.width(), im.height()
    return (
        _rgb(png_path, w // 4, int(h * y_top_frac)),
        _rgb(png_path, (w * 3) // 4, int(h * y_top_frac)),
        _rgb(png_path, w // 4, int(h * y_bot_frac)),
        _rgb(png_path, (w * 3) // 4, int(h * y_bot_frac)),
    )


def _classify(rgb: tuple[int, int, int], tol: int = 55) -> str:
    r, g, b = rgb
    if r > g + tol and r > b + tol:
        return "RED"
    if b > r + tol and b > g + 35:
        return "BLUE"
    if g > r + tol and g > b + 35:
        return "GREEN"
    if r > b + tol and g > b + tol and abs(r - g) < 55:
        return "YELLOW"
    if r > g + tol and b > g + tol:
        return "MAGENTA"
    if g > r + tol and b > r + tol:
        return "CYAN"
    return f"OTHER({r},{g},{b})"


def _assert_quads(png_path: Path, expected: tuple[str, str, str, str], label: str, y_top_frac: float = 0.25, y_bot_frac: float = 0.75) -> None:
    quads = _sample_quadrants(png_path, y_top_frac, y_bot_frac)
    actual = tuple(_classify(c) for c in quads)
    assert actual == expected, f"{label}: expected {expected}, got {actual} (raw={quads})"


def _make_panelwindow_free_stub(rel_path: str) -> str:
    txt = (ROOT / rel_path).read_text(encoding="utf-8")
    lines = ["import QtQuick", "Item {", "    id: root", "    property bool active: false", "    property var item: null"]
    seen = {"active", "item"}
    for line in txt.splitlines():
        ms = re.match(r"^    (signal\s+\w+.*)", line)
        if ms:
            lines.append("    " + ms.group(1))
            continue
        m = re.match(r"^    ((?:required\s+)?(?:readonly\s+)?property\s+(\S+)\s+(\w+))", line)
        if not m:
            continue
        ptype, pname = m.group(2), m.group(3)
        if pname in seen or pname in (
            "id", "x", "y", "width", "height", "visible", "enabled",
            "opacity", "z", "parent", "data", "children", "anchors",
        ):
            continue
        seen.add(pname)
        if ptype == "bool":
            default = "false"
        elif ptype in ("int", "real", "double"):
            default = "0"
        elif ptype == "string":
            default = '""'
        elif ptype in ("var", "Item", "QtObject", "Component"):
            default = "null"
        elif ptype == "color":
            default = '"transparent"'
        else:
            continue
        lines.append(f"    property {ptype} {pname}: {default}")
    lines.append("    default property alias _stubContent: host.data")
    lines.append("    function open() {}")
    lines.append("    function close() {}")
    lines.append("    function popup() {}")
    lines.append("    function toggle() {}")
    lines.append("    Item { id: host }")
    lines.append("}")
    return "\n".join(lines)


def _copy_modules_with_stubs(src_root: Path, dst_root: Path, stubs: dict[str, str]) -> None:
    dst_root.mkdir(parents=True, exist_ok=True)
    for p in src_root.iterdir():
        rel = str(p.relative_to(ROOT))
        if rel in stubs:
            (dst_root / p.name).write_text(stubs[rel], encoding="utf-8")
        elif p.is_dir() and any(s.startswith(rel + "/") for s in stubs):
            _copy_modules_with_stubs(p, dst_root / p.name, stubs)
        else:
            (dst_root / p.name).symlink_to(p)


def check_static_contracts() -> None:
    contracts = {
        "modules/common/widgets/SyncedWallpaperView.qml": ["WallpaperOverrides.resolvedFor", "WallpaperGrade.frag.qsb", "xScale:", "yScale:"],
        "modules/common/widgets/qmldir": ["SyncedWallpaperView 1.0 SyncedWallpaperView.qml"],
        "services/WallpaperListener.qml": ["function wallpaperPathForScreen("],
        "services/WallpaperOverrides.qml": ["decodeURIComponent", "function hasActiveGrading(", "function cropRectFor("],
        "modules/bootGreeting/BootGreeting.qml": ["WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView", 'objectName: "bootGreetingBackdrop"'],
        "modules/lock/LockSurface.qml": ["WallpaperListener.wallpaperPathForScreen", "WallpaperOverrides.resolvedFor", "lockSafeOffscreenHost", "WallpaperGrade.frag.qsb"],
        "modules/background/Backdrop.qml": ["_mainHasTransformOrGrade", "WallpaperOverrides.resolvedFor", "WallpaperGrade.frag.qsb"],
        "modules/abyss/AbyssPerimeter.qml": ["stageDesktopWallpaperFallback", "sharedFrostedOffscreenHost", "Widgets.SyncedWallpaperView"],
        "modules/abyss/looks/AbyssField.qml": ["WallpaperListener.wallpaperPathForScreen", "fieldGradedOffscreenHost", "WallpaperOverrides.cropRectFor"],
        "modules/abyss/looks/AbyssEditStageFrame.qml": ["WallpaperListener.wallpaperPathForScreen", "editStageGradedOffscreenHost", "WallpaperOverrides.cropRectFor"],
        "modules/abyss/bar/AbyssDetachedIslandSurface.qml": ["WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView"],
        "modules/abyss/AbyssBodyHost.qml": ["WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView", "wallpaperPath: root._floatingWallpaperPath"],
        "modules/abyss/looks/AbyssFloatingLiquidPopup.qml": ["localBackdropOffscreenHost", "SyncedWallpaperView", "WallpaperOverrides.cropRectFor"],
        "modules/background/widgets/WidgetSurface.qml": ["WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView"],
        "modules/sidebarRight/SidebarProfileHeader.qml": ["_useDesktopOverrides", "WallpaperOverrides.resolvedFor", "WallpaperGrade.frag.qsb"],
        "modules/sessionScreen/SessionScreen.qml": ["SyncedWallpaperView", "wallpaperPath: sessionRoot._wallpaperSource"],
        "modules/shellUpdate/ShellUpdateOverlay.qml": ["updateBackdropOffscreenHost", "WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView"],
        "modules/wallpaperSelector/WallpaperCoverflow.qml": ["WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView"],
        "modules/dock/Dock.qml": ["WallpaperListener.wallpaperPathForScreen", "SyncedWallpaperView"],
        "modules/abyss/bar/AbyssBarModule.qml": ["wallpaperPath: detachedPillBg.wallpaperPath"],
        "modules/abyss/bar/AbyssBar.qml": ["wallpaperPath: joinedIslandBody.wallpaperPath"],
    }
    for rel, needles in contracts.items():
        text = (ROOT / rel).read_text(encoding="utf-8")
        for needle in needles:
            assert needle in text, f"{rel} missing contract: {needle}"
    print("WALLPAPER_SURFACES_STATIC_CONTRACTS_PASS")


def _build_qml(quad_wp: Path, space_wp: Path, fit_wp: Path, custom_wp: Path, cap_dir: Path, include_boot_greeting: bool) -> str:
    boot_import = "import qs.modules.bootGreeting\nimport qs.modules.abyss.looks" if include_boot_greeting else "import qs.modules.abyss.looks"
    boot_inst = "BootGreeting { id: bootGreet }" if include_boot_greeting else "Item { id: bootGreet }"
    boot_block = """
                GlobalStates.bootGreetingOpen = true
                const bgPanel = bootGreet.panelWindow
                const bgView = bootGreet.backdropItem
                check(bgPanel && bgView, "missing BootGreeting panel/backdrop")
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                tryVerify(() => bgPanel.visible && bgView.status === Image.Ready, 5000)
                grab(bgView, "greet_neutral")
                AbyssRenderPolicy._testProfileOverride = "balanced"
""" if include_boot_greeting else ""
    boot_fliph = """
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                tryVerify(() => bootGreet.backdropItem.flipH && !bootGreet.backdropItem.flipV, 2000)
                grab(bootGreet.backdropItem, "greet_fliph")
                AbyssRenderPolicy._testProfileOverride = "balanced"
""" if include_boot_greeting else ""
    boot_flipv = """
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                tryVerify(() => !bootGreet.backdropItem.flipH && bootGreet.backdropItem.flipV, 2000)
                grab(bootGreet.backdropItem, "greet_flipv")
                AbyssRenderPolicy._testProfileOverride = "balanced"
""" if include_boot_greeting else ""
    boot_gray = """
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                tryVerify(() => bootGreet.backdropItem.gradeShaderAllowed, 3000)
                grab(bootGreet.backdropItem, "greet_gray")
                AbyssRenderPolicy._testProfileOverride = "balanced"
""" if include_boot_greeting else ""

    return f"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
{boot_import}
import qs.modules.sidebarRight

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int captures: 0

    Window {{
        id: win
        visible: true
        width: 820
        height: 460
        color: "#0b0f14"

        SyncedWallpaperView {{
            id: viewTest
            x: 10; y: 10; width: 320; height: 180
            asynchronous: false
        }}

        AbyssEditStageFrame {{
            id: stageFrame
            x: 350; y: 10; width: 320; height: 180
            warmBackdrop: true
            card: ({{
                p: 1.0,
                x: 140, y: 80, width: 40, height: 20,
                cornerRadius: 4, bezel: 0, dockRadius: 0,
                dockX: 0, dockY: 0, dockWidth: 0, dockHeight: 0
            }})
        }}

        AbyssField {{
            id: fieldTest
            x: 10; y: 210; width: 320; height: 180
            edgeInsets: ({{ left: 160, top: 90, right: 160, bottom: 90 }})
            cornerWidthInsets: ({{ left: 160, top: 90, right: 160, bottom: 90 }})
        }}

        SidebarProfileHeader {{
            id: profileHeader
            x: 350; y: 210; width: 320
            panelVisible: true
            surfaceDialect: "material"
        }}
    }}

    {boot_inst}

    TestCase {{
        id: tc
        when: false
        optional: true

        function check(ok, msg) {{
            if (!ok) throw new Error(msg)
        }}

        function findShader(obj) {{
            if (!obj) return null
            if (obj.hasOwnProperty("wallpaperCrop")) return obj
            const kids = obj.children || []
            for (let i = 0; i < kids.length; ++i) {{
                const f = findShader(kids[i])
                if (f) return f
            }}
            return null
        }}

        function grab(item, label) {{
            wait(180)
            const before = root.captures
            check(item.grabToImage(res => {{
                res.saveToFile("{cap_dir}/" + label + ".png")
                root.captures++
            }}), "grabToImage rejected: " + label)
            tryVerify(() => root.captures > before, 5000)
        }}

        function approx(a, b, msg) {{
            if (Math.abs(a - b) > 0.01)
                throw new Error(msg + " (got " + a + ", expected " + b + ")")
        }}

        function runAll() {{
            try {{
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)
                Wallpapers._cacheWallpaperDimensions("{quad_wp}", 320, 180)

                // 1. Canonical path & cropRectFor unit verification
                const decPath = WallpaperOverrides.canonicalPath("file://{str(space_wp).replace(' ', '%20')}?ff=1#frag")
                check(decPath === "{space_wp}", "canonicalPath failed URL decode/query strip: " + decPath)

                const cPanFlip = WallpaperOverrides.cropRectFor(320, 180, 320, 180, {{
                    fillMode: "fill",
                    flipH: true,
                    flipV: false,
                    pan: {{ x: 1.0, y: 0.0, zoom: 2.0 }}
                }}, false)
                approx(cPanFlip.x, 1.0, "cropRectFor pan+flipH x")
                approx(cPanFlip.z, -0.5, "cropRectFor pan+flipH width")
                approx(cPanFlip.y, 0.25, "cropRectFor pan+flipH y")
                approx(cPanFlip.w, 0.5, "cropRectFor pan+flipH height")

                // Base config: enable Balanced profile so AbyssField glass wallpaper is active
                Config.setNestedValues({{
                    "bar.weather.enable": false,
                    "performance.lowPower": false,
                    "background.effects.enableBlur": false,
                    "background.effects.dim": 0,
                    "background.effects.dynamicDim": 0,
                    "background.backdrop.useMainWallpaper": true,
                    "background.backdrop.useAuroraStyle": false,
                    "background.backdrop.blurRadius": 0,
                    "background.backdrop.dim": 0,
                    "background.backdrop.saturation": 0,
                    "background.backdrop.contrast": 0,
                    "background.backdrop.vignetteEnabled": false,
                    "background.backdrop.fillMode": "fill",
                    "background.transition.enable": false,
                    "background.perWallpaperOverrides.enable": true,
                    "background.wallpaperPath": "{quad_wp}",
                    "background.fillMode": "fill",
                    "background.transform.flipH": false,
                    "background.transform.flipV": false,
                    "background.pan.x": 0.0,
                    "background.pan.y": 0.0,
                    "background.pan.zoom": 1.0,
                    "abyss.surface.opacity": 0.45,
                    "abyss.content.opacity": 0.45,
                    "abyss.content.blurRadius": 8,
                    "abyss.effects.blur.enabled": true,
                    "abyss.effects.blur.radius": 8,
                    "sidebar.right.headerBanner": "wallpaper",
                    "sidebar.right.headerBannerPath": "{custom_wp}"
                }})
                AbyssRenderPolicy._testProfileOverride = "balanced"
                WallpaperOverrides.clearAll()

                viewTest.wallpaperPath = "{quad_wp}"
                viewTest.source = "file://{quad_wp}"
                tryVerify(() => viewTest.status === Image.Ready, 5000)

                // Neutral 0-FBO bypass check
                const gradedHost = viewTest.children[0].children[0]
                check(gradedHost.layer.enabled === false, "SyncedWallpaperView did not bypass FBO when grading is neutral")
                grab(viewTest, "sv_neutral")

                // flipH / flipV / flipHV / pan+zoom / fit / grading on SyncedWallpaperView
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: false }})
                tryVerify(() => viewTest.flipH && !viewTest.flipV, 2000)
                grab(viewTest, "sv_fliph")

                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: false, flipV: true }})
                tryVerify(() => !viewTest.flipH && viewTest.flipV, 2000)
                grab(viewTest, "sv_flipv")

                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: true }})
                tryVerify(() => viewTest.flipH && viewTest.flipV, 2000)
                grab(viewTest, "sv_fliphv")

                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: false, flipV: false, pan: {{ x: -1.0, y: 0.0, zoom: 2.0 }} }})
                tryVerify(() => viewTest.hasPan, 2000)
                grab(viewTest, "sv_pan")

                WallpaperOverrides.setOverride("{fit_wp}", {{ fillMode: "fit", flipH: false, flipV: false }})
                viewTest.wallpaperPath = "{fit_wp}"
                viewTest.source = "file://{fit_wp}"
                tryVerify(() => viewTest.status === Image.Ready && viewTest.effectiveFillMode === "fit", 5000)
                grab(viewTest, "sv_fit")

                // Restore quad_wp + BootGreeting & SidebarProfileHeader & StageFrame & Field checks
                viewTest.wallpaperPath = "{quad_wp}"
                viewTest.source = "file://{quad_wp}"
                tryVerify(() => viewTest.status === Image.Ready, 5000)
                WallpaperOverrides.clearAll()

                {boot_block}

                const bannerClip = findChild(profileHeader, "sidebarProfileBanner")
                const bannerGradedHost = findChild(profileHeader, "sidebarProfileBannerGradedHost")
                const bannerImg = findChild(profileHeader, "sidebarProfileBannerImage")
                check(bannerClip && bannerGradedHost && bannerImg, "missing sidebarProfileBanner")
                tryVerify(() => bannerImg.status === Image.Ready && bannerImg.opacity >= 0.99 && bannerClip.height > 20, 5000)

                const stagePass = findShader(stageFrame)
                const fieldPass = findShader(fieldTest)
                check(stagePass && fieldPass, "missing ShaderEffect pass on stageFrame/fieldTest")

                // 2. Neutral synced across BootGreeting, StageFrame, Field (in GL), SidebarProfileHeader
                tryVerify(() => stageFrame.wallpaperReady && !stageFrame.nextWallpaperReady, 5000)
                grab(win.GraphicsInfo.api === GraphicsInfo.Software ? bannerGradedHost : bannerClip, "profile_neutral")
                if (win.GraphicsInfo.api !== GraphicsInfo.Software) {{
                    grab(stageFrame, "stage_neutral")
                    tryVerify(() => fieldTest.wallpaperReady, 5000)
                    check(fieldPass.wallpaperCrop.z > 0 && fieldPass.wallpaperCrop.w > 0, "AbyssField crop neutral mismatch")
                    grab(fieldTest, "field_neutral")
                }}

                // 3. flipH = true across all surfaces simultaneously
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: false }})
                tryVerify(() => profileHeader._bannerFlipH === true, 2000)
                {boot_fliph}
                grab(win.GraphicsInfo.api === GraphicsInfo.Software ? bannerGradedHost : bannerClip, "profile_fliph")
                if (win.GraphicsInfo.api !== GraphicsInfo.Software) {{
                    grab(stageFrame, "stage_fliph")
                    approx(stagePass.wallpaperCrop.x, 1.0, "StageFrame flipH crop x mismatch")
                    approx(stagePass.wallpaperCrop.z, -1.0, "StageFrame flipH crop z mismatch")
                    approx(fieldPass.wallpaperCrop.x, 1.0, "AbyssField flipH crop x mismatch")
                    approx(fieldPass.wallpaperCrop.z, -1.0, "AbyssField flipH crop z mismatch")
                    grab(fieldTest, "field_fliph")
                }}

                // 4. flipV = true on BootGreeting & StageFrame
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: false, flipV: true }})
                {boot_flipv}
                if (win.GraphicsInfo.api !== GraphicsInfo.Software) {{
                    grab(stageFrame, "stage_flipv")
                }}

                // 5. OpenGL WallpaperGrade grayscale (saturation: 0) across SyncedWallpaperView, BootGreeting, StageFrame, Field, ProfileHeader
                if (win.GraphicsInfo.api !== GraphicsInfo.Software) {{
                    WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: false, flipV: false, grading: {{ saturation: 0.0, brightness: 0.0 }} }})
                    tryVerify(() => viewTest.gradeShaderAllowed, 3000)
                    grab(viewTest, "sv_gray")
                    {boot_gray}
                    grab(stageFrame, "stage_gray")
                    grab(fieldTest, "field_gray")
                    grab(bannerClip, "profile_gray")
                }} else {{
                    console.info("SURFACES_SYNC_GRADING_SKIPPED_SOFTWARE")
                }}

                // 6. Custom banner isolation: SidebarProfileHeader bannerMode === "custom" stays unflipped & colored!
                WallpaperOverrides.setOverride("{quad_wp}", {{ flipH: true, flipV: false, grading: {{ saturation: 0.0 }} }})
                Config.setNestedValue("sidebar.right.headerBanner", "custom")
                tryVerify(() => String(bannerImg.source).indexOf("custom_banner") >= 0 && bannerImg.status === Image.Ready && bannerImg.opacity >= 0.99, 5000)
                grab(win.GraphicsInfo.api === GraphicsInfo.Software ? bannerGradedHost : bannerClip, "profile_custom_isolated")

                console.info("WALLPAPER_SURFACES_SYNC_PASS", win.GraphicsInfo.api === GraphicsInfo.Software ? "software" : "rhi")
                Qt.quit()
            }} catch (e) {{
                console.error("WALLPAPER_SURFACES_SYNC_FAIL", e && e.stack ? e.stack : String(e))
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


def main() -> int:
    check_static_contracts()
    with tempfile.TemporaryDirectory(prefix="alis-wp-surfaces-sync-") as td:
        tmp = Path(td)
        env = dict(os.environ)
        has_virtual_wl = bool(env.get("ALIS_TEST_WAYLAND_SOCKET")) and bool(env.get("WAYLAND_DISPLAY"))
        for entry in ("services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations", "scripts"):
            (tmp / entry).symlink_to(ROOT / entry)
        if has_virtual_wl:
            (tmp / "modules").symlink_to(ROOT / "modules")
        else:
            stubs = {
                "modules/common/widgets/ContextMenu.qml": _make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
            }
            _copy_modules_with_stubs(ROOT / "modules", tmp / "modules", stubs)

        wp_dir = tmp / "wallpapers"
        wp_dir.mkdir()
        quad_wp = wp_dir / "split.png"
        space_wp = wp_dir / "my split image.png"
        fit_wp = wp_dir / "fit.png"
        custom_wp = wp_dir / "custom_banner.png"
        _make_quad_png(quad_wp, 320, 180)
        _make_quad_png(space_wp, 320, 180)
        _make_portrait_fit_png(fit_wp, 120, 360)
        _make_custom_banner_png(custom_wp, 320, 120)

        cap_dir = tmp / "captures"
        cap_dir.mkdir()

        cfg_dir = tmp / "config/alis"
        cfg_fw_dir = tmp / "config/alis-framework/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg_fw_dir.mkdir(parents=True, exist_ok=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["panelFamily"] = "abyss"
        data["bar"]["weather"] = {"enable": False}
        data["background"]["wallpaperPath"] = str(quad_wp)
        cfg_payload = json.dumps(data)
        (cfg_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
        (cfg_fw_dir / "config.json").write_text(cfg_payload, encoding="utf-8")

        env.pop("QT_QUICK_BACKEND", None)
        if has_virtual_wl:
            env["QT_QPA_PLATFORM"] = "wayland"
            env["QSG_RHI_BACKEND"] = "opengl"
        else:
            env["QT_QPA_PLATFORM"] = "offscreen"

        (tmp / "shell.qml").write_text(_build_qml(quad_wp, space_wp, fit_wp, custom_wp, cap_dir, has_virtual_wl), encoding="utf-8")
        res = run_qs(tmp, env, timeout=45)
        if res.returncode or "WALLPAPER_SURFACES_SYNC_PASS" not in res.stdout or any(
            err in res.stdout for err in ("WALLPAPER_SURFACES_SYNC_FAIL", "ReferenceError:", "TypeError:", "Binding loop")
        ):
            print(f"RUN FAILED (rc={res.returncode}):\n", res.stdout)
            return 1

        # Verify SyncedWallpaperView pixels
        _assert_quads(cap_dir / "sv_neutral.png", ("RED", "BLUE", "GREEN", "YELLOW"), "sv_neutral")
        _assert_quads(cap_dir / "sv_fliph.png", ("BLUE", "RED", "YELLOW", "GREEN"), "sv_fliph")
        _assert_quads(cap_dir / "sv_flipv.png", ("GREEN", "YELLOW", "RED", "BLUE"), "sv_flipv")
        _assert_quads(cap_dir / "sv_fliphv.png", ("YELLOW", "GREEN", "BLUE", "RED"), "sv_fliphv")
        _assert_quads(cap_dir / "sv_pan.png", ("BLUE", "BLUE", "YELLOW", "YELLOW"), "sv_pan")

        im_fit = QImage(str(cap_dir / "sv_fit.png"))
        assert _classify(_rgb(cap_dir / "sv_fit.png", im_fit.width() // 2, im_fit.height() // 2)) == "CYAN", "sv_fit center not CYAN"
        assert max(_rgb(cap_dir / "sv_fit.png", 4, im_fit.height() // 2)) < 40, "sv_fit left edge not letterboxed"

        # Verify BootGreeting backdrop pixels (Wayland backend)
        if has_virtual_wl:
            _assert_quads(cap_dir / "greet_neutral.png", ("RED", "BLUE", "GREEN", "YELLOW"), "greet_neutral")
            _assert_quads(cap_dir / "greet_fliph.png", ("BLUE", "RED", "YELLOW", "GREEN"), "greet_fliph")
            _assert_quads(cap_dir / "greet_flipv.png", ("GREEN", "YELLOW", "RED", "BLUE"), "greet_flipv")

        # Verify SidebarProfileHeader wallpaper mode vs custom banner isolation (sample upper third away from bottom gradient)
        p_neu = _sample_quadrants(cap_dir / "profile_neutral.png", 0.25, 0.25)
        assert (_classify(p_neu[0]), _classify(p_neu[1])) == ("RED", "BLUE"), f"profile_neutral mismatch: {p_neu}"
        p_fh = _sample_quadrants(cap_dir / "profile_fliph.png", 0.25, 0.25)
        assert (_classify(p_fh[0]), _classify(p_fh[1])) == ("BLUE", "RED"), f"profile_fliph mismatch: {p_fh}"

        p_cust = _sample_quadrants(cap_dir / "profile_custom_isolated.png", 0.25, 0.25)
        assert (_classify(p_cust[0]), _classify(p_cust[1])) == ("MAGENTA", "CYAN"), f"profile_custom_isolated corrupted by desktop overrides: {p_cust}"

        # Verify OpenGL shaders (AbyssEditStageFrame + AbyssField + WallpaperGrade across all surfaces)
        if "SURFACES_SYNC_GRADING_SKIPPED_SOFTWARE" not in res.stdout:
            _assert_quads(cap_dir / "stage_neutral.png", ("RED", "BLUE", "GREEN", "YELLOW"), "stage_neutral", 0.15, 0.85)
            _assert_quads(cap_dir / "stage_fliph.png", ("BLUE", "RED", "YELLOW", "GREEN"), "stage_fliph", 0.15, 0.85)
            _assert_quads(cap_dir / "stage_flipv.png", ("GREEN", "YELLOW", "RED", "BLUE"), "stage_flipv", 0.15, 0.85)

            for g_name in ("sv_gray.png", "greet_gray.png", "stage_gray.png", "profile_gray.png"):
                im_g = QImage(str(cap_dir / g_name))
                c_g = _rgb(cap_dir / g_name, im_g.width() // 4, int(im_g.height() * 0.2))
                assert sum(c_g) > 45, f"{g_name} unexpectedly black: {c_g}"
                assert max(c_g) - min(c_g) <= 12, f"{g_name} not grayscale: {c_g}"

            # AbyssField glass pixels (muted tint + 14% wallpaper sample) shift quadrant dominant channel on flipH & turn gray on saturation=0
            f_tl = _rgb(cap_dir / "field_neutral.png", 80, 45)
            f_tr = _rgb(cap_dir / "field_neutral.png", 240, 45)
            fh_tl = _rgb(cap_dir / "field_fliph.png", 80, 45)
            fh_tr = _rgb(cap_dir / "field_fliph.png", 240, 45)
            assert f_tl[0] > f_tl[2] + 5 and f_tr[2] > f_tr[0] + 5, f"field_neutral tint wrong: TL={f_tl} TR={f_tr}"
            assert fh_tl[2] > fh_tl[0] + 5 and fh_tr[0] > fh_tr[2] + 5, f"field_fliph did not flip wallpaper glass: TL={fh_tl} TR={fh_tr}"
            fg_tl = _rgb(cap_dir / "field_gray.png", 80, 45)
            assert abs(fg_tl[0] - fg_tl[2]) <= 12, f"field_gray did not apply WallpaperGrade grayscale: {fg_tl}"
        elif has_virtual_wl:
            print("ERROR: shader grading unexpectedly skipped under virtual Wayland OpenGL")
            return 1

        mode_tag = "virtual-wayland-gl" if has_virtual_wl else "offscreen"
        print(f"WALLPAPER_SURFACES_SYNC_ALL_PASS ({mode_tag})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
