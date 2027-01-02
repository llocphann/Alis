pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Qt.labs.qmlmodels
import Quickshell
import Quickshell.Wayland
import Quickshell.Widgets
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Loader {
    id: root

    property var model: []
    property Item anchorItem: parent
    property real padding: 4
    property bool noSmoothClosing: false
    property bool closeOnFocusLost: true
    property bool keyboardGrab: true
    property bool closeOnHoverLost: true
    property bool closeOnHoverLostAfterEntered: false
    property int closeOnHoverLostDelay: 500  // ms before closing when hover lost
    property bool anchorHovered: false
    property bool closeOnOutsideClick: false
    property var anchorRect: null
    property var popupAdjustment: null
    property bool scaleContent: Config.options?.panelFamily === "abyss" ? false : Appearance.motion.popupReveal.enableScale
    // Cursor-positioned desktop menus use a quick slide-only reveal. Other
    // ContextMenu consumers retain the regular fade/scale profile.
    property bool cursorSlide: false
    // A cursor menu belongs to the desktop PanelWindow, never to a moving
    // one-pixel Item. Coordinates are local to that window's content.
    property var cursorAnchorWindow: null
    property real cursorAnchorX: 0
    property real cursorAnchorY: 0
    // Optional safe bounds { left, top, right, bottom } in cursorAnchorWindow space
    // so desktop menus never clip or hide beneath Dock / Screen Edge bars.
    property var cursorSafeArea: null
    property bool smartPopupAbove: false
    property bool modernDesktopStyle: false
    property string menuHeaderText: ""
    property string menuHeaderBadge: ""
    property var wallpaperHero: null
    readonly property bool hasWallpaperHero: root.modernDesktopStyle
        && root.wallpaperHero !== null
        && root.wallpaperHero !== undefined
        && root.wallpaperHero.visible !== false

    // Mapped xdg-popups are not reliably reanchorable on Niri. Queue the
    // latest click, slide the old menu away, then remap a single new popup.
    property bool relocationQueued: false
    property bool relocationCommitting: false
    property real relocationX: 0
    property real relocationY: 0
    property bool relocationPopupAbove: false
    property var relocationModel: null
    property bool relocationModelProvided: false
    signal focusCleared()

    property real visualMargin: 8
    property bool popupAbove: true  // true = popup appears above anchor, false = below
    property int popupSide: 0  // For horizontal popup: Edges.Left or Edges.Right, 0 = vertical
    property real ambientShadowWidth: 1
    readonly property color _modernSurfaceBase: {
        const b = Qt.color(Appearance.colors.colLayer1Base ?? Appearance.colors.colLayer1)
        const step = b.hslLightness > 0.86 ? -0.022 : 0.022
        return ColorUtils.tonalStep(b, step, 1.05)
    }
    property color panelFallbackColor: root.modernDesktopStyle
        ? root._modernSurfaceBase
        : (Config.options?.panelFamily === "abyss"
            ? Qt.alpha(Appearance.colors.colLayer2Base,.92)
            : Appearance.colors.colSurfaceContainer)
    property real panelRadius: root.modernDesktopStyle ? Math.max(14, Appearance.rounding.normal + 2) : Appearance.rounding.normal
    property real panelBorderWidth: root.modernDesktopStyle ? 1 : (Config.options?.panelFamily === "abyss" ? 0 : 1)
    property color panelBorderColor: root.modernDesktopStyle
        ? ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.36)
        : Appearance.colors.colSurfaceContainerHighest
    readonly property bool hasIcons: model.some(item => item.iconName !== undefined && item.iconName !== "")

    function _resolveSmartCursorPlacement(rawX: real, rawY: real, menuModel): var {
        const area = root.cursorSafeArea
        if (!area)
            return { x: rawX, y: rawY, above: rawY > ((root.cursorAnchorWindow?.height ?? 1080) - 240) }
        const toArr = v => Array.isArray(v) ? v : (v && typeof v === "object" && typeof v.length === "number" ? Array.from(v) : [])
        const items = menuModel !== undefined && menuModel !== null ? toArr(menuModel) : toArr(root.model)
        const fontScale = Math.max(0.85, Number(Appearance.fontSizeScale ?? 1.0))
        const hasHero = root.hasWallpaperHero
        const colSpacing = root.modernDesktopStyle ? 2 : 0
        const heroH = hasHero ? Math.round(114 * fontScale) : 0
        const rowH = Math.round((root.modernDesktopStyle ? 36 : 32) * fontScale)
        const sepH = root.modernDesktopStyle ? 11 : 5
        const headerH = (!hasHero && root.modernDesktopStyle && root.menuHeaderText.length > 0) ? Math.round(29 * fontScale) : 0
        const bodyPad = root.modernDesktopStyle ? 6 : root.padding
        const borderChrome = hasHero ? (root.panelBorderWidth * 2) : 0
        const chrome = (root.ambientShadowWidth * 2) + (root.visualMargin * 2)
        let childCount = headerH > 0 ? 1 : 0
        let contentH = heroH + headerH + (bodyPad * 2) + borderChrome
        let maxChars = 16
        if (headerH > 0) {
            const headerChars = root.menuHeaderText.length + (root.menuHeaderBadge.length > 0 ? root.menuHeaderBadge.length + 4 : 0)
            if (headerChars > maxChars) maxChars = headerChars
        }
        for (let i = 0; i < items.length; ++i) {
            const entry = items[i]
            if (!entry) continue
            childCount += 1
            if (entry.type === "separator") {
                contentH += sepH
            } else {
                contentH += rowH
                const len = String(entry.text ?? "").length
                if (len > maxChars) maxChars = len
            }
        }
        if (childCount > 1)
            contentH += colSpacing * (childCount - 1)
        const estH = Math.ceil(contentH + chrome + 8)
        const minW = Math.round((hasHero ? 240 : (root.modernDesktopStyle ? 220 : 164)) * fontScale)
        const maxW = Math.round(360 * fontScale)
        const estW = Math.ceil(Math.max(minW, Math.min(maxW, maxChars * 7.8 * fontScale + (root.modernDesktopStyle ? 84 : 64))) + borderChrome + chrome)

        const safeLeft = Number(area.left ?? 12)
        const safeTop = Number(area.top ?? 12)
        const safeRight = Number(area.right ?? (root.cursorAnchorWindow?.width ?? 1920) - 12)
        const safeBottom = Number(area.bottom ?? (root.cursorAnchorWindow?.height ?? 1080) - 12)
        const availW = Math.max(1, safeRight - safeLeft)
        const availH = Math.max(1, safeBottom - safeTop)

        const spaceBelow = safeBottom - rawY
        const spaceAbove = rawY - safeTop
        let above = false
        if (spaceBelow >= estH)
            above = false
        else if (spaceAbove >= estH)
            above = true
        else
            above = spaceAbove > spaceBelow

        let placedY = rawY
        if (!above) {
            const maxY = Math.max(safeTop, safeBottom - Math.min(estH, availH))
            placedY = Math.max(safeTop, Math.min(maxY, rawY))
        } else {
            const minY = Math.min(safeBottom, safeTop + Math.min(estH, availH))
            placedY = Math.max(minY, Math.min(safeBottom, rawY))
        }

        let placedX = rawX
        const spaceRight = safeRight - rawX
        const spaceLeft = rawX - safeLeft
        if (spaceRight < estW && spaceLeft >= estW)
            placedX = rawX - estW
        else if (spaceRight < estW && spaceLeft > spaceRight)
            placedX = rawX - estW
        const maxX = Math.max(safeLeft, safeRight - Math.min(estW, availW))
        placedX = Math.max(safeLeft, Math.min(maxX, placedX))

        return { x: Math.round(placedX), y: Math.round(placedY), above: above }
    }

    onFocusCleared: {
        if (!root.closeOnFocusLost) return;
        root.close()
    }

    function grabFocus(): void {
        if (item) item.grabFocus();
    }

    function close(): void {
        root.relocationQueued = false
        root.relocationModelProvided = false
        if (item) item.close();
        else root.active = false;
    }

    function requestOpen(): void {
        if (GlobalStates.activeContextMenu && GlobalStates.activeContextMenu !== root)
            GlobalStates.activeContextMenu.active = false
        root.active = true
    }

    // Coordinates belong to anchorItem.parent, not the pointer handler.
    // Relocation unmaps the old xdg-popup, then maps a single new surface.
    function requestOpenAt(x: real, y: real, newModel: var): void {
        const rawX = Number(x)
        const rawY = Number(y)
        if (!Number.isFinite(rawX) || !Number.isFinite(rawY) || !root.anchorItem)
            return
        const resolved = (root.cursorSlide && root.cursorSafeArea)
            ? root._resolveSmartCursorPlacement(rawX, rawY, newModel)
            : ({ x: rawX, y: rawY, above: root.smartPopupAbove })
        const nextX = resolved.x
        const nextY = resolved.y
        if (root.relocationQueued) {
            root.relocationX = nextX
            root.relocationY = nextY
            root.relocationPopupAbove = Boolean(resolved.above)
            if (newModel !== undefined) {
                root.relocationModel = newModel
                root.relocationModelProvided = true
            }
            return
        }
        if (root.active && root.item && root.cursorSlide) {
            root.relocationQueued = true
            root.relocationX = nextX
            root.relocationY = nextY
            root.relocationPopupAbove = Boolean(resolved.above)
            root.relocationModel = newModel
            root.relocationModelProvided = newModel !== undefined
            if (Appearance.animationsEnabled)
                root.item.slideForRelocation()
            else
                root.commitRelocation()
            return
        }
        if (newModel !== undefined)
            root.model = newModel
        if (root.cursorSlide && root.cursorSafeArea)
            root.smartPopupAbove = Boolean(resolved.above)
        root.anchorItem.x = nextX
        root.anchorItem.y = nextY
        if (root.cursorSlide) {
            root.cursorAnchorX = nextX
            root.cursorAnchorY = nextY
        }
        if (root.active && root.item)
            root.item.anchor.updateAnchor()
        root.requestOpen()
    }

    function commitRelocation(): void {
        if (!root.relocationQueued) return
        // Loader.active=false releases the native PopupWindow before we set
        // the new position. Defer remapping into the following event loop.
        root.relocationCommitting = true
        root.active = false
        root.relocationCommitting = false
        Qt.callLater(() => {
            if (!root.relocationQueued || root.active || !root.anchorItem)
                return
            if (GlobalStates.activeContextMenu && GlobalStates.activeContextMenu !== root) {
                root.relocationQueued = false
                root.relocationModelProvided = false
                return
            }
            if (root.cursorSlide && root.cursorSafeArea)
                root.smartPopupAbove = root.relocationPopupAbove
            root.anchorItem.x = root.relocationX
            root.anchorItem.y = root.relocationY
            root.cursorAnchorX = root.relocationX
            root.cursorAnchorY = root.relocationY
            if (root.relocationModelProvided)
                root.model = root.relocationModel
            root.relocationQueued = false
            root.relocationModelProvided = false
            root.requestOpen()
        })
    }

    function updateAnchor(): void {
        item?.anchor.updateAnchor();
    }

    active: false
    visible: active

    onActiveChanged: {
        if (active) {
            GlobalStates.activeContextMenu = root
            GlobalStates.activeContextMenuCount++
        } else {
            if (!root.relocationCommitting) {
                root.relocationQueued = false
                root.relocationModelProvided = false
            }
            if (GlobalStates.activeContextMenu === root)
                GlobalStates.activeContextMenu = null
            GlobalStates.activeContextMenuCount--
        }
    }

    sourceComponent: PopupWindow {
        id: popupWindow
        // Do not map a cursor popup until anchor.window is explicitly valid.
        // Otherwise Niri can put remapped popups at the output origin (0,0).
        property bool cursorAnchorReady: false
        visible: !root.cursorSlide || popupWindow.cursorAnchorReady
        // Qt's grabbed xdg-popup forwards outside pointer events to the
        // desktop with popup-local coordinates on Niri. A second right-click
        // then subtracts the previous popup origin from the desktop point.
        // Cursor menus use their desktop owner's on-demand keyboard focus;
        // avoid the pointer grab rather than compensating with an offset.
        grabFocus: root.keyboardGrab && CompositorService.isNiri && !root.cursorSlide
        property bool closing: false
        // Popup animations can sweep the content under a stationary pointer,
        // especially when the desktop menu opens near a retracted Abyss Edge.
        // A transient hover during this entrance is not a user visit: only
        // arm hover-loss dismissal after the content has settled.
        property bool entranceSettled: false
        property bool popupWasHovered: false

        // Keep the Niri click surface below the popup content, matching the
        // SysTrayMenu stacking order so outside clicks close without blocking buttons.
        // Only promote to WlrLayer.Overlay during fullscreen when the parent window
        // itself resides on WlrLayer.Overlay (otherwise an Overlay backdrop would sit
        // above a Top/Bottom-layer xdg_popup and intercept clicks inside menu items).
        PanelWindow {
            id: clickOutsideBackdrop
            screen: popupWindow.screen
            readonly property string _screenName: String(clickOutsideBackdrop.screen?.name ?? "")
            readonly property bool fullscreenOnScreen:
                clickOutsideBackdrop._screenName.length > 0
                && GameMode.hasFullscreenOnOutput(clickOutsideBackdrop._screenName)
            function _resolveParentLayer(startWin): int {
                let cur = startWin
                for (let i = 0; i < 6 && cur; ++i) {
                    const layer = cur.WlrLayershell?.layer
                    if (layer !== undefined && layer !== null)
                        return Number(layer)
                    cur = cur.anchor?.item?.QsWindow?.window ?? cur.parentWindow ?? null
                }
                return -1
            }
            readonly property var _parentAnchorWindow: root.cursorSlide
                ? root.cursorAnchorWindow
                : (root.anchorItem?.QsWindow?.window ?? null)
            readonly property int _parentLayer:
                clickOutsideBackdrop._resolveParentLayer(clickOutsideBackdrop._parentAnchorWindow)
            readonly property bool _promoteForFullscreen:
                clickOutsideBackdrop.fullscreenOnScreen
                && clickOutsideBackdrop._parentLayer === Number(WlrLayer.Overlay)
            visible: CompositorService.isNiri && popupWindow.visible
                && (root.closeOnFocusLost || root.closeOnOutsideClick)
            color: Qt.rgba(0, 0, 0, 1/255)
            exclusiveZone: 0
            exclusionMode: clickOutsideBackdrop._promoteForFullscreen
                ? ExclusionMode.Ignore : ExclusionMode.Normal
            WlrLayershell.layer: clickOutsideBackdrop._promoteForFullscreen
                ? WlrLayer.Overlay : WlrLayer.Top
            WlrLayershell.namespace: "quickshell:contextMenuBackdrop"

            anchors {
                top: true
                bottom: true
                left: true
                right: true
            }

            MouseArea {
                anchors.fill: parent
                onClicked: root.close()
            }
        }

        Component.onCompleted: {
            if (root.cursorSlide) {
                // A reliable window-relative anchor per Quickshell PopupAnchor:
                // bypass item-to-window geometry cached on the previous popup.
                // The point is already in this PanelWindow's coordinate space.
                popupWindow.anchor.window = root.cursorAnchorWindow;
                popupWindow.cursorAnchorReady = popupWindow.anchor.window !== null;
                if (!popupWindow.cursorAnchorReady)
                    console.warn("[DesktopContextMenu] Missing desktop parent window");
            }
            realContent.shown = true;
            Qt.callLater(() => keyHandler.forceActiveFocus());
            if (Appearance.animationsEnabled)
                openAnim.start();
            else {
                popupWindow.sourceEdgeMargin = popupWindow.settledMargin;
                popupWindow.entranceSettled = true;
            }
        }

        Item {
            id: keyHandler
            anchors.fill: parent
            focus: true
            Keys.onPressed: event => {
                if (event.key === Qt.Key_Escape) {
                    root.close();
                    event.accepted = true;
                }
            }
        }

        anchor {
            adjustment: root.popupAdjustment ?? ((root.popupSide !== 0)
                ? (PopupAdjustment.ResizeX | PopupAdjustment.SlideY)
                : (PopupAdjustment.ResizeY | PopupAdjustment.SlideX))
            // Non-desktop menus retain item anchoring unchanged. Cursor menus
            // use an explicit anchor.window, set before mapping above.
            item: root.cursorSlide ? null : root.anchorItem
            rect.x: root.cursorSlide ? Math.round(root.cursorAnchorX)
                : Number(root.anchorRect?.x ?? 0)
            rect.y: root.cursorSlide ? Math.round(root.cursorAnchorY)
                : Number(root.anchorRect?.y ?? 0)
            rect.width: root.cursorSlide ? 1
                : Number(root.anchorRect?.width ?? (root.anchorItem?.width ?? 0))
            rect.height: root.cursorSlide ? 1
                : Number(root.anchorRect?.height ?? (root.anchorItem?.height ?? 0))
            onAnchoring: {
                if (root.cursorSlide && Quickshell.env("ALIS_CONTEXT_MENU_DEBUG") === "1")
                    console.info("[DesktopContextMenu] anchoring",
                        "output", popupWindow.screen?.name ?? "?",
                        "at", root.cursorAnchorX, root.cursorAnchorY,
                        "rect", popupWindow.anchor.rect.x, popupWindow.anchor.rect.y)
            }
            // A single vertical Edge flag centers the popup on the X axis.
            // Cursor menus need an explicit LEFT anchor / RIGHT expansion so
            // their top-left corner lands next to the pointer, not centered.
            gravity: root.cursorSlide
                ? ((root.popupAbove ? Edges.Top : Edges.Bottom) | Edges.Right)
                : (root.popupSide !== 0 ? root.popupSide
                    : (root.popupAbove ? Edges.Top : Edges.Bottom))
            edges: root.cursorSlide
                ? ((root.popupAbove ? Edges.Top : Edges.Bottom) | Edges.Left)
                : (root.popupSide !== 0 ? root.popupSide
                    : (root.popupAbove ? Edges.Top : Edges.Bottom))
        }

        CompositorFocusGrab {
            id: focusGrab
            active: root.closeOnFocusLost && CompositorService.isHyprland
            windows: [popupWindow]
            onCleared: root.focusCleared();
        }

        Timer {
            id: closeTimer
            interval: root.closeOnHoverLostDelay
            running: root.closeOnHoverLost
                && popupWindow.visible
                && !popupWindow.popupContainsMouse
                && !root.anchorHovered
                && (!root.closeOnHoverLostAfterEntered || popupWindow.popupWasHovered)
            onTriggered: root.close()
        }

        function close(): void {
            if (root.noSmoothClosing || !Appearance.animationsEnabled) {
                root.active = false;
            } else if (root.cursorSlide) {
                openAnim.stop();
                relocationAnim.stop();
                popupWindow.closing = true;
                realContent.shown = false;
                closeAnim.restart();
            } else {
                popupWindow.closing = true;
                realContent.shown = false;
                closeAnim.start();
            }
        }

        function slideForRelocation(): void {
            openAnim.stop();
            closeAnim.stop();
            relocationAnim.stop();
            popupWindow.closing = true;
            relocationAnim.start();
        }

        function grabFocus(): void {
            focusGrab.active = true;
        }

        implicitWidth: realContent.implicitWidth + (root.ambientShadowWidth * 2) + (root.visualMargin * 2)
        implicitHeight: realContent.implicitHeight + (root.ambientShadowWidth * 2) + (root.visualMargin * 2)
        mask: Region {
            item: realContent
        }

        readonly property real settledMargin: root.ambientShadowWidth + root.visualMargin
        // Material keeps the established slide-in geometry; contextual motion
        // is handled independently by the shared popupReveal opacity/scale profile.
        property real sourceEdgeMargin: -implicitHeight
        readonly property bool isHorizontalPopup: root.popupSide !== 0
        readonly property bool isLeftSide: root.popupSide === Edges.Left

        PropertyAnimation {
            id: openAnim
            target: popupWindow
            property: "sourceEdgeMargin"
            to: popupWindow.settledMargin
            duration: root.cursorSlide ? Math.min(165, Appearance.animation.elementMoveEnter.duration)
                : Appearance.animation.elementMoveEnter.duration
            easing.type: Appearance.animation.elementMoveEnter.type
            easing.bezierCurve: Appearance.motion.popupReveal.enterBezierCurve
            onStopped: {
                if (popupWindow.closing) return
                popupWindow.entranceSettled = true
                if (popupWindow.popupContainsMouse)
                    popupWindow.popupWasHovered = true
            }
        }
        SequentialAnimation {
            id: closeAnim
            PropertyAnimation {
                target: popupWindow
                property: "sourceEdgeMargin"
                to: popupWindow.isHorizontalPopup ? -popupWindow.implicitWidth : -popupWindow.implicitHeight
                duration: root.cursorSlide ? Math.min(115, Appearance.animation.elementMoveExit.duration)
                    : Appearance.animation.elementMoveExit.duration
                easing.type: Appearance.animation.elementMoveExit.type
                easing.bezierCurve: Appearance.animation.elementMoveExit.bezierCurve
            }
            ScriptAction {
                script: root.active = false
            }
        }

        SequentialAnimation {
            id: relocationAnim
            PropertyAnimation {
                target: popupWindow
                property: "sourceEdgeMargin"
                to: popupWindow.isHorizontalPopup
                    ? -popupWindow.implicitWidth : -popupWindow.implicitHeight
                duration: Math.min(115, Appearance.animation.elementMoveExit.duration)
                easing.type: Appearance.animation.elementMoveExit.type
                easing.bezierCurve: Appearance.animation.elementMoveExit.bezierCurve
            }
            ScriptAction { script: root.commitRelocation() }
        }

        color: "transparent"

        StyledRectangularShadow {
            target: realContent
        }

        GlassBackground {
            id: realContent
            z: 1
            property bool shown: false
            anchors {
                // Vertical popup (above/below)
                left: !popupWindow.isHorizontalPopup ? parent.left : (popupWindow.isLeftSide ? undefined : parent.left)
                right: !popupWindow.isHorizontalPopup ? parent.right : (popupWindow.isLeftSide ? parent.right : undefined)
                top: !popupWindow.isHorizontalPopup ? (root.popupAbove ? undefined : parent.top) : parent.top
                bottom: !popupWindow.isHorizontalPopup ? (root.popupAbove ? parent.bottom : undefined) : parent.bottom

                margins: root.ambientShadowWidth + root.visualMargin
                bottomMargin: !popupWindow.isHorizontalPopup && root.popupAbove ? popupWindow.sourceEdgeMargin : (root.ambientShadowWidth + root.visualMargin)
                topMargin: !popupWindow.isHorizontalPopup && !root.popupAbove ? popupWindow.sourceEdgeMargin : (root.ambientShadowWidth + root.visualMargin)
                leftMargin: popupWindow.isHorizontalPopup && !popupWindow.isLeftSide ? popupWindow.sourceEdgeMargin : (root.ambientShadowWidth + root.visualMargin)
                rightMargin: popupWindow.isHorizontalPopup && popupWindow.isLeftSide ? popupWindow.sourceEdgeMargin : (root.ambientShadowWidth + root.visualMargin)
            }
            fallbackColor: root.panelFallbackColor
            alisColor: Appearance.alis.colLayer2
            auroraTransparency: Appearance.aurora.popupTransparentize
            radius: root.panelRadius
            border.width: root.panelBorderWidth
            border.color: root.panelBorderColor
            opacity: root.cursorSlide ? 1
                : (Appearance.motion.popupReveal.enableFade ? (shown ? 1 : 0) : 1)
            scale: shown ? 1
                : (root.scaleContent
                    ? Appearance.motion.popupReveal.closedScale
                    : 1)
            transformOrigin: popupWindow.isHorizontalPopup
                ? (popupWindow.isLeftSide ? Item.Left : Item.Right)
                : (root.popupAbove ? Item.Bottom : Item.Top)

            readonly property real _bodyPad: root.modernDesktopStyle ? 6 : root.padding
            readonly property real _innerInset: root.hasWallpaperHero ? root.panelBorderWidth : 0
            readonly property real _fontScale: Math.max(0.85, Number(Appearance.fontSizeScale ?? 1.0))

            implicitWidth: root.hasWallpaperHero
                ? (Math.max(Math.round(240 * realContent._fontScale), menuColumn.implicitWidth + (realContent._bodyPad * 2)) + (realContent._innerInset * 2))
                : (menuColumn.implicitWidth + (realContent._bodyPad * 2))
            implicitHeight: root.hasWallpaperHero
                ? (wallpaperHeroSection.implicitHeight + menuColumn.implicitHeight + (realContent._bodyPad * 2) + (realContent._innerInset * 2))
                : (menuColumn.implicitHeight + (realContent._bodyPad * 2))

            Behavior on opacity {
                enabled: Appearance.animationsEnabled && !root.cursorSlide
                animation: NumberAnimation {
                    duration: popupWindow.closing
                        ? Appearance.animation.elementMoveExit.duration
                        : Appearance.animation.elementMoveEnter.duration
                    easing.type: popupWindow.closing
                        ? Appearance.animation.elementMoveExit.type
                        : Appearance.animation.elementMoveEnter.type
                    easing.bezierCurve: popupWindow.closing
                        ? Appearance.animation.elementMoveExit.bezierCurve
                        : Appearance.motion.popupReveal.enterBezierCurve
                }
            }

            Behavior on scale {
                enabled: Appearance.animationsEnabled && root.scaleContent
                animation: NumberAnimation {
                    duration: popupWindow.closing
                        ? Appearance.animation.elementMoveExit.duration
                        : Appearance.animation.elementMoveEnter.duration
                    easing.type: popupWindow.closing
                        ? Appearance.animation.elementMoveExit.type
                        : Appearance.animation.elementMoveEnter.type
                    easing.bezierCurve: popupWindow.closing
                        ? Appearance.animation.elementMoveExit.bezierCurve
                        : Appearance.motion.popupReveal.enterBezierCurve
                }
            }

            ColumnLayout {
                id: popupContentColumn
                anchors.fill: parent
                anchors.margins: realContent._innerInset
                spacing: 0

                // Top full-bleed Wallpaper Hero preview banner (modern desktop menus)
                Item {
                    id: wallpaperHeroSection
                    objectName: "desktopContextMenuWallpaperHero"
                    visible: root.hasWallpaperHero
                    Layout.fillWidth: true
                    implicitHeight: visible ? Math.round(114 * realContent._fontScale) : 0
                    Layout.preferredHeight: implicitHeight

                    readonly property bool heroHovered: heroArea.containsMouse || heroShuffleBtn.buttonHovered

                    ClippingRectangle {
                        id: heroClip
                        anchors.fill: parent
                        topLeftRadius: Math.max(0, root.panelRadius - root.panelBorderWidth)
                        topRightRadius: Math.max(0, root.panelRadius - root.panelBorderWidth)
                        bottomLeftRadius: 0
                        bottomRightRadius: 0
                        color: ColorUtils.tonalStep(
                            root._modernSurfaceBase,
                            root._modernSurfaceBase.hslLightness > 0.86 ? -0.024 : 0.024,
                            1.05
                        )

                        MaterialSymbol {
                            anchors.centerIn: parent
                            visible: heroWallpaperImage.status !== Image.Ready
                            text: "wallpaper"
                            iconSize: 28
                            color: Appearance.colors.colSubtext
                            opacity: 0.45
                        }

                        Image {
                            id: heroWallpaperImage
                            objectName: "desktopContextMenuWallpaperImage"
                            anchors.fill: parent
                            source: root.hasWallpaperHero ? String(root.wallpaperHero.imageSource ?? "") : ""
                            fillMode: Image.PreserveAspectCrop
                            asynchronous: true
                            cache: true
                            smooth: true
                            sourceSize.width: 480
                            sourceSize.height: 240
                            scale: wallpaperHeroSection.heroHovered ? 1.04 : 1.0

                            Behavior on scale {
                                enabled: Appearance.animationsEnabled
                                NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                            }
                        }

                        // Smooth readability & surface-blend scrim (theme-adaptive across dark and light palettes)
                        Rectangle {
                            anchors.fill: parent
                            gradient: Gradient {
                                GradientStop {
                                    position: 0.0
                                    color: Qt.alpha(root._modernSurfaceBase, wallpaperHeroSection.heroHovered ? 0.06 : 0.14)
                                }
                                GradientStop {
                                    position: 0.48
                                    color: Qt.alpha(root._modernSurfaceBase, wallpaperHeroSection.heroHovered ? 0.42 : 0.54)
                                }
                                GradientStop {
                                    position: 0.82
                                    color: Qt.alpha(root._modernSurfaceBase, 0.86)
                                }
                                GradientStop {
                                    position: 1.0
                                    color: Qt.alpha(root._modernSurfaceBase, 0.98)
                                }
                            }
                        }

                        MouseArea {
                            id: heroArea
                            objectName: "desktopContextMenuWallpaperArea"
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                const action = root.wallpaperHero?.action;
                                root.close();
                                if (typeof action === "function")
                                    action();
                            }
                        }

                        RowLayout {
                            z: 2
                            anchors {
                                left: parent.left
                                right: parent.right
                                bottom: parent.bottom
                                leftMargin: 12
                                rightMargin: 10
                                bottomMargin: 10
                            }
                            spacing: 8

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 1

                                StyledText {
                                    objectName: "desktopContextMenuWallpaperTitle"
                                    Layout.fillWidth: true
                                    text: String(root.wallpaperHero?.title ?? Translation.tr("Wallpaper"))
                                    font.pixelSize: Appearance.font.pixelSize.normal
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnSurface
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    objectName: "desktopContextMenuWallpaperSubtitle"
                                    Layout.fillWidth: true
                                    text: String(root.wallpaperHero?.subtitle ?? Translation.tr("Change"))
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Normal
                                    color: wallpaperHeroSection.heroHovered
                                        ? Appearance.colors.colOnSurface
                                        : Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }
                            }

                            RippleButton {
                                id: heroShuffleBtn
                                objectName: "desktopContextMenuWallpaperShuffleBtn"
                                visible: typeof (root.wallpaperHero?.shuffleAction) === "function"
                                Layout.alignment: Qt.AlignBottom | Qt.AlignRight
                                implicitWidth: 30
                                implicitHeight: 30
                                buttonRadius: 15
                                colBackground: Qt.alpha(root._modernSurfaceBase, 0.74)
                                colBackgroundHover: ColorUtils.mix(Appearance.colors.colPrimary, root._modernSurfaceBase, 0.24)
                                colRipple: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.7)
                                onClicked: {
                                    const fn = root.wallpaperHero?.shuffleAction;
                                    if (typeof fn === "function")
                                        fn();
                                }

                                contentItem: Item {
                                    anchors.fill: parent
                                    MaterialSymbol {
                                        anchors.centerIn: parent
                                        text: "shuffle"
                                        iconSize: 16
                                        color: heroShuffleBtn.buttonHovered
                                            ? ColorUtils.ensureReadable(Appearance.colors.colPrimary, heroShuffleBtn.colBackgroundHover, 4.8)
                                            : Appearance.colors.colOnSurface
                                    }
                                }

                                StyledToolTip {
                                    text: String(root.wallpaperHero?.shuffleTooltip ?? Translation.tr("Random wallpaper"))
                                }
                            }
                        }

                        Rectangle {
                            z: 3
                            anchors {
                                left: parent.left
                                right: parent.right
                                bottom: parent.bottom
                                leftMargin: 8
                                rightMargin: 8
                            }
                            height: 1
                            color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.30)
                        }
                    }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    implicitWidth: menuColumn.implicitWidth + (realContent._bodyPad * 2)
                    implicitHeight: menuColumn.implicitHeight + (realContent._bodyPad * 2)

                    ColumnLayout {
                        id: menuColumn
                        anchors.fill: parent
                        anchors.margins: realContent._bodyPad
                        spacing: root.modernDesktopStyle ? 2 : 0

                        // Sleek editorial header bar for modern desktop context menus
                        Item {
                            visible: root.modernDesktopStyle && !root.hasWallpaperHero && root.menuHeaderText.length > 0
                            Layout.fillWidth: true
                            Layout.preferredHeight: visible ? 26 : 0
                            Layout.bottomMargin: visible ? 3 : 0

                            RowLayout {
                                anchors { fill: parent; leftMargin: 8; rightMargin: 6 }
                                spacing: 6

                                Rectangle {
                                    Layout.alignment: Qt.AlignVCenter
                                    width: 6
                                    height: 6
                                    radius: 3
                                    color: Appearance.colors.colPrimary
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.alignment: Qt.AlignVCenter
                                    text: root.menuHeaderText
                                    font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                    font.weight: Font.Bold
                                    font.letterSpacing: 1.1
                                    color: Appearance.colors.colSubtext
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    visible: root.menuHeaderBadge.length > 0
                                    Layout.alignment: Qt.AlignVCenter
                                    implicitWidth: headerBadgeLbl.implicitWidth + 10
                                    implicitHeight: 16
                                    radius: 8
                                    color: ColorUtils.tonalStep(root._modernSurfaceBase, root._modernSurfaceBase.hslLightness > 0.86 ? -0.024 : 0.024, 1.05)

                                    StyledText {
                                        id: headerBadgeLbl
                                        anchors.centerIn: parent
                                        text: root.menuHeaderBadge
                                        font.pixelSize: 9
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colSubtext
                                    }
                                }
                            }

                            Rectangle {
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom; leftMargin: 6; rightMargin: 6 }
                                height: 1
                                color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.32)
                            }
                        }

                        Repeater {
                            model: root.model
                            delegate: DelegateChooser {
                                role: "type"
                                DelegateChoice {
                                    roleValue: "separator"
                                    Rectangle {
                                        Layout.topMargin: root.modernDesktopStyle ? 5 : 2
                                        Layout.bottomMargin: root.modernDesktopStyle ? 5 : 2
                                        Layout.leftMargin: root.modernDesktopStyle ? 8 : 0
                                        Layout.rightMargin: root.modernDesktopStyle ? 8 : 0
                                        Layout.fillWidth: true
                                        implicitHeight: 1
                                        color: root.modernDesktopStyle
                                            ? ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.30)
                                            : Appearance.colors.colOutlineVariant
                                    }
                                }
                                DelegateChoice {
                                    roleValue: undefined
                                    RippleButton {
                                        id: menuBtn
                                        Layout.fillWidth: true

                                        required property var modelData
                                        enabled: modelData.enabled !== false
                                        opacity: enabled ? 1 : 0.45
                                        buttonHovered: enabled && menuHover.hovered

                                        readonly property bool isDanger: String(modelData.accentTone ?? "") === "danger"
                                        readonly property color hoverAccent: menuBtn.isDanger
                                            ? Appearance.colors.colError
                                            : Appearance.colors.colPrimary

                                        implicitWidth: root.modernDesktopStyle
                                            ? Math.max(216, menuRow.implicitWidth + 20)
                                            : Math.max(140, menuRow.implicitWidth + 20)
                                        implicitHeight: root.modernDesktopStyle ? 36 : 32
                                        buttonRadius: root.modernDesktopStyle ? 9 : Appearance.rounding.small
                                        colBackground: "transparent"
                                        colBackgroundHover: root.modernDesktopStyle
                                            ? ColorUtils.mix(menuBtn.hoverAccent, root._modernSurfaceBase, 0.16)
                                            : ColorUtils.transparentize(Appearance.colors.colPrimary, 0.85)
                                        colRipple: ColorUtils.transparentize(
                                            root.modernDesktopStyle ? menuBtn.hoverAccent : Appearance.colors.colPrimary, 0.7)

                                        onClicked: {
                                            if (!enabled) return;
                                            // Some actions remove the delegate that owns this menu.
                                            // Close first so the follow-up does not dereference a
                                            // context-menu loader destroyed by its own action.
                                            const action = modelData.action;
                                            root.close();
                                            if (action) action();
                                        }

                                        HoverHandler {
                                            id: menuHover
                                        }

                                        contentItem: RowLayout {
                                            id: menuRow
                                            anchors.fill: parent
                                            anchors.leftMargin: root.modernDesktopStyle ? 10 : 8
                                            anchors.rightMargin: root.modernDesktopStyle ? 10 : 8
                                            spacing: root.modernDesktopStyle ? 11 : 8

                                            Loader {
                                                active: root.hasIcons
                                                visible: active
                                                Layout.alignment: Qt.AlignVCenter

                                                sourceComponent: menuBtn.modelData.monochromeIcon === true ? materialIconComp : iconImageComp

                                                Component {
                                                    id: materialIconComp
                                                    MaterialSymbol {
                                                        text: menuBtn.modelData.iconName ?? ""
                                                        iconSize: root.modernDesktopStyle ? 17 : Appearance.font.pixelSize.normal
                                                        fill: (root.modernDesktopStyle && menuBtn.buttonHovered) ? 1 : 0
                                                        color: root.modernDesktopStyle
                                                            ? (menuBtn.buttonHovered
                                                                ? ColorUtils.ensureReadable(menuBtn.hoverAccent, menuBtn.colBackgroundHover, 4.8)
                                                                : ColorUtils.applyAlpha(Appearance.colors.colOnSurface, 0.86))
                                                            : Appearance.colors.colOnSurface
                                                    }
                                                }

                                                Component {
                                                    id: iconImageComp
                                                    IconImage {
                                                        source: AppSearch.resolveIcon(menuBtn.modelData.iconName ?? "", "application-x-executable")
                                                        implicitSize: root.modernDesktopStyle ? 17 : Appearance.font.pixelSize.normal
                                                    }
                                                }
                                            }

                                            StyledText {
                                                text: menuBtn.modelData.text ?? ""
                                                color: (root.modernDesktopStyle && menuBtn.buttonHovered && menuBtn.isDanger)
                                                    ? ColorUtils.ensureReadable(Appearance.colors.colError, menuBtn.colBackgroundHover, 4.8)
                                                    : Appearance.colors.colOnSurface
                                                font.pixelSize: Appearance.font.pixelSize.small
                                                font.weight: root.modernDesktopStyle ? Font.Medium : Font.Normal
                                                Layout.fillWidth: true
                                                Layout.alignment: Qt.AlignVCenter
                                                elide: Text.ElideRight
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }


        HoverHandler {
            id: popupHoverHandler
            onHoveredChanged: {
                if (hovered && popupWindow.entranceSettled)
                    popupWindow.popupWasHovered = true
            }
        }
        readonly property bool popupContainsMouse: popupHoverHandler.hovered

    }
}
