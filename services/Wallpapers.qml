pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.models
import qs.modules.common.functions
import qs.services
import QtQuick
import Qt.labs.folderlistmodel
import Quickshell
import Quickshell.Io
import "root:"
import "root:modules/common/functions/md5.js" as MD5
import "WallpaperGradingRandomizer.js" as GradingRandomizer

Singleton {
    id: root

    signal wallpaperBlurTransitionRequested(var targetMonitors, int durationMs)
    signal wallpaperThemingHandled(string path)
    signal prepareWallpaperTransition(string fromPath, string toPath, string monitorName)

    readonly property bool _debugWallpaperUrls: (Quickshell.env("ALIS_DEBUG_WALLPAPER_URLS") ?? "") === "1"

    // Suppression flag: prevents ThemeService from firing a duplicate
    // switchwall.sh run while a direct apply() is already in progress.
    property bool _applyInProgress: false
    property string _queuedApplyPath: ""
    property bool _queuedApplyDarkMode: Appearance.m3colors.darkmode
    property bool _queuedApplyNoSwitch: false
    property bool _queuedApplyIncludeGrading: true
    // Keep the expensive wallpaper/color generation away from the Liquid
    // render handoff. The latest global selection wins until the compositor
    // has finished painting it; a deadline covers hidden/instant surfaces.
    property string _pendingLiquidThemePath: ""
    property bool _pendingLiquidThemeDarkMode: false
    readonly property string backendProvider: AwwwBackend.provider
    readonly property bool awwwBackendEnabled: AwwwBackend.enabled

    // Single gate for all animated wallpaper surfaces (background, backdrops, lock):
    // freeze video/GIF playback while discharging to save power.
    readonly property bool batteryPauseActive: (Config.options?.background?.pauseAnimationOnBattery ?? true) && Battery.onBattery

    // ─── Transient wallpaper preview ───
    // Single entry point for pickers that show a wallpaper before it is applied.
    // Browsing updates shell colors transiently without writing Config or
    // applying colors to external applications.
    //
    // Which engine is visible depends on the file and the configuration: awww
    // paints static images, while the internal Video/AnimatedImage/crossfader
    // paints videos, GIFs, and everything else whenever awww is disabled,
    // unavailable, or displaced by dynamic parallax. Rather than guess the
    // owner, the preview is published to both — the visible one shows it and
    // the other is a no-op. Crucially this only supplies a path; it never
    // suppresses externalMainWallpaperEligible, so the engine that renders
    // while browsing is the same one that renders after applying.
    property string internalPreviewPath: ""
    property string internalPreviewMonitor: ""
    readonly property bool internalPreviewActive: internalPreviewPath.length > 0
    property var activeTransitionMeta: ({
        source: "",
        type: "",
        direction: "right",
        originX: 0.5,
        originY: 0.5,
        angleRad: 0.0,
        wallfxActive: false,
        wallfxMode: 0,
        durationMs: 800,
        seq: 0
    })

    function publishTransitionMeta(meta): void {
        if (!meta || typeof meta !== "object")
            return
        root.activeTransitionMeta = Object.assign({}, root.activeTransitionMeta, meta, {
            seq: (root.activeTransitionMeta?.seq ?? 0) + 1
        })
    }

    function previewThumbnailFor(path: string): string {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!normalizedPath)
            return ""
        const lower = normalizedPath.toLowerCase()
        if (root.isVideoFile(normalizedPath) || lower.endsWith(".gif"))
            return root._videoThumbDir + "/" + MD5.hash(normalizedPath) + ".jpg"
        return root.getExpectedThumbnailPath(normalizedPath, "large")
    }

    function previewWallpaper(path: string, monitorName = ""): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!normalizedPath) {
            root.cancelWallpaperPreview()
            return
        }

        root.internalPreviewMonitor = String(monitorName ?? "")
        root.internalPreviewPath = normalizedPath
        MaterialThemeLoader.previewWallpaperColors(normalizedPath,
            root.previewThumbnailFor(normalizedPath),
            root._shouldDeferThemeForLiquid(normalizedPath))
        // When Abyss DesktopEditStage owns the shrunk Change Wallpaper preview,
        // Background.qml's WallpaperCrossfader renders the live transition inside
        // the Desktop Stage; avoid driving a hidden 4K awww transition underneath.
        const stageOwnsPreview = (Config.options?.panelFamily === "abyss")
            && DesktopEditStage.wallpaperStageEnabled
            && (GlobalStates.wallpaperLauncherOpen || GlobalStates.desktopEditMode)
        if (!stageOwnsPreview)
            AwwwBackend.previewImage(normalizedPath, monitorName)
    }

    // Restore whatever the config says without repainting through a different
    // engine. Called from every launcher exit path that is not an apply.
    function cancelWallpaperPreview(): void {
        root._clearInternalPreview()
        MaterialThemeLoader.cancelColorPreview()
        AwwwBackend.cancelPreview()
    }

    // The caller is about to apply for real; that apply repaints on its own.
    function clearWallpaperPreview(): void {
        root._clearInternalPreview()
        MaterialThemeLoader.cancelColorPreview()
        AwwwBackend.clearPreview()
    }

    function commitWallpaperPreview(path = ""): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        root._clearInternalPreview()
        MaterialThemeLoader.commitColorPreview(normalizedPath)
        AwwwBackend.clearPreview()
    }

    function _clearInternalPreview(): void {
        root.internalPreviewPath = ""
        root.internalPreviewMonitor = ""
    }

    function internalPreviewFor(monitorName: string, fallbackPath: string): string {
        if (!root.internalPreviewActive)
            return fallbackPath
        if (root.internalPreviewMonitor
                && root.internalPreviewMonitor !== String(monitorName ?? ""))
            return fallbackPath
        return root.internalPreviewPath
    }

    // Wallpaper path resolution for backdrop
    readonly property bool useBackdropWallpaper:
        (Config.options?.background?.backdrop?.enable ?? false) && (Config.options?.background?.backdrop?.hideWallpaper ?? false)
    readonly property bool backdropOnlyShadowOverrideWanted: Config.ready && CompositorService.isNiri && useBackdropWallpaper
    property bool _backdropShadowSyncQueued: false

    function _scheduleBackdropShadowSync(): void {
        if (!Config.ready || !CompositorService.isNiri)
            return
        backdropShadowSyncTimer.restart()
    }

    onBackdropOnlyShadowOverrideWantedChanged: root._scheduleBackdropShadowSync()

    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready)
                root._scheduleBackdropShadowSync()
        }
    }

    Timer {
        id: backdropShadowSyncTimer
        interval: 80
        repeat: false
        onTriggered: {
            if (backdropShadowSyncProcess.running) {
                root._backdropShadowSyncQueued = true
                return
            }
            backdropShadowSyncProcess.command = [
                Quickshell.shellPath("scripts/native-dispatch"),
                "niri",
                "sync-backdrop-overview-shadow",
                root.backdropOnlyShadowOverrideWanted ? "on" : "off"
            ]
            backdropShadowSyncProcess.running = true
        }
    }

    Process {
        id: backdropShadowSyncProcess
        onExited: (exitCode) => {
            if (exitCode !== 0)
                console.warn("Wallpapers: failed to sync Niri backdrop overview shadow")
            if (root._backdropShadowSyncQueued) {
                root._backdropShadowSyncQueued = false
                backdropShadowSyncTimer.restart()
            }
        }
    }

    // Resolve the "main" wallpaper path — multi-monitor aware
    // When multi-monitor is enabled, uses the focused monitor's wallpaper
    // so Aurora blur/glass on all panels matches what's actually on screen.
    readonly property string _resolvedMainWallpaperPath: {
        if (WallpaperListener.multiMonitorEnabled) {
            const focused = WallpaperListener.getFocusedMonitor()
            if (focused) {
                const data = WallpaperListener.effectivePerMonitor[focused]
                if (data && data.path) return data.path
            }
        }
        return Config.options?.background?.wallpaperPath ?? ""
    }

    readonly property bool useBackdropForColors: Config.options?.appearance?.wallpaperTheming?.useBackdropForColors ?? false

    function currentThemingWallpaperPath(monitorName = ""): string {
        const targetMonitor = monitorName || (WallpaperListener.multiMonitorEnabled ? WallpaperListener.getFocusedMonitor() : "")
        const mainPath = currentMainWallpaperPath(targetMonitor)

        if (root.useBackdropWallpaper || root.useBackdropForColors) {
            const iiBackdrop = Config.options?.background?.backdrop ?? {}
            if (iiBackdrop.useMainWallpaper ?? true)
                return mainPath
            if (WallpaperListener.multiMonitorEnabled && targetMonitor) {
                const monitorData = WallpaperListener.effectivePerMonitor[targetMonitor] ?? null
                if (monitorData && monitorData.backdropPath)
                    return monitorData.backdropPath
            }
            return iiBackdrop.wallpaperPath || mainPath
        }

        return mainPath
    }

    readonly property string effectiveWallpaperPath: {
        return root.currentThemingWallpaperPath()
    }

    readonly property string effectiveWallpaperUrl: {
        const path = root.effectiveWallpaperPath
        if (!path || path.length === 0) return ""
        // For videos, return image-safe URL (all consumers are Image/ColorQuantizer)
        if (root.isVideoFile(path)) {
            const _dep = root.videoFirstFrames // reactive binding
            const ff = root.videoFirstFrames[path]
            // Cache-bust so Image(cache:true) surfaces reload when the first frame appears.
            if (ff) return (ff.startsWith("file://") ? ff : "file://" + ff) + "?ff=1"
            const expected = root._videoThumbDir + "/" + MD5.hash(path) + ".jpg"
            Qt.callLater(() => root.ensureVideoFirstFrame(path))
            return "file://" + expected + "?ff=0"
        }
        return path.startsWith("file://") ? path : ("file://" + path)
    }

    onEffectiveWallpaperUrlChanged: {
        if (root._debugWallpaperUrls) {
            console.log("[Wallpapers] effectiveWallpaperPath=", root.effectiveWallpaperPath)
            console.log("[Wallpapers] effectiveWallpaperUrl=", root.effectiveWallpaperUrl)
        }
        // Schedule a deferred GC pass to reclaim orphaned pixmaps/textures
        // from the previous wallpaper.  The delay gives the scene graph one
        // frame to drop references before we collect.
        _gcTimer.restart()
    }

    Timer {
        id: _gcTimer
        interval: 2000
        onTriggered: gc()
    }

    // ── Video first-frame system ──────────────────────────────────────────
    // Generates and caches first-frame JPGs for video wallpapers
    readonly property string _videoThumbDir: {
        const xdgCache = Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")
        return xdgCache + "/quickshell/video_thumbnails"
    }

    property var videoFirstFrames: ({})

    function isVideoFile(path: string): bool {
        if (!path) return false
        const lp = path.toLowerCase()
        return lp.endsWith(".mp4") || lp.endsWith(".webm") || lp.endsWith(".mkv") || lp.endsWith(".avi") || lp.endsWith(".mov")
    }

    function getVideoFirstFramePath(videoPath: string): string {
        if (!videoPath) return ""
        return root.videoFirstFrames[videoPath] ?? ""
    }

    property var _ffPending: ({})

    function ensureVideoFirstFrame(videoPath: string) {
        if (!videoPath || !isVideoFile(videoPath)) return
        if (root.videoFirstFrames[videoPath]) return
        if (root._ffPending[videoPath]) return

        // Check config thumbnailPath (global wallpaper match)
        const configWp = Config.options?.background?.wallpaperPath ?? ""
        const configThumb = Config.options?.background?.thumbnailPath ?? ""
        if (configWp === videoPath && configThumb) {
            const expected = root._videoThumbDir + "/" + MD5.hash(videoPath) + ".jpg"
            const thumbPath = FileUtils.trimFileProtocol(configThumb)
            if (thumbPath === expected) {
                _cacheFirstFrame(videoPath, expected)
                return
            }
        }

        // Queue async check → generate (with dedup)
        root._ffPending[videoPath] = true
        // Use md5 hash of full path to match switchwall.sh and avoid basename collisions
        const hash = MD5.hash(videoPath)
        const expectedPath = root._videoThumbDir + "/" + hash + ".jpg"
        root._ffQueue.push({ videoPath: videoPath, outputPath: expectedPath })
        if (!_ffCheckProc.running && !_ffGenProc.running) _processNextFF()
    }

    function _cacheFirstFrame(videoPath: string, imagePath: string) {
        const copy = Object.assign({}, root.videoFirstFrames)
        copy[videoPath] = imagePath
        root.videoFirstFrames = copy

        if (root._debugWallpaperUrls) {
            console.log("[Wallpapers] Cached first-frame:", videoPath, "->", imagePath)
        }
    }

    property var _ffQueue: []

    function _processNextFF() {
        if (root._ffQueue.length === 0) return
        const item = root._ffQueue.shift()
        _ffCheckProc._videoPath = item.videoPath
        _ffCheckProc._outputPath = item.outputPath
        _ffCheckProc.command = ["test", "-f", item.outputPath]
        _ffCheckProc.running = true
    }

    Process {
        id: _ffCheckProc
        property string _videoPath
        property string _outputPath
        onExited: (exitCode) => {
            if (exitCode === 0) {
                delete root._ffPending[_ffCheckProc._videoPath]
                root._cacheFirstFrame(_ffCheckProc._videoPath, _ffCheckProc._outputPath)
                root._processNextFF()
            } else {
                _ffGenProc._videoPath = _ffCheckProc._videoPath
                _ffGenProc._outputPath = _ffCheckProc._outputPath
                _ffGenProc.command = ["bash", "-c",
                    // Wallpaper loops usually fade in from black, so frame 0 gives
                    // this file a nearly black palette — and this frame is what the
                    // theming pipeline quantizes. Pick a representative frame.
                    'mkdir -p "$1" && nice -n 19 ffmpeg -y -threads 1 -i "$2" -threads 1 -vf "thumbnail=n=100" -frames:v 1 -update 1 -q:v 2 "$3" || nice -n 19 ffmpeg -y -threads 1 -i "$2" -threads 1 -vframes 1 -update 1 -q:v 2 "$3"',
                    "_",
                    root._videoThumbDir,
                    _ffCheckProc._videoPath,
                    _ffCheckProc._outputPath]
                _ffGenProc.running = true
            }
        }
    }

    Process {
        id: _ffGenProc
        property string _videoPath
        property string _outputPath
        onExited: (exitCode) => {
            delete root._ffPending[_ffGenProc._videoPath]
            if (exitCode === 0) {
                root._cacheFirstFrame(_ffGenProc._videoPath, _ffGenProc._outputPath)
            }
            root._processNextFF()
        }
    }
    // ── Shared cached image dimensions & canonical Tile sizing ────────────
    property var wallpaperDimensions: ({})
    property var _wallpaperDimKeys: []
    property int wallpaperDimensionsRevision: 0
    property var _dimPending: ({})
    property var _dimQueue: []

    function wallpaperDimensionsFor(path: string): var {
        void root.wallpaperDimensionsRevision
        const clean = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        if (!clean)
            return null
        return root.wallpaperDimensions[clean] ?? null
    }

    function ensureWallpaperDimensions(path: string): void {
        const clean = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        if (!clean || root.isVideoFile(clean))
            return
        if (root.wallpaperDimensions[clean] || root._dimPending[clean])
            return
        root._dimPending[clean] = true
        root._dimQueue.push(clean)
        if (!_dimIdentifyProc.running)
            root._processNextDimIdentify()
    }

    function _cacheWallpaperDimensions(path: string, w: int, h: int): void {
        if (!path || w <= 0 || h <= 0)
            return
        const map = Object.assign({}, root.wallpaperDimensions ?? ({}))
        const keys = (root._wallpaperDimKeys ?? []).filter(k => k !== path)
        map[path] = { width: w, height: h }
        keys.push(path)
        while (keys.length > 96) {
            const oldest = keys.shift()
            delete map[oldest]
        }
        root._wallpaperDimKeys = keys
        root.wallpaperDimensions = map
        root.wallpaperDimensionsRevision++
    }

    function _processNextDimIdentify(): void {
        if (root._dimQueue.length === 0)
            return
        const nextPath = root._dimQueue.shift()
        _dimIdentifyProc._targetPath = nextPath
        _dimIdentifyProc.command = [Quickshell.shellPath("scripts/native-dispatch"), "image", "identify", nextPath]
        _dimIdentifyProc.running = true
    }

    Process {
        id: _dimIdentifyProc
        property string _targetPath: ""
        stdout: StdioCollector {
            onStreamFinished: {
                const req = _dimIdentifyProc._targetPath
                delete root._dimPending[req]
                const parts = String(text ?? "").trim().split(/\s+/).filter(Boolean)
                const w = Number(parts[0])
                const h = Number(parts[1])
                if (Number.isFinite(w) && Number.isFinite(h) && w > 0 && h > 0)
                    root._cacheWallpaperDimensions(req, Math.round(w), Math.round(h))
            }
        }
        onExited: () => {
            if (_dimIdentifyProc._targetPath)
                delete root._dimPending[_dimIdentifyProc._targetPath]
            root._processNextDimIdentify()
        }
    }

    function tileSourceSizeFor(natW: real, natH: real, surfaceW: real, surfaceH: real, nativeUnscaledAllowed = true): size {
        const sw = Math.max(1, Number(surfaceW) || 1920)
        const sh = Math.max(1, Number(surfaceH) || 1080)
        const maxW = Math.max(1, Math.round(sw * 0.4))
        const maxH = Math.max(1, Math.round(sh * 0.4))
        const nw = Number(natW) || 0
        const nh = Number(natH) || 0
        if (nw <= 0 || nh <= 0)
            return Qt.size(maxW, maxH)
        if (nw <= maxW && nh <= maxH)
            return nativeUnscaledAllowed ? Qt.size(0, 0) : Qt.size(Math.max(1, Math.round(nw)), Math.max(1, Math.round(nh)))
        const s = Math.min(maxW / nw, maxH / nh)
        return Qt.size(Math.max(1, Math.round(nw * s)), Math.max(1, Math.round(nh * s)))
    }

    // ── End video first-frame system ──────────────────────────────────────

    property string thumbgenScriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/thumbnails/thumbgen-venv.sh`
    property string generateThumbnailsMagickScriptPath: `${FileUtils.trimFileProtocol(Directories.scriptPath)}/thumbnails/generate-thumbnails-magick.sh`

    // Calculate standard Freedesktop thumbnail path
    // size: "normal" (128), "large" (256), "x-large" (512), "xx-large" (1024)
    function getExpectedThumbnailPath(filePath: string, size = "large"): string {
        if (!filePath) return ""
        // Ensure path is absolute and clean
        let cleanPath = FileUtils.trimFileProtocol(filePath)
        if (!cleanPath.startsWith("/")) cleanPath = Quickshell.env("PWD") + "/" + cleanPath

        // Encode URI path segments (similar to python urllib.parse.quote(p, safe=""))
        // JS encodeURIComponent encodes everything except A-Za-z0-9-_.!~*'()
        // We need to match Python's behavior for strict path encoding
        const parts = cleanPath.split("/")
        for (let i = 0; i < parts.length; i++) {
            const p = parts[i]
            // Manual encoding for characters that encodeURIComponent misses or handles differently if needed
            // But standard encodeURIComponent is usually close enough for file paths
            parts[i] = encodeURIComponent(p).replace(/[!'()*]/g, function(c) {
                return '%' + c.charCodeAt(0).toString(16);
            });
        }
        const url = "file://" + parts.join("/")

        const md5Hash = MD5.hash(url)
        const cacheDir = Directories.genericCachePath + "/thumbnails/" + size
        return cacheDir + "/" + md5Hash + ".png"
    }

    property alias directory: folderModel.folder
    readonly property string effectiveDirectory: FileUtils.trimFileProtocol(folderModel.folder.toString())
    property url defaultFolder: Qt.resolvedUrl(Directories.wallpapersPath)
    property alias folderModel: folderModel
    property bool _folderModelTransitioning: false
    readonly property bool folderModelReady: !root._folderModelTransitioning
        && folderModel.status === FolderListModel.Ready
    property string searchQuery: ""
    readonly property list<string> extensions: ["jpg", "jpeg", "png", "webp", "avif", "bmp", "svg", "gif", "mp4", "webm", "mkv", "avi", "mov"]
    property list<string> wallpapers: []
    property int _wallpaperCacheIndex: 0
    property var _wallpaperCacheBuilder: []
    property int _wallpaperCacheBatchesSincePublish: 0
    readonly property bool thumbnailGenerationRunning: thumbgenProc.running
    property real thumbnailGenerationProgress: 0
    property var _knownThumbnailOutputs: ({})
    property int _knownThumbnailCount: 0
    property bool _knownThumbnailsPreloaded: false
    property int _knownThumbnailsGeneration: 0
    readonly property int _maxClosedKnownThumbnails: 512
    readonly property bool _wallpaperPickerOpen: Boolean(GlobalStates.wallpaperLauncherOpen || GlobalStates.wallpaperSelectorOpen || GlobalStates.desktopEditMode)
    readonly property var _libraryScanCache: ({ order: [], entries: {} })

    function getCachedLibraryScan(signature: string): var {
        const sig = String(signature ?? "")
        if (!sig)
            return null
        return root._libraryScanCache.entries[sig] ?? null
    }

    function setCachedLibraryScan(signature: string, payload): void {
        const sig = String(signature ?? "")
        if (!sig || !payload)
            return
        const cache = root._libraryScanCache
        if (!cache.entries[sig]) {
            cache.order.push(sig)
            while (cache.order.length > 4) {
                const oldest = cache.order.shift()
                delete cache.entries[oldest]
            }
        }
        cache.entries[sig] = payload
    }

    readonly property var _colorTagsCache: ({ order: [], entries: {} })

    function getCachedColorTags(signature: string): var {
        const sig = String(signature ?? "")
        if (!sig)
            return null
        return root._colorTagsCache.entries[sig] ?? null
    }

    function setCachedColorTags(signature: string, tags): void {
        const sig = String(signature ?? "")
        if (!sig || !tags || typeof tags !== "object")
            return
        const cache = root._colorTagsCache
        if (!cache.entries[sig]) {
            cache.order.push(sig)
            while (cache.order.length > 4) {
                const oldest = cache.order.shift()
                delete cache.entries[oldest]
            }
        }
        cache.entries[sig] = tags
    }

    signal changed()
    signal folderChanged()
    signal thumbnailGenerated(directory: string)
    signal thumbnailGeneratedFile(filePath: string)

    function clearKnownThumbnails(): void {
        root._knownThumbnailsGeneration++
        if (!root._knownThumbnailsPreloaded && root._knownThumbnailCount === 0)
            return
        root._knownThumbnailOutputs = ({})
        root._knownThumbnailCount = 0
        root._knownThumbnailsPreloaded = false
        MemoryPressureService.requestIdleGc()
    }

    function preloadKnownThumbnails(): void {
        if (root._knownThumbnailsPreloaded || _preloadThumbnailsProc.running)
            return
        const cacheRoot = FileUtils.trimFileProtocol(String(Directories.genericCache ?? "")) + "/thumbnails"
        if (!cacheRoot || cacheRoot === "/thumbnails")
            return
        _preloadThumbnailsProc._generation = root._knownThumbnailsGeneration
        _preloadThumbnailsProc.command = ["/usr/bin/find", cacheRoot, "-type", "f", "-name", "*.png", "-print"]
        _preloadThumbnailsProc.running = true
    }

    Timer {
        id: _preloadThumbnailsBootTimer
        interval: 100
        running: false
        repeat: false
        onTriggered: root.preloadKnownThumbnails()
    }

    Timer {
        id: _preloadThumbnailsDeferTimer
        interval: 300
        running: false
        repeat: false
        onTriggered: {
            if (root._wallpaperPickerOpen && !root._knownThumbnailsPreloaded)
                root.preloadKnownThumbnails()
        }
    }

    Timer {
        id: _knownThumbnailsEvictTimer
        interval: ((Config.options?.performance?.keepPanelsWarm ?? false)
            && PowerProfileBridge.profileName !== "power-saver"
            && !(Config.options?.performance?.lowPower ?? false)) ? 300000 : 30000
        running: false
        repeat: false
        onTriggered: {
            if (!root._wallpaperPickerOpen)
                root.clearKnownThumbnails()
        }
    }

    Connections {
        target: GlobalStates
        function onWallpaperLauncherOpenChanged(): void {
            if (GlobalStates.wallpaperLauncherOpen) {
                _knownThumbnailsEvictTimer.stop()
                if (!root._knownThumbnailsPreloaded)
                    _preloadThumbnailsDeferTimer.restart()
            } else if (!root._wallpaperPickerOpen) {
                _preloadThumbnailsDeferTimer.stop()
                if (root._knownThumbnailsPreloaded || root._knownThumbnailCount > root._maxClosedKnownThumbnails)
                    _knownThumbnailsEvictTimer.restart()
            }
        }
        function onWallpaperSelectorOpenChanged(): void {
            if (GlobalStates.wallpaperSelectorOpen) {
                _knownThumbnailsEvictTimer.stop()
                if (!root._knownThumbnailsPreloaded)
                    root.preloadKnownThumbnails()
            } else if (!root._wallpaperPickerOpen && (root._knownThumbnailsPreloaded || root._knownThumbnailCount > root._maxClosedKnownThumbnails)) {
                _knownThumbnailsEvictTimer.restart()
            }
        }
        function onDesktopEditModeChanged(): void {
            if (GlobalStates.desktopEditMode) {
                _knownThumbnailsEvictTimer.stop()
                if (!root._knownThumbnailsPreloaded)
                    _preloadThumbnailsDeferTimer.restart()
            } else if (!root._wallpaperPickerOpen) {
                _preloadThumbnailsDeferTimer.stop()
                if (root._knownThumbnailsPreloaded || root._knownThumbnailCount > root._maxClosedKnownThumbnails)
                    _knownThumbnailsEvictTimer.restart()
            }
        }
    }

    Connections {
        target: MemoryPressureService
        function onPressureExceeded(): void {
            if (!root._wallpaperPickerOpen)
                root.clearKnownThumbnails()
        }
    }

    Process {
        id: _preloadThumbnailsProc
        property int _generation: 0
        stdout: StdioCollector {
            onStreamFinished: {
                if (_preloadThumbnailsProc._generation !== root._knownThumbnailsGeneration)
                    return
                const map = Object.assign({}, root._knownThumbnailOutputs ?? {})
                let count = root._knownThumbnailCount
                for (const rawLine of String(text ?? "").split("\n")) {
                    const clean = rawLine.trim()
                    if (clean.length > 0 && !map[clean]) {
                        map[clean] = true
                        count++
                    }
                }
                root._knownThumbnailOutputs = map
                root._knownThumbnailCount = count
                root._knownThumbnailsPreloaded = true
                if (!root._wallpaperPickerOpen)
                    _knownThumbnailsEvictTimer.restart()
            }
        }
    }

    function hasKnownThumbnail(outputPath: string): bool {
        const normalizedPath = FileUtils.trimFileProtocol(String(outputPath ?? ""))
        return normalizedPath.length > 0 && !!root._knownThumbnailOutputs[normalizedPath]
    }

    function rememberThumbnail(outputPath: string): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(outputPath ?? ""))
        if (!normalizedPath || root._knownThumbnailOutputs[normalizedPath]) return
        if (!root._wallpaperPickerOpen && root._knownThumbnailCount >= root._maxClosedKnownThumbnails) {
            root._knownThumbnailOutputs = ({})
            root._knownThumbnailCount = 0
            root._knownThumbnailsPreloaded = false
        }
        root._knownThumbnailOutputs[normalizedPath] = true
        root._knownThumbnailCount++
    }

    function forgetThumbnail(outputPath: string): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(outputPath ?? ""))
        if (!normalizedPath || !root._knownThumbnailOutputs[normalizedPath]) return
        delete root._knownThumbnailOutputs[normalizedPath]
        root._knownThumbnailCount = Math.max(0, root._knownThumbnailCount - 1)
    }

    function load() {}
    function refresh() {} // Compatibility - FolderListModel auto-refreshes

    function _beginFolderModelTransition(): void {
        root._folderModelTransitioning = true
    }

    function _scheduleFolderModelTransitionEnd(): void {
        if (folderModel.status === FolderListModel.Ready)
            folderModelTransitionTimer.restart()
    }

    function _setFolderModelDirectory(path: url): void {
        root._beginFolderModelTransition()
        root.directory = path
        root._scheduleFolderModelTransitionEnd()
    }

    function rebuildWallpapersCache(): void {
        root.wallpapers = []
        root._wallpaperCacheBuilder = []
        root._wallpaperCacheIndex = 0
        root._wallpaperCacheBatchesSincePublish = 0
        wallpaperCacheTimer.restart()
    }

    function appendWallpapersCacheBatch(): void {
        const builder = root._wallpaperCacheBuilder
        const batchEnd = Math.min(folderModel.count, root._wallpaperCacheIndex + 64)
        for (let i = root._wallpaperCacheIndex; i < batchEnd; i++) {
            const path = folderModel.get(i, "filePath") || FileUtils.trimFileProtocol(folderModel.get(i, "fileURL"))
            if (path && path.length)
                builder.push(path)
        }

        root._wallpaperCacheIndex = batchEnd
        root._wallpaperCacheBatchesSincePublish++
        const complete = root._wallpaperCacheIndex >= folderModel.count
        if (complete || root._wallpaperCacheBatchesSincePublish >= 4) {
            root.wallpapers = builder.slice()
            root._wallpaperCacheBatchesSincePublish = 0
        }
        if (!complete)
            wallpaperCacheTimer.restart()
    }

    function currentMainWallpaperPath(monitorName = ""): string {
        const targetMonitor = monitorName || (WallpaperListener.multiMonitorEnabled ? WallpaperListener.getFocusedMonitor() : "")
        if (WallpaperListener.multiMonitorEnabled && targetMonitor) {
            const data = WallpaperListener.effectivePerMonitor[targetMonitor] ?? null
            if (data && data.path)
                return data.path
        }
        return Config.options?.background?.wallpaperPath ?? ""
    }

    function currentWallpaperPathForTarget(target = "main", monitorName = ""): string {
        const normalizedTarget = target && target.length > 0 ? target : "main"
        const mainPath = currentMainWallpaperPath(monitorName)

        switch (normalizedTarget) {
        case "backdrop": {
            const iiBackdrop = Config.options?.background?.backdrop ?? {}
            const useMainWallpaper = iiBackdrop.useMainWallpaper ?? true
            if (useMainWallpaper)
                return mainPath
            if (WallpaperListener.multiMonitorEnabled && monitorName) {
                const monitorData = WallpaperListener.effectivePerMonitor[monitorName] ?? null
                if (monitorData && monitorData.backdropPath)
                    return monitorData.backdropPath
            }
            return iiBackdrop.wallpaperPath || mainPath
        }
        default:
            return mainPath
        }
    }

    function isCurrentWallpaperPath(path: string, target = "main", monitorName = ""): bool {
        const currentPath = FileUtils.trimFileProtocol(String(currentWallpaperPathForTarget(target, monitorName) ?? ""))
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        return currentPath.length > 0 && currentPath === normalizedPath
    }

    function _gradingForThemingWallpaper(path: string): var {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        if (!normalizedPath)
            return null
        const backdropUseMain = Config.options?.background?.backdrop?.useMainWallpaper ?? true
        if ((root.useBackdropWallpaper || root.useBackdropForColors) && !backdropUseMain)
            return null
        const resolved = WallpaperOverrides.resolvedFor(normalizedPath)
        return resolved?.grading ?? null
    }

    function _hasActiveGrading(grading: var): bool {
        if (!grading || typeof grading !== "object")
            return false
        const b = Number(grading.brightness ?? 0.0)
        const c = Number(grading.contrast ?? 1.0)
        const s = Number(grading.saturation ?? 1.0)
        const h = Number(grading.hue ?? 0.0)
        const v = Number(grading.vignette ?? 0.0)
        return Math.abs(b) > 0.001
            || Math.abs(c - 1.0) > 0.001
            || Math.abs(s - 1.0) > 0.001
            || Math.abs(h) > 0.05
            || v > 0.001
    }

    function _gradingSignatureForWallpaper(path: string, includeGrading = true): string {
        if (!includeGrading)
            return "nograde"
        const g = root._gradingForThemingWallpaper(path)
        if (!root._hasActiveGrading(g))
            return "neutral"
        const b = Number(g.brightness ?? 0.0).toFixed(3)
        const c = Number(g.contrast ?? 1.0).toFixed(3)
        const s = Number(g.saturation ?? 1.0).toFixed(3)
        const h = Number(g.hue ?? 0.0).toFixed(1)
        const v = Number(g.vignette ?? 0.0).toFixed(3)
        return `b=${b},c=${c},s=${s},h=${h},v=${v}`
    }

    function gradingArgsForWallpaper(path: string, includeGrading = true): var {
        if (!includeGrading)
            return ["--no-grade"]
        const g = root._gradingForThemingWallpaper(path)
        if (!root._hasActiveGrading(g))
            return ["--no-grade"]
        return [
            "--grade-brightness", String(Number(g.brightness ?? 0.0)),
            "--grade-contrast", String(Number(g.contrast ?? 1.0)),
            "--grade-saturation", String(Number(g.saturation ?? 1.0)),
            "--grade-hue", String(Number(g.hue ?? 0.0)),
            "--grade-vignette", String(Number(g.vignette ?? 0.0))
        ]
    }

    function _useAutoDarkLightMode(): bool {
        return Boolean(Config.options?.appearance?.wallpaperTheming?.autoDarkLightMode ?? false)
    }

    function _applyRequestKey(path: string, darkMode: bool, noSwitch: bool, includeGrading = true): string {
        return [
            noSwitch ? "noswitch" : "switch",
            FileUtils.trimFileProtocol(String(path ?? "")),
            root._useAutoDarkLightMode() ? "auto" : (darkMode ? "dark" : "light"),
            root._gradingSignatureForWallpaper(path, includeGrading)
        ].join("|")
    }

    function _allMonitorNames(): var {
        const names = []
        for (const screen of Quickshell.screens) {
            const name = WallpaperListener.getMonitorName(screen)
            if (name && name.length > 0)
                names.push(name)
        }
        return names
    }

    function _transitionTargetMonitors(monitorName = ""): var {
        if (monitorName && monitorName.length > 0)
            return [monitorName]
        return _allMonitorNames()
    }

    function _wallpaperTransitionSettleMs(): int {
        return Math.max(
            AwwwBackend.active ? (AwwwBackend.transitionDurationMs + 400) : 0,
            Appearance.calcEffectiveDuration(Config.options?.background?.transition?.duration ?? 800)
        )
    }

    function requestWallpaperBlurTransition(monitorName = ""): void {
        root.wallpaperBlurTransitionRequested(_transitionTargetMonitors(monitorName), _wallpaperTransitionSettleMs())
    }

    function _shouldDeferThemeForLiquid(path: string): bool {
        const type = String(Config.options?.background?.transition?.type ?? "")
        return (type === "alisMelt" || type === "inirMelt" || type === "wallfx")
            && !AwwwBackend.active
            && (Config.options?.background?.transition?.enable ?? true)
            && Appearance.animationsEnabled
            && !WallpaperListener.isVideoPath(path)
            && !WallpaperListener.isGifPath(path)
    }

    function _deferLiquidTheme(path: string, darkMode: bool): void {
        root._pendingLiquidThemePath = FileUtils.trimFileProtocol(String(path ?? ""))
        root._pendingLiquidThemeDarkMode = darkMode
        // Hold theme generation for 2 compositor frames (~32ms) while Liquid
        // primes its GPU textures, then run Auto Theming in parallel with the
        // transition animation so UI colors morph without lag.
        liquidThemeDeadline.interval = 32
        liquidThemeDeadline.restart()
    }

    function liquidWallpaperTransitionFinished(displayedSource: string): void {
        const rendered = FileUtils.trimFileProtocol(String(displayedSource ?? ""))
        // Release any still-pending preview palette after texture prime/swap.
        if (root.internalPreviewActive && rendered === root.internalPreviewPath)
            MaterialThemeLoader.previewWallpaperPresented(rendered)

        const pending = root._pendingLiquidThemePath
        if (!pending || rendered !== pending) {
            MaterialThemeLoader.notifyWallpaperTransitionFinished()
            return
        }
        MaterialThemeLoader.notifyWallpaperTransitionFinished()
        // One-frame margin after prime/swap; rapid requests reset the deadline.
        liquidThemeDeadline.interval = 16
        liquidThemeDeadline.restart()
    }

    function _flushLiquidTheme(): void {
        const path = root._pendingLiquidThemePath
        const darkMode = root._pendingLiquidThemeDarkMode
        root._pendingLiquidThemePath = ""
        if (path !== "")
            root._queueWallpaperScript(path, darkMode, false)
    }

    Timer {
        id: liquidThemeDeadline
        repeat: false
        interval: 32
        onTriggered: root._flushLiquidTheme()
    }

    function _runWallpaperScript(path: string, darkMode: bool, noSwitch: bool, includeGrading = true): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!normalizedPath || normalizedPath.length === 0)
            return

        root._applyInProgress = true
        _applySuppressTimer.restart()
        applyProc.activeRequestKey = root._applyRequestKey(normalizedPath, darkMode, noSwitch, includeGrading)
        const command = MaterialThemeLoader.wallpaperSwitchCommand([
            "--image", normalizedPath
        ])
        if (!root._useAutoDarkLightMode())
            command.push("--mode", (darkMode ? "dark" : "light"))
        if (noSwitch)
            command.push("--noswitch")
        command.push("--skip-config-write")
        const gradeArgs = root.gradingArgsForWallpaper(normalizedPath, includeGrading)
        for (let i = 0; i < gradeArgs.length; ++i)
            command.push(gradeArgs[i])
        MaterialThemeLoader.themeProfileStage("qml_switchwall_dispatch", 0)
        applyProc.exec(command)
    }

    function _queueWallpaperScript(path: string, darkMode: bool, noSwitch: bool, includeGrading = true): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!normalizedPath || normalizedPath.length === 0)
            return

        const requestKey = root._applyRequestKey(normalizedPath, darkMode, noSwitch, includeGrading)
        if (applyProc.running) {
            if (applyProc.activeRequestKey === requestKey) {
                root._queuedApplyPath = ""
                applyProc.pendingRequestKey = ""
                return
            }
            if (applyProc.pendingRequestKey === requestKey)
                return

            root._queuedApplyPath = normalizedPath
            root._queuedApplyDarkMode = darkMode
            root._queuedApplyNoSwitch = noSwitch
            root._queuedApplyIncludeGrading = includeGrading
            applyProc.pendingRequestKey = requestKey
            root._applyInProgress = true
            _applySuppressTimer.restart()
            return
        }

        root._queuedApplyPath = ""
        applyProc.pendingRequestKey = ""
        root._runWallpaperScript(normalizedPath, darkMode, noSwitch, includeGrading)
    }

    Process {
        id: applyProc
        property string activeRequestKey: ""
        property string pendingRequestKey: ""

        onExited: {
            MaterialThemeLoader.themeProfileStage("qml_switchwall_exited", 0)
            const nextKey = pendingRequestKey
            const nextPath = root._queuedApplyPath
            const nextDarkMode = root._queuedApplyDarkMode
            const nextNoSwitch = root._queuedApplyNoSwitch
            const nextIncludeGrading = root._queuedApplyIncludeGrading

            activeRequestKey = ""
            pendingRequestKey = ""
            root._queuedApplyPath = ""

            if (nextKey !== "" && nextPath !== "") {
                root._runWallpaperScript(nextPath, nextDarkMode, nextNoSwitch, nextIncludeGrading)
                return
            }

            root._applyInProgress = false
        }
    }

    // Clears _applyInProgress after switchwall.sh has had time to start.
    // 3 seconds is enough for the script to begin; ThemeService debounce is 260ms.
    Timer {
        id: _applySuppressTimer
        interval: 3000
        onTriggered: {
            if (root._pendingLiquidThemePath !== "") {
                // Continue suppressing ThemeService's parallel color generation
                // until the deferred owned apply starts or the deadline fires.
                _applySuppressTimer.restart()
                return
            }
            if (!applyProc.running && applyProc.pendingRequestKey === "")
                root._applyInProgress = false
        }
    }

    function openFallbackPicker(darkMode = Appearance.m3colors.darkmode) {
        MaterialThemeLoader.themeProfileStage("qml_fallback_picker_generator_request", 0)
        applyProc.exec(MaterialThemeLoader.wallpaperSwitchCommand(["--mode", (darkMode ? "dark" : "light")]))
    }

    function applySelectionTarget(path, target = "main", darkMode = Appearance.m3colors.darkmode, monitorName = "") {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!normalizedPath || normalizedPath.length === 0 || normalizedPath.endsWith("/")) return

        const normalizedTarget = target && target.length > 0 ? target : "main"
        const lowerPath = normalizedPath.toLowerCase()
        const isVideo = lowerPath.endsWith(".mp4") || lowerPath.endsWith(".webm") || lowerPath.endsWith(".mkv")
            || lowerPath.endsWith(".avi") || lowerPath.endsWith(".mov")
        const isGif = lowerPath.endsWith(".gif")
        const needsThumbnail = isVideo || isGif
        const thumbnailPath = needsThumbnail ? root.getExpectedThumbnailPath(normalizedPath, "large") : ""

        switch (normalizedTarget) {
        case "backdrop":
            Config.setNestedValue("background.backdrop.useMainWallpaper", false)
            Config.setNestedValue("background.backdrop.wallpaperPath", normalizedPath)
            Config.setNestedValue("background.backdrop.thumbnailPath", thumbnailPath)
            if (needsThumbnail)
                root.ensureThumbnailForPath(normalizedPath, "large")
            if (Config.options?.appearance?.wallpaperTheming?.useBackdropForColors) {
                MaterialThemeLoader.themeProfileStage("qml_backdrop_generator_request", 0)
                Quickshell.execDetached(MaterialThemeLoader.wallpaperSwitchCommand(["--noswitch"]))
            }
            root.changed()
            return
        default:
            root.apply(normalizedPath, darkMode, monitorName)
            return
        }
    }

    function apply(path, darkMode = Appearance.m3colors.darkmode, monitorName = "") {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!normalizedPath || normalizedPath.length === 0 || normalizedPath.endsWith("/")) return

        if (monitorName === "")
            MaterialThemeLoader.themeProfileStage("qml_wallpaper_request", 0)
        root.requestWallpaperBlurTransition(monitorName)
        MaterialThemeLoader.notifyWallpaperTransitionStarted(root._wallpaperTransitionSettleMs())

        const lowerPath = normalizedPath.toLowerCase()
        const isVideo = root.isVideoFile(normalizedPath)
        const isGif = lowerPath.endsWith(".gif")
        const resolvedThumbnailPath = isVideo
            ? (root._videoThumbDir + "/" + MD5.hash(normalizedPath) + ".jpg")
            : (isGif ? root.getExpectedThumbnailPath(normalizedPath, "large") : "")
        if (isVideo)
            root.ensureVideoFirstFrame(normalizedPath)
        else if (isGif)
            root.ensureThumbnailForPath(normalizedPath, "large")

        if (monitorName !== "") {
            // Per-monitor: update config directly in QML to avoid race condition
            // (switchwall.sh and QML both write config.json — the 50ms write timer causes data loss)
            updatePerMonitorConfig(normalizedPath, monitorName)
            root.changed()
            return
        }

        // Suppress ThemeService duplicate regeneration while switchwall.sh runs
        root._applyInProgress = true
        _applySuppressTimer.restart()

        if (root.awwwBackendEnabled && AwwwBackend.supportsMainWallpaper(normalizedPath)) {
            Config.setNestedValue("background.wallpaperPath", normalizedPath)
            Config.setNestedValue("background.thumbnailPath", resolvedThumbnailPath)
            root.wallpaperThemingHandled(normalizedPath)
            root._queueWallpaperScript(normalizedPath, darkMode, false)
            root.changed()
            return
        }

        // Always set wallpaper path from QML to avoid race condition with Config write timer.
        // Liquid owns its own compositor frames. A concurrent switchwall.sh run
        // performs CPU-heavy color extraction and can stall texture upload.
        Config.setNestedValue("background.wallpaperPath", normalizedPath)
        Config.setNestedValue("background.thumbnailPath", resolvedThumbnailPath)
        root.wallpaperThemingHandled(normalizedPath)
        if (root._shouldDeferThemeForLiquid(normalizedPath)) {
            root._deferLiquidTheme(normalizedPath, darkMode)
        } else {
            liquidThemeDeadline.stop()
            root._pendingLiquidThemePath = ""
            root._queueWallpaperScript(normalizedPath, darkMode, false)
        }
        root.changed()
    }

    // Apply only the color scheme from an image without changing the active wallpaper
    function applyColorsOnly(imagePath, darkMode = Appearance.m3colors.darkmode) {
        const normalizedPath = FileUtils.trimFileProtocol(String(imagePath ?? ""))
        if (!normalizedPath || normalizedPath.length === 0) return

        MaterialThemeLoader.themeProfileStage("qml_color_only_request", 0)
        Config.setNestedValue("appearance.wallpaperTheming.previewSourcePath", normalizedPath)

        root._applyInProgress = true
        _applySuppressTimer.restart()

        root._queueWallpaperScript(normalizedPath, darkMode, true, false)
    }

    function updatePerMonitorConfig(path: string, monitorName: string) {
        const currentArray = Config.options?.background?.wallpapersByMonitor ?? []
        const newArray = []
        let currentEntry = null
        for (const entry of currentArray) {
            if (entry && entry.monitor === monitorName) {
                currentEntry = entry
            } else if (entry) {
                newArray.push(entry)
            }
        }

        let wsFirst = 1, wsLast = 10
        if (CompositorService.isNiri) {
            const range = detectNiriWorkspaceRange(monitorName)
            if (range) { wsFirst = range.first; wsLast = range.last }
        }

        newArray.push(Object.assign({}, currentEntry ?? {}, {
            monitor: monitorName,
            path: path,
            workspaceFirst: wsFirst,
            workspaceLast: wsLast
        }))

        Config.setNestedValue("background.wallpapersByMonitor", newArray)
    }

    function updatePerMonitorBackdropConfig(backdropPath: string, monitorName: string) {
        const currentArray = Config.options?.background?.wallpapersByMonitor ?? []
        const newArray = []
        let found = false
        for (const entry of currentArray) {
            if (!entry) continue
            if (entry.monitor === monitorName) {
                found = true
                newArray.push(Object.assign({}, entry, { backdropPath: backdropPath }))
            } else {
                newArray.push(entry)
            }
        }
        if (!found) {
            // Monitor not in array yet — create entry with global wallpaper as main path
            let wsFirst = 1, wsLast = 10
            if (CompositorService.isNiri) {
                const range = detectNiriWorkspaceRange(monitorName)
                if (range) { wsFirst = range.first; wsLast = range.last }
            }
            newArray.push({
                monitor: monitorName,
                path: Config.options?.background?.wallpaperPath ?? "",
                workspaceFirst: wsFirst,
                workspaceLast: wsLast,
                backdropPath: backdropPath
            })
        }
        Config.setNestedValue("background.wallpapersByMonitor", newArray)
    }

    Process {
        id: selectProc
        property string filePath: ""
        property bool darkMode: Appearance.m3colors.darkmode
        property string monitorName: ""
        property string target: ""
        function select(filePath, darkMode = Appearance.m3colors.darkmode, monitorName = "", target = "") {
            selectProc.filePath = filePath
            selectProc.darkMode = darkMode
            selectProc.monitorName = monitorName
            selectProc.target = target
            selectProc.exec(["test", "-d", FileUtils.trimFileProtocol(filePath)])
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0) {
                setDirectory(selectProc.filePath)
                return
            }
            const target = root.resolveSelectionTarget(selectProc.target, selectProc.monitorName)
            if (target !== "main") {
                root.applySelectionTarget(selectProc.filePath, target, selectProc.darkMode, selectProc.monitorName)
                return
            }
            root.apply(selectProc.filePath, selectProc.darkMode, selectProc.monitorName)
        }
    }

    function resolveSelectionTarget(target = "", monitorName = ""): string {
        const normalizedTarget = String(target ?? "")
        if (normalizedTarget.length > 0)
            return normalizedTarget
        if (monitorName && monitorName.length > 0)
            return "main"
        return currentSelectionTarget()
    }

    function currentSelectionTarget(): string {
        const configTarget = Config.options?.wallpaperSelector?.selectionTarget ?? "main"
        if (configTarget && configTarget !== "main")
            return configTarget

        const globalTarget = GlobalStates.wallpaperSelectionTarget ?? "main"
        if (globalTarget && globalTarget !== "main")
            return globalTarget

        return "main"
    }

    function _isSupportedMediaFilePath(path: string): bool {
        const normalized = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        if (!normalized || normalized.endsWith("/"))
            return false
        const dot = normalized.lastIndexOf(".")
        if (dot < 0 || dot >= normalized.length - 1)
            return false
        const ext = normalized.slice(dot + 1).toLowerCase()
        return root.extensions.includes(ext)
    }

    function _expandFolderPath(rawPath: string): string {
        const trimmed = FileUtils.trimFileProtocol(String(rawPath ?? "")).trim()
        if (!trimmed)
            return ""
        const home = FileUtils.trimFileProtocol(String(Directories.homePath ?? ""))
        if (trimmed === "~")
            return home
        if (trimmed.startsWith("~/"))
            return home + trimmed.slice(1)
        return trimmed
    }

    function _resolveCurrentWallpaperDirectory(): string {
        const home = FileUtils.trimFileProtocol(String(Directories.homePath ?? ""))
        const candidates = [
            root._expandFolderPath(Config.options?.wallpapers?.directory ?? ""),
            root._expandFolderPath(root.effectiveDirectory ?? ""),
            root._expandFolderPath(Directories.wallpapersPath ?? "")
        ]
        for (let i = 0; i < candidates.length; ++i) {
            const c = candidates[i]
            if (c.length > 0 && c !== home)
                return c
        }
        const currentWp = FileUtils.trimFileProtocol(String(Config.options?.background?.wallpaperPath ?? ""))
        if (root._isSupportedMediaFilePath(currentWp)) {
            const parentDir = FileUtils.parentDirectory(currentWp)
            if (parentDir && parentDir.length > 0)
                return parentDir
        }
        return ""
    }

    readonly property string randomWallpaperSource: {
        const raw = String(Config.options?.background?.autoWallpaper?.source ?? "").trim().toLowerCase()
        if (raw === "favourites" || raw === "current" || raw === "custom")
            return raw
        const customFolder = root._expandFolderPath(Config.options?.background?.autoWallpaper?.folder ?? "")
        return customFolder.length > 0 ? "custom" : "current"
    }

    readonly property string randomWallpaperDirectory: {
        const src = root.randomWallpaperSource
        if (src === "favourites")
            return ""
        if (src === "custom") {
            const customFolder = root._expandFolderPath(root.autoWallpaperFolder)
            if (customFolder.length > 0)
                return customFolder
        }
        return root._resolveCurrentWallpaperDirectory()
    }

    function setRandomWallpaperSource(src: string): void {
        const raw = String(src ?? "").trim().toLowerCase()
        const next = (raw === "favourites" || raw === "current" || raw === "custom") ? raw : "current"
        Config.setNestedValue("background.autoWallpaper.source", next)
    }

    function _collectMediaFilesFromFolderModel(): var {
        const files = []
        const animOk = Config.options?.background?.enableAnimation ?? true
        for (let i = 0; i < folderModel.count; i++) {
            if (folderModel.isFolder(i) || Boolean(folderModel.get(i, "fileIsDir")))
                continue
            const fp = folderModel.get(i, "filePath")
            if (!root._isSupportedMediaFilePath(fp))
                continue
            if (!animOk && (root.isVideoFile(fp) || String(fp).toLowerCase().endsWith(".gif")))
                continue
            files.push(fp)
        }
        return files
    }

    function _pickFromCandidateList(candidates: var): string {
        if (!Array.isArray(candidates) || candidates.length === 0)
            return ""
        const currentPath = FileUtils.trimFileProtocol(String(Config.options?.background?.wallpaperPath ?? ""))
        let filePath = candidates[Math.floor(Math.random() * candidates.length)]
        if (candidates.length > 1 && filePath === currentPath) {
            const alt = candidates.filter(p => p !== currentPath)
            if (alt.length > 0)
                filePath = alt[Math.floor(Math.random() * alt.length)]
        }
        return String(filePath ?? "")
    }

    function _collectFavouriteCandidatePaths(): var {
        void root.favouritesRevision
        const db = root.favouritesDb ?? {}
        const animOk = Config.options?.background?.enableAnimation ?? true
        const seen = Object.create(null)
        const absList = []
        const baseList = []
        for (const k of Object.keys(db)) {
            if (!db[k]) continue
            const clean = FileUtils.trimFileProtocol(String(k ?? "")).trim()
            if (!clean || !root._isSupportedMediaFilePath(clean))
                continue
            if (!animOk && (root.isVideoFile(clean) || clean.toLowerCase().endsWith(".gif")))
                continue
            if (clean.startsWith("/")) {
                if (!seen[clean]) {
                    seen[clean] = true
                    absList.push(clean)
                }
            } else {
                baseList.push(clean)
            }
        }
        if (absList.length > 0)
            return absList
        if (baseList.length === 0)
            return []
        const baseSet = Object.create(null)
        for (const b of baseList)
            baseSet[b] = true
        return root._collectMediaFilesFromFolderModel().filter(fp => {
            const base = fp.includes("/") ? fp.substring(fp.lastIndexOf("/") + 1) : fp
            return Boolean(baseSet[base])
        })
    }

    function _shouldRandomizeEffectsForShuffle(isAutoShuffle: bool, target: string, monitorName = ""): bool {
        const resolvedTarget = isAutoShuffle ? "main" : root.resolveSelectionTarget(target, monitorName)
        if (resolvedTarget !== "main")
            return false
        return isAutoShuffle
            ? root.autoWallpaperRandomizeEffects
            : (root.autoWallpaperEnabled && root.autoWallpaperRandomizeEffects)
    }

    function _applyGradedThemeForCurrentWallpaper(path: string, darkMode: bool): void {
        const normalizedPath = FileUtils.trimFileProtocol(String(path ?? "")).trim()
        if (!normalizedPath || !MaterialThemeLoader.isAutoTheme)
            return
        root._applyInProgress = true
        _applySuppressTimer.restart()
        liquidThemeDeadline.stop()
        root._pendingLiquidThemePath = ""
        root._queueWallpaperScript(normalizedPath, darkMode, true)
    }

    function reapplyAutoThemeForGradedWallpaper(targetPath = "", darkMode = Appearance.m3colors.darkmode): bool {
        if (!MaterialThemeLoader.isAutoTheme)
            return false
        const cleanTarget = FileUtils.trimFileProtocol(String(targetPath || root.currentMainWallpaperPath() || "")).trim()
        const currentMain = FileUtils.trimFileProtocol(String(root.currentMainWallpaperPath() || "")).trim()
        if (!cleanTarget || (currentMain.length > 0 && cleanTarget !== currentMain))
            return false
        root._applyGradedThemeForCurrentWallpaper(cleanTarget, darkMode)
        return true
    }

    function _applyPickedRandomPath(filePath: string, darkMode: bool, monitorName: string, target: string, isAutoShuffle: bool): void {
        const cleanPicked = FileUtils.trimFileProtocol(String(filePath ?? "")).trim()
        const currentMain = FileUtils.trimFileProtocol(String(root.currentMainWallpaperPath(monitorName) ?? "")).trim()
        const shouldRandomize = root._shouldRandomizeEffectsForShuffle(isAutoShuffle, target, monitorName)
        const resolvedPath = cleanPicked || (shouldRandomize ? currentMain : "")
        if (!resolvedPath) return

        const pathChanged = resolvedPath !== currentMain
        if (pathChanged && shouldRandomize)
            root.prepareWallpaperTransition(currentMain, resolvedPath, monitorName)
        if (shouldRandomize)
            root.randomizeWallpaperGrading(resolvedPath, "auto", darkMode)

        if (isAutoShuffle) {
            if (pathChanged) {
                if (root.autoWallpaperGenerateColors) {
                    root.apply(resolvedPath, darkMode)
                } else {
                    const isVideo = root.isVideoFile(resolvedPath)
                    const isGif = resolvedPath.toLowerCase().endsWith(".gif")
                    const resolvedThumb = isVideo
                        ? (root._videoThumbDir + "/" + MD5.hash(resolvedPath) + ".jpg")
                        : (isGif ? root.getExpectedThumbnailPath(resolvedPath, "large") : "")
                    if (isVideo)
                        root.ensureVideoFirstFrame(resolvedPath)
                    else if (isGif)
                        root.ensureThumbnailForPath(resolvedPath, "large")
                    Config.setNestedValue("background.wallpaperPath", resolvedPath)
                    Config.setNestedValue("background.thumbnailPath", resolvedThumb)
                    root.wallpaperThemingHandled(resolvedPath)
                }
            } else if (shouldRandomize && root.autoWallpaperGenerateColors) {
                root._applyGradedThemeForCurrentWallpaper(resolvedPath, darkMode)
            }
        } else if (pathChanged || !shouldRandomize) {
            root.select(resolvedPath, darkMode, monitorName, target)
        } else if (shouldRandomize && (!monitorName || monitorName.length === 0) && root.autoWallpaperGenerateColors) {
            root._applyGradedThemeForCurrentWallpaper(resolvedPath, darkMode)
        }
    }

    function _triggerRandomWallpaper(darkMode = Appearance.m3colors.darkmode, monitorName = "", target = "", isAutoShuffle = false): void {
        const src = root.randomWallpaperSource
        if (src === "favourites") {
            const favs = root._collectFavouriteCandidatePaths()
            if (favs.length > 0) {
                if (_randomPickerProc.running)
                    _randomPickerProc.running = false
                const currentPath = FileUtils.trimFileProtocol(String(Config.options?.background?.wallpaperPath ?? ""))
                _randomPickerProc.darkMode = darkMode
                _randomPickerProc.monitorName = monitorName
                _randomPickerProc.target = target
                _randomPickerProc.isAutoShuffle = isAutoShuffle
                _randomPickerProc.fallbackDir = ""
                _randomPickerProc.command = [
                    "/usr/bin/python3", "-c",
                    "import os,random,sys\ncur=sys.argv[1]\nfs=[p for p in sys.argv[2:] if os.path.isfile(p)]\nalt=[p for p in fs if p!=cur]\npool=alt if alt else fs\nprint(random.choice(pool) if pool else '')",
                    currentPath, ...favs
                ]
                _randomPickerProc.running = true
                return
            }
        }

        const scanDir = root.randomWallpaperDirectory || root._resolveCurrentWallpaperDirectory()
        if (scanDir && scanDir.length > 0) {
            _scanRandomDirectoryAndApply(scanDir, darkMode, monitorName, target, isAutoShuffle)
            return
        }

        const direct = root._collectMediaFilesFromFolderModel()
        if (direct.length > 0) {
            const chosen = root._pickFromCandidateList(direct)
            root._applyPickedRandomPath(chosen, darkMode, monitorName, target, isAutoShuffle)
        } else if (root._shouldRandomizeEffectsForShuffle(isAutoShuffle, target, monitorName)) {
            const currentMain = root.currentMainWallpaperPath(monitorName)
            if (currentMain)
                root._applyPickedRandomPath(currentMain, darkMode, monitorName, target, isAutoShuffle)
        }
    }

    function _scanRandomDirectoryAndApply(dirPath: string, darkMode: bool, monitorName: string, target: string, isAutoShuffle: bool): void {
        if (!dirPath) return
        if (_randomPickerProc.running)
            _randomPickerProc.running = false
        _randomPickerProc.darkMode = darkMode
        _randomPickerProc.monitorName = monitorName
        _randomPickerProc.target = target
        _randomPickerProc.isAutoShuffle = isAutoShuffle
        _randomPickerProc.fallbackDir = dirPath
        _randomPickerProc.command = ["/usr/bin/find", "-L", dirPath, "-maxdepth", "4", "-type", "f"]
        _randomPickerProc.running = true
    }

    Process {
        id: _randomPickerProc
        property bool darkMode: Appearance.m3colors.darkmode
        property string monitorName: ""
        property string target: ""
        property bool isAutoShuffle: false
        property string fallbackDir: ""
        property var _collected: []
        onStarted: _randomPickerProc._collected = []
        stdout: SplitParser {
            onRead: data => {
                const p = String(data ?? "").trim()
                if (!p) return
                const animOk = Config.options?.background?.enableAnimation ?? true
                if (!root._isSupportedMediaFilePath(p)) return
                if (!animOk && (root.isVideoFile(p) || p.toLowerCase().endsWith(".gif")))
                    return
                _randomPickerProc._collected.push(p)
            }
        }
        onExited: () => {
            const list = _randomPickerProc._collected ?? []
            _randomPickerProc._collected = []
            let chosen = root._pickFromCandidateList(list)
            if (!chosen) {
                const direct = root._collectMediaFilesFromFolderModel()
                chosen = root._pickFromCandidateList(direct)
            }
            if (!chosen && root._shouldRandomizeEffectsForShuffle(_randomPickerProc.isAutoShuffle, _randomPickerProc.target, _randomPickerProc.monitorName))
                chosen = root.currentMainWallpaperPath(_randomPickerProc.monitorName)
            if (chosen)
                root._applyPickedRandomPath(chosen, _randomPickerProc.darkMode, _randomPickerProc.monitorName, _randomPickerProc.target, _randomPickerProc.isAutoShuffle)
        }
    }

    function select(filePath, darkMode = Appearance.m3colors.darkmode, monitorName = "", target = "") {
        selectProc.select(filePath, darkMode, monitorName, target)
    }

    function randomFromCurrentFolder(darkMode = Appearance.m3colors.darkmode, monitorName = "", target = "") {
        root._triggerRandomWallpaper(darkMode, monitorName, target, false)
    }

    function randomWallpaper(darkMode = Appearance.m3colors.darkmode, monitorName = "", target = "") {
        root._triggerRandomWallpaper(darkMode, monitorName, target, false)
    }

    // Detect workspace range for a monitor (Niri-specific)
    function detectNiriWorkspaceRange(monitorName: string): var {
        if (!CompositorService.isNiri) return null

        const workspaces = NiriService.workspaces ?? {}
        const outputWorkspaces = []

        for (const wsId in workspaces) {
            const ws = workspaces[wsId]
            if (ws && ws.output === monitorName) {
                outputWorkspaces.push(ws.idx)
            }
        }

        if (outputWorkspaces.length === 0) return null

        outputWorkspaces.sort((a, b) => a - b)
        return {
            first: outputWorkspaces[0],
            last: outputWorkspaces[outputWorkspaces.length - 1]
        }
    }

    Process {
        id: validateDirProc
        property string nicePath: ""
        property bool _pendingFileCheck: false
        function setDirectoryIfValid(path) {
            validateDirProc.nicePath = FileUtils.trimFileProtocol(path).replace(/\/+$/, "")
            if (/^\/*$/.test(validateDirProc.nicePath)) validateDirProc.nicePath = "/"
            validateDirProc._pendingFileCheck = false
            validateDirProc.exec(["test", "-d", validateDirProc.nicePath])
        }
        onExited: (exitCode, exitStatus) => {
            if (!validateDirProc._pendingFileCheck) {
                if (exitCode === 0) {
                    root._setFolderModelDirectory(Qt.resolvedUrl(validateDirProc.nicePath))
                    return
                }
                validateDirProc._pendingFileCheck = true
                validateDirProc.exec(["test", "-f", validateDirProc.nicePath])
                return
            }
            if (exitCode === 0) {
                root._setFolderModelDirectory(Qt.resolvedUrl(FileUtils.parentDirectory(validateDirProc.nicePath)))
            } else {
                root._scheduleFolderModelTransitionEnd()
            }
        }
    }

    function setDirectory(path) {
        root._beginFolderModelTransition()
        validateDirProc.setDirectoryIfValid(path)
    }
    function navigateUp() {
        root._beginFolderModelTransition()
        folderModel.navigateUp()
        root._scheduleFolderModelTransitionEnd()
    }
    function navigateBack() {
        root._beginFolderModelTransition()
        folderModel.navigateBack()
        root._scheduleFolderModelTransitionEnd()
    }
    function navigateForward() {
        root._beginFolderModelTransition()
        folderModel.navigateForward()
        root._scheduleFolderModelTransitionEnd()
    }

    FolderListModelWithHistory {
        id: folderModel
        folder: Qt.resolvedUrl(root.defaultFolder)
        caseSensitive: false
        nameFilters: {
            const query = root.searchQuery.trim().toLowerCase()
            // Check if query is an extension filter (e.g., ".gif", ".mp4")
            if (query.startsWith(".")) {
                const ext = query.slice(1)
                if (root.extensions.includes(ext)) return [`*.${ext}`]
            }
            // Normal search: apply query to all extensions
            const parts = query.split(" ")
            let searchParts = ""
            for (let i = 0; i < parts.length; i++) {
                const part = parts[i]
                if (part.length > 0)
                    searchParts += `*${part}*`
            }
            return root.extensions.map(ext => `*${searchParts}*.${ext}`)
        }
        showDirs: true
        showDotAndDotDot: false
        showOnlyReadable: true
        sortField: FolderListModel.Time
        sortReversed: false
        onCountChanged: root.rebuildWallpapersCache()
        onFolderChanged: {
            root.folderChanged()
            root._scheduleFolderModelTransitionEnd()
        }
        onStatusChanged: {
            if (folderModel.status === FolderListModel.Loading)
                root._beginFolderModelTransition()
            else if (folderModel.status === FolderListModel.Ready)
                root._scheduleFolderModelTransitionEnd()
        }
    }

    Timer {
        id: folderModelTransitionTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (folderModel.status === FolderListModel.Ready)
                root._folderModelTransitioning = false
        }
    }

    Timer {
        id: wallpaperCacheTimer
        interval: 0
        repeat: false
        onTriggered: root.appendWallpapersCacheBatch()
    }

    property string _pendingThumbnailSize: ""
    property string _pendingThumbnailDir: ""
    property var _singleThumbPending: ({})
    property var _singleThumbQueue: []

    function generateThumbnail(size: string) {
        if (!(size === "normal" || size === "large" || size === "x-large" || size === "xx-large")) throw new Error("Invalid thumbnail size")
        root._pendingThumbnailSize = size
        root._pendingThumbnailDir = FileUtils.trimFileProtocol(root.directory)
        thumbgenDebounce.restart()
    }

    // A still frame owned by Alis, not the shared freedesktop thumbnail cache.
    // Both write to ~/.cache/thumbnails/<size>/<md5>.png, and the desktop's own
    // video thumbnailer decorates its output with a film-strip border — whoever
    // wrote first won, so a surface that wants a clean frame could not rely on
    // that path. The generator here is the same ffmpeg call, private location.
    function videoStillPath(filePath: string): string {
        const clean = FileUtils.trimFileProtocol(String(filePath ?? ""))
        if (!clean) return ""
        return `${Directories.stateUserPath}/generated/wallpaper/still-${MD5.hash(clean)}.png`
    }

    function ensureVideoStill(filePath: string): void {
        const clean = FileUtils.trimFileProtocol(String(filePath ?? ""))
        if (!clean || !root.isVideoFile(clean)) return
        const outputPath = root.videoStillPath(clean)
        if (!outputPath) return

        const key = `still:${clean}`
        if (root._singleThumbPending[key]) return
        root._singleThumbPending[key] = true
        root._singleThumbQueue.push({ key: key, filePath: clean, size: "large", outputPath: outputPath })
        if (!_singleThumbProc.running)
            _processNextSingleThumb()
    }

    function ensureThumbnailForPath(filePath: string, size = "large") {
        const normalizedPath = FileUtils.trimFileProtocol(String(filePath ?? ""))
        if (!normalizedPath || normalizedPath.length === 0) return
        if (!(size === "normal" || size === "large" || size === "x-large" || size === "xx-large")) return

        const outputPath = root.getExpectedThumbnailPath(normalizedPath, size)
        if (!outputPath || outputPath.length === 0) return

        const key = `${size}:${normalizedPath}`
        if (root._singleThumbPending[key]) return

        root._singleThumbPending[key] = true
        root._singleThumbQueue.push({ key: key, filePath: normalizedPath, size: size, outputPath: outputPath })

        if (!_singleThumbProc.running)
            _processNextSingleThumb()
    }

    function _processNextSingleThumb() {
        if (root._singleThumbQueue.length === 0) return

        const item = root._singleThumbQueue.shift()
        const maxSize = Images.thumbnailSizes[item.size] ?? 256
        const outputDir = FileUtils.parentDirectory(item.outputPath)
        // Paths are shell data, including quotes, dollars and backticks.
        // Publish only a complete PNG so cancelled work cannot poison the cache.
        const quote = value => "'" + StringUtils.shellSingleQuoteEscape(String(value)) + "'"
        const output = quote(item.outputPath)
        const nativeDispatch = quote(Quickshell.shellPath("scripts/native-dispatch"))
        const commandBody = "mkdir -p -- " + quote(outputDir)
            + " || exit 2; [ -s " + output + " ] && exit 0; "
            + "tmp=$(mktemp " + quote(item.outputPath + ".XXXXXX") + ") || exit 2; "
            + "trap 'rm -f -- \"$tmp\"' EXIT; "
            + (root.isVideoFile(item.filePath)
                ? "nice -n 19 ffmpeg -y -threads 1 -i " + quote(item.filePath)
                    + " -threads 1 -vf " + quote(`thumbnail=n=100,scale='min(${maxSize},iw)':'min(${maxSize},ih)':force_original_aspect_ratio=decrease`)
                    + " -frames:v 1 -f image2 -vcodec png \"$tmp\""
                : "nice -n 19 " + nativeDispatch + " image resize " + quote(item.filePath)
                    + " " + `${maxSize}x${maxSize}` + " \"$tmp\"")
            + " >/dev/null 2>&1 && [ -s \"$tmp\" ] && mv -- \"$tmp\" " + output + " && exit 1; exit 2"


        _singleThumbProc._key = item.key
        _singleThumbProc._filePath = item.filePath
        _singleThumbProc._outputPath = item.outputPath
        _singleThumbProc.command = ["bash", "-c", commandBody]
        _singleThumbProc.running = true
    }

    function _finishSingleThumb(key: string) {
        delete root._singleThumbPending[key]
    }

    Timer {
        id: thumbgenDebounce
        interval: 300
        onTriggered: {
            if (thumbgenProc.running) return
            thumbgenProc.directory = root._pendingThumbnailDir
            thumbgenProc._size = root._pendingThumbnailSize
            thumbgenProc.command = ["/usr/bin/nice", "-n", "19", thumbgenScriptPath, "--size", root._pendingThumbnailSize, "--workers", "4", "--machine_progress", "-d", root._pendingThumbnailDir]
            root.thumbnailGenerationProgress = 0
            thumbgenProc.running = true
        }
    }

    Process {
        id: thumbgenProc
        property string directory
        property string _size: ""
        environment: ({
            "ALIS_VENV": Directories.alisVenvPath,
            "ILLOGICAL_IMPULSE_VIRTUAL_ENV": Directories.alisVenvPath
        })
        stdout: SplitParser {
            onRead: data => {
                let match = data.match(/PROGRESS (\d+)\/(\d+)/)
                if (match) root.thumbnailGenerationProgress = parseInt(match[1]) / parseInt(match[2])
                match = data.match(/FILE (.+)/)
                if (match) root.thumbnailGeneratedFile(match[1])
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                thumbgenFallbackProc.command = ["/usr/bin/nice", "-n", "19", generateThumbnailsMagickScriptPath, "--size", thumbgenProc._size, "-d", FileUtils.trimFileProtocol(thumbgenProc.directory)]
                thumbgenFallbackProc.running = true
                return
            }
            root.thumbnailGenerated(thumbgenProc.directory)
        }
    }

    Process {
        id: thumbgenFallbackProc
        onExited: root.thumbnailGenerated(thumbgenProc.directory)
    }

    Process {
        id: _singleThumbProc
        property string _key: ""
        property string _filePath: ""
        property string _outputPath: ""
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0 || exitCode === 1)
                root.rememberThumbnail(_singleThumbProc._outputPath)
            if (exitCode === 1)
                root.thumbnailGeneratedFile(_singleThumbProc._filePath)
            root._finishSingleThumb(_singleThumbProc._key)
            root._processNextSingleThumb()
        }
    }

    // ── Auto wallpaper cycling ──────────────────────────────────────────
    readonly property bool autoWallpaperEnabled: Config.options?.background?.autoWallpaper?.enable ?? false
    readonly property int autoWallpaperInterval: Config.options?.background?.autoWallpaper?.intervalMinutes ?? 30
    readonly property bool autoWallpaperGenerateColors: Config.options?.background?.autoWallpaper?.generateColors ?? true
    readonly property bool autoWallpaperRandomizeEffects: Config.options?.background?.autoWallpaper?.randomizeEffects ?? false
    readonly property string autoWallpaperFolder: Config.options?.background?.autoWallpaper?.folder ?? ""
    property string _lastAutoMoodId: ""
    property string lastRandomizedMoodLabel: ""
    property string _lastRandomizedScope: ""
    property string _lastRandomizedTargetPath: ""

    function clearRandomizedMoodLabel(): void {
        root.lastRandomizedMoodLabel = ""
        root._lastRandomizedScope = ""
        root._lastRandomizedTargetPath = ""
    }

    function randomizedMoodLabelFor(scope: string, targetPath = ""): string {
        if (root.lastRandomizedMoodLabel.length === 0)
            return ""
        if (root._lastRandomizedScope !== scope)
            return ""
        if (scope === "wallpaper") {
            const clean = FileUtils.trimFileProtocol(String(targetPath ?? "")).trim()
            if (!clean || clean !== root._lastRandomizedTargetPath)
                return ""
        }
        return root.lastRandomizedMoodLabel
    }

    function randomizeWallpaperGrading(targetPath = "", scope = "auto", darkMode = Appearance.m3colors.darkmode): var {
        const cleanTarget = FileUtils.trimFileProtocol(String(targetPath || root.currentMainWallpaperPath() || "")).trim()
        const resolved = cleanTarget.length > 0
            ? WallpaperOverrides.resolvedFor(cleanTarget)
            : WallpaperOverrides.globalDefaults()
        const prevGrading = resolved?.grading ?? ({})
        const prevFlipH = Boolean(resolved?.flipH ?? false)

        const generated = GradingRandomizer.generateHarmoniousGrading({
            isDarkMode: darkMode,
            lastMoodId: root._lastAutoMoodId,
            previousGrading: prevGrading,
            previousFlipH: prevFlipH
        })
        if (!generated || !generated.grading)
            return null

        const g = generated.grading
        const nextFlipH = Boolean(generated.flipH)

        const existingOv = (cleanTarget.length > 0 && WallpaperOverrides.enabled && WallpaperOverrides.hasOverride(cleanTarget))
            ? WallpaperOverrides.getOverride(cleanTarget)
            : null
        const hasGradingOrFlipOverride = Boolean(existingOv && (existingOv.grading || typeof existingOv.flipH === "boolean"))
        const writeToWallpaper = (scope === "wallpaper" && cleanTarget.length > 0 && WallpaperOverrides.enabled)
            || (scope === "auto" && hasGradingOrFlipOverride)

        root._lastAutoMoodId = String(generated.moodId ?? "")
        root.lastRandomizedMoodLabel = String(generated.moodLabel ?? "")
        root._lastRandomizedScope = writeToWallpaper ? "wallpaper" : "global"
        root._lastRandomizedTargetPath = writeToWallpaper ? cleanTarget : ""

        if (writeToWallpaper) {
            WallpaperOverrides.setOverride(cleanTarget, { grading: g, flipH: nextFlipH })
        } else {
            Config.setNestedValues({
                "background.grading.brightness": g.brightness,
                "background.grading.contrast": g.contrast,
                "background.grading.saturation": g.saturation,
                "background.grading.hue": g.hue,
                "background.grading.tintStrength": g.tintStrength,
                "background.grading.vignette": g.vignette,
                "background.transform.flipH": nextFlipH
            })
        }
        return generated
    }

    Timer {
        id: autoWallpaperTimer
        interval: Math.max(1, Number(root.autoWallpaperInterval) || 30) * 60 * 1000
        running: root.autoWallpaperEnabled && !GlobalStates.screenLocked && Quickshell.env("ALIS_STANDALONE_WINDOW") !== "1"
        repeat: true
        onTriggered: root._cycleAutoWallpaper()
    }

    function _cycleAutoWallpaper() {
        root._triggerRandomWallpaper(Appearance.m3colors.darkmode, "", "", true)
    }
    // ── End auto wallpaper cycling ──────────────────────────────────────

    // ── Shared Favourites & Pocket-Dots (`wallfx`) Favourite-Only Helpers ──
    readonly property string favouritesCachePath: `${FileUtils.trimFileProtocol(Directories.stateUserPath)}/wallpaper-selector/favourites.json`
    readonly property string wallfxHelperPath: Quickshell.shellPath("scripts/wallfx/wallfx_helper.py")
    readonly property string wallfxInstallScriptPath: Quickshell.shellPath("scripts/wallfx/install-wallfx-ai.sh")
    property var favouritesDb: ({})
    property int favouritesRevision: 0
    readonly property int favouriteCount: {
        void root.favouritesRevision
        const db = root.favouritesDb ?? {}
        const seen = new Set()
        for (const k of Object.keys(db)) {
            if (!db[k]) continue
            const base = k.includes("/") ? k.substring(k.lastIndexOf("/") + 1) : k
            seen.add(base)
        }
        return seen.size
    }

    property bool wallfxAiAvailable: false
    property bool wallfxAiInstalling: false
    property bool wallfxBakingFavourites: false
    property int wallfxPerfilCached: 0
    property int wallfxSpreadReady: 0
    property string wallfxStatusMessage: ""
    property string _wallfxPendingSaveAction: ""
    property bool _wallfxResyncQueued: false
    property bool _wallfxBootSynced: false
    property bool _favouritesLoadedOnce: false
    property var _wallfxResolveCache: ({})

    function cachedWallfxResolve(path: string): var {
        const clean = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!clean)
            return null
        const entry = root._wallfxResolveCache[clean]
        if (!entry || Number(entry.favRev ?? -1) !== root.favouritesRevision)
            return null
        return entry.info ?? null
    }

    function cacheWallfxResolve(path: string, info: var): void {
        const clean = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!clean || !info || !info.eligible || !info.baked || Boolean(info.upgrading)
                || (info.mode !== "perfil" && info.mode !== 1 && info.modeId !== 1))
            return
        const next = Object.assign({}, root._wallfxResolveCache)
        next[clean] = { favRev: root.favouritesRevision, info: info }
        root._wallfxResolveCache = next
    }

    function clearWallfxResolveCache(): void {
        if (Object.keys(root._wallfxResolveCache ?? {}).length > 0)
            root._wallfxResolveCache = ({})
    }

    onWallfxBakingFavouritesChanged: {
        if (!root.wallfxBakingFavourites)
            root.clearWallfxResolveCache()
    }

    function isFavourite(path: string): bool {
        void root.favouritesRevision
        const clean = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!clean) return false
        const base = clean.includes("/") ? clean.substring(clean.lastIndexOf("/") + 1) : clean
        const db = root.favouritesDb ?? {}
        return Boolean(db[clean] || db[base])
    }

    function toggleFavourite(path: string): bool {
        const clean = FileUtils.trimFileProtocol(String(path ?? ""))
        if (!clean) return false
        const base = clean.includes("/") ? clean.substring(clean.lastIndexOf("/") + 1) : clean
        const nextDb = Object.assign({}, root.favouritesDb ?? {})
        const currentlyFav = Boolean(nextDb[clean] || nextDb[base])
        if (currentlyFav) {
            delete nextDb[clean]
            delete nextDb[base]
            root.clearWallfxResolveCache()
            if (root._wallfxPendingSaveAction !== "sync")
                root._wallfxPendingSaveAction = "prune"
        } else {
            nextDb[clean] = true
            nextDb[base] = true
            if (!root.isVideoFile(clean) && !clean.toLowerCase().endsWith(".gif") && root.wallfxAiAvailable)
                root._wallfxPendingSaveAction = "sync"
        }
        root.favouritesDb = nextDb
        root.favouritesRevision++
        _saveSharedFavouritesDebounce.restart()
        return !currentlyFav
    }

    property string _lastSavedFavouritesPayload: ""

    function _maybeScheduleBootWallfxSync(): void {
        if (root._wallfxBootSynced || !root._favouritesLoadedOnce || root.wallfxAiInstalling)
            return
        if (root.wallfxAiAvailable || root.wallfxPerfilCached > 0) {
            root._wallfxBootSynced = true
            _wallfxBootSyncTimer.restart()
        }
    }

    FileView {
        id: sharedFavouritesFileView
        path: Qt.resolvedUrl("file://" + root.favouritesCachePath)
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            const firstLoad = !root._favouritesLoadedOnce
            root._favouritesLoadedOnce = true
            let changedExternally = false
            try {
                const raw = String(sharedFavouritesFileView.text() ?? "").trim()
                if (raw.length > 0 && raw !== root._lastSavedFavouritesPayload) {
                    const parsed = JSON.parse(raw)
                    if (parsed && typeof parsed === "object") {
                        root._lastSavedFavouritesPayload = raw
                        root.favouritesDb = parsed
                        root.favouritesRevision++
                        changedExternally = !firstLoad
                    }
                }
            } catch (e) {}
            if (firstLoad) {
                root._maybeScheduleBootWallfxSync()
            } else if (changedExternally) {
                if (root.wallfxAiAvailable)
                    _wallfxAutoSyncDebounce.restart()
                else if (root.wallfxPerfilCached > 0)
                    root.pruneWallfxFavourites()
            }
        }
        onLoadFailed: {
            if (!root._favouritesLoadedOnce) {
                root._favouritesLoadedOnce = true
                root._maybeScheduleBootWallfxSync()
            }
        }
    }

    Timer {
        id: _saveSharedFavouritesDebounce
        interval: 180
        repeat: false
        onTriggered: {
            const payload = JSON.stringify(root.favouritesDb ?? {})
            root._lastSavedFavouritesPayload = payload
            const dirPath = FileUtils.parentDirectory(root.favouritesCachePath)
            const q = value => "'" + StringUtils.shellSingleQuoteEscape(String(value)) + "'"
            _saveSharedFavouritesProc.command = [
                "/usr/bin/bash", "-c",
                "mkdir -p -- " + q(dirPath) + " && tmp=$(mktemp " + q(root.favouritesCachePath + ".XXXXXX") + ") && printf '%s' " + q(payload) + " > \"$tmp\" && mv -- \"$tmp\" " + q(root.favouritesCachePath)
            ]
            _saveSharedFavouritesProc.running = true
        }
    }

    Process {
        id: _saveSharedFavouritesProc
        onExited: (exitCode) => {
            const action = root._wallfxPendingSaveAction
            root._wallfxPendingSaveAction = ""
            if (exitCode !== 0)
                return
            if (action === "sync") {
                _wallfxAutoSyncDebounce.restart()
            } else if (action === "prune") {
                root.pruneWallfxFavourites()
            }
        }
    }

    Timer {
        id: _wallfxAutoSyncDebounce
        interval: 450
        repeat: false
        onTriggered: root.syncFavouriteWallpapers()
    }

    Timer {
        id: _wallfxBootSyncTimer
        interval: 2200
        repeat: false
        onTriggered: root.syncFavouriteWallpapers()
    }

    function refreshWallfxStatus(): void {
        if (_wallfxStatusProc.running) return
        _wallfxStatusProc.command = ["/usr/bin/python3", root.wallfxHelperPath, "status"]
        _wallfxStatusProc.running = true
    }

    function installWallfxAi(): void {
        if (root.wallfxAiInstalling) return
        root.wallfxAiInstalling = true
        root.wallfxStatusMessage = Translation.tr("Installing AI cutout…")
        _wallfxInstallProc.command = ["/usr/bin/bash", root.wallfxInstallScriptPath]
        _wallfxInstallProc.running = true
    }

    function pruneWallfxFavourites(): void {
        root.clearWallfxResolveCache()
        if (root.wallfxBakingFavourites) {
            root._wallfxResyncQueued = true
            return
        }
        if (_wallfxPruneProc.running) {
            root._wallfxResyncQueued = true
            return
        }
        const wpRoot = FileUtils.trimFileProtocol(Config.options?.wallpapers?.directory || Directories.wallpapersPath)
        _wallfxPruneProc.command = [
            "/usr/bin/python3", root.wallfxHelperPath, "prune",
            root.favouritesCachePath, wpRoot
        ]
        _wallfxPruneProc.running = true
    }

    function syncFavouriteWallpapers(): void {
        if (root.wallfxAiInstalling) return
        root.clearWallfxResolveCache()
        if (root.wallfxBakingFavourites || _wallfxPruneProc.running) {
            root._wallfxResyncQueued = true
            return
        }
        root._wallfxBootSynced = true
        root.wallfxBakingFavourites = true
        root.wallfxStatusMessage = ""
        const wpRoot = FileUtils.trimFileProtocol(Config.options?.wallpapers?.directory || Directories.wallpapersPath)
        _wallfxBakeAllProc.command = [
            "/usr/bin/ionice", "-c", "3", "/usr/bin/nice", "-n", "19", "/usr/bin/python3",
            root.wallfxHelperPath, "sync-favourites",
            root.favouritesCachePath, wpRoot
        ]
        _wallfxBakeAllProc.running = true
    }

    function bakeFavouriteWallpapers(): void {
        root.syncFavouriteWallpapers()
    }

    Process {
        id: _wallfxStatusProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const info = JSON.parse((text ?? "").trim() || "{}")
                    root.wallfxAiAvailable = Boolean(info.aiAvailable)
                    root.wallfxPerfilCached = Number(info.perfilCached ?? 0)
                    root.wallfxSpreadReady = Number(info.spreadReady ?? 0)
                } catch (e) {}
                root._maybeScheduleBootWallfxSync()
            }
        }
    }

    Process {
        id: _wallfxPruneProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse((text ?? "").trim() || "{}")
                    if (res.perfilCached !== undefined)
                        root.wallfxPerfilCached = Number(res.perfilCached)
                    if (res.aiAvailable !== undefined)
                        root.wallfxAiAvailable = Boolean(res.aiAvailable)
                } catch (e) {}
            }
        }
        onExited: () => {
            if (root._wallfxResyncQueued) {
                root._wallfxResyncQueued = false
                if (root.wallfxAiAvailable)
                    Qt.callLater(root.syncFavouriteWallpapers)
                else
                    Qt.callLater(root.pruneWallfxFavourites)
            }
        }
    }

    Process {
        id: _wallfxInstallProc
        onExited: (exitCode) => {
            root.wallfxAiInstalling = false
            if (exitCode === 0) {
                root.wallfxAiAvailable = true
                root.wallfxStatusMessage = ""
                root.syncFavouriteWallpapers()
            } else {
                root.wallfxStatusMessage = Translation.tr("Failed to install AI cutout.")
                root.refreshWallfxStatus()
            }
        }
    }

    Process {
        id: _wallfxBakeAllProc
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const res = JSON.parse((text ?? "").trim() || "{}")
                    if (res.perfilCached !== undefined || res.perfilReady !== undefined)
                        root.wallfxPerfilCached = Number(res.perfilCached ?? res.perfilReady ?? 0)
                    if (res.aiAvailable !== undefined)
                        root.wallfxAiAvailable = Boolean(res.aiAvailable)
                } catch (e) {}
            }
        }
        onExited: (exitCode) => {
            root.wallfxBakingFavourites = false
            root.clearWallfxResolveCache()
            if (exitCode !== 0 && !root._wallfxResyncQueued)
                root.wallfxStatusMessage = Translation.tr("Failed to sync favourite outlines.")
            if (root._wallfxResyncQueued) {
                root._wallfxResyncQueued = false
                Qt.callLater(root.syncFavouriteWallpapers)
            } else {
                root.refreshWallfxStatus()
            }
        }
    }

    Component.onCompleted: {
        Qt.callLater(root.refreshWallfxStatus)
    }
}
