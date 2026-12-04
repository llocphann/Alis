#!/usr/bin/env python3
"""Comprehensive silent regression + OpenGL pixel suite for Part 2: Screen Edge Modules.

Covers:
1. Modern vector BatteryGlyph + BatteryIndicator (horizontal, vertical bar, rotated side edges)
   and AbyssCornerWrapContent batteryComp (BatteryGlyph + dynamic charging/AC/power-profile state).
2. Coexistence of cornerWrap + detached (detached curved L-bend islands) across all 4 corners,
   auto-hide slide clearance, and contour-hugging MultiEffect shadow (zero inner quadrant occlusion).
3. Upstream iNiR-adapted AbyssDetachedIslandSurface (frosted 0.25x wallpaper backdrop, stepped
   tonal AbyssStyle.surface + ColorUtils.tonalStep hover lift, 1px glass rim + curved top specular
   catchlight, and shadow across circle, linear pill, and detached curved L-bend).
4. All 6 Screen Edge module icon fixes:
   - Standardized Resources icons (CPU=memory, RAM=storage, GPU=developer_board, Temp=thermostat, Load=monitoring)
   - Resource.qml inner circular progress icon scaled to 0.58x ring diameter (zero clipping)
   - SysTrayItem.qml 1:1 square icon locked inside full hit-target bounds (both normal & monochrome)
   - AbyssCornerWrapContent activeWindowComp SmartAppIcon + desktop_windows fallback
   - Bonus QOL: WidgetManagerPanel _parseInspectorTarget handles "outputName::layoutKey" strings
"""
from __future__ import annotations

import json
import math
import os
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


def _png_chunk(tag: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(tag + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)


def write_png(path: Path, width: int, height: int, pixels: bytes, color_type: int = 2) -> None:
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
            assert bit_depth == 8 and interlace == 0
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


def _sample_mean_rgb(w: int, h: int, rgba: bytes, cx: int, cy: int, radius: int = 2) -> tuple[float, float, float]:
    sr = sg = sb = cnt = 0
    for y in range(max(0, cy - radius), min(h, cy + radius + 1)):
        for x in range(max(0, cx - radius), min(w, cx + radius + 1)):
            off = (y * w + x) * 4
            sr += rgba[off]
            sg += rgba[off + 1]
            sb += rgba[off + 2]
            cnt += 1
    assert cnt > 0
    return (sr / cnt, sg / cnt, sb / cnt)


def _make_vibrant_wallpaper(path: Path, w: int = 960, h: int = 540) -> None:
    rgb = bytearray(w * h * 3)
    for y in range(h):
        ny = y / max(1.0, h - 1)
        for x in range(w):
            nx = x / max(1.0, w - 1)
            r = int(42 + 125 * math.sin(nx * 3.14159) ** 2 * (0.45 + 0.55 * ny) + 75 * math.exp(-((nx - 0.72) ** 2 + (ny - 0.30) ** 2) / 0.045))
            g = int(68 + 110 * (1.0 - ny) * (0.35 + 0.65 * nx) + 80 * math.exp(-((nx - 0.25) ** 2 + (ny - 0.35) ** 2) / 0.05))
            b = int(112 + 110 * (1.0 - 0.45 * ny) + 32 * math.sin(nx * 6.283))
            off = (y * w + x) * 3
            rgb[off] = max(0, min(255, r))
            rgb[off + 1] = max(0, min(255, g))
            rgb[off + 2] = max(0, min(255, b))
    write_png(path, w, h, bytes(rgb), color_type=2)


def test_static_icon_and_qol_contracts() -> None:
    bar_res = (REPO / "modules/bar/Resources.qml").read_text(encoding="utf-8")
    vbar_res = (REPO / "modules/verticalBar/Resources.qml").read_text(encoding="utf-8")
    res_popup = (REPO / "modules/bar/ResourcesPopup.qml").read_text(encoding="utf-8")
    cw = (REPO / "modules/abyss/bar/AbyssCornerWrapContent.qml").read_text(encoding="utf-8")
    bar_cfg = (REPO / "modules/settings/BarConfig.qml").read_text(encoding="utf-8")
    svc_cfg = (REPO / "modules/settings/ServicesConfig.qml").read_text(encoding="utf-8")
    res_item = (REPO / "modules/bar/Resource.qml").read_text(encoding="utf-8")
    vres_item = (REPO / "modules/verticalBar/Resource.qml").read_text(encoding="utf-8")
    tray_item = (REPO / "modules/bar/SysTrayItem.qml").read_text(encoding="utf-8")
    wmp = (REPO / "modules/background/widgets/WidgetManagerPanel.qml").read_text(encoding="utf-8")

    for name, src in (
        ("bar/Resources.qml", bar_res),
        ("verticalBar/Resources.qml", vbar_res),
        ("bar/ResourcesPopup.qml", res_popup),
        ("AbyssCornerWrapContent.qml", cw),
        ("settings/BarConfig.qml", bar_cfg),
    ):
        assert "planner_review" not in src, f"{name} still uses legacy planner_review icon"
        assert "memory_alt" not in src, f"{name} still uses legacy memory_alt icon"
        assert '"storage"' in src, f"{name} missing standardized RAM icon 'storage'"
        assert '"memory"' in src, f"{name} missing standardized CPU icon 'memory'"
        assert '"developer_board"' in src, f"{name} missing standardized GPU icon 'developer_board'"

    assert "memory_alt" not in svc_cfg and '"developer_board"' in svc_cfg, "ServicesConfig GPU switch must use developer_board"
    assert '"monitoring"' in res_popup, "ResourcesPopup Load header missing 'monitoring' icon"
    assert '"thermostat"' in bar_res and '"thermostat"' in res_popup and '"thermostat"' in cw
    assert "resourceCircProg.implicitSize * 0.58" in res_item, "Resource.qml must scale ring icon to 0.58x"
    assert "resourceProgress.implicitSize * 0.58" in vres_item and "width: resourceProgress.implicitSize" in vres_item, (
        "verticalBar/Resource.qml must wrap MaterialSymbol at implicitSize and scale to 0.58x"
    )
    assert "Shared.BatteryGlyph" in cw, "AbyssCornerWrapContent batteryComp must use BatteryGlyph"
    assert '"battery_full"' not in cw, "AbyssCornerWrapContent must not hardcode static battery_full"
    assert '"energy_savings_leaf"' in cw and '"local_fire_department"' in cw and '"battery_std"' in cw and '"power"' in cw
    assert "SmartAppIcon" in cw and '"desktop_windows"' in cw and '"web_asset"' not in cw, "AbyssCornerWrapContent activeWindowComp must use SmartAppIcon + desktop_windows"
    assert (
        "readonly property real iconExtent:" in tray_item
        and "width: root.iconExtent" in tray_item
        and "height: width" in tray_item
        and 'objectName: "sysTrayFallbackGlyph"' in tray_item
    )
    assert "function _parseInspectorTarget(raw)" in wmp and 'text.indexOf("::")' in wmp

    # Borderless floating modules + floating hover popups + fade contracts
    island_surf = (REPO / "modules/abyss/bar/AbyssDetachedIslandSurface.qml").read_text(encoding="utf-8")
    body_host = (REPO / "modules/abyss/AbyssBodyHost.qml").read_text(encoding="utf-8")
    geom_js = (REPO / "modules/abyss/looks/AbyssGeometry.js").read_text(encoding="utf-8")
    surf_ctrl = (REPO / "modules/abyss/AbyssSurfaceController.qml").read_text(encoding="utf-8")
    perim_qml = (REPO / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    popup_pres = (REPO / "modules/abyss/AbyssGenericPopupPresenter.qml").read_text(encoding="utf-8")
    assert "border.width: 0" in island_surf and "strokeWidth: 0" in island_surf
    assert "abyssDetachedSpecularRim" not in island_surf and "abyssDetachedCornerWrapSpecularRim" not in island_surf
    assert "property bool floatingPopup: false" in body_host and "floatingCardRect" in body_host
    assert 'objectName: "abyssFloatingPopupSurface"' in body_host and "floatingPopupSourceBridge(" in geom_js
    assert "rec.floating !== true" in surf_ctrl
    assert "floatingPopup: !followEdgebarCornerAnchor" in perim_qml and "sourceDetached:" in perim_qml
    assert "latchedFloatingPopup" in popup_pres and "scheduleDesktopEditStageSync()" in perim_qml

    # Harmonized battery icon + uniform icon module spacing & Edit Abyss Layout contracts
    bat_glyph = (REPO / "modules/bar/BatteryGlyph.qml").read_text(encoding="utf-8")
    bat_ind = (REPO / "modules/bar/BatteryIndicator.qml").read_text(encoding="utf-8")
    sys_tray = (REPO / "modules/bar/SysTray.qml").read_text(encoding="utf-8")
    status_ind = (REPO / "modules/bar/BarStatusIndicators.qml").read_text(encoding="utf-8")
    xkb_ind = (REPO / "modules/bar/HyprlandXkbIndicator.qml").read_text(encoding="utf-8")
    weather_bar = (REPO / "modules/bar/weather/WeatherBar.qml").read_text(encoding="utf-8")
    distro_icon = (REPO / "modules/bar/DistroIcon.qml").read_text(encoding="utf-8")
    res_item_dot_Metrics = (REPO / "modules/bar/Resource.qml").read_text(encoding="utf-8")
    abyss_slider = (REPO / "modules/abyss/looks/AbyssSlider.qml").read_text(encoding="utf-8")
    abyss_editor = (REPO / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")
    abyss_layout = (REPO / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8")
    assert "statusBadgeHalo" not in bat_glyph and "positiveTerminal.x + positiveTerminal.width + root.statusGap" in bat_glyph
    assert "fill: root.isCharging ? 1 : 0" in bat_glyph and "root.isCharging" in bat_ind
    assert "(root.showSeparator ? 12 : 10) * Appearance.sizes.barModuleScale" in sys_tray
    assert "columnSpacing: 10 * Appearance.sizes.barModuleScale" in status_ind and "Layout.rightMargin:" in status_ind
    assert "Appearance.font.pixelSize.larger" in xkb_ind and "fill: 0" in xkb_ind
    assert "rowLayout.implicitWidth + 6 * Appearance.sizes.barModuleScale" in weather_bar
    assert "markSize + 6 * Appearance.sizes.barModuleScale" in distro_icon
    assert 'text: "99"' in res_item_dot_Metrics
    assert "Slider.SnapAlways" in abyss_slider and "applyEditorGap(" in abyss_editor
    assert "function reflowGapClusters(" in abyss_layout and "hasUnselectedWithAlignment" in abyss_layout

    node_check = r"""
const assert = require('assert');
const vm = require('vm');
const fs = require('fs');
const ctx = {};
vm.createContext(ctx);
vm.runInContext(fs.readFileSync('modules/abyss/looks/AbyssLayout.js', 'utf8'), ctx);
const opts = { gap: 10, depth: 36, size: 1, edgeThickness: 10, edgeWidthAffectsModules: { top: false }, edgeSizes: { top: 1.0 } };
const W = 1920, H = 1080;
const mFree = ctx.normalize([
  { id: 'distroIcon', kind: 'distroIcon', edge: 'top', alignment: 'start', position: 0.01 },
  { id: 'resources', kind: 'resources', edge: 'top', alignment: 'free', position: 0.08 },
  { id: 'activeWindow', kind: 'activeWindow', edge: 'top', alignment: 'free', position: 0.16 },
  { id: 'workspaces', kind: 'workspaces', edge: 'top', alignment: 'center', position: 0.5 },
], 'top');
// Snap resources + activeWindow directly next to distroIcon at oldGap=10
const rInit = ctx.geometry(mFree, W, H, opts, 1).reduce((a, r) => (a[r.id] = r, a), {});
const sResPos = (rInit.distroIcon.along + rInit.distroIcon.span + 10 + rInit.resources.span / 2) / W;
const sAwPos = (rInit.distroIcon.along + rInit.distroIcon.span + 10 + rInit.resources.span + 10 + rInit.activeWindow.span / 2) / W;
const snapped = mFree.map(p => p.id === 'resources' ? { ...p, position: sResPos } : (p.id === 'activeWindow' ? { ...p, position: sAwPos } : p));
// Shrink 10 -> 4 symmetrically
const shrunk = ctx.reflowGapClusters(snapped, 10, 4, W, H, opts, 1);
const rShrunk = ctx.geometry(shrunk, W, H, { ...opts, gap: 4 }, 1).reduce((a, r) => (a[r.id] = r, a), {});
assert.ok(Math.abs((rShrunk.resources.along - (rShrunk.distroIcon.along + rShrunk.distroIcon.span)) - 4) < 0.5, 'shrink distro->res gap failed');
assert.ok(Math.abs((rShrunk.activeWindow.along - (rShrunk.resources.along + rShrunk.resources.span)) - 4) < 0.5, 'shrink res->aw gap failed');
// Expand 4 -> 14 symmetrically
const expanded = ctx.reflowGapClusters(shrunk, 4, 14, W, H, { ...opts, gap: 4 }, 1);
const rExp = ctx.geometry(expanded, W, H, { ...opts, gap: 14 }, 1).reduce((a, r) => (a[r.id] = r, a), {});
assert.ok(Math.abs((rExp.resources.along - (rExp.distroIcon.along + rExp.distroIcon.span)) - 14) < 0.5, 'expand distro->res gap failed');
assert.ok(Math.abs((rExp.activeWindow.along - (rExp.resources.along + rExp.resources.span)) - 14) < 0.5, 'expand res->aw gap failed');
// alignEdgeModules non-hijack guard when unselected module already holds 'center'
const modsConflict = ctx.normalize([
  { id: 'clock', kind: 'clock', edge: 'top', alignment: 'free', position: 0.25 },
  { id: 'weather', kind: 'weather', edge: 'top', alignment: 'free', position: 0.35 },
  { id: 'workspaces', kind: 'workspaces', edge: 'top', alignment: 'center', position: 0.50 },
], 'top');
const alignedNoHijack = ctx.alignEdgeModules(modsConflict, ['clock', 'weather'], 'top', 'center', W, H, opts, 1);
assert.equal(alignedNoHijack.rejected, '');
assert.equal(alignedNoHijack.placements.find(p => p.id === 'clock').alignment, 'free');
assert.equal(alignedNoHijack.placements.find(p => p.id === 'weather').alignment, 'free');
assert.equal(alignedNoHijack.placements.find(p => p.id === 'workspaces').alignment, 'center');
// When no unselected 'center' exists, aligns persistently as 'center'
const alignedPersist = ctx.alignEdgeModules(modsConflict.filter(m => m.id !== 'workspaces'), ['clock', 'weather'], 'top', 'center', W, H, opts, 1);
assert.equal(alignedPersist.placements.find(p => p.id === 'clock').alignment, 'center');
assert.equal(alignedPersist.placements.find(p => p.id === 'weather').alignment, 'center');
console.log('ABYSS_GAP_REFLOW_AND_ALIGN_PASS');
"""
    subprocess.run(["node", "-e", node_check], cwd=str(REPO), check=True, timeout=10)

    print("SCREEN_EDGE_STATIC_CONTRACTS_PASS")


def test_quickshell_opengl_runtime_and_visuals() -> None:
    assert shutil.which("qs"), "qs binary required for runtime visual verification"
    dump_dir_env = os.environ.get("ALIS_PART2_DUMP_DIR", "").strip()
    dump_dir = Path(dump_dir_env) if dump_dir_env else None
    if dump_dir:
        dump_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="alis-part2-rt-") as td:
        tmp = Path(td)
        for entry in ("services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (tmp / entry).symlink_to(REPO / entry)
        (tmp / "modules").symlink_to(REPO / "modules")

        cfg_dir = tmp / "config/alis"
        cfg_dir.mkdir(parents=True)
        cfg = json.loads((REPO / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["shellUpdates"]["enabled"] = False
        cfg["abyss"]["surface"]["opacity"] = 0.78
        cfg["abyss"]["effects"]["blur"]["enabled"] = True
        cfg["abyss"]["effects"]["blur"]["radius"] = 12
        cfg["abyss"]["effects"]["surfaceHighlight"] = 0.5
        (cfg_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        wp_path = tmp / "wallpaper.png"
        _make_vibrant_wallpaper(wp_path, 960, 540)

        checker_path = tmp / "checker.png"
        checker_rgb = bytearray(960 * 540 * 3)
        for y in range(540):
            for x in range(960):
                c = ((x // 16) + (y // 16)) % 2
                off = (y * 960 + x) * 3
                checker_rgb[off : off + 3] = bytes((250, 90, 50) if c == 0 else (35, 195, 245))
        write_png(checker_path, 960, 540, bytes(checker_rgb), color_type=2)

        out_islands = (dump_dir / "detached_islands.png") if dump_dir else (tmp / "detached_islands.png")
        out_frosted = (dump_dir / "frosted_checker.png") if dump_dir else (tmp / "frosted_checker.png")
        out_light = (dump_dir / "light_and_zero_opacity.png") if dump_dir else (tmp / "light_and_zero_opacity.png")
        out_battery = (dump_dir / "battery_states.png") if dump_dir else (tmp / "battery_states.png")
        out_icons = (dump_dir / "resources_systray_icons.png") if dump_dir else (tmp / "resources_systray_icons.png")
        out_float_popup = (dump_dir / "floating_popup.png") if dump_dir else (tmp / "floating_popup.png")

        shell_qml = f"""
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.UPower
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.bar as SharedBar
import qs.modules.verticalBar as VBar
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import qs.modules.abyss as Abyss
import qs.modules.background.widgets as BgWidgets

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    readonly property string wpUrl: "file://{wp_path}"
    readonly property string checkerUrl: "file://{checker_path}"

    Window {{
        id: win
        visible: true
        width: 960
        height: 540
        color: "#111318"

        // 1. Detached Floating Islands showcase over colorful wallpaper (all 4 L-bends + circle + pills + hover)
        Item {{
            id: islandsScene
            width: 960
            height: 540

            Image {{
                id: bgWp
                anchors.fill: parent
                source: root.wpUrl
                fillMode: Image.PreserveAspectCrop
                cache: false
            }}

            // Circle detached icon (42x42)
            AbyssDetachedIslandSurface {{
                id: circleIsland
                x: 240; y: 24; width: 42; height: 42
                shape: "circle"
                hovered: false
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            MaterialSymbol {{
                anchors.centerIn: circleIsland
                text: "waves"
                iconSize: 20
                color: AbyssStyle.accent
            }}

            // Linear horizontal pill (unhovered)
            AbyssDetachedIslandSurface {{
                id: pillNormal
                x: 310; y: 24; width: 168; height: 42
                shape: "pill"
                hovered: false
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            Row {{
                anchors.centerIn: pillNormal
                spacing: 8
                SharedBar.BatteryGlyph {{
                    anchors.verticalCenter: parent.verticalCenter
                    percentage: 0.72
                    isCharging: true
                    isPluggedIn: true
                    isLow: false
                    scaleFactor: 1.0
                }}
                StyledText {{
                    anchors.verticalCenter: parent.verticalCenter
                    text: "72% · 14:35"
                    font.pixelSize: 13
                    font.weight: Font.Medium
                    font.features: ({{ "tnum": 1 }})
                    color: Appearance.colors.colOnLayer0
                }}
            }}

            // Linear horizontal pill (hovered -> subtle ColorUtils.tonalStep lift)
            AbyssDetachedIslandSurface {{
                id: pillHovered
                x: 500; y: 24; width: 168; height: 42
                shape: "pill"
                hovered: true
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            StyledText {{
                anchors.centerIn: pillHovered
                text: "Hovered Island"
                font.pixelSize: 13
                font.weight: Font.Medium
                color: Appearance.colors.colOnLayer0
            }}

            // All 4 Detached Curved L-Bends (floating at inset 24,24 with 42px arm thickness)
            AbyssDetachedIslandSurface {{
                id: bendTL
                x: 24; y: 24; width: 156; height: 156
                shape: "cornerWrap"
                wrapCorner: "topLeft"
                wrapThickness: 42
                wrapArcRadius: 22
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            AbyssCornerWrapContent {{
                x: bendTL.x; y: bendTL.y; width: bendTL.width; height: bendTL.height
                kind: "battery"
                outputName: "OFFSCREEN-1"
                detached: true
                wrapCorner: "topLeft"
                wrapThickness: 42
                wrapArcRadius: 22
                contentScale: 1.0
            }}

            AbyssDetachedIslandSurface {{
                id: bendTR
                x: 960 - 24 - 156; y: 24; width: 156; height: 156
                shape: "cornerWrap"
                wrapCorner: "topRight"
                wrapThickness: 42
                wrapArcRadius: 22
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            AbyssCornerWrapContent {{
                x: bendTR.x; y: bendTR.y; width: bendTR.width; height: bendTR.height
                kind: "resources"
                outputName: "OFFSCREEN-1"
                detached: true
                wrapCorner: "topRight"
                wrapThickness: 42
                wrapArcRadius: 22
                contentScale: 1.0
            }}

            AbyssDetachedIslandSurface {{
                id: bendBL
                x: 24; y: 540 - 24 - 156; width: 156; height: 156
                shape: "cornerWrap"
                wrapCorner: "bottomLeft"
                wrapThickness: 42
                wrapArcRadius: 22
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            AbyssCornerWrapContent {{
                x: bendBL.x; y: bendBL.y; width: bendBL.width; height: bendBL.height
                kind: "clock"
                outputName: "OFFSCREEN-1"
                detached: true
                wrapCorner: "bottomLeft"
                wrapThickness: 42
                wrapArcRadius: 22
                contentScale: 1.0
            }}

            AbyssDetachedIslandSurface {{
                id: bendBR
                x: 960 - 24 - 156; y: 540 - 24 - 156; width: 156; height: 156
                shape: "cornerWrap"
                wrapCorner: "bottomRight"
                wrapThickness: 42
                wrapArcRadius: 22
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.wpUrl
            }}
            AbyssCornerWrapContent {{
                id: bendBRContent
                x: bendBR.x; y: bendBR.y; width: bendBR.width; height: bendBR.height
                kind: "activeWindow"
                outputName: "OFFSCREEN-1"
                detached: true
                wrapCorner: "bottomRight"
                wrapThickness: 42
                wrapArcRadius: 22
                contentScale: 1.0
            }}
        }}

        // 2. Battery States & Orientations showcase
        Rectangle {{
            id: batteryScene
            x: 0; y: 0; width: 620; height: 220
            visible: false
            color: Appearance.colors.colLayer0Base

            Column {{
                anchors.centerIn: parent
                spacing: 12

                Row {{
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 24

                    // 1% critical/low
                    Row {{
                        spacing: 6
                        SharedBar.BatteryGlyph {{
                            id: glyph1Pct
                            anchors.verticalCenter: parent.verticalCenter
                            percentage: 0.01
                            isCharging: false; isPluggedIn: false; isNotCharging: false; isChargeLimited: false; isFullyCharged: false; isLow: true
                        }}
                        StyledText {{ anchors.verticalCenter: parent.verticalCenter; text: "1%"; color: Appearance.colors.colError; font.pixelSize: 13; font.features: ({{ "tnum": 1 }}) }}
                    }}
                    // 15% low
                    Row {{
                        spacing: 6
                        SharedBar.BatteryGlyph {{
                            id: glyph15Pct
                            anchors.verticalCenter: parent.verticalCenter
                            percentage: 0.15
                            isCharging: false; isPluggedIn: false; isNotCharging: false; isChargeLimited: false; isFullyCharged: false; isLow: true
                        }}
                        StyledText {{ anchors.verticalCenter: parent.verticalCenter; text: "15%"; color: Appearance.colors.colError; font.pixelSize: 13; font.features: ({{ "tnum": 1 }}) }}
                    }}
                    // 50% charging (bolt)
                    Row {{
                        spacing: 6
                        SharedBar.BatteryGlyph {{
                            id: glyph50Chg
                            anchors.verticalCenter: parent.verticalCenter
                            percentage: 0.50
                            isCharging: true; isPluggedIn: true; isNotCharging: false; isChargeLimited: false; isFullyCharged: false; isLow: false
                        }}
                        StyledText {{ anchors.verticalCenter: parent.verticalCenter; text: "50%"; color: Appearance.colors.colPrimary; font.pixelSize: 13; font.features: ({{ "tnum": 1 }}) }}
                    }}
                    // 80% AC held / charge limited (power)
                    Row {{
                        spacing: 6
                        SharedBar.BatteryGlyph {{
                            id: glyph80Ac
                            anchors.verticalCenter: parent.verticalCenter
                            percentage: 0.80
                            isCharging: false; isPluggedIn: true; isNotCharging: true; isChargeLimited: true; isFullyCharged: false; isLow: false
                        }}
                        StyledText {{ anchors.verticalCenter: parent.verticalCenter; text: "80%"; color: Appearance.colors.colSecondary; font.pixelSize: 13; font.features: ({{ "tnum": 1 }}) }}
                    }}
                    // 100% normal
                    Row {{
                        spacing: 6
                        SharedBar.BatteryGlyph {{
                            id: glyph100Norm
                            anchors.verticalCenter: parent.verticalCenter
                            percentage: 1.0
                            isCharging: false; isPluggedIn: false; isNotCharging: false; isChargeLimited: false; isFullyCharged: false; isLow: false
                        }}
                        StyledText {{ anchors.verticalCenter: parent.verticalCenter; text: "100%"; color: Appearance.colors.colOnLayer0; font.pixelSize: 13; font.features: ({{ "tnum": 1 }}) }}
                    }}
                }}

                Row {{
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 32

                    SharedBar.BatteryIndicator {{
                        id: batHoriz
                        contentRotation: 0
                    }}
                    SharedBar.BatteryIndicator {{
                        id: batVertBar
                        vertical: true
                    }}
                    Item {{
                        width: 44; height: 48
                        SharedBar.BatteryIndicator {{
                            id: batLeftRot
                            anchors.centerIn: parent
                            contentRotation: -90
                            rotation: -90
                        }}
                    }}
                    Item {{
                        width: 44; height: 48
                        SharedBar.BatteryIndicator {{
                            id: batRightRot
                            anchors.centerIn: parent
                            contentRotation: 90
                            rotation: 90
                        }}
                    }}
                }}

                // User-scale (bar.height=32, contentScale=0.8125) top-right bar icon cluster harmony
                Rectangle {{
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: userRightStrip.implicitWidth * 0.8125 + 24
                    height: 30
                    radius: 15
                    color: "#0b0f0d"
                    Row {{
                        id: userRightStrip
                        anchors.centerIn: parent
                        scale: 0.8125
                        spacing: 10 * 0.8
                        MaterialSymbol {{ anchors.verticalCenter: parent.verticalCenter; text: "mic_off"; iconSize: Math.round(Appearance.font.pixelSize.larger * 0.8); color: Appearance.colors.colOnLayer0 }}
                        MaterialSymbol {{ anchors.verticalCenter: parent.verticalCenter; text: "touchpad_mouse"; fill: 0; iconSize: Math.round(Appearance.font.pixelSize.larger * 0.8); color: Appearance.colors.colOnLayer0 }}
                        MaterialSymbol {{ anchors.verticalCenter: parent.verticalCenter; text: "network_wifi"; iconSize: Math.round(Appearance.font.pixelSize.larger * 0.8); color: Appearance.colors.colOnLayer0 }}
                        MaterialSymbol {{ anchors.verticalCenter: parent.verticalCenter; text: "bluetooth"; iconSize: Math.round(Appearance.font.pixelSize.larger * 0.8); color: Appearance.colors.colOnLayer0 }}
                        SharedBar.BatteryGlyph {{
                            id: glyphUserAcHeld
                            anchors.verticalCenter: parent.verticalCenter
                            scaleFactor: 0.8
                            percentage: 0.80
                            isCharging: false; isPluggedIn: true; isNotCharging: true; isChargeLimited: true; isFullyCharged: false; isLow: false
                        }}
                        StyledText {{ anchors.verticalCenter: parent.verticalCenter; text: "80%"; color: Appearance.colors.colOnLayer0; font.pixelSize: Math.round(Appearance.font.pixelSize.small * 0.8) }}
                        SharedBar.BatteryGlyph {{
                            id: glyphUserCharging
                            anchors.verticalCenter: parent.verticalCenter
                            scaleFactor: 0.8
                            percentage: 0.50
                            isCharging: true; isPluggedIn: true; isNotCharging: false; isChargeLimited: false; isFullyCharged: false; isLow: false
                        }}
                    }}
                }}
            }}
        }}

        // 3. Resources ring icons (bar + verticalBar) + SysTray 1:1 square icon showcase (normal & monochrome)
        Rectangle {{
            id: iconsScene
            x: 0; y: 0; width: 560; height: 140
            visible: false
            color: Appearance.colors.colLayer0Base

            Row {{
                anchors.centerIn: parent
                spacing: 16

                SharedBar.Resource {{
                    id: resRam
                    iconName: "storage"
                    percentage: 0.64
                }}
                SharedBar.Resource {{
                    id: resTemp
                    iconName: "thermostat"
                    percentage: 0.52
                }}
                SharedBar.Resource {{
                    id: resCpu
                    iconName: "memory"
                    percentage: 0.38
                }}
                SharedBar.Resource {{
                    id: resGpu
                    iconName: "developer_board"
                    percentage: 0.25
                }}
                VBar.Resource {{
                    id: vbarResCpu
                    anchors.verticalCenter: parent.verticalCenter
                    iconName: "memory"
                    percentage: 0.62
                }}

                // Stretched 18x44 hit box testing SysTrayItem 1:1 square lock
                Rectangle {{
                    width: 18; height: 44
                    color: Qt.alpha(Appearance.colors.colPrimary, 0.16)
                    radius: 4
                    SharedBar.SysTrayItem {{
                        id: trayStretchedV
                        anchors.fill: parent
                        item: null
                    }}
                }}
                // Stretched 44x18 hit box testing SysTrayItem 1:1 square lock
                Rectangle {{
                    width: 44; height: 18
                    anchors.verticalCenter: parent.verticalCenter
                    color: Qt.alpha(Appearance.colors.colPrimary, 0.16)
                    radius: 4
                    SharedBar.SysTrayItem {{
                        id: trayStretchedH
                        anchors.fill: parent
                        item: null
                    }}
                }}
            }}
        }}

        // 4. High-contrast checkerboard frosted backdrop + mirrored 4-corner parity + 1.8x bottomLeft specular rim
        Item {{
            id: frostedScene
            width: 960; height: 540
            visible: false
            Image {{
                anchors.fill: parent
                source: root.checkerUrl
                fillMode: Image.PreserveAspectCrop
                cache: false
            }}
            AbyssDetachedIslandSurface {{
                id: chkPill
                x: 240; y: 24; width: 168; height: 42
                shape: "pill"; hovered: false
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.checkerUrl
            }}
            AbyssDetachedIslandSurface {{
                id: chkBendTL
                x: 24; y: 24; width: 140; height: 140
                shape: "cornerWrap"; wrapCorner: "topLeft"; wrapThickness: 42; wrapArcRadius: 24
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.checkerUrl
            }}
            AbyssDetachedIslandSurface {{
                id: chkBendTR
                x: 960 - 24 - 140; y: 24; width: 140; height: 140
                shape: "cornerWrap"; wrapCorner: "topRight"; wrapThickness: 42; wrapArcRadius: 24
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.checkerUrl
            }}
            AbyssCornerWrapContent {{
                x: chkBendTR.x; y: chkBendTR.y; width: chkBendTR.width; height: chkBendTR.height
                kind: "cava"; outputName: "OFFSCREEN-1"; editing: true; detached: true
                wrapCorner: "topRight"; wrapThickness: 42; wrapArcRadius: 24; contentScale: 1.0
                moduleRotation: 180
            }}
            // Extreme 1.8x bottomLeft (149x149 t=75.6): verifies exact capsule specular rim with ZERO floating arch above y=540-24-149!
            AbyssDetachedIslandSurface {{
                id: chkBendBL18
                x: 24; y: 540 - 24 - 149; width: 149; height: 149
                shape: "cornerWrap"; wrapCorner: "bottomLeft"; wrapThickness: 75.6; wrapArcRadius: 24.48
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.checkerUrl
            }}
            AbyssDetachedIslandSurface {{
                id: chkBendBR
                x: 960 - 24 - 111; y: 540 - 24 - 111; width: 111; height: 111
                shape: "cornerWrap"; wrapCorner: "bottomRight"; wrapThickness: 42; wrapArcRadius: 24.48
                screenX: x; screenY: y; screenWidth: 960; screenHeight: 540
                wallpaperUrlOverride: root.checkerUrl
            }}
            AbyssCornerWrapContent {{
                x: chkBendBR.x; y: chkBendBR.y; width: chkBendBR.width; height: chkBendBR.height
                kind: "clock"; outputName: "OFFSCREEN-1"; detached: true
                wrapCorner: "bottomRight"; wrapThickness: 42; wrapArcRadius: 24.48; contentScale: 1.0
            }}
        }}

        // 5. Light mode + surfaceOpacity=0 no-blur verification (zero dark oval smudge, borderless floating surfaces)
        Item {{
            id: lightZeroScene
            width: 520; height: 220
            visible: false
            Rectangle {{ anchors.fill: parent; color: "#e8ecf2" }}
            AbyssDetachedIslandSurface {{
                id: zeroOpPill
                x: 24; y: 24; width: 168; height: 42
                shape: "pill"; hovered: false
                screenX: x; screenY: y; screenWidth: 520; screenHeight: 220
            }}
            AbyssDetachedIslandSurface {{
                id: zeroOpBendBL
                x: 240; y: 24; width: 140; height: 140
                shape: "cornerWrap"; wrapCorner: "bottomLeft"; wrapThickness: 42; wrapArcRadius: 22
                screenX: x; screenY: y; screenWidth: 520; screenHeight: 220
            }}
        }}

        // 6. Floating hover popup scene (borderless detached pill + floating fade popup, excluded from AbyssField)
        Item {{
            id: floatPopupScene
            width: 520; height: 240
            visible: false
            Rectangle {{ anchors.fill: parent; color: "#151c19" }}
            AbyssDetachedIslandSurface {{
                id: floatSourcePill
                x: 56; y: 12; width: 112; height: 30
                shape: "pill"; hovered: true
                screenX: x; screenY: y; screenWidth: 520; screenHeight: 240
            }}
            Abyss.AbyssSurfaceController {{
                id: floatCtrl
                outputName: "OFFSCREEN-FLOAT"
                outputWidth: 520; outputHeight: 240
                edgeInsets: ({{ left: 8, top: 46, right: 8, bottom: 8 }})
                presented: true
                presentationItem: floatPopupScene
            }}
            Item {{
                id: floatPopupSampleItem
                parent: floatPopupHost.contentParent
                anchors.fill: parent
                implicitWidth: 152; implicitHeight: 84
                StyledText {{
                    anchors.centerIn: parent
                    text: "Floating Fade Popup"
                    color: "#e2ece6"
                    font.pixelSize: 13
                }}
            }}
            Abyss.AbyssBodyHost {{
                id: floatPopupHost
                anchors.fill: parent
                identity: "floatingTestPopup"
                controller: floatCtrl
                edge: "top"
                edgeInsets: floatCtrl.edgeInsets
                along: 40; span: 180; depth: 112; padding: 14
                floatingPopup: true
                includeEdgeConnection: true
                connectionSourceRect: Qt.rect(floatSourcePill.x, floatSourcePill.y, floatSourcePill.width, floatSourcePill.height)
                animatePresentation: false
                open: true
                externalProgress: 0.5
                embeddedItem: floatPopupSampleItem
            }}
        }}

        // Bonus QOL: WidgetManagerPanel _parseInspectorTarget verification
        BgWidgets.WidgetManagerPanel {{
            id: wmpProbe
            visible: false
            outputName: "DP-1"
            canvasWidth: 1280
            canvasHeight: 720
        }}
    }}

    function findByObjectName(item, target) {{
        if (!item) return null
        if (item.objectName === target) return item
        if (item.textMask) {{
            const tm = findByObjectName(item.textMask, target)
            if (tm) return tm
        }}
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {{
            const f = findByObjectName(kids[i], target)
            if (f) return f
        }}
        return null
    }}

    function assertTrue(cond, msg) {{
        if (!cond) {{
            console.error("PART2_RUNTIME_FAIL", msg)
            Qt.exit(1)
        }}
    }}

    property int step: 0

    Timer {{
        id: driver
        interval: 450
        running: true
        repeat: false
        onTriggered: {{
            if (root.step === 0) {{
                // Verify AbyssDetachedIslandSurface hover tonal lift (strictly ~2.2% HSL, NEVER white washout!)
                const baseCol = Qt.color(pillNormal.resolvedFillColor)
                const hovCol = Qt.color(pillHovered.resolvedFillColor)
                root.assertTrue(hovCol.hslLightness !== baseCol.hslLightness, "hovered island must lift tonal lightness")
                root.assertTrue(Math.abs(hovCol.hslLightness - baseCol.hslLightness) <= 0.05, "hover lift must stay subtle (~2.2% HSL), got delta=" + (hovCol.hslLightness - baseCol.hslLightness))
                root.assertTrue(hovCol.hslLightness < 0.95, "hover island must never wash out to white")
                root.assertTrue(bendTL.isCornerWrap && bendTR.isCornerWrap && bendBL.isCornerWrap && bendBR.isCornerWrap, "all 4 detached bends active")
                root.assertTrue(bendTL._cornerWrapFrostedReady, "detached L-bend frosted backdrop must be active even with physicalShadow ON")
                const pillLin = root.findByObjectName(pillNormal, "abyssDetachedLinearSurface")
                const tlShape = root.findByObjectName(bendTL, "abyssDetachedCornerWrapShape")
                root.assertTrue(pillLin && pillLin.border.width === 0, "detached linear pill must be borderless")
                root.assertTrue(tlShape && tlShape.strokeWidth === 0, "detached cornerWrap must be borderless")
                root.assertTrue(!root.findByObjectName(pillNormal, "abyssDetachedSpecularRim"), "specular rim must be removed from detached pill")
                root.assertTrue(!root.findByObjectName(bendTL, "abyssDetachedCornerWrapSpecularRim"), "specular rim must be removed from detached L-bend")

                // Verify ActiveWindow cornerWrap fallback icon (desktop_windows, zero web_asset)
                const awDesk = root.findByObjectName(bendBRContent, "cornerWrapActiveWindowDesktopIcon")
                root.assertTrue(awDesk && awDesk.text === "desktop_windows", "activeWindow cornerWrap fallback must be desktop_windows")

                // Verify WidgetManagerPanel _parseInspectorTarget
                const p1 = wmpProbe._parseInspectorTarget("DP-1::github")
                const p2 = wmpProbe._parseInspectorTarget("clock")
                const p3 = wmpProbe._parseInspectorTarget({{ outputName: "HDMI-A-1", layoutKey: "notes" }})
                root.assertTrue(p1 && p1.outputName === "DP-1" && p1.layoutKey === "github", "failed parsing output::key")
                root.assertTrue(p2 && p2.outputName === "" && p2.layoutKey === "clock", "failed parsing bare key")
                root.assertTrue(p3 && p3.outputName === "HDMI-A-1" && p3.layoutKey === "notes", "failed parsing object req")

                // Grab PNG #1: Detached Islands over wallpaper
                islandsScene.grabToImage(res => {{
                    root.assertTrue(res.saveToFile("{out_islands}"), "failed saving detached_islands.png")
                    islandsScene.visible = false
                    batteryScene.visible = true
                    root.step = 1
                    driver.interval = 180
                    driver.restart()
                }})
            }} else if (root.step === 1) {{
                // Verify BatteryGlyph levels & badges while batteryScene is visible
                const fill1 = root.findByObjectName(glyph1Pct, "batteryGlyphFill")
                const badge1 = root.findByObjectName(glyph1Pct, "batteryGlyphStatusBadge")
                const badge50 = root.findByObjectName(glyph50Chg, "batteryGlyphStatusBadge")
                const icon50 = root.findByObjectName(glyph50Chg, "batteryGlyphStatusIcon")
                const term50 = root.findByObjectName(glyph50Chg, "batteryGlyphTerminal")
                const badge80 = root.findByObjectName(glyph80Ac, "batteryGlyphStatusBadge")
                const icon80 = root.findByObjectName(glyph80Ac, "batteryGlyphStatusIcon")
                const term80 = root.findByObjectName(glyph80Ac, "batteryGlyphTerminal")
                const fill100 = root.findByObjectName(glyph100Norm, "batteryGlyphFill")
                root.assertTrue(fill1 && fill1.width >= 2, "1% battery fill must remain visible (>=2px), got " + (fill1 ? fill1.width : -1))
                root.assertTrue(badge1 && !badge1.visible, "normal discharging battery must hide status badge")
                root.assertTrue(badge50 && badge50.visible && icon50 && icon50.text === "bolt" && icon50.fill === 1, "charging battery must show solid bolt icon")
                root.assertTrue(term50 && badge50.x >= term50.x + term50.width && icon50.iconSize >= 11, "charging bolt must sit crisp outside positive terminal, not squished inside fill track")
                root.assertTrue(badge80 && badge80.visible && icon80 && icon80.text === "power" && icon80.fill === 0, "AC held battery must show outlined power icon")
                root.assertTrue(term80 && badge80.x >= term80.x + term80.width && icon80.iconSize >= 11, "AC held power icon must sit outside positive terminal")
                root.assertTrue(fill100 && fill100.width >= fill1.width * 5, "100% battery fill must span track")

                // Verify BatteryIndicator orientations
                root.assertTrue(!batHoriz.verticalContent && batHoriz.implicitWidth > 40, "horizontal BatteryIndicator dimensions invalid: " + batHoriz.implicitWidth)
                root.assertTrue(batVertBar.verticalContent && batVertBar.implicitHeight >= 24, "vertical bar BatteryIndicator dimensions invalid: " + batVertBar.implicitHeight)
                root.assertTrue(batLeftRot.verticalContent && batRightRot.verticalContent, "rotated side-edge BatteryIndicator must use verticalContent")
                root.assertTrue(batHoriz.Accessible.name.includes("%"), "BatteryIndicator Accessible.name missing %")

                batteryScene.grabToImage(res => {{
                    root.assertTrue(res.saveToFile("{out_battery}"), "failed saving battery_states.png")
                    batteryScene.visible = false
                    iconsScene.visible = true
                    root.step = 2
                    driver.interval = 180
                    driver.restart()
                }})
            }} else if (root.step === 2) {{
                // Verify Resource.qml & verticalBar/Resource.qml ring icon scale (~0.58x)
                const ramIcon = root.findByObjectName(resRam, "resourceRingIcon")
                root.assertTrue(ramIcon && ramIcon.text === "storage" && ramIcon.iconSize <= 13 && ramIcon.iconSize >= 10,
                    "Resource ring icon size invalid: " + (ramIcon ? (ramIcon.text + " @" + ramIcon.iconSize) : "null"))
                const vbarIcon = root.findByObjectName(vbarResCpu, "verticalResourceRingIcon")
                root.assertTrue(vbarIcon && vbarIcon.text === "memory" && vbarIcon.iconSize <= 12 && vbarIcon.iconSize >= 9,
                    "verticalBar/Resource ring icon size invalid: " + (vbarIcon ? (vbarIcon.text + " @" + vbarIcon.iconSize) : "null"))

                // Verify SysTrayItem 1:1 square lock inside stretched 18x44 and 44x18 containers (normal, fallback, AND monochrome)
                const sqV = root.findByObjectName(trayStretchedV, "sysTraySquareIcon")
                const sqH = root.findByObjectName(trayStretchedH, "sysTraySquareIcon")
                const fbV = root.findByObjectName(trayStretchedV, "sysTrayFallbackGlyph")
                const monoV = root.findByObjectName(trayStretchedV, "sysTrayMonochromeLoader")
                const monoH = root.findByObjectName(trayStretchedH, "sysTrayMonochromeLoader")
                root.assertTrue(sqV && sqV.width === sqV.height && sqV.width === 18,
                    "vertical stretched SysTrayItem must stay 18x18 square, got " + (sqV ? (sqV.width + "x" + sqV.height) : "null"))
                root.assertTrue(sqH && sqH.width === sqH.height && sqH.width === 18,
                    "horizontal stretched SysTrayItem must stay 18x18 square, got " + (sqH ? (sqH.width + "x" + sqH.height) : "null"))
                root.assertTrue(fbV && fbV.width === fbV.height && fbV.width === 18,
                    "fallback SysTrayItem glyph must stay 18x18 square")
                Config.options.bar.tray.monochromeIcons = true
                root.assertTrue(trayStretchedV.useMonochromeIcon && monoV && monoV.width === monoV.height && monoV.width === 18,
                    "monochrome vertical stretched SysTrayItem must stay 18x18 square")
                root.assertTrue(trayStretchedH.useMonochromeIcon && monoH && monoH.width === monoH.height && monoH.width === 18,
                    "monochrome horizontal stretched SysTrayItem must stay 18x18 square")
                Config.options.bar.tray.monochromeIcons = false

                iconsScene.grabToImage(res => {{
                    root.assertTrue(res.saveToFile("{out_icons}"), "failed saving resources_systray_icons.png")
                    iconsScene.visible = false
                    Config.options.abyss.surface.opacity = 0.55
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 14
                    frostedScene.visible = true
                    root.step = 3
                    driver.interval = 350
                    driver.restart()
                }})
            }} else if (root.step === 3) {{
                root.assertTrue(chkBendTL._cornerWrapFrostedReady && chkBendTR._cornerWrapFrostedReady && chkBendBL18._cornerWrapFrostedReady && chkBendBR._cornerWrapFrostedReady,
                    "all 4 detached cornerWrap frosted backdrops must be ready with physicalShadow ON")
                frostedScene.grabToImage(res => {{
                    root.assertTrue(res.saveToFile("{out_frosted}"), "failed saving frosted_checker.png")
                    frostedScene.visible = false
                    Appearance.m3colors.darkmode = false
                    Appearance.m3colors.m3surface = "#f5f7fb"
                    Appearance.m3colors.m3background = "#f5f7fb"
                    Appearance.m3colors.m3onSurface = "#191c20"
                    Appearance.m3colors.m3onBackground = "#191c20"
                    Config.options.abyss.surface.opacity = 0.0
                    Config.options.abyss.effects.blur.enabled = false
                    lightZeroScene.visible = true
                    root.step = 4
                    driver.interval = 260
                    driver.restart()
                }})
            }} else if (root.step === 4) {{
                root.assertTrue(!zeroOpPill.shadowVisible && !zeroOpBendBL.shadowVisible,
                    "surfaceOpacity=0 without blur must suppress dark shadow smudge")
                lightZeroScene.grabToImage(res => {{
                    root.assertTrue(res.saveToFile("{out_light}"), "failed saving light_and_zero_opacity.png")
                    lightZeroScene.visible = false
                    Appearance.m3colors.darkmode = true
                    Appearance.m3colors.m3surface = "#0b0f0d"
                    Appearance.m3colors.m3background = "#0b0f0d"
                    Appearance.m3colors.m3onSurface = "#dee8e0"
                    Appearance.m3colors.m3onBackground = "#dee8e0"
                    Config.options.abyss.surface.opacity = 0.85
                    floatPopupScene.visible = true
                    root.step = 5
                    driver.interval = 180
                    driver.restart()
                }})
            }} else if (root.step === 5) {{
                // Verify user double-scaled BatteryGlyph remains crisp
                const iconUserAc = root.findByObjectName(glyphUserAcHeld, "batteryGlyphStatusIcon")
                const iconUserChg = root.findByObjectName(glyphUserCharging, "batteryGlyphStatusIcon")
                root.assertTrue(iconUserAc && iconUserAc.iconSize >= 11 && iconUserAc.text === "power" && iconUserAc.fill === 0,
                    "double-scaled AC held power icon invalid: " + (iconUserAc ? iconUserAc.iconSize : -1))
                root.assertTrue(iconUserChg && iconUserChg.iconSize >= 11 && iconUserChg.text === "bolt" && iconUserChg.fill === 1,
                    "double-scaled charging bolt icon invalid: " + (iconUserChg ? iconUserChg.iconSize : -1))

                // Verify borderless floating hover popup isolation, fade opacity, and hover bridge
                root.assertTrue(floatPopupHost.connectionRects.length === 0, "floating popup must have zero edge connection shoulders")
                root.assertTrue(!floatCtrl.records.some(r => r && r.floating === true), "floating popup must stay excluded from AbyssField SDF records")
                root.assertTrue(Math.abs(floatPopupHost.floatingFadeOpacity - 0.5) < 0.02, "floating popup opacity must track reveal progress")
                root.assertTrue(floatPopupHost.inputBounds.y >= 10 && floatPopupHost.sourceBridge.height > 0, "floating popup source bridge must cover hover gap")
                const floatSurf = root.findByObjectName(floatPopupHost, "abyssFloatingPopupSurface")
                root.assertTrue(floatSurf && floatSurf.border.width === 0 && Math.abs(floatSurf.opacity - 0.5) < 0.02, "floating popup card must be borderless with fade opacity")
                root.assertTrue(floatPopupHost.contentParent.y === 0 && floatPopupHost.contentParent.x === 0, "floating popup content must fade cleanly without edge slide")
                floatPopupScene.grabToImage(res => {{
                    root.assertTrue(res.saveToFile("{out_float_popup}"), "failed saving floating_popup.png")
                    console.info("PART2_OPENGL_RUNTIME_PASS")
                    Qt.quit()
                }})
            }}
        }}
    }}
}}
"""
        (tmp / "shell.qml").write_text(shell_qml, encoding="utf-8")

        env = os.environ.copy()
        for k in ("QT_QUICK_BACKEND", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST"):
            env.pop(k, None)
        env.update(
            QSG_RHI_BACKEND="opengl",
            QT_QUICK_CONTROLS_STYLE="Basic",
            QT_QPA_PLATFORMTHEME="generic",
            XDG_CONFIG_HOME=str(tmp / "config"),
            XDG_STATE_HOME=str(tmp / "state"),
            XDG_CACHE_HOME=str(tmp / "cache"),
        )
        res = subprocess.run(["qs", "-p", str(tmp), "--no-color"], env=env, text=True, capture_output=True, timeout=30)
        log = res.stdout + res.stderr
        bad = ("PART2_RUNTIME_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign", "Cannot override FINAL")
        if res.returncode != 0 or "PART2_OPENGL_RUNTIME_PASS" not in log or any(b in log for b in bad):
            print(log)
            raise SystemExit(1)

        # Pixel verification on detached_islands.png vs raw wallpaper!
        wp_w, wp_h, wp_rgba = read_png_rgba(wp_path)
        img_w, img_h, img_rgba = read_png_rgba(out_islands)
        assert (img_w, img_h) == (wp_w, wp_h)

        # 1. Concave inner desktop quadrant of topLeft detached L-bend (bendTL at 24..180, armT=42 -> inner at 140,140)
        #    MUST match raw wallpaper cleanly (proving ZERO rectangular shadow box blocking inner quadrant!)
        wp_inner = _sample_mean_rgb(wp_w, wp_h, wp_rgba, 140, 140, 2)
        ren_inner = _sample_mean_rgb(img_w, img_h, img_rgba, 140, 140, 2)
        inner_delta = max(abs(wp_inner[i] - ren_inner[i]) for i in range(3))
        assert inner_delta < 6.0, f"Detached L-bend leaked shadow/fill into concave inner quadrant! wp={wp_inner} ren={ren_inner}"

        # 2. Horizontal arm interior of topLeft detached L-bend (x=120, y=45) MUST show frosted/tonal dark island
        wp_arm = _sample_mean_rgb(wp_w, wp_h, wp_rgba, 120, 45, 2)
        ren_arm = _sample_mean_rgb(img_w, img_h, img_rgba, 120, 45, 2)
        arm_delta = sum(abs(wp_arm[i] - ren_arm[i]) for i in range(3)) / 3.0
        assert arm_delta > 15.0, f"Detached L-bend horizontal arm did not render visible surface! wp={wp_arm} ren={ren_arm}"

        # 3. Contour-hugging shadow immediately below bendTL horizontal arm (x=120, y=24+42+4=70)
        wp_shd = _sample_mean_rgb(wp_w, wp_h, wp_rgba, 120, 70, 1)
        ren_shd = _sample_mean_rgb(img_w, img_h, img_rgba, 120, 70, 1)
        wp_shd_lum = 0.2126 * wp_shd[0] + 0.7152 * wp_shd[1] + 0.0722 * wp_shd[2]
        ren_shd_lum = 0.2126 * ren_shd[0] + 0.7152 * ren_shd[1] + 0.0722 * ren_shd[2]
        assert ren_shd_lum < wp_shd_lum - 1.5, (
            f"Detached L-bend contour-hugging shadow missing below arm! wp_lum={wp_shd_lum:.1f} ren_lum={ren_shd_lum:.1f}"
        )

        # 4. Linear pill normal vs hovered tonal lift pixel check (empty left edge inside pill)
        norm_px = _sample_mean_rgb(img_w, img_h, img_rgba, 326, 45, 2)
        hov_px = _sample_mean_rgb(img_w, img_h, img_rgba, 516, 45, 2)
        assert max(hov_px) < 180, f"Hovered detached pill washed out too bright: {hov_px}"
        assert max(norm_px) < 180, f"Normal detached pill unexpected pixel: {norm_px}"

        # 5. Frosted checkerboard blur & mirrored 4-corner parity verification (proving frosted backdrop works on BOTH pills and L-bends!)
        fw, fh, f_rgba = read_png_rgba(out_frosted)
        cw, ch, c_rgba = read_png_rgba(checker_path)
        assert (fw, fh) == (cw, ch)

        def _r_span(buf: bytes, x0: int, y0: int, x1: int, y1: int) -> int:
            vals = [buf[(yy * fw + xx) * 4] for yy in range(y0, y1) for xx in range(x0, x1)]
            return max(vals) - min(vals)

        bg_span = _r_span(f_rgba, 360, 220, 440, 280)
        pill_span = _r_span(f_rgba, 265, 32, 385, 58)
        tl_span = _r_span(f_rgba, 44, 32, 140, 58)
        tr_arm_span = _r_span(f_rgba, 960 - 24 - 115, 32, 960 - 24 - 45, 58)
        tr_inner_span = _r_span(f_rgba, 960 - 24 - 130, 110, 960 - 24 - 80, 155)
        bl_inner_span = _r_span(f_rgba, 125, 540 - 24 - 140, 165, 540 - 24 - 105)
        bl_above_delta = max(
            abs(_sample_mean_rgb(cw, ch, c_rgba, 62, 540 - 24 - 149 - 10, 2)[i]
                - _sample_mean_rgb(fw, fh, f_rgba, 62, 540 - 24 - 149 - 10, 2)[i])
            for i in range(3)
        )
        assert bg_span > 180, f"Checkerboard background contrast too low: {bg_span}"
        assert pill_span < 35, f"Linear pill frosted backdrop failed to blur checkerboard (R span={pill_span})"
        assert tl_span < 35, f"Detached topLeft L-bend frosted backdrop failed to blur checkerboard (R span={tl_span})"
        assert tr_arm_span < 120, f"Detached topRight L-bend arm failed to render frosted surface (R span={tr_arm_span})"
        assert tr_inner_span > 180, f"Detached topRight L-bend leaked frosted/shadow into inner desktop quadrant (flipped mirror bug? R span={tr_inner_span})"
        assert bl_inner_span > 180, f"Detached bottomLeft L-bend leaked frosted/shadow into inner desktop quadrant (flipped mirror bug? R span={bl_inner_span})"
        assert bl_above_delta < 6.0, f"BottomLeft 1.8x detached L-bend specular arc bulged outside top cap! delta={bl_above_delta:.1f}"

        # 6. Zero-opacity no-blur light scene must have ZERO dark smudge oval inside transparent pill
        lw, lh, l_rgba = read_png_rgba(out_light)
        bg_light = _sample_mean_rgb(lw, lh, l_rgba, 10, 10, 2)
        zero_pill_in = _sample_mean_rgb(lw, lh, l_rgba, 108, 45, 4)
        zero_smudge = max(abs(bg_light[i] - zero_pill_in[i]) for i in range(3))
        assert zero_smudge < 6.0, f"Zero-opacity no-blur pill left dark shadow smudge inside interior! bg={bg_light} inside={zero_pill_in}"

        # Verify battery & icons PNGs are non-empty valid RGBA images
        bw, bh, _ = read_png_rgba(out_battery)
        iw, ih, _ = read_png_rgba(out_icons)
        assert bw == 620 and bh == 220 and iw == 560 and ih == 140

        print(
            f"PART2_OPENGL_PIXEL_VERIFY_PASS inner_quad_delta={inner_delta:.2f} "
            f"arm_delta={arm_delta:.1f} shadow_drop={wp_shd_lum - ren_shd_lum:.1f} "
            f"blur_span(bg={bg_span},pill={pill_span},tl={tl_span}) zero_smudge={zero_smudge:.2f}"
        )


def main() -> None:
    test_static_icon_and_qol_contracts()
    test_quickshell_opengl_runtime_and_visuals()
    print("SCREEN_EDGE_MODULES_OVERHAUL_ALL_PASS")


if __name__ == "__main__":
    main()
