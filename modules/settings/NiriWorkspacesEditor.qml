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

    property var workspaces: []
    property var outputNames: []
    property bool busy: false

    signal saveWorkspaceRequested(var payload)
    signal deleteWorkspaceRequested(string fileRel, int wsIndex)
    signal moveWorkspaceRequested(string fileRel, int wsIndex, int delta)

    property bool editingExisting: false
    property bool _pendingSave: false
    property bool _syncingForm: false
    property string saveError: ""
    property string pendingDeleteKey: ""
    property string editFile: ""
    property int editIndex: -1
    property var editExtraLines: []
    property string draftName: ""
    property string draftOutput: ""

    readonly property var outputChoices: {
        const list = [{ displayName: Translation.tr("Any monitor"), value: "" }]
        const outs = root.outputNames ?? []
        for (let i = 0; i < outs.length; i++) {
            const name = String(outs[i] ?? "").trim()
            if (name.length > 0)
                list.push({ displayName: name, value: name })
        }
        if (root.draftOutput.length > 0 && !list.some(o => o.value === root.draftOutput))
            list.push({ displayName: root.draftOutput, value: root.draftOutput })
        return list
    }

    function fileMaxIndex(fileRel: string): int {
        let maxIdx = -1
        const list = root.workspaces ?? []
        for (let i = 0; i < list.length; ++i) {
            if (String(list[i]?.file ?? "") === fileRel)
                maxIdx = Math.max(maxIdx, Number(list[i]?.index ?? -1))
        }
        return maxIdx
    }

    function syncFields(): void {
        root._syncingForm = true
        if (wsNameField.text !== root.draftName)
            wsNameField.text = root.draftName
        root._syncingForm = false
    }

    onDraftNameChanged: {
        if (!wsNameField.activeFocus)
            root.syncFields()
    }

    onWorkspacesChanged: {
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
        root.saveError = String(message || Translation.tr("Failed to save workspace."))
    }

    function ensureEditorVisible(): void {
        if (!wsEditorCard || !wsEditorCard.visible)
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
        const pos = wsEditorCard.mapToItem(flick.contentItem, 0, 0)
        const formTop = pos.y
        const formHeight = Math.max(wsEditorCard.height, wsEditorCard.implicitHeight)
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
        root.editIndex = -1
        root.editExtraLines = []
        root.draftName = ""
        root.draftOutput = ""
        root.syncFields()
    }

    function beginEdit(ws): void {
        root.pendingDeleteKey = ""
        root._pendingSave = false
        root.saveError = ""
        root.editingExisting = true
        root.editFile = String(ws.file ?? "")
        root.editIndex = Number(ws.index ?? -1)
        const rawLines = ws.extra_lines
        const cleanLines = []
        if (rawLines && typeof rawLines !== "string" && typeof rawLines.length === "number") {
            for (let i = 0; i < rawLines.length; ++i)
                cleanLines.push(String(rawLines[i]))
        }
        root.editExtraLines = cleanLines
        root.draftName = String(ws.name ?? "")
        root.draftOutput = String(ws.open_on_output ?? "")
        root.syncFields()
        scrollToEditorTimer.restart()
    }

    function submitDraft(): void {
        const trimmed = root.draftName.trim()
        if (trimmed.length === 0 || root._pendingSave)
            return
        const payload = {
            name: trimmed,
            open_on_output: root.draftOutput,
            extra_lines: root.editExtraLines
        }
        if (root.editingExisting) {
            payload.file = root.editFile
            payload.index = root.editIndex
        }
        root._pendingSave = true
        root.saveError = ""
        root.saveWorkspaceRequested(payload)
    }

    StyledText {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: Translation.tr("Sticky named workspaces kept alive even when empty. Window rules can open apps directly on these workspaces.")
        color: SettingsMaterialPreset.secondaryTextColor
        font.pixelSize: Appearance.font.pixelSize.smaller
        wrapMode: Text.WordWrap
    }

    // Existing workspaces list
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 6
        visible: (root.workspaces?.length ?? 0) > 0

        Repeater {
            model: root.workspaces ?? []

            delegate: Rectangle {
                id: wsRow
                required property var modelData
                required property int index
                readonly property string wsFile: String(modelData.file ?? "")
                readonly property int wsIndex: Number(modelData.index ?? 0)
                readonly property int maxFileIndex: root.fileMaxIndex(wsFile)
                readonly property string rowKey: wsFile + ":" + wsIndex + ":" + index
                readonly property bool confirmDelete: root.pendingDeleteKey === rowKey

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: wsRowCol.implicitHeight + 14
                radius: 10
                color: confirmDelete
                    ? ColorUtils.transparentize(Appearance.colors.colError, 0.88)
                    : ((root.editingExisting && root.editFile === wsFile && root.editIndex === wsIndex)
                        ? SettingsMaterialPreset.accentTint
                        : SettingsMaterialPreset.controlSurface)
                border.width: 0

                ColumnLayout {
                    id: wsRowCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        topMargin: 7
                        leftMargin: 10
                        rightMargin: 8
                    }
                    spacing: 8

                    RowLayout {
                        id: wsRowLayout
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 8

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "workspaces"
                            iconSize: 18
                            color: Appearance.colors.colPrimary
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 6

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: String(wsRow.modelData.name ?? "")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: SettingsMaterialPreset.textColor
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    visible: String(wsRow.modelData.open_on_output ?? "").length > 0
                                    implicitWidth: outBadgeText.implicitWidth + 12
                                    implicitHeight: 20
                                    radius: 10
                                    color: SettingsMaterialPreset.pillSelectedColor

                                    StyledText {
                                        id: outBadgeText
                                        anchors.centerIn: parent
                                        text: String(wsRow.modelData.open_on_output ?? "")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.Medium
                                        color: SettingsMaterialPreset.pillSelectedTextColor
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: wsRow.wsFile
                                font.pixelSize: Appearance.font.pixelSize.smallest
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
                                enabled: !root.busy && wsRow.wsIndex > 0
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.moveWorkspaceRequested(wsRow.wsFile, wsRow.wsIndex, -1)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "arrow_upward"
                                    iconSize: 15
                                    color: SettingsMaterialPreset.textColor
                                }
                                StyledToolTip { text: Translation.tr("Move up") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy && wsRow.wsIndex < wsRow.maxFileIndex
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.moveWorkspaceRequested(wsRow.wsFile, wsRow.wsIndex, 1)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "arrow_downward"
                                    iconSize: 15
                                    color: SettingsMaterialPreset.textColor
                                }
                                StyledToolTip { text: Translation.tr("Move down") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.beginEdit(wsRow.modelData)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "edit"
                                    iconSize: 15
                                    color: SettingsMaterialPreset.textColor
                                }
                                StyledToolTip { text: Translation.tr("Edit workspace") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                colBackground: wsRow.confirmDelete ? ColorUtils.transparentize(Appearance.colors.colError, 0.85) : SettingsMaterialPreset.cardColor
                                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.85)
                                onClicked: root.pendingDeleteKey = wsRow.confirmDelete ? "" : wsRow.rowKey
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "delete"
                                    iconSize: 15
                                    color: Appearance.colors.colError
                                }
                                StyledToolTip { text: Translation.tr("Delete workspace") }
                            }
                        }
                    }

                    Loader {
                        id: confirmDeleteLoader
                        active: wsRow.confirmDelete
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
                                    text: Translation.tr("Remove workspace \"%1\"?").arg(String(wsRow.modelData.name ?? ""))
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
                                        const f = wsRow.wsFile
                                        const idx = wsRow.wsIndex
                                        root.pendingDeleteKey = ""
                                        if (root.editingExisting && root.editFile === f && root.editIndex === idx)
                                            root.resetDraft()
                                        root.deleteWorkspaceRequested(f, idx)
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

    StyledText {
        visible: (root.workspaces?.length ?? 0) === 0
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        text: Translation.tr("No named workspaces configured yet.")
        color: SettingsMaterialPreset.secondaryTextColor
        font.pixelSize: Appearance.font.pixelSize.smaller
        wrapMode: Text.WordWrap
    }

    // Add / Edit workspace bar
    Rectangle {
        id: wsEditorCard
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: wsFormCol.implicitHeight + 16
        radius: 10
        color: root.editingExisting ? SettingsMaterialPreset.accentTint : SettingsMaterialPreset.controlSurface
        border.width: 0

        ColumnLayout {
            id: wsFormCol
            anchors {
                left: parent.left
                right: parent.right
                verticalCenter: parent.verticalCenter
                leftMargin: 10
                rightMargin: 10
            }
            spacing: 8

            GridLayout {
                id: wsFormGrid
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 540 * Appearance.fontSizeScale ? 3 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 8
                rowSpacing: 8

                MaterialTextField {
                    id: wsNameField
                    objectName: "wsNameField"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Workspace name")
                    onTextEdited: {
                        root.saveError = ""
                        root.draftName = text
                    }
                    onTextChanged: {
                        if (!root._syncingForm && root.draftName !== text) {
                            root.saveError = ""
                            root.draftName = text
                        }
                    }
                    onAccepted: root.submitDraft()
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.outputChoices
                    textRole: "displayName"
                    currentIndex: {
                        const idx = root.outputChoices.findIndex(o => o.value === root.draftOutput)
                        return idx >= 0 ? idx : 0
                    }
                    onActivated: index => {
                        if (index >= 0 && index < root.outputChoices.length) {
                            root.saveError = ""
                            root.draftOutput = root.outputChoices[index].value
                        }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 6

                    RippleButton {
                        id: saveWsBtn
                        objectName: "wsSaveButton"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        implicitHeight: 34
                        buttonRadius: 8
                        enabled: !root.busy && !root._pendingSave && root.draftName.trim().length > 0
                        opacity: enabled ? 1.0 : 0.55
                        colBackground: Appearance.colors.colPrimary
                        colBackgroundHover: Appearance.colors.colPrimaryHover
                        onClicked: root.submitDraft()
                        contentItem: Item {
                            Row {
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.editingExisting ? "check" : "add"
                                    iconSize: 16
                                    color: saveWsBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.editingExisting ? Translation.tr("Update") : Translation.tr("Add workspace")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.DemiBold
                                    color: saveWsBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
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

            RowLayout {
                visible: root.saveError.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 6

                MaterialSymbol {
                    text: "error"
                    iconSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colError
                }

                StyledText {
                    objectName: "wsSaveErrorText"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.saveError
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colError
                    wrapMode: Text.WordWrap
                }
            }
        }
    }
}
