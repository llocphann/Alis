pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

/**
 * Unified Todo & Planner Events service facade.
 *
 * Weekly/Yearly Planner Events (`Events.qml`, persisted inside `<nexusVault>/.nexus/db/planner-events.json`)
 * and To-Do tasks are ONE unified model: every Event is a To-Do task with interactive completion
 * state, and adding/toggling/editing/deleting a To-Do task updates the canonical Event directly.
 *
 * Whenever a date has >= 1 Event or To-Do (and Nexus/Vault is configured), the corresponding
 * Nexus Daily Journal note is automatically created (idempotently, atomically, never overwriting
 * existing user notes) and synced with that day's unified checklist.
 */
Singleton {
    id: root

    readonly property string requestedBackend: "nexus"
    // Shared vault for Nexus database, To-do, and Zettelkasten.
    // Falls back to Directories.defaultNexusVaultPath so fresh installs work immediately.
    readonly property string sharedVaultPath: Directories.nexusVaultPath
    readonly property bool useNexus: Boolean(AlisIntergration.nexusEnabled)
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

    // Optional date filter ("YYYY-MM-DD"). Empty string tracks today reactively.
    // Avoids synchronous DateTime -> GlobalStates -> AlisIntergration singleton
    // recursion during startup by rolling over via lightweight midnight timer
    // + dailyNexus.sourceDate updates.
    property string selectedDate: ""
    property string todayDateIso: Qt.formatDate(new Date(), "yyyy-MM-dd")
    readonly property string activeDateIso: {
        const clean = String(root.selectedDate ?? "").trim()
        return /^\d{4}-\d{2}-\d{2}$/.test(clean) ? clean : root.todayDateIso
    }

    property int _unifiedRevision: 0
    property var _pendingSyncDates: ({})
    property var _eventDatesCache: ({})
    property bool _applyingExternalMarkdownSync: false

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

    signal dailyNoteSynced(string dateIso, var payload)

    readonly property var list: {
        void root._unifiedRevision
        void root.activeDateIso
        if (!root.useNexus)
            return []
        if (root.useLegacyManagedNote)
            return root.nexusBackend.list
        return root._buildUnifiedListForDate(root.activeDateIso)
    }

    readonly property bool ready: {
        if (!root.useNexus)
            return false
        if (root.useLegacyManagedNote)
            return root.nexusBackend.ready
        return Boolean(Events.ready || dailyNexus.ready)
    }

    readonly property bool busy: {
        if (!root.useNexus)
            return false
        if (root.useLegacyManagedNote)
            return root.nexusBackend.busy
        return Boolean(Events.persistenceBusy || dailyNexus.busy)
    }

    readonly property string errorCode: {
        if (!root.useNexus)
            return "nexus-disabled"
        if (root.useLegacyManagedNote)
            return root.nexusBackend.errorCode
        if (!Events.ready && String(Events.errorMessage ?? "").length > 0)
            return "events_error"
        // A missing Daily Note is never an error: empty days stay clean without
        // creating empty files, and days with events auto-create their Daily Note.
        if (dailyNexus.errorCode === "daily_note_not_found")
            return ""
        return dailyNexus.ready || Events.ready ? "" : dailyNexus.errorCode
    }

    readonly property string errorMessage: {
        if (!root.useNexus)
            return Translation.tr("Nexus is disabled. Enable Nexus in Settings → Integrations.")
        if (root.useLegacyManagedNote)
            return root.nexusBackend.errorMessage
        if (!Events.ready && String(Events.errorMessage ?? "").length > 0)
            return String(Events.errorMessage)
        if (dailyNexus.errorCode === "daily_note_not_found")
            return ""
        return (dailyNexus.ready || Events.ready) ? "" : dailyNexus.errorMessage
    }

    readonly property var capabilities: root.useNexus
        ? Object.assign({}, root.nexusBackend.capabilities, {
            noteReadable: root.ready,
            noteWritable: root.ready,
            unifiedEvents: !root.useLegacyManagedNote,
            lastError: root.errorMessage
        })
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
            return "Planner · Nexus"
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

        onConfiguredChanged: {
            if (dailyNexus.configured && Events.ready)
                root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
        }

        onSourceDateChanged: {
            const sd = String(dailyNexus.sourceDate ?? "").trim()
            if (/^\d{4}-\d{2}-\d{2}$/.test(sd) && sd !== root.todayDateIso) {
                root.todayDateIso = sd
                root._unifiedRevision++
                root._scheduleDailyNoteSync([sd])
            }
        }

        onListChanged: {
            root._unifiedRevision++
        }

        onEventsSynced: (dateIso, payload) => {
            root.dailyNoteSynced(dateIso, payload)
        }

        onExternalMarkdownTasksChanged: (dateIso, tasks) => {
            root._reconcileExternalMarkdownToggles(dateIso, tasks)
        }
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

    Connections {
        target: Events
        ignoreUnknownSignals: true

        function onReadyChanged(): void {
            root._unifiedRevision++
            if (Events.ready) {
                root._rebuildEventDatesCache()
                root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
            }
        }

        function onListChanged(): void {
            root._unifiedRevision++
        }

        function onEventAdded(ev): void {
            root._unifiedRevision++
            const dates = root._extractConcreteDatesFromEvent(ev)
            root._cacheEventDates(ev?.id, dates)
            root._scheduleDailyNoteSync(dates.concat([root.activeDateIso, root.todayDateIso]))
        }

        function onEventUpdated(ev): void {
            root._unifiedRevision++
            const prevDates = root._eventDatesCache[String(ev?.id ?? "")] ?? []
            const nextDates = root._extractConcreteDatesFromEvent(ev)
            root._cacheEventDates(ev?.id, nextDates)
            root._scheduleDailyNoteSync(prevDates.concat(nextDates, [root.activeDateIso, root.todayDateIso]))
        }

        function onEventRemoved(id): void {
            root._unifiedRevision++
            const key = String(id ?? "")
            const prevDates = root._eventDatesCache[key] ?? []
            if (key in root._eventDatesCache) {
                const nextCache = Object.assign({}, root._eventDatesCache)
                delete nextCache[key]
                root._eventDatesCache = nextCache
            }
            root._scheduleDailyNoteSync(prevDates.concat([root.activeDateIso, root.todayDateIso]))
        }

        function onCompletionChanged(id, dateKey, done): void {
            root._unifiedRevision++
            const dk = String(dateKey ?? "").trim()
            root._scheduleDailyNoteSync(dk.length > 0 ? [dk] : [root.activeDateIso, root.todayDateIso])
        }

        function onExternalCompletionChanged(extKey, done): void {
            root._unifiedRevision++
            const m = /:(\d{4}-\d{2}-\d{2})$/.exec(String(extKey ?? ""))
            root._scheduleDailyNoteSync(m ? [m[1]] : [root.activeDateIso, root.todayDateIso])
        }
    }

    Connections {
        target: (typeof CalendarSync !== "undefined" && CalendarSync) ? CalendarSync : null
        ignoreUnknownSignals: true

        function onEventsUpdated(): void {
            root._unifiedRevision++
            root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
        }
    }

    Timer {
        id: midnightRolloverTimer
        interval: 86400000
        repeat: false
        running: false
        onTriggered: {
            const nowIso = Qt.formatDate(new Date(), "yyyy-MM-dd")
            if (nowIso !== root.todayDateIso) {
                root.todayDateIso = nowIso
                root._unifiedRevision++
                root._scheduleDailyNoteSync([nowIso])
            }
            root._armMidnightRolloverTimer()
        }
    }

    function _armMidnightRolloverTimer(): void {
        const now = new Date()
        const nextMidnight = new Date(now.getFullYear(), now.getMonth(), now.getDate() + 1, 0, 0, 2, 0)
        midnightRolloverTimer.interval = Math.max(5000, nextMidnight.getTime() - now.getTime())
        midnightRolloverTimer.restart()
    }

    Timer {
        id: dailySyncTimer
        interval: 220
        repeat: false
        onTriggered: root._flushPendingDailyNoteSyncs()
    }

    Component.onCompleted: {
        root._armMidnightRolloverTimer()
        if (Events.ready) {
            root._rebuildEventDatesCache()
            root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
        }
    }

    onActiveDateIsoChanged: {
        root._unifiedRevision++
        if (Events.ready)
            root._scheduleDailyNoteSync([root.activeDateIso])
    }

    function _parseLocalDateIso(dateIso): var {
        const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(dateIso ?? "").trim())
        if (!m) return null
        const dt = new Date(parseInt(m[1], 10), parseInt(m[2], 10) - 1, parseInt(m[3], 10), 0, 0, 0, 0)
        return Number.isFinite(dt.getTime()) ? dt : null
    }

    function _formatLocalDateIso(dt): string {
        if (!(dt instanceof Date) || !Number.isFinite(dt.getTime()))
            return ""
        return dt.getFullYear() + "-"
            + String(dt.getMonth() + 1).padStart(2, "0") + "-"
            + String(dt.getDate()).padStart(2, "0")
    }

    function _formatClockHm(rawDate): string {
        const dt = new Date(rawDate)
        if (!Number.isFinite(dt.getTime()))
            return ""
        return String(dt.getHours()).padStart(2, "0") + ":" + String(dt.getMinutes()).padStart(2, "0")
    }

    function _normalizeHm(raw): string {
        const m = /^\s*(\d{1,2}):(\d{2})\s*$/.exec(String(raw ?? ""))
        if (!m) return ""
        const h = parseInt(m[1], 10), mi = parseInt(m[2], 10)
        if (h < 0 || h > 23 || mi < 0 || mi > 59)
            return ""
        return String(h).padStart(2, "0") + ":" + String(mi).padStart(2, "0")
    }

    function _normTaskSignature(startTime, endTime, title): string {
        const st = root._normalizeHm(startTime)
        const en = st.length > 0 ? root._normalizeHm(endTime) : ""
        const cleanTitle = String(title ?? "").trim().replace(/\s+/g, " ").toLowerCase()
        return st + "|" + en + "|" + cleanTitle
    }

    function _extractConcreteDatesFromEvent(ev): var {
        if (!ev || typeof ev !== "object")
            return []
        const seen = ({})
        const out = []
        function addDate(raw, endRaw, isAllDay) {
            const startDt = new Date(raw)
            if (!Number.isFinite(startDt.getTime()))
                return
            const startDay = new Date(startDt.getFullYear(), startDt.getMonth(), startDt.getDate(), 0, 0, 0, 0)
            let spanDays = 1
            if (isAllDay && endRaw) {
                const endDt = new Date(endRaw)
                if (Number.isFinite(endDt.getTime()) && endDt > startDay) {
                    const endMid = new Date(endDt.getFullYear(), endDt.getMonth(), endDt.getDate(), 0, 0, 0, 0)
                    const diff = Math.round((endMid.getTime() - startDay.getTime()) / 86400000)
                    spanDays = Math.max(1, Math.min(14, diff))
                }
            }
            for (let d = 0; d < spanDays && out.length < 14; ++d) {
                const cur = new Date(startDay.getFullYear(), startDay.getMonth(), startDay.getDate() + d)
                const iso = root._formatLocalDateIso(cur)
                if (iso.length > 0 && !seen[iso]) {
                    seen[iso] = true
                    out.push(iso)
                }
            }
        }
        if (Array.isArray(ev.occurrences) && ev.occurrences.length > 0) {
            const slots = ev.occurrences
            const startIdx = Math.max(0, slots.length - 14)
            for (let i = startIdx; i < slots.length && out.length < 14; ++i) {
                const sl = slots[i]
                if (!sl) continue
                const slAllDay = sl.allDay !== undefined ? sl.allDay === true : ev.allDay === true
                addDate(sl.startDate || sl.dateTime, sl.endDate, slAllDay)
            }
        } else {
            addDate(ev.startDate || ev.dateTime, ev.endDate, ev.allDay === true)
        }
        return out
    }

    function _cacheEventDates(id, dates): void {
        if (id === undefined || id === null)
            return
        const next = Object.assign({}, root._eventDatesCache)
        next[String(id)] = Array.isArray(dates) ? dates.slice() : []
        root._eventDatesCache = next
    }

    function _rebuildEventDatesCache(): void {
        const next = ({})
        const items = Array.isArray(Events.list) ? Events.list : []
        for (let i = 0; i < items.length; ++i) {
            const ev = items[i]
            if (!ev || ev.id === undefined || ev.id === null)
                continue
            next[String(ev.id)] = root._extractConcreteDatesFromEvent(ev)
        }
        root._eventDatesCache = next
    }

    function _getExternalTasksForDate(dateIso: string, localTasks): var {
        if (typeof CalendarSync === "undefined" || !CalendarSync || typeof CalendarSync.getEventsForDate !== "function")
            return []
        const dayDt = root._parseLocalDateIso(dateIso)
        if (!dayDt)
            return []
        const raw = CalendarSync.getEventsForDate(dayDt)
        if (!Array.isArray(raw) || raw.length === 0)
            return []

        const localGoogleIds = ({})
        const localSigs = ({})
        for (let i = 0; i < localTasks.length; ++i) {
            const t = localTasks[i]
            if (!t) continue
            const ev = t.event
            if (ev) {
                for (const key of ["googleEventId", "uid", "iCalUID", "externalId"]) {
                    const val = String(ev[key] ?? "").trim()
                    if (val.length > 0)
                        localGoogleIds[val] = true
                }
            }
            localSigs[root._normTaskSignature(t.startTime, t.endTime, t.title || t.content)] = true
        }

        const out = []
        const seenExt = ({})
        for (let i = 0; i < raw.length; ++i) {
            const ev = raw[i]
            if (!ev || typeof ev !== "object")
                continue
            if (ev.isHoliday === true || ev.kind === "holiday")
                continue
            const title = String(ev.title ?? ev.summary ?? "").trim()
            if (!title.length)
                continue
            let duplicatedLocal = false
            for (const key of ["googleEventId", "uid", "iCalUID", "externalId", "id"]) {
                const val = String(ev[key] ?? "").trim()
                if (val.length > 0 && localGoogleIds[val]) {
                    duplicatedLocal = true
                    break
                }
            }
            if (duplicatedLocal)
                continue

            const isAllDay = ev.allDay === true
            const startTime = isAllDay ? "" : root._formatClockHm(ev.startDate || ev.dateTime)
            const endTime = isAllDay ? "" : root._formatClockHm(ev.endDate)
            const sig = root._normTaskSignature(startTime, endTime, title)
            if (localSigs[sig] || seenExt[sig])
                continue
            seenExt[sig] = true

            const rawId = String(ev.uid || ev.googleEventId || ev.iCalUID || ev.id || title).trim()
            const extKey = "ext:" + rawId + ":" + dateIso
            const done = (typeof Events.isExternalCompleted === "function")
                ? Events.isExternalCompleted(extKey) : false
            out.push({
                id: extKey,
                extKey: extKey,
                eventId: null,
                occurrenceIndex: -1,
                dateKey: dateIso,
                content: title,
                title: title,
                description: String(ev.description ?? ""),
                done: done,
                startTime: startTime,
                endTime: endTime,
                startDate: String(ev.startDate || ev.dateTime || ""),
                endDate: String(ev.endDate || ""),
                allDay: isAllDay,
                category: String(ev.category || "calendar"),
                priority: "normal",
                recurrence: "none",
                virtual: false,
                source: "external",
                readOnlyDelete: true,
                location: String(ev.location ?? ""),
                color: String(ev.sourceColor ?? ev.color ?? ""),
                event: ev
            })
        }
        return out
    }

    function getEventsPayloadForDate(dateIso: string): var {
        const cleanDate = String(dateIso ?? "").trim() || root.todayDateIso
        const localTasks = (Events.ready && typeof Events.getTasksForDate === "function")
            ? Array.from(Events.getTasksForDate(cleanDate) ?? [])
            : []
        const extTasks = root._getExternalTasksForDate(cleanDate, localTasks)
        const combined = localTasks.concat(extTasks)
        combined.sort((a, b) => {
            if ((a.allDay === true) !== (b.allDay === true))
                return a.allDay === true ? -1 : 1
            const as = String(a.startTime ?? "")
            const bs = String(b.startTime ?? "")
            if (as !== bs) return as.localeCompare(bs)
            return String(a.title ?? a.content ?? "").localeCompare(String(b.title ?? b.content ?? ""))
        })
        return combined
    }

    function _buildUnifiedListForDate(dateIso: string): var {
        const combined = root.getEventsPayloadForDate(dateIso)
        const sigs = ({})
        for (let i = 0; i < combined.length; ++i) {
            const it = combined[i]
            sigs[root._normTaskSignature(it.startTime, it.endTime, it.title || it.content)] = true
        }

        // Preserve any manual Markdown-only checkboxes the user typed directly
        // inside today's Daily Journal note outside the managed events block.
        if (dailyNexus.ready && dateIso === dailyNexus.sourceDate && Array.isArray(dailyNexus.list)) {
            for (let i = 0; i < dailyNexus.list.length; ++i) {
                const mdTask = dailyNexus.list[i]
                if (!mdTask || mdTask.eventManaged === true)
                    continue
                const title = String(mdTask.content ?? "").trim()
                if (!title.length)
                    continue
                const sig = root._normTaskSignature(mdTask.startTime, mdTask.endTime, title)
                if (sigs[sig])
                    continue
                sigs[sig] = true
                combined.push(Object.assign({}, mdTask, {
                    title: title,
                    source: "markdown",
                    dateKey: dateIso,
                    allDay: String(mdTask.startTime ?? "").length === 0
                }))
            }
        }
        return combined
    }

    function _scheduleDailyNoteSync(dates): void {
        if (!root.useNexus || !root.useMarkdownNote)
            return
        const arr = Array.isArray(dates) ? dates : [dates]
        let added = false
        const next = Object.assign({}, root._pendingSyncDates)
        for (let i = 0; i < arr.length; ++i) {
            const dk = String(arr[i] ?? "").trim()
            if (/^\d{4}-\d{2}-\d{2}$/.test(dk)) {
                next[dk] = true
                added = true
            }
        }
        if (added) {
            root._pendingSyncDates = next
            dailySyncTimer.restart()
        }
    }

    function _flushPendingDailyNoteSyncs(): void {
        if (!root.useNexus || !root.useMarkdownNote || !Events.ready || !dailyNexus.configured)
            return
        const keys = Object.keys(root._pendingSyncDates)
        root._pendingSyncDates = ({})
        for (let i = 0; i < keys.length; ++i)
            root.syncDateToDailyNote(keys[i])
    }

    function syncDateToDailyNote(dateIso: string): bool {
        if (!root.useNexus || !root.useMarkdownNote || !Events.ready || !dailyNexus.configured)
            return false
        const cleanDate = String(dateIso ?? "").trim() || root.todayDateIso
        if (!/^\d{4}-\d{2}-\d{2}$/.test(cleanDate))
            return false
        const eventsPayload = root.getEventsPayloadForDate(cleanDate)
        return dailyNexus.syncEventsForDate(cleanDate, eventsPayload)
    }

    function _reconcileExternalMarkdownToggles(dateIso: string, mdTasks): void {
        if (root._applyingExternalMarkdownSync || !Events.ready || !Array.isArray(mdTasks))
            return
        const cleanDate = String(dateIso ?? "").trim()
        if (!/^\d{4}-\d{2}-\d{2}$/.test(cleanDate))
            return
        const currentEvents = root.getEventsPayloadForDate(cleanDate)
        if (currentEvents.length === 0)
            return

        const bySig = ({})
        for (let i = 0; i < currentEvents.length; ++i) {
            const ev = currentEvents[i]
            const sig = root._normTaskSignature(ev.startTime, ev.endTime, ev.title || ev.content)
            if (!(sig in bySig))
                bySig[sig] = ev
        }

        root._applyingExternalMarkdownSync = true
        try {
            for (let i = 0; i < mdTasks.length; ++i) {
                const mt = mdTasks[i]
                if (!mt || mt.eventManaged !== true)
                    continue
                const sig = root._normTaskSignature(mt.startTime, mt.endTime, mt.content)
                const match = bySig[sig]
                if (!match)
                    continue
                const targetDone = mt.done === true
                if (match.done === targetDone)
                    continue
                if (match.source === "events" && typeof Events.setOccurrenceCompleted === "function") {
                    Events.setOccurrenceCompleted(match.eventId, cleanDate, targetDone, match.occurrenceIndex)
                } else if (match.source === "external" && typeof Events.setExternalCompleted === "function") {
                    Events.setExternalCompleted(match.extKey || match.id, targetDone)
                }
            }
        } finally {
            root._applyingExternalMarkdownSync = false
        }
    }

    function _itemAt(index): var {
        const items = root.list
        if (!Number.isInteger(index) || index < 0 || index >= items.length)
            return null
        return items[index]
    }

    function _itemById(taskId: string): var {
        const target = String(taskId ?? "")
        if (!target.length)
            return null
        const items = root.list
        for (let i = 0; i < items.length; ++i) {
            if (String(items[i]?.id ?? "") === target)
                return items[i]
        }
        return null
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
        if (root.useMarkdownNote && Events.ready)
            root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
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
        const content = String(item?.content ?? item?.title ?? item?.description ?? "")
        const startTime = String(item?.startTime ?? "")
        const endTime = String(item?.endTime ?? "")
        const dateIso = String(item?.dateKey ?? item?.date ?? "")
        return root.addTaskWithTimeForDate(content, startTime, endTime, dateIso)
    }

    function addTask(desc) {
        return root.addTaskWithTime(desc, "", "")
    }

    function addTaskWithTime(desc, startTime, endTime) {
        return root.addTaskWithTimeForDate(desc, startTime, endTime, "")
    }

    function addTaskWithTimeForDate(desc, startTime, endTime, dateOrIso) {
        if (!root.useNexus)
            return false
        const content = String(desc ?? "").trim()
        if (!content.length)
            return false
        if (root.useLegacyManagedNote)
            return nexus.addTask(content)

        const targetDate = String(dateOrIso ?? "").trim() || root.activeDateIso
        if (Events.ready && typeof Events.addTaskEvent === "function") {
            const defaultDur = Number(
                Config.options?.todo?.nexus?.dailyNote?.defaultDurationMinutes ?? 30
            )
            const created = Events.addTaskEvent(
                content,
                targetDate,
                String(startTime ?? ""),
                String(endTime ?? ""),
                { durationMinutes: defaultDur }
            )
            if (created) {
                root._scheduleDailyNoteSync([targetDate])
                return true
            }
            return false
        }
        return dailyNexus.addTask(
            content,
            String(startTime ?? ""),
            String(endTime ?? "")
        )
    }

    function updateTask(taskId, fields): bool {
        if (!root.useNexus)
            return false
        const id = String(taskId ?? "")
        if (!id.length || !fields || typeof fields !== "object")
            return false
        if (!root.useLegacyManagedNote && id.startsWith("ev:") && Events.ready
                && typeof Events.updateTaskById === "function") {
            return Events.updateTaskById(id, fields)
        }
        return false
    }

    function toggleTask(taskId) {
        if (!root.useNexus)
            return false
        const id = String(taskId ?? "")
        if (!id.length)
            return false
        if (root.useLegacyManagedNote)
            return root.nexusBackend.toggleTask(id)
        if (id.startsWith("ev:") && typeof Events.toggleTaskById === "function")
            return Events.toggleTaskById(id)
        if (id.startsWith("ext:") && typeof Events.toggleExternalCompleted === "function")
            return Events.toggleExternalCompleted(id)
        return root.nexusBackend.toggleTask(id)
    }

    function deleteTask(taskId) {
        if (!root.useNexus)
            return false
        const id = String(taskId ?? "")
        if (!id.length)
            return false
        if (root.useLegacyManagedNote)
            return root.nexusBackend.deleteTask(id)
        if (id.startsWith("ev:") && typeof Events.deleteTaskById === "function")
            return Events.deleteTaskById(id)
        if (id.startsWith("ext:"))
            return false
        return root.nexusBackend.deleteTask(id)
    }

    // Compatibility wrappers for the existing TodoWidget/Dashboard delegates.
    function markDone(index) {
        if (!root.useNexus)
            return false
        const item = root._itemAt(index)
        if (!item)
            return false
        if (item.done === true)
            return true
        if (!root.useLegacyManagedNote) {
            if (item.source === "events" && typeof Events.setOccurrenceCompleted === "function")
                return Events.setOccurrenceCompleted(item.eventId, item.dateKey, true, item.occurrenceIndex)
            if (item.source === "external" && typeof Events.setExternalCompleted === "function")
                return Events.setExternalCompleted(item.extKey || item.id, true)
        }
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
        if (!root.useLegacyManagedNote) {
            if (item.source === "events" && typeof Events.setOccurrenceCompleted === "function")
                return Events.setOccurrenceCompleted(item.eventId, item.dateKey, false, item.occurrenceIndex)
            if (item.source === "external" && typeof Events.setExternalCompleted === "function")
                return Events.setExternalCompleted(item.extKey || item.id, false)
        }
        return root.nexusBackend.toggleTask(String(item.id ?? ""))
    }

    function deleteItem(index) {
        if (!root.useNexus)
            return false
        const item = root._itemAt(index)
        if (!item)
            return false
        if (!root.useLegacyManagedNote) {
            if (item.source === "events" && typeof Events.deleteTaskById === "function")
                return Events.deleteTaskById(String(item.id ?? ""))
            if (item.source === "external")
                return false
        }
        return root.nexusBackend.deleteTask(String(item.id ?? ""))
    }

    function refresh() {
        if (root.useNexus) {
            root.nexusBackend.reload()
            if (root.useMarkdownNote && Events.ready)
                root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
        }
    }

    function reload() {
        root.refresh()
    }

    function openNexusSource(): bool {
        if (!root.useNexus)
            return false
        const path = String(root.nexusBackend.noteFullPath ?? "")
        if (path.length > 0) {
            if (AlisIntergration.nexus && typeof AlisIntergration.nexus.openNote === "function") {
                AlisIntergration.nexus.openNote(path)
                return true
            }
            const uri = "nexus://open?path=" + encodeURIComponent(root.nexusBackend.noteFullPath)
            Quickshell.execDetached(["xdg-open", uri])
            return true
        }
        if (root.useMarkdownNote && AlisIntergration.nexus
                && typeof AlisIntergration.nexus.openDailyNote === "function") {
            AlisIntergration.nexus.openDailyNote(root.activeDateIso)
            return true
        }
        return false
    }

    function openSource(taskId) {
        return root.openNexusSource()
    }

    onUseNexusChanged: {
        if (root.useNexus) {
            root._migrationInFlight = false
            root._nexusSetupActive = false
            if (root.useMarkdownNote && Events.ready)
                root._scheduleDailyNoteSync([root.activeDateIso, root.todayDateIso])
        }
    }
}
