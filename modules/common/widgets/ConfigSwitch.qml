import qs.modules.common.widgets
import qs.modules.common
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls

RippleButton {
    id: root
    property string buttonIcon
    property alias iconSize: iconWidget.iconSize
    property bool autoToggle: true
    // Optional wrapping subtext under the label ("what does this do?")
    property string description: ""
    // Integración con buscador global de Settings
    property bool enableSettingsSearch: true
    property int settingsSearchOptionId: -1
    signal toggledByUser(bool checked)

    Layout.fillWidth: true
    Layout.minimumWidth: 0
    // Settings rows inherit the enclosing panel fill, with clean breathing room inside multi-column grids.
    colBackground: "transparent"
    buttonRadius: 10
    leftPadding: 6
    rightPadding: 6
    colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
    implicitHeight: contentItem.implicitHeight + 14
    font.pixelSize: Appearance.font.pixelSize.small
    font.family: SettingsMaterialPreset.fontFamily
    Accessible.checkable: true
    Accessible.checked: root.checked
    Accessible.description: root.description

    function _findSettingsContext() {
        var page = null;
        var sectionTitle = "";
        var groupTitle = "";
        var p = root.parent;
        while (p) {
            if (!page && p.hasOwnProperty("settingsPageIndex")) {
                page = p;
            }
            if (p.hasOwnProperty("title")) {
                if (!sectionTitle && p.hasOwnProperty("icon")) {
                    sectionTitle = p.title;
                } else if (!groupTitle && !p.hasOwnProperty("icon")) {
                    groupTitle = p.title;
                }
            }
            p = p.parent;
        }
        return { page: page, sectionTitle: sectionTitle, groupTitle: groupTitle };
    }

    function focusFromSettingsSearch() {
        // Expand parent CollapsibleSection if collapsed
        var p = root.parent;
        while (p) {
            if (p.hasOwnProperty("expanded") && p.hasOwnProperty("collapsible")) {
                p.expanded = true;
                break;
            }
            p = p.parent;
        }
        root.forceActiveFocus();
    }

    Component.onCompleted: {
        if (!enableSettingsSearch)
            return;
        if (typeof SettingsSearchRegistry === "undefined")
            return;

        var ctx = _findSettingsContext();
        var page = ctx.page;
        var sectionTitle = ctx.sectionTitle;
        var label = root.text || ctx.groupTitle || sectionTitle;

        settingsSearchOptionId = SettingsSearchRegistry.registerOption({
            control: root,
            pageIndex: page && page.settingsPageIndex !== undefined ? page.settingsPageIndex : -1,
            pageName: page && page.settingsPageName ? page.settingsPageName : "",
            section: sectionTitle,
            label: label,
            description: "",
            keywords: []
        });
    }

    Component.onDestruction: {
        if (typeof SettingsSearchRegistry !== "undefined") {
            SettingsSearchRegistry.unregisterControl(root);
        }
    }

    onClicked: {
        const nextChecked = !checked;
        toggledByUser(nextChecked);
        if (autoToggle)
            checked = nextChecked;
    }

    contentItem: RowLayout {
        spacing: 8
        OptionalMaterialSymbol {
            id: iconWidget
            Layout.fillWidth: false
            icon: root.buttonIcon
            iconSize: Appearance.font.pixelSize.large
        }
        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            clip: true
            spacing: 1

            StyledText {
                id: labelWidget
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.text
                font: root.font
                marquee: true
                maximumLineCount: 1
                color: Appearance.colors.colOnSurface
            }

            StyledText {
                visible: root.description.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.description
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: SettingsMaterialPreset.secondaryTextColor
                opacity: 0.9
                wrapMode: Text.WordWrap
            }
        }
        Loader {
            id: switchWidget
            objectName: "settingsSwitchIndicator"
            Layout.alignment: Qt.AlignVCenter
            Layout.fillWidth: false
            Layout.minimumWidth: implicitWidth
            Layout.preferredWidth: implicitWidth
            Layout.maximumWidth: implicitWidth
            sourceComponent: materialSwitch

            Component {
                id: materialSwitch
                StyledSwitch {
                    down: root.down
                    scale: 0.6
                    checkable: false
                    focusPolicy: Qt.NoFocus
                    checked: root.checked
                    onClicked: root.clicked()
                }
            }
        }
    }
}
