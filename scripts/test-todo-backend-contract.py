#!/usr/bin/env python3
"""Contract guard for the Todo facade/backend split."""

from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
facade = (ROOT / "services" / "Todo.qml").read_text(encoding="utf-8")
internal = (ROOT / "services" / "InternalTodoBackend.qml").read_text(encoding="utf-8")
nexus = (ROOT / "services" / "NexusTodoBackend.qml").read_text(encoding="utf-8")
qmldir = (ROOT / "services" / "qmldir").read_text(encoding="utf-8")

required_facade = [
    "NexusTodoBackend {",
    "DailyNoteTodoBackend {",
    'Config.options?.todo?.nexus?.sourceMode ?? "markdown-note"',
    'root.nexusSourceMode === "managed-note"',
    "readonly property bool useMarkdownNote:",
    "readonly property var nexusBackend:",
    'readonly property string requestedBackend: "nexus"',
    'readonly property string backend: "nexus"',
    "active: root.useNexus && root.useLegacyManagedNote",
    "property bool _migrationInFlight: false",
    "readonly property var list:",
    "root._buildUnifiedListForDate(root.activeDateIso)",
    "Events.addTaskEvent(",
    "Events.toggleTaskById(",
    "Events.deleteTaskById(",
    "Events.updateTaskById(",
    "dailyNexus.syncEventsForDate(",
    "readonly property bool ready:",
    "readonly property bool busy:",
    "readonly property string errorMessage:",
    "readonly property var capabilities:",
    "readonly property string sourceLabel:",
    "readonly property string filePath: Directories.nexusTodoPath",
    "readonly property string txtFilePath: Directories.todoTxtPath",
    "return root.nexusBackend.toggleTask(String(item.id ?? \"\"))",
    "return root.nexusBackend.deleteTask(String(item.id ?? \"\"))",
    "function addTaskWithTime(desc, startTime, endTime)",
    "readonly property bool nexusSetupActive: root._nexusSetupActive",
    "readonly property bool nexusReady: root.nexusBackend.ready",
    "readonly property var nexusMigrationPreview: root.nexusBackend.migrationPreview",
    "function beginNexusSetup(): bool",
    "function cancelNexusSetup(): void",
    "function initializeSection()",
    "function previewInternalToNexus(): bool",
    "readonly property int internalItemCount: 0",
    "function migrateInternalToNexus(expectedInternalSha)",
    "function onMigrationFinished(success, payload): void",
    "function activateNexus(): bool",
    "function reactivateInternal(): bool",
    "function openNexusSource(): bool",
    "function toggleTask(taskId)",
    "function deleteTask(taskId)",
    "function openSource(taskId)",
    '"nexus://open?path=" + encodeURIComponent(root.nexusBackend.noteFullPath)',
]
for snippet in required_facade:
    assert snippet in facade, f"Todo facade lost contract: {snippet}"

assert "FileView {" not in facade, "persistence leaked into Todo facade"
assert "Process {" not in facade, "process implementation leaked into Todo facade"
assert "InternalTodoBackend {" not in facade, "retired external InternalTodoBackend must not be mounted in Todo facade"
assert "root._nexusSetupActive ? nexus.list" not in facade, "staging backend leaked into public canonical list"

required_internal = [
    "Scope {",
    "property string filePath: Directories.todoPath",
    "property string txtFilePath: Directories.todoTxtPath",
    "property var list: []",
    "property bool ready: false",
    "function addTask(desc)",
    "function markDone(index)",
    "function markUnfinished(index)",
    "function deleteItem(index)",
    "function refresh()",
    "function _parseTxt(text)",
    "FileView {",
    "Process {",
]
for snippet in required_internal:
    assert snippet in internal, f"internal Todo backend lost behavior: {snippet}"

assert "pragma Singleton" not in internal, "internal backend must not become a second singleton"
assert facade.count("if (!root.useNexus)") >= 5, "Todo mutations must fail closed when Nexus is disabled"
assert "signal migrationFinished(bool success, var payload)" in nexus
assert 'function onMigrationFinished(success, payload): void' in nexus
assert 'root.migrationFinished(success, payload)' in nexus

assert "InternalTodoBackend 1.0 InternalTodoBackend.qml" in qmldir
assert "NexusTodoBackend 1.0 NexusTodoBackend.qml" in qmldir
assert "DailyNoteTodoBackend 1.0 DailyNoteTodoBackend.qml" in qmldir
assert "singleton Todo 1.0 Todo.qml" in qmldir

print("Todo facade/backend contract: PASS")
