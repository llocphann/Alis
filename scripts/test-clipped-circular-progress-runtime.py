#!/usr/bin/env python3
"""Silent GPU Wayland runtime regression test for ClippedFilledCircularProgress & Resource icons.

Verifies that ClippedFilledCircularProgress (and bar Resource.qml using MaterialSymbol with
Text.CurveRendering) retains visible progress rings and inner cutout icons across:
- zero-width initialization -> valid size
- root.visible rapid toggles
- parent container visibility toggles
- Window.visible toggles (fullscreen/auto-hide simulation)
- value, color (warning/caution), icon glyph changes, vertical content rotation, and gc()
"""
from __future__ import annotations

import glob
import os
from pathlib import Path
import shutil
import struct
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from native_test_session import private_wayland, run_qs


def read_png_rgba(path: Path) -> tuple[int, int, int, bytearray]:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    pos = 8
    idat = bytearray()
    w = h = color_type = 0
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        ctype = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            w, h, _, color_type = struct.unpack(">IIBB", chunk[:10])
        elif ctype == b"IDAT":
            idat.extend(chunk)
    raw = zlib.decompress(bytes(idat))
    bpp = 4 if color_type == 6 else 3
    stride = w * bpp
    recon = bytearray(h * stride)
    for y in range(h):
        filt = raw[y * (stride + 1)]
        row = raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)]
        for x in range(stride):
            a = recon[y * stride + x - bpp] if x >= bpp else 0
            b = recon[(y - 1) * stride + x] if y > 0 else 0
            c = recon[(y - 1) * stride + x - bpp] if (x >= bpp and y > 0) else 0
            val = row[x]
            if filt == 1:
                val = (val + a) & 0xFF
            elif filt == 2:
                val = (val + b) & 0xFF
            elif filt == 3:
                val = (val + ((a + b) >> 1)) & 0xFF
            elif filt == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                val = (val + pr) & 0xFF
            recon[y * stride + x] = val
    return w, h, bpp, recon


def region_stats(buf: bytearray, w: int, h: int, bpp: int, x0: int, y0: int, x1: int, y1: int) -> tuple[int, int]:
    """Return (lit_pixels, dark_pixels) inside [x0, x1) x [y0, y1)."""
    lit = 0
    dark = 0
    bg_sum = buf[0] + buf[1] + buf[2]
    for y in range(max(0, y0), min(h, y1)):
        for x in range(max(0, x0), min(w, x1)):
            i = (y * w + x) * bpp
            s = buf[i] + buf[i + 1] + buf[i + 2]
            if abs(s - bg_sum) > 45:
                lit += 1
            else:
                dark += 1
    return lit, dark


def main() -> int:
    if not shutil.which("qs"):
        print("SKIP: ClippedFilledCircularProgress test requires Quickshell")
        return 0

    with tempfile.TemporaryDirectory(prefix="alis-clipped-prog-") as name:
        folder = Path(name)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        config = folder / "config/alis"
        config.mkdir(parents=True)
        shutil.copy(ROOT / "defaults/config.json", config / "config.json")
        captures = folder / "captures"
        captures.mkdir()

        shell_qml = r'''
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.bar as Bar

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property int step: 0
    property int ticks: 0
    property bool failed: false
    property string capDir: Quickshell.env("CLIPPED_CAP_DIR")

    function fail(msg): void {
        console.error("CLIPPED_PROG_FAIL:", msg)
        root.failed = true
        Qt.quit()
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 260
        implicitHeight: 90
        color: "#160a06"

        Rectangle {
            id: captureRoot
            anchors.fill: parent
            color: "#160a06"

            Item {
                id: hostBox
                anchors.centerIn: parent
                width: row.implicitWidth
                height: row.implicitHeight

                RowLayout {
                    id: row
                    spacing: 16

                    Bar.Resource {
                        id: resWidget
                        iconName: "memory"
                        percentage: 0.44
                        shown: true
                        warningThreshold: 90
                    }

                    ClippedFilledCircularProgress {
                        id: directProg
                        implicitSize: 26
                        value: 0.52
                        colPrimary: "#e8b498"
                        enableAnimation: false
                        Item {
                            anchors.centerIn: parent
                            width: directProg.implicitSize
                            height: directProg.implicitSize
                            MaterialSymbol {
                                anchors.centerIn: parent
                                fill: 1
                                text: "thermostat"
                                iconSize: 15
                                color: "#e8b498"
                            }
                        }
                    }
                }
            }
        }
    }

    function named(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (const child of item.data ?? item.children ?? []) {
            const r = named(child, name)
            if (r) return r
        }
        return null
    }

    function grabTag(tag): void {
        captureRoot.grabToImage(function(res) {
            if (!res.saveToFile(root.capDir + "/" + tag + ".png")) {
                root.fail("failed to save screenshot " + tag)
                return
            }
            const rc = root.named(resWidget, "resourceCircProg")
            if (!rc) {
                root.fail("missing resourceCircProg")
                return
            }
            const rp = rc.mapToItem(captureRoot, 0, 0)
            const dp = directProg.mapToItem(captureRoot, 0, 0)
            console.log("GRAB_OK", tag,
                "resCirc=", Math.round(rp.x), Math.round(rp.y), Math.round(rc.width), Math.round(rc.height),
                "direct=", Math.round(dp.x), Math.round(dp.y), Math.round(directProg.width), Math.round(directProg.height))
        })
    }

    Timer {
        interval: 90
        repeat: true
        running: !root.failed
        onTriggered: {
            if (!Config.ready)
                return
            root.step++
            if (root.step === 2) {
                root.grabTag("01_initial")
            } else if (root.step === 4) {
                resWidget.visible = false
                directProg.visible = false
            } else if (root.step === 6) {
                resWidget.visible = true
                directProg.visible = true
            } else if (root.step === 8) {
                root.grabTag("02_root_vis_toggle")
            } else if (root.step === 10) {
                hostBox.visible = false
            } else if (root.step === 12) {
                hostBox.visible = true
            } else if (root.step === 14) {
                root.grabTag("03_parent_vis_toggle")
            } else if (root.step === 16) {
                win.visible = false
            } else if (root.step === 18) {
                win.visible = true
            } else if (root.step === 20) {
                win.visible = false
            } else if (root.step === 22) {
                win.visible = true
            } else if (root.step === 24) {
                root.grabTag("04_win_vis_toggle_2x")
            } else if (root.step === 26) {
                directProg.implicitSize = 0
                resWidget.shown = false
            } else if (root.step === 28) {
                directProg.implicitSize = 26
                resWidget.shown = true
            } else if (root.step === 30) {
                root.grabTag("05_size_zero_restore")
            } else if (root.step === 32) {
                resWidget.iconName = "developer_board"
                resWidget.percentage = 0.95
                resWidget.contentRotation = 90
                directProg.value = 0.85
            } else if (root.step === 34) {
                gc()
            } else if (root.step === 36) {
                root.grabTag("06_glyph_warning_rot_gc")
            } else if (root.step === 38) {
                console.info("CLIPPED_PROG_RUNTIME_DONE")
                Qt.quit()
            }
        }
    }
}
'''
        (folder / "shell.qml").write_text(shell_qml)
        with private_wayland(folder) as wl_env:
            if wl_env is None:
                print("SKIP: private_wayland unavailable")
                return 0
            env = dict(wl_env, CLIPPED_CAP_DIR=str(captures), QT_QUICK_CONTROLS_STYLE="Basic")
            result = run_qs(folder, env, timeout=25)
        output = result.stdout + "\n" + result.stderr
        bad = ["CLIPPED_PROG_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Unable to assign", "is not a type"]
        if result.returncode or "CLIPPED_PROG_RUNTIME_DONE" not in output or any(b in output for b in bad):
            print(output)
            return 1

        pngs = sorted(captures.glob("*.png"))
        if len(pngs) != 6:
            print(f"FAIL: expected 6 captured PNGs, got {len(pngs)}")
            print(output)
            return 1

        # Verify every single capture has strong lit pixels for BOTH the Resource widget and directProg
        coords = {}
        for line in output.splitlines():
            if "GRAB_OK " in line:
                parts = line.split("GRAB_OK ", 1)[1].split()
                tag = parts[0]
                rx, ry, rw, rh = int(float(parts[2])), int(float(parts[3])), int(float(parts[4])), int(float(parts[5]))
                dx, dy, dw, dh = int(float(parts[7])), int(float(parts[8])), int(float(parts[9])), int(float(parts[10]))
                coords[tag] = ((rx, ry, rw, rh), (dx, dy, dw, dh))

        for png_path in pngs:
            tag = png_path.stem
            if tag not in coords:
                print(f"FAIL: missing coords for {tag}")
                return 1
            (rx, ry, rw, rh), (dx, dy, dw, dh) = coords[tag]
            w, h, bpp, buf = read_png_rgba(png_path)
            res_lit, _ = region_stats(buf, w, h, bpp, rx - 4, ry - 4, rx + rw + 4, ry + rh + 4)
            dir_lit, _ = region_stats(buf, w, h, bpp, dx - 2, dy - 2, dx + dw + 2, dy + dh + 2)
            # Check center 6x6 of directProg retains some dark cutout from MaterialSymbol
            dcx, dcy = dx + dw // 2, dy + dh // 2
            _, center_dark = region_stats(buf, w, h, bpp, dcx - 3, dcy - 3, dcx + 3, dcy + 3)
            print(f"  {tag}: res_lit={res_lit}px direct_lit={dir_lit}px cutout_dark={center_dark}px")
            if res_lit < 60 or dir_lit < 80 or center_dark < 1:
                print(f"FAIL: missing circular progress or icon cutout at {tag} (res_lit={res_lit}, dir_lit={dir_lit}, cutout_dark={center_dark})")
                return 1

        print("PASS: ClippedFilledCircularProgress & Resource icons stay intact across visibility/window/size/glyph/rotation/GC transitions")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
