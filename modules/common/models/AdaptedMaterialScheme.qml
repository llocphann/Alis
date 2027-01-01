import QtQuick
import qs.modules.common
import qs.modules.common.functions

/**
 * Material color scheme adapted to a given color. It's incomplete but enough for what we need...
 */
QtObject {
    id: root
    required property color color
    readonly property bool colorIsDark: color.hslLightness < 0.5
    readonly property real _surfaceMix: Appearance.m3colors.darkmode
        ? (colorIsDark ? 0.60 : 0.72)
        : 0.76
    readonly property color _solidLayer0: ColorUtils.applyAlpha(
        ColorUtils.mix(Appearance.colors.colLayer0Base, root.color, _surfaceMix), 1.0)
    readonly property color _solidLayer1: ColorUtils.applyAlpha(
        ColorUtils.mix(Appearance.colors.colLayer1Base, root.color, _surfaceMix), 1.0)

    property color colLayer0: ColorUtils.mix(Appearance.colors.colLayer0, root.color, _surfaceMix)
    property color colLayer1: ColorUtils.mix(Appearance.colors.colLayer1, root.color, _surfaceMix)
    property color colOnLayer0: ColorUtils.ensureReadable(
        ColorUtils.mix(Appearance.colors.colOnLayer0, root.color, Appearance.m3colors.darkmode ? 0.78 : 0.90),
        _solidLayer0,
        5.5
    )
    property color colOnLayer1: ColorUtils.ensureReadable(
        ColorUtils.mix(Appearance.colors.colOnLayer1, root.color, Appearance.m3colors.darkmode ? 0.78 : 0.90),
        _solidLayer1,
        5.5
    )
    property color colSubtext: ColorUtils.ensureReadable(
        ColorUtils.mix(Appearance.colors.colSubtext, root.color, Appearance.m3colors.darkmode ? 0.75 : 0.88),
        _solidLayer0,
        4.5
    )
    property color colPrimary: ColorUtils.ensureReadable(
        ColorUtils.mix(ColorUtils.adaptToAccent(Appearance.colors.colPrimary, root.color), root.color, 0.65),
        _solidLayer0,
        4.5
    )
    property color colPrimaryHover: ColorUtils.mix(colPrimary, _solidLayer1, 0.85)
    property color colPrimaryActive: ColorUtils.mix(colPrimary, _solidLayer1, 0.70)
    property color colSecondary: ColorUtils.ensureReadable(
        ColorUtils.mix(ColorUtils.adaptToAccent(Appearance.colors.colSecondary, root.color), root.color, 0.65),
        _solidLayer0,
        4.5
    )
    property color colSecondaryContainer: ColorUtils.mix(Appearance.colors.colSecondaryContainer, root.color, 0.35)
    property color colSecondaryContainerHover: ColorUtils.mix(Appearance.colors.colSecondaryContainerHover, root.color, 0.45)
    property color colSecondaryContainerActive: ColorUtils.mix(Appearance.colors.colSecondaryContainerActive, root.color, 0.55)
    property color colOnPrimary: ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, colPrimary, 4.5)
    property color colOnSecondaryContainer: ColorUtils.ensureReadable(
        Appearance.colors.colOnSecondaryContainer,
        ColorUtils.applyAlpha(colSecondaryContainer, 1.0),
        4.5
    )
}
