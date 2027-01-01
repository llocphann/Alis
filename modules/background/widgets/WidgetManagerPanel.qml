pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Item {
    id: root

    // Canvas bounds for clamping
    property real canvasWidth: 800
    property real canvasHeight: 600
    property bool embeddedSurface: false
    property bool compactEmbeddedHeader: false
    property bool subjectMaskPending: false
    property bool subjectMaskAvailable: true
    required property string outputName
    signal closeRequested()
    signal focusWidgetRequested(string layoutKey)

    property string searchText: ""
    readonly property string selectedLayoutKey: {
        const parsed = root._parseInspectorTarget(GlobalStates.selectedDesktopWidget)
        if (!parsed || !parsed.layoutKey)
            return ""
        if (parsed.outputName && parsed.outputName !== root.outputName)
            return ""
        return parsed.layoutKey
    }
    property string _latchedLayoutKey: ""
    onSelectedLayoutKeyChanged: {
        if (root.selectedLayoutKey.length > 0)
            root._latchedLayoutKey = root.selectedLayoutKey
    }
    readonly property string effectiveLayoutKey: root.selectedLayoutKey.length > 0
        ? root.selectedLayoutKey
        : root._latchedLayoutKey
    function _snapScrollToTop(): void {
        if (typeof _scrollView === "undefined" || !_scrollView)
            return
        _scrollView._clampingScroll = true
        if (_scrollView.hasOwnProperty("scrollTargetY"))
            _scrollView.scrollTargetY = 0
        _scrollView.contentY = 0
        _scrollView._clampingScroll = false
    }
    onEffectiveLayoutKeyChanged: {
        if (root.focusedInspectorMode)
            root._snapScrollToTop()
    }
    readonly property bool focusedInspectorMode: root.embeddedSurface
    readonly property string filterMode: Persistent.states?.desktopWidgets?.managerFilter ?? "all"
    readonly property var _builtinWidgets: [
        { key: "clock", icon: "schedule", label: "Clock", defaultEnabled: true },
        { key: "weather", icon: "cloud", label: "Weather", defaultEnabled: false },
        { key: "customImage", icon: "add_photo_alternate", label: "Custom image", defaultEnabled: false },
        { key: "imageConverter", icon: "transform", label: "Image converter", defaultEnabled: false },
        { key: "mediaControls", icon: "album", label: "Media Controls", defaultEnabled: false },
        { key: "visualizer", icon: "graphic_eq", label: "Visualizer", defaultEnabled: false },
        { key: "systemMonitor", icon: "monitor_heart", label: "System Monitor", defaultEnabled: false },
        { key: "battery", icon: "battery_full", label: "Battery", defaultEnabled: false },
        { key: "notes", icon: "sticky_note_2", label: "Notes", defaultEnabled: false },
        { key: "calendarUpcoming", icon: "event", label: "Upcoming Events", defaultEnabled: false },
        { key: "uptime", icon: "avg_pace", label: "System uptime", defaultEnabled: false },
        { key: "newsTicker", icon: "newspaper", label: "News Ticker", defaultEnabled: false },
        { key: "japaneseTypography", icon: "translate", label: "Japanese Typography", defaultEnabled: false },
        { key: "worldClock", icon: "public", label: "World clock", defaultEnabled: false },
        { key: "userCard", icon: "account_circle", label: "User card", defaultEnabled: false },
        { key: "github", icon: "deployed_code", label: "GitHub", defaultEnabled: false }
    ]

    function _setFilter(value: string): void {
        const next = ["all", "active", "locked", "custom"].includes(value) ? value : "all"
        if (Persistent.states?.desktopWidgets)
            Persistent.states.desktopWidgets.managerFilter = next
    }

    function _matchesSearch(label: string): bool {
        const query = root.searchText.trim().toLowerCase()
        return query.length === 0 || String(label ?? "").toLowerCase().includes(query)
    }

    function _cardVisible(label: string, enabled: bool, locked: bool, custom: bool): bool {
        if (!root._matchesSearch(label))
            return false
        switch (root.filterMode) {
        case "active": return enabled
        case "locked": return enabled && locked
        case "custom": return custom
        default: return true
        }
    }

    function _builtinState(item): var {
        const prefix = "background.widgets." + item.key
        return {
            enabled: DesktopWidgetLayout.enabled(root.outputName, item.key,
                Config.getNestedValue(prefix + ".enable", item.defaultEnabled)),
            locked: Boolean(DesktopWidgetLayout.value(root.outputName, item.key, "locked",
                Config.getNestedValue(prefix + ".locked", false)))
        }
    }

    readonly property int _activeCount: {
        Config.revision
        let count = 0
        for (const item of root._builtinWidgets) {
            if (root._builtinState(item).enabled)
                count++
        }
        if (CustomWidgets.ready) {
            for (const item of CustomWidgets.widgets) {
                if (DesktopWidgetLayout.enabled(root.outputName, "custom." + item.id,
                        Config.getNestedValue("background.widgets.custom." + item.id + ".enable", false)))
                    count++
            }
        }
        return count
    }

    readonly property int _builtinVisibleCount: {
        Config.revision
        let count = 0
        for (const item of root._builtinWidgets) {
            const state = root._builtinState(item)
            if (root._cardVisible(Translation.tr(item.label), state.enabled, state.locked, false))
                count++
        }
        return count
    }

    readonly property int _customVisibleCount: {
        Config.revision
        if (!CustomWidgets.ready)
            return 0
        let count = 0
        for (const item of CustomWidgets.widgets) {
            const key = "custom." + item.id
            const prefix = "background.widgets.custom." + item.id
            const enabled = DesktopWidgetLayout.enabled(root.outputName, key,
                Config.getNestedValue(prefix + ".enable", false))
            const locked = Boolean(DesktopWidgetLayout.value(root.outputName, key, "locked",
                Config.getNestedValue(prefix + ".locked", false)))
            if (root._cardVisible(item.name, enabled, locked, true))
                count++
        }
        return count
    }

    readonly property int _visibleCardCount: root._builtinVisibleCount
        + root._customVisibleCount

    // Output geometry for the glass backdrop. This panel floats straight on the
    // wallpaper, so under aurora and angel its translucent fill needs the blurred
    // crop behind it — without one the wallpaper reads through sharp.
    property real screenWidth: 1920
    property real screenHeight: 1080
    readonly property bool _widgetBlurAvailable: Appearance.effectsEnabled
        && Appearance.blurBackendFor("widgets", Appearance.blurTopology.unsupported) === "wallpaper"

    function _manifestSupportsSurface(configKeys) {
        const keys = configKeys ?? {};
        return ["showBackground", "backgroundOpacity", "useBlur", "showBorder",
            "borderWidth", "borderOpacity", "cornerRadius"].some(key => keys[key] !== undefined);
    }

    // Size constraints
    readonly property int _minWidth: 236
    readonly property int _maxWidth: Math.min(720, Math.max(_minWidth, root.canvasWidth - 24))
    readonly property int _minHeight: 280
    readonly property int _maxHeight: Math.min(820, Math.max(_minHeight, root.canvasHeight - 24))
    readonly property real desiredDockWidth: Math.max(244, Math.round(284 * Appearance.fontSizeScale))
    readonly property real desiredDockHeight: Math.max(
        root.focusedInspectorMode ? 156 : 240,
        Math.min(Math.round(root.screenHeight * 0.80), Math.round(_header.height + _contentCol.implicitHeight + 24))
    )

    width: root.embeddedSurface ? Math.max(200, root.parent?.width ?? 248) : _panelWidth
    height: root.embeddedSurface ? Math.max(120, root.parent?.height ?? 460) : _panelHeight

    function _parseInspectorTarget(raw): var {
        if (!raw)
            return null
        if (typeof raw === "string") {
            const text = raw.trim()
            if (text.length === 0)
                return null
            const sep = text.indexOf("::")
            if (sep >= 0) {
                return {
                    outputName: text.slice(0, sep),
                    layoutKey: text.slice(sep + 2)
                }
            }
            return { outputName: "", layoutKey: text }
        }
        if (typeof raw === "object" && raw.layoutKey)
            return { outputName: String(raw.outputName ?? ""), layoutKey: String(raw.layoutKey ?? "") }
        return null
    }

    Connections {
        target: GlobalStates
        function onDesktopWidgetInspectorSerialChanged(): void {
            const req = root._parseInspectorTarget(GlobalStates.desktopWidgetInspectorTarget)
            if (!req || !req.layoutKey)
                return
            if (req.outputName && req.outputName !== root.outputName)
                return
            if (root.searchText.length > 0)
                root.searchText = ""
            if (root.filterMode !== "all")
                root._setFilter("all")
        }
    }

    property int _panelWidth: Math.max(_minWidth, Math.min(_maxWidth,
        Persistent.states?.desktopWidgets?.managerWidth ?? 440))
    property int _panelHeight: Math.max(_minHeight, Math.min(_maxHeight,
        Persistent.states?.desktopWidgets?.managerHeight ?? 520))

    function persistGeometry(): void {
        if (root.embeddedSurface || !Persistent.states?.desktopWidgets || !root.parent)
            return
        const maxX = Math.max(1, root.canvasWidth - root.width)
        const maxY = Math.max(1, root.canvasHeight - root.height)
        Persistent.states.desktopWidgets.managerXRatio = Math.max(0, Math.min(1,
            Number(root.parent.x) / maxX))
        Persistent.states.desktopWidgets.managerYRatio = Math.max(0, Math.min(1,
            Number(root.parent.y) / maxY))
        Persistent.states.desktopWidgets.managerWidth = Math.round(root.width)
        Persistent.states.desktopWidgets.managerHeight = Math.round(root.height)
    }

    function clampToCanvas(): void {
        if (root.embeddedSurface)
            return
        root._panelWidth = Math.max(root._minWidth,
            Math.min(root._maxWidth, root._panelWidth))
        root._panelHeight = Math.max(root._minHeight,
            Math.min(root._maxHeight, root._panelHeight))
        if (!root.parent)
            return
        root.parent.x = Math.max(0, Math.min(root.canvasWidth - root.width,
            Number(root.parent.x) || 0))
        root.parent.y = Math.max(0, Math.min(root.canvasHeight - root.height,
            Number(root.parent.y) || 0))
    }

    onCanvasWidthChanged: Qt.callLater(root.clampToCanvas)
    onCanvasHeightChanged: Qt.callLater(root.clampToCanvas)

    readonly property bool _exampleInstalled: {
        if (!CustomWidgets.ready) return false;
        for (let i = 0; i < CustomWidgets.widgets.length; i++)
            if (CustomWidgets.widgets[i].id === "example-widget") return true;
        return false;
    }

    // Block clicks from reaching desktop
    MouseArea { anchors.fill: parent; z: -1; acceptedButtons: Qt.AllButtons; propagateComposedEvents: false }

    // ── Shadow + Background card ──
    StyledRectangularShadow {
        target: _bgCard
        visible: !root.embeddedSurface && !Appearance.zzzEverywhere && !Appearance.auroraEverywhere
    }

    PanelSurface {
        id: _bgCard
        anchors.fill: parent
        visible: !root.embeddedSurface
        elevation: 1
        wallpaperBackdrop: true
        // mapToItem is a plain call, not a tracked dependency: the panel is
        // positioned by its Loader, so the binding has to name what moves it.
        readonly property point _screenPos: {
            void root.x; void root.y; void root.width; void root.height;
            void (root.parent?.x ?? 0); void (root.parent?.y ?? 0);
            return _bgCard.mapToItem(null, 0, 0)
        }
        backdropScreenX: _screenPos.x
        backdropScreenY: _screenPos.y
        backdropScreenWidth: root.screenWidth
        backdropScreenHeight: root.screenHeight
        radiusOverride: Appearance.zzzEverywhere ? Appearance.zzz.controlRadius
            : Appearance.angelEverywhere ? Appearance.angel.roundingNormal
            : Appearance.alisEverywhere ? Appearance.alis.roundingNormal
            : Appearance.rounding.normal
        // No frameLabel: the header right below already titles the panel; the
        // corner tape label overlapped it (registration marks alone suffice).
        techFrame: Appearance.zzzEverywhere
    }

    // ZZZ alone owns the technical drafting language. Other global styles
    // keep this utility panel quiet instead of inheriting a foreign texture.
    DotGridCanvas {
        anchors.fill: parent
        anchors.margins: 10
        visible: !root.embeddedSurface && Appearance.zzzEverywhere
        gridSize: 24
        dotAlpha: 0.07
    }

    // ── Header (drag handle) ──
    Item {
        id: _header
        visible: !root.compactEmbeddedHeader
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: root.compactEmbeddedHeader ? 0 : (root.focusedInspectorMode ? 50 : 126)

        // Drag via the header — use canvas-space coords to avoid feedback loop
        MouseArea {
            id: _dragArea
            anchors.fill: parent
            enabled: !root.embeddedSurface
            cursorShape: !root.embeddedSurface ? (pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor) : Qt.ArrowCursor
            property real _canvasStartX: 0
            property real _canvasStartY: 0
            property real _parentStartX: 0
            property real _parentStartY: 0
            onPressed: (mouse) => {
                const mapped = mapToItem(root.parent.parent, mouse.x, mouse.y);
                _canvasStartX = mapped.x;
                _canvasStartY = mapped.y;
                _parentStartX = root.parent.x;
                _parentStartY = root.parent.y;
            }
            onPositionChanged: (mouse) => {
                if (!pressed) return;
                const mapped = mapToItem(root.parent.parent, mouse.x, mouse.y);
                const dx = mapped.x - _canvasStartX;
                const dy = mapped.y - _canvasStartY;
                const newX = Math.max(0, Math.min(root.canvasWidth - root.width, _parentStartX + dx));
                const newY = Math.max(0, Math.min(root.canvasHeight - root.height, _parentStartY + dy));
                root.parent.x = Math.round(newX);
                root.parent.y = Math.round(newY);
            }
            onReleased: root.persistGeometry()
        }

        ColumnLayout {
            anchors { fill: parent; leftMargin: 10; rightMargin: 10; topMargin: 8; bottomMargin: 6 }
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                spacing: 8

                MaterialSymbol {
                    text: "widgets"
                    iconSize: 22
                    color: Appearance.colors.colPrimary
                }

                Column {
                    Layout.fillWidth: true
                    spacing: 0
                    StyledText {
                        text: root.focusedInspectorMode
                            ? Translation.tr("Widget Settings")
                            : Translation.tr("Desktop Widgets")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnLayer1
                        elide: Text.ElideRight
                        width: parent.width
                    }
                    StyledText {
                        text: root.focusedInspectorMode
                            ? Translation.tr("Customize selected widget")
                            : Translation.tr("%1 active on this display").arg(root._activeCount)
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        elide: Text.ElideRight
                        width: parent.width
                    }
                }

                RippleButton {
                    objectName: "widgetManagerCloseButton"
                    width: 30; height: 30
                    buttonRadius: Appearance.rounding.full
                    colBackground: "transparent"
                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
                    colRipple: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.10)
                    releaseAction: () => root.closeRequested()
                    cancelAction: () => {}
                    contentItem: MaterialSymbol { anchors.centerIn: parent; text: "close"; iconSize: 17; color: Appearance.colors.colOnLayer1 }
                    StyledToolTip {
                        text: root.focusedInspectorMode
                            ? Translation.tr("Close widget inspector")
                            : Translation.tr("Close widget manager")
                    }
                }
            }

            RowLayout {
                visible: !root.focusedInspectorMode
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                spacing: 6

                MaterialSymbol {
                    text: "search"
                    iconSize: 17
                    color: Appearance.colors.colSubtext
                }
                MaterialTextField {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    enableSettingsSearch: false
                    placeholderText: Translation.tr("Search widgets")
                    text: root.searchText
                    onTextChanged: if (root.searchText !== text) root.searchText = text
                    font.pixelSize: Appearance.font.pixelSize.smaller
                }
            }

            Row {
                id: _filterRow
                visible: !root.focusedInspectorMode
                Layout.fillWidth: true
                Layout.preferredHeight: 28
                spacing: root.width < 300 ? 3 : 4

                Repeater {
                    model: [
                        { key: "all", label: Translation.tr("All"), icon: "apps" },
                        { key: "active", label: Translation.tr("Active"), icon: "visibility" },
                        { key: "locked", label: Translation.tr("Locked"), icon: "lock" },
                        { key: "custom", label: Translation.tr("Custom"), icon: "extension" }
                    ]
                    RippleButton {
                        id: filterButton
                        objectName: "widgetManagerFilter_" + modelData.key
                        required property var modelData
                        readonly property bool compactChip: root.width < 300
                        width: compactChip
                            ? Math.max(46, Math.floor((_filterRow.width - _filterRow.spacing * 3) / 4))
                            : (filterLabel.implicitWidth + 34)
                        height: 28
                        padding: 0
                        leftPadding: 0
                        rightPadding: 0
                        topPadding: 0
                        bottomPadding: 0
                        buttonRadius: Appearance.rounding.full
                        toggled: root.filterMode === modelData.key
                        colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.03)
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.07)
                        colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.14)
                        colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.20)
                        releaseAction: () => root._setFilter(filterButton.modelData.key)
                        cancelAction: () => {}
                        contentItem: Item {
                            implicitWidth: filterContentRow.implicitWidth
                            implicitHeight: filterContentRow.implicitHeight
                            Row {
                                id: filterContentRow
                                anchors.centerIn: parent
                                spacing: filterButton.compactChip ? 2 : 4
                                MaterialSymbol {
                                    text: filterButton.modelData.icon
                                    iconSize: filterButton.compactChip ? 11 : 13
                                    color: filterButton.toggled ? Appearance.colors.colPrimary
                                        : Appearance.colors.colSubtext
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                                StyledText {
                                    id: filterLabel
                                    text: filterButton.modelData.label
                                    font.pixelSize: filterButton.compactChip
                                        ? Appearance.font.pixelSize.smallest
                                        : Appearance.font.pixelSize.smaller
                                    font.weight: filterButton.toggled ? Font.DemiBold : Font.Normal
                                    color: filterButton.toggled ? Appearance.colors.colPrimary
                                        : Appearance.colors.colOnLayer1
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }
                        }
                    }
                }
            }
        }

        // Bottom divider
        Rectangle {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 16; rightMargin: 16 }
            height: 1
            color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
        }
    }

    // ── Resize handles ──
    component ResizeEdge: MouseArea {
        id: rEdge
        z: 30
        visible: !root.embeddedSurface
        enabled: !root.embeddedSurface
        property bool resizeLeft: false
        property bool resizeRight: false
        property bool resizeTop: false
        property bool resizeBottom: false
        property real _startMouseX: 0
        property real _startMouseY: 0
        property int _startW: 0
        property int _startH: 0
        property real _startPX: 0
        property real _startPY: 0
        cursorShape: {
            if ((resizeLeft && resizeTop) || (resizeRight && resizeBottom)) return Qt.SizeFDiagCursor;
            if ((resizeRight && resizeTop) || (resizeLeft && resizeBottom)) return Qt.SizeBDiagCursor;
            if (resizeLeft || resizeRight) return Qt.SizeHorCursor;
            return Qt.SizeVerCursor;
        }
        preventStealing: true
        onPressed: (mouse) => {
            const mapped = mapToItem(root.parent, mouse.x, mouse.y);
            _startMouseX = mapped.x;
            _startMouseY = mapped.y;
            _startW = root._panelWidth;
            _startH = root._panelHeight;
            _startPX = root.parent.x;
            _startPY = root.parent.y;
        }
        onPositionChanged: (mouse) => {
            if (!pressed) return;
            const mapped = mapToItem(root.parent, mouse.x, mouse.y);
            const dx = mapped.x - _startMouseX;
            const dy = mapped.y - _startMouseY;
            if (resizeRight) {
                const maxW = Math.max(root._minWidth,
                    Math.min(root._maxWidth, root.canvasWidth - root.parent.x))
                root._panelWidth = Math.max(root._minWidth, Math.min(maxW, _startW + dx))
            }
            if (resizeLeft) {
                const maxW = Math.max(root._minWidth,
                    Math.min(root._maxWidth, _startPX + _startW))
                const newW = Math.max(root._minWidth, Math.min(maxW, _startW - dx));
                root.parent.x = Math.round(_startPX + (_startW - newW));
                root._panelWidth = newW;
            }
            if (resizeBottom) {
                const maxH = Math.max(root._minHeight,
                    Math.min(root._maxHeight, root.canvasHeight - root.parent.y))
                root._panelHeight = Math.max(root._minHeight, Math.min(maxH, _startH + dy))
            }
            if (resizeTop) {
                const maxH = Math.max(root._minHeight,
                    Math.min(root._maxHeight, _startPY + _startH))
                const newH = Math.max(root._minHeight, Math.min(maxH, _startH - dy));
                root.parent.y = Math.round(_startPY + (_startH - newH));
                root._panelHeight = newH;
            }
        }
        onReleased: root.persistGeometry()
    }

    // Edge resize areas (6px wide)
    ResizeEdge { anchors { left: parent.left; top: parent.top; bottom: parent.bottom } width: 6; resizeLeft: true }
    ResizeEdge { anchors { right: parent.right; top: parent.top; bottom: parent.bottom } width: 6; resizeRight: true }
    ResizeEdge { anchors { top: parent.top; left: parent.left; right: parent.right } height: 6; resizeTop: true }
    ResizeEdge { anchors { bottom: parent.bottom; left: parent.left; right: parent.right } height: 6; resizeBottom: true }
    // Corner resize areas
    ResizeEdge { anchors { left: parent.left; top: parent.top } width: 12; height: 12; resizeLeft: true; resizeTop: true }
    ResizeEdge { anchors { right: parent.right; top: parent.top } width: 12; height: 12; resizeRight: true; resizeTop: true }
    ResizeEdge { anchors { left: parent.left; bottom: parent.bottom } width: 12; height: 12; resizeLeft: true; resizeBottom: true }
    ResizeEdge { anchors { right: parent.right; bottom: parent.bottom } width: 14; height: 14; resizeRight: true; resizeBottom: true }

    // Visible resize affordance; the actual pointer target is the ResizeEdge
    // above it, so this adds discoverability without another gesture owner.
    Item {
        z: 29
        visible: !root.embeddedSurface
        anchors { right: parent.right; bottom: parent.bottom; margins: 5 }
        width: 14; height: 14
        opacity: 0.42
        Repeater {
            model: 3
            Rectangle {
                required property int index
                width: 3; height: 3; radius: 1.5
                x: 2 + index * 4
                y: 10 - index * 4
                color: Appearance.colors.colOnLayer1
            }
        }
    }

    // ── Scrollable content ──
    StyledFlickable {
        id: _scrollView
        anchors {
            top: _header.bottom
            left: parent.left
            right: parent.right
            bottom: parent.bottom
            margins: root.compactEmbeddedHeader ? 0 : 4
        }
        contentHeight: _contentCol.implicitHeight + 16
        clip: true

        Column {
            id: _contentCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                topMargin: root.compactEmbeddedHeader ? 2 : 8
                leftMargin: root.compactEmbeddedHeader ? 0 : (root.width < 300 ? 6 : 10)
                rightMargin: root.compactEmbeddedHeader ? 0 : (root.width < 300 ? 6 : 10)
            }
            spacing: 2

            // ── Built-in widgets ──
            StyledText {
                visible: !root.focusedInspectorMode && root._builtinVisibleCount > 0
                text: Translation.tr("Built-in")
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                color: Appearance.colors.colSubtext
                leftPadding: 4
                bottomPadding: 4
            }

            Repeater {
                model: root._builtinWidgets
                WidgetCard {
                    required property var modelData
                    widgetKey: modelData.key
                    widgetIcon: modelData.icon
                    widgetLabel: Translation.tr(modelData.label)
                    defaultEnabled: modelData.defaultEnabled
                }
            }

            // ── Custom widgets section ──
            Item { visible: !root.focusedInspectorMode && ((root.filterMode === "all" && root.searchText.length === 0) || root.filterMode === "custom" || root._customVisibleCount > 0); width: 1; height: visible ? 8 : 0 }

            Item {
                visible: !root.focusedInspectorMode && ((root.filterMode === "all" && root.searchText.length === 0)
                    || root.filterMode === "custom" || root._customVisibleCount > 0)
                width: parent.width; height: visible ? 28 : 0
                StyledText {
                    text: Translation.tr("Custom")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: Appearance.colors.colSubtext
                    anchors.verticalCenter: parent.verticalCenter
                    leftPadding: 4
                }
                Row {
                    spacing: 4
                    anchors { right: parent.right; verticalCenter: parent.verticalCenter }

                    RippleButton {
                        width: 28; height: 28; buttonRadius: Appearance.rounding.full
                        colBackground: "transparent"
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
                        colRipple: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.10)
                        releaseAction: () => CustomWidgets.reload()
                        cancelAction: () => {}
                        contentItem: MaterialSymbol { anchors.centerIn: parent; text: "refresh"; iconSize: 16; color: Appearance.colors.colOnLayer1 }
                        StyledToolTip { text: Translation.tr("Reload custom widgets") }
                    }
                    RippleButton {
                        width: 28; height: 28; buttonRadius: Appearance.rounding.full
                        colBackground: "transparent"
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
                        colRipple: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.10)
                        releaseAction: () => CustomWidgets.openWidgetDir("")
                        cancelAction: () => {}
                        contentItem: MaterialSymbol { anchors.centerIn: parent; text: "folder_open"; iconSize: 16; color: Appearance.colors.colOnLayer1 }
                        StyledToolTip { text: Translation.tr("Open widgets folder") }
                    }
                    RippleButton {
                        visible: !root._exampleInstalled
                        width: 28; height: 28; buttonRadius: Appearance.rounding.full
                        colBackground: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.08)
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.14)
                        colRipple: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.12)
                        releaseAction: () => { CustomWidgets.installExample(); CustomWidgets.reload() }
                        cancelAction: () => {}
                        contentItem: MaterialSymbol { anchors.centerIn: parent; text: "download"; iconSize: 16; color: Appearance.colors.colPrimary }
                        StyledToolTip { text: Translation.tr("Install example widget") }
                    }
                }
            }

            // Create custom widget card (shown in standalone manager; omitted in focused Stage right inspector)
            Rectangle {
                id: customCreateCard
                visible: !root.focusedInspectorMode && ((root.filterMode === "all" && root.searchText.length === 0)
                    || root.filterMode === "custom" || root._customVisibleCount > 0)
                width: parent.width
                height: visible ? customCreateRow.implicitHeight + 16 : 0
                radius: Appearance.rounding.normal
                color: ColorUtils.applyAlpha(Appearance.colors.colLayer2, 0.45)
                border.width: 1
                border.color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.22)

                property string newCustomWidgetName: ""

                RowLayout {
                    id: customCreateRow
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 6

                    MaterialTextField {
                        id: customWidgetCreateInput
                        objectName: "widgetDockCustomCreateInput"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        height: 32
                        enableSettingsSearch: false
                        placeholderText: Translation.tr("Widget name...")
                        text: customCreateCard.newCustomWidgetName
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        onTextChanged: {
                            if (customCreateCard.newCustomWidgetName !== text)
                                customCreateCard.newCustomWidgetName = text
                        }
                        onAccepted: {
                            const name = customCreateCard.newCustomWidgetName.trim()
                            if (name.length > 0) {
                                CustomWidgets.create(name)
                                CustomWidgets.reload()
                                customCreateCard.newCustomWidgetName = ""
                            }
                        }
                    }

                    RippleButton {
                        id: customWidgetCreateBtn
                        objectName: "widgetDockCustomCreateButton"
                        padding: 0
                        leftPadding: 0
                        rightPadding: 0
                        topPadding: 0
                        bottomPadding: 0
                        implicitWidth: customCreateBtnRow.implicitWidth + 16
                        implicitHeight: 32
                        buttonRadius: Appearance.rounding.full
                        enabled: customCreateCard.newCustomWidgetName.trim().length > 0
                        opacity: enabled ? 1.0 : 0.45
                        colBackground: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.16)
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.26)
                        colRipple: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                        downAction: () => {
                            const name = customCreateCard.newCustomWidgetName.trim()
                            if (name.length > 0) {
                                CustomWidgets.create(name)
                                CustomWidgets.reload()
                                customCreateCard.newCustomWidgetName = ""
                            }
                        }
                        contentItem: Item {
                            implicitWidth: customCreateBtnRow.implicitWidth
                            implicitHeight: customCreateBtnRow.implicitHeight
                            Row {
                                id: customCreateBtnRow
                                anchors.centerIn: parent
                                spacing: 4
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "add"
                                    iconSize: 15
                                    color: Appearance.colors.colPrimary
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Create")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colPrimary
                                }
                            }
                        }
                        StyledToolTip { text: Translation.tr("Create editable custom QML widget template") }
                    }
                }
            }

            // Custom widget cards
            Repeater {
                model: CustomWidgets.ready ? CustomWidgets.widgets : []
                WidgetCard {
                    required property var modelData
                    widgetKey: modelData.id
                    widgetIcon: modelData.icon || "widgets"
                    widgetLabel: modelData.name
                    defaultEnabled: false
                    isCustom: true
                    customConfigKeys: modelData.configKeys ?? ({})
                    customManifest: modelData
                }
            }

            // Empty state
            Item {
                visible: !root.focusedInspectorMode
                    && (root.filterMode === "all" || root.filterMode === "custom")
                    && root.searchText.length === 0
                    && (!CustomWidgets.ready || CustomWidgets.widgets.length === 0)
                width: parent.width; height: visible ? 56 : 0
                Column {
                    anchors.centerIn: parent
                    spacing: 4
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: Translation.tr("No custom widgets found")
                        color: Appearance.colors.colOnLayer1
                        font.pixelSize: Appearance.font.pixelSize.small
                    }
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "~/.config/alis/widgets/"
                        color: Appearance.colors.colSubtext
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.family: Appearance.font.family.monospace
                    }
                }
            }

            Item {
                visible: !root.focusedInspectorMode
                    && root._visibleCardCount === 0
                    && !((root.filterMode === "all" || root.filterMode === "custom")
                        && root.searchText.length === 0
                        && (!CustomWidgets.ready || CustomWidgets.widgets.length === 0))
                width: parent.width
                height: visible ? 84 : 0
                Column {
                    anchors.centerIn: parent
                    spacing: 4
                    MaterialSymbol {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.filterMode === "locked" ? "lock_open" : "search_off"
                        iconSize: 22
                        color: Appearance.colors.colSubtext
                    }
                    StyledText {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: root.filterMode === "locked"
                            ? Translation.tr("No locked widgets on this display")
                            : Translation.tr("No widgets match this view")
                        color: Appearance.colors.colOnLayer1
                        font.pixelSize: Appearance.font.pixelSize.small
                    }
                }
            }
        }
    }

    // ── Widget Card Component ─────────────────────────────────
    component WidgetCard: Rectangle {
        id: card
        required property string widgetKey
        required property string widgetIcon
        required property string widgetLabel
        required property bool defaultEnabled
        property bool isCustom: false
        property var customConfigKeys: ({})
        property var customManifest: ({})

        readonly property string _cfgPrefix: isCustom
            ? ("background.widgets.custom." + widgetKey)
            : ("background.widgets." + widgetKey)
        readonly property string _layoutKey: isCustom
            ? ("custom." + widgetKey)
            : widgetKey
        readonly property bool _enabled: DesktopWidgetLayout.enabled(
            root.outputName, card._layoutKey,
            Config.getNestedValue(card._cfgPrefix + ".enable", card.defaultEnabled))
        readonly property bool _locked: Boolean(DesktopWidgetLayout.value(
            root.outputName, card._layoutKey, "locked",
            Config.getNestedValue(card._cfgPrefix + ".locked", false)))
        readonly property real _scale: Number(DesktopWidgetLayout.value(
            root.outputName, card._layoutKey, "widgetScale",
            Config.getNestedValue(card._cfgPrefix + ".widgetScale", 100)))
        // Surface controls are shown whenever the active renderer consumes
        // WidgetSurface (including Clock, Weather card/detail, and GitHub).
        readonly property bool _supportsAppearance:
            (card.isCustom && root._manifestSupportsSurface(card.customConfigKeys))
            || (!card.isCustom && (
                card.widgetKey === "clock"
                || (card.widgetKey === "weather"
                    && ["card", "detail"].indexOf(
                        String(Config.getNestedValue(card._cfgPrefix + ".style", "pill"))) !== -1)
                || ["imageConverter", "visualizer", "systemMonitor", "battery", "notes",
                    "calendarUpcoming", "uptime", "newsTicker",
                    "japaneseTypography", "worldClock", "userCard", "github"].indexOf(card.widgetKey) !== -1
            ))
        readonly property bool _expanded: card._enabled && (root.focusedInspectorMode ? (card._layoutKey === root.effectiveLayoutKey) : _expandToggle)
        property bool _expandToggle: false

        Connections {
            target: GlobalStates
            function onDesktopWidgetInspectorSerialChanged(): void {
                const req = root._parseInspectorTarget(GlobalStates.desktopWidgetInspectorTarget)
                if (!req || req.layoutKey !== card._layoutKey)
                    return
                if (req.outputName && req.outputName !== root.outputName)
                    return
                card._expandToggle = true
                if (root.focusedInspectorMode) {
                    root._snapScrollToTop()
                    return
                }
                Qt.callLater(() => {
                    if (typeof _scrollView === "undefined" || !_scrollView)
                        return
                    const pt = card.mapToItem(_contentCol, 0, 0)
                    const maxY = Math.max(0, _scrollView.contentHeight - _scrollView.height)
                    const nextY = Math.max(0, Math.min(maxY, Math.round(pt.y)))
                    _scrollView._clampingScroll = true
                    if (_scrollView.hasOwnProperty("scrollTargetY"))
                        _scrollView.scrollTargetY = nextY
                    _scrollView.contentY = nextY
                    _scrollView._clampingScroll = false
                })
            }
        }

        visible: root.focusedInspectorMode
            ? (card._layoutKey === root.effectiveLayoutKey)
            : root._cardVisible(card.widgetLabel, card._enabled, card._locked, card.isCustom)
        width: parent.width
        height: visible ? _cardCol.implicitHeight : 0
        radius: Appearance.rounding.small
        color: card._enabled
            ? ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.04)
            : ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.02)
        border {
            width: card._enabled ? 1 : 0
            color: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.10)
        }

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        Column {
            id: _cardCol
            anchors { left: parent.left; right: parent.right }
            padding: 0

            // ── Main row: icon + name + lock badge + switch ──
            Item {
                width: parent.width; height: 44

                Row {
                    id: _identityRow
                    anchors {
                        left: parent.left
                        right: _actionsRow.left
                        leftMargin: root.width < 300 ? 8 : 12
                        rightMargin: 4
                        verticalCenter: parent.verticalCenter
                    }
                    spacing: root.width < 300 ? 6 : 10

                    Rectangle {
                        width: root.width < 300 ? 24 : 30
                        height: width
                        radius: Appearance.rounding.verysmall
                        color: card._enabled
                            ? ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.10)
                            : ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.05)
                        anchors.verticalCenter: parent.verticalCenter

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: card.widgetIcon
                            iconSize: root.width < 300 ? 15 : 18
                            color: card._enabled ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1Inactive
                        }
                    }

                    Column {
                        id: _labelColumn
                        width: Math.max(0, _identityRow.width - (root.width < 300 ? 30 : 40))
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        StyledText {
                            width: parent.width
                            text: card.widgetLabel
                            elide: Text.ElideRight
                            wrapMode: Text.NoWrap
                            color: card._enabled ? Appearance.colors.colOnLayer1 : Appearance.colors.colSubtext
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.Medium
                        }
                        Row {
                            width: parent.width
                            spacing: 4
                            visible: card._enabled
                            MaterialSymbol {
                                visible: card._locked
                                text: "lock"
                                iconSize: 10
                                color: Appearance.colors.colError
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            StyledText {
                                visible: card._locked
                                text: Translation.tr("Locked")
                                color: Appearance.colors.colError
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledText {
                                visible: !card._locked && card._enabled
                                width: Math.max(0, parent.width - (card._locked ? 14 : 0))
                                text: Math.round(card._scale) + "%" + " · " + Math.round(Config.getNestedValue(card._cfgPrefix + ".widgetOpacity", 100)) + "% op"
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.family: Appearance.font.family.numbers
                                elide: Text.ElideRight
                                wrapMode: Text.NoWrap
                            }
                        }
                    }
                }

                MouseArea {
                    anchors.fill: _identityRow
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                        if (card._enabled) {
                            card._expandToggle = !card._expandToggle
                            root.focusWidgetRequested(card._layoutKey)
                        } else {
                            DesktopWidgetLayout.setGloballyEnabled(card._layoutKey, true)
                            card._expandToggle = true
                            root.focusWidgetRequested(card._layoutKey)
                        }
                    }
                }

                Row {
                    id: _actionsRow
                    readonly property int btnSize: root.width < 300 ? 24 : 30
                    anchors { right: parent.right; rightMargin: root.width < 300 ? 6 : 8; verticalCenter: parent.verticalCenter }
                    spacing: root.width < 300 ? 1 : 3

                    // Locate/select on the actual desktop canvas. This keeps the
                    // manager useful as navigation, not only as a settings list.
                    RippleButton {
                        visible: card._enabled && root.width >= 260 && !root.focusedInspectorMode
                        width: _actionsRow.btnSize; height: _actionsRow.btnSize
                        buttonRadius: Appearance.rounding.full
                        colBackground: "transparent"
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.08)
                        colRipple: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.12)
                        releaseAction: () => root.focusWidgetRequested(card._layoutKey)
                        cancelAction: () => {}
                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            text: "my_location"
                            iconSize: root.width < 300 ? 14 : 16
                            color: Appearance.colors.colPrimary
                        }
                        StyledToolTip { text: Translation.tr("Select this widget on the desktop") }
                    }

                    // Lock is a first-class row action so a locked widget never
                    // requires opening a nested settings block just to free it.
                    RippleButton {
                        visible: card._enabled
                        width: _actionsRow.btnSize; height: _actionsRow.btnSize
                        buttonRadius: Appearance.rounding.full
                        toggled: card._locked
                        colBackground: "transparent"
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
                        colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colError, 0.12)
                        colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colError, 0.18)
                        releaseAction: () => DesktopWidgetLayout.setValue(
                            root.outputName, card._layoutKey, "locked", !card._locked)
                        cancelAction: () => {}
                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            text: card._locked ? "lock" : "lock_open"
                            iconSize: root.width < 300 ? 14 : 16
                            color: card._locked ? Appearance.colors.colError
                                : Appearance.colors.colSubtext
                        }
                        StyledToolTip {
                            text: card._locked ? Translation.tr("Unlock position")
                                : Translation.tr("Lock position")
                        }
                    }

                    // Expand button
                    RippleButton {
                        visible: card._enabled && !root.focusedInspectorMode
                        width: _actionsRow.btnSize; height: _actionsRow.btnSize
                        buttonRadius: Appearance.rounding.full
                        colBackground: "transparent"
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
                        colRipple: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.10)
                        releaseAction: () => { card._expandToggle = !card._expandToggle }
                        cancelAction: () => {}
                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            text: card._expandToggle ? "keyboard_arrow_up" : "tune"
                            iconSize: root.width < 300 ? 15 : 18
                            color: card._expandToggle ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                        }
                        StyledToolTip { text: card._expandToggle ? Translation.tr("Collapse") : Translation.tr("Widget settings") }
                    }

                    // Enable switch
                    StyledSwitch {
                        anchors.verticalCenter: parent.verticalCenter
                        checked: card._enabled
                        onClicked: {
                            DesktopWidgetLayout.setGloballyEnabled(
                                card._layoutKey, !card._enabled)
                            checked = Qt.binding(() => card._enabled)
                        }
                    }
                }
            }

            // ── Expanded controls (lazy so collapsed/hidden cards never instantiate 16x DesktopWidgetSettingsBody) ──
            Item {
                width: parent.width
                height: card._expanded ? ((_expandLoader.item?.implicitHeight ?? 0) + 12) : 0
                clip: true
                visible: height > 0

                Behavior on height {
                    enabled: Appearance.animationsEnabled && !root.focusedInspectorMode
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }

                Loader {
                    id: _expandLoader
                    objectName: "widgetCardExpandLoader_" + card._layoutKey
                    anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: 4; leftMargin: 12; rightMargin: 12 }
                    active: card._expanded
                    asynchronous: false
                    sourceComponent: Column {
                        id: _expandContent
                        width: _expandLoader.width
                        spacing: 8

                        // Divider
                        Rectangle { width: parent.width; height: 1; color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.08) }

                        // Scale slider
                        RowLayout {
                            width: parent.width
                            spacing: 8

                            MaterialSymbol { text: "zoom_in"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                text: Translation.tr("Scale")
                                Layout.preferredWidth: root.width < 300 ? 58 : 80
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSlider {
                                objectName: "widgetCardScaleSlider_" + card._layoutKey
                                Layout.fillWidth: true
                                from: 50; to: 200; stepSize: 10
                                configuration: StyledSlider.Configuration.XS
                                stopIndicatorValues: []
                                value: card._scale
                                tooltipContent: Math.round(value) + "%"
                                onMoved: {
                                    DesktopWidgetLayout.setValue(
                                        root.outputName, card._layoutKey,
                                        "widgetScale", Math.round(value))
                                    const out = root.outputName
                                    const lKey = card._layoutKey
                                    Qt.callLater(() => {
                                        const liveWidget = GlobalStates.desktopWidgetEditors?.[out]?.windowContext?._loadedWidget?.(lKey)
                                        if (liveWidget && typeof liveWidget.syncFreeLayoutAfterUserEdit === "function")
                                            liveWidget.syncFreeLayoutAfterUserEdit()
                                    })
                                }
                            }
                        }

                        // Opacity slider
                        RowLayout {
                            width: parent.width
                            spacing: 8

                            MaterialSymbol { text: "opacity"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                text: Translation.tr("Opacity")
                                Layout.preferredWidth: root.width < 300 ? 58 : 80
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSlider {
                                Layout.fillWidth: true
                                from: 10; to: 100; stepSize: 5
                                configuration: StyledSlider.Configuration.XS
                                stopIndicatorValues: []
                                value: Config.getNestedValue(card._cfgPrefix + ".widgetOpacity", 100)
                                tooltipContent: Math.round(value) + "%"
                                onMoved: Config.setNestedValue(card._cfgPrefix + ".widgetOpacity", Math.round(value))
                            }
                        }

                        // Dim slider
                        RowLayout {
                            width: parent.width
                            spacing: 8

                            MaterialSymbol { text: "contrast"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                text: Translation.tr("Dimming")
                                Layout.preferredWidth: root.width < 300 ? 58 : 80
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSlider {
                                Layout.fillWidth: true
                                from: 0; to: 100; stepSize: 5
                                configuration: StyledSlider.Configuration.XS
                                stopIndicatorValues: []
                                value: Config.getNestedValue(card._cfgPrefix + ".dim", 0)
                                tooltipContent: Math.round(value) + "%"
                                onMoved: Config.setNestedValue(card._cfgPrefix + ".dim", Math.round(value))
                            }
                        }

                        // Divider before appearance toggles
                        Rectangle { visible: card._supportsAppearance; width: parent.width; height: 1; color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.08) }

                        // 1-click surface material presets
                        Column {
                            visible: card._supportsAppearance
                            width: parent.width
                            spacing: 4

                            StyledText {
                                text: Translation.tr("Surface preset")
                                color: Appearance.colors.colSubtext
                                font.pixelSize: Appearance.font.pixelSize.smallest
                            }

                            RowLayout {
                                id: surfPresetRowHost
                                objectName: "widgetSurfacePresetRow"
                                width: parent.width
                                spacing: 3

                                Repeater {
                                    model: [
                                        {
                                            id: "glass",
                                            label: Translation.tr("Glass"),
                                            tooltip: Translation.tr("Frosted Glass"),
                                            icon: "blur_on",
                                            showBackground: true, useBlur: true, backgroundOpacity: 0.44,
                                            showBorder: true, borderWidth: 1, borderOpacity: 0.22
                                        },
                                        {
                                            id: "card",
                                            label: Translation.tr("Card"),
                                            tooltip: Translation.tr("Tonal Card"),
                                            icon: "layers",
                                            showBackground: true, useBlur: false, backgroundOpacity: 0.84,
                                            showBorder: true, borderWidth: 1, borderOpacity: 0.14
                                        },
                                        {
                                            id: "outline",
                                            label: Translation.tr("Outline"),
                                            tooltip: Translation.tr("Outline"),
                                            icon: "crop_free",
                                            showBackground: false, useBlur: false,
                                            showBorder: true, borderWidth: 1, borderOpacity: 0.42
                                        },
                                        {
                                            id: "bare",
                                            label: Translation.tr("Bare"),
                                            tooltip: Translation.tr("Bare"),
                                            icon: "visibility_off",
                                            showBackground: false, useBlur: false,
                                            showBorder: false
                                        }
                                    ]

                                    delegate: RippleButton {
                                        id: surfPresetBtn
                                        objectName: "widgetSurfacePreset_" + modelData.id
                                        required property var modelData
                                        readonly property bool _matches: {
                                            void Config.revision
                                            const sb = Boolean(Config.getNestedValue(card._cfgPrefix + ".showBackground", true))
                                            const ub = Boolean(Config.getNestedValue(card._cfgPrefix + ".useBlur", false))
                                            const sbr = Boolean(Config.getNestedValue(card._cfgPrefix + ".showBorder", true))
                                            return sb === modelData.showBackground && ub === modelData.useBlur && sbr === modelData.showBorder
                                        }
                                        readonly property bool _showIcon: surfPresetRowHost.width >= 248
                                        readonly property real _naturalContentW: (surfPresetBtn._showIcon ? 15 : 0) + surfPresetLabel.implicitWidth
                                        padding: 0
                                        leftPadding: 0
                                        rightPadding: 0
                                        topPadding: 0
                                        bottomPadding: 0
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.preferredWidth: Math.max(36, Math.ceil(surfPresetBtn._naturalContentW + 10))
                                        Layout.preferredHeight: 24
                                        implicitHeight: 24
                                        buttonRadius: Appearance.rounding.full
                                        toggled: _matches
                                        colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
                                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
                                        colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                                        colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.26)
                                        downAction: () => {
                                            const p = card._cfgPrefix
                                            const m = surfPresetBtn.modelData
                                            const updates = {}
                                            updates[p + ".showBackground"] = m.showBackground
                                            updates[p + ".useBlur"] = m.useBlur
                                            if (m.backgroundOpacity !== undefined)
                                                updates[p + ".backgroundOpacity"] = m.backgroundOpacity
                                            updates[p + ".showBorder"] = m.showBorder
                                            if (m.borderWidth !== undefined)
                                                updates[p + ".borderWidth"] = m.borderWidth
                                            if (m.borderOpacity !== undefined)
                                                updates[p + ".borderOpacity"] = m.borderOpacity
                                            Config.setNestedValues(updates)
                                        }
                                        contentItem: Item {
                                            implicitWidth: surfPresetBtn._naturalContentW
                                            implicitHeight: 16
                                            Row {
                                                id: surfPresetRow
                                                anchors.centerIn: parent
                                                spacing: 3
                                                MaterialSymbol {
                                                    visible: surfPresetBtn._showIcon
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: surfPresetBtn.modelData.icon
                                                    iconSize: 12
                                                    color: surfPresetBtn._matches ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                                                }
                                                StyledText {
                                                    id: surfPresetLabel
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: Math.min(implicitWidth, Math.max(0, surfPresetBtn.width - (surfPresetBtn._showIcon ? 19 : 6)))
                                                    horizontalAlignment: Text.AlignHCenter
                                                    elide: Text.ElideRight
                                                    text: surfPresetBtn.modelData.label
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    font.weight: surfPresetBtn._matches ? Font.DemiBold : Font.Normal
                                                    color: surfPresetBtn._matches ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                                                }
                                            }
                                        }
                                        StyledToolTip { text: surfPresetBtn.modelData.tooltip }
                                    }
                                }
                            }
                        }

                        // Background toggle
                        RowLayout {
                            visible: card._supportsAppearance
                            width: parent.width
                            spacing: 8
                            MaterialSymbol { text: "format_color_fill"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                Layout.fillWidth: true
                                text: Translation.tr("Background")
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSwitch {
                                checked: Config.getNestedValue(card._cfgPrefix + ".showBackground", true)
                                onCheckedChanged: {
                                    if (checked !== Config.getNestedValue(card._cfgPrefix + ".showBackground", true)) {
                                        const updates = {}
                                        updates[card._cfgPrefix + ".showBackground"] = checked
                                        if (checked) {
                                            const curOp = Number(Config.getNestedValue(card._cfgPrefix + ".backgroundOpacity", 0.76))
                                            if (!Number.isFinite(curOp) || curOp <= 0.001)
                                                updates[card._cfgPrefix + ".backgroundOpacity"] = 0.76
                                        }
                                        Config.setNestedValues(updates)
                                    }
                                }
                            }
                        }

                        // Blur toggle (available in both Panel and Island styles when effects are enabled)
                        RowLayout {
                            width: parent.width
                            spacing: 8
                            visible: card._supportsAppearance && root._widgetBlurAvailable
                                && Config.getNestedValue(card._cfgPrefix + ".showBackground", true)
                            MaterialSymbol { text: "blur_on"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                Layout.fillWidth: true
                                text: Translation.tr("Blur background")
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSwitch {
                                checked: Config.getNestedValue(card._cfgPrefix + ".useBlur", false)
                                onCheckedChanged: {
                                    if (checked !== Config.getNestedValue(card._cfgPrefix + ".useBlur", false))
                                        Config.setNestedValue(card._cfgPrefix + ".useBlur", checked)
                                }
                            }
                        }

                        // Fill opacity slider — true linear 0..100% fill visibility
                        RowLayout {
                            width: parent.width
                            spacing: 8
                            visible: card._supportsAppearance && Config.getNestedValue(card._cfgPrefix + ".showBackground", true)
                            MaterialSymbol { text: "opacity"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                text: Translation.tr("Fill opacity")
                                Layout.preferredWidth: root.width < 300 ? 58 : 80
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSlider {
                                Layout.fillWidth: true
                                from: 0; to: 100; stepSize: 1
                                configuration: StyledSlider.Configuration.XS
                                stopIndicatorValues: []
                                value: {
                                    const raw = Number(Config.getNestedValue(card._cfgPrefix + ".backgroundOpacity", 0.76));
                                    if (!Number.isFinite(raw)) return 76;
                                    return Math.max(0, Math.min(100, Math.round(raw <= 1 ? raw * 100 : raw)));
                                }
                                tooltipContent: Math.round(value) + "%"
                                onMoved: Config.setNestedValue(card._cfgPrefix + ".backgroundOpacity", Math.round(value) / 100)
                            }
                        }

                        // Border toggle
                        RowLayout {
                            visible: card._supportsAppearance
                            width: parent.width
                            spacing: 8
                            MaterialSymbol { text: "border_style"; iconSize: 16; color: Appearance.colors.colSubtext }
                            StyledText {
                                Layout.fillWidth: true
                                text: Translation.tr("Border")
                                color: Appearance.colors.colOnLayer1
                                font.pixelSize: Appearance.font.pixelSize.smaller
                            }
                            StyledSwitch {
                                checked: Config.getNestedValue(card._cfgPrefix + ".showBorder", true)
                                onCheckedChanged: {
                                    if (checked !== Config.getNestedValue(card._cfgPrefix + ".showBorder", true)) {
                                        const updates = {}
                                        updates[card._cfgPrefix + ".showBorder"] = checked
                                        if (checked) {
                                            const curW = Number(Config.getNestedValue(card._cfgPrefix + ".borderWidth", 1))
                                            if (!Number.isFinite(curW) || curW <= 0)
                                                updates[card._cfgPrefix + ".borderWidth"] = 1
                                            const curBo = Number(Config.getNestedValue(card._cfgPrefix + ".borderOpacity", 0.18))
                                            if (!Number.isFinite(curBo) || curBo <= 0.001)
                                                updates[card._cfgPrefix + ".borderOpacity"] = 0.18
                                        }
                                        Config.setNestedValues(updates)
                                    }
                                }
                            }
                        }

                        DesktopWidgetSettingsBody {
                            outputName: root.outputName
                            layoutKey: card._layoutKey
                            widgetKey: card.widgetKey
                            isCustom: card.isCustom
                            customManifest: card.customManifest
                            supportsAppearance: card._supportsAppearance
                            defaultOn: card.defaultEnabled
                            configPrefix: card._cfgPrefix
                            subjectMaskPending: root.subjectMaskPending
                            subjectMaskAvailable: root.subjectMaskAvailable
                            screenWidth: root.screenWidth
                            screenHeight: root.screenHeight
                        }
                    }
                }
            }
        }
    }
}
