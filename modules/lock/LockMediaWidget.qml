pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Qt5Compat.GraphicalEffects as GE
import Quickshell
import Quickshell.Services.Mpris
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services

/**
 * Abyss lockscreen Now Playing card.
 * Stepped solid tonal surface with subtle cover-art dominant tint, crisp rounded artwork,
 * interactive wavy progress slider, tabular timestamps, and centered playback controls.
 */
Item {
    id: root
    implicitWidth: 380
    implicitHeight: hasPlayer ? card.implicitHeight : 0
    visible: hasPlayer

    required property MprisPlayer player
    property bool compact: false
    property bool drawerVisible: true
    readonly property bool hasPlayer: player !== null && Boolean(player.trackTitle)
    readonly property bool isMpdPlayer: player !== null && player === MprisController.mpdPlayer
    readonly property real _rawEffectiveLength: MprisController.effectiveLengthForPlayer(root.player)
    readonly property real effectiveLength: StringUtils.validMediaDuration(root._rawEffectiveLength)
    readonly property real _rawEffectivePosition: MprisController.effectivePositionForPlayer(root.player, root.effectiveLength)
    readonly property real effectivePosition: StringUtils.boundedMediaPosition(
        root._rawEffectivePosition, root.effectiveLength)
    readonly property bool seeking: Boolean(seekLoader.item?.pressed ?? false)
    readonly property real effectiveDisplayedPosition: root.seeking
        ? Math.max(0, Math.min(root.effectiveLength, (seekLoader.item?.value ?? 0) * root.effectiveLength))
        : root.effectivePosition
    readonly property bool presentationActive: GlobalStates.screenLocked
        && root.visible
        && root.drawerVisible
        && (root.QsWindow.window?.visible ?? false)
    readonly property bool downloaded: MediaArtwork.ready
    readonly property string displayedArtFilePath: MediaArtwork.displaySource

    function checkAndDownloadArt(): void {
        MediaArtwork.refresh()
    }

    onVisibleChanged: {
        if (visible && hasPlayer)
            checkAndDownloadArt()
    }

    ColorQuantizer {
        id: colorQuantizer
        source: root.displayedArtFilePath
        depth: 0
        rescaleSize: 1
    }

    readonly property color _baseCanvas: Appearance.colors.colLayer0Base
    readonly property bool _isLightSurface: Qt.color(root._baseCanvas).hslLightness > 0.52
    readonly property int _stepDir: root._isLightSurface
        ? (Qt.color(root._baseCanvas).hslLightness > 0.86 ? -1 : 1)
        : 1
    readonly property color artAccent: colorQuantizer?.colors?.[0] ?? Appearance.colors.colPrimary
    readonly property color _baseCardSurface: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.032, 1.06)
    readonly property color _tintedSurface: ColorUtils.mix(
        root._baseCardSurface,
        root.artAccent,
        0.91
    )
    readonly property color _cardFill: root._tintedSurface
    readonly property color _controlSurface: ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.036, 1.05)
    readonly property color _controlHover: ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.068, 1.08)
    readonly property color _controlActive: ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.098, 1.10)
    readonly property color _playBg: root.player?.isPlaying
        ? ColorUtils.ensureContrastSurface(Appearance.colors.colPrimary, !root._isLightSurface, 5.15)
        : ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.065, 1.12)
    readonly property color _playBgHover: root.player?.isPlaying
        ? ColorUtils.tonalStep(root._playBg, root._isLightSurface ? -0.04 : 0.04, 1.04)
        : ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.095, 1.14)
    readonly property color _playInk: root.player?.isPlaying
        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, root._playBg, 5.1)
        : ColorUtils.ensureReadable(Appearance.colors.colOnSurface, root._playBg, 5.1)
    readonly property color _primaryText: ColorUtils.ensureReadable(Appearance.colors.colOnSurface, root._tintedSurface, 5.2)
    readonly property color _secondaryText: ColorUtils.ensureReadable(Appearance.colors.colOnSurfaceVariant, root._tintedSurface, 4.5)

    component TransportControls: Row {
        id: transportRow
        property bool compact: false
        spacing: transportRow.compact ? 5 : 10

        RippleButton {
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: transportRow.compact ? 28 : 32
            implicitHeight: transportRow.compact ? 28 : 32
            enabled: MprisController.canGoPrevious
            opacity: enabled ? 1.0 : 0.4
            buttonRadius: Appearance.rounding.full
            colBackground: root._controlSurface
            colBackgroundHover: root._controlHover
            colRipple: root._controlActive
            onClicked: MprisController.previous()

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "skip_previous"
                    iconSize: transportRow.compact ? 16 : 19
                    fill: 1
                    color: root._primaryText
                }
            }
        }

        RippleButton {
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: transportRow.compact ? 36 : 44
            implicitHeight: transportRow.compact ? 28 : 34
            buttonRadius: (root.player?.isPlaying ?? false)
                ? (transportRow.compact ? 9 : 11)
                : (transportRow.compact ? 14 : 17)
            colBackground: root._playBg
            colBackgroundHover: root._playBgHover
            colRipple: Appearance.colors.colPrimaryActive
            onClicked: MprisController.togglePlaying()

            Behavior on buttonRadius {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
            }

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: (root.player?.isPlaying ?? false) ? "pause" : "play_arrow"
                    iconSize: transportRow.compact ? 18 : 21
                    fill: 1
                    color: root._playInk
                }
            }
        }

        RippleButton {
            anchors.verticalCenter: parent.verticalCenter
            implicitWidth: transportRow.compact ? 28 : 32
            implicitHeight: transportRow.compact ? 28 : 32
            enabled: MprisController.canGoNext
            opacity: enabled ? 1.0 : 0.4
            buttonRadius: Appearance.rounding.full
            colBackground: root._controlSurface
            colBackgroundHover: root._controlHover
            colRipple: root._controlActive
            onClicked: MprisController.next()

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "skip_next"
                    iconSize: transportRow.compact ? 16 : 19
                    fill: 1
                    color: root._primaryText
                }
            }
        }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        implicitHeight: root.compact
            ? Math.max(82, mediaContentCol.implicitHeight + 20)
            : Math.max(122, mediaContentCol.implicitHeight + 24)
        radius: root.compact ? 14 : 18
        color: root._cardFill
        border.width: 0
        clip: true

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }

        // Absorb stray clicks on artwork or card padding so they don't dismiss ambient view
        MouseArea {
            anchors.fill: parent
            onClicked: mouse => mouse.accepted = true
        }

        ColumnLayout {
            id: mediaContentCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: root.compact ? 10 : 12
            }
            spacing: root.compact ? 6 : 9

            // Top row: crisp rounded album artwork + full-width track title & artist (+ compact controls)
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: root.compact ? 8 : 10

                Rectangle {
                    id: coverArtContainer
                    Layout.preferredWidth: root.compact ? 40 : 56
                    Layout.preferredHeight: root.compact ? 40 : 56
                    Layout.alignment: Qt.AlignVCenter
                    radius: root.compact ? 10 : 12
                    color: root._controlSurface
                    border.width: 0
                    clip: true

                    Image {
                        id: coverArt
                        anchors.fill: parent
                        source: root.displayedArtFilePath
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                        cache: false
                        sourceSize: Qt.size(128, 128)
                        visible: status === Image.Ready && root.displayedArtFilePath.length > 0

                        layer.enabled: root.visible && coverArt.visible && Appearance.effectsEnabled
                        layer.effect: GE.OpacityMask {
                            maskSource: Rectangle {
                                width: coverArtContainer.width
                                height: coverArtContainer.height
                                radius: coverArtContainer.radius
                            }
                        }
                    }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        visible: !coverArt.visible
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: "music_note"
                        iconSize: root.compact ? 19 : 24
                        color: root._secondaryText
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    spacing: root.compact ? 1 : 2

                    RowLayout {
                        visible: !root.compact
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            width: 6
                            height: 6
                            radius: 3
                            color: (root.player?.isPlaying ?? false)
                                ? Appearance.colors.colPrimary
                                : root._secondaryText
                            opacity: (root.player?.isPlaying ?? false) ? 0.95 : 0.45
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: (root.player?.isPlaying ?? false)
                                ? Translation.tr("Now playing")
                                : Translation.tr("Paused")
                            font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                            font.weight: Font.Bold
                            font.letterSpacing: 0.9
                            font.capitalization: Font.AllUppercase
                            color: root._secondaryText
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: StringUtils.cleanMusicTitle(root.player?.trackTitle) || "—"
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.DemiBold
                        color: root._primaryText
                        elide: Text.ElideRight
                        maximumLineCount: 1
                        animateChange: true
                        animationDistanceX: 5
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: text.length > 0
                        text: root.player?.trackArtist ?? ""
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: root._secondaryText
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }
                }

                TransportControls {
                    visible: root.compact
                    compact: true
                    Layout.alignment: Qt.AlignVCenter
                }
            }

            // Middle: Wavy progress slider + tabular timestamps
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 2

                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: root.compact ? 7 : 0

                    StyledText {
                        visible: root.compact
                        Layout.alignment: Qt.AlignVCenter
                        text: StringUtils.friendlyTimeForSeconds(root.effectiveDisplayedPosition)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.family: Appearance.font.family.numbers
                        font.variableAxes: Appearance.font.variableAxes.numbers
                        color: root._secondaryText
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        implicitHeight: root.compact ? 18 : 20

                        Loader {
                            id: seekLoader
                            anchors.fill: parent
                            active: root.player?.canSeek ?? false
                            sourceComponent: StyledSlider {
                                configuration: StyledSlider.Configuration.Wavy
                                wavy: root.player?.isPlaying ?? false
                                animateWave: root.presentationActive && (root.player?.isPlaying ?? false)
                                topPadding: 0
                                bottomPadding: 0
                                highlightColor: Appearance.colors.colPrimary
                                trackColor: ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.08, 1.06)
                                handleColor: Appearance.colors.colPrimary
                                liveValue: root.effectiveLength > 0 ? root.effectivePosition / root.effectiveLength : 0
                                tooltipContent: StringUtils.friendlyTimeForSeconds(value * root.effectiveLength)
                                onSeekCommitted: val => {
                                    const target = val * root.effectiveLength
                                    if (root.isMpdPlayer)
                                        LocalMusic.seek(target)
                                    else if (root.player)
                                        root.player.position = target
                                }
                                scrollable: true
                            }
                        }

                        Loader {
                            anchors.fill: parent
                            active: !(root.player?.canSeek ?? false)
                            sourceComponent: StyledProgressBar {
                                wavy: root.player?.isPlaying ?? false
                                animateWave: root.presentationActive && (root.player?.isPlaying ?? false)
                                highlightColor: Appearance.colors.colPrimary
                                trackColor: ColorUtils.tonalStep(root._tintedSurface, root._stepDir * 0.08, 1.06)
                                value: root.effectiveLength > 0 ? root.effectivePosition / root.effectiveLength : 0
                            }
                        }
                    }

                    StyledText {
                        visible: root.compact
                        Layout.alignment: Qt.AlignVCenter
                        text: StringUtils.friendlyTimeForSeconds(root.effectiveLength)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.family: Appearance.font.family.numbers
                        font.variableAxes: Appearance.font.variableAxes.numbers
                        color: root._secondaryText
                    }
                }

                RowLayout {
                    visible: !root.compact
                    Layout.fillWidth: true
                    spacing: 4

                    StyledText {
                        text: StringUtils.friendlyTimeForSeconds(root.effectiveDisplayedPosition)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.family: Appearance.font.family.numbers
                        font.variableAxes: Appearance.font.variableAxes.numbers
                        color: root._secondaryText
                    }

                    Item { Layout.fillWidth: true }

                    StyledText {
                        text: StringUtils.friendlyTimeForSeconds(root.effectiveLength)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.family: Appearance.font.family.numbers
                        font.variableAxes: Appearance.font.variableAxes.numbers
                        color: root._secondaryText
                    }
                }
            }

            // Bottom: Centered tactile playback bar (full card mode)
            TransportControls {
                visible: !root.compact
                compact: false
                Layout.alignment: Qt.AlignHCenter
            }
        }
    }

    Timer {
        running: root.presentationActive
            && root.player?.playbackState === MprisPlaybackState.Playing
        interval: 1000
        repeat: true
        triggeredOnStart: true
        onTriggered: root.player?.positionChanged()
    }
}
