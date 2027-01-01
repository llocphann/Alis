pragma ComponentBehavior: Bound
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Widgets

RowLayout {
    id: root

    property alias text: sliderName.text
    property string accessibleName: root.text
    property string valueText: Number(root.value).toFixed(root.stepSize > 0 && root.stepSize < 1 ? 2 : 0)
    property alias from: sliderWidget.from
    property alias to: sliderWidget.to
    property alias value: sliderWidget.value
    property alias tooltipContent: sliderWidget.tooltipContent
    property alias stopIndicatorValues: sliderWidget.stopIndicatorValues
    property alias scrollable: sliderWidget.scrollable
    property alias stepSize: sliderWidget.stepSize

    signal moved()

    Layout.fillWidth: true
    Layout.minimumWidth: 200
    spacing: 8
    implicitHeight: Math.max(sliderName.implicitHeight, sliderWidget.implicitHeight)

    ContentSubsectionLabel {
        id: sliderName
        visible: root.text.length > 0
        Layout.fillWidth: true
        Layout.minimumWidth: root.text.length > 0 ? Math.round(58 * Appearance.fontSizeScale) : 0
        Layout.horizontalStretchFactor: 4
        Layout.alignment: Qt.AlignVCenter
        elide: Text.ElideRight
        text: ""
    }

    StyledSlider {
        id: sliderWidget
        Layout.fillWidth: !sliderWidget.isVertical && sliderWidget.customLength <= 0
        Layout.horizontalStretchFactor: 5
        Layout.preferredWidth: sliderWidget.isVertical
            ? sliderWidget.implicitWidth
            : (sliderWidget.customLength > 0
                ? sliderWidget.customLength
                : (sliderName.visible ? Math.round(280 * Appearance.fontSizeScale) : -1))
        Layout.maximumWidth: sliderWidget.isVertical
            ? sliderWidget.implicitWidth
            : (sliderWidget.customLength > 0
                ? sliderWidget.customLength
                : (sliderName.visible ? Math.round(440 * Appearance.fontSizeScale) : 16777215))
        Layout.minimumWidth: sliderWidget.isVertical
            ? sliderWidget.implicitWidth
            : Math.min(sliderWidget.customLength > 0 ? sliderWidget.customLength : Math.round(110 * Appearance.fontSizeScale), Math.round((sliderName.visible ? 64 : 96) * Appearance.fontSizeScale))
        Layout.preferredHeight: sliderWidget.isVertical ? sliderWidget.implicitHeight : -1
        Layout.minimumHeight: sliderWidget.isVertical ? sliderWidget.implicitHeight : -1
        Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
        Accessible.name: root.accessibleName
        settingsSearchLabel: root.text
        configuration: StyledSlider.Configuration.S
        onMoved: root.moved()
    }

    StyledText {
        visible: root.text.length > 0
        Layout.preferredWidth: Math.round(44 * Appearance.fontSizeScale)
        Layout.alignment: Qt.AlignVCenter
        text: root.valueText
        color: Appearance.colors.colSubtext
        font.pixelSize: Appearance.font.pixelSize.smaller
        font.family: Appearance.font.family.numbers
        horizontalAlignment: Text.AlignRight
    }
}
