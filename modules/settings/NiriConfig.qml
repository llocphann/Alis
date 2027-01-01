pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ContentPage {
    id: root
    settingsPageIndex: 12
    settingsPageName: Translation.tr("Display & Input")
    property string activeSection: "displays"
    property bool pageReady: false
    readonly property string _legacyAppPresetHint: Translation.tr("Choose an app preset or custom command.")

    function activateSettingsSearchSection(section: string): bool {
        const label = String(section ?? "").toLowerCase()
        if (label.includes("touchpad") || label.includes("mouse") || label.includes("trackpoint")
                || label.includes("keyboard") || label.includes("repeat") || label.includes("numlock")
                || label.includes("input") || label.includes("cursor") || label.includes("gesture")
                || label.includes("hot corner") || label.includes("corner") || label.includes("warp")) {
            root.activeSection = "input"
        } else if (label.includes("window") || label.includes("tiling") || label.includes("layout")
                || label.includes("animation") || label.includes("rule") || label.includes("border")
                || label.includes("column") || label.includes("shadow") || label.includes("strut")
                || label.includes("titlebar") || label.includes("workspace") || label.includes("layer")
                || label.includes("environment") || label.includes("env") || label.includes("screenshot")
                || label.includes("csd") || label.includes("hotkey") || label.includes("clipboard")
                || label.includes("recent") || label.includes("tab") || label.includes("preset")
                || label.includes("compositor")) {
            root.activeSection = "windows"
        } else {
            root.activeSection = "displays"
        }
        return true
    }

    readonly property var shellVisibilitySurfaces: [
        { key: "bar", label: Translation.tr("Bar"), path: "bar.screenList" },
        { key: "sidebar", label: Translation.tr("Sidebars"), path: "sidebar.screenList" },
        { key: "notifications", label: Translation.tr("Notifications"), path: "notifications.screenList" },
        { key: "osd", label: Translation.tr("OSD popups"), path: "osd.screenList" },
        { key: "widgets", label: Translation.tr("Desktop widgets"), path: "background.widgets.screenList" }
    ]

    readonly property var knownScreens: {
        const seen = {}
        const result = []
        const outs = root.outputList ?? []
        for (let i = 0; i < outs.length; i++) {
            const name = String(outs[i]?.name ?? "").trim()
            if (name.length > 0 && !seen[name]) {
                seen[name] = true
                result.push(name)
            }
        }
        if (result.length === 0) {
            const screens = Quickshell.screens ?? []
            for (let i = 0; i < screens.length; i++) {
                const name = String(screens[i]?.name ?? "").trim()
                if (name.length > 0 && !seen[name]) {
                    seen[name] = true
                    result.push(name)
                }
            }
        }
        return result
    }

    readonly property string configuredPrimaryMonitor: String(Config.options?.display?.primaryMonitor ?? "")

    readonly property var primaryMonitorOptions: {
        const opts = [{ displayName: Translation.tr("Automatic (first active)"), value: "" }]
        const seen = {}
        for (let i = 0; i < root.knownScreens.length; i++) {
            const name = root.knownScreens[i]
            seen[name] = true
            opts.push({ displayName: name, value: name })
        }
        const saved = root.configuredPrimaryMonitor.trim()
        if (saved.length > 0 && !seen[saved])
            opts.push({ displayName: `${saved} (${Translation.tr("disconnected")})`, value: saved })
        return opts
    }

    function effectivePrimaryMonitor(): string {
        const configured = root.configuredPrimaryMonitor
        if (configured.length > 0 && root.knownScreens.indexOf(configured) >= 0)
            return configured
        return root.knownScreens.length > 0 ? root.knownScreens[0] : ""
    }

    function configuredSurfaceScreens(path: string): var {
        const val = root.getConfigValue(path, [])
        const list = Array.isArray(val)
            ? val
            : (val && typeof val === "object" && typeof val.length === "number" && val.objectName === undefined
                ? Array.from(val) : [])
        return list.map(v => String(v))
    }

    function surfaceAllScreensEnabled(path: string): bool {
        return root.configuredSurfaceScreens(path).length === 0
    }

    function surfaceScreenEnabled(path: string, screenName: string): bool {
        const list = root.configuredSurfaceScreens(path)
        return list.length === 0 || list.indexOf(screenName) >= 0
    }

    function setSurfaceAllScreens(path: string): void {
        Config.setNestedValue(path, [])
    }

    function toggleSurfaceScreen(path: string, screenName: string): void {
        const screens = root.knownScreens
        const current = root.configuredSurfaceScreens(path)
        let next = current.length === 0 ? screens.slice() : current.slice()
        const idx = next.indexOf(screenName)
        if (idx >= 0) {
            if (next.length > 1)
                next.splice(idx, 1)
        } else {
            next.push(screenName)
        }
        if (screens.length > 0 && screens.every(name => next.indexOf(name) >= 0))
            next = []
        Config.setNestedValue(path, next)
    }

    function setAllShellSurfacesToPrimary(): void {
        const primary = root.effectivePrimaryMonitor()
        if (!primary.length) return
        for (let i = 0; i < root.shellVisibilitySurfaces.length; i++) {
            Config.setNestedValue(root.shellVisibilitySurfaces[i].path, [primary])
        }
    }

    function setAllShellSurfacesToAll(): void {
        for (let i = 0; i < root.shellVisibilitySurfaces.length; i++) {
            Config.setNestedValue(root.shellVisibilitySurfaces[i].path, [])
        }
    }

    property var outputList: buildFallbackScreenOutputs()
    readonly property var effectiveOutputList: (Array.isArray(outputList) && outputList.length > 0)
        ? outputList
        : buildFallbackScreenOutputs()
    property int selectedOutputIndex: 0
    readonly property int effectiveSelectedOutputIndex: effectiveOutputList.length > 0
        ? Math.min(Math.max(0, selectedOutputIndex), effectiveOutputList.length - 1)
        : 0

    readonly property var currentOutput: effectiveOutputList.length > effectiveSelectedOutputIndex
        ? effectiveOutputList[effectiveSelectedOutputIndex]
        : null
    readonly property string currentOutputName: currentOutput?.name ?? ""
    readonly property bool currentOutputEnabled: {
        if (!currentOutputName.length) return true
        const live = NiriService.outputs?.[currentOutputName]
        if (live !== undefined) return !!live?.logical
        return currentOutput?.enabled !== false
    }
    readonly property string currentOutputConnectorLabel: {
        const kind = DisplayMode.connectorKind(currentOutputName)
        if (kind === "internal") return Translation.tr("Built-in")
        if (kind === "hdmi") return "HDMI"
        if (kind === "dp") return "DisplayPort"
        return Translation.tr("External")
    }
    readonly property string currentPreferredMode: String(currentOutput?.preferred_mode ?? "")
    readonly property bool canDisableCurrentOutput: {
        if (!currentOutputName.length) return false
        // Always allow turning a disabled output back on.
        if (Boolean(currentOutputExtra?.off ?? false)) return true
        const otherActive = DisplayMode.activeOutputs.filter(name => name !== currentOutputName)
        return otherActive.length > 0
    }
    readonly property string currentResolution: currentOutput?.current_resolution ?? ""
    readonly property real currentRate: currentOutput?.current_rate ?? 0
    readonly property string currentRateString: currentOutput?.current_rate_string ?? (currentRate > 0 ? currentRate.toFixed(3) : "")
    readonly property real currentScale: currentOutput?.scale ?? 1.0
    readonly property string currentTransform: currentOutput?.transform ?? "Normal"
    readonly property bool vrrSupported: currentOutput?.vrr_supported ?? false
    readonly property bool vrrEnabled: currentOutput?.vrr_enabled ?? false
    readonly property string vrrMode: currentOutput?.vrr_mode ?? (vrrEnabled ? "on" : "off")

    readonly property var vrrOptions: [
        {
            value: "off",
            displayName: Translation.tr("Off")
        },
        {
            value: "on-demand",
            displayName: Translation.tr("On demand (recommended)")
        },
        {
            value: "on",
            displayName: Translation.tr("Always on")
        }
    ]
    readonly property var effectiveVrrOptions: root.vrrMode === "fullscreen-only"
        ? root.vrrOptions.concat([{ value: "fullscreen-only", displayName: Translation.tr("Fullscreen only") }])
        : root.vrrOptions
    readonly property string niriConfigPath: validationData?.config_path ?? ""
    readonly property string niriConfigDir: customConfigData?.config_dir ?? ""
    readonly property bool hasAnyProcessError: processErrors.outputs.length > 0 || processErrors.input.length > 0 || processErrors.layout.length > 0 || processErrors.animations.length > 0 || processErrors.windowRules.length > 0 || processErrors.cursorThemes.length > 0 || processErrors.validation.length > 0 || processErrors.customizations.length > 0 || processErrors.studio.length > 0

    readonly property var resolutionOptions: {
        const out = currentOutput
        if (!out?.resolutions) return []
        return out.resolutions.map(r => ({
            displayName: `${r.width}x${r.height}` + (r.preferred ? " ★" : ""),
            value: `${r.width}x${r.height}`,
            width: r.width,
            height: r.height,
            rates: r.rates
        }))
    }

    readonly property var refreshOptions: {
        const res = currentResolution
        if (!res || !currentOutput?.resolutions) return []
        const match = currentOutput.resolutions.find(r => `${r.width}x${r.height}` === res)
        if (!match?.rates) return []
        return match.rates.map(r => ({
            displayName: `${r.rate_string ?? Number(r.rate).toFixed(3)} Hz` + (r.preferred ? " ★" : ""),
            value: r.rate,
            rateString: r.rate_string ?? Number(r.rate).toFixed(3)
        })).sort((a, b) => b.value - a.value)
    }

    readonly property var _baseScaleOptions: [
        { displayName: "0.5x", value: 0.5 },
        { displayName: "0.75x", value: 0.75 },
        { displayName: "1x", value: 1.0 },
        { displayName: "1.25x", value: 1.25 },
        { displayName: "1.5x", value: 1.5 },
        { displayName: "1.75x", value: 1.75 },
        { displayName: "2x", value: 2.0 },
        { displayName: "2.5x", value: 2.5 },
        { displayName: "3x", value: 3.0 }
    ]
    readonly property var scaleOptions: {
        const opts = root._baseScaleOptions.slice()
        const cur = Number(root.currentScale)
        if (isFinite(cur) && cur > 0 && !opts.some(o => Math.abs(o.value - cur) < 0.005)) {
            opts.push({ displayName: `${Number(cur.toFixed(2))}x`, value: cur })
            opts.sort((a, b) => a.value - b.value)
        }
        return opts
    }
    readonly property var effectiveCursorThemes: {
        const list = Array.isArray(root.cursorThemes) ? root.cursorThemes.slice() : []
        const activeTheme = String(root.cursorData?.theme ?? "").trim()
        if (activeTheme.length > 0 && list.indexOf(activeTheme) < 0)
            list.unshift(activeTheme)
        return list.length > 0 ? list : [Translation.tr("System default")]
    }

    function recommendedScaleForOutput(outputObj): real {
        if (!outputObj)
            return 0
        const phys = outputObj.physical_size
        if (!Array.isArray(phys) || phys.length < 2)
            return 0
        const mmW = Number(phys[0] ?? 0)
        const mmH = Number(phys[1] ?? 0)
        if (!Number.isFinite(mmW) || !Number.isFinite(mmH) || mmW <= 0 || mmH <= 0)
            return 0
        const resParts = String(outputObj.current_resolution ?? "").match(/^\s*(\d+)\s*[xX×]\s*(\d+)/)
        const pixW = resParts ? Number(resParts[1]) : 0
        const pixH = resParts ? Number(resParts[2]) : 0
        if (!Number.isFinite(pixW) || !Number.isFinite(pixH) || pixW <= 0 || pixH <= 0)
            return 0
        const diagIn = Math.hypot(mmW, mmH) / 25.4
        if (!(diagIn > 0))
            return 0
        const ppi = Math.hypot(pixW, pixH) / diagIn
        const maxPix = Math.max(pixW, pixH)
        const minPix = Math.min(pixW, pixH)
        const isHiDpiPanel = (maxPix >= 3200 || minPix >= 2000 || ppi >= 175) && ppi >= 125
        if (!isHiDpiPanel)
            return 0
        const raw = ppi / 108.0
        const presets = [1.25, 1.5, 1.75, 2.0, 2.5, 3.0]
        let best = presets[0]
        let bestDiff = Math.abs(raw - best)
        for (let i = 1; i < presets.length; ++i) {
            const d = Math.abs(raw - presets[i])
            if (d < bestDiff) {
                best = presets[i]
                bestDiff = d
            }
        }
        return best
    }
    readonly property real recommendedScaleForCurrentOutput: root.recommendedScaleForOutput(root.currentOutput)

    readonly property var transformOptions: [
        { displayName: Translation.tr("Normal (0°)"), icon: "screen_rotation_alt", value: "normal" },
        { displayName: "90°", icon: "screen_rotation_alt", value: "90" },
        { displayName: "180°", icon: "screen_rotation_alt", value: "180" },
        { displayName: "270°", icon: "screen_rotation_alt", value: "270" },
        { displayName: Translation.tr("Flipped"), icon: "flip", value: "flipped" },
        { displayName: Translation.tr("Flipped 90°"), icon: "flip", value: "flipped-90" },
        { displayName: Translation.tr("Flipped 180°"), icon: "flip", value: "flipped-180" },
        { displayName: Translation.tr("Flipped 270°"), icon: "flip", value: "flipped-270" }
    ]

    property var inputData: ({})
    readonly property var keyboardData: inputData?.keyboard ?? {}
    readonly property var generalInputData: inputData?.general ?? {}
    readonly property var touchpadData: inputData?.touchpad ?? {}
    readonly property var mouseData: inputData?.mouse ?? {}
    readonly property var trackpointData: inputData?.trackpoint ?? {}
    readonly property var cursorData: inputData?.cursor ?? {}

    property var layoutData: ({})
    property var animationsData: ({})
    property var windowRulesData: ({})
    property var studioData: ({})
    readonly property var studioGeneral: studioData?.general ?? ({})
    readonly property var studioLayoutExtra: studioData?.layout_extra ?? ({})
    readonly property var studioGlobalDefaults: studioData?.global_window_defaults ?? ({})
    readonly property var studioWorkspaces: studioData?.workspaces ?? []
    readonly property var studioAppWindowRules: studioData?.app_window_rules ?? []
    readonly property var studioLayerRules: studioData?.layer_rules ?? []
    readonly property var studioEnvVars: studioData?.env_vars ?? []
    readonly property var studioOutputsExtra: studioData?.outputs_extra ?? ({})
    readonly property var currentOutputExtra: (currentOutputName.length > 0 && studioOutputsExtra[currentOutputName])
        ? studioOutputsExtra[currentOutputName]
        : ({ off: false, focus_at_startup: false })
    property var runningWindows: []
    property var studioActionQueue: []
    property var pendingStudioRefresh: []
    readonly property bool studioBusy: studioActionProcess.running
    property string draftScreenshotPath: ""
    property var cursorThemes: []
    property var validationData: ({ valid: true, output: "", config_path: "" })
    property var customConfigData: ({ customized: false, config_dir: "", summary: {}, files: [] })
    readonly property var customConfigSummary: customConfigData?.summary ?? ({ managed_override: 0, extra_file: 0, expected_generated: 0, user_extra: 0, actionable: 0, total: 0 })
    readonly property int customConfigManagedOverrideCount: Number(customConfigSummary?.managed_override ?? 0)
    readonly property int customConfigExtraFileCount: Number(customConfigSummary?.extra_file ?? 0)
    readonly property int customConfigExpectedGeneratedCount: Number(customConfigSummary?.expected_generated ?? 0)
    readonly property int customConfigUserExtraCount: Number(customConfigSummary?.user_extra ?? 0)
    readonly property int customConfigActionableCount: Number(customConfigSummary?.actionable ?? (customConfigManagedOverrideCount + customConfigExtraFileCount))
    readonly property int customConfigDiffCount: Number(customConfigSummary?.total ?? (customConfigData?.files?.length ?? 0))
    readonly property bool hasCustomConfigDiffs: customConfigActionableCount > 0
    readonly property bool showCustomConfigStatusSection: customConfigActionableCount > 0 || customConfigUserExtraCount > 0
    readonly property var actionableCustomConfigFiles: (customConfigData?.files ?? []).filter(file => {
        const kind = String(file?.kind ?? "")
        return kind === "managed-override" || kind === "extra-file"
    })
    readonly property var informationalCustomConfigFiles: (customConfigData?.files ?? []).filter(file => {
        const kind = String(file?.kind ?? "")
        return kind === "expected-generated" || kind === "user-extra"
    })
    property var processErrors: ({
        outputs: "",
        input: "",
        layout: "",
        animations: "",
        windowRules: "",
        cursorThemes: "",
        validation: "",
        customizations: "",
        studio: ""
    })
    property string lastActionError: ""
    property string lastActionInfo: ""

    property bool inputReady: false
    property bool layoutReady: false
    property bool outputReady: false
    property bool animationsReady: false
    property bool windowRulesReady: false
    property bool validationReady: false
    property bool customizationsReady: false
    property bool studioReady: false
    property bool cursorThemesReady: false

    // Display safety / serialization state
    property string previousMode: ""
    property real previousScale: -1
    property string previousTransform: ""
    property bool confirmationPending: false
    property int confirmCountdown: 15
    property string pendingOutputName: ""
    property string pendingChangeType: ""
    property string pendingChangeValue: ""
    property string pendingPreviewKind: ""
    property string pendingSetSection: ""
    property int configSyncRevision: 0
    property string pendingActionLabel: ""
    property string applyOutputPurpose: ""
    property string applyOutputTargetName: ""
    property string applyOutputKey: ""
    property string applyOutputValue: ""
    property string applyRollbackKey: ""
    property string applyRollbackValue: ""
    property string persistOutputPurpose: ""
    property string persistOutputTargetName: ""
    property string persistOutputKey: ""
    property string persistOutputValue: ""
    property string persistRollbackKey: ""
    property string persistRollbackValue: ""
    property var setRequestQueue: []
    property var persistOutputQueue: []
    readonly property bool _niriWriteBusy: setProcess.running || studioActionProcess.running || persistOutputProcess.running
    readonly property bool displayControlsLocked: !CompositorService.isNiri || !root.outputReady || confirmationPending || applyOutputProcess.running || persistOutputProcess.running || persistOutputQueue.length > 0

    function buildFallbackScreenOutputs(): var {
        const screens = Quickshell.screens ?? []
        const fallback = []
        for (let i = 0; i < screens.length; i++) {
            const s = screens[i]
            if (!s) continue
            const w = Math.max(1, Number(s.width ?? 1920))
            const h = Math.max(1, Number(s.height ?? 1080))
            const dpr = Number(s.devicePixelRatio ?? 1.0)
            fallback.push({
                name: String(s.name || `WAYLAND-${i + 1}`),
                make: "Wayland",
                model: String(s.model || "Display"),
                serial: "",
                physical_size: [0, 0],
                current_resolution: `${w}x${h}`,
                current_rate: 60.0,
                current_rate_string: "60.000",
                scale: dpr > 0 ? dpr : 1.0,
                transform: "Normal",
                vrr_supported: false,
                vrr_enabled: false,
                vrr_mode: "off",
                position: { x: Number(s.x ?? 0), y: Number(s.y ?? 0) },
                resolutions: [
                    {
                        width: w,
                        height: h,
                        preferred: true,
                        rates: [{ rate: 60.0, rate_string: "60.000", preferred: true }]
                    }
                ]
            })
        }
        if (fallback.length === 0) {
            fallback.push({
                name: "WAYLAND-1",
                make: "Wayland",
                model: "Display",
                serial: "",
                physical_size: [0, 0],
                current_resolution: "1920x1080",
                current_rate: 60.0,
                current_rate_string: "60.000",
                scale: 1.0,
                transform: "Normal",
                vrr_supported: false,
                vrr_enabled: false,
                vrr_mode: "off",
                position: { x: 0, y: 0 },
                resolutions: [
                    {
                        width: 1920,
                        height: 1080,
                        preferred: true,
                        rates: [{ rate: 60.0, rate_string: "60.000", preferred: true }]
                    }
                ]
            })
        }
        return fallback
    }

    readonly property string scriptPath: Quickshell.shellPath("scripts/niri-config.py")
    readonly property string nativeDispatchPath: Quickshell.shellPath("scripts/native-dispatch")
    readonly property var keyboardLayoutOptions: [
        { displayName: "US English", value: "us" },
        { displayName: "Vietnamese", value: "vn" },
        { displayName: "US + Vietnamese", value: "us,vn" },
        { displayName: "Spanish", value: "es" },
        { displayName: "German", value: "de" },
        { displayName: "French", value: "fr" },
        { displayName: "Portuguese (BR)", value: "br" },
        { displayName: "Italian", value: "it" },
        { displayName: "UK English", value: "gb" },
        { displayName: "Russian", value: "ru" },
        { displayName: "Japanese", value: "jp" },
        { displayName: "Korean", value: "kr" },
        { displayName: "Latin American", value: "latam" },
        { displayName: Translation.tr("Custom..."), value: "__custom__" }
    ]
    property bool customKeyboardLayoutRequested: false
    property string customKeyboardLayoutDraft: ""
    property string customKeyboardLayoutError: ""
    function isValidXkbLayoutSpec(raw: string): bool {
        const s = String(raw ?? "").trim()
        if (s.length === 0 || s === "__custom__")
            return false
        return /^[A-Za-z0-9_-]+(?:\([A-Za-z0-9_-]+\))?(?:,[A-Za-z0-9_-]+(?:\([A-Za-z0-9_-]+\))?)*$/.test(s)
    }
    readonly property bool keyboardLayoutIsCustom: {
        const cur = String(root.keyboardData?.layout ?? "us").trim()
        if (root.customKeyboardLayoutRequested)
            return true
        return cur.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, cur) < 0
    }

    // Folders resolve the inode/directory handler explicitly because common
    // terminal emulators claim that type (kitty-open ships as the first cached
    // handler on many distros), which makes bare xdg-open launch a terminal.
    // When the resolved handler looks like a terminal, fall back to the first
    // installed real file manager so the button keeps its promised semantics.
    function openConfigFolderExternally(): void {
        if (!root.niriConfigDir || root.niriConfigDir.length === 0)
            return;
        if (!defaultFileManagerQuery.running)
            defaultFileManagerQuery.running = true;
    }

    function openConfigFileExternally(): void {
        if (!root.niriConfigPath || root.niriConfigPath.length === 0)
            return;
        if (!defaultEditorQuery.running)
            defaultEditorQuery.running = true;
    }

    Process {
        id: defaultFileManagerQuery
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        command: ["bash", "-c", `
            id=$(xdg-mime query default inode/directory)
            case "$id" in
                ""|kitty-open*|*terminal*|foot*|alacritty*|konsole*|xterm*|wezterm*)
                    for c in org.alis.Files org.gnome.Nautilus org.kde.dolphin thunar nemo pcmanfm-qt; do
                        { [ -f "\${XDG_DATA_HOME:-$HOME/.local/share}/applications/$c.desktop" ] || [ -f "/usr/share/applications/$c.desktop" ]; } && { echo "$c"; exit 0; }
                    done ;;
                *) echo "\${id%.desktop}" ;;
            esac`]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            defaultFileManagerFlushTimer.stop()
            const desktopId = (defaultFileManagerCollector.text || "").trim();
            if (_exitCode === 0 && desktopId.length > 0)
                ShellExec.execDetachedArgs(["gtk-launch", desktopId, root.niriConfigDir], Translation.tr("Open config folder"));
            else
                ShellExec.execDetachedArgs(["xdg-open", root.niriConfigDir], Translation.tr("Open config folder"));
        }
        onRunningChanged: {
            if (running) {
                _exited = false;
                _exitCode = -1;
                _stdoutDone = false;
                _finalized = false;
                defaultFileManagerFlushTimer.stop();
            }
        }
        stdout: StdioCollector {
            id: defaultFileManagerCollector
            onStreamFinished: {
                defaultFileManagerQuery._stdoutDone = true;
                if (defaultFileManagerQuery._exited)
                    defaultFileManagerQuery._finalize();
            }
        }
        onExited: (exitCode) => {
            defaultFileManagerQuery._exited = true;
            defaultFileManagerQuery._exitCode = exitCode;
            if (defaultFileManagerQuery._stdoutDone)
                defaultFileManagerQuery._finalize();
            else
                defaultFileManagerFlushTimer.restart();
        }
    }

    Timer {
        id: defaultFileManagerFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (defaultFileManagerQuery._exited && !defaultFileManagerQuery._finalized)
                defaultFileManagerQuery._finalize();
        }
    }

    Process {
        id: defaultEditorQuery
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        command: ["xdg-mime", "query", "default", "text/plain"]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            defaultEditorFlushTimer.stop()
            const desktopId = (defaultEditorCollector.text || "").trim().replace(/\.desktop$/, "");
            if (_exitCode === 0 && desktopId.length > 0)
                ShellExec.execDetachedArgs(["gtk-launch", desktopId, root.niriConfigPath], Translation.tr("Open config file"));
            else
                ShellExec.execDetachedArgs(["xdg-open", root.niriConfigPath], Translation.tr("Open config file"));
        }
        onRunningChanged: {
            if (running) {
                _exited = false;
                _exitCode = -1;
                _stdoutDone = false;
                _finalized = false;
                defaultEditorFlushTimer.stop();
            }
        }
        stdout: StdioCollector {
            id: defaultEditorCollector
            onStreamFinished: {
                defaultEditorQuery._stdoutDone = true;
                if (defaultEditorQuery._exited)
                    defaultEditorQuery._finalize();
            }
        }
        onExited: (exitCode) => {
            defaultEditorQuery._exited = true;
            defaultEditorQuery._exitCode = exitCode;
            if (defaultEditorQuery._stdoutDone)
                defaultEditorQuery._finalize();
            else
                defaultEditorFlushTimer.restart();
        }
    }

    Timer {
        id: defaultEditorFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (defaultEditorQuery._exited && !defaultEditorQuery._finalized)
                defaultEditorQuery._finalize();
        }
    }

    // Humanized animation type names
    readonly property var animationLabels: ({
        "workspace-switch": Translation.tr("Workspace switch"),
        "window-open": Translation.tr("Window open"),
        "window-close": Translation.tr("Window close"),
        "horizontal-view-movement": Translation.tr("Horizontal scroll"),
        "window-movement": Translation.tr("Window movement"),
        "window-resize": Translation.tr("Window resize"),
        "config-notification-open-close": Translation.tr("Config notification"),
        "exit-confirmation-open-close": Translation.tr("Exit confirmation"),
        "screenshot-ui-open": Translation.tr("Screenshot UI"),
        "overview-open-close": Translation.tr("Overview"),
        "recent-windows-close": Translation.tr("Recent windows")
    })
    readonly property var modKeyOptions: ["Super", "Alt", "Ctrl", "Shift", "Mod3", "Mod5"]
    readonly property var trackLayoutOptions: [
        { displayName: Translation.tr("Global"), value: "global" },
        { displayName: Translation.tr("Per window"), value: "window" }
    ]
    readonly property var tapButtonMapOptions: [
        { displayName: Translation.tr("Left / Right / Middle"), value: "left-right-middle" },
        { displayName: Translation.tr("Left / Middle / Right"), value: "left-middle-right" }
    ]
    readonly property var clickMethodOptions: [
        { displayName: Translation.tr("Button areas"), value: "button-areas" },
        { displayName: Translation.tr("Clickfinger"), value: "clickfinger" }
    ]
    readonly property var touchpadScrollMethodOptions: [
        { displayName: Translation.tr("Two-finger"), value: "two-finger" },
        { displayName: Translation.tr("Edge"), value: "edge" },
        { displayName: Translation.tr("On button down"), value: "on-button-down" },
        { displayName: Translation.tr("Disable scrolling"), value: "no-scroll" }
    ]
    readonly property var pointerScrollMethodOptions: [
        { displayName: Translation.tr("On button down"), value: "on-button-down" },
        { displayName: Translation.tr("Disable scrolling"), value: "no-scroll" },
        { displayName: Translation.tr("Two-finger"), value: "two-finger" },
        { displayName: Translation.tr("Edge"), value: "edge" }
    ]
    readonly property var defaultColumnDisplayOptions: [
        { displayName: Translation.tr("Normal"), value: "normal" },
        { displayName: Translation.tr("Tabbed"), value: "tabbed" }
    ]
    readonly property var warpMouseModeOptions: [
        { displayName: Translation.tr("Separate axes"), value: "separate" },
        { displayName: Translation.tr("Center window"), value: "center-xy" },
        { displayName: Translation.tr("Always center"), value: "center-xy-always" }
    ]
    readonly property var studioTriStateOptions: [
        { displayName: Translation.tr("Default"), value: "unset" },
        { displayName: Translation.tr("Yes"), value: "true" },
        { displayName: Translation.tr("No"), value: "false" }
    ]
    readonly property var defaultColumnWidthModeOptions: [
        { displayName: Translation.tr("Auto (window decides)"), value: "auto" },
        { displayName: Translation.tr("Proportion (%)"), value: "proportion" },
        { displayName: Translation.tr("Fixed width (px)"), value: "fixed" }
    ]
    readonly property var tabPositionOptions: [
        { displayName: Translation.tr("Left"), value: "left" },
        { displayName: Translation.tr("Right"), value: "right" },
        { displayName: Translation.tr("Top"), value: "top" },
        { displayName: Translation.tr("Bottom"), value: "bottom" }
    ]
    readonly property var hotCornerModeOptions: [
        { displayName: Translation.tr("Off"), icon: "block", value: "off" },
        { displayName: Translation.tr("Default"), icon: "trip_origin", value: "all" },
        { displayName: Translation.tr("Custom"), icon: "tune", value: "custom" }
    ]
    readonly property var windowTransitionOptions: {
        const opts = [
            { displayName: Translation.tr("Standard"), icon: "crop_square", value: "standard" },
            { displayName: Translation.tr("Fade"), icon: "gradient", value: "fade" },
            { displayName: Translation.tr("Abyss Liquid"), icon: "water_drop", value: "abyss-liquid" }
        ]
        if (String(root.animationsData?.window_transition ?? "standard") === "custom") {
            opts.push({ displayName: Translation.tr("Custom"), icon: "code", value: "custom" })
        }
        return opts
    }
    readonly property var hotCornerItems: [
        { value: "top-left", label: Translation.tr("Top-left") },
        { value: "top-right", label: Translation.tr("Top-right") },
        { value: "bottom-left", label: Translation.tr("Bottom-left") },
        { value: "bottom-right", label: Translation.tr("Bottom-right") }
    ]

    function loadOutputs() { outputsProcess.running = true }
    function loadInput() { inputProcess.running = true }
    function loadLayout() { layoutProcess.running = true }
    function loadAnimations() { animationsProcess.running = true }
    function loadWindowRules() { windowRulesProcess.running = true }
    function loadCursorThemes() { cursorThemesProcess.running = true }
    function loadValidation() { validationProcess.running = true }
    function loadCustomizations() { customizationsProcess.running = true }
    function loadStudio() { studioProcess.running = true }
    function loadRunningWindows() { runningWindowsProcess.running = true }

    function setProcessError(key, message) {
        processErrors = Object.assign({}, processErrors, { [key]: message })
    }

    function resetBanner(message) {
        if (message === undefined)
            message = ""
        lastActionError = ""
        lastActionInfo = message
    }

    function handleJsonResult(rawText, processKey, onSuccess) {
        try {
            const parsed = JSON.parse(rawText)
            if (parsed && typeof parsed === "object" && parsed.error) {
                const errorText = String(parsed.error)
                setProcessError(processKey, errorText)
                if (processKey === "validation") {
                    validationData = { valid: false, output: errorText, config_path: "" }
                    validationReady = true
                }
                return
            }
            setProcessError(processKey, "")
            onSuccess(parsed)
        } catch (e) {
            const parseError = Translation.tr("Failed to parse %1 response.").arg(processKey)
            console.warn(`[NiriConfig] ${processKey} parse failure:`, e)
            setProcessError(processKey, parseError)
        }
    }

    function saveAndRefresh(message) {
        resetBanner(message)
        loadValidation()
        loadCustomizations()
    }

    function refreshAll() {
        loadOutputs()
        loadInput()
        loadLayout()
        loadAnimations()
        loadWindowRules()
        loadCursorThemes()
        loadValidation()
        loadCustomizations()
        loadStudio()
    }

    function refreshActiveSection(force = false): void {
        if (force || !root.studioReady)
            loadStudio()
        switch (root.activeSection) {
        case "displays":
            if (force || !root.outputReady)
                loadOutputs()
            break
        case "windows":
        case "layout":
        case "animations":
        case "rules":
            if (force || !root.layoutReady)
                loadLayout()
            if (force || !root.animationsReady)
                loadAnimations()
            if (force || !root.windowRulesReady)
                loadWindowRules()
            break
        case "input":
            if (force || !root.inputReady)
                loadInput()
            if (force || !root.cursorThemesReady)
                loadCursorThemes()
            break
        }
    }

    function refreshInitial(): void {
        loadValidation()
        loadCustomizations()
        refreshActiveSection(true)
    }

    function getConfigValue(path, fallback) {
        const parts = String(path ?? "").split(".")
        let cursor = Config.options

        for (const part of parts) {
            if (!part.length)
                continue
            if (cursor === null || cursor === undefined || cursor[part] === undefined)
                return fallback
            cursor = cursor[part]
        }

        return cursor === undefined || cursor === null ? fallback : cursor
    }

    function clearPreviewState() {
        confirmationPending = false
        previousMode = ""
        previousScale = -1
        previousTransform = ""
        pendingOutputName = ""
        pendingChangeType = ""
        pendingChangeValue = ""
        pendingPreviewKind = ""
        pendingActionLabel = ""
        confirmCountdown = 15
    }

    function clearApplyOutputState() {
        applyOutputPurpose = ""
        applyOutputTargetName = ""
        applyOutputKey = ""
        applyOutputValue = ""
        applyRollbackKey = ""
        applyRollbackValue = ""
    }

    function clearPersistOutputState() {
        persistOutputPurpose = ""
        persistOutputTargetName = ""
        persistOutputKey = ""
        persistOutputValue = ""
        persistRollbackKey = ""
        persistRollbackValue = ""
    }

    function outputValueForKey(output, key) {
        if (!output)
            return ""
        if (key === "position")
            return `${output?.position?.x ?? 0},${output?.position?.y ?? 0}`
        if (key === "vrr")
            return output?.vrr_mode ?? ((output?.vrr_enabled ?? false) ? "on" : "off")
        if (key === "scale")
            return String(output?.scale ?? 1.0)
        if (key === "transform")
            return String(output?.transform ?? "Normal").toLowerCase()
        if (key === "mode") {
            const resolution = output?.current_resolution ?? ""
            const rate = output?.current_rate ?? 0
            const rateString = output?.current_rate_string ?? (rate > 0 ? Number(rate).toFixed(3) : "")
            return resolution.length > 0 && rateString.length > 0 ? `${resolution}@${rateString}` : ""
        }
        return ""
    }

    function previewRollbackRequest() {
        if (pendingPreviewKind === "mode" && previousMode.length > 0)
            return { key: "mode", value: previousMode }
        if (pendingPreviewKind === "scale" && previousScale >= 0)
            return { key: "scale", value: String(previousScale) }
        if (pendingPreviewKind === "transform" && previousTransform.length > 0)
            return { key: "transform", value: previousTransform }
        return null
    }

    function startOutputApply(outputName, key, value, purpose, rollbackKey, rollbackValue) {
        applyOutputPurpose = purpose
        applyOutputTargetName = outputName
        applyOutputKey = key
        applyOutputValue = String(value)
        applyRollbackKey = rollbackKey ?? ""
        applyRollbackValue = rollbackValue ?? ""
        applyOutputProcess.command = [root.nativeDispatchPath, "niri", "apply-output", outputName, `${key}=${String(value)}`]
        applyOutputProcess.running = true
    }

    function queueOutputPersistChanges(outputName, changes, purpose, key, value, rollbackKey, rollbackValue) {
        const nextQueue = persistOutputQueue.slice()
        nextQueue.push({
            outputName: outputName,
            changes: changes.slice(),
            purpose: purpose,
            key: key ?? "",
            value: String(value ?? ""),
            rollbackKey: rollbackKey ?? "",
            rollbackValue: rollbackValue ?? ""
        })
        persistOutputQueue = nextQueue
        drainNextNiriWrite()
    }

    function runNextPersistOutput() {
        if (root._niriWriteBusy || persistOutputQueue.length === 0)
            return
        const nextQueue = persistOutputQueue.slice()
        const req = nextQueue.shift()
        persistOutputQueue = nextQueue
        persistOutputPurpose = req.purpose
        persistOutputTargetName = req.outputName
        persistOutputKey = req.key
        persistOutputValue = req.value
        persistRollbackKey = req.rollbackKey
        persistRollbackValue = req.rollbackValue
        persistOutputProcess.command = [root.nativeDispatchPath, "niri", "persist-output", req.outputName].concat(req.changes)
        persistOutputProcess.running = true
    }

    function startOutputPersist(outputName, key, value, purpose, rollbackKey, rollbackValue) {
        queueOutputPersistChanges(outputName, [`${key}=${String(value)}`], purpose, key, value, rollbackKey, rollbackValue)
    }

    function applyOutput(key, value) {
        if (!currentOutputName.length)
            return
        startOutputApply(currentOutputName, key, value, "adhoc", "", "")
    }

    function persistOutput(key, value) {
        if (!currentOutputName.length)
            return
        startOutputPersist(currentOutputName, key, value, "adhoc", "", "")
    }

    function applyAndPersistOutput(key, value) {
        if (displayControlsLocked)
            return

        const output = currentOutput
        const outputName = currentOutputName
        if (!output || !outputName.length)
            return

        startOutputApply(outputName, key, value, "apply-and-persist", key, outputValueForKey(output, key))
    }

    // Display safety: apply transient change, start confirmation timer
    function safeApplyOutput(changeType, key, value) {
        if (displayControlsLocked)
            return

        const outputName = currentOutputName
        if (!outputName.length)
            return

        // Store current state for revert
        if (changeType === "mode") {
            previousMode = `${currentResolution}@${currentRateString || currentRate.toFixed(3)}`
            previousScale = -1
            previousTransform = ""
        } else if (changeType === "scale") {
            previousScale = currentScale
            previousMode = ""
            previousTransform = ""
        } else if (changeType === "transform") {
            previousTransform = currentTransform.toLowerCase()
            previousMode = ""
            previousScale = -1
        }

        pendingOutputName = outputName
        pendingChangeType = key
        pendingChangeValue = value
        pendingPreviewKind = changeType
        pendingActionLabel = Translation.tr("Previewing display change")
        confirmCountdown = 15

        startOutputApply(outputName, key, value, "preview", "", "")
    }

    function confirmDisplayChange() {
        if (!confirmationPending || applyOutputProcess.running || persistOutputProcess.running || !pendingOutputName.length)
            return

        const rollback = previewRollbackRequest()

        confirmationPending = false
        pendingActionLabel = Translation.tr("Saving display settings")
        startOutputPersist(pendingOutputName, pendingChangeType, pendingChangeValue, "preview-confirm", rollback ? rollback.key : "", rollback ? rollback.value : "")
    }

    function revertDisplayChange() {
        if (!pendingOutputName.length || applyOutputProcess.running || persistOutputProcess.running)
            return

        const outputName = pendingOutputName
        const rollback = previewRollbackRequest()

        confirmationPending = false

        if (!rollback) {
            clearPreviewState()
            lastActionInfo = Translation.tr("Display preview reverted.")
            return
        }

        pendingActionLabel = Translation.tr("Reverting display preview")
        startOutputApply(outputName, rollback.key, rollback.value, "preview-revert", "", "")
    }

    function drainNextNiriWrite(): void {
        if (root._niriWriteBusy)
            return
        if (persistOutputQueue.length > 0) {
            runNextPersistOutput()
            return
        }
        if (setRequestQueue.length > 0) {
            runNextSetRequest()
            return
        }
        if (studioActionQueue.length > 0) {
            runNextStudioAction()
            return
        }
    }

    function resetOutputToPreferred(): void {
        if (displayControlsLocked || root._niriWriteBusy || !currentOutputName.length || !currentOutputEnabled)
            return
        const out = currentOutput
        const preferred = String(out?.preferred_mode ?? "")
        const changes = []
        if (preferred.length > 0)
            changes.push(`mode=${preferred}`)
        changes.push("scale=1.0", "transform=normal")
        const outputName = currentOutputName
        applyOutputPurpose = "reset-preferred"
        applyOutputTargetName = outputName
        applyOutputKey = "mode"
        applyOutputValue = preferred
        applyRollbackKey = ""
        applyRollbackValue = ""
        applyOutputProcess.command = [root.nativeDispatchPath, "niri", "apply-output", outputName].concat(changes)
        applyOutputProcess.running = true
    }

    function runNextSetRequest() {
        if (root._niriWriteBusy || setRequestQueue.length === 0)
            return

        const nextQueue = setRequestQueue.slice()
        const request = nextQueue.shift()
        setRequestQueue = nextQueue
        pendingSetSection = request.section
        pendingActionLabel = `${request.section}.${request.key}`
        setProcess.command = [root.nativeDispatchPath, "niri", "set", request.section, request.key, request.value]
        setProcess.running = true
    }

    function setConfig(section, key, value) {
        const normalizedValue = String(value)
        const nextQueue = []

        for (const request of setRequestQueue) {
            if (request.section === section && request.key === key)
                continue
            nextQueue.push(request)
        }

        nextQueue.push({ section: section, key: key, value: normalizedValue })
        setRequestQueue = nextQueue
        runNextSetRequest()
    }

    function setBooleanConfig(section, key, enabled) {
        setConfig(section, key, enabled ? "on" : "off")
    }

    function setFocusFollowsMouse(enabled, percent) {
        if (percent === undefined)
            percent = -1
        if (!enabled) {
            setConfig("input", "focus-follows-mouse", "off")
            return
        }
        const finalPercent = percent >= 0 ? percent : (generalInputData?.focus_follows_mouse_max_scroll ?? 0)
        setConfig("input", "focus-follows-mouse", `max-scroll-amount=\"${finalPercent}%\"`)
    }

    function setWarpMouseMode(mode) {
        if (mode === "off") {
            setConfig("input", "warp-mouse-to-focus", "off")
            return
        }
        setConfig("input", "warp-mouse-to-focus", mode)
    }

    function animationIsEnabled(typeData) {
        return !(typeData?.off ?? false)
    }

    function _mergePendingStudioRefresh(targets): void {
        const merged = (root.pendingStudioRefresh ?? []).slice()
        for (const t of (targets ?? ["studio"])) {
            if (merged.indexOf(t) < 0)
                merged.push(t)
        }
        root.pendingStudioRefresh = merged
    }

    function runNextStudioAction(): void {
        if (root._niriWriteBusy || studioActionQueue.length === 0)
            return
        const nextQueue = studioActionQueue.slice()
        const req = nextQueue.shift()
        studioActionQueue = nextQueue
        root._mergePendingStudioRefresh(req.refreshTargets ?? ["studio"])
        pendingActionLabel = req.label ?? "studio"
        studioActionProcess._activeCmd = String(req.cmdArgs?.[0] ?? "")
        studioActionProcess.command = [root.nativeDispatchPath, "niri"].concat(req.cmdArgs)
        studioActionProcess.running = true
    }

    function queueStudioAction(cmdArgs, label, refreshTargets): void {
        const nextQueue = studioActionQueue.slice()
        nextQueue.push({
            cmdArgs: cmdArgs,
            label: label ?? "studio",
            refreshTargets: refreshTargets ?? ["studio"]
        })
        studioActionQueue = nextQueue
        runNextStudioAction()
    }

    function setStudio(key, value): void {
        const normalized = String(value)
        const nextQueue = []
        for (const req of studioActionQueue) {
            if (req.cmdArgs.length >= 2 && req.cmdArgs[0] === "set-studio" && req.cmdArgs[1] === key)
                continue
            nextQueue.push(req)
        }
        nextQueue.push({
            cmdArgs: ["set-studio", key, normalized],
            label: key,
            refreshTargets: ["studio", "layout", "window-rules", "input"]
        })
        studioActionQueue = nextQueue
        runNextStudioAction()
    }

    function saveWorkspace(payload): void {
        queueStudioAction(["save-workspace", JSON.stringify(payload)], "workspace", ["studio"])
    }

    function deleteWorkspace(fileRel, idx): void {
        queueStudioAction(["delete-workspace", String(fileRel), String(idx)], "workspace", ["studio"])
    }

    function moveWorkspace(fileRel, idx, delta): void {
        queueStudioAction(["move-workspace", String(fileRel), String(idx), String(delta)], "workspace", ["studio"])
    }

    function saveWindowRule(payload): void {
        queueStudioAction(["save-window-rule", JSON.stringify(payload)], "window-rule", ["studio", "window-rules"])
    }

    function toggleWindowRule(fileRel, idx): void {
        queueStudioAction(["toggle-window-rule", String(fileRel), String(idx)], "window-rule", ["studio", "window-rules"])
    }

    function deleteWindowRule(fileRel, idx): void {
        queueStudioAction(["delete-window-rule", String(fileRel), String(idx)], "window-rule", ["studio", "window-rules"])
    }

    function saveLayerRule(payload): void {
        queueStudioAction(["save-layer-rule", JSON.stringify(payload)], "layer-rule", ["studio"])
    }

    function toggleLayerRule(fileRel, idx): void {
        queueStudioAction(["toggle-layer-rule", String(fileRel), String(idx)], "layer-rule", ["studio"])
    }

    function deleteLayerRule(fileRel, idx): void {
        queueStudioAction(["delete-layer-rule", String(fileRel), String(idx)], "layer-rule", ["studio"])
    }

    function saveEnvVar(payload): void {
        queueStudioAction(["save-env", JSON.stringify(payload)], "environment", ["studio"])
    }

    function toggleEnvVar(fileRel, blockIdx, lineIdx): void {
        queueStudioAction(["toggle-env", String(fileRel), String(blockIdx), String(lineIdx)], "environment", ["studio"])
    }

    function deleteEnvVar(fileRel, blockIdx, lineIdx): void {
        queueStudioAction(["delete-env", String(fileRel), String(blockIdx), String(lineIdx)], "environment", ["studio"])
    }

    function toggleHotCorner(cornerName): void {
        const current = Array.isArray(root.studioGeneral?.hot_corners) ? root.studioGeneral.hot_corners.slice() : []
        const idx = current.indexOf(cornerName)
        if (idx >= 0)
            current.splice(idx, 1)
        else
            current.push(cornerName)
        root.setStudio("general.gestures.hot-corners", current.length > 0 ? current.join(",") : "off")
    }

    function addPresetColumnWidth(mode, val): void {
        const list = Array.isArray(root.studioLayoutExtra?.preset_column_widths)
            ? root.studioLayoutExtra.preset_column_widths.slice()
            : []
        list.push({ mode: mode, value: Number(val) })
        root.setStudio("layout_extra.preset-column-widths", JSON.stringify(list))
    }

    function removePresetColumnWidth(index): void {
        const list = Array.isArray(root.studioLayoutExtra?.preset_column_widths)
            ? root.studioLayoutExtra.preset_column_widths.slice()
            : []
        if (list.length <= 1 || index < 0 || index >= list.length)
            return
        list.splice(index, 1)
        root.setStudio("layout_extra.preset-column-widths", JSON.stringify(list))
    }

    function stripAnsi(raw: string): string {
        return String(raw ?? "").replace(/\x1b\[[0-9;?]*[ -/]*[@-~]/g, "").trim()
    }

    function extractErrorMessage(stdoutText: string, stderrText: string, fallback: string): string {
        const out = String(stdoutText ?? "").trim()
        if (out.length > 0) {
            try {
                const parsed = JSON.parse(out)
                if (parsed && typeof parsed === "object" && parsed.error)
                    return root.stripAnsi(String(parsed.error))
            } catch (_) {}
        }
        const err = root.stripAnsi(stderrText)
        if (err.length > 0)
            return err
        const cleanOut = root.stripAnsi(out)
        return cleanOut.length > 0 ? cleanOut : fallback
    }

    function processErrorSummary() {
        const messages = []
        for (const key of ["outputs", "input", "layout", "animations", "windowRules", "cursorThemes", "validation", "customizations", "studio"]) {
            const message = root.stripAnsi(String(processErrors[key] ?? ""))
            if (message.length > 0)
                messages.push(message)
        }
        return messages.join("\n")
    }

    function choiceIndex(options, value) {
        for (let i = 0; i < options.length; ++i) {
            if (String(options[i].value) === String(value))
                return i
        }
        return -1
    }

    Component.onCompleted: {
        root.pageReady = true
        root.refreshInitial()
    }

    property bool _windowsSectionLoaded: activeSection === "windows"
    property bool _inputSectionLoaded: activeSection === "input"

    onActiveSectionChanged: {
        if (root.activeSection === "layout" || root.activeSection === "animations" || root.activeSection === "rules") {
            root.activeSection = "windows"
            return
        }
        if (root.activeSection === "windows")
            root._windowsSectionLoaded = true
        else if (root.activeSection === "input")
            root._inputSectionLoaded = true
        if (root.pageReady)
            root.refreshActiveSection()
    }

    // Force-resync display combo boxes and position spinboxes when output data refreshes.
    // Inline bindings on currentIndex / value get broken by user interaction (classic QML issue),
    // and Binding elements inside ContentSubsection resolve `root` to ContentSubsection's
    // own root, not NiriConfig. So we resync imperatively here.
    onOutputListChanged: Qt.callLater(resyncDisplayCombos)
    onEffectiveOutputListChanged: Qt.callLater(resyncDisplayCombos)
    onSelectedOutputIndexChanged: Qt.callLater(resyncDisplayCombos)
    onCursorThemesChanged: Qt.callLater(resyncInputControls)

    function resyncDisplayCombos() {
        if (typeof monitorSelectorCombo !== "undefined")
            monitorSelectorCombo.currentIndex = Math.max(0, choiceIndex(monitorSelectorCombo.model, currentOutputName))
        resolutionCombo.currentIndex = Math.max(0, choiceIndex(resolutionCombo.model, currentResolution))
        let rateIdx = choiceIndex(refreshRateCombo.model, currentRate)
        if (rateIdx < 0 && Array.isArray(refreshRateCombo.model)) {
            rateIdx = refreshRateCombo.model.findIndex(o => Math.abs(Number(o?.value ?? -1) - Number(currentRate)) < 0.05)
        }
        refreshRateCombo.currentIndex = Math.max(0, rateIdx)
        let scaleIdx = choiceIndex(scaleCombo.model, currentScale)
        if (scaleIdx < 0 && Array.isArray(scaleCombo.model)) {
            scaleIdx = scaleCombo.model.findIndex(o => Math.abs(Number(o?.value ?? -1) - Number(currentScale)) < 0.005)
        }
        scaleCombo.currentIndex = Math.max(0, scaleIdx)
        rotationCombo.currentIndex = Math.max(0, choiceIndex(rotationCombo.model, currentTransform.toLowerCase()))
        vrrCombo.currentIndex = Math.max(0, choiceIndex(vrrCombo.model, vrrMode))
        if (typeof positionXSpin !== "undefined")
            positionXSpin.value = root.currentOutput?.position?.x ?? 0
        if (typeof positionYSpin !== "undefined")
            positionYSpin.value = root.currentOutput?.position?.y ?? 0
    }

    function resyncStudioControls() {
        if (windowsSectionLoader.item && typeof windowsSectionLoader.item.resyncStudioControls === "function")
            windowsSectionLoader.item.resyncStudioControls()
        else
            root.draftScreenshotPath = String(root.studioGeneral?.screenshot_path ?? "")
        if (inputSectionLoader.item && typeof inputSectionLoader.item.resyncStudioControls === "function")
            inputSectionLoader.item.resyncStudioControls()
    }

    // =====================
    // CONFIRMATION TIMER
    // =====================
    Timer {
        id: confirmTimer
        interval: 1000
        repeat: true
        running: root.confirmationPending
        onTriggered: {
            root.confirmCountdown--
            if (root.confirmCountdown <= 0) {
                root.revertDisplayChange()
            }
        }
    }

    // Deferred output refresh — gives Niri time to commit display changes
    // before we query the new state (avoids stale reads after scale/mode changes).
    Timer {
        id: _deferredOutputRefresh
        interval: 300
        repeat: false
        onTriggered: root.loadOutputs()
    }

    // Live HDMI/DP hotplug sync while Display & Input settings stay open.
    Timer {
        id: _hotplugOutputRefreshTimer
        interval: 180
        repeat: false
        onTriggered: {
            if (!root.confirmationPending && !outputsProcess.running) {
                root.loadOutputs()
                root.loadStudio()
            }
        }
    }

    Connections {
        target: NiriService
        function onOutputsChanged(): void {
            if (root.pageReady && !root.confirmationPending)
                _hotplugOutputRefreshTimer.restart()
        }
    }

    function resyncAnimationsControls() {
        if (windowsSectionLoader.item && typeof windowsSectionLoader.item.resyncAnimationsControls === "function")
            windowsSectionLoader.item.resyncAnimationsControls()
    }

    function resyncWindowRulesControls() {
        if (windowsSectionLoader.item && typeof windowsSectionLoader.item.resyncWindowRulesControls === "function")
            windowsSectionLoader.item.resyncWindowRulesControls()
    }

    function resyncLayoutControls() {
        if (windowsSectionLoader.item && typeof windowsSectionLoader.item.resyncLayoutControls === "function")
            windowsSectionLoader.item.resyncLayoutControls()
    }

    function resyncInputControls() {
        if (inputSectionLoader.item && typeof inputSectionLoader.item.resyncInputControls === "function")
            inputSectionLoader.item.resyncInputControls()
    }

    // =====================
    // PROCESSES
    // =====================
    Process {
        id: outputsProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "outputs"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            outputsFlushTimer.stop()
            if (_exitCode !== 0) {
                if (!Array.isArray(root.outputList) || root.outputList.length === 0) {
                    root.outputList = root.buildFallbackScreenOutputs()
                }
                root.outputReady = false
                root.setProcessError("outputs", root.extractErrorMessage(outputsCollector.text, outputsErrorCollector.text, Translation.tr("Unable to query connected outputs.")))
                return
            }
            root.outputReady = false
            root.handleJsonResult(outputsCollector.text, "outputs", data => {
                if (Array.isArray(data) && data.length > 0) {
                    root.outputList = data
                    root.outputReady = CompositorService.isNiri
                } else {
                    root.outputList = root.buildFallbackScreenOutputs()
                    root.outputReady = false
                }
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                outputsFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: outputsCollector
            onStreamFinished: {
                outputsProcess._stdoutDone = true
                if (outputsProcess._exited && outputsProcess._stderrDone) outputsProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: outputsErrorCollector
            onStreamFinished: {
                outputsProcess._stderrDone = true
                if (outputsProcess._exited && outputsProcess._stdoutDone) outputsProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            outputsProcess._exited = true
            outputsProcess._exitCode = exitCode
            if (outputsProcess._stdoutDone && outputsProcess._stderrDone) outputsProcess._finalize()
            else outputsFlushTimer.restart()
        }
    }
    Timer { id: outputsFlushTimer; interval: 120; repeat: false; onTriggered: { if (outputsProcess._exited && !outputsProcess._finalized) outputsProcess._finalize() } }

    Process {
        id: inputProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "get-input"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            inputFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("input", root.extractErrorMessage(inputCollector.text, inputErrorCollector.text, Translation.tr("Unable to read input configuration.")))
                return
            }
            root.inputReady = false
            root.handleJsonResult(inputCollector.text, "input", data => {
                root.inputData = data
                root.resyncInputControls()
                root.inputReady = true
                root.configSyncRevision++
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                inputFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: inputCollector
            onStreamFinished: {
                inputProcess._stdoutDone = true
                if (inputProcess._exited && inputProcess._stderrDone) inputProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: inputErrorCollector
            onStreamFinished: {
                inputProcess._stderrDone = true
                if (inputProcess._exited && inputProcess._stdoutDone) inputProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            inputProcess._exited = true
            inputProcess._exitCode = exitCode
            if (inputProcess._stdoutDone && inputProcess._stderrDone) inputProcess._finalize()
            else inputFlushTimer.restart()
        }
    }
    Timer { id: inputFlushTimer; interval: 120; repeat: false; onTriggered: { if (inputProcess._exited && !inputProcess._finalized) inputProcess._finalize() } }

    Process {
        id: layoutProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "get-layout"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            layoutFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("layout", root.extractErrorMessage(layoutCollector.text, layoutErrorCollector.text, Translation.tr("Unable to read layout configuration.")))
                return
            }
            root.layoutReady = false
            root.handleJsonResult(layoutCollector.text, "layout", data => {
                root.layoutData = data
                root.resyncLayoutControls()
                root.layoutReady = true
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                layoutFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: layoutCollector
            onStreamFinished: {
                layoutProcess._stdoutDone = true
                if (layoutProcess._exited && layoutProcess._stderrDone) layoutProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: layoutErrorCollector
            onStreamFinished: {
                layoutProcess._stderrDone = true
                if (layoutProcess._exited && layoutProcess._stdoutDone) layoutProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            layoutProcess._exited = true
            layoutProcess._exitCode = exitCode
            if (layoutProcess._stdoutDone && layoutProcess._stderrDone) layoutProcess._finalize()
            else layoutFlushTimer.restart()
        }
    }
    Timer { id: layoutFlushTimer; interval: 120; repeat: false; onTriggered: { if (layoutProcess._exited && !layoutProcess._finalized) layoutProcess._finalize() } }

    Process {
        id: animationsProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "get-animations"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            animationsFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("animations", root.extractErrorMessage(animationsCollector.text, animationsErrorCollector.text, Translation.tr("Unable to read animations configuration.")))
                return
            }
            root.animationsReady = false
            root.handleJsonResult(animationsCollector.text, "animations", data => {
                root.animationsData = data
                root.resyncAnimationsControls()
                root.animationsReady = true
                root.configSyncRevision++
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                animationsFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: animationsCollector
            onStreamFinished: {
                animationsProcess._stdoutDone = true
                if (animationsProcess._exited && animationsProcess._stderrDone) animationsProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: animationsErrorCollector
            onStreamFinished: {
                animationsProcess._stderrDone = true
                if (animationsProcess._exited && animationsProcess._stdoutDone) animationsProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            animationsProcess._exited = true
            animationsProcess._exitCode = exitCode
            if (animationsProcess._stdoutDone && animationsProcess._stderrDone) animationsProcess._finalize()
            else animationsFlushTimer.restart()
        }
    }
    Timer { id: animationsFlushTimer; interval: 120; repeat: false; onTriggered: { if (animationsProcess._exited && !animationsProcess._finalized) animationsProcess._finalize() } }

    Process {
        id: windowRulesProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "get-window-rules"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            windowRulesFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("windowRules", root.extractErrorMessage(windowRulesCollector.text, windowRulesErrorCollector.text, Translation.tr("Unable to read window rules.")))
                return
            }
            root.windowRulesReady = false
            root.handleJsonResult(windowRulesCollector.text, "windowRules", data => {
                root.windowRulesData = data
                root.resyncWindowRulesControls()
                root.windowRulesReady = true
                root.configSyncRevision++
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                windowRulesFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: windowRulesCollector
            onStreamFinished: {
                windowRulesProcess._stdoutDone = true
                if (windowRulesProcess._exited && windowRulesProcess._stderrDone) windowRulesProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: windowRulesErrorCollector
            onStreamFinished: {
                windowRulesProcess._stderrDone = true
                if (windowRulesProcess._exited && windowRulesProcess._stdoutDone) windowRulesProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            windowRulesProcess._exited = true
            windowRulesProcess._exitCode = exitCode
            if (windowRulesProcess._stdoutDone && windowRulesProcess._stderrDone) windowRulesProcess._finalize()
            else windowRulesFlushTimer.restart()
        }
    }
    Timer { id: windowRulesFlushTimer; interval: 120; repeat: false; onTriggered: { if (windowRulesProcess._exited && !windowRulesProcess._finalized) windowRulesProcess._finalize() } }

    Process {
        id: cursorThemesProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "list-cursor-themes"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            cursorThemesFlushTimer.stop()
            if (_exitCode !== 0) {
                root.cursorThemesReady = false
                root.setProcessError("cursorThemes", root.extractErrorMessage(cursorThemesCollector.text, cursorThemesErrorCollector.text, Translation.tr("Unable to enumerate cursor themes.")))
                return
            }
            root.handleJsonResult(cursorThemesCollector.text, "cursorThemes", data => {
                root.cursorThemes = Array.isArray(data) ? data : []
                root.cursorThemesReady = true
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                cursorThemesFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: cursorThemesCollector
            onStreamFinished: {
                cursorThemesProcess._stdoutDone = true
                if (cursorThemesProcess._exited && cursorThemesProcess._stderrDone) cursorThemesProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: cursorThemesErrorCollector
            onStreamFinished: {
                cursorThemesProcess._stderrDone = true
                if (cursorThemesProcess._exited && cursorThemesProcess._stdoutDone) cursorThemesProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            cursorThemesProcess._exited = true
            cursorThemesProcess._exitCode = exitCode
            if (cursorThemesProcess._stdoutDone && cursorThemesProcess._stderrDone) cursorThemesProcess._finalize()
            else cursorThemesFlushTimer.restart()
        }
    }
    Timer { id: cursorThemesFlushTimer; interval: 120; repeat: false; onTriggered: { if (cursorThemesProcess._exited && !cursorThemesProcess._finalized) cursorThemesProcess._finalize() } }

    Process {
        id: validationProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "validate"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            validationFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("validation", root.extractErrorMessage(validationCollector.text, validationErrorCollector.text, Translation.tr("Unable to validate Niri configuration.")))
                return
            }
            root.validationReady = false
            root.handleJsonResult(validationCollector.text, "validation", data => {
                root.validationData = data
                root.validationReady = true
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                validationFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: validationCollector
            onStreamFinished: {
                validationProcess._stdoutDone = true
                if (validationProcess._exited && validationProcess._stderrDone) validationProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: validationErrorCollector
            onStreamFinished: {
                validationProcess._stderrDone = true
                if (validationProcess._exited && validationProcess._stdoutDone) validationProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            validationProcess._exited = true
            validationProcess._exitCode = exitCode
            if (validationProcess._stdoutDone && validationProcess._stderrDone) validationProcess._finalize()
            else validationFlushTimer.restart()
        }
    }
    Timer { id: validationFlushTimer; interval: 120; repeat: false; onTriggered: { if (validationProcess._exited && !validationProcess._finalized) validationProcess._finalize() } }

    Process {
        id: customizationsProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "detect-customizations"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            customizationsFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("customizations", root.extractErrorMessage(customizationsCollector.text, customizationsErrorCollector.text, Translation.tr("Unable to inspect custom Niri configuration.")))
                return
            }
            root.customizationsReady = false
            root.handleJsonResult(customizationsCollector.text, "customizations", data => {
                root.customConfigData = data
                root.customizationsReady = true
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                customizationsFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: customizationsCollector
            onStreamFinished: {
                customizationsProcess._stdoutDone = true
                if (customizationsProcess._exited && customizationsProcess._stderrDone) customizationsProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: customizationsErrorCollector
            onStreamFinished: {
                customizationsProcess._stderrDone = true
                if (customizationsProcess._exited && customizationsProcess._stdoutDone) customizationsProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            customizationsProcess._exited = true
            customizationsProcess._exitCode = exitCode
            if (customizationsProcess._stdoutDone && customizationsProcess._stderrDone) customizationsProcess._finalize()
            else customizationsFlushTimer.restart()
        }
    }
    Timer { id: customizationsFlushTimer; interval: 120; repeat: false; onTriggered: { if (customizationsProcess._exited && !customizationsProcess._finalized) customizationsProcess._finalize() } }

    Process {
        id: applyOutputProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            applyOutputFlushTimer.stop()
            const exitCode = _exitCode
            const purpose = root.applyOutputPurpose
            const stdout = (applyOutputCollector.text || "").trim()
            const stderr = (applyOutputErrorCollector.text || "").trim()

            // Parse JSON results for detailed failure info
            let jsonFailed = false
            let failDetail = ""
            try {
                const parsed = JSON.parse(stdout)
                if (parsed?.results) {
                    const failed = parsed.results.filter(r => r.success === false)
                    if (failed.length > 0) {
                        jsonFailed = true
                        failDetail = failed.map(r => `${r.key}: ${r.output || "failed"}`).join("; ")
                    }
                }
            } catch (_) {
                // Not JSON — fall through to text-based handling
            }

            const effectiveFailed = exitCode !== 0 || jsonFailed
            const text = failDetail.length > 0
                ? root.stripAnsi(failDetail)
                : root.extractErrorMessage(stdout, stderr, "")

            if (!effectiveFailed) {
                if (purpose === "preview") {
                    root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                    root.confirmationPending = true
                } else if (purpose === "preview-revert") {
                    root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                    root.clearPreviewState()
                    root.lastActionInfo = Translation.tr("Display preview reverted.")
                } else if (purpose === "preview-revert-after-failure") {
                    root.clearPreviewState()
                    root.lastActionInfo = Translation.tr("Display preview reverted after save failure.")
                } else if (purpose === "apply-and-persist") {
                    root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                    root.startOutputPersist(root.applyOutputTargetName, root.applyOutputKey, root.applyOutputValue, "apply-and-persist", root.applyRollbackKey, root.applyRollbackValue)
                } else if (purpose === "reset-preferred") {
                    root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                    const persistChanges = []
                    if (root.applyOutputValue.length > 0)
                        persistChanges.push(`mode=${root.applyOutputValue}`)
                    persistChanges.push("scale=1.0", "transform=normal")
                    root.queueOutputPersistChanges(
                        root.applyOutputTargetName,
                        persistChanges,
                        "adhoc",
                        "mode",
                        root.applyOutputValue,
                        "",
                        ""
                    )
                } else if (purpose === "apply-and-persist-rollback") {
                    root.lastActionInfo = Translation.tr("Display change reverted after save failure.")
                } else {
                    root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                }
                _deferredOutputRefresh.restart()
            } else {
                if (purpose === "preview" || purpose === "preview-revert" || purpose === "preview-revert-after-failure")
                    root.clearPreviewState()
                root.lastActionError = text.length > 0 ? text : ((purpose === "preview")
                    ? Translation.tr("Failed to preview display change.")
                    : ((purpose === "preview-revert" || purpose === "preview-revert-after-failure" || purpose === "apply-and-persist-rollback")
                        ? Translation.tr("Failed to revert display change.")
                        : Translation.tr("Failed to apply display change.")))
            }
            root.clearApplyOutputState()
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                applyOutputFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: applyOutputCollector
            onStreamFinished: {
                applyOutputProcess._stdoutDone = true
                if (applyOutputProcess._exited && applyOutputProcess._stderrDone) applyOutputProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: applyOutputErrorCollector
            onStreamFinished: {
                applyOutputProcess._stderrDone = true
                if (applyOutputProcess._exited && applyOutputProcess._stdoutDone) applyOutputProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            applyOutputProcess._exited = true
            applyOutputProcess._exitCode = exitCode
            if (applyOutputProcess._stdoutDone && applyOutputProcess._stderrDone) applyOutputProcess._finalize()
            else applyOutputFlushTimer.restart()
        }
    }
    Timer { id: applyOutputFlushTimer; interval: 120; repeat: false; onTriggered: { if (applyOutputProcess._exited && !applyOutputProcess._finalized) applyOutputProcess._finalize() } }

    Process {
        id: persistOutputProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            persistOutputFlushTimer.stop()
            const exitCode = _exitCode
            const purpose = root.persistOutputPurpose
            const text = root.extractErrorMessage(persistOutputCollector.text, persistOutputErrorCollector.text, "")
            if (exitCode === 0) {
                root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                if (purpose === "preview-confirm")
                    root.clearPreviewState()
                root.saveAndRefresh(Translation.tr("Display settings saved."))
                root.loadOutputs()
            } else {
                root.lastActionError = text.length > 0 ? text : Translation.tr("Failed to save display settings.")

                if (purpose === "preview-confirm" && root.persistRollbackKey.length > 0 && root.persistRollbackValue.length > 0) {
                    root.pendingActionLabel = Translation.tr("Reverting display preview")
                    root.startOutputApply(root.persistOutputTargetName, root.persistRollbackKey, root.persistRollbackValue, "preview-revert-after-failure", "", "")
                } else if (purpose === "apply-and-persist" && root.persistRollbackKey.length > 0 && root.persistRollbackValue.length > 0) {
                    root.startOutputApply(root.persistOutputTargetName, root.persistRollbackKey, root.persistRollbackValue, "apply-and-persist-rollback", "", "")
                } else if (purpose === "preview-confirm") {
                    root.clearPreviewState()
                }
            }
            root.clearPersistOutputState()
            Qt.callLater(root.drainNextNiriWrite)
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                persistOutputFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: persistOutputCollector
            onStreamFinished: {
                persistOutputProcess._stdoutDone = true
                if (persistOutputProcess._exited && persistOutputProcess._stderrDone) persistOutputProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: persistOutputErrorCollector
            onStreamFinished: {
                persistOutputProcess._stderrDone = true
                if (persistOutputProcess._exited && persistOutputProcess._stdoutDone) persistOutputProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            persistOutputProcess._exited = true
            persistOutputProcess._exitCode = exitCode
            if (persistOutputProcess._stdoutDone && persistOutputProcess._stderrDone) persistOutputProcess._finalize()
            else persistOutputFlushTimer.restart()
        }
    }
    Timer { id: persistOutputFlushTimer; interval: 120; repeat: false; onTriggered: { if (persistOutputProcess._exited && !persistOutputProcess._finalized) persistOutputProcess._finalize() } }

    Process {
        id: setProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            setFlushTimer.stop()
            if (_exitCode !== 0) {
                const failedLabel = root.pendingActionLabel
                const errText = root.extractErrorMessage(setCollector.text, setErrorCollector.text, Translation.tr("Failed to update Niri configuration."))
                root.lastActionError = errText
                if (failedLabel === "input.keyboard.layout")
                    root.customKeyboardLayoutError = errText
                root.pendingSetSection = ""
                root.pendingActionLabel = ""
                root.configSyncRevision++
                Qt.callLater(root.drainNextNiriWrite)
                return
            }

            root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }

            if (root.pendingSetSection === "input") {
                root.loadInput()
            } else if (root.pendingSetSection === "layout") {
                root.loadLayout()
            } else if (root.pendingSetSection === "animations") {
                root.loadAnimations()
                NiriService.refreshAnimationState()
            } else if (root.pendingSetSection === "window-rules") {
                root.loadWindowRules()
            }

            root.saveAndRefresh(Translation.tr("Niri configuration updated."))
            root.pendingSetSection = ""
            root.pendingActionLabel = ""
            Qt.callLater(root.drainNextNiriWrite)
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                setFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: setCollector
            onStreamFinished: {
                setProcess._stdoutDone = true
                if (setProcess._exited && setProcess._stderrDone) setProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: setErrorCollector
            onStreamFinished: {
                setProcess._stderrDone = true
                if (setProcess._exited && setProcess._stdoutDone) setProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            setProcess._exited = true
            setProcess._exitCode = exitCode
            if (setProcess._stdoutDone && setProcess._stderrDone) setProcess._finalize()
            else setFlushTimer.restart()
        }
    }
    Timer { id: setFlushTimer; interval: 120; repeat: false; onTriggered: { if (setProcess._exited && !setProcess._finalized) setProcess._finalize() } }

    Process {
        id: studioProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "get-studio"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            studioFlushTimer.stop()
            if (_exitCode !== 0) {
                root.setProcessError("studio", root.extractErrorMessage(studioCollector.text, studioErrorCollector.text, Translation.tr("Unable to read Niri studio configuration.")))
                return
            }
            root.studioReady = false
            root.handleJsonResult(studioCollector.text, "studio", data => {
                root.studioData = data
                root.resyncStudioControls()
                root.studioReady = true
                root.configSyncRevision++
            })
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                studioFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: studioCollector
            onStreamFinished: {
                studioProcess._stdoutDone = true
                if (studioProcess._exited && studioProcess._stderrDone) studioProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: studioErrorCollector
            onStreamFinished: {
                studioProcess._stderrDone = true
                if (studioProcess._exited && studioProcess._stdoutDone) studioProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            studioProcess._exited = true
            studioProcess._exitCode = exitCode
            if (studioProcess._stdoutDone && studioProcess._stderrDone) studioProcess._finalize()
            else studioFlushTimer.restart()
        }
    }
    Timer { id: studioFlushTimer; interval: 120; repeat: false; onTriggered: { if (studioProcess._exited && !studioProcess._finalized) studioProcess._finalize() } }

    Process {
        id: studioActionProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _stderrDone: false
        property bool _finalized: false
        property string _activeCmd: ""
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            studioActionFlushTimer.stop()
            const finishedCmd = _activeCmd
            _activeCmd = ""
            if (_exitCode !== 0) {
                const errText = root.extractErrorMessage(studioActionCollector.text, studioActionErrorCollector.text, Translation.tr("Failed to update Niri configuration."))
                root.lastActionError = errText
                root.pendingActionLabel = ""
                if (finishedCmd === "save-window-rule" && windowsSectionLoader.item?.windowRulesEditor)
                    windowsSectionLoader.item.windowRulesEditor.notifySaveFailed(errText)
                if (finishedCmd === "save-layer-rule" && windowsSectionLoader.item?.layerRulesEditor)
                    windowsSectionLoader.item.layerRulesEditor.notifySaveFailed(errText)
                if (finishedCmd === "save-workspace" && windowsSectionLoader.item?.workspacesEditor)
                    windowsSectionLoader.item.workspacesEditor.notifySaveFailed(errText)
                if (finishedCmd === "save-env" && windowsSectionLoader.item?.envVarsEditor)
                    windowsSectionLoader.item.envVarsEditor.notifySaveFailed(errText)
                if (root.studioActionQueue.length > 0) {
                    Qt.callLater(root.drainNextNiriWrite)
                } else {
                    root.pendingStudioRefresh = []
                    root.loadStudio()
                    if (root.setRequestQueue.length > 0 || root.persistOutputQueue.length > 0)
                        Qt.callLater(root.drainNextNiriWrite)
                }
                return
            }
            root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
            root.pendingActionLabel = ""
            if (finishedCmd === "save-window-rule" && windowsSectionLoader.item?.windowRulesEditor)
                windowsSectionLoader.item.windowRulesEditor.notifySaveSucceeded()
            if (finishedCmd === "save-layer-rule" && windowsSectionLoader.item?.layerRulesEditor)
                windowsSectionLoader.item.layerRulesEditor.notifySaveSucceeded()
            if (finishedCmd === "save-workspace" && windowsSectionLoader.item?.workspacesEditor)
                windowsSectionLoader.item.workspacesEditor.notifySaveSucceeded()
            if (finishedCmd === "save-env" && windowsSectionLoader.item?.envVarsEditor)
                windowsSectionLoader.item.envVarsEditor.notifySaveSucceeded()
            if (root.studioActionQueue.length > 0) {
                Qt.callLater(root.drainNextNiriWrite)
                return
            }
            const targets = root.pendingStudioRefresh ?? ["studio"]
            root.pendingStudioRefresh = []
            if (targets.indexOf("studio") >= 0) root.loadStudio()
            if (targets.indexOf("layout") >= 0) root.loadLayout()
            if (targets.indexOf("window-rules") >= 0) root.loadWindowRules()
            if (targets.indexOf("input") >= 0) root.loadInput()
            root.saveAndRefresh(Translation.tr("Niri configuration updated."))
            if (root.setRequestQueue.length > 0 || root.persistOutputQueue.length > 0)
                Qt.callLater(root.drainNextNiriWrite)
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _stderrDone = false; _finalized = false
                studioActionFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: studioActionCollector
            onStreamFinished: {
                studioActionProcess._stdoutDone = true
                if (studioActionProcess._exited && studioActionProcess._stderrDone) studioActionProcess._finalize()
            }
        }
        stderr: StdioCollector {
            id: studioActionErrorCollector
            onStreamFinished: {
                studioActionProcess._stderrDone = true
                if (studioActionProcess._exited && studioActionProcess._stdoutDone) studioActionProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            studioActionProcess._exited = true
            studioActionProcess._exitCode = exitCode
            if (studioActionProcess._stdoutDone && studioActionProcess._stderrDone) studioActionProcess._finalize()
            else studioActionFlushTimer.restart()
        }
    }
    Timer { id: studioActionFlushTimer; interval: 120; repeat: false; onTriggered: { if (studioActionProcess._exited && !studioActionProcess._finalized) studioActionProcess._finalize() } }

    Process {
        id: runningWindowsProcess
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        command: [root.nativeDispatchPath, "niri", "running-windows"]
        function _finalize(): void {
            if (_finalized) return
            _finalized = true
            runningWindowsFlushTimer.stop()
            if (_exitCode !== 0) {
                root.runningWindows = []
                return
            }
            try {
                const parsed = JSON.parse(runningWindowsCollector.text || "{}")
                root.runningWindows = Array.isArray(parsed?.windows) ? parsed.windows : []
            } catch (_) {
                root.runningWindows = []
            }
        }
        onRunningChanged: {
            if (running) {
                _exited = false; _exitCode = -1; _stdoutDone = false; _finalized = false
                runningWindowsFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            id: runningWindowsCollector
            onStreamFinished: {
                runningWindowsProcess._stdoutDone = true
                if (runningWindowsProcess._exited) runningWindowsProcess._finalize()
            }
        }
        onExited: (exitCode) => {
            runningWindowsProcess._exited = true
            runningWindowsProcess._exitCode = exitCode
            if (runningWindowsProcess._stdoutDone) runningWindowsProcess._finalize()
            else runningWindowsFlushTimer.restart()
        }
    }
    Timer { id: runningWindowsFlushTimer; interval: 120; repeat: false; onTriggered: { if (runningWindowsProcess._exited && !runningWindowsProcess._finalized) runningWindowsProcess._finalize() } }

    // =====================
    // DISPLAY CONFIRMATION OVERLAY
    // =====================
    Item {
        id: confirmBanner
        visible: root.confirmationPending
        Layout.fillWidth: true
        implicitHeight: confirmCol.implicitHeight + 24

        // Auto-scroll to this banner when confirmation becomes pending
        onVisibleChanged: {
            if (visible) {
                // mapToItem(null, ...) gives the y in content coordinates via the layout
                // Use a small delay so the layout has time to position the item
                scrollToBannerTimer.restart()
            }
        }

        Timer {
            id: scrollToBannerTimer
            interval: 50
            onTriggered: {
                // Scroll the flickable so the banner is near the top with some padding
                const bannerY = confirmBanner.mapToItem(root.contentItem, 0, 0).y
                if (bannerY < root.contentY || bannerY > root.contentY + root.height - confirmBanner.height) {
                    root.contentY = Math.max(0, bannerY - 16)
                }
            }
        }

        Rectangle {
            anchors.fill: parent
            color: Appearance.colors.colLayer2
            radius: Appearance.rounding.screenRounding
            border.width: 2
            border.color: Appearance.colors.colPrimary

            ColumnLayout {
                id: confirmCol
                anchors {
                    fill: parent
                    margins: 16
                }
                spacing: 12

                RowLayout {
                    spacing: 8

                    MaterialSymbol {
                        text: "monitor"
                        iconSize: Appearance.font.pixelSize.hugeass
                        color: Appearance.colors.colPrimary
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 2

                        StyledText {
                            text: Translation.tr("Keep these display settings?")
                            font.pixelSize: Appearance.font.pixelSize.large
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            text: Translation.tr("Reverting in %1 seconds...").arg(root.confirmCountdown)
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colSubtext
                        }
                        StyledText {
                            text: {
                                if (root.pendingPreviewKind === "mode")
                                    return Translation.tr("Previewing %1").arg(root.pendingChangeValue)
                                if (root.pendingPreviewKind === "scale")
                                    return Translation.tr("Previewing scale %1x").arg(root.pendingChangeValue)
                                if (root.pendingPreviewKind === "transform")
                                    return Translation.tr("Previewing rotation %1").arg(root.pendingChangeValue)
                                return ""
                            }
                            visible: text.length > 0
                            font.pixelSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colPrimary
                        }
                    }
                }

                // Countdown bar
                Rectangle {
                    Layout.fillWidth: true
                    height: 4
                    radius: 2
                    color: Appearance.colors.colLayer1

                    Rectangle {
                        width: parent.width * (root.confirmCountdown / 15.0)
                        height: parent.height
                        radius: 2
                        color: Appearance.colors.colPrimary

                        Behavior on width {
                            NumberAnimation { duration: 900; easing.type: Easing.Linear }
                        }
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignRight
                    spacing: 8

                    Button {
                        text: Translation.tr("Revert")
                        onClicked: root.revertDisplayChange()

                        background: Rectangle {
                            implicitWidth: 80
                            implicitHeight: 36
                            radius: Appearance.rounding.small
                            color: Appearance.colors.colLayer1
                        }

                        contentItem: StyledText {
                            text: parent.text
                            color: Appearance.colors.colOnLayer1
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }

                    Button {
                        text: Translation.tr("Keep changes")
                        onClicked: root.confirmDisplayChange()

                        background: Rectangle {
                            implicitWidth: 120
                            implicitHeight: 36
                            radius: Appearance.rounding.small
                            color: Appearance.colors.colPrimary
                        }

                        contentItem: StyledText {
                            text: parent.text
                            color: Appearance.colors.colOnPrimary
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }
    }

    SettingsTaskNavigator {
        showTabBar: true
        showIntro: false
        icon: "monitor"
        title: Translation.tr("Display & Input")
        description: Translation.tr("Tune displays, input, layout and rules; unconfirmed display previews revert.")
        summary: Translation.tr("Displays & Visibility · Windows & Tiling · Mouse & Touchpad")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Displays & Monitors"), icon: "desktop_windows", value: "displays" },
            { displayName: Translation.tr("Windows & Tiling"), icon: "grid_view", value: "windows" },
            { displayName: Translation.tr("Input"), icon: "mouse", value: "input" }
        ]
    }

    // Cross-tab inline error notice (visible on Displays, Windows, and Input whenever an action fails)
    Rectangle {
        id: globalActionErrorBanner
        objectName: "niriGlobalActionErrorBanner"
        readonly property string _errSummary: root.lastActionError.length > 0
            ? root.stripAnsi(root.lastActionError)
            : (CompositorService.isNiri ? root.processErrorSummary() : "")
        visible: _errSummary.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: globalErrRow.implicitHeight + 16
        radius: 10
        color: ColorUtils.transparentize(Appearance.colors.colError, 0.88)
        border.width: 0

        RowLayout {
            id: globalErrRow
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 12
                rightMargin: 8
            }
            spacing: 8

            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                text: "error"
                iconSize: Appearance.font.pixelSize.large
                color: Appearance.colors.colError
            }

            StyledText {
                objectName: "niriGlobalActionErrorText"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: globalActionErrorBanner._errSummary
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colError
                wrapMode: Text.WordWrap
            }

            RippleButton {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 26
                implicitHeight: 26
                buttonRadius: 13
                colBackground: "transparent"
                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.80)
                onClicked: {
                    root.lastActionError = ""
            if (root.pendingActionLabel === "input.keyboard.layout") {
                root.customKeyboardLayoutError = ""
                const committed = root.customKeyboardLayoutDraft.trim()
                if (committed.length > 0 && root.choiceIndex(root.keyboardLayoutOptions, committed) >= 0) {
                    root.customKeyboardLayoutRequested = false
                    root.customKeyboardLayoutDraft = ""
                }
            }
                    root.processErrors = ({
                        outputs: "", input: "", layout: "", animations: "",
                        windowRules: "", cursorThemes: "", validation: "",
                        customizations: "", studio: ""
                    })
                }
                contentItem: MaterialSymbol {
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "close"
                    iconSize: 15
                    color: Appearance.colors.colError
                }
                StyledToolTip { text: Translation.tr("Dismiss") }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "displays"
        visible: true
        expanded: true
        icon: "display_settings"
        title: Translation.tr("Monitors & Arrangement")

        SettingsGroup {
            id: arrangementFields
            fieldColumns: 1
            MonitorVisibilityConfig {
                id: niriArrangementEmbed
                visible: CompositorService.isNiri
                embeddedArrangementOnly: true
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                settingsFormPreview: true
                Layout.preferredHeight: implicitHeight
                implicitHeight: niriOutputNames().length > 1 ? 300 : 250
                interactive: false
                activeSection: "outputs"
                stagedOutputConfigs: {
                    if (!root.confirmationPending || !root.pendingOutputName.length)
                        return ({})
                    const patch = {}
                    if (root.pendingChangeType === "mode")
                        patch.mode = String(root.pendingChangeValue ?? "")
                    else if (root.pendingChangeType === "scale")
                        patch.scale = Number(root.pendingChangeValue ?? 1.0)
                    else if (root.pendingChangeType === "transform")
                        patch.transform = String(root.pendingChangeValue ?? "normal")
                    if (Object.keys(patch).length === 0)
                        return ({})
                    const next = {}
                    next[root.pendingOutputName] = patch
                    return next
                }
            }

            Rectangle {
                id: fallbackArrangementPreview
                visible: !CompositorService.isNiri
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: implicitHeight
                implicitHeight: 220 * Appearance.fontSizeScale
                radius: SettingsMaterialPreset.groupRadius
                color: SettingsMaterialPreset.controlSurface
                border.width: 0

                ColumnLayout {
                    anchors.centerIn: parent
                    spacing: 10

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        implicitWidth: 230
                        implicitHeight: 136
                        radius: Appearance.rounding.normal
                        color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.88)
                        border.width: 2
                        border.color: Appearance.colors.colPrimary

                        ColumnLayout {
                            anchors.centerIn: parent
                            spacing: 4

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignHCenter
                                text: "desktop_windows"
                                iconSize: Appearance.font.pixelSize.hugeass
                                color: Appearance.colors.colPrimary
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignHCenter
                                text: root.currentOutputName || Translation.tr("Primary Output")
                                font.pixelSize: Appearance.font.pixelSize.normal
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnLayer1
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignHCenter
                                text: root.currentResolution || "1920x1080"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.family: Appearance.font.family.monospace
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Translation.tr("Interactive output drag requires Niri compositor")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                    }
                }
            }

            RowLayout {
                id: primaryMonitorSubsection
                property string title: Translation.tr("Primary monitor")
                readonly property string subsectionLayoutId: title
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.topMargin: 2
                spacing: 12

                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 6

                    ContentSubsectionLabel {
                        Layout.minimumWidth: 0
                        text: primaryMonitorSubsection.title
                    }

                    MaterialSymbol {
                        text: "info"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colSubtext
                        MouseArea {
                            id: primaryMonitorInfoArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.WhatsThisCursor
                            StyledToolTip {
                                extraVisibleCondition: false
                                alternativeVisibleCondition: primaryMonitorInfoArea.containsMouse
                                text: Translation.tr("Fallback output for single-screen surfaces.")
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }
                }

                StyledComboBox {
                    Layout.fillWidth: false
                    Layout.preferredWidth: Math.min(Math.round(300 * Appearance.fontSizeScale), Math.max(180, Math.round(arrangementFields.width * 0.42)))
                    Layout.minimumWidth: 160
                    model: root.primaryMonitorOptions
                    textRole: "displayName"
                    currentIndex: Math.max(0, root.choiceIndex(model, root.configuredPrimaryMonitor))
                    onActivated: {
                        const val = model[currentIndex]?.value ?? ""
                        Config.setNestedValue("display.primaryMonitor", val)
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "displays"
        visible: true
        expanded: true
        icon: "monitor"
        title: Translation.tr("Displays")

        SettingsGroup {
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Display previews revert after 15 seconds unless confirmed.")
                font.pixelSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
                wrapMode: Text.WordWrap
            }

            Item {
                Layout.fillWidth: true
                implicitHeight: 44
                visible: root.currentOutput !== null

                RowLayout {
                    id: monitorInfoRow
                    anchors {
                        left: parent.left; right: parent.right
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: 10

                    MaterialSymbol {
                        text: "monitor"
                        iconSize: Appearance.font.pixelSize.hugeass
                        color: Appearance.colors.colPrimary
                    }

                    ColumnLayout {
                        visible: root.effectiveOutputList.length <= 1
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 0

                        StyledText {
                            Layout.fillWidth: true
                            text: root.currentOutputName
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                            elide: Text.ElideRight
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: {
                                const o = root.currentOutput
                                if (!o) return ""
                                const make = o.make ?? ""
                                const model = o.model ?? ""
                                const phys = o.physical_size ?? [0, 0]
                                let info = `${make} ${model}`.trim()
                                if (phys[0] > 0 && phys[1] > 0) {
                                    const diag = Math.sqrt(phys[0]*phys[0] + phys[1]*phys[1]) / 25.4
                                    info += ` — ${diag.toFixed(1)}"`
                                }
                                return info
                            }
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                            elide: Text.ElideRight
                        }
                    }

                    StyledComboBox {
                        id: monitorSelectorCombo
                        visible: root.effectiveOutputList.length > 1
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        enabled: root.effectiveOutputList.length > 1
                        model: root.effectiveOutputList.map(o => ({
                            displayName: `${o.name} — ${o.make ?? ""} ${o.model ?? ""}`.trim(),
                            value: o.name
                        }))
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.currentOutputName))
                        onActivated: {
                            const idx = root.effectiveOutputList.findIndex(o => o.name === model[currentIndex]?.value)
                            if (idx >= 0)
                                root.selectedOutputIndex = idx
                        }
                    }
                }
            }

            SettingsDivider { visible: root.currentOutput !== null }

            ConfigRow {
                uniform: true
                ContentSubsection {
                    title: Translation.tr("Resolution")
                    visible: root.resolutionOptions.length > 0

                    StyledComboBox {
                        id: resolutionCombo
                        Layout.fillWidth: true
                        enabled: !root.displayControlsLocked
                        model: root.resolutionOptions
                        textRole: "displayName"
                        onActivated: {
                            if (currentIndex < 0 || currentIndex >= model.length) return
                            const selectedValue = model[currentIndex].value
                            if (selectedValue === root.currentResolution) return
                            const match = root.currentOutput?.resolutions?.find(r => `${r.width}x${r.height}` === selectedValue)
                            if (match?.rates?.length > 0) {
                                const best = match.rates.reduce((a, b) => a.rate > b.rate ? a : b)
                                root.safeApplyOutput("mode", "mode", `${selectedValue}@${best.rate_string ?? Number(best.rate).toFixed(3)}`)
                            }
                        }
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Refresh rate")
                    visible: root.resolutionOptions.length > 0

                    StyledComboBox {
                        id: refreshRateCombo
                        Layout.fillWidth: true
                        enabled: !root.displayControlsLocked && root.refreshOptions.length > 1
                        model: root.refreshOptions
                        textRole: "displayName"
                        onActivated: {
                            if (currentIndex < 0 || currentIndex >= model.length) return
                            const nextRate = Number(model[currentIndex]?.value ?? -1)
                            if (isFinite(nextRate) && Math.abs(nextRate - Number(root.currentRate)) < 0.05) return
                            root.safeApplyOutput("mode", "mode", `${root.currentResolution}@${model[currentIndex].rateString}`)
                        }
                    }
                }
            }

            ContentSubsection {
                visible: root.currentOutput !== null
                title: Translation.tr("Scale presets")

                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: scalePresetsRow.implicitHeight + 6
                    radius: 10
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 0

                    RowLayout {
                        id: scalePresetsRow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: 3
                        }
                        spacing: 3

                        Repeater {
                            model: [0.75, 1.0, 1.25, 1.5, 1.75, 2.0]
                            delegate: RippleButton {
                                required property real modelData
                                readonly property bool activeScale: Math.abs((root.currentOutput?.scale ?? 1.0) - modelData) < 0.01
                                enabled: !root.displayControlsLocked
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                implicitHeight: Math.round(28 * Appearance.fontSizeScale)
                                buttonRadius: 7
                                toggled: activeScale
                                colBackground: "transparent"
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                                colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                                onClicked: {
                                    if (activeScale) return
                                    root.safeApplyOutput("scale", "scale", String(modelData))
                                }
                                contentItem: StyledText {
                                    anchors.centerIn: parent
                                    text: Math.round(parent.modelData * 100) + "%"
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    font.family: SettingsMaterialPreset.fontFamily
                                    font.features: ({ "tnum": 1 })
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: parent.toggled ? Font.DemiBold : Font.Medium
                                    color: parent.toggled
                                        ? SettingsMaterialPreset.pillSelectedTextColor
                                        : SettingsMaterialPreset.textColor
                                }
                            }
                        }
                    }
                }

                StyledText {
                    id: recommendedScaleHint
                    objectName: "recommendedScaleHint"
                    Layout.fillWidth: true
                    visible: root.recommendedScaleForCurrentOutput > 0
                    text: Translation.tr("Recommended scale") + ": " + Math.round(root.recommendedScaleForCurrentOutput * 100) + "%"
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    wrapMode: Text.WordWrap
                }
            }

            ConfigRow {
                uniform: true
                visible: root.currentOutput !== null

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Scale")

                    StyledComboBox {
                        id: scaleCombo
                        Layout.fillWidth: true
                        enabled: !root.displayControlsLocked
                        model: root.scaleOptions
                        textRole: "displayName"
                        onActivated: {
                            if (currentIndex < 0 || currentIndex >= model.length) return
                            const nextScale = Number(model[currentIndex]?.value ?? -1)
                            if (isFinite(nextScale) && Math.abs(nextScale - Number(root.currentScale)) < 0.005) return
                            root.safeApplyOutput("scale", "scale", String(model[currentIndex].value))
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Rotation")

                    StyledComboBox {
                        id: rotationCombo
                        Layout.fillWidth: true
                        enabled: !root.displayControlsLocked
                        model: root.transformOptions
                        textRole: "displayName"
                        onActivated: {
                            if (currentIndex < 0 || currentIndex >= model.length) return
                            if (String(model[currentIndex].value).toLowerCase() === String(root.currentTransform ?? "normal").toLowerCase()) return
                            root.safeApplyOutput("transform", "transform", model[currentIndex].value)
                        }
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Output position")
                tooltip: Translation.tr("Logical coordinates in Niri's global space.")
                visible: root.currentOutput !== null

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 8

                    ConfigSpinBox {
                        id: positionXSpin
                        Layout.fillWidth: true
                        enabled: !root.displayControlsLocked
                        text: "X"
                        value: root.currentOutput?.position?.x ?? 0
                        from: -10000
                        to: 10000
                        stepSize: 10
                        onValueModified: value => {
                            if (!root.outputReady) return
                            root.applyAndPersistOutput("position", `${value},${positionYSpin.value}`)
                        }
                    }

                    ConfigSpinBox {
                        id: positionYSpin
                        Layout.fillWidth: true
                        enabled: !root.displayControlsLocked
                        text: "Y"
                        value: root.currentOutput?.position?.y ?? 0
                        from: -10000
                        to: 10000
                        stepSize: 10
                        onValueModified: value => {
                            if (!root.outputReady) return
                            root.applyAndPersistOutput("position", `${positionXSpin.value},${value}`)
                        }
                    }
                }
            }

            SettingsDivider { visible: root.currentOutput !== null }

            ContentSubsection {
                title: Translation.tr("Variable refresh rate (VRR)")
                tooltip: Translation.tr("Adaptive sync / FreeSync / G-Sync.")
                visible: root.currentOutput !== null

                StyledComboBox {
                    id: vrrCombo
                    Layout.fillWidth: true
                    enabled: !root.displayControlsLocked && root.vrrSupported
                    model: root.vrrSupported
                        ? root.effectiveVrrOptions
                        : [{ value: "off", displayName: Translation.tr("Not supported on this display") }]
                    textRole: "displayName"
                    onActivated: {
                        if (!root.outputReady || !root.vrrSupported || currentIndex < 0 || currentIndex >= model.length) return
                        root.applyAndPersistOutput("vrr", model[currentIndex].value)
                    }
                }
            }

            SettingsDivider { visible: root.currentOutput !== null }

            ConfigRow {
                uniform: true
                visible: root.currentOutput !== null

                SettingsSwitch {
                    id: outputFocusStartupSwitch
                    Layout.fillWidth: true
                    buttonIcon: "home"
                    text: Translation.tr("Focus at startup")
                    autoToggle: false
                    checked: Boolean(root.currentOutputExtra?.focus_at_startup ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady || !root.currentOutputName.length) return
                        root.setStudio(`output_extra.${root.currentOutputName}.focus-at-startup`, nextChecked ? "on" : "off")
                    }
                }

                SettingsSwitch {
                    id: outputOffSwitch
                    Layout.fillWidth: true
                    buttonIcon: "desktop_access_disabled"
                    text: Translation.tr("Disable output")
                    enabled: root.studioReady && root.canDisableCurrentOutput
                    autoToggle: false
                    checked: Boolean(root.currentOutputExtra?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady || !root.currentOutputName.length) return
                        if (nextChecked && !root.canDisableCurrentOutput) return
                        root.setStudio(`output_extra.${root.currentOutputName}.off`, nextChecked ? "on" : "off")
                    }
                    StyledToolTip {
                        text: root.canDisableCurrentOutput
                            ? Translation.tr("Disable this output in Niri configuration.")
                            : Translation.tr("Cannot disable the only active display.")
                    }
                }
            }

            Flow {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: root.currentOutput !== null
                spacing: 8

                Rectangle {
                    implicitWidth: connectorBadgeRow.implicitWidth + 16
                    implicitHeight: 28
                    radius: Appearance.rounding.full
                    color: root.currentOutputEnabled
                        ? Appearance.colors.colSecondaryContainer
                        : Appearance.colors.colErrorContainer

                    Row {
                        id: connectorBadgeRow
                        anchors.centerIn: parent
                        spacing: 5
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.currentOutputEnabled ? "check_circle" : "power_off"
                            iconSize: 14
                            color: root.currentOutputEnabled
                                ? Appearance.colors.colOnSecondaryContainer
                                : Appearance.colors.colOnErrorContainer
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: root.currentOutputConnectorLabel + " · "
                                + (root.currentOutputEnabled ? Translation.tr("Active") : Translation.tr("Off"))
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: root.currentOutputEnabled
                                ? Appearance.colors.colOnSecondaryContainer
                                : Appearance.colors.colOnErrorContainer
                        }
                    }
                }

                RippleButton {
                    visible: !root.currentOutputEnabled && CompositorService.isNiri
                    enabled: !DisplayMode.applying
                    implicitWidth: Math.max(106, wakeOutRow.implicitWidth + 18)
                    implicitHeight: 28
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    colRipple: Appearance.colors.colPrimaryActive
                    onClicked: {
                        if (Boolean(root.currentOutputExtra?.off ?? false) && root.studioReady && root.currentOutputName.length)
                            root.setStudio(`output_extra.${root.currentOutputName}.off`, "off")
                        DisplayMode.wakeOutput(root.currentOutputName)
                    }

                    contentItem: Item {
                        Row {
                            id: wakeOutRow
                            anchors.centerIn: parent
                            spacing: 5
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "power_settings_new"
                                iconSize: 14
                                color: Appearance.colors.colOnPrimary
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Power on output")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnPrimary
                            }
                        }
                    }
                }

                RippleButton {
                    visible: CompositorService.isNiri && root.currentPreferredMode.length > 0
                    enabled: !root.displayControlsLocked && !root._niriWriteBusy && root.currentOutputEnabled
                    implicitWidth: Math.max(132, resetPrefRow.implicitWidth + 18)
                    implicitHeight: 28
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colLayer2
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colRipple: Appearance.colors.colLayer2Active
                    onClicked: root.resetOutputToPreferred()

                    contentItem: Item {
                        Row {
                            id: resetPrefRow
                            anchors.centerIn: parent
                            spacing: 5
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "restart_alt"
                                iconSize: 14
                                color: Appearance.colors.colOnLayer2
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Reset to preferred")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnLayer2
                            }
                        }
                    }
                    StyledToolTip {
                        text: Translation.tr("Restore EDID preferred mode (%1), 1x scale, and normal rotation.").arg(root.currentPreferredMode)
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "displays"
        visible: true
        expanded: true
        icon: "settings_input_hdmi"
        title: Translation.tr("HDMI & Projection")

        SettingsGroup {
            DisplayProjectionCard {
                onRefreshOutputsRequested: {
                    root.loadOutputs()
                    root.loadStudio()
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "displays"
        visible: true
        expanded: true
        icon: "cast"
        title: Translation.tr("Wireless Display")

        SettingsGroup {
            WirelessDisplayCard {}
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "displays"
        visible: true
        expanded: true
        icon: "view_sidebar"
        title: Translation.tr("Bar, Sidebars & Shell Surfaces")

    SettingsGroup {
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            RippleButtonWithIcon {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 34
                materialIcon: "filter_1"
                mainText: Translation.tr("Primary only")
                onClicked: root.setAllShellSurfacesToPrimary()
            }

            RippleButtonWithIcon {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 34
                materialIcon: "select_all"
                mainText: Translation.tr("All outputs")
                onClicked: root.setAllShellSurfacesToAll()
            }
        }

        SettingsDivider {}

        Repeater {
            model: root.shellVisibilitySurfaces
            delegate: RowLayout {
                id: surfaceVisRow
                required property var modelData
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: surfaceVisRow.modelData.label
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colOnLayer1
                    elide: Text.ElideRight
                }

                Flow {
                    Layout.fillWidth: false
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    Layout.maximumWidth: Math.max(160, Math.round(parent.width * 0.65))
                    spacing: 6

                    RippleButton {
                        implicitHeight: 28
                        implicitWidth: Math.max(46, allSurfText.implicitWidth + 18)
                        buttonRadius: Appearance.rounding.full
                        colBackground: Appearance.colors.colLayer2
                        colBackgroundHover: Appearance.colors.colLayer2Hover
                        colBackgroundToggled: Appearance.colors.colPrimaryContainer
                        colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                        toggled: root.surfaceAllScreensEnabled(surfaceVisRow.modelData.path)
                        onClicked: root.setSurfaceAllScreens(surfaceVisRow.modelData.path)
                        contentItem: StyledText {
                            id: allSurfText
                            text: Translation.tr("All")
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: parent.toggled
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colOnLayer1
                        }
                    }

                    Repeater {
                        model: root.knownScreens
                        delegate: RippleButton {
                            required property string modelData
                            implicitHeight: 28
                            implicitWidth: Math.max(48, surfScreenText.implicitWidth + 18)
                            buttonRadius: Appearance.rounding.full
                            colBackground: Appearance.colors.colLayer2
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            colBackgroundToggled: Appearance.colors.colPrimaryContainer
                            colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                            toggled: !root.surfaceAllScreensEnabled(surfaceVisRow.modelData.path)
                                     && root.surfaceScreenEnabled(surfaceVisRow.modelData.path, modelData)
                            onClicked: root.toggleSurfaceScreen(surfaceVisRow.modelData.path, modelData)
                            contentItem: StyledText {
                                id: surfScreenText
                                text: modelData
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: parent.toggled
                                    ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                    : Appearance.colors.colOnLayer1
                            }
                        }
                    }
                }
            }
        }
    }
}

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "displays"
        visible: true
        expanded: true
        icon: "night_sight_auto"
        title: Translation.tr("Night Light & Eye Comfort")

    SettingsGroup {
        ConfigRow {
            uniform: true

            SettingsSwitch {
                Layout.fillWidth: true
                buttonIcon: "lightbulb"
                text: Translation.tr("Night Light")
                autoToggle: false
                checked: Hyprsunset.active
                onToggledByUser: nextChecked => {
                    if (nextChecked !== Hyprsunset.active)
                        Hyprsunset.toggle(nextChecked)
                }
            }

            SettingsSwitch {
                Layout.fillWidth: true
                buttonIcon: "schedule"
                text: Translation.tr("Auto schedule")
                autoToggle: false
                checked: Config.options?.light?.night?.automatic ?? true
                onToggledByUser: nextChecked => Config.setNestedValue("light.night.automatic", nextChecked)
            }
        }

        ContentSubsection {
            title: Translation.tr("Color temperature")

            SettingsPresetRow {
                id: nightTempSlider
                from: 1200
                to: 6500
                stepSize: 100
                matchTolerance: 40
                value: Config.options?.light?.night?.colorTemperature ?? 5000
                displayValue: Math.round(liveValue) + " K"
                presets: [
                    { label: "2700 K", value: 2700 },
                    { label: "3500 K", value: 3500 },
                    { label: "4500 K", value: 4500 },
                    { label: "5000 K", value: 5000 },
                    { label: "6500 K", value: 6500 }
                ]
                onMoved: nextVal => Config.setNestedValue("light.night.colorTemperature", Math.round(nextVal))
            }
        }

        SettingsDivider {}

        ConfigRow {
            uniform: true

            SettingsSwitch {
                Layout.fillWidth: true
                buttonIcon: "flash_off"
                text: Translation.tr("Anti-flashbang")
                autoToggle: false
                checked: Config.options?.light?.antiFlashbang?.enable ?? false
                onToggledByUser: nextChecked => Config.setNestedValue("light.antiFlashbang.enable", nextChecked)
            }

            SettingsSwitch {
                Layout.fillWidth: true
                buttonIcon: "dark_mode"
                text: Translation.tr("Dark mode only")
                autoToggle: false
                checked: Config.options?.light?.antiFlashbang?.darkOnly ?? true
                onToggledByUser: nextChecked => Config.setNestedValue("light.antiFlashbang.darkOnly", nextChecked)
            }
        }
    }
}

    Loader {
        id: windowsSectionLoader
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        active: root._windowsSectionLoaded || root.activeSection === "windows"
        visible: active && status === Loader.Ready && root.activeSection === "windows"
        Layout.preferredHeight: visible ? implicitHeight : 0
        Layout.maximumHeight: visible ? 16777215 : 0
        onLoaded: {
            if (typeof root.notifyCardEligibilityChanged === "function")
                root.notifyCardEligibilityChanged()
        }
        sourceComponent: Component {
            ColumnLayout {
                id: windowsSectionColumn
                width: windowsSectionLoader.width
                spacing: SettingsMaterialPreset.pageSpacing
                readonly property alias windowRulesEditor: windowRulesEditor
                readonly property alias layerRulesEditor: layerRulesEditor
                readonly property alias workspacesEditor: workspacesEditor
                readonly property alias envVarsEditor: envVarsEditor

                function resyncStudioControls() {
                    const g = root.studioGeneral ?? ({})
                    const le = root.studioLayoutExtra ?? ({})
                    const gd = root.studioGlobalDefaults ?? ({})
                    const ti = le.tab_indicator ?? ({})
                    const rw = g.recent_windows ?? ({})
                    const dcw = le.default_column_width ?? ({ mode: "proportion", value: 0.5 })

                    if (typeof screenshotPathField !== "undefined" && !screenshotPathField.activeFocus) {
                        const nextPath = String(g.screenshot_path ?? "")
                        root.draftScreenshotPath = nextPath
                        if (screenshotPathField.text !== nextPath)
                            screenshotPathField.text = nextPath
                    }
                    if (typeof globalOpenMaximizedCombo !== "undefined")
                        globalOpenMaximizedCombo.currentIndex = Math.max(0, root.choiceIndex(root.studioTriStateOptions, gd.open_maximized ?? "unset"))
                    if (typeof globalOpenFocusedCombo !== "undefined")
                        globalOpenFocusedCombo.currentIndex = Math.max(0, root.choiceIndex(root.studioTriStateOptions, gd.open_focused ?? "unset"))
                    if (typeof globalOpenFloatingCombo !== "undefined")
                        globalOpenFloatingCombo.currentIndex = Math.max(0, root.choiceIndex(root.studioTriStateOptions, gd.open_floating ?? "unset"))
                    if (typeof defaultColWidthModeCombo !== "undefined")
                        defaultColWidthModeCombo.currentIndex = Math.max(0, root.choiceIndex(root.defaultColumnWidthModeOptions, dcw.mode ?? "proportion"))
                    if (typeof defaultColWidthPropSpin !== "undefined")
                        defaultColWidthPropSpin.value = dcw.mode === "proportion" ? Math.round(Number(dcw.value ?? 0.5) * 100) : 50
                    if (typeof defaultColWidthFixedSpin !== "undefined")
                        defaultColWidthFixedSpin.value = dcw.mode === "fixed" ? Math.round(Number(dcw.value ?? 960)) : 960
                    if (typeof tabIndicatorPositionCombo !== "undefined")
                        tabIndicatorPositionCombo.currentIndex = Math.max(0, root.choiceIndex(root.tabPositionOptions, ti.position ?? "left"))
                    if (typeof tabIndicatorWidthSpin !== "undefined")
                        tabIndicatorWidthSpin.value = Number(ti.width ?? 4)
                    if (typeof tabIndicatorGapSpin !== "undefined")
                        tabIndicatorGapSpin.value = Number(ti.gap ?? 4)
                    if (typeof tabIndicatorRadiusSpin !== "undefined")
                        tabIndicatorRadiusSpin.value = Number(ti.corner_radius ?? 0)
                    if (typeof recentWinOpenDelaySpin !== "undefined")
                        recentWinOpenDelaySpin.value = Number(rw.open_delay_ms ?? 150)
                    if (typeof recentWinDebounceSpin !== "undefined")
                        recentWinDebounceSpin.value = Number(rw.debounce_ms ?? 750)
                    if (typeof recentWinMaxHeightSpin !== "undefined")
                        recentWinMaxHeightSpin.value = Number(rw.max_height ?? 520)
                    if (typeof recentWinMaxScaleSpin !== "undefined")
                        recentWinMaxScaleSpin.value = Math.round(Number(rw.max_scale ?? 0.55) * 100)
                }

                function resyncAnimationsControls() {
                    if (typeof animationsEnabledSwitch !== "undefined")
                        animationsEnabledSwitch.checked = Qt.binding(() => root.animationsData?.enabled ?? true)
                    if (typeof animWorkspaceSwitch !== "undefined")
                        animWorkspaceSwitch.checked = Qt.binding(() => !(root.animationsData?.types?.["workspace-switch"]?.off ?? false))
                    if (typeof animOverviewSwitch !== "undefined")
                        animOverviewSwitch.checked = Qt.binding(() => !(root.animationsData?.types?.["overview-open-close"]?.off ?? false))
                    if (typeof animWindowOpenSwitch !== "undefined")
                        animWindowOpenSwitch.checked = Qt.binding(() => !(root.animationsData?.types?.["window-open"]?.off ?? false))
                    if (typeof animWindowCloseSwitch !== "undefined")
                        animWindowCloseSwitch.checked = Qt.binding(() => !(root.animationsData?.types?.["window-close"]?.off ?? false))
                    if (typeof animHorizontalScrollSwitch !== "undefined")
                        animHorizontalScrollSwitch.checked = Qt.binding(() => !(root.animationsData?.types?.["horizontal-view-movement"]?.off ?? false))
                    if (typeof animWindowResizeSwitch !== "undefined")
                        animWindowResizeSwitch.checked = Qt.binding(() => !(root.animationsData?.types?.["window-resize"]?.off ?? false))
                }

                function resyncWindowRulesControls() {
                    if (typeof clipToGeometrySwitch !== "undefined")
                        clipToGeometrySwitch.checked = Qt.binding(() => root.windowRulesData?.clip_to_geometry ?? true)
                }

                function resyncLayoutControls() {
                    const ld = root.layoutData ?? {}
                    if (typeof layoutGapsSpin !== "undefined")
                        layoutGapsSpin.value = ld.gaps ?? 25
                    if (typeof alwaysCenterSingleColumnSwitch !== "undefined")
                        alwaysCenterSingleColumnSwitch.checked = Qt.binding(() => root.layoutData?.always_center_single_column ?? false)
                    if (typeof emptyWorkspaceAboveFirstSwitch !== "undefined")
                        emptyWorkspaceAboveFirstSwitch.checked = Qt.binding(() => root.layoutData?.empty_workspace_above_first ?? false)
                    if (typeof defaultColumnDisplayCombo !== "undefined")
                        defaultColumnDisplayCombo.currentIndex = Math.max(0, root.choiceIndex(root.defaultColumnDisplayOptions, ld.default_column_display ?? "normal"))
                    if (typeof borderEnabledSwitch !== "undefined")
                        borderEnabledSwitch.checked = Qt.binding(() => root.layoutData?.border?.enabled ?? false)
                    if (typeof borderWidthSpin !== "undefined")
                        borderWidthSpin.value = ld.border?.width ?? 4
                    if (typeof focusRingEnabledSwitch !== "undefined")
                        focusRingEnabledSwitch.checked = Qt.binding(() => root.layoutData?.focus_ring?.enabled ?? false)
                    if (typeof focusRingWidthSpin !== "undefined")
                        focusRingWidthSpin.value = ld.focus_ring?.width ?? 1
                    if (typeof shadowEnabledSwitch !== "undefined")
                        shadowEnabledSwitch.checked = Qt.binding(() => root.layoutData?.shadow?.enabled ?? true)
                    if (typeof shadowSoftnessSpin !== "undefined")
                        shadowSoftnessSpin.value = ld.shadow?.softness ?? 30
                    if (typeof shadowSpreadSpin !== "undefined")
                        shadowSpreadSpin.value = ld.shadow?.spread ?? 5
                    if (typeof shadowOffsetXSpin !== "undefined")
                        shadowOffsetXSpin.value = ld.shadow?.offset_x ?? 0
                    if (typeof shadowOffsetYSpin !== "undefined")
                        shadowOffsetYSpin.value = ld.shadow?.offset_y ?? 5
                    if (typeof strutLeftSpin !== "undefined")
                        strutLeftSpin.value = ld.struts?.left ?? 0
                    if (typeof strutRightSpin !== "undefined")
                        strutRightSpin.value = ld.struts?.right ?? 0
                    if (typeof strutTopSpin !== "undefined")
                        strutTopSpin.value = ld.struts?.top ?? 0
                    if (typeof strutBottomSpin !== "undefined")
                        strutBottomSpin.value = ld.struts?.bottom ?? 0
                    if (typeof overviewZoomSpin !== "undefined")
                        overviewZoomSpin.value = Math.round((ld.overview_zoom ?? 0.75) * 100)
                }

                Component.onCompleted: {
                    resyncStudioControls()
                    resyncAnimationsControls()
                    resyncWindowRulesControls()
                    resyncLayoutControls()
                }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "rounded_corner"
        title: Translation.tr("Window Rules")

    SettingsGroup {
            id: rulesFields
            fieldColumns: width >= 700 * Appearance.fontSizeScale ? 2 : 1
        ContentSubsection {
            title: Translation.tr("Corner radius")
            tooltip: Translation.tr("Rounding applied to window corners (0 = square)")

            SettingsPresetRow {
                id: cornerRadiusSlider
                from: 0
                to: 32
                stepSize: 1
                matchTolerance: 0.4
                asyncCommit: true
                syncRevision: root.configSyncRevision
                value: root.windowRulesData?.corner_radius ?? 16
                displayValue: Math.round(liveValue) + " px"
                presets: [
                    { label: "0 px", value: 0 },
                    { label: "8 px", value: 8 },
                    { label: "12 px", value: 12 },
                    { label: "16 px", value: 16 },
                    { label: "24 px", value: 24 }
                ]
                onMoved: nextVal => {
                    if (!root.windowRulesReady) return
                    root.setConfig("window-rules", "corner-radius", String(Math.round(nextVal)))
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Inactive window opacity")
            tooltip: Translation.tr("Transparency of unfocused windows (1.0 = fully opaque)")

            SettingsPresetRow {
                id: inactiveOpacitySlider
                from: 0
                to: 100
                stepSize: 5
                matchTolerance: 1
                asyncCommit: true
                syncRevision: root.configSyncRevision
                value: Math.round((root.windowRulesData?.inactive_opacity ?? 0.9) * 100)
                displayValue: Math.round(liveValue) + "%"
                presets: [
                    { label: "75%", value: 75 },
                    { label: "85%", value: 85 },
                    { label: "90%", value: 90 },
                    { label: "95%", value: 95 },
                    { label: "100%", value: 100 }
                ]
                onMoved: nextVal => {
                    if (!root.windowRulesReady) return
                    root.setConfig("window-rules", "inactive-opacity", (nextVal / 100.0).toFixed(2))
                }
            }
        }

        SettingsSwitch {
            id: clipToGeometrySwitch
            Layout.columnSpan: rulesFields.activeColumns
            Layout.fillWidth: true
            buttonIcon: "crop"
            text: Translation.tr("Clip rounded geometry")
            autoToggle: false
            checked: root.windowRulesData?.clip_to_geometry ?? true
            onToggledByUser: nextChecked => {
                if (!root.windowRulesReady) return
                root.setConfig("window-rules", "clip-to-geometry", nextChecked ? "true" : "false")
            }
        }

        SettingsDivider { Layout.columnSpan: rulesFields.activeColumns }

        ContentSubsection {
            Layout.columnSpan: rulesFields.activeColumns
            title: Translation.tr("Default new window behavior")
            tooltip: Translation.tr("Global defaults applied to newly opened windows unless overridden by an app rule.")

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 540 * Appearance.fontSizeScale ? 3 : 1
                columnSpacing: 10
                rowSpacing: 8

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open maximized")

                    StyledComboBox {
                        id: globalOpenMaximizedCombo
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.studioTriStateOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.studioGlobalDefaults?.open_maximized ?? "unset"))
                        onActivated: index => {
                            if (!root.studioReady || index < 0 || index >= model.length) return
                            root.setStudio("global_window_defaults.open-maximized", model[index].value)
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open focused")

                    StyledComboBox {
                        id: globalOpenFocusedCombo
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.studioTriStateOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.studioGlobalDefaults?.open_focused ?? "unset"))
                        onActivated: index => {
                            if (!root.studioReady || index < 0 || index >= model.length) return
                            root.setStudio("global_window_defaults.open-focused", model[index].value)
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open floating")

                    StyledComboBox {
                        id: globalOpenFloatingCombo
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.studioTriStateOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.studioGlobalDefaults?.open_floating ?? "unset"))
                        onActivated: index => {
                            if (!root.studioReady || index < 0 || index >= model.length) return
                            root.setStudio("global_window_defaults.open-floating", model[index].value)
                        }
                    }
                }
            }
        }
    }
}

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "rule"
        title: Translation.tr("App Window Rules")

        SettingsGroup {
            NiriWindowRulesEditor {
                id: windowRulesEditor
                rules: root.studioAppWindowRules
                workspaces: root.studioWorkspaces
                outputNames: root.knownScreens
                runningWindows: root.runningWindows
                busy: root.studioBusy
                onSaveRuleRequested: payload => root.saveWindowRule(payload)
                onToggleRuleRequested: (fileRel, ruleIndex) => root.toggleWindowRule(fileRel, ruleIndex)
                onDeleteRuleRequested: (fileRel, ruleIndex) => root.deleteWindowRule(fileRel, ruleIndex)
                onRefreshRunningWindowsRequested: root.loadRunningWindows()
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "workspaces"
        title: Translation.tr("Named Workspaces")

        SettingsGroup {
            NiriWorkspacesEditor {
                id: workspacesEditor
                workspaces: root.studioWorkspaces
                outputNames: root.knownScreens
                busy: root.studioBusy
                onSaveWorkspaceRequested: payload => root.saveWorkspace(payload)
                onDeleteWorkspaceRequested: (fileRel, wsIndex) => root.deleteWorkspace(fileRel, wsIndex)
                onMoveWorkspaceRequested: (fileRel, wsIndex, delta) => root.moveWorkspace(fileRel, wsIndex, delta)
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "animation"
        title: Translation.tr("Motion & Animations")

        SettingsGroup {
            id: motionFields
            fieldColumns: 1
            Rectangle {
                id: motionPreviewStage
                Layout.alignment: Qt.AlignTop
                objectName: "niriMotionPreviewStage"
                Layout.fillWidth: true
                implicitHeight: 84
                radius: SettingsMaterialPreset.groupRadius
                color: SettingsMaterialPreset.controlSurface
                border.width: 0
                clip: true

                property bool previewShifted: false
                readonly property int previewDurationMs: Math.max(80, Math.round(280 * Math.max(0.5, (slowdownSlider.liveValue / 100.0))))

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 12
                    spacing: 14

                    Item {
                        Layout.fillWidth: true
                        implicitHeight: 68

                        Rectangle {
                            width: 112
                            height: 54
                            anchors.verticalCenter: parent.verticalCenter
                            x: motionPreviewStage.previewShifted
                                ? Math.max(0, parent.width - width - 8)
                                : 8
                            radius: Math.min(18, Math.max(4, Math.round(cornerRadiusSlider.liveValue)))
                            color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.84)
                            border.width: 2
                            border.color: Appearance.colors.colPrimary

                            Behavior on x {
                                enabled: animationsEnabledSwitch.checked
                                NumberAnimation {
                                    duration: motionPreviewStage.previewDurationMs
                                    easing.type: Easing.OutCubic
                                }
                            }

                            RowLayout {
                                anchors.centerIn: parent
                                spacing: 6

                                MaterialSymbol {
                                    text: "motion_mode"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colPrimary
                                }

                                StyledText {
                                    text: (slowdownSlider.liveValue / 100.0).toFixed(2) + "×"
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.family: Appearance.font.family.monospace
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                        }
                    }

                    RippleButtonWithIcon {
                        implicitHeight: 34
                        materialIcon: "play_arrow"
                        mainText: Translation.tr("Preview motion")
                        onClicked: motionPreviewStage.previewShifted = !motionPreviewStage.previewShifted
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: width >= 430 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 12
                rowSpacing: 6

                SettingsSwitch {
                    id: animationsEnabledSwitch
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "animation"
                    text: Translation.tr("Compositor animations")
                    autoToggle: false
                    checked: root.animationsData?.enabled ?? true
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "enabled", nextChecked)
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "sports_esports"
                    text: Translation.tr("Skip in GameMode")
                    autoToggle: false
                    checked: Config.options?.gameMode?.disableNiriAnimations ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.disableNiriAnimations", nextChecked)
                }
            }

        ContentSubsection {
            title: Translation.tr("Global animation slowdown")
            tooltip: Translation.tr("1.0 is normal speed. Higher values make every animation slower.")

            SettingsPresetRow {
                id: slowdownSlider
                from: 50
                to: 500
                stepSize: 10
                matchTolerance: 3
                asyncCommit: true
                syncRevision: root.configSyncRevision
                value: Math.round((root.animationsData?.slowdown ?? 1.0) * 100)
                displayValue: (liveValue / 100.0).toFixed(2) + "×"
                presets: [
                    { label: "0.5×", value: 50 },
                    { label: "0.8×", value: 80 },
                    { label: "1.0×", value: 100 },
                    { label: "1.5×", value: 150 },
                    { label: "2.0×", value: 200 }
                ]
                onMoved: nextVal => {
                    if (!root.animationsReady) return
                    root.setConfig("animations", "slowdown", (nextVal / 100.0).toFixed(2))
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Window open & close style")
            tooltip: Translation.tr("Morph windows into Abyss droplets rising from and falling into the bottom screen edge.")

            ConfigSelectionArray {
                id: windowTransitionArray
                objectName: "niriWindowTransitionArray"
                enabled: animationsEnabledSwitch.checked
                fillWidthSegments: true
                currentValue: {
                    if (NiriService.powerSaverFadeOverrideActive) {
                        const saved = String(Persistent.states?.niri?.savedWindowTransition ?? "")
                        if (saved === "abyss-liquid" || saved === "standard")
                            return saved
                    }
                    return String(root.animationsData?.window_transition ?? "standard")
                }
                options: root.windowTransitionOptions
                onSelected: newValue => {
                    if (!root.animationsReady || newValue === "custom" || newValue === currentValue) return
                    if (NiriService.recordManualWindowTransitionPreference(newValue))
                        return
                    root.setConfig("animations", "window-transition", newValue)
                }
            }
        }

        ContentSubsection {
            title: Translation.tr("Animation events")

            ConfigRow {
                uniform: true
                enabled: animationsEnabledSwitch.checked

                SettingsSwitch {
                    id: animWorkspaceSwitch
                    Layout.fillWidth: true
                    buttonIcon: "swap_vert"
                    text: Translation.tr("Workspace switch")
                    autoToggle: false
                    checked: !(root.animationsData?.types?.["workspace-switch"]?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "workspace-switch.enabled", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: animOverviewSwitch
                    Layout.fillWidth: true
                    buttonIcon: "grid_view"
                    text: Translation.tr("Overview")
                    autoToggle: false
                    checked: !(root.animationsData?.types?.["overview-open-close"]?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "overview-open-close.enabled", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true
                enabled: animationsEnabledSwitch.checked

                SettingsSwitch {
                    id: animWindowOpenSwitch
                    Layout.fillWidth: true
                    buttonIcon: "open_in_full"
                    text: Translation.tr("Window open")
                    autoToggle: false
                    checked: !(root.animationsData?.types?.["window-open"]?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "window-open.enabled", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: animWindowCloseSwitch
                    Layout.fillWidth: true
                    buttonIcon: "close_fullscreen"
                    text: Translation.tr("Window close")
                    autoToggle: false
                    checked: !(root.animationsData?.types?.["window-close"]?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "window-close.enabled", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true
                enabled: animationsEnabledSwitch.checked

                SettingsSwitch {
                    id: animHorizontalScrollSwitch
                    Layout.fillWidth: true
                    buttonIcon: "swap_horiz"
                    text: Translation.tr("Horizontal scroll")
                    autoToggle: false
                    checked: !(root.animationsData?.types?.["horizontal-view-movement"]?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "horizontal-view-movement.enabled", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: animWindowResizeSwitch
                    Layout.fillWidth: true
                    buttonIcon: "aspect_ratio"
                    text: Translation.tr("Window resize")
                    autoToggle: false
                    checked: !(root.animationsData?.types?.["window-resize"]?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.animationsReady) return
                        root.setBooleanConfig("animations", "window-resize.enabled", nextChecked)
                    }
                }
            }
        }
    }
}

    // =====================
    // WINDOW CHROME & STRUTS (LEFT COLUMN)
    // =====================
    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "web_asset"
        title: Translation.tr("Window Chrome & Struts")

        SettingsGroup {
            ContentSubsection {
                title: Translation.tr("Outer workspace struts (px)")
                tooltip: Translation.tr("Extra reserved margins at screen edges.")

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        id: strutLeftSpin
                        text: Translation.tr("Left")
                        value: root.layoutData?.struts?.left ?? 0
                        from: 0
                        to: 128
                        stepSize: 2
                        onValueModified: value => {
                            if (!root.layoutReady) return
                            root.setConfig("layout", "struts.left", value)
                        }
                    }

                    ConfigSpinBox {
                        id: strutRightSpin
                        text: Translation.tr("Right")
                        value: root.layoutData?.struts?.right ?? 0
                        from: 0
                        to: 128
                        stepSize: 2
                        onValueModified: value => {
                            if (!root.layoutReady) return
                            root.setConfig("layout", "struts.right", value)
                        }
                    }
                }

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        id: strutTopSpin
                        text: Translation.tr("Top")
                        value: root.layoutData?.struts?.top ?? 0
                        from: 0
                        to: 128
                        stepSize: 2
                        onValueModified: value => {
                            if (!root.layoutReady) return
                            root.setConfig("layout", "struts.top", value)
                        }
                    }

                    ConfigSpinBox {
                        id: strutBottomSpin
                        text: Translation.tr("Bottom")
                        value: root.layoutData?.struts?.bottom ?? 0
                        from: 0
                        to: 128
                        stepSize: 2
                        onValueModified: value => {
                            if (!root.layoutReady) return
                            root.setConfig("layout", "struts.bottom", value)
                        }
                    }
                }
            }

            SettingsDivider {}

            SettingsSwitch {
                objectName: "niriAltTabMostRecentFirstSwitch"
                Layout.fillWidth: true
                buttonIcon: "history"
                text: Translation.tr("Alt-Tab most recent first")
                autoToggle: false
                checked: Config.options?.altSwitcher?.useMostRecentFirst ?? true
                onToggledByUser: nextChecked => Config.setNestedValue("altSwitcher.useMostRecentFirst", nextChecked)
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Niri recent windows switcher")
                tooltip: Translation.tr("Timing and preview size for Niri's native recent-windows overlay.")

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        id: recentWinOpenDelaySpin
                        text: Translation.tr("Open delay (ms)")
                        value: Number(root.studioGeneral?.recent_windows?.open_delay_ms ?? 150)
                        from: 0
                        to: 1000
                        stepSize: 25
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("general.recent-windows.open-delay-ms", value)
                        }
                    }

                    ConfigSpinBox {
                        id: recentWinDebounceSpin
                        text: Translation.tr("Debounce (ms)")
                        value: Number(root.studioGeneral?.recent_windows?.debounce_ms ?? 750)
                        from: 0
                        to: 3000
                        stepSize: 50
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("general.recent-windows.debounce-ms", value)
                        }
                    }
                }

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        id: recentWinMaxHeightSpin
                        text: Translation.tr("Max preview height (px)")
                        value: Number(root.studioGeneral?.recent_windows?.max_height ?? 520)
                        from: 160
                        to: 1200
                        stepSize: 20
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("general.recent-windows.max-height", value)
                        }
                    }

                    ConfigSpinBox {
                        id: recentWinMaxScaleSpin
                        text: Translation.tr("Max preview scale (%)")
                        value: Math.round(Number(root.studioGeneral?.recent_windows?.max_scale ?? 0.55) * 100)
                        from: 20
                        to: 100
                        stepSize: 5
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("general.recent-windows.max-scale", (value / 100.0).toFixed(2))
                        }
                    }
                }
            }
        }
    }

    // =====================
    // LAYOUT SECTION
    // =====================
    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "grid_view"
        title: Translation.tr("Tiling & Columns")

        SettingsGroup {
            ConfigRow {
                uniform: true
                ConfigSpinBox {
                    id: layoutGapsSpin
                    text: Translation.tr("Window gap (px)")
                    value: root.layoutData?.gaps ?? 25
                    from: 0
                    to: 64
                    stepSize: 1
                    onValueModified: value => {
                        if (!root.layoutReady) return
                        root.setConfig("layout", "gaps", value)
                    }
                }

                ConfigSpinBox {
                    id: overviewZoomSpin
                    text: Translation.tr("Overview zoom")
                    value: Math.round((root.layoutData?.overview_zoom ?? 0.75) * 100)
                    from: 30
                    to: 100
                    stepSize: 5
                    onValueModified: value => {
                        if (!root.layoutReady) return
                        root.setConfig("layout", "overview.zoom", (value / 100.0).toFixed(2))
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Focus behavior")
                tooltip: Translation.tr("When to center the focused column on screen")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: root.layoutData?.center_focused ?? "never"
                    options: [
                        { displayName: Translation.tr("Never"), icon: "align_horizontal_left", value: "never" },
                        { displayName: Translation.tr("On overflow"), icon: "align_horizontal_center", value: "on-overflow" },
                        { displayName: Translation.tr("Always"), icon: "center_focus_strong", value: "always" }
                    ]
                    onSelected: newValue => {
                        if (!root.layoutReady || newValue === currentValue) return
                        root.setConfig("layout", "center-focused-column", newValue)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: alwaysCenterSingleColumnSwitch
                    Layout.fillWidth: true
                    buttonIcon: "center_focus_strong"
                    text: Translation.tr("Center single column")
                    autoToggle: false
                    checked: root.layoutData?.always_center_single_column ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.layoutReady) return
                        root.setBooleanConfig("layout", "always-center-single-column", nextChecked)
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "fullscreen"
                    text: Translation.tr("Auto-expand single")
                    autoToggle: false
                    checked: Config.options?.compositor?.autoExpandSingleTilingWindow ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("compositor.autoExpandSingleTilingWindow", nextChecked)
                }
            }

            SettingsSwitch {
                id: emptyWorkspaceAboveFirstSwitch
                Layout.fillWidth: true
                buttonIcon: "vertical_align_top"
                text: Translation.tr("Empty space above first")
                autoToggle: false
                checked: root.layoutData?.empty_workspace_above_first ?? false
                onToggledByUser: nextChecked => {
                    if (!root.layoutReady) return
                    root.setBooleanConfig("layout", "empty-workspace-above-first", nextChecked)
                }
            }

            ContentSubsection {
                title: Translation.tr("Default column display")

                StyledComboBox {
                    id: defaultColumnDisplayCombo
                    Layout.fillWidth: true
                    model: root.defaultColumnDisplayOptions
                    textRole: "displayName"
                    currentIndex: root.choiceIndex(model, root.layoutData?.default_column_display ?? "normal")
                    onActivated: {
                        if (!root.layoutReady || currentIndex < 0 || currentIndex >= model.length) return
                        root.setConfig("layout", "default-column-display", model[currentIndex].value)
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Default column width")
                tooltip: Translation.tr("Initial width assigned to newly opened columns.")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                    columnSpacing: 10
                    rowSpacing: 8

                    StyledComboBox {
                        id: defaultColWidthModeCombo
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.defaultColumnWidthModeOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.studioLayoutExtra?.default_column_width?.mode ?? "proportion"))
                        onActivated: index => {
                            if (!root.studioReady || index < 0 || index >= model.length) return
                            const m = model[index].value
                            if (m === "auto")
                                root.setStudio("layout_extra.default-column-width", "auto")
                            else if (m === "proportion")
                                root.setStudio("layout_extra.default-column-width", `proportion:${(defaultColWidthPropSpin.value / 100.0).toFixed(2)}`)
                            else if (m === "fixed")
                                root.setStudio("layout_extra.default-column-width", `fixed:${defaultColWidthFixedSpin.value}`)
                        }
                    }

                    ConfigSpinBox {
                        id: defaultColWidthPropSpin
                        visible: (root.studioLayoutExtra?.default_column_width?.mode ?? "proportion") === "proportion"
                        Layout.fillWidth: true
                        text: Translation.tr("Width (%)")
                        value: (root.studioLayoutExtra?.default_column_width?.mode ?? "proportion") === "proportion"
                            ? Math.round(Number(root.studioLayoutExtra?.default_column_width?.value ?? 0.5) * 100)
                            : 50
                        from: 10
                        to: 100
                        stepSize: 5
                        onValueModified: value => {
                            if (!root.studioReady || (root.studioLayoutExtra?.default_column_width?.mode ?? "proportion") !== "proportion") return
                            root.setStudio("layout_extra.default-column-width", `proportion:${(value / 100.0).toFixed(2)}`)
                        }
                    }

                    ConfigSpinBox {
                        id: defaultColWidthFixedSpin
                        visible: (root.studioLayoutExtra?.default_column_width?.mode ?? "proportion") === "fixed"
                        Layout.fillWidth: true
                        text: Translation.tr("Width (px)")
                        value: (root.studioLayoutExtra?.default_column_width?.mode ?? "proportion") === "fixed"
                            ? Math.round(Number(root.studioLayoutExtra?.default_column_width?.value ?? 960))
                            : 960
                        from: 200
                        to: 3840
                        stepSize: 40
                        onValueModified: value => {
                            if (!root.studioReady || (root.studioLayoutExtra?.default_column_width?.mode ?? "proportion") !== "fixed") return
                            root.setStudio("layout_extra.default-column-width", `fixed:${value}`)
                        }
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Preset column widths (Mod+R)")
                tooltip: Translation.tr("Sizes cycled when pressing Mod+R.")

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: root.studioLayoutExtra?.preset_column_widths ?? []
                        delegate: Rectangle {
                            id: presetChip
                            required property var modelData
                            required property int index
                            readonly property string labelText: modelData.mode === "fixed"
                                ? `${Math.round(Number(modelData.value ?? 800))} px`
                                : `${Math.round(Number(modelData.value ?? 0.5) * 100)}%`
                            implicitHeight: 28
                            implicitWidth: presetChipRow.implicitWidth + 14
                            radius: Appearance.rounding.full
                            color: SettingsMaterialPreset.controlSurface
                            border.width: 0

                            Row {
                                id: presetChipRow
                                anchors.centerIn: parent
                                spacing: 4

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: presetChip.labelText
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: SettingsMaterialPreset.textColor
                                }

                                RippleButton {
                                    visible: (root.studioLayoutExtra?.preset_column_widths?.length ?? 0) > 1
                                    anchors.verticalCenter: parent.verticalCenter
                                    implicitWidth: 18
                                    implicitHeight: 18
                                    buttonRadius: 9
                                    enabled: !root.studioBusy
                                    colBackground: "transparent"
                                    colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.82)
                                    onClicked: root.removePresetColumnWidth(presetChip.index)
                                    contentItem: MaterialSymbol {
                                        horizontalAlignment: Text.AlignHCenter
                                        verticalAlignment: Text.AlignVCenter
                                        text: "close"
                                        iconSize: 13
                                        color: SettingsMaterialPreset.secondaryTextColor
                                    }
                                    StyledToolTip {
                                        text: Translation.tr("Remove preset")
                                    }
                                }
                            }
                        }
                    }
                }

                Flow {
                    Layout.fillWidth: true
                    spacing: 6

                    Repeater {
                        model: [
                            { label: "+25%", mode: "proportion", value: 0.25 },
                            { label: "+33%", mode: "proportion", value: 0.33333 },
                            { label: "+50%", mode: "proportion", value: 0.5 },
                            { label: "+67%", mode: "proportion", value: 0.66667 },
                            { label: "+75%", mode: "proportion", value: 0.75 },
                            { label: "+100%", mode: "proportion", value: 1.0 },
                            { label: "+960 px", mode: "fixed", value: 960 },
                            { label: "+1280 px", mode: "fixed", value: 1280 }
                        ]
                        delegate: RippleButton {
                            required property var modelData
                            implicitHeight: 26
                            implicitWidth: addPresetTxt.implicitWidth + 14
                            buttonRadius: Appearance.rounding.full
                            enabled: !root.studioBusy
                            colBackground: Appearance.colors.colLayer2
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            onClicked: root.addPresetColumnWidth(modelData.mode, modelData.value)
                            contentItem: StyledText {
                                id: addPresetTxt
                                text: modelData.label
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: SettingsMaterialPreset.textColor
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                            }
                        }
                    }
                }
            }

            SettingsSwitch {
                id: overviewWorkspaceShadowSwitch
                Layout.fillWidth: true
                buttonIcon: "shadow"
                text: Translation.tr("Overview workspace shadow")
                autoToggle: false
                checked: root.studioGeneral?.overview_workspace_shadow ?? true
                onToggledByUser: nextChecked => {
                    if (!root.studioReady) return
                    root.setStudio("general.overview.workspace-shadow", nextChecked ? "on" : "off")
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Tab indicator")
                tooltip: Translation.tr("Visual strip showing tabs inside tabbed columns.")

                SettingsSwitch {
                    id: tabIndicatorEnabledSwitch
                    Layout.fillWidth: true
                    buttonIcon: "tab"
                    text: Translation.tr("Show tab indicator")
                    autoToggle: false
                    checked: root.studioLayoutExtra?.tab_indicator?.enabled ?? true
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        root.setStudio("layout_extra.tab-indicator.enabled", nextChecked ? "on" : "off")
                    }
                }

                ConfigRow {
                    uniform: true
                    enabled: tabIndicatorEnabledSwitch.checked

                    SettingsSwitch {
                        id: tabIndicatorHideSingleSwitch
                        Layout.fillWidth: true
                        buttonIcon: "visibility_off"
                        text: Translation.tr("Hide on single tab")
                        autoToggle: false
                        checked: root.studioLayoutExtra?.tab_indicator?.hide_when_single_tab ?? false
                        onToggledByUser: nextChecked => {
                            if (!root.studioReady) return
                            root.setStudio("layout_extra.tab-indicator.hide-when-single-tab", nextChecked ? "on" : "off")
                        }
                    }

                    SettingsSwitch {
                        id: tabIndicatorPlaceWithinSwitch
                        Layout.fillWidth: true
                        buttonIcon: "view_column"
                        text: Translation.tr("Place within column")
                        autoToggle: false
                        checked: root.studioLayoutExtra?.tab_indicator?.place_within_column ?? false
                        onToggledByUser: nextChecked => {
                            if (!root.studioReady) return
                            root.setStudio("layout_extra.tab-indicator.place-within-column", nextChecked ? "on" : "off")
                        }
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    enabled: tabIndicatorEnabledSwitch.checked
                    columns: width >= 500 * Appearance.fontSizeScale ? 2 : 1
                    columnSpacing: 10
                    rowSpacing: 8

                    StyledComboBox {
                        id: tabIndicatorPositionCombo
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.tabPositionOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.studioLayoutExtra?.tab_indicator?.position ?? "left"))
                        onActivated: index => {
                            if (!root.studioReady || index < 0 || index >= model.length) return
                            root.setStudio("layout_extra.tab-indicator.position", model[index].value)
                        }
                    }

                    ConfigSpinBox {
                        id: tabIndicatorWidthSpin
                        Layout.fillWidth: true
                        text: Translation.tr("Width (px)")
                        value: Number(root.studioLayoutExtra?.tab_indicator?.width ?? 4)
                        from: 1
                        to: 24
                        stepSize: 1
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("layout_extra.tab-indicator.width", value)
                        }
                    }

                    ConfigSpinBox {
                        id: tabIndicatorGapSpin
                        Layout.fillWidth: true
                        text: Translation.tr("Gap (px)")
                        value: Number(root.studioLayoutExtra?.tab_indicator?.gap ?? 4)
                        from: -16
                        to: 32
                        stepSize: 1
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("layout_extra.tab-indicator.gap", value)
                        }
                    }

                    ConfigSpinBox {
                        id: tabIndicatorRadiusSpin
                        Layout.fillWidth: true
                        text: Translation.tr("Corner radius (px)")
                        value: Number(root.studioLayoutExtra?.tab_indicator?.corner_radius ?? 0)
                        from: 0
                        to: 16
                        stepSize: 1
                        onValueModified: value => {
                            if (!root.studioReady) return
                            root.setStudio("layout_extra.tab-indicator.corner-radius", value)
                        }
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "border_style"
        title: Translation.tr("Borders, Focus Ring & Shadow")

        SettingsGroup {
            SettingsSwitch {
                id: borderEnabledSwitch
                Layout.fillWidth: true
                buttonIcon: "border_style"
                text: Translation.tr("Enable window border")
                autoToggle: false
                checked: root.layoutData?.border?.enabled ?? false
                onToggledByUser: nextChecked => {
                    if (!root.layoutReady) return
                    root.setBooleanConfig("layout", "border.enabled", nextChecked)
                }
            }

            ConfigSpinBox {
                id: borderWidthSpin
                enabled: borderEnabledSwitch.checked
                text: Translation.tr("Border width (px)")
                value: root.layoutData?.border?.width ?? 4
                from: 1
                to: 8
                stepSize: 1
                onValueModified: value => {
                    if (!root.layoutReady) return
                    root.setConfig("layout", "border.width", value)
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: borderEnabledSwitch.checked
                columns: width >= 540 * Appearance.fontSizeScale ? 3 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 10
                rowSpacing: 8

                NiriColorChipRow {
                    label: Translation.tr("Active border")
                    dialogKey: "niri-border-active"
                    colorValue: String(root.studioLayoutExtra?.border?.active_color ?? "#707070")
                    onColorCommitted: hex => root.setStudio("layout_extra.border.active-color", hex)
                }

                NiriColorChipRow {
                    label: Translation.tr("Inactive border")
                    dialogKey: "niri-border-inactive"
                    colorValue: String(root.studioLayoutExtra?.border?.inactive_color ?? "#d0d0d0")
                    onColorCommitted: hex => root.setStudio("layout_extra.border.inactive-color", hex)
                }

                NiriColorChipRow {
                    label: Translation.tr("Urgent border")
                    dialogKey: "niri-border-urgent"
                    colorValue: String(root.studioLayoutExtra?.border?.urgent_color ?? "#cc4444")
                    onColorCommitted: hex => root.setStudio("layout_extra.border.urgent-color", hex)
                }
            }

            SettingsDivider {}

            SettingsSwitch {
                id: focusRingEnabledSwitch
                Layout.fillWidth: true
                buttonIcon: "radio_button_checked"
                text: Translation.tr("Enable focus ring")
                autoToggle: false
                checked: root.layoutData?.focus_ring?.enabled ?? false
                onToggledByUser: nextChecked => {
                    if (!root.layoutReady) return
                    root.setBooleanConfig("layout", "focus-ring.enabled", nextChecked)
                }
            }

            ConfigSpinBox {
                id: focusRingWidthSpin
                enabled: focusRingEnabledSwitch.checked
                text: Translation.tr("Focus ring width (px)")
                value: root.layoutData?.focus_ring?.width ?? 1
                from: 1
                to: 8
                stepSize: 1
                onValueModified: value => {
                    if (!root.layoutReady) return
                    root.setConfig("layout", "focus-ring.width", value)
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: focusRingEnabledSwitch.checked
                columns: width >= 540 * Appearance.fontSizeScale ? 3 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 10
                rowSpacing: 8

                NiriColorChipRow {
                    label: Translation.tr("Active focus ring")
                    dialogKey: "niri-ring-active"
                    colorValue: String(root.studioLayoutExtra?.focus_ring?.active_color ?? "#808080")
                    onColorCommitted: hex => root.setStudio("layout_extra.focus-ring.active-color", hex)
                }

                NiriColorChipRow {
                    label: Translation.tr("Inactive focus ring")
                    dialogKey: "niri-ring-inactive"
                    colorValue: String(root.studioLayoutExtra?.focus_ring?.inactive_color ?? "#505050")
                    onColorCommitted: hex => root.setStudio("layout_extra.focus-ring.inactive-color", hex)
                }

                NiriColorChipRow {
                    label: Translation.tr("Urgent focus ring")
                    dialogKey: "niri-ring-urgent"
                    colorValue: String(root.studioLayoutExtra?.focus_ring?.urgent_color ?? "#cc4444")
                    onColorCommitted: hex => root.setStudio("layout_extra.focus-ring.urgent-color", hex)
                }
            }

            SettingsDivider {}

            SettingsSwitch {
                id: shadowEnabledSwitch
                Layout.fillWidth: true
                buttonIcon: "shadow"
                text: Translation.tr("Window shadow")
                autoToggle: false
                checked: root.layoutData?.shadow?.enabled ?? true
                onToggledByUser: nextChecked => {
                    if (!root.layoutReady) return
                    root.setBooleanConfig("layout", "shadow.enabled", nextChecked)
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: shadowEnabledSwitch.checked
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 10
                rowSpacing: 8

                SettingsSwitch {
                    id: shadowDrawBehindSwitch
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "flip_to_back"
                    text: Translation.tr("Draw shadow behind window")
                    autoToggle: false
                    checked: Boolean(root.studioLayoutExtra?.shadow?.draw_behind_window ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        root.setStudio("layout_extra.shadow.draw-behind-window", nextChecked ? "true" : "false")
                    }
                }

                NiriColorChipRow {
                    label: Translation.tr("Shadow color")
                    dialogKey: "niri-shadow-color"
                    colorValue: String(root.studioLayoutExtra?.shadow?.color ?? "#0007")
                    onColorCommitted: hex => root.setStudio("layout_extra.shadow.color", hex)
                }
            }

            ConfigRow {
                uniform: true
                enabled: shadowEnabledSwitch.checked

                ConfigSpinBox {
                    id: shadowSoftnessSpin
                    text: Translation.tr("Softness")
                    value: root.layoutData?.shadow?.softness ?? 30
                    from: 0
                    to: 120
                    stepSize: 5
                    onValueModified: value => {
                        if (!root.layoutReady) return
                        root.setConfig("layout", "shadow.softness", value)
                    }
                }

                ConfigSpinBox {
                    id: shadowSpreadSpin
                    text: Translation.tr("Spread")
                    value: root.layoutData?.shadow?.spread ?? 5
                    from: 0
                    to: 40
                    stepSize: 1
                    onValueModified: value => {
                        if (!root.layoutReady) return
                        root.setConfig("layout", "shadow.spread", value)
                    }
                }
            }

            ConfigRow {
                uniform: true
                enabled: shadowEnabledSwitch.checked

                ConfigSpinBox {
                    id: shadowOffsetXSpin
                    text: Translation.tr("Offset X")
                    value: root.layoutData?.shadow?.offset_x ?? 0
                    from: -40
                    to: 40
                    stepSize: 1
                    onValueModified: value => {
                        if (!root.layoutReady) return
                        root.setConfig("layout", "shadow.offset", `${value},${shadowOffsetYSpin.value}`)
                    }
                }

                ConfigSpinBox {
                    id: shadowOffsetYSpin
                    text: Translation.tr("Offset Y")
                    value: root.layoutData?.shadow?.offset_y ?? 5
                    from: -40
                    to: 40
                    stepSize: 1
                    onValueModified: value => {
                        if (!root.layoutReady) return
                        root.setConfig("layout", "shadow.offset", `${shadowOffsetXSpin.value},${value}`)
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "layers"
        title: Translation.tr("Layer Rules")

        SettingsGroup {
            NiriLayerRulesEditor {
                id: layerRulesEditor
                layerRules: root.studioLayerRules
                busy: root.studioBusy
                onSaveLayerRuleRequested: payload => root.saveLayerRule(payload)
                onToggleLayerRuleRequested: (fileRel, ruleIndex) => root.toggleLayerRule(fileRel, ruleIndex)
                onDeleteLayerRuleRequested: (fileRel, ruleIndex) => root.deleteLayerRule(fileRel, ruleIndex)
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "tune"
        title: Translation.tr("Compositor Core & Config")

        SettingsGroup {
            // Validation & quick links banner
            Rectangle {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: coreStatusCol.implicitHeight + 20
                radius: 10
                color: (root.validationData?.valid ?? true)
                    ? SettingsMaterialPreset.controlSurface
                    : ColorUtils.transparentize(Appearance.colors.colError, 0.88)
                border.width: 0

                ColumnLayout {
                    id: coreStatusCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 10
                    }
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 8

                        MaterialSymbol {
                            text: (root.validationData?.valid ?? true) ? "verified" : "error"
                            iconSize: 18
                            color: (root.validationData?.valid ?? true)
                                ? Appearance.colors.colPrimary
                                : Appearance.colors.colError
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: (root.validationData?.valid ?? true)
                                    ? Translation.tr("Niri config valid (%1 file(s))").arg(root.studioData?.config_files?.length ?? 1)
                                    : Translation.tr("Niri config validation error")
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.DemiBold
                                color: (root.validationData?.valid ?? true)
                                    ? SettingsMaterialPreset.textColor
                                    : Appearance.colors.colError
                                elide: Text.ElideRight
                            }

                            StyledText {
                                visible: !(root.validationData?.valid ?? true) && String(root.validationData?.output ?? "").length > 0
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: root.stripAnsi(String(root.validationData?.output ?? ""))
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.family: Appearance.font.family.monospace
                                color: Appearance.colors.colError
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    Flow {
                        Layout.fillWidth: true
                        spacing: 6

                        RippleButtonWithIcon {
                            implicitHeight: 30
                            materialIcon: "check_circle"
                            mainText: Translation.tr("Validate config")
                            onClicked: root.loadValidation()
                        }

                        RippleButtonWithIcon {
                            implicitHeight: 30
                            materialIcon: "keyboard"
                            mainText: Translation.tr("Keybinds")
                            onClicked: SettingsPageRegistry.navigateToKey("keybinds", "")
                        }

                        RippleButtonWithIcon {
                            implicitHeight: 30
                            materialIcon: "rocket_launch"
                            mainText: Translation.tr("Startup apps")
                            onClicked: SettingsPageRegistry.navigateToKey("autostart", "")
                        }

                        RippleButtonWithIcon {
                            visible: root.niriConfigDir.length > 0
                            implicitHeight: 30
                            materialIcon: "folder_open"
                            mainText: Translation.tr("Config folder")
                            onClicked: root.openConfigFolderExternally()
                        }
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: preferNoCsdSwitch
                    Layout.fillWidth: true
                    buttonIcon: "web_asset_off"
                    text: Translation.tr("Prefer no titlebars (no CSD)")
                    autoToggle: false
                    checked: Boolean(root.studioGeneral?.prefer_no_csd ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        root.setStudio("general.prefer-no-csd", nextChecked ? "on" : "off")
                    }
                }

                SettingsSwitch {
                    id: disablePrimaryClipSwitch
                    Layout.fillWidth: true
                    buttonIcon: "content_paste_off"
                    text: Translation.tr("Disable middle-click paste")
                    autoToggle: false
                    checked: Boolean(root.studioGeneral?.disable_primary_clipboard ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        root.setStudio("general.clipboard.disable-primary", nextChecked ? "on" : "off")
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: hotkeyOverlaySkipSwitch
                    Layout.fillWidth: true
                    buttonIcon: "keyboard_hide"
                    text: Translation.tr("Skip hotkey overlay at startup")
                    autoToggle: false
                    checked: Boolean(root.studioGeneral?.hotkey_overlay_skip_at_startup ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        root.setStudio("general.hotkey-overlay.skip-at-startup", nextChecked ? "on" : "off")
                    }
                }

                SettingsSwitch {
                    id: hotkeyOverlayHideUnboundSwitch
                    Layout.fillWidth: true
                    buttonIcon: "visibility_off"
                    text: Translation.tr("Hide unbound hotkeys")
                    autoToggle: false
                    checked: Boolean(root.studioGeneral?.hotkey_overlay_hide_not_bound ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        root.setStudio("general.hotkey-overlay.hide-not-bound", nextChecked ? "on" : "off")
                    }
                }
            }

            SettingsSwitch {
                id: honorXdgActivationSwitch
                Layout.fillWidth: true
                buttonIcon: "open_in_new"
                text: Translation.tr("Honor XDG activation with invalid serial")
                autoToggle: false
                checked: Boolean(root.studioGeneral?.honor_xdg_activation ?? false)
                onToggledByUser: nextChecked => {
                    if (!root.studioReady) return
                    root.setStudio("general.debug.honor-xdg-activation", nextChecked ? "on" : "off")
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Niri screenshot output")
                tooltip: Translation.tr("File path template used by Niri's built-in screenshot action.")

                SettingsSwitch {
                    id: screenshotSaveEnabledSwitch
                    Layout.fillWidth: true
                    buttonIcon: "screenshot_monitor"
                    text: Translation.tr("Save screenshots to disk")
                    autoToggle: false
                    checked: !Boolean(root.studioGeneral?.screenshot_disabled ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.studioReady) return
                        if (!nextChecked) {
                            root.setStudio("general.screenshot-path", "__null__")
                        } else {
                            const restored = root.draftScreenshotPath.trim().length > 0
                                ? root.draftScreenshotPath.trim()
                                : "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png"
                            root.setStudio("general.screenshot-path", restored)
                        }
                    }
                }

                RowLayout {
                    visible: screenshotSaveEnabledSwitch.checked
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 8

                    MaterialTextField {
                        id: screenshotPathField
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        placeholderText: "~/Pictures/Screenshots/Screenshot from %Y-%m-%d %H-%M-%S.png"
                        font.family: Appearance.font.family.monospace
                        onTextEdited: root.draftScreenshotPath = text
                        onAccepted: if (saveScreenshotPathBtn.enabled) saveScreenshotPathBtn.clicked()
                    }

                    RippleButton {
                        id: saveScreenshotPathBtn
                        implicitHeight: 36
                        implicitWidth: saveShotTxt.implicitWidth + 22
                        buttonRadius: 8
                        enabled: !root.studioBusy && root.draftScreenshotPath.trim().length > 0
                        opacity: enabled ? 1.0 : 0.55
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        onClicked: root.setStudio("general.screenshot-path", root.draftScreenshotPath.trim())
                        contentItem: StyledText {
                            id: saveShotTxt
                            text: Translation.tr("Save")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            color: saveScreenshotPathBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "windows"
        visible: true
        expanded: true
        icon: "terminal"
        title: Translation.tr("Environment Variables")

        SettingsGroup {
            NiriEnvVarsEditor {
                id: envVarsEditor
                envVars: root.studioEnvVars
                busy: root.studioBusy
                onSaveEnvRequested: payload => root.saveEnvVar(payload)
                onToggleEnvRequested: (fileRel, blockIdx, lineIdx) => root.toggleEnvVar(fileRel, blockIdx, lineIdx)
                onDeleteEnvRequested: (fileRel, blockIdx, lineIdx) => root.deleteEnvVar(fileRel, blockIdx, lineIdx)
            }
        }
    }
            }
        }
    }

    Loader {
        id: inputSectionLoader
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        active: root._inputSectionLoaded || root.activeSection === "input"
        visible: active && status === Loader.Ready && root.activeSection === "input"
        Layout.preferredHeight: visible ? implicitHeight : 0
        Layout.maximumHeight: visible ? 16777215 : 0
        onLoaded: {
            if (typeof root.notifyCardEligibilityChanged === "function")
                root.notifyCardEligibilityChanged()
        }
        sourceComponent: Component {
            ColumnLayout {
                id: inputSectionColumn
                width: inputSectionLoader.width
                spacing: SettingsMaterialPreset.pageSpacing

                function resyncStudioControls() {
                    const g = root.studioGeneral ?? ({})
                    if (typeof cursorHideInactiveSpin !== "undefined")
                        cursorHideInactiveSpin.value = Number(g.cursor_hide_after_inactive_ms ?? 0)
                }

                function resyncInputControls() {
                    const kb = root.keyboardData ?? {}
                    const tp = root.touchpadData ?? {}
                    const tk = root.trackpointData ?? {}
                    const cr = root.cursorData ?? {}
                    const gn = root.generalInputData ?? {}
                    if (typeof cursorHideWhenTypingSwitch !== "undefined")
                        cursorHideWhenTypingSwitch.checked = Qt.binding(() => root.cursorData?.hide_when_typing ?? true)
                    if (typeof cursorThemeCombo !== "undefined") {
                        cursorThemeCombo.currentIndex = root.effectiveCursorThemes.length > 0
                            ? Math.max(0, root.effectiveCursorThemes.indexOf(cr.theme ?? ""))
                            : 0
                    }
                    if (typeof keyboardNumlockSwitch !== "undefined")
                        keyboardNumlockSwitch.checked = Qt.binding(() => root.keyboardData?.numlock ?? false)
                    if (typeof keyboardLayoutCombo !== "undefined") {
                        if (root.customKeyboardLayoutRequested) {
                            keyboardLayoutCombo.currentIndex = root.keyboardLayoutOptions.length - 1
                        } else {
                            const kbIdx = root.choiceIndex(root.keyboardLayoutOptions, kb.layout ?? "us")
                            keyboardLayoutCombo.currentIndex = kbIdx >= 0 ? kbIdx : (root.keyboardLayoutOptions.length - 1)
                        }
                    }
                    if (typeof customKeyboardLayoutField !== "undefined" && !customKeyboardLayoutField.activeFocus) {
                        const targetLayout = root.customKeyboardLayoutDraft.length > 0
                            ? root.customKeyboardLayoutDraft
                            : String(kb.layout ?? "")
                        if (customKeyboardLayoutField.text !== targetLayout)
                            customKeyboardLayoutField.text = targetLayout
                    }
                    if (typeof keyboardTrackLayoutCombo !== "undefined")
                        keyboardTrackLayoutCombo.currentIndex = Math.max(0, root.choiceIndex(root.trackLayoutOptions, kb.track_layout ?? "global"))
                    if (typeof keyboardRepeatDelaySpin !== "undefined")
                        keyboardRepeatDelaySpin.value = kb.repeat_delay ?? 250
                    if (typeof keyboardRepeatRateSpin !== "undefined")
                        keyboardRepeatRateSpin.value = kb.repeat_rate ?? 50
                    if (typeof disablePowerKeySwitch !== "undefined")
                        disablePowerKeySwitch.checked = Qt.binding(() => root.generalInputData?.disable_power_key_handling ?? false)
                    if (typeof workspaceAutoBackAndForthSwitch !== "undefined")
                        workspaceAutoBackAndForthSwitch.checked = Qt.binding(() => root.generalInputData?.workspace_auto_back_and_forth ?? false)
                    if (typeof touchpadScrollMethodCombo !== "undefined")
                        touchpadScrollMethodCombo.currentIndex = Math.max(0, root.choiceIndex(root.touchpadScrollMethodOptions, tp.scroll_method ?? "two-finger"))
                    if (typeof touchpadClickMethodCombo !== "undefined")
                        touchpadClickMethodCombo.currentIndex = Math.max(0, root.choiceIndex(root.clickMethodOptions, tp.click_method ?? "button-areas"))
                    if (typeof touchpadTapButtonMapCombo !== "undefined")
                        touchpadTapButtonMapCombo.currentIndex = Math.max(0, root.choiceIndex(root.tapButtonMapOptions, tp.tap_button_map ?? "left-right-middle"))
                    if (typeof modKeyCombo !== "undefined") {
                        const mkIdx = root.modKeyOptions.indexOf(gn.mod_key || "Super")
                        modKeyCombo.currentIndex = mkIdx >= 0 ? mkIdx : 0
                    }
                    if (typeof modKeyNestedCombo !== "undefined") {
                        const mknIdx = root.modKeyOptions.indexOf(gn.mod_key_nested || "Alt")
                        modKeyNestedCombo.currentIndex = mknIdx >= 0 ? mknIdx : 1
                    }
                    if (typeof warpMouseToFocusSwitch !== "undefined")
                        warpMouseToFocusSwitch.checked = Qt.binding(() => root.generalInputData?.warp_mouse_to_focus ?? false)
                    if (typeof warpMouseModeCombo !== "undefined")
                        warpMouseModeCombo.currentIndex = Math.max(0, root.choiceIndex(root.warpMouseModeOptions, gn.warp_mouse_to_focus_mode ?? "separate"))
                    if (typeof focusFollowsMouseSwitch !== "undefined")
                        focusFollowsMouseSwitch.checked = Qt.binding(() => root.generalInputData?.focus_follows_mouse ?? false)
                    if (typeof focusFollowsMouseMaxScrollSpin !== "undefined")
                        focusFollowsMouseMaxScrollSpin.value = gn.focus_follows_mouse_max_scroll ?? 0
                    if (typeof mouseNaturalScrollSwitch !== "undefined")
                        mouseNaturalScrollSwitch.checked = Qt.binding(() => root.mouseData?.natural_scroll ?? false)
                    if (typeof mouseLeftHandedSwitch !== "undefined")
                        mouseLeftHandedSwitch.checked = Qt.binding(() => root.mouseData?.left_handed ?? false)
                    if (typeof mouseMiddleEmulationSwitch !== "undefined")
                        mouseMiddleEmulationSwitch.checked = Qt.binding(() => root.mouseData?.middle_emulation ?? false)
                    if (typeof mouseScrollButtonLockSwitch !== "undefined")
                        mouseScrollButtonLockSwitch.checked = Qt.binding(() => root.mouseData?.scroll_button_lock ?? false)
                    if (typeof touchpadEnabledSwitch !== "undefined")
                        touchpadEnabledSwitch.checked = Qt.binding(() => !(root.touchpadData?.off ?? false))
                    if (typeof touchpadTapSwitch !== "undefined")
                        touchpadTapSwitch.checked = Qt.binding(() => root.touchpadData?.tap ?? true)
                    if (typeof touchpadNaturalScrollSwitch !== "undefined")
                        touchpadNaturalScrollSwitch.checked = Qt.binding(() => root.touchpadData?.natural_scroll ?? false)
                    if (typeof touchpadDwtSwitch !== "undefined")
                        touchpadDwtSwitch.checked = Qt.binding(() => root.touchpadData?.dwt ?? false)
                    if (typeof touchpadDwtpSwitch !== "undefined")
                        touchpadDwtpSwitch.checked = Qt.binding(() => root.touchpadData?.dwtp ?? false)
                    if (typeof touchpadDisableExternalMouseSwitch !== "undefined")
                        touchpadDisableExternalMouseSwitch.checked = Qt.binding(() => root.touchpadData?.disabled_on_external_mouse ?? false)
                    if (typeof touchpadLeftHandedSwitch !== "undefined")
                        touchpadLeftHandedSwitch.checked = Qt.binding(() => root.touchpadData?.left_handed ?? false)
                    if (typeof touchpadMiddleEmulationSwitch !== "undefined")
                        touchpadMiddleEmulationSwitch.checked = Qt.binding(() => root.touchpadData?.middle_emulation ?? false)
                    if (typeof touchpadDragLockSwitch !== "undefined")
                        touchpadDragLockSwitch.checked = Qt.binding(() => root.touchpadData?.drag_lock ?? false)
                    if (typeof touchpadScrollButtonLockSwitch !== "undefined")
                        touchpadScrollButtonLockSwitch.checked = Qt.binding(() => root.touchpadData?.scroll_button_lock ?? false)
                    if (typeof trackpointNaturalScrollSwitch !== "undefined")
                        trackpointNaturalScrollSwitch.checked = Qt.binding(() => root.trackpointData?.natural_scroll ?? false)
                    if (typeof trackpointLeftHandedSwitch !== "undefined")
                        trackpointLeftHandedSwitch.checked = Qt.binding(() => root.trackpointData?.left_handed ?? false)
                    if (typeof trackpointMiddleEmulationSwitch !== "undefined")
                        trackpointMiddleEmulationSwitch.checked = Qt.binding(() => root.trackpointData?.middle_emulation ?? false)
                    if (typeof trackpointScrollButtonLockSwitch !== "undefined")
                        trackpointScrollButtonLockSwitch.checked = Qt.binding(() => root.trackpointData?.scroll_button_lock ?? false)
                    if (typeof trackpointScrollMethodCombo !== "undefined")
                        trackpointScrollMethodCombo.currentIndex = Math.max(0, root.choiceIndex(root.pointerScrollMethodOptions, tk.scroll_method ?? "on-button-down"))
                }

                Component.onCompleted: {
                    resyncStudioControls()
                    resyncInputControls()
                }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "input"
        visible: true
        expanded: true
        icon: "mouse"
        title: Translation.tr("Mouse")

    SettingsGroup {
            id: mouseFields
            fieldColumns: width >= 700 * Appearance.fontSizeScale ? 2 : 1
        ConfigRow {
            Layout.columnSpan: mouseFields.activeColumns
            uniform: true
            SettingsSwitch {
                id: focusFollowsMouseSwitch
                Layout.fillWidth: true
                buttonIcon: "mouse"
                text: Translation.tr("Focus follows mouse")
                autoToggle: false
                checked: root.generalInputData?.focus_follows_mouse ?? false
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setFocusFollowsMouse(nextChecked)
                }
            }

            SettingsSwitch {
                id: warpMouseToFocusSwitch
                Layout.fillWidth: true
                buttonIcon: "center_focus_strong"
                text: Translation.tr("Warp pointer to focus")
                autoToggle: false
                checked: root.generalInputData?.warp_mouse_to_focus ?? false
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setWarpMouseMode(nextChecked ? (root.generalInputData?.warp_mouse_to_focus_mode ?? "separate") : "off")
                }
            }
        }

        ContentSubsection {
            Layout.columnSpan: mouseFields.activeColumns
            visible: warpMouseToFocusSwitch.checked
            title: Translation.tr("Warp pointer mode")

            StyledComboBox {
                id: warpMouseModeCombo
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                model: root.warpMouseModeOptions
                textRole: "displayName"
                currentIndex: Math.max(0, root.choiceIndex(model, root.generalInputData?.warp_mouse_to_focus_mode ?? "separate"))
                onActivated: index => {
                    if (!root.inputReady || index < 0 || index >= model.length) return
                    root.setWarpMouseMode(model[index].value)
                }
            }
        }

        ConfigRow {
            Layout.columnSpan: mouseFields.activeColumns
            uniform: true

            SettingsSwitch {
                id: mouseNaturalScrollSwitch
                Layout.fillWidth: true
                buttonIcon: "swipe"
                text: Translation.tr("Natural scroll")
                autoToggle: false
                checked: root.mouseData?.natural_scroll ?? false
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setBooleanConfig("input", "mouse.natural-scroll", nextChecked)
                }
            }

            SettingsSwitch {
                id: mouseLeftHandedSwitch
                Layout.fillWidth: true
                buttonIcon: "left_click"
                text: Translation.tr("Left-handed")
                autoToggle: false
                checked: root.mouseData?.left_handed ?? false
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setBooleanConfig("input", "mouse.left-handed", nextChecked)
                }
            }
        }

        ConfigRow {
            Layout.columnSpan: mouseFields.activeColumns
            uniform: true

            SettingsSwitch {
                id: mouseMiddleEmulationSwitch
                Layout.fillWidth: true
                buttonIcon: "ads_click"
                text: Translation.tr("Middle-click emulation")
                autoToggle: false
                checked: root.mouseData?.middle_emulation ?? false
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setBooleanConfig("input", "mouse.middle-emulation", nextChecked)
                }
            }

            SettingsSwitch {
                id: mouseScrollButtonLockSwitch
                Layout.fillWidth: true
                buttonIcon: "lock"
                text: Translation.tr("Scroll button lock")
                autoToggle: false
                checked: root.mouseData?.scroll_button_lock ?? false
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setBooleanConfig("input", "mouse.scroll-button-lock", nextChecked)
                }
            }
        }

        SettingsDivider { Layout.columnSpan: mouseFields.activeColumns }

        ConfigRow {
            Layout.columnSpan: mouseFields.activeColumns
            uniform: true

            ConfigSpinBox {
                id: focusFollowsMouseMaxScrollSpin
                enabled: focusFollowsMouseSwitch.checked
                text: Translation.tr("Focus max scroll (%)")
                value: root.generalInputData?.focus_follows_mouse_max_scroll ?? 0
                from: 0
                to: 100
                stepSize: 5
                onValueModified: value => {
                    if (!root.inputReady) return
                    root.setFocusFollowsMouse(focusFollowsMouseSwitch.checked, value)
                }
            }

            ConfigSpinBox {
                text: Translation.tr("Shell scroll speed")
                value: Config.options?.interactions?.scrolling?.mouseScrollFactor ?? 120
                from: 40
                to: 400
                stepSize: 20
                onValueModified: value => Config.setNestedValue("interactions.scrolling.mouseScrollFactor", value)
            }
        }

        ContentSubsection {
            Layout.columnSpan: mouseFields.activeColumns
            title: Translation.tr("Mouse acceleration & speed")

            ConfigSelectionArray {
                fillWidthSegments: true
                currentValue: root.mouseData?.accel_profile ?? "flat"
                options: [
                    { displayName: Translation.tr("Adaptive"), icon: "tune", value: "adaptive" },
                    { displayName: Translation.tr("Flat"), icon: "horizontal_rule", value: "flat" }
                ]
                onSelected: newValue => {
                    if (!root.inputReady || newValue === currentValue) return
                    root.setConfig("input", "mouse.accel-profile", newValue)
                }
            }

            SettingsMetricControl {
                id: mouseSpeedSlider
                icon: "speed"
                text: Translation.tr("Pointer speed")
                centerOrigin: true
                from: -100
                to: 100
                stepSize: 5
                asyncCommit: true
                syncRevision: root.configSyncRevision
                currentValue: Math.round((root.mouseData?.accel_speed ?? 0) * 100)
                valueText: (liveValue >= 0 ? "+" : "") + (liveValue / 100.0).toFixed(2)
                onCommitted: val => {
                    if (!root.inputReady) return
                    root.setConfig("input", "mouse.accel-speed", (val / 100.0).toFixed(2))
                }
            }
        }

        SettingsDivider { Layout.columnSpan: mouseFields.activeColumns }

        ContentSubsection {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: Translation.tr("Cursor theme")
            visible: true

            StyledComboBox {
                id: cursorThemeCombo
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: root.cursorThemes.length > 0
                model: root.effectiveCursorThemes
                currentIndex: root.effectiveCursorThemes.length > 0
                    ? Math.max(0, root.effectiveCursorThemes.indexOf(root.cursorData?.theme ?? ""))
                    : 0
                onActivated: {
                    if (root.cursorThemes.length > 0 && currentIndex >= 0 && currentIndex < model.length)
                        root.setConfig("input", "cursor.xcursor-theme", model[currentIndex])
                }
            }
        }

        SettingsPresetRow {
            id: cursorSizeSlider
            icon: "arrow_selector_tool"
            text: Translation.tr("Cursor size")
            from: 16
            to: 48
            stepSize: 2
            matchTolerance: 0.5
            asyncCommit: true
            syncRevision: root.configSyncRevision
            value: root.cursorData?.size ?? 24
            displayValue: Math.round(liveValue) + " px"
            presets: [
                { label: "16 px", value: 16 },
                { label: "20 px", value: 20 },
                { label: "24 px", value: 24 },
                { label: "32 px", value: 32 },
                { label: "48 px", value: 48 }
            ]
            onMoved: nextVal => {
                if (!root.inputReady) return
                root.setConfig("input", "cursor.xcursor-size", String(Math.round(nextVal)))
            }
        }

        ConfigRow {
            Layout.columnSpan: mouseFields.activeColumns
            uniform: true

            SettingsSwitch {
                id: cursorHideWhenTypingSwitch
                Layout.fillWidth: true
                buttonIcon: "keyboard_hide"
                text: Translation.tr("Hide cursor while typing")
                autoToggle: false
                checked: root.cursorData?.hide_when_typing ?? true
                onToggledByUser: nextChecked => {
                    if (!root.inputReady) return
                    root.setBooleanConfig("input", "cursor.hide-when-typing", nextChecked)
                }
            }

            ConfigSpinBox {
                id: cursorHideInactiveSpin
                text: Translation.tr("Hide after idle (ms)")
                value: Number(root.studioGeneral?.cursor_hide_after_inactive_ms ?? 0)
                from: 0
                to: 30000
                stepSize: 500
                onValueModified: value => {
                    if (!root.studioReady) return
                    root.setStudio("general.cursor.hide-after-inactive-ms", value)
                }
            }
        }
    }
}

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "input"
        visible: true
        expanded: true
        icon: "gesture"
        title: Translation.tr("Gestures & Hot Corners")

        SettingsGroup {
            ContentSubsection {
                title: Translation.tr("Overview hot corners")
                tooltip: Translation.tr("Move pointer into a screen corner to toggle Niri Overview.")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: String(root.studioGeneral?.hot_corners_mode ?? "all")
                    options: root.hotCornerModeOptions
                    onSelected: newValue => {
                        if (!root.studioReady) return
                        if (newValue === "custom") {
                            const existing = Array.isArray(root.studioGeneral?.hot_corners) && root.studioGeneral.hot_corners.length > 0
                                ? root.studioGeneral.hot_corners
                                : ["top-left"]
                            root.setStudio("general.gestures.hot-corners", existing.join(","))
                        } else {
                            root.setStudio("general.gestures.hot-corners", newValue)
                        }
                    }
                }

                Flow {
                    visible: String(root.studioGeneral?.hot_corners_mode ?? "all") === "custom"
                    Layout.fillWidth: true
                    spacing: 8

                    Repeater {
                        model: root.hotCornerItems
                        delegate: RippleButton {
                            id: cornerPill
                            required property var modelData
                            readonly property bool activeCorner: (root.studioGeneral?.hot_corners ?? []).indexOf(modelData.value) >= 0
                            implicitHeight: 32
                            implicitWidth: Math.max(88, cornerLabel.implicitWidth + 22)
                            buttonRadius: Appearance.rounding.full
                            toggled: activeCorner
                            enabled: !root.studioBusy
                            colBackground: Appearance.colors.colLayer2
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                            colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                            onClicked: root.toggleHotCorner(modelData.value)
                            contentItem: StyledText {
                                id: cornerLabel
                                text: cornerPill.modelData.label
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: cornerPill.toggled ? Font.DemiBold : Font.Medium
                                color: cornerPill.toggled
                                    ? SettingsMaterialPreset.pillSelectedTextColor
                                    : SettingsMaterialPreset.textColor
                            }
                        }
                    }
                }
            }
        }
    }

    // =====================
    // KEYBOARD SECTION
    // =====================
    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "input"
        visible: true
        expanded: true
        icon: "keyboard"
        title: Translation.tr("Keyboard")

        SettingsGroup {
            ConfigRow {
                uniform: true

                ContentSubsection {
                    title: Translation.tr("Keyboard layout")

                    StyledComboBox {
                        id: keyboardLayoutCombo
                        objectName: "niriKeyboardLayoutCombo"
                        Layout.fillWidth: true
                        model: root.keyboardLayoutOptions
                        textRole: "displayName"
                        currentIndex: {
                            if (root.customKeyboardLayoutRequested)
                                return model.length - 1
                            const idx = root.choiceIndex(model, root.keyboardData?.layout ?? "us")
                            return idx >= 0 ? idx : (model.length - 1)
                        }
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            const val = model[currentIndex]?.value ?? ""
                            if (val === "__custom__") {
                                root.customKeyboardLayoutRequested = true
                                root.customKeyboardLayoutError = ""
                                root.customKeyboardLayoutDraft = String(root.keyboardData?.layout ?? "us")
                                customKeyboardLayoutField.text = root.customKeyboardLayoutDraft
                            } else if (val.length > 0) {
                                root.customKeyboardLayoutRequested = false
                                root.customKeyboardLayoutDraft = ""
                                root.customKeyboardLayoutError = ""
                                root.setConfig("input", "keyboard.layout", val)
                            }
                        }
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Layout scope")

                    StyledComboBox {
                        id: keyboardTrackLayoutCombo
                        Layout.fillWidth: true
                        model: root.trackLayoutOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.keyboardData?.track_layout ?? "global"))
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            root.setConfig("input", "keyboard.track-layout", model[currentIndex].value)
                        }
                    }
                }
            }

            RowLayout {
                visible: root.keyboardLayoutIsCustom
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 8

                MaterialTextField {
                    id: customKeyboardLayoutField
                    objectName: "niriCustomKeyboardLayoutField"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("XKB layout codes (e.g. us,vn or de,us)")
                    Component.onCompleted: {
                        const initVal = root.customKeyboardLayoutDraft.length > 0
                            ? root.customKeyboardLayoutDraft
                            : String(root.keyboardData?.layout ?? "")
                        if (text !== initVal)
                            text = initVal
                    }
                    onTextEdited: {
                        root.customKeyboardLayoutDraft = text
                        root.customKeyboardLayoutError = ""
                    }
                    onTextChanged: {
                        if (root.customKeyboardLayoutDraft !== text) {
                            root.customKeyboardLayoutDraft = text
                            root.customKeyboardLayoutError = ""
                        }
                    }
                    onAccepted: if (customKeyboardLayoutApplyBtn.enabled) customKeyboardLayoutApplyBtn.clicked()
                }

                RippleButton {
                    id: customKeyboardLayoutApplyBtn
                    objectName: "niriCustomKeyboardLayoutApplyBtn"
                    implicitHeight: 34
                    implicitWidth: applyKbdLbl.implicitWidth + 24
                    buttonRadius: 8
                    enabled: root.inputReady && root.isValidXkbLayoutSpec(customKeyboardLayoutField.text)
                    opacity: enabled ? 1.0 : 0.55
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    onClicked: {
                        const raw = customKeyboardLayoutField.text.trim()
                        if (!root.inputReady)
                            return
                        if (!root.isValidXkbLayoutSpec(raw)) {
                            root.customKeyboardLayoutError = Translation.tr("Use comma-separated XKB layout codes (e.g. us,vn or de,us).")
                            return
                        }
                        root.customKeyboardLayoutError = ""
                        root.customKeyboardLayoutDraft = raw
                        root.setConfig("input", "keyboard.layout", raw)
                    }
                    contentItem: StyledText {
                        id: applyKbdLbl
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: Translation.tr("Apply")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.DemiBold
                        color: customKeyboardLayoutApplyBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                    }
                }
            }

            StyledText {
                objectName: "niriCustomKeyboardLayoutError"
                visible: root.keyboardLayoutIsCustom && (root.customKeyboardLayoutError.length > 0
                    || (customKeyboardLayoutField.text.trim().length > 0 && !root.isValidXkbLayoutSpec(customKeyboardLayoutField.text)))
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.customKeyboardLayoutError.length > 0
                    ? root.customKeyboardLayoutError
                    : Translation.tr("Use comma-separated XKB layout codes (e.g. us,vn or de,us).")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colError
                wrapMode: Text.WordWrap
            }

            ConfigRow {
                uniform: true

                ConfigSpinBox {
                    id: keyboardRepeatDelaySpin
                    text: Translation.tr("Repeat delay (ms)")
                    value: root.keyboardData?.repeat_delay ?? 250
                    from: 100
                    to: 1000
                    stepSize: 25
                    onValueModified: value => {
                        if (!root.inputReady) return
                        root.setConfig("input", "keyboard.repeat-delay", value)
                    }
                }

                ConfigSpinBox {
                    id: keyboardRepeatRateSpin
                    text: Translation.tr("Repeat rate (/s)")
                    value: root.keyboardData?.repeat_rate ?? 50
                    from: 10
                    to: 100
                    stepSize: 5
                    onValueModified: value => {
                        if (!root.inputReady) return
                        root.setConfig("input", "keyboard.repeat-rate", value)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: keyboardNumlockSwitch
                    Layout.fillWidth: true
                    buttonIcon: "dialpad"
                    text: Translation.tr("Num Lock on startup")
                    autoToggle: false
                    checked: root.keyboardData?.numlock ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "keyboard.numlock", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: workspaceAutoBackAndForthSwitch
                    Layout.fillWidth: true
                    buttonIcon: "swap_horiz"
                    text: Translation.tr("Workspace back & forth")
                    autoToggle: false
                    checked: root.generalInputData?.workspace_auto_back_and_forth ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "workspace-auto-back-and-forth", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: disablePowerKeySwitch
                    Layout.fillWidth: true
                    buttonIcon: "power_settings_new"
                    text: Translation.tr("Ignore hardware power key")
                    autoToggle: false
                    checked: root.generalInputData?.disable_power_key_handling ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "disable-power-key-handling", nextChecked)
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "notifications"
                    text: Translation.tr("Lock key OSD popup")
                    autoToggle: false
                    checked: Config.options?.keyboardIndicators?.showPopup ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("keyboardIndicators.showPopup", nextChecked)
                }
            }

            SettingsDivider {}

            ConfigRow {
                uniform: true

                ContentSubsection {
                    title: Translation.tr("Compositor mod key")

                    StyledComboBox {
                        id: modKeyCombo
                        Layout.fillWidth: true
                        model: root.modKeyOptions
                        currentIndex: {
                            const idx = model.indexOf(root.generalInputData?.mod_key || "Super")
                            return idx >= 0 ? idx : 0
                        }
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            root.setConfig("input", "mod-key", model[currentIndex])
                        }
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Nested mod key")

                    StyledComboBox {
                        id: modKeyNestedCombo
                        Layout.fillWidth: true
                        model: root.modKeyOptions
                        currentIndex: {
                            const idx = model.indexOf(root.generalInputData?.mod_key_nested || "Alt")
                            return idx >= 0 ? idx : 1
                        }
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            root.setConfig("input", "mod-key-nested", model[currentIndex])
                        }
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "badge"
                    text: Translation.tr("Bar lock indicator")
                    autoToggle: false
                    checked: Config.options?.keyboardIndicators?.showPanel ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("keyboardIndicators.showPanel", nextChecked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    enabled: Config.options?.keyboardIndicators?.showPopup ?? true
                    buttonIcon: "keyboard_capslock"
                    text: Translation.tr("Caps Lock in popup")
                    autoToggle: false
                    checked: Config.options?.keyboardIndicators?.popup?.caps ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("keyboardIndicators.popup.caps", nextChecked)
                }
            }
        }
    }

    // =====================
    // TOUCHPAD SECTION
    // =====================
    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "input"
        visible: true
        expanded: true
        icon: "touch_app"
        title: Translation.tr("Touchpad")

        SettingsGroup {
            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: touchpadEnabledSwitch
                    Layout.fillWidth: true
                    buttonIcon: "touchpad_mouse"
                    text: Translation.tr("Enable touchpad")
                    autoToggle: false
                    checked: !(root.touchpadData?.off ?? false)
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.off", !nextChecked)
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "speed"
                    text: Translation.tr("Fast shell scroll")
                    autoToggle: false
                    checked: Config.options?.interactions?.scrolling?.fasterTouchpadScroll ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("interactions.scrolling.fasterTouchpadScroll", nextChecked)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: touchpadTapSwitch
                    Layout.fillWidth: true
                    buttonIcon: "touch_app"
                    text: Translation.tr("Tap to click")
                    autoToggle: false
                    checked: root.touchpadData?.tap ?? true
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.tap", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: touchpadNaturalScrollSwitch
                    Layout.fillWidth: true
                    buttonIcon: "swipe"
                    text: Translation.tr("Natural scroll")
                    autoToggle: false
                    checked: root.touchpadData?.natural_scroll ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.natural-scroll", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: touchpadDwtSwitch
                    Layout.fillWidth: true
                    buttonIcon: "block"
                    text: Translation.tr("Disable while typing")
                    autoToggle: false
                    checked: root.touchpadData?.dwt ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.dwt", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: touchpadDisableExternalMouseSwitch
                    Layout.fillWidth: true
                    buttonIcon: "mouse"
                    text: Translation.tr("Disable with external mouse")
                    autoToggle: false
                    checked: root.touchpadData?.disabled_on_external_mouse ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.disabled-on-external-mouse", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: touchpadLeftHandedSwitch
                    Layout.fillWidth: true
                    buttonIcon: "left_click"
                    text: Translation.tr("Left-handed")
                    autoToggle: false
                    checked: root.touchpadData?.left_handed ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.left-handed", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: touchpadMiddleEmulationSwitch
                    Layout.fillWidth: true
                    buttonIcon: "ads_click"
                    text: Translation.tr("Middle-click emulation")
                    autoToggle: false
                    checked: root.touchpadData?.middle_emulation ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.middle-emulation", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: touchpadDragLockSwitch
                    Layout.fillWidth: true
                    buttonIcon: "pan_tool"
                    text: Translation.tr("Tap drag lock")
                    autoToggle: false
                    checked: root.touchpadData?.drag_lock ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.drag-lock", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: touchpadScrollButtonLockSwitch
                    Layout.fillWidth: true
                    buttonIcon: "lock"
                    text: Translation.tr("Scroll button lock")
                    autoToggle: false
                    checked: root.touchpadData?.scroll_button_lock ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.scroll-button-lock", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: touchpadDwtpSwitch
                    Layout.fillWidth: true
                    buttonIcon: "joystick"
                    text: Translation.tr("Disable on trackpoint")
                    autoToggle: false
                    checked: root.touchpadData?.dwtp ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "touchpad.dwtp", nextChecked)
                    }
                }

                ConfigSpinBox {
                    text: Translation.tr("Touchpad scroll speed")
                    value: Config.options?.interactions?.scrolling?.touchpadScrollFactor ?? 450
                    from: 100
                    to: 1000
                    stepSize: 50
                    onValueModified: value => Config.setNestedValue("interactions.scrolling.touchpadScrollFactor", value)
                }
            }

            ConfigRow {
                uniform: true

                ContentSubsection {
                    Layout.fillWidth: true
                    title: Translation.tr("Scroll method")

                    StyledComboBox {
                        id: touchpadScrollMethodCombo
                        Layout.fillWidth: true
                        model: root.touchpadScrollMethodOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.touchpadData?.scroll_method ?? "two-finger"))
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            root.setConfig("input", "touchpad.scroll-method", model[currentIndex].value)
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    title: Translation.tr("Click method")

                    StyledComboBox {
                        id: touchpadClickMethodCombo
                        Layout.fillWidth: true
                        model: root.clickMethodOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.touchpadData?.click_method ?? "button-areas"))
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            root.setConfig("input", "touchpad.click-method", model[currentIndex].value)
                        }
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                title: Translation.tr("Multi-finger tap mapping")

                StyledComboBox {
                    id: touchpadTapButtonMapCombo
                    Layout.fillWidth: true
                    model: root.tapButtonMapOptions
                    textRole: "displayName"
                    currentIndex: Math.max(0, root.choiceIndex(model, root.touchpadData?.tap_button_map ?? "left-right-middle"))
                    onActivated: {
                        if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                        root.setConfig("input", "touchpad.tap-button-map", model[currentIndex].value)
                    }
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                title: Translation.tr("Touchpad acceleration & speed")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: root.touchpadData?.accel_profile ?? "adaptive"
                    options: [
                        { displayName: Translation.tr("Adaptive"), icon: "tune", value: "adaptive" },
                        { displayName: Translation.tr("Flat"), icon: "horizontal_rule", value: "flat" }
                    ]
                    onSelected: newValue => {
                        if (!root.inputReady || newValue === currentValue) return
                        root.setConfig("input", "touchpad.accel-profile", newValue)
                    }
                }

                SettingsMetricControl {
                    id: touchpadSpeedSlider
                    icon: "speed"
                    text: Translation.tr("Touchpad speed")
                    centerOrigin: true
                    from: -100
                    to: 100
                    stepSize: 5
                    asyncCommit: true
                    syncRevision: root.configSyncRevision
                    currentValue: Math.round((root.touchpadData?.accel_speed ?? 0) * 100)
                    valueText: (liveValue >= 0 ? "+" : "") + (liveValue / 100.0).toFixed(2)
                    onCommitted: val => {
                        if (!root.inputReady) return
                        root.setConfig("input", "touchpad.accel-speed", (val / 100.0).toFixed(2))
                    }
                }
            }
        }
    }

    // =====================
    // TRACKPOINT SECTION
    // =====================
    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "input"
        visible: true
        expanded: true
        icon: "joystick"
        title: Translation.tr("Trackpoint")

        SettingsGroup {
            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: trackpointNaturalScrollSwitch
                    Layout.fillWidth: true
                    buttonIcon: "swap_vert"
                    text: Translation.tr("Natural scroll")
                    autoToggle: false
                    checked: root.trackpointData?.natural_scroll ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "trackpoint.natural-scroll", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: trackpointLeftHandedSwitch
                    Layout.fillWidth: true
                    buttonIcon: "left_click"
                    text: Translation.tr("Left-handed")
                    autoToggle: false
                    checked: root.trackpointData?.left_handed ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "trackpoint.left-handed", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    id: trackpointMiddleEmulationSwitch
                    Layout.fillWidth: true
                    buttonIcon: "ads_click"
                    text: Translation.tr("Middle-click emulation")
                    autoToggle: false
                    checked: root.trackpointData?.middle_emulation ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "trackpoint.middle-emulation", nextChecked)
                    }
                }

                SettingsSwitch {
                    id: trackpointScrollButtonLockSwitch
                    Layout.fillWidth: true
                    buttonIcon: "lock"
                    text: Translation.tr("Scroll button lock")
                    autoToggle: false
                    checked: root.trackpointData?.scroll_button_lock ?? false
                    onToggledByUser: nextChecked => {
                        if (!root.inputReady) return
                        root.setBooleanConfig("input", "trackpoint.scroll-button-lock", nextChecked)
                    }
                }
            }

            ConfigRow {
                uniform: true

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    title: Translation.tr("Trackpoint acceleration")

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        currentValue: root.trackpointData?.accel_profile ?? "flat"
                        options: [
                            { displayName: Translation.tr("Adaptive"), icon: "tune", value: "adaptive" },
                            { displayName: Translation.tr("Flat"), icon: "horizontal_rule", value: "flat" }
                        ]
                        onSelected: newValue => {
                            if (!root.inputReady || newValue === currentValue) return
                            root.setConfig("input", "trackpoint.accel-profile", newValue)
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignTop
                    title: Translation.tr("Trackpoint scrolling")

                    StyledComboBox {
                        id: trackpointScrollMethodCombo
                        Layout.fillWidth: true
                        model: root.pointerScrollMethodOptions
                        textRole: "displayName"
                        currentIndex: Math.max(0, root.choiceIndex(model, root.trackpointData?.scroll_method ?? "on-button-down"))
                        onActivated: {
                            if (!root.inputReady || currentIndex < 0 || currentIndex >= model.length) return
                            root.setConfig("input", "trackpoint.scroll-method", model[currentIndex].value)
                        }
                    }
                }
            }

            ContentSubsection {
                title: Translation.tr("Trackpoint speed")
                tooltip: Translation.tr("Acceleration speed. Negative = slower, positive = faster.")

                SettingsMetricControl {
                    id: trackpointSpeedSlider
                    icon: "speed"
                    text: Translation.tr("Acceleration speed")
                    centerOrigin: true
                    from: -100
                    to: 100
                    stepSize: 5
                    asyncCommit: true
                    syncRevision: root.configSyncRevision
                    currentValue: Math.round((root.trackpointData?.accel_speed ?? 0) * 100)
                    valueText: (liveValue >= 0 ? "+" : "") + (liveValue / 100.0).toFixed(2)
                    onCommitted: val => {
                        if (!root.inputReady) return
                        root.setConfig("input", "trackpoint.accel-speed", (val / 100.0).toFixed(2))
                    }
                }
            }

            SettingsDivider {}

            ConfigSpinBox {
                Layout.fillWidth: true
                text: Translation.tr("Scroll step threshold")
                value: Config.options?.interactions?.scrolling?.mouseScrollDeltaThreshold ?? 120
                from: 30
                to: 240
                stepSize: 15
                onValueModified: value => Config.setNestedValue("interactions.scrolling.mouseScrollDeltaThreshold", value)
            }
        }
    }
            }
        }
    }
}
