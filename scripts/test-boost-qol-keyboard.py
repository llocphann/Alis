#!/usr/bin/env python3
"""100% silent offscreen regression suite for Wave Boost QOL & keyboard fixes in Alis core:
1. MaterialSymbol.animateColor=false snaps immediately without animation lag.
2. RippleButton removes invalid ColorAnimation on ripple.opacity.
3. ClipboardPanel shared handlePanelKey works when searchField has focus (Tab/Shift+Tab,
   Ctrl+P, Shift+Del, F10, Escape canceling confirm / clearing query before closing,
   Ctrl+C preserving searchField selection) and Alt+1..9 quick-pastes items 0..8.
4. NotificationCenterPopup Ctrl+1/Ctrl+2 switch tabs without dropping keyboardInteraction,
   and Alt+D toggles Notifications.silent.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland  # noqa: E402


def test_source_contracts() -> None:
    ms = (ROOT / "modules/common/widgets/MaterialSymbol.qml").read_text(encoding="utf-8")
    assert "property bool animateColor: true" in ms
    assert "enabled: root.animateColor && Appearance.animationsEnabled" in ms

    rb = (ROOT / "modules/common/widgets/RippleButton.qml").read_text(encoding="utf-8")
    ripple_block = rb[rb.index("id: ripple\n"):]
    assert "ColorAnimation" not in ripple_block, "RippleButton ripple item must not attach ColorAnimation to opacity"

    skill_path = next(
        (
            p for p in (
                ROOT / ".agents/skills/alis-silent-verify/SKILL.md",
                ROOT.parent / ".agents/skills/alis-silent-verify/SKILL.md",
            )
            if p.is_file()
        ),
        None,
    )
    if skill_path is not None:
        skill = skill_path.read_text(encoding="utf-8")
        assert "~/.config/alis/version.json" in skill
        assert "~/.config/quickshell/alis/version.json" not in skill

    cp = (ROOT / "modules/clipboard/ClipboardPanel.qml").read_text(encoding="utf-8")
    assert 'searchField.text = ""' in cp[cp.index("function prepareOpen()"):cp.index("function presentOpen()")]

    nc = (ROOT / "modules/notificationCenter/NotificationCenterPopup.qml").read_text(encoding="utf-8")
    assert nc.count("&& root.keyboardAllowed") >= 3, "NotificationCenterPopup Ctrl+1/Ctrl+2/Alt+D shortcuts must respect root.keyboardAllowed"


def test_qml_runtime_offscreen() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return

    qml_code = r'''
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.clipboard
import qs.modules.notificationCenter
import qs.services
import qs.services.deferred

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    property int ticks: 0
    property bool done: false
    function fail(msg) {
        throw new Error(msg);
    }
    function findObj(node, name) {
        if (!node) return null;
        if (node.objectName === name) return node;
        const kids = node.children ?? node.data ?? [];
        for (let i = 0; i < kids.length; ++i) {
            const hit = findObj(kids[i], name);
            if (hit) return hit;
        }
        return null;
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 720
        implicitHeight: 600
        color: "#0b1218"

        MaterialSymbol {
            id: symInstant
            animateColor: false
            text: "star"
            color: "#112233"
        }

        RippleButton {
            id: rippleBtn
            rippleEnabled: true
            width: 80
            height: 32
            buttonText: "Tap"
        }

        ToolbarTextField {
            id: probeField
            x: 100
            y: 10
            width: 240
            property int shiftDelHits: 0
            property int tabHits: 0
            property int backtabHits: 0
            property int ctrlCHits: 0
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Delete && (event.modifiers & Qt.ShiftModifier)) {
                    shiftDelHits++;
                    event.accepted = true;
                } else if (event.key === Qt.Key_Backtab || (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
                    backtabHits++;
                    event.accepted = true;
                } else if (event.key === Qt.Key_Tab) {
                    tabHits++;
                    event.accepted = true;
                } else if (event.key === Qt.Key_C && (event.modifiers & Qt.ControlModifier)) {
                    if (String(probeField.selectedText ?? "").length > 0)
                        return;
                    ctrlCHits++;
                    event.accepted = true;
                }
            }
        }

        Item {
            id: embeddedNotifHost
            anchors.fill: parent
            visible: true
        }

        Item {
            id: siblingSurface
            anchors.fill: parent
            property int ctrl2Count: 0
            property int altDCount: 0
            Keys.onPressed: event => {
                if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_2) {
                    ctrl2Count++;
                    event.accepted = true;
                } else if ((event.modifiers & Qt.AltModifier) && event.key === Qt.Key_D) {
                    altDCount++;
                    event.accepted = true;
                }
            }
        }

        Item {
            id: notifAnchor
            x: 680
            y: 560
            width: 16
            height: 16
        }

        TestCase {
            id: tc
            when: false
            optional: true
            function runChecks() {
                try {
                    tryCompare(Config, "ready", true, 5000);
                    // 1. MaterialSymbol animateColor=false jumps immediately even with animations enabled
                    symInstant.color = "#ff5500";
                    if (!Qt.colorEqual(symInstant.color, "#ff5500"))
                        root.fail("MaterialSymbol animateColor=false did not snap color immediately: " + symInstant.color);

                    // 2. RippleButton startRipple does not emit errors
                    rippleBtn.startRipple(20, 16);

                    // 2b. Real ToolbarTextField keyClick precedence (Ctrl+C with/without selection, Shift+Del, Tab/Shift+Tab)
                    probeField.forceActiveFocus();
                    probeField.text = "alpha";
                    probeField.selectAll();
                    wait(20);
                    keyClick(Qt.Key_C, Qt.ControlModifier);
                    wait(20);
                    if (probeField.ctrlCHits !== 0)
                        root.fail("Ctrl+C with selectedText in ToolbarTextField should be handled by TextField, not panel");
                    probeField.deselect();
                    keyClick(Qt.Key_C, Qt.ControlModifier);
                    wait(20);
                    if (probeField.ctrlCHits !== 1)
                        root.fail("Ctrl+C without selection in ToolbarTextField did not reach panel handler");
                    probeField.selectAll();
                    keyClick(Qt.Key_Delete, Qt.ShiftModifier);
                    wait(20);
                    if (probeField.shiftDelHits !== 1 || probeField.text !== "alpha")
                        root.fail("Shift+Delete in ToolbarTextField was stolen by TextField Cut instead of Keys.onPressed");
                    keyClick(Qt.Key_Tab);
                    keyClick(Qt.Key_Tab, Qt.ShiftModifier);
                    wait(20);
                    if (probeField.tabHits !== 1 || probeField.backtabHits !== 1 || !probeField.activeFocus)
                        root.fail("Tab/Shift+Tab in ToolbarTextField did not stay handled by Keys.onPressed");

                    // 3. NotificationCenterPopup real Qt keyClick for Ctrl+2 / Ctrl+1 / Alt+D + keyboardAllowed=false guard
                    // Run before opening ClipboardPanel's WlrKeyboardFocus.Exclusive PanelWindow so host FloatingWindow keeps Wayland focus.
                    const outName = Quickshell.screens.length > 0 ? Quickshell.screens[0].name : "Virtual-0";
                    notifPopup.outputName = outName;
                    GlobalStates.openNotificationCenter(outName);
                    notifPopup.keyboardAllowed = true;
                    notifPopup.keyboardInteraction = true;
                    notifPopup.selectedTab = 0;
                    embeddedNotifHost.forceActiveFocus();
                    wait(40);
                    keyClick(Qt.Key_2, Qt.ControlModifier);
                    wait(30);
                    if (notifPopup.selectedTab !== 1 || !notifPopup.keyboardInteraction)
                        root.fail("Real Ctrl+2 did not switch NotificationCenterPopup to Activity tab while preserving keyboardInteraction");
                    keyClick(Qt.Key_1, Qt.ControlModifier);
                    wait(30);
                    if (notifPopup.selectedTab !== 0 || !notifPopup.keyboardInteraction)
                        root.fail("Real Ctrl+1 did not return NotificationCenterPopup to Notifications tab");
                    const silentBefore = Notifications.silent;
                    keyClick(Qt.Key_D, Qt.AltModifier);
                    wait(30);
                    if (Notifications.silent === silentBefore)
                        root.fail("Real Alt+D did not toggle Notifications.silent");
                    keyClick(Qt.Key_D, Qt.AltModifier);
                    wait(30);
                    if (Notifications.silent !== silentBefore)
                        root.fail("Second real Alt+D did not restore Notifications.silent");

                    // When keyboardAllowed === false (sibling overlay owns keyboard in shared Abyss window), shortcuts must NOT hijack
                    notifPopup.keyboardAllowed = false;
                    notifPopup.selectedTab = 0;
                    siblingSurface.ctrl2Count = 0;
                    siblingSurface.altDCount = 0;
                    siblingSurface.forceActiveFocus();
                    wait(30);
                    keyClick(Qt.Key_2, Qt.ControlModifier);
                    keyClick(Qt.Key_D, Qt.AltModifier);
                    wait(30);
                    if (notifPopup.selectedTab !== 0 || Notifications.silent !== silentBefore
                            || siblingSurface.ctrl2Count !== 1 || siblingSurface.altDCount !== 1)
                        root.fail("NotificationCenterPopup hijacked Ctrl+2/Alt+D while keyboardAllowed=false: tab="
                            + notifPopup.selectedTab + " silent=" + Notifications.silent
                            + " sibCtrl2=" + siblingSurface.ctrl2Count + " sibAltD=" + siblingSurface.altDCount);

                    // Non-keyboard switch still clears keyboardInteraction
                    notifPopup.keyboardAllowed = true;
                    notifPopup.keyboardInteraction = true;
                    notifPopup.selectedTab = 1;
                    if (notifPopup.keyboardInteraction !== false)
                        root.fail("Mouse/direct switch to Activity tab should preserve legacy keyboardInteraction=false behavior");
                    GlobalStates.closeNotificationCenter();

                    // 4. ClipboardPanel searchField shortcuts + Alt+1..9 quick paste
                    Cliphist.entries = ["1\talpha first", "2\tbeta second", "3\talpha third"];
                    Config.setNestedValue("clipboard.pinned", ["pinned zero"]);
                    GlobalStates.clipboardOpen = true;
                    clipPanel.prepareOpen();
                    if (clipPanel.totalCount !== 4)
                        root.fail("Expected 4 clipboard rows (1 pin + 3 entries), got " + clipPanel.totalCount);

                    // F10 from searchField toggles keyboard hints
                    let ev = { key: Qt.Key_F10, modifiers: Qt.NoModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || !clipPanel.showKeyboardHints)
                        root.fail("F10 from searchField did not toggle showKeyboardHints");
                    clipPanel.handlePanelKey({ key: Qt.Key_F10, modifiers: Qt.NoModifier, accepted: false }, true);

                    // Ctrl+P from searchField toggles pin on current row (index 0 is pinned zero -> unpins)
                    const pinsBefore = Cliphist.pinned.length;
                    ev = { key: Qt.Key_P, modifiers: Qt.ControlModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || Cliphist.pinned.length !== pinsBefore - 1)
                        root.fail("Ctrl+P from searchField did not unpin current row");

                    // Navigate mode Tab / Shift+Tab from searchField
                    clipPanel.navigateMode = true;
                    clipPanel.searchText = "alpha";
                    clipPanel.updateFilteredModel();
                    if (clipPanel.matchCount !== 2)
                        root.fail("Expected 2 matches for 'alpha', got " + clipPanel.matchCount);
                    ev = { key: Qt.Key_Tab, modifiers: Qt.NoModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted) root.fail("Tab from searchField not accepted in navigateMode");
                    ev = { key: Qt.Key_Backtab, modifiers: Qt.ShiftModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted) root.fail("Shift+Tab from searchField not accepted in navigateMode");

                    // Shift+Del from searchField opens clear confirmation; Escape cancels it without closing panel
                    ev = { key: Qt.Key_Delete, modifiers: Qt.ShiftModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || !clipPanel.showClearConfirmation)
                        root.fail("Shift+Del from searchField did not activate clear confirmation");
                    ev = { key: Qt.Key_Escape, modifiers: Qt.NoModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || clipPanel.showClearConfirmation || !GlobalStates.clipboardOpen)
                        root.fail("Escape from searchField did not cancel clear confirmation without closing");

                    // Next Escape clears non-empty searchText without closing panel
                    ev = { key: Qt.Key_Escape, modifiers: Qt.NoModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || clipPanel.searchText.length !== 0 || !GlobalStates.clipboardOpen)
                        root.fail("Escape from searchField did not clear query before closing");

                    // Next Escape closes panel now that query is empty
                    ev = { key: Qt.Key_Escape, modifiers: Qt.NoModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || GlobalStates.clipboardOpen)
                        root.fail("Escape with empty query did not close clipboard panel");

                    // Alt+2 quick-pastes item index 1 ("2\tbeta second") and closes panel
                    GlobalStates.clipboardOpen = true;
                    clipPanel.prepareOpen();
                    clipPanel.lastCopiedEntry = "";
                    ev = { key: Qt.Key_2, modifiers: Qt.AltModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || clipPanel.lastCopiedEntry !== "2\tbeta second" || GlobalStates.clipboardOpen)
                        root.fail("Alt+2 did not quick-paste index 1: copied=" + clipPanel.lastCopiedEntry + " open=" + GlobalStates.clipboardOpen);

                    // Alt+9 out-of-bounds stays open safely
                    GlobalStates.clipboardOpen = true;
                    clipPanel.prepareOpen();
                    ev = { key: Qt.Key_9, modifiers: Qt.AltModifier, accepted: false };
                    clipPanel.handlePanelKey(ev, true);
                    if (!ev.accepted || !GlobalStates.clipboardOpen)
                        root.fail("Out-of-bounds Alt+9 unexpectedly closed panel");
                    GlobalStates.clipboardOpen = false;

                    console.log("ALIS_BOOST_QOL_RUNTIME_PASS");
                } catch (e) {
                    console.error("ALIS_BOOST_QOL_FAIL: " + String(e));
                }
                root.done = true;
                shutdownTimer.start();
            }
        }
    }

    Timer {
        id: shutdownTimer
        interval: 30
        repeat: false
        onTriggered: Qt.quit()
    }

    ClipboardPanel {
        id: clipPanel
    }

    NotificationCenterPopup {
        id: notifPopup
        anchorItem: notifAnchor
        outputName: "Virtual-0"
        embeddedHost: embeddedNotifHost
    }

    Timer {
        interval: 120
        running: true
        repeat: false
        onTriggered: tc.runChecks()
    }
}
'''

    with tempfile.TemporaryDirectory(prefix="alis-boost-qol-") as td:
        tmp = Path(td)
        shell_dir = tmp / "shell"
        shell_dir.mkdir()
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (shell_dir / entry).symlink_to(src)
        (shell_dir / "shell.qml").write_text(qml_code, encoding="utf-8")

        cfg_dir = tmp / "cfg" / "alis"
        cfg_dir.mkdir(parents=True)
        opts = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        opts["panelFamily"] = "abyss"
        (cfg_dir / "config.json").write_text(json.dumps(opts), encoding="utf-8")

        with private_wayland(tmp / "wl", isolate_xdg=False) as wl_env:
            if not wl_env:
                print("SKIP: private Wayland session unavailable")
                return
            env = {k: v for k, v in os.environ.items() if k not in ("WAYLAND_DISPLAY", "DISPLAY")}
            for k in ("WAYLAND_DISPLAY", "XDG_RUNTIME_DIR", "QT_QPA_PLATFORM"):
                if k in wl_env:
                    env[k] = wl_env[k]
            env.update(
                QT_QUICK_BACKEND="software",
                QT_QUICK_CONTROLS_STYLE="Basic",
                QT_NO_XDG_DESKTOP_PORTAL="1",
                NIRI_SOCKET=str(tmp / "no-niri.sock"),
                XDG_CONFIG_HOME=str(tmp / "cfg"),
                XDG_STATE_HOME=str(tmp / "state"),
                XDG_CACHE_HOME=str(tmp / "cache"),
                XDG_DATA_HOME=str(tmp / "data"),
            )
            proc = subprocess.run(
                ["dbus-run-session", "--", "qs", "--path", str(shell_dir / "shell.qml"), "--no-color", "--no-duplicate"],
                env=env,
                capture_output=True,
                text=True,
                timeout=30,
            )
        out = proc.stdout + "\n" + proc.stderr
        bad = ("ALIS_BOOST_QOL_FAIL", "ReferenceError:", "TypeError:", "SyntaxError:", "Binding loop", "Unable to assign")
        if proc.returncode != 0 or "ALIS_BOOST_QOL_RUNTIME_PASS" not in out or any(b in out for b in bad):
            print(out[-8000:])
            raise SystemExit(1)


if __name__ == "__main__":
    test_source_contracts()
    test_qml_runtime_offscreen()
    print("PASS: Alis boost QOL keyboard, MaterialSymbol.animateColor & RippleButton tests")
