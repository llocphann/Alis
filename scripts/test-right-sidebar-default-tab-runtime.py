#!/usr/bin/env python3
"""Offscreen runtime test: Right Sidebar Default Tab setting, lifecycle & responsive UI."""
from __future__ import annotations

import json
import os
import tempfile
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402


QML_LIFECYCLE_AND_SETTINGS = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.sidebarRight
import qs.modules.settings

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Window {
        id: win
        visible: true
        width: 1180
        height: 860
        color: "#111820"

        Loader {
            id: compactLoader
            x: 10
            y: 10
            width: 440
            height: 760
            active: false
            property bool open: false
            sourceComponent: CompactSidebarRightContent {
                anchors.fill: parent
                sidebarWidth: width
                panelVisible: compactLoader.open
                externalConnectedSurface: true
            }
        }

        Loader {
            id: bottomLoader
            x: 470
            y: 10
            width: 400
            height: 360
            active: false
            sourceComponent: BottomWidgetGroup {
                anchors.fill: parent
            }
        }

        Item {
            id: settingsHost
            x: 10
            y: 10
            width: 720
            height: 820
            Loader {
                id: settingsLoader
                anchors.fill: parent
                active: false
                sourceComponent: SidebarsConfig {
                    anchors.fill: parent
                }
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond)
                throw new Error(msg)
        }

        function findChild(obj, name) {
            if (!obj) return null
            if (obj.objectName === name) return obj
            const ch = obj.children || []
            for (let i = 0; i < ch.length; i++) {
                const hit = findChild(ch[i], name)
                if (hit) return hit
            }
            return null
        }

        function findSwitchByText(obj, label) {
            if (!obj) return null
            if (obj.hasOwnProperty("checked") && obj.text === label)
                return obj
            const ch = obj.children || []
            for (let i = 0; i < ch.length; i++) {
                const hit = findSwitchByText(ch[i], label)
                if (hit) return hit
            }
            return null
        }

        function findSegmentButtons(selector) {
            const btns = []
            const ch = selector ? (selector.children || []) : []
            for (let i = 0; i < ch.length; i++) {
                const item = ch[i]
                if (item && item.hasOwnProperty("clicked") && item.visible && item.width > 0)
                    btns.push(item)
            }
            return btns
        }

        function checkSelectorGeometry(selector, label) {
            check(Boolean(selector) && selector.width > 0, "Missing selector at " + label)
            const btns = findSegmentButtons(selector)
            check(btns.length === selector.options.length,
                "Expected " + selector.options.length + " visible buttons at " + label + ", got " + btns.length)
            for (let i = 0; i < btns.length; i++) {
                const b = btns[i]
                check(b.width >= 24 && b.height >= 24,
                    "Button too small at " + label + ": " + b.width + "x" + b.height)
                check(b.x >= -0.5 && (b.x + b.width) <= (selector.width + 1.5),
                    "Button horizontal clip at " + label + ": x=" + b.x + " w=" + b.width + " selW=" + selector.width)
            }
        }

        function runTests() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(Persistent, "ready", true, 5000)

                // Seed pre-existing persisted state prior to component boot
                Persistent.states.sidebar.compactGroup.sectionId = "calculator"
                Persistent.states.sidebar.compactGroup.tab = 1
                Persistent.states.sidebar.bottomGroup.tab = 1
                Persistent.states.sidebar.bottomGroup.collapsed = false

                // 1. Legacy config missing sidebar.right.defaultTab defaults to "" (Remember last)
                check((Config.options?.sidebar?.right?.defaultTab ?? null) === "",
                    "Legacy config must default sidebar.right.defaultTab to empty string")

                compactLoader.active = true
                bottomLoader.active = true
                tryVerify(() => compactLoader.item !== null && bottomLoader.item !== null, 5000)
                wait(80)

                let compactSb = compactLoader.item
                const bottomGroup = bottomLoader.item
                check(compactSb.activeSection === 1,
                    "Remember last restored saved calculator section (got=" + compactSb.activeSection + ")")
                check(bottomGroup.selectedTab === 1,
                    "BottomWidgetGroup preserved saved tab=1 when defaultTab empty (got=" + bottomGroup.selectedTab + ")")

                // 2. Remember last keeps user's last switched tab across close -> reopen
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                compactSb.activeSection = 2 // sysmon
                wait(60)
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 2,
                    "Remember last preserved sysmon across close/reopen (got=" + compactSb.activeSection + ")")

                // 3. Explicit defaultTab = "calculator" opens calculator after switching to controls & reopening
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                Config.setNestedValue("sidebar.right.defaultTab", "calculator")
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 1,
                    "defaultTab=calculator opened calculator section (got=" + compactSb.activeSection + ")")
                check(bottomGroup.selectedTab === 0,
                    "defaultTab=calculator opened BottomWidgetGroup tab 0 (got=" + bottomGroup.selectedTab + ")")

                compactSb.activeSection = 0 // user switches to Controls while open
                wait(60)
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 1,
                    "Reopen after switching away still restores defaultTab=calculator (got=" + compactSb.activeSection + ")")

                // 4. Explicit defaultTab = "controls"
                compactSb.activeSection = 2 // sysmon
                wait(60)
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                Config.setNestedValue("sidebar.right.defaultTab", "controls")
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 0,
                    "defaultTab=controls opened Controls section (got=" + compactSb.activeSection + ")")

                // 5. Explicit defaultTab = "sysmon"
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                Config.setNestedValue("sidebar.right.defaultTab", "sysmon")
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 2,
                    "defaultTab=sysmon opened System section (got=" + compactSb.activeSection + ")")
                check(bottomGroup.selectedTab === 1,
                    "defaultTab=sysmon opened BottomWidgetGroup sysmon tab (got=" + bottomGroup.selectedTab + ")")

                // 6. GlobalStates.sidebarRightRequestedWidget beats defaultTab for that open,
                //    and subsequent plain open returns to defaultTab ("sysmon").
                //    Test CompactSidebarRightContent alone first, then BottomWidgetGroup alone (only one mounts at runtime).
                bottomLoader.active = false
                wait(40)
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                GlobalStates.sidebarRightRequestedWidget = "calculator"
                wait(20)
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 1,
                    "sidebarRightRequestedWidget=calculator won over defaultTab (got=" + compactSb.activeSection + ")")
                check(GlobalStates.sidebarRightRequestedWidget === "",
                    "sidebarRightRequestedWidget cleared cleanly")

                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 2,
                    "Next plain reopen returned to defaultTab=sysmon (got=" + compactSb.activeSection + ")")

                // Now verify BottomWidgetGroup requested-widget + next-open return without CompactSidebarRightContent racing
                compactLoader.active = false
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                bottomLoader.active = true
                tryVerify(() => bottomLoader.item !== null, 5000)
                const bottomSolo = bottomLoader.item
                wait(60)
                GlobalStates.sidebarRightRequestedWidget = "calculator"
                wait(20)
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(bottomSolo.selectedTab === 0,
                    "BottomWidgetGroup honored sidebarRightRequestedWidget=calculator (got=" + bottomSolo.selectedTab + ")")
                GlobalStates.sidebarRightOpen = false
                wait(60)
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(bottomSolo.selectedTab === 1,
                    "BottomWidgetGroup next plain reopen returned to defaultTab=sysmon (got=" + bottomSolo.selectedTab + ")")

                // Restore compactLoader for disabled-widget fallback test below
                bottomLoader.active = false
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                compactLoader.active = true
                tryVerify(() => compactLoader.item !== null, 5000)
                compactSb = compactLoader.item
                wait(60)

                // 7. SidebarsConfig Settings UI: options, selection, disabled-widget reset & fallback, responsive widths
                compactLoader.visible = false
                bottomLoader.visible = false
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                settingsLoader.active = true
                tryVerify(() => settingsLoader.item !== null, 5000)
                wait(100)

                const selector = findChild(settingsLoader.item, "rightSidebarDefaultTabSelector")
                check(Boolean(selector), "SidebarsConfig exposes rightSidebarDefaultTabSelector")
                check(selector.options.length === 4,
                    "Default tab selector exposes Remember last + Controls + 2 widgets (got=" + selector.options.length + ")")
                check(selector.currentValue === "sysmon",
                    "Selector reflects active defaultTab=sysmon (got=" + selector.currentValue + ")")

                // Click Calculator segment inside ConfigSelectionArray
                const calcSeg = findSegmentButtons(selector)[2]
                mouseClick(calcSeg, calcSeg.width / 2, calcSeg.height / 2)
                wait(60)
                check(Config.options.sidebar.right.defaultTab === "calculator",
                    "Clicking Calculator segment persisted defaultTab=calculator")

                // Re-select sysmon, then turn off sysmon switch -> defaultTab resets to ""
                const sysSeg = findSegmentButtons(selector)[3]
                mouseClick(sysSeg, sysSeg.width / 2, sysSeg.height / 2)
                wait(60)
                check(Config.options.sidebar.right.defaultTab === "sysmon", "defaultTab=sysmon before toggle off")

                const sysSwitch = findSwitchByText(settingsLoader.item, "System Monitor")
                check(Boolean(sysSwitch), "Found System Monitor switch in SidebarsConfig")
                mouseClick(sysSwitch, sysSwitch.width / 2, sysSwitch.height / 2)
                wait(80)
                check(!Config.options.sidebar.right.enabledWidgets.includes("sysmon"),
                    "System Monitor disabled in enabledWidgets")
                check(Config.options.sidebar.right.defaultTab === "",
                    "Disabling active defaultTab widget reset defaultTab to Remember last")
                check(selector.options.length === 3 && selector.currentValue === "",
                    "Selector dropped disabled sysmon option cleanly")

                // Simulate hand-edited stale defaultTab pointing to disabled "sysmon"
                Config.setNestedValue("sidebar.right.defaultTab", "sysmon")
                wait(60)
                check(selector.currentValue === "",
                    "Selector visually falls back to Remember last for stale disabled widget")
                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactSb.activeSection === 0,
                    "Opening sidebar with disabled defaultTab safely falls back to Controls (got=" + compactSb.activeSection + ")")
                compactLoader.open = false
                GlobalStates.sidebarRightOpen = false
                wait(60)

                // Re-enable sysmon & verify responsive boundary widths (min 360, default 720, max 1100)
                mouseClick(sysSwitch, sysSwitch.width / 2, sysSwitch.height / 2)
                wait(80)
                check(selector.options.length === 4, "Re-enabling sysmon restored 4 options")
                const widths = [360, 720, 1100]
                for (let wi = 0; wi < widths.length; wi++) {
                    settingsHost.width = widths[wi]
                    wait(120)
                    checkSelectorGeometry(selector, "width=" + widths[wi])
                }

                console.info("RIGHT_SIDEBAR_LIFECYCLE_PASS")
            } catch (e) {
                console.error("RIGHT_SIDEBAR_DEFAULT_TAB_FAIL", e.message, e.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        onTriggered: test.runTests()
    }
}
"""


QML_BOOT_CONFIGURED = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.sidebarRight

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Window {
        id: win
        visible: true
        width: 960
        height: 800
        color: "#111820"

        Loader {
            id: compactLoader
            x: 10; y: 10; width: 440; height: 760
            active: false
            property bool open: false
            sourceComponent: CompactSidebarRightContent {
                anchors.fill: parent
                sidebarWidth: width
                panelVisible: compactLoader.open
                externalConnectedSurface: true
            }
        }

        Loader {
            id: bottomLoader
            x: 470; y: 10; width: 400; height: 360
            active: false
            sourceComponent: BottomWidgetGroup {
                anchors.fill: parent
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function runTests() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(Persistent, "ready", true, 5000)

                // Pre-seed stale Persistent state pointing to controls / calc
                Persistent.states.sidebar.compactGroup.sectionId = "controls"
                Persistent.states.sidebar.compactGroup.tab = 0
                Persistent.states.sidebar.bottomGroup.tab = 0

                check(Config.options.sidebar.right.defaultTab === "sysmon",
                    "Boot config preserved defaultTab=sysmon")

                compactLoader.active = true
                bottomLoader.active = true
                tryVerify(() => compactLoader.item !== null && bottomLoader.item !== null, 5000)
                wait(80)

                check(compactLoader.item.activeSection === 2,
                    "Initial boot honored pre-configured defaultTab=sysmon over stale Persistent (got=" + compactLoader.item.activeSection + ")")
                check(bottomLoader.item.selectedTab === 1,
                    "Initial boot honored defaultTab=sysmon in BottomWidgetGroup (got=" + bottomLoader.item.selectedTab + ")")

                compactLoader.open = true
                GlobalStates.sidebarRightOpen = true
                wait(60)
                check(compactLoader.item.activeSection === 2,
                    "First open stays on defaultTab=sysmon (got=" + compactLoader.item.activeSection + ")")

                console.info("RIGHT_SIDEBAR_BOOT_PASS")
            } catch (e) {
                console.error("RIGHT_SIDEBAR_DEFAULT_TAB_FAIL", e.message, e.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        onTriggered: test.runTests()
    }
}
"""


def _prepare_dir(folder: Path, qml_source: str, cfg_payload: dict) -> None:
    for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
        (folder / entry).symlink_to(ROOT / entry)
    (folder / "shell.qml").write_text(qml_source, encoding="utf-8")
    cfg_file = folder / "config/alis/config.json"
    cfg_file.parent.mkdir(parents=True, exist_ok=True)
    cfg_file.write_text(json.dumps(cfg_payload), encoding="utf-8")


def _assert_clean_run(folder: Path, pass_token: str) -> None:
    with private_wayland(folder, isolate_xdg=True) as env:
        if env is None:
            print(f"SKIP: {pass_token} requires private_wayland")
            return
        env = dict(env)
        env.pop("QS_CONFIG_NAME", None)
        env.pop("QS_CONFIG_PATH", None)
        env["XDG_CONFIG_HOME"] = str(folder / "config")
        env["XDG_STATE_HOME"] = str(folder / "state")
        env["XDG_CACHE_HOME"] = str(folder / "cache")
        env["QT_QUICK_BACKEND"] = "software"
        res = run_qs(folder, env, timeout=45)
    out = (res.stdout or "") + "\n" + (res.stderr or "")
    bad_tokens = (
        "RIGHT_SIDEBAR_DEFAULT_TAB_FAIL",
        "ReferenceError:",
        "TypeError:",
        "Unable to assign",
        "Cannot assign",
        "Binding loop",
        "Failed to load configuration",
    )
    if res.returncode != 0 or pass_token not in out or any(t in out for t in bad_tokens):
        print(out)
        raise SystemExit(f"Test {pass_token} failed (rc={res.returncode})")
    print(pass_token)


def main() -> int:
    base_cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    base_cfg["panelFamily"] = "abyss"
    base_cfg["performance"]["reduceAnimations"] = True
    base_cfg["sidebar"]["right"]["enabledWidgets"] = ["calculator", "sysmon"]

    # Case 1: Legacy config missing sidebar.right.defaultTab + Settings UI + lifecycle
    legacy_cfg = json.loads(json.dumps(base_cfg))
    legacy_cfg["sidebar"]["right"].pop("defaultTab", None)
    with tempfile.TemporaryDirectory(prefix="alis-rsb-default-tab-1-") as td:
        folder = Path(td)
        _prepare_dir(folder, QML_LIFECYCLE_AND_SETTINGS, legacy_cfg)
        _assert_clean_run(folder, "RIGHT_SIDEBAR_LIFECYCLE_PASS")

    # Case 2: Pre-configured defaultTab = "sysmon" at initial boot
    boot_cfg = json.loads(json.dumps(base_cfg))
    boot_cfg["sidebar"]["right"]["defaultTab"] = "sysmon"
    with tempfile.TemporaryDirectory(prefix="alis-rsb-default-tab-2-") as td:
        folder = Path(td)
        _prepare_dir(folder, QML_BOOT_CONFIGURED, boot_cfg)
        _assert_clean_run(folder, "RIGHT_SIDEBAR_BOOT_PASS")

    print("RIGHT_SIDEBAR_DEFAULT_TAB_ALL_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
