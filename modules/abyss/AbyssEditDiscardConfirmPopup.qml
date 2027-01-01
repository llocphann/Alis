pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.bar
import qs.modules.abyss.looks

FocusScope {
    id: root
    objectName: "abyssEditDiscardConfirmPopup"

    property bool open: false
    property string selectedChoice: "no"
    property Item externalBackdropTex: null
    property bool externalBackdropReady: false
    property string wallpaperPath: ""
    property string wallpaperUrl: ""

    readonly property bool fadeOnly: Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
    readonly property bool hardwareEffectsReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
    readonly property bool liquidMorphAllowed: !root.fadeOnly
        && Appearance.animationsEnabled
        && AbyssStyle.motionEnabled
        && root.hardwareEffectsReady
    property real morphProgress: root.open ? 1.0 : 0.0
    Behavior on morphProgress {
        enabled: Appearance.animationsEnabled
        NumberAnimation {
            duration: root.fadeOnly ? 140 : (root.open ? 340 : 250)
            easing.type: root.fadeOnly ? Easing.OutCubic : Easing.InOutCubic
        }
    }
    readonly property bool liquidMorphActive: root.liquidMorphAllowed
        && root.morphProgress > 0.001
        && root.morphProgress < 0.999
    readonly property bool settled: !root.liquidMorphActive

    readonly property string resolvedWallpaperPath: root.wallpaperPath.length > 0
        ? root.wallpaperPath
        : WallpaperListener.wallpaperPathForScreen(root.Window.window?.screen ?? root.QsWindow?.window?.screen ?? null)
    readonly property string resolvedWallpaperUrl: root.wallpaperUrl.length > 0
        ? root.wallpaperUrl
        : WallpaperListener.wallpaperUrlForScreen(root.Window.window?.screen ?? root.QsWindow?.window?.screen ?? null)
    readonly property bool frostedBackdropWanted: AbyssStyle.islandPopupBlurPolicyAllowed
        && AbyssStyle.contentOpacity > 0.001
        && AbyssStyle.contentBlurRadius > 0
        && Appearance.effectsEnabled
        && AbyssStyle.quality !== "performance"
        && !Boolean(Appearance.gameModeMinimal)
        && root.resolvedWallpaperUrl.length > 0

    signal confirmedDiscard()
    signal cancelled()

    visible: root.open || root.morphProgress > 0.001
    enabled: root.open
    focus: root.open

    function formatMnemonic(label: string): string {
        const s = String(label ?? "")
        if (s.length === 0)
            return ""
        const escapeHtml = ch => ch
            .replace(/&/g, "&amp;")
            .replace(/</g, "&lt;")
            .replace(/>/g, "&gt;")
        return "<u>" + escapeHtml(s.slice(0, 1)) + "</u>" + escapeHtml(s.slice(1))
    }

    function chooseYes(): void {
        if (!root.open)
            return
        root.confirmedDiscard()
    }

    function chooseNo(): void {
        if (!root.open)
            return
        root.cancelled()
    }

    function focusDialog(): void {
        if (root.open)
            root.forceActiveFocus()
    }

    onOpenChanged: {
        if (root.open) {
            root.selectedChoice = "no"
            root.forceActiveFocus()
            Qt.callLater(() => {
                if (root.open)
                    root.forceActiveFocus()
            })
        }
    }

    function handleKeyEvent(event): bool {
        if (!root.open || !event)
            return false
        if (event.isAutoRepeat) {
            event.accepted = true
            return true
        }
        const noAccel = !(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
        const txt = String(event.text ?? "").toLowerCase()
        if (noAccel && (event.key === Qt.Key_Y || txt === "y")) {
            root.chooseYes()
            event.accepted = true
            return true
        }
        if (noAccel && (event.key === Qt.Key_N || txt === "n")) {
            root.chooseNo()
            event.accepted = true
            return true
        }
        if (noAccel && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space)) {
            if (root.selectedChoice === "yes")
                root.chooseYes()
            else
                root.chooseNo()
            event.accepted = true
            return true
        }
        if (noAccel && event.key === Qt.Key_Escape) {
            root.chooseNo()
            event.accepted = true
            return true
        }
        if (noAccel && event.key === Qt.Key_Left) {
            root.selectedChoice = "yes"
            event.accepted = true
            return true
        }
        if (noAccel && event.key === Qt.Key_Right) {
            root.selectedChoice = "no"
            event.accepted = true
            return true
        }
        if (noAccel && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) {
            root.selectedChoice = root.selectedChoice === "no" ? "yes" : "no"
            event.accepted = true
            return true
        }
        return false
    }

    Keys.onPressed: event => {
        root.handleKeyEvent(event)
    }

    Rectangle {
        id: scrim
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.34)
        opacity: Math.max(0, Math.min(1, root.morphProgress))

        MouseArea {
            anchors.fill: parent
            enabled: root.open
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onClicked: root.chooseNo()
        }
    }

    Item {
        id: card
        objectName: "editDiscardConfirmCard"
        anchors.centerIn: parent
        width: Math.max(220, Math.min(parent.width - 32, Math.round(336 * Appearance.fontSizeScale)))
        height: cardContent.implicitHeight + Math.round(36 * Appearance.fontSizeScale)
        opacity: (root.liquidMorphActive || !Appearance.animationsEnabled) ? 1.0 : root.morphProgress
        scale: (root.liquidMorphAllowed || root.fadeOnly || !Appearance.animationsEnabled || root.open) ? 1.0 : 0.96

        Behavior on scale {
            enabled: Appearance.animationsEnabled && !root.fadeOnly && !root.liquidMorphAllowed
            NumberAnimation {
                duration: 150
                easing.type: Easing.OutCubic
            }
        }

        AbyssDetachedIslandSurface {
            id: islandSurface
            objectName: "editDiscardConfirmIslandSurface"
            anchors.fill: parent
            shape: "pill"
            popupBlurPolicy: true
            cornerRadiusOverride: Math.round(22 * Appearance.fontSizeScale)
            revealProgress: root.morphProgress
            morphProgress: root.morphProgress
            screenX: card.x
            screenY: card.y
            screenWidth: Math.max(1, root.width)
            screenHeight: Math.max(1, root.height)
            externalBackdropTex: root.externalBackdropTex
            externalBackdropReady: root.externalBackdropReady
        }

        MouseArea {
            anchors.fill: parent
            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
            onClicked: event => event.accepted = true
        }

        ColumnLayout {
            id: cardContent
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Math.round(18 * Appearance.fontSizeScale)
            anchors.rightMargin: Math.round(18 * Appearance.fontSizeScale)
            spacing: Math.round(14 * Appearance.fontSizeScale)

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Math.round(12 * Appearance.fontSizeScale)

                Rectangle {
                    implicitWidth: Math.round(36 * Appearance.fontSizeScale)
                    implicitHeight: implicitWidth
                    radius: implicitWidth * 0.5
                    color: Qt.alpha(Appearance.colors.colError, 0.14)
                    Layout.alignment: Qt.AlignTop

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "warning"
                        iconSize: Math.round(20 * Appearance.fontSizeScale)
                        color: Appearance.colors.colError
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 3

                    StyledText {
                        objectName: "editDiscardConfirmTitle"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: Translation.tr("Discard unsaved changes?")
                        font.pixelSize: Appearance.font.pixelSize.normal
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnLayer1
                        wrapMode: Text.Wrap
                    }

                    StyledText {
                        objectName: "editDiscardConfirmSubtitle"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: Translation.tr("Exit Edit Desktop without saving?")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.Wrap
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: Math.round(8 * Appearance.fontSizeScale)

                RippleButton {
                    id: yesButton
                    objectName: "editDiscardConfirmYesButton"
                    focusPolicy: Qt.NoFocus
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: Math.round(36 * Appearance.fontSizeScale)
                    buttonRadius: Appearance.rounding.full
                    toggled: root.selectedChoice === "yes"
                    colBackground: Appearance.colors.colLayer2Base
                    colBackgroundHover: Appearance.colors.colErrorContainerHover
                    colBackgroundToggled: Appearance.colors.colError
                    colBackgroundToggledHover: Appearance.colors.colErrorHover
                    onClicked: root.chooseYes()

                    contentItem: Item {
                        StyledText {
                            objectName: "editDiscardConfirmYesLabel"
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            textFormat: Text.StyledText
                            text: root.formatMnemonic(Translation.tr("Yes"))
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: yesButton.toggled ? Font.Bold : Font.DemiBold
                            color: yesButton.toggled
                                ? Appearance.colors.colOnError
                                : (yesButton.buttonHovered
                                    ? Appearance.colors.colOnErrorContainer
                                    : Appearance.colors.colOnLayer2)
                        }
                    }
                }

                RippleButton {
                    id: noButton
                    objectName: "editDiscardConfirmNoButton"
                    focusPolicy: Qt.NoFocus
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: Math.round(36 * Appearance.fontSizeScale)
                    buttonRadius: Appearance.rounding.full
                    toggled: root.selectedChoice === "no"
                    colBackground: Appearance.colors.colLayer2Base
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    onClicked: root.chooseNo()

                    Rectangle {
                        anchors.fill: parent
                        radius: noButton.buttonRadius
                        color: "transparent"
                        visible: noButton.toggled
                        border.width: 1.5
                        border.color: Appearance.colors.colPrimary
                    }

                    contentItem: Item {
                        StyledText {
                            objectName: "editDiscardConfirmNoLabel"
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            textFormat: Text.StyledText
                            text: root.formatMnemonic(Translation.tr("No"))
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: noButton.toggled ? Font.Bold : Font.DemiBold
                            color: noButton.toggled
                                ? Appearance.colors.colOnPrimaryContainer
                                : Appearance.colors.colOnLayer2
                        }
                    }
                }
            }
        }
    }

    Loader {
        id: liquidMorphLoader
        objectName: "editDiscardConfirmLiquidMorphLoader"
        anchors.fill: parent
        z: 5
        active: root.liquidMorphAllowed && root.hardwareEffectsReady
        asynchronous: false
        sourceComponent: Component {
            AbyssFloatingLiquidPopup {
                objectName: "editDiscardConfirmLiquidMorph"
                anchors.fill: parent
                active: root.liquidMorphActive
                morphMode: 1
                contentItem: card
                edge: "bottom"
                cardRect: Qt.rect(card.x, card.y, Math.max(1, card.width), Math.max(1, card.height))
                contentRect: Qt.rect(card.x, card.y, Math.max(1, card.width), Math.max(1, card.height))
                hostWidth: root.width
                hostHeight: root.height
                progress: root.morphProgress
                closing: !root.open
                cardRadius: islandSurface.radius
                wallpaperPath: root.resolvedWallpaperPath
                wallpaperUrl: root.resolvedWallpaperUrl
                preloadBackdrop: false
                externalBackdropTex: root.externalBackdropTex
                externalBackdropReady: root.externalBackdropReady
                frostedAllowed: AbyssStyle.islandPopupBlurPolicyAllowed
            }
        }
    }
}
