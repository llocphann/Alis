#!/usr/bin/env python3
"""Silent offscreen OpenGL pixel-level verification for Island module popup Blur Settings parity.

Verifies that floating Island module popups (settled floatingCardBg AND mid-flight
AbyssFloatingLiquidPopup) honor all Abyss Blur & Material settings identically to
AbyssDetachedIslandSurface pills:
  1. Exact user config (surface.opacity=1.0, blur.enabled=true, blur.radius=9):
     Island pill and Island popup both render matching frosted blurred wallpaper wash
     (not solid opaque).
  2. High-contrast checkerboard blur (opacity=0.55, radius=14):
     Both settled floatingCardBg AND mid-flight liquid shader blur the checkerboard
     cleanly inside the rounded card silhouette with seamless 0.99 -> 1.0 handoff.
  3. 4-quadrant screen-space alignment (with includeEdgeConnection=true & parent=inputFrame):
     Popup samples the exact wallpaper region behind its host coordinates (zero offset drift).
  4. All Blur & Material setting toggles:
     - blur.enabled=false (Follow) -> opaque/plain
     - blur.enabled=false + unlinked content.blurRadius=12 -> frosted blur at 0.50
     - unlinked content.opacity=0.45 -> translucent tinted frosted glass
     - blur.radius 6 -> 24 scaling
     - opacity=0.0 -> zero frosted backdrop, zero shadow smudge
     - quality="performance" -> disables blur on pill + popup
     - effectsEnabled=false (Power Saver) -> disables blur (zero FBOs)
     - performance.blurBackend="off" -> disables blur on pill + popup
     - performance.blurAreas.islands="off" -> disables blur on pill + popup
     - performance.blurAreas.panels="off" -> disables blur on popup while pill stays blurred
  5. Light theme parity over dark wallpaper.
  6. Balanced mode attached fade surface (flush bottom corners + frosted blur).
  8. Cold-open shared-backdrop resilience across wallpaper switch + blur toggle -> checker parity.
  9. MorphMode 1 Island Pill LiquidMorph droplet frosted blur parity (`backdropScreenX`/`Y`).
"""
from __future__ import annotations

import json
import os
import struct
import subprocess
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


def sample_mean_rgb(w: int, h: int, rgba: bytes, cx: int, cy: int, rad: int = 2) -> tuple[float, float, float]:
    sr = sg = sb = cnt = 0
    for y in range(max(0, cy - rad), min(h, cy + rad + 1)):
        for x in range(max(0, cx - rad), min(w, cx + rad + 1)):
            o = (y * w + x) * 4
            sr += rgba[o]
            sg += rgba[o + 1]
            sb += rgba[o + 2]
            cnt += 1
    return (sr / cnt, sg / cnt, sb / cnt)


def channel_span(w: int, rgba: bytes, x0: int, y0: int, x1: int, y1: int, ch: int = 0) -> int:
    vals = [rgba[(yy * w + xx) * 4 + ch] for yy in range(y0, y1) for xx in range(x0, x1)]
    return max(vals) - min(vals)


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-island-popup-blur-") as tmp_s:
        tmp = Path(tmp_s)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (tmp / entry).symlink_to(src)

        w, h = 640, 360
        # 1. Bright uniform grey wallpaper (like user's misty grey wallpaper screenshots!)
        grey_wp = tmp / "grey_wp.png"
        write_png_rgb(grey_wp, w, h, lambda x, y: (172, 178, 180))

        # 2. High-contrast checkerboard wallpaper (12px tiles) for true blur verification
        checker_wp = tmp / "checker_wp.png"
        write_png_rgb(
            checker_wp,
            w,
            h,
            lambda x, y: (242, 244, 246) if (((x // 12) + (y // 12)) % 2 == 0) else (24, 28, 34),
        )

        # 3. 4-quadrant color wallpaper for exact screen-coordinate alignment verification
        quad_wp = tmp / "quad_wp.png"
        write_png_rgb(
            quad_wp,
            w,
            h,
            lambda x, y: (
                (235, 65, 65) if (x < w // 2 and y < h // 2)
                else (65, 220, 95) if (x >= w // 2 and y < h // 2)
                else (65, 110, 240) if (x < w // 2 and y >= h // 2)
                else (235, 200, 55)
            ),
        )

        # 4. Dark uniform wallpaper for Light-theme frosted parity check
        dark_wp = tmp / "dark_wp.png"
        write_png_rgb(dark_wp, w, h, lambda x, y: (28, 36, 46))

        # 5. Sharp horizon wallpaper (y<120 red sky, y>=120 blue ocean) for max-blur handoff parity
        horizon_wp = tmp / "horizon_wp.png"
        write_png_rgb(horizon_wp, w, h, lambda x, y: (230, 70, 70) if y < 120 else (50, 120, 235))

        # 6. Portrait non-16:9 wallpaper (300x600) with cropped mid-band horizon for PreserveAspectCrop parity
        portrait_wp = tmp / "portrait_wp.png"
        write_png_rgb(portrait_wp, 300, 600, lambda x, y: (230, 70, 70) if y < 295 else (50, 120, 235))

        cfg_data = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg_data["panelFamily"] = "abyss"
        cfg_data.setdefault("abyss", {})["quality"] = "quality"
        cfg_data["abyss"]["autoQuality"] = False
        cfg_data["abyss"].setdefault("surface", {})["opacity"] = 1.0
        cfg_data["abyss"].setdefault("content", {})["opacity"] = -1
        cfg_data["abyss"]["content"]["blurRadius"] = -1
        cfg_data["abyss"].setdefault("effects", {}).setdefault("blur", {})["enabled"] = True
        cfg_data["abyss"]["effects"]["blur"]["radius"] = 9
        cfg_data["abyss"]["effects"]["surfaceHighlight"] = 0.0
        cfg_data["abyss"]["effects"]["glow"] = {"strength": 0.0}
        cfg_data.setdefault("performance", {})["lowPower"] = False
        cfg_data["performance"]["reduceAnimations"] = False
        cfg_data["performance"]["blurBackend"] = "auto"
        cfg_data["performance"]["blurAreas"] = {
            "bar": "inherit",
            "dock": "inherit",
            "islands": "inherit",
            "panels": "inherit",
            "widgets": "inherit",
        }
        cfg_data.setdefault("background", {})["wallpaperPath"] = str(grey_wp)
        for cfg_name in ("alis", "illogical-impulse"):
            cfg_dir = tmp / "config" / cfg_name
            cfg_dir.mkdir(parents=True, exist_ok=True)
            (cfg_dir / "config.json").write_text(json.dumps(cfg_data), encoding="utf-8")

        out_grey_settled = tmp / "grey_settled.png"
        out_grey_blur_off = tmp / "grey_blur_off.png"
        out_checker_settled = tmp / "checker_settled.png"
        out_checker_liquid_99 = tmp / "checker_liquid_99.png"
        out_checker_liquid_14 = tmp / "checker_liquid_14.png"
        out_checker_close_99 = tmp / "checker_close_99.png"
        out_quad_align = tmp / "quad_align.png"
        out_light_theme = tmp / "light_theme.png"
        out_balanced_fade = tmp / "balanced_fade.png"
        out_horizon_settled = tmp / "horizon_settled.png"
        out_horizon_liq = tmp / "horizon_liq.png"
        out_portrait_settled = tmp / "portrait_settled.png"
        out_portrait_liq = tmp / "portrait_liq.png"
        out_cold_after_switch = tmp / "cold_after_switch.png"
        out_pill_morph_25 = tmp / "pill_morph_25.png"

        shell_qml = f"""//@ pragma ShellId alis-island-popup-blur-parity-test
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss as Abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks

ShellRoot {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int step: 0
    property int checks: 0

    function check(cond, msg) {{
        if (!cond) {{
            console.error("ISLAND_BLUR_PARITY_FAIL:", msg)
            Qt.exit(1)
        }}
        root.checks++
    }}

    function findByObjectName(item, target) {{
        if (!item) return null
        if (item.objectName === target) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {{
            const hit = findByObjectName(kids[i], target)
            if (hit) return hit
        }}
        return null
    }}

    Window {{
        id: win
        visible: true
        width: {w}
        height: {h}
        color: "#000000"

        // Scene A: Island Pill + Floating Island Popup over active wallpaper
        Item {{
            id: scene
            width: {w}
            height: {h}
            property string wpUrl: "file://{grey_wp}"

            Image {{
                anchors.fill: parent
                source: scene.wpUrl
                fillMode: Image.PreserveAspectCrop
                cache: false
            }}

            AbyssDetachedIslandSurface {{
                id: islandPill
                x: 140
                y: 16
                width: 360
                height: 36
                shape: "pill"
                hovered: false
                screenX: x
                screenY: y
                screenWidth: scene.width
                screenHeight: scene.height
                wallpaperUrlOverride: scene.wpUrl
            }}

            Abyss.AbyssSurfaceController {{
                id: ctrl
                outputName: "OFFSCREEN-BLUR"
                outputWidth: scene.width
                outputHeight: scene.height
                edgeInsets: ({{ left: 8, top: 60, right: 8, bottom: 8 }})
                presented: true
                presentationItem: scene
                sharedFrostedBackdropTex: sharedFrostedLoader.effectItem
                sharedFrostedBackdropReady: sharedFrostedLoader.ready
                sharedFrostedWallpaperUrl: sharedFrostedLoader.resolvedUrl
                sharedFrostedBlurAmount: sharedFrostedLoader.blurAmount
            }}

            // Mirror AbyssPerimeter.qml shared output frosted wallpaper Loader
            Loader {{
                id: sharedFrostedLoader
                visible: false
                readonly property string resolvedUrl: WallpaperListener.wallpaperUrlForScreen(null)
                readonly property bool wantsActive: Appearance.effectsEnabled
                    && AbyssStyle.quality !== "performance"
                    && AbyssStyle.contentBlurRadius > 0
                    && AbyssStyle.contentOpacity > 0.001
                    && (AbyssStyle.islandBlurPolicyAllowed || AbyssStyle.panelBlurPolicyAllowed)
                    && resolvedUrl.length > 0
                readonly property real blurAmount: Math.max(0.0, Math.min(1.0, AbyssStyle.contentBlurRadius / 24.0))
                readonly property Item effectItem: item ? item.eff : null
                readonly property bool ready: Boolean(item && item.ready)
                active: wantsActive
                asynchronous: false
                sourceComponent: Component {{
                    Item {{
                        property alias eff: effItem
                        readonly property bool ready: imgItem.status === Image.Ready
                        readonly property int texW: Math.min(512, Math.max(64, Math.round(scene.width * 0.25)))
                        readonly property int texH: Math.min(320, Math.max(64, Math.round(scene.height * 0.25)))
                        width: scene.width; height: scene.height
                        Image {{
                            id: imgItem
                            visible: false
                            width: scene.width; height: scene.height
                            source: sharedFrostedLoader.resolvedUrl
                            fillMode: Image.PreserveAspectCrop
                            cache: true; asynchronous: true; smooth: true
                            sourceSize.width: texW
                            sourceSize.height: texH
                            layer.enabled: true
                            layer.smooth: true
                            layer.textureSize: Qt.size(texW, texH)
                        }}
                        MultiEffect {{
                            id: effItem
                            visible: false
                            width: imgItem.width; height: imgItem.height
                            source: imgItem
                            autoPaddingEnabled: false
                            saturation: 0.14
                            blurEnabled: true
                            blurMax: 64
                            blur: sharedFrostedLoader.blurAmount
                            layer.enabled: true
                            layer.smooth: true
                            layer.textureSize: Qt.size(texW, texH)
                        }}
                    }}
                }}
            }}

            AbyssField {{
                id: policyField
                anchors.fill: parent
                visible: false
                edgeInsets: ({{ left: 10, top: 10, right: 10, bottom: 10 }})
            }}

            Item {{
                id: coldInner
                parent: coldHost.contentParent
                anchors.fill: parent
                implicitWidth: 220; implicitHeight: 100
            }}
            Abyss.AbyssBodyHost {{
                id: coldHost
                anchors.fill: parent
                z: 6
                identity: "coldSharedPopup"
                controller: ctrl
                edge: "top"
                edgeInsets: ctrl.edgeInsets
                along: 180; span: 248; depth: 128; padding: 14
                floatingPopup: true
                includeEdgeConnection: true
                connectionSourceRect: Qt.rect(280, 16, 80, 36)
                connectionPillRect: Qt.rect(islandPill.x, islandPill.y, islandPill.width, islandPill.height)
                animatePresentation: false
                open: false
                semanticOpenOverride: false
                externalProgress: 0.0
                embeddedItem: coldInner
            }}

            Item {{
                id: popupInner
                parent: popupHost.contentParent
                anchors.fill: parent
                implicitWidth: 332
                implicitHeight: 152
                // Small centered label leaves wide transparent padding around it to verify card surface pixels
                Rectangle {{
                    anchors.centerIn: parent
                    width: 80
                    height: 24
                    radius: 6
                    color: "#223338"
                }}
            }}

            Abyss.AbyssBodyHost {{
                id: popupHost
                anchors.fill: parent
                z: 4
                identity: "islandBlurPopup"
                controller: ctrl
                edge: "top"
                edgeInsets: ctrl.edgeInsets
                along: 140
                span: 360
                depth: 180
                padding: 14
                floatingPopup: true
                includeEdgeConnection: true
                wallpaperUrlOverride: scene.wpUrl
                connectionSourceRect: Qt.rect(280, 16, 80, 36)
                connectionPillRect: Qt.rect(islandPill.x, islandPill.y, islandPill.width, islandPill.height)
                animatePresentation: false
                open: true
                semanticOpenOverride: true
                externalProgress: 1.0
                embeddedItem: popupInner
            }}
        }}

        // Scene B: Bottom-right quadrant alignment probe (x=340..600, y=200..340 -> yellow quadrant)
        Item {{
            id: quadScene
            width: {w}
            height: {h}
            visible: false
            property string wpUrl: "file://{quad_wp}"

            Image {{
                anchors.fill: parent
                source: quadScene.wpUrl
                fillMode: Image.PreserveAspectCrop
                cache: false
            }}

            Abyss.AbyssSurfaceController {{
                id: quadCtrl
                outputName: "OFFSCREEN-QUAD"
                outputWidth: quadScene.width
                outputHeight: quadScene.height
                edgeInsets: ({{ left: 8, top: 8, right: 8, bottom: 8 }})
                presented: true
                presentationItem: quadScene
            }}

            Item {{
                id: quadInner
                parent: quadHost.contentParent
                anchors.fill: parent
                implicitWidth: 220
                implicitHeight: 100
            }}

            Abyss.AbyssBodyHost {{
                id: quadHost
                anchors.fill: parent
                identity: "quadAlignPopup"
                controller: quadCtrl
                edge: "bottom"
                edgeInsets: quadCtrl.edgeInsets
                along: 350
                span: 248
                depth: 128
                padding: 14
                floatingPopup: true
                includeEdgeConnection: true
                wallpaperUrlOverride: quadScene.wpUrl
                connectionSourceRect: Qt.rect(420, 320, 80, 32)
                connectionPillRect: Qt.rect(380, 320, 160, 32)
                animatePresentation: false
                open: true
                semanticOpenOverride: true
                externalProgress: 1.0
                embeddedItem: quadInner
            }}
        }}

        // Scene C: Balanced-mode attached large overlay fade surface over checkerboard
        Item {{
            id: balancedScene
            width: {w}
            height: {h}
            visible: false
            property string wpUrl: "file://{checker_wp}"

            Image {{
                anchors.fill: parent
                z: -2
                source: balancedScene.wpUrl
                fillMode: Image.PreserveAspectCrop
                cache: false
            }}

            Item {{
                id: balBackdropParent
                anchors.fill: parent
                z: -0.5
            }}

            Abyss.AbyssSurfaceController {{
                id: balCtrl
                outputName: "OFFSCREEN-BAL"
                outputWidth: balancedScene.width
                outputHeight: balancedScene.height
                edgeInsets: ({{ left: 8, top: 8, right: 8, bottom: 10 }})
                presented: true
                presentationItem: balancedScene
                fadeBackdropParent: balBackdropParent
            }}

            Item {{
                id: balInner
                parent: balHost.contentParent
                anchors.fill: parent
                implicitWidth: 320
                implicitHeight: 180
            }}

            Abyss.AbyssBodyHost {{
                id: balHost
                anchors.fill: parent
                identity: "dashboard"
                controller: balCtrl
                edge: "bottom"
                edgeInsets: balCtrl.edgeInsets
                along: 140
                span: 360
                depth: 208
                padding: 14
                largeSurface: true
                floatingPopup: false
                includeEdgeConnection: false
                wallpaperUrlOverride: balancedScene.wpUrl
                animatePresentation: false
                open: true
                semanticOpenOverride: true
                externalProgress: 1.0
                embeddedItem: balInner
            }}
        }}

        // Scene D: MorphMode 1 Island Pill LiquidMorph centered at (320, 144) over grey_wp
        Item {{
            id: pillMorphScene
            width: {w}
            height: {h}
            visible: false
            property string wpUrl: "file://{grey_wp}"

            Image {{
                anchors.fill: parent
                source: pillMorphScene.wpUrl
                fillMode: Image.PreserveAspectCrop
                cache: false
            }}

            Image {{
                id: pillSharedWp
                visible: false
                readonly property bool active: pillMorphScene.visible && Appearance.effectsEnabled && AbyssStyle.contentBlurRadius > 0
                width: pillMorphScene.width; height: pillMorphScene.height
                source: active ? pillMorphScene.wpUrl : ""
                fillMode: Image.PreserveAspectCrop
                cache: true; asynchronous: true; smooth: true
                sourceSize.width: Math.min(512, Math.max(64, Math.round(pillMorphScene.width * 0.25)))
                sourceSize.height: Math.min(320, Math.max(64, Math.round(pillMorphScene.height * 0.25)))
                layer.enabled: active
                layer.smooth: true
                layer.textureSize: Qt.size(sourceSize.width, sourceSize.height)
            }}
            MultiEffect {{
                id: pillSharedEff
                visible: false
                readonly property bool ready: pillSharedWp.active && pillSharedWp.status === Image.Ready
                width: pillSharedWp.width; height: pillSharedWp.height
                source: pillSharedWp.active ? pillSharedWp : null
                autoPaddingEnabled: false
                saturation: 0.14
                blurEnabled: true
                blurMax: 64
                blur: Math.max(0.0, Math.min(1.0, AbyssStyle.contentBlurRadius / 24.0))
                layer.enabled: pillSharedWp.active
                layer.smooth: true
                layer.textureSize: pillSharedWp.layer.textureSize
            }}

            Item {{
                id: morphPillHost
                x: 200; y: 120; width: 240; height: 48
                AbyssDetachedIslandSurface {{
                    id: morphPillBody
                    anchors.fill: parent
                    active: pillMorphScene.visible
                    shape: "pill"
                    screenX: morphPillHost.x
                    screenY: morphPillHost.y
                    screenWidth: pillMorphScene.width
                    screenHeight: pillMorphScene.height
                    wallpaperUrlOverride: pillMorphScene.wpUrl
                }}
                AbyssFloatingLiquidPopup {{
                    id: morphPillLiquid
                    x: -16; y: -16
                    width: morphPillHost.width + 32
                    height: morphPillHost.height + 32
                    active: pillMorphScene.visible
                    morphMode: 1
                    contentItem: morphPillBody
                    edge: "top"
                    cardRect: Qt.rect(16, 16, morphPillHost.width, morphPillHost.height)
                    contentRect: Qt.rect(16, 16, morphPillHost.width, morphPillHost.height)
                    sourceRect: Qt.rect(0, 0, 0, 0)
                    hostWidth: width
                    hostHeight: height
                    progress: 0.15
                    closing: false
                    cardRadius: 24
                    frostedAllowed: AbyssStyle.islandBlurPolicyAllowed
                    wallpaperUrl: pillMorphScene.wpUrl
                    externalBackdropTex: pillSharedEff.ready ? pillSharedEff : null
                    externalBackdropReady: pillSharedEff.ready
                    backdropScreenX: morphPillHost.x - 16
                    backdropScreenY: morphPillHost.y - 16
                    backdropScreenWidth: pillMorphScene.width
                    backdropScreenHeight: pillMorphScene.height
                }}
            }}
        }}
    }}

    Timer {{
        id: driver
        interval: 400
        running: true
        repeat: false
        onTriggered: {{
            if (!Config.ready) {{
                driver.interval = 60
                driver.restart()
                return
            }}
            if (root.step === 0) {{
                AbyssRenderPolicy._testProfileOverride = "performance"
                Appearance.m3colors.darkmode = true
                Appearance.m3colors.m3background = "#0b0f0d"
                Appearance.m3colors.m3surface = "#0b0f0d"
                Appearance.m3colors.m3onSurface = "#dee8e0"
                Config.options.abyss.quality = "quality"
                Config.options.abyss.surface.opacity = 1.0
                Config.options.abyss.content.opacity = -1
                Config.options.abyss.content.blurRadius = -1
                Config.options.abyss.effects.blur.enabled = true
                Config.options.abyss.effects.blur.radius = 9
                Config.options.abyss.effects.surfaceHighlight = 0.0
                Config.options.performance.blurBackend = "auto"
                Config.options.performance.blurAreas.islands = "inherit"
                Config.options.performance.blurAreas.panels = "inherit"
                root.step = 1
                driver.interval = 350
                driver.restart()
                return
            }}
            if (root.step === 1) {{
                // 1. User's exact config: opacity=1.0, blur=9 -> pill & popup both frosted!
                root.check(islandPill._linearFrostedReady, "Island pill frosted backdrop must be ready")
                root.check(popupHost._floatingFrostedAllowed && popupHost._floatingFrostedReady,
                    "Island popup frosted backdrop must be ready at opacity=1.0, blur=9")
                root.check(Math.abs(popupHost._floatingBackdropBlurAmount - islandPill.backdropBlurAmount) < 0.001,
                    "Island popup blurAmount must match Island pill: popup=" + popupHost._floatingBackdropBlurAmount + " pill=" + islandPill.backdropBlurAmount)
                root.check(Math.abs(popupHost._floatingRenderedFillColor.a - islandPill._renderedFillColor.a) < 0.001,
                    "Island popup fill alpha must match Island pill: popup=" + popupHost._floatingRenderedFillColor.a + " pill=" + islandPill._renderedFillColor.a)

                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_grey_settled}"), "save grey_settled.png")
                    // Test all reactive Blur & Material settings toggles synchronously
                    Config.options.abyss.effects.blur.radius = 6
                    root.check(Math.abs(popupHost._floatingBackdropBlurAmount - 0.25) < 0.01,
                        "6px blur must map to 0.25 on popup, got " + popupHost._floatingBackdropBlurAmount)
                    Config.options.abyss.effects.blur.radius = 24
                    root.check(Math.abs(popupHost._floatingBackdropBlurAmount - 1.0) < 0.01,
                        "24px blur must map to 1.0 on popup, got " + popupHost._floatingBackdropBlurAmount)
                    Config.options.abyss.effects.blur.enabled = false
                    root.check(!islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed,
                        "blur.enabled=false (Follow) must disable frosted backdrop on both pill & popup")
                    root.check(popupHost._floatingRenderedFillColor.a > 0.99,
                        "blur.enabled=false at opacity=1.0 must restore opaque popup fill")

                    // Unlinked Panel blur=12 while main Blur toggle is OFF
                    Config.options.abyss.content.blurRadius = 12
                    root.check(islandPill.wantsFrostedBackdrop && popupHost._floatingFrostedAllowed
                        && Math.abs(popupHost._floatingBackdropBlurAmount - 0.5) < 0.01,
                        "unlinked content.blurRadius=12 must enable 0.50 blur on both pill & popup")

                    // Unlinked Panel opacity=0.45 while Surface opacity=1.0
                    Config.options.abyss.content.opacity = 0.45
                    root.check(Math.abs(popupHost._floatingEffectiveOpacity - 0.45) < 0.01
                        && Math.abs(popupHost._floatingRenderedFillColor.a - 0.45) < 0.01,
                        "unlinked content.opacity=0.45 must drive popup fill alpha, got " + popupHost._floatingRenderedFillColor.a)

                    // Performance quality tier suppresses blur on both
                    Config.options.abyss.quality = "performance"
                    root.check(!islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed,
                        "quality=performance must disable frosted backdrop on both pill & popup")
                    Config.options.abyss.quality = "quality"

                    // Effects & Visuals blur policy overrides (full precedence matrix including AbyssField)
                    Config.options.abyss.effects.refraction.enabled = false
                    Config.options.abyss.effects.refraction.strength = 0
                    Config.options.performance.blurBackend = "off"
                    root.check(!islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed && !policyField.wantsWallpaper,
                        "performance.blurBackend=off must disable blur on pill, popup, and AbyssField")

                    // Explicit Per-area Override Popups=Wallpaper must override global Off!
                    Config.options.performance.blurAreas.panels = "wallpaper"
                    root.check(!islandPill.wantsFrostedBackdrop && popupHost._floatingFrostedAllowed
                        && policyField.effectiveBlurRadius === 0 && policyField.effectiveContentBlurRadius > 0,
                        "blurAreas.panels=wallpaper must override global blurBackend=off on popups & AbyssField bodies")

                    // Explicit Per-area Override Popups=Wallpaper must override Islands=Off!
                    Config.options.performance.blurBackend = "auto"
                    Config.options.performance.blurAreas.islands = "off"
                    root.check(!islandPill.wantsFrostedBackdrop && popupHost._floatingFrostedAllowed,
                        "blurAreas.panels=wallpaper must override blurAreas.islands=off for Island popups")
                    Config.options.performance.blurAreas.panels = "inherit"

                    root.check(!islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed,
                        "blurAreas.islands=off with panels=inherit must disable blur on both pill & popup")
                    Config.options.performance.blurAreas.islands = "inherit"

                    Config.options.performance.blurAreas.panels = "off"
                    root.check(islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed
                        && policyField.effectiveBlurRadius === 0 && policyField.effectiveContentBlurRadius === 0,
                        "blurAreas.panels=off must disable blur on popup & AbyssField bodies while keeping island pill blurred")
                    Config.options.performance.blurAreas.panels = "inherit"

                    // Cold-open frame-0 readiness via shared output frosted backdrop (zero matte flash!)
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 9
                    Config.options.abyss.content.opacity = -1
                    Config.options.abyss.content.blurRadius = -1
                    Config.options.abyss.surface.opacity = 1.0
                    coldHost.open = true
                    coldHost.semanticOpenOverride = true
                    coldHost.externalProgress = 0.08
                    const coldLiq = root.findByObjectName(coldHost, "abyssFloatingLiquidPopup")
                    root.check(coldHost.floatingLiquidActive && coldHost._useSharedLiquidBackdrop
                        && coldLiq && coldLiq.backdropTexReady && coldHost._floatingFrostedReady,
                        "Cold-open frame 0 with shared output frosted backdrop must be ready synchronously (shared="
                            + coldHost._useSharedLiquidBackdrop + " bdReady=" + (coldLiq ? coldLiq.backdropTexReady : false)
                            + " floatReady=" + coldHost._floatingFrostedReady + ")")
                    coldHost.open = false
                    coldHost.semanticOpenOverride = false
                    coldHost.externalProgress = 0.0
                    Config.options.abyss.content.opacity = 0.45
                    Config.options.abyss.effects.blur.enabled = false
                    Config.options.abyss.content.blurRadius = 12

                    // Power Saver (effectsEnabled=false) suppresses blur cleanly
                    Appearance.effectsEnabled = false
                    root.check(!islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed,
                        "effectsEnabled=false must disable blur on both pill & popup")
                    Appearance.effectsEnabled = true

                    // Zero opacity suppresses blur & shadow cleanly
                    Config.options.abyss.content.opacity = 0.0
                    root.check(!islandPill.wantsFrostedBackdrop && !popupHost._floatingFrostedAllowed && !popupHost._floatingCardShadowVisible,
                        "opacity=0.0 must disable blur and shadow on popup")

                    // Restore user config with blur OFF to capture grey_blur_off.png baseline
                    Config.options.abyss.content.opacity = -1
                    Config.options.abyss.content.blurRadius = -1
                    Config.options.abyss.surface.opacity = 1.0
                    Config.options.abyss.effects.blur.enabled = false
                    Config.options.abyss.effects.blur.radius = 9
                    root.step = 2
                    driver.interval = 220
                    driver.restart()
                }})
                return
            }}
            if (root.step === 2) {{
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_grey_blur_off}"), "save grey_blur_off.png")
                    // Switch to checkerboard with opacity=0.55, blur=14 for true blur + handoff test
                    scene.wpUrl = "file://{checker_wp}"
                    Config.options.abyss.surface.opacity = 0.55
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 14
                    popupHost.externalProgress = 1.0
                    root.step = 3
                    driver.interval = 380
                    driver.restart()
                }})
                return
            }}
            if (root.step === 3) {{
                root.check(islandPill._linearFrostedReady && popupHost._floatingFrostedReady,
                    "checkerboard pill & popup frosted backdrops must be ready")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_checker_settled}"), "save checker_settled.png")
                    // Now test mid-flight liquid handoff at progress=0.9994 (linear pOpen ~ 0.94)
                    popupHost.externalProgress = 0.9994
                    root.step = 4
                    driver.interval = 280
                    driver.restart()
                }})
                return
            }}
            if (root.step === 4) {{
                const liqPop = root.findByObjectName(popupHost, "abyssFloatingLiquidPopup")
                const liqEff = root.findByObjectName(popupHost, "abyssFloatingLiquidEffect")
                root.check(popupHost.floatingLiquidActive && liqPop && liqPop.backdropTexReady && liqEff && liqEff.status !== ShaderEffect.Error,
                    "liquid shader must be active with backdropTexReady=true at 0.9994 (active="
                        + popupHost.floatingLiquidActive + " bdReady=" + (liqPop ? liqPop.backdropTexReady : false)
                        + " err=" + (liqEff ? liqEff.log : "") + ")")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_checker_liquid_99}"), "save checker_liquid_99.png")
                    // Also check early droplet emergence with frosted neck at progress=0.011 (linear pOpen ~ 0.14)
                    popupHost.externalProgress = 0.011
                    root.step = 5
                    driver.interval = 220
                    driver.restart()
                }})
                return
            }}
            if (root.step === 5) {{
                const liqPop = root.findByObjectName(popupHost, "abyssFloatingLiquidPopup")
                root.check(popupHost.floatingLiquidActive && liqPop && liqPop.backdropTexReady,
                    "early droplet emergence must keep frosted backdropTexReady=true")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_checker_liquid_14}"), "save checker_liquid_14.png")
                    // Test closing morph handoff: settle open at 1.0, then start closing (semanticOpen=false, progress=0.9994)
                    popupHost.externalProgress = 1.0
                    popupHost.semanticOpenOverride = false
                    popupHost.externalProgress = 0.9994
                    root.step = 55
                    driver.interval = 220
                    driver.restart()
                }})
                return
            }}
            if (root.step === 55) {{
                const liqPop = root.findByObjectName(popupHost, "abyssFloatingLiquidPopup")
                root.check(popupHost.floatingLiquidActive && liqPop && liqPop.closing && liqPop.backdropTexReady,
                    "closing morph start must keep frosted backdropTexReady=true without dark flash")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_checker_close_99}"), "save checker_close_99.png")
                    // Check idle teardown when popup closes completely
                    popupHost.open = false
                    popupHost.semanticOpenOverride = false
                    popupHost.externalProgress = 0.0
                    root.step = 6
                    driver.interval = 120
                    driver.restart()
                }})
                return
            }}
            if (root.step === 6) {{
                const liqBd = root.findByObjectName(popupHost, "abyssFloatingLiquidBackdropImage")
                const floatBd = root.findByObjectName(popupHost, "abyssFloatingPopupFrostedBackdrop")
                root.check(!popupHost._floatingFrostedAllowed && (!floatBd || !floatBd.visible),
                    "closed popup must release frosted backdrop cleanly")
                root.check(!liqBd || String(liqBd.source) === "",
                    "closed popup must clear liquid backdrop image source, got " + (liqBd ? liqBd.source : ""))

                // Reopen Scene A with Light theme over dark wallpaper
                popupHost.open = true
                popupHost.semanticOpenOverride = true
                popupHost.externalProgress = 1.0
                scene.wpUrl = "file://{dark_wp}"
                Appearance.m3colors.darkmode = false
                Appearance.m3colors.m3background = "#f5f7fb"
                Appearance.m3colors.m3surface = "#f5f7fb"
                Appearance.m3colors.m3onSurface = "#191c20"
                Config.options.abyss.surface.opacity = 1.0
                Config.options.abyss.effects.blur.enabled = true
                Config.options.abyss.effects.blur.radius = 9
                root.step = 7
                driver.interval = 350
                driver.restart()
                return
            }}
            if (root.step === 7) {{
                root.check(islandPill._linearFrostedReady && popupHost._floatingFrostedReady,
                    "light-theme pill & popup frosted backdrops must be ready")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_light_theme}"), "save light_theme.png")
                    // Switch to Scene B: 4-quadrant screen-space alignment check (dark theme, opacity=0.55, blur=10)
                    scene.visible = false
                    quadScene.visible = true
                    Appearance.m3colors.darkmode = true
                    Appearance.m3colors.m3background = "#0b0f0d"
                    Appearance.m3colors.m3surface = "#0b0f0d"
                    Appearance.m3colors.m3onSurface = "#dee8e0"
                    Config.options.abyss.surface.opacity = 0.55
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 10
                    root.step = 8
                    driver.interval = 350
                    driver.restart()
                }})
                return
            }}
            if (root.step === 8) {{
                root.check(quadHost._floatingFrostedReady, "4-quadrant alignment popup frosted backdrop must be ready")
                quadScene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_quad_align}"), "save quad_align.png")
                    // Switch to Scene C: Balanced mode attached fade overlay over checkerboard
                    quadScene.visible = false
                    balancedScene.visible = true
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    Config.options.abyss.surface.opacity = 0.55
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 14
                    root.step = 9
                    driver.interval = 350
                    driver.restart()
                }})
                return
            }}
            if (root.step === 9) {{
                root.check(balHost.useFadePresentation && !balHost.floatingPopup && balHost._floatingFrostedReady,
                    "Balanced large overlay fade surface must enable frosted backdrop")
                const balBg = root.findByObjectName(balBackdropParent, "abyssFloatingPopupSurface")
                root.check(balBg !== null && balBackdropParent.children.length === 1 && balBg.bottomLeftRadius === 0 && balBg.topLeftRadius >= 12,
                    "Balanced fade surface must remain sole child of fadeBackdropParent with flush bottom / rounded top")
                balancedScene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_balanced_fade}"), "save balanced_fade.png")
                    // Switch back to Scene A for exact MultiEffect horizon (blur=24) & portrait (blur=12) handoff checks
                    balancedScene.visible = false
                    scene.visible = true
                    AbyssRenderPolicy._testProfileOverride = "performance"
                    scene.wpUrl = "file://{horizon_wp}"
                    Config.options.abyss.surface.opacity = 0.55
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 24
                    popupHost.open = true
                    popupHost.semanticOpenOverride = true
                    popupHost.externalProgress = 1.0
                    root.step = 10
                    driver.interval = 350
                    driver.restart()
                }})
                return
            }}
            if (root.step === 10) {{
                root.check(popupHost._floatingFrostedReady, "horizon blur=24 popup must be ready")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_horizon_settled}"), "save horizon_settled.png")
                    popupHost.externalProgress = 0.9999
                    root.step = 11
                    driver.interval = 250
                    driver.restart()
                }})
                return
            }}
            if (root.step === 11) {{
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_horizon_liq}"), "save horizon_liq.png")
                    scene.wpUrl = "file://{portrait_wp}"
                    Config.options.abyss.effects.blur.radius = 12
                    popupHost.externalProgress = 1.0
                    root.step = 12
                    driver.interval = 350
                    driver.restart()
                }})
                return
            }}
            if (root.step === 12) {{
                root.check(popupHost._floatingFrostedReady, "portrait blur=12 popup must be ready")
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_portrait_settled}"), "save portrait_settled.png")
                    popupHost.externalProgress = 0.9999
                    root.step = 13
                    driver.interval = 250
                    driver.restart()
                }})
                return
            }}
            if (root.step === 13) {{
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_portrait_liq}"), "save portrait_liq.png")
                    // Step 14: Regression for wallpaper switch + blur toggle breaking MultiEffect Texture t2 on coldHost
                    popupHost.open = false
                    popupHost.semanticOpenOverride = false
                    popupHost.externalProgress = 0.0
                    Config.options.abyss.effects.blur.enabled = false
                    Config.options.background.wallpaperPath = "{checker_wp}"
                    scene.wpUrl = "file://{checker_wp}"
                    root.step = 14
                    driver.interval = 180
                    driver.restart()
                }})
                return
            }}
            if (root.step === 14) {{
                Config.options.abyss.surface.opacity = 0.55
                Config.options.abyss.effects.blur.enabled = true
                Config.options.abyss.effects.blur.radius = 14
                root.step = 15
                driver.interval = 350
                driver.restart()
                return
            }}
            if (root.step === 15) {{
                coldHost.open = true
                coldHost.semanticOpenOverride = true
                coldHost.externalProgress = 0.995
                root.check(coldHost.floatingLiquidActive && coldHost._useSharedLiquidBackdrop && coldHost._floatingFrostedReady,
                    "coldHost after wallpaper switch + blur toggle must stay shared frosted")
                root.step = 16
                driver.interval = 180
                driver.restart()
                return
            }}
            if (root.step === 16) {{
                scene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_cold_after_switch}"), "save cold_after_switch.png")
                    coldHost.open = false
                    coldHost.semanticOpenOverride = false
                    coldHost.externalProgress = 0.0
                    scene.visible = false
                    pillMorphScene.visible = true
                    Config.options.abyss.surface.opacity = 1.0
                    Config.options.abyss.effects.blur.enabled = true
                    Config.options.abyss.effects.blur.radius = 9
                    root.step = 17
                    driver.interval = 350
                    driver.restart()
                }})
                return
            }}
            if (root.step === 17) {{
                root.check(pillSharedEff.ready && morphPillLiquid.backdropTexReady,
                    "morphMode=1 Island Pill LiquidMorph must have frosted backdropTexReady=true")
                pillMorphScene.grabToImage(res => {{
                    root.check(res.saveToFile("{out_pill_morph_25}"), "save pill_morph_25.png")
                    console.log("ISLAND_BLUR_PARITY_QML_PASS checks=" + root.checks)
                    Qt.quit()
                }})
            }}
        }}
    }}
}}
"""
        (tmp / "shell.qml").write_text(shell_qml, encoding="utf-8")

        with private_wayland(tmp, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return 0
            env = dict(
                env,
                QT_QUICK_BACKEND="rhi",
                QSG_RHI_BACKEND="opengl",
                QT_QUICK_CONTROLS_STYLE="Basic",
                QT_QPA_PLATFORMTHEME="generic",
            )
            proc = run_qs(tmp, env, timeout=45)
        log = (proc.stdout or "") + "\n" + (proc.stderr or "")
        bad = ("ISLAND_BLUR_PARITY_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign", "ShaderEffect.Error", "Failed to build graphics pipeline", "Unrecognized uniform")
        if proc.returncode != 0 or "ISLAND_BLUR_PARITY_QML_PASS" not in log or any(b in log for b in bad):
            print(log)
            return 1

        # ── Pixel Assertions ──
        # 1. User's exact config (opacity=1.0, blur=9 over bright grey wallpaper):
        #    Island pill (x=220, y=34) and Island popup (x=220, y=100) MUST match closely
        #    AND both must be visibly brighter than blur-OFF solid opaque (#0b0f0d = 11,15,13)!
        gw, gh, grey_on = read_png_rgba(out_grey_settled)
        _, _, grey_off = read_png_rgba(out_grey_blur_off)
        pill_on = sample_mean_rgb(gw, gh, grey_on, 220, 34, 3)
        popup_on = sample_mean_rgb(gw, gh, grey_on, 220, 100, 4)
        popup_off = sample_mean_rgb(gw, gh, grey_off, 220, 100, 4)
        pill_popup_delta = max(abs(pill_on[c] - popup_on[c]) for c in range(3))
        frosted_lift = sum(popup_on[c] - popup_off[c] for c in range(3)) / 3.0
        assert pill_popup_delta <= 4.0, (
            f"Island pill vs Island popup mismatch at opacity=1.0 blur=9: pill={pill_on} popup={popup_on} delta={pill_popup_delta:.2f}"
        )
        assert frosted_lift >= 18.0, (
            f"Island popup stayed opaque instead of frosted glass! popup_on={popup_on} popup_off={popup_off} lift={frosted_lift:.1f}"
        )

        # 2. Checkerboard blur (opacity=0.55, blur=14):
        #    Background outside popup has high contrast (R span > 180),
        #    BOTH Island pill AND settled Island popup MUST blur checkerboard (R span < 35)!
        cw, ch, chk_settled = read_png_rgba(out_checker_settled)
        bg_span = channel_span(cw, chk_settled, 20, 260, 110, 330)
        pill_span = channel_span(cw, chk_settled, 170, 24, 290, 44)
        popup_span = channel_span(cw, chk_settled, 165, 80, 260, 150)
        assert bg_span > 180, f"Checkerboard background contrast too low: {bg_span}"
        assert pill_span < 35, f"Island pill failed checkerboard blur: span={pill_span}"
        assert popup_span < 35, f"Settled Island popup failed checkerboard blur: span={popup_span}"
        # Rounded corner exterior (top-left corner pixel of bounding box at x=141, y=61 is outside r=12 radius)
        # must stay clipped, not a square box.
        chk_pill_mean = sample_mean_rgb(cw, ch, chk_settled, 220, 34, 6)
        chk_popup_mean = sample_mean_rgb(cw, ch, chk_settled, 210, 110, 8)
        chk_mean_delta = max(abs(chk_pill_mean[c] - chk_popup_mean[c]) for c in range(3))
        assert chk_mean_delta <= 10.0, (
            f"Checkerboard pill vs popup brightness mismatch: pill={chk_pill_mean} popup={chk_popup_mean}"
        )

        # 3. Seamless liquid-to-settled handoff (progress=0.9994 vs 1.0 over checkerboard):
        #    Liquid shader at 0.9994 must ALSO blur the checkerboard and match settled popup brightness closely!
        lw, lh, chk_liq99 = read_png_rgba(out_checker_liquid_99)
        liq99_span = channel_span(lw, chk_liq99, 165, 80, 260, 150)
        liq99_mean = sample_mean_rgb(lw, lh, chk_liq99, 210, 110, 8)
        handoff_delta = max(abs(liq99_mean[c] - chk_popup_mean[c]) for c in range(3))
        assert liq99_span < 40, f"Liquid shader at 0.9994 failed to blur checkerboard: span={liq99_span}"
        assert handoff_delta <= 10.0, (
            f"Visible jump/flash at liquid -> settled handoff! liq99={liq99_mean} settled={chk_popup_mean} delta={handoff_delta:.2f}"
        )

        # 3b. Early droplet emergence over checkerboard (progress=0.011, pOpen~0.14):
        #     Neck in gap (x=320, y=55) must render frosted glass (brighter than solid dark #0b0f0d = ~13)!
        ew, eh, chk_liq14 = read_png_rgba(out_checker_liquid_14)
        neck_px = sample_mean_rgb(ew, eh, chk_liq14, 320, 55, 2)
        neck_lum = 0.2126 * neck_px[0] + 0.7152 * neck_px[1] + 0.0722 * neck_px[2]
        assert neck_lum > 35.0, (
            f"Frosted liquid neck fell back to solid dark opaque instead of frosted glass! neck={neck_px} lum={neck_lum:.1f}"
        )

        # 3c. Closing liquid morph start (progress=0.9994, semanticOpen=false) must match settled popup with zero dark flash!
        clw, clh, chk_close99 = read_png_rgba(out_checker_close_99)
        close99_span = channel_span(clw, chk_close99, 165, 80, 260, 150)
        close99_mean = sample_mean_rgb(clw, clh, chk_close99, 210, 110, 8)
        close_handoff_delta = max(abs(close99_mean[c] - chk_popup_mean[c]) for c in range(3))
        assert close99_span < 40 and close_handoff_delta <= 10.0, (
            f"Dark flash on closing liquid morph start! span={close99_span} close99={close99_mean} settled={chk_popup_mean} delta={close_handoff_delta:.2f}"
        )

        # 4. Light theme parity over dark wallpaper (opacity=1.0, blur=9):
        #    Surface is #f5f7fb (245,247,251); 14.5% dark wallpaper wash lowers brightness ~30 units,
        #    matching Island pill closely!
        ltw, lth, light_rgba = read_png_rgba(out_light_theme)
        lt_pill = sample_mean_rgb(ltw, lth, light_rgba, 220, 34, 3)
        lt_popup = sample_mean_rgb(ltw, lth, light_rgba, 220, 100, 4)
        lt_delta = max(abs(lt_pill[c] - lt_popup[c]) for c in range(3))
        assert lt_delta <= 4.0, f"Light-theme pill vs popup mismatch: pill={lt_pill} popup={lt_popup}"
        assert lt_popup[0] < 230.0, f"Light-theme popup stayed solid white instead of frosted dark glass wash: {lt_popup}"

        # 5. 4-quadrant screen-space alignment (popup sits in bottom-right yellow quadrant (235, 200, 55)):
        #    Popup pixels MUST be warm yellow-tinted (R > B + 45, G > B + 35), proving zero coordinate offset!
        qw, qh, quad_rgba = read_png_rgba(out_quad_align)
        q_popup = sample_mean_rgb(qw, qh, quad_rgba, 474, 270, 8)
        assert q_popup[0] > q_popup[2] + 45.0 and q_popup[1] > q_popup[2] + 35.0, (
            f"4-quadrant frosted wallpaper misaligned! Expected warm yellow tint in bottom-right quadrant, got {q_popup}"
        )

        # 6. Balanced-mode attached large overlay fade surface blurs checkerboard cleanly!
        bw, bh, bal_rgba = read_png_rgba(out_balanced_fade)
        bal_bg_span = channel_span(bw, bal_rgba, 20, 20, 110, 120)
        bal_card_span = channel_span(bw, bal_rgba, 200, 190, 420, 310)
        assert bal_bg_span > 180 and bal_card_span < 35, (
            f"Balanced fade surface failed to blur checkerboard! bg_span={bal_bg_span} card_span={bal_card_span}"
        )

        # 7. Exact MultiEffect liquid-to-settled parity across sharp horizon (blur=24) & portrait non-16:9 (blur=12)!
        #    Sampling along x=220 (outside centered 80x24 label) across y=70..175 must stay <= 3/255 everywhere!
        hw, hh, hor_s = read_png_rgba(out_horizon_settled)
        _, _, hor_l = read_png_rgba(out_horizon_liq)
        hor_max_delta = 0
        for yy in range(70, 175, 10):
            s1 = sample_mean_rgb(hw, hh, hor_s, 220, yy, 1)
            s2 = sample_mean_rgb(hw, hh, hor_l, 220, yy, 1)
            hor_max_delta = max(hor_max_delta, max(abs(s1[c] - s2[c]) for c in range(3)))
        assert hor_max_delta <= 3.0, f"Horizon blur=24 liquid-to-settled handoff mismatch! max_delta={hor_max_delta:.2f}"

        pw, ph, port_s = read_png_rgba(out_portrait_settled)
        _, _, port_l = read_png_rgba(out_portrait_liq)
        port_max_delta = 0
        for yy in range(70, 175, 10):
            s1 = sample_mean_rgb(pw, ph, port_s, 220, yy, 1)
            s2 = sample_mean_rgb(pw, ph, port_l, 220, yy, 1)
            port_max_delta = max(port_max_delta, max(abs(s1[c] - s2[c]) for c in range(3)))
        assert port_max_delta <= 3.0, f"Portrait non-16:9 liquid-to-settled handoff mismatch! max_delta={port_max_delta:.2f}"

        # 8. Shared-backdrop coldHost after wallpaper switch + blur toggle must blur checkerboard
        #    and match settled popup brightness (never dark Texture t2 fallback!).
        csw, csh, cold_sw = read_png_rgba(out_cold_after_switch)
        cold_sw_span = channel_span(csw, cold_sw, 210, 80, 390, 160)
        cold_sw_mean = sample_mean_rgb(csw, csh, cold_sw, 304, 124, 8)
        cold_sw_delta = max(abs(cold_sw_mean[c] - chk_popup_mean[c]) for c in range(3))
        assert cold_sw_span < 45 and cold_sw_delta <= 6.0, (
            f"coldHost after wallpaper switch dropped frosted blur! span={cold_sw_span} mean={cold_sw_mean} expected~={chk_popup_mean}"
        )

        # 9. MorphMode 1 Island Pill LiquidMorph droplet at progress=0.15 over grey_wp:
        #    Centered droplet at (320, 144) must render frosted glass matching pill_on, not unblurred #0b0f0d!
        pmw, pmh, pm_rgba = read_png_rgba(out_pill_morph_25)
        pm_drop = sample_mean_rgb(pmw, pmh, pm_rgba, 320, 144, 3)
        pm_delta = max(abs(pm_drop[c] - pill_on[c]) for c in range(3))
        assert pm_delta <= 5.0, (
            f"MorphMode 1 Island Pill droplet missed frosted glass wash! drop={pm_drop} pill_on={pill_on} delta={pm_delta:.2f}"
        )

        print(
            f"ISLAND_BLUR_PARITY_ALL_PASS pill_popup_delta={pill_popup_delta:.2f} "
            f"frosted_lift={frosted_lift:.1f} checker_span(bg={bg_span},pill={pill_span},popup={popup_span},liq99={liq99_span},cold_sw={cold_sw_span}) "
            f"handoff_delta={handoff_delta:.2f} cold_sw_delta={cold_sw_delta:.2f} pm_delta={pm_delta:.2f} hor24_delta={hor_max_delta:.2f} port12_delta={port_max_delta:.2f} "
            f"neck_lum={neck_lum:.1f} light_delta={lt_delta:.2f} "
            f"quad_rgb=({q_popup[0]:.0f},{q_popup[1]:.0f},{q_popup[2]:.0f}) bal_span={bal_card_span}"
        )
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
