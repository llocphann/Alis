pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.Pipewire

Rectangle {
    id: root
    required property PwNode node
    property color surfaceColor: Appearance.colors.colLayer2
    property color surfaceHoverColor: Appearance.colors.colLayer2Hover

    PwObjectTracker {
        objects: [root.node]
    }

    readonly property bool streamMuted: Boolean(root.node?.audio?.muted ?? false)
    readonly property real streamVolume: Number(root.node?.audio?.volume ?? 0)
    readonly property bool sliderInteracting: slider.pressed

    implicitHeight: entryCol.implicitHeight + 16
    radius: 11
    color: root.surfaceColor

    ColumnLayout {
        id: entryCol
        anchors {
            fill: parent
            margins: 8
        }
        spacing: 4

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            Image {
                property real size: 22
                Layout.preferredWidth: size
                Layout.preferredHeight: size
                Layout.alignment: Qt.AlignVCenter
                visible: source != ""
                sourceSize.width: size
                sourceSize.height: size
                source: root.node ? Quickshell.iconPath(MprisController.streamIconName(root.node), "image-missing") : ""
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                color: root.streamMuted ? Appearance.colors.colSubtext : Appearance.colors.colOnLayer0
                elide: Text.ElideRight
                text: {
                    if (!root.node)
                        return ""
                    const app = MprisController.streamDisplayName(root.node)
                    const media = root.node.properties?.["media.name"]
                    return (media !== undefined && String(media).length > 0 && String(media) !== app)
                        ? `${app} · ${media}`
                        : app
                }
            }

            StyledText {
                text: root.streamMuted
                    ? Translation.tr("Muted")
                    : `${Math.round(slider.value * 100)}%`
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.Medium
                font.family: Appearance.font.family.numbers
                font.features: ({ "tnum": 1 })
                color: root.streamMuted
                    ? (Appearance.colors.colError ?? Appearance.colors.colSubtext)
                    : Appearance.colors.colSubtext
            }

            RippleButton {
                implicitWidth: 24
                implicitHeight: 24
                buttonRadius: 12
                enabled: !!root.node?.audio
                colBackground: root.streamMuted
                    ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                    : "transparent"
                colBackgroundHover: root.streamMuted
                    ? (Appearance.colors.colErrorContainerHover ?? Appearance.colors.colSecondaryContainerHover)
                    : root.surfaceHoverColor
                colRipple: Appearance.colors.colLayer2Active
                Accessible.name: root.streamMuted ? Translation.tr("Unmute app") : Translation.tr("Mute app")
                onClicked: {
                    if (root.node === Audio.sink)
                        Audio.toggleMute()
                    else if (root.node === Audio.source)
                        Audio.toggleMicMute()
                    else if (root.node?.audio)
                        MprisController.setAppStreamMuted(root.node, !root.streamMuted)
                }

                contentItem: Item {
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: root.streamMuted ? "volume_off" : "volume_up"
                        iconSize: 15
                        color: root.streamMuted
                            ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                            : Appearance.colors.colSubtext
                    }
                }
            }
        }

        StyledSlider {
            id: slider
            Layout.fillWidth: true
            enableSettingsSearch: false
            configuration: StyledSlider.Configuration.S
            Accessible.name: root.node
                ? Translation.tr("Volume for %1").arg(MprisController.streamDisplayName(root.node))
                : Translation.tr("Volume")
            to: (root.node === Audio.sink) ? 1.5 : 1.0
            opacity: root.streamMuted ? 0.55 : 1.0
            tooltipContent: `${Math.round(value * 100)}%`

            Binding {
                target: slider
                property: "value"
                value: root.streamVolume
                when: !slider.pressed && !slider._userInteracting
            }
            onMoved: {
                if (root.node === Audio.sink) {
                    Audio.setSinkVolume(value)
                } else if (root.node === Audio.source) {
                    Audio.setSourceVolume(value)
                } else if (root.node?.audio) {
                    MprisController.setAppStreamVolume(root.node, value)
                }
            }
        }
    }
}
