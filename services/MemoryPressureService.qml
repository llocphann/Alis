pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services

// Memory pressure monitoring for JSGCHeap accumulation (#164).
// Qt's V4 JS engine creates memfd mappings that persist as "(deleted)" after
// Loader teardown. This service monitors that accumulation and notifies the
// user when a restart would help reclaim memory.
Singleton {
    id: root

    // ── Config ────────────────────────────────────────────────────────────
    readonly property bool enabled: Config.options?.performance?.memoryMonitoring ?? true
    readonly property bool notifyEnabled: Config.options?.performance?.memoryWarningNotification ?? false
    readonly property int deletedMappingsThreshold: {
        const configured = Number(Config.options?.performance?.jsgcThreshold)
        return Number.isFinite(configured) && configured > 0
            ? Math.max(1, Math.round(configured)) : 300
    }
    readonly property int pssAnonThresholdMb: 900
    readonly property real vramRatioThreshold: 0.85
    readonly property int checkIntervalMs: 120000  // check every 2 min

    // ── State ─────────────────────────────────────────────────────────────
    property int currentDeletedMappings: 0
    property int currentTotalMappings: 0
    property int currentPssAnonMb: 0
    property int currentSwapPssMb: 0
    readonly property int currentCommittedAnonMb: root.currentPssAnonMb + root.currentSwapPssMb
    property int currentRssMb: 0
    property int smapsRevision: 0
    property int currentVramUsedMb: 0
    property int currentVramTotalMb: 0
    property real currentVramRatio: 0
    property int currentQsVramUsedMb: 0
    property bool notificationShown: false
    property bool userDismissed: false

    // ── Public API ────────────────────────────────────────────────────────
    function forceGc(): void {
        gc()
        _log("gc() forced")
    }

    function refreshStats(): void {
        if (root.enabled)
            root._checkMemoryPressure()
    }

    function reclaimNow(): void {
        root._lastPressureSignalMs = Date.now()
        root.pressureExceeded()
        root.forceGc()
        if (root.enabled) {
            Qt.callLater(() => root._checkMemoryPressure())
            _reclaimRefreshTimer.restart()
        }
    }

    function restart(): void {
        _log("user requested restart")
        Notifications.sendInternal({
            summary: "Alis",
            body: Translation.tr("Restarting shell..."),
            appName: "Shell",
            transient: true,
        })
        // Small delay so notification shows
        Qt.callLater(() => {
            Quickshell.execDetached(["systemctl", "--user", "restart", "alis.service"])
        })
    }

    function dismiss(): void {
        root.userDismissed = true
        root.notificationShown = false
        _log("user dismissed memory warning")
    }

    function reset(): void {
        root.userDismissed = false
        root.notificationShown = false
        _log("reset state")
    }

    function getStats(): string {
        if (root.enabled && root.currentTotalMappings === 0)
            root._checkMemoryPressure()
        return JSON.stringify({
            deletedMappings: root.currentDeletedMappings,
            totalMappings: root.currentTotalMappings,
            threshold: root.deletedMappingsThreshold,
            pssAnonMb: root.currentPssAnonMb,
            swapPssMb: root.currentSwapPssMb,
            committedAnonMb: root.currentCommittedAnonMb,
            pssAnonThresholdMb: root.pssAnonThresholdMb,
            rssMb: root.currentRssMb,
            vramUsedMb: root.currentVramUsedMb,
            vramTotalMb: root.currentVramTotalMb,
            vramRatio: Number(root.currentVramRatio.toFixed(3)),
            vramRatioThreshold: root.vramRatioThreshold,
            qsVramUsedMb: root.currentQsVramUsedMb,
            notificationShown: root.notificationShown,
            userDismissed: root.userDismissed,
            enabled: root.enabled,
            notifyEnabled: root.notifyEnabled
        })
    }

    // ── Internal ──────────────────────────────────────────────────────────
    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1")
            console.log("[MemoryPressure]", ...args)
    }

    property double _lastPressureSignalMs: 0
    property double _lastIdleGcMs: 0
    property double _lastAppReclaimGcMs: 0
    property int _lastAutoGcDeletedCount: 0
    signal pressureExceeded()

    // Debounced, rate-limited GC triggered after heavy panel eviction or pressure events
    // so unloaded QML trees/pixmaps actually release instead of lingering in JSGCHeap.
    function requestIdleGc(): void {
        if (!root.enabled)
            return
        const nowMs = Date.now()
        if (nowMs - root._lastIdleGcMs < 30000)
            return
        _idleGcTimer.restart()
    }

    // Prompt GC after explicit workspace/app unload (quit or close without tray)
    // so freed QML trees, textures, and JS caches actually return pages to OS.
    function requestAppReclaimGc(): void {
        const nowMs = Date.now()
        if (nowMs - root._lastAppReclaimGcMs < 2500 && _appReclaimGcTimer.running)
            return
        _appReclaimGcTimer.restart()
    }

    function _applyMapsText(rawText: string): void {
        let deleted = 0
        let total = 0
        const text = String(rawText ?? "")
        let start = 0
        while (start <= text.length) {
            const newline = text.indexOf("\n", start)
            const end = newline >= 0 ? newline : text.length
            const heap = text.indexOf("JSGCHeap", start)
            if (heap >= 0 && heap < end) {
                // Skip non-writable PROT_NONE (---p) guard pages split out by QV4 GC;
                // counting them turns GC reclamation itself into an apparent mapping leak.
                const line = text.slice(start, end)
                const firstSpace = line.indexOf(" ")
                const permsStart = firstSpace >= 0 ? firstSpace + 1 : -1
                const perms = permsStart >= 0 ? line.slice(permsStart, permsStart + 4) : ""
                if (perms.indexOf("w") >= 0) {
                    total++
                    if (text.indexOf("deleted", start) >= 0 && text.indexOf("deleted", start) < end)
                        deleted++
                }
            }
            if (newline < 0)
                break
            start = newline + 1
        }

        root.currentDeletedMappings = deleted
        root.currentTotalMappings = total

        const nowMs = Date.now()
        const softThreshold = Math.max(24, Math.floor(root.deletedMappingsThreshold * 0.45))
        if (deleted >= root.deletedMappingsThreshold) {
            _log("threshold exceeded:", deleted, ">=", root.deletedMappingsThreshold)
            if (nowMs - root._lastPressureSignalMs >= 60000) {
                root._lastPressureSignalMs = nowMs
                root.pressureExceeded()
            }
            if (nowMs - root._lastIdleGcMs >= 60000 && !_idleGcTimer.running)
                _idleGcTimer.restart()
            root._notifyUser()
        } else if (deleted >= softThreshold
                && (deleted - root._lastAutoGcDeletedCount >= 24 || nowMs - root._lastIdleGcMs >= 600000)) {
            root._lastAutoGcDeletedCount = deleted
            if (!_idleGcTimer.running)
                _idleGcTimer.restart()
            _log("scheduled soft-threshold gc() for writable mappings:", deleted)
        }
    }

    function _applySmapsRollupText(rawText: string): void {
        let pssAnonKb = 0
        let swapPssKb = 0
        let rssKb = 0
        const text = String(rawText ?? "")
        for (const line of text.split("\n")) {
            if (line.startsWith("Pss_Anon:")) {
                const m = line.match(/(\d+)/)
                if (m)
                    pssAnonKb = Number(m[1]) || 0
            } else if (line.startsWith("SwapPss:")) {
                const m = line.match(/(\d+)/)
                if (m)
                    swapPssKb = Number(m[1]) || 0
            } else if (line.startsWith("Rss:")) {
                const m = line.match(/(\d+)/)
                if (m)
                    rssKb = Number(m[1]) || 0
            }
        }
        root.currentPssAnonMb = Math.round(pssAnonKb / 1024)
        root.currentSwapPssMb = Math.round(swapPssKb / 1024)
        root.currentRssMb = Math.round(rssKb / 1024)
    }

    readonly property var _vramCards: ["card1", "card0", "card2"]
    property int _vramCardIndex: -1
    property int _vramProbeIdx: -1
    property bool _vramProbeFromCache: false
    property real _vramPendingTotalBytes: 0
    property int _qsVramFd: -1
    property int _qsVramScanFd: -1
    readonly property int _qsVramScanMaxFd: 256
    property bool _qsVramScanFromCache: false
    property int _qsVramMissBackoffTicks: 0
    readonly property int _qsVramMissBackoffMax: 15

    function _parseFdinfoVramKb(rawText: string): real {
        const text = String(rawText ?? "")
        if (text.indexOf("drm-memory-vram:") < 0 && text.indexOf("drm-resident-vram:") < 0)
            return -1
        const m = text.match(/drm-(?:memory|resident)-vram:\s*(\d+)(?:\s*([a-zA-Z]+))?/)
        if (!m)
            return -1
        const val = Number(m[1]) || 0
        const unit = String(m[2] ?? "").toLowerCase()
        if (unit === "gib")
            return val * 1024 * 1024
        if (unit === "mib")
            return val * 1024
        if (unit === "b")
            return val / 1024
        return val
    }

    function _startQsVramRead(): void {
        if (root._qsVramFd >= 0) {
            root._qsVramScanFd = root._qsVramFd
            root._qsVramScanFromCache = true
            root._triggerAsyncFileView(qsFdinfoFile, `/proc/self/fdinfo/${root._qsVramFd}`)
            return
        }
        if (root._qsVramMissBackoffTicks > 0) {
            root._qsVramMissBackoffTicks--
            return
        }
        root._qsVramScanFromCache = false
        root._qsVramScanFd = 3
        root._triggerAsyncFileView(qsFdinfoFile, "/proc/self/fdinfo/3")
    }

    function _advanceQsVramScan(failedFd: int): void {
        if (failedFd !== root._qsVramScanFd)
            return
        if (root._qsVramScanFromCache) {
            root._qsVramScanFromCache = false
            root._qsVramFd = -1
            root._qsVramScanFd = 3
            Qt.callLater(() => {
                if (root.enabled && root._qsVramScanFd === 3)
                    root._triggerAsyncFileView(qsFdinfoFile, "/proc/self/fdinfo/3")
            })
            return
        }
        const nextFd = failedFd + 1
        if (nextFd <= root._qsVramScanMaxFd) {
            root._qsVramScanFd = nextFd
            Qt.callLater(() => {
                if (root.enabled && root._qsVramScanFd === nextFd)
                    root._triggerAsyncFileView(qsFdinfoFile, `/proc/self/fdinfo/${nextFd}`)
            })
        } else {
            root._qsVramScanFd = -1
            root._qsVramFd = -1
            root._qsVramMissBackoffTicks = root._qsVramMissBackoffMax
            root.currentQsVramUsedMb = 0
            Qt.callLater(() => {
                if (root._qsVramScanFd === -1)
                    qsFdinfoFile.path = ""
            })
        }
    }

    function _onQsFdinfoLoaded(rawText: string): void {
        const fd = root._qsVramScanFd
        if (fd < 0 || qsFdinfoFile.path !== `/proc/self/fdinfo/${fd}`)
            return
        const kb = root._parseFdinfoVramKb(rawText)
        if (kb >= 0) {
            root._qsVramFd = fd
            root._qsVramScanFromCache = false
            root._qsVramMissBackoffTicks = 0
            root.currentQsVramUsedMb = Math.round(kb / 1024)
            return
        }
        root._advanceQsVramScan(fd)
    }

    function _triggerAsyncFileView(fv, targetPath: string): void {
        if (fv.path !== targetPath)
            fv.path = targetPath
        else
            fv.reload()
    }

    function _vramPath(idx: int, leaf: string): string {
        const card = root._vramCards[idx]
        return card ? `/sys/class/drm/${card}/device/${leaf}` : ""
    }

    function _startVramRead(): void {
        if (root._vramCardIndex >= 0 && root._vramCardIndex < root._vramCards.length) {
            root._vramProbeIdx = root._vramCardIndex
            root._vramProbeFromCache = true
            root._triggerAsyncFileView(vramTotalFile, root._vramPath(root._vramCardIndex, "mem_info_vram_total"))
            return
        }
        root._vramProbeFromCache = false
        root._vramProbeIdx = 0
        root._triggerAsyncFileView(vramTotalFile, root._vramPath(0, "mem_info_vram_total"))
    }

    function _onVramTotalLoaded(rawText: string): void {
        const idx = root._vramProbeIdx
        if (idx < 0 || idx >= root._vramCards.length)
            return
        if (vramTotalFile.path !== root._vramPath(idx, "mem_info_vram_total"))
            return
        const tot = Number(String(rawText ?? "").trim()) || 0
        if (tot > 0) {
            root._vramCardIndex = idx
            root._vramProbeFromCache = false
            root._vramPendingTotalBytes = tot
            root._triggerAsyncFileView(vramUsedFile, root._vramPath(idx, "mem_info_vram_used"))
            return
        }
        root._advanceVramProbe(idx)
    }

    function _advanceVramProbe(failedIdx: int): void {
        if (failedIdx !== root._vramProbeIdx)
            return
        if (root._vramProbeFromCache) {
            root._vramProbeFromCache = false
            root._vramCardIndex = -1
            if (failedIdx !== 0) {
                root._vramProbeIdx = 0
                Qt.callLater(() => {
                    if (root.enabled && root._vramProbeIdx === 0)
                        root._triggerAsyncFileView(vramTotalFile, root._vramPath(0, "mem_info_vram_total"))
                })
                return
            }
        }
        const nextIdx = failedIdx + 1
        if (nextIdx < root._vramCards.length) {
            root._vramProbeIdx = nextIdx
            Qt.callLater(() => {
                if (root.enabled && root._vramProbeIdx === nextIdx)
                    root._triggerAsyncFileView(vramTotalFile, root._vramPath(nextIdx, "mem_info_vram_total"))
            })
        } else {
            root._vramProbeIdx = -1
            root._vramCardIndex = -1
            root._vramPendingTotalBytes = 0
            root.currentVramTotalMb = 0
            root.currentVramUsedMb = 0
            root.currentVramRatio = 0
            Qt.callLater(() => {
                if (root._vramProbeIdx === -1)
                    vramTotalFile.path = ""
            })
        }
    }

    function _onVramUsedLoaded(rawText: string): void {
        const idx = root._vramCardIndex
        if (idx < 0 || idx !== root._vramProbeIdx)
            return
        if (vramUsedFile.path !== root._vramPath(idx, "mem_info_vram_used"))
            return
        const totalBytes = root._vramPendingTotalBytes
        const usedBytes = Number(String(rawText ?? "").trim()) || 0
        root.currentVramTotalMb = totalBytes > 0 ? Math.round(totalBytes / (1024 * 1024)) : 0
        root.currentVramUsedMb = totalBytes > 0 ? Math.round(usedBytes / (1024 * 1024)) : 0
        root.currentVramRatio = totalBytes > 0 ? Math.max(0, Math.min(1, usedBytes / totalBytes)) : 0
        root._evaluateAnonVramPressure()
    }

    function _onVramUsedFailed(): void {
        const failedIdx = root._vramCardIndex
        if (failedIdx < 0)
            return
        root._vramCardIndex = -1
        root._vramProbeIdx = failedIdx
        root._advanceVramProbe(failedIdx)
    }

    function _evaluateAnonVramPressure(): void {
        if (!root.enabled)
            return
        const nowMs = Date.now()
        const anonExceeded = root.currentCommittedAnonMb >= root.pssAnonThresholdMb
        const vramExceeded = root.currentVramTotalMb > 0 && root.currentVramRatio >= root.vramRatioThreshold
        if (anonExceeded || vramExceeded) {
            _log("anon/vram pressure exceeded:",
                "pssAnonMb=", root.currentPssAnonMb,
                "swapPssMb=", root.currentSwapPssMb,
                "committedAnonMb=", root.currentCommittedAnonMb,
                "vramRatio=", root.currentVramRatio.toFixed(2))
            if (nowMs - root._lastPressureSignalMs >= 60000) {
                root._lastPressureSignalMs = nowMs
                root.pressureExceeded()
            }
            if (nowMs - root._lastIdleGcMs >= 60000 && !_idleGcTimer.running)
                _idleGcTimer.restart()
        }
    }

    property bool _mapsReloadPending: false
    property double _mapsReloadStartedMs: 0

    function _checkMemoryPressure(): void {
        if (!root.enabled)
            return
        root._triggerAsyncFileView(smapsRollupFile, "/proc/self/smaps_rollup")
        root._startVramRead()
        root._startQsVramRead()
        const nowMs = Date.now()
        if (root._mapsReloadPending && (nowMs - root._mapsReloadStartedMs) < 30000)
            return
        root._mapsReloadPending = true
        root._mapsReloadStartedMs = nowMs
        try {
            mapsFile.reload()
        } catch (error) {
            root._mapsReloadPending = false
            root.currentDeletedMappings = 0
            root.currentTotalMappings = 0
            root._log("maps read failed", error)
        }
    }

    function _notifyUser(): void {
        if (!root.enabled) { _log("threshold hit, monitoring disabled"); return }
        if (!root.notifyEnabled) { _log("threshold hit, notification disabled"); return }
        if (root.notificationShown || root.userDismissed) return

        root.notificationShown = true
        const mbEstimate = Math.round(root.currentDeletedMappings * 0.5)  // ~0.5 MB per mapping

        Notifications.sendInternal({
            summary: "Alis",
            body: Translation.tr("Memory usage is high (~%1 MB accumulated). A restart would free it. Run: alis memory restart").arg(mbEstimate),
            urgency: "critical",
            appName: "Shell",
        })
        _log("notified user, estimated leak:", mbEstimate, "MB")
    }

    // ── Timers ────────────────────────────────────────────────────────────
    Timer {
        id: _checkTimer
        interval: root.checkIntervalMs
        repeat: true
        running: root.enabled
        onTriggered: root._checkMemoryPressure()
    }

    Timer {
        id: _idleGcTimer
        interval: 1500
        repeat: false
        onTriggered: {
            root._lastIdleGcMs = Date.now()
            gc()
            _log("idle eviction gc() completed")
        }
    }

    Timer {
        id: _appReclaimGcTimer
        interval: 600
        repeat: false
        onTriggered: {
            root._lastAppReclaimGcMs = Date.now()
            root._lastIdleGcMs = root._lastAppReclaimGcMs
            gc()
            if (root.enabled)
                root._checkMemoryPressure()
            _appReclaimFollowupTimer.restart()
            _log("app unload gc() completed")
        }
    }

    // Second-pass GC after DeferredDelete objects from heavy Loader teardowns drain.
    Timer {
        id: _appReclaimFollowupTimer
        interval: 1500
        repeat: false
        onTriggered: {
            root._lastAppReclaimGcMs = Date.now()
            root._lastIdleGcMs = root._lastAppReclaimGcMs
            gc()
            if (root.enabled)
                root._checkMemoryPressure()
            _log("app unload followup gc() completed")
        }
    }

    Timer {
        id: _reclaimRefreshTimer
        interval: 1800
        repeat: false
        onTriggered: {
            if (!root.enabled)
                return
            root.forceGc()
            root._checkMemoryPressure()
        }
    }

    Timer {
        id: _startupPrimeTimer
        interval: 8000
        repeat: false
        running: root.enabled
        onTriggered: {
            gc()
            root._checkMemoryPressure()
        }
    }

    onEnabledChanged: {
        if (root.enabled)
            _startupPrimeTimer.restart()
    }

    // ── Maps reader ───────────────────────────────────────────────────────
    // FileView runs inside the shell process, so /proc/self/maps is the exact
    // QML/JS runtime we need to inspect. This avoids spawning sh+grep every five
    // minutes while preserving the same monitoring cadence and thresholds.
    FileView {
        id: mapsFile
        path: "/proc/self/maps"
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: {
            root._mapsReloadPending = false
            if (!root.enabled)
                return
            root._applyMapsText(mapsFile.text())
        }
        onLoadFailed: error => {
            root._mapsReloadPending = false
            if (!root.enabled)
                return
            root.currentDeletedMappings = 0
            root.currentTotalMappings = 0
            root._log("maps read failed", error)
        }
    }

    FileView {
        id: smapsRollupFile
        path: ""
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: {
            if (!root.enabled)
                return
            root._applySmapsRollupText(smapsRollupFile.text())
            root.smapsRevision++
            root._evaluateAnonVramPressure()
        }
        onLoadFailed: {
            if (!root.enabled)
                return
            root.currentPssAnonMb = 0
            root.currentSwapPssMb = 0
            root.currentRssMb = 0
            root.smapsRevision++
        }
    }

    FileView {
        id: vramTotalFile
        path: ""
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: root._onVramTotalLoaded(vramTotalFile.text())
        onLoadFailed: root._advanceVramProbe(root._vramProbeIdx)
    }

    FileView {
        id: vramUsedFile
        path: ""
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: root._onVramUsedLoaded(vramUsedFile.text())
        onLoadFailed: root._onVramUsedFailed()
    }

    FileView {
        id: qsFdinfoFile
        path: ""
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: root._onQsFdinfoLoaded(qsFdinfoFile.text())
        onLoadFailed: root._advanceQsVramScan(root._qsVramScanFd)
    }

    // ── IPC ───────────────────────────────────────────────────────────────
    IpcHandler {
        target: "memory"
        function collect(): string { root.forceGc(); return "gc() called" }
        function reclaim(): string { root.reclaimNow(); return "reclaimed" }
        function stats(): string { return root.getStats() }
        function restart(): string { root.restart(); return "restarting..." }
        function dismiss(): string { root.dismiss(); return "dismissed" }
        function reset(): string { root.reset(); return "reset" }
    }

    Component.onCompleted: {
        if (!root.enabled) return
        Qt.callLater(() => {
            _checkTimer.start()
            _startupPrimeTimer.restart()
        })
    }
}
