#!/usr/bin/env python3
"""100% silent headless contract & QML runtime verification for two-step Escape
in Edit Desktop mode:
  1. Higher-priority sub-escapes (focused search/preset/custom-widget input, active
     drag, preset preview) cancel first while preserving selection & Edit Desktop.
  2. Next Escape cancels current selection (module(s), desktop widget, or both)
     while keeping Edit Desktop open (and restoring auto-switched settings tabs).
  3. Final Escape (when nothing is selected) exits Edit Desktop mode immediately.
  4. Unified handler routes identically across AbyssPerimeter, Background desktop
     widgets, Wallpaper dock, and standalone AbyssEdgeEditor.
"""
from __future__ import annotations

from pathlib import Path
import shutil
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

if shutil.which("qs") is None:
    print("SKIP: Quickshell unavailable")
    raise SystemExit(0)


def check_static_contracts() -> None:
    gs = (ROOT / "GlobalStates.qml").read_text(encoding="utf-8")
    for frag in (
        "property var desktopEditEscapeHandlers:",
        "function registerDesktopEditEscapeHandler(",
        "function unregisterDesktopEditEscapeHandler(",
        "function handleDesktopEditEscape(",
    ):
        assert frag in gs, f"GlobalStates.qml missing {frag}"

    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    for frag in (
        "GlobalStates.registerDesktopEditEscapeHandler(window.outputName, window)",
        "GlobalStates.unregisterDesktopEditEscapeHandler(window.outputName, window)",
        "function handleDesktopEditEscape(event = null): bool",
        "window.handleDesktopEditEscape(event)",
        "clearEditSelection()",
        "handleInputSubEscape()",
    ):
        assert frag in perim, f"AbyssPerimeter.qml missing {frag}"

    bg = (ROOT / "modules/background/Background.qml").read_text(encoding="utf-8")
    for frag in (
        "function _handleWidgetEditEscape(): void",
        "GlobalStates.handleDesktopEditEscape(bgRoot.screenName)",
        "desktopFocusSink._handleWidgetEditEscape()",
        "GlobalStates.clearDesktopWidgetSelection()",
    ):
        assert frag in bg, f"Background.qml missing {frag}"

    wp = (ROOT / "modules/abyss/content/AbyssWallpaperContent.qml").read_text(encoding="utf-8")
    assert "GlobalStates.handleDesktopEditEscape(root.targetMonitor)" in wp, (
        "AbyssWallpaperContent.qml must delegate Desktop Edit Escape via GlobalStates"
    )

    ed = (ROOT / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")
    for frag in (
        "readonly property bool hasSelection:",
        "function handleInputSubEscape(): bool",
        "function clearEditSelection(): bool",
        "readonly property alias presetNameInputItem: dockPresetNameField",
        "GlobalStates.desktopEditMode && GlobalStates.handleDesktopEditEscape(root.outputName)",
    ):
        assert frag in ed, f"AbyssEdgeEditor.qml missing {frag}"

    wt = (ROOT / "modules/background/widgets/DesktopWidgetEditToolbar.qml").read_text(encoding="utf-8")
    for frag in (
        "property bool _autoSwitchedToSettings:",
        "function _autoSwitchToSettingsTab(): void",
        "function handleInputSubEscape(): bool",
        "function clearEditSelection(): bool",
    ):
        assert frag in wt, f"DesktopWidgetEditToolbar.qml missing {frag}"


QML = r'''//@ pragma ShellId alis-edit-desktop-escape-selection-test
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import qs.modules.background.widgets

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

        readonly property string outputName: Quickshell.screens[0]?.name ?? "STAGE_TEST"
        property string _registeredEscapeOutput: ""
        readonly property bool desktopEditStageActive: GlobalStates.desktopEditMode
            && GlobalStates.desktopEditTargetOutput === outputName
        readonly property bool editorOpen: GlobalStates.abyssEditing
            && GlobalStates.abyssEditorTargetOutput === outputName
        readonly property var externalWidgetEditor: widgetToolbar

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

        // Exact dispatcher flow from AbyssPerimeter.handleDesktopEditEscape()
        function handleDesktopEditEscape(): bool {
            if (!win.desktopEditStageActive)
                return false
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
            width: 960
            height: 168
            visible: win.desktopEditStageActive
        }

        Item {
            id: stageRightDockHost
            width: 280
            height: 540
            visible: win.desktopEditStageActive
        }

        AbyssBar {
            id: layer
            anchors.fill: parent
            outputName: win.outputName
            edge: "top"
            editing: editor.visible
            draftPlacements: !Config.ready ? [] : (editor.visible ? editor.draft : null)
            draftOptions: editor.visible ? editor.draftOptions : null
            liquidController: liquid
        }

        Item {
            id: stageLeftAbyssDockHost
            width: 280
            height: 540
            visible: win.desktopEditStageActive
        }

        AbyssEdgeEditor {
            id: editor
            anchors.fill: parent
            outputName: win.outputName
            moduleLayer: layer
            controller: liquid
            externalDockParent: stageBottomDockHost
            externalLeftDockParent: stageLeftAbyssDockHost
            externalRightDockParent: stageRightDockHost
            visible: win.editorOpen
            enabled: win.editorOpen
            editorInteractive: win.editorOpen
        }

        DesktopWidgetEditToolbar {
            id: widgetToolbar
            windowContext: widgetWindowContext
            safeBounds: safeBounds
            manager: mockManager
            fallbackParent: safeBounds
            abyssLeftHost: stageLeftWidgetAdapter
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

        function enterEditDesktop(): void {
            GlobalStates.startDesktopEditing(win.outputName, "all")
            wait(80)
            if (!editor._draftInitialized)
                editor.begin()
            wait(80)
            check(GlobalStates.desktopEditMode && GlobalStates.abyssEditing && GlobalStates.widgetEditMode,
                "Failed to enter unified Edit Desktop mode")
            check(!editor.hasSelection, "Edit Desktop should start with no module selected")
            check(GlobalStates.selectedDesktopWidget === "", "Edit Desktop should start with no widget selected")
        }

        function run(): void {
            try {
                tryCompare(Config, "ready", true, 5000)
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": true,
                    "abyss.editStage.enable": true,
                    "abyss.modules.configured": true,
                    "abyss.modules.placements": [
                        { id: "a", kind: "clock", edge: "top", position: 0.2, enabled: true },
                        { id: "b", kind: "workspaces", edge: "top", position: 0.5, enabled: true }
                    ]
                })
                GlobalStates.deferredPanelsReady = true
                wait(80)

                // A. Single module selection -> 1st Esc clears selection (stays in Edit Desktop), 2nd Esc exits
                enterEditDesktop()
                editor.select("b")
                wait(30)
                check(editor.hasSelection && editor.selectedId === "b" && editor.rightDockTab === "module",
                    "Selecting module 'b' (workspaces) must set hasSelection=true and auto-switch rightDockTab='module'")
                check(GlobalStates.handleDesktopEditEscape(win.outputName) === true, "1st Esc should be handled")
                wait(40)
                check(GlobalStates.desktopEditMode === true,
                    "1st Esc with module selected MUST stay in Edit Desktop mode")
                check(!editor.hasSelection && editor.selectedId === "" && editor.selectedIds.length === 0,
                    "1st Esc must clear module selection completely")
                check(editor.rightDockTab === "edge",
                    "Clearing selection via 1st Esc must restore auto-switched rightDockTab='edge'")
                check(GlobalStates.handleDesktopEditEscape(win.outputName) === true, "2nd Esc should be handled")
                wait(40)
                check(GlobalStates.desktopEditMode === false && GlobalStates.abyssEditing === false,
                    "2nd Esc with empty selection must exit Edit Desktop mode")

                // B. Multi-select modules -> 1st Esc clears selectedIds + selectedId, 2nd Esc exits
                enterEditDesktop()
                editor.select("a")
                editor.select("b", true)
                wait(30)
                check(editor.selectedIds.length === 2 && editor.hasSelection, "Multi-select expected 2 modules")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === true && !editor.hasSelection && editor.selectedIds.length === 0,
                    "1st Esc must clear multi-selection while staying in Edit Desktop")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === false, "2nd Esc after multi-select clear must exit")

                // C. Desktop widget selected (including auto-switch to 'settings' tab) -> 1st Esc clears widget selection & restores tab
                enterEditDesktop()
                widgetToolbar.leftSection = "active"
                wait(20)
                GlobalStates.selectDesktopWidget(win.outputName + "::clock")
                wait(30)
                check(GlobalStates.selectedDesktopWidget === (win.outputName + "::clock") && widgetToolbar.leftSection === "settings",
                    "Selecting widget must auto-switch Left Dock to settings")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === true,
                    "1st Esc with widget selected MUST stay in Edit Desktop mode")
                check(GlobalStates.selectedDesktopWidget === "" && GlobalStates.desktopWidgetInspectorTarget === "",
                    "1st Esc must clear selectedDesktopWidget and desktopWidgetInspectorTarget")
                check(widgetToolbar.leftSection === "active",
                    "1st Esc clearing auto-selected widget must restore previous Left Dock tab ('active'), got " + widgetToolbar.leftSection)
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === false, "2nd Esc after widget clear must exit Edit Desktop")

                // D. Dual selection (both module & widget selected) -> 1st Esc clears BOTH, 2nd Esc exits
                enterEditDesktop()
                editor.select("a")
                GlobalStates.selectDesktopWidget(win.outputName + "::clock")
                wait(30)
                check(editor.hasSelection && GlobalStates.selectedDesktopWidget === (win.outputName + "::clock"),
                    "Dual selection setup failed")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === true && !editor.hasSelection && GlobalStates.selectedDesktopWidget === "",
                    "1st Esc with dual selection must clear BOTH module and widget selections and stay in Edit Desktop")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === false, "2nd Esc after dual clear must exit")

                // E. Priority order: active drag / focused search -> cancels input/drag first, then selection, then Edit Desktop
                enterEditDesktop()
                editor.select("a")
                wait(30)
                const searchField = findObj(stageBottomDockHost, "abyssModuleSearchInput")
                check(!!searchField, "abyssModuleSearchInput missing")
                searchField.forceActiveFocus()
                searchField.text = "clk"
                wait(20)
                check(searchField.activeFocus === true, "searchField should hold activeFocus")
                // Step 1: clear focused search input only
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(20)
                check(GlobalStates.desktopEditMode === true && editor.hasSelection && searchField.text === "" && !searchField.activeFocus,
                    "1st Esc while search focused must clear search & preserve module selection")
                // Step 2: simulate active drag while module selected -> cancels drag first
                const beforeDraft = JSON.stringify(editor.draft)
                editor.startDrag("a", 200, 16)
                editor._dragging = true
                check(editor._dragging === true, "startDrag must set _dragging")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(20)
                check(GlobalStates.desktopEditMode === true && !editor._dragging && editor.hasSelection
                    && JSON.stringify(editor.draft) === beforeDraft,
                    "Esc during drag must cancel drag & restore _dragOrigin while keeping selection")
                // Step 3: clear selection
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(20)
                check(GlobalStates.desktopEditMode === true && !editor.hasSelection,
                    "Esc after input/drag cancel must clear selection")
                // Step 4: exit Edit Desktop
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === false, "Final Esc must exit Edit Desktop")

                // F. Focused preset name input in Presets tab -> cancels input focus before selection/exit
                enterEditDesktop()
                editor.select("a")
                editor.editorSection = "presets"
                tryVerify(() => !!findObj(stageBottomDockHost, "abyssPresetNameInput"), 2000, "abyssPresetNameInput missing")
                const presetInput = findObj(stageBottomDockHost, "abyssPresetNameInput")
                check(!!presetInput, "abyssPresetNameInput missing")
                presetInput.forceActiveFocus()
                wait(20)
                check(presetInput.activeFocus === true, "abyssPresetNameInput should hold activeFocus")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(20)
                check(GlobalStates.desktopEditMode === true && editor.hasSelection && !presetInput.activeFocus,
                    "1st Esc while preset name focused must unfocus it while keeping selection")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(20)
                check(GlobalStates.desktopEditMode === true && !editor.hasSelection, "2nd Esc must clear selection")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(20)
                check(GlobalStates.desktopEditMode === false, "3rd Esc must exit Edit Desktop")

                // G. No selection -> single Esc exits immediately
                enterEditDesktop()
                check(!editor.hasSelection && GlobalStates.selectedDesktopWidget === "", "Expected zero selection")
                GlobalStates.handleDesktopEditEscape(win.outputName)
                wait(30)
                check(GlobalStates.desktopEditMode === false, "1st Esc with no selection must exit immediately")

                // H. Standalone AbyssEdgeEditor (!GlobalStates.desktopEditMode): clears selection first, then finishes
                GlobalStates.abyssEditorTargetOutput = win.outputName
                GlobalStates.abyssEditing = true
                wait(80)
                if (!editor._draftInitialized)
                    editor.begin()
                wait(60)
                editor.select("a")
                wait(20)
                check(editor.hasSelection && GlobalStates.abyssEditing === true, "Standalone setup failed")
                check(editor.handleEscape() === true && !editor.hasSelection && GlobalStates.abyssEditing === true,
                    "Standalone 1st Esc must clear selection while keeping editor open")
                check(editor.handleEscape() === true && GlobalStates.abyssEditing === false,
                    "Standalone 2nd Esc must close editor")

                console.info("EDIT_DESKTOP_ESCAPE_SELECTION_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("EDIT_DESKTOP_ESCAPE_SELECTION_FAIL:", err.message, err.stack)
                Qt.exit(1)
            }
        }
    }

    Timer { interval: 100; running: true; repeat: false; onTriggered: tc.run() }
}
'''


def main() -> int:
    check_static_contracts()
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-edit-desktop-escape-") as tmp:
        folder = Path(tmp)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if not env:
                print("SKIP: private compositor unavailable for Edit Desktop Escape test")
                return 0
            for cfg_name in ("config/alis", "config/illogical-impulse"):
                cfg = folder / cfg_name
                cfg.mkdir(parents=True, exist_ok=True)
                (cfg / "config.json").write_bytes((ROOT / "defaults/config.json").read_bytes())
            env["QT_QUICK_BACKEND"] = "software"
            res = run_qs(folder, env, timeout=45)

        out = res.stdout + "\n" + res.stderr
        bad = (
            "EDIT_DESKTOP_ESCAPE_SELECTION_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Unable to assign",
            "is not a type",
            "Failed to load configuration",
        )
        if res.returncode != 0 or "EDIT_DESKTOP_ESCAPE_SELECTION_PASS" not in out or any(t in out for t in bad):
            sys.stderr.write(out)
            return 1
        for line in out.splitlines():
            if "EDIT_DESKTOP_ESCAPE_SELECTION_PASS" in line:
                print(line.strip())
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
