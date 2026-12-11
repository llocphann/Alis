pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

/**
 * Todo service facade.
 *
 * Nexus is the built-in primary database for Alis tasks. External storage outside
 * Nexus is retired; legacy internal Todo files are read-only migration sources.
 */
Singleton {
    id: root

    readonly property string requestedBackend: "nexus"
    // Shared vault for Nexus database, To-do, and Zettelkasten.
    // Falls back to Directories.defaultNexusVaultPath so fresh installs work immediately.
    readonly property string sharedVaultPath: Directories.nexusVaultPath
    readonly property bool useNexus: AlisIntergration.nexusEnabled
    readonly property string backend: "nexus"
    readonly property string nexusSourceMode:
        String(Config.options?.todo?.nexus?.sourceMode ?? "markdown-note")
    // One heading-based Markdown task source is the normal path. The old
    // managed-marker backend remains only as a persisted compatibility mode.
    readonly property bool useLegacyManagedNote:
        root.nexusSourceMode === "managed-note"
    readonly property bool useMarkdownNote:
        !root.useLegacyManagedNote
    readonly property var nexusBackend:
        root.useLegacyManagedNote ? nexus : dailyNexus

    property bool _nexusSetupActive: false
    property bool _migrationInFlight: false
    readonly property bool nexusSetupActive: root._nexusSetupActive
    readonly property bool nexusConfigured: root.nexusBackend.configured
    readonly property bool nexusReady: root.nexusBackend.ready
    readonly property bool nexusBusy: root.nexusBackend.busy
    readonly property string nexusErrorCode: root.nexusBackend.errorCode
    readonly property string nexusErrorMessage: root.nexusBackend.errorMessage
    readonly property var nexusCapabilities: root.nexusBackend.capabilities
    readonly property var nexusMigrationPreview: root.nexusBackend.migrationPreview
    readonly property var nexusList: root.nexusBackend.list
    readonly property string nexusNoteFullPath: root.nexusBackend.noteFullPath
    readonly property bool internalPersistenceBusy: false

    readonly property var list: root.useNexus ? root.nexusBackend.list : []
    readonly property bool ready: root.useNexus ? root.nexusBackend.ready : false
    readonly property bool busy: root.useNexus ? root.nexusBackend.busy : false
    readonly property string errorMessage: root.useNexus
        ? root.nexusBackend.errorMessage
        : Translation.tr("Nexus is disabled. Enable Nexus in Settings → Integrations.")
    readonly property string errorCode: root.useNexus
        ? root.nexusBackend.errorCode
        : "nexus-disabled"
    readonly property var capabilities: root.useNexus
        ? root.nexusBackend.capabilities
        : ({
            backend: "nexus",
            noteReadable: false,
            noteWritable: false,
            richMutationAvailable: false,
            lastError: root.errorMessage
        })
    readonly property string sourceLabel: {
        if (!root.useNexus)
            return "Nexus (Disabled)"
        if (root.useMarkdownNote)
            return "Nexus · Markdown"
        return "Nexus · " + String(Config.options?.todo?.nexus?.notePath ?? "")
    }
    readonly property int internalItemCount: 0

    // Legacy read-only path properties kept only for backward compatibility.
    readonly property string filePath: Directories.nexusTodoPath
    readonly property string txtFilePath: Directories.todoTxtPath

    NexusTodoBackend {
        id: nexus
        active: root.useNexus && root.useLegacyManagedNote
        vaultPath: root.sharedVaultPath
        notePath: String(Config.options?.todo?.nexus?.notePath ?? "Alis/Todo.md")
        preferTasksPlugin: Config.options?.todo?.nexus?.preferTasksPlugin ?? true
        allowBasicOfflineMutation:
            Config.options?.todo?.nexus?.allowBasicOfflineMutation ?? true
    }

    DailyNoteTodoBackend {
        id: dailyNexus
        active: root.useNexus && root.useMarkdownNote
        vaultPath: root.sharedVaultPath
        folder: String(Config.options?.todo?.nexus?.dailyNote?.folder
            ?? "00_Capture/01_Journal")
        noteFormat: String(Config.options?.todo?.nexus?.dailyNote?.format
            ?? "YYYY/MMMM/DD-MM-YYYY-dddd")
        plannerHeading: String(Config.options?.todo?.nexus?.dailyNote?.plannerHeading
            ?? "Tasks")
        plannerHeadingLevel: Number(
            Config.options?.todo?.nexus?.dailyNote?.plannerHeadingLevel ?? 2)
        defaultDurationMinutes: Number(
            Config.options?.todo?.nexus?.dailyNote?.defaultDurationMinutes ?? 30)
    }

    Connections {
        target: root.nexusBackend

        function onMigrationFinished(success, payload): void {
            root._migrationInFlight = false
        }

        function onMigrationCommitted(payload): void {
            root._migrationInFlight = false
        }
    }

    function _itemAt(index): var {
        if (!Number.isInteger(index) || index < 0 || index >= root.list.length)
            return null
        return root.list[index]
    }

    function beginNexusSetup(): bool {
        if (!root.useNexus)
            return false
        Qt.callLater(() => root.nexusBackend.reload())
        return true
    }

    function cancelNexusSetup(): void {
        root._nexusSetupActive = false
    }

    function refreshNexusSetup(): bool {
        if (!root.useNexus)
            return false
        root.nexusBackend.reload()
        return true
    }

    function initializeSection() {
        if (!root.useNexus)
            return false
        return root.nexusBackend.initializeSection()
    }

    function previewInternalToNexus(): bool {
        if (!root.useNexus)
            return false
        return root.nexusBackend.previewInternal(Directories.todoPath)
    }

    function migrateInternalToNexus(expectedInternalSha) {
        if (!root.useNexus || root._migrationInFlight)
            return false
        const started = root.nexusBackend.migrateInternal(
            Directories.todoPath,
            String(expectedInternalSha ?? "")
        )
        if (started)
            root._migrationInFlight = true
        return started
    }

    function activateNexus(): bool {
        return root.useNexus
    }

    function reactivateInternal(): bool {
        // External storage outside Nexus is retired.
        return false
    }


    function addItem(item) {
        if (!root.useNexus)
            return false
        const content = String(item?.content ?? item?.description ?? "")
        return root.useMarkdownNote
            ? dailyNexus.addTask(content, "", "")
            : nexus.addTask(content)
    }

    function addTask(desc) {
        return root.addTaskWithTime(desc, "", "")
    }

    function addTaskWithTime(desc, startTime, endTime) {
        if (!root.useNexus)
            return false
        const content = String(desc ?? "")
        if (root.useMarkdownNote)
            return dailyNexus.addTask(
                content,
                String(startTime ?? ""),
                String(endTime ?? "")
            )
        return nexus.addTask(content)
    }

    function toggleTask(taskId) {
        if (!root.useNexus)
            return false
        return root.nexusBackend.toggleTask(String(taskId ?? ""))
    }

    function deleteTask(taskId) {
        if (!root.useNexus)
            return false
        return root.nexusBackend.deleteTask(String(taskId ?? ""))
    }

    // Compatibility wrappers for the existing TodoWidget/Dashboard delegates.
    // They resolve the current item first so Nexus never mutates by index.
    function markDone(index) {
        if (!root.useNexus)
            return false
        const item = root._itemAt(index)
        if (!item)
            return false
        if (item.done === true)
            return true
        return root.nexusBackend.toggleTask(String(item.id ?? ""))
    }

    function markUnfinished(index) {
        if (!root.useNexus)
            return false
        const item = root._itemAt(index)
        if (!item)
            return false
        if (item.done !== true)
            return true
        return root.nexusBackend.toggleTask(String(item.id ?? ""))
    }

    function deleteItem(index) {
        if (!root.useNexus)
            return false
        const item = root._itemAt(index)
        if (!item)
            return false
        return root.nexusBackend.deleteTask(String(item.id ?? ""))
    }

    function refresh() {
        if (root.useNexus)
            root.nexusBackend.reload()
    }

    function reload() {
        root.refresh()
    }

    function openNexusSource(): bool {
        if (!root.useNexus
                || !root.nexusBackend.noteFullPath
                || root.nexusBackend.noteFullPath.length === 0)
            return false
        if (AlisIntergration.nexus && typeof AlisIntergration.nexus.openNote === "function") {
            AlisIntergration.nexus.openNote(root.nexusBackend.noteFullPath)
            return true
        }
        const uri = "nexus://open?path=" + encodeURIComponent(root.nexusBackend.noteFullPath)
        Quickshell.execDetached(["xdg-open", uri])
        return true
    }

    function openSource(taskId) {
        return root.openNexusSource()
    }

    onUseNexusChanged: {
        if (root.useNexus) {
            root._migrationInFlight = false
            root._nexusSetupActive = false
        }
    }
}
