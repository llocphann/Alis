pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common
import qs.modules.common.widgets

// No independent timer or minimum duration. The host reports whether the
// requested page is not yet Ready, even while the previous page remains onscreen.
// Replaces the retired floating gear indicator with the shared AlisLoadingScreen.
Item {
    id: root
    property bool loading: false
    property string title: ""
    property string icon: "tune"
    property int pageIndex: -1
    property string section: ""
    visible: root.loading

    AlisLoadingScreen {
        anchors.fill: parent
        loading: root.loading
        title: root.title
        icon: (root.icon.length > 0 && root.icon !== "settings") ? root.icon : "tune"
        skeletonKind: "settingsPage"
        settingsPageIndex: root.pageIndex
        settingsSection: root.section
        accentColor: SettingsMaterialPreset.accentColor
        fillSurface: false
    }
}
