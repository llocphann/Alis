import qs.services
import qs.modules.common
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Wayland
import Quickshell.Hyprland

Item {
    id: root
    property var moduleSettings: null
    readonly property HyprlandMonitor monitor: CompositorService.isHyprland ? Hyprland.monitorFor(root.QsWindow.window?.screen) : null
    readonly property Toplevel activeWindow: ToplevelManager.activeToplevel

    property string activeWindowAddress: CompositorService.isHyprland ? `0x${activeWindow?.HyprlandToplevel?.address}` : ""
    property bool focusingThisMonitor: CompositorService.isHyprland ? (HyprlandData.activeWorkspace?.monitor == monitor?.name) : true
    property var biggestWindow: CompositorService.isHyprland ? HyprlandData.biggestWindowForWorkspace(HyprlandData.monitors[root.monitor?.id]?.activeWorkspace?.id) : null

    // Ventana activa según Niri (focus global)
    readonly property var niriFocusedWindow: CompositorService.isNiri
        ? (NiriService?.activeWindow ?? null)
        : null

    function shortenText(str, maxLen) {
        if (!str)
            return ""
        const s = str.toString()
        if (s.length <= maxLen)
            return s
        return s.slice(0, maxLen - 3) + "..."
    }

    property string displayAppName: {
        if (CompositorService.isNiri) {
            const w = niriFocusedWindow
            if (w) {
                const base = w.app_id || w.appId || Translation.tr("Desktop")
                return shortenText(base, 40)
            }
            return Translation.tr("Desktop")
        }

        if (root.focusingThisMonitor && root.activeWindow?.activated && root.biggestWindow) {
            return shortenText(root.activeWindow?.appId || "", 40)
        }

        const fallback = (root.biggestWindow?.class) ?? Translation.tr("Desktop")
        return shortenText(fallback, 40)
    }

    property string displayTitle: {
        if (CompositorService.isNiri) {
            const w = niriFocusedWindow
            if (w && w.title) {
                return shortenText(w.title, 80)
            }
            const wsNum = NiriService.getCurrentWorkspaceNumber()
            return shortenText(`${Translation.tr("Workspace")} ${wsNum}`, 80)
        }

        if (root.focusingThisMonitor && root.activeWindow?.activated && root.biggestWindow) {
            return shortenText(root.activeWindow?.title || "", 80)
        }

        const fbTitle = (root.biggestWindow?.title) ?? `${Translation.tr("Workspace")} ${monitor?.activeWorkspace?.id ?? 1}`
        return shortenText(fbTitle, 80)
    }

    // Terminal spinners and browser progress titles can change many times per
    // second. Keep the app identity reactive, but only repaint the title after
    // a short quiet period so those updates do not continuously dirty the bar.
    property string stableDisplayTitle: displayTitle
    Component.onCompleted: stableDisplayTitle = displayTitle
    onDisplayTitleChanged: titleSettleTimer.restart()
    Timer {
        id: titleSettleTimer
        interval: 180
        repeat: false
        onTriggered: root.stableDisplayTitle = root.displayTitle
    }

    // Same persisted, bounded footprint policy as Bar Media: long active
    // titles must not grow the local Abyss Screen Edge indefinitely.
    // A setting supplies the maximum natural span (not a fixed blank width);
    // text remains elided inside the available space.
    readonly property real maxContentWidth: {
        const overrideW = root.moduleSettings?.width
        const hasOverride = overrideW !== undefined && overrideW !== null
            && typeof overrideW !== "boolean"
            && String(overrideW).trim() !== ""
            && Number.isFinite(Number(overrideW))
        const configured = hasOverride
            ? Number(overrideW)
            : Number(Config.options?.bar?.activeWindow?.width ?? 220)
        return Number.isFinite(configured)
            ? Math.max(120, Math.min(420, configured))
            : 220
    }

    // Intentionally NOT binding implicitWidth to colLayout.implicitWidth:
    // the bar wrapper assigns this item its width via Layout.fillWidth, and the
    // texts elide to fit. Binding to content width would let a long title push
    // the whole bar around on every title change.
    implicitWidth: 0
    clip: true
    property real contentRotation: 0
    readonly property bool verticalContent: Math.abs(root.contentRotation) === 90
    readonly property string rawActiveAppIdentity: {
        if (CompositorService.isNiri) {
            const w = niriFocusedWindow
            return w ? String(w.app_id || w.appId || "") : ""
        }
        if (root.focusingThisMonitor && root.activeWindow?.activated && root.biggestWindow) {
            return String(root.activeWindow?.appId || "")
        }
        return String(root.biggestWindow?.class ?? "")
    }
    readonly property bool hasActiveWindow: rawActiveAppIdentity.trim().length > 0
    readonly property string activeAppIconSource: hasActiveWindow
        ? AppSearch.getIconSource(rawActiveAppIdentity, "application-x-executable")
        : ""
    // Natural content width, exposed so a content-sized host (e.g. a centre
    // pill, which gives no fill slack) can grant a sensible, clamped width.
    readonly property real contentImplicitWidth: root.verticalContent
        ? Math.round(28 * Appearance.sizes.barModuleScale) + 6 * Appearance.sizes.barModuleScale
        : Math.max(
            appNameText.implicitWidth,
            titleText.visible ? titleText.implicitWidth : 0
        )

    readonly property bool showTitle: Config.options?.bar?.activeWindow?.showTitle ?? true

    property color titleColor: Appearance.colors.colOnLayer0
    property color appNameColor: Appearance.colors.colSubtext

    // Lock both rows to baselines derived from the configured UI font. Emoji,
    // Nerd Font symbols and other fallback glyphs may report taller bounds, but
    // they can no longer move either row or change the gap between them.
    readonly property real rowOverlap: root.showTitle ? 2 * Appearance.sizes.barModuleScale : 0
    readonly property real textBlockHeight: root.showTitle
        ? appNameMetrics.height + titleMetrics.height - root.rowOverlap
        : appNameMetrics.height
    readonly property real textBlockTop: Math.round((root.height - root.textBlockHeight) / 2)
    readonly property real appNameBaseline: root.textBlockTop + appNameMetrics.ascent
    readonly property real titleBaseline: root.appNameBaseline
        + appNameMetrics.descent
        - root.rowOverlap
        + titleMetrics.ascent

    FontMetrics {
        id: appNameMetrics
        font: appNameText.font
    }

    FontMetrics {
        id: titleMetrics
        font: titleText.font
    }

    StyledText {
        id: appNameText
        visible: !root.verticalContent
        width: root.width
        y: root.appNameBaseline - baselineOffset
        rotation: root.verticalContent ? 0 : -root.contentRotation
        maximumLineCount: 1
        wrapMode: Text.NoWrap
        font.pixelSize: Math.round(Appearance.font.pixelSize.smaller * Appearance.sizes.barModuleScale)
        color: root.appNameColor
        elide: Text.ElideRight
        text: root.displayAppName
    }

    StyledText {
        id: titleText
        width: root.width
        y: root.titleBaseline - baselineOffset
        visible: root.showTitle && !root.verticalContent
        rotation: root.verticalContent ? 0 : -root.contentRotation
        maximumLineCount: 1
        wrapMode: Text.NoWrap
        font.pixelSize: Math.round(Appearance.font.pixelSize.small * Appearance.sizes.barModuleScale)
        color: root.titleColor
        elide: Text.ElideRight
        text: root.stableDisplayTitle
    }

    MouseArea {
        id: verticalHoverArea
        anchors.fill: parent
        visible: root.verticalContent
        enabled: root.verticalContent
        hoverEnabled: root.verticalContent
        acceptedButtons: Qt.NoButton

        Item {
            id: verticalAppIconBox
            anchors.centerIn: parent
            width: Math.round(22 * Appearance.sizes.barModuleScale)
            height: width
            rotation: -root.contentRotation

            IconImage {
                anchors.fill: parent
                visible: root.hasActiveWindow && String(root.activeAppIconSource).length > 0
                source: root.activeAppIconSource
                implicitSize: parent.width
            }

            MaterialSymbol {
                anchors.centerIn: parent
                visible: !root.hasActiveWindow || String(root.activeAppIconSource).length === 0
                text: "desktop_windows"
                iconSize: Math.round(18 * Appearance.sizes.barModuleScale)
                color: root.titleColor
            }
        }

        StyledPopup {
            hoverTarget: verticalHoverArea
            hoverActivates: true
            popupBackgroundMargin: 0

            Item {
                implicitWidth: Math.min(280, Math.max(110, hoverInfoCol.implicitWidth + 20))
                implicitHeight: hoverInfoCol.implicitHeight + 14

                ColumnLayout {
                    id: hoverInfoCol
                    anchors.centerIn: parent
                    width: parent.width - 20
                    spacing: 2

                    StyledText {
                        Layout.fillWidth: true
                        maximumLineCount: 1
                        elide: Text.ElideRight
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colSubtext
                        text: root.displayAppName
                    }

                    StyledText {
                        Layout.fillWidth: true
                        visible: root.showTitle && root.stableDisplayTitle.length > 0
                            && root.stableDisplayTitle !== root.displayAppName
                        maximumLineCount: 2
                        wrapMode: Text.Wrap
                        elide: Text.ElideRight
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnLayer0
                        text: root.stableDisplayTitle
                    }
                }
            }
        }
    }

}
