#!/usr/bin/env python3
"""Silent real-OpenGL pixel verification for zero white/bright border rim on Island modules.

Reproduces and guards against the 2-layer OpacityMask + sibling Rectangle/Shape
alpha-conflation and fractional-coordinate misalignment bug that caused a bright
white 1px rim around detached Island pills (especially fractional-size modules
like Timer and rounded corners of Workspaces/Circle/L-bend/Popup islands).

Checks in real OpenGL (virtual Wayland via native_test_session):
  1. Dark theme over bright white wallpaper (#f2f6fa) with dark backdrop (#20242a),
     opacity=1.0, blur=15, physicalShadow=true (exact user config):
     - Fractional linear pill (x=36.35, w=71.7, h=35.0)
     - Integer linear pill (x=150, w=110, h=35)
     - Fractional circle island (x=296.4, w=35.6, h=35.6)
     - Detached curved L-bend cornerWrap (x=410.3, w=110.4, h=110.4)
     - Floating Island popup card (AbyssBodyHost floatingCardBg, fractional x/w)
     -> Zero rim overshoot pixels brighter than interior + 2/255, while interior
        proves active frosted wallpaper glass lift.
  2. Shared externalBackdropTex path (exact AbyssBar live shared backdrop path)
     at fractional coordinates -> zero rim overshoot.
  3. Transparent window buffer (simulating Wayland compositor compositing over
     dark wallpaper) -> every pixel with alpha >= 16 has unpremultiplied RGB
     within interior + 6/255 (zero bright edge fringe when composited).
  4. Translucent opacities (0.50 and ultra-low 0.06 where backdropPresenceOpacity=0.5)
     on linear pill and cornerWrap L-bend -> zero rim overshoot and zero opaque
     shadow-caster bleed.
  5. Light theme (#f5f7fb) over dark wallpaper (#141a24) -> inverse check: zero
     dark/bright rim overshoot on pill, cornerWrap, and floating popup.
  6. Fractional HiDPI display scaling (QT_SCALE_FACTOR=1.5) across direct, exact
     AbyssPerimeter SyncedWallpaperView->MultiEffect shared backdrop, and
     mid-morph AbyssFloatingLiquidPopup -> zero rim overshoot.
  7. Full live AbyssBar hosting detached Workspaces + Timer + joined Island
     over a split bright/dark wallpaper -> zero bright rim pixels around every
     detached and joined Island outer perimeter.
"""
from __future__ import annotations

import json
import re
import struct
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from native_test_session import private_wayland, run_qs


def _png_chunk(tag: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(tag + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)


def write_png_rgb(path: Path, width: int, height: int, pixel_fn) -> None:
    rows = bytearray()
    for y in range(height):
        rows.append(0)
        for x in range(width):
            r, g, b = pixel_fn(x, y)
            rows.extend((r & 0xFF, g & 0xFF, b & 0xFF))
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", zlib.compress(bytes(rows), 6))
        + _png_chunk(b"IEND", b"")
    )
    path.write_bytes(png)


def read_png_rgba(path: Path) -> tuple[int, int, bytes]:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    pos = 8
    w = h = color_type = bit_depth = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        tag = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if tag == b"IHDR":
            w, h, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
        elif tag == b"IDAT":
            idat.extend(chunk)
        elif tag == b"IEND":
            break
    assert bit_depth == 8 and color_type in (2, 6), f"Unexpected PNG format: depth={bit_depth} type={color_type}"
    bpp = 4 if color_type == 6 else 3
    raw = zlib.decompress(bytes(idat))
    stride = w * bpp
    out = bytearray(w * h * 4)
    prev = bytearray(stride)
    idx = 0
    for y in range(h):
        flt = raw[idx]
        idx += 1
        row = bytearray(raw[idx : idx + stride])
        idx += stride
        if flt == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif flt == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif flt == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif flt == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        prev = row
        dst = y * w * 4
        if bpp == 4:
            out[dst : dst + w * 4] = row
        else:
            for x in range(w):
                out[dst + x * 4 + 0] = row[x * 3 + 0]
                out[dst + x * 4 + 1] = row[x * 3 + 1]
                out[dst + x * 4 + 2] = row[x * 3 + 2]
                out[dst + x * 4 + 3] = 255
    return w, h, bytes(out)


def px(w: int, rgba: bytes, x: int, y: int) -> tuple[int, int, int, int]:
    o = (y * w + x) * 4
    return (rgba[o], rgba[o + 1], rgba[o + 2], rgba[o + 3])


def sample_mean_rgba(w: int, h: int, rgba: bytes, cx: int, cy: int, rad: int = 2) -> tuple[float, float, float, float]:
    sr = sg = sb = sa = cnt = 0
    for y in range(max(0, cy - rad), min(h, cy + rad + 1)):
        for x in range(max(0, cx - rad), min(w, cx + rad + 1)):
            r, g, b, a = px(w, rgba, x, y)
            sr += r
            sg += g
            sb += b
            sa += a
            cnt += 1
    return (sr / cnt, sg / cnt, sb / cnt, sa / cnt)


def count_bright_overshoot(
    w: int,
    rgba: bytes,
    x0: int,
    y0: int,
    x1: int,
    y1: int,
    cap_rgb: tuple[float, float, float],
    tol: float = 3.0,
) -> tuple[int, tuple[int, int, int], tuple[int, int] | None]:
    count = 0
    worst = (0, 0, 0)
    worst_pos = None
    for y in range(y0, y1):
        for x in range(x0, x1):
            r, g, b, _ = px(w, rgba, x, y)
            if r > cap_rgb[0] + tol or g > cap_rgb[1] + tol or b > cap_rgb[2] + tol:
                count += 1
                if (r + g + b) > sum(worst):
                    worst = (r, g, b)
                    worst_pos = (x, y)
    return count, worst, worst_pos


def count_transparent_composite_overshoot(
    w: int,
    rgba: bytes,
    x0: int,
    y0: int,
    x1: int,
    y1: int,
    cap_rgb: tuple[float, float, float],
    bg_rgb: tuple[int, int, int] = (24, 28, 34),
    tol: float = 4.0,
) -> tuple[int, tuple[int, int, int], tuple[int, int] | None]:
    """Simulate Wayland compositor blending non-premultiplied PNG pixels over bg_rgb."""
    count = 0
    worst = (0, 0, 0)
    worst_pos = None
    for y in range(y0, y1):
        for x in range(x0, x1):
            r, g, b, a = px(w, rgba, x, y)
            af = a / 255.0
            cr = r * af + bg_rgb[0] * (1.0 - af)
            cg = g * af + bg_rgb[1] * (1.0 - af)
            cb = b * af + bg_rgb[2] * (1.0 - af)
            if cr > cap_rgb[0] + tol or cg > cap_rgb[1] + tol or cb > cap_rgb[2] + tol:
                count += 1
                cand = (int(round(cr)), int(round(cg)), int(round(cb)))
                if sum(cand) > sum(worst):
                    worst = cand
                    worst_pos = (x, y)
    return count, worst, worst_pos


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-island-white-border-") as tmp_s:
        tmp = Path(tmp_s)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (tmp / entry).symlink_to(src)

        w, h = 600, 320
        bright_wp = tmp / "bright_wp.png"
        write_png_rgb(bright_wp, w, h, lambda x, y: (242, 246, 250))

        dark_wp = tmp / "dark_wp.png"
        write_png_rgb(dark_wp, w, h, lambda x, y: (20, 26, 36))

        cfg_data = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg_data.setdefault("background", {})["wallpaperPath"] = str(bright_wp)
        cfg_data["panelFamily"] = "abyss"
        cfg_data.setdefault("abyss", {})["quality"] = "quality"
        cfg_data["abyss"]["autoQuality"] = False
        cfg_data["abyss"].setdefault("surface", {})["opacity"] = 1.0
        cfg_data["abyss"].setdefault("content", {})["opacity"] = -1
        cfg_data["abyss"]["content"]["blurRadius"] = 15
        cfg_data["abyss"].setdefault("effects", {}).setdefault("blur", {})["enabled"] = True
        cfg_data["abyss"]["effects"]["blur"]["radius"] = 15
        cfg_data["abyss"]["effects"]["surfaceHighlight"] = 0.0
        cfg_data["abyss"]["effects"].setdefault("glow", {})["strength"] = 0.0
        cfg_data.setdefault("appearance", {}).setdefault("screenEdge", {}).setdefault("physicalShadow", {})["enabled"] = True
        cfg_data["appearance"]["screenEdge"]["physicalShadow"]["opacity"] = 1.0
        cfg_data["appearance"]["screenEdge"]["physicalShadow"]["size"] = 32
        cfg_data.setdefault("performance", {})["lowPower"] = False
        cfg_data["performance"]["blurBackend"] = "auto"
        cfg_data["performance"]["blurAreas"] = {
            "bar": "inherit",
            "dock": "inherit",
            "islands": "inherit",
            "panels": "inherit",
            "widgets": "inherit",
        }
        cfg_home = tmp / "xdg-config"
        cfg_file = cfg_home / "alis" / "config.json"
        cfg_file.parent.mkdir(parents=True, exist_ok=True)
        cfg_file.write_text(json.dumps(cfg_data), encoding="utf-8")

        out_dark_opaque = tmp / "dark_opaque.png"
        out_dark_shared = tmp / "dark_shared.png"
        out_dark_transparent = tmp / "dark_transparent.png"
        out_dark_half = tmp / "dark_half.png"
        out_dark_ultralow = tmp / "dark_ultralow.png"
        out_light_opaque = tmp / "light_opaque.png"

        qml = f"""
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks

ShellRoot {{
    id: root

    Window {{
        id: win
        width: {w}
        height: {h}
        visible: true
        color: "transparent"

        property string wpUrl: "file://{bright_wp}"
        property bool showBackdropRect: true
        property color backdropColor: "#20242a"
        property bool useSharedBackdrop: false

        Item {{
            id: scene
            anchors.fill: parent

            Rectangle {{
                id: bgRect
                anchors.fill: parent
                visible: win.showBackdropRect
                color: win.backdropColor
            }}

            // Offscreen shared blurred wallpaper proxy (simulates AbyssSurfaceController)
            Item {{
                id: sharedOffscreenHost
                width: 0; height: 0; clip: true; visible: true
                Image {{
                    id: sharedWallImg
                    width: {w}; height: {h}
                    source: win.wpUrl
                    cache: true
                    asynchronous: false
                    layer.enabled: true
                    layer.smooth: true
                    layer.textureSize: Qt.size(150, 80)
                    layer.effect: MultiEffect {{
                        autoPaddingEnabled: false
                        saturation: 0.14
                        blurEnabled: true
                        blurMax: 64
                        blur: Math.max(0, Math.min(1, AbyssStyle.contentBlurRadius / 24.0))
                    }}
                }}
            }}

            // 1. Fractional linear pill (exact Timer island geometry!)
            AbyssDetachedIslandSurface {{
                id: fracPill
                x: 36.35
                y: 24.4
                width: 71.7
                height: 35.0
                active: true
                shape: "pill"
                screenX: x
                screenY: y
                screenWidth: {w}
                screenHeight: {h}
                wallpaperUrlOverride: win.useSharedBackdrop ? "" : win.wpUrl
                externalBackdropTex: win.useSharedBackdrop ? sharedWallImg : null
                externalBackdropReady: win.useSharedBackdrop && sharedWallImg.status === Image.Ready
            }}

            // 2. Integer linear pill (Pacman Workspaces geometry!)
            AbyssDetachedIslandSurface {{
                id: intPill
                x: 150
                y: 24
                width: 110
                height: 35
                active: true
                shape: "pill"
                screenX: x
                screenY: y
                screenWidth: {w}
                screenHeight: {h}
                wallpaperUrlOverride: win.useSharedBackdrop ? "" : win.wpUrl
                externalBackdropTex: win.useSharedBackdrop ? sharedWallImg : null
                externalBackdropReady: win.useSharedBackdrop && sharedWallImg.status === Image.Ready
            }}

            // 3. Fractional circle island
            AbyssDetachedIslandSurface {{
                id: circleIsland
                x: 296.4
                y: 24.3
                width: 35.6
                height: 35.6
                active: true
                shape: "circle"
                screenX: x
                screenY: y
                screenWidth: {w}
                screenHeight: {h}
                wallpaperUrlOverride: win.useSharedBackdrop ? "" : win.wpUrl
                externalBackdropTex: win.useSharedBackdrop ? sharedWallImg : null
                externalBackdropReady: win.useSharedBackdrop && sharedWallImg.status === Image.Ready
            }}

            // 4. Detached curved L-bend island (topRight)
            AbyssDetachedIslandSurface {{
                id: cornerBend
                x: 410.3
                y: 24.3
                width: 110.4
                height: 110.4
                active: true
                shape: "cornerWrap"
                wrapCorner: "topRight"
                wrapThickness: 32
                wrapArcRadius: 22
                screenX: x
                screenY: y
                screenWidth: {w}
                screenHeight: {h}
                wallpaperUrlOverride: win.useSharedBackdrop ? "" : win.wpUrl
                externalBackdropTex: win.useSharedBackdrop ? sharedWallImg : null
                externalBackdropReady: win.useSharedBackdrop && sharedWallImg.status === Image.Ready
            }}

            AbyssSurfaceController {{
                id: ctrl
                outputName: "RIM-PROBE"
                outputWidth: {w}
                outputHeight: {h}
                edgeInsets: ({{ left: 8, top: 114, right: 8, bottom: 8 }})
                presented: true
                presentationItem: scene
            }}

            Item {{
                id: popupInner
                parent: popupHost.contentParent
                anchors.fill: parent
                implicitWidth: 170
                implicitHeight: 90
            }}

            // 5. Floating Island popup card (AbyssBodyHost floatingCardBg, fractional x/w)
            AbyssBodyHost {{
                id: popupHost
                anchors.fill: parent
                z: 4
                identity: "islandRimProbePopup"
                controller: ctrl
                edge: "top"
                edgeInsets: ctrl.edgeInsets
                along: 36.35
                span: 170.7
                depth: 90.4
                padding: 0
                floatingPopup: true
                includeEdgeConnection: false
                animatePresentation: false
                open: true
                semanticOpenOverride: true
                externalProgress: 1.0
                wallpaperUrlOverride: win.wpUrl
                embeddedItem: popupInner
            }}
        }}

        property int step: 0
        function fail(msg) {{
            console.error("ISLAND_WHITE_BORDER_FAIL:", msg)
            Qt.exit(1)
        }}
        function check(cond, msg) {{
            if (!cond) fail(msg)
        }}

        Timer {{
            id: driver
            interval: 600
            running: true
            repeat: false
            onTriggered: {{
                if (win.step === 0) {{
                    win.check(Config.ready, "Config must be ready")
                    win.check(fracPill.hardwareEffectsReady, "Hardware OpenGL effects must be active (api=" + fracPill.GraphicsInfo.api + ")")
                    Appearance.m3colors.darkmode = true
                    Appearance.m3colors.m3background = "#232930"
                    Appearance.m3colors.m3surface = "#232930"
                    Appearance.m3colors.m3onSurface = "#e2e6ec"
                    Appearance.m3colors.m3shadow = "#000000"
                    Config.options.abyss.surface.opacity = 1.0
                    Config.options.abyss.content.opacity = -1
                    Config.options.abyss.content.blurRadius = 15
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 15
                    win.step = 1
                    driver.interval = 450
                    driver.restart()
                    return
                }}
                if (win.step === 1) {{
                    win.check(fracPill._linearFrostedReady, "fracPill frosted must be ready")
                    win.check(intPill._linearFrostedReady, "intPill frosted must be ready")
                    win.check(circleIsland._linearFrostedReady, "circleIsland frosted must be ready")
                    win.check(cornerBend._cornerWrapFrostedReady, "cornerBend frosted must be ready")
                    win.check(popupHost._floatingFrostedReady, "popupHost frosted must be ready")
                    scene.grabToImage(res => {{
                        win.check(res.saveToFile("{out_dark_opaque}"), "save dark_opaque")
                        // Step 2: Shared externalBackdropTex path
                        win.useSharedBackdrop = true
                        win.step = 2
                        driver.interval = 350
                        driver.restart()
                    }})
                    return
                }}
                if (win.step === 2) {{
                    win.check(fracPill._useExternalBackdrop && fracPill._linearFrostedReady, "fracPill shared externalBackdrop must be active")
                    win.check(cornerBend._useExternalBackdrop && cornerBend._cornerWrapFrostedReady, "cornerBend shared externalBackdrop must be active")
                    scene.grabToImage(res => {{
                        win.check(res.saveToFile("{out_dark_shared}"), "save dark_shared")
                        // Step 3: Transparent Wayland buffer (no bgRect)
                        win.useSharedBackdrop = false
                        win.showBackdropRect = false
                        win.step = 3
                        driver.interval = 300
                        driver.restart()
                    }})
                    return
                }}
                if (win.step === 3) {{
                    scene.grabToImage(res => {{
                        win.check(res.saveToFile("{out_dark_transparent}"), "save dark_transparent")
                        // Step 4: Translucent opacity=0.50 over dark backdrop
                        win.showBackdropRect = true
                        Config.options.abyss.surface.opacity = 0.50
                        win.step = 4
                        driver.interval = 300
                        driver.restart()
                    }})
                    return
                }}
                if (win.step === 4) {{
                    scene.grabToImage(res => {{
                        win.check(res.saveToFile("{out_dark_half}"), "save dark_half")
                        // Step 5: Ultra-low opacity=0.06 (backdropPresenceOpacity = 0.5)
                        Config.options.abyss.surface.opacity = 0.06
                        win.step = 5
                        driver.interval = 300
                        driver.restart()
                    }})
                    return
                }}
                if (win.step === 5) {{
                    scene.grabToImage(res => {{
                        win.check(res.saveToFile("{out_dark_ultralow}"), "save dark_ultralow")
                        // Step 6: Light theme over dark wallpaper (#141a24)
                        Config.options.abyss.surface.opacity = 1.0
                        win.wpUrl = "file://{dark_wp}"
                        win.backdropColor = "#141a24"
                        Appearance.m3colors.darkmode = false
                        Appearance.m3colors.m3background = "#f5f7fb"
                        Appearance.m3colors.m3surface = "#f5f7fb"
                        Appearance.m3colors.m3onSurface = "#191c20"
                        win.step = 6
                        driver.interval = 450
                        driver.restart()
                    }})
                    return
                }}
                if (win.step === 6) {{
                    win.check(fracPill._linearFrostedReady && cornerBend._cornerWrapFrostedReady && popupHost._floatingFrostedReady,
                        "light-theme frosted backdrops must be ready")
                    scene.grabToImage(res => {{
                        win.check(res.saveToFile("{out_light_opaque}"), "save light_opaque")
                        console.log("ISLAND_WHITE_BORDER_QML_DONE")
                        Qt.quit()
                    }})
                }}
            }}
        }}
    }}
}}
"""
        (tmp / "shell.qml").write_text(qml, encoding="utf-8")

        with private_wayland(tmp) as env:
            env["XDG_CONFIG_HOME"] = str(cfg_home)
            env["XDG_CACHE_HOME"] = str(tmp / "xdg-cache")
            env["XDG_STATE_HOME"] = str(tmp / "xdg-state")
            proc = run_qs(tmp, env, timeout=45)
            log = (tmp / "native-test-qs.log").read_text(encoding="utf-8", errors="replace")
            if proc.returncode != 0 or "ISLAND_WHITE_BORDER_QML_DONE" not in log:
                print(log, file=sys.stderr)
                raise AssertionError(f"QML harness failed rc={proc.returncode}")

        # 1. Dark theme over bright white wallpaper (#f2f6fa), opacity=1.0
        w1, h1, img1 = read_png_rgba(out_dark_opaque)
        # Interior samples must show frosted lift above solid #232930 (35,41,48) -> around (65,71,77)
        frac_in = sample_mean_rgba(w1, h1, img1, 72, 41, 3)
        int_in = sample_mean_rgba(w1, h1, img1, 205, 41, 3)
        circ_in = sample_mean_rgba(w1, h1, img1, 314, 42, 3)
        bend_in = sample_mean_rgba(w1, h1, img1, 465, 40, 3)
        pop_in = sample_mean_rgba(w1, h1, img1, 120, 165, 4)
        for label, col in [
            ("fracPill", frac_in),
            ("intPill", int_in),
            ("circleIsland", circ_in),
            ("cornerBend", bend_in),
            ("popupHost", pop_in),
        ]:
            assert col[0] > 50.0, f"{label} did not render frosted bright wallpaper lift! interior={col}"

        # Scan full bounding boxes (+4px margin) for ANY bright white-border overshoot pixel!
        checks = [
            ("dark_opaque/fracPill", (32, 20, 112, 64), frac_in[:3]),
            ("dark_opaque/intPill", (146, 20, 264, 64), int_in[:3]),
            ("dark_opaque/circleIsland", (292, 20, 336, 64), circ_in[:3]),
            ("dark_opaque/cornerBend", (406, 20, 526, 140), bend_in[:3]),
            ("dark_opaque/popupHost", (30, 114, 214, 218), pop_in[:3]),
        ]
        for label, (x0, y0, x1, y1), cap in checks:
            ov, worst, pos = count_bright_overshoot(w1, img1, x0, y0, x1, y1, cap, tol=3.0)
            assert ov == 0, (
                f"{label} has {ov} bright/white rim overshoot pixels! interior={cap} worst={worst}@{pos}"
            )

        # 2. Shared externalBackdropTex path at fractional coordinates
        w2, h2, img2 = read_png_rgba(out_dark_shared)
        sh_frac_in = sample_mean_rgba(w2, h2, img2, 72, 41, 3)
        sh_bend_in = sample_mean_rgba(w2, h2, img2, 465, 40, 3)
        assert sh_frac_in[0] > 50.0 and sh_bend_in[0] > 50.0, f"shared backdrop missing frosted lift: {sh_frac_in}, {sh_bend_in}"
        for label, (x0, y0, x1, y1), cap in [
            ("dark_shared/fracPill", (32, 20, 112, 64), sh_frac_in[:3]),
            ("dark_shared/cornerBend", (406, 20, 526, 140), sh_bend_in[:3]),
        ]:
            ov, worst, pos = count_bright_overshoot(w2, img2, x0, y0, x1, y1, cap, tol=3.0)
            assert ov == 0, f"{label} has {ov} bright rim pixels! interior={cap} worst={worst}@{pos}"

        # 3. Transparent Wayland window buffer composited over dark wallpaper (24,28,34)
        w3, h3, img3 = read_png_rgba(out_dark_transparent)
        tr_frac_in = sample_mean_rgba(w3, h3, img3, 72, 41, 3)
        tr_bend_in = sample_mean_rgba(w3, h3, img3, 465, 40, 3)
        tr_pop_in = sample_mean_rgba(w3, h3, img3, 120, 165, 4)
        for label, (x0, y0, x1, y1), cap in [
            ("dark_transparent/fracPill", (32, 20, 112, 64), tr_frac_in[:3]),
            ("dark_transparent/intPill", (146, 20, 264, 64), tr_frac_in[:3]),
            ("dark_transparent/circleIsland", (292, 20, 336, 64), tr_frac_in[:3]),
            ("dark_transparent/cornerBend", (406, 20, 526, 140), tr_bend_in[:3]),
            ("dark_transparent/popupHost", (30, 114, 214, 218), tr_pop_in[:3]),
        ]:
            ov, worst, pos = count_transparent_composite_overshoot(w3, img3, x0, y0, x1, y1, cap, (24, 28, 34), tol=4.0)
            assert ov == 0, f"{label} transparent composite has {ov} bright rim pixels! interior={cap} worst={worst}@{pos}"

        # 4. Translucent opacity=0.50 & ultra-low opacity=0.06
        w4, h4, img4 = read_png_rgba(out_dark_half)
        half_frac_in = sample_mean_rgba(w4, h4, img4, 72, 41, 3)
        half_bend_in = sample_mean_rgba(w4, h4, img4, 465, 40, 3)
        assert half_frac_in[0] > 120.0, f"opacity=0.50 frosted pill too dark: {half_frac_in}"
        for label, (x0, y0, x1, y1), cap in [
            ("dark_half/fracPill", (32, 20, 112, 64), half_frac_in[:3]),
            ("dark_half/cornerBend", (406, 20, 526, 140), half_bend_in[:3]),
        ]:
            ov, worst, pos = count_bright_overshoot(w4, img4, x0, y0, x1, y1, cap, tol=3.0)
            assert ov == 0, f"{label} has {ov} bright rim pixels! interior={cap} worst={worst}@{pos}"

        w5, h5, img5 = read_png_rgba(out_dark_ultralow)
        low_frac_in = sample_mean_rgba(w5, h5, img5, 72, 41, 3)
        low_bend_in = sample_mean_rgba(w5, h5, img5, 465, 40, 3)
        # Both linear pill and cornerWrap L-bend at opacity=0.06 must match (no opaque caster darkening L-bend!)
        low_delta = max(abs(low_frac_in[c] - low_bend_in[c]) for c in range(3))
        assert low_delta <= 8.0, (
            f"ultra-low opacity=0.06 pill vs cornerBend mismatch (shadow caster bleed?): pill={low_frac_in} bend={low_bend_in}"
        )
        # At opacity=0.06 (~53% alpha), RectangularShadow's +2px Y offset creates a gentle ~4/255
        # vertical shadow gradient visible through the translucent glass; allow tol=6.0 (a bright
        # un-tinted white rim would overshoot by +50..+110/255).
        for label, (x0, y0, x1, y1), cap in [
            ("dark_ultralow/fracPill", (32, 20, 112, 64), low_frac_in[:3]),
            ("dark_ultralow/cornerBend", (406, 20, 526, 140), low_bend_in[:3]),
        ]:
            ov, worst, pos = count_bright_overshoot(w5, img5, x0, y0, x1, y1, cap, tol=6.0)
            assert ov == 0, f"{label} has {ov} bright rim pixels! interior={cap} worst={worst}@{pos}"

        # 5. Light theme over dark wallpaper (#141a24): interior must be frosted (< 232) AND zero bright overshoot!
        w6, h6, img6 = read_png_rgba(out_light_opaque)
        lt_frac_in = sample_mean_rgba(w6, h6, img6, 72, 41, 3)
        lt_bend_in = sample_mean_rgba(w6, h6, img6, 465, 40, 3)
        lt_pop_in = sample_mean_rgba(w6, h6, img6, 120, 165, 4)
        assert 195.0 < lt_frac_in[0] < 232.0, f"light-theme frosted pill unexpected luminance: {lt_frac_in}"
        for label, (x0, y0, x1, y1), cap in [
            ("light_opaque/fracPill", (32, 20, 112, 64), lt_frac_in[:3]),
            ("light_opaque/cornerBend", (406, 20, 526, 140), lt_bend_in[:3]),
            ("light_opaque/popupHost", (30, 114, 214, 218), lt_pop_in[:3]),
        ]:
            ov, worst, pos = count_bright_overshoot(w6, img6, x0, y0, x1, y1, cap, tol=3.0)
            assert ov == 0, f"{label} has {ov} bright rim overshoot pixels! interior={cap} worst={worst}@{pos}"

        # 6. Fractional HiDPI scale (QT_SCALE_FACTOR=1.5) across direct, exact
        #    AbyssPerimeter SyncedWallpaperView->MultiEffect shared backdrop,
        #    and mid-morph AbyssFloatingLiquidPopup.
        out_hidpi_direct = tmp / "hidpi_direct.png"
        out_hidpi_shared = tmp / "hidpi_shared.png"
        out_hidpi_liquid = tmp / "hidpi_liquid.png"
        qml_hidpi = f"""
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets as Widgets
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks

ShellRoot {{
    Window {{
        id: win
        width: {w}; height: {h}; visible: true; color: "transparent"
        property bool useShared: false
        property real liqProg: 0.0
        Item {{
            id: scene
            anchors.fill: parent
            Rectangle {{ anchors.fill: parent; color: "#20242a" }}

            Item {{
                width: 0; height: 0; clip: true; visible: true
                Widgets.SyncedWallpaperView {{
                    id: sharedWp
                    width: {w}; height: {h}; visible: true
                    source: "file://{bright_wp}"
                    cache: true; asynchronous: false; smooth: true
                    sourceSize: Qt.size(150, 80)
                    layer.enabled: true; layer.smooth: true; layer.textureSize: Qt.size(150, 80)
                }}
                MultiEffect {{
                    id: sharedEff
                    visible: true; width: {w}; height: {h}
                    source: sharedWp
                    autoPaddingEnabled: false; saturation: 0.14; blurEnabled: true; blurMax: 64
                    blur: Math.max(0, Math.min(1, AbyssStyle.contentBlurRadius / 24.0))
                    layer.enabled: true; layer.smooth: true; layer.textureSize: Qt.size(150, 80)
                }}
            }}

            AbyssDetachedIslandSurface {{
                id: fracPill
                x: 36.35; y: 24.4; width: 71.7; height: 35.0
                active: true; shape: "pill"
                screenX: x; screenY: y; screenWidth: {w}; screenHeight: {h}
                wallpaperUrlOverride: win.useShared ? "" : "file://{bright_wp}"
                externalBackdropTex: win.useShared ? sharedEff : null
                externalBackdropReady: win.useShared && sharedWp.status === Image.Ready
            }}
            AbyssDetachedIslandSurface {{
                id: bend
                x: 410.3; y: 24.3; width: 110.4; height: 110.4
                active: true; shape: "cornerWrap"; wrapCorner: "topRight"; wrapThickness: 32; wrapArcRadius: 22
                screenX: x; screenY: y; screenWidth: {w}; screenHeight: {h}
                wallpaperUrlOverride: win.useShared ? "" : "file://{bright_wp}"
                externalBackdropTex: win.useShared ? sharedEff : null
                externalBackdropReady: win.useShared && sharedWp.status === Image.Ready
            }}
            AbyssSurfaceController {{
                id: ctrl; outputName: "HIDPI"; outputWidth: {w}; outputHeight: {h}
                edgeInsets: ({{ left: 8, top: 114, right: 8, bottom: 8 }})
                presented: true; presentationItem: scene
            }}
            Item {{ id: popIn; parent: popHost.contentParent; anchors.fill: parent; implicitWidth: 170; implicitHeight: 90 }}
            AbyssBodyHost {{
                id: popHost; anchors.fill: parent; z: 4; identity: "hidpiPop"; controller: ctrl
                edge: "top"; edgeInsets: ctrl.edgeInsets; along: 36.35; span: 170.7; depth: 90.4; padding: 0
                floatingPopup: true; includeEdgeConnection: false; animatePresentation: false
                open: true; semanticOpenOverride: true; externalProgress: 1.0
                wallpaperUrlOverride: "file://{bright_wp}"; embeddedItem: popIn
            }}
            AbyssFloatingLiquidPopup {{
                id: liqProbe
                anchors.fill: parent; z: 6
                active: win.liqProg > 0.01
                morphMode: 1
                contentItem: fracPill
                edge: "top"
                cardRect: Qt.rect(36.35, 24.4, 71.7, 35.0)
                contentRect: Qt.rect(36.35, 24.4, 71.7, 35.0)
                hostWidth: {w}; hostHeight: {h}
                progress: win.liqProg
                cardRadius: 17.5
                frostedAllowed: true
                wallpaperUrl: "file://{bright_wp}"
                externalBackdropTex: sharedEff
                externalBackdropReady: sharedWp.status === Image.Ready
            }}
        }}
        property int step: 0
        Timer {{
            id: drv; interval: 600; running: true; repeat: false
            onTriggered: {{
                if (win.step === 0) {{
                    Appearance.m3colors.darkmode = true
                    Appearance.m3colors.m3background = "#232930"
                    Appearance.m3colors.m3surface = "#232930"
                    Appearance.m3colors.m3onSurface = "#e2e6ec"
                    Appearance.m3colors.m3shadow = "#000000"
                    Config.options.abyss.surface.opacity = 1.0
                    Config.options.abyss.content.opacity = -1
                    Config.options.abyss.content.blurRadius = 15
                    win.step = 1; drv.interval = 450; drv.restart(); return
                }}
                if (win.step === 1) {{
                    scene.grabToImage(res => {{
                        res.saveToFile("{out_hidpi_direct}")
                        win.useShared = true; win.step = 2; drv.interval = 350; drv.restart()
                    }})
                    return
                }}
                if (win.step === 2) {{
                    scene.grabToImage(res => {{
                        res.saveToFile("{out_hidpi_shared}")
                        win.liqProg = 0.65; win.step = 3; drv.interval = 350; drv.restart()
                    }})
                    return
                }}
                if (win.step === 3) {{
                    scene.grabToImage(res => {{
                        res.saveToFile("{out_hidpi_liquid}")
                        console.log("ISLAND_HIDPI_DONE")
                        Qt.quit()
                    }})
                }}
            }}
        }}
    }}
}}
"""
        (tmp / "shell.qml").write_text(qml_hidpi, encoding="utf-8")
        with private_wayland(tmp) as env:
            env["XDG_CONFIG_HOME"] = str(cfg_home)
            env["XDG_CACHE_HOME"] = str(tmp / "xdg-cache")
            env["XDG_STATE_HOME"] = str(tmp / "xdg-state")
            env["QT_SCALE_FACTOR"] = "1.5"
            proc = run_qs(tmp, env, timeout=45)
            log = (tmp / "native-test-qs.log").read_text(encoding="utf-8", errors="replace")
            if proc.returncode != 0 or "ISLAND_HIDPI_DONE" not in log:
                print(log, file=sys.stderr)
                raise AssertionError(f"HiDPI 1.5x harness failed rc={proc.returncode}")

        for tag, path in [
            ("hidpi15_direct", out_hidpi_direct),
            ("hidpi15_shared", out_hidpi_shared),
            ("hidpi15_liquid", out_hidpi_liquid),
        ]:
            iw, ih, rgba = read_png_rgba(path)
            sf = iw / w
            assert abs(sf - 1.5) < 0.05, f"{tag} expected 1.5x pixel buffer, got {iw}x{ih}"
            h_pill = sample_mean_rgba(iw, ih, rgba, int(round(72 * sf)), int(round(41 * sf)), 3)
            h_bend = sample_mean_rgba(iw, ih, rgba, int(round(465 * sf)), int(round(40 * sf)), 3)
            h_pop = sample_mean_rgba(iw, ih, rgba, int(round(120 * sf)), int(round(165 * sf)), 4)
            assert h_pill[0] > 50.0 and h_bend[0] > 50.0 and h_pop[0] > 50.0, (
                f"{tag} missing frosted lift: pill={h_pill} bend={h_bend} pop={h_pop}"
            )
            for label, (x0, y0, x1, y1), cap in [
                (f"{tag}/fracPill", (int(32 * sf), int(20 * sf), min(iw, int(112 * sf)), min(ih, int(64 * sf))), h_pill[:3]),
                (f"{tag}/cornerBend", (int(406 * sf), int(20 * sf), min(iw, int(526 * sf)), min(ih, int(140 * sf))), h_bend[:3]),
                (f"{tag}/popupHost", (int(30 * sf), int(114 * sf), min(iw, int(214 * sf)), min(ih, int(218 * sf))), h_pop[:3]),
            ]:
                ov, worst, pos = count_bright_overshoot(iw, rgba, x0, y0, x1, y1, cap, tol=3.0)
                assert ov == 0, f"{label} has {ov} bright rim pixels at 1.5x scale! interior={cap} worst={worst}@{pos}"

        # 7. Full live AbyssBar detached + joined Island outer-perimeter check over split wallpaper
        bw, bh = 960, 200
        split_wp = tmp / "split_wp.png"
        write_png_rgb(split_wp, bw, bh, lambda x, y: (220, 228, 238) if x < 540 else (18, 22, 28))
        bar_cfg = json.loads(cfg_file.read_text(encoding="utf-8"))
        bar_cfg["background"]["wallpaperPath"] = str(split_wp)
        bar_cfg["abyss"].setdefault("modules", {})["configured"] = True
        bar_cfg["abyss"]["modules"]["edgeJoinModules"] = {"top": True, "right": False, "bottom": False, "left": False}
        bar_cfg["abyss"]["modules"]["placements"] = [
            {"id": "ws1", "kind": "workspaces", "edge": "top", "position": 0.45, "enabled": True, "detached": True, "alignment": "free"},
            {"id": "tm1", "kind": "timer", "edge": "top", "position": 0.62, "enabled": True, "detached": True, "alignment": "free", "autoHide": False},
            {"id": "clk1", "kind": "clock", "edge": "top", "position": 0.20, "enabled": True, "detached": True, "alignment": "free", "groupId": "g1"},
            {"id": "bat1", "kind": "battery", "edge": "top", "position": 0.27, "enabled": True, "detached": True, "alignment": "free", "groupId": "g1"},
        ]
        bar_cfg_home = tmp / "xdg-config-bar"
        bar_cfg_file = bar_cfg_home / "alis" / "config.json"
        bar_cfg_file.parent.mkdir(parents=True, exist_ok=True)
        bar_cfg_file.write_text(json.dumps(bar_cfg), encoding="utf-8")

        out_bar = tmp / "live_bar.png"
        qml_bar = f"""
import QtQuick
import QtQuick.Window
import QtQuick.Effects
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets as Widgets
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks

ShellRoot {{
    Window {{
        id: win
        width: {bw}; height: {bh}; visible: true; color: "transparent"
        Item {{
            id: scene
            anchors.fill: parent
            Rectangle {{ anchors.fill: parent; color: "#12161c" }}
            Item {{
                width: 0; height: 0; clip: true; visible: true
                Widgets.SyncedWallpaperView {{
                    id: sharedWp
                    width: {bw}; height: {bh}; visible: true
                    source: "file://{split_wp}"
                    cache: true; asynchronous: false; smooth: true
                    sourceSize: Qt.size(240, 64)
                    layer.enabled: true; layer.smooth: true; layer.textureSize: Qt.size(240, 64)
                }}
                MultiEffect {{
                    id: sharedEff
                    visible: true; width: {bw}; height: {bh}
                    source: sharedWp
                    autoPaddingEnabled: false; saturation: 0.14; blurEnabled: true; blurMax: 64
                    blur: Math.max(0, Math.min(1, AbyssStyle.contentBlurRadius / 24.0))
                    layer.enabled: true; layer.smooth: true; layer.textureSize: Qt.size(240, 64)
                }}
            }}
            AbyssSurfaceController {{
                id: ctrl
                outputName: "BAR-RIM"
                outputWidth: {bw}; outputHeight: {bh}
                edgeInsets: ({{ left: 10, top: 10, right: 10, bottom: 10 }})
                presented: true
                presentationItem: scene
                sharedFrostedBackdropTex: sharedEff
                sharedFrostedBackdropReady: sharedWp.status === Image.Ready
                sharedFrostedWallpaperUrl: "file://{split_wp}"
                sharedFrostedBlurAmount: Math.max(0, Math.min(1, AbyssStyle.contentBlurRadius / 24.0))
            }}
            AbyssBar {{
                id: bar
                anchors.fill: parent
                outputName: "BAR-RIM"
                edge: "top"
                liquidController: ctrl
            }}
        }}
        property int step: 0
        Timer {{
            id: drv; interval: 700; running: true; repeat: false
            onTriggered: {{
                if (win.step === 0) {{
                    Appearance.m3colors.darkmode = true
                    Appearance.m3colors.m3background = "#0a0f15"
                    Appearance.m3colors.m3surface = "#0a0f15"
                    Appearance.m3colors.m3onSurface = "#e0e5f3"
                    Appearance.m3colors.m3shadow = "#000000"
                    win.step = 1; drv.interval = 600; drv.restart(); return
                }}
                if (win.step === 1) {{
                    for (let j = 0; j < bar.joinedIslandPaintGroups.length; ++j) {{
                        const g = bar.joinedIslandPaintGroups[j]
                        console.log("ISLAND_GRP " + g.key + " x=" + g.x + " y=" + g.y + " w=" + g.width + " h=" + g.height)
                    }}
                    scene.grabToImage(res => {{
                        res.saveToFile("{out_bar}")
                        console.log("ISLAND_LIVE_BAR_DONE")
                        Qt.quit()
                    }})
                }}
            }}
        }}
    }}
}}
"""
        (tmp / "shell.qml").write_text(qml_bar, encoding="utf-8")
        with private_wayland(tmp) as env:
            env["XDG_CONFIG_HOME"] = str(bar_cfg_home)
            env["XDG_CACHE_HOME"] = str(tmp / "xdg-cache-bar")
            env["XDG_STATE_HOME"] = str(tmp / "xdg-state-bar")
            proc = run_qs(tmp, env, timeout=45)
            log = (tmp / "native-test-qs.log").read_text(encoding="utf-8", errors="replace")
            if proc.returncode != 0 or "ISLAND_LIVE_BAR_DONE" not in log:
                print(log, file=sys.stderr)
                raise AssertionError(f"Live AbyssBar harness failed rc={proc.returncode}")
            grp_boxes = []
            for line in log.splitlines():
                m = re.search(r"ISLAND_GRP\s+(\S+)\s+x=([0-9.\-]+)\s+y=([0-9.\-]+)\s+w=([0-9.\-]+)\s+h=([0-9.\-]+)", line)
                if m:
                    grp_boxes.append((m.group(1), float(m.group(2)), float(m.group(3)), float(m.group(4)), float(m.group(5))))
            assert len(grp_boxes) >= 2, f"Expected >=2 live AbyssBar island groups, got {grp_boxes}"
            biw, bih, brgba = read_png_rgba(out_bar)
            # Max frosted surface (#0a0f15 * 0.855 + (220,228,238) * 0.145) = (40,46,52)
            bar_cap = (44.0, 50.0, 56.0)
            for gname, gx, gy, gw, gh in grp_boxes:
                x0, y0 = max(0, int(gx) - 3), max(0, int(gy) - 3)
                x1, y1 = min(biw, int(gx + gw) + 4), min(bih, int(gy + gh) + 4)
                ov = 0
                worst = (0, 0, 0)
                wpos = None
                for py in range(y0, y1):
                    for px_ in range(x0, x1):
                        if gx + 4 <= px_ <= gx + gw - 4 and gy + 4 <= py <= gy + gh - 4:
                            continue
                        r, g, b, _ = px(biw, brgba, px_, py)
                        if r > bar_cap[0] + 4 or g > bar_cap[1] + 4 or b > bar_cap[2] + 4:
                            ov += 1
                            if r + g + b > sum(worst):
                                worst = (r, g, b)
                                wpos = (px_, py)
                assert ov == 0, f"live_bar/{gname} has {ov} bright rim pixels on outer perimeter! worst={worst}@{wpos}"

        print(
            f"ISLAND_WHITE_BORDER_OPENGL_PASS "
            f"dark_in=({frac_in[0]:.0f},{frac_in[1]:.0f},{frac_in[2]:.0f}) "
            f"shared_in=({sh_frac_in[0]:.0f},{sh_frac_in[1]:.0f},{sh_frac_in[2]:.0f}) "
            f"half_in=({half_frac_in[0]:.0f},{half_frac_in[1]:.0f},{half_frac_in[2]:.0f}) "
            f"low_delta={low_delta:.1f} "
            f"light_in=({lt_frac_in[0]:.0f},{lt_frac_in[1]:.0f},{lt_frac_in[2]:.0f}) "
            f"hidpi15=ok live_bar_groups={len(grp_boxes)} "
            f"overshoot_pixels=0"
        )
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
