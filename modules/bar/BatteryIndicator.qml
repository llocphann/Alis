import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

MouseArea {
    id: root

    property bool vertical: false
    property real contentRotation: 0
    readonly property bool rotatedVertical: Math.abs(root.contentRotation) === 90
    readonly property bool verticalContent: root.vertical || root.rotatedVertical
    readonly property bool isCharging: Battery.isCharging
    readonly property bool isPluggedIn: Battery.isPluggedIn
    readonly property bool isNotCharging: Battery.isNotCharging
    readonly property bool isChargeLimited: Battery.isChargeLimited
    readonly property bool isFullyCharged: Battery.isFullyCharged
    readonly property real percentage: Battery.percentage
    readonly property int displayPercent: Math.max(0, Math.min(100, Math.round((Number.isFinite(root.percentage) ? root.percentage : 0) * 100)))
    readonly property bool isLow: percentage <= (Config.options?.battery?.low ?? 20) / 100
    readonly property bool acHeld: !root.isCharging
        && (root.isChargeLimited || root.isNotCharging || root.isFullyCharged || root.isPluggedIn)
    readonly property real moduleScale: Appearance.sizes.barModuleScale
    readonly property color textColor: (root.isLow && !root.isCharging && !root.acHeld)
        ? Appearance.colors.colError
        : Appearance.colors.colOnLayer0

    implicitWidth: root.rotatedVertical
        ? (batteryContent.implicitHeight + Math.round(6 * root.moduleScale))
        : (root.vertical
            ? Math.max(Appearance.sizes.baseVerticalBarWidth, batteryContent.implicitWidth + Math.round(4 * root.moduleScale))
            : (batteryContent.implicitWidth + Math.round(6 * root.moduleScale)))
    implicitHeight: root.vertical && !root.rotatedVertical
        ? (batteryContent.implicitHeight + Math.round(6 * root.moduleScale))
        : Appearance.sizes.barHeight

    hoverEnabled: true
    acceptedButtons: Qt.NoButton
    activeFocusOnTab: true

    Accessible.role: Accessible.StaticText
    Accessible.name: Translation.tr("Battery") + " " + root.displayPercent + "%"
    Accessible.focusable: true

    Item {
        id: batteryContent
        objectName: "batteryIndicatorContent"
        anchors.centerIn: parent
        rotation: -root.contentRotation
        implicitWidth: root.verticalContent ? verticalStack.implicitWidth : horizontalRow.implicitWidth
        implicitHeight: root.verticalContent ? verticalStack.implicitHeight : horizontalRow.implicitHeight
        width: implicitWidth
        height: implicitHeight

        RowLayout {
            id: horizontalRow
            anchors.centerIn: parent
            visible: !root.verticalContent
            spacing: Math.max(4, Math.round(5 * root.moduleScale))

            BatteryGlyph {
                id: horizontalGlyph
                objectName: "batteryIndicatorGlyph"
                Layout.alignment: Qt.AlignVCenter
                percentage: root.percentage
                isCharging: root.isCharging
                isPluggedIn: root.isPluggedIn
                isNotCharging: root.isNotCharging
                isChargeLimited: root.isChargeLimited
                isFullyCharged: root.isFullyCharged
                isLow: root.isLow
                scaleFactor: root.moduleScale
            }

            StyledText {
                id: horizontalPercentText
                objectName: "batteryIndicatorPercent"
                Layout.alignment: Qt.AlignVCenter
                text: root.displayPercent + "%"
                color: root.textColor
                font.pixelSize: Math.round(Appearance.font.pixelSize.small * root.moduleScale)
                font.weight: Font.Medium
                font.features: ({ "tnum": 1 })
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter

                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                }
            }
        }

        ColumnLayout {
            id: verticalStack
            objectName: "verticalBatteryStack"
            anchors.centerIn: parent
            visible: root.verticalContent
            spacing: Math.max(3, Math.round(3 * root.moduleScale))

            MaterialSymbol {
                id: verticalStatusIcon
                objectName: "verticalBatteryStatusIcon"
                visible: root.isCharging || root.acHeld
                Layout.alignment: Qt.AlignHCenter
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                fill: root.isCharging ? 1 : 0
                text: root.isCharging ? "bolt" : "power"
                iconSize: Math.max(11, Math.round(12 * root.moduleScale))
                color: root.isCharging ? Appearance.colors.colPrimary : root.textColor

                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                }
            }

            BatteryGlyph {
                id: verticalGlyph
                objectName: "verticalBatteryGlyph"
                Layout.alignment: Qt.AlignHCenter
                percentage: root.percentage
                isCharging: root.isCharging
                isPluggedIn: root.isPluggedIn
                isNotCharging: root.isNotCharging
                isChargeLimited: root.isChargeLimited
                isFullyCharged: root.isFullyCharged
                isLow: root.isLow
                showStatusBadge: false
                scaleFactor: root.moduleScale * 0.92
            }

            StyledText {
                id: verticalPercentText
                objectName: "verticalBatteryPercent"
                Layout.alignment: Qt.AlignHCenter
                text: root.displayPercent + "%"
                color: root.textColor
                font.pixelSize: Math.round(Appearance.font.pixelSize.smaller * root.moduleScale)
                font.weight: Font.Medium
                font.features: ({ "tnum": 1 })
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter

                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                }
            }
        }
    }

    KeyboardFocusRing {
        anchors.centerIn: batteryContent
        width: batteryContent.width + Math.round(6 * root.moduleScale)
        height: batteryContent.height + Math.round(4 * root.moduleScale)
        rotation: batteryContent.rotation
        focusVisible: root.activeFocus
        radius: Appearance.rounding.verysmall
    }

    BatteryPopup {
        id: batteryPopup
        hoverTarget: root
        alternativeVisibleCondition: root.activeFocus
    }
}
