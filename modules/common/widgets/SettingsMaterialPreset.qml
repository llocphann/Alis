pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common
import qs.modules.common.functions
import qs.modules.abyss.looks

QtObject {
    id: root

    readonly property bool abyss: true
    readonly property bool isDarkSurface: Qt.color(Appearance.colors.colLayer0Base).hslLightness < 0.52
    readonly property real tonalDirection: Qt.color(Appearance.colors.colLayer1Base).hslLightness > 0.86 ? -1 : 1
    readonly property real _surfaceAlpha: Math.max(0.18, AbyssStyle.contentOpacity)
    readonly property string fontFamily: Appearance.font.family.main
    readonly property color textColor: Appearance.colors.colOnLayer1
    readonly property color secondaryTextColor: Appearance.colors.colSubtext
    readonly property color windowColor: Appearance.colors.colLayer0

    // ── Redesigned Tonal Surface Hierarchy (stepped solid tonal depth, zero wireframe clutter) ──
    readonly property color _sidebarSolid: ColorUtils.tonalStep(
        Appearance.colors.colLayer0Base,
        isDarkSurface ? 0.022 : -0.020,
        1.04
    )
    readonly property color sidebarColor: Qt.alpha(_sidebarSolid, Math.min(1.0, Math.max(0.92, AbyssStyle.contentOpacity)))
    readonly property color sidebarBorderColor: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.14 : 0.18)

    readonly property color _cardSolid: ColorUtils.tonalStep(
        Appearance.colors.colLayer1Base,
        tonalDirection * 0.022,
        1.04
    )
    readonly property color _controlSolid: ColorUtils.tonalStep(
        _cardSolid,
        tonalDirection * 0.024,
        1.05
    )
    readonly property color _controlHoverSolid: ColorUtils.tonalStep(
        _cardSolid,
        tonalDirection * 0.048,
        1.08
    )
    readonly property color _controlActiveSolid: ColorUtils.tonalStep(
        _cardSolid,
        tonalDirection * 0.070,
        1.10
    )
    readonly property color controlSurface: Qt.alpha(_controlSolid, Math.max(0.92, _surfaceAlpha))
    readonly property color controlSurfaceHover: Qt.alpha(_controlHoverSolid, Math.min(1.0, Math.max(0.95, _surfaceAlpha + 0.06)))
    readonly property color controlSurfaceActive: Qt.alpha(_controlActiveSolid, Math.min(1.0, Math.max(0.98, _surfaceAlpha + 0.10)))
    readonly property color controlBorderColor: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.18 : 0.22)

    readonly property color accentTint: Qt.alpha(Appearance.colors.colPrimary, isDarkSurface ? 0.15 : 0.12)
    readonly property color accentTintHover: Qt.alpha(Appearance.colors.colPrimary, isDarkSurface ? 0.23 : 0.19)
    readonly property color accentBorder: Qt.alpha(Appearance.colors.colPrimary, isDarkSurface ? 0.30 : 0.28)
    readonly property color pillSelectedColor: Appearance.colors.colPrimaryContainer
    readonly property color pillSelectedHoverColor: Appearance.colors.colPrimaryContainerHover
    readonly property color pillSelectedTextColor: ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)

    readonly property color navSelectedColor: Appearance.colors.colPrimaryContainer
    readonly property color navHoverColor: controlSurfaceHover
    readonly property color navSelectedHoverColor: Appearance.colors.colPrimaryContainerHover
    readonly property color navSelectedTextColor: pillSelectedTextColor
    readonly property int navItemRadius: 10
    readonly property int navSidebarWidth: Math.round(226 * Math.min(1.25, Math.max(1.0, Appearance.fontSizeScale)))
    readonly property int compactNavWidth: 62

    function useCompactNav(surfaceWidth: real, editing: bool): bool {
        return surfaceWidth > 0 && surfaceWidth < 860
    }
    readonly property int searchRadius: 10
    readonly property color searchColor: controlSurface

    // ── Page layout (Clean single-column editorial card cadence) ──
    readonly property int pageSpacing: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.tileGap : 12) * Appearance.fontSizeScale)
    // Legacy compatibility no-ops
    property real _measuredThemesBentoHeight: 0
    property real _measuredThemesFontScale: -1
    property string _measuredThemesPanelFamily: ""
    readonly property real standardBentoHeight: 0

    // ── Card / Form Plate (SettingsCardSection) ──
    readonly property int cardRadius: Appearance.angelEverywhere ? Appearance.angel.roundingNormal
        : Appearance.regaliaEverywhere ? Appearance.regalia.roundNormal
        : Appearance.zzzEverywhere ? Appearance.zzz.cornerRadius + 1
        : Appearance.alisEverywhere ? Appearance.alis.roundingNormal
        : 14
    readonly property int cardPadding: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.tilePadding
        : 14) * Appearance.fontSizeScale)

    // ── Card header ──
    readonly property int headerRadius: 8
    readonly property int headerPaddingX: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.controlPaddingHorizontal : 4) * Appearance.fontSizeScale)
    readonly property int headerPaddingY: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.controlPaddingVertical : 2) * Appearance.fontSizeScale)

    // ── Group (SettingsGroup — clean borderless flow inside card plate, no double-boxing) ──
    readonly property int groupRadius: 10
    readonly property int groupPadding: Math.round(2 * Appearance.fontSizeScale)
    readonly property int groupSpacing: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.tileGap : 8) * Appearance.fontSizeScale)

    // ── Colors ──
    readonly property color cardColor: Qt.alpha(_cardSolid, Math.max(0.90, AbyssStyle.cardOpacity))
    readonly property color cardBorderColor: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.14 : 0.20)
    readonly property color plateDividerColor: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.16 : 0.22)

    readonly property color groupColor: "transparent"
    readonly property color groupBorderColor: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.22 : 0.28)

    // ── Header hover ──
    readonly property color headerHoverColor: Appearance.angelEverywhere
        ? Appearance.angel.colGlassCardHover
        : Appearance.regaliaEverywhere ? Appearance.regalia.surfacePlateHover
        : Appearance.zzzEverywhere ? Appearance.zzz.paperAlt
        : Appearance.alisEverywhere ? Appearance.alis.colLayer1Hover
        : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceHover
        : Appearance.colors.colLayer1Hover

    // ── Accent bar (left edge on expanded section) ──
    readonly property color accentColor: Appearance.angelEverywhere
        ? Appearance.angel.colPrimary
        : Appearance.regaliaEverywhere ? Appearance.regalia.onColor
        : Appearance.zzzEverywhere ? Appearance.zzz.accent
        : Appearance.alisEverywhere ? Appearance.alis.colAccent
        : Appearance.colors.colPrimary

    // ── Section title colors ──
    readonly property color titleExpandedColor: Appearance.angelEverywhere
        ? Appearance.angel.colText
        : Appearance.regaliaEverywhere ? Appearance.regalia.onColor
        : Appearance.zzzEverywhere ? Appearance.zzz.onColor
        : Appearance.alisEverywhere ? Appearance.alis.colText
        : Appearance.colors.colOnLayer0
    readonly property color titleCollapsedColor: Appearance.angelEverywhere
        ? Appearance.angel.colTextSecondary
        : Appearance.regaliaEverywhere ? Appearance.regalia.onMuted
        : Appearance.zzzEverywhere ? Appearance.colors.colOnLayer1
        : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary
        : Appearance.colors.colOnSurfaceVariant

    // ── Icon colors ──
    readonly property color iconExpandedColor: Appearance.angelEverywhere
        ? Appearance.angel.colPrimary
        : Appearance.regaliaEverywhere ? Appearance.regalia.hardwarePrimary
        : Appearance.zzzEverywhere ? Appearance.zzz.onSticker
        : Appearance.alisEverywhere ? Appearance.alis.colAccent
        : Appearance.colors.colPrimary
    readonly property color iconCollapsedColor: Appearance.angelEverywhere
        ? Appearance.angel.colTextMuted
        : Appearance.regaliaEverywhere ? Appearance.regalia.hardwareSecondary
        : Appearance.zzzEverywhere ? Appearance.zzz.onSecondary
        : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary
        : Appearance.colors.colOnSurfaceVariant

    // ── In-page task navigation ──
    // One quiet shared rail; native rectangles need no per-tab texture/blur.
    readonly property real taskTabPadding: 6 * Appearance.fontSizeScale
    readonly property real taskTabHeight: 40 * Appearance.fontSizeScale
    readonly property real taskTabRadius: 16 * Appearance.fontSizeScale
    readonly property real taskRailRadius: 22 * Appearance.fontSizeScale
    readonly property color taskRailBase: Appearance.colors.colLayer2Base
    readonly property color taskRailColor: Qt.alpha(taskRailBase, AbyssStyle.contentOpacity * .72)
    readonly property color taskTabSelectedBase: ColorUtils.mix(AbyssStyle.accent,
        Appearance.colors.colLayer1Base, .26)
    readonly property color taskTabSelectedColor: Qt.alpha(taskTabSelectedBase, AbyssStyle.contentOpacity)
    readonly property color taskTabHoverColor: Qt.alpha(AbyssStyle.accent, AbyssStyle.contentOpacity * .16)
    readonly property color taskTabPressedColor: Qt.alpha(AbyssStyle.accent, AbyssStyle.contentOpacity * .24)
    readonly property color taskTabInk: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, taskRailBase)
    readonly property color taskTabSelectedInk: ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, taskTabSelectedBase)
    readonly property color taskTabFocusColor: ColorUtils.ensureReadable(AbyssStyle.accent, taskRailBase, 3)

    // ── Navigation rail ──
    readonly property int navWidth: 180
    readonly property int navItemHeight: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.controlHeight : 34) * Appearance.fontSizeScale)
    readonly property int navCategorySpacing: Math.round((Appearance.regaliaEverywhere ? Appearance.regalia.tileGap + Appearance.regalia.controlGap : 10) * Appearance.fontSizeScale)
    readonly property int navItemSpacing: Appearance.regaliaEverywhere ? Appearance.regalia.controlGap : 2

    // One continuous theme-derived gradient across the flat Settings list.
    // No page owns a hard-coded icon color.
    function navigationIconColor(position: int, count: int, selected = false): color {
        const t = count <= 1 ? 0 : Math.max(0, Math.min(1, position / (count - 1)))
        const base = t <= 0.5
            ? ColorUtils.mix(Appearance.colors.colPrimary,
                Appearance.colors.colSecondary, 1 - t * 2)
            : ColorUtils.mix(Appearance.colors.colSecondary,
                Appearance.colors.colTertiary, 2 - t * 2)
        return selected
            ? ColorUtils.ensureReadable(
                ColorUtils.mix(base, Appearance.colors.colOnPrimaryContainer, 0.72),
                navSelectedColor,
                5.0
            )
            : ColorUtils.mix(base, Appearance.colors.colOnSurfaceVariant, 0.58)
    }
}
