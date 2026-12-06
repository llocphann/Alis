#!/usr/bin/env python3
"""Offscreen runtime test: Dashboard loads ONLY the default tab first, then silently preloads other tabs."""
from __future__ import annotations

import hashlib
import json
import os
from pathlib import Path
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def _install_local_music_stub(data_home: Path) -> None:
    base = data_home / "alis-intergration"
    rel = base / "releases" / ("e" * 40)
    rel.mkdir(parents=True, exist_ok=True)
    session_bytes = (ROOT / "assets/alis-intergration-base/AlisSession.qml").read_bytes()
    license_bytes = (ROOT / "assets/alis-intergration-base/LICENSE").read_bytes()
    (rel / "AlisSession.qml").write_bytes(session_bytes)
    (rel / "LICENSE").write_bytes(license_bytes)
    manifest = json.loads((ROOT / "assets/alis-intergration-base/manifest.json").read_text(encoding="utf-8"))
    manifest.update(
        layout="base-v2",
        sourceSha="e" * 40,
        files={
            "AlisSession.qml": hashlib.sha256(session_bytes).hexdigest(),
            "LICENSE": hashlib.sha256(license_bytes).hexdigest(),
        },
    )
    (rel / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
    (base / "current").symlink_to("releases/" + ("e" * 40))
    plugin_dir = base / "plugins/local_music"
    dash_file = plugin_dir / "modules/dashboard/DashboardMusic.qml"
    dash_file.parent.mkdir(parents=True, exist_ok=True)
    dash_bytes = (
        b'import QtQuick\n'
        b'Item { objectName: "dashboardMusic"; property var backend: null; '
        b'property bool presentationActive: false; property bool embeddedSurface: false }\n'
    )
    dash_file.write_bytes(dash_bytes)
    pman = {
        "id": "local_music",
        "hostApi": 1,
        "layout": "plugin-v1",
        "sourceSha": "e" * 40,
        "files": {"modules/dashboard/DashboardMusic.qml": hashlib.sha256(dash_bytes).hexdigest()},
    }
    (plugin_dir / "plugin-manifest.json").write_text(json.dumps(pman), encoding="utf-8")
    (base / "installed-plugins.json").write_text(
        json.dumps({"schemaVersion": 1, "plugins": ["local_music"]}), encoding="utf-8"
    )


def _run_case(default_tab: str) -> None:
    qml = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.dashboard

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    QtObject {
        id: fakeMusic
        property var libraryTracks: []
        property var activeQueue: []
        property var playlists: []
        property var localLyricsLines: []
        property var mprisPlayer: null
        property bool available: false
        property string error: ""
    }

    Window {
        id: win
        visible: true
        width: 1180
        height: 760
        color: "#171a20"

        Loader {
            id: dashLoader
            anchors.fill: parent
            active: false
            sourceComponent: DashboardContent {
                embeddedSurface: true
                presentationActive: true
                musicBackend: fakeMusic
                _bgPreloadSettleMs: 180
                _bgPreloadStepMs: 60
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
            if (!obj)
                return null
            if (obj.objectName === name)
                return obj
            const ch = obj.children || []
            for (let i = 0; i < ch.length; i++) {
                const f = findChild(ch[i], name)
                if (f)
                    return f
            }
            return null
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(AlisIntergration, "localMusicEnabled", true, 5000)
                const expectedDefault = "__DEFAULT_TAB__"
                GlobalStates.dashboardSelectionRestored = false
                GlobalStates.dashboardPageId = "dashboard"
                dashLoader.active = true
                tryVerify(() => dashLoader.status === Loader.Ready && dashLoader.item !== null, 5000)
                const dash = dashLoader.item

                const homeCanvas = findChild(dash, "dashboardHomeCanvas")
                const music = findChild(dash, "dashboardMusicPageLoader")
                const planner = findChild(dash, "dashboardPlannerPageLoader")
                const custom = findChild(dash, "dashboardCustomPageLoader-custom-1")
                check(homeCanvas && music && planner && custom, "Expected Dashboard tabs missing")
                check(dash.currentPageId === expectedDefault,
                    "Initial currentPageId mismatch: got " + dash.currentPageId + " expected " + expectedDefault)

                // Phase 1: ONLY the default tab loads on first open (no eager loading of other tabs!)
                if (expectedDefault === "dashboard") {
                    check(homeCanvas.loadWidgets === true, "Home default tab did not enable widget loading")
                    check(!music.active && !planner.active && !custom.active,
                        "Non-default tabs loaded eagerly on first open: music=" + music.active + " planner=" + planner.active + " custom=" + custom.active)
                } else if (expectedDefault === "weeklyPlanner") {
                    check(planner.active === true, "WeeklyPlanner default tab did not activate on first open")
                    check(homeCanvas.loadWidgets === false && homeCanvas.loadedWidgetCount === 0,
                        "Home widgets loaded eagerly when defaultTabId=weeklyPlanner! count=" + homeCanvas.loadedWidgetCount)
                    check(!music.active && !custom.active,
                        "Non-default music/custom loaded eagerly when defaultTabId=weeklyPlanner!")
                }

                // Wait for default tab readiness
                tryVerify(() => dash._firstSurfaceReady === true, 5000)

                // Test preemption recovery: cancel preload before it finishes, then ensure reopening still completes all tabs
                dash.presentationActive = false
                check(dash._bgPreloadTabId === "", "Closing Dashboard left _bgPreloadTabId active")
                check(Object.keys(dash._bgPreloadFailed).length === 0, "Preempting preload falsely marked tabs failed")
                dash.presentationActive = true

                // Phase 2: After default tab opens and settles, remaining built-in tabs silently preload
                try {
                    tryVerify(() => music.status === Loader.Ready && planner.status === Loader.Ready
                        && homeCanvas.loadWidgets === true
                        && homeCanvas.widgetsReady === true
                        && homeCanvas.loadedWidgetCount === homeCanvas.visibleIds.length
                        && homeCanvas.loadedWidgetCount > 0, 5000)
                } catch (e) {
                    throw new Error("Preload timeout: allowed=" + dash._bgPreloadAllowed
                        + " firstReady=" + dash._firstSurfaceReady
                        + " tabId=" + dash._bgPreloadTabId
                        + " tabSt=" + dash._bgPreloadTabStatus
                        + " failed=" + JSON.stringify(dash._bgPreloadFailed)
                        + " pageIds=" + JSON.stringify(dash.pageIds)
                        + " music=" + music.active + "/" + music.status
                        + " planner=" + planner.active + "/" + planner.status
                        + " home=" + homeCanvas.loadWidgets + "/" + homeCanvas.widgetsReady + "/" + homeCanvas.loadedWidgetCount + "/" + homeCanvas.visibleIds.length
                        + " mem=" + MemoryPressureService.enabled + "/" + MemoryPressureService.currentCommittedAnonMb + "/" + MemoryPressureService.pressureExceeded
                        + " slide=" + dash.pageSlideInFlight)
                }
                check(!custom.active, "Offscreen custom tab must remain unloaded during background preload")

                // Hidden background-preloaded tabs must NOT hold presentationActive or sampling leases
                if (expectedDefault === "dashboard") {
                    check(music.item && music.item.presentationActive === false, "Hidden preloaded music held presentationActive")
                    check(planner.item && planner.item.presentationActive === false, "Hidden preloaded planner held presentationActive")
                    // Switching to preloaded weeklyPlanner must preserve Home widgets warm (no destroy on offscreen!)
                    dash.selectPage("weeklyPlanner")
                    wait(60)
                    check(homeCanvas.loadedWidgetCount === homeCanvas.visibleIds.length && homeCanvas.loadedWidgetCount > 0,
                        "Switching away from Home destroyed already-loaded Home widgets!")
                } else {
                    check(homeCanvas.presentationActive === false, "Hidden preloaded homeCanvas held presentationActive")
                    check(homeCanvas.loadedWidgetCount === homeCanvas.visibleIds.length && homeCanvas.loadedWidgetCount > 0,
                        "Offscreen Home background preload did not actually instantiate Home widgets!")
                    check(music.item && music.item.presentationActive === false, "Hidden preloaded music held presentationActive")
                    check(ResourceUsage._persistentConsumers === 0,
                        "Hidden preloaded Home canvas acquired ResourceUsage sampling lease: " + ResourceUsage._persistentConsumers)
                }

                // Closing Dashboard stops any background preloading cleanly
                dash.presentationActive = false
                check(dash._bgPreloadTabId === "", "Closing Dashboard left _bgPreloadTabId active")

                console.info("DASH_DEFAULT_PRELOAD_PASS", expectedDefault)
            } catch (err) {
                console.error("DASH_DEFAULT_PRELOAD_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 100
        running: true
        repeat: false
        onTriggered: test.run()
    }
}
""".replace("__DEFAULT_TAB__", default_tab)

    with tempfile.TemporaryDirectory(prefix=f"alis-dash-preload-{default_tab}-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(qml, encoding="utf-8")

        with private_wayland(folder) as env:
            if env is None:
                print(f"SKIP: Dashboard preload test ({default_tab}) needs private Niri")
                return
            _install_local_music_stub(folder / "data")
            cfg_file = folder / "config/alis/config.json"
            cfg_file.parent.mkdir(parents=True, exist_ok=True)
            cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            cfg["panelFamily"] = "abyss"
            cfg.setdefault("dashboard", {})["defaultTabId"] = default_tab
            cfg["dashboard"]["customTabs"] = [{"id": "custom-1", "name": "Extra"}]
            cfg["dashboard"]["customTabLayouts"] = []
            cfg.setdefault("dashboard", {}).setdefault("music", {})["enable"] = True
            cfg_file.write_text(json.dumps(cfg), encoding="utf-8")
            res = run_qs(folder, env, timeout=35)
        bad = ("DASH_DEFAULT_PRELOAD_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Failed to load configuration")
        if res.returncode != 0 or f"DASH_DEFAULT_PRELOAD_PASS {default_tab}" not in res.stdout or any(b in res.stdout for b in bad):
            print(res.stdout)
            raise SystemExit(1)
        print(f"DASH_DEFAULT_PRELOAD_PASS {default_tab}")


def main() -> None:
    _run_case("dashboard")
    _run_case("weeklyPlanner")


if __name__ == "__main__":
    main()
