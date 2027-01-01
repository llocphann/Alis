pragma ComponentBehavior: Bound
import qs
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Qt5Compat.GraphicalEffects
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import "root:services"
import qs.services.deferred
import qs.services

Item {
    id: root

    readonly property bool abyssMode: Config.options?.panelFamily === "abyss"
    readonly property color _baseCanvas: Appearance.colors.colLayer1Base
    readonly property bool _isLightSurface: Qt.color(root._baseCanvas).hslLightness > 0.52
    readonly property int _stepDir: root._isLightSurface
        ? (Qt.color(root._baseCanvas).hslLightness > 0.86 ? -1 : 1)
        : 1

    // Stepped solid tonal tokens (~2.0%-2.2% HSL per tier, Dark/Light WCAG >= 5.0)
    readonly property color panelBg: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.014, 1.03)
    readonly property color cardBg: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.032, 1.05)
    readonly property color cardBgHover: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.058, 1.07)
    readonly property color heroBg: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.044, 1.06)
    readonly property color heroBgHover: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.070, 1.08)
    readonly property color chipBg: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.048, 1.06)
    readonly property color chipBgHover: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.074, 1.08)
    readonly property color accentFill: ColorUtils.ensureContrastSurface(Appearance.colors.colPrimary, !root._isLightSurface, 5.15)
    readonly property color accentFillHover: ColorUtils.tonalStep(root.accentFill, root._isLightSurface ? -0.04 : 0.04, 1.04)
    readonly property color accentInk: ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, root.accentFill, 5.1)
    readonly property color inkPrimary: ColorUtils.ensureReadable(Appearance.colors.colOnSurface, root.cardBg, 5.4)
    readonly property color inkSecondary: ColorUtils.ensureReadable(Appearance.colors.colOnSurfaceVariant, root.cardBg, 4.5)
    readonly property color hairline: Qt.alpha(Appearance.colors.colOutlineVariant, root._isLightSurface ? 0.45 : 0.30)

    readonly property var boards: {
        const result = [
            { key: "local", topic: "", label: Translation.tr("Local"), icon: "place" },
            { key: "top", topic: "", label: Translation.tr("Top"), icon: "trending_up" }
        ]
        const topicMeta = {
            "WORLD": { label: Translation.tr("World"), icon: "public" },
            "NATION": { label: Translation.tr("Nation"), icon: "flag" },
            "BUSINESS": { label: Translation.tr("Business"), icon: "monitoring" },
            "TECHNOLOGY": { label: Translation.tr("Tech"), icon: "memory" },
            "ENTERTAINMENT": { label: Translation.tr("Culture"), icon: "movie" },
            "SCIENCE": { label: Translation.tr("Science"), icon: "science" },
            "SPORTS": { label: Translation.tr("Sports"), icon: "sports_soccer" },
            "HEALTH": { label: Translation.tr("Health"), icon: "health_and_safety" }
        }
        NewsService.topics.forEach(t => {
            const meta = topicMeta[t]
            result.push({
                key: "topic",
                topic: t,
                label: meta ? meta.label : t,
                icon: meta ? meta.icon : "article"
            })
        })
        return result
    }

    readonly property string configMode: Config.options?.sidebar?.news?.mode ?? "local"
    readonly property string configTopic: Config.options?.sidebar?.news?.topic ?? "WORLD"
    readonly property int currentBoardIndex: {
        for (let i = 0; i < boards.length; i++) {
            if (boards[i].key === configMode && (configMode !== "topic" || boards[i].topic === configTopic))
                return i
        }
        return 0
    }
    readonly property var activeBoard: boards[currentBoardIndex] ?? boards[0]

    function sourceAccentColor(sourceName: string): color {
        const s = String(sourceName ?? "")
        let h = 0
        for (let i = 0; i < s.length; ++i)
            h = ((h << 5) - h + s.charCodeAt(i)) | 0
        const palette = [
            Appearance.colors.colPrimary,
            Appearance.colors.colSecondary,
            Appearance.colors.colTertiary,
            ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colTertiary, 0.5)
        ]
        return palette[Math.abs(h) % palette.length]
    }

    function sourceMonogram(sourceName: string): string {
        const clean = String(sourceName ?? "").trim()
        if (!clean)
            return "N"
        const parts = clean.split(/\s+/).filter(Boolean)
        if (parts.length >= 2)
            return (parts[0][0] + parts[1][0]).toUpperCase()
        return clean.slice(0, 2).toUpperCase()
    }

    function fetchCurrent() {
        NewsService.fetch(root.configMode, root.configTopic)
    }

    function refreshCurrent() {
        NewsService.refresh(root.configMode, root.configTopic)
    }

    Component.onCompleted: {
        if (root.visible)
            fetchCurrent()
    }
    onVisibleChanged: {
        if (root.visible && !NewsService.loading
                && (NewsService.activeFeedKey !== NewsService.feedUrl(root.configMode, root.configTopic)
                    || (NewsService.articles.length === 0 && NewsService.lastError.length === 0))) {
            root.fetchCurrent()
        }
    }
    Connections {
        target: NewsService
        function onLocalCityChanged() {
            if (root.visible && root.configMode === "local")
                root.fetchCurrent()
        }
    }

    // Reusable publisher badge (favicon with crisp tinted monogram fallback)
    component SourceAvatarBadge: Rectangle {
        id: badge
        property string sourceName: ""
        property string faviconUrl: ""
        property int badgeSize: 20

        readonly property color tint: root.sourceAccentColor(badge.sourceName)
        readonly property color badgeBg: ColorUtils.ensureContrastSurface(badge.tint, !root._isLightSurface, 5.05)
        readonly property color badgeInk: ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, badge.badgeBg, 5.0)

        implicitWidth: badgeSize
        implicitHeight: badgeSize
        width: badgeSize
        height: badgeSize
        radius: Math.round(badgeSize * 0.34)
        color: favImg.status === Image.Ready ? (root._isLightSurface ? Appearance.colors.colLayer0Base : ColorUtils.tonalStep(root.cardBg, 0.08, 1.05)) : badge.badgeBg
        border.width: favImg.status === Image.Ready ? 1 : 0
        border.color: root.hairline
        clip: true

        Image {
            id: favImg
            anchors.fill: parent
            anchors.margins: 2
            source: badge.faviconUrl
            asynchronous: true
            cache: true
            smooth: true
            mipmap: true
            fillMode: Image.PreserveAspectFit
            sourceSize: Qt.size(badge.badgeSize * 2, badge.badgeSize * 2)
            visible: status === Image.Ready
        }

        StyledText {
            anchors.centerIn: parent
            visible: favImg.status !== Image.Ready
            text: root.sourceMonogram(badge.sourceName)
            font.pixelSize: Math.max(8, Math.round(badge.badgeSize * 0.44))
            font.weight: Font.Bold
            color: badge.badgeInk
        }
    }

    Rectangle {
        id: newsRootSurface
        visible: root.abyssMode
        anchors.fill: parent
        anchors.margins: 0
        radius: Appearance.rounding.normal
        color: root.panelBg
        border.width: 1
        border.color: root.hairline
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.abyssMode ? 10 : 8
        spacing: 8

        // Editorial Masthead Row: active board + location/count + refresh button
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 28
                implicitHeight: 28
                radius: 9
                color: Qt.alpha(root.accentFill, root._isLightSurface ? 0.14 : 0.18)

                MaterialSymbol {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: root.activeBoard?.icon ?? "newspaper"
                    iconSize: 16
                    fill: 1
                    color: Appearance.colors.colPrimary
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 0

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.configMode === "local" && NewsService.localCity.length > 0
                        ? NewsService.localCity
                        : (root.activeBoard?.label ?? Translation.tr("News"))
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.DemiBold
                    font.family: Appearance.font.family.title
                    color: root.inkPrimary
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: NewsService.articles.length > 0
                    text: NewsService.articles.length + " " + Translation.tr("stories")
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root.inkSecondary
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }
            }

            RippleButton {
                objectName: "newsRefreshButton"
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 30
                implicitHeight: 30
                buttonRadius: 15
                enabled: !NewsService.loading
                colBackground: root.chipBg
                colBackgroundHover: root.chipBgHover
                onClicked: root.refreshCurrent()

                contentItem: Item {
                    MaterialSymbol {
                        id: refreshIcon
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: "refresh"
                        iconSize: 16
                        color: root.inkPrimary

                        RotationAnimation on rotation {
                            running: root.visible && NewsService.loading && GlobalStates.sidebarLeftOpen && Appearance.animationsEnabled
                            from: 0
                            to: 360
                            duration: 1000
                            loops: Animation.Infinite
                            onRunningChanged: if (!running) refreshIcon.rotation = 0
                        }
                    }
                }

                StyledToolTip { text: Translation.tr("Refresh") }
            }
        }

        // Icon + Label Category Board Selector
        StyledFlickable {
            id: boardFlickable
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: boardRow.implicitHeight
            contentWidth: boardRow.implicitWidth
            flickableDirection: Flickable.HorizontalFlick
            showVerticalScrollBar: false
            clip: true

            function ensureCurrentBoardVisible(): void {
                const idx = root.currentBoardIndex
                if (idx < 0 || idx >= boardRepeater.count)
                    return
                const item = boardRepeater.itemAt(idx)
                if (!item || boardFlickable.width <= 0)
                    return
                const maxX = Math.max(0, boardFlickable.contentWidth - boardFlickable.width)
                if (maxX <= 0)
                    return
                if (item.x < boardFlickable.contentX)
                    boardFlickable.contentX = Math.max(0, item.x - 4)
                else if (item.x + item.width > boardFlickable.contentX + boardFlickable.width)
                    boardFlickable.contentX = Math.min(maxX, item.x + item.width - boardFlickable.width + 4)
            }

            onWidthChanged: ensureCurrentBoardVisible()
            Connections {
                target: root
                function onCurrentBoardIndexChanged(): void { boardFlickable.ensureCurrentBoardVisible() }
            }

            WheelHandler {
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const maxX = Math.max(0, boardFlickable.contentWidth - boardFlickable.width)
                    if (maxX <= 0)
                        return
                    const delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                        ? event.angleDelta.x : event.angleDelta.y
                    if (delta === 0)
                        return
                    const step = Math.abs(delta) >= 120 ? 56 : 28
                    boardFlickable.contentX = Math.max(0, Math.min(maxX, boardFlickable.contentX - (delta / 120) * step))
                    event.accepted = true
                }
            }

            RowLayout {
                id: boardRow
                spacing: 5

                Repeater {
                    id: boardRepeater
                    model: root.boards
                    delegate: RippleButton {
                        id: boardChip
                        required property var modelData
                        required property int index

                        toggled: root.currentBoardIndex === index
                        implicitWidth: boardChipRow.implicitWidth + 18
                        implicitHeight: 28
                        buttonRadius: 14
                        colBackground: root.chipBg
                        colBackgroundHover: root.chipBgHover
                        colBackgroundToggled: root.accentFill
                        colBackgroundToggledHover: root.accentFillHover

                        onClicked: {
                            listView.contentY = 0
                            Config.setNestedValues({
                                "sidebar.news.mode": modelData.key,
                                "sidebar.news.topic": modelData.key === "topic" ? modelData.topic : root.configTopic
                            })
                            NewsService.fetch(modelData.key, modelData.topic)
                        }

                        contentItem: Item {
                            RowLayout {
                                id: boardChipRow
                                anchors.centerIn: parent
                                spacing: 5

                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    visible: (boardChip.modelData.icon ?? "").length > 0
                                    text: boardChip.modelData.icon ?? ""
                                    iconSize: 13
                                    fill: boardChip.toggled ? 1 : 0
                                    color: boardChip.toggled ? root.accentInk : root.inkSecondary
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    horizontalAlignment: Text.AlignHCenter
                                    text: boardChip.modelData.label
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: boardChip.toggled ? Font.DemiBold : Font.Medium
                                    color: boardChip.toggled ? root.accentInk : root.inkPrimary
                                }
                            }
                        }
                    }
                }
            }
        }

        // Visual Story Feed Area
        Item {
            id: contentContainer
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.fillHeight: true
            clip: true

            LoadingText {
                anchors.centerIn: parent
                visible: NewsService.loading && NewsService.articles.length === 0
            }

            MaterialPlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width
                maximumWidth: Math.min(340, Math.max(180, parent.width - 24))
                shown: NewsService.lastError.length > 0 && NewsService.articles.length === 0
                icon: "error"
                actionIcon: "refresh"
                text: Translation.tr("Error")
                explanation: NewsService.lastError
                helpfulAction: Action {
                    icon.name: "refresh"
                    text: Translation.tr("Retry")
                    onTriggered: root.refreshCurrent()
                }
            }

            MaterialPlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width
                maximumWidth: Math.min(340, Math.max(180, parent.width - 24))
                shown: !NewsService.loading && NewsService.lastError.length === 0 && NewsService.articles.length === 0
                icon: "newspaper"
                text: Translation.tr("No news")
                explanation: Translation.tr("Try a different board")
            }

            ScrollEdgeFade {
                z: 1
                target: listView
                vertical: true
                fadeSize: 22
                color: ColorUtils.transparentize(root.panelBg, 0.0)
            }

            StyledListView {
                id: listView
                objectName: "newsArticleList"
                anchors.fill: parent
                visible: NewsService.articles.length > 0
                spacing: 8
                clip: true
                topMargin: 2
                bottomMargin: 6

                model: NewsService.articles

                delegate: RippleButton {
                    id: articleCard
                    required property var modelData
                    required property int index

                    readonly property bool isLead: index === 0
                    readonly property string imgUrl: String(modelData.imageUrl ?? "")
                    readonly property string snippetText: String(modelData.snippet ?? "")
                    readonly property int relatedCount: Number(modelData.relatedCount ?? 0)
                    readonly property string ageText: NewsService.formatTime(modelData.timestamp)
                    readonly property color storyAccent: root.sourceAccentColor(modelData.source ?? "")

                    width: listView.width
                    implicitHeight: isLead ? (leadLayout.implicitHeight + 22) : (storyLayout.implicitHeight + 18)
                    buttonRadius: isLead ? 14 : 12
                    colBackground: isLead ? root.heroBg : root.cardBg
                    colBackgroundHover: isLead ? root.heroBgHover : root.cardBgHover

                    onClicked: NewsService.openArticle(modelData)

                    // Subtle editorial hairline border + left accent bar on lead story
                    Rectangle {
                        anchors.fill: parent
                        radius: articleCard.buttonRadius
                        color: "transparent"
                        border.width: 1
                        border.color: articleCard.hovered
                            ? Qt.alpha(Appearance.colors.colPrimary, 0.36)
                            : root.hairline
                    }

                    contentItem: Item {
                        anchors.fill: parent

                        // === LEAD HERO CARD (index === 0) ===
                        ColumnLayout {
                            id: leadLayout
                            visible: articleCard.isLead
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                leftMargin: 12
                                rightMargin: 12
                            }
                            spacing: 8

                            // Optional rounded hero image banner (collapses cleanly when RSS omits image)
                            Rectangle {
                                visible: leadImg.status === Image.Ready
                                Layout.fillWidth: true
                                Layout.preferredHeight: visible ? Math.min(138, Math.round(articleCard.width * 0.44)) : 0
                                radius: 10
                                color: root.chipBg
                                clip: true

                                Image {
                                    id: leadImg
                                    anchors.fill: parent
                                    source: articleCard.isLead ? articleCard.imgUrl : ""
                                    asynchronous: true
                                    cache: true
                                    smooth: true
                                    fillMode: Image.PreserveAspectCrop
                                    sourceSize: Qt.size(440, 220)
                                    layer.enabled: status === Image.Ready
                                    layer.effect: OpacityMask {
                                        maskSource: Rectangle {
                                            width: leadImg.width
                                            height: leadImg.height
                                            radius: 10
                                        }
                                    }
                                }
                            }

                            // Top editorial tag row: Top Story pill + time + multi-source pill
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 6

                                Rectangle {
                                    Layout.alignment: Qt.AlignVCenter
                                    implicitWidth: leadBadgeRow.implicitWidth + 12
                                    implicitHeight: 20
                                    radius: 10
                                    color: root.accentFill

                                    RowLayout {
                                        id: leadBadgeRow
                                        anchors.centerIn: parent
                                        spacing: 4

                                        MaterialSymbol {
                                            text: "bolt"
                                            iconSize: 12
                                            fill: 1
                                            color: root.accentInk
                                        }

                                        StyledText {
                                            text: Translation.tr("Featured")
                                            font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                            font.weight: Font.Bold
                                            color: root.accentInk
                                        }
                                    }
                                }

                                Rectangle {
                                    visible: articleCard.relatedCount > 1
                                    Layout.alignment: Qt.AlignVCenter
                                    implicitWidth: leadCoverageLabel.implicitWidth + 10
                                    implicitHeight: 20
                                    radius: 10
                                    color: root.chipBg

                                    StyledText {
                                        id: leadCoverageLabel
                                        anchors.centerIn: parent
                                        text: articleCard.relatedCount + " " + Translation.tr("sources")
                                        font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                        font.weight: Font.Medium
                                        color: root.inkSecondary
                                    }
                                }

                                Item { Layout.fillWidth: true }

                                StyledText {
                                    visible: articleCard.ageText.length > 0
                                    Layout.alignment: Qt.AlignVCenter
                                    text: articleCard.ageText
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.family: Appearance.font.family.numbers
                                    color: root.inkSecondary
                                }
                            }

                            // Lead headline
                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: articleCard.modelData.title
                                wrapMode: Text.WordWrap
                                maximumLineCount: 3
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.normal
                                font.weight: Font.DemiBold
                                lineHeight: 1.24
                                color: root.inkPrimary
                            }

                            // Optional snippet
                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                visible: articleCard.snippetText.length > 0
                                text: articleCard.snippetText
                                wrapMode: Text.WordWrap
                                maximumLineCount: 2
                                elide: Text.ElideRight
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: root.inkSecondary
                            }

                            // Publisher bar
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 7

                                SourceAvatarBadge {
                                    Layout.alignment: Qt.AlignVCenter
                                    sourceName: articleCard.modelData.source ?? ""
                                    faviconUrl: articleCard.modelData.faviconUrl ?? ""
                                    badgeSize: 20
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: articleCard.modelData.source || articleCard.modelData.sourceDomain || ""
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: root.inkSecondary
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                }

                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: "open_in_new"
                                    iconSize: 14
                                    color: articleCard.hovered ? Appearance.colors.colPrimary : root.inkSecondary
                                    opacity: articleCard.hovered ? 1.0 : 0.65
                                }
                            }
                        }

                        // === STANDARD VISUAL STORY CARD (index >= 1) ===
                        RowLayout {
                            id: storyLayout
                            visible: !articleCard.isLead
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                leftMargin: 10
                                rightMargin: 10
                            }
                            spacing: 10

                            // Subtle publisher-colored editorial accent pill
                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: Math.max(28, storyTextCol.implicitHeight - 4)
                                radius: 1.5
                                color: Qt.alpha(articleCard.storyAccent, articleCard.hovered ? 0.95 : 0.58)
                            }

                            ColumnLayout {
                                id: storyTextCol
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 5

                                // Publisher identity + relative age + related count
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 6

                                    SourceAvatarBadge {
                                        Layout.alignment: Qt.AlignVCenter
                                        sourceName: articleCard.modelData.source ?? ""
                                        faviconUrl: articleCard.modelData.faviconUrl ?? ""
                                        badgeSize: 18
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: articleCard.modelData.source || articleCard.modelData.sourceDomain || ""
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        color: root.inkSecondary
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                    }

                                    Rectangle {
                                        visible: articleCard.relatedCount > 1
                                        Layout.alignment: Qt.AlignVCenter
                                        implicitWidth: relText.implicitWidth + 8
                                        implicitHeight: 16
                                        radius: 8
                                        color: root.chipBg

                                        StyledText {
                                            id: relText
                                            anchors.centerIn: parent
                                            text: "+" + (articleCard.relatedCount - 1)
                                            font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                            font.family: Appearance.font.family.numbers
                                            color: root.inkSecondary
                                        }
                                    }

                                    StyledText {
                                        visible: articleCard.ageText.length > 0
                                        Layout.alignment: Qt.AlignVCenter
                                        text: articleCard.ageText
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.family: Appearance.font.family.numbers
                                        color: root.inkSecondary
                                    }
                                }

                                // Headline
                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: articleCard.modelData.title
                                    wrapMode: Text.WordWrap
                                    maximumLineCount: 3
                                    elide: Text.ElideRight
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.Medium
                                    lineHeight: 1.22
                                    color: root.inkPrimary
                                }

                                // Optional 1-line snippet
                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    visible: articleCard.snippetText.length > 0
                                    text: articleCard.snippetText
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: root.inkSecondary
                                }
                            }

                            // Optional compact rounded thumbnail when feed includes image
                            Rectangle {
                                visible: thumbImg.status === Image.Ready
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: visible ? 58 : 0
                                Layout.preferredHeight: visible ? 58 : 0
                                radius: 10
                                color: root.chipBg
                                clip: true

                                Image {
                                    id: thumbImg
                                    anchors.fill: parent
                                    source: !articleCard.isLead ? articleCard.imgUrl : ""
                                    asynchronous: true
                                    cache: true
                                    smooth: true
                                    fillMode: Image.PreserveAspectCrop
                                    sourceSize: Qt.size(120, 120)
                                    layer.enabled: status === Image.Ready
                                    layer.effect: OpacityMask {
                                        maskSource: Rectangle {
                                            width: thumbImg.width
                                            height: thumbImg.height
                                            radius: 10
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                onDragEnded: {
                    if (verticalOvershoot < -60)
                        root.refreshCurrent()
                }
            }

            Rectangle {
                visible: NewsService.lastError.length > 0 && NewsService.articles.length > 0
                z: 2
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                    margins: 8
                }
                implicitHeight: Math.max(26, refreshErrText.implicitHeight + 10)
                radius: 8
                color: Appearance.colors.colErrorContainer
                StyledText {
                    id: refreshErrText
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        leftMargin: 10
                        rightMargin: 10
                    }
                    text: NewsService.lastError
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: Appearance.colors.colOnErrorContainer
                }
            }

            MaterialLoadingIndicator {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.top: parent.top
                anchors.topMargin: 10
                visible: NewsService.loading && NewsService.articles.length > 0
                loading: true
                implicitSize: 32
            }
        }
    }
}
