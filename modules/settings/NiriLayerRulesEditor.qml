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

    property var layerRules: []
    property bool busy: false

    signal saveLayerRuleRequested(var payload)
    signal toggleLayerRuleRequested(string fileRel, int ruleIndex)
    signal deleteLayerRuleRequested(string fileRel, int ruleIndex)

    property bool editorOpen: false
    property bool editingExisting: false
    property string pendingDeleteKey: ""
    property string editFile: ""
    property int editIndex: -1
    property bool editEnabled: true
    property var preservedExtraMatches: []
    property var preservedMatch0ExtraKeys: ({})
    property var preservedExcludes: []
    property var editExtraLines: []

    property string draftNamespace: ""
    property string draftAtStartup: "unset"
    property string draftComment: ""
    property string draftBackdrop: "unset"
    property string draftOpacity: ""
    property string draftRadius: ""
    property string draftBlockOut: ""
    property bool draftShadowOff: false

    readonly property var atStartupOptions: [
        { displayName: Translation.tr("Any time"), value: "unset" },
        { displayName: Translation.tr("At startup only"), value: "true" },
        { displayName: Translation.tr("After startup"), value: "false" }
    ]
    readonly property var backdropOptions: [
        { displayName: Translation.tr("Overview backdrop: Default"), value: "unset" },
        { displayName: Translation.tr("Place within backdrop"), value: "true" },
        { displayName: Translation.tr("Keep out of backdrop"), value: "false" }
    ]
    readonly property var blockOutOptions: [
        { displayName: Translation.tr("Visible in capture"), value: "" },
        { displayName: Translation.tr("Hide in screencast"), value: "screencast" },
        { displayName: Translation.tr("Hide in screen capture"), value: "screen-capture" }
    ]

    function isValidOpacity(raw: string): bool {
        const s = String(raw ?? "").trim()
        if (s.length === 0) return true
        const n = Number(s)
        return !isNaN(n) && isFinite(n) && n >= 0.0 && n <= 1.0
    }

    function isValidRadius(raw: string): bool {
        const s = String(raw ?? "").trim()
        if (s.length === 0) return true
        const n = Number(s)
        return !isNaN(n) && isFinite(n) && n >= 0.0
    }

    function syncFields(): void {
        if (lrCommentField.text !== root.draftComment)
            lrCommentField.text = root.draftComment
        if (lrNamespaceField.text !== root.draftNamespace)
            lrNamespaceField.text = root.draftNamespace
        if (lrOpacityField.text !== root.draftOpacity)
            lrOpacityField.text = root.draftOpacity
        if (lrRadiusField.text !== root.draftRadius)
            lrRadiusField.text = root.draftRadius
    }

    onDraftCommentChanged: if (!lrCommentField.activeFocus && lrCommentField.text !== root.draftComment) lrCommentField.text = root.draftComment
    onDraftNamespaceChanged: if (!lrNamespaceField.activeFocus && lrNamespaceField.text !== root.draftNamespace) lrNamespaceField.text = root.draftNamespace
    onDraftOpacityChanged: if (!lrOpacityField.activeFocus && lrOpacityField.text !== root.draftOpacity) lrOpacityField.text = root.draftOpacity
    onDraftRadiusChanged: if (!lrRadiusField.activeFocus && lrRadiusField.text !== root.draftRadius) lrRadiusField.text = root.draftRadius

    onLayerRulesChanged: root.pendingDeleteKey = ""

    function ensureEditorVisible(): void {
        if (!layerEditorCard || !layerEditorCard.visible)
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
        const pos = layerEditorCard.mapToItem(flick.contentItem, 0, 0)
        const formTop = pos.y
        const formHeight = Math.max(layerEditorCard.height, layerEditorCard.implicitHeight)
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

    function openNew(): void {
        root.pendingDeleteKey = ""
        root.editingExisting = false
        root.editFile = ""
        root.editIndex = -1
        root.editEnabled = true
        root.preservedExtraMatches = []
        root.preservedMatch0ExtraKeys = ({})
        root.preservedExcludes = []
        root.editExtraLines = []
        root.draftNamespace = ""
        root.draftAtStartup = "unset"
        root.draftComment = ""
        root.draftBackdrop = "unset"
        root.draftOpacity = ""
        root.draftRadius = ""
        root.draftBlockOut = ""
        root.draftShadowOff = false
        root.syncFields()
        root.editorOpen = true
        scrollToEditorTimer.restart()
    }

    function openEdit(rule): void {
        root.pendingDeleteKey = ""
        root.editingExisting = true
        root.editFile = String(rule.file ?? "")
        root.editIndex = Number(rule.index ?? -1)
        root.editEnabled = Boolean(rule.enabled ?? true)

        const matches = Array.isArray(rule.matches) ? rule.matches : []
        const m0 = matches.length > 0 && matches[0] ? matches[0] : ({})
        root.preservedExtraMatches = matches.length > 1 ? matches.slice(1) : []
        const m0Extra = {}
        for (const k in m0) {
            if (k !== "namespace" && k !== "at-startup")
                m0Extra[k] = m0[k]
        }
        root.preservedMatch0ExtraKeys = m0Extra
        root.preservedExcludes = Array.isArray(rule.excludes) ? rule.excludes : []
        root.editExtraLines = Array.isArray(rule.extra_lines) ? rule.extra_lines : []

        root.draftNamespace = String(m0["namespace"] ?? rule.namespace ?? "")
        root.draftAtStartup = String(m0["at-startup"] ?? rule.at_startup ?? "unset")
        if (root.draftAtStartup !== "true" && root.draftAtStartup !== "false")
            root.draftAtStartup = "unset"
        root.draftComment = String(rule.comment ?? "")
        root.draftBackdrop = String(rule.place_within_backdrop ?? "unset")
        root.draftOpacity = String(rule.opacity ?? "")
        root.draftRadius = String(rule.geometry_corner_radius ?? "")
        root.draftBlockOut = String(rule.block_out_from ?? "")
        root.draftShadowOff = Boolean(rule.shadow_off ?? false)
        root.syncFields()
        root.editorOpen = true
        scrollToEditorTimer.restart()
    }

    function hasValidDraft(): bool {
        const hasMatch = root.draftNamespace.trim().length > 0
            || root.draftAtStartup === "true"
            || root.draftAtStartup === "false"
            || Object.keys(root.preservedMatch0ExtraKeys ?? {}).length > 0
            || (root.preservedExtraMatches?.length ?? 0) > 0
        return hasMatch && root.isValidOpacity(root.draftOpacity) && root.isValidRadius(root.draftRadius)
    }

    function submitRule(): void {
        if (!root.hasValidDraft())
            return
        const m0 = Object.assign({}, root.preservedMatch0ExtraKeys ?? {})
        if (root.draftNamespace.trim().length > 0)
            m0["namespace"] = root.draftNamespace.trim()
        if (root.draftAtStartup === "true" || root.draftAtStartup === "false")
            m0["at-startup"] = root.draftAtStartup
        const matches = []
        if (Object.keys(m0).length > 0)
            matches.push(m0)
        for (let i = 0; i < (root.preservedExtraMatches?.length ?? 0); ++i)
            matches.push(root.preservedExtraMatches[i])

        const payload = {
            enabled: root.editEnabled,
            comment: root.draftComment.trim(),
            namespace: root.draftNamespace.trim(),
            at_startup: root.draftAtStartup,
            matches: matches,
            excludes: root.preservedExcludes ?? [],
            place_within_backdrop: root.draftBackdrop,
            opacity: root.draftOpacity.trim(),
            geometry_corner_radius: root.draftRadius.trim(),
            block_out_from: root.draftBlockOut,
            shadow_off: root.draftShadowOff,
            extra_lines: root.editExtraLines
        }
        if (root.editingExisting) {
            payload.file = root.editFile
            payload.index = root.editIndex
        }
        root.saveLayerRuleRequested(payload)
        root.editorOpen = false
    }

    function ruleSummary(rule): string {
        const parts = []
        if (String(rule.place_within_backdrop ?? "unset") === "true")
            parts.push(Translation.tr("Overview backdrop"))
        if (String(rule.opacity ?? "").length > 0)
            parts.push(Translation.tr("Opacity %1").arg(rule.opacity))
        if (String(rule.geometry_corner_radius ?? "").length > 0)
            parts.push(Translation.tr("Radius %1 px").arg(rule.geometry_corner_radius))
        if (String(rule.block_out_from ?? "").length > 0)
            parts.push(Translation.tr("Block: %1").arg(rule.block_out_from))
        if (rule.shadow_off)
            parts.push(Translation.tr("No shadow"))
        const extraMatches = Math.max(0, (rule.matches?.length ?? 0) - 1)
        if (extraMatches > 0)
            parts.push(Translation.tr("+%1 match").arg(extraMatches))
        const extraCount = (rule.extra_lines?.length ?? 0)
        if (extraCount > 0)
            parts.push(Translation.tr("+%1 custom").arg(extraCount))
        return parts.length > 0 ? parts.join(" · ") : Translation.tr("Default layer behavior")
    }

    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: Translation.tr("Control layer-shell surfaces (wallpapers, panels, overlays) by namespace.")
            color: SettingsMaterialPreset.secondaryTextColor
            font.pixelSize: Appearance.font.pixelSize.smaller
            wrapMode: Text.WordWrap
        }

        RippleButton {
            implicitHeight: 32
            implicitWidth: addLayerRow.implicitWidth + 20
            buttonRadius: 8
            colBackground: root.editorOpen ? SettingsMaterialPreset.controlSurface : Appearance.colors.colPrimary
            colBackgroundHover: root.editorOpen ? SettingsMaterialPreset.controlSurfaceHover : Appearance.colors.colPrimaryHover
            onClicked: root.editorOpen ? (root.editorOpen = false) : root.openNew()
            contentItem: Item {
                Row {
                    id: addLayerRow
                    anchors.centerIn: parent
                    spacing: 6
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.editorOpen ? "close" : "add"
                        iconSize: 16
                        color: root.editorOpen ? SettingsMaterialPreset.textColor : Appearance.colors.colOnPrimary
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.editorOpen ? Translation.tr("Close") : Translation.tr("Add layer rule")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.DemiBold
                        color: root.editorOpen ? SettingsMaterialPreset.textColor : Appearance.colors.colOnPrimary
                    }
                }
            }
        }
    }

    // Inline editor
    Rectangle {
        id: layerEditorCard
        visible: root.editorOpen
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: layerFormCol.implicitHeight + 20
        radius: 10
        color: SettingsMaterialPreset.controlSurface
        border.width: 1
        border.color: Appearance.colors.colPrimary

        ColumnLayout {
            id: layerFormCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 10
            }
            spacing: 8

            MaterialTextField {
                id: lrCommentField
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: Translation.tr("Optional note")
                onTextEdited: root.draftComment = text
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 10
                rowSpacing: 8

                MaterialTextField {
                    id: lrNamespaceField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Layer namespace regex")
                    onTextEdited: root.draftNamespace = text
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.atStartupOptions
                    textRole: "displayName"
                    currentIndex: Math.max(0, root.atStartupOptions.findIndex(o => o.value === root.draftAtStartup))
                    onActivated: index => {
                        if (index >= 0 && index < root.atStartupOptions.length)
                            root.draftAtStartup = root.atStartupOptions[index].value
                    }
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.blockOutOptions
                    textRole: "displayName"
                    currentIndex: Math.max(0, root.blockOutOptions.findIndex(o => o.value === root.draftBlockOut))
                    onActivated: index => {
                        if (index >= 0 && index < root.blockOutOptions.length)
                            root.draftBlockOut = root.blockOutOptions[index].value
                    }
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.backdropOptions
                    textRole: "displayName"
                    currentIndex: Math.max(0, root.backdropOptions.findIndex(o => o.value === root.draftBackdrop))
                    onActivated: index => {
                        if (index >= 0 && index < root.backdropOptions.length)
                            root.draftBackdrop = root.backdropOptions[index].value
                    }
                }

                MaterialTextField {
                    id: lrOpacityField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Opacity (0.0–1.0)")
                    onTextEdited: root.draftOpacity = text
                }

                MaterialTextField {
                    id: lrRadiusField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Radius (px)")
                    onTextEdited: root.draftRadius = text
                }
            }

            StyledText {
                visible: (root.preservedExtraMatches?.length ?? 0) > 0
                    || (root.preservedExcludes?.length ?? 0) > 0
                    || (root.editExtraLines?.length ?? 0) > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("Preserving %1 extra match, %2 extra exclude, and %3 custom KDL directive(s).")
                    .arg(root.preservedExtraMatches?.length ?? 0)
                    .arg(root.preservedExcludes?.length ?? 0)
                    .arg(root.editExtraLines?.length ?? 0)
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colPrimary
                wrapMode: Text.WordWrap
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
                    buttonIcon: "shadow"
                    text: Translation.tr("Disable shadow")
                    autoToggle: false
                    checked: root.draftShadowOff
                    onToggledByUser: nextChecked => root.draftShadowOff = nextChecked
                }

                RippleButton {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    implicitHeight: 34
                    implicitWidth: saveLayerRow.implicitWidth + 24
                    buttonRadius: 8
                    enabled: !root.busy && root.hasValidDraft()
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    onClicked: root.submitRule()
                    contentItem: Item {
                        Row {
                            id: saveLayerRow
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "check"
                                iconSize: 16
                                color: Appearance.colors.colOnPrimary
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.editingExisting ? Translation.tr("Save changes") : Translation.tr("Save rule")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnPrimary
                            }
                        }
                    }
                }
            }
        }
    }

    // Existing layer rules list
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 6

        Repeater {
            model: root.layerRules ?? []

            delegate: Rectangle {
                id: lrCard
                required property var modelData
                required property int index
                readonly property string ruleFile: String(modelData.file ?? "")
                readonly property int ruleIndex: Number(modelData.index ?? 0)
                readonly property string rowKey: ruleFile + ":" + ruleIndex + ":" + index
                readonly property bool confirmDelete: root.pendingDeleteKey === rowKey
                readonly property bool isAlisBackdrop: String(modelData.namespace ?? "").indexOf("quickshell:") === 0

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: lrCol.implicitHeight + 14
                radius: 10
                color: SettingsMaterialPreset.controlSurface
                opacity: (Boolean(modelData.enabled ?? true) || confirmDelete) ? 1.0 : 0.62
                border.width: 1
                border.color: confirmDelete
                    ? Appearance.colors.colError
                    : ((root.editingExisting && root.editorOpen && root.editFile === ruleFile && root.editIndex === ruleIndex)
                        ? Appearance.colors.colPrimary
                        : SettingsMaterialPreset.controlBorderColor)

                ColumnLayout {
                    id: lrCol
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
                        id: lrRow
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 8

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "layers"
                            iconSize: 18
                            color: Boolean(lrCard.modelData.enabled ?? true) ? Appearance.colors.colPrimary : SettingsMaterialPreset.secondaryTextColor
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
                                    text: String(lrCard.modelData.namespace ?? "") || Translation.tr("All layers")
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.family: Appearance.font.family.monospace
                                    font.weight: Font.DemiBold
                                    color: SettingsMaterialPreset.textColor
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    visible: lrCard.isAlisBackdrop
                                    implicitWidth: shellTag.implicitWidth + 10
                                    implicitHeight: 18
                                    radius: 9
                                    color: SettingsMaterialPreset.pillSelectedColor
                                    StyledText {
                                        id: shellTag
                                        anchors.centerIn: parent
                                        text: Translation.tr("Alis")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: SettingsMaterialPreset.pillSelectedTextColor
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: root.ruleSummary(lrCard.modelData) + " · " + String(lrCard.modelData.file ?? "")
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
                                enabled: !root.busy
                                toggled: Boolean(lrCard.modelData.enabled ?? true)
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                                colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                                onClicked: root.toggleLayerRuleRequested(lrCard.ruleFile, lrCard.ruleIndex)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: Boolean(lrCard.modelData.enabled ?? true) ? "visibility" : "visibility_off"
                                    iconSize: 15
                                    color: Boolean(lrCard.modelData.enabled ?? true) ? SettingsMaterialPreset.pillSelectedTextColor : SettingsMaterialPreset.secondaryTextColor
                                }
                                StyledToolTip { text: Boolean(lrCard.modelData.enabled ?? true) ? Translation.tr("Disable rule") : Translation.tr("Enable rule") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.openEdit(lrCard.modelData)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "edit"
                                    iconSize: 15
                                    color: SettingsMaterialPreset.textColor
                                }
                                StyledToolTip { text: Translation.tr("Edit layer rule") }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 8
                                enabled: !root.busy
                                colBackground: lrCard.confirmDelete ? ColorUtils.transparentize(Appearance.colors.colError, 0.85) : SettingsMaterialPreset.cardColor
                                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.85)
                                onClicked: root.pendingDeleteKey = lrCard.confirmDelete ? "" : lrCard.rowKey
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "delete"
                                    iconSize: 15
                                    color: Appearance.colors.colError
                                }
                                StyledToolTip { text: Translation.tr("Delete layer rule") }
                            }
                        }
                    }

                    Loader {
                        id: confirmDeleteLoader
                        active: lrCard.confirmDelete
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
                                    text: lrCard.isAlisBackdrop
                                        ? Translation.tr("Remove Alis shell backdrop rule \"%1\"? Shell overview and wallpaper layers depend on this rule.").arg(String(lrCard.modelData.namespace ?? "") || Translation.tr("All layers"))
                                        : Translation.tr("Remove layer rule \"%1\"?").arg(String(lrCard.modelData.namespace ?? "") || Translation.tr("All layers"))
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
                                        const f = lrCard.ruleFile
                                        const idx = lrCard.ruleIndex
                                        root.pendingDeleteKey = ""
                                        if (root.editingExisting && root.editFile === f && root.editIndex === idx)
                                            root.editorOpen = false
                                        root.deleteLayerRuleRequested(f, idx)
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
}
