#!/usr/bin/env python3
"""Offscreen runtime verification for:
1. MarkdownUtils.js & NotificationUtils.qml Markdown formatting + XSS escaping + checkbox toggling.
2. Unified Nexus database consolidation & one-time legacy auto-migration for Events & Notepad
   (zero writes outside <nexusVault>/.nexus/db/, restart readback parity, no duplication).
3. Todo service locked to Nexus backend.
4. ScreenTime 7-day daily series aggregation & Edgebar Activity graph data.
5. DashboardContent horizontal wheel tab switching disabled.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import tempfile

from native_test_session import run_qs

ROOT = Path(__file__).resolve().parents[1]

HARNESS_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import "modules/common/functions/MarkdownUtils.js" as MarkdownUtils

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0

        function check(cond, msg) {
            checks++
            if (!cond)
                throw new Error(msg)
        }

        function verifyMarkdownAndNotifications() {
            const md = MarkdownUtils
            // Empty / boundary inputs
            check(md.renderMarkdownHtml("") === "", "Empty markdown must render empty")
            check(md.renderMarkdownHtml(null) === "", "Null markdown must render empty")
            check(md.stripMarkdownToPlain("") === "", "Empty plain preview must be empty")
            check(md.hasMarkdownSyntax("**hi**") === true && md.hasMarkdownSyntax("plain") === false,
                "hasMarkdownSyntax failed")

            // XSS escaping + rich Markdown blocks
            const raw = [
                "# Push Day <script>alert(1)</script>",
                "- [ ] **Bench Press** 4x8 @ `80kg`",
                "- [x] *Incline DB* ~~old~~ [guide](https://example.com) [bad](javascript:alert(1))",
                "> Focus on slow eccentric",
                "#workout · 2026-12-07"
            ].join("\n")

            const html = md.renderMarkdownHtml(raw, {
                accentColor: "#7aa2f7",
                mutedColor: "#8899aa",
                interactiveCheckboxes: true,
                hideMetaFooter: true
            })
            check(html.indexOf("<script>") === -1 && html.indexOf("&lt;script&gt;") !== -1,
                "XSS HTML tag was not escaped: " + html)
            check(html.indexOf("<b>Bench Press</b>") !== -1, "Bold markdown failed: " + html)
            check(html.indexOf("<i>Incline DB</i>") !== -1, "Italic markdown failed: " + html)
            check(html.indexOf("<s>old</s>") !== -1, "Strikethrough markdown failed: " + html)
            check(html.indexOf("80kg</code>") !== -1, "Inline code failed: " + html)
            check(html.indexOf("href='https://example.com'") !== -1, "HTTPS link failed: " + html)
            check(html.indexOf("javascript:") === -1 || html.indexOf("href='javascript:") === -1,
                "Unsafe javascript: link was allowed: " + html)
            check(html.indexOf("href='checkbox:1'") !== -1 && html.indexOf("☐") !== -1,
                "Interactive unchecked checkbox missing: " + html)
            check(html.indexOf("href='checkbox:2'") !== -1 && html.indexOf("☑") !== -1,
                "Interactive checked checkbox missing: " + html)
            check(html.indexOf("#workout · 2026-12-07") === -1,
                "hideMetaFooter failed to strip metadata footer: " + html)

            // Checkbox line toggling + boundary indices
            const toggled1 = md.toggleCheckboxLine(raw, 1)
            check(toggled1.indexOf("- [x] **Bench Press**") !== -1, "toggleCheckboxLine did not check line 1")
            const toggledBack = md.toggleCheckboxLine(toggled1, 1)
            check(toggledBack.indexOf("- [ ] **Bench Press**") !== -1, "toggleCheckboxLine did not uncheck line 1")
            check(md.toggleCheckboxLine(raw, -1) === raw && md.toggleCheckboxLine(raw, 999) === raw,
                "Out-of-bounds toggleCheckboxLine must return original text")

            // Clean notification formatting
            const notifBody = md.formatEventNotificationBody("09:00 · Upper Push", raw, 4)
            check(notifBody.indexOf("#workout · 2026-12-07") === -1, "Notification body leaked metadata footer")
            check(notifBody.indexOf("○ Bench Press") !== -1 && notifBody.indexOf("✓ ") !== -1,
                "Notification body did not convert checkboxes cleanly: " + notifBody)

            const notifMd = md.formatNotificationMarkdown(raw, { maxLines: 4 })
            check(notifMd.indexOf("<script>") === -1 && notifMd.indexOf("&lt;script&gt;") !== -1,
                "formatNotificationMarkdown did not escape HTML: " + notifMd)
            check(notifMd.indexOf("<b>Bench Press</b>") !== -1,
                "formatNotificationMarkdown did not preserve bold: " + notifMd)
            check(notifMd.indexOf("<br/>") !== -1 && notifMd.indexOf("\n") === -1,
                "formatNotificationMarkdown must join lines with <br/> (not raw \\n) for Text.RichText: " + notifMd)

            const plainPreview = md.stripMarkdownToPlain(raw, { maxLines: 2 })
            check(plainPreview.indexOf("#workout") === -1 && plainPreview.indexOf("**") === -1
                && plainPreview.indexOf("+2 more") !== -1,
                "stripMarkdownToPlain failed: " + plainPreview)

            const processed = NotificationUtils.processNotificationBody(raw, "Alis Planner")
            check(processed.indexOf("<script>") === -1 && processed.indexOf("**Bench Press**") === -1
                && processed.indexOf("<br/>") !== -1 && processed.indexOf("\n") === -1,
                "NotificationUtils did not format/escape markdown with <br/> cleanly: " + processed)

            // Leading blank lines must keep checkbox href index aligned with toggleCheckboxLine
            const leadingBlank = "\n\n- [ ] First task\n- [x] Second task"
            const leadingHtml = md.renderMarkdownHtml(leadingBlank, { interactiveCheckboxes: true })
            check(leadingHtml.indexOf("href='checkbox:2'") !== -1,
                "Checkbox href index drifted when leading blank lines present: " + leadingHtml)
            const toggledLeading = md.toggleCheckboxLine(leadingBlank, 2)
            check(toggledLeading.indexOf("- [x] First task") !== -1,
                "toggleCheckboxLine failed on leading-blank line index 2: " + toggledLeading)

            // Fenced code blocks, indented sub-lists, and compact Markdown tables
            const richBlocks = [
                "```sh",
                "echo <hello> & world",
                "```",
                "- Parent item",
                "  - Nested child",
                "| Exercise | Sets |",
                "| --- | --- |",
                "| Squat | 4x6 |"
            ].join("\n")
            const richHtml = md.renderMarkdownHtml(richBlocks, { accentColor: "#7aa2f7", mutedColor: "#8899aa" })
            check(richHtml.indexOf("&lt;hello&gt;") !== -1 && richHtml.indexOf("&amp;") !== -1
                && richHtml.indexOf("font-family:monospace") !== -1,
                "Fenced code block escaping/rendering failed: " + richHtml)
            check(richHtml.indexOf("margin-left:12px;") !== -1 && richHtml.indexOf("Nested child") !== -1,
                "Indented sub-list rendering failed: " + richHtml)
            check(richHtml.indexOf("font-weight:600") !== -1 && richHtml.indexOf("Squat") !== -1
                && richHtml.indexOf("4x6") !== -1 && richHtml.indexOf("| --- |") === -1,
                "Markdown table rendering failed: " + richHtml)

            // Plain / Alis Events notifications must escape <, >, &, join with <br/>, dedupe workout title,
            // and render clean ' · ' separators in compactNotificationPreview
            const evBody = md.formatEventNotificationBody(
                "09:00 · Leg Day",
                "*Warmup* & `Rest < 90s` ~~old~~ [plan](https://example.com)\n> Focus on **depth**",
                4
            )
            check(evBody.indexOf("*Warmup*") === -1 && evBody.indexOf("`Rest") === -1
                && evBody.indexOf("~~old~~") === -1 && evBody.indexOf("[plan](") === -1,
                "formatEventNotificationBody leaked raw inline Markdown: " + evBody)
            const escapedNotif = NotificationUtils.processNotificationBody(evBody, "Alis Events")
            check(escapedNotif.indexOf("Rest &lt; 90s") !== -1 && escapedNotif.indexOf("&amp;") !== -1
                && escapedNotif.indexOf("<b>09:00 · Leg Day</b><br/>") === 0
                && escapedNotif.indexOf("\n") === -1,
                "NotificationUtils failed to escape plain/event HTML entities or emit <br/>: " + escapedNotif)

            // Workout event reminder avoids repeating event title & preserves progress suffix cleanly
            const workoutDesc = [
                "### Push Day · 1/4 done",
                "- [x] **Barbell Bench Press** — 4 × 8 · 80 kg",
                "- [ ] **Incline Dumbbell Press** — 3 × 10 · 25 kg",
                "- [ ] **Cable Fly** — 3 × 12",
                "#workout · 2026-12-07"
            ].join("\n")
            const workoutBody = md.formatEventNotificationBody("18:00 · In 15 minutes", workoutDesc, 4, "Push Day")
            check(workoutBody.indexOf("Push Day") === -1,
                "Workout event notification body repeated title already shown in summary: " + workoutBody)
            check(workoutBody.startsWith("18:00 · In 15 minutes · 1/4 done\n✓ Barbell Bench Press"),
                "Workout event notification body did not fold progress suffix cleanly into header: " + workoutBody)
            const workoutRich = NotificationUtils.processNotificationBody(workoutBody, "Alis Events")
            check(workoutRich.startsWith("<b>18:00 · In 15 minutes · 1/4 done</b><br/>✓ <s>Barbell Bench Press")
                && workoutRich.indexOf("<br/>○ Incline Dumbbell Press") !== -1
                && workoutRich.indexOf("\n") === -1,
                "Workout RichText body missing <br/> breaks or bold header: " + workoutRich)
            const workoutCompact = NotificationUtils.compactNotificationPreview(workoutBody, "Upcoming: Push Day", "Alis Events")
            check(workoutCompact.indexOf("18:00 · In 15 minutes · 1/4 done · ✓ Barbell Bench Press") === 0
                && workoutCompact.indexOf(" · ○ Incline Dumbbell Press") !== -1,
                "compactNotificationPreview must join <br/> lines with ' · ': " + workoutCompact)
            // Ensure partial word prefix without punctuation separator is NOT mistakenly stripped
            const nonDupBody = md.formatEventNotificationBody("18:00 · Starting now", "Push hard on bench press", 4, "Push")
            check(nonDupBody.indexOf("Push hard on bench press") !== -1,
                "formatEventNotificationBody stripped non-separator word prefix: " + nonDupBody)

            // Inline HTML tags inside Markdown backticks must NOT disable Markdown formatting
            const codeTagMd = "### Release\n- [x] Fix **RichText** `<br/>` line breaks\n- [ ] Check `<div>` escapes"
            const codeTagHtml = NotificationUtils.processNotificationBody(codeTagMd, "Alis Planner")
            check(codeTagHtml.indexOf("<b>Release</b><br/>✓ <s>") === 0
                && codeTagHtml.indexOf("&lt;br/&gt;") !== -1
                && codeTagHtml.indexOf("&lt;div&gt;") !== -1
                && codeTagHtml.indexOf("### Release") === -1,
                "HTML tags inside Markdown inline code bypassed Markdown formatting: " + codeTagHtml)
            const codeTagCompact = NotificationUtils.compactNotificationPreview(codeTagMd, "Release", "Alis Planner")
            check(codeTagCompact.indexOf("✓ Fix RichText <br/> line breaks") !== -1
                && codeTagCompact.indexOf("###") === -1,
                "compactNotificationPreview failed on Markdown with inline code HTML tag: " + codeTagCompact)
            const edgeBrCompact = NotificationUtils.compactNotificationPreview("<br/>Line A<br/><br/>Line B<br/>", "Header", "TestApp")
            check(edgeBrCompact === "Line A · Line B",
                "compactNotificationPreview failed consecutive/edge <br/> cleanup: " + edgeBrCompact)

            // Code fences & Markdown tables must never leak raw delimiters in plain or notification views
            const fenceTableMd = "```python\n- not a bullet\n```\n| Set | Reps |\n| --- | --- |\n| 1 | 8 |"
            const fenceTablePlain = md.stripMarkdownToPlain(fenceTableMd, { maxLines: 5, joiner: " · " })
            check(fenceTablePlain.indexOf("```") === -1 && fenceTablePlain.indexOf("---") === -1
                && fenceTablePlain.indexOf("- not a bullet") !== -1
                && fenceTablePlain.indexOf("Set · Reps") !== -1
                && fenceTablePlain.indexOf("1 · 8") !== -1,
                "stripMarkdownToPlain leaked code fence or table delimiters: " + fenceTablePlain)
            const fenceTableNotif = md.formatNotificationMarkdown(fenceTableMd, { maxLines: 5 })
            check(fenceTableNotif.indexOf("<code") !== -1
                && fenceTableNotif.indexOf("- not a bullet</code>") !== -1
                && fenceTableNotif.indexOf("• not a bullet") === -1
                && fenceTableNotif.indexOf("Set · Reps<br/>1 · 8") !== -1,
                "formatNotificationMarkdown mishandled code fence or table: " + fenceTableNotif)

            // Bare checklists, links, strikethrough & fences must be detected by hasMarkdownSyntax
            check(md.hasMarkdownSyntax("[x] Done\n[ ] Next") === true, "hasMarkdownSyntax missed bare checklist")
            check(md.hasMarkdownSyntax("See [docs](https://example.com)") === true, "hasMarkdownSyntax missed link")
            check(md.hasMarkdownSyntax("~~deprecated~~") === true, "hasMarkdownSyntax missed strikethrough")
            check(md.hasMarkdownSyntax("```\ncode\n```") === true, "hasMarkdownSyntax missed code fence")

            // compactNotificationPreview must decode entities, convert raw HTML newlines to ' · ',
            // and never chop words sharing a prefix without a punctuation separator
            const entityCompact = NotificationUtils.compactNotificationPreview(
                "Don't forget Tom & Jerry's \"party\"", "Reminder", "ChatApp")
            check(entityCompact === "Don't forget Tom & Jerry's \"party\"",
                "compactNotificationPreview leaked HTML entities: " + entityCompact)
            const htmlNlCompact = NotificationUtils.compactNotificationPreview(
                "<b>Line 1</b>\nLine 2", "Header", "ChatApp")
            check(htmlNlCompact === "Line 1 · Line 2",
                "compactNotificationPreview failed to join raw HTML newlines with ' · ': " + htmlNlCompact)
            const nonSepPrefix = NotificationUtils.compactNotificationPreview(
                "Pushing hard on bench press", "Push", "Alis Events")
            check(nonSepPrefix === "Pushing hard on bench press",
                "compactNotificationPreview chopped word sharing prefix with summary: " + nonSepPrefix)
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(Events, "ready", true, 5000)
                tryCompare(Notepad, "ready", true, 5000)

                const phase = String(Quickshell.env("PHASE") || "initial")

                // 1. Verify Nexus paths strictly inside <nexusVault>/.nexus/db/
                check(Directories.nexusDbPath.endsWith("/.nexus/db"),
                    "Expected nexusDbPath under /.nexus/db, got " + Directories.nexusDbPath)
                check(Events.filePath.indexOf("/.nexus/db/planner-events.json") !== -1,
                    "Events.filePath outside Nexus DB: " + Events.filePath)
                check(Notepad.tabsFilePath.indexOf("/.nexus/db/quick-notes.json") !== -1,
                    "Notepad.tabsFilePath outside Nexus DB: " + Notepad.tabsFilePath)
                check(Todo.backend === "nexus" && Todo.filePath.indexOf("/.nexus/db/") !== -1,
                    "Todo not locked to Nexus DB: backend=" + Todo.backend + " filePath=" + Todo.filePath)

                if (phase === "initial") {
                    verifyMarkdownAndNotifications()

                    // 2. Verify legacy Events + Notepad were auto-migrated preserving IDs & contents
                    check(Events.list.length === 2,
                        "Expected 2 migrated legacy events, got " + Events.list.length)
                    check(Events.list.some(e => e.title === "Legacy Standup" && String(e.description).includes("- [ ] Review PR")),
                        "Legacy event content missing after migration")
                    check(Notepad.tabs.length === 2,
                        "Expected 2 migrated legacy notepad tabs, got " + Notepad.tabs.length)
                    check(Notepad.tabs[0].id === "legacy-tab-1" && Notepad.tabs[0].title === "Legacy Alpha"
                        && Notepad.tabs[0].text === "Keep alpha intact",
                        "Legacy tab 0 ID/content altered during migration: " + JSON.stringify(Notepad.tabs[0]))
                    check(Notepad.tabs[1].id === "legacy-tab-2" && Notepad.tabs[1].title === "Legacy Beta",
                        "Legacy tab 1 missing after migration")

                    // Wait for initial migration write to settle, then add new records
                    tryVerify(() => !Events.persistenceBusy && !Notepad._saving, 4000)
                    Events.addEvent(
                        "New Nexus Event",
                        "## Checklist\n- [ ] Test **Markdown**",
                        "2026-12-08T10:00:00Z",
                        "work",
                        "high",
                        15,
                        "none",
                        "",
                        false
                    )
                    Notepad.addTab("Nexus Note 3")
                    Notepad.setTextValue("Stored inside Nexus DB only")
                    tryVerify(() => !Events.persistenceBusy && !Notepad._saving, 5000)
                    check(Events.getDurableEvents().length === 3,
                        "Expected 3 durable events after add, got " + Events.getDurableEvents().length)

                    // 3. ScreenTime 7-day series
                    const series = ScreenTime.getDailySeries(7)
                    check(Array.isArray(series) && series.length === 7,
                        "Expected 7 daily buckets from ScreenTime.getDailySeries(7), got " + JSON.stringify(series))
                    for (const pt of series) {
                        check(typeof pt.date === "string" && pt.date.length === 10
                            && typeof pt.label === "string" && pt.label.length > 0
                            && typeof pt.seconds === "number" && typeof pt.isToday === "boolean",
                            "Malformed ScreenTime daily bucket: " + JSON.stringify(pt))
                    }

                    console.info("PLANNER_MD_NEXUS_DB_INITIAL_PASS", checks)
                } else {
                    // Restart phase: verify zero duplication & full persistence inside Nexus DB
                    check(Events.list.length === 3,
                        "Restart event count mismatch (duplication or loss): " + Events.list.length)
                    check(Events.list.some(e => e.title === "Legacy Standup")
                        && Events.list.some(e => e.title === "New Nexus Event" && String(e.description).includes("**Markdown**")),
                        "Restart events missing expected legacy or new entries")
                    check(Notepad.tabs.length === 3,
                        "Restart notepad tabs mismatch (duplication or loss): " + Notepad.tabs.length)
                    check(Notepad.tabs[0].id === "legacy-tab-1"
                        && Notepad.tabs[2].title === "Nexus Note 3"
                        && Notepad.tabs[2].text === "Stored inside Nexus DB only",
                        "Restart notepad tabs lost legacy or new tab")
                    console.info("PLANNER_MD_NEXUS_DB_RESTART_PASS", checks)
                }
            } catch (err) {
                console.error("PLANNER_MD_NEXUS_DB_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 120
        running: true
        repeat: false
        onTriggered: test.run()
    }
}
"""


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-planner-md-nexus-") as tmp:
        base = Path(tmp)
        shell = base / "shell"
        shell.mkdir()
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (shell / entry).symlink_to(ROOT / entry)
        (shell / "shell.qml").write_text(HARNESS_QML, encoding="utf-8")

        env = {k: v for k, v in os.environ.items() if k not in ("QS_CONFIG_NAME", "QS_CONFIG_PATH", "QS_MANIFEST", "NIRI_SOCKET", "WAYLAND_DISPLAY", "DISPLAY")}
        env.update(QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software", HOME=str(base))
        for kind in ("config", "state", "cache", "data", "runtime"):
            p = base / kind
            p.mkdir(mode=0o700)
            env["XDG_" + kind.upper() + ("_DIR" if kind == "runtime" else "_HOME")] = str(p)

        cfg_dir = base / "config/alis"
        cfg_dir.mkdir(parents=True)
        (cfg_dir / "config.json").write_bytes((ROOT / "defaults/config.json").read_bytes())

        # Seed sanitized pre-patch legacy files OUTSIDE Nexus
        legacy_dir = base / "state/quickshell/user"
        legacy_dir.mkdir(parents=True)
        legacy_events_payload = json.dumps({
            "nextId": 10,
            "events": [
                {
                    "id": 1,
                    "title": "Legacy Standup",
                    "description": "- [ ] Review PR\n- [x] Ship fix",
                    "date": "2026-12-07T08:00:00Z",
                    "category": "work",
                    "priority": "normal",
                    "reminderMinutes": 10,
                    "recurrence": "none",
                },
                {
                    "id": 2,
                    "title": "Legacy Gym",
                    "description": "**Legs** day",
                    "date": "2026-12-07T17:00:00Z",
                    "category": "fitness",
                    "priority": "normal",
                    "reminderMinutes": 0,
                    "recurrence": "none",
                },
            ],
        }, indent=2)
        legacy_events_file = legacy_dir / "events.json"
        legacy_events_file.write_text(legacy_events_payload, encoding="utf-8")

        legacy_tabs_payload = json.dumps({
            "currentTab": 0,
            "tabs": [
                {"id": "legacy-tab-1", "title": "Legacy Alpha", "text": "Keep alpha intact"},
                {"id": "legacy-tab-2", "title": "Legacy Beta", "text": "Second tab"},
            ],
        }, indent=2)
        legacy_tabs_file = legacy_dir / "notepad-tabs.json"
        legacy_tabs_file.write_text(legacy_tabs_payload, encoding="utf-8")
        legacy_att_dir = legacy_dir / "notepad-attachments"
        legacy_att_dir.mkdir(parents=True)
        (legacy_att_dir / "sample-note-img.png").write_bytes(b"\x89PNG\r\n\x1a\nlegacy")

        nexus_db = base / "state/alis-framework/alis-intergration/nexus/vault/.nexus/db"
        nexus_events = nexus_db / "planner-events.json"
        nexus_notes = nexus_db / "quick-notes.json"
        nexus_att_file = nexus_db / "quick-notes-attachments/sample-note-img.png"

        bad = ("PLANNER_MD_NEXUS_DB_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Unable to assign")

        for phase, marker in (("initial", "PLANNER_MD_NEXUS_DB_INITIAL_PASS"), ("restart", "PLANNER_MD_NEXUS_DB_RESTART_PASS")):
            res = run_qs(shell, dict(env, PHASE=phase), timeout=25)
            if res.returncode != 0 or marker not in res.stdout or any(tok in res.stdout for tok in bad):
                print(res.stdout)
                raise SystemExit(1)
            for line in res.stdout.splitlines():
                if marker in line:
                    print(line)

        # Verify on-disk Nexus DB contents and zero mutation of legacy files
        assert nexus_events.exists(), "planner-events.json was not written inside Nexus DB"
        assert nexus_notes.exists(), "quick-notes.json was not written inside Nexus DB"
        disk_events = json.loads(nexus_events.read_text(encoding="utf-8"))
        assert len(disk_events["events"]) == 3, f"Expected 3 events in Nexus DB, got {disk_events}"
        disk_notes = json.loads(nexus_notes.read_text(encoding="utf-8"))
        assert len(disk_notes["tabs"]) == 3, f"Expected 3 tabs in Nexus DB, got {disk_notes}"
        assert legacy_events_file.read_text(encoding="utf-8") == legacy_events_payload, (
            "Legacy external events.json was mutated!"
        )
        assert legacy_tabs_file.read_text(encoding="utf-8") == legacy_tabs_payload, (
            "Legacy external notepad-tabs.json was mutated!"
        )
        assert nexus_att_file.is_file() and nexus_att_file.read_bytes() == b"\x89PNG\r\n\x1a\nlegacy", (
            "Legacy notepad-attachments were not migrated into Nexus DB!"
        )
        assert (legacy_att_dir / "sample-note-img.png").is_file(), (
            "Legacy notepad-attachments original file must not be deleted!"
        )
        # Verify AlisIntergration does not write external exercises-tracker/prefs.json
        ai_src = (ROOT / "services/AlisIntergration.qml").read_text(encoding="utf-8")
        assert "_writeExercisesPrefs" not in ai_src and "exercisesPrefsFileView.setText" not in ai_src, (
            "AlisIntergration.qml must not write external exercises-tracker/prefs.json"
        )
        # Verify horizontal wheel tab switching is disabled in DashboardContent & DashboardHeader
        dc_src = (ROOT / "modules/dashboard/DashboardContent.qml").read_text(encoding="utf-8")
        dh_src = (ROOT / "modules/dashboard/DashboardHeader.qml").read_text(encoding="utf-8")
        assert "function handlePageWheel(event, panContent): void {" in dc_src and "event.accepted = false" in dc_src, (
            "DashboardContent.qml handlePageWheel must be a no-op setting event.accepted = false"
        )
        assert "WheelHandler" not in dh_src, "DashboardHeader.qml must not contain horizontal WheelHandler"
        print("PLANNER_MD_NEXUS_DB_ALL_PASS")


if __name__ == "__main__":
    main()
