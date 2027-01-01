pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.modules.common

/**
 * Shared GitHub contributions service for Dashboard (DashGithub) and Desktop Widget (GithubWidget).
 * Deduplicates concurrent in-flight fetches per username, enforces 1h memory TTL + 60s error backoff,
 * persists an XDG JSON cache under $XDG_CACHE_HOME/alis-framework/alis/github-contributions.json, and keeps
 * GlobalStates.githubContributionCache synchronized for backward compatibility.
 */
Singleton {
    id: root

    readonly property int cacheTtlMs: 3600 * 1000
    readonly property int errorBackoffMs: 60 * 1000
    readonly property int requestTimeoutMs: 20 * 1000
    readonly property int maxCachedUsers: 8
    readonly property string cacheDirPath: Directories.alisCacheDir
    readonly property string cacheFilePath: root.cacheDirPath + "/github-contributions.json"

    property int revision: 0
    property bool diskLoaded: false
    property var _entries: ({})
    property var _inFlight: ({})
    property var _inFlightRequests: ({})
    property var _pendingAfterDisk: ({})
    property bool _savePending: false

    function _finishDiskLoad(): void {
        if (root.diskLoaded)
            return
        root.diskLoaded = true
        diskLoadGuardTimer.stop()
        const queued = Object.keys(root._pendingAfterDisk ?? {})
        root._pendingAfterDisk = ({})
        for (let i = 0; i < queued.length; ++i)
            root.ensureLoaded(queued[i], false)
    }

    FileView {
        id: cacheFileView
        path: root.cacheFilePath
        watchChanges: false
        printErrors: false
        onLoaded: {
            root._loadDiskJson(cacheFileView.text())
            root._finishDiskLoad()
        }
        onLoadFailed: {
            root._finishDiskLoad()
        }
    }

    Timer {
        id: diskLoadGuardTimer
        interval: 1500
        repeat: false
        running: !root.diskLoaded
        onTriggered: root._finishDiskLoad()
    }

    Timer {
        id: inFlightWatchdog
        interval: 2500
        repeat: true
        running: Object.keys(root._inFlight ?? {}).length > 0
        onTriggered: {
            const now = Date.now()
            const reqs = root._inFlightRequests ?? ({})
            const keys = Object.keys(reqs)
            for (let i = 0; i < keys.length; ++i) {
                const u = keys[i]
                const rec = reqs[u]
                if (!rec || (now - Number(rec.startedAt ?? 0)) < root.requestTimeoutMs)
                    continue
                try {
                    rec.xhr?.abort()
                } catch (_e) {}
                const nextFlight = Object.assign({}, root._inFlight)
                delete nextFlight[u]
                root._inFlight = nextFlight
                const nextReqs = Object.assign({}, root._inFlightRequests)
                delete nextReqs[u]
                root._inFlightRequests = nextReqs
                root._setEntry(u, {
                    loading: false,
                    error: "timeout",
                    lastFailedAt: now
                })
            }
        }
    }

    Timer {
        id: saveDebounceTimer
        interval: 400
        repeat: false
        onTriggered: root._flushDiskCache()
    }

    Process {
        id: mkdirProc
        onExited: {
            if (root._savePending)
                root._writeDiskCacheNow()
        }
    }

    function _normalizeUser(username: string): string {
        return String(username ?? "").trim().replace(/^@+/, "").toLowerCase()
    }

    function _isoToDayNum(iso: string): int {
        const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(iso ?? "").trim())
        if (!m)
            return -1
        return Math.floor(Date.UTC(Number(m[1]), Number(m[2]) - 1, Number(m[3])) / 86400000)
    }

    function _todayIso(): string {
        const now = new Date()
        const y = now.getFullYear()
        const m = String(now.getMonth() + 1).padStart(2, "0")
        const d = String(now.getDate()).padStart(2, "0")
        return y + "-" + m + "-" + d
    }

    function _sanitizeDays(rawDays): var {
        if (!Array.isArray(rawDays))
            return []
        const out = []
        for (let i = 0; i < rawDays.length; ++i) {
            const item = rawDays[i]
            if (!item || typeof item !== "object")
                continue
            const count = Math.max(0, Math.round(Number(item.count ?? 0) || 0))
            const level = Math.max(0, Math.min(4, Math.round(Number(item.level ?? 0) || 0)))
            out.push({
                date: String(item.date ?? ""),
                count: count,
                level: level
            })
        }
        return out
    }

    function _syncGlobalState(user: string, days, fetchedAt: double): void {
        const recentDays = days.slice(Math.max(0, days.length - 26 * 7))
        let total = 0
        const wk = []
        let week = []
        for (let i = 0; i < recentDays.length; ++i) {
            const day = recentDays[i]
            total += day.count ?? 0
            week.push(day.level ?? 0)
            if (week.length === 7) {
                wk.push(week)
                week = []
            }
        }
        if (week.length > 0)
            wk.push(week)
        const nextCache = Object.assign({}, GlobalStates.githubContributionCache ?? {})
        nextCache[user] = {
            total: total,
            weeks: wk,
            fetchedAt: fetchedAt
        }
        GlobalStates.githubContributionCache = nextCache
    }

    function _loadDiskJson(rawText: string): void {
        try {
            const parsed = JSON.parse(String(rawText ?? "").trim() || "{}")
            const users = parsed?.users
            if (!users || typeof users !== "object")
                return
            const next = Object.assign({}, root._entries)
            const keys = Object.keys(users)
            let changed = false
            for (let i = 0; i < keys.length; ++i) {
                const user = root._normalizeUser(keys[i])
                if (!user)
                    continue
                const rec = users[keys[i]]
                const days = root._sanitizeDays(rec?.days)
                const fetchedAt = Number(rec?.fetchedAt ?? 0)
                if (days.length === 0 || !(fetchedAt > 0))
                    continue
                const existing = next[user]
                if (existing && Number(existing.fetchedAt ?? 0) >= fetchedAt)
                    continue
                next[user] = {
                    days: days,
                    fetchedAt: fetchedAt,
                    loading: Boolean(existing?.loading),
                    error: "",
                    lastFailedAt: 0
                }
                root._syncGlobalState(user, days, fetchedAt)
                changed = true
            }
            if (changed) {
                root._entries = next
                root.revision++
            }
        } catch (_e) {}
    }

    function _scheduleDiskSave(): void {
        root._savePending = true
        saveDebounceTimer.restart()
    }

    function _flushDiskCache(): void {
        if (!root._savePending)
            return
        if (mkdirProc.running)
            return
        mkdirProc.command = ["/usr/bin/mkdir", "-p", root.cacheDirPath]
        mkdirProc.running = true
    }

    function _writeDiskCacheNow(): void {
        root._savePending = false
        const entries = root._entries ?? ({})
        const keys = Object.keys(entries)
            .filter(u => Array.isArray(entries[u]?.days) && entries[u].days.length > 0 && Number(entries[u]?.fetchedAt ?? 0) > 0)
            .sort((a, b) => Number(entries[b].fetchedAt ?? 0) - Number(entries[a].fetchedAt ?? 0))
            .slice(0, root.maxCachedUsers)
        const usersObj = ({})
        for (let i = 0; i < keys.length; ++i) {
            const u = keys[i]
            usersObj[u] = {
                fetchedAt: Number(entries[u].fetchedAt ?? 0),
                days: entries[u].days
            }
        }
        try {
            cacheFileView.setText(JSON.stringify({ v: 1, users: usersObj }))
        } catch (_e) {}
    }

    function _setEntry(user: string, patch): void {
        const next = Object.assign({}, root._entries)
        const cur = next[user] ?? { days: [], fetchedAt: 0, loading: false, error: "", lastFailedAt: 0 }
        next[user] = Object.assign({}, cur, patch)
        root._entries = next
        root.revision++
    }

    function _applyContributions(username: string, rawDays, fetchedAtMs: double, persist = true): void {
        const user = root._normalizeUser(username)
        if (!user)
            return
        const days = root._sanitizeDays(rawDays)
        const ts = fetchedAtMs > 0 ? fetchedAtMs : Date.now()
        root._setEntry(user, {
            days: days,
            fetchedAt: ts,
            loading: false,
            error: "",
            lastFailedAt: 0
        })
        root._syncGlobalState(user, days, ts)
        if (persist)
            root._scheduleDiskSave()
    }

    function isFresh(username: string): bool {
        const user = root._normalizeUser(username)
        if (!user)
            return false
        const entry = root._entries[user]
        if (!entry || !Array.isArray(entry.days) || entry.days.length === 0)
            return false
        return (Date.now() - Number(entry.fetchedAt ?? 0)) < root.cacheTtlMs
    }

    function ensureLoaded(username: string, force = false): void {
        const user = root._normalizeUser(username)
        if (!user)
            return
        if (!force && !root.diskLoaded) {
            const nextPending = Object.assign({}, root._pendingAfterDisk)
            nextPending[user] = true
            root._pendingAfterDisk = nextPending
            return
        }
        const entry = root._entries[user]
        if (root._inFlight[user])
            return
        const now = Date.now()
        if (!force) {
            if (entry && Array.isArray(entry.days) && entry.days.length > 0 && (now - Number(entry.fetchedAt ?? 0)) < root.cacheTtlMs)
                return
            if (entry && Number(entry.lastFailedAt ?? 0) > 0 && (now - Number(entry.lastFailedAt)) < root.errorBackoffMs)
                return
        }
        const nextFlight = Object.assign({}, root._inFlight)
        nextFlight[user] = true
        root._inFlight = nextFlight
        root._setEntry(user, { loading: true, error: "" })

        const xhr = new XMLHttpRequest()
        const nextReqs = Object.assign({}, root._inFlightRequests)
        nextReqs[user] = { xhr: xhr, startedAt: now }
        root._inFlightRequests = nextReqs

        xhr.onreadystatechange = () => {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            // Ignore late callbacks if watchdog already timed out and cleared this request
            if (root._inFlightRequests[user]?.xhr !== xhr)
                return
            const cleared = Object.assign({}, root._inFlight)
            delete cleared[user]
            root._inFlight = cleared
            const clearedReqs = Object.assign({}, root._inFlightRequests)
            delete clearedReqs[user]
            root._inFlightRequests = clearedReqs

            if (xhr.status !== 200) {
                root._setEntry(user, {
                    loading: false,
                    error: xhr.status > 0 ? ("HTTP " + xhr.status) : "network_error",
                    lastFailedAt: Date.now()
                })
                return
            }
            try {
                const data = JSON.parse(xhr.responseText)
                const rawDays = data?.contributions ?? []
                root._applyContributions(user, rawDays, Date.now(), true)
            } catch (e) {
                root._setEntry(user, {
                    loading: false,
                    error: "parse_error",
                    lastFailedAt: Date.now()
                })
                console.warn("[GithubContributions] failed to parse response:", e)
            }
        }
        xhr.open("GET", `https://github-contributions-api.jogruber.de/v4/${encodeURIComponent(user)}?y=last`)
        xhr.send()
    }

    function refresh(username: string): void {
        root.ensureLoaded(username, true)
    }

    function daysFor(username: string): var {
        void root.revision
        const user = root._normalizeUser(username)
        if (!user)
            return []
        return root._entries[user]?.days ?? []
    }

    function weeksFor(username: string, maxWeeks = 26): var {
        const days = root.daysFor(username)
        if (!days.length)
            return []
        const span = Math.max(1, maxWeeks) * 7
        const slice = days.slice(Math.max(0, days.length - span))
        const weeks = []
        let week = []
        for (let i = 0; i < slice.length; ++i) {
            week.push(slice[i])
            if (week.length === 7) {
                weeks.push(week)
                week = []
            }
        }
        if (week.length > 0)
            weeks.push(week)
        return weeks
    }

    function summaryFor(username: string): var {
        void root.revision
        const user = root._normalizeUser(username)
        if (!user) {
            return {
                configured: false,
                hasData: false,
                loading: false,
                error: "",
                fetchedAt: 0,
                lastFailedAt: 0,
                total1y: 0,
                total6m: 0,
                total3m: 0,
                todayCount: 0,
                currentStreak: 0,
                longestStreak: 0,
                maxDayCount: 0
            }
        }
        const entry = root._entries[user]
        const days = entry?.days ?? []
        const n = days.length
        let total1y = 0
        let total6m = 0
        let total3m = 0
        let maxDayCount = 0
        let longestStreak = 0
        let run = 0
        const cut6m = Math.max(0, n - 26 * 7)
        const cut3m = Math.max(0, n - 13 * 7)
        const todayIso = root._todayIso()
        let todayIdx = -1

        for (let i = 0; i < n; ++i) {
            const c = Number(days[i]?.count ?? 0) || 0
            total1y += c
            if (i >= cut6m)
                total6m += c
            if (i >= cut3m)
                total3m += c
            if (c > maxDayCount)
                maxDayCount = c
            if (c > 0) {
                run++
                if (run > longestStreak)
                    longestStreak = run
            } else {
                run = 0
            }
            if (String(days[i]?.date ?? "") === todayIso)
                todayIdx = i
        }

        let todayCount = 0
        let currentStreak = 0
        if (todayIdx >= 0) {
            todayCount = Number(days[todayIdx]?.count ?? 0) || 0
            let idx = todayIdx
            // Standard GitHub streak rule: if today has 0 so far, anchor streak at yesterday
            if (todayCount === 0 && idx > 0)
                idx--
            while (idx >= 0 && (Number(days[idx]?.count ?? 0) || 0) > 0) {
                currentStreak++
                idx--
            }
        } else if (n > 0) {
            const todayNum = root._isoToDayNum(todayIso)
            const lastNum = root._isoToDayNum(days[n - 1]?.date ?? "")
            const dayGap = (todayNum >= 0 && lastNum >= 0) ? (todayNum - lastNum) : 0
            if (dayGap === 1) {
                // Early-morning timezone offset (e.g. UTC+7 before UTC rolls over):
                // today has 0 recorded commits yet, but yesterday's streak is still active.
                todayCount = 0
                let idx = n - 1
                while (idx >= 0 && (Number(days[idx]?.count ?? 0) || 0) > 0) {
                    currentStreak++
                    idx--
                }
            } else if (dayGap <= 0) {
                // Clock skew or synthetic date series ending >= today
                todayCount = Number(days[n - 1]?.count ?? 0) || 0
                let idx = n - 1
                if (todayCount === 0 && idx > 0)
                    idx--
                while (idx >= 0 && (Number(days[idx]?.count ?? 0) || 0) > 0) {
                    currentStreak++
                    idx--
                }
            }
            // If dayGap > 1 (stale multi-day offline cache), both todayCount and currentStreak stay 0.
        }

        return {
            configured: true,
            hasData: n > 0,
            loading: Boolean(entry?.loading),
            error: String(entry?.error ?? ""),
            fetchedAt: Number(entry?.fetchedAt ?? 0),
            lastFailedAt: Number(entry?.lastFailedAt ?? 0),
            total1y: total1y,
            total6m: total6m,
            total3m: total3m,
            todayCount: todayCount,
            currentStreak: currentStreak,
            longestStreak: longestStreak,
            maxDayCount: maxDayCount
        }
    }
}
