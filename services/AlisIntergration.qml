pragma Singleton
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common

Singleton {
    id: root
    property bool available: false
    property bool initialProbeDone: false
    property bool loadFailed: false
    property string diagnostic: "not-installed"
    property string packageRoot: ""
    property string packageLayout: ""
    property string pluginsRoot: ""
    property var pluginRoots: ({})
    property string version: ""
    property string sourceSha: ""
    property bool canRollback: false
    property bool managerBusy: false
    // Force Settings below external or shell Polkit while auth is pending.
    property bool authorizationPending: false
    property bool _restoreEmbeddedSettings: false
    property string managerAction: ""
    property string managerError: ""
    property string managerMessage: ""
    property string latestSha: ""
    property bool updateAvailable: false
    property var installedPlugins: []
    property var installedPluginIds: []
    property var pluginCatalog: []
    property var pluginDependenciesMap: ({})
    property var runtimeTools: ({})
    property var settingsEntries: ({})
    property var viewEntries: ({})
    property var backendEntries: ({})
    property var scriptEntries: ({})
    property bool pluginMetadataAvailable: false
    property bool systemProvisionerAvailable: false
    property bool systemHelpersInstalled: false
    property bool gatewayPackageInstalled: false
    property string systemHelpersDiagnostic: "unchecked"
    property var systemHelpersByPlugin: ({})
    property string managerPluginId: ""
    readonly property bool hardwareHelpersSatisfied: {
        const hwIds = ["tlp", "thinkfan"]
        const installedHw = hwIds.filter(id => root.isPluginInstalled(id))
        if (installedHw.length === 0)
            return root.systemHelpersInstalled
        return installedHw.every(id => root.pluginHelpersReady(id))
    }
    readonly property var options: Config.options?.integrations?.alisIntergration
    readonly property bool tlpEnabled: isPluginInstalled("tlp") && Config.ready && options?.tlp === true
    readonly property bool thinkfanEnabled: isPluginInstalled("thinkfan") && Config.ready && options?.thinkfan === true
    readonly property bool nexusEnabled: isPluginInstalled("nexus") && Config.ready && options?.nexus === true
    readonly property bool nexusAutoThemeEnabled: nexusEnabled && Boolean(Config.options?.integrations?.nexus?.autoTheme ?? false)
    property bool nexusThemeDemanded: false
    property bool zettelkastenDemanded: false
    readonly property bool spacedRepetitionEnabled: isPluginInstalled("spaced_repetition") && Config.ready && options?.spaced_repetition === true
    readonly property bool alisFilesEnabled: isPluginInstalled("alis_files") && Config.ready && options?.alis_files === true
    readonly property bool localMusicEnabled: isPluginInstalled("local_music") && Config.ready && options?.local_music === true
    readonly property bool plannerEnabled: isPluginInstalled("planner") && Config.ready && options?.planner === true
    readonly property bool tailscaleEnabled: isPluginInstalled("tailscale") && Config.ready && options?.tailscale === true
    property bool _pendingLegacyPrefsSync: false
    property bool _explicitExercisesTrackerEnabled: false
    readonly property string exercisesTrackerPrefsPath: `${Directories.stateUserPath}/exercises-tracker/prefs.json`
    readonly property bool exercisesTrackerAvailable: available && !loadFailed && packageRoot.length > 0
    readonly property bool _exercisesTrackerExplicit: Config.ready && Config.hasPersistedKey("integrations.alisIntergration.exercises_tracker")
    readonly property bool exercisesTrackerEnabled: isPluginInstalled("exercises_tracker") && Config.ready && (
        options?.exercises_tracker === true
        || (!_exercisesTrackerExplicit && (options?.nexus === true || options?.spaced_repetition === true))
    )
    property bool nexusDemanded: false
    property bool alisFilesDemanded: false
    property bool spacedRepetitionDemanded: false
    property bool exercisesTrackerDemanded: false
    property bool localMusicDemanded: false
    property bool localMusicMprisDemanded: false
    property bool localMusicExplicitlyReleased: false
    property bool plannerDemanded: false
    readonly property bool localMusicMprisOnly: localMusicMprisDemanded && !localMusicDemanded
    property bool _pendingExercisesTrackerOpen: false
    property var _pendingNexusCreateNote: null
    signal workerReleaseRequested(string pluginId)
    onNexusEnabledChanged: if (!nexusEnabled) {
        nexusDemanded = false
        nexusThemeDemanded = false
        zettelkastenDemanded = false
        _pendingNexusIpcAction = ""
        _pendingNexusOpenPath = ""
        _pendingNexusOpenPaths = []
        _pendingNexusCreateNote = null
    }
    onAlisFilesEnabledChanged: if (!alisFilesEnabled) {
        alisFilesDemanded = false
        _pendingAlisFilesIpcAction = ""
        _pendingAlisFilesOpenPath = ""
    }
    onSpacedRepetitionEnabledChanged: if (!spacedRepetitionEnabled) spacedRepetitionDemanded = false
    onExercisesTrackerEnabledChanged: if (!exercisesTrackerEnabled) {
        exercisesTrackerDemanded = false
        _pendingExercisesTrackerOpen = false
    }
    onLocalMusicEnabledChanged: if (!localMusicEnabled) {
        localMusicDemanded = false
        localMusicMprisDemanded = false
    }
    onPlannerEnabledChanged: if (!plannerEnabled) {
        plannerDemanded = false
        _pendingPlannerIpcAction = ""
        _pendingPlannerDate = ""
    }
    function demandNexusTheme(): void {
        if (!root.nexusThemeDemanded)
            root.nexusThemeDemanded = true
    }
    function demandZettelkasten(): void {
        if (!root.zettelkastenDemanded)
            root.zettelkastenDemanded = true
    }
    function demandSpacedRepetition(): void {
        if (!root.spacedRepetitionDemanded)
            root.spacedRepetitionDemanded = true
        if (root.spacedRepetition && typeof root.spacedRepetition.ensureLoaded === "function")
            root.spacedRepetition.ensureLoaded()
    }
    function releaseSpacedRepetition(): void {
        root.spacedRepetitionDemanded = false
        root.workerReleaseRequested("spaced_repetition")
        if (typeof MemoryPressureService !== "undefined" && MemoryPressureService && typeof MemoryPressureService.requestAppReclaimGc === "function")
            MemoryPressureService.requestAppReclaimGc()
    }
    function demandExercisesTracker(): void {
        if (!root.exercisesTrackerDemanded)
            root.exercisesTrackerDemanded = true
    }
    function releaseExercisesTracker(): void {
        root.exercisesTrackerDemanded = false
        root._pendingExercisesTrackerOpen = false
        root.workerReleaseRequested("exercises_tracker")
        if (typeof MemoryPressureService !== "undefined" && MemoryPressureService && typeof MemoryPressureService.requestAppReclaimGc === "function")
            MemoryPressureService.requestAppReclaimGc()
    }
    onExercisesTrackerChanged: {
        if (root.exercisesTracker && root._pendingExercisesTrackerOpen) {
            try {
                root.exercisesTracker.openDashboardTracker("")
            } finally {
                root._pendingExercisesTrackerOpen = false
            }
        }
        if (root.exercisesTracker && root._pendingExercisesTrackerIpcAction.length > 0) {
            const action = root._pendingExercisesTrackerIpcAction
            pendingExercisesTrackerIpcTimer.stop()
            try {
                root._runExercisesTrackerAction(action)
            } finally {
                root._pendingExercisesTrackerIpcAction = ""
            }
        }
    }
    function demandLocalMusic(): void {
        root.localMusicExplicitlyReleased = false
        if (!root.localMusicDemanded)
            root.localMusicDemanded = true
        if (root.localMusic && typeof root.localMusic.ensureLibraryLoaded === "function")
            root.localMusic.ensureLibraryLoaded()
    }
    function releaseLocalMusic(): void {
        root.localMusicExplicitlyReleased = true
        root.localMusicDemanded = false
        root.localMusicMprisDemanded = false
        root.workerReleaseRequested("local_music")
        if (typeof MemoryPressureService !== "undefined" && MemoryPressureService && typeof MemoryPressureService.requestAppReclaimGc === "function")
            MemoryPressureService.requestAppReclaimGc()
    }
    function demandPlanner(): void {
        if (!root.plannerDemanded)
            root.plannerDemanded = true
    }
    function releasePlanner(): void {
        root.plannerDemanded = false
        root._pendingPlannerIpcAction = ""
        root._pendingPlannerDate = ""
        root.workerReleaseRequested("planner")
        if (typeof MemoryPressureService !== "undefined" && MemoryPressureService && typeof MemoryPressureService.requestAppReclaimGc === "function")
            MemoryPressureService.requestAppReclaimGc()
    }
    function demandNexus(): bool {
        if (root.nexus)
            return true
        if (!root.nexusEnabled || root.loadFailed || worker.status === Loader.Error)
            return false
        if (!root.nexusDemanded)
            root.nexusDemanded = true
        if (!root.available && !probe.running && !root.initialProbeDone)
            root.refresh()
        else if (worker.active)
            root.syncWorkerSource()
        return true
    }
    function openNexusNote(targetPath: string): bool {
        const cleaned = String(targetPath ?? "").trim()
        if (cleaned.length === 0)
            return false
        if (root.nexus) {
            if (typeof root.nexus.openNote === "function")
                return Boolean(root.nexus.openNote(cleaned))
            if (typeof root.nexus.openFile === "function") {
                root.nexus.open()
                root.nexus.openFile(cleaned, true)
                return true
            }
            root.nexus.open()
            return true
        }
        if (!root.nexusEnabled || root.loadFailed)
            return false
        root._enqueuePendingNexusOpenPath(cleaned)
        root._dispatchNexusIpc("openPath")
        return true
    }
    function createNexusNote(folder: string, title: string, content = "", sourceTag = ""): bool {
        const cleanFolder = String(folder ?? "").trim() || "00_Capture"
        const cleanTitle = String(title ?? "").trim()
        const cleanContent = String(content ?? "")
        if (cleanTitle.length === 0 && cleanContent.trim().length === 0)
            return false
        if (root.nexus) {
            if (cleanContent.length > 0 && typeof root.nexus.createNoteWithContent === "function") {
                const rel = sourceTag
                    ? root.nexus.createNoteWithContent(cleanFolder, cleanTitle, cleanContent, sourceTag)
                    : root.nexus.createNoteWithContent(cleanFolder, cleanTitle, cleanContent)
                if (rel && String(rel).length > 0) {
                    if (typeof root.nexus.open === "function")
                        root.nexus.open()
                    return true
                }
            }
            if (typeof root.nexus.createNoteInFolder === "function") {
                if (typeof root.nexus.open === "function")
                    root.nexus.open()
                root.nexus.createNoteInFolder(cleanFolder, cleanTitle)
                return true
            }
            return false
        }
        if (!root.nexusEnabled || root.loadFailed)
            return false
        root._pendingNexusCreateNote = {
            folder: cleanFolder,
            title: cleanTitle,
            content: cleanContent,
            sourceTag: String(sourceTag ?? "")
        }
        pendingNexusIpcTimer.restart()
        return root.demandNexus()
    }
    function releaseNexusMemory(): void {
        root.nexusDemanded = false
        root.workerReleaseRequested("nexus")
        if (typeof MemoryPressureService !== "undefined" && MemoryPressureService && typeof MemoryPressureService.requestAppReclaimGc === "function")
            MemoryPressureService.requestAppReclaimGc()
    }
    function demandLocalMusicForMpris(force = false): void {
        if (root.localMusicExplicitlyReleased && !force)
            return
        if (force)
            root.localMusicExplicitlyReleased = false
        if (!root.localMusicMprisDemanded)
            root.localMusicMprisDemanded = true
    }
    function demandAlisFiles(): bool {
        if (root.alisFiles)
            return true
        if (!root.alisFilesEnabled || root.loadFailed || worker.status === Loader.Error)
            return false
        if (!root.alisFilesDemanded)
            root.alisFilesDemanded = true
        if (!root.available && !probe.running && !root.initialProbeDone)
            root.refresh()
        else if (worker.active)
            root.syncWorkerSource()
        return true
    }
    function releaseAlisFiles(): void {
        root.alisFilesDemanded = false
        root._pendingAlisFilesIpcAction = ""
        root._pendingAlisFilesOpenPath = ""
        root.workerReleaseRequested("alis_files")
        if (typeof MemoryPressureService !== "undefined" && MemoryPressureService && typeof MemoryPressureService.requestAppReclaimGc === "function")
            MemoryPressureService.requestAppReclaimGc()
    }
    readonly property bool enabled: tlpEnabled || thinkfanEnabled || nexusEnabled || spacedRepetitionEnabled || exercisesTrackerEnabled || alisFilesEnabled || localMusicEnabled || plannerEnabled || tailscaleEnabled
    readonly property var session: worker.status === Loader.Ready ? worker.item : null
    readonly property var nexus: session?.nexus ?? null
    readonly property var alisFiles: session?.alisFiles ?? null
    readonly property var spacedRepetition: session?.spacedRepetition ?? null
    readonly property var exercisesTracker: session?.exercisesTracker ?? null
    readonly property var localMusic: session?.localMusic ?? null
    readonly property var planner: session?.planner ?? null
    readonly property var tailscale: session?.tailscale ?? null
    property string _pendingNexusIpcAction: ""
    property string _pendingNexusModeAction: ""
    property string _pendingNexusOpenPath: ""
    property var _pendingNexusOpenPaths: []

    function _enqueuePendingNexusOpenPath(pathStr: string): void {
        const cleaned = String(pathStr ?? "").trim()
        if (cleaned.length === 0)
            return
        root._pendingNexusOpenPath = cleaned
        const next = Array.isArray(root._pendingNexusOpenPaths) ? root._pendingNexusOpenPaths.slice() : []
        if (next.indexOf(cleaned) === -1)
            next.push(cleaned)
        root._pendingNexusOpenPaths = next
    }
    property string _pendingAlisFilesIpcAction: ""
    property string _pendingAlisFilesOpenPath: ""
    property string _pendingSpacedRepetitionIpcAction: ""
    property string _pendingLocalMusicIpcAction: ""
    property var _pendingLocalMusicFiles: []
    property string _pendingExercisesTrackerIpcAction: ""
    property string _pendingExercisesTrackerDate: ""
    property string _pendingPlannerIpcAction: ""
    property string _pendingPlannerDate: ""

    function _isPendingOverlayAction(action: string, defaultOverlay: bool): bool {
        if (!action || action === "openWindow" || action === "close" || action === "quit")
            return false
        return action === "openOverlay" || Boolean(defaultOverlay)
    }

    // Keep *OpeningOverlay bound solely to pending IPC intent (never `service === null`)
    // and clear _pending*IpcAction in `finally` AFTER `_run*Action()` opens the service,
    // preventing a `true -> false -> true` AbyssBodyHost.open glitch when the service loads.
    readonly property bool nexusOpeningOverlay: root.nexusEnabled
        && root._isPendingOverlayAction(
            root._pendingNexusModeAction.length > 0 ? root._pendingNexusModeAction : root._pendingNexusIpcAction,
            Config.options?.integrations?.nexus?.overlayMode ?? true)
    readonly property bool alisFilesOpeningOverlay: root.alisFilesEnabled
        && root._pendingAlisFilesIpcAction !== "ensureDaemon"
        && root._isPendingOverlayAction(root._pendingAlisFilesIpcAction, true)
    readonly property bool spacedRepetitionOpeningOverlay: root.spacedRepetitionEnabled
        && root._isPendingOverlayAction(root._pendingSpacedRepetitionIpcAction,
            Config.options?.dashboard?.spacedRepetition?.overlayMode ?? true)
    readonly property bool localMusicOpeningOverlay: root.localMusicEnabled
        && root._isPendingOverlayAction(root._pendingLocalMusicIpcAction,
            Config.options?.dashboard?.music?.overlayMode ?? true)
    readonly property bool exercisesTrackerOpeningOverlay: root.exercisesTrackerEnabled
        && ((root._pendingExercisesTrackerOpen && Boolean(Config.options?.dashboard?.exercisesTracker?.overlayMode ?? true))
            || root._isPendingOverlayAction(root._pendingExercisesTrackerIpcAction,
                Config.options?.dashboard?.exercisesTracker?.overlayMode ?? true))
    readonly property bool plannerOpeningOverlay: root.plannerEnabled
        && root._isPendingOverlayAction(root._pendingPlannerIpcAction,
            Config.options?.dashboard?.planner?.overlayMode ?? true)

    function cancelPendingOverlay(kind: string): void {
        if (kind === "nexus") {
            root._pendingNexusIpcAction = ""
            root._pendingNexusModeAction = ""
            root._pendingNexusOpenPath = ""
            root._pendingNexusOpenPaths = []
            root._pendingNexusCreateNote = null
            pendingNexusIpcTimer.stop()
        } else if (kind === "alisFiles") {
            root._pendingAlisFilesIpcAction = ""
            root._pendingAlisFilesOpenPath = ""
            pendingAlisFilesIpcTimer.stop()
        } else if (kind === "spacedRepetition") {
            root._pendingSpacedRepetitionIpcAction = ""
            pendingSpacedRepetitionIpcTimer.stop()
        } else if (kind === "localMusic") {
            root._pendingLocalMusicIpcAction = ""
            root._pendingLocalMusicFiles = []
            pendingLocalMusicIpcTimer.stop()
        } else if (kind === "exercisesTracker") {
            root._pendingExercisesTrackerOpen = false
            root._pendingExercisesTrackerIpcAction = ""
            root._pendingExercisesTrackerDate = ""
            pendingExercisesTrackerIpcTimer.stop()
        } else if (kind === "planner") {
            root._pendingPlannerIpcAction = ""
            root._pendingPlannerDate = ""
            pendingPlannerIpcTimer.stop()
        }
    }

    function _runNexusAction(action: string): void {
        if (!root.nexus)
            return
        if (action === "toggle") root.nexus.toggle()
        else if (action === "open") root.nexus.open()
        else if (action === "openOverlay") root.nexus.openOverlay()
        else if (action === "openWindow") root.nexus.openWindow()
        else if (action === "close") root.nexus.close()
        else if (action === "quit") {
            if (typeof root.nexus.quit === "function") root.nexus.quit()
            else root.nexus.close()
        }
        else if (action === "daily") { root.nexus.open(); root.nexus.openDailyNote() }
        else if (action === "openPath") {
            const pendingMode = root._pendingNexusModeAction
            root._pendingNexusModeAction = ""
            if (pendingMode === "openOverlay")
                root.nexus.openOverlay()
            else if (pendingMode === "openWindow")
                root.nexus.openWindow()
            const queue = Array.isArray(root._pendingNexusOpenPaths) ? root._pendingNexusOpenPaths.slice() : []
            if (root._pendingNexusOpenPath.length > 0 && queue.indexOf(root._pendingNexusOpenPath) === -1)
                queue.push(root._pendingNexusOpenPath)
            root._pendingNexusOpenPath = ""
            root._pendingNexusOpenPaths = []
            if (queue.length > 0) {
                for (let i = 0; i < queue.length; ++i) {
                    const p = queue[i]
                    if (typeof root.nexus.openExternalPath === "function")
                        root.nexus.openExternalPath(p)
                    else if (typeof root.nexus.openNote === "function")
                        root.nexus.openNote(p)
                    else
                        root.nexus.open()
                }
            }
        }
    }

    function _dispatchNexusIpc(action: string): void {
        if (root._forwardIpcFromSettings("nexus", action))
            return
        if (root.nexus) {
            root._pendingNexusIpcAction = ""
            root._pendingNexusModeAction = ""
            pendingNexusIpcTimer.stop()
            root._runNexusAction(action)
            return
        }
        if (action === "close" || action === "quit") {
            root._pendingNexusIpcAction = ""
            root._pendingNexusModeAction = ""
            root._pendingNexusOpenPath = ""
            root._pendingNexusOpenPaths = []
            root._pendingNexusCreateNote = null
            pendingNexusIpcTimer.stop()
            if (action === "quit")
                root.releaseNexusMemory()
            return
        }
        if (action === "toggle" && root._pendingNexusIpcAction.length > 0) {
            root.cancelPendingOverlay("nexus")
            return
        }
        const workerErrored = worker.status === Loader.Error || root.loadFailed
        if (!workerErrored && (!Config.ready || probe.running || root.nexusEnabled)) {
            if (action === "openOverlay" || action === "openWindow")
                root._pendingNexusModeAction = action
            else if (action !== "openPath")
                root._pendingNexusModeAction = ""
            root._pendingNexusIpcAction = action
            pendingNexusIpcTimer.restart()
            if (root.nexusEnabled)
                root.demandNexus()
            return
        }
        if (action !== "close" && action !== "quit") {
            Quickshell.execDetached([
                "/usr/bin/notify-send",
                workerErrored ? "Nexus failed to load" : "Nexus is disabled",
                workerErrored
                    ? "Restart Alis or re-install Nexus in Settings -> Integrations."
                    : (root.isPluginInstalled("nexus")
                        ? "Enable Nexus in Settings -> Integrations to open it."
                        : "Download & Install the Nexus integration in Settings -> Integrations."),
                "-a", "Alis Nexus",
                "-t", "3500"
            ])
        }
    }

    onNexusChanged: {
        if (!root.nexus)
            return
        if (root._pendingNexusIpcAction.length > 0) {
            const action = root._pendingNexusIpcAction
            pendingNexusIpcTimer.stop()
            try {
                root._runNexusAction(action)
            } finally {
                root._pendingNexusIpcAction = ""
                root._pendingNexusModeAction = ""
            }
        }
        if (root._pendingNexusCreateNote) {
            const req = root._pendingNexusCreateNote
            root._pendingNexusCreateNote = null
            pendingNexusIpcTimer.stop()
            root.createNexusNote(req.folder, req.title, req.content, req.sourceTag)
        }
    }

    Timer {
        id: pendingNexusIpcTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root._pendingNexusIpcAction = ""
            root._pendingNexusModeAction = ""
            root._pendingNexusOpenPath = ""
            root._pendingNexusOpenPaths = []
            root._pendingNexusCreateNote = null
        }
    }

    function _runAlisFilesAction(action: string): void {
        if (!root.alisFiles)
            return
        if (action === "toggle") root.alisFiles.toggle()
        else if (action === "open") root.alisFiles.open()
        else if (action === "openOverlay") root.alisFiles.openOverlay()
        else if (action === "openWindow") root.alisFiles.openWindow()
        else if (action === "ensureDaemon") {
            if (typeof root.alisFiles.ensureDaemon === "function")
                root.alisFiles.ensureDaemon()
        }
        else if (action === "close") root.alisFiles.close()
        else if (action === "revealPath" && root._pendingAlisFilesOpenPath.length > 0) {
            const p = root._pendingAlisFilesOpenPath
            root._pendingAlisFilesOpenPath = ""
            root.alisFiles.revealPath(p)
        }
        else if (action === "openPath" && root._pendingAlisFilesOpenPath.length > 0) {
            const p = root._pendingAlisFilesOpenPath
            root._pendingAlisFilesOpenPath = ""
            root.alisFiles.openExternalPath(p)
        }
    }

    function _dispatchAlisFilesIpc(action: string): void {
        if (root.alisFiles) {
            root._pendingAlisFilesIpcAction = ""
            pendingAlisFilesIpcTimer.stop()
            root._runAlisFilesAction(action)
            return
        }
        if (action === "close") {
            root._pendingAlisFilesIpcAction = ""
            root._pendingAlisFilesOpenPath = ""
            pendingAlisFilesIpcTimer.stop()
            return
        }
        if (action === "toggle" && root._pendingAlisFilesIpcAction.length > 0) {
            root.cancelPendingOverlay("alisFiles")
            return
        }
        const workerErrored = worker.status === Loader.Error || root.loadFailed
        if (!workerErrored && (!Config.ready || probe.running || root.alisFilesEnabled)) {
            root._pendingAlisFilesIpcAction = action
            pendingAlisFilesIpcTimer.restart()
            if (root.alisFilesEnabled)
                root.demandAlisFiles()
            return
        }
        if (action !== "close" && action !== "ensureDaemon") {
            Quickshell.execDetached([
                "/usr/bin/notify-send",
                workerErrored ? "Alis Files failed to load" : "Alis Files is disabled",
                workerErrored
                    ? "Restart Alis or re-install Alis Files in Settings -> Integrations."
                    : (root.isPluginInstalled("alis_files")
                        ? "Enable Alis Files in Settings -> Integrations to use Overlay mode."
                        : "Install Alis Files in Settings -> Integrations."),
                "-a", "Alis Files",
                "-t", "3500"
            ])
        }
    }

    onAlisFilesChanged: {
        if (root.alisFiles && root._pendingAlisFilesIpcAction.length > 0) {
            const action = root._pendingAlisFilesIpcAction
            pendingAlisFilesIpcTimer.stop()
            try {
                root._runAlisFilesAction(action)
            } finally {
                root._pendingAlisFilesIpcAction = ""
            }
        }
    }

    Timer {
        id: pendingAlisFilesIpcTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root._pendingAlisFilesIpcAction = ""
            root._pendingAlisFilesOpenPath = ""
        }
    }

    function _runSpacedRepetitionAction(action: string): void {
        if (!root.spacedRepetition)
            return
        if (action === "toggle" && typeof root.spacedRepetition.toggle === "function") root.spacedRepetition.toggle()
        else if (action === "open" && typeof root.spacedRepetition.open === "function") root.spacedRepetition.open()
        else if (action === "openOverlay" && typeof root.spacedRepetition.openOverlay === "function") root.spacedRepetition.openOverlay()
        else if (action === "openWindow" && typeof root.spacedRepetition.openWindow === "function") root.spacedRepetition.openWindow()
        else if (action === "close" && typeof root.spacedRepetition.close === "function") root.spacedRepetition.close()
        else if (action === "quit" && typeof root.spacedRepetition.quit === "function") root.spacedRepetition.quit()
    }

    function _forwardIpcFromSettings(target: string, action: string, extraArgs = []): bool {
        if (!Boolean(Config?.isSettingsProcess))
            return false
        const shellRoot = Quickshell.shellPath("").replace(/\/+$/, "")
        if (shellRoot.length === 0)
            return false
        const argv = ["/usr/bin/qs", "-p", shellRoot, "ipc", "call", target, action]
        if (Array.isArray(extraArgs)) {
            for (let i = 0; i < extraArgs.length; ++i)
                argv.push(String(extraArgs[i]))
        }
        Quickshell.execDetached(argv)
        return true
    }

    function _dispatchSpacedRepetitionIpc(action: string): void {
        if (root._forwardIpcFromSettings("spaced-repetition", action))
            return
        if (action !== "close" && action !== "quit" && root.spacedRepetitionEnabled
                && Config.ready && (Config.options?.dashboard?.spacedRepetition?.enable ?? true) === false)
            Config.setNestedValue("dashboard.spacedRepetition.enable", true)
        if (root.spacedRepetition) {
            root._pendingSpacedRepetitionIpcAction = ""
            pendingSpacedRepetitionIpcTimer.stop()
            root._runSpacedRepetitionAction(action)
            return
        }
        if (action === "close" || action === "quit") {
            root._pendingSpacedRepetitionIpcAction = ""
            pendingSpacedRepetitionIpcTimer.stop()
            root.releaseSpacedRepetition()
            return
        }
        if (action === "toggle" && root._pendingSpacedRepetitionIpcAction.length > 0) {
            root.cancelPendingOverlay("spacedRepetition")
            return
        }
        const workerErrored = worker.status === Loader.Error || root.loadFailed
        if (!workerErrored && (!Config.ready || probe.running || root.spacedRepetitionEnabled)) {
            root._pendingSpacedRepetitionIpcAction = action
            pendingSpacedRepetitionIpcTimer.restart()
            if (root.spacedRepetitionEnabled)
                root.demandSpacedRepetition()
            return
        }
        Quickshell.execDetached([
            "/usr/bin/notify-send",
            workerErrored ? "Spaced Repetition failed to load" : "Spaced Repetition is disabled",
            workerErrored
                ? "Restart Alis or re-install Spaced Repetition in Settings -> Integrations."
                : (root.isPluginInstalled("spaced_repetition")
                    ? "Enable Spaced Repetition in Settings -> Integrations to open it."
                    : "Install Spaced Repetition in Settings -> Integrations."),
            "-a", "Alis Spaced Repetition",
            "-t", "3500"
        ])
    }

    onSpacedRepetitionChanged: {
        if (root.spacedRepetition && root._pendingSpacedRepetitionIpcAction.length > 0) {
            const action = root._pendingSpacedRepetitionIpcAction
            pendingSpacedRepetitionIpcTimer.stop()
            try {
                root._runSpacedRepetitionAction(action)
            } finally {
                root._pendingSpacedRepetitionIpcAction = ""
            }
        }
    }

    Timer {
        id: pendingSpacedRepetitionIpcTimer
        interval: 6000
        repeat: false
        onTriggered: root._pendingSpacedRepetitionIpcAction = ""
    }

    function _runLocalMusicAction(action: string): void {
        if (!root.localMusic)
            return
        if (action === "toggle" && typeof root.localMusic.toggle === "function") root.localMusic.toggle()
        else if (action === "open" && typeof root.localMusic.open === "function") root.localMusic.open()
        else if (action === "openOverlay" && typeof root.localMusic.openOverlay === "function") root.localMusic.openOverlay()
        else if (action === "openWindow" && typeof root.localMusic.openWindow === "function") root.localMusic.openWindow()
        else if (action === "close" && typeof root.localMusic.close === "function") root.localMusic.close()
        else if (action === "quit" && typeof root.localMusic.quit === "function") root.localMusic.quit()
        else if (action === "openFiles") {
            const files = Array.isArray(root._pendingLocalMusicFiles) ? root._pendingLocalMusicFiles.slice() : []
            root._pendingLocalMusicFiles = []
            if (typeof root.localMusic.open === "function")
                root.localMusic.open()
            if (files.length > 0 && typeof root.localMusic.openExternalFiles === "function")
                root.localMusic.openExternalFiles(files)
        }
    }

    function _dispatchLocalMusicIpc(action: string): void {
        if (action === "openFiles") {
            const payload = JSON.stringify(Array.isArray(root._pendingLocalMusicFiles) ? root._pendingLocalMusicFiles : [])
            if (root._forwardIpcFromSettings("local-music", action, [payload])) {
                root._pendingLocalMusicFiles = []
                return
            }
        } else if (root._forwardIpcFromSettings("local-music", action)) {
            return
        }
        if (action !== "close" && action !== "quit" && root.localMusicEnabled
                && Config.ready && (Config.options?.dashboard?.music?.enable ?? true) === false)
            Config.setNestedValue("dashboard.music.enable", true)
        if (root.localMusic) {
            root._pendingLocalMusicIpcAction = ""
            pendingLocalMusicIpcTimer.stop()
            root._runLocalMusicAction(action)
            return
        }
        if (action === "close" || action === "quit") {
            root._pendingLocalMusicIpcAction = ""
            root._pendingLocalMusicFiles = []
            pendingLocalMusicIpcTimer.stop()
            root.releaseLocalMusic()
            return
        }
        if (action === "toggle" && root._pendingLocalMusicIpcAction.length > 0) {
            root.cancelPendingOverlay("localMusic")
            return
        }
        const workerErrored = worker.status === Loader.Error || root.loadFailed
        if (!workerErrored && (!Config.ready || probe.running || root.localMusicEnabled)) {
            root._pendingLocalMusicIpcAction = action
            pendingLocalMusicIpcTimer.restart()
            if (root.localMusicEnabled)
                root.demandLocalMusic()
            return
        }
        Quickshell.execDetached([
            "/usr/bin/notify-send",
            workerErrored ? "Local Music failed to load" : "Local Music is disabled",
            workerErrored
                ? "Restart Alis or re-install Local Music in Settings -> Integrations."
                : (root.isPluginInstalled("local_music")
                    ? "Enable Local Music in Settings -> Integrations to open it."
                    : "Install Local Music in Settings -> Integrations."),
            "-a", "Alis Local Music",
            "-t", "3500"
        ])
    }

    onLocalMusicChanged: {
        if (root.localMusic && root._pendingLocalMusicIpcAction.length > 0) {
            const action = root._pendingLocalMusicIpcAction
            pendingLocalMusicIpcTimer.stop()
            try {
                root._runLocalMusicAction(action)
            } finally {
                root._pendingLocalMusicIpcAction = ""
            }
        }
    }

    Timer {
        id: pendingLocalMusicIpcTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root._pendingLocalMusicIpcAction = ""
            root._pendingLocalMusicFiles = []
        }
    }

    function _runExercisesTrackerAction(action: string): void {
        if (!root.exercisesTracker)
            return
        if (action === "toggle" && typeof root.exercisesTracker.toggle === "function") root.exercisesTracker.toggle()
        else if (action === "open") {
            const pendingDate = root._pendingExercisesTrackerDate
            root._pendingExercisesTrackerDate = ""
            if (pendingDate.length > 0 && typeof root.exercisesTracker.openDashboardTracker === "function")
                root.exercisesTracker.openDashboardTracker(pendingDate)
            else if (typeof root.exercisesTracker.open === "function")
                root.exercisesTracker.open()
            else
                root.exercisesTracker.openDashboardTracker(pendingDate)
        }
        else if (action === "openOverlay" && typeof root.exercisesTracker.openOverlay === "function") root.exercisesTracker.openOverlay()
        else if (action === "openWindow" && typeof root.exercisesTracker.openWindow === "function") root.exercisesTracker.openWindow()
        else if (action === "close" && typeof root.exercisesTracker.close === "function") root.exercisesTracker.close()
        else if (action === "quit" && typeof root.exercisesTracker.quit === "function") root.exercisesTracker.quit()
    }

    function openExercisesTrackerForDate(dateStr = ""): void {
        const cleaned = String(dateStr ?? "").trim()
        if (root.exercisesTracker && typeof root.exercisesTracker.openDashboardTracker === "function") {
            root._pendingExercisesTrackerDate = ""
            root.exercisesTracker.openDashboardTracker(cleaned)
            return
        }
        root._pendingExercisesTrackerDate = cleaned
        root._dispatchExercisesTrackerIpc("open")
    }

    function _dispatchExercisesTrackerIpc(action: string): void {
        if (root._forwardIpcFromSettings("exercises-tracker", action))
            return
        if (action !== "close" && action !== "quit" && root.exercisesTrackerEnabled
                && Config.ready && (Config.options?.dashboard?.exercisesTracker?.enable ?? true) === false)
            Config.setNestedValue("dashboard.exercisesTracker.enable", true)
        if (root.exercisesTracker) {
            root._pendingExercisesTrackerIpcAction = ""
            pendingExercisesTrackerIpcTimer.stop()
            root._runExercisesTrackerAction(action)
            return
        }
        if (action === "close" || action === "quit") {
            root._pendingExercisesTrackerIpcAction = ""
            root._pendingExercisesTrackerDate = ""
            pendingExercisesTrackerIpcTimer.stop()
            root.releaseExercisesTracker()
            return
        }
        if (action === "toggle" && (root._pendingExercisesTrackerIpcAction.length > 0 || root._pendingExercisesTrackerOpen)) {
            root.cancelPendingOverlay("exercisesTracker")
            return
        }
        const workerErrored = worker.status === Loader.Error || root.loadFailed
        if (!workerErrored && (!Config.ready || probe.running || root.exercisesTrackerEnabled)) {
            root._pendingExercisesTrackerIpcAction = action
            pendingExercisesTrackerIpcTimer.restart()
            if (root.exercisesTrackerEnabled)
                root.demandExercisesTracker()
            return
        }
        Quickshell.execDetached([
            "/usr/bin/notify-send",
            workerErrored ? "Exercises Tracker failed to load" : "Exercises Tracker is disabled",
            workerErrored
                ? "Restart Alis or re-install Exercises Tracker in Settings -> Integrations."
                : (root.isPluginInstalled("exercises_tracker")
                    ? "Enable Exercises Tracker in Settings -> Integrations to open it."
                    : "Install Exercises Tracker in Settings -> Integrations."),
            "-a", "Alis Exercises Tracker",
            "-t", "3500"
        ])
    }

    Timer {
        id: pendingExercisesTrackerIpcTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root._pendingExercisesTrackerIpcAction = ""
            root._pendingExercisesTrackerDate = ""
        }
    }

    function _runPlannerAction(action: string): void {
        if (!root.planner)
            return
        if (action === "toggle" && typeof root.planner.toggle === "function") root.planner.toggle()
        else if (action === "open") {
            const pendingDate = root._pendingPlannerDate
            root._pendingPlannerDate = ""
            if (pendingDate.length > 0 && typeof root.planner.openForDate === "function")
                root.planner.openForDate(pendingDate)
            else if (typeof root.planner.open === "function")
                root.planner.open()
        }
        else if (action === "openOverlay" && typeof root.planner.openOverlay === "function") root.planner.openOverlay()
        else if (action === "openWindow" && typeof root.planner.openWindow === "function") root.planner.openWindow()
        else if (action === "openWeek" && typeof root.planner.openWeek === "function") root.planner.openWeek()
        else if (action === "openYear" && typeof root.planner.openYear === "function") root.planner.openYear()
        else if (action === "openDate") {
            const d = root._pendingPlannerDate
            root._pendingPlannerDate = ""
            if (typeof root.planner.openForDate === "function")
                root.planner.openForDate(d)
            else if (typeof root.planner.open === "function")
                root.planner.open()
        }
        else if (action === "close" && typeof root.planner.close === "function") root.planner.close()
        else if (action === "quit" && typeof root.planner.quit === "function") root.planner.quit()
    }

    function openPlannerForDate(dateStr = ""): void {
        const cleaned = String(dateStr ?? "").trim()
        if (root.planner && typeof root.planner.openForDate === "function") {
            root._pendingPlannerDate = ""
            root.planner.openForDate(cleaned)
            return
        }
        root._pendingPlannerDate = cleaned
        root._dispatchPlannerIpc("openDate")
    }

    function _dispatchPlannerIpc(action: string): void {
        if (action === "openDate" && root._pendingPlannerDate.length > 0) {
            if (root._forwardIpcFromSettings("planner", "openDate", [root._pendingPlannerDate])) {
                root._pendingPlannerDate = ""
                return
            }
        } else if (root._forwardIpcFromSettings("planner", action)) {
            return
        }
        if (action !== "close" && action !== "quit" && root.plannerEnabled
                && Config.ready && (Config.options?.dashboard?.planner?.enable ?? true) === false)
            Config.setNestedValue("dashboard.planner.enable", true)
        if (root.planner) {
            root._pendingPlannerIpcAction = ""
            pendingPlannerIpcTimer.stop()
            root._runPlannerAction(action)
            return
        }
        if (action === "close" || action === "quit") {
            root._pendingPlannerIpcAction = ""
            root._pendingPlannerDate = ""
            pendingPlannerIpcTimer.stop()
            root.releasePlanner()
            return
        }
        if (action === "toggle" && root._pendingPlannerIpcAction.length > 0) {
            root.cancelPendingOverlay("planner")
            return
        }
        const workerErrored = worker.status === Loader.Error || root.loadFailed
        if (!workerErrored && (!Config.ready || probe.running || root.plannerEnabled)) {
            root._pendingPlannerIpcAction = action
            pendingPlannerIpcTimer.restart()
            if (root.plannerEnabled)
                root.demandPlanner()
            return
        }
        Quickshell.execDetached([
            "/usr/bin/notify-send",
            workerErrored ? "Planner failed to load" : "Planner is disabled",
            workerErrored
                ? "Restart Alis or re-install Planner in Settings -> Integrations."
                : (root.isPluginInstalled("planner")
                    ? "Enable Planner in Settings -> Integrations to open it."
                    : "Install Planner in Settings -> Integrations."),
            "-a", "Alis Planner",
            "-t", "3500"
        ])
    }

    onPlannerChanged: {
        if (root.planner && root._pendingPlannerIpcAction.length > 0) {
            const action = root._pendingPlannerIpcAction
            pendingPlannerIpcTimer.stop()
            try {
                root._runPlannerAction(action)
            } finally {
                root._pendingPlannerIpcAction = ""
            }
        }
    }

    Timer {
        id: pendingPlannerIpcTimer
        interval: 6000
        repeat: false
        onTriggered: {
            root._pendingPlannerIpcAction = ""
            root._pendingPlannerDate = ""
        }
    }

    function isPluginInstalled(pluginId): bool {
        if (!available || loadFailed)
            return false
        if (installedPlugins.some(plugin => plugin.id === pluginId))
            return true
        return installedPluginIds.includes(pluginId)
    }

    function pluginSystemHelpersStatus(pluginId): var {
        const entry = root.systemHelpersByPlugin?.[pluginId]
        if (entry && typeof entry === "object")
            return entry
        const deps = pluginDependencies(pluginId)
        return {
            managed: deps.helpersReady === true,
            installed: deps.helpersReady === true,
            diagnostic: deps.helpersReady === true ? "ready" : "not-installed"
        }
    }

    function pluginHelpersReady(pluginId): bool {
        const deps = pluginDependencies(pluginId)
        if (!deps.requiresSystemHelpers)
            return true
        if (deps.binariesReady !== true)
            return false
        const scoped = root.systemHelpersByPlugin?.[pluginId]
        if (scoped && typeof scoped === "object")
            return scoped.installed === true
        return deps.helpersReady === true || root.systemHelpersInstalled
    }

    function pluginDependencies(pluginId): var {
        const entry = pluginDependenciesMap?.[pluginId]
        if (entry && typeof entry === "object")
            return entry
        const userSpace = pluginId === "nexus" || pluginId === "spaced_repetition" || pluginId === "exercises_tracker" || pluginId === "alis_files" || pluginId === "local_music" || pluginId === "planner"
        const builtIn = root.builtInPluginIds.includes(pluginId)
        const pythonReady = root.runtimeTools?.python3 !== false
        return {
            userSpace: userSpace,
            builtIn: builtIn,
            requiresSystemHelpers: !userSpace,
            helpersScope: userSpace ? "" : pluginId,
            satisfied: userSpace ? pythonReady : false,
            binariesReady: userSpace ? pythonReady : true,
            helpersReady: userSpace,
            provisionerReady: systemProvisionerAvailable,
            packages: userSpace ? ["python3"] : [pluginId, "alis-deps"],
            binaries: userSpace ? [{ name: "python3", installed: pythonReady }] : [],
            helpers: [],
            missing: (userSpace && !pythonReady) ? ["python3"] : [],
            setupCommand: userSpace ? "" : "./setup install-deps",
            helpersCommand: userSpace ? "" : `./setup integrations install ${pluginId}`,
            removeHelpersCommand: userSpace ? "" : `./setup integrations remove ${pluginId}`,
            note: ""
        }
    }
    function pluginEnabled(pluginId): bool {
        if (pluginId === "exercises_tracker")
            return root.exercisesTrackerEnabled
        if (pluginId === "planner")
            return root.plannerEnabled
        return isPluginInstalled(pluginId) && Config.ready && options?.[pluginId] === true
    }
    function setPluginEnabled(pluginId, value): void {
        if (!managerBusy && isPluginInstalled(pluginId)) {
            if (pluginId === "exercises_tracker") {
                setExercisesTrackerEnabled(value)
                return
            }
            const nextVal = value === true
            Config.setNestedValue("integrations.alisIntergration." + pluginId, nextVal)
            if (nextVal && pluginId === "local_music" && (Config.options?.dashboard?.music?.enable ?? true) === false)
                Config.setNestedValue("dashboard.music.enable", true)
            else if (nextVal && pluginId === "spaced_repetition" && (Config.options?.dashboard?.spacedRepetition?.enable ?? true) === false)
                Config.setNestedValue("dashboard.spacedRepetition.enable", true)
            else if (nextVal && pluginId === "planner" && (Config.options?.dashboard?.planner?.enable ?? true) === false)
                Config.setNestedValue("dashboard.planner.enable", true)
        }
    }
    function installPlugin(pluginId): void {
        if (typeof pluginId !== "string" || pluginId.length === 0)
            return
        _runManager("install-plugin", pluginId)
    }
    readonly property var builtInPluginIds: ["alis_files", "local_music", "nexus", "planner", "spaced_repetition", "exercises_tracker"]
    readonly property var nonRemovablePluginIds: ["nexus"]

    function isPluginBuiltIn(pluginId): bool {
        if (typeof pluginId !== "string" || pluginId.length === 0)
            return false
        const deps = pluginDependenciesMap?.[pluginId]
        if (deps && typeof deps.builtIn === "boolean")
            return deps.builtIn
        return root.builtInPluginIds.includes(pluginId)
    }

    function isPluginRemovable(pluginId): bool {
        if (typeof pluginId !== "string" || pluginId.length === 0)
            return false
        if (root.nonRemovablePluginIds.includes(pluginId))
            return false
        const entry = root.pluginCatalog.find(p => p && p.id === pluginId)
            ?? root.installedPlugins.find(p => p && p.id === pluginId)
        if (entry && entry.removable === false)
            return false
        return true
    }

    function removePlugin(pluginId): void {
        if (typeof pluginId !== "string" || pluginId.length === 0)
            return
        if (!root.isPluginRemovable(pluginId)) {
            root.managerError = Translation.tr("Nexus is a built-in plugin and cannot be uninstalled. Disable it instead.")
            return
        }
        if (Config.ready) {
            if (pluginId === "exercises_tracker")
                setExercisesTrackerEnabled(false)
            else
                Config.setNestedValue("integrations.alisIntergration." + pluginId, false)
        }
        _runManager("remove-plugin", pluginId)
    }

    function manage(action): void {
        if (!["check","install","install-base","install-all","remove","rollback",
                "helpers-status","helpers-install","helpers-remove","helpers-ensure",
                "gateway-status","gateway-install","gateway-remove"].includes(action))
            return
        _runManager(action, "")
    }
    function managePlugin(action, pluginId): void {
        if (!["helpers-status","helpers-install","helpers-remove","helpers-ensure","install-plugin","remove-plugin"].includes(action))
            return
        _runManager(action, pluginId)
    }
    property var _queuedManagerCmd: null
    function _runManager(action, pluginId): void {
        if (managerBusy)
            return
        managerAction = action
        managerPluginId = String(pluginId ?? "")
        managerBusy = true
        authorizationPending = ["helpers-ensure","helpers-install","helpers-remove",
            "gateway-install","gateway-remove"].includes(action)
        _restoreEmbeddedSettings = authorizationPending
            && (Config.options?.panelFamily === "abyss")
            && (GlobalStates.settingsOverlayOpen ?? false)
        if (_restoreEmbeddedSettings)
            GlobalStates.settingsOverlayOpen = false
        managerError = ""
        managerMessage = ""
        if (["install","install-base","install-all","remove","rollback"].includes(action)) {
            available = false
            loadFailed = false
        }
        const cmd = ["/usr/bin/python3",
            Quickshell.shellPath("scripts/alis-intergration-manager.py"), action,
            "--shell-root", Quickshell.shellPath("")]
        if (managerPluginId.length > 0) {
            cmd.push("--plugin")
            cmd.push(managerPluginId)
        }
        if (probe.running) {
            _queuedManagerCmd = cmd
            managerDeadline.restart()
            return
        }
        _queuedManagerCmd = null
        managerProcess.command = cmd
        managerProcess.running = true
        managerDeadline.restart()
    }

    function resolveEntryPath(relPath: string): string {
        if (typeof relPath !== "string" || relPath.length === 0)
            return ""
        const match = /^plugins\/([a-z][a-z0-9_-]*)\/(.+)$/.exec(relPath)
        if (match) {
            const pluginId = match[1]
            const sub = match[2]
            const perRoot = String(root.pluginRoots?.[pluginId] ?? "").trim()
            if (perRoot.length > 0)
                return perRoot.replace(/\/+$/, "") + "/" + sub
            if (root.packageLayout === "split-v2" && root.packageRoot.length > 0)
                return root.packageRoot + "/" + relPath
            return ""
        }
        return root.packageRoot.length > 0 ? (root.packageRoot + "/" + relPath) : ""
    }

    function settingsSource(integration): string {
        if (!available) return ""
        const entry = settingsEntries?.[integration]
        return typeof entry === "string" ? resolveEntryPath(entry) : ""
    }
    function tailscaleTrayPopupSource(): string {
        if (!tailscaleEnabled || !available) return ""
        const explicit = viewEntries?.tailscaleTrayPopup
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/tailscale/modules/tray/TailscaleTrayPopup.qml")
    }
    function spacedRepetitionDashboardSource(): string {
        if (!spacedRepetitionEnabled || !available) return ""
        const explicit = viewEntries?.spacedRepetitionDashboard
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        if (packageLayout === "legacy-v1")
            return packageRoot.length > 0 ? (packageRoot + "/modules/dashboard/DashboardSpacedRepetition.qml") : ""
        return resolveEntryPath("plugins/spaced_repetition/modules/dashboard/DashboardSpacedRepetition.qml")
    }
    function spacedRepetitionWorkspaceSource(): string {
        if (!spacedRepetitionEnabled || !available) return ""
        const explicit = viewEntries?.spacedRepetitionWorkspace
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/spaced_repetition/modules/dashboard/SpacedRepetitionStandaloneWorkspace.qml")
    }
    function spacedRepetitionLookupScriptPath(): string {
        if (!available || !isPluginInstalled("spaced_repetition")) return ""
        const explicit = scriptEntries?.spacedRepetitionLookup
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        if (packageLayout === "legacy-v1")
            return packageRoot.length > 0 ? (packageRoot + "/scripts/integrations/lookup_word_level.py") : ""
        return resolveEntryPath("plugins/spaced_repetition/scripts/integrations/lookup_word_level.py")
    }
    function exercisesTrackerDashboardSource(): string {
        if (!exercisesTrackerEnabled || !available) return ""
        const explicit = viewEntries?.exercisesTrackerDashboard
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        if (packageLayout === "legacy-v1")
            return packageRoot.length > 0 ? (packageRoot + "/modules/dashboard/DashboardExercisesTracker.qml") : ""
        return resolveEntryPath("plugins/exercises_tracker/modules/dashboard/DashboardExercisesTracker.qml")
    }
    function exercisesTrackerWorkspaceSource(): string {
        if (!exercisesTrackerEnabled || !available) return ""
        const explicit = viewEntries?.exercisesTrackerWorkspace
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/exercises_tracker/modules/dashboard/ExercisesTrackerStandaloneWorkspace.qml")
    }
    function exercisesTrackerHelperPath(): string {
        if (!available || !isPluginInstalled("exercises_tracker")) return ""
        const explicit = scriptEntries?.exercisesTrackerHelper
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        if (packageLayout === "legacy-v1")
            return packageRoot.length > 0 ? (packageRoot + "/scripts/integrations/exercises_tracker.py") : ""
        return resolveEntryPath("plugins/exercises_tracker/scripts/integrations/exercises_tracker.py")
    }
    function _syncLegacyExercisesPrefs(): void {
        if (!root._pendingLegacyPrefsSync || !Config.ready)
            return
        root._pendingLegacyPrefsSync = false
        if (!Config.hasPersistedKey("integrations.alisIntergration.exercises_tracker"))
            Config.setNestedValue("integrations.alisIntergration.exercises_tracker", root._explicitExercisesTrackerEnabled)
    }
    function setExercisesTrackerEnabled(value): void {
        if (managerBusy)
            return
        const nextVal = value === true
        root._pendingLegacyPrefsSync = false
        root._explicitExercisesTrackerEnabled = nextVal
        Config.setNestedValue("integrations.alisIntergration.exercises_tracker", nextVal)
        if (nextVal && (Config.options?.dashboard?.exercisesTracker?.enable ?? true) === false)
            Config.setNestedValue("dashboard.exercisesTracker.enable", true)
    }
    function backendSource(kind): string {
        if (!nexusEnabled || !available) return ""
        if (kind === "managed") {
            const explicit = backendEntries?.managedTodo
            if (typeof explicit === "string" && explicit.length > 0)
                return resolveEntryPath(explicit)
            return packageLayout === "legacy-v1"
                ? (packageRoot + "/services/NexusTodoBackend.qml")
                : resolveEntryPath("plugins/nexus/services/NexusTodoBackend.qml")
        }
        if (kind === "daily") {
            const explicit = backendEntries?.dailyTodo
            if (typeof explicit === "string" && explicit.length > 0)
                return resolveEntryPath(explicit)
            return packageLayout === "legacy-v1"
                ? (packageRoot + "/services/DailyNoteTodoBackend.qml")
                : resolveEntryPath("plugins/nexus/services/DailyNoteTodoBackend.qml")
        }
        return ""
    }
    function nexusWorkspaceSource(): string {
        if (!nexusEnabled || !available) return ""
        const explicit = viewEntries?.nexusWorkspace
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        if (packageLayout === "legacy-v1")
            return packageRoot.length > 0 ? (packageRoot + "/modules/nexus/NexusWorkspace.qml") : ""
        return resolveEntryPath("plugins/nexus/modules/nexus/NexusWorkspace.qml")
    }
    function alisFilesWorkspaceSource(): string {
        if (!alisFilesEnabled || !available) return ""
        const explicit = viewEntries?.alisFilesWorkspace
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/alis_files/modules/files/AlisFilesOverlayWorkspace.qml")
    }
    function localMusicDashboardSource(): string {
        if (!localMusicEnabled || !available) return ""
        const explicit = viewEntries?.localMusicDashboard
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/local_music/modules/dashboard/DashboardMusic.qml")
    }
    function localMusicWorkspaceSource(): string {
        if (!localMusicEnabled || !available) return ""
        const explicit = viewEntries?.localMusicWorkspace
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/local_music/modules/dashboard/LocalMusicStandaloneWorkspace.qml")
    }
    function plannerWorkspaceSource(): string {
        if (!plannerEnabled || !available) return ""
        const explicit = viewEntries?.plannerWorkspace
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/planner/modules/planner/PlannerStandaloneWorkspace.qml")
    }
    function plannerGoogleCalendarScriptPath(): string {
        if (!available || !isPluginInstalled("planner")) return ""
        const explicit = scriptEntries?.plannerGoogleCalendar
        if (typeof explicit === "string" && explicit.length > 0)
            return resolveEntryPath(explicit)
        return resolveEntryPath("plugins/planner/scripts/google_calendar_sync.py")
    }
    function clearFeedback(): void {
        managerError = ""
        managerMessage = ""
    }
    function refresh(): void {
        if (probe.running || managerBusy) return
        loadFailed = false
        probe.running = true
        if (root.systemStatusLoaded)
            Qt.callLater(root.refreshSystemStatus)
    }
    property bool systemStatusLoaded: false
    function refreshSystemStatus(): void {
        if (systemStatusProbe.running || managerBusy) return
        systemStatusProbe.running = true
    }
    function ensureSystemStatusLoaded(): void {
        if (root.systemStatusLoaded || systemStatusProbe.running || managerBusy) return
        root.refreshSystemStatus()
    }
    function status(): string {
        return JSON.stringify({available, enabled, diagnostic, version, sourceSha, packageLayout,
            managerBusy, authorizationPending, managerError, updateAvailable, canRollback,
            systemProvisionerAvailable, systemHelpersInstalled, systemHelpersDiagnostic,
            systemHelpersByPlugin, gatewayPackageInstalled, installedPluginIds,
            alisFilesReady: root.alisFiles !== null, nexusReady: root.nexus !== null, localMusicReady: root.localMusic !== null,
            spacedRepetitionReady: root.spacedRepetition !== null, exercisesTrackerReady: root.exercisesTracker !== null,
            plannerReady: root.planner !== null,
            tailscaleReady: root.tailscale !== null,
            integrations:{tlp:tlpEnabled,thinkfan:thinkfanEnabled,nexus:nexusEnabled,spaced_repetition:spacedRepetitionEnabled,exercises_tracker:exercisesTrackerEnabled,alis_files:alisFilesEnabled,local_music:localMusicEnabled,planner:plannerEnabled,tailscale:tailscaleEnabled}})
    }
    function syncWorkerSource(): void {
        if (worker.active && root.packageRoot.length > 0) {
            const targetUrl = root.packageRoot + "/AlisSession.qml"
            const cur = String(worker.source).replace(/^(?:file:\/\/|qs:)/, "")
            const want = targetUrl.replace(/^(?:file:\/\/|qs:)/, "")
            if (cur === want && (worker.status === Loader.Ready || worker.status === Loader.Loading))
                return
            worker.setSource(targetUrl, {host: root})
        } else {
            worker.source = ""
        }
    }
    onPackageRootChanged: syncWorkerSource()
    Loader {
        id: worker
        active: root.enabled && root.available && root.packageRoot.length > 0
        asynchronous: status !== Loader.Ready
        onActiveChanged: root.syncWorkerSource()
        onStatusChanged: if (status === Loader.Error) {
            root.loadFailed = true
            root.diagnostic = "load-failed"
        }
    }
    Process {
        id: probe
        command: ["/usr/bin/python3",Quickshell.shellPath("scripts/alis-intergration-status.py"),Quickshell.shellPath("")]
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.managerBusy) {
                    root.initialProbeDone = true
                    return
                }
                try {
                    const result = JSON.parse(text)
                    root.packageRoot = String(result.root ?? "")
                    root.packageLayout = String(result.layout ?? "")
                    root.pluginsRoot = String(result.pluginsDir ?? "")
                    root.pluginRoots = result.pluginRoots && typeof result.pluginRoots === "object"
                        ? result.pluginRoots : ({})
                    root.version = String(result.version ?? "")
                    root.sourceSha = String(result.sourceSha ?? "")
                    root.diagnostic = String(result.diagnostic ?? "invalid-package")
                    root.available = result.available === true
                    root.canRollback = result.canRollback === true
                    root.installedPlugins = root.available && Array.isArray(result.plugins) ? result.plugins : []
                    root.installedPluginIds = root.available && Array.isArray(result.installedPluginIds)
                        ? result.installedPluginIds : root.installedPlugins.map(plugin => plugin.id)
                    root.pluginCatalog = Array.isArray(result.catalog) ? result.catalog : []
                    root.pluginDependenciesMap = result.dependencies && typeof result.dependencies === "object"
                        ? result.dependencies : ({})
                    root.runtimeTools = result.runtimeTools && typeof result.runtimeTools === "object"
                        ? result.runtimeTools : ({})
                    root.settingsEntries = root.available ? result.settings ?? ({}) : ({})
                    root.viewEntries = root.available ? result.views ?? ({}) : ({})
                    root.backendEntries = root.available ? result.backends ?? ({}) : ({})
                    root.scriptEntries = root.available ? result.scripts ?? ({}) : ({})
                    root.pluginMetadataAvailable = result.pluginMetadataAvailable === true
                } catch (_error) {
                    root.available = false; root.diagnostic = "invalid-package"; root.canRollback = false
                    root.packageLayout = ""; root.pluginsRoot = ""; root.pluginRoots = ({})
                    root.installedPlugins = []; root.installedPluginIds = []
                    root.settingsEntries = ({}); root.viewEntries = ({}); root.backendEntries = ({}); root.scriptEntries = ({})
                    root.pluginMetadataAvailable = false
                } finally {
                    root.initialProbeDone = true
                }
            }
        }
        onExited: {
            if (!root.initialProbeDone) {
                Qt.callLater(() => {
                    if (!probe.running && !root.initialProbeDone)
                        root.initialProbeDone = true
                })
            }
            if (root._queuedManagerCmd && !managerProcess.running) {
                Qt.callLater(() => {
                    if (!probe.running && root._queuedManagerCmd && !managerProcess.running) {
                        const cmd = root._queuedManagerCmd
                        root._queuedManagerCmd = null
                        managerProcess.command = cmd
                        managerProcess.running = true
                    }
                })
            }
        }
    }
    Timer {
        id: systemStatusFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (systemStatusProbe._exited && !systemStatusProbe._finalized) {
                systemStatusProbe._stdoutDone = true
                systemStatusProbe._maybeFinalize()
            }
        }
    }
    Process {
        id: systemStatusProbe
        command: ["/usr/bin/python3",
            Quickshell.shellPath("scripts/alis-intergration-manager.py"), "system-status",
            "--shell-root", Quickshell.shellPath("")]
        property bool _exited: false
        property int _exitCode: 0
        property bool _stdoutDone: false
        property bool _finalized: false
        onStarted: {
            _exited = false
            _exitCode = 0
            _stdoutDone = false
            _finalized = false
            systemStatusFlushTimer.stop()
        }
        stdout: StdioCollector {
            id: systemStatusOutput
            onStreamFinished: {
                systemStatusProbe._stdoutDone = true
                systemStatusProbe._maybeFinalize()
            }
        }
        onExited: (exitCode) => {
            _exited = true
            _exitCode = exitCode
            if (_stdoutDone)
                _maybeFinalize()
            else
                systemStatusFlushTimer.restart()
        }
        function _maybeFinalize(): void {
            if (!_exited || _finalized || !_stdoutDone)
                return
            _finalized = true
            systemStatusFlushTimer.stop()
            if (root.managerBusy) return
            try {
                const report = JSON.parse(String(systemStatusOutput.text ?? "").trim())
                if (_exitCode !== 0 || report.ok !== true) return
                root.systemProvisionerAvailable = report.systemProvisionerAvailable === true
                root.systemHelpersInstalled = report.systemHelpersInstalled === true
                root.gatewayPackageInstalled = report.gatewayPackageInstalled === true
                root.systemHelpersDiagnostic = String(report.systemHelpersDiagnostic ?? "unchecked")
                root.systemHelpersByPlugin = report.systemHelpersByPlugin && typeof report.systemHelpersByPlugin === "object"
                    ? report.systemHelpersByPlugin : ({})
                root.systemStatusLoaded = true
            } catch (_error) {
            }
        }
    }
    Timer {
        id: managerFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (managerProcess._exited && !managerProcess._finalized) {
                managerProcess._stdoutDone = true
                managerProcess._stderrDone = true
                managerProcess._maybeFinalize()
            }
        }
    }
    Process {
        id: managerProcess
        property bool _exited: false
        property int _exitCode: 0
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        onStarted: {
            _exited = false
            _exitCode = 0
            _stdoutDone = false
            _stderrDone = false
            _finalized = false
            managerFlushTimer.stop()
        }
        stdout: StdioCollector {
            id: managerOutput
            onStreamFinished: {
                managerProcess._stdoutDone = true
                managerProcess._maybeFinalize()
            }
        }
        stderr: StdioCollector {
            id: managerStderr
            onStreamFinished: {
                managerProcess._stderrDone = true
                managerProcess._maybeFinalize()
            }
        }
        onExited: (exitCode) => {
            _exited = true
            _exitCode = exitCode
            if (_stdoutDone && _stderrDone)
                _maybeFinalize()
            else
                managerFlushTimer.restart()
        }
        function _maybeFinalize(): void {
            if (!_exited || _finalized || !_stdoutDone || !_stderrDone)
                return
            _finalized = true
            managerFlushTimer.stop()
            const exitCode = _exitCode
            managerDeadline.stop()
            root.managerBusy = false
            try {
                const result = JSON.parse(String(managerOutput.text ?? "").trim())
                if (exitCode !== 0 || result.ok !== true) {
                    root.managerError = String(result.error ?? "Alis-Intergration operation failed")
                } else {
                    root.managerMessage = String(result.message ?? (
                        root.managerAction === "check"
                            ? (result.updateAvailable ? "An update is available" : "Already up to date")
                            : "Operation completed"))
                    if (root.managerAction === "check") {
                        root.latestSha = String(result.latestSha ?? "")
                        root.updateAvailable = result.updateAvailable === true
                    } else if (root.managerAction.startsWith("gateway-")) {
                        root.gatewayPackageInstalled = result.gatewayPackageInstalled === true
                        root.systemProvisionerAvailable = result.systemProvisionerAvailable === true
                        root.systemHelpersDiagnostic = String(result.systemHelpersDiagnostic ?? "unchecked")
                    } else if (root.managerAction.startsWith("helpers-")) {
                        root.systemHelpersInstalled = result.systemHelpersInstalled === true
                        root.systemProvisionerAvailable = result.systemProvisionerAvailable === true
                        if (result.systemHelpersByPlugin && typeof result.systemHelpersByPlugin === "object")
                            root.systemHelpersByPlugin = result.systemHelpersByPlugin
                        if (root.managerAction === "helpers-ensure")
                            root.gatewayPackageInstalled = result.gatewayPackageInstalled === true
                        root.systemHelpersDiagnostic = String(result.systemHelpersDiagnostic ?? "unknown")
                    } else {
                        root.updateAvailable = false
                        root.canRollback = result.canRollback === true
                        if (Array.isArray(result.installedPluginIds)) {
                            root.installedPluginIds = result.installedPluginIds
                            root.installedPlugins = root.installedPlugins.filter(p => result.installedPluginIds.includes(p.id))
                        }
                    }
                }
            } catch (_error) {
                root.managerError = String(managerStderr.text ?? "Could not read Alis-Intergration manager result").slice(0, 256)
            }
            root.authorizationPending = false
            root.managerPluginId = ""
            if (root._restoreEmbeddedSettings) {
                root._restoreEmbeddedSettings = false
                GlobalStates.settingsOverlayOpen = true
            }
            if (["install","install-base","install-all","remove","rollback","install-plugin","remove-plugin","helpers-install","helpers-remove",
                "helpers-ensure","gateway-install","gateway-remove"].includes(root.managerAction)) {
                Qt.callLater(root.refresh)
                if (exitCode === 0 && Config.isSettingsProcess) {
                    const shellRoot = Quickshell.shellPath("").replace(/\/+$/, "")
                    if (shellRoot.length > 0)
                        Quickshell.execDetached(["/usr/bin/qs", "-p", shellRoot, "ipc", "call", "integrations", "refresh"])
                }
            }
            Qt.callLater(root.refreshSystemStatus)
        }
    }
    Timer {
        id: managerDeadline
        interval: 390000
        repeat: false
        onTriggered: {
            root._queuedManagerCmd = null
            managerProcess.running = false
            root.managerBusy = false
            root.managerError = "Alis-Intergration package operation timed out"
            root.authorizationPending = false
            if (root._restoreEmbeddedSettings) {
                root._restoreEmbeddedSettings = false
                GlobalStates.settingsOverlayOpen = true
            }
            root.refresh()
            Qt.callLater(root.refreshSystemStatus)
        }
    }
    IpcHandler {
        target: "integrations"
        function refresh(): void {root.refresh()}
        function status(): string {return root.status()}
    }
    // API 1 compatibility: both targets address this single owner.
    IpcHandler {
        target: "alis-intergration"
        function refresh(): void {root.refresh()}
        function status(): string {return root.status()}
    }
    IpcHandler {
        target: "nexus"
        function toggle(): void { root._dispatchNexusIpc("toggle") }
        function open(): void { root._dispatchNexusIpc("open") }
        function openOverlay(): void { root._dispatchNexusIpc("openOverlay") }
        function openWindow(): void { root._dispatchNexusIpc("openWindow") }
        function close(): void { root._dispatchNexusIpc("close") }
        function quit(): void { root._dispatchNexusIpc("quit") }
        function daily(): void { root._dispatchNexusIpc("daily") }
        function openPath(absPath: string): void {
            const cleaned = String(absPath ?? "").trim()
            if (cleaned.length === 0) return
            if (root.nexus && typeof root.nexus.openExternalPath === "function") {
                root.nexus.openExternalPath(cleaned)
                return
            }
            if (root.nexus && typeof root.nexus.openNote === "function") {
                root.nexus.openNote(cleaned)
                return
            }
            root._enqueuePendingNexusOpenPath(cleaned)
            root._dispatchNexusIpc("openPath")
        }
    }
    IpcHandler {
        target: "alis-files"
        function toggle(): void { root._dispatchAlisFilesIpc("toggle") }
        function open(): void { root._dispatchAlisFilesIpc("open") }
        function openOverlay(): void { root._dispatchAlisFilesIpc("openOverlay") }
        function openWindow(): void { root._dispatchAlisFilesIpc("openWindow") }
        function ensureDaemon(): string {
            if (root.alisFiles) {
                root._dispatchAlisFilesIpc("ensureDaemon")
                return "ok"
            }
            const workerErrored = worker.status === Loader.Error || root.loadFailed
            if (!workerErrored && (!Config.ready || probe.running || root.alisFilesEnabled)) {
                root._dispatchAlisFilesIpc("ensureDaemon")
                return "ok"
            }
            return workerErrored ? "error: Alis Files failed to load" : "disabled"
        }
        function close(): void { root._dispatchAlisFilesIpc("close") }
        function openPath(absPath: string): void {
            const cleaned = String(absPath ?? "").trim()
            if (cleaned.length === 0) return
            if (root.alisFiles) {
                root.alisFiles.openExternalPath(cleaned)
                return
            }
            root._pendingAlisFilesOpenPath = cleaned
            root._dispatchAlisFilesIpc("openPath")
        }
        function revealPath(absPath: string): void {
            const cleaned = String(absPath ?? "").trim()
            if (cleaned.length === 0) return
            if (root.alisFiles && typeof root.alisFiles.revealPath === "function") {
                root.alisFiles.revealPath(cleaned)
                return
            }
            root._pendingAlisFilesOpenPath = cleaned
            root._dispatchAlisFilesIpc("revealPath")
        }
    }
    IpcHandler {
        target: "spaced-repetition"
        function toggle(): void { root._dispatchSpacedRepetitionIpc("toggle") }
        function open(): void { root._dispatchSpacedRepetitionIpc("open") }
        function openOverlay(): void { root._dispatchSpacedRepetitionIpc("openOverlay") }
        function openWindow(): void { root._dispatchSpacedRepetitionIpc("openWindow") }
        function close(): void { root._dispatchSpacedRepetitionIpc("close") }
        function quit(): void { root._dispatchSpacedRepetitionIpc("quit") }
    }
    IpcHandler {
        target: "local-music"
        function toggle(): void { root._dispatchLocalMusicIpc("toggle") }
        function open(): void { root._dispatchLocalMusicIpc("open") }
        function openOverlay(): void { root._dispatchLocalMusicIpc("openOverlay") }
        function openWindow(): void { root._dispatchLocalMusicIpc("openWindow") }
        function close(): void { root._dispatchLocalMusicIpc("close") }
        function quit(): void { root._dispatchLocalMusicIpc("quit") }
        function openFiles(filesJson: string): string {
            let parsed = []
            try {
                const raw = String(filesJson ?? "").trim()
                if (raw.length > 0) {
                    const arr = JSON.parse(raw)
                    if (Array.isArray(arr))
                        parsed = arr
                }
            } catch (_e) {
                return "error: invalid files json"
            }
            const workerErrored = worker.status === Loader.Error || root.loadFailed
            if (workerErrored || (Config.ready && !probe.running && !root.localMusicEnabled))
                return "error: Local Music plugin is disabled"
            root._pendingLocalMusicFiles = parsed
            root._dispatchLocalMusicIpc("openFiles")
            return "ok"
        }
    }
    IpcHandler {
        target: "exercises-tracker"
        function toggle(): void { root._dispatchExercisesTrackerIpc("toggle") }
        function open(): void { root._dispatchExercisesTrackerIpc("open") }
        function openOverlay(): void { root._dispatchExercisesTrackerIpc("openOverlay") }
        function openWindow(): void { root._dispatchExercisesTrackerIpc("openWindow") }
        function close(): void { root._dispatchExercisesTrackerIpc("close") }
        function quit(): void { root._dispatchExercisesTrackerIpc("quit") }
    }
    IpcHandler {
        target: "planner"
        function toggle(): void { root._dispatchPlannerIpc("toggle") }
        function open(): void { root._dispatchPlannerIpc("open") }
        function openOverlay(): void { root._dispatchPlannerIpc("openOverlay") }
        function openWindow(): void { root._dispatchPlannerIpc("openWindow") }
        function openWeek(): void { root._dispatchPlannerIpc("openWeek") }
        function openYear(): void { root._dispatchPlannerIpc("openYear") }
        function openDate(isoDate: string): void { root.openPlannerForDate(isoDate) }
        function close(): void { root._dispatchPlannerIpc("close") }
        function quit(): void { root._dispatchPlannerIpc("quit") }
    }
    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready)
                root._syncLegacyExercisesPrefs()
        }
    }
    // One-time read-only migration from legacy exercises-tracker/prefs.json into Alis Config (no external writes).
    FileView {
        id: exercisesPrefsFileView
        path: "file://" + root.exercisesTrackerPrefsPath
        preload: true
        watchChanges: false
        printErrors: false
        onLoaded: {
            try {
                const doc = JSON.parse(exercisesPrefsFileView.text() || "")
                if (doc && typeof doc.enabled === "boolean") {
                    root._explicitExercisesTrackerEnabled = doc.enabled
                    if (doc.migratedToConfig !== true) {
                        root._pendingLegacyPrefsSync = true
                        root._syncLegacyExercisesPrefs()
                    }
                }
            } catch (_e) {}
        }
        onLoadFailed: {}
    }
    Component.onCompleted: {
        root.refresh()
    }
}
