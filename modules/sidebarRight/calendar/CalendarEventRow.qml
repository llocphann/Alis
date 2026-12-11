pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import "../../common/functions/MarkdownUtils.js" as MarkdownUtils
import qs.services
import QtQuick
import QtQuick.Layouts

// Compact event row for calendar views.
// Used in upcoming events list and day detail view.
// Supports both local (Events service) and external (CalendarSync) events.
Item {
    id: root

    required property var event
    property bool showDate: false
    property bool interactive: true

    signal clicked()

    implicitHeight: eventRow.implicitHeight + 10
    implicitWidth: parent?.width ?? 200
    activeFocusOnTab: root.interactive
    Accessible.role: root.interactive ? Accessible.Button : Accessible.StaticText
    Accessible.name: root.event?.title ?? Translation.tr("Event")
    Accessible.focusable: root.interactive
    Accessible.onPressAction: {
        if (root.interactive)
            root.clicked()
    }

    Keys.onPressed: event => {
        if (!root.interactive || event.isAutoRepeat
                || (event.key !== Qt.Key_Return
                    && event.key !== Qt.Key_Enter
                    && event.key !== Qt.Key_Space))
            return
        root.clicked()
        event.accepted = true
    }

    readonly property bool isExternal: (root.event?.source ?? "local") === "external"
    readonly property bool isAllDay: root.event?.allDay ?? false
    readonly property color dotColor: {
        if (root.isExternal) return root.event?.sourceColor ?? colPrimary
        // Local events use priority color
        switch (root.event?.priority ?? "normal") {
            case "high": return colError
            case "low": return colSubtext
            default: return colPrimary
        }
    }

    // Style tokens
    readonly property color colPrimary: Appearance.zzzEverywhere ? Appearance.zzz.accent
        : Appearance.angelEverywhere ? Appearance.angel.colPrimary
        : Appearance.alisEverywhere ? Appearance.alis.colPrimary : Appearance.colors.colPrimary
    readonly property color colText: Appearance.zzzEverywhere ? Appearance.zzz.ink
        : Appearance.angelEverywhere ? Appearance.angel.colText
        : Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colOnLayer1
    readonly property color colSubtext: Appearance.angelEverywhere ? Appearance.angel.colTextSecondary
        : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary : Appearance.colors.colSubtext
    readonly property color colError: Appearance.angelEverywhere ? Appearance.angel.colError
        : Appearance.alisEverywhere ? (Appearance.alis?.colError ?? Appearance.colors.colError)
        : Appearance.colors.colError
    readonly property color colCard: Appearance.angelEverywhere ? Appearance.angel.colGlassCard
        : Appearance.alisEverywhere ? Appearance.alis.colLayer1
        : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurface
        : Appearance.colors.colLayer1
    readonly property color colCardHover: Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
        : Appearance.alisEverywhere ? Appearance.alis.colLayer1Hover
        : Appearance.auroraEverywhere ? (Appearance.aurora?.colSubSurface ?? Appearance.colors.colLayer1Hover)
        : Appearance.colors.colLayer1Hover
    readonly property real cardRadius: Appearance.angelEverywhere ? Appearance.angel.roundingSmall
        : Appearance.alisEverywhere ? Appearance.alis.roundingSmall : Appearance.rounding.small

    Rectangle {
        id: bg
        anchors.fill: parent
        radius: root.cardRadius
        border.width: root.activeFocus && root.interactive ? 1 : 0
        border.color: root.colPrimary
        color: eventMA.containsMouse && root.interactive ? root.colCardHover : "transparent"

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
        }

        RowLayout {
            id: eventRow
            anchors.fill: parent
            anchors.margins: 5
            anchors.leftMargin: 8
            anchors.rightMargin: 8
            spacing: 10

            // Source color indicator
            Rectangle {
                Layout.preferredWidth: 4
                Layout.preferredHeight: parent.height - 8
                Layout.alignment: Qt.AlignVCenter
                radius: 2
                color: root.dotColor
            }

            // Event info
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1

                StyledText {
                    Layout.fillWidth: true
                    text: root.event?.title ?? ""
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.Medium
                    color: root.colText
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                // Source name for external events, or description for local
                // Agenda and Todo are independent; no link status is shown.
                StyledText {
                    Layout.fillWidth: true
                    visible: text !== ""
                    text: {
                        if (root.isExternal) return root.event?.sourceName ?? ""
                        return MarkdownUtils.stripMarkdownToPlain(root.event?.description ?? "", {
                            maxLines: 1,
                            joiner: " · "
                        })
                    }
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root.colSubtext
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            // Time display
            StyledText {
                Layout.alignment: Qt.AlignVCenter
                text: {
                    if (root.isAllDay) return Translation.tr("All day")
                    const d = new Date(root.event?.startDate ?? root.event?.dateTime ?? "")
                    if (isNaN(d.getTime())) return ""
                    const end = root.event?.endDate ? new Date(root.event.endDate) : null
                    const range = end && !isNaN(end.getTime())
                        ? Qt.formatTime(d, "HH:mm") + "–" + Qt.formatTime(end, "HH:mm")
                        : Qt.formatTime(d, "HH:mm")
                    if (root.showDate) {
                        const now = new Date()
                        const tomorrow = new Date(now)
                        tomorrow.setDate(tomorrow.getDate() + 1)
                        if (d.toDateString() === now.toDateString())
                            return Translation.tr("Today") + " " + range
                        if (d.toDateString() === tomorrow.toDateString())
                            return Translation.tr("Tomorrow") + " " + range
                        return Qt.formatDate(d, "dd/MM") + " " + range
                    }
                    return range
                }
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.family: Appearance.font.family.numbers
                color: root.colSubtext
            }
        }

        MouseArea {
            id: eventMA
            anchors.fill: parent
            hoverEnabled: root.interactive
            cursorShape: root.interactive ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (root.interactive) root.clicked()
        }
    }
}
