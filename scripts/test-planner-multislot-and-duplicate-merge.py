#!/usr/bin/env python3
"""Silent headless runtime & persistence test for multi-day/multi-time Weekly Planner
creation/editing, legacy Events compatibility, and duplicate-title Merge vs Separate flows."""
import json
import os
import shutil
import tempfile
from pathlib import Path
from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]
INTERGRATION_ROOT = Path(os.environ.get("ALIS_INTERGRATION_ROOT", str(ROOT.parent / "Alis-Intergration"))).resolve()
if shutil.which("qs") is None:
    print("SKIP: Planner multi-slot test requires Quickshell")
    raise SystemExit(0)

QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.dashboard
import qs.modules.sidebarRight.events
import "./planner_plugin" as PlannerPlugin

ShellRoot {
    id: root
    property int checks: 0
    property int eventsRev: 0
    Component.onCompleted: Quickshell.watchFiles = false

    FileView {
        id: diskReceipt
        path: Events.filePath
        watchChanges: true
        property var snapshot: null
        onFileChanged: reload()
        onLoaded: {
            try { snapshot = JSON.parse(text()) }
            catch (err) { snapshot = null }
        }
    }

    Connections {
        target: Events
        function onEventAdded() { root.eventsRev++ }
        function onEventUpdated() { root.eventsRev++ }
        function onEventRemoved() { root.eventsRev++ }
    }

    QtObject {
        id: emptyExternal
        property var events: []
        signal eventsUpdated()
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1280
        implicitHeight: 820
        color: "#111820"

        EventsDialog {
            id: editor
            objectName: "testPlannerEventsDialog"
            plannerPresentation: true
            embeddedPresentation: true
            show: true
            x: 12
            y: 12
            width: 440
            height: 760
        }

        PlannerPlugin.PlannerWorkspace {
            id: weeklyPlanner
            objectName: "testDashboardWeeklyPlanner"
            x: 464
            y: 12
            width: 804
            height: 390
            presentationActive: true
            localBackend: Events
            externalBackend: emptyExternal
            selectedDate: new Date(2032, 9, 18, 12, 0, 0, 0)
        }

        PlannerPlugin.YearlyPlannerBoard {
            id: yearlyPlanner
            objectName: "testDashboardYearlyPlanner"
            x: 464
            y: 410
            width: 804
            height: 398
            anchorDate: new Date(2026, 5, 15, 12, 0, 0, 0)
            rangeMode: "calendar"
            localBackend: Events
            externalBackend: emptyExternal
            eventsRevision: root.eventsRev
            headerSurface: "#150e0e"
            headerAccent: "#ffb4ab"
            ink: "#f5e6e4"
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(ok, msg) {
            root.checks++
            if (!ok)
                throw new Error(msg)
        }

        function findObj(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children || []
            for (let i = 0; i < kids.length; i++) {
                const f = findObj(kids[i], name)
                if (f) return f
            }
            return null
        }

        function persisted(pred) {
            diskReceipt.reload()
            wait(60)
            return pred(diskReceipt.snapshot)
        }

        function captureShot(item, filename) {
            const shotDir = String(Quickshell.env("ALIS_PLANNER_MULTI_SHOTS") || "").trim()
            if (!shotDir.length) return
            waitForPolish(item, 2000)
            let done = false
            item.grabToImage(res => {
                res.saveToFile(shotDir + "/" + filename)
                done = true
            })
            tryVerify(() => done, 2500, "Screenshot capture timed out for " + filename)
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 6000)
                tryCompare(Events, "ready", true, 6000)
                Config.setNestedValue("panelFamily", "abyss")
                Config.setNestedValue("performance.reduceAnimations", true)
                wait(40)

                // 1. Legacy pre-patch fixture load parity
                check(Events.list.length === 3, "Expected 3 seeded legacy events, got " + Events.list.length)
                check(Events.retainedStorageFields?.legacyFlag === "keep-me", "Retained top-level storage field dropped")
                check(Array.isArray(Events.todoUnlinks) && Events.todoUnlinks[0] === "t-old", "Retained todoUnlinks dropped")
                check(Events.list[0].legacyNote === "untouched", "Unknown per-event legacy field dropped")

                // 2. Sole new Schedule & Time card UI, All Day toggle inside card, removed old row/+ button, and multi-slot creation
                editor.width = 310
                editor.show = true
                editor.visible = true
                editor.resetForm()
                editor.eventTitle = "Deep Work Block"
                editor.eventDescription = "Multi-slot focus sessions"
                editor.eventDate = new Date(2032, 9, 18, 12, 0, 0, 0)
                editor.eventTime = "09:00"
                editor.eventEndTime = "10:30"
                wait(40)

                check(findObj(editor, "plannerAddScheduleSlotButton") === null,
                    "Old '+' slot button must be removed")
                const slotsCard = findObj(editor, "plannerScheduleSlotsCard")
                const cardTitle = findObj(editor, "plannerScheduleCardTitle")
                const allDayBtn = findObj(editor, "plannerAllDayButton")
                const addAnotherBtn = findObj(editor, "plannerAddAnotherSlotButton")
                const slot0Start = findObj(editor, "plannerSlotStart_0")
                const slot0End = findObj(editor, "plannerSlotEnd_0")
                const slot0Remove = findObj(editor, "plannerSlotRemove_0")
                const slot0AllDayBadge = findObj(editor, "plannerSlotAllDayBadge_0")
                check(slotsCard !== null && slotsCard.visible === true, "Schedule card must always be visible in Weekly Planner")
                check(cardTitle !== null && cardTitle.text === "Schedule", "Single-slot header should read 'Schedule', got " + cardTitle?.text)
                check(allDayBtn !== null && allDayBtn.visible && addAnotherBtn !== null && addAnotherBtn.visible,
                    "plannerAllDayButton or plannerAddAnotherSlotButton missing")
                check(slot0Start !== null && slot0Start.visible && slot0End !== null && slot0End.visible,
                    "Single-slot time inputs must be visible inside Schedule card")
                check(slot0Remove !== null && slot0Remove.visible === false,
                    "Single-slot remove icon should stay hidden when only 1 slot exists")
                check(slot0AllDayBadge !== null && slot0AllDayBadge.visible === false,
                    "All day badge should stay hidden when allDay=false")

                for (const checkW of [270, 310]) {
                    editor.width = checkW
                    waitForPolish(editor, 1500)
                    wait(30)
                    for (const item of [allDayBtn, addAnotherBtn, findObj(editor, "plannerScheduleSlotRow_0")]) {
                        const pt = item.mapToItem(editor, 0, 0)
                        check(pt.x >= 0 && (pt.x + item.width) <= (editor.width + 1),
                            (item.objectName || "headerControl") + " clipped at width " + checkW)
                    }
                    const adPt = allDayBtn.mapToItem(editor, 0, 0)
                    const addPt = addAnotherBtn.mapToItem(editor, 0, 0)
                    check((adPt.x + allDayBtn.width) <= (addPt.x + 1),
                        "All day and Add slot buttons overlapped at width " + checkW
                        + " ad=" + adPt.x + "+" + allDayBtn.width + " add=" + addPt.x + "+" + addAnotherBtn.width)
                }
                editor.width = 310
                wait(40)
                captureShot(editor, "planner_single_slot_310.png")

                // Toggle All Day inside the new Schedule card
                allDayBtn.clicked()
                wait(30)
                check(editor.allDay === true && slot0AllDayBadge.visible === true,
                    "Clicking All Day in Schedule card must toggle allDay=true and show All day row badge")
                captureShot(editor, "planner_allday_310.png")
                allDayBtn.clicked()
                wait(30)
                check(editor.allDay === false && slot0Start.visible === true && slot0AllDayBadge.visible === false,
                    "Toggling All Day off must restore editable start/end inputs")

                // Fast hover & wheel-scroll adjustment (left=hours, right=minutes, zero delegate recreate, click-to-type preserved)
                const row0BeforeWheel = findObj(editor, "plannerScheduleSlotRow_0")
                const slot0StartPill = findObj(editor, "plannerSlotStartPill_0")
                const slot0EndPill = findObj(editor, "plannerSlotEndPill_0")
                check(row0BeforeWheel !== null && slot0StartPill !== null && slot0EndPill !== null, "Missing PlannerSlotTimePill items")
                mouseMove(slot0StartPill, slot0StartPill.width * 0.25, slot0StartPill.height * 0.5)
                wait(20)
                check(slot0StartPill.hovered === true && slot0StartPill.hoverIsHour === true && slot0StartPill.hoverIsMinute === false,
                    "Hovering left half must highlight hours")
                mouseWheel(slot0StartPill, slot0StartPill.width * 0.25, slot0StartPill.height * 0.5, 0, 120)
                wait(20)
                check(editor.plannerScheduleSlots[0].startTime === "10:00",
                    "Scrolling up on left half must increment hour to 10:00, got " + editor.plannerScheduleSlots[0].startTime)
                check(findObj(editor, "plannerScheduleSlotRow_0") === row0BeforeWheel,
                    "Wheel scrolling must NOT recreate slot row delegate")
                mouseWheel(slot0StartPill, slot0StartPill.width * 0.25, slot0StartPill.height * 0.5, 0, -120)
                wait(20)
                check(editor.plannerScheduleSlots[0].startTime === "09:00", "Scrolling down on hour did not restore 09:00")

                mouseMove(slot0StartPill, slot0StartPill.width * 0.75, slot0StartPill.height * 0.5)
                wait(20)
                check(slot0StartPill.hoverIsMinute === true && slot0StartPill.hoverIsHour === false,
                    "Hovering right half must highlight minutes")
                mouseWheel(slot0StartPill, slot0StartPill.width * 0.75, slot0StartPill.height * 0.5, 0, 120)
                wait(20)
                check(editor.plannerScheduleSlots[0].startTime === "09:05",
                    "Scrolling up on right half must increment minutes by 5 to 09:05, got " + editor.plannerScheduleSlots[0].startTime)
                mouseWheel(slot0StartPill, slot0StartPill.width * 0.75, slot0StartPill.height * 0.5, 0, -120)
                wait(20)
                check(editor.plannerScheduleSlots[0].startTime === "09:00", "Scrolling down on minute did not restore 09:00")

                mouseWheel(slot0EndPill, slot0EndPill.width * 0.75, slot0EndPill.height * 0.5, 0, 120)
                wait(20)
                check(editor.plannerScheduleSlots[0].endTime === "10:35",
                    "Scrolling up on End right half must increment minutes to 10:35, got " + editor.plannerScheduleSlots[0].endTime)
                mouseWheel(slot0EndPill, slot0EndPill.width * 0.75, slot0EndPill.height * 0.5, 0, -120)
                wait(20)
                check(editor.plannerScheduleSlots[0].endTime === "10:30", "Scrolling down on End did not restore 10:30")

                mouseClick(slot0Start, slot0Start.width * 0.5, slot0Start.height * 0.5, Qt.LeftButton)
                wait(20)
                check(slot0Start.activeFocus === true, "Left-clicking time pill must focus TextInput for direct typing")
                editor.forceActiveFocus()
                wait(20)

                addAnotherBtn.clicked()
                wait(30)
                check(editor.plannerScheduleSlots.length === 2, "Expected 2 schedule slots after first '+ Add slot' click")
                check(editor.updatePlannerSlot(1, { dateKey: "2032-10-18", startTime: "14:00", endTime: "15:30", customTime: true }),
                    "Failed updating slot 1 to same day 14:00-15:30")

                addAnotherBtn.clicked()
                wait(30)
                check(editor.plannerScheduleSlots.length === 3, "Expected 3 schedule slots after second '+ Add slot' click")
                check(editor.updatePlannerSlot(2, { dateKey: "2032-10-20", startTime: "18:00", endTime: "19:30", customTime: true }),
                    "Failed updating slot 2 to Wed 18:00-19:30")
                wait(60)

                check(cardTitle.text === "Schedules (3)", "Multi-slot header should show count, got " + cardTitle.text)
                for (let idx = 0; idx < 3; idx++) {
                    const row = findObj(editor, "plannerScheduleSlotRow_" + idx)
                    check(row !== null && row.visible, "Missing plannerScheduleSlotRow_" + idx)
                    const pt = row.mapToItem(editor, 0, 0)
                    check(pt.x >= 0 && (pt.x + row.width) <= (editor.width + 1), "Schedule slot row clipped horizontally: " + idx)
                }
                captureShot(editor, "planner_multislot_310.png")

                check(editor.saveEvent() === true, "Multi-slot saveEvent() failed")
                const deepList = Events.list.filter(e => e.title === "Deep Work Block")
                check(deepList.length === 1, "Multi-slot creation must create exactly 1 Event ID, got " + deepList.length)
                const deepEv = deepList[0]
                check(Array.isArray(deepEv.occurrences) && deepEv.occurrences.length === 3,
                    "Expected 3 occurrences on single Deep Work Block ID, got " + (deepEv.occurrences?.length ?? 0))
                tryVerify(() => persisted(s => s?.events?.some(e => e.id === deepEv.id && e.occurrences?.length === 3)), 4000)

                // Reopen in EventsDialog and verify all 3 distinct times load without flattening
                editor.loadEvent(deepEv)
                wait(40)
                check(editor.plannerScheduleSlots.length === 3, "loadEvent lost multi-slot entries")
                check(editor.plannerScheduleSlots[0].dateKey === "2032-10-18" && editor.plannerScheduleSlots[0].startTime === "09:00" && editor.plannerScheduleSlots[0].endTime === "10:30",
                    "Slot 0 mismatch on reload: " + JSON.stringify(editor.plannerScheduleSlots[0]))
                check(editor.plannerScheduleSlots[1].dateKey === "2032-10-18" && editor.plannerScheduleSlots[1].startTime === "14:00" && editor.plannerScheduleSlots[1].endTime === "15:30",
                    "Slot 1 same-day distinct time flattened on reload: " + JSON.stringify(editor.plannerScheduleSlots[1]))
                check(editor.plannerScheduleSlots[2].dateKey === "2032-10-20" && editor.plannerScheduleSlots[2].startTime === "18:00" && editor.plannerScheduleSlots[2].endTime === "19:30",
                    "Slot 2 cross-day time flattened on reload: " + JSON.stringify(editor.plannerScheduleSlots[2]))

                // Edit slot 2 endTime to 20:00 and verify canonical ID updated
                check(editor.updatePlannerSlot(2, { endTime: "20:00", customTime: true }), "Failed editing slot 2 endTime")
                check(editor.saveEvent() === true, "Edited multi-slot save failed")
                tryVerify(() => {
                    const updated = Events.list.find(e => e.id === deepEv.id)
                    return updated && updated.occurrences.length === 3 && new Date(updated.occurrences[2].endDate).getHours() === 20
                }, 2000)

                // Verify DashboardWeeklyPlanner projects all 3 blocks on Mon (Oct 18) & Wed (Oct 20)
                weeklyPlanner.selectedDate = new Date(2032, 9, 18, 12, 0, 0, 0)
                wait(60)
                function dayTimedByIso(iso) {
                    const found = (weeklyPlanner.days || []).find(d => Qt.formatDate(d.date, "yyyy-MM-dd") === iso)
                    return found ? (found.timed || []) : []
                }
                const monDeep = dayTimedByIso("2032-10-18").filter(t => (t.event?.title || t.title) === "Deep Work Block")
                const wedDeep = dayTimedByIso("2032-10-20").filter(t => (t.event?.title || t.title) === "Deep Work Block")
                check(monDeep.length === 2 && wedDeep.length === 1,
                    "Weekly Planner must project 2 blocks on Oct 18 and 1 on Oct 20, got mon=" + monDeep.length + " wed=" + wedDeep.length)
                check(monDeep.some(t => t.start === 540 && t.end === 630) && monDeep.some(t => t.start === 840 && t.end === 930),
                    "Monday blocks lost distinct 09:00-10:30 and 14:00-15:30 minutes: " + JSON.stringify(monDeep.map(t => [t.start, t.end])))
                check(wedDeep[0].start === 1080 && wedDeep[0].end === 1200,
                    "Wednesday block lost edited 18:00-20:00 minutes: " + JSON.stringify([wedDeep[0].start, wedDeep[0].end]))

                // 3. Weekly Planner duplicate-title merge suggestion ("ask" / "merge" / "separate")
                editor.show = true
                editor.visible = true
                editor.resetForm()
                editor.eventTitle = "  deep work block  "
                editor.eventDate = new Date(2032, 9, 22, 12, 0, 0, 0)
                editor.eventTime = "10:00"
                editor.eventEndTime = "11:30"
                wait(40)

                const dupBanner = findObj(editor, "plannerDuplicateMergeBanner")
                const dupMergeBtn = findObj(editor, "plannerDuplicateMergeButton")
                const dupSepBtn = findObj(editor, "plannerDuplicateSeparateButton")
                check(editor.duplicateTitleMatches.length === 1 && dupBanner !== null && dupBanner.visible,
                    "Duplicate-title merge banner must appear when creating matching title")
                check(dupMergeBtn !== null && dupSepBtn !== null, "Duplicate banner buttons missing")
                check(editor.saveEvent() === false && editor.duplicatePromptHighlighted === true,
                    "saveEvent() with unresolved duplicate title must prompt before creating duplicate")
                check(Events.list.filter(e => e.title.toLowerCase().trim() === "deep work block").length === 1,
                    "Unconfirmed save must not create duplicate event")
                captureShot(editor, "planner_duplicate_banner.png")

                // Click Merge now -> merges schedule into canonical deepEv ID
                dupMergeBtn.clicked()
                wait(40)
                const afterMerge = Events.list.filter(e => e.title === "Deep Work Block")
                check(afterMerge.length === 1 && afterMerge[0].id === deepEv.id && afterMerge[0].occurrences.length === 4,
                    "Merge choice must append schedule to existing Event ID (expected 4 occurrences)")

                // Merge an out-of-cycle one-off slot (2032-11-05) into legacy weekly recurring "Gym Session" (id=2)
                editor.show = true
                editor.visible = true
                editor.resetForm()
                editor.eventTitle = "Gym Session"
                editor.eventDate = new Date(2032, 10, 5, 12, 0, 0, 0)
                editor.eventTime = "16:00"
                editor.eventEndTime = "17:00"
                wait(30)
                check(editor.duplicateTitleMatches.some(m => m.id === 2), "Expected legacy Gym Session match")
                editor.commitWithDuplicateChoice("merge")
                wait(40)
                const gym = Events.list.find(e => e.id === 2)
                check(gym && gym.recurrence === "weekly" && Array.isArray(gym.occurrences)
                    && gym.occurrences.some(o => o.singleOccurrence === true),
                    "Merging into weekly recurring event must retain weekly recurrence and mark extra slot singleOccurrence=true: " + JSON.stringify(gym))

                // Explicit Separate choice creates second distinct Event ID with same title
                editor.show = true
                editor.visible = true
                editor.resetForm()
                editor.eventTitle = "Deep Work Block"
                editor.eventDate = new Date(2032, 9, 24, 12, 0, 0, 0)
                editor.eventTime = "11:00"
                editor.eventEndTime = "12:00"
                wait(30)
                editor.commitWithDuplicateChoice("separate")
                wait(40)
                const deepAfterSep = Events.list.filter(e => e.title === "Deep Work Block")
                check(deepAfterSep.length === 2 && deepAfterSep[0].id !== deepAfterSep[1].id,
                    "Separate choice must create second distinct Event ID with same title")

                // 4. Yearly Planner duplicate-title merge suggestion ("ask" / "merge" / "separate")
                yearlyPlanner.openNewPlanForDate("2026-10-05")
                wait(40)
                const yTitle = findObj(yearlyPlanner, "yearlyTitleInput")
                const yEnd = findObj(yearlyPlanner, "yearlyEndInput")
                const yBanner = findObj(yearlyPlanner, "yearlyDuplicateMergeBanner")
                const yMergeBtn = findObj(yearlyPlanner, "yearlyDuplicateMergeButton")
                const ySepBtn = findObj(yearlyPlanner, "yearlyDuplicateSeparateButton")
                const ySaveBtn = findObj(yearlyPlanner, "yearlySaveButton")
                check(yTitle && yEnd && yBanner && yMergeBtn && ySepBtn && ySaveBtn, "Yearly planner duplicate controls missing")

                yTitle.text = "Annual Offsite"
                yEnd.text = "2026-10-07"
                wait(30)
                check(yBanner.visible === true && yearlyPlanner.duplicateTitleMatches.some(m => m.id === 3),
                    "Yearly duplicate merge banner must appear for existing Annual Offsite")
                ySaveBtn.clicked()
                wait(20)
                check(yearlyPlanner.editorOpen === true && yearlyPlanner.duplicatePromptHighlighted === true,
                    "Yearly Save with ask mode must highlight duplicate prompt instead of duplicating")
                yMergeBtn.clicked()
                wait(40)
                const offsitesMerged = Events.list.filter(e => e.title === "Annual Offsite")
                check(offsitesMerged.length === 1 && offsitesMerged[0].id === 3
                    && offsitesMerged[0].occurrences.length === 2
                    && offsitesMerged[0].place === "Da Nang"
                    && offsitesMerged[0].checklist?.[0]?.text === "Book hotel",
                    "Yearly Merge must append schedule to ID 3 while preserving place & checklist")

                // Explicit Create separate on Yearly Planner
                yearlyPlanner.openNewPlanForDate("2026-11-10")
                wait(40)
                yTitle.text = "Annual Offsite"
                yEnd.text = "2026-11-12"
                wait(30)
                ySaveBtn.clicked()
                wait(20)
                check(yearlyPlanner.duplicatePromptHighlighted === true, "Yearly duplicate prompt expected before separate")
                ySepBtn.clicked()
                wait(40)
                const offsitesSep = Events.list.filter(e => e.title === "Annual Offsite")
                check(offsitesSep.length === 2 && offsitesSep[0].id !== offsitesSep[1].id,
                    "Yearly Separate must create second distinct Annual Offsite Event ID")

                tryVerify(() => persisted(s =>
                    s?.events?.filter(e => e.title === "Deep Work Block")?.length === 2
                    && s?.events?.filter(e => e.title === "Annual Offsite")?.length === 2
                ), 4000, "Final multi-slot/duplicate-merge disk persistence timed out")

                console.info("PLANNER_MULTISLOT_DUPLICATE_MERGE_PASS", root.checks,
                    "checks: legacy schema retention, multi-day+multi-time Weekly CRUD, Weekly+Yearly duplicate ask/merge/separate, recurring singleOccurrence merge")
            } catch (err) {
                console.error("PLANNER_MULTISLOT_DUPLICATE_MERGE_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 100
        running: true
        onTriggered: test.run()
    }
}
'''

legacy_fixture = {
    "schemaVersion": 1,
    "nextId": 10,
    "legacyFlag": "keep-me",
    "todoUnlinks": ["t-old"],
    "events": [
        {
            "id": 1,
            "title": "Legacy Standup",
            "description": "Pre-patch single event",
            "dateTime": "2032-10-15T09:00:00.000Z",
            "startDate": "2032-10-15T09:00:00.000Z",
            "endDate": "2032-10-15T09:30:00.000Z",
            "allDay": False,
            "category": "meeting",
            "priority": "normal",
            "reminderMinutes": 15,
            "recurrence": "none",
            "legacyNote": "untouched",
        },
        {
            "id": 2,
            "title": "Gym Session",
            "description": "Recurring legacy event",
            "dateTime": "2032-10-18T07:00:00.000Z",
            "startDate": "2032-10-18T07:00:00.000Z",
            "endDate": "2032-10-18T08:00:00.000Z",
            "allDay": False,
            "category": "general",
            "priority": "normal",
            "reminderMinutes": 15,
            "recurrence": "weekly",
        },
        {
            "id": 3,
            "title": "Annual Offsite",
            "description": "Company summit",
            "dateTime": "2026-07-01T00:00:00.000",
            "startDate": "2026-07-01T00:00:00.000",
            "endDate": "2026-07-04T00:00:00.000",
            "allDay": True,
            "category": "travel",
            "priority": "normal",
            "reminderMinutes": 0,
            "recurrence": "none",
            "plannerKind": "trip",
            "place": "Da Nang",
            "checklist": [{"text": "Book hotel", "done": False}],
        },
    ],
}

with tempfile.TemporaryDirectory(prefix="alis-planner-multislot-") as temp:
    folder = Path(temp)
    for entry in ["modules", "services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
        (folder / entry).symlink_to(ROOT / entry)
    (folder / "planner_plugin").symlink_to(INTERGRATION_ROOT / "plugins/planner/modules/planner")
    (folder / "shell.qml").write_text(QML)
    config = folder / "config/illogical-impulse"
    config.mkdir(parents=True)
    (config / "config.json").write_bytes((ROOT / "defaults/config.json").read_bytes())
    storage = folder / "state/alis-framework/alis-intergration/nexus/vault/.nexus/db/planner-events.json"
    storage.parent.mkdir(parents=True)
    storage.write_text(json.dumps(legacy_fixture))

    shot_dir = os.environ.get("ALIS_PLANNER_MULTI_SHOTS", "").strip()
    if shot_dir:
        Path(shot_dir).mkdir(parents=True, exist_ok=True)

    with private_wayland(folder) as env:
        if env is None:
            env = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software")
            for k in ["QS_CONFIG_NAME", "QS_CONFIG_PATH", "QS_MANIFEST", "NIRI_SOCKET", "WAYLAND_DISPLAY", "DISPLAY"]:
                env.pop(k, None)
            for kind in ["config", "state", "cache", "data", "runtime"]:
                loc = folder / kind
                loc.mkdir(mode=0o700, exist_ok=True)
                env["XDG_" + kind.upper() + ("_DIR" if kind == "runtime" else "_HOME")] = str(loc)
        if shot_dir:
            env["ALIS_PLANNER_MULTI_SHOTS"] = shot_dir
        result = run_qs(folder, env, timeout=35)

    out = result.stdout
    bad = [
        "PLANNER_MULTISLOT_DUPLICATE_MERGE_FAIL",
        "ReferenceError:",
        "TypeError:",
        "Binding loop",
        "Unable to assign",
        "is not a type",
        "Failed to load configuration",
    ]
    if result.returncode or "PLANNER_MULTISLOT_DUPLICATE_MERGE_PASS" not in out or any(t in out for t in bad):
        print(out)
        raise SystemExit(1)

    persisted_doc = json.loads(storage.read_text())
    assert persisted_doc.get("schemaVersion") == 2, persisted_doc
    assert persisted_doc.get("legacyFlag") == "keep-me", persisted_doc
    assert persisted_doc.get("todoUnlinks") == ["t-old"], persisted_doc
    evs = persisted_doc.get("events", [])
    by_id = {e["id"]: e for e in evs}
    assert by_id[1].get("legacyNote") == "untouched", by_id[1]
    assert by_id[2].get("recurrence") == "weekly" and any(o.get("singleOccurrence") for o in by_id[2].get("occurrences", [])), by_id[2]
    assert by_id[3].get("place") == "Da Nang" and by_id[3].get("checklist") == [{"text": "Book hotel", "done": False}], by_id[3]
    assert len(by_id[3].get("occurrences", [])) == 2, by_id[3]
    deep_events = [e for e in evs if e.get("title") == "Deep Work Block"]
    assert len(deep_events) == 2 and sorted(len(e.get("occurrences", [])) for e in deep_events) == [0, 4], deep_events
    offsite_events = [e for e in evs if e.get("title") == "Annual Offsite"]
    assert len(offsite_events) == 2, offsite_events

    for line in out.splitlines():
        if "PLANNER_MULTISLOT_DUPLICATE_MERGE_PASS" in line:
            print(line)
