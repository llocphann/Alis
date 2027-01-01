import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

/**
 * ActionModeView — Full keyboard-navigable action panel for the overview.
 *
 * Replaces normal search results when the user types the action prefix ("/").
 * Shows categorized actions from GlobalActions + live package search results.
 *
 * Keyboard navigation:
 *   - Up/Down: navigate items
 *   - Enter: execute selected action
 *   - Tab/Shift+Tab: cycle category tabs
 *   - Typing: fuzzy filter all actions
 */
Item {
    id: root
    property string query: ""
    property int selectedCategoryIndex: 0
    // Entering action mode ("/") always starts on "All" (index 0) so the query
    // is never silently filtered by a category left selected from a previous
    // session — the user no longer has to Tab back to "All" to capture input.
    onVisibleChanged: if (visible) selectedCategoryIndex = 0
    property real availableHeight: Number.POSITIVE_INFINITY
    readonly property var categoryList: [
        { id: "all",        label: Translation.tr("All"),        icon: "apps" },
        { id: "system",     label: Translation.tr("System"),     icon: "settings_suggest" },
        { id: "appearance", label: Translation.tr("Appearance"), icon: "palette" },
        { id: "tools",      label: Translation.tr("Tools"),      icon: "build" },
        { id: "media",      label: Translation.tr("Media"),      icon: "headphones" },
        { id: "settings",   label: Translation.tr("Settings"),   icon: "tune" },
    ]
    readonly property string selectedCategory: categoryList[selectedCategoryIndex]?.id ?? "all"

    // Package search trigger detection
    readonly property bool isPackageInstall: query.toLowerCase().startsWith("install ")
    readonly property bool isPackageRemove: query.toLowerCase().startsWith("remove ")
    readonly property bool isPackageSearch: query.toLowerCase().startsWith("search ")
    readonly property bool isPackageQuery: isPackageInstall || isPackageRemove || isPackageSearch
    readonly property string packageQuery: {
        if (isPackageInstall) return query.substring(8).trim()
        if (isPackageRemove) return query.substring(7).trim()
        if (isPackageSearch) return query.substring(7).trim()
        return ""
    }

    // Flat list of actionable items only (no headers — tabs handle categorization)
    readonly property var displayItems: {
        let items = []

        // Actions
        let actions = []
        if (root.query === "") {
            actions = selectedCategory === "all"
                ? GlobalActions.allActions
                : GlobalActions.listByCategory(selectedCategory)
        } else {
            actions = GlobalActions.fuzzyQuery(root.query)
            if (selectedCategory !== "all")
                actions = actions.filter(a => a.category === selectedCategory)
        }
        for (const a of actions) {
            items.push({
                type: "action",
                key: `action_${a.id}`,
                name: a.name,
                description: a.description ?? "",
                icon: a.icon ?? "settings",
                category: a.category ?? "",
                action: a
            })
        }

        // Package results
        if (root.isPackageQuery && PackageSearch.results.length > 0) {
            for (let i = 0; i < Math.min(PackageSearch.results.length, 30); i++) {
                const pkg = PackageSearch.results[i]
                items.push({
                    type: "package",
                    key: `pkg_${pkg.repo}_${pkg.name}`,
                    name: pkg.name,
                    description: pkg.description ?? "",
                    icon: pkg.installed ? "check_circle" : (root.isPackageRemove ? "delete" : "download"),
                    category: pkg.repo ?? "",
                    pkg: pkg
                })
            }
        }

        return items
    }

    readonly property bool showLoading: root.isPackageQuery && PackageSearch.searching
    readonly property bool showEmpty: displayItems.length === 0 && root.query !== "" && !showLoading

    onPackageQueryChanged: {
        if (root.packageQuery.length >= 2) {
            if (root.isPackageRemove) {
                PackageSearch.searchInstalled(root.packageQuery)
            } else {
                PackageSearch.search(root.packageQuery)
            }
        } else {
            PackageSearch.clear()
        }
    }

    Component.onDestruction: PackageSearch.clear()

    signal actionExecuted()
    signal returnToSearch()

    property int _prevCategoryIndex: 0
    property real _listSlideX: 0
    property real _listFadeOpacity: 1

    ParallelAnimation {
        id: tabSwitchAnim
        NumberAnimation {
            target: root
            property: "_listSlideX"
            to: 0
            duration: 165
            easing.type: Easing.OutCubic
        }
        NumberAnimation {
            target: root
            property: "_listFadeOpacity"
            to: 1
            duration: 165
            easing.type: Easing.OutCubic
        }
    }

    onSelectedCategoryIndexChanged: {
        const count = Math.max(1, root.categoryList.length)
        const fwd = (selectedCategoryIndex - _prevCategoryIndex + count) % count
        const dir = fwd <= count / 2 ? 1 : -1
        _prevCategoryIndex = selectedCategoryIndex
        if (categoryTabBar.currentIndex !== selectedCategoryIndex)
            categoryTabBar.currentIndex = selectedCategoryIndex
        actionList.contentY = 0
        if (actionList.count > 0)
            actionList.currentIndex = 0
        if (Appearance.animationsEnabled && root.visible) {
            tabSwitchAnim.stop()
            root._listSlideX = dir * 18
            root._listFadeOpacity = 0.38
            tabSwitchAnim.start()
        } else {
            root._listSlideX = 0
            root._listFadeOpacity = 1
        }
    }

    implicitWidth: mainColumn.implicitWidth
    // Keep a rock-solid expanded height across all category tabs so the
    // Headings & Category Tabs stay pinned in place and never hide, jump,
    // or get clipped above the top edge when switching between tabs.
    readonly property real stableExpandedHeight: Number.isFinite(availableHeight)
        ? Math.max(260, availableHeight)
        : Math.max(380, mainColumn.implicitHeight)
    implicitHeight: stableExpandedHeight

    function focusFirstItem(): void {
        if (actionList.count > 0) {
            actionList.currentIndex = 0
            actionList.forceActiveFocus()
        }
    }

    function stepSelection(step): bool {
        if (actionList.count <= 0)
            return false

        const baseIndex = actionList.currentIndex >= 0 ? actionList.currentIndex : (step > 0 ? -1 : 0)
        const targetIndex = Math.max(0, Math.min(baseIndex + step, actionList.count - 1))
        actionList.currentIndex = targetIndex
        return true
    }

    function syncCurrentActionItem(shouldFocus): void {
        if (actionList.count <= 0)
            return

        const targetIndex = actionList.currentIndex >= 0 ? Math.min(actionList.currentIndex, actionList.count - 1) : 0
        actionList.currentIndex = targetIndex

        if (!shouldFocus)
            return

        actionList.forceActiveFocus()
    }

    function executeCurrentOrFirst(): void {
        if (actionList.count <= 0)
            return

        const targetIndex = actionList.currentIndex >= 0 ? actionList.currentIndex : 0
        actionList.currentIndex = targetIndex
        if (!actionList.activeFocus)
            actionList.forceActiveFocus()

        const item = actionList.itemAtIndex(targetIndex)
        if (item && item.clicked) {
            item.clicked()
            return
        }

        Qt.callLater(() => {
            const delayedItem = actionList.itemAtIndex(targetIndex)
            if (delayedItem && delayedItem.clicked)
                delayedItem.clicked()
        })
    }

    function _executePackageActionStatic(pkg, isRemove): void {
        const name = pkg?.name ?? ""
        if (isRemove)
            PackageSearch.removePackage(name)
        else
            PackageSearch.installPackage(name, pkg?.isAur ?? false)
    }

    ColumnLayout {
        id: mainColumn
        anchors.fill: parent
        spacing: Appearance.sizes.spacingSmall

        // ── Persistent Category Tab Bar (never hides or jumps across tab switches) ──
        SecondaryTabBar {
            id: categoryTabBar
            objectName: "actionModeCategoryTabs"
            Layout.alignment: Qt.AlignHCenter
            Layout.fillWidth: false
            Layout.preferredWidth: Math.min(implicitWidth, Math.max(0, root.width - 24))
            Layout.topMargin: 8
            Layout.bottomMargin: 2
            indicatorPadding: 12
            bottomBorderVisible: false
            wheelNavigationEnabled: false
            currentIndex: root.selectedCategoryIndex
            onCurrentIndexChanged: if (root.selectedCategoryIndex !== currentIndex) root.selectedCategoryIndex = currentIndex

            Repeater {
                model: root.categoryList
                SecondaryTabButton {
                    buttonText: modelData.label
                    buttonIcon: modelData.icon
                    selected: categoryTabBar.currentIndex === index
                    width: implicitWidth
                }
            }
        }

        // ── Persistent Section Heading + Live Count + Package Command Hints ──
        RowLayout {
            id: categoryHeadingRow
            objectName: "actionModeCategoryHeading"
            Layout.fillWidth: true
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            Layout.topMargin: 2
            Layout.bottomMargin: 2
            spacing: 8

            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                text: root.categoryList[root.selectedCategoryIndex]?.icon ?? "apps"
                iconSize: 15
                color: Appearance.colors.colPrimary
            }

            StyledText {
                Layout.alignment: Qt.AlignVCenter
                text: (root.categoryList[root.selectedCategoryIndex]?.label ?? Translation.tr("All"))
                    + (root.selectedCategory === "all" ? (" " + Translation.tr("Commands")) : "")
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: countBadgeText.implicitWidth + 12
                implicitHeight: 18
                radius: 9
                color: Appearance.colors.colSecondaryContainer
                StyledText {
                    id: countBadgeText
                    anchors.centerIn: parent
                    text: String(root.displayItems.length)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnSecondaryContainer
                }
            }

            Item { Layout.fillWidth: true; Layout.minimumWidth: 0 }

            RowLayout {
                id: packageHints
                objectName: "actionModePackageHints"
                Layout.alignment: Qt.AlignVCenter
                spacing: 12
                visible: root.width >= 560 && (root.query === "" || root.query.length <= 3)

                Repeater {
                    model: [
                        { cmd: "install <pkg>", desc: Translation.tr("Install") },
                        { cmd: "remove <pkg>", desc: Translation.tr("Remove") },
                        { cmd: "search <pkg>", desc: Translation.tr("Search") },
                    ]
                    delegate: RowLayout {
                        spacing: 4
                        StyledText {
                            text: modelData.cmd
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.monospace
                            color: Appearance.colors.colPrimary
                            opacity: 0.78
                        }
                        StyledText {
                            text: modelData.desc
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                            opacity: 0.62
                        }
                    }
                }
            }
        }

        // ── Smooth-Transitioning Viewport for Action/Package List + States ──
        Item {
            id: actionListViewport
            objectName: "actionModeListViewport"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 120
            clip: true

            Item {
                id: actionListContent
                anchors.fill: parent
                opacity: root._listFadeOpacity
                transform: Translate { x: root._listSlideX }

                // ── Action/Package List ──
                ListView {
                    id: actionList
                    anchors.fill: parent
                    clip: true
                    topMargin: 6
                    bottomMargin: 8
                    spacing: 2
                    highlightMoveDuration: Appearance.animation.elementMoveFast.duration / 2
                    focus: true

                    model: root.displayItems

                    function stepCurrentSelection(step) {
                        return root.stepSelection(step)
                    }

                    function focusCurrentOrFirst() {
                        root.syncCurrentActionItem(true)
                    }

                    function activateCurrentOrFirst() {
                        root.executeCurrentOrFirst()
                    }

                    Connections {
                        target: root
                        function onQueryChanged() {
                            if (actionList.count > 0)
                                actionList.currentIndex = 0
                        }
                    }

            onActiveFocusChanged: {
                if (activeFocus && count > 0 && currentIndex < 0)
                    currentIndex = 0
            }

            Keys.onPressed: (event) => {
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    activateCurrentOrFirst()
                    event.accepted = true
                } else if (event.key === Qt.Key_Down) {
                    stepCurrentSelection(1)
                    event.accepted = true
                } else if (event.key === Qt.Key_Up) {
                    if (currentIndex > 0) {
                        stepCurrentSelection(-1)
                    } else {
                        root.returnToSearch()
                    }
                    event.accepted = true
                } else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Right) {
                    root.selectedCategoryIndex = (root.selectedCategoryIndex + 1) % root.categoryList.length
                    event.accepted = true
                } else if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Left) {
                    root.selectedCategoryIndex = (root.selectedCategoryIndex - 1 + root.categoryList.length) % root.categoryList.length
                    event.accepted = true
                } else if (event.key === Qt.Key_Escape) {
                    GlobalStates.overviewOpen = false
                    event.accepted = true
                }
            }

            // ── Delegate: RippleButton matching SearchItem style ──
            delegate: RippleButton {
                id: delegateBtn
                property var entry: modelData
                property bool isAction: entry?.type === "action"
                property bool isPackage: entry?.type === "package"
                property bool keyboardDown: false
                readonly property bool isCurrentItem: ListView.isCurrentItem
                readonly property bool isHighlighted: delegateBtn.isCurrentItem
                readonly property color normalTextColor: Appearance.colors.colOnLayer1
                readonly property color selectedTextColor: Appearance.colors.colOnLayer1
                readonly property color descriptionTextColor: delegateBtn.isHighlighted
                    ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                readonly property color selectedBackgroundColor: Appearance.colors.colLayer1
                readonly property color hoverBackgroundColor: Appearance.colors.colLayer1
                readonly property color pressedBackgroundColor: Appearance.colors.colLayer1Hover

                anchors.left: parent?.left
                anchors.right: parent?.right

                property int horizontalMargin: 10
                property int buttonHorizontalPadding: 10
                property int buttonVerticalPadding: 6

                implicitHeight: delegateRow.implicitHeight + buttonVerticalPadding * 2

                // Style tokens — exactly match SearchItem.qml
                buttonRadius: Appearance.rounding.normal
                colBackground: (delegateBtn.down || delegateBtn.keyboardDown)
                    ? delegateBtn.pressedBackgroundColor
                    : (delegateBtn.isHighlighted
                        ? delegateBtn.selectedBackgroundColor
                        : (delegateBtn.hovered ? delegateBtn.hoverBackgroundColor : "transparent"))
                colBackgroundHover: delegateBtn.hoverBackgroundColor
                colRipple: Appearance.colors.colLayer1Hover

                background {
                    anchors.fill: delegateBtn
                    anchors.leftMargin: delegateBtn.horizontalMargin
                    anchors.rightMargin: delegateBtn.horizontalMargin
                }

                PointingHandInteraction {}

                onClicked: {
                    // Capture values before closing overview (which destroys this component)
                    const capturedAction = isAction ? entry.action : null
                    const capturedPkg = isPackage ? entry.pkg : null
                    const capturedArgs = root.isPackageQuery ? root.packageQuery : root.query
                    const capturedIsRemove = root.isPackageRemove
                    root.actionExecuted()
                    GlobalStates.overviewOpen = false
                    if (capturedAction?.execute) {
                        capturedAction.execute(capturedArgs)
                    } else if (capturedPkg) {
                        root._executePackageActionStatic(capturedPkg, capturedIsRemove)
                    }
                }

                RowLayout {
                    id: delegateRow
                    spacing: 10
                    anchors.fill: parent
                    anchors.leftMargin: delegateBtn.horizontalMargin + delegateBtn.buttonHorizontalPadding
                    anchors.rightMargin: delegateBtn.horizontalMargin + delegateBtn.buttonHorizontalPadding

                    // Icon circle
                    Rectangle {
                        implicitWidth: 35
                        implicitHeight: 35
                        scale: delegateBtn.isHighlighted ? 1 : 0.96
                        radius: Appearance.rounding.full
                        Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve } }
                        color: {
                            if (isPackage && entry.pkg?.installed)
                                return ColorUtils.transparentize(Appearance.colors.colPrimary, 0.3)
                            return delegateBtn.isHighlighted
                                ? Appearance.colors.colLayer2Hover
                                : Appearance.colors.colSecondaryContainer
                        }

                        Behavior on color {
                            enabled: Appearance.animationsEnabled
                            ColorAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }

                        Behavior on scale {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementResize.duration
                                easing.type: Appearance.animation.elementResize.type
                                easing.bezierCurve: Appearance.animation.elementResize.bezierCurve
                            }
                        }

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: entry?.icon ?? "settings"
                            iconSize: Appearance.font.pixelSize.huge
                            fill: (isPackage && entry.pkg?.installed) ? 1 : 0
                            animateFill: true
                            color: {
                                if (isPackage && entry.pkg?.installed)
                                    return Appearance.colors.colPrimary
                                return delegateBtn.isHighlighted
                                    ? Appearance.colors.colPrimary
                                    : delegateBtn.normalTextColor
                            }
                            Behavior on color {
                                enabled: Appearance.animationsEnabled
                                ColorAnimation {
                                    duration: Appearance.animation.elementMoveFast.duration
                                    easing.type: Appearance.animation.elementMoveFast.type
                                    easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                                }
                            }
                        }
                    }

                    // Name + description
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.alignment: Qt.AlignVCenter
                        spacing: 0

                        // Category label (small, above name) for filtered "all" results
                        StyledText {
                            visible: root.selectedCategory === "all" && root.query !== "" && isAction
                            text: entry?.category ?? ""
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: delegateBtn.descriptionTextColor
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: entry?.name ?? ""
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: delegateBtn.isHighlighted ? Font.DemiBold : Font.Medium
                            color: delegateBtn.isHighlighted ? delegateBtn.selectedTextColor : delegateBtn.normalTextColor
                            elide: Text.ElideRight
                            Behavior on color {
                                enabled: Appearance.animationsEnabled
                                ColorAnimation {
                                    duration: Appearance.animation.elementMoveFast.duration
                                    easing.type: Appearance.animation.elementMoveFast.type
                                    easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                                }
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            visible: text !== ""
                            text: entry?.description ?? ""
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: delegateBtn.descriptionTextColor
                            elide: Text.ElideRight
                            opacity: delegateBtn.isHighlighted ? 0.98 : 0.82
                        }
                    }

                    // Package badges
                    RowLayout {
                        visible: isPackage
                        spacing: 4

                        StyledText {
                            visible: entry?.pkg?.version ? true : false
                            text: entry?.pkg?.version ?? ""
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.monospace
                            color: Appearance.colors.colSubtext
                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                        }

                        Rectangle {
                            visible: entry?.pkg?.repo ? true : false
                            implicitWidth: repoText.implicitWidth + 10
                            implicitHeight: repoText.implicitHeight + 4
                            radius: height / 2
                            color: entry?.pkg?.isAur
                                ? ColorUtils.transparentize(Appearance.colors.colPrimary, 0.3)
                                : Appearance.colors.colSecondaryContainer

                            StyledText {
                                id: repoText
                                anchors.centerIn: parent
                                text: entry?.pkg?.repo ?? ""
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: entry?.pkg?.isAur
                                    ? Appearance.colors.colPrimary
                                    : Appearance.colors.colOnSecondaryContainer
                            }
                        }

                        Rectangle {
                            visible: entry?.pkg?.installed ?? false
                            implicitWidth: installedText.implicitWidth + 10
                            implicitHeight: installedText.implicitHeight + 4
                            radius: height / 2
                            color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.2)
                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

                            StyledText {
                                id: installedText
                                anchors.centerIn: parent
                                text: Translation.tr("Installed")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colPrimary
                            }
                        }
                    }

                    // Action hint on hover/focus
                    StyledText {
                        Layout.fillWidth: false
                        opacity: (delegateBtn.hovered || delegateBtn.isHighlighted) ? 1 : 0
                        visible: opacity > 0
                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
                        }
                        text: isAction
                            ? (entry?.action?.verb ?? Translation.tr("Run"))
                            : (root.isPackageRemove ? Translation.tr("Remove") : Translation.tr("Install"))
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.DemiBold
                        color: delegateBtn.isHighlighted ? delegateBtn.selectedTextColor : delegateBtn.normalTextColor
                        Behavior on color {
                            enabled: Appearance.animationsEnabled
                            ColorAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }
                    }
                }
            }
        }

                // ── Loading indicator ──
                LoadingText {
                    visible: root.showLoading
                    anchors.centerIn: parent
                }

                // ── Empty state ──
                ColumnLayout {
                    anchors.centerIn: parent
                    opacity: root.showEmpty ? 1 : 0
                    visible: opacity > 0
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
                    }
                    spacing: 4

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignHCenter
                        text: "search_off"
                        iconSize: 28
                        color: Appearance.colors.colSubtext
                        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    }
                    StyledText {
                        Layout.alignment: Qt.AlignHCenter
                        text: Translation.tr("No results for \"%1\"").arg(root.query)
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colSubtext
                    }
                }
            }
        }

        // ── Keyboard hints footer ──
        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 8
            Layout.bottomMargin: 8
            Layout.leftMargin: 20
            Layout.rightMargin: 20
            spacing: Appearance.sizes.spacingLarge
            opacity: 0.5

            Repeater {
                model: [
                    { key: "↑↓", hint: Translation.tr("Navigate") },
                    { key: "↵",  hint: Translation.tr("Run") },
                    { key: "Tab", hint: Translation.tr("Category") },
                    { key: "←→", hint: Translation.tr("Category") },
                    { key: "Esc", hint: Translation.tr("Close") },
                ]
                delegate: RowLayout {
                    spacing: 3
                    Rectangle {
                        implicitWidth: keyLabel.implicitWidth + 8
                        implicitHeight: keyLabel.implicitHeight + 4
                        radius: Appearance.rounding.unsharpen
                        color: Appearance.colors.colSecondaryContainer
                        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                        StyledText {
                            id: keyLabel
                            anchors.centerIn: parent
                            text: modelData.key
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.monospace
                            color: Appearance.colors.colOnLayer1
                            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                        }
                    }
                    StyledText {
                        text: modelData.hint
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: Appearance.colors.colSubtext
                        Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    }
                }
            }
        }
    }
}
