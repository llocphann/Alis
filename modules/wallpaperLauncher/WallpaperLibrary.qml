pragma ComponentBehavior: Bound

import qs.services
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import QtQml.WorkerScript
import Quickshell
import Quickshell.Io

Scope {
    id: root

    // The views filter complete snapshots. Keep their records in the JS engine.
    property var staticEntries: []
    property var animatedEntries: []
    property var colorTagsByPath: ({})
    property var _lastScanRoots: []
    property bool scanning: false
    property bool hasCompletedScan: false
    property string directory: ""
    property string _scanSignature: ""
    property int _scanRevision: 0
    property string _lastRawOutput: ""
    property var _pendingRefresh: null
    property var _lastScanOrder: null
    property int _scanWorkerReqId: 0
    property bool _scanWorkerPending: false
    property var _scanWorkerMeta: null
    property var _scanWorkerObj: null
    readonly property var _pathIndexCache: ({ staticMap: Object.create(null), animatedMap: Object.create(null) })

    function _cancelScanWorker(): void {
        root._scanWorkerReqId += 1
        root._scanWorkerPending = false
        root._scanWorkerMeta = null
    }

    function _ensureScanWorker(): var {
        if (!root._scanWorkerObj)
            root._scanWorkerObj = scanWorkerComp.createObject(root)
        return root._scanWorkerObj
    }

    Component {
        id: scanWorkerComp
        WorkerScript {
            source: Qt.resolvedUrl("WallpaperScanWorker.mjs")
            onMessage: messageObject => {
                if (!messageObject || Number(messageObject.reqId ?? -1) !== root._scanWorkerReqId)
                    return
                const meta = root._scanWorkerMeta
                root._scanWorkerPending = false
                root._scanWorkerMeta = null
                if (!meta || meta.signature !== root._scanSignature)
                    return
                const rawOutput = String(meta.rawOutput ?? "")
                const separator = String(meta.separator ?? "\0")
                const prefix = String(meta.prefix ?? "")
                const staticItems = messageObject.staticEntries ?? []
                const animatedItems = messageObject.animatedEntries ?? []
                const staticIndexMap = messageObject.staticIndexMap ?? Object.create(null)
                const animatedIndexMap = messageObject.animatedIndexMap ?? Object.create(null)
                root._lastScanOrder = {
                    raw: rawOutput,
                    prefix: prefix,
                    separator: separator,
                    localeName: Qt.locale().name,
                    paths: messageObject.orderedPaths ?? []
                }
                root._lastRawOutput = rawOutput
                root._applyPathIndex(staticIndexMap, animatedIndexMap)
                if (root._scanSignature && separator === "\0") {
                    Wallpapers.setCachedLibraryScan(root._scanSignature, {
                        rawOutput,
                        prefix,
                        scanOrder: root._lastScanOrder,
                        staticEntries: staticItems,
                        animatedEntries: animatedItems,
                        staticIndexMap,
                        animatedIndexMap
                    })
                }
                root.staticEntries = staticItems
                root.animatedEntries = animatedItems
                root.hasCompletedScan = true
                root.refreshed()
                if (root.scanning && !scanProcess.running)
                    root._finishScan()
            }
        }
    }

    signal refreshed()

    function _normPath(rawPath: string): string {
        let p = String(rawPath ?? "").trim()
        if (!p)
            return ""
        if (p.startsWith("file://")) {
            p = p.slice(7)
            try {
                p = decodeURIComponent(p)
            } catch (_e) {}
        }
        return p.replace(/\/{2,}/g, "/").replace(/\/+$/, "")
    }

    function _buildPathIndex(items) {
        const map = Object.create(null)
        for (let i = 0; i < items.length; ++i) {
            const norm = root._normPath(items[i]?.path)
            if (norm && map[norm] === undefined)
                map[norm] = i
        }
        return map
    }

    function _applyPathIndex(staticMap, animatedMap): void {
        root._pathIndexCache.staticMap = staticMap ?? Object.create(null)
        root._pathIndexCache.animatedMap = animatedMap ?? Object.create(null)
    }

    function indexOfPath(normPath: string, mode: string): int {
        const clean = root._normPath(normPath)
        if (!clean)
            return -1
        const map = mode === "animated" ? root._pathIndexCache.animatedMap : root._pathIndexCache.staticMap
        const idx = map ? map[clean] : undefined
        return idx !== undefined ? idx : -1
    }

    function _normRootPath(rawPath: string): string {
        const trimmed = FileUtils.trimFileProtocol(String(rawPath ?? "")).trim()
        if (!trimmed)
            return ""
        const clean = trimmed.replace(/\/+$/, "")
        return clean || "/"
    }

    function _buildRoots(path: string, extraPaths = []): var {
        const cleanPath = root._normRootPath(path)
        if (!cleanPath)
            return null
        const roots = [cleanPath]
        for (const rawExtra of (extraPaths ?? [])) {
            const extra = root._normRootPath(rawExtra)
            if (!extra) continue
            const redundant = roots.some(existing => {
                const existingPrefix = existing.endsWith("/") ? existing : existing + "/"
                const extraPrefix = extra.endsWith("/") ? extra : extra + "/"
                return extra === existing || extra.startsWith(existingPrefix)
                    || existing.startsWith(extraPrefix)
            })
            if (!redundant) roots.push(extra)
        }
        return { cleanPath, roots, signature: JSON.stringify(roots) }
    }

    function _findCommand(roots): var {
        return [
            "/usr/bin/nice", "-n", "10",
            "find", "-L", ...roots, "-type", "f", "(",
            "-iname", "*.jpg", "-o", "-iname", "*.jpeg", "-o",
            "-iname", "*.png", "-o", "-iname", "*.webp", "-o",
            "-iname", "*.avif", "-o", "-iname", "*.bmp", "-o",
            "-iname", "*.svg", "-o", "-iname", "*.gif", "-o",
            "-iname", "*.mp4", "-o", "-iname", "*.webm", "-o",
            "-iname", "*.mkv", "-o", "-iname", "*.avi", "-o",
            "-iname", "*.mov", ")", "-print0"
        ]
    }

    readonly property string _colorTagScheme: String(Config.options?.appearance?.palette?.type ?? "auto")
    readonly property bool _colorTagInvertHue: Boolean(Config.options?.appearance?.colorInvert ?? false)
    property bool _colorTagsRequested: false
    property bool _colorTagsPendingRefresh: false
    property string _colorTagsEnvSig: ""
    property string _loadedColorTagsKey: ""
    readonly property bool colorTagsLoading: colorTagsProcess.running
    readonly property bool hasColorTagsForCurrentScan: root._loadedColorTagsKey.length > 0
        && root._loadedColorTagsKey === root._currentColorTagsCacheKey()

    function _currentColorTagEnvSig(): string {
        return `${root._colorTagScheme}|${root._colorTagInvertHue ? 1 : 0}`
    }

    function _currentColorTagsCacheKey(): string {
        return `${root._scanSignature}|${root._currentColorTagEnvSig()}`
    }

    function _hydrateCachedColorTags(): bool {
        if (Directories.scriptPath !== Quickshell.shellPath("scripts"))
            return false
        const key = root._currentColorTagsCacheKey()
        if (!key || !root._scanSignature)
            return false
        const cached = Wallpapers.getCachedColorTags(key)
        if (!cached || typeof cached !== "object")
            return false
        root.colorTagsByPath = cached
        root._loadedColorTagsKey = key
        return true
    }

    function ensureColorTags(): void {
        root._colorTagsRequested = true
        if (root._lastScanRoots.length === 0)
            return
        if (root._hydrateCachedColorTags() && !colorTagsProcess.running)
            return
        if (colorTagsProcess.running) {
            root._colorTagsPendingRefresh = true
            return
        }
        colorTagsTimer.stop()
        colorTagsEofTimer.stop()
        root._colorTagsPendingRefresh = false
        root._colorTagsEnvSig = root._currentColorTagEnvSig()
        colorTagsProcess.revision = root._scanRevision
        colorTagsProcess.cacheKey = root._currentColorTagsCacheKey()
        colorTagsProcess.startObserved = false
        colorTagsProcess.exitedSeen = false
        colorTagsProcess.exitCodeValue = -1
        colorTagsProcess.streamDone = false
        colorTagsProcess.collectedText = ""
        colorTagsProcess.exec([
            "/usr/bin/nice", "-n", "19",
            `${Directories.scriptsPath}/native-dispatch`,
            "color-tags",
            "--roots",
            ...root._lastScanRoots
        ])
    }

    on_ColorTagSchemeChanged: {
        if (root._colorTagsRequested && !root._hydrateCachedColorTags())
            root.ensureColorTags()
    }
    on_ColorTagInvertHueChanged: {
        if (root._colorTagsRequested && !root._hydrateCachedColorTags())
            root.ensureColorTags()
    }

    function refresh(path: string, extraPaths = [], force = false): void {
        const spec = root._buildRoots(path, extraPaths)
        if (!spec) return
        const { cleanPath, roots, signature } = spec

        // Even a cache hit is a newer choice than a queued folder.
        root._pendingRefresh = null
        if (!force && signature === root._scanSignature
                && (root.staticEntries.length > 0 || root.animatedEntries.length > 0))
            return

        if (!force) {
            const prefix = cleanPath.endsWith("/") ? cleanPath : cleanPath + "/"
            const cached = Wallpapers.getCachedLibraryScan(signature)
            if (cached && cached.prefix === prefix) {
                root._cancelScanWorker()
                root.directory = cleanPath
                root._scanSignature = signature
                root._scanRevision++
                root._lastScanRoots = roots
                root._lastRawOutput = cached.rawOutput ?? ""
                root._lastScanOrder = cached.scanOrder ?? null
                root._applyPathIndex(cached.staticIndexMap, cached.animatedIndexMap)
                root.staticEntries = (cached.staticEntries ?? []).slice()
                root.animatedEntries = (cached.animatedEntries ?? []).slice()
                root.scanning = false
                root.hasCompletedScan = true
                Wallpapers.preloadKnownThumbnails()
                root._hydrateCachedColorTags()
                if (root._colorTagsRequested && !root.hasColorTagsForCurrentScan && !colorTagsProcess.running)
                    root.ensureColorTags()
                root.refreshed()
                return
            }
        }

        if (root.scanning) {
            root._pendingRefresh = ({ path: cleanPath, extraPaths, force })
            return
        }

        root._cancelScanWorker()
        root.directory = cleanPath
        root._scanSignature = signature
        root._scanRevision++
        root._lastScanRoots = roots
        root.scanning = true
        Wallpapers.preloadKnownThumbnails()
        scanProcess.exec(root._findCommand(roots))
    }

    function silentSync(path: string, extraPaths = []): void {
        if (root.scanning || silentScanProcess.running)
            return
        const spec = root._buildRoots(path, extraPaths)
        if (!spec || spec.signature !== root._scanSignature)
            return
        silentScanProcess._syncSignature = spec.signature
        silentScanProcess.exec(root._findCommand(spec.roots))
    }

    function consume(rawOutput: string, separator = "\n"): void {
        const prefix = root.directory.endsWith("/") ? root.directory : root.directory + "/"
        const localeName = Qt.locale().name
        const previous = root._lastScanOrder
        const sameScan = previous && previous.raw === rawOutput && previous.prefix === prefix
            && previous.separator === separator && previous.localeName === localeName
        if (!sameScan
                && rawOutput.length >= 4096
                && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                && Quickshell.env("QT_QPA_PLATFORM") !== "offscreen") {
            root._scanWorkerReqId += 1
            root._scanWorkerPending = true
            root._scanWorkerMeta = {
                rawOutput: rawOutput,
                separator: separator,
                prefix: prefix,
                signature: root._scanSignature
            }
            root._ensureScanWorker().sendMessage({
                reqId: root._scanWorkerReqId,
                rawOutput: rawOutput,
                separator: separator,
                prefix: prefix
            })
            return
        }
        root._cancelScanWorker()
        const staticItems = []
        const animatedItems = []
        const records = sameScan ? previous.paths : rawOutput.split(separator)
        // Scan roots can overlap (the current wallpaper's folder may contain the
        // configured root), so the same file can be printed twice.
        const seen = sameScan ? null : Object.create(null)
        const videoExtensions = new Set([".mp4", ".webm", ".mkv", ".avi", ".mov"])
        for (const record of records) {
            const path = !sameScan && separator === "\n" ? record.trim() : record
            if (!path || (seen && seen[path])) continue
            if (seen) seen[path] = true
            const extension = path.slice(path.lastIndexOf(".")).toLowerCase()
            const isVideo = videoExtensions.has(extension)
            const isGif = extension === ".gif"
            const name = FileUtils.fileNameForPath(path)
            const relativePath = path.startsWith(prefix) ? path.slice(prefix.length) : path
            const kind = isVideo ? "video" : isGif ? "gif" : "static"
            const entry = {
                path: path,
                name: name,
                relativePath: relativePath,
                kind: kind,
                searchKey: `${relativePath} ${name} ${kind}`.toLowerCase()
            }
            // Animated = anything that moves, wherever it lives. A video outside a
            // conventional folder must not vanish from both lists.
            if (isVideo || isGif)
                animatedItems.push(entry)
            else
                staticItems.push(entry)
        }
        if (!sameScan) {
            const sortEntries = items => {
                const paired = items.map(entry => ({
                    key: entry.relativePath.toLowerCase(),
                    rel: entry.relativePath,
                    entry
                }))
                paired.sort((left, right) =>
                    left.key < right.key ? -1 : (left.key > right.key ? 1 : (left.rel < right.rel ? -1 : (left.rel > right.rel ? 1 : 0))))
                for (let i = 0; i < paired.length; ++i)
                    items[i] = paired[i].entry
            }
            sortEntries(staticItems)
            sortEntries(animatedItems)
            // Reuse only the order of an identical scan. Refresh still publishes
            // fresh entries, including when an image was replaced at the same path.
            root._lastScanOrder = { raw: rawOutput, prefix, separator, localeName,
                paths: staticItems.concat(animatedItems).map(entry => entry.path) }
        }
        const staticIndexMap = root._buildPathIndex(staticItems)
        const animatedIndexMap = root._buildPathIndex(animatedItems)
        root._lastRawOutput = rawOutput
        root._applyPathIndex(staticIndexMap, animatedIndexMap)
        if (root._scanSignature && separator === "\0") {
            Wallpapers.setCachedLibraryScan(root._scanSignature, {
                rawOutput,
                prefix,
                scanOrder: root._lastScanOrder,
                staticEntries: staticItems,
                animatedEntries: animatedItems,
                staticIndexMap,
                animatedIndexMap
            })
        }
        root.staticEntries = staticItems
        root.animatedEntries = animatedItems
        root.hasCompletedScan = true
        root.refreshed()
    }

    function _finishScan(): void {
        root.scanning = false
        root.hasCompletedScan = true
        // Observers may synchronously request a newer scan on this transition.
        const pending = root._pendingRefresh
        if (!root.scanning && pending) {
            root.refresh(pending.path, pending.extraPaths, pending.force)
            return
        }
        root._hydrateCachedColorTags()
        if (root._colorTagsRequested && !root.hasColorTagsForCurrentScan && !colorTagsProcess.running)
            root.ensureColorTags()
    }

    Process {
        id: scanProcess
        stdout: StdioCollector {
            onStreamFinished: root.consume(text, "\0")
        }
        onExited: (exitCode, exitStatus) => {
            if (root._scanWorkerPending)
                return
            // One unreadable root makes find exit nonzero even though the other
            // roots produced results — only report empty when nothing was found.
            if (exitCode !== 0 && root.staticEntries.length === 0
                    && root.animatedEntries.length === 0)
                root.refreshed()

            root._finishScan()
        }
        onRunningChanged: {
            // Quickshell reports a failed start without an exited signal.
            if (!running && root.scanning && !root._scanWorkerPending) {
                root._scanSignature = ""
                root._finishScan()
            }
        }
    }

    Process {
        id: silentScanProcess
        property string _syncSignature: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (root.scanning || silentScanProcess._syncSignature !== root._scanSignature)
                    return
                if (text === root._lastRawOutput)
                    return
                if (text.length > 0 || root.staticEntries.length > 0 || root.animatedEntries.length > 0)
                    root.consume(text, "\0")
            }
        }
    }

    Timer {
        id: colorTagsTimer
        interval: 1800
        repeat: false
        onTriggered: root.ensureColorTags()
    }

    Timer {
        id: colorTagsEofTimer
        interval: 50
        repeat: false
        onTriggered: {
            if (colorTagsProcess.exitedSeen && !colorTagsProcess.streamDone) {
                colorTagsProcess.collectedText = tagOutput.text
                colorTagsProcess.streamDone = true
                colorTagsProcess._tryFinalize()
            }
        }
    }

    Process {
        id: colorTagsProcess
        property int revision: 0
        property string cacheKey: ""
        property bool startObserved: false
        property bool exitedSeen: false
        property int exitCodeValue: -1
        property bool streamDone: false
        property string collectedText: ""
        environment: ({
            ALIS_COLOR_TAGS_SCHEME: root._colorTagScheme,
            ALIS_COLOR_TAGS_INVERT_HUE: root._colorTagInvertHue ? "1" : "0"
        })
        stdout: StdioCollector {
            id: tagOutput
            waitForEnd: true
            onStreamFinished: {
                colorTagsEofTimer.stop()
                colorTagsProcess.collectedText = tagOutput.text
                colorTagsProcess.streamDone = true
                colorTagsProcess._tryFinalize()
            }
        }
        function _tryFinalize(): void {
            if (!exitedSeen || !streamDone)
                return
            const envStale = root._colorTagsEnvSig !== root._currentColorTagEnvSig()
            if (revision !== root._scanRevision || envStale) {
                root._colorTagsPendingRefresh = false
                Qt.callLater(() => root.ensureColorTags())
                return
            }
            if (exitCodeValue === 0) {
                try {
                    const tags = JSON.parse(collectedText)
                    if (tags && typeof tags === "object" && !Array.isArray(tags)) {
                        root.colorTagsByPath = tags
                        root._loadedColorTagsKey = cacheKey
                        if (Directories.scriptPath === Quickshell.shellPath("scripts") && cacheKey)
                            Wallpapers.setCachedColorTags(cacheKey, tags)
                    }
                } catch (e) {}
            }
            if (root._colorTagsPendingRefresh) {
                root._colorTagsPendingRefresh = false
                if (root._colorTagsRequested)
                    Qt.callLater(() => root.ensureColorTags())
            }
        }
        onStarted: startObserved = true
        onRunningChanged: {
            if (!running && !startObserved) {
                exitedSeen = true
                exitCodeValue = -1
                streamDone = true
                _tryFinalize()
            }
        }
        onExited: exitCode => {
            exitedSeen = true
            exitCodeValue = exitCode
            if (streamDone) {
                _tryFinalize()
            } else {
                colorTagsEofTimer.restart()
            }
        }
    }
}
