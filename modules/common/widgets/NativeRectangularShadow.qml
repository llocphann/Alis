pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects

// Native Qt 6.9+ SDF rectangular shadow loaded lazily by StyledRectangularShadow
// and ConnectedSurfaceFrame so Qt 6.8 hosts fall back cleanly without parse errors.
RectangularShadow {
}
