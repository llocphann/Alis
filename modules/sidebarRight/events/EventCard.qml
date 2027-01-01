pragma ComponentBehavior: Bound
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import "../../common/functions/MarkdownUtils.js" as MarkdownUtils
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Effects
import "EventsWindow.js" as UpcomingWindow

Item {
    id: root
    
    required property var event
    property bool isExternal: false
    property bool compactPresentation: false
    property bool mapExpanded: false
    readonly property string eventLocation: String(root.event?.location || root.event?.place || "").trim()
    readonly property bool mapFeatureEnabled: (Config.options?.calendar?.map?.enable ?? true)
        && (Config.options?.calendar?.map?.showInCalendar ?? true)
        && root.eventLocation.length > 0
    signal removeClicked()
    signal editClicked(var event)
    
    implicitHeight: cardWrapper.implicitHeight
        + cardWrapper.anchors.topMargin + cardWrapper.anchors.bottomMargin
    activeFocusOnTab: !root.isExternal
    Accessible.role: root.isExternal ? Accessible.StaticText : Accessible.Button
    Accessible.name: root.event?.title ?? Translation.tr("Event")
    Accessible.focusable: !root.isExternal
    Accessible.onPressAction: {
        if (!root.isExternal)
            root.editClicked(root.event)
    }

    Keys.onPressed: event => {
        if (root.isExternal || event.isAutoRepeat
                || (event.key !== Qt.Key_Return
                    && event.key !== Qt.Key_Enter
                    && event.key !== Qt.Key_Space))
            return
        root.editClicked(root.event)
        event.accepted = true
    }
    
    // Style tokens
    readonly property color colPrimary: Appearance.colors.colPrimary
    readonly property color colText: Appearance.colors.colOnLayer1
    readonly property color colSubtext: Appearance.colors.colSubtext
    readonly property color colError: Appearance.colors.colError
    readonly property color colBadge: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.90)

    // Stepped Abyss tonal surface for compactPresentation (harmonizes with CalendarYearProgress & WeatherPopupContent)
    readonly property bool _abyss: Config.options?.panelFamily === "abyss"
    readonly property color _baseLayer: Qt.color(Appearance.colors.colLayer1Base).valid
        ? Appearance.colors.colLayer1Base
        : Appearance.colors.colLayer1
    readonly property bool _isDark: Qt.color(_baseLayer).hslLightness < 0.52
    readonly property real _tonalDir: Qt.color(_baseLayer).hslLightness > 0.86 ? -1 : 1
    readonly property color _compactCardSurface: _abyss
        ? ColorUtils.applyAlpha(
            ColorUtils.mix(
                ColorUtils.tonalStep(_baseLayer, _tonalDir * 0.024, 1.05),
                AbyssStyle.accent,
                0.92
            ),
            Math.max(0.88, AbyssStyle.cardOpacity)
        )
        : Appearance.colors.colLayer1
    readonly property color _compactCardHover: ColorUtils.tonalStep(
        ColorUtils.applyAlpha(_compactCardSurface, 1.0),
        _tonalDir * 0.032,
        1.06
    )
    readonly property color _compactInk: _abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, _compactCardSurface, 5.5)
        : root.colText
    readonly property color _compactMuted: _abyss
        ? ColorUtils.readableSubtext(_compactInk, _compactCardSurface, 0.72)
        : root.colSubtext
    readonly property color _compactAccent: ColorUtils.adaptAccent(
        _abyss ? AbyssStyle.accent : root.colPrimary,
        _compactCardSurface,
        4.5
    )

    // Source color for external events, priority color for local
    readonly property color indicatorColor: {
        if (root.isExternal) return root.event?.sourceColor ?? (root.compactPresentation ? root._compactAccent : root.colPrimary)
        switch (root.event?.priority ?? "normal") {
            case "high": return root.colError
            case "low": return root.compactPresentation ? root._compactMuted : root.colSubtext
            default: return root.compactPresentation ? root._compactAccent : root.colPrimary
        }
    }
    // Contrast-guaranteed accent for compact glyphs, LIVE badges, and external ICS labels
    readonly property color _readableIndicatorColor: root.compactPresentation
        ? ColorUtils.adaptAccent(root.indicatorColor, root._compactCardSurface, 4.5)
        : root.indicatorColor
    readonly property date eventDate: new Date(event.startDate || event.dateTime || "")
    readonly property date eventEndDate: event?.endDate
        ? new Date(event.endDate) : new Date("")
    readonly property bool isToday: {
        if (root.event?._dayOffset !== undefined)
            return Number(root.event._dayOffset) === 0
        const now = DateTime.todayDate
        return now.toDateString() === root.eventDate.toDateString()
    }
    readonly property bool isAllDay: root.event?.allDay ?? false
    readonly property bool isPast: {
        if (root.isAllDay) {
            if (!isNaN(root.eventEndDate.getTime()))
                return root.eventEndDate <= DateTime.minuteDate
            if (isNaN(root.eventDate.getTime()))
                return false
            const nextDay = new Date(
                root.eventDate.getFullYear(),
                root.eventDate.getMonth(),
                root.eventDate.getDate() + 1,
                0, 0, 0, 0
            )
            return nextDay <= DateTime.minuteDate
        }
        return UpcomingWindow.eventIsPast(
            root.eventDate, root.eventEndDate, DateTime.minuteDate)
    }
    readonly property bool isLive: !root.isAllDay && !root.isPast
        && !isNaN(root.eventDate.getTime())
        && DateTime.minuteDate >= root.eventDate
        && !isNaN(root.eventEndDate.getTime())
        && DateTime.minuteDate < root.eventEndDate
    readonly property string compactStatusCue: {
        if (!root.compactPresentation || root.isAllDay || isNaN(root.eventDate.getTime()))
            return ""
        if (root.isLive)
            return Translation.tr("LIVE")
        if (!root.isToday)
            return ""
        if (root.isPast)
            return Translation.tr("Ended")
        const diffMins = Math.round((root.eventDate.getTime() - DateTime.minuteDate.getTime()) / 60000)
        if (diffMins <= 0 || diffMins >= 1440)
            return ""
        if (diffMins < 60)
            return Translation.tr("in %1m").arg(diffMins)
        const h = Math.floor(diffMins / 60)
        const m = diffMins % 60
        return m > 0 ? Translation.tr("in %1h %2m").arg(h).arg(m) : Translation.tr("in %1h").arg(h)
    }
    // Passive hover tracking is shared by metadata, but the close action
    // independently tracks just its own small hit area.
    HoverHandler { id: cardHover }

    StyledRectangularShadow {
        target: cardBg
        // Default card mode has shadow visible: true
        visible: !root.compactPresentation
    }
    
    Rectangle {
        id: cardBg
        anchors.fill: parent
        radius: root.compactPresentation ? 11 : Appearance.rounding.small
        // The Calendar's compact tile uses stepped borderless Abyss tonal
        // elevation; other EventCard owners preserve their Material treatment.
        color: root.compactPresentation
            ? (cardHover.hovered && !root.isExternal
                ? root._compactCardHover
                : root._compactCardSurface)
            : (editMA.containsMouse && !root.isExternal
                ? Appearance.colors.colLayer2Hover
                : (Appearance.m3colors?.m3surfaceContainerHigh ?? Appearance.colors.colLayer2))
        border.width: root.activeFocus && !root.isExternal
            ? 2
            : (root.compactPresentation ? (root.isLive ? 1 : 0) : 1)
        border.color: root.activeFocus && !root.isExternal
            ? root.colPrimary
            : (root.compactPresentation && root.isLive
                ? ColorUtils.applyAlpha(root._readableIndicatorColor, 0.36)
                : ColorUtils.transparentize(Appearance.colors.colOutlineVariant,
                    root.compactPresentation ? 0.84 : 0.72))
        Behavior on color {
            enabled: Appearance.animationsEnabled
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
        
        // Indicator spine (floating sculpted capsule in compact mode, edge stripe in sidebar)
        Rectangle {
            anchors.left: parent.left
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.leftMargin: root.compactPresentation ? 5 : 0
            anchors.topMargin: root.compactPresentation ? 7 : 0
            anchors.bottomMargin: root.compactPresentation ? 7 : 0
            width: root.compactPresentation ? 3 : 4
            radius: root.compactPresentation ? 1.5 : parent.radius
            color: root._readableIndicatorColor
            opacity: (root.compactPresentation && root.isPast) ? 0.45 : 1.0
        }
        
        ColumnLayout {
            id: cardWrapper
            anchors.fill: parent
            anchors.topMargin: root.compactPresentation ? 5 : 12
            anchors.bottomMargin: root.compactPresentation ? 5 : 12
            anchors.rightMargin: root.compactPresentation ? 5 : 12
            anchors.leftMargin: root.compactPresentation ? 13 : 16
            spacing: (root.mapExpanded && root.mapFeatureEnabled) ? 6 : 0

        RowLayout {
            id: cardContent
            Layout.fillWidth: true
            spacing: root.compactPresentation ? 7 : 12
            
            // Category / source icon (modern squircle in compact mode, circular in sidebar)
            Rectangle {
                Layout.preferredWidth: root.compactPresentation ? 24 : 40
                Layout.preferredHeight: root.compactPresentation ? 24 : 40
                Layout.alignment: Qt.AlignVCenter
                radius: root.compactPresentation ? 8 : width / 2
                opacity: (root.compactPresentation && root.isPast) ? 0.72 : 1.0
                color: ColorUtils.applyAlpha(root._readableIndicatorColor, root.compactPresentation ? (root._isDark ? 0.17 : 0.14) : 0.15)
                
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: root.isExternal ? "cloud_sync" : Events.getCategoryIcon(root.event.category)
                    iconSize: root.compactPresentation ? 14 : 20
                    color: root._readableIndicatorColor
                }
            }
            
            // Event info
            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: root.compactPresentation ? 1.5 : 4
                
                StyledText {
                    objectName: "eventCardTitleText"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.event?.title ?? ""
                    font.pixelSize: root.compactPresentation
                        ? Appearance.font.pixelSize.small
                        : Appearance.font.pixelSize.normal
                    font.weight: root.compactPresentation
                        ? (root.isPast ? Font.Medium : Font.DemiBold)
                        : Font.Medium
                    color: root.compactPresentation
                        ? (root.isPast ? root._compactMuted : root._compactInk)
                        : root.colText
                    elide: Text.ElideRight
                }
                
                // Location row + paired Map toggle pill (prevents crowding time/LIVE/category chips)
                RowLayout {
                    id: locationRow
                    objectName: "eventCardLocationRow"
                    visible: root.eventLocation.length > 0
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 4

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: "location_on"
                        iconSize: root.compactPresentation ? 11 : 13
                        color: root.compactPresentation
                            ? (root.isPast ? root._compactMuted : root._compactAccent)
                            : root.colPrimary
                    }

                    StyledText {
                        id: locationText
                        objectName: "eventCardLocationText"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        text: root.eventLocation
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: root.compactPresentation ? root._compactMuted : root.colSubtext
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }

                    // Location / Map preview toggle pill paired directly with the location row
                    RippleButton {
                        id: mapTogglePill
                        objectName: "eventCardMapToggle"
                        visible: root.mapFeatureEnabled
                        Layout.alignment: Qt.AlignVCenter
                        Layout.fillWidth: false
                        implicitHeight: Math.max(20, mapToggleRow.implicitHeight + 4)
                        implicitWidth: mapToggleRow.implicitWidth + 12
                        buttonRadius: implicitHeight / 2
                        toggled: root.mapExpanded
                        colBackground: root.compactPresentation
                            ? ColorUtils.applyAlpha(root._compactAccent, root._isDark ? 0.16 : 0.12)
                            : ColorUtils.transparentize(root.colPrimary, 0.88)
                        colBackgroundHover: root.compactPresentation
                            ? ColorUtils.applyAlpha(root._compactAccent, root._isDark ? 0.26 : 0.20)
                            : ColorUtils.transparentize(root.colPrimary, 0.78)
                        colBackgroundToggled: Appearance.colors.colPrimaryContainer
                        colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                        onClicked: root.mapExpanded = !root.mapExpanded
                        contentItem: Item {
                            Row {
                                id: mapToggleRow
                                anchors.centerIn: parent
                                spacing: 3
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "map"
                                    iconSize: 12
                                    color: mapTogglePill.toggled
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : (root.compactPresentation ? root._compactAccent : root.colPrimary)
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.mapExpanded ? Translation.tr("Hide") : Translation.tr("Map")
                                    font.pixelSize: Math.max(10, Appearance.font.pixelSize.smallest - 1)
                                    font.weight: Font.Medium
                                    color: mapTogglePill.toggled
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : (root.compactPresentation ? root._compactAccent : root.colPrimary)
                                }
                            }
                        }
                        StyledToolTip { text: root.eventLocation }
                    }
                }

                // Description (Agenda and Todo are independent).
                // Renders Markdown cleanly when present (headings, checklists, bold/italic/code, links).
                StyledText {
                    id: descriptionText
                    objectName: "eventCardDescriptionText"
                    readonly property string rawDescription: {
                        const desc = String(root.event?.description ?? "").trim()
                        if (desc.length > 0 && desc !== root.eventLocation)
                            return String(root.event?.description ?? "")
                        return ""
                    }
                    readonly property bool hasMarkdown: MarkdownUtils.hasMarkdownSyntax(rawDescription)
                    readonly property string renderedDescription: hasMarkdown
                        ? MarkdownUtils.formatNotificationMarkdown(rawDescription, {
                            maxLines: root.compactPresentation ? 2 : 5,
                            styledMarkers: true,
                            eventTitle: String(root.event?.title ?? ""),
                            accentColor: (root.compactPresentation ? root._compactAccent : root.colPrimary).toString(),
                            mutedColor: (root.compactPresentation ? root._compactMuted : root.colSubtext).toString(),
                            codeBgColor: ColorUtils.transparentize(Appearance.colors.colOnLayer1, 0.88).toString()
                        })
                        : rawDescription.trim()
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: renderedDescription.length > 0
                    textFormat: hasMarkdown ? Text.RichText : Text.PlainText
                    text: hasMarkdown ? renderedDescription : rawDescription
                    font.pixelSize: root.compactPresentation ? Appearance.font.pixelSize.smallest : Appearance.font.pixelSize.small
                    color: root.compactPresentation ? root._compactMuted : root.colSubtext
                    elide: hasMarkdown ? Text.ElideNone : Text.ElideRight
                    maximumLineCount: hasMarkdown ? (root.compactPresentation ? 3 : 8) : 2
                    wrapMode: Text.WordWrap
                    clip: true
                    onLinkActivated: link => {
                        const s = String(link || "")
                        if (/^https?:\/\//i.test(s))
                            Qt.openUrlExternally(s)
                    }
                }
                
                RowLayout {
                    id: metaRow
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: root.compactPresentation ? 4 : 8
                    
                    // Date/time capsule (tabular numerals + live indicator dot when in progress)
                    Rectangle {
                        id: dateTimeCapsule
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumWidth: dateTimeRow.implicitWidth + 10
                        Layout.preferredWidth: dateTimeRow.implicitWidth + 10
                        implicitHeight: dateTimeRow.implicitHeight + (root.compactPresentation ? 4 : 6)
                        implicitWidth: dateTimeRow.implicitWidth + 10
                        radius: height / 2
                        clip: true
                        color: root.compactPresentation
                            ? (root.isLive
                                ? ColorUtils.applyAlpha(root._readableIndicatorColor, root._isDark ? 0.22 : 0.18)
                                : (root.isToday && !root.isPast)
                                    ? ColorUtils.applyAlpha(root._compactAccent, root._isDark ? 0.15 : 0.12)
                                    : ColorUtils.applyAlpha(root._compactInk, root._isDark ? 0.08 : 0.06))
                            : (root.isToday
                                ? ColorUtils.transparentize(root.colPrimary, 0.85)
                                : root.colBadge)
                        
                        RowLayout {
                            id: dateTimeRow
                            anchors.verticalCenter: parent.verticalCenter
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.leftMargin: 5
                            anchors.rightMargin: 5
                            spacing: root.compactPresentation ? 3 : 4
                            
                            Rectangle {
                                visible: root.compactPresentation && root.isLive
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: 5
                                Layout.preferredHeight: 5
                                radius: 2.5
                                color: root._readableIndicatorColor
                            }

                            MaterialSymbol {
                                visible: !(root.compactPresentation && root.isLive)
                                text: "schedule"
                                iconSize: root.compactPresentation ? 11 : 12
                                color: root.compactPresentation
                                    ? ((root.isToday && !root.isPast) ? root._compactAccent : root._compactMuted)
                                    : (root.isToday ? root.colPrimary : root.colSubtext)
                            }
                            
                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: {
                                    if (root.isAllDay) return Translation.tr("All day")
                                    const start = Qt.formatTime(root.eventDate, "HH:mm")
                                    const range = !isNaN(root.eventEndDate.getTime())
                                        ? start + "–" + Qt.formatTime(root.eventEndDate, "HH:mm")
                                        : start
                                    // Calendar headings already identify the day.
                                    if (root.compactPresentation) return range
                                    if (root.isToday) return Translation.tr("Today") + " " + range
                                    const now = new Date()
                                    const tomorrow = new Date(now)
                                    tomorrow.setDate(tomorrow.getDate() + 1)
                                    if (root.eventDate.toDateString() === tomorrow.toDateString()) {
                                        return Translation.tr("Tomorrow") + " " + range
                                    }
                                    return Qt.formatDate(root.eventDate, "dd/MM") + " " + range
                                }
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                font.family: Appearance.font.family.numbers
                                font.features: ({ "tnum": 1 })
                                color: root.compactPresentation
                                    ? (root.isLive ? root._readableIndicatorColor : ((root.isToday && !root.isPast) ? root._compactAccent : root._compactMuted))
                                    : (root.isToday ? root.colPrimary : root.colSubtext)
                            }
                        }
                    }
                    
                    // Crisp LIVE badge right beside the time capsule for ongoing events
                    Rectangle {
                        id: liveBadge
                        objectName: "eventCardLiveBadge"
                        visible: root.compactPresentation && root.isLive
                        Layout.alignment: Qt.AlignVCenter
                        implicitHeight: Math.max(16, liveCueText.implicitHeight + 4)
                        implicitWidth: liveCueText.implicitWidth + 8
                        radius: height / 2
                        color: ColorUtils.applyAlpha(root._readableIndicatorColor, root._isDark ? 0.22 : 0.16)

                        StyledText {
                            id: liveCueText
                            anchors.centerIn: parent
                            text: root.compactStatusCue
                            color: root._readableIndicatorColor
                            font {
                                pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 2)
                                weight: Font.Bold
                                letterSpacing: 0.4
                            }
                        }
                    }

                    // Quiet relative countdown / ended cue beside the time capsule (yields to hover category chip)
                    StyledText {
                        id: relativeCue
                        objectName: "eventCardRelativeCue"
                        visible: root.compactPresentation && !root.isLive
                            && root.compactStatusCue.length > 0
                            && !(cardHover.hovered || root.activeFocus)
                            && (metaRow.width <= 0 || metaRow.width >= dateTimeCapsule.implicitWidth + 28)
                        Layout.alignment: Qt.AlignVCenter
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: Math.ceil(implicitWidth) + 2
                        Layout.maximumWidth: Math.ceil(implicitWidth) + 2
                        elide: Text.ElideRight
                        text: root.compactStatusCue
                        color: root._compactMuted
                        font {
                            pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                            weight: Font.Medium
                            family: Appearance.font.family.numbers
                            features: ({ "tnum": 1 })
                        }
                    }

                    // Source / category badge: only reveal on card hover/focus
                    // inside the compact Calendar Popup (no blank chip at rest).
                    Rectangle {
                        id: categoryBadge
                        readonly property real _compactRemaining: metaRow.width
                            - (dateTimeCapsule.implicitWidth + (liveBadge.visible ? liveBadge.implicitWidth + 4 : 0) + 4)
                        visible: (!root.compactPresentation || cardHover.hovered || root.activeFocus)
                            && (!root.compactPresentation || metaRow.width <= 0 || _compactRemaining >= 34)
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumWidth: categoryText.implicitWidth + 12
                        Layout.preferredWidth: categoryText.implicitWidth + 12
                        implicitHeight: categoryText.implicitHeight + (root.compactPresentation ? 4 : 6)
                        implicitWidth: categoryText.implicitWidth + 12
                        radius: height / 2
                        clip: true
                        color: root.isExternal
                            ? ColorUtils.transparentize(root._readableIndicatorColor, 0.85)
                            : (root.compactPresentation
                                ? ColorUtils.applyAlpha(root._compactInk, root._isDark ? 0.08 : 0.06)
                                : root.colBadge)
                        
                        StyledText {
                            id: categoryText
                            anchors.centerIn: parent
                            width: Math.max(0, parent.width - 12)
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: {
                                if (root.isExternal) return root.event?.sourceName ?? Translation.tr("External")
                                switch (root.event?.category ?? "general") {
                                    case "birthday": return Translation.tr("Birthday")
                                    case "meeting": return Translation.tr("Meeting")
                                    case "deadline": return Translation.tr("Deadline")
                                    case "reminder": return Translation.tr("Reminder")
                                    default: return Translation.tr("General")
                                }
                            }
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: root.isExternal
                                ? root._readableIndicatorColor
                                : (root.compactPresentation ? root._compactMuted : root.colSubtext)
                        }
                    }

                    Item {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                    }
                }
            }
            
            // A small reserved action area avoids card reflow. Its close icon
            // appears only when the pointer reaches this particular corner,
            // not when hovering the title/time or the rest of the card.
            RippleButton {
                Layout.preferredWidth: root.compactPresentation ? 26 : 32
                Layout.preferredHeight: root.compactPresentation ? 26 : 32
                buttonText: Translation.tr("Remove")
                buttonRadius: root.compactPresentation ? 13 : 16
                visible: !root.isExternal
                opacity: !root.compactPresentation || removeHover.hovered
                    || activeFocus ? 1 : 0
                HoverHandler { id: removeHover }
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: 100 }
                }
                colBackground: "transparent"
                colBackgroundHover: root.compactPresentation
                    ? ColorUtils.applyAlpha(root.colError, root._isDark ? 0.18 : 0.14)
                    : Appearance.colors.colLayer1Hover
                onClicked: root.removeClicked()
                
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "close"
                    iconSize: root.compactPresentation ? 14 : 16
                    color: (root.compactPresentation && removeHover.hovered)
                        ? root.colError
                        : (root.compactPresentation ? root._compactMuted : root.colSubtext)
                }
                
                StyledToolTip {
                    text: Translation.tr("Remove")
                }
            }
        }

        Loader {
            id: cardMapLoader
            objectName: "eventCardRouteMapLoader"
            Layout.fillWidth: true
            Layout.preferredHeight: active ? (item ? item.implicitHeight : 148) : 0
            visible: active
            active: root.mapExpanded && root.mapFeatureEnabled
            sourceComponent: AlisRouteMap {
                width: cardMapLoader.width
                compact: true
                location: root.eventLocation
                eventStartIso: root.isAllDay ? "" : String(root.event?.startDate || root.event?.dateTime || "")
            }
        }
        }
        
         // Click to edit (local only)
        MouseArea {
            id: editMA
            anchors.fill: parent
            z: -1
            hoverEnabled: !root.isExternal
            cursorShape: root.isExternal ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: {
                if (!root.isExternal) root.editClicked(root.event)
            }
        }
    }
}
