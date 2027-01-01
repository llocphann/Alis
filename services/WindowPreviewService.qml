pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.functions
import "WindowPreviewPolicy.js" as PreviewPolicy

/**
 * WindowPreviewService - cached Niri window previews for Overview/TaskView
 *
 * Strategy:
 * - Pre-capture newly observed windows so the first presentation is immediate
 * - Reuse snapshots for hover/task surfaces without an arbitrary wall-clock TTL
 * - Refresh only the bounded visible window set when Overview opens
 * - Cache in ~/.cache/alis-framework/alis/window-previews/ and clean up on window close/session reset
 */
Singleton {
    id: root

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(...args);
    }

    readonly property string previewDir: Directories.alisCacheDir + "/window-previews"
    readonly property string sessionMarkerPath: previewDir + "/.niri-session"
    readonly property string sessionKey: NiriService.socketPath ?? ""

    // Map of windowId -> { path, timestamp }; timestamp revises URLs on capture.
    property var previewCache: ({})

    property bool initialized: false
    property bool sessionReady: false
    property bool captureRequestedWhileInitializing: false
    property bool forceRefreshRequestedWhileInitializing: false
    property bool capturing: false
    property bool captureAllRequested: false
    property var requestedWindowIds: []
    // Overview is a spatial snapshot, so it may refresh the bounded set of
    // currently visible windows without invalidating the session cache used by
    // hover previews. These IDs bypass needsCapture for one consumed batch.
    property var forceRequestedWindowIds: []
    property var observedWindowIds: []

    // Decoded CPU pixmaps outlive StyledPopup's lazy visual delegate, without
    // holding the popup window or its FBO. At most 12 x 512 x 320 x 4 bytes
    // (~7.5 MiB of pixel data; >2x sharp for Overview tiles) are resident.
    readonly property int overviewWarmLimit: 12
    readonly property int overviewWarmDecodeWidth: 512
    readonly property int overviewWarmDecodeHeight: 320
    property var overviewWarmImages: ({})
    property var overviewWarmOrder: []
    property var overviewWarmRequestedIds: []
    property int warmCacheVersion: 0

    Component {
        id: overviewWarmImageComponent
        Image {
            width: 0
            height: 0
            visible: false
            asynchronous: true
            cache: true
            fillMode: Image.PreserveAspectCrop
            sourceSize: Qt.size(root.overviewWarmDecodeWidth, root.overviewWarmDecodeHeight)
            onStatusChanged: {
                if (status === Image.Ready)
                    root.warmCacheVersion += 1
            }
        }
    }

    function _dropOverviewWarmImage(windowId): void {
        const item = overviewWarmImages[windowId]
        if (item) {
            if (item.image) {
                item.image.source = ""
                item.image.destroy()
            }
            delete overviewWarmImages[windowId]
            root.warmCacheVersion += 1
        }
        overviewWarmOrder = overviewWarmOrder.filter(id => id !== Number(windowId))
    }

    function _clearOverviewWarmImages(): void {
        for (const id of Object.keys(overviewWarmImages)) {
            const img = overviewWarmImages[id]?.image
            if (img) {
                img.source = ""
                img.destroy()
            }
        }
        overviewWarmImages = ({})
        overviewWarmOrder = []
        root.warmCacheVersion += 1
    }

    function _touchOverviewWarmImage(windowId): void {
        const cached = previewCache[windowId]
        if (PreviewPolicy.needsCapture(cached)) {
            root._dropOverviewWarmImage(windowId)
            return
        }
        const url = PreviewPolicy.previewUrl(cached)
        if (!url) {
            root._dropOverviewWarmImage(windowId)
            return
        }
        const previous = overviewWarmImages[windowId]
        if (!previous || previous.url !== url) {
            if (previous && previous.image) {
                previous.image.source = ""
                previous.image.destroy()
            }
            // The singleton is not a QQuickItem. Parenting an Image to it makes
            // Qt warn that the graphical object was not placed in a scene.
            // Keep the predecoder deliberately parentless; the JS cache owns
            // the reference and every lifecycle path explicitly destroy()s it.
            const image = overviewWarmImageComponent.createObject(
                null, { source: url })
            if (!image) {
                delete overviewWarmImages[windowId]
                return
            }
            overviewWarmImages[windowId] = { image: image, url: url }
        }
        overviewWarmOrder = overviewWarmOrder.filter(id => id !== windowId).concat([windowId])
        while (overviewWarmOrder.length > overviewWarmLimit)
            root._dropOverviewWarmImage(overviewWarmOrder[0])
    }

    function _syncOverviewWarmImages(): void {
        for (const id of overviewWarmRequestedIds)
            root._touchOverviewWarmImage(id)
    }

    function warmForOverview(windowIds): void {
        overviewWarmRequestedIds = PreviewPolicy.boundedWindowIds(windowIds, overviewWarmLimit)
        root._syncOverviewWarmImages()
    }

    function isWarmReady(windowId): bool {
        void root.warmCacheVersion
        const entry = overviewWarmImages[windowId]
        if (!entry || !entry.image || entry.image.status !== Image.Ready)
            return false
        const cached = previewCache[windowId]
        const currentUrl = PreviewPolicy.previewUrl(cached)
        return Boolean(currentUrl && entry.url === currentUrl)
    }

    function _primeCachedPreviews(): void {
        if (!NiriService.windowListReady)
            return
        // Warm only a bounded initial set restored from disk; newly completed
        // screenshots are warmed separately at publication time.
        const ids = PreviewPolicy.boundedWindowIds(
            (NiriService.windows ?? []).map(window => window.id), overviewWarmLimit)
        for (const id of ids) {
            if (!PreviewPolicy.needsCapture(previewCache[id]))
                root._touchOverviewWarmImage(id)
        }
    }

    // Debounce: coalesce rapid capture requests (e.g. hovering across multiple dock icons)
    Timer {
        id: captureDebounceTimer
        interval: 100  // 100ms debounce — fast enough to feel instant, slow enough to coalesce
        repeat: false
        onTriggered: root._doCapture()
    }


    signal captureComplete()
    signal previewUpdated(int windowId)

    // Prime missing snapshots from the compositor event stream, rather than
    // starting the first screenshot only after a user hovers Overview.
    Component.onCompleted: root._startPrewarming()

    Connections {
        target: CompositorService
        function onIsNiriChanged(): void {
            root._startPrewarming()
        }
    }

    function _startPrewarming(): void {
        if (!CompositorService.isNiri)
            return
        root.initialize()
        root._observeWindowSet()
    }

    function _observeWindowSet(): void {
        if (!NiriService.windowListReady)
            return
        const ids = (NiriService.windows ?? []).map(window => window.id)
            .filter(id => Number.isSafeInteger(id) && id > 0)
        const previousIds = new Set(observedWindowIds)
        const liveIds = new Set(ids)
        observedWindowIds = ids
        if (typeof root._dropOverviewWarmImage === "function") {
            for (const warmId of Object.keys(overviewWarmImages ?? {})) {
                if (!liveIds.has(Number(warmId)))
                    root._dropOverviewWarmImage(warmId)
            }
        }
        cleanupTimer.restart()
        const newIds = ids.filter(id => !previousIds.has(id))
        for (const id of newIds) {
            if (!PreviewPolicy.needsCapture(previewCache[id]))
                root._touchOverviewWarmImage(id)
        }
        if (newIds.length > 0)
            root.captureForTaskView(newIds)
    }

    function initialize(): void {
        if (initialized) return
        initialized = true
        ensureDirProcess.running = true
    }

    function _resumeRequestedCapture(): void {
        if (forceRefreshRequestedWhileInitializing) {
            forceRefreshRequestedWhileInitializing = false
            root.captureAllWindows()
        }
        if (!captureRequestedWhileInitializing)
            return
        captureRequestedWhileInitializing = false
        captureDebounceTimer.restart()
    }

    function _queueWindowIds(windowIds): void {
        if (windowIds === null || windowIds === undefined) {
            captureAllRequested = true
            requestedWindowIds = []
            return
        }
        if (captureAllRequested || !Array.isArray(windowIds))
            return
        const merged = new Set(requestedWindowIds)
        for (const rawId of windowIds) {
            const id = Number(rawId)
            if (Number.isFinite(id) && id > 0)
                merged.add(id)
        }
        requestedWindowIds = Array.from(merged)
    }

    function _queueForcedWindowIds(windowIds): void {
        if (!Array.isArray(windowIds))
            return
        const merged = new Set(forceRequestedWindowIds)
        for (const rawId of windowIds) {
            const id = Number(rawId)
            if (Number.isSafeInteger(id) && id > 0)
                merged.add(id)
        }
        forceRequestedWindowIds = Array.from(merged)
    }

    function _hasPendingCaptureRequest(): bool {
        return captureAllRequested
            || requestedWindowIds.length > 0
            || forceRequestedWindowIds.length > 0
    }

    function _clearCaptureRequest(): void {
        captureAllRequested = false
        requestedWindowIds = []
        forceRequestedWindowIds = []
    }

    function _pendingRequestNeedsCapture(): bool {
        if (forceRequestedWindowIds.length > 0)
            return true
        const currentIds = captureAllRequested
            ? (NiriService.windows ?? []).map(window => window.id)
            : requestedWindowIds
        for (const id of currentIds) {
            if (PreviewPolicy.needsCapture(previewCache[id]))
                return true
        }
        return false
    }

    function _resetForCurrentSession(): void {
        sessionResetProcess.running = true
    }

    function _completeSessionReset(): void {
        root._clearOverviewWarmImages()
        root.previewCache = ({})
        root.sessionReady = true
        if (root.sessionKey.length > 0)
            sessionFileView.setText(root.sessionKey + "\n")
        root.captureComplete()
        root._resumeRequestedCapture()
    }

    Process {
        id: ensureDirProcess
        property bool startObserved: false
        command: ["/usr/bin/mkdir", "-p", root.previewDir]
        onRunningChanged: {
            if (ensureDirProcess.running) {
                ensureDirProcess.startObserved = false
                return
            }
            if (ensureDirProcess.startObserved)
                return

            console.warn("[WindowPreviewService] preview directory helper failed to start")
            root._readSessionMarker()
        }
        onStarted: ensureDirProcess.startObserved = true
        onExited: root._readSessionMarker()
    }

    function _readSessionMarker(): void {
        if (!root.initialized || root.sessionReady || sessionFileView.readPending)
            return
        sessionFileView.readPending = true
        sessionFileView.reload()
    }

    FileView {
        id: sessionFileView
        property bool readPending: false
        path: root.sessionMarkerPath
        blockLoading: false
        atomicWrites: true
        printErrors: false

        onLoaded: {
            if (!sessionFileView.readPending)
                return
            sessionFileView.readPending = false
            const previousKey = sessionFileView.text().trim()
            if (root.sessionKey.length > 0 && previousKey === root.sessionKey)
                scanProcess.running = true
            else
                root._resetForCurrentSession()
        }

        onLoadFailed: {
            if (!sessionFileView.readPending)
                return
            sessionFileView.readPending = false
            if (root.initialized && !root.sessionReady)
                root._resetForCurrentSession()
        }
    }

    Process {
        id: sessionResetProcess
        property bool startObserved: false
        command: [
            "/usr/bin/find", root.previewDir,
            "-maxdepth", "1", "-type", "f",
            "-name", "window-*.png", "-delete"
        ]
        onRunningChanged: {
            if (sessionResetProcess.running) {
                sessionResetProcess.startObserved = false
                return
            }
            if (sessionResetProcess.startObserved)
                return

            console.warn("[WindowPreviewService] session reset helper failed to start")
            root._completeSessionReset()
        }
        onStarted: sessionResetProcess.startObserved = true
        onExited: {
            root._completeSessionReset()
        }
    }

    Process {
        id: scanProcess
        property bool startObserved: false
        command: ["/usr/bin/ls", "-1", root.previewDir]
        stdout: SplitParser {
            onRead: data => {
                const filename = data.trim()
                const match = filename.match(/^window-(\d+)\.png$/)
                if (match) {
                    const id = parseInt(match[1])
                    root.previewCache[id] = {
                        path: root.previewDir + "/" + filename,
                        timestamp: Date.now()
                    }
                }
            }
        }
        onRunningChanged: {
            if (scanProcess.running) {
                scanProcess.startObserved = false
                return
            }
            if (scanProcess.startObserved)
                return

            console.warn("[WindowPreviewService] preview cache scan failed to start")
            root.cleanupOrphans()
            root.previewCache = Object.assign({}, root.previewCache)
            root.sessionReady = true
            root._primeCachedPreviews()
            root._syncOverviewWarmImages()
            root.captureComplete()
            root._resumeRequestedCapture()
        }
        onStarted: scanProcess.startObserved = true
        onExited: {
            _log("[WindowPreviewService] Loaded", Object.keys(root.previewCache).length, "cached previews")
            root.cleanupOrphans()
            root.previewCache = Object.assign({}, root.previewCache)
            root.sessionReady = true
            root._primeCachedPreviews()
            root._syncOverviewWarmImages()
            root.captureComplete()
            root._resumeRequestedCapture()
        }
    }

    // Remove previews only against an authoritative compositor window list.
    function cleanupOrphans(): void {
        if (!NiriService.windowListReady)
            return
        const windows = NiriService.windows ?? []
        const windowIds = new Set(windows.map(w => w.id))

        const toDelete = []
        for (const id in previewCache) {
            if (!windowIds.has(parseInt(id))) {
                toDelete.push(id)
            }
        }

        if (toDelete.length > 0) {
            for (const id of toDelete) {
                delete previewCache[id]
                root._dropOverviewWarmImage(id)
            }
            overviewWarmRequestedIds = overviewWarmRequestedIds.filter(id => windowIds.has(id))
            previewCache = Object.assign({}, previewCache)

            if (typeof orphanUnlinkTimer !== "undefined" && orphanUnlinkTimer) {
                const pending = new Set(root._pendingOrphanUnlinkIds ?? [])
                for (const id of toDelete)
                    pending.add(Number(id))
                root._pendingOrphanUnlinkIds = Array.from(pending)
                orphanUnlinkTimer.restart()
            } else {
                // Delete files immediately when timer is unavailable (lightweight harness)
                const cmd = ["/usr/bin/rm", "-f"]
                for (const id of toDelete) {
                    cmd.push(root.previewDir + "/window-" + id + ".png")
                }
                Quickshell.execDetached(cmd)
            }
        }
    }

    property var _pendingOrphanUnlinkIds: []

    Timer {
        id: orphanUnlinkTimer
        interval: 400
        repeat: false
        onTriggered: {
            const ids = (root._pendingOrphanUnlinkIds ?? []).filter(
                id => Number.isSafeInteger(id) && id > 0 && !root.previewCache[id]
            )
            root._pendingOrphanUnlinkIds = []
            if (ids.length === 0)
                return
            const cmd = ["/usr/bin/rm", "-f"]
            for (const id of ids)
                cmd.push(root.previewDir + "/window-" + id + ".png")
            Quickshell.execDetached(cmd)
        }
    }



    // Called when TaskView/dock preview opens - debounced to coalesce rapid hover events
    function captureForTaskView(windowIds = null): void {
        root._queueWindowIds(windowIds)
        if (!initialized) initialize()

        // Always emit captureComplete immediately so cached previews show instantly
        root.captureComplete()

        if (!sessionReady) {
            captureRequestedWhileInitializing = true
            return
        }

        if (capturing) return

        // A prior capture is a cache hit even after hours of idle.
        if (!root._pendingRequestNeedsCapture()) {
            root._clearCaptureRequest()
            return
        }

        captureDebounceTimer.restart()
    }

    // Unlike a hover preview, Overview represents the current workspace state.
    // Keep the cached image on screen immediately, then refresh only the bounded
    // set of visible window IDs so long-lived Kitty/browser windows do not keep
    // the snapshot they happened to have when they were first created.
    function refreshForOverview(windowIds): void {
        const ids = PreviewPolicy.boundedWindowIds(windowIds, overviewWarmLimit)
        if (ids.length === 0)
            return

        root.warmForOverview(ids)
        root._queueForcedWindowIds(ids)
        if (!initialized) initialize()

        root.captureComplete()

        if (!sessionReady) {
            captureRequestedWhileInitializing = true
            return
        }

        if (capturing)
            return

        captureDebounceTimer.restart()
    }

    // Internal: actual capture logic, called after debounce
    function _doCapture(): void {
        if (capturing || (typeof GlobalStates !== "undefined" && Boolean(GlobalStates.screenLocked))) return

        const allWindows = NiriService.windows ?? []
        const requestedIds = new Set(root.requestedWindowIds)
        const forcedIds = new Set(root.forceRequestedWindowIds)
        const captureEverything = root.captureAllRequested
        root._clearCaptureRequest()
        const windows = captureEverything
            ? allWindows
            : allWindows.filter(window =>
                requestedIds.has(window.id) || forcedIds.has(window.id))
        if (windows.length === 0) return

        const openIds = new Set(allWindows.map(w => Number(w?.id ?? 0)).filter(id => Number.isFinite(id) && id > 0))
        const idsToCapture = []

        for (const win of windows) {
            const winId = Number(win?.id ?? 0)
            if (!Number.isFinite(winId) || winId <= 0 || !openIds.has(winId))
                continue
            const cached = previewCache[winId]
            // Normal requests only fill missing previews. Overview may force one
            // bounded visible ID so an existing snapshot can be refreshed.
            if (forcedIds.has(winId) || PreviewPolicy.needsCapture(cached)) {
                idsToCapture.push(winId)
            }
        }

        if (idsToCapture.length === 0) {
            root.captureComplete()
            return
        }

        _log("[WindowPreviewService] Capturing", idsToCapture.length, "windows")
        capturing = true
        if (!NiriService.niriV2612Compositor)
            Cliphist.suppressRefresh = true

        // Invoke timeout + bash directly (no fish -> bash -> timeout re-exec nesting).
        const rawTimeout = typeof Quickshell.env === "function"
            ? Number(Quickshell.env("ALIS_WINDOW_PREVIEW_CAPTURE_TIMEOUT_SECONDS"))
            : 0
        const timeoutSeconds = Number.isFinite(rawTimeout) && rawTimeout >= 1 ? Math.round(rawTimeout) : 90
        const cmd = [
            "/usr/bin/env", "ALIS_CAPTURE_WINDOWS_TIMEOUT_ACTIVE=1",
            "/usr/bin/timeout", "--signal=TERM", "--kill-after=5s", `${timeoutSeconds}s`,
            "/usr/bin/bash", Quickshell.shellPath("scripts/capture-windows.sh")
        ]
        for (const id of idsToCapture) {
            cmd.push(id.toString())
        }

        captureProcess.idsToCapture = idsToCapture
        captureProcess.publishedIds = []
        captureProcess.skippedIds = []
        captureProcess.captureSessionKey = root.sessionKey
        captureProcess.command = cmd
        captureProcess.running = true
    }

    // The capture script writes each PNG by atomic rename and immediately
    // reports it on stdout. Publish that window before clipboard cleanup and
    // before slower members of the same batch finish.
    function _publishCapturedPreview(windowId: int): void {
        if (!root.capturing || !captureProcess.idsToCapture.includes(windowId)
                || captureProcess.publishedIds.includes(windowId)
                || captureProcess.captureSessionKey !== root.sessionKey
                || !(NiriService.windows ?? []).some(window => window.id === windowId))
            return

        const path = root.previewDir + "/window-" + windowId + ".png"
        const previous = root.previewCache[windowId]
        root.previewCache[windowId] = {
            path: path,
            timestamp: PreviewPolicy.nextRevision(previous?.timestamp, Date.now())
        }
        captureProcess.publishedIds = captureProcess.publishedIds.concat([windowId])
        root.previewCache = Object.assign({}, root.previewCache)
        // Decode immediately, even before Overview has been opened once.
        // The bounded resident cache survives the popup's LazyLoader teardown.
        root._touchOverviewWarmImage(windowId)
        root.previewUpdated(windowId)
    }

    function _handleCaptureOutput(line: string): void {
        const trimmed = String(line).trim()
        const match = trimmed.match(/^PREVIEW_READY ([1-9][0-9]*)$/)
        if (match) {
            root._publishCapturedPreview(Number(match[1]))
            return
        }
        const skipMatch = trimmed.match(/^PREVIEW_SKIPPED ([1-9][0-9]*)$/)
        if (skipMatch) {
            const skippedId = Number(skipMatch[1])
            if (root.capturing && captureProcess.idsToCapture.includes(skippedId)) {
                const existing = Array.isArray(captureProcess.skippedIds) ? captureProcess.skippedIds : []
                if (!existing.includes(skippedId))
                    captureProcess.skippedIds = existing.concat([skippedId])
            }
            return
        }
        root._log("[WindowPreviewService:capture]", line)
    }

    // Recover completion records which QProcess may flush only at exit. The
    // helper returns zero only when every explicitly requested PNG was
    // successfully published by atomic rename (and exit code 2 when one or
    // more windows closed before/during capture).
    function _completeCapture(exitCode: int, exitStatus: var): void {
        const skippedSet = new Set((captureProcess.skippedIds ?? []).map(id => Number(id)))
        if (exitCode === 0) {
            for (const id of captureProcess.idsToCapture) {
                if (!skippedSet.has(Number(id)))
                    root._publishCapturedPreview(id)
            }
        } else if (exitCode === 2) {
            root._log("[WindowPreviewService] capture skipped closed/unavailable window", exitCode, exitStatus)
        } else {
            const openIds = new Set(
                (NiriService.windows ?? [])
                    .map(w => Number(w?.id ?? 0))
                    .filter(id => Number.isFinite(id) && id > 0)
            )
            const missingOpenWindow = (captureProcess.idsToCapture ?? []).some(
                id => openIds.has(Number(id))
                    && !skippedSet.has(Number(id))
                    && !(captureProcess.publishedIds ?? []).includes(Number(id))
            )
            if (missingOpenWindow
                    && !(typeof GlobalStates !== "undefined" && Boolean(GlobalStates.screenLocked))) {
                console.warn("[WindowPreviewService] capture process failed", exitCode, exitStatus)
            } else {
                root._log("[WindowPreviewService] capture skipped closed/unavailable window", exitCode, exitStatus)
            }
        }
        const didPublish = (captureProcess.publishedIds?.length ?? 0) > 0 || exitCode === 0
        const wasSuppressed = Cliphist.suppressRefresh
        capturing = false
        captureProcess.idsToCapture = []
        captureProcess.publishedIds = []
        captureProcess.skippedIds = []
        captureProcess.captureSessionKey = ""
        root.cleanupOrphans()
        Cliphist.suppressRefresh = false
        if (didPublish && wasSuppressed)
            Cliphist.refresh()
        root.captureComplete()
        if (root._hasPendingCaptureRequest() && !(typeof GlobalStates !== "undefined" && Boolean(GlobalStates.screenLocked)))
            captureDebounceTimer.restart()
    }

    // Capture ALL windows (force refresh)
    function captureAllWindows(): void {
        if (capturing) return
        if (typeof GlobalStates !== "undefined" && Boolean(GlobalStates.screenLocked)) {
            root.forceRefreshRequestedWhileInitializing = true
            return
        }

        if (!initialized) initialize()
        if (!sessionReady) {
            forceRefreshRequestedWhileInitializing = true
            return
        }

        const ids = (NiriService.windows ?? [])
            .map(w => Number(w?.id ?? 0))
            .filter(id => Number.isFinite(id) && id > 0)
        if (ids.length === 0) return

        _log("[WindowPreviewService] Force capturing all", ids.length, "windows")
        capturing = true
        Cliphist.suppressRefresh = true

        captureProcess.idsToCapture = ids
        captureProcess.publishedIds = []
        captureProcess.skippedIds = []
        captureProcess.captureSessionKey = root.sessionKey
        const rawTimeout = typeof Quickshell.env === "function"
            ? Number(Quickshell.env("ALIS_WINDOW_PREVIEW_CAPTURE_TIMEOUT_SECONDS"))
            : 0
        const timeoutSeconds = Number.isFinite(rawTimeout) && rawTimeout >= 1 ? Math.round(rawTimeout) : 90
        const cmd = [
            "/usr/bin/env", "ALIS_CAPTURE_WINDOWS_TIMEOUT_ACTIVE=1",
            "/usr/bin/timeout", "--signal=TERM", "--kill-after=5s", `${timeoutSeconds}s`,
            "/usr/bin/bash", Quickshell.shellPath("scripts/capture-windows.sh")
        ]
        // Pass the exact snapshot of requested IDs. The helper now fails if
        // even one ID is no longer available, so clean exit cannot falsely
        // publish a file left behind by a previous capture.
        for (const id of ids)
            cmd.push(id.toString())
        captureProcess.command = cmd
        captureProcess.running = true
    }

    Process {
        id: captureProcess
        property var idsToCapture: []
        property var publishedIds: []
        property var skippedIds: []
        property string captureSessionKey: ""
        property bool startObserved: false

        stdout: SplitParser {
            onRead: line => root._handleCaptureOutput(line)
        }
        stderr: SplitParser {
            onRead: (line) => _log("[WindowPreviewService:capture][err]", line)
        }

        onRunningChanged: {
            if (captureProcess.running) {
                captureProcess.startObserved = false
                return
            }
            if (captureProcess.startObserved)
                return

            console.warn("[WindowPreviewService] capture process failed to start")
            root.capturing = false
            idsToCapture = []
            publishedIds = []
            skippedIds = []
            captureSessionKey = ""
            Cliphist.suppressRefresh = false
            Cliphist.refresh()
            root.captureComplete()
            if (root._hasPendingCaptureRequest())
                captureDebounceTimer.restart()
        }
        onStarted: captureProcess.startObserved = true

        onExited: (exitCode, exitStatus) => root._completeCapture(exitCode, exitStatus)
    }

    Connections {
        target: GlobalStates
        enabled: root.initialized
        function onScreenLockedChanged(): void {
            if (!Boolean(GlobalStates.screenLocked)) {
                root._resumeRequestedCapture()
                if (root._hasPendingCaptureRequest())
                    captureDebounceTimer.restart()
            }
        }
    }

    Connections {
        target: MemoryPressureService
        function onPressureExceeded(): void {
            if (!GlobalStates.overviewOpen)
                root._clearOverviewWarmImages()
        }
    }

    // Clean up and queue newly opened windows without firing on geometry/focus churn
    Connections {
        target: NiriService
        enabled: root.initialized  // Skip event processing until initialized

        function onWindowOpened(_window): void {
            root._observeWindowSet()
        }
        function onWindowClosed(_window): void {
            root._observeWindowSet()
        }
        function onWindowListReadyChanged(): void {
            if (NiriService.windowListReady)
                root._observeWindowSet()
            else
                root.observedWindowIds = []
        }
    }

    Timer {
        id: cleanupTimer
        interval: 1000
        onTriggered: root.cleanupOrphans()
    }

    // Public API
    function getPreviewUrl(windowId: int): string {
        return PreviewPolicy.previewUrl(previewCache[windowId])
    }

    function hasPreview(windowId: int): bool {
        return !PreviewPolicy.needsCapture(previewCache[windowId])
    }

    function clearPreviews(): void {
        root._clearOverviewWarmImages()
        Quickshell.execDetached(["/usr/bin/rm", "-rf", previewDir])
        previewCache = {}
    }
}
