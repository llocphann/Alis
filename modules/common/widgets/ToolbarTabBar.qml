pragma ComponentBehavior: Bound
import qs.modules.common
import qs.modules.common.models
import qs.modules.common.functions
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

Item {
    id: root
    property int currentIndex: 0
    required property var tabButtonList
    property real maxWidth: -1
    property int compactThreshold: 4
    property bool autoCompactToFit: false
    property real barHeight: 40
    property real tabIconSize: 22
    property real tabHorizontalPadding: 10
    property real minTabHorizontalPadding: 7
    property real tabLabelPixelSize: Appearance.font.pixelSize.normal
    property real compactButtonSpacing: 4
    property real minCompactButtonSpacing: 2
    property real tabRadius: -1
    property bool showBackground: true

    FontMetrics {
        id: _labelFontMetrics
        font.family: Appearance.font.family.main
        font.pixelSize: root.tabLabelPixelSize
        font.weight: Font.Medium
        font.variableAxes: Appearance.font.variableAxes.main
        font.hintingPreference: Font.PreferDefaultHinting
        font.letterSpacing: Appearance.zzzEverywhere
            ? (Appearance.zzz.tracking ?? 0)
            : (Appearance.regaliaEverywhere ? 0.12 : 0)
    }

    readonly property var _fitMetrics: {
        const list = root.tabButtonList ?? []
        const n = list.length
        const basePad = root.tabHorizontalPadding
        const baseSpacing = root.compactButtonSpacing
        if (!root.autoCompactToFit || root.maxWidth <= 0 || n <= 0) {
            return {
                compactMode: n >= root.compactThreshold,
                horizontalPadding: basePad,
                spacing: baseSpacing,
                showActiveLabel: true,
                maxLabelWidth: -1
            }
        }
        let sumLabelW = 0
        for (let i = 0; i < n; ++i) {
            sumLabelW += Math.ceil(_labelFontMetrics.advanceWidth(String(list[i]?.name ?? "")))
        }
        const activeIdx = Math.max(0, Math.min(n - 1, root.currentIndex))
        const activeW = Math.ceil(_labelFontMetrics.advanceWidth(String(list[activeIdx]?.name ?? "")))
        const safetyMargin = 4
        const fitBudget = Math.max(0, root.maxWidth - safetyMargin)
        const uncompactedW = n * (root.tabIconSize + basePad * 2 + 6) + sumLabelW + Math.max(0, n - 1) * baseSpacing
        if (n < root.compactThreshold && uncompactedW <= fitBudget) {
            return {
                compactMode: false,
                horizontalPadding: basePad,
                spacing: baseSpacing,
                showActiveLabel: true,
                maxLabelWidth: -1
            }
        }
        const compactBaseW = n * (root.tabIconSize + basePad * 2) + (activeW > 0 ? (6 + activeW) : 0) + Math.max(0, n - 1) * baseSpacing
        if (compactBaseW <= fitBudget) {
            const baseLabelBudget = Math.floor(root.maxWidth - (n * (root.tabIconSize + basePad * 2) + 6 + Math.max(0, n - 1) * baseSpacing))
            return {
                compactMode: true,
                horizontalPadding: basePad,
                spacing: baseSpacing,
                showActiveLabel: true,
                maxLabelWidth: baseLabelBudget > 0 ? baseLabelBudget : -1
            }
        }
        const tightPad = Math.min(basePad, root.minTabHorizontalPadding)
        const tightSpacing = Math.min(baseSpacing, root.minCompactButtonSpacing)
        const iconOnlyW = n * (root.tabIconSize + tightPad * 2) + Math.max(0, n - 1) * tightSpacing
        const labelBudget = Math.floor(root.maxWidth - iconOnlyW - 6)
        if (labelBudget >= 42) {
            return {
                compactMode: true,
                horizontalPadding: tightPad,
                spacing: tightSpacing,
                showActiveLabel: true,
                maxLabelWidth: labelBudget
            }
        }
        return {
            compactMode: true,
            horizontalPadding: tightPad,
            spacing: tightSpacing,
            showActiveLabel: false,
            maxLabelWidth: -1
        }
    }

    readonly property bool compactMode: _fitMetrics.compactMode
    readonly property real effectiveTabHorizontalPadding: _fitMetrics.horizontalPadding
    readonly property real effectiveCompactButtonSpacing: _fitMetrics.spacing
    readonly property bool effectiveShowActiveLabel: _fitMetrics.showActiveLabel
    readonly property real effectiveMaxLabelWidth: _fitMetrics.maxLabelWidth
    // Emitted only for direct user interaction (click/wheel), never for
    // programmatic setCurrentIndex — lets consumers persist explicit choices.
    signal userSelected(int index)
    property bool reorderEnabled: false
    signal reorderRequested(int fromIndex, int toIndex)
    property int reorderDragIndex: -1
    property int reorderHoverIndex: -1
    property real reorderStartX: 0
    property real reorderCurrentX: 0
    property var _reorderWidths: []

    function _tabCount(): int {
        return Math.max(0, root.tabButtonList?.length ?? 0)
    }

    function ensureCurrentVisible() {
        if (!flick.interactive) return;
        if (!activeIndicator.targetItem) return;

        const leftEdge = groupContainer.padding + activeIndicator.targetItem.x;
        const rightEdge = groupContainer.padding + activeIndicator.targetItem.x + activeIndicator.targetItem.width;
        const viewLeft = flick.contentX;
        const viewRight = flick.contentX + flick.width;

        if (leftEdge < viewLeft) {
            flick.contentX = Math.max(0, leftEdge - 8);
        }
        else if (rightEdge > viewRight) {
            flick.contentX = Math.max(0, rightEdge - flick.width + 8);
        }
    }

    function incrementCurrentIndex() {
        const count = root._tabCount()
        if (count <= 0) return
        root.currentIndex = Math.min(count - 1, root.currentIndex + 1)
    }
    function decrementCurrentIndex() {
        const count = root._tabCount()
        if (count <= 0) return
        root.currentIndex = Math.max(0, root.currentIndex - 1)
    }
    function setCurrentIndex(index) {
        const count = root._tabCount()
        const normalized = Math.max(0, Number(index) || 0)
        root.currentIndex = count > 0 ? Math.min(count - 1, normalized) : normalized
    }

    function _cacheReorderWidths(): void {
        const widths = []
        for (let i = 0; i < tabRepeater.count; i++) {
            const item = tabRepeater.itemAt(i)
            widths.push(item?.width ?? 0)
        }
        _reorderWidths = widths
    }

    function startReorder(index: int, mouseX: real): void {
        if (!reorderEnabled) return
        _cacheReorderWidths()
        reorderDragIndex = index
        reorderHoverIndex = index
        reorderStartX = mouseX
        reorderCurrentX = mouseX
    }

    function updateReorder(mouseX: real): void {
        if (reorderDragIndex < 0) return
        reorderCurrentX = mouseX
        let lastIndex = reorderDragIndex
        for (let i = 0; i < tabRepeater.count; i++) {
            const item = tabRepeater.itemAt(i)
            if (!item) continue
            lastIndex = i
            if (mouseX < item.x + item.width / 2) {
                reorderHoverIndex = i
                return
            }
        }
        reorderHoverIndex = lastIndex
    }

    function reorderDisplacementX(index: int): real {
        if (reorderDragIndex < 0 || reorderHoverIndex < 0 || index === reorderDragIndex) return 0
        const span = (_reorderWidths[reorderDragIndex] ?? 0) + contentItem.spacing
        if (reorderDragIndex < reorderHoverIndex
                && index > reorderDragIndex && index <= reorderHoverIndex) return -span
        if (reorderDragIndex > reorderHoverIndex
                && index >= reorderHoverIndex && index < reorderDragIndex) return span
        return 0
    }

    function reorderFollowX(): real {
        return reorderDragIndex < 0 ? 0 : reorderCurrentX - reorderStartX
    }

    function endReorder(): void {
        const fromIndex = reorderDragIndex
        const toIndex = reorderHoverIndex
        if (fromIndex >= 0 && toIndex >= 0 && fromIndex !== toIndex)
            reorderRequested(fromIndex, toIndex)
        cancelReorder()
    }

    function cancelReorder(): void {
        reorderDragIndex = -1
        reorderHoverIndex = -1
        reorderStartX = 0
        reorderCurrentX = 0
        _reorderWidths = []
    }

    Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
    Layout.minimumWidth: 0
    implicitWidth: root.maxWidth > 0 ? Math.min(groupContainer.implicitWidth, root.maxWidth) : groupContainer.implicitWidth
    implicitHeight: root.barHeight

    Flickable {
        id: flick
        anchors.fill: parent
        clip: true
        interactive: contentWidth > width && root.reorderDragIndex < 0
        boundsBehavior: Flickable.StopAtBounds
        flickableDirection: Flickable.HorizontalFlick

        contentWidth: groupContainer.implicitWidth
        contentHeight: height

        Item {
            width: Math.max(flick.width, groupContainer.implicitWidth)
            height: flick.height

            Item {
                id: groupContainer
                z: 0
                anchors.verticalCenter: parent.verticalCenter
                readonly property real padding: 0
                implicitWidth: contentItem.implicitWidth + padding * 2
                height: root.barHeight
                x: flick.contentWidth > flick.width ? 0 : Math.max(0, (flick.width - width) / 2)

                Rectangle {
                    id: groupBackground
                    anchors.fill: parent
                    visible: root.showBackground
                    radius: root.tabRadius >= 0 ? root.tabRadius : height / 2
                    color: Appearance.colors.colSurfaceContainer
                    border.width: 0
                    border.color: "transparent"
                    // Preserve smooth Material geometry/color transitions.
                    Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve } }
                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    Behavior on border.width { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    Behavior on border.color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                }

                Rectangle {
                    id: activeIndicator
                    objectName: "activeIndicator"
                    z: 1
                    opacity: root.reorderEnabled ? 0.35 : 1
                    Behavior on opacity { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                    color: Appearance.colors.colSecondaryContainer
                    border.width: 0
                    border.color: "transparent"
                    implicitWidth: targetItem ? targetItem.implicitWidth : 0
                    implicitHeight: targetItem ? targetItem.implicitHeight : 0
                    radius: root.tabRadius >= 0 ? root.tabRadius : height / 2
                    anchors.verticalCenter: parent.verticalCenter

                    // Animate Material surface changes without changing ownership.
                    Behavior on radius { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve } }
                    Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    Behavior on border.width { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    Behavior on border.color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                    // Animation
                    property bool _layoutReady: false
                    property int _delegateVersion: 0
                    property Item targetItem: {
                        void(activeIndicator._delegateVersion)
                        return (tabRepeater.count > root.currentIndex && root.currentIndex >= 0)
                            ? tabRepeater.itemAt(root.currentIndex)
                            : null
                    }
                    onTargetItemChanged: {
                        if (targetItem && targetItem.width > 0 && !_layoutReady) {
                            Qt.callLater(() => { activeIndicator._layoutReady = true; });
                        }
                    }
                    Connections {
                        target: activeIndicator.targetItem
                        function onWidthChanged(): void {
                            if (activeIndicator.targetItem && activeIndicator.targetItem.width > 0 && !activeIndicator._layoutReady) {
                                Qt.callLater(() => { activeIndicator._layoutReady = true; });
                            }
                        }
                    }
                    AnimatedTabIndexPair {
                        id: leftBound
                        animate: activeIndicator._layoutReady && Appearance.animationsEnabled
                        idx1Duration: 50
                        idx2Duration: 180
                        index: activeIndicator.targetItem ? (groupContainer.padding + activeIndicator.targetItem.x) : 0
                    }
                    AnimatedTabIndexPair {
                        id: rightBound
                        animate: activeIndicator._layoutReady && Appearance.animationsEnabled
                        idx1Duration: 50
                        idx2Duration: 180
                        index: activeIndicator.targetItem ? (groupContainer.padding + activeIndicator.targetItem.x + activeIndicator.targetItem.width) : 0
                    }
                    x: root.currentIndex >= 0 && activeIndicator.targetItem ? Math.min(leftBound.idx1, leftBound.idx2) : 0
                    width: root.currentIndex >= 0 && activeIndicator.targetItem ? (Math.max(rightBound.idx1, rightBound.idx2) - x) : 0
                }

                Row {
                    id: contentItem
                    z: 2
                    spacing: root.effectiveCompactButtonSpacing
                    x: groupContainer.padding
                    anchors.verticalCenter: parent.verticalCenter

                    Repeater {
                        id: tabRepeater
                        model: root.tabButtonList
                        onItemAdded: activeIndicator._delegateVersion++
                        onItemRemoved: activeIndicator._delegateVersion++
                        delegate: ToolbarTabButton {
                            id: tabButton
                            required property int index
                            required property var modelData
                            readonly property bool beingDragged: root.reorderDragIndex === index
                            readonly property bool dropTarget: root.reorderHoverIndex === index
                                && root.reorderDragIndex >= 0 && root.reorderDragIndex !== index
                            tabHeight: root.barHeight
                            iconSize: root.tabIconSize
                            horizontalPadding: root.effectiveTabHorizontalPadding
                            labelPixelSize: root.tabLabelPixelSize
                            maxLabelWidth: current ? root.effectiveMaxLabelWidth : -1
                            buttonRadius: root.tabRadius >= 0 ? root.tabRadius : height / 2
                            current: index == root.currentIndex
                            showLabel: !root.compactMode || (current && root.effectiveShowActiveLabel)
                            text: modelData.name
                            materialSymbol: modelData.icon
                            opacity: root.reorderEnabled && root.reorderDragIndex >= 0 && !beingDragged ? 0.72 : 1
                            scale: beingDragged ? 1.08 : 1
                            z: beingDragged ? 8 : 0
                            transform: Translate {
                                x: tabButton.beingDragged
                                    ? root.reorderFollowX()
                                    : root.reorderDisplacementX(tabButton.index)
                                Behavior on x {
                                    enabled: Appearance.animationsEnabled && !tabButton.beingDragged
                                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
                                }
                            }
                            Behavior on opacity {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
                            }
                            Behavior on scale {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
                            }
                            onClicked: {
                                root.setCurrentIndex(index)
                                root.userSelected(index)
                            }

                            Rectangle {
                                anchors.left: parent.left
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.leftMargin: -contentItem.spacing / 2 - width / 2
                                width: 3
                                height: Math.max(14, parent.height - 10)
                                radius: width / 2
                                color: Appearance.colors.colPrimary
                                visible: tabButton.dropTarget && root.reorderHoverIndex < root.reorderDragIndex
                            }
                            Rectangle {
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.rightMargin: -contentItem.spacing / 2 - width / 2
                                width: 3
                                height: Math.max(14, parent.height - 10)
                                radius: width / 2
                                color: Appearance.colors.colPrimary
                                visible: tabButton.dropTarget && root.reorderHoverIndex > root.reorderDragIndex
                            }

                            MouseArea {
                                anchors.fill: parent
                                anchors.margins: -2
                                visible: root.reorderEnabled
                                hoverEnabled: true
                                acceptedButtons: Qt.LeftButton
                                cursorShape: tabButton.beingDragged ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                                property bool dragStarted: false
                                onPressed: (mouse) => {
                                    dragStarted = true
                                    root.startReorder(tabButton.index,
                                        mapToItem(contentItem, mouse.x, mouse.y).x)
                                }
                                onPositionChanged: (mouse) => {
                                    if (dragStarted)
                                        root.updateReorder(mapToItem(contentItem, mouse.x, mouse.y).x)
                                }
                                onReleased: {
                                    if (dragStarted) root.endReorder()
                                    dragStarted = false
                                }
                                onCanceled: {
                                    root.cancelReorder()
                                    dragStarted = false
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    onCurrentIndexChanged: Qt.callLater(root.ensureCurrentVisible)
    onWidthChanged: Qt.callLater(root.ensureCurrentVisible)
    onReorderEnabledChanged: {
        if (!reorderEnabled) root.cancelReorder()
    }
    Component.onCompleted: Qt.callLater(root.ensureCurrentVisible)

    MouseArea {
        anchors.fill: parent
        z: 2
        acceptedButtons: Qt.NoButton
        cursorShape: Qt.PointingHandCursor
        onWheel: (event) => {
            if (root.reorderEnabled) return
            if (event.angleDelta.y < 0) {
                root.incrementCurrentIndex();
            }
            else {
                root.decrementCurrentIndex();
            }
            root.userSelected(root.currentIndex)
            Qt.callLater(root.ensureCurrentVisible)
        }
    }
}
