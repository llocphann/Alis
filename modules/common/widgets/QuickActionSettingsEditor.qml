import QtQuick
import QtQuick.Layouts
import qs
import qs.services
import qs.modules.common

ColumnLayout {
    id: root
    Layout.fillWidth: true
    spacing: 6

    property bool instanceMode: false
    property var instanceConfig: null
    signal instanceUpdated(var nextConfig)

    readonly property int rowHeight: root.instanceMode ? 32 : 38
    readonly property var defaultOrder: [
        "screenSnip","screenRecord","colorPicker","keyboard",
        "keyboardLayout","mic","screenCast","darkMode","performance","utilities"
    ]
    function _effectiveUtilConfig(): var {
        const globalCfg = Config.options?.bar?.utilButtons ?? ({})
        if (!root.instanceMode || !root.instanceConfig || typeof root.instanceConfig !== "object")
            return globalCfg
        return Object.assign({}, globalCfg, root.instanceConfig)
    }
    readonly property var actionOrder: {
        void Config.revision
        void root.instanceConfig
        const configured = root._effectiveUtilConfig()?.order ?? []
        const result = []
        for (const id of configured) {
            if (root.defaultOrder.includes(id) && !result.includes(id))
                result.push(id)
        }
        for (const id of root.defaultOrder)
            if (!result.includes(id)) result.push(id)
        return result
    }
    readonly property var activeActions: {
        void Config.revision
        void root.instanceConfig
        return root.actionOrder.filter(id => root.configuredVisible(id))
    }
    readonly property var unusedActions: {
        void Config.revision
        void root.instanceConfig
        return root.actionOrder.filter(id => !root.configuredVisible(id))
    }

    property var dragInfo: null
    property int dropIndex: -1
    readonly property bool dragging: dragInfo !== null
    property bool _suppressChangeSignals: false
    signal beforeChange()
    signal afterChange()

    function actionLabel(id): string {
        const labels = {
            screenSnip:"Screenshot",screenRecord:"Screen record",
            colorPicker:"Color picker",
            keyboard:"On-screen keyboard",keyboardLayout:"Keyboard layout",
            mic:"Microphone",screenCast:"Screen cast",
            darkMode:"Dark / light mode",performance:"Power profile",
            utilities:"Utilities"
        }
        const source = labels[id] ?? id
        const translated = Translation.tr(source)
        return String(translated ?? "").trim().length > 0 ? translated : source
    }

    function actionIcon(id): string {
        const icons = {
            screenSnip:"screenshot_region",screenRecord:"screen_record",
            colorPicker:"colorize",
            keyboard:"keyboard",keyboardLayout:"language",
            mic:"mic",screenCast:"cast",
            darkMode:"dark_mode",performance:"speed",
            utilities:"tune"
        }
        return icons[id] ?? "widgets"
    }

    function configuredVisible(id): bool {
        const cfg = root._effectiveUtilConfig()
        switch (id) {
        case "screenSnip": return cfg?.showScreenSnip ?? true
        case "screenRecord": return cfg?.showScreenRecord ?? true
        case "colorPicker": return cfg?.showColorPicker ?? false
        case "keyboard": return cfg?.showKeyboardToggle ?? true
        case "keyboardLayout": return cfg?.showKeyboardLayoutSwitch ?? false
        case "mic": return cfg?.showMicToggle ?? false
        case "screenCast": return cfg?.showScreenCast ?? false
        case "darkMode": return cfg?.showDarkModeToggle ?? true
        case "performance": return cfg?.showPerformanceProfileToggle ?? false
        case "utilities": return cfg?.showUtilitiesLauncher ?? true
        default: return true
        }
    }

    function visibilityKey(id): string {
        const keys = {
            screenSnip:"showScreenSnip",screenRecord:"showScreenRecord",
            colorPicker:"showColorPicker",
            keyboard:"showKeyboardToggle",keyboardLayout:"showKeyboardLayoutSwitch",
            mic:"showMicToggle",screenCast:"showScreenCast",
            darkMode:"showDarkModeToggle",performance:"showPerformanceProfileToggle",
            utilities:"showUtilitiesLauncher"
        }
        return keys[id] ?? ""
    }

    function visibilityPath(id): string {
        return "bar.utilButtons." + root.visibilityKey(id)
    }

    function setActionVisible(id, visible): void {
        const key = root.visibilityKey(id)
        if (!key)
            return
        if (root.instanceMode) {
            if (!root._suppressChangeSignals)
                root.beforeChange()
            const patch = ({})
            patch[key] = visible
            root.instanceUpdated(patch)
            if (!root._suppressChangeSignals)
                root.afterChange()
            return
        }
        const path = root.visibilityPath(id)
        if (!root._suppressChangeSignals)
            root.beforeChange()
        Config.setNestedValue(path, visible)
        if (!root._suppressChangeSignals)
            root.afterChange()
    }

    function removeAction(id): void {
        root.setActionVisible(id, false)
    }

    function addAction(id): void {
        if (root.configuredVisible(id))
            return
        root.beforeChange()
        root._suppressChangeSignals = true
        try {
            const next = root.activeActions.filter(actionId => actionId !== id)
                .concat([id], root.unusedActions.filter(actionId => actionId !== id))
            if (root.instanceMode) {
                const key = root.visibilityKey(id)
                const patch = { order: next }
                if (key)
                    patch[key] = true
                root.instanceUpdated(patch)
            } else {
                Config.setNestedValue("bar.utilButtons.order", next)
                root.setActionVisible(id, true)
            }
        } finally {
            root._suppressChangeSignals = false
        }
        root.afterChange()
    }

    function commitDrop(): void {
        if (!root.dragInfo || root.dropIndex < 0) {
            root.dragInfo = null
            root.dropIndex = -1
            return
        }
        const active = root.activeActions.slice()
        const from = root.dragInfo.index
        const to = root.dropIndex
        root.dragInfo = null
        root.dropIndex = -1
        if (from >= 0 && from < active.length && to >= 0 && to < active.length && from !== to) {
            root.beforeChange()
            const moved = active.splice(from, 1)[0]
            active.splice(to, 0, moved)
            const next = active.concat(root.unusedActions)
            if (root.instanceMode)
                root.instanceUpdated({ order: next })
            else
                Config.setNestedValue("bar.utilButtons.order", next)
            root.afterChange()
        }
    }

    Rectangle {
        Layout.fillWidth: true
        implicitHeight: root.unusedActions.length > 0 ? 42 : 0
        visible: root.unusedActions.length > 0
        radius: Appearance.rounding.small
        color: Appearance.colors.colLayer1
        border.width: 1
        border.color: Appearance.colors.colLayer0Border

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 8
            anchors.rightMargin: 6
            spacing: 6

            StyledText {
                text: Translation.tr("Unused")
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
            }

            ListView {
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                orientation: ListView.Horizontal
                spacing: 4
                clip: true
                model: root.unusedActions

                delegate: RippleButton {
                    id: unusedActionButton
                    required property var modelData
                    required property int index
                    readonly property string actionId: String(modelData ?? "")
                    width: 32
                    height: 32
                    buttonRadius: Appearance.rounding.full
                    Accessible.name: Translation.tr("Add to Quick Actions")
                        + ": " + root.actionLabel(actionId)
                    onClicked: root.addAction(actionId)

                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: root.actionIcon(unusedActionButton.actionId)
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer1
                    }

                    StyledToolTip {
                        text: Translation.tr("Add to Quick Actions")
                            + " · " + root.actionLabel(unusedActionButton.actionId)
                    }
                }
            }
        }
    }

    Repeater {
        model: root.activeActions

        delegate: Item {
            id: slot
            required property var modelData
            required property int index
            readonly property string actionId: String(modelData ?? "")
            Layout.fillWidth: true
            implicitHeight: root.rowHeight
            clip: false

            DropArea {
                anchors.fill: parent
                enabled: root.dragging
                onEntered: drag => {
                    if (drag.source && drag.source.actionId !== slot.actionId)
                        root.dropIndex = slot.index
                }
            }

            Rectangle {
                id: row
                property string actionId: slot.actionId
                width: slot.width
                height: root.rowHeight
                x: 0
                y: 0
                z: handle.drag.active ? 100 : 1
                radius: Appearance.rounding.small
                color: handle.containsMouse || handle.drag.active
                    ? Appearance.colors.colLayer1Hover : Appearance.colors.colLayer1
                border.width: root.dropIndex === slot.index && root.dragging ? 1 : 0
                border.color: Appearance.colors.colPrimary
                Drag.active: handle.drag.active
                Drag.source: row
                Drag.hotSpot.x: width / 2
                Drag.hotSpot.y: height / 2

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 6
                    spacing: 8

                    Item {
                        implicitWidth: 28
                        implicitHeight: 28

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "drag_indicator"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colSubtext
                        }

                        MouseArea {
                            id: handle
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: drag.active ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                            drag.target: row
                            drag.axis: Drag.YAxis
                            drag.minimumY: -slot.index * (root.rowHeight + root.spacing)
                            drag.maximumY: (root.activeActions.length - slot.index - 1)
                                * (root.rowHeight + root.spacing)
                            onPressed: {
                                root.dragInfo = {id: slot.actionId, index: slot.index}
                                root.dropIndex = slot.index
                            }
                            onReleased: {
                                row.Drag.drop()
                                row.y = 0
                                root.commitDrop()
                            }
                            onCanceled: {
                                root.dragInfo = null
                                root.dropIndex = -1
                                row.y = 0
                            }
                        }
                    }

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: root.actionIcon(slot.actionId)
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colOnLayer1
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: root.actionLabel(slot.actionId)
                        color: Appearance.colors.colOnLayer1
                        font.pixelSize: root.instanceMode
                            ? Appearance.font.pixelSize.smaller
                            : Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }

                    RippleButton {
                        implicitWidth: 30
                        implicitHeight: 30
                        buttonRadius: Appearance.rounding.full
                        Accessible.name: Translation.tr("Remove from Quick Actions")
                        onClicked: root.removeAction(slot.actionId)

                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            text: "remove_circle"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colSubtext
                        }

                        StyledToolTip {
                            text: Translation.tr("Remove from Quick Actions")
                        }
                    }
                }
            }
        }
    }
}
