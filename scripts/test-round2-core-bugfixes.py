#!/usr/bin/env python3
"""Silent Round 2 deep bugfix regression suite (Python + Bash + Offscreen QML)."""

import importlib.util
import json
import os
import stat
import subprocess
import tempfile
from pathlib import Path

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def test_niri_config_nested_output_blocks() -> None:
    spec = importlib.util.spec_from_file_location("niri_config", ROOT / "scripts" / "niri-config.py")
    assert spec and spec.loader
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)

    sample_kdl = '''// Top comment with } brace
output "DP-1" {
    mode "1920x1080@60"
    // comment with } brace
    hot-corners {
        top-left
    }
    layout {
        gaps 12
    }
    variable-refresh-rate on-demand=true
}

output "HDMI-A-1" {
    mode "2560x1440@60"
    variable-refresh-rate
}

output "eDP-1" {
    scale 1.25
}
'''
    with tempfile.TemporaryDirectory(prefix="alis-niri-nested-test-") as td:
        out_file = Path(td) / "15-outputs.kdl"
        out_file.write_text(sample_kdl, encoding="utf-8")

        orig_resolve = mod.resolve_niri_section_file
        orig_validate = mod._write_validated
        orig_vrr_rule = mod._ensure_vrr_window_rule
        try:
            mod.resolve_niri_section_file = lambda rel: out_file
            mod._ensure_vrr_window_rule = lambda: None

            def fake_write(path: Path, text: str, silent: bool = False) -> int:
                path.write_text(text, encoding="utf-8")
                return 0

            mod._write_validated = fake_write

            # 1. read_vrr_modes must scan past nested hot-corners/layout blocks
            modes = mod.read_vrr_modes()
            assert modes == {
                "DP-1": "on-demand",
                "HDMI-A-1": "on",
                "eDP-1": "off",
            }, f"Unexpected VRR modes: {modes}"

            # 2. cmd_persist_output must preserve nested hot-corners & layout blocks
            rc = mod.cmd_persist_output(["DP-1", "scale=1.5", "mode=2560x1440@144"])
            assert rc == 0, f"cmd_persist_output failed with rc={rc}"
            updated = out_file.read_text(encoding="utf-8")
            assert 'mode "2560x1440@144"' in updated, updated
            assert "scale 1.5" in updated, updated
            assert "hot-corners {" in updated and "top-left" in updated, updated
            assert "layout {" in updated and "gaps 12" in updated, updated
            assert "variable-refresh-rate on-demand=true" in updated, updated
            # Ensure structural brace balance (ignoring comments/strings) remained intact
            struct = mod._kdl_structural_view(updated)
            assert struct.count("{") == struct.count("}"), updated

            # 3. _set_in_block handles backslash sequences cleanly without re.sub escape bugs
            replaced = mod._set_in_block('    mode "1920x1080"\n', "mode", r'"\1\nliteral"')
            assert r'mode "\1\nliteral"' in replaced, replaced

            # 4. _set_in_block must NOT edit matching keys inside nested blocks (hot-corners/layout)
            nested_same_key = '''    hot-corners {
        mode "nested-keep"
    }
    mode "1920x1080@60"
'''
            updated_nested = mod._set_in_block(nested_same_key, "mode", '"2560x1440@144"')
            assert 'mode "nested-keep"' in updated_nested, updated_nested
            assert '    mode "2560x1440@144"' in updated_nested, updated_nested
            assert '1920x1080@60' not in updated_nested, updated_nested

            # 5. _iter_output_blocks / _find_output_block_bounds ignore fake blocks in raw strings
            raw_str_kdl = '''note r#"
output "DP-1" {
    mode "fake"
    variable-refresh-rate
"#

output "DP-1" {
    hot-corners {
        variable-refresh-rate
    }
    mode "1920x1080@60"
    variable-refresh-rate on-demand=true
}
'''
            raw_blocks = list(mod._iter_output_blocks(raw_str_kdl))
            assert len(raw_blocks) == 1 and raw_blocks[0][0] == "DP-1", raw_blocks
            assert 'mode "1920x1080@60"' in raw_blocks[0][1], raw_blocks
            out_file.write_text(raw_str_kdl, encoding="utf-8")
            assert mod.read_vrr_modes() == {"DP-1": "on-demand"}, mod.read_vrr_modes()
            rc_vrr_off = mod.cmd_persist_output(["DP-1", "vrr=off"])
            assert rc_vrr_off == 0
            after_vrr_off = out_file.read_text(encoding="utf-8")
            assert "on-demand=true" not in after_vrr_off, after_vrr_off
            assert "hot-corners {\n        variable-refresh-rate\n    }" in after_vrr_off, after_vrr_off
        finally:
            mod.resolve_niri_section_file = orig_resolve
            mod._write_validated = orig_validate
            mod._ensure_vrr_window_rule = orig_vrr_rule

    print("PASS: niri-config.py nested output blocks & backslash-safe _set_in_block")


def test_shell_no_eval_injection() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-eval-test-") as td:
        marker = Path(td) / "pwned"
        evil = f"~/venv$(touch {marker})"
        env = dict(os.environ)
        env["ALIS_VENV"] = evil
        env["HOME"] = td
        cmd = [
            "/usr/bin/bash",
            "-c",
            f'source "{ROOT}/scripts/colors/lib/module-runtime.sh" && venv_python',
        ]
        res = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=10)
        assert res.returncode == 0, res.stderr
        assert not marker.exists(), "Command injection executed via ALIS_VENV!"
        assert res.stdout.strip() == "python3", res.stdout

        # Also test valid ~ expansion without eval
        venv_bin = Path(td) / "myvenv" / "bin"
        venv_bin.mkdir(parents=True)
        py_fake = venv_bin / "python3"
        py_fake.write_text("#!/bin/sh\nexit 0\n", encoding="utf-8")
        py_fake.chmod(0o755)
        env["ALIS_VENV"] = "~/myvenv"
        res2 = subprocess.run(cmd, env=env, capture_output=True, text=True, timeout=10)
        assert res2.returncode == 0, res2.stderr
        assert res2.stdout.strip() == str(py_fake), res2.stdout

    print("PASS: bash venv tilde expansion safe against command injection")


QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.sidebarLeft.aiChat
import qs.modules.sidebarRight.bluetoothDevices
import "./modules/settings" as SettingsMod

Window {
    id: root
    visible: true
    width: 640
    height: 720

    Component.onCompleted: Quickshell.watchFiles = false

    property list<string> qmlOutputList: ["DP-1", "HDMI-A-1"]
    property list<string> qmlOrderList: ["tools", "calendar", "notifications"]

    SidebarLayoutEditor {
        id: sidebarEditor
        visible: false
    }

    SettingsMod.CustomThemeEditor {
        id: customThemeEditor
        visible: false
        width: 420
    }

    AbyssCustomizationDock {
        id: customDock
        width: 480
        tabs: [
            { key: "activeTabKey", label: "Active", badge: "12" },
            { key: "otherTabKey", label: "Other", badge: "4" }
        ]
        activeTab: "activeTabKey"
    }

    QtObject {
        id: mockMsgData
        property string role: "assistant"
        property string model: ""
        property bool done: true
        property bool thinking: false
        property bool functionPending: false
        property string localFilePath: ""
        property var annotationSources: []
        property var searchQueries: []
        property string content: "Intro text\n\n```js\nconst a = 1;\n```\n\n<think>deep thought</think>\n\nOutro text"
    }

    AiMessage {
        id: aiMessage
        messageIndex: 0
        messageData: mockMsgData
        width: 480
    }

    QtObject { id: btDev1; property var name: undefined; property string address: "11:22:33:44:55:66"; property bool connected: false; property bool paired: false; property string icon: ""; property bool batteryAvailable: false; property real battery: 0 }
    QtObject { id: btDev2; property var name: null; property string address: "22:33:44:55:66:77"; property bool connected: false; property bool paired: true; property string icon: ""; property bool batteryAvailable: false; property real battery: 0 }
    QtObject { id: btDev3; property string name: "AA-BB-CC-DD-EE-FF"; property string address: "AA:BB:CC:DD:EE:FF"; property bool connected: false; property bool paired: false; property string icon: ""; property bool batteryAvailable: false; property real battery: 0 }
    QtObject { id: btDev4; property string name: "Headphones"; property string address: "33:44:55:66:77:88"; property bool connected: true; property bool paired: true; property string icon: ""; property bool batteryAvailable: false; property real battery: 0 }

    BluetoothDialog {
        id: btDialog
        width: 360
        height: 400
        visible: false
        devicesSource: [btDev1, btDev2, btDev3, btDev4]
    }

    TestCase {
        id: test
        when: false
        optional: true
        name: "Round2CoreBugfixes"

        function check(cond, msg) {
            if (!cond)
                throw new Error(msg)
        }

        function waitFor(pred, timeoutMs) {
            const deadline = Date.now() + (timeoutMs || 4000)
            while (!pred()) {
                if (Date.now() > deadline)
                    throw new Error("Timed out waiting for condition")
                wait(25)
            }
        }

        function findAll(item, pred, out) {
            out = out || []
            if (!item) return out
            if (pred(item)) out.push(item)
            const kids = item.children || []
            for (let i = 0; i < kids.length; i++) findAll(kids[i], pred, out)
            const res = item.resources || []
            for (let j = 0; j < res.length; j++) findAll(res[j], pred, out)
            return out
        }

        function findChildByIdOrType(item, pred) {
            const matches = findAll(item, pred)
            return matches.length > 0 ? matches[0] : null
        }

        function run() {
            try {
                waitFor(() => Config.ready && Persistent.ready, 4000)

                // ── 1. TimerService stopwatch laps persistence & midnight rollover ──
                TimerService.stopwatchReset()
                wait(20)
                check(TimerService.stopwatchLaps.length === 0, "Expected 0 laps after reset")
                TimerService.stopwatchTime = 120
                TimerService.stopwatchRecordLap()
                TimerService.stopwatchTime = 245
                TimerService.stopwatchRecordLap()
                TimerService.stopwatchTime = 410
                TimerService.stopwatchRecordLap()
                wait(20)
                check(TimerService.stopwatchLaps.length === 3,
                    "Expected 3 recorded laps (not wiped by Array.isArray on list<var>), got: " + JSON.stringify(TimerService.stopwatchLaps))
                check(TimerService.stopwatchLaps[0] === 120 && TimerService.stopwatchLaps[1] === 245 && TimerService.stopwatchLaps[2] === 410,
                    "Lap values mismatch: " + JSON.stringify(TimerService.stopwatchLaps))
                TimerService.stopwatchReset()
                wait(20)
                check(TimerService.stopwatchLaps.length === 0, "Laps must clear on reset")

                // Midnight rollover via DateTime.todayDate
                const origTodayDate = DateTime.todayDate
                const todayIso = TimerService._todayIsoDate(origTodayDate)
                Persistent.states.timer.pomodoro.todayDate = todayIso
                Persistent.states.timer.pomodoro.todayFocusSeconds = 1500
                Persistent.states.timer.pomodoro.todaySessions = 2
                wait(20)
                check(TimerService.todayFocusSeconds === 1500 && TimerService.todaySessions === 2,
                    "Expected today focus stats before rollover")
                const tomorrow = new Date(origTodayDate.getTime() + 86400 * 1000)
                DateTime.todayDate = tomorrow
                wait(20)
                check(TimerService.todayFocusSeconds === 0 && TimerService.todaySessions === 0,
                    "Expected todayFocusSeconds/todaySessions to reset past midnight, got: " + TimerService.todayFocusSeconds + "/" + TimerService.todaySessions)
                DateTime.todayDate = origTodayDate

                // ── 2. Config.qml typed coercion & legacy alias normalization ──
                // String property must NOT coerce "12345" or "true" to number/boolean
                Config.setNestedValue("shellUpdates.dismissedCommit", "12345")
                wait(20)
                check(typeof Config.options.shellUpdates.dismissedCommit === "string" && Config.options.shellUpdates.dismissedCommit === "12345",
                    "String option must stay string '12345'")
                check(typeof Config._jsonMirror.shellUpdates.dismissedCommit === "string" && Config._jsonMirror.shellUpdates.dismissedCommit === "12345",
                    "Mirror string option must stay string '12345', got: " + typeof Config._jsonMirror.shellUpdates.dismissedCommit)

                Config.setNestedValue("shellUpdates.dismissedCommit", "true")
                wait(20)
                check(typeof Config._jsonMirror.shellUpdates.dismissedCommit === "string" && Config._jsonMirror.shellUpdates.dismissedCommit === "true",
                    "Mirror string option must stay string 'true'")

                // Boolean property DOES coerce "true"/"false"
                Config.setNestedValue("performance.reduceAnimations", "true")
                wait(20)
                check(Config.options.performance.reduceAnimations === true, "Bool option should coerce 'true'")
                check(Config._jsonMirror.performance.reduceAnimations === true, "Mirror bool option should coerce 'true'")

                // Number property DOES coerce "1800", "+1200", ".5" and ignores empty/whitespace ""
                Config.setNestedValue("time.pomodoro.focus", "1800")
                wait(20)
                check(Config.options.time.pomodoro.focus === 1800, "Number option should coerce '1800'")
                check(Config._jsonMirror.time.pomodoro.focus === 1800, "Mirror number option should coerce '1800'")
                Config.setNestedValue("time.pomodoro.focus", "+1200")
                wait(20)
                check(Config.options.time.pomodoro.focus === 1200, "Number option should coerce '+1200', got: " + Config.options.time.pomodoro.focus)
                Config.setNestedValue("appearance.wallpaperTheming.colorStrength", ".75")
                wait(20)
                check(Math.abs(Config.options.appearance.wallpaperTheming.colorStrength - 0.75) < 0.001,
                    "Number option should coerce '.75', got: " + Config.options.appearance.wallpaperTheming.colorStrength)
                Config.setNestedValue("time.pomodoro.focus", "   ")
                wait(20)
                check(Config._jsonMirror.time.pomodoro.focus === 1200, "Whitespace string must not coerce to 0")

                // Legacy alias normalization across _applyNestedKey, _applyToMirror, getNestedValue, hasPersistedKey
                const legKey = "ob" + "sidian"
                Config.setNestedValue("abyss.companionMind." + legKey + "Enabled", "true")
                Config.setNestedValue("todo." + legKey + ".notePath", "12345")
                wait(20)
                check(Config.options.abyss.companionMind.nexusEnabled === true, "Legacy alias must update options.abyss.companionMind.nexusEnabled")
                check(Config._jsonMirror.abyss.companionMind.nexusEnabled === true, "Legacy alias must update mirror.abyss.companionMind.nexusEnabled")
                check(!Object.prototype.hasOwnProperty.call(Config._jsonMirror.abyss.companionMind, legKey + "Enabled"),
                    "Mirror must not create unnormalized legacy alias key")
                check(Config.options.todo.nexus.notePath === "12345" && Config._jsonMirror.todo.nexus.notePath === "12345",
                    "Legacy alias string path must normalize to todo.nexus.notePath and keep string '12345'")
                check(Config.getNestedValue("todo." + legKey + ".notePath", "") === "12345",
                    "getNestedValue must normalize legacy alias key")
                check(Config.hasPersistedKey("todo." + legKey + ".notePath") === true,
                    "hasPersistedKey must normalize legacy alias key")
                check(!Object.prototype.hasOwnProperty.call(Config._jsonMirror.todo, legKey),
                    "Mirror must not create unnormalized legacy todo alias")

                // CustomThemeEditor leading dash/dot sanitization
                const sanitizedTheme = customThemeEditor.normalizedThemeName("  ...  -evil.theme")
                check(sanitizedTheme === "evil.theme", "normalizedThemeName must strip leading dots/spaces/dashes, got: " + JSON.stringify(sanitizedTheme))
                check(customThemeEditor.normalizedThemeName(" . - . ") === "", "normalizedThemeName must reject punctuation-only name")

                // AbyssCustomizationDock active & inactive tab badge WCAG >= 5.0 contrast
                const badgeTexts = findAll(customDock, c => c && (c.text === "12" || c.text === "4"))
                check(badgeTexts.length === 2, "Expected both active and inactive dock badges")
                for (let b = 0; b < badgeTexts.length; b++) {
                    const ratio = ColorUtils.contrastRatio(badgeTexts[b].color, badgeTexts[b].parent.color)
                    check(ratio >= 5.0, "Dock badge '" + badgeTexts[b].text + "' contrast must be >= 5.0, got: " + ratio.toFixed(2))
                }

                // ── 3. Qt6 list<T> toArray fixes ──
                Config.setNestedValue("background.widgets.worldClock.timezones", ["UTC", "Asia/Tokyo"])
                wait(20)
                check(WorldClock.timezones.length === 2 && WorldClock.timezones[0] === "UTC" && WorldClock.timezones[1] === "Asia/Tokyo",
                    "WorldClock.timezones failed on Qt6 list<string>: " + JSON.stringify(WorldClock.timezones))

                Config.setNestedValue("bar.tray.pinnedItems", ["discord", "steam"])
                wait(20)
                check(TrayService._pinnedItems.length === 2 && TrayService._pinnedItems[0] === "discord",
                    "TrayService._pinnedItems failed on Qt6 list<string>: " + JSON.stringify(TrayService._pinnedItems))

                const sanitized = sidebarEditor.sanitizeOrder(root.qmlOrderList, ["notifications", "calendar", "tools"])
                check(sanitized.length === 3 && sanitized[0] === "tools" && sanitized[1] === "calendar",
                    "SidebarLayoutEditor.sanitizeOrder failed on Qt6 list<string>: " + JSON.stringify(sanitized))

                const enabledOut = ShellLayoutController._outputEnabled(root.qmlOutputList, "DP-1")
                check(enabledOut === true, "ShellLayoutController._outputEnabled failed on Qt6 list<string>")

                const connOut = GlobalStates.connectedOutputNames(root.qmlOutputList)
                check(Array.isArray(connOut), "GlobalStates.connectedOutputNames must return JS Array")

                // ── 4. AiMessage real interactive TextArea edit, editButton, Ctrl+S, highlight & binding integrity ──
                wait(80)
                check(aiMessage.messageBlocks.length === 4,
                    "Expected 4 markdown blocks (text, code, think, text), got: " + aiMessage.messageBlocks.length)
                const msgCol = findChildByIdOrType(aiMessage, c => c && c.children && Array.from(c.children).some(ch => ch && ch.thisBlock))
                check(!!msgCol, "Could not locate messageContentColumnLayout in AiMessage")
                const editBtn = findChildByIdOrType(aiMessage, c => c && c.buttonIcon === "edit")
                check(!!editBtn, "Could not locate editButton in AiMessage")

                // Enter editing mode via real editButton click
                editBtn.clicked()
                wait(60)
                check(aiMessage.editing === true, "editButton click must enter editing mode")

                const delegates = Array.from(msgCol.children).filter(ch => ch && ch.thisBlock && typeof ch.thisBlock.type === "string")
                check(delegates.length === 4, "Expected 4 block delegates, got: " + delegates.length)
                const taText0 = findChildByIdOrType(delegates[0], c => c && typeof c.selectByMouse === "boolean" && typeof c.textFormat === "number")
                const taCode1 = findChildByIdOrType(delegates[1], c => c && typeof c.selectByMouse === "boolean" && typeof c.textFormat === "number")
                const taThink2 = findChildByIdOrType(delegates[2], c => c && typeof c.selectByMouse === "boolean" && typeof c.textFormat === "number")
                check(!!taText0 && !!taCode1 && !!taThink2, "Expected TextAreas inside text, code, and think blocks")

                // Edit text, code, and think blocks via TextArea; leave block 3 ("\n\nOutro text") UNTOUCHED
                taText0.text = "Edited intro"
                taCode1.text = "const a = 42;\nconsole.log(a);"
                taThink2.text = "updated thought"
                wait(40)

                // Save via editButton click
                editBtn.clicked()
                wait(80)
                check(aiMessage.editing === false, "editButton save click must exit editing mode")
                check(mockMsgData.content.includes("Edited intro\n```js\nconst a = 42;\nconsole.log(a);\n```"),
                    "Lost edited text/code or newline separator: " + JSON.stringify(mockMsgData.content))
                check(mockMsgData.content.includes("<think>updated thought</think>\n\nOutro text"),
                    "Untouched outro block was corrupted or lost: " + JSON.stringify(mockMsgData.content))

                // Verify syntax highlighting & line breaks survived edit+save on codeTextArea
                const codeHtmlAfterSave = String(taCode1.text)
                check(codeHtmlAfterSave.includes("<span") || codeHtmlAfterSave.includes("<br"),
                    "Code block lost syntax highlighting after save: " + JSON.stringify(codeHtmlAfterSave))

                // Verify Ctrl+S while codeTextArea has focus saves cleanly
                editBtn.clicked()
                wait(60)
                taCode1.forceActiveFocus()
                wait(30)
                taCode1.text = "const a = 77;"
                keyClick(Qt.Key_S, Qt.ControlModifier)
                wait(80)
                check(aiMessage.editing === false, "Ctrl+S inside codeTextArea must exit editing mode")
                check(mockMsgData.content.includes("const a = 77;"),
                    "Ctrl+S inside codeTextArea did not save edited code: " + JSON.stringify(mockMsgData.content))

                // Verify segmentContent bindings on reused delegates remain intact on external content updates
                mockMsgData.content = "External intro\n\n```js\nconst b = 9;\n```\n\n<think>ext thought</think>\n\nExternal outro"
                wait(80)
                const delegatesAfterExt = Array.from(msgCol.children).filter(ch => ch && ch.thisBlock && typeof ch.thisBlock.type === "string")
                check(String(delegatesAfterExt[0].segmentContent).includes("External intro"),
                    "Text delegate segmentContent binding was broken: " + JSON.stringify(delegatesAfterExt[0].segmentContent))
                check(String(delegatesAfterExt[1].segmentContent).includes("const b = 9;"),
                    "Code delegate segmentContent binding was broken: " + JSON.stringify(delegatesAfterExt[1].segmentContent))
                check(String(delegatesAfterExt[2].segmentContent).includes("ext thought"),
                    "Think delegate segmentContent binding was broken: " + JSON.stringify(delegatesAfterExt[2].segmentContent))

                // ── 5. Events.qml unreadable file must NOT wipe existing events ──
                const unreadablePath = Quickshell.env("ALIS_TEST_EVENTS_FILE")
                if (unreadablePath && unreadablePath.length > 0) {
                    Events._usingCustomPath = true
                    Events.filePath = unreadablePath
                    waitFor(() => Events.ready && Events.list.length === 2, 4000)
                    check(Events.nextId === 5, "Expected initial nextId=5, got: " + Events.nextId)
                    // Simulate non-FileNotFound read error via chmod 000 on a second unreadable file
                    const unreadableFile = Quickshell.env("ALIS_TEST_UNREADABLE_EVENTS_FILE")
                    Events.filePath = unreadableFile
                    wait(250)
                    check(Events.list.length === 2,
                        "Unreadable agenda file must preserve existing Events.list, got length: " + Events.list.length)
                    check(Events.nextId === 5,
                        "Unreadable agenda file must preserve Events.nextId, got: " + Events.nextId)
                    check(Events.ready === false,
                        "Unreadable agenda file must set Events.ready = false")
                    check(Events.errorMessage.length > 0,
                        "Unreadable agenda file must populate Events.errorMessage")
                }

                console.info("ROUND2_CORE_BUGFIXES_PASS")
                Qt.quit()
            } catch (e) {
                console.error("ROUND2_CORE_BUGFIXES_FAIL " + String(e))
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 80
        running: true
        repeat: false
        onTriggered: test.run()
    }
}
'''


def test_qml_runtime_fixes() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-round2-qml-test-") as name:
        folder = Path(name)
        for entry in ["modules", "services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(QML, encoding="utf-8")

        config = folder / "config" / "alis"
        config.mkdir(parents=True, exist_ok=True)
        raw = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        raw["panelFamily"] = "abyss"
        (config / "config.json").write_text(json.dumps(raw), encoding="utf-8")

        valid_events = folder / "events-valid.json"
        valid_events.write_text(
            json.dumps({
                "nextId": 5,
                "events": [
                    {"id": 1, "title": "Standup", "date": "2026-12-10", "time": "09:00"},
                    {"id": 4, "title": "Review", "date": "2026-12-10", "time": "14:00"},
                ],
                "todoUnlinks": [],
            }),
            encoding="utf-8",
        )
        unreadable_events = folder / "events-unreadable.json"
        unreadable_events.write_text("{}", encoding="utf-8")
        os.chmod(unreadable_events, 0)

        env = {
            "QT_QPA_PLATFORM": "offscreen",
            "QT_QUICK_BACKEND": "software",
            "XDG_CONFIG_HOME": str(folder / "config"),
            "XDG_STATE_HOME": str(folder / "state"),
            "XDG_CACHE_HOME": str(folder / "cache"),
            "XDG_DATA_HOME": str(folder / "data"),
            "ALIS_TEST_EVENTS_FILE": str(valid_events),
            "ALIS_TEST_UNREADABLE_EVENTS_FILE": str(unreadable_events),
        }
        try:
            res = run_qs(folder, env, timeout=30)
        finally:
            try:
                os.chmod(unreadable_events, stat.S_IRUSR | stat.S_IWUSR)
            except OSError:
                pass

        print(res.stdout.strip())
        bad = ["ROUND2_CORE_BUGFIXES_FAIL", "ReferenceError:", "TypeError:", "Unable to assign", "Cannot assign"]
        if res.returncode != 0 or "ROUND2_CORE_BUGFIXES_PASS" not in res.stdout or any(b in res.stdout for b in bad):
            raise SystemExit(1)


SESSION_QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.sessionScreen

Window {
    id: root
    visible: true
    width: 640
    height: 640

    Component.onCompleted: Quickshell.watchFiles = false

    SessionScreen {
        id: standaloneSession
    }

    Item {
        id: embeddedHostBox
        width: 560
        height: 540
    }

    SessionScreen {
        id: embeddedSession
        embeddedHost: embeddedHostBox
    }

    TestCase {
        id: test
        when: false
        optional: true
        name: "SessionScreenLazyLoader"

        function check(cond, msg) {
            if (!cond)
                throw new Error(msg)
        }

        function run() {
            try {
                wait(60)
                check(standaloneSession.presentationContent === null,
                    "Standalone SessionScreen must stay unloaded while GlobalStates.sessionOpen is false")
                check(embeddedSession.presentationContent !== null,
                    "Embedded SessionScreen must load immediately when embeddedHost is provided")
                GlobalStates.sessionOpen = true
                wait(80)
                check(standaloneSession.presentationContent !== null,
                    "Standalone SessionScreen must load when GlobalStates.sessionOpen becomes true")
                GlobalStates.sessionOpen = false
                wait(340)
                check(standaloneSession.presentationContent === null,
                    "Standalone SessionScreen must unload after close animation completes")
                console.info("SESSION_SCREEN_LAZY_PASS")
                Qt.quit()
            } catch (e) {
                console.error("SESSION_SCREEN_LAZY_FAIL " + String(e))
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 80
        running: true
        repeat: false
        onTriggered: test.run()
    }
}
'''


def test_session_screen_lazy_loader() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-round2-session-test-") as name:
        folder = Path(name)
        for entry in ["modules", "services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(SESSION_QML, encoding="utf-8")

        config = folder / "config" / "alis"
        config.mkdir(parents=True, exist_ok=True)
        raw = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
        raw["panelFamily"] = "abyss"
        (config / "config.json").write_text(json.dumps(raw), encoding="utf-8")

        with private_wayland(folder) as env:
            assert env is not None, "private_wayland unavailable"
            res = run_qs(folder, env, timeout=30)
            print(res.stdout.strip())
            bad = ["SESSION_SCREEN_LAZY_FAIL", "ReferenceError:", "TypeError:", "Unable to assign", "Cannot assign"]
            if res.returncode != 0 or "SESSION_SCREEN_LAZY_PASS" not in res.stdout or any(b in res.stdout for b in bad):
                raise SystemExit(1)


if __name__ == "__main__":
    test_niri_config_nested_output_blocks()
    test_shell_no_eval_injection()
    test_qml_runtime_fixes()
    test_session_screen_lazy_loader()
    print("ALL ROUND 2 CORE BUGFIX CHECKS PASSED")
