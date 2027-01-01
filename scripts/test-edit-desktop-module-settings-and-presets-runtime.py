#!/usr/bin/env python3
"""100% silent zero-focus verification for:
1. Moving all Desktop Module settings (Cava style/width/spacing, Active window width,
   Media width, Workspaces, System tray, Resources, Quick actions) out of Alis Settings
   into Edit Desktop Mode Right Dock's contextual `Module` tab.
2. Per-preset `moduleSettings` capture, restore, reset, Undo, Esc, Cancel revert, Done commit,
   and pre-patch legacy preset non-clobbering.
3. Zero text/control clipping across 264px (min), 296px (default), and 316px (max) Right Dock widths.
4. Removal of `Workspaces & Bar` sub-tab from Settings Page 2 (`Surface & Waves`) and search routing.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def verify_static_and_js() -> None:
    # 1. qmlformat syntax validation across modified QML files
    qmlformat = "/usr/lib/qt6/bin/qmlformat"
    if Path(qmlformat).is_file():
        for rel in (
            "modules/abyss/AbyssEdgeEditor.qml",
            "modules/abyss/looks/AbyssSlider.qml",
            "modules/common/widgets/StyledComboBox.qml",
            "modules/common/widgets/QuickActionSettingsEditor.qml",
            "modules/abyss/bar/AbyssBar.qml",
            "modules/abyss/bar/AbyssBarModule.qml",
            "modules/abyss/bar/AbyssCornerWrapContent.qml",
            "modules/bar/BarCavaEqualizerModule.qml",
            "modules/bar/ActiveWindow.qml",
            "modules/bar/Media.qml",
            "modules/bar/Workspaces.qml",
            "modules/bar/Resources.qml",
            "modules/bar/SysTray.qml",
            "modules/bar/SysTrayItem.qml",
            "modules/bar/UtilButtons.qml",
            "modules/abyss/settings/AbyssStyleSettings.qml",
            "modules/settings/AdvancedConfig.qml",
            "modules/settings/SettingsPageRegistry.qml",
            "modules/settings/SettingsPageRegistryData.qml",
            "modules/settings/AbyssConfig.qml",
            "modules/common/widgets/AlisLoadingScreen.qml",
        ):
            subprocess.run([qmlformat, str(ROOT / rel)], stdout=subprocess.DEVNULL, check=True)

    # 2. Moved controls must no longer appear in AbyssStyleSettings / AdvancedConfig / Page 2 subTabs
    style_settings = (ROOT / "modules/abyss/settings/AbyssStyleSettings.qml").read_text(encoding="utf-8")
    for forbidden in ("bar.cava.width", "bar.cava.barSpacing", "Cava module width", "Cava bar spacing"):
        assert forbidden not in style_settings, f"AbyssStyleSettings.qml must not keep {forbidden}"

    adv_settings = (ROOT / "modules/settings/AdvancedConfig.qml").read_text(encoding="utf-8")
    for forbidden in ("bar.cava.width", "bar.cava.barSpacing", "Equalizer width", "Bar spacing"):
        assert forbidden not in adv_settings, f"AdvancedConfig.qml must not keep {forbidden}"

    reg_src = (ROOT / "modules/settings/SettingsPageRegistry.qml").read_text(encoding="utf-8")
    assert "Workspaces & Bar" not in reg_src, "SettingsPageRegistry.qml page 2 must not keep Workspaces & Bar sub-tab"

    # 3. Node.js unit tests on AbyssLayoutPresets.js moduleSettings helpers
    if shutil.which("node"):
        presets_js = re.sub(
            r"^\.pragma\s+library\s*$", "",
            (ROOT / "modules/abyss/looks/AbyssLayoutPresets.js").read_text(encoding="utf-8"),
            flags=re.MULTILINE,
        )
        layout_js = re.sub(
            r"^\.pragma\s+library\s*$", "",
            (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8"),
            flags=re.MULTILINE,
        )
        js = (
            layout_js
            + "\nconst LayoutHelper = { normalize, checkedBatch, saveProfile, resolve, cavaStyles, normalizeCavaStyle };\n"
            + presets_js
            + r"""
const assert = require('node:assert/strict');

// Legacy / empty normalizeModuleSettings returns null so pre-patch presets keep user's current bar.* untouched
assert.equal(normalizeModuleSettings(undefined), null);
assert.equal(normalizeModuleSettings(null), null);
assert.equal(normalizeModuleSettings([]), null);

// Built-in presets without moduleSettings preserve absent key cleanly
const builtIns = builtInPresets(LayoutHelper);
assert.ok(builtIns.length >= 4);
assert.equal(Object.prototype.hasOwnProperty.call(builtIns[0], 'moduleSettings'), false);

// Clamping & boolean sanitization
const normMs = normalizeModuleSettings({
    activeWindow: { width: 999 },
    media: { width: 10 },
    cava: { width: 1000, barSpacing: 99 },
    workspaces: { scrollBehavior: 'column', style: 'pacman', alwaysShowNumbers: true, showAppIcons: false, monochromeIcons: false, dynamicCount: false },
    tray: { monochromeIcons: false, filterPassive: false },
    resources: { showMemoryIndicator: false, showCpuIndicator: true, showGpuIndicator: false },
    utilButtons: { order: ['utilities', 'media_invalid', 'screenSnip'], showScreenSnip: false, showColorPicker: true }
});
assert.equal(normMs.activeWindow.width, 420);
assert.equal(normMs.media.width, 120);
assert.equal(normMs.cava.width, 480);
assert.equal(normMs.cava.barSpacing, 6);
assert.equal(normMs.workspaces.scrollBehavior, 'column');
assert.equal(normMs.workspaces.style, 'pacman');
assert.equal(normMs.workspaces.alwaysShowNumbers, true);
assert.equal(normMs.workspaces.showAppIcons, false);
assert.equal(normMs.tray.filterPassive, false);
assert.equal(normMs.resources.showMemoryIndicator, false);
assert.equal(normMs.resources.showGpuIndicator, false);
assert.equal(normMs.utilButtons.order[0], 'utilities');
assert.equal(normMs.utilButtons.order[1], 'screenSnip');
assert.equal(normMs.utilButtons.order.length, UTIL_BUTTON_ORDER.length);
assert.equal(normMs.utilButtons.order.includes('media_invalid'), false);
assert.equal(normMs.utilButtons.showScreenSnip, false);
assert.equal(normMs.utilButtons.showColorPicker, true);

// captureModuleSettings + moduleSettingsConfigWrites
const capturedMs = captureModuleSettings({
    bar: {
        activeWindow: { width: 310 },
        media: { width: 250 },
        cava: { width: 200, barSpacing: 4 },
        workspaces: { style: 'pacman', scrollBehavior: 'column', alwaysShowNumbers: true, showAppIcons: false, monochromeIcons: false, dynamicCount: false },
        tray: { monochromeIcons: false, filterPassive: true },
        resources: { showMemoryIndicator: true, showCpuIndicator: false, showGpuIndicator: false },
        utilButtons: { order: ['darkMode', 'screenSnip'], showColorPicker: true }
    }
});
assert.equal(capturedMs.activeWindow.width, 310);
assert.equal(capturedMs.cava.width, 200);
const writes = moduleSettingsConfigWrites(capturedMs);
assert.equal(writes['bar.activeWindow.width'], 310);
assert.equal(writes['bar.media.width'], 250);
assert.equal(writes['bar.cava.width'], 200);
assert.equal(writes['bar.cava.barSpacing'], 4);
assert.equal(writes['bar.workspaces.style'], 'pacman');
assert.equal(writes['bar.resources.showCpuIndicator'], false);
assert.equal(writes['bar.utilButtons.showColorPicker'], true);
assert.equal(writes['bar.utilButtons.order'][0], 'darkMode');

// defaultModuleSection
assert.equal(defaultModuleSection('cava').width, 120);
assert.equal(defaultModuleSection('cava').barSpacing, 2);
assert.equal(defaultModuleSection('clock'), null);

// capturePreset + normalizeUserPresets roundtrip paired with legacy user preset
const presetWithSettings = capturePreset('Rich Preset', {
    draft: [{ id: 'cava', kind: 'cava', edge: 'top', position: 0.5, enabled: true }],
    gap: 10,
    moduleScale: 1,
    moduleSettings: capturedMs
}, LayoutHelper);
assert.equal(presetWithSettings.moduleSettings.cava.width, 200);
const legacyUserPreset = {
    id: 'user-legacy-1',
    name: 'Legacy Layout Only',
    modules: { placements: [{ id: 'clock', kind: 'clock', edge: 'top', position: 0.5, enabled: true }] }
};
const userList = normalizeUserPresets([legacyUserPreset, presetWithSettings], LayoutHelper);
assert.equal(userList.length, 2);
assert.equal(Object.prototype.hasOwnProperty.call(userList[0], 'moduleSettings'), false);
assert.equal(userList[1].moduleSettings.activeWindow.width, 310);

// Per-placement settings schema & isolation in AbyssLayout.js
const twoCavas = normalize([
    { id: 'cava-1', kind: 'cava', edge: 'top', position: 0.2, enabled: true, cavaStyle: 'wave', settings: { width: 320, barSpacing: 5, bogusKey: 99 } },
    { id: 'cava-2', kind: 'cava', edge: 'bottom', position: 0.5, enabled: true }
], 'top');
assert.equal(twoCavas[0].cavaStyle, 'wave');
assert.deepEqual(twoCavas[0].settings, { width: 320, barSpacing: 5 });
assert.equal(Object.prototype.hasOwnProperty.call(twoCavas[1], 'settings'), false);

// Per-instance Cava visual overrides (colorSource, gradientCount, bars, waveOpacity, stereo)
const twoCavasVisual = normalize([
    { id: 'cava-vis-1', kind: 'cava', edge: 'top', position: 0.25, enabled: true, settings: { colorSource: 'cover', gradientCount: 4, bars: 64, waveOpacity: 75, stereo: false } },
    { id: 'cava-vis-2', kind: 'cava', edge: 'bottom', position: 0.75, enabled: true }
], 'top');
assert.deepEqual(twoCavasVisual[0].settings, { colorSource: 'cover', gradientCount: 4, bars: 64, waveOpacity: 75, stereo: false });
assert.equal(Object.prototype.hasOwnProperty.call(twoCavasVisual[1], 'settings'), false);

// checkedBatch('moduleSetting') mutates ONLY targeted placement(s)
const batchEdited = checkedBatch(twoCavas, ['cava-2'], 'moduleSetting', { key: 'width', value: 88 }, 1920, 1080, { gap: 8, size: 1 }, 1);
assert.equal(batchEdited.rejected, '');
assert.deepEqual(batchEdited.placements[0].settings, { width: 320, barSpacing: 5 });
assert.deepEqual(batchEdited.placements[1].settings, { width: 88 });

// Corner-wrapped cava instances use independent per-instance settings.width for arm lengths
const cw1 = { id: 'cw-cava-1', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, enabled: true, settings: { width: 360 } };
const cw2 = { id: 'cw-cava-2', kind: 'cava', edge: 'top', position: 0.95, cornerWrap: true, enabled: true, settings: { width: 80 } };
const cwMetrics1 = cornerWrapMetrics(cw1, 1920, 1080, { cavaWidth: 120, size: 1 }, 1);
const cwMetrics2 = cornerWrapMetrics(cw2, 1920, 1080, { cavaWidth: 120, size: 1 }, 1);
assert.ok(cwMetrics1.armH > cwMetrics2.armH + 40, `Expected independent cornerWrap armH: ${cwMetrics1.armH} vs ${cwMetrics2.armH}`);

// checkedBatch('resetModuleSettings') resets ONLY targeted placement(s) and clears empty settings
const batchReset = checkedBatch(batchEdited.placements, ['cava-1'], 'resetModuleSettings', null, 1920, 1080, { gap: 8, size: 1 }, 1);
assert.equal(batchReset.rejected, '');
assert.equal(Object.prototype.hasOwnProperty.call(batchReset.placements[0], 'settings'), false);
assert.equal(batchReset.placements[0].cavaStyle, undefined);
assert.deepEqual(batchReset.placements[1].settings, { width: 88 });

// Preset roundtrip preserves independent settings across duplicate module kinds
const dualCavaPreset = capturePreset('Dual Cava', {
    draft: [
        { id: 'cava-1', kind: 'cava', edge: 'top', position: 0.25, enabled: true, cavaStyle: 'wave', settings: { width: 320, barSpacing: 5 } },
        { id: 'cava-2', kind: 'cava', edge: 'bottom', position: 0.75, enabled: true, cavaStyle: 'dots', settings: { width: 88, barSpacing: 1 } }
    ],
    gap: 8,
    moduleScale: 1
}, LayoutHelper);
const normDual = normalizePreset(dualCavaPreset, LayoutHelper, false);
assert.deepEqual(normDual.modules.placements[0].settings, { width: 320, barSpacing: 5 });
assert.equal(normDual.modules.placements[0].cavaStyle, 'wave');
assert.deepEqual(normDual.modules.placements[1].settings, { width: 88, barSpacing: 1 });
assert.equal(normDual.modules.placements[1].cavaStyle, 'dots');
console.log('PRESET_MODULE_SETTINGS_JS_PASS');
"""
        )
        res = subprocess.run(["node", "-"], input=js, capture_output=True, text=True, check=True)
        assert "PRESET_MODULE_SETTINGS_JS_PASS" in res.stdout, res.stdout


QML = r'''
import QtQuick
import QtQuick.Window
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Layout
import qs.modules.settings

Window {
    id: win
    visible: true
    width: 1920
    height: 1080
    color: "#0b1114"

    property bool failed: false
    readonly property string outputName: Quickshell.screens[0]?.name ?? "ED_TEST"
    readonly property var nativeInsets: ({ left: 16, top: 48, right: 16, bottom: 48 })
    function check(ok, msg): bool {
        if (ok) return true
        console.error("EDIT_MODULE_SETTINGS_FAIL:", msg)
        failed = true
        Qt.quit()
        return false
    }
    function findByName(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findByName(kids[i], name)
            if (hit) return hit
        }
        return null
    }
    function findAllTexts(item, out) {
        if (!item || !item.visible || item.opacity <= 0) return
        if (typeof item.text === "string" && item.text.length > 0 && item.font)
            out.push(item)
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i)
            findAllTexts(kids[i], out)
    }
    function collectClipped(item, out) {
        if (!item || !item.visible || item.opacity <= 0) return
        if (item.truncated === true && typeof item.text === "string" && item.text.length > 0 && item.width > 0)
            out.push(item.text + " (w=" + Math.round(item.width) + ")")
        if (item.clip && (item.width <= 0 || item.height <= 0)) return
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i)
            collectClipped(kids[i], out)
    }
    function checkRightBounds(item, rootBox, label) {
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const ch = kids[i]
            if (!ch || !ch.visible || ch.width <= 0 || ch.height <= 0) continue
            const pt = ch.mapToItem(rootBox, 0, 0)
            check(pt.x >= -1.5 && pt.x + ch.width <= rootBox.width + 2.0,
                label + " child overflows horizontally: " + ch.objectName + " x=" + pt.x + " w=" + ch.width + " hostW=" + rootBox.width)
        }
    }

    AbyssSurfaceController {
        id: liquid
        outputName: win.outputName
        outputWidth: win.width
        outputHeight: win.height
        presented: true
        presentationItem: field
        edgeInsets: win.nativeInsets
    }

    Item {
        id: field
        anchors.fill: parent
    }

    AbyssBar {
        id: bar
        anchors.fill: parent
        outputName: win.outputName
        edge: "top"
        liquidController: liquid
        basePaintInsets: win.nativeInsets
        editing: editor.visible
        draftPlacements: editor.visible ? editor.draft : null
        draftOptions: editor.visible ? editor.draftOptions : null
    }

    Item {
        id: rightDockHost
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.topMargin: 40
        width: 296
        height: 700
        visible: editor.visible
    }

    Item {
        id: bottomDockHost
        anchors.bottom: parent.bottom
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(1120, editor.desiredDockWidth)
        height: editor.desiredDockHeight
        visible: editor.visible
    }

    AbyssEdgeEditor {
        id: editor
        anchors.fill: parent
        visible: false
        outputName: win.outputName
        moduleLayer: bar
        controller: liquid
        edgeInsets: win.nativeInsets
        externalDockParent: bottomDockHost
        externalRightDockParent: rightDockHost
    }

    SettingsOverlay {
        id: settingsOverlay
        embeddedHost: field
        settingsOpen: false
    }

    TestCase {
        id: tc
        name: "EditDesktopModuleSettingsAndPresets"
        when: false
        optional: true
        function runSuite() { try {
            GlobalStates.desktopEditStageVisualOpen = true
            GlobalStates.stageRightDockVisualExpanded = true
            GlobalStates.stageBottomDockVisualExpanded = true

            // Seed known baseline config values
            Config.setNestedValues({
                "panelFamily": "abyss",
                "bar.cava.width": 120,
                "bar.cava.barSpacing": 2,
                "bar.activeWindow.width": 220,
                "bar.media.width": 180,
                "bar.workspaces.style": "default",
                "bar.workspaces.scrollBehavior": "workspace",
                "bar.workspaces.alwaysShowNumbers": false,
                "bar.workspaces.showAppIcons": true,
                "bar.workspaces.monochromeIcons": true,
                "bar.workspaces.dynamicCount": true,
                "bar.tray.monochromeIcons": true,
                "bar.tray.filterPassive": true,
                "bar.resources.showMemoryIndicator": true,
                "bar.resources.showCpuIndicator": true,
                "bar.resources.showGpuIndicator": true,
                "bar.utilButtons.showColorPicker": false,
                "bar.utilButtons.showDarkModeToggle": true
            })
            wait(80)

            // 1. Settings Page 2 check: NO Workspaces & Bar sub-tab & search entries carry actionKey "abyss-layout"
            const page2 = SettingsPageRegistry.pages[2]
            check(page2 && (!page2.subTabs || page2.subTabs.length === 0),
                "Page 2 must not define subTabs after moving Workspaces & Bar")
            const idx = SettingsPageRegistryData.searchIndex()
            for (const lbl of ["Workspaces", "Utility buttons", "Quick Action Settings", "Module widths", "Cava module settings"]) {
                const hit = idx.find(e => e.label === lbl)
                check(hit && hit.actionKey === "abyss-layout", "Search entry " + lbl + " must trigger actionKey 'abyss-layout'")
            }

            settingsOverlay.settingsOpen = true
            settingsOverlay.showingHome = false
            settingsOverlay.overlayCurrentPage = 2
            tryVerify(() => settingsOverlay.pageHost?.currentIndex === 2 && settingsOverlay.pageHost?.currentItem && !settingsOverlay.pageHost.loading, 6000)
            wait(120)
            const p2Item = settingsOverlay.pageHost?.currentItem
            check(p2Item !== null, "Page 2 failed to load in SettingsOverlay")
            const page2BarConfig = findByName(p2Item, "barWorkspacesStyleSelector")
            check(page2BarConfig === null, "Page 2 must NOT mount BarConfig / barWorkspacesStyleSelector")
            settingsOverlay.settingsOpen = false
            wait(80)

            // 2. Open AbyssEdgeEditor in splitSideDocks mode with TWO instances of every configurable kind
            editor.visible = true
            editor.begin()
            editor.draft = Layout.normalize([
                { id: "cava1", kind: "cava", edge: "top", position: 0.14, enabled: true },
                { id: "aw1", kind: "activeWindow", edge: "top", position: 0.42, enabled: true },
                { id: "media1", kind: "media", edge: "top", position: 0.66, enabled: true },
                { id: "ws1", kind: "workspaces", edge: "top", position: 0.84, enabled: true },
                { id: "clk1", kind: "clock", edge: "top", position: 0.95, enabled: true },
                { id: "cava2", kind: "cava", edge: "bottom", position: 0.14, enabled: true },
                { id: "aw2", kind: "activeWindow", edge: "bottom", position: 0.42, enabled: true },
                { id: "media2", kind: "media", edge: "bottom", position: 0.66, enabled: true },
                { id: "ws2", kind: "workspaces", edge: "bottom", position: 0.86, enabled: true },
                { id: "tray1", kind: "tray", edge: "left", position: 0.22, enabled: true },
                { id: "res1", kind: "resources", edge: "left", position: 0.50, enabled: true },
                { id: "util1", kind: "utilButtons", edge: "left", position: 0.78, enabled: true },
                { id: "tray2", kind: "tray", edge: "right", position: 0.22, enabled: true },
                { id: "res2", kind: "resources", edge: "right", position: 0.50, enabled: true },
                { id: "util2", kind: "utilButtons", edge: "right", position: 0.78, enabled: true }
            ], "top")
            wait(160)

            check(editor.splitSideDocks === true, "Editor must run in splitSideDocks mode")
            const edgeTab = findByName(rightDockHost, "abyssEditorEdgeMode")
            const modTab = findByName(rightDockHost, "abyssEditorRightModuleTab")
            const popTab = findByName(rightDockHost, "abyssEditorRightPopupsTab")
            const modCard = findByName(rightDockHost, "abyssModuleSettingsDockCard")
            check(edgeTab !== null && modTab !== null && popTab !== null && modCard !== null,
                "Right Dock Edge | Module | Popups tabs or moduleSettingsDockCard missing")
            check(editor.rightDockTab === "edge", "Initial rightDockTab should be 'edge'")

            // In splitSideDocks mode, Bottom Dock must NOT show the Cava style dropdown
            check(findByName(bottomDockHost, "abyssModuleCavaStyle") === null,
                "Bottom Dock must not carry abyssModuleCavaStyle in splitSideDocks mode")

            // 3. Selection auto-switching: selecting cava1 -> Module tab; selecting clk1 -> returns to Edge tab
            editor.select("cava1")
            wait(60)
            check(editor.rightDockTab === "module" && editor.selectedModuleSettingsKind === "cava",
                "Selecting cava1 did not switch rightDockTab to 'module'")
            const cavaCombo = findByName(rightDockHost, "abyssModuleCavaStyle")
            check(cavaCombo !== null && cavaCombo.visible === true,
                "Right Dock abyssModuleCavaStyle missing/hidden when cava selected")

            // 3b. Slider knob-vs-label overlap & typography parity check at max value (480 px)
            editor.setModuleSetting("cava", "width", 480)
            wait(60)
            const cavaWidthSlider = findByName(rightDockHost, "abyssModuleCavaWidthSlider")
            check(cavaWidthSlider !== null, "abyssModuleCavaWidthSlider missing")
            const sliderTexts = []
            findAllTexts(cavaWidthSlider, sliderTexts)
            const valueLabel = sliderTexts.find(t => String(t.text) === "480 px")
            check(valueLabel !== undefined, "Slider valueLabel showing '480 px' missing")
            const handleItem = cavaWidthSlider.handle
            check(handleItem !== null && handleItem !== undefined, "Slider handle missing")
            const handlePos = handleItem.mapToItem(cavaWidthSlider, 0, 0)
            const valPos = valueLabel.mapToItem(cavaWidthSlider, 0, 0)
            check(handlePos.x + handleItem.width + 6 <= valPos.x,
                "Slider knob collides with '480 px' valueLabel: knobEnd=" + (handlePos.x + handleItem.width) + " valX=" + valPos.x)
            check(valPos.x + valueLabel.width <= cavaWidthSlider.width + 1,
                "valueLabel overflows slider right edge: valEnd=" + (valPos.x + valueLabel.width) + " sliderW=" + cavaWidthSlider.width)
            const comboTexts = []
            findAllTexts(cavaCombo, comboTexts)
            check(comboTexts.length > 0 && Math.abs(comboTexts[0].font.pixelSize - Appearance.font.pixelSize.smaller) <= 0.5,
                "ComboBox font must match smaller pixelSize: got " + (comboTexts[0]?.font?.pixelSize))
            check(Math.abs(valueLabel.font.pixelSize - Appearance.font.pixelSize.smaller) <= 0.5,
                "Slider valueLabel font must match smaller pixelSize: got " + valueLabel.font.pixelSize)
            const comboOriginX = cavaCombo.mapToItem(modCard, 0, 0).x
            const sliderOriginX = cavaWidthSlider.mapToItem(modCard, 0, 0).x
            check(Math.abs(comboOriginX - sliderOriginX) <= 2.0,
                "ComboBox left edge must align with Slider track left edge: comboX=" + comboOriginX + " sliderX=" + sliderOriginX)
            editor.setModuleSetting("cava", "width", 120)
            wait(40)

            // 3c. Edit Desktop Cava Sensitivity (10–500%) & Framerate (30–165 fps) sliders
            const cavaSensSlider = findByName(rightDockHost, "abyssModuleCavaSensitivitySlider")
            const cavaFpsSlider = findByName(rightDockHost, "abyssModuleCavaFramerateSlider")
            check(cavaSensSlider !== null && cavaSensSlider.visible, "abyssModuleCavaSensitivitySlider missing/hidden")
            check(cavaFpsSlider !== null && cavaFpsSlider.visible, "abyssModuleCavaFramerateSlider missing/hidden")
            cavaSensSlider.value = 5.0
            cavaSensSlider.moved()
            cavaFpsSlider.value = 165
            cavaFpsSlider.moved()
            wait(40)
            check(Config.options.appearance.cava.sensitivity === 500,
                "Sensitivity slider did not persist appearance.cava.sensitivity=500, got " + Config.options.appearance.cava.sensitivity)
            check(Config.options.appearance.cava.framerate === 165,
                "Framerate slider did not persist appearance.cava.framerate=165, got " + Config.options.appearance.cava.framerate)
            for (const [sliderObj, expectedText, name] of [
                [cavaSensSlider, "500 %", "Sensitivity"],
                [cavaFpsSlider, "165 fps", "Framerate"]
            ]) {
                const sTexts = []
                findAllTexts(sliderObj, sTexts)
                const vLbl = sTexts.find(t => String(t.text) === expectedText)
                check(vLbl !== undefined, name + " valueLabel '" + expectedText + "' missing")
                const hItem = sliderObj.handle
                check(hItem !== null && hItem !== undefined, name + " handle missing")
                const hPos = hItem.mapToItem(sliderObj, 0, 0)
                const vPos = vLbl.mapToItem(sliderObj, 0, 0)
                check(hPos.x + hItem.width + 6 <= vPos.x,
                    name + " knob collides with valueLabel '" + expectedText + "': knobEnd=" + (hPos.x + hItem.width) + " valX=" + vPos.x)
                check(vPos.x + vLbl.width <= sliderObj.width + 1,
                    name + " valueLabel overflows slider right edge: valEnd=" + (vPos.x + vLbl.width) + " sliderW=" + sliderObj.width)
            }
            // 3d. Edit Desktop Cava Stereo toggle must sync BOTH per-module settings.stereo and global appearance.cava.stereo
            const cavaStereoSwitch = findByName(rightDockHost, "abyssModuleCavaStereoSwitch")
            check(cavaStereoSwitch !== null && cavaStereoSwitch.visible, "abyssModuleCavaStereoSwitch missing/hidden")
            check(Config.options.appearance.cava.stereo === true, "Expected default appearance.cava.stereo=true")
            cavaStereoSwitch.checked = false
            cavaStereoSwitch.toggled()
            wait(40)
            check(Config.options.appearance.cava.stereo === false,
                "Stereo switch did not persist appearance.cava.stereo=false, got " + Config.options.appearance.cava.stereo)
            check(editor.effectiveModuleSetting("cava", "stereo", true) === false,
                "Stereo switch did not persist module settings.stereo=false")
            editor.resetSelectedModuleSettings()
            wait(40)
            check(Config.options.appearance.cava.stereo === true,
                "resetSelectedModuleSettings did not restore appearance.cava.stereo=true")

            // 3e. CavaTheme must detect per-module colorSource='cover' inside QML list<var> abyss.modules.placements
            const savedCavaProbePlacements = Array.from(Config.options.abyss.modules.placements ?? [])
            Config.setNestedValue("appearance.cava.colorSource", "theme")
            Config.setNestedValue("abyss.modules.placements", [
                { id: "cava-cover-probe", kind: "cava", edge: "top", position: 0.5, enabled: true, settings: { colorSource: "cover" } }
            ])
            wait(40)
            check(CavaTheme.anyModuleUsesCoverSource === true && CavaTheme.needsCoverPalette === true,
                "CavaTheme.anyModuleUsesCoverSource failed on QML list<var> placements")
            Config.setNestedValue("abyss.modules.placements", savedCavaProbePlacements)
            wait(40)

            Config.setNestedValues({"appearance.cava.sensitivity": 100, "appearance.cava.framerate": 30, "appearance.cava.stereo": true})
            wait(40)

            editor.select("clk1")
            wait(60)
            check(editor.rightDockTab === "edge" && !editor.selectedModuleHasSettings,
                "Selecting non-configurable clk1 should return auto-switched rightDockTab to 'edge'")

            // Empty-selection quick-jump flow
            editor.rightDockTab = "module"
            wait(60)
            const jumpWs = findByName(modCard, "abyssModuleQuickJump_workspaces")
            check(jumpWs !== null && jumpWs.visible, "Quick jump chip for workspaces missing in empty Module state")
            editor.selectConfigurableKind("workspaces")
            wait(60)
            check(editor.selectedModuleSettingsKind === "workspaces", "selectConfigurableKind('workspaces') failed")

            // 4. Boundary width sweep (264px min, 296px default, 316px max) across all 7 module types
            const modIds = ["cava1", "aw1", "media1", "ws1", "tray1", "res1", "util1"]
            const headerRow = modTab.parent.parent
            for (const rw of [264, 296, 316]) {
                rightDockHost.width = rw
                wait(50)
                const headerClipped = []
                collectClipped(headerRow, headerClipped)
                check(headerClipped.length === 0, "Right Dock header clipped at w=" + rw + ": " + headerClipped.join("; "))
                checkRightBounds(headerRow, rightDockHost, "Right Dock header w=" + rw)
                for (const mid of modIds) {
                    editor.select(mid)
                    wait(40)
                    const clipped = []
                    collectClipped(modCard, clipped)
                    check(clipped.length === 0, "Module card '" + mid + "' text clipped at w=" + rw + ": " + clipped.join("; "))
                    checkRightBounds(modCard, modCard, "Module card '" + mid + "' w=" + rw)
                }
            }
            rightDockHost.width = 296

            // 5. Strict per-module-instance live isolation across all 7 types (never mutates siblings or global Config)
            editor.select("cava1")
            wait(40)
            editor.setModuleSetting("cava", "width", 320)
            editor.setModuleSetting("cava", "barSpacing", 5)
            editor.change("cavaStyle", "wave")
            wait(120)
            const mCava1 = bar.itemForId("cava1")?.feature
            const mCava2 = bar.itemForId("cava2")?.feature
            check(mCava1 && mCava2, "Both Cava instances must be mounted on AbyssBar")
            check(mCava1.configuredWidth === 320 && mCava1.barSpacing === 5 && mCava1.visualStyle === "wave",
                "cava1 live widget did not receive per-instance settings")
            check(mCava2.configuredWidth === 120 && mCava2.barSpacing === 2 && mCava2.visualStyle === "bars",
                "Editing cava1 leaked into sibling cava2!")
            check(Config.options.bar.cava.width === 120 && Config.options.bar.cava.barSpacing === 2,
                "Editing cava1 mutated global Config.options.bar.cava!")

            // Selecting cava2 must reflect cava2's own values in UI slider and isolate opposite edits
            editor.select("cava2")
            wait(50)
            const cava2Slider = findByName(rightDockHost, "abyssModuleCavaWidthSlider")
            check(cava2Slider && cava2Slider.value === 120,
                "Selecting cava2 did not display cava2's independent width (got " + cava2Slider?.value + ")")
            editor.setModuleSetting("cava", "width", 88)
            editor.setModuleSetting("cava", "barSpacing", 1)
            editor.change("cavaStyle", "dots")
            wait(100)
            check(mCava2.configuredWidth === 88 && mCava2.barSpacing === 1 && mCava2.visualStyle === "dots",
                "cava2 live widget did not update independently")
            check(mCava1.configuredWidth === 320 && mCava1.barSpacing === 5 && mCava1.visualStyle === "wave",
                "Editing cava2 overwrote cava1!")

            editor.select("aw1"); wait(30); editor.setModuleSetting("activeWindow", "width", 380)
            editor.select("media1"); wait(30); editor.setModuleSetting("media", "width", 290)
            editor.select("ws1"); wait(30)
            editor.setModuleSetting("workspaces", "style", "pacman")
            editor.setModuleSetting("workspaces", "scrollBehavior", "column")
            editor.select("tray1"); wait(30)
            editor.setModuleSetting("tray", "filterPassive", false)
            editor.setModuleSetting("tray", "monochromeIcons", false)
            editor.select("res1"); wait(30)
            editor.setModuleSetting("resources", "showGpuIndicator", false)
            wait(120)

            check(bar.itemForId("aw1").feature.maxContentWidth === 380 && bar.itemForId("aw2").feature.maxContentWidth === 220,
                "ActiveWindow isolation failed")
            check(bar.itemForId("media1").feature.maxMediaWidth === 290 && bar.itemForId("media2").feature.maxMediaWidth === 180,
                "Media isolation failed")
            check(bar.itemForId("ws1").feature.pacmanMode === true && bar.itemForId("ws1").feature.scrollBehavior === "column"
                && bar.itemForId("ws2").feature.pacmanMode === false && bar.itemForId("ws2").feature.scrollBehavior === "workspace",
                "Workspaces isolation failed")
            check(bar.itemForId("tray1").feature.smartTray === false && bar.itemForId("tray1").feature.effectiveMonochromeIcons === false
                && bar.itemForId("tray2").feature.smartTray === true && bar.itemForId("tray2").feature.effectiveMonochromeIcons === undefined,
                "SysTray isolation failed")
            check(findByName(bar.itemForId("res1").feature, "resourceItemGpu").shown === false
                && findByName(bar.itemForId("res2").feature, "resourceItemGpu").shown === true,
                "Resources isolation failed")
            check(Config.options.bar.activeWindow.width === 220
                && Config.options.bar.media.width === 180
                && Config.options.bar.workspaces.style === "default"
                && Config.options.bar.tray.filterPassive === true
                && Config.options.bar.resources.showGpuIndicator === true,
                "Per-instance module edits must NOT mutate global Config.options.bar.*")

            // QuickActionSettingsEditor in instanceMode: mutates ONLY util1 + supports Undo without touching util2 or global Config
            const qaEditor = findByName(rightDockHost, "abyssModuleQuickActionsEditor")
            check(qaEditor !== null && qaEditor.instanceMode === true, "abyssModuleQuickActionsEditor instanceMode must be true")
            editor.select("util1")
            wait(50)
            qaEditor.setActionVisible("colorPicker", true)
            wait(80)
            check(editor.selected?.settings?.showColorPicker === true, "QuickActionSettingsEditor did not set showColorPicker on util1")
            check(bar.itemForId("util1").feature.utilityActive("colorPicker") === true
                && bar.itemForId("util2").feature.utilityActive("colorPicker") === false
                && Config.options.bar.utilButtons.showColorPicker === false,
                "QuickActionSettingsEditor leaked to util2 or global Config")
            editor.undo()
            wait(80)
            check((editor.selected?.settings?.showColorPicker ?? false) === false
                && bar.itemForId("util1").feature.utilityActive("colorPicker") === false,
                "Undo did not revert util1 QuickActionSettingsEditor change")

            // Per-instance Reset resets ONLY selected cava1 (leaving cava2=88/'dots' and ws1='pacman' intact)
            Config.setNestedValues({"appearance.cava.sensitivity": 280, "appearance.cava.framerate": 120})
            wait(30)
            editor.select("cava1")
            wait(40)
            editor.resetSelectedModuleSettings()
            wait(80)
            check(mCava1.configuredWidth === 120 && mCava1.barSpacing === 2 && mCava1.visualStyle === "bars",
                "resetSelectedModuleSettings did not reset cava1")
            check(Config.options.appearance.cava.sensitivity === 100 && Config.options.appearance.cava.framerate === 30,
                "resetSelectedModuleSettings did not reset appearance.cava sensitivity/framerate")
            check(mCava2.configuredWidth === 88 && mCava2.barSpacing === 1 && mCava2.visualStyle === "dots"
                && bar.itemForId("ws1").feature.pacmanMode === true,
                "resetSelectedModuleSettings accidentally altered cava2 or ws1")

            // 6. Per-preset multi-instance capture, switching, Esc restore, legacy preset non-clobbering, Cancel, Done
            editor.select("cava1"); wait(30)
            editor.setModuleSetting("cava", "width", 280)
            editor.setModuleSetting("cava", "barSpacing", 4)
            editor.change("cavaStyle", "wave")
            wait(40)
            editor.saveCurrentPreset("Preset A Test")
            wait(40)

            editor.select("cava1"); wait(30); editor.setModuleSetting("cava", "width", 160)
            editor.select("cava2"); wait(30); editor.setModuleSetting("cava", "width", 200)
            wait(40)
            editor.saveCurrentPreset("Preset B Test")
            wait(40)

            const presetA = editor.availablePresets.find(p => p.name === "Preset A Test")
            const presetB = editor.availablePresets.find(p => p.name === "Preset B Test")
            const pA_c1 = presetA?.modules?.placements?.find(p => p.id === "cava1")
            const pA_c2 = presetA?.modules?.placements?.find(p => p.id === "cava2")
            check(pA_c1?.settings?.width === 280 && pA_c1?.settings?.barSpacing === 4 && pA_c1?.cavaStyle === "wave",
                "Preset A did not capture cava1 settings")
            check(pA_c2?.settings?.width === 88 && pA_c2?.settings?.barSpacing === 1 && pA_c2?.cavaStyle === "dots",
                "Preset A did not capture distinct cava2 settings")

            editor.applyPreset(presetA)
            wait(100)
            check(bar.itemForId("cava1").feature.configuredWidth === 280
                && bar.itemForId("cava2").feature.configuredWidth === 88,
                "applyPreset(Preset A) did not restore independent cava1 & cava2")

            editor.applyPreset(presetB)
            wait(100)
            check(bar.itemForId("cava1").feature.configuredWidth === 160
                && bar.itemForId("cava2").feature.configuredWidth === 200,
                "applyPreset(Preset B) did not restore independent cava1 & cava2")

            // Esc (restorePrePreset) restores pre-preset multi-instance state (160 & 200)
            check(editor.restorePrePreset() === true, "restorePrePreset returned false")
            wait(80)
            check(editor.draft.find(p => p.id === "cava1")?.settings?.width === 160
                && editor.draft.find(p => p.id === "cava2")?.settings?.width === 200,
                "restorePrePreset failed to restore pre-preset multi-instance draft settings")

            // Legacy preset without moduleSettings applies cleanly without touching global Config.options.bar.*
            const builtInMain = editor.availablePresets.find(p => p.id === "builtin-main")
            check(builtInMain && !builtInMain.moduleSettings, "builtin-main should not define moduleSettings")
            editor.applyPreset(builtInMain)
            wait(60)
            check(Config.options.bar.cava.width === 120,
                "Applying a built-in preset must leave global Config.options.bar.cava.width untouched")

            // Cancel (finish(false)) does not write draft edits to abyss.modules.placements or global Config
            editor.finish(false)
            wait(80)
            check(Config.options.bar.cava.width === 120
                && Config.options.bar.activeWindow.width === 220
                && Config.options.bar.workspaces.style === "default",
                "Cancel finish(false) altered global Config.options.bar.*")

            // Re-open, apply Preset A, Done (finish(true)) commits per-placement settings cleanly
            editor.visible = true
            editor.begin()
            wait(60)
            editor.applyPreset(presetA)
            wait(80)
            check(editor.layoutConflicts.length === 0,
                "Expected zero layout conflicts before finish(true), got: " + editor.layoutConflicts.join("; "))
            editor.finish(true)
            editor.visible = false
            wait(120)
            check(editor.feedback === "",
                "Expected empty feedback after finish(true), got: " + editor.feedback)
            const savedPlacements = Layout.resolve(Config.options?.abyss?.modules, win.outputName, [])
            const savedCava1 = savedPlacements.find(p => p.id === "cava1")
            const savedCava2 = savedPlacements.find(p => p.id === "cava2")
            check(savedCava1?.settings?.width === 280 && savedCava1?.cavaStyle === "wave",
                "Done finish(true) did not persist cava1 placement.settings")
            check(savedCava2?.settings?.width === 88 && savedCava2?.cavaStyle === "dots",
                "Done finish(true) did not persist distinct cava2 placement.settings")
            check(bar.itemForId("cava1")?.feature?.configuredWidth === 280
                && bar.itemForId("cava2")?.feature?.configuredWidth === 88,
                "Committed AbyssBar failed to render independent cava1/cava2 widths after closing editor")
            check(Config.options.bar.cava.width === 120 && Config.options.bar.workspaces.style === "default",
                "Done finish(true) must keep global Config.options.bar.* untouched")

            // Global profile save (outputOnly = false) also persists placement.settings into abyss.modules.placements
            editor.visible = true
            editor.begin()
            wait(60)
            editor.outputOnly = false
            editor.finish(true)
            editor.visible = false
            wait(100)
            const globalSaved = Config.options?.abyss?.modules?.placements ?? []
            check(globalSaved.find(p => p.id === "cava1")?.settings?.width === 280
                && globalSaved.find(p => p.id === "cava2")?.settings?.width === 88,
                "Global finish(true) (outputOnly=false) did not persist placement.settings into abyss.modules.placements")

            console.log("EDIT_DESKTOP_MODULE_SETTINGS_RUNTIME_PASS")
            Qt.quit()
        } catch (e) {
            console.error("EDIT_MODULE_SETTINGS_FAIL:", e, e && e.stack)
            Qt.quit()
        } }
    }

    Timer {
        id: runnerTimer
        interval: 150
        running: true
        repeat: false
        onTriggered: {
            if (!Config.ready || !Persistent.ready) {
                runnerTimer.restart()
                return
            }
            Qt.callLater(tc.runSuite)
        }
    }
}
'''


def verify_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs not available")
        return
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-ed-mod-settings-") as td:
        root_tmp = Path(td)
        for rel in (
            "modules", "services", "GlobalStates.qml", "qmldir",
            "assets", "scripts", "defaults", "translations", "settings.qml",
        ):
            (root_tmp / rel).symlink_to(ROOT / rel)
        (root_tmp / "shell.qml").write_text(QML, encoding="utf-8")

        conf = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        conf["panelFamily"] = "abyss"
        conf.setdefault("weather", {})["enable"] = False
        conf.setdefault("abyss", {}).setdefault("companion", {})["enabled"] = False
        for sub in ("alis-framework/alis", "alis", "illogical-impulse"):
            p = root_tmp / "config" / sub / "config.json"
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(json.dumps(conf), encoding="utf-8")
        home = root_tmp / "home"
        home.mkdir()

        with private_wayland(root_tmp) as env:
            if not env or env.get("QT_QPA_PLATFORM") != "wayland":
                raise RuntimeError("private_wayland failed to start virtual compositor")
            res = run_qs(
                root_tmp,
                dict(
                    env,
                    HOME=str(home),
                    DBUS_SYSTEM_BUS_ADDRESS="unix:path=/nonexistent",
                ),
                timeout=90,
            )

        out = (res.stdout or "") + "\n" + (res.stderr or "")
        for bad in ("ReferenceError:", "TypeError:", "Binding loop", "EDIT_MODULE_SETTINGS_FAIL"):
            if bad in out:
                print(out)
                raise AssertionError(f"Runtime failure marker found: {bad}")
        if res.returncode != 0 or "EDIT_DESKTOP_MODULE_SETTINGS_RUNTIME_PASS" not in out:
            print(out)
            raise AssertionError(f"Unexpected exit/output: rc={res.returncode}")
        print("EDIT_DESKTOP_MODULE_SETTINGS_RUNTIME_PASS")


def main() -> int:
    if os.environ.get("ALIS_SILENT_TEST_MODE") != "1":
        from native_test_session import run_silent_self  # pragma: no cover
        return 0
    verify_static_and_js()
    verify_runtime()
    return 0


if __name__ == "__main__":
    if os.environ.get("ALIS_SILENT_TEST_MODE") != "1":
        raise SystemExit(subprocess.call([
            sys.executable,
            str(Path(__file__).resolve().parent / "native_test_session.py"),
            "--", sys.executable, __file__, *sys.argv[1:],
        ]))
    raise SystemExit(main())
