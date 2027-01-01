import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import qs.services
import qs.modules.common

Item {
    id: root
    property string selectedFont: ""
    property string label: ""
    property string icon: "font_download"
    signal fontChosen(string fontFamily)
    
    implicitHeight: column.implicitHeight
    implicitWidth: column.implicitWidth
    Layout.fillWidth: true

    ColumnLayout {
        id: column
        anchors.fill: parent
        spacing: 4

        RowLayout {
            spacing: 4
            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                text: root.icon
                iconSize: Appearance.font.pixelSize.small
                color: Appearance.colors.colSubtext
            }
            StyledText {
                Layout.alignment: Qt.AlignVCenter
                verticalAlignment: Text.AlignVCenter
                text: root.label
                font.pixelSize: Appearance.font.pixelSize.small
            }
        }

        RippleButton {
            id: fontButton
            Layout.fillWidth: true
            implicitHeight: 40
            
            colBackground: Appearance.colors.colLayer1
            colBackgroundHover: Appearance.colors.colLayer1Hover
            colRipple: Appearance.colors.colLayer1Active

            contentItem: RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 8
                spacing: 8

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.fillWidth: true
                    verticalAlignment: Text.AlignVCenter
                    text: root.selectedFont || "Select font..."
                    font.family: root.selectedFont || Appearance.font.family.main
                    font.pixelSize: Appearance.font.pixelSize.small
                    elide: Text.ElideRight
                }

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    text: popup.visible ? "expand_less" : "expand_more"
                    iconSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colSubtext
                }
            }

            onClicked: {
                if (popup.visible) popup.close()
                else popup.open()
            }
        }
    }

    Popup {
        id: popup
        y: fontButton.y + fontButton.height + 4
        width: fontButton.width
        height: Math.min(300, fontList.contentHeight + searchField.height + 24)
        padding: 8
        
        background: Rectangle {
            color: Appearance.colors.colLayer2Base
            radius: Appearance.rounding.normal
            border.width: 1
            border.color: Appearance.colors.colLayer0Border
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: 8

            TextField {
                id: searchField
                Layout.fillWidth: true
                placeholderText: Translation.tr("Search fonts...")
                renderType: Text.NativeRendering
                font.pixelSize: Appearance.font.pixelSize.small
                background: Rectangle {
                    color: Appearance.colors.colLayer1
                    radius: Appearance.rounding.small
                }
                color: Appearance.colors.colOnSurface
                placeholderTextColor: Appearance.colors.colSubtext
                selectionColor: Appearance.colors.colPrimaryContainer
                selectedTextColor: Appearance.colors.colOnPrimaryContainer
            }

            ListView {
                id: fontList
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                model: {
                    let fonts = Qt.fontFamilies()
                    let search = searchField.text.toLowerCase()
                    if (search) {
                        return fonts.filter(f => f.toLowerCase().includes(search))
                    }
                    return fonts
                }

                delegate: RippleButton {
                    required property string modelData
                    required property int index
                    width: fontList.width
                    implicitHeight: 36
                    
                    colBackground: modelData === root.selectedFont 
                        ? Appearance.colors.colPrimaryContainer 
                        : "transparent"
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    colRipple: Appearance.colors.colLayer1Active

                    contentItem: StyledText {
                        anchors.fill: parent
                        anchors.leftMargin: 12
                        verticalAlignment: Text.AlignVCenter
                        text: modelData
                        font.family: modelData
                        font.pixelSize: Appearance.font.pixelSize.small
                        elide: Text.ElideRight
                        color: modelData === root.selectedFont
                            ? Appearance.colors.colOnPrimaryContainer
                            : Appearance.colors.colOnSurface
                    }

                    onClicked: {
                        root.selectedFont = modelData
                        root.fontChosen(modelData)
                        popup.close()
                    }
                }
            }
        }
    }
}
