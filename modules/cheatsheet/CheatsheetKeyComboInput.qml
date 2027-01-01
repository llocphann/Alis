pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services

// Interactive Keybind Recorder + Wayland-Safe Mod Chips + Conflict Banner.
// Loaded lazily via CheatsheetKeybindForm.qml so cold Cheatsheet opens skip
// compiling editor controls until the user adds or edits a keybind.
ColumnLayout {
    id: comboInput

    property var host: null
    property alias comboText: comboField.text
    property string originalCombo: ""
    property bool recording: false
    property bool _modsToggledDuringRecord: false

    spacing: 8

    readonly property var parsed: host ? host.parseComboParts(comboField.text) : ({ mods: [], key: "" })
    readonly property bool hasCompleteCombo: parsed.key.length > 0
    readonly property var conflict: host ? host.findConflict(comboField.text, comboInput.originalCombo) : null
    readonly property var normalizedMods: {
        const out = []
        if (!host)
            return out
        for (let i = 0; i < parsed.mods.length; i++)
            out.push(host.normalizeModToken(parsed.mods[i]))
        return out
    }

    function hasModifier(modName: string): bool {
        return normalizedMods.indexOf(modName) >= 0
    }

    function toggleModifier(modName: string): void {
        if (!host)
            return
        const next = normalizedMods.slice()
        const idx = next.indexOf(modName)
        if (idx >= 0)
            next.splice(idx, 1)
        else
            next.push(modName)
        comboField.text = host.composeCombo(next, parsed.key)
        if (comboInput.recording) {
            comboInput._modsToggledDuringRecord = true
            Qt.callLater(() => captureScope.forceActiveFocus())
        }
    }

    function startRecording(): void {
        if (!host)
            return
        if (host._activeRecorder && host._activeRecorder !== comboInput)
            host.cancelRecording()
        comboInput._modsToggledDuringRecord = false
        comboInput.recording = true
        host._activeRecorder = comboInput
        Qt.callLater(() => captureScope.forceActiveFocus())
    }

    function stopRecording(): void {
        comboInput.recording = false
        comboInput._modsToggledDuringRecord = false
        if (host && host._activeRecorder === comboInput)
            host._activeRecorder = null
    }

    function focusInput(): void {
        comboField.forceActiveFocus()
    }

    function handleCapturedKey(key: int, modifiers: int, text: string): bool {
        if (!host)
            return false
        if (key === Qt.Key_Escape && modifiers === Qt.NoModifier) {
            comboInput.stopRecording()
            return true
        }
        const keyName = host.qtKeyToNiriName(key, text)
        if (!keyName)
            return false

        const keepExistingMods = comboInput.parsed.key.length === 0 || comboInput._modsToggledDuringRecord
        const mods = keepExistingMods ? comboInput.normalizedMods.slice() : []
        if (modifiers & Qt.MetaModifier) mods.push("Mod")
        if (modifiers & Qt.ControlModifier) mods.push("Ctrl")
        if (modifiers & Qt.ShiftModifier) mods.push("Shift")
        if (modifiers & Qt.AltModifier) mods.push("Alt")

        comboField.text = host.composeCombo(mods, keyName)
        comboInput.stopRecording()
        return true
    }

    Component.onDestruction: {
        if (host && host._activeRecorder === comboInput)
            host._activeRecorder = null
    }

    FocusScope {
        id: captureScope
        objectName: "keyComboCaptureScope"
        Layout.preferredWidth: 0
        Layout.preferredHeight: 0
        focus: comboInput.recording

        Keys.priority: Keys.BeforeItem
        Keys.onTabPressed: event => {
            if (!comboInput.recording)
                return
            comboInput.handleCapturedKey(Qt.Key_Tab, event.modifiers, "")
            event.accepted = true
        }
        Keys.onBacktabPressed: event => {
            if (!comboInput.recording)
                return
            comboInput.handleCapturedKey(Qt.Key_Backtab, event.modifiers | Qt.ShiftModifier, "")
            event.accepted = true
        }
        Keys.onPressed: event => {
            if (!comboInput.recording)
                return
            if (comboInput.handleCapturedKey(event.key, event.modifiers, event.text))
                event.accepted = true
            else
                event.accepted = true
        }
    }

    Flow {
        Layout.fillWidth: true
        spacing: 8

        StyledText {
            text: Translation.tr("Key combination")
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
            color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base, 5.0)
            height: 24
            verticalAlignment: Text.AlignVCenter
        }

        RowLayout {
            visible: comboInput.parsed.mods.length > 0 || comboInput.parsed.key.length > 0
            spacing: 4
            height: 24

            Repeater {
                model: comboInput.parsed.mods
                delegate: RowLayout {
                    required property int index
                    required property var modelData
                    spacing: 4
                    Layout.alignment: Qt.AlignVCenter
                    StyledText {
                        visible: parent.index > 0
                        Layout.alignment: Qt.AlignVCenter
                        text: "+"
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                    }
                    KeyboardKey {
                        Layout.alignment: Qt.AlignVCenter
                        key: (host?.keySubstitutions?.[parent.modelData]) ?? parent.modelData
                    }
                }
            }

            StyledText {
                visible: comboInput.parsed.mods.length > 0 && comboInput.parsed.key.length > 0
                Layout.alignment: Qt.AlignVCenter
                text: "+"
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
            }

            KeyboardKey {
                visible: comboInput.parsed.key.length > 0
                Layout.alignment: Qt.AlignVCenter
                key: (host?.keySubstitutions?.[comboInput.parsed.key]) ?? comboInput.parsed.key
            }
        }
    }

    Flow {
        Layout.fillWidth: true
        spacing: 6

        Repeater {
            model: [
                { id: "Mod", label: Translation.tr("Mod (Super)") },
                { id: "Ctrl", label: "Ctrl" },
                { id: "Shift", label: "Shift" },
                { id: "Alt", label: "Alt" }
            ]

            delegate: RippleButton {
                id: modChip
                required property var modelData
                objectName: "modChip_" + modelData.id

                readonly property bool isOn: comboInput.hasModifier(modelData.id)
                toggled: isOn
                implicitHeight: 28
                implicitWidth: modChipText.implicitWidth + 18
                buttonRadius: Appearance.rounding.full
                colBackground: host ? host.colSurfaceL2 : Appearance.colors.colLayer2
                colBackgroundHover: host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover
                colBackgroundToggled: host ? host.colPillSelected : Appearance.colors.colPrimaryContainer
                colBackgroundToggledHover: host ? host.colPillSelectedHover : Appearance.colors.colPrimaryContainerHover

                readonly property color chipBg: ColorUtils.compositeOver(modChip.buttonColor, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base)
                readonly property color chipInk: isOn
                    ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, chipBg, 5.0)
                    : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, chipBg, 5.0)

                onClicked: comboInput.toggleModifier(modelData.id)

                Rectangle {
                    anchors.fill: parent
                    radius: modChip.buttonEffectiveRadius
                    color: "transparent"
                    border.width: 1
                    border.color: modChip.isOn
                        ? Qt.alpha(Appearance.colors.colPrimary, 0.45)
                        : (host ? host.colBorderSubtle : Appearance.colors.colOutlineVariant)
                }

                contentItem: StyledText {
                    id: modChipText
                    text: modChip.modelData.label
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: modChip.isOn ? Font.DemiBold : Font.Medium
                    color: modChip.chipInk
                }
            }
        }

        RippleButton {
            id: recordBtn
            objectName: "recordKeybindBtn"
            toggled: comboInput.recording
            implicitHeight: 28
            implicitWidth: recordRow.implicitWidth + 18
            buttonRadius: Appearance.rounding.full
            colBackground: host ? host.colSurfaceL2 : Appearance.colors.colLayer2
            colBackgroundHover: host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover
            colBackgroundToggled: host ? host.colPillSelected : Appearance.colors.colPrimaryContainer
            colBackgroundToggledHover: host ? host.colPillSelectedHover : Appearance.colors.colPrimaryContainerHover

            readonly property color recBg: ColorUtils.compositeOver(recordBtn.buttonColor, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base)
            readonly property color recInk: comboInput.recording
                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, recBg, 5.0)
                : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, recBg, 5.0)

            onClicked: {
                if (comboInput.recording)
                    comboInput.stopRecording()
                else
                    comboInput.startRecording()
            }

            Rectangle {
                anchors.fill: parent
                radius: recordBtn.buttonEffectiveRadius
                color: "transparent"
                border.width: 1
                border.color: comboInput.recording
                    ? Appearance.colors.colPrimary
                    : (host ? host.colBorderSubtle : Appearance.colors.colOutlineVariant)
            }

            contentItem: Item {
                implicitWidth: recordRow.implicitWidth
                implicitHeight: recordRow.implicitHeight
                RowLayout {
                    id: recordRow
                    anchors.centerIn: parent
                    spacing: 5

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: comboInput.recording ? "radio_button_checked" : "keyboard"
                        iconSize: 14
                        color: recordBtn.recInk
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: comboInput.recording
                            ? Translation.tr("Press a key…")
                            : Translation.tr("Record key")
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.DemiBold
                        color: recordBtn.recInk
                    }
                }
            }
        }
    }

    MaterialTextField {
        id: comboField
        objectName: "keyComboTextField"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        placeholderText: Translation.tr("e.g. Mod+Shift+E or click Record key")
        enableSettingsSearch: false
        onActiveFocusChanged: {
            if (activeFocus && comboInput.recording)
                comboInput.stopRecording()
        }
    }

    Rectangle {
        id: conflictBar
        objectName: "keyComboConflictBar"
        visible: comboInput.conflict !== null
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: conflictRow.implicitHeight + 12
        radius: Appearance.rounding.small
        color: ColorUtils.transparentize(Appearance.colors.colError, 0.85)
        border.width: 1
        border.color: ColorUtils.transparentize(Appearance.colors.colError, 0.45)

        readonly property color conflictCompBg: ColorUtils.compositeOver(conflictBar.color, host ? host.colSurfaceL1 : Appearance.colors.colLayer1Base)

        RowLayout {
            id: conflictRow
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 10
                rightMargin: 8
            }
            spacing: 8

            MaterialSymbol {
                text: "warning"
                iconSize: 16
                color: ColorUtils.ensureReadable(Appearance.colors.colError, conflictBar.conflictCompBg, 5.0)
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: comboInput.conflict
                    ? (Translation.tr("Already bound to: ") + "\"" + comboInput.conflict.description + "\"")
                    : ""
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, conflictBar.conflictCompBg, 5.0)
                wrapMode: Text.WordWrap
            }

            RippleButton {
                id: showConflictBtn
                objectName: "showConflictBtn"
                implicitHeight: 26
                implicitWidth: showConflictLbl.implicitWidth + 16
                buttonRadius: Appearance.rounding.full
                colBackground: host ? host.colSurfaceL2 : Appearance.colors.colLayer2
                colBackgroundHover: host ? host.colSurfaceL2Hover : Appearance.colors.colLayer2Hover
                onClicked: {
                    if (host && comboInput.conflict)
                        host.jumpToConflict(comboInput.conflict.combo)
                }
                contentItem: StyledText {
                    id: showConflictLbl
                    text: Translation.tr("Show conflict")
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.DemiBold
                    color: ColorUtils.ensureReadable(
                        Appearance.colors.colOnLayer1,
                        ColorUtils.compositeOver(showConflictBtn.buttonColor, conflictBar.conflictCompBg),
                        5.0
                    )
                }
            }
        }
    }
}
