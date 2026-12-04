import QtQuick
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services

Item {
    id: root

    property real percentage: Battery.percentage
    property bool isCharging: Battery.isCharging
    property bool isPluggedIn: Battery.isPluggedIn
    property bool isNotCharging: Battery.isNotCharging
    property bool isChargeLimited: Battery.isChargeLimited
    property bool isFullyCharged: Battery.isFullyCharged
    property bool isLow: clampedPercentage <= (Config.options?.battery?.low ?? 20) / 100
    property real scaleFactor: Appearance.sizes.barModuleScale
    property bool showStatusBadge: true
    property color normalColor: Appearance.colors.colOnLayer0
    property color chargingColor: Appearance.colors.colOnLayer0
    property color acHeldColor: Appearance.colors.colOnLayer0
    property color lowColor: Appearance.colors.colError

    readonly property real clampedPercentage: Number.isFinite(root.percentage)
        ? Math.max(0, Math.min(1, root.percentage)) : 0
    readonly property bool acHeld: !root.isCharging
        && (root.isChargeLimited || root.isNotCharging || root.isFullyCharged || root.isPluggedIn)
    readonly property color semanticColor: root.isCharging
        ? root.chargingColor
        : (root.isLow && !root.acHeld)
            ? root.lowColor
            : root.acHeld
                ? root.acHeldColor
                : root.normalColor
    readonly property color frameColor: (root.isLow && !root.isCharging && !root.acHeld)
        ? root.lowColor
        : Qt.alpha(root.semanticColor, 0.92)

    readonly property real bodyWidth: Math.max(18, Math.round(22 * root.scaleFactor))
    readonly property real bodyHeight: Math.max(12, Math.round(14 * root.scaleFactor))
    readonly property real strokeWidth: Math.max(1.5, Math.round(1.6 * root.scaleFactor * 2) / 2)
    readonly property real terminalGap: Math.max(1, Math.round(1 * root.scaleFactor))
    readonly property real terminalWidth: Math.max(2, Math.round(2 * root.scaleFactor))
    readonly property real terminalHeight: Math.max(4, Math.round(5 * root.scaleFactor))
    readonly property real innerMargin: Math.max(2, Math.round((root.strokeWidth + 0.75) * 2) / 2)
    readonly property real statusGap: Math.max(2, Math.round(2.5 * root.scaleFactor))

    implicitWidth: root.bodyWidth + root.terminalGap + root.terminalWidth
        + (statusBadge.visible ? (root.statusGap + statusBadge.width) : 0)
    implicitHeight: Math.max(root.bodyHeight, statusBadge.visible ? statusBadge.height : 0)

    Rectangle {
        id: batteryBody
        objectName: "batteryGlyphBody"
        x: 0
        y: Math.round((root.height - height) * 0.5)
        width: root.bodyWidth
        height: root.bodyHeight
        radius: Math.max(2.5, Math.round(3.5 * root.scaleFactor * 2) / 2)
        color: "transparent"
        border.width: root.strokeWidth
        border.color: root.frameColor

        Behavior on border.color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }

        Item {
            id: fillTrack
            anchors.fill: parent
            anchors.margins: root.innerMargin
            clip: true

            Rectangle {
                id: levelFill
                objectName: "batteryGlyphFill"
                anchors.left: parent.left
                anchors.top: parent.top
                anchors.bottom: parent.bottom
                width: root.clampedPercentage <= 0.001
                    ? 0
                    : Math.max(2, Math.min(parent.width, Math.round(parent.width * root.clampedPercentage)))
                radius: Math.max(1, Math.min(height * 0.45, batteryBody.radius - 1.5))
                color: root.semanticColor

                Behavior on width {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                }
            }
        }
    }

    Rectangle {
        id: positiveTerminal
        objectName: "batteryGlyphTerminal"
        x: batteryBody.x + batteryBody.width + root.terminalGap
        y: Math.round((root.height - height) * 0.5)
        width: root.terminalWidth
        height: root.terminalHeight
        radius: Math.max(1, width * 0.5)
        color: root.frameColor

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }
    }

    Item {
        id: statusBadge
        objectName: "batteryGlyphStatusBadge"
        visible: root.showStatusBadge && (root.isCharging || root.acHeld)
        x: positiveTerminal.x + positiveTerminal.width + root.statusGap
        y: Math.round((root.height - height) * 0.5)
        width: visible ? statusBadgeIcon.implicitWidth : 0
        height: visible ? statusBadgeIcon.implicitHeight : 0

        MaterialSymbol {
            id: statusBadgeIcon
            objectName: "batteryGlyphStatusIcon"
            anchors.centerIn: parent
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            fill: root.isCharging ? 1 : 0
            text: root.isCharging ? "bolt" : "power"
            iconSize: Math.max(11, Math.round(Appearance.font.pixelSize.normal * root.scaleFactor))
            color: root.isCharging ? Appearance.colors.colPrimary : root.normalColor
        }
    }
}
