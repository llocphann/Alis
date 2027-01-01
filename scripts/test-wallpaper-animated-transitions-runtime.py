#!/usr/bin/env python3
"""Silent Wayland GPU & Python runtime test for Static <-> Video (Clip) <-> GIF wallpaper transitions.

Verifies:
  1. `wallfx_helper.py` supports `.mp4` and `.gif` Favourites (including frame-0 extraction,
     dark fade-in fallback via `thumbnail=n=30`, `_collect_favourite_paths`, and full v5
     `perfil` bake + `resolve_for_wallpaper`).
  2. Real Wayland GPU pixel-readback on `WallpaperCrossfader` (`enableAnimatedMedia: true`) +
     `VideoCrossfader` (`externalTransitionOwned: true`) + `AnimatedImage` across ALL transition pairs:
       - Static -> Video (`alisMelt` Liquid)
       - Video -> Video (`alisMelt` Liquid)
       - Video -> Static (`alisMelt` Liquid) + zero decoder leak afterwards
       - Static -> GIF (`alisMelt` Liquid)
       - GIF -> GIF (`alisMelt` Liquid) + secondary loader cleanup afterwards
       - GIF -> Static (`alisMelt` Liquid)
       - Static -> Favourite Video (`wallfx` Outline) including Act-1 frame-0 hold & Act-2 resume
       - Crossfade fallback (`crossfade` / Power Saver style)
"""
from __future__ import annotations

import hashlib
import importlib.util
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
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


def _write_solid_gif(path: Path, width: int, height: int, hex_color: str, frames: int = 4) -> None:
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            f"color=c={hex_color}:s={width}x{height}:d=0.4:r=10",
            "-frames:v",
            str(frames),
            str(path),
        ],
        check=True,
    )


def _write_solid_mp4(path: Path, width: int, height: int, hex_color: str, duration_s: float = 2.5) -> None:
    subprocess.run(
        [
            "ffmpeg",
            "-y",
            "-v",
            "error",
            "-f",
            "lavfi",
            "-i",
            f"color=c={hex_color}:s={width}x{height}:d={duration_s}:r=24",
            "-c:v",
            "libx264",
            "-pix_fmt",
            "yuv420p",
            "-movflags",
            "+faststart",
            str(path),
        ],
        check=True,
    )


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
            sd = max(-1.0, min(1.0, (x - cx) / 16.0))
            b_val = int((sd * 0.5 + 0.5) * 255)
            g_field = 10 if x < cx else 245
            field_raw[p] = g_field
            field_raw[p + 1] = g_field
            field_raw[p + 2] = b_val
            line_raw[p] = 40 if abs(x - cx) <= 24 else 0
            line_raw[p + 1] = 245
            line_raw[p + 2] = 0
            p += 3
    _write_rgb_png(perfil_dir / f"{key}-campo.png", w, h, field_raw)
    _write_rgb_png(perfil_dir / f"{key}-linea.png", w, h, line_raw)
    (perfil_dir / f"{key}.json").write_text(json.dumps({"ok": True, "v": 5, "img": str(img_path)}), encoding="utf-8")


def _sample_rgb(png_path: Path, x: int, y: int) -> tuple[int, int, int]:
    im = QImage(str(png_path))
    assert not im.isNull(), f"Failed to load captured image: {png_path}"
    return im.pixelColor(x, y).getRgb()[:3]


def _color_metrics(png_path: Path) -> dict[str, float]:
    im = QImage(str(png_path)).convertToFormat(QImage.Format.Format_RGB888)
    assert not im.isNull(), f"Null image {png_path}"
    w, h = im.width(), im.height()
    r_sum = g_sum = b_sum = luma_sum = 0.0
    non_black = 0
    samples = 0
    red_px = cyan_px = green_px = magenta_px = yellow_px = blue_px = 0
    for y in range(12, h - 12, 4):
        for x in range(12, w - 12, 4):
            r, g, b = im.pixelColor(x, y).getRgb()[:3]
            samples += 1
            r_sum += r
            g_sum += g
            b_sum += b
            luma = 0.299 * r + 0.587 * g + 0.114 * b
            luma_sum += luma
            if luma >= 20:
                non_black += 1
            if r > 150 and g < 95 and b < 95:
                red_px += 1
            elif r < 95 and g > 140 and b > 150:
                cyan_px += 1
            elif r < 100 and g > 145 and b < 120:
                green_px += 1
            elif r > 140 and g < 95 and b > 140:
                magenta_px += 1
            elif r > 150 and g > 140 and b < 95:
                yellow_px += 1
            elif r < 100 and g < 140 and b > 160:
                blue_px += 1
    denom = max(1, samples)
    return {
        "r": r_sum / denom,
        "g": g_sum / denom,
        "b": b_sum / denom,
        "luma": luma_sum / denom,
        "non_black": non_black / denom,
        "red": red_px / denom,
        "cyan": cyan_px / denom,
        "green": green_px / denom,
        "magenta": magenta_px / denom,
        "yellow": yellow_px / denom,
        "blue": blue_px / denom,
    }


def _run_helper_unit_checks(tmp: Path, gif_path: Path, mp4_path: Path, png_path: Path) -> None:
    cache_dir = tmp / "unit_wallfx_cache"
    spec = importlib.util.spec_from_file_location("wallfx_helper_test", ROOT / "scripts" / "wallfx" / "wallfx_helper.py")
    assert spec and spec.loader
    helper = importlib.util.module_from_spec(spec)
    prev_wallfx_env = os.environ.get("ALIS_WALLFX_CACHE_DIR")
    os.environ["ALIS_WALLFX_CACHE_DIR"] = str(cache_dir)
    try:
        spec.loader.exec_module(helper)

        fade_mp4 = tmp / "fadein_unit.mp4"
        subprocess.run(
            [
                "ffmpeg",
                "-y",
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "color=c=black:s=160x90:d=0.4:r=25",
                "-f",
                "lavfi",
                "-i",
                "color=c=#1ed2e1:s=160x90:d=1.2:r=25",
                "-filter_complex",
                "[0:v][1:v]concat=n=2:v=1:a=0[v]",
                "-map",
                "[v]",
                "-c:v",
                "libx264",
                "-pix_fmt",
                "yuv420p",
                str(fade_mp4),
            ],
            check=True,
        )

        # Pure Python favourite collection + resolve eligibility check (zero PIL required)
        fav_file = tmp / "unit_favs.json"
        fav_file.write_text(json.dumps({str(png_path): True, str(gif_path): True, str(mp4_path): True}), encoding="utf-8")
        cands, _, unresolved = helper._collect_favourite_paths(fav_file=str(fav_file))
        assert not unresolved
        cand_set = {os.path.realpath(c) for c in cands}
        assert os.path.realpath(png_path) in cand_set
        assert os.path.realpath(gif_path) in cand_set
        assert os.path.realpath(mp4_path) in cand_set

        res_nonfav = helper.resolve_for_wallpaper(str(fade_mp4), fav_override=False, fav_file=str(fav_file))
        assert res_nonfav["eligible"] is False and res_nonfav["reason"] == "not_favourite"
        res_gif = helper.resolve_for_wallpaper(str(gif_path), fav_file=str(fav_file))
        res_mp4 = helper.resolve_for_wallpaper(str(mp4_path), fav_file=str(fav_file))
        assert res_gif["eligible"] is True and res_mp4["eligible"] is True

        # Full PIL/OpenCV frame extraction + dark fade-in fallback + perfil bake inside wallfx-venv
        venv_py = Path(helper.VENV_PY)
        if venv_py.is_file():
            probe_script = f"""
import importlib.util, json, os, subprocess
from pathlib import Path
from PIL import Image, ImageDraw, ImageStat

os.environ["ALIS_WALLFX_CACHE_DIR"] = {json.dumps(str(cache_dir))}
spec = importlib.util.spec_from_file_location("wallfx_helper_test", {json.dumps(str(ROOT / "scripts" / "wallfx" / "wallfx_helper.py"))})
helper = importlib.util.module_from_spec(spec)
spec.loader.exec_module(helper)

hero_png = Path({json.dumps(str(tmp / "hero_unit.png"))})
hero_gif = Path({json.dumps(str(tmp / "hero_unit.gif"))})
hero_mp4 = Path({json.dumps(str(tmp / "hero_unit.mp4"))})
mock_mask = Path({json.dumps(str(tmp / "hero_mask.png"))})

img = Image.new("RGB", (640, 360), (24, 28, 38))
ImageDraw.Draw(img).ellipse((220, 60, 420, 320), fill=(230, 140, 90))
img.save(hero_png)
img2 = img.copy()
ImageDraw.Draw(img2).ellipse((222, 62, 418, 318), fill=(232, 142, 92))
img.save(hero_gif, format="GIF", save_all=True, append_images=[img2], duration=100, loop=0)

mask = Image.new("L", (640, 360), 0)
ImageDraw.Draw(mask).ellipse((220, 60, 420, 320), fill=255)
mask.save(mock_mask)

subprocess.run(
    [
        "ffmpeg", "-y", "-v", "error", "-loop", "1", "-i", str(hero_png),
        "-t", "0.6", "-r", "12", "-c:v", "libx264", "-pix_fmt", "yuv420p", str(hero_mp4),
    ],
    check=True,
)

ext_png = helper._open_wallpaper_rgb_frame(str(hero_png))
ext_gif = helper._open_wallpaper_rgb_frame(str(hero_gif))
ext_mp4 = helper._open_wallpaper_rgb_frame(str(hero_mp4))
ext_fade = helper._open_wallpaper_rgb_frame({json.dumps(str(fade_mp4))})
assert ImageStat.Stat(ext_png.convert("L")).mean[0] > 40.0
assert ImageStat.Stat(ext_gif.convert("L")).mean[0] > 40.0
assert ImageStat.Stat(ext_mp4.convert("L")).mean[0] > 40.0
assert ImageStat.Stat(ext_fade.convert("L")).mean[0] > 40.0, "Fade-from-black MP4 did not recover bright frame"

fav_file = {json.dumps(str(tmp / "unit_favs.json"))}
db = json.loads(Path(fav_file).read_text())
db[str(hero_gif)] = True
db[str(hero_mp4)] = True
Path(fav_file).write_text(json.dumps(db))

os.environ["ALIS_WALLFX_MOCK_MASK"] = str(mock_mask)
os.environ["ALIS_WALLFX_FORCE_REMASK"] = "1"
for media in (str(hero_gif), str(hero_mp4)):
    baked = helper._bake_perfil_pure_or_cv2(media, force=True)
    assert baked is not None, f"Failed perfil bake for animated media {{media}}"
    resolved = helper.resolve_for_wallpaper(media, fav_file=fav_file)
    assert resolved["eligible"] is True and resolved["mode"] == "perfil" and resolved["modeId"] == 1
"""
            subprocess.run([str(venv_py), "-c", probe_script], check=True)
    finally:
        if prev_wallfx_env is None:
            os.environ.pop("ALIS_WALLFX_CACHE_DIR", None)
        else:
            os.environ["ALIS_WALLFX_CACHE_DIR"] = prev_wallfx_env


def _build_shell_qml(
    wp_red: Path,
    wp_magenta: Path,
    vid_cyan: Path,
    vid_green: Path,
    gif_yellow: Path,
    gif_blue: Path,
    tmp: Path,
) -> str:
    return f"""import QtQuick
import QtTest
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.services

Window {{
    id: win
    visible: true
    width: 320
    height: 180
    color: "#05070a"

    property string currentWallpaper: {json.dumps(str(wp_red))}
    property bool enableAnimation: true
    property int checks: 0
    property int captures: 0

    Item {{
        id: mediaStage
        anchors.fill: parent

        property string _gifHandoffSource: ""
        function _cleanPath(p) {{
            const s = String(p ?? "")
            return s.startsWith("file://") ? s.slice(7) : s
        }}
        function _fileUrl(p) {{
            const s = String(p ?? "")
            if (!s) return ""
            return s.startsWith("file://") ? s : (s.startsWith("/") ? ("file://" + s) : s)
        }}

        readonly property bool isVideo: WallpaperListener.isVideoPath(win.currentWallpaper)
        readonly property bool isGif: WallpaperListener.isGifPath(win.currentWallpaper)

        Timer {{
            id: gifHandoffTimer
            interval: 1500
            repeat: false
            onTriggered: mediaStage._gifHandoffSource = ""
        }}

        WallpaperCrossfader {{
            id: wallpaper
            anchors.fill: parent
            z: 10
            enableAnimatedMedia: true
            source: win.currentWallpaper
            enableTransitions: true
            transitionType: "alisMelt"
            transitionBaseDuration: 900
            sourceSize: Qt.size(320, 180)
            resolveExternalMediaItem: function(path) {{
                const clean = mediaStage._cleanPath(path)
                if (!clean) return null
                if (WallpaperListener.isVideoPath(clean))
                    return videoWallpaper.outputForSource(clean)
                if (WallpaperListener.isGifPath(clean)) {{
                    const sec = gifSecondaryLoader.item
                    if (sec && mediaStage._cleanPath(sec.source) === clean)
                        return sec
                    if (mediaStage._cleanPath(gifWallpaper.source) === clean)
                        return gifWallpaper
                }}
                return null
            }}
            isExternalMediaReady: function(path) {{
                const clean = mediaStage._cleanPath(path)
                if (!clean) return false
                if (WallpaperListener.isVideoPath(clean))
                    return videoWallpaper.isSourceReady(clean)
                if (WallpaperListener.isGifPath(clean)) {{
                    const sec = gifSecondaryLoader.item
                    if (sec && mediaStage._cleanPath(sec.source) === clean)
                        return sec.status === AnimatedImage.Ready
                    if (mediaStage._cleanPath(gifWallpaper.source) === clean)
                        return gifWallpaper.status === AnimatedImage.Ready
                }}
                return false
            }}
            externalMediaSizeFor: function(path) {{
                const clean = mediaStage._cleanPath(path)
                if (!clean) return Qt.size(0, 0)
                if (WallpaperListener.isVideoPath(clean))
                    return videoWallpaper.videoSizeForSource(clean)
                if (WallpaperListener.isGifPath(clean)) {{
                    const sec = gifSecondaryLoader.item
                    if (sec && mediaStage._cleanPath(sec.source) === clean)
                        return Qt.size(sec.implicitWidth, sec.implicitHeight)
                    if (mediaStage._cleanPath(gifWallpaper.source) === clean)
                        return Qt.size(gifWallpaper.implicitWidth, gifWallpaper.implicitHeight)
                }}
                return Qt.size(0, 0)
            }}
            onExternalMediaCommitted: (committedSource) => {{
                const cleanDisp = mediaStage._cleanPath(committedSource)
                if (WallpaperListener.isVideoPath(cleanDisp))
                    videoWallpaper.commitExternalTransition(committedSource)
                if (WallpaperListener.isGifPath(cleanDisp)) {{
                    if (mediaStage._cleanPath(gifWallpaper.source) !== cleanDisp) {{
                        mediaStage._gifHandoffSource = committedSource
                        gifHandoffTimer.restart()
                    }} else {{
                        mediaStage._gifHandoffSource = ""
                        gifHandoffTimer.stop()
                    }}
                }} else {{
                    mediaStage._gifHandoffSource = ""
                    gifHandoffTimer.stop()
                }}
            }}
        }}

        AnimatedImage {{
            id: gifWallpaper
            anchors.fill: parent
            z: 1
            visible: opacity > 0 && (mediaStage.isGif || wallpaper.retainedGifSource !== "")
            opacity: (status === AnimatedImage.Ready && (mediaStage.isGif || wallpaper.retainedGifSource !== "")) ? 1 : 0
            cache: false
            playing: visible && win.enableAnimation && !(wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
            asynchronous: true
            source: (wallpaper.secondaryGifSource !== "" && wallpaper.retainedGifSource !== "")
                ? mediaStage._fileUrl(wallpaper.retainedGifSource)
                : mediaStage.isGif
                    ? mediaStage._fileUrl(win.currentWallpaper)
                    : mediaStage._fileUrl(wallpaper.retainedGifSource)
            fillMode: Image.PreserveAspectCrop
            onStatusChanged: {{
                if (status === AnimatedImage.Ready) {{
                    wallpaper.notifyExternalMediaReady(String(source))
                    if (mediaStage._gifHandoffSource !== ""
                            && mediaStage._cleanPath(source) === mediaStage._cleanPath(mediaStage._gifHandoffSource)) {{
                        mediaStage._gifHandoffSource = ""
                        gifHandoffTimer.stop()
                    }}
                }} else if (status === AnimatedImage.Error) {{
                    wallpaper.notifyExternalMediaError(String(source))
                }}
            }}
            onPlayingChanged: {{
                if (!playing && wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                    currentFrame = 0
            }}
        }}

        Loader {{
            id: gifSecondaryLoader
            anchors.fill: parent
            z: 0
            active: wallpaper.secondaryGifSource !== "" || mediaStage._gifHandoffSource !== ""
            asynchronous: false
            sourceComponent: AnimatedImage {{
                anchors.fill: parent
                visible: opacity > 0
                opacity: status === AnimatedImage.Ready ? 1 : 0
                cache: false
                asynchronous: true
                playing: visible && win.enableAnimation && !(wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                source: mediaStage._fileUrl(wallpaper.secondaryGifSource !== "" ? wallpaper.secondaryGifSource : mediaStage._gifHandoffSource)
                fillMode: Image.PreserveAspectCrop
                onStatusChanged: {{
                    if (status === AnimatedImage.Ready)
                        wallpaper.notifyExternalMediaReady(String(source))
                    else if (status === AnimatedImage.Error)
                        wallpaper.notifyExternalMediaError(String(source))
                }}
                onPlayingChanged: {{
                    if (!playing && wallpaper.holdIncomingVideoFrameZero && wallpaper.isIncomingSource(source))
                        currentFrame = 0
                }}
            }}
        }}

        VideoCrossfader {{
            id: videoWallpaper
            anchors.fill: parent
            externalTransitionOwned: true
            holdIncomingFrameZero: wallpaper.holdIncomingVideoFrameZero
            visible: opacity > 0 && (mediaStage.isVideo || wallpaper.retainedVideoSource !== "")
            opacity: (mediaStage.isVideo || wallpaper.retainedVideoSource !== "") ? 1 : 0
            source: mediaStage.isVideo ? win.currentWallpaper : wallpaper.retainedVideoSource
            shouldPlay: win.enableAnimation && visible
            enableTransitions: true
            transitionBaseDuration: 900
            onSlotFrameReady: (norm, _slot, _sz) => wallpaper.notifyExternalMediaReady(norm)
            onSlotMediaError: (norm) => wallpaper.notifyExternalMediaError(norm)
        }}
    }}

    TestCase {{
        id: test
        when: false
        optional: true

        function check(cond, msg) {{
            win.checks++
            if (!cond) {{
                throw new Error(msg
                    + " | cf=" + JSON.stringify(wallpaper.renderState())
                    + " | videoSrc=" + String(videoWallpaper.source)
                    + " | decoder=" + String(videoWallpaper._decoderActive)
                    + " | gifSrc=" + String(gifWallpaper.source))
            }}
        }}

        function shaderNode() {{
            return wallpaper.children.find(c => c.samplerFromIndex !== undefined)
        }}

        function grab(label) {{
            const prev = win.captures
            check(mediaStage.grabToImage(res => {{
                check(res && res.saveToFile({json.dumps(str(tmp))} + "/" + label + ".png"), "save failed " + label)
                win.captures++
            }}), "grabToImage rejected " + label)
            tryVerify(() => win.captures > prev, 5000)
            check(win.captures > prev, "grabToImage timeout " + label)
        }}

        function waitSettled(suffix) {{
            tryVerify(() => !wallpaper.transitionBusy && wallpaper.ready
                && String(wallpaper.renderState().displayedSource).endsWith(suffix), 8000)
            check(!wallpaper.transitionBusy && String(wallpaper.renderState().displayedSource).endsWith(suffix),
                  "did not settle on " + suffix)
        }}

        function runChecks() {{
            try {{
                Quickshell.watchFiles = false
                tryCompare(Config, "ready", true, 5000)
                Config.blockWrites = true

                const db = Object.assign({{}}, Wallpapers.favouritesDb)
                db[{json.dumps(str(vid_cyan))}] = true
                Wallpapers.favouritesDb = db

                waitSettled("/red.png")
                check(!wallpaper.showingExternalMedia, "initial static should not mark external media")
                check(!videoWallpaper._decoderActive, "initial static must not hold video decoder")

                const sh = shaderNode()
                check(sh !== undefined, "missing ShaderEffect node")

                // 1. Static -> Video (Liquid alisMelt)
                win.currentWallpaper = {json.dumps(str(vid_cyan))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "s2v expected alisMelt")
                grab("s2v_mid")
                waitSettled("/cyan.mp4")
                check(wallpaper.showingExternalMedia, "s2v settle must hand off to external media")
                check(videoWallpaper._decoderActive && videoWallpaper.hasFrame, "s2v settle must keep video active")
                wait(80)
                grab("s2v_end")

                // 2. Video -> Video (Liquid alisMelt)
                win.currentWallpaper = {json.dumps(str(vid_green))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "v2v expected alisMelt")
                grab("v2v_mid")
                waitSettled("/green.mp4")
                check(wallpaper.showingExternalMedia, "v2v settle must hand off to external media")
                wait(80)
                grab("v2v_end")

                // 3. Video -> Static (Liquid alisMelt)
                win.currentWallpaper = {json.dumps(str(wp_magenta))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "v2s expected alisMelt")
                grab("v2s_mid")
                waitSettled("/magenta.png")
                check(!wallpaper.showingExternalMedia, "v2s settle should exit external media")
                tryVerify(() => !videoWallpaper._decoderActive, 2000)
                check(!videoWallpaper._decoderActive && String(videoWallpaper.source) === "", "v2s leaked video decoder")
                wait(60)
                grab("v2s_end")

                // 4. Static -> GIF (Liquid alisMelt)
                win.currentWallpaper = {json.dumps(str(gif_yellow))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "s2g expected alisMelt")
                grab("s2g_mid")
                waitSettled("/yellow.gif")
                check(wallpaper.showingExternalMedia, "s2g settle must show external GIF")
                wait(60)
                grab("s2g_end")

                // 5. GIF -> GIF (Liquid alisMelt + secondary loader cleanup)
                win.currentWallpaper = {json.dumps(str(gif_blue))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "g2g expected alisMelt")
                grab("g2g_mid")
                waitSettled("/blue.gif")
                tryVerify(() => !gifSecondaryLoader.active, 2000)
                check(!gifSecondaryLoader.active, "secondary GIF loader stayed active after handoff")
                wait(60)
                grab("g2g_end")

                // 6. GIF -> Video (Liquid alisMelt)
                win.currentWallpaper = {json.dumps(str(vid_green))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "g2v expected alisMelt")
                grab("g2v_mid")
                waitSettled("/green.mp4")
                check(wallpaper.showingExternalMedia && String(gifWallpaper.source) === "", "g2v did not clear gifWallpaper")
                wait(60)
                grab("g2v_end")

                // 7. Video -> GIF (Liquid alisMelt + zero video decoder leak)
                win.currentWallpaper = {json.dumps(str(gif_yellow))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "v2g expected alisMelt")
                grab("v2g_mid")
                waitSettled("/yellow.gif")
                check(wallpaper.showingExternalMedia, "v2g settle must show external GIF")
                tryVerify(() => !videoWallpaper._decoderActive, 2000)
                check(!videoWallpaper._decoderActive, "v2g leaked video decoder")
                wait(60)
                grab("v2g_end")

                // 8. GIF -> Static (Liquid alisMelt)
                win.currentWallpaper = {json.dumps(str(wp_red))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.35, 8000)
                check(wallpaper.renderState().shader === "alisMelt", "g2s expected alisMelt")
                grab("g2s_mid")
                waitSettled("/red.png")
                check(!wallpaper.showingExternalMedia && String(gifWallpaper.source) === "", "g2s did not clear gifWallpaper")
                wait(60)
                grab("g2s_end")

                // 7. Static -> Favourite Video with Outline (wallfx)
                wallpaper.transitionType = "wallfx"
                wallpaper.transitionBaseDuration = 1400
                win.currentWallpaper = {json.dumps(str(vid_cyan))}
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.08, 8000)
                check(wallpaper.renderState().shader === "wallfx", "wallfx expected for favourite video")
                check(wallpaper._wallfxMode > 0.5, "wallfx expected perfil mode=1")
                check(wallpaper.holdIncomingVideoFrameZero, "Act 1 must hold incoming video frame 0")
                grab("wallfx_act1")
                tryVerify(() => wallpaper._shaderRenderActive && sh.progress >= 0.45, 8000)
                check(!wallpaper.holdIncomingVideoFrameZero, "Act 2 must release incoming video frame 0 hold")
                grab("wallfx_act2")
                waitSettled("/cyan.mp4")
                wait(80)
                grab("wallfx_end")

                // 8. Crossfade transition (Power Saver style) Video -> Static
                wallpaper.transitionType = "crossfade"
                wallpaper.transitionBaseDuration = 280
                win.currentWallpaper = {json.dumps(str(wp_red))}
                waitSettled("/red.png")
                tryVerify(() => !videoWallpaper._decoderActive, 2000)

                const st = wallpaper.renderState()
                check(st.shaderFallbackCount === 0, "unexpected shader fallback: " + JSON.stringify(st))
                check(st.shaderSuccessCount >= 7, "expected >= 7 shader transitions succeeded")
                console.info("ANIMATED_WALLPAPER_GPU_PASS", win.checks, win.captures, JSON.stringify(st))
            }} catch (e) {{
                console.error("ANIMATED_WALLPAPER_GPU_FAIL", e.message, e.stack)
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
    with tempfile.TemporaryDirectory(prefix="alis-wp-anim-trans-") as tmp_str:
        tmp = Path(tmp_str)
        for item in ("modules", "services", "translations", "assets", "scripts", "GlobalStates.qml", "qmldir", "defaults"):
            src = ROOT / item
            if src.exists():
                (tmp / item).symlink_to(src)

        wp_red = tmp / "red.png"
        wp_magenta = tmp / "magenta.png"
        vid_cyan = tmp / "cyan.mp4"
        vid_green = tmp / "green.mp4"
        gif_yellow = tmp / "yellow.gif"
        gif_blue = tmp / "blue.gif"

        _write_solid_png(wp_red, 320, 180, (220, 40, 40))
        _write_solid_png(wp_magenta, 320, 180, (210, 45, 210))
        _write_solid_mp4(vid_cyan, 320, 180, "#1ed2e1")
        _write_solid_mp4(vid_green, 320, 180, "#2dd24b")
        _write_solid_gif(gif_yellow, 320, 180, "#ebd228")
        _write_solid_gif(gif_blue, 320, 180, "#2d5feb")

        _run_helper_unit_checks(tmp, gif_yellow, vid_cyan, wp_red)

        cache_dir = tmp / "cache"
        state_dir = tmp / "state"
        config_dir = tmp / "config" / "alis"
        config_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["background"]["transition"]["type"] = "alisMelt"
        cfg["background"]["transition"]["enable"] = True
        cfg["performance"]["reduceAnimations"] = False
        (config_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        _seed_perfil_maps(cache_dir, vid_cyan)
        fav_file = state_dir / "alis-framework" / "alis" / "wallpaper-selector" / "favourites.json"
        fav_file.parent.mkdir(parents=True, exist_ok=True)
        fav_file.write_text(json.dumps({str(vid_cyan): True}), encoding="utf-8")

        (tmp / "shell.qml").write_text(
            _build_shell_qml(wp_red, wp_magenta, vid_cyan, vid_green, gif_yellow, gif_blue, tmp),
            encoding="utf-8",
        )

        with private_wayland(tmp) as wl_env:
            if wl_env is None:
                print("SKIP: virtual Wayland unavailable")
                return 0

            run_env = dict(
                wl_env,
                XDG_CACHE_HOME=str(cache_dir),
                XDG_STATE_HOME=str(state_dir),
                ALIS_WALLFX_CACHE_DIR=str(cache_dir / "alis-framework" / "alis" / "wallfx"),
                QSG_RHI_BACKEND="opengl",
            )
            res = run_qs(tmp, run_env, timeout=45)
            if res.returncode != 0 or "ANIMATED_WALLPAPER_GPU_PASS" not in res.stdout:
                print(res.stdout)
                if res.stderr:
                    print(res.stderr)
                raise AssertionError(f"Animated wallpaper GPU test failed (exit={res.returncode})")

            # Pixel verification on every mid-transition and settled frame
            def check_mid(name: str, expected_keys: tuple[str, ...]) -> dict[str, float]:
                m = _color_metrics(tmp / f"{name}.png")
                assert m["non_black"] > 0.90, f"{name} rendered black pixels: {m}"
                # Ensure frame isn't blank/stuck on black or white and shows real color content
                present = sum(1 for k in expected_keys if m[k] > 0.03)
                assert present >= 1 and m["luma"] > 50.0, f"{name} missing expected colors {expected_keys}: {m}"
                return m

            def check_end(name: str, target_key: str) -> dict[str, float]:
                m = _color_metrics(tmp / f"{name}.png")
                assert m["non_black"] > 0.95 and m[target_key] > 0.85, f"{name} did not settle to {target_key}: {m}"
                return m

            m_s2v_mid = check_mid("s2v_mid", ("red", "cyan"))
            m_s2v_end = check_end("s2v_end", "cyan")
            m_v2v_mid = check_mid("v2v_mid", ("cyan", "green"))
            m_v2v_end = check_end("v2v_end", "green")
            m_v2s_mid = check_mid("v2s_mid", ("green", "magenta"))
            m_v2s_end = check_end("v2s_end", "magenta")
            m_s2g_mid = check_mid("s2g_mid", ("magenta", "yellow"))
            m_s2g_end = check_end("s2g_end", "yellow")
            m_g2g_mid = check_mid("g2g_mid", ("yellow", "blue"))
            m_g2g_end = check_end("g2g_end", "blue")
            m_g2v_mid = check_mid("g2v_mid", ("blue", "green"))
            m_g2v_end = check_end("g2v_end", "green")
            m_v2g_mid = check_mid("v2g_mid", ("green", "yellow"))
            m_v2g_end = check_end("v2g_end", "yellow")
            m_g2s_mid = check_mid("g2s_mid", ("yellow", "red"))
            m_g2s_end = check_end("g2s_end", "red")

            # Outline (wallfx) pixel check on video
            m_wf1 = _color_metrics(tmp / "wallfx_act1.png")
            assert m_wf1["non_black"] > 0.90, f"wallfx Act 1 rendered black: {m_wf1}"
            wf_left = _sample_rgb(tmp / "wallfx_act2.png", 40, 90)
            wf_seam = _sample_rgb(tmp / "wallfx_act2.png", 160, 90)
            wf_right = _sample_rgb(tmp / "wallfx_act2.png", 280, 90)
            assert wf_left[2] > wf_left[0] + 50 and wf_left[1] > 130, f"Expected left inside outline to show cyan video, got {wf_left}"
            assert wf_right[0] > wf_right[2] + 50, f"Expected right outside outline to retain red image, got {wf_right}"
            assert wf_seam != wf_left and wf_seam != wf_right, f"Expected outline seam ink at x=160: seam={wf_seam} left={wf_left} right={wf_right}"
            m_wf_end = check_end("wallfx_end", "cyan")

        print(
            "ANIMATED_WALLPAPER_TRANSITIONS_PASS:",
            f"s2v(mid={m_s2v_mid['cyan']:.2f}c/{m_s2v_mid['red']:.2f}r -> end={m_s2v_end['cyan']:.2f}c)",
            f"v2v(mid={m_v2v_mid['green']:.2f}g/{m_v2v_mid['cyan']:.2f}c -> end={m_v2v_end['green']:.2f}g)",
            f"v2s(end={m_v2s_end['magenta']:.2f}m)",
            f"s2g(end={m_s2g_end['yellow']:.2f}y)",
            f"g2g(end={m_g2g_end['blue']:.2f}b)",
            f"g2v(mid={m_g2v_mid['green']:.2f}g/{m_g2v_mid['blue']:.2f}b -> end={m_g2v_end['green']:.2f}g)",
            f"v2g(mid={m_v2g_mid['yellow']:.2f}y/{m_v2g_mid['green']:.2f}g -> end={m_v2g_end['yellow']:.2f}y)",
            f"g2s(end={m_g2s_end['red']:.2f}r)",
            f"wallfx_video(left={wf_left}, seam={wf_seam}, right={wf_right}, end={m_wf_end['cyan']:.2f}c)",
        )
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
