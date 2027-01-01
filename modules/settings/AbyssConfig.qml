import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.settings
ContentPage {
    id: root
    property var sections: ["surface","interaction","performance","waves"]
    property string barSection: "modules"
    property string sidebarSection: "general"
    settingsPageIndex: 2
    settingsPageName: Translation.tr("Screen Edges")
    readonly property bool twoColumnModulesBar: root.sections.length === 2
        && root.sections.includes("modules") && root.sections.includes("bar")
    readonly property bool twoColumnPopups: root.sections.length === 1
        && root.sections[0] === "popups"
    readonly property real sharedModulesHeight: twoColumnGrid.columns === 2
        ? Math.max(controls.modulesCardImplicitHeight, moduleSettings.item?.modulesCardImplicitHeight ?? 0)
        : 0
    readonly property real sharedPopupsHeight: root.twoColumnPopups
        ? Math.max(controls.popupsCardImplicitHeight, rightPopupsColumn.implicitHeight)
        : 0
    property alias activeSection: controls.activeSection
    readonly property bool showingExternalLoader: !root.twoColumnModulesBar
        && ((controls.activeSection === "bar" && root.sections.includes("bar"))
            || (controls.activeSection === "modules" && root.sections.includes("modules"))
            || controls.activeSection === "sidebars")
    property string _pendingEmbeddedSectionScroll: ""
    property int _embeddedScrollRetries: 0

    Component.onCompleted: {
        if (!root.twoColumnModulesBar && !root.sections.includes("bar") && controls.activeSection === "bar")
            controls.activeSection = root.sections[0] ?? "surface"
    }

    onActiveSectionChanged: {
        if (!root.twoColumnModulesBar && !root.sections.includes("bar") && controls.activeSection === "bar") {
            controls.activeSection = root.sections[0] ?? "surface"
            return
        }
        root._scheduleCardTabsUpdate()
        barEqualizeTimer.restart()
    }

    function _embeddedCardTarget(sectionTitle: string): string {
        const lower = String(sectionTitle ?? "").toLowerCase().split(/[·›]/).pop().trim()
        const targetMap = {
            "workspaces": "workspaces & tray",
            "workspaces & tray": "workspaces & tray",
            "system tray": "workspaces & tray",
            "resources": "workspaces & tray",
            "module widths": "workspaces & tray",
            "pacman": "workspaces & tray",
            "quick actions": "quick actions",
            "utility buttons": "quick actions",
            "modules": "quick actions",
            "bar modules": "quick actions",
            "media": "quick actions",
            "behavior": "quick actions",
            "behavior & clock": "quick actions",
            "clock": "quick actions",
            "module behavior": "quick actions"
        }
        return targetMap[lower] ?? ""
    }

    function _scrollToEmbeddedSection(sectionTitle: string): bool {
        const lower = String(sectionTitle ?? "").toLowerCase().split(/[·›]/).pop().trim()
        const mappedTarget = root._embeddedCardTarget(lower)
        const target = mappedTarget || lower
        if (!target || !moduleSettings.item) {
            if (mappedTarget)
                root._pendingEmbeddedSectionScroll = lower
            return false
        }
        const cards = moduleSettings.item._registeredCards ?? []
        let match = null
        for (let i = 0; i < cards.length; i++) {
            const c = cards[i]
            if (!c || !c.visible)
                continue
            const ct = String(c.title ?? "").toLowerCase().trim()
            if (ct === target || ct === lower || (ct && (ct.indexOf(target) >= 0 || ct.indexOf(lower) >= 0))) {
                match = c
                break
            }
        }
        if (!match)
            return false
        let hasEarlierVisibleSibling = false
        const siblings = match.parent?.children ?? []
        for (let s = 0; s < siblings.length; s++) {
            const sib = siblings[s]
            if (sib === match)
                break
            if (sib && sib.visible && (sib.height > 1 || sib.implicitHeight > 1)) {
                hasEarlierVisibleSibling = true
                break
            }
        }
        const contentNotReady = root.contentHeight <= root.height
            && (moduleSettings.item?.implicitHeight ?? 0) > root.height
        if ((hasEarlierVisibleSibling && match.y <= 0.5) || contentNotReady) {
            if (root._embeddedScrollRetries < 6) {
                root._embeddedScrollRetries++
                root._pendingEmbeddedSectionScroll = lower
                embeddedScrollTimer.restart()
            }
            return false
        }
        const mapped = match.mapToItem(root.contentColumn, 0, 0)
        const targetY = Math.max(0, root.contentColumn.y + (mapped ? mapped.y : 0) - 10)
        const maxY = root.interactive ? Math.max(0, root.contentHeight - root.height) : 0
        root.contentY = Math.min(targetY, maxY)
        root._pendingEmbeddedSectionScroll = ""
        root._embeddedScrollRetries = 0
        return true
    }

    function scrollToIrisSection(titleOrKey): bool {
        const needle = String(titleOrKey ?? "").trim()
        if (!needle || root.embedded)
            return false
        if (root.showingExternalLoader)
            return root._scrollToEmbeddedSection(needle)
        const lower = needle.toLowerCase()
        const groups = root.irisSectionGroups || []
        let match = null
        for (let i = 0; i < groups.length; i++) {
            const g = groups[i]
            if (!g) continue
            if (String(g.key || "").toLowerCase() === lower || String(g.title || "").toLowerCase() === lower) {
                match = g
                break
            }
        }
        if (!match) {
            for (let j = 0; j < groups.length; j++) {
                const gj = groups[j]
                if (!gj) continue
                if (String(gj.title || "").toLowerCase().indexOf(lower) >= 0) {
                    match = gj
                    break
                }
            }
        }
        if (!match || !match.targetItem || !match.targetItem.visible)
            return false
        const mapped = match.targetItem.mapToItem(root.contentColumn, 0, 0)
        const targetY = Math.max(0, root.contentColumn.y + (mapped ? mapped.y : 0) - 10)
        const maxY = root.interactive ? Math.max(0, root.contentHeight - root.height) : 0
        root.contentY = Math.min(targetY, maxY)
        return true
    }

    function activateSection(section: string): void {
        const raw = String(section ?? "").trim()
        const lower = raw.toLowerCase()
        if (lower === "editmode" || lower === "edit mode" || lower === "editor" || lower === "live editor") {
            const target = root.twoColumnModulesBar
                ? "bar"
                : (root.sections.includes("surface") ? "surface" : (root.sections[0] ?? "surface"))
            activeSection = target
            if (target === "bar" && moduleSettings.item)
                moduleSettings.item.activeSection = root.barSection
            return
        }
        activateSettingsSearchSection(raw)
    }

    function activateSettingsSearchSection(section: string): void {
        const label = String(section).toLowerCase().split(/[·›]/).pop().trim()
        const fallbackEditor = root.twoColumnModulesBar ? "bar" : "surface"
        const aliases = {"live editor": fallbackEditor, "editor": fallbackEditor, "editmode": fallbackEditor,
            "customization stage (edit mode)": fallbackEditor, "customization stage": fallbackEditor, "edit mode": fallbackEditor,
            "appearance & layout":"surface", "sizing & surface":"surface", "screen edge":"surface",
            "modules":"bar", "bar modules":"bar", "utility buttons":"bar", "quick actions":"bar", "workspaces & tray":"bar",
            "behavior":"bar", "clock":"bar", "behavior & clock":"bar", "module behavior":"bar", "media":"bar",
            "system tray":"bar", "workspaces":"bar", "resources":"bar", "pacman":"bar",
            "bar module layout": fallbackEditor, "shell layout": fallbackEditor,
            "left sidebar":"sidebars", "right sidebar":"sidebars", "opening":"sidebars", "sidebar":"sidebars", "general":"sidebars", "left":"sidebars",
            "right":"sidebars", "open":"sidebars", "media & content":"sidebars",
            "notifications":"popups", "notification center":"popups"}
        const value = aliases[label] ?? label
        if (["surface","waves","modules","bar","sidebars","popups","interaction","performance"].includes(value)) {
            if (value === "bar" && !root.twoColumnModulesBar && !root.sections.includes("bar")) {
                SettingsPageRegistry.openAbyssLayoutEditor()
                return
            }
            root.barSection = "modules"
            root.sidebarSection = ({"left sidebar":"left","right sidebar":"right","media & content":"media","opening":"open"}[label] ?? (["general","left","right","media","open"].includes(label) ? label : "general"))
            root._embeddedScrollRetries = 0
            if (value === "bar" && label !== "bar" && label !== "modules") {
                root._pendingEmbeddedSectionScroll = label
            } else {
                root._pendingEmbeddedSectionScroll = ""
            }
            activeSection = value
            if (value === "bar" && moduleSettings.item) {
                moduleSettings.item.activeSection = root.twoColumnModulesBar ? "modules" : root.barSection
                if (root._pendingEmbeddedSectionScroll.length > 0)
                    embeddedScrollTimer.restart()
            }
            if (value === "sidebars" && sidebarSettings.item)
                sidebarSettings.item.activeSection = root.sidebarSection
        }
    }
    Timer {
        id: embeddedScrollTimer
        interval: 80
        repeat: false
        onTriggered: {
            if (root._pendingEmbeddedSectionScroll.length > 0)
                root._scrollToEmbeddedSection(root._pendingEmbeddedSectionScroll)
        }
    }
    Timer {
        id: barEqualizeTimer
        interval: 0
        repeat: false
        onTriggered: root._syncBarColumnHeights()
    }

    function _collectVisibleCards(rootItem) {
        var cards = []
        if (!rootItem)
            return cards
        function walk(node) {
            if (!node)
                return
            if (node._bentoExtraHeight !== undefined && node.naturalCardImplicitHeight !== undefined && node.visible) {
                cards.push(node)
                return
            }
            var ch = node.children || []
            for (var i = 0; i < ch.length; i++)
                walk(ch[i])
        }
        walk(rootItem)
        return cards
    }

    function _syncBarColumnHeights(): void {
        if (!root.twoColumnModulesBar)
            return
        var leftCards = root._collectVisibleCards(behaviorSettings.item)
        var rightCards = root._collectVisibleCards(moduleSettings.item)
        var allCards = leftCards.concat(rightCards)
        for (var k = 0; k < allCards.length; k++) {
            if (allCards[k]._bentoExtraHeight !== 0)
                allCards[k]._bentoExtraHeight = 0
        }
    }

    onTargetBentoHeightChanged: if (root.twoColumnModulesBar) barEqualizeTimer.restart()

    GridLayout {
        id: twoColumnGrid
        Layout.fillWidth: true
        columns: (root.twoColumnModulesBar && width >= 620) ? 2 : 1
        uniformCellWidths: columns === 2
        columnSpacing: 14
        rowSpacing: SettingsMaterialPreset.pageSpacing
        onColumnsChanged: if (root.twoColumnModulesBar) barEqualizeTimer.restart()

        ColumnLayout {
            id: leftModulesColumn
            visible: root.twoColumnModulesBar || !root.showingExternalLoader
            Layout.preferredWidth: root.twoColumnModulesBar ? 1 : root.contentColumn.width
            Layout.minimumWidth: (!root.twoColumnModulesBar && visible) ? root.contentColumn.width : 0
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: 0

            AbyssStyleSettings {
                id: controls
                visible: !root.twoColumnModulesBar && !root.showingExternalLoader
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                modulesCardMinHeight: 0
                popupsCardMinHeight: 0
                hostPageHeight: root.height
                hostSubTabCount: root._subTabItems.length
                hostTargetBentoHeight: root.targetBentoHeight
                sections: root.sections
                activeSection: root.sections[0]
            }
            Loader {
                id: behaviorSettings
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                Layout.preferredHeight: item?.implicitHeight ?? 0
                visible: active
                asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                active: root.twoColumnModulesBar
                source: "BarConfig.qml"
                onLoaded: {
                    item.embedded = true
                    item.settingsPageIndex = root.settingsPageIndex
                    item.activeSection = "behavior"
                    item.abyssCardFilter = "behavior_and_quick_actions"
                    barEqualizeTimer.restart()
                }
            }
        }
        Loader {
            id: moduleSettings
            Layout.preferredWidth: root.twoColumnModulesBar ? 1 : root.contentColumn.width
            Layout.minimumWidth: (!root.twoColumnModulesBar && active) ? root.contentColumn.width : 0
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            Layout.preferredHeight: item?.implicitHeight ?? 0
            visible: active
            asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
            active: root.twoColumnModulesBar
                || (root.sections.includes("bar") && controls.activeSection === "bar")
                || (root.sections.includes("modules") && controls.activeSection === "modules")
            sourceComponent: Component {
                BarConfig {
                    embedded: true
                    settingsPageIndex: root.settingsPageIndex
                    activeSection: root.twoColumnModulesBar ? "modules" : root.barSection
                    abyssCardFilter: root.twoColumnModulesBar ? "workspaces_and_tray" : ""
                    modulesCardMinHeight: 0
                }
            }
            onLoaded: {
                barEqualizeTimer.restart()
                root._scheduleCardTabsUpdate()
                if (root._pendingEmbeddedSectionScroll.length > 0)
                    embeddedScrollTimer.restart()
            }
        }
        ColumnLayout {
            id: rightPopupsColumn
            Layout.fillHeight: false
            Layout.maximumHeight: implicitHeight
            visible: controls.activeSection === "popups"
            Layout.preferredWidth: 1
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            spacing: SettingsMaterialPreset.pageSpacing

            Loader {
                id: popupNotificationSettings
                Layout.fillHeight: false
                Layout.maximumHeight: item?.implicitHeight ?? 0
                Layout.fillWidth: true
                Layout.alignment: Qt.AlignTop
                Layout.preferredHeight: item?.implicitHeight ?? 0
                visible: active
                asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
                active: controls.activeSection === "popups"
                source: "InterfaceConfig.qml"
                onLoaded: {
                    item.embedded = true
                    item.settingsPageIndex = root.settingsPageIndex
                    item.activeSection = "notifications"
                    item.notificationsCardMinHeight = 0
                }
            }
        }
    }
    Loader {
        id: sidebarSettings
        Layout.fillWidth: true
        Layout.preferredHeight: item?.implicitHeight ?? 0
        visible: active
        asynchronous: status !== Loader.Ready && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        active: controls.activeSection === "sidebars"
        source: "SidebarsConfig.qml"
        onLoaded: { item.embedded = true; item.activeSection = root.sidebarSection }
    }
}
