import qs
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ContentPage {
    id: root
    settingsPageIndex: 3
    settingsPageName: Translation.tr("Background")

    property bool isIiActive: Config.options?.panelFamily !== "waffle"
    property string activeSection: "source"
    readonly property bool screensTaskActive: root.isIiActive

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

    SettingsCardSection {
        visible: !root.isIiActive
        expanded: true
        icon: "info"
        title: Translation.tr("Waffle Mode")

        SettingsGroup {
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Waffle: use Waffle Style for backgrounds. Backdrop applies to both.")
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.small
                wrapMode: Text.WordWrap
            }
        }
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

                readonly property var _screen: GlobalStates.primaryScreen ?? Quickshell.screens[0] ?? null
                readonly property real screenAspect: _screen ? (_screen.width / Math.max(1, _screen.height)) : (16 / 9)
                readonly property string currentFillMode: Config.options?.background?.fillMode ?? "fill"
                readonly property bool isFillMode: currentFillMode === "fill"
                readonly property real currentPanX: Config.options?.background?.pan?.x ?? 0.0
                readonly property real currentPanY: Config.options?.background?.pan?.y ?? 0.0
                readonly property real currentPanZoom: Math.max(1.0, Math.min(3.0, Config.options?.background?.pan?.zoom ?? 1.0))
                readonly property bool hasPan: currentPanX !== 0.0 || currentPanY !== 0.0 || currentPanZoom !== 1.0
                readonly property bool twoCol: panCard.width >= Math.round(680 * Appearance.fontSizeScale)
                readonly property real innerContentWidth: Math.max(240, panCard.width - 24)
                readonly property real maxPreviewWidth: twoCol
                    ? Math.round((innerContentWidth - 16) * 0.49)
                    : Math.min(innerContentWidth, Math.round(215 * screenAspect))
                readonly property real previewTargetHeight: Math.max(
                    148,
                    Math.min(220, Math.round(maxPreviewWidth / Math.max(1.0, screenAspect)))
                )
                readonly property real previewTargetWidth: Math.min(
                    maxPreviewWidth,
                    Math.round(previewTargetHeight * screenAspect)
                )

                implicitHeight: panStudioGrid.implicitHeight + 24
                radius: SettingsMaterialPreset.cardRadius
                color: SettingsMaterialPreset.cardColor
                border.width: 1
                border.color: SettingsMaterialPreset.cardBorderColor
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
                            border.width: panDragArea.drag.active ? 2 : 1
                            border.color: panDragArea.drag.active
                                ? Appearance.colors.colPrimary
                                : SettingsMaterialPreset.groupBorderColor

                            Behavior on border.width {
                                enabled: Appearance.animationsEnabled
                                animation: NumberAnimation { duration: 120 }
                            }

                            StyledImage {
                                id: panWallpaperImage
                                readonly property string wpPath: {
                                    if (WallpaperListener.multiMonitorEnabled && panCard._screen) {
                                        const _monName = WallpaperListener.getMonitorName(panCard._screen)
                                        const _monData = WallpaperListener.effectivePerMonitor[_monName]
                                        if (_monData && _monData.path) return _monData.path
                                    }
                                    return Config.options?.background?.wallpaperPath ?? ""
                                }
                                readonly property bool isVideo: WallpaperListener.isVideoPath(wpPath)
                                readonly property string previewPath: isVideo
                                    ? Wallpapers.getVideoFirstFramePath(wpPath) : wpPath
                                source: root.screensTaskActive && previewPath
                                    ? (previewPath.startsWith("file://") ? previewPath : "file://" + previewPath)
                                    : ""
                                sourceSize.width: 1200
                                cache: false
                                fillMode: Image.Stretch
                                visible: status === Image.Ready

                                Component.onCompleted: {
                                    if (root.screensTaskActive && isVideo)
                                        Wallpapers.ensureVideoFirstFrame(wpPath)
                                }
                                onWpPathChanged: {
                                    if (root.screensTaskActive && isVideo)
                                        Wallpapers.ensureVideoFirstFrame(wpPath)
                                }

                                readonly property real imgNatW: implicitWidth > 0 ? implicitWidth : 1
                                readonly property real imgNatH: implicitHeight > 0 ? implicitHeight : 1
                                readonly property real screenW: panCard._screen ? Math.max(1, panCard._screen.width) : 1920
                                readonly property real screenH: panCard._screen ? Math.max(1, panCard._screen.height) : 1080
                                readonly property real baseScale: {
                                    if (panCard.currentFillMode === "fit")
                                        return Math.min(panViewport.width / imgNatW, panViewport.height / imgNatH)
                                    if (panCard.currentFillMode === "center") {
                                        // Image.Pad shows 1:1 pixels centered; when smaller than sourceSize cap
                                        // preserve exact ratio vs screen size, otherwise fit uncropped centered.
                                        if (imgNatW < 1190)
                                            return Math.min(panViewport.width / screenW, panViewport.height / screenH)
                                        return Math.min(panViewport.width / imgNatW, panViewport.height / imgNatH)
                                    }
                                    return Math.max(panViewport.width / imgNatW, panViewport.height / imgNatH)
                                }
                                readonly property real scaleToFill: baseScale * (panCard.isFillMode ? panCard.currentPanZoom : 1.0)
                                readonly property real scaledW: imgNatW * scaleToFill
                                readonly property real scaledH: imgNatH * scaleToFill
                                readonly property real excessX: Math.max(0, scaledW - panViewport.width)
                                readonly property real excessY: Math.max(0, scaledH - panViewport.height)

                                width: scaledW
                                height: scaledH

                                readonly property real restX: (panCard.isFillMode && scaledW > panViewport.width)
                                    ? (-(excessX / 2) + (panCard.currentPanX * excessX / 2))
                                    : Math.round((panViewport.width - scaledW) / 2)
                                readonly property real restY: (panCard.isFillMode && scaledH > panViewport.height)
                                    ? (-(excessY / 2) + (panCard.currentPanY * excessY / 2))
                                    : Math.round((panViewport.height - scaledH) / 2)

                                x: panDragArea.drag.active ? x : restX
                                y: panDragArea.drag.active ? y : restY

                                Behavior on x {
                                    enabled: Appearance.animationsEnabled && !panDragArea.drag.active
                                    animation: NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }
                                Behavior on y {
                                    enabled: Appearance.animationsEnabled && !panDragArea.drag.active
                                    animation: NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
                                }
                                Behavior on width {
                                    enabled: Appearance.animationsEnabled && !panDragArea.drag.active
                                    animation: NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
                                }
                                Behavior on height {
                                    enabled: Appearance.animationsEnabled && !panDragArea.drag.active
                                    animation: NumberAnimation { duration: 250; easing.type: Easing.OutCubic }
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
                                anchors.fill: parent
                                drag.target: panWallpaperImage
                                drag.axis: Drag.XAndYAxis
                                drag.minimumX: -(panWallpaperImage.excessX)
                                drag.maximumX: 0
                                drag.minimumY: -(panWallpaperImage.excessY)
                                drag.maximumY: 0
                                cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                enabled: panWallpaperImage.visible && panCard.isFillMode
                                scrollGestureEnabled: false

                                onReleased: {
                                    if (!panWallpaperImage.visible) return
                                    const ex = panWallpaperImage.excessX
                                    const ey = panWallpaperImage.excessY
                                    const newPanX = ex > 0 ? Math.max(-1, Math.min(1, (panWallpaperImage.x + ex / 2) / (ex / 2))) : 0
                                    const newPanY = ey > 0 ? Math.max(-1, Math.min(1, (panWallpaperImage.y + ey / 2) / (ey / 2))) : 0
                                    Config.setNestedValue("background.pan.x", Math.round(newPanX * 100) / 100)
                                    Config.setNestedValue("background.pan.y", Math.round(newPanY * 100) / 100)
                                }

                                onWheel: wheel => {
                                    if (!panCard.isFillMode) return
                                    const delta = wheel.angleDelta.y / 120
                                    const newZoom = Math.max(1.0, Math.min(3.0, Math.round((panCard.currentPanZoom + delta * 0.1) * 100) / 100))
                                    Config.setNestedValue("background.pan.zoom", newZoom)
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
                                visible: panDragArea.drag.active
                            }
                            Rectangle {
                                anchors.centerIn: parent
                                width: parent.width; height: 1
                                color: Qt.rgba(1, 1, 1, 0.25)
                                visible: panDragArea.drag.active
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

                    // Right column: position header, zoom presets, scale mode & quick actions flush to right edge
                    ColumnLayout {
                        id: panControlsColumn
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 10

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
                                onClicked: {
                                    Config.setNestedValue("background.pan.x", 0)
                                    Config.setNestedValue("background.pan.y", 0)
                                    Config.setNestedValue("background.pan.zoom", 1.0)
                                }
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
                            onMoved: nextVal => Config.setNestedValue("background.pan.zoom", Math.round(nextVal * 10) / 10)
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
                                Layout.fillWidth: true
                                fillWidthSegments: true
                                currentValue: panCard.currentFillMode
                                onSelected: newValue => Config.setNestedValue("background.fillMode", newValue)
                                options: [
                                    { displayName: Translation.tr("Fill"), icon: "crop", value: "fill" },
                                    { displayName: Translation.tr("Fit"), icon: "fit_screen", value: "fit" },
                                    { displayName: Translation.tr("Center"), icon: "center_focus_strong", value: "center" }
                                ]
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
                                onClicked: Wallpapers.randomFromCurrentFolder(Appearance.m3colors.darkmode)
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
                columns: _animEnabled ? (width >= 640 ? 3 : 1) : 1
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
                            Config.options?.background?.transition?.type ?? "crossfade",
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
                        Config.options?.background?.transition?.type ?? "crossfade",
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

            SettingsDivider {
                visible: (Config.options?.panelFamily ?? "abyss") === "ii"
            }

            ContentSubsection {
                visible: (Config.options?.panelFamily ?? "abyss") === "ii"
                title: Translation.tr("Ripple event triggers")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 440 ? 3 : 2
                    uniformCellWidths: true
                    columnSpacing: 20
                    rowSpacing: Appearance.sizes.spacingSmall

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "bolt"
                        text: Translation.tr("Charging")
                        checked: Config.options?.background?.effects?.ripple?.charging ?? true
                        onCheckedChanged: Config.setNestedValue("background.effects.ripple.charging", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "grid_view"
                        text: Translation.tr("Overview")
                        checked: Config.options?.background?.effects?.ripple?.overview ?? true
                        onCheckedChanged: Config.setNestedValue("background.effects.ripple.overview", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "lock"
                        text: Translation.tr("Lock")
                        checked: Config.options?.background?.effects?.ripple?.lock ?? true
                        onCheckedChanged: Config.setNestedValue("background.effects.ripple.lock", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "power_settings_new"
                        text: Translation.tr("Session")
                        checked: Config.options?.background?.effects?.ripple?.session ?? true
                        onCheckedChanged: Config.setNestedValue("background.effects.ripple.session", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "rounded_corner"
                        text: Translation.tr("Corners")
                        checked: Config.options?.background?.effects?.ripple?.hotcorners ?? true
                        onCheckedChanged: Config.setNestedValue("background.effects.ripple.hotcorners", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "refresh"
                        text: Translation.tr("Reload")
                        checked: Config.options?.background?.effects?.ripple?.reload ?? true
                        onCheckedChanged: Config.setNestedValue("background.effects.ripple.reload", checked)
                    }
                }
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
                radius: Appearance.rounding.normal
                color: Appearance.colors.colLayer0
                border.width: 1
                border.color: Appearance.colors.colLayer0Border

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
                color: SettingsMaterialPreset.cardColor
                border.width: 1
                border.color: SettingsMaterialPreset.cardBorderColor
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
                        border.width: 1
                        border.color: SettingsMaterialPreset.groupBorderColor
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
                    text: Translation.tr("%1 monitors detected").arg(WallpaperListener.screenCount) + "  ·  " + Translation.tr("Ctrl+Alt+T targets focused output")
                    wrapMode: Text.WordWrap
                }
            }
        }
    }

    // 05: Widget Power & Motion
    SettingsCardSection {
        id: widgetPowerCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "bolt"
        title: Translation.tr("Widget Power & Motion")

        SettingsGroup {
            SettingsSwitch {
                buttonIcon: "energy_savings_leaf"
                text: Translation.tr("Desktop widget power saving")
                checked: Config.options?.background?.widgets?.powerSaving?.enable ?? true
                onCheckedChanged: Config.setNestedValue("background.widgets.powerSaving.enable", checked)
            }

            SettingsDivider {}

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                enabled: Config.options?.background?.widgets?.powerSaving?.enable ?? true
                columns: width >= 440 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 20
                rowSpacing: Appearance.sizes.spacingSmall

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "fullscreen"
                    text: Translation.tr("Pause in fullscreen")
                    checked: Config.options?.background?.widgets?.powerSaving?.pauseOnFullscreen ?? true
                    onCheckedChanged: Config.setNestedValue("background.widgets.powerSaving.pauseOnFullscreen", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "sports_esports"
                    text: Translation.tr("Pause in Game Mode")
                    checked: Config.options?.background?.widgets?.powerSaving?.pauseOnGameMode ?? true
                    onCheckedChanged: Config.setNestedValue("background.widgets.powerSaving.pauseOnGameMode", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "web_asset"
                    text: Translation.tr("Pause behind windows")
                    checked: Config.options?.background?.widgets?.powerSaving?.pauseWhenWindowsPresent ?? false
                    onCheckedChanged: Config.setNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "pause_circle"
                    text: Translation.tr("Show paused badge")
                    checked: Config.options?.background?.widgets?.powerSaving?.showPausedEffect ?? true
                    onCheckedChanged: Config.setNestedValue("background.widgets.powerSaving.showPausedEffect", checked)
                }
            }

            SettingsDivider {}

            SettingsSwitch {
                buttonIcon: "open_with"
                text: Translation.tr("Adapt widget colors to wallpaper pan")
                checked: Config.options?.background?.widgets?.adaptColorsToWallpaperPosition ?? false
                onCheckedChanged: Config.setNestedValue("background.widgets.adaptColorsToWallpaperPosition", checked)
            }
        }
    }

    // 06: Backdrop Fine-Tuning
    SettingsCardSection {
        id: backdropTuningCard
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: root.isIiActive
        expanded: true
        icon: "tune"
        title: Translation.tr("Backdrop Fine-Tuning")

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
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "vignette"
                    text: Translation.tr("Backdrop vignette")
                    checked: Config.options?.background?.backdrop?.vignetteEnabled ?? false
                    onCheckedChanged: Config.setNestedValue("background.backdrop.vignetteEnabled", checked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "motion_photos_on"
                    text: Translation.tr("Animate backdrop")
                    checked: Config.options?.background?.backdrop?.enableAnimation ?? false
                    onCheckedChanged: Config.setNestedValue("background.backdrop.enableAnimation", checked)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    icon: "gradient"
                    text: Translation.tr("Vignette (%)")
                    value: Math.round((Config.options?.background?.backdrop?.vignetteIntensity ?? 0.5) * 100)
                    from: 0
                    to: 100
                    stepSize: 5
                    onValueChanged: Config.setNestedValue("background.backdrop.vignetteIntensity", value / 100)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    icon: "blur_linear"
                    text: Translation.tr("Picker blur (%)")
                    value: Config.options?.background?.effects?.thumbnailBlurStrength ?? 50
                    from: 0
                    to: 100
                    stepSize: 5
                    onValueChanged: Config.setNestedValue("background.effects.thumbnailBlurStrength", value)
                }
            }
        }
    }

    // 07: Gowall Wallpaper Editor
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

    // Waffle fallback Overview Backdrop
    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "source"
        visible: !root.isIiActive
        expanded: true
        icon: "texture"
        title: Translation.tr("Overview Backdrop")

        SettingsGroup {
            SettingsSwitch {
                buttonIcon: "texture"
                text: Translation.tr("Enable backdrop layer for overview")
                autoToggle: false
                checked: Config.options?.waffles?.background?.backdrop?.enable ?? true
                onToggledByUser: nextChecked => Config.setNestedValue("waffles.background.backdrop.enable", nextChecked)
            }

            SettingsSwitch {
                visible: Config.options?.waffles?.background?.backdrop?.enable ?? true
                buttonIcon: "palette"
                text: Translation.tr("Derive theme colors from backdrop")
                autoToggle: false
                checked: Config.options?.appearance?.wallpaperTheming?.useBackdropForColors ?? false
                onToggledByUser: nextChecked => {
                    Config.setNestedValue("appearance.wallpaperTheming.useBackdropForColors", nextChecked)
                    if (!(Config.options?.waffles?.background?.backdrop?.useMainWallpaper ?? true)) {
                        Quickshell.execDetached([Directories.wallpaperSwitchScriptPath, "--noswitch"])
                    }
                }
            }

            SettingsSwitch {
                visible: (Config.options?.waffles?.background?.backdrop?.enable ?? true) && !(Config.options?.waffles?.background?.backdrop?.hideWallpaper ?? false)
                buttonIcon: "image"
                text: Translation.tr("Use main wallpaper")
                autoToggle: false
                checked: Config.options?.waffles?.background?.backdrop?.useMainWallpaper ?? true
                onToggledByUser: nextChecked => {
                    Config.setNestedValue("waffles.background.backdrop.useMainWallpaper", nextChecked)
                    if (nextChecked) {
                        Config.setNestedValue("waffles.background.backdrop.wallpaperPath", "")
                    }
                }
            }

            RippleButtonWithIcon {
                visible: (Config.options?.waffles?.background?.backdrop?.enable ?? true) && !(Config.options?.waffles?.background?.backdrop?.useMainWallpaper ?? true)
                Layout.fillWidth: true
                buttonRadius: Appearance.rounding.small
                materialIcon: "wallpaper"
                mainText: Translation.tr("Pick backdrop wallpaper")
                onClicked: {
                    Config.setNestedValue("wallpaperSelector.selectionTarget", "waffle-backdrop")
                    Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "wallpaperSelector", "toggle"])
                }
            }

            ConfigRow {
                uniform: true
                visible: Config.options?.waffles?.background?.backdrop?.enable ?? true

                ConfigSpinBox {
                    icon: "blur_on"
                    text: Translation.tr("Blur radius")
                    value: Config.options?.waffles?.background?.backdrop?.blurRadius ?? 32
                    from: 0
                    to: 100
                    stepSize: 2
                    onValueModified: value => Config.setNestedValue("waffles.background.backdrop.blurRadius", value)
                }

                ConfigSpinBox {
                    icon: "brightness_5"
                    text: Translation.tr("Dim (%)")
                    value: Config.options?.waffles?.background?.backdrop?.dim ?? 35
                    from: 0
                    to: 100
                    stepSize: 5
                    onValueModified: value => Config.setNestedValue("waffles.background.backdrop.dim", value)
                }
            }
        }
    }
}
