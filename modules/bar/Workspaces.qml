import qs
import qs.services
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import Qt5Compat.GraphicalEffects

Item {
    id: root
    clip: true
    property bool vertical: false
    property real contentRotation: 0
    property bool popupVertical: root.vertical
    readonly property string barPosition: root.vertical
        ? ((Config.options?.bar?.bottom ?? false) ? "right" : "left")
        : ((Config.options?.bar?.bottom ?? false) ? "bottom" : "top")
    property Item lastHoveredWorkspaceButton: null
    property bool workspaceButtonHovered: false
    property Item lastHoveredAnyWorkspaceButton: null
    property bool anyWorkspaceButtonHovered: false
    property Item lastHoveredColumnButton: null
    property bool columnButtonHovered: false
    readonly property bool workspaceHoverPopupEnabled: !root.vertical
    readonly property bool workspaceOverviewHoverEnabled:
        root.workspaceHoverPopupEnabled
        && (Config.options?.overview?.workspaceHover?.enable ?? true)
    property bool borderless: Config.options?.bar?.borderless ?? false
    readonly property HyprlandMonitor monitor: CompositorService.isHyprland ? Hyprland.monitorFor(root.QsWindow.window?.screen) : null
    readonly property Toplevel activeWindow: ToplevelManager.activeToplevel

    property bool showAppIcons: true
    property bool alwaysShowNumbers: false
    property bool useNerdFont: false
    property bool monochromeIcons: true
    property string indicatorStyle: "dot"
    property bool pacmanMode: false
    property var numberMap: []
    property bool forceMaterialStyle: false
    property bool syncGlobalWorkspaceConfig: true
    property var moduleSettings: null
    onModuleSettingsChanged: syncWorkspaceConfig()
    readonly property color workspaceThemePrimary: Appearance.colors.colPrimary
    readonly property color workspaceThemeIndicator: root.workspaceThemePrimary
    readonly property bool automaticIndicatorColor: Config.options?.bar?.workspaces?.automaticIndicatorColor ?? true
    readonly property string configuredIndicatorColor: Config.options?.bar?.workspaces?.indicatorColor ?? ""
    readonly property color workspaceIndicatorColor: {
        if (root.automaticIndicatorColor || root.configuredIndicatorColor.length === 0)
            return root.workspaceThemeIndicator
        const parsed = Qt.color(root.configuredIndicatorColor)
        return parsed.valid ? parsed : root.workspaceThemeIndicator
    }
    readonly property color workspacePrimary: root.workspaceIndicatorColor
    readonly property color workspaceOnPrimary: Appearance.colors.colOnPrimary
    readonly property color workspaceSecondaryContainer: Appearance.colors.colSecondaryContainer
    readonly property color workspaceOnSecondaryContainer: Appearance.colors.colOnSecondaryContainer
    readonly property color workspaceInactive: Appearance.colors.colOnLayer1Inactive
    readonly property color workspaceOnPrimaryReadable: ColorUtils.ensureReadable(root.workspaceOnPrimary, root.workspacePrimary, 4.5)
    readonly property color workspaceOnSecondaryReadable: ColorUtils.ensureReadable(root.workspaceOnSecondaryContainer, root.workspaceSecondaryContainer, 4.5)
    readonly property color workspaceInactiveReadable: ColorUtils.ensureReadable(root.workspaceInactive, Appearance.colors.colLayer1Base, 4.5)
    property bool configuredPerMonitor: true
    property string scrollBehavior: "workspace"
    property bool configuredDynamicCount: true
    property int configuredWorkspaceCount: 10
    property bool wrapAround: true
    property int scrollSteps: 3
    property bool invertScroll: false

    function _intOr(value, fallback: int): int {
        const parsed = Number(value)
        return isFinite(parsed) ? Math.round(parsed) : fallback
    }

    function _stringOr(value, fallback: string): string {
        return typeof value === "string" ? value : fallback
    }

    function _workspaceLabel(workspace, workspaceValue): string {
        if (CompositorService.isNiri && workspace) {
            const name = root._stringOr(workspace.name, "")
            if (name.length > 0)
                return name
            const mapped = root.numberMap?.[root._intOr(workspace.idx, 1) - 1]
            if (mapped !== undefined && mapped !== null)
                return String(mapped)
            const idx = root._intOr(workspace.idx, 0)
            return idx > 0 ? String(idx) : ""
        }
        const mapped = root.numberMap?.[root._intOr(workspaceValue, 1) - 1]
        if (mapped !== undefined && mapped !== null)
            return String(mapped)
        const value = root._intOr(workspaceValue, 0)
        return value > 0 ? String(value) : ""
    }

    function syncWorkspaceConfig(): void {
        if (!root.syncGlobalWorkspaceConfig) {
            root.updateWorkspaceOccupied()
            return
        }
        const config = Config.options?.bar?.workspaces
        const ov = (root.moduleSettings && typeof root.moduleSettings === "object") ? root.moduleSettings : null
        root.showAppIcons = typeof ov?.showAppIcons === "boolean"
            ? ov.showAppIcons
            : (typeof config?.showAppIcons === "boolean" ? config.showAppIcons : true)
        root.alwaysShowNumbers = typeof ov?.alwaysShowNumbers === "boolean"
            ? ov.alwaysShowNumbers
            : (typeof config?.alwaysShowNumbers === "boolean" ? config.alwaysShowNumbers : false)
        root.useNerdFont = typeof config?.useNerdFont === "boolean" ? config.useNerdFont : false
        root.monochromeIcons = typeof ov?.monochromeIcons === "boolean"
            ? ov.monochromeIcons
            : (typeof config?.monochromeIcons === "boolean" ? config.monochromeIcons : true)
        root.numberMap = config?.numberMap ?? []
        root.configuredPerMonitor = typeof config?.perMonitor === "boolean" ? config.perMonitor : true
        root.scrollBehavior = (ov?.scrollBehavior === "column" || ov?.scrollBehavior === "workspace")
            ? ov.scrollBehavior
            : (typeof config?.scrollBehavior === "string" ? config.scrollBehavior : "workspace")
        root.configuredDynamicCount = typeof ov?.dynamicCount === "boolean"
            ? ov.dynamicCount
            : (typeof config?.dynamicCount === "boolean" ? config.dynamicCount : true)
        root.configuredWorkspaceCount = root._intOr(config?.shown, 10)
        root.wrapAround = typeof config?.wrapAround === "boolean" ? config.wrapAround : true
        root.scrollSteps = Math.max(1, root._intOr(config?.scrollSteps, 3))
        root.invertScroll = typeof config?.invertScroll === "boolean" ? config.invertScroll : false
        root.pacmanMode = ((ov?.style === "pacman" || ov?.style === "default") ? ov.style : config?.style) === "pacman"
        root.updateWorkspaceOccupied()
    }

    Timer {
        id: syncWorkspaceConfigTimer
        interval: 0
        onTriggered: root.syncWorkspaceConfig()
    }

    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready)
                syncWorkspaceConfigTimer.restart()
        }
        function onConfigChanged(): void {
            syncWorkspaceConfigTimer.restart()
        }
    }

    // Per-monitor: each bar shows workspaces for its own output (Niri)
    readonly property bool perMonitor: root.configuredPerMonitor && CompositorService.isNiri === true
    readonly property string screenName: root.QsWindow.window?.screen?.name ?? ""
    readonly property var outputWorkspaces: {
        if (!CompositorService.isNiri) return []
        if (perMonitor && screenName.length > 0) {
            return (NiriService.allWorkspaces ?? []).filter(w => w.output === screenName)
        }
        return NiriService.currentOutputWorkspaces ?? []
    }
    function workspaceForSlot(slotNumber) {
        if (!CompositorService.isNiri)
            return null
        if (!root.perMonitor)
            return (NiriService.allWorkspaces ?? []).find(w => w.idx === slotNumber) ?? null
        const slotIndex = slotNumber - 1
        if (slotIndex < 0 || slotIndex >= root.outputWorkspaces.length)
            return null
        return root.outputWorkspaces[slotIndex] ?? null
    }
    function workspaceIndexForSlot(slotNumber) {
        const ws = workspaceForSlot(slotNumber)
        return ws?.idx ?? slotNumber
    }
    // This bar renders its own output's workspaces, but a niri Index reference
    // resolves against the *focused* output and idx repeats across outputs — so
    // clicking slot 1 here switched the other monitor whenever focus was
    // elsewhere. Ids are globally unique; fall back to idx only when unavailable.
    function switchToSlot(slotNumber) {
        const ws = root.workspaceForSlot(slotNumber)
        if (ws?.id !== undefined)
            NiriService.switchToWorkspaceById(ws.id)
        else
            NiriService.switchToWorkspace(root.workspaceIndexForSlot(slotNumber))
    }

    function workspacePreviewId(slotNumber) {
        if (CompositorService.isNiri)
            return root.workspaceForSlot(slotNumber)?.id ?? null
        if (CompositorService.isHyprland)
            return slotNumber
        return null
    }

    function showWorkspacePreview(slotNumber, button) {
        if (Config.options?.dock?.hoverPreview === false)
            return
        const workspaceId = root.workspacePreviewId(slotNumber)
        if (workspaceId === null || workspaceId === undefined) {
            workspacePreviewPopup.close()
            return
        }
        workspacePreviewPopup.showWorkspace(workspaceId, button)
    }

    function showWorkspaceOverview(slotNumber, button) {
        const workspaceId = root.workspacePreviewId(slotNumber)
        if (workspaceId === null || workspaceId === undefined) {
            workspaceOverviewPopup.close()
            return
        }
        workspaceOverviewPopup.showWorkspace(workspaceId, button)
    }

    // Scroll behavior: "workspace" = switch workspaces, "column" = cycle windows left/right in same workspace
    readonly property bool columnMode: root.scrollBehavior === "column" && CompositorService.isNiri

    readonly property int currentWorkspaceNumber: {
        if (CompositorService.isNiri) {
            if (root.perMonitor) {
                const activeSlot = root.outputWorkspaces.findIndex(w => w.is_active)
                return activeSlot >= 0 ? activeSlot + 1 : 1
            }
            return NiriService.getCurrentWorkspaceNumber()
        }
        return monitor?.activeWorkspace?.id || 1
    }
    
    // Dynamic workspace count: use actual workspaces from Niri, or fixed count
    readonly property bool dynamicCount: root.configuredDynamicCount && CompositorService.isNiri === true
    readonly property int actualWorkspaceCount: {
        if (!dynamicCount)
            return root.configuredWorkspaceCount
        // Niri: count workspaces on this output
        return Math.max(root.outputWorkspaces.length, 1)
    }
    readonly property int workspacesShown: actualWorkspaceCount
    // Coalesced so the Repeater never outruns the Grid during a config reload.
    property int renderedWorkspaceCount: Math.max(actualWorkspaceCount, 1)

    readonly property int workspaceGroup: Math.floor((currentWorkspaceNumber - 1) / root.workspacesShown)
    property list<bool> workspaceOccupied: []
    property int widgetPadding: Math.round(4 * Appearance.sizes.barModuleScale)
    // The centered pivot must not consume the side zones on narrow outputs.
    // Vertical strips use the requested cross-axis sizing without this cap.
    readonly property bool hasExplicitWidth: {
        const overrideW = root.moduleSettings?.width
        return overrideW !== undefined && overrideW !== null
            && typeof overrideW !== "boolean"
            && String(overrideW).trim() !== ""
            && Number.isFinite(Number(overrideW))
    }
    readonly property int configuredWidth: root.hasExplicitWidth
        ? Math.max(104, Math.min(320, Math.round(Number(root.moduleSettings.width))))
        : 0
    readonly property int requestedWorkspaceButtonWidth: Math.round(26 * Appearance.sizes.barModuleScale)
    readonly property real workspaceStripBudget: (Math.abs(root.contentRotation) === 90
        ? (root.QsWindow.window?.screen?.height ?? 1080)
        : (root.QsWindow.window?.screen?.width ?? 1920)) * 0.4
    readonly property int naturalWorkspaceButtonWidth: root.vertical ? root.requestedWorkspaceButtonWidth
        : Math.max(16, Math.min(root.requestedWorkspaceButtonWidth,
            Math.floor(root.workspaceStripBudget / Math.max(1, root.columnsShown))))
    readonly property real _naturalStripSpan: root.naturalWorkspaceButtonWidth * Math.max(1, root.columnsShown)
    readonly property real _availableStripSpan: root.vertical ? root.height : root.width
    property int workspaceButtonWidth: {
        if (root.vertical)
            return root.requestedWorkspaceButtonWidth
        if (root._availableStripSpan > 1 && root._availableStripSpan < root._naturalStripSpan - 0.5)
            return Math.max(4, Math.floor(root._availableStripSpan / Math.max(1, root.columnsShown)))
        return root.naturalWorkspaceButtonWidth
    }
    readonly property real stripStartOffset: root.vertical
        ? 0
        : (root.width - root.workspaceButtonWidth * Math.max(1, root.columnsShown)) * 0.5
    property real activeWorkspaceMargin: 2 * Appearance.sizes.barModuleScale
    property real workspaceIconSize: workspaceButtonWidth * 0.69
    property real workspaceIconSizeShrinked: workspaceButtonWidth * 0.55
    property real workspaceIconOpacityShrinked: 1
    property real workspaceIconMarginShrinked: -4 * Appearance.sizes.barModuleScale
    property int workspaceIndexInGroup: (currentWorkspaceNumber - 1) % root.workspacesShown

    Timer {
        id: workspaceLayoutTimer
        interval: 0
        repeat: false
        onTriggered: root.renderedWorkspaceCount = Math.max(root.workspacesShown, 1)
    }

    onWorkspacesShownChanged: workspaceLayoutTimer.restart()

    // Column mode: windows in current workspace
    readonly property var currentWorkspaceWindows: {
        if (!columnMode) return []
        const currentWs = root.outputWorkspaces.find(w => Boolean(w?.is_focused))
            ?? root.outputWorkspaces.find(w => Boolean(w?.is_active))
        if (!currentWs) return []
        return NiriService.windows?.filter(w => w.workspace_id === currentWs.id) ?? []
    }
    readonly property int currentWindowIndex: {
        if (!columnMode) return -1
        return currentWorkspaceWindows.findIndex(w => w.is_focused)
    }
    property int _lastFocusedColumnIndex: 0
    onCurrentWindowIndexChanged: {
        if (root.currentWindowIndex >= 0)
            root._lastFocusedColumnIndex = root.currentWindowIndex
    }
    onCurrentWorkspaceWindowsChanged: {
        if (root.currentWindowIndex >= 0)
            root._lastFocusedColumnIndex = root.currentWindowIndex
        else if (root._lastFocusedColumnIndex >= root.currentWorkspaceWindows.length)
            root._lastFocusedColumnIndex = Math.max(0, root.currentWorkspaceWindows.length - 1)
    }
    readonly property int effectiveColumnSlot: {
        const count = root.currentWorkspaceWindows.length
        if (count <= 0)
            return 0
        if (root.currentWindowIndex >= 0 && root.currentWindowIndex < count)
            return root.currentWindowIndex
        return Math.max(0, Math.min(count - 1, root._lastFocusedColumnIndex))
    }
    readonly property var columnOccupied: {
        const count = root.currentWorkspaceWindows.length
        if (count <= 0)
            return [false]
        const out = []
        for (let i = 0; i < count; ++i)
            out.push(true)
        return out
    }
    readonly property int columnsShown: columnMode ? Math.max(currentWorkspaceWindows.length, 1) : workspacesShown

    property bool showNumbers: false
    Timer {
        id: showNumbersTimer
        interval: (Config?.options.bar.autoHide.showWhenPressingSuper.delay ?? 100)
        repeat: false
        onTriggered: {
            root.showNumbers = true
        }
    }
    Connections {
        target: GlobalStates
        function onSuperDownChanged() {
            if (!Config?.options.bar.autoHide.showWhenPressingSuper.enable) return;
            if (GlobalStates.superDown) showNumbersTimer.restart();
            else {
                showNumbersTimer.stop();
                root.showNumbers = false;
            }
        }
        function onSuperReleaseMightTriggerChanged() { 
            showNumbersTimer.stop()
        }
    }

    Timer {
        id: updateWorkspaceOccupiedTimer
        interval: 50
        repeat: false
        onTriggered: doUpdateWorkspaceOccupied()
    }

    function updateWorkspaceOccupied() {
        updateWorkspaceOccupiedTimer.restart()
    }

    function doUpdateWorkspaceOccupied() {
        let nextOccupied
        if (CompositorService.isNiri) {
            const wsList = root.outputWorkspaces || []
            const windows = NiriService.windows || []
            const base = workspaceGroup * root.workspacesShown

            // Build set of workspace IDs that currently contain windows (O(n))
            const occupiedWorkspaceIds = new Set()
            for (let i = 0; i < windows.length; i++) {
                const wsId = windows[i]?.workspace_id
                if (wsId !== undefined && wsId !== null) occupiedWorkspaceIds.add(wsId)
            }

            nextOccupied = Array.from({ length: root.workspacesShown }, (_, i) => {
                const targetNumber = base + i + 1
                const ws = root.workspaceForSlot(targetNumber)
                if (!ws) return false
                return occupiedWorkspaceIds.has(ws.id)
            })
        } else {
            nextOccupied = Array.from({ length: root.workspacesShown }, (_, i) => {
                return Hyprland.workspaces.values.some(ws => ws.id === workspaceGroup * root.workspacesShown + i + 1);
            })
        }
        const cur = root.workspaceOccupied || []
        if (cur.length !== nextOccupied.length || nextOccupied.some((v, idx) => v !== cur[idx])) {
            workspaceOccupied = nextOccupied
        }
    }

    // Occupied workspace updates
    Component.onCompleted: {
        root.syncWorkspaceConfig()
        root.doUpdateWorkspaceOccupied()
        root.renderedWorkspaceCount = Math.max(root.workspacesShown, 1)
    }
    Connections {
        target: Hyprland.workspaces
        function onValuesChanged() {
            if (CompositorService.isHyprland)
                updateWorkspaceOccupied();
        }
    }
    Connections {
        target: Hyprland
        function onFocusedWorkspaceChanged() {
            if (CompositorService.isHyprland)
                updateWorkspaceOccupied();
        }
    }
    Connections {
        target: NiriService
        enabled: CompositorService.isNiri
        function onAllWorkspacesChanged() {
            updateWorkspaceOccupied();
        }
        function onCurrentOutputWorkspacesChanged() {
            updateWorkspaceOccupied();
        }
        function onWindowOrderChanged() {
            updateWorkspaceOccupied();
        }
    }
    onWorkspaceGroupChanged: {
        updateWorkspaceOccupied();
    }

    implicitWidth: root.vertical
        ? Appearance.sizes.verticalBarWidth
        : (root.hasExplicitWidth ? root.configuredWidth : (root.naturalWorkspaceButtonWidth * root.columnsShown))
    implicitHeight: root.vertical ? (root.naturalWorkspaceButtonWidth * root.columnsShown) : Appearance.sizes.barHeight

    // Scroll handler overlay - captures wheel events above all content
    MouseArea {
        z: 10
        anchors.fill: parent
        acceptedButtons: Qt.BackButton
        
        property int wheelStepCounter: 0
        readonly property int wheelStepsRequired: root.scrollSteps
        
        onPressed: (event) => {
            if (event.button === Qt.BackButton && CompositorService.isHyprland) {
                Hyprland.dispatch(`togglespecialworkspace`);
            }
        }
        
        onWheel: (event) => {
            wheelStepCounter += 1
            if (wheelStepCounter < wheelStepsRequired) return
            wheelStepCounter = 0
            const deltaX = event.angleDelta.x
            const deltaY = event.angleDelta.y
            let delta = deltaX !== 0 ? deltaX : -deltaY
            if (delta === 0) return
            
            if (root.invertScroll) delta = -delta
            const direction = delta > 0 ? 1 : -1

            pacmanStripLoader.item?.cancelMicroEffect?.()
            if (CompositorService.isNiri) {
                if (root.columnMode) {
                    // Column mode with wrap-around
                    const windowCount = root.currentWorkspaceWindows.length
                    if (windowCount <= 1) return
                    
                    if (root.wrapAround) {
                        const currentIdx = root.effectiveColumnSlot
                        if (direction > 0 && currentIdx >= windowCount - 1) {
                            // At last, go to first
                            NiriService.focusColumnFirst()
                        } else if (direction < 0 && currentIdx <= 0) {
                            // At first, go to last
                            NiriService.focusColumnLast()
                        } else {
                            if (direction > 0) NiriService.focusColumnRight()
                            else NiriService.focusColumnLeft()
                        }
                    } else {
                        if (direction > 0) NiriService.focusColumnRight()
                        else NiriService.focusColumnLeft()
                    }
                } else {
                    // Workspace mode with wrap-around
                    const wsCount = root.workspacesShown
                    const maxSlot = Math.max(wsCount, root.outputWorkspaces.length)
                    const currentWs = root.currentWorkspaceNumber
                    
                    // focusWorkspaceUp/Down act on the focused output, so scrolling
                    // this bar moved the *other* monitor's workspaces whenever focus
                    // was elsewhere. Step within our own slots and dispatch by id.
                    const step = direction > 0 ? 1 : -1

                    if (root.wrapAround) {
                        if (direction > 0 && currentWs >= maxSlot) {
                            // At last, go to first
                            root.switchToSlot(1)
                        } else if (direction < 0 && currentWs <= 1) {
                            // At first, go to last
                            root.switchToSlot(maxSlot)
                        } else {
                            root.switchToSlot(currentWs + step)
                        }
                    } else {
                        const target = currentWs + step
                        if (target >= 1 && target <= maxSlot)
                            root.switchToSlot(target)
                    }
                }
            } else if (CompositorService.isHyprland) {
                Hyprland.dispatch(direction > 0 ? `workspace r+1` : `workspace r-1`)
            }
        }
    }

    // Workspaces/Columns - background
    Grid {
        objectName: "workspaceOccupiedGrid"
        z: 1
        anchors.centerIn: parent
        visible: !root.columnMode && !root.pacmanMode

        rowSpacing: 0
        columnSpacing: 0
        columns: root.vertical ? 1 : root.renderedWorkspaceCount
        rows: root.vertical ? root.renderedWorkspaceCount : 1

        Repeater {
            model: root.renderedWorkspaceCount

            Rectangle {
                z: 1
                implicitWidth: workspaceButtonWidth
                implicitHeight: workspaceButtonWidth
                // No plain radius here: all four corners are per-corner bound, and
                // a Behavior on radius alongside them is the known "another
                // interceptor on property radius" warning (Qt supports one).
                Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                property bool previousOccupied: (workspaceOccupied[index-1] ?? false) && !(!activeWindow?.activated && currentWorkspaceNumber === index)
                property bool rightOccupied: (workspaceOccupied[index+1] ?? false) && !(!activeWindow?.activated && currentWorkspaceNumber === index+2)
                property real radiusPrev: previousOccupied ? 0 : (width / 2)
                property real radiusNext: rightOccupied ? 0 : (width / 2)

                topLeftRadius: radiusPrev
                bottomLeftRadius: root.vertical ? radiusNext : radiusPrev
                topRightRadius: root.vertical ? radiusPrev : radiusNext
                bottomRightRadius: radiusNext
                
                color: ColorUtils.transparentize(root.workspaceSecondaryContainer, 0.4)
                opacity: (workspaceOccupied[index] && !(!activeWindow?.activated && currentWorkspaceNumber === index+1)) ? 1 : 0

                Behavior on opacity {
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }
                Behavior on radiusPrev {
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }

                Behavior on radiusNext {
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }

            }

        }

    }

    // Active workspace indicator (workspace mode only)
    Rectangle {
        objectName: "workspaceActiveIndicator"
        z: 2
        visible: !root.columnMode && !root.pacmanMode
        // Make active ws indicator, which has a brighter color, smaller to look like it is of the same size as ws occupied highlight
        radius: Math.min(width, height) / 2
        color: root.workspaceIndicatorColor
        Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

        anchors {
            verticalCenter: vertical ? undefined : parent.verticalCenter
            horizontalCenter: vertical ? parent.horizontalCenter : undefined
        }

        AnimatedTabIndexPair {
            id: idxPair
            index: root.workspaceIndexInGroup
        }
        property real indicatorPosition: Math.min(idxPair.idx1, idxPair.idx2) * workspaceButtonWidth + root.activeWorkspaceMargin
        property real indicatorLength: Math.max(4, Math.abs(idxPair.idx1 - idxPair.idx2) * workspaceButtonWidth + workspaceButtonWidth - root.activeWorkspaceMargin * 2)
        property real indicatorThickness: Math.max(4, workspaceButtonWidth - root.activeWorkspaceMargin * 2)

        x: root.vertical ? null : (root.stripStartOffset + indicatorPosition)
        implicitWidth: root.vertical ? indicatorThickness : indicatorLength
        y: root.vertical ? indicatorPosition : null
        implicitHeight: root.vertical ? indicatorLength : indicatorThickness

    }

    Loader {
        id: pacmanStripLoader
        objectName: "pacmanStripLoader"
        z: 2
        readonly property int stripSlotCount: Math.max(1, root.columnMode ? root.columnsShown : root.renderedWorkspaceCount)
        width: root.vertical ? root.width : (root.workspaceButtonWidth * stripSlotCount)
        height: root.vertical ? (root.workspaceButtonWidth * stripSlotCount) : root.height
        x: (root.width - width) * 0.5
        y: root.columnMode
            ? (root.height - height) * 0.5
            : (root.vertical ? 0 : (root.height - height) * 0.5)
        active: root.pacmanMode
        visible: active
        opacity: root.showNumbers ? 0.22 : 1
        source: active ? Qt.resolvedUrl("PacmanWorkspaceStrip.qml") : ""
        onLoaded: item?.markInitialized?.()
        Behavior on opacity {
            enabled: Appearance.animationsEnabled
            NumberAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
        Binding { target: pacmanStripLoader.item; property: "workspaceCount"; value: root.columnMode ? root.columnsShown : root.renderedWorkspaceCount; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "activeSlot"; value: root.columnMode ? root.effectiveColumnSlot : Math.max(0, Math.min(root.renderedWorkspaceCount - 1, root.workspaceIndexInGroup)); when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "workspaceOccupied"; value: root.columnMode ? root.columnOccupied : root.workspaceOccupied; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "slotSize"; value: root.workspaceButtonWidth; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "activeMargin"; value: root.activeWorkspaceMargin; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "vertical"; value: root.vertical; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "contentRotation"; value: root.contentRotation; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "indicatorColor"; value: root.workspaceIndicatorColor; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "inactiveColor"; value: root.workspaceInactiveReadable; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "showNumbers"; value: root.showNumbers; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
        Binding { target: pacmanStripLoader.item; property: "stripHovered"; value: root.anyWorkspaceButtonHovered || root.columnButtonHovered; when: pacmanStripLoader.status === Loader.Ready && pacmanStripLoader.item !== null }
    }

    // Workspaces - numbers (workspace mode)
    Grid {
        z: 3
        visible: !root.columnMode

        columns: root.vertical ? 1 : root.renderedWorkspaceCount
        rows: root.vertical ? root.renderedWorkspaceCount : 1
        columnSpacing: 0
        rowSpacing: 0

        anchors.centerIn: parent

        Repeater {
            model: root.renderedWorkspaceCount

            Button {
                id: button
                property int workspaceValue: workspaceGroup * root.workspacesShown + index + 1
                hoverEnabled: true
                implicitHeight: vertical ? Appearance.sizes.verticalBarWidth : Appearance.sizes.barHeight
                implicitWidth: vertical ? Appearance.sizes.verticalBarWidth : workspaceButtonWidth
                onPressed: {
                    pacmanStripLoader.item?.cancelMicroEffect?.()
                    workspaceHoverDelay.stop()
                    workspacePreviewPopup.close()
                    workspaceOverviewPopup.close()
                    if (CompositorService.isNiri) {
                        root.switchToSlot(workspaceValue)
                    } else if (CompositorService.isHyprland) {
                        Hyprland.dispatch(`workspace ${workspaceValue}`)
                    }
                }

                onHoveredChanged: {
                    if (hovered) {
                        root.lastHoveredAnyWorkspaceButton = button
                        root.anyWorkspaceButtonHovered = true
                    } else if (root.lastHoveredAnyWorkspaceButton === button) {
                        root.anyWorkspaceButtonHovered = false
                    }
                    if (hovered && root.workspaceHoverPopupEnabled) {
                        root.lastHoveredWorkspaceButton = button
                        root.workspaceButtonHovered = true
                        if (CompositorService.isNiri && root.workspaceOverviewHoverEnabled) {
                            const visibleIds = (NiriService.windows ?? []).map(w => w.id)
                            WindowPreviewService.warmForOverview(visibleIds)
                            WindowPreviewService.captureForTaskView()
                        }
                        if (root.workspaceOverviewHoverEnabled) {
                            workspaceHoverDelay.stop()
                            workspacePreviewPopup.close()
                            root.showWorkspaceOverview(button.workspaceValue, button)
                        } else {
                            workspaceHoverDelay.restart()
                        }
                    } else {
                        workspaceHoverDelay.stop()
                        if (root.lastHoveredWorkspaceButton === button)
                            root.workspaceButtonHovered = false
                    }
                }

                Component.onDestruction: {
                    if (!root)
                        return
                    if (root.lastHoveredAnyWorkspaceButton === button) {
                        root.lastHoveredAnyWorkspaceButton = null
                        root.anyWorkspaceButtonHovered = false
                    }
                    if (root.lastHoveredWorkspaceButton === button) {
                        root.lastHoveredWorkspaceButton = null
                        root.workspaceButtonHovered = false
                    }
                }

                Timer {
                    id: workspaceHoverDelay
                    interval: Config.options?.dock?.hoverPreviewDelay ?? 400
                    repeat: false
                    onTriggered: {
                        if (!button.hovered || !root.workspaceHoverPopupEnabled || root.workspaceOverviewHoverEnabled)
                            return
                        if (root.workspaceOccupied[index])
                            root.showWorkspacePreview(button.workspaceValue, button)
                    }
                }

                width: vertical ? undefined : workspaceButtonWidth
                height: vertical ? workspaceButtonWidth : undefined

                background: Item {
                    id: workspaceButtonBackground
                    implicitWidth: workspaceButtonWidth
                    implicitHeight: workspaceButtonWidth
                    readonly property var niriWorkspace: CompositorService.isNiri 
                        ? root.workspaceForSlot(button.workspaceValue)
                        : null
                    property var biggestWindow: {
                        if (CompositorService.isNiri) {
                            if (!niriWorkspace) return null
                            const wins = NiriService.windows?.filter(w => w.workspace_id === niriWorkspace.id) ?? []
                            if (wins.length === 0) return null
                            return wins.find(w => w.is_focused) || wins[0]
                        } else {
                            return HyprlandData.biggestWindowForWorkspace(button.workspaceValue)
                        }
                    }
                    readonly property string biggestWindowAppClass: !biggestWindow
                        ? ""
                        : AppSearch.resolveWindowIdentity(biggestWindow)
                    property var mainAppIconSource: biggestWindowAppClass.length > 0
                        ? AppSearch.getIconSource(biggestWindowAppClass)
                        : ""

                    StyledText { // Workspace number text
                        objectName: "workspaceNumberText"
                        rotation: -root.contentRotation
                        opacity: root.pacmanMode
                            ? (root.showNumbers ? 1 : 0)
                            : (root.showNumbers
                                || ((root.alwaysShowNumbers && (!root.showAppIcons || !workspaceButtonBackground.biggestWindow || root.showNumbers))
                                || (root.showNumbers && !root.showAppIcons)
                                ) ? 1 : 0)
                        z: 3

                        anchors.centerIn: parent
                        width: Math.max(0, workspaceButtonWidth - 2)
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font {
                            pixelSize: Math.max(8, Math.round(Appearance.font.pixelSize.small * Appearance.sizes.barModuleScale) - ((text.length - 1) * (text !== "10") * 2))
                            family: root.useNerdFont ? (Appearance.font.family.iconNerd ?? "") : (defaultFont ?? "")
                        }
                        text: {
                            const label = root._workspaceLabel(
                                workspaceButtonBackground.niriWorkspace,
                                button.workspaceValue)
                            return typeof label === "string" ? label : ""
                        }
                        elide: Text.ElideRight
                        color: root.pacmanMode
                            ? ((currentWorkspaceNumber == button.workspaceValue)
                                ? ColorUtils.ensureReadable(root.workspacePrimary, Appearance.colors.colLayer0Base, 4.5)
                                : ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, Appearance.colors.colLayer0Base, 4.5))
                            : ((currentWorkspaceNumber == button.workspaceValue)
                                ? root.workspaceOnPrimaryReadable
                                : (workspaceOccupied[index] ? root.workspaceOnSecondaryReadable
                                    : root.workspaceInactiveReadable))

                        Behavior on opacity {
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }
                    Loader { // Compact workspace marker when no app icon/number is shown
                        id: wsMarker
                        rotation: -root.contentRotation
                        opacity: (root.alwaysShowNumbers
                            || root.showNumbers
                            || (root.showAppIcons && workspaceButtonBackground.biggestWindow)
                            ) ? 0 : 1
                        visible: !root.pacmanMode && opacity > 0
                        anchors.centerIn: parent
                        readonly property color markerColor: (currentWorkspaceNumber == button.workspaceValue)
                            ? root.workspaceOnPrimaryReadable
                            : (workspaceOccupied[index] ? root.workspaceOnSecondaryReadable
                                : root.workspaceInactiveReadable)
                        sourceComponent: root.indicatorStyle === "icon" ? workspaceIconMarker : workspaceDotMarker

                        Component {
                            id: workspaceDotMarker
                            Rectangle {
                                width: workspaceButtonWidth * 0.18
                                height: width
                                radius: width / 2
                                color: wsMarker.markerColor
                            }
                        }

                        Component {
                            id: workspaceIconMarker
                            MaterialSymbol {
                                iconSize: workspaceButtonWidth * 0.5
                                color: wsMarker.markerColor
                                text: {
                                    switch (button.workspaceValue) {
                                    case 1: return "code"
                                    case 2: return "public"
                                    case 3: return "music_note"
                                    case 4: return "edit_square"
                                    case 5: return "image"
                                    case 6: return "forum"
                                    case 7: return "browser_updated"
                                    case 8: return "finance_mode"
                                    case 9: return "monitor"
                                    case 10: return "analytics"
                                    default: return "circle"
                                    }
                                }
                            }
                        }

                        Behavior on opacity {
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }
                    Item { // Main app icon
                        anchors.centerIn: parent
                        rotation: -root.contentRotation
                        width: workspaceButtonWidth
                        height: workspaceButtonWidth
                        opacity: !root.showAppIcons ? 0 :
                            (workspaceButtonBackground.biggestWindow && !root.showNumbers && root.showAppIcons) ?
                            1 : workspaceButtonBackground.biggestWindow ? workspaceIconOpacityShrinked : 0
                        visible: !root.pacmanMode && opacity > 0
                        IconImage {
                            id: mainAppIcon
                            anchors.bottom: parent.bottom
                            anchors.right: parent.right
                            anchors.bottomMargin: (!root.showNumbers && root.showAppIcons) ?
                                (workspaceButtonWidth - workspaceIconSize) / 2 : workspaceIconMarginShrinked
                            anchors.rightMargin: (!root.showNumbers && root.showAppIcons) ?
                                (workspaceButtonWidth - workspaceIconSize) / 2 : workspaceIconMarginShrinked

                            source: workspaceButtonBackground.mainAppIconSource
                            implicitSize: (!root.showNumbers && root.showAppIcons) ? workspaceIconSize : workspaceIconSizeShrinked

                            Behavior on opacity {
                                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                            }
                            Behavior on anchors.bottomMargin {
                                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                            }
                            Behavior on anchors.rightMargin {
                                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                            }
                            Behavior on implicitSize {
                                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                            }
                        }

                        Loader {
                            id: mainAppIconMonochromeLoader
                            objectName: "workspaceAppIconMonochromeLoader"
                            active: root.monochromeIcons && !root.pacmanMode
                            anchors.fill: mainAppIcon
                            sourceComponent: Item {
                                Desaturate {
                                    id: desaturatedIcon
                                    visible: false // There's already color overlay
                                    anchors.fill: parent
                                    source: mainAppIcon
                                    desaturation: 0.8
                                }
                                ColorOverlay {
                                    anchors.fill: desaturatedIcon
                                    source: desaturatedIcon
                                    color: ColorUtils.transparentize(wsMarker.markerColor, 0.9)
                                }
                            }
                        }
                    }
                }
                

            }

        }

    }

    BarWorkspaceOverview {
        id: workspaceOverviewPopup
        fallbackAnchorItem: root
        dockHovered: root.workspaceButtonHovered
        barPosition: root.barPosition
        verticalLayout: root.popupVertical
    }

    // Compatibility fallback when workspace Overview hover is disabled.
    BarTaskbarPreview {
        id: workspacePreviewPopup
        dockHovered: root.workspaceButtonHovered
        barPosition: root.barPosition
        verticalLayout: root.popupVertical
    }

    onColumnModeChanged: {
        pacmanStripLoader.item?.cancelMicroEffect?.()
        if (root.columnMode) {
            workspaceOverviewPopup.close()
            workspacePreviewPopup.close()
            root.workspaceButtonHovered = false
            root.anyWorkspaceButtonHovered = false
            root.lastHoveredAnyWorkspaceButton = null
        } else {
            root.columnButtonHovered = false
            root.lastHoveredColumnButton = null
        }
    }

    // Column mode - background (same style as workspace mode)
    Grid {
        objectName: "columnOccupiedGrid"
        z: 1
        anchors.centerIn: parent
        visible: root.columnMode && !root.pacmanMode && root.currentWorkspaceWindows.length > 0

        rowSpacing: 0
        columnSpacing: 0
        columns: root.vertical ? 1 : root.currentWorkspaceWindows.length
        rows: root.vertical ? root.currentWorkspaceWindows.length : 1

        Repeater {
            model: root.currentWorkspaceWindows.length

            Rectangle {
                z: 1
                implicitWidth: workspaceButtonWidth
                implicitHeight: workspaceButtonWidth
                // Per-corner radii below own every corner; see note on the
                // occupied-cell Rectangle above about the interceptor warning.
                property bool previousExists: index > 0
                property bool nextExists: index < root.currentWorkspaceWindows.length - 1
                property real radiusPrev: previousExists ? 0 : (width / 2)
                property real radiusNext: nextExists ? 0 : (width / 2)

                topLeftRadius: radiusPrev
                bottomLeftRadius: root.vertical ? radiusNext : radiusPrev
                topRightRadius: root.vertical ? radiusPrev : radiusNext
                bottomRightRadius: radiusNext
                
                color: ColorUtils.transparentize(root.workspaceSecondaryContainer, 0.4)

                Behavior on radiusPrev {
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }
                Behavior on radiusNext {
                    animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
                }
            }
        }
    }

    // Column mode - active indicator
    Rectangle {
        objectName: "columnActiveIndicator"
        z: 2
        visible: root.columnMode && !root.pacmanMode && root.currentWindowIndex >= 0
        radius: Math.min(width, height) / 2
        color: root.workspacePrimary
        Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

        anchors {
            verticalCenter: vertical ? undefined : parent.verticalCenter
            horizontalCenter: vertical ? parent.horizontalCenter : undefined
        }

        AnimatedTabIndexPair {
            id: columnIdxPair
            index: root.currentWindowIndex
        }
        property real indicatorPosition: Math.min(columnIdxPair.idx1, columnIdxPair.idx2) * workspaceButtonWidth + root.activeWorkspaceMargin
        property real indicatorLength: Math.max(4, Math.abs(columnIdxPair.idx1 - columnIdxPair.idx2) * workspaceButtonWidth + workspaceButtonWidth - root.activeWorkspaceMargin * 2)
        property real indicatorThickness: Math.max(4, workspaceButtonWidth - root.activeWorkspaceMargin * 2)

        x: root.vertical ? null : (root.stripStartOffset + indicatorPosition)
        implicitWidth: root.vertical ? indicatorThickness : indicatorLength
        y: root.vertical ? indicatorPosition : null
        implicitHeight: root.vertical ? indicatorLength : indicatorThickness
    }

    // Column mode - buttons with icons
    Grid {
        z: 3
        visible: root.columnMode
        anchors.centerIn: parent
        
        columns: root.vertical ? 1 : Math.max(root.currentWorkspaceWindows.length, 1)
        rows: root.vertical ? Math.max(root.currentWorkspaceWindows.length, 1) : 1
        columnSpacing: 0
        rowSpacing: 0

        Repeater {
            model: root.currentWorkspaceWindows

            Button {
                id: columnButton
                required property var modelData
                required property int index
                hoverEnabled: true
                
                implicitHeight: vertical ? Appearance.sizes.verticalBarWidth : Appearance.sizes.barHeight
                implicitWidth: vertical ? Appearance.sizes.verticalBarWidth : workspaceButtonWidth
                width: vertical ? undefined : workspaceButtonWidth
                height: vertical ? workspaceButtonWidth : undefined
                
                onPressed: {
                    pacmanStripLoader.item?.cancelMicroEffect?.()
                    if (modelData?.id !== undefined) {
                        NiriService.focusWindow(modelData.id)
                    }
                }

                onHoveredChanged: {
                    if (hovered) {
                        root.lastHoveredColumnButton = columnButton
                        root.columnButtonHovered = true
                    } else if (root.lastHoveredColumnButton === columnButton) {
                        root.columnButtonHovered = false
                    }
                }

                Component.onDestruction: {
                    if (root.lastHoveredColumnButton === columnButton) {
                        root.lastHoveredColumnButton = null
                        root.columnButtonHovered = false
                    }
                }

                background: Item {
                    implicitWidth: workspaceButtonWidth
                    implicitHeight: workspaceButtonWidth
                    
                    property string appIconSource: AppSearch.getIconSource(AppSearch.resolveWindowIdentity(columnButton.modelData))
                    property bool isActive: columnButton.index === root.effectiveColumnSlot
                    property color dotColor: isActive ? root.workspaceOnPrimary : root.workspaceOnSecondaryContainer

                    StyledText {
                        objectName: "columnNumberText"
                        rotation: -root.contentRotation
                        opacity: root.pacmanMode && root.showNumbers ? 1 : 0
                        visible: root.pacmanMode && opacity > 0
                        z: 3
                        anchors.centerIn: parent
                        width: Math.max(0, workspaceButtonWidth - 2)
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        font.pixelSize: Math.max(8, Math.round(Appearance.font.pixelSize.small * Appearance.sizes.barModuleScale))
                        elide: Text.ElideRight
                        text: String(columnButton.index + 1)
                        color: parent.isActive
                            ? ColorUtils.ensureReadable(root.workspacePrimary, Appearance.colors.colLayer0Base, 4.5)
                            : ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, Appearance.colors.colLayer0Base, 4.5)

                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }

                    // Dot (when showAppIcons is off) - always hidden in column mode
                    Rectangle {
                        id: columnDot
                        opacity: 0  // Column mode always shows icons
                        visible: opacity > 0
                        anchors.centerIn: parent
                        width: workspaceButtonWidth * 0.18
                        height: width
                        radius: width / 2
                        color: parent.dotColor

                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }

                    // App icon - visible in default column mode, hidden in Pacman mode
                    Item {
                        objectName: "columnAppIconContainer"
                        anchors.centerIn: parent
                        rotation: -root.contentRotation
                        width: workspaceButtonWidth
                        height: workspaceButtonWidth
                        opacity: root.pacmanMode ? 0 : 1
                        visible: !root.pacmanMode

                        IconImage {
                            id: columnAppIcon
                            anchors.centerIn: parent
                            source: parent.parent.appIconSource
                            implicitSize: root.workspaceIconSize

                            Behavior on opacity {
                                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                            }
                        }

                        Loader {
                            id: colMonochromeLoader
                            objectName: "columnAppIconMonochromeLoader"
                            active: root.monochromeIcons && !root.pacmanMode
                            anchors.fill: columnAppIcon
                            sourceComponent: Item {
                                Desaturate {
                                    id: colDesaturatedIcon
                                    visible: false
                                    anchors.fill: parent
                                    source: columnAppIcon
                                    desaturation: 0.8
                                }
                                ColorOverlay {
                                    anchors.fill: colDesaturatedIcon
                                    source: colDesaturatedIcon
                                    color: ColorUtils.transparentize(columnDot.color, 0.9)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

}
