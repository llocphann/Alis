pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common

Singleton {
    id: root

    property var _routeCache: ({})
    property var _routeCacheOrder: []
    property var _tileCache: ({})
    property int tileRevision: 0
    property int routeRevision: 0
    property var _routeQueue: []
    property var _activeRouteJob: null
    property var _tileQueue: []
    property var _activeTileJob: null

    readonly property string workerScriptPath: Quickshell.shellPath("scripts/calendar/map_route_worker.py")

    signal routeUpdated(string cacheKey, var result)
    signal tilesUpdated(string style)
    signal cacheCleared()

    function _normalizeMode(mode): string {
        const m = String(mode || Config.options?.calendar?.map?.travelMode || "car").trim().toLowerCase()
        return (m === "car" || m === "walk" || m === "motorbike") ? m : "car"
    }

    function _normalizeProvider(): string {
        const p = String(Config.options?.calendar?.map?.provider || "osrm").trim().toLowerCase()
        return p === "google" ? "google" : "osrm"
    }

    function routeCacheKey(dest, mode, eventStartIso): string {
        const d = String(dest || "").trim()
        const m = root._normalizeMode(mode)
        const orig = String(Config.options?.calendar?.map?.originAddress || "").trim()
        const oLat = Number(Config.options?.calendar?.map?.originLat ?? 0)
        const oLon = Number(Config.options?.calendar?.map?.originLon ?? 0)
        const buf = Number(Config.options?.calendar?.map?.leaveBufferMinutes ?? 10)
        const prov = root._normalizeProvider()
        const startBucket = String(eventStartIso || "").trim().slice(0, 16)
        return [d.toLowerCase(), orig.toLowerCase(), oLat.toFixed(4), oLon.toFixed(4), m, prov, String(buf), startBucket].join("|")
    }

    function getCachedRoute(key): var {
        const entry = root._routeCache[key]
        if (!entry) return null
        if (Date.now() - entry.ts > 15 * 60 * 1000) return null
        return entry.data
    }

    function getTileUri(style, tileKey): string {
        const fullKey = (style === "dark" ? "dark:" : "light:") + String(tileKey || "")
        return String(root._tileCache[fullKey] || "")
    }

    function requestRoute(dest, mode, eventStartIso, forceRefresh): string {
        const cleanDest = String(dest || "").trim()
        if (!cleanDest.length) return ""
        const normalizedMode = root._normalizeMode(mode)
        const key = root.routeCacheKey(cleanDest, normalizedMode, eventStartIso)
        if (!forceRefresh) {
            const cached = root.getCachedRoute(key)
            if (cached) {
                Qt.callLater(() => root.routeUpdated(key, cached))
                return key
            }
        }
        // Deduplicate queued/in-flight jobs for same key
        if (root._activeRouteJob && root._activeRouteJob.key === key)
            return key
        for (let i = 0; i < root._routeQueue.length; ++i) {
            if (root._routeQueue[i].key === key)
                return key
        }
        root._routeQueue.push({
            key: key,
            dest: cleanDest,
            mode: normalizedMode,
            eventStartIso: String(eventStartIso || "").trim()
        })
        root._pumpRouteQueue()
        return key
    }

    function _pumpRouteQueue(): void {
        if (routeProc.running || root._activeRouteJob !== null || root._routeQueue.length === 0)
            return
        const job = root._routeQueue.shift()
        root._activeRouteJob = job
        const args = [
            "/usr/bin/python3", root.workerScriptPath, "route",
            "--dest", job.dest,
            "--mode", job.mode,
            "--buffer-min", String(Math.max(0, Math.min(120, Number(Config.options?.calendar?.map?.leaveBufferMinutes ?? 10)))),
            "--provider", root._normalizeProvider()
        ]
        const origAddr = String(Config.options?.calendar?.map?.originAddress || "").trim()
        const oLat = Number(Config.options?.calendar?.map?.originLat ?? 0)
        const oLon = Number(Config.options?.calendar?.map?.originLon ?? 0)
        if (Math.abs(oLat) > 0.0001 || Math.abs(oLon) > 0.0001) {
            args.push("--origin-lat", String(oLat), "--origin-lon", String(oLon))
            if (origAddr.length > 0)
                args.push("--origin", origAddr)
        } else if (origAddr.length > 0) {
            args.push("--origin", origAddr)
        }
        if (job.eventStartIso.length > 0)
            args.push("--event-start", job.eventStartIso)
        args.push("--api-key-stdin")
        const gKey = String(Config.options?.calendar?.map?.googleApiKey || "").replace(/[\r\n\0]/g, "").trim()
        const effectiveKey = (gKey.length > 0 && root._normalizeProvider() === "google") ? gKey : ""
        routeProc._pendingSecretPayload = JSON.stringify({ ALIS_GOOGLE_ROUTES_API_KEY: effectiveKey }) + "\n"
        routeProc.stdinEnabled = true
        routeProc.command = args
        routeProc.running = true
    }

    function ensureTiles(tileKeys, style): void {
        if (!Array.isArray(tileKeys) || tileKeys.length === 0)
            return
        const st = style === "dark" ? "dark" : "light"
        const missing = []
        for (let i = 0; i < tileKeys.length; ++i) {
            const k = String(tileKeys[i] || "").trim()
            if (!k) continue
            if (!root._tileCache[st + ":" + k])
                missing.push(k)
        }
        if (missing.length === 0)
            return
        // Merge into existing pending tile job for same style
        for (let j = 0; j < root._tileQueue.length; ++j) {
            if (root._tileQueue[j].style === st) {
                const merged = new Set(root._tileQueue[j].keys.concat(missing))
                root._tileQueue[j].keys = Array.from(merged).slice(0, 48)
                return
            }
        }
        root._tileQueue.push({ style: st, keys: missing.slice(0, 48) })
        root._pumpTileQueue()
    }

    function _pumpTileQueue(): void {
        if (tileProc.running || root._tileQueue.length === 0)
            return
        const job = root._tileQueue.shift()
        root._activeTileJob = job
        tileProc.command = [
            "/usr/bin/python3", root.workerScriptPath, "fetch-tiles",
            "--style", job.style,
            "--tiles", job.keys.join(",")
        ]
        tileProc.running = true
    }

    function clearCache(): void {
        root._routeCache = ({})
        root._routeCacheOrder = []
        root._tileCache = ({})
        root.routeRevision++
        root.tileRevision++
        root.cacheCleared()
        if (!clearProc.running) {
            clearProc.command = ["/usr/bin/python3", root.workerScriptPath, "clear-cache"]
            clearProc.running = true
        }
    }

    function _storeRoute(key, data): void {
        const next = Object.assign({}, root._routeCache)
        next[key] = { ts: Date.now(), data: data }
        const order = root._routeCacheOrder.filter(k => k !== key)
        order.push(key)
        while (order.length > 64) {
            const oldest = order.shift()
            delete next[oldest]
        }
        root._routeCache = next
        root._routeCacheOrder = order
        root.routeRevision++
    }

    Process {
        id: routeProc
        running: false
        stdinEnabled: true
        property string _pendingSecretPayload: ""
        stdout: StdioCollector { id: routeOut }
        onStarted: {
            const payload = routeProc._pendingSecretPayload
            routeProc._pendingSecretPayload = ""
            routeProc.write(payload.length > 0 ? payload : "{}\n")
            routeProc.stdinEnabled = false
        }
        onRunningChanged: {
            if (!running)
                routeProc._pendingSecretPayload = ""
        }
        onExited: (code) => {
            routeProc._pendingSecretPayload = ""
            const job = root._activeRouteJob
            root._activeRouteJob = null
            if (job) {
                let parsed = null
                try {
                    const txt = String(routeOut.text || "").trim()
                    if (txt.length > 0)
                        parsed = JSON.parse(txt)
                } catch (_e) {
                    parsed = null
                }
                if (!parsed || typeof parsed !== "object")
                    parsed = { ok: false, error: "Route lookup failed", query: job.dest }
                if (parsed.ok)
                    root._storeRoute(job.key, parsed)
                const emitKey = job.key
                const emitData = parsed
                Qt.callLater(() => root.routeUpdated(emitKey, emitData))
            }
            Qt.callLater(root._pumpRouteQueue)
        }
    }

    Process {
        id: tileProc
        running: false
        stdout: StdioCollector { id: tileOut }
        onExited: (code) => {
            const job = root._activeTileJob
            root._activeTileJob = null
            if (job) {
                try {
                    const txt = String(tileOut.text || "").trim()
                    const doc = txt.length > 0 ? JSON.parse(txt) : null
                    if (doc && doc.ok && doc.tiles && typeof doc.tiles === "object") {
                        const st = doc.style === "dark" ? "dark" : "light"
                        const next = Object.assign({}, root._tileCache)
                        let changed = false
                        for (const k of Object.keys(doc.tiles)) {
                            const uri = String(doc.tiles[k] || "")
                            if (uri.length > 0 && next[st + ":" + k] !== uri) {
                                next[st + ":" + k] = uri
                                changed = true
                            }
                        }
                        if (changed) {
                            root._tileCache = next
                            root.tileRevision++
                            root.tilesUpdated(st)
                        }
                    }
                } catch (_e) {}
            }
            Qt.callLater(root._pumpTileQueue)
        }
    }

    Process {
        id: clearProc
        running: false
    }
}
