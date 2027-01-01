pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ColumnLayout {
    id: root
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: 10

    property var envVars: []
    property bool busy: false

    signal saveEnvRequested(var payload)
    signal toggleEnvRequested(string fileRel, int blockIndex, int lineIndex)
    signal deleteEnvRequested(string fileRel, int blockIndex, int lineIndex)

    property bool editingExisting: false
    property bool _pendingSave: false
    property bool _syncingForm: false
    property string saveError: ""
    property string pendingDeleteKey: ""
    property string editFile: ""
    property int editBlockIndex: -1
    property int editLineIndex: -1
    property bool editEnabled: true
    property string draftKey: ""
    property string draftValue: ""
    property bool draftUnset: false
    property string searchQuery: ""

    readonly property string draftValidationError: {
        const k = root.draftKey.trim()
        if (k.length === 0)
            return ""
        if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(k))
            return Translation.tr("Variable name must start with a letter or '_' and use only letters, digits, or '_'.")
        return ""
    }

    readonly property var filteredEnvVars: {
        const list = root.envVars ?? []
        const q = root.searchQuery.trim().toLowerCase()
        if (q.length === 0)
            return list
        const out = []
        for (let i = 0; i < list.length; ++i) {
            const e = list[i]
            const hay = `${e?.key ?? ""} ${e?.value ?? ""} ${e?.file ?? ""}`.toLowerCase()
            if (hay.indexOf(q) >= 0)
                out.push(e)
        }
        return out
    }

    function findExistingByKey(keyName: string): var {
        const list = root.envVars ?? []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i]?.key ?? "") === keyName)
                return list[i]
        }
        return null
    }

    readonly property var commonPresets: [
        { key: "QT_QPA_PLATFORM", value: "wayland" },
        { key: "ELECTRON_OZONE_PLATFORM_HINT", value: "auto" },
        { key: "MOZ_ENABLE_WAYLAND", value: "1" },
        { key: "SDL_VIDEODRIVER", value: "wayland" },
        { key: "OZONE_PLATFORM", value: "wayland" }
    ]

    function syncFields(): void {
        root._syncingForm = true
        if (envKeyField.text !== root.draftKey)
            envKeyField.text = root.draftKey
        if (envValField.text !== root.draftValue)
            envValField.text = root.draftValue
        root._syncingForm = false
    }

    onDraftKeyChanged: {
        if (!envKeyField.activeFocus && envKeyField.text !== root.draftKey)
            envKeyField.text = root.draftKey
    }
    onDraftValueChanged: {
        if (!envValField.activeFocus && envValField.text !== root.draftValue)
            envValField.text = root.draftValue
    }

    onEnvVarsChanged: {
        root.pendingDeleteKey = ""
        if (root._pendingSave)
            root.notifySaveSucceeded()
    }

    function notifySaveSucceeded(): void {
        root._pendingSave = false
        root.saveError = ""
        root.resetDraft()
    }

    function notifySaveFailed(message: string): void {
        root._pendingSave = false
        root.saveError = String(message || Translation.tr("Failed to save environment variable."))
    }

    function ensureEditorVisible(): void {
        if (!envEditorCard || !envEditorCard.visible)
            return
        let p = root.parent
        let flick = null
        while (p) {
            if (p.hasOwnProperty("contentY") && p.hasOwnProperty("contentHeight") && p.contentItem && p.interactive) {
                flick = p
                break
            }
            p = p.parent
        }
        if (!flick || flick.height <= 0 || flick.contentHeight <= flick.height)
            return
        const pos = envEditorCard.mapToItem(flick.contentItem, 0, 0)
        const formTop = pos.y
        const formHeight = Math.max(envEditorCard.height, envEditorCard.implicitHeight)
        const formBottom = formTop + formHeight
        const viewTop = flick.contentY
        const viewBottom = flick.contentY + flick.height
        if (formTop >= viewTop + 8 && formBottom <= viewBottom - 8)
            return
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        let targetY = viewTop
        if (formTop < viewTop + 8 || formHeight > flick.height - 24)
            targetY = formTop - 16
        else if (formBottom > viewBottom - 8)
            targetY = formBottom - flick.height + 16
        targetY = Math.max(0, Math.min(targetY, maxY))
        if (flick.hasOwnProperty("scrollTargetY"))
            flick.scrollTargetY = targetY
        flick.contentY = targetY
    }

    Timer {
        id: scrollToEditorTimer
        interval: 50
        repeat: false
        onTriggered: root.ensureEditorVisible()
    }

    function resetDraft(): void {
        root._pendingSave = false
        root.saveError = ""
        root.editingExisting = false
        root.editFile = ""
        root.editBlockIndex = -1
        root.editLineIndex = -1
        root.editEnabled = true
        root.draftKey = ""
        root.draftValue = ""
        root.draftUnset = false
        root.syncFields()
    }

    function beginEdit(entry): void {
        root.pendingDeleteKey = ""
        root._pendingSave = false
        root.saveError = ""
        root.editingExisting = true
        root.editFile = String(entry.file ?? "")
        root.editBlockIndex = Number(entry.block_index ?? -1)
        root.editLineIndex = Number(entry.line_index ?? -1)
        root.editEnabled = Boolean(entry.enabled ?? true)
        root.draftKey = String(entry.key ?? "")
        root.draftValue = String(entry.value ?? "")
        root.draftUnset = Boolean(entry.unset ?? false)
        root.syncFields()
        scrollToEditorTimer.restart()
    }

    function submitDraft(): void {
        const k = root.draftKey.trim()
        if (!/^[A-Za-z_][A-Za-z0-9_]*$/.test(k) || root._pendingSave)
            return
        const payload = {
            key: k,
            value: root.draftValue,
            unset: root.draftUnset,
            enabled: root.editEnabled
        }
        if (root.editingExisting) {
            payload.file = root.editFile
            payload.block_index = root.editBlockIndex
            payload.line_index = root.editLineIndex
        }
        root._pendingSave = true
        root.saveError = ""
        root.saveEnvRequested(payload)
    }

    StyledText {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: Translation.tr("Variables inherited by processes spawned by Niri. Toggle, edit, or add without editing KDL.")
        color: SettingsMaterialPreset.secondaryTextColor
        font.pixelSize: Appearance.font.pixelSize.smaller
        wrapMode: Text.WordWrap
    }

    MaterialTextField {
        id: envFilterField
        objectName: "niriEnvFilterField"
        visible: (root.envVars?.length ?? 0) > 6 || root.searchQuery.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        placeholderText: Translation.tr("Filter environment variables...")
        onTextEdited: root.searchQuery = text
    }

    // Existing env vars
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 5
        visible: (root.filteredEnvVars?.length ?? 0) > 0

        Repeater {
            model: root.filteredEnvVars

            delegate: Rectangle {
                id: envRow
                required property var modelData
                required property int index
                readonly property string envFile: String(modelData.file ?? "")
                readonly property int envBlockIndex: Number(modelData.block_index ?? 0)
                readonly property int envLineIndex: Number(modelData.line_index ?? 0)
                readonly property string rowKey: envFile + ":" + envBlockIndex + ":" + envLineIndex + ":" + index
                readonly property bool confirmDelete: root.pendingDeleteKey === rowKey

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: envRowCol.implicitHeight + 12
                radius: 9
                color: confirmDelete
                    ? ColorUtils.transparentize(Appearance.colors.colError, 0.88)
                    : ((root.editingExisting
                        && root.editFile === envFile
                        && root.editBlockIndex === Number(modelData.block_index ?? -1)
                        && root.editLineIndex === Number(modelData.line_index ?? -1))
                        ? SettingsMaterialPreset.accentTint
                        : SettingsMaterialPreset.controlSurface)
                opacity: (Boolean(modelData.enabled ?? true) || confirmDelete) ? 1.0 : 0.58
                border.width: 0

                ColumnLayout {
                    id: envRowCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        topMargin: 6
                        leftMargin: 10
                        rightMargin: 8
                    }
                    spacing: 8

                    RowLayout {
                        id: envRowLayout
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 1

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: String(envRow.modelData.key ?? "")
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.family: Appearance.font.family.monospace
                                font.weight: Font.DemiBold
                                color: SettingsMaterialPreset.textColor
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: (envRow.modelData.unset ? "null (" + Translation.tr("unset") + ")" : String(envRow.modelData.value ?? ""))
                                    + "  ·  " + envRow.envFile
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.family: Appearance.font.family.monospace
                                color: SettingsMaterialPreset.secondaryTextColor
                                elide: Text.ElideRight
                            }
                        }

                        Row {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 4

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                toggled: Boolean(envRow.modelData.enabled ?? true)
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                                colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                                onClicked: root.toggleEnvRequested(envRow.envFile, envRow.envBlockIndex, envRow.envLineIndex)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: Boolean(envRow.modelData.enabled ?? true) ? "toggle_on" : "toggle_off"
                                    iconSize: 16
                                    color: Boolean(envRow.modelData.enabled ?? true) ? SettingsMaterialPreset.pillSelectedTextColor : SettingsMaterialPreset.secondaryTextColor
                                }
                                StyledToolTip { text: Boolean(envRow.modelData.enabled ?? true) ? Translation.tr("Disable variable") : Translation.tr("Enable variable") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.beginEdit(envRow.modelData)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "edit"
                                    iconSize: 15
                                    color: SettingsMaterialPreset.textColor
                                }
                                StyledToolTip { text: Translation.tr("Edit variable") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                colBackground: envRow.confirmDelete ? ColorUtils.transparentize(Appearance.colors.colError, 0.85) : SettingsMaterialPreset.cardColor
                                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.85)
                                onClicked: root.pendingDeleteKey = envRow.confirmDelete ? "" : envRow.rowKey
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "delete"
                                    iconSize: 15
                                    color: Appearance.colors.colError
                                }
                                StyledToolTip { text: Translation.tr("Delete variable") }
                            }
                        }
                    }

                    Loader {
                        id: confirmDeleteLoader
                        active: envRow.confirmDelete
                        visible: active
                        Layout.fillWidth: true

                        sourceComponent: Component {
                            RowLayout {
                                spacing: 8

                                MaterialSymbol {
                                    text: "warning"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colError
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Translation.tr("Remove environment variable %1?").arg(String(envRow.modelData.key ?? ""))
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnLayer1
                                    wrapMode: Text.WordWrap
                                }

                                DialogButton {
                                    implicitHeight: 30
                                    buttonText: Translation.tr("Remove")
                                    colEnabled: Appearance.colors.colError
                                    enabled: !root.busy
                                    onClicked: {
                                        const f = envRow.envFile
                                        const bIdx = envRow.envBlockIndex
                                        const lIdx = envRow.envLineIndex
                                        root.pendingDeleteKey = ""
                                        if (root.editingExisting && root.editFile === f && root.editBlockIndex === bIdx && root.editLineIndex === lIdx)
                                            root.resetDraft()
                                        root.deleteEnvRequested(f, bIdx, lIdx)
                                    }
                                }

                                DialogButton {
                                    implicitHeight: 30
                                    buttonText: Translation.tr("Cancel")
                                    onClicked: root.pendingDeleteKey = ""
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Quick preset chips
    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 6

        Repeater {
            model: root.commonPresets
            delegate: RippleButton {
                id: presetChip
                required property var modelData
                readonly property var existingEntry: root.findExistingByKey(presetChip.modelData.key)
                readonly property bool alreadySet: existingEntry !== null
                implicitHeight: 26
                implicitWidth: presetChipLabel.implicitWidth + 16
                buttonRadius: 13
                opacity: alreadySet ? 0.88 : 1.0
                colBackground: SettingsMaterialPreset.controlSurface
                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                onClicked: {
                    if (presetChip.existingEntry) {
                        root.beginEdit(presetChip.existingEntry)
                    } else {
                        root.resetDraft()
                        root.draftKey = presetChip.modelData.key
                        root.draftValue = presetChip.modelData.value
                        root.draftUnset = false
                        root.syncFields()
                    }
                }
                contentItem: StyledText {
                    id: presetChipLabel
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: (presetChip.alreadySet ? "✓ " : "+ ") + presetChip.modelData.key
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.family: Appearance.font.family.monospace
                    color: presetChip.alreadySet ? Appearance.colors.colPrimary : SettingsMaterialPreset.textColor
                }
            }
        }
    }

    // Add / Edit form
    Rectangle {
        id: envEditorCard
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: envFormCol.implicitHeight + 16
        radius: 10
        color: root.editingExisting ? SettingsMaterialPreset.accentTint : SettingsMaterialPreset.controlSurface
        border.width: 0

        ColumnLayout {
            id: envFormCol
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 10
                rightMargin: 10
            }
            spacing: 8

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 8
                rowSpacing: 8

                MaterialTextField {
                    id: envKeyField
                    objectName: "envKeyField"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Variable name")
                    font.family: Appearance.font.family.monospace
                    onTextEdited: {
                        root.saveError = ""
                        root.draftKey = text
                    }
                    onTextChanged: {
                        if (!root._syncingForm && root.draftKey !== text) {
                            root.saveError = ""
                            root.draftKey = text
                        }
                    }
                    onAccepted: root.submitDraft()
                }

                MaterialTextField {
                    id: envValField
                    objectName: "envValField"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    enabled: !root.draftUnset
                    placeholderText: root.draftUnset ? Translation.tr("Unset (null)") : Translation.tr("Value")
                    font.family: Appearance.font.family.monospace
                    onTextEdited: {
                        root.saveError = ""
                        root.draftValue = text
                    }
                    onTextChanged: {
                        if (!root._syncingForm && root.draftValue !== text) {
                            root.saveError = ""
                            root.draftValue = text
                        }
                    }
                    onAccepted: root.submitDraft()
                }
            }

            RowLayout {
                visible: root.saveError.length > 0 || root.draftValidationError.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 6

                MaterialSymbol {
                    text: "error"
                    iconSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colError
                }

                StyledText {
                    objectName: "envSaveErrorText"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.saveError.length > 0 ? root.saveError : root.draftValidationError
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colError
                    wrapMode: Text.WordWrap
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 420 * Appearance.fontSizeScale ? 2 : 1
                columnSpacing: 8
                rowSpacing: 6

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "block"
                    text: Translation.tr("Unset variable (null)")
                    autoToggle: false
                    checked: root.draftUnset
                    onToggledByUser: nextChecked => {
                        root.saveError = ""
                        root.draftUnset = nextChecked
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: 6

                    RippleButton {
                        id: saveEnvBtn
                        objectName: "envSaveButton"
                        implicitHeight: 34
                        implicitWidth: saveEnvRow.implicitWidth + 22
                        buttonRadius: 8
                        enabled: !root.busy && !root._pendingSave && /^[A-Za-z_][A-Za-z0-9_]*$/.test(root.draftKey.trim())
                        opacity: enabled ? 1.0 : 0.55
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        onClicked: root.submitDraft()
                        contentItem: Item {
                            Row {
                                id: saveEnvRow
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.editingExisting ? "check" : "add"
                                    iconSize: 16
                                    color: saveEnvBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.editingExisting ? Translation.tr("Update") : Translation.tr("Add variable")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.DemiBold
                                    color: saveEnvBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                                }
                            }
                        }
                    }

                    RippleButton {
                        visible: root.editingExisting
                        implicitWidth: 34
                        implicitHeight: 34
                        buttonRadius: 8
                        colBackground: SettingsMaterialPreset.cardColor
                        colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                        onClicked: root.resetDraft()
                        contentItem: MaterialSymbol {
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "close"
                            iconSize: 16
                            color: SettingsMaterialPreset.textColor
                        }
                        StyledToolTip { text: Translation.tr("Cancel") }
                    }
                }
            }
        }
    }
}
