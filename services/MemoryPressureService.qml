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
    readonly property int checkIntervalMs: 300000  // check every 5 min

    // ── State ─────────────────────────────────────────────────────────────
    property int currentDeletedMappings: 0
    property int currentTotalMappings: 0
    property int currentPssAnonMb: 0
    property int currentRssMb: 0
    property int currentVramUsedMb: 0
    property int currentVramTotalMb: 0
    property real currentVramRatio: 0
    property bool notificationShown: false
    property bool userDismissed: false

    // ── Public API ────────────────────────────────────────────────────────
    function forceGc(): void {
        gc()
        _log("gc() forced")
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
            pssAnonThresholdMb: root.pssAnonThresholdMb,
            rssMb: root.currentRssMb,
            vramUsedMb: root.currentVramUsedMb,
            vramTotalMb: root.currentVramTotalMb,
            vramRatio: Number(root.currentVramRatio.toFixed(3)),
            vramRatioThreshold: root.vramRatioThreshold,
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

    function _reloadFileSync(fileView): string {
        fileView.reload()
        if (typeof fileView.waitForJob === "function")
            fileView.waitForJob()
        return String(fileView.text() ?? "")
    }

    function _applySmapsRollupText(rawText: string): void {
        let pssAnonKb = 0
        let rssKb = 0
        const text = String(rawText ?? "")
        for (const line of text.split("\n")) {
            if (line.startsWith("Pss_Anon:")) {
                const m = line.match(/(\d+)/)
                if (m)
                    pssAnonKb = Number(m[1]) || 0
            } else if (line.startsWith("Rss:")) {
                const m = line.match(/(\d+)/)
                if (m)
                    rssKb = Number(m[1]) || 0
            }
        }
        root.currentPssAnonMb = Math.round(pssAnonKb / 1024)
        root.currentRssMb = Math.round(rssKb / 1024)
    }

    property int _vramCardIndex: -1

    function _readVramMetrics(): void {
        let usedBytes = 0
        let totalBytes = 0
        const totalFiles = [vramCard1TotalFile, vramCard0TotalFile, vramCard2TotalFile]
        const usedFiles = [vramCard1UsedFile, vramCard0UsedFile, vramCard2UsedFile]
        try {
            if (root._vramCardIndex >= 0 && root._vramCardIndex < totalFiles.length) {
                totalBytes = Number(root._reloadFileSync(totalFiles[root._vramCardIndex]).trim()) || 0
                if (totalBytes > 0) {
                    usedBytes = Number(root._reloadFileSync(usedFiles[root._vramCardIndex]).trim()) || 0
                } else {
                    root._vramCardIndex = -1
                }
            }
            if (root._vramCardIndex < 0) {
                for (let i = 0; i < totalFiles.length; ++i) {
                    const tot = Number(root._reloadFileSync(totalFiles[i]).trim()) || 0
                    if (tot > 0) {
                        root._vramCardIndex = i
                        totalBytes = tot
                        usedBytes = Number(root._reloadFileSync(usedFiles[i]).trim()) || 0
                        break
                    }
                }
            }
        } catch (error) {
            usedBytes = 0
            totalBytes = 0
            root._vramCardIndex = -1
        }
        root.currentVramTotalMb = totalBytes > 0 ? Math.round(totalBytes / (1024 * 1024)) : 0
        root.currentVramUsedMb = totalBytes > 0 ? Math.round(usedBytes / (1024 * 1024)) : 0
        root.currentVramRatio = totalBytes > 0 ? Math.max(0, Math.min(1, usedBytes / totalBytes)) : 0
    }

    function _checkMemoryPressure(): void {
        if (!root.enabled)
            return
        try {
            root._applySmapsRollupText(root._reloadFileSync(smapsRollupFile))
        } catch (error) {
            root.currentPssAnonMb = 0
            root.currentRssMb = 0
        }
        root._readVramMetrics()
        try {
            mapsFile.reload()
            if (typeof mapsFile.waitForJob === "function")
                mapsFile.waitForJob()
            root._applyMapsText(mapsFile.text())
        } catch (error) {
            root.currentDeletedMappings = 0
            root.currentTotalMappings = 0
            root._log("maps read failed", error)
        }
        const nowMs = Date.now()
        const anonExceeded = root.currentPssAnonMb >= root.pssAnonThresholdMb
        const vramExceeded = root.currentVramTotalMb > 0 && root.currentVramRatio >= root.vramRatioThreshold
        if (anonExceeded || vramExceeded) {
            _log("anon/vram pressure exceeded:", "pssAnonMb=", root.currentPssAnonMb, "vramRatio=", root.currentVramRatio.toFixed(2))
            if (nowMs - root._lastPressureSignalMs >= 60000) {
                root._lastPressureSignalMs = nowMs
                root.pressureExceeded()
            }
            if (nowMs - root._lastIdleGcMs >= 60000 && !_idleGcTimer.running)
                _idleGcTimer.restart()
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
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: smapsRollupFile
        path: "/proc/self/smaps_rollup"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: vramCard1TotalFile
        path: "/sys/class/drm/card1/device/mem_info_vram_total"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: vramCard1UsedFile
        path: "/sys/class/drm/card1/device/mem_info_vram_used"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: vramCard0TotalFile
        path: "/sys/class/drm/card0/device/mem_info_vram_total"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: vramCard0UsedFile
        path: "/sys/class/drm/card0/device/mem_info_vram_used"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: vramCard2TotalFile
        path: "/sys/class/drm/card2/device/mem_info_vram_total"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    FileView {
        id: vramCard2UsedFile
        path: "/sys/class/drm/card2/device/mem_info_vram_used"
        watchChanges: false
        blockLoading: true
        printErrors: false
    }

    // ── IPC ───────────────────────────────────────────────────────────────
    IpcHandler {
        target: "memory"
        function collect(): string { root.forceGc(); return "gc() called" }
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
