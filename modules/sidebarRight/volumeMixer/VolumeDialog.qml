pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Quickshell

WindowDialog {
    id: root
    property bool isSink: true
    property var screen: root.QsWindow.window?.screen

    readonly property color _colBase: root.effectiveEmbedded
        ? Appearance.colors.colLayer0Base
        : Appearance.colors.colSurfaceContainerHigh
    readonly property real _tonalDir: _colBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _colTier1: ColorUtils.tonalStep(_colBase, _tonalDir * 0.022, 1.04)
    readonly property color _colTier2: ColorUtils.tonalStep(_colBase, _tonalDir * 0.044, 1.07)
    readonly property color _colTier2Hover: ColorUtils.tonalStep(_colBase, _tonalDir * 0.066, 1.08)

    readonly property bool _muted: root.isSink
        ? Boolean(Audio.sink?.audio?.muted ?? false)
        : Boolean(Audio.micMuted)
    readonly property real _maxDialogHeight: Math.max(320,
        Math.min(540, Math.round((root.screen?.height ?? 1080) * 0.66)))
    readonly property real _modalPad: root.effectiveEmbedded ? 0 : 48
    readonly property real _desiredHeight: dialogHeader.implicitHeight + contentSpacing
        + volumeContent.preferredContentHeight + _modalPad

    contentSpacing: 10
    backgroundWidth: 380
    backgroundHeight: Math.max(290, Math.min(_maxDialogHeight, Math.ceil(_desiredHeight)))

    // ── Compact Header ──
    RowLayout {
        id: dialogHeader
        objectName: "volumeDialogHeader"
        Layout.fillWidth: true
        spacing: 8

        Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: root._muted
                ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                : Appearance.colors.colPrimaryContainer

            MaterialSymbol {
                anchors.centerIn: parent
                text: root.isSink
                    ? (root._muted ? "volume_off" : "volume_up")
                    : (root._muted ? "mic_off" : "mic")
                iconSize: 16
                color: root._muted
                    ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                    : Appearance.colors.colOnPrimaryContainer
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.isSink ? Translation.tr("Audio output") : Translation.tr("Audio input")
            font.pixelSize: Appearance.font.pixelSize.normal
            font.weight: Font.DemiBold
            color: Appearance.colors.colOnLayer0
            elide: Text.ElideRight
        }

        RippleButton {
            implicitWidth: 28
            implicitHeight: 28
            buttonRadius: 14
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: Translation.tr("Details")
            onClicked: {
                AppLauncher.launch("volumeMixer")
                GlobalStates.sidebarRightOpen = false
            }

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "tune"
                    iconSize: 16
                    color: Appearance.colors.colSubtext
                }
            }
            StyledToolTip { text: Translation.tr("Volume mixer details") }
        }
    }

    VolumeDialogContent {
        id: volumeContent
        Layout.fillWidth: true
        Layout.fillHeight: true
        isSink: root.isSink
        dialogShown: root.show
        colTier1: root._colTier1
        colTier2: root._colTier2
        colTier2Hover: root._colTier2Hover
    }
}
