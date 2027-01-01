#!/usr/bin/env python3
"""100% silent zero-focus verification for:
1. Media module fixed width (always honors configured width regardless of track
   presence/title length, never expands flexibly or pushes neighboring modules).
2. Preset rename (JS data model + inline rename UI in horizontal dock & fallback
   toolbar, duplicate/empty guards, built-in rename without future save clobbering,
   and Escape cancellation).
3. Preset delete Yes/No confirmation (clicking Delete reveals Yes/No buttons
   instead of deleting immediately; No/Esc keep preset; Yes deletes it; mutual
   exclusivity with Rename).
4. Confirmation Popup when pressing Esc to exit Edit Desktop mode with unsaved
   edits (Yes/No options with underlined first letters for y/n shortcuts, default
   selection = No so Enter returns to Edit Desktop, Esc dismisses, arrow/Tab
   switches selection, undo back to clean state bypasses popup, widget edits
   trigger popup & rollback on Yes, and zero clipping at narrow/default widths).
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]


def verify_static_and_js() -> None:
    qmlformat = "/usr/lib/qt6/bin/qmlformat"
    if Path(qmlformat).is_file():
        for rel in (
            "GlobalStates.qml",
            "modules/bar/Media.qml",
            "modules/abyss/bar/AbyssBar.qml",
            "modules/abyss/AbyssEdgeEditor.qml",
            "modules/abyss/AbyssPerimeter.qml",
            "modules/abyss/AbyssEditDiscardConfirmPopup.qml",
            "modules/abyss/content/AbyssWallpaperContent.qml",
            "modules/background/Background.qml",
        ):
            subprocess.run([qmlformat, str(ROOT / rel)], stdout=subprocess.DEVNULL, check=True)

    # Static contract guards on AbyssPerimeter wiring
    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    for frag in (
        "property bool editDiscardConfirmOpen: false",
        "function hasUnsavedDesktopEdits(): bool",
        "function openEditDiscardConfirm(): void",
        "function dismissEditDiscardConfirm(): void",
        "function confirmEditDiscardAndExit(): void",
        "AbyssEditDiscardConfirmPopup {",
        "id: editDiscardConfirmPopup",
        "window.editDiscardConfirmOpen",
    ):
        assert frag in perim, f"AbyssPerimeter.qml missing {frag}"

    # Verify JS unit contracts on AbyssLayout.js & AbyssLayoutPresets.js
    if not shutil.which("node"):
        raise AssertionError("node is required for JS unit verification")

    layout_js = re.sub(
        r"^\.pragma\s+library\s*$",
        "",
        (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8"),
        flags=re.MULTILINE,
    )
    presets_js = re.sub(
        r"^\.pragma\s+library\s*$",
        "",
        (ROOT / "modules/abyss/looks/AbyssLayoutPresets.js").read_text(encoding="utf-8"),
        flags=re.MULTILINE,
    )

    js = (
        layout_js
        + "\nconst LayoutHelper = { normalize, checkedBatch, saveProfile, resolve, cavaStyles, normalizeCavaStyle };\n"
        + presets_js
        + r"""
const assert = require('node:assert/strict');

// 1. Media fixed-width defaults, clamping & cornerWrap live-width in AbyssLayout.js
assert.equal(extent('media', false), 180);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media' }, {}, false), 180);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media' }, { mediaWidth: 240 }, false), 240);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media', settings: { width: 290 } }, { mediaWidth: 240 }, false), 290);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media', settings: { width: 40 } }, {}, false), 120);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media', settings: { width: 999 } }, {}, false), 320);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media', settings: { width: '' } }, { mediaWidth: 240 }, false), 240);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media', settings: { width: '   ' } }, { mediaWidth: 240 }, false), 240);
assert.equal(placementDefaultExtent({ id: 'm1', kind: 'media', settings: { width: null } }, { mediaWidth: 240 }, false), 240);
assert.equal(placementDefaultExtent({ id: 'c1', kind: 'cava', settings: { width: '' } }, { cavaWidth: 200 }, false), 200);
assert.equal(placementDefaultExtent({ id: 'aw1', kind: 'activeWindow', settings: { width: '' } }, {}, false), 178);
const cwMedia = normalize([{ id: 'cw_med', kind: 'media', edge: 'top', position: 0.02, cornerWrap: true, enabled: true }], 'top')[0];
assert.equal(cornerWrapMetrics(cwMedia, 1280, 800, { mediaWidth: 180, extents: { cw_med: 180 } }, 1).designSpan, 180);
assert.equal(cornerWrapMetrics(cwMedia, 1280, 800, { mediaWidth: 300, extents: { cw_med: 180 } }, 1).designSpan, 300,
    'cornerWrap Media must track configured width instead of stale cached extent');

// 2. renameUserPreset: custom preset rename preserves ID, modules, moduleSettings, desktopWidgets
const customA = capturePreset('Alpha', {
    draft: [{ id: 'm1', kind: 'media', edge: 'top', position: 0.5, enabled: true, settings: { width: 250 } }],
    gap: 10,
    moduleScale: 1.1,
    companionDraftEdge: 'bottom',
    companionDraftAlong: 0.65
}, LayoutHelper);
const customB = capturePreset('Beta', {
    draft: [{ id: 'c1', kind: 'clock', edge: 'top', position: 0.2, enabled: true }],
    gap: 8,
    moduleScale: 1.0,
    companionDraftEdge: 'bottom',
    companionDraftAlong: 0.72
}, LayoutHelper);
let persisted = upsertUserPreset([], customA, LayoutHelper);
persisted = upsertUserPreset(persisted, customB, LayoutHelper);

// Empty & whitespace-only rejected
assert.equal(renameUserPreset(persisted, customA.id, '   ', LayoutHelper).ok, false);
assert.equal(renameUserPreset(persisted, customA.id, '   ', LayoutHelper).reason, 'empty');

// Missing ID rejected
assert.equal(renameUserPreset(persisted, 'nonexistent-id', 'Gamma', LayoutHelper).reason, 'missing');

// Case-insensitive duplicate with another preset rejected
const dupRes = renameUserPreset(persisted, customA.id, 'beta', LayoutHelper);
assert.equal(dupRes.ok, false);
assert.equal(dupRes.reason, 'duplicate');

// Valid rename of custom preset succeeds & preserves payload
const renA = renameUserPreset(persisted, customA.id, '  Alpha Renamed  ', LayoutHelper);
assert.equal(renA.ok, true);
assert.equal(renA.name, 'Alpha Renamed');
persisted = renA.presets;
const allAfterRenA = allPresets(persisted, LayoutHelper);
const foundA = allAfterRenA.find(p => p.id === customA.id);
assert.ok(foundA, 'Renamed custom preset missing');
assert.equal(foundA.name, 'Alpha Renamed');
assert.equal(foundA.modules.placements[0].settings.width, 250);
assert.equal(foundA.modules.gap, 10);

// Case-only rename on the SAME preset succeeds
const caseRes = renameUserPreset(persisted, customA.id, 'alpha renamed', LayoutHelper);
assert.equal(caseRes.ok, true);
persisted = caseRes.presets;
assert.equal(allPresets(persisted, LayoutHelper).find(p => p.id === customA.id).name, 'alpha renamed');

// Locked shipped presets refuse rename, delete, and overwrite; saving under a built-in name creates a separate user preset
assert.equal(isBuiltInLocked('builtin-main'), true, 'builtin-main must be locked');
assert.ok(allPresets(persisted, LayoutHelper).filter(p => p.builtIn).every(p => p.locked === true),
    'All built-in presets must report locked === true');

const renMain = renameUserPreset(persisted, 'builtin-main', 'Daily Desk', LayoutHelper);
assert.equal(renMain.ok, false, 'Renaming locked builtin-main must fail');
assert.equal(renMain.reason, 'locked');

const afterAttemptDelMain = removeUserPreset(persisted, 'builtin-main', LayoutHelper);
assert.ok(allPresets(afterAttemptDelMain, LayoutHelper).some(p => p.id === 'builtin-main'),
    'Deleting locked builtin-main must keep it in allPresets');

const attemptOverwriteMain = capturePreset('Alis', {
    draft: [{ id: 'w1', kind: 'workspaces', edge: 'top', position: 0.5, enabled: true }],
    gap: 6,
    moduleScale: 1
}, LayoutHelper, 'builtin-main');
const afterAttemptOverwrite = upsertUserPreset(persisted, attemptOverwriteMain, LayoutHelper);
assert.equal(allPresets(afterAttemptOverwrite, LayoutHelper).find(p => p.id === 'builtin-main')?.name, 'Alis',
    'Upserting built-in ID must not overwrite locked builtin-main');

const saveSameNameAsBuiltIn = capturePreset('Alis', {
    draft: [{ id: 'c1', kind: 'clock', edge: 'top', position: 0.5, enabled: true }],
    gap: 8,
    moduleScale: 1
}, LayoutHelper);
const afterSameName = upsertUserPreset(persisted, saveSameNameAsBuiltIn, LayoutHelper);
const allAfterSameName = allPresets(afterSameName, LayoutHelper);
assert.equal(allAfterSameName.filter(p => p.id === 'builtin-main').length, 1);
assert.ok(allAfterSameName.some(p => p.id !== 'builtin-main' && p.name === 'Alis 1'),
    'Saving under locked built-in name must disambiguate to Alis 1 without overwriting builtin-main');

// 48-char truncation check
const longRes = renameUserPreset(persisted, customB.id, 'X'.repeat(80), LayoutHelper);
assert.equal(longRes.ok, true);
assert.equal(longRes.name.length, 48);

console.log('MEDIA_PRESETS_JS_PASS');
"""
    )
    res = subprocess.run(["node", "-"], input=js, capture_output=True, text=True, check=True)
    assert "MEDIA_PRESETS_JS_PASS" in res.stdout, res.stdout


QML = r'''//@ pragma ShellId alis-media-presets-escape-confirm-test
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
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
import qs.modules.bar as SharedBar
import qs.modules.background.widgets
import "modules/abyss/looks/AbyssLayout.js" as AbyssLayout

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false

    AbyssSurfaceController { id: liquid }

    QtObject {
        id: widgetWindowContext
        readonly property string screenName: win.outputName
    }

    QtObject {
        id: mockManager
        property bool shown: false
        property Item externalDockParent: null
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1280
        implicitHeight: 820
        color: "#0b1116"

        readonly property string outputName: Quickshell.screens[0]?.name ?? "MPE_TEST"
        property string _registeredEscapeOutput: ""
        property bool editDiscardConfirmOpen: false
        readonly property bool desktopEditStageActive: GlobalStates.desktopEditMode
            && GlobalStates.desktopEditTargetOutput === outputName
        readonly property bool editorOpen: GlobalStates.abyssEditing
            && GlobalStates.abyssEditorTargetOutput === outputName
        readonly property var externalWidgetEditor: widgetToolbar

        onDesktopEditStageActiveChanged: {
            if (!win.desktopEditStageActive && win.editDiscardConfirmOpen)
                win.editDiscardConfirmOpen = false
        }
        onEditDiscardConfirmOpenChanged: {
            GlobalStates.desktopEditDiscardConfirmOpen = win.editDiscardConfirmOpen
            if (win.editDiscardConfirmOpen)
                discardConfirmPopup.focusDialog()
        }

        function _syncStageRegistration(): void {
            if (_registeredEscapeOutput === outputName)
                return
            if (_registeredEscapeOutput.length > 0) {
                GlobalStates.unregisterDesktopEditEscapeHandler(_registeredEscapeOutput, win)
                DesktopEditStage.setHost(_registeredEscapeOutput, false)
            }
            _registeredEscapeOutput = outputName
            if (outputName.length > 0) {
                DesktopEditStage.setHost(outputName, true)
                GlobalStates.registerDesktopEditEscapeHandler(outputName, win)
            }
        }

        function hasUnsavedDesktopEdits(): bool {
            if (win.editorOpen && editor.hasUnsavedChanges())
                return true
            if (GlobalStates.hasUnsavedWidgetEdits())
                return true
            return false
        }

        function handleDesktopEditEscape(): bool {
            if (!win.desktopEditStageActive)
                return false
            if (win.editDiscardConfirmOpen) {
                win.editDiscardConfirmOpen = false
                return true
            }
            if (win.externalWidgetEditor && win.externalWidgetEditor.handleInputSubEscape())
                return true
            if (win.editorOpen && editor.visible && editor.handleInputSubEscape())
                return true
            let clearedSelection = false
            if (win.externalWidgetEditor && win.externalWidgetEditor.clearEditSelection())
                clearedSelection = true
            if (win.editorOpen && editor.visible && editor.clearEditSelection())
                clearedSelection = true
            if (clearedSelection)
                return true
            if (win.hasUnsavedDesktopEdits()) {
                win.editDiscardConfirmOpen = true
                return true
            }
            GlobalStates.cancelDesktopEditing()
            return true
        }

        onOutputNameChanged: _syncStageRegistration()
        Component.onCompleted: _syncStageRegistration()
        Component.onDestruction: {
            if (_registeredEscapeOutput.length > 0) {
                GlobalStates.unregisterDesktopEditEscapeHandler(_registeredEscapeOutput, win)
                DesktopEditStage.setHost(_registeredEscapeOutput, false)
                _registeredEscapeOutput = ""
            }
        }

        Item {
            id: safeBounds
            anchors.fill: parent
            readonly property real safeLeft: 16
            readonly property real safeTop: 48
            readonly property real safeRight: width - 16
            readonly property real safeBottom: height - 16
            readonly property real safeWidth: safeRight - safeLeft
            readonly property real safeHeight: safeBottom - safeTop
        }

        Item {
            id: stageLeftWidgetHost
            width: 296
            height: 540
            visible: win.desktopEditStageActive
        }

        QtObject {
            id: stageLeftWidgetAdapter
            readonly property real padding: 4
            readonly property Item contentParent: stageLeftWidgetHost
            readonly property bool visualResident: win.desktopEditStageActive
            readonly property var editorWorkArea: ({ left: 0, top: 0, right: 296, bottom: 540 })
            readonly property var targetRecord: ({ content: Qt.rect(0, 0, 296, 540) })
        }

        Item {
            id: stageBottomDockHost
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            width: 960
            height: 168
            visible: win.desktopEditStageActive
        }

        Item {
            id: stageRightDockHost
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.topMargin: 40
            width: 296
            height: 540
            visible: win.desktopEditStageActive
        }

        Item {
            id: stageLeftAbyssDockHost
            width: 280
            height: 540
            visible: false
        }

        AbyssBar {
            id: bar
            anchors.fill: parent
            outputName: win.outputName
            edge: "top"
            editing: editor.visible
            draftPlacements: !Config.ready ? [] : (editor.visible ? editor.draft : null)
            draftOptions: editor.visible ? editor.draftOptions : null
            liquidController: liquid
        }

        // Direct Media probe with controllable synthetic player/text so we test
        // empty, short, very long, and vertical/compact transitions deterministically.
        SharedBar.Media {
            id: mediaProbe
            x: 100
            y: 600
            edgeHostedExpansion: true
            property string mockTitle: ""
            property string mockArtist: ""
            // Keep width bound to implicitWidth just like RowLayout / AbyssBarModule
            width: implicitWidth
            height: implicitHeight
        }

        AbyssEdgeEditor {
            id: editor
            anchors.fill: parent
            outputName: win.outputName
            moduleLayer: bar
            controller: liquid
            externalDockParent: win.useFallbackDock ? null : stageBottomDockHost
            externalLeftDockParent: win.useFallbackDock ? null : stageLeftAbyssDockHost
            externalRightDockParent: win.useFallbackDock ? null : stageRightDockHost
            visible: win.editorOpen
            enabled: win.editorOpen
            editorInteractive: win.editorOpen
        }
        property bool useFallbackDock: false

        DesktopWidgetEditToolbar {
            id: widgetToolbar
            windowContext: widgetWindowContext
            safeBounds: safeBounds
            manager: mockManager
            fallbackParent: safeBounds
            abyssLeftHost: stageLeftWidgetAdapter
        }

        Item {
            id: confirmViewport
            z: 650
            anchors.centerIn: parent
            width: parent.width
            height: parent.height

            AbyssEditDiscardConfirmPopup {
                id: discardConfirmPopup
                anchors.fill: parent
                open: win.editDiscardConfirmOpen
                onConfirmedDiscard: {
                    win.editDiscardConfirmOpen = false
                    GlobalStates.cancelDesktopEditing()
                }
                onCancelled: {
                    win.editDiscardConfirmOpen = false
                    editor.forceActiveFocus()
                }
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(ok, msg): void {
            root.checks++
            if (!ok)
                throw new Error(msg)
        }

        function findObj(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i) {
                const f = findObj(kids[i], name)
                if (f) return f
            }
            return null
        }

        function findAllObjs(item, name, out) {
            if (!item) return
            if (item.objectName === name) out.push(item)
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i)
                findAllObjs(kids[i], name, out)
        }

        function collectClipped(item, out) {
            if (!item || !item.visible || item.opacity <= 0) return
            if (item.truncated === true && typeof item.text === "string" && item.text.length > 0 && item.width > 0)
                out.push(item.text + " (w=" + Math.round(item.width) + ")")
            if (item.clip && (item.width <= 0 || item.height <= 0)) return
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i)
                collectClipped(kids[i], out)
        }

        function enterEditDesktop(): void {
            GlobalStates.startDesktopEditing(win.outputName, "all")
            wait(80)
            if (!editor._draftInitialized)
                editor.begin()
            wait(80)
            check(GlobalStates.desktopEditMode && GlobalStates.abyssEditing && GlobalStates.widgetEditMode,
                "Failed to enter unified Edit Desktop mode")
        }

        function run(): void {
            try {
                tryCompare(Config, "ready", true, 5000)
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": true,
                    "bar.verbose": true,
                    "bar.media.width": 180,
                    "abyss.editStage.enable": true,
                    "abyss.modules.configured": true,
                    "abyss.layoutPresets": [],
                    "abyss.activePresetId": "",
                    "abyss.modules.placements": [
                        { id: "clk", kind: "clock", edge: "top", position: 0.35, enabled: true },
                        { id: "med", kind: "media", edge: "top", position: 0.50, enabled: true, settings: { width: 220 } },
                        { id: "ws", kind: "workspaces", edge: "top", position: 0.65, enabled: true }
                    ]
                })
                GlobalStates.deferredPanelsReady = true
                GlobalStates.desktopEditStageVisualOpen = true
                GlobalStates.stageRightDockVisualExpanded = true
                GlobalStates.stageBottomDockVisualExpanded = true
                wait(160)

                // =============================================================
                // PART 1: Media module fixed width (never shifts neighbors)
                // =============================================================
                const medMod = bar.itemForId("med")
                const clkMod = bar.itemForId("clk")
                const wsMod = bar.itemForId("ws")
                check(!!medMod && !!medMod.feature && !!clkMod && !!wsMod, "Bar modules clk/med/ws must be mounted")
                // Even with NO active MPRIS media ("No media"), width MUST be exact configured 220px
                check(medMod.feature.maxMediaWidth === 220, "Expected media maxMediaWidth=220, got " + medMod.feature.maxMediaWidth)
                check(Math.abs(medMod.feature.implicitWidth - 220) < 0.5,
                    "Media implicitWidth with no track must stay fixed at 220, got " + medMod.feature.implicitWidth)
                check(Math.abs(medMod.naturalSpan - 220) < 0.5,
                    "Media naturalSpan with no track must stay fixed at 220, got " + medMod.naturalSpan)
                check(Math.abs(medMod.width - 220) < 1.5,
                    "Media rendered width on AbyssBar must stay fixed at 220, got " + medMod.width)

                const baseClkX = clkMod.x
                const baseWsX = wsMod.x

                // Verify direct Media probe stays fixed across width configs, huge/short titles, clamping & orientation
                check(Math.abs(mediaProbe.implicitWidth - 180) < 0.5,
                    "Default Media probe width must be 180 (not shrunk to 'No media'), got " + mediaProbe.implicitWidth)
                mediaProbe.moduleSettings = { width: 260 }
                wait(30)
                check(Math.abs(mediaProbe.implicitWidth - 260) < 0.5 && Math.abs(mediaProbe.Layout.preferredWidth - 260) < 0.5
                    && Math.abs(mediaProbe.Layout.minimumWidth - 260) < 0.5 && Math.abs(mediaProbe.Layout.maximumWidth - 260) < 0.5,
                    "Media probe must lock implicitWidth & Layout bounds to 260, got " + mediaProbe.implicitWidth)
                // Simulate long overflowing track title vs 1-char title on AbyssBar's live Media module:
                // width & neighboring module x positions must NOT shift by even 0.5px.
                const findStyledText = (item, matchFn) => {
                    if (!item) return null
                    if (typeof item.text === "string" && matchFn(item.text)) return item
                    const kids = item.children || []
                    for (let i = 0; i < kids.length; ++i) {
                        const hit = findStyledText(kids[i], matchFn)
                        if (hit) return hit
                    }
                    return null
                }
                const liveTitleText = findStyledText(medMod.feature, t => t.indexOf("No media") >= 0)
                check(!!liveTitleText, "Live Media module titleText not found")
                liveTitleText.text = "Super Ultra Long Symphony Track Title Movement IV • Philharmonic Orchestra Extended Edition 2026"
                wait(50)
                check(Math.abs(medMod.feature.implicitWidth - 220) < 0.5 && Math.abs(medMod.width - 220) < 1.5,
                    "Long track title must NOT expand Media module beyond 220px, got " + medMod.width)
                check(Math.abs(clkMod.x - baseClkX) < 0.5 && Math.abs(wsMod.x - baseWsX) < 0.5,
                    "Long track title must NOT push neighboring modules")
                liveTitleText.text = "A"
                wait(50)
                check(Math.abs(medMod.feature.implicitWidth - 220) < 0.5 && Math.abs(medMod.width - 220) < 1.5,
                    "Short track title must NOT shrink Media module below 220px, got " + medMod.width)
                check(Math.abs(clkMod.x - baseClkX) < 0.5 && Math.abs(wsMod.x - baseWsX) < 0.5,
                    "Short track title must NOT pull neighboring modules")
                mediaProbe.moduleSettings = { width: "" }
                wait(20)
                check(Math.abs(mediaProbe.implicitWidth - 180) < 0.5, "Empty string media override must fall back to 180: " + mediaProbe.implicitWidth)
                mediaProbe.moduleSettings = { width: 50 }
                wait(20)
                check(Math.abs(mediaProbe.implicitWidth - 120) < 0.5, "Media probe min clamp 120 failed: " + mediaProbe.implicitWidth)
                mediaProbe.moduleSettings = { width: 999 }
                wait(20)
                check(Math.abs(mediaProbe.implicitWidth - 320) < 0.5, "Media probe max clamp 320 failed: " + mediaProbe.implicitWidth)
                // Vertical rotation remains compact fixed icon width
                mediaProbe.contentRotation = 90
                wait(20)
                check(mediaProbe.implicitWidth < 60 && mediaProbe.implicitWidth > 20,
                    "Vertical media probe should keep compact icon width, got " + mediaProbe.implicitWidth)
                mediaProbe.contentRotation = 0
                mediaProbe.moduleSettings = null
                wait(20)

                // Verify changing global bar.media.width does NOT push clk/ws around when per-module width is 220
                Config.setNestedValue("bar.media.width", 300)
                wait(60)
                check(Math.abs(medMod.width - 220) < 1.5, "Per-module media width 220 must stay locked")
                check(Math.abs(clkMod.x - baseClkX) < 0.5 && Math.abs(wsMod.x - baseWsX) < 0.5,
                    "Neighbors must not shift while media width stays fixed")
                Config.setNestedValue("bar.media.width", 180)
                wait(60)

                // =============================================================
                // PART 2 & 3: Preset Rename & Delete Yes/No Confirmation
                // =============================================================
                enterEditDesktop()
                editor.editorSection = "presets"
                tryVerify(() => {
                    const cards = []
                    findAllObjs(stageBottomDockHost, "abyssPresetCard", cards)
                    return cards.length >= 4 || !!findObj(stageBottomDockHost, "abyssPresetNameInput")
                }, 2000)
                wait(80)

                // Save a custom preset to exercise Rename + Delete Yes/No
                editor.saveCurrentPreset("Original Preset")
                wait(80)
                const savedPreset = editor.availablePresets.find(p => p.name === "Original Preset")
                check(!!savedPreset, "Original Preset must be saved")

                // Find its card in the horizontal presets strip
                function cardForPreset(presetId) {
                    const cards = []
                    findAllObjs(stageBottomDockHost, "abyssPresetCard", cards)
                    return cards.find(c => c.modelData && c.modelData.id === presetId) ?? null
                }

                const origCard = cardForPreset(savedPreset.id)
                check(!!origCard, "Preset card for Original Preset not found")
                const renBtn = findObj(origCard, "abyssPresetRenameButton")
                const updBtn = findObj(origCard, "abyssPresetUpdateButton")
                const delBtn = findObj(origCard, "abyssPresetDeleteButton")
                check(!!renBtn && renBtn.visible && !!updBtn && updBtn.visible && !!delBtn && delBtn.visible,
                    "Preset card must show Rename, Update, and Delete buttons")

                // Zero clipping in normal card state
                const normClipped = []
                collectClipped(origCard, normClipped)
                check(normClipped.length === 0, "Normal preset card clipped: " + normClipped.join("; "))

                // 2A. Click Rename -> inline rename input + Save/Cancel visible, no clipping, Esc cancels rename ONLY
                editor.select("clk")
                wait(20)
                renBtn.clicked()
                wait(60)
                check(editor.renamingPresetId === savedPreset.id, "Clicking Rename must set renamingPresetId")
                const renInput = findObj(origCard, "abyssPresetRenameInput")
                const renSaveBtn = findObj(origCard, "abyssPresetRenameConfirmButton")
                const renCancelBtn = findObj(origCard, "abyssPresetRenameCancelButton")
                check(!!renInput && renInput.visible && !!renSaveBtn && renSaveBtn.visible && !!renCancelBtn && renCancelBtn.visible,
                    "Inline rename controls missing/hidden")
                check(renInput.text === "Original Preset", "Rename input must seed current preset name, got '" + renInput.text + "'")
                const renClipped = []
                collectClipped(origCard, renClipped)
                check(renClipped.length === 0, "Rename preset card clipped: " + renClipped.join("; "))

                // Esc cancels rename WITHOUT clearing module selection or exiting Edit Desktop
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(40)
                check(GlobalStates.desktopEditMode === true && editor.renamingPresetId === "" && editor.selectedId === "clk",
                    "Esc during preset rename must cancel rename ONLY while keeping selection and Edit Desktop open")
                editor.clearSelection()
                wait(20)

                // 2B. Duplicate name rejected cleanly
                renBtn.clicked()
                wait(40)
                check(editor.renameUserPreset(savedPreset.id, "Alis") === false,
                    "Renaming to existing preset name 'Alis' must fail")
                check(editor.feedback.length > 0 && editor.renamingPresetId === savedPreset.id,
                    "Failed duplicate rename must set feedback and keep rename mode open")

                // 2C. Valid rename via Save button updates name & preserves ID + activePresetId
                const liveInput = findObj(cardForPreset(savedPreset.id), "abyssPresetRenameInput")
                check(!!liveInput, "abyssPresetRenameInput missing")
                liveInput.text = "Renamed Flow"
                findObj(cardForPreset(savedPreset.id), "abyssPresetRenameConfirmButton").clicked()
                wait(80)
                check(editor.renamingPresetId === "", "Successful rename must exit rename mode")
                const afterRename = editor.availablePresets.find(p => p.id === savedPreset.id)
                check(!!afterRename && afterRename.name === "Renamed Flow",
                    "Preset was not renamed to 'Renamed Flow'")
                check(editor.activePresetId === savedPreset.id, "Rename must preserve activePresetId")

                // 3A. Click Delete -> MUST NOT delete immediately; MUST show Yes/No buttons
                const renamedCard = cardForPreset(savedPreset.id)
                check(!!renamedCard, "Renamed preset card missing")
                findObj(renamedCard, "abyssPresetDeleteButton").clicked()
                wait(60)
                check(editor.confirmDeletePresetId === savedPreset.id, "Clicking Delete must enter confirmDeletePresetId")
                check(editor.availablePresets.some(p => p.id === savedPreset.id),
                    "Clicking Delete MUST NOT delete the preset before Yes confirmation")
                const delYes = findObj(renamedCard, "abyssPresetDeleteConfirmYesButton")
                const delNo = findObj(renamedCard, "abyssPresetDeleteConfirmNoButton")
                check(!!delYes && delYes.visible && !!delNo && delNo.visible,
                    "Delete confirmation Yes/No buttons missing or hidden")
                const delClipped = []
                collectClipped(renamedCard, delClipped)
                check(delClipped.length === 0, "Delete confirmation preset card clipped: " + delClipped.join("; "))

                // 3B. Clicking No keeps the preset and exits delete confirmation
                delNo.clicked()
                wait(40)
                check(editor.confirmDeletePresetId === "", "Clicking No must clear confirmDeletePresetId")
                check(editor.availablePresets.some(p => p.id === savedPreset.id),
                    "Clicking No must keep the preset")

                // 3C. Pressing Esc during delete confirmation cancels confirmation ONLY (keeps preset & selection)
                editor.select("clk")
                wait(20)
                findObj(cardForPreset(savedPreset.id), "abyssPresetDeleteButton").clicked()
                wait(40)
                check(editor.confirmDeletePresetId === savedPreset.id, "Delete confirm did not re-open")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(40)
                check(GlobalStates.desktopEditMode === true && editor.confirmDeletePresetId === "" && editor.selectedId === "clk"
                    && editor.availablePresets.some(p => p.id === savedPreset.id),
                    "Esc during delete confirm must cancel confirm ONLY and keep preset & selection")
                editor.clearSelection()
                wait(20)

                // 3D. Mutual exclusivity: Delete confirm -> click Rename cancels Delete confirm; vice versa
                findObj(cardForPreset(savedPreset.id), "abyssPresetDeleteButton").clicked()
                wait(30)
                editor.beginRenamePreset(savedPreset.id)
                wait(30)
                check(editor.confirmDeletePresetId === "" && editor.renamingPresetId === savedPreset.id,
                    "Starting rename must clear confirmDeletePresetId")
                editor.requestDeleteUserPreset(savedPreset.id)
                wait(30)
                check(editor.renamingPresetId === "" && editor.confirmDeletePresetId === savedPreset.id,
                    "Starting delete confirm must clear renamingPresetId")

                // 3E. Clicking Yes actually deletes the preset
                findObj(cardForPreset(savedPreset.id), "abyssPresetDeleteConfirmYesButton").clicked()
                wait(80)
                check(editor.confirmDeletePresetId === "", "Confirming Yes must clear confirmDeletePresetId")
                check(!editor.availablePresets.some(p => p.id === savedPreset.id),
                    "Confirming Yes must delete the preset")

                // Clean exit with no unsaved layout edits -> must exit immediately without confirm popup
                check(win.hasUnsavedDesktopEdits() === false,
                    "Preset save/rename/delete without layout edits must NOT trigger unsaved edits")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(60)
                check(GlobalStates.desktopEditMode === false && win.editDiscardConfirmOpen === false,
                    "Esc with zero unsaved edits must exit Edit Desktop immediately without confirmation popup")

                // =============================================================
                // PART 4: Unsaved Edit Desktop Escape Confirmation Popup
                // =============================================================
                // 4A. Unsaved module edit -> 1st Esc clears selection, 2nd Esc opens Confirmation Popup
                enterEditDesktop()
                editor.select("med")
                wait(30)
                editor.setModuleSetting("media", "width", 280)
                wait(60)
                check(editor.hasUnsavedChanges() === true && win.hasUnsavedDesktopEdits() === true,
                    "Editing media width must mark hasUnsavedChanges=true")

                // 1st Esc clears selection ONLY (popup NOT open)
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(40)
                check(GlobalStates.desktopEditMode === true && !editor.hasSelection && win.editDiscardConfirmOpen === false,
                    "1st Esc with selection must clear selection before showing discard popup")

                // 2nd Esc opens Confirmation Popup (stays in Edit Desktop!)
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(60)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === true && discardConfirmPopup.open === true,
                    "2nd Esc with unsaved edits must open Confirmation Popup and stay in Edit Desktop")

                // Verify underlined first letters & default selection = No
                const yesLbl = findObj(discardConfirmPopup, "editDiscardConfirmYesLabel")
                const noLbl = findObj(discardConfirmPopup, "editDiscardConfirmNoLabel")
                const yesBtn = findObj(discardConfirmPopup, "editDiscardConfirmYesButton")
                const noBtn = findObj(discardConfirmPopup, "editDiscardConfirmNoButton")
                check(!!yesLbl && yesLbl.text === "<u>Y</u>es" && yesLbl.textFormat === Text.StyledText,
                    "Yes label must have underlined 'Y' via StyledText, got " + yesLbl?.text)
                check(!!noLbl && noLbl.text === "<u>N</u>o" && noLbl.textFormat === Text.StyledText,
                    "No label must have underlined 'N' via StyledText, got " + noLbl?.text)
                check(discardConfirmPopup.selectedChoice === "no" && noBtn.toggled === true && yesBtn.toggled === false,
                    "Default selection MUST be 'no'")

                // Boundary width check on confirmation popup (narrow 360px & default 1280px)
                const confirmCard = findObj(discardConfirmPopup, "editDiscardConfirmCard")
                check(!!confirmCard, "editDiscardConfirmCard missing")
                for (const vw of [360, 1280]) {
                    confirmViewport.width = vw
                    wait(30)
                    const cClipped = []
                    collectClipped(confirmCard, cClipped)
                    check(cClipped.length === 0, "Discard confirm card clipped at w=" + vw + ": " + cClipped.join("; "))
                    check(confirmCard.width <= vw - 32 + 1, "Discard confirm card overflows viewport w=" + vw + " cardW=" + confirmCard.width)
                }
                confirmViewport.width = win.width

                // 4B. Pressing Enter on default No returns to Edit Desktop with edits preserved
                discardConfirmPopup.forceActiveFocus()
                wait(30)
                keyClick(Qt.Key_Return)
                wait(60)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === false,
                    "Enter on default No must close popup and return to Edit Desktop")
                check(editor.draft.find(p => p.id === "med")?.settings?.width === 280,
                    "Returning via Enter(No) must preserve unsaved edits")

                // 4C. Re-open popup -> pressing 'n' returns to Edit Desktop
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(50)
                check(win.editDiscardConfirmOpen === true, "Popup should reopen on Esc")
                discardConfirmPopup.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_N)
                wait(60)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === false,
                    "Pressing 'n' must close popup and stay in Edit Desktop")

                // 4D. Re-open popup -> pressing Esc dismisses popup and stays in Edit Desktop
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(50)
                check(win.editDiscardConfirmOpen === true, "Popup should reopen on Esc")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(50)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === false,
                    "Pressing Esc while popup open must dismiss popup and stay in Edit Desktop")

                // 4E. Re-open popup -> Left/Tab switches selection to Yes -> Enter discards & exits
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(50)
                check(win.editDiscardConfirmOpen === true && discardConfirmPopup.selectedChoice === "no",
                    "Reopened popup must always reset default selection back to 'no'")
                discardConfirmPopup.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_Left)
                wait(30)
                check(discardConfirmPopup.selectedChoice === "yes" && yesBtn.toggled === true && noBtn.toggled === false,
                    "Arrow key must switch selection to 'yes'")
                keyClick(Qt.Key_Return)
                wait(80)
                check(GlobalStates.desktopEditMode === false && win.editDiscardConfirmOpen === false,
                    "Enter when 'yes' selected must discard & exit Edit Desktop")
                const savedAfterDiscard = AbyssLayout.resolve(Config.options?.abyss?.modules, win.outputName, [])
                check(savedAfterDiscard.find(p => p.id === "med")?.settings?.width === 220,
                    "Discarding via Yes must NOT commit width=280 to Config")

                // 4F. Re-enter -> edit -> Esc -> press 'y' immediately discards & exits
                enterEditDesktop()
                editor.select("med")
                wait(20)
                editor.setModuleSetting("media", "width", 310)
                wait(40)
                GlobalStates.handleDesktopEditEscape(win.outputName) // clear selection
                wait(30)
                GlobalStates.handleDesktopEditEscape(win.outputName) // open confirm
                wait(50)
                check(win.editDiscardConfirmOpen === true, "Popup must open on Esc after media edit")
                discardConfirmPopup.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_Y)
                wait(80)
                check(GlobalStates.desktopEditMode === false && win.editDiscardConfirmOpen === false,
                    "Pressing 'y' must discard & exit Edit Desktop immediately")
                check(AbyssLayout.resolve(Config.options?.abyss?.modules, win.outputName, []).find(p => p.id === "med")?.settings?.width === 220,
                    "Pressing 'y' must leave saved config unchanged")

                // 4G. Edit then Undo back to initial state -> Esc exits immediately without popup
                enterEditDesktop()
                editor.select("med")
                wait(20)
                editor.setModuleSetting("media", "width", 270)
                wait(40)
                check(editor.hasUnsavedChanges() === true, "Expected unsaved changes before Undo")
                editor.undo()
                wait(50)
                check(editor.hasUnsavedChanges() === false && win.hasUnsavedDesktopEdits() === false,
                    "Undoing back to initial state must clear hasUnsavedChanges")
                GlobalStates.handleDesktopEditEscape(win.outputName) // clear selection
                wait(30)
                GlobalStates.handleDesktopEditEscape(win.outputName) // exit directly
                wait(50)
                check(GlobalStates.desktopEditMode === false && win.editDiscardConfirmOpen === false,
                    "Esc after Undo back to clean state must exit immediately without popup")

                // 4H. Desktop widget edit ONLY -> Esc opens Confirmation Popup -> 'y' rolls back widget edit
                enterEditDesktop()
                const origClockX = Number(Config.options?.background?.widgets?.clock?.x ?? 100)
                Config.setNestedValue("background.widgets.clock.x", origClockX + 75)
                wait(50)
                check(GlobalStates.hasUnsavedWidgetEdits() === true && win.hasUnsavedDesktopEdits() === true,
                    "Widget edit must mark hasUnsavedWidgetEdits=true")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(50)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === true,
                    "Esc with unsaved widget edit must open Confirmation Popup")
                // Clicking No button returns to Edit Desktop
                findObj(discardConfirmPopup, "editDiscardConfirmNoButton").clicked()
                wait(50)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === false,
                    "Clicking No button must stay in Edit Desktop")
                // Re-open popup and ensure Enter on AbyssEdgeEditor cannot commit while confirm is open
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(50)
                check(win.editDiscardConfirmOpen === true && GlobalStates.desktopEditDiscardConfirmOpen === true,
                    "GlobalStates.desktopEditDiscardConfirmOpen must mirror popup state")
                editor.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_Return)
                wait(40)
                check(GlobalStates.desktopEditMode === true && win.editDiscardConfirmOpen === true,
                    "Enter on editor while discard confirm is open must NOT commit/exit Edit Desktop")
                // Press 'y' on popup -> discards & rolls back widget edit
                discardConfirmPopup.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_Y)
                wait(80)
                check(GlobalStates.desktopEditMode === false && win.editDiscardConfirmOpen === false,
                    "Pressing 'y' after widget edit must exit Edit Desktop")
                check(Number(Config.options?.background?.widgets?.clock?.x ?? -1) === origClockX,
                    "Confirming discard must roll back desktop widget edit")

                // 4I. Compact fallback presets bar (non-horizontal) Rename & Delete Yes/No confirmation
                win.useFallbackDock = true
                enterEditDesktop()
                editor.toolbarEdge = "left"
                wait(80)
                check(editor.useHorizontalDock === false, "Side toolbar must enter compact fallback preset mode")
                editor.saveCurrentPreset("Fallback Preset")
                wait(60)
                const fbPreset = editor.availablePresets.find(p => p.name === "Fallback Preset")
                check(!!fbPreset, "Fallback Preset must be saved")
                const fbPane = findObj(editor, "abyssPresetsDockPane")
                check(!!fbPane, "Fallback abyssPresetsDockPane missing")
                const fbRenBtn = findObj(fbPane, "abyssPresetRenameButton")
                const fbDelBtn = findObj(fbPane, "abyssPresetDeleteButton")
                check(!!fbRenBtn && fbRenBtn.visible && !!fbDelBtn && fbDelBtn.visible,
                    "Fallback presets bar must expose Rename & Delete buttons")
                fbRenBtn.clicked()
                wait(50)
                const fbRenInput = findObj(fbPane, "abyssPresetRenameInput")
                const fbRenSave = findObj(fbPane, "abyssPresetRenameConfirmButton")
                check(!!fbRenInput && fbRenInput.visible && !!fbRenSave && fbRenSave.visible,
                    "Fallback inline rename input/save missing")
                fbRenInput.text = "Fallback Renamed"
                fbRenSave.clicked()
                wait(60)
                check(editor.availablePresets.some(p => p.id === fbPreset.id && p.name === "Fallback Renamed"),
                    "Fallback preset rename failed")
                fbDelBtn.clicked()
                wait(50)
                const fbDelYes = findObj(fbPane, "abyssPresetDeleteConfirmYesButton")
                const fbDelNo = findObj(fbPane, "abyssPresetDeleteConfirmNoButton")
                check(!!fbDelYes && fbDelYes.visible && !!fbDelNo && fbDelNo.visible,
                    "Fallback delete confirmation Yes/No buttons missing")
                fbDelNo.clicked()
                wait(40)
                check(editor.availablePresets.some(p => p.id === fbPreset.id), "Fallback delete No must keep preset")
                fbDelBtn.clicked()
                wait(40)
                findObj(fbPane, "abyssPresetDeleteConfirmYesButton").clicked()
                wait(60)
                check(!editor.availablePresets.some(p => p.id === fbPreset.id), "Fallback delete Yes must remove preset")
                GlobalStates.cancelDesktopEditing()
                wait(50)
                win.useFallbackDock = false

                console.info("MEDIA_PRESETS_ESCAPE_CONFIRM_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("MEDIA_PRESETS_ESCAPE_CONFIRM_FAIL:", err.message, err.stack)
                Qt.exit(1)
            }
        }
    }

    Timer {
        id: startTimer
        interval: 120
        running: true
        repeat: false
        onTriggered: {
            if (!Config.ready || !Persistent.ready) {
                startTimer.restart()
                return
            }
            Qt.callLater(tc.run)
        }
    }
}
'''


def verify_runtime() -> None:
    if shutil.which("qs") is None:
        print("SKIP: Quickshell unavailable")
        return
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-media-presets-confirm-") as tmp:
        folder = Path(tmp)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML, encoding="utf-8")

        conf = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        conf["panelFamily"] = "abyss"
        conf.setdefault("weather", {})["enable"] = False
        conf.setdefault("abyss", {}).setdefault("companion", {})["enabled"] = False
        for sub in ("alis-framework/alis", "alis", "illogical-impulse"):
            p = folder / "config" / sub / "config.json"
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(json.dumps(conf), encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if not env or env.get("QT_QPA_PLATFORM") != "wayland":
                raise RuntimeError("private_wayland failed to start virtual compositor")
            env["QT_QUICK_BACKEND"] = "software"
            res = run_qs(folder, env, timeout=75)

        out = (res.stdout or "") + "\n" + (res.stderr or "")
        bad = (
            "MEDIA_PRESETS_ESCAPE_CONFIRM_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "is not a type",
        )
        if res.returncode != 0 or "MEDIA_PRESETS_ESCAPE_CONFIRM_PASS" not in out or any(t in out for t in bad):
            sys.stderr.write(out)
            raise SystemExit(1)
        for line in out.splitlines():
            if "MEDIA_PRESETS_ESCAPE_CONFIRM_PASS" in line:
                print(line.strip())


def _write_solid_png(path: Path, w: int, h: int, rgb: bytes) -> None:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + rgb * w for _ in range(h))
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 1))
        + chunk(b"IEND", b"")
    )


LIVE_PERIMETER_QML = r'''//@ pragma ShellId alis-live-perimeter-confirm-test
import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import qs
import qs.modules.common
import qs.modules.background
import qs.modules.abyss
import qs.modules.abyss.looks
import qs.services

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false
    Background { id: background }
    AbyssPerimeter { id: perimeter }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(ok, msg): void {
            root.checks++
            if (!ok)
                throw new Error(msg)
        }

        function findByObjectName(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                const found = findByObjectName(kids[i], name)
                if (found) return found
            }
            return null
        }

        function relLum(c) {
            const lin = v => v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
            return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b)
        }

        function contrast(c1, c2) {
            const l1 = relLum(c1), l2 = relLum(c2)
            return (Math.max(l1, l2) + 0.05) / (Math.min(l1, l2) + 0.05)
        }

        function run(): void {
            try {
                tryCompare(Config, "ready", true, 5000)
                GlobalStates.deferredPanelsReady = true

                const bgVariants = qtest_results.findChild(background, "desktopBackgroundOutputs")
                tryVerify(() => bgVariants?.instances?.length > 0, 5000)
                const bgWin = bgVariants.instances[0]
                const outName = bgWin.screenName

                tryVerify(() => DesktopEditStage.hosted(outName), 5000)
                tryVerify(() => (perimeter.outputHosts?.length ?? 0) > 0, 5000)
                let perimWin = null
                for (let i = 0; i < perimeter.outputHosts.length; ++i) {
                    if (perimeter.outputHosts[i]?.outputName === outName) {
                        perimWin = perimeter.outputHosts[i]
                        break
                    }
                }
                check(perimWin !== null && bgWin !== null, "Live AbyssPerimeter & Background must mount")

                // 1. Live AbyssPerimeter auto-focus + real Enter/Esc/Left/Right/y WITHOUT manual forceActiveFocus
                GlobalStates.startDesktopEditing(outName, "all")
                tryVerify(() => GlobalStates.desktopEditMode && GlobalStates.abyssEditing && GlobalStates.widgetEditMode, 4000)
                tryVerify(() => perimWin.editCard.p > 0.99, 5000)
                tryVerify(() => perimWin.edgeEditor !== null && perimWin.edgeEditor.visible && perimWin.edgeEditor._draftInitialized, 5000)
                const editor = perimWin.edgeEditor
                const confirmPopup = findByObjectName(perimWin.contentItem, "abyssEditDiscardConfirmPopup")
                check(confirmPopup !== null, "abyssEditDiscardConfirmPopup must mount inside real AbyssPerimeter")

                const medPl = editor.draft.find(p => p.kind === "media")
                check(!!medPl, "Media module must exist in default draft")
                editor.select(medPl.id)
                wait(40)
                editor.setModuleSetting("media", "width", 270)
                wait(40)
                editor.clearSelection()
                wait(40)
                // First Esc after clearing selection restores auto-collapsed Edit Desktop docks
                perimWin.handleDesktopEditEscape()
                wait(60)
                check(GlobalStates.desktopEditFocusedDock === "" && perimWin.editDiscardConfirmOpen === false,
                    "First Esc after clearing module selection must restore collapsed docks cleanly")
                // Second Esc with unsaved edit opens & auto-focuses discard confirm popup
                perimWin.handleDesktopEditEscape()
                wait(100)
                check(perimWin.editDiscardConfirmOpen === true && confirmPopup.open === true,
                    "Live AbyssPerimeter Esc with unsaved edit must open discard confirm popup")
                check(perimWin.presentedBodyHostForItem(perimWin.activeWindowFocusItem) === confirmPopup,
                    "Discard confirm popup must receive active focus automatically")

                // Enter returns to Edit Desktop with edits preserved (NO manual forceActiveFocus!)
                keyClick(Qt.Key_Return)
                wait(100)
                check(GlobalStates.desktopEditMode === true && perimWin.editDiscardConfirmOpen === false,
                    "Real Return on default No must close popup and stay in Edit Desktop")

                // Real Esc reopens popup; directional arrows select Yes/No; real 'y' discards & exits
                keyClick(Qt.Key_Escape)
                wait(100)
                check(perimWin.editDiscardConfirmOpen === true, "Real Esc must reopen discard confirm popup")
                keyClick(Qt.Key_Left)
                wait(20)
                check(confirmPopup.selectedChoice === "yes", "Left arrow must select 'yes'")
                keyClick(Qt.Key_Left)
                wait(20)
                check(confirmPopup.selectedChoice === "yes", "Repeated Left arrow must keep 'yes' (directional)")
                keyClick(Qt.Key_Right)
                wait(20)
                check(confirmPopup.selectedChoice === "no", "Right arrow must select 'no'")
                keyClick(Qt.Key_Y)
                wait(100)
                check(GlobalStates.desktopEditMode === false && perimWin.editDiscardConfirmOpen === false,
                    "Real 'y' must discard & exit Edit Desktop")

                // 2. Background widget edit drops Background keyboardFocus to None while confirm popup open;
                //    Ctrl+Y / Ctrl+Space / auto-repeat are ignored; 'n' returns safely.
                GlobalStates.startDesktopEditing(outName, "all")
                tryVerify(() => GlobalStates.desktopEditMode && perimWin.edgeEditor && perimWin.edgeEditor._draftInitialized, 5000)
                wait(100)
                const origClockX = Number(Config.options?.background?.widgets?.clock?.x ?? 100)
                Config.setNestedValue("background.widgets.clock.x", origClockX + 80)
                wait(60)
                GlobalStates.handleDesktopEditEscape(outName)
                wait(100)
                check(perimWin.editDiscardConfirmOpen === true, "Widget edit must trigger discard confirm on Esc")
                check(bgWin.WlrLayershell.keyboardFocus === WlrKeyboardFocus.None,
                    "Background must drop WlrKeyboardFocus to None while discard confirm popup is open")
                keyClick(Qt.Key_Y, Qt.ControlModifier)
                wait(40)
                keyClick(Qt.Key_Space, Qt.ControlModifier)
                wait(40)
                const autoRepEvt = ({ key: Qt.Key_Escape, modifiers: Qt.NoModifier, text: "", isAutoRepeat: true, accepted: false })
                confirmPopup.handleKeyEvent(autoRepEvt)
                check(perimWin.editDiscardConfirmOpen === true && GlobalStates.desktopEditMode === true && autoRepEvt.accepted === true,
                    "Ctrl+Y, Ctrl+Space, and auto-repeat keys must not close or discard popup")
                keyClick(Qt.Key_N)
                wait(80)
                check(perimWin.editDiscardConfirmOpen === false && GlobalStates.desktopEditMode === true,
                    "Real 'n' must return to Edit Desktop")

                // 3. Live AbyssWallpaperContent: targetMonitor, file:// normalization, empty-initial pick, Esc -> confirm -> rollback
                tryVerify(() => findByObjectName(perimWin.contentItem, "wallpaperLauncherContent") !== null, 4000)
                const wpContent = findByObjectName(perimWin.contentItem, "wallpaperLauncherContent")
                check(wpContent.targetMonitor === outName, "AbyssWallpaperContent.targetMonitor must equal outputName")
                const savedWp = wpContent.initialWallpaperPath
                wpContent.initialWallpaperPath = "__WP_SAME__"
                Config.setNestedValue("background.wallpaperPath", "file://__WP_SAME__")
                wait(40)
                check(wpContent.hasUnsavedChanges() === false, "file:// prefix difference must not false-positive hasUnsavedChanges")
                wpContent.initialWallpaperPath = ""
                wpContent._userPickedWallpaper = true
                Config.setNestedValue("background.wallpaperPath", "__WP_NEW__")
                wait(40)
                check(wpContent.hasUnsavedChanges() === true, "Picking wallpaper from empty initial path must mark unsaved")
                wpContent.initialWallpaperPath = savedWp
                wpContent._userPickedWallpaper = true
                Config.setNestedValue("background.wallpaperPath", "__WP_CHANGED__")
                wait(40)
                wpContent.forceActiveFocus()
                wait(30)
                keyClick(Qt.Key_Escape)
                wait(100)
                check(perimWin.editDiscardConfirmOpen === true
                    && perimWin.presentedBodyHostForItem(perimWin.activeWindowFocusItem) === confirmPopup,
                    "Esc while AbyssWallpaperContent focused must open & focus discard confirm popup")
                keyClick(Qt.Key_N)
                wait(80)
                Config.setNestedValue("background.wallpaperPath", savedWp)
                wpContent._userPickedWallpaper = false
                wait(40)

                // 4. applyPreset clears delete confirmation; Enter during delete confirmation does NOT exit Edit Desktop
                perimWin.edgeEditor.editorSection = "presets"
                wait(100)
                perimWin.edgeEditor.saveCurrentPreset("LiveProbeA")
                perimWin.edgeEditor.saveCurrentPreset("LiveProbeB")
                wait(80)
                const pA = perimWin.edgeEditor.availablePresets.find(p => p.name === "LiveProbeA")
                const pB = perimWin.edgeEditor.availablePresets.find(p => p.name === "LiveProbeB")
                check(!!pA && !!pB, "LiveProbeA and LiveProbeB must save")
                perimWin.edgeEditor.requestDeleteUserPreset(pA.id)
                wait(40)
                perimWin.edgeEditor.applyPreset(pB)
                wait(40)
                check(perimWin.edgeEditor.confirmDeletePresetId === "",
                    "applyPreset must clear active confirmDeletePresetId")
                perimWin.edgeEditor.requestDeleteUserPreset(pA.id)
                wait(40)
                perimWin.edgeEditor.forceActiveFocus()
                wait(20)
                keyClick(Qt.Key_Return)
                wait(80)
                check(GlobalStates.desktopEditMode === true && perimWin.edgeEditor.confirmDeletePresetId === pA.id,
                    "Enter during preset delete confirmation must not commit/exit Edit Desktop")
                perimWin.edgeEditor.deleteUserPreset(pA.id)
                perimWin.edgeEditor.deleteUserPreset(pB.id)
                wait(40)

                // 5. Button WCAG >= 5.0 contrast & triggerEscape priority
                perimWin.openEditDiscardConfirm()
                wait(60)
                const yesBtn = findByObjectName(confirmPopup, "editDiscardConfirmYesButton")
                const noBtn = findByObjectName(confirmPopup, "editDiscardConfirmNoButton")
                const yesLbl = findByObjectName(confirmPopup, "editDiscardConfirmYesLabel")
                const noLbl = findByObjectName(confirmPopup, "editDiscardConfirmNoLabel")
                confirmPopup.selectedChoice = "no"
                wait(20)
                const cNoSel = contrast(noBtn.colBackgroundToggled, noLbl.color)
                const cYesUnsel = contrast(yesBtn.colBackground, yesLbl.color)
                confirmPopup.selectedChoice = "yes"
                wait(20)
                const cYesSel = contrast(yesBtn.colBackgroundToggled, yesLbl.color)
                const cNoUnsel = contrast(noBtn.colBackground, noLbl.color)
                check(cNoSel >= 5.0 && cYesUnsel >= 5.0 && cYesSel >= 5.0 && cNoUnsel >= 5.0,
                    "Discard confirm buttons must achieve WCAG >= 5.0 contrast: "
                    + "noSel=" + cNoSel.toFixed(2) + " yesUnsel=" + cYesUnsel.toFixed(2)
                    + " yesSel=" + cYesSel.toFixed(2) + " noUnsel=" + cNoUnsel.toFixed(2))
                const fallback = findByObjectName(perimWin.contentItem, "perimeterEscapeFallback")
                check(fallback !== null, "perimeterEscapeFallback must exist")
                fallback.triggerEscape()
                wait(60)
                check(perimWin.editDiscardConfirmOpen === false, "triggerEscape must dismiss confirm popup first")

                GlobalStates.cancelDesktopEditing()
                wait(60)
                check(Number(Config.options?.background?.widgets?.clock?.x ?? -1) === origClockX,
                    "Final cancel must roll back widget edit")

                console.info("LIVE_PERIMETER_CONFIRM_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("LIVE_PERIMETER_CONFIRM_FAIL:", err.message, err.stack)
                Qt.exit(1)
            }
        }
    }

    Timer {
        id: startTimer
        interval: 200
        running: true
        repeat: false
        onTriggered: {
            if (!Config.ready || !Persistent.ready) {
                startTimer.restart()
                return
            }
            Qt.callLater(tc.run)
        }
    }
}
'''


def verify_live_perimeter_runtime() -> None:
    if shutil.which("qs") is None:
        print("SKIP: Quickshell unavailable")
        return
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-live-perimeter-confirm-") as tmp:
        folder = Path(tmp)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        wp = folder / "wallpaper.png"
        wp_same = folder / "test-wall-same.png"
        wp_new = folder / "test-wall-new.png"
        wp_changed = folder / "test-wall-changed.png"
        _write_solid_png(wp, 1600, 900, b"\x16\x26\x34")
        _write_solid_png(wp_same, 64, 64, b"\x22\x33\x44")
        _write_solid_png(wp_new, 64, 64, b"\x33\x44\x55")
        _write_solid_png(wp_changed, 64, 64, b"\x44\x55\x66")
        live_qml = (
            LIVE_PERIMETER_QML
            .replace("__WP_SAME__", str(wp_same))
            .replace("__WP_NEW__", str(wp_new))
            .replace("__WP_CHANGED__", str(wp_changed))
        )
        (folder / "shell.qml").write_text(live_qml, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if not env or env.get("QT_QPA_PLATFORM") != "wayland":
                raise RuntimeError("private_wayland failed to start virtual compositor")
            conf = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            conf["panelFamily"] = "abyss"
            conf.setdefault("performance", {})["reduceAnimations"] = True
            conf.setdefault("performance", {})["keepPanelsWarm"] = True
            conf.setdefault("weather", {})["enable"] = False
            conf.setdefault("abyss", {}).setdefault("companion", {})["enabled"] = False
            conf["background"]["wallpaperPath"] = str(wp)
            conf["background"]["effects"]["enableBlur"] = False
            for sub in ("alis-framework/alis", "alis", "illogical-impulse"):
                p = folder / "config" / sub / "config.json"
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(json.dumps(conf), encoding="utf-8")
            env.update(
                QSG_RHI_BACKEND="opengl",
                QT_QUICK_CONTROLS_STYLE="Basic",
                QT_QPA_PLATFORMTHEME="generic",
            )
            res = run_qs(folder, env, timeout=75)

        out = (res.stdout or "") + "\n" + (res.stderr or "")
        bad = (
            "LIVE_PERIMETER_CONFIRM_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "Cannot open:",
            "is not a type",
        )
        if res.returncode != 0 or "LIVE_PERIMETER_CONFIRM_PASS" not in out or any(t in out for t in bad):
            sys.stderr.write(out)
            raise SystemExit(1)
        for line in out.splitlines():
            if "LIVE_PERIMETER_CONFIRM_PASS" in line:
                print(line.strip())


def main() -> int:
    verify_static_and_js()
    verify_runtime()
    verify_live_perimeter_runtime()
    return 0


if __name__ == "__main__":
    if os.environ.get("ALIS_SILENT_TEST_MODE") != "1":
        raise SystemExit(subprocess.call([
            sys.executable,
            str(Path(__file__).resolve().parent / "native_test_session.py"),
            "--", sys.executable, __file__, *sys.argv[1:],
        ]))
    raise SystemExit(main())
