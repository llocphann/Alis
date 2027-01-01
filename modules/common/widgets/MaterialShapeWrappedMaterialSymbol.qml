import QtQuick
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

MaterialShape {
    id: root
    property alias text: symbol.text
    property alias iconSize: symbol.iconSize
    property alias fill: symbol.fill
    property alias font: symbol.font
    property color colSymbol: Appearance.colors.colOnSecondaryContainer
    property real padding: 6

    color: Appearance.colors.colSecondaryContainer
    shape: MaterialShape.Shape.Square
    implicitSize: Math.max(symbol.implicitWidth, symbol.implicitHeight) + padding * 2

    readonly property color effectiveSymbolColor: ColorUtils.ensureReadable(
        root.colSymbol,
        ColorUtils.compositeOver(root.color, Appearance.colors.colLayer1Base),
        4.5)

    MaterialSymbol {
        id: symbol
        anchors.centerIn: parent
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        color: root.effectiveSymbolColor
    }
}
