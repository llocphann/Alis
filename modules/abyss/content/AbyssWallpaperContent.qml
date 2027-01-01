pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import Quickshell.Widgets
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.modules.wallpaperLauncher

FocusScope {
    id: root
    objectName: "wallpaperLauncherContent"

    property string outputName: ""
    property string monitorName: outputName
    readonly property string targetMonitor: monitorName
    property bool embedded: true
    property bool stageMorphing: false
    property bool _pendingSessionAfterMorph: false
    property string dockEdge: "bottom"
    property bool _localTrayExpanded: true
    property string browseFolder: Config.options?.wallpapers?.directory ?? ""
    property string selectedColor: ""
    property bool favouritesOnly: false
    property string activeTab: GlobalStates.wallpaperLauncherMode === "animated" ? "animated" : "static"
    property bool _colorTabVisited: false
    property bool _effectsTabVisited: false
    onActiveTabChanged: {
        if (activeTab === "color")
            _colorTabVisited = true
        else if (activeTab === "effects")
            _effectsTabVisited = true
    }
    property string initialWallpaperPath: ""
    property bool _userPickedWallpaper: false
    property bool _currentInList: false
    property var undoStack: []
    property double _folderDialogClosedAtMs: 0

    readonly property var colorPalette: [
        { id: "", label: "All", swatch: "transparent" },
        { id: "red", label: "Red", swatch: "#ef4444" },
        { id: "orange", label: "Orange", swatch: "#f97316" },
        { id: "yellow", label: "Yellow", swatch: "#eab308" },
        { id: "green", label: "Green", swatch: "#22c55e" },
        { id: "cyan", label: "Cyan", swatch: "#06b6d4" },
        { id: "blue", label: "Blue", swatch: "#3b82f6" },
        { id: "purple", label: "Purple", swatch: "#a855f7" },
        { id: "pink", label: "Pink", swatch: "#ec4899" },
        { id: "monochrome", label: "Mono", swatch: "#94a3b8" }
    ]

    readonly property var transitionOptions: [
        { value: "alisMelt", label: Translation.tr("Liquid"), icon: "water" },
        { value: "wallfx", label: Translation.tr("Outline"), icon: "draw" },
        { value: "fade", label: Translation.tr("Fade"), icon: "motion_photos_on" },
        { value: "wipe", label: Translation.tr("Wipe"), icon: "left_panel_open" },
        { value: "grow", label: Translation.tr("Grow"), icon: "filter_center_focus" },
        { value: "outer", label: Translation.tr("Outer"), icon: "blur_circular" },
        { value: "random", label: Translation.tr("Random"), icon: "casino" }
    ]

    readonly property var schemeOptions: [
        { value: "auto", label: Translation.tr("Auto"), icon: "auto_awesome" },
        { value: "scheme-tonal-spot", label: Translation.tr("Tonal Spot"), icon: "palette" },
        { value: "scheme-expressive", label: Translation.tr("Expressive"), icon: "flare" },
        { value: "scheme-gradient", label: Translation.tr("Gradient"), icon: "blur_on" },
        { value: "scheme-fidelity", label: Translation.tr("Fidelity"), icon: "verified" },
        { value: "scheme-neutral", label: Translation.tr("Neutral"), icon: "tonality" },
        { value: "scheme-monochrome", label: Translation.tr("Monochrome"), icon: "filter_b_and_w" },
        { value: "scheme-content", label: Translation.tr("Content"), icon: "image" },
        { value: "scheme-rainbow", label: Translation.tr("Rainbow"), icon: "gradient" }
    ]

    readonly property string mode: GlobalStates.wallpaperLauncherMode
    readonly property string displayMode: mode
    readonly property var libraryEntries: mode === "animated" ? library.animatedEntries : library.staticEntries
    readonly property var entries: carousel.entries
    readonly property string selectionTarget: Wallpapers.currentSelectionTarget()
    readonly property string selectionMonitorName: (Config.options?.background?.multiMonitor?.enable ?? false) ? monitorName : ""
    readonly property string currentWallpaperPath: Wallpapers.currentWallpaperPathForTarget(selectionTarget, selectionMonitorName)
    readonly property int currentIndex: carousel.currentIndex
    readonly property int count: carousel.count
    readonly property string selectedPath: carousel.selectedPath
    readonly property bool loading: library.scanning
    readonly property bool initialScanPending: root.count === 0
        && (!library.hasCompletedScan || library.scanning || sessionInitDeferTimer.running)
        && GlobalStates.wallpaperLauncherSearchText.length === 0
        && root.selectedColor.length === 0
        && !root.favouritesOnly
    readonly property bool contentReady: !root.initialScanPending
    readonly property bool colorTagsPending: root.selectedColor.length > 0
        && library.colorTagsLoading
        && !library.hasColorTagsForCurrentScan
    property bool _unifiedEditLatched: GlobalStates.desktopEditMode
    readonly property string _desktopStageMode: root.outputName
        ? String(DesktopEditStage.stages?.[root.outputName]?.mode ?? "")
        : ""
    Connections {
        target: GlobalStates
        function onDesktopEditModeChanged(): void {
            if (GlobalStates.desktopEditMode)
                root._unifiedEditLatched = true
            else if (root._desktopStageMode !== "desktop")
                root._unifiedEditLatched = false
        }
        function onWallpaperLauncherOpenChanged(): void {
            if (GlobalStates.wallpaperLauncherOpen && !GlobalStates.desktopEditMode)
                root._unifiedEditLatched = false
        }
    }
    on_DesktopStageModeChanged: {
        if (!GlobalStates.desktopEditMode && root._desktopStageMode !== "desktop")
            root._unifiedEditLatched = false
    }
    readonly property bool isTrayExpanded: (GlobalStates.desktopEditMode || root._unifiedEditLatched)
        ? GlobalStates.stageTopDockVisualExpanded
        : root._localTrayExpanded
    readonly property bool showDockActions: (!GlobalStates.desktopEditMode && !root._unifiedEditLatched)
        || !GlobalStates.stageBottomDockVisualExpanded
    readonly property real _headerAvailWidth: width - (root.showDockActions ? 140 : 0)
    readonly property bool compactHeader: width > 0 && root._headerAvailWidth < 740
    readonly property bool ultraCompactHeader: width > 0 && root._headerAvailWidth < 560
    readonly property bool minimalHeader: width > 0 && root._headerAvailWidth < 370

    readonly property real desiredDockWidth: root.isTrayExpanded
        ? Math.round(Math.min(1320, Math.max(820, dock.implicitWidth + 32)))
        : Math.round(Math.min(1080, Math.max(360, dock.implicitWidth + 16)))
    readonly property real desiredDockHeight: Math.round(dock.implicitHeight + 4)

    implicitWidth: desiredDockWidth
    implicitHeight: desiredDockHeight
    focus: true

    signal closeRequested()

    function _extraScanRoots(): var {
        if (browseFolder)
            return []
        const candidates = []
        const defaultRoot = FileUtils.trimFileProtocol(Directories.wallpapersPath)
        const curDir = FileUtils.trimFileProtocol(FileUtils.parentDirectory(currentWallpaperPath))
        if (curDir && curDir !== defaultRoot) {
            const parentDir = FileUtils.trimFileProtocol(FileUtils.parentDirectory(curDir))
            const genericDirs = [
                "/",
                Directories.homePath,
                Directories.picturesPath,
                Directories.documentsPath,
                Directories.videosPath,
                Directories.downloadsPath
            ]
            const parentName = FileUtils.folderNameForPath(parentDir).toLowerCase()
            const curName = FileUtils.folderNameForPath(curDir)
            if (parentDir && !parentDir.startsWith("/tmp") && !genericDirs.includes(parentDir)
                    && (parentName.includes("wallpaper") || /^\d+[_\-\s]/.test(curName)))
                candidates.push(parentDir)
            candidates.push(curDir)
        }
        if (Wallpapers.effectiveDirectory)
            candidates.push(Wallpapers.effectiveDirectory)
        return candidates
    }

    function refreshLibrary(force = false): void {
        library.refresh(browseFolder || Directories.wallpapersPath, root._extraScanRoots(), force)
    }

    function focusPrimarySurface(): void {
        if (dock.searchInputItem)
            dock.searchInputItem.focus = false
        root.forceActiveFocus()
    }

    function setMode(nextMode: string): void {
        if (!["static", "animated"].includes(nextMode))
            return
        GlobalStates.wallpaperLauncherMode = nextMode
        root.activeTab = nextMode
        GlobalStates.wallpaperLauncherSearchText = ""
        root.focusPrimarySurface()
        syncIndexTimer.restart()
    }

    function toggleColorFilter(colorId: string): void {
        if (colorId)
            library.ensureColorTags()
        root.selectedColor = (root.selectedColor === colorId) ? "" : colorId
        root.focusPrimarySurface()
    }

    function applyPathLive(path: string): void {
        if (!path)
            return
        const prev = String(root.currentWallpaperPath ?? "")
        if (prev.length > 0 && prev !== path) {
            const nextUndo = root.undoStack.slice()
            if (nextUndo[nextUndo.length - 1] !== prev)
                nextUndo.push(prev)
            root.undoStack = nextUndo
        }
        Wallpapers.commitWallpaperPreview(path)
        Wallpapers.applySelectionTarget(path, selectionTarget, Appearance.m3colors.darkmode, selectionMonitorName)
        root.focusPrimarySurface()
    }

    function applyPath(path: string): void {
        if (!path)
            return
        if (GlobalStates.desktopEditMode) {
            if (GlobalStates.desktopEditEntryFocus === "wallpaper") {
                root.applyPathLive(path)
                GlobalStates.commitDesktopEditing(false)
            } else {
                root.applyPathLive(path)
            }
            return
        }
        Wallpapers.commitWallpaperPreview(path)
        Wallpapers.applySelectionTarget(path, selectionTarget, Appearance.m3colors.darkmode, selectionMonitorName)
        GlobalStates.wallpaperLauncherOpen = false
        root.closeRequested()
    }

    function undoLastWallpaper(): void {
        if (root.undoStack.length === 0)
            return
        const nextUndo = root.undoStack.slice()
        const prev = nextUndo.pop()
        root.undoStack = nextUndo
        if (prev) {
            Wallpapers.commitWallpaperPreview(prev)
            Wallpapers.applySelectionTarget(prev, selectionTarget, Appearance.m3colors.darkmode, selectionMonitorName)
            Qt.callLater(carousel.syncCurrentIndexAndPreview)
        }
        root.focusPrimarySurface()
    }

    function pickRandomWallpaper(): void {
        root._userPickedWallpaper = true
        const src = Wallpapers.randomWallpaperSource
        if (src === "custom") {
            Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, root.selectionMonitorName, root.selectionTarget)
            return
        }
        if (src === "favourites") {
            const allEntries = (root.libraryEntries ?? []).concat(carousel.fallbackEntries ?? [])
            const seen = Object.create(null)
            const favPool = []
            for (let i = 0; i < allEntries.length; ++i) {
                const entry = allEntries[i]
                const p = entry?.path ?? ""
                if (!p || seen[p])
                    continue
                if (Wallpapers.isFavourite(p)) {
                    seen[p] = true
                    favPool.push(entry)
                }
            }
            if (favPool.length > 0) {
                const currentPath = root.currentWallpaperPath
                const alt = favPool.filter(e => e.path !== currentPath)
                const pool = alt.length > 0 ? alt : favPool
                const chosen = pool[Math.floor(Math.random() * pool.length)]
                const filtered = carousel.filteredEntries ?? []
                const idx = filtered.findIndex(e => e?.path === chosen.path)
                if (idx >= 0) {
                    carousel.previewIndexNow(idx)
                } else {
                    Wallpapers.applySelectionTarget(chosen.path, root.selectionTarget, Appearance.m3colors.darkmode, root.selectionMonitorName)
                }
                return
            }
            Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, root.selectionMonitorName, root.selectionTarget)
            return
        }
        const list = carousel.filteredEntries ?? []
        if (list.length === 0) {
            Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, root.selectionMonitorName, root.selectionTarget)
            return
        }
        let chosenIndex = Math.floor(Math.random() * list.length)
        if (list.length > 1 && chosenIndex === carousel.currentIndex)
            chosenIndex = (chosenIndex + 1) % list.length
        carousel.previewIndexNow(chosenIndex)
    }

    function previewPath(path: string): void {
        root._userPickedWallpaper = true
        if (!path || path === root.currentWallpaperPath) {
            Wallpapers.cancelWallpaperPreview()
            root.focusPrimarySurface()
            return
        }
        Wallpapers.previewWallpaper(path, root.selectionMonitorName)
        root.focusPrimarySurface()
    }

    function toggleFavouriteKeepState(path: string, cardIndex = -1, viaKeyboard = false): void {
        if (!path)
            return
        const hasValidCurrent = carousel.currentIndex >= 0 && carousel.currentIndex < carousel.count
        carousel._pendingFavState = {
            index: hasValidCurrent ? carousel.currentIndex : carousel._trackedIndex,
            path: hasValidCurrent ? carousel.selectedPath : carousel._trackedPath,
            contentX: carousel.contentX,
            toggledIndex: cardIndex,
            toggledPath: root._normWallpaperPath(path),
            viaKeyboard: Boolean(viaKeyboard)
        }
        Wallpapers.toggleFavourite(path)
    }

    function _applyPendingCommit(): void {
        const previewed = Wallpapers.internalPreviewActive
            ? String(Wallpapers.internalPreviewPath ?? "")
            : ""
        const chosen = previewed.length > 0
            ? previewed
            : ((root._userPickedWallpaper && root._currentInList) ? String(root.selectedPath ?? "") : "")
        if (chosen.length > 0 && chosen !== root.currentWallpaperPath) {
            Wallpapers.commitWallpaperPreview(chosen)
            Wallpapers.applySelectionTarget(chosen, selectionTarget, Appearance.m3colors.darkmode, selectionMonitorName)
        } else {
            Wallpapers.cancelWallpaperPreview()
        }
    }

    function _applyPendingCancel(): void {
        Wallpapers.cancelWallpaperPreview()
        if (root.initialWallpaperPath.length > 0 && root.currentWallpaperPath !== root.initialWallpaperPath) {
            Wallpapers.applySelectionTarget(root.initialWallpaperPath, selectionTarget, Appearance.m3colors.darkmode, selectionMonitorName)
        }
        root.undoStack = []
    }

    function hasUnsavedChanges(): bool {
        const normInit = root._normWallpaperPath(root.initialWallpaperPath)
        const normCur = root._normWallpaperPath(root.currentWallpaperPath)
        if (normInit.length > 0 && normCur !== normInit)
            return true
        if (normInit.length === 0 && root._userPickedWallpaper && normCur.length > 0)
            return true
        if (GlobalStates.desktopEditEntryFocus !== "wallpaper" && root._userPickedWallpaper) {
            const normPreview = Wallpapers.internalPreviewActive
                ? root._normWallpaperPath(Wallpapers.internalPreviewPath)
                : ""
            const baseline = normInit.length > 0 ? normInit : normCur
            if (normPreview.length > 0 && normPreview !== baseline)
                return true
        }
        return false
    }

    function commitAndClose(): void {
        if (GlobalStates.desktopEditMode) {
            GlobalStates.commitDesktopEditing(false)
            return
        }
        root._applyPendingCommit()
        GlobalStates.wallpaperLauncherOpen = false
        root.closeRequested()
    }

    function cancelAndClose(): void {
        if (GlobalStates.desktopEditMode) {
            GlobalStates.cancelDesktopEditing()
            return
        }
        root._applyPendingCancel()
        GlobalStates.wallpaperLauncherOpen = false
        root.closeRequested()
    }

    function handleSubEscape(): bool {
        if (folderPickerLoader.item?.visible) {
            folderPickerLoader.item.close()
            root._folderDialogClosedAtMs = Date.now()
            root.focusPrimarySurface()
            return true
        }
        if ((Date.now() - root._folderDialogClosedAtMs) < 300) {
            root.focusPrimarySurface()
            return true
        }
        const searchField = dock.searchInputItem
        if (searchField && searchField.activeFocus) {
            if (searchField.text.length > 0)
                searchField.text = ""
            root.focusPrimarySurface()
            return true
        }
        return false
    }

    function handleEscape(): bool {
        if (root.handleSubEscape())
            return true
        if (GlobalStates.desktopEditMode) {
            if (GlobalStates.handleDesktopEditEscape(root.targetMonitor))
                return true
            GlobalStates.cancelDesktopEditing()
            return true
        }
        root._applyPendingCancel()
        root.focusPrimarySurface()
        GlobalStates.wallpaperLauncherOpen = false
        root.closeRequested()
        return true
    }

    function _focusWallpaperStageDock(): void {
        if (GlobalStates.desktopEditMode && !GlobalStates._syncingUnifiedDesktopEdit)
            GlobalStates.focusDesktopEditDock("top")
    }

    function moveSelection(delta: int): void {
        root._userPickedWallpaper = true
        root._focusWallpaperStageDock()
        carousel.moveSelection(delta)
    }

    function activateCurrent(): void {
        root._focusWallpaperStageDock()
        carousel.activateCurrent()
    }

    function _openFolderPicker(): void {
        if (!folderPickerLoader.active)
            folderPickerLoader.active = true
        if (folderPickerLoader.item) {
            folderPickerLoader.item.open()
        } else {
            folderPickerLoader.pendingOpen = true
        }
    }

    function openGrid(): void {
        root._openFolderPicker()
    }

    function statusJson(): string {
        return JSON.stringify({
            open: GlobalStates.wallpaperLauncherOpen,
            style: "abyss-dock",
            mode: mode,
            index: currentIndex,
            count: count,
            path: selectedPath,
            target: selectionTarget,
            monitor: selectionMonitorName,
            previewPath: Wallpapers.internalPreviewPath,
            previewMonitor: Wallpapers.internalPreviewMonitor,
            awwwPreview: AwwwBackend.previewActive
        })
    }

    IpcHandler {
        target: "wallpaperLauncher"
        enabled: root.visible
        function next(): void { root.moveSelection(1) }
        function previous(): void { root.moveSelection(-1) }
        function applyCurrent(): void { root.activateCurrent() }
        function status(): string { return root.statusJson() }
    }

    Timer {
        id: focusDeferTimer
        interval: 0
        repeat: false
        property bool alsoSyncCarousel: false
        onTriggered: {
            root.focusPrimarySurface()
            if (alsoSyncCarousel) {
                alsoSyncCarousel = false
                carousel.syncCurrentIndexAndPreview()
            }
        }
    }

    Timer {
        id: sessionInitDeferTimer
        interval: AbyssStyle.motionEnabled ? 48 : 0
        repeat: false
        onTriggered: {
            if (GlobalStates.wallpaperLauncherOpen && root.visible) {
                if (library.staticEntries.length === 0 && library.animatedEntries.length === 0)
                    root.refreshLibrary(false)
                prefetchNeighborsTimer.restart()
            }
        }
    }

    Timer {
        id: deferredSyncTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (GlobalStates.wallpaperLauncherOpen && root.visible) {
                library.silentSync(browseFolder || Directories.wallpapersPath, root._extraScanRoots())
                if (Directories.scriptPath === Quickshell.shellPath("scripts") && !library.hasColorTagsForCurrentScan)
                    library.ensureColorTags()
            }
        }
    }

    function _normWallpaperPath(rawPath: string): string {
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

    function _startDeferredSessionWork(): void {
        if (!GlobalStates.wallpaperLauncherOpen)
            return
        if (root.stageMorphing) {
            root._pendingSessionAfterMorph = true
            return
        }
        root._pendingSessionAfterMorph = false
        if (root.selectedColor.length > 0 && Directories.scriptPath === Quickshell.shellPath("scripts"))
            library.ensureColorTags()
        sessionInitDeferTimer.restart()
        deferredSyncTimer.restart()
        carousel._needsInitialCenter = true
        carousel._modelResetInProgress = true
        postModelSyncTimer.restart()
        focusDeferTimer.alsoSyncCarousel = true
        focusDeferTimer.restart()
    }

    onStageMorphingChanged: {
        if (!root.stageMorphing && root._pendingSessionAfterMorph && GlobalStates.wallpaperLauncherOpen)
            Qt.callLater(root._startDeferredSessionWork)
    }

    function _beginSession(): void {
        const curPath = root._normWallpaperPath(root.currentWallpaperPath)
        root.initialWallpaperPath = String(root.currentWallpaperPath ?? "")
        root._userPickedWallpaper = false
        root._currentInList = false
        root.undoStack = []
        carousel._userScrolledCarousel = false
        carousel._pendingFavState = null
        carousel._pendingRestoreContentX = -1
        carousel._lastFavouritesRevSeen = Wallpapers.favouritesRevision
        previewDebounce.stop()
        if (curPath.length > 0) {
            const curIsAnim = Wallpapers.isVideoFile(curPath) || /\.gif$/i.test(curPath)
            const curTab = curIsAnim ? "animated" : "static"
            if (GlobalStates.wallpaperLauncherMode !== curTab)
                GlobalStates.wallpaperLauncherMode = curTab
            if (root.activeTab !== curTab)
                root.activeTab = curTab
        } else if (GlobalStates.wallpaperLauncherMode === "animated" && root.activeTab === "static") {
            root.activeTab = "animated"
        } else if (GlobalStates.wallpaperLauncherMode === "static" && root.activeTab === "animated") {
            root.activeTab = "static"
        }
        root._startDeferredSessionWork()
    }

    onBrowseFolderChanged: if (GlobalStates.wallpaperLauncherOpen) refreshLibrary(true)
    onVisibleChanged: {
        if (visible && !root.stageMorphing) {
            focusDeferTimer.restart()
            if (GlobalStates.wallpaperLauncherOpen
                    && library.staticEntries.length === 0
                    && library.animatedEntries.length === 0
                    && !sessionInitDeferTimer.running)
                sessionInitDeferTimer.restart()
        }
    }
    onEnabledChanged: if (enabled) focusDeferTimer.restart()
    Component.onCompleted: {
        if (GlobalStates.wallpaperLauncherOpen)
            root._beginSession()
    }
    Component.onDestruction: {
        sessionInitDeferTimer.stop()
        deferredSyncTimer.stop()
        Wallpapers.cancelWallpaperPreview()
        GlobalStates.setSettingsNativeDialogVisible("wallpaperLauncherFolder", false)
    }

    Connections {
        target: GlobalStates
        function onWallpaperLauncherOpenChanged(): void {
            if (GlobalStates.wallpaperLauncherOpen) {
                root._folderDialogClosedAtMs = 0
                root._beginSession()
            } else {
                sessionInitDeferTimer.stop()
                deferredSyncTimer.stop()
                prefetchNeighborsTimer.stop()
                Wallpapers.cancelWallpaperPreview()
            }
        }
        function onWallpaperLauncherModeChanged(): void {
            if (["static", "animated"].includes(GlobalStates.wallpaperLauncherMode)
                    && (root.activeTab === "static" || root.activeTab === "animated")) {
                root.activeTab = GlobalStates.wallpaperLauncherMode
            }
        }
        function onDesktopEditCommitRequested(layoutAlreadySaved: bool): void {
            void layoutAlreadySaved
            if (root.outputName.length > 0 && GlobalStates.desktopEditTargetOutput.length > 0
                    && root.outputName !== GlobalStates.desktopEditTargetOutput)
                return
            root._applyPendingCommit()
        }
        function onDesktopEditCancelRequested(): void {
            if (root.outputName.length > 0 && GlobalStates.desktopEditTargetOutput.length > 0
                    && root.outputName !== GlobalStates.desktopEditTargetOutput)
                return
            root._applyPendingCancel()
        }
    }

    Loader {
        id: folderPickerLoader
        active: false
        property bool pendingOpen: false
        onLoaded: {
            if (pendingOpen && item) {
                pendingOpen = false
                item.open()
            }
        }
        sourceComponent: Component {
            FolderDialog {
                id: folderPicker
                title: Translation.tr("Wallpaper folder")
                currentFolder: root.browseFolder ? "file://" + root.browseFolder : "file://" + Directories.wallpapersPath
                onAccepted: {
                    const chosen = FileUtils.trimFileProtocol(String(selectedFolder))
                    root.browseFolder = chosen
                    Config.setNestedValue("wallpapers.directory", chosen)
                    root._folderDialogClosedAtMs = Date.now()
                    focusDeferTimer.restart()
                }
                onRejected: {
                    root._folderDialogClosedAtMs = Date.now()
                    focusDeferTimer.restart()
                }
                onVisibleChanged: {
                    GlobalStates.setSettingsNativeDialogVisible("wallpaperLauncherFolder", visible)
                    if (!visible) {
                        root._folderDialogClosedAtMs = Date.now()
                        focusDeferTimer.restart()
                    }
                }
            }
        }
    }

    WallpaperLibrary {
        id: library
    }

    component QuickActionPill: Rectangle {
        id: pill
        property string icon: ""
        property string label: ""
        property string tooltipText: ""
        property bool active: false
        signal clicked()

        implicitHeight: 30
        height: 30
        implicitWidth: pill.label.length > 0 ? Math.ceil(pillRow.implicitWidth + 18) : 30
        width: implicitWidth
        radius: 15
        opacity: pill.enabled ? 1.0 : 0.38
        color: pill.active
            ? Qt.alpha(Appearance.colors.colPrimary, 0.24)
            : (pillMouse.containsMouse && pill.enabled
                ? Appearance.colors.colLayer2Hover
                : Qt.alpha(Appearance.colors.colLayer2, 0.56))
        border.width: 1
        border.color: pill.active
            ? Qt.alpha(Appearance.colors.colPrimary, 0.62)
            : Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

        Row {
            id: pillRow
            anchors.centerIn: parent
            spacing: (pill.icon.length > 0 && pill.label.length > 0) ? 5 : 0
            MaterialSymbol {
                visible: pill.icon.length > 0
                anchors.verticalCenter: parent.verticalCenter
                text: pill.icon
                fill: pill.active && pill.icon === "favorite" ? 1 : 0
                iconSize: 16
                color: pill.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
            }
            StyledText {
                visible: pill.label.length > 0
                anchors.verticalCenter: parent.verticalCenter
                verticalAlignment: Text.AlignVCenter
                text: pill.label
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: pill.active ? Font.DemiBold : Font.Medium
                color: pill.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
            }
        }

        MouseArea {
            id: pillMouse
            anchors.fill: parent
            enabled: pill.enabled
            hoverEnabled: true
            cursorShape: pill.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: pill.clicked()
        }

        StyledToolTip {
            position: root.dockEdge === "top" ? "bottom" : "top"
            extraVisibleCondition: pillMouse.containsMouse && pill.tooltipText.length > 0
            text: pill.tooltipText
        }
    }

    AbyssCustomizationDock {
        id: dock
        anchors.fill: parent
        embeddedSurface: root.embedded
        tooltipPosition: root.dockEdge === "top" ? "bottom" : "top"
        contentPreferredWidth: root.isTrayExpanded ? 1180 : 0
        trayExpanded: root.isTrayExpanded
        trayHeight: 118
        showUndo: !root.minimalHeader
        canUndo: root.undoStack.length > 0
        undoObjectName: "wallpaperUndoButton"
        showRedo: false
        showSearch: !root.compactHeader && root.isTrayExpanded && (root.activeTab === "static" || root.activeTab === "animated")
        searchObjectName: "wallpaperSearch"
        searchPlaceholder: Translation.tr("Search wallpapers...")
        searchText: GlobalStates.wallpaperLauncherSearchText
        showCancel: root.showDockActions
        showDone: root.showDockActions
        cancelObjectName: "wallpaperCancelButton"
        doneObjectName: "wallpaperDoneButton"
        doneLabel: Translation.tr("Done")
        activeTab: root.activeTab
        autoSwitchTab: false
        tabs: [
            {
                key: "static",
                label: root.ultraCompactHeader ? "" : Translation.tr("Static"),
                icon: "image",
                badge: !root.compactHeader && (library.staticEntries?.length ?? 0) > 0 ? String(library.staticEntries.length) : "",
                tooltipText: Translation.tr("Static wallpapers")
            },
            {
                key: "animated",
                label: root.ultraCompactHeader ? "" : Translation.tr("Animated"),
                icon: "movie",
                badge: !root.compactHeader && (library.animatedEntries?.length ?? 0) > 0 ? String(library.animatedEntries.length) : "",
                tooltipText: Translation.tr("Animated wallpapers")
            },
            {
                key: "color",
                label: root.ultraCompactHeader ? "" : (root.compactHeader ? Translation.tr("Color") : Translation.tr("Color & Theme")),
                icon: "palette",
                badge: root.selectedColor.length > 0 ? "1" : "",
                tooltipText: Translation.tr("Color filter & palette")
            },
            {
                key: "effects",
                label: root.ultraCompactHeader ? "" : Translation.tr("Effects"),
                icon: "auto_awesome",
                tooltipText: Translation.tr("Wallpaper transitions & effects")
            }
        ]

        onTabClicked: key => {
            if (GlobalStates.desktopEditMode) {
                root._focusWallpaperStageDock()
            } else if (!root.isTrayExpanded) {
                root._localTrayExpanded = true
            }
            if (key === "static" || key === "animated") {
                root.setMode(key)
            } else {
                if (key === "color")
                    library.ensureColorTags()
                root.activeTab = key
                root.focusPrimarySurface()
            }
        }
        onSearchEdited: text => {
            GlobalStates.wallpaperLauncherSearchText = text
        }
        onUndoClicked: root.undoLastWallpaper()
        onCancelClicked: root.cancelAndClose()
        onDoneClicked: root.commitAndClose()

        leadingControls: [
            QuickActionPill {
                objectName: "wallpaperDockCollapseButton"
                icon: root.dockEdge === "top"
                    ? (root.isTrayExpanded ? "keyboard_arrow_up" : "keyboard_arrow_down")
                    : (root.isTrayExpanded ? "keyboard_arrow_down" : "keyboard_arrow_up")
                tooltipText: root.isTrayExpanded
                    ? Translation.tr("Minimize wallpaper bar")
                    : Translation.tr("Expand wallpaper bar")
                onClicked: {
                    if (GlobalStates.desktopEditMode)
                        GlobalStates.toggleStageDock("top")
                    else
                        root._localTrayExpanded = !root._localTrayExpanded
                    root.focusPrimarySurface()
                }
            }
        ]

        trailingControls: [
            QuickActionPill {
                objectName: "wallpaperFavouritesFilter"
                visible: !root.minimalHeader
                icon: "favorite"
                active: root.favouritesOnly
                tooltipText: root.favouritesOnly
                    ? Translation.tr("Showing favourites only")
                    : Translation.tr("Filter favourite wallpapers")
                onClicked: {
                    root.favouritesOnly = !root.favouritesOnly
                    root.focusPrimarySurface()
                }
            },
            QuickActionPill {
                objectName: "wallpaperRandom"
                icon: "casino"
                enabled: carousel.count > 0 || Wallpapers.randomWallpaperSource !== "current"
                tooltipText: Wallpapers.randomWallpaperSource === "favourites"
                    ? Translation.tr("Pick random favourite wallpaper")
                    : (Wallpapers.randomWallpaperSource === "custom"
                        ? Translation.tr("Pick random wallpaper from custom folder")
                        : Translation.tr("Pick random wallpaper"))
                onClicked: root.pickRandomWallpaper()
            },
            QuickActionPill {
                objectName: "wallpaperFolder"
                visible: !root.ultraCompactHeader
                icon: "folder_open"
                active: root.browseFolder.length > 0
                tooltipText: root.browseFolder.length > 0
                    ? FileUtils.folderNameForPath(root.browseFolder)
                    : Translation.tr("Choose wallpaper folder")
                onClicked: root._openFolderPicker()
            },
            QuickActionPill {
                objectName: "wallpaperOpenGrid"
                visible: !root.ultraCompactHeader && !GlobalStates.desktopEditMode
                icon: "grid_view"
                tooltipText: Translation.tr("Choose wallpaper folder")
                onClicked: root.openGrid()
            },
            QuickActionPill {
                objectName: "wallpaperRefresh"
                visible: !root.compactHeader
                icon: "refresh"
                enabled: !root.loading
                tooltipText: Translation.tr("Refresh wallpaper library")
                onClicked: root.refreshLibrary(true)
            }
        ]

        // ── Tier 2a: Horizontal Wallpaper Gallery (Static / Animated) ──
        Item {
            id: galleryPane
            anchors.fill: parent
            visible: root.activeTab === "static" || root.activeTab === "animated"

            ListView {
                id: carousel
                objectName: "wallpaperCarousel"
                anchors.fill: parent
                orientation: ListView.Horizontal
                spacing: 10
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                cacheBuffer: 360
                highlightFollowsCurrentItem: false
                highlightMoveDuration: Appearance.animationsEnabled ? 180 : 0

                property var entries: root.libraryEntries
                property var fallbackEntries: (Config.options?.background?.enableAnimation ?? true)
                    ? (root.mode === "animated" ? library.staticEntries : library.animatedEntries)
                    : []
                property string searchText: GlobalStates.wallpaperLauncherSearchText
                property string selectedColor: root.selectedColor
                property bool favouritesOnly: root.favouritesOnly
                property var colorTagsByPath: library.colorTagsByPath
                property string currentWallpaperPath: root.currentWallpaperPath
                property string monitorName: root.selectionMonitorName
                property string _effectiveSearchText: searchText
                property int _lastFavouritesRevSeen: Wallpapers.favouritesRevision
                property real _wheelAccum: 0
                property double _lastWheelStepMs: 0
                readonly property real cardWidth: Math.round(168 * Appearance.fontSizeScale)
                readonly property real cardHeight: Math.max(96, carousel.height - 2)

                Timer {
                    id: searchDebounce
                    interval: 80
                    repeat: false
                    onTriggered: carousel._effectiveSearchText = carousel.searchText
                }

                readonly property var filteredEntries: {
                    const src = carousel.entries ?? []
                    const query = carousel._effectiveSearchText.trim().toLowerCase()
                    const color = carousel.selectedColor.trim().toLowerCase()
                    const favOnly = carousel.favouritesOnly
                    if (!query && !color && !favOnly)
                        return src
                    let favDb = null
                    if (favOnly) {
                        void Wallpapers.favouritesRevision
                        favDb = Wallpapers.favouritesDb ?? {}
                    }
                    const tagMap = color ? (carousel.colorTagsByPath ?? {}) : null
                    const tokens = query ? query.split(/\s+/).filter(Boolean) : []
                    const matchesEntry = entry => {
                        if (favOnly) {
                            const p = entry.path ?? ""
                            const n = entry.name ?? ""
                            if (!favDb[p] && !favDb[n])
                                return false
                        }
                        if (tokens.length > 0) {
                            const haystack = entry.searchKey ?? `${entry.relativePath ?? ""} ${entry.name ?? ""} ${entry.kind ?? ""}`.toLowerCase()
                            for (let i = 0; i < tokens.length; ++i) {
                                if (!haystack.includes(tokens[i]))
                                    return false
                            }
                        }
                        if (color) {
                            const tags = tagMap[entry.path]
                                ?? tagMap[String(entry.path ?? "").replace(/\/+/g, "/")]
                                ?? []
                            if (!Array.isArray(tags) || !tags.includes(color))
                                return false
                        }
                        return true
                    }
                    const primary = src.filter(matchesEntry)
                    if ((!query && !favOnly) || !carousel.fallbackEntries || carousel.fallbackEntries.length === 0)
                        return primary
                    const seen = Object.create(null)
                    for (const entry of primary) seen[entry.path] = true
                    const secondary = carousel.fallbackEntries.filter(e => !seen[e.path] && matchesEntry(e))
                    return primary.concat(secondary)
                }

                readonly property string selectedPath: {
                    const list = carousel.filteredEntries ?? []
                    if (list.length === 0)
                        return ""
                    const safeIdx = Math.min(Math.max(0, carousel.currentIndex), list.length - 1)
                    return list[safeIdx]?.path ?? ""
                }

                model: carousel.filteredEntries
                property bool _needsInitialCenter: false
                property bool _passiveSyncingIndex: false
                property int _trackedIndex: -1
                property string _trackedPath: ""
                property real _trackedContentX: 0
                property bool _modelResetInProgress: false
                property bool _userScrolledCarousel: false
                property var _pendingFavState: null
                property real _pendingRestoreContentX: -1

                onFilteredEntriesChanged: {
                    carousel._modelResetInProgress = true
                    previewDebounce.stop()
                    postModelSyncTimer.restart()
                }
                onModelChanged: {
                    if (!carousel._modelResetInProgress) {
                        carousel._modelResetInProgress = true
                        previewDebounce.stop()
                        postModelSyncTimer.restart()
                    }
                }
                onWidthChanged: {
                    if (carousel._needsInitialCenter
                            && !carousel._userScrolledCarousel
                            && !carousel._modelResetInProgress
                            && width > 0
                            && count > 0
                            && carousel.currentIndex >= 0
                            && carousel.currentIndex < count) {
                        carousel._passiveSyncingIndex = true
                        carousel.positionViewAtIndex(carousel.currentIndex, ListView.Center)
                        carousel._passiveSyncingIndex = false
                        carousel._trackedContentX = carousel.contentX
                        widthCenterDoneTimer.restart()
                    } else if (carousel._needsInitialCenter && width > 0 && count > 0 && !postModelSyncTimer.running) {
                        postModelSyncTimer.restart()
                    }
                }
                onCountChanged: {
                    if (carousel._modelResetInProgress && !postModelSyncTimer.running) {
                        postModelSyncTimer.restart()
                    } else if (carousel._needsInitialCenter && !carousel._userScrolledCarousel && width > 0 && count > 0) {
                        postModelSyncTimer.restart()
                    }
                }
                onContentXChanged: {
                    if (!carousel._modelResetInProgress
                            && !carousel._passiveSyncingIndex
                            && !favScrollRestoreTimer.running
                            && carousel.count > 0
                            && carousel.width > 0) {
                        carousel._trackedContentX = carousel.contentX
                    }
                }
                onMovementStarted: {
                    carousel._userScrolledCarousel = true
                    carousel._needsInitialCenter = false
                    carousel._pendingRestoreContentX = -1
                    widthCenterDoneTimer.stop()
                    favScrollRestoreTimer.stop()
                }

                Timer {
                    id: postModelSyncTimer
                    interval: 0
                    repeat: false
                    onTriggered: carousel._completeModelSync()
                }

                Timer {
                    id: widthCenterDoneTimer
                    interval: 140
                    repeat: false
                    onTriggered: carousel._needsInitialCenter = false
                }

                Timer {
                    id: favScrollRestoreTimer
                    interval: 0
                    repeat: false
                    onTriggered: carousel._applyPendingScrollRestore()
                }

                function _applyPendingScrollRestore(): void {
                    if (carousel._pendingRestoreContentX < 0 || carousel.count <= 0 || carousel.width <= 0) {
                        carousel._pendingRestoreContentX = -1
                        return
                    }
                    const maxX = Math.max(0, carousel.contentWidth - carousel.width)
                    carousel._passiveSyncingIndex = true
                    carousel.contentX = Math.max(0, Math.min(maxX, carousel._pendingRestoreContentX))
                    carousel._passiveSyncingIndex = false
                    carousel._trackedContentX = carousel.contentX
                    carousel._pendingRestoreContentX = -1
                }

                function _completeModelSync(): void {
                    const list = carousel.filteredEntries ?? []
                    previewDebounce.stop()
                    if (list.length === 0) {
                        root._currentInList = false
                        carousel._passiveSyncingIndex = true
                        carousel.currentIndex = -1
                        carousel._passiveSyncingIndex = false
                        carousel._trackedIndex = -1
                        carousel._trackedPath = ""
                        carousel._trackedContentX = 0
                        carousel._pendingFavState = null
                        carousel._pendingRestoreContentX = -1
                        carousel._lastFavouritesRevSeen = Wallpapers.favouritesRevision
                        carousel._modelResetInProgress = false
                        return
                    }
                    if (carousel.count !== list.length) {
                        // ListView has not applied the new model count yet; let onCountChanged re-trigger.
                        carousel._modelResetInProgress = true
                        return
                    }
                    if (carousel.favouritesOnly && carousel._lastFavouritesRevSeen !== Wallpapers.favouritesRevision) {
                        carousel._lastFavouritesRevSeen = Wallpapers.favouritesRevision
                        const saved = carousel._pendingFavState ?? ({
                            index: carousel._trackedIndex,
                            path: carousel._trackedPath,
                            contentX: carousel._trackedContentX,
                            toggledIndex: -1,
                            toggledPath: "",
                            viaKeyboard: false
                        })
                        carousel._pendingFavState = null
                        const savedNorm = root._normWallpaperPath(saved.path)
                        let targetIdx = savedNorm
                            ? list.findIndex(entry => root._normWallpaperPath(entry?.path) === savedNorm)
                            : -1
                        if (targetIdx < 0)
                            targetIdx = Math.min(Math.max(0, Number(saved.index >= 0 ? saved.index : 0)), list.length - 1)
                        const curNormFav = root._normWallpaperPath(carousel.currentWallpaperPath)
                        root._currentInList = curNormFav.length > 0
                            && list.some(entry => root._normWallpaperPath(entry?.path) === curNormFav)
                        carousel._passiveSyncingIndex = true
                        carousel.currentIndex = targetIdx
                        carousel._passiveSyncingIndex = false
                        carousel._trackedIndex = targetIdx
                        carousel._trackedPath = String(list[targetIdx]?.path ?? "")
                        carousel._needsInitialCenter = false
                        widthCenterDoneTimer.stop()
                        const expectedContentW = Math.max(
                            carousel.contentWidth,
                            list.length * carousel.cardWidth + Math.max(0, list.length - 1) * carousel.spacing
                        )
                        const maxX = Math.max(0, expectedContentW - Math.max(0, carousel.width))
                        const restoreX = Math.max(0, Math.min(maxX, Number(saved.contentX ?? 0)))
                        if (saved.viaKeyboard) {
                            carousel._passiveSyncingIndex = true
                            carousel.positionViewAtIndex(targetIdx, ListView.Contain)
                            carousel._passiveSyncingIndex = false
                            carousel._trackedContentX = carousel.contentX
                            carousel._pendingRestoreContentX = -1
                        } else {
                            carousel._passiveSyncingIndex = true
                            carousel.contentX = restoreX
                            carousel._passiveSyncingIndex = false
                            carousel._trackedContentX = carousel.contentX
                            carousel._pendingRestoreContentX = restoreX
                            favScrollRestoreTimer.restart()
                        }
                        carousel._modelResetInProgress = false
                        return
                    }
                    carousel._lastFavouritesRevSeen = Wallpapers.favouritesRevision
                    carousel._pendingFavState = null
                    carousel._pendingRestoreContentX = -1
                    const curNorm = root._normWallpaperPath(carousel.currentWallpaperPath)
                    const hasFilter = carousel._effectiveSearchText.trim().length > 0
                        || carousel.selectedColor.trim().length > 0
                        || carousel.favouritesOnly
                    let idx = (!hasFilter && list === root.libraryEntries)
                        ? library.indexOfPath(curNorm, root.mode)
                        : -1
                    if (idx < 0 || idx >= list.length || root._normWallpaperPath(list[idx]?.path) !== curNorm)
                        idx = list.findIndex(entry => root._normWallpaperPath(entry?.path) === curNorm)
                    root._currentInList = (idx >= 0)
                    const targetIdx = idx >= 0 ? idx : 0
                    carousel._passiveSyncingIndex = true
                    carousel.currentIndex = targetIdx
                    carousel._passiveSyncingIndex = false
                    carousel._trackedIndex = targetIdx
                    carousel._trackedPath = String(list[targetIdx]?.path ?? "")
                    carousel._modelResetInProgress = false
                    if (carousel.width > 0 && carousel.count > targetIdx) {
                        carousel._passiveSyncingIndex = true
                        carousel.positionViewAtIndex(targetIdx, ListView.Center)
                        carousel._passiveSyncingIndex = false
                        carousel._trackedContentX = carousel.contentX
                        if (carousel._needsInitialCenter)
                            widthCenterDoneTimer.restart()
                    }
                    if (root._currentInList && !root._userPickedWallpaper && Wallpapers.internalPreviewActive)
                        Wallpapers.cancelWallpaperPreview()
                }

                function syncCurrentIndex(): void {
                    carousel._completeModelSync()
                }

                function syncCurrentIndexAndPreview(): void {
                    carousel._completeModelSync()
                }

                function moveSelection(delta: int): void {
                    const total = carousel.count
                    if (total <= 0)
                        return
                    carousel._needsInitialCenter = false
                    widthCenterDoneTimer.stop()
                    const base = carousel.currentIndex < 0 ? 0 : carousel.currentIndex
                    const next = ((base + delta) % total + total) % total
                    carousel.currentIndex = next
                    const list = carousel.filteredEntries ?? []
                    carousel._trackedIndex = next
                    carousel._trackedPath = String(list[next]?.path ?? "")
                    carousel.positionViewAtIndex(next, ListView.Contain)
                    carousel._trackedContentX = carousel.contentX
                }

                function activateCurrent(): void {
                    const entry = carousel.filteredEntries?.[carousel.currentIndex]
                    if (entry?.path)
                        root.applyPath(entry.path)
                }

                function previewIndexNow(index: int): void {
                    const list = carousel.filteredEntries ?? []
                    if (index < 0 || index >= list.length)
                        return
                    const chosen = list[index]
                    if (!chosen?.path)
                        return
                    carousel._needsInitialCenter = false
                    widthCenterDoneTimer.stop()
                    carousel.currentIndex = index
                    carousel._trackedIndex = index
                    carousel._trackedPath = String(chosen.path ?? "")
                    carousel.positionViewAtIndex(index, ListView.Center)
                    carousel._trackedContentX = carousel.contentX
                    previewDebounce.stop()
                    root.previewPath(chosen.path)
                }

                function previewCurrent(): void {
                    if (!GlobalStates.wallpaperLauncherOpen)
                        return
                    const entry = carousel.filteredEntries?.[carousel.currentIndex]
                    if (!entry?.path || entry.path === carousel.currentWallpaperPath) {
                        Wallpapers.cancelWallpaperPreview()
                        return
                    }
                    Wallpapers.previewWallpaper(entry.path, carousel.monitorName)
                }

                Timer {
                    id: syncIndexTimer
                    interval: 0
                    repeat: false
                    onTriggered: carousel._completeModelSync()
                }

                Component.onCompleted: {
                    carousel._effectiveSearchText = carousel.searchText
                    syncIndexTimer.restart()
                }
                onCurrentWallpaperPathChanged: syncIndexTimer.restart()
                onSearchTextChanged: {
                    if (carousel.searchText.trim().length === 0 || (carousel.entries?.length ?? 0) <= 200) {
                        searchDebounce.stop()
                        carousel._effectiveSearchText = carousel.searchText
                        syncIndexTimer.restart()
                    } else {
                        searchDebounce.restart()
                    }
                }
                onSelectedColorChanged: syncIndexTimer.restart()
                onFavouritesOnlyChanged: {
                    carousel._lastFavouritesRevSeen = Wallpapers.favouritesRevision
                    carousel._pendingFavState = null
                    carousel._pendingRestoreContentX = -1
                    syncIndexTimer.restart()
                }
                onCurrentIndexChanged: {
                    if (carousel._modelResetInProgress || carousel._passiveSyncingIndex)
                        return
                    const list = carousel.filteredEntries ?? []
                    if (carousel.currentIndex >= 0 && carousel.currentIndex < list.length) {
                        carousel._trackedIndex = carousel.currentIndex
                        carousel._trackedPath = String(list[carousel.currentIndex]?.path ?? "")
                    }
                    if (root._userPickedWallpaper)
                        previewDebounce.restart()
                    prefetchNeighborsTimer.restart()
                }

                Timer {
                    id: previewDebounce
                    interval: carousel.entries === null ? 60
                        : ((carousel.filteredEntries?.[carousel.currentIndex]?.kind ?? "static") === "static" ? 35 : 220)
                    onTriggered: carousel.previewCurrent()
                }

                Timer {
                    id: prefetchNeighborsTimer
                    interval: 60
                    repeat: false
                    onTriggered: {
                        if (!GlobalStates.wallpaperLauncherOpen || !root.visible || !ThemeService.isAutoTheme)
                            return
                        const list = carousel.filteredEntries ?? []
                        if (list.length <= 1)
                            return
                        const base = Math.max(0, Math.min(list.length - 1, carousel.currentIndex))
                        const offsets = [1, -1, 2, -2, 3, -3, 4, -4]
                        for (let i = 0; i < offsets.length; ++i) {
                            const idx = base + offsets[i]
                            if (idx < 0 || idx >= list.length)
                                continue
                            const item = list[idx]
                            if (!item?.path || item.path === carousel.currentWallpaperPath)
                                continue
                            MaterialThemeLoader.prefetchWallpaperColors(
                                item.path,
                                Wallpapers.previewThumbnailFor(item.path)
                            )
                        }
                    }
                }

                WheelHandler {
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: event => {
                        const dx = Number(event.angleDelta.x ?? 0)
                        const dy = Number(event.angleDelta.y ?? 0)
                        const primary = Math.abs(dx) >= Math.abs(dy) ? dx : dy
                        if (primary === 0)
                            return
                        carousel._userScrolledCarousel = true
                        carousel._needsInitialCenter = false
                        carousel._pendingRestoreContentX = -1
                        widthCenterDoneTimer.stop()
                        favScrollRestoreTimer.stop()
                        const stepPx = primary * 1.15
                        carousel.contentX = Math.max(
                            0,
                            Math.min(Math.max(0, carousel.contentWidth - carousel.width), carousel.contentX - stepPx)
                        )
                        event.accepted = true
                    }
                }

                delegate: Item {
                    id: cardDelegate
                    required property var modelData
                    required property int index

                    readonly property bool isCurrent: index === carousel.currentIndex
                    readonly property bool isApplied: modelData.path === carousel.currentWallpaperPath
                    readonly property bool isFavourite: {
                        void Wallpapers.favouritesRevision
                        return Wallpapers.isFavourite(cardDelegate.modelData.path)
                    }

                    width: carousel.cardWidth
                    height: carousel.cardHeight

                    Rectangle {
                        id: cardFrame
                        anchors.top: parent.top
                        anchors.topMargin: 2
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width - 4
                        height: Math.max(66, parent.height - 24)
                        radius: 13
                        color: Qt.alpha(Appearance.colors.colLayer2, 0.72)
                        border.width: cardDelegate.isCurrent || cardDelegate.isApplied ? 2 : 1
                        border.color: cardDelegate.isApplied
                            ? Appearance.colors.colPrimary
                            : (cardDelegate.isCurrent
                                ? Qt.alpha(Appearance.colors.colPrimary, 0.85)
                                : (cardMouse.containsMouse
                                    ? Qt.alpha(Appearance.colors.colOutlineVariant, 0.55)
                                    : Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)))
                        scale: cardMouse.pressed ? 0.96 : (cardMouse.containsMouse || cardDelegate.isCurrent ? 1.02 : 1.0)

                        Behavior on scale {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                        }

                        ClippingRectangle {
                            anchors.fill: parent
                            anchors.margins: cardFrame.border.width
                            radius: Math.max(4, cardFrame.radius - cardFrame.border.width)
                            color: Qt.alpha(Appearance.colors.colLayer2, 0.85)

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: cardDelegate.modelData.kind !== "static" ? "movie" : "image"
                                iconSize: 26
                                color: Appearance.colors.colSubtext
                            }

                            ThumbnailImage {
                                id: thumb
                                objectName: "wallpaperCardImage"
                                anchors.fill: parent
                                sourcePath: cardDelegate.modelData.path
                                sourceSize.width: 256
                                sourceSize.height: 160
                                fillMode: Image.PreserveAspectCrop
                                generateThumbnail: true
                                mipmap: false
                                cache: false
                            }

                            // Applied badge
                            Rectangle {
                                visible: cardDelegate.isApplied
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 6
                                width: 22
                                height: 22
                                radius: 11
                                color: Appearance.colors.colPrimary

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "check"
                                    iconSize: 15
                                    color: Appearance.colors.colOnPrimary
                                }
                            }

                            // Animated badge
                            Rectangle {
                                visible: cardDelegate.modelData.kind !== "static" && !cardDelegate.isApplied
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 6
                                width: 22
                                height: 22
                                radius: 11
                                color: Qt.alpha(Appearance.colors.colLayer1, 0.78)

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "motion_photos_on"
                                    iconSize: 14
                                    color: Appearance.colors.colOnLayer1
                                }
                            }

                            // Favourite toggle badge
                            Rectangle {
                                id: favBadge
                                objectName: "wallpaperCardFavourite"
                                visible: cardDelegate.isFavourite || cardDelegate.isCurrent || cardMouse.containsMouse || favMouse.containsMouse
                                anchors.left: parent.left
                                anchors.top: parent.top
                                anchors.margins: 6
                                width: 22
                                height: 22
                                radius: 11
                                color: cardDelegate.isFavourite
                                    ? Appearance.colors.colPrimary
                                    : Qt.alpha(Appearance.colors.colLayer1, 0.76)
                                border.width: 1
                                border.color: cardDelegate.isFavourite
                                    ? "transparent"
                                    : Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "favorite"
                                    fill: cardDelegate.isFavourite ? 1 : 0
                                    iconSize: 13
                                    color: cardDelegate.isFavourite
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnLayer1
                                }
                            }
                        }
                    }

                    StyledText {
                        objectName: "wallpaperCardLabel"
                        anchors.top: cardFrame.bottom
                        anchors.topMargin: 4
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width - 8
                        horizontalAlignment: Text.AlignHCenter
                        elide: Text.ElideMiddle
                        text: String(cardDelegate.modelData.name ?? "")
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: cardDelegate.isCurrent || cardDelegate.isApplied ? Font.DemiBold : Font.Normal
                        color: cardDelegate.isCurrent || cardDelegate.isApplied
                            ? Appearance.colors.colPrimary
                            : Appearance.colors.colOnLayer1
                    }

                    MouseArea {
                        id: cardMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onEntered: {
                            if (GlobalStates.wallpaperLauncherOpen && ThemeService.isAutoTheme
                                    && cardDelegate.modelData?.path
                                    && cardDelegate.modelData.path !== carousel.currentWallpaperPath) {
                                MaterialThemeLoader.prefetchWallpaperColors(
                                    cardDelegate.modelData.path,
                                    Wallpapers.previewThumbnailFor(cardDelegate.modelData.path)
                                )
                            }
                        }
                        onClicked: {
                            root._userPickedWallpaper = true
                            carousel._needsInitialCenter = false
                            widthCenterDoneTimer.stop()
                            carousel.currentIndex = cardDelegate.index
                            carousel._trackedIndex = cardDelegate.index
                            carousel._trackedPath = String(cardDelegate.modelData.path ?? "")
                            carousel.positionViewAtIndex(cardDelegate.index, ListView.Contain)
                            previewDebounce.stop()
                            root.previewPath(cardDelegate.modelData.path)
                            prefetchNeighborsTimer.restart()
                        }
                        onDoubleClicked: {
                            root._userPickedWallpaper = true
                            carousel._needsInitialCenter = false
                            widthCenterDoneTimer.stop()
                            carousel.currentIndex = cardDelegate.index
                            carousel._trackedIndex = cardDelegate.index
                            carousel._trackedPath = String(cardDelegate.modelData.path ?? "")
                            previewDebounce.stop()
                            root.applyPath(cardDelegate.modelData.path)
                        }
                    }

                    MouseArea {
                        id: favMouse
                        x: cardFrame.x + 8
                        y: cardFrame.y + 8
                        width: 24
                        height: 24
                        z: 3
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            mouse.accepted = true
                            root.toggleFavouriteKeepState(cardDelegate.modelData.path, cardDelegate.index, false)
                        }
                    }
                }
            }

            LoadingText {
                anchors.centerIn: parent
                visible: carousel.count === 0 && (root.loading || root.colorTagsPending)
            }

            Row {
                anchors.centerIn: parent
                spacing: 8
                visible: carousel.count === 0 && !root.loading && !root.colorTagsPending

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Translation.tr("No matching wallpapers")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                }

                QuickActionPill {
                    visible: root.selectedColor.length > 0 || root.favouritesOnly || GlobalStates.wallpaperLauncherSearchText.length > 0
                    icon: "filter_alt_off"
                    label: Translation.tr("Clear filters")
                    onClicked: {
                        root.selectedColor = ""
                        root.favouritesOnly = false
                        GlobalStates.wallpaperLauncherSearchText = ""
                        root.focusPrimarySurface()
                    }
                }
            }
        }

        // ── Tier 2b: Color Filter & Matugen Palette Theme (lazy-loaded on first Color tab visit) ──
        Loader {
            id: colorPaneLoader
            anchors.fill: parent
            active: root._colorTabVisited || root.activeTab === "color"
            visible: active && root.activeTab === "color"
            sourceComponent: ColumnLayout {
            id: colorPane
            anchors.fill: parent
            anchors.topMargin: 4
            anchors.bottomMargin: 4
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    text: Translation.tr("Color filter")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colSubtext
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: 28
                    contentWidth: colorFilterBar.implicitWidth
                    contentHeight: 28
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: colorFilterBar
                        objectName: "wallpaperColorFilterBar"
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6

                        Repeater {
                            model: root.colorPalette
                            delegate: Rectangle {
                                id: swatchItem
                                required property var modelData
                                readonly property bool isAll: modelData.id === ""
                                readonly property bool active: root.selectedColor === modelData.id
                                objectName: "wallpaperColorSwatch_" + (modelData.id || "all")

                                width: isAll ? 42 : 24
                                height: 24
                                radius: 12
                                color: isAll
                                    ? (active ? Appearance.colors.colPrimary : Qt.alpha(Appearance.colors.colLayer2, 0.72))
                                    : modelData.swatch
                                border.width: active ? 2 : 1
                                border.color: active
                                    ? Appearance.colors.colOnLayer1
                                    : Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)

                                StyledText {
                                    anchors.centerIn: parent
                                    visible: swatchItem.isAll
                                    text: Translation.tr("All")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: swatchItem.active ? Font.DemiBold : Font.Medium
                                    color: swatchItem.active
                                        ? Appearance.colors.colOnPrimary
                                        : Appearance.colors.colOnLayer1
                                }

                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    visible: !swatchItem.isAll && swatchItem.active
                                    text: "check"
                                    iconSize: 13
                                    color: "#ffffff"
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        root.toggleColorFilter(swatchItem.modelData.id)
                                    }
                                }
                            }
                        }
                    }
                }

                QuickActionPill {
                    visible: root.selectedColor.length > 0
                    icon: root.colorTagsPending ? "hourglass_top" : "visibility"
                    label: root.colorTagsPending
                        ? Translation.tr("Indexing colors…")
                        : Translation.tr("Show %1 matches").arg(carousel.count)
                    active: true
                    onClicked: {
                        root.activeTab = GlobalStates.wallpaperLauncherMode === "animated" ? "animated" : "static"
                        root.focusPrimarySurface()
                    }
                }

                QuickActionPill {
                    icon: Appearance.m3colors.darkmode ? "dark_mode" : "light_mode"
                    label: Appearance.m3colors.darkmode ? Translation.tr("Dark") : Translation.tr("Light")
                    active: !Appearance.m3colors.darkmode
                    tooltipText: Translation.tr("Toggle Dark / Light palette mode")
                    onClicked: {
                        MaterialThemeLoader.setDarkMode(!Appearance.m3colors.darkmode)
                        root.focusPrimarySurface()
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    text: Translation.tr("Palette")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colSubtext
                }

                Flickable {
                    Layout.fillWidth: true
                    implicitHeight: 32
                    contentWidth: schemeRow.implicitWidth
                    contentHeight: 32
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: schemeRow
                        height: parent.height
                        spacing: 6

                        Repeater {
                            model: root.schemeOptions
                            delegate: QuickActionPill {
                                required property var modelData
                                readonly property string currentScheme: Config.options?.appearance?.palette?.type ?? "auto"
                                icon: modelData.icon ?? ""
                                label: modelData.label
                                active: currentScheme === modelData.value
                                onClicked: {
                                    Config.setNestedValue("appearance.palette.type", modelData.value)
                                    if (!ThemeService.isAutoTheme) {
                                        const hex = MaterialThemeLoader.colorToHex(Appearance.m3colors.m3primary)
                                        const modeStr = Appearance.m3colors.darkmode ? "dark" : "light"
                                        MaterialThemeLoader.applySchemeVariant(hex, modelData.value, modeStr)
                                    } else if (root.currentWallpaperPath) {
                                        Wallpapers.applySelectionTarget(
                                            root.currentWallpaperPath,
                                            root.selectionTarget,
                                            Appearance.m3colors.darkmode,
                                            root.selectionMonitorName
                                        )
                                    }
                                    root.focusPrimarySurface()
                                }
                            }
                        }
                    }
                }

                QuickActionPill {
                    icon: "contrast"
                    label: Translation.tr("Auto mode")
                    active: Config.options?.appearance?.wallpaperTheming?.autoDarkLightMode ?? false
                    tooltipText: Translation.tr("Automatically choose light or dark mode from wallpaper brightness")
                    onClicked: {
                        Config.setNestedValue(
                            "appearance.wallpaperTheming.autoDarkLightMode",
                            !(Config.options?.appearance?.wallpaperTheming?.autoDarkLightMode ?? false)
                        )
                        root.focusPrimarySurface()
                    }
                }
            }
        }
        }

        // ── Tier 2c: Wallpaper Transitions & Effects (lazy-loaded on first Effects tab visit) ──
        Loader {
            id: effectsPaneLoader
            anchors.fill: parent
            active: root._effectsTabVisited || root.activeTab === "effects"
            visible: active && root.activeTab === "effects"
            sourceComponent: ColumnLayout {
            id: effectsPane
            anchors.fill: parent
            anchors.topMargin: 4
            anchors.bottomMargin: 4
            spacing: 10

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    text: Translation.tr("Transition")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colSubtext
                }

                QuickActionPill {
                    icon: (Config.options?.background?.transition?.enable ?? true) ? "motion_photos_on" : "motion_photos_off"
                    label: (Config.options?.background?.transition?.enable ?? true) ? Translation.tr("On") : Translation.tr("Off")
                    active: Config.options?.background?.transition?.enable ?? true
                    onClicked: {
                        Config.setNestedValue(
                            "background.transition.enable",
                            !(Config.options?.background?.transition?.enable ?? true)
                        )
                        root.focusPrimarySurface()
                    }
                }

                Flickable {
                    Layout.fillWidth: true
                    implicitHeight: 32
                    contentWidth: transitionRow.implicitWidth
                    contentHeight: 32
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    enabled: Config.options?.background?.transition?.enable ?? true
                    opacity: enabled ? 1.0 : 0.42

                    Row {
                        id: transitionRow
                        height: parent.height
                        spacing: 6

                        Repeater {
                            model: root.transitionOptions
                            delegate: QuickActionPill {
                                required property var modelData
                                readonly property string rawActiveTransition: Config.options?.background?.transition?.type ?? "alisMelt"
                                readonly property string activeTransition: rawActiveTransition === "inirMelt" ? "alisMelt" : rawActiveTransition
                                icon: modelData.icon
                                label: modelData.label
                                active: activeTransition === modelData.value
                                onClicked: {
                                    Config.setNestedValue("background.transition.type", modelData.value)
                                    if (modelData.value === "wallfx")
                                        Wallpapers.refreshWallfxStatus()
                                    root.focusPrimarySurface()
                                }
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 8

                StyledText {
                    text: Translation.tr("Options")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colSubtext
                }

                Flickable {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: 32
                    contentWidth: effectsOptionsRow.implicitWidth
                    contentHeight: 32
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds

                    Row {
                        id: effectsOptionsRow
                        height: parent.height
                        spacing: 6

                        QuickActionPill {
                            icon: "movie"
                            label: Translation.tr("Animated wallpapers")
                            active: Config.options?.background?.enableAnimation ?? true
                            onClicked: {
                                Config.setNestedValue(
                                    "background.enableAnimation",
                                    !(Config.options?.background?.enableAnimation ?? true)
                                )
                                root.focusPrimarySurface()
                            }
                        }

                        QuickActionPill {
                            icon: "blur_on"
                            label: Translation.tr("Wallpaper blur")
                            active: Config.options?.abyss?.effects?.blur?.enabled ?? true
                            onClicked: {
                                Config.setNestedValue(
                                    "abyss.effects.blur.enabled",
                                    !(Config.options?.abyss?.effects?.blur?.enabled ?? true)
                                )
                                root.focusPrimarySurface()
                            }
                        }

                        QuickActionPill {
                            icon: "monitor"
                            label: Translation.tr("Per-monitor wallpaper")
                            active: Config.options?.background?.multiMonitor?.enable ?? false
                            onClicked: {
                                Config.setNestedValue(
                                    "background.multiMonitor.enable",
                                    !(Config.options?.background?.multiMonitor?.enable ?? false)
                                )
                                root.focusPrimarySurface()
                            }
                        }

                        QuickActionPill {
                            icon: "aspect_ratio"
                            label: Translation.tr("Shrink desktop stage")
                            active: Config.options?.abyss?.editStage?.wallpaperPreview ?? true
                            enabled: Config.options?.abyss?.editStage?.enable ?? true
                            onClicked: {
                                const nextVal = !(Config.options?.abyss?.editStage?.wallpaperPreview ?? true)
                                if (GlobalStates.desktopEditMode) {
                                    Config.setNestedValue("abyss.editStage.wallpaperPreview", nextVal)
                                    root.focusPrimarySurface()
                                } else {
                                    Qt.callLater(() => Config.setNestedValue("abyss.editStage.wallpaperPreview", nextVal))
                                }
                            }
                        }
                    }
                }
            }
        }
        }
    }

    Keys.onPressed: event => {
        if (GlobalStates.desktopEditDiscardConfirmOpen) {
            event.accepted = false
            return
        }
        const searchField = dock.searchInputItem
        const searchFocused = Boolean(searchField && searchField.activeFocus)
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0
        const alt = (event.modifiers & Qt.AltModifier) !== 0
        const keyText = String(event.text ?? "").toLowerCase()

        if (event.key === Qt.Key_Escape) {
            root.handleEscape()
            event.accepted = true
        } else if (searchFocused && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            root.activateCurrent()
            event.accepted = true
        } else if (searchFocused && event.key === Qt.Key_Down) {
            root.moveSelection(1)
            root.focusPrimarySurface()
            event.accepted = true
        } else if (searchFocused && event.key === Qt.Key_Up) {
            root.moveSelection(-1)
            root.focusPrimarySurface()
            event.accepted = true
        } else if ((ctrl && ((Qt.Key_F !== undefined && event.key === Qt.Key_F) || keyText === "f"))
                || (!searchFocused && !ctrl && !alt && ((Qt.Key_Slash !== undefined && event.key === Qt.Key_Slash) || event.text === "/"))) {
            if (GlobalStates.desktopEditMode) {
                root._focusWallpaperStageDock()
            } else if (!root.isTrayExpanded) {
                root._localTrayExpanded = true
            }
            if (root.activeTab !== "static" && root.activeTab !== "animated")
                root.activeTab = GlobalStates.wallpaperLauncherMode === "animated" ? "animated" : "static"
            if (searchField && searchField.visible)
                searchField.forceActiveFocus()
            event.accepted = true
        } else if (ctrl && ((Qt.Key_Z !== undefined && event.key === Qt.Key_Z) || keyText === "z")) {
            root._focusWallpaperStageDock()
            root.undoLastWallpaper()
            event.accepted = true
        } else if (ctrl && ((Qt.Key_D !== undefined && event.key === Qt.Key_D) || keyText === "d")) {
            root._focusWallpaperStageDock()
            if (root.selectedPath)
                root.toggleFavouriteKeepState(root.selectedPath, carousel.currentIndex, true)
            event.accepted = true
        } else if (!searchFocused && !ctrl && !alt
                && (event.key === Qt.Key_Left || event.key === Qt.Key_Up
                    || (Qt.Key_H !== undefined && (event.key === Qt.Key_H || event.key === Qt.Key_K)))) {
            root.moveSelection(-1)
            event.accepted = true
        } else if (!searchFocused && !ctrl && !alt
                && (event.key === Qt.Key_Right || event.key === Qt.Key_Down
                    || (Qt.Key_L !== undefined && (event.key === Qt.Key_L || event.key === Qt.Key_J)))) {
            root.moveSelection(1)
            event.accepted = true
        } else if (!searchFocused && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
            root.activateCurrent()
            event.accepted = true
        } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
            root._focusWallpaperStageDock()
            root.setMode(GlobalStates.wallpaperLauncherMode === "static" ? "animated" : "static")
            event.accepted = true
        } else if (root.isTrayExpanded && !searchFocused && !ctrl && !alt && event.text && event.text.length === 1 && event.text >= " ") {
            root._focusWallpaperStageDock()
            if (root.activeTab !== "static" && root.activeTab !== "animated")
                root.activeTab = GlobalStates.wallpaperLauncherMode === "animated" ? "animated" : "static"
            if (searchField && searchField.visible) {
                searchField.forceActiveFocus()
                searchField.text += event.text
            }
            event.accepted = true
        }
    }
}
