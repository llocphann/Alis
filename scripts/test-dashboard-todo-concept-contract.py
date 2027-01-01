#!/usr/bin/env python3
"""Dashboard Todo concept and backend-routing contract."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
dash = (ROOT / "modules" / "dashboard" / "DashTodo.qml").read_text(encoding="utf-8")

for token in (
    'title: ""',
    "readonly property var unfinishedTasks:",
    "readonly property var doneTasks:",
    'Translation.tr("Unfinished")',
    'Translation.tr("Done")',
    "colPrimaryContainer",
    "Todo.markDone(item.originalIndex)",
    "Todo.markUnfinished(item.originalIndex)",
    "Todo.deleteItem(item.originalIndex)",
    'Translation.tr("Add task")',
    'SettingsPageRegistry.pageIndexForKey("integrations")',
    'GlobalStates.openSettingsSection(idx >= 0 ? idx : 38, "To-do & Quick Notes")',
    'Todo.openSource("")',
    'Todo.backend === "nexus"',
    "Todo.sourceLabel",
    "Todo.useMarkdownNote",
    "Todo.addTaskWithTime(text, start, end)",
    'Translation.tr("Start time")',
    'Translation.tr("End time")',
    "taskRow.modelData.startTime",
    "taskRow.modelData.endTime",
):
    assert token in dash, f"Dashboard Todo lost concept contract: {token}"

assert "TodoWidget {" not in dash, "Dashboard Todo must not be coupled to Sidebar presentation"
assert 'Translation.tr("Prepare Nexus")' not in dash, "Retired manual Nexus link button must stay removed"
assert 'text: "more_horiz"' not in dash, "Dashboard Todo must not restore the overflow settings button"
assert "MaterialShapeWrappedMaterialSymbol" not in dash, "Dashboard Todo must use clean Abyss badges instead of Material cookie/clover shapes"
assert "Cookie4Sided" not in dash and "Clover4Leaf" not in dash, "Dashboard Todo must not reference retired Material scalloped shapes"
assert "enabled: Todo.ready && !Todo.busy" in dash
assert "font.strikeout: taskRow.modelData.done === true" in dash

print("Dashboard Todo concept contract: PASS")
