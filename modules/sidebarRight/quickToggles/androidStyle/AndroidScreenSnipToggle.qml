import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.services
import QtQuick
import Quickshell

AndroidQuickToggleButton {
    id: root

    name: Translation.tr("Screen snip")
    statusText: ""
    accessibilityCheckable: false
    toggled: false
    buttonIcon: "screenshot_region"

    mainAction: () => {
        GlobalStates.regionSelectorPreparing = true;
        GlobalStates.sidebarRightOpen = false;
        delayedActionTimer.start()
    }
    Timer {
        id: delayedActionTimer
        interval: 300
        repeat: false
        onTriggered: {
            Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "region", "screenshot"])
            Qt.callLater(() => { GlobalStates.regionSelectorPreparing = false; })
        }
    }

    StyledToolTip {
        text: Translation.tr("Screen snip")
    }
}
