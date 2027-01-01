pragma Singleton
pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common

import Quickshell
import Quickshell.Io
import QtQuick

/**
 * Simple Pomodoro time manager.
 */
Singleton {
    id: root

    // Pomodoro config - use explicit properties to ensure reactivity
    property int focusTime: 1500
    property int breakTime: 300
    property int longBreakTime: 900
    property int cyclesBeforeLongBreak: 4

    // Study-Tracker adapted presets & subject tags
    readonly property var tagColorPalette: [
        "#f38ba8", "#fab387", "#f9e2af", "#a6e3a1",
        "#94e2d5", "#89dceb", "#74c7ec", "#89b4fa",
        "#b4befe", "#cba6f7", "#f5c2e7", "#eba0ac"
    ]

    readonly property var pomodoroPresets: ({
        standard: { key: "standard", label: "Standard", focusMinutes: 25, breakMinutes: 5, longBreakMinutes: 15, cycles: 4 },
        deep: { key: "deep", label: "Deep Work", focusMinutes: 50, breakMinutes: 10, longBreakMinutes: 30, cycles: 4 },
        ultradian: { key: "ultradian", label: "Ultradian", focusMinutes: 90, breakMinutes: 20, longBreakMinutes: 20, cycles: 1 }
    })

    readonly property string activePreset: {
        const f = Math.round(root.focusTime / 60)
        const b = Math.round(root.breakTime / 60)
        const l = Math.round(root.longBreakTime / 60)
        const c = root.cyclesBeforeLongBreak
        if (f === 25 && b === 5 && l === 15 && c === 4) return "standard"
        if (f === 50 && b === 10 && l === 30 && c === 4) return "deep"
        if (f === 90 && b === 20 && (c === 1 || l === 20)) return "ultradian"
        return "custom"
    }

    readonly property string activeTag: {
        const raw = String(Persistent.states?.timer?.pomodoro?.activeTag ?? "Study").trim()
        return raw.length > 0 ? raw : "Study"
    }

    readonly property var tags: {
        const raw = Persistent.states?.timer?.pomodoro?.tags
        if (Array.isArray(raw) && raw.length > 0) return raw
        if (raw && raw.length !== undefined && raw.length > 0) {
            let out = []
            for (let i = 0; i < raw.length; i++) out.push(String(raw[i]))
            return out
        }
        return ["General", "Study", "Coding", "Reading"]
    }

    readonly property var archivedTags: {
        const raw = Persistent.states?.timer?.pomodoro?.archivedTags
        if (Array.isArray(raw)) return raw
        if (raw && raw.length !== undefined) {
            let out = []
            for (let i = 0; i < raw.length; i++) out.push(String(raw[i]))
            return out
        }
        return []
    }

    readonly property var tagColors: {
        const raw = String(Persistent.states?.timer?.pomodoro?.tagColorsJson ?? "{}")
        try {
            const parsed = JSON.parse(raw)
            return (parsed && typeof parsed === "object") ? parsed : ({})
        } catch (e) {
            return ({})
        }
    }

    function _todayIsoDate(dateObj): string {
        const d = dateObj || new Date()
        const y = d.getFullYear()
        const m = String(d.getMonth() + 1).padStart(2, "0")
        const day = String(d.getDate()).padStart(2, "0")
        return `${y}-${m}-${day}`
    }

    readonly property string _currentTodayIso: root._todayIsoDate(DateTime.todayDate)

    readonly property int todayFocusSeconds: {
        if (!Persistent.ready) return 0
        return String(Persistent.states?.timer?.pomodoro?.todayDate ?? "") === root._currentTodayIso
            ? Math.max(0, Number(Persistent.states?.timer?.pomodoro?.todayFocusSeconds ?? 0))
            : 0
    }

    readonly property int todaySessions: {
        if (!Persistent.ready) return 0
        return String(Persistent.states?.timer?.pomodoro?.todayDate ?? "") === root._currentTodayIso
            ? Math.max(0, Number(Persistent.states?.timer?.pomodoro?.todaySessions ?? 0))
            : 0
    }

    function getTagColor(tagName: string): string {
        const name = String(tagName || "Study").trim()
        const map = root.tagColors
        if (map && map[name]) return String(map[name])
        let hash = 0
        for (let i = 0; i < name.length; i++) {
            hash = name.charCodeAt(i) + ((hash << 5) - hash)
        }
        const idx = Math.abs(hash) % root.tagColorPalette.length
        return root.tagColorPalette[idx]
    }

    function setActiveTag(tagName: string): void {
        if (!Persistent.ready) return
        const clean = String(tagName || "").trim()
        if (!clean) return
        Persistent.states.timer.pomodoro.activeTag = clean
    }

    function setTagColor(tagName: string, colorHex: string): void {
        if (!Persistent.ready) return
        const clean = String(tagName || "").trim()
        const col = String(colorHex || "").trim()
        if (!clean || !col) return
        let next = Object.assign({}, root.tagColors)
        next[clean] = col
        Persistent.states.timer.pomodoro.tagColorsJson = JSON.stringify(next)
    }

    function addTag(tagName: string, colorHex: string): bool {
        if (!Persistent.ready) return false
        const clean = String(tagName || "").trim()
        if (!clean) return false
        let current = root.tags.slice()
        const exists = current.some(t => String(t).toLowerCase() === clean.toLowerCase())
        if (exists) {
            const match = current.find(t => String(t).toLowerCase() === clean.toLowerCase())
            Persistent.states.timer.pomodoro.activeTag = match
            if (colorHex) root.setTagColor(match, colorHex)
            return true
        }
        let archived = root.archivedTags.filter(t => String(t).toLowerCase() !== clean.toLowerCase())
        current.push(clean)
        Persistent.states.timer.pomodoro.tags = current
        Persistent.states.timer.pomodoro.archivedTags = archived
        if (colorHex) root.setTagColor(clean, colorHex)
        Persistent.states.timer.pomodoro.activeTag = clean
        return true
    }

    function removeTag(tagName: string): void {
        if (!Persistent.ready) return
        const clean = String(tagName || "").trim()
        let current = root.tags.slice()
        if (current.length <= 1) return
        const next = current.filter(t => t !== clean)
        if (next.length === current.length) return
        let archived = root.archivedTags.slice()
        if (!archived.includes(clean)) archived.push(clean)
        Persistent.states.timer.pomodoro.tags = next
        Persistent.states.timer.pomodoro.archivedTags = archived
        if (root.activeTag === clean) {
            Persistent.states.timer.pomodoro.activeTag = next[0] || "General"
        }
    }

    function recoverTag(tagName: string): void {
        if (!Persistent.ready) return
        const clean = String(tagName || "").trim()
        if (!clean) return
        let archived = root.archivedTags.filter(t => t !== clean)
        let current = root.tags.slice()
        if (!current.includes(clean)) current.push(clean)
        Persistent.states.timer.pomodoro.archivedTags = archived
        Persistent.states.timer.pomodoro.tags = current
        Persistent.states.timer.pomodoro.activeTag = clean
    }

    function applyPomodoroPreset(presetKey: string): void {
        const rawKey = String(presetKey ?? "").trim().toLowerCase()
        const normKey = (rawKey === "classic" || rawKey === "") ? "standard" : rawKey
        const preset = root.pomodoroPresets[normKey]
        if (!preset) return
        Config.setNestedValues({
            "time.pomodoro.focus": preset.focusMinutes * 60,
            "time.pomodoro.breakTime": preset.breakMinutes * 60,
            "time.pomodoro.longBreak": preset.longBreakMinutes * 60,
            "time.pomodoro.cyclesBeforeLongBreak": preset.cycles
        })
        if (root.pomodoroRunning) {
            root.resetPomodoro()
        } else {
            root.focusTime = preset.focusMinutes * 60
            root.breakTime = preset.breakMinutes * 60
            root.longBreakTime = preset.longBreakMinutes * 60
            root.cyclesBeforeLongBreak = preset.cycles
            root._pomodoroDeadlineMs = 0
            root._pomodoroPausedRemainingMs = 0
            root.pomodoroSecondsLeft = root.pomodoroLongBreak ? root.longBreakTime : (root.pomodoroBreak ? root.breakTime : root.focusTime)
            root._scheduleNextSecondTick()
        }
    }

    function _recordCompletedFocusLap(seconds: int): void {
        if (!Persistent.ready || seconds <= 0) return
        const today = root._todayIsoDate()
        if (String(Persistent.states.timer.pomodoro.todayDate ?? "") !== today) {
            Persistent.states.timer.pomodoro.todayDate = today
            Persistent.states.timer.pomodoro.todayFocusSeconds = seconds
            Persistent.states.timer.pomodoro.todaySessions = 1
        } else {
            Persistent.states.timer.pomodoro.todayFocusSeconds = Math.max(0, Number(Persistent.states.timer.pomodoro.todayFocusSeconds ?? 0)) + seconds
            Persistent.states.timer.pomodoro.todaySessions = Math.max(0, Number(Persistent.states.timer.pomodoro.todaySessions ?? 0)) + 1
        }
    }

    function _positiveInt(value, fallback: int): int {
        const parsed = Number(value)
        return Number.isFinite(parsed) && parsed > 0 ? Math.max(1, Math.round(parsed)) : fallback
    }

    function _stopwatchTick(value): int {
        const parsed = Number(value)
        if (!Number.isFinite(parsed)) return 0

        // Keep 10 ms wall-clock ticks inside the signed 32-bit range used by
        // Persistent.states.timer.stopwatch.start and stopwatchTime. Elapsed
        // values use the same modulus, so wraparound remains monotonic for the
        // full duration an int stopwatch can represent (~248 days).
        const modulus = 2147483648
        const tick = Math.floor(parsed)
        return ((tick % modulus) + modulus) % modulus
    }

    // While a timer is paused, reuse its persisted `start` field to hold the
    // frozen progress. Negative values distinguish this encoding from legacy
    // positive wall-clock/tick starts without expanding the persistent schema.
    function _encodePausedValue(value): int {
        const parsed = Number(value)
        const normalized = Number.isFinite(parsed) ? Math.max(0, Math.round(parsed)) : 0
        return -normalized - 1
    }

    function _decodePausedValue(value, fallback: int, maximum: int): int {
        const parsed = Number(value)
        let decoded = Number.isFinite(parsed) && parsed < 0
            ? Math.max(0, -Math.round(parsed) - 1)
            : Math.max(0, fallback)
        if (maximum >= 0)
            decoded = Math.min(decoded, maximum)
        return decoded
    }

    // Helper to sync all pomodoro values from Config
    function _syncPomodoroConfig() {
        root.focusTime = root._positiveInt(Config.options?.time?.pomodoro?.focus, 1500)
        root.breakTime = root._positiveInt(Config.options?.time?.pomodoro?.breakTime, 300)
        root.longBreakTime = root._positiveInt(Config.options?.time?.pomodoro?.longBreak, 900)
        root.cyclesBeforeLongBreak = root._positiveInt(Config.options?.time?.pomodoro?.cyclesBeforeLongBreak, 4)
    }

    // Sync pomodoro config on ANY config change (reliable - survives object recreation after file reload)
    Connections {
        target: Config
        function onConfigChanged() { root._syncPomodoroConfig() }
        function onReadyChanged() {
            if (Config.ready) {
                root._syncPomodoroConfig()
                if (Persistent.ready)
                    root._restorePersistedTimers()
            }
        }
    }

    Component.onCompleted: {
        if (Config.ready) root._syncPomodoroConfig()
        if (Persistent.ready) root._restorePersistedTimers()
    }

    property bool pomodoroRunning: Persistent.states?.timer?.pomodoro?.running ?? false
    property bool pomodoroPaused: Persistent.states?.timer?.pomodoro?.paused ?? false
    property bool pomodoroBreak: Persistent.states?.timer?.pomodoro?.isBreak ?? false
    property bool pomodoroLongBreak: pomodoroBreak && (pomodoroCycle + 1 == cyclesBeforeLongBreak)
    property int pomodoroLapDuration: pomodoroLongBreak ? longBreakTime : pomodoroBreak ? breakTime : focusTime
    property int pomodoroSecondsLeft: pomodoroLapDuration
    property int pomodoroCycle: Persistent.states?.timer?.pomodoro?.cycle ?? 0
    property double _pomodoroDeadlineMs: 0
    property double _pomodoroPausedRemainingMs: 0
    property int _pomodoroPersistedStart: 0

    readonly property var visualStyles: ["turned", "matrix", "square"]
    readonly property string visualStyle: {
        const s = String(Config.options?.time?.visualStyle ?? "turned").toLowerCase()
        return root.visualStyles.indexOf(s) >= 0 ? s : "turned"
    }

    function setVisualStyle(style: string): void {
        const normalized = String(style || "turned").toLowerCase()
        Config.setNestedValue("time.visualStyle", root.visualStyles.indexOf(normalized) >= 0 ? normalized : "turned")
    }

    function cycleVisualStyle(): void {
        const idx = root.visualStyles.indexOf(root.visualStyle)
        const nextIdx = (idx + 1) % root.visualStyles.length
        root.setVisualStyle(root.visualStyles[nextIdx])
    }

    function visualStyleLabel(style: string): string {
        const s = String(style || root.visualStyle).toLowerCase()
        if (s === "matrix") return "Matrix"
        if (s === "square") return "Square"
        return "Turned"
    }

    // When focusTime changes and timer is not running, reset pomodoroSecondsLeft
    onFocusTimeChanged: {
        if (!pomodoroRunning && !pomodoroBreak) {
            pomodoroSecondsLeft = focusTime
        }
    }
    onBreakTimeChanged: {
        if (!pomodoroRunning && pomodoroBreak && !pomodoroLongBreak) {
            pomodoroSecondsLeft = breakTime
        }
    }
    onLongBreakTimeChanged: {
        if (!pomodoroRunning && pomodoroLongBreak) {
            pomodoroSecondsLeft = longBreakTime
        }
    }

    property bool stopwatchRunning: Persistent.states?.timer?.stopwatch?.running ?? false
    property bool stopwatchPaused: Persistent.states?.timer?.stopwatch?.paused ?? false
    property int stopwatchTime: 0
    property int stopwatchStart: root._stopwatchTick(Persistent.states?.timer?.stopwatch?.start ?? 0)
    property var stopwatchLaps: {
        const stored = Persistent.states?.timer?.stopwatch?.laps
        return stored && typeof stored === "object" && typeof stored.length === "number" && stored.objectName === undefined
            ? Array.from(stored) : []
    }

    // Countdown Timer
    property bool countdownRunning: Persistent.states?.timer?.countdown?.running ?? false
    property bool countdownPaused: Persistent.states?.timer?.countdown?.paused ?? false
    property int countdownDuration: root._positiveInt(Persistent.states?.timer?.countdown?.duration, 300)
    property int countdownSecondsLeft: countdownDuration
    onCountdownDurationChanged: {
        if (!countdownRunning && !countdownPaused) {
            countdownSecondsLeft = countdownDuration
        }
    }
    onCountdownRunningChanged: {
        if (!countdownRunning && !countdownPaused && countdownSecondsLeft > 0) {
            root._countdownDeadlineMs = 0
            root._countdownPausedRemainingMs = 0
            countdownSecondsLeft = countdownDuration
            root._scheduleNextSecondTick()
        }
    }
    onPomodoroRunningChanged: {
        if (!pomodoroRunning && !pomodoroPaused) {
            root._pomodoroDeadlineMs = 0
            root._pomodoroPausedRemainingMs = 0
            pomodoroSecondsLeft = pomodoroLapDuration
            root._scheduleNextSecondTick()
        }
    }
    property string countdownLabel: ""
    property double _countdownDeadlineMs: 0
    property double _countdownPausedRemainingMs: 0
    property int _countdownPersistedStart: 0

    function _remainingSecondsFromMs(remainingMs: double): int {
        return remainingMs <= 15 ? 0 : Math.ceil(remainingMs / 1000)
    }

    function _msUntilNextSecondDrop(remainingMs: double): int {
        if (remainingMs <= 15)
            return 0
        const curSec = Math.ceil(remainingMs / 1000)
        const targetMs = (curSec - 1) * 1000
        return Math.max(20, Math.ceil(remainingMs - targetMs) + 12)
    }

    function _scheduleNextSecondTick(): void {
        if (!Persistent.ready) {
            secondBoundaryTimer.stop()
            return
        }
        const nowMs = Date.now()
        let nextDelay = -1
        if (root.pomodoroRunning && !root.pomodoroPaused && root._pomodoroDeadlineMs > 0) {
            const waitPom = root._msUntilNextSecondDrop(root._pomodoroDeadlineMs - nowMs)
            if (waitPom > 0)
                nextDelay = nextDelay < 0 ? waitPom : Math.min(nextDelay, waitPom)
        }
        if (root.countdownRunning && !root.countdownPaused && root._countdownDeadlineMs > 0) {
            const waitCd = root._msUntilNextSecondDrop(root._countdownDeadlineMs - nowMs)
            if (waitCd > 0)
                nextDelay = nextDelay < 0 ? waitCd : Math.min(nextDelay, waitCd)
        }
        if (nextDelay > 0) {
            secondBoundaryTimer.interval = nextDelay
            secondBoundaryTimer.restart()
        } else {
            secondBoundaryTimer.stop()
        }
    }

    Timer {
        id: secondBoundaryTimer
        repeat: false
        onTriggered: root.refreshSecondTimers()
    }

    function _restorePersistedTimers(): void {
        if (!Persistent.ready)
            return

        root._pomodoroDeadlineMs = 0
        root._pomodoroPausedRemainingMs = 0
        root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
        if (!root.pomodoroRunning) {
            root.pomodoroSecondsLeft = root.pomodoroLapDuration
        } else if (root.pomodoroPaused) {
            root.pomodoroSecondsLeft = root._decodePausedValue(
                Persistent.states.timer.pomodoro.start,
                root.pomodoroLapDuration,
                root.pomodoroLapDuration)
        } else {
            root.refreshPomodoro()
        }

        if (!root.stopwatchRunning) {
            root.stopwatchTime = 0
        } else if (root.stopwatchPaused
                && Number(Persistent.states.timer.stopwatch.start) < 0) {
            root.stopwatchTime = root._decodePausedValue(
                Persistent.states.timer.stopwatch.start, 0, -1)
        } else {
            // Preserve legacy paused states that stored a positive start value;
            // future pauses use the negative frozen-progress encoding above.
            root.refreshStopwatch()
        }

        root._countdownDeadlineMs = 0
        root._countdownPausedRemainingMs = 0
        root._countdownPersistedStart = Number(Persistent.states.timer.countdown.start)
        if (!root.countdownRunning) {
            root.countdownSecondsLeft = root.countdownDuration
        } else if (root.countdownPaused) {
            root.countdownSecondsLeft = root._decodePausedValue(
                Persistent.states.timer.countdown.start,
                root.countdownDuration,
                root.countdownDuration)
        } else {
            root.refreshCountdown()
        }
        root._scheduleNextSecondTick()
    }

    // Initialize when Persistent is ready
    Connections {
        target: Persistent
        function onReadyChanged() {
            if (Persistent.ready)
                root._restorePersistedTimers()
        }
    }

    function getCurrentTimeInSeconds() {  // Pomodoro uses Seconds
        return Math.floor(Date.now() / 1000);
    }

    function getCurrentTimeIn10ms() {  // Stopwatch uses 10ms ticks kept in int range
        return root._stopwatchTick(Date.now() / 10);
    }

    // Pomodoro
    function refreshPomodoro() {
        const nowMs = Date.now()
        const persistedStart = Number(Persistent.states.timer.pomodoro.start)
        if (root._pomodoroDeadlineMs <= 0 || persistedStart !== root._pomodoroPersistedStart) {
            root._pomodoroDeadlineMs = (persistedStart + root.pomodoroLapDuration) * 1000
            root._pomodoroPersistedStart = persistedStart
        }
        let remainingMs = root._pomodoroDeadlineMs - nowMs

        // Work <-> break ?
        if (remainingMs <= 15) {
            const wasBreak = Persistent.states.timer.pomodoro.isBreak;
            const completedFocusSeconds = wasBreak ? 0 : root.focusTime;
            // Reset counts
            Persistent.states.timer.pomodoro.isBreak = !wasBreak;
            Persistent.states.timer.pomodoro.start = Math.floor(nowMs / 1000);
            if (!wasBreak) {
                root._recordCompletedFocusLap(completedFocusSeconds);
            }

            // Send notification
            let notificationMessage;
            if (Persistent.states.timer.pomodoro.isBreak && (pomodoroCycle + 1 == cyclesBeforeLongBreak)) {
                notificationMessage = Translation.tr(`🌿 Long break: %1 minutes`).arg(Math.floor(longBreakTime / 60));
            } else if (Persistent.states.timer.pomodoro.isBreak) {
                notificationMessage = Translation.tr(`☕ Break: %1 minutes`).arg(Math.floor(breakTime / 60));
            } else {
                notificationMessage = Translation.tr(`🔴 Focus: %1 minutes`).arg(Math.floor(focusTime / 60));
            }

            Notifications.sendInternal({
                summary: "Pomodoro",
                body: notificationMessage,
                appName: "Shell",
            });
            if (Config.options?.sounds?.pomodoro ?? false) {
                Audio.playEvent("pomodoroDone")
            }

            if (!pomodoroBreak) {
                Persistent.states.timer.pomodoro.cycle = (Persistent.states.timer.pomodoro.cycle + 1) % root.cyclesBeforeLongBreak;
            }

            root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
            root._pomodoroDeadlineMs = nowMs + root.pomodoroLapDuration * 1000
            remainingMs = root.pomodoroLapDuration * 1000
        }

        pomodoroSecondsLeft = Math.min(root.pomodoroLapDuration, root._remainingSecondsFromMs(remainingMs));
    }

    function skipPomodoroPhase() {
        if (!Persistent.ready) return;
        const wasBreak = Persistent.states.timer.pomodoro.isBreak;
        Persistent.states.timer.pomodoro.isBreak = !wasBreak;
        if (wasBreak) {
            Persistent.states.timer.pomodoro.cycle = (Persistent.states.timer.pomodoro.cycle + 1) % root.cyclesBeforeLongBreak;
        }
        Persistent.states.timer.pomodoro.running = false;
        Persistent.states.timer.pomodoro.paused = false;
        Persistent.states.timer.pomodoro.start = getCurrentTimeInSeconds();
        root._pomodoroDeadlineMs = 0
        root._pomodoroPausedRemainingMs = 0
        root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
        pomodoroSecondsLeft = pomodoroLapDuration;
        root._scheduleNextSecondTick()
    }

    function refreshSecondTimers(): void {
        if (!Persistent.ready)
            return
        if (root.pomodoroRunning && !root.pomodoroPaused)
            root.refreshPomodoro()
        if (root.countdownRunning && !root.countdownPaused)
            root.refreshCountdown()
        if (root.stopwatchRunning && !root.stopwatchPaused
                && !root._stopwatchHighFreqActive && !GlobalStates.screenLocked)
            root.refreshStopwatch()
        root._scheduleNextSecondTick()
    }

    // Pomodoro and countdown expose whole-second state. Drive both from one
    // phase-aligned one-shot boundary timer with SystemClock.Seconds wall-clock
    // catch-up instead of continuous 200 ms polling. Stopwatch keeps its 33 ms
    // cadence while a centisecond UI surface is visible and unlocked.
    SystemClock {
        precision: SystemClock.Seconds
        enabled: Persistent.ready
            && ((root.pomodoroRunning && !root.pomodoroPaused)
                || (root.countdownRunning && !root.countdownPaused)
                || (root.stopwatchRunning && !root.stopwatchPaused
                    && !root._stopwatchHighFreqActive && !GlobalStates.screenLocked))
        // Start/resume mutates persisted timestamps synchronously; defer the
        // aligned tick so those writes are visible before refreshing.
        onDateChanged: Qt.callLater(root.refreshSecondTimers)
    }

    function togglePomodoro() {
        const nowMs = Date.now()
        if (pomodoroRunning) {
            if (pomodoroPaused) {
                const remaining = root._decodePausedValue(
                    Persistent.states.timer.pomodoro.start,
                    pomodoroSecondsLeft,
                    pomodoroLapDuration)
                const remMs = (root._pomodoroPausedRemainingMs > 0
                        && Math.ceil(root._pomodoroPausedRemainingMs / 1000) === remaining)
                    ? root._pomodoroPausedRemainingMs
                    : remaining * 1000
                pomodoroSecondsLeft = remaining
                root._pomodoroDeadlineMs = nowMs + remMs
                root._pomodoroPausedRemainingMs = 0
                Persistent.states.timer.pomodoro.start = Math.floor((root._pomodoroDeadlineMs - pomodoroLapDuration * 1000) / 1000)
                root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
                Persistent.states.timer.pomodoro.paused = false
            } else {
                root.refreshPomodoro()
                if (!root.pomodoroRunning)
                    return
                root._pomodoroPausedRemainingMs = Math.max(0, root._pomodoroDeadlineMs - Date.now())
                root._pomodoroDeadlineMs = 0
                Persistent.states.timer.pomodoro.start = root._encodePausedValue(pomodoroSecondsLeft)
                root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
                Persistent.states.timer.pomodoro.paused = true
            }
        } else {
            const remMs = pomodoroSecondsLeft * 1000
            root._pomodoroDeadlineMs = nowMs + remMs
            root._pomodoroPausedRemainingMs = 0
            Persistent.states.timer.pomodoro.start = Math.floor((root._pomodoroDeadlineMs - pomodoroLapDuration * 1000) / 1000)
            root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
            Persistent.states.timer.pomodoro.paused = false
            Persistent.states.timer.pomodoro.running = true
        }
        root._scheduleNextSecondTick()
    }

    function stopPomodoro() {
        resetPomodoro();
    }

    function resetPomodoro() {
        Persistent.states.timer.pomodoro.running = false;
        Persistent.states.timer.pomodoro.paused = false;
        Persistent.states.timer.pomodoro.isBreak = false;
        Persistent.states.timer.pomodoro.start = getCurrentTimeInSeconds();
        Persistent.states.timer.pomodoro.cycle = 0;
        root._pomodoroDeadlineMs = 0
        root._pomodoroPausedRemainingMs = 0
        root._pomodoroPersistedStart = Number(Persistent.states.timer.pomodoro.start)
        pomodoroSecondsLeft = pomodoroLapDuration;
        root._scheduleNextSecondTick()
    }

    // Stopwatch
    property int _stopwatchHighFreqConsumers: 0
    readonly property bool _stopwatchHighFreqActive: root._stopwatchHighFreqConsumers > 0 && !GlobalStates.screenLocked

    function adjustStopwatchSurfaceCount(delta: int): void {
        const prev = root._stopwatchHighFreqConsumers;
        const next = Math.max(0, prev + delta);
        root._stopwatchHighFreqConsumers = next;
        if (prev === 0 && next > 0 && root.stopwatchRunning && !root.stopwatchPaused)
            root.refreshStopwatch();
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged(): void {
            if (!GlobalStates.screenLocked && root.stopwatchRunning && !root.stopwatchPaused)
                root.refreshStopwatch();
        }
    }

    function refreshStopwatch() {  // Stopwatch stores elapsed time in 10ms ticks
        stopwatchTime = root._stopwatchTick(getCurrentTimeIn10ms() - stopwatchStart);
    }

    Timer {
        id: stopwatchTimer
        interval: 33
        running: root.stopwatchRunning && !root.stopwatchPaused && root._stopwatchHighFreqActive
        repeat: true
        triggeredOnStart: true
        onTriggered: refreshStopwatch()
    }

    function toggleStopwatch() {
        if (root.stopwatchRunning) {
            if (root.stopwatchPaused)
                root.stopwatchResume()
            else
                root.stopwatchPause()
        } else {
            if (stopwatchTime === 0) Persistent.states.timer.stopwatch.laps = [];
            Persistent.states.timer.stopwatch.start = root._stopwatchTick(getCurrentTimeIn10ms() - stopwatchTime);
            Persistent.states.timer.stopwatch.paused = false;
            Persistent.states.timer.stopwatch.running = true;
        }
    }

    function stopStopwatch() {
        stopwatchReset();
    }

    function stopwatchPause() {
        if (!root.stopwatchRunning || root.stopwatchPaused)
            return
        root.refreshStopwatch()
        Persistent.states.timer.stopwatch.start = root._encodePausedValue(stopwatchTime)
        Persistent.states.timer.stopwatch.paused = true;
    }

    function stopwatchResume() {
        let elapsed = stopwatchTime
        if (root.stopwatchPaused) {
            elapsed = root._decodePausedValue(
                Persistent.states.timer.stopwatch.start,
                stopwatchTime,
                -1)
        }
        if (elapsed === 0) Persistent.states.timer.stopwatch.laps = [];
        root.stopwatchTime = elapsed
        Persistent.states.timer.stopwatch.start = root._stopwatchTick(getCurrentTimeIn10ms() - elapsed);
        Persistent.states.timer.stopwatch.paused = false;
        if (!stopwatchRunning) Persistent.states.timer.stopwatch.running = true;
    }

    function stopwatchReset() {
        stopwatchTime = 0;
        Persistent.states.timer.stopwatch.laps = [];
        Persistent.states.timer.stopwatch.running = false;
        Persistent.states.timer.stopwatch.paused = false;
        Persistent.states.timer.stopwatch.start = 0;
    }

    function stopwatchRecordLap() {
        if (root.stopwatchRunning && !root.stopwatchPaused)
            root.refreshStopwatch();
        const stored = Persistent.states?.timer?.stopwatch?.laps
        const laps = stored && typeof stored === "object" && typeof stored.length === "number" && stored.objectName === undefined
            ? Array.from(stored) : []
        laps.push(stopwatchTime)
        Persistent.states.timer.stopwatch.laps = laps
    }

    // Countdown Timer
    function refreshCountdown() {
        const nowMs = Date.now()
        const persistedStart = Number(Persistent.states.timer.countdown.start)
        if (root._countdownDeadlineMs <= 0 || persistedStart !== root._countdownPersistedStart) {
            root._countdownDeadlineMs = (persistedStart + root.countdownDuration) * 1000
            root._countdownPersistedStart = persistedStart
        }
        const remainingMs = root._countdownDeadlineMs - nowMs
        countdownSecondsLeft = Math.min(root.countdownDuration, root._remainingSecondsFromMs(remainingMs));

        if (countdownSecondsLeft <= 0 && countdownRunning) {
            Persistent.states.timer.countdown.running = false;
            Persistent.states.timer.countdown.paused = false;
            root._countdownDeadlineMs = 0
            root._countdownPausedRemainingMs = 0
            const expiredRecently = remainingMs > -120000;
            const finishBody = root.countdownLabel.length > 0
                ? (Translation.tr("Time's up!") + " · " + root.countdownLabel)
                : Translation.tr("Time's up!");
            root.countdownLabel = "";
            if (expiredRecently) {
                Notifications.sendInternal({
                    summary: "Timer",
                    body: finishBody,
                    appName: "Shell",
                    appIcon: "alarm-symbolic",
                });
                if (Config.options?.sounds?.timer ?? false) {
                    Audio.playEvent("timerDone");
                }
            }
        }
    }

    function startCountdown(seconds: int, label = ""): void {
        const normalized = root._positiveInt(seconds, 300);
        const nowMs = Date.now()
        root.countdownLabel = String(label ?? "").trim();
        root._countdownDeadlineMs = nowMs + normalized * 1000
        root._countdownPausedRemainingMs = 0
        if (Persistent.ready && Persistent.states?.timer?.countdown) {
            Persistent.states.timer.countdown.duration = normalized;
            Persistent.states.timer.countdown.start = Math.floor(nowMs / 1000);
            root._countdownPersistedStart = Number(Persistent.states.timer.countdown.start)
            Persistent.states.timer.countdown.paused = false;
            Persistent.states.timer.countdown.running = true;
            Persistent.states.timer.tab = 1;
        }
        countdownSecondsLeft = normalized;
        root._scheduleNextSecondTick()
    }

    function toggleCountdown(): void {
        const nowMs = Date.now()
        if (countdownRunning) {
            if (countdownPaused) {
                const remaining = root._decodePausedValue(
                    Persistent.states.timer.countdown.start,
                    countdownSecondsLeft,
                    countdownDuration)
                const remMs = (root._countdownPausedRemainingMs > 0
                        && Math.ceil(root._countdownPausedRemainingMs / 1000) === remaining)
                    ? root._countdownPausedRemainingMs
                    : remaining * 1000
                countdownSecondsLeft = remaining
                root._countdownDeadlineMs = nowMs + remMs
                root._countdownPausedRemainingMs = 0
                Persistent.states.timer.countdown.start = Math.floor((root._countdownDeadlineMs - countdownDuration * 1000) / 1000)
                root._countdownPersistedStart = Number(Persistent.states.timer.countdown.start)
                Persistent.states.timer.countdown.paused = false
            } else {
                root.refreshCountdown()
                if (!root.countdownRunning) {
                    root._scheduleNextSecondTick()
                    return
                }
                root._countdownPausedRemainingMs = Math.max(0, root._countdownDeadlineMs - Date.now())
                root._countdownDeadlineMs = 0
                Persistent.states.timer.countdown.start = root._encodePausedValue(countdownSecondsLeft)
                root._countdownPersistedStart = Number(Persistent.states.timer.countdown.start)
                Persistent.states.timer.countdown.paused = true
            }
        } else {
            if (countdownSecondsLeft <= 0)
                return;
            const remMs = countdownSecondsLeft * 1000
            root._countdownDeadlineMs = nowMs + remMs
            root._countdownPausedRemainingMs = 0
            Persistent.states.timer.countdown.start = Math.floor((root._countdownDeadlineMs - countdownDuration * 1000) / 1000)
            root._countdownPersistedStart = Number(Persistent.states.timer.countdown.start)
            Persistent.states.timer.countdown.paused = false;
            Persistent.states.timer.countdown.running = true;
        }
        root._scheduleNextSecondTick()
    }

    function stopCountdown(): void {
        resetCountdown();
    }

    function resetCountdown(): void {
        Persistent.states.timer.countdown.running = false;
        Persistent.states.timer.countdown.paused = false;
        root.countdownLabel = "";
        root._countdownDeadlineMs = 0
        root._countdownPausedRemainingMs = 0
        countdownSecondsLeft = countdownDuration;
        Persistent.states.timer.countdown.start = getCurrentTimeInSeconds();
        root._countdownPersistedStart = Number(Persistent.states.timer.countdown.start)
        root._scheduleNextSecondTick()
    }

    function setCountdownDuration(seconds: int): void {
        const normalized = root._positiveInt(seconds, 300)
        Persistent.states.timer.countdown.duration = normalized;
        if (!countdownRunning) {
            root._countdownDeadlineMs = 0
            root._countdownPausedRemainingMs = 0
            countdownSecondsLeft = normalized;
            root._scheduleNextSecondTick()
        }
    }
}
