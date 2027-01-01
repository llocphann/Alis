#!/usr/bin/env python3
"""Silent regression test: Media OSD never sticks open on Ctrl+Super+Space or no-player/uninitialized opens."""
from __future__ import annotations

import json
import os
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import run_qs  # noqa: E402


def verify_source_contracts() -> None:
    mpris = (ROOT / "services/MprisController.qml").read_text(encoding="utf-8")
    play_pause_blk = mpris.split("function playPause(): void {", 1)[1].split("function previous():", 1)[0]
    assert "const hadPlayer = Boolean(root.activePlayer)" in play_pause_blk
    assert "if (hadPlayer && (Config.options?.osd?.mediaEnabled ?? true))" in play_pause_blk

    media_ind = (ROOT / "modules/onScreenDisplay/indicators/MediaIndicator.qml").read_text(encoding="utf-8")
    invoke_blk = media_ind.split("function invokeMediaAction(action: string): void {", 1)[1].split("onEffectiveTitleChanged:", 1)[0]
    assert "const hadPlayer = Boolean(MprisController.activePlayer)" in invoke_blk
    assert "if (hadPlayer && (Config.options?.osd?.mediaEnabled ?? true))" in invoke_blk

    ctrl = (ROOT / "modules/abyss/AbyssOsdController.qml").read_text(encoding="utf-8")
    assert "function _clearRejectedOpen(kind: string): void" in ctrl
    assert "onActivePlayerChanged()" in ctrl
    assert "property bool _mediaShowing: false" in ctrl

    perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    osd_blk = perimeter.split("id: osd\n", 1)[1].split("AbyssRecordingBody {", 1)[0]
    assert "onEnabledChanged:" in osd_blk
    assert '!enabled && GlobalStates.abyssOsdHoverOutput === window.outputName' in osd_blk
    print("ABYSS_MEDIA_OSD_SOURCE_CONTRACTS_PASS")


def verify_runtime() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-media-osd-autohide-") as td:
        tmp = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "defaults", "translations"):
            (tmp / entry).symlink_to(ROOT / entry)

        cfg_dir = tmp / "config/alis"
        cfg_fw_dir = tmp / "config/alis-framework/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg_fw_dir.mkdir(parents=True, exist_ok=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["panelFamily"] = "abyss"
        data["enabledPanels"] = ["abyssPerimeter", "abyssBar", "abyssOnScreenDisplay"]
        data["bar"] = data.get("bar", {})
        data["bar"]["weather"] = {"enable": False}
        data["osd"] = data.get("osd", {})
        data["osd"]["timeout"] = 300
        data["osd"]["mediaEnabled"] = True
        cfg_payload = json.dumps(data)
        (cfg_dir / "config.json").write_text(cfg_payload, encoding="utf-8")
        (cfg_fw_dir / "config.json").write_text(cfg_payload, encoding="utf-8")

        (tmp / "shell.qml").write_text(
            r'''
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    AbyssOsdController {
        id: ctrl
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(ok, msg) {
            if (!ok) throw new Error(msg)
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                check(ctrl.configured === true, "AbyssOsdController must be configured")

                // 1. Before initialized (< 1500ms), externally toggling osdMediaOpen / osdVolumeOpen
                // MUST be cleared back to false instead of sticking open without a timeout.
                if (!ctrl.initialized) {
                    GlobalStates.osdMediaOpen = true
                    check(GlobalStates.osdMediaOpen === false, "Uninitialized osdMediaOpen stayed stuck true")
                    GlobalStates.osdVolumeOpen = true
                    check(GlobalStates.osdVolumeOpen === false, "Uninitialized osdVolumeOpen stayed stuck true")
                }

                // 2. Wait for initialization
                tryCompare(ctrl, "initialized", true, 3000)

                // Ensure no MPRIS player in isolated sandbox
                check(!MprisController.activePlayer, "Expected null MprisController.activePlayer in sandbox")

                // 3. Ctrl+Super+Space simulation with no active player:
                // showMediaAction, direct osdMediaOpen, and osdRequested("media") must NOT stick open.
                GlobalStates.abyssOsdHoverOutput = "STALE-OUTPUT"
                GlobalStates.showMediaAction("play")
                check(GlobalStates.osdMediaOpen === false, "showMediaAction('play') left osdMediaOpen stuck true without player")
                check(GlobalStates.abyssOsdHoverOutput === "", "Rejected media OSD left stale abyssOsdHoverOutput")

                GlobalStates.osdMediaOpen = true
                check(GlobalStates.osdMediaOpen === false, "Direct osdMediaOpen=true stayed stuck true without player")

                GlobalStates.osdRequested("media")
                check(GlobalStates.osdMediaOpen === false, "osdRequested('media') left osdMediaOpen stuck true without player")

                // 4. osd.mediaEnabled = false must reject media OSD cleanly even with direct triggers
                Config.setNestedValue("osd.mediaEnabled", false)
                GlobalStates.showMediaAction("pause")
                check(GlobalStates.osdMediaOpen === false, "osd.mediaEnabled=false left osdMediaOpen stuck true")
                Config.setNestedValue("osd.mediaEnabled", true)

                // 5. Normal volume OSD auto-hides cleanly after osd.timeout (300ms) and does not stick
                GlobalStates.abyssOsdHoverOutput = "STALE-OUTPUT"
                ctrl.show("volume")
                check(GlobalStates.osdVolumeOpen === true, "Volume OSD did not open")
                check(GlobalStates.abyssOsdHoverOutput === "", "Non-media OSD did not clear stale hover output")
                tryCompare(GlobalStates, "osdVolumeOpen", false, 1500)

                console.info("ABYSS_MEDIA_OSD_AUTOHIDE_PASS")
                Qt.quit()
            } catch (e) {
                console.error("ABYSS_MEDIA_OSD_AUTOHIDE_FAIL", e && e.stack ? e.stack : String(e))
                Qt.exit(1)
            }
        }

        Timer {
            interval: 60
            running: true
            repeat: false
            onTriggered: tc.run()
        }
    }
}
''',
            encoding="utf-8",
        )

        env = dict(os.environ)
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["QT_QUICK_BACKEND"] = "software"

        res = run_qs(tmp, env, timeout=20)
        if res.returncode or "ABYSS_MEDIA_OSD_AUTOHIDE_PASS" not in res.stdout or any(
            err in res.stdout for err in ("ABYSS_MEDIA_OSD_AUTOHIDE_FAIL", "ReferenceError:", "TypeError:", "Binding loop")
        ):
            print("MEDIA OSD AUTOHIDE RUNTIME FAILED:\n", res.stdout)
            return 1
        print("ABYSS_MEDIA_OSD_AUTOHIDE_PASS")
    return 0


def main() -> int:
    verify_source_contracts()
    return verify_runtime()


if __name__ == "__main__":
    raise SystemExit(main())
