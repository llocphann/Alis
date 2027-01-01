pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services

// Choose App / Quick Action / Manual Command action builder for Keybinds.
// Loaded lazily via CheatsheetKeybindForm.qml so cold Cheatsheet opens skip
// compiling picker delegates until the user adds or edits a keybind.
ColumnLayout {
    id: builder

    property var host: null
    property alias actionText: rawActionInput.text
    property alias optionsText: rawOptionsInput.text
    property string pickerMode: "app" // "app" | "quick" | "manual"
    property string appSearchQuery: ""

    spacing: 8

    readonly property var resolvedInfo: AppLauncher.resolveShortcutAppInfo(rawActionInput.text)
    readonly property var filteredApps: {
        const apps = AppLauncher.discoveredApps ?? []
        const q = builder.appSearchQuery.trim().toLowerCase()
        if (!q)
            return apps.slice(0, 40)
        const out = []
        for (let i = 0; i < apps.length; i++) {
            const a = apps[i]
            const hay = [a?.name, a?.genericName, a?.id, a?.exec, a?.command].join(" ").toLowerCase()
            if (hay.indexOf(q) !== -1) {
                out.push(a)
                if (out.length >= 40)
                    break
            }
        }
        return out
    }

    component LocalAppIcon: Rectangle {
        id: sAppIcon
        property string iconName: ""
        property string fallbackSymbol: "apps"
        property real boxSize: 22

        implicitWidth: boxSize
        implicitHeight: boxSize
        radius: Appearance.rounding.small
        color: Appearance.colors.colSecondaryContainer

        readonly property string resolvedPath: {
            const raw = String(sAppIcon.iconName ?? "").trim()
            if (!raw)
                return ""
            if (raw.startsWith("file://"))
                return raw
            if (raw.startsWith("/"))
                return "file://" + raw
            return Quickshell.iconPath(raw, true)
        }

        Image {
            id: sIconImg
            anchors.centerIn: parent
            width: Math.max(14, sAppIcon.boxSize - 6)
            height: width
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            asynchronous: true
            cache: true
            source: sAppIcon.resolvedPath
            visible: status === Image.Ready && source.toString() !== ""
        }

        MaterialSymbol {
            anchors.centerIn: parent
            visible: !sIconImg.visible
            text: sAppIcon.fallbackSymbol
            iconSize: Math.max(13, sAppIcon.boxSize - 8)
            color: ColorUtils.ensureReadable(
                Appearance.colors.colOnSecondaryContainer,
                ColorUtils.compositeOver(Appearance.colors.colSecondaryContainer, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base),
                5.0
            )
        }
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8

        StyledText {
            text: Translation.tr("Action")
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
            color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base, 5.0)
        }

        Rectangle {
            visible: builder.resolvedInfo !== null
            implicitHeight: 24
            implicitWidth: Math.min(240, resolvedBadgeRow.implicitWidth + 14)
            radius: Appearance.rounding.full
            color: host ? host.colPillSelected : Appearance.colors.colPrimaryContainer
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colPrimary, 0.4)

            RowLayout {
                id: resolvedBadgeRow
                anchors.centerIn: parent
                spacing: 5

                LocalAppIcon {
                    boxSize: 16
                    iconName: builder.resolvedInfo?.iconName ?? ""
                    fallbackSymbol: builder.resolvedInfo?.fallbackSymbol ?? "apps"
                }

                StyledText {
                    Layout.maximumWidth: 188
                    text: builder.resolvedInfo?.displayLabel ?? builder.resolvedInfo?.name ?? ""
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.DemiBold
                    color: host ? host.colPillSelectedInk : Appearance.colors.colOnPrimaryContainer
                    elide: Text.ElideRight
                }
            }
        }

        Item { Layout.fillWidth: true }
    }

    ConfigSelectionArray {
        id: actionModeSelector
        objectName: "shortcutActionModeSelector"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        fillWidthSegments: !(host?.narrowMode ?? false)
        wrapFullLabels: Boolean(host?.narrowMode ?? false)
        enableSettingsSearch: false
        currentValue: builder.pickerMode
        onSelected: newValue => {
            if (newValue === "app" && !AppLauncher.discoveryLoaded && !AppLauncher.discoveryLoading)
                AppLauncher.refreshDiscovery()
            builder.pickerMode = newValue
            if (newValue === "manual")
                Qt.callLater(() => rawActionInput.forceActiveFocus())
        }
        options: [
            { displayName: Translation.tr("Choose App"), icon: "apps", value: "app" },
            { displayName: Translation.tr("Quick Action"), icon: "bolt", value: "quick" },
            { displayName: Translation.tr("Manual command"), icon: "terminal", value: "manual" }
        ]
    }

    GridLayout {
        visible: builder.pickerMode === "manual"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
        uniformCellWidths: columns > 1
        columnSpacing: 10
        rowSpacing: 8

        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.minimumWidth: 0
            spacing: 4

            StyledText {
                text: Translation.tr("Command / Action")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base, 5.0)
            }

            MaterialTextField {
                id: rawActionInput
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: Translation.tr("e.g. spawn \"kitty\" or toggle-overview")
                enableSettingsSearch: false
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.preferredWidth: 1
            Layout.minimumWidth: 0
            spacing: 4

            StyledText {
                text: Translation.tr("Options (optional)")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base, 5.0)
            }

            MaterialTextField {
                id: rawOptionsInput
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: Translation.tr("e.g. repeat=false")
                enableSettingsSearch: false
            }
        }
    }

    Rectangle {
        visible: builder.pickerMode === "app"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: appPickerCol.implicitHeight + 18
        radius: Appearance.rounding.normal
        color: host ? host.colSurfaceL2 : Appearance.colors.colLayer2
        border.width: 1
        border.color: host ? host.colBorderSubtle : Appearance.colors.colOutlineVariant

        ColumnLayout {
            id: appPickerCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 9
            }
            spacing: 8

            MaterialTextField {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: Translation.tr("Search applications...")
                text: builder.appSearchQuery
                enableSettingsSearch: false
                onTextChanged: builder.appSearchQuery = text
            }

            ListView {
                id: appPickerList
                Layout.fillWidth: true
                Layout.preferredHeight: Math.min(200, Math.max(48, contentHeight))
                clip: true
                spacing: 4
                model: builder.filteredApps

                ScrollBar.vertical: StyledScrollBar {}

                delegate: RippleButton {
                    id: appRowBtn
                    required property var modelData
                    width: appPickerList.width
                    implicitHeight: 36
                    buttonRadius: Appearance.rounding.small
                    readonly property string candidateAction: AppLauncher.niriSpawnActionForApp(modelData)
                    readonly property bool isSelected: rawActionInput.text.trim() === candidateAction
                        || (builder.resolvedInfo?.kind === "app" && Boolean(modelData?.desktopId) && builder.resolvedInfo?.desktopId === modelData.desktopId)

                    toggled: isSelected
                    colBackground: host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base
                    colBackgroundHover: host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover
                    colBackgroundToggled: host ? host.colPillSelected : Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: host ? host.colPillSelectedHover : Appearance.colors.colPrimaryContainerHover
                    readonly property color appBg: ColorUtils.compositeOver(appRowBtn.buttonColor, host ? host.colSurfaceL2 : Appearance.colors.colLayer2)
                    readonly property color appInk: isSelected
                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, appBg, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, appBg, 5.0)

                    onClicked: rawActionInput.text = candidateAction

                    contentItem: RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        LocalAppIcon {
                            boxSize: 22
                            iconName: appRowBtn.modelData?.icon ?? ""
                            fallbackSymbol: "apps"
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: appRowBtn.modelData?.name ?? appRowBtn.modelData?.id ?? ""
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: appRowBtn.isSelected ? Font.DemiBold : Font.Normal
                            color: appRowBtn.appInk
                            elide: Text.ElideRight
                        }

                        MaterialSymbol {
                            visible: appRowBtn.isSelected
                            text: "check_circle"
                            iconSize: 16
                            color: appRowBtn.appInk
                        }
                    }
                }
            }
        }
    }

    Rectangle {
        visible: builder.pickerMode === "quick"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: quickPickerFlow.implicitHeight + 18
        radius: Appearance.rounding.normal
        color: host ? host.colSurfaceL2 : Appearance.colors.colLayer2
        border.width: 1
        border.color: host ? host.colBorderSubtle : Appearance.colors.colOutlineVariant

        Flow {
            id: quickPickerFlow
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 9
            }
            spacing: 6

            Repeater {
                model: host ? host.quickSystemActions : []
                delegate: RippleButton {
                    id: quickChipBtn
                    required property var modelData
                    readonly property bool isCurrent: rawActionInput.text.trim() === modelData.action
                    implicitHeight: 30
                    implicitWidth: Math.min(quickPickerFlow.width, quickChipRow.implicitWidth + 16)
                    buttonRadius: Appearance.rounding.small
                    toggled: isCurrent
                    colBackground: host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base
                    colBackgroundHover: host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover
                    colBackgroundToggled: host ? host.colPillSelected : Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: host ? host.colPillSelectedHover : Appearance.colors.colPrimaryContainerHover
                    readonly property color qBg: ColorUtils.compositeOver(quickChipBtn.buttonColor, host ? host.colSurfaceL2 : Appearance.colors.colLayer2)
                    readonly property color qInk: isCurrent
                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, qBg, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, qBg, 5.0)

                    onClicked: rawActionInput.text = modelData.action

                    contentItem: Item {
                        implicitWidth: quickChipRow.implicitWidth
                        implicitHeight: quickChipRow.implicitHeight
                        RowLayout {
                            id: quickChipRow
                            anchors.centerIn: parent
                            spacing: 5

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                text: quickChipBtn.modelData.icon
                                iconSize: 15
                                color: quickChipBtn.qInk
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                text: quickChipBtn.modelData.label
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: quickChipBtn.isCurrent ? Font.DemiBold : Font.Normal
                                color: quickChipBtn.qInk
                            }
                        }
                    }
                }
            }
        }
    }
}
