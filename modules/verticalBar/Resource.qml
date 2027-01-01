import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import QtQuick

Item {
    id: root
    required property string iconName
    required property double percentage
    property bool shown: true
    property int warningThreshold: 100
    implicitHeight: shown ? resourceProgress.implicitHeight : 0
    implicitWidth: Appearance.sizes.verticalBarWidth
    visible: shown

    property bool warning: percentage * 100 >= warningThreshold

    ClippedFilledCircularProgress {
        id: resourceProgress
        anchors.centerIn: parent
        implicitSize: Math.round(18 * Appearance.fontSizeScale * Appearance.sizes.barModuleScale)
        lineWidth: Math.max(1, Math.round(2 * Appearance.sizes.barModuleScale))
        value: percentage
        enableAnimation: false
        colPrimary: root.warning ? Appearance.colors.colError : Appearance.colors.colOnLayer0
        accountForLightBleeding: !root.warning

        Item {
            anchors.centerIn: parent
            width: resourceProgress.implicitSize
            height: resourceProgress.implicitSize

            MaterialSymbol {
                objectName: "verticalResourceRingIcon"
                anchors.centerIn: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                font.weight: Font.DemiBold
                fill: 1
                text: root.iconName
                iconSize: Math.max(9, Math.round(resourceProgress.implicitSize * 0.58))
                color: Appearance.colors.colOnLayer0
            }
        }
    }

    MouseArea {
        id: mouseArea
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: Qt.NoButton
        enabled: root.visible
    }
}
