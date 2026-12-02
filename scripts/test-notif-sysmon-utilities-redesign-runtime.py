#!/usr/bin/env python3
"""Silent headless/private-wayland runtime verification for:
1) Notification Popup hover-expand + reworked buttons + clear-all sweep animation
2) Right Sidebar SysMon 2-line Network graph + Battery Health History card
3) Quick Actions AbyssUtilitiesPopup 4-tab modern redesign
"""
from __future__ import annotations

import json
import shutil
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import native_test_session  # noqa: E402

TEST_SHELL_QML = r'''pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.notificationCenter
import qs.modules.sidebarRight.sysmon
import qs.modules.abyss.content
import qs.modules.screenCorners

FloatingWindow {
    id: win
    visible: true
    implicitWidth: 1400
    implicitHeight: 860

    Item {
        id: quickNotesAnchor
        x: 8; y: 480; width: 24; height: 24
        property bool containsMouse: false
    }

    Item {
        id: quickNotesHost
        x: 40; y: 480; width: 420; height: 320
        visible: true
    }

    QuickNotesPopup {
        id: quickNotesPopup
        anchorItem: quickNotesAnchor
        embeddedHost: quickNotesHost
    }

    NotificationCenterContent {
        id: notifPopupContent
        popupPresentation: true
        x: 0; y: 0
        width: 390
        height: 460
    }

    SysMonWidget {
        id: sysmon
        x: 410; y: 0
        width: 360
        height: 760
    }

    AbyssUtilitiesPopup {
        id: utilities
        x: 790; y: 0
        outputName: "eDP-1"
    }

    Process { id: notifySender }

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0

        function check(cond, msg) {
            if (!cond) throw Error(msg)
            checks++
        }

        function findChild(item, objectName) {
            if (!item) return null
            if (item.objectName === objectName) return item
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i) {
                const found = findChild(kids[i], objectName)
                if (found) return found
            }
            if (item.contentItem) {
                const found = findChild(item.contentItem, objectName)
                if (found) return found
            }
            return null
        }

        function findListView(item) {
            if (!item) return null
            if (item.clearAllWithAnimation !== undefined) return item
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i) {
                const found = findListView(kids[i])
                if (found) return found
            }
            return null
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)

                // ── 1. Notifications Popup compact + hover-expand + Clear-All sweep ──
                Notifications.ensureInitialized()
                tryVerify(() => Notifications._historyReady === true, 3000)
                Notifications.sendInternal({
                    appName: "RedesignTestA",
                    summary: "Summary Alpha",
                    body: "Detailed line one that expands when hovered cleanly",
                    suppressSound: true,
                    actions: [{ identifier: "open", text: "Open" }]
                })
                Notifications.sendInternal({
                    appName: "RedesignTestB",
                    summary: "Summary Beta",
                    body: "Second group card without custom actions",
                    suppressSound: true
                })

                const lv = findListView(notifPopupContent)
                check(lv !== null, "NotificationListView missing inside NotificationCenterContent")
                check(lv.preferExpanded === false && lv.hoverExpand === true, "Popup NotificationCenterContent must use compact hoverExpand")
                tryVerify(() => lv.count === 2, 3000)
                check(lv.count === 2, "Expected 2 notification groups, got " + lv.count)

                const firstGroup = lv.itemAtIndex(0)
                check(firstGroup !== null, "First NotificationGroup delegate missing")
                check(firstGroup.detailsShown === false, "Popup group must start compact (not expanded)")

                // Hover first card -> detailsShown turns true
                mouseMove(firstGroup, firstGroup.width * 0.5, firstGroup.height * 0.5)
                tryVerify(() => firstGroup.detailsShown === true, 1200)
                check(firstGroup.headerActionsVisible === true, "Reworked inline header actions should show on hover")

                // Clear all sweep animation
                lv.clearAllWithAnimation()
                check(lv.clearingAll === true, "clearAllWithAnimation must enter clearingAll state")
                tryVerify(() => !lv.clearingAll && Notifications.list.length === 0, 2500)

                // ── 2. SysMonWidget: Combined RAM+Swap & 2-line Network Graph & Battery Health History ──
                GlobalStates.sidebarRightOpen = true
                ResourceUsage.memoryUsageHistory = [0.34, 0.36, 0.38, 0.37]
                ResourceUsage.swapUsageHistory = [0.10, 0.12, 0.14, 0.15]
                ResourceUsage.networkRxHistory = [1024, 45000, 128000, 92000]
                ResourceUsage.networkTxHistory = [512, 12000, 34000, 18000]
                ResourceUsage.networkRxBytesPerSec = 92000
                ResourceUsage.networkTxBytesPerSec = 18000

                // Wait for initial async Battery FileView / telemetry load, then seed synthetic 2-point trend
                tryVerify(() => Battery._historyLoaded, 3000)
                wait(150)
                Battery._applyParsedUevent(Battery.parseUeventText(
                    "POWER_SUPPLY_PRESENT=1\n" +
                    "POWER_SUPPLY_STATUS=Discharging\n" +
                    "POWER_SUPPLY_CAPACITY=75\n" +
                    "POWER_SUPPLY_ENERGY_FULL_DESIGN=40000000\n" +
                    "POWER_SUPPLY_ENERGY_FULL=34000000\n" +
                    "POWER_SUPPLY_ENERGY_NOW=25500000\n" +
                    "POWER_SUPPLY_MANUFACTURER=TESTBAT\n" +
                    "POWER_SUPPLY_MODEL_NAME=M1\n" +
                    "POWER_SUPPLY_SERIAL_NUMBER=42\n" +
                    "POWER_SUPPLY_CYCLE_COUNT=210\n"
                ))
                const key = Battery.batteryIdentityKey
                Battery._historyDb.batteries[key] = {
                    identity: key,
                    samples: [
                        { t: 1790000000, h: 86.2, c: 195, f: 34.5 },
                        { t: 1795000000, h: 85.0, c: 210, f: 34.0 }
                    ]
                }
                Battery._syncActiveHistoryView()
                wait(120)

                const memGraph = findChild(sysmon, "sysmonMemoryGraph")
                check(memGraph !== null && memGraph.width > 200 && memGraph.height >= 46,
                    "SysMon combined RAM+Swap graph missing or zero-sized: " + (memGraph ? (memGraph.width + "x" + memGraph.height) : "null"))

                const netGraph = findChild(sysmon, "sysmonNetworkGraph")
                check(netGraph !== null && netGraph.width > 200 && netGraph.height >= 46,
                    "SysMon 2-line network graph missing or zero-sized: " + (netGraph ? (netGraph.width + "x" + netGraph.height) : "null"))

                const batCard = findChild(sysmon, "batteryHistoryCard")
                const batSpark = findChild(sysmon, "batteryHistorySparkline")
                check(batCard !== null && batCard.visible === true && batSpark !== null && batSpark.width > 200,
                    "SysMon BatteryHistory card invalid: " + (batCard ? batCard.visible : "null"))
                tryVerify(() => batSpark._plottedPoints && batSpark._plottedPoints.length === 2, 2000)

                // ── 3. Utilities Popup redesigned tabs without bottom dots ──
                const tabBar = findChild(utilities, "utilitiesTabBar")
                const dots = findChild(utilities, "utilitiesPageIndicators")
                check(tabBar !== null && tabBar.width > 400 && dots === null, "Utilities top tab bar missing or bottom indicators still present")
                for (let p = 0; p < 4; ++p) {
                    utilities.currentPage = p
                    tryVerify(() => utilities.currentPage === p && utilities.currentFeature !== null, 1500)
                }

                // ── 4. Quick Notes & Timers sub-tab trays stay open across sub-tab clicks and auto-hide cleanly ──
                check(quickNotesPopup.presentationActive === true, "Embedded QuickNotesPopup must be active")
                quickNotesPopup.holdNotesTray()
                check(quickNotesPopup.notesTrayOpen === true, "Notes & To-do sub-tab tray must open on hold")
                quickNotesPopup.selectedNotesTab = 1
                check(quickNotesPopup.notesTrayOpen === true,
                    "Clicking/switching Notes -> To-do sub-tab must NOT immediately collapse the sub-tab tray")
                quickNotesPopup.selectedNotesTab = 0
                check(quickNotesPopup.notesTrayOpen === true,
                    "Switching To-do -> Notes sub-tab must keep the sub-tab tray open cleanly")
                quickNotesPopup.selectedMainTab = 1
                check(quickNotesPopup.notesTrayOpen === false && quickNotesPopup.timersTrayOpen === false,
                    "Timers sub-tab tray must start hidden before hovering main tabs")
                quickNotesPopup.holdTimersTray()
                check(quickNotesPopup.timersTrayOpen === true, "Timers sub-tab tray must open on hold")
                quickNotesPopup.selectTimerTab(2)
                check(quickNotesPopup.timersTrayOpen === true && quickNotesPopup.selectedTimerTab === 2,
                    "Clicking a Timers sub-tab must keep the tray open until pointer leaves")
                quickNotesPopup.selectTimerTab(0)
                check(quickNotesPopup.selectedTimerTab === 0, "Timers sub-tab selection must update active mode")

                console.info("REDESIGN_RUNTIME_PASS", checks)
            } catch (error) {
                console.error("REDESIGN_RUNTIME_FAIL", error.message, error.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 150
        running: true
        onTriggered: test.runAll()
    }
}
'''


def main() -> int:
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for redesign runtime test")
        return 0
    with tempfile.TemporaryDirectory(prefix="alis-redesign-test-") as td:
        folder = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "scripts", "assets", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)
        (folder / "shell.qml").write_text(TEST_SHELL_QML, encoding="utf-8")

        with native_test_session.private_wayland(folder, isolate_xdg=True) as env:
            if not env:
                print("SKIP: Private Wayland session unavailable for redesign runtime test")
                return 0
            cfg = folder / "config" / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            defaults = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
            defaults["sounds"]["notifications"] = False
            defaults["panelFamily"] = "abyss"
            (cfg / "config.json").write_text(json.dumps(defaults), encoding="utf-8")
            res = native_test_session.run_qs(folder, env, timeout=30)

        out = res.stdout or ""
        if res.returncode != 0 or "REDESIGN_RUNTIME_PASS" not in out or "REDESIGN_RUNTIME_FAIL" in out:
            raise AssertionError(f"Redesign runtime test failed (rc={res.returncode}):\n{out}")

        for bad in ("TypeError:", "ReferenceError:", "Binding loop", "Unable to assign", "is not a type"):
            if bad in out:
                raise AssertionError(f"QML runtime error ({bad}) detected:\n{out}")

        pass_line = [line for line in out.splitlines() if "REDESIGN_RUNTIME_PASS" in line][-1]
        print(f"PASS: {pass_line.strip()}")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
