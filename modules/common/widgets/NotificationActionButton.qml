pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import qs.services
import QtQuick
import Quickshell.Services.Notifications

RippleButton {
    id: button
    property string buttonText: ""
    property var urgency: NotificationUrgency.Normal
    property bool pillStyle: false
    readonly property bool critical: {
        const value = button.urgency
        if (value === undefined || value === null)
            return false
        return value === NotificationUrgency.Critical
            || String(value).toLowerCase() === "critical"
    }

    implicitHeight: button.pillStyle ? 28 : 34
    leftPadding: button.pillStyle ? 12 : 15
    rightPadding: button.pillStyle ? 12 : 15
    buttonRadius: button.pillStyle ? Appearance.rounding.full : Appearance.rounding.small
    colBackground: button.critical
        ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
        : (button.pillStyle ? Appearance.colors.colSecondaryContainer : Appearance.colors.colLayer4)
    colBackgroundHover: button.critical
        ? (Appearance.colors.colErrorContainerHover
            ?? ColorUtils.mix(Appearance.colors.colSecondaryContainer, Appearance.colors.colError, 0.84))
        : (button.pillStyle ? Appearance.colors.colSecondaryContainerHover : Appearance.colors.colLayer4Hover)
    colRipple: button.critical
        ? (Appearance.colors.colErrorContainerActive
            ?? ColorUtils.mix(Appearance.colors.colSecondaryContainer, Appearance.colors.colError, 0.72))
        : (button.pillStyle ? Appearance.colors.colSecondaryContainerActive : Appearance.colors.colLayer4Active)

    contentItem: StyledText {
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
        text: buttonText
        font.pixelSize: button.pillStyle
            ? Appearance.font.pixelSize.smaller : Appearance.font.pixelSize.small
        font.weight: button.pillStyle ? Font.Medium : Font.Normal
        color: button.critical
            ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
            : (button.pillStyle ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnLayer3)

        Behavior on color {
            enabled: Appearance.animationsEnabled
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
    }
}
