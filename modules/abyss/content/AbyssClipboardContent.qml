pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks

FocusScope {
    id: root
    property string outputName: ""
    property bool confirmClear: false
    property string filterKind: "all" // "all", "text", "image", "pinned"
    property int selectedIndex: 0
    readonly property bool isImageGallery: root.filterKind === "image"
    focus: true
    signal closeRequested()
    readonly property var rows: {
        const query = search.text.toLowerCase()
        const pins = Cliphist.pinned.map(text => ({pin:true, image:false, value:text, preview:Cliphist.pinPreview(text)}))
        const history = Cliphist.entries.map(entry => ({
            pin: false,
            image: Cliphist.entryIsImage(entry),
            value: entry,
            preview: String(entry).slice(String(entry).indexOf("\t")+1)
        }))
        return pins.concat(history).filter(row => {
            if (root.filterKind === "pinned" && !row.pin) return false
            if (root.filterKind === "image" && !row.image) return false
            if (root.filterKind === "text" && row.image) return false
            return row.preview.toLowerCase().includes(query)
        })
    }
    onRowsChanged: if (root.selectedIndex >= root.rows.length) root.selectedIndex = Math.max(0, root.rows.length - 1)
    function imageFormatLabel(entry): string {
        const mime = Cliphist.entryImageMime(entry)
        if (!mime) return Translation.tr("Image")
        const sub = mime.slice(mime.indexOf("/") + 1).toUpperCase()
        return sub === "JPEG" ? "JPG" : sub
    }
    function copyRow(row, forcePaste = false): void {
        if (!row) return
        const autoPaste = forcePaste || Boolean(Config.options?.clipboard?.autoPaste ?? false)
        if (row.pin) {
            if (autoPaste) Cliphist.pasteText(row.value)
            else Quickshell.clipboardText = row.value
        } else {
            if (autoPaste) Cliphist.paste(row.value)
            else Cliphist.copy(row.value)
        }
        closeRequested()
    }
    function togglePinRow(row): void {
        if (!row) return
        if (row.pin) {
            Cliphist.unpin(row.value)
        } else if (Cliphist.isPinnable(row.value)) {
            const pinnedText = Cliphist.pinnedTextFor(row.value)
            if (pinnedText.length) Cliphist.unpin(pinnedText)
            else Cliphist.pinEntry(row.value)
        }
    }
    function moveSelection(delta: int): void {
        if (root.rows.length <= 0) return
        root.selectedIndex = Math.max(0, Math.min(root.rows.length - 1, root.selectedIndex + delta))
        if (root.isImageGallery) {
            imageGrid.positionViewAtIndex(root.selectedIndex, GridView.Contain)
        } else {
            list.positionViewAtIndex(root.selectedIndex, ListView.Contain)
        }
    }
    function focusPrimarySurface(): void {
        search.focus = false
        root.forceActiveFocus()
    }
    Component.onCompleted: if (GlobalStates.clipboardOpen) {
        Cliphist.refresh()
        Qt.callLater(() => {
            if (typeof root !== "undefined" && root && GlobalStates.clipboardOpen)
                root.focusPrimarySurface()
        })
    }
    Connections {
        target: GlobalStates
        function onClipboardOpenChanged(): void {
            if (GlobalStates.clipboardOpen) {
                Cliphist.refresh()
                Qt.callLater(() => {
                    if (typeof root !== "undefined" && root && GlobalStates.clipboardOpen)
                        root.focusPrimarySurface()
                })
            }
        }
    }
    function handleEscape(): bool {
        if (root.confirmClear) {
            root.confirmClear = false
            return true
        }
        if (search.text.length > 0 || search.activeFocus) {
            if (search.text.length > 0)
                search.text = ""
            search.focus = false
            root.forceActiveFocus()
            return true
        }
        return false
    }
    Keys.onPressed: event => {
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_F) {
            search.forceActiveFocus()
            search.selectAll()
            event.accepted = true
        } else if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_P) {
            root.togglePinRow(root.rows[root.selectedIndex])
            event.accepted = true
        } else if (event.key === Qt.Key_Escape) {
            if (!root.handleEscape()) {
                root.closeRequested()
            }
            event.accepted = true
        } else if (!search.activeFocus && !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))) {
            if (root.isImageGallery) {
                if (event.key === Qt.Key_Right || event.key === Qt.Key_L) {
                    root.moveSelection(1)
                    event.accepted = true
                } else if (event.key === Qt.Key_Left || event.key === Qt.Key_H) {
                    root.moveSelection(-1)
                    event.accepted = true
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_J) {
                    root.moveSelection(imageGrid.columns)
                    event.accepted = true
                } else if (event.key === Qt.Key_Up || event.key === Qt.Key_K) {
                    root.moveSelection(-imageGrid.columns)
                    event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.copyRow(root.rows[root.selectedIndex], Boolean(event.modifiers & Qt.ShiftModifier))
                    event.accepted = true
                }
            } else {
                if (event.key === Qt.Key_J || event.key === Qt.Key_L || event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
                    root.moveSelection(1)
                    event.accepted = true
                } else if (event.key === Qt.Key_K || event.key === Qt.Key_H || event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
                    root.moveSelection(-1)
                    event.accepted = true
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    root.copyRow(root.rows[root.selectedIndex], Boolean(event.modifiers & Qt.ShiftModifier))
                    event.accepted = true
                }
            }
        }
    }
    ColumnLayout {
        anchors.fill: parent
        spacing: AbyssStyle.sectionSpacing/2
        RowLayout {
            AbyssLabel { text: "Clipboard"; font.bold: true; Layout.fillWidth: true }
            AbyssButton {
                objectName: "abyssClipboardClear"
                glyph: root.confirmClear ? "check" : "delete_sweep"
                description: root.confirmClear ? "Confirm clear" : "Clear history"
                enabled: Cliphist.entries.length > 0
                onClicked: { if (root.confirmClear) { Cliphist.wipe(); root.confirmClear = false } else root.confirmClear = true }
            }
            AbyssButton { glyph: "close"; description: "Close clipboard"; onClicked: root.closeRequested() }
        }
        AbyssSearchField {
            id: search
            Layout.fillWidth: true
            placeholderText: "Search history and pins (Ctrl+F)"
            onTextChanged: { root.selectedIndex = 0; root.confirmClear = false }
            onAccepted: root.copyRow(root.rows[root.selectedIndex])
            Keys.onDownPressed: root.moveSelection(root.isImageGallery ? imageGrid.columns : 1)
            Keys.onUpPressed: root.moveSelection(root.isImageGallery ? -imageGrid.columns : -1)
            Keys.onEscapePressed: {
                if (search.text.length > 0) {
                    search.text = ""
                }
                search.focus = false
                root.forceActiveFocus()
            }
            Keys.onPressed: event => {
                if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_P) {
                    root.togglePinRow(root.rows[root.selectedIndex])
                    event.accepted = true
                }
            }
        }
        RowLayout {
            Layout.fillWidth: true
            spacing: 4
            Repeater {
                model: [
                    { key: "all", glyph: "apps", label: Translation.tr("All") },
                    { key: "text", glyph: "text_fields", label: Translation.tr("Text") },
                    { key: "image", glyph: "image", label: Translation.tr("Images") },
                    { key: "pinned", glyph: "keep", label: Translation.tr("Pinned") }
                ]
                delegate: AbyssButton {
                    required property var modelData
                    objectName: "abyssClipboardFilter_" + modelData.key
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    glyph: modelData.glyph
                    description: modelData.label
                    checked: root.filterKind === modelData.key
                    onClicked: {
                        root.filterKind = modelData.key
                        root.selectedIndex = 0
                    }
                }
            }
        }
        ListView {
            id: list
            visible: !root.isImageGallery
            Layout.fillWidth: true; Layout.fillHeight: true
            clip: true
            model: root.isImageGallery ? [] : root.rows
            currentIndex: root.selectedIndex
            spacing: 6
            delegate: Item {
                id: row
                objectName: "abyssClipboardRow"
                required property var modelData
                required property int index
                readonly property bool imageEntry: !modelData.pin && Cliphist.entryIsImage(modelData.value)
                readonly property bool isSelected: row.index === root.selectedIndex
                readonly property bool hasPinAction: row.modelData.pin || Cliphist.isPinnable(row.modelData.value)
                readonly property bool hasDeleteAction: !row.modelData.pin
                readonly property bool hasAnyAction: row.hasPinAction || row.hasDeleteAction
                readonly property int actionButtonSize: 36
                readonly property int actionSpacing: 6
                readonly property int actionCount: (row.hasPinAction ? 1 : 0) + (row.hasDeleteAction ? 1 : 0)
                readonly property real actionsFullWidth: row.actionCount > 0
                    ? (row.actionSpacing + row.actionCount * row.actionButtonSize + Math.max(0, row.actionCount - 1) * row.actionSpacing)
                    : 0
                readonly property bool rowHovered: rowHoverHandler.hovered
                    || (row.imageEntry ? imageMouse.containsMouse : textMouse.containsMouse)
                    || pinButton.hovered
                    || deleteButton.hovered
                readonly property bool actionsFocused: pinButton.activeFocus || deleteButton.activeFocus
                readonly property bool actionsExpanded: row.hasAnyAction
                    && (row.rowHovered || row.isSelected || row.actionsFocused)
                property real actionReveal: row.actionsExpanded ? 1.0 : 0.0
                Behavior on actionReveal {
                    enabled: AbyssStyle.motionEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                    NumberAnimation {
                        duration: AbyssStyle.motionNormal
                        easing.type: Easing.OutCubic
                    }
                }
                readonly property real revealedActionsWidth: AbyssRenderPolicy.fadeOnlyAnimations
                    ? (row.actionsExpanded ? row.actionsFullWidth : 0)
                    : Math.round(row.actionsFullWidth * row.actionReveal)
                readonly property real stableCardWidth: Math.max(120, width - row.actionsFullWidth)

                width: list.width
                height: row.imageEntry ? imageCard.implicitHeight : textCard.implicitHeight

                HoverHandler {
                    id: rowHoverHandler
                }

                Rectangle {
                    id: imageCard
                    objectName: "abyssClipboardImageCard"
                    visible: row.imageEntry
                    x: 0
                    y: 0
                    z: 2
                    width: Math.max(0, row.width - row.revealedActionsWidth)
                    implicitHeight: visible ? Math.max(64, abyssClipboardImageItem.implicitHeight + 16) : 0
                    height: implicitHeight
                    radius: 12
                    color: imageMouse.pressed
                        ? Qt.alpha(AbyssStyle.accent, 0.14)
                        : imageMouse.containsMouse
                            ? Qt.alpha(AbyssStyle.accent, 0.06)
                            : "transparent"
                    border.width: row.isSelected ? 1.5 : 1
                    border.color: row.isSelected
                        ? AbyssStyle.accent
                        : imageMouse.containsMouse
                            ? Qt.alpha(AbyssStyle.accent, 0.35)
                            : Qt.alpha(AbyssStyle.accent, 0.15)
                    Behavior on color { enabled: AbyssStyle.motionEnabled; ColorAnimation { duration: AbyssStyle.motionFast } }
                    Behavior on border.color { enabled: AbyssStyle.motionEnabled; ColorAnimation { duration: AbyssStyle.motionFast } }
                    MouseArea {
                        id: imageMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.selectedIndex = row.index
                            root.copyRow(row.modelData)
                        }
                    }
                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 12
                        Item {
                            Layout.preferredWidth: abyssClipboardImageItem.width
                            Layout.preferredHeight: abyssClipboardImageItem.height
                            Layout.fillWidth: !imageMetaCol.visible
                            Layout.alignment: Qt.AlignVCenter | (imageMetaCol.visible ? Qt.AlignLeft : Qt.AlignHCenter)
                            CliphistImage {
                                id: abyssClipboardImageItem
                                objectName: "abyssClipboardImage"
                                visible: row.imageEntry
                                anchors.centerIn: parent
                                color: "transparent"
                                radius: 8
                                maxWidth: Math.max(120, Math.min(340, Math.round(row.stableCardWidth * 0.62)))
                                maxHeight: 132
                                width: visible ? Math.min(maxWidth, implicitWidth) : 0
                                height: visible ? Math.min(maxHeight, implicitHeight) : 0
                                entry: row.imageEntry ? row.modelData.value : ""
                            }
                            Rectangle {
                                anchors.fill: abyssClipboardImageItem
                                visible: abyssClipboardImageItem.width > 0 && abyssClipboardImageItem.height > 0
                                color: "transparent"
                                radius: 8
                                border.width: 1
                                border.color: Qt.alpha(AbyssStyle.accent, 0.16)
                            }
                        }
                        ColumnLayout {
                            id: imageMetaCol
                            visible: row.stableCardWidth - abyssClipboardImageItem.width >= 140
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 3
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 5
                                MaterialSymbol {
                                    text: "image"
                                    iconSize: 15
                                    color: row.isSelected
                                        ? AbyssStyle.accent
                                        : (Appearance.m3colors.darkmode ? AbyssStyle.textColorMuted : "#444444")
                                }
                                AbyssLabel {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    maximumLineCount: 1
                                    wrapMode: Text.NoWrap
                                    elide: Text.ElideRight
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: row.isSelected
                                        ? AbyssStyle.accent
                                        : (Appearance.m3colors.darkmode ? AbyssStyle.textColor : "#000000")
                                    text: root.imageFormatLabel(row.modelData.value)
                                }
                            }
                            AbyssLabel {
                                visible: abyssClipboardImageItem.naturalWidth > 0 && abyssClipboardImageItem.naturalHeight > 0
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                maximumLineCount: 1
                                wrapMode: Text.NoWrap
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.m3colors.darkmode ? AbyssStyle.textColorMuted : "#444444"
                                text: abyssClipboardImageItem.naturalWidth + " × " + abyssClipboardImageItem.naturalHeight
                            }
                            AbyssLabel {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                maximumLineCount: 1
                                wrapMode: Text.NoWrap
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: AbyssStyle.accent
                                text: Translation.tr("Click to copy")
                                opacity: (imageMouse.containsMouse || row.isSelected) ? 0.9 : 0.0
                                Behavior on opacity { enabled: AbyssStyle.motionEnabled; NumberAnimation { duration: AbyssStyle.motionFast } }
                            }
                        }
                    }
                }

                Rectangle {
                    id: textCard
                    objectName: "abyssClipboardTextCard"
                    visible: !row.imageEntry
                    x: 0
                    y: 0
                    z: 2
                    width: Math.max(0, row.width - row.revealedActionsWidth)
                    implicitHeight: visible ? Math.max(38, Math.round(38 * Appearance.fontSizeScale)) : 0
                    height: implicitHeight
                    radius: 12
                    color: textMouse.pressed
                        ? Qt.alpha(AbyssStyle.accent, 0.14)
                        : textMouse.containsMouse
                            ? Qt.alpha(AbyssStyle.accent, 0.06)
                            : "transparent"
                    border.width: row.isSelected ? 1.5 : 1
                    border.color: row.isSelected
                        ? AbyssStyle.accent
                        : textMouse.containsMouse
                            ? Qt.alpha(AbyssStyle.accent, 0.35)
                            : Qt.alpha(AbyssStyle.accent, 0.15)
                    Behavior on color { enabled: AbyssStyle.motionEnabled; ColorAnimation { duration: AbyssStyle.motionFast } }
                    Behavior on border.color { enabled: AbyssStyle.motionEnabled; ColorAnimation { duration: AbyssStyle.motionFast } }
                    Accessible.role: Accessible.Button
                    Accessible.name: row.modelData.preview

                    MouseArea {
                        id: textMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.selectedIndex = row.index
                            root.copyRow(row.modelData)
                        }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        anchors.rightMargin: 12
                        spacing: 8
                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: row.modelData.pin ? "keep" : "content_paste"
                            iconSize: 18
                            color: (row.isSelected || row.modelData.pin || textMouse.containsMouse)
                                ? AbyssStyle.accent
                                : (Appearance.m3colors.darkmode ? AbyssStyle.textColor : "#000000")
                        }
                        AbyssLabel {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            maximumLineCount: 1
                            wrapMode: Text.NoWrap
                            elide: Text.ElideRight
                            font.pixelSize: AbyssStyle.fontSize
                            color: row.isSelected
                                ? AbyssStyle.accent
                                : (Appearance.m3colors.darkmode ? AbyssStyle.textColor : "#000000")
                            text: row.modelData.preview
                        }
                    }
                }

                Item {
                    id: actionsClip
                    objectName: "abyssClipboardRowActions"
                    z: 1
                    x: row.width - width
                    y: 0
                    width: row.revealedActionsWidth
                    height: row.height
                    clip: true
                    visible: width > 0.5 || opacity > 0.01
                    opacity: AbyssRenderPolicy.fadeOnlyAnimations
                        ? (row.actionsExpanded ? 1.0 : 0.0)
                        : Math.min(1.0, row.actionReveal * 1.35)
                    Behavior on opacity {
                        enabled: AbyssStyle.motionEnabled && AbyssRenderPolicy.fadeOnlyAnimations
                        NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
                    }

                    Row {
                        id: actionsRow
                        x: row.actionSpacing
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: row.actionSpacing

                        AbyssButton {
                            id: pinButton
                            objectName: "abyssClipboardPinButton"
                            visible: row.hasPinAction
                            enabled: row.hasPinAction && row.actionsExpanded
                            implicitWidth: row.actionButtonSize
                            implicitHeight: row.actionButtonSize
                            glyph: row.modelData.pin ? "keep_off" : "keep"
                            description: row.modelData.pin ? "Unpin" : "Pin text"
                            onClicked: root.togglePinRow(row.modelData)
                        }

                        AbyssButton {
                            id: deleteButton
                            objectName: "abyssClipboardDeleteButton"
                            visible: row.hasDeleteAction
                            enabled: row.hasDeleteAction && row.actionsExpanded
                            implicitWidth: row.actionButtonSize
                            implicitHeight: row.actionButtonSize
                            glyph: "delete"
                            description: "Delete entry"
                            onClicked: Cliphist.deleteEntry(row.modelData.value)
                        }
                    }
                }
            }
        }
        GridView {
            id: imageGrid
            objectName: "abyssClipboardImageGrid"
            visible: root.isImageGallery
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            model: root.isImageGallery ? root.rows : []
            currentIndex: root.selectedIndex
            readonly property int columns: Math.max(1, Math.floor(Math.max(1, width) / 240))
            cellWidth: Math.floor(Math.max(1, width) / columns)
            cellHeight: 158
            delegate: Item {
                id: tileRoot
                required property var modelData
                required property int index
                width: imageGrid.cellWidth
                height: imageGrid.cellHeight
                Rectangle {
                    id: tileCard
                    objectName: "abyssClipboardImageTile"
                    readonly property bool tileActionsExpanded: tileHoverHandler.hovered
                        || tileMouse.containsMouse
                        || tileDeleteBtn.hovered
                        || tileRoot.index === root.selectedIndex
                        || tileDeleteBtn.activeFocus
                    property real tileActionReveal: tileActionsExpanded ? 1.0 : 0.0
                    Behavior on tileActionReveal {
                        enabled: AbyssStyle.motionEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                        NumberAnimation { duration: AbyssStyle.motionNormal; easing.type: Easing.OutCubic }
                    }
                    readonly property real revealedTileActionWidth: AbyssRenderPolicy.fadeOnlyAnimations
                        ? (tileActionsExpanded ? 26 : 0)
                        : Math.round(26 * tileActionReveal)
                    anchors.fill: parent
                    anchors.margins: 3
                    radius: 12
                    color: tileMouse.pressed
                        ? Qt.alpha(AbyssStyle.accent, 0.14)
                        : tileMouse.containsMouse
                            ? Qt.alpha(AbyssStyle.accent, 0.06)
                            : "transparent"
                    border.width: tileRoot.index === root.selectedIndex ? 1.5 : 1
                    border.color: tileRoot.index === root.selectedIndex
                        ? AbyssStyle.accent
                        : tileMouse.containsMouse
                            ? Qt.alpha(AbyssStyle.accent, 0.35)
                            : Qt.alpha(AbyssStyle.accent, 0.15)
                    Behavior on color { enabled: AbyssStyle.motionEnabled; ColorAnimation { duration: AbyssStyle.motionFast } }
                    Behavior on border.color { enabled: AbyssStyle.motionEnabled; ColorAnimation { duration: AbyssStyle.motionFast } }
                    HoverHandler {
                        id: tileHoverHandler
                    }
                    MouseArea {
                        id: tileMouse
                        anchors.fill: parent
                        z: 0
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.selectedIndex = tileRoot.index
                            root.copyRow(tileRoot.modelData)
                        }
                    }
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 8
                        spacing: 6
                        z: 1
                        Item {
                            id: tilePreviewArea
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            CliphistImage {
                                id: gridImageItem
                                objectName: "abyssClipboardImage"
                                anchors.centerIn: parent
                                color: "transparent"
                                radius: 8
                                maxWidth: Math.max(64, tilePreviewArea.width)
                                maxHeight: Math.max(48, tilePreviewArea.height)
                                width: Math.min(maxWidth, implicitWidth)
                                height: Math.min(maxHeight, implicitHeight)
                                entry: tileRoot.modelData.value
                            }
                            Rectangle {
                                anchors.fill: gridImageItem
                                visible: gridImageItem.width > 0 && gridImageItem.height > 0
                                color: "transparent"
                                radius: 8
                                border.width: 1
                                border.color: Qt.alpha(AbyssStyle.accent, 0.16)
                            }
                        }
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: tileActionsClip.width > 0 ? 4 : 0
                            AbyssLabel {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                maximumLineCount: 1
                                wrapMode: Text.NoWrap
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: tileRoot.index === root.selectedIndex
                                    ? AbyssStyle.accent
                                    : (Appearance.m3colors.darkmode ? AbyssStyle.textColorMuted : "#444444")
                                text: gridImageItem.naturalWidth > 0 && gridImageItem.naturalHeight > 0
                                    ? (root.imageFormatLabel(tileRoot.modelData.value) + " · " + gridImageItem.naturalWidth + "×" + gridImageItem.naturalHeight)
                                    : root.imageFormatLabel(tileRoot.modelData.value)
                            }
                            Item {
                                id: tileActionsClip
                                objectName: "abyssClipboardTileActions"
                                Layout.preferredWidth: tileCard.revealedTileActionWidth
                                Layout.preferredHeight: 26
                                clip: true
                                visible: Layout.preferredWidth > 0.5 || opacity > 0.01
                                opacity: AbyssRenderPolicy.fadeOnlyAnimations
                                    ? (tileCard.tileActionsExpanded ? 1.0 : 0.0)
                                    : Math.min(1.0, tileCard.tileActionReveal * 1.35)
                                Behavior on opacity {
                                    enabled: AbyssStyle.motionEnabled && AbyssRenderPolicy.fadeOnlyAnimations
                                    NumberAnimation { duration: AbyssStyle.motionFast; easing.type: Easing.OutCubic }
                                }
                                AbyssButton {
                                    id: tileDeleteBtn
                                    objectName: "abyssClipboardTileDeleteButton"
                                    x: 0
                                    y: 0
                                    width: 26
                                    height: 26
                                    compact: true
                                    outlined: false
                                    enabled: tileCard.tileActionsExpanded
                                    implicitWidth: 26
                                    implicitHeight: 26
                                    leftPadding: 0
                                    rightPadding: 0
                                    topPadding: 0
                                    bottomPadding: 0
                                    glyph: "delete"
                                    description: Translation.tr("Delete entry")
                                    onClicked: Cliphist.deleteEntry(tileRoot.modelData.value)
                                }
                            }
                        }
                    }
                }
            }
        }
        AbyssLabel { visible: root.rows.length === 0; text: "No matching clipboard entries"; color: Appearance.m3colors.darkmode ? AbyssStyle.textColorMuted : "#1a1a1a" }
    }
}
