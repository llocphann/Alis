pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets

ColumnLayout {
    id: root
    property var participant: (parent && parent.hostParticipant !== undefined) ? parent.hostParticipant : null
    property string outputName: ""
    property string kind: ""
    readonly property bool verticalEdge: {
        const edge = String(root.participant?.edge ?? "")
        return edge === "left" || edge === "right"
    }
    readonly property string indicatorKind:
        root.kind.length > 0 ? root.kind : GlobalStates.abyssOsdKind
    readonly property var output:
        Quickshell.screens.find(s => s.name === outputName) ?? null
    readonly property var activeKinds: {
        // Layout previews and explicit hosts select one indicator independently
        // of live desktop OSD leases. The ordinary shared host leaves kind empty.
        if (root.kind.length > 0)
            return [root.kind]
        if (GlobalStates.abyssOsdKind === "voiceSearch")
            return ["voiceSearch"]
        if (GlobalStates.osdMediaOpen)
            return ["media"]
        const kinds=[]
        if (GlobalStates.osdVolumeOpen) kinds.push("volume")
        if (GlobalStates.osdBrightnessOpen) kinds.push("brightness")
        if (GlobalStates.osdMicOpen) kinds.push("mic")
        if (GlobalStates.osdKeyboardLayoutOpen) kinds.push("keyboardLayout")
        if (kinds.length === 0)
            kinds.push(root.indicatorKind)
        return kinds
    }
    property real _lastKnownItemWidth: Appearance.sizes.osdWidth
    property real _lastKnownItemHeight: 48
    readonly property real _measuredGroupWidth: {
        const active = root.verticalEdge ? indicatorColumn.implicitWidth : indicatorRow.implicitWidth
        if (active > 0)
            return active
        const itemW = Number(root.primaryIndicator?.implicitWidth ?? 0)
        const baseW = itemW > 0 ? itemW : root._lastKnownItemWidth
        const count = Math.max(1, root.activeKinds.length)
        return root.verticalEdge ? baseW : (baseW * count + 10 * Math.max(0, count - 1))
    }
    readonly property real _measuredGroupHeight: {
        const active = root.verticalEdge ? indicatorColumn.implicitHeight : indicatorRow.implicitHeight
        if (active > 0)
            return active
        const itemH = Number(root.primaryIndicator?.implicitHeight ?? 0)
        const baseH = itemH > 0 ? itemH : root._lastKnownItemHeight
        const count = Math.max(1, root.activeKinds.length)
        return root.verticalEdge ? (baseH * count + 8 * Math.max(0, count - 1)) : baseH
    }
    readonly property real desiredWidth:
        Math.max(root._measuredGroupWidth, message.visible ? message.implicitWidth : 0)
    readonly property real desiredHeight:
        root._measuredGroupHeight + (message.visible ? message.implicitHeight + spacing : 0)
    implicitWidth: desiredWidth
    implicitHeight: desiredHeight
    spacing: 8

    component IndicatorHost: Loader {
        required property string indicatorKind
        Layout.alignment: Qt.AlignVCenter
        source: "../../onScreenDisplay/indicators/"
            +({volume:"Volume",brightness:"Brightness",mic:"Mic",
                media:"Media",mediaOsd:"Media",keyboardLayout:"KeyboardLayout",
                voiceSearch:"VoiceSearch"}[indicatorKind] ?? "Volume")
            +"Indicator.qml"
        onImplicitWidthChanged: if (implicitWidth > 0) root._lastKnownItemWidth = implicitWidth
        onImplicitHeightChanged: if (implicitHeight > 0) root._lastKnownItemHeight = implicitHeight
        onLoaded: {
            if (item.connectedSurface !== undefined)
                item.connectedSurface = true
            if (indicatorKind === "brightness" && item.screen !== undefined)
                item.screen = Qt.binding(() =>
                    root.output ?? root.QsWindow.window?.screen)
            if (implicitWidth > 0)
                root._lastKnownItemWidth = implicitWidth
            if (implicitHeight > 0)
                root._lastKnownItemHeight = implicitHeight
        }
    }

    RowLayout {
        id: indicatorRow
        visible: !root.verticalEdge
        Layout.alignment: Qt.AlignHCenter
        spacing: 10

        Repeater {
            id: indicators
            model: !root.verticalEdge ? root.activeKinds : []
            onItemAdded: (index, item) => { if (index === 0) root.primaryIndicator = item }
            onItemRemoved: (index, item) => { if (root.primaryIndicator === item) root.primaryIndicator = null }
            delegate: IndicatorHost {
                required property var modelData
                indicatorKind: String(modelData ?? "")
            }
        }
    }

    ColumnLayout {
        id: indicatorColumn
        visible: root.verticalEdge
        Layout.alignment: Qt.AlignHCenter
        spacing: 8

        Repeater {
            id: verticalIndicators
            model: root.verticalEdge ? root.activeKinds : []
            onItemAdded: (index, item) => { if (index === 0) root.primaryIndicator = item }
            onItemRemoved: (index, item) => { if (root.primaryIndicator === item) root.primaryIndicator = null }
            delegate: IndicatorHost {
                required property var modelData
                Layout.alignment: Qt.AlignHCenter
                indicatorKind: String(modelData ?? "")
            }
        }
    }

    // The first mature indicator is also exposed to host behavior fixtures.
    property var primaryIndicator: null
    readonly property var feature: primaryIndicator?.item ?? null

    StyledText {
        id: message
        Layout.fillWidth: true
        visible: GlobalStates.abyssOsdMessage.length > 0
            && root.activeKinds.includes("volume")
        text: GlobalStates.abyssOsdMessage
        color: Appearance.colors.colError
        wrapMode: Text.WordWrap
    }
}
