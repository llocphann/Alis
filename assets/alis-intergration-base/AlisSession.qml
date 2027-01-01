import QtQuick
import Quickshell
import qs

// Integration workers are disposable objects, never engine-owned singletons.
Item {
    id: root
    required property var host
    property string batteryHelperPath: "/usr/libexec/alis-battery-charge-limit"
    property string fanHelperPath: "/usr/libexec/alis-thinkfan"
    readonly property string _pluginsBaseUrl: {
        const raw = String(root.host?.pluginsRoot ?? "").trim()
        if (raw.length > 0) {
            const clean = raw.replace(/\/+$/, "")
            return (clean.startsWith("file://") || clean.startsWith("qs:")) ? clean : ("file://" + clean)
        }
        return String(Qt.resolvedUrl("plugins")).replace(/\/+$/, "")
    }
    function pluginUrl(pluginId: string, relPath: string): string {
        const perPlugin = root.host?.pluginRoots?.[pluginId]
        if (typeof perPlugin === "string" && perPlugin.trim().length > 0) {
            const clean = perPlugin.trim().replace(/\/+$/, "")
            const base = (clean.startsWith("file://") || clean.startsWith("qs:")) ? clean : ("file://" + clean)
            return `${base}/${relPath}`
        }
        return `${root._pluginsBaseUrl}/${pluginId}/${relPath}`
    }
    readonly property var tlp: charge.item
    readonly property var tlpSettings: settings.item
    readonly property var tlpCapabilities: capabilities.item
    readonly property var thinkfan: fan.item
    readonly property var nexusTheme: theme.item
    readonly property var zettelkasten: notes.item
    readonly property var nexus: nexusLoader.item
    readonly property var alisFiles: alisFilesLoader.item
    readonly property var spacedRepetition: spacedRepetitionLoader.item
    readonly property var exercisesTracker: exercisesTrackerLoader.item
    readonly property var localMusic: localMusicLoader.item
    readonly property var planner: plannerLoader.item
    readonly property var tailscale: tailscaleLoader.item
    readonly property bool nexusLoading: nexusLoader.active && nexusLoader.status === Loader.Loading
    readonly property bool alisFilesLoading: alisFilesLoader.active && alisFilesLoader.status === Loader.Loading
    readonly property bool exercisesTrackerLoading: exercisesTrackerLoader.active && exercisesTrackerLoader.status === Loader.Loading
    readonly property bool spacedRepetitionLoading: spacedRepetitionLoader.active && spacedRepetitionLoader.status === Loader.Loading
    readonly property bool localMusicLoading: localMusicLoader.active && localMusicLoader.status === Loader.Loading
    readonly property bool plannerLoading: plannerLoader.active && plannerLoader.status === Loader.Loading
    readonly property bool _plannerShowingEt: Boolean(plannerLoader.item?.isOpen)
    readonly property bool _nxWanted: (root.host?.nexusEnabled ?? false)
        && ((root.host?.nexusDemanded ?? false)
            || Quickshell.env("ALIS_NEXUS_HEADLESS_SERVICE_ONLY") === "1")
    readonly property bool _afWanted: (root.host?.alisFilesEnabled ?? false)
        && (root.host?.alisFilesDemanded ?? false)
    readonly property bool _srWanted: (root.host?.spacedRepetitionEnabled ?? false)
        && (root.host?.spacedRepetitionDemanded ?? false)
    readonly property bool _etWanted: (root.host?.exercisesTrackerEnabled ?? false)
        && ((root.host?.exercisesTrackerDemanded ?? false) || root._plannerShowingEt)
    readonly property bool _lmWanted: (root.host?.localMusicEnabled ?? false)
        && ((root.host?.localMusicDemanded ?? false)
            || (root.host?.localMusicMprisDemanded ?? false))
    readonly property bool _plWanted: (root.host?.plannerEnabled ?? false)
        && (root.host?.plannerDemanded ?? false)
    readonly property bool _lmMprisOnly: Boolean(root.host?.localMusicMprisOnly)
    property bool _nxLatched: false
    property bool _afLatched: false
    property bool _srLatched: false
    property bool _etLatched: false
    property bool _lmLatched: false
    property bool _plLatched: false
    on_NxWantedChanged: if (_nxWanted) _nxLatched = true
    on_AfWantedChanged: if (_afWanted) _afLatched = true
    on_SrWantedChanged: if (_srWanted) _srLatched = true
    on_EtWantedChanged: if (_etWanted) _etLatched = true
    on_LmWantedChanged: if (_lmWanted) _lmLatched = true
    on_PlWantedChanged: if (_plWanted) _plLatched = true
    Component.onCompleted: {
        if (_nxWanted) _nxLatched = true
        if (_afWanted) _afLatched = true
        if (_srWanted) _srLatched = true
        if (_etWanted) _etLatched = true
        if (_lmWanted) _lmLatched = true
        if (_plWanted) _plLatched = true
    }
    Connections {
        target: root.host
        ignoreUnknownSignals: true
        function onNexusEnabledChanged(): void {
            if (!(root.host?.nexusEnabled ?? false))
                root._nxLatched = false
        }
        function onAlisFilesEnabledChanged(): void {
            if (!(root.host?.alisFilesEnabled ?? false))
                root._afLatched = false
        }
        function onSpacedRepetitionEnabledChanged(): void {
            if (!(root.host?.spacedRepetitionEnabled ?? false))
                root._srLatched = false
        }
        function onExercisesTrackerEnabledChanged(): void {
            if (!(root.host?.exercisesTrackerEnabled ?? false))
                root._etLatched = false
        }
        function onLocalMusicEnabledChanged(): void {
            if (!(root.host?.localMusicEnabled ?? false))
                root._lmLatched = false
        }
        function onPlannerEnabledChanged(): void {
            if (!(root.host?.plannerEnabled ?? false))
                root._plLatched = false
        }
        function onWorkerReleaseRequested(pluginId: string): void {
            if (pluginId === "nexus" && !Boolean(nexusLoader.item?.isOpen) && !Boolean(nexusLoader.item?.runningInBackground))
                root._nxLatched = false
            else if (pluginId === "alis_files" && !Boolean(alisFilesLoader.item?.isOpen) && !Boolean(alisFilesLoader.item?.portalActive))
                root._afLatched = false
            else if (pluginId === "spaced_repetition")
                root._srLatched = false
            else if (pluginId === "exercises_tracker" && !root._plannerShowingEt)
                root._etLatched = false
            else if (pluginId === "local_music")
                root._lmLatched = false
            else if (pluginId === "planner")
                root._plLatched = false
        }
    }
    readonly property bool _allowAsync: Quickshell.env("QT_QUICK_BACKEND") !== "software"
    Loader {
        id: capabilities
        active: root.host?.tlpEnabled ?? false
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("tlp", "services/TlpRuntimeCapabilities.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: charge; active: root.host?.tlpEnabled ?? false
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                setSource(root.pluginUrl("tlp", "services/TlpService.qml"), {helperPath: root.batteryHelperPath})
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: settings; active: root.host?.tlpEnabled ?? false
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                setSource(root.pluginUrl("tlp", "services/TlpSettingsService.qml"), {helperPath: root.batteryHelperPath})
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: fan; active: root.host?.thinkfanEnabled ?? false
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                setSource(root.pluginUrl("thinkfan", "services/ThinkFanService.qml"), {helperPath: root.fanHelperPath})
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: theme
        active: (root.host?.nexusEnabled ?? false)
            && ((root.host?.nexusAutoThemeEnabled ?? false) || (root.host?.nexusThemeDemanded ?? false))
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("nexus", "services/NexusTheme.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: notes
        active: (root.host?.nexusEnabled ?? false) && (root.host?.zettelkastenDemanded ?? false)
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("nexus", "services/Zettelkasten.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    property var _pendingCheckInSync: null
    function queueCheckInSync(req): void {
        if (!req || typeof req !== "object")
            return
        if (nexusLoader.item && typeof nexusLoader.item.syncCompanionCheckIn === "function") {
            nexusLoader.item.syncCompanionCheckIn(req.date, req.mood, req.energy, req.weight)
            return
        }
        const prev = root._pendingCheckInSync
        if (prev && prev.date === req.date) {
            root._pendingCheckInSync = {
                date: req.date,
                mood: req.mood !== undefined ? req.mood : prev.mood,
                energy: req.energy !== undefined ? req.energy : prev.energy,
                weight: req.weight !== undefined ? req.weight : prev.weight
            }
        } else {
            root._pendingCheckInSync = {
                date: req.date,
                mood: req.mood,
                energy: req.energy,
                weight: req.weight
            }
        }
        if (root.host && typeof root.host.demandNexus === "function")
            root.host.demandNexus()
    }
    Loader {
        id: nexusCheckInBridgeLoader
        active: (root.host?.nexusEnabled ?? false) && nexusLoader.item === null
        asynchronous: false
        function syncSource(): void {
            if (active && String(source).length === 0)
                setSource(root.pluginUrl("nexus", "services/NexusCheckInBridge.qml"), { session: root })
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: nexusLoader
        active: (root.host?.nexusEnabled ?? false) && root._nxLatched
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("nexus", "services/NexusService.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        onLoaded: {
            const req = root._pendingCheckInSync
            if (req && item && typeof item.syncCompanionCheckIn === "function") {
                root._pendingCheckInSync = null
                Qt.callLater(() => {
                    if (nexusLoader.item && typeof nexusLoader.item.syncCompanionCheckIn === "function")
                        nexusLoader.item.syncCompanionCheckIn(req.date, req.mood, req.energy, req.weight)
                })
            }
        }
        Component.onCompleted: syncSource()
    }
    Loader {
        id: alisFilesLoader
        active: (root.host?.alisFilesEnabled ?? false) && root._afLatched
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("alis_files", "services/AlisFilesService.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: spacedRepetitionLoader
        active: (root.host?.spacedRepetitionEnabled ?? false) && root._srLatched
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("spaced_repetition", "services/SpacedRepetition.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: exercisesTrackerLoader
        active: (root.host?.exercisesTrackerEnabled ?? false) && root._etLatched
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("exercises_tracker", "services/ExercisesTracker.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: localMusicLoader
        active: (root.host?.localMusicEnabled ?? false) && root._lmLatched
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                setSource(root.pluginUrl("local_music", "services/LocalMusic.qml"), {
                    mprisOnlyDemand: root._lmMprisOnly
                })
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Binding {
        target: localMusicLoader.item
        when: localMusicLoader.item !== null
        property: "mprisOnlyDemand"
        value: root._lmMprisOnly
    }
    Loader {
        id: plannerLoader
        active: (root.host?.plannerEnabled ?? false) && root._plLatched
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("planner", "services/PlannerService.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
    Loader {
        id: tailscaleLoader
        active: root.host?.tailscaleEnabled ?? false
        asynchronous: root._allowAsync
        function syncSource(): void {
            if (active && String(source).length === 0)
                source = root.pluginUrl("tailscale", "services/TailscaleService.qml")
            else if (!active) source = ""
        }
        onActiveChanged: syncSource()
        Component.onCompleted: syncSource()
    }
}
