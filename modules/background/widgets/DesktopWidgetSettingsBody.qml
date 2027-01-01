pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import "root:modules/background/widgets/japaneseTypography/JapaneseTypographyPresets.js" as JapanesePresets

// Compact per-widget & surface inspector body embedded inside WidgetManagerPanel.
// Deduplicates Scale/Opacity/Dimming/Background/Blur/Border already shown above it.
Column {
    id: root

    required property string outputName
    required property string layoutKey
    required property string widgetKey
    required property bool isCustom
    required property var customManifest
    required property bool supportsAppearance
    required property bool defaultOn
    required property string configPrefix
    property bool subjectMaskPending: false
    property bool subjectMaskAvailable: true
    property real screenWidth: 0
    property real screenHeight: 0

    readonly property var _resolvedScreen: {
        const screens = Quickshell.screens;
        void screens.length;
        const target = String(root.outputName ?? "").trim();
        if (target.length > 0) {
            for (let i = 0; i < screens.length; ++i) {
                if (String(screens[i]?.name ?? "") === target)
                    return screens[i];
            }
        }
        return screens[0] ?? null;
    }
    readonly property int _effectiveScreenWidth: root.screenWidth > 0
        ? Math.round(root.screenWidth)
        : Math.max(480, Math.round(Number(root._resolvedScreen?.width ?? 1920)))
    readonly property int _effectiveScreenHeight: root.screenHeight > 0
        ? Math.round(root.screenHeight)
        : Math.max(360, Math.round(Number(root._resolvedScreen?.height ?? 1080)))
    readonly property int maxWidgetWidth: Math.max(480, Math.round(root._effectiveScreenWidth * 0.45))
    readonly property int maxWidgetHeight: Math.max(360, Math.round(root._effectiveScreenHeight * 0.45))
    readonly property int maxWidgetSquareSize: Math.max(360, Math.min(root.maxWidgetWidth, root.maxWidgetHeight))

    width: parent ? parent.width : 200
    spacing: 6

    readonly property var _cfgEntry: {
        void Config.revision;
        return Config.getNestedValue(root.configPrefix, ({})) ?? ({});
    }
    readonly property string _currentPlacement: {
        void Config.revision;
        return String(root._readLayoutCfg("placementStrategy",
            root._cfgEntry?.placementStrategy ?? "free"));
    }
    readonly property string _placementChipValue: {
        const s = root._currentPlacement;
        return [
            "topLeft", "topCenter", "topRight",
            "centerLeft", "center", "centerRight",
            "bottomLeft", "bottomCenter", "bottomRight"
        ].indexOf(s) >= 0 ? "zone" : s;
    }
    readonly property var _zoneOptions: [
        { zone: "topLeft", icon: "north_west" },
        { zone: "topCenter", icon: "north" },
        { zone: "topRight", icon: "north_east" },
        { zone: "centerLeft", icon: "west" },
        { zone: "center", icon: "filter_center_focus" },
        { zone: "centerRight", icon: "east" },
        { zone: "bottomLeft", icon: "south_west" },
        { zone: "bottomCenter", icon: "south" },
        { zone: "bottomRight", icon: "south_east" }
    ]
    readonly property var _paletteWidgets: [
        "clock", "weather", "mediaControls", "visualizer",
        "systemMonitor", "battery", "notes", "calendarUpcoming",
        "uptime", "worldClock", "userCard", "newsTicker", "github"
    ]
    readonly property bool _supportsPalette: root._paletteWidgets.indexOf(root.widgetKey) !== -1
    readonly property bool _supportsPlacement: !root.isCustom && [
        "clock", "weather", "customImage", "imageConverter", "mediaControls",
        "visualizer", "systemMonitor", "battery", "notes", "calendarUpcoming",
        "uptime", "worldClock", "userCard", "newsTicker", "japaneseTypography",
        "github"
    ].indexOf(root.widgetKey) !== -1

    function _cfg(key: string, defVal) {
        void Config.revision;
        const v = Config.getNestedValue(root.configPrefix + "." + key, undefined);
        return v !== undefined ? v : (root._cfgEntry?.[key] ?? defVal);
    }

    function _setCfg(key: string, val): void {
        Config.setNestedValue(root.configPrefix + "." + key, val);
    }

    function _readLayoutCfg(key: string, defVal) {
        const fb = root._cfg(key, defVal);
        if (root.outputName.length > 0 && root.layoutKey.length > 0)
            return DesktopWidgetLayout.value(root.outputName, root.layoutKey, key, fb);
        return fb;
    }

    function _writeLayoutCfg(key: string, val): void {
        if (root.outputName.length > 0 && root.layoutKey.length > 0) {
            DesktopWidgetLayout.setValue(root.outputName, root.layoutKey, key, val);
            if (key === "contentWidth" || key === "contentHeight" || key === "size" || key === "timeScale") {
                const out = root.outputName;
                const lKey = root.layoutKey;
                Qt.callLater(() => {
                    const liveWidget = GlobalStates.desktopWidgetEditors?.[out]?.windowContext?._loadedWidget?.(lKey);
                    if (liveWidget && typeof liveWidget.syncFreeLayoutAfterUserEdit === "function")
                        liveWidget.syncFreeLayoutAfterUserEdit();
                });
            }
        } else {
            root._setCfg(key, val);
        }
    }

    function _currentPalettePreset(): string {
        const p = String(root._cfg("palette.primary", "primary"));
        const s = String(root._cfg("palette.secondary", "secondary"));
        const t = String(root._cfg("palette.tertiary", "tertiary"));
        if (p === "primary" && s === "primary" && t === "primary") return "primary";
        if (p === "secondary" && s === "secondary" && t === "secondary") return "secondary";
        if (p === "tertiary" && s === "tertiary" && t === "tertiary") return "tertiary";
        if (p === "primary" && s === "secondary" && t === "tertiary") return "balanced";
        return "custom";
    }

    function _applyPalettePreset(preset: string): void {
        let role = "balanced";
        if (preset === "primary" || preset === "secondary" || preset === "tertiary")
            role = preset;
        const updates = {};
        updates[root.configPrefix + ".palette.primary"] = role === "balanced" ? "primary" : role;
        updates[root.configPrefix + ".palette.secondary"] = role === "balanced" ? "secondary" : role;
        updates[root.configPrefix + ".palette.tertiary"] = role === "balanced" ? "tertiary" : role;
        updates[root.configPrefix + ".palette.signal"] = "signal";
        updates[root.configPrefix + ".palette.surface"] = "surface";
        Config.setNestedValues(updates);
    }

    function _roleColor(role: string): color {
        if (role === "secondary") return Appearance.colors.colSecondary;
        if (role === "tertiary") return Appearance.colors.colTertiary;
        return Appearance.colors.colPrimary;
    }

    function _customConfigSpecs(): var {
        if (!root.isCustom) return [];
        const cfg = root.customManifest?.configKeys ?? root.customManifest?.config ?? null;
        if (!cfg || typeof cfg !== "object") return [];
        if (Array.isArray(cfg)) {
            if ((cfg?.length ?? 0) === 0) return [];
            const arrOut = [];
            for (let i = 0; i < (cfg?.length ?? 0); ++i) {
                const entry = cfg[i];
                if (entry && entry.key)
                    arrOut.push({ key: entry.key, spec: entry });
            }
            return arrOut;
        }
        const keys = Object.keys(cfg);
        if ((keys?.length ?? 0) === 0) return [];
        const out = [];
        for (const k of keys)
            out.push({ key: k, spec: cfg[k] ?? ({}) });
        return out;
    }

    function _manifestOptions(opts): var {
        if (!Array.isArray(opts)) return [];
        return opts.map(o => typeof o === "object"
            ? { label: String(o.label ?? o.name ?? o.value ?? ""), value: String(o.value ?? "") }
            : { label: String(o), value: String(o) });
    }

    // ── Compact Inline Controls ──────────────────────────────────────────
    component CompactSectionHeader: StyledText {
        width: parent ? parent.width : 180
        font.pixelSize: Appearance.font.pixelSize.smallest
        font.weight: Font.DemiBold
        color: Appearance.colors.colPrimary
        elide: Text.ElideRight
    }

    component CompactSwitchRow: RowLayout {
        id: swRow
        property string label: ""
        property string icon: ""
        property bool value: false
        signal toggledByUser(bool nextVal)

        width: parent ? parent.width : 180
        spacing: 6

        MaterialSymbol {
            visible: swRow.icon.length > 0
            text: swRow.icon
            iconSize: 15
            color: Appearance.colors.colSubtext
        }
        StyledText {
            Layout.fillWidth: true
            text: swRow.label
            color: Appearance.colors.colOnLayer1
            font.pixelSize: Appearance.font.pixelSize.smaller
            elide: Text.ElideRight
        }
        StyledSwitch {
            checked: swRow.value
            onClicked: {
                swRow.toggledByUser(!swRow.value);
                checked = Qt.binding(() => swRow.value);
            }
        }
    }

    component CompactSliderRow: Column {
        id: slRow
        property string label: ""
        property string icon: ""
        property real from: 0
        property real to: 100
        property real stepSize: 1
        property real value: 0
        property string suffix: ""
        signal edited(real nextValue)

        width: parent ? parent.width : 180
        spacing: 2

        RowLayout {
            width: parent.width
            spacing: 5
            MaterialSymbol {
                visible: slRow.icon.length > 0
                text: slRow.icon
                iconSize: 14
                color: Appearance.colors.colSubtext
            }
            StyledText {
                Layout.fillWidth: true
                text: slRow.label
                color: Appearance.colors.colOnLayer1
                font.pixelSize: Appearance.font.pixelSize.smaller
                elide: Text.ElideRight
            }
            StyledText {
                text: Math.round(slRow.value * 100) / 100 + slRow.suffix
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.family: Appearance.font.family.numbers
            }
        }
        StyledSlider {
            width: parent.width
            from: slRow.from
            to: slRow.to
            stepSize: slRow.stepSize
            configuration: StyledSlider.Configuration.XS
            stopIndicatorValues: []
            value: slRow.value
            tooltipContent: Math.round(value * 100) / 100 + slRow.suffix
            onMoved: slRow.edited(Math.round(value * 100) / 100)
        }
    }

    component CompactChipFlow: Column {
        id: chipFlow
        property string label: ""
        property var options: [] // [{ label, value, icon? }]
        property string currentValue: ""
        signal chosen(string value)

        width: parent ? parent.width : 180
        spacing: 4

        StyledText {
            visible: chipFlow.label.length > 0
            width: parent.width
            text: chipFlow.label
            color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.7)
            font.pixelSize: Appearance.font.pixelSize.smallest
            elide: Text.ElideRight
        }
        Flow {
            width: parent.width
            spacing: 4

            Repeater {
                model: chipFlow.options
                delegate: RippleButton {
                    id: optChip
                    required property var modelData
                    readonly property bool active: chipFlow.currentValue === String(modelData.value)
                    padding: 0
                    implicitHeight: 24
                    height: 24
                    width: optRow.implicitWidth + 14
                    buttonRadius: Appearance.rounding.full
                    toggled: active
                    colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
                    colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                    colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.25)
                    downAction: () => chipFlow.chosen(String(optChip.modelData.value))
                    contentItem: Item {
                        implicitWidth: optRow.implicitWidth
                        implicitHeight: optRow.implicitHeight
                        Row {
                            id: optRow
                            anchors.centerIn: parent
                            spacing: 4
                            MaterialSymbol {
                                visible: Boolean(optChip.modelData.icon)
                                anchors.verticalCenter: parent.verticalCenter
                                text: String(optChip.modelData.icon ?? "")
                                iconSize: 13
                                color: optChip.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: String(optChip.modelData.label ?? optChip.modelData.displayName ?? "")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: optChip.active ? Font.DemiBold : Font.Normal
                                color: optChip.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                            }
                        }
                    }
                }
            }
        }
    }

    component CompactTextRow: Column {
        id: txtRow
        property string label: ""
        property string value: ""
        property string placeholder: ""
        signal committed(string nextValue)

        width: parent ? parent.width : 180
        spacing: 3

        StyledText {
            visible: txtRow.label.length > 0
            width: parent.width
            text: txtRow.label
            color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.7)
            font.pixelSize: Appearance.font.pixelSize.smallest
            elide: Text.ElideRight
        }
        MaterialTextField {
            width: parent.width
            enableSettingsSearch: false
            placeholderText: txtRow.placeholder
            text: txtRow.value
            font.pixelSize: Appearance.font.pixelSize.smaller
            onAccepted: txtRow.committed(text)
            onEditingFinished: if (text !== txtRow.value) txtRow.committed(text)
        }
    }

    // ── Divider ──────────────────────────────────────────────────────────
    Rectangle {
        width: parent.width
        height: 1
        color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.06)
    }

    // ── Surface Extras (Border Width/Opacity, Corner Radius, Depth, Palette) ──
    readonly property bool _borderVisible: root.supportsAppearance && Boolean(root._cfg("showBorder", true))
    readonly property bool _behindSubject: Boolean(DesktopWidgetLayout.value(
        root.outputName, root.layoutKey, "behindSubject", root._cfg("behindSubject", false)))
    readonly property bool _wallpaperIsAnimated: {
        let wp = String(Config.options?.background?.wallpaperPath ?? "");
        if (root.outputName.length > 0 && typeof WallpaperListener !== "undefined" && WallpaperListener.multiMonitorEnabled) {
            const perMon = WallpaperListener.effectivePerMonitor?.[root.outputName];
            if (perMon && perMon.path)
                wp = String(perMon.path);
        }
        const p = wp.toLowerCase();
        return p.endsWith(".gif") || p.endsWith(".mp4") || p.endsWith(".webm")
            || p.endsWith(".mkv") || p.endsWith(".avi") || p.endsWith(".mov");
    }

    CompactSliderRow {
        visible: root._borderVisible
        label: Translation.tr("Border width")
        icon: "line_weight"
        from: 1; to: 4; stepSize: 1
        suffix: "px"
        value: Number(root._cfg("borderWidth", 1))
        onEdited: v => root._setCfg("borderWidth", Math.round(v))
    }

    CompactSliderRow {
        visible: root._borderVisible
        label: Translation.tr("Border opacity")
        icon: "border_style"
        from: 0; to: 100; stepSize: 1
        suffix: "%"
        value: {
            const raw = Number(root._cfg("borderOpacity", 0.18));
            if (!Number.isFinite(raw)) return 18;
            return Math.max(0, Math.min(100, Math.round(raw <= 1 ? raw * 100 : raw)));
        }
        onEdited: v => root._setCfg("borderOpacity", Math.round(v) / 100)
    }

    CompactSliderRow {
        visible: root.supportsAppearance
        label: Translation.tr("Corner radius (-1 auto)")
        icon: "rounded_corner"
        from: -1; to: 32; stepSize: 1
        value: Number(root._cfg("cornerRadius", -1))
        onEdited: v => root._setCfg("cornerRadius", Math.round(v))
    }

    CompactSwitchRow {
        label: Translation.tr("Behind wallpaper subject")
        icon: "flip_to_back"
        value: root._behindSubject
        onToggledByUser: nextVal => {
            if (root.outputName.length > 0)
                DesktopWidgetLayout.setValue(root.outputName, root.layoutKey, "behindSubject", nextVal);
            else
                root._setCfg("behindSubject", nextVal);
        }
    }

    StyledText {
        visible: root._behindSubject && (root._wallpaperIsAnimated || root.subjectMaskPending || !root.subjectMaskAvailable)
        width: parent.width
        text: root._wallpaperIsAnimated
            ? Translation.tr("Depth cutout requires a static image wallpaper.")
            : (root.subjectMaskPending
                ? Translation.tr("Detecting wallpaper subject cutout...")
                : Translation.tr("No subject cutout detected for this wallpaper."))
        color: Appearance.colors.colSubtext
        font.pixelSize: Appearance.font.pixelSize.smallest
        wrapMode: Text.WordWrap
    }

    Column {
        visible: root._supportsPalette
        width: parent.width
        spacing: 4

        StyledText {
            text: Translation.tr("Palette")
            color: Appearance.colors.colSubtext
            font.pixelSize: Appearance.font.pixelSize.smallest
        }
        RowLayout {
            id: palettePresetRowHost
            objectName: "widgetPalettePresetRow"
            width: parent.width
            spacing: palettePresetRowHost.width < 214 ? 2 : 3
            Repeater {
                model: [
                    { value: "balanced", label: Translation.tr("Default"), roles: ["primary", "secondary", "tertiary"] },
                    { value: "primary", label: Translation.tr("Primary"), roles: ["primary"] },
                    { value: "secondary", label: Translation.tr("Secondary"), roles: ["secondary"] },
                    { value: "tertiary", label: Translation.tr("Tertiary"), roles: ["tertiary"] }
                ]
                delegate: RippleButton {
                    id: palBtn
                    objectName: "widgetPalettePreset_" + modelData.value
                    required property var modelData
                    readonly property bool active: root._currentPalettePreset() === modelData.value
                    readonly property bool _showDots: palettePresetRowHost.width >= 208
                    readonly property bool _compact: palettePresetRowHost.width < 242
                    readonly property real _dotSize: _compact
                        ? (modelData.roles.length > 1 ? 4.5 : 5.5)
                        : (modelData.roles.length > 1 ? 5.5 : 6.5)
                    readonly property real _dotOverlap: _compact ? -1.5 : -2
                    readonly property real _dotsWidth: _showDots
                        ? (modelData.roles.length > 1
                            ? (modelData.roles.length * _dotSize + (modelData.roles.length - 1) * _dotOverlap)
                            : _dotSize)
                        : 0
                    readonly property real _gap: _showDots ? (_compact ? 2 : 3) : 0
                    readonly property real _naturalContentW: _dotsWidth + _gap + palLabel.implicitWidth
                    padding: 0
                    leftPadding: 0
                    rightPadding: 0
                    topPadding: 0
                    bottomPadding: 0
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: Math.max(32, Math.ceil(_naturalContentW + (_showDots ? (_compact ? 6 : 8) : 8)))
                    Layout.preferredHeight: 24
                    implicitHeight: 24
                    buttonRadius: Appearance.rounding.full
                    toggled: active
                    colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
                    colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                    colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.25)
                    downAction: () => root._applyPalettePreset(palBtn.modelData.value)
                    contentItem: Item {
                        implicitWidth: palBtn._naturalContentW
                        implicitHeight: 16
                        Row {
                            id: palRow
                            anchors.centerIn: parent
                            spacing: palBtn._gap
                            Row {
                                id: palDots
                                visible: palBtn._showDots
                                anchors.verticalCenter: parent.verticalCenter
                                spacing: palBtn._dotOverlap
                                Repeater {
                                    model: palBtn.modelData.roles
                                    Rectangle {
                                        required property string modelData
                                        width: palBtn._dotSize
                                        height: width
                                        radius: width / 2
                                        color: root._roleColor(modelData)
                                        border.width: 0.5
                                        border.color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.22)
                                    }
                                }
                            }
                            StyledText {
                                id: palLabel
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, Math.max(0, palBtn.width - palBtn._dotsWidth - palBtn._gap - 4))
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: palBtn.modelData.label
                                font.pixelSize: palBtn._compact ? 9 : Math.max(10, Appearance.font.pixelSize.smallest - 1)
                                font.weight: palBtn.active ? Font.DemiBold : Font.Normal
                                color: palBtn.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                            }
                        }
                        Row {
                            visible: !palBtn._showDots
                            anchors.horizontalCenter: parent.horizontalCenter
                            anchors.bottom: parent.bottom
                            anchors.bottomMargin: -2
                            spacing: 2
                            Repeater {
                                model: palBtn.modelData.roles
                                Rectangle {
                                    required property string modelData
                                    width: palBtn.modelData.roles.length > 1 ? 4 : 10
                                    height: 2
                                    radius: 1
                                    color: root._roleColor(modelData)
                                }
                            }
                        }
                    }
                    StyledToolTip { text: palBtn.modelData.label }
                }
            }
        }
    }

    // ── Per-Monitor Display & Placement Strategy ─────────────────────────
    CompactSwitchRow {
        visible: root.outputName.length > 0
        label: Translation.tr("Show on %1").arg(root.outputName)
        icon: "monitor"
        value: DesktopWidgetLayout.enabled(root.outputName, root.layoutKey, root.defaultOn)
        onToggledByUser: nextVal => DesktopWidgetLayout.setEnabled(root.outputName, root.layoutKey, nextVal)
    }

    Column {
        visible: root._supportsPlacement
        width: parent.width
        spacing: 4

        StyledText {
            text: Translation.tr("Placement")
            color: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.7)
            font.pixelSize: Appearance.font.pixelSize.smallest
            elide: Text.ElideRight
        }
        RowLayout {
            id: placementPresetRowHost
            objectName: "widgetPlacementPresetRow"
            width: parent.width
            spacing: 3
            Repeater {
                model: [
                    { label: Translation.tr("Free"), icon: "drag_pan", value: "free" },
                    { label: Translation.tr("Least"), icon: "category", value: "leastBusy" },
                    { label: Translation.tr("Most"), icon: "shapes", value: "mostBusy" },
                    { label: Translation.tr("Zone"), icon: "grid_view", value: "zone" }
                ]
                delegate: RippleButton {
                    id: placeBtn
                    objectName: "widgetPlacementPreset_" + modelData.value
                    required property var modelData
                    readonly property bool active: root._placementChipValue === modelData.value
                    readonly property bool _showIcon: placementPresetRowHost.width >= 214
                    readonly property real _naturalContentW: (_showIcon ? 15 : 0) + placeLabel.implicitWidth
                    padding: 0
                    leftPadding: 0
                    rightPadding: 0
                    topPadding: 0
                    bottomPadding: 0
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: Math.max(36, Math.ceil(_naturalContentW + 10))
                    Layout.preferredHeight: 24
                    implicitHeight: 24
                    buttonRadius: Appearance.rounding.full
                    toggled: active
                    colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
                    colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.18)
                    colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.25)
                    downAction: () => {
                        const v = placeBtn.modelData.value;
                        if (v === "zone") {
                            const cur = root._currentPlacement;
                            const isZone = root._zoneOptions.some(opt => opt.zone === cur);
                            root._writeLayoutCfg("placementStrategy", isZone ? cur : "center");
                        } else if (v === "free") {
                            const liveWidget = root.outputName.length > 0 && root.layoutKey.length > 0
                                ? GlobalStates.desktopWidgetEditors?.[root.outputName]?.windowContext?._loadedWidget?.(root.layoutKey)
                                : null;
                            if (liveWidget && typeof liveWidget.syncFreeLayoutAfterUserEdit === "function")
                                liveWidget.syncFreeLayoutAfterUserEdit({ placementStrategy: "free" });
                            else
                                root._writeLayoutCfg("placementStrategy", "free");
                        } else {
                            root._writeLayoutCfg("placementStrategy", v);
                        }
                    }
                    contentItem: Item {
                        implicitWidth: placeBtn._naturalContentW
                        implicitHeight: 16
                        Row {
                            anchors.centerIn: parent
                            spacing: 3
                            MaterialSymbol {
                                visible: placeBtn._showIcon
                                anchors.verticalCenter: parent.verticalCenter
                                text: placeBtn.modelData.icon
                                iconSize: 12
                                color: placeBtn.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                            }
                            StyledText {
                                id: placeLabel
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, Math.max(0, placeBtn.width - (placeBtn._showIcon ? 19 : 6)))
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: placeBtn.modelData.label
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: placeBtn.active ? Font.DemiBold : Font.Normal
                                color: placeBtn.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                            }
                        }
                    }
                    StyledToolTip { text: placeBtn.modelData.label }
                }
            }
        }
    }

    Flow {
        visible: root._supportsPlacement && root._placementChipValue === "zone"
        width: parent.width
        spacing: 4

        Grid {
            columns: 3
            spacing: 3
            Repeater {
                model: root._zoneOptions
                delegate: RippleButton {
                    id: zoneBtn
                    required property var modelData
                    readonly property bool active: root._currentPlacement === modelData.zone
                    width: 28; height: 28
                    buttonRadius: Appearance.rounding.small
                    toggled: active
                    colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
                    colBackgroundToggled: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.20)
                    colBackgroundToggledHover: ColorUtils.applyAlpha(Appearance.colors.colPrimary, 0.28)
                    downAction: () => root._writeLayoutCfg("placementStrategy", zoneBtn.modelData.zone)
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: zoneBtn.modelData.icon
                        iconSize: 15
                        color: zoneBtn.active ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                    }
                }
            }
        }
    }

    // ── Reset Position Action ────────────────────────────────────────────
    RippleButton {
        visible: root.outputName.length > 0 && DesktopWidgetLayout.widgetOverride(root.outputName, root.layoutKey) !== null
        width: parent.width
        height: 26
        buttonRadius: Appearance.rounding.small
        colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
        downAction: () => DesktopWidgetLayout.clearWidget(root.outputName, root.layoutKey)
        contentItem: Item {
            implicitWidth: resetRow.implicitWidth
            implicitHeight: resetRow.implicitHeight
            Row {
                id: resetRow
                anchors.centerIn: parent
                spacing: 4
                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "restart_alt"
                    iconSize: 14
                    color: Appearance.colors.colPrimary
                }
                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Translation.tr("Reset display overrides")
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Medium
                    color: Appearance.colors.colPrimary
                }
            }
        }
    }

    // ── CLOCK SETTINGS ───────────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "clock"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Clock") }
            CompactChipFlow {
                label: Translation.tr("Style")
                currentValue: String(root._cfg("style", "digital")) === "androidStacked" ? "androidStacked" : "digital"
                options: [
                    { label: Translation.tr("Digital"), icon: "timer", value: "digital" },
                    { label: Translation.tr("Android"), icon: "android", value: "androidStacked" }
                ]
                onChosen: v => root._setCfg("style", v)
            }
            CompactChipFlow {
                label: Translation.tr("Time format")
                currentValue: String(root._cfg("timeFormat", "system"))
                options: [
                    { label: Translation.tr("System"), value: "system" },
                    { label: Translation.tr("24h"), value: "24h" },
                    { label: Translation.tr("12h"), value: "12h" }
                ]
                onChosen: v => root._setCfg("timeFormat", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show seconds")
                icon: "timer"
                value: Boolean(root._cfg("showSeconds", false))
                onToggledByUser: v => root._setCfg("showSeconds", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show date")
                icon: "calendar_today"
                value: Boolean(root._cfg("showDate", true))
                onToggledByUser: v => root._setCfg("showDate", v)
            }
            CompactChipFlow {
                visible: Boolean(root._cfg("showDate", true))
                label: Translation.tr("Date style")
                currentValue: String(root._cfg("dateStyle", "long"))
                options: [
                    { label: Translation.tr("Long"), value: "long" },
                    { label: Translation.tr("Minimal"), value: "minimal" },
                    { label: Translation.tr("Weekday"), value: "weekday" },
                    { label: Translation.tr("Numeric"), value: "numeric" }
                ]
                onChosen: v => root._setCfg("dateStyle", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Text shadow")
                icon: "shadow"
                value: Boolean(root._cfg("showShadow", true))
                onToggledByUser: v => root._setCfg("showShadow", v)
            }
            CompactSliderRow {
                label: Translation.tr("Time scale")
                from: 50; to: 200; stepSize: 5; suffix: "%"
                value: {
                    const raw = Number(root._readLayoutCfg("timeScale", 100));
                    if (!Number.isFinite(raw)) return 100;
                    return raw <= 3.0 ? Math.round(raw * 100) : Math.round(raw);
                }
                onEdited: v => root._writeLayoutCfg("timeScale", Math.round(v))
            }
            CompactSwitchRow {
                label: Translation.tr("Show quote")
                icon: "format_quote"
                value: Boolean(root._cfg("quote.enable", false))
                onToggledByUser: v => root._setCfg("quote.enable", v)
            }
            CompactTextRow {
                visible: Boolean(root._cfg("quote.enable", false))
                label: Translation.tr("Quote text")
                value: String(root._cfg("quote.text", ""))
                placeholder: Translation.tr("Custom quote...")
                onCommitted: v => root._setCfg("quote.text", v)
            }
        }
    }

    // ── WEATHER SETTINGS ─────────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "weather"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Weather") }
            CompactChipFlow {
                label: Translation.tr("Style")
                currentValue: String(root._cfg("style", "pill"))
                options: [
                    { label: Translation.tr("Shape"), value: "pill" },
                    { label: Translation.tr("Card"), value: "card" },
                    { label: Translation.tr("Detail"), value: "detail" }
                ]
                onChosen: v => root._setCfg("style", v)
            }
            CompactChipFlow {
                visible: String(root._cfg("style", "pill")) === "pill"
                label: Translation.tr("Shape")
                currentValue: String(root._cfg("shape", "pill"))
                options: [
                    { label: Translation.tr("Pill"), value: "pill" },
                    { label: Translation.tr("Circle"), value: "circle" },
                    { label: Translation.tr("Square"), value: "square" },
                    { label: Translation.tr("Oval"), value: "oval" },
                    { label: Translation.tr("Diamond"), value: "diamond" },
                    { label: Translation.tr("Heart"), value: "heart" }
                ]
                onChosen: v => root._setCfg("shape", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show temperature")
                icon: "thermostat"
                value: Boolean(root._cfg("showTemp", true))
                onToggledByUser: v => root._setCfg("showTemp", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show icon")
                icon: "partly_cloudy_day"
                value: Boolean(root._cfg("showIcon", true))
                onToggledByUser: v => root._setCfg("showIcon", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show condition")
                icon: "short_text"
                value: Boolean(root._cfg("showCondition", false))
                onToggledByUser: v => root._setCfg("showCondition", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show metrics")
                icon: "water_drop"
                value: Boolean(root._cfg("showMetrics", false))
                onToggledByUser: v => root._setCfg("showMetrics", v)
            }
            CompactSliderRow {
                label: Translation.tr("Size")
                from: 100; to: root.maxWidgetSquareSize; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("size", 200))
                onEdited: v => root._writeLayoutCfg("size", Math.round(v))
            }
        }
    }

    // ── MEDIA CONTROLS SETTINGS ──────────────────────────────────────────
    Loader {
        active: root.widgetKey === "mediaControls"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Media Player") }
            CompactChipFlow {
                label: Translation.tr("Layout")
                currentValue: String(root._cfg("playerPreset", "full"))
                options: [
                    { label: Translation.tr("Full"), value: "full" },
                    { label: Translation.tr("Compact"), value: "compact" },
                    { label: Translation.tr("Minimal"), value: "minimal" },
                    { label: Translation.tr("Art"), value: "albumart" },
                    { label: Translation.tr("Classic"), value: "classic" },
                    { label: Translation.tr("Lyrics"), value: "lyrics" }
                ]
                onChosen: v => root._setCfg("playerPreset", v)
            }
            CompactChipFlow {
                label: Translation.tr("Visualizer")
                currentValue: String(root._cfg("visualizerType", "bars"))
                options: [
                    { label: Translation.tr("Bars"), value: "bars" },
                    { label: Translation.tr("Wave"), value: "wave" },
                    { label: Translation.tr("Circle"), value: "radial" },
                    { label: Translation.tr("None"), value: "none" }
                ]
                onChosen: v => root._setCfg("visualizerType", v)
            }
            CompactChipFlow {
                visible: String(root._cfg("visualizerType", "bars")) !== "none"
                label: Translation.tr("Visualizer position")
                currentValue: String(root._cfg("visualizerPosition", "bottom"))
                options: [
                    { label: Translation.tr("Bottom"), value: "bottom" },
                    { label: Translation.tr("Top"), value: "top" },
                    { label: Translation.tr("Fill"), value: "fill" },
                    { label: Translation.tr("Off"), value: "none" }
                ]
                onChosen: v => root._setCfg("visualizerPosition", v)
            }
        }
    }

    // ── VISUALIZER SETTINGS ──────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "visualizer"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Visualizer") }
            CompactChipFlow {
                label: Translation.tr("Mode")
                currentValue: String(root._cfg("vizType", "bars"))
                options: [
                    { label: Translation.tr("Bars"), icon: "equalizer", value: "bars" },
                    { label: Translation.tr("Wave"), icon: "waves", value: "wave" }
                ]
                onChosen: v => root._setCfg("vizType", v)
            }
            CompactChipFlow {
                label: Translation.tr("Colors")
                currentValue: String(root._cfg("paletteMode", "cava"))
                options: [
                    { label: Translation.tr("Cava"), value: "cava" },
                    { label: Translation.tr("Accent"), value: "accent" },
                    { label: Translation.tr("Primary"), value: "primary" }
                ]
                onChosen: v => root._setCfg("paletteMode", v)
            }
            CompactChipFlow {
                visible: String(root._cfg("vizType", "bars")) === "bars"
                label: Translation.tr("Origin")
                currentValue: String(root._cfg("barsOrigin", "bottom"))
                options: [
                    { label: Translation.tr("Bottom"), value: "bottom" },
                    { label: Translation.tr("Top"), value: "top" },
                    { label: Translation.tr("Center"), value: "center" },
                    { label: Translation.tr("Mirror"), value: "mirror" }
                ]
                onChosen: v => root._setCfg("barsOrigin", v)
            }
            CompactChipFlow {
                visible: String(root._cfg("vizType", "bars")) === "wave"
                label: Translation.tr("Wave style")
                currentValue: String(root._cfg("waveMode", "fill"))
                options: [
                    { label: Translation.tr("Fill"), value: "fill" },
                    { label: Translation.tr("Line"), value: "line" },
                    { label: Translation.tr("Ribbon"), value: "ribbon" }
                ]
                onChosen: v => root._setCfg("waveMode", v)
            }
            CompactSliderRow {
                visible: String(root._cfg("vizType", "bars")) === "wave"
                label: Translation.tr("Wave opacity")
                from: 5; to: 100; stepSize: 5; suffix: "%"
                value: {
                    const v = Number(root._cfg("waveOpacity", -1));
                    return v >= 0 ? v : (Config.options?.appearance?.cava?.waveOpacity ?? 30);
                }
                onEdited: v => root._setCfg("waveOpacity", Math.round(v))
            }
            CompactChipFlow {
                label: Translation.tr("Frequency")
                currentValue: String(root._cfg("frequencyProfile", "flat"))
                options: [
                    { label: Translation.tr("Flat"), value: "flat" },
                    { label: Translation.tr("Bass"), value: "bass" },
                    { label: Translation.tr("Warm"), value: "warm" },
                    { label: Translation.tr("Vocal"), value: "vocal" },
                    { label: Translation.tr("Treble"), value: "treble" }
                ]
                onChosen: v => root._setCfg("frequencyProfile", v)
            }
            CompactSliderRow {
                label: Translation.tr("Bars")
                from: 8; to: 128; stepSize: 4
                value: Number(root._cfg("barCount", 48))
                onEdited: v => root._setCfg("barCount", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Smoothing")
                from: 10; to: 100; stepSize: 5; suffix: "%"
                value: Number(root._cfg("smoothing", 60))
                onEdited: v => root._setCfg("smoothing", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Width")
                from: 100; to: root.maxWidgetWidth; stepSize: 20; suffix: "px"
                value: Number(root._readLayoutCfg("contentWidth", 360))
                onEdited: v => root._writeLayoutCfg("contentWidth", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Height")
                from: 40; to: root.maxWidgetHeight; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentHeight", 100))
                onEdited: v => root._writeLayoutCfg("contentHeight", Math.round(v))
            }
        }
    }

    // ── SYSTEM MONITOR SETTINGS ──────────────────────────────────────────
    Loader {
        active: root.widgetKey === "systemMonitor"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("System Monitor") }
            CompactChipFlow {
                label: Translation.tr("Display mode")
                currentValue: {
                    const raw = String(root._cfg("displayMode", "bars"))
                    return raw === "ring" ? "rings" : raw
                }
                options: [
                    { label: Translation.tr("Bars"), value: "bars" },
                    { label: Translation.tr("Graph"), value: "graph" },
                    { label: Translation.tr("Rings"), value: "rings" },
                    { label: Translation.tr("Text"), value: "text" },
                    { label: Translation.tr("Tiles"), value: "tiles" }
                ]
                onChosen: v => root._setCfg("displayMode", v)
            }
            CompactSwitchRow {
                label: Translation.tr("CPU")
                icon: "memory"
                value: Boolean(root._cfg("showCpu", true))
                onToggledByUser: v => root._setCfg("showCpu", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Memory")
                icon: "storage"
                value: Boolean(root._cfg("showMemory", true))
                onToggledByUser: v => root._setCfg("showMemory", v)
            }
            CompactSwitchRow {
                label: Translation.tr("GPU")
                icon: "developer_board"
                value: Boolean(root._cfg("showGpu", false))
                onToggledByUser: v => root._setCfg("showGpu", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Temp")
                icon: "thermostat"
                value: Boolean(root._cfg("showTemp", false))
                onToggledByUser: v => root._setCfg("showTemp", v)
            }
            CompactSwitchRow {
                label: Translation.tr("GPU temp")
                icon: "device_thermostat"
                value: Boolean(root._cfg("showGpuTemp", false))
                onToggledByUser: v => root._setCfg("showGpuTemp", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Disk")
                icon: "hard_drive"
                value: Boolean(root._cfg("showDisk", false))
                onToggledByUser: v => root._setCfg("showDisk", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Labels")
                icon: "label"
                value: Boolean(root._cfg("showLabels", true))
                onToggledByUser: v => root._setCfg("showLabels", v)
            }
            CompactSliderRow {
                label: Translation.tr("Width")
                from: 160; to: root.maxWidgetWidth; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentWidth", 320))
                onEdited: v => root._writeLayoutCfg("contentWidth", Math.round(v))
            }
        }
    }

    // ── BATTERY SETTINGS ─────────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "battery"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Battery") }
            CompactChipFlow {
                label: Translation.tr("Display")
                currentValue: String(root._cfg("displayMode", "ring"))
                options: [
                    { label: Translation.tr("Ring"), icon: "radio_button_checked", value: "ring" },
                    { label: Translation.tr("Bars"), icon: "bar_chart", value: "bars" },
                    { label: Translation.tr("Pill"), icon: "horizontal_rule", value: "pill" }
                ]
                onChosen: v => root._setCfg("displayMode", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show time remaining")
                icon: "schedule"
                value: Boolean(root._cfg("showTime", true))
                onToggledByUser: v => root._setCfg("showTime", v)
            }
            CompactSliderRow {
                visible: String(root._cfg("displayMode", "ring")) === "ring"
                label: Translation.tr("Ring size")
                from: 40; to: 120; stepSize: 4; suffix: "px"
                value: Number(root._cfg("ringSize", 68))
                onEdited: v => root._setCfg("ringSize", Math.round(v))
            }
            CompactSliderRow {
                visible: String(root._cfg("displayMode", "ring")) === "bars"
                label: Translation.tr("Bar count")
                from: 4; to: 48; stepSize: 2
                value: Number(root._cfg("barCount", 20))
                onEdited: v => root._setCfg("barCount", Math.round(v))
            }
        }
    }

    // ── NOTES SETTINGS ───────────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "notes"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Notes") }
            CompactSliderRow {
                label: Translation.tr("Font size")
                from: 10; to: 48; stepSize: 1; suffix: "px"
                value: Number(root._cfg("fontSize", 14))
                onEdited: v => root._setCfg("fontSize", Math.round(v))
            }
            CompactChipFlow {
                label: Translation.tr("Font")
                currentValue: String(root._cfg("fontFamily", "sans"))
                options: [
                    { label: Translation.tr("Sans"), value: "sans" },
                    { label: Translation.tr("Mono"), value: "mono" }
                ]
                onChosen: v => root._setCfg("fontFamily", v)
            }
            CompactChipFlow {
                label: Translation.tr("Align")
                currentValue: String(root._cfg("textAlign", "left"))
                options: [
                    { label: Translation.tr("Left"), icon: "format_align_left", value: "left" },
                    { label: Translation.tr("Center"), icon: "format_align_center", value: "center" },
                    { label: Translation.tr("Right"), icon: "format_align_right", value: "right" }
                ]
                onChosen: v => root._setCfg("textAlign", v)
            }
            CompactSliderRow {
                label: Translation.tr("Width")
                from: 160; to: root.maxWidgetWidth; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentWidth", 280))
                onEdited: v => root._writeLayoutCfg("contentWidth", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Height")
                from: 100; to: root.maxWidgetHeight; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentHeight", 200))
                onEdited: v => root._writeLayoutCfg("contentHeight", Math.round(v))
            }
        }
    }

    // ── UPCOMING EVENTS SETTINGS ─────────────────────────────────────────
    Loader {
        active: root.widgetKey === "calendarUpcoming"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Upcoming Events") }
            CompactSliderRow {
                label: Translation.tr("Max events")
                from: 1; to: 12; stepSize: 1
                value: Number(root._cfg("maxEvents", 5))
                onEdited: v => root._setCfg("maxEvents", Math.round(v))
            }
            CompactSwitchRow {
                label: Translation.tr("Show date")
                icon: "calendar_today"
                value: Boolean(root._cfg("showDate", true))
                onToggledByUser: v => root._setCfg("showDate", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show time")
                icon: "schedule"
                value: Boolean(root._cfg("showTime", true))
                onToggledByUser: v => root._setCfg("showTime", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show location")
                icon: "location_on"
                value: Boolean(root._cfg("showLocation", true))
                onToggledByUser: v => root._setCfg("showLocation", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Group by day")
                icon: "view_agenda"
                value: Boolean(root._cfg("groupByDay", false))
                onToggledByUser: v => root._setCfg("groupByDay", v)
            }
        }
    }

    // ── WORLD CLOCK SETTINGS ─────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "worldClock"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("World Clock") }
            Repeater {
                model: WorldClock.timezones ? WorldClock.timezones.length : 0
                delegate: RowLayout {
                    id: tzRow
                    required property int index
                    width: parent.width
                    spacing: 4
                    StyledText {
                        text: "#" + (tzRow.index + 1)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: Appearance.colors.colSubtext
                    }
                    StyledComboBox {
                        Layout.fillWidth: true
                        model: WorldClock.comboModel
                        textRole: "label"
                        currentIndex: Math.max(0, WorldClock.comboModel.findIndex(o => o.tz === WorldClock.timezones[tzRow.index]))
                        onActivated: idx => WorldClock.setTimezone(tzRow.index, WorldClock.comboModel[idx].tz)
                    }
                }
            }
            CompactSliderRow {
                label: Translation.tr("Width")
                from: 240; to: root.maxWidgetWidth; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentWidth", 340))
                onEdited: v => root._writeLayoutCfg("contentWidth", Math.round(v))
            }
        }
    }

    // ── UPTIME / USER CARD / NEWS TICKER SIZE CONTROLS ───────────────────
    Loader {
        active: root.widgetKey === "uptime" || root.widgetKey === "userCard" || root.widgetKey === "newsTicker"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader {
                text: root.widgetKey === "uptime" ? Translation.tr("System Uptime")
                    : (root.widgetKey === "userCard" ? Translation.tr("User Card") : Translation.tr("News Ticker"))
            }
            CompactSliderRow {
                label: Translation.tr("Width")
                from: 180; to: root.maxWidgetWidth; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentWidth", 320))
                onEdited: v => root._writeLayoutCfg("contentWidth", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Height")
                from: 60; to: root.maxWidgetHeight; stepSize: 4; suffix: "px"
                value: Number(root._readLayoutCfg("contentHeight", 160))
                onEdited: v => root._writeLayoutCfg("contentHeight", Math.round(v))
            }
        }
    }

    // ── CUSTOM IMAGE SETTINGS ────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "customImage"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Custom Image") }
            CompactChipFlow {
                label: Translation.tr("Source")
                currentValue: String(root._cfg("sourceMode", "file"))
                options: [
                    { label: Translation.tr("File"), icon: "draft", value: "file" },
                    { label: Translation.tr("Folder"), icon: "folder_open", value: "folder" }
                ]
                onChosen: v => root._setCfg("sourceMode", v)
            }
            CompactTextRow {
                visible: String(root._cfg("sourceMode", "file")) === "file"
                label: Translation.tr("File path")
                value: String(root._cfg("path", ""))
                placeholder: "/path/to/image.png"
                onCommitted: v => root._setCfg("path", v.trim())
            }
            CompactTextRow {
                visible: String(root._cfg("sourceMode", "file")) === "folder"
                label: Translation.tr("Folder path")
                value: String(root._cfg("folder", ""))
                placeholder: "~/Pictures"
                onCommitted: v => root._setCfg("folder", v.trim())
            }
            CompactChipFlow {
                label: Translation.tr("Shape")
                currentValue: {
                    const s = String(root._cfg("shape", "Square"));
                    return ["RoundedCard", "Circle", "Square", "Heart"].indexOf(s) >= 0 ? s : "Square";
                }
                options: [
                    { label: Translation.tr("Card"), value: "RoundedCard" },
                    { label: Translation.tr("Circle"), value: "Circle" },
                    { label: Translation.tr("Square"), value: "Square" },
                    { label: Translation.tr("Heart"), value: "Heart" }
                ]
                onChosen: v => root._setCfg("shape", v)
            }
            CompactChipFlow {
                label: Translation.tr("Fit")
                currentValue: String(root._cfg("fitMode", "cover"))
                options: [
                    { label: Translation.tr("Crop"), value: "cover" },
                    { label: Translation.tr("Contain"), value: "contain" }
                ]
                onChosen: v => root._setCfg("fitMode", v)
            }
            CompactChipFlow {
                visible: String(root._cfg("sourceMode", "file")) === "folder"
                label: Translation.tr("Media filter")
                currentValue: String(root._cfg("mediaFilter", "all"))
                options: [
                    { label: Translation.tr("All"), value: "all" },
                    { label: Translation.tr("Images"), value: "images" },
                    { label: "GIF", value: "gifs" },
                    { label: Translation.tr("Videos"), value: "videos" }
                ]
                onChosen: v => root._setCfg("mediaFilter", v)
            }
            CompactChipFlow {
                visible: String(root._cfg("sourceMode", "file")) === "folder"
                label: Translation.tr("Order")
                currentValue: String(root._cfg("order", "sequential"))
                options: [
                    { label: Translation.tr("Order"), value: "sequential" },
                    { label: Translation.tr("Random"), value: "random" }
                ]
                onChosen: v => root._setCfg("order", v)
            }
            CompactSliderRow {
                visible: String(root._cfg("sourceMode", "file")) === "folder"
                label: Translation.tr("Interval")
                from: 5; to: 300; stepSize: 5; suffix: "s"
                value: Number(root._cfg("intervalSeconds", 30))
                onEdited: v => root._setCfg("intervalSeconds", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Size")
                from: 80; to: root.maxWidgetSquareSize; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("size", 240))
                onEdited: v => root._writeLayoutCfg("size", Math.round(v))
            }
        }
    }

    // ── IMAGE CONVERTER SETTINGS ─────────────────────────────────────────
    Loader {
        active: root.widgetKey === "imageConverter"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Image Converter") }
            CompactChipFlow {
                label: Translation.tr("Default format")
                currentValue: String(root._cfg("selectedFormat", "png"))
                options: [
                    { label: "PNG", value: "png" },
                    { label: "JPG", value: "jpg" },
                    { label: "WEBP", value: "webp" },
                    { label: "AVIF", value: "avif" },
                    { label: "BMP", value: "bmp" },
                    { label: "TIFF", value: "tiff" },
                    { label: "PDF", value: "pdf" }
                ]
                onChosen: v => root._setCfg("selectedFormat", v)
            }
        }
    }

    // ── JAPANESE TYPOGRAPHY SETTINGS ─────────────────────────────────────
    Loader {
        active: root.widgetKey === "japaneseTypography"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Japanese Typography") }
            CompactChipFlow {
                label: Translation.tr("Composition")
                currentValue: String(root._cfg("composition", "exhibition"))
                options: [
                    { label: Translation.tr("Exhibition"), value: "exhibition" },
                    { label: Translation.tr("Magazine"), value: "magazine" },
                    { label: Translation.tr("Minimal"), value: "minimal" },
                    { label: Translation.tr("Traditional"), value: "traditional" }
                ]
                onChosen: v => Config.setNestedValues(JapanesePresets.composition(root.configPrefix, v))
            }
            CompactChipFlow {
                label: Translation.tr("Palette")
                currentValue: String(root._cfg("palettePreset", "adaptive"))
                options: [
                    { label: Translation.tr("Adaptive"), value: "adaptive" },
                    { label: Translation.tr("Sumi"), value: "sumi" },
                    { label: Translation.tr("Ivory"), value: "ivory" },
                    { label: Translation.tr("Sunset"), value: "sunset" },
                    { label: Translation.tr("Cinema"), value: "cinema" }
                ]
                onChosen: v => Config.setNestedValues(JapanesePresets.palette(root.configPrefix, v))
            }
            CompactChipFlow {
                label: Translation.tr("Font style")
                currentValue: String(root._cfg("fontPreset", "mincho"))
                options: [
                    { label: Translation.tr("Mincho"), value: "mincho" },
                    { label: Translation.tr("Mixed"), value: "mixed" },
                    { label: Translation.tr("Gothic"), value: "gothic" }
                ]
                onChosen: v => Config.setNestedValues(JapanesePresets.font(root.configPrefix, v))
            }
            CompactTextRow {
                label: Translation.tr("Primary text")
                value: String(root._cfg("primaryText", "夏の記憶"))
                onCommitted: v => root._setCfg("primaryText", v)
            }
            CompactTextRow {
                label: Translation.tr("Secondary text")
                value: String(root._cfg("secondaryText", "潮風と、あの子と、終わらない夏"))
                onCommitted: v => root._setCfg("secondaryText", v)
            }
            CompactTextRow {
                label: Translation.tr("Seal text")
                value: String(root._cfg("sealText", "特別展"))
                onCommitted: v => root._setCfg("sealText", v)
            }
            CompactTextRow {
                label: Translation.tr("Footer text")
                value: String(root._cfg("footerText", "PACIFIC DRIVE-IN"))
                onCommitted: v => root._setCfg("footerText", v)
            }
            CompactTextRow {
                label: Translation.tr("Date text")
                value: String(root._cfg("dateText", "7.12 — 8.31"))
                onCommitted: v => root._setCfg("dateText", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show secondary")
                value: Boolean(root._cfg("showSecondary", true))
                onToggledByUser: v => root._setCfg("showSecondary", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show seal")
                value: Boolean(root._cfg("showSeal", true))
                onToggledByUser: v => root._setCfg("showSeal", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show footer")
                value: Boolean(root._cfg("showFooter", true))
                onToggledByUser: v => root._setCfg("showFooter", v)
            }
        }
    }

    // ── GITHUB SETTINGS ──────────────────────────────────────────────────
    Loader {
        active: root.widgetKey === "github"
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("GitHub") }
            CompactTextRow {
                label: Translation.tr("Username (empty = Dashboard default)")
                value: String(root._cfg("username", ""))
                placeholder: String(Config.options?.dashboard?.github?.username ?? "octocat")
                onCommitted: v => root._setCfg("username", v.trim())
            }
            CompactChipFlow {
                label: Translation.tr("Time window")
                currentValue: String(root._cfg("range", "6m"))
                options: [
                    { label: "3M", value: "3m" },
                    { label: "6M", value: "6m" },
                    { label: "1Y", value: "1y" }
                ]
                onChosen: v => root._setCfg("range", v)
            }
            CompactSwitchRow {
                label: Translation.tr("Show summary chips")
                icon: "local_fire_department"
                value: Boolean(root._cfg("showStats", true))
                onToggledByUser: v => root._setCfg("showStats", v)
            }
            CompactSliderRow {
                label: Translation.tr("Width")
                from: 260; to: Math.max(480, Math.round(root._effectiveScreenWidth * 0.62)); stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentWidth", 360))
                onEdited: v => root._writeLayoutCfg("contentWidth", Math.round(v))
            }
            CompactSliderRow {
                label: Translation.tr("Height")
                from: 150; to: root.maxWidgetHeight; stepSize: 10; suffix: "px"
                value: Number(root._readLayoutCfg("contentHeight", 196))
                onEdited: v => root._writeLayoutCfg("contentHeight", Math.round(v))
            }
        }
    }

    // ── CUSTOM MANIFEST WIDGET SETTINGS ──────────────────────────────────
    Loader {
        active: root.isCustom && root.customManifest !== null
        visible: active
        width: parent.width
        sourceComponent: Column {
            width: parent ? parent.width : 200
            spacing: 6

            CompactSectionHeader { text: Translation.tr("Custom Widget") }
            Repeater {
                model: root._customConfigSpecs()
                delegate: Item {
                    id: cwOpt
                    required property var modelData
                    readonly property string optType: String(modelData.spec?.type ?? "string")
                    width: parent.width
                    height: optCol.implicitHeight
                    Column {
                        id: optCol
                        width: parent.width
                        spacing: 4
                        CompactSwitchRow {
                            visible: cwOpt.optType === "bool" || cwOpt.optType === "boolean"
                            label: String(cwOpt.modelData.spec?.label ?? cwOpt.modelData.key)
                            value: Boolean(CustomWidgets.getConfigValue(root.customManifest.id, cwOpt.modelData.key, cwOpt.modelData.spec?.default ?? false))
                            onToggledByUser: v => CustomWidgets.setConfigValue(root.customManifest.id, cwOpt.modelData.key, v)
                        }
                        CompactSliderRow {
                            visible: cwOpt.optType === "int" || cwOpt.optType === "float" || cwOpt.optType === "number"
                            label: String(cwOpt.modelData.spec?.label ?? cwOpt.modelData.key)
                            from: Number(cwOpt.modelData.spec?.min ?? 0)
                            to: Number(cwOpt.modelData.spec?.max ?? 100)
                            stepSize: Number(cwOpt.modelData.spec?.step ?? 1)
                            value: Number(CustomWidgets.getConfigValue(root.customManifest.id, cwOpt.modelData.key, cwOpt.modelData.spec?.default ?? 0))
                            onEdited: v => CustomWidgets.setConfigValue(root.customManifest.id, cwOpt.modelData.key, v)
                        }
                        CompactChipFlow {
                            visible: cwOpt.optType === "select" || cwOpt.optType === "enum"
                            label: String(cwOpt.modelData.spec?.label ?? cwOpt.modelData.key)
                            currentValue: String(CustomWidgets.getConfigValue(root.customManifest.id, cwOpt.modelData.key, cwOpt.modelData.spec?.default ?? ""))
                            options: root._manifestOptions(cwOpt.modelData.spec?.options)
                            onChosen: v => CustomWidgets.setConfigValue(root.customManifest.id, cwOpt.modelData.key, v)
                        }
                        CompactTextRow {
                            visible: cwOpt.optType === "string" || cwOpt.optType === "text"
                            label: String(cwOpt.modelData.spec?.label ?? cwOpt.modelData.key)
                            value: String(CustomWidgets.getConfigValue(root.customManifest.id, cwOpt.modelData.key, cwOpt.modelData.spec?.default ?? ""))
                            onCommitted: v => CustomWidgets.setConfigValue(root.customManifest.id, cwOpt.modelData.key, v)
                        }
                    }
                }
            }
            RippleButton {
                width: parent.width
                height: 26
                buttonRadius: Appearance.rounding.small
                colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.04)
                colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.09)
                downAction: () => CustomWidgets.openWidgetDir(root.customManifest.id)
                contentItem: Item {
                    implicitWidth: openDirRow.implicitWidth
                    implicitHeight: openDirRow.implicitHeight
                    Row {
                        id: openDirRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "folder_open"
                            iconSize: 14
                            color: Appearance.colors.colPrimary
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Translation.tr("Open widget folder")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colPrimary
                        }
                    }
                }
            }
        }
    }
}
