import qs.modules.common
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications

MaterialShape { // App icon
    id: root
    property var appIcon: ""
    property var summary: ""
    property var urgency: NotificationUrgency.Normal
    property bool isUrgent: urgency === NotificationUrgency.Critical
    property var image: ""
    property real materialIconScale: 0.57
    property real appIconScale: 0.8
    property real smallAppIconScale: 0.49
    property real materialIconSize: implicitSize * materialIconScale
    property real appIconSize: implicitSize * appIconScale
    property real smallAppIconSize: implicitSize * smallAppIconScale

    readonly property string imageValue: String(image ?? "")
    readonly property bool imageIsIconHint: imageValue.startsWith("image://icon/")
    readonly property string hintedIcon: imageIsIconHint ? imageValue.substring(13) : ""
    readonly property string effectiveAppIcon: appIcon != "" ? String(appIcon) : hintedIcon
    readonly property string defaultMaterialSymbol: NotificationUtils.findSuitableMaterialSymbol("")
    readonly property string guessedMaterialSymbol: NotificationUtils.findSuitableMaterialSymbol(String(summary ?? ""))
    readonly property bool preferMaterialSymbol: appIcon == "" && imageIsIconHint
        && guessedMaterialSymbol !== defaultMaterialSymbol
    readonly property bool hasVisualImage: imageValue.length > 0 && !imageIsIconHint
    readonly property string resolvedAppIconPath: root.effectiveAppIcon.length > 0
        ? Quickshell.iconPath(root.effectiveAppIcon, "image-missing") : ""
    readonly property bool isSymbolicAppIcon: root.effectiveAppIcon.toLowerCase().endsWith("-symbolic")
    readonly property bool hasValidAppIcon: root.effectiveAppIcon.length > 0
        && root.resolvedAppIconPath.length > 0
        && root.resolvedAppIconPath.indexOf("image-missing") === -1
        && root.resolvedAppIconPath !== "image://icon/"
    readonly property bool isMaterialSymbolIconName: /^[a-z][a-z0-9_]*$/.test(root.effectiveAppIcon)
        && !root.hasValidAppIcon
    readonly property bool useMaterialFallback: root.preferMaterialSymbol
        || root.effectiveAppIcon == ""
        || (!root.hasValidAppIcon && !root.isSymbolicAppIcon)

    implicitSize: 38 * scale
    shape: isUrgent ? MaterialShape.Shape.Square : MaterialShape.Shape.Circle

    color: isUrgent ? Appearance.colors.colPrimaryContainer : "transparent"
    Loader {
        id: materialSymbolLoader
        // Icon-theme hints such as notify-send's `-i camera-photo` are not
        // notification artwork. Prefer a semantic Material Symbol when the
        // summary identifies one or when appIcon names a Material glyph /
        // missing theme icon rather than a valid desktop icon.
        active: !root.hasVisualImage && root.useMaterialFallback
        anchors.fill: parent
        sourceComponent: MaterialSymbol {
            text: {
                if (root.isMaterialSymbolIconName && !root.preferMaterialSymbol)
                    return root.effectiveAppIcon;
                return (root.urgency == NotificationUrgency.Critical
                    && root.guessedMaterialSymbol === root.defaultMaterialSymbol)
                    ? "priority_high" : root.guessedMaterialSymbol
            }
            anchors.fill: parent
            color: isUrgent ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer1
            iconSize: root.materialIconSize
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
    }
    Loader {
        id: appIconLoader
        active: !root.hasVisualImage && !root.useMaterialFallback
        anchors.centerIn: parent
        sourceComponent: Item {
            readonly property string iconSource: root.resolvedAppIconPath.length > 0
                ? root.resolvedAppIconPath
                : Quickshell.iconPath(root.effectiveAppIcon, "image-missing")
            readonly property bool isSymbolic: root.effectiveAppIcon.toLowerCase().endsWith("-symbolic")
                || iconSource.toLowerCase().indexOf("-symbolic") !== -1
            implicitWidth: Math.max(1, Math.min(128, Math.round(root.appIconSize)))
            implicitHeight: implicitWidth

            IconImage {
                id: appIconImage
                anchors.fill: parent
                implicitSize: parent.implicitWidth
                asynchronous: true
                source: parent.iconSource
                visible: !parent.isSymbolic
            }

            ColorOverlay {
                anchors.fill: appIconImage
                visible: parent.isSymbolic
                source: parent.isSymbolic ? appIconImage : null
                color: root.isUrgent
                    ? Appearance.colors.colOnPrimaryContainer
                    : Appearance.colors.colOnLayer1
            }
        }
    }
    Loader {
        id: notifImageLoader
        active: root.hasVisualImage
        anchors.fill: parent
        sourceComponent: Item {
            id: notifImageContainer
            anchors.fill: parent
            property bool imageValid: true
            Image {
                id: notifImage
                anchors.fill: parent
                readonly property int size: parent.width
                visible: status === Image.Ready

                source: notifImageContainer.imageValid ? root.image : ""
                fillMode: Image.PreserveAspectCrop
                cache: false
                antialiasing: true
                asynchronous: true

                width: size
                height: size
                sourceSize.width: size
                sourceSize.height: size
                onStatusChanged: {
                    if (status === Image.Error) {
                        notifImageContainer.imageValid = false
                        notifImageLoader.active = false
                    }
                }

                layer.enabled: status === Image.Ready
                layer.effect: OpacityMask {
                    maskSource: Rectangle {
                        width: notifImage.size
                        height: notifImage.size
                        radius: Appearance.rounding.full
                        Behavior on radius {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }
                }
            }
            Loader {
                id: notifImageAppIconLoader
                readonly property string _badgeIconName: String(root.appIcon ?? "")
                readonly property string _badgeResolved: _badgeIconName.length > 0
                    ? Quickshell.iconPath(_badgeIconName, "image-missing") : ""
                active: _badgeIconName.length > 0 && (
                    _badgeIconName.toLowerCase().endsWith("-symbolic")
                    || (_badgeResolved.length > 0 && _badgeResolved.indexOf("image-missing") === -1)
                )
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                sourceComponent: Item {
                    readonly property string badgeName: notifImageAppIconLoader._badgeIconName
                    readonly property string badgeSource: notifImageAppIconLoader._badgeResolved
                    readonly property bool isSymbolic: badgeName.toLowerCase().endsWith("-symbolic")
                        || badgeSource.toLowerCase().indexOf("-symbolic") !== -1
                    implicitWidth: Math.max(1, Math.min(128, Math.round(root.smallAppIconSize)))
                    implicitHeight: implicitWidth

                    IconImage {
                        id: smallAppIconImage
                        anchors.fill: parent
                        implicitSize: parent.implicitWidth
                        asynchronous: true
                        source: parent.badgeSource
                        visible: !parent.isSymbolic
                    }

                    ColorOverlay {
                        anchors.fill: smallAppIconImage
                        visible: parent.isSymbolic
                        source: parent.isSymbolic ? smallAppIconImage : null
                        color: Appearance.colors.colOnLayer1
                    }
                }
            }
        }
    }
}
