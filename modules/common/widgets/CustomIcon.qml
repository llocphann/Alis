import QtQuick
import Quickshell
import Quickshell.Widgets
import Qt5Compat.GraphicalEffects

Item {
    id: root
    
    property bool colorize: false
    property color color
    property string source: ""
    property string iconFolder: Qt.resolvedUrl(Quickshell.shellPath("assets/icons"))  // The folder to check first
    width: 30
    height: 30
    
    IconImage {
        id: iconImage
        anchors.fill: parent
        visible: !colorOverlayLoader.active || colorOverlayLoader.status !== Loader.Ready || Quickshell.env("QT_QUICK_BACKEND") === "software"
        source: {
            // Empty source would resolve to the bare icons folder and spam
            // "Cannot open" warnings — render nothing instead.
            if (!root.source || root.source.length === 0)
                return ""
            const fullPathWhenSourceIsIconName = iconFolder + "/" + root.source;
            if (iconFolder && fullPathWhenSourceIsIconName) {
                return fullPathWhenSourceIsIconName
            }
            return root.source
        }
        implicitSize: Math.max(1, Math.min(128, Math.round(root.height)))
    }

    Loader {
        id: colorOverlayLoader
        active: root.colorize && root.source.length > 0
        anchors.fill: iconImage
        sourceComponent: ColorOverlay {
            source: iconImage
            color: root.color
        }
    }
}
