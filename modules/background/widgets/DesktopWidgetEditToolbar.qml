pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions as CF
import qs.modules.abyss.looks
import "DesktopWidgetEditorPlacement.js" as Placement

// Bottom-connected 2-tier Abyss customization dock for Desktop Widgets Edit Mode.
// When hosted in AbyssPerimeter, widgetEditorBody paints the unified liquid Screen Edge
// silhouette; in standalone fallback, AbyssCustomizationDock paints a bottom-anchored panel.
Item {
    id: editControlsBar

    required property var windowContext
    required property var safeBounds
    required property var manager
    required property Item fallbackParent
    property var obstacles: []
    property var abyssHost: null
    property var abyssLeftHost: null
    property Item abyssRightHost: null

    readonly property string outputName: windowContext?.screenName ?? ""
    readonly property bool abyssMode: (Config.options?.panelFamily ?? "abyss") === "abyss"
    readonly property bool verticalLeftMode: abyssMode && abyssLeftHost !== null
    readonly property bool expectsVerticalLeftHost: abyssMode
        && GlobalStates.desktopEditMode
        && DesktopEditStage.hosted(editControlsBar.outputName)
    readonly property bool hosted: abyssMode && !verticalLeftMode && abyssHost !== null
    readonly property bool anyHosted: verticalLeftMode || hosted
    readonly property bool verticalLeftReady: verticalLeftMode && verticalLeftDockSurface.visible
    readonly property bool horizontalDockReady: horizontalDockLoader.status === Loader.Ready
    readonly property bool managerReady: manager !== null
    readonly property bool managerShown: Boolean(manager?.shown)
    readonly property real desiredRightDockWidth: manager?.desiredDockWidth ?? Math.round(284 * Appearance.fontSizeScale)
    readonly property real desiredRightDockHeight: manager?.desiredDockHeight ?? Math.round(520 * Appearance.fontSizeScale)
    readonly property real desiredLeftDockWidth: GlobalStates.stageLeftDockVisualExpanded
        ? Math.max(264, Math.round(296 * Appearance.fontSizeScale))
        : 44
    readonly property real desiredLeftDockHeight: GlobalStates.stageLeftDockVisualExpanded
        ? Math.round(560 * Appearance.fontSizeScale)
        : 116
    readonly property real hostPadding: verticalLeftMode
        ? Number(abyssLeftHost?.padding ?? 6)
        : (hosted ? Number(abyssHost?.padding ?? 6) : 0)
    readonly property real desiredDepth: Math.round((horizontalDockLoader.item?.implicitHeight ?? 144) + hostPadding * 2)
    readonly property real desiredDockWidth: Math.min(2400, Math.max(680, Math.ceil(horizontalDockLoader.item?.implicitWidth ?? 760)))
    readonly property real desiredDockHeight: Math.round((horizontalDockLoader.item?.implicitHeight ?? 144) + 6)

    property string leftSection: "all" // "all" | "active" | "settings" | "options"
    property bool _autoSwitchedToSettings: false
    property string _sectionBeforeSettings: "all"
    property bool _settingsTabVisited: false
    property bool _optionsTabVisited: false
    onLeftSectionChanged: {
        if (leftSection === "settings")
            _settingsTabVisited = true;
        else if (leftSection === "options")
            _optionsTabVisited = true;
    }
    property string newCustomWidgetName: ""
    property bool _suppressAutoInspectOnSelect: false
    property bool _syncingLeftSearch: false

    function _autoSwitchToSettingsTab(): void {
        if (editControlsBar.leftSection !== "settings") {
            editControlsBar._sectionBeforeSettings = editControlsBar.leftSection || "all";
            editControlsBar._autoSwitchedToSettings = true;
            editControlsBar.leftSection = "settings";
        }
    }

    function handleInputSubEscape(): bool {
        if (leftSearchInput.activeFocus) {
            if (leftSearchInput.text.length > 0) {
                leftSearchInput.text = "";
                editControlsBar.searchText = "";
            }
            leftSearchInput.focus = false;
            return true;
        }
        if (leftCustomWidgetNameInput.activeFocus) {
            if (leftCustomWidgetNameInput.text.length > 0) {
                leftCustomWidgetNameInput.text = "";
                editControlsBar.newCustomWidgetName = "";
            }
            leftCustomWidgetNameInput.focus = false;
            return true;
        }
        return false;
    }

    function clearEditSelection(): bool {
        const hasSel = String(GlobalStates.selectedDesktopWidget ?? "").length > 0
            || String(GlobalStates.selectedDesktopItem ?? "").length > 0
            || String(GlobalStates.desktopWidgetInspectorTarget ?? "").length > 0
            || Boolean(editControlsBar.manager && !editControlsBar.manager.externallyDocked && editControlsBar.manager.shown);
        if (!hasSel)
            return false;
        GlobalStates.clearDesktopWidgetSelection();
        GlobalStates.desktopWidgetInspectorTarget = "";
        if (editControlsBar.manager && !editControlsBar.manager.externallyDocked)
            editControlsBar.manager.shown = false;
        if (editControlsBar._autoSwitchedToSettings && editControlsBar.leftSection === "settings") {
            editControlsBar.leftSection = editControlsBar._sectionBeforeSettings || "all";
            editControlsBar._autoSwitchedToSettings = false;
        }
        return true;
    }

    function handleSubEscape(): bool {
        if (handleInputSubEscape())
            return true;
        if (clearEditSelection())
            return true;
        return false;
    }

    Connections {
        target: GlobalStates
        function onDesktopWidgetInspectorSerialChanged(): void {
            if (!editControlsBar.verticalLeftMode)
                return;
            const raw = String(GlobalStates.desktopWidgetInspectorTarget ?? "");
            const prefix = editControlsBar.outputName + "::";
            if (raw.length > 0 && (!raw.includes("::") || raw.startsWith(prefix))) {
                editControlsBar._autoSwitchToSettingsTab();
                if (GlobalStates.desktopEditMode && !GlobalStates._syncingUnifiedDesktopEdit)
                    GlobalStates.focusDesktopEditDock("left");
                else if (!GlobalStates.stageLeftDockExpanded)
                    GlobalStates.stageLeftDockExpanded = true;
            }
        }
    }

    Binding {
        target: editControlsBar.manager
        property: "externalDockParent"
        value: editControlsBar.verticalLeftMode
            ? leftInlineSettingsHost
            : (editControlsBar.hosted ? editControlsBar.abyssRightHost : null)
        when: editControlsBar.manager !== null && editControlsBar.manager.externalDockParent !== undefined
        restoreMode: Binding.RestoreBindingOrValue
    }
    readonly property var placement: Placement.choose(
        hosted ? abyssHost.editorWorkArea : {
            left: safeBounds.safeLeft,
            top: safeBounds.safeTop,
            right: safeBounds.safeRight,
            bottom: safeBounds.safeBottom
        },
        obstacles,
        GlobalStates.selectedDesktopWidget,
        desiredDepth
    )
    readonly property bool vertical: hosted && ["left", "right"].includes(placement.edge)
    readonly property real railExtent: vertical ? height : width
    readonly property bool compactHeader: width < 840
    readonly property bool ultraCompactHeader: width < 560
    readonly property bool iconOnlyHeader: width < 460

    property string activeTab: "widgets"
    property bool trayExpanded: true
    property string searchText: ""
    onActiveTabChanged: {
        if (horizontalDockLoader.item && horizontalDockLoader.item.activeTab !== activeTab)
            horizontalDockLoader.item.activeTab = activeTab;
    }
    onTrayExpandedChanged: {
        if (horizontalDockLoader.item && horizontalDockLoader.item.trayExpanded !== trayExpanded)
            horizontalDockLoader.item.trayExpanded = trayExpanded;
    }
    onSearchTextChanged: {
        if (horizontalDockLoader.item && horizontalDockLoader.item.searchText !== searchText)
            horizontalDockLoader.item.searchText = searchText;
    }

    readonly property string selectedWidgetKey: {
        const sel = String(GlobalStates.selectedDesktopWidget ?? "");
        const prefix = editControlsBar.outputName + "::";
        return sel.startsWith(prefix) ? sel.slice(prefix.length) : "";
    }
    onSelectedWidgetKeyChanged: {
        if (editControlsBar.verticalLeftMode
                && editControlsBar.selectedWidgetKey.length > 0
                && !editControlsBar._suppressAutoInspectOnSelect) {
            editControlsBar._autoSwitchToSettingsTab();
            if (GlobalStates.desktopEditMode && !GlobalStates._syncingUnifiedDesktopEdit) {
                if (!GlobalStates.desktopWidgetPointerActive)
                    GlobalStates.focusDesktopEditDock("left");
            } else if (!GlobalStates.stageLeftDockExpanded) {
                GlobalStates.stageLeftDockExpanded = true;
            }
        }
    }

    function selectWidgetAndInspect(layoutKey: string): void {
        const instanceKey = editControlsBar.outputName + "::" + layoutKey;
        GlobalStates.selectDesktopWidget(instanceKey);
        if (editControlsBar.verticalLeftMode) {
            editControlsBar._autoSwitchToSettingsTab();
            if (GlobalStates.desktopEditMode && !GlobalStates._syncingUnifiedDesktopEdit)
                GlobalStates.focusDesktopEditDock("left");
            else if (!GlobalStates.stageLeftDockExpanded)
                GlobalStates.stageLeftDockExpanded = true;
        }
    }

    function shouldShowWidgetInLeftGallery(enabled: bool, title: string, extraTags: string): bool {
        if (editControlsBar.leftSection === "active" && !enabled)
            return false;
        return editControlsBar.matchesSearch(title, extraTags);
    }

    readonly property int visibleLeftGalleryCount: {
        void Config.revision;
        let count = 0;
        for (let i = 0; i < editControlsBar.builtinWidgets.length; ++i) {
            const w = editControlsBar.builtinWidgets[i];
            const enabled = editControlsBar.isWidgetEnabled(w.key, w.defaultOn);
            if (editControlsBar.shouldShowWidgetInLeftGallery(enabled, w.label, w.key + " " + w.tags))
                count++;
        }
        const customs = CustomWidgets.ready ? CustomWidgets.widgets : [];
        for (let j = 0; j < customs.length; ++j) {
            const cw = customs[j];
            const enabled = editControlsBar.isWidgetEnabled("custom." + cw.id, false);
            if (editControlsBar.shouldShowWidgetInLeftGallery(enabled, cw.name, cw.id + " custom"))
                count++;
        }
        return count;
    }

    function selectedWidgetTitle(): string {
        const key = editControlsBar.selectedWidgetKey;
        if (!key)
            return "";
        for (let i = 0; i < editControlsBar.builtinWidgets.length; ++i) {
            if (editControlsBar.builtinWidgets[i].key === key)
                return editControlsBar.builtinWidgets[i].label;
        }
        if (key.startsWith("custom.") && CustomWidgets.ready) {
            const id = key.slice(7);
            for (let j = 0; j < CustomWidgets.widgets.length; ++j) {
                if (CustomWidgets.widgets[j].id === id)
                    return CustomWidgets.widgets[j].name || id;
            }
        }
        return key;
    }

    readonly property bool gridSnapEnabled: Boolean(Config.getNestedValue("background.widgets.editGrid.snap", true))
    readonly property int gridSizeValue: Number(Config.getNestedValue("background.widgets.editGrid.size", 32))
    readonly property int dynamicOpacityValue: Number(Config.getNestedValue("background.widgets.dynamicOpacity", 0))

    readonly property var builtinWidgets: [
        { key: "clock", icon: "schedule", label: Translation.tr("Clock"), defaultOn: true, accent: Appearance.colors.colPrimary, tags: "time analog digital date" },
        { key: "weather", icon: "cloud", label: Translation.tr("Weather"), defaultOn: false, accent: Appearance.colors.colSecondary, tags: "forecast temperature sky rain" },
        { key: "mediaControls", icon: "album", label: Translation.tr("Media"), defaultOn: false, accent: Appearance.colors.colTertiary, tags: "music player audio now playing spotify" },
        { key: "systemMonitor", icon: "monitor_heart", label: Translation.tr("System Monitor"), defaultOn: false, accent: CF.ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colTertiary, 0.45), tags: "cpu ram gpu vitals resources" },
        { key: "calendarUpcoming", icon: "event", label: Translation.tr("Upcoming Events"), defaultOn: false, accent: CF.ColorUtils.mix(Appearance.colors.colTertiary, Appearance.colors.colError, 0.55), tags: "calendar agenda schedule month" },
        { key: "notes", icon: "sticky_note_2", label: Translation.tr("Notes"), defaultOn: false, accent: CF.ColorUtils.mix(Appearance.colors.colTertiary, Appearance.colors.colSecondary, 0.55), tags: "memo sticky todo text" },
        { key: "battery", icon: "battery_full", label: Translation.tr("Battery"), defaultOn: false, accent: Appearance.colors.colSecondary, tags: "power charge laptop energy" },
        { key: "visualizer", icon: "graphic_eq", label: Translation.tr("Visualizer"), defaultOn: false, accent: Appearance.colors.colPrimary, tags: "spectrum cava equalizer sound wave" },
        { key: "newsTicker", icon: "newspaper", label: Translation.tr("News Ticker"), defaultOn: false, accent: Appearance.colors.colTertiary, tags: "rss headlines feed articles" },
        { key: "worldClock", icon: "public", label: Translation.tr("World Clock"), defaultOn: false, accent: Appearance.colors.colPrimary, tags: "timezone global cities utc" },
        { key: "uptime", icon: "avg_pace", label: Translation.tr("System Uptime"), defaultOn: false, accent: CF.ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colSecondary, 0.50), tags: "boot session duration timer" },
        { key: "userCard", icon: "account_circle", label: Translation.tr("User Card"), defaultOn: false, accent: Appearance.colors.colSecondary, tags: "profile avatar host whoami" },
        { key: "customImage", icon: "add_photo_alternate", label: Translation.tr("Custom Image"), defaultOn: false, accent: Appearance.colors.colTertiary, tags: "picture photo sticker frame" },
        { key: "imageConverter", icon: "transform", label: Translation.tr("Image Converter"), defaultOn: false, accent: CF.ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colSecondary, 0.35), tags: "png jpg webp format convert" },
        { key: "japaneseTypography", icon: "translate", label: Translation.tr("Japanese Typography"), defaultOn: false, accent: CF.ColorUtils.mix(Appearance.colors.colTertiary, Appearance.colors.colError, 0.40), tags: "kana kanji vertical quote" },
        { key: "github", icon: "deployed_code", label: Translation.tr("GitHub"), defaultOn: false, accent: Appearance.colors.colPrimary, tags: "github commits heatmap streak code activity" }
    ]

    function isWidgetEnabled(layoutKey: string, defaultOn: bool): bool {
        void Config.revision;
        if (layoutKey.startsWith("custom.")) {
            const baseDefault = Boolean(Config.getNestedValue("background.widgets." + layoutKey + ".enable", defaultOn));
            return DesktopWidgetLayout.enabled(editControlsBar.outputName, layoutKey, baseDefault);
        }
        if (typeof editControlsBar.windowContext?._widgetEnabled === "function") {
            const baseDefault = Boolean(Config.getNestedValue("background.widgets." + layoutKey + ".enable", defaultOn));
            return Boolean(editControlsBar.windowContext._widgetEnabled(layoutKey, baseDefault));
        }
        const fallback = Boolean(Config.getNestedValue("background.widgets." + layoutKey + ".enable", defaultOn));
        return DesktopWidgetLayout.enabled(editControlsBar.outputName, layoutKey, fallback);
    }

    function selectWidget(layoutKey: string): void {
        const instanceKey = editControlsBar.outputName + "::" + layoutKey;
        if (GlobalStates.selectedDesktopWidget === instanceKey) {
            GlobalStates.clearDesktopWidgetSelection();
        } else {
            GlobalStates.selectDesktopWidget(instanceKey);
        }
    }

    function toggleWidget(layoutKey: string, defaultOn: bool): void {
        const currentlyOn = editControlsBar.isWidgetEnabled(layoutKey, defaultOn);
        const nextState = !currentlyOn;
        DesktopWidgetLayout.setGloballyEnabled(layoutKey, nextState);
        const instanceKey = editControlsBar.outputName + "::" + layoutKey;
        editControlsBar._suppressAutoInspectOnSelect = true;
        try {
            if (nextState) {
                GlobalStates.selectDesktopWidget(instanceKey);
            } else if (GlobalStates.selectedDesktopWidget === instanceKey) {
                GlobalStates.clearDesktopWidgetSelection();
            }
        } finally {
            editControlsBar._suppressAutoInspectOnSelect = false;
        }
    }

    function matchesSearch(title: string, extraTags: string): bool {
        const q = editControlsBar.searchText.trim().toLowerCase();
        if (q.length === 0)
            return true;
        return String(title ?? "").toLowerCase().includes(q)
            || String(extraTags ?? "").toLowerCase().includes(q);
    }

    function shouldShowWidgetInGallery(enabled: bool, title: string, extraTags: string): bool {
        if (editControlsBar.activeTab === "active" && !enabled)
            return false;
        return editControlsBar.matchesSearch(title, extraTags);
    }

    readonly property int visibleGalleryCount: {
        void Config.revision;
        let count = 0;
        for (let i = 0; i < editControlsBar.builtinWidgets.length; ++i) {
            const w = editControlsBar.builtinWidgets[i];
            const enabled = editControlsBar.isWidgetEnabled(w.key, w.defaultOn);
            if (editControlsBar.shouldShowWidgetInGallery(enabled, w.label, w.key + " " + w.tags))
                count++;
        }
        const customs = CustomWidgets.ready ? CustomWidgets.widgets : [];
        for (let j = 0; j < customs.length; ++j) {
            const cw = customs[j];
            const enabled = editControlsBar.isWidgetEnabled("custom." + cw.id, false);
            if (editControlsBar.shouldShowWidgetInGallery(enabled, cw.name, cw.id + " custom"))
                count++;
        }
        return count;
    }

    readonly property int activeWidgetCount: {
        void Config.revision;
        let count = 0;
        for (let i = 0; i < editControlsBar.builtinWidgets.length; ++i) {
            const w = editControlsBar.builtinWidgets[i];
            if (editControlsBar.isWidgetEnabled(w.key, w.defaultOn))
                count++;
        }
        if (CustomWidgets.ready) {
            for (let j = 0; j < CustomWidgets.widgets.length; ++j) {
                const cw = CustomWidgets.widgets[j];
                if (editControlsBar.isWidgetEnabled("custom." + cw.id, false))
                    count++;
            }
        }
        return count;
    }

    readonly property bool outputHasPositionOverrides: {
        void Config.revision;
        const record = DesktopWidgetLayout.outputRecord(editControlsBar.outputName);
        const widgets = record?.widgets;
        if (!widgets || typeof widgets !== "object")
            return false;
        for (const key of Object.keys(widgets)) {
            const entry = widgets[key];
            if (entry && (entry.x !== undefined || entry.y !== undefined
                    || entry.xRatio !== undefined || entry.yRatio !== undefined
                    || entry.placementStrategy !== undefined))
                return true;
        }
        return false;
    }

    function resetOutputPositions(): void {
        const record = DesktopWidgetLayout.outputRecord(editControlsBar.outputName);
        const widgets = record?.widgets;
        if (!widgets || typeof widgets !== "object")
            return;
        for (const key of Object.keys(widgets))
            DesktopWidgetLayout.clearValues(editControlsBar.outputName, key,
                ["x", "y", "xRatio", "yRatio", "refWidth", "refHeight", "placementStrategy"]);
    }

    function resetSelectedWidgetPosition(): void {
        if (editControlsBar.selectedWidgetKey.length === 0)
            return;
        DesktopWidgetLayout.clearValues(
            editControlsBar.outputName,
            editControlsBar.selectedWidgetKey,
            ["x", "y", "xRatio", "yRatio", "refWidth", "refHeight", "placementStrategy"]
        );
    }

    function cycleGridSize(): void {
        const sizes = [16, 32, 48, 64];
        const idx = sizes.indexOf(editControlsBar.gridSizeValue);
        const next = sizes[(idx + 1) % sizes.length];
        Config.setNestedValue("background.widgets.editGrid.size", next);
    }

    function _toArray(v): var {
        if (Array.isArray(v))
            return v;
        if (v && typeof v === "object" && typeof v.length === "number" && v.objectName === undefined)
            return Array.from(v);
        return [];
    }

    function toggleWidgetScreen(screenName: string): void {
        const current = Config.getNestedValue("background.widgets.screenList", []) ?? [];
        const list = editControlsBar._toArray(current).slice();
        const idx = list.indexOf(screenName);
        if (idx === -1)
            list.push(screenName);
        else
            list.splice(idx, 1);
        Config.setNestedValue("background.widgets.screenList", list);
    }

    property string registeredOutput: ""
    function registerOutput(): void {
        if (registeredOutput === outputName)
            return;
        GlobalStates.unregisterDesktopWidgetEditor(registeredOutput, editControlsBar);
        registeredOutput = outputName;
        GlobalStates.registerDesktopWidgetEditor(registeredOutput, editControlsBar);
    }
    onOutputNameChanged: registerOutput()
    Component.onCompleted: {
        registerOutput()
        _horizontalDockSyncTimer.restart()
    }
    Component.onDestruction: GlobalStates.unregisterDesktopWidgetEditor(registeredOutput, editControlsBar)

    parent: verticalLeftMode
        ? abyssLeftHost.contentParent
        : (hosted ? abyssHost.contentParent : fallbackParent)
    width: verticalLeftMode
        ? abyssLeftHost.targetRecord.content.width
        : (hosted
            ? abyssHost.targetRecord.content.width
            : Math.max(0, Math.min(Math.round(safeBounds.safeWidth * 0.80), Math.min(1080, Math.max(320, horizontalDockLoader.item?.implicitWidth ?? 760)))))
    height: verticalLeftMode
        ? abyssLeftHost.targetRecord.content.height
        : (hosted ? abyssHost.targetRecord.content.height : (horizontalDockLoader.item?.implicitHeight ?? 144))
    x: anyHosted ? 0 : Math.round(safeBounds.safeLeft + (safeBounds.safeWidth - width) / 2)
    y: anyHosted ? 0 : Math.round(Math.max(safeBounds.safeTop, safeBounds.safeBottom - height))
    visible: verticalLeftMode
        ? abyssLeftHost.visualResident
        : (hosted ? abyssHost.visualResident : GlobalStates.widgetEditMode)
    enabled: GlobalStates.widgetEditMode

    MouseArea {
        anchors.fill: parent
        z: -1
        acceptedButtons: Qt.AllButtons
    }

    // ── Reusable Pill Chip for Grid & Custom Trays ──
    component TrayActionChip: Rectangle {
        id: chip
        property string icon: ""
        property string label: ""
        property bool activeState: false
        property bool accentStyle: false
        property string tooltipText: ""
        signal clicked()

        implicitHeight: 32
        implicitWidth: chipRow.implicitWidth + 22
        height: 32
        radius: 16
        opacity: chip.enabled ? 1.0 : 0.38
        scale: chipMouse.pressed && chip.enabled ? 0.96 : 1.0
        color: chip.accentStyle
            ? (chipMouse.containsMouse && chip.enabled
                ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.24)
                : CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.16))
            : (chip.activeState
                ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                : (chipMouse.containsMouse && chip.enabled
                    ? Appearance.colors.colLayer2Hover
                    : Qt.alpha(Appearance.colors.colLayer2, 0.65)))
        border.width: 1
        border.color: (chip.activeState || chip.accentStyle)
            ? Qt.alpha(Appearance.colors.colPrimary, 0.48)
            : Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: 120; easing.type: Easing.OutCubic }
        }
        Behavior on scale {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
        }

        Row {
            id: chipRow
            anchors.centerIn: parent
            spacing: 6

            MaterialSymbol {
                visible: chip.icon.length > 0
                anchors.verticalCenter: parent.verticalCenter
                text: chip.icon
                iconSize: 16
                color: (chip.activeState || chip.accentStyle)
                    ? Appearance.colors.colPrimary
                    : Appearance.colors.colOnLayer1
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: chip.label
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: (chip.activeState || chip.accentStyle) ? Font.DemiBold : Font.Medium
                color: (chip.activeState || chip.accentStyle)
                    ? Appearance.colors.colPrimary
                    : Appearance.colors.colOnLayer1
            }
        }

        MouseArea {
            id: chipMouse
            anchors.fill: parent
            enabled: chip.enabled
            hoverEnabled: true
            cursorShape: chip.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: chip.clicked()
        }

        StyledToolTip {
            position: "top"
            extraVisibleCondition: chipMouse.containsMouse && chip.tooltipText.length > 0
            text: chip.tooltipText
        }
    }

    // ── Single-branch Bespoke Miniature Widget Previews (inspired by iNiR v3.0.0 shelf cards) ──
    component WidgetMiniPreview: Item {
        id: previewHost
        required property string kind
        property bool viewportActive: true
        readonly property int status: previewLoader.status
        readonly property var item: previewLoader.item
        anchors.fill: parent

        Rectangle {
            objectName: "widgetMiniPreviewSkeleton"
            anchors.fill: parent
            anchors.margins: 4
            radius: 8
            color: Qt.alpha(Appearance.colors.colLayer2, 0.55)
            opacity: (previewLoader.active && previewLoader.status !== Loader.Ready) ? 1 : 0
            visible: opacity > 0.001
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
            }
            Column {
                anchors.centerIn: parent
                spacing: 5
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(44, Math.max(18, previewHost.width * 0.42))
                    height: 8
                    radius: 4
                    color: Qt.alpha(Appearance.colors.colOnLayer1, 0.14)
                }
                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(32, Math.max(14, previewHost.width * 0.28))
                    height: 6
                    radius: 3
                    color: Qt.alpha(Appearance.colors.colPrimary, 0.22)
                }
            }
        }

        Loader {
            id: previewLoader
            anchors.fill: parent
            opacity: status === Loader.Ready ? 1 : 0
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
            }
            asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software")
                && (Quickshell.env("QT_QPA_PLATFORM") !== "offscreen")
                && status !== Loader.Ready
            active: previewHost.viewportActive
                && editControlsBar.visible
                && (!editControlsBar.verticalLeftMode || GlobalStates.stageLeftDockVisualExpanded)
            sourceComponent: {
                switch (previewHost.kind) {
                case "clock": return clockPreviewComp;
                case "weather": return weatherPreviewComp;
                case "mediaControls": return mediaPreviewComp;
                case "systemMonitor": return monitorPreviewComp;
                case "calendarUpcoming": return calendarPreviewComp;
                case "notes": return notesPreviewComp;
                case "battery": return batteryPreviewComp;
                case "visualizer": return visualizerPreviewComp;
                case "newsTicker": return newsPreviewComp;
                case "worldClock": return worldClockPreviewComp;
                case "uptime": return uptimePreviewComp;
                case "userCard": return userCardPreviewComp;
                case "customImage": return customImagePreviewComp;
                case "imageConverter": return converterPreviewComp;
                case "japaneseTypography": return typographyPreviewComp;
                case "github": return githubPreviewComp;
                default: return null;
                }
            }
        }
    }

    Component {
        id: clockPreviewComp
        Item {
            Row {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 4
                spacing: 8

                Rectangle {
                    width: 38
                    height: 38
                    radius: 19
                    color: Qt.alpha(Appearance.colors.colLayer1, 0.55)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOnLayer1, 0.22)

                    Repeater {
                        model: 12
                        Rectangle {
                            required property int index
                            readonly property real ang: index * Math.PI / 6
                            width: index % 3 === 0 ? 2.5 : 1.5
                            height: width
                            radius: width / 2
                            x: 19 + Math.sin(ang) * 14.5 - width / 2
                            y: 19 - Math.cos(ang) * 14.5 - height / 2
                            color: Qt.alpha(Appearance.colors.colOnLayer1, index % 3 === 0 ? 0.65 : 0.28)
                        }
                    }

                    Rectangle {
                        x: 18.2
                        y: 10
                        width: 1.8
                        height: 9.5
                        radius: 0.9
                        color: Appearance.colors.colOnLayer1
                        transformOrigin: Item.Bottom
                        rotation: -58
                    }

                    Rectangle {
                        x: 18.3
                        y: 6.5
                        width: 1.5
                        height: 13
                        radius: 0.75
                        color: Appearance.colors.colPrimary
                        transformOrigin: Item.Bottom
                        rotation: 62
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 3.5
                        height: 3.5
                        radius: 1.75
                        color: Appearance.colors.colPrimary
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3

                    Row {
                        spacing: 3
                        StyledText {
                            text: "30"
                            font.pixelSize: 13
                            font.family: Appearance.font.family.numbers
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: 1
                            text: "OCT"
                            font.pixelSize: 8
                            font.weight: Font.Medium
                            color: Appearance.colors.colSubtext
                        }
                    }

                    Row {
                        spacing: 2.5
                        Repeater {
                            model: 5
                            Rectangle {
                                required property int index
                                width: index === 3 ? 6 : 4
                                height: 4
                                radius: 2
                                color: index === 3
                                    ? Appearance.colors.colPrimary
                                    : Qt.alpha(Appearance.colors.colSubtext, 0.35)
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: weatherPreviewComp
        Rectangle {
            radius: 8
            color: Qt.alpha(Appearance.colors.colSecondary, 0.12)

            Row {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.topMargin: 5
                anchors.leftMargin: 7
                spacing: 4

                StyledText {
                    text: "21°"
                    font.pixelSize: 13
                    font.family: Appearance.font.family.numbers
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnLayer1
                }

                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "partly_cloudy_day"
                    iconSize: 13
                    color: Appearance.colors.colSecondary
                }
            }

            Canvas {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: 6
                height: 20
                readonly property color lineCol: Appearance.colors.colTertiary
                readonly property color dotCol: Appearance.colors.colSecondary
                onLineColChanged: if (available) requestPaint()
                onDotColChanged: if (available) requestPaint()
                onPaint: {
                    if (width <= 0 || height <= 0)
                        return;
                    const ctx = getContext("2d");
                    if (!ctx)
                        return;
                    ctx.clearRect(0, 0, width, height);
                    ctx.strokeStyle = lineCol;
                    ctx.lineWidth = 1.6;
                    ctx.beginPath();
                    ctx.moveTo(2, height * 0.72);
                    ctx.bezierCurveTo(width * 0.32, height * 0.18, width * 0.64, height * 0.24, width - 6, height * 0.58);
                    ctx.stroke();

                    ctx.fillStyle = dotCol;
                    ctx.beginPath();
                    ctx.arc(width * 0.72, height * 0.42, 2.4, 0, Math.PI * 2);
                    ctx.fill();
                }
                Component.onCompleted: if (available) requestPaint()
                onWidthChanged: if (available) requestPaint()
            }
        }
    }

    Component {
        id: mediaPreviewComp
        Rectangle {
            radius: 8
            color: Qt.alpha(Appearance.colors.colTertiary, 0.12)

            Row {
                id: mediaInnerRow
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 6
                anchors.rightMargin: 22
                spacing: 7

                Rectangle {
                    width: 34
                    height: 34
                    radius: 8
                    color: Qt.alpha(Appearance.colors.colTertiary, 0.22)
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "music_note"
                        iconSize: 16
                        color: Appearance.colors.colTertiary
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(20, mediaInnerRow.width - 41)
                    spacing: 4

                    Rectangle {
                        width: Math.min(parent.width, 42)
                        height: 4.5
                        radius: 2.2
                        color: Qt.alpha(Appearance.colors.colOnLayer1, 0.72)
                    }
                    Rectangle {
                        width: Math.min(parent.width, 26)
                        height: 3.5
                        radius: 1.7
                        color: Qt.alpha(Appearance.colors.colSubtext, 0.45)
                    }
                    Rectangle {
                        width: parent.width
                        height: 3
                        radius: 1.5
                        color: Qt.alpha(Appearance.colors.colOnLayer1, 0.16)
                        Rectangle {
                            width: parent.width * 0.58
                            height: parent.height
                            radius: 1.5
                            color: Appearance.colors.colPrimary
                        }
                    }
                }
            }
        }
    }

    Component {
        id: monitorPreviewComp
        Rectangle {
            radius: 8
            color: Qt.alpha(Appearance.colors.colPrimary, 0.10)

            StyledText {
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.topMargin: 5
                anchors.leftMargin: 7
                text: "30%"
                font.pixelSize: 12
                font.family: Appearance.font.family.numbers
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }

            Column {
                anchors.bottom: parent.bottom
                anchors.right: parent.right
                anchors.bottomMargin: 7
                anchors.rightMargin: 7
                spacing: 4

                Rectangle {
                    width: 28
                    height: 3.5
                    radius: 1.7
                    color: Qt.alpha(Appearance.colors.colOnLayer1, 0.16)
                    Rectangle { width: 18; height: parent.height; radius: 1.7; color: Appearance.colors.colSecondary }
                }
                Rectangle {
                    width: 28
                    height: 3.5
                    radius: 1.7
                    color: Qt.alpha(Appearance.colors.colOnLayer1, 0.16)
                    Rectangle { width: 11; height: parent.height; radius: 1.7; color: Appearance.colors.colPrimary }
                }
            }

            Canvas {
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                anchors.leftMargin: 6
                anchors.bottomMargin: 5
                width: 58
                height: 22
                readonly property color strokeCol: Appearance.colors.colPrimary
                readonly property color fillCol: Qt.alpha(Appearance.colors.colPrimary, 0.22)
                onStrokeColChanged: if (available) requestPaint()
                onPaint: {
                    if (width <= 0 || height <= 0)
                        return;
                    const ctx = getContext("2d");
                    if (!ctx)
                        return;
                    ctx.clearRect(0, 0, width, height);
                    ctx.beginPath();
                    ctx.moveTo(0, height);
                    ctx.lineTo(0, height * 0.35);
                    ctx.lineTo(width * 0.35, height * 0.52);
                    ctx.lineTo(width * 0.68, height * 0.28);
                    ctx.lineTo(width, height * 0.76);
                    ctx.lineTo(width, height);
                    ctx.closePath();
                    ctx.fillStyle = fillCol;
                    ctx.fill();

                    ctx.beginPath();
                    ctx.moveTo(0, height * 0.35);
                    ctx.lineTo(width * 0.35, height * 0.52);
                    ctx.lineTo(width * 0.68, height * 0.28);
                    ctx.lineTo(width, height * 0.76);
                    ctx.strokeStyle = strokeCol;
                    ctx.lineWidth = 1.5;
                    ctx.stroke();
                }
                Component.onCompleted: if (available) requestPaint()
            }
        }
    }

    Component {
        id: calendarPreviewComp
        Rectangle {
            radius: 8
            color: Qt.alpha(Appearance.colors.colPrimary, 0.10)

            Row {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 8
                spacing: 9

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 2
                    Rectangle {
                        width: 14
                        height: 3.5
                        radius: 1.7
                        color: Appearance.colors.colError
                    }
                    StyledText {
                        text: "30"
                        font.pixelSize: 14
                        font.family: Appearance.font.family.numbers
                        font.weight: Font.Bold
                        color: Appearance.colors.colOnLayer1
                    }
                }

                Grid {
                    anchors.verticalCenter: parent.verticalCenter
                    columns: 5
                    spacing: 3.5
                    Repeater {
                        model: 15
                        Rectangle {
                            required property int index
                            width: 4.5
                            height: 4.5
                            radius: 2.25
                            color: index === 8
                                ? Appearance.colors.colPrimary
                                : Qt.alpha(Appearance.colors.colOnLayer1, index < 2 ? 0.15 : 0.36)
                        }
                    }
                }
            }
        }
    }

    Component {
        id: notesPreviewComp
        Item {
            Rectangle {
                anchors.centerIn: parent
                width: 34
                height: 38
                radius: 7
                color: Appearance.colors.colTertiaryContainer

                Column {
                    anchors.centerIn: parent
                    spacing: 4.5
                    Rectangle { width: 20; height: 2.6; radius: 1.3; color: Appearance.colors.colOnTertiaryContainer }
                    Rectangle { width: 20; height: 2.6; radius: 1.3; color: Appearance.colors.colOnTertiaryContainer }
                    Rectangle { width: 13; height: 2.6; radius: 1.3; color: Qt.alpha(Appearance.colors.colOnTertiaryContainer, 0.68) }
                }
            }
        }
    }

    Component {
        id: batteryPreviewComp
        Item {
            Column {
                anchors.centerIn: parent
                spacing: 1.5

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 8
                    height: 3
                    radius: 1.5
                    color: Qt.alpha(Appearance.colors.colSecondary, 0.72)
                }

                Rectangle {
                    width: 22
                    height: 34
                    radius: 5
                    color: Qt.alpha(Appearance.colors.colSecondary, 0.20)
                    border.width: 1.5
                    border.color: Appearance.colors.colSecondary

                    Rectangle {
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        anchors.margins: 3
                        height: 22
                        radius: 3
                        color: Appearance.colors.colSecondary
                    }
                }
            }
        }
    }

    Component {
        id: visualizerPreviewComp
        Item {
            Row {
                id: eqRow
                anchors.centerIn: parent
                height: 38
                spacing: 4

                Repeater {
                    model: [0.32, 0.62, 0.88, 0.52, 0.96, 0.72, 0.84, 0.45, 0.28]
                    Rectangle {
                        required property real modelData
                        required property int index
                        width: 4.5
                        height: Math.round(8 + modelData * 28)
                        y: Math.round((38 - height) / 2)
                        radius: 2.25
                        color: index % 2 === 0
                            ? Appearance.colors.colPrimary
                            : Qt.alpha(Appearance.colors.colTertiary, 0.88)
                    }
                }
            }
        }
    }

    Component {
        id: newsPreviewComp
        Rectangle {
            radius: 8
            color: Qt.alpha(Appearance.colors.colTertiary, 0.10)

            Column {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 8
                anchors.rightMargin: 22
                spacing: 5

                Rectangle {
                    width: 26
                    height: 11
                    radius: 5.5
                    color: Qt.alpha(Appearance.colors.colTertiary, 0.24)
                    StyledText {
                        anchors.centerIn: parent
                        text: "RSS"
                        font.pixelSize: 7
                        font.weight: Font.Bold
                        color: Appearance.colors.colTertiary
                    }
                }
                Rectangle { width: parent.width; height: 4; radius: 2; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.65) }
                Rectangle { width: parent.width * 0.68; height: 3.5; radius: 1.75; color: Qt.alpha(Appearance.colors.colSubtext, 0.42) }
            }
        }
    }

    Component {
        id: worldClockPreviewComp
        Item {
            Column {
                id: wcCol
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: 7
                anchors.rightMargin: 22
                spacing: 5

                Repeater {
                    model: [
                        { city: "TYO", time: "09:41", bright: true },
                        { city: "LON", time: "01:41", bright: false }
                    ]
                    Rectangle {
                        required property var modelData
                        width: Math.max(0, wcCol.width)
                        height: 18
                        radius: 6
                        color: Qt.alpha(Appearance.colors.colPrimary, modelData.bright ? 0.18 : 0.08)
                        Row {
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.leftMargin: 6
                            spacing: 6
                            StyledText {
                                text: modelData.city
                                font.pixelSize: 8
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colPrimary
                            }
                            StyledText {
                                text: modelData.time
                                font.pixelSize: 9
                                font.family: Appearance.font.family.numbers
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnLayer1
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: uptimePreviewComp
        Item {
            Column {
                anchors.centerIn: parent
                spacing: 6

                StyledText {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "14d 06h"
                    font.pixelSize: 12
                    font.family: Appearance.font.family.numbers
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colSecondary
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 2.5
                    Repeater {
                        model: 8
                        Rectangle {
                            required property int index
                            width: 6
                            height: 6
                            radius: 2
                            color: index < 6 ? Appearance.colors.colPrimary : Qt.alpha(Appearance.colors.colPrimary, 0.24)
                        }
                    }
                }
            }
        }
    }

    Component {
        id: userCardPreviewComp
        Item {
            Row {
                anchors.verticalCenter: parent.verticalCenter
                anchors.left: parent.left
                anchors.leftMargin: 8
                spacing: 8

                Rectangle {
                    width: 30
                    height: 30
                    radius: 15
                    color: Qt.alpha(Appearance.colors.colSecondary, 0.24)
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "person"
                        iconSize: 17
                        color: Appearance.colors.colSecondary
                    }
                    Rectangle {
                        anchors.right: parent.right
                        anchors.bottom: parent.bottom
                        width: 8
                        height: 8
                        radius: 4
                        color: Appearance.colors.colPrimary
                        border.width: 1.5
                        border.color: Appearance.colors.colLayer2
                    }
                }

                Column {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 4
                    Rectangle { width: 38; height: 4.5; radius: 2.25; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.7) }
                    Rectangle { width: 26; height: 3.5; radius: 1.75; color: Qt.alpha(Appearance.colors.colSecondary, 0.65) }
                }
            }
        }
    }

    Component {
        id: customImagePreviewComp
        Item {
            Rectangle {
                anchors.centerIn: parent
                width: 58
                height: 40
                radius: 7
                color: Qt.alpha(Appearance.colors.colTertiary, 0.14)
                clip: true

                Rectangle {
                    x: 11
                    y: 8
                    width: 8
                    height: 8
                    radius: 4
                    color: Appearance.colors.colSecondary
                }

                Rectangle {
                    x: 6
                    y: 23
                    width: 28
                    height: 28
                    radius: 4
                    rotation: 45
                    color: Qt.alpha(Appearance.colors.colTertiary, 0.42)
                }

                Rectangle {
                    x: 24
                    y: 19
                    width: 32
                    height: 32
                    radius: 4
                    rotation: 45
                    color: Qt.alpha(Appearance.colors.colPrimary, 0.48)
                }
            }
        }
    }

    Component {
        id: converterPreviewComp
        Item {
            Row {
                anchors.centerIn: parent
                spacing: 5

                Rectangle {
                    width: 28
                    height: 24
                    radius: 5
                    color: Qt.alpha(Appearance.colors.colSecondary, 0.22)
                    StyledText {
                        anchors.centerIn: parent
                        text: "PNG"
                        font.pixelSize: 8
                        font.weight: Font.Bold
                        color: Appearance.colors.colSecondary
                    }
                }

                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "arrow_forward"
                    iconSize: 13
                    color: Appearance.colors.colSubtext
                }

                Rectangle {
                    width: 32
                    height: 24
                    radius: 5
                    color: Qt.alpha(Appearance.colors.colPrimary, 0.22)
                    StyledText {
                        anchors.centerIn: parent
                        text: "WEBP"
                        font.pixelSize: 8
                        font.weight: Font.Bold
                        color: Appearance.colors.colPrimary
                    }
                }
            }
        }
    }

    Component {
        id: typographyPreviewComp
        Item {
            Row {
                anchors.centerIn: parent
                spacing: 7

                Rectangle {
                    width: 28
                    height: 34
                    radius: 6
                    color: Qt.alpha(Appearance.colors.colTertiary, 0.20)
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "translate"
                        iconSize: 16
                        color: Appearance.colors.colTertiary
                    }
                }

                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 3.5
                    Rectangle { width: 2.5; height: 28; radius: 1.25; color: Qt.alpha(Appearance.colors.colOnLayer1, 0.65) }
                    Rectangle { width: 2.5; height: 20; radius: 1.25; color: Qt.alpha(Appearance.colors.colSubtext, 0.45) }
                    Rectangle { width: 2.5; height: 24; radius: 1.25; color: Appearance.colors.colPrimary }
                }
            }
        }
    }

    Component {
        id: githubPreviewComp
        Item {
            Column {
                anchors.centerIn: parent
                spacing: 4

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 4
                    CustomIcon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 11
                        height: 11
                        source: "github-symbolic.svg"
                        colorize: true
                        color: Appearance.colors.colPrimary
                    }
                    Rectangle {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 30
                        height: 3.5
                        radius: 1.75
                        color: Qt.alpha(Appearance.colors.colOnLayer1, 0.65)
                    }
                }

                Grid {
                    anchors.horizontalCenter: parent.horizontalCenter
                    columns: 9
                    spacing: 2
                    Repeater {
                        model: [0, 1, 2, 0, 3, 2, 4, 1, 3,
                                1, 3, 4, 2, 1, 0, 3, 4, 2,
                                0, 2, 1, 4, 3, 2, 1, 2, 4]
                        Rectangle {
                            required property int modelData
                            width: 5.5
                            height: 5.5
                            radius: 1.5
                            color: modelData === 0
                                ? Qt.alpha(Appearance.colors.colOnLayer1, 0.14)
                                : Qt.alpha(Appearance.colors.colPrimary, 0.28 + 0.18 * modelData)
                        }
                    }
                }
            }
        }
    }

    // ── Merged Vertical Left Dock (Edit Widgets + Widget Settings in 1 panel) ──
    Item {
        id: verticalLeftDockSurface
        objectName: "desktopWidgetVerticalLeftDock"
        anchors.fill: parent
        visible: editControlsBar.verticalLeftMode
        clip: true

        // Minimized vertical rail (44px wide)
        Item {
            id: leftMinimizedRail
            objectName: "widgetLeftMinimizedRail"
            anchors.fill: parent
            visible: !GlobalStates.stageLeftDockVisualExpanded

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: GlobalStates.toggleStageDock("left")
            }

            Column {
                anchors.centerIn: parent
                spacing: 8

                RippleButton {
                    id: leftExpandBtn
                    objectName: "widgetLeftDockExpandButton"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 30
                    height: 30
                    padding: 0
                    buttonRadius: Appearance.rounding.full
                    colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.72)
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.14)
                    releaseAction: () => GlobalStates.toggleStageDock("left")
                    cancelAction: () => {}
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "keyboard_arrow_right"
                        iconSize: 18
                        color: Appearance.colors.colOnLayer1
                    }
                    StyledToolTip {
                        position: "right"
                        text: Translation.tr("Expand widgets panel")
                    }
                }

                MaterialSymbol {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "widgets"
                    iconSize: 18
                    color: Appearance.colors.colPrimary
                }

                Rectangle {
                    id: leftRailBadge
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.max(22, leftRailBadgeLabel.implicitWidth + 10)
                    height: 18
                    radius: 9
                    color: Appearance.colors.colPrimaryContainer
                    StyledText {
                        id: leftRailBadgeLabel
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: String(editControlsBar.activeWidgetCount)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.family: Appearance.font.family.numbers
                        font.weight: Font.DemiBold
                        color: CF.ColorUtils.ensureReadable(
                            Appearance.colors.colOnPrimaryContainer,
                            Appearance.colors.colPrimaryContainer,
                            5.0
                        )
                    }
                }
            }
        }

        // Expanded vertical merged panel
        ColumnLayout {
            id: leftExpandedCol
            anchors.fill: parent
            anchors.margins: 8
            spacing: 7
            visible: GlobalStates.stageLeftDockVisualExpanded

            // Header row: icon + title + quick Snap/Grid + Minimize
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                spacing: 5

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    text: "widgets"
                    iconSize: 17
                    color: Appearance.colors.colPrimary
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    text: Translation.tr("Widgets")
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnLayer1
                    elide: Text.ElideRight
                }

                RippleButton {
                    id: leftSnapBtn
                    objectName: "widgetLeftSnapButton"
                    Layout.alignment: Qt.AlignVCenter
                    width: 28
                    height: 28
                    padding: 0
                    buttonRadius: Appearance.rounding.full
                    toggled: editControlsBar.gridSnapEnabled
                    colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.62)
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                    releaseAction: () => Config.setNestedValue("background.widgets.editGrid.snap", !editControlsBar.gridSnapEnabled)
                    cancelAction: () => {}
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "grid_3x3"
                        iconSize: 15
                        color: leftSnapBtn.toggled
                            ? CF.ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                            : Appearance.colors.colOnLayer1
                    }
                    StyledToolTip {
                        position: "right"
                        text: Translation.tr("Snap to grid")
                    }
                }

                RippleButton {
                    id: leftGridSizeBtn
                    objectName: "widgetLeftGridSizeButton"
                    Layout.alignment: Qt.AlignVCenter
                    readonly property bool isCustomSize: editControlsBar.gridSizeValue !== 32
                    padding: 0
                    leftPadding: 0
                    rightPadding: 0
                    topPadding: 0
                    bottomPadding: 0
                    implicitWidth: Math.max(36, Math.ceil(leftGridSizeLbl.implicitWidth) + 14)
                    width: implicitWidth
                    height: 28
                    buttonRadius: Appearance.rounding.full
                    toggled: isCustomSize
                    colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.62)
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                    releaseAction: () => editControlsBar.cycleGridSize()
                    cancelAction: () => {}
                    contentItem: Item {
                        implicitWidth: leftGridSizeLbl.implicitWidth
                        implicitHeight: leftGridSizeLbl.implicitHeight
                        StyledText {
                            id: leftGridSizeLbl
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: String(editControlsBar.gridSizeValue)
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.numbers
                            font.weight: Font.DemiBold
                            color: leftGridSizeBtn.isCustomSize
                                ? CF.ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colOnLayer1
                        }
                    }
                    StyledToolTip {
                        position: "right"
                        text: Translation.tr("Grid size: %1px — click to cycle").arg(editControlsBar.gridSizeValue)
                    }
                }

                RippleButton {
                    id: leftCollapseBtn
                    objectName: "widgetLeftDockCollapseButton"
                    Layout.alignment: Qt.AlignVCenter
                    width: 28
                    height: 28
                    padding: 0
                    buttonRadius: Appearance.rounding.full
                    colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.62)
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                    releaseAction: () => GlobalStates.toggleStageDock("left")
                    cancelAction: () => {}
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "keyboard_arrow_left"
                        iconSize: 17
                        color: Appearance.colors.colOnLayer1
                    }
                    StyledToolTip {
                        position: "right"
                        text: Translation.tr("Minimize widgets panel")
                    }
                }
            }

            // 4-tab segmented pill strip: All | Active | Settings | Options
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                radius: 15
                color: Qt.alpha(Appearance.colors.colLayer2, 0.56)
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 3
                    spacing: 2

                    Repeater {
                        model: [
                            { key: "all", label: Translation.tr("All"), obj: "widgetLeftTabAll" },
                            { key: "active", label: Translation.tr("Active"), obj: "widgetLeftTabActive" },
                            { key: "settings", label: Translation.tr("Settings"), obj: "widgetLeftTabSettings" },
                            { key: "options", label: Translation.tr("Options"), obj: "widgetLeftTabOptions" }
                        ]
                        delegate: Rectangle {
                            id: leftTabPill
                            required property var modelData
                            readonly property bool active: editControlsBar.leftSection === modelData.key
                            objectName: modelData.obj
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            radius: 12
                            color: leftTabPill.active
                                ? Appearance.colors.colPrimaryContainer
                                : (leftTabMouse.containsMouse
                                    ? Qt.alpha(Appearance.colors.colOnLayer1, 0.08)
                                    : "transparent")
                            border.width: leftTabPill.active ? 1 : 0
                            border.color: leftTabPill.active
                                ? Qt.alpha(Appearance.colors.colPrimary, 0.45)
                                : "transparent"

                            Row {
                                anchors.centerIn: parent
                                spacing: 3

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, Math.max(0, leftTabPill.width - (leftTabDot.visible ? 16 : 10)))
                                    horizontalAlignment: Text.AlignHCenter
                                    text: leftTabPill.modelData.label
                                    elide: Text.ElideRight
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: leftTabPill.active ? Font.DemiBold : Font.Medium
                                    color: leftTabPill.active
                                        ? CF.ColorUtils.ensureReadable(
                                            Appearance.colors.colOnPrimaryContainer,
                                            Appearance.colors.colPrimaryContainer,
                                            5.0)
                                        : (leftTabMouse.containsMouse
                                            ? Appearance.colors.colOnLayer1
                                            : Appearance.colors.colSubtext)
                                }

                                Rectangle {
                                    id: leftTabDot
                                    visible: leftTabPill.modelData.key === "settings" && editControlsBar.selectedWidgetKey.length > 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 5
                                    height: 5
                                    radius: 2.5
                                    color: Appearance.colors.colPrimary
                                }
                            }

                            MouseArea {
                                id: leftTabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    editControlsBar._autoSwitchedToSettings = false;
                                    editControlsBar.leftSection = leftTabPill.modelData.key;
                                }
                            }
                        }
                    }
                }
            }

            // Body stack
            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true

                // ── View 1: All / Active Vertical 2-Column Gallery ──
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 7
                    visible: editControlsBar.leftSection === "all" || editControlsBar.leftSection === "active"

                    // Search pill
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 30
                        radius: 15
                        color: leftSearchInput.activeFocus
                            ? Qt.alpha(Appearance.colors.colLayer2, 0.92)
                            : Qt.alpha(Appearance.colors.colLayer2, 0.60)
                        border.width: 1
                        border.color: leftSearchInput.activeFocus
                            ? Qt.alpha(Appearance.colors.colPrimary, 0.62)
                            : Qt.alpha(Appearance.colors.colOutlineVariant, 0.26)

                        MouseArea {
                            anchors.fill: parent
                            z: 0
                            cursorShape: Qt.IBeamCursor
                            onClicked: leftSearchInput.forceActiveFocus()
                        }

                        RowLayout {
                            z: 1
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 6
                            spacing: 6

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                text: "search"
                                iconSize: 15
                                color: leftSearchInput.activeFocus
                                    ? Appearance.colors.colPrimary
                                    : Appearance.colors.colSubtext
                            }

                            TextInput {
                                id: leftSearchInput
                                objectName: "widgetLeftSearchInput"
                                Layout.alignment: Qt.AlignVCenter
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumWidth: 0
                                verticalAlignment: TextInput.AlignVCenter
                                font.family: Appearance.font.family.main
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colOnLayer1
                                selectionColor: Qt.alpha(Appearance.colors.colPrimary, 0.35)
                                selectedTextColor: Appearance.colors.colOnLayer1
                                selectByMouse: true
                                clip: true
                                Component.onCompleted: {
                                    if (leftSearchInput.text !== editControlsBar.searchText) {
                                        editControlsBar._syncingLeftSearch = true;
                                        leftSearchInput.text = editControlsBar.searchText;
                                        editControlsBar._syncingLeftSearch = false;
                                    }
                                }
                                onTextChanged: {
                                    if (editControlsBar._syncingLeftSearch)
                                        return;
                                    editControlsBar._syncingLeftSearch = true;
                                    if (editControlsBar.searchText !== text)
                                        editControlsBar.searchText = text;
                                    editControlsBar._syncingLeftSearch = false;
                                }
                                Connections {
                                    target: editControlsBar
                                    function onSearchTextChanged(): void {
                                        if (editControlsBar._syncingLeftSearch)
                                            return;
                                        if (leftSearchInput.text !== editControlsBar.searchText) {
                                            editControlsBar._syncingLeftSearch = true;
                                            leftSearchInput.text = editControlsBar.searchText;
                                            editControlsBar._syncingLeftSearch = false;
                                        }
                                    }
                                }
                                Keys.onEscapePressed: event => {
                                    if (leftSearchInput.text.length > 0) {
                                        leftSearchInput.text = "";
                                        editControlsBar.searchText = "";
                                        event.accepted = true;
                                    } else {
                                        leftSearchInput.focus = false;
                                        event.accepted = true;
                                    }
                                }
                                StyledText {
                                    visible: leftSearchInput.text.length === 0
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Search widgets...")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                }
                            }

                            Rectangle {
                                visible: leftSearchInput.text.length > 0
                                Layout.alignment: Qt.AlignVCenter
                                width: 18
                                height: 18
                                radius: 9
                                color: leftSearchClearMouse.containsMouse
                                    ? Appearance.colors.colLayer3Hover
                                    : Qt.alpha(Appearance.colors.colLayer3, 0.72)
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "close"
                                    iconSize: 12
                                    color: Appearance.colors.colSubtext
                                }
                                MouseArea {
                                    id: leftSearchClearMouse
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: {
                                        leftSearchInput.text = "";
                                        editControlsBar.searchText = "";
                                    }
                                }
                            }
                        }
                    }

                    // Scrollable vertical widget grid + Custom Widgets section
                    Flickable {
                        id: leftGalleryFlickable
                        objectName: "desktopWidgetLeftGallery"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        contentWidth: width
                        contentHeight: leftGalleryCol.implicitHeight + 8
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: leftGalleryCol
                            width: leftGalleryFlickable.width
                            spacing: 10

                            Grid {
                                id: leftBuiltinGrid
                                objectName: "widgetEditLeftBuiltinGrid"
                                width: parent.width
                                columns: width >= 200 ? 2 : 1
                                spacing: 8
                                readonly property real cellW: columns === 1
                                    ? Math.max(96, Math.floor(width))
                                    : Math.max(96, Math.floor((width - spacing) / 2))

                                Repeater {
                                    model: editControlsBar.verticalLeftMode ? editControlsBar.builtinWidgets : []
                                    delegate: AbyssCustomizationTile {
                                        id: leftBuiltinTile
                                        required property var modelData
                                        readonly property bool widgetEnabled: editControlsBar.isWidgetEnabled(modelData.key, modelData.defaultOn)
                                        visible: editControlsBar.shouldShowWidgetInLeftGallery(
                                            widgetEnabled, modelData.label, modelData.key + " " + modelData.tags)
                                        tileId: modelData.key
                                        title: modelData.label
                                        icon: modelData.icon
                                        accentColor: modelData.accent
                                        active: widgetEnabled
                                        selected: editControlsBar.selectedWidgetKey === modelData.key
                                        badgeVisible: true
                                        separateBadgeClick: true
                                        badgeIconOverride: widgetEnabled ? "check" : "add"
                                        tileWidth: leftBuiltinGrid.cellW
                                        previewHeight: 60
                                        tooltipText: widgetEnabled
                                            ? Translation.tr("%1 — active (click to configure, badge to toggle)").arg(modelData.label)
                                            : Translation.tr("%1 — click to configure, + to enable").arg(modelData.label)
                                        onClicked: editControlsBar.selectWidgetAndInspect(modelData.key)
                                        onBadgeClicked: editControlsBar.toggleWidget(modelData.key, modelData.defaultOn)

                                        WidgetMiniPreview {
                                            kind: leftBuiltinTile.modelData.key
                                            viewportActive: leftGalleryFlickable.height > 0
                                                && (leftBuiltinTile.y + leftBuiltinTile.height >= leftGalleryFlickable.contentY - 120)
                                                && (leftBuiltinTile.y <= leftGalleryFlickable.contentY + leftGalleryFlickable.height + 120)
                                        }
                                    }
                                }

                                Repeater {
                                    model: editControlsBar.verticalLeftMode && CustomWidgets.ready ? CustomWidgets.widgets : []
                                    delegate: AbyssCustomizationTile {
                                        id: leftCustomTile
                                        required property var modelData
                                        readonly property string layoutKey: "custom." + modelData.id
                                        readonly property bool widgetEnabled: editControlsBar.isWidgetEnabled(layoutKey, false)
                                        visible: editControlsBar.shouldShowWidgetInLeftGallery(
                                            widgetEnabled, modelData.name, modelData.id + " custom")
                                        tileId: layoutKey
                                        title: modelData.name || modelData.id
                                        icon: modelData.icon || "extension"
                                        active: widgetEnabled
                                        selected: editControlsBar.selectedWidgetKey === layoutKey
                                        badgeVisible: true
                                        separateBadgeClick: true
                                        badgeIconOverride: widgetEnabled ? "check" : "add"
                                        tileWidth: leftBuiltinGrid.cellW
                                        previewHeight: 60
                                        tooltipText: widgetEnabled
                                            ? Translation.tr("%1 — active (click to configure)").arg(modelData.name || modelData.id)
                                            : Translation.tr("%1 — click to configure, + to enable").arg(modelData.name || modelData.id)
                                        onClicked: editControlsBar.selectWidgetAndInspect(layoutKey)
                                        onBadgeClicked: editControlsBar.toggleWidget(layoutKey, false)
                                    }
                                }
                            }

                            // Empty gallery message
                            Column {
                                visible: editControlsBar.visibleLeftGalleryCount === 0
                                width: parent.width
                                topPadding: 18
                                bottomPadding: 12
                                spacing: 6
                                MaterialSymbol {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: editControlsBar.searchText.trim().length > 0 ? "search_off" : "widgets"
                                    iconSize: 22
                                    color: Appearance.colors.colSubtext
                                }
                                StyledText {
                                    width: parent.width - 12
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    text: editControlsBar.searchText.trim().length > 0
                                        ? Translation.tr("No widgets match \"%1\"").arg(editControlsBar.searchText.trim())
                                        : Translation.tr("No active widgets on this display")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                }
                            }

                            // Compact Custom Widgets footer card (Create / Reload / Folder)
                            Rectangle {
                                visible: editControlsBar.leftSection === "all" && editControlsBar.searchText.trim().length === 0
                                width: parent.width
                                height: customFooterCol.implicitHeight + 16
                                radius: Appearance.rounding.normal
                                color: CF.ColorUtils.tonalStep(
                                    Appearance.colors.colLayer1Base,
                                    (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                    1.06)

                                ColumnLayout {
                                    id: customFooterCol
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 6

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 4
                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: Translation.tr("Custom Widgets")
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            font.weight: Font.DemiBold
                                            color: Appearance.colors.colSubtext
                                            elide: Text.ElideRight
                                        }
                                        RippleButton {
                                            width: 24; height: 24; padding: 0; buttonRadius: Appearance.rounding.full
                                            colBackground: "transparent"
                                            colBackgroundHover: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.08)
                                            releaseAction: () => CustomWidgets.reload()
                                            cancelAction: () => {}
                                            contentItem: MaterialSymbol { anchors.centerIn: parent; text: "refresh"; iconSize: 14; color: Appearance.colors.colOnLayer1 }
                                            StyledToolTip { position: "right"; text: Translation.tr("Reload custom widgets") }
                                        }
                                        RippleButton {
                                            width: 24; height: 24; padding: 0; buttonRadius: Appearance.rounding.full
                                            colBackground: "transparent"
                                            colBackgroundHover: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.08)
                                            releaseAction: () => CustomWidgets.openWidgetDir("")
                                            cancelAction: () => {}
                                            contentItem: MaterialSymbol { anchors.centerIn: parent; text: "folder_open"; iconSize: 14; color: Appearance.colors.colOnLayer1 }
                                            StyledToolTip { position: "right"; text: Translation.tr("Open widgets folder") }
                                        }
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        MaterialTextField {
                                            id: leftCustomWidgetNameInput
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            height: 28
                                            enableSettingsSearch: false
                                            placeholderText: Translation.tr("New widget...")
                                            text: editControlsBar.newCustomWidgetName
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            onTextChanged: if (editControlsBar.newCustomWidgetName !== text) editControlsBar.newCustomWidgetName = text
                                            onAccepted: {
                                                const nm = editControlsBar.newCustomWidgetName.trim();
                                                if (nm.length > 0) {
                                                    CustomWidgets.create(nm);
                                                    CustomWidgets.reload();
                                                    editControlsBar.newCustomWidgetName = "";
                                                }
                                            }
                                        }
                                        RippleButton {
                                            width: 28; height: 28; padding: 0; buttonRadius: Appearance.rounding.full
                                            enabled: editControlsBar.newCustomWidgetName.trim().length > 0
                                            opacity: enabled ? 1.0 : 0.42
                                            colBackground: Appearance.colors.colPrimaryContainer
                                            colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                                            releaseAction: () => {
                                                const nm = editControlsBar.newCustomWidgetName.trim();
                                                if (nm.length > 0) {
                                                    CustomWidgets.create(nm);
                                                    CustomWidgets.reload();
                                                    editControlsBar.newCustomWidgetName = "";
                                                }
                                            }
                                            cancelAction: () => {}
                                            contentItem: MaterialSymbol {
                                                anchors.centerIn: parent
                                                text: "add"
                                                iconSize: 15
                                                color: CF.ColorUtils.ensureReadable(
                                                    Appearance.colors.colOnPrimaryContainer,
                                                    Appearance.colors.colPrimaryContainer,
                                                    5.0)
                                            }
                                            StyledToolTip { position: "right"; text: Translation.tr("Create custom QML widget") }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ── View 2: Merged Inline Widget Settings ──
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 6
                    visible: editControlsBar.leftSection === "settings"

                    RowLayout {
                        visible: editControlsBar.selectedWidgetKey.length > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        spacing: 6

                        RippleButton {
                            objectName: "widgetLeftBackToGalleryButton"
                            padding: 0
                            leftPadding: 0
                            rightPadding: 0
                            topPadding: 0
                            bottomPadding: 0
                            implicitWidth: backRow.implicitWidth + 14
                            height: 26
                            buttonRadius: Appearance.rounding.full
                            colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.62)
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            releaseAction: () => editControlsBar.leftSection = "all"
                            cancelAction: () => {}
                            contentItem: Item {
                                implicitWidth: backRow.implicitWidth
                                implicitHeight: backRow.implicitHeight
                                Row {
                                    id: backRow
                                    anchors.centerIn: parent
                                    spacing: 3
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "arrow_back"
                                        iconSize: 13
                                        color: Appearance.colors.colOnLayer1
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: Translation.tr("Widgets")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.Medium
                                        color: Appearance.colors.colOnLayer1
                                    }
                                }
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            horizontalAlignment: Text.AlignRight
                            text: editControlsBar.selectedWidgetTitle()
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colPrimary
                            elide: Text.ElideRight
                        }

                        RippleButton {
                            width: 24; height: 24; padding: 0; buttonRadius: Appearance.rounding.full
                            colBackground: "transparent"
                            colBackgroundHover: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.08)
                            releaseAction: () => GlobalStates.clearDesktopWidgetSelection()
                            cancelAction: () => {}
                            contentItem: MaterialSymbol { anchors.centerIn: parent; text: "close"; iconSize: 14; color: Appearance.colors.colSubtext }
                            StyledToolTip { position: "right"; text: Translation.tr("Deselect widget") }
                        }
                    }

                    // Plain Item host for reparented WidgetManagerPanel (no Layout clipping!)
                    Item {
                        id: leftInlineSettingsHost
                        objectName: "widgetLeftInlineSettingsHost"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        visible: editControlsBar.verticalLeftMode
                            && GlobalStates.stageLeftDockVisualExpanded
                            && editControlsBar.leftSection === "settings"
                            && editControlsBar.selectedWidgetKey.length > 0
                        clip: true
                    }

                    // Empty selection state inside Settings tab (lazy-loaded on first Settings visit)
                    Loader {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        active: editControlsBar._settingsTabVisited || editControlsBar.leftSection === "settings"
                        visible: active && editControlsBar.selectedWidgetKey.length === 0
                        sourceComponent: Flickable {
                            contentWidth: width
                            contentHeight: noSelectionCol.implicitHeight + 8
                            clip: true
                            boundsBehavior: Flickable.StopAtBounds

                            Column {
                                id: noSelectionCol
                                width: parent.width
                                topPadding: 14
                                spacing: 10

                                MaterialSymbol {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    text: "tune"
                                    iconSize: 24
                                    color: Appearance.colors.colSubtext
                                }

                                StyledText {
                                    width: parent.width - 12
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    horizontalAlignment: Text.AlignHCenter
                                    wrapMode: Text.WordWrap
                                    text: Translation.tr("Click any widget on the desktop or pick one below to edit its settings")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colSubtext
                                }

                                Column {
                                    width: parent.width
                                    spacing: 4
                                    Repeater {
                                        model: editControlsBar.builtinWidgets
                                        delegate: RippleButton {
                                            required property var modelData
                                            readonly property bool enabledWidget: editControlsBar.isWidgetEnabled(modelData.key, modelData.defaultOn)
                                            visible: enabledWidget
                                            width: parent.width
                                            height: visible ? 34 : 0
                                            padding: 0
                                            buttonRadius: Appearance.rounding.small
                                            colBackground: CF.ColorUtils.tonalStep(
                                                Appearance.colors.colLayer1Base,
                                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                                1.06)
                                            colBackgroundHover: CF.ColorUtils.tonalStep(
                                                Appearance.colors.colLayer1Base,
                                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.044,
                                                1.08)
                                            releaseAction: () => editControlsBar.selectWidgetAndInspect(modelData.key)
                                            cancelAction: () => {}
                                            contentItem: Item {
                                                Row {
                                                    anchors.centerIn: parent
                                                    spacing: 6
                                                    MaterialSymbol {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: modelData.icon
                                                        iconSize: 15
                                                        color: Appearance.colors.colPrimary
                                                    }
                                                    StyledText {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: modelData.label
                                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                                        font.weight: Font.Medium
                                                        color: Appearance.colors.colOnLayer1
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    Repeater {
                                        model: editControlsBar.verticalLeftMode && CustomWidgets.ready ? CustomWidgets.widgets : []
                                        delegate: RippleButton {
                                            required property var modelData
                                            readonly property string layoutKey: "custom." + modelData.id
                                            readonly property bool enabledWidget: editControlsBar.isWidgetEnabled(layoutKey, false)
                                            visible: enabledWidget
                                            width: parent.width
                                            height: visible ? 34 : 0
                                            padding: 0
                                            buttonRadius: Appearance.rounding.small
                                            colBackground: CF.ColorUtils.tonalStep(
                                                Appearance.colors.colLayer1Base,
                                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                                1.06)
                                            colBackgroundHover: CF.ColorUtils.tonalStep(
                                                Appearance.colors.colLayer1Base,
                                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.044,
                                                1.08)
                                            releaseAction: () => editControlsBar.selectWidgetAndInspect(layoutKey)
                                            cancelAction: () => {}
                                            contentItem: Item {
                                                Row {
                                                    anchors.centerIn: parent
                                                    spacing: 6
                                                    MaterialSymbol {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: modelData.icon || "extension"
                                                        iconSize: 15
                                                        color: Appearance.colors.colPrimary
                                                    }
                                                    StyledText {
                                                        anchors.verticalCenter: parent.verticalCenter
                                                        text: modelData.name || modelData.id
                                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                                        font.weight: Font.Medium
                                                        color: Appearance.colors.colOnLayer1
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                RippleButton {
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    padding: 0
                                    implicitWidth: browseBtnLbl.implicitWidth + 24
                                    height: 30
                                    buttonRadius: Appearance.rounding.full
                                    colBackground: Appearance.colors.colPrimaryContainer
                                    colBackgroundHover: Appearance.colors.colPrimaryContainerHover
                                    releaseAction: () => editControlsBar.leftSection = "all"
                                    cancelAction: () => {}
                                    contentItem: Item {
                                        implicitWidth: browseBtnLbl.implicitWidth
                                        implicitHeight: browseBtnLbl.implicitHeight
                                        StyledText {
                                            id: browseBtnLbl
                                            anchors.centerIn: parent
                                            horizontalAlignment: Text.AlignHCenter
                                            text: Translation.tr("Browse Widgets")
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                            font.weight: Font.DemiBold
                                            color: CF.ColorUtils.ensureReadable(
                                                Appearance.colors.colOnPrimaryContainer,
                                                Appearance.colors.colPrimaryContainer,
                                                5.0)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // ── View 3: Grid, Style, Window Fade, Displays & Power Options (lazy-loaded on first Options visit) ──
                Loader {
                    id: leftOptionsLoader
                    anchors.fill: parent
                    active: editControlsBar._optionsTabVisited || editControlsBar.leftSection === "options"
                    visible: active && editControlsBar.leftSection === "options"
                    sourceComponent: Flickable {
                        id: leftOptionsFlickable
                        contentWidth: width
                        contentHeight: leftOptionsCol.implicitHeight + 10
                        clip: true
                        boundsBehavior: Flickable.StopAtBounds

                        Column {
                            id: leftOptionsCol
                            width: leftOptionsFlickable.width
                            spacing: 8

                        // Card 1: Widget Style
                        Rectangle {
                            width: parent.width
                            height: optStyleCol.implicitHeight + 16
                            radius: Appearance.rounding.normal
                            color: CF.ColorUtils.tonalStep(
                                Appearance.colors.colLayer1Base,
                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                1.06)

                            Column {
                                id: optStyleCol
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                                spacing: 6
                                StyledText {
                                    text: Translation.tr("Widget Style")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colSubtext
                                }
                                RowLayout {
                                    width: parent.width
                                    spacing: 6
                                    TrayActionChip {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        icon: "view_quilt"
                                        label: Translation.tr("Panel")
                                        activeState: {
                                            void Config.revision;
                                            return String(Config.getNestedValue("background.widgets.style", "panel")) === "panel";
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.style", "panel")
                                    }
                                    TrayActionChip {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        icon: "layers"
                                        label: Translation.tr("Island")
                                        activeState: {
                                            void Config.revision;
                                            return String(Config.getNestedValue("background.widgets.style", "panel")) === "island";
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.style", "island")
                                    }
                                }
                            }
                        }

                        // Card 2: Grid & Positions
                        Rectangle {
                            width: parent.width
                            height: optGridCol.implicitHeight + 16
                            radius: Appearance.rounding.normal
                            color: CF.ColorUtils.tonalStep(
                                Appearance.colors.colLayer1Base,
                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                1.06)

                            Column {
                                id: optGridCol
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                                spacing: 6
                                StyledText {
                                    text: Translation.tr("Grid & Positions")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colSubtext
                                }
                                Flow {
                                    width: parent.width
                                    spacing: 5
                                    TrayActionChip {
                                        icon: editControlsBar.gridSnapEnabled ? "grid_on" : "grid_off"
                                        label: editControlsBar.gridSnapEnabled ? Translation.tr("Snap On") : Translation.tr("Freeform")
                                        activeState: editControlsBar.gridSnapEnabled
                                        onClicked: Config.setNestedValue("background.widgets.editGrid.snap", !editControlsBar.gridSnapEnabled)
                                    }
                                    Repeater {
                                        model: [16, 32, 48, 64]
                                        TrayActionChip {
                                            required property int modelData
                                            label: modelData + "px"
                                            activeState: editControlsBar.gridSizeValue === modelData
                                            onClicked: Config.setNestedValue("background.widgets.editGrid.size", modelData)
                                        }
                                    }
                                    TrayActionChip {
                                        icon: "my_location"
                                        label: Translation.tr("Reset Selected")
                                        enabled: editControlsBar.selectedWidgetKey.length > 0
                                        onClicked: editControlsBar.resetSelectedWidgetPosition()
                                    }
                                    TrayActionChip {
                                        icon: "restart_alt"
                                        label: Translation.tr("Reset Display")
                                        enabled: editControlsBar.outputHasPositionOverrides
                                        onClicked: editControlsBar.resetOutputPositions()
                                    }
                                }
                            }
                        }

                        // Card 3: Window Fade
                        Rectangle {
                            width: parent.width
                            height: optFadeCol.implicitHeight + 16
                            radius: Appearance.rounding.normal
                            color: CF.ColorUtils.tonalStep(
                                Appearance.colors.colLayer1Base,
                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                1.06)

                            Column {
                                id: optFadeCol
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                                spacing: 6
                                StyledText {
                                    text: Translation.tr("Window Fade")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colSubtext
                                }
                                Flow {
                                    width: parent.width
                                    spacing: 5
                                    Repeater {
                                        model: [
                                            { val: 0, label: Translation.tr("Full") },
                                            { val: 30, label: Translation.tr("30%") },
                                            { val: 60, label: Translation.tr("60%") }
                                        ]
                                        TrayActionChip {
                                            required property var modelData
                                            label: modelData.label
                                            activeState: editControlsBar.dynamicOpacityValue === modelData.val
                                            onClicked: Config.setNestedValue("background.widgets.dynamicOpacity", modelData.val)
                                        }
                                    }
                                }
                            }
                        }

                        // Card 4: Displays
                        Rectangle {
                            width: parent.width
                            height: optDispCol.implicitHeight + 16
                            radius: Appearance.rounding.normal
                            color: CF.ColorUtils.tonalStep(
                                Appearance.colors.colLayer1Base,
                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                1.06)

                            Column {
                                id: optDispCol
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                                spacing: 6
                                StyledText {
                                    text: Translation.tr("Displays")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colSubtext
                                }
                                Flow {
                                    width: parent.width
                                    spacing: 5
                                    TrayActionChip {
                                        icon: "monitor"
                                        label: Translation.tr("All")
                                        activeState: {
                                            void Config.revision;
                                            const list = editControlsBar._toArray(Config.getNestedValue("background.widgets.screenList", []));
                                            return list.length === 0;
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.screenList", [])
                                    }
                                    Repeater {
                                        model: Quickshell.screens
                                        delegate: TrayActionChip {
                                            required property var modelData
                                            readonly property string scrName: String(modelData?.name ?? "")
                                            icon: "desktop_windows"
                                            label: scrName
                                            activeState: {
                                                void Config.revision;
                                                const list = editControlsBar._toArray(Config.getNestedValue("background.widgets.screenList", []));
                                                return list.indexOf(scrName) !== -1;
                                            }
                                            onClicked: editControlsBar.toggleWidgetScreen(scrName)
                                        }
                                    }
                                }
                            }
                        }

                        // Card 5: Power & Motion
                        Rectangle {
                            width: parent.width
                            height: optPowerCol.implicitHeight + 16
                            radius: Appearance.rounding.normal
                            color: CF.ColorUtils.tonalStep(
                                Appearance.colors.colLayer1Base,
                                (Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1 : 1) * 0.022,
                                1.06)

                            Column {
                                id: optPowerCol
                                anchors { left: parent.left; right: parent.right; top: parent.top; margins: 8 }
                                spacing: 6
                                Row {
                                    spacing: 6
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: Translation.tr("Power & Motion")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colSubtext
                                    }
                                    Rectangle {
                                        anchors.verticalCenter: parent.verticalCenter
                                        height: 16
                                        width: leftPowerStatusText.implicitWidth + 10
                                        radius: 8
                                        color: WidgetPowerManager.widgetsActive
                                            ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                                            : CF.ColorUtils.applyAlpha(Appearance.colors.colError, 0.18)
                                        StyledText {
                                            id: leftPowerStatusText
                                            anchors.centerIn: parent
                                            text: WidgetPowerManager.widgetsActive ? Translation.tr("Active") : Translation.tr("Paused")
                                            font.pixelSize: Appearance.font.pixelSize.smallest - 1
                                            font.weight: Font.DemiBold
                                            color: WidgetPowerManager.widgetsActive ? Appearance.colors.colPrimary : Appearance.colors.colError
                                        }
                                    }
                                }
                                Flow {
                                    width: parent.width
                                    spacing: 5
                                    TrayActionChip {
                                        icon: "bolt"
                                        label: Translation.tr("Enable")
                                        activeState: {
                                            void Config.revision;
                                            return Boolean(Config.getNestedValue("background.widgets.powerSaving.enable", true));
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.powerSaving.enable",
                                            !Boolean(Config.getNestedValue("background.widgets.powerSaving.enable", true)))
                                    }
                                    TrayActionChip {
                                        icon: "sports_esports"
                                        label: Translation.tr("Game")
                                        activeState: {
                                            void Config.revision;
                                            return Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnGameMode", true));
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.powerSaving.pauseOnGameMode",
                                            !Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnGameMode", true)))
                                    }
                                    TrayActionChip {
                                        icon: "fullscreen"
                                        label: Translation.tr("Fullscreen")
                                        activeState: {
                                            void Config.revision;
                                            return Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnFullscreen", true));
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.powerSaving.pauseOnFullscreen",
                                            !Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnFullscreen", true)))
                                    }
                                    TrayActionChip {
                                        icon: "web_asset"
                                        label: Translation.tr("Windows")
                                        activeState: {
                                            void Config.revision;
                                            return Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent", false));
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent",
                                            !Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent", false)))
                                    }
                                    TrayActionChip {
                                        icon: "pause_circle"
                                        label: Translation.tr("Badge")
                                        activeState: {
                                            void Config.revision;
                                            return Boolean(Config.getNestedValue("background.widgets.powerSaving.showPausedEffect", true));
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.powerSaving.showPausedEffect",
                                            !Boolean(Config.getNestedValue("background.widgets.powerSaving.showPausedEffect", true)))
                                    }
                                    TrayActionChip {
                                        objectName: "widgetDockAdaptPanChip"
                                        icon: "open_with"
                                        label: Translation.tr("Wallpaper Pan")
                                        tooltipText: Translation.tr("Adapt widget colors to wallpaper pan")
                                        activeState: {
                                            void Config.revision;
                                            return Boolean(Config.getNestedValue("background.widgets.adaptColorsToWallpaperPosition", false));
                                        }
                                        onClicked: Config.setNestedValue("background.widgets.adaptColorsToWallpaperPosition",
                                            !Boolean(Config.getNestedValue("background.widgets.adaptColorsToWallpaperPosition", false)))
                                    }
                                }
                            }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Main 2-Tier Abyss Customization Dock (Standalone / Non-Unified Fallback — lazy-loaded) ──
    readonly property bool _wantHorizontalDock: !editControlsBar.verticalLeftMode && !editControlsBar.expectsVerticalLeftHost
    property bool _horizontalDockActive: false
    Timer {
        id: _horizontalDockSyncTimer
        interval: 0
        repeat: false
        onTriggered: {
            const want = editControlsBar._wantHorizontalDock
            if (editControlsBar._horizontalDockActive !== want)
                editControlsBar._horizontalDockActive = want
        }
    }
    on_WantHorizontalDockChanged: _horizontalDockSyncTimer.restart()

    Loader {
        id: horizontalDockLoader
        anchors.fill: parent
        active: editControlsBar._horizontalDockActive
        visible: active
        sourceComponent: Component {
            AbyssCustomizationDock {
                id: dock
                anchors.fill: parent
                embeddedSurface: editControlsBar.hosted
                verticalPadding: editControlsBar.hosted ? 2 : 7
                horizontalPadding: editControlsBar.hosted ? 10 : 14
                trayHeight: editControlsBar.hosted ? 105 : 107
                contentPreferredWidth: dock.activeTab === "grid"
                    ? Math.ceil(gridTrayRow.implicitWidth + 12)
                    : (dock.activeTab === "power"
                        ? Math.ceil(powerTrayRow.implicitWidth + 12)
                        : Math.ceil(tileGalleryRow.implicitWidth + 12))

                showUndo: false
                showRedo: false
                showCancel: true
                cancelObjectName: "widgetDockCancelButton"
                autoSwitchTab: false

                activeTab: editControlsBar.activeTab
                trayExpanded: editControlsBar.trayExpanded
                searchText: editControlsBar.searchText
                onActiveTabChanged: if (editControlsBar.activeTab !== activeTab) editControlsBar.activeTab = activeTab
                onTrayExpandedChanged: if (editControlsBar.trayExpanded !== trayExpanded) editControlsBar.trayExpanded = trayExpanded
                onSearchTextChanged: if (editControlsBar.searchText !== searchText) editControlsBar.searchText = searchText
        tabs: [
            {
                key: "widgets",
                label: editControlsBar.iconOnlyHeader ? "" : Translation.tr("Widgets"),
                icon: (editControlsBar.iconOnlyHeader || !editControlsBar.ultraCompactHeader) ? "widgets" : "",
                objectName: "widgetDockTabWidgets",
                tooltipText: Translation.tr("Browse all desktop widgets")
            },
            {
                key: "active",
                label: editControlsBar.iconOnlyHeader ? "" : Translation.tr("Active"),
                icon: (editControlsBar.iconOnlyHeader || !editControlsBar.ultraCompactHeader) ? "visibility" : "",
                badge: editControlsBar.compactHeader || editControlsBar.activeWidgetCount === 0
                    ? "" : String(editControlsBar.activeWidgetCount),
                objectName: "widgetDockTabActive",
                tooltipText: Translation.tr("Show currently active widgets on this display")
            },
            {
                key: "grid",
                label: editControlsBar.iconOnlyHeader ? "" : (editControlsBar.compactHeader ? Translation.tr("Grid") : Translation.tr("Grid & Style")),
                icon: (editControlsBar.iconOnlyHeader || !editControlsBar.ultraCompactHeader) ? "grid_on" : "",
                objectName: "widgetDockTabGrid",
                tooltipText: Translation.tr("Configure widget style, grid snap, cell size and positions")
            },
            {
                key: "power",
                label: editControlsBar.iconOnlyHeader ? "" : (editControlsBar.compactHeader ? Translation.tr("Power") : Translation.tr("Power & Displays")),
                icon: (editControlsBar.iconOnlyHeader || !editControlsBar.ultraCompactHeader) ? "bolt" : "",
                objectName: "widgetDockTabPower",
                tooltipText: Translation.tr("Configure widget displays and power-saving rules")
            }
        ]

        showSearch: editControlsBar.width >= 640 && (dock.activeTab === "widgets" || dock.activeTab === "active")
        searchPlaceholder: Translation.tr("Search widgets...")
        searchObjectName: "widgetDockSearchInput"

        doneLabel: Translation.tr("Done")
        doneObjectName: "widgetDockDoneButton"

        onTabClicked: key => {
            if (dock.activeTab === key) {
                dock.trayExpanded = !dock.trayExpanded;
            } else {
                dock.activeTab = key;
                dock.trayExpanded = true;
            }
        }

        onCancelClicked: {
            if (editControlsBar.manager)
                editControlsBar.manager.shown = false;
            if (GlobalStates.desktopEditMode)
                GlobalStates.cancelDesktopEditing();
            else
                GlobalStates.cancelWidgetEditMode();
        }
        onDoneClicked: {
            if (editControlsBar.manager)
                editControlsBar.manager.shown = false;
            if (GlobalStates.desktopEditMode)
                GlobalStates.commitDesktopEditing(false);
            else
                GlobalStates.commitWidgetEditMode();
        }

        leadingControls: [
            RippleButton {
                id: collapseTrayBtn
                objectName: "widgetDockCollapseButton"
                visible: editControlsBar.width >= 480
                width: 30
                height: 30
                buttonRadius: Appearance.rounding.full
                colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.55)
                colBackgroundHover: Appearance.colors.colLayer2Hover
                colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                downAction: () => {
                    dock.trayExpanded = !dock.trayExpanded;
                }
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: dock.trayExpanded ? "keyboard_arrow_down" : "keyboard_arrow_up"
                    iconSize: 18
                    color: Appearance.colors.colOnLayer1
                }
                StyledToolTip {
                    text: dock.trayExpanded
                        ? Translation.tr("Collapse customization tray")
                        : Translation.tr("Expand customization tray")
                }
            }
        ]

        trailingControls: [
            // Non-Stage Inspector toggle chip
            Loader {
                id: inspectorChipLoader
                active: !DesktopEditStage.stageEnabled || !editControlsBar.abyssMode
                visible: active
                sourceComponent: Component {
                    RippleButton {
                        id: inspectorChipBtn
                        objectName: "widgetDockInspectorButton"
                        readonly property bool shown: Boolean(editControlsBar.manager?.shown)
                        padding: 0
                        leftPadding: 0
                        rightPadding: 0
                        topPadding: 0
                        bottomPadding: 0
                        implicitWidth: Math.max(30, Math.ceil(inspectorChipRow.implicitWidth) + (inspectorLabel.visible ? 16 : 0))
                        width: implicitWidth
                        implicitHeight: 30
                        height: 30
                        buttonRadius: Appearance.rounding.full
                        toggled: inspectorChipBtn.shown
                        colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.55)
                        colBackgroundHover: Appearance.colors.colLayer2Hover
                        colBackgroundToggled: CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                        colBackgroundToggledHover: CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.26)
                        colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                        downAction: () => {
                            if (editControlsBar.manager)
                                editControlsBar.manager.shown = !editControlsBar.manager.shown;
                        }
                        contentItem: Item {
                            implicitWidth: inspectorChipRow.implicitWidth
                            implicitHeight: inspectorChipRow.implicitHeight
                            Row {
                                id: inspectorChipRow
                                anchors.centerIn: parent
                                spacing: inspectorLabel.visible ? 4 : 0
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "tune"
                                    iconSize: 15
                                    color: inspectorChipBtn.shown ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    id: inspectorLabel
                                    visible: editControlsBar.width >= 600
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Inspector")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.DemiBold
                                    color: inspectorChipBtn.shown ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                                }
                            }
                        }
                        StyledToolTip {
                            text: inspectorChipBtn.shown
                                ? Translation.tr("Hide widget inspector")
                                : Translation.tr("Open widget inspector")
                        }
                    }
                }
            },

            // Snap quick-action toggle
            RippleButton {
                id: gridSnapBtn
                objectName: "widgetDockSnapButton"
                visible: editControlsBar.width >= 440
                width: 30
                height: 30
                buttonRadius: Appearance.rounding.full
                toggled: editControlsBar.gridSnapEnabled
                colBackground: Qt.alpha(Appearance.colors.colLayer2, 0.55)
                colBackgroundHover: Appearance.colors.colLayer2Hover
                colBackgroundToggled: CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                colBackgroundToggledHover: CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.26)
                colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                downAction: () => {
                    Config.setNestedValue("background.widgets.editGrid.snap", !editControlsBar.gridSnapEnabled);
                }
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "grid_3x3"
                    iconSize: 17
                    color: gridSnapBtn.toggled ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                }
                StyledToolTip { text: Translation.tr("Snap to grid") }
            },

            // Grid size cycle badge (16 / 32 / 48 / 64)
            RippleButton {
                id: gridSizeBtn
                objectName: "widgetDockGridSizeButton"
                visible: editControlsBar.width >= 520
                readonly property bool isCustomSize: editControlsBar.gridSizeValue !== 32
                padding: 0
                leftPadding: 0
                rightPadding: 0
                topPadding: 0
                bottomPadding: 0
                implicitWidth: Math.max(48, Math.ceil(gridSizeBtnRow.implicitWidth) + 16)
                width: implicitWidth
                implicitHeight: 30
                height: 30
                buttonRadius: Appearance.rounding.full
                colBackground: isCustomSize
                    ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.16)
                    : Qt.alpha(Appearance.colors.colLayer2, 0.55)
                colBackgroundHover: Appearance.colors.colLayer2Hover
                colRipple: CF.ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.12)
                downAction: () => editControlsBar.cycleGridSize()
                contentItem: Item {
                    implicitWidth: gridSizeBtnRow.implicitWidth
                    implicitHeight: gridSizeBtnRow.implicitHeight
                    Row {
                        id: gridSizeBtnRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "grid_4x4"
                            iconSize: 14
                            verticalAlignment: Text.AlignVCenter
                            color: gridSizeBtn.isCustomSize ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: String(editControlsBar.gridSizeValue)
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.family: Appearance.font.family.numbers
                            font.weight: Font.DemiBold
                            verticalAlignment: Text.AlignVCenter
                            color: gridSizeBtn.isCustomSize ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                        }
                    }
                }
                StyledToolTip {
                    text: Translation.tr("Grid size: %1px — click to cycle").arg(editControlsBar.gridSizeValue)
                }
            }
        ]

        // ── Tier 2A: Widgets & Active Horizontal Tile Gallery ──
        Flickable {
            id: rail
            objectName: "desktopWidgetEditorRail"
            visible: dock.activeTab === "widgets" || dock.activeTab === "active"
            anchors.fill: parent
            contentWidth: Math.max(width, tileGalleryRow.implicitWidth + 8)
            contentHeight: height
            clip: true
            interactive: contentWidth > width
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.HorizontalFlick

            function scrollBy(delta: real): void {
                const maxX = Math.max(0, contentWidth - width);
                contentX = Math.max(0, Math.min(maxX, contentX + delta));
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const px = event.pixelDelta.x;
                    const py = event.pixelDelta.y;
                    if (px !== 0 || py !== 0) {
                        const pDelta = Math.abs(px) > Math.abs(py) ? -px : -py;
                        rail.scrollBy(pDelta);
                    } else {
                        const ax = event.angleDelta.x;
                        const ay = event.angleDelta.y;
                        const aDelta = Math.abs(ax) > Math.abs(ay) ? -ax : -ay;
                        rail.scrollBy(aDelta === 0 ? 0 : (aDelta / 120) * 168);
                    }
                    event.accepted = true;
                }
            }

            Row {
                id: tileGalleryRow
                x: 4
                height: rail.height
                spacing: 10

                Repeater {
                    model: editControlsBar.verticalLeftMode ? [] : editControlsBar.builtinWidgets
                    delegate: AbyssCustomizationTile {
                        id: builtinTile
                        required property var modelData
                        readonly property bool widgetEnabled: editControlsBar.isWidgetEnabled(modelData.key, modelData.defaultOn)
                        visible: editControlsBar.shouldShowWidgetInGallery(widgetEnabled, modelData.label, modelData.key + " " + modelData.tags)
                        y: Math.round((tileGalleryRow.height - height) / 2)
                        tileId: modelData.key
                        title: modelData.label
                        icon: modelData.icon
                        accentColor: modelData.accent
                        active: widgetEnabled
                        selected: editControlsBar.selectedWidgetKey === modelData.key
                        badgeVisible: widgetEnabled
                        badgeIconOverride: widgetEnabled ? "check" : ""
                        tileWidth: 132
                        previewHeight: 68
                        tooltipText: widgetEnabled
                            ? Translation.tr("%1 — active (click to configure)").arg(modelData.label)
                            : Translation.tr("%1 — click to select and configure").arg(modelData.label)
                        onClicked: editControlsBar.selectWidget(modelData.key)

                        WidgetMiniPreview {
                            kind: builtinTile.modelData.key
                        }
                    }
                }

                Repeater {
                    model: CustomWidgets.ready ? CustomWidgets.widgets : []
                    delegate: AbyssCustomizationTile {
                        id: customGalleryTile
                        required property var modelData
                        readonly property string layoutKey: "custom." + modelData.id
                        readonly property bool widgetEnabled: editControlsBar.isWidgetEnabled(layoutKey, false)
                        visible: editControlsBar.shouldShowWidgetInGallery(widgetEnabled, modelData.name, modelData.id + " custom")
                        y: Math.round((tileGalleryRow.height - height) / 2)
                        tileId: layoutKey
                        title: modelData.name || modelData.id
                        icon: modelData.icon || "extension"
                        active: widgetEnabled
                        selected: editControlsBar.selectedWidgetKey === layoutKey
                        badgeVisible: widgetEnabled
                        badgeIconOverride: widgetEnabled ? "check" : ""
                        tileWidth: 132
                        previewHeight: 68
                        tooltipText: widgetEnabled
                            ? Translation.tr("%1 — active (click to configure)").arg(modelData.name || modelData.id)
                            : Translation.tr("%1 — click to select and configure").arg(modelData.name || modelData.id)
                        onClicked: editControlsBar.selectWidget(layoutKey)
                    }
                }
            }

            // Empty state for Search or Empty Active filter
            Row {
                visible: editControlsBar.visibleGalleryCount === 0
                anchors.centerIn: parent
                spacing: 8

                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: dock.searchText.trim().length > 0 ? "search_off" : "widgets"
                    iconSize: 20
                    color: Appearance.colors.colSubtext
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: dock.searchText.trim().length > 0
                        ? Translation.tr("No widgets match \"%1\"").arg(dock.searchText.trim())
                        : Translation.tr("No active widgets on this display — switch to Widgets to add some")
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: Appearance.colors.colSubtext
                }
            }
        }

        // ── Tier 2B: Grid & Snap Controls ──
        Flickable {
            id: gridTrayFlickable
            visible: dock.activeTab === "grid"
            anchors.fill: parent
            contentWidth: Math.max(width, gridTrayRow.implicitWidth + 8)
            contentHeight: height
            clip: true
            interactive: contentWidth > width
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.HorizontalFlick

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const ax = event.angleDelta.x;
                    const ay = event.angleDelta.y;
                    const d = Math.abs(ax) > Math.abs(ay) ? -ax : -ay;
                    const maxX = Math.max(0, gridTrayFlickable.contentWidth - gridTrayFlickable.width);
                    gridTrayFlickable.contentX = Math.max(0, Math.min(maxX, gridTrayFlickable.contentX + (d / 120) * 140));
                    event.accepted = true;
                }
            }

            Row {
                id: gridTrayRow
                x: 4
                height: gridTrayFlickable.height
                spacing: 12

                // Group 0: Widget Style (Panel vs Island)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: styleGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: styleGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        StyledText {
                            text: Translation.tr("Widget Style")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colSubtext
                        }

                        Row {
                            spacing: 6
                            TrayActionChip {
                                objectName: "widgetDockStylePanelChip"
                                icon: "view_quilt"
                                label: Translation.tr("Panel")
                                activeState: {
                                    void Config.revision;
                                    return String(Config.getNestedValue("background.widgets.style", "panel")) === "panel";
                                }
                                tooltipText: Translation.tr("Use standard panel surface styling for widgets")
                                onClicked: Config.setNestedValue("background.widgets.style", "panel")
                            }
                            TrayActionChip {
                                objectName: "widgetDockStyleIslandChip"
                                icon: "layers"
                                label: Translation.tr("Island")
                                activeState: {
                                    void Config.revision;
                                    return String(Config.getNestedValue("background.widgets.style", "panel")) === "island";
                                }
                                tooltipText: Translation.tr("Use frosted island styling for widgets")
                                onClicked: Config.setNestedValue("background.widgets.style", "island")
                            }
                        }
                    }
                }

                // Group 1: Snap & Guides
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: snapGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: snapGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        StyledText {
                            text: Translation.tr("Snap & Guides")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colSubtext
                        }

                        Row {
                            spacing: 6
                            TrayActionChip {
                                icon: editControlsBar.gridSnapEnabled ? "grid_on" : "grid_off"
                                label: editControlsBar.gridSnapEnabled
                                    ? Translation.tr("Snap On")
                                    : Translation.tr("Freeform")
                                activeState: editControlsBar.gridSnapEnabled
                                tooltipText: Translation.tr("Toggle magnetic grid snapping and alignment lattice")
                                onClicked: Config.setNestedValue("background.widgets.editGrid.snap", !editControlsBar.gridSnapEnabled)
                            }
                        }
                    }
                }

                // Group 2: Grid Cell Size Presets (16 / 32 / 48 / 64px)
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: sizeGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: sizeGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        StyledText {
                            text: Translation.tr("Grid Cell Size & Guide Style")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colSubtext
                        }

                        Row {
                            spacing: 6
                            Repeater {
                                model: [
                                    { size: 16, label: Translation.tr("16px Fine"), tip: Translation.tr("Fine 16px grid with guide lines") },
                                    { size: 32, label: Translation.tr("32px Dots"), tip: Translation.tr("Default 32px dot lattice") },
                                    { size: 48, label: Translation.tr("48px Wide"), tip: Translation.tr("Wide 48px grid with guide lines") },
                                    { size: 64, label: Translation.tr("64px Block"), tip: Translation.tr("Coarse 64px block grid with guide lines") }
                                ]
                                TrayActionChip {
                                    required property var modelData
                                    label: modelData.label
                                    activeState: editControlsBar.gridSizeValue === modelData.size
                                    tooltipText: modelData.tip
                                    onClicked: Config.setNestedValue("background.widgets.editGrid.size", modelData.size)
                                }
                            }
                        }
                    }
                }

                // Group 3: Fade With Windows
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: fadeGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: fadeGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        StyledText {
                            text: Translation.tr("Window Fade")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colSubtext
                        }

                        Row {
                            spacing: 6
                            Repeater {
                                model: [
                                    { val: 0, label: Translation.tr("Always Full") },
                                    { val: 30, label: Translation.tr("Soft 30%") },
                                    { val: 60, label: Translation.tr("Dim 60%") }
                                ]
                                TrayActionChip {
                                    required property var modelData
                                    label: modelData.label
                                    activeState: editControlsBar.dynamicOpacityValue === modelData.val
                                    tooltipText: Translation.tr("Dim desktop widgets when workspace windows are open")
                                    onClicked: Config.setNestedValue("background.widgets.dynamicOpacity", modelData.val)
                                }
                            }
                        }
                    }
                }

                // Group 4: Reset Positions
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: resetGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: resetGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        StyledText {
                            text: Translation.tr("Positions")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colSubtext
                        }

                        Row {
                            spacing: 6
                            TrayActionChip {
                                objectName: "widgetDockResetSelectedButton"
                                icon: "my_location"
                                label: Translation.tr("Reset Selected")
                                enabled: editControlsBar.selectedWidgetKey.length > 0
                                tooltipText: Translation.tr("Reset the selected widget back to its default position")
                                onClicked: editControlsBar.resetSelectedWidgetPosition()
                            }
                            TrayActionChip {
                                objectName: "widgetDockResetPositionsButton"
                                icon: "restart_alt"
                                label: Translation.tr("Reset Display")
                                enabled: editControlsBar.outputHasPositionOverrides
                                tooltipText: Translation.tr("Reset all widget positions on this display")
                                onClicked: editControlsBar.resetOutputPositions()
                            }
                        }
                    }
                }
            }
        }

        // ── Tier 2B2: Power & Displays ──
        Flickable {
            id: powerTrayFlickable
            visible: dock.activeTab === "power"
            anchors.fill: parent
            contentWidth: Math.max(width, powerTrayRow.implicitWidth + 8)
            contentHeight: height
            clip: true
            interactive: contentWidth > width
            boundsBehavior: Flickable.StopAtBounds
            flickableDirection: Flickable.HorizontalFlick

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const ax = event.angleDelta.x;
                    const ay = event.angleDelta.y;
                    const d = Math.abs(ax) > Math.abs(ay) ? -ax : -ay;
                    const maxX = Math.max(0, powerTrayFlickable.contentWidth - powerTrayFlickable.width);
                    powerTrayFlickable.contentX = Math.max(0, Math.min(maxX, powerTrayFlickable.contentX + (d / 120) * 140));
                    event.accepted = true;
                }
            }

            Row {
                id: powerTrayRow
                x: 4
                height: powerTrayFlickable.height
                spacing: 12

                // Displays Card
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: displaysGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: displaysGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        StyledText {
                            text: Translation.tr("Displays")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colSubtext
                        }

                        Row {
                            spacing: 6
                            TrayActionChip {
                                objectName: "widgetDockAllDisplaysChip"
                                icon: "monitor"
                                label: Translation.tr("All monitors")
                                activeState: {
                                    void Config.revision;
                                    const list = editControlsBar._toArray(Config.getNestedValue("background.widgets.screenList", []));
                                    return list.length === 0;
                                }
                                tooltipText: Translation.tr("Show widgets on all connected displays")
                                onClicked: Config.setNestedValue("background.widgets.screenList", [])
                            }
                            Repeater {
                                model: Quickshell.screens
                                delegate: TrayActionChip {
                                    required property var modelData
                                    readonly property string scrName: String(modelData?.name ?? "")
                                    icon: "desktop_windows"
                                    label: scrName
                                    activeState: {
                                        void Config.revision;
                                        const list = editControlsBar._toArray(Config.getNestedValue("background.widgets.screenList", []));
                                        return list.indexOf(scrName) !== -1;
                                    }
                                    tooltipText: Translation.tr("Toggle widgets on %1").arg(scrName)
                                    onClicked: editControlsBar.toggleWidgetScreen(scrName)
                                }
                            }
                        }
                    }
                }

                // Power Saving Card
                Rectangle {
                    anchors.verticalCenter: parent.verticalCenter
                    height: 82
                    width: powerGroupCol.implicitWidth + 24
                    radius: Math.min(14, Appearance.rounding.normal)
                    color: Qt.alpha(editControlsBar.abyssMode ? AbyssStyle.surfaceRaised : Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    Column {
                        id: powerGroupCol
                        anchors.centerIn: parent
                        spacing: 8

                        Row {
                            spacing: 8
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Power & Motion")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colSubtext
                            }
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                height: 18
                                width: statusBadgeText.implicitWidth + 12
                                radius: 9
                                color: WidgetPowerManager.widgetsActive
                                    ? CF.ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                                    : CF.ColorUtils.applyAlpha(Appearance.colors.colError, 0.18)
                                StyledText {
                                    id: statusBadgeText
                                    anchors.centerIn: parent
                                    text: WidgetPowerManager.widgetsActive ? Translation.tr("Active") : Translation.tr("Paused")
                                    font.pixelSize: Appearance.font.pixelSize.smallest - 1
                                    font.weight: Font.DemiBold
                                    color: WidgetPowerManager.widgetsActive ? Appearance.colors.colPrimary : Appearance.colors.colError
                                }
                            }
                        }

                        Row {
                            spacing: 6
                            TrayActionChip {
                                objectName: "widgetDockPowerEnableChip"
                                icon: "bolt"
                                label: Translation.tr("Enable")
                                activeState: {
                                    void Config.revision;
                                    return Boolean(Config.getNestedValue("background.widgets.powerSaving.enable", true));
                                }
                                tooltipText: Translation.tr("Automatically pause widget updates to save battery")
                                onClicked: Config.setNestedValue("background.widgets.powerSaving.enable",
                                    !Boolean(Config.getNestedValue("background.widgets.powerSaving.enable", true)))
                            }
                            TrayActionChip {
                                icon: "sports_esports"
                                label: Translation.tr("Game Mode")
                                activeState: {
                                    void Config.revision;
                                    return Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnGameMode", true));
                                }
                                tooltipText: Translation.tr("Pause widgets during Game Mode")
                                onClicked: Config.setNestedValue("background.widgets.powerSaving.pauseOnGameMode",
                                    !Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnGameMode", true)))
                            }
                            TrayActionChip {
                                icon: "fullscreen"
                                label: Translation.tr("Fullscreen")
                                activeState: {
                                    void Config.revision;
                                    return Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnFullscreen", true));
                                }
                                tooltipText: Translation.tr("Pause widgets when a window is fullscreen")
                                onClicked: Config.setNestedValue("background.widgets.powerSaving.pauseOnFullscreen",
                                    !Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseOnFullscreen", true)))
                            }
                            TrayActionChip {
                                icon: "web_asset"
                                label: Translation.tr("Windows Open")
                                activeState: {
                                    void Config.revision;
                                    return Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent", false));
                                }
                                tooltipText: Translation.tr("Pause widgets when windows cover the desktop")
                                onClicked: Config.setNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent",
                                    !Boolean(Config.getNestedValue("background.widgets.powerSaving.pauseWhenWindowsPresent", false)))
                            }
                            TrayActionChip {
                                icon: "pause_circle"
                                label: Translation.tr("Paused Badge")
                                activeState: {
                                    void Config.revision;
                                    return Boolean(Config.getNestedValue("background.widgets.powerSaving.showPausedEffect", true));
                                }
                                tooltipText: Translation.tr("Show subtle dim indicator when widgets are paused")
                                onClicked: Config.setNestedValue("background.widgets.powerSaving.showPausedEffect",
                                    !Boolean(Config.getNestedValue("background.widgets.powerSaving.showPausedEffect", true)))
                            }
                            TrayActionChip {
                                objectName: "widgetDockAdaptPanChipHorizontal"
                                icon: "open_with"
                                label: Translation.tr("Wallpaper Pan")
                                tooltipText: Translation.tr("Adapt widget colors to wallpaper pan")
                                activeState: {
                                    void Config.revision;
                                    return Boolean(Config.getNestedValue("background.widgets.adaptColorsToWallpaperPosition", false));
                                }
                                onClicked: Config.setNestedValue("background.widgets.adaptColorsToWallpaperPosition",
                                    !Boolean(Config.getNestedValue("background.widgets.adaptColorsToWallpaperPosition", false)))
                            }
                        }
                    }
                }
            }
        }
            }
        }
    }
}
