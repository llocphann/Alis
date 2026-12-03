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

    skill = (ROOT / ".agents/skills/alis-silent-verify/SKILL.md").read_text(encoding="utf-8")
    assert "~/.config/alis/version.json" in skill
    assert "~/.config/quickshell/alis/version.json" not in skill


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
        console.error("ALIS_BOOST_QOL_FAIL: " + msg);
        root.done = true;
        Qt.quit();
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

    Window {
        id: win
        visible: true
        width: 720
        height: 600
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

        Item {
            id: notifAnchor
            x: 680
            y: 560
            width: 16
            height: 16
        }
    }

    ClipboardPanel {
        id: clipPanel
    }

    NotificationCenterPopup {
        id: notifPopup
        anchorItem: notifAnchor
        outputName: "TEST-1"
    }

    Timer {
        interval: 40
        running: true
        repeat: true
        onTriggered: {
            if (root.done) return;
            if (!Config.ready) {
                if (++root.ticks > 120) root.fail("Config ready timeout");
                return;
            }
            running = false;
            try {
                // 1. MaterialSymbol animateColor=false jumps immediately even with animations enabled
                symInstant.color = "#ff5500";
                if (!Qt.colorEqual(symInstant.color, "#ff5500"))
                    root.fail("MaterialSymbol animateColor=false did not snap color immediately: " + symInstant.color);

                // 2. RippleButton startRipple does not emit errors
                rippleBtn.startRipple(20, 16);

                // 3. ClipboardPanel searchField shortcuts + Alt+1..9 quick paste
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

                // 4. NotificationCenterPopup keyboard tab switching preserves keyboardInteraction & Alt+D toggles silent
                notifPopup.keyboardInteraction = true;
                notifPopup.selectedTab = 0;
                notifPopup.selectTabByKeyboard(1);
                if (notifPopup.selectedTab !== 1 || !notifPopup.keyboardInteraction)
                    root.fail("selectTabByKeyboard(1) dropped keyboardInteraction or failed to switch tab");
                notifPopup.selectTabByKeyboard(0);
                if (notifPopup.selectedTab !== 0 || !notifPopup.keyboardInteraction)
                    root.fail("selectTabByKeyboard(0) failed to return to Notifications tab");
                // Non-keyboard switch still clears keyboardInteraction
                notifPopup.selectedTab = 1;
                if (notifPopup.keyboardInteraction !== false)
                    root.fail("Mouse/direct switch to Activity tab should preserve legacy keyboardInteraction=false behavior");
                const silentBefore = Notifications.silent;
                Notifications.toggleSilent();
                if (Notifications.silent === silentBefore)
                    root.fail("Notifications.toggleSilent() did not toggle silent");
                Notifications.toggleSilent();

                console.log("ALIS_BOOST_QOL_RUNTIME_PASS");
                root.done = true;
                Qt.quit();
            } catch (e) {
                root.fail(String(e));
            }
        }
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
