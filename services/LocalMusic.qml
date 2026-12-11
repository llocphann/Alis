pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common
import qs.modules.common.functions

// Thin host proxy delegating to the optional Alis-Intergration `local_music` plugin worker.
Singleton {
    id: root

    readonly property var _backend: AlisIntergration.localMusic ?? AlisIntergration.session?.localMusic ?? null
    readonly property bool pluginInstalled: AlisIntergration.isPluginInstalled("local_music")
    readonly property bool pluginReady: root._backend !== null
    readonly property bool enabled: AlisIntergration.localMusicEnabled && (Config.options?.dashboard?.music?.enable ?? true)
    readonly property bool mpdConnected: Boolean(root._backend?.mpdConnected ?? false)
    readonly property bool available: Boolean(root._backend?.available ?? false)

    readonly property string configuredLibraryFolder:
        String(Config.options?.sidebar?.music?.libraryFolder ?? "")
    readonly property string configuredHost:
        String(Config.options?.sidebar?.music?.mpdHost ?? "")
    readonly property int configuredPort:
        Number(Config.options?.sidebar?.music?.mpdPort ?? 6600)
    readonly property string mpdHost: root._backend
        ? String(root._backend.mpdHost ?? "127.0.0.1")
        : (root.configuredHost.length > 0
            ? root.configuredHost
            : ((Quickshell.env("MPD_HOST") ?? "").length > 0
                ? Quickshell.env("MPD_HOST") : "127.0.0.1"))
    readonly property int mpdPort: {
        if (root._backend)
            return Number(root._backend.mpdPort ?? 6600)
        const envPort = Number(Quickshell.env("MPD_PORT") ?? 0)
        if (root.configuredPort > 0)
            return root.configuredPort
        return envPort > 0 ? envPort : 6600
    }

    readonly property string detectedLibraryFolder: String(root._backend?.detectedLibraryFolder ?? "")
    readonly property string defaultLibraryFolder:
        FileUtils.trimFileProtocol(Directories.music)
    readonly property string libraryFolder: root._backend
        ? String(root._backend.libraryFolder ?? "")
        : (root.configuredLibraryFolder.length > 0
            ? root.configuredLibraryFolder
            : (root.detectedLibraryFolder.length > 0
                ? root.detectedLibraryFolder : root.defaultLibraryFolder))

    readonly property var mprisPlayer: MprisController.mpdPlayer
    readonly property bool mprisAvailable: root.mprisPlayer !== null

    readonly property bool scanning: Boolean(root._backend?.scanning ?? false)
    readonly property bool libraryLoaded: Boolean(root._backend?.libraryLoaded ?? false)
    readonly property string error: String(root._backend?.error ?? "")
    readonly property string mpdState: String(root._backend?.mpdState ?? "stop")

    readonly property var libraryTracks: root._backend?.libraryTracks ?? []
    readonly property var playlists: root._backend?.playlists ?? []
    readonly property var collections: root.playlists

    readonly property var activeQueue: root._backend?.activeQueue ?? []
    readonly property string activeQueueName: String(root._backend?.activeQueueName ?? "")
    readonly property int currentIndex: Number(root._backend?.currentIndex ?? -1)
    readonly property int currentQueueId: Number(root._backend?.currentQueueId ?? -1)
    readonly property int resumeIndex: Number(root._backend?.resumeIndex ?? -1)
    readonly property string currentPath: String(root._backend?.currentPath ?? "")
    readonly property string currentUri: String(root._backend?.currentUri ?? "")
    readonly property string currentTitle: String(root._backend?.currentTitle ?? "")
    readonly property string currentArtist: String(root._backend?.currentArtist ?? "")
    readonly property string currentAlbum: String(root._backend?.currentAlbum ?? "")
    readonly property string currentArt: String(root._backend?.currentArt ?? "")
    readonly property real currentDuration: Number(root._backend?.currentDuration ?? 0)
    readonly property real currentPosition: Number(root._backend?.currentPosition ?? 0)
    readonly property real lyricsPosition: Number(root._backend?.lyricsPosition ?? 0)
    readonly property real volume: Number(root._backend?.volume ?? 1)
    readonly property bool shuffleMode: Boolean(root._backend?.shuffleMode ?? false)
    readonly property int repeatMode: Number(root._backend?.repeatMode ?? 0)
    readonly property int nextQueueIndex: Number(root._backend?.nextQueueIndex ?? -1)

    readonly property var localLyricsLines: root._backend?.localLyricsLines ?? []
    readonly property string localLyricsStatus: String(root._backend?.localLyricsStatus ?? "idle")
    readonly property string localLyricsPath: String(root._backend?.localLyricsPath ?? "")
    readonly property bool localLyricsSynced: Boolean(root._backend?.localLyricsSynced ?? false)
    readonly property bool hasLocalLyrics: (root.localLyricsLines?.length ?? 0) > 0
    readonly property int localLyricsActiveIndex: Number(root._backend?.localLyricsActiveIndex ?? -1)

    readonly property bool playing: Boolean(root._backend?.playing ?? false)
    readonly property bool paused: !root.playing
    readonly property bool hasQueue: (root.activeQueue?.length ?? 0) > 0
    readonly property bool hasCurrentTrack: Boolean(root._backend?.hasCurrentTrack ?? false)
    readonly property bool canGoPrevious: Boolean(root._backend?.canGoPrevious ?? false)
    readonly property bool canGoNext: Boolean(root._backend?.canGoNext ?? false)
    readonly property int sleepTimerRemainingSec: Number(root._backend?.sleepTimerRemainingSec ?? 0)
    readonly property bool sleepTimerActive: Boolean(root._backend?.sleepTimerActive ?? false)
    property bool lyricsUiVisible: true

    property var _pendingExternalFiles: []

    onLyricsUiVisibleChanged: {
        if (root._backend && root._backend.lyricsUiVisible !== undefined)
            root._backend.lyricsUiVisible = root.lyricsUiVisible
    }

    on_BackendChanged: {
        if (root._backend && root._backend.lyricsUiVisible !== undefined)
            root._backend.lyricsUiVisible = root.lyricsUiVisible
        if (root._backend && root._pendingExternalFiles.length > 0) {
            const pending = root._pendingExternalFiles
            root._pendingExternalFiles = []
            root._backend.openExternalFiles(pending)
        }
    }

    Connections {
        target: AlisIntergration
        function onLocalMusicEnabledChanged(): void {
            if (!AlisIntergration.localMusicEnabled)
                root._pendingExternalFiles = []
        }
    }

    function mprisMatchesCurrentTrack(): bool {
        return root._backend ? Boolean(root._backend.mprisMatchesCurrentTrack()) : false
    }

    function openExternalFiles(files): string {
        if (!AlisIntergration.localMusicEnabled)
            return "error: Local Music plugin is not installed or enabled"
        if (!(Config.options?.dashboard?.music?.enable ?? true))
            return "error: Local Music is unavailable"
        if (!Array.isArray(files))
            return "error: expected audio paths"
        if (root._backend)
            return root._backend.openExternalFiles(files)
        AlisIntergration.demandLocalMusic()
        if (files.length === 0)
            return "ok"
        root._pendingExternalFiles = root._pendingExternalFiles.concat(files)
        return "ok: queued audio paths"
    }

    function seek(seconds: real): void {
        if (root._backend) {
            root._backend.seek(seconds)
            return
        }
        const player = MprisController.mpdPlayer
        if (player && (player.canSeek ?? false) && (player.positionSupported ?? true))
            player.position = Math.max(0, Number(seconds) || 0)
    }

    function setLibraryFolder(path: string): void {
        if (root._backend) {
            root._backend.setLibraryFolder(path)
            return
        }
        const normalized = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        Config.setNestedValue("sidebar.music.libraryFolder", normalized)
    }

    function rescan(): void {
        if (root._backend)
            root._backend.rescan()
    }

    function ensureLibraryLoaded(): void {
        if (typeof AlisIntergration.demandLocalMusic === "function")
            AlisIntergration.demandLocalMusic()
        if (root._backend && typeof root._backend.ensureLibraryLoaded === "function")
            root._backend.ensureLibraryLoaded()
        else if (root._backend)
            root._backend.rescan()
    }

    function refreshStatus(): void {
        if (root._backend)
            root._backend.refreshStatus()
    }

    function updateDatabase(): void {
        if (root._backend)
            root._backend.updateDatabase()
    }

    function refreshLocalLyrics(): void {
        if (root._backend)
            root._backend.refreshLocalLyrics()
    }

    function playLibrary(index: int): void {
        if (root._backend)
            root._backend.playLibrary(index)
    }

    function playCollection(collection, index = 0): void {
        if (root._backend)
            root._backend.playCollection(collection, index)
    }

    function playPath(path: string): void {
        if (root._backend)
            root._backend.playPath(path)
    }

    function playQueue(queue, index = 0, name = ""): void {
        if (root._backend)
            root._backend.playQueue(queue, index, name)
    }

    function enqueueTrack(track, playNow = true): void {
        if (root._backend)
            root._backend.enqueueTrack(track, playNow)
    }

    function enqueueTracks(tracks): void {
        if (root._backend)
            root._backend.enqueueTracks(tracks)
    }

    function createPlaylist(name: string, tracks): void {
        if (root._backend)
            root._backend.createPlaylist(name, tracks)
    }

    function addTracksToPlaylist(name: string, tracks): void {
        if (root._backend)
            root._backend.addTracksToPlaylist(name, tracks)
    }

    function togglePlaying(): void {
        if (root._backend)
            root._backend.togglePlaying()
    }

    function next(): void {
        if (root._backend)
            root._backend.next()
    }

    function previous(): void {
        if (root._backend)
            root._backend.previous()
    }

    function jumpTo(index: int): void {
        if (root._backend)
            root._backend.jumpTo(index)
    }

    function removeQueueTrack(index: int): void {
        if (root._backend)
            root._backend.removeQueueTrack(index)
    }

    function clearQueue(): void {
        if (root._backend)
            root._backend.clearQueue()
    }

    function setVolume(value: real): void {
        if (root._backend)
            root._backend.setVolume(value)
    }

    function toggleShuffle(): void {
        if (root._backend)
            root._backend.toggleShuffle()
    }

    function setRepeatMode(mode: int): void {
        if (root._backend)
            root._backend.setRepeatMode(mode)
    }

    function cycleRepeatMode(): void {
        if (root._backend)
            root._backend.cycleRepeatMode()
    }

    function stop(): void {
        if (root._backend)
            root._backend.stop()
    }

    function startSleepTimer(minutes: int): void {
        if (root._backend && typeof root._backend.startSleepTimer === "function")
            root._backend.startSleepTimer(minutes)
    }

    function cancelSleepTimer(): void {
        if (root._backend && typeof root._backend.cancelSleepTimer === "function")
            root._backend.cancelSleepTimer()
    }
}
