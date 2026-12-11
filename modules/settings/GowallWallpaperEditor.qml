pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Dialogs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

SettingsGroup {
    id: root
    Layout.fillWidth: true

    // --- State ---
    property string sourcePath: ""
    property string selectedFormat: Persistent.states?.settings?.gowallFormat ?? "png"
    onSelectedFormatChanged: if (Persistent.ready && Persistent.states?.settings)
        Persistent.states.settings.gowallFormat = selectedFormat

    // Operation mode: "convert", "effects", "invert", "pixelate", "upscale"
    property string operationMode: "convert"

    // Convert state
    property string selectedTheme: Persistent.states?.settings?.gowallTheme ?? ""
    onSelectedThemeChanged: if (Persistent.ready && Persistent.states?.settings)
        Persistent.states.settings.gowallTheme = selectedTheme
    property string convertSource: "builtin"
    property string customThemeName: "custom"
    property var customColors: ["#89B4FA", "#CBA6F7", "#F38BA8", "#A6E3A1", "#F9E2AF", "#11111B"]
    property int editingColorIndex: -1

    // Effects state
    property string selectedEffect: Persistent.states?.settings?.gowallEffect ?? "grayscale"
    onSelectedEffectChanged: if (Persistent.ready && Persistent.states?.settings)
        Persistent.states.settings.gowallEffect = selectedEffect
    property real brightnessFactor: 1.1

    // Pixelate state
    property real pixelateScale: 15

    // Upscale state
    property int upscaleScale: 2
    property string upscaleModel: "realesr-animevideov3"

    // Built-in gowall palette specimens (synced with native/alis-theme/src/gowall.rs)
    readonly property var builtinThemeMeta: ({
        "catppuccin":           { label: "Catppuccin Mocha",     bg: "#1e1e2e", c1: "#89b4fa", c2: "#cba6f7", c3: "#f38ba8" },
        "catppuccin-latte":     { label: "Catppuccin Latte",     bg: "#eff1f5", c1: "#1e66f5", c2: "#8839ef", c3: "#d20f39" },
        "catppuccin-frappe":    { label: "Catppuccin Frappé",    bg: "#303446", c1: "#8caaee", c2: "#ca9ee6", c3: "#e78284" },
        "catppuccin-macchiato": { label: "Catppuccin Macchiato", bg: "#24273a", c1: "#8aadf4", c2: "#c6a0f6", c3: "#ed8796" },
        "dracula":              { label: "Dracula",              bg: "#282a36", c1: "#bd93f9", c2: "#ff79c6", c3: "#50fa7b" },
        "everforest":           { label: "Everforest",           bg: "#2d353b", c1: "#a7c080", c2: "#7fbbb3", c3: "#e67e80" },
        "gruvbox":              { label: "Gruvbox",              bg: "#282828", c1: "#fabd2f", c2: "#b8bb26", c3: "#fb4934" },
        "nord":                 { label: "Nord",                 bg: "#2e3440", c1: "#88c0d0", c2: "#81a1c1", c3: "#a3be8c" },
        "onedark":              { label: "One Dark",             bg: "#282c34", c1: "#61afef", c2: "#c678dd", c3: "#98c379" },
        "rose-pine":            { label: "Rosé Pine",            bg: "#191724", c1: "#eb6f92", c2: "#c4a7e7", c3: "#9ccfd8" },
        "solarized":            { label: "Solarized",            bg: "#002b36", c1: "#268bd2", c2: "#2aa198", c3: "#b58900" },
        "tokyo-night":          { label: "Tokyo Night",          bg: "#1a1b26", c1: "#7aa2f7", c2: "#bb9af7", c3: "#73daca" },
        "kanagawa":             { label: "Kanagawa",             bg: "#1f1f28", c1: "#7e9cd8", c2: "#957fb8", c3: "#c34043" },
        "monokai":              { label: "Monokai",              bg: "#272822", c1: "#f92672", c2: "#a6e22e", c3: "#66d9ef" },
        "synthwave84":          { label: "Synthwave '84",        bg: "#262335", c1: "#f92aad", c2: "#36f9f6", c3: "#fede5d" },
        "ayu-dark":             { label: "Ayu Dark",             bg: "#0b0e14", c1: "#ffb454", c2: "#39bae6", c3: "#aad94c" },
        "material":             { label: "Material",             bg: "#212121", c1: "#82aaff", c2: "#c792ea", c3: "#c3e88d" },
        "cyberpunk":            { label: "Cyberpunk",            bg: "#0d0221", c1: "#ff007f", c2: "#00f0ff", c3: "#ffee00" },
        "vaporwave":            { label: "Vaporwave",            bg: "#1b0b3b", c1: "#ff71ce", c2: "#01cdfe", c3: "#05ffa1" },
        "monochrome":           { label: "Monochrome",           bg: "#1c1c1c", c1: "#ededed", c2: "#a3a3a3", c3: "#555555" },
        "sunset":               { label: "Sunset",               bg: "#1a1423", c1: "#ff6b6b", c2: "#ffa06b", c3: "#ffd166" },
        "ocean":                { label: "Ocean",                bg: "#03045e", c1: "#0096c7", c2: "#00b4d8", c3: "#90e0ef" },
        "forest":               { label: "Forest",               bg: "#081c15", c1: "#40916c", c2: "#52b788", c3: "#95d5b2" }
    })

    function themeMetaFor(rawSlug: var): var {
        const slug = String(rawSlug ?? "").trim()
        const key = slug.toLowerCase()
        const known = root.builtinThemeMeta[key]
        if (known)
            return known
        const pretty = slug
            .split(/[-_]+/)
            .filter(Boolean)
            .map(part => part.charAt(0).toUpperCase() + part.slice(1))
            .join(" ")
        return {
            label: pretty.length > 0 ? pretty : slug,
            bg: String(Appearance.colors.colLayer0Base),
            c1: String(Appearance.colors.colPrimary),
            c2: String(Appearance.colors.colSecondary),
            c3: String(Appearance.colors.colTertiary)
        }
    }

    readonly property bool sourceIsAnimated: {
        const p = sourcePath
        if (p.length === 0) return false
        const lower = p.toLowerCase()
        return lower.endsWith(".gif") || lower.endsWith(".mp4") || lower.endsWith(".webm")
    }
    readonly property string sourceUrl: sourcePath.length > 0 ? `file://${sourcePath}` : ""
    readonly property bool canOperate: sourcePath.length > 0 && !sourceIsAnimated && GowallService.available && !GowallService.busy
    readonly property bool hasPreviewResult: GowallService.previewUrl.length > 0

    readonly property var filteredThemes: {
        const query = themeSearchField.text.trim().toLowerCase()
        const themes = GowallService.availableThemes ?? []
        if (query.length === 0) return themes
        return themes.filter(t => {
            const slug = String(t)
            const meta = root.themeMetaFor(slug)
            return slug.toLowerCase().includes(query) || String(meta.label).toLowerCase().includes(query)
        })
    }

    function resolveDefaultSourcePath(): string {
        const paths = [
            Wallpapers.currentThemingWallpaperPath(),
            Wallpapers.currentMainWallpaperPath()
        ]
        for (const raw of paths) {
            const p = FileUtils.trimFileProtocol(String(raw ?? ""))
            if (p.length > 0) {
                const lower = p.toLowerCase()
                if (!lower.endsWith(".gif") && !lower.endsWith(".mp4") && !lower.endsWith(".webm"))
                    return p
            }
        }
        return ""
    }

    function runPreview(): void {
        if (!canOperate) return
        switch (operationMode) {
        case "convert":
            if (convertSource === "custom")
                GowallService.convertCustomTheme(sourcePath, customThemeName.trim(), customColors, selectedFormat)
            else if (convertSource === "alis")
                GowallService.convertCurrentTheme(sourcePath, selectedFormat)
            else if (selectedTheme.length > 0)
                GowallService.convertTheme(sourcePath, selectedTheme, selectedFormat)
            break
        case "effects":
            if (selectedEffect === "br")
                GowallService.effectBrightness(sourcePath, brightnessFactor, selectedFormat)
            else
                GowallService.effectSimple(sourcePath, selectedEffect, selectedFormat)
            break
        case "invert":
            GowallService.invert(sourcePath, selectedFormat)
            break
        case "pixelate":
            GowallService.pixelate(sourcePath, pixelateScale, selectedFormat)
            break
        case "upscale":
            GowallService.upscale(sourcePath, upscaleScale, upscaleModel, selectedFormat)
            break
        }
    }

    Component.onCompleted: {
        sourcePath = resolveDefaultSourcePath()
        if (selectedTheme.length === 0 && GowallService.availableThemes.length > 0)
            selectedTheme = String(GowallService.availableThemes[0])
    }

    Connections {
        target: GowallService
        function onAvailableThemesChanged() {
            if (root.selectedTheme.length === 0 && GowallService.availableThemes.length > 0)
                root.selectedTheme = String(GowallService.availableThemes[0])
        }
    }

    // ── Not available warning ──
    Rectangle {
        visible: !GowallService.available
        Layout.fillWidth: true
        implicitHeight: unavailableRow.implicitHeight + 16
        radius: SettingsMaterialPreset.groupRadius
        color: ColorUtils.transparentize(Appearance.colors.colError, 0.90)
        border.width: 1
        border.color: ColorUtils.transparentize(Appearance.colors.colError, 0.55)

        RowLayout {
            id: unavailableRow
            anchors.fill: parent
            anchors.margins: 10
            spacing: 8

            MaterialSymbol {
                text: "warning"
                iconSize: Appearance.font.pixelSize.larger
                color: Appearance.colors.colError
            }
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("gowall is not installed. Install it from github.com/Achno/gowall to use this feature.")
                color: Appearance.colors.colError
                font.pixelSize: Appearance.font.pixelSize.small
                wrapMode: Text.WordWrap
            }
        }
    }

    // ── Source image ──
    ContentSubsection {
        visible: GowallService.available
        title: Translation.tr("Source image")

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.max(54, sourceCardRow.implicitHeight + 16)
            radius: SettingsMaterialPreset.groupRadius
            color: SettingsMaterialPreset.controlSurface
            border.width: 1
            border.color: root.sourceIsAnimated
                ? Appearance.colors.colError
                : SettingsMaterialPreset.controlBorderColor

            RowLayout {
                id: sourceCardRow
                anchors.fill: parent
                anchors.leftMargin: 8
                anchors.rightMargin: 8
                anchors.topMargin: 8
                anchors.bottomMargin: 8
                spacing: 10

                Rectangle {
                    Layout.preferredWidth: 64
                    Layout.preferredHeight: 38
                    Layout.alignment: Qt.AlignVCenter
                    radius: 7
                    color: Appearance.colors.colLayer0
                    border.width: 1
                    border.color: SettingsMaterialPreset.groupBorderColor
                    clip: true

                    MaterialSymbol {
                        anchors.centerIn: parent
                        visible: !(root.sourceUrl.length > 0 && !root.sourceIsAnimated)
                        text: "image"
                        iconSize: 18
                        color: Appearance.colors.colSubtext
                        opacity: 0.45
                    }

                    Image {
                        anchors.fill: parent
                        anchors.margins: 1
                        visible: root.sourceUrl.length > 0 && !root.sourceIsAnimated
                        fillMode: Image.PreserveAspectCrop
                        source: root.sourceUrl
                        sourceSize: Qt.size(128, 76)
                        cache: false
                        asynchronous: true
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 2

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: root.sourcePath.length > 0
                            ? (root.sourcePath.split("/").pop() ?? root.sourcePath)
                            : Translation.tr("Choose source image")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer1
                        elide: Text.ElideMiddle
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: root.sourceIsAnimated || root.sourcePath.length > 0
                        text: root.sourceIsAnimated
                            ? Translation.tr("Animated files are not supported. Choose a static image.")
                            : FileUtils.folderNameForPath(FileUtils.parentDirectory(root.sourcePath))
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: root.sourceIsAnimated ? Appearance.colors.colError : Appearance.colors.colSubtext
                        elide: Text.ElideRight
                    }
                }

                RowLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6

                    RippleButtonWithIcon {
                        implicitHeight: 34
                        horizontalPadding: 10
                        buttonRadius: Appearance.rounding.small
                        materialIcon: "wallpaper"
                        mainText: Translation.tr("Use current")
                        colBackground: Appearance.colors.colLayer2
                        colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                        onClicked: {
                            const resolved = root.resolveDefaultSourcePath()
                            if (resolved.length > 0) root.sourcePath = resolved
                        }
                    }

                    RippleButtonWithIcon {
                        implicitHeight: 34
                        horizontalPadding: 10
                        buttonRadius: Appearance.rounding.small
                        materialIcon: "folder_open"
                        mainText: Translation.tr("Browse")
                        colBackground: Appearance.colors.colLayer2
                        colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                        onClicked: imageDialog.open()
                    }
                }
            }
        }
    }

    // ── Operation mode ──
    ContentSubsection {
        visible: GowallService.available
        title: Translation.tr("Operation")

        ConfigSelectionArray {
            enableSettingsSearch: false
            fillWidthSegments: true
            currentValue: root.operationMode
            onSelected: newValue => { root.operationMode = newValue }
            options: [
                { displayName: Translation.tr("Recolor"), icon: "palette", value: "convert" },
                { displayName: Translation.tr("Effects"), icon: "auto_fix", value: "effects" },
                { displayName: Translation.tr("Invert"), icon: "invert_colors", value: "invert" },
                { displayName: Translation.tr("Pixelate"), icon: "grid_on", value: "pixelate" },
                { displayName: Translation.tr("Upscale"), icon: "zoom_in", value: "upscale" }
            ]
        }
    }

    // ── Convert options ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "convert"
        title: Translation.tr("Color scheme source")

        ConfigSelectionArray {
            enableSettingsSearch: false
            fillWidthSegments: true
            currentValue: root.convertSource
            onSelected: newValue => { root.convertSource = newValue }
            options: [
                { displayName: Translation.tr("Built-in theme"), icon: "style", value: "builtin" },
                { displayName: Translation.tr("Current Alis theme"), icon: "palette", value: "alis" },
                { displayName: Translation.tr("Custom palette"), icon: "edit", value: "custom" }
            ]
        }
    }

    // ── Built-in theme specimen grid (matches ThemesConfig / ThemePresetCard) ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "convert" && root.convertSource === "builtin"
        title: Translation.tr("Theme")

        Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 36
            radius: 10
            color: SettingsMaterialPreset.controlSurface
            border.width: themeSearchField.activeFocus ? 1.5 : 1
            border.color: themeSearchField.activeFocus
                ? Appearance.colors.colPrimary
                : SettingsMaterialPreset.controlBorderColor

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 8
                spacing: 6

                MaterialSymbol {
                    text: "search"
                    iconSize: 16
                    color: themeSearchField.activeFocus ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                }

                TextInput {
                    id: themeSearchField
                    Layout.fillWidth: true
                    Layout.alignment: Qt.AlignVCenter
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.family: Appearance.font.family.main
                    color: SettingsMaterialPreset.textColor
                    clip: true

                    Text {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Translation.tr("Filter themes...")
                        font: parent.font
                        color: Appearance.colors.colSubtext
                        opacity: 0.6
                        visible: !parent.text && !parent.activeFocus
                    }
                }

                Rectangle {
                    visible: root.filteredThemes.length > 0 && !GowallService.loadingThemes
                    implicitWidth: themeCountText.implicitWidth + 12
                    implicitHeight: 20
                    radius: 10
                    color: Appearance.colors.colLayer2

                    StyledText {
                        id: themeCountText
                        anchors.centerIn: parent
                        text: String(root.filteredThemes.length)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.Medium
                        color: Appearance.colors.colSubtext
                    }
                }

                MaterialSymbol {
                    visible: themeSearchField.text.length > 0
                    text: "close"
                    iconSize: 14
                    color: Appearance.colors.colSubtext

                    MouseArea {
                        anchors.fill: parent
                        anchors.margins: -4
                        cursorShape: Qt.PointingHandCursor
                        onClicked: themeSearchField.text = ""
                    }
                }
            }
        }

        Rectangle {
            Layout.fillWidth: true
            readonly property int _gridHeight: themeGrid.implicitHeight + 16
            Layout.preferredHeight: root.filteredThemes.length > 0
                ? Math.min(252, Math.max(60, _gridHeight))
                : 72
            radius: SettingsMaterialPreset.cardRadius
            color: SettingsMaterialPreset.controlSurface
            border.width: 1
            border.color: SettingsMaterialPreset.controlBorderColor
            clip: true

            Flickable {
                id: themeFlickable
                anchors.fill: parent
                anchors.margins: 8
                contentWidth: width
                contentHeight: themeGrid.implicitHeight
                clip: true
                boundsBehavior: Flickable.StopAtBounds

                Grid {
                    id: themeGrid
                    width: themeFlickable.width
                    columns: width >= 580 ? 3 : (width >= 340 ? 2 : 1)
                    columnSpacing: 6
                    rowSpacing: 6

                    Repeater {
                        model: root.filteredThemes
                        delegate: Item {
                            id: themeCard
                            required property var modelData
                            required property int index

                            readonly property string slug: String(themeCard.modelData ?? "")
                            readonly property var meta: root.themeMetaFor(themeCard.slug)
                            readonly property bool isSelected: root.selectedTheme === themeCard.slug
                            readonly property color bgTileColor: Qt.color(String(themeCard.meta.bg))
                            readonly property color dot1Color: Qt.color(String(themeCard.meta.c1))
                            readonly property color dot2Color: Qt.color(String(themeCard.meta.c2))
                            readonly property color dot3Color: Qt.color(String(themeCard.meta.c3))
                            readonly property real _baseW: Math.max(1, Math.floor((themeGrid.width - themeGrid.columnSpacing * (themeGrid.columns - 1)) / themeGrid.columns))

                            width: (themeCard.index % themeGrid.columns === themeGrid.columns - 1)
                                ? Math.max(_baseW, Math.floor(themeGrid.width) - themeGrid.columnSpacing * (themeGrid.columns - 1) - _baseW * (themeGrid.columns - 1))
                                : _baseW
                            height: Math.round(42 * Appearance.fontSizeScale)

                            Rectangle {
                                anchors.fill: parent
                                radius: Appearance.rounding.small
                                color: themeCard.isSelected
                                    ? ColorUtils.transparentize(themeCard.dot1Color, 0.84)
                                    : (themeCardMouse.containsMouse
                                        ? SettingsMaterialPreset.controlSurfaceHover
                                        : Appearance.colors.colLayer1)
                                border.width: themeCard.isSelected ? 1.5 : 1
                                border.color: themeCard.isSelected
                                    ? themeCard.dot1Color
                                    : (themeCardMouse.containsMouse
                                        ? SettingsMaterialPreset.accentBorder
                                        : Qt.alpha(Appearance.colors.colOutlineVariant, 0.24))

                                Behavior on color {
                                    enabled: Appearance.animationsEnabled
                                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                                }
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 8
                                anchors.rightMargin: 8
                                spacing: 8

                                // Mini palette specimen tile (matching ThemePresetCard)
                                Rectangle {
                                    Layout.preferredWidth: Math.round(38 * Appearance.fontSizeScale)
                                    Layout.preferredHeight: Math.round(24 * Appearance.fontSizeScale)
                                    Layout.alignment: Qt.AlignVCenter
                                    radius: 6
                                    color: themeCard.bgTileColor
                                    border.width: 1
                                    border.color: Qt.rgba(1, 1, 1, 0.14)

                                    Row {
                                        anchors.centerIn: parent
                                        spacing: 3

                                        Rectangle {
                                            width: 8; height: 8; radius: 4
                                            color: themeCard.dot1Color
                                        }
                                        Rectangle {
                                            width: 8; height: 8; radius: 4
                                            color: themeCard.dot2Color
                                        }
                                        Rectangle {
                                            width: 8; height: 8; radius: 4
                                            color: themeCard.dot3Color
                                        }
                                    }
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    Layout.alignment: Qt.AlignVCenter
                                    text: String(themeCard.meta.label)
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: themeCard.isSelected ? Font.DemiBold : Font.Normal
                                    color: themeCard.isSelected
                                        ? Appearance.colors.colOnSurface
                                        : Appearance.colors.colOnLayer1
                                    elide: Text.ElideRight
                                }

                                MaterialSymbol {
                                    visible: themeCard.isSelected
                                    Layout.alignment: Qt.AlignVCenter
                                    text: "check_circle"
                                    fill: 1
                                    iconSize: 15
                                    color: themeCard.dot1Color
                                }
                            }

                            MouseArea {
                                id: themeCardMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.selectedTheme = themeCard.slug
                            }
                        }
                    }
                }
            }

            ScrollEdgeFade {
                target: themeFlickable
                fadeSize: 20
                color: Appearance.colors.colLayer1Base
            }

            StyledText {
                anchors.centerIn: parent
                visible: root.filteredThemes.length === 0 && !GowallService.loadingThemes
                text: Translation.tr("No matching themes")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
            }

            Row {
                anchors.centerIn: parent
                visible: GowallService.loadingThemes && root.filteredThemes.length === 0
                spacing: 6

                LoadingText {
                    anchors.verticalCenter: parent.verticalCenter
                    color: Appearance.colors.colSubtext
                }
                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: Translation.tr("Loading themes...")
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colSubtext
                }
            }
        }
    }

    // ── Current Alis palette ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "convert" && root.convertSource === "alis"
        title: Translation.tr("Current Alis palette")

        StyledText {
            Layout.fillWidth: true
            visible: !GowallService.hasCurrentThemePalette
            text: Translation.tr("The current Alis Material You palette is not available yet. Regenerate your wallpaper colors and try again.")
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
        }

        Flow {
            visible: GowallService.hasCurrentThemePalette
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: GowallService.currentThemeColors
                delegate: Rectangle {
                    id: currentSwatchCard
                    required property var modelData
                    width: 96
                    height: 34
                    radius: SettingsMaterialPreset.groupRadius
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 1
                    border.color: SettingsMaterialPreset.controlBorderColor

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 7
                        anchors.rightMargin: 7
                        spacing: 6

                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter
                            radius: 9
                            color: currentSwatchCard.modelData ? Qt.color(String(currentSwatchCard.modelData)) : Appearance.colors.colLayer2
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.22)
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: String(currentSwatchCard.modelData).toUpperCase()
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.monospace
                            elide: Text.ElideRight
                            color: Appearance.colors.colOnLayer1
                        }
                    }
                }
            }
        }
    }

    // ── Custom palette editor ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "convert" && root.convertSource === "custom"
        title: Translation.tr("Custom palette")

        Flow {
            Layout.fillWidth: true
            spacing: 6

            Repeater {
                model: root.customColors.length
                delegate: Rectangle {
                    id: customSwatchCard
                    required property int index
                    readonly property string hexVal: String(root.customColors[customSwatchCard.index] ?? "#888888").toUpperCase()

                    width: root.customColors.length > 2 ? 112 : 96
                    height: 34
                    radius: SettingsMaterialPreset.groupRadius
                    color: customSwatchHover.containsMouse
                        ? SettingsMaterialPreset.controlSurfaceHover
                        : SettingsMaterialPreset.controlSurface
                    border.width: 1
                    border.color: customSwatchHover.containsMouse
                        ? SettingsMaterialPreset.accentBorder
                        : SettingsMaterialPreset.controlBorderColor

                    Behavior on color {
                        enabled: Appearance.animationsEnabled
                        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                    }

                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 7
                        anchors.rightMargin: 6
                        spacing: 6

                        Rectangle {
                            Layout.preferredWidth: 18
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter
                            radius: 9
                            color: root.customColors[customSwatchCard.index] ? Qt.color(String(root.customColors[customSwatchCard.index])) : Appearance.colors.colLayer2
                            border.width: 1
                            border.color: Qt.rgba(1, 1, 1, 0.22)
                        }
                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: customSwatchCard.hexVal
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.monospace
                            elide: Text.ElideRight
                            color: Appearance.colors.colOnLayer1
                        }
                        Item {
                            visible: root.customColors.length > 2
                            Layout.preferredWidth: 16
                            Layout.preferredHeight: 16

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "close"
                                iconSize: 13
                                color: customRemoveMouse.containsMouse ? Appearance.colors.colError : Appearance.colors.colSubtext
                            }

                            MouseArea {
                                id: customRemoveMouse
                                anchors.fill: parent
                                anchors.margins: -3
                                z: 2
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: mouse => {
                                    mouse.accepted = true
                                    const next = root.customColors.slice()
                                    next.splice(customSwatchCard.index, 1)
                                    root.customColors = next
                                }
                                StyledToolTip { text: Translation.tr("Remove color") }
                            }
                        }
                    }

                    MouseArea {
                        id: customSwatchHover
                        anchors.fill: parent
                        anchors.rightMargin: root.customColors.length > 2 ? 22 : 0
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            root.editingColorIndex = customSwatchCard.index
                            colorDialog.selectedColor = root.customColors[customSwatchCard.index] ? Qt.color(String(root.customColors[customSwatchCard.index])) : Appearance.colors.colLayer2
                            colorDialog.open()
                        }
                    }
                }
            }

            RippleButtonWithIcon {
                visible: root.customColors.length < 16
                implicitHeight: 34
                horizontalPadding: 10
                buttonRadius: SettingsMaterialPreset.groupRadius
                materialIcon: "add"
                mainText: Translation.tr("Add color")
                colBackground: SettingsMaterialPreset.controlSurface
                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                onClicked: {
                    root.editingColorIndex = root.customColors.length
                    root.customColors = [...root.customColors, String(Appearance.colors.colPrimary)]
                    colorDialog.selectedColor = Appearance.colors.colPrimary
                    colorDialog.open()
                }
            }
        }
    }

    // ── Upscale options ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "upscale"
        title: Translation.tr("Upscale settings")
        tooltip: Translation.tr("Uses Gowall's ESRGAN backend. Requires Vulkan support on your GPU.")

        ConfigSelectionArray {
            enableSettingsSearch: false
            fillWidthSegments: true
            currentValue: root.upscaleModel
            onSelected: newValue => { root.upscaleModel = newValue }
            options: [
                { displayName: Translation.tr("Fast anime/video"), icon: "speed", value: "realesr-animevideov3" },
                { displayName: Translation.tr("Balanced x4"), icon: "high_quality", value: "realesrgan-x4plus" },
                { displayName: Translation.tr("Anime x4"), icon: "animation", value: "realesrgan-x4plus-anime" }
            ]
        }

        SettingsPresetRow {
            Layout.fillWidth: true
            icon: "zoom_out_map"
            text: Translation.tr("Upscale factor")
            enabled: root.upscaleModel !== "realesrgan-x4plus"
            from: 2
            to: 4
            stepSize: 1
            showStepper: false
            enableSettingsSearch: false
            value: root.upscaleModel === "realesrgan-x4plus" ? 4 : root.upscaleScale
            displayValue: (root.upscaleModel === "realesrgan-x4plus" ? 4 : Math.round(liveValue)) + "×"
            presets: [
                { label: "2×", value: 2 },
                { label: "3×", value: 3 },
                { label: "4×", value: 4 }
            ]
            onMoved: nextVal => { root.upscaleScale = Math.round(nextVal) }
        }

        StyledText {
            Layout.fillWidth: true
            text: root.upscaleModel === "realesrgan-x4plus"
                ? Translation.tr("Balanced x4 always renders at 4x scale.")
                : Translation.tr("Higher scales take longer and use more GPU memory.")
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colSubtext
            wrapMode: Text.WordWrap
        }

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            MaterialSymbol {
                text: "warning"
                iconSize: Appearance.font.pixelSize.normal
                color: Appearance.colors.colError
            }
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Upscaling uses AI (ESRGAN) and requires a GPU with Vulkan support. This operation can take 1-5 minutes depending on image size and GPU power. A black result means your GPU doesn't support Vulkan.")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
                wrapMode: Text.WordWrap
            }
        }
    }

    // ── Effects options ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "effects"
        title: Translation.tr("Effect")

        ConfigSelectionArray {
            enableSettingsSearch: false
            fillWidthSegments: true
            currentValue: root.selectedEffect
            onSelected: newValue => { root.selectedEffect = newValue }
            options: [
                { displayName: Translation.tr("Grayscale"), icon: "filter_b_and_w", value: "grayscale" },
                { displayName: Translation.tr("Flip"), icon: "swap_vert", value: "flip" },
                { displayName: Translation.tr("Mirror"), icon: "swap_horiz", value: "mirror" },
                { displayName: Translation.tr("Brightness"), icon: "brightness_6", value: "br" }
            ]
        }

        SettingsMetricControl {
            id: brightnessSlider
            visible: root.selectedEffect === "br"
            Layout.fillWidth: true
            icon: "brightness_6"
            text: Translation.tr("Brightness")
            from: 0.3
            to: 2.0
            stepSize: 0.05
            enableSettingsSearch: false
            currentValue: root.brightnessFactor
            valueText: Math.round(liveValue * 100) + "%"
            onMoved: nextVal => { root.brightnessFactor = nextVal }
        }
    }

    // ── Pixelate options ──
    ContentSubsection {
        visible: GowallService.available && root.operationMode === "pixelate"
        title: Translation.tr("Pixelation scale")
        tooltip: Translation.tr("Lower values = more pixelated. Range 1–25. Large images may need lower values (3–8).")

        SettingsMetricControl {
            id: pixelSlider
            Layout.fillWidth: true
            icon: "grid_on"
            text: Translation.tr("Pixelation scale")
            from: 1
            to: 25
            stepSize: 1
            enableSettingsSearch: false
            currentValue: root.pixelateScale
            valueText: Math.round(liveValue) + "×"
            onMoved: nextVal => { root.pixelateScale = Math.round(nextVal) }
        }
    }

    SettingsDivider {
        visible: GowallService.available
    }

    // ── Output format & Actions ──
    ContentSubsection {
        visible: GowallService.available
        title: Translation.tr("Output format")

        ConfigSelectionArray {
            enableSettingsSearch: false
            fillWidthSegments: true
            currentValue: root.selectedFormat
            onSelected: newValue => { root.selectedFormat = newValue }
            options: [
                { displayName: "PNG", icon: "image", value: "png" },
                { displayName: "WebP", icon: "photo_library", value: "webp" },
                { displayName: "JPG", icon: "photo_camera", value: "jpg" }
            ]
        }

        RowLayout {
            Layout.fillWidth: true
            Layout.topMargin: 4
            spacing: 8

            // Preview button — primary tonal until a preview exists, then subtle secondary
            Item {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                implicitHeight: 40

                Rectangle {
                    anchors.fill: parent
                    radius: Appearance.rounding.small
                    color: !root.canOperate
                        ? SettingsMaterialPreset.controlSurface
                        : "transparent"
                    border.width: !root.canOperate || root.hasPreviewResult ? 1 : 0
                    border.color: SettingsMaterialPreset.controlBorderColor
                }

                RippleButton {
                    anchors.fill: parent
                    enabled: root.canOperate
                    buttonRadius: Appearance.rounding.small
                    colBackground: !root.hasPreviewResult
                        ? Appearance.colors.colPrimaryContainer
                        : Appearance.colors.colLayer2
                    colBackgroundHover: !root.hasPreviewResult
                        ? Appearance.colors.colPrimaryContainerHover
                        : SettingsMaterialPreset.controlSurfaceHover
                    colRipple: !root.hasPreviewResult
                        ? Appearance.colors.colPrimaryContainerActive
                        : Appearance.colLayer1Active
                    onClicked: root.runPreview()

                    contentItem: Item {
                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !GowallService.busy
                                text: "visibility"
                                iconSize: 16
                                color: !root.hasPreviewResult && root.canOperate
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : Appearance.colors.colOnLayer1
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: !GowallService.busy
                                text: Translation.tr("Preview")
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: !root.hasPreviewResult ? Font.Medium : Font.Normal
                                color: !root.hasPreviewResult && root.canOperate
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : Appearance.colors.colOnLayer1
                            }
                            LoadingText {
                                anchors.verticalCenter: parent.verticalCenter
                                visible: GowallService.busy
                                color: Appearance.colors.colOnLayer1
                            }
                        }
                    }
                }
            }

            // Apply button — always keeps a clean framed surface even when disabled
            Item {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                implicitHeight: 40

                readonly property bool applyReady: !GowallService.busy && root.hasPreviewResult

                Rectangle {
                    anchors.fill: parent
                    radius: Appearance.zzzEverywhere ? Appearance.zzz.controlRadius : Appearance.rounding.small
                    color: !parent.applyReady ? SettingsMaterialPreset.controlSurface : "transparent"
                    border.width: parent.applyReady ? 0 : 1
                    border.color: SettingsMaterialPreset.controlBorderColor
                }

                RippleButtonWithIcon {
                    anchors.fill: parent
                    enabled: parent.applyReady
                    buttonRadius: Appearance.zzzEverywhere ? Appearance.zzz.controlRadius : Appearance.rounding.small
                    materialIcon: "check_circle"
                    mainText: Translation.tr("Apply as wallpaper")
                    colBackground: Appearance.zzzEverywhere ? Appearance.zzz.sticker : Appearance.colors.colPrimaryContainer
                    colBackgroundHover: Appearance.zzzEverywhere ? Appearance.colors.colPrimaryHover : Appearance.colors.colPrimaryContainerHover
                    colRipple: Appearance.zzzEverywhere ? Appearance.colors.colPrimaryActive : Appearance.colors.colPrimaryContainerActive
                    contentColor: parent.applyReady
                        ? (Appearance.zzzEverywhere ? Appearance.zzz.onSticker : Appearance.colors.colOnPrimaryContainer)
                        : Appearance.colors.colOnLayer1
                    onClicked: GowallService.applyPreview()
                }
            }
        }

        StyledText {
            visible: GowallService.error.length > 0
            Layout.fillWidth: true
            text: GowallService.error
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: Appearance.colors.colError
            wrapMode: Text.WordWrap
        }
    }

    // ── Preview comparison ──
    ContentSubsection {
        visible: GowallService.available && (root.sourcePath.length > 0 || GowallService.previewUrl.length > 0)
        title: Translation.tr("Preview")

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.preferredHeight: Math.max(150, Math.min(230, Math.round(width * 9 / 16)))
                radius: SettingsMaterialPreset.cardRadius
                color: SettingsMaterialPreset.controlSurface
                border.width: 1
                border.color: SettingsMaterialPreset.controlBorderColor
                clip: true

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 3
                    radius: Math.max(4, SettingsMaterialPreset.cardRadius - 3)
                    color: Appearance.colors.colLayer0
                    clip: true

                    Image {
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectFit
                        source: root.sourceUrl
                        sourceSize: Qt.size(Math.max(320, Math.round(width)), Math.max(180, Math.round(height)))
                        cache: false
                        asynchronous: true
                    }

                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.margins: 8
                        implicitWidth: origTag.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: Qt.alpha(Appearance.colors.colLayer1, 0.86)
                        border.width: 1
                        border.color: SettingsMaterialPreset.controlBorderColor

                        StyledText {
                            id: origTag
                            anchors.centerIn: parent
                            text: Translation.tr("Original")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer1
                        }
                    }
                }
            }

            Rectangle {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.preferredHeight: Math.max(150, Math.min(230, Math.round(width * 9 / 16)))
                radius: SettingsMaterialPreset.cardRadius
                color: SettingsMaterialPreset.controlSurface
                border.width: 1
                border.color: root.hasPreviewResult
                    ? SettingsMaterialPreset.accentBorder
                    : SettingsMaterialPreset.controlBorderColor
                clip: true

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: 3
                    radius: Math.max(4, SettingsMaterialPreset.cardRadius - 3)
                    color: Appearance.colors.colLayer0
                    clip: true

                    Image {
                        anchors.fill: parent
                        fillMode: Image.PreserveAspectFit
                        source: GowallService.previewUrl
                        sourceSize: Qt.size(Math.max(320, Math.round(width)), Math.max(180, Math.round(height)))
                        cache: false
                        asynchronous: true
                        visible: root.hasPreviewResult
                    }

                    Rectangle {
                        visible: root.hasPreviewResult
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.margins: 8
                        implicitWidth: resTag.implicitWidth + 14
                        implicitHeight: 22
                        radius: 11
                        color: Qt.alpha(Appearance.colors.colPrimaryContainer, 0.92)

                        StyledText {
                            id: resTag
                            anchors.centerIn: parent
                            text: Translation.tr("Result")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnPrimaryContainer
                        }
                    }

                    ColumnLayout {
                        anchors.centerIn: parent
                        visible: !root.hasPreviewResult
                        spacing: 8

                        Rectangle {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 44
                            Layout.preferredHeight: 44
                            radius: 22
                            color: SettingsMaterialPreset.accentTint

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "image_search"
                                iconSize: 22
                                color: Appearance.colors.colPrimary
                            }
                        }
                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: Translation.tr("Hit Preview to generate")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                        }
                    }
                }
            }
        }
    }

    // ── Extract colors ──
    ContentSubsection {
        visible: GowallService.available
        title: Translation.tr("Extract palette from image")

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: Math.max(50, extractBar.implicitHeight + 16)
            radius: SettingsMaterialPreset.groupRadius
            color: SettingsMaterialPreset.controlSurface
            border.width: 1
            border.color: SettingsMaterialPreset.controlBorderColor

            RowLayout {
                id: extractBar
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8

                RippleButtonWithIcon {
                    implicitHeight: 34
                    horizontalPadding: 12
                    enabled: root.canOperate
                    buttonRadius: Appearance.rounding.small
                    materialIcon: "colorize"
                    mainText: Translation.tr("Extract colors")
                    colBackground: Appearance.colors.colLayer2
                    colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                    onClicked: GowallService.extract(root.sourcePath, 8)
                }

                Flow {
                    id: extractFlow
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    layoutDirection: Qt.RightToLeft
                    spacing: 6

                    Repeater {
                        model: GowallService.extractedColors
                        delegate: Rectangle {
                            id: extractDot
                            required property var modelData
                            width: 26
                            height: 26
                            radius: 13
                            scale: extractDotMouse.containsMouse ? 1.12 : 1.0
                            color: {
                                try { return Qt.color(String(extractDot.modelData)) }
                                catch(e) { return Appearance.colors.colLayer2 }
                            }
                            border.width: extractDotMouse.containsMouse ? 2 : 1
                            border.color: extractDotMouse.containsMouse
                                ? Appearance.colors.colPrimary
                                : Qt.rgba(1, 1, 1, 0.24)

                            Behavior on scale {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: 100 }
                            }

                            StyledToolTip {
                                text: `${String(extractDot.modelData).toUpperCase()} · ${Translation.tr("Click to add to custom palette")}`
                            }

                            MouseArea {
                                id: extractDotMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    if (root.customColors.length < 16)
                                        root.customColors = [...root.customColors, String(extractDot.modelData)]
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Dialogs ──
    FileDialog {
        id: imageDialog
        title: Translation.tr("Choose source image")
        fileMode: FileDialog.OpenFile
        nameFilters: [
            Translation.tr("Images") + " (*.png *.jpg *.jpeg *.webp *.bmp *.avif)",
            Translation.tr("All files") + " (*)"
        ]
        onAccepted: root.sourcePath = FileUtils.trimFileProtocol(String(selectedFile))
    }

    ColorDialog {
        id: colorDialog
        onAccepted: {
            if (root.editingColorIndex >= 0 && root.editingColorIndex < root.customColors.length) {
                const next = root.customColors.slice()
                next[root.editingColorIndex] = selectedColor.toString()
                root.customColors = next
            }
        }
    }

    SettingsNativeDialogGuard {
        dialog: imageDialog
        dialogKey: "gowall-source-image"
    }

    SettingsNativeDialogGuard {
        dialog: colorDialog
        dialogKey: "gowall-palette-color"
    }
}
