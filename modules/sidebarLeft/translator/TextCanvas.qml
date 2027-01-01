import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Rectangle {
    id: root

    property bool isInput: true // true for input, false for output
    property string placeholderText: ""
    property string text: ""
    property string headerLabel: ""
    property string headerBadge: ""
    property bool busy: false
    property bool showCharacterCount: isInput
    property var inputTextArea: isInput ? inputLoader.item : undefined
    readonly property string displayedText: isInput
        ? String(inputLoader.item?.text ?? "")
        : (root.text.length > 0 ? String(outputLoader.item?.text ?? root.text) : "")
    default property alias actionButtons: actions.contentData
    readonly property bool abyssMode: Config.options?.panelFamily === "abyss"
    readonly property color tonalBase: ColorUtils.applyAlpha(
        Qt.color(Appearance.colors.colLayer1Base).valid
            ? Appearance.colors.colLayer1Base
            : Appearance.colors.colLayer0Base,
        1.0
    )
    readonly property real tonalDir: Qt.color(root.tonalBase).hslLightness > 0.86 ? -1 : 1
    readonly property bool inputFocused: Boolean(isInput && inputLoader.item?.activeFocus)

    signal inputTextChanged()
    signal submitRequested()

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    implicitHeight: isInput ? Math.max(132, inputColumn.implicitHeight) : Math.max(152, inputColumn.implicitHeight)
    color: root.abyssMode
        ? Qt.alpha(AbyssStyle.textColor, 0.045)
        : (Appearance.angelEverywhere ? Appearance.angel.colGlassCard
            : Appearance.alisEverywhere ? Appearance.alis.colLayer2
            : Appearance.auroraEverywhere ? Appearance.aurora.colElevatedSurface
            : ColorUtils.tonalStep(root.tonalBase, root.tonalDir * 0.036, 1.05))
    border.width: (root.abyssMode || root.inputFocused) ? 1 : 0
    border.color: root.inputFocused
        ? (root.abyssMode ? Qt.alpha(AbyssStyle.accent, 0.55) : Qt.alpha(Appearance.colors.colPrimary, 0.55))
        : (root.abyssMode ? Qt.alpha(AbyssStyle.textColor, 0.08) : "transparent")
    radius: root.abyssMode ? 12 : Appearance.rounding.normal

    Behavior on border.color {
        enabled: Appearance.animationsEnabled
        ColorAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }

    ColumnLayout {
        id: inputColumn
        anchors.fill: parent
        spacing: 0

        Item {
            id: headerBar
            visible: root.headerLabel.length > 0 || root.headerBadge.length > 0 || root.busy
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: visible ? headerRow.implicitHeight + 10 : 0

            RowLayout {
                id: headerRow
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    leftMargin: 14
                    rightMargin: 12
                    topMargin: 10
                }
                spacing: 6

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: root.headerLabel.length > 0
                    text: root.headerLabel
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    color: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext
                }

                Rectangle {
                    visible: root.headerBadge.length > 0 || root.busy
                    implicitWidth: badgeRow.implicitWidth + 14
                    implicitHeight: badgeRow.implicitHeight + 6
                    radius: height / 2
                    color: root.abyssMode
                        ? Qt.alpha(AbyssStyle.accent, 0.14)
                        : Appearance.colors.colSecondaryContainer

                    RowLayout {
                        id: badgeRow
                        anchors.centerIn: parent
                        spacing: 4

                        StyledText {
                            text: root.busy && root.headerBadge.length === 0
                                ? Translation.tr("Translating...")
                                : root.headerBadge
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.Medium
                            color: root.abyssMode
                                ? AbyssStyle.accent
                                : ColorUtils.ensureReadable(
                                    Appearance.colors.colOnSecondaryContainer,
                                    Appearance.colors.colSecondaryContainer,
                                    5.0
                                )
                        }
                    }
                }
            }
        }

        Flickable {
            id: scrollArea
            objectName: root.isInput ? "translatorInputFlickable" : "translatorOutputFlickable"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 68
            clip: true
            contentWidth: width
            contentHeight: root.isInput
                ? Math.max(height, inputLoader.item ? inputLoader.item.implicitHeight : 0)
                : Math.max(height, outputLoader.item ? outputLoader.item.implicitHeight : 0)
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: StyledScrollBar {}

            Loader {
                id: inputLoader
                objectName: "translatorInputLoader"
                width: scrollArea.width
                active: root.isInput
                visible: root.isInput
                sourceComponent: StyledTextArea {
                    id: inputTextArea
                    objectName: "translatorInputTextArea"
                    width: scrollArea.width
                    renderType: Text.QtRendering
                    placeholderText: root.placeholderText
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1
                    placeholderTextColor: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext
                    leftPadding: 14
                    rightPadding: 14
                    topPadding: root.headerLabel.length > 0 || root.headerBadge.length > 0 ? 6 : 12
                    bottomPadding: 8
                    background: null
                    onTextChanged: root.inputTextChanged()
                    Keys.onPressed: event => {
                        if ((event.modifiers & Qt.ControlModifier)
                                && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                            root.submitRequested();
                            event.accepted = true;
                        }
                    }
                }
            }

            Loader {
                id: outputLoader
                objectName: "translatorOutputLoader"
                width: scrollArea.width
                active: !root.isInput
                visible: !root.isInput
                sourceComponent: StyledTextArea {
                    id: outputTextArea
                    objectName: "translatorOutputTextArea"
                    width: scrollArea.width
                    readOnly: true
                    selectByMouse: true
                    renderType: Text.QtRendering
                    wrapMode: TextEdit.Wrap
                    textFormat: TextEdit.PlainText
                    font.pixelSize: Appearance.font.pixelSize.normal
                    color: root.text.length > 0
                        ? (root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1)
                        : (root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext)
                    placeholderTextColor: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext
                    placeholderText: root.busy ? Translation.tr("Translating...") : root.placeholderText
                    text: root.text
                    leftPadding: 14
                    rightPadding: 14
                    topPadding: root.headerLabel.length > 0 || root.headerBadge.length > 0 ? 6 : 12
                    bottomPadding: 8
                    background: null
                }
            }
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 14
            Layout.rightMargin: 10
            Layout.topMargin: 4
            Layout.bottomMargin: 10
            spacing: 8

            StyledText {
                visible: root.showCharacterCount
                Layout.alignment: Qt.AlignVCenter
                text: Translation.tr("%1 characters").arg(String(inputLoader.item?.text ?? "").length)
                color: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
            }

            StyledText {
                visible: !root.isInput && root.text.trim().length > 0
                Layout.alignment: Qt.AlignVCenter
                text: Translation.tr("%1 chars").arg(root.text.trim().length)
                color: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
            }

            Item { Layout.fillWidth: true }

            ButtonGroup {
                id: actions
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: implicitWidth
                Layout.preferredHeight: implicitHeight
            }
        }
    }
}
