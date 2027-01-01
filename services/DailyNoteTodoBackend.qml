pragma ComponentBehavior: Bound

import QtQuick
import Quickshell

Scope {
    id: root
    readonly property var implementation: backendLoader.item
    property string missingOperationError: ""
    property bool active: false
    property string vaultPath: ""
    property string folder: "00_Capture/01_Journal"
    property string noteFormat: "YYYY/MMMM/DD-MM-YYYY-dddd"
    property string plannerHeading: "Tasks"
    property int plannerHeadingLevel: 2
    property int defaultDurationMinutes: 30
    readonly property var list: root.implementation?.list ?? ([])
    readonly property bool ready: root.implementation?.ready ?? (false)
    readonly property bool busy: root.implementation?.busy ?? (false)
    readonly property string errorCode: root.implementation?.errorCode ?? (root.missingOperationError ? "integration-unavailable" : "")
    readonly property string errorMessage: root.implementation?.errorMessage ?? (root.missingOperationError)
    readonly property string noteFullPath: root.implementation?.noteFullPath ?? ("")
    readonly property string sourceDate: root.implementation?.sourceDate ?? ("")
    readonly property var documentMeta: root.implementation?.documentMeta ?? (({}))
    readonly property var managedMeta: root.implementation?.managedMeta ?? (({}))
    readonly property var migrationPreview: root.implementation?.migrationPreview ?? (null)
    readonly property var capabilities: root.implementation?.capabilities ?? (({backend:"nexus",noteReadable:false,noteWritable:false,richMutationAvailable:false,lastError:root.missingOperationError}))
    readonly property bool configured: root.implementation?.configured ?? (false)
    readonly property string helperPath: root.implementation?.helperPath ?? ("")
    readonly property string watchPath: root.implementation?.watchPath ?? ("")
    signal migrationCommitted(var payload)
    signal migrationFinished(bool success, var payload)
    signal agendaMutationFinished(bool success,var payload)
    signal eventsSynced(string dateIso, var payload)
    signal externalMarkdownTasksChanged(string dateIso, var tasks)
    function syncEventsForDate(dateIso: string, eventsList): bool {
        if (typeof root.implementation?.syncEventsForDate === "function")
            return root.implementation.syncEventsForDate(dateIso, eventsList)
        return false
    }
    function deleteAgenda(link): bool {
        if(typeof root.implementation?.deleteAgenda === "function")return root.implementation.deleteAgenda(link)
        root.missingOperationError="Update the optional integration to link Agenda"
        return false
    }
    function unlinkAgenda(link): bool {
        if(typeof root.implementation?.unlinkAgenda === "function")return root.implementation.unlinkAgenda(link)
        root.missingOperationError="Update the optional integration to link Agenda"
        return false
    }
    function ensureAgenda(event): bool {
        if(typeof root.implementation?.ensureAgenda === "function")return root.implementation.ensureAgenda(event)
        root.missingOperationError="Update the optional integration to link Agenda"
        return false
    }
    function refresh(): void {
        if (root.implementation) return root.implementation.refresh()
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
    }
    function reload(): void {
        if (root.implementation) return root.implementation.reload()
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
    }
    function refreshCapabilities(): void {
        if (root.implementation) return root.implementation.refreshCapabilities()
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
    }
    function initializeSection(): bool {
        if (root.implementation) return root.implementation.initializeSection()
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    function previewInternal(internalJsonPath: string): bool {
        if (root.implementation) return root.implementation.previewInternal(internalJsonPath)
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    function migrateInternal(internalJsonPath: string, expectedInternalSha: string): bool {
        if (root.implementation) return root.implementation.migrateInternal(internalJsonPath, expectedInternalSha)
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    function addTask(text: string, startTime: string, endTime: string): bool {
        if (root.implementation) return root.implementation.addTask(text, startTime, endTime)
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    function toggleTask(taskId: string): bool {
        if (root.implementation) return root.implementation.toggleTask(taskId)
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    function deleteTask(taskId: string): bool {
        if (root.implementation) return root.implementation.deleteTask(taskId)
        root.missingOperationError = "Install and enable the Alis-Intergration integration to use this action"
        return false
    }
    Connections {
        target: root.implementation
        ignoreUnknownSignals:true
        function onAgendaMutationFinished(success,payload): void {root.agendaMutationFinished(success,payload)}
        function onMigrationCommitted(payload): void {root.migrationCommitted(payload)}
        function onMigrationFinished(success, payload): void {root.migrationFinished(success, payload)}
        function onEventsSynced(dateIso, payload): void {root.eventsSynced(dateIso, payload)}
        function onExternalMarkdownTasksChanged(dateIso, tasks): void {root.externalMarkdownTasksChanged(dateIso, tasks)}
    }
    Loader {
        id: backendLoader
        active: root.active && AlisIntergration.nexusEnabled
        function syncSource(): void {
            if (active && String(source).length === 0)
                setSource(AlisIntergration.backendSource("daily"), {active:root.active, vaultPath:root.vaultPath, folder:root.folder, noteFormat:root.noteFormat, plannerHeading:root.plannerHeading, plannerHeadingLevel:root.plannerHeadingLevel, defaultDurationMinutes:root.defaultDurationMinutes})
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
        onLoaded: {
            item.active = Qt.binding(() => root.active)
            item.vaultPath = Qt.binding(() => root.vaultPath)
            item.folder = Qt.binding(() => root.folder)
            item.noteFormat = Qt.binding(() => root.noteFormat)
            item.plannerHeading = Qt.binding(() => root.plannerHeading)
            item.plannerHeadingLevel = Qt.binding(() => root.plannerHeadingLevel)
            item.defaultDurationMinutes = Qt.binding(() => root.defaultDurationMinutes)
        }
    }
}
