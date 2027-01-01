pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.sidebarRight.nightLight
import qs.modules.sidebarRight.volumeMixer
import qs.modules.abyss.looks

Item {
    id: root

    property string outputName: ""
    property bool wirelessToolAvailable: false
    property bool _destroyed: false
    Process {
        id: wirelessToolProbe
        command: ["/bin/sh", "-c", "command -v gnome-network-displays >/dev/null 2>&1"]
        onExited: exitCode => {
            if (!root._destroyed)
                root.wirelessToolAvailable = exitCode === 0
        }
    }
    Component.onCompleted: wirelessToolProbe.running = true
    Component.onDestruction: {
        root._destroyed = true
        if (wirelessToolProbe.running)
            wirelessToolProbe.running = false
    }
    property alias currentPage: pages.currentIndex
    readonly property var currentFeature: pages.currentItem?.item ?? null
    readonly property int loadedPageCount: [monitorLoader, displayLoader, audioLoader, nightLoader]
        .filter(loader => loader.active && loader.item !== null).length
    readonly property var pageTitles: [
        Translation.tr("Monitor arrangement"),
        Translation.tr("Project & Cast"),
        Translation.tr("Sound"),
        Translation.tr("Eye protection")
    ]
    readonly property var shortTabTitles: [
        Translation.tr("Displays"),
        Translation.tr("Cast"),
        Translation.tr("Sound"),
        Translation.tr("Eye care")
    ]
    // Keep these arrays aligned with the SwipeView's fixed page order.
    readonly property var pageIcons: [
        "monitor", "present_to_all", "volume_up", "nightlight"
    ]
    // Keep a stable compact footprint while each page handles its own overflow.
    readonly property int panelWidth: 560
    readonly property int panelHeight: 360

    // Stepped solid tonal surface hierarchy anchored to colLayer0Base (zero harsh outlines)
    readonly property color colBase: Appearance.colors.colLayer0Base
    readonly property real tonalDir: colBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color colTier1: ColorUtils.tonalStep(colBase, tonalDir * 0.022, 1.04)
    readonly property color colTier2: ColorUtils.tonalStep(colBase, tonalDir * 0.044, 1.07)
    readonly property color colTier2Hover: ColorUtils.tonalStep(colBase, tonalDir * 0.066, 1.08)
    readonly property color utilityInk: Appearance.colors.colOnLayer0
    readonly property color utilityMutedInk: Appearance.colors.colSubtext

    implicitWidth: panelWidth
    implicitHeight: panelHeight

    // Interactive descendants acquire focus on demand. Pre-focusing this
    // hover-owned surface would hold the shared dismissal lease forever.
    focus: false
    signal closeRequested()

    Keys.onLeftPressed: event => {
        if (pages.currentIndex > 0) pages.currentIndex--
        event.accepted = true
    }
    Keys.onRightPressed: event => {
        if (pages.currentIndex < pages.count - 1) pages.currentIndex++
        event.accepted = true
    }

    // Handle sideways scroll before nested monitor/vertical scrollers take
    // it. Native SwipeView still owns mouse/touch dragging; modified scroll
    // stays with controls such as monitor zoom and viewport pan.
    MouseArea {
        id: pageWheel
        anchors.fill: parent
        z: 1
        acceptedButtons: Qt.NoButton
        property real distance: 0
        property bool latched: false
        onWheel: event => {
            const pixels = event.pixelDelta.x !== 0 || event.pixelDelta.y !== 0
            const delta = pixels ? event.pixelDelta : event.angleDelta
            if (event.modifiers !== Qt.NoModifier || event.buttons !== Qt.NoButton || delta.x === 0
                    || Math.abs(delta.x) <= Math.abs(delta.y)) {
                event.accepted = false
                return
            }
            event.accepted = true
            wheelIdle.restart()
            if (latched)
                return
            const step = delta.x / (pixels ? 40 : 120)
            if (distance * step < 0)
                distance = 0
            distance += step
            if (Math.abs(distance) >= 1) {
                pages.currentIndex = Math.max(0, Math.min(pages.count - 1,
                    pages.currentIndex + (distance < 0 ? 1 : -1)))
                latched = true
                distance = 0
            }
        }
    }
    Timer {
        id: wheelIdle
        interval: 180
        onTriggered: {
            pageWheel.distance = 0
            pageWheel.latched = false
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // ─── Top Segmented Pill Navigation ───
        Rectangle {
            id: utilitiesTabBar
            objectName: "utilitiesTabBar"
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            radius: 17
            color: root.colTier1

            readonly property int tabCount: root.shortTabTitles.length
            readonly property real slotWidth: tabCount > 0 ? Math.max(0, (width - 6) / tabCount) : 0

            // Smooth sliding primary container pill
            Rectangle {
                x: 3 + utilitiesTabBar.slotWidth * Math.max(0, Math.min(pages.currentIndex, utilitiesTabBar.tabCount - 1))
                y: 3
                width: utilitiesTabBar.slotWidth
                height: Math.max(1, parent.height - 6)
                radius: height / 2
                color: Appearance.colors.colPrimaryContainer

                Behavior on x {
                    enabled: AbyssStyle.motionEnabled
                    NumberAnimation {
                        duration: Math.max(120, AbyssStyle.motionFast)
                        easing.type: Easing.OutCubic
                    }
                }
            }

            Row {
                anchors.fill: parent
                anchors.margins: 3

                Repeater {
                    model: utilitiesTabBar.tabCount
                    delegate: Item {
                        id: tabBtn
                        required property int index
                        readonly property bool selected: pages.currentIndex === index
                        width: utilitiesTabBar.slotWidth
                        height: Math.max(1, utilitiesTabBar.height - 6)
                        activeFocusOnTab: true
                        Accessible.role: Accessible.Button
                        Accessible.name: root.pageTitles[index] ?? ""
                        Accessible.checkable: true
                        Accessible.checked: selected
                        Keys.onReturnPressed: pages.currentIndex = index
                        Keys.onSpacePressed: pages.currentIndex = index

                        Rectangle {
                            anchors.fill: parent
                            radius: height / 2
                            color: tabHover.hovered && !tabBtn.selected
                                ? ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.06)
                                : "transparent"
                        }

                        Row {
                            anchors.centerIn: parent
                            spacing: 6

                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.pageIcons[tabBtn.index] ?? "widgets"
                                iconSize: 16
                                fill: tabBtn.selected ? 1 : 0
                                color: tabBtn.selected
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : (tabHover.hovered ? root.utilityInk : root.utilityMutedInk)
                            }

                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.shortTabTitles[tabBtn.index] ?? ""
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: tabBtn.selected ? Font.DemiBold : Font.Medium
                                color: tabBtn.selected
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : (tabHover.hovered ? root.utilityInk : root.utilityMutedInk)
                            }
                        }

                        HoverHandler {
                            id: tabHover
                            cursorShape: Qt.PointingHandCursor
                        }
                        TapHandler {
                            onTapped: pages.currentIndex = tabBtn.index
                        }
                    }
                }
            }
        }

        // ─── Swipeable Tab Viewport ───
        SwipeView {
            id: pages
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            interactive: true
            Binding on interactive {
                when: (pages.currentIndex === 0 && (root.currentFeature?.arrangementCanvasMouseActive ?? false))
                    || (pages.currentIndex === 2 && (root.currentFeature?.sliderInteracting ?? false))
                value: false
            }
            Component.onCompleted: {
                if (contentItem && contentItem.highlightMoveDuration !== undefined)
                    contentItem.highlightMoveDuration = Qt.binding(() => AbyssStyle.motionEnabled ? 250 : 60)
            }

            Loader {
                id: monitorLoader
                active: Math.abs(SwipeView.index - pages.currentIndex) <= 1
                sourceComponent: monitorPage
            }
            Loader {
                id: displayLoader
                active: Math.abs(SwipeView.index - pages.currentIndex) <= 1
                sourceComponent: displayPage
            }
            Loader {
                id: audioLoader
                active: Math.abs(SwipeView.index - pages.currentIndex) <= 1
                sourceComponent: audioPage
            }
            Loader {
                id: nightLoader
                active: Math.abs(SwipeView.index - pages.currentIndex) <= 1
                sourceComponent: nightPage
            }
        }
    }

    // ═══════════════════════════════════════════════════
    // Tab 0 — Monitor Arrangement
    // ═══════════════════════════════════════════════════
    Component {
        id: monitorPage

        Item {
            readonly property bool arrangementCanvasMouseActive:
                innerMonitorLoader.item?.arrangementCanvasMouseActive ?? false

            Loader {
                id: innerMonitorLoader
                anchors.fill: parent
                active: CompositorService.isNiri
                function _syncSource(): void {
                    if (active && status === Loader.Null) {
                        setSource(Qt.resolvedUrl("../../settings/MonitorVisibilityConfig.qml"), {
                            embeddedArrangementOnly: true,
                            activeSection: "outputs"
                        })
                    } else if (!active) {
                        source = ""
                    }
                }
                onActiveChanged: _syncSource()
                Component.onCompleted: _syncSource()
            }

            StyledText {
                anchors.centerIn: parent
                width: Math.min(parent.width - 40, 520)
                visible: !CompositorService.isNiri
                horizontalAlignment: Text.AlignHCenter
                text: Translation.tr("Niri only.")
                color: root.utilityMutedInk
                font.pixelSize: Appearance.font.pixelSize.smaller
            }
        }
    }

    // ═══════════════════════════════════════════════════
    // Tab 1 — Project & Cast
    // ═══════════════════════════════════════════════════
    Component {
        id: displayPage

        Item {
            id: displayContent
            property bool showDisplayTargets: false
            readonly property bool hasMultipleExternals: DisplayMode.connectedOutputs.length > 2
            Component.onCompleted: {
                if ((Config.options?.display?.wireless?.autoScanOnOpen ?? false)
                        && !NetworkDisplays.scanning && !NetworkDisplays.active)
                    NetworkDisplays.scan()
            }
            readonly property string currentModeLabel: {
                switch (DisplayMode.currentMode) {
                case "primary-only": return Translation.tr("PC only")
                case "mirror": return Translation.tr("Duplicate")
                case "extend": return Translation.tr("Extend")
                case "second-only": return Translation.tr("Second screen")
                default: return Translation.tr("Custom")
                }
            }

            function activateMode(mode): void {
                if (mode === "primary-only") {
                    DisplayMode.apply("primary-only")
                } else if (mode === "mirror") {
                    if (DisplayMode.currentMode === "mirror") DisplayMode.stopMirror(true)
                    else DisplayMode.apply("mirror")
                } else if (mode === "extend") {
                    DisplayMode.apply("extend")
                } else if (mode === "second-only") {
                    DisplayMode.apply("second-only")
                }
            }

            Flickable {
                anchors.fill: parent
                contentWidth: width
                contentHeight: displayColumn.implicitHeight + 6
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                ColumnLayout {
                    id: displayColumn
                    width: parent.width
                    spacing: 10

                    // ── Card 1: Display Projection Mode ──
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: modeCardCol.implicitHeight + 22
                        radius: 14
                        color: root.colTier1

                        ColumnLayout {
                            id: modeCardCol
                            anchors.fill: parent
                            anchors.margins: 11
                            spacing: 9

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    radius: 12
                                    color: Appearance.colors.colPrimaryContainer

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "desktop_windows"
                                        iconSize: 14
                                        color: Appearance.colors.colOnPrimaryContainer
                                    }
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Translation.tr("Display mode")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: root.utilityInk
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    implicitWidth: modeStatusLabel.implicitWidth + 14
                                    implicitHeight: 20
                                    radius: 10
                                    color: Appearance.colors.colSecondaryContainer

                                    StyledText {
                                        id: modeStatusLabel
                                        anchors.centerIn: parent
                                        text: displayContent.currentModeLabel
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.Medium
                                        color: Appearance.colors.colOnSecondaryContainer
                                    }
                                }
                            }

                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 8
                                rowSpacing: 8

                                Repeater {
                                    model: [
                                        { key: "primary-only", title: Translation.tr("PC screen only"), glyph: "monitor" },
                                        { key: "mirror", title: Translation.tr("Duplicate"), glyph: "filter_none" },
                                        { key: "extend", title: Translation.tr("Extend"), glyph: "view_week" },
                                        { key: "second-only", title: Translation.tr("Second screen only"), glyph: "tv" }
                                    ]

                                    delegate: Rectangle {
                                        id: modeTile
                                        required property var modelData
                                        readonly property bool selected: DisplayMode.currentMode === modelData.key
                                        readonly property bool canApply: CompositorService.isNiri
                                            && !DisplayMode.applying
                                            && (modelData.key === "primary-only"
                                                || (modelData.key === "extend"
                                                    && DisplayMode.connectedOutputs.length > 1)
                                                || (modelData.key === "mirror"
                                                    && DisplayMode.connectedOutputs.length > 1
                                                    && DisplayMode.mirrorAvailable
                                                    && DisplayMode.mirrorSource.length > 0
                                                    && DisplayMode.mirrorTarget.length > 0)
                                                || (modelData.key === "second-only"
                                                    && DisplayMode.selectedSecondary.length > 0))
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 46
                                        radius: 12
                                        opacity: canApply ? 1 : 0.45
                                        color: selected
                                            ? Appearance.colors.colPrimaryContainer
                                            : (modeMouse.containsMouse && canApply ? root.colTier2Hover : root.colTier2)

                                        Behavior on color {
                                            enabled: AbyssStyle.motionEnabled
                                            ColorAnimation { duration: AbyssStyle.motionFast }
                                        }

                                        RowLayout {
                                            anchors {
                                                fill: parent
                                                leftMargin: 10
                                                rightMargin: 10
                                            }
                                            spacing: 8

                                            Rectangle {
                                                Layout.preferredWidth: 28
                                                Layout.preferredHeight: 28
                                                radius: 14
                                                color: modeTile.selected
                                                    ? Appearance.colors.colPrimary
                                                    : root.colTier1

                                                MaterialSymbol {
                                                    anchors.centerIn: parent
                                                    text: modeTile.modelData.glyph
                                                    iconSize: 16
                                                    color: modeTile.selected
                                                        ? Appearance.colors.colOnPrimary
                                                        : root.utilityMutedInk
                                                }
                                            }

                                            StyledText {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                text: modeTile.modelData.title
                                                font.pixelSize: Appearance.font.pixelSize.small
                                                font.weight: modeTile.selected ? Font.DemiBold : Font.Medium
                                                color: modeTile.selected
                                                    ? Appearance.colors.colOnPrimaryContainer
                                                    : root.utilityInk
                                                elide: Text.ElideRight
                                                maximumLineCount: 1
                                            }

                                            MaterialSymbol {
                                                visible: modeTile.selected
                                                text: "check_circle"
                                                fill: 1
                                                iconSize: 16
                                                color: Appearance.colors.colOnPrimaryContainer
                                            }
                                        }

                                        Accessible.role: Accessible.Button
                                        Accessible.name: modeTile.modelData.title
                                        Accessible.description: modeTile.selected ? "Selected display mode" : ""
                                        MouseArea {
                                            id: modeMouse
                                            anchors.fill: parent
                                            enabled: modeTile.canApply
                                            hoverEnabled: true
                                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: displayContent.activateMode(modeTile.modelData.key)
                                        }
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: !DisplayMode.mirrorAvailable
                                text: Translation.tr("Duplicate unavailable: install wl-mirror.")
                                color: root.utilityMutedInk
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                wrapMode: Text.WordWrap
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                visible: displayContent.hasMultipleExternals
                                spacing: 8

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Translation.tr("Source and target displays")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: root.utilityMutedInk
                                    elide: Text.ElideRight
                                }

                                RippleButton {
                                    implicitWidth: Math.max(72, targetToggleRow.implicitWidth + 18)
                                    implicitHeight: 26
                                    buttonRadius: 13
                                    colBackground: root.colTier2
                                    colBackgroundHover: root.colTier2Hover
                                    colRipple: Appearance.colors.colLayer2Active
                                    onClicked: displayContent.showDisplayTargets = !displayContent.showDisplayTargets

                                    contentItem: Item {
                                        Row {
                                            id: targetToggleRow
                                            anchors.centerIn: parent
                                            spacing: 4
                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: displayContent.showDisplayTargets ? "expand_less" : "tune"
                                                iconSize: 14
                                                color: Appearance.colors.colOnLayer2
                                            }
                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: displayContent.showDisplayTargets ? Translation.tr("Hide") : Translation.tr("Choose")
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                font.weight: Font.Medium
                                                color: Appearance.colors.colOnLayer2
                                            }
                                        }
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                visible: displayContent.hasMultipleExternals
                                    && displayContent.showDisplayTargets

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    StyledText {
                                        text: Translation.tr("Second screen")
                                        color: root.utilityMutedInk
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                    }
                                    StyledComboBox {
                                        Layout.fillWidth: true
                                        enableSettingsSearch: false
                                        readonly property var outputIds: DisplayMode.connectedOutputs.filter(
                                            output => output !== DisplayMode.primaryOutput)
                                        model: outputIds.map(output => DisplayMode.outputLabel(output))
                                        currentIndex: Math.max(0, outputIds.indexOf(DisplayMode.selectedSecondary))
                                        enabled: outputIds.length > 0 && !DisplayMode.applying
                                        onActivated: {
                                            const selected = outputIds[currentIndex]
                                            if (selected) DisplayMode.selectedSecondary = selected
                                        }
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    StyledText {
                                        text: Translation.tr("Duplicate")
                                        color: root.utilityMutedInk
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                    }
                                    StyledComboBox {
                                        Layout.fillWidth: true
                                        enableSettingsSearch: false
                                        model: DisplayMode.connectedOutputs.map(output => DisplayMode.outputLabel(output))
                                        currentIndex: Math.max(0, DisplayMode.connectedOutputs.indexOf(DisplayMode.mirrorSource))
                                        enabled: DisplayMode.connectedOutputs.length > 1 && !DisplayMode.applying
                                        onActivated: DisplayMode.setMirrorSource(DisplayMode.connectedOutputs[currentIndex])
                                    }
                                    StyledComboBox {
                                        Layout.fillWidth: true
                                        enableSettingsSearch: false
                                        readonly property var outputIds: DisplayMode.connectedOutputs.filter(
                                            output => output !== DisplayMode.mirrorSource)
                                        model: outputIds.map(output => DisplayMode.outputLabel(output))
                                        currentIndex: Math.max(0, outputIds.indexOf(DisplayMode.mirrorTarget))
                                        enabled: outputIds.length > 0 && !DisplayMode.applying
                                        onActivated: DisplayMode.setMirrorTarget(outputIds[currentIndex])
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: DisplayMode.lastError.length > 0
                                    || DisplayMode.statusMessage.length > 0
                                text: DisplayMode.lastError.length > 0
                                    ? DisplayMode.lastError : DisplayMode.statusMessage
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: DisplayMode.lastError.length > 0
                                    ? Appearance.colors.colError : root.utilityMutedInk
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    // ── Card 2: Wireless Display (Cast / Miracast) ──
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: castCardCol.implicitHeight + 22
                        radius: 14
                        color: root.colTier1

                        ColumnLayout {
                            id: castCardCol
                            anchors.fill: parent
                            anchors.margins: 11
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 24
                                    Layout.preferredHeight: 24
                                    radius: 12
                                    color: Appearance.colors.colSecondaryContainer

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "cast"
                                        iconSize: 14
                                        color: Appearance.colors.colOnSecondaryContainer
                                    }
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Translation.tr("Wireless display")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: root.utilityInk
                                    elide: Text.ElideRight
                                }

                                RippleButton {
                                    implicitWidth: Math.max(76, scanBtnRow.implicitWidth + 20)
                                    implicitHeight: 26
                                    buttonRadius: 13
                                    colBackground: Appearance.colors.colSecondaryContainer
                                    colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                                    colRipple: Appearance.colors.colSecondaryContainerActive
                                    enabled: !NetworkDisplays.scanning
                                    onClicked: NetworkDisplays.scan()

                                    contentItem: Item {
                                        Row {
                                            id: scanBtnRow
                                            anchors.centerIn: parent
                                            spacing: 5
                                            MaterialSymbol {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: NetworkDisplays.scanning ? "hourglass_top" : "sync"
                                                iconSize: 14
                                                color: Appearance.colors.colOnSecondaryContainer
                                            }
                                            StyledText {
                                                anchors.verticalCenter: parent.verticalCenter
                                                text: NetworkDisplays.scanning
                                                    ? Translation.tr("Scanning…") : Translation.tr("Scan")
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                font.weight: Font.DemiBold
                                                color: Appearance.colors.colOnSecondaryContainer
                                            }
                                        }
                                    }
                                }
                            }

                            ColumnLayout {
                                id: receiverColumn
                                Layout.fillWidth: true
                                spacing: 6

                                Repeater {
                                    model: NetworkDisplays.displays
                                    delegate: Rectangle {
                                        id: receiverRow
                                        required property var modelData
                                        readonly property string receiverId: String(modelData.uuid ?? "")
                                        readonly property bool currentSession: NetworkDisplays.activeUuid === receiverId
                                            && NetworkDisplays.phase !== "idle"
                                        readonly property bool canChoose: currentSession
                                            || (!NetworkDisplays.active && !NetworkDisplays.busy
                                                && !NetworkDisplays.scanning && NetworkDisplays.streamReady)
                                        readonly property string receiverState: currentSession
                                            ? NetworkDisplays.phase === "service-active"
                                                ? Translation.tr("Streaming active")
                                                : NetworkDisplays.phase === "disconnecting"
                                                    ? Translation.tr("Disconnecting…") : Translation.tr("Connecting…")
                                            : modelData.state === "error" ? Translation.tr("Error")
                                                : modelData.state === "streaming" ? Translation.tr("In use")
                                                : Translation.tr("Available")
                                        Layout.fillWidth: true
                                        Layout.preferredHeight: 52
                                        radius: 12
                                        opacity: canChoose ? 1 : 0.6
                                        color: currentSession
                                            ? Appearance.colors.colPrimaryContainer
                                            : (receiverMouse.containsMouse && canChoose ? root.colTier2Hover : root.colTier2)

                                        Behavior on color {
                                            enabled: AbyssStyle.motionEnabled
                                            ColorAnimation { duration: AbyssStyle.motionFast }
                                        }

                                        RowLayout {
                                            anchors {
                                                fill: parent
                                                leftMargin: 10
                                                rightMargin: 10
                                            }
                                            spacing: 10

                                            Rectangle {
                                                Layout.preferredWidth: 30
                                                Layout.preferredHeight: 30
                                                radius: 15
                                                color: receiverRow.currentSession
                                                    ? Appearance.colors.colPrimary
                                                    : root.colTier1

                                                MaterialSymbol {
                                                    anchors.centerIn: parent
                                                    text: receiverRow.modelData.protocolId === 3 ? "cast" : "tv"
                                                    iconSize: 17
                                                    color: receiverRow.currentSession
                                                        ? Appearance.colors.colOnPrimary
                                                        : root.utilityMutedInk
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 1
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    text: receiverRow.modelData.name
                                                    font.pixelSize: Appearance.font.pixelSize.small
                                                    font.weight: Font.Medium
                                                    color: receiverRow.currentSession
                                                        ? Appearance.colors.colOnPrimaryContainer
                                                        : root.utilityInk
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                }
                                                StyledText {
                                                    Layout.fillWidth: true
                                                    text: receiverRow.modelData.protocol + " · " + receiverRow.receiverState
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    color: receiverRow.currentSession
                                                        ? Appearance.colors.colOnPrimaryContainer
                                                        : root.utilityMutedInk
                                                    opacity: receiverRow.currentSession ? 0.85 : 1
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                }
                                            }

                                            // Available only for Miracast P2P peers
                                            RowLayout {
                                                readonly property real strength: Number(receiverRow.modelData.signalStrength ?? 0)
                                                readonly property string quality: String(receiverRow.modelData.signalQuality ?? "")
                                                visible: (Config.options?.display?.wireless?.showSignalQuality ?? true)
                                                    && receiverRow.modelData.protocolId === 1
                                                    && strength >= 1 && strength <= 100
                                                spacing: 4
                                                MaterialSymbol {
                                                    text: "wifi"
                                                    iconSize: 14
                                                    color: parent.strength >= 50
                                                        ? Appearance.colors.colPrimary : root.utilityMutedInk
                                                }
                                                StyledText {
                                                    text: parent.quality.length > 0
                                                        ? (parent.quality + " · " + Math.round(parent.strength) + "%")
                                                        : (Math.round(parent.strength) + "%")
                                                    color: root.utilityMutedInk
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    font.family: Appearance.font.family.numbers
                                                }
                                            }

                                            // Chromecast TCP latency badge (or honest unknown label)
                                            RowLayout {
                                                id: castQuality
                                                readonly property real latency: Number(receiverRow.modelData.connectionLatencyMs ?? 0)
                                                readonly property string quality: String(receiverRow.modelData.connectionQuality ?? "")
                                                readonly property bool measured: latency >= 1 && latency <= 2000 && quality.length > 0
                                                visible: (Config.options?.display?.wireless?.showSignalQuality ?? true)
                                                    && receiverRow.modelData.protocolId === 3
                                                spacing: 4
                                                MaterialSymbol {
                                                    text: castQuality.measured ? "speed" : "help_outline"
                                                    iconSize: 14
                                                    color: castQuality.measured && castQuality.latency <= 30
                                                        ? Appearance.colors.colPrimary : root.utilityMutedInk
                                                }
                                                StyledText {
                                                    text: castQuality.measured
                                                        ? (castQuality.quality + " · " + Math.round(castQuality.latency) + " ms")
                                                        : Translation.tr("Quality unavailable")
                                                    color: root.utilityMutedInk
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    font.family: Appearance.font.family.numbers
                                                }
                                            }

                                            MaterialSymbol {
                                                text: receiverRow.currentSession ? "stop_circle" : "chevron_right"
                                                iconSize: 18
                                                color: receiverRow.currentSession
                                                    ? Appearance.colors.colOnPrimaryContainer
                                                    : root.utilityMutedInk
                                            }
                                        }

                                        Accessible.role: Accessible.Button
                                        Accessible.name: receiverRow.modelData.name
                                        Accessible.description: receiverRow.modelData.protocol + " " + receiverRow.receiverState
                                        MouseArea {
                                            id: receiverMouse
                                            anchors.fill: parent
                                            enabled: receiverRow.canChoose
                                            hoverEnabled: true
                                            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: {
                                                if (receiverRow.currentSession) {
                                                    NetworkDisplays.disconnect()
                                                } else {
                                                    NetworkDisplays.select(receiverRow.receiverId)
                                                    NetworkDisplays.connectToSelected()
                                                }
                                            }
                                        }
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 48
                                    visible: NetworkDisplays.displays.length === 0
                                    radius: 12
                                    color: root.colTier2

                                    RowLayout {
                                        anchors {
                                            fill: parent
                                            leftMargin: 12
                                            rightMargin: 12
                                        }
                                        spacing: 10

                                        MaterialSymbol {
                                            text: NetworkDisplays.scanning ? "sync" : "cast"
                                            iconSize: 18
                                            color: root.utilityMutedInk
                                        }
                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: NetworkDisplays.scanning
                                                ? Translation.tr("Searching for nearby TVs…")
                                                : NetworkDisplays.lastError.length > 0
                                                    ? Translation.tr("Wireless TV discovery is unavailable.")
                                                    : Translation.tr("No wireless displays found. Select Scan to search.")
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            color: root.utilityMutedInk
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: NetworkDisplays.lastError.length > 0
                                    || NetworkDisplays.statusMessage.length > 0
                                    || (!NetworkDisplays.streamReady && NetworkDisplays.backendAvailable
                                        && NetworkDisplays.displays.length > 0)
                                text: NetworkDisplays.lastError.length > 0
                                    ? NetworkDisplays.lastError : NetworkDisplays.statusMessage
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: NetworkDisplays.lastError.length > 0
                                    ? Appearance.colors.colError : root.utilityMutedInk
                                wrapMode: Text.WordWrap
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: NetworkDisplays.firewallWarning.length > 0
                                    && NetworkDisplays.lastError.length === 0
                                    && NetworkDisplays.displays.some(d => d.protocolId === 1 || d.protocolId === 2)
                                text: NetworkDisplays.firewallWarning
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colError
                                wrapMode: Text.WordWrap
                            }

                            RippleButton {
                                visible: root.wirelessToolAvailable
                                    && ((!NetworkDisplays.streamReady && NetworkDisplays.backendAvailable)
                                        || NetworkDisplays.lastError.length > 0)
                                implicitWidth: Math.max(120, openNetDisplaysRow.implicitWidth + 20)
                                implicitHeight: 28
                                buttonRadius: 14
                                colBackground: root.colTier2
                                colBackgroundHover: root.colTier2Hover
                                colRipple: Appearance.colors.colLayer2Active
                                onClicked: ShellExec.execDetachedArgs(["gnome-network-displays"], "Launch Network Displays")

                                contentItem: Item {
                                    Row {
                                        id: openNetDisplaysRow
                                        anchors.centerIn: parent
                                        spacing: 6
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "open_in_new"
                                            iconSize: 14
                                            color: Appearance.colors.colOnLayer2
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Translation.tr("Open Network Displays")
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            color: Appearance.colors.colOnLayer2
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════
    // Tab 2 — Sound (Output & Input Cards)
    // ═══════════════════════════════════════════════════
    Component {
        id: audioPage

        Item {
            id: audioPageRoot
            readonly property var appAudioNodes: MprisController.mixerAppNodes ?? []
            property int _activeAppSliderDrags: 0
            readonly property bool sliderInteracting: outputVolumeSlider.pressed
                || inputVolumeSlider.pressed
                || audioPageRoot._activeAppSliderDrags > 0

            Flickable {
                id: audioScroll
                objectName: "utilitiesAudioScroll"
                anchors.fill: parent
                contentWidth: width
                contentHeight: audioColumn.implicitHeight + 6
                boundsBehavior: Flickable.StopAtBounds
                clip: true

                ColumnLayout {
                    id: audioColumn
                    width: audioScroll.width
                    spacing: 10

                    // ── Output Card ──
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: outputCol.implicitHeight + 22
                        radius: 14
                        color: root.colTier1

                        readonly property bool muted: Boolean(Audio.sink?.audio?.muted)

                        ColumnLayout {
                            id: outputCol
                            anchors.fill: parent
                            anchors.margins: 11
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 26
                                    Layout.preferredHeight: 26
                                    radius: 13
                                    color: Boolean(Audio.sink?.audio?.muted)
                                        ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                                        : Appearance.colors.colPrimaryContainer

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: Boolean(Audio.sink?.audio?.muted) ? "volume_off" : "volume_up"
                                        iconSize: 15
                                        color: Boolean(Audio.sink?.audio?.muted)
                                            ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                            : Appearance.colors.colOnPrimaryContainer
                                    }
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Audio.sink
                                        ? Translation.tr("Output · %1").arg(Audio.friendlyDeviceName(Audio.sink))
                                        : Translation.tr("No active audio output")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: root.utilityInk
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                Rectangle {
                                    implicitWidth: Math.max(44, outPctText.implicitWidth + 14)
                                    implicitHeight: 22
                                    radius: 11
                                    color: Boolean(Audio.sink?.audio?.muted)
                                        ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                                        : Appearance.colors.colSecondaryContainer

                                    StyledText {
                                        id: outPctText
                                        anchors.centerIn: parent
                                        text: Boolean(Audio.sink?.audio?.muted)
                                            ? Translation.tr("Muted")
                                            : `${Math.round((Audio.value ?? 0) * 100)}%`
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        font.family: Appearance.font.family.numbers
                                        font.features: ({ "tnum": 1 })
                                        color: Boolean(Audio.sink?.audio?.muted)
                                            ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                            : Appearance.colors.colOnSecondaryContainer
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RippleButton {
                                    implicitWidth: 32
                                    implicitHeight: 32
                                    buttonRadius: 16
                                    enabled: !!Audio.sink?.audio
                                    toggled: Boolean(Audio.sink?.audio?.muted)
                                    colBackground: root.colTier2
                                    colBackgroundHover: root.colTier2Hover
                                    colRipple: Appearance.colors.colLayer2Active
                                    colBackgroundToggled: Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer
                                    colBackgroundToggledHover: Appearance.colors.colErrorContainerHover ?? Appearance.colors.colSecondaryContainerHover
                                    onClicked: Audio.toggleMute()

                                    contentItem: Item {
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: Boolean(Audio.sink?.audio?.muted) ? "volume_off" : "volume_up"
                                            iconSize: 17
                                            color: Boolean(Audio.sink?.audio?.muted)
                                                ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                                : root.utilityInk
                                        }
                                    }
                                    StyledToolTip {
                                        text: Audio.sink?.audio?.muted ? Translation.tr("Unmute output") : Translation.tr("Mute output")
                                    }
                                }

                                StyledSlider {
                                    id: outputVolumeSlider
                                    Layout.fillWidth: true
                                    enableSettingsSearch: false
                                    configuration: StyledSlider.Configuration.S
                                    from: 0
                                    to: Math.min(2, Audio.hardMaxValue)
                                    enabled: !!Audio.sink?.audio
                                    tooltipContent: `${Math.round(value * 100)}%`
                                    Binding {
                                        target: outputVolumeSlider
                                        property: "value"
                                        value: Audio.value
                                        when: !outputVolumeSlider.pressed && !outputVolumeSlider._userInteracting
                                    }
                                    onMoved: Audio.setSinkVolume(value)
                                }
                            }

                            StyledComboBox {
                                Layout.fillWidth: true
                                enableSettingsSearch: false
                                model: Audio.selectableOutputDevices.map(device => Audio.friendlyDeviceName(device))
                                currentIndex: Audio.selectableOutputDevices.findIndex(device =>
                                    device.id === (Audio.sink ?? Audio.defaultSink)?.id)
                                enabled: Audio.selectableOutputDevices.length > 0 && !ProjectAudio.busy
                                onActivated: {
                                    const device = Audio.selectableOutputDevices[currentIndex]
                                    if (device) {
                                        ProjectAudio.releaseOwnership()
                                        Audio.setDefaultSink(device)
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                visible: ProjectAudio.statusMessage.length > 0 || ProjectAudio.lastError.length > 0
                                text: ProjectAudio.lastError.length > 0
                                    ? ProjectAudio.lastError : ProjectAudio.statusMessage
                                color: ProjectAudio.lastError.length > 0
                                    ? Appearance.colors.colError : root.utilityMutedInk
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    // ── Applications Volume Card (per-app audio sliders) ──
                    Rectangle {
                        id: appVolumeCard
                        objectName: "utilitiesAppVolumeCard"
                        Layout.fillWidth: true
                        implicitHeight: appVolumeCol.implicitHeight + 22
                        radius: 14
                        color: root.colTier1

                        ColumnLayout {
                            id: appVolumeCol
                            anchors.fill: parent
                            anchors.margins: 11
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 26
                                    Layout.preferredHeight: 26
                                    radius: 13
                                    color: audioPageRoot.appAudioNodes.length > 0
                                        ? Appearance.colors.colSecondaryContainer
                                        : root.colTier2

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "equalizer"
                                        iconSize: 15
                                        color: audioPageRoot.appAudioNodes.length > 0
                                            ? Appearance.colors.colOnSecondaryContainer
                                            : root.utilityMutedInk
                                    }
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Translation.tr("Applications")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: root.utilityInk
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                Rectangle {
                                    implicitWidth: Math.max(26, appCountTxt.implicitWidth + 12)
                                    implicitHeight: 22
                                    radius: 11
                                    color: audioPageRoot.appAudioNodes.length > 0
                                        ? Appearance.colors.colSecondaryContainer
                                        : root.colTier2

                                    StyledText {
                                        id: appCountTxt
                                        anchors.centerIn: parent
                                        text: String(audioPageRoot.appAudioNodes.length)
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        font.family: Appearance.font.family.numbers
                                        font.features: ({ "tnum": 1 })
                                        color: audioPageRoot.appAudioNodes.length > 0
                                            ? Appearance.colors.colOnSecondaryContainer
                                            : root.utilityMutedInk
                                    }
                                }
                            }

                            ColumnLayout {
                                id: appVolumeList
                                objectName: "utilitiesAppVolumeList"
                                Layout.fillWidth: true
                                visible: audioPageRoot.appAudioNodes.length > 0
                                spacing: 6

                                Repeater {
                                    id: appVolumeRepeater
                                    objectName: "utilitiesAppVolumeRepeater"
                                    model: ScriptModel {
                                        values: audioPageRoot.appAudioNodes
                                    }
                                    delegate: VolumeMixerEntry {
                                        id: appMixerEntry
                                        required property var modelData
                                        Layout.fillWidth: true
                                        node: modelData
                                        surfaceColor: root.colTier2
                                        surfaceHoverColor: root.colTier2Hover
                                        onSliderInteractingChanged: {
                                            if (sliderInteracting)
                                                audioPageRoot._activeAppSliderDrags += 1
                                            else
                                                audioPageRoot._activeAppSliderDrags = Math.max(0, audioPageRoot._activeAppSliderDrags - 1)
                                        }
                                        Component.onDestruction: {
                                            if (sliderInteracting)
                                                audioPageRoot._activeAppSliderDrags = Math.max(0, audioPageRoot._activeAppSliderDrags - 1)
                                        }
                                    }
                                }
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: emptyAppsRow.implicitHeight + 14
                                visible: audioPageRoot.appAudioNodes.length === 0
                                radius: 11
                                color: root.colTier2

                                RowLayout {
                                    id: emptyAppsRow
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    anchors.topMargin: 7
                                    anchors.bottomMargin: 7
                                    spacing: 8

                                    MaterialSymbol {
                                        text: "music_off"
                                        iconSize: 16
                                        color: root.utilityMutedInk
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: Translation.tr("No apps playing audio")
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        color: root.utilityMutedInk
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }

                    // ── Input Card ──
                    Rectangle {
                        Layout.fillWidth: true
                        implicitHeight: inputCol.implicitHeight + 22
                        radius: 14
                        color: root.colTier1

                        ColumnLayout {
                            id: inputCol
                            anchors.fill: parent
                            anchors.margins: 11
                            spacing: 8

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                Rectangle {
                                    Layout.preferredWidth: 26
                                    Layout.preferredHeight: 26
                                    radius: 13
                                    color: Audio.micMuted
                                        ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                                        : Appearance.colors.colSecondaryContainer

                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: Audio.micMuted ? "mic_off" : "mic"
                                        iconSize: 15
                                        color: Audio.micMuted
                                            ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                            : Appearance.colors.colOnSecondaryContainer
                                    }
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Audio.source
                                        ? Translation.tr("Input · %1").arg(Audio.friendlyDeviceName(Audio.source))
                                        : Translation.tr("No active audio input")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: root.utilityInk
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                Rectangle {
                                    implicitWidth: Math.max(44, inPctText.implicitWidth + 14)
                                    implicitHeight: 22
                                    radius: 11
                                    color: Audio.micMuted
                                        ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                                        : Appearance.colors.colSecondaryContainer

                                    StyledText {
                                        id: inPctText
                                        anchors.centerIn: parent
                                        text: Audio.micMuted
                                            ? Translation.tr("Muted")
                                            : `${Math.round((Audio.micVolume ?? 0) * 100)}%`
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        font.family: Appearance.font.family.numbers
                                        font.features: ({ "tnum": 1 })
                                        color: Audio.micMuted
                                            ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                            : Appearance.colors.colOnSecondaryContainer
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8

                                RippleButton {
                                    implicitWidth: 32
                                    implicitHeight: 32
                                    buttonRadius: 16
                                    enabled: Audio.inputDevices.length > 0 || !!Audio.source?.audio
                                    toggled: Audio.micMuted
                                    colBackground: root.colTier2
                                    colBackgroundHover: root.colTier2Hover
                                    colRipple: Appearance.colors.colLayer2Active
                                    colBackgroundToggled: Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer
                                    colBackgroundToggledHover: Appearance.colors.colErrorContainerHover ?? Appearance.colors.colSecondaryContainerHover
                                    onClicked: Audio.toggleMicMute()

                                    contentItem: Item {
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: Audio.micMuted ? "mic_off" : "mic"
                                            iconSize: 17
                                            color: Audio.micMuted
                                                ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                                : root.utilityInk
                                        }
                                    }
                                    StyledToolTip {
                                        text: Audio.micMuted ? Translation.tr("Unmute input") : Translation.tr("Mute input")
                                    }
                                }

                                StyledSlider {
                                    id: inputVolumeSlider
                                    Layout.fillWidth: true
                                    enableSettingsSearch: false
                                    configuration: StyledSlider.Configuration.S
                                    from: 0
                                    to: Math.min(2, Audio.hardMaxValue)
                                    enabled: Audio.inputDevices.length > 0 || !!Audio.source?.audio
                                    tooltipContent: `${Math.round(value * 100)}%`
                                    Binding {
                                        target: inputVolumeSlider
                                        property: "value"
                                        value: Audio.micVolume
                                        when: !inputVolumeSlider.pressed && !inputVolumeSlider._userInteracting
                                    }
                                    onMoved: Audio.setSourceVolume(value)
                                }
                            }

                            StyledComboBox {
                                Layout.fillWidth: true
                                enableSettingsSearch: false
                                model: Audio.inputDevices.map(device => Audio.friendlyDeviceName(device))
                                currentIndex: Audio.inputDevices.findIndex(device =>
                                    device.id === Audio.source?.id)
                                enabled: Audio.inputDevices.length > 0
                                onActivated: {
                                    const device = Audio.inputDevices[currentIndex]
                                    if (device)
                                        Audio.setDefaultSource(device)
                                }
                            }
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: Audio.outputDevices.length === 0 || Audio.inputDevices.length === 0
                        text: Audio.outputDevices.length === 0 && Audio.inputDevices.length === 0
                            ? Translation.tr("No PipeWire input or output devices are available.")
                            : Audio.outputDevices.length === 0
                                ? Translation.tr("No PipeWire output devices are available.")
                                : Translation.tr("No PipeWire input devices are available.")
                        color: root.utilityMutedInk
                        font.pixelSize: Appearance.font.pixelSize.smallest
                    }
                }
            }
        }
    }

    // ═══════════════════════════════════════════════════
    // Tab 3 — Eye Protection
    // ═══════════════════════════════════════════════════
    Component {
        id: nightPage

        Item {
            NightLightDialog {
                anchors.fill: parent
                embeddedPresentation: true
                show: true
                onDismiss: root.closeRequested()
            }
        }
    }
}
