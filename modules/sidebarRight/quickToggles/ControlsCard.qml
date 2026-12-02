pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services

Item {
    id: root
    implicitHeight: row.implicitHeight

    readonly property bool _showDarkMode: Config.options?.sidebar?.widgets?.controlsCard?.showDarkMode ?? true
    readonly property bool _showDnd: Config.options?.sidebar?.widgets?.controlsCard?.showDnd ?? true
    readonly property bool _showNightLight: Config.options?.sidebar?.widgets?.controlsCard?.showNightLight ?? true
    readonly property bool _showGameMode: Config.options?.sidebar?.widgets?.controlsCard?.showGameMode ?? true
    readonly property bool _showNetwork: Config.options?.sidebar?.widgets?.controlsCard?.showNetwork ?? true
    readonly property bool _showBluetooth: Config.options?.sidebar?.widgets?.controlsCard?.showBluetooth ?? true
    readonly property bool _showSettings: Config.options?.sidebar?.widgets?.controlsCard?.showSettings ?? true
    readonly property bool _showLock: Config.options?.sidebar?.widgets?.controlsCard?.showLock ?? true
    readonly property int _toggleCount: (_showDarkMode ? 1 : 0) + (_showDnd ? 1 : 0) + (_showNightLight ? 1 : 0) + (_showGameMode ? 1 : 0)
    readonly property int _actionCount: (_showNetwork ? 1 : 0) + (_showBluetooth ? 1 : 0) + (_showSettings ? 1 : 0) + (_showLock ? 1 : 0)
    readonly property int _visibleCount: Math.max(1, _toggleCount + _actionCount)
    readonly property bool _hasDivider: _toggleCount > 0 && _actionCount > 0
    readonly property int _sideMargin: (width > 0 && width < 360) ? 2 : 12
    readonly property int _dividerMargin: (width > 0 && width < 360) ? 4 : 8
    readonly property int _dividerSpan: _hasDivider ? (1 + _dividerMargin * 2) : 0
    readonly property int _btnSize: width > 0
        ? Math.max(24, Math.min(40, Math.floor(Math.max(0, width - _sideMargin * 2 - _dividerSpan) / _visibleCount)))
        : 40
    readonly property int _toggleIconSize: Math.min(22, Math.max(16, Math.round(_btnSize * 0.56)))
    readonly property int _actionIconSize: Math.min(20, Math.max(15, Math.round(_btnSize * 0.50)))

    function toggleDark(): void {
        Appearance.toggleDarkMode()
    }

    function openSettings(): void {
        Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "settings"])
    }

    RowLayout {
        id: row
        anchors.fill: parent
        anchors.leftMargin: root._sideMargin
        anchors.rightMargin: root._sideMargin
        spacing: 0

        Item { Layout.fillWidth: true }

        // Toggles
        Toggle {
            btnIcon: "dark_mode"
            tip: Translation.tr("Dark mode")
            active: Appearance.m3colors?.darkmode ?? false
            onClicked: root.toggleDark()
            visible: root._showDarkMode
        }
        Toggle {
            btnIcon: "do_not_disturb_on"
            tip: Translation.tr("Do not disturb")
            active: Notifications.silent ?? false
            onClicked: Notifications.toggleSilent()
            visible: root._showDnd
        }
        Toggle {
            btnIcon: "nightlight"
            tip: Translation.tr("Night light")
            active: Hyprsunset.active ?? false
            onClicked: Hyprsunset.toggle()
            visible: root._showNightLight
        }
        Toggle {
            btnIcon: "sports_esports"
            tip: GameMode.active ? Translation.tr("Game mode (active)") : Translation.tr("Game mode")
            active: GameMode.active ?? false
            onClicked: GameMode.toggle()
            visible: root._showGameMode
        }

        Rectangle {
            visible: root._hasDivider
            width: 1
            height: Math.min(24, Math.max(16, Math.round(root._btnSize * 0.6)))
            radius: 0.5
            color: Appearance.zzzEverywhere ? Appearance.zzz.hairline
                : Appearance.angelEverywhere ? Appearance.angel.colBorderSubtle
                : Appearance.alisEverywhere ? Appearance.alis.colBorderSubtle
                : Appearance.colors.colOutlineVariant
            Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
            opacity: 0.5
            Layout.leftMargin: root._dividerMargin
            Layout.rightMargin: root._dividerMargin
        }

        // Actions
        Action { btnIcon: "wifi"; tip: Translation.tr("Network"); onClicked: function() { GlobalStates.sidebarLeftOpen = false; GlobalStates.requestWifiDialog = true }; visible: root._showNetwork }
        Action { btnIcon: "bluetooth"; tip: Translation.tr("Bluetooth"); onClicked: function() { GlobalStates.sidebarLeftOpen = false; GlobalStates.requestBluetoothDialog = true }; visible: root._showBluetooth }
        Action { btnIcon: "settings"; tip: Translation.tr("Settings"); onClicked: root.openSettings(); visible: root._showSettings }
        Action { btnIcon: "lock"; tip: Translation.tr("Lock"); onClicked: Session.lock(); visible: root._showLock }

        Item { Layout.fillWidth: true }
    }

    component Toggle: RippleButton {
        property string btnIcon
        property string tip
        property bool active: false

        implicitWidth: root._btnSize
        implicitHeight: root._btnSize
        Layout.preferredWidth: root._btnSize
        Layout.preferredHeight: root._btnSize
        buttonRadius: Appearance.angelEverywhere ? Appearance.angel.roundingSmall
            : Appearance.alisEverywhere ? Appearance.alis.roundingSmall : Appearance.rounding.full
        colBackground: "transparent"
        colBackgroundHover: Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
            : Appearance.alisEverywhere ? Appearance.alis.colLayer1Hover
            : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceHover
            : Appearance.colors.colLayer1Hover
        colRipple: Appearance.angelEverywhere ? Appearance.angel.colGlassCardActive
            : Appearance.alisEverywhere ? Appearance.alis.colLayer1Active
            : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceActive
            : Appearance.colors.colLayer1Active

        Behavior on colBackground {
            enabled: Appearance.animationsEnabled
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        contentItem: Item {
            MaterialSymbol {
                anchors.centerIn: parent
                text: btnIcon
                iconSize: root._toggleIconSize
                fill: active ? 1 : 0
                animateFill: true
                color: active
                    ? (Appearance.zzzEverywhere ? Appearance.zzz.accent
                        : Appearance.angelEverywhere ? Appearance.angel.colPrimary
                        : Appearance.alisEverywhere ? Appearance.alis.colPrimary
                        : Appearance.auroraEverywhere ? Appearance.colors.colPrimary
                        : Appearance.colors.colPrimary)
                    : (Appearance.zzzEverywhere ? Appearance.zzz.inkMuted
                        : Appearance.angelEverywhere ? Appearance.angel.colText
                        : Appearance.alisEverywhere ? Appearance.alis.colText
                        : Appearance.auroraEverywhere ? Appearance.colors.colOnSurface
                        : Appearance.colors.colOnLayer0)
                Behavior on fill { enabled: Appearance.animationsEnabled; NumberAnimation { duration: Appearance.animation.elementMoveFast.duration } }
                Behavior on color { enabled: Appearance.animationsEnabled; animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
            }
        }

        StyledToolTip { text: tip }
    }

    component Action: RippleButton {
        property string btnIcon
        property string tip

        implicitWidth: root._btnSize
        implicitHeight: root._btnSize
        Layout.preferredWidth: root._btnSize
        Layout.preferredHeight: root._btnSize
        buttonRadius: Appearance.angelEverywhere ? Appearance.angel.roundingSmall
            : Appearance.alisEverywhere ? Appearance.alis.roundingSmall : Appearance.rounding.full
        colBackground: "transparent"
        colBackgroundHover: Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
            : Appearance.alisEverywhere ? Appearance.alis.colLayer1Hover
            : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceHover : Appearance.colors.colLayer1Hover
        colRipple: Appearance.angelEverywhere ? Appearance.angel.colGlassCardActive
            : Appearance.alisEverywhere ? Appearance.alis.colLayer1Active
            : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceActive : Appearance.colors.colLayer1Active

        contentItem: Item {
            MaterialSymbol {
                anchors.centerIn: parent
                text: btnIcon
                iconSize: root._actionIconSize
                color: Appearance.zzzEverywhere ? Appearance.zzz.inkMuted : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary : Appearance.colors.colSubtext
                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }
        }

        StyledToolTip { text: tip }
    }
}
