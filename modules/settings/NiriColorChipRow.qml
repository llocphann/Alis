pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Item {
    id: root
    required property string label
    property string colorValue: "#808080"
    property string dialogKey: "niri-color"
    signal colorCommitted(string hexValue)

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    implicitWidth: Math.max(150, col.implicitWidth)
    implicitHeight: col.implicitHeight
    opacity: enabled ? 1.0 : 0.48

    function isValidHexColor(raw: string): bool {
        return /^#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})$/.test(String(raw ?? "").trim())
    }

    function toQtColor(raw: string): color {
        const s = String(raw ?? "").trim()
        if (!root.isValidHexColor(s))
            return "#808080"
        const h = s.slice(1)
        if (h.length === 4) {
            const r = parseInt(h[0] + h[0], 16) / 255.0
            const g = parseInt(h[1] + h[1], 16) / 255.0
            const b = parseInt(h[2] + h[2], 16) / 255.0
            const a = parseInt(h[3] + h[3], 16) / 255.0
            return Qt.rgba(r, g, b, a)
        }
        if (h.length === 8) {
            const r = parseInt(h.slice(0, 2), 16) / 255.0
            const g = parseInt(h.slice(2, 4), 16) / 255.0
            const b = parseInt(h.slice(4, 6), 16) / 255.0
            const a = parseInt(h.slice(6, 8), 16) / 255.0
            return Qt.rgba(r, g, b, a)
        }
        return s
    }

    onColorValueChanged: {
        if (!hexField.activeFocus && hexField.text !== root.colorValue)
            hexField.text = root.colorValue
    }

    Component.onCompleted: {
        hexField.text = root.colorValue
    }

    ColumnLayout {
        id: col
        anchors.fill: parent
        spacing: 4

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.label
            font.pixelSize: Appearance.font.pixelSize.smallest
            color: SettingsMaterialPreset.secondaryTextColor
            elide: Text.ElideRight
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 6

            RippleButton {
                implicitWidth: 34
                implicitHeight: 34
                buttonRadius: 8
                colBackground: SettingsMaterialPreset.controlSurface
                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                colRipple: Appearance.colors.colLayer2Active
                onClicked: {
                    pickerDialog.selectedColor = root.toQtColor(root.colorValue)
                    pickerDialog.open()
                }

                contentItem: Item {
                    Rectangle {
                        anchors.centerIn: parent
                        width: 20
                        height: 20
                        radius: 6
                        color: root.toQtColor(root.colorValue)
                        border.width: 1
                        border.color: Appearance.colors.colOutline
                    }
                }

                StyledToolTip {
                    text: Translation.tr("Pick color")
                }
            }

            MaterialTextField {
                id: hexField
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: "#808080"
                font.family: Appearance.font.family.monospace
                onEditingFinished: {
                    const v = text.trim()
                    if (root.isValidHexColor(v)) {
                        if (v !== root.colorValue)
                            root.colorCommitted(v)
                    } else {
                        text = root.colorValue
                    }
                }
            }
        }
    }

    ColorDialog {
        id: pickerDialog
        options: ColorDialog.ShowAlphaChannel
        selectedColor: root.toQtColor(root.colorValue)
        onAccepted: {
            const c = selectedColor
            const toHex = n => Math.round(Math.max(0, Math.min(255, n * 255))).toString(16).padStart(2, "0")
            const hex = c.a < 0.996
                ? ("#" + toHex(c.r) + toHex(c.g) + toHex(c.b) + toHex(c.a))
                : ("#" + toHex(c.r) + toHex(c.g) + toHex(c.b))
            hexField.text = hex
            root.colorCommitted(hex)
        }
    }

    SettingsNativeDialogGuard {
        dialog: pickerDialog
        dialogKey: root.dialogKey
    }
}
