pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import "calendar_ics.js" as IcsParser

// External calendar sync via ICS/iCal URLs.
// Fetches calendars periodically, parses ICS to JSON, and caches results.
// Zero external deps — uses curl for fetching and JS for parsing.
Singleton {
    id: root

    readonly property bool enabled: Config.options?.calendar?.externalSync?.enable ?? false
    function normalizeUrl(rawUrl): string {
        const trimmed = String(rawUrl ?? "").trim()
        if (!trimmed) return ""
        return trimmed.replace(/^webcals?:\/\//i, "https://")
    }
    function isHolidaySource(source): bool {
        if (!source || typeof source !== "object") return false
        if (source.isHoliday === true || source.kind === "holiday") return true
        const url = String(source.url ?? "").toLowerCase()
        return url.includes("%23holiday%40group.v.calendar.google.com")
            || url.includes("#holiday@group.v.calendar.google.com")
            || url.includes("/holidays/")
    }
    readonly property var holidayPresets: [
        {
            id: "preset_vn_vi",
            name: "Vietnam Holidays (VI · Solar & Lunar)",
            shortLabel: "Vietnam (VI)",
            url: "https://calendar.google.com/calendar/ical/vi.vietnamese%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#EA4335"
        },
        {
            id: "preset_vn_en",
            name: "Vietnam Holidays (EN · Solar & Lunar)",
            shortLabel: "Vietnam (EN)",
            url: "https://calendar.google.com/calendar/ical/en.vietnamese%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#E67C73"
        },
        {
            id: "preset_us",
            name: "United States Holidays",
            shortLabel: "United States",
            url: "https://calendar.google.com/calendar/ical/en.usa%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#4285F4"
        },
        {
            id: "preset_jp",
            name: "Japan Holidays",
            shortLabel: "Japan",
            url: "https://calendar.google.com/calendar/ical/en.japanese%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#D81B60"
        },
        {
            id: "preset_uk",
            name: "United Kingdom Holidays",
            shortLabel: "UK",
            url: "https://calendar.google.com/calendar/ical/en.uk%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#7986CB"
        },
        {
            id: "preset_kr",
            name: "South Korea Holidays",
            shortLabel: "South Korea",
            url: "https://calendar.google.com/calendar/ical/en.south_korea%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#FF6D01"
        },
        {
            id: "preset_sg",
            name: "Singapore Holidays",
            shortLabel: "Singapore",
            url: "https://calendar.google.com/calendar/ical/en.singapore%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#33B679"
        },
        {
            id: "preset_de",
            name: "Germany Holidays",
            shortLabel: "Germany",
            url: "https://calendar.google.com/calendar/ical/en.german%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#F6BF26"
        },
        {
            id: "preset_fr",
            name: "France Holidays",
            shortLabel: "France",
            url: "https://calendar.google.com/calendar/ical/en.french%23holiday%40group.v.calendar.google.com/public/basic.ics",
            color: "#8E24AA"
        }
    ]
    property bool _destroying: false

    readonly property var sources: {
        if (root._destroying)
            return []
        const configured = (typeof Config !== "undefined" && Config)
            ? Config.options?.calendar?.externalSync?.sources
            : null
        if (!configured || typeof configured.length !== "number")
            return []
        const list = Array.from(configured)
        return list
            .filter(source => source && typeof source === "object" && !Array.isArray(source))
            .map(source => {
                const normUrl = root.normalizeUrl(source.url)
                const holiday = root.isHolidaySource(source)
                return Object.assign({}, source, {
                    url: normUrl,
                    isHoliday: holiday,
                    kind: holiday ? "holiday" : (source.kind || "event")
                })
            })
    }
    readonly property int refreshMinutes: {
        const configured = Number(Config.options?.calendar?.externalSync?.refreshMinutes)
        return Number.isFinite(configured) && configured > 0
            ? Math.max(1, Math.round(configured)) : 15
    }
    readonly property int fetchIntervalMs: root.refreshMinutes * 60 * 1000

    // All external events, merged from every enabled ICS source + Google Calendar
    property var _icsEvents: []
    property var googleEvents: []
    property var events: []
    // Per-source metadata (id, name, color, lastFetch, eventCount, error)
    property var sourceStatuses: ({})
    property bool fetching: false
    property bool ready: false

    // Google Calendar OAuth integration state
    readonly property bool googleEnabled: Config.options?.calendar?.google?.enable ?? false
    readonly property bool googleTwoWaySync: Config.options?.calendar?.google?.twoWaySync ?? true
    readonly property bool googleSyncWorkouts: Config.options?.calendar?.google?.syncWorkouts ?? true
    readonly property int googleRefreshMinutes: {
        const configured = Number(Config.options?.calendar?.google?.refreshMinutes)
        return Number.isFinite(configured) && configured > 0
            ? Math.max(5, Math.round(configured)) : 15
    }
    readonly property string googleScriptPath: {
        if (typeof AlisIntergration === "undefined" || !AlisIntergration)
            return ""
        // Reference probe and plugin-map properties directly so QML tracks async changes.
        const _avail = AlisIntergration.available
        const _probe = AlisIntergration.initialProbeDone
        const _ids = AlisIntergration.installedPluginIds
        const _roots = AlisIntergration.pluginRoots
        const _scripts = AlisIntergration.scriptEntries
        void _avail; void _probe; void _ids; void _roots; void _scripts
        return typeof AlisIntergration.plannerGoogleCalendarScriptPath === "function"
            ? AlisIntergration.plannerGoogleCalendarScriptPath() : ""
    }
    readonly property string googleCachePath: `${Directories.plannerStateDir}/google-calendar-cache.json`
    readonly property string localSyncSnapshotPath: `${Directories.plannerStateDir}/google-local-events-snapshot.json`
    property bool googleConnected: false
    property bool googleHasClientSecret: false
    property string googleEmail: ""
    property var googleCalendars: []
    readonly property var writableGoogleCalendars: {
        const list = Array.isArray(root.googleCalendars) ? root.googleCalendars : []
        return list.filter(c => c && typeof c === "object"
            && c.canWrite === true
            && !String(c.id || "").toLowerCase().includes("#holiday@group.v.calendar.google.com"))
    }
    readonly property bool canCreateGoogleEvent: root.googleEnabled
        && root.googleConnected
        && root.googleTwoWaySync
        && (root.writableGoogleCalendars.length > 0 || (Array.isArray(root.googleCalendars) && root.googleCalendars.length === 0))
    property bool googleSyncing: false
    property bool _googleSyncPending: false
    property bool _snapshotSavePending: false
    property bool _applyingRemoteMutations: false
    property bool _reconcilingIcs: false
    property bool _initialLocalSyncDone: false
    property int googleSyncedLocalCount: 0
    readonly property bool googleMutating: googleMutProc.running
    property bool googleAuthPending: false
    property string googleError: ""
    property string googleLastSync: ""

    signal eventsUpdated()
    signal fetchStarted()
    signal fetchFinished(bool success)
    signal sourceError(string sourceId, string error)
    signal googleStatusChanged()
    signal googleMutationFinished(bool ok, string action, var payload)

    function _extractGoogleIcsCalId(rawUrl: string): string {
        const s = String(rawUrl || "").trim()
        const m = /https?:\/\/calendar\.google\.com\/calendar\/ical\/([^\/?#]+)/i.exec(s)
        if (!m) return ""
        try {
            return decodeURIComponent(m[1]).trim().toLowerCase()
        } catch (_e) {
            return String(m[1] || "").trim().toLowerCase()
        }
    }

    function _extractHolidayCountry(calId: string): string {
        const m = /^(?:[a-z]{2,3}\.)?([a-z_]+)#holiday@group\.v\.calendar\.google\.com$/i.exec(String(calId || "").trim())
        return m ? String(m[1] || "").toLowerCase() : ""
    }

    function reconcileDuplicateIcsSources(): void {
        if (root._reconcilingIcs || !root.googleConnected || !root.googleEnabled)
            return
        const cals = Array.isArray(root.googleCalendars) ? root.googleCalendars : []
        if (cals.length === 0)
            return
        const activeCalIds = new Set()
        const activeHolidayCountries = new Set()
        if (root.googleEmail)
            activeCalIds.add(String(root.googleEmail).trim().toLowerCase())
        for (let i = 0; i < cals.length; ++i) {
            const c = cals[i]
            if (!c || !c.id || !root.googleIsCalendarSelected(String(c.id)))
                continue
            const cid = String(c.id).trim().toLowerCase()
            activeCalIds.add(cid)
            const hc = root._extractHolidayCountry(cid)
            if (hc)
                activeHolidayCountries.add(hc)
        }
        const currentSources = Array.from(Config.options?.calendar?.externalSync?.sources ?? [])
        if (currentSources.length === 0)
            return
        let changed = false
        const disabledIds = new Set()
        const nextSources = currentSources.map(src => {
            if (!src || typeof src !== "object")
                return src
            if (src.enabled === false) {
                if (src.id)
                    disabledIds.add(String(src.id))
                return src
            }
            const icsCalId = root._extractGoogleIcsCalId(String(src.url || ""))
            if (!icsCalId)
                return src
            const hc = root._extractHolidayCountry(icsCalId)
            const isDup = activeCalIds.has(icsCalId) || (hc.length > 0 && activeHolidayCountries.has(hc))
            if (!isDup)
                return src
            changed = true
            if (src.id)
                disabledIds.add(String(src.id))
            return Object.assign({}, src, {
                enabled: false,
                dedupedByGoogleOAuth: true
            })
        })
        const hasStaleIcs = disabledIds.size > 0 && Array.isArray(root._icsEvents)
            && root._icsEvents.some(e => disabledIds.has(String(e?.sourceId ?? "")))
        if (!changed && !hasStaleIcs)
            return
        root._reconcilingIcs = true
        try {
            if (changed)
                Config.setNestedValue("calendar.externalSync.sources", nextSources)
            if (hasStaleIcs) {
                root._icsEvents = root._icsEvents.filter(e => !disabledIds.has(String(e?.sourceId ?? "")))
                root._rebuildCombinedEvents()
                root.saveCache()
            }
        } finally {
            root._reconcilingIcs = false
        }
    }

    function _rebuildCombinedEvents(): void {
        const ics = Array.isArray(root._icsEvents) ? root._icsEvents : []
        const gcal = (root.googleEnabled && Array.isArray(root.googleEvents)) ? root.googleEvents : []
        if (gcal.length > 0 && ics.length > 0) {
            const gSigs = new Set()
            for (let i = 0; i < gcal.length; ++i) {
                const ge = gcal[i]
                if (!ge) continue
                const day = String(ge.startDate || "").slice(0, 10)
                const title = String(ge.title || "").trim().toLowerCase()
                if (day && title)
                    gSigs.add(day + "|" + title + "|" + (ge.isHoliday ? "1" : "0"))
            }
            const filteredIcs = ics.filter(ie => {
                if (!ie) return false
                const day = String(ie.startDate || "").slice(0, 10)
                const title = String(ie.title || "").trim().toLowerCase()
                return !gSigs.has(day + "|" + title + "|" + (ie.isHoliday ? "1" : "0"))
            })
            root.events = filteredIcs.concat(gcal)
        } else {
            root.events = ics.concat(gcal)
        }
        root.eventsUpdated()
    }

    // Cache file for persisting between sessions
    readonly property string cachePath: Directories.calendarSyncCachePath

    property bool _initialFetchPending: false
    Component.onCompleted: {
        if (root.sources.length > 0 || root.googleEnabled)
            root.scheduleHardenPermissions()
        if (root.googleEnabled)
            googleCacheFileView.reload()
        if (root.googleScriptPath.length > 0)
            Qt.callLater(root.googleRefreshStatus)
        if (!root.enabled) {
            root.ready = true
            return
        }
        root._initialFetchPending = root.sources.length > 0
        loadCache()
    }

    Component.onDestruction: {
        root._destroying = true
        hardenPermTimer.stop()
        fetchTimer.stop()
        googleSyncTimer.stop()
    }

    function _computeCalendarHardenSignature(): string {
        if (root._destroying)
            return ""
        const s = Array.isArray(root.sources) ? root.sources : []
        const g = Boolean(root.googleEnabled)
        const cfg = (typeof Config !== "undefined" && Config)
            ? (Config.options?.calendar?.google ?? null)
            : null
        let srcKey = ""
        for (let i = 0; i < s.length; ++i)
            srcKey += String(s[i]?.url ?? s[i]?.id ?? i) + "|"
        return `${s.length}:${srcKey}:${g}:${String(cfg?.clientId ?? "")}:${String(cfg?.accountEmail ?? "")}`
    }

    Connections {
        target: Config
        function onRevisionChanged(): void {
            if (root._destroying)
                return
            const srcList = Array.isArray(root.sources) ? root.sources : []
            const curSources = srcList.length
            const curGoogle = Boolean(root.googleEnabled)
            if (!(curSources > 0 || curGoogle))
                return
            const curSig = root._computeCalendarHardenSignature()
            if (curSig === root._lastHardenedSignature)
                return
            const curRev = Number(Config.revision ?? 0)
            if (curRev === root._lastHardenedRevision)
                return
            const now = Date.now()
            if (root._lastHardenMs > 0
                    && (now - root._lastHardenMs) < 2000
                    && curSources === root._lastHardenedSourceCount
                    && curGoogle === root._lastHardenedGoogleEnabled)
                return
            root.scheduleHardenPermissions()
        }
    }

    property bool _hardenPermPending: false
    property int _lastHardenedRevision: -1
    property string _lastHardenedSignature: ""
    property double _lastHardenMs: 0
    property int _lastHardenedSourceCount: -1
    property bool _lastHardenedGoogleEnabled: false

    function scheduleHardenPermissions(): void {
        if (root._destroying)
            return
        if (chmodProc.running) {
            root._hardenPermPending = true
            return
        }
        hardenPermTimer.restart()
    }

    function hardenPermissions(): void {
        if (root._destroying)
            return
        if (chmodProc.running) {
            root._hardenPermPending = true
            return
        }
        root._hardenPermPending = false
        const srcList = Array.isArray(root.sources) ? root.sources : []
        root._lastHardenedRevision = Number(Config.revision ?? 0)
        root._lastHardenedSignature = root._computeCalendarHardenSignature()
        root._lastHardenMs = Date.now()
        root._lastHardenedSourceCount = srcList.length
        root._lastHardenedGoogleEnabled = Boolean(root.googleEnabled)
        const cfgDir = String(Directories.shellConfig || "").replace(/^file:\/\//, "")
        const stateDir = String(Directories.plannerStateDir || "").replace(/^file:\/\//, "")
        const cfgFile = String(Directories.shellConfigPath || "").replace(/^file:\/\//, "")
        const cacheFile = String(root.cachePath || "").replace(/^file:\/\//, "")
        chmodProc.command = [
            "/bin/sh", "-c",
            "for d in \"$1\" \"$2\"; do [ -d \"$d\" ] && [ \"$(stat -c %a \"$d\" 2>/dev/null)\" != \"700\" ] && chmod 700 \"$d\" 2>/dev/null || true; done; for f in \"$3\" \"$4\" \"$2/google-calendar-credentials.json\" \"$2/google-calendar-cache.json\" \"$2/google-calendar-tokens.json\" \"$2/google-calendar-sync-map.json\" \"$2/google-local-events-snapshot.json\" \"$2/calendar-sync-cache.json\"; do [ -f \"$f\" ] && [ \"$(stat -c %a \"$f\" 2>/dev/null)\" != \"600\" ] && chmod 600 \"$f\" 2>/dev/null || true; done",
            "alis-cal-chmod",
            cfgDir,
            stateDir,
            cfgFile,
            cacheFile
        ]
        chmodProc.running = true
    }

    Timer {
        id: hardenPermTimer
        interval: 300
        repeat: false
        onTriggered: root.hardenPermissions()
    }

    Process {
        id: chmodProc
        running: false
        onExited: () => {
            if (root._hardenPermPending) {
                root._hardenPermPending = false
                hardenPermTimer.restart()
            }
        }
    }

    function _maybeTriggerInitialGoogleSync(): void {
        if (!root.googleEnabled || !root.googleConnected || root.googleScriptPath.length === 0)
            return
        if (root.googleEvents.length === 0) {
            Qt.callLater(root.googleSyncNow)
            return
        }
        if (root.googleTwoWaySync && typeof Events !== "undefined" && Events && Events.ready && !root._initialLocalSyncDone)
            localPushDebounceTimer.restart()
    }

    onGoogleScriptPathChanged: {
        if (root.googleScriptPath.length > 0)
            Qt.callLater(root.googleRefreshStatus)
    }

    onGoogleConnectedChanged: {
        if (root.googleConnected)
            Qt.callLater(root._maybeTriggerInitialGoogleSync)
    }

    onGoogleEnabledChanged: {
        if (root.googleEnabled) {
            googleCacheFileView.reload()
            root.reconcileDuplicateIcsSources()
            if (root.googleConnected)
                Qt.callLater(root._maybeTriggerInitialGoogleSync)
            else if (root.googleScriptPath.length > 0)
                Qt.callLater(root.googleRefreshStatus)
        }
        root._rebuildCombinedEvents()
    }

    onGoogleTwoWaySyncChanged: {
        if (root.googleEnabled && root.googleConnected && root.googleTwoWaySync)
            Qt.callLater(root.googleSyncNow)
    }

    onGoogleSyncWorkoutsChanged: {
        if (root.googleEnabled && root.googleConnected && root.googleTwoWaySync)
            Qt.callLater(root.googleSyncNow)
    }

    Timer {
        id: localPushDebounceTimer
        interval: 900
        repeat: false
        onTriggered: {
            if (root.googleEnabled && root.googleConnected && root.googleTwoWaySync)
                root.googleSyncNow()
        }
    }

    Connections {
        target: Events
        ignoreUnknownSignals: true
        function onEventAdded(_event): void {
            if (!root._applyingRemoteMutations && root.googleEnabled && root.googleConnected && root.googleTwoWaySync)
                localPushDebounceTimer.restart()
        }
        function onEventUpdated(_event): void {
            if (!root._applyingRemoteMutations && root.googleEnabled && root.googleConnected && root.googleTwoWaySync)
                localPushDebounceTimer.restart()
        }
        function onEventRemoved(_id): void {
            if (!root._applyingRemoteMutations && root.googleEnabled && root.googleConnected && root.googleTwoWaySync)
                localPushDebounceTimer.restart()
        }
        function onReadyChanged(): void {
            if (Events.ready)
                root._maybeTriggerInitialGoogleSync()
        }
    }

    // React to config changes — re-fetch when sources change
    property string _lastSourcesHash: ""
    property bool _sourcesRefreshPending: false
    onSourcesChanged: {
        if (root._destroying)
            return
        const list = Array.isArray(root.sources) ? root.sources : []
        const hash = JSON.stringify(list)
        if (hash !== root._lastSourcesHash) {
            root._lastSourcesHash = hash
            if (root.enabled) {
                if (root.fetching)
                    root._sourcesRefreshPending = true
                else
                    Qt.callLater(() => root.fetchAll())
            }
        }
    }

    onEnabledChanged: {
        if (root._destroying)
            return
        const list = Array.isArray(root.sources) ? root.sources : []
        if (root.enabled && list.length > 0) {
            Qt.callLater(() => root.fetchAll())
            return
        }
        if (!root.enabled) {
            root._sourcesRefreshPending = false
            if (fetchProc.running)
                fetchProc.running = false
            root._icsEvents = []
            root.ready = true
            root._rebuildCombinedEvents()
        }
    }

    // Periodic refresh
    Timer {
        id: fetchTimer
        running: !root._destroying && root.enabled && Config.ready && Array.isArray(root.sources) && root.sources.length > 0
        repeat: true
        interval: root.fetchIntervalMs
        onTriggered: root.fetchAll()
    }

    Timer {
        id: googleSyncTimer
        running: !root._destroying && root.googleEnabled && root.googleConnected && Config.ready && root.googleScriptPath.length > 0
        repeat: true
        interval: root.googleRefreshMinutes * 60 * 1000
        onTriggered: root.googleSyncNow()
    }

    // Sequential source fetcher — fetches one source at a time to avoid
    // spawning many curl processes simultaneously
    property int _fetchIndex: -1
    property var _pendingSources: []
    property var _fetchedEvents: []
    property var _previousEventsBySource: ({})
    property bool _fetchHadError: false

    function _snapshotEventsBySource(): var {
        const map = {}
        const current = (Array.isArray(root._icsEvents) && root._icsEvents.length > 0)
            ? root._icsEvents
            : (Array.isArray(root.events) ? root.events.filter(e => String(e?.provider ?? "") !== "google") : [])
        for (let i = 0; i < current.length; ++i) {
            const ev = current[i]
            const sid = String(ev?.sourceId ?? "")
            if (!sid) continue
            if (!map[sid]) map[sid] = []
            map[sid].push(ev)
        }
        return map
    }

    function _preserveCachedForSource(source, errMsg): void {
        if (!source) return
        let cached = root._previousEventsBySource[source.id]
        if (!Array.isArray(cached) || cached.length === 0) {
            const fallbackPool = (Array.isArray(root._icsEvents) && root._icsEvents.length > 0)
                ? root._icsEvents
                : (Array.isArray(root.events) ? root.events : [])
            cached = fallbackPool.filter(e => String(e?.sourceId ?? "") === source.id)
        }
        const preserved = Array.isArray(cached) ? cached : []
        if (preserved.length > 0)
            root._fetchedEvents = root._fetchedEvents.concat(preserved)
        root._updateSourceStatus(source.id, {
            error: errMsg,
            stale: preserved.length > 0,
            cachedCount: preserved.length,
            lastAttempt: new Date().toISOString()
        })
        root.sourceError(source.id, errMsg)
    }

    function fetchAll(): void {
        if (!root.enabled || root.fetching) return
        const enabledSources = root.sources.filter(s => s.enabled
            && typeof s.url === "string" && s.url.trim() !== "")
        if (enabledSources.length === 0) {
            root._icsEvents = []
            root.ready = true
            root._rebuildCombinedEvents()
            return
        }

        root.fetching = true
        root._previousEventsBySource = root._snapshotEventsBySource()
        root._pendingSources = enabledSources
        root._fetchedEvents = []
        root._fetchHadError = false
        root._fetchIndex = 0
        root.fetchStarted()
        _log("Fetching", enabledSources.length, "calendar sources")
        _fetchNext()
    }

    function _fetchNext(): void {
        if (!root.enabled) {
            root._sourcesRefreshPending = false
            root._pendingSources = []
            root._fetchedEvents = []
            root._fetchIndex = -1
            root.fetching = false
            root.ready = true
            root._icsEvents = []
            root._rebuildCombinedEvents()
            root.fetchFinished(false)
            return
        }

        if (root._fetchIndex >= root._pendingSources.length) {
            if (root._sourcesRefreshPending) {
                root._sourcesRefreshPending = false
                root._pendingSources = []
                root._fetchedEvents = []
                root._fetchIndex = -1
                root.fetching = false
                root.fetchFinished(false)
                Qt.callLater(() => root.fetchAll())
                return
            }

            // All done
            root._icsEvents = root._fetchedEvents
            root.fetching = false
            root.ready = true
            root._rebuildCombinedEvents()
            root.fetchFinished(!root._fetchHadError)
            root.saveCache()
            _log("Fetch complete:", root._icsEvents.length, "events from", root._pendingSources.length, "sources")
            return
        }

        const source = root._pendingSources[root._fetchIndex]
        // ICS subscription URLs can contain bearer tokens; never persist them in logs.
        _log("Fetching source:", source.name, "(URL redacted)")
        _currentFetchSource = source
        const cleanUrl = root.normalizeUrl(source.url)
        if (!/^https?:\/\/[^\s"\\<>\x00-\x1f\x7f]+$/i.test(cleanUrl)) {
            root._fetchHadError = true
            _log("Error fetching", source.name, ": invalid URL")
            root._preserveCachedForSource(source, "Invalid calendar URL")
            root._fetchIndex++
            Qt.callLater(() => root._fetchNext())
            return
        }
        fetchProc._pendingUrl = cleanUrl
        fetchProc.stdinEnabled = true
        fetchProc.command = [
            "/usr/bin/curl", "-sL", "--max-time", "30", "--compressed",
            "--proto", "=http,https", "--proto-redir", "=http,https",
            "-H", "Accept: text/calendar", "-K", "-"
        ]
        fetchProc.running = true
    }

    property var _currentFetchSource: null

    Process {
        id: fetchProc
        running: false
        stdinEnabled: true
        stdout: StdioCollector {
            id: fetchStdoutCollector
        }
        property string _pendingUrl: ""
        property string _rawData: ""
        property bool startObserved: false

        onRunningChanged: {
            if (running) {
                fetchProc._rawData = ""
                fetchProc.startObserved = false
                return
            }
            fetchProc._pendingUrl = ""
            if (fetchProc.startObserved)
                return

            const source = root._currentFetchSource
            const errMsg = "curl failed to start"
            root._fetchHadError = true
            if (source) {
                _log("Error fetching", source.name, ":", errMsg)
                root._preserveCachedForSource(source, errMsg)
            }
            root._fetchIndex++
            Qt.callLater(() => root._fetchNext())
        }

        onStarted: {
            fetchProc.startObserved = true
            const url = fetchProc._pendingUrl
            fetchProc._pendingUrl = ""
            if (url.length > 0)
                fetchProc.write(`url = "${url}"\n`)
            fetchProc.stdinEnabled = false
        }

        onExited: (code, status) => {
            fetchProc._pendingUrl = ""
            const source = root._currentFetchSource
            if (!source) {
                root._fetchHadError = true
                root._fetchIndex++
                Qt.callLater(() => root._fetchNext())
                return
            }

            const rawBody = String(fetchStdoutCollector.text ?? "")
            if (code !== 0 || rawBody.trim() === "") {
                const errMsg = code !== 0 ? `curl exited with code ${code}` : "Empty response"
                root._fetchHadError = true
                _log("Error fetching", source.name, ":", errMsg)
                root._preserveCachedForSource(source, errMsg)
            } else if (!/BEGIN:VCALENDAR/i.test(rawBody)) {
                const errMsg = "Invalid calendar response (missing BEGIN:VCALENDAR)"
                root._fetchHadError = true
                _log("Error fetching", source.name, ":", errMsg)
                root._preserveCachedForSource(source, errMsg)
            } else {
                try {
                    const holiday = root.isHolidaySource(source)
                    const parsed = IcsParser.parseICS(rawBody, source.id, source.name, source.color, {
                        isHoliday: holiday,
                        kind: holiday ? "holiday" : "event"
                    })
                    root._fetchedEvents = root._fetchedEvents.concat(parsed)
                    root._updateSourceStatus(source.id, {
                        error: "",
                        stale: false,
                        lastFetch: new Date().toISOString(),
                        eventCount: parsed.length
                    })
                    _log("Parsed", parsed.length, "events from", source.name)
                } catch (e) {
                    const errMsg = `Parse error: ${e.message}`
                    root._fetchHadError = true
                    _log("Parse error for", source.name, ":", e.message)
                    root._preserveCachedForSource(source, errMsg)
                }
            }

            root._fetchIndex++
            Qt.callLater(() => root._fetchNext())
        }
    }

    function _updateSourceStatus(sourceId: string, updates: var): void {
        const statuses = Object.assign({}, root.sourceStatuses)
        statuses[sourceId] = Object.assign(statuses[sourceId] || {}, updates)
        root.sourceStatuses = statuses
    }

    // Query: get external events for a specific date
    function getEventsForDate(date: var): var {
        const target = new Date(date)
        target.setHours(0, 0, 0, 0)
        const targetTime = target.getTime()

        return root.events.filter(event => {
            if (event.allDay) {
                const start = new Date(event.startDate)
                start.setHours(0, 0, 0, 0)
                const end = event.endDate ? new Date(event.endDate) : new Date(start)
                end.setHours(0, 0, 0, 0)
                const startTime = start.getTime()
                const endTime = end.getTime()
                // RFC 5545 DTEND is exclusive for all-day events. The parser
                // uses startDate as endDate when DTEND is absent, so preserve
                // that single-day fallback instead of making it disappear.
                if (endTime <= startTime)
                    return targetTime === startTime
                return targetTime >= startTime && targetTime < endTime
            }
            const evtDate = new Date(event.startDate)
            evtDate.setHours(0, 0, 0, 0)
            return evtDate.getTime() === targetTime
        })
    }

    function _getEventBucketsForDates(dates: var): var {
        const targetTimes = []
        const buckets = []
        for (let i = 0; i < dates.length; i++) {
            const target = new Date(dates[i])
            target.setHours(0, 0, 0, 0)
            targetTimes.push(target.getTime())
            buckets.push([])
        }

        for (const event of root.events) {
            if (event.allDay) {
                const start = new Date(event.startDate)
                start.setHours(0, 0, 0, 0)
                const end = event.endDate ? new Date(event.endDate) : new Date(start)
                end.setHours(0, 0, 0, 0)
                const startTime = start.getTime()
                const endTime = end.getTime()
                for (let i = 0; i < targetTimes.length; i++) {
                    const targetTime = targetTimes[i]
                    if (endTime <= startTime) {
                        if (targetTime === startTime)
                            buckets[i].push(event)
                    } else if (targetTime >= startTime && targetTime < endTime) {
                        buckets[i].push(event)
                    }
                }
                continue
            }

            const evtDate = new Date(event.startDate)
            evtDate.setHours(0, 0, 0, 0)
            const eventTime = evtDate.getTime()
            for (let i = 0; i < targetTimes.length; i++) {
                if (eventTime === targetTimes[i])
                    buckets[i].push(event)
            }
        }

        return buckets
    }

    // Query: get all events in a date range (for upcoming view)
    function getUpcomingEvents(days: int): var {
        const now = new Date()
        const today = new Date(now)
        today.setHours(0, 0, 0, 0)
        const future = new Date()
        future.setDate(future.getDate() + (days || 7))
        const startTimes = new Map()

        return root.events.filter(event => {
            if (event.allDay) {
                const start = new Date(event.startDate)
                startTimes.set(event, start.getTime())
                start.setHours(0, 0, 0, 0)
                const end = event.endDate ? new Date(event.endDate) : new Date(start)
                end.setHours(0, 0, 0, 0)
                const startTime = start.getTime()
                const endTime = end.getTime()
                if (endTime <= startTime)
                    return start >= today && start <= future
                // All-day DTEND is exclusive, so include any event whose date
                // span overlaps today through the requested upcoming horizon.
                return start <= future && end > today
            }
            const evtDate = new Date(event.startDate)
            startTimes.set(event, evtDate.getTime())
            return evtDate >= now && evtDate <= future
        }).sort((a, b) => startTimes.get(a) - startTimes.get(b))
    }

    // Query: distinct source colors for events on a given date
    function getSourceColorsForDate(date: var): var {
        const dayEvents = getEventsForDate(date)
        const colors = []
        const seen = new Set()
        for (const evt of dayEvents) {
            if (!seen.has(evt.sourceId)) {
                seen.add(evt.sourceId)
                colors.push(evt.sourceColor)
            }
        }
        return colors
    }

    // Source management (called from Settings UI)
    function addSource(name: string, url: string, color: string, isHoliday = false): void {
        const cleanUrl = root.normalizeUrl(url)
        if (!cleanUrl || !/^https?:\/\//i.test(cleanUrl)) return
        const holiday = Boolean(isHoliday) || root.isHolidaySource({ url: cleanUrl })
        const newSource = {
            id: _generateId(),
            name: String(name ?? "").trim() || "External Calendar",
            url: cleanUrl,
            color: color || _nextColor(),
            enabled: true,
            isHoliday: holiday,
            kind: holiday ? "holiday" : "event"
        }
        const updated = [...root.sources, newSource]
        Config.setNestedValue("calendar.externalSync.sources", updated)
        root.scheduleHardenPermissions()
    }

    function hasHolidayPreset(presetId: string): bool {
        const preset = root.holidayPresets.find(p => p.id === presetId)
        if (!preset) return false
        const targetUrl = root.normalizeUrl(preset.url).toLowerCase()
        return root.sources.some(s => s.enabled !== false && root.normalizeUrl(s.url).toLowerCase() === targetUrl)
    }

    function toggleHolidayPreset(presetId: string): void {
        const preset = root.holidayPresets.find(p => p.id === presetId)
        if (!preset) return
        const targetUrl = root.normalizeUrl(preset.url).toLowerCase()
        const existing = root.sources.find(s => root.normalizeUrl(s.url).toLowerCase() === targetUrl)
        if (existing) {
            if (existing.enabled) {
                root.removeSource(existing.id)
            } else {
                if (!root.enabled)
                    Config.setNestedValue("calendar.externalSync.enable", true)
                root.toggleSource(existing.id, true)
            }
            return
        }
        if (!root.enabled)
            Config.setNestedValue("calendar.externalSync.enable", true)
        root.addSource(preset.name, preset.url, preset.color, true)
    }

    function removeSource(sourceId: string): void {
        const updated = root.sources.filter(s => s.id !== sourceId)
        Config.setNestedValue("calendar.externalSync.sources", updated)
        // Clean cached events from this source
        root._icsEvents = root._icsEvents.filter(e => e.sourceId !== sourceId)
        root._rebuildCombinedEvents()
        root.saveCache()
    }

    function updateSource(sourceId: string, updates: var): void {
        const sources = root.sources.map(source => Object.assign({}, source))
        const idx = sources.findIndex(s => s.id === sourceId)
        if (idx !== -1) {
            const cleanUpdates = Object.assign({}, updates)
            if (typeof cleanUpdates.url === "string")
                cleanUpdates.url = root.normalizeUrl(cleanUpdates.url)
            sources[idx] = Object.assign({}, sources[idx], cleanUpdates)
            const holiday = root.isHolidaySource(sources[idx])
            sources[idx].isHoliday = holiday
            sources[idx].kind = holiday ? "holiday" : "event"
            Config.setNestedValue("calendar.externalSync.sources", sources)
        }
    }

    function toggleSource(sourceId: string, enabled: bool): void {
        updateSource(sourceId, { enabled: enabled })
        if (!enabled) {
            root._icsEvents = root._icsEvents.filter(e => e.sourceId !== sourceId)
            root._rebuildCombinedEvents()
        } else {
            Qt.callLater(() => root.fetchAll())
        }
    }

    // Force refresh a single source or all
    function refreshSource(sourceId: string): void {
        if (!root.enabled || root.fetching)
            return

        const source = root.sources.find(s => s.id === sourceId && s.enabled
            && typeof s.url === "string" && s.url.trim() !== "")
        if (!source)
            return

        root.fetching = true
        root._previousEventsBySource = root._snapshotEventsBySource()
        root._pendingSources = [source]
        root._fetchedEvents = root._icsEvents.filter(event => event.sourceId !== sourceId)
        root._fetchHadError = false
        root._fetchIndex = 0
        root.fetchStarted()
        _log("Fetching calendar source:", source.name)
        root._fetchNext()
    }

    function forceRefreshAll(): void {
        Qt.callLater(() => root.fetchAll())
        if (root.googleEnabled && root.googleConnected)
            Qt.callLater(() => root.googleSyncNow())
    }

    function syncAll(): void {
        if (root.enabled && root.sources.length > 0)
            root.fetchAll()
        if (root.googleEnabled && root.googleConnected)
            root.googleSyncNow()
    }

    function refresh(): void {
        root.syncAll()
    }

    // ─── Google Calendar OAuth & Secret iCal Helpers ──────────────────────
    function addGoogleSecretIcal(name: string, secretUrl: string, color = "#4285F4"): bool {
        const cleanUrl = root.normalizeUrl(secretUrl)
        if (!cleanUrl || !/^https?:\/\//i.test(cleanUrl))
            return false
        if (!root.enabled)
            Config.setNestedValue("calendar.externalSync.enable", true)
        root.addSource(String(name || "Google Calendar").trim() || "Google Calendar", cleanUrl, color, false)
        root.scheduleHardenPermissions()
        return true
    }

    function googleSetCalendarSelected(calendarId: string, selected: bool): void {
        const id = String(calendarId || "").trim()
        if (!id) return
        const raw = Array.from(Config.options?.calendar?.google?.selectedCalendarIds ?? []).map(String)
        let base
        if (raw.length === 0) {
            base = (root.googleCalendars || []).filter(c => c && c.primary).map(c => String(c.id))
            if (base.length === 0 && (root.googleCalendars || []).length > 0)
                base = [String(root.googleCalendars[0].id)]
        } else {
            base = raw.filter(x => x && x !== "__none__")
        }
        let next = base.filter(x => x !== id)
        if (selected)
            next.push(id)
        Config.setNestedValue("calendar.google.selectedCalendarIds", next.length > 0 ? next : ["__none__"])
        root.reconcileDuplicateIcsSources()
        if (root.googleEnabled && root.googleConnected)
            Qt.callLater(root.googleSyncNow)
    }

    function googleIsCalendarSelected(calendarId: string): bool {
        const id = String(calendarId || "").trim()
        const existing = Array.from(Config.options?.calendar?.google?.selectedCalendarIds ?? []).map(String)
        if (existing.length === 0) {
            const cal = (root.googleCalendars || []).find(c => c.id === id)
            return Boolean(cal?.primary)
        }
        if (existing.length === 1 && existing[0] === "__none__")
            return false
        return existing.includes(id)
    }

    function googleRefreshStatus(): void {
        if (root.googleScriptPath.length === 0 || googleStatusProc.running)
            return
        googleStatusProc.command = ["/usr/bin/python3", root.googleScriptPath, "status"]
        googleStatusProc.running = true
    }

    readonly property string _gcalSecretExecShim: 'IFS= read -r ALIS_GCAL_CLIENT_SECRET || ALIS_GCAL_CLIENT_SECRET=""; export ALIS_GCAL_CLIENT_SECRET; exec /usr/bin/python3 "$@" </dev/null'

    function googleSaveCredentials(clientId: string, clientSecret: string, clearSecret = false): void {
        if (root.googleScriptPath.length === 0)
            return
        const cid = String(clientId ?? Config.options?.calendar?.google?.clientId ?? "").trim()
        const csec = String(clientSecret ?? "").trim()
        if (!clearSecret && !csec.length)
            return
        if (String(Config.options?.calendar?.google?.clientSecret ?? "").trim().length > 0)
            Config.setNestedValue("calendar.google.clientSecret", "")
        if (googleCredProc.running)
            return
        const cleanSecret = clearSecret ? "" : csec.replace(/[\r\n\0]/g, "")
        googleCredProc._pendingSecret = cleanSecret
        googleCredProc._sendSecretStdin = !clearSecret
        googleCredProc.stdinEnabled = !clearSecret
        googleCredProc.command = clearSecret
            ? ["env", "-u", "ALIS_GCAL_CLIENT_SECRET", "/usr/bin/python3", root.googleScriptPath, "save-credentials", "--client-id", cid, "--clear-secret"]
            : ["/bin/sh", "-c", root._gcalSecretExecShim, "sh", root.googleScriptPath, "save-credentials", "--client-id", cid]
        googleCredProc.running = true
    }

    function googleStartAuth(explicitSecret = ""): void {
        if (root.googleScriptPath.length === 0) {
            root.googleError = Translation.tr("Planner plugin is not installed.")
            return
        }
        if (googleAuthProc.running) return
        const cid = String(Config.options?.calendar?.google?.clientId ?? "").trim()
        const legacySec = String(Config.options?.calendar?.google?.clientSecret ?? "").trim()
        const csec = String(explicitSecret ?? "").trim() || legacySec
        if (!cid.length) {
            root.googleError = Translation.tr("Enter your Google OAuth Desktop Client ID first.")
            return
        }
        if (legacySec.length > 0)
            Config.setNestedValue("calendar.google.clientSecret", "")
        root.googleError = ""
        root.googleAuthPending = true
        const cleanSecret = csec.replace(/[\r\n\0]/g, "")
        googleAuthProc._pendingSecret = cleanSecret
        googleAuthProc._sendSecretStdin = cleanSecret.length > 0
        googleAuthProc.stdinEnabled = cleanSecret.length > 0
        googleAuthProc.command = cleanSecret.length > 0
            ? ["/bin/sh", "-c", root._gcalSecretExecShim, "sh", root.googleScriptPath, "auth-start", "--client-id", cid]
            : ["env", "-u", "ALIS_GCAL_CLIENT_SECRET", "/usr/bin/python3", root.googleScriptPath, "auth-start", "--client-id", cid]
        googleAuthProc.running = true
    }

    function googleDisconnect(): void {
        if (root.googleScriptPath.length === 0 || googleMutProc.running) return
        root.googleError = ""
        googleMutProc._action = "disconnect"
        googleMutProc.command = ["/usr/bin/python3", root.googleScriptPath, "disconnect"]
        googleMutProc.running = true
    }

    function googleSyncNow(): void {
        if (root.googleScriptPath.length === 0 || !root.googleConnected)
            return
        if (googleSyncProc.running || root._snapshotSavePending) {
            root._googleSyncPending = true
            return
        }
        root._googleSyncPending = false
        root.googleError = ""
        root.googleSyncing = true
        if (root.googleEnabled && root.googleTwoWaySync && typeof Events !== "undefined" && Events && Events.ready) {
            root._initialLocalSyncDone = true
            root._snapshotSavePending = true
            snapshotFallbackTimer.restart()
            localSnapshotView.setText(JSON.stringify({ ts: Date.now(), events: Events.list || [] }))
            return
        }
        root._launchGoogleSyncProc(false)
    }

    function _launchGoogleSyncProc(useTwoWay: bool): void {
        if (googleSyncProc.running)
            return
        const sel = Array.from(Config.options?.calendar?.google?.selectedCalendarIds ?? []).map(String)
        if (useTwoWay) {
            const targetCal = root.googleDefaultPushCalendarId()
            googleSyncProc.command = [
                "/usr/bin/python3", root.googleScriptPath, "sync-two-way",
                "--selected-ids", JSON.stringify(sel),
                "--target-calendar-id", targetCal,
                "--local-events-file", String(root.localSyncSnapshotPath || "").replace(/^file:\/\//, ""),
                "--sync-workouts", root.googleSyncWorkouts ? "1" : "0",
                "--two-way", "1"
            ]
        } else {
            googleSyncProc.command = [
                "/usr/bin/python3", root.googleScriptPath, "sync",
                "--selected-ids", JSON.stringify(sel)
            ]
        }
        googleSyncProc.running = true
    }

    function _applyLocalMutations(mutations): void {
        if (!Array.isArray(mutations) || mutations.length === 0)
            return
        if (typeof Events === "undefined" || !Events || !Events.ready)
            return
        root._applyingRemoteMutations = true
        try {
            for (let i = 0; i < mutations.length; ++i) {
                const m = mutations[i]
                if (!m || typeof m !== "object")
                    continue
                const evId = Number(m.localEventId)
                if (!Number.isFinite(evId))
                    continue
                if (m.action === "update_local" && m.fields && typeof m.fields === "object") {
                    const f = m.fields
                    const patch = {
                        title: String(f.title || "").trim() || "(Untitled)",
                        description: String(f.description || ""),
                        location: String(f.location || ""),
                        place: String(f.location || "")
                    }
                    if (typeof f.reminderMinutes === "number" && Number.isFinite(f.reminderMinutes))
                        patch.reminderMinutes = Math.max(0, Math.round(f.reminderMinutes))
                    if (typeof f.color === "string" && /^#[0-9a-fA-F]{6}$/.test(f.color.trim()))
                        patch.color = f.color.trim()
                    if (typeof f.repeatUntil === "string") {
                        const cleanUntil = f.repeatUntil.trim()
                        if (cleanUntil === "" || /^\d{4}-\d{2}-\d{2}$/.test(cleanUntil))
                            patch.repeatUntil = cleanUntil
                    }
                    if (m.isRecurring !== true && Number(m.slotCount || 1) <= 1) {
                        if (f.startDate) {
                            patch.startDate = String(f.startDate)
                            patch.dateTime = String(f.startDate)
                        }
                        if (f.endDate)
                            patch.endDate = String(f.endDate)
                        if (typeof f.allDay === "boolean")
                            patch.allDay = f.allDay
                    }
                    Events.updateEvent(evId, patch)
                } else if (m.action === "delete_local") {
                    if (m.isRecurring === true || Number(m.slotCount || 1) <= 1) {
                        Events.removeEvent(evId)
                    } else if (Number.isInteger(Number(m.slotIndex)) && typeof Events.removeOccurrence === "function") {
                        Events.removeOccurrence(evId, Number(m.slotIndex))
                    }
                }
            }
        } finally {
            localPushDebounceTimer.stop()
            root._applyingRemoteMutations = false
        }
    }

    Timer {
        id: snapshotFallbackTimer
        interval: 350
        repeat: false
        onTriggered: {
            if (root._snapshotSavePending) {
                root._snapshotSavePending = false
                root._launchGoogleSyncProc(false)
            }
        }
    }

    FileView {
        id: localSnapshotView
        path: root.localSyncSnapshotPath
        preload: false
        watchChanges: false
        printErrors: false
        onSaved: {
            snapshotFallbackTimer.stop()
            if (root._snapshotSavePending) {
                root._snapshotSavePending = false
                root.scheduleHardenPermissions()
                root._launchGoogleSyncProc(true)
            }
        }
        onSaveFailed: {
            snapshotFallbackTimer.stop()
            if (root._snapshotSavePending) {
                root._snapshotSavePending = false
                root._launchGoogleSyncProc(false)
            }
        }
    }

    function googleDefaultPushCalendarId(): string {
        const configured = String(Config.options?.calendar?.google?.defaultPushCalendarId ?? "").trim()
        const writable = root.writableGoogleCalendars
        if (writable.length > 0) {
            if (configured.length > 0 && writable.some(c => String(c.id) === configured))
                return configured
            const primary = writable.find(c => c.primary === true)
            return String((primary || writable[0]).id || "primary")
        }
        return configured || "primary"
    }

    function googlePushEvent(calendarId: string, eventPayload: var): bool {
        if (root.googleScriptPath.length === 0 || !root.googleConnected || googleMutProc.running)
            return false
        if (!root.googleEnabled) {
            root.googleError = Translation.tr("Google Calendar sync is disabled in Settings.")
            return false
        }
        if (!root.googleTwoWaySync) {
            root.googleError = Translation.tr("Two-way Google Calendar sync is disabled in Settings.")
            return false
        }
        const targetCal = String(calendarId || root.googleDefaultPushCalendarId() || "primary").trim() || "primary"
        root.googleError = ""
        googleMutProc._action = "push"
        googleMutProc.command = [
            "/usr/bin/python3", root.googleScriptPath, "push-event",
            "--calendar-id", targetCal,
            "--event-json", JSON.stringify(eventPayload || ({}))
        ]
        googleMutProc.running = true
        return true
    }

    function googleDeleteEvent(calendarId: string, googleEventId: string): bool {
        if (root.googleScriptPath.length === 0 || !root.googleConnected || googleMutProc.running)
            return false
        if (!root.googleTwoWaySync) {
            root.googleError = Translation.tr("Two-way Google Calendar sync is disabled in Settings.")
            return false
        }
        const evId = String(googleEventId || "").trim()
        if (!evId) return false
        const targetCal = String(calendarId || "primary").trim() || "primary"
        root.googleError = ""
        googleMutProc._action = "delete"
        googleMutProc.command = [
            "/usr/bin/python3", root.googleScriptPath, "delete-event",
            "--calendar-id", targetCal,
            "--event-id", evId
        ]
        googleMutProc.running = true
        return true
    }

    Timer {
        id: googleStatusFlushTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (googleStatusProc._exited && !googleStatusProc._finalized) {
                googleStatusProc._stdoutDone = true
                googleStatusProc._maybeFinalize()
            }
        }
    }

    Process {
        id: googleStatusProc
        running: false
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        onStarted: {
            _exited = false
            _stdoutDone = false
            _finalized = false
            googleStatusFlushTimer.stop()
        }
        stdout: StdioCollector {
            id: googleStatusOut
            onStreamFinished: {
                googleStatusProc._stdoutDone = true
                googleStatusProc._maybeFinalize()
            }
        }
        onExited: () => {
            _exited = true
            if (_stdoutDone)
                _maybeFinalize()
            else
                googleStatusFlushTimer.restart()
        }
        function _maybeFinalize(): void {
            if (!_exited || _finalized || !_stdoutDone)
                return
            _finalized = true
            googleStatusFlushTimer.stop()
            try {
                const doc = JSON.parse(String(googleStatusOut.text || "").trim())
                if (doc && typeof doc === "object") {
                    root.googleConnected = doc.connected === true
                    root.googleHasClientSecret = doc.hasClientSecret === true
                    root.googleEmail = String(doc.email || "")
                    if (Array.isArray(doc.calendars) && doc.calendars.length > 0)
                        root.googleCalendars = doc.calendars
                    if (doc.syncedLocalCount !== undefined)
                        root.googleSyncedLocalCount = Number(doc.syncedLocalCount || 0)
                    if (doc.lastSync)
                        root.googleLastSync = String(doc.lastSync)
                    root.reconcileDuplicateIcsSources()
                    root.googleStatusChanged()
                    root._maybeTriggerInitialGoogleSync()
                }
            } catch (_e) {}
        }
    }

    Process {
        id: googleCredProc
        running: false
        stdinEnabled: false
        property string _pendingSecret: ""
        property bool _sendSecretStdin: false
        onStarted: {
            if (_sendSecretStdin) {
                const secret = _pendingSecret
                _pendingSecret = ""
                _sendSecretStdin = false
                write(`${secret}\n`)
                stdinEnabled = false
            }
        }
        onRunningChanged: {
            if (!running) {
                _pendingSecret = ""
                _sendSecretStdin = false
            }
        }
        stdout: StdioCollector {
            id: googleCredOut
            onStreamFinished: {
                try {
                    const doc = JSON.parse(String(googleCredOut.text || "").trim())
                    if (doc && typeof doc === "object" && doc.hasClientSecret !== undefined)
                        root.googleHasClientSecret = doc.hasClientSecret === true
                } catch (_e) {}
            }
        }
        onExited: () => {
            _pendingSecret = ""
            _sendSecretStdin = false
            root.scheduleHardenPermissions()
            Qt.callLater(() => root.googleStatusChanged())
        }
    }

    Timer {
        id: googleAuthFlushTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (googleAuthProc._exited && !googleAuthProc._finalized) {
                googleAuthProc._stdoutDone = true
                googleAuthProc._maybeFinalize()
            }
        }
    }

    Process {
        id: googleAuthProc
        running: false
        stdinEnabled: false
        property string _pendingSecret: ""
        property bool _sendSecretStdin: false
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        onStarted: {
            _exited = false
            _stdoutDone = false
            _finalized = false
            googleAuthFlushTimer.stop()
            if (_sendSecretStdin) {
                const secret = _pendingSecret
                _pendingSecret = ""
                _sendSecretStdin = false
                write(`${secret}\n`)
                stdinEnabled = false
            }
        }
        onRunningChanged: {
            if (!running) {
                _pendingSecret = ""
                _sendSecretStdin = false
            }
        }
        stdout: StdioCollector {
            id: googleAuthOut
            onStreamFinished: {
                googleAuthProc._stdoutDone = true
                googleAuthProc._maybeFinalize()
            }
        }
        onExited: () => {
            _exited = true
            if (_stdoutDone)
                _maybeFinalize()
            else
                googleAuthFlushTimer.restart()
        }
        function _maybeFinalize(): void {
            if (!_exited || _finalized || !_stdoutDone)
                return
            _finalized = true
            googleAuthFlushTimer.stop()
            _pendingSecret = ""
            _sendSecretStdin = false
            root.googleAuthPending = false
            try {
                const doc = JSON.parse(String(googleAuthOut.text || "").trim())
                if (doc && doc.ok === true) {
                    root.googleConnected = true
                    root.googleEmail = String(doc.email || "")
                    if (Array.isArray(doc.calendars))
                        root.googleCalendars = doc.calendars
                    root.googleError = ""
                    if (!root.googleEnabled)
                        Config.setNestedValue("calendar.google.enable", true)
                    root.reconcileDuplicateIcsSources()
                    root.googleStatusChanged()
                    Qt.callLater(root.googleSyncNow)
                } else {
                    root.googleError = String(doc?.error || Translation.tr("Google Calendar sign-in failed."))
                }
            } catch (_e) {
                root.googleError = Translation.tr("Google Calendar sign-in failed.")
            }
        }
    }

    Timer {
        id: googleSyncFlushTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (googleSyncProc._exited && !googleSyncProc._finalized) {
                googleSyncProc._stdoutDone = true
                googleSyncProc._maybeFinalize()
            }
        }
    }

    Process {
        id: googleSyncProc
        running: false
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        onStarted: {
            _exited = false
            _stdoutDone = false
            _finalized = false
            googleSyncFlushTimer.stop()
        }
        stdout: StdioCollector {
            id: googleSyncOut
            onStreamFinished: {
                googleSyncProc._stdoutDone = true
                googleSyncProc._maybeFinalize()
            }
        }
        onExited: () => {
            _exited = true
            if (_stdoutDone)
                _maybeFinalize()
            else
                googleSyncFlushTimer.restart()
        }
        function _maybeFinalize(): void {
            if (!_exited || _finalized || !_stdoutDone)
                return
            _finalized = true
            googleSyncFlushTimer.stop()
            root.googleSyncing = false
            try {
                const doc = JSON.parse(String(googleSyncOut.text || "").trim())
                if (doc && typeof doc === "object") {
                    if (doc.connected === false)
                        root.googleConnected = false
                    if (doc.email)
                        root.googleEmail = String(doc.email)
                    if (Array.isArray(doc.calendars))
                        root.googleCalendars = doc.calendars
                    if (Array.isArray(doc.events)) {
                        root.googleEvents = doc.events
                        root._rebuildCombinedEvents()
                    }
                    if (doc.syncedLocalCount !== undefined)
                        root.googleSyncedLocalCount = Number(doc.syncedLocalCount || 0)
                    if (Array.isArray(doc.localMutations) && doc.localMutations.length > 0)
                        root._applyLocalMutations(doc.localMutations)
                    if (doc.syncedAt)
                        root.googleLastSync = String(doc.syncedAt)
                    root.googleError = String(doc.error || "")
                    root.reconcileDuplicateIcsSources()
                    root.scheduleHardenPermissions()
                    root.googleStatusChanged()
                }
            } catch (_e) {
                root.googleError = Translation.tr("Could not parse Google Calendar sync result.")
            }
            if (root._googleSyncPending) {
                root._googleSyncPending = false
                if (root.googleConnected)
                    Qt.callLater(root.googleSyncNow)
            }
        }
    }

    Timer {
        id: googleMutFlushTimer
        interval: 150
        repeat: false
        onTriggered: {
            if (googleMutProc._exited && !googleMutProc._finalized) {
                googleMutProc._stdoutDone = true
                googleMutProc._maybeFinalize()
            }
        }
    }

    Process {
        id: googleMutProc
        property string _action: ""
        running: false
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        onStarted: {
            _exited = false
            _stdoutDone = false
            _finalized = false
            googleMutFlushTimer.stop()
        }
        stdout: StdioCollector {
            id: googleMutOut
            onStreamFinished: {
                googleMutProc._stdoutDone = true
                googleMutProc._maybeFinalize()
            }
        }
        onExited: () => {
            _exited = true
            if (_stdoutDone)
                _maybeFinalize()
            else
                googleMutFlushTimer.restart()
        }
        function _maybeFinalize(): void {
            if (!_exited || _finalized || !_stdoutDone)
                return
            _finalized = true
            googleMutFlushTimer.stop()
            const act = googleMutProc._action
            googleMutProc._action = ""
            let doc = null
            try {
                doc = JSON.parse(String(googleMutOut.text || "").trim())
            } catch (_e) {}
            const ok = Boolean(doc && doc.ok === true)
            if (act === "disconnect" && ok) {
                root.googleConnected = false
                root.googleEmail = ""
                root.googleCalendars = []
                root.googleEvents = []
                root.googleLastSync = ""
                root.googleError = ""
                Config.setNestedValue("calendar.google.enable", false)
                root._rebuildCombinedEvents()
                root.googleStatusChanged()
            } else if ((act === "push" || act === "delete") && ok) {
                const pushedCalId = String(doc?.googleCalendarId || "").trim()
                const hasKnownCals = Array.isArray(root.googleCalendars) && root.googleCalendars.length > 0
                if (act === "push" && doc?.created === true && hasKnownCals && pushedCalId.length > 0
                        && !root.googleIsCalendarSelected(pushedCalId)) {
                    // Auto-enable the target secondary calendar so newly created events appear after sync
                    root.googleSetCalendarSelected(pushedCalId, true)
                } else {
                    Qt.callLater(root.googleSyncNow)
                }
            } else if (!ok) {
                root.googleError = String(doc?.error || Translation.tr("Google Calendar action failed."))
            }
            root.googleMutationFinished(ok, act, doc || ({}))
        }
    }

    FileView {
        id: googleCacheFileView
        path: root.googleCachePath
        watchChanges: false
        printErrors: false
        onLoaded: {
            const raw = String(googleCacheFileView.text() || "").trim()
            if (!raw.length) return
            try {
                const doc = JSON.parse(raw)
                if (doc && typeof doc === "object") {
                    if (doc.email) root.googleEmail = String(doc.email)
                    if (Array.isArray(doc.calendars)) root.googleCalendars = doc.calendars
                    if (Array.isArray(doc.events)) root.googleEvents = doc.events
                    if (doc.syncedLocalCount !== undefined)
                        root.googleSyncedLocalCount = Number(doc.syncedLocalCount || 0)
                    if (doc.syncedAt) root.googleLastSync = String(doc.syncedAt)
                    root._rebuildCombinedEvents()
                }
            } catch (_e) {}
        }
        onLoadFailed: {}
    }

    // Cache persistence (ICS feeds)
    function saveCache(): void {
        const data = {
            events: root._icsEvents,
            sourceStatuses: root.sourceStatuses,
            savedAt: new Date().toISOString()
        }
        cacheFileView.setText(JSON.stringify(data))
        root.scheduleHardenPermissions()
    }

    function loadCache(): void {
        cacheFileView.reload()
    }

    FileView {
        id: cacheFileView
        path: root.cachePath
        watchChanges: false
        printErrors: false
        onSaved: root.scheduleHardenPermissions()
        onLoaded: {
            const content = cacheFileView.text()
            if (!content || content.trim() === "") {
                root.ready = true
                if (root._initialFetchPending) {
                    root._initialFetchPending = false
                    if (root.enabled && root.sources.length > 0)
                        Qt.callLater(() => root.fetchAll())
                }
                return
            }
            try {
                const data = JSON.parse(content)
                const holidayIds = {}
                const disabledIds = {}
                for (let sIdx = 0; sIdx < root.sources.length; ++sIdx) {
                    const src = root.sources[sIdx]
                    if (root.isHolidaySource(src))
                        holidayIds[src.id] = true
                    if (src && src.enabled === false && src.id)
                        disabledIds[src.id] = true
                }
                root._icsEvents = Array.isArray(data?.events)
                    ? data.events
                        .filter(event => event && typeof event === "object" && !Array.isArray(event)
                            && !disabledIds[event.sourceId])
                        .map(event => {
                            const hol = event.isHoliday === true || event.kind === "holiday" || Boolean(holidayIds[event.sourceId])
                            return Object.assign({}, event, {
                                isHoliday: hol,
                                kind: hol ? "holiday" : (event.kind || "event")
                            })
                        })
                    : []
                root.sourceStatuses = data?.sourceStatuses && typeof data.sourceStatuses === "object"
                    && !Array.isArray(data.sourceStatuses) ? data.sourceStatuses : {}
                root.ready = true
                root._rebuildCombinedEvents()
                _log("Loaded cache:", root._icsEvents.length, "events")
            } catch (e) {
                _log("Cache parse error:", e.message)
                root._icsEvents = []
                root.sourceStatuses = {}
                root.ready = true
                root._rebuildCombinedEvents()
            }
            if (root._initialFetchPending) {
                root._initialFetchPending = false
                if (root.enabled && root.sources.length > 0)
                    Qt.callLater(() => root.fetchAll())
            }
        }
        onLoadFailed: (error) => {
            if (error === FileViewError.FileNotFound) {
                _log("No cache file, starting fresh")
            }
            root.ready = true
            if (root._initialFetchPending) {
                root._initialFetchPending = false
                if (root.enabled && root.sources.length > 0)
                    Qt.callLater(() => root.fetchAll())
            }
        }
    }

    // Preset colors for calendar sources
    readonly property var presetColors: [
        "#4285F4", // Google Blue
        "#EA4335", // Google Red
        "#34A853", // Google Green
        "#FBBC05", // Google Yellow
        "#FF6D01", // Orange
        "#46BDC6", // Teal
        "#7986CB", // Indigo
        "#E67C73", // Flamingo
        "#F6BF26", // Banana
        "#33B679", // Sage
        "#8E24AA", // Grape
        "#D81B60", // Lavender
    ]

    property int _colorIndex: 0

    function _nextColor(): string {
        const color = root.presetColors[root._colorIndex % root.presetColors.length]
        root._colorIndex++
        return color
    }

    function _generateId(): string {
        return "cal_" + Date.now().toString(36) + "_" + Math.random().toString(36).substring(2, 6)
    }

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1")
            console.log("[CalendarSync]", ...args)
    }
}
