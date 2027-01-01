pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io

/**
 * Automatically reloads generated material colors.
 * It is necessary to run reapplyTheme() on startup because Singletons are lazily loaded.
 *
 * When a manual theme is selected (Config.options.appearance.theme !== "auto"),
 * this loader will not apply wallpaper colors, allowing the manual theme to remain active.
 *
 * Scheme variant generation (applySchemeVariant) runs switchwall.sh with a seed color.
 * Colors are force-applied from colors.json when the process exits, bypassing the
 * isAutoTheme gate to ensure variant colors always reach Appearance.m3colors.
 */
Singleton {
    id: root
    property string filePath: Directories.generatedMaterialThemePath
    property bool ready: false

    // THEME-PERF-08: owner-controlled live profiling. The runtime marker can
    // be toggled without restarting the Quickshell process. It is never used
    // to mutate theme settings or to trigger a wallpaper change.
    readonly property string themeRuntimeRoot: (Quickshell.env("XDG_RUNTIME_DIR")
        || ((Quickshell.env("HOME") || "/tmp") + "/.cache")) + "/alis-theme-perf08"
    property bool themeRuntimeEnabled: false
    readonly property bool themeProfileEnabled:
        Quickshell.env("ALIS_THEME_PROFILE") === "1" || root.themeRuntimeEnabled
    readonly property string themeProfileLogPath: root.themeRuntimeRoot + "/trace.log"
    property double themeProfileFileEventMs: 0
    property double themeProfileExternalRequestedMs: 0
    // THEME-PERF-09: a complete-publication token from switchwall.sh. The
    // ordinary colors.json watcher remains the fallback for older generators,
    // startup/recovery and arbitrary external theme requests.
    readonly property string generationReadyPath: root.filePath.replace(/\/colors\.json$/, "/theme-generation-ready.txt")
    property string _lastGenerationReadyToken: ""
    property bool _generationReadyPrimed: false
    property bool _generationReadyFileChanged: false
    property bool _generationReadyPendingPalette: false
    property string _lastFastPaletteContent: ""
    property string _lastFallbackPaletteContent: ""
    function themeProfileStage(stage, durationMs) {
        if (root.themeProfileEnabled)
            console.info("[THEME-PERF-04] scope=qml stage=" + stage
                + " ms=" + Math.max(0, durationMs).toFixed(3)
                + " epoch_ms=" + Date.now())
    }

    // FileView may be initialized before the profiler creates its marker;
    // the low-frequency refresh also catches creation and removal safely.
    FileView {
        id: themeProfileControl
        path: Qt.resolvedUrl(root.themeRuntimeRoot + "/enabled")
        printErrors: false
        watchChanges: true
        onFileChanged: themeProfileControl.reload()
        onLoadedChanged: root.themeRuntimeEnabled =
            themeProfileControl.loaded && themeProfileControl.text().trim() === "1"
    }
    Timer {
        interval: 1500
        running: root.themeProfileEnabled
        repeat: true
        onTriggered: {
            themeProfileControl.reload()
            root.themeRuntimeEnabled = themeProfileControl.loaded
                && themeProfileControl.text().trim() === "1"
        }
    }

    // A new readiness token cannot launch external modules until the QML
    // palette itself has been reloaded and applied. Do not mistake a marker
    // from a previous shell launch for a new generation.
    function _acceptGenerationReady(): void {
        if (!generationReadyFileView.loaded) return
        const token = String(generationReadyFileView.text() ?? "").trim()
        if (!token) return
        if (!root._generationReadyPrimed) {
            root._generationReadyPrimed = true
            root._lastGenerationReadyToken = token
            if (!root._generationReadyFileChanged) return
        } else if (token === root._lastGenerationReadyToken) {
            return
        }
        root._lastGenerationReadyToken = token
        root._generationReadyFileChanged = false
        root._generationReadyPendingPalette = true
        root.themeProfileStage("qml_generation_ready", 0)
        themeFileView.reload()
    }

    FileView {
        id: generationReadyFileView
        path: Qt.resolvedUrl(root.generationReadyPath)
        watchChanges: true
        printErrors: false
        onFileChanged: {
            root._generationReadyFileChanged = true
            generationReadyFileView.reload()
        }
        // onLoaded is emitted after *every* successful reload. The bool
        // loaded may stay true across reloads; onLoadedChanged can therefore
        // silently miss the ready marker after the initial read.
        onLoaded: root._acceptGenerationReady()
    }

    property bool previewActive: false
    property string previewPath: ""
    property int _previewSerial: 0
    property var _previewBaseline: null
    property var _previewPalette: null
    property var _previewPending: null
    property bool _previewWaitingForPresentation: false
    property bool _previewExternalDeferred: false
    property var _previewPaletteCache: ({})
    property var _previewPaletteCacheOrder: []
    property var _previewWorkerInFlight: null
    property bool _previewWorkerDisabled: Quickshell.env("ALIS_NATIVE_BACKEND") === "python"
    property var _previewPrefetchQueue: []
    property var _m3KeyMap: ({})

    function _snapshotColors(): var {
        const result = {}
        for (const key of Object.keys(Appearance.m3colors))
            if (key.startsWith("m3") || /^term\d+$/.test(key) || ["darkmode", "transparent"].includes(key))
                if (typeof Appearance.m3colors[key] !== "function") {
                    const value = Appearance.m3colors[key]
                    // QColor wrappers can refer back to a mutable QML property.
                    // Store independent values so preview cannot change its own
                    // restore point while applying the highlighted palette.
                    result[key] = typeof value === "boolean" ? value : String(value)
                }
        return result
    }

    function _buildPreviewSpec(path: string, thumbnail: string, darkMode: bool): var {
        const settings = Config.options?.appearance
        const theming = settings?.wallpaperTheming
        const terminal = theming?.terminalColorAdjustments
        const generation = theming?.terminalGenerationProps
        const options = {
            mode: darkMode ? "dark" : "light",
            scheme: settings?.palette?.type ?? "auto", thumbnail: String(thumbnail),
            "color-strength": theming?.colorStrength ?? 1,
            term_saturation: terminal?.saturation ?? .65,
            term_brightness: terminal?.brightness ?? .60,
            harmony: terminal?.harmony ?? generation?.harmony ?? .40,
            term_bg_brightness: terminal?.backgroundBrightness ?? .50,
            harmonize_threshold: generation?.harmonizeThreshold ?? 100,
            term_fg_boost: generation?.termFgBoost ?? .35,
            soften: settings?.softenColors ?? false, "invert-hue": settings?.colorInvert ?? false
        }
        const cacheKey = `${path}\n${options.mode}|${options.scheme}|${options["color-strength"]}|${options.soften}|${options["invert-hue"]}|${options.term_saturation}|${options.term_brightness}|${options.harmony}|${options.term_bg_brightness}|${options.harmonize_threshold}|${options.term_fg_boost}`
        return { options: options, cacheKey: cacheKey }
    }

    function _storeCachedPreviewPalette(cacheKey: string, candidate: var): void {
        if (!cacheKey || !candidate?.background || !candidate?.primary)
            return
        if (!root._previewPaletteCache[cacheKey]) {
            root._previewPaletteCacheOrder.push(cacheKey)
            if (root._previewPaletteCacheOrder.length > 256) {
                const oldest = root._previewPaletteCacheOrder.shift()
                delete root._previewPaletteCache[oldest]
            }
        }
        root._previewPaletteCache[cacheKey] = candidate
    }

    function previewWallpaperColors(path: string, thumbnail = "", deferUntilPresented = false): void {
        if (!path) { root.cancelColorPreview(); return }
        if (!root.previewActive) {
            root._previewBaseline = root._snapshotColors()
            root.previewActive = true
        }
        previewWorkerIdleTimer.stop()
        const spec = root._buildPreviewSpec(path, thumbnail, Boolean(root._previewBaseline.darkmode))
        const options = spec.options
        const cacheKey = spec.cacheKey
        root.previewPath = path
        // Generating palette colors decodes the source and launches a native
        // process. When Liquid is revealing this wallpaper, do not compete
        // with its GPU upload. A deadline still handles hidden/no-frame previews.
        root._previewWaitingForPresentation = Boolean(deferUntilPresented)
        root._previewPending = {serial: ++root._previewSerial, path: path, options: options, cacheKey: cacheKey, prefetch: false,
            command: ["/usr/bin/nice", "-n", "10",
            Quickshell.shellPath("scripts/native-dispatch"), "theme-preview", path, JSON.stringify(options)]}
        root._previewPrefetchQueue = []
        if (root._previewWaitingForPresentation) {
            previewFrameDeadline.interval = 32
            previewFrameDeadline.restart()
        } else {
            previewFrameDeadline.stop()
            root._startNextPreview()
        }
    }

    function prefetchWallpaperColors(path: string, thumbnail = ""): void {
        if (!path || root._previewWorkerDisabled)
            return
        const darkMode = root.previewActive && root._previewBaseline
            ? Boolean(root._previewBaseline.darkmode)
            : Boolean(Appearance.m3colors.darkmode)
        const spec = root._buildPreviewSpec(path, thumbnail, darkMode)
        if (root._previewPaletteCache[spec.cacheKey])
            return
        for (let i = 0; i < root._previewPrefetchQueue.length; ++i) {
            if (root._previewPrefetchQueue[i].cacheKey === spec.cacheKey)
                return
        }
        const next = root._previewPrefetchQueue.slice()
        next.push({ serial: 0, path: path, options: spec.options, cacheKey: spec.cacheKey, prefetch: true })
        if (next.length > 10)
            next.shift()
        root._previewPrefetchQueue = next
        if (!root._previewWaitingForPresentation && !root._previewPending && !root._previewWorkerInFlight && !previewProcess.running)
            root._startNextPreview()
    }

    function previewWallpaperPresented(path: string): void {
        if (!root.previewActive || !root._previewWaitingForPresentation
                || String(path ?? "") !== root.previewPath)
            return
        // Release after 2-frame texture prime so palette colors animate in
        // parallel with the Liquid transition; latest selection still wins.
        previewFrameDeadline.interval = 16
        previewFrameDeadline.restart()
    }

    Timer {
        id: previewFrameDeadline
        repeat: false
        interval: 32
        onTriggered: {
            root._previewWaitingForPresentation = false
            root._startNextPreview()
        }
    }

    Timer {
        id: previewWorkerIdleTimer
        repeat: false
        interval: 30000
        onTriggered: {
            if (!root.previewActive && !root._previewPending && !root._previewWorkerInFlight && root._previewPrefetchQueue.length === 0) {
                if (previewWorkerProcess.running && !previewWorkerProcess.stoppingForIdle) {
                    previewWorkerProcess.stoppingForIdle = true
                    if (previewWorkerProcess.started) {
                        previewWorkerProcess.write("quit\n")
                    }
                    previewWorkerProcess.stdinEnabled = false
                    previewWorkerForceStopTimer.restart()
                }
            }
        }
    }

    Timer {
        id: previewWorkerForceStopTimer
        repeat: false
        interval: 1000
        onTriggered: {
            if (previewWorkerProcess.running && previewWorkerProcess.stoppingForIdle)
                previewWorkerProcess.running = false
        }
    }

    function _dispatchPreviewWorker(request: var): bool {
        if (root._previewWorkerDisabled || previewWorkerProcess.stoppingForIdle)
            return false
        const payload = JSON.stringify({
            serial: request.serial,
            cacheKey: request.cacheKey ?? "",
            prefetch: Boolean(request.prefetch),
            path: request.path,
            options: request.options
        }) + "\n"
        root._previewWorkerInFlight = request
        previewWorkerIdleTimer.stop()
        if (!previewWorkerProcess.running) {
            previewWorkerProcess.started = false
            previewWorkerProcess.stoppingForIdle = false
            previewWorkerProcess.pendingWrite = payload
            previewWorkerProcess.stdinEnabled = true
            previewWorkerProcess.running = true
            if (!previewWorkerProcess.running) {
                previewWorkerProcess.pendingWrite = ""
                root._previewWorkerInFlight = null
                return false
            }
            return true
        }
        if (!previewWorkerProcess.started) {
            previewWorkerProcess.pendingWrite = payload
            return true
        }
        previewWorkerProcess.write(payload)
        return true
    }

    function _startNextPreview(): void {
        if (!root._previewWaitingForPresentation && root._previewPending?.cacheKey) {
            const cached = root._previewPaletteCache[root._previewPending.cacheKey]
            if (cached) {
                const cachedReq = root._previewPending
                root._previewPending = null
                if (root.previewActive && cachedReq.serial === root._previewSerial) {
                    root._previewPalette = cached
                    root._applyPalette(cached)
                }
                if (root._previewPrefetchQueue.length > 0)
                    Qt.callLater(root._startNextPreview)
                return
            }
        }
        if (root._previewWaitingForPresentation || previewProcess.running || root._previewWorkerInFlight !== null) return
        if (root._previewPending) {
            const request = root._previewPending
            root._previewPending = null
            if (root._dispatchPreviewWorker(request))
                return
            previewProcess.serial = request.serial
            previewProcess.cacheKey = request.cacheKey ?? ""
            previewProcess.command = request.command
            previewProcess.running = true
            return
        }
        if (!root._previewWorkerDisabled && root._previewPrefetchQueue.length > 0) {
            const nextQueue = root._previewPrefetchQueue.slice()
            while (nextQueue.length > 0) {
                const pf = nextQueue.shift()
                if (!pf || root._previewPaletteCache[pf.cacheKey])
                    continue
                root._previewPrefetchQueue = nextQueue
                root._dispatchPreviewWorker(pf)
                return
            }
            root._previewPrefetchQueue = []
        }
        if (!root.previewActive && previewWorkerProcess.running)
            previewWorkerIdleTimer.restart()
    }

    function _handleWorkerLine(rawLine: string): void {
        const text = String(rawLine ?? "").trim()
        if (!text)
            return
        let msg = null
        try {
            msg = JSON.parse(text)
        } catch (error) {
            root._log("[MaterialThemeLoader] invalid preview worker line:", error)
            return
        }
        const inFlight = root._previewWorkerInFlight
        root._previewWorkerInFlight = null
        const serial = Number(msg?.serial ?? 0)
        const cacheKey = String(msg?.cacheKey || inFlight?.cacheKey || "")
        const isPrefetch = Boolean(msg?.prefetch || inFlight?.prefetch)
        const candidate = (msg?.ok && msg?.palette?.background && msg?.palette?.primary) ? msg.palette : null
        if (candidate)
            root._storeCachedPreviewPalette(cacheKey, candidate)
        if (!isPrefetch && root.previewActive && serial === root._previewSerial) {
            if (candidate) {
                root._previewPalette = candidate
                root._applyPalette(candidate)
            } else {
                root._previewPalette = null
                root._restorePreviewBaseline()
            }
        }
        Qt.callLater(root._startNextPreview)
    }

    function _finishPreview(code: int): void {
        let parsedPalette = null
        if (code === 0) {
            try {
                const candidate = JSON.parse(previewProcess.output)
                if (candidate?.background && candidate?.primary) {
                    parsedPalette = candidate
                    root._storeCachedPreviewPalette(previewProcess.cacheKey, candidate)
                }
            } catch (error) { root._log("[MaterialThemeLoader] invalid preview:", error) }
        }
        if (code === 0 && root.previewActive && previewProcess.serial === root._previewSerial) {
            if (parsedPalette) {
                root._previewPalette = parsedPalette
                root._applyPalette(parsedPalette)
            }
        } else if (root.previewActive && previewProcess.serial === root._previewSerial) {
            root._previewPalette = null
            root._restorePreviewBaseline()
        }
        Qt.callLater(root._startNextPreview)
    }

    function cancelColorPreview(): void {
        root._previewPrefetchQueue = []
        if (!root.previewActive) {
            if (previewWorkerProcess.running)
                previewWorkerIdleTimer.restart()
            return
        }
        previewFrameDeadline.stop()
        root._previewWaitingForPresentation = false
        root.previewActive = false
        root.previewPath = ""
        ++root._previewSerial
        root._previewPending = null
        root._restorePreviewBaseline()
        root._previewBaseline = null
        root._previewPalette = null
        if (previewWorkerProcess.running)
            previewWorkerIdleTimer.restart()
        if (root._previewExternalDeferred) {
            root._previewExternalDeferred = false
            root.requestExternalApply(false, "preview-cancel")
        }
    }

    function commitColorPreview(path = ""): void {
        root._previewPrefetchQueue = []
        if (!root.previewActive) {
            if (previewWorkerProcess.running)
                previewWorkerIdleTimer.restart()
            return
        }
        if (root._previewPending?.cacheKey) {
            const cached = root._previewPaletteCache[root._previewPending.cacheKey]
            if (cached && root._previewPending.serial === root._previewSerial) {
                root._previewPalette = cached
                root._applyPalette(cached)
            }
        }
        const target = String(path ?? "")
        const keepPreviewPalette = root._previewPalette !== null
            && (target.length === 0 || target === root.previewPath)
        previewFrameDeadline.stop()
        root._previewWaitingForPresentation = false
        root.previewActive = false
        root.previewPath = ""
        ++root._previewSerial
        root._previewPending = null
        if (!keepPreviewPalette)
            root._restorePreviewBaseline()
        root._previewBaseline = null
        root._previewPalette = null
        root._previewExternalDeferred = false
        if (previewWorkerProcess.running)
            previewWorkerIdleTimer.restart()
    }

    function _restorePreviewBaseline(): void {
        const baseline = root._previewBaseline ?? {}
        if (baseline.darkmode !== undefined && Appearance.m3colors.darkmode !== baseline.darkmode)
            Appearance.m3colors.darkmode = baseline.darkmode
        for (const key of Object.keys(baseline)) {
            if (key === "darkmode")
                continue
            const currentVal = Appearance.m3colors[key]
            const nextVal = baseline[key]
            if (typeof currentVal === "boolean") {
                if (currentVal !== nextVal)
                    Appearance.m3colors[key] = nextVal
            } else if (String(currentVal).toLowerCase() !== String(nextVal).toLowerCase()) {
                Appearance.m3colors[key] = nextVal
            }
        }
    }

    Process {
        id: previewWorkerProcess
        property bool started: false
        property bool stoppingForIdle: false
        property string pendingWrite: ""
        stdinEnabled: true
        command: ["/usr/bin/nice", "-n", "10", Quickshell.shellPath("native/bin/alis-theme"), "--preview-stdin"]
        stdout: SplitParser {
            onRead: line => root._handleWorkerLine(line)
        }
        onStarted: {
            previewWorkerProcess.started = true
            if (previewWorkerProcess.stoppingForIdle) {
                previewWorkerProcess.write("quit\n")
                previewWorkerProcess.stdinEnabled = false
                previewWorkerForceStopTimer.restart()
                return
            }
            if (previewWorkerProcess.pendingWrite.length > 0) {
                const payload = previewWorkerProcess.pendingWrite
                previewWorkerProcess.pendingWrite = ""
                previewWorkerProcess.write(payload)
            }
        }
        onRunningChanged: {
            if (running) {
                previewWorkerProcess.started = false
                return
            }
            if (!started) {
                const wasIdleStop = previewWorkerProcess.stoppingForIdle
                previewWorkerForceStopTimer.stop()
                previewWorkerProcess.stoppingForIdle = false
                previewWorkerProcess.pendingWrite = ""
                if (!wasIdleStop)
                    root._previewWorkerDisabled = true
                const failedReq = root._previewWorkerInFlight
                root._previewWorkerInFlight = null
                if (failedReq && !failedReq.prefetch && !root._previewPending && root.previewActive && failedReq.serial === root._previewSerial)
                    root._previewPending = failedReq
                Qt.callLater(root._startNextPreview)
            }
        }
        onExited: code => {
            const wasIdleStop = previewWorkerProcess.stoppingForIdle
            previewWorkerForceStopTimer.stop()
            previewWorkerProcess.stoppingForIdle = false
            previewWorkerProcess.pendingWrite = ""
            const failedReq = root._previewWorkerInFlight
            root._previewWorkerInFlight = null
            if (code !== 0 && !wasIdleStop)
                root._previewWorkerDisabled = true
            if (failedReq && !failedReq.prefetch && !root._previewPending && root.previewActive && failedReq.serial === root._previewSerial)
                root._previewPending = failedReq
            if (root._previewPending || root._previewPrefetchQueue.length > 0)
                Qt.callLater(root._startNextPreview)
        }
    }

    Process {
        id: previewProcess
        property int serial: 0
        property string cacheKey: ""
        property string output: ""
        property bool started: false
        stdout: StdioCollector { onStreamFinished: previewProcess.output = text }
        onStarted: previewProcess.started = true
        onRunningChanged: {
            if (running) { started = false; output = "" }
            else if (!started) root._finishPreview(-1)
        }
        onExited: code => root._finishPreview(code)
    }

    // Set to true ONLY when a variant generation process exits successfully.
    // Consumed by the next applyColors call. Unlike the old _schemeVariantPending
    // (set at start, consumed by any file-change callback), this flag cannot be
    // prematurely cleared by unrelated file-watch events.
    property bool _forceApply: false

    readonly property bool defaultApplyExternal: (Quickshell.env("ALIS_STANDALONE_WINDOW") ?? "") !== "1"

    // Check if auto theme is selected (reads directly from Config to avoid circular dependency with ThemeService)
    readonly property bool isAutoTheme: (Config.options?.appearance?.theme ?? "auto") === "auto"

    // In the live shell, SDDM is applied by the debounced external-theme pipeline
    // after colors.json is published. Skip the generator's synchronous SDDM hook
    // only when that follow-up is guaranteed; standalone mode keeps the old path.
    function wallpaperSwitchCommand(args) {
        const command = []
        const appsAndShellEnabled = Config.options?.appearance?.wallpaperTheming?.enableAppsAndShell ?? true
        if (root.themeProfileEnabled)
            command.push("/usr/bin/env", "ALIS_THEME_PROFILE=1",
                "ALIS_THEME_PROFILE_LOG=" + root.themeProfileLogPath,
                "ALIS_THEME_PROFILE_SOURCE=qml-generator")
        if (root.defaultApplyExternal && appsAndShellEnabled) {
            if (command.length === 0)
                command.push("/usr/bin/env")
            command.push("ALIS_THEME_SKIP_SDDM_SYNC=1")
        }
        command.push("/usr/bin/bash", Directories.wallpaperSwitchScriptPath)
        return command.concat(args ?? [])
    }

    function themeExternalCommand(command) {
        const nicePrefix = ["/usr/bin/nice", "-n", "19"]
        if (!root.themeProfileEnabled)
            return nicePrefix.concat(command)
        return ["/usr/bin/env", "ALIS_THEME_PROFILE=1",
            "ALIS_THEME_PROFILE_LOG=" + root.themeProfileLogPath,
            "ALIS_THEME_PROFILE_SOURCE=qml-external"].concat(nicePrefix).concat(command)
    }

    function reapplyTheme() {
        _log("[MaterialThemeLoader] reapplyTheme called, filePath:", root.filePath)
        reloadDebounce.restart()
    }

    function colorToHex(c: color): string {
        return "#" + ((1 << 24) | (Math.round(c.r * 255) << 16) | (Math.round(c.g * 255) << 8) | Math.round(c.b * 255)).toString(16).slice(1)
    }

    // Toggle dark/light mode by running switchwall.sh with --mode and scheduling a reload.
    function setDarkMode(dark: bool): void {
        Config.setNestedValue("appearance.customTheme.darkmode", dark)
        // A manual choice is authoritative. Otherwise wallpaper brightness can
        // regenerate immediately and undo the mode the user just selected.
        if (Config.options?.appearance?.wallpaperTheming?.autoDarkLightMode ?? false)
            Config.setNestedValue("appearance.wallpaperTheming.autoDarkLightMode", false)
        darkModeProc.command = root.wallpaperSwitchCommand([
            "--mode", dark ? "dark" : "light",
            "--noswitch"
        ])
        root.themeProfileStage("qml_dark_mode_generator_request", 0)
        darkModeProc.running = true
    }

    // Apply a scheme variant using a seed color.
    // Works for both auto and static themes. Persists seed in config, then runs
    // the color generation script. Colors are force-applied on process exit.
    // `mode` must be "dark" or "light" — without it, switchwall.sh falls back to
    // gsettings which is typically "prefer-dark", breaking light presets.
    function applySchemeVariant(seedColor: string, variant: string, mode: string): void {
        // Clear any stale force flag from a previous run
        root._forceApply = false
        Config.setNestedValue("appearance.palette.accentColor", seedColor)
        schemeVariantProc.command = root.wallpaperSwitchCommand([
            "--noswitch",
            "--skip-accent-write",
            "--color", seedColor,
            "--type", variant,
            "--mode", mode
        ])
        root.themeProfileStage("qml_scheme_variant_generator_request", 0)
        schemeVariantProc.running = true
    }

    function _finishGenerator(name: string, code: int, immediateReload: bool, spawnFailed: bool): void {
        if (spawnFailed) {
            console.warn("[MaterialThemeLoader]", name, "generator failed to start")
        } else if (code === 0) {
            // Only a confirmed successful generation may bypass the manual-theme
            // apply gate. Startup failures and non-zero exits must never reuse a
            // stale colors.json as if it belonged to the requested generation.
            root._forceApply = true
            if (immediateReload)
                reloadDebounce.restart()
        }

        // Preserve the existing non-zero-exit recovery semantics for startup
        // failures too: poll for a late/partial file update and refresh external
        // targets without asserting that generation itself succeeded.
        root.scheduleReload()
        root.requestExternalApply(false, "generator-exit")
    }

    Process {
        id: schemeVariantProc
        running: false
        property bool startObserved: false
        onRunningChanged: {
            if (schemeVariantProc.running) {
                schemeVariantProc.startObserved = false
                return
            }
            if (schemeVariantProc.startObserved)
                return

            root._finishGenerator("scheme variant", -1, true, true)
        }
        onStarted: schemeVariantProc.startObserved = true
        onExited: (code, status) => root._finishGenerator("scheme variant", code, true, false)
    }

    Process {
        id: darkModeProc
        running: false
        property bool startObserved: false
        onRunningChanged: {
            if (darkModeProc.running) {
                darkModeProc.startObserved = false
                return
            }
            if (darkModeProc.startObserved)
                return

            root._finishGenerator("dark mode", -1, true, true)
        }
        onStarted: darkModeProc.startObserved = true
        onExited: (code, status) => root._finishGenerator("dark mode", code, true, false)
    }

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(...args);
    }

    function applyColors(fileContent): bool {
        _log("[MaterialThemeLoader] applyColors called, isAutoTheme:", root.isAutoTheme, "_forceApply:", root._forceApply)
        // Gate: only apply when auto theme is active OR we have an explicit
        // force flag from a completed variant/dark-mode generation.
        if (!root.isAutoTheme && !root._forceApply) {
            _log("[MaterialThemeLoader] BLOCKED by gate (not auto, no force)")
            return false;
        }
        if (!fileContent || fileContent.trim().length === 0) {
            _log("[MaterialThemeLoader] BLOCKED — empty file content (keeping _forceApply for retry)")
            return false
        }

        let json
        try {
            json = JSON.parse(fileContent)
        } catch (e) {
            _log("[MaterialThemeLoader] BLOCKED — JSON parse error (keeping _forceApply for retry):", e)
            return false
        }

        if (!json || typeof json !== "object" || !json.background) {
            _log("[MaterialThemeLoader] BLOCKED — invalid JSON structure (no background key)")
            return false
        }

        // Consume _forceApply only after successful validation — failed reads
        // must keep the flag so the poll timer can retry.
        root._forceApply = false
        const paletteStarted = root.themeProfileEnabled ? Date.now() : 0

        _log("[MaterialThemeLoader] Applying", Object.keys(json).length, "color keys, bg:", json.background, "primary:", json.primary)
        root._applyPalette(json)
        // A real update during browsing becomes the new restore point. The
        // highlighted palette remains transient until the picker closes.
        if (root.previewActive) {
            root._previewBaseline = root._snapshotColors()
            if (root._previewPalette) root._applyPalette(root._previewPalette)
        }
        if (root.themeProfileEnabled)
            root.themeProfileStage("qml_palette_apply", Date.now() - paletteStarted)
        return true
    }

    function _applyPalette(json): void {
        let nextDarkmode = Appearance.m3colors.darkmode
        if (typeof json.darkmode === "boolean") {
            nextDarkmode = json.darkmode
        } else if (typeof json.darkmode === "string") {
            nextDarkmode = json.darkmode === "true"
        } else if (json.background !== undefined) {
            nextDarkmode = (Qt.color(json.background).hslLightness < 0.5)
        } else {
            nextDarkmode = (Appearance.m3colors.m3background.hslLightness < 0.5)
        }
        if (Appearance.m3colors.darkmode !== nextDarkmode)
            Appearance.m3colors.darkmode = nextDarkmode

        const keyMap = root._m3KeyMap
        for (const key in json) {
            if (json.hasOwnProperty(key)) {
                if (key === "darkmode")
                    continue
                let m3Key = keyMap[key]
                if (m3Key === undefined) {
                    const camelCaseKey = key.replace(/_([a-z])/g, (g) => g[1].toUpperCase())
                    const noPrefix = camelCaseKey.startsWith("term") || camelCaseKey === "darkmode" || camelCaseKey === "transparent"
                    m3Key = noPrefix ? camelCaseKey : `m3${camelCaseKey}`
                    keyMap[key] = m3Key
                }
                const currentVal = Appearance.m3colors[m3Key]
                if (currentVal === undefined)
                    continue
                const nextVal = json[key]
                if (typeof currentVal === "boolean") {
                    const boolVal = typeof nextVal === "boolean" ? nextVal : nextVal === "true"
                    if (currentVal !== boolVal)
                        Appearance.m3colors[m3Key] = boolVal
                } else if (String(currentVal).toLowerCase() !== String(nextVal).toLowerCase()) {
                    Appearance.m3colors[m3Key] = nextVal
                }
            }
        }
        _log("[MaterialThemeLoader] Colors applied successfully, darkmode:", Appearance.m3colors.darkmode)
    }

    function resetFilePathNextTime() {
        resetFilePathNextWallpaperChange.enabled = !!(Config.options?.background)
    }

    // Force a re-read of colors.json via polling, as a safety net when
    // file-change notifications are missed on some systems.
    function scheduleReload() {
        reloadPollTimer.remainingAttempts = 6
        reloadPollTimer.restart()
    }

    Timer {
        id: reloadPollTimer
        interval: 800
        repeat: true
        running: false
        property int remainingAttempts: 0
        onTriggered: {
            if (remainingAttempts <= 0) {
                running = false
                return
            }
            remainingAttempts--
            themeFileView.reload()
            const content = themeFileView.text()
            if (content && content.trim().length > 0) {
                root.applyColors(content)
                if (remainingAttempts <= 0) running = false
            }
        }
    }

    Connections {
        id: resetFilePathNextWallpaperChange
        enabled: false
        target: Config.options?.background ?? null
        function onWallpaperPathChanged() {
            root.filePath = ""
            root.filePath = Directories.generatedMaterialThemePath
            resetFilePathNextWallpaperChange.enabled = false
        }
    }

    // Reactive colorInvert toggle: regenerate colors from wallpaper with
    // --invert-hue flag. The motor recalculates optimal tones for the
    // complementary hue, producing a natural palette.
    Connections {
        target: Config.options?.appearance ?? null
        function onColorInvertChanged() {
            root._log("[MaterialThemeLoader] colorInvert changed, regenerating from wallpaper")
            root.themeProfileStage("qml_color_invert_generator_request", 0)
            colorInvertProc.running = true
        }
    }

    Process {
        id: colorInvertProc
        running: false
        property bool startObserved: false
        command: root.wallpaperSwitchCommand([
            "--noswitch",
            "--skip-accent-write"
        ])
        onRunningChanged: {
            if (colorInvertProc.running) {
                colorInvertProc.startObserved = false
                return
            }
            if (colorInvertProc.startObserved)
                return

            root._finishGenerator("color invert", -1, false, true)
        }
        onStarted: colorInvertProc.startObserved = true
        onExited: (code, status) => root._finishGenerator("color invert", code, false, false)
    }

    Timer {
        id: delayedFileRead
        interval: Config.options?.hacks?.arbitraryRaceConditionDelay ?? 100
        repeat: false
        running: false
        onTriggered: {
            root.applyColors(themeFileView.text())
        }
    }

    // Single owner of external theme application. Every path that used to spawn
    // applycolor.sh on its own (ThemeService's auto branch, ThemePresets' preset
    // fan-out, variant/dark-mode process exits) routes here instead, so the
    // debounce collapses them into one run and the style overlay below is
    // guaranteed to land before any module reads the palette.
    function requestExternalApply(generationReady = false, reason = "other"): void {
        if (root.themeProfileEnabled) {
            root.themeProfileExternalRequestedMs = Date.now()
            // Fixed allowlist: expose only caller identity in sanitized traces.
            const source = ["preview-cancel", "generator-exit", "global-style",
                    "file-fallback", "loaded-fallback", "theme-service", "post-transition"].includes(reason)
                    ? reason
                    : (generationReady ? "ready" : "other")
            root.themeProfileStage("qml_external_request_" + source, 0)
        }
        // Fast only after a validated generation-ready token, post-transition handoff,
        // or a successful QML palette apply. All other callers retain the original 600ms
        // coalescing/recovery behavior.
        if (generationReady || reason === "post-transition") {
            delayedExternalApply.interval = 45
            delayedExternalApply.restart()
        } else if (!(delayedExternalApply.running && delayedExternalApply.interval === 45)) {
            delayedExternalApply.interval = 600
            delayedExternalApply.restart()
        }
    }

    Timer {
        id: delayedExternalApply
        interval: 600
        repeat: false
        running: false
        onTriggered: {
            if (root.themeProfileEnabled && root.themeProfileExternalRequestedMs > 0)
                root.themeProfileStage("qml_external_debounce",
                    Date.now() - root.themeProfileExternalRequestedMs)
            root._applyExternalTheming()
        }
    }

    property bool transitionActive: false
    property bool _transitionExternalDeferred: false

    function notifyWallpaperTransitionStarted(settleMs = 800): void {
        root.transitionActive = true
        transitionSettleTimer.interval = Math.max(300, settleMs + 50)
        transitionSettleTimer.restart()
    }

    function notifyWallpaperTransitionFinished(): void {
        transitionSettleTimer.stop()
        if (root.transitionActive) {
            root.transitionActive = false
            if (root._transitionExternalDeferred) {
                root._transitionExternalDeferred = false
                root.requestExternalApply(true, "post-transition")
            }
        }
    }

    Timer {
        id: transitionSettleTimer
        repeat: false
        interval: 850
        onTriggered: {
            if (root.transitionActive) {
                root.transitionActive = false
                if (root._transitionExternalDeferred) {
                    root._transitionExternalDeferred = false
                    root.requestExternalApply(true, "post-transition")
                }
            }
        }
    }

    // Re-apply external theming when the global style changes. The Material
    // palette is unchanged, so a full switchwall.sh re-extraction would be
    // wasted work — only the surface ramp the overlay writes has to catch up.
    Connections {
        target: Config.options?.appearance ?? null
        function onGlobalStyleChanged() {
            root._log("[MaterialThemeLoader] globalStyle changed, re-applying external theming")
            root.requestExternalApply(false, "global-style")
        }
    }

    function _shq(value: string): string {
        return "'" + String(value).replace(/'/g, "'\\''") + "'"
    }

    // Flatten a token onto its backdrop. Style tokens are free to carry alpha
    // (cookie's hairline and inkMuted do); app-palette.json consumers are not.
    function _solid(value, backdrop): color {
        const c = Qt.color(value)
        if (!c.valid || c.a <= 0.001) return Qt.color(backdrop)
        if (c.a >= 0.999) return c
        return ColorUtils.mix(c, backdrop, c.a)
    }

    // The effective surface ramp of the active global style, in the shape
    // build_app_palette() emits. Same derivations as the generator — only the
    // input ramp differs, because Regalia, ZZZ, and Cookie replace the Material
    // containers with their own plates and every other style resolves back to
    // the Material roles.
    function _styleAppPaletteOverlay(): var {
        const c = Appearance.colors
        if (!c) return null

        const l0 = _solid(c.colLayer0Base, Appearance.m3colors.m3background)
        const l1 = _solid(c.colLayer1Base, l0)
        const l2 = _solid(c.colLayer2Base, l1)
        const l3 = _solid(c.colLayer3Base, l2)
        const l4 = _solid(c.colLayer4Base, l3)

        const on0 = _solid(c.colOnLayer0, l0)
        const on1 = _solid(c.colOnLayer1, l1)
        const on2 = _solid(c.colOnLayer2, l2)
        const on3 = _solid(c.colOnLayer3, l3)
        const on4 = _solid(c.colOnLayer4, l4)

        const outline = _solid(c.colOutline, l1)
        const outlineVariant = _solid(c.colOutlineVariant, l1)
        const accent = _solid(c.colPrimary, l1)
        const onAccent = _solid(c.colOnPrimary, accent)
        const accentContainer = _solid(c.colPrimaryContainer, l2)
        const onAccentContainer = _solid(c.colOnPrimaryContainer, accentContainer)

        const layer1Hover = ColorUtils.mix(l1, on1, 0.92)
        const layer1Active = ColorUtils.mix(l1, on1, 0.85)
        const subtext = Appearance.m3colors.darkmode
            ? ColorUtils.ensureReadable(ColorUtils.mix(on1, l1, 0.75), l1, 3.0)
            : ColorUtils.ensureReadable(ColorUtils.mix(on1, l1, 0.75), layer1Active, 4.5)
        const selection = ColorUtils.quietSelection(accentContainer, l0, false)
        const selectionHover = ColorUtils.quietSelection(accentContainer, l0, true)
        const onSelection = ColorUtils.ensureReadable(on3, selection, 4.5)

        const hex = root.colorToHex
        return {
            "background": hex(l0),
            "on_background": hex(on0),
            "surface": hex(l0),
            "on_surface": hex(on1),
            "surface_dim": hex(l0),
            "surface_bright": hex(l3),
            "surface_container_lowest": hex(l0),
            "surface_container_low": hex(l1),
            "surface_container": hex(l2),
            "surface_container_high": hex(l3),
            "surface_container_highest": hex(l4),
            "outline": hex(outline),
            "outline_variant": hex(outlineVariant),
            "primary": hex(accent),
            "on_primary": hex(onAccent),
            "primary_container": hex(accentContainer),
            "on_primary_container": hex(onAccentContainer),
            "app_background": hex(l0),
            "app_foreground": hex(on0),
            "app_subtext": hex(subtext),
            "app_surface": hex(l1),
            "app_surface_hover": hex(layer1Hover),
            "app_surface_active": hex(layer1Active),
            "app_surface_elevated": hex(l2),
            "app_surface_elevated_hover": hex(ColorUtils.mix(l2, on2, 0.90)),
            "app_surface_elevated_active": hex(ColorUtils.mix(l2, on2, 0.80)),
            "app_surface_popup": hex(l3),
            "app_surface_popup_hover": hex(ColorUtils.mix(l3, on3, 0.90)),
            "app_surface_popup_active": hex(ColorUtils.mix(l3, on3, 0.80)),
            "app_on_surface": hex(on1),
            "app_on_surface_elevated": hex(on2),
            "app_on_surface_popup": hex(on3),
            "app_on_surface_highest": hex(on4),
            "app_border": hex(outline),
            "app_border_subtle": hex(outlineVariant),
            "app_accent": hex(accent),
            "app_on_accent": hex(onAccent),
            "app_accent_container": hex(accentContainer),
            "app_selection": hex(selection),
            "app_selection_hover": hex(selectionHover),
            "app_on_selection": hex(onSelection),
            "app_window_bg": hex(l0),
            "app_view_bg": hex(l0),
            "app_headerbar_bg": hex(l0),
            "app_sidebar_bg": hex(l0),
            "app_card_bg": hex(l1),
            "app_popover_bg": hex(l2),
            "app_dialog_bg": hex(l3),
            "app_thumbnail_bg": hex(l4)
        }
    }

    function _applyExternalTheming(): void {
        if (!root.defaultApplyExternal) return;
        if (root.themeProfileEnabled)
            root.themeProfileStage("qml_external_dispatch", 0)
        if (root.previewActive) {
            root._previewExternalDeferred = true
            return
        }
        if (root.transitionActive) {
            root._transitionExternalDeferred = true
            return
        }
        const applyColorPath = Directories.scriptsPath + "/colors/applycolor.sh"
        const overlay = root._styleAppPaletteOverlay()
        if (!overlay) {
            Quickshell.execDetached(root.themeExternalCommand(["/usr/bin/bash", applyColorPath]))
            return
        }
        // Merge and run share one shell invocation: the modules must never read
        // app-palette.json between the generator's write and the style overlay.
        // No `set -e` — a failed merge still has to fall through to the run.
        const script = `p=${_shq(Directories.generatedAppPalettePath)}
if [ -s "$p" ] && command -v python3 >/dev/null 2>&1; then
  python3 - "$p" ${_shq(JSON.stringify(overlay))} <<'PY' 2>/dev/null || true
import json, os, sys
p, ov_raw = sys.argv[1], sys.argv[2]
def deep_merge(a, b):
    for k, v in b.items():
        if isinstance(v, dict) and isinstance(a.get(k), dict):
            deep_merge(a[k], v)
        else:
            a[k] = v
    return a
with open(p, "r", encoding="utf-8") as f:
    base = json.load(f)
merged = deep_merge(base, json.loads(ov_raw))
tmp = p + ".merged"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(merged, f, ensure_ascii=False, indent=2)
os.replace(tmp, p)
PY
fi
exec /usr/bin/bash ${_shq(applyColorPath)}
`
        Quickshell.execDetached(root.themeExternalCommand(["/usr/bin/bash", "-c", script]))
    }

    // Debounce file-change notifications: theme pipeline writes the JSON
    // multiple times during boot (regenerateAutoTheme + applyCurrentTheme +
    // external scripts). Each onFileChanged calling reload() races the
    // previous reload op and drops it ("got operation finished from dropped
    // operation" warning). The timer batches rapid changes into one reload.
    Timer {
        id: reloadDebounce
        interval: 50
        repeat: false
        onTriggered: {
            themeFileView.reload()
            delayedFileRead.start()
            // Keep legacy fallback unless this exact palette was already
            // loaded and handed to the generation-ready fast path.
            if (!root._generationReadyPendingPalette
                    && themeFileView.text() !== root._lastFastPaletteContent)
                root.requestExternalApply(false, "file-fallback")
        }
    }

    FileView {
        id: themeFileView
        path: Qt.resolvedUrl(root.filePath)
        watchChanges: true
        printErrors: false
        onFileChanged: {
            root._log("[MaterialThemeLoader] onFileChanged fired")
            if (root.themeProfileEnabled)
                root.themeProfileFileEventMs = Date.now()
            reloadDebounce.restart()
        }
        // Act on each completed load, not only a change to the loaded flag.
        // This also guarantees the readiness token's palette reload can arm
        // the 45ms external apply path on an already loaded colors.json.
        onLoaded: {
            root._log("[MaterialThemeLoader] onLoaded fired, loaded:", themeFileView.loaded)
            const fileContent = themeFileView.text()
            root._log("[MaterialThemeLoader] file content length:", fileContent ? fileContent.length : 0)
            const applied = root.applyColors(fileContent)
            if (root._generationReadyPendingPalette && applied) {
                root._generationReadyPendingPalette = false
                root._lastFastPaletteContent = fileContent
                root._lastFallbackPaletteContent = fileContent
                root.themeProfileStage("qml_generation_ready_palette_loaded", 0)
                root.requestExternalApply(true)
            } else if (fileContent && fileContent !== root._lastFastPaletteContent
                    && fileContent !== root._lastFallbackPaletteContent
                    && !root._generationReadyPendingPalette) {
                // Recovery for generators without a ready marker or a missed
                // file watcher notification. A bounded reloadPollTimer must
                // never restart the external debounce on every poll.
                root._lastFallbackPaletteContent = fileContent
                root.requestExternalApply(false, "loaded-fallback")
            }
            if (root.themeProfileEnabled && root.themeProfileFileEventMs > 0) {
                root.themeProfileStage("qml_watch_to_loaded",
                    Date.now() - root.themeProfileFileEventMs)
                root.themeProfileFileEventMs = 0
            }
            root.ready = true
        }
        onLoadFailed: root.resetFilePathNextTime();
    }
}
