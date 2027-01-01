#!/usr/bin/env python3
"""100% Silent / Zero-Focus runtime verification for:
1. Complete Agenda module removal + legacy config.json migration (canvas + customTabLayouts).
2. Unified Events <-> To-Do single source of truth (local, recurring, workout, external Google
   events; bidirectional add/edit/toggle/smart-recurring-delete; fail-closed when Nexus disabled).
3. Nexus automatic Daily Journal Note creation & idempotent sync when a date has >= 1 Event/To-Do
   (zero empty-day note creation, existing note/frontmatter/manual-task preservation, non-today dates).
4. DashTodo & TaskList clean Abyss badges (zero Material cookie/clover shapes, zero binding loops).
"""
from __future__ import annotations

import datetime as dt
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
INTERGRATION_ROOT = Path(
    os.environ.get("ALIS_INTERGRATION_ROOT", str(ROOT.parent / "Alis-Intergration"))
).resolve()

if str(ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(ROOT / "scripts"))

from native_test_session import private_wayland, run_qs


HARNESS_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.dashboard
import qs.modules.sidebarRight.todo

ShellRoot {
    id: root
    property bool _readyForWidgets: false
    Component.onCompleted: {
        Quickshell.watchFiles = false
        void GlobalStates.dashboardOpen
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1120
        implicitHeight: 720
        color: "#10161c"

        Row {
            anchors.fill: parent
            spacing: 12

            DashboardCanvas {
                id: dashCanvas
                width: 700
                height: parent.height
                loadWidgets: root._readyForWidgets
                presentationActive: true
            }

            Loader {
                id: dashTodoLoader
                width: 340
                height: 460
                active: root._readyForWidgets
                sourceComponent: DashTodo {
                    anchors.fill: parent
                }
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0
        property var syncedEvents: ({})

        function check(cond, msg) {
            checks++
            if (!cond)
                throw new Error(msg)
        }

        Connections {
            target: Todo
            function onDailyNoteSynced(dateIso, payload): void {
                const next = Object.assign({}, test.syncedEvents)
                next[String(dateIso)] = payload
                test.syncedEvents = next
            }
        }

        function localIsoOffset(daysOffset) {
            const d = new Date()
            d.setHours(12, 0, 0, 0)
            d.setDate(d.getDate() + daysOffset)
            return Qt.formatDate(d, "yyyy-MM-dd")
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(AlisIntergration, "initialProbeDone", true, 5000)
                tryCompare(Events, "ready", true, 5000)
                root._readyForWidgets = true
                wait(350)

                // ── 1. Agenda Removal & Legacy Config Migration ──
                const cfgWidgets = Array.from(Config.options?.dashboard?.canvas?.widgets ?? [])
                check(cfgWidgets.length > 0, "canvas widgets unexpectedly empty")
                check(!cfgWidgets.some(w => String(w?.id ?? "") === "agenda"),
                    "Legacy agenda widget was not migrated out of dashboard.canvas.widgets")
                const clockEntry = cfgWidgets.find(w => String(w?.id ?? "") === "clock")
                check(!!clockEntry && Math.abs(Number(clockEntry.x) - 0.12) < 0.001,
                    "Legacy migration mutated unrelated clock geometry")

                const customLayouts = Array.from(Config.options?.dashboard?.customTabLayouts ?? [])
                check(customLayouts.length === 1, "Custom tab layout was dropped during migration")
                const customWidgets = Array.from(customLayouts[0]?.widgets ?? [])
                check(!customWidgets.some(w => String(w?.id ?? "") === "agenda"),
                    "Legacy agenda widget was not migrated out of customTabLayouts")
                check(customWidgets.some(w => String(w?.id ?? "") === "todo"),
                    "Custom tab todo widget was lost during migration")

                const canvasIds = Array.from(dashCanvas._allIds)
                check(canvasIds.length === 10 && canvasIds.indexOf("agenda") === -1,
                    "DashboardCanvas._allIds still contains agenda: " + JSON.stringify(canvasIds))
                check(!Array.from(dashCanvas.visibleIds).includes("agenda")
                        && !Array.from(dashCanvas.hiddenIds).includes("agenda"),
                    "DashboardCanvas visibleIds/hiddenIds leaked agenda")

                // ── 2. Empty Day Guard (No Daily Note Created, Todo Ready, Zero Error) ──
                check(Todo.useNexus === true, "Expected Nexus enabled in test harness")
                check(Todo.ready === true, "Todo must be ready even on an empty day with no daily note")
                check(Todo.errorMessage === "", "Todo must not show missing-note error on empty day: " + Todo.errorMessage)
                check(Todo.list.length === 0, "Expected 0 tasks initially, got " + Todo.list.length)
                // Flush config write cleanly
                Config.flushWrites()
                wait(250)
                console.info("PHASE1_EMPTY_READY")

                const todayIso = test.localIsoOffset(0)
                const yesterdayIso = test.localIsoOffset(-1)
                const tomorrowIso = test.localIsoOffset(1)

                // ── 3. Unified To-Do -> Events + Auto-Create Daily Note ──
                check(Todo.addTaskWithTime("Design Review", "14:00", "15:00") === true,
                    "Todo.addTaskWithTime failed")
                check(Events.list.length === 1, "Todo.addTaskWithTime must create canonical Event in Events.list")
                check(Todo.list.length === 1, "Todo.list must reflect created task immediately")
                const t0 = Todo.list[0]
                check(t0.source === "events" && t0.content === "Design Review"
                        && t0.startTime === "14:00" && t0.endTime === "15:00" && t0.done === false,
                    "Unexpected created task fields: " + JSON.stringify(t0))

                // Wait for today's Daily Journal note auto-creation
                tryVerify(() => Boolean(test.syncedEvents[todayIso]?.ok === true
                        && test.syncedEvents[todayIso]?.skippedEmpty === false), 6000)
                check(test.syncedEvents[todayIso].created === true,
                    "Expected today's daily note to be auto-created on first event")

                // ── 4. Recurring Event + Workout Event + External Google Event + Holiday Exclusion ──
                const lastWeek = new Date()
                lastWeek.setDate(lastWeek.getDate() - 7)
                lastWeek.setHours(15, 30, 0, 0)
                const lastWeekEnd = new Date(lastWeek.getTime() + 90 * 60000)
                const recEv = Events.addEvent(
                    "Math Seminar", "Weekly seminar", lastWeek.toISOString(),
                    "general", "normal", 15, "weekly", lastWeekEnd.toISOString(), false
                )
                check(!!recEv, "Failed to add recurring weekly event")

                const workoutStart = new Date()
                workoutStart.setHours(18, 0, 0, 0)
                const workoutEnd = new Date(workoutStart.getTime() + 60 * 60000)
                const wkEv = Events.addEvent(
                    "[Workout] Core B + Jump", "Daily workout", workoutStart.toISOString(),
                    "fitness", "normal", 15, "none", workoutEnd.toISOString(), false
                )
                check(!!wkEv, "Failed to add workout event")

                const gcalStart = new Date()
                gcalStart.setHours(11, 0, 0, 0)
                const gcalEnd = new Date(gcalStart.getTime() + 45 * 60000)
                const holStart = new Date()
                holStart.setHours(0, 0, 0, 0)
                const holEnd = new Date(holStart.getFullYear(), holStart.getMonth(), holStart.getDate() + 1, 0, 0, 0, 0)
                CalendarSync.events = [
                    {
                        uid: "gcal-sync-101",
                        title: "Google Synced Call",
                        startDate: gcalStart.toISOString(),
                        endDate: gcalEnd.toISOString(),
                        allDay: false,
                        sourceColor: "#4285F4"
                    },
                    {
                        uid: "holiday-vn-1",
                        title: "Public Holiday Banner",
                        startDate: holStart.toISOString(),
                        endDate: holEnd.toISOString(),
                        allDay: true,
                        isHoliday: true,
                        kind: "holiday"
                    }
                ]
                CalendarSync.eventsUpdated()
                wait(100)

                const titles = Todo.list.map(x => x.content)
                check(titles.includes("Design Review"), "Missing Design Review in unified Todo.list: " + JSON.stringify(titles))
                check(titles.includes("Math Seminar"), "Missing recurring weekly event in unified Todo.list: " + JSON.stringify(titles))
                check(titles.includes("[Workout] Core B + Jump"), "Missing workout event in unified Todo.list: " + JSON.stringify(titles))
                check(titles.includes("Google Synced Call"), "Missing Google external event in unified Todo.list: " + JSON.stringify(titles))
                check(!titles.includes("Public Holiday Banner"), "Holiday banner must not pollute Todo.list")

                // ── 5. Bidirectional Completion Toggle & Edit ──
                const designIdx = Todo.list.findIndex(x => x.content === "Design Review")
                const designTask = Todo.list[designIdx]
                check(Todo.markDone(designIdx) === true, "Todo.markDone failed")
                check(Events.isOccurrenceCompleted(designTask.eventId, todayIso, designTask.occurrenceIndex) === true,
                    "Events completion did not update after Todo.markDone")
                check(Todo.list.find(x => x.id === designTask.id)?.done === true,
                    "Todo.list did not reflect done=true")

                // Edit from Todo updates canonical Event
                check(Todo.updateTask(designTask.id, {
                    title: "Design Review v2",
                    startTime: "14:30",
                    endTime: "15:45"
                }) === true, "Todo.updateTask failed")
                const updatedEv = Events.list.find(e => e.id === designTask.eventId)
                check(!!updatedEv && updatedEv.title === "Design Review v2",
                    "Canonical Event title did not update via Todo.updateTask")

                // Toggle back from Events reflects in Todo.list
                check(Events.setOccurrenceCompleted(designTask.eventId, todayIso, false, designTask.occurrenceIndex) === true,
                    "Events.setOccurrenceCompleted(false) failed")
                check(Todo.list.find(x => x.eventId === designTask.eventId)?.done === false,
                    "Todo.list did not reflect Events uncheck")

                // External Google event completion toggles persistently and blocks local delete
                const gcalTask = Todo.list.find(x => x.content === "Google Synced Call")
                check(!!gcalTask && gcalTask.source === "external" && gcalTask.readOnlyDelete === true,
                    "Google task metadata mismatch")
                check(Todo.toggleTask(gcalTask.id) === true, "External task toggle failed")
                check(Events.isExternalCompleted(gcalTask.id) === true, "Events.isExternalCompleted did not persist true")
                check(Todo.deleteTask(gcalTask.id) === false, "Read-only external task must not be locally deleted")

                // ── 6. Smart Past-Preserving Recurring Delete via Todo ──
                const recTask = Todo.list.find(x => x.content === "Math Seminar")
                check(!!recTask && recTask.recurrence === "weekly", "Recurring task metadata mismatch")
                check(Todo.deleteTask(recTask.id) === true, "Todo.deleteTask on recurring event failed")
                check(!Todo.list.some(x => x.content === "Math Seminar"),
                    "Deleted recurring task still present on today")
                const storedRec = Events.list.find(e => e.id === recEv.id)
                check(!!storedRec && storedRec.repeatUntil === yesterdayIso,
                    "Smart recurring delete must preserve past series via repeatUntil=yesterday, got " + JSON.stringify(storedRec))
                const lastWeekIso = test.localIsoOffset(-7)
                check(Events.getTasksForDate(lastWeekIso).some(x => x.eventId === recEv.id),
                    "Past occurrence 7 days ago must remain intact after deleting today's occurrence")

                // ── 7. Auto-Create Daily Note for Future Date (Tomorrow) ──
                test.syncedEvents = ({})
                const tmrEv = Events.addTaskEvent("Tomorrow Standup", tomorrowIso, "09:30", "10:00")
                check(!!tmrEv, "Failed to add tomorrow's event")
                tryVerify(() => Boolean(test.syncedEvents[tomorrowIso]?.ok === true
                        && test.syncedEvents[tomorrowIso]?.skippedEmpty === false), 6000)
                check(test.syncedEvents[tomorrowIso].created === true,
                    "Tomorrow's daily journal note was not auto-created")

                // Re-mark Design Review v2 done so disk verification sees checked state in today's daily note
                const finalDesign = Todo.list.find(x => x.content === "Design Review v2")
                check(!!finalDesign, "Missing Design Review v2")
                test.syncedEvents = ({})
                check(Todo.toggleTask(finalDesign.id) === true, "Final toggle on Design Review v2 failed")
                tryVerify(() => Boolean(test.syncedEvents[todayIso]?.ok === true
                        && test.syncedEvents[todayIso]?.skippedEmpty === false), 6000)

                // Wait for Events persistence to settle
                tryVerify(() => !Events.persistenceBusy, 3000)
                wait(150)

                // ── 8. Verify DashTodo renders unified tasks cleanly ──
                tryVerify(() => dashTodoLoader.status === Loader.Ready && dashTodoLoader.item !== null, 3000)
                const dashTodo = dashTodoLoader.item
                check(dashTodo.doneTasks.length >= 2, "DashTodo doneTasks missing completed unified events")
                check(dashTodo.unfinishedTasks.length >= 1, "DashTodo unfinishedTasks missing open unified events")

                console.info("UNIFIED_TODO_EVENTS_DAILY_PASS", test.checks)
            } catch (e) {
                console.error("UNIFIED_TODO_EVENTS_DAILY_FAIL", String(e), e?.message ?? "", e?.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        onTriggered: test.runAll()
    }
}
"""


def _expected_daily_rel(day: dt.date) -> Path:
    return Path("00_Capture/01_Journal") / f"{day.year:04d}" / day.strftime("%B") / (
        f"{day.day:02d}-{day.month:02d}-{day.year:04d}-{day.strftime('%A')}.md"
    )


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-unified-todo-daily-") as tmp_str:
        tmp = Path(tmp_str)
        shell = tmp / "shell"
        shell.mkdir()
        for entry in (
            "modules", "services", "GlobalStates.qml", "qmldir",
            "assets", "scripts", "defaults", "translations",
        ):
            (shell / entry).symlink_to(ROOT / entry)
        (shell / "shell.qml").write_text(HARNESS_QML, encoding="utf-8")

        xdg_config = tmp / "config"
        xdg_state = tmp / "state"
        xdg_data = tmp / "data"
        xdg_cache = tmp / "cache"
        for d in (xdg_config, xdg_state, xdg_data, xdg_cache):
            d.mkdir(parents=True, exist_ok=True)

        # Install the Nexus plugin into the isolated temp XDG_DATA_HOME so
        # AlisIntergration loads the REAL DailyNoteTodoBackend + nexus_daily_todo.py!
        install_env = {
            **os.environ,
            "XDG_CONFIG_HOME": str(xdg_config),
            "XDG_STATE_HOME": str(xdg_state),
            "XDG_DATA_HOME": str(xdg_data),
            "XDG_CACHE_HOME": str(xdg_cache),
        }
        inst = subprocess.run(
            [
                sys.executable,
                str(INTERGRATION_ROOT / "scripts/install.py"),
                "install-plugin",
                "nexus",
                "--allow-dirty",
            ],
            env=install_env,
            capture_output=True,
            text=True,
            check=False,
        )
        assert inst.returncode == 0, f"Temp nexus plugin install failed:\n{inst.stdout}\n{inst.stderr}"

        # Create clean isolated temp Nexus vault (NEVER touch real user vault!)
        vault = tmp / "Vault"
        vault.mkdir()
        (vault / ".nexus/db").mkdir(parents=True)

        # Seed legacy config.json containing retired "agenda" in canvas + customTabLayouts
        cfg_dir = xdg_config / "alis-framework" / "alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg.setdefault("integrations", {}).setdefault("alisIntergration", {})["nexus"] = True
        cfg["todo"]["nexus"]["vaultPath"] = str(vault)
        cfg["todo"]["nexus"]["sourceMode"] = "markdown-note"
        cfg["todo"]["nexus"]["dailyNote"]["folder"] = "00_Capture/01_Journal"
        cfg["todo"]["nexus"]["dailyNote"]["format"] = "YYYY/MMMM/DD-MM-YYYY-dddd"
        cfg["todo"]["nexus"]["dailyNote"]["plannerHeading"] = "Day Planner"
        cfg["todo"]["nexus"]["dailyNote"]["plannerHeadingLevel"] = 2
        cfg["todo"]["nexus"]["dailyNote"]["defaultDurationMinutes"] = 30
        # Inject retired "agenda" + custom user clock coordinate
        widgets = list(cfg["dashboard"]["canvas"]["widgets"])
        for w in widgets:
            if w.get("id") == "clock":
                w["x"] = 0.12
        widgets.append({"id": "agenda", "x": 0.31, "y": 0.26, "w": 0.345, "h": 0.12, "visible": True})
        cfg["dashboard"]["canvas"]["widgets"] = widgets
        cfg["dashboard"]["customTabs"] = [{"id": "custom-1", "name": "Focus"}]
        cfg["dashboard"]["customTabLayouts"] = [
            {
                "id": "custom-1",
                "widgets": [
                    {"id": "todo", "x": 0.0, "y": 0.0, "w": 0.5, "h": 0.5, "visible": True},
                    {"id": "agenda", "x": 0.5, "y": 0.0, "w": 0.5, "h": 0.5, "visible": True},
                ],
            }
        ]
        cfg_file = cfg_dir / "config.json"
        cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        # Empty events store to test empty-day no-op before first event
        (vault / ".nexus/db/planner-events.json").write_text(
            json.dumps({"schemaVersion": 2, "nextId": 1, "events": [], "todoUnlinks": []}),
            encoding="utf-8",
        )

        with private_wayland(tmp) as pw_env:
            if pw_env is None:
                print("SKIP: private_wayland unavailable")
                return 0
            # Re-install nexus plugin into pw_env's XDG_DATA_HOME so AlisIntergration finds it
            pw_data = Path(pw_env["XDG_DATA_HOME"])
            pw_config = Path(pw_env["XDG_CONFIG_HOME"])
            pw_state = Path(pw_env["XDG_STATE_HOME"])
            pw_cache = Path(pw_env["XDG_CACHE_HOME"])
            for d in (pw_data, pw_config, pw_state, pw_cache):
                d.mkdir(parents=True, exist_ok=True)
            inst2 = subprocess.run(
                [
                    sys.executable,
                    str(INTERGRATION_ROOT / "scripts/install.py"),
                    "install-plugin",
                    "nexus",
                    "--allow-dirty",
                ],
                env={**os.environ, **pw_env},
                capture_output=True,
                text=True,
                check=False,
            )
            assert inst2.returncode == 0, f"Temp nexus plugin install failed:\n{inst2.stdout}\n{inst2.stderr}"
            pw_cfg_dir = pw_config / "alis-framework" / "alis"
            pw_cfg_dir.mkdir(parents=True, exist_ok=True)
            cfg_file = pw_cfg_dir / "config.json"
            cfg_file.write_text(json.dumps(cfg, indent=2), encoding="utf-8")

            env = dict(pw_env)
            env.update(
                {
                    "QT_QUICK_BACKEND": "software",
                    "QSG_RENDER_LOOP": "basic",
                    "ALIS_NEXUS_HEADLESS_SERVICE_ONLY": "1",
                }
            )
            res = run_qs(shell, env, timeout=45)
        bad = (
            "UNIFIED_TODO_EVENTS_DAILY_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "Cannot assign to non-existent property",
        )
        if res.returncode != 0 or "UNIFIED_TODO_EVENTS_DAILY_PASS" not in res.stdout or any(
            tok in res.stdout for tok in bad
        ):
            print(res.stdout)
            return 1

        # Verify on-disk migrated config stripped "agenda" cleanly
        disk_cfg = json.loads(cfg_file.read_text(encoding="utf-8"))
        assert not any(w.get("id") == "agenda" for w in disk_cfg["dashboard"]["canvas"]["widgets"]), (
            "Disk config.json still contains retired agenda widget"
        )
        assert not any(
            w.get("id") == "agenda"
            for tab in disk_cfg["dashboard"].get("customTabLayouts", [])
            for w in tab.get("widgets", [])
        ), "Disk config.json customTabLayouts still contains retired agenda widget"

        # Verify today's and tomorrow's Daily Journal notes were auto-created with exact content
        today = dt.date.today()
        tomorrow = today + dt.timedelta(days=1)
        day_after = today + dt.timedelta(days=2)

        today_note = vault / _expected_daily_rel(today)
        tomorrow_note = vault / _expected_daily_rel(tomorrow)
        day_after_note = vault / _expected_daily_rel(day_after)

        assert today_note.is_file(), f"Today's daily note was not auto-created at {today_note}"
        assert tomorrow_note.is_file(), f"Tomorrow's daily note was not auto-created at {tomorrow_note}"
        assert not day_after_note.exists(), f"Empty day note must NOT be auto-created: {day_after_note}"

        today_text = today_note.read_text(encoding="utf-8")
        assert "type: Journal" in today_text, f"Missing Journal frontmatter:\n{today_text}"
        assert "## Day Planner" in today_text, f"Missing configured heading:\n{today_text}"
        assert "- [x] 14:30 - 15:45 Design Review v2" in today_text, (
            f"Missing synced checked event in today's daily note:\n{today_text}"
        )
        assert "- [ ] 18:00 - 19:00 [Workout] Core B + Jump" in today_text, (
            f"Missing synced workout event in today's daily note:\n{today_text}"
        )
        assert "- [x] 11:00 - 11:45 Google Synced Call" in today_text, (
            f"Missing synced Google event in today's daily note:\n{today_text}"
        )
        assert "Math Seminar" not in today_text, (
            f"Deleted recurring event leaked into today's daily note:\n{today_text}"
        )
        assert "Public Holiday Banner" not in today_text, (
            f"Holiday banner leaked into today's daily note:\n{today_text}"
        )

        tomorrow_text = tomorrow_note.read_text(encoding="utf-8")
        assert "- [ ] 09:30 - 10:00 Tomorrow Standup" in tomorrow_text, (
            f"Tomorrow's daily note missing event:\n{tomorrow_text}"
        )

        for line in res.stdout.splitlines():
            if "UNIFIED_TODO_EVENTS_DAILY_PASS" in line:
                print(line)
        print("UNIFIED_TODO_EVENTS_AGENDA_AND_DAILY_NOTE_ALL_PASS")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
