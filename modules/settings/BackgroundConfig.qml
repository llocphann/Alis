import qs
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks

ContentPage {
    id: root
    settingsPageIndex: 3
    settingsPageName: Translation.tr("Wallpaper")

    property bool isIiActive: true
    property string activeSection: "source"
    readonly property bool screensTaskActive: root.isIiActive

    // Edit scope for Studio transform & live color grading ("global" | "wallpaper")
    property string editScope: "global"
    property bool _editScopeUserPinned: false
    readonly property var _studioScreen: GlobalStates.primaryScreen ?? Quickshell.screens[0] ?? null
    readonly property string studioWallpaperPath: {
        if (WallpaperListener.multiMonitorEnabled && root._studioScreen) {
            const monName = WallpaperListener.getMonitorName(root._studioScreen)
            const monData = WallpaperListener.effectivePerMonitor[monName]
            if (monData && monData.path)
                return monData.path
        }
        return Config.options?.background?.wallpaperPath ?? ""
    }
    readonly property bool studioHasOverride: root.studioWallpaperPath.length > 0
        && WallpaperOverrides.hasOverride(root.studioWallpaperPath)
    readonly property bool editingThisWallpaper: WallpaperOverrides.enabled
        && root.editScope === "wallpaper"
        && root.studioWallpaperPath.length > 0
    readonly property var studioEffective: root.editingThisWallpaper
        ? WallpaperOverrides.resolvedFor(root.studioWallpaperPath)
        : WallpaperOverrides.globalDefaults()

    readonly property bool studioFlipH: Boolean(root.studioEffective.flipH ?? false)
    readonly property bool studioFlipV: Boolean(root.studioEffective.flipV ?? false)
    readonly property var studioGrading: root.studioEffective.grading ?? ({})
    readonly property real studioBrightness: Number(root.studioGrading.brightness ?? 0.0)
    readonly property real studioContrast: Number(root.studioGrading.contrast ?? 1.0)
    readonly property real studioSaturation: Number(root.studioGrading.saturation ?? 1.0)
    readonly property real studioHue: Number(root.studioGrading.hue ?? 0.0)
    readonly property real studioTintStrength: Number(root.studioGrading.tintStrength ?? 0.0)
    readonly property real studioVignette: Number(root.studioGrading.vignette ?? 0.0)
    readonly property bool studioHasActiveGrading: Math.abs(root.studioBrightness) > 0.001
        || Math.abs(root.studioContrast - 1.0) > 0.001
        || Math.abs(root.studioSaturation - 1.0) > 0.001
        || Math.abs(root.studioHue) > 0.05
        || root.studioTintStrength > 0.001
        || root.studioVignette > 0.001

    function _syncInitialEditScope(): void {
        if (root._editScopeUserPinned)
            return
        root.editScope = root.studioHasOverride ? "wallpaper" : "global"
    }

    Component.onCompleted: root._syncInitialEditScope()
    onStudioWallpaperPathChanged: {
        if (root.studioWallpaperPath.length === 0)
            root.editScope = "global"
        else if (!root._editScopeUserPinned)
            root._syncInitialEditScope()
    }
    Connections {
        target: WallpaperOverrides
        function onReadyChanged(): void {
            if (WallpaperOverrides.ready)
                root._syncInitialEditScope()
        }
    }

    function setStudioField(globalKey: string, overrideKey: string, value: var): void {
        if (String(overrideKey ?? "").startsWith("grading."))
            Wallpapers.clearRandomizedMoodLabel()
        if (root.editingThisWallpaper)
            WallpaperOverrides.setField(root.studioWallpaperPath, overrideKey, value)
        else
            Config.setNestedValue(globalKey, value)
    }

    function setStudioPan(panX: real, panY: real): void {
        if (root.editingThisWallpaper) {
            WallpaperOverrides.setOverride(root.studioWallpaperPath, { pan: { x: panX, y: panY } })
        } else {
            Config.setNestedValues({
                "background.pan.x": panX,
                "background.pan.y": panY
            })
        }
    }

    function resetStudioPan(): void {
        if (root.editingThisWallpaper) {
            WallpaperOverrides.setOverride(root.studioWallpaperPath, { pan: { x: 0.0, y: 0.0, zoom: 1.0 } })
        } else {
            Config.setNestedValues({
                "background.pan.x": 0.0,
                "background.pan.y": 0.0,
                "background.pan.zoom": 1.0
            })
        }
    }

    function randomizeStudioGrading(): void {
        const scope = root.editingThisWallpaper ? "wallpaper" : "global"
        const generated = Wallpapers.randomizeWallpaperGrading(root.studioWallpaperPath, scope, Appearance.m3colors.darkmode)
        if (generated)
            Wallpapers.reapplyAutoThemeForGradedWallpaper(root.studioWallpaperPath, Appearance.m3colors.darkmode)
    }

    function resetStudioGrading(): void {
        Wallpapers.clearRandomizedMoodLabel()
        const neutral = { brightness: 0.0, contrast: 1.0, saturation: 1.0, hue: 0.0, tintStrength: 0.0, vignette: 0.0 }
        if (root.editingThisWallpaper) {
            WallpaperOverrides.setOverride(root.studioWallpaperPath, { grading: neutral })
        } else {
            Config.setNestedValues({
                "background.grading.brightness": 0.0,
                "background.grading.contrast": 1.0,
                "background.grading.saturation": 1.0,
                "background.grading.hue": 0.0,
                "background.grading.tintStrength": 0.0,
                "background.grading.vignette": 0.0
            })
        }
        Wallpapers.reapplyAutoThemeForGradedWallpaper(root.studioWallpaperPath, Appearance.m3colors.darkmode)
    }

    Component {
        id: studioGradeEffectComponent
        ShaderEffect {
            property variant source
            property real brightness: root.studioBrightness
            property real contrast: root.studioContrast
            property real saturation: root.studioSaturation
            property real hueRad: root.studioHue * Math.PI / 180.0
            property real tintStrength: root.studioTintStrength
            property real vignette: root.studioVignette
            property color tintColor: Appearance.colors.colPrimary
            fragmentShader: Qt.resolvedUrl("../background/shaders/WallpaperGrade.frag.qsb")
        }
    }

    onActiveSectionChanged: {
        if (activeSection === "effects" || activeSection === "motion" || activeSection === "screens")
            activeSection = "source"
    }

    function normalizeFolderPath(rawText: string): string {
        const trimmed = String(rawText ?? "").trim()
        if (trimmed === "~")
            return Directories.homePath
        if (trimmed.startsWith("~/"))
            return Directories.homePath + trimmed.slice(1)
        return trimmed
    }

    SettingsTaskNavigator {
        visible: root.isIiActive
        showTabBar: false
        showIntro: false
        icon: "texture"
        title: Translation.tr("Wallpaper")
        description: Translation.tr("Wallpaper source, rotation, motion and effects.")
        summary: Translation.tr("Source & Transitions · Screens & Scaling · Effects & Backdrop")
        currentValue: "source"
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Wallpaper"), icon: "texture", value: "source" }
        ]
    }

    // 01: Wallpaper Hero & Scaling
    SettingsCardSection {
        id: scalingCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "wallpaper"
        title: Translation.tr("Wallpaper scaling")

        SettingsGroup {
            id: scalingGroup

            // Balanced 2-column Studio Wallpaper Card (true screen aspect ratio, uncropped at 1.0x)
            Rectangle {
                id: panCard
                objectName: "wallpaperStudioCard"
                Layout.fillWidth: true
                Layout.fillHeight: false
                Layout.minimumWidth: 0
                visible: true

                readonly property var _screen: root._studioScreen
                readonly property real screenAspect: _screen ? (_screen.width / Math.max(1, _screen.height)) : (16 / 9)
                readonly property string currentFillMode: String(root.studioEffective.fillMode ?? "fill")
                readonly property bool isFillMode: currentFillMode === "fill"
                readonly property bool isTileMode: currentFillMode === "tile"
                readonly property real currentPanX: Number(root.studioEffective.pan?.x ?? 0.0)
                readonly property real currentPanY: Number(root.studioEffective.pan?.y ?? 0.0)
                readonly property real currentPanZoom: Math.max(1.0, Math.min(3.0, Number(root.studioEffective.pan?.zoom ?? 1.0)))
                readonly property bool hasPan: currentPanX !== 0.0 || currentPanY !== 0.0 || currentPanZoom !== 1.0
                readonly property bool twoCol: panCard.width >= Math.round(680 * Appearance.fontSizeScale)
                readonly property real innerContentWidth: Math.max(240, panCard.width - 24)
                readonly property real maxPreviewWidth: twoCol
                    ? Math.round((innerContentWidth - 16) * 0.49)
                    : Math.min(innerContentWidth, Math.round(215 * screenAspect))
                readonly property real previewTargetHeight: Math.max(
                    88,
                    Math.min(220, Math.round(maxPreviewWidth / Math.max(0.35, screenAspect)))
                )
                readonly property real previewTargetWidth: Math.max(
                    88,
                    Math.min(maxPreviewWidth, Math.round(previewTargetHeight * screenAspect))
                )

                implicitHeight: panStudioGrid.implicitHeight + 24
                radius: SettingsMaterialPreset.cardRadius
                color: SettingsMaterialPreset.controlSurface
                border.width: 0
                clip: true

                GridLayout {
                    id: panStudioGrid
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 12
                    columns: panCard.twoCol ? 2 : 1
                    columnSpacing: 16
                    rowSpacing: 12

                    // Left column: aspect-ratio-locked interactive wallpaper viewport
                    ColumnLayout {
                        id: panPreviewColumn
                        Layout.fillWidth: !panCard.twoCol
                        Layout.preferredWidth: panCard.twoCol ? panCard.previewTargetWidth : -1
                        Layout.minimumWidth: panCard.twoCol ? panCard.previewTargetWidth : 0
                        Layout.maximumWidth: panCard.twoCol ? panCard.previewTargetWidth : 16777215
                        Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                        spacing: 6

                        Rectangle {
                            id: panViewport
                            objectName: "wallpaperPanViewport"
                            Layout.preferredWidth: panCard.previewTargetWidth
                            Layout.minimumWidth: panCard.previewTargetWidth
                            Layout.maximumWidth: panCard.previewTargetWidth
                            Layout.preferredHeight: panCard.previewTargetHeight
                            Layout.alignment: Qt.AlignHCenter
                            implicitWidth: panCard.previewTargetWidth
                            implicitHeight: panCard.previewTargetHeight
                            radius: SettingsMaterialPreset.groupRadius
                            color: Appearance.colors.colLayer0
                            clip: true
                            border.width: panDragArea.dragging ? 2 : 1
                            border.color: panDragArea.dragging
                                ? Appearance.colors.colPrimary
                                : SettingsMaterialPreset.groupBorderColor

                            Behavior on border.width {
                                enabled: Appearance.animationsEnabled
                                animation: NumberAnimation { duration: 120 }
                            }

                            StyledImage {
                                id: panWallpaperImage
                                objectName: "wallpaperStudioPreviewImage"
                                property bool _animFillReady: panCard.isFillMode
                                readonly property string wpPath: root.studioWallpaperPath
                                readonly property bool isVideo: WallpaperListener.isVideoPath(wpPath)
                                readonly property string previewPath: isVideo
                                    ? Wallpapers.getVideoFirstFramePath(wpPath) : wpPath
                                readonly property var natDims: Wallpapers.wallpaperDimensionsFor(previewPath)
                                readonly property real screenW: panCard._screen ? Math.max(1, panCard._screen.width) : 1920
                                readonly property real screenH: panCard._screen ? Math.max(1, panCard._screen.height) : 1080
                                readonly property size tileSourceSize: Wallpapers.tileSourceSizeFor(
                                    natDims?.width ?? screenW,
                                    natDims?.height ?? screenH,
                                    screenW,
                                    screenH,
                                    true)
                                source: root.screensTaskActive && previewPath
                                    ? (previewPath.startsWith("file://") ? previewPath : "file://" + previewPath)
                                    : ""
                                sourceSize: panCard.isTileMode ? tileSourceSize : Qt.size(1200, 0)
                                cache: false
                                fillMode: panCard.isTileMode ? Image.Tile : Image.Stretch
                                horizontalAlignment: panCard.isTileMode ? Image.AlignLeft : Image.AlignHCenter
                                verticalAlignment: panCard.isTileMode ? Image.AlignTop : Image.AlignVCenter
                                visible: status === Image.Ready || (status === Image.Loading && implicitWidth > 0)
                                opacity: visible ? 1 : 0

                                Connections {
                                    target: panCard
                                    function onIsFillModeChanged(): void {
                                        if (!panCard.isFillMode) {
                                            panWallpaperImage._animFillReady = false
                                        } else {
                                            Qt.callLater(() => {
                                                panWallpaperImage._animFillReady = panCard.isFillMode
                                            })
                                        }
                                    }
                                }

                                // 0-FBO Flip H/V live preview + exact 1:1 screen-to-viewport scale in Tile mode
                                transform: [
                                    Scale {
                                        origin.x: panWallpaperImage.width / 2
                                        origin.y: panWallpaperImage.height / 2
                                        xScale: root.studioFlipH ? -1 : 1
                                        yScale: root.studioFlipV ? -1 : 1
                                    },
                                    Scale {
                                        origin.x: 0
                                        origin.y: 0
                                        xScale: panCard.isTileMode ? (panViewport.width / Math.max(1, panWallpaperImage.width)) : 1
                                        yScale: panCard.isTileMode ? (panViewport.height / Math.max(1, panWallpaperImage.height)) : 1
                                    }
                                ]

                                // Live WallpaperGrade shader preview (0-FBO bypass when neutral)
                                layer.enabled: root.studioHasActiveGrading
                                    && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                                    && panViewport.GraphicsInfo.api !== GraphicsInfo.Software
                                layer.smooth: true
                                layer.textureSize: panCard.isTileMode
                                    ? Qt.size(Math.max(1, Math.round(panViewport.width)), Math.max(1, Math.round(panViewport.height)))
                                    : Qt.size(0, 0)
                                layer.effect: studioGradeEffectComponent

                                Component.onCompleted: {
                                    if (root.screensTaskActive && isVideo)
                                        Wallpapers.ensureVideoFirstFrame(wpPath)
                                    if (root.screensTaskActive && previewPath)
                                        Wallpapers.ensureWallpaperDimensions(previewPath)
                                }
                                onWpPathChanged: {
                                    if (root.screensTaskActive && isVideo)
                                        Wallpapers.ensureVideoFirstFrame(wpPath)
                                }
                                onPreviewPathChanged: {
                                    if (root.screensTaskActive && previewPath)
                                        Wallpapers.ensureWallpaperDimensions(previewPath)
                                }

                                readonly property real imgNatW: (natDims && natDims.width > 0)
                                    ? natDims.width : (implicitWidth > 0 ? implicitWidth : 1)
                                readonly property real imgNatH: (natDims && natDims.height > 0)
                                    ? natDims.height : (implicitHeight > 0 ? implicitHeight : 1)
                                readonly property real baseScale: {
                                    if (panCard.currentFillMode === "fit")
                                        return Math.min(panViewport.width / imgNatW, panViewport.height / imgNatH)
                                    if (panCard.currentFillMode === "center") {
                                        if (natDims && natDims.width > 0 && natDims.height > 0)
                                            return Math.min(panViewport.width / screenW, panViewport.height / screenH)
                                        return Math.min(panViewport.width / imgNatW, panViewport.height / imgNatH)
                                    }
                                    return Math.max(panViewport.width / imgNatW, panViewport.height / imgNatH)
                                }
                                readonly property real scaleToFill: baseScale * (panCard.isFillMode ? panCard.currentPanZoom : 1.0)
                                readonly property real scaledW: panCard.isTileMode ? screenW : (imgNatW * scaleToFill)
                                readonly property real scaledH: panCard.isTileMode ? screenH : (imgNatH * scaleToFill)
                                readonly property real excessX: panCard.isTileMode ? 0 : Math.max(0, scaledW - panViewport.width)
                                readonly property real excessY: panCard.isTileMode ? 0 : Math.max(0, scaledH - panViewport.height)

                                property real _animPanX: panDragArea.dragging
                                    ? (excessX > 0 ? Math.max(-1, Math.min(1, (panDragArea.dragImageX + excessX / 2) / (excessX / 2))) : 0)
                                    : panCard.currentPanX
                                property real _animPanY: panDragArea.dragging
                                    ? (excessY > 0 ? Math.max(-1, Math.min(1, (panDragArea.dragImageY + excessY / 2) / (excessY / 2))) : 0)
                                    : panCard.currentPanY
                                Behavior on _animPanX {
                                    enabled: Appearance.animationsEnabled && !panDragArea.dragging && panCard.isFillMode && panWallpaperImage._animFillReady
                                    animation: NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }
                                Behavior on _animPanY {
                                    enabled: Appearance.animationsEnabled && !panDragArea.dragging && panCard.isFillMode && panWallpaperImage._animFillReady
                                    animation: NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }

                                width: scaledW
                                height: scaledH

                                readonly property real _liveExcessX: panCard.isTileMode ? 0 : Math.max(0, width - panViewport.width)
                                readonly property real _liveExcessY: panCard.isTileMode ? 0 : Math.max(0, height - panViewport.height)
                                readonly property real restX: panCard.isTileMode
                                    ? 0
                                    : ((panCard.isFillMode && scaledW > panViewport.width)
                                        ? (-(excessX / 2) + (panCard.currentPanX * excessX / 2))
                                        : Math.round((panViewport.width - scaledW) / 2))
                                readonly property real restY: panCard.isTileMode
                                    ? 0
                                    : ((panCard.isFillMode && scaledH > panViewport.height)
                                        ? (-(excessY / 2) + (panCard.currentPanY * excessY / 2))
                                        : Math.round((panViewport.height - scaledH) / 2))

                                x: panCard.isTileMode
                                    ? 0
                                    : (panDragArea.dragging
                                        ? panDragArea.dragImageX
                                        : ((panCard.isFillMode && width > panViewport.width)
                                            ? (-(_liveExcessX / 2) + (Math.max(-1, Math.min(1, _animPanX)) * _liveExcessX / 2))
                                            : Math.round((panViewport.width - width) / 2)))
                                y: panCard.isTileMode
                                    ? 0
                                    : (panDragArea.dragging
                                        ? panDragArea.dragImageY
                                        : ((panCard.isFillMode && height > panViewport.height)
                                            ? (-(_liveExcessY / 2) + (Math.max(-1, Math.min(1, _animPanY)) * _liveExcessY / 2))
                                            : Math.round((panViewport.height - height) / 2)))

                                Behavior on width {
                                    enabled: Appearance.animationsEnabled && !panDragArea.dragging && panCard.isFillMode && panWallpaperImage._animFillReady
                                    animation: NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }
                                Behavior on height {
                                    enabled: Appearance.animationsEnabled && !panDragArea.dragging && panCard.isFillMode && panWallpaperImage._animFillReady
                                    animation: NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }
                            }

                            StyledText {
                                anchors.centerIn: parent
                                visible: !panWallpaperImage.visible
                                text: Translation.tr("No wallpaper")
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.small
                            }

                            MouseArea {
                                id: panDragArea
                                objectName: "wallpaperPanDragArea"
                                anchors.fill: parent
                                preventStealing: true
                                cursorShape: dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                enabled: panWallpaperImage.visible && panCard.isFillMode
                                scrollGestureEnabled: false

                                property bool dragging: false
                                property bool _dragMoved: false
                                property real _pressMouseX: 0
                                property real _pressMouseY: 0
                                property real _pressStartX: 0
                                property real _pressStartY: 0
                                property real dragImageX: 0
                                property real dragImageY: 0

                                onPressed: mouse => {
                                    if (!panWallpaperImage.visible || !panCard.isFillMode) return
                                    _pressMouseX = mouse.x
                                    _pressMouseY = mouse.y
                                    _pressStartX = panWallpaperImage.x
                                    _pressStartY = panWallpaperImage.y
                                    dragImageX = panWallpaperImage.x
                                    dragImageY = panWallpaperImage.y
                                    _dragMoved = false
                                    dragging = true
                                }

                                onPositionChanged: mouse => {
                                    if (!dragging) return
                                    const dx = mouse.x - _pressMouseX
                                    const dy = mouse.y - _pressMouseY
                                    const ex = panWallpaperImage.excessX
                                    const ey = panWallpaperImage.excessY
                                    if ((ex > 0 || ey > 0) && (Math.abs(dx) > 1 || Math.abs(dy) > 1))
                                        _dragMoved = true
                                    dragImageX = Math.max(-ex, Math.min(0, _pressStartX + dx))
                                    dragImageY = Math.max(-ey, Math.min(0, _pressStartY + dy))
                                }

                                onReleased: {
                                    if (!dragging) return
                                    const didMove = _dragMoved
                                    const ex = panWallpaperImage.excessX
                                    const ey = panWallpaperImage.excessY
                                    const newPanX = ex > 0 ? Math.max(-1, Math.min(1, (dragImageX + ex / 2) / (ex / 2))) : 0
                                    const newPanY = ey > 0 ? Math.max(-1, Math.min(1, (dragImageY + ey / 2) / (ey / 2))) : 0
                                    if (didMove)
                                        root.setStudioPan(Math.round(newPanX * 100) / 100, Math.round(newPanY * 100) / 100)
                                    dragging = false
                                    _dragMoved = false
                                }

                                onCanceled: {
                                    dragging = false
                                    _dragMoved = false
                                }

                                onWheel: wheel => {
                                    if (!panCard.isFillMode || dragging) return
                                    const rawDelta = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.angleDelta.x
                                    if (rawDelta === 0) return
                                    const step = rawDelta > 0 ? 0.1 : -0.1
                                    const newZoom = Math.max(1.0, Math.min(3.0, Math.round((panCard.currentPanZoom + step) * 10) / 10))
                                    if (newZoom !== panCard.currentPanZoom)
                                        root.setStudioField("background.pan.zoom", "pan.zoom", newZoom)
                                }
                            }

                            Rectangle {
                                anchors { top: parent.top; right: parent.right; margins: 8 }
                                width: zoomBadgeLabel.implicitWidth + 12
                                height: zoomBadgeLabel.implicitHeight + 6
                                radius: SettingsMaterialPreset.groupRadius
                                color: Qt.rgba(0, 0, 0, 0.6)
                                visible: panCard.isFillMode && panCard.currentPanZoom !== 1.0

                                StyledText {
                                    id: zoomBadgeLabel
                                    anchors.centerIn: parent
                                    text: panCard.currentPanZoom.toFixed(1) + "×"
                                    color: "white"
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Medium
                                }
                            }

                            Rectangle {
                                anchors.centerIn: parent
                                width: 1; height: parent.height
                                color: Qt.rgba(1, 1, 1, 0.25)
                                visible: panDragArea.dragging
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width; height: 1
                                color: Qt.rgba(1, 1, 1, 0.25)
                                visible: panDragArea.dragging
                            }
                        }

                        RowLayout {
                            Layout.preferredWidth: panCard.previewTargetWidth
                            Layout.maximumWidth: panCard.previewTargetWidth
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 8

                            StyledText {
                                text: panCard._screen
                                    ? (panCard._screen.width + "×" + panCard._screen.height)
                                    : "16:9"
                                font.family: Appearance.font.family.numbers
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colSubtext
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                horizontalAlignment: Text.AlignRight
                                elide: Text.ElideRight
                                text: panCard.isFillMode
                                    ? Translation.tr("Drag to pan · Scroll to zoom")
                                    : Translation.tr("Pan available in Fill mode")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }

                    // Right column: scope switcher, position header, zoom presets, scale mode, flip & quick actions
                    ColumnLayout {
                        id: panControlsColumn
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 10

                        // Global | This wallpaper edit scope selector
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6

                            ConfigSelectionArray {
                                id: studioScopeSelector
                                objectName: "wallpaperEditScopeSelector"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                fillWidthSegments: true
                                currentValue: root.editingThisWallpaper ? "wallpaper" : "global"
                                onSelected: newValue => {
                                    if (newValue === "wallpaper" && root.studioWallpaperPath.length === 0)
                                        return
                                    if (newValue === "wallpaper" && !WallpaperOverrides.enabled)
                                        Config.setNestedValue("background.perWallpaperOverrides.enable", true)
                                    root._editScopeUserPinned = true
                                    root.editScope = newValue
                                }
                                options: [
                                    { displayName: Translation.tr("Global"), icon: "public", value: "global" },
                                    { displayName: Translation.tr("This wallpaper"), icon: "image", value: "wallpaper" }
                                ]
                            }

                            RippleButton {
                                objectName: "wallpaperClearOverrideButton"
                                visible: root.studioHasOverride
                                implicitWidth: 32
                                implicitHeight: 32
                                buttonRadius: Appearance.rounding.small
                                colBackground: Appearance.colors.colLayer2
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                onClicked: {
                                    Wallpapers.clearRandomizedMoodLabel()
                                    WallpaperOverrides.clearOverride(root.studioWallpaperPath)
                                }
                                contentItem: MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "restart_alt"
                                    iconSize: 16
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledToolTip { text: Translation.tr("Clear saved edits for this wallpaper") }
                            }
                        }

                        RowLayout {
                            id: panHeaderRow
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6

                            MaterialSymbol {
                                text: "open_with"
                                iconSize: 16
                                color: Appearance.colors.colPrimary
                            }

                            StyledText {
                                Layout.minimumWidth: 0
                                text: Translation.tr("Wallpaper position")
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnLayer1
                            }

                            MaterialSymbol {
                                text: "info"
                                iconSize: Appearance.font.pixelSize.large
                                color: Appearance.colors.colSubtext
                                MouseArea {
                                    id: panInfoMouseArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.WhatsThisCursor
                                    StyledToolTip {
                                        extraVisibleCondition: false
                                        alternativeVisibleCondition: panInfoMouseArea.containsMouse
                                        text: Translation.tr("Drag to reposition, scroll to zoom.\nWhen repositioned or zoomed, the shell renders the wallpaper internally.")
                                    }
                                }
                            }

                            Item { Layout.fillWidth: true }

                            StyledText {
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: {
                                    if (!panCard.hasPan) return Translation.tr("Centered, no zoom")
                                    const parts = []
                                    const x = Math.round(panCard.currentPanX * 100)
                                    const y = Math.round(panCard.currentPanY * 100)
                                    if (panCard.currentPanX !== 0.0 || panCard.currentPanY !== 0.0)
                                        parts.push(Translation.tr("%1%, %2%").arg(x).arg(y))
                                    if (panCard.currentPanZoom !== 1.0)
                                        parts.push(panCard.currentPanZoom.toFixed(1) + "×")
                                    return parts.join(" · ")
                                }
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }

                            RippleButton {
                                visible: panCard.hasPan
                                implicitWidth: 24
                                implicitHeight: 24
                                buttonRadius: Appearance.rounding.full
                                colBackground: "transparent"
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                onClicked: root.resetStudioPan()
                                contentItem: MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "restart_alt"
                                    iconSize: 14
                                    color: Appearance.colors.colSubtext
                                }
                                StyledToolTip { text: Translation.tr("Reset position and zoom") }
                            }
                        }

                        SettingsPresetRow {
                            id: panZoomSlider
                            Layout.fillWidth: true
                            enabled: panCard.isFillMode
                            icon: "zoom_in"
                            text: Translation.tr("Zoom")
                            from: 1.0
                            to: 3.0
                            stepSize: 0.1
                            matchTolerance: 0.04
                            value: panCard.currentPanZoom
                            displayValue: Number(liveValue).toFixed(1) + "×"
                            enableSettingsSearch: false
                            presets: [
                                { label: "1.0×", value: 1.0 },
                                { label: "1.2×", value: 1.2 },
                                { label: "1.5×", value: 1.5 },
                                { label: "2.0×", value: 2.0 },
                                { label: "3.0×", value: 3.0 }
                            ]
                            onMoved: nextVal => root.setStudioField("background.pan.zoom", "pan.zoom", Math.round(nextVal * 10) / 10)
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 8

                                StyledText {
                                    text: Translation.tr("Scale mode")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnLayer1
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    horizontalAlignment: Text.AlignRight
                                    text: Translation.tr("Fill crops, Fit shows bars")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }
                            }

                            ConfigSelectionArray {
                                objectName: "wallpaperScaleModeSelector"
                                Layout.fillWidth: true
                                fillWidthSegments: true
                                currentValue: panCard.currentFillMode
                                onSelected: newValue => root.setStudioField("background.fillMode", "fillMode", newValue)
                                options: [
                                    { displayName: Translation.tr("Fill"), icon: "crop", value: "fill" },
                                    { displayName: Translation.tr("Fit"), icon: "fit_screen", value: "fit" },
                                    { displayName: Translation.tr("Center"), icon: "center_focus_strong", value: "center" },
                                    { displayName: Translation.tr("Tile"), icon: "grid_view", value: "tile" }
                                ]
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 8

                            RippleButtonWithIcon {
                                objectName: "wallpaperFlipHButton"
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "flip"
                                mainText: Translation.tr("Flip H")
                                toggled: root.studioFlipH
                                onClicked: root.setStudioField("background.transform.flipH", "flipH", !root.studioFlipH)
                                StyledToolTip { text: Translation.tr("Flip wallpaper horizontally") }
                            }

                            RippleButtonWithIcon {
                                objectName: "wallpaperFlipVButton"
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "swap_vert"
                                mainText: Translation.tr("Flip V")
                                toggled: root.studioFlipV
                                onClicked: root.setStudioField("background.transform.flipV", "flipV", !root.studioFlipV)
                                StyledToolTip { text: Translation.tr("Flip wallpaper vertically") }
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8

                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 3
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "wallpaper"
                                mainText: Translation.tr("Change wallpaper")
                                colBackground: Appearance.colors.colPrimaryContainer
                                colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                                colRipple: Appearance.colors.colPrimaryContainerActive
                                contentColor: Appearance.colors.colOnPrimaryContainer
                                onClicked: {
                                    Config.setNestedValue("wallpaperSelector.selectionTarget", "main")
                                    Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "wallpaperSelector", "toggle"])
                                }
                            }

                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 2
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "shuffle"
                                mainText: Translation.tr("Random")
                                onClicked: Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, "", "main")
                            }
                        }
                    }
                }
            }

            SettingsDivider {}

            GridLayout {
                id: motionSwitchGrid
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                readonly property bool _animEnabled: Config.options?.background?.enableAnimation ?? true
                columns: _animEnabled ? (width >= 720 ? 3 : 1) : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: Appearance.sizes.spacingSmall

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "play_circle"
                    text: Translation.tr("Animated wallpapers")
                    // contract: Translation.tr("Enable animated wallpapers (videos/GIFs)")
                    checked: Config.options?.background?.enableAnimation ?? true
                    onCheckedChanged: Config.setNestedValue("background.enableAnimation", checked)
                    StyledToolTip {
                        text: Translation.tr("Play videos and GIFs as wallpaper. When disabled, shows a frozen frame (better performance)")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    visible: motionSwitchGrid._animEnabled
                    buttonIcon: "battery_saver"
                    text: Translation.tr("Pause on battery")
                    // contract: Translation.tr("Pause animated wallpapers on battery")
                    checked: Config.options?.background?.pauseAnimationOnBattery ?? true
                    onCheckedChanged: Config.setNestedValue("background.pauseAnimationOnBattery", checked)
                    StyledToolTip {
                        text: Translation.tr("Freeze videos and GIFs while on battery power to save energy")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    visible: motionSwitchGrid._animEnabled
                    buttonIcon: "blur_on"
                    text: Translation.tr("Blur animated")
                    checked: Config.options?.background?.effects?.enableAnimatedBlur ?? false
                    onCheckedChanged: Config.setNestedValue("background.effects.enableAnimatedBlur", checked)
                    StyledToolTip {
                        text: Translation.tr("Blur video/GIF wallpapers; may increase GPU load.")
                    }
                }
            }
        }
    }

    // 01b: Live Color Grading & Effects
    SettingsCardSection {
        id: effectsDepthCard
        objectName: "wallpaperEffectsDepthCard"
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "auto_awesome"
        title: Translation.tr("Color & Effects")

        SettingsGroup {
            id: gradingGroup

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 8

                StyledText {
                    text: Translation.tr("Live color grading")
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.Medium
                    color: Appearance.colors.colOnLayer1
                }

                Rectangle {
                    visible: root.editingThisWallpaper
                    implicitHeight: scopeBadgeText.implicitHeight + 6
                    implicitWidth: scopeBadgeText.implicitWidth + 12
                    radius: height / 2
                    color: Appearance.colors.colSecondaryContainer
                    StyledText {
                        id: scopeBadgeText
                        anchors.centerIn: parent
                        text: Translation.tr("This wallpaper")
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnSecondaryContainer
                    }
                }

                Rectangle {
                    id: moodBadge
                    objectName: "wallpaperRandomizedMoodBadge"
                    readonly property string activeMoodLabel: Wallpapers.randomizedMoodLabelFor(
                        root.editingThisWallpaper ? "wallpaper" : "global",
                        root.studioWallpaperPath
                    )
                    visible: root.studioHasActiveGrading && activeMoodLabel.length > 0
                    implicitHeight: moodBadgeText.implicitHeight + 6
                    implicitWidth: moodBadgeText.implicitWidth + 12
                    radius: height / 2
                    color: Appearance.colors.colPrimaryContainer
                    StyledText {
                        id: moodBadgeText
                        anchors.centerIn: parent
                        text: moodBadge.activeMoodLabel
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnPrimaryContainer
                    }
                }

                Item { Layout.fillWidth: true }

                RippleButton {
                    objectName: "wallpaperRandomizeGradingButton"
                    implicitWidth: 26
                    implicitHeight: 26
                    buttonRadius: Appearance.rounding.full
                    colBackground: "transparent"
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    onClicked: root.randomizeStudioGrading()
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "casino"
                        iconSize: 15
                        color: Appearance.colors.colPrimary
                    }
                    StyledToolTip { text: Translation.tr("Randomize harmonious look and Flip H") }
                }

                RippleButton {
                    objectName: "wallpaperResetGradingButton"
                    visible: root.studioHasActiveGrading
                    implicitWidth: 26
                    implicitHeight: 26
                    buttonRadius: Appearance.rounding.full
                    colBackground: "transparent"
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    onClicked: root.resetStudioGrading()
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "restart_alt"
                        iconSize: 15
                        color: Appearance.colors.colSubtext
                    }
                    StyledToolTip { text: Translation.tr("Reset color grading") }
                }
            }

            GridLayout {
                id: gradingSliderGrid
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 540 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 16
                rowSpacing: 4

                SettingsSliderRow {
                    objectName: "wallpaperGradeBrightnessSlider"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    compactStacked: gradingSliderGrid.columns === 2
                    icon: "brightness_6"
                    text: Translation.tr("Brightness")
                    from: -0.5
                    to: 0.5
                    stepSize: 0.02
                    value: root.studioBrightness
                    displayValue: (Math.round(value * 100) >= 0 ? "+" : "") + Math.round(value * 100) + "%"
                    onMoved: nextVal => root.setStudioField("background.grading.brightness", "grading.brightness", Math.round(nextVal * 100) / 100)
                }

                SettingsSliderRow {
                    objectName: "wallpaperGradeContrastSlider"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    compactStacked: gradingSliderGrid.columns === 2
                    icon: "contrast"
                    text: Translation.tr("Contrast")
                    from: 0.5
                    to: 1.8
                    stepSize: 0.02
                    value: root.studioContrast
                    displayValue: Math.round(value * 100) + "%"
                    onMoved: nextVal => root.setStudioField("background.grading.contrast", "grading.contrast", Math.round(nextVal * 100) / 100)
                }

                SettingsSliderRow {
                    objectName: "wallpaperGradeSaturationSlider"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    compactStacked: gradingSliderGrid.columns === 2
                    icon: "palette"
                    text: Translation.tr("Saturation")
                    from: 0.0
                    to: 2.0
                    stepSize: 0.02
                    value: root.studioSaturation
                    displayValue: Math.round(value * 100) + "%"
                    onMoved: nextVal => root.setStudioField("background.grading.saturation", "grading.saturation", Math.round(nextVal * 100) / 100)
                }

                SettingsSliderRow {
                    objectName: "wallpaperGradeHueSlider"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    compactStacked: gradingSliderGrid.columns === 2
                    icon: "gradient"
                    text: Translation.tr("Hue")
                    from: -180
                    to: 180
                    stepSize: 5
                    value: root.studioHue
                    displayValue: Math.round(value) + "°"
                    onMoved: nextVal => root.setStudioField("background.grading.hue", "grading.hue", Math.round(nextVal))
                }

                SettingsSliderRow {
                    objectName: "wallpaperGradeTintSlider"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    compactStacked: gradingSliderGrid.columns === 2
                    icon: "format_color_fill"
                    text: Translation.tr("Theme tint")
                    from: 0.0
                    to: 1.0
                    stepSize: 0.02
                    value: root.studioTintStrength
                    displayValue: Math.round(value * 100) + "%"
                    onMoved: nextVal => root.setStudioField("background.grading.tintStrength", "grading.tintStrength", Math.round(nextVal * 100) / 100)
                }

                SettingsSliderRow {
                    objectName: "wallpaperGradeVignetteSlider"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    compactStacked: gradingSliderGrid.columns === 2
                    icon: "vignette"
                    text: Translation.tr("Vignette")
                    from: 0.0
                    to: 1.0
                    stepSize: 0.02
                    value: root.studioVignette
                    displayValue: Math.round(value * 100) + "%"
                    onMoved: nextVal => root.setStudioField("background.grading.vignette", "grading.vignette", Math.round(nextVal * 100) / 100)
                }
            }
        }
    }

    // 02: Wallpaper Source & Shuffle
    SettingsCardSection {
        id: sourceShuffleCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "folder"
        title: Translation.tr("Wallpaper Source & Shuffle")

        SettingsGroup {
            ContentSubsection {
                Layout.topMargin: 0
                title: Translation.tr("Custom wallpapers directory")
                tooltip: Translation.tr("Leave empty for default ~/Pictures/Wallpapers")

                MaterialTextField {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumHeight: 44
                    wrapMode: TextEdit.NoWrap
                    placeholderText: "~/Pictures/Wallpapers"
                    text: {
                        void Config.revision
                        return Config.options?.wallpapers?.directory ?? ""
                    }
                    onEditingFinished: {
                        Config.setNestedValue("wallpapers.directory", root.normalizeFolderPath(text))
                        text = Qt.binding(() => {
                            void Config.revision
                            return Config.options?.wallpapers?.directory ?? ""
                        })
                    }
                }
            }

            SettingsDivider {}

            GridLayout {
                id: shuffleGrid
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 620 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 20
                rowSpacing: Appearance.sizes.spacingSmall

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "autorenew"
                    text: Translation.tr("Auto-shuffle")
                    // contract: Translation.tr("Shuffle wallpapers automatically")
                    checked: Config.options?.background?.autoWallpaper?.enable ?? false
                    onCheckedChanged: Config.setNestedValue("background.autoWallpaper.enable", checked)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    enabled: Config.options?.background?.autoWallpaper?.enable ?? false
                    icon: "timer"
                    text: Translation.tr("Interval (min)")
                    // contract: Translation.tr("Change every (min)")
                    value: Config.options?.background?.autoWallpaper?.intervalMinutes ?? 30
                    from: 1
                    to: 1440
                    stepSize: 1
                    onValueChanged: Config.setNestedValue("background.autoWallpaper.intervalMinutes", value)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    enabled: Config.options?.background?.autoWallpaper?.enable ?? false
                    buttonIcon: "palette"
                    text: Translation.tr("Regenerate theme colors on shuffle")
                    checked: Config.options?.background?.autoWallpaper?.generateColors ?? true
                    onCheckedChanged: Config.setNestedValue("background.autoWallpaper.generateColors", checked)
                }

                SettingsSwitch {
                    objectName: "autoWallpaperRandomizeEffectsSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    enabled: Config.options?.background?.autoWallpaper?.enable ?? false
                    buttonIcon: "auto_awesome"
                    text: Translation.tr("Randomize color & effects")
                    checked: Config.options?.background?.autoWallpaper?.randomizeEffects ?? false
                    onCheckedChanged: Config.setNestedValue("background.autoWallpaper.randomizeEffects", checked)
                    StyledToolTip {
                        text: Translation.tr("Apply balanced, harmonious color, vignette, and horizontal flip variations on each auto-shuffle (works even with a single wallpaper)")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "folder_open"
                    text: Translation.tr("System file dialog")
                    // contract: Translation.tr("Use system file dialog")
                    checked: Config.options?.wallpaperSelector?.useSystemFileDialog ?? false
                    onCheckedChanged: Config.setNestedValue("wallpaperSelector.useSystemFileDialog", checked)
                    StyledToolTip {
                        text: Translation.tr("Open the desktop file chooser instead of the built-in gallery")
                    }
                }
            }

            ContentSubsection {
                Layout.topMargin: 0
                title: Translation.tr("Shuffle & random source")
                tooltip: Translation.tr("Applies to both Auto-shuffle and Random wallpaper")

                ConfigSelectionArray {
                    objectName: "randomWallpaperSourceSelector"
                    fillWidthSegments: true
                    currentValue: Wallpapers.randomWallpaperSource
                    onSelected: newValue => Wallpapers.setRandomWallpaperSource(newValue)
                    options: [
                        { displayName: Translation.tr("Favourites"), icon: "favorite", value: "favourites" },
                        { displayName: Translation.tr("Current folder"), icon: "folder", value: "current" },
                        { displayName: Translation.tr("Custom folder"), icon: "create_new_folder", value: "custom" }
                    ]
                }
            }

            ContentSubsection {
                Layout.topMargin: 0
                visible: Wallpapers.randomWallpaperSource === "custom"
                title: Translation.tr("Custom folder")
                tooltip: Translation.tr("Shared directory for Auto-shuffle and Random wallpaper")

                MaterialTextField {
                    objectName: "randomWallpaperCustomFolderField"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumHeight: 44
                    wrapMode: TextEdit.NoWrap
                    placeholderText: Translation.tr("Use current wallpapers folder")
                    text: {
                        void Config.revision
                        return Config.options?.background?.autoWallpaper?.folder ?? ""
                    }
                    onEditingFinished: {
                        Config.setNestedValue("background.autoWallpaper.folder", root.normalizeFolderPath(text))
                        text = Qt.binding(() => {
                            void Config.revision
                            return Config.options?.background?.autoWallpaper?.folder ?? ""
                        })
                    }
                }
            }

            RippleButtonWithIcon {
                Layout.fillWidth: true
                buttonRadius: Appearance.rounding.small
                materialIcon: "wallpaper"
                mainText: Translation.tr("Browse wallpapers")
                onClicked: {
                    Config.setNestedValue("wallpaperSelector.selectionTarget", "main")
                    Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "wallpaperSelector", "toggle"])
                }
            }
        }
    }

    // 03: Wallpaper Transitions
    SettingsCardSection {
        id: transitionsCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "transition_fade"
        title: Translation.tr("Wallpaper Transitions")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 440 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 20
                rowSpacing: Appearance.sizes.spacingSmall

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    buttonIcon: "animation"
                    text: Translation.tr("Enable transitions")
                    // contract: Translation.tr("Enable wallpaper transitions")
                    checked: Config.options?.background?.transition?.enable ?? true
                    onCheckedChanged: Config.setNestedValue("background.transition.enable", checked)
                    StyledToolTip {
                        text: Translation.tr("Smoothly transition between wallpapers when changing them")
                    }
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    enabled: {
                        if (!(Config.options?.background?.transition?.enable ?? true))
                            return false
                        const t = AwwwBackend.normalizedAwwwTransitionType(
                            Config.options?.background?.transition?.type ?? "alisMelt",
                            Config.options?.background?.transition?.direction ?? "right"
                        )
                        return t !== "simple" && t !== "none"
                    }
                    icon: "timer"
                    text: Translation.tr("Duration (ms)")
                    // contract: Translation.tr("Transition duration (ms)")
                    value: Config.options?.background?.transition?.duration ?? 800
                    from: 200
                    to: 3000
                    stepSize: 100
                    onValueChanged: Config.setNestedValue("background.transition.duration", value)
                    StyledToolTip {
                        text: Translation.tr("How long the transition takes in milliseconds. Ignored for 'Simple' and 'None' modes.")
                    }
                }
            }

            SettingsDivider {
                visible: Config.options?.background?.transition?.enable ?? true
            }

            ContentSubsection {
                visible: Config.options?.background?.transition?.enable ?? true
                title: Translation.tr("Transition style")

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: ["alisMelt"].includes(Config.options?.background?.transition?.type) ? "alisMelt"
                        : Config.options?.background?.transition?.type === "wallfx" ? "wallfx"
                        : AwwwBackend.normalizedAwwwTransitionType(Config.options?.background?.transition?.type ?? "alisMelt", Config.options?.background?.transition?.direction ?? "right")
                    onSelected: newValue => {
                        Config.setNestedValue("background.transition.type", newValue)
                        if (newValue === "wallfx")
                            Wallpapers.refreshWallfxStatus()
                    }
                    options: [
                        { displayName: Translation.tr("Liquid"), icon: "water", value: "alisMelt" },
                        { displayName: Translation.tr("Outline (Favourites)"), icon: "draw", value: "wallfx" },
                        { displayName: Translation.tr("Fade"), icon: "motion_photos_on", value: "fade" },
                        { displayName: Translation.tr("From left"), icon: "west", value: "left" },
                        { displayName: Translation.tr("From right"), icon: "east", value: "right" },
                        { displayName: Translation.tr("From top"), icon: "north", value: "top" },
                        { displayName: Translation.tr("From bottom"), icon: "south", value: "bottom" },
                        { displayName: Translation.tr("Wipe"), icon: "left_panel_open", value: "wipe" },
                        { displayName: Translation.tr("Grow"), icon: "filter_center_focus", value: "grow" },
                        { displayName: Translation.tr("Center"), icon: "center_focus_strong", value: "center" },
                        { displayName: Translation.tr("Any"), icon: "shuffle", value: "any" },
                        { displayName: Translation.tr("Outer"), icon: "blur_circular", value: "outer" },
                        { displayName: Translation.tr("Random"), icon: "casino", value: "random" }
                    ]
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    spacing: 6
                    visible: Config.options?.background?.transition?.type === "wallfx"

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        StyledText {
                            Layout.fillWidth: true
                            text: Wallpapers.wallfxAiInstalling
                                ? Translation.tr("Installing AI cutout…")
                                : Wallpapers.wallfxBakingFavourites
                                    ? Translation.tr("Syncing favourite outlines…")
                                    : Wallpapers.wallfxStatusMessage.length > 0
                                        ? Wallpapers.wallfxStatusMessage
                                        : Wallpapers.wallfxAiAvailable
                                            ? Translation.tr("%1 ♥ · %2 outlines ready · Auto-sync").arg(Wallpapers.favouriteCount).arg(Wallpapers.wallfxPerfilCached)
                                            : Translation.tr("%1 ♥ · Spread mode · AI outline optional").arg(Wallpapers.favouriteCount)
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colOnLayer1
                            wrapMode: Text.WordWrap
                        }

                        RippleButtonWithIcon {
                            visible: !Wallpapers.wallfxAiAvailable
                            enabled: !Wallpapers.wallfxAiInstalling
                            materialIcon: "downloading"
                            mainText: Wallpapers.wallfxAiInstalling
                                ? Translation.tr("Installing...")
                                : Translation.tr("Install AI Cutout")
                            onClicked: Wallpapers.installWallfxAi()
                        }
                    }
                }
            }

            ContentSubsection {
                visible: {
                    if (!(Config.options?.background?.transition?.enable ?? true))
                        return false
                    const t = AwwwBackend.normalizedAwwwTransitionType(
                        Config.options?.background?.transition?.type ?? "alisMelt",
                        Config.options?.background?.transition?.direction ?? "right"
                    )
                    return ["wipe", "wave"].indexOf(t) >= 0
                }
                title: Translation.tr("Transition direction")

                StyledText {
                    Layout.fillWidth: true
                    Layout.bottomMargin: 2
                    text: Translation.tr("Choose wallpaper reveal direction.")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    opacity: 0.8
                    wrapMode: Text.WordWrap
                }

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: Config.options?.background?.transition?.direction ?? "right"
                    onSelected: newValue => Config.setNestedValue("background.transition.direction", newValue)
                    options: [
                        { displayName: Translation.tr("From left"), icon: "west", value: "left" },
                        { displayName: Translation.tr("From right"), icon: "east", value: "right" },
                        { displayName: Translation.tr("From top"), icon: "north", value: "top" },
                        { displayName: Translation.tr("From bottom"), icon: "south", value: "bottom" }
                    ]
                }
            }

            ConfigSpinBox {
                visible: (Config.options?.background?.transition?.enable ?? true)
                    && ((Config.options?.background?.backend?.provider ?? "internal") === "awww")
                    && AwwwBackend.enabled
                icon: "speed"
                text: Translation.tr("Transition frame rate (FPS)")
                value: Config.options?.background?.backend?.awww?.transitionFps ?? 60
                from: 30
                to: 240
                stepSize: 15
                onValueModified: value => Config.setNestedValue("background.backend.awww.transitionFps", value)
            }
        }
    }

    // 04: Multi-Monitor & Fullscreen
    SettingsCardSection {
        id: multiMonCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "devices"
        title: Translation.tr("Multi-Monitor & Fullscreen")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 440 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 20
                rowSpacing: Appearance.sizes.spacingSmall

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    buttonIcon: "visibility_off"
                    text: Translation.tr("Hide in fullscreen")
                    // contract: Translation.tr("Hide main wallpaper in fullscreen")
                    checked: Config.options?.background?.hideWhenFullscreen ?? true
                    onCheckedChanged: Config.setNestedValue("background.hideWhenFullscreen", checked)
                    StyledToolTip {
                        text: Translation.tr("Hide the main wallpaper on monitors covered by a fullscreen window. The overview backdrop stays available.")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    buttonIcon: "monitor"
                    text: Translation.tr("Per-monitor wallpapers")
                    checked: Config.options?.background?.multiMonitor?.enable ?? false
                    onCheckedChanged: {
                        Config.setNestedValue("background.multiMonitor.enable", checked)
                        if (!checked) {
                            const globalPath = Config.options?.background?.wallpaperPath ?? ""
                            if (globalPath) {
                                Wallpapers.apply(globalPath, Appearance.m3colors.darkmode)
                            }
                        }
                    }
                    StyledToolTip {
                        text: Translation.tr("Set a different wallpaper for each connected monitor")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    buttonIcon: "notifications_off"
                    text: Translation.tr("Hide upscale notice")
                    checked: Config.options?.background?.hideUpscaleNotification ?? false
                    onCheckedChanged: Config.setNestedValue("background.hideUpscaleNotification", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 1
                    buttonIcon: "hide_image"
                    text: Translation.tr("Solid overview backdrop")
                    checked: Config.options?.background?.backdrop?.hideWallpaper ?? false
                    onCheckedChanged: Config.setNestedValue("background.backdrop.hideWallpaper", checked)
                }
            }
        }

        SettingsGroup {
            id: bgMultiMonPanel
            visible: Config.options?.background?.multiMonitor?.enable ?? false
            Layout.fillWidth: true

            property string selectedMonitor: {
                const primary = GlobalStates.primaryScreen
                const primaryName = primary ? (WallpaperListener.getMonitorName(primary) ?? "") : ""
                if (primaryName) return primaryName
                const focused = WallpaperListener.getFocusedMonitor()
                if (focused) return focused
                const screens = Quickshell.screens
                if (!screens || screens.length === 0) return ""
                return WallpaperListener.getMonitorName(screens[0]) ?? ""
            }

            readonly property var selMonData: WallpaperListener.effectivePerMonitor[selectedMonitor] ?? { path: "", isVideo: false, isGif: false, isAnimated: false, hasCustomWallpaper: false }
            readonly property string selMonPath: selMonData.path || (Config.options?.background?.wallpaperPath ?? "")
            property bool showBackdropView: false

            readonly property string backdropPath: {
                const bd = Config.options?.background?.backdrop ?? {}
                if (!(bd.useMainWallpaper ?? true) && bd.wallpaperPath) return bd.wallpaperPath
                return selMonPath
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 180
                radius: SettingsMaterialPreset.groupRadius
                color: Appearance.colors.colLayer0
                border.width: 0

                RowLayout {
                    anchors.centerIn: parent
                    anchors.margins: Appearance.sizes.spacingSmall
                    spacing: Appearance.sizes.spacingSmall
                    height: parent.height - 28

                    Repeater {
                        model: root.screensTaskActive ? Quickshell.screens : []

                        Item {
                            id: bgMonDelegate
                            required property var modelData
                            required property int index

                            readonly property string monName: WallpaperListener.getMonitorName(modelData) ?? ""
                            readonly property var wpData: WallpaperListener.effectivePerMonitor[monName] ?? { path: "" }
                            readonly property string wpPath: wpData.path || (Config.options?.background?.wallpaperPath ?? "")
                            readonly property bool isSelected: monName === bgMultiMonPanel.selectedMonitor
                            readonly property real aspectRatio: modelData.width / Math.max(1, modelData.height)
                            readonly property real cardHeight: parent.height - 16
                            readonly property real cardWidth: cardHeight * aspectRatio
                            readonly property real backdropOffset: 14

                            readonly property string backdropWpPath: {
                                const bd = Config.options?.background?.backdrop ?? {}
                                if (!(bd.useMainWallpaper ?? true) && bd.wallpaperPath) return bd.wallpaperPath
                                return wpPath
                            }

                            onWpPathChanged: if (root.screensTaskActive && WallpaperListener.isVideoPath(wpPath)) Wallpapers.ensureVideoFirstFrame(wpPath)
                            onBackdropWpPathChanged: if (root.screensTaskActive && WallpaperListener.isVideoPath(backdropWpPath)) Wallpapers.ensureVideoFirstFrame(backdropWpPath)

                            Layout.preferredWidth: cardWidth + backdropOffset + 4
                            Layout.preferredHeight: parent.height - 8
                            Layout.alignment: Qt.AlignVCenter

                            Rectangle {
                                id: bgBackdropCard
                                x: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    ? 0 : bgMonDelegate.backdropOffset
                                y: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    ? 0 : 4
                                z: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected ? 2 : 0
                                width: bgMonDelegate.cardWidth
                                height: bgMonDelegate.cardHeight
                                radius: Appearance.rounding.small
                                color: Appearance.colors.colLayer1
                                border.width: bgMonDelegate.isSelected && bgMultiMonPanel.showBackdropView ? 2 : 0
                                border.color: bgMonDelegate.isSelected && bgMultiMonPanel.showBackdropView
                                    ? Appearance.colors.colPrimary : "transparent"
                                clip: true

                                layer.enabled: bgBackdropCard.visible && bgBackdropCard.width > 0 && bgBackdropCard.height > 0
                                layer.smooth: true
                                layer.effect: OpacityMask {
                                    maskSource: Rectangle {
                                        width: bgBackdropCard.width
                                        height: bgBackdropCard.height
                                        radius: bgBackdropCard.radius
                                    }
                                }

                                opacity: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    ? 1.0
                                    : (bgBackdropMa.containsMouse ? 0.7 : 0.5)

                                StyledImage {
                                    visible: !WallpaperListener.isVideoPath(bgMonDelegate.backdropWpPath) && !WallpaperListener.isGifPath(bgMonDelegate.backdropWpPath)
                                    anchors.fill: parent
                                    anchors.margins: parent.border.width
                                    fillMode: Image.PreserveAspectCrop
                                    source: visible && root.screensTaskActive ? (bgMonDelegate.backdropWpPath || "") : ""
                                    sourceSize.width: 200
                                    sourceSize.height: 200
                                    cache: false
                                }
                                AnimatedImage {
                                    visible: WallpaperListener.isGifPath(bgMonDelegate.backdropWpPath)
                                    anchors.fill: parent
                                    anchors.margins: parent.border.width
                                    fillMode: Image.PreserveAspectCrop
                                    source: {
                                        if (!visible || !root.screensTaskActive) return ""
                                        const p = bgMonDelegate.backdropWpPath
                                        return p.startsWith("file://") ? p : "file://" + p
                                    }
                                    asynchronous: true
                                    cache: false
                                    playing: false
                                }
                                StyledImage {
                                    visible: WallpaperListener.isVideoPath(bgMonDelegate.backdropWpPath)
                                    anchors.fill: parent
                                    anchors.margins: parent.border.width
                                    fillMode: Image.PreserveAspectCrop
                                    source: {
                                        if (!visible || !root.screensTaskActive) return ""
                                        const ff = Wallpapers.videoFirstFrames[bgMonDelegate.backdropWpPath]
                                        return ff ? (ff.startsWith("file://") ? ff : "file://" + ff) : ""
                                    }
                                    cache: false
                                    Component.onCompleted: {
                                        if (visible && root.screensTaskActive)
                                            Wallpapers.ensureVideoFirstFrame(bgMonDelegate.backdropWpPath)
                                    }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    radius: parent.radius
                                    color: Qt.rgba(0, 0, 0, bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected ? 0 : 0.45)
                                }

                                Rectangle {
                                    visible: !(bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected)
                                    anchors.bottom: parent.bottom
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    anchors.bottomMargin: 3
                                    width: bgBackdropLabel.implicitWidth + 8
                                    height: 16
                                    radius: 8
                                    color: Qt.rgba(0, 0, 0, 0.7)
                                    StyledText {
                                        id: bgBackdropLabel
                                        anchors.centerIn: parent
                                        text: Translation.tr("Backdrop")
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: "white"
                                    }
                                }

                                MouseArea {
                                    id: bgBackdropMa
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: {
                                        bgMultiMonPanel.selectedMonitor = bgMonDelegate.monName
                                        bgMultiMonPanel.showBackdropView = !bgMultiMonPanel.showBackdropView
                                    }
                                }
                            }

                            Rectangle {
                                id: bgMonCard
                                x: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    ? bgMonDelegate.backdropOffset : 0
                                y: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    ? 4 : 0
                                z: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected ? 0 : 2
                                width: bgMonDelegate.cardWidth
                                height: bgMonDelegate.cardHeight
                                radius: Appearance.rounding.small
                                color: Appearance.colors.colLayer1
                                border.width: bgMonDelegate.isSelected && !bgMultiMonPanel.showBackdropView ? 2 : 0
                                border.color: bgMonDelegate.isSelected && !bgMultiMonPanel.showBackdropView
                                    ? Appearance.colors.colPrimary : "transparent"
                                clip: true

                                layer.enabled: bgMonCard.visible && bgMonCard.width > 0 && bgMonCard.height > 0
                                layer.smooth: true
                                layer.effect: OpacityMask {
                                    maskSource: Rectangle {
                                        width: bgMonCard.width
                                        height: bgMonCard.height
                                        radius: bgMonCard.radius
                                    }
                                }

                                opacity: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    ? (bgMonCardMa.containsMouse ? 0.7 : 0.5)
                                    : (bgMonDelegate.isSelected ? 1.0 : (bgMonCardMa.containsMouse ? 0.95 : 0.8))
                                scale: bgMonDelegate.isSelected && !bgMultiMonPanel.showBackdropView
                                    ? 1.0 : (bgMonCardMa.containsMouse ? 0.97 : 0.93)

                                MouseArea {
                                    id: bgMonCardMa
                                    anchors.fill: parent
                                    cursorShape: Qt.PointingHandCursor
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                                    onClicked: mouse => {
                                        bgMultiMonPanel.selectedMonitor = bgMonDelegate.monName
                                        if (mouse.button === Qt.RightButton)
                                            bgMultiMonPanel.showBackdropView = !bgMultiMonPanel.showBackdropView
                                        else
                                            bgMultiMonPanel.showBackdropView = false
                                    }
                                }

                                StyledImage {
                                    visible: !WallpaperListener.isVideoPath(bgMonDelegate.wpPath) && !WallpaperListener.isGifPath(bgMonDelegate.wpPath)
                                    anchors.fill: parent
                                    anchors.margins: bgMonCard.border.width
                                    fillMode: Image.PreserveAspectCrop
                                    source: visible && root.screensTaskActive ? (bgMonDelegate.wpPath || "") : ""
                                    sourceSize.width: 240
                                    sourceSize.height: 240
                                    cache: false
                                }
                                AnimatedImage {
                                    visible: WallpaperListener.isGifPath(bgMonDelegate.wpPath)
                                    anchors.fill: parent
                                    anchors.margins: bgMonCard.border.width
                                    fillMode: Image.PreserveAspectCrop
                                    source: {
                                        if (!visible || !root.screensTaskActive) return ""
                                        const p = bgMonDelegate.wpPath
                                        return p.startsWith("file://") ? p : "file://" + p
                                    }
                                    asynchronous: true
                                    cache: false
                                    playing: false
                                }
                                StyledImage {
                                    visible: WallpaperListener.isVideoPath(bgMonDelegate.wpPath)
                                    anchors.fill: parent
                                    anchors.margins: bgMonCard.border.width
                                    fillMode: Image.PreserveAspectCrop
                                    source: {
                                        if (!visible || !root.screensTaskActive) return ""
                                        const ff = Wallpapers.videoFirstFrames[bgMonDelegate.wpPath]
                                        return ff ? (ff.startsWith("file://") ? ff : "file://" + ff) : ""
                                    }
                                    cache: false
                                    Component.onCompleted: {
                                        if (visible && root.screensTaskActive)
                                            Wallpapers.ensureVideoFirstFrame(bgMonDelegate.wpPath)
                                    }
                                }

                                Rectangle {
                                    anchors.fill: parent
                                    radius: parent.radius
                                    visible: bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected
                                    color: Qt.rgba(0, 0, 0, 0.45)
                                }

                                Rectangle {
                                    visible: !(bgMultiMonPanel.showBackdropView && bgMonDelegate.isSelected)
                                    anchors.bottom: parent.bottom
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    height: Math.max(bgMonLabelCol.implicitHeight + 14, parent.height * 0.45)
                                    gradient: Gradient {
                                        GradientStop { position: 0.0; color: "transparent" }
                                        GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.35) }
                                        GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.8) }
                                    }

                                    ColumnLayout {
                                        id: bgMonLabelCol
                                        anchors.bottom: parent.bottom
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.bottomMargin: 5
                                        spacing: 1

                                        StyledText {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: bgMonDelegate.monName || ("Monitor " + (bgMonDelegate.index + 1))
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnLayer0
                                        }
                                        StyledText {
                                            Layout.alignment: Qt.AlignHCenter
                                            text: bgMonDelegate.modelData.width + "×" + bgMonDelegate.modelData.height
                                            font.pixelSize: Appearance.font.pixelSize.smaller - 2
                                            color: Qt.rgba(1, 1, 1, 0.7)
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: bgMonDelegate.isSelected && !bgMultiMonPanel.showBackdropView
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: 5
                                    width: 20; height: 20
                                    radius: 10
                                    color: Appearance.colors.colPrimary
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "check"
                                        font.pixelSize: 13
                                        color: Appearance.colors.colOnPrimary
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Rectangle {
                id: bgMonPreviewCard
                Layout.fillWidth: true
                implicitHeight: bgMonStudioGrid.implicitHeight + 24
                radius: SettingsMaterialPreset.cardRadius
                color: SettingsMaterialPreset.controlSurface
                border.width: 0
                clip: true

                readonly property string _activePath: bgMultiMonPanel.showBackdropView
                    ? bgMultiMonPanel.backdropPath : bgMultiMonPanel.selMonPath
                readonly property string wpUrl: {
                    const path = _activePath
                    if (!path) return ""
                    return path.startsWith("file://") ? path : "file://" + path
                }
                readonly property bool isVideo: WallpaperListener.isVideoPath(_activePath)
                readonly property bool isGif: WallpaperListener.isGifPath(_activePath)
                readonly property var _selScreen: {
                    const screens = Quickshell.screens ?? []
                    for (let i = 0; i < screens.length; ++i) {
                        if ((WallpaperListener.getMonitorName(screens[i]) ?? "") === bgMultiMonPanel.selectedMonitor)
                            return screens[i]
                    }
                    return screens[0] ?? null
                }
                readonly property real screenAspect: _selScreen
                    ? (_selScreen.width / Math.max(1, _selScreen.height)) : (16 / 9)
                readonly property bool twoCol: bgMonPreviewCard.width >= Math.round(660 * Appearance.fontSizeScale)
                readonly property real innerContentW: Math.max(240, bgMonPreviewCard.width - 24)
                readonly property real maxPreviewW: twoCol
                    ? Math.round((innerContentW - 16) * 0.48)
                    : Math.min(innerContentW, Math.round(210 * screenAspect))
                readonly property real previewH: Math.max(140, Math.min(215, Math.round(maxPreviewW / Math.max(1.0, screenAspect))))
                readonly property real previewW: Math.min(maxPreviewW, Math.round(previewH * screenAspect))

                on_ActivePathChanged: if (root.screensTaskActive && isVideo) Wallpapers.ensureVideoFirstFrame(_activePath)

                GridLayout {
                    id: bgMonStudioGrid
                    anchors { left: parent.left; right: parent.right; top: parent.top; margins: 12 }
                    columns: bgMonPreviewCard.twoCol ? 2 : 1
                    columnSpacing: 16
                    rowSpacing: 12

                    // Left: aspect-ratio-locked monitor wallpaper preview (entire wallpaper visible uncropped)
                    Rectangle {
                        Layout.fillWidth: !bgMonPreviewCard.twoCol
                        Layout.preferredWidth: bgMonPreviewCard.previewW
                        Layout.minimumWidth: bgMonPreviewCard.twoCol ? bgMonPreviewCard.previewW : 0
                        Layout.maximumWidth: bgMonPreviewCard.previewW
                        Layout.preferredHeight: bgMonPreviewCard.previewH
                        Layout.alignment: Qt.AlignVCenter | Qt.AlignHCenter
                        radius: SettingsMaterialPreset.groupRadius
                        color: Appearance.colors.colLayer0
                        border.width: 0
                        clip: true

                        StyledImage {
                            visible: !bgMonPreviewCard.isGif && !bgMonPreviewCard.isVideo
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectFit
                            source: root.screensTaskActive && visible ? bgMonPreviewCard.wpUrl : ""
                            sourceSize.width: 960
                            cache: false
                        }

                        AnimatedImage {
                            visible: bgMonPreviewCard.isGif
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectFit
                            source: root.screensTaskActive && visible ? bgMonPreviewCard.wpUrl : ""
                            asynchronous: true
                            cache: false
                            playing: false
                        }

                        StyledImage {
                            visible: bgMonPreviewCard.isVideo
                            anchors.fill: parent
                            fillMode: Image.PreserveAspectFit
                            source: {
                                if (!root.screensTaskActive) return ""
                                const ff = Wallpapers.videoFirstFrames[bgMonPreviewCard._activePath]
                                return ff ? (ff.startsWith("file://") ? ff : "file://" + ff) : ""
                            }
                            cache: false
                            Component.onCompleted: {
                                if (root.screensTaskActive && bgMonPreviewCard.isVideo)
                                    Wallpapers.ensureVideoFirstFrame(bgMonPreviewCard._activePath)
                            }
                        }

                        Rectangle {
                            anchors.bottom: parent.bottom
                            anchors.left: parent.left
                            anchors.right: parent.right
                            height: Math.min(parent.height * 0.42, 54)
                            gradient: Gradient {
                                GradientStop { position: 0.0; color: "transparent" }
                                GradientStop { position: 0.55; color: Qt.rgba(0, 0, 0, 0.45) }
                                GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, 0.82) }
                            }

                            RowLayout {
                                anchors {
                                    bottom: parent.bottom; left: parent.left; right: parent.right
                                    margins: 10; bottomMargin: 7
                                }
                                spacing: 6

                                StyledText {
                                    text: bgMultiMonPanel.selectedMonitor || Translation.tr("No monitor selected")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: "white"
                                }

                                Item { Layout.fillWidth: true }

                                StyledText {
                                    text: {
                                        if (bgMultiMonPanel.showBackdropView) return Translation.tr("Backdrop wallpaper")
                                        const custom = bgMultiMonPanel.selMonData.hasCustomWallpaper ?? false
                                        const animated = bgMultiMonPanel.selMonData.isAnimated ?? false
                                        let label = custom ? Translation.tr("Custom wallpaper") : Translation.tr("Global wallpaper")
                                        if (animated) label += " · " + WallpaperListener.mediaTypeLabel(bgMultiMonPanel.selMonPath)
                                        return label
                                    }
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Qt.rgba(1, 1, 1, 0.82)
                                }
                            }
                        }
                    }

                    // Right: file path, action buttons & backdrop toggle flush right
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        spacing: Appearance.sizes.spacingSmall

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            elide: Text.ElideMiddle
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                            opacity: 0.8
                            text: {
                                const p = bgMultiMonPanel.showBackdropView
                                    ? bgMultiMonPanel.backdropPath : bgMultiMonPanel.selMonPath
                                return p ? FileUtils.trimFileProtocol(p) : Translation.tr("No wallpaper set")
                            }
                        }

                        RowLayout {
                            visible: !bgMultiMonPanel.showBackdropView
                            Layout.fillWidth: true
                            spacing: Appearance.sizes.spacingSmall

                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 3
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "wallpaper"
                                mainText: Translation.tr("Change wallpaper")
                                colBackground: Appearance.colors.colPrimaryContainer
                                colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                                colRipple: Appearance.colors.colPrimaryContainerActive
                                contentColor: Appearance.colors.colOnPrimaryContainer
                                onClicked: {
                                    const mon = bgMultiMonPanel.selectedMonitor
                                    if (mon) {
                                        Config.setNestedValue("wallpaperSelector.selectionTarget", "main")
                                        Config.setNestedValue("wallpaperSelector.targetMonitor", mon)
                                        Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "wallpaperSelector", "toggle"])
                                    }
                                }
                            }
                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 2
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "shuffle"
                                mainText: Translation.tr("Random")
                                onClicked: {
                                    const mon = bgMultiMonPanel.selectedMonitor
                                    if (mon) {
                                        Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode, mon)
                                    }
                                }
                                StyledToolTip {
                                    text: Translation.tr("Set a random wallpaper from the current folder for this monitor")
                                }
                            }
                        }

                        RowLayout {
                            visible: bgMultiMonPanel.showBackdropView
                            Layout.fillWidth: true
                            spacing: Appearance.sizes.spacingSmall

                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "blur_on"
                                mainText: Translation.tr("Change backdrop")
                                colBackground: Appearance.colors.colSecondaryContainer
                                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colSecondaryContainer, 0.15)
                                colRipple: ColorUtils.transparentize(Appearance.colors.colSecondaryContainer, 0.3)
                                contentColor: Appearance.colors.colOnSecondaryContainer
                                onClicked: {
                                    Config.setNestedValue("wallpaperSelector.selectionTarget", "backdrop")
                                    Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "wallpaperSelector", "toggle"])
                                }
                            }
                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "arrow_back"
                                mainText: Translation.tr("Back to wallpaper")
                                onClicked: bgMultiMonPanel.showBackdropView = false
                            }
                        }

                        RowLayout {
                            visible: !bgMultiMonPanel.showBackdropView
                            Layout.fillWidth: true
                            spacing: Appearance.sizes.spacingSmall

                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "restart_alt"
                                mainText: Translation.tr("Reset to global")
                                onClicked: {
                                    const mon = bgMultiMonPanel.selectedMonitor
                                    if (!mon) return
                                    const globalPath = Config.options?.background?.wallpaperPath ?? ""
                                    if (globalPath) {
                                        Wallpapers.select(globalPath, Appearance.m3colors.darkmode, mon)
                                    }
                                }
                                StyledToolTip {
                                    text: Translation.tr("Reset this monitor to use the global wallpaper")
                                }
                            }
                            RippleButtonWithIcon {
                                Layout.fillWidth: true
                                Layout.preferredWidth: 1
                                Layout.minimumWidth: 0
                                buttonRadius: Appearance.rounding.small
                                materialIcon: "select_all"
                                mainText: Translation.tr("Apply to all")
                                onClicked: {
                                    const globalPath = Config.options?.background?.wallpaperPath ?? ""
                                    if (globalPath) {
                                        Wallpapers.apply(globalPath, Appearance.m3colors.darkmode)
                                    }
                                }
                                StyledToolTip {
                                    text: Translation.tr("Apply the global wallpaper to all monitors")
                                }
                            }
                        }

                        RippleButtonWithIcon {
                            Layout.fillWidth: true
                            buttonRadius: Appearance.rounding.small
                            materialIcon: "blur_on"
                            mainText: Translation.tr("View backdrop")
                            visible: !bgMultiMonPanel.showBackdropView && (Config.options?.background?.backdrop?.enable ?? true)
                            onClicked: bgMultiMonPanel.showBackdropView = true
                            StyledToolTip {
                                text: Translation.tr("Change the backdrop wallpaper (used for overview/blur)")
                            }
                        }

                        ConfigSwitch {
                            visible: Config.options?.background?.backdrop?.enable ?? true
                            buttonIcon: "palette"
                            text: Translation.tr("Derive theme colors from backdrop")
                            checked: Config.options?.appearance?.wallpaperTheming?.useBackdropForColors ?? false
                            onCheckedChanged: {
                                Config.setNestedValue("appearance.wallpaperTheming.useBackdropForColors", checked)
                                if (!(Config.options?.background?.backdrop?.useMainWallpaper ?? true)) {
                                    Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--noswitch"])
                                }
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.topMargin: 2
                spacing: 4
                MaterialSymbol {
                    text: "info"
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                    opacity: 0.6
                }
                StyledText {
                    Layout.fillWidth: true
                    font.pixelSize: Appearance.font.pixelSize.smaller - 1
                    color: Appearance.colors.colSubtext
                    opacity: 0.6
                    text: Translation.tr("%1 monitors detected").arg(WallpaperListener.screenCount) + "  ·  " + Translation.tr("Super+Alt+T targets focused output")
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    // 06: Gowall Wallpaper Editor
    SettingsCardSection {
        id: gowallEditorCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "auto_fix"
        title: Translation.tr("Gowall Wallpaper Editor")

        Loader {
            id: gowallEditorLoader
            Layout.fillWidth: true
            asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
            active: root.isIiActive && gowallEditorCard.expanded
            source: "GowallWallpaperEditor.qml"
        }
    }
}
