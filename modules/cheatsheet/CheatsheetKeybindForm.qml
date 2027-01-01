pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import qs.services.deferred

// Shared lazy-loaded Add/Edit form for CheatsheetKeybinds.
// Loaded only when adding or editing a keybind so cold Cheatsheet opens never
// compile the heavy key-recorder + app/action picker tree.
Rectangle {
    id: formRoot

    property var host: null
    property string mode: "add" // "add" | "edit"
    property string originalCombo: ""
    property string initialActionRaw: ""
    property string initialOptionsStr: ""

    property alias comboInput: formComboInput
    property alias actionBuilder: formActionBuilder

    readonly property bool isAdd: mode === "add"

    implicitHeight: isAdd ? (formColumn.implicitHeight + 24) : formColumn.implicitHeight
    radius: isAdd ? Appearance.rounding.normal : 0
    color: isAdd ? (host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base) : "transparent"
    border.width: isAdd ? 1 : 0
    border.color: host ? host.colBorderSubtle : Appearance.colors.colOutlineVariant

    Component.onCompleted: {
        if (!isAdd) {
            formComboInput.comboText = formRoot.originalCombo
            formActionBuilder.actionText = formRoot.initialActionRaw
            formActionBuilder.optionsText = formRoot.initialOptionsStr
            if (host)
                formActionBuilder.pickerMode = host.detectPickerModeForAction(formRoot.initialActionRaw)
        }
    }

    ColumnLayout {
        id: formColumn
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: formRoot.isAdd ? 12 : 0
        }
        spacing: 10

        RowLayout {
            visible: formRoot.isAdd
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8

            MaterialSymbol {
                text: "add_circle"
                iconSize: 18
                color: Appearance.colors.colPrimary
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("New Keybind")
                font.pixelSize: Appearance.font.pixelSize.normal
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }

            RippleButton {
                id: submitAddBtn
                objectName: "submitAddKeybindBtn"
                implicitHeight: 32
                implicitWidth: Math.max(90, submitAddRow.implicitWidth + 22)
                buttonRadius: Appearance.rounding.small
                enabled: formComboInput.hasCompleteCombo && formActionBuilder.actionText.trim().length > 0
                colBackground: enabled ? (host ? host.colPillSelected : Appearance.colors.colPrimaryContainer) : (host ? host.colSurfaceL2 : Appearance.colors.colLayer2)
                colBackgroundHover: enabled ? (host ? host.colPillSelectedHover : Appearance.colors.colPrimaryContainerHover) : (host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover)
                readonly property color resolvedBg: ColorUtils.compositeOver(submitAddBtn.buttonColor, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base)
                readonly property color ink: enabled
                    ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, resolvedBg, 5.0)
                    : ColorUtils.ensureReadable(Appearance.colors.colSubtext, resolvedBg, 5.0)
                onClicked: {
                    if (!host)
                        return
                    const combo = formComboInput.comboText.trim()
                    const action = AppLauncher.normalizeNiriBindAction(formActionBuilder.actionText.trim())
                    if (formComboInput.hasCompleteCombo && action.length > 0) {
                        host.cancelRecording()
                        host._pendingFormSource = "add"
                        NiriKeybinds.setBind(combo, action, formActionBuilder.optionsText.trim())
                    }
                }
                Rectangle {
                    anchors.fill: parent
                    radius: submitAddBtn.buttonEffectiveRadius
                    color: "transparent"
                    border.width: 1
                    border.color: submitAddBtn.enabled
                        ? Qt.alpha(Appearance.colors.colPrimary, 0.45)
                        : (host ? host.colBorderSubtle : Appearance.colors.colOutlineVariant)
                }
                contentItem: Item {
                    implicitWidth: submitAddRow.implicitWidth
                    implicitHeight: submitAddRow.implicitHeight
                    RowLayout {
                        id: submitAddRow
                        anchors.centerIn: parent
                        spacing: 5

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "check"
                            iconSize: 16
                            color: submitAddBtn.ink
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignVCenter
                            text: Translation.tr("Add")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            color: submitAddBtn.ink
                        }
                    }
                }
            }
        }

        CheatsheetKeyComboInput {
            id: formComboInput
            objectName: formRoot.isAdd ? "addKeyComboInput" : "editKeyComboInput"
            host: formRoot.host
            originalCombo: formRoot.isAdd ? "" : formRoot.originalCombo
            Layout.fillWidth: true
            Layout.minimumWidth: 0
        }

        CheatsheetActionBuilder {
            id: formActionBuilder
            host: formRoot.host
            Layout.fillWidth: true
            Layout.minimumWidth: 0
        }

        RowLayout {
            visible: !formRoot.isAdd
            Layout.fillWidth: true
            spacing: 8

            Item { Layout.fillWidth: true }

            RippleButton {
                id: cancelEditBtn
                implicitHeight: 32
                implicitWidth: cancelEditText.implicitWidth + 24
                buttonRadius: Appearance.rounding.full
                colBackground: host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base
                colBackgroundHover: host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover
                onClicked: {
                    if (!host)
                        return
                    host.cancelRecording()
                    host.expandedRowKey = ""
                    host.expandedRowMode = ""
                }
                contentItem: StyledText {
                    id: cancelEditText
                    text: Translation.tr("Cancel")
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: ColorUtils.ensureReadable(
                        Appearance.colors.colOnLayer1,
                        ColorUtils.compositeOver(cancelEditBtn.buttonColor, host ? host.colSurfaceL2 : Appearance.colors.colLayer2),
                        5.0
                    )
                }
            }

            RippleButton {
                id: saveEditBtn
                objectName: "saveEditKeybindBtn"
                implicitHeight: 32
                implicitWidth: saveEditRow.implicitWidth + 22
                buttonRadius: Appearance.rounding.full
                enabled: formComboInput.hasCompleteCombo && formActionBuilder.actionText.trim().length > 0
                colBackground: enabled ? (host ? host.colPillSelected : Appearance.colors.colPrimaryContainer) : (host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base)
                colBackgroundHover: enabled ? (host ? host.colPillSelectedHover : Appearance.colors.colPrimaryContainerHover) : (host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover)
                readonly property color resolvedBg: ColorUtils.compositeOver(saveEditBtn.buttonColor, host ? host.colSurfaceL2 : Appearance.colors.colLayer2)
                readonly property color ink: enabled
                    ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, resolvedBg, 5.0)
                    : ColorUtils.ensureReadable(Appearance.colors.colSubtext, resolvedBg, 5.0)
                onClicked: {
                    if (!host)
                        return
                    const combo = formComboInput.comboText.trim()
                    const act = AppLauncher.normalizeNiriBindAction(formActionBuilder.actionText.trim())
                    if (formComboInput.hasCompleteCombo && act.length > 0) {
                        host.cancelRecording()
                        host._pendingFormSource = "edit"
                        NiriKeybinds.setBind(combo, act, formActionBuilder.optionsText.trim(), formRoot.originalCombo)
                    }
                }
                contentItem: Item {
                    implicitWidth: saveEditRow.implicitWidth
                    implicitHeight: saveEditRow.implicitHeight
                    RowLayout {
                        id: saveEditRow
                        anchors.centerIn: parent
                        spacing: 5
                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "check"
                            iconSize: 16
                            color: saveEditBtn.ink
                        }
                        StyledText {
                            Layout.alignment: Qt.AlignVCenter
                            text: Translation.tr("Save")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            color: saveEditBtn.ink
                        }
                    }
                }
            }
        }
    }
}
