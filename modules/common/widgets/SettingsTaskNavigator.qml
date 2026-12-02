pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.modules.common

Item {
    id: root

    property string icon: "tune"
    property string title: ""
    property string description: ""
    property string summary: ""
    property bool showTabBar: true
    property bool showSummary: false
    property bool showIntro: false
    property string currentValue: ""
    property var options: []
    property var searchAliases: ({})
    property bool highContrastSelection: false
    property bool activeNavigator: true
    readonly property bool abyssTaskStyle: Config.options?.panelFamily === "abyss"
    readonly property bool _hasVisibleContent: false
    property var _hostedPage: null
    readonly property bool _hostedByPage: root._hostedPage !== null

    signal selected(string value)

    implicitWidth: root._hostedByPage ? 0 : taskBarHost.implicitWidth
    implicitHeight: root._hostedByPage ? 0 : taskBarHost.implicitHeight
    Layout.fillWidth: true
    Layout.preferredHeight: root._hostedByPage ? 0 : taskBarHost.implicitHeight
    Layout.maximumHeight: root._hostedByPage ? 0 : Number.POSITIVE_INFINITY
    opacity: root._hostedByPage ? 0 : 1
    clip: root._hostedByPage

    function _normalizeSearchLabel(value): string {
        return String(value || "")
            .toLowerCase()
            .split(/[·›]/)
            .map(part => part.trim())
            .filter(part => part.length > 0)
            .pop() || ""
    }

    function resolveSearchSection(section): string {
        const label = _normalizeSearchLabel(section)
        if (!label.length)
            return ""
        const aliased = searchAliases?.[label]
        if (aliased !== undefined)
            return String(aliased)
        for (let i = 0; i < options.length; ++i) {
            const option = options[i] ?? ({})
            if (_normalizeSearchLabel(option.displayName) === label
                    || _normalizeSearchLabel(option.value) === label)
                return String(option.value ?? "")
        }
        return ""
    }

    function activateSearchSection(section): bool {
        const value = resolveSearchSection(section)
        if (!value.length)
            return false
        root.selected(value)
        const page = _findSettingsPage()
        if (page && typeof page.syncTaskNavigatorSelection === "function") {
            page.syncTaskNavigatorSelection(value)
        }
        return true
    }

    function _findSettingsPage(): var {
        let item = root.parent
        while (item) {
            if (item.hasOwnProperty("settingsPageIndex")
                    && item.hasOwnProperty("settingsTaskNavigator"))
                return item
            item = item.parent
        }
        return null
    }

    function _notifyPage(): void {
        const page = _findSettingsPage()
        if (!page)
            return
        if (typeof page.syncTaskNavigatorSelection === "function") {
            page.syncTaskNavigatorSelection(root.currentValue)
        }
        if (typeof page.notifyCardEligibilityChanged === "function") {
            page.notifyCardEligibilityChanged()
        }
    }

    onCurrentValueChanged: root._notifyPage()
    onOptionsChanged: root._notifyPage()
    onVisibleChanged: root._notifyPage()
    onShowTabBarChanged: root._notifyPage()

    Component.onCompleted: {
        const page = _findSettingsPage()
        root._hostedPage = page
        if (!page)
            return
        const isTopLevel = root.parent === page.pageBodyColumn || root.parent === page.navigatorHeaderHost
        const current = page.settingsTaskNavigator
        const currentActive = current && current.visible && current.showTabBar && (current.options?.length ?? 0) > 1
        const rootActive = root.showTabBar && (root.options?.length ?? 0) > 1
        if (!current || (isTopLevel && (rootActive || !currentActive))) {
            page.settingsTaskNavigator = root
        }
        root._notifyPage()
    }

    Component.onDestruction: {
        const page = root._hostedPage ?? _findSettingsPage()
        if (page && page.settingsTaskNavigator === root)
            page.settingsTaskNavigator = null
        root._hostedPage = null
    }

    Item {
        id: taskBarHost
        visible: root.options.length > 0
        implicitWidth: root.width
        width: root.width
        implicitHeight: taskOptions.implicitHeight + padding * 2
        readonly property real padding: root.abyssTaskStyle ? SettingsMaterialPreset.taskTabPadding : 0
        readonly property color introCardColor: root.abyssTaskStyle ? SettingsMaterialPreset.cardColor : Appearance.colors.colLayer1

        Rectangle {
            id: settingsTaskRail
            objectName: "settingsTaskRail"
            x: root.abyssTaskStyle ? Math.round((parent.width - width) / 2) : 0
            y: 0
            width: root.abyssTaskStyle
                ? Math.min(parent.width, Math.ceil(taskOptions.implicitWidth) + parent.padding * 2)
                : parent.width
            height: parent.height
            visible: root.abyssTaskStyle
            color: SettingsMaterialPreset.taskRailColor
            radius: SettingsMaterialPreset.taskRailRadius
        }

        ConfigSelectionArray {
            id: taskOptions
            objectName: "settingsTaskOptions"
            anchors.left: settingsTaskRail.left
            anchors.right: settingsTaskRail.right
            anchors.margins: parent.padding
            y: parent.padding
            currentValue: root.currentValue
            options: root.options
            taskNavigation: true
            useAbyssPillShape: false
            highContrastSelection: root.highContrastSelection
            onSelected: value => root.selected(value)
        }
    }
}
