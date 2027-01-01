import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import "MonitorArrangementViewport.js" as ArrangementViewport

ContentPage {
    id: root
    settingsPageIndex: 15
    settingsPageName: Translation.tr("Monitors")
    property bool embeddedArrangementOnly: false
    property bool settingsFormPreview: false
    embedded: embeddedArrangementOnly
    readonly property bool arrangementChromeVisible: !embeddedArrangementOnly
    // Fill the Utilities viewport up to its page indicators, rather than
    // leaving an unused band under the embedded arrangement card.
    // Reserve 55 px for the card/group chrome and keep monitor tiles compact.
    readonly property real arrangementCanvasHeight:
        settingsFormPreview
            ? Math.max(180, height)
            : (embeddedArrangementOnly ? Math.max(80, height - 55) : 292)
    readonly property real settingsArrangementCanvasHeight: 320
    readonly property real arrangementVisualScale:
        settingsFormPreview ? 1 : embeddedArrangementOnly ? 0.65 : 0.70
    readonly property string _legacyPrimaryMonitorHint: Translation.tr("Primary monitor sets the fallback output; display controls are in Compositor.")

    property string activeSection: "outputs"

    readonly property string niriConfigScript: Quickshell.shellPath("scripts/niri-config.py")
    readonly property string nativeDispatchPath: Quickshell.shellPath("scripts/native-dispatch")
    property bool monitorLayoutBusy: false
    property string monitorLayoutError: ""
    property string monitorLayoutInfo: ""
    property string monitorLayoutWarning: ""
    property string draggingLayoutOutput: ""
    property bool tileMousePressed: false
    readonly property bool arrangementCanvasMouseActive:
        canvasMousePress.active || backgroundPanMouse.pressed || tileMousePressed || viewportPan.active || draggingLayoutOutput.length > 0
    property var monitorLayoutSnapshot: ({})
    property var monitorLayoutViewportBounds: ({})
    property var stagedOutputConfigs: ({})
    property bool monitorLayoutPreserveViewport: false
    property bool monitorLayoutAwaitingReload: false
    property int monitorLayoutReloadAttempts: 0
    property string pendingLayoutOutput: ""
    property int pendingLayoutNewX: 0
    property int pendingLayoutNewY: 0

    signal monitorPositionFinished(string outputName, bool success)

    SettingsTaskNavigator {
        showTabBar: false
        visible: !root.embeddedArrangementOnly
        icon: "settings_input_component"
        title: Translation.tr("Monitors")
        description: Translation.tr("Choose which monitor shows each shell surface: outputs, ii surfaces, desktop widgets and shared popups.")
        summary: Translation.tr("Outputs · Surfaces · Widgets · Popups")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Outputs"), icon: "monitor", value: "outputs" },
            { displayName: Translation.tr("ii surfaces"), icon: "web_asset", value: "surfaces" },
            { displayName: Translation.tr("Desktop widgets"), icon: "widgets", value: "widgets" },
            { displayName: Translation.tr("Popups"), icon: "notifications", value: "popups" }
        ]
    }

    readonly property var iiSurfaces: [
        { title: Translation.tr("Bar"), description: Translation.tr("Top workspace bar, or the vertical bar when that mode is enabled"), icon: "web_asset", path: "bar.screenList" },
        { title: Translation.tr("Sidebars"), description: Translation.tr("Feature and system sidebars on each screen edge"), icon: "side_navigation", path: "sidebar.screenList" },
        { title: Translation.tr("Notification center"), description: Translation.tr("Bottom-right notification history surface"), selectionLabel: Translation.tr("Enabled outputs"), icon: "notifications", path: "notificationCenter.screenList" },
        { title: Translation.tr("Media controls"), description: Translation.tr("Floating player popup opened from the bar or IPC"), selectionLabel: Translation.tr("Enabled outputs"), icon: "music_note", path: "media.screenList" }
    ]
    readonly property var sharedSurfaces: [
        { title: Translation.tr("Notification popups"), description: Translation.tr("Transient notification toasts"), icon: "notifications", path: "notifications.screenList" },
        { title: Translation.tr("OSD indicators"), description: Translation.tr("Volume, brightness, media, and keyboard feedback"), icon: "volume_up", path: "osd.screenList" }
    ]
    readonly property var desktopWidgetSurface: ({
        title: Translation.tr("Desktop widgets"),
        description: Translation.tr("Clock, weather, media, visualizer, and custom widgets"),
        icon: "widgets",
        path: "background.widgets.screenList"
    })
    readonly property var desktopWidgetDescriptors: {
        void Config.revision
        void CustomWidgets.ready
        const widgets = [
            { key: "clock", title: Translation.tr("Clock"), icon: "schedule", defaultOn: true },
            { key: "weather", title: Translation.tr("Weather"), icon: "cloud", defaultOn: false },
            { key: "mediaControls", title: Translation.tr("Media controls"), icon: "album", defaultOn: false },
            { key: "visualizer", title: Translation.tr("Visualizer"), icon: "graphic_eq", defaultOn: false },
            { key: "systemMonitor", title: Translation.tr("System monitor"), icon: "monitor_heart", defaultOn: false },
            { key: "battery", title: Translation.tr("Battery"), icon: "battery_full", defaultOn: false },
            { key: "notes", title: Translation.tr("Notes"), icon: "sticky_note_2", defaultOn: false },
            { key: "calendarUpcoming", title: Translation.tr("Upcoming Events"), icon: "event", defaultOn: false },
            { key: "uptime", title: Translation.tr("System uptime"), icon: "avg_pace", defaultOn: false },
            { key: "worldClock", title: Translation.tr("World clock"), icon: "public", defaultOn: false },
            { key: "userCard", title: Translation.tr("User card"), icon: "account_circle", defaultOn: false },
            { key: "newsTicker", title: Translation.tr("News Ticker"), icon: "newspaper", defaultOn: false },
            { key: "japaneseTypography", title: Translation.tr("Japanese Typography"), icon: "translate", defaultOn: false },
            { key: "customImage", title: Translation.tr("Custom image"), icon: "add_photo_alternate", defaultOn: false },
            { key: "imageConverter", title: Translation.tr("Image converter"), icon: "transform", defaultOn: false },
            { key: "github", title: Translation.tr("GitHub"), icon: "deployed_code", defaultOn: false }
        ]
        if (CustomWidgets.ready) {
            for (const widget of CustomWidgets.widgets) {
                widgets.push({
                    key: "custom." + widget.id,
                    title: String(widget.name ?? widget.id),
                    icon: String(widget.icon ?? "widgets"),
                    defaultOn: Boolean(Config.getNestedValue(
                        "background.widgets.custom." + widget.id + ".enable", false))
                })
            }
        }
        return widgets
    }

    function connectedScreenNames(): var {
        const screens = Quickshell.screens
        let names = []
        for (let i = 0; i < screens.length; i++) {
            const name = String(screens[i]?.name ?? "")
            if (name.length > 0 && !names.includes(name))
                names.push(name)
        }
        return names
    }

    function primaryScreenName(): string {
        const preferred = Config.options?.display?.primaryMonitor ?? ""
        const names = connectedScreenNames()
        if (preferred && names.includes(preferred))
            return preferred
        return names.length > 0 ? names[0] : ""
    }

    function monitorOptions(): var {
        let opts = [{ displayName: Translation.tr("Auto (first available)"), icon: "auto_mode", value: "" }]
        const names = connectedScreenNames()
        for (let i = 0; i < names.length; i++)
            opts.push({ displayName: names[i], icon: "monitor", value: names[i] })
        return opts
    }

    function monitorResolution(screen: var): string {
        const width = screen?.width ?? 0
        const height = screen?.height ?? 0
        if (width <= 0 || height <= 0)
            return Translation.tr("Resolution unknown")
        return width + "×" + height
    }

    function niriOutputNames(): var {
        const source = Object.keys(monitorLayoutSnapshot).length > 0
            ? monitorLayoutSnapshot : (NiriService.outputs ?? ({}))
        return Object.keys(source).filter(name => {
            const entry = source[name]
            return Boolean(entry?.logical) || entry?.width !== undefined
        })
            .sort((a, b) => {
                const ao = niriLogicalRect(a)
                const bo = niriLogicalRect(b)
                if (ao.x !== bo.x) return ao.x - bo.x
                if (ao.y !== bo.y) return ao.y - bo.y
                return a.localeCompare(b)
            })
    }

    function liveNiriOutputNames(): var {
        const outputs = NiriService.outputs ?? ({})
        return Object.keys(outputs).filter(name => outputs[name]?.logical).sort()
    }

    function _parseModeDimensions(modeStr: string): var {
        const m = String(modeStr ?? "").match(/^\s*(\d+)\s*[xX×]\s*(\d+)/)
        if (!m)
            return null
        const w = Number(m[1])
        const h = Number(m[2])
        return (Number.isFinite(w) && w > 0 && Number.isFinite(h) && h > 0)
            ? { width: w, height: h }
            : null
    }

    function effectiveLogicalRectForOutput(outputName: string, baseRect: var, outputObj: var, includeStaged = true): var {
        const staged = includeStaged ? root.stagedOutputConfigs?.[outputName] : null
        const out = outputObj ?? NiriService.outputs?.[outputName] ?? null
        const logical = out?.logical
        let rx = Number(baseRect?.x ?? logical?.x ?? 0)
        let ry = Number(baseRect?.y ?? logical?.y ?? 0)
        let rw = Math.max(1, Number(baseRect?.width ?? logical?.width ?? 1920))
        let rh = Math.max(1, Number(baseRect?.height ?? logical?.height ?? 1080))
        if (!Number.isFinite(rx)) rx = 0
        if (!Number.isFinite(ry)) ry = 0
        if (!Number.isFinite(rw) || rw < 1) rw = 1920
        if (!Number.isFinite(rh) || rh < 1) rh = 1080

        const baseScale = (logical && Number(logical.scale) > 0) ? Number(logical.scale) : 1.0
        const baseNorm = DisplayMetrics.normalizeTransform(logical?.transform ?? "Normal")
        let physW = baseNorm.swapsAxes ? Math.round(rh * baseScale) : Math.round(rw * baseScale)
        let physH = baseNorm.swapsAxes ? Math.round(rw * baseScale) : Math.round(rh * baseScale)
        if (out?.modes && Array.isArray(out.modes)) {
            const curIdx = Number(out.current_mode ?? -1)
            const curMode = (curIdx >= 0 && curIdx < out.modes.length) ? out.modes[curIdx] : null
            if (curMode && Number(curMode.width) > 0 && Number(curMode.height) > 0) {
                physW = Number(curMode.width)
                physH = Number(curMode.height)
            }
        }

        if (staged) {
            if (staged.x !== undefined && Number.isFinite(Number(staged.x)))
                rx = Number(staged.x)
            if (staged.y !== undefined && Number.isFinite(Number(staged.y)))
                ry = Number(staged.y)
            const modeDims = staged.mode !== undefined ? root._parseModeDimensions(String(staged.mode)) : null
            if (modeDims) {
                physW = modeDims.width
                physH = modeDims.height
            } else if (Number(staged.width) > 0 && Number(staged.height) > 0) {
                physW = Number(staged.width)
                physH = Number(staged.height)
            }
            const effScale = (staged.scale !== undefined && Number(staged.scale) > 0) ? Number(staged.scale) : baseScale
            const effTransform = (staged.transform !== undefined && String(staged.transform).length > 0)
                ? staged.transform
                : (logical?.transform ?? "Normal")
            const dims = DisplayMetrics.logicalDimensionsForMode(physW, physH, effScale, effTransform)
            if (dims && dims.width > 0 && dims.height > 0) {
                rw = dims.width
                rh = dims.height
            }
            return { x: rx, y: ry, width: rw, height: rh }
        }

        if (!baseRect && logical && !(Number(logical.width) > 0 && Number(logical.height) > 0)) {
            const liveDims = DisplayMetrics.logicalDimensionsForMode(physW, physH, baseScale, logical.transform ?? "Normal")
            if (liveDims && liveDims.width > 0 && liveDims.height > 0) {
                rw = liveDims.width
                rh = liveDims.height
            }
        }
        return { x: rx, y: ry, width: rw, height: rh }
    }

    function setStagedOutputPreview(outputName: string, patch: var): void {
        if (!outputName || !patch || typeof patch !== "object")
            return
        const next = Object.assign({}, root.stagedOutputConfigs ?? ({}))
        next[outputName] = Object.assign({}, next[outputName] ?? ({}), patch)
        root.stagedOutputConfigs = next
    }

    function clearStagedOutputPreview(outputName: string): void {
        const cur = root.stagedOutputConfigs ?? ({})
        if (!outputName) {
            if (Object.keys(cur).length > 0)
                root.stagedOutputConfigs = ({})
            return
        }
        if (!(outputName in cur))
            return
        const next = Object.assign({}, cur)
        delete next[outputName]
        root.stagedOutputConfigs = next
    }

    onStagedOutputConfigsChanged: {
        if (Object.keys(root.monitorLayoutSnapshot ?? ({})).length > 0) {
            if (!root.monitorLayoutPreserveViewport)
                root.monitorLayoutViewportBounds = root.boundsForLayout(root.monitorLayoutSnapshot)
        } else {
            root.syncMonitorLayoutSnapshot(true)
        }
    }

    function boundsForLayout(layout: var): var {
        const names = Object.keys(layout ?? ({}))
        if (names.length === 0)
            return { minX: 0, minY: 0, width: 1920, height: 1080 }

        let minX = Infinity
        let minY = Infinity
        let maxX = -Infinity
        let maxY = -Infinity
        for (const name of names) {
            const rect = root.effectiveLogicalRectForOutput(name, layout[name], NiriService.outputs?.[name])
            minX = Math.min(minX, Number(rect.x ?? 0))
            minY = Math.min(minY, Number(rect.y ?? 0))
            maxX = Math.max(maxX, Number(rect.x ?? 0) + Number(rect.width ?? 1))
            maxY = Math.max(maxY, Number(rect.y ?? 0) + Number(rect.height ?? 1))
        }
        return {
            minX: minX,
            minY: minY,
            width: Math.max(1, maxX - minX),
            height: Math.max(1, maxY - minY)
        }
    }

    function syncMonitorLayoutSnapshot(force: bool): void {
        if (!force && (draggingLayoutOutput.length > 0 || monitorLayoutBusy))
            return

        const outputs = NiriService.outputs ?? ({})
        const snapshot = {}
        for (const name of Object.keys(outputs)) {
            const logical = outputs[name]?.logical
            if (!logical)
                continue
            snapshot[name] = root.effectiveLogicalRectForOutput(name, null, outputs[name], false)
        }
        monitorLayoutSnapshot = snapshot
        if (!monitorLayoutPreserveViewport || !monitorLayoutViewportBounds?.width)
            monitorLayoutViewportBounds = boundsForLayout(snapshot)
        monitorLayoutPreserveViewport = false
    }

    function pendingMonitorPositionIsLive(): bool {
        if (!pendingLayoutOutput.length)
            return false
        const logical = NiriService.outputs?.[pendingLayoutOutput]?.logical
        if (!logical)
            return false
        return Math.round(Number(logical.x ?? 0)) === pendingLayoutNewX
            && Math.round(Number(logical.y ?? 0)) === pendingLayoutNewY
    }

    function niriLogicalRect(outputName: string): var {
        const stagedSnap = monitorLayoutSnapshot?.[outputName]
        if (stagedSnap)
            return root.effectiveLogicalRectForOutput(outputName, stagedSnap, NiriService.outputs?.[outputName])
        const logical = NiriService.outputs?.[outputName]?.logical
        if (!logical)
            return root.effectiveLogicalRectForOutput(outputName, { x: 0, y: 0, width: 1920, height: 1080 }, null)
        return root.effectiveLogicalRectForOutput(outputName, null, NiriService.outputs?.[outputName])
    }

    function monitorLayoutBounds(): var {
        if (monitorLayoutViewportBounds?.width > 0)
            return monitorLayoutViewportBounds
        const names = niriOutputNames()
        if (names.length === 0)
            return { minX: 0, minY: 0, width: 1920, height: 1080 }

        let minX = Infinity
        let minY = Infinity
        let maxX = -Infinity
        let maxY = -Infinity
        for (const name of names) {
            const rect = niriLogicalRect(name)
            minX = Math.min(minX, rect.x)
            minY = Math.min(minY, rect.y)
            maxX = Math.max(maxX, rect.x + rect.width)
            maxY = Math.max(maxY, rect.y + rect.height)
        }
        return {
            minX: minX,
            minY: minY,
            width: Math.max(1, maxX - minX),
            height: Math.max(1, maxY - minY)
        }
    }

    function monitorPositionOverlaps(outputName: string, x: real, y: real, width: real, height: real): bool {
        for (const name of niriOutputNames()) {
            if (name === outputName)
                continue
            const other = niriLogicalRect(name)
            if (!(x + width <= other.x || x >= other.x + other.width
                    || y + height <= other.y || y >= other.y + other.height))
                return true
        }
        return false
    }

    function placementCandidates(outputName: string, x: real, y: real, width: real, height: real): var {
        const result = []
        for (const name of niriOutputNames()) {
            if (name === outputName)
                continue
            const other = niriLogicalRect(name)
            const minEdgeY = other.y - height + 1
            const maxEdgeY = other.y + other.height - 1
            const minEdgeX = other.x - width + 1
            const maxEdgeX = other.x + other.width - 1
            const freeEdgeY = Math.max(minEdgeY, Math.min(maxEdgeY, y))
            const freeEdgeX = Math.max(minEdgeX, Math.min(maxEdgeX, x))
            const alignY = [
                freeEdgeY,
                other.y,
                other.y + other.height - height,
                Math.round(other.y + (other.height - height) / 2)
            ]
            const alignX = [
                freeEdgeX,
                other.x,
                other.x + other.width - width,
                Math.round(other.x + (other.width - width) / 2)
            ]

            for (const y of alignY) {
                result.push(Qt.point(other.x - width, y))
                result.push(Qt.point(other.x + other.width, y))
            }
            for (const x of alignX) {
                result.push(Qt.point(x, other.y - height))
                result.push(Qt.point(x, other.y + other.height))
            }
        }
        return result
    }

    function nearestValidPlacement(outputName: string, x: real, y: real, width: real, height: real, threshold: real, force: bool): point {
        let best = Qt.point(x, y)
        let bestDistance = force ? Infinity : threshold
        for (const candidate of placementCandidates(outputName, x, y, width, height)) {
            if (monitorPositionOverlaps(outputName, candidate.x, candidate.y, width, height))
                continue
            const distance = Math.hypot(candidate.x - x, candidate.y - y)
            if (distance < bestDistance) {
                bestDistance = distance
                best = candidate
            }
        }
        return best
    }

    function monitorTouchesLayout(outputName: string, x: real, y: real, width: real, height: real): bool {
        const right = x + width
        const bottom = y + height
        for (const name of niriOutputNames()) {
            if (name === outputName)
                continue
            const other = niriLogicalRect(name)
            const otherRight = other.x + other.width
            const otherBottom = other.y + other.height
            const verticalOverlap = Math.min(bottom, otherBottom) - Math.max(y, other.y)
            const horizontalOverlap = Math.min(right, otherRight) - Math.max(x, other.x)
            if ((right === other.x || x === otherRight) && verticalOverlap > 0)
                return true
            if ((bottom === other.y || y === otherBottom) && horizontalOverlap > 0)
                return true
        }
        return false
    }

    function commitMonitorPosition(outputName: string, x: int, y: int, oldX: int, oldY: int): void {
        if (monitorLayoutBusy || !CompositorService.isNiri || !outputName.length)
            return
        if (x === oldX && y === oldY) {
            monitorPositionFinished(outputName, true)
            return
        }

        const stagedNames = niriOutputNames().slice().sort()
        const liveNames = liveNiriOutputNames()
        if (stagedNames.length !== liveNames.length
                || stagedNames.some((name, index) => name !== liveNames[index])) {
            monitorLayoutError = Translation.tr("The connected displays changed while you were arranging them. The layout was refreshed; drag again to apply a position.")
            syncMonitorLayoutSnapshot(true)
            monitorPositionFinished(outputName, false)
            return
        }

        monitorLayoutBusy = true
        monitorLayoutPreserveViewport = true
        monitorLayoutError = ""
        monitorLayoutWarning = monitorTouchesLayout(outputName, x, y,
            niriLogicalRect(outputName).width, niriLogicalRect(outputName).height)
            ? ""
            : Translation.tr("This output has a gap from the others. Niri allows it, but the pointer cannot cross that gap directly.")
        monitorLayoutInfo = Translation.tr("Saving monitor layout…")
        pendingLayoutOutput = outputName
        pendingLayoutNewX = x
        pendingLayoutNewY = y

        const layout = {}
        for (const name of niriOutputNames()) {
            const rect = niriLogicalRect(name)
            layout[name] = {
                x: name === outputName ? x : Math.round(rect.x),
                y: name === outputName ? y : Math.round(rect.y)
            }
        }
        monitorLayoutPersist.command = [root.nativeDispatchPath, "niri", "persist-layout", JSON.stringify(layout)]
        monitorLayoutPersist.running = true
    }

    function finishMonitorPositionTransaction(success: bool): void {
        const outputName = pendingLayoutOutput
        pendingLayoutOutput = ""
        monitorLayoutAwaitingReload = false
        monitorLayoutBusy = false
        if (!success)
            monitorLayoutPreserveViewport = false
        syncMonitorLayoutSnapshot(true)
        monitorPositionFinished(outputName, success)
    }

    Process {
        id: monitorLayoutPersist
        stdout: StdioCollector { id: monitorLayoutPersistOut }
        stderr: StdioCollector { id: monitorLayoutPersistErr }
        onExited: exitCode => {
            if (exitCode === 0) {
                root.monitorLayoutError = ""
                root.monitorLayoutInfo = Translation.tr("Applying monitor layout…")
                root.monitorLayoutAwaitingReload = true
                root.monitorLayoutReloadAttempts = 0
                NiriService.fetchOutputs()
                monitorLayoutRefresh.restart()
                return
            }

            root.monitorLayoutError = (monitorLayoutPersistErr.text || monitorLayoutPersistOut.text || Translation.tr("Could not save the monitor layout.")).trim()
            root.monitorLayoutInfo = ""
            root.finishMonitorPositionTransaction(false)
        }
    }

    Timer {
        id: monitorLayoutRefresh
        interval: 350
        repeat: false
        onTriggered: {
            if (!root.monitorLayoutAwaitingReload)
                return
            if (root.pendingMonitorPositionIsLive()) {
                root.monitorLayoutInfo = Translation.tr("Monitor layout saved.")
                root.finishMonitorPositionTransaction(true)
                return
            }

            root.monitorLayoutReloadAttempts++
            if (root.monitorLayoutReloadAttempts < 6) {
                root.monitorLayoutInfo = Translation.tr("Saved layout is waiting for Niri to refresh…")
                NiriService.fetchOutputs()
                monitorLayoutRefresh.restart()
                return
            }

            root.monitorLayoutError = Translation.tr("The layout was saved, but Niri did not report the new position in time. The editor was resynced with the compositor.")
            root.monitorLayoutInfo = ""
            root.finishMonitorPositionTransaction(false)
        }
    }

    Connections {
        target: NiriService
        function onOutputsChanged(): void {
            if (root.monitorLayoutAwaitingReload && root.pendingMonitorPositionIsLive()) {
                root.monitorLayoutInfo = Translation.tr("Monitor layout saved.")
                root.finishMonitorPositionTransaction(true)
                return
            }
            if (root.draggingLayoutOutput.length === 0 && !root.monitorLayoutBusy)
                layoutSnapshotRefresh.restart()
        }
    }

    // Embedded Utilities can create and destroy this page in the same turn.
    // An owned timer disappears with the page instead of calling a dead VM
    // context from an anonymous global callLater callback.
    Timer {
        id: layoutSnapshotRefresh
        interval: 0
        onTriggered: root.syncMonitorLayoutSnapshot(false)
    }
    Component.onCompleted: layoutSnapshotRefresh.restart()

    function desktopWidgetOutputNames(): var {
        const names = connectedScreenNames().slice()
        for (const name of DesktopWidgetLayout.savedOutputNames()) {
            if (name.length > 0 && !names.includes(name))
                names.push(name)
        }
        return names
    }

    function desktopWidgetBaseEnabled(descriptor): bool {
        return Boolean(DesktopWidgetLayout.baseValue(
            descriptor.key, "enable", descriptor.defaultOn ?? false))
    }

    function desktopWidgetEnabled(outputName: string, descriptor): bool {
        return DesktopWidgetLayout.enabled(outputName, descriptor.key,
            desktopWidgetBaseEnabled(descriptor))
    }

    function desktopWidgetHasOverrides(outputName: string, widgetKey: string): bool {
        const override = DesktopWidgetLayout.widgetOverride(outputName, widgetKey)
        return override !== null && Object.keys(override).length > 0
    }

    function configuredScreens(path: string): var {
        const raw = Config.getNestedValue(path, [])
        const names = connectedScreenNames()
        let selected = []
        for (let i = 0; i < (raw?.length ?? 0); i++) {
            const name = String(raw[i] ?? "")
            if (name.length > 0 && names.includes(name) && !selected.includes(name))
                selected.push(name)
        }
        return selected
    }

    function allScreensEnabled(path: string): bool {
        const raw = Config.getNestedValue(path, [])
        return !raw || raw.length === 0
    }

    function surfaceEnabled(path: string, screenName: string): bool {
        if (allScreensEnabled(path))
            return true
        return configuredScreens(path).includes(screenName)
    }

    function visibilitySummary(path: string): string {
        if (allScreensEnabled(path))
            return Translation.tr("All monitors")
        const selected = configuredScreens(path)
        if (selected.length === 0)
            return Translation.tr("Saved outputs missing")
        if (selected.length === 1)
            return selected[0]
        return selected.length + Translation.tr(" monitors")
    }

    function setSurfaceAll(path: string): void {
        Config.setNestedValue(path, [])
    }

    function setSurfaceScreen(path: string, screenName: string, enabled: bool): void {
        const names = connectedScreenNames()
        if (!screenName || names.length === 0)
            return

        let current = configuredScreens(path)
        if (current.length === 0 && !enabled)
            current = names.slice()

        if (enabled) {
            if (!current.includes(screenName))
                current.push(screenName)
        } else {
            if (current.length <= 1 && current.includes(screenName))
                return
            current = current.filter(name => name !== screenName)
        }

        if (names.length > 0 && names.every(name => current.includes(name)))
            current = []
        Config.setNestedValue(path, current)
    }

    function setPathsToPrimary(paths: var): void {
        const primary = primaryScreenName()
        if (!primary)
            return
        let updates = {}
        for (let i = 0; i < paths.length; i++)
            updates[paths[i]] = [primary]
        Config.setNestedValues(updates)
    }

    function setPathsToAll(paths: var): void {
        let updates = {}
        for (let i = 0; i < paths.length; i++)
            updates[paths[i]] = []
        Config.setNestedValues(updates)
    }

    function surfacePaths(surfaces: var): var {
        let paths = []
        for (let i = 0; i < surfaces.length; i++)
            paths.push(surfaces[i].path)
        return paths
    }

    component PresetActions: RowLayout {
        required property var paths
        Layout.fillWidth: true
        spacing: Appearance.sizes.spacingSmall

        RippleButtonWithIcon {
            Layout.fillWidth: true
            materialIcon: "filter_1"
            mainText: Translation.tr("Primary only")
            onClicked: root.setPathsToPrimary(paths)
            StyledToolTip {
                text: Translation.tr("Restrict this whole group to the primary monitor.")
            }
        }

        RippleButtonWithIcon {
            Layout.fillWidth: true
            materialIcon: "select_all"
            mainText: Translation.tr("Show everywhere")
            onClicked: root.setPathsToAll(paths)
            StyledToolTip {
                text: Translation.tr("Clear monitor restrictions for this whole group.")
            }
        }
    }

    component MonitorInfoRow: Rectangle {
        required property var modelData
        required property int index
        readonly property var monitor: modelData
        readonly property string screenName: monitor?.name ?? ""
        readonly property bool primary: screenName === root.primaryScreenName()

        Layout.fillWidth: true
        implicitHeight: rowLayout.implicitHeight + Appearance.sizes.spacingMedium
        radius: SettingsMaterialPreset.groupRadius
        color: primary ? SettingsMaterialPreset.accentTint : SettingsMaterialPreset.controlSurface
        border.width: 0

        RowLayout {
            id: rowLayout
            anchors.fill: parent
            anchors.margins: Appearance.sizes.spacingSmall
            spacing: Appearance.sizes.spacingMedium

            MaterialSymbol {
                text: "monitor"
                iconSize: Appearance.font.pixelSize.hugeass
                color: primary ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colPrimary
                Layout.alignment: Qt.AlignVCenter
            }

            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                StyledText {
                    Layout.fillWidth: true
                    text: screenName || (Translation.tr("Monitor ") + (index + 1))
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.Medium
                    color: primary ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer1
                    elide: Text.ElideRight
                }

                StyledText {
                    Layout.fillWidth: true
                    text: root.monitorResolution(monitor)
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: primary ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colSubtext
                    opacity: primary ? 0.78 : 1
                    elide: Text.ElideRight
                }
            }

            StyledText {
                visible: primary
                text: Translation.tr("Primary")
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                color: Appearance.colors.colOnPrimaryContainer
                Layout.alignment: Qt.AlignVCenter
            }

            RippleButtonWithIcon {
                visible: !primary
                materialIcon: "low_priority"
                mainText: Translation.tr("Make primary")
                onClicked: if (screenName.length > 0) Config.setNestedValue("display.primaryMonitor", screenName)
            }
        }
    }

    component MonitorLayoutRect: Rectangle {
        id: monitorRect
        required property string outputName
        required property real canvasScale
        required property point canvasOffset

        readonly property var logical: root.niriLogicalRect(outputName)
        readonly property real logicalWidth: Math.max(1, Number(logical.width ?? 1920))
        readonly property real logicalHeight: Math.max(1, Number(logical.height ?? 1080))
        readonly property bool primary: outputName === root.primaryScreenName()
        property bool dragging: false
        property bool awaitingCommit: false
        property bool validPosition: true
        property point originalLogical: Qt.point(0, 0)
        property point rawLogical: Qt.point(0, 0)
        property point snappedLogical: Qt.point(0, 0)
        property real dragOriginCanvasX: 0
        property real dragOriginCanvasY: 0
        property real heldX: 0
        property real heldY: 0
        readonly property real baseCanvasX: Number(logical.x ?? 0) * canvasScale + canvasOffset.x
        readonly property real baseCanvasY: Number(logical.y ?? 0) * canvasScale + canvasOffset.y
        readonly property real snappedCanvasX: snappedLogical.x * canvasScale + canvasOffset.x
        readonly property real snappedCanvasY: snappedLogical.y * canvasScale + canvasOffset.y
        readonly property bool snapPreviewVisible: dragging && validPosition
            && (Math.abs(snappedLogical.x - rawLogical.x) > 0.5 || Math.abs(snappedLogical.y - rawLogical.y) > 0.5)

        x: (dragging || awaitingCommit) ? heldX : baseCanvasX
        y: (dragging || awaitingCommit) ? heldY : baseCanvasY
        width: Math.max(1, logicalWidth * canvasScale)
        height: Math.max(1, logicalHeight * canvasScale)
        radius: Appearance.rounding.normal
        z: dragging ? 20 : 1
        scale: dragging ? 1.025 : 1
        opacity: root.draggingLayoutOutput.length > 0 && root.draggingLayoutOutput !== outputName ? 0.72 : 1
        color: !validPosition
            ? Appearance.colors.colErrorContainer
            : dragging
                ? Appearance.colors.colPrimaryContainer
                : monitorHover.hovered
                    ? Appearance.colors.colLayer1Hover
                : primary
                    ? Appearance.colors.colSecondaryContainer
                    : Appearance.colors.colLayer1
        border.width: dragging || awaitingCommit ? 2 : 1
        border.color: !validPosition
            ? Appearance.colors.colError
            : dragging || awaitingCommit || primary
                ? Appearance.colors.colPrimary
                : SettingsMaterialPreset.groupBorderColor

        Behavior on color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
        Behavior on border.color { ColorAnimation { duration: Appearance.animation.elementMoveFast.duration } }
        Behavior on scale {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
        Behavior on opacity {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: 100 }
        }

        StyledRectangularShadow {
            target: monitorRect.dragging ? monitorRect : null
            visible: monitorRect.dragging
            z: -1
        }

        Rectangle {
            visible: monitorRect.snapPreviewVisible
            x: monitorRect.snappedCanvasX - monitorRect.x
            y: monitorRect.snappedCanvasY - monitorRect.y
            width: monitorRect.width
            height: monitorRect.height
            radius: monitorRect.radius
            color: Appearance.colors.colPrimaryContainer
            border.width: 2
            border.color: Appearance.colors.colPrimary
            opacity: 0.78
            z: -2
        }

        Rectangle {
            anchors.top: parent.top
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.topMargin: Appearance.sizes.spacingSmall / 2
            visible: monitorRect.width >= 100
            implicitWidth: dragHandleRow.implicitWidth + Appearance.sizes.spacingSmall * 2
            implicitHeight: dragHandleRow.implicitHeight + 2
            radius: Appearance.rounding.full
            color: monitorRect.dragging
                ? Appearance.colors.colPrimaryContainer
                : "transparent"
            opacity: monitorRect.dragging ? 0.74 : 1

            RowLayout {
                id: dragHandleRow
                anchors.centerIn: parent
                spacing: 2

                MaterialSymbol {
                    text: "drag_indicator"
                    iconSize: Appearance.font.pixelSize.smallest
                    color: monitorRect.dragging ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                }
            }
        }

        Connections {
            target: root
            function onMonitorPositionFinished(name, success): void {
                if (name !== monitorRect.outputName)
                    return
                monitorRect.awaitingCommit = false
                monitorRect.validPosition = true
                if (!success) {
                    monitorRect.heldX = monitorRect.baseCanvasX
                    monitorRect.heldY = monitorRect.baseCanvasY
                }
            }
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: Math.max(0, parent.width - Appearance.sizes.spacingMedium * 2)
            spacing: 1

            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                visible: monitorRect.width >= 48 && monitorRect.height >= 20
                spacing: Appearance.sizes.spacingSmall / 2

                MaterialSymbol {
                    text: primary ? "star" : "monitor"
                    iconSize: root.settingsFormPreview ? Appearance.font.pixelSize.large : Appearance.font.pixelSize.normal
                    color: !monitorRect.validPosition
                        ? Appearance.colors.colOnErrorContainer
                        : primary ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colPrimary
                }

                StyledText {
                    text: monitorRect.outputName
                    font.pixelSize: root.settingsFormPreview ? Appearance.font.pixelSize.small : Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: !monitorRect.validPosition
                        ? Appearance.colors.colOnErrorContainer
                        : primary ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer1
                    elide: Text.ElideMiddle
                    Layout.maximumWidth: Math.max(24, monitorRect.width - 34)
                }
            }

            StyledText {
                Layout.alignment: Qt.AlignHCenter
                visible: (monitorRect.width < 48 || monitorRect.height < 20)
                    && monitorRect.width >= 14 && monitorRect.height >= 14
                text: String(root.niriOutputNames().indexOf(monitorRect.outputName) + 1)
                font.pixelSize: Appearance.font.pixelSize.smallest
                color: monitorRect.primary ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer1
            }

            StyledText {
                Layout.alignment: Qt.AlignHCenter
                visible: (!root.embeddedArrangementOnly || root.settingsFormPreview)
                    && monitorRect.width >= 54 && monitorRect.height >= 44
                text: Math.round(monitorRect.logicalWidth) + "×" + Math.round(monitorRect.logicalHeight)
                font.pixelSize: root.settingsFormPreview ? Appearance.font.pixelSize.smaller : Appearance.font.pixelSize.smallest
                font.family: Appearance.font.family.numbers
                color: !monitorRect.validPosition
                    ? Appearance.colors.colOnErrorContainer
                    : primary ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colSubtext
            }

            Rectangle {
                Layout.alignment: Qt.AlignHCenter
                visible: monitorRect.dragging && monitorRect.width >= 116 && monitorRect.height >= 82
                implicitWidth: positionLabel.implicitWidth + Appearance.sizes.spacingMedium
                implicitHeight: positionLabel.implicitHeight + Appearance.sizes.spacingSmall / 2
                radius: Appearance.rounding.full
                color: monitorRect.validPosition
                    ? Appearance.colors.colPrimaryContainer
                    : Appearance.colors.colErrorContainer

                StyledText {
                    id: positionLabel
                    anchors.centerIn: parent
                    text: monitorRect.validPosition
                        ? Math.round(monitorRect.snappedLogical.x) + ", " + Math.round(monitorRect.snappedLogical.y)
                        : Translation.tr("Invalid placement")
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Medium
                    color: monitorRect.validPosition ? Appearance.colors.colPrimary : Appearance.colors.colOnErrorContainer
                }
            }
        }

        MouseArea {
            anchors.fill: parent
            enabled: !root.monitorLayoutBusy && root.niriOutputNames().length > 1
            acceptedButtons: Qt.LeftButton
            onPressedChanged: root.tileMousePressed = pressed
            onCanceled: root.tileMousePressed = false
        }

        HoverHandler {
            id: monitorHover
            enabled: !root.monitorLayoutBusy && root.niriOutputNames().length > 1
            cursorShape: monitorDrag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
        }

        DragHandler {
            id: monitorDrag
            target: null
            enabled: !root.monitorLayoutBusy && root.niriOutputNames().length > 1
            acceptedButtons: Qt.LeftButton
            grabPermissions: PointerHandler.CanTakeOverFromAnything

            onActiveChanged: {
                if (active) {
                    monitorRect.dragging = true
                    root.draggingLayoutOutput = monitorRect.outputName
                    monitorRect.awaitingCommit = false
                    monitorRect.originalLogical = Qt.point(Number(monitorRect.logical.x ?? 0), Number(monitorRect.logical.y ?? 0))
                    monitorRect.rawLogical = monitorRect.originalLogical
                    monitorRect.snappedLogical = monitorRect.originalLogical
                    monitorRect.dragOriginCanvasX = monitorRect.baseCanvasX
                    monitorRect.dragOriginCanvasY = monitorRect.baseCanvasY
                    monitorRect.heldX = monitorRect.dragOriginCanvasX
                    monitorRect.heldY = monitorRect.dragOriginCanvasY
                    monitorRect.validPosition = true
                    root.monitorLayoutError = ""
                    root.monitorLayoutInfo = ""
                    root.monitorLayoutWarning = ""
                    return
                }

                if (!monitorRect.dragging)
                    return

                const rawX = monitorRect.rawLogical.x
                const rawY = monitorRect.rawLogical.y
                let finalPosition = monitorRect.snappedLogical
                const finalIsValid = !root.monitorPositionOverlaps(
                        monitorRect.outputName, finalPosition.x, finalPosition.y,
                        monitorRect.logicalWidth, monitorRect.logicalHeight)

                if (!finalIsValid) {
                    finalPosition = root.nearestValidPlacement(
                        monitorRect.outputName, rawX, rawY,
                        monitorRect.logicalWidth, monitorRect.logicalHeight,
                        Infinity, true)
                }

                const validFinal = !root.monitorPositionOverlaps(
                        monitorRect.outputName, finalPosition.x, finalPosition.y,
                        monitorRect.logicalWidth, monitorRect.logicalHeight)

                monitorRect.dragging = false
                root.draggingLayoutOutput = ""
                if (!validFinal) {
                    monitorRect.awaitingCommit = false
                    monitorRect.heldX = monitorRect.baseCanvasX
                    monitorRect.heldY = monitorRect.baseCanvasY
                    monitorRect.validPosition = true
                    root.monitorLayoutError = Translation.tr("Monitors cannot overlap. Move this display beside or away from the others.")
                    return
                }

                const newX = Math.round(finalPosition.x)
                const newY = Math.round(finalPosition.y)
                monitorRect.snappedLogical = Qt.point(newX, newY)
                monitorRect.heldX = newX * monitorRect.canvasScale + monitorRect.canvasOffset.x
                monitorRect.heldY = newY * monitorRect.canvasScale + monitorRect.canvasOffset.y
                monitorRect.awaitingCommit = newX !== monitorRect.originalLogical.x || newY !== monitorRect.originalLogical.y
                root.commitMonitorPosition(monitorRect.outputName, newX, newY,
                    monitorRect.originalLogical.x, monitorRect.originalLogical.y)
            }

            onTranslationChanged: {
                if (!active || monitorRect.canvasScale <= 0)
                    return

                const margin = Appearance.sizes.spacingSmall
                monitorRect.heldX = ArrangementViewport.dragCoordinate(monitorRect.dragOriginCanvasX,
                    translation.x, monitorRect.parent.width, monitorRect.width, margin)
                monitorRect.heldY = ArrangementViewport.dragCoordinate(monitorRect.dragOriginCanvasY,
                    translation.y, monitorRect.parent.height, monitorRect.height, margin)

                const rawX = Math.round((monitorRect.heldX - monitorRect.canvasOffset.x) / monitorRect.canvasScale)
                const rawY = Math.round((monitorRect.heldY - monitorRect.canvasOffset.y) / monitorRect.canvasScale)
                monitorRect.rawLogical = Qt.point(rawX, rawY)

                const snapThreshold = Math.max(96, 22 / monitorRect.canvasScale)
                const candidate = root.nearestValidPlacement(
                    monitorRect.outputName, rawX, rawY,
                    monitorRect.logicalWidth, monitorRect.logicalHeight,
                    snapThreshold, false)
                monitorRect.snappedLogical = candidate
                monitorRect.validPosition = !root.monitorPositionOverlaps(
                    monitorRect.outputName, candidate.x, candidate.y,
                    monitorRect.logicalWidth, monitorRect.logicalHeight)
            }

            onCanceled: {
                monitorRect.dragging = false
                root.draggingLayoutOutput = ""
                monitorRect.awaitingCommit = false
                monitorRect.validPosition = true
                monitorRect.heldX = monitorRect.baseCanvasX
                monitorRect.heldY = monitorRect.baseCanvasY
            }
        }
    }

    component SurfaceVisibilityBlock: Rectangle {
        required property var surface
        readonly property real leadingWidth: Appearance.font.pixelSize.hugeass + Appearance.sizes.spacingLarge
        readonly property bool allOutputs: root.allScreensEnabled(surface.path)

        Layout.fillWidth: true
        implicitHeight: surfaceLayout.implicitHeight + Appearance.sizes.spacingLarge * 2
        radius: SettingsMaterialPreset.groupRadius
        color: SettingsMaterialPreset.controlSurface
        border.width: 0

        ColumnLayout {
            id: surfaceLayout
            anchors.fill: parent
            anchors.margins: Appearance.sizes.spacingLarge
            spacing: Appearance.sizes.spacingSmall

            RowLayout {
                Layout.fillWidth: true
                spacing: Appearance.sizes.spacingMedium

                Rectangle {
                    implicitWidth: leadingWidth
                    implicitHeight: leadingWidth
                    radius: Appearance.rounding.small
                    color: allOutputs ? Appearance.colors.colSecondaryContainer : Appearance.colors.colPrimaryContainer
                    Layout.alignment: Qt.AlignTop

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: surface.icon
                        iconSize: Appearance.font.pixelSize.hugeass
                        color: allOutputs ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnPrimaryContainer
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: Appearance.sizes.spacingSmall

                        StyledText {
                            Layout.fillWidth: true
                            text: surface.title
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            implicitWidth: summaryText.implicitWidth + Appearance.sizes.spacingMedium
                            implicitHeight: summaryText.implicitHeight + Appearance.sizes.spacingSmall
                            radius: Appearance.rounding.full
                            color: allOutputs ? Appearance.colors.colSecondaryContainer : Appearance.colors.colPrimaryContainer
                            Layout.alignment: Qt.AlignVCenter

                            StyledText {
                                id: summaryText
                                anchors.centerIn: parent
                                text: root.visibilitySummary(surface.path)
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: allOutputs ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnPrimaryContainer
                            }
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: surface.description
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                    }
                }
            }

            StyledText {
                Layout.fillWidth: true
                Layout.leftMargin: leadingWidth + Appearance.sizes.spacingMedium
                text: surface.selectionLabel ?? Translation.tr("Visible on")
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                color: Appearance.colors.colSubtext
            }

            Flow {
                Layout.fillWidth: true
                Layout.leftMargin: leadingWidth + Appearance.sizes.spacingMedium
                spacing: Appearance.sizes.spacingSmall / 2

                SelectionGroupButton {
                    leftmost: true
                    rightmost: true
                    buttonIcon: "select_all"
                    buttonText: Translation.tr("All outputs")
                    toggled: allOutputs
                    onClicked: root.setSurfaceAll(surface.path)
                }

                Repeater {
                    model: root.connectedScreenNames()

                    SelectionGroupButton {
                        required property var modelData
                        readonly property string screenName: String(modelData ?? "")
                        leftmost: true
                        rightmost: true
                        buttonIcon: "monitor"
                        buttonText: screenName
                        toggled: root.surfaceEnabled(surface.path, screenName)
                        onClicked: root.setSurfaceScreen(surface.path, screenName, !toggled)
                    }
                }
            }
        }
    }

    component DesktopWidgetOutputBlock: Rectangle {
        id: outputBlock
        required property string outputName
        readonly property bool connected: root.connectedScreenNames().includes(outputName)
        readonly property bool primary: outputName === root.primaryScreenName()
        readonly property bool hasOverrides: DesktopWidgetLayout.outputRecord(outputName) !== null
        readonly property bool globallyVisible: DesktopWidgetLayout.outputAllowed(outputName)

        Layout.fillWidth: true
        implicitHeight: outputColumn.implicitHeight + Appearance.sizes.spacingLarge * 2
        radius: SettingsMaterialPreset.groupRadius
        color: outputBlock.primary ? SettingsMaterialPreset.accentTint : SettingsMaterialPreset.controlSurface
        border.width: 0

        ColumnLayout {
            id: outputColumn
            anchors.fill: parent
            anchors.margins: Appearance.sizes.spacingLarge
            spacing: Appearance.sizes.spacingSmall / 2

            RowLayout {
                Layout.fillWidth: true
                spacing: Appearance.sizes.spacingSmall

                MaterialSymbol {
                    text: "monitor"
                    iconSize: Appearance.font.pixelSize.large
                    color: outputBlock.primary
                        ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                }

                StyledText {
                    Layout.fillWidth: true
                    text: outputBlock.outputName
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.Medium
                    color: Appearance.colors.colOnLayer1
                    elide: Text.ElideRight
                }

                StyledText {
                    visible: !outputBlock.connected
                    text: Translation.tr("Disconnected")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colError
                }

                StyledText {
                    visible: !outputBlock.globallyVisible
                    text: Translation.tr("Desktop widgets") + ": " + Translation.tr("Disabled")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colError
                }

                RippleButtonWithIcon {
                    visible: outputBlock.hasOverrides
                    materialIcon: "restart_alt"
                    mainText: Translation.tr("Reset")
                    onClicked: DesktopWidgetLayout.clearOutput(outputBlock.outputName)
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: width >= 520 ? 2 : 1
                uniformCellWidths: false
                columnSpacing: 12
                rowSpacing: 4

                Repeater {
                    model: root.desktopWidgetDescriptors

                    RowLayout {
                        id: widgetOutputRow
                        required property var modelData
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        spacing: Appearance.sizes.spacingSmall

                        SettingsSwitch {
                            Layout.fillWidth: true
                            enabled: outputBlock.globallyVisible
                            enableSettingsSearch: false
                            autoToggle: false
                            buttonIcon: widgetOutputRow.modelData.icon
                            text: widgetOutputRow.modelData.title
                            description: outputBlock.outputName
                            checked: root.desktopWidgetEnabled(
                                outputBlock.outputName, widgetOutputRow.modelData)
                            onToggledByUser: checked => DesktopWidgetLayout.setEnabled(
                                outputBlock.outputName, widgetOutputRow.modelData.key, checked)
                        }

                        RippleButton {
                            visible: root.desktopWidgetHasOverrides(
                                outputBlock.outputName, widgetOutputRow.modelData.key)
                            implicitWidth: 36
                            implicitHeight: 36
                            buttonRadius: Appearance.rounding.full
                            colBackground: "transparent"
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            colRipple: Appearance.colors.colLayer2Active
                            onClicked: DesktopWidgetLayout.clearWidget(
                                outputBlock.outputName, widgetOutputRow.modelData.key)
                            contentItem: MaterialSymbol {
                                anchors.centerIn: parent
                                text: "undo"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colOnLayer1
                            }
                            StyledToolTip { text: Translation.tr("Reset") }
                        }
                    }
                }
            }
        }
    }

    SettingsCardSection {
        id: monitorArrangementCard
        settingsTaskSection: "outputs"
        visible: CompositorService.isNiri
        expanded: true
        flatEmbedded: root.settingsFormPreview
        collapsible: root.arrangementChromeVisible
        showHeader: root.arrangementChromeVisible
        enableSettingsSearch: root.arrangementChromeVisible
        icon: "screen_rotation_alt"
        title: Translation.tr("Monitor arrangement")

        SettingsGroup {
            flatEmbedded: root.settingsFormPreview
            NoticeBox {
                id: monitorArrangementNotice
                visible: root.arrangementChromeVisible
                Layout.fillWidth: true
                materialIcon: "drag_pan"
                text: root.embeddedArrangementOnly
                    ? (root.niriOutputNames().length > 1
                        ? Translation.tr("Drag to arrange.")
                        : Translation.tr("One display connected."))
                    : (root.niriOutputNames().length > 1
                        ? Translation.tr("Drag displays to match your desk. Nearby edges and alignments snap automatically. Gaps are allowed, but Niri's pointer only crosses directly adjacent outputs.")
                        : Translation.tr("Connect another display to arrange monitor positions."))
            }

            Rectangle {
                id: monitorLayoutCanvas
                objectName: "monitorArrangementCanvas"
                Layout.fillWidth: true
                implicitHeight: root.embeddedArrangementOnly
                    ? root.arrangementCanvasHeight
                    : root.settingsArrangementCanvasHeight
                radius: root.embeddedArrangementOnly ? 14 : Appearance.rounding.normal
                color: root.settingsFormPreview
                    ? Appearance.colors.colLayer0
                    : (root.embeddedArrangementOnly
                        ? ColorUtils.tonalStep(Appearance.colors.colLayer0Base,
                            Appearance.colors.colLayer0Base.hslLightness > 0.86 ? -0.022 : 0.022, 1.04)
                        : Appearance.colors.colLayer1)
                border.width: 0
                clip: true

                readonly property var layoutBounds: root.monitorLayoutBounds()
                readonly property real worldPaddingX: root.settingsFormPreview
                    ? Math.max(160, layoutBounds.width * 0.10)
                    : Math.max(240, layoutBounds.width * 0.12)
                readonly property real worldPaddingY: root.settingsFormPreview
                    ? Math.max(140, layoutBounds.height * 0.18)
                    : Math.max(180, layoutBounds.height * 0.28)
                readonly property var bounds: ({
                    minX: layoutBounds.minX - worldPaddingX,
                    minY: layoutBounds.minY - worldPaddingY,
                    width: layoutBounds.width + worldPaddingX * 2,
                    height: layoutBounds.height + worldPaddingY * 2
                })
                readonly property real innerPadding: Appearance.sizes.spacingLarge
                readonly property real fitScale: {
                    // Increasing the canvas height in Utilities keeps the 252 px fit-height budget;
                    // in Settings form preview, scale generously to fill the full-width canvas cleanly.
                    const tileFitHeight = (root.embeddedArrangementOnly && !root.settingsFormPreview)
                        ? Math.min(height, 252) : height
                    return ArrangementViewport.fitScale(bounds, width, tileFitHeight, innerPadding)
                }
                readonly property real canvasScale: Math.max(
                    Number.EPSILON, fitScale * root.arrangementVisualScale * zoomFactor)
                property real zoomFactor: 1
                property point panOffset: Qt.point(0, 0)
                readonly property bool viewportEditable: !root.monitorLayoutBusy && root.draggingLayoutOutput.length === 0
                readonly property var centeredOffset: ArrangementViewport.centeredOffset(
                    bounds, width, height, canvasScale)
                readonly property point canvasOffset: Qt.point(
                    centeredOffset.x + panOffset.x, centeredOffset.y + panOffset.y)
                onLayoutBoundsChanged: panTo(panOffset.x, panOffset.y)
                onWidthChanged: panTo(panOffset.x, panOffset.y)
                onHeightChanged: panTo(panOffset.x, panOffset.y)
                onViewportEditableChanged: if (viewportEditable) panTo(panOffset.x, panOffset.y)

                function panTo(x: real, y: real): void {
                    if (!viewportEditable)
                        return
                    const bounded = ArrangementViewport.boundedPan(
                        x, y, layoutBounds, width, height, canvasScale)
                    panOffset = Qt.point(bounded.x, bounded.y)
                }

                function zoomAt(factor: real, x: real, y: real): void {
                    if (!viewportEditable)
                        return
                    const nextZoom = Math.max(1, Math.min(8, zoomFactor * factor))
                    const nextScale = canvasScale * nextZoom / zoomFactor
                    const center = ArrangementViewport.centeredOffset(bounds, width, height, nextScale)
                    const pan = ArrangementViewport.zoomPan(x, y, canvasScale, nextScale, canvasOffset, center)
                    zoomFactor = nextZoom
                    panTo(pan.x, pan.y)
                }

                function fitOutputs(): void {
                    if (!viewportEditable)
                        return
                    root.monitorLayoutViewportBounds = root.boundsForLayout(root.monitorLayoutSnapshot)
                    zoomFactor = 1
                    panOffset = Qt.point(0, 0)
                }

                // In the embedded Utilities tab, plain touchpad/wheel gestures
                // belong to SwipeView: sideways gestures switch tabs instead of
                // panning the miniature monitor canvas. Ctrl+wheel still zooms
                // and Shift+wheel remains an optional precision pan shortcut.
                MouseArea {
                    anchors.fill: parent
                    acceptedButtons: Qt.NoButton
                    onWheel: wheel => {
                        if (!monitorLayoutCanvas.viewportEditable
                                || (root.embeddedArrangementOnly && wheel.modifiers === Qt.NoModifier)) {
                            wheel.accepted = false
                            return
                        }
                        if (wheel.modifiers & Qt.ControlModifier) {
                            monitorLayoutCanvas.zoomAt(wheel.angleDelta.y > 0 ? 1.2 : 1 / 1.2, wheel.x, wheel.y)
                        } else {
                            monitorLayoutCanvas.panTo(
                                monitorLayoutCanvas.panOffset.x + wheel.angleDelta.x / 4,
                                monitorLayoutCanvas.panOffset.y + wheel.angleDelta.y / 4)
                        }
                        wheel.accepted = true
                    }
                }

                Rectangle {
                    anchors.fill: parent
                    color: "transparent"
                    border.width: 0

                    // Background-only mouse drag pans the viewport. Keep this
                    // behind monitor tiles and the zoom buttons so their own
                    // drag/click handlers retain priority. Touch gestures remain
                    // available to the containing SwipeView for tab navigation.
                    MouseArea {
                        id: backgroundPanMouse
                        anchors.fill: parent
                        enabled: monitorLayoutCanvas.viewportEditable
                        acceptedButtons: root.embeddedArrangementOnly
                            ? (Qt.LeftButton | Qt.MiddleButton) : Qt.MiddleButton
                        preventStealing: true
                        property point origin: Qt.point(0, 0)
                        property point pressPos: Qt.point(0, 0)
                        onPressed: mouse => {
                            origin = monitorLayoutCanvas.panOffset
                            pressPos = Qt.point(mouse.x, mouse.y)
                        }
                        onPositionChanged: mouse => {
                            if (pressed && !viewportPan.active && root.draggingLayoutOutput.length === 0) {
                                monitorLayoutCanvas.panTo(
                                    origin.x + (mouse.x - pressPos.x),
                                    origin.y + (mouse.y - pressPos.y))
                            }
                        }
                    }
                    HoverHandler {
                        id: viewportHover
                        enabled: root.embeddedArrangementOnly && monitorLayoutCanvas.viewportEditable
                        acceptedDevices: PointerDevice.Mouse
                        cursorShape: (viewportPan.active || backgroundPanMouse.pressed) ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                    }
                    PointHandler {
                        id: canvasMousePress
                        enabled: root.embeddedArrangementOnly && monitorLayoutCanvas.viewportEditable
                        acceptedDevices: PointerDevice.Mouse
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                    }
                    DragHandler {
                        id: viewportPan
                        target: null
                        acceptedDevices: PointerDevice.Mouse
                        acceptedButtons: root.embeddedArrangementOnly
                            ? (Qt.LeftButton | Qt.MiddleButton) : Qt.MiddleButton
                        enabled: monitorLayoutCanvas.viewportEditable
                        grabPermissions: PointerHandler.CanTakeOverFromAnything
                        property point origin: Qt.point(0, 0)
                        onActiveChanged: if (active) origin = monitorLayoutCanvas.panOffset
                        onTranslationChanged: if (active)
                            monitorLayoutCanvas.panTo(origin.x + translation.x, origin.y + translation.y)
                    }
                    Repeater {
                        model: 5
                        Rectangle {
                            required property int index
                            x: (index + 1) * parent.width / 6
                            width: 1
                            height: parent.height
                            color: Appearance.colors.colOutlineVariant
                            opacity: 0.08
                        }
                    }

                    Repeater {
                        model: 3
                        Rectangle {
                            required property int index
                            y: (index + 1) * parent.height / 4
                            height: 1
                            width: parent.width
                            color: Appearance.colors.colOutlineVariant
                            opacity: 0.08
                        }
                    }
                }

                Repeater {
                    model: root.niriOutputNames()

                    MonitorLayoutRect {
                        required property var modelData
                        outputName: String(modelData)
                        canvasScale: monitorLayoutCanvas.canvasScale
                        canvasOffset: monitorLayoutCanvas.canvasOffset
                    }
                }

                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: Appearance.sizes.spacingSmall
                    z: 30
                    implicitWidth: viewportControlsRow.implicitWidth + (root.embeddedArrangementOnly ? 6 : 0)
                    implicitHeight: viewportControlsRow.implicitHeight + (root.embeddedArrangementOnly ? 6 : 0)
                    radius: Appearance.rounding.full
                    color: root.embeddedArrangementOnly
                        ? Appearance.colors.colLayer0Base
                        : "transparent"

                    Row {
                        id: viewportControlsRow
                        anchors.centerIn: parent
                        spacing: 2
                        Repeater {
                            model: ["zoom_out", "fit_screen", "zoom_in"]
                            delegate: RippleButton {
                                id: viewportAction
                                required property int index
                                required property string modelData
                                objectName: "monitorViewportAction" + index
                                implicitWidth: root.embeddedArrangementOnly ? 30 : 34
                                implicitHeight: implicitWidth
                                buttonRadius: Appearance.rounding.full
                                colBackground: root.embeddedArrangementOnly ? "transparent" : Appearance.colors.colLayer1
                                colBackgroundHover: Appearance.colors.colLayer1Hover
                                colRipple: Appearance.colors.colLayer1Active
                                enabled: monitorLayoutCanvas.viewportEditable
                                    && (index === 1 || (index === 0 ? monitorLayoutCanvas.zoomFactor > 1 : monitorLayoutCanvas.zoomFactor < 8))
                                onClicked: {
                                    if (index === 1) monitorLayoutCanvas.fitOutputs()
                                    else monitorLayoutCanvas.zoomAt(index === 0 ? 1 / 1.4 : 1.4,
                                        monitorLayoutCanvas.width / 2, monitorLayoutCanvas.height / 2)
                                }
                                contentItem: MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: viewportAction.modelData
                                    iconSize: root.embeddedArrangementOnly ? 17 : Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledToolTip {
                                    text: index === 0 ? Translation.tr("Zoom out")
                                        : index === 1 ? Translation.tr("Recenter monitor layout") : Translation.tr("Zoom in")
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.margins: Appearance.sizes.spacingSmall
                    z: 25
                    visible: root.embeddedArrangementOnly && !root.monitorLayoutBusy
                    implicitWidth: embeddedSummaryRow.implicitWidth + 14
                    implicitHeight: 24
                    radius: 12
                    color: Appearance.colors.colLayer0Base

                    RowLayout {
                        id: embeddedSummaryRow
                        anchors.centerIn: parent
                        spacing: 5
                        MaterialSymbol {
                            text: root.niriOutputNames().length > 1 ? "drag_pan" : "monitor"
                            iconSize: 13
                            color: Appearance.colors.colPrimary
                        }
                        StyledText {
                            readonly property int countOutputs: root.niriOutputNames().length
                            text: countOutputs > 1
                                ? Translation.tr("%1 displays · Drag to arrange").arg(countOutputs)
                                : (root.primaryScreenName().length > 0
                                    ? Translation.tr("1 display · %1").arg(root.primaryScreenName())
                                    : Translation.tr("1 display connected."))
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colOnLayer0
                        }
                    }
                }

                Rectangle {
                    anchors.left: parent.left
                    anchors.bottom: parent.bottom
                    anchors.margins: Appearance.sizes.spacingSmall
                    visible: root.monitorLayoutBusy
                    implicitWidth: busyRow.implicitWidth + Appearance.sizes.spacingMedium * 2
                    implicitHeight: busyRow.implicitHeight + Appearance.sizes.spacingSmall
                    radius: Appearance.rounding.full
                    color: Appearance.colors.colPrimaryContainer

                    RowLayout {
                        id: busyRow
                        anchors.centerIn: parent
                        spacing: Appearance.sizes.spacingSmall / 2

                        MaterialSymbol {
                            text: "sync"
                            iconSize: Appearance.font.pixelSize.small
                            color: Appearance.colors.colOnPrimaryContainer
                        }

                        StyledText {
                            text: root.monitorLayoutInfo
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnPrimaryContainer
                        }
                    }
                }
            }

            SettingsNote {
                visible: root.monitorLayoutError.length > 0
                warning: true
                icon: "error"
                text: root.monitorLayoutError
            }

            SettingsNote {
                visible: root.monitorLayoutWarning.length > 0
                warning: true
                icon: "link_off"
                text: root.monitorLayoutWarning
            }

            SettingsNote {
                visible: !root.monitorLayoutBusy && root.monitorLayoutError.length === 0 && root.monitorLayoutInfo.length > 0
                icon: "check_circle"
                text: root.monitorLayoutInfo
            }
        }
    }

    SettingsCardSection {
        settingsTaskSection: "outputs"
        visible: !root.embeddedArrangementOnly
        expanded: true
        icon: "monitor"
        title: Translation.tr("Connected outputs")

        SettingsGroup {
            ConfigSelectionArray {
                fillWidthSegments: true
                currentValue: Config.options?.display?.primaryMonitor ?? ""
                onSelected: newValue => Config.setNestedValue("display.primaryMonitor", newValue)
                options: root.monitorOptions()
            }

            Repeater {
                model: Quickshell.screens

                MonitorInfoRow {}
            }
        }
    }

    SettingsCardSection {
        settingsTaskSection: "surfaces"
        visible: !root.embeddedArrangementOnly
        expanded: true
        icon: "web_asset"
        title: Translation.tr("Shell surfaces")

        SettingsGroup {
            PresetActions {
                paths: root.surfacePaths(root.iiSurfaces)
            }

            Repeater {
                model: root.iiSurfaces

                SurfaceVisibilityBlock {
                    required property var modelData
                    surface: modelData
                }
            }
        }
    }

    SettingsCardSection {
        settingsTaskSection: "widgets"
        visible: !root.embeddedArrangementOnly
        expanded: true
        icon: "widgets"
        title: Translation.tr("Desktop widgets per output")

        SettingsGroup {
            SurfaceVisibilityBlock {
                surface: root.desktopWidgetSurface
            }

            Repeater {
                model: root.desktopWidgetOutputNames()

                DesktopWidgetOutputBlock {
                    required property var modelData
                    outputName: String(modelData)
                }
            }
        }
    }

    SettingsCardSection {
        settingsTaskSection: "popups"
        visible: !root.embeddedArrangementOnly
        expanded: true
        icon: "notifications"
        title: Translation.tr("Notification & OSD popups")

        SettingsGroup {
            PresetActions {
                paths: root.surfacePaths(root.sharedSurfaces)
            }

            Repeater {
                model: root.sharedSurfaces

                SurfaceVisibilityBlock {
                    required property var modelData
                    surface: modelData
                }
            }
        }
    }
}
