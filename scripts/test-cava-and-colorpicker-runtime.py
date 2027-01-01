#!/usr/bin/env python3
"""Silent offscreen Quickshell runtime verification for:
1. Screen Edges BarCavaEqualizerModule (stereo folding bass->mid->treble, mono mode,
   clean 0 baseline settling on silence, mirrorBars config binding).
2. Circular ColorPickerOverlay (immediate visibility once ready before mouse move,
   center-screen initial sample, interactive 6-0 recent color recall, L lock mode,
   format cycling HEX/RGB/HSL/OKLCH/HSV) — executed in offscreen Qt6 via a minimal
   PanelWindow->Window wrapper inside a temporary directory without altering production files.
3. Battery singleton hardware telemetry contract (sysfs + UPower parsing, clean load).
"""
from __future__ import annotations

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

QML_HARNESS = r'''//@ pragma ShellId alis-cava-colorpicker-offscreen-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs.modules.common
import qs.modules.bar
import qs.services

ShellRoot {
    id: root
    property int checks: 0
    property var pickedEvents: []
    property var cancelledEvents: []

    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }

    function findByObjectName(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        for (const ch of (item.children ?? [])) {
            const hit = findByObjectName(ch, name)
            if (hit) return hit
        }
        return null
    }

    Window {
        id: win
        visible: true
        width: 840
        height: 640
        color: "#111820"

        BarCavaEqualizerModule {
            id: barEq
            width: 140
            height: 28
            visible: true
        }

        // Load offscreen-adapted copy of production ColorPickerOverlay.qml inside active window
        // Offset by (20,20) so offscreen default cursor (8,8) starts outside the overlay, testing
        // the center-screen (400,300) initial sample before any mouse motion.
        Loader {
            id: overlayLoader
            x: 20
            y: 20
            width: 800
            height: 600
            Component.onCompleted: {
                setSource("ColorPickerOverlayOffscreen.qml", {
                    requestId: 42,
                    width: 800,
                    height: 600,
                    isActiveOverlay: true,
                    themePalette: ({
                        darkmode: true,
                        colLayer0: "#14161b",
                        colLayer1: "#1c1f26",
                        colLayer2: "#242832",
                        colPrimary: "#89b4fa",
                        colOnPrimary: "#0d1117",
                        colSecondary: "#94e2d5",
                        colOnLayer0: "#e6eaf2",
                        colSubtext: "#9ea6b8",
                        colOutline: "#333947",
                        recentColors: ["#FF5500", "#00CC88", "#3366FF", "#EEAA22", "#CC44AA"]
                    })
                })
            }
            onLoaded: {
                item.picked.connect((reqId, val, fmt) => {
                    root.pickedEvents.push({ reqId: reqId, val: val, fmt: fmt })
                })
                item.cancelled.connect((reqId) => {
                    root.cancelledEvents.push(reqId)
                })
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function run() {
            try {
                tryCompare(Config, "ready", true, 4000)
                tryCompare(overlayLoader, "status", Loader.Ready, 4000)

                // ── 1. BarCavaEqualizerModule: Upstream Symmetric Stereo, Mono Mode, Silence Baseline, Mirror ──
                // Stereo CAVA layout: [L_high(0), L_midH(1), L_midL(2), L_bass(3), R_bass(4), R_midL(5), R_midH(6), R_high(7)]
                // Symmetric upstream presentation keeps center bass peaks symmetric and highs at both outer edges.
                const stereoBass = barEq.computeNormalizedBars([0, 0, 0, 1000, 1000, 0, 0, 0], 1000, 4, true, true)
                root.check(stereoBass.length === 4, "stereoBass length mismatch")
                root.check(stereoBass[0] === 0 && stereoBass[3] === 0
                    && stereoBass[1] > 0.6 && stereoBass[2] > 0.6
                    && Math.abs(stereoBass[1] - stereoBass[2]) < 1e-6,
                    "Stereo bass must map symmetrically to center bars 1 & 2, got " + JSON.stringify(stereoBass))

                const stereoTreble = barEq.computeNormalizedBars([1000, 0, 0, 0, 0, 0, 0, 1000], 1000, 4, true, true)
                root.check(stereoTreble[0] > 0.6 && stereoTreble[3] > 0.6
                    && Math.abs(stereoTreble[0] - stereoTreble[3]) < 1e-6
                    && stereoTreble[1] === 0 && stereoTreble[2] === 0,
                    "Stereo treble must map symmetrically to outer edge bars 0 & 3, got " + JSON.stringify(stereoTreble))

                // Asymmetric L/R stereo (left bass=1000, right=0) preserves left/right stereo separation
                const stereoAsym = barEq.computeNormalizedBars([0, 0, 0, 1000, 0, 0, 0, 0], 1000, 4, true, true)
                root.check(stereoAsym[1] > 0.6 && stereoAsym[2] === 0 && stereoAsym[0] === 0 && stereoAsym[3] === 0,
                    "Asymmetric stereo bass must remain on left center bar: " + JSON.stringify(stereoAsym))

                // Upsampling symmetric stereo (count > len, e.g. 12 bars from 8 stereo bins):
                // linear interpolation must produce smooth symmetric rise to center and fall to right edge!
                const stereoUpsample = barEq.computeNormalizedBars([0, 300, 600, 1000, 1000, 600, 300, 0], 1000, 12, true, true)
                root.check(stereoUpsample.length === 12
                    && stereoUpsample[0] < stereoUpsample[2]
                    && stereoUpsample[2] < stereoUpsample[5]
                    && Math.abs(stereoUpsample[0] - stereoUpsample[11]) < 1e-6
                    && Math.abs(stereoUpsample[2] - stereoUpsample[9]) < 1e-6
                    && Math.abs(stereoUpsample[5] - stereoUpsample[6]) < 1e-6,
                    "Upsampling stereo bars must interpolate smoothly and symmetrically: " + JSON.stringify(stereoUpsample))

                // Mono mode linear mapping: [bass, lowMid, highMid, treble]
                const monoBass = barEq.computeNormalizedBars([1000, 0, 0, 0], 1000, 4, false, true)
                root.check(monoBass[0] > 0.95 && monoBass[3] === 0, "Mono bass mapping failed: " + JSON.stringify(monoBass))
                const monoTreble = barEq.computeNormalizedBars([0, 0, 0, 1000], 1000, 4, false, true)
                root.check(monoTreble[3] > 0.95 && monoTreble[0] === 0, "Mono treble mapping failed: " + JSON.stringify(monoTreble))

                // Silence / signalActive=false must settle cleanly to 0 baseline across every bar
                const silentBars = barEq.computeNormalizedBars([900, 900, 900, 900], 1000, 8, true, false)
                root.check(silentBars.length === 8 && silentBars.every(v => v === 0),
                    "Inactive signal must settle to exact 0 baseline: " + JSON.stringify(silentBars))
                const zeroFrame = barEq.computeNormalizedBars([0, 0, 0, 0, 0, 0, 0, 0], 1000, 8, true, true)
                root.check(zeroFrame.every(v => v === 0), "Zero-amplitude frame must settle to exact 0 baseline")

                // mirrorBars reads Config.options.bar.cava.mirror
                Config.setNestedValue("bar.cava.mirror", false)
                wait(20)
                root.check(barEq.mirrorBars === false, "mirrorBars should be false when config mirror=false")
                Config.setNestedValue("bar.cava.mirror", true)
                wait(20)
                root.check(barEq.mirrorBars === true, "mirrorBars should reactively become true when config mirror=true")
                Config.setNestedValue("bar.cava.mirror", false)

                // ── 2. ColorPickerOverlay: Immediate Visibility on Ready, Compact Right-Click Lock Popup, Double-Esc ──
                const cp = overlayLoader.item
                const popupItem = root.findByObjectName(cp.contentItem, "colorPickerCircularPopup")
                const studioDeck = root.findByObjectName(cp.contentItem, "colorPickerStudioDeck")
                const recentRow = root.findByObjectName(cp.contentItem, "colorPickerRecentRow")
                root.check(popupItem !== null, "colorPickerCircularPopup not found")
                root.check(studioDeck !== null, "colorPickerStudioDeck not found")
                root.check(recentRow !== null, "colorPickerRecentRow not found")

                // Before sampler is ready, circular popup stays hidden
                root.check(popupItem.visible === false, "Circular popup should wait for sampler.ready")

                // Feed a solid test PNG into sampler (simulating screencopy ready WITHOUT mouse move!)
                const samplerItem = cp.contentItem.children.find(c => c && c.hasOwnProperty("imageUrl"))
                root.check(samplerItem !== null, "ColorPickerSampler not found")
                samplerItem.imageSize = Qt.size(32, 32)
                samplerItem.imageUrl = "TEST_PNG_URL"
                tryVerify(() => cp.ready === true, 4000)
                wait(40)

                // Circular popup MUST immediately appear at screen center BEFORE any mouse movement,
                // while studioDeck stays hidden until locked via right-click!
                root.check(popupItem.visible === true, "Circular popup must become visible immediately on ready even before mouse move")
                root.check(studioDeck.visible === false, "Studio deck popup must stay hidden until right-click lock")
                root.check(Math.abs(cp.cursorX - 400) < 1 && Math.abs(cp.cursorY - 300) < 1,
                    "Initial cursor should default to screen center (400,300), got (" + cp.cursorX + "," + cp.cursorY + ")")
                const overlayItem = cp.contentItem.children.find(c => c && c.children && c.children.length >= 3)
                root.check(cp.sampledColor === "#336699",
                    "Initial screen-center sample expected #336699, got [" + cp.sampledColor + "] px=" + cp.currentPixelX + "," + cp.currentPixelY + " direct=" + samplerItem.colorAt(16, 16) + " ready=" + cp.ready + " overlay=" + (overlayItem ? (overlayItem.width + "x" + overlayItem.height) : "null") + " win=" + cp.width + "x" + cp.height)

                // Verify recallableRecents & keys 6..0
                root.check(cp.recallableRecents.length === 5, "Expected 5 recallableRecents, got " + cp.recallableRecents.length)
                root.check(cp.recallableRecents[0].key === "6" && cp.recallableRecents[0].hex === "#FF5500", "Recent key 6 mismatch")
                root.check(cp.recallableRecents[4].key === "0" && cp.recallableRecents[4].hex === "#CC44AA", "Recent key 0 mismatch")

                // Right-click locks loupe & opens unified sliding studioDeck (right near left edge, left near right edge); right-click again unlocks & slides closed
                const circularLoupe = findByObjectName(overlayItem, "colorPickerCircularLoupe")
                const topBezelArc = findByObjectName(overlayItem, "colorPickerTopBezelArc")
                const mergedSwatchText = findByObjectName(overlayItem, "colorPickerMergedSwatchText")
                const harmoniesRow = findByObjectName(overlayItem, "colorPickerHarmoniesRow")
                const recentSwatchRow = findByObjectName(overlayItem, "colorPickerRecentSwatchRow")
                root.check(circularLoupe !== null && circularLoupe.width <= 156 && circularLoupe.height === circularLoupe.width,
                    "Outer circle must be compact (<= 156px) and circular, got " + (circularLoupe ? circularLoupe.width : "null"))
                root.check(topBezelArc !== null, "Circular radial top bezel arc item missing")
                root.check(mergedSwatchText !== null && harmoniesRow !== null && recentSwatchRow !== null,
                    "Unified deck merged swatch / harmonies / recent swatch rows missing")

                mouseClick(overlayItem, 120, 120, Qt.RightButton)
                root.check(cp.loupeLocked === true && studioDeck.visible === true && recentRow.visible === true,
                    "Right-click must automatically lock loupe and reveal studioDeck & recentRow")
                tryVerify(() => studioDeck.width === 114, 700)
                root.check(studioDeck.height === circularLoupe.height,
                    "Unified sliding deck height must match circular loupe height (" + circularLoupe.height + "), got " + studioDeck.height)
                root.check(studioDeck.height > studioDeck.width && studioDeck.width <= 116,
                    "Locked popup must remain vertical side deck (height > width), got " + studioDeck.width + "x" + studioDeck.height)
                root.check(studioDeck.x === circularLoupe.x + circularLoupe.width,
                    "On left cursor, unified side deck must attach seamlessly on the RIGHT of circular loupe")

                // When expanded, curved circle bezel text must straighten completely (rotation ~ 0)
                // and align on the exact same top/bottom horizontal rows as the expanded side deck
                const zoomBadge = findByObjectName(overlayItem, "colorPickerZoomBadge")
                const avgBadge = findByObjectName(overlayItem, "colorPickerAvgBadge")
                const lockBadge = findByObjectName(overlayItem, "colorPickerLockBadge")
                const readoutDot = findByObjectName(overlayItem, "colorPickerReadoutDot")
                const readoutChar0 = findByObjectName(overlayItem, "colorPickerReadoutChar0")
                const deckHeaderRow = findByObjectName(overlayItem, "colorPickerDeckHeaderRow")
                root.check(zoomBadge !== null && avgBadge !== null && lockBadge !== null
                    && readoutDot !== null && readoutChar0 !== null && deckHeaderRow !== null,
                    "Straightened bezel / aligned header elements missing")
                root.check(Math.abs(zoomBadge.rotation) < 0.5
                    && Math.abs(avgBadge.rotation) < 0.5
                    && Math.abs(lockBadge.rotation) < 0.5
                    && Math.abs(readoutChar0.rotation) < 0.5,
                    "Expanded circle text must straighten horizontally: z=" + zoomBadge.rotation
                        + " a=" + avgBadge.rotation + " l=" + lockBadge.rotation + " c0=" + readoutChar0.rotation)
                const avgCenterY = avgBadge.mapToItem(overlayItem, 0, avgBadge.height * 0.5).y
                const headerCenterY = deckHeaderRow.mapToItem(overlayItem, 0, deckHeaderRow.height * 0.5).y
                const dotCenterY = readoutDot.mapToItem(overlayItem, 0, readoutDot.height * 0.5).y
                const recentCenterY = recentSwatchRow.mapToItem(overlayItem, 0, recentSwatchRow.height * 0.5).y
                root.check(Math.abs(avgCenterY - headerCenterY) <= 1.5,
                    "Top circle controls must align on same line as deck header: avgY=" + avgCenterY + " headerY=" + headerCenterY)
                root.check(Math.abs(dotCenterY - recentCenterY) <= 1.5,
                    "Bottom circle readout must align on same line as Recent swatches: dotY=" + dotCenterY + " recentY=" + recentCenterY)

                // Merged swatch text must contrast with sampled background (#012424 -> light ink, #F0F8FF -> dark ink)
                const prevSampled = cp.sampledColor
                cp.sampledColor = "#012424"
                wait(10)
                root.check(String(mergedSwatchText.color).toLowerCase() === "#ffffff",
                    "Dark swatch #012424 must use crisp light ink (#ffffff), got " + mergedSwatchText.color)
                cp.sampledColor = "#F0F8FF"
                wait(10)
                root.check(String(mergedSwatchText.color).toLowerCase() === "#101318",
                    "Light swatch #F0F8FF must use crisp dark ink (#101318), got " + mergedSwatchText.color)
                cp.sampledColor = prevSampled

                // Verify single-item AND empty Recent row stays visible with 5 slots aligned directly beneath Harmonies
                const prevPalette = cp.themePalette
                cp.themePalette = Object.assign({}, prevPalette, { recentColors: ["#661111"] })
                wait(20)
                const firstHarmonySwatch = harmoniesRow.children.find(c => c && c.width >= 14)
                const firstRecentSwatch = recentSwatchRow.children.find(c => c && c.width >= 14)
                root.check(firstHarmonySwatch !== undefined && firstRecentSwatch !== undefined,
                    "Expected harmony and recent swatch delegates")
                const hPos = firstHarmonySwatch.mapToItem(overlayItem, 0, 0)
                const rPos = firstRecentSwatch.mapToItem(overlayItem, 0, 0)
                root.check(Math.abs(rPos.x - hPos.x) <= 0.5,
                    "Single-item Recent swatch must align directly beneath Harmonies swatch 1: harmonyX=" + hPos.x + " recentX=" + rPos.x)
                cp.themePalette = Object.assign({}, prevPalette, { recentColors: [] })
                wait(20)
                const emptyRecentSlots = recentSwatchRow.children.filter(c => c && c.width >= 14)
                root.check(recentRow.visible === true && emptyRecentSlots.length === 5,
                    "Empty Recent history must still show visible 5-slot placeholder strip, got visible=" + recentRow.visible + " count=" + emptyRecentSlots.length)
                const emptyRPos = emptyRecentSlots[0].mapToItem(overlayItem, 0, 0)
                root.check(Math.abs(emptyRPos.x - hPos.x) <= 0.5,
                    "Empty Recent slot 6 must align directly beneath Harmonies swatch 1: harmonyX=" + hPos.x + " recentX=" + emptyRPos.x)
                cp.themePalette = prevPalette
                wait(20)

                mouseClick(overlayItem, 120, 120, Qt.RightButton)
                root.check(cp.loupeLocked === false && root.cancelledEvents.length === 0,
                    "Second right-click must unlock without cancelling Color Picker")
                tryVerify(() => studioDeck.visible === false, 700)

                // Near right screen edge, side popup automatically flips to LEFT of circular loupe without screen overflow
                mouseClick(overlayItem, 760, 120, Qt.RightButton)
                root.check(cp.loupeLocked === true && studioDeck.visible === true,
                    "Near right edge, right-click must lock loupe and show studioDeck")
                tryVerify(() => studioDeck.width === 114, 700)
                root.check((studioDeck.x + studioDeck.width === circularLoupe.x)
                    && popupItem.x >= 0 && (popupItem.x + popupItem.width <= overlayItem.width),
                    "Near right edge, unified side deck must place seamlessly on the LEFT of circular loupe inside bounds")
                mouseClick(overlayItem, 760, 120, Qt.RightButton)
                root.check(cp.loupeLocked === false, "Unlock near right edge failed")
                tryVerify(() => studioDeck.visible === false, 700)

                // Right-click lock -> 1st Esc unlocks & slides popup closed -> 2nd Esc cancels Color Picker
                const prevTcParent = tc.parent
                tc.parent = overlayItem
                win.requestActivate()
                overlayItem.forceActiveFocus()
                wait(40)
                mouseClick(overlayItem, 120, 120, Qt.RightButton)
                tryVerify(() => studioDeck.width === 114, 700)
                root.check(cp.loupeLocked === true && studioDeck.visible === true, "Re-locking via right-click failed")
                keyClick(Qt.Key_Escape)
                root.check(cp.loupeLocked === false && root.cancelledEvents.length === 0,
                    "First Esc while locked must exit Lock without cancelling (locked=" + cp.loupeLocked + " cancelled=" + root.cancelledEvents.length + " focus=" + overlayItem.activeFocus + ")")
                tryVerify(() => studioDeck.visible === false, 700)
                keyClick(Qt.Key_Escape)
                wait(20)
                root.check(root.cancelledEvents.length === 1 && root.cancelledEvents[0] === 42,
                    "Second Esc while unlocked must cancel Color Picker, got " + JSON.stringify(root.cancelledEvents))
                tc.parent = prevTcParent

                // Format cycling across all 5 formats
                root.check(cp.formatColor("#FF5500", "HEX") === "#FF5500", "HEX format failed")
                root.check(cp.formatColor("#FF5500", "RGB") === "rgb(255, 85, 0)", "RGB format failed")
                root.check(cp.formatColor("#FF5500", "HSL").startsWith("hsl("), "HSL format failed")
                root.check(cp.formatColor("#FF5500", "OKLCH").startsWith("oklch("), "OKLCH format failed")
                root.check(cp.formatColor("#FF5500", "HSV").startsWith("hsv("), "HSV format failed")

                // Commit a recent pick in RGB format
                cp._cycleFormat()
                root.check(cp.activeFormat === "RGB", "Expected RGB after 1st cycle")
                cp._commitPick(cp.recallableRecents[1].hex)
                root.check(root.pickedEvents.length === 1
                    && root.pickedEvents[0].val === "#00CC88"
                    && root.pickedEvents[0].fmt === "rgb(0, 204, 136)",
                    "Recent pick commit mismatch: " + JSON.stringify(root.pickedEvents))

                // Lock toggle & multi-monitor deactivation reset
                root.check(cp.loupeLocked === false, "loupeLocked should default false")
                cp.loupeLocked = true
                root.check(cp.loupeLocked === true && studioDeck.visible === true, "loupeLocked toggle failed")
                cp.isActiveOverlay = false
                wait(20)
                root.check(popupItem.visible === false && cp.loupeLocked === false && studioDeck.visible === false,
                    "Deactivating overlay on multi-monitor must hide popup and clear loupeLocked")
                cp.isActiveOverlay = true
                wait(20)
                root.check(popupItem.visible === true && studioDeck.visible === false, "Re-activating overlay must show compact loupe without locked deck")

                // ColorPickerService persists recentColors across restarts via Persistent.states.colorPicker
                tryCompare(Persistent, "ready", true, 4000)
                ColorPickerService._recordRecentColor("#112233")
                ColorPickerService._recordRecentColor("#445566")
                const persistedList = ColorPickerService._normalizeRecentColors(Persistent.states?.colorPicker?.recentColors)
                root.check(persistedList.length === 2 && persistedList[0] === "#445566" && persistedList[1] === "#112233",
                    "ColorPickerService must persist recentColors to Persistent: " + JSON.stringify(persistedList))
                ColorPickerService.recentColors = []
                ColorPickerService._hydrateRecentColors()
                root.check(ColorPickerService.recentColors.length === 2
                    && ColorPickerService.recentColors[0] === "#445566"
                    && ColorPickerService.recentColors[1] === "#112233",
                    "ColorPickerService must restore persisted recentColors on hydrate: " + JSON.stringify(ColorPickerService.recentColors))

                // ── 3. Battery Service Telemetry Sanity ──
                root.check(typeof Battery.available === "boolean", "Battery.available type invalid")
                root.check(typeof Battery.energyRate === "number", "Battery.energyRate type invalid")
                root.check(typeof Battery.timeToEmpty === "number", "Battery.timeToEmpty type invalid")

                console.info("CAVA_COLORPICKER_PASS", "checks=" + root.checks)
            } catch (err) {
                console.error("CAVA_COLORPICKER_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
'''


def _write_solid_png(path: Path, r: int, g: int, b: int, w: int = 32, h: int = 32) -> None:
    import struct, zlib
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + bytes([r, g, b]) * w for _ in range(h))
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def _adapt_overlay_for_offscreen(src_text: str) -> str:
    # Replace only Wayland PanelWindow/WlrLayershell/ScreencopyView wrapper so 100% of
    # ColorPickerOverlay's real QML UI, bindings, hotkeys & sampler execute offscreen.
    out = src_text
    out = out.replace("import Quickshell.Wayland\n", "")
    out = out.replace("PanelWindow {\n", "Item {\n    property var screen: ({ name: 'OFFSCREEN-1' })\n    property color color\n    readonly property Item contentItem: root\n")
    out = re.sub(r"^\s*exclusionMode:.*\n", "", out, flags=re.MULTILINE)
    out = re.sub(r"^\s*anchors\s*\{[^}]*\}\s*\n", "", out, flags=re.MULTILINE)
    out = re.sub(r"^\s*WlrLayershell\.[^\n]*\n", "", out, flags=re.MULTILINE)
    out = re.sub(
        r"ScreencopyView\s*\{[\s\S]*?onStopped:[^\n]*\n\s*\}",
        "Item { id: screenCopy; anchors.fill: parent; property bool hasContent: false; function grabToImage(cb) { return false } }",
        out,
        count=1,
    )
    out = out.replace("ColorPickerSampler { id: sampler }", "ColorPickerSampler { id: sampler }")
    return out


def main() -> None:
    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-cava-cp-test-") as tmp:
        root = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (root / entry).symlink_to(ROOT / entry)

        png_path = root / "sample.png"
        _write_solid_png(png_path, 0x33, 0x66, 0x99)
        overlay_src = (ROOT / "services/ColorPickerOverlay.qml").read_text(encoding="utf-8")
        (root / "ColorPickerOverlayOffscreen.qml").write_text(
            "import qs.services\n" + _adapt_overlay_for_offscreen(overlay_src),
            encoding="utf-8",
        )
        (root / "shell.qml").write_text(
            QML_HARNESS.replace("TEST_PNG_URL", png_path.as_uri()),
            encoding="utf-8",
        )

        env = os.environ.copy()
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["QT_QUICK_BACKEND"] = "software"
        env["XDG_CONFIG_HOME"] = str(root / "config")
        env["XDG_STATE_HOME"] = str(root / "state")
        env["XDG_CACHE_HOME"] = str(root / "cache")
        env["XDG_DATA_HOME"] = "/nonexistent"
        env["XDG_DATA_DIRS"] = "/nonexistent"
        (root / "config/illogical-impulse").mkdir(parents=True, exist_ok=True)
        (root / "config/illogical-impulse/config.json").write_text(
            (ROOT / "defaults/config.json").read_text(encoding="utf-8"), encoding="utf-8"
        )

        res = subprocess.run(
            [qs, "-p", str(root / "shell.qml"), "--no-color"],
            env=env,
            capture_output=True,
            text=True,
            timeout=25,
        )
        out = (res.stdout or "") + "\n" + (res.stderr or "")
        if res.returncode != 0 or "CAVA_COLORPICKER_PASS" not in out or re.search(r"CAVA_COLORPICKER_FAIL|ReferenceError:|TypeError:", out):
            print(out)
            sys.exit(1)
        for line in out.splitlines():
            if "CAVA_COLORPICKER_PASS" in line:
                print(line.strip())


if __name__ == "__main__":
    main()
