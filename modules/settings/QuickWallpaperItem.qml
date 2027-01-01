import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects

MouseArea {
    id: root
    required property var fileModelData
    property bool isDirectory: fileModelData.fileIsDir
    property bool useThumbnail: Images.isValidMediaByName(fileModelData.fileName)
    property bool isSelected: false
    property bool isHovered: false
    readonly property bool interactionHighlighted: root.isHovered || root.activeFocus

    property color colBackground: Appearance.regaliaEverywhere
        ? (isSelected ? Appearance.regalia.primaryPlate
            : interactionHighlighted ? Appearance.regalia.controlPlateHover : "transparent")
        : interactionHighlighted ? Appearance.colors.colPrimary
        : isSelected ? Appearance.colors.colSecondaryContainer
        : ColorUtils.transparentize(Appearance.colors.colPrimaryContainer)
    property color colText: Appearance.regaliaEverywhere
        ? (isSelected ? Appearance.regalia.primaryPlateInk : Appearance.regalia.onColor)
        : interactionHighlighted ? Appearance.colors.colOnPrimary
        : isSelected ? Appearance.colors.colOnSecondaryContainer
        : Appearance.colors.colOnLayer1

    signal activated()

    hoverEnabled: true
    activeFocusOnTab: true
    Accessible.role: Accessible.Button
    Accessible.name: root.fileModelData.fileName
    Accessible.description: root.isDirectory
        ? Translation.tr("Open folder") : Translation.tr("Select wallpaper")
    Accessible.checkable: !root.isDirectory
    Accessible.checked: root.isSelected
    Accessible.onPressAction: root.activated()

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            root.activated()
            event.accepted = true
        }
    }

    onClicked: {
        root.forceActiveFocus()
        root.activated()
    }

    Rectangle {
        id: background
        anchors.fill: parent
        anchors.margins: 3
        radius: Appearance.regaliaEverywhere ? Appearance.regalia.roundSmall : Appearance.rounding.small
        color: Appearance.regaliaEverywhere ? "transparent" : root.colBackground
        border.width: Appearance.regaliaEverywhere ? 0 : (root.isSelected ? 2 : 0)
        border.color: Appearance.colors.colPrimary

        RegaliaControlFace {
            anchors.fill: parent
            visible: Appearance.regaliaEverywhere
            fillColor: root.colBackground
            radius: background.radius
            selected: root.isSelected
        }
        Behavior on color {
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
        Behavior on border.width {
            NumberAnimation { duration: 150 }
        }

        Item {
            id: imageContainer
            anchors.fill: parent
            anchors.margins: 4

            // Shadow for thumbnail
            Loader {
                active: thumbnailLoader.active && thumbnailLoader.item && thumbnailLoader.item.status === Image.Ready
                anchors.fill: thumbnailLoader
                sourceComponent: StyledRectangularShadow {
                    target: thumbnailLoader
                    anchors.fill: undefined
                    radius: Appearance.rounding.small
                }
            }

            // Thumbnail image
            Loader {
                id: thumbnailLoader
                anchors.fill: parent
                active: root.useThumbnail
                sourceComponent: ThumbnailImage {
                    id: thumbnailImage
                    generateThumbnail: true
                    sourcePath: fileModelData.filePath
                    cache: false
                    asynchronous: true
                    fillMode: Image.PreserveAspectCrop
                    clip: true
                    sourceSize.width: 256  // Use standard thumbnail size
                    sourceSize.height: 256

                    layer.enabled: Appearance.effectsEnabled
                    layer.effect: OpacityMask {
                        maskSource: Rectangle {
                            width: imageContainer.width
                            height: imageContainer.height
                            radius: Appearance.rounding.small
                        }
                    }
                }
            }

            // Directory icon
            Loader {
                id: iconLoader
                active: !root.useThumbnail
                anchors.fill: parent
                sourceComponent: DirectoryIcon {
                    fileModelData: root.fileModelData
                    sourceSize.width: imageContainer.width
                    sourceSize.height: imageContainer.height
                }
            }

            // Selection indicator
            MaterialSymbol {
                anchors.top: parent.top
                anchors.right: parent.right
                anchors.margins: 2
                visible: root.isSelected && !root.isDirectory
                text: "check_circle"
                iconSize: 18
                color: Appearance.colors.colPrimary
                fill: 1
                scale: root.isSelected ? 1 : 0
                Behavior on scale {
                    NumberAnimation { duration: 200; easing.type: Easing.OutBack }
                }
            }
        }
    }
}
