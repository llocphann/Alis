pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.modules.abyss.settings
import "looks/AbyssGeometry.js" as Geometry
import "looks/AbyssLayout.js" as Placement
import "looks/AbyssLayoutPresets.js" as LayoutPresets
import "looks/AbyssSelection.js" as ModuleSelection
import "looks/AbyssPresentation.js" as Presentation

// Drafts never write Config. Only Done merges this output into the latest profile.
Item {
    id: root
    // Compact, non-clickable captions keep slider semantics in tooltips.
    component EditorIconHint: Item {
        property string glyph: ""
        property string description: ""
        implicitWidth: 20 * Appearance.fontSizeScale
        implicitHeight: root.editorActionSize
        Accessible.role: Accessible.StaticText
        Accessible.name: description
        MaterialSymbol {
            anchors.centerIn: parent
            text: glyph
            iconSize: 16 * Appearance.fontSizeScale
            color: Appearance.m3colors.darkmode ? AbyssStyle.textColorMuted : "#1a1a1a"
        }
        HoverHandler { id: hintHover }
        StyledToolTip {
            text: description
            useParentHover: false
            externalHoverState: hintHover.hovered
            delay: 500
        }
    }
    component DockTogglePill: Rectangle {
        id: pillRoot
        property string icon: ""
        property string tooltipText: ""
        property bool active: false
        readonly property bool checked: active
        signal clicked()

        implicitWidth: 30
        implicitHeight: 30
        width: 30
        height: 30
        radius: 15
        opacity: pillRoot.enabled ? 1.0 : 0.38
        scale: pillMouse.pressed && pillRoot.enabled ? 0.94 : 1.0
        color: pillRoot.active
            ? Qt.alpha(Appearance.colors.colPrimary, pillMouse.containsMouse ? 0.30 : 0.22)
            : (pillMouse.pressed && pillRoot.enabled
                ? Appearance.colors.colLayer2Active
                : (pillMouse.containsMouse && pillRoot.enabled
                    ? Appearance.colors.colLayer2Hover
                    : Qt.alpha(Appearance.colors.colLayer2, 0.55)))
        border.width: 1
        border.color: pillRoot.active
            ? Qt.alpha(Appearance.colors.colPrimary, 0.58)
            : (pillMouse.containsMouse && pillRoot.enabled
                ? Qt.alpha(Appearance.colors.colOutlineVariant, 0.45)
                : Qt.alpha(Appearance.colors.colOutlineVariant, 0.22))

        MaterialSymbol {
            anchors.centerIn: parent
            text: pillRoot.icon
            iconSize: 16
            fill: pillRoot.active ? 1 : 0
            color: pillRoot.active
                ? Appearance.colors.colPrimary
                : Appearance.colors.colOnLayer1
        }

        MouseArea {
            id: pillMouse
            anchors.fill: parent
            enabled: pillRoot.enabled
            hoverEnabled: true
            cursorShape: pillRoot.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: pillRoot.clicked()
        }

        StyledToolTip {
            position: "top"
            extraVisibleCondition: pillMouse.containsMouse && pillRoot.tooltipText.length > 0
            text: pillRoot.tooltipText
        }
    }
    component ModuleSliderRow: RowLayout {
        id: msRow
        property string labelText: ""
        property real labelWidth: 56 * Appearance.fontSizeScale
        property string unit: "px"
        property string sliderObjectName: ""
        property real from: 0
        property real to: 100
        property real stepSize: 1
        property real value: 0
        property string tooltipText: ""
        signal sliderMoved(real nextVal)

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8 * Appearance.fontSizeScale

        StyledText {
            Layout.preferredWidth: msRow.labelWidth
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: msRow.labelText
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
            color: Appearance.colors.colSubtext
        }

        AbyssSlider {
            objectName: msRow.sliderObjectName
            editorCompact: true
            Layout.fillWidth: true
            Layout.minimumWidth: 80 * Appearance.fontSizeScale
            Layout.alignment: Qt.AlignVCenter
            unit: msRow.unit
            from: msRow.from
            to: msRow.to
            stepSize: msRow.stepSize
            value: msRow.value
            onMoved: msRow.sliderMoved(value)
            StyledToolTip {
                extraVisibleCondition: false
                text: msRow.tooltipText
            }
        }
    }
    component ModuleSegmentedRow: ColumnLayout {
        id: mSegRoot
        property string labelText: ""
        property var options: []
        property string currentValue: ""
        property string selectorObjectName: ""
        signal optionSelected(string value)

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 5

        StyledText {
            visible: mSegRoot.labelText.length > 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            text: mSegRoot.labelText
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
            color: Appearance.colors.colSubtext
        }

        Rectangle {
            objectName: mSegRoot.selectorObjectName
            Layout.fillWidth: true
            implicitHeight: 28 * Appearance.fontSizeScale
            radius: 14
            color: Qt.alpha(Appearance.colors.colLayer3, 0.56)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

            RowLayout {
                anchors.fill: parent
                anchors.margins: 2
                spacing: 2

                Repeater {
                    model: mSegRoot.options
                    delegate: Rectangle {
                        id: segPill
                        required property var modelData
                        readonly property bool selected: mSegRoot.currentValue === String(modelData.value ?? "")
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.fillHeight: true
                        radius: 12
                        color: segPill.selected
                            ? Appearance.colors.colPrimaryContainer
                            : (segPillMouse.containsMouse
                                ? Qt.alpha(Appearance.colors.colOnLayer1, 0.08)
                                : "transparent")

                        StyledText {
                            anchors.centerIn: parent
                            width: Math.max(0, parent.width - 8)
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            text: String(segPill.modelData.label ?? "")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: segPill.selected ? Font.DemiBold : Font.Medium
                            color: segPill.selected
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnPrimaryContainer,
                                    Appearance.colors.colPrimaryContainer,
                                    5.0
                                )
                                : Appearance.colors.colSubtext
                        }

                        MouseArea {
                            id: segPillMouse
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            onClicked: mSegRoot.optionSelected(String(segPill.modelData.value ?? ""))
                        }
                    }
                }
            }
        }
    }
    component ModuleToggleRow: Rectangle {
        id: mTogRoot
        property string labelText: ""
        property string glyph: ""
        property bool activeChecked: false
        property bool controlEnabled: true
        property string toggleObjectName: ""
        signal toggled(bool nextVal)

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: Math.max(28, mTogText.implicitHeight + 8) * Appearance.fontSizeScale
        radius: 8
        color: mTogMouse.containsMouse && mTogRoot.controlEnabled
            ? Qt.alpha(Appearance.colors.colOnLayer1, 0.06)
            : "transparent"

        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 2
            anchors.rightMargin: 2
            spacing: 6

            Item {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.fillHeight: true

                RowLayout {
                    anchors.fill: parent
                    spacing: 6

                    MaterialSymbol {
                        visible: mTogRoot.glyph.length > 0
                        Layout.alignment: Qt.AlignVCenter
                        text: mTogRoot.glyph
                        iconSize: 15 * Appearance.fontSizeScale
                        color: mTogRoot.activeChecked
                            ? Appearance.colors.colPrimary
                            : Appearance.colors.colSubtext
                    }

                    StyledText {
                        id: mTogText
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        verticalAlignment: Text.AlignVCenter
                        elide: Text.ElideRight
                        text: mTogRoot.labelText
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: Appearance.colors.colOnLayer1
                    }
                }

                MouseArea {
                    id: mTogMouse
                    anchors.fill: parent
                    enabled: mTogRoot.controlEnabled
                    hoverEnabled: true
                    cursorShape: mTogRoot.controlEnabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                    onClicked: mTogRoot.toggled(!mTogRoot.activeChecked)
                }
            }

            StyledSwitch {
                objectName: mTogRoot.toggleObjectName
                Layout.alignment: Qt.AlignVCenter
                enabled: mTogRoot.controlEnabled
                scale: 0.56
                checked: mTogRoot.activeChecked
                onToggled: mTogRoot.toggled(checked)
            }
        }
    }
    component ModuleTileArt: Item {
        id: artRoot
        property string kind: "widgets"
        property string glyph: "widgets"
        property string edge: "top"
        property string corner: ""
        property string cavaStyle: "bars"
        property bool inDraft: false
        property bool active: false
        property bool locked: false
        property bool autoHide: false
        property bool inGroup: false

        // Top-left Screen Edge tag pill
        Rectangle {
            id: edgeTag
            anchors.top: parent.top
            anchors.left: parent.left
            height: 15
            width: Math.min(Math.max(24, parent.width - 26), edgeTagRow.implicitWidth + 8)
            clip: true
            radius: 7.5
            color: artRoot.inDraft
                ? Qt.alpha(Appearance.colors.colPrimary, artRoot.active ? 0.22 : 0.12)
                : Qt.alpha(Appearance.colors.colLayer3, 0.72)
            border.width: 1
            border.color: artRoot.inDraft
                ? Qt.alpha(Appearance.colors.colPrimary, 0.38)
                : Qt.alpha(Appearance.colors.colOutlineVariant, 0.26)

            Row {
                id: edgeTagRow
                anchors.centerIn: parent
                spacing: 2

                MaterialSymbol {
                    visible: artRoot.inGroup
                    anchors.verticalCenter: parent.verticalCenter
                    text: "link"
                    iconSize: 9 * Appearance.fontSizeScale
                    color: Appearance.colors.colPrimary
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: artRoot.inDraft
                        ? (artRoot.corner === "topLeft" ? "TL"
                            : artRoot.corner === "topRight" ? "TR"
                            : artRoot.corner === "bottomLeft" ? "BL"
                            : artRoot.corner === "bottomRight" ? "BR"
                            : (artRoot.edge === "bottom" ? "BTM" : artRoot.edge.toUpperCase()))
                        : "NEW"
                    font.pixelSize: 8 * Appearance.fontSizeScale
                    font.weight: Font.DemiBold
                    color: artRoot.inDraft
                        ? Appearance.colors.colPrimary
                        : Appearance.colors.colSubtext
                }

                MaterialSymbol {
                    visible: artRoot.autoHide
                    anchors.verticalCenter: parent.verticalCenter
                    text: "auto_awesome_motion"
                    iconSize: 9 * Appearance.fontSizeScale
                    color: Appearance.colors.colPrimary
                }

                MaterialSymbol {
                    visible: artRoot.locked
                    anchors.verticalCenter: parent.verticalCenter
                    text: "lock"
                    iconSize: 9 * Appearance.fontSizeScale
                    color: Appearance.colors.colPrimary
                }
            }
        }

        // Centered miniature module preview surface
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: Math.max(22, parent.height - 19)
            radius: 7
            color: Qt.alpha(Appearance.colors.colLayer3, 0.58)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.20)

            Loader {
                id: tileArtLoader
                property string artGlyph: artRoot.glyph
                property string artCavaStyle: artRoot.cavaStyle
                anchors.fill: parent
                active: artRoot.visible
                asynchronous: false
                sourceComponent: {
                    if (artRoot.kind === "clock")
                        return sharedClockArtComp
                    if (artRoot.kind === "workspaces")
                        return sharedWorkspacesArtComp
                    if (artRoot.kind === "media" || (artRoot.kind === "cava" && artRoot.cavaStyle === "bars"))
                        return sharedBarsArtComp
                    if (artRoot.kind === "cava" && (artRoot.cavaStyle === "line" || artRoot.cavaStyle === "wave"))
                        return sharedCavaLineWaveArtComp
                    if (artRoot.kind === "cava" && artRoot.cavaStyle === "ribbon")
                        return sharedCavaRibbonArtComp
                    if (artRoot.kind === "cava" && artRoot.cavaStyle === "dots")
                        return sharedCavaDotsArtComp
                    if (artRoot.kind === "resources")
                        return sharedResourcesArtComp
                    if (artRoot.kind === "battery")
                        return sharedBatteryArtComp
                    if (artRoot.kind === "dock")
                        return sharedDockArtComp
                    return sharedDefaultArtComp
                }
            }
        }
    }
    Component {
        id: sharedClockArtComp
        Row {
            anchors.centerIn: parent
            spacing: 4
            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                text: "12:45"
                font.pixelSize: 11 * Appearance.fontSizeScale
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 5
                height: 5
                radius: 2.5
                color: Appearance.colors.colPrimary
            }
        }
    }
    Component {
        id: sharedWorkspacesArtComp
        Row {
            anchors.centerIn: parent
            spacing: 4
            Rectangle {
                width: 16
                height: 6
                radius: 3
                color: Appearance.colors.colPrimary
            }
            Rectangle {
                width: 6
                height: 6
                radius: 3
                color: Qt.alpha(Appearance.colors.colOnLayer1, 0.35)
            }
            Rectangle {
                width: 6
                height: 6
                radius: 3
                color: Qt.alpha(Appearance.colors.colOnLayer1, 0.25)
            }
            Rectangle {
                width: 6
                height: 6
                radius: 3
                color: Qt.alpha(Appearance.colors.colOnLayer1, 0.20)
            }
        }
    }
    Component {
        id: sharedBarsArtComp
        Row {
            anchors.centerIn: parent
            height: 16
            spacing: 3
            Repeater {
                model: [8, 14, 11, 16, 9]
                delegate: Rectangle {
                    required property int modelData
                    y: (16 - modelData) / 2
                    width: 3
                    height: modelData
                    radius: 1.5
                    color: Appearance.colors.colPrimary
                }
            }
        }
    }
    Component {
        id: sharedCavaLineWaveArtComp
        Shape {
            id: cavaShape
            anchors.centerIn: parent
            width: 34
            height: 16
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: 0
                strokeColor: "transparent"
                fillColor: (cavaShape.parent?.artCavaStyle ?? "bars") === "wave"
                    ? Qt.alpha(Appearance.colors.colPrimary, 0.34)
                    : "transparent"
                PathMove { x: 1; y: 13 }
                PathQuad { x: 10; y: 5; controlX: 5; controlY: 4 }
                PathQuad { x: 19; y: 10; controlX: 14; controlY: 11 }
                PathQuad { x: 27; y: 3; controlX: 23; controlY: 2 }
                PathQuad { x: 33; y: 13; controlX: 30; controlY: 10 }
                PathLine { x: 33; y: 15 }
                PathLine { x: 1; y: 15 }
                PathLine { x: 1; y: 13 }
            }
            ShapePath {
                strokeWidth: 2
                strokeColor: Appearance.colors.colPrimary
                fillColor: "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathMove { x: 1; y: 13 }
                PathQuad { x: 10; y: 5; controlX: 5; controlY: 4 }
                PathQuad { x: 19; y: 10; controlX: 14; controlY: 11 }
                PathQuad { x: 27; y: 3; controlX: 23; controlY: 2 }
                PathQuad { x: 33; y: 13; controlX: 30; controlY: 10 }
            }
        }
    }
    Component {
        id: sharedCavaRibbonArtComp
        Shape {
            anchors.centerIn: parent
            width: 34
            height: 16
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                strokeWidth: 1.6
                strokeColor: Appearance.colors.colPrimary
                fillColor: Qt.alpha(Appearance.colors.colPrimary, 0.34)
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathMove { x: 1; y: 8 }
                PathQuad { x: 10; y: 3; controlX: 5; controlY: 2 }
                PathQuad { x: 19; y: 6; controlX: 14; controlY: 7 }
                PathQuad { x: 27; y: 2; controlX: 23; controlY: 1 }
                PathQuad { x: 33; y: 8; controlX: 30; controlY: 6 }
                PathQuad { x: 27; y: 14; controlX: 30; controlY: 10 }
                PathQuad { x: 19; y: 10; controlX: 23; controlY: 15 }
                PathQuad { x: 10; y: 13; controlX: 14; controlY: 9 }
                PathQuad { x: 1; y: 8; controlX: 5; controlY: 14 }
            }
        }
    }
    Component {
        id: sharedCavaDotsArtComp
        Row {
            anchors.centerIn: parent
            height: 16
            spacing: 3.5
            Repeater {
                model: [9, 3, 6, 2, 8]
                delegate: Rectangle {
                    required property int modelData
                    y: modelData
                    width: 4
                    height: 4
                    radius: 2
                    color: Appearance.colors.colPrimary
                }
            }
        }
    }
    Component {
        id: sharedResourcesArtComp
        Column {
            id: resourceBarCol
            anchors.centerIn: parent
            spacing: 3
            width: Math.max(28, (parent?.width ?? 48) - 20)
            Repeater {
                model: [0.72, 0.48, 0.86]
                delegate: Rectangle {
                    required property real modelData
                    width: resourceBarCol.width
                    height: 3
                    radius: 1.5
                    color: Qt.alpha(Appearance.colors.colOnLayer1, 0.16)
                    Rectangle {
                        width: parent.width * modelData
                        height: parent.height
                        radius: 1.5
                        color: Appearance.colors.colPrimary
                    }
                }
            }
        }
    }
    Component {
        id: sharedBatteryArtComp
        Row {
            anchors.centerIn: parent
            spacing: 2
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 24
                height: 11
                radius: 3
                color: "transparent"
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOnLayer1, 0.55)
                Rectangle {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.margins: 2
                    width: 15
                    radius: 1.5
                    color: Appearance.colors.colPrimary
                }
            }
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 2
                height: 5
                radius: 1
                color: Qt.alpha(Appearance.colors.colOnLayer1, 0.55)
            }
        }
    }
    Component {
        id: sharedDockArtComp
        Row {
            anchors.centerIn: parent
            spacing: 3
            Repeater {
                model: 4
                delegate: Rectangle {
                    required property int index
                    width: 6
                    height: 6
                    radius: 2
                    color: index === 1 ? Appearance.colors.colPrimary : Qt.alpha(Appearance.colors.colOnLayer1, 0.45)
                }
            }
        }
    }
    Component {
        id: sharedDefaultArtComp
        Row {
            id: defArtRow
            anchors.centerIn: parent
            spacing: 6

            MaterialSymbol {
                anchors.verticalCenter: parent.verticalCenter
                text: String(defArtRow.parent?.artGlyph ?? "widgets")
                iconSize: 15 * Appearance.fontSizeScale
                fill: 1
                color: Appearance.colors.colPrimary
            }

            Column {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 3
                Rectangle {
                    width: 26
                    height: 3.5
                    radius: 1.75
                    color: Qt.alpha(Appearance.colors.colOnLayer1, 0.55)
                }
                Rectangle {
                    width: 18
                    height: 3
                    radius: 1.5
                    color: Qt.alpha(Appearance.colors.colPrimary, 0.48)
                }
            }
        }
    }
    Component {
        id: galleryGroupArtComp
        GroupTileArt {
            readonly property var entry: parent?.entryData ?? ({})
            edge: String(entry.edge ?? "top")
            corner: String(entry.corner ?? "")
            detached: Boolean(entry.detached)
            expanded: Boolean(entry.expanded)
            autoHide: Boolean(entry.autoHide)
            locked: Boolean(entry.locked)
            memberKinds: entry.memberKinds ?? []
        }
    }
    Component {
        id: galleryModuleArtComp
        ModuleTileArt {
            readonly property var entry: parent?.entryData ?? ({})
            kind: String(entry.kind ?? "widgets")
            glyph: root.moduleGlyph(String(entry.kind ?? "widgets"))
            edge: String(entry.edge ?? "top")
            corner: String(entry.corner ?? "")
            cavaStyle: String(entry.cavaStyle || "bars")
            inDraft: Boolean(entry.inDraft)
            active: Boolean(entry.enabled)
            locked: Boolean(entry.locked)
            autoHide: Boolean(entry.autoHide)
            inGroup: Boolean(entry.isGroupMember)
        }
    }
    component GroupTileArt: Item {
        id: grpArt
        property string edge: "top"
        property string corner: ""
        property bool detached: true
        property bool expanded: false
        property bool autoHide: false
        property bool locked: false
        property var memberKinds: []
        readonly property var _kindsList: (memberKinds && typeof memberKinds.length === "number") ? Array.from(memberKinds) : []
        readonly property int totalMembers: _kindsList.length
        readonly property int maxVisibleIcons: grpArt.expanded ? 3 : (grpArt.totalMembers > 5 ? 4 : 5)
        readonly property var shownKinds: _kindsList.slice(0, grpArt.maxVisibleIcons)
        readonly property int overflowCount: Math.max(0, grpArt.totalMembers - grpArt.shownKinds.length)

        // Top-left group tag pill (capped clear of the top-right expand/collapse badge)
        Rectangle {
            anchors.top: parent.top
            anchors.left: parent.left
            height: 15
            width: Math.min(Math.max(28, parent.width - 26), grpTagRow.implicitWidth + 8)
            clip: true
            radius: 7.5
            color: Qt.alpha(Appearance.colors.colPrimary, 0.20)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colPrimary, 0.44)

            Row {
                id: grpTagRow
                anchors.centerIn: parent
                spacing: 2

                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "link"
                    iconSize: 9 * Appearance.fontSizeScale
                    color: Appearance.colors.colPrimary
                }

                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: (grpArt.corner === "topLeft" ? "TL"
                        : grpArt.corner === "topRight" ? "TR"
                        : grpArt.corner === "bottomLeft" ? "BL"
                        : grpArt.corner === "bottomRight" ? "BR"
                        : (grpArt.edge === "bottom" ? "BTM" : grpArt.edge.toUpperCase()))
                        + " · " + grpArt.totalMembers
                    font.pixelSize: 8 * Appearance.fontSizeScale
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colPrimary
                }

                MaterialSymbol {
                    visible: grpArt.autoHide
                    anchors.verticalCenter: parent.verticalCenter
                    text: "auto_awesome_motion"
                    iconSize: 9 * Appearance.fontSizeScale
                    color: Appearance.colors.colPrimary
                }

                MaterialSymbol {
                    visible: grpArt.locked
                    anchors.verticalCenter: parent.verticalCenter
                    text: "lock"
                    iconSize: 9 * Appearance.fontSizeScale
                    color: Appearance.colors.colPrimary
                }
            }
        }

        // Miniature unified pill/strip showing grouped module glyphs
        Rectangle {
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: Math.max(22, parent.height - 19)
            radius: grpArt.detached ? height * 0.5 : 7
            color: Qt.alpha(Appearance.colors.colLayer3, 0.66)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colPrimary, 0.34)
            clip: true

            RowLayout {
                anchors.centerIn: parent
                spacing: grpArt.expanded ? 3 : 4

                Repeater {
                    model: grpArt.shownKinds
                    delegate: Rectangle {
                        required property string modelData
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: Math.round((grpArt.expanded ? 17 : 19) * Appearance.fontSizeScale)
                        implicitHeight: implicitWidth
                        radius: grpArt.detached ? implicitWidth * 0.5 : 5
                        color: Qt.alpha(Appearance.colors.colPrimary, 0.18)

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: root.moduleGlyph(modelData)
                            iconSize: Math.round((grpArt.expanded ? 11 : 12) * Appearance.fontSizeScale)
                            color: Appearance.colors.colPrimary
                        }
                    }
                }

                StyledText {
                    visible: grpArt.overflowCount > 0
                    Layout.alignment: Qt.AlignVCenter
                    text: "+" + grpArt.overflowCount
                    font.pixelSize: Math.round(9 * Appearance.fontSizeScale)
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colPrimary
                }
            }
        }
    }
    readonly property real editorActionSize: 30 * Appearance.fontSizeScale
    readonly property real rotateActionSize: editorActionSize
    readonly property real moduleFeatureActionSize: editorActionSize
    // Compact actions also keep Save/Cancel reachable on narrow horizontal
    // toolbars, where four normal squares alone exceed the viewport.
    readonly property bool compactHeaderActions: !toolbarOnHorizontalEdge
        || toolbarScroll.width < 4*editorActionSize+72*Appearance.fontSizeScale
    readonly property real headerActionSize: compactHeaderActions
        ? 24 * Appearance.fontSizeScale : editorActionSize
    // On side Edges the narrower output picker shares its left edge with
    // IPC selectors, whose right edge matches the output-only toggle.
    readonly property real sideIpcDropdownWidth: Math.min(
        136 * Appearance.fontSizeScale,
        Math.max(0,
            toolbarScroll.width - (headerActionSize + Math.max(16,10 * Appearance.fontSizeScale))))
    readonly property real sideIpcSelectorWidth: sideIpcDropdownWidth
        + 6 * Appearance.fontSizeScale + headerActionSize
    required property string outputName
    required property var moduleLayer
    required property var controller
    property var edgeInsets: Placement.edgeInsetsForModules(moduleLayer.placements,moduleLayer.layoutOptions,
        Appearance.fontSizeScale,AbyssStyle.perimeterThickness,AbyssStyle.barThickness,false)
    property var draft: []
    property var handles: []
    ListModel { id: handlesModel }
    property bool _presetsEverLoaded: false
    property string selectedId: ""
    // A multi-selection is inferred from Ctrl/Shift-click, never a toolbar mode.
    property var selectedIds: []
    property string selectionAnchor: ""
    readonly property bool hasSelection: selectedIds.length > 0 || selectedId.length > 0
    readonly property var targetIds: selectedIds.length>1
        ? selectedIds.filter(id=>draft.some(p=>p.id===id))
        : selectedId && draft.some(p=>p.id===selectedId) ? [selectedId]
        : selectedIds.filter(id=>draft.some(p=>p.id===id))
    readonly property bool multiSelect: targetIds.length>1
    readonly property var targets: targetIds.map(id=>draft.find(p=>p.id===id)).filter(p=>p)
    readonly property bool anyTargetLocked: targets.some(p=>p.locked)
    readonly property bool allTargetsLocked: targets.length>0 && targets.every(p=>p.locked)
    readonly property bool allTargetsDisabled: targets.length>0 && targets.every(p=>!p.enabled)
    readonly property bool allTargetsCustom: targets.length>0 && targets.every(p=>p.customSize)
    readonly property bool canCornerWrapSelection: targets.length>0
        && targets.every(p=>Placement.canCornerWrap(p.kind))
    readonly property bool allTargetsCornerWrap: targets.length>0 && targets.every(p=>p.cornerWrap===true)
    readonly property bool canDetachSelection: targets.length>0
        && targets.every(p=>Placement.canDetachModule(p.kind))
    readonly property bool allTargetsDetached: targets.length>0 && targets.every(p=>p.detached===true)
    readonly property bool anyTargetUngrouped: targets.length>0
        && targets.some(p=>p.ungrouped===true && root.edgeJoinModules[p.edge]===true)
    readonly property bool editingEdgeHasMultipleIslands: root.draft.filter(p =>
        p.enabled && p.edge === root.editingEdge && p.detached === true && p.cornerWrap !== true
    ).length >= 2
    readonly property bool legacyBarAutoHide: Boolean(Config.options?.bar?.autoHide?.enable ?? false)
    readonly property bool legacyBarAutoHidePushWindows: Boolean(Config.options?.bar?.autoHide?.pushWindows ?? false)
    readonly property bool allTargetsAutoHide: targets.length>0
        && targets.every(p=>Placement.effectiveModuleAutoHide(p, root.legacyBarAutoHide))
    readonly property bool anyTargetAutoHide: targets.length>0
        && targets.some(p=>Placement.effectiveModuleAutoHide(p, root.legacyBarAutoHide))
    readonly property bool allTargetsAutoHidePushWindows: targets.length>0
        && targets.every(p=>Placement.effectiveModuleAutoHidePushWindows(p, root.legacyBarAutoHidePushWindows))
    readonly property bool allTargetsCornerWrapCava: targets.length>0
        && targets.every(p=>p.cornerWrap===true && Placement.canRotateCornerWrap(p.kind))
    readonly property bool allTargetsCava: targets.length>0
        && targets.every(p=>p.kind==="cava")
    readonly property string selectedCavaStyle: allTargetsCava
        ? Placement.normalizeCavaStyle(selected?.cavaStyle)
        : "bars"
    readonly property bool mixedSelectionCavaStyle: multiSelect && allTargetsCava
        && targets.some(p => Placement.normalizeCavaStyle(p.cavaStyle) !== selectedCavaStyle)
    readonly property var cavaStyleOptions: [
        { label: Translation.tr("Bars"), value: "bars" },
        { label: Translation.tr("Line"), value: "line" },
        { label: Translation.tr("Wave"), value: "wave" },
        { label: Translation.tr("Ribbon"), value: "ribbon" },
        { label: Translation.tr("Dots"), value: "dots" }
    ]
    function cavaStyleDisplayLabel(style): string {
        switch (Placement.normalizeCavaStyle(style)) {
        case "line": return Translation.tr("Line")
        case "wave": return Translation.tr("Wave")
        case "ribbon": return Translation.tr("Ribbon")
        case "dots": return Translation.tr("Dots")
        default: return Translation.tr("Bars")
        }
    }
    readonly property bool canRotateSelection: targets.length>0
        && targets.every(p=>Placement.canRotateModule(p.kind) && (p.cornerWrap!==true || Placement.canRotateCornerWrap(p.kind)))
    readonly property int selectedRotation: selected
        ? (allTargetsCornerWrapCava
            ? (Placement.effectiveRotation(selected) === 180 ? 180 : 0)
            : Placement.effectiveRotation(selected))
        : 0
    readonly property bool mixedSelectionRotation: multiSelect
        && targets.some(p => allTargetsCornerWrapCava
            ? ((Placement.effectiveRotation(p) === 180) !== (selectedRotation === 180))
            : (Placement.effectiveRotation(p) !== selectedRotation))
    readonly property string rotateActionText: !targets.length
        ? "Rotate 90°"
        : allTargetsCornerWrapCava
        ? (mixedSelectionRotation ? "Flip bars (mixed)" : (selectedRotation===180 ? "Flip bars (inward)" : "Flip bars (outward)"))
        : mixedSelectionRotation
        ? "Rotate 90° (mixed)"
        : "Rotate 90° ("+selectedRotation+"°)"
    readonly property string rotateActionDescription: !targets.length
        ? "Select a module to rotate its orientation by 90°."
        : !canRotateSelection
        ? "This module type does not support manual rotation."
        : allTargetsCornerWrapCava
        ? (selectedRotation===180
            ? "Bars grow inward from screen edges toward the desktop. Click to flip outward."
            : "Bars grow outward from the desktop toward screen edges. Click to flip inward.")
        : mixedSelectionRotation
        ? "Rotate selected modules clockwise by 90° (mixed orientations)."
        : "Orientation: "+selectedRotation+"°. Click to rotate clockwise to "+Placement.nextRotation(selectedRotation)+"°."
    property var _lastSelection: null
    property var _dragOrigin: null
    property var _dragRecords: null
    property var _dragContext: null
    property var _dragRequest: null
    property int _dragToken: 0
    property bool _dragStartedWholeGroup: false
    property var _dragPreEdgeJoinModules: null
    property var _pendingRotateSettle: null
    property string _lastSyncedGallerySig: ""
    property bool _groupReflowQueued: false
    property int _groupReflowBudget: 0
    property string feedback: ""
    property var undoStack: []
    property var _lastSnapshot: null
    property string _sourceSignature: ""
    property bool _historyReady: false
    property bool _historyQueued: false
    property bool _draftInitialized: false
    property int _beginSeq: 0
    property bool editorInteractive: true
    readonly property bool _desktopChromeVisible: root.visible && root.editorInteractive
        && (!root.externallyDocked || root.stageProgress >= 0.999)
    property string rightDockTab: "edge"
    readonly property var configurableModuleKinds: [
        "cava", "activeWindow", "media", "workspaces", "tray", "resources", "utilButtons", "dock"
    ]
    readonly property string selectedModuleSettingsKind: (root.targets.length > 0
        && root.targets.every(p => p.kind === root.targets[0].kind)
        && root.configurableModuleKinds.includes(root.targets[0].kind))
        ? String(root.targets[0].kind)
        : ""
    readonly property bool selectedModuleHasSettings: root.selectedModuleSettingsKind.length > 0
    readonly property var availableConfigurableKinds: {
        const seen = []
        for (let i = 0; i < root.draft.length; ++i) {
            const k = String(root.draft[i]?.kind ?? "")
            if (root.configurableModuleKinds.includes(k) && !seen.includes(k))
                seen.push(k)
        }
        return seen
    }
    property bool _autoSwitchedToModuleTab: false
    property bool _dragging: false
    property bool _sliderDragging: false
    property var _sliderPreRecs: null
    property var _sliderPreGroups: null
    property var _sliderOriginDraft: null
    property real _sliderStartGap: 8
    property var _pendingSliderCommit: null
    property string _pendingDockFocusAfterDrag: ""
    on_DraggingChanged: {
        if (!root._dragging && root._pendingDockFocusAfterDrag.length > 0) {
            const target = root._pendingDockFocusAfterDrag
            root._pendingDockFocusAfterDrag = ""
            if (root.externallyDocked && GlobalStates.desktopEditMode && !GlobalStates._syncingUnifiedDesktopEdit)
                GlobalStates.focusDesktopEditDock(target)
        }
    }
    function _requestModuleDockFocus(): void {
        if (!root.externallyDocked || !GlobalStates.desktopEditMode || GlobalStates._syncingUnifiedDesktopEdit)
            return
        const target = (root.editorSection !== "presets" && !root.editingPopups
                && root.selectedModuleHasSettings && root.splitSideDocks)
            ? "bottom+right"
            : "bottom"
        Qt.callLater(() => {
            if (!root || !root.externallyDocked || !GlobalStates.desktopEditMode || GlobalStates._syncingUnifiedDesktopEdit)
                return
            if (root._dragging)
                root._pendingDockFocusAfterDrag = target
            else
                GlobalStates.focusDesktopEditDock(target)
        })
    }
    property real gap: 8
    property var edgeSizes: ({top:1,right:1,bottom:1,left:1})
    property var edgeThicknesses: ({top:-1,right:-1,bottom:-1,left:-1})
    property var edgeWidthAffectsModules: ({top:true,right:true,bottom:true,left:true})
    property var edgeJoinModules: ({top:false,right:false,bottom:false,left:false})
    property var edgeRoundZeroCorners: ({top:false,right:false,bottom:false,left:false})
    property var edgeModuleRadii: ({top:-1,right:-1,bottom:-1,left:-1})
    property real moduleScale: 1
    property var singleModuleExpansion: ({top:"edge",right:"edge",bottom:"edge",left:"edge"})
    property string editingEdge: "top"
    property Item externalDockParent: null
    property Item externalLeftDockParent: null
    property Item externalRightDockParent: null
    property real stageCardScale: 1
    property real stageCardX: 0
    property real stageCardY: 0
    property real stageProgress: 1
    property bool _localBottomExpanded: true
    opacity: root.externallyDocked ? root.stageProgress : 1
    readonly property bool externallyDocked: externalDockParent !== null
    readonly property bool splitSideDocks: externallyDocked
        && externalRightDockParent !== null
    readonly property bool bottomDockExpanded: externallyDocked
        ? GlobalStates.stageBottomDockVisualExpanded
        : _localBottomExpanded
    readonly property bool rightDockExpanded: !splitSideDocks || GlobalStates.stageRightDockVisualExpanded
    readonly property bool showBottomDockActions: !GlobalStates.desktopEditMode
        || bottomDockExpanded
        || !GlobalStates.stageTopDockVisualExpanded
        || !DesktopEditStage.wallpaperStageEnabled
    readonly property real desiredDockWidth: bottomDockExpanded
        ? Math.min(2400, Math.max(820, Math.ceil(horizontalDock.implicitWidth + 12)))
        : Math.min(2400, Math.max(360, Math.ceil(horizontalDock.implicitWidth + 12)))
    readonly property real desiredDockHeight: Math.ceil(horizontalDock.implicitHeight + 8)
    readonly property real desiredLeftDockWidth: 0
    readonly property real desiredLeftDockHeight: 0
    readonly property real desiredRightDockWidth: rightDockExpanded
        ? Math.max(264, Math.round(Math.min(316, Math.max(268 * Appearance.fontSizeScale, previewPositions.compactKindWidth + 44))))
        : 44
    readonly property real desiredRightDockHeight: rightDockExpanded
        ? Math.max(200, Math.ceil(rightEdgeDockHeaderRow.implicitHeight + (root.rightDockTab === "popups" ? popupsDockCard.implicitHeight : (root.rightDockTab === "module" ? moduleSettingsDockCard.implicitHeight : edgeCardsGrid.implicitHeight)) + 12 + 16 * Appearance.fontSizeScale))
        : 116
    // The editor stays on its current Screen Edge until a module/IPC preview
    // physically overlaps its control surface; selection alone never moves it.
    property string toolbarEdge: "bottom"
    property var liveObstacleRects: []
    function resolveEdgeHintPlacement(edgeName, labelW, labelH, editorSurface, editorEdge, previewRect): var {
        const w = Math.max(1, Number(labelW) || 0)
        const h = Math.max(1, Number(labelH) || 0)
        const obstacles = []
        const pushObstacle = r => {
            if (!r)
                return
            const rw = Number(r.width) || 0
            const rh = Number(r.height) || 0
            if (rw > 0 && rh > 0) {
                obstacles.push({
                    x: Number(r.x) || 0,
                    y: Number(r.y) || 0,
                    width: rw,
                    height: rh
                })
            }
        }
        const liveList = root.liveObstacleRects ?? []
        for (let i = 0; i < liveList.length; ++i)
            pushObstacle(liveList[i])
        const modRecs = root.moduleLayer?.renderedRecords ?? root.moduleLayer?.layoutRecords ?? []
        for (let i = 0; i < modRecs.length; ++i) {
            const rec = modRecs[i]
            if (rec)
                pushObstacle(rec.surface ?? rec.content)
        }
        pushObstacle(root.companionMannequinRect)
        if (!root.externallyDocked)
            pushObstacle(editorSurface)
        pushObstacle(previewRect)

        const edgeT = Placement.edgeThickness(root.draftOptions, edgeName, AbyssStyle.perimeterThickness)
        let x0 = (root.width - w) / 2
        let y0 = (root.height - h) / 2
        if (edgeName === "top") {
            y0 = (editorEdge && editorSurface)
                ? Math.min(root.height - h - 10, editorSurface.y + editorSurface.height + 12)
                : Math.max(64, edgeT + 24)
        } else if (edgeName === "bottom") {
            y0 = (editorEdge && editorSurface)
                ? Math.max(10, editorSurface.y - h - 12)
                : (root.externallyDocked
                    ? Math.min(root.height - h - 64, root.height - h - edgeT - 24)
                    : root.height - 220)
        } else if (edgeName === "left") {
            x0 = (editorEdge && editorSurface)
                ? Math.min(root.width - w - 10, editorSurface.x + editorSurface.width + 12)
                : Math.max(50, edgeT + 24)
        } else {
            x0 = (editorEdge && editorSurface)
                ? Math.max(10, editorSurface.x - w - 12)
                : Math.min(root.width - w - 50, root.width - w - edgeT - 24)
        }

        const pad = 10
        const margin = 12
        const firstHit = (cx, cy) => {
            if (cx < margin || cy < margin || cx + w > root.width - margin || cy + h > root.height - margin)
                return { bounds: true }
            for (let i = 0; i < obstacles.length; ++i) {
                const o = obstacles[i]
                if (cx < o.x + o.width + pad
                        && cx + w > o.x - pad
                        && cy < o.y + o.height + pad
                        && cy + h > o.y - pad) {
                    return o
                }
            }
            return null
        }

        if (!firstHit(x0, y0))
            return { visible: true, x: x0, y: y0 }

        const clearGap = 14
        let nx = x0
        let ny = y0
        let nudgedInBand = false
        for (let iter = 0; iter < 2; ++iter) {
            const blocker = firstHit(nx, ny)
            if (!blocker) {
                return { visible: true, x: nx, y: ny }
            }
            if (blocker.bounds)
                break
            let cx = nx
            let cy = ny
            if (edgeName === "top") {
                cy = blocker.y + blocker.height + clearGap
                if (cy > root.height * 0.24 || cy + h > root.height - margin)
                    break
            } else if (edgeName === "bottom") {
                cy = blocker.y - h - clearGap
                if (cy + h < root.height * 0.76 || cy < margin)
                    break
            } else if (edgeName === "left") {
                cx = blocker.x + blocker.width + clearGap
                if (cx > root.width * 0.22 || cx + w > root.width - margin)
                    break
            } else {
                cx = blocker.x - w - clearGap
                if (cx + w < root.width * 0.78 || cx < margin)
                    break
            }
            nx = cx
            ny = cy
            nudgedInBand = true
            if (!firstHit(nx, ny))
                return { visible: true, x: nx, y: ny }
        }

        const horiz = edgeName === "top" || edgeName === "bottom"
        const majorSpan = horiz ? root.width : root.height
        const labelMajor = horiz ? w : h
        const baseMajor = horiz ? x0 : y0
        const minMajor = 72
        const maxMajor = Math.max(minMajor, majorSpan - labelMajor - 72)
        const clampMajor = val => Math.max(minMajor, Math.min(maxMajor, val))
        const offsets = [90, -90, 160, -160, 240, -240, 340, -340, 460, -460]
        const depths = [horiz ? y0 : x0]
        const nudgedDepth = horiz ? ny : nx
        if (nudgedInBand && Math.abs(nudgedDepth - depths[0]) >= 1)
            depths.push(nudgedDepth)

        for (let dIdx = 0; dIdx < depths.length; ++dIdx) {
            const depthVal = depths[dIdx]
            for (let i = 0; i < offsets.length; ++i) {
                const candMajor = clampMajor(baseMajor + offsets[i])
                const candX = horiz ? candMajor : depthVal
                const candY = horiz ? depthVal : candMajor
                if (!firstHit(candX, candY))
                    return { visible: true, x: candX, y: candY }
            }
        }

        return { visible: false, x: x0, y: y0 }
    }
    readonly property bool toolbarOnHorizontalEdge:
        externallyDocked || toolbarEdge === "top" || toolbarEdge === "bottom"
    readonly property bool useHorizontalDock: (typeof splitSideDocks !== "undefined" && splitSideDocks) || ((typeof externallyDocked !== "undefined" && externallyDocked)
        ? ((externalDockParent?.width ?? 0) <= 0 || (externalDockParent?.width ?? 0) >= 500)
        : (toolbarOnHorizontalEdge
            && (width - 48) >= 700 * Appearance.fontSizeScale
            && height >= 420 * Appearance.fontSizeScale))
    property string editorSection: "modules"
    property string moduleSearchText: ""
    property string presetNameDraft: ""
    property string renamingPresetId: ""
    property string renamingPresetDraft: ""
    property string confirmDeletePresetId: ""
    property string draggingPresetId: ""
    property int draggingPresetFromIndex: -1
    property int draggingPresetDropIndex: -1
    property real draggingPresetVisualX: 0
    property string _initialEditSignature: ""
    property string _initialActivePresetId: ""
    property string activePresetId: ""
    property var _draftPresetDesktopWidgets: []
    property var _prePresetSnapshot: null
    readonly property bool presetPreviewActive: _prePresetSnapshot !== null
    readonly property var availablePresets: {
        void Config.revision
        return LayoutPresets.allPresets(
            Config.options?.abyss?.layoutPresets,
            Placement,
            Config.options?.abyss?.presetOrder)
    }

    function _captureCurrentDesktopWidgets(): var {
        return LayoutPresets.captureDesktopWidgets(Config.options, Config.customWidgetData)
    }

    function _applyDesktopWidgetsSnapshot(snapshot): void {
        const writes = LayoutPresets.desktopWidgetsConfigWrites(snapshot, Config.customWidgetData)
        if (writes && Object.keys(writes).length > 0)
            Config.setNestedValues(writes)
        GlobalStates.clearDesktopWidgetSelection()
    }

    function _desktopWidgetsForPreset(presetId, presetObj): var {
        const id = String(presetId ?? "").trim()
        const fromDraft = LayoutPresets.getPresetDesktopWidgets(root._draftPresetDesktopWidgets, id)
        if (fromDraft)
            return fromDraft
        const fromPreset = LayoutPresets.normalizeDesktopWidgets(presetObj?.desktopWidgets)
        if (fromPreset)
            return fromPreset
        return null
    }

    function _presetWidgetCount(presetObj): int {
        if (!presetObj || typeof presetObj !== "object")
            return 0
        if (root.activePresetId === presetObj.id && root._draftInitialized) {
            Config.revision
            return LayoutPresets.countEnabledDesktopWidgets(root._captureCurrentDesktopWidgets())
        }
        const snap = root._desktopWidgetsForPreset(presetObj.id, presetObj)
        return snap ? LayoutPresets.countEnabledDesktopWidgets(snap) : 0
    }
    readonly property string activeDockTab: splitSideDocks
        ? (editorSection === "presets" ? "presets" : "modules")
        : (editingPopups ? "popups" : (["edge", "module", "presets"].includes(editorSection) ? editorSection : "modules"))
    readonly property real dockToolbarSpan: Math.min(
        width - 48, 980 * Appearance.fontSizeScale)
    readonly property bool toolbarWideControls: !splitSideDocks
        && toolbarOnHorizontalEdge && toolbarScroll.width >= (editingPopups
            ? ipcSelectorSpan : 520*Appearance.fontSizeScale)
    // The Module side is only as wide as its picker + action icons. The Edge
    // side keeps room for two readable sliders and their value gutters.
    // Both widths are independent of the body's resulting span, avoiding a
    // layout-size feedback loop when the toolbar relocates.
    readonly property var moduleHeaderActions: fallbackFineControlsLoader.item?.moduleHeaderActions ?? ({ implicitWidth: 0 })
    readonly property real moduleToolbarSpan: Math.max(
        520*Appearance.fontSizeScale,
        moduleHeaderActions.implicitWidth + (270 + 2*10 + 1)*Appearance.fontSizeScale)
        + 2*editorBody.padding
    // The compact IPC labels fit side by side without the previous
    // minimum 520px content track, which only produced an empty tail.
    readonly property real ipcSelectorSpan:
        previewPositions.compactKindWidth
            + previewPositions.compactEdgeWidth
            + previewPositions.compactAlignmentWidth
            + (30 + 3*6 + 8)*Appearance.fontSizeScale
    readonly property real ipcToolbarSpan:
        Math.max(450*Appearance.fontSizeScale,ipcSelectorSpan)
            + 2*editorBody.padding
    property var guides: []
    property bool snapEnabled: true
    property bool rulerEnabled: true
    property var _pendingPointerDrag: null
    property bool outputOnly: true
    property bool editingPopups: false
    function cornerDisplayLabel(corner): string {
        switch (String(corner)) {
        case "topLeft": return Translation.tr("Top Left")
        case "topRight": return Translation.tr("Top Right")
        case "bottomLeft": return Translation.tr("Bottom Left")
        case "bottomRight": return Translation.tr("Bottom Right")
        default: return ""
        }
    }
    property var expandedGroupKeys: ({})
    readonly property var editorGroups: root.visible && root.moduleLayer
        ? Placement.moduleGroups(
            root.moduleLayer.layoutRecords ?? [],
            root.width,
            root.height,
            Object.assign({}, root.draftOptions, { editing: true }))
        : []
    function groupForModuleId(id): var {
        if (!id) return null
        const grps = root.editorGroups
        for (let i = 0; i < grps.length; ++i) {
            if ((grps[i].memberIds ?? []).includes(id))
                return grps[i]
        }
        return null
    }
    function isWholeGroupSelected(grp): bool {
        const members = grp?.memberIds ?? []
        if (members.length < 2 || root.targetIds.length !== members.length)
            return false
        for (let i = 0; i < members.length; ++i) {
            if (!root.targetIds.includes(members[i]))
                return false
        }
        return true
    }
    function selectGroup(memberIds): void {
        const valid = Array.from(memberIds || []).filter(id => draft.some(p => p.id === id))
        if (!valid.length) return
        rememberHistory()
        selectedIds = valid
        selectedId = valid[0]
        selectionAnchor = valid[0]
        feedback = ""
        rememberHistory()
        root._requestModuleDockFocus()
    }
    function toggleGroupExpanded(groupKey): void {
        if (!groupKey) return
        const next = Object.assign({}, root.expandedGroupKeys)
        if (next[groupKey]) delete next[groupKey]
        else next[groupKey] = true
        root.expandedGroupKeys = next
    }
    readonly property var selectedSharedGroup: {
        if (!root.multiSelect) return null
        const grps = root.editorGroups
        for (let i = 0; i < grps.length; ++i) {
            if (root.isWholeGroupSelected(grps[i]))
                return grps[i]
        }
        return null
    }
    readonly property bool allTargetsInSameGroup: root.selectedSharedGroup !== null
    readonly property bool canGroupSelectedModules: {
        if (!root.multiSelect || root.anyTargetLocked || root.targets.length < 2)
            return false
        if (root.targets.some(p => !p || p.enabled === false))
            return false
        const cwTargets = root.targets.filter(p => p.cornerWrap === true)
        if (cwTargets.length > 1)
            return false
        if (cwTargets.length === 1) {
            const ce = Placement.cornerEdges(Placement.cornerWrapCorner(cwTargets[0]))
            return root.targets.every(p => p.id === cwTargets[0].id || p.edge === ce.horizontal || p.edge === ce.vertical)
        }
        return root.targets.every(p => p.edge === root.targets[0].edge)
    }
    function toggleGroupSelectedModules(shouldGroup): void {
        if (_dragging) {
            feedback = Translation.tr("Finish moving the module group before editing its settings")
            return
        }
        if (!root.multiSelect) {
            feedback = Translation.tr("Select at least 2 modules to group")
            return
        }
        rememberHistory()
        const options = root._actionLayoutOptions()
        const result = shouldGroup
            ? Placement.groupSelectedModules(draft, targetIds, width, height, options, Appearance.fontSizeScale)
            : Placement.ungroupSelectedModules(draft, targetIds, width, height, options, Appearance.fontSizeScale)
        feedback = result.rejected || ""
        if (result.rejected)
            return
        const cleared = result.clearedEdgeJoinEdges ?? []
        if (cleared.length > 0) {
            const nextJoin = Object.assign({}, root.edgeJoinModules)
            for (let i = 0; i < cleared.length; ++i)
                nextJoin[cleared[i]] = false
            root.edgeJoinModules = nextJoin
        }
        draft = result.placements
        queueHistory()
    }
    function setGroupModulesForEdge(edgeName, enabled): void {
        if (!edgeName) return
        rememberHistory()
        const flag = Boolean(enabled)
        edgeJoinModules = Object.assign({}, edgeJoinModules, { [edgeName]: flag })
        if (draft.some(p => p && p.edge === edgeName && p.ungrouped === true)) {
            draft = draft.map(p => {
                if (!p || p.edge !== edgeName || p.ungrouped !== true)
                    return p
                const copy = Object.assign({}, p)
                delete copy.ungrouped
                return copy
            })
        }
    }
    function _makeDraftGalleryEntry(p, isGroupMember, groupKey): var {
        return {
            key: p.id,
            isGroup: false,
            isGroupMember: Boolean(isGroupMember),
            groupKey: String(groupKey || ""),
            expanded: false,
            inDraft: true,
            placementId: p.id,
            memberIds: [p.id],
            memberKinds: [p.kind],
            memberLabels: [Placement.label(p.kind)],
            memberCount: 1,
            detached: p.detached === true,
            kind: p.kind,
            title: Placement.label(p.kind),
            edge: p.edge,
            cornerWrap: p.cornerWrap === true,
            corner: p.cornerWrap === true ? Placement.cornerWrapCorner(p) : "",
            cavaStyle: p.kind === "cava" ? Placement.normalizeCavaStyle(p.cavaStyle) : "",
            autoHide: Placement.effectiveModuleAutoHide(p, root.legacyBarAutoHide),
            enabled: p.enabled !== false,
            locked: p.locked === true
        }
    }
    function _galleryEntryWidth(entry): real {
        const fs = Appearance.fontSizeScale
        if (entry?.isGroup)
            return (entry.expanded ? 112 : 164) * fs
        if (entry?.isGroupMember)
            return 112 * fs
        return 118 * fs
    }
    readonly property var galleryEntries: {
        if (!root.visible)
            return []
        const grps = root.editorGroups
        const groupByMember = ({})
        for (let gi = 0; gi < grps.length; ++gi) {
            const g = grps[gi]
            const members = g.memberIds ?? []
            for (let mi = 0; mi < members.length; ++mi)
                groupByMember[members[mi]] = g
        }
        const emittedGroups = ({})
        const entries = []
        for (let i = 0; i < draft.length; ++i) {
            const p = draft[i]
            if (!p) continue
            const grp = groupByMember[p.id] ?? null
            if (grp) {
                const gk = String(grp.stableKey || grp.key)
                if (emittedGroups[gk])
                    continue
                emittedGroups[gk] = true
                const expanded = Boolean(root.expandedGroupKeys[gk])
                const memberIds = Array.from(grp.memberIds ?? [])
                const memberPlacements = memberIds
                    .map(mid => draft.find(item => item && item.id === mid))
                    .filter(item => !!item)
                entries.push({
                    key: "group:" + gk,
                    groupKey: gk,
                    isGroup: true,
                    isGroupMember: false,
                    expanded: expanded,
                    inDraft: true,
                    placementId: memberIds[0] ?? p.id,
                    memberIds: memberIds,
                    memberKinds: memberPlacements.map(m => m.kind),
                    memberLabels: memberPlacements.map(m => Placement.label(m.kind)),
                    memberCount: memberPlacements.length,
                    detached: grp.detached === true,
                    kind: "group",
                    title: grp.detached ? Translation.tr("Island Group") : Translation.tr("Edge Group"),
                    edge: grp.edge,
                    cornerWrap: grp.cornerWrap === true,
                    corner: grp.cornerWrap === true ? String(grp.wrapCorner || "") : "",
                    cavaStyle: "",
                    autoHide: memberPlacements.some(m => Placement.effectiveModuleAutoHide(m, root.legacyBarAutoHide)),
                    enabled: true,
                    locked: memberPlacements.length > 0 && memberPlacements.every(m => m.locked === true)
                })
                if (expanded) {
                    for (let mi = 0; mi < memberPlacements.length; ++mi)
                        entries.push(root._makeDraftGalleryEntry(memberPlacements[mi], true, gk))
                }
                continue
            }
            entries.push(root._makeDraftGalleryEntry(p, false, ""))
        }
        for (const kind of Placement.catalog) {
            if (!draft.some(p => p.kind === kind)) {
                entries.push({
                    key: "catalog-" + kind,
                    isGroup: false,
                    isGroupMember: false,
                    groupKey: "",
                    expanded: false,
                    inDraft: false,
                    placementId: "",
                    memberIds: [],
                    memberKinds: [],
                    memberLabels: [],
                    memberCount: 0,
                    detached: false,
                    kind: kind,
                    title: Placement.label(kind),
                    edge: root.editingEdge,
                    cornerWrap: false,
                    corner: "",
                    cavaStyle: kind === "cava" ? "bars" : "",
                    autoHide: Placement.isDefaultAutoHideKind(kind),
                    enabled: false,
                    locked: false
                })
            }
        }
        return entries
    }
    readonly property var filteredGalleryEntries: {
        const q = moduleSearchText.trim().toLowerCase()
        if (!q) return galleryEntries
        const matchesEntry = entry =>
            entry.title.toLowerCase().includes(q)
            || entry.kind.toLowerCase().includes(q)
            || entry.edge.toLowerCase().includes(q)
            || (entry.isGroup && ("group".includes(q) || (entry.detached && "island".includes(q))))
            || (entry.memberLabels ?? []).some(lbl => String(lbl).toLowerCase().includes(q))
            || (entry.memberKinds ?? []).some(k => String(k).toLowerCase().includes(q))
            || (entry.autoHide && ("auto-hide".includes(q) || "autohide".includes(q)))
            || (entry.cavaStyle && (entry.cavaStyle.includes(q) || cavaStyleDisplayLabel(entry.cavaStyle).toLowerCase().includes(q)))
            || (entry.corner && cornerDisplayLabel(entry.corner).toLowerCase().includes(q))
        const out = []
        for (let i = 0; i < galleryEntries.length; ++i) {
            const entry = galleryEntries[i]
            if (matchesEntry(entry))
                out.push(entry)
            if (entry.isGroup && !entry.expanded) {
                const members = entry.memberIds ?? []
                for (let mi = 0; mi < members.length; ++mi) {
                    const p = draft.find(item => item && item.id === members[mi])
                    if (!p) continue
                    const memberEntry = root._makeDraftGalleryEntry(p, true, entry.groupKey)
                    if (matchesEntry(memberEntry))
                        out.push(memberEntry)
                }
            }
        }
        return out
    }
    ListModel { id: galleryEntriesModel }
    property var _galleryEntryByKey: ({})
    readonly property var _emptyGalleryEntry: ({
        key: "", isGroup: false, isGroupMember: false, groupKey: "", expanded: false,
        inDraft: false, placementId: "", memberIds: [], memberKinds: [], memberLabels: [],
        memberCount: 0, detached: false, kind: "widgets", title: "", edge: "top",
        cornerWrap: false, corner: "", cavaStyle: "", autoHide: false, enabled: false, locked: false
    })
    function _galleryStructureSignature(): string {
        const mIds = targetIds.join(",")
        let dSig = ""
        for (let i = 0; i < draft.length; ++i) {
            const p = draft[i]
            if (!p) continue
            dSig += (dSig.length ? "|" : "") + p.id + ":" + p.edge + ":" + (p.enabled !== false ? 1 : 0)
                + ":" + (p.detached ? 1 : 0) + ":" + (p.cornerWrap ? 1 : 0) + ":" + (p.ungrouped ? 1 : 0)
                + ":" + String(p.groupId ?? "")
        }
        let gSig = ""
        for (let gi = 0; gi < editorGroups.length; ++gi) {
            const g = editorGroups[gi]
            gSig += (gSig.length ? ";" : "") + String(g.stableKey || g.key) + "@" + g.edge + ":" + (g.memberIds ?? []).join(",")
        }
        return moduleSearchText.trim() + "#" + mIds + "#" + dSig + "#" + gSig + "#" + JSON.stringify(expandedGroupKeys)
    }
    function _syncGalleryEntriesModel(): void {
        if (!root.visible)
            return
        const sig = root._galleryStructureSignature()
        if (sig === root._lastSyncedGallerySig && galleryEntriesModel.count > 0)
            return
        const list = root.filteredGalleryEntries ?? []
        // While transitioning visible false->true, filteredGalleryEntries may still hold
        // the hidden-state [] before QML re-evaluates galleryEntries; never wipe warm
        // delegates or poison _lastSyncedGallerySig on an empty search when Placement.catalog is non-empty.
        if (list.length === 0 && root.moduleSearchText.trim().length === 0)
            return
        root._lastSyncedGallerySig = sig
        const nextMap = ({})
        const nextKeys = []
        for (let i = 0; i < list.length; ++i) {
            const entry = list[i]
            if (!entry) continue
            const k = String(entry.key ?? "")
            if (!k || nextMap[k] !== undefined) continue
            nextMap[k] = entry
            nextKeys.push(k)
        }
        root._galleryEntryByKey = nextMap
        let sameOrder = galleryEntriesModel.count === nextKeys.length
        if (sameOrder) {
            for (let i = 0; i < nextKeys.length; ++i) {
                if (String(galleryEntriesModel.get(i).entryKey) !== nextKeys[i]) {
                    sameOrder = false
                    break
                }
            }
        }
        if (sameOrder)
            return
        // Preserve existing delegates in-place when possible instead of destroying/recreating all tiles.
        const wanted = ({})
        for (let i = 0; i < nextKeys.length; ++i)
            wanted[nextKeys[i]] = true
        for (let i = galleryEntriesModel.count - 1; i >= 0; --i) {
            if (!wanted[String(galleryEntriesModel.get(i).entryKey)])
                galleryEntriesModel.remove(i)
        }
        for (let targetIdx = 0; targetIdx < nextKeys.length; ++targetIdx) {
            const k = nextKeys[targetIdx]
            let foundIdx = -1
            for (let j = targetIdx; j < galleryEntriesModel.count; ++j) {
                if (String(galleryEntriesModel.get(j).entryKey) === k) {
                    foundIdx = j
                    break
                }
            }
            if (foundIdx === targetIdx)
                continue
            if (foundIdx > targetIdx)
                galleryEntriesModel.move(foundIdx, targetIdx, 1)
            else
                galleryEntriesModel.insert(targetIdx, { entryKey: k })
        }
    }
    onFilteredGalleryEntriesChanged: root._syncGalleryEntriesModel()
    property string companionDraftEdge: "bottom"
    property real companionDraftAlong: 0.72
    property string _initialCompanionEdge: "bottom"
    property real _initialCompanionAlong: 0.72
    property bool _draggingCompanion: false
    readonly property alias companionMannequinItem: companionMannequin
    readonly property bool expandedControls: true
    property var draftPositions: []
    property var positionEdits: []
    property bool _positionsReplaced: false
    property alias previewKind:previewPositions.kind
    readonly property var previewPosition: Presentation.resolve(draftPositions,previewKind,outputOnly ? outputName : "")
    property alias previewHost:previewBody
    readonly property string previewNearbyCorner:
        Presentation.nearbyEdge(previewBody.edge,previewBody.along,
            previewBody.span,width,height)
    property real lastImpulse: 0
    property var inputRegions: []
    property bool _inputRegionsDirty: false
    function _syncInputRegionsNow(): void {
        _inputRegionsDirty = false
        const next = []
        const count = handleRepeater.count
        for (let i = 0; i < count; ++i) {
            const it = handleRepeater.itemAt(i)
            if (it && it.inputRegion)
                next.push(it.inputRegion)
        }
        root.inputRegions = next
    }
    function _scheduleInputRegionsSync(): void {
        if (_inputRegionsDirty)
            return
        _inputRegionsDirty = true
        Qt.callLater(() => {
            if (typeof root !== "undefined" && root && root._inputRegionsDirty)
                root._syncInputRegionsNow()
        })
    }
    readonly property string nearbyCorner: root.visible && selectedId.length > 0
        ? Placement.cornerForModule(moduleLayer.layoutRecords,selectedId,width,height) : ""
    readonly property string joinedStripCorner: root.visible && selectedId.length > 0 && !nearbyCorner
        ? Placement.joinedCornerForModule(moduleLayer.layoutRecords,selectedId,width,height,draftOptions) : ""
    readonly property var selected: draft.find(p => p.id === selectedId)
    readonly property var layoutConflicts: root.visible
        ? Placement.conflicts(moduleLayer.layoutRecords) : []
    property bool _batchingDraft: false
    property var _frozenDraft: null
    property var _frozenDraftOptions: null
    property int _presetSnapToken: 0
    readonly property var publishedDraft: _batchingDraft && _frozenDraft !== null ? _frozenDraft : draft
    readonly property var draftOptions: Object.assign({},Config.options?.abyss?.modules,{legacyDock:Placement.legacyDockSnapshot(Config.options),gap:gap,edgeSizes:edgeSizes,size:moduleScale,
        singleModuleExpansion:singleModuleExpansion,edgeThicknesses:edgeThicknesses,edgeWidthAffectsModules:edgeWidthAffectsModules,edgeJoinModules:edgeJoinModules,edgeModuleRadii:edgeModuleRadii,edgeRoundZeroCorners:edgeRoundZeroCorners,edgeThickness:AbyssStyle.perimeterThickness,barThickness:AbyssStyle.barThickness,cornerRadius:AbyssStyle.perimeterRadius,_snapToken:_presetSnapToken,_sliderDragging:_sliderDragging,
        cavaWidth:Math.max(48,Math.min(480,Number(Config.options?.bar?.cava?.width ?? 120))),cavaHeight:Math.max(10,Math.min(30,Number(Config.options?.bar?.cava?.height ?? 22))),mediaWidth:Math.max(120,Math.min(320,Number(Config.options?.bar?.media?.width ?? 180)))})
    readonly property var publishedDraftOptions: _batchingDraft && _frozenDraftOptions !== null ? _frozenDraftOptions : draftOptions
    readonly property var publishedDraftState: _draftInitialized ? ({ placements: publishedDraft, options: publishedDraftOptions }) : null
    function _actionLayoutOptions(extra = undefined): var {
        const base = Object.assign({}, draftOptions, {
            extents: moduleLayer?.measuredExtents ?? ({}),
            extentsByOrient: moduleLayer?._measuredExtentsByOrient ?? ({ h: {}, v: {}, cw: {} }),
            lastOrientById: moduleLayer?._lastOrientById ?? ({}),
            editing: true
        })
        return extra ? Object.assign(base, extra) : base
    }
    function _canAutoEnableJoinOnEdge(destEdge, isDetachedGroup): bool {
        if (!destEdge) return false
        if (isDetachedGroup) return true
        return root.edgeWidthAffectsModules[destEdge] === false
            || Placement.edgeThickness(root.draftOptions, destEdge, AbyssStyle.perimeterThickness) === 0
    }
    function _protectPreExistingDestinationPeers(placements, movedIds, destEdge, isDetachedGroup): var {
        if (!Array.isArray(placements) || !destEdge) return placements
        const existingIds = []
        for (let i = 0; i < placements.length; ++i) {
            const p = placements[i]
            if (p && p.enabled !== false && p.edge === destEdge
                    && !movedIds.includes(p.id)
                    && p.cornerWrap !== true && p.ungrouped !== true
                    && (p.detached === true) === Boolean(isDetachedGroup))
                existingIds.push(p.id)
        }
        if (!existingIds.length)
            return placements
        return placements.map(p => (p && existingIds.includes(p.id)) ? Object.assign({}, p, { ungrouped: true }) : p)
    }
    function _settlePostRotateGroup(): void {
        const pending = root._pendingRotateSettle
        root._pendingRotateSettle = null
        if (!pending || !root.visible || root._dragging || root.width <= 0 || root.height <= 0)
            return
        const orderIds = pending.orderIds ?? []
        const edgeKey = String(pending.edge || "")
        if (orderIds.length < 2 || !edgeKey)
            return
        const items = orderIds.map(id => root.draft.find(p => p && p.id === id)).filter(p => !!p)
        if (items.length !== orderIds.length || items.some(p => p.locked || p.cornerWrap === true || p.edge !== edgeKey))
            return
        const opts = root._actionLayoutOptions()
        const curRecords = Placement.geometry(root.draft, root.width, root.height, opts, Appearance.fontSizeScale)
        const optGap = Placement.bounded(opts?.gap, 8, 0, 32)
        const nearbyGap = optGap + 16
        const horiz = edgeKey === "top" || edgeKey === "bottom"
        const edgeLen = horiz ? root.width : root.height
        if (!(edgeLen > 0)) return
        const orderedRecs = orderIds.map(id => curRecords.find(r => r && r.id === id)).filter(r => !!r && r.span > 0 && r.edge === edgeKey)
        if (orderedRecs.length !== orderIds.length) return
        const byCurrentAlong = orderedRecs.slice().sort((a, b) => a.along - b.along || a.id.localeCompare(b.id))
        const curCenter = (byCurrentAlong[0].along + byCurrentAlong[byCurrentAlong.length - 1].along + byCurrentAlong[byCurrentAlong.length - 1].span) * 0.5
        const preGaps = pending.gaps ?? []
        let effGaps = []
        let totalSpan = orderedRecs.reduce((s, r) => s + r.span, 0)
        for (let gi = 0; gi < orderedRecs.length - 1; ++gi) {
            const gVal = gi < preGaps.length ? (preGaps[gi] <= nearbyGap ? optGap : preGaps[gi]) : optGap
            effGaps.push(gVal)
            totalSpan += gVal
        }
        let lowB = Infinity, highB = -Infinity
        for (let i = 0; i < orderedRecs.length; ++i) {
            if (Number.isFinite(orderedRecs[i].edgeStart)) lowB = Math.min(lowB, orderedRecs[i].edgeStart)
            if (Number.isFinite(orderedRecs[i].edgeEnd)) highB = Math.max(highB, orderedRecs[i].edgeEnd)
        }
        if (!(highB > lowB)) { lowB = 0; highB = edgeLen }
        if (totalSpan > highB - lowB) {
            effGaps = effGaps.map(() => optGap)
            totalSpan = orderedRecs.reduce((s, r) => s + r.span, 0) + optGap * Math.max(0, orderedRecs.length - 1)
        }
        if (totalSpan > highB - lowB) return
        const startPos = Math.max(lowB, Math.min(highB - totalSpan, curCenter - totalSpan * 0.5))
        let cur = startPos
        const posUpdates = ({})
        for (let i = 0; i < orderedRecs.length; ++i) {
            const rec = orderedRecs[i]
            posUpdates[rec.id] = Placement.bounded((cur + rec.span * 0.5) / edgeLen, 0.5, 0, 1)
            if (i < effGaps.length) cur += rec.span + effGaps[i]
        }
        const nextDraft = Placement.normalize(root.draft.map(p => (p && posUpdates[p.id] !== undefined)
            ? Object.assign({}, p, { position: posUpdates[p.id] })
            : p), "top")
        if (Placement.conflicts(Placement.geometry(nextDraft, root.width, root.height, opts, Appearance.fontSizeScale)).length > 0)
            return
        if (JSON.stringify(nextDraft) === JSON.stringify(root.draft))
            return
        const wasReady = root._historyReady
        root._historyReady = false
        try {
            root.draft = nextDraft
        } finally {
            root._lastSnapshot = root.snapshot()
            root._lastSelection = root.selectionState()
            root._historyReady = wasReady
        }
    }
    Timer {
        id: postRotateSettleTimer
        interval: 36
        repeat: false
        onTriggered: root._settlePostRotateGroup()
    }
    function _runBatchedDraftUpdate(snapLayout: bool, fn): void {
        const wasBatching = root._batchingDraft
        if (!wasBatching) {
            root._frozenDraft = root.draft
            root._frozenDraftOptions = root.draftOptions
            root._batchingDraft = true
        }
        if (snapLayout)
            root._presetSnapToken++
        try {
            fn()
        } finally {
            if (!wasBatching) {
                root._batchingDraft = false
                root._frozenDraft = null
                root._frozenDraftOptions = null
            }
        }
    }

    // Resolve the actual footprint on the current Edge and conservatively
    // predict the same centered control surface on alternate Edges. Merely
    // editing Bottom Edge or selecting its modules cannot relocate the toolbar.
    function toolbarFootprint(edge): var {
        if (edge === toolbarEdge && editorBody.targetRecord?.content)
            return editorBody.targetRecord.content
        const horizontal = edge === "top" || edge === "bottom"
        const length = horizontal ? width : height
        if (length <= 48) return null
        const horizontalDock = horizontal
            && (width - 48) >= 700 * Appearance.fontSizeScale
            && height >= 420 * Appearance.fontSizeScale
        const pad = horizontalDock ? 8 * Appearance.fontSizeScale : AbyssStyle.contentPadding
        const span = horizontal
            ? (horizontalDock
                ? Math.min(width-48,dockToolbarSpan)
                : Math.min(width-48,editingPopups ? ipcToolbarSpan : moduleToolbarSpan))
            : Math.min(height-48,Math.max(toolbar.implicitHeight
                + pad*2,height*.72))
        const depth = horizontal
            ? Math.min(Math.max(80,height*.65),toolbar.implicitHeight
                + pad*2)
            : Math.min(width-48,260*Appearance.fontSizeScale)
        // Use the same inset/padding/clamping rules as the real BodyHost.
        return Geometry.panel(width,height,edgeInsets,edge,
            (length-span)/2,span,depth,1,pad,[],true).content
    }

    function bestToolbarEdge(): string {
        if (externallyDocked) return "bottom"
        if (width<=48 || height<=48) return toolbarEdge
        const footprints = {}
        for (const edge of ["bottom","top","right","left"])
            footprints[edge] = toolbarFootprint(edge)
        let previewRects = []
        if (root.editingPopups) {
            // IPC previews are treated like modules: only their *actual*
            // intersection with the controls can force a relocation.
            if (previewBody.targetRecord?.content)
                previewRects = [previewBody.targetRecord.content]
        } else if (companionMannequin.visible && root._draggingCompanion) {
            previewRects = [{x: companionMannequin.x, y: companionMannequin.y, width: companionMannequin.width, height: companionMannequin.height}]
        }
        return Placement.toolbarEdgeForRects(toolbarEdge,footprints,
            moduleLayer.layoutRecords,previewRects)
    }

    function scheduleToolbarRelocation(): void {
        if (visible && !((root._dragging || root._sliderDragging) && root.externallyDocked))
            toolbarRelocate.restart()
    }

    function relocateToolbar(): void {
        if (root._dragging)
            return
        const next = bestToolbarEdge()
        if (next !== toolbarEdge)
            toolbarEdge = next
    }

    function refreshHandles(): void {
        const next = draft.map(p => String(p.id))
        let sameArr = handles.length === next.length
        if (sameArr) {
            for (let i = 0; i < next.length; ++i) {
                if (String(handles[i]) !== next[i]) {
                    sameArr = false
                    break
                }
            }
        }
        if (!sameArr)
            handles = next
        let sameModel = handlesModel.count === next.length
        if (sameModel) {
            for (let i = 0; i < next.length; ++i) {
                if (String(handlesModel.get(i).handleId) !== next[i]) {
                    sameModel = false
                    break
                }
            }
        }
        if (sameModel)
            return
        const wanted = ({})
        for (let i = 0; i < next.length; ++i)
            wanted[next[i]] = true
        for (let i = handlesModel.count - 1; i >= 0; --i) {
            if (!wanted[String(handlesModel.get(i).handleId)])
                handlesModel.remove(i)
        }
        for (let targetIdx = 0; targetIdx < next.length; ++targetIdx) {
            const id = next[targetIdx]
            let foundIdx = -1
            for (let j = targetIdx; j < handlesModel.count; ++j) {
                if (String(handlesModel.get(j).handleId) === id) {
                    foundIdx = j
                    break
                }
            }
            if (foundIdx === targetIdx)
                continue
            if (foundIdx > targetIdx)
                handlesModel.move(foundIdx, targetIdx, 1)
            else
                handlesModel.insert(targetIdx, { handleId: id })
        }
    }
    function selectionState(): var {
        return {selectedId:selectedId,selectedIds:Array.from(selectedIds),anchor:selectionAnchor}
    }
    function pruneSelection(): void {
        selectedIds=selectedIds.filter(id=>draft.some(p=>p.id===id))
        if(!draft.some(p=>p.id===selectedId))selectedId=selectedIds[selectedIds.length-1] || ""
        if(!draft.some(p=>p.id===selectionAnchor))selectionAnchor=selectedId
    }
    function select(id,ctrl=false,shift=false): void {
        if(!draft.some(p=>p.id===id))return
        rememberHistory()
        const next=ModuleSelection.select(targetIds,selectedId,selectionAnchor,
            id,ModuleSelection.orderedIds(draft),ctrl,shift)
        selectedIds=next.ids
        selectedId=next.primary
        selectionAnchor=next.anchor
        feedback=""
        if (root.splitSideDocks && !root.editingPopups) {
            if (root.selectedModuleHasSettings) {
                root.rightDockTab = "module"
                root._autoSwitchedToModuleTab = true
            } else if (root._autoSwitchedToModuleTab && root.rightDockTab === "module") {
                root.rightDockTab = "edge"
                root._autoSwitchedToModuleTab = false
            }
        }
        rememberHistory()
        root._requestModuleDockFocus()
    }
    function clearSelection(): void {
        root._pendingDockFocusAfterDrag = ""
        clearDrag()
        rememberHistory();selectedIds=[];selectedId="";selectionAnchor="";guides=[]
        if (root._autoSwitchedToModuleTab && root.rightDockTab === "module") {
            root.rightDockTab = "edge"
            root._autoSwitchedToModuleTab = false
        }
        rememberHistory()
    }
    function effectiveModuleSetting(kind, key, fallback): var {
        const instSettings = root.selected?.settings
        if (instSettings && typeof instSettings === "object" && instSettings[key] !== undefined)
            return instSettings[key]
        const globalVal = Config.options?.bar?.[kind]?.[key]
        if (globalVal !== undefined)
            return globalVal
        if (kind === "cava" && Config.options?.appearance?.cava?.[key] !== undefined)
            return Config.options.appearance.cava[key]
        if (kind === "dock") {
            const defDock = LayoutPresets.defaultModuleSection("dock")
            if (defDock && defDock[key] !== undefined)
                return defDock[key]
        }
        return fallback
    }
    function setModuleSetting(section, key, value): void {
        if (!section || !key || !root.targetIds.length)
            return
        root.batch("moduleSetting", { key: key, value: value })
    }
    function setModuleSettingsPatch(patch): void {
        if (!patch || typeof patch !== "object" || Array.isArray(patch) || !root.targetIds.length)
            return
        root.batch("moduleSetting", { patch: patch })
    }
    function resetSelectedModuleSettings(): void {
        const kind = root.selectedModuleSettingsKind
        if (!kind || !root.targetIds.length)
            return
        const defSection = LayoutPresets.defaultModuleSection(kind)
        if (!defSection)
            return
        const globalSection = Config.options?.bar?.[kind] ?? ({})
        let globalDiffersFromDefault = false
        const defKeys = Object.keys(defSection)
        for (let i = 0; i < defKeys.length; ++i) {
            const k = defKeys[i]
            const gVal = globalSection[k]
            if (gVal !== undefined && JSON.stringify(gVal) !== JSON.stringify(defSection[k])) {
                globalDiffersFromDefault = true
                break
            }
        }
        root.batch("resetModuleSettings", globalDiffersFromDefault ? defSection : null)
        if (kind === "cava") {
            Config.setNestedValues({
                "appearance.cava.sensitivity": 100,
                "appearance.cava.framerate": 30,
                "appearance.cava.stereo": true
            })
        }
    }
    function selectConfigurableKind(kind): void {
        const match = root.draft.find(p => p && p.kind === kind && p.enabled !== false)
            ?? root.draft.find(p => p && p.kind === kind)
        if (match)
            root.select(match.id)
    }
    function _editStateSignature(): string {
        return JSON.stringify({
            draft: draft,
            gap: gap,
            edgeSizes: edgeSizes,
            edgeThicknesses: edgeThicknesses,
            edgeWidthAffectsModules: edgeWidthAffectsModules,
            edgeJoinModules: edgeJoinModules,
            edgeModuleRadii: edgeModuleRadii,
            edgeRoundZeroCorners: edgeRoundZeroCorners,
            moduleScale: moduleScale,
            singleModuleExpansion: singleModuleExpansion,
            draftPositions: draftPositions,
            positionEdits: positionEdits,
            _positionsReplaced: _positionsReplaced,
            companionDraftEdge: companionDraftEdge,
            companionDraftAlong: companionDraftAlong
        })
    }
    function hasUnsavedChanges(): bool {
        if (!_draftInitialized || _initialEditSignature.length === 0)
            return false
        if (_dragging || _draggingCompanion || _sliderDragging)
            return true
        if (positionEdits.length > 0 || _positionsReplaced)
            return true
        if (_editStateSignature() !== _initialEditSignature)
            return true
        if (String(activePresetId ?? "") !== String(_initialActivePresetId ?? ""))
            return true
        return false
    }
    function snapshot(): var {
        return JSON.parse(JSON.stringify({draft:draft,gap:gap,edgeSizes:edgeSizes,
            edgeThicknesses:edgeThicknesses,edgeWidthAffectsModules:edgeWidthAffectsModules,
            edgeJoinModules:edgeJoinModules,edgeModuleRadii:edgeModuleRadii,edgeRoundZeroCorners:edgeRoundZeroCorners,moduleScale:moduleScale,
            singleModuleExpansion:singleModuleExpansion,outputOnly:outputOnly,
            draftPositions:draftPositions,positionEdits:positionEdits,_positionsReplaced:_positionsReplaced,
            activePresetId:activePresetId,_draftPresetDesktopWidgets:_draftPresetDesktopWidgets,
            desktopWidgets:root._captureCurrentDesktopWidgets(),
            companionDraftEdge:companionDraftEdge,companionDraftAlong:companionDraftAlong}))
    }
    function queueHistory(): void {
        if(!_historyReady || _historyQueued || _dragging || _sliderDragging)return
        _historyQueued=true
        Qt.callLater(()=>{
            _historyQueued=false
            if(!_historyReady || _dragging)return
            root.rememberHistory()
        })
    }
    function rememberHistory(): void {
        if(!_historyReady || _dragging)return
        if (_lastSnapshot === null) {
            _lastSnapshot = snapshot()
            _lastSelection = selectionState()
            return
        }
        const next=snapshot()
        if(JSON.stringify(next)===JSON.stringify(_lastSnapshot)){_lastSelection=selectionState();return}
        undoStack=undoStack.concat([{state:_lastSnapshot,selection:_lastSelection}]).slice(-64)
        _lastSnapshot=next;_lastSelection=selectionState()
    }
    function sourceSignature(): string {
        const options=Config.options?.abyss?.modules
        const values={configured:options?.configured,placements:Array.from(options?.placements || []),gap:options?.gap,size:options?.size}
        for(const key of ["edgeSizes","edgeThicknesses","edgeWidthAffectsModules","edgeJoinModules","edgeModuleRadii","edgeRoundZeroCorners","singleModuleExpansion"])values[key]=Placement.edgeMap(options?.[key])
        return JSON.stringify({global:values,profile:Array.from(options?.outputLayouts || []).find(p=>p.outputName===outputName) || null})
    }
    function _restoreSnapshot(state, selection): void {
        if (!state || typeof state !== "object") return
        _runBatchedDraftUpdate(true, () => {
            _historyReady=false;_dragging=false
            Object.keys(state).forEach(key => {
                if (key === "desktopWidgets")
                    return
                root[key] = JSON.parse(JSON.stringify(state[key]))
            })
            if (state.desktopWidgets !== undefined)
                root._applyDesktopWidgetsSnapshot(state.desktopWidgets)
            if (selection) {
                selectedIds=selection.selectedIds ?? []
                selectedId=selection.selectedId ?? ""
                selectionAnchor=selection.anchor ?? selectedId
                pruneSelection()
            } else {
                selectedIds=[];selectedId="";selectionAnchor=""
            }
            refreshHandles();guides=[];feedback="";clearDrag()
            _lastSnapshot=snapshot();_lastSelection=selectionState();_historyReady=true
        })
    }
    function undo(): void {
        _dragging=false;rememberHistory()
        if(!undoStack.length)return
        const previous=undoStack[undoStack.length-1]
        undoStack=undoStack.slice(0,-1)
        _restoreSnapshot(previous.state, previous.selection)
    }
    function restorePrePreset(): bool {
        if (_prePresetSnapshot === null) return false
        const saved = _prePresetSnapshot
        _prePresetSnapshot = null
        rememberHistory()
        _restoreSnapshot(saved, null)
        scheduleToolbarRelocation()
        feedback = Translation.tr("Restored previous layout")
        return true
    }
    function handleInputSubEscape(): bool {
        if (root.renamingPresetId.length > 0) {
            root.cancelRenamePreset()
            root.forceActiveFocus()
            return true
        }
        if (root.confirmDeletePresetId.length > 0) {
            root.cancelDeleteUserPreset()
            root.forceActiveFocus()
            return true
        }
        const searchField = horizontalDock.searchInputItem
        if (searchField && searchField.activeFocus) {
            if (searchField.text.length > 0) {
                searchField.text = ""
                root.moduleSearchText = ""
            }
            searchField.focus = false
            root.forceActiveFocus()
            return true
        }
        const presetField = presetsDockPane.item?.presetNameInputItem ?? null
        if (presetField && presetField.activeFocus) {
            presetField.focus = false
            root.forceActiveFocus()
            return true
        }
        if (root._dragging) {
            if (root._dragInitialDraft)
                root.draft = JSON.parse(JSON.stringify(root._dragInitialDraft))
            else if (root._dragOrigin)
                root.draft = root._dragOrigin
            if (root._dragInitialExpandedGroupKeys)
                root.expandedGroupKeys = Object.assign({}, root._dragInitialExpandedGroupKeys)
            if (root._dragPreEdgeJoinModules)
                root.edgeJoinModules = Object.assign({top:false,right:false,bottom:false,left:false}, root._dragPreEdgeJoinModules)
            if (root._dragInitialSelection) {
                root.selectedIds = Array.from(root._dragInitialSelection.selectedIds ?? [])
                root.selectedId = root._dragInitialSelection.selectedId ?? ""
                root.selectionAnchor = root._dragInitialSelection.anchor ?? root.selectedId
                root.pruneSelection()
            }
            root.clearDrag()
            root.guides = []
            root.feedback = ""
            return true
        }
        if (restorePrePreset()) return true
        return false
    }
    function clearEditSelection(): bool {
        if (!root.hasSelection)
            return false
        root.clearSelection()
        return true
    }
    function handleSubEscape(): bool {
        if (handleInputSubEscape()) return true
        if (clearEditSelection()) return true
        return false
    }
    function handleEscape(): bool {
        if (GlobalStates.desktopEditMode && GlobalStates.handleDesktopEditEscape(root.outputName))
            return true
        if (handleSubEscape()) return true
        finish(false)
        return true
    }
    function toggleLock(id): void {
        const p=draft.find(p=>p.id===id)
        if(!p)return
        const options=root._actionLayoutOptions()
        draft=Placement.setLocked(draft,id,!p.locked,width,height,options,Appearance.fontSizeScale,moduleLayer.renderedRecords)
        feedback=""
    }
    function batch(action,value): void {
        if(_dragging){feedback="Finish moving the module group before editing its settings";return}
        rememberHistory()
        const selectedWholeGrp = (action === "edge" && root.multiSelect)
            ? root.editorGroups.find(g => root.isWholeGroupSelected(g))
            : null
        const preRecords = moduleLayer.renderedRecords ?? moduleLayer.layoutRecords ?? []
        let rotateMeta = null
        if (action === "rotation" && root.multiSelect && targets.every(p => !p.locked && p.cornerWrap !== true)) {
            const firstEdge = targets[0]?.edge ?? ""
            if (firstEdge && targets.every(p => p.edge === firstEdge)) {
                const ordered = preRecords.filter(r => r && targetIds.includes(r.id) && r.span > 0 && r.edge === firstEdge)
                    .sort((a, b) => a.along - b.along || a.id.localeCompare(b.id))
                if (ordered.length >= 2) {
                    const gaps = []
                    for (let gi = 1; gi < ordered.length; ++gi)
                        gaps.push(Math.max(0, ordered[gi].along - (ordered[gi - 1].along + ordered[gi - 1].span)))
                    rotateMeta = { edge: firstEdge, orderIds: ordered.map(r => r.id), gaps: gaps }
                }
            }
        }
        const options=root._actionLayoutOptions()
        const result=Placement.checkedBatch(draft,targetIds,action,value,width,height,options,Appearance.fontSizeScale,preRecords)
        feedback=result.rejected || ""
        if(result.rejected)return
        let nextPlacements = result.placements
        const explicitWholeGroupBatch = Boolean(selectedWholeGrp) && targets.length >= 2
            && Placement.hasExplicitGroup(targets[0])
            && targets.every(p => Placement.explicitGroupId(p) === Placement.explicitGroupId(targets[0]))
        if (selectedWholeGrp && !explicitWholeGroupBatch) {
            const destEdge = String(value)
            const isDetGrp = selectedWholeGrp.detached === true
            if (root._canAutoEnableJoinOnEdge(destEdge, isDetGrp) && root.edgeJoinModules[destEdge] !== true) {
                nextPlacements = root._protectPreExistingDestinationPeers(nextPlacements, targetIds, destEdge, isDetGrp)
                root.edgeJoinModules = Object.assign({}, root.edgeJoinModules, { [destEdge]: true })
            }
        }
        draft=nextPlacements
        if(action==="remove")refreshHandles()
        if(rotateMeta) {
            root._pendingRotateSettle = rotateMeta
            postRotateSettleTimer.restart()
        }
    }
    function lockSelection(): void {batch("locked",!allTargetsLocked)}
    function rotateSelection(): void {
        if(!targets.length){feedback="Select a module first";return}
        if(targets.some(p=>p.cornerWrap===true && !Placement.canRotateCornerWrap(p.kind))){feedback="Straighten corner-wrapped modules before rotating";return}
        if(!canRotateSelection){feedback="This module type does not support manual rotation";return}
        batch("rotation","step")
    }
    property bool _innerGroupDrag: false
    property var _innerGroupDragInfo: null
    property bool _detachHoldActive: false
    property real _detachHoldProgress: 0
    property real _detachRingX: 0
    property real _detachRingY: 0
    property string _detachMemberId: ""
    property string _detachMemberKind: ""
    property real _detachPointerX: 0
    property real _detachPointerY: 0
    property var _postDetachAnchor: null
    property int detachHoldDurationMs: 700
    NumberAnimation {
        id: detachHoldAnim
        target: root
        property: "_detachHoldProgress"
        from: 0
        to: 1
        duration: Math.max(120, root.detachHoldDurationMs)
        easing.type: Easing.Linear
        onFinished: {
            if (root._detachHoldActive && root._dragging && root._innerGroupDrag)
                root._completeDetachFromGroup()
        }
    }
    function _cancelDetachHold(): void {
        detachHoldAnim.stop()
        _detachHoldActive = false
        _detachHoldProgress = 0
    }
    function _isPointerOutsideInnerGroup(info, px, py): bool {
        if (!info) return false
        const fs = Appearance.fontSizeScale
        const marginCross = Math.max(24, Math.round(26 * fs))
        const marginAlong = Math.max(36, Math.round(40 * fs))
        if (info.horizontal) {
            return py < info.y - marginCross
                || py > info.y + info.height + marginCross
                || px < info.x - marginAlong
                || px > info.x + info.width + marginAlong
        }
        return px < info.x - marginCross
            || px > info.x + info.width + marginCross
            || py < info.y - marginAlong
            || py > info.y + info.height + marginAlong
    }
    function _completeDetachFromGroup(): void {
        if (!_dragging || !_innerGroupDrag || !_innerGroupDragInfo || !_detachMemberId)
            return
        const id = _detachMemberId
        const info = _innerGroupDragInfo
        const px = _detachPointerX
        const py = _detachPointerY
        const prevStableKey = String(info.stableKey || "")
        const wasExpanded = prevStableKey.length > 0 && Boolean(root.expandedGroupKeys[prevStableKey])
        _cancelDetachHold()
        _innerGroupDrag = false
        _innerGroupDragInfo = null
        const options = root._actionLayoutOptions()
        const result = Placement.detachFromGroup(
            draft, id, info.memberIds, px, py, width, height, options, Appearance.fontSizeScale)
        feedback = result.rejected || Translation.tr("Detached from group")
        if (result.rejected)
            return
        if (wasExpanded) {
            const remIds = Array.from(info.memberIds || []).filter(mid => mid && mid !== id)
            const nextExpanded = Object.assign({}, root.expandedGroupKeys)
            delete nextExpanded[prevStableKey]
            if (remIds.length >= 2) {
                const remKey = (info.detached ? "island:" : "edge:") + remIds.slice().sort().join(",")
                nextExpanded[remKey] = true
            }
            root.expandedGroupKeys = nextExpanded
        }
        draft = result.placements
        selectedIds = [id]
        selectedId = id
        selectionAnchor = id
        const updatedRecs = Placement.geometry(draft, width, height, options, Appearance.fontSizeScale)
        const own = updatedRecs.find(r => r && r.id === id)
        // Refresh drag origin/records after detach so any continued drag (including
        // bending into a corner) uses the post-detach layout and never resurrects old groupId.
        _dragOrigin = JSON.parse(JSON.stringify(draft))
        _dragRecords = JSON.parse(JSON.stringify(updatedRecs))
        _dragStartCorner = ""
        _dragStraightOriginInfo = root._computeStraightOriginInfo(
            draft, [id], id, updatedRecs, px, py, options, Appearance.fontSizeScale)
        // Center dragContext at the pointer with a small post-detach deadzone so
        // minor hand jitter on release keeps the cleanly popped position while
        // intentional continued dragging follows the pointer without phantom offset.
        _dragContext = own ? { edge: own.edge, originX: px, originY: py, dx: 0, dy: 0, along: 0, cross: 0 } : null
        _postDetachAnchor = { x: px, y: py }
        editingEdge = draft.find(p => p && p.id === id)?.edge ?? editingEdge
        root.scheduleToolbarRelocation()
    }
    function updateInnerGroupDrag(id, x, y): void {
        const info = _innerGroupDragInfo
        if (!info) return
        _detachMemberId = id
        _detachPointerX = x
        _detachPointerY = y
        if (_isPointerOutsideInnerGroup(info, x, y)) {
            _detachRingX = x
            _detachRingY = y
            guides = []
            if (!_detachHoldActive) {
                _detachHoldActive = true
                _detachHoldProgress = 0
                detachHoldAnim.restart()
            }
            return
        }
        if (_detachHoldActive)
            _cancelDetachHold()
        const options = root._actionLayoutOptions()
        const pointerCoord = info.horizontal ? x : y
        const result = Placement.reorderGroupMember(
            draft, id, info.memberIds, pointerCoord, width, height, options, Appearance.fontSizeScale)
        feedback = result.rejected || ""
        if (result.rejected)
            return
        if (result.changed) {
            draft = result.placements
            const nextOrder = (result.order && typeof result.order.length === "number") ? Array.from(result.order) : []
            if (nextOrder.length >= 2)
                _innerGroupDragInfo = Object.assign({}, info, { memberIds: nextOrder })
        }
    }
    property bool _islandHoldActive: false
    property string _islandHoldMode: ""
    property real _islandHoldProgress: 0
    property real _islandRingX: 0
    property real _islandRingY: 0
    property string _islandHoldEdge: ""
    property bool _islandConvertedInDrag: false
    property string _islandLastConvertedMode: ""
    property var _islandHoldIds: []
    property int islandHoldDurationMs: 650
    property string _dragPrimaryId: ""
    property var _dragStartPoint: null
    property string _dragStartCorner: ""
    property var _dragGroupOrderIds: []
    property var _dragCornerGrabOffset: ({ x: 0, y: 0 })
    property bool _bentInCurrentDrag: false
    property string _dragCornerTrainCorner: ""
    property var _dragCornerTrainIds: []
    property real _dragCornerTrainGrabDeltaU: 0
    property var _dragStraightOriginInfo: null
    property var _dragCornerEntryDetentGuide: null
    property var _postIslandAnchor: null
    property var _dragInitialDraft: null
    property var _dragInitialSelection: null
    property var _dragInitialExpandedGroupKeys: null
    NumberAnimation {
        id: islandHoldAnim
        target: root
        property: "_islandHoldProgress"
        from: 0
        to: 1
        duration: Math.max(120, root.islandHoldDurationMs)
        easing.type: Easing.Linear
        onFinished: {
            if (root._islandHoldActive && root._dragging)
                root._completeIslandToggle()
        }
    }
    function _cancelIslandHold(): void {
        islandHoldAnim.stop()
        _islandHoldActive = false
        _islandHoldMode = ""
        _islandHoldProgress = 0
        _islandHoldIds = []
    }
    function _cornerDist(corner, px, py): real {
        if (corner === "topRight") return Math.max(Math.max(0, root.width - px), Math.max(0, py))
        if (corner === "bottomLeft") return Math.max(Math.max(0, px), Math.max(0, root.height - py))
        if (corner === "bottomRight") return Math.max(Math.max(0, root.width - px), Math.max(0, root.height - py))
        return Math.max(Math.max(0, px), Math.max(0, py))
    }
    function _computeCornerGrabOffset(corner, cwRec, startX, startY): var {
        if (!corner || !Number.isFinite(startX) || !Number.isFinite(startY))
            return { x: 0, y: 0 }
        const ce = Placement.cornerEdges(corner)
        const insetX = Number(cwRec?.wrapInsetX ?? 8)
        const insetY = Number(cwRec?.wrapInsetY ?? 8)
        const thick = Number(cwRec?.wrapThickness ?? (32 * Appearance.fontSizeScale))
        const anchorX = ce.hStart
            ? Math.min(root.width, insetX + thick * 0.5)
            : Math.max(0, root.width - insetX - thick * 0.5)
        const anchorY = ce.vStart
            ? Math.min(root.height, insetY + thick * 0.5)
            : Math.max(0, root.height - insetY - thick * 0.5)
        return { x: startX - anchorX, y: startY - anchorY }
    }
    function _evalCornerZoneForDrag(rawX, rawY, fs, enterR, exitR, curCorner): string {
        if (!curCorner)
            return Placement.detectCornerZone(rawX, rawY, width, height, fs, enterR, exitR, "")
        const directEnter = Placement.detectCornerZone(rawX, rawY, width, height, fs, enterR, exitR, "")
        if (directEnter.length > 0 && directEnter !== curCorner)
            return directEnter
        const offX = Number(root._dragCornerGrabOffset?.x ?? 0)
        const offY = Number(root._dragCornerGrabOffset?.y ?? 0)
        const adjX = rawX - offX
        const adjY = rawY - offY
        return root._cornerDist(curCorner, adjX, adjY) <= exitR ? curCorner : ""
    }
    function _evaluateIslandHoldZone(rawX, rawY, dragIds): bool {
        if (!root._dragging || root._innerGroupDrag || !Number.isFinite(rawX) || !Number.isFinite(rawY)) {
            _cancelIslandHold()
            return false
        }
        const ids = Array.from(dragIds || []).filter(mid => draft.some(p => p && p.id === mid))
        const dragItems = ids.map(mid => draft.find(p => p && p.id === mid)).filter(p => !!p)
        if (!dragItems.length || dragItems.some(p => p.locked)) {
            _cancelIslandHold()
            return false
        }
        const fs = Appearance.fontSizeScale
        const dTop = rawY
        const dBot = root.height - rawY
        const dLeft = rawX
        const dRight = root.width - rawX
        const minEdgeDist = Math.min(dTop, dBot, dLeft, dRight)
        const nearestEdge = dTop === minEdgeDist ? "top"
            : (dBot === minEdgeDist ? "bottom" : (dLeft === minEdgeDist ? "left" : "right"))
        const refEdge = dragItems[0].edge || nearestEdge
        const edgeT = Placement.edgeThickness(root.draftOptions, refEdge, AbyssStyle.perimeterThickness)
        const nearestEdgeT = Placement.edgeThickness(root.draftOptions, nearestEdge, AbyssStyle.perimeterThickness)
        const pullOutThreshold = Math.min(
            Math.min(root.width, root.height) * 0.28,
            Math.max(76 * fs, Math.max(edgeT, 44 * fs) + 28 * fs)
        )
        const attachRimThreshold = Math.max(
            Math.round(11 * fs),
            Math.min(Math.round(32 * fs), Math.round(nearestEdgeT * 0.85 + 2))
        )
        const anyAttached = dragItems.some(p => p.detached !== true)
        const anyDetached = dragItems.some(p => p.detached === true)
        const allCanDetach = dragItems.every(p => Placement.canDetachModule(p.kind))
        const alreadyBent = dragItems.some(p => p.cornerWrap === true)
        const canBendIntoCorner = dragItems.length === 1
            ? Placement.canCornerWrap(dragItems[0].kind)
            : (dragItems.some(p => Placement.canCornerWrap(p.kind))
                && dragItems.every(p => p.edge === dragItems[0].edge && (p.detached === true) === (dragItems[0].detached === true)))
        const inCornerEnterZone = Placement.detectCornerZone(
            rawX, rawY, root.width, root.height, fs, Math.round(68 * fs), Math.round(116 * fs), "") !== ""
        const suppressAttachInCorner = root._bentInCurrentDrag
            || (!alreadyBent && canBendIntoCorner && inCornerEnterZone)

        if (minEdgeDist > pullOutThreshold && anyAttached && allCanDetach) {
            if (_islandConvertedInDrag && _islandLastConvertedMode === "detach")
                return false
            _islandRingX = rawX
            _islandRingY = rawY
            guides = []
            if (!_islandHoldActive || _islandHoldMode !== "detach") {
                _islandHoldMode = "detach"
                _islandHoldIds = ids
                _islandHoldEdge = refEdge
                _islandHoldActive = true
                _islandHoldProgress = 0
                islandHoldAnim.restart()
            }
            return true
        }
        if (minEdgeDist <= attachRimThreshold && anyDetached && !suppressAttachInCorner) {
            if (_islandConvertedInDrag && _islandLastConvertedMode === "attach")
                return false
            _islandRingX = rawX
            _islandRingY = rawY
            if (!_islandHoldActive || _islandHoldMode !== "attach") {
                _islandHoldMode = "attach"
                _islandHoldIds = ids
                _islandHoldEdge = nearestEdge
                _islandHoldActive = true
                _islandHoldProgress = 0
                islandHoldAnim.restart()
            }
            return false
        }
        if (_islandHoldActive) {
            if (_islandHoldMode === "detach" && minEdgeDist <= pullOutThreshold - 10 * fs) {
                _cancelIslandHold()
            } else if (_islandHoldMode === "attach" && (minEdgeDist > attachRimThreshold + 8 * fs || suppressAttachInCorner)) {
                _cancelIslandHold()
            } else {
                _islandRingX = rawX
                _islandRingY = rawY
                if (_islandHoldMode === "detach")
                    return true
            }
        }
        if (_islandConvertedInDrag && minEdgeDist > attachRimThreshold + 12 * fs && minEdgeDist <= pullOutThreshold - 10 * fs) {
            _islandConvertedInDrag = false
            _islandLastConvertedMode = ""
        }
        return false
    }
    function _computeTrainOffsetFromLayout(placements, trainIds, corner, records, options, fs): real {
        if (!placements || !trainIds || !trainIds.length || !corner)
            return 0
        const cwIdx = trainIds.findIndex(mid => {
            const pl = placements.find(p => p && p.id === mid)
            return pl && pl.cornerWrap === true && Placement.cornerWrapCorner(pl) === corner
        })
        if (cwIdx < 0)
            return 0
        const cwId = trainIds[cwIdx]
        const cwPl = placements.find(p => p && p.id === cwId)
        const cwRec = (records || []).find(r => r && r.id === cwId)
        const slide = Number.isFinite(Number(cwRec?.cornerSlide ?? cwPl?.cornerSlide))
            ? Number(cwRec?.cornerSlide ?? cwPl?.cornerSlide) : 0.5
        const m = Placement.measureCornerTrainSpans(placements, trainIds, corner, width, height, options, fs)
        const mCwIdx = (m.ids && m.ids.length) ? m.ids.indexOf(cwId) : -1
        if (m.error || mCwIdx < 0 || !m.spans || !m.spans.length) {
            const gapOpt = Placement.bounded(options?.gap, 8, 0, 32)
            const fallbackSpan = id => {
                const orig = placements.find(p => p && p.id === id)
                return Math.max(24, Placement.placementDefaultExtent(orig, options, false) * fs)
            }
            let fOff = slide * fallbackSpan(cwId)
            for (let fk = 0; fk < cwIdx; ++fk)
                fOff += fallbackSpan(trainIds[fk]) + gapOpt
            return fOff
        }
        let off = slide * m.spans[mCwIdx]
        for (let k = 0; k < mCwIdx; ++k)
            off += m.spans[k] + m.gapOpt
        return off
    }
    function _computeStraightOriginInfo(pls, ids, primaryId, recs, anchorX, anchorY, options, fs): var {
        if (!pls || !ids || !ids.length || !recs || !recs.length)
            return null
        const items = ids.map(mid => pls.find(p => p && p.id === mid)).filter(p => !!p)
        if (!items.length || items.some(p => p.cornerWrap === true))
            return null
        const edge = items[0].edge
        if (!edge || items.some(p => p.edge !== edge))
            return null
        const horiz = edge === "top" || edge === "bottom"
        const dragRecs = ids.map(mid => recs.find(r => r && r.id === mid)).filter(r => !!r && r.content)
        if (dragRecs.length !== ids.length)
            return null
        let minAlong = Infinity, maxAlong = -Infinity, sumLen = 0
        const gapOpt = Placement.bounded(options?.gap, 8, 0, 32)
        for (let i = 0; i < dragRecs.length; ++i) {
            const r = dragRecs[i]
            const a0 = horiz ? Number(r.content.x) : Number(r.content.y)
            const s0 = horiz ? Number(r.content.width) : Number(r.content.height)
            minAlong = Math.min(minAlong, a0)
            maxAlong = Math.max(maxAlong, a0 + s0)
            sumLen += s0 + (i > 0 ? gapOpt : 0)
        }
        const primRec = dragRecs.find(r => r.id === primaryId) || dragRecs[0]
        const primCenter = horiz
            ? (Number(primRec.content.x) + Number(primRec.content.width) * 0.5)
            : (Number(primRec.content.y) + Number(primRec.content.height) * 0.5)
        const isDet = items[0].detached === true
        const cwAdjEdges = edge === "top" || edge === "bottom"
            ? { startCorner: edge === "top" ? "topLeft" : "bottomLeft", endCorner: edge === "top" ? "topRight" : "bottomRight" }
            : { startCorner: edge === "left" ? "topLeft" : "topRight", endCorner: edge === "left" ? "bottomLeft" : "bottomRight" }
        const adjStart = horiz ? "left" : "top"
        const adjEnd = horiz ? "right" : "bottom"
        const baseInsetStart = isDet
            ? Placement.detachedEdgeOffset(adjStart, options, fs, Placement.attachedStripDepthForEdge(pls, adjStart, options, fs))
            : (ids.length === 1 && items[0].kind === "cava" ? 2 : 8)
        const baseInsetEnd = isDet
            ? Placement.detachedEdgeOffset(adjEnd, options, fs, Placement.attachedStripDepthForEdge(pls, adjEnd, options, fs))
            : (ids.length === 1 && items[0].kind === "cava" ? 2 : 8)
        return {
            edge: edge,
            horiz: horiz,
            minAlong: minAlong,
            maxAlong: maxAlong,
            totalSpan: sumLen,
            primCenter: primCenter,
            anchorX: Number.isFinite(anchorX) ? anchorX : primCenter,
            anchorY: Number.isFinite(anchorY) ? anchorY : primCenter,
            startCorner: cwAdjEdges.startCorner,
            endCorner: cwAdjEdges.endCorner,
            insetStart: Math.max(8, baseInsetStart),
            insetEnd: Math.max(8, baseInsetEnd)
        }
    }
    function _completeIslandToggle(): void {
        if (!_dragging || !_islandHoldActive)
            return
        const wantDetached = _islandHoldMode === "detach"
        const ids = Array.from(_islandHoldIds || []).filter(mid => draft.some(p => p && p.id === mid))
        const ringX = _islandRingX
        const ringY = _islandRingY
        _cancelIslandHold()
        if (!ids.length)
            return
        const options = root._actionLayoutOptions()
        const preRecords = moduleLayer.renderedRecords ?? moduleLayer.layoutRecords ?? []
        const result = Placement.checkedBatch(draft, ids, "detached", wantDetached, width, height, options, Appearance.fontSizeScale, preRecords)
        if (result.rejected) {
            feedback = result.rejected
            return
        }
        draft = result.placements
        _dragRequest = null
        _islandConvertedInDrag = true
        _islandLastConvertedMode = wantDetached ? "detach" : "attach"
        _postIslandAnchor = { x: ringX, y: ringY }
        _dragOrigin = JSON.parse(JSON.stringify(draft))
        const updatedRecs = Placement.geometry(draft, width, height, options, Appearance.fontSizeScale)
        _dragRecords = JSON.parse(JSON.stringify(updatedRecs))
        const primary = _dragPrimaryId || ids[0]
        const ownRec = updatedRecs.find(r => r && r.id === primary)
        _dragContext = ownRec
            ? { edge: ownRec.edge, originX: ringX, originY: ringY, dx: 0, dy: 0, along: 0, cross: 0, cornerWrap: ownRec.cornerWrap === true }
            : null
        if (root._dragCornerTrainCorner.length > 0 && root._dragCornerTrainIds.length > 0) {
            const curTrainOff = root._computeTrainOffsetFromLayout(
                draft, root._dragCornerTrainIds, root._dragCornerTrainCorner, updatedRecs, options, Appearance.fontSizeScale)
            const uNow = Placement.cornerLocalCoords(root._dragCornerTrainCorner, ringX, ringY, width, height).u
            root._dragCornerTrainGrabDeltaU = curTrainOff - uNow
            root._dragStraightOriginInfo = null
        } else {
            root._dragStraightOriginInfo = root._computeStraightOriginInfo(
                draft, ids, primary, updatedRecs, ringX, ringY, options, Appearance.fontSizeScale)
        }
        feedback = wantDetached
            ? (ids.length > 1 ? Translation.tr("Converted to Island Modules") : Translation.tr("Converted to Island Module"))
            : Translation.tr("Attached to Screen Edge")
        root.scheduleToolbarRelocation()
    }
    function _tryHandleCornerBendDrag(id, rawX, rawY, snap, reflow): bool {
        root._dragCornerEntryDetentGuide = null
        if (!root._dragging || root._innerGroupDrag || !Number.isFinite(rawX) || !Number.isFinite(rawY))
            return false
        const fs = Appearance.fontSizeScale
        const enterR = Math.round(68 * fs)
        const detentActive = Boolean(snap && snapEnabled)
        const options = root._actionLayoutOptions()
        const liveRecs = moduleLayer.renderedRecords ?? moduleLayer.layoutRecords ?? []

        const orderIds = multiSelect
            ? ((_dragGroupOrderIds && _dragGroupOrderIds.length === targetIds.length
                    && _dragGroupOrderIds.every(mid => targetIds.includes(mid)))
                ? _dragGroupOrderIds
                : targetIds)
            : [id]
        const dragItems = orderIds.map(mid => draft.find(p => p && p.id === mid)).filter(p => !!p)
        if (!dragItems.length || dragItems.length !== orderIds.length || dragItems.some(p => p.locked || p.enabled === false))
            return false
        if (dragItems.some(p => (p.detached === true) !== (dragItems[0].detached === true)))
            return false
        const cwItem = dragItems.find(p => p.cornerWrap === true) ?? null
        const curCorner = cwItem ? Placement.cornerWrapCorner(cwItem) : ""

        if (curCorner.length > 0) {
            if (_islandHoldActive || reflow)
                return true
            if (root._dragCornerTrainCorner !== curCorner || root._dragCornerTrainIds.length !== orderIds.length) {
                const initIds = Placement.cornerTrainOrder(draft, orderIds, curCorner, _dragRecords || liveRecs)
                root._dragCornerTrainCorner = curCorner
                root._dragCornerTrainIds = initIds
                const initOff = root._computeTrainOffsetFromLayout(draft, initIds, curCorner, _dragRecords || liveRecs, options, fs)
                const initU = Placement.cornerLocalCoords(curCorner, rawX, rawY, width, height).u
                root._dragCornerTrainGrabDeltaU = initOff - initU
            }
            const directEnter = Placement.detectCornerZone(rawX, rawY, width, height, fs, enterR, Math.round(116 * fs), "")
            if (directEnter.length > 0 && directEnter !== curCorner && directEnter !== _dragStartCorner) {
                const ceNew = Placement.cornerEdges(directEnter)
                const nextTrainIds = Placement.cornerTrainOrder(draft, root._dragCornerTrainIds, directEnter, liveRecs)
                const uNew = Placement.cornerLocalCoords(directEnter, rawX, rawY, width, height).u
                if (nextTrainIds.length >= 2) {
                    const gb = Placement.bendGroupAtCorner(_dragOrigin || draft, nextTrainIds, directEnter, ceNew.horizontal, width, height, options, fs, 0.5)
                    if (!gb.rejected) {
                        draft = gb.placements
                        guides = detentActive ? [{ kind: "cornerCenter", corner: directEnter, label: Translation.tr("Center") }] : []
                        feedback = ""
                        _bentInCurrentDrag = true
                        _dragCornerTrainCorner = directEnter
                        _dragCornerTrainIds = Placement.cornerTrainOrder(draft, nextTrainIds, directEnter, Placement.geometry(draft, width, height, options, fs))
                        const updRecs = Placement.geometry(draft, width, height, options, fs)
                        _dragOrigin = JSON.parse(JSON.stringify(draft))
                        _dragRecords = JSON.parse(JSON.stringify(updRecs))
                        const newOff = root._computeTrainOffsetFromLayout(draft, _dragCornerTrainIds, directEnter, updRecs, options, fs)
                        root._dragCornerTrainGrabDeltaU = newOff - uNew
                        editingEdge = gb.armEdge || editingEdge
                        root.scheduleToolbarRelocation()
                        return true
                    }
                } else {
                    const sb = Placement.bendModuleAtCorner(_dragOrigin || draft, nextTrainIds[0], directEnter, width, height, options, fs, 0.5)
                    if (!sb.rejected) {
                        draft = sb.placements
                        guides = detentActive ? [{ kind: "cornerCenter", corner: directEnter, label: Translation.tr("Center") }] : []
                        feedback = ""
                        _bentInCurrentDrag = true
                        _dragCornerTrainCorner = directEnter
                        _dragCornerTrainIds = nextTrainIds
                        const updRecs = Placement.geometry(draft, width, height, options, fs)
                        _dragOrigin = JSON.parse(JSON.stringify(draft))
                        _dragRecords = JSON.parse(JSON.stringify(updRecs))
                        const newOff = root._computeTrainOffsetFromLayout(draft, _dragCornerTrainIds, directEnter, updRecs, options, fs)
                        root._dragCornerTrainGrabDeltaU = newOff - uNew
                        editingEdge = draft.find(p => p && p.id === nextTrainIds[0])?.edge ?? editingEdge
                        root.scheduleToolbarRelocation()
                        return true
                    }
                }
            }

            const cwLiveRec = liveRecs.find(r => r && r.id === cwItem.id)
            const ceCur = Placement.cornerEdges(curCorner)
            const projEdge = Placement.project(rawX, rawY, width, height).edge
            if (projEdge !== ceCur.horizontal && projEdge !== ceCur.vertical) {
                const strFar = orderIds.length >= 2
                    ? Placement.straightenGroupToPoint(_dragOrigin || draft, orderIds, id, rawX, rawY, width, height, options, fs, snap && snapEnabled)
                    : Placement.straightenModuleToPoint(draft, id, rawX, rawY, width, height, options, fs, snap && snapEnabled)
                if (strFar.rejected) {
                    feedback = strFar.rejected
                    return true
                }
                draft = strFar.placements
                guides = strFar.guides ?? []
                feedback = ""
                _dragStartCorner = ""
                _bentInCurrentDrag = false
                _dragCornerGrabOffset = { x: 0, y: 0 }
                root._dragCornerTrainCorner = ""
                root._dragCornerTrainIds = []
                root._dragCornerTrainGrabDeltaU = 0
                _dragRequest = null
                const destEdgeFar = draft.find(p => p && p.id === id)?.edge ?? projEdge
                editingEdge = destEdgeFar
                _dragOrigin = JSON.parse(JSON.stringify(draft))
                const updRecsFar = Placement.geometry(draft, width, height, options, fs)
                _dragRecords = JSON.parse(JSON.stringify(updRecsFar))
                const ownRFar = updRecsFar.find(r => r && r.id === id)
                _dragContext = ownRFar ? Placement.dragContext(ownRFar, rawX, rawY) : null
                root._dragStraightOriginInfo = root._computeStraightOriginInfo(
                    draft, orderIds, id, updRecsFar, rawX, rawY, options, fs)
                root.scheduleToolbarRelocation()
                return true
            }
            const cornerLoc = Placement.cornerLocalCoords(curCorner, rawX, rawY, width, height)
            const hCorridor = Math.max(Math.round(64 * fs), Number(cwLiveRec?.wrapHorizontalRect?.height ?? 32) + Math.round(32 * fs))
            const vCorridor = Math.max(Math.round(72 * fs), Number(cwLiveRec?.wrapVerticalRect?.width ?? 32) + Math.round(36 * fs))
            const holdVicinity = Math.round(240 * fs)
            if (cornerLoc.lx > vCorridor && cornerLoc.ly > hCorridor && cornerLoc.lx <= holdVicinity && cornerLoc.ly <= holdVicinity)
                return true

            const uNow = cornerLoc.u
            const nextOffset = uNow + root._dragCornerTrainGrabDeltaU
            const det = Placement.applyCornerSlideDetent(
                _dragOrigin || draft, root._dragCornerTrainIds, curCorner, nextOffset, width, height, options, fs,
                { enabled: detentActive })
            const slideRes = Placement.slideTrainAroundCorner(
                _dragOrigin || draft, root._dragCornerTrainIds, curCorner, det.offsetPx, width, height, options, fs)
            if (slideRes.rejected) {
                feedback = slideRes.rejected
                return true
            }
            if (slideRes.state === "bent") {
                draft = slideRes.placements
                guides = (det.guides || []).map(g => Object.assign({}, g, { label: g.label ? Translation.tr(g.label) : "" }))
                feedback = ""
                _bentInCurrentDrag = true
                _dragRequest = null
                editingEdge = slideRes.armEdge || (draft.find(p => p && p.id === id)?.edge ?? editingEdge)
                root.scheduleToolbarRelocation()
                return true
            }
            if (slideRes.state === "straight") {
                draft = slideRes.placements
                guides = []
                feedback = ""
                _dragStartCorner = ""
                _bentInCurrentDrag = false
                _dragCornerGrabOffset = { x: 0, y: 0 }
                root._dragCornerTrainCorner = ""
                root._dragCornerTrainIds = []
                root._dragCornerTrainGrabDeltaU = 0
                _dragRequest = null
                const destEdgeStr = slideRes.edge || (draft.find(p => p && p.id === id)?.edge ?? editingEdge)
                editingEdge = destEdgeStr
                _dragOrigin = JSON.parse(JSON.stringify(draft))
                const updRecsStr = Placement.geometry(draft, width, height, options, fs)
                _dragRecords = JSON.parse(JSON.stringify(updRecsStr))
                const ownRStr = updRecsStr.find(r => r && r.id === id)
                _dragContext = ownRStr ? Placement.dragContext(ownRStr, rawX, rawY) : null
                root._dragStraightOriginInfo = root._computeStraightOriginInfo(
                    draft, orderIds, id, updRecsStr, rawX, rawY, options, fs)
                root.scheduleToolbarRelocation()
                return true
            }
            return true
        }

        // Currently straight: detect smooth corner entry via either pointer zone OR leading module/group edge.
        if (dragItems.some(p => p.edge !== dragItems[0].edge))
            return false
        if (dragItems.length === 1 && !Placement.canCornerWrap(dragItems[0].kind))
            return false
        if (dragItems.length >= 2 && !dragItems.some(p => Placement.canCornerWrap(p.kind)))
            return false

        const info = root._dragStraightOriginInfo ?? root._computeStraightOriginInfo(
            _dragOrigin || draft, orderIds, id, _dragRecords || liveRecs, _dragStartPoint?.x, _dragStartPoint?.y, options, fs)
        if (!info)
            return false
        const crossDist = info.edge === "top" ? rawY
            : info.edge === "bottom" ? (height - rawY)
            : info.edge === "left" ? rawX
            : (width - rawX)
        const edgeLen = info.horiz ? width : height
        const crossExitLimit = Math.max(Math.round(108 * fs), Math.round((info.horiz ? height : width) * 0.24))
        const deltaAlong = _dragContext
            ? ((info.horiz ? (rawX - Number(_dragContext.dx ?? 0)) : (rawY - Number(_dragContext.dy ?? 0))) - info.primCenter)
            : (info.horiz ? (rawX - info.anchorX) : (rawY - info.anchorY))
        const leadStart = info.minAlong + deltaAlong
        const leadEnd = info.maxAlong + deltaAlong
        let liveMinAlong = Infinity, liveMaxAlong = -Infinity
        for (let i = 0; i < orderIds.length; ++i) {
            const lr = liveRecs.find(r => r && r.id === orderIds[i] && r.edge === info.edge && r.content)
            if (!lr) continue
            const la = info.horiz ? Number(lr.content.x) : Number(lr.content.y)
            const ls = info.horiz ? Number(lr.content.width) : Number(lr.content.height)
            liveMinAlong = Math.min(liveMinAlong, la)
            liveMaxAlong = Math.max(liveMaxAlong, la + ls)
        }
        const ptrZone = Placement.detectCornerZone(rawX, rawY, width, height, fs, enterR, Math.round(116 * fs), "")
        const ptrMatchesStart = ptrZone === info.startCorner
        const ptrMatchesEnd = ptrZone === info.endCorner
        const overrunStart = info.insetStart - leadStart
        const overrunEnd = leadEnd - (edgeLen - info.insetEnd)
        let hasBlockerStart = false
        let hasBlockerEnd = false
        for (let i = 0; i < liveRecs.length; ++i) {
            const br = liveRecs[i]
            if (!br || br.capacityConflict || br.edge !== info.edge || br.cornerWrap === true || orderIds.includes(br.id))
                continue
            if (br.along < liveMinAlong - 0.5 && (br.detached === true) === (dragItems[0].detached === true))
                hasBlockerStart = true
            if (br.along + br.span > liveMaxAlong + 0.5 && (br.detached === true) === (dragItems[0].detached === true))
                hasBlockerEnd = true
        }

        let zoneCorner = ""
        let enteringFromH = true
        let overrun = 0
        let fromPtrFallback = false
        const overrunMin = detentActive ? 0 : 2
        if (crossDist <= crossExitLimit) {
            if ((ptrMatchesStart || !hasBlockerStart) && overrunStart > overrunMin) {
                zoneCorner = info.startCorner
                enteringFromH = info.horiz
                overrun = overrunStart
            } else if ((ptrMatchesEnd || !hasBlockerEnd) && overrunEnd > overrunMin) {
                zoneCorner = info.endCorner
                enteringFromH = info.horiz
                overrun = overrunEnd
            } else if (ptrZone === info.startCorner || ptrZone === info.endCorner) {
                zoneCorner = ptrZone
                enteringFromH = info.horiz
                overrun = Math.max(0, enterR - root._cornerDist(zoneCorner, rawX, rawY))
                fromPtrFallback = true
            }
        }
        if (!zoneCorner)
            return false
        const cornerOccupiedByOutsider = draft.some(p =>
            p && p.enabled !== false && p.cornerWrap === true
            && !orderIds.includes(p.id)
            && Placement.cornerWrapCorner(p) === zoneCorner)
        if (cornerOccupiedByOutsider)
            return false
        const ceEntry = Placement.cornerEdges(zoneCorner)
        if (_dragStartCorner === zoneCorner && _dragStartPoint !== null) {
            const uStart = Placement.cornerLocalCoords(zoneCorner, _dragStartPoint.x, _dragStartPoint.y, width, height).u
            const uCur = Placement.cornerLocalCoords(zoneCorner, rawX, rawY, width, height).u
            const movingAway = (info.edge === ceEntry.horizontal) ? (uCur < uStart - 4) : (uCur > uStart + 4)
            if (movingAway)
                return false
        }

        const entryDetentPx = detentActive ? Math.round(18 * fs) : 0
        const curEntryLoc = Placement.cornerLocalCoords(zoneCorner, rawX, rawY, width, height)
        const anchorEntryLoc = Placement.cornerLocalCoords(zoneCorner, info.anchorX, info.anchorY, width, height)
        const crossTurn = (info.edge === ceEntry.horizontal)
            ? Math.max(0, curEntryLoc.ly - Math.max(anchorEntryLoc.ly, Math.round(32 * fs)))
            : Math.max(0, curEntryLoc.lx - Math.max(anchorEntryLoc.lx, Math.round(32 * fs)))
        const cornerPush = fromPtrFallback ? Math.max(overrun, crossTurn) : (overrun + crossTurn)
        if (detentActive && cornerPush <= entryDetentPx) {
            if (!fromPtrFallback && cornerPush >= 1) {
                const boundaryAlong = (zoneCorner === info.startCorner) ? info.insetStart : (edgeLen - info.insetEnd)
                root._dragCornerEntryDetentGuide = {
                    horizontal: info.horiz,
                    along: boundaryAlong,
                    label: Translation.tr("Corner")
                }
            }
            return false
        }

        root._dragCornerEntryDetentGuide = null
        const trainIds = Placement.cornerTrainOrder(_dragOrigin || draft, orderIds, zoneCorner, _dragRecords || liveRecs)
        const ce = ceEntry
        const effectiveOverrun = detentActive
            ? Math.max(3, cornerPush - entryDetentPx)
            : Math.max(3, fromPtrFallback ? Math.min(28, Math.max(4, overrun)) : overrun)
        const entryOffsetPx = (enteringFromH && ce.horizontal === info.edge)
            ? effectiveOverrun
            : (info.totalSpan - effectiveOverrun)
        const uAtEntry = curEntryLoc.u
        const entryRes = Placement.slideTrainAroundCorner(
            _dragOrigin || draft, trainIds, zoneCorner, entryOffsetPx, width, height, options, fs)
        if (entryRes.rejected || entryRes.state !== "bent") {
            if (ptrZone === zoneCorner && entryRes.rejected)
                feedback = entryRes.rejected
            return false
        }

        draft = entryRes.placements
        guides = []
        feedback = ""
        _bentInCurrentDrag = true
        _dragCornerGrabOffset = { x: 0, y: 0 }
        root._dragCornerTrainCorner = zoneCorner
        root._dragCornerTrainIds = trainIds
        root._dragCornerTrainGrabDeltaU = entryOffsetPx - uAtEntry
        _dragRequest = null
        _dragGroupOrderIds = trainIds
        editingEdge = entryRes.armEdge || ce.horizontal
        root.scheduleToolbarRelocation()
        return true
    }
    function startDrag(id,x=NaN,y=NaN): void {
        rememberHistory();_dragToken++;_dragRequest=null;_postDetachAnchor=null;_postIslandAnchor=null
        postRotateSettleTimer.stop();root._pendingRotateSettle=null
        _dragPrimaryId = id
        _dragStartPoint = (Number.isFinite(x) && Number.isFinite(y)) ? { x: x, y: y } : null
        _dragStartCorner = _dragStartPoint !== null
            ? Placement.detectCornerZone(x, y, width, height, Appearance.fontSizeScale,
                Math.round(68 * Appearance.fontSizeScale), Math.round(116 * Appearance.fontSizeScale), "")
            : ""
        _bentInCurrentDrag = false
        _dragCornerGrabOffset = { x: 0, y: 0 }
        _dragCornerEntryDetentGuide = null
        _islandConvertedInDrag = false
        _islandLastConvertedMode = ""
        _cancelIslandHold()
        _dragOrigin=JSON.parse(JSON.stringify(draft))
        _dragInitialDraft=JSON.parse(JSON.stringify(draft))
        _dragInitialSelection=selectionState()
        _dragInitialExpandedGroupKeys=Object.assign({}, root.expandedGroupKeys)
        _dragRecords=JSON.parse(JSON.stringify(moduleLayer.renderedRecords ?? moduleLayer.layoutRecords))
        const own=_dragRecords.find(record=>record.id===id)
        _dragContext=own && Number.isFinite(x) && Number.isFinite(y) ? Placement.dragContext(own,x,y) : null
        const grp = root.groupForModuleId(id)
        const wholeGrpSelected = Boolean(grp && root.isWholeGroupSelected(grp))
        _dragStartedWholeGroup = wholeGrpSelected
        _dragPreEdgeJoinModules = wholeGrpSelected
            ? Object.assign({top:false,right:false,bottom:false,left:false}, root.edgeJoinModules)
            : null
        if (multiSelect) {
            if (grp && wholeGrpSelected && (grp.memberIds ?? []).length >= 2) {
                _dragGroupOrderIds = Array.from(grp.memberIds)
            } else {
                const recOrder = _dragRecords.filter(r => r && targetIds.includes(r.id))
                    .sort((a, b) => a.along - b.along || String(a.id).localeCompare(String(b.id)))
                    .map(r => r.id)
                _dragGroupOrderIds = recOrder.length === targetIds.length ? recOrder : Array.from(targetIds)
            }
            const cwStartItem = targets.find(p => p && p.cornerWrap === true) ?? null
            if (cwStartItem && _dragStartPoint !== null) {
                const cwStartCorner = Placement.cornerWrapCorner(cwStartItem)
                const cwStartRec = _dragRecords.find(r => r && r.id === cwStartItem.id)
                _dragCornerGrabOffset = root._computeCornerGrabOffset(cwStartCorner, cwStartRec, x, y)
                const tIds = Placement.cornerTrainOrder(draft, _dragGroupOrderIds, cwStartCorner, _dragRecords)
                _dragCornerTrainCorner = cwStartCorner
                _dragCornerTrainIds = tIds
                const tOff = root._computeTrainOffsetFromLayout(draft, tIds, cwStartCorner, _dragRecords, root._actionLayoutOptions(), Appearance.fontSizeScale)
                _dragCornerTrainGrabDeltaU = tOff - Placement.cornerLocalCoords(cwStartCorner, x, y, width, height).u
                _dragStraightOriginInfo = null
            } else {
                _dragCornerTrainCorner = ""
                _dragCornerTrainIds = []
                _dragCornerTrainGrabDeltaU = 0
                _dragStraightOriginInfo = root._computeStraightOriginInfo(
                    draft, _dragGroupOrderIds, id, _dragRecords, x, y, root._actionLayoutOptions(), Appearance.fontSizeScale)
            }
        } else {
            _dragGroupOrderIds = []
            const singleStartItem = draft.find(p => p && p.id === id)
            if (singleStartItem && singleStartItem.cornerWrap === true && _dragStartPoint !== null) {
                const sCorner = Placement.cornerWrapCorner(singleStartItem)
                _dragCornerGrabOffset = root._computeCornerGrabOffset(sCorner, own, x, y)
                _dragCornerTrainCorner = sCorner
                _dragCornerTrainIds = [id]
                const sOff = root._computeTrainOffsetFromLayout(draft, [id], sCorner, _dragRecords, root._actionLayoutOptions(), Appearance.fontSizeScale)
                _dragCornerTrainGrabDeltaU = sOff - Placement.cornerLocalCoords(sCorner, x, y, width, height).u
                _dragStraightOriginInfo = null
            } else {
                _dragCornerTrainCorner = ""
                _dragCornerTrainIds = []
                _dragCornerTrainGrabDeltaU = 0
                _dragStraightOriginInfo = root._computeStraightOriginInfo(
                    draft, [id], id, _dragRecords, x, y, root._actionLayoutOptions(), Appearance.fontSizeScale)
            }
        }
        _dragging=true
        const ownPlacement = draft.find(p => p && p.id === id)
        if (grp && !wholeGrpSelected && !multiSelect && grp.cornerWrap !== true && (grp.memberIds ?? []).length >= 2 && ownPlacement && !ownPlacement.locked) {
            _innerGroupDrag = true
            _innerGroupDragInfo = {
                stableKey: String(grp.stableKey || grp.key || ""),
                edge: grp.edge,
                horizontal: grp.horizontal,
                detached: grp.detached === true,
                memberIds: Array.from(grp.memberIds ?? []),
                x: grp.x,
                y: grp.y,
                width: grp.width,
                height: grp.height
            }
            _detachMemberId = id
            _detachMemberKind = String(ownPlacement.kind || "")
        } else {
            _innerGroupDrag = false
            _innerGroupDragInfo = null
            _detachMemberId = ""
            _detachMemberKind = ""
        }
        _cancelDetachHold()
        feedback=""
    }
    function clearDrag(): void {
        _cancelDetachHold()
        _cancelIslandHold()
        _islandConvertedInDrag=false;_islandLastConvertedMode=""
        _dragPrimaryId="";_dragStartPoint=null;_dragStartCorner="";_dragGroupOrderIds=[]
        _dragCornerGrabOffset={ x: 0, y: 0 };_bentInCurrentDrag=false;_postIslandAnchor=null
        _dragCornerTrainCorner="";_dragCornerTrainIds=[];_dragCornerTrainGrabDeltaU=0;_dragStraightOriginInfo=null;_dragCornerEntryDetentGuide=null
        _innerGroupDrag=false;_innerGroupDragInfo=null;_detachMemberId="";_detachMemberKind="";_postDetachAnchor=null
        _dragStartedWholeGroup=false;_dragPreEdgeJoinModules=null
        _dragInitialDraft=null;_dragInitialSelection=null;_dragInitialExpandedGroupKeys=null
        _sliderDragging=false;_sliderPreRecs=null;_sliderPreGroups=null;_sliderOriginDraft=null;_pendingSliderCommit=null
        _pendingPointerDrag=null;_dragContext=null;_dragToken++;_dragOrigin=null;_dragRecords=null;_dragRequest=null;_dragging=false
        Qt.callLater(() => { if (typeof root !== "undefined" && root && root.visible && !root._dragging) root._syncGalleryEntriesModel() })
    }
    function _flushPendingPointerDrag(): void {
        const pending = root._pendingPointerDrag
        root._pendingPointerDrag = null
        if (!pending || !root._dragging)
            return
        root.move(pending.id, pending.x, pending.y, pending.snap)
    }
    FrameAnimation {
        id: dragFramePump
        running: root.visible && root._dragging && root._pendingPointerDrag !== null
        onTriggered: root._flushPendingPointerDrag()
    }
    function reflowGroup(): void {
        if(_groupReflowQueued || !_dragging || !multiSelect || !_dragRequest || _groupReflowBudget<=0)return
        _groupReflowQueued=true
        const token=_dragToken
        Qt.callLater(()=>{
            if(!root)return
            _groupReflowQueued=false
            if(root._dragToken!==token || !root._dragging || !root._dragRequest)return
            const request=root._dragRequest
            root._groupReflowBudget--
            root.move(request.id,request.x,request.y,request.snap,true)
        })
    }
    function endDrag(): void {
        root._flushPendingPointerDrag()
        root._cancelIslandHold()
        const request=_dragRequest,token=_dragToken
        if(multiSelect && _dragging && request) {
            // The destination's mature module reports a new natural span when
            // rotating. Coalesce three finite layout turns before releasing the
            // gesture's Undo snapshot. There is no idle timer or new renderer.
            const settle=remaining=>{
                if(!root || root._dragToken!==token || !root._dragging)return
                root.move(request.id,request.x,request.y,request.snap,true)
                if(remaining>0)Qt.callLater(()=>settle(remaining-1))
                else {root.clearDrag();root.guides=[];root.scheduleToolbarRelocation();root.queueHistory()}
            }
            Qt.callLater(()=>settle(2))
        } else {clearDrag();guides=[];scheduleToolbarRelocation();queueHistory()}
    }
    function _clonePlacementItems(sourceList): var {
        if (!sourceList || typeof sourceList.length !== "number")
            return []
        const out = new Array(sourceList.length)
        for (let i = 0; i < sourceList.length; ++i) {
            const item = sourceList[i]
            if (item && typeof item === "object") {
                const copy = Object.assign({}, item)
                if (item.settings && typeof item.settings === "object")
                    copy.settings = JSON.parse(JSON.stringify(item.settings))
                out[i] = copy
            } else {
                out[i] = item
            }
        }
        return out
    }
    function begin(): void {
        const seq = ++root._beginSeq
        const deferSettle = root.externallyDocked
            && Appearance.animationsEnabled
            && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        _runBatchedDraftUpdate(false, () => {
            _historyReady=false;_dragging=false;feedback=""
            const modOpts = Config.options?.abyss?.modules
            draft = _clonePlacementItems(Placement.resolve(modOpts,outputName,
                Placement.seed(moduleLayer.zones,moduleLayer.edge,width,height),
                Placement.legacyDockSnapshot(Config.options)))
            const options = Placement.optionsForOutput(modOpts,outputName)
            gap = options.gap
            edgeSizes = Object.assign({top:1,right:1,bottom:1,left:1},options.edgeSizes)
            edgeThicknesses = Object.assign({top:-1,right:-1,bottom:-1,left:-1},options.edgeThicknesses)
            edgeWidthAffectsModules = Object.assign({top:true,right:true,bottom:true,left:true},options.edgeWidthAffectsModules)
            edgeJoinModules = Object.assign({top:false,right:false,bottom:false,left:false},options.edgeJoinModules)
            edgeRoundZeroCorners=Object.assign({top:false,right:false,bottom:false,left:false},options.edgeRoundZeroCorners)
            edgeModuleRadii = Object.assign({top:-1,right:-1,bottom:-1,left:-1},options.edgeModuleRadii)
            moduleScale = options.size
            singleModuleExpansion = Object.assign({top:"edge",right:"edge",bottom:"edge",left:"edge"},options.singleModuleExpansion)
            editingEdge = moduleLayer.edge
            guides = []
            draftPositions=_clonePlacementItems(Config.options?.abyss?.positions)
            positionEdits=[];_positionsReplaced=false;editingPopups=false;rightDockTab="edge"
            _autoSwitchedToModuleTab=false
            editorSection="modules";moduleSearchText="";presetNameDraft=""
            renamingPresetId="";renamingPresetDraft="";confirmDeletePresetId=""
            _cancelPresetDrag()
            const companionCfg=Config.options?.abyss?.companion
            companionDraftEdge=["top","right","bottom","left"].includes(companionCfg?.edge)
                ? companionCfg.edge
                : (["top","right","bottom","left"].includes(moduleLayer.edge) ? moduleLayer.edge : "bottom")
            companionDraftAlong=Number.isFinite(Number(companionCfg?.along))
                ? Math.max(0.08,Math.min(0.92,Number(companionCfg.along))) : 0.72
            const configuredPresetId = String(Config.options?.abyss?.activePresetId ?? "")
            const hasConfiguredPreset = configuredPresetId.length > 0
                && availablePresets.some(p => p.id === configuredPresetId)
            activePresetId = hasConfiguredPreset
                ? configuredPresetId
                : LayoutPresets.matchPresetId(draft, companionDraftEdge, availablePresets, Placement)
            _draftPresetDesktopWidgets=LayoutPresets.normalizePresetDesktopWidgetsMap(
                Config.options?.abyss?.presetDesktopWidgets)
            _prePresetSnapshot=null
            _initialCompanionEdge=companionDraftEdge
            _initialCompanionAlong=companionDraftAlong
            _draggingCompanion=false
            selectedId = ""
            selectedIds=[];selectionAnchor="";expandedGroupKeys=({});clearDrag()
            refreshHandles()
            undoStack=[]
            _lastSnapshot = deferSettle ? null : snapshot()
            _lastSelection = selectionState()
            _historyReady = true
            _sourceSignature = sourceSignature()
            _initialActivePresetId = activePresetId
            _initialEditSignature = _editStateSignature()
        })
        _draftInitialized = true
        if (deferSettle) {
            Qt.callLater(() => {
                if (typeof root === "undefined" || !root || root._beginSeq !== seq || !root.visible || !root.editorInteractive)
                    return
                if (root._lastSnapshot === null && root._historyReady) {
                    root._lastSnapshot = root.snapshot()
                    root._lastSelection = root.selectionState()
                }
                root.relocateToolbar()
                root.forceActiveFocus()
            })
        } else {
            Qt.callLater(() => {
                if (typeof root !== "undefined" && root)
                    root.relocateToolbar()
            })
            forceActiveFocus()
        }
    }
    function _commitDraftToConfig(): bool {
        if(_dragging){feedback="Finish moving the module group before saving";return false}
        if(layoutConflicts.length){feedback=layoutConflicts[0];return false}
        if(_sourceSignature!==sourceSignature()){feedback="This layout changed outside the editor. Cancel and reopen before saving.";return false}
        const legacyAutoHide = Boolean(Config.options?.bar?.autoHide?.enable ?? false)
        const legacyPush = Boolean(Config.options?.bar?.autoHide?.pushWindows ?? false)
        const hydrateLegacyAutoHide = list => Array.from(list || []).map(p => {
            if (!p || typeof p !== "object") return p
            const next = Object.assign({}, p)
            if (typeof next.autoHide !== "boolean")
                next.autoHide = Placement.effectiveModuleAutoHide(next, legacyAutoHide)
            if (next.autoHide && typeof next.autoHidePushWindows !== "boolean")
                next.autoHidePushWindows = Placement.effectiveModuleAutoHidePushWindows(next, legacyPush)
            return next
        })
        const draftToSave = legacyAutoHide ? hydrateLegacyAutoHide(draft) : draft
        const writes=Placement.saveProfile(Config.options?.abyss?.modules,outputName,draftToSave,gap,outputOnly,edgeSizes,singleModuleExpansion,moduleScale,edgeThicknesses,edgeWidthAffectsModules,edgeJoinModules,edgeModuleRadii,edgeRoundZeroCorners)
        if (legacyAutoHide && !outputOnly) {
            if (Array.isArray(writes["abyss.modules.outputLayouts"])) {
                writes["abyss.modules.outputLayouts"] = writes["abyss.modules.outputLayouts"].map(profile => {
                    if (!profile || typeof profile !== "object") return profile
                    return Object.assign({}, profile, {
                        placements: Placement.normalize(hydrateLegacyAutoHide(profile.placements), "top")
                    })
                })
            }
            writes["bar.autoHide.enable"] = false
        }
        const existingPositions=_clonePlacementItems(Config.options?.abyss?.positions)
        let positions=_positionsReplaced
            ? (outputOnly
                ? existingPositions.filter(p => p && p.outputName && p.outputName !== outputName)
                    .concat(_clonePlacementItems(draftPositions))
                : _clonePlacementItems(draftPositions))
            : existingPositions
        positionEdits.forEach(edit=>positions=Presentation.save(positions,edit.kind,edit.outputName,edit.values))
        if(_positionsReplaced || positionEdits.length) writes["abyss.positions"]=positions
        if(companionDraftEdge!==_initialCompanionEdge || Math.abs(companionDraftAlong-_initialCompanionAlong)>0.0005) {
            writes["abyss.companion.edge"]=companionDraftEdge
            writes["abyss.companion.along"]=Math.round(companionDraftAlong*1000)/1000
        }
        let nextPresetWidgets = LayoutPresets.removePresetDesktopWidgets(
            root._draftPresetDesktopWidgets, "__unassigned__")
        const liveDesktopWidgets = root._captureCurrentDesktopWidgets()
        if (activePresetId.length > 0 && liveDesktopWidgets) {
            nextPresetWidgets = LayoutPresets.upsertPresetDesktopWidgets(
                nextPresetWidgets, activePresetId, liveDesktopWidgets)
            const updatedUsers = LayoutPresets.updateStoredPresetDesktopWidgets(
                Config.options?.abyss?.layoutPresets, activePresetId, liveDesktopWidgets, Placement)
            if (updatedUsers !== null)
                writes["abyss.layoutPresets"] = updatedUsers
        }
        writes["abyss.activePresetId"] = activePresetId
        writes["abyss.presetDesktopWidgets"] = nextPresetWidgets
        const changedWrites = ({})
        const keys = Object.keys(writes)
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i]
            const prev = Config.getNestedValue(k)
            if (JSON.stringify(prev) !== JSON.stringify(writes[k]))
                changedWrites[k] = writes[k]
        }
        if (Object.keys(changedWrites).length > 0)
            Config.setNestedValues(changedWrites)
        return true
    }
    function _teardownDraft(): void {
        root._beginSeq += 1
        _deferredBeginStaggerTimer.stop()
        _deferredGallerySyncTimer.stop()
        _pendingDeferredBegin = false
        postRotateSettleTimer.stop()
        root._pendingRotateSettle = null
        guides = []
        _prePresetSnapshot = null
        _historyReady=false
        _draggingCompanion=false
        _autoSwitchedToModuleTab = false
        renamingPresetId = ""
        renamingPresetDraft = ""
        confirmDeletePresetId = ""
        _cancelPresetDrag()
        _initialEditSignature = ""
        _initialActivePresetId = ""
        root._pendingDockFocusAfterDrag = ""
        clearDrag()
    }
    function finish(save): void {
        if (save) {
            if (!root._commitDraftToConfig())
                return
        } else if (!GlobalStates.desktopEditMode && _prePresetSnapshot && _prePresetSnapshot.desktopWidgets !== undefined) {
            root._applyDesktopWidgetsSnapshot(_prePresetSnapshot.desktopWidgets)
        }
        root._teardownDraft()
        if (GlobalStates.desktopEditMode) {
            if (save)
                GlobalStates.commitDesktopEditing(true)
            else
                GlobalStates.cancelDesktopEditing()
            return
        }
        GlobalStates.abyssEditing = false
    }
    Connections {
        target: GlobalStates
        function onDesktopEditCommitPrepare(layoutAlreadySaved: bool): void {
            if (GlobalStates.desktopEditTargetOutput.length > 0
                    && GlobalStates.desktopEditTargetOutput !== root.outputName)
                return
            if (!layoutAlreadySaved && root.visible && root._dragging) {
                feedback = "Finish moving the module group before saving"
                GlobalStates._desktopEditCommitBlocked = true
                return
            }
            if (!layoutAlreadySaved && root._draftInitialized && root.visible) {
                if (!root._commitDraftToConfig())
                    GlobalStates._desktopEditCommitBlocked = true
            }
        }
        function onDesktopEditCommitRequested(layoutAlreadySaved: bool): void {
            if (GlobalStates.desktopEditTargetOutput.length > 0
                    && GlobalStates.desktopEditTargetOutput !== root.outputName)
                return
            if (!layoutAlreadySaved && root._draftInitialized && root.visible) {
                if (!root._commitDraftToConfig())
                    return
            }
            root._teardownDraft()
        }
        function onDesktopEditCancelRequested(): void {
            if (GlobalStates.desktopEditTargetOutput.length > 0
                    && GlobalStates.desktopEditTargetOutput !== root.outputName)
                return
            if (root._draftInitialized)
                root._teardownDraft()
        }
    }
    // Reset only the current IPC kind/output override; remain in draft until Done.
    // Modules mode continues to reset the full module layout as before.
    function resetIpcPosition(): void {
        if (!editingPopups) return
        previewPositions.apply(null)
    }
    function reset(): void {
        clearDrag();rememberHistory()
        _runBatchedDraftUpdate(true, () => {
            draft = Placement.withUnifiedEdgeModules(
                Placement.seed(moduleLayer.zones,moduleLayer.edge,width,height),
                Config.options?.abyss?.modules?.autoUnifiedEdgeLaunchers === true)
            gap = 8
            edgeSizes = {top:1,right:1,bottom:1,left:1}
            moduleScale = 1
            edgeThicknesses = {top:-1,right:-1,bottom:-1,left:-1}
            edgeWidthAffectsModules = {top:true,right:true,bottom:true,left:true}
            edgeJoinModules = {top:false,right:false,bottom:false,left:false}
            edgeModuleRadii = {top:-1,right:-1,bottom:-1,left:-1}
            edgeRoundZeroCorners = {top:false,right:false,bottom:false,left:false}
            singleModuleExpansion = {top:"edge",right:"edge",bottom:"edge",left:"edge"}
            guides = []
            selectedId = ""
            selectedIds=[];selectionAnchor="";expandedGroupKeys=({})
            companionDraftEdge=["top","right","bottom","left"].includes(moduleLayer.edge) ? moduleLayer.edge : "bottom"
            companionDraftAlong=0.72
            draftPositions=_clonePlacementItems(Config.options?.abyss?.positions);positionEdits=[];_positionsReplaced=false
            activePresetId=""
            renamingPresetId=""
            renamingPresetDraft=""
            confirmDeletePresetId=""
            refreshHandles()
        })
    }
    function applyPreset(preset): void {
        if (!preset || typeof preset !== "object") return
        if (_dragging) {
            feedback = Translation.tr("Finish moving the module group before applying a preset")
            return
        }
        const normalized = LayoutPresets.normalizePreset(preset, Placement)
        if (!normalized) return
        _cancelPresetDrag()
        clearDrag()
        if (_prePresetSnapshot === null)
            _prePresetSnapshot = snapshot()
        rememberHistory()
        // Persist current live desktop widgets under the outgoing preset before
        // loading the incoming preset's separate desktop widgets.
        const outgoingId = activePresetId.length > 0 ? activePresetId : "__unassigned__"
        const outgoingWidgets = root._captureCurrentDesktopWidgets()
        if (outgoingWidgets) {
            _draftPresetDesktopWidgets = LayoutPresets.upsertPresetDesktopWidgets(
                _draftPresetDesktopWidgets, outgoingId, outgoingWidgets)
        }
        const targetWidgets = root._desktopWidgetsForPreset(normalized.id, normalized)
            ?? LayoutPresets.emptyDesktopWidgetsBaseline(Config.customWidgetData)
        const mods = normalized.modules
        const isSeqList = (v) => v !== null && v !== undefined && typeof v !== "string"
            && (Array.isArray(v) || (typeof v === "object" && typeof v.length === "number" && v.length >= 0 && v.objectName === undefined))
        const prevDock = root.draft.find(p => p && p.kind === "dock" && p.settings && isSeqList(p.settings.pinnedApps))
            ?? root.draft.find(p => p && p.kind === "dock")
        const preservedPins = isSeqList(prevDock?.settings?.pinnedApps)
            ? Array.from(prevDock.settings.pinnedApps)
            : Array.from(Config.options?.dock?.pinnedApps ?? [])
        const preservedHidden = isSeqList(prevDock?.settings?.hiddenPinnedApps)
            ? Array.from(prevDock.settings.hiddenPinnedApps)
            : Array.from(Config.options?.dock?.hiddenPinnedApps ?? [])
        _runBatchedDraftUpdate(true, () => {
            let nextPlacements = _clonePlacementItems(mods.placements)
            if (normalized.moduleSettings) {
                nextPlacements = nextPlacements.map(p => {
                    if (!p || typeof p !== "object" || p.settings)
                        return p
                    const section = normalized.moduleSettings[p.kind]
                    const normSettings = section
                        ? Placement.normalizeModuleSettingsForKind(p.kind, section)
                        : undefined
                    return normSettings ? Object.assign({}, p, { settings: normSettings }) : p
                })
            }
            nextPlacements = nextPlacements.map(p => {
                if (!p || p.kind !== "dock")
                    return p
                const curS = (p.settings && typeof p.settings === "object") ? Object.assign({}, p.settings) : ({})
                if (!isSeqList(curS.pinnedApps))
                    curS.pinnedApps = preservedPins.slice()
                else
                    curS.pinnedApps = Array.from(curS.pinnedApps)
                if (!isSeqList(curS.hiddenPinnedApps) && preservedHidden.length > 0)
                    curS.hiddenPinnedApps = preservedHidden.slice()
                else if (isSeqList(curS.hiddenPinnedApps))
                    curS.hiddenPinnedApps = Array.from(curS.hiddenPinnedApps)
                return Object.assign({}, p, {
                    settings: Placement.normalizeModuleSettingsForKind("dock", curS) ?? curS
                })
            })
            draft = nextPlacements
            gap = mods.gap
            moduleScale = mods.size
            edgeSizes = Object.assign({top:1,right:1,bottom:1,left:1}, mods.edgeSizes)
            edgeThicknesses = Object.assign({top:-1,right:-1,bottom:-1,left:-1}, mods.edgeThicknesses)
            edgeWidthAffectsModules = Object.assign({top:true,right:true,bottom:true,left:true}, mods.edgeWidthAffectsModules)
            edgeJoinModules = Object.assign({top:false,right:false,bottom:false,left:false}, mods.edgeJoinModules)
            edgeModuleRadii = Object.assign({top:-1,right:-1,bottom:-1,left:-1}, mods.edgeModuleRadii)
            edgeRoundZeroCorners = Object.assign({top:false,right:false,bottom:false,left:false}, mods.edgeRoundZeroCorners)
            singleModuleExpansion = Object.assign({top:"edge",right:"edge",bottom:"edge",left:"edge"}, mods.singleModuleExpansion)
            draftPositions = _clonePlacementItems(normalized.positions)
            positionEdits = []
            _positionsReplaced = true
            companionDraftEdge = normalized.companion.edge
            companionDraftAlong = normalized.companion.along
            guides = []
            selectedId = ""
            selectedIds = []
            selectionAnchor = ""
            expandedGroupKeys = ({})
            activePresetId = normalized.id
            renamingPresetId = ""
            renamingPresetDraft = ""
            confirmDeletePresetId = ""
            feedback = ""
            refreshHandles()
        })
        if (targetWidgets)
            root._applyDesktopWidgetsSnapshot(targetWidgets)
        root.scheduleToolbarRelocation()
        queueHistory()
    }
    function saveCurrentPreset(rawName, existingId = ""): void {
        if (existingId && LayoutPresets.isBuiltInLocked(existingId))
            return
        if (_dragging) {
            feedback = Translation.tr("Finish moving the module group before saving a preset")
            return
        }
        const fallbackName = LayoutPresets.nextDefaultName(
            Config.options?.abyss?.layoutPresets, Translation.tr("Preset"), Placement)
        const rawCandidate = String(rawName ?? "").trim()
        const name = rawCandidate
            ? (existingId || !LayoutPresets.isBuiltInNameLocked(rawCandidate)
                ? rawCandidate
                : LayoutPresets.nextDefaultName(Config.options?.abyss?.layoutPresets, rawCandidate, Placement))
            : fallbackName
        const existingTarget = existingId
            ? availablePresets.find(p => p.id === existingId)
            : availablePresets.find(p => !p.locked && String(p.name ?? "").trim().toLowerCase() === name.toLowerCase())
        const builtInNameCand = !LayoutPresets.LOCK_BUILT_IN_PRESETS ? LayoutPresets.builtInIdByName(name) : ""
        const canReuseBuiltInId = builtInNameCand.length > 0
            && !availablePresets.some(p => p.id === builtInNameCand && String(p.name ?? "").trim().toLowerCase() !== name.toLowerCase())
        const resolvedExistingId = existingId
            || (existingTarget ? existingTarget.id : "")
            || (canReuseBuiltInId ? builtInNameCand : "")
        const liveDesktopWidgets = root._captureCurrentDesktopWidgets()
        const captured = LayoutPresets.capturePreset(name, {
            draft: draft,
            gap: gap,
            moduleScale: moduleScale,
            edgeSizes: edgeSizes,
            edgeThicknesses: edgeThicknesses,
            edgeWidthAffectsModules: edgeWidthAffectsModules,
            edgeJoinModules: edgeJoinModules,
            edgeModuleRadii: edgeModuleRadii,
            edgeRoundZeroCorners: edgeRoundZeroCorners,
            singleModuleExpansion: singleModuleExpansion,
            draftPositions: draftPositions,
            companionDraftEdge: companionDraftEdge,
            companionDraftAlong: companionDraftAlong,
            desktopWidgets: liveDesktopWidgets,
            icon: existingTarget?.icon || ""
        }, Placement, resolvedExistingId)
        if (!captured) return
        const updated = LayoutPresets.upsertUserPreset(
            Config.options?.abyss?.layoutPresets, captured, Placement)
        if (liveDesktopWidgets) {
            _draftPresetDesktopWidgets = LayoutPresets.upsertPresetDesktopWidgets(
                _draftPresetDesktopWidgets, captured.id, liveDesktopWidgets)
        }
        const persistedWidgets = LayoutPresets.upsertPresetDesktopWidgets(
            Config.options?.abyss?.presetDesktopWidgets, captured.id, liveDesktopWidgets)
        const writes = {
            "abyss.layoutPresets": updated,
            "abyss.presetDesktopWidgets": persistedWidgets
        }
        const curOrder = LayoutPresets.normalizePresetOrder(Config.options?.abyss?.presetOrder)
        if (curOrder.length > 0 && !curOrder.includes(captured.id)) {
            writes["abyss.presetOrder"] = LayoutPresets.appendToPresetOrder(
                curOrder, captured.id, availablePresets)
        }
        Config.setNestedValues(writes)
        _cancelPresetDrag()
        activePresetId = captured.id
        _initialActivePresetId = captured.id
        _prePresetSnapshot = null
        presetNameDraft = ""
        renamingPresetId = ""
        renamingPresetDraft = ""
        confirmDeletePresetId = ""
        feedback = ""
    }
    function overwriteUserPreset(presetId): void {
        const target = availablePresets.find(p => p.id === presetId)
        if (!target || target.locked || LayoutPresets.isBuiltInLocked(presetId)) return
        saveCurrentPreset(target.name, target.id)
    }
    function _cancelPresetDrag(): void {
        draggingPresetId = ""
        draggingPresetFromIndex = -1
        draggingPresetDropIndex = -1
        draggingPresetVisualX = 0
    }
    function reorderUserPreset(presetId, targetIndex): bool {
        const target = availablePresets.find(p => p.id === presetId)
        if (!target)
            return false
        const currentOrder = availablePresets.map(p => p.id)
        const nextOrder = LayoutPresets.reorderPresetIds(currentOrder, presetId, targetIndex)
        if (JSON.stringify(nextOrder) === JSON.stringify(currentOrder))
            return false
        Config.setNestedValue("abyss.presetOrder", nextOrder)
        feedback = ""
        return true
    }
    function beginRenamePreset(presetId): void {
        const target = availablePresets.find(p => p.id === presetId)
        if (!target || target.locked || LayoutPresets.isBuiltInLocked(presetId)) return
        _cancelPresetDrag()
        confirmDeletePresetId = ""
        renamingPresetDraft = String(target.name ?? "")
        renamingPresetId = target.id
        feedback = ""
    }
    function cancelRenamePreset(): void {
        renamingPresetId = ""
        renamingPresetDraft = ""
    }
    function renameUserPreset(presetId, rawNewName): bool {
        const target = availablePresets.find(p => p.id === presetId)
        if (!target || target.locked || LayoutPresets.isBuiltInLocked(presetId))
            return false
        const trimmed = String(rawNewName ?? "").trim()
        if (!trimmed) {
            feedback = Translation.tr("Preset name cannot be empty")
            return false
        }
        const res = LayoutPresets.renameUserPreset(
            Config.options?.abyss?.layoutPresets, presetId, trimmed, Placement)
        if (!res || !res.ok || !res.presets) {
            feedback = res?.reason === "duplicate"
                ? Translation.tr("A preset with that name already exists")
                : Translation.tr("Unable to rename preset")
            return false
        }
        Config.setNestedValue("abyss.layoutPresets", res.presets)
        renamingPresetId = ""
        renamingPresetDraft = ""
        feedback = ""
        return true
    }
    function requestDeleteUserPreset(presetId): void {
        const target = availablePresets.find(p => p.id === presetId)
        if (!target || target.locked || LayoutPresets.isBuiltInLocked(presetId)) return
        _cancelPresetDrag()
        renamingPresetId = ""
        renamingPresetDraft = ""
        confirmDeletePresetId = target.id
        feedback = ""
    }
    function cancelDeleteUserPreset(): void {
        confirmDeletePresetId = ""
    }
    function confirmDeleteUserPreset(): void {
        const targetId = String(confirmDeletePresetId ?? "").trim()
        confirmDeletePresetId = ""
        if (!targetId) return
        deleteUserPreset(targetId)
    }
    function deleteUserPreset(presetId): void {
        const target = availablePresets.find(p => p.id === presetId)
        if (target?.locked || LayoutPresets.isBuiltInLocked(presetId)) return
        _cancelPresetDrag()
        if (renamingPresetId === presetId) {
            renamingPresetId = ""
            renamingPresetDraft = ""
        }
        if (confirmDeletePresetId === presetId)
            confirmDeletePresetId = ""
        const updated = LayoutPresets.removeUserPreset(
            Config.options?.abyss?.layoutPresets, presetId, Placement)
        _draftPresetDesktopWidgets = LayoutPresets.removePresetDesktopWidgets(
            _draftPresetDesktopWidgets, presetId)
        const updatedWidgets = LayoutPresets.removePresetDesktopWidgets(
            Config.options?.abyss?.presetDesktopWidgets, presetId)
        const writes = {
            "abyss.layoutPresets": updated,
            "abyss.presetDesktopWidgets": updatedWidgets
        }
        const curOrder = LayoutPresets.normalizePresetOrder(Config.options?.abyss?.presetOrder)
        if (curOrder.length > 0 && curOrder.includes(presetId)) {
            writes["abyss.presetOrder"] = LayoutPresets.removeFromPresetOrder(curOrder, presetId)
        }
        if (activePresetId === presetId)
            activePresetId = ""
        if (_initialActivePresetId === presetId)
            _initialActivePresetId = ""
        if (String(Config.options?.abyss?.activePresetId ?? "") === presetId)
            writes["abyss.activePresetId"] = ""
        Config.setNestedValues(writes)
    }
    function change(key,value): void {
        if(!multiSelect && selected?.locked && ["edge","position","alignment","size","customSize","depth","cornerWrap","detached","corner"].includes(key)) {
            feedback="Unlock this module before changing its placement or size";return
        }
        const batchKeys=["edge","position","alignment","size","customSize","depth","cornerWrap","detached","corner","rotation","cavaStyle","autoHide","autoHidePushWindows","joinCorner","enabled","locked","ungrouped","remove"]
        if(multiSelect || batchKeys.includes(key)){batch(key,value);return}
        if(_dragging){feedback="Finish moving the module group before editing its settings";return}
        rememberHistory()
        feedback=""
        draft = draft.map(p => p.id === selectedId ? Object.assign({},p,{[key]:value}) : p)
    }
    function setBendGroupSize(value): void {
        if (root.anyTargetLocked) {
            feedback = "Unlock this module before changing its placement or size"
            return
        }
        rememberHistory()
        feedback = ""
        const next = Placement.applyCornerWrapGroupSize(
            draft, targetIds, value, width, height, root._actionLayoutOptions(), Appearance.fontSizeScale)
        if (next !== draft) {
            draft = next
            queueHistory()
        }
    }
    function _flushPendingSliderCommit(): void {
        const op = root._pendingSliderCommit
        root._pendingSliderCommit = null
        if (!op)
            return
        root._applyEdgeSliderCommit(op.kind, op.edgeName, op.value)
    }
    FrameAnimation {
        id: edgeSliderFramePump
        running: root.visible && root._sliderDragging && root._pendingSliderCommit !== null
        onTriggered: root._flushPendingSliderCommit()
    }
    function beginEdgeSliderDrag(kind: string): void {
        if (root._sliderDragging)
            return
        root.rememberHistory()
        root._pendingSliderCommit = null
        root._sliderOriginDraft = null
        root._sliderPreRecs = null
        root._sliderPreGroups = null
        if ((kind === "edgeSize" || kind === "moduleScale") && root.width > 0 && root.height > 0) {
            const preEditOpts = Object.assign({}, root._actionLayoutOptions(), { editing: true })
            const preRecs = Placement.geometry(root.draft, root.width, root.height, preEditOpts, Appearance.fontSizeScale)
            root._sliderOriginDraft = root.draft
            root._sliderPreRecs = preRecs
            root._sliderPreGroups = Placement.moduleGroups(preRecs, root.width, root.height, preEditOpts)
        } else if (kind === "gap") {
            root._sliderOriginDraft = root.draft
            root._sliderStartGap = root.gap
        }
        root._sliderDragging = true
    }
    function queueEdgeSliderCommit(kind: string, edgeName: string, value: real, immediate = false): void {
        const usePump = root._sliderDragging && immediate !== true && Quickshell.env("QT_QPA_PLATFORM") !== "offscreen"
        if (!usePump) {
            root._pendingSliderCommit = null
            root._applyEdgeSliderCommit(kind, edgeName, value)
            return
        }
        root._pendingSliderCommit = { kind: kind, edgeName: edgeName, value: value }
    }
    function _applyEdgeSliderCommit(kind: string, edgeName: string, value: real): void {
        if (kind === "edgeWidth") {
            if (!edgeName) return
            if (Placement.edgeThickness(root.draftOptions, edgeName) === value
                    && (root.edgeThicknesses[edgeName] ?? -1) === value)
                return
            root._runBatchedDraftUpdate(false, () => {
                root.edgeThicknesses = Object.assign({}, root.edgeThicknesses, { [edgeName]: value })
            })
            return
        }
        if (kind === "edgeRadius") {
            if (!edgeName) return
            if ((root.edgeModuleRadii[edgeName] ?? -1) === value)
                return
            root._runBatchedDraftUpdate(false, () => {
                root.edgeModuleRadii = Object.assign({}, root.edgeModuleRadii, { [edgeName]: value })
            })
            return
        }
        if (kind === "gap") {
            const rounded = Math.round(value)
            if (Math.abs(rounded - root.gap) < 0.001)
                return
            const baseDraft = (root._sliderDragging && root._sliderOriginDraft) ? root._sliderOriginDraft : root.draft
            const baseGap = (root._sliderDragging && root._sliderOriginDraft) ? root._sliderStartGap : root.gap
            root._runBatchedDraftUpdate(false, () => {
                const options = root._actionLayoutOptions()
                const reflowed = Placement.reflowGapClusters(baseDraft, baseGap, rounded, width, height, options, Appearance.fontSizeScale)
                if (Array.isArray(reflowed) && reflowed.length > 0)
                    draft = reflowed
                root.gap = rounded
            })
            return
        }
        if (kind === "edgeSize") {
            if (!edgeName) return
            if (Math.abs(Placement.edgeSize(root.draftOptions, edgeName) - value) < 0.0005
                    && root.edgeSizes[edgeName] === value)
                return
            root._runBatchedDraftUpdate(false, () => {
                const canRepack = width > 0 && height > 0
                const useCached = root._sliderDragging && root._sliderOriginDraft && root._sliderPreRecs && root._sliderPreGroups
                const baseDraft = useCached ? root._sliderOriginDraft : draft
                const preEditOpts = useCached ? null : Object.assign({}, root._actionLayoutOptions(), { editing: true })
                const preRecs = canRepack
                    ? (useCached ? root._sliderPreRecs : Placement.geometry(draft, width, height, preEditOpts, Appearance.fontSizeScale))
                    : []
                const preGroups = canRepack
                    ? (useCached ? root._sliderPreGroups : Placement.moduleGroups(preRecs, width, height, preEditOpts))
                    : []
                edgeSizes = Object.assign({}, edgeSizes, { [edgeName]: value })
                if (preGroups.length > 0 && canRepack) {
                    const nextOpts = root._actionLayoutOptions()
                    const repacked = Placement.repackGroupsPreservingLinks(
                        baseDraft, preGroups, preRecs, width, height, nextOpts, Appearance.fontSizeScale)
                    if (!Placement.conflicts(Placement.geometry(repacked, width, height, nextOpts, Appearance.fontSizeScale)).length)
                        draft = repacked
                }
            })
            return
        }
        if (kind === "moduleScale") {
            if (Math.abs(root.moduleScale - value) < 0.0005)
                return
            root._runBatchedDraftUpdate(false, () => {
                const canRepack = width > 0 && height > 0
                const useCached = root._sliderDragging && root._sliderOriginDraft && root._sliderPreRecs && root._sliderPreGroups
                const baseDraft = useCached ? root._sliderOriginDraft : draft
                const preEditOpts = useCached ? null : Object.assign({}, root._actionLayoutOptions(), { editing: true })
                const preRecs = canRepack
                    ? (useCached ? root._sliderPreRecs : Placement.geometry(draft, width, height, preEditOpts, Appearance.fontSizeScale))
                    : []
                const preGroups = canRepack
                    ? (useCached ? root._sliderPreGroups : Placement.moduleGroups(preRecs, width, height, preEditOpts))
                    : []
                moduleScale = value
                if (preGroups.length > 0 && canRepack) {
                    const nextOpts = root._actionLayoutOptions()
                    const repacked = Placement.repackGroupsPreservingLinks(
                        baseDraft, preGroups, preRecs, width, height, nextOpts, Appearance.fontSizeScale)
                    if (!Placement.conflicts(Placement.geometry(repacked, width, height, nextOpts, Appearance.fontSizeScale)).length)
                        draft = repacked
                }
            })
        }
    }
    function endEdgeSliderDrag(): void {
        root._flushPendingSliderCommit()
        root._sliderDragging = false
        root._sliderPreRecs = null
        root._sliderPreGroups = null
        root._sliderOriginDraft = null
        root.scheduleToolbarRelocation()
        root.queueHistory()
    }
    function setEdgeSize(edgeName, value): void {
        root._applyEdgeSliderCommit("edgeSize", edgeName, value)
    }
    function setModuleScale(value): void {
        root._applyEdgeSliderCommit("moduleScale", "", value)
    }
    function editPosition(positions,kind,output,values): void {
        draftPositions=positions
        positionEdits=positionEdits.filter(edit=>edit.kind!==kind || edit.outputName!==output)
            .concat([{kind:kind,outputName:output,values:values}])
        root.scheduleToolbarRelocation()
    }
    function movePreview(x,y): void {
        const location=Placement.project(x,y,width,height), horizontal=["top","bottom"].includes(location.edge)
        const length=horizontal ? width : height, point=horizontal ? x : y
        const targetSpan=(horizontal ? previewBody._previewDesiredWidth : previewBody._previewDesiredHeight)+previewBody.padding*2
        const inset=Math.max(16,(horizontal ? root.edgeInsets?.left : root.edgeInsets?.top) ?? 0)
        const endInset=Math.max(16,(horizontal ? root.edgeInsets?.right : root.edgeInsets?.bottom) ?? 0)
        const ratio=Math.max(0,Math.min(1,(point-targetSpan/2-inset)/Math.max(1,length-inset-endInset-targetSpan)))
        const values=Object.assign({},previewPosition,{edge:location.edge,alignment:"custom",position:ratio})
        const output=outputOnly ? outputName : ""
        editPosition(Presentation.save(draftPositions,previewKind,output,values),previewKind,output,values)
    }
    function moveCompanion(x,y): void {
        const location=Placement.project(x,y,width,height), horizontal=["top","bottom"].includes(location.edge)
        const length=Math.max(1,horizontal ? width : height), point=horizontal ? x : y
        const nextAlong=Math.max(0.08,Math.min(0.92,point/length))
        companionDraftEdge=location.edge
        companionDraftAlong=nextAlong
        editingEdge=location.edge
        root.scheduleToolbarRelocation()
        const now=Date.now()
        if (now-lastImpulse>80) {
            controller.impulse(location.edge,nextAlong*length,84,.28,1,"drag")
            lastImpulse=now
        }
    }
    function move(id,x,y,snap = true,reflow=false): void {
        const rawX = x, rawY = y
        if (_dragging && _innerGroupDrag && !multiSelect && id === _detachMemberId) {
            updateInnerGroupDrag(id, x, y)
            return
        }
        if (_dragging && _postDetachAnchor !== null) {
            const deadzone = Math.max(12, Math.round(14 * Appearance.fontSizeScale))
            if (Math.hypot(x - _postDetachAnchor.x, y - _postDetachAnchor.y) < deadzone)
                return
            _postDetachAnchor = null
        }
        if (_dragging && _postIslandAnchor !== null && !reflow) {
            const islandDeadzone = Math.max(16, Math.round(18 * Appearance.fontSizeScale))
            if (Math.hypot(rawX - _postIslandAnchor.x, rawY - _postIslandAnchor.y) < islandDeadzone)
                return
            _postIslandAnchor = null
        }
        if(!multiSelect)selectedId = id
        if(!reflow)_groupReflowBudget=3
        if (_dragging && !reflow) {
            const dragIds = multiSelect ? targetIds : [id]
            if (root._evaluateIslandHoldZone(rawX, rawY, dragIds))
                return
        }
        if (_dragging && root._tryHandleCornerBendDrag(id, rawX, rawY, snap, reflow))
            return
        if(multiSelect && _dragging)_dragRequest={id:id,x:x,y:y,snap:snap}
        const point=_dragging && _dragContext ? Placement.dragPoint(_dragContext,x,y,width,height,Appearance.fontSizeScale) : null
        if(point){x=point.x;y=point.y}
        const options = root._actionLayoutOptions({ dragEdge: point?.edge, preserveGroupTightGap: root._dragStartedWholeGroup })
        const prevSingleGid = !multiSelect ? Placement.explicitGroupId(draft.find(p => p && p.id === id)) : ""
        const result=multiSelect
            ? Placement.checkedGroupMove(_dragOrigin || draft,targetIds,id,x,y,width,height,options,Appearance.fontSizeScale,snap && snapEnabled,_dragRecords)
            : Placement.checkedMove(draft,id,x,y,width,height,options,Appearance.fontSizeScale,snap && snapEnabled)
        feedback=result.rejected || ""
        if(result.rejected){guides=[];if(multiSelect && _dragOrigin)draft=_dragOrigin;return}
        if(point)_dragContext=Object.assign({},_dragContext,{edge:point.edge})
        let nextDraft = result.placements
        if (!multiSelect && _dragging && prevSingleGid.length > 0
                && Placement.explicitGroupId(nextDraft.find(p => p && p.id === id)) !== prevSingleGid) {
            _dragOrigin = JSON.parse(JSON.stringify(nextDraft))
            const detachedRecs = Placement.geometry(nextDraft, width, height, options, Appearance.fontSizeScale)
            _dragRecords = JSON.parse(JSON.stringify(detachedRecs))
            root._dragStraightOriginInfo = root._computeStraightOriginInfo(
                nextDraft, [id], id, detachedRecs, rawX, rawY, options, Appearance.fontSizeScale)
        }
        const destEdge = nextDraft.find(p => p.id === id)?.edge ?? ""
        const explicitWholeGroup = multiSelect && targets.length >= 2
            && Placement.hasExplicitGroup(targets[0])
            && targets.every(p => Placement.explicitGroupId(p) === Placement.explicitGroupId(targets[0]))
        if (multiSelect && root._dragStartedWholeGroup && root._dragPreEdgeJoinModules && !explicitWholeGroup) {
            const baseJoin = Object.assign({top:false,right:false,bottom:false,left:false}, root._dragPreEdgeJoinModules)
            const isDetGrp = targets.every(p => p.detached === true)
            if (destEdge && baseJoin[destEdge] !== true && root._canAutoEnableJoinOnEdge(destEdge, isDetGrp)) {
                nextDraft = root._protectPreExistingDestinationPeers(nextDraft, targetIds, destEdge, isDetGrp)
                baseJoin[destEdge] = true
            }
            if (JSON.stringify(baseJoin) !== JSON.stringify(root.edgeJoinModules))
                root.edgeJoinModules = baseJoin
        }
        draft=nextDraft;guides=(result.guides && result.guides.length) ? result.guides : (root._dragCornerEntryDetentGuide ? [root._dragCornerEntryDetentGuide] : [])
        editingEdge = destEdge || editingEdge
        root.scheduleToolbarRelocation()
        const now = Date.now()
        if (now-lastImpulse > 140) {
            const p = draft.find(p => p.id === id)
            if (p && p.detached !== true) {
                controller.impulse(p.edge,p.position*(p.edge === "top" || p.edge === "bottom" ? width : height),90,.22,1,"drag")
                lastImpulse = now
            }
        }
    }
    function autoAlign(mode: string): void {
        if (_dragging) {
            feedback = "Finish moving the module before auto-aligning"
            return
        }
        rememberHistory()
        const options = root._actionLayoutOptions()
        const result = Placement.alignEdgeModules(draft, targetIds, editingEdge, mode, width, height, options, Appearance.fontSizeScale)
        feedback = result.rejected || ""
        if (result.rejected)
            return
        draft = result.placements
        queueHistory()
    }
    function applyEditorGap(nextGap: real): void {
        root._applyEdgeSliderCommit("gap", root.editingEdge, nextGap)
    }
    function moduleGlyph(kind): string {
        switch (kind) {
        case "distroIcon": return "apps"
        case "activeWindow": return "web_asset"
        case "resources": return "monitoring"
        case "media": return "music_note"
        case "cava": return "equalizer"
        case "workspaces": return "workspaces"
        case "clock": return "schedule"
        case "utilButtons": return "tune"
        case "battery": return "battery_full"
        case "tray": return "dock_to_bottom"
        case "timer": return "timer"
        case "shellUpdate": return "system_update_alt"
        case "weather": return "partly_cloudy_day"
        case "dock": return "call_to_action"
        case "notesTimers": return "sticky_note_2"
        case "notificationActivity": return "notifications"
        default: return "widgets"
        }
    }
    function togglePlacementEnabled(id): void {
        if (_dragging) {
            feedback = "Finish moving the module group before editing its settings"
            return
        }
        const entry = draft.find(p => p.id === id)
        if (!entry) return
        rememberHistory()
        const nextEnabled = entry.enabled === false
        const options = root._actionLayoutOptions()
        const result = Placement.checkedBatch(draft, [id], "enabled", nextEnabled, width, height, options, Appearance.fontSizeScale, moduleLayer.renderedRecords)
        feedback = result.rejected || ""
        if (result.rejected) return
        draft = result.placements
        if (nextEnabled)
            select(id)
    }
    function scrollGalleryToSelection(): void {
        if (!useHorizontalDock || activeDockTab !== "modules" || !selectedId)
            return
        let idx = filteredGalleryEntries.findIndex(e => !e.isGroup && e.inDraft && e.placementId === selectedId)
        if (idx < 0)
            idx = filteredGalleryEntries.findIndex(e => e.isGroup && (e.memberIds ?? []).includes(selectedId))
        if (idx < 0 || moduleGalleryFlick.width <= 0)
            return
        const spacing = 8 * Appearance.fontSizeScale
        let left = 0
        for (let i = 0; i < idx; ++i)
            left += root._galleryEntryWidth(filteredGalleryEntries[i]) + spacing
        const right = left + root._galleryEntryWidth(filteredGalleryEntries[idx])
        const maxX = Math.max(0, moduleGalleryFlick.contentWidth - moduleGalleryFlick.width)
        if (left < moduleGalleryFlick.contentX)
            moduleGalleryFlick.contentX = Math.max(0, left - 8)
        else if (right > moduleGalleryFlick.contentX + moduleGalleryFlick.width)
            moduleGalleryFlick.contentX = Math.min(maxX, right - moduleGalleryFlick.width + 8)
    }
    function syncPaletteToSelection(): void {
        const kind = root.selected?.kind ?? ""
        if (!kind) return
        const idx = Placement.catalog.indexOf(kind)
        if (idx >= 0) {
            const palette = toolbarColumn.palette
            if (palette && palette.currentIndex !== idx)
                palette.currentIndex = idx
            if (dockPalette.currentIndex !== idx)
                dockPalette.currentIndex = idx
        }
    }
    onSelectedChanged: {
        if (selected) {
            editingEdge = selected.edge
            root.syncPaletteToSelection()
            Qt.callLater(() => {
                if (typeof root !== "undefined" && root)
                    root.scrollGalleryToSelection()
            })
        }
        root.scheduleToolbarRelocation()
    }
    onEditingEdgeChanged: root.scheduleToolbarRelocation()
    onDraftChanged: {
        root.pruneSelection()
        root.scheduleToolbarRelocation()
        if (root._autoSwitchedToModuleTab && root.rightDockTab === "module" && !root.selectedModuleHasSettings) {
            root.rightDockTab = "edge"
            root._autoSwitchedToModuleTab = false
        }
        root.queueHistory()
    }
    onGapChanged: root.queueHistory()
    onEdgeSizesChanged: root.queueHistory()
    onEdgeThicknessesChanged: root.queueHistory()
    onEdgeWidthAffectsModulesChanged: root.queueHistory()
    onEdgeJoinModulesChanged: root.queueHistory()
    onEdgeModuleRadiiChanged: root.queueHistory()
    onEdgeRoundZeroCornersChanged: root.queueHistory()
    onModuleScaleChanged: root.queueHistory()
    onSingleModuleExpansionChanged: root.queueHistory()
    onDraftPositionsChanged: root.queueHistory()
    onPositionEditsChanged: root.queueHistory()
    onEditingPopupsChanged: {
        if (editingPopups && splitSideDocks && rightDockTab !== "popups")
            rightDockTab = "popups"
        root.scheduleToolbarRelocation()
        root._syncGroupOutlinesModel()
    }
    onPreviewPositionChanged: root.scheduleToolbarRelocation()
    onPreviewKindChanged: root.scheduleToolbarRelocation()
    onOutputOnlyChanged: {root.scheduleToolbarRelocation();root.queueHistory()}

    Connections {
        target:root.moduleLayer
        enabled:root.visible
        function onMeasuredExtentsChanged(){root.reflowGroup()}
        // A module can grow into the controls after its first live measurement.
        function onLayoutRecordsChanged(){root.scheduleToolbarRelocation()}
    }

    Timer {
        id: toolbarRelocate
        interval: 90
        repeat: false
        onTriggered: root.relocateToolbar()
    }

    property int _addIdSeq: 0

    function add(kind): void {
        if (_dragging) {
            feedback = "Finish moving the module before adding a new module"
            return
        }
        // A unified launcher is one module entry, never a second instance of
        // Notes/Timers or Notifications/Activities on the same output.
        if (Placement.isUnifiedKind(kind)) {
            const present=draft.find(p => p.kind === kind && p.enabled)
            if (present) {
                select(present.id)
                feedback="This unified module is already on this output"
                return
            }
        }
        if (draft.length >= 24) return
        const existing = draft.find(p => p.kind === kind && !p.enabled)
        if (existing) {
            rememberHistory()
            const result=Placement.checkedBatch(draft,[existing.id],"enabled",true,width,height,
                root._actionLayoutOptions(),Appearance.fontSizeScale)
            if(result.rejected){feedback=result.rejected;return}
            draft=result.placements;feedback="";select(existing.id);return
        }
        rememberHistory()
        const id = kind+"-"+Date.now()+"-"+(++_addIdSeq)
        const basePlacement = {
            id:id,
            kind:kind,
            edge:editingEdge,
            position:.5,
            rotation:Placement.defaultRotationForEdge(editingEdge)
        }
        if (kind === "dock") {
            basePlacement.settings = Placement.normalizeModuleSettingsForKind("dock", {
                pinnedApps: [],
                showRunningApps: true,
                showOnDesktop: true
            })
        }
        const proposed=Placement.normalize(draft.concat([basePlacement]),"top")
        const failures=Placement.conflicts(Placement.geometry(proposed,width,height,root._actionLayoutOptions(),Appearance.fontSizeScale))
        if(failures.length){feedback=failures[0];return}
        draft=proposed;feedback=""
        select(id)
        refreshHandles()
    }
    property bool _pendingDeferredBegin: false
    Timer {
        id: _deferredBeginStaggerTimer
        interval: 40
        repeat: false
        onTriggered: {
            if (!root.visible)
                return
            if (!root._draftInitialized)
                root.begin()
            _deferredGallerySyncTimer.restart()
        }
    }
    Timer {
        id: _deferredGallerySyncTimer
        interval: 32
        repeat: false
        onTriggered: {
            if (root.visible)
                root._syncGalleryEntriesModel()
        }
    }
    function _scheduleDeferredBegin(): void {
        if (_pendingDeferredBegin)
            return
        _pendingDeferredBegin = true
        if (root.externallyDocked && root.stageProgress < 0.999
                && Appearance.animationsEnabled
                && Quickshell.env("QT_QUICK_BACKEND") !== "software")
            return
        Qt.callLater(() => {
            if (typeof root === "undefined" || !root)
                return
            root._pendingDeferredBegin = false
            if (!root.visible)
                return
            if (!root._draftInitialized)
                root.begin()
            root._syncGalleryEntriesModel()
        })
    }
    onStageProgressChanged: {
        if (root._pendingDeferredBegin && root.stageProgress >= 0.999) {
            root._pendingDeferredBegin = false
            _deferredBeginStaggerTimer.restart()
        }
    }
    onEditorInteractiveChanged: {
        if (editorInteractive && root.visible) {
            if (!root._historyReady) {
                root._draftInitialized = false
                if (root.externallyDocked && root.stageProgress < 0.999 && Appearance.animationsEnabled
                        && Quickshell.env("QT_QUICK_BACKEND") !== "software") {
                    root._scheduleDeferredBegin()
                } else {
                    root.begin()
                    root._syncGalleryEntriesModel()
                }
            }
        }
    }
    onVisibleChanged: {
        if (visible) {
            root._syncGroupOutlinesModel()
            if (!root.editorInteractive)
                return
            if (root.externallyDocked && root.stageProgress < 0.999 && Appearance.animationsEnabled
                    && Quickshell.env("QT_QUICK_BACKEND") !== "software") {
                root._scheduleDeferredBegin()
            } else {
                if (!_draftInitialized)
                    begin()
                root._syncGalleryEntriesModel()
            }
        } else {
            root._beginSeq += 1
            _deferredBeginStaggerTimer.stop()
            _deferredGallerySyncTimer.stop()
            _draftInitialized = false
            _pendingDeferredBegin = false
            root._sliderDragging = false
            root._sliderPreRecs = null
            root._sliderPreGroups = null
            root._sliderOriginDraft = null
            root._pendingSliderCommit = null
        }
    }
    property bool _moduleSettingsEverLoaded: false
    onRightDockTabChanged: {
        if (root.visible && root.rightDockTab === "module")
            root._moduleSettingsEverLoaded = true
    }
    onActiveDockTabChanged: {
        if (root.visible && root.activeDockTab === "presets")
            root._presetsEverLoaded = true
        if (root.activeDockTab !== "presets") {
            root.renamingPresetId = ""
            root.renamingPresetDraft = ""
            root.confirmDeletePresetId = ""
        }
        if (root.visible && root.activeDockTab === "module")
            root._moduleSettingsEverLoaded = true
    }
    Component.onCompleted: {
        if (visible && !_draftInitialized) {
            if (root.externallyDocked && Appearance.animationsEnabled
                    && Quickshell.env("QT_QUICK_BACKEND") !== "software") {
                root._scheduleDeferredBegin()
            } else {
                begin()
                if (galleryEntriesModel.count === 0)
                    root._syncGalleryEntriesModel()
            }
        } else if (visible && galleryEntriesModel.count === 0) {
            root._syncGalleryEntriesModel()
        }
    }
    Component.onDestruction: {
        _historyReady=false;clearDrag()
        if (GlobalStates.abyssEditorTargetOutput === outputName) GlobalStates.abyssEditing = false
    }
    Keys.onEscapePressed: event => {
        root.handleEscape()
        event.accepted = true
    }
    Keys.onReturnPressed: event => {
        if (GlobalStates.desktopEditDiscardConfirmOpen
                || root.renamingPresetId.length > 0
                || root.confirmDeletePresetId.length > 0) {
            event.accepted = root.renamingPresetId.length > 0 || root.confirmDeletePresetId.length > 0
            return
        }
        finish(true)
        event.accepted = true
    }
    Keys.onEnterPressed: event => {
        if (GlobalStates.desktopEditDiscardConfirmOpen
                || root.renamingPresetId.length > 0
                || root.confirmDeletePresetId.length > 0) {
            event.accepted = root.renamingPresetId.length > 0 || root.confirmDeletePresetId.length > 0
            return
        }
        finish(true)
        event.accepted = true
    }
    Keys.onPressed:event=>{
        if (GlobalStates.desktopEditDiscardConfirmOpen) {
            event.accepted = false
            return
        }
        if(event.key===Qt.Key_Z && (event.modifiers & Qt.ControlModifier)){undo();event.accepted=true}
        else if(event.key===Qt.Key_A && (event.modifiers & Qt.ControlModifier) && !editingPopups){
            rememberHistory();selectedIds=ModuleSelection.orderedIds(draft);
            selectedId=selectedIds[0] || "";selectionAnchor=selectedId;rememberHistory();event.accepted=true
        } else if ((event.modifiers & (Qt.AltModifier | Qt.ControlModifier | Qt.MetaModifier)) === Qt.AltModifier) {
            if (event.key === Qt.Key_Q) {
                GlobalStates.toggleStageDock("left")
                event.accepted = true
            } else if (event.key === Qt.Key_E) {
                GlobalStates.toggleStageDock("right")
                event.accepted = true
            } else if (event.key === Qt.Key_H) {
                GlobalStates.focusDesktopEditDock("left")
                event.accepted = true
            } else if (event.key === Qt.Key_L) {
                GlobalStates.focusDesktopEditDock("right")
                event.accepted = true
            } else if (event.key === Qt.Key_K) {
                GlobalStates.focusDesktopEditDock("top")
                event.accepted = true
            } else if (event.key === Qt.Key_J) {
                GlobalStates.focusDesktopEditDock("bottom")
                event.accepted = true
            }
        }
    }
    ListModel { id: groupOutlinesModel }
    property var _groupOutlineByKey: ({})
    function _syncGroupOutlinesModel(): void {
        if (!root.visible)
            return
        const list = !root.editingPopups ? (root.editorGroups ?? []) : []
        const nextMap = ({})
        const nextKeys = []
        for (let i = 0; i < list.length; ++i) {
            const g = list[i]
            if (!g) continue
            const k = String(g.stableKey || g.key || ("grp_" + i))
            if (nextMap[k] !== undefined) continue
            nextMap[k] = g
            nextKeys.push(k)
        }
        root._groupOutlineByKey = nextMap
        let sameOrder = groupOutlinesModel.count === nextKeys.length
        if (sameOrder) {
            for (let i = 0; i < nextKeys.length; ++i) {
                if (String(groupOutlinesModel.get(i).groupKey) !== nextKeys[i]) {
                    sameOrder = false
                    break
                }
            }
        }
        if (sameOrder)
            return
        const wanted = ({})
        for (let i = 0; i < nextKeys.length; ++i)
            wanted[nextKeys[i]] = true
        for (let i = groupOutlinesModel.count - 1; i >= 0; --i) {
            if (!wanted[String(groupOutlinesModel.get(i).groupKey)])
                groupOutlinesModel.remove(i)
        }
        for (let targetIdx = 0; targetIdx < nextKeys.length; ++targetIdx) {
            const k = nextKeys[targetIdx]
            let foundIdx = -1
            for (let j = targetIdx; j < groupOutlinesModel.count; ++j) {
                if (String(groupOutlinesModel.get(j).groupKey) === k) {
                    foundIdx = j
                    break
                }
            }
            if (foundIdx === targetIdx)
                continue
            if (foundIdx > targetIdx)
                groupOutlinesModel.move(foundIdx, targetIdx, 1)
            else
                groupOutlinesModel.insert(targetIdx, { groupKey: k })
        }
    }
    onEditorGroupsChanged: root._syncGroupOutlinesModel()
    Repeater {
        model: groupOutlinesModel
        Rectangle {
            id: groupOutline
            objectName: "abyssModuleGroupOutline"
            required property string groupKey
            readonly property var modelData: root._groupOutlineByKey[groupKey] ?? ({})
            readonly property bool wholeSelected: root.isWholeGroupSelected(modelData)
            readonly property bool memberSelected: !wholeSelected
                && (modelData.memberIds ?? []).some(id => root.targetIds.includes(id))
            readonly property bool isDetached: modelData.detached === true
            readonly property var _livePaintGroups: {
                if (!isDetached || root._dragging || !root.moduleLayer?.joinedIslandPaintGroups)
                    return []
                const sk = String(modelData?.stableKey ?? "")
                const all = root.moduleLayer.joinedIslandPaintGroups ?? []
                const matched = []
                for (let i = 0; i < all.length; ++i) {
                    const pg = all[i]
                    if (!pg) continue
                    if (sk.length > 0 && (String(pg.clusterStableKey ?? "") === sk || String(pg.stableKey ?? "") === sk))
                        matched.push(pg)
                }
                if (matched.length > 0)
                    return matched
                const ids = modelData?.memberIds ?? []
                if (ids.length > 0 && root.moduleLayer.joinedIslandPaintMemberMap) {
                    for (let i = 0; i < ids.length; ++i) {
                        const pg = root.moduleLayer.joinedIslandPaintMemberMap[ids[i]]
                        if (pg && matched.indexOf(pg) < 0)
                            matched.push(pg)
                    }
                }
                return matched
            }
            readonly property var _livePaintGroup: _livePaintGroups.length > 0 ? _livePaintGroups[0] : null
            readonly property bool _livePaintAnimating: _livePaintGroups.some(pg =>
                pg && (pg.mixedReveal === true || Number(pg.progress ?? 1) < 0.999)
                && Number(pg.width ?? 0) > 0 && Number(pg.height ?? 0) > 0)
            readonly property bool isCornerWrap: _livePaintAnimating
                ? _livePaintGroups.some(pg => pg && pg.cornerWrap === true)
                : (modelData.cornerWrap === true)
            readonly property real pad: 4
            readonly property rect _liveBounds: {
                if (_livePaintAnimating) {
                    if (_livePaintGroups.length === 1) {
                        const pg = _livePaintGroups[0]
                        const covered = pg.memberIds ?? []
                        const allIds = modelData?.memberIds ?? []
                        if (covered.length >= allIds.length) {
                            return Qt.rect(
                                Number(pg.x ?? 0),
                                Number(pg.y ?? 0),
                                Number(pg.width ?? 0),
                                Number(pg.height ?? 0))
                        }
                    }
                    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
                    const coveredSet = ({})
                    for (let i = 0; i < _livePaintGroups.length; ++i) {
                        const pg = _livePaintGroups[i]
                        if (!pg || !(Number(pg.width ?? 0) > 0 && Number(pg.height ?? 0) > 0)) continue
                        minX = Math.min(minX, Number(pg.x ?? 0))
                        minY = Math.min(minY, Number(pg.y ?? 0))
                        maxX = Math.max(maxX, Number(pg.x ?? 0) + Number(pg.width ?? 0))
                        maxY = Math.max(maxY, Number(pg.y ?? 0) + Number(pg.height ?? 0))
                        const mIds = pg.memberIds ?? []
                        for (let mi = 0; mi < mIds.length; ++mi) coveredSet[mIds[mi]] = true
                    }
                    const recs = root.moduleLayer?.renderedRecords ?? []
                    const allIds = modelData?.memberIds ?? []
                    for (let i = 0; i < allIds.length; ++i) {
                        const mid = allIds[i]
                        if (coveredSet[mid]) continue
                        const item = root.moduleLayer?.itemForId ? root.moduleLayer.itemForId(mid) : null
                        if (item && !item.visible) continue
                        const r = recs.find(it => it && it.id === mid && it.content)
                        if (!r || !(r.content.width > 0 && r.content.height > 0)) continue
                        const horiz = r.edge === "top" || r.edge === "bottom"
                        const padL = horiz ? Number(r.soloPadStart ?? 0) : 0
                        const padR = horiz ? Number(r.soloPadEnd ?? 0) : 0
                        const padT = !horiz ? Number(r.soloPadStart ?? 0) : 0
                        const padB = !horiz ? Number(r.soloPadEnd ?? 0) : 0
                        minX = Math.min(minX, Number(r.content.x ?? 0) - padL)
                        minY = Math.min(minY, Number(r.content.y ?? 0) - padT)
                        maxX = Math.max(maxX, Number(r.content.x ?? 0) + Number(r.content.width ?? 0) + padR)
                        maxY = Math.max(maxY, Number(r.content.y ?? 0) + Number(r.content.height ?? 0) + padB)
                    }
                    if (maxX > minX && maxY > minY)
                        return Qt.rect(minX, minY, maxX - minX, maxY - minY)
                }
                if (isCornerWrap) {
                    return Qt.rect(
                        Number(modelData?.x ?? 0),
                        Number(modelData?.y ?? 0),
                        Number(modelData?.width ?? 0),
                        Number(modelData?.height ?? 0))
                }
                const recs = root.moduleLayer?.renderedRecords
                const ids = modelData?.memberIds ?? []
                const targetEdge = String(modelData?.edge ?? "")
                const isHoriz = targetEdge === "top" || targetEdge === "bottom"
                if (recs && recs.length && ids.length >= 2) {
                    let minX = Infinity, minY = Infinity, maxX = -Infinity, maxY = -Infinity
                    let matched = 0
                    for (let i = 0; i < ids.length; ++i) {
                        const mid = ids[i]
                        const r = recs.find(item => item && item.id === mid && String(item.edge ?? "") === targetEdge && item.content)
                        if (!r) { matched = -1; break }
                        const c = r.content
                        if (!(c.width > 0 && c.height > 0)) { matched = -1; break }
                        const padL = (isDetached && isHoriz && i === 0) ? Number(r.soloPadStart ?? 0) : 0
                        const padR = (isDetached && isHoriz && i === ids.length - 1) ? Number(r.soloPadEnd ?? 0) : 0
                        const padT = (isDetached && !isHoriz && i === 0) ? Number(r.soloPadStart ?? 0) : 0
                        const padB = (isDetached && !isHoriz && i === ids.length - 1) ? Number(r.soloPadEnd ?? 0) : 0
                        minX = Math.min(minX, Number(c.x ?? 0) - padL)
                        minY = Math.min(minY, Number(c.y ?? 0) - padT)
                        maxX = Math.max(maxX, Number(c.x ?? 0) + Number(c.width ?? 0) + padR)
                        maxY = Math.max(maxY, Number(c.y ?? 0) + Number(c.height ?? 0) + padB)
                        matched++
                    }
                    if (matched === ids.length && maxX > minX && maxY > minY)
                        return Qt.rect(minX, minY, maxX - minX, maxY - minY)
                }
                return Qt.rect(
                    Number(modelData?.x ?? 0),
                    Number(modelData?.y ?? 0),
                    Number(modelData?.width ?? 0),
                    Number(modelData?.height ?? 0))
            }
            readonly property real _x0: Math.max(1, Math.round(_liveBounds.x - pad))
            readonly property real _y0: Math.max(1, Math.round(_liveBounds.y - pad))
            readonly property real _x1: Math.min(Math.max(1, root.width - 1), Math.round(_liveBounds.x + _liveBounds.width + pad))
            readonly property real _y1: Math.min(Math.max(1, root.height - 1), Math.round(_liveBounds.y + _liveBounds.height + pad))
            z: 1
            x: _x0
            y: _y0
            width: Math.max(0, _x1 - _x0)
            height: Math.max(0, _y1 - _y0)
            radius: isDetached
                ? (Math.abs(width - height) <= 2
                    ? Math.min(width, height) * 0.5
                    : Math.min(Math.min(width, height) * 0.5, Math.round(28 * Appearance.fontSizeScale)))
                : Math.max(8, Math.min(18, Math.min(width, height) * 0.35))
            color: isCornerWrap
                ? "transparent"
                : Qt.alpha(AbyssStyle.accent, wholeSelected ? 0.16 : (memberSelected ? 0.06 : 0.07))
            border.width: isCornerWrap ? 0 : (wholeSelected ? 2 : (memberSelected ? 1.5 : 1))
            border.color: isCornerWrap
                ? "transparent"
                : Qt.alpha(AbyssStyle.accent, wholeSelected ? 0.85 : (memberSelected ? 0.50 : 0.58))
            visible: root._desktopChromeVisible && !root.editingPopups && width > 0 && height > 0

            Loader {
                anchors.fill: parent
                active: groupOutline.isCornerWrap && groupOutline.width > 0 && groupOutline.height > 0
                asynchronous: false
                sourceComponent: Item {
                    id: groupCornerOutlineShape
                    objectName: "abyssCornerWrapGroupOutline"
                    anchors.fill: parent
                    readonly property string corner: String(groupOutline.modelData?.wrapCorner ?? "topLeft")
                    readonly property real safeW: Math.max(8, width)
                    readonly property real safeH: Math.max(8, height)
                    readonly property real rawArmTH: Number(groupOutline.modelData?.wrapThicknessH ?? groupOutline.modelData?.wrapThickness ?? 32) + groupOutline.pad * 2
                    readonly property real rawArmTV: Number(groupOutline.modelData?.wrapThicknessV ?? groupOutline.modelData?.wrapThickness ?? 32) + groupOutline.pad * 2
                    readonly property real armTH: Math.max(4, Math.min(safeH, rawArmTH))
                    readonly property real armTV: Math.max(4, Math.min(safeW, rawArmTV))
                    readonly property real armT: Math.min(armTH, armTV)
                    readonly property bool _collapsedLToPill: (safeH - armTH) <= 4 || (safeW - armTV) <= 4
                    readonly property real outerR: groupOutline.isDetached
                        ? Math.max(6, Math.min(armT * 0.49, Math.max(14, AbyssStyle.perimeterRadius * 0.65) + 3))
                        : Math.max(0, Math.min(14, armT * 0.45))
                    readonly property real tipRH: groupOutline.isDetached
                        ? Math.max(4, Math.min(armTH * 0.49, Math.max(0, safeW - armTV) * 0.48))
                        : Math.max(0, Math.min(10, armTH * 0.45, Math.max(0, safeW - armTV) * 0.45))
                    readonly property real tipRV: groupOutline.isDetached
                        ? Math.max(4, Math.min(armTV * 0.49, Math.max(0, safeH - armTH) * 0.48))
                        : Math.max(0, Math.min(10, armTV * 0.45, Math.max(0, safeH - armTH) * 0.45))
                    readonly property real innerR: Math.max(0, Math.min(Number(groupOutline.modelData?.wrapArcRadius ?? 18), Math.max(0, safeW - armTV - tipRH), Math.max(0, safeH - armTH - tipRV)))

                    Rectangle {
                        anchors.fill: parent
                        visible: groupCornerOutlineShape._collapsedLToPill
                        radius: Math.max(2, Math.min(Math.min(width, height) * 0.49, groupCornerOutlineShape.outerR))
                        color: Qt.alpha(AbyssStyle.accent, groupOutline.wholeSelected ? 0.16 : (groupOutline.memberSelected ? 0.06 : 0.07))
                        border.width: groupOutline.wholeSelected ? 2 : (groupOutline.memberSelected ? 1.5 : 1)
                        border.color: Qt.alpha(AbyssStyle.accent, groupOutline.wholeSelected ? 0.85 : (groupOutline.memberSelected ? 0.50 : 0.58))
                    }

                    Shape {
                        anchors.fill: parent
                        visible: !groupCornerOutlineShape._collapsedLToPill
                        antialiasing: true
                        preferredRendererType: Shape.CurveRenderer
                        transform: Scale {
                            origin.x: groupCornerOutlineShape.width * 0.5
                            origin.y: groupCornerOutlineShape.height * 0.5
                            xScale: (groupCornerOutlineShape.corner === "topRight" || groupCornerOutlineShape.corner === "bottomRight") ? -1 : 1
                            yScale: (groupCornerOutlineShape.corner === "bottomLeft" || groupCornerOutlineShape.corner === "bottomRight") ? -1 : 1
                        }
                        ShapePath {
                            fillColor: Qt.alpha(AbyssStyle.accent, groupOutline.wholeSelected ? 0.16 : (groupOutline.memberSelected ? 0.06 : 0.07))
                            strokeWidth: groupOutline.wholeSelected ? 2 : (groupOutline.memberSelected ? 1.5 : 1)
                            strokeColor: Qt.alpha(AbyssStyle.accent, groupOutline.wholeSelected ? 0.85 : (groupOutline.memberSelected ? 0.50 : 0.58))
                            joinStyle: ShapePath.RoundJoin
                            capStyle: ShapePath.RoundCap
                            startX: groupCornerOutlineShape.outerR
                            startY: 0
                            PathLine { x: groupCornerOutlineShape.safeW - groupCornerOutlineShape.tipRH; y: 0 }
                            PathArc { x: groupCornerOutlineShape.safeW; y: groupCornerOutlineShape.tipRH; radiusX: groupCornerOutlineShape.tipRH; radiusY: groupCornerOutlineShape.tipRH; direction: PathArc.Clockwise }
                            PathLine { x: groupCornerOutlineShape.safeW; y: groupCornerOutlineShape.armTH - groupCornerOutlineShape.tipRH }
                            PathArc { x: groupCornerOutlineShape.safeW - groupCornerOutlineShape.tipRH; y: groupCornerOutlineShape.armTH; radiusX: groupCornerOutlineShape.tipRH; radiusY: groupCornerOutlineShape.tipRH; direction: PathArc.Clockwise }
                            PathLine { x: groupCornerOutlineShape.armTV + groupCornerOutlineShape.innerR; y: groupCornerOutlineShape.armTH }
                            PathArc { x: groupCornerOutlineShape.armTV; y: groupCornerOutlineShape.armTH + groupCornerOutlineShape.innerR; radiusX: groupCornerOutlineShape.innerR; radiusY: groupCornerOutlineShape.innerR; direction: PathArc.Counterclockwise }
                            PathLine { x: groupCornerOutlineShape.armTV; y: groupCornerOutlineShape.safeH - groupCornerOutlineShape.tipRV }
                            PathArc { x: groupCornerOutlineShape.armTV - groupCornerOutlineShape.tipRV; y: groupCornerOutlineShape.safeH; radiusX: groupCornerOutlineShape.tipRV; radiusY: groupCornerOutlineShape.tipRV; direction: PathArc.Clockwise }
                            PathLine { x: groupCornerOutlineShape.tipRV; y: groupCornerOutlineShape.safeH }
                            PathArc { x: 0; y: groupCornerOutlineShape.safeH - groupCornerOutlineShape.tipRV; radiusX: groupCornerOutlineShape.tipRV; radiusY: groupCornerOutlineShape.tipRV; direction: PathArc.Clockwise }
                            PathLine { x: 0; y: groupCornerOutlineShape.outerR }
                            PathArc { x: groupCornerOutlineShape.outerR; y: 0; radiusX: groupCornerOutlineShape.outerR; radiusY: groupCornerOutlineShape.outerR; direction: PathArc.Clockwise }
                        }
                    }
                }
            }
        }
    }
    Repeater {
        id: handleRepeater
        model: handlesModel
        onItemAdded: (index,item) => root._scheduleInputRegionsSync()
        onItemRemoved: (index,item) => root._scheduleInputRegionsSync()
        Item {
            id: handle
            objectName:"abyssModuleHandle"
            z: 2
            required property string handleId
            readonly property string modelData: handleId
            readonly property var record: root.visible
                ? (root.moduleLayer.renderedRecords ?? root.moduleLayer.layoutRecords).find(p => p.id === handle.modelData)
                : undefined
            readonly property bool isCornerWrap: record?.cornerWrap === true
            readonly property bool isDetached: record?.detached === true
            readonly property var ownerGroup: root.groupForModuleId(handle.modelData)
            readonly property bool inGroup: ownerGroup !== null
            readonly property bool wholeGroupSelected: ownerGroup !== null && root.isWholeGroupSelected(ownerGroup)
            readonly property bool innerMemberSelected: inGroup && !wholeGroupSelected && root.targetIds.includes(handle.modelData)
            readonly property Region inputRegion: Region {
                readonly property real _pad: root.stageCardScale < 0.999 ? 4 : 0
                x: Math.floor(root.stageCardX + handle.x * root.stageCardScale - _pad)
                y: Math.floor(root.stageCardY + handle.y * root.stageCardScale - _pad)
                width: handle.isCornerWrap || root.editingPopups || !handle.visible
                    ? 0
                    : Math.max(0, Math.ceil(root.stageCardX + (handle.x + handle.width) * root.stageCardScale + _pad) - x)
                height: handle.isCornerWrap || root.editingPopups || !handle.visible
                    ? 0
                    : Math.max(0, Math.ceil(root.stageCardY + (handle.y + handle.height) * root.stageCardScale + _pad) - y)
                Region {
                    readonly property var hr: handle.record?.wrapHorizontalRect ?? null
                    readonly property real _pad: root.stageCardScale < 0.999 ? 4 : 0
                    x: hr ? Math.floor(root.stageCardX + hr.x * root.stageCardScale - _pad) : 0
                    y: hr ? Math.floor(root.stageCardY + hr.y * root.stageCardScale - _pad) : 0
                    width: handle.isCornerWrap && !root.editingPopups && handle.visible && hr
                        ? Math.max(0, Math.ceil(root.stageCardX + (hr.x + hr.width) * root.stageCardScale + _pad) - x) : 0
                    height: handle.isCornerWrap && !root.editingPopups && handle.visible && hr
                        ? Math.max(0, Math.ceil(root.stageCardY + (hr.y + hr.height) * root.stageCardScale + _pad) - y) : 0
                }
                Region {
                    readonly property var vr: handle.record?.wrapVerticalRect ?? null
                    readonly property real _pad: root.stageCardScale < 0.999 ? 4 : 0
                    x: vr ? Math.floor(root.stageCardX + vr.x * root.stageCardScale - _pad) : 0
                    y: vr ? Math.floor(root.stageCardY + vr.y * root.stageCardScale - _pad) : 0
                    width: handle.isCornerWrap && !root.editingPopups && handle.visible && vr
                        ? Math.max(0, Math.ceil(root.stageCardX + (vr.x + vr.width) * root.stageCardScale + _pad) - x) : 0
                    height: handle.isCornerWrap && !root.editingPopups && handle.visible && vr
                        ? Math.max(0, Math.ceil(root.stageCardY + (vr.y + vr.height) * root.stageCardScale + _pad) - y) : 0
                }
            }
            function invalidateRegion(): void {if(root._desktopChromeVisible && inputRegion)inputRegion.changed()}
            Connections {
                target: root
                function onStageCardScaleChanged(): void { handle.invalidateRegion() }
                function onStageCardXChanged(): void { handle.invalidateRegion() }
                function onStageCardYChanged(): void { handle.invalidateRegion() }
            }
            onXChanged:invalidateRegion();onYChanged:invalidateRegion()
            onWidthChanged:invalidateRegion();onHeightChanged:invalidateRegion()
            onVisibleChanged:invalidateRegion()
            onIsCornerWrapChanged:invalidateRegion()
            onRecordChanged:if (isCornerWrap) invalidateRegion()
            readonly property var _liveModuleItem: root.moduleLayer?.itemForId?.(handle.modelData) ?? null
            readonly property real _liveRevealProgress: _liveModuleItem
                ? Number(_liveModuleItem.effectiveRevealProgress ?? 1)
                : 1
            x: record?.content.x ?? 0; y: record?.content.y ?? 0
            width: record?.content.width ?? 0; height: record?.content.height ?? 0
            transform: Translate {
                x: (handle._liveModuleItem && !handle.isDetached) ? Number(handle._liveModuleItem.autoHideSlideX ?? 0) : 0
                y: (handle._liveModuleItem && !handle.isDetached) ? Number(handle._liveModuleItem.autoHideSlideY ?? 0) : 0
            }
            opacity: handle._liveRevealProgress >= 0.995
                ? 1.0
                : (handle.isDetached
                    ? Math.max(0, Math.min(1, (handle._liveRevealProgress - 0.55) / 0.45))
                    : Math.max(0, Math.min(1, handle._liveRevealProgress * 2.0)))
            visible: root._desktopChromeVisible && record !== undefined && !record.capacityConflict && !root.editingPopups
            activeFocusOnTab:true
            Accessible.role:Accessible.Button
            Accessible.name:Placement.label(record?.kind)+(record?.locked ? " · Locked" : "")
                +(root.targetIds.includes(handle.modelData) ? " · Selected" : "")
            Accessible.onPressAction:root.select(handle.modelData)
            Keys.onPressed:event=>{
                if(event.key===Qt.Key_Space){
                    root.select(handle.modelData,!!(event.modifiers & Qt.ControlModifier),
                        !!(event.modifiers & Qt.ShiftModifier));event.accepted=true
                } else if(event.key===Qt.Key_L && !(event.modifiers & (Qt.AltModifier | Qt.ControlModifier | Qt.MetaModifier))){
                    if(!root.targetIds.includes(handle.modelData))root.select(handle.modelData)
                    root.lockSelection();event.accepted=true
                } else if(event.key===Qt.Key_R){
                    if(!root.targetIds.includes(handle.modelData))root.select(handle.modelData)
                    root.rotateSelection();event.accepted=true
                }
            }
            Rectangle {
                visible: !handle.isCornerWrap && (!handle.inGroup || handle.innerMemberSelected)
                anchors.fill: parent; anchors.margins: handle.innerMemberSelected ? -1 : -3
                color: Qt.alpha(AbyssStyle.accent, drag.pressed ? .24 : (handle.innerMemberSelected ? .20 : root.targetIds.includes(handle.modelData) ? .18 : .08))
                radius: handle.isDetached
                    ? (Math.abs(width - height) <= 2
                        ? Math.min(width, height) * 0.5
                        : Math.min(Math.min(width, height) * 0.5, Math.round(28 * Appearance.fontSizeScale)))
                    : (handle.innerMemberSelected ? 6 : 8)
                border.width: root.targetIds.includes(handle.modelData) ? 2 : 1
                border.color: Qt.alpha(AbyssStyle.accent, handle.innerMemberSelected ? .92 : .6)
            }
            // Seamless L-shaped selection outline for corner-wrapped modules
            // (rounded outer corner + concave inner fillet matching wrapCorner/wrapArcRadius, zero overlap seam)
            Loader {
                id: cornerWrapOutlineLoader
                x: -3
                y: -3
                width: handle.width + 6
                height: handle.height + 6
                asynchronous: false
                active: handle.isCornerWrap || root.draft.some(p => p && p.id === handle.modelData && p.cornerWrap === true)
                sourceComponent: Shape {
                    id: cornerWrapOutline
                    objectName: "abyssCornerWrapOutline"
                    visible: handle.isCornerWrap && handle.width > 0 && handle.height > 0
                        && !!handle.record?.wrapHorizontalRect && !!handle.record?.wrapVerticalRect
                    anchors.fill: parent
                    antialiasing: true
                    preferredRendererType: Shape.CurveRenderer
                    readonly property string corner: String(handle.record?.wrapCorner ?? "topLeft")
                    readonly property real safeW: Math.max(8, width)
                    readonly property real safeH: Math.max(8, height)
                    readonly property real armT: Math.max(4, Math.min(Math.min(safeW, safeH) - 2, (handle.record?.wrapThickness ?? 32) + 6))
                    readonly property real outerR: handle.isDetached
                        ? Math.max(6, Math.min(armT * 0.49, Math.max(14, AbyssStyle.perimeterRadius * 0.65) + 3))
                        : Math.max(0, Math.min(14, armT * 0.45))
                    readonly property real tipR: handle.isDetached
                        ? Math.max(4, Math.min(armT * 0.49, Math.max(0, safeW - armT) * 0.48, Math.max(0, safeH - armT) * 0.48))
                        : Math.max(0, Math.min(10, armT * 0.45, Math.max(0, safeW - armT) * 0.45, Math.max(0, safeH - armT) * 0.45))
                    readonly property real innerR: Math.max(0, Math.min(Number(handle.record?.wrapArcRadius ?? 18), Math.max(0, safeW - armT - tipR), Math.max(0, safeH - armT - tipR)))
                    transform: Scale {
                        origin.x: cornerWrapOutline.width * 0.5
                        origin.y: cornerWrapOutline.height * 0.5
                        xScale: (cornerWrapOutline.corner === "topRight" || cornerWrapOutline.corner === "bottomRight") ? -1 : 1
                        yScale: (cornerWrapOutline.corner === "bottomLeft" || cornerWrapOutline.corner === "bottomRight") ? -1 : 1
                    }
                    ShapePath {
                        fillColor: Qt.alpha(AbyssStyle.accent, drag.pressed ? .22 : root.targetIds.includes(handle.modelData) ? .18 : .08)
                        strokeWidth: root.targetIds.includes(handle.modelData) ? 2 : 1
                        strokeColor: Qt.alpha(AbyssStyle.accent, .65)
                        joinStyle: ShapePath.RoundJoin
                        capStyle: ShapePath.RoundCap
                        startX: cornerWrapOutline.outerR
                        startY: 0
                        PathLine { x: cornerWrapOutline.safeW - cornerWrapOutline.tipR; y: 0 }
                        PathArc {
                            x: cornerWrapOutline.safeW
                            y: cornerWrapOutline.tipR
                            radiusX: cornerWrapOutline.tipR
                            radiusY: cornerWrapOutline.tipR
                            direction: PathArc.Clockwise
                        }
                        PathLine { x: cornerWrapOutline.safeW; y: cornerWrapOutline.armT - cornerWrapOutline.tipR }
                        PathArc {
                            x: cornerWrapOutline.safeW - cornerWrapOutline.tipR
                            y: cornerWrapOutline.armT
                            radiusX: cornerWrapOutline.tipR
                            radiusY: cornerWrapOutline.tipR
                            direction: PathArc.Clockwise
                        }
                        PathLine { x: cornerWrapOutline.armT + cornerWrapOutline.innerR; y: cornerWrapOutline.armT }
                        PathArc {
                            x: cornerWrapOutline.armT
                            y: cornerWrapOutline.armT + cornerWrapOutline.innerR
                            radiusX: cornerWrapOutline.innerR
                            radiusY: cornerWrapOutline.innerR
                            direction: PathArc.Counterclockwise
                        }
                        PathLine { x: cornerWrapOutline.armT; y: cornerWrapOutline.safeH - cornerWrapOutline.tipR }
                        PathArc {
                            x: cornerWrapOutline.armT - cornerWrapOutline.tipR
                            y: cornerWrapOutline.safeH
                            radiusX: cornerWrapOutline.tipR
                            radiusY: cornerWrapOutline.tipR
                            direction: PathArc.Clockwise
                        }
                        PathLine { x: cornerWrapOutline.tipR; y: cornerWrapOutline.safeH }
                        PathArc {
                            x: 0
                            y: cornerWrapOutline.safeH - cornerWrapOutline.tipR
                            radiusX: cornerWrapOutline.tipR
                            radiusY: cornerWrapOutline.tipR
                            direction: PathArc.Clockwise
                        }
                        PathLine { x: 0; y: cornerWrapOutline.outerR }
                        PathArc {
                            x: cornerWrapOutline.outerR
                            y: 0
                            radiusX: cornerWrapOutline.outerR
                            radiusY: cornerWrapOutline.outerR
                            direction: PathArc.Clockwise
                        }
                    }
                }
            }
            MaterialSymbol {
                anchors.right:parent.right;anchors.top:parent.top
                visible:handle.record?.locked ?? false
                text:handle.record?.lockConflict ? "warning" : "lock"
                iconSize:14;color:handle.record?.lockConflict ? Appearance.colors.colError : AbyssStyle.accent
            }
            Rectangle {
                x: -5; y: -5
                z: 4
                width: 15; height: 15
                radius: 7.5
                visible: root.multiSelect && root.targetIds.includes(handle.modelData) && !handle.wholeGroupSelected
                color: Appearance.colors.colSurfaceContainerHighest
                border.width: 1
                border.color: AbyssStyle.accent
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "check_circle"
                    iconSize: 12
                    color: AbyssStyle.accent
                }
            }
            MouseArea {
                id: drag
                anchors.fill: parent
                cursorShape:handle.record?.locked ? Qt.ArrowCursor : pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
                containmentMask: QtObject {
                    function contains(point: point): bool {
                        if (!handle.isCornerWrap)
                            return point.x >= 0 && point.y >= 0 && point.x <= handle.width && point.y <= handle.height
                        const sx = handle.x + point.x
                        const sy = handle.y + point.y
                        const hr = handle.record?.wrapHorizontalRect
                        const vr = handle.record?.wrapVerticalRect
                        const inH = hr && sx >= hr.x - 3 && sx <= hr.x + hr.width + 3 && sy >= hr.y - 3 && sy <= hr.y + hr.height + 3
                        const inV = vr && sx >= vr.x - 3 && sx <= vr.x + vr.width + 3 && sy >= vr.y - 3 && sy <= vr.y + vr.height + 3
                        return Boolean(inH || inV)
                    }
                }
                property bool deferCollapse: false
                property bool movedBeyondThreshold: false
                property real pressRootX: 0
                property real pressRootY: 0
                onPressed:mouse=>{
                    const ctrl=!!(mouse.modifiers & Qt.ControlModifier)
                    const shift=!!(mouse.modifiers & Qt.ShiftModifier)
                    const grp = handle.ownerGroup
                    const inSameGroupInnerMode = !ctrl && !shift && grp !== null
                        && !root.isWholeGroupSelected(grp)
                        && (grp.memberIds ?? []).some(id => root.targetIds.includes(id))
                    // Do not collapse an existing multi-selection on mouse-down:
                    // that destroys the group before checkedGroupMove can drag it.
                    deferCollapse=ModuleSelection.deferCollapseOnPress(root.targetIds,
                        handle.modelData,ctrl,shift)
                    movedBeyondThreshold=false
                    const point=mapToItem(root,mouse.x,mouse.y)
                    pressRootX=point.x
                    pressRootY=point.y
                    if(!deferCollapse) {
                        if(!ctrl && !shift && grp !== null && !inSameGroupInnerMode)
                            root.selectGroup(grp.memberIds)
                        else
                            root.select(handle.modelData,ctrl,shift)
                    }
                    handle.forceActiveFocus()
                    if(!ctrl && !shift)
                        root.startDrag(handle.modelData,point.x,point.y)
                    if(handle.record?.locked)root.feedback="Unlock this module before moving it"
                }
                onReleased:mouse=>{
                    root.endDrag()
                    if(deferCollapse && !movedBeyondThreshold)
                        root.select(handle.modelData)
                    deferCollapse=false
                    movedBeyondThreshold=false
                }
                onCanceled:{
                    root.endDrag()
                    deferCollapse=false
                    movedBeyondThreshold=false
                }
                onPositionChanged: mouse => {
                    if (!pressed || !root._dragging) return
                    const point = mapToItem(root,mouse.x,mouse.y)
                    if(!movedBeyondThreshold) {
                        const delta=Math.hypot(point.x-pressRootX,point.y-pressRootY)
                        if(delta<Math.max(6,8*Appearance.fontSizeScale))return
                        movedBeyondThreshold=true
                    }
                    root._pendingPointerDrag = {
                        id: handle.modelData,
                        x: point.x,
                        y: point.y,
                        snap: !(mouse.modifiers & Qt.ShiftModifier)
                    }
                }
            }
        }
    }
    Repeater {
        model: root.guides
        Item {
            required property var modelData
            visible: !root.rulerEnabled && (!modelData.kind || modelData.kind === "line")
            anchors.fill: parent
            Rectangle {
                x: modelData.horizontal ? Number(modelData.along ?? 0) : 0
                y: modelData.horizontal ? 0 : Number(modelData.along ?? 0)
                width: modelData.horizontal ? 1 : root.width
                height: modelData.horizontal ? root.height : 1
                color: AbyssStyle.accent; opacity: .6
            }
            AbyssLabel {
                text: modelData.label ?? ""
                x: modelData.horizontal ? Number(modelData.along ?? 0)+8 : root.width/2
                y: modelData.horizontal ? 76 : Number(modelData.along ?? 0)+8
                color: AbyssStyle.accent
            }
        }
    }
    // Dragged-module ghost chip + circular hold-to-detach loading ring shown
    // beside it when pulling a selected inner member outside its group module.
    Rectangle {
        id: groupDetachGhost
        objectName: "abyssGroupDetachGhost"
        z: 44
        visible: root.visible && root._dragging && root._innerGroupDrag && root._detachHoldActive
        height: Math.round(32 * Appearance.fontSizeScale)
        width: Math.min(Math.round(180 * Appearance.fontSizeScale), Math.max(Math.round(76 * Appearance.fontSizeScale), ghostRow.implicitWidth + Math.round(20 * Appearance.fontSizeScale)))
        radius: root._innerGroupDragInfo?.detached === true ? height * 0.5 : Math.round(10 * Appearance.fontSizeScale)
        color: Qt.alpha(Appearance.colors.colSurfaceContainerHighest, 0.92)
        border.width: 1.5
        border.color: Qt.alpha(AbyssStyle.accent, 0.78)
        clip: true
        readonly property real _ringGap: Math.round(8 * Appearance.fontSizeScale)
        readonly property real _safeClearCross: Math.round(24 * Appearance.fontSizeScale)
        x: {
            const info = root._innerGroupDragInfo
            let targetX = Math.round(root._detachRingX - width * 0.5)
            if (info && !info.horizontal) {
                const centerX = Number(info.x ?? 0) + Number(info.width ?? 0) * 0.5
                if (root._detachRingX >= centerX)
                    targetX = Math.max(targetX, Math.round(Number(info.x ?? 0) + Number(info.width ?? 0) + _safeClearCross))
                else
                    targetX = Math.min(targetX, Math.round(Number(info.x ?? 0) - _safeClearCross - width))
            }
            return Math.max(12, Math.min(root.width - width - 12, targetX))
        }
        y: {
            const info = root._innerGroupDragInfo
            let targetY = Math.round(root._detachRingY - height * 0.5)
            if (info && info.horizontal) {
                const centerY = Number(info.y ?? 0) + Number(info.height ?? 0) * 0.5
                if (root._detachRingY >= centerY)
                    targetY = Math.max(targetY, Math.round(Number(info.y ?? 0) + Number(info.height ?? 0) + _safeClearCross))
                else
                    targetY = Math.min(targetY, Math.round(Number(info.y ?? 0) - _safeClearCross - height))
            }
            return Math.max(12, Math.min(root.height - height - 12, targetY))
        }

        Row {
            id: ghostRow
            anchors.centerIn: parent
            spacing: Math.round(6 * Appearance.fontSizeScale)

            MaterialSymbol {
                anchors.verticalCenter: parent.verticalCenter
                text: root.moduleGlyph(root._detachMemberKind)
                iconSize: Math.round(14 * Appearance.fontSizeScale)
                color: AbyssStyle.accent
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Math.round(136 * Appearance.fontSizeScale))
                text: Placement.label(root._detachMemberKind)
                font.pixelSize: Math.round(11 * Appearance.fontSizeScale)
                font.weight: Font.Medium
                color: Appearance.colors.colOnLayer1
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }
    Item {
        id: groupDetachRing
        objectName: "abyssGroupDetachRing"
        z: 45
        visible: groupDetachGhost.visible
        width: Math.round(32 * Appearance.fontSizeScale)
        height: width
        readonly property real _rightX: groupDetachGhost.x + groupDetachGhost.width + groupDetachGhost._ringGap
        readonly property real _leftX: groupDetachGhost.x - width - groupDetachGhost._ringGap
        x: (_rightX + width <= root.width - 12)
            ? _rightX
            : Math.max(12, _leftX)
        y: Math.max(12, Math.min(root.height - height - 12,
            Math.round(groupDetachGhost.y + (groupDetachGhost.height - height) * 0.5)))

        Rectangle {
            anchors.fill: parent
            radius: width * 0.5
            color: Qt.alpha(Appearance.colors.colSurfaceContainerHighest, 0.94)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.45)
        }

        Shape {
            anchors.fill: parent
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: "transparent"
                strokeWidth: 3
                strokeColor: Qt.alpha(AbyssStyle.accent, 0.22)
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: groupDetachRing.width * 0.5
                    centerY: groupDetachRing.height * 0.5
                    radiusX: groupDetachRing.width * 0.5 - 4
                    radiusY: groupDetachRing.height * 0.5 - 4
                    startAngle: -90
                    sweepAngle: 360
                }
            }

            ShapePath {
                fillColor: "transparent"
                strokeWidth: 3
                strokeColor: AbyssStyle.accent
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: groupDetachRing.width * 0.5
                    centerY: groupDetachRing.height * 0.5
                    radiusX: groupDetachRing.width * 0.5 - 4
                    radiusY: groupDetachRing.height * 0.5 - 4
                    startAngle: -90
                    sweepAngle: Math.max(2, Math.min(360, root._detachHoldProgress * 360))
                }
            }
        }

        MaterialSymbol {
            anchors.centerIn: parent
            text: "link_off"
            iconSize: Math.round(14 * Appearance.fontSizeScale)
            color: AbyssStyle.accent
        }
    }
    // Drag-away / push-to-edge Island Module conversion ghost + circular rotating timing ring.
    Rectangle {
        id: islandHoldGhost
        objectName: "abyssIslandHoldGhost"
        z: 46
        visible: root.visible && root._dragging && root._islandHoldActive && !root._innerGroupDrag
        readonly property bool isDetachMode: root._islandHoldMode === "detach"
        readonly property int targetCount: (root._islandHoldIds ?? []).length
        readonly property string primaryKind: {
            const ids = root._islandHoldIds ?? []
            const p = ids.length ? root.draft.find(item => item && item.id === ids[0]) : null
            return String(p?.kind ?? "")
        }
        readonly property real _ringGap: Math.round(8 * Appearance.fontSizeScale)
        height: Math.round(32 * Appearance.fontSizeScale)
        width: Math.min(Math.round(200 * Appearance.fontSizeScale), Math.max(Math.round(92 * Appearance.fontSizeScale), islandGhostRow.implicitWidth + Math.round(20 * Appearance.fontSizeScale)))
        radius: isDetachMode ? height * 0.5 : Math.round(10 * Appearance.fontSizeScale)
        color: Qt.alpha(Appearance.colors.colSurfaceContainerHighest, 0.94)
        border.width: 1.5
        border.color: Qt.alpha(AbyssStyle.accent, 0.82)
        clip: true
        x: Math.max(12, Math.min(root.width - width - 12, Math.round(root._islandRingX - width * 0.5)))
        y: {
            const offset = isDetachMode ? Math.round(-height - 14 * Appearance.fontSizeScale) : Math.round(18 * Appearance.fontSizeScale)
            const rawY = root._islandRingY + offset
            if (rawY < 12)
                return Math.min(root.height - height - 12, Math.round(root._islandRingY + 18 * Appearance.fontSizeScale))
            if (rawY + height > root.height - 12)
                return Math.max(12, Math.round(root._islandRingY - height - 18 * Appearance.fontSizeScale))
            return Math.round(rawY)
        }

        Row {
            id: islandGhostRow
            anchors.centerIn: parent
            spacing: Math.round(6 * Appearance.fontSizeScale)

            MaterialSymbol {
                anchors.verticalCenter: parent.verticalCenter
                text: islandHoldGhost.isDetachMode ? "buttons_alt" : "dock_to_bottom"
                iconSize: Math.round(14 * Appearance.fontSizeScale)
                color: AbyssStyle.accent
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Math.round(152 * Appearance.fontSizeScale))
                text: (islandHoldGhost.targetCount > 1
                    ? Translation.tr("%1 modules").arg(islandHoldGhost.targetCount)
                    : Placement.label(islandHoldGhost.primaryKind))
                    + " · " + (islandHoldGhost.isDetachMode ? Translation.tr("Island") : Translation.tr("Edge"))
                font.pixelSize: Math.round(11 * Appearance.fontSizeScale)
                font.weight: Font.Medium
                color: Appearance.colors.colOnLayer1
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
    }
    Item {
        id: islandHoldRing
        objectName: "abyssIslandHoldRing"
        z: 47
        visible: islandHoldGhost.visible
        width: Math.round(34 * Appearance.fontSizeScale)
        height: width
        readonly property real _rightX: islandHoldGhost.x + islandHoldGhost.width + islandHoldGhost._ringGap
        readonly property real _leftX: islandHoldGhost.x - width - islandHoldGhost._ringGap
        x: (_rightX + width <= root.width - 12)
            ? _rightX
            : Math.max(12, _leftX)
        y: Math.max(12, Math.min(root.height - height - 12,
            Math.round(islandHoldGhost.y + (islandHoldGhost.height - height) * 0.5)))

        Rectangle {
            anchors.fill: parent
            radius: width * 0.5
            color: Qt.alpha(Appearance.colors.colSurfaceContainerHighest, 0.95)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.45)
        }

        Shape {
            anchors.fill: parent
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                fillColor: "transparent"
                strokeWidth: 3
                strokeColor: Qt.alpha(AbyssStyle.accent, 0.22)
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: islandHoldRing.width * 0.5
                    centerY: islandHoldRing.height * 0.5
                    radiusX: islandHoldRing.width * 0.5 - 4
                    radiusY: islandHoldRing.height * 0.5 - 4
                    startAngle: -90
                    sweepAngle: 360
                }
            }

            ShapePath {
                fillColor: "transparent"
                strokeWidth: 3
                strokeColor: AbyssStyle.accent
                capStyle: ShapePath.RoundCap
                PathAngleArc {
                    centerX: islandHoldRing.width * 0.5
                    centerY: islandHoldRing.height * 0.5
                    radiusX: islandHoldRing.width * 0.5 - 4
                    radiusY: islandHoldRing.height * 0.5 - 4
                    startAngle: -90
                    sweepAngle: Math.max(4, Math.min(360, root._islandHoldProgress * 360))
                }
            }
        }

        Item {
            id: islandHoldSpinnerAccent
            objectName: "abyssIslandHoldSpinner"
            anchors.fill: parent
            visible: islandHoldRing.visible && Appearance.animationsEnabled && !AbyssRenderPolicy.powerSaver
            property real spinDeg: 0
            rotation: spinDeg
            NumberAnimation on spinDeg {
                running: islandHoldSpinnerAccent.visible
                from: 0
                to: 360
                duration: 850
                loops: Animation.Infinite
            }
            Rectangle {
                width: Math.max(4, Math.round(4.5 * Appearance.fontSizeScale))
                height: width
                radius: width * 0.5
                x: (parent.width - width) * 0.5
                y: 1.5
                color: AbyssStyle.accent
            }
        }

        MaterialSymbol {
            anchors.centerIn: parent
            text: islandHoldGhost.isDetachMode ? "buttons_alt" : "dock_to_bottom"
            iconSize: Math.round(14 * Appearance.fontSizeScale)
            color: AbyssStyle.accent
        }
    }
    AbyssLayoutRuler {
        id: layoutRuler
        objectName: "abyssLayoutRuler"
        editorVisible: root.visible
        rulerEnabled: root.rulerEnabled
        activeEdge: root.editingEdge
        guides: root.editingPopups ? [] : root.guides
        records: root.moduleLayer?.layoutRecords ?? root.moduleLayer?.renderedRecords ?? []
        groups: root.editingPopups ? [] : root.editorGroups
        targetIds: root.editingPopups ? [] : root.targetIds
        edgeThickness: Placement.edgeThickness(root.draftOptions, root.editingEdge, AbyssStyle.perimeterThickness)
    }
    // Anchor hints paint only; the work area remains click-through in edit mode.
    // The hint for the Edge that owns the editor must stay outside its body,
    // otherwise it reads like part of the control surface.
    Repeater {
        model: ["top","right","bottom","left"]
        AbyssLabel {
            objectName: "abyssEdgeHint_" + modelData
            required property string modelData
            readonly property var editorSurface: editorBody.record?.surface ?? null
            readonly property bool editorEdge: !root.externallyDocked && modelData === root.toolbarEdge
            readonly property bool previewOnEdge: root.editingPopups && previewBody.open && modelData === previewBody.edge
            readonly property rect previewRect: {
                if (!root.editingPopups || !previewBody.open)
                    return Qt.rect(0, 0, 0, 0)
                if (previewBody.floatingPopup)
                    return previewBody.floatingCardRect
                const surf = previewBody.record?.surface
                return surf ? Qt.rect(surf.x, surf.y, surf.width, surf.height) : Qt.rect(0, 0, 0, 0)
            }
            readonly property var hintPlacement: root.visible
                ? root.resolveEdgeHintPlacement(
                    modelData,
                    width > 0 ? width : implicitWidth,
                    height > 0 ? height : implicitHeight,
                    editorSurface,
                    editorEdge,
                    previewRect)
                : ({ visible: false, x: 0, y: 0 })
            readonly property bool overlapsPreview: previewRect.width > 0 && previewRect.height > 0
                && hintPlacement.x < previewRect.x + previewRect.width + 8
                && hintPlacement.x + width > previewRect.x - 8
                && hintPlacement.y < previewRect.y + previewRect.height + 8
                && hintPlacement.y + height > previewRect.y - 8
            // These decorative hints compete with modules/controls on a tiny
            // output, with the active popup/OSD preview on its own edge, and
            // dynamically dodge live OSDs/modules/companion when space exists.
            visible: root.visible && root.width >= 520 && root.height >= 420 && !previewOnEdge && !overlapsPreview && hintPlacement.visible
            text: modelData.toUpperCase()
            opacity: .55
            x: hintPlacement.x
            y: hintPlacement.y
            Behavior on x {
                enabled: Appearance.animationsEnabled && !AbyssRenderPolicy.powerSaver && root.visible
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }
            Behavior on y {
                enabled: Appearance.animationsEnabled && !AbyssRenderPolicy.powerSaver && root.visible
                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
            }
        }
    }
    AbyssBodyHost {
        id: editorBody
        z: 30
        anchors.fill: parent
        edge: root.toolbarEdge
        identity: "edgeEditor"
        objectName: "abyssEdgeEditorBody"
        // Fit the actual control rows instead of applying the compact popup's
        // 42% depth cap, which can clip the final controls on narrow outputs.
        largeSurface: true
        outputName: root.outputName
        controller: root.controller
        edgeInsets: root.edgeInsets
        open: root.visible && !root.externallyDocked
        padding: root.useHorizontalDock
            ? 8 * Appearance.fontSizeScale : AbyssStyle.contentPadding
        // Horizontal Edges use the familiar wide control strip. If both are
        // busy, the same editor can move to a side Edge with a deeper body and
        // a long vertical span instead of covering the module being edited.
        span: root.toolbarOnHorizontalEdge
            ? (root.useHorizontalDock
                ? Math.min(root.width-48,root.dockToolbarSpan)
                : Math.min(root.width-48,root.editingPopups
                    ? root.ipcToolbarSpan : root.moduleToolbarSpan))
            : Math.min(root.height-48,toolbar.implicitHeight+padding*2)
        along: ((root.toolbarOnHorizontalEdge ? root.width : root.height)-span)/2
        depth: root.toolbarOnHorizontalEdge
            ? Math.min(Math.max(80,root.height*.65),toolbar.implicitHeight+padding*2)
            : Math.min(root.width-48,260*Appearance.fontSizeScale)
        embeddedItem: toolbar
    }
    AbyssBodyHost {
        id:previewBody;anchors.fill:parent;identity:"editorPreview";outputName:root.outputName
        readonly property bool _isOsdPreview: root.previewKind === "osd" || Presentation.osds.includes(root.previewKind)
        readonly property bool _supportsIslandFloatPreview: previewBody._isOsdPreview
            || root.previewKind === "polkit"
            || root.previewKind === "notifications"
        controller:root.controller;placementPriority:-2;largeSurface:!previewBody._isOsdPreview
        padding: previewBody._isOsdPreview ? 10 : AbyssStyle.contentPadding
        open:root.visible && root.editingPopups
        contentKind:root.previewKind;source:"content/AbyssLayoutPreview.qml"
        edge:Presentation.edge(root.previewPosition,root.moduleLayer.edge)
        joinedEdge: previewBody.floatingPopup ? "" : Presentation.joinedEdge(root.previewKind,
            root.previewPosition,edge,along,span,root.width,root.height)
        readonly property real _placedAlong: Geometry.clampedPanelAlong(root.width, root.height, root.edgeInsets ?? ({left: 0, top: 0, right: 0, bottom: 0}), edge, along, span, padding)
        edgeInsets:Placement.clearanceInsets(root.edgeInsets,root.moduleLayer?.clearanceDeformations ?? [],edge,_placedAlong,span)
        readonly property var _detachedOverlapRect: previewBody._supportsIslandFloatPreview && root.moduleLayer
            ? Placement.detachedIslandOverlapRect(
                root.moduleLayer.layoutRecords ?? root.moduleLayer.baseRenderedRecords ?? [],
                edge, _placedAlong, span, root.width, root.height,
                Object.assign({}, root.draftOptions, { editing: true }))
            : null
        floatingPopup: previewBody._detachedOverlapRect !== null
        connectionSourceRect: previewBody._detachedOverlapRect
            ? Qt.rect(
                previewBody._detachedOverlapRect.anchorX ?? previewBody._detachedOverlapRect.x,
                previewBody._detachedOverlapRect.anchorY ?? previewBody._detachedOverlapRect.y,
                previewBody._detachedOverlapRect.anchorWidth ?? previewBody._detachedOverlapRect.width,
                previewBody._detachedOverlapRect.anchorHeight ?? previewBody._detachedOverlapRect.height)
            : Qt.rect(0, 0, 0, 0)
        connectionPillRect: previewBody._detachedOverlapRect
            ? Qt.rect(previewBody._detachedOverlapRect.x, previewBody._detachedOverlapRect.y, previewBody._detachedOverlapRect.width, previewBody._detachedOverlapRect.height)
            : Qt.rect(0, 0, 0, 0)
        readonly property real _previewDesiredWidth: (contentItem.item?.desiredWidth ?? 0) > 0
            ? contentItem.item.desiredWidth
            : (previewBody._isOsdPreview ? Appearance.sizes.osdWidth : 390)
        readonly property real _previewDesiredHeight: (contentItem.item?.desiredHeight ?? 0) > 0
            ? contentItem.item.desiredHeight
            : (previewBody._isOsdPreview ? 48 : 120)
        span: (["top","bottom"].includes(edge) ? _previewDesiredWidth : _previewDesiredHeight) + padding * 2
        depth: (["top","bottom"].includes(edge) ? _previewDesiredHeight : _previewDesiredWidth) + padding * 2
        along:Presentation.along(root.previewPosition,edge,span,root.width,root.height,
            ((["top","bottom"].includes(edge) ? root.width : root.height)-span)/2,root.edgeInsets)
        MouseArea {
            parent:previewBody.contentParent;anchors.fill:parent
            cursorShape:pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onPositionChanged:mouse=> { if(pressed) { const point=mapToItem(root,mouse.x,mouse.y);root.movePreview(point.x,point.y) } }
        }
    }
    Item {
        id:companionMannequin
        objectName:"abyssCompanionMannequin"
        z:2
        visible:root._desktopChromeVisible && !root.editingPopups && root.width>=240 && root.height>=200
        property bool customModelPresent:false
        readonly property real companionScale:Math.max(0.65,Math.min(1.5,Number(Config.options?.abyss?.companion?.size) || 1))
        readonly property bool horizontalEdge:["top","bottom"].includes(root.companionDraftEdge)
        width:(horizontalEdge ? 112 : 98)*companionScale
        height:(horizontalEdge ? 98 : 112)*companionScale
        readonly property real axisExtent:Math.max(1,horizontalEdge ? root.width : root.height)
        readonly property real axisSpan:horizontalEdge ? width : height
        readonly property real startInset:Math.max(12,((horizontalEdge ? root.edgeInsets?.left : root.edgeInsets?.top) ?? 0)+12)
        readonly property real endInset:Math.max(12,((horizontalEdge ? root.edgeInsets?.right : root.edgeInsets?.bottom) ?? 0)+12)
        readonly property real alongCoordinate:Math.max(startInset,Math.min(Math.max(startInset,axisExtent-axisSpan-endInset),axisExtent*root.companionDraftAlong-axisSpan/2))
        readonly property real normalCoordinate:root.companionDraftEdge==="top"
            ? Math.max(2,root.edgeInsets?.top ?? 0)
            : root.companionDraftEdge==="bottom"
            ? Math.max(2,root.height-(root.edgeInsets?.bottom ?? 0)-height)
            : root.companionDraftEdge==="left"
            ? Math.max(2,root.edgeInsets?.left ?? 0)
            : Math.max(2,root.width-(root.edgeInsets?.right ?? 0)-width)
        x:horizontalEdge ? alongCoordinate : normalCoordinate
        y:horizontalEdge ? normalCoordinate : alongCoordinate
        function invalidateCompanionRegion(): void {if(companionMannequinRegion)companionMannequinRegion.changed()}
        Connections {
            target: root
            function onStageCardScaleChanged(): void { companionMannequin.invalidateCompanionRegion() }
            function onStageCardXChanged(): void { companionMannequin.invalidateCompanionRegion() }
            function onStageCardYChanged(): void { companionMannequin.invalidateCompanionRegion() }
        }
        onXChanged:invalidateCompanionRegion();onYChanged:invalidateCompanionRegion()
        onWidthChanged:invalidateCompanionRegion();onHeightChanged:invalidateCompanionRegion()
        onVisibleChanged:invalidateCompanionRegion()
        Accessible.role:Accessible.Button
        Accessible.name:"Companion primary position · "+root.companionDraftEdge
        Rectangle {
            anchors.fill:parent;anchors.margins:-2
            radius:14
            color:Qt.alpha(AbyssStyle.accent,companionDragArea.pressed ? .24 : companionDragArea.containsMouse ? .16 : .09)
            border.width:companionDragArea.pressed ? 2 : 1
            border.color:Qt.alpha(AbyssStyle.accent,companionDragArea.pressed ? .92 : .65)
        }
        Item {
            id:companionSilhouette
            visible:!companionMannequin.customModelPresent
            anchors.centerIn:parent
            anchors.verticalCenterOffset:root.companionDraftEdge==="top" ? -9 : 9
            width:Math.min(56*companionMannequin.companionScale,Math.max(24,companionMannequin.width-12))
            height:Math.min(64*companionMannequin.companionScale,Math.max(24,companionMannequin.height-26))
            rotation:root.companionDraftEdge==="top" ? 180 : root.companionDraftEdge==="left" ? 90 : root.companionDraftEdge==="right" ? -90 : 0
            Rectangle {
                anchors.horizontalCenter:parent.horizontalCenter
                anchors.bottom:parent.bottom
                width:parent.width*.84
                height:parent.height*.78
                radius:width*.48
                color:Qt.alpha(AbyssStyle.accent,.28)
                border.width:1.5
                border.color:Qt.alpha(AbyssStyle.accent,.82)
                Row {
                    anchors.centerIn:parent
                    spacing:8*companionMannequin.companionScale
                    Rectangle { width:5*companionMannequin.companionScale; height:8*companionMannequin.companionScale; radius:width/2; color:Appearance.m3colors.darkmode ? AbyssStyle.textColor : "#000000" }
                    Rectangle { width:5*companionMannequin.companionScale; height:8*companionMannequin.companionScale; radius:width/2; color:Appearance.m3colors.darkmode ? AbyssStyle.textColor : "#000000" }
                }
            }
        }
        Rectangle {
            z:10
            anchors.horizontalCenter:parent.horizontalCenter
            y:root.companionDraftEdge==="top" ? parent.height-height-2 : 2
            width:companionBadgeRow.implicitWidth+10
            height:18
            radius:9
            color:Qt.alpha(AbyssStyle.surfaceDeep,.88)
            border.width:1
            border.color:Qt.alpha(AbyssStyle.accent,.55)
            Row {
                id:companionBadgeRow
                anchors.centerIn:parent
                spacing:3
                MaterialSymbol {
                    anchors.verticalCenter:parent.verticalCenter
                    text:"open_with"
                    iconSize:11
                    color:AbyssStyle.accent
                }
                AbyssLabel {
                    anchors.verticalCenter:parent.verticalCenter
                    text:"Companion"
                    font.pixelSize:9*Appearance.fontSizeScale
                    font.bold:true
                }
            }
        }
        MouseArea {
            id:companionDragArea
            z:20
            objectName:"abyssCompanionMannequinDrag"
            anchors.fill:parent
            hoverEnabled:true
            cursorShape:pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            onPressed: {
                root.rememberHistory()
                root._draggingCompanion=true
                root.editingEdge=root.companionDraftEdge
            }
            onPositionChanged:mouse=> {
                if(!pressed || !root._draggingCompanion) return
                const point=mapToItem(root,mouse.x,mouse.y)
                root.moveCompanion(point.x,point.y)
            }
            onReleased: {
                root._draggingCompanion=false
                root.queueHistory()
            }
            onCanceled: {
                root._draggingCompanion=false
                root.queueHistory()
            }
        }
    }
    readonly property Region companionMannequinRegion: Region {
        readonly property real _pad: root.stageCardScale < 0.999 ? 4 : 0
        x: Math.floor(root.stageCardX + companionMannequin.x * root.stageCardScale - _pad)
        y: Math.floor(root.stageCardY + companionMannequin.y * root.stageCardScale - _pad)
        width: root.editingPopups || !companionMannequin.visible
            ? 0
            : Math.max(0, Math.ceil(root.stageCardX + (companionMannequin.x + companionMannequin.width) * root.stageCardScale + _pad) - x)
        height: root.editingPopups || !companionMannequin.visible
            ? 0
            : Math.max(0, Math.ceil(root.stageCardY + (companionMannequin.y + companionMannequin.height) * root.stageCardScale + _pad) - y)
    }
    readonly property rect companionMannequinRect: companionMannequin.visible
        ? Qt.rect(companionMannequin.x, companionMannequin.y, companionMannequin.width, companionMannequin.height)
        : Qt.rect(0, 0, 0, 0)
    readonly property rect previewRect: (root.editingPopups && previewBody.inputBounds.width > 0 && previewBody.inputBounds.height > 0)
        ? previewBody.inputBounds
        : Qt.rect(0, 0, 0, 0)
    readonly property rect editorBodyRect: (!root.externallyDocked && editorBody.open && editorBody.inputBounds.width > 0 && editorBody.inputBounds.height > 0)
        ? editorBody.inputBounds
        : Qt.rect(0, 0, 0, 0)
    readonly property Region previewRegion: Region {
        x: Math.floor(root.stageCardX + previewBody.inputBounds.x * root.stageCardScale)
        y: Math.floor(root.stageCardY + previewBody.inputBounds.y * root.stageCardScale)
        width: previewBody.inputBounds.width > 0
            ? Math.max(0, Math.ceil(root.stageCardX + (previewBody.inputBounds.x + previewBody.inputBounds.width) * root.stageCardScale) - x)
            : 0
        height: previewBody.inputBounds.height > 0
            ? Math.max(0, Math.ceil(root.stageCardY + (previewBody.inputBounds.y + previewBody.inputBounds.height) * root.stageCardScale) - y)
            : 0
    }
    Connections {
        target: previewBody
        function onInputBoundsChanged(): void { if (previewRegion) previewRegion.changed() }
    }
    Connections {
        target: root
        function onStageCardScaleChanged(): void { if (previewRegion) previewRegion.changed() }
        function onStageCardXChanged(): void { if (previewRegion) previewRegion.changed() }
        function onStageCardYChanged(): void { if (previewRegion) previewRegion.changed() }
    }
    readonly property Region toolbarRegion: Region { item: toolbar }
    readonly property Region ipcKindRegion: Region { item:previewPositions.compactKindCombo.popup.contentItem; width:previewPositions.compactKindCombo.popup.visible ? previewPositions.compactKindCombo.popup.contentItem.width : 0 }
    readonly property Region ipcOutputRegion: Region { item: toolbarColumn.ipcOutputChoice?.popup?.contentItem ?? null; width: toolbarColumn.ipcOutputChoice?.popup?.visible ? toolbarColumn.ipcOutputChoice.popup.contentItem.width : 0 }
    readonly property Region paletteRegion: Region { item: toolbarColumn.palette?.popup?.contentItem ?? null; width: toolbarColumn.palette?.popup?.visible ? toolbarColumn.palette.popup.contentItem.width : 0 }
    readonly property Region edgeRegion: Region { item: toolbarColumn.edgeChoice?.popup?.contentItem ?? null; width: toolbarColumn.edgeChoice?.popup?.visible ? toolbarColumn.edgeChoice.popup.contentItem.width : 0 }
    readonly property Region alignmentRegion: Region { item: toolbarColumn.alignmentChoice?.popup?.contentItem ?? null; width: toolbarColumn.alignmentChoice?.popup?.visible ? toolbarColumn.alignmentChoice.popup.contentItem.width : 0 }
    readonly property Region dockPaletteRegion: Region { item: dockPalette.popup.contentItem; width: dockPalette.popup.visible ? dockPalette.popup.contentItem.width : 0 }
    readonly property Region dockAlignmentRegion: Region { item: dockAlignmentChoice.popup.contentItem; width: dockAlignmentChoice.popup.visible ? dockAlignmentChoice.popup.contentItem.width : 0 }
    readonly property Region dockCavaStyleRegion: Region { item: dockCavaStyleChoice.popup.contentItem; width: dockCavaStyleChoice.popup.visible ? dockCavaStyleChoice.popup.contentItem.width : 0 }
    readonly property Region fallbackCavaStyleRegion: Region { item: toolbarColumn.fallbackCavaStyleChoice?.popup?.contentItem ?? null; width: toolbarColumn.fallbackCavaStyleChoice?.popup?.visible ? toolbarColumn.fallbackCavaStyleChoice.popup.contentItem.width : 0 }
    readonly property Region dockIpcOutputRegion: Region { item: dockIpcOutputChoice.popup.contentItem; width: dockIpcOutputChoice.popup.visible ? dockIpcOutputChoice.popup.contentItem.width : 0 }
    readonly property Region fallbackPresetRegion: Region { item: toolbarColumn.fallbackPresetChoice?.popup?.contentItem ?? null; width: toolbarColumn.fallbackPresetChoice?.popup?.visible ? toolbarColumn.fallbackPresetChoice.popup.contentItem.width : 0 }
    readonly property var externalPopupRegions: [paletteRegion, ipcKindRegion, ipcOutputRegion, edgeRegion, alignmentRegion, dockPaletteRegion, dockAlignmentRegion, dockCavaStyleRegion, fallbackCavaStyleRegion, dockIpcOutputRegion, fallbackPresetRegion]
    readonly property var regions: inputRegions.concat(root.externallyDocked ? [] : [toolbarRegion], externalPopupRegions, [previewRegion, companionMannequinRegion], (root.editingPopups || root.splitSideDocks) ? previewPositions.inputRegions : [])

    Item {
        id: leftPopupsDockSurface
        objectName: "abyssLeftPopupsDock"
        parent: root
        visible: false
        enabled: false
        x: 0
        y: 0
        width: 0
        height: 0
    }

    Item {
        id: rightEdgeDockSurface
        objectName: "abyssRightEdgeDock"
        parent: root.splitSideDocks ? root.externalRightDockParent : root
        visible: root.splitSideDocks && (root.visible || (root.externalRightDockParent?.visible ?? false))
        enabled: root.visible && root.splitSideDocks
        x: 0
        y: 0
        width: root.splitSideDocks ? (root.externalRightDockParent?.width ?? root.desiredRightDockWidth) : 0
        height: root.splitSideDocks ? (root.externalRightDockParent?.height ?? root.desiredRightDockHeight) : 0
        clip: true

        // Minimized Right Dock Rail (44px wide)
        Item {
            id: rightMinimizedRail
            objectName: "abyssRightMinimizedRail"
            anchors.fill: parent
            visible: !root.rightDockExpanded

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: GlobalStates.toggleStageDock("right")
            }

            Column {
                anchors.centerIn: parent
                spacing: 8

                Rectangle {
                    id: rightExpandPill
                    objectName: "abyssRightDockExpandButton"
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 30
                    height: 30
                    radius: 15
                    color: rightExpandMouse.containsMouse
                        ? Appearance.colors.colLayer2Hover
                        : Qt.alpha(Appearance.colors.colLayer2, 0.72)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "keyboard_arrow_left"
                        iconSize: 18
                        color: Appearance.colors.colOnLayer1
                    }
                    MouseArea {
                        id: rightExpandMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: GlobalStates.toggleStageDock("right")
                    }
                    StyledToolTip {
                        position: "left"
                        extraVisibleCondition: rightExpandMouse.containsMouse
                        text: Translation.tr("Expand Screen Edge & Popups panel")
                    }
                }

                MaterialSymbol {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: root.rightDockTab === "popups" ? "open_in_new" : (root.rightDockTab === "module" ? "tune" : "border_outer")
                    iconSize: 18
                    color: Appearance.colors.colPrimary
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.max(26, rightRailTagLbl.implicitWidth + 8)
                    height: 18
                    radius: 9
                    color: Appearance.colors.colPrimaryContainer
                    StyledText {
                        id: rightRailTagLbl
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: root.rightDockTab === "popups"
                            ? "POP"
                            : (root.rightDockTab === "module"
                                ? "MOD"
                                : (root.editingEdge === "bottom" ? "BTM" : root.editingEdge.toUpperCase()))
                        font.pixelSize: 8 * Appearance.fontSizeScale
                        font.weight: Font.DemiBold
                        color: ColorUtils.ensureReadable(
                            Appearance.colors.colOnPrimaryContainer,
                            Appearance.colors.colPrimaryContainer,
                            5.0
                        )
                    }
                }
            }
        }

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: root.splitSideDocks ? 6 : 10
            spacing: (root.splitSideDocks ? 6 : 8) * Appearance.fontSizeScale
            visible: root.rightDockExpanded

            // Unified Right Dock segmented switcher + Minimize button
            RowLayout {
                id: rightEdgeDockHeaderRow
                Layout.fillWidth: true
                spacing: 5

                Rectangle {
                    id: rightEdgeDockHeader
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: 30 * Appearance.fontSizeScale
                    radius: 15
                    color: Qt.alpha(Appearance.colors.colLayer3, 0.56)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 2
                        spacing: 2

                        Rectangle {
                            id: rightEdgeTabPill
                            objectName: root.splitSideDocks ? "abyssEditorEdgeMode" : ""
                            readonly property bool selected: root.rightDockTab === "edge"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            radius: 13
                            color: selected
                                ? Appearance.colors.colPrimaryContainer
                                : (rightEdgeTabMouse.containsMouse
                                    ? Qt.alpha(Appearance.colors.colOnLayer1, 0.08)
                                    : "transparent")

                            Row {
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, Math.max(0, rightEdgeTabPill.width - 8))
                                spacing: 4

                                MaterialSymbol {
                                    visible: rightEdgeTabPill.width >= 66 * Appearance.fontSizeScale
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "border_outer"
                                    iconSize: 13 * Appearance.fontSizeScale
                                    color: rightEdgeTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colSubtext
                                }

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, Math.max(0, rightEdgeTabPill.width - 8))
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: Translation.tr("Edge")
                                    font.pixelSize: 10 * Appearance.fontSizeScale
                                    font.weight: rightEdgeTabPill.selected ? Font.DemiBold : Font.Medium
                                    color: rightEdgeTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colSubtext
                                }
                            }

                            MouseArea {
                                id: rightEdgeTabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.rightDockTab = "edge"
                                    root._autoSwitchedToModuleTab = false
                                    if (root.editingPopups)
                                        root.editingPopups = false
                                }
                            }
                        }

                        Rectangle {
                            id: rightModuleTabPill
                            objectName: root.splitSideDocks ? "abyssEditorRightModuleTab" : ""
                            readonly property bool selected: root.rightDockTab === "module"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            radius: 13
                            color: selected
                                ? Appearance.colors.colPrimaryContainer
                                : (rightModuleTabMouse.containsMouse
                                    ? Qt.alpha(Appearance.colors.colOnLayer1, 0.08)
                                    : "transparent")

                            Row {
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, Math.max(0, rightModuleTabPill.width - 8))
                                spacing: 4

                                MaterialSymbol {
                                    visible: rightModuleTabPill.width >= 66 * Appearance.fontSizeScale
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "tune"
                                    iconSize: 13 * Appearance.fontSizeScale
                                    color: rightModuleTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colSubtext
                                }

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, Math.max(0, rightModuleTabPill.width - 8))
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: Translation.tr("Module")
                                    font.pixelSize: 10 * Appearance.fontSizeScale
                                    font.weight: rightModuleTabPill.selected ? Font.DemiBold : Font.Medium
                                    color: rightModuleTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colSubtext
                                }

                                Rectangle {
                                    visible: root.selectedModuleHasSettings
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 5
                                    height: 5
                                    radius: 2.5
                                    color: rightModuleTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colPrimary
                                }
                            }

                            MouseArea {
                                id: rightModuleTabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.rightDockTab = "module"
                                    root._autoSwitchedToModuleTab = false
                                    if (root.editingPopups)
                                        root.editingPopups = false
                                }
                            }
                        }

                        Rectangle {
                            id: rightPopupsTabPill
                            objectName: root.splitSideDocks ? "abyssEditorRightPopupsTab" : ""
                            readonly property bool selected: root.rightDockTab === "popups"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            radius: 13
                            color: selected
                                ? Appearance.colors.colPrimaryContainer
                                : (rightPopupsTabMouse.containsMouse
                                    ? Qt.alpha(Appearance.colors.colOnLayer1, 0.08)
                                    : "transparent")

                            Row {
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, Math.max(0, rightPopupsTabPill.width - 8))
                                spacing: 4

                                MaterialSymbol {
                                    visible: rightPopupsTabPill.width >= 66 * Appearance.fontSizeScale
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "open_in_new"
                                    iconSize: 13 * Appearance.fontSizeScale
                                    color: rightPopupsTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colSubtext
                                }

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: Math.min(implicitWidth, Math.max(0, rightPopupsTabPill.width - 8))
                                    horizontalAlignment: Text.AlignHCenter
                                    elide: Text.ElideRight
                                    text: Translation.tr("Popups")
                                    font.pixelSize: 10 * Appearance.fontSizeScale
                                    font.weight: rightPopupsTabPill.selected ? Font.DemiBold : Font.Medium
                                    color: rightPopupsTabPill.selected
                                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                        : Appearance.colors.colSubtext
                                }
                            }

                            MouseArea {
                                id: rightPopupsTabMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    root.rightDockTab = "popups"
                                    root._autoSwitchedToModuleTab = false
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    id: rightCollapsePill
                    objectName: "abyssRightDockCollapseButton"
                    Layout.alignment: Qt.AlignVCenter
                    width: 28
                    height: 28
                    radius: 14
                    color: rightCollapseMouse.containsMouse
                        ? Appearance.colors.colLayer2Hover
                        : Qt.alpha(Appearance.colors.colLayer2, 0.62)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.26)
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "keyboard_arrow_right"
                        iconSize: 17
                        color: Appearance.colors.colOnLayer1
                    }
                    MouseArea {
                        id: rightCollapseMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: GlobalStates.toggleStageDock("right")
                    }
                    StyledToolTip {
                        position: "left"
                        extraVisibleCondition: rightCollapseMouse.containsMouse
                        text: Translation.tr("Minimize Screen Edge & Popups panel")
                    }
                }
            }

            Flickable {
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: rightEdgeDockScrollContent.implicitHeight
                flickableDirection: Flickable.VerticalFlick
                boundsBehavior: Flickable.StopAtBounds
                interactive: contentHeight > height

                ColumnLayout {
                    id: rightEdgeDockScrollContent
                    width: parent.width
                    spacing: 8 * Appearance.fontSizeScale
                }
            }
        }
    }

    Item {
        id: toolbar
        objectName: "abyssEdgeEditorToolbar"
        readonly property var editorOwner: root
        visible: root.visible || (root.externallyDocked && (root.externalDockParent?.visible ?? false))
        enabled: root.visible
        parent: root.externallyDocked ? root.externalDockParent : editorBody.contentParent
        anchors.fill: parent
        implicitWidth: root.toolbarOnHorizontalEdge
            ? (root.useHorizontalDock ? horizontalDock.implicitWidth : toolbarColumn.implicitWidth)
            : 260*Appearance.fontSizeScale
        implicitHeight: root.useHorizontalDock
            ? horizontalDock.implicitHeight : toolbarColumn.implicitHeight

        Flickable {
            id: toolbarScroll
            objectName: "abyssEdgeEditorScroll"
            anchors.fill: parent
            clip: true
            contentWidth: width
            contentHeight: root.useHorizontalDock
                ? horizontalDock.implicitHeight : toolbarColumn.implicitHeight
            flickableDirection: Flickable.VerticalFlick
            boundsBehavior: Flickable.StopAtBounds
            // Very small outputs can still clamp the requested depth. Keep
            // all controls reachable on horizontal as well as side Edges.
            interactive: contentHeight > height

            AbyssCustomizationDock {
                id: horizontalDock
                objectName: root.useHorizontalDock ? "abyssEdgeEditorDock" : ""
                visible: root.useHorizontalDock
                width: toolbarScroll.width
                embeddedSurface: true
                horizontalPadding: 4
                verticalPadding: 6
                topBarHeight: 38 * Appearance.fontSizeScale
                trayGap: 6 * Appearance.fontSizeScale
                trayExpanded: root.bottomDockExpanded
                trayHeight: Math.ceil(
                    (dockFeedbackLabel.text.length > 0
                        ? (dockFeedbackBanner.Layout.preferredHeight + dockTrayColumn.spacing)
                        : 0)
                    + (root.activeDockTab === "presets"
                        ? (30 + 6 + (root.availablePresets.length > 0 ? 104 : 76)) * Appearance.fontSizeScale
                        : (!root.splitSideDocks && root.activeDockTab === "edge"
                            ? Math.max(140 * Appearance.fontSizeScale,
                                Math.max(edgeCard1Col.implicitHeight, edgeCard2Col.implicitHeight, edgeCard3Col.implicitHeight) + 16)
                            : (!root.splitSideDocks && root.activeDockTab === "module"
                                ? Math.max(140 * Appearance.fontSizeScale, moduleSettingsDockCard.implicitHeight)
                                : (!root.splitSideDocks && root.activeDockTab === "popups"
                                    ? Math.max(140 * Appearance.fontSizeScale, popupsDockCard.implicitHeight)
                                    : (Math.max(102 * Appearance.fontSizeScale,
                                            Math.ceil(moduleGalleryRow.implicitHeight + 6 * Appearance.fontSizeScale))
                                        + 6 * Appearance.fontSizeScale
                                        + dockModuleInspector.Layout.preferredHeight))))))
                contentPreferredWidth: !root.bottomDockExpanded
                    ? 0
                    : (root.activeDockTab === "presets"
                        ? Math.max(
                            Math.ceil(moduleGalleryRow.implicitWidth + 16),
                            Math.round(920 * Appearance.fontSizeScale))
                        : (!root.splitSideDocks && root.activeDockTab === "edge"
                        ? Math.ceil(edgeCardsGrid.implicitWidth + 16)
                        : (!root.splitSideDocks && root.activeDockTab === "module"
                            ? Math.round(520 * Appearance.fontSizeScale)
                            : (!root.splitSideDocks && root.activeDockTab === "popups"
                                ? Math.ceil(popupsCardColumn.implicitWidth + 24)
                                : Math.max(
                                    Math.ceil(moduleGalleryRow.implicitWidth + 16),
                                    Math.round(920 * Appearance.fontSizeScale))))))
                autoSwitchTab: false
                activeTab: root.activeDockTab
                readonly property real _headerAvailW: toolbarScroll.width - (root.showBottomDockActions ? 132 : 0)
                readonly property bool _iconOnlySplitTabs: toolbarScroll.width > 0 && _headerAvailW < 420
                tabs: root.splitSideDocks
                    ? [
                        {
                            key: "modules",
                            label: horizontalDock._iconOnlySplitTabs ? "" : Translation.tr("Modules"),
                            icon: "widgets",
                            objectName: root.useHorizontalDock ? "abyssEditorModulesMode" : "",
                            tooltipText: Translation.tr("Screen Edge modules gallery and module inspector")
                        },
                        {
                            key: "presets",
                            label: horizontalDock._iconOnlySplitTabs ? "" : Translation.tr("Presets"),
                            icon: "bookmarks",
                            objectName: root.useHorizontalDock ? "abyssEditorPresetsMode" : "",
                            tooltipText: Translation.tr("Save and apply full Abyss layout presets")
                        }
                    ]
                    : [
                        {
                            key: "modules",
                            label: Translation.tr("Modules"),
                            icon: toolbarScroll.width >= 880 * Appearance.fontSizeScale ? "widgets" : "",
                            objectName: root.useHorizontalDock ? "abyssEditorModulesMode" : "",
                            tooltipText: Translation.tr("Screen Edge modules gallery and module inspector")
                        },
                        {
                            key: "edge",
                            label: toolbarScroll.width >= 820 * Appearance.fontSizeScale
                                ? Translation.tr("Screen Edge") : Translation.tr("Edge"),
                            icon: toolbarScroll.width >= 880 * Appearance.fontSizeScale ? "border_outer" : "",
                            objectName: root.useHorizontalDock ? "abyssEditorEdgeMode" : "",
                            tooltipText: Translation.tr("Configure active Screen Edge thickness, spacing, scale and curvature")
                        },
                        {
                            key: "module",
                            label: Translation.tr("Module"),
                            icon: toolbarScroll.width >= 880 * Appearance.fontSizeScale ? "tune" : "",
                            objectName: root.useHorizontalDock ? "abyssEditorModuleMode" : "",
                            tooltipText: Translation.tr("Settings for the selected module")
                        },
                        {
                            key: "popups",
                            label: toolbarScroll.width >= 820 * Appearance.fontSizeScale
                                ? Translation.tr("Popups & Panels") : Translation.tr("Popups"),
                            icon: toolbarScroll.width >= 880 * Appearance.fontSizeScale ? "open_in_new" : "",
                            objectName: root.useHorizontalDock ? "abyssEditorIpcMode" : "",
                            tooltipText: Translation.tr("Position OSD and IPC indicator surfaces")
                        },
                        {
                            key: "presets",
                            label: Translation.tr("Presets"),
                            icon: toolbarScroll.width >= 880 * Appearance.fontSizeScale ? "bookmarks" : "",
                            objectName: root.useHorizontalDock ? "abyssEditorPresetsMode" : "",
                            tooltipText: Translation.tr("Save and apply full Abyss layout presets")
                        }
                    ]
                showUndo: true
                canUndo: root.undoStack.length > 0
                undoObjectName: root.useHorizontalDock ? "abyssLayoutUndo" : ""
                showSearch: root.bottomDockExpanded && root.activeDockTab === "modules" && horizontalDock._headerAvailW >= 540
                searchText: root.moduleSearchText
                searchPlaceholder: Translation.tr("Search modules...")
                searchObjectName: root.useHorizontalDock ? "abyssModuleSearchInput" : ""
                showCancel: root.showBottomDockActions
                showDone: root.showBottomDockActions
                cancelLabel: Translation.tr("Cancel")
                cancelObjectName: root.useHorizontalDock ? "abyssLayoutCancel" : ""
                doneLabel: Translation.tr("Done")
                doneObjectName: root.useHorizontalDock ? "abyssLayoutDone" : ""

                onUndoClicked: root.undo()
                onSearchEdited: text => root.moduleSearchText = text
                onCancelClicked: root.finish(false)
                onDoneClicked: root.finish(true)
                onTabClicked: key => {
                    if (key === "popups") {
                        root.editingPopups = true
                    } else {
                        root.editingPopups = false
                        root.editorSection = ["edge", "module", "presets"].includes(key) ? key : "modules"
                    }
                    if (root.externallyDocked) {
                        if (GlobalStates.desktopEditMode) {
                            const target = key === "presets"
                                ? "bottom"
                                : (key !== "popups" && root.selectedModuleHasSettings && root.splitSideDocks
                                    ? "bottom+right"
                                    : "bottom")
                            GlobalStates.focusDesktopEditDock(target)
                        } else if (!root.bottomDockExpanded) {
                            GlobalStates.stageBottomDockExpanded = true
                        }
                    } else if (!root.bottomDockExpanded) {
                        root._localBottomExpanded = true
                    }
                }

                leadingControls: [
                    DockTogglePill {
                        objectName: root.useHorizontalDock ? "abyssLayoutCollapseButton" : ""
                        icon: root.bottomDockExpanded ? "keyboard_arrow_down" : "keyboard_arrow_up"
                        active: false
                        tooltipText: root.bottomDockExpanded
                            ? Translation.tr("Minimize layout bar")
                            : Translation.tr("Expand layout bar")
                        onClicked: {
                            if (root.externallyDocked)
                                GlobalStates.toggleStageDock("bottom")
                            else
                                root._localBottomExpanded = !root._localBottomExpanded
                        }
                    },
                    DockTogglePill {
                        objectName: root.useHorizontalDock ? "abyssLayoutReset" : ""
                        icon: "restart_alt"
                        active: false
                        tooltipText: root.editingPopups
                            ? Translation.tr("Reset selected IPC position")
                            : Translation.tr("Reset layout draft")
                        onClicked: root.editingPopups ? root.resetIpcPosition() : root.reset()
                    }
                ]

                trailingControls: [
                    DockTogglePill {
                        objectName: root.useHorizontalDock ? "abyssDockSnapToggle" : ""
                        icon: "grid_4x4"
                        active: root.snapEnabled
                        tooltipText: root.snapEnabled
                            ? Translation.tr("Snap to guides · on")
                            : Translation.tr("Snap to guides · off")
                        onClicked: root.snapEnabled = !root.snapEnabled
                    },
                    DockTogglePill {
                        objectName: root.useHorizontalDock ? "abyssDockRulerToggle" : ""
                        icon: "straighten"
                        active: root.rulerEnabled
                        tooltipText: root.rulerEnabled
                            ? Translation.tr("Layout ruler & smart guides · on")
                            : Translation.tr("Layout ruler & smart guides · off")
                        onClicked: root.rulerEnabled = !root.rulerEnabled
                    },
                    DockTogglePill {
                        objectName: root.useHorizontalDock ? "abyssEditorOutputOnly" : ""
                        icon: "monitor"
                        active: root.outputOnly
                        tooltipText: root.outputOnly
                            ? Translation.tr("This output only (%1)").arg(root.outputName)
                            : Translation.tr("All outputs (global)")
                        onClicked: root.outputOnly = !root.outputOnly
                    }
                ]

                ColumnLayout {
                    id: dockTrayColumn
                    anchors.fill: parent
                    spacing: 4 * Appearance.fontSizeScale

                    Rectangle {
                        id: dockFeedbackBanner
                        visible: dockFeedbackLabel.text.length > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.max(22 * Appearance.fontSizeScale, Math.ceil(dockFeedbackLabel.implicitHeight + 6 * Appearance.fontSizeScale))
                        radius: 8
                        color: Qt.alpha(Appearance.colors.colError, 0.14)
                        border.width: 1
                        border.color: Qt.alpha(Appearance.colors.colError, 0.38)

                        AbyssLabel {
                            id: dockFeedbackLabel
                            objectName: root.useHorizontalDock ? "abyssLayoutFeedback" : ""
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            verticalAlignment: Text.AlignVCenter
                            elide: Text.ElideRight
                            text: root.layoutConflicts[0] || root.feedback
                            font.pixelSize: 11 * Appearance.fontSizeScale
                            color: Appearance.colors.colError
                        }
                    }

                    // Tier 2A: Modules Gallery + Contextual Module Inspector Strip
                    ColumnLayout {
                        visible: root.activeDockTab === "modules"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 6 * Appearance.fontSizeScale

                        Item {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 100 * Appearance.fontSizeScale

                            Flickable {
                                id: moduleGalleryFlick
                                objectName: root.useHorizontalDock ? "abyssModuleGallery" : ""
                                anchors.fill: parent
                                clip: true
                                contentWidth: Math.max(width, moduleGalleryRow.implicitWidth)
                                contentHeight: height
                                flickableDirection: Flickable.HorizontalFlick
                                boundsBehavior: Flickable.StopAtBounds
                                interactive: contentWidth > width

                                WheelHandler {
                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                    onWheel: event => {
                                        if (toolbarScroll.interactive && Math.abs(event.angleDelta.y) > Math.abs(event.angleDelta.x)) {
                                            event.accepted = false
                                            return
                                        }
                                        const delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                                            ? event.angleDelta.x : event.angleDelta.y
                                        const maxX = Math.max(0, moduleGalleryFlick.contentWidth - moduleGalleryFlick.width)
                                        moduleGalleryFlick.contentX = Math.max(0, Math.min(maxX, moduleGalleryFlick.contentX - delta * 0.65))
                                        event.accepted = true
                                    }
                                }

                                Row {
                                    id: moduleGalleryRow
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 8 * Appearance.fontSizeScale

                                    Repeater {
                                        model: galleryEntriesModel
                                        delegate: AbyssCustomizationTile {
                                            id: galleryTile
                                            required property string entryKey
                                            readonly property var modelData: root._galleryEntryByKey[galleryTile.entryKey] ?? root._emptyGalleryEntry
                                            readonly property bool _groupSelected: Boolean(galleryTile.modelData.isGroup)
                                                && (galleryTile.modelData.memberIds ?? []).length >= 2
                                                && root.targetIds.length === (galleryTile.modelData.memberIds ?? []).length
                                                && (galleryTile.modelData.memberIds ?? []).every(id => root.targetIds.includes(id))
                                            readonly property bool _groupMemberSelected: Boolean(galleryTile.modelData.isGroup)
                                                && !galleryTile._groupSelected
                                                && (galleryTile.modelData.memberIds ?? []).some(id => root.targetIds.includes(id))
                                            objectName: "abyssModuleGalleryTile"
                                            tileId: String(galleryTile.modelData.key)
                                            title: String(galleryTile.modelData.title)
                                            subtitle: galleryTile.modelData.isGroup
                                                ? (galleryTile.modelData.expanded
                                                    ? Translation.tr("Collapse · %1").arg(galleryTile.modelData.memberCount)
                                                    : ((galleryTile.modelData.cornerWrap && galleryTile.modelData.corner
                                                        ? root.cornerDisplayLabel(galleryTile.modelData.corner)
                                                        : (String(galleryTile.modelData.edge).charAt(0).toUpperCase()
                                                            + String(galleryTile.modelData.edge).slice(1)))
                                                        + " · " + Translation.tr("%1 modules").arg(galleryTile.modelData.memberCount)))
                                                : (galleryTile.modelData.inDraft
                                                    ? ((galleryTile.modelData.cornerWrap && galleryTile.modelData.corner
                                                        ? root.cornerDisplayLabel(galleryTile.modelData.corner)
                                                        : (String(galleryTile.modelData.edge).charAt(0).toUpperCase()
                                                            + String(galleryTile.modelData.edge).slice(1)))
                                                        + (galleryTile.modelData.kind === "cava" && galleryTile.modelData.cavaStyle && galleryTile.modelData.cavaStyle !== "bars"
                                                            ? (" · " + root.cavaStyleDisplayLabel(galleryTile.modelData.cavaStyle)) : "")
                                                        + (galleryTile.modelData.autoHide ? (" · " + Translation.tr("Auto-hide")) : "")
                                                        + (galleryTile.modelData.locked ? " · Locked" : ""))
                                                    : Translation.tr("Available"))
                                            icon: galleryTile.modelData.isGroup ? "join_inner" : root.moduleGlyph(galleryTile.modelData.kind)
                                            active: Boolean(galleryTile.modelData.inDraft && galleryTile.modelData.enabled)
                                            selected: galleryTile.modelData.isGroup
                                                ? (galleryTile._groupSelected || (!galleryTile.modelData.expanded && galleryTile._groupMemberSelected))
                                                : Boolean(galleryTile.modelData.inDraft && root.targetIds.includes(galleryTile.modelData.placementId))
                                            badgeIconOverride: galleryTile.modelData.isGroup
                                                ? (galleryTile.modelData.expanded ? "unfold_less" : "unfold_more")
                                                : ""
                                            separateBadgeClick: true
                                            tileWidth: root._galleryEntryWidth(galleryTile.modelData)
                                            previewHeight: 58 * Appearance.fontSizeScale
                                            tooltipText: galleryTile.modelData.isGroup
                                                ? (galleryTile.modelData.expanded
                                                    ? Translation.tr("%1 (%2 modules) — click to select, click again or badge to collapse").arg(galleryTile.modelData.title).arg(galleryTile.modelData.memberCount)
                                                    : Translation.tr("%1 (%2 modules) — click to select, click again or badge to expand").arg(galleryTile.modelData.title).arg(galleryTile.modelData.memberCount))
                                                : (galleryTile.modelData.inDraft
                                                    ? (galleryTile.modelData.enabled
                                                        ? Translation.tr("%1 on %2 Edge — click to select, click ✓ to disable").arg(galleryTile.modelData.title).arg(galleryTile.modelData.edge)
                                                        : Translation.tr("%1 (disabled) — click to select, click + to enable").arg(galleryTile.modelData.title))
                                                    : Translation.tr("Click to add %1 to %2 Edge").arg(galleryTile.modelData.title).arg(root.editingEdge))

                                            onClickedWithModifiers: modifiers => {
                                                if (root.splitSideDocks && root.editingPopups)
                                                    root.editingPopups = false
                                                const ctrl = Boolean(modifiers & Qt.ControlModifier)
                                                const shift = Boolean(modifiers & Qt.ShiftModifier)
                                                if (galleryTile.modelData.isGroup) {
                                                    if (!ctrl && !shift && galleryTile._groupSelected)
                                                        root.toggleGroupExpanded(galleryTile.modelData.groupKey)
                                                    else if (ctrl) {
                                                        const grpIds = Array.from(galleryTile.modelData.memberIds ?? [])
                                                        const allIn = grpIds.length > 0 && grpIds.every(mid => root.targetIds.includes(mid))
                                                        const nextSel = allIn
                                                            ? root.targetIds.filter(mid => !grpIds.includes(mid))
                                                            : root.targetIds.concat(grpIds.filter(mid => !root.targetIds.includes(mid)))
                                                        root.rememberHistory()
                                                        root.selectedIds = nextSel
                                                        root.selectedId = nextSel[0] ?? ""
                                                        root.selectionAnchor = root.selectedId
                                                        root.feedback = ""
                                                        root.rememberHistory()
                                                    } else
                                                        root.selectGroup(galleryTile.modelData.memberIds)
                                                } else if (galleryTile.modelData.inDraft) {
                                                    root.select(galleryTile.modelData.placementId, ctrl, shift)
                                                } else {
                                                    root.add(galleryTile.modelData.kind)
                                                }
                                            }
                                            onBadgeClicked: {
                                                if (root.splitSideDocks && root.editingPopups)
                                                    root.editingPopups = false
                                                if (galleryTile.modelData.isGroup)
                                                    root.toggleGroupExpanded(galleryTile.modelData.groupKey)
                                                else if (galleryTile.modelData.inDraft)
                                                    root.togglePlacementEnabled(galleryTile.modelData.placementId)
                                                else
                                                    root.add(galleryTile.modelData.kind)
                                            }

                                            Rectangle {
                                                objectName: "abyssModuleTileArtSkeleton"
                                                anchors.fill: parent
                                                anchors.margins: 4
                                                radius: 8
                                                color: Qt.alpha(Appearance.colors.colLayer2, 0.52)
                                                opacity: (galleryTileArtLoader.active && galleryTileArtLoader.status !== Loader.Ready) ? 1 : 0
                                                visible: opacity > 0.001
                                                Behavior on opacity {
                                                    enabled: Appearance.animationsEnabled
                                                    NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                                                }
                                                Rectangle {
                                                    anchors.centerIn: parent
                                                    width: Math.min(46, Math.max(18, parent.width * 0.45))
                                                    height: 10
                                                    radius: 5
                                                    color: Qt.alpha(Appearance.colors.colOnLayer1, 0.14)
                                                }
                                            }

                                            Loader {
                                                id: galleryTileArtLoader
                                                anchors.fill: parent
                                                opacity: status === Loader.Ready ? 1 : 0
                                                Behavior on opacity {
                                                    enabled: Appearance.animationsEnabled
                                                    NumberAnimation { duration: AbyssRenderPolicy.powerSaver ? 140 : 160; easing.type: Easing.OutCubic }
                                                }
                                                active: (root.visible || (root.externallyDocked && (root.externalDockParent?.visible ?? false)))
                                                    && moduleGalleryFlick.width > 0
                                                    && galleryTile.x + galleryTile.width >= moduleGalleryFlick.contentX - 240
                                                    && galleryTile.x <= moduleGalleryFlick.contentX + moduleGalleryFlick.width + 240
                                                asynchronous: (Quickshell.env("QT_QPA_PLATFORM") !== "offscreen")
                                                    && (Quickshell.env("QT_QUICK_BACKEND") !== "software")
                                                    && !Boolean(galleryTile.modelData.isGroup)
                                                    && !Boolean(galleryTile.modelData.isGroupMember)
                                                    && !item
                                                property var entryData: galleryTile.modelData
                                                sourceComponent: Boolean(galleryTile.modelData.isGroup) ? galleryGroupArtComp : galleryModuleArtComp
                                            }
                                        }
                                    }
                                }
                            }

                            StyledText {
                                visible: root.visible && root.filteredGalleryEntries.length === 0
                                anchors.centerIn: parent
                                text: Translation.tr("No modules match \"%1\"").arg(root.moduleSearchText)
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        // Contextual Module Inspector Strip — always single-row, flexibly scrollable on narrow viewports, logically grouped left-to-right
                        Rectangle {
                            id: dockModuleInspector
                            objectName: root.useHorizontalDock ? "abyssDockModuleInspector" : ""
                            readonly property bool twoRowLayout: false
                            readonly property bool tightInspectorRow: dockModuleInspector.width > 0
                                && dockModuleInspector.width < (root.multiSelect ? 932 : 832) * Appearance.fontSizeScale
                            readonly property bool compactInspectorRow: !tightInspectorRow
                                && dockModuleInspector.width > 0
                                && dockModuleInspector.width < 972 * Appearance.fontSizeScale
                            readonly property real inspectorBtnSize: (tightInspectorRow ? 22 : (compactInspectorRow ? 24 : 26)) * Appearance.fontSizeScale
                            Layout.fillWidth: true
                            Layout.preferredHeight: 38 * Appearance.fontSizeScale
                            radius: 11
                            color: Qt.alpha(Appearance.colors.colLayer2, 0.46)
                            border.width: 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)
                            clip: true

                            Flickable {
                                id: dockModuleInspectorScroll
                                anchors.fill: parent
                                anchors.leftMargin: dockModuleInspector.tightInspectorRow ? 4 : 6
                                anchors.rightMargin: dockModuleInspector.tightInspectorRow ? 4 : 6
                                clip: true
                                flickableDirection: Flickable.HorizontalFlick
                                boundsBehavior: Flickable.StopAtBounds
                                contentWidth: Math.max(width, dockModuleInspectorRow.implicitWidth)
                                contentHeight: height
                                interactive: contentWidth > width + 1

                                WheelHandler {
                                    enabled: dockModuleInspectorScroll.contentWidth > dockModuleInspectorScroll.width + 1
                                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                    onWheel: event => {
                                        const delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                                            ? event.angleDelta.x : event.angleDelta.y
                                        const maxX = Math.max(0, dockModuleInspectorScroll.contentWidth - dockModuleInspectorScroll.width)
                                        dockModuleInspectorScroll.contentX = Math.max(0, Math.min(maxX, dockModuleInspectorScroll.contentX - delta * 0.45))
                                        event.accepted = true
                                    }
                                }

                                RowLayout {
                                    id: dockModuleInspectorRow
                                    objectName: root.useHorizontalDock ? "abyssDockInspectorSingleRow" : ""
                                    x: 0
                                    y: Math.max(0, (dockModuleInspectorScroll.height - implicitHeight) / 2)
                                    width: Math.max(dockModuleInspectorScroll.width, implicitWidth)
                                    height: implicitHeight
                                    spacing: (dockModuleInspector.tightInspectorRow ? 2 : (dockModuleInspector.compactInspectorRow ? 2.5 : 3)) * Appearance.fontSizeScale

                                    // ── Group 1: Module Picker & Add ──
                                    StyledComboBox {
                                        id: dockPalette
                                        objectName: root.useHorizontalDock ? "abyssModuleDropdown" : ""
                                        baseHeight: 26 * Appearance.fontSizeScale
                                        Layout.preferredWidth: (dockModuleInspector.tightInspectorRow ? 74
                                            : (dockModuleInspector.compactInspectorRow ? 100
                                                : (root.multiSelect ? 108 : 128))) * Appearance.fontSizeScale
                                        Layout.maximumWidth: 148 * Appearance.fontSizeScale
                                        Layout.minimumWidth: (dockModuleInspector.tightInspectorRow ? 68 : 88) * Appearance.fontSizeScale
                                        popupMinimumWidth: 176 * Appearance.fontSizeScale
                                        model: Placement.catalog.map(kind => ({label: Placement.label(kind), kind: kind}))
                                        textRole: "label"
                                        valueRole: "kind"
                                        onActivated: {
                                            const chosenKind = currentValue
                                            const match = root.draft.find(p => p.kind === chosenKind && p.enabled)
                                                ?? root.draft.find(p => p.kind === chosenKind)
                                            if (match && root.selected?.kind !== chosenKind)
                                                root.select(match.id)
                                        }
                                        Component.onCompleted: root.syncPaletteToSelection()
                                        StyledToolTip { text: Translation.tr("Select or add module kind") }
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssEditorConfirmAdd" : ""
                                        editorSquare: true
                                        compact: true
                                        text: "Add module"
                                        glyph: "add"
                                        description: "Add selected module"
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.draft.length < 24
                                        onClicked: root.add(dockPalette.currentValue)
                                    }

                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        Layout.preferredWidth: 1
                                        Layout.preferredHeight: 16 * Appearance.fontSizeScale
                                        color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.30)
                                    }

                                    // ── Group 2: Edge, Alignment & Quick Layout ──
                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        implicitHeight: 26 * Appearance.fontSizeScale
                                        implicitWidth: dockMoveEdgeRow.implicitWidth + 4
                                        radius: 8
                                        opacity: root.targets.length > 0 && !root.anyTargetLocked ? 1.0 : 0.42
                                        color: Qt.alpha(Appearance.colors.colLayer3, 0.56)
                                        border.width: 1
                                        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                                        Row {
                                            id: dockMoveEdgeRow
                                            anchors.centerIn: parent
                                            spacing: 1

                                            Repeater {
                                                model: root.allTargetsCornerWrap
                                                    ? [
                                                        { key: "topLeft", label: "TL", edge: "top", tip: Translation.tr("Move bend module to Top Left corner") },
                                                        { key: "topRight", label: "TR", edge: "top", tip: Translation.tr("Move bend module to Top Right corner") },
                                                        { key: "bottomLeft", label: "BL", edge: "bottom", tip: Translation.tr("Move bend module to Bottom Left corner") },
                                                        { key: "bottomRight", label: "BR", edge: "bottom", tip: Translation.tr("Move bend module to Bottom Right corner") }
                                                    ]
                                                    : [
                                                        { key: "top", label: "T", edge: "top", tip: Translation.tr("Move selected module to Top Edge") },
                                                        { key: "bottom", label: "B", edge: "bottom", tip: Translation.tr("Move selected module to Bottom Edge") },
                                                        { key: "left", label: "L", edge: "left", tip: Translation.tr("Move selected module to Left Edge") },
                                                        { key: "right", label: "R", edge: "right", tip: Translation.tr("Move selected module to Right Edge") }
                                                    ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool isSelectedEdge: root.targets.length > 0
                                                        && (root.allTargetsCornerWrap
                                                            ? root.targets.every(p => Placement.cornerWrapCorner(p) === modelData.key)
                                                            : root.targets.every(p => p.edge === modelData.key))
                                                    objectName: root.useHorizontalDock
                                                        ? ((root.allTargetsCornerWrap ? "abyssModuleMoveCorner_" : "abyssModuleMoveEdge_") + modelData.key)
                                                        : ""
                                                    width: (root.allTargetsCornerWrap
                                                        ? (dockModuleInspector.tightInspectorRow ? 19 : 23)
                                                        : (dockModuleInspector.tightInspectorRow ? 15 : (dockModuleInspector.compactInspectorRow ? 17 : 19))) * Appearance.fontSizeScale
                                                    height: 22 * Appearance.fontSizeScale
                                                    radius: 6
                                                    color: isSelectedEdge
                                                        ? Appearance.colors.colPrimaryContainer
                                                        : (moveEdgeMouse.containsMouse && moveEdgeMouse.enabled
                                                            ? Qt.alpha(Appearance.colors.colOnLayer1, 0.10)
                                                            : "transparent")

                                                    StyledText {
                                                        anchors.centerIn: parent
                                                        text: String(modelData.label)
                                                        font.pixelSize: 10 * Appearance.fontSizeScale
                                                        font.weight: isSelectedEdge ? Font.DemiBold : Font.Medium
                                                        color: isSelectedEdge
                                                            ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                                            : Appearance.colors.colSubtext
                                                    }

                                                    MouseArea {
                                                        id: moveEdgeMouse
                                                        anchors.fill: parent
                                                        enabled: root.targets.length > 0 && !root.anyTargetLocked
                                                        hoverEnabled: true
                                                        cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                                        onClicked: {
                                                            if (root.allTargetsCornerWrap) {
                                                                root.change("corner", modelData.key)
                                                                root.editingEdge = modelData.edge
                                                            } else {
                                                                root.rememberHistory()
                                                                root.change("edge", modelData.key)
                                                                root.editingEdge = modelData.key
                                                            }
                                                        }
                                                    }

                                                    StyledToolTip {
                                                        position: "top"
                                                        extraVisibleCondition: moveEdgeMouse.containsMouse
                                                        text: String(modelData.tip)
                                                    }
                                                }
                                            }
                                        }
                                    }

                                    StyledComboBox {
                                        id: dockAlignmentChoice
                                        objectName: root.useHorizontalDock ? "abyssModulePositionDropdown" : ""
                                        baseHeight: 26 * Appearance.fontSizeScale
                                        Layout.preferredWidth: (dockModuleInspector.tightInspectorRow ? 70
                                            : (dockModuleInspector.compactInspectorRow ? 98
                                                : (root.multiSelect ? 116 : 132))) * Appearance.fontSizeScale
                                        Layout.maximumWidth: 146 * Appearance.fontSizeScale
                                        Layout.minimumWidth: (dockModuleInspector.tightInspectorRow ? 64 : 86) * Appearance.fontSizeScale
                                        popupMinimumWidth: 148 * Appearance.fontSizeScale
                                        model: [
                                            {label: "Free position", value: "free"},
                                            {label: "Align start", value: "start"},
                                            {label: "Align center", value: "center"},
                                            {label: "Align end", value: "end"}
                                        ]
                                        textRole: "label"
                                        valueRole: "value"
                                        currentIndex: Math.max(0, model.findIndex(p => p.value === root.selected?.alignment))
                                        displayText: root.multiSelect && root.targets.some(p => p.alignment !== root.selected?.alignment)
                                            ? "Mixed alignment" : currentText
                                        enabled: root.targets.length > 0 && !root.anyTargetLocked
                                        onActivated: root.change("alignment", currentValue)
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssAutoPackStart" : ""
                                        text: "Pack start"
                                        glyph: "align_horizontal_left"
                                        compact: true
                                        editorSquare: true
                                        description: Translation.tr("Pack Edge modules neatly toward start")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: !root.anyTargetLocked && root.draft.some(p => p.enabled !== false && p.edge === root.editingEdge && !p.locked)
                                        onClicked: root.autoAlign("packStart")
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssAutoAlignCenter" : ""
                                        text: "Auto-center"
                                        glyph: "format_align_center"
                                        compact: true
                                        editorSquare: true
                                        description: Translation.tr("Center selected module(s) on Edge")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: !root.anyTargetLocked && root.draft.some(p => p.enabled !== false && p.edge === root.editingEdge && !p.locked)
                                        onClicked: root.autoAlign("center")
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssAutoPackEnd" : ""
                                        text: "Pack end"
                                        glyph: "align_horizontal_right"
                                        compact: true
                                        editorSquare: true
                                        description: Translation.tr("Pack Edge modules neatly toward end")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: !root.anyTargetLocked && root.draft.some(p => p.enabled !== false && p.edge === root.editingEdge && !p.locked)
                                        onClicked: root.autoAlign("packEnd")
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssAutoDistribute" : ""
                                        text: "Distribute evenly"
                                        glyph: "horizontal_distribute"
                                        compact: true
                                        editorSquare: true
                                        description: Translation.tr("Distribute unlocked modules evenly along Edge")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: !root.anyTargetLocked && root.draft.some(p => p.enabled !== false && p.edge === root.editingEdge && !p.locked)
                                        onClicked: root.autoAlign("distribute")
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssAutoMirror" : ""
                                        text: "Mirror align"
                                        glyph: "flip"
                                        compact: true
                                        editorSquare: true
                                        description: Translation.tr("Align symmetrically across opposite Edge or midpoint")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: !root.anyTargetLocked && root.draft.some(p => p.enabled !== false && p.edge === root.editingEdge && !p.locked)
                                        onClicked: root.autoAlign("mirror")
                                    }

                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        Layout.preferredWidth: 1
                                        Layout.preferredHeight: 16 * Appearance.fontSizeScale
                                        color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.30)
                                    }

                                    // ── Group 3: Grouping, Orientation & Behavior ──
                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssJoinNearbyModules" : ""
                                        visible: root.multiSelect
                                        text: root.allTargetsInSameGroup
                                            ? Translation.tr("Ungroup modules")
                                            : Translation.tr("Group modules")
                                        glyph: root.allTargetsInSameGroup ? "link_off" : "link"
                                        compact: true
                                        editorSquare: true
                                        checkable: true
                                        description: root.allTargetsInSameGroup
                                            ? Translation.tr("Ungroup only the currently selected modules.")
                                            : (root.canGroupSelectedModules
                                                ? Translation.tr("Group only the currently selected modules into one group.")
                                                : Translation.tr("Select modules on one Screen Edge to group."))
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        checked: root.allTargetsInSameGroup
                                        enabled: root.allTargetsInSameGroup || root.canGroupSelectedModules
                                        onToggled: {
                                            root.toggleGroupSelectedModules(checked)
                                            checked = Qt.binding(() => root.allTargetsInSameGroup)
                                        }
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModuleRejoinGroup" : ""
                                        visible: root.anyTargetUngrouped
                                        text: Translation.tr("Rejoin group")
                                        glyph: "join_inner"
                                        compact: true
                                        editorSquare: true
                                        description: Translation.tr("Allow this detached module to rejoin nearby grouped modules on this Edge.")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.anyTargetUngrouped && !root.anyTargetLocked
                                        onClicked: root.batch("ungrouped", false)
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModuleRotate" : ""
                                        text: root.rotateActionText
                                        glyph: "rotate_right"
                                        compact: true
                                        editorSquare: true
                                        description: root.rotateActionDescription
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.rotateActionSize
                                        Layout.maximumHeight: root.rotateActionSize
                                        enabled: root.canRotateSelection
                                        Keys.onPressed: event => {
                                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                root.rotateSelection()
                                                event.accepted = true
                                            }
                                        }
                                        onClicked: root.rotateSelection()
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModuleAutoHide" : ""
                                        text: root.allTargetsAutoHide
                                            ? Translation.tr("Always show module")
                                            : Translation.tr("Auto-hide module")
                                        glyph: "auto_awesome_motion"
                                        compact: true
                                        editorSquare: true
                                        checkable: true
                                        description: root.allTargetsAutoHide
                                            ? (root.allTargetsCava
                                                ? Translation.tr("Auto-hide is on: Cava stays hidden when silent and slides in automatically when audio plays. Click to keep it always visible.")
                                                : (root.targets.length > 0 && root.targets.every(p => Placement.isDefaultAutoHideKind(p.kind))
                                                    ? Translation.tr("Auto-hide is on: stays hidden while idle and reveals automatically when active. Click to keep it always visible.")
                                                    : Translation.tr("Auto-hide is on: this module slides out when idle and glides back on edge hover. Click to keep it always visible.")))
                                            : (root.allTargetsCava
                                                ? Translation.tr("Auto-hide · reveals automatically when audio plays")
                                                : (root.targets.length > 0 && root.targets.every(p => Placement.isDefaultAutoHideKind(p.kind))
                                                    ? Translation.tr("Auto-hide · hides while idle and reveals automatically when active")
                                                    : Translation.tr("Slide this module out when idle and glide it back on edge hover.")))
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        checked: root.allTargetsAutoHide
                                        enabled: root.targets.length > 0
                                        onToggled: root.change("autoHide", checked)
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModuleAutoHidePushWindows" : ""
                                        visible: root.anyTargetAutoHide
                                        text: root.allTargetsAutoHidePushWindows
                                            ? Translation.tr("Resize windows on reveal")
                                            : Translation.tr("Float over windows")
                                        glyph: "vertical_align_center"
                                        compact: true
                                        editorSquare: true
                                        checkable: true
                                        description: root.allTargetsAutoHidePushWindows
                                            ? Translation.tr("On: revealing this auto-hidden module resizes tiled windows to make room. Click to float over windows instead.")
                                            : Translation.tr("Off: revealing this auto-hidden module floats over windows without resizing them. Click to push and resize windows on reveal.")
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        checked: root.allTargetsAutoHidePushWindows
                                        enabled: root.anyTargetAutoHide
                                        onToggled: root.change("autoHidePushWindows", checked)
                                    }

                                    StyledComboBox {
                                        id: dockCavaStyleChoice
                                        objectName: (!root.splitSideDocks && root.useHorizontalDock) ? "abyssModuleCavaStyle" : ""
                                        visible: !root.splitSideDocks && root.allTargetsCava
                                        baseHeight: 26 * Appearance.fontSizeScale
                                        Layout.preferredWidth: 82 * Appearance.fontSizeScale
                                        Layout.maximumWidth: 96 * Appearance.fontSizeScale
                                        Layout.minimumWidth: 0
                                        popupMinimumWidth: 120 * Appearance.fontSizeScale
                                        model: root.cavaStyleOptions
                                        textRole: "label"
                                        valueRole: "value"
                                        currentIndex: Math.max(0, model.findIndex(opt => opt.value === root.selectedCavaStyle))
                                        displayText: root.mixedSelectionCavaStyle ? Translation.tr("Mixed style") : currentText
                                        enabled: root.allTargetsCava
                                        onActivated: root.change("cavaStyle", currentValue)
                                        StyledToolTip { text: Translation.tr("Cava visualization style for this module") }
                                    }

                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        Layout.preferredWidth: 1
                                        Layout.preferredHeight: 16 * Appearance.fontSizeScale
                                        color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.30)
                                    }

                                    // ── Group 4: Custom Size & Scale ──
                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModuleCustomSizeToggle" : ""
                                        text: "Custom size"
                                        glyph: "aspect_ratio"
                                        compact: true
                                        editorSquare: true
                                        checkable: true
                                        description: root.allTargetsCornerWrap
                                            ? "Use an individual custom size for this bend module (off = share size with adjacent bend modules)"
                                            : "Use a custom size for the selected module"
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        checked: root.allTargetsCustom
                                        enabled: root.targets.length > 0 && !root.anyTargetLocked
                                        onToggled: root.change("customSize", checked)
                                    }

                                    AbyssSlider {
                                        objectName: root.useHorizontalDock ? "abyssModuleCustomSizeSlider" : ""
                                        editorCompact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 75 * Appearance.fontSizeScale
                                        Layout.preferredWidth: (dockModuleInspector.tightInspectorRow ? 75 : (dockModuleInspector.compactInspectorRow ? 82 : 94)) * Appearance.fontSizeScale
                                        Layout.maximumWidth: 124 * Appearance.fontSizeScale
                                        from: .6
                                        to: 1.8
                                        stepSize: .01
                                        value: root.selected?.customSize
                                            ? root.selected.size
                                            : (root.selected?.cornerWrap
                                                ? Placement.effectiveCornerWrapBaseScale(
                                                    root.selected, root.draft, root.draftOptions)
                                                : Placement.edgeSize(
                                                    root.draftOptions,
                                                    root.selected?.edge ?? root.editingEdge))
                                        enabled: (root.allTargetsCustom || root.allTargetsCornerWrap) && !root.anyTargetLocked
                                        onMoved: {
                                            if (root.allTargetsCornerWrap && !root.allTargetsCustom)
                                                root.setBendGroupSize(value)
                                            else
                                                root.change("size", value)
                                        }
                                    }

                                    Item {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                    }

                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        Layout.preferredWidth: 1
                                        Layout.preferredHeight: 16 * Appearance.fontSizeScale
                                        color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.30)
                                    }

                                    // ── Group 5: Lock, Visibility, Remove & Multi-select Clear ──
                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModulePositionLock" : ""
                                        text: root.allTargetsLocked ? "Unlock position" : "Lock position"
                                        glyph: root.allTargetsLocked ? "lock_open" : "lock"
                                        compact: true
                                        editorSquare: true
                                        description: text
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.targets.length > 0
                                        Keys.onPressed: event => {
                                            if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                                                root.lockSelection()
                                                event.accepted = true
                                            }
                                        }
                                        onClicked: root.lockSelection()
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssSelectionEnabled" : ""
                                        text: root.allTargetsDisabled ? "Enable" : "Disable"
                                        glyph: root.allTargetsDisabled ? "visibility" : "visibility_off"
                                        compact: true
                                        editorSquare: true
                                        description: text
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.targets.length > 0
                                        onClicked: root.batch("enabled", root.allTargetsDisabled)
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssSelectionRemove" : ""
                                        text: "Remove"
                                        glyph: "delete"
                                        compact: true
                                        editorSquare: true
                                        description: root.multiSelect ? "Remove selected modules" : "Remove selected module"
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.targets.length > 0
                                        onClicked: root.batch("remove", true)
                                    }

                                    AbyssLabel {
                                        objectName: root.useHorizontalDock ? "abyssSelectionCount" : ""
                                        visible: root.multiSelect
                                        readonly property int _lockedCount: root.targets.filter(p => p.locked).length
                                        text: root.targets.length + " selected" + (_lockedCount > 0 ? (" · " + _lockedCount + " locked") : "")
                                        font.pixelSize: 11 * Appearance.fontSizeScale
                                        maximumLineCount: 1
                                        wrapMode: Text.NoWrap
                                        elide: Text.ElideRight
                                        Layout.maximumWidth: 124 * Appearance.fontSizeScale
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssSelectionClear" : ""
                                        visible: root.multiSelect
                                        compact: true
                                        editorSquare: true
                                        text: "Clear selection"
                                        glyph: "deselect"
                                        Layout.minimumWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredWidth: dockModuleInspector.inspectorBtnSize
                                        Layout.preferredHeight: dockModuleInspector.inspectorBtnSize
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.targetIds.length > 0
                                        onClicked: root.clearSelection()
                                    }
                                }
                            }
                        }
                    }

                    // Tier 2B: Screen Edge Geometry, Spacing, Scale & Curvature Cards
                    GridLayout {
                        id: edgeCardsGrid
                        parent: root.splitSideDocks ? rightEdgeDockScrollContent : dockTrayColumn
                        columns: root.splitSideDocks ? 1 : 3
                        visible: root.splitSideDocks ? (root.rightDockTab === "edge") : (root.activeDockTab === "edge")
                        Layout.fillWidth: true
                        Layout.fillHeight: !root.splitSideDocks
                        rowSpacing: 8 * Appearance.fontSizeScale
                        columnSpacing: 8 * Appearance.fontSizeScale

                        // Card 1: Active Screen Edge & Physical Thickness
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: !root.splitSideDocks
                            Layout.preferredWidth: root.splitSideDocks ? -1 : 1
                            Layout.preferredHeight: root.splitSideDocks ? implicitHeight : -1
                            implicitHeight: edgeCard1Col.implicitHeight + 16
                            radius: 12
                            color: Qt.alpha(Appearance.colors.colLayer2, 0.46)
                            border.width: 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

                            ColumnLayout {
                                id: edgeCard1Col
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: root.splitSideDocks ? undefined : parent.bottom
                                anchors.margins: 8
                                spacing: 6 * Appearance.fontSizeScale

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    StyledText {
                                        visible: toolbarScroll.width >= 900 * Appearance.fontSizeScale
                                        text: Translation.tr("Edge")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colSubtext
                                    }

                                    Rectangle {
                                        objectName: root.useHorizontalDock ? "abyssEditingEdgeSelector" : ""
                                        Layout.fillWidth: true
                                        implicitHeight: 26 * Appearance.fontSizeScale
                                        radius: 13
                                        color: Qt.alpha(Appearance.colors.colLayer3, 0.56)
                                        border.width: 1
                                        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

                                        RowLayout {
                                            anchors.fill: parent
                                            anchors.margins: 2
                                            spacing: 2

                                            Repeater {
                                                model: [
                                                    { key: "top", label: Translation.tr("Top") },
                                                    { key: "bottom", label: Translation.tr("Bottom") },
                                                    { key: "left", label: Translation.tr("Left") },
                                                    { key: "right", label: Translation.tr("Right") }
                                                ]
                                                delegate: Rectangle {
                                                    required property var modelData
                                                    readonly property bool isCurrentEdge: root.editingEdge === modelData.key
                                                    objectName: root.useHorizontalDock ? ("abyssEdgePill_" + modelData.key) : ""
                                                    Layout.fillWidth: true
                                                    Layout.fillHeight: true
                                                    radius: 11
                                                    color: isCurrentEdge
                                                        ? Appearance.colors.colPrimaryContainer
                                                        : (edgePillMouse.containsMouse
                                                            ? Qt.alpha(Appearance.colors.colOnLayer1, 0.08)
                                                            : "transparent")

                                                    StyledText {
                                                        anchors.centerIn: parent
                                                        text: String(modelData.label)
                                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                                        font.weight: isCurrentEdge ? Font.DemiBold : Font.Medium
                                                        color: isCurrentEdge
                                                            ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                                            : Appearance.colors.colSubtext
                                                    }

                                                    MouseArea {
                                                        id: edgePillMouse
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        cursorShape: Qt.PointingHandCursor
                                                        onClicked: root.editingEdge = modelData.key
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    AbyssButton {
                                        editorSquare: true
                                        compact: true
                                        text: "Inherit surface"
                                        glyph: "layers"
                                        description: "Inherit the physical surface thickness"
                                        Layout.preferredWidth: 28 * Appearance.fontSizeScale
                                        Layout.preferredHeight: 28 * Appearance.fontSizeScale
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: (root.edgeThicknesses[root.editingEdge] ?? -1) >= 0
                                        onClicked: root.edgeThicknesses = Object.assign(
                                            {}, root.edgeThicknesses,
                                            {[root.editingEdge]: -1})
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssRoundZeroCorners" : ""
                                        text: "Round inner corners at 0 px"
                                        glyph: "rounded_corner"
                                        compact: true
                                        editorSquare: true
                                        checkable: true
                                        description: enabled
                                            ? "Round the workspace-side inner corners when the physical Edge is 0 px wide."
                                            : "Set physical Edge width to 0 px to enable inner-corner rounding."
                                        Layout.preferredWidth: 28 * Appearance.fontSizeScale
                                        Layout.preferredHeight: 28 * Appearance.fontSizeScale
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: Placement.edgeThickness(root.draftOptions, root.editingEdge) === 0
                                        checked: root.edgeRoundZeroCorners[root.editingEdge] === true
                                        onToggled: root.edgeRoundZeroCorners = Object.assign(
                                            {}, root.edgeRoundZeroCorners,
                                            {[root.editingEdge]: checked})
                                    }

                                    AbyssSlider {
                                        objectName: root.useHorizontalDock ? "abyssEdgeWidthSlider" : ""
                                        editorCompact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 75 * Appearance.fontSizeScale
                                        unit: "px"
                                        from: 0
                                        to: 40
                                        stepSize: 1
                                        value: Placement.edgeThickness(root.draftOptions, root.editingEdge)
                                        onPressedChanged: pressed ? root.beginEdgeSliderDrag("edgeWidth") : root.endEdgeSliderDrag()
                                        onMoved: root.queueEdgeSliderCommit("edgeWidth", root.editingEdge, value, !pressed)
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssScaleModulesToggle" : ""
                                        editorSquare: true
                                        compact: true
                                        checkable: true
                                        text: "Width affects modules"
                                        glyph: "width"
                                        description: "Scale modules: scale inherited modules with this Edge (0px hides them), or change only the bare Edge and retain local module bulges. Custom module sizes stay independent."
                                        Layout.preferredWidth: 28 * Appearance.fontSizeScale
                                        Layout.preferredHeight: 28 * Appearance.fontSizeScale
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        checked: root.edgeWidthAffectsModules[root.editingEdge] !== false
                                        onToggled: root.edgeWidthAffectsModules = Object.assign(
                                            {}, root.edgeWidthAffectsModules,
                                            {[root.editingEdge]: checked})
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: Translation.tr("Scale modules")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssExpandWholeEdgeToggle" : ""
                                        editorSquare: true
                                        compact: true
                                        checkable: true
                                        text: "Expand whole Edge"
                                        glyph: "fit_screen"
                                        description: "Expand a single module across the whole Edge; turn off to expand only its local surface."
                                        Layout.preferredWidth: 28 * Appearance.fontSizeScale
                                        Layout.preferredHeight: 28 * Appearance.fontSizeScale
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        enabled: root.draft.filter(
                                            p => p.enabled && p.edge === root.editingEdge && p.detached !== true && p.cornerWrap !== true && !Placement.isUnifiedKind(p.kind)).length === 1
                                        checked: root.singleModuleExpansion[root.editingEdge] !== "local"
                                        onToggled: root.singleModuleExpansion = Object.assign(
                                            {}, root.singleModuleExpansion,
                                            {[root.editingEdge]: checked ? "edge" : "local"})
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: Translation.tr("Whole edge")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }
                                }
                            }
                        }

                        // Card 2: Gap, Edge Size & Module Scale
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: !root.splitSideDocks
                            Layout.preferredWidth: root.splitSideDocks ? -1 : 1
                            Layout.preferredHeight: root.splitSideDocks ? implicitHeight : -1
                            implicitHeight: edgeCard2Col.implicitHeight + 16
                            radius: 12
                            color: Qt.alpha(Appearance.colors.colLayer2, 0.46)
                            border.width: 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

                            ColumnLayout {
                                id: edgeCard2Col
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: root.splitSideDocks ? undefined : parent.bottom
                                anchors.margins: 8
                                spacing: 5 * Appearance.fontSizeScale

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    MaterialSymbol {
                                        text: "space_bar"
                                        iconSize: 15 * Appearance.fontSizeScale
                                        color: Appearance.colors.colSubtext
                                    }
                                    StyledText {
                                        Layout.preferredWidth: 42 * Appearance.fontSizeScale
                                        elide: Text.ElideRight
                                        text: Translation.tr("Gap")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }
                                    AbyssSlider {
                                        objectName: root.useHorizontalDock ? "abyssEdgeGapSlider" : ""
                                        editorCompact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 75 * Appearance.fontSizeScale
                                        unit: "px"
                                        from: 0
                                        to: 32
                                        stepSize: 1
                                        value: root.gap
                                        onPressedChanged: pressed ? root.beginEdgeSliderDrag("gap") : root.endEdgeSliderDrag()
                                        onMoved: root.queueEdgeSliderCommit("gap", root.editingEdge, value, !pressed)
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    MaterialSymbol {
                                        text: "aspect_ratio"
                                        iconSize: 15 * Appearance.fontSizeScale
                                        color: Appearance.colors.colSubtext
                                    }
                                    StyledText {
                                        Layout.preferredWidth: 42 * Appearance.fontSizeScale
                                        elide: Text.ElideRight
                                        text: Translation.tr("Span")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }
                                    AbyssSlider {
                                        objectName: root.useHorizontalDock ? "abyssEdgeSizeSlider" : ""
                                        editorCompact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 75 * Appearance.fontSizeScale
                                        from: .6
                                        to: 1.8
                                        stepSize: .01
                                        value: Placement.edgeSize(root.draftOptions, root.editingEdge)
                                        onPressedChanged: pressed ? root.beginEdgeSliderDrag("edgeSize") : root.endEdgeSliderDrag()
                                        onMoved: root.queueEdgeSliderCommit("edgeSize", root.editingEdge, value, !pressed)
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    MaterialSymbol {
                                        text: "zoom_out_map"
                                        iconSize: 15 * Appearance.fontSizeScale
                                        color: Appearance.colors.colSubtext
                                    }
                                    StyledText {
                                        Layout.preferredWidth: 42 * Appearance.fontSizeScale
                                        elide: Text.ElideRight
                                        text: Translation.tr("Scale")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }
                                    AbyssSlider {
                                        objectName: root.useHorizontalDock ? "abyssScaleModulesSlider" : ""
                                        editorCompact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 75 * Appearance.fontSizeScale
                                        from: .6
                                        to: 1.8
                                        stepSize: .01
                                        value: root.moduleScale
                                        onPressedChanged: pressed ? root.beginEdgeSliderDrag("moduleScale") : root.endEdgeSliderDrag()
                                        onMoved: root.queueEdgeSliderCommit("moduleScale", root.editingEdge, value, !pressed)
                                        StyledToolTip { text: "Overall module scale" }
                                    }
                                }
                            }
                        }

                        // Card 3: Module Welding & Corner Radius
                        Rectangle {
                            Layout.fillWidth: true
                            Layout.fillHeight: !root.splitSideDocks
                            Layout.preferredWidth: root.splitSideDocks ? -1 : 1
                            Layout.preferredHeight: root.splitSideDocks ? implicitHeight : -1
                            implicitHeight: edgeCard3Col.implicitHeight + 16
                            radius: 12
                            color: Qt.alpha(Appearance.colors.colLayer2, 0.46)
                            border.width: 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

                            ColumnLayout {
                                id: edgeCard3Col
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.bottom: root.splitSideDocks ? undefined : parent.bottom
                                anchors.margins: 8
                                spacing: 6 * Appearance.fontSizeScale

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6

                                    StyledText {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: Translation.tr("Module Radius")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnLayer1
                                    }

                                    Rectangle {
                                        implicitHeight: 18
                                        implicitWidth: edgeCurveStatusText.implicitWidth + 10
                                        radius: 9
                                        color: Qt.alpha(Appearance.colors.colLayer3, 0.72)

                                        StyledText {
                                            id: edgeCurveStatusText
                                            anchors.centerIn: parent
                                            text: root.edgeWidthAffectsModules[root.editingEdge] === false
                                                ? Translation.tr("Local bulge")
                                                : Translation.tr("Edge-coupled")
                                            font.pixelSize: 9 * Appearance.fontSizeScale
                                            color: Appearance.colors.colSubtext
                                        }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    AbyssButton {
                                        objectName: root.useHorizontalDock ? "abyssModuleRoundingAction" : ""
                                        text: "Inherit rounding"
                                        glyph: "rounded_corner"
                                        compact: true
                                        editorSquare: true
                                        checkable: true
                                        description: checked
                                            ? "Inherited module rounding. Toggle off to use a custom radius."
                                            : "Custom module rounding. Toggle on to inherit shared curvature."
                                        Layout.preferredWidth: 28 * Appearance.fontSizeScale
                                        Layout.preferredHeight: 28 * Appearance.fontSizeScale
                                        Layout.maximumWidth: root.editorActionSize
                                        Layout.maximumHeight: root.editorActionSize
                                        checked: (root.edgeModuleRadii[root.editingEdge] ?? -1) < 0
                                        enabled: root.edgeWidthAffectsModules[root.editingEdge] === false
                                        onToggled: {
                                            const radius = root.edgeModuleRadii[root.editingEdge] ?? -1
                                            root.edgeModuleRadii = Object.assign({}, root.edgeModuleRadii, {
                                                [root.editingEdge]: checked ? -1
                                                    : (radius >= 0 ? radius : AbyssStyle.neckRadius)
                                            })
                                        }
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: Translation.tr("Auto radius")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 4

                                    StyledText {
                                        Layout.preferredWidth: 44 * Appearance.fontSizeScale
                                        elide: Text.ElideRight
                                        text: Translation.tr("Radius")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        color: Appearance.colors.colSubtext
                                    }

                                    AbyssSlider {
                                        objectName: root.useHorizontalDock ? "abyssModuleRounding" : ""
                                        editorCompact: true
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 75 * Appearance.fontSizeScale
                                        enabled: root.edgeWidthAffectsModules[root.editingEdge] === false
                                        unit: "px"
                                        from: 0
                                        to: 64
                                        stepSize: 1
                                        value: (root.edgeModuleRadii[root.editingEdge] ?? -1) < 0
                                            ? AbyssStyle.neckRadius : root.edgeModuleRadii[root.editingEdge]
                                        onPressedChanged: pressed ? root.beginEdgeSliderDrag("edgeRadius") : root.endEdgeSliderDrag()
                                        onMoved: root.queueEdgeSliderCommit("edgeRadius", root.editingEdge, value, !pressed)
                                    }
                                }
                            }
                        }
                    }

                    // Tier 2C: Popups & Panels (IPC / OSD Placement Configurator — hosted in Right Dock with Screen Edge)
                    Rectangle {
                        id: popupsDockCard
                        parent: root.splitSideDocks ? rightEdgeDockScrollContent : dockTrayColumn
                        visible: root.splitSideDocks ? (root.rightDockTab === "popups") : (root.activeDockTab === "popups")
                        Layout.fillWidth: true
                        Layout.fillHeight: !root.splitSideDocks
                        Layout.preferredHeight: root.splitSideDocks ? implicitHeight : -1
                        implicitHeight: popupsCardColumn.implicitHeight + (root.splitSideDocks ? 12 : 20)
                        radius: 12
                        color: Qt.alpha(Appearance.colors.colLayer2, 0.46)
                        border.width: 1
                        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

                        ColumnLayout {
                            id: popupsCardColumn
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: root.splitSideDocks ? undefined : parent.bottom
                            anchors.margins: root.splitSideDocks ? 6 : 10
                            spacing: 6 * Appearance.fontSizeScale

                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6

                                MaterialSymbol {
                                    text: "open_in_new"
                                    iconSize: 16 * Appearance.fontSizeScale
                                    color: Appearance.colors.colPrimary
                                }

                                StyledText {
                                    Layout.fillWidth: root.splitSideDocks
                                    elide: Text.ElideRight
                                    text: root.splitSideDocks
                                        ? Translation.tr("Popups & Panels")
                                        : Translation.tr("OSD & Indicator Placement")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnLayer1
                                }

                                StyledText {
                                    visible: !root.splitSideDocks
                                    Layout.fillWidth: true
                                    elide: Text.ElideRight
                                    text: Translation.tr("Drag the live preview on any Screen Edge or choose an alignment below")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                }

                                DockTogglePill {
                                    visible: root.splitSideDocks
                                    objectName: root.splitSideDocks ? "abyssEditorIpcMode" : ""
                                    icon: "open_with"
                                    active: root.editingPopups
                                    tooltipText: root.editingPopups
                                        ? Translation.tr("Live OSD drag preview active — click to return to module handles")
                                        : Translation.tr("Show live OSD preview on Desktop Stage to drag")
                                    onClicked: root.editingPopups = !root.editingPopups
                                }

                                DockTogglePill {
                                    visible: root.splitSideDocks
                                    icon: "restart_alt"
                                    active: false
                                    tooltipText: Translation.tr("Reset selected IPC position")
                                    onClicked: previewPositions.apply(null)
                                }

                                StyledText {
                                    visible: !root.splitSideDocks
                                    text: Translation.tr("Scope")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                }

                                Item {
                                    id: inlineDockScopeHost
                                    visible: !root.splitSideDocks
                                    Layout.preferredWidth: 124 * Appearance.fontSizeScale
                                    Layout.maximumWidth: 150 * Appearance.fontSizeScale
                                    implicitWidth: 124 * Appearance.fontSizeScale
                                    implicitHeight: 28 * Appearance.fontSizeScale
                                }
                            }

                            RowLayout {
                                visible: root.splitSideDocks
                                Layout.fillWidth: true
                                spacing: 6

                                StyledText {
                                    text: Translation.tr("Scope")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                }

                                Item {
                                    id: sideDockScopeHost
                                    Layout.fillWidth: true
                                    implicitHeight: 28 * Appearance.fontSizeScale

                                    StyledComboBox {
                                        id: dockIpcOutputChoice
                                        parent: root.splitSideDocks ? sideDockScopeHost : inlineDockScopeHost
                                        objectName: root.useHorizontalDock ? "abyssEditorIpcOutput" : ""
                                        x: 0
                                        y: 0
                                        width: root.splitSideDocks ? sideDockScopeHost.width : inlineDockScopeHost.width
                                        baseHeight: 28 * Appearance.fontSizeScale
                                        popupMinimumWidth: 150 * Appearance.fontSizeScale
                                        textRole: "label"
                                        valueRole: "value"
                                        model: [
                                            {label: "All outputs", value: ""},
                                            {label: root.outputName, value: root.outputName}
                                        ]
                                        currentIndex: model.findIndex(option => option.value === (root.outputOnly ? root.outputName : ""))
                                        onActivated: root.outputOnly = currentValue !== ""
                                        StyledToolTip { text: Translation.tr("Edit this output or all outputs") }
                                    }
                                }
                            }

                            Item {
                                id: dockPopupsHost
                                Layout.fillWidth: true
                                Layout.fillHeight: !root.splitSideDocks
                                Layout.minimumHeight: root.splitSideDocks ? previewPositions.implicitHeight : 0
                                Layout.preferredHeight: previewPositions.implicitHeight
                                implicitHeight: previewPositions.implicitHeight
                            }
                        }
                    }

                    // Tier 2C-bis: Contextual Per-Module Settings Card (Right Dock Module tab)
                    Rectangle {
                        id: moduleSettingsDockCard
                        objectName: "abyssModuleSettingsDockCard"
                        parent: root.splitSideDocks ? rightEdgeDockScrollContent : dockTrayColumn
                        visible: root.splitSideDocks ? (root.rightDockTab === "module") : (root.activeDockTab === "module")
                        Layout.fillWidth: true
                        Layout.fillHeight: !root.splitSideDocks
                        Layout.preferredHeight: root.splitSideDocks ? implicitHeight : -1
                        implicitHeight: (moduleSettingsBodyLoader.item?.implicitHeight ?? 0) + (root.splitSideDocks ? 20 : 24)
                        radius: 12
                        color: Qt.alpha(Appearance.colors.colLayer2, 0.46)
                        border.width: 1
                        border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)

                        Loader {
                            id: moduleSettingsBodyLoader
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.top: parent.top
                            anchors.bottom: root.splitSideDocks ? undefined : parent.bottom
                            anchors.margins: root.splitSideDocks ? 10 : 12
                            active: root._moduleSettingsEverLoaded || (root.visible && moduleSettingsDockCard.visible)
                            visible: active
                            sourceComponent: ColumnLayout {
                            id: moduleSettingsCardCol
                            spacing: 8 * Appearance.fontSizeScale

                            // Empty state: select a configurable module via quick-jump chips
                            ColumnLayout {
                                visible: !root.selectedModuleHasSettings
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 6 * Appearance.fontSizeScale

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 6

                                    MaterialSymbol {
                                        text: "tune"
                                        iconSize: 16 * Appearance.fontSizeScale
                                        color: Appearance.colors.colPrimary
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        elide: Text.ElideRight
                                        text: Translation.tr("Select a configurable module")
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnLayer1
                                    }
                                }

                                Flow {
                                    objectName: "abyssModuleSettingsQuickJumpFlow"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 5

                                    Repeater {
                                        model: root.availableConfigurableKinds
                                        delegate: Rectangle {
                                            id: jumpChip
                                            required property string modelData
                                            objectName: "abyssModuleQuickJump_" + modelData
                                            implicitHeight: 26 * Appearance.fontSizeScale
                                            implicitWidth: Math.min(parent ? parent.width : 200, jumpChipRow.implicitWidth + 14)
                                            radius: 13
                                            color: jumpChipMouse.containsMouse
                                                ? Appearance.colors.colLayer2Hover
                                                : Qt.alpha(Appearance.colors.colLayer3, 0.70)
                                            border.width: 1
                                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)

                                            Row {
                                                id: jumpChipRow
                                                anchors.centerIn: parent
                                                width: Math.min(implicitWidth, Math.max(0, jumpChip.width - 10))
                                                spacing: 4

                                                MaterialSymbol {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: root.moduleGlyph(jumpChip.modelData)
                                                    iconSize: 13 * Appearance.fontSizeScale
                                                    color: Appearance.colors.colPrimary
                                                }

                                                StyledText {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    width: Math.min(implicitWidth, Math.max(0, jumpChipRow.width - 17))
                                                    elide: Text.ElideRight
                                                    text: Placement.label(jumpChip.modelData)
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    font.weight: Font.Medium
                                                    color: Appearance.colors.colOnLayer1
                                                }
                                            }

                                            MouseArea {
                                                id: jumpChipMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.selectConfigurableKind(jumpChip.modelData)
                                            }
                                        }
                                    }
                                }
                            }

                            // Active configurable module settings
                            ColumnLayout {
                                visible: root.selectedModuleHasSettings
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 8 * Appearance.fontSizeScale

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 6

                                    MaterialSymbol {
                                        Layout.alignment: Qt.AlignVCenter
                                        text: root.selectedModuleHasSettings
                                            ? root.moduleGlyph(root.selectedModuleSettingsKind)
                                            : "tune"
                                        iconSize: 16 * Appearance.fontSizeScale
                                        color: Appearance.colors.colPrimary
                                    }

                                    StyledText {
                                        objectName: "abyssModuleSettingsHeaderTitle"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.alignment: Qt.AlignVCenter
                                        verticalAlignment: Text.AlignVCenter
                                        elide: Text.ElideRight
                                        text: root.selectedModuleHasSettings
                                            ? (Placement.label(root.selectedModuleSettingsKind)
                                                + (root.multiSelect ? (" · " + root.targets.length) : ""))
                                            : ""
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.weight: Font.DemiBold
                                        color: Appearance.colors.colOnLayer1
                                    }

                                    DockTogglePill {
                                        objectName: "abyssModuleSettingsReset"
                                        Layout.alignment: Qt.AlignVCenter
                                        implicitWidth: 28
                                        implicitHeight: 28
                                        width: 28
                                        height: 28
                                        radius: 14
                                        icon: "restart_alt"
                                        active: false
                                        tooltipText: Translation.tr("Reset module settings")
                                        onClicked: root.resetSelectedModuleSettings()
                                    }
                                }

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 1
                                    color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.22)
                                }

                                // ── Cava Equalizer ──
                                ColumnLayout {
                                    visible: root.selectedModuleSettingsKind === "cava"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 8 * Appearance.fontSizeScale

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 8 * Appearance.fontSizeScale

                                        StyledText {
                                            Layout.preferredWidth: 56 * Appearance.fontSizeScale
                                            Layout.minimumWidth: 0
                                            Layout.alignment: Qt.AlignVCenter
                                            verticalAlignment: Text.AlignVCenter
                                            elide: Text.ElideRight
                                            text: Translation.tr("Style")
                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colSubtext
                                        }

                                        StyledComboBox {
                                            id: moduleDockCavaStyleChoice
                                            objectName: root.splitSideDocks ? "abyssModuleCavaStyle" : "abyssModuleCavaStylePanel"
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.alignment: Qt.AlignVCenter
                                            baseHeight: 28 * Appearance.fontSizeScale
                                            labelPixelSize: Appearance.font.pixelSize.smaller
                                            popupMinimumWidth: 120 * Appearance.fontSizeScale
                                            model: root.cavaStyleOptions
                                            textRole: "label"
                                            valueRole: "value"
                                            currentIndex: Math.max(0, model.findIndex(opt => opt.value === root.selectedCavaStyle))
                                            displayText: root.mixedSelectionCavaStyle ? Translation.tr("Mixed style") : currentText
                                            enabled: root.allTargetsCava
                                            onActivated: root.change("cavaStyle", currentValue)
                                            StyledToolTip { text: Translation.tr("Cava visualization style for this module") }
                                        }
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Width")
                                        sliderObjectName: "abyssModuleCavaWidthSlider"
                                        from: 48
                                        to: 480
                                        stepSize: 8
                                        value: Number(root.effectiveModuleSetting("cava", "width", 120))
                                        tooltipText: Translation.tr("Width of Cava Equalizer module (px)")
                                        onSliderMoved: nextVal => root.setModuleSetting("cava", "width", Math.round(nextVal))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Spacing")
                                        sliderObjectName: "abyssModuleCavaSpacingSlider"
                                        from: 1
                                        to: 6
                                        stepSize: 1
                                        value: Number(root.effectiveModuleSetting("cava", "barSpacing", 2))
                                        tooltipText: Translation.tr("Gap between equalizer bars (px)")
                                        onSliderMoved: nextVal => root.setModuleSetting("cava", "barSpacing", Math.round(nextVal))
                                    }

                                    ModuleSegmentedRow {
                                        labelText: Translation.tr("Colors")
                                        selectorObjectName: "abyssModuleCavaColorSource"
                                        currentValue: {
                                            void root.selected
                                            void Config.revision
                                            return String(root.effectiveModuleSetting("cava", "colorSource", "theme"))
                                        }
                                        options: [
                                            { label: Translation.tr("Theme"), value: "theme" },
                                            { label: Translation.tr("Vibrant"), value: "vibrant" },
                                            { label: Translation.tr("Cover"), value: "cover" }
                                        ]
                                        onOptionSelected: val => root.setModuleSetting("cava", "colorSource", val)
                                    }

                                    RowLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        spacing: 3

                                        Repeater {
                                            model: {
                                                void root.selected
                                                void Config.revision
                                                void CavaTheme.themeColors
                                                void CavaTheme.vibrantColors
                                                void CavaTheme.coverColors
                                                return CavaTheme.colorsFor(
                                                    String(root.effectiveModuleSetting("cava", "colorSource", "theme")),
                                                    Number(root.effectiveModuleSetting("cava", "gradientCount", 8))
                                                )
                                            }
                                            delegate: Rectangle {
                                                required property var modelData
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                implicitHeight: 6
                                                radius: 3
                                                color: modelData
                                            }
                                        }
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Gradient")
                                        unit: ""
                                        sliderObjectName: "abyssModuleCavaGradientSlider"
                                        from: 1
                                        to: 8
                                        stepSize: 1
                                        value: Number(root.effectiveModuleSetting("cava", "gradientCount", 8))
                                        tooltipText: Translation.tr("Gradient color stops (1 = solid)")
                                        onSliderMoved: nextVal => root.setModuleSetting("cava", "gradientCount", Math.round(nextVal))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Bars")
                                        unit: ""
                                        sliderObjectName: "abyssModuleCavaBarsSlider"
                                        from: 0
                                        to: 200
                                        stepSize: 8
                                        value: Number(root.effectiveModuleSetting("cava", "bars", 0))
                                        tooltipText: Translation.tr("Frequency bars (0 = auto)")
                                        onSliderMoved: nextVal => root.setModuleSetting("cava", "bars", Math.round(nextVal))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Opacity")
                                        unit: "%"
                                        sliderObjectName: "abyssModuleCavaWaveOpacitySlider"
                                        from: 0.05
                                        to: 1.0
                                        stepSize: 0.05
                                        value: Math.max(0.05, Math.min(1.0, Number(root.effectiveModuleSetting("cava", "waveOpacity", 30)) / 100))
                                        tooltipText: Translation.tr("Wave and ribbon fill opacity")
                                        onSliderMoved: nextVal => root.setModuleSetting("cava", "waveOpacity", Math.round(nextVal * 100))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Sensitivity")
                                        labelWidth: 72 * Appearance.fontSizeScale
                                        unit: "%"
                                        sliderObjectName: "abyssModuleCavaSensitivitySlider"
                                        from: 0.1
                                        to: 5.0
                                        stepSize: 0.1
                                        value: Math.max(0.1, Math.min(5.0, Number(Config.options?.appearance?.cava?.sensitivity ?? 100) / 100))
                                        tooltipText: Translation.tr("Audio sensitivity for Cava visualizers")
                                        onSliderMoved: nextVal => Config.setNestedValue("appearance.cava.sensitivity", Math.round(nextVal * 100))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Framerate")
                                        labelWidth: 72 * Appearance.fontSizeScale
                                        unit: "fps"
                                        sliderObjectName: "abyssModuleCavaFramerateSlider"
                                        from: 30
                                        to: 165
                                        stepSize: 5
                                        value: Math.max(30, Math.min(165, Number(Config.options?.appearance?.cava?.framerate ?? 30)))
                                        tooltipText: Translation.tr("Target refresh rate for Cava visualizers")
                                        onSliderMoved: nextVal => Config.setNestedValue("appearance.cava.framerate", Math.round(nextVal))
                                    }

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Stereo")
                                        glyph: "headphones"
                                        toggleObjectName: "abyssModuleCavaStereoSwitch"
                                        activeChecked: Boolean(root.effectiveModuleSetting("cava", "stereo", true))
                                        onToggled: nextVal => {
                                            root.setModuleSetting("cava", "stereo", nextVal)
                                            Config.setNestedValue("appearance.cava.stereo", nextVal)
                                        }
                                    }
                                }

                                // ── Active window ──
                                ColumnLayout {
                                    visible: root.selectedModuleSettingsKind === "activeWindow"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 8 * Appearance.fontSizeScale

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Max width")
                                        labelWidth: 68 * Appearance.fontSizeScale
                                        sliderObjectName: "abyssModuleActiveWindowWidthSlider"
                                        from: 120
                                        to: 420
                                        stepSize: 10
                                        value: Number(root.effectiveModuleSetting("activeWindow", "width", 220))
                                        tooltipText: Translation.tr("Maximum content width (px)")
                                        onSliderMoved: nextVal => root.setModuleSetting("activeWindow", "width", Math.round(nextVal))
                                    }
                                }

                                // ── Media ──
                                ColumnLayout {
                                    visible: root.selectedModuleSettingsKind === "media"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 8 * Appearance.fontSizeScale

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Width")
                                        sliderObjectName: "abyssModuleMediaWidthSlider"
                                        from: 120
                                        to: 320
                                        stepSize: 10
                                        value: Number(root.effectiveModuleSetting("media", "width", 180))
                                        tooltipText: Translation.tr("Media module width (px)")
                                        onSliderMoved: nextVal => root.setModuleSetting("media", "width", Math.round(nextVal))
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleMediaFilterDuplicatePlayers"
                                        labelText: Translation.tr("Filter duplicate players")
                                        glyph: "filter_alt"
                                        activeChecked: Boolean(Config.options?.media?.filterDuplicatePlayers ?? true)
                                        onToggled: nextVal => Config.setNestedValue("media.filterDuplicatePlayers", nextVal)
                                    }
                                }

                                // ── Workspaces ──
                                ColumnLayout {
                                    id: workspacesModuleSettingsCol
                                    visible: root.selectedModuleSettingsKind === "workspaces"
                                    readonly property var wsCfg: {
                                        void root.selected
                                        void Config.revision
                                        return {
                                            style: String(root.effectiveModuleSetting("workspaces", "style", "default")),
                                            scrollBehavior: String(root.effectiveModuleSetting("workspaces", "scrollBehavior", "workspace")),
                                            alwaysShowNumbers: Boolean(root.effectiveModuleSetting("workspaces", "alwaysShowNumbers", false)),
                                            showAppIcons: Boolean(root.effectiveModuleSetting("workspaces", "showAppIcons", true)),
                                            monochromeIcons: Boolean(root.effectiveModuleSetting("workspaces", "monochromeIcons", true)),
                                            dynamicCount: Boolean(root.effectiveModuleSetting("workspaces", "dynamicCount", true))
                                        }
                                    }
                                    readonly property bool pacmanSelected: String(wsCfg.style ?? "default") === "pacman"
                                    readonly property bool showAppIcons: Boolean(wsCfg.showAppIcons ?? true)
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 6 * Appearance.fontSizeScale

                                    ModuleSegmentedRow {
                                        labelText: Translation.tr("Style")
                                        selectorObjectName: "abyssModuleWorkspacesStyle"
                                        currentValue: String(workspacesModuleSettingsCol.wsCfg.style ?? "default")
                                        options: [
                                            { label: Translation.tr("Default"), value: "default" },
                                            { label: Translation.tr("Pacman"), value: "pacman" }
                                        ]
                                        onOptionSelected: val => root.setModuleSetting("workspaces", "style", val)
                                    }

                                    ModuleSegmentedRow {
                                        visible: CompositorService.isNiri
                                        labelText: Translation.tr("Scroll")
                                        selectorObjectName: "abyssModuleWorkspacesScroll"
                                        currentValue: String(workspacesModuleSettingsCol.wsCfg.scrollBehavior ?? "workspace")
                                        options: [
                                            { label: Translation.tr("Workspaces"), value: "workspace" },
                                            { label: Translation.tr("Columns"), value: "column" }
                                        ]
                                        onOptionSelected: val => root.setModuleSetting("workspaces", "scrollBehavior", val)
                                    }

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Always show numbers")
                                        glyph: "counter_1"
                                        opacity: workspacesModuleSettingsCol.pacmanSelected ? 0.55 : 1
                                        activeChecked: Boolean(workspacesModuleSettingsCol.wsCfg.alwaysShowNumbers ?? false)
                                        onToggled: nextVal => root.setModuleSetting("workspaces", "alwaysShowNumbers", nextVal)
                                    }

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Show app icons")
                                        glyph: "award_star"
                                        opacity: workspacesModuleSettingsCol.pacmanSelected ? 0.55 : 1
                                        activeChecked: workspacesModuleSettingsCol.showAppIcons
                                        onToggled: nextVal => root.setModuleSetting("workspaces", "showAppIcons", nextVal)
                                    }

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Tint app icons")
                                        glyph: "colors"
                                        controlEnabled: workspacesModuleSettingsCol.showAppIcons
                                        opacity: !controlEnabled ? 0.5 : (workspacesModuleSettingsCol.pacmanSelected ? 0.55 : 1)
                                        activeChecked: Boolean(workspacesModuleSettingsCol.wsCfg.monochromeIcons ?? true)
                                        onToggled: nextVal => root.setModuleSetting("workspaces", "monochromeIcons", nextVal)
                                    }

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Dynamic count")
                                        glyph: "dynamic_feed"
                                        activeChecked: Boolean(workspacesModuleSettingsCol.wsCfg.dynamicCount ?? true)
                                        onToggled: nextVal => root.setModuleSetting("workspaces", "dynamicCount", nextVal)
                                    }
                                }

                                // ── System tray ──
                                ColumnLayout {
                                    id: trayModuleSettingsCol
                                    visible: root.selectedModuleSettingsKind === "tray"
                                    readonly property var trayCfg: {
                                        void root.selected
                                        void Config.revision
                                        return {
                                            monochromeIcons: Boolean(root.effectiveModuleSetting("tray", "monochromeIcons", true)),
                                            filterPassive: Boolean(root.effectiveModuleSetting("tray", "filterPassive", true))
                                        }
                                    }
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 4 * Appearance.fontSizeScale

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Monochrome icons")
                                        glyph: "colors"
                                        activeChecked: Boolean(trayModuleSettingsCol.trayCfg.monochromeIcons ?? true)
                                        onToggled: nextVal => root.setModuleSetting("tray", "monochromeIcons", nextVal)
                                    }

                                    ModuleToggleRow {
                                        labelText: Translation.tr("Filter passive items")
                                        glyph: "visibility_off"
                                        activeChecked: Boolean(trayModuleSettingsCol.trayCfg.filterPassive ?? true)
                                        onToggled: nextVal => root.setModuleSetting("tray", "filterPassive", nextVal)
                                    }
                                }

                                // ── System resources ──
                                RowLayout {
                                    id: resourcesModuleSettingsRow
                                    visible: root.selectedModuleSettingsKind === "resources"
                                    readonly property var resCfg: {
                                        void root.selected
                                        void Config.revision
                                        return {
                                            showMemoryIndicator: Boolean(root.effectiveModuleSetting("resources", "showMemoryIndicator", true)),
                                            showCpuIndicator: Boolean(root.effectiveModuleSetting("resources", "showCpuIndicator", true)),
                                            showGpuIndicator: Boolean(root.effectiveModuleSetting("resources", "showGpuIndicator", true))
                                        }
                                    }
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 4

                                    Repeater {
                                        model: [
                                            { key: "showMemoryIndicator", label: Translation.tr("RAM"), icon: "storage", obj: "abyssModuleResRam" },
                                            { key: "showCpuIndicator", label: Translation.tr("CPU"), icon: "memory", obj: "abyssModuleResCpu" },
                                            { key: "showGpuIndicator", label: Translation.tr("GPU"), icon: "developer_board", obj: "abyssModuleResGpu" }
                                        ]
                                        delegate: Rectangle {
                                            id: resPill
                                            required property var modelData
                                            readonly property bool toggled: Boolean(resourcesModuleSettingsRow.resCfg[modelData.key] ?? true)
                                            objectName: resPill.modelData.obj
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            implicitHeight: 28 * Appearance.fontSizeScale
                                            radius: 14
                                            color: resPill.toggled
                                                ? Appearance.colors.colPrimaryContainer
                                                : (resPillMouse.containsMouse
                                                    ? Appearance.colors.colLayer2Hover
                                                    : Qt.alpha(Appearance.colors.colLayer3, 0.60))
                                            border.width: 1
                                            border.color: resPill.toggled
                                                ? Qt.alpha(Appearance.colors.colPrimary, 0.45)
                                                : Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)

                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 4

                                                MaterialSymbol {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: resPill.modelData.icon
                                                    iconSize: 13 * Appearance.fontSizeScale
                                                    color: resPill.toggled
                                                        ? ColorUtils.ensureReadable(
                                                            Appearance.colors.colOnPrimaryContainer,
                                                            Appearance.colors.colPrimaryContainer,
                                                            5.0
                                                        )
                                                        : Appearance.colors.colSubtext
                                                }

                                                StyledText {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    horizontalAlignment: Text.AlignHCenter
                                                    verticalAlignment: Text.AlignVCenter
                                                    text: resPill.modelData.label
                                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                                    font.weight: resPill.toggled ? Font.DemiBold : Font.Medium
                                                    color: resPill.toggled
                                                        ? ColorUtils.ensureReadable(
                                                            Appearance.colors.colOnPrimaryContainer,
                                                            Appearance.colors.colPrimaryContainer,
                                                            5.0
                                                        )
                                                        : Appearance.colors.colSubtext
                                                }
                                            }

                                            MouseArea {
                                                id: resPillMouse
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                cursorShape: Qt.PointingHandCursor
                                                onClicked: root.setModuleSetting("resources", resPill.modelData.key, !resPill.toggled)
                                            }
                                        }
                                    }
                                }

                                // ── Quick actions ──
                                ColumnLayout {
                                    visible: root.selectedModuleSettingsKind === "utilButtons"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 4 * Appearance.fontSizeScale

                                    QuickActionSettingsEditor {
                                        objectName: "abyssModuleQuickActionsEditor"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        instanceMode: true
                                        instanceConfig: root.selected?.settings ?? null
                                        onInstanceUpdated: nextCfg => root.setModuleSettingsPatch(nextCfg)
                                    }
                                }

                                // ── Dock ──
                                ColumnLayout {
                                    id: dockModuleSettingsCol
                                    visible: root.selectedModuleSettingsKind === "dock"
                                    readonly property var dockCfg: {
                                        void root.selected
                                        void Config.revision
                                        return {
                                            height: Number(root.effectiveModuleSetting("dock", "height", 60)),
                                            iconSize: Number(root.effectiveModuleSetting("dock", "iconSize", 35)),
                                            maxIndicatorDots: Number(root.effectiveModuleSetting("dock", "maxIndicatorDots", 5)),
                                            showRunningApps: Boolean(root.effectiveModuleSetting("dock", "showRunningApps", true)),
                                            showOnDesktop: Boolean(root.effectiveModuleSetting("dock", "showOnDesktop", true)),
                                            showDashboardButton: Boolean(root.effectiveModuleSetting("dock", "showDashboardButton", true)),
                                            monochromeIcons: Boolean(root.effectiveModuleSetting("dock", "monochromeIcons", true)),
                                            separatePinnedFromRunning: Boolean(root.effectiveModuleSetting("dock", "separatePinnedFromRunning", true)),
                                            notificationBadge: Boolean(root.effectiveModuleSetting("dock", "notificationBadge", true)),
                                            smartIndicator: Boolean(root.effectiveModuleSetting("dock", "smartIndicator", true)),
                                            showAllWindowDots: Boolean(root.effectiveModuleSetting("dock", "showAllWindowDots", true))
                                        }
                                    }
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 4 * Appearance.fontSizeScale

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Height")
                                        labelWidth: 84 * Appearance.fontSizeScale
                                        sliderObjectName: "abyssModuleDockHeightSlider"
                                        from: 40
                                        to: 100
                                        stepSize: 2
                                        value: Number(dockModuleSettingsCol.dockCfg.height ?? 60)
                                        tooltipText: Translation.tr("Dock height (px)")
                                        onSliderMoved: nextVal => root.setModuleSetting("dock", "height", Math.round(nextVal))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Icon size")
                                        labelWidth: 84 * Appearance.fontSizeScale
                                        sliderObjectName: "abyssModuleDockIconSizeSlider"
                                        from: 20
                                        to: 60
                                        stepSize: 1
                                        value: Number(dockModuleSettingsCol.dockCfg.iconSize ?? 35)
                                        tooltipText: Translation.tr("Size of dock icons")
                                        onSliderMoved: nextVal => root.setModuleSetting("dock", "iconSize", Math.round(nextVal))
                                    }

                                    ModuleSliderRow {
                                        labelText: Translation.tr("Max window dots")
                                        labelWidth: 84 * Appearance.fontSizeScale
                                        unit: ""
                                        sliderObjectName: "abyssModuleDockMaxDotsSlider"
                                        from: 1
                                        to: 10
                                        stepSize: 1
                                        value: Number(dockModuleSettingsCol.dockCfg.maxIndicatorDots ?? 5)
                                        tooltipText: Translation.tr("Max window indicator dots per app")
                                        onSliderMoved: nextVal => root.setModuleSetting("dock", "maxIndicatorDots", Math.round(nextVal))
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockShowRunningApps"
                                        labelText: Translation.tr("Show running apps")
                                        glyph: "apps"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.showRunningApps ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "showRunningApps", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockShowOnDesktop"
                                        labelText: Translation.tr("Show on desktop")
                                        glyph: "desktop_windows"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.showOnDesktop ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "showOnDesktop", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockShowDashboard"
                                        labelText: Translation.tr("Show Dashboard icon")
                                        glyph: "dashboard"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.showDashboardButton ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "showDashboardButton", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockMonochrome"
                                        labelText: Translation.tr("Tint app icons")
                                        glyph: "colors"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.monochromeIcons ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "monochromeIcons", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockSeparatePinned"
                                        labelText: Translation.tr("Separate pinned & running")
                                        glyph: "vertical_split"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.separatePinnedFromRunning ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "separatePinnedFromRunning", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockBadges"
                                        labelText: Translation.tr("Notification badges")
                                        glyph: "notifications"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.notificationBadge ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "notificationBadge", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockSmartIndicator"
                                        labelText: Translation.tr("Highlight focused window")
                                        glyph: "center_focus_strong"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.smartIndicator ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "smartIndicator", nextVal)
                                    }

                                    ModuleToggleRow {
                                        toggleObjectName: "abyssModuleDockAllWindowDots"
                                        labelText: Translation.tr("Dots for inactive apps")
                                        glyph: "more_horiz"
                                        activeChecked: Boolean(dockModuleSettingsCol.dockCfg.showAllWindowDots ?? true)
                                        onToggled: nextVal => root.setModuleSetting("dock", "showAllWindowDots", nextVal)
                                    }
                                }
                            }
                            }
                        }
                    }

                    // Tier 2D: Layout Presets (built-in samples + saved user presets — lazy-loaded on first Presets visit)
                    Loader {
                        id: presetsDockPane
                        objectName: root.useHorizontalDock ? "abyssPresetsDockPane" : ""
                        active: root._presetsEverLoaded || (root.visible && root.activeDockTab === "presets")
                        visible: active && root.activeDockTab === "presets"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        sourceComponent: ColumnLayout {
                            readonly property alias presetNameInputItem: dockPresetNameField
                            spacing: 6 * Appearance.fontSizeScale

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6 * Appearance.fontSizeScale

                            TextField {
                                id: dockPresetNameField
                                objectName: root.useHorizontalDock ? "abyssPresetNameInput" : ""
                                Layout.fillWidth: true
                                Layout.minimumWidth: 120 * Appearance.fontSizeScale
                                Layout.maximumWidth: 260 * Appearance.fontSizeScale
                                implicitHeight: 30 * Appearance.fontSizeScale
                                text: root.presetNameDraft
                                placeholderText: Translation.tr("Preset name...")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colOnLayer1
                                placeholderTextColor: Appearance.colors.colSubtext
                                selectionColor: Appearance.colors.colPrimaryContainer
                                selectedTextColor: Appearance.colors.colOnPrimaryContainer
                                leftPadding: 10
                                rightPadding: 10
                                onTextEdited: root.presetNameDraft = text
                                Keys.onReturnPressed: event => {
                                    root.saveCurrentPreset(text)
                                    event.accepted = true
                                }
                                Keys.onEnterPressed: event => {
                                    root.saveCurrentPreset(text)
                                    event.accepted = true
                                }
                                Keys.onEscapePressed: event => {
                                    focus = false
                                    event.accepted = true
                                }
                                background: Rectangle {
                                    radius: 8
                                    color: Qt.alpha(Appearance.colors.colLayer2, 0.72)
                                    border.width: dockPresetNameField.activeFocus ? 1.5 : 1
                                    border.color: dockPresetNameField.activeFocus
                                        ? Appearance.colors.colPrimary
                                        : Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)
                                }
                            }

                            RippleButton {
                                id: dockSavePresetBtn
                                objectName: root.useHorizontalDock ? "abyssPresetSaveButton" : ""
                                padding: 0
                                leftPadding: 0
                                rightPadding: 0
                                topPadding: 0
                                bottomPadding: 0
                                implicitWidth: Math.ceil(dockSavePresetRow.implicitWidth) + 22
                                implicitHeight: 30 * Appearance.fontSizeScale
                                buttonRadius: 8
                                colBackground: Appearance.colors.colPrimary
                                colBackgroundHover: Appearance.colors.colPrimaryHover
                                onClicked: root.saveCurrentPreset(dockPresetNameField.text)

                                contentItem: Item {
                                    Row {
                                        id: dockSavePresetRow
                                        anchors.centerIn: parent
                                        spacing: 5
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "bookmark_add"
                                            iconSize: 15 * Appearance.fontSizeScale
                                            color: Appearance.colors.colOnPrimary
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Translation.tr("Save current")
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            font.weight: Font.DemiBold
                                            color: Appearance.colors.colOnPrimary
                                        }
                                    }
                                }
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: Translation.tr("Saves layout, module settings, Screen Edge, Popups & Companion")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Flickable {
                            id: presetsStripFlick
                            objectName: root.useHorizontalDock ? "abyssPresetsStripFlick" : ""
                            visible: root.availablePresets.length > 0
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            clip: true
                            contentWidth: presetsStripRow.implicitWidth
                            contentHeight: height
                            flickableDirection: Flickable.HorizontalFlick
                            boundsBehavior: Flickable.StopAtBounds
                            interactive: contentWidth > width && root.draggingPresetId.length === 0

                            property real _dragPointerFlickX: 0
                            property real _dragGrabOffset: _cardW * 0.5
                            readonly property real _cardW: Math.round(182 * Appearance.fontSizeScale)
                            readonly property real _cardSpacing: 8 * Appearance.fontSizeScale
                            readonly property real _cardStep: _cardW + _cardSpacing

                            Connections {
                                target: root
                                function onDraggingPresetIdChanged(): void {
                                    if (root.draggingPresetId.length === 0)
                                        presetsStripFlick._dragGrabOffset = presetsStripFlick._cardW * 0.5
                                }
                            }

                            function _updatePresetDropTarget(pointerFlickX: real): void {
                                presetsStripFlick._dragPointerFlickX = pointerFlickX
                                const count = root.availablePresets.length
                                if (count <= 0)
                                    return
                                const rowX = pointerFlickX + presetsStripFlick.contentX
                                const cardLeft = rowX - presetsStripFlick._dragGrabOffset
                                const maxSlot = Math.max(0, count - 1)
                                const nextIdx = Math.max(0, Math.min(maxSlot,
                                    Math.round(cardLeft / Math.max(1, presetsStripFlick._cardStep))))
                                root.draggingPresetDropIndex = nextIdx
                            }

                            Rectangle {
                                id: presetDropIndicator
                                objectName: "abyssPresetDropIndicator"
                                parent: presetsStripFlick.contentItem
                                z: 25
                                visible: root.draggingPresetId.length > 0
                                    && root.draggingPresetDropIndex >= 0
                                    && root.draggingPresetDropIndex !== root.draggingPresetFromIndex
                                width: 3
                                height: Math.max(56, presetsStripFlick.height - 14)
                                y: Math.round((presetsStripFlick.height - height) * 0.5)
                                x: {
                                    const step = presetsStripFlick._cardStep
                                    const halfGap = presetsStripFlick._cardSpacing * 0.5
                                    const after = root.draggingPresetDropIndex > root.draggingPresetFromIndex
                                    const boundary = after
                                        ? (root.draggingPresetDropIndex * step + presetsStripFlick._cardW + halfGap)
                                        : (root.draggingPresetDropIndex * step - halfGap)
                                    return Math.max(1, Math.min(Math.max(1, presetsStripRow.width - width - 1),
                                        Math.round(boundary - width * 0.5)))
                                }
                                radius: 1.5
                                color: Appearance.colors.colPrimary
                                Behavior on x {
                                    enabled: Appearance.animationsEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                                    NumberAnimation { duration: 100; easing.type: Easing.OutCubic }
                                }
                            }

                            Timer {
                                id: presetDragAutoScrollTimer
                                interval: 16
                                repeat: true
                                running: root.draggingPresetId.length > 0
                                    && presetsStripFlick.contentWidth > presetsStripFlick.width
                                onTriggered: {
                                    const maxX = Math.max(0, presetsStripFlick.contentWidth - presetsStripFlick.width)
                                    if (maxX <= 0)
                                        return
                                    const px = presetsStripFlick._dragPointerFlickX
                                    const edgeZone = 34
                                    let step = 0
                                    if (px < edgeZone)
                                        step = -Math.max(2, Math.round((edgeZone - Math.max(0, px)) * 0.32))
                                    else if (px > presetsStripFlick.width - edgeZone)
                                        step = Math.max(2, Math.round((Math.min(presetsStripFlick.width, px) - (presetsStripFlick.width - edgeZone)) * 0.32))
                                    if (step === 0)
                                        return
                                    const prevX = presetsStripFlick.contentX
                                    const nextX = Math.max(0, Math.min(maxX, prevX + step))
                                    if (nextX === prevX)
                                        return
                                    presetsStripFlick.contentX = nextX
                                    const appliedDelta = nextX - prevX
                                    const maxCardX = Math.max(0, presetsStripRow.width - presetsStripFlick._cardW)
                                    root.draggingPresetVisualX = Math.max(0, Math.min(maxCardX, root.draggingPresetVisualX + appliedDelta))
                                    presetsStripFlick._updatePresetDropTarget(px)
                                }
                            }

                            WheelHandler {
                                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                                onWheel: event => {
                                    if (toolbarScroll.interactive && Math.abs(event.angleDelta.y) > Math.abs(event.angleDelta.x)) {
                                        event.accepted = false
                                        return
                                    }
                                    const delta = Math.abs(event.angleDelta.x) > Math.abs(event.angleDelta.y)
                                        ? event.angleDelta.x : event.angleDelta.y
                                    const maxX = Math.max(0, presetsStripFlick.contentWidth - presetsStripFlick.width)
                                    presetsStripFlick.contentX = Math.max(0, Math.min(maxX, presetsStripFlick.contentX - delta * 0.65))
                                    event.accepted = true
                                }
                            }

                            Row {
                                id: presetsStripRow
                                height: presetsStripFlick.height
                                spacing: presetsStripFlick._cardSpacing

                                Repeater {
                                    model: (root._presetsEverLoaded || (root.visible && root.activeDockTab === "presets")) ? root.availablePresets : []
                                    delegate: Rectangle {
                                        id: presetCard
                                        required property var modelData
                                        required property int index
                                        objectName: "abyssPresetCard"
                                        readonly property bool isBuiltIn: Boolean(modelData.builtIn)
                                        readonly property bool isLocked: Boolean(modelData.locked)
                                        readonly property bool isRenaming: !isLocked && root.renamingPresetId === modelData.id
                                        readonly property bool isConfirmingDelete: !isLocked && root.confirmDeletePresetId === modelData.id
                                        readonly property bool isDraggingThis: root.draggingPresetId === modelData.id
                                        readonly property bool selected: root.activePresetId === modelData.id
                                        readonly property int moduleCount: (modelData.modules?.placements ?? []).filter(p => p.enabled !== false).length
                                        readonly property int widgetCount: root._presetWidgetCount(modelData)
                                        readonly property real _slotBaseX: index * presetsStripFlick._cardStep
                                        readonly property real _dragOffsetX: {
                                            if (root.draggingPresetId.length === 0)
                                                return 0
                                            if (presetCard.isDraggingThis)
                                                return root.draggingPresetVisualX - presetCard._slotBaseX
                                            const fromIdx = root.draggingPresetFromIndex
                                            const toIdx = root.draggingPresetDropIndex
                                            if (fromIdx < 0 || toIdx < 0 || fromIdx === toIdx)
                                                return 0
                                            if (fromIdx < toIdx && presetCard.index > fromIdx && presetCard.index <= toIdx)
                                                return -presetsStripFlick._cardStep
                                            if (fromIdx > toIdx && presetCard.index >= toIdx && presetCard.index < fromIdx)
                                                return presetsStripFlick._cardStep
                                            return 0
                                        }
                                        width: presetsStripFlick._cardW
                                        height: Math.max(76, presetsStripRow.height - 2)
                                        z: presetCard.isDraggingThis ? 30 : 1
                                        radius: 10
                                        scale: presetCard.isDraggingThis ? 1.03 : 1.0
                                        opacity: presetCard.isDraggingThis ? 0.96 : 1.0
                                        transform: Translate {
                                            x: presetCard._dragOffsetX
                                            Behavior on x {
                                                enabled: Appearance.animationsEnabled
                                                    && !AbyssRenderPolicy.fadeOnlyAnimations
                                                    && root.draggingPresetId.length > 0
                                                    && !presetCard.isDraggingThis
                                                NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                                            }
                                        }
                                        Behavior on scale {
                                            enabled: Appearance.animationsEnabled && !AbyssRenderPolicy.fadeOnlyAnimations
                                            NumberAnimation { duration: 120; easing.type: Easing.OutCubic }
                                        }
                                        color: presetCard.isConfirmingDelete
                                            ? Qt.alpha(Appearance.colors.colError, 0.12)
                                            : (presetCard.selected || presetCard.isDraggingThis
                                                ? Qt.alpha(Appearance.colors.colPrimary, presetCard.isDraggingThis ? 0.22 : 0.16)
                                                : (presetCardMouse.containsMouse
                                                    ? Appearance.colors.colLayer2Hover
                                                    : Qt.alpha(Appearance.colors.colLayer2, 0.62)))
                                        border.width: (presetCard.selected || presetCard.isRenaming || presetCard.isConfirmingDelete || presetCard.isDraggingThis) ? 1.5 : 1
                                        border.color: presetCard.isConfirmingDelete
                                            ? Appearance.colors.colError
                                            : ((presetCard.selected || presetCard.isRenaming || presetCard.isDraggingThis)
                                                ? Appearance.colors.colPrimary
                                                : Qt.alpha(Appearance.colors.colOutlineVariant, 0.26))

                                        MouseArea {
                                            id: presetCardMouse
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            readonly property bool canReorder: !presetCard.isRenaming
                                                && !presetCard.isConfirmingDelete
                                                && root.availablePresets.length > 1
                                            preventStealing: canReorder && pressed
                                            cursorShape: (presetCard.isRenaming || presetCard.isConfirmingDelete)
                                                ? Qt.ArrowCursor
                                                : (presetCard.isDraggingThis ? Qt.ClosedHandCursor : Qt.PointingHandCursor)

                                            property real _pressRowX: 0
                                            property real _startVisualX: 0
                                            property bool _dragTriggered: false

                                            onPressed: mouse => {
                                                _dragTriggered = false
                                                if (!canReorder)
                                                    return
                                                const pt = presetCardMouse.mapToItem(presetsStripFlick, mouse.x, mouse.y)
                                                _pressRowX = pt.x + presetsStripFlick.contentX
                                                _startVisualX = presetCard._slotBaseX
                                                presetsStripFlick._dragGrabOffset = Math.max(0, Math.min(presetsStripFlick._cardW, _pressRowX - _startVisualX))
                                            }
                                            onPositionChanged: mouse => {
                                                if (!pressed || !canReorder)
                                                    return
                                                const pt = presetCardMouse.mapToItem(presetsStripFlick, mouse.x, mouse.y)
                                                const rowX = pt.x + presetsStripFlick.contentX
                                                const dx = rowX - _pressRowX
                                                if (!_dragTriggered) {
                                                    if (Math.abs(dx) < 8)
                                                        return
                                                    _dragTriggered = true
                                                    root.draggingPresetId = presetCard.modelData.id
                                                    root.draggingPresetFromIndex = presetCard.index
                                                    root.draggingPresetDropIndex = presetCard.index
                                                    root.draggingPresetVisualX = _startVisualX
                                                }
                                                const maxCardX = Math.max(0, presetsStripRow.width - presetsStripFlick._cardW)
                                                const rawCardX = _startVisualX + dx
                                                root.draggingPresetVisualX = Math.max(0, Math.min(maxCardX, rawCardX))
                                                presetsStripFlick._updatePresetDropTarget(pt.x)
                                            }
                                            onReleased: {
                                                if (_dragTriggered && root.draggingPresetId === presetCard.modelData.id) {
                                                    const id = root.draggingPresetId
                                                    const dropIdx = root.draggingPresetDropIndex
                                                    root._cancelPresetDrag()
                                                    root.reorderUserPreset(id, dropIdx)
                                                    return
                                                }
                                                if (root.draggingPresetId === presetCard.modelData.id)
                                                    root._cancelPresetDrag()
                                            }
                                            onCanceled: {
                                                _dragTriggered = false
                                                if (root.draggingPresetId === presetCard.modelData.id)
                                                    root._cancelPresetDrag()
                                            }
                                            onClicked: {
                                                if (_dragTriggered) {
                                                    _dragTriggered = false
                                                    return
                                                }
                                                if (!presetCard.isRenaming && !presetCard.isConfirmingDelete)
                                                    root.applyPreset(presetCard.modelData)
                                            }
                                        }

                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 8
                                            spacing: 4

                                            RowLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 5

                                                MaterialSymbol {
                                                    visible: !presetCard.isRenaming && !presetCard.isConfirmingDelete && root.availablePresets.length > 1
                                                    text: "drag_indicator"
                                                    iconSize: 13 * Appearance.fontSizeScale
                                                    opacity: presetCard.isDraggingThis || presetCardMouse.containsMouse ? 0.78 : 0.34
                                                    color: presetCard.selected || presetCard.isDraggingThis
                                                        ? Appearance.colors.colPrimary
                                                        : Appearance.colors.colSubtext
                                                }

                                                MaterialSymbol {
                                                    text: presetCard.modelData.icon || "bookmark"
                                                    iconSize: 15 * Appearance.fontSizeScale
                                                    color: presetCard.selected ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                                                }

                                                StyledText {
                                                    visible: !presetCard.isRenaming
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    text: presetCard.modelData.name
                                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                                    font.weight: Font.DemiBold
                                                    color: Appearance.colors.colOnLayer1
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                }

                                                TextField {
                                                    id: presetRenameField
                                                    objectName: presetCard.isRenaming ? "abyssPresetRenameInput" : ""
                                                    visible: presetCard.isRenaming
                                                    enabled: presetCard.isRenaming
                                                    z: 3
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    implicitHeight: 24 * Appearance.fontSizeScale
                                                    maximumLength: 48
                                                    placeholderText: Translation.tr("Preset name...")
                                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                                    color: Appearance.colors.colOnLayer1
                                                    placeholderTextColor: Appearance.colors.colSubtext
                                                    selectionColor: Appearance.colors.colPrimaryContainer
                                                    selectedTextColor: Appearance.colors.colOnPrimaryContainer
                                                    leftPadding: 6
                                                    rightPadding: 6
                                                    topPadding: 2
                                                    bottomPadding: 2
                                                    onTextEdited: root.renamingPresetDraft = text
                                                    onVisibleChanged: {
                                                        if (visible) {
                                                            text = root.renamingPresetDraft
                                                            Qt.callLater(() => {
                                                                if (typeof presetRenameField !== "undefined" && presetRenameField && presetRenameField.visible) {
                                                                    presetRenameField.forceActiveFocus()
                                                                    presetRenameField.selectAll()
                                                                }
                                                            })
                                                        } else {
                                                            text = ""
                                                        }
                                                    }
                                                    Keys.onReturnPressed: event => {
                                                        root.renameUserPreset(presetCard.modelData.id, text)
                                                        event.accepted = true
                                                    }
                                                    Keys.onEnterPressed: event => {
                                                        root.renameUserPreset(presetCard.modelData.id, text)
                                                        event.accepted = true
                                                    }
                                                    Keys.onEscapePressed: event => {
                                                        root.cancelRenamePreset()
                                                        root.forceActiveFocus()
                                                        event.accepted = true
                                                    }
                                                    background: Rectangle {
                                                        radius: 6
                                                        color: Appearance.colors.colLayer1Base
                                                        border.width: presetRenameField.activeFocus ? 1.5 : 1
                                                        border.color: presetRenameField.activeFocus
                                                            ? Appearance.colors.colPrimary
                                                            : Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)
                                                    }
                                                }
                                            }

                                            StyledText {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                text: presetCard.widgetCount > 0
                                                    ? Translation.tr("%1 modules · %2 widgets").arg(presetCard.moduleCount).arg(presetCard.widgetCount)
                                                    : Translation.tr("%1 modules").arg(presetCard.moduleCount)
                                                font.pixelSize: Appearance.font.pixelSize.smallest
                                                color: presetCard.selected ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                                                elide: Text.ElideRight
                                                maximumLineCount: 1
                                            }

                                            Item { Layout.fillHeight: true }

                                            RowLayout {
                                                visible: !presetCard.isRenaming && !presetCard.isConfirmingDelete
                                                Layout.fillWidth: true
                                                spacing: 4

                                                Rectangle {
                                                    implicitHeight: 20
                                                    implicitWidth: applyTagLbl.implicitWidth + 12
                                                    radius: 10
                                                    color: presetCard.selected
                                                        ? Appearance.colors.colPrimary
                                                        : Appearance.colors.colSecondaryContainer
                                                    StyledText {
                                                        id: applyTagLbl
                                                        anchors.centerIn: parent
                                                        text: presetCard.selected ? Translation.tr("Applied") : Translation.tr("Apply")
                                                        font.pixelSize: 10 * Appearance.fontSizeScale
                                                        font.weight: Font.DemiBold
                                                        color: presetCard.selected
                                                            ? Appearance.colors.colOnPrimary
                                                            : Appearance.colors.colOnSecondaryContainer
                                                    }
                                                }

                                                Item { Layout.fillWidth: true }

                                                Item {
                                                    objectName: "abyssPresetBuiltInBadge"
                                                    visible: presetCard.isLocked
                                                    implicitWidth: 22
                                                    implicitHeight: 22
                                                    MaterialSymbol {
                                                        anchors.centerIn: parent
                                                        text: "lock"
                                                        iconSize: 13 * Appearance.fontSizeScale
                                                        color: Appearance.colors.colSubtext
                                                    }
                                                    MouseArea {
                                                        id: builtInBadgeHover
                                                        anchors.fill: parent
                                                        hoverEnabled: true
                                                        acceptedButtons: Qt.NoButton
                                                    }
                                                    StyledToolTip {
                                                        extraVisibleCondition: builtInBadgeHover.containsMouse
                                                        text: Translation.tr("Built-in preset")
                                                    }
                                                }

                                                RippleButton {
                                                    objectName: "abyssPresetRenameButton"
                                                    visible: !presetCard.isLocked
                                                    enabled: !presetCard.isLocked
                                                    z: 2
                                                    implicitWidth: Math.round(22 * Appearance.fontSizeScale)
                                                    implicitHeight: implicitWidth
                                                    buttonRadius: implicitWidth * 0.5
                                                    colBackground: "transparent"
                                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                                    onClicked: root.beginRenamePreset(presetCard.modelData.id)
                                                    contentItem: Item {
                                                        MaterialSymbol {
                                                            anchors.centerIn: parent
                                                            text: "edit"
                                                            iconSize: 13 * Appearance.fontSizeScale
                                                            color: Appearance.colors.colOnLayer1
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Rename preset") }
                                                }

                                                RippleButton {
                                                    objectName: "abyssPresetUpdateButton"
                                                    visible: !presetCard.isLocked
                                                    enabled: !presetCard.isLocked
                                                    z: 2
                                                    implicitWidth: Math.round(22 * Appearance.fontSizeScale)
                                                    implicitHeight: implicitWidth
                                                    buttonRadius: implicitWidth * 0.5
                                                    colBackground: "transparent"
                                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                                    onClicked: root.overwriteUserPreset(presetCard.modelData.id)
                                                    contentItem: Item {
                                                        MaterialSymbol {
                                                            anchors.centerIn: parent
                                                            text: "save"
                                                            iconSize: 13 * Appearance.fontSizeScale
                                                            color: Appearance.colors.colOnLayer1
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Update preset with current layout") }
                                                }

                                                RippleButton {
                                                    objectName: "abyssPresetDeleteButton"
                                                    visible: !presetCard.isLocked
                                                    enabled: !presetCard.isLocked
                                                    z: 2
                                                    implicitWidth: Math.round(22 * Appearance.fontSizeScale)
                                                    implicitHeight: implicitWidth
                                                    buttonRadius: implicitWidth * 0.5
                                                    colBackground: "transparent"
                                                    colBackgroundHover: Qt.alpha(Appearance.colors.colError, 0.16)
                                                    onClicked: root.requestDeleteUserPreset(presetCard.modelData.id)
                                                    contentItem: Item {
                                                        MaterialSymbol {
                                                            anchors.centerIn: parent
                                                            text: "delete"
                                                            iconSize: 13 * Appearance.fontSizeScale
                                                            color: Appearance.colors.colError
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Delete preset") }
                                                }
                                            }

                                            RowLayout {
                                                visible: presetCard.isRenaming
                                                Layout.fillWidth: true
                                                spacing: 4

                                                Item { Layout.fillWidth: true }

                                                RippleButton {
                                                    objectName: presetCard.isRenaming ? "abyssPresetRenameConfirmButton" : ""
                                                    z: 2
                                                    padding: 0
                                                    implicitWidth: Math.max(Math.round(40 * Appearance.fontSizeScale), renameSaveLbl.implicitWidth + 14)
                                                    implicitHeight: Math.round(22 * Appearance.fontSizeScale)
                                                    buttonRadius: 7
                                                    colBackground: Appearance.colors.colPrimary
                                                    colBackgroundHover: Appearance.colors.colPrimaryHover
                                                    onClicked: root.renameUserPreset(presetCard.modelData.id, presetRenameField.text)
                                                    contentItem: Item {
                                                        StyledText {
                                                            id: renameSaveLbl
                                                            anchors.centerIn: parent
                                                            horizontalAlignment: Text.AlignHCenter
                                                            text: Translation.tr("Save")
                                                            font.pixelSize: 10 * Appearance.fontSizeScale
                                                            font.weight: Font.DemiBold
                                                            color: Appearance.colors.colOnPrimary
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Save preset name") }
                                                }

                                                RippleButton {
                                                    objectName: presetCard.isRenaming ? "abyssPresetRenameCancelButton" : ""
                                                    z: 2
                                                    padding: 0
                                                    implicitWidth: Math.max(Math.round(44 * Appearance.fontSizeScale), renameCancelLbl.implicitWidth + 14)
                                                    implicitHeight: Math.round(22 * Appearance.fontSizeScale)
                                                    buttonRadius: 7
                                                    colBackground: Appearance.colors.colLayer3Base
                                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                                    onClicked: root.cancelRenamePreset()
                                                    contentItem: Item {
                                                        StyledText {
                                                            id: renameCancelLbl
                                                            anchors.centerIn: parent
                                                            horizontalAlignment: Text.AlignHCenter
                                                            text: Translation.tr("Cancel")
                                                            font.pixelSize: 10 * Appearance.fontSizeScale
                                                            font.weight: Font.Medium
                                                            color: Appearance.colors.colOnLayer3
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Cancel rename") }
                                                }
                                            }

                                            RowLayout {
                                                visible: presetCard.isConfirmingDelete
                                                Layout.fillWidth: true
                                                spacing: 4

                                                StyledText {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    text: Translation.tr("Delete?")
                                                    font.pixelSize: 10 * Appearance.fontSizeScale
                                                    font.weight: Font.DemiBold
                                                    color: Appearance.colors.colError
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                }

                                                RippleButton {
                                                    objectName: presetCard.isConfirmingDelete ? "abyssPresetDeleteConfirmYesButton" : ""
                                                    z: 2
                                                    padding: 0
                                                    implicitWidth: Math.max(Math.round(36 * Appearance.fontSizeScale), delYesLbl.implicitWidth + 14)
                                                    implicitHeight: Math.round(22 * Appearance.fontSizeScale)
                                                    buttonRadius: 7
                                                    colBackground: Appearance.colors.colError
                                                    colBackgroundHover: Appearance.colors.colErrorHover
                                                    onClicked: root.confirmDeleteUserPreset()
                                                    contentItem: Item {
                                                        StyledText {
                                                            id: delYesLbl
                                                            anchors.centerIn: parent
                                                            horizontalAlignment: Text.AlignHCenter
                                                            text: Translation.tr("Yes")
                                                            font.pixelSize: 10 * Appearance.fontSizeScale
                                                            font.weight: Font.DemiBold
                                                            color: Appearance.colors.colOnError
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Confirm delete preset") }
                                                }

                                                RippleButton {
                                                    objectName: presetCard.isConfirmingDelete ? "abyssPresetDeleteConfirmNoButton" : ""
                                                    z: 2
                                                    padding: 0
                                                    implicitWidth: Math.max(Math.round(32 * Appearance.fontSizeScale), delNoLbl.implicitWidth + 14)
                                                    implicitHeight: Math.round(22 * Appearance.fontSizeScale)
                                                    buttonRadius: 7
                                                    colBackground: Appearance.colors.colLayer3Base
                                                    colBackgroundHover: Appearance.colors.colLayer3Hover
                                                    onClicked: root.cancelDeleteUserPreset()
                                                    contentItem: Item {
                                                        StyledText {
                                                            id: delNoLbl
                                                            anchors.centerIn: parent
                                                            horizontalAlignment: Text.AlignHCenter
                                                            text: Translation.tr("No")
                                                            font.pixelSize: 10 * Appearance.fontSizeScale
                                                            font.weight: Font.Medium
                                                            color: Appearance.colors.colOnLayer3
                                                        }
                                                    }
                                                    StyledToolTip { text: Translation.tr("Keep preset") }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        StyledText {
                            objectName: "abyssPresetsEmptyLabel"
                            visible: root.availablePresets.length === 0
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 76
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: Translation.tr("No presets saved yet")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                        }
                    }
                    }
                }
            }

            ColumnLayout {
                id: toolbarColumn
                visible: !root.useHorizontalDock
                width: toolbarScroll.width
                spacing: 3
                readonly property Item editorModeTabs: fallbackHeaderLoader.item?.editorModeTabs ?? null
                readonly property var ipcOutputChoice: fallbackHeaderLoader.item?.ipcOutputChoice ?? null
                readonly property var palette: fallbackFineControlsLoader.item?.palette ?? null
                readonly property var alignmentChoice: fallbackFineControlsLoader.item?.alignmentChoice ?? null
                readonly property var edgeChoice: fallbackFineControlsLoader.item?.edgeChoice ?? null
                readonly property var fallbackCavaStyleChoice: fallbackFineControlsLoader.item?.fallbackCavaStyleChoice ?? null
                readonly property var fallbackPresetChoice: fallbackFineControlsLoader.item?.fallbackPresetChoice ?? null

                Loader {
                    id: fallbackHeaderLoader
                    active: !root.useHorizontalDock
                    visible: active
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    sourceComponent: ColumnLayout {
                        property alias editorModeTabs: editorModeTabs
                        property alias ipcOutputChoice: ipcOutputChoice
                        spacing: 3

                RowLayout {
                    objectName: "abyssEditorHeader"
                    Layout.fillWidth: true;Layout.minimumWidth:0
                    // Never wrap the actions below the title.
                    spacing:root.compactHeaderActions ? 4 : 8
                    AbyssLabel {
                        objectName:"abyssEditorTitle"
                        text: Translation.tr("Edit Desktop") + " · " + root.outputName
                        font.bold: true
                        font.pixelSize:root.compactHeaderActions
                            ? 10*Appearance.fontSizeScale : AbyssStyle.fontSize
                        wrapMode:Text.NoWrap
                        Layout.fillWidth:true;Layout.minimumWidth:0
                        Layout.alignment:Qt.AlignVCenter
                        elide:Text.ElideRight
                    }
                    RowLayout {
                        objectName:"abyssEditorHeaderActions"
                        Layout.alignment:Qt.AlignRight | Qt.AlignVCenter
                        Layout.fillWidth:false
                        Layout.minimumWidth:root.headerActionSize*4
                            + (root.compactHeaderActions ? 6 : 12)*Appearance.fontSizeScale
                        spacing:root.compactHeaderActions ? 2 : 4
                        AbyssButton {
                        Layout.maximumHeight:root.editorActionSize
                        Layout.maximumWidth:root.editorActionSize
                        editorSquare:true
                            objectName:!root.useHorizontalDock ? "abyssLayoutUndo" : ""
                            text:"Undo";glyph:"undo";compact:true
                            Layout.preferredWidth:root.headerActionSize;Layout.preferredHeight:root.headerActionSize
                            enabled:root.undoStack.length>0
                            onClicked:root.undo()
                        }
                        AbyssButton {
                        Layout.maximumHeight:root.editorActionSize
                        Layout.maximumWidth:root.editorActionSize
                        editorSquare:true
                            objectName:!root.useHorizontalDock ? "abyssLayoutReset" : ""
                            text: "Reset"; glyph: "restart_alt"; compact: true
                            description: root.editingPopups ? "Reset selected IPC position" : "Reset layout draft"
                            Layout.preferredWidth:root.headerActionSize;Layout.preferredHeight:root.headerActionSize
                            onClicked: root.editingPopups ? root.resetIpcPosition() : root.reset()
                        }


                        AbyssButton {
                        Layout.maximumHeight:root.editorActionSize
                        Layout.maximumWidth:root.editorActionSize
                        editorSquare:true
                            objectName:!root.useHorizontalDock ? "abyssLayoutCancel" : ""
                            text: "Cancel"; glyph: "close"; compact: true
                            description: "Cancel editing"
                            Layout.preferredWidth:root.headerActionSize;Layout.preferredHeight:root.headerActionSize
                            onClicked: root.finish(false)
                        }
                        AbyssButton {
                        Layout.maximumHeight:root.editorActionSize
                        Layout.maximumWidth:root.editorActionSize
                        editorSquare:true
                            objectName:!root.useHorizontalDock ? "abyssLayoutDone" : ""
                            text: "Done"; glyph: "check"; compact: true
                            description: "Save layout changes"
                            Layout.preferredWidth:root.headerActionSize;Layout.preferredHeight:root.headerActionSize
                            enabled:!root.layoutConflicts.length
                            onClicked: root.finish(true)
                        }
                    }
                }

                AbyssLabel {
                    objectName:!root.useHorizontalDock ? "abyssLayoutFeedback" : ""
                    visible:text.length>0
                    text:root.layoutConflicts[0] || root.feedback
                    Layout.fillWidth:true;Layout.minimumWidth:0;wrapMode:Text.WordWrap
                    color:Appearance.colors.colError
                }

                // Wide Edges show tabs and output scope on one row.
                // Side Edges stack those two rows, but each remains compact:
                // the Join toggle stays beside IPC, and scope stays inline.
                GridLayout {
                    id: editorModeHeader
                    objectName: "abyssEditorModeHeader"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: root.toolbarOnHorizontalEdge
                        && toolbarScroll.width >= 450*Appearance.fontSizeScale ? 2 : 1
                    columnSpacing: 8
                    rowSpacing: 4

                    RowLayout {
                        id: editorModeTabs
                        objectName: "abyssEditorModeTabs"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 4
                        SelectionGroupButton {
                            objectName:!root.useHorizontalDock ? "abyssEditorModulesMode" : ""
                            buttonIcon:"widgets";buttonText:"Modules";toggled:!root.editingPopups
                            horizontalPadding:4*Appearance.fontSizeScale
                            verticalPadding:2*Appearance.fontSizeScale
                            baseHeight:28*Appearance.fontSizeScale
                            Layout.preferredWidth:92*Appearance.fontSizeScale
                            Layout.maximumWidth:92*Appearance.fontSizeScale
                            Layout.minimumWidth:0;Layout.fillWidth:true
                            onClicked:root.editingPopups=false
                        }
                        SelectionGroupButton {
                            objectName:!root.useHorizontalDock ? "abyssEditorIpcMode" : ""
                            buttonIcon:"open_in_new";buttonText:"IPC";toggled:root.editingPopups
                            horizontalPadding:4*Appearance.fontSizeScale
                            verticalPadding:2*Appearance.fontSizeScale
                            baseHeight:28*Appearance.fontSizeScale
                            Layout.preferredWidth:58*Appearance.fontSizeScale
                            Layout.maximumWidth:58*Appearance.fontSizeScale
                            Layout.minimumWidth:0;Layout.fillWidth:true
                            onClicked:root.editingPopups=true
                        }
                    }

                    RowLayout {
                        objectName: "abyssEditorOutputScope"
                        // Fix right-aligned, fill-width scope row offset on
                        // the left/right Edges. Leave horizontal Edges alone.
                        Layout.fillWidth: root.toolbarOnHorizontalEdge
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: root.toolbarOnHorizontalEdge
                            ? -1 : root.sideIpcSelectorWidth
                        Layout.maximumWidth: root.toolbarOnHorizontalEdge
                            ? Infinity : root.sideIpcSelectorWidth
                        Layout.alignment: root.toolbarOnHorizontalEdge
                            ? (Qt.AlignRight | Qt.AlignVCenter)
                            : (Qt.AlignLeft | Qt.AlignVCenter)
                        spacing:root.toolbarOnHorizontalEdge ? 8 : 4
                        Item {
                            visible:root.toolbarOnHorizontalEdge
                            Layout.fillWidth:root.toolbarOnHorizontalEdge
                            Layout.minimumWidth:0
                        }
                        GridLayout {
                            Layout.fillWidth:false
                            Layout.alignment:root.toolbarOnHorizontalEdge
                                ? Qt.AlignRight : Qt.AlignLeft
                            columns:2
                            columnSpacing:root.toolbarOnHorizontalEdge ? 8 : 6
                            rowSpacing: 4
                            StyledComboBox {
                            id:ipcOutputChoice
                            objectName:!root.useHorizontalDock ? "abyssEditorIpcOutput" : ""
                            // Shared output scope is useful in both Modules and IPC.
                            visible:true
                            baseHeight:28*Appearance.fontSizeScale
                            // IPC selectors extend through the toggle's right edge;
                            // output selection stops just before the toggle.
                            Layout.preferredWidth:root.toolbarOnHorizontalEdge
                                ? Math.min(116*Appearance.fontSizeScale,root.sideIpcDropdownWidth) : root.sideIpcDropdownWidth
                            Layout.maximumWidth:root.toolbarOnHorizontalEdge
                                ? Math.min(116*Appearance.fontSizeScale,root.sideIpcDropdownWidth) : root.sideIpcDropdownWidth
                            popupMinimumWidth:Math.max(116*Appearance.fontSizeScale,
                                root.sideIpcDropdownWidth)
                            textRole:"label";valueRole:"value"
                            model:[{label:"All outputs",value:""},
                                {label:root.outputName,value:root.outputName}]
                            // A model rebuild (output rename/hotplug) can
                            // reset ComboBox's index while outputOnly stays
                            // unchanged. Resolve the selection from this model.
                            currentIndex:model.findIndex(option => option.value === (root.outputOnly ? root.outputName : ""))
                            onActivated:root.outputOnly=currentValue!==""
                            StyledToolTip {text:"Edit this output or all outputs"}
                        }
                        AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssEditorOutputOnly" : ""
                            text:"This output only"
                            glyph:checked ? "check_box" : "check_box_outline_blank"
                            compact:true;editorSquare:true;checkable:true
                            description:checked
                                ? "This output only · on" : "This output only · off"
                            Layout.fillWidth:false;Layout.minimumWidth:0
                            Layout.preferredWidth:root.headerActionSize
                            Layout.preferredHeight:root.headerActionSize
                            Layout.maximumWidth:root.headerActionSize
                            Layout.maximumHeight:root.headerActionSize
                            checked:root.outputOnly
                            onToggled:root.outputOnly=checked
                        }
                        }
                    }
                }
                    }
                }

                // IPC type, source Edge and alignment share one row inside
                // AbyssPositionSettings. This editor no longer duplicates
                // position selectors in a separate, top-aligned component.
                AbyssPositionSettings {
                    id:previewPositions
                    parent:root.useHorizontalDock ? dockPopupsHost : toolbarColumn
                    width:root.useHorizontalDock ? dockPopupsHost.width : toolbarScroll.width
                    height:root.useHorizontalDock ? implicitHeight : undefined
                    Binding { target: previewPositions; property: "x"; value: 0; when: root.useHorizontalDock }
                    Binding { target: previewPositions; property: "y"; value: 0; when: root.useHorizontalDock }
                    Layout.fillWidth:true
                    Layout.minimumWidth:0
                    Layout.maximumWidth:root.useHorizontalDock ? dockPopupsHost.width : toolbarScroll.width
                    objectName:"abyssEditorIpcPlacement"
                    visible:root.splitSideDocks || root.editingPopups
                    kind:"volume"
                    compactVertical:!root.toolbarWideControls
                    compactSideToolbar:!root.toolbarOnHorizontalEdge
                    compactSideSelectorWidth:root.sideIpcSelectorWidth
                    compactCornerHost:root.toolbarOnHorizontalEdge ? null : toolbarColumn.editorModeTabs
                    compactActions:root.toolbarOnHorizontalEdge
                    commitImmediately:false
                    positions:root.draftPositions
                    outputSelectionEnabled:false
                    showKindSelector:false
                    showOutputSelector:false
                    compactIpcEditor:true
                    outputName:root.outputOnly ? root.outputName : ""
                    nearbyEdge:root.previewNearbyCorner
                    // Popups ("utilities","launcher", etc.) follow their owning Screen Edge modules; only IPC/OSD
                    // indicators have independent positions in this editor.
                    allowedKinds:["osd","volume","brightness","mic","mediaOsd","keyboardLayout","voiceSearch","polkit"]
                    onKindChanged: {
                        if (root.splitSideDocks && root.visible)
                            root.editingPopups = true
                    }
                    onPositionsEdited:(positions,kind,outputName,values)=> {
                        if (root.splitSideDocks && root.visible)
                            root.editingPopups = true
                        root.editPosition(positions,kind,outputName,values)
                    }
                }

                // Adaptive field grid: each cell keeps its icon, input and
                // contextual action together at every supported orientation.
                // Module tools on the left, physical Edge controls on the right.
                // Lazy-loaded only in non-horizontal fallback mode so Desktop Edit Stage
                // avoids instantiating ~750 lines of hidden controls on first entry.
                Loader {
                    id: fallbackFineControlsLoader
                    active: !root.useHorizontalDock
                    visible: active
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    sourceComponent: ColumnLayout {
                        property alias moduleHeaderActions: moduleHeaderActions
                        property alias palette: palette
                        property alias alignmentChoice: alignmentChoice
                        property alias edgeChoice: edgeChoice
                        property alias fallbackCavaStyleChoice: fallbackCavaStyleChoice
                        property alias fallbackPresetChoice: fallbackPresetChoice
                        spacing: 3

                GridLayout {
                    id:editFineControls
                    objectName:"abyssEditorFineControls"
                    visible:!root.editingPopups
                    Layout.fillWidth:true;Layout.minimumWidth:0
                    // Derive column count from the fixed viewport, NOT this GridLayout's
                    // own width. Its implicit width changes with column count, so a
                    // self-referential breakpoint can latch to one column after load.
                    readonly property bool useTwoColumns: root.toolbarOnHorizontalEdge
                        && toolbarScroll.width>=520*Appearance.fontSizeScale
                    columns:useTwoColumns ? 3 : 1
                    columnSpacing:10*Appearance.fontSizeScale
                    rowSpacing:6*Appearance.fontSizeScale

                    ColumnLayout {
                        id:moduleEditorColumn
                        Layout.alignment:Qt.AlignTop
                        objectName:"abyssEditorModuleColumn"
                        // Use the trailing module action as the right alignment
                        // guide. Never stretch the lower controls into empty
                        // space beyond the Module picker/action toolbar.
                        readonly property real controlsSpan:Math.max(0,
                            Math.min(width,Math.max(moduleHeaderActions.implicitWidth,
                                107*Appearance.fontSizeScale)))
                        // On wide Edges, stop this column at the final
                        // module action instead of allocating half the toolbar.
                        Layout.fillWidth:!editFineControls.useTwoColumns
                        Layout.minimumWidth:0
                        Layout.preferredWidth:editFineControls.useTwoColumns
                            ? moduleHeaderActions.implicitWidth
                            : Math.max(0,toolbarScroll.width)
                        spacing:4*Appearance.fontSizeScale
                            GridLayout {
                            id:moduleHeaderActions
                            objectName:"abyssModuleHeaderActions"
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            // Keep the picker/Add pair and selection actions
                            // intact when a side or narrow toolbar cannot fit
                            // their combined width. Use the outer viewport so
                            // the implicit width cannot latch the breakpoint.
                            columns:editFineControls.useTwoColumns
                                || toolbarScroll.width >= 248*Appearance.fontSizeScale+10 ? 2 : 1
                            columnSpacing:2;rowSpacing:4*Appearance.fontSizeScale
                            GridLayout {
                            Layout.alignment:Qt.AlignLeft
                            Layout.minimumWidth:0
                            columns:toolbarScroll.width>=134*Appearance.fontSizeScale+2 ? 2 : 1
                            columnSpacing:2;rowSpacing:4*Appearance.fontSizeScale
                            StyledComboBox {
                            baseHeight:28*Appearance.fontSizeScale
                            Layout.preferredWidth:104*Appearance.fontSizeScale
                            Layout.maximumWidth:104*Appearance.fontSizeScale
                            Layout.fillWidth:false;Layout.minimumWidth:0;
                            
                            id: palette
                            objectName:!root.useHorizontalDock ? "abyssModuleDropdown" : ""
                            StyledToolTip {text:"Module to add"}
                            model: Placement.catalog.map(kind => ({label:Placement.label(kind),kind:kind}))
                            textRole:"label";valueRole:"kind"
                            onActivated: {
                                const chosenKind = currentValue
                                const match = root.draft.find(p => p.kind === chosenKind && p.enabled)
                                    ?? root.draft.find(p => p.kind === chosenKind)
                                if (match && root.selected?.kind !== chosenKind)
                                    root.select(match.id)
                            }
                            Component.onCompleted: root.syncPaletteToSelection()
                            }
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            editorSquare:true
                            Layout.preferredWidth:root.editorActionSize
                            
                            objectName:!root.useHorizontalDock ? "abyssEditorConfirmAdd" : ""
                            text:"Add module";glyph:"add"
                            compact:true
                            description:"Add selected module"
                            enabled:root.draft.length<24
                            
                            onClicked:root.add(palette.currentValue)
                            }
                            }
                            GridLayout {
                            objectName:"abyssModuleSelectionActions"
                            Layout.alignment:Qt.AlignLeft
                            Layout.minimumWidth:0
                            columns:toolbarScroll.width>=86*Appearance.fontSizeScale+4 ? 3 : 2
                            columnSpacing:2;rowSpacing:4*Appearance.fontSizeScale
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            Layout.preferredWidth:28*Appearance.fontSizeScale
                            editorSquare:true
                            Layout.fillWidth:false;Layout.minimumWidth:0
                            
                            objectName:!root.useHorizontalDock ? "abyssModulePositionLock" : ""
                            text:root.allTargetsLocked ? "Unlock position" : "Lock position"
                            glyph:root.allTargetsLocked ? "lock_open" : "lock"
                            compact:true
                            description:text
                            enabled:root.targets.length>0
                            Keys.onPressed:event=>{if(event.key===Qt.Key_Return || event.key===Qt.Key_Enter){root.lockSelection();event.accepted=true}}
                            onClicked:root.lockSelection()
                            }
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            Layout.preferredWidth:28*Appearance.fontSizeScale
                            editorSquare:true
                            Layout.fillWidth:false;Layout.minimumWidth:0
                            
                            objectName:!root.useHorizontalDock ? "abyssSelectionEnabled" : ""
                            text:root.allTargetsDisabled
                            ? "Enable" : "Disable"
                            glyph:root.allTargetsDisabled
                            ? "visibility" : "visibility_off"
                            compact:true
                            description:text
                            enabled:root.targets.length>0
                            
                            onClicked:root.batch("enabled",root.allTargetsDisabled)
                            }
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            Layout.preferredWidth:28*Appearance.fontSizeScale
                            editorSquare:true
                            Layout.fillWidth:false;Layout.minimumWidth:0
                            
                            text:"Remove";glyph:"delete"
                            objectName:!root.useHorizontalDock ? "abyssSelectionRemove" : ""
                            compact:true
                            description:root.multiSelect ? "Remove selected modules" : "Remove selected module"
                            enabled:root.targets.length>0
                            
                            onClicked:root.batch("remove",true)
                            }
                            }
                            }
                            RowLayout {
                        id:moduleAlignmentRow
                        Layout.fillWidth:false;Layout.minimumWidth:0
                        Layout.preferredWidth:moduleEditorColumn.controlsSpan
                        Layout.maximumWidth:moduleEditorColumn.controlsSpan
                        spacing:4*Appearance.fontSizeScale
                        AbyssButton {
                        objectName:!root.useHorizontalDock ? "abyssModuleRotate" : ""
                        text:root.rotateActionText
                        glyph:"rotate_right"
                        compact:true;editorSquare:true
                        description:root.rotateActionDescription
                        Layout.preferredWidth:root.rotateActionSize
                        Layout.preferredHeight:root.rotateActionSize
                        Layout.maximumWidth:root.rotateActionSize
                        Layout.maximumHeight:root.rotateActionSize
                        enabled:root.canRotateSelection
                        Keys.onPressed:event=>{if(event.key===Qt.Key_Return || event.key===Qt.Key_Enter){root.rotateSelection();event.accepted=true}}
                        onClicked:root.rotateSelection()
                        }
                        StyledComboBox {
                        baseHeight:28*Appearance.fontSizeScale
                        Layout.preferredWidth:root.multiSelect
                            ? 92*Appearance.fontSizeScale
                            : Math.max(75*Appearance.fontSizeScale,
                                moduleEditorColumn.controlsSpan-root.rotateActionSize-4*Appearance.fontSizeScale)
                        Layout.maximumWidth:Math.max(75*Appearance.fontSizeScale,
                            moduleEditorColumn.controlsSpan-root.rotateActionSize-4*Appearance.fontSizeScale)
                        Layout.fillWidth:true;Layout.minimumWidth:0;
                        
                        id:alignmentChoice
                        objectName:!root.useHorizontalDock ? "abyssModulePositionDropdown" : ""
                        visible:true
                        model:[
                        {label:"Free position",value:"free"},
                        {label:"Align start",value:"start"},
                        {label:"Align center",value:"center"},
                        {label:"Align end",value:"end"}]
                        textRole:"label";valueRole:"value"
                        currentIndex:Math.max(0,model.findIndex(
                        p => p.value===root.selected?.alignment))
                        displayText:root.multiSelect && root.targets.some(p=>p.alignment!==root.selected?.alignment)
                        ? "Mixed alignment" : currentText
                        enabled:root.targets.length>0 && !root.anyTargetLocked
                        onActivated:root.change("alignment",currentValue)
                        
                        
                        
                        
                        }
                        AbyssLabel {
                        Layout.fillWidth:true;Layout.minimumWidth:0
                        
                        objectName:!root.useHorizontalDock ? "abyssSelectionCount" : ""
                        visible:root.multiSelect
                        readonly property int _lockedCount: root.targets.filter(p=>p.locked).length
                        text:root.targets.length+" selected"+(_lockedCount>0 ? (" · "+_lockedCount+" locked") : "")
                        maximumLineCount:1
                        wrapMode:Text.NoWrap
                        elide:Text.ElideRight
                        Layout.maximumWidth:140*Appearance.fontSizeScale
                        }
                        AbyssButton {
                        Layout.maximumHeight:root.editorActionSize
                        Layout.maximumWidth:root.editorActionSize
                        editorSquare:true
                        Layout.preferredWidth:root.editorActionSize
                        
                        objectName:!root.useHorizontalDock ? "abyssSelectionClear" : ""
                        
                        compact:true
                        visible:root.multiSelect
                        text:"Clear selection";glyph:"deselect"
                        enabled:root.targetIds.length>0
                        onClicked:root.clearSelection()
                        }
                    }
                            RowLayout {
                            id:moduleShapeModesRow
                            Layout.fillWidth:false;Layout.minimumWidth:0
                            Layout.preferredWidth:moduleEditorColumn.controlsSpan
                            Layout.maximumWidth:moduleEditorColumn.controlsSpan
                            spacing:4*Appearance.fontSizeScale
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssModuleRejoinGroup" : ""
                            visible:root.anyTargetUngrouped
                            text:Translation.tr("Rejoin group")
                            glyph:"join_inner"
                            compact:true;editorSquare:true
                            description:Translation.tr("Allow this detached module to rejoin nearby grouped modules on this Edge.")
                            Layout.preferredWidth:root.moduleFeatureActionSize
                            Layout.preferredHeight:root.moduleFeatureActionSize
                            Layout.maximumWidth:root.moduleFeatureActionSize
                            Layout.maximumHeight:root.moduleFeatureActionSize
                            enabled:root.anyTargetUngrouped && !root.anyTargetLocked
                            onClicked:root.batch("ungrouped",false)
                            }
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssModuleAutoHide" : ""
                            text:root.allTargetsAutoHide
                                ? Translation.tr("Always show module")
                                : Translation.tr("Auto-hide module")
                            glyph:"auto_awesome_motion"
                            compact:true;editorSquare:true;checkable:true
                            description:root.allTargetsAutoHide
                                ? (root.allTargetsCava
                                    ? Translation.tr("Auto-hide is on: Cava stays hidden when silent and slides in automatically when audio plays. Click to keep it always visible.")
                                    : (root.targets.length > 0 && root.targets.every(p => Placement.isDefaultAutoHideKind(p.kind))
                                        ? Translation.tr("Auto-hide is on: stays hidden while idle and reveals automatically when active. Click to keep it always visible.")
                                        : Translation.tr("Auto-hide is on: this module slides out when idle and glides back on edge hover. Click to keep it always visible.")))
                                : (root.allTargetsCava
                                    ? Translation.tr("Auto-hide · reveals automatically when audio plays")
                                    : (root.targets.length > 0 && root.targets.every(p => Placement.isDefaultAutoHideKind(p.kind))
                                        ? Translation.tr("Auto-hide · hides while idle and reveals automatically when active")
                                        : Translation.tr("Slide this module out when idle and glide it back on edge hover.")))
                            Layout.preferredWidth:root.moduleFeatureActionSize
                            Layout.preferredHeight:root.moduleFeatureActionSize
                            Layout.maximumWidth:root.moduleFeatureActionSize
                            Layout.maximumHeight:root.moduleFeatureActionSize
                            checked:root.allTargetsAutoHide
                            enabled:root.targets.length>0
                            onToggled:root.change("autoHide",checked)
                            }
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssModuleAutoHidePushWindows" : ""
                            visible:root.anyTargetAutoHide
                            text:root.allTargetsAutoHidePushWindows
                                ? Translation.tr("Resize windows on reveal")
                                : Translation.tr("Float over windows")
                            glyph:"vertical_align_center"
                            compact:true;editorSquare:true;checkable:true
                            description:root.allTargetsAutoHidePushWindows
                                ? Translation.tr("On: revealing this auto-hidden module resizes tiled windows to make room. Click to float over windows instead.")
                                : Translation.tr("Off: revealing this auto-hidden module floats over windows without resizing them. Click to push and resize windows on reveal.")
                            Layout.preferredWidth:root.moduleFeatureActionSize
                            Layout.preferredHeight:root.moduleFeatureActionSize
                            Layout.maximumWidth:root.moduleFeatureActionSize
                            Layout.maximumHeight:root.moduleFeatureActionSize
                            checked:root.allTargetsAutoHidePushWindows
                            enabled:root.anyTargetAutoHide
                            onToggled:root.change("autoHidePushWindows",checked)
                            }
                            StyledComboBox {
                            id:fallbackCavaStyleChoice
                            objectName:!root.useHorizontalDock ? "abyssModuleCavaStyle" : ""
                            visible:root.allTargetsCava
                            baseHeight:28*Appearance.fontSizeScale
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            Layout.preferredWidth:88*Appearance.fontSizeScale
                            popupMinimumWidth:120*Appearance.fontSizeScale
                            model:root.cavaStyleOptions
                            textRole:"label";valueRole:"value"
                            currentIndex:Math.max(0,model.findIndex(opt=>opt.value===root.selectedCavaStyle))
                            displayText:root.mixedSelectionCavaStyle ? Translation.tr("Mixed style") : currentText
                            enabled:root.allTargetsCava
                            onActivated:root.change("cavaStyle",currentValue)
                            StyledToolTip { text:Translation.tr("Cava visualization style for this module") }
                            }
                            }
                            GridLayout {
                            id:selectedModuleControls
                            objectName:"abyssEditorSelectedFields"
                            Layout.fillWidth:false;Layout.minimumWidth:0
                            Layout.preferredWidth:moduleEditorColumn.controlsSpan
                            Layout.maximumWidth:moduleEditorColumn.controlsSpan
                            columns:1;rowSpacing:4*Appearance.fontSizeScale
                            RowLayout {
                            id:moduleRoundingRow
                            Layout.fillWidth:true;Layout.minimumWidth:0;spacing:2*Appearance.fontSizeScale
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            editorSquare:true
                            Layout.preferredWidth:root.editorActionSize
                            
                            objectName:!root.useHorizontalDock ? "abyssModuleRoundingAction" : ""
                            text:"Inherit rounding";glyph:"rounded_corner"
                            compact:true;checkable:true
                            description:checked
                                ? "Inherited module rounding. Toggle off to use a custom radius."
                                : "Custom module rounding. Toggle on to inherit shared curvature."
                            checked:(root.edgeModuleRadii[root.editingEdge] ?? -1)<0
                            enabled:root.edgeWidthAffectsModules[root.editingEdge]===false
                            onToggled: {
                                const radius=root.edgeModuleRadii[root.editingEdge] ?? -1
                                root.edgeModuleRadii=Object.assign({},root.edgeModuleRadii,{
                                    [root.editingEdge]:checked ? -1
                                        : (radius>=0 ? radius : AbyssStyle.neckRadius)
                                })
                            }
                            }
                            AbyssSlider {
                            editorCompact:true
                            Layout.fillWidth:true
                            Layout.preferredWidth:Math.max(75*Appearance.fontSizeScale,
                                moduleEditorColumn.controlsSpan-root.editorActionSize-2*Appearance.fontSizeScale)
                            Layout.maximumWidth:Math.max(75*Appearance.fontSizeScale,
                                moduleEditorColumn.controlsSpan-root.editorActionSize-2*Appearance.fontSizeScale)
                            Layout.minimumWidth:75*Appearance.fontSizeScale
                            
                            
                            objectName:!root.useHorizontalDock ? "abyssModuleRounding" : ""
                            enabled:root.edgeWidthAffectsModules[root.editingEdge]===false
                            unit:"px";from:0;to:64;stepSize:1
                            value:(root.edgeModuleRadii[root.editingEdge] ?? -1)<0
                            ? AbyssStyle.neckRadius : root.edgeModuleRadii[root.editingEdge]
                            onPressedChanged:pressed ? root.beginEdgeSliderDrag("edgeRadius") : root.endEdgeSliderDrag()
                            onMoved:root.queueEdgeSliderCommit("edgeRadius",root.editingEdge,value,!pressed)
                            }
                            }
                            RowLayout {
                            id:moduleCustomSizeRow
                            Layout.fillWidth:true;Layout.minimumWidth:0;spacing:2*Appearance.fontSizeScale
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssModuleCustomSizeToggle" : ""
                            text:"Custom size";glyph:"aspect_ratio"
                            compact:true;editorSquare:true;checkable:true
                            description:root.allTargetsCornerWrap
                            ? "Use an individual custom size for this bend module (off = share size with adjacent bend modules)"
                            : "Use a custom size for the selected module"
                            Layout.preferredWidth:root.editorActionSize
                            Layout.preferredHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            Layout.maximumHeight:root.editorActionSize
                            checked:root.allTargetsCustom
                            enabled:root.targets.length>0 && !root.anyTargetLocked
                            onToggled:root.change("customSize",checked)
                            }
                            AbyssSlider {
                            editorCompact:true
                            Layout.fillWidth:true
                            Layout.preferredWidth:Math.max(75*Appearance.fontSizeScale,
                                moduleEditorColumn.controlsSpan-root.editorActionSize-2*Appearance.fontSizeScale)
                            Layout.maximumWidth:Math.max(75*Appearance.fontSizeScale,
                                moduleEditorColumn.controlsSpan-root.editorActionSize-2*Appearance.fontSizeScale)
                            Layout.minimumWidth:75*Appearance.fontSizeScale
                            
                            
                            objectName:!root.useHorizontalDock ? "abyssModuleCustomSizeSlider" : ""
                            visible:true
                            from:.6;to:1.8;stepSize:.01
                            value:root.selected?.customSize
                            ? root.selected.size
                            : (root.selected?.cornerWrap
                            ? Placement.effectiveCornerWrapBaseScale(
                            root.selected,root.draft,root.draftOptions)
                            : Placement.edgeSize(
                            root.draftOptions,
                            root.selected?.edge ?? root.editingEdge))
                            enabled:(root.allTargetsCustom || root.allTargetsCornerWrap) && !root.anyTargetLocked
                            
                            onMoved:{
                                if (root.allTargetsCornerWrap && !root.allTargetsCustom)
                                    root.setBendGroupSize(value)
                                else
                                    root.change("size",value)
                            }
                            }
                            }
                            }
                            
                    }

                    Rectangle {
                        objectName:"abyssEditorColumnDivider"
                        visible:editFineControls.useTwoColumns
                        Layout.alignment:Qt.AlignHCenter | Qt.AlignVCenter
                        Layout.preferredWidth:1*Appearance.fontSizeScale
                        Layout.preferredHeight:64*Appearance.fontSizeScale
                        radius:Layout.preferredWidth/2
                        color:Qt.alpha(AbyssStyle.textColorMuted,.18)
                    }

                    ColumnLayout {
                        id:edgeEditorColumn
                        Layout.alignment:Qt.AlignTop
                        objectName:"abyssEditorEdgeColumn"
                        // Edge controls take any extra track width, preserving
                        // their slider endpoints when Module width contracts.
                        Layout.fillWidth:true;Layout.minimumWidth:0
                        Layout.preferredWidth:editFineControls.useTwoColumns
                            ? 270*Appearance.fontSizeScale
                            : Math.max(0,toolbarScroll.width)
                        width:Layout.preferredWidth
                        spacing:4*Appearance.fontSizeScale
                            RowLayout {
                            objectName:"abyssEdgeHeaderActions"
                            Layout.fillWidth:true;Layout.minimumWidth:0;spacing:2
                            StyledComboBox {
                            baseHeight:28*Appearance.fontSizeScale
                            Layout.preferredWidth:104*Appearance.fontSizeScale
                            Layout.maximumWidth:104*Appearance.fontSizeScale
                            Layout.fillWidth:true;Layout.minimumWidth:0;
                            
                            id:edgeChoice
                            objectName:!root.useHorizontalDock ? "abyssEditingEdgeDropdown" : ""
                            StyledToolTip {text:"Editing Edge"}
                            model:["top","right","bottom","left"]
                            currentIndex:model.indexOf(root.editingEdge)
                            onActivated:root.editingEdge=currentText
                            
                            
                            }
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            editorSquare:true
                            Layout.preferredWidth:root.editorActionSize
                            
                            text:"Snap to guides";glyph:"grid_4x4"
                            compact:true
                            description:"Snap module movement to alignment guides"
                            checkable:true;checked:root.snapEnabled
                            
                            onToggled:root.snapEnabled=checked
                            }
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssJoinNearbyModules" : ""
                            visible:root.multiSelect
                            text:root.allTargetsInSameGroup ? Translation.tr("Ungroup modules") : Translation.tr("Group modules")
                            glyph:root.allTargetsInSameGroup ? "link_off" : "link"
                            compact:true;editorSquare:true
                            description:root.allTargetsInSameGroup
                                ? Translation.tr("Ungroup only the currently selected modules.")
                                : (root.canGroupSelectedModules
                                    ? Translation.tr("Group only the currently selected modules into one group.")
                                    : Translation.tr("Select modules on one Screen Edge to group."))
                            checkable:true
                            checked:root.allTargetsInSameGroup
                            enabled:root.allTargetsInSameGroup || root.canGroupSelectedModules
                            Layout.preferredWidth:root.editorActionSize
                            Layout.preferredHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            Layout.maximumHeight:root.editorActionSize
                            onToggled:{
                                root.toggleGroupSelectedModules(checked)
                                checked = Qt.binding(() => root.allTargetsInSameGroup)
                            }
                            }
                            }
                            GridLayout {
                            id:edgeGapAndSizeRow
                            objectName:"abyssEdgeGapAndSizeRow"
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            // Both tracks receive equal column widths. On side
                            // toolbars stack them instead of clipping the labels.
                            columns:root.toolbarOnHorizontalEdge
                                && edgeEditorColumn.width>=260*Appearance.fontSizeScale ? 2 : 1
                            columnSpacing:2*Appearance.fontSizeScale
                            rowSpacing:2*Appearance.fontSizeScale
                            RowLayout {
                            
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            Layout.preferredWidth:0
                            spacing:2*Appearance.fontSizeScale
                            EditorIconHint {
                            Layout.preferredWidth:20*Appearance.fontSizeScale
                            glyph:"space_bar";description:"Gap between modules" }
                            AbyssSlider {
                            editorCompact:true
                            Layout.fillWidth:true;Layout.preferredWidth:110*Appearance.fontSizeScale
                            Layout.minimumWidth:75*Appearance.fontSizeScale
                            
                            
                            objectName:!root.useHorizontalDock ? "abyssEdgeGapSlider" : ""
                            unit:"px";from:0;to:32;stepSize:1;value:root.gap
                            onPressedChanged:pressed ? root.beginEdgeSliderDrag("gap") : root.endEdgeSliderDrag()
                            onMoved:root.queueEdgeSliderCommit("gap",root.editingEdge,value,!pressed)
                            
                            }
                            }
                            RowLayout {
                            
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            Layout.preferredWidth:0
                            spacing:2*Appearance.fontSizeScale
                            EditorIconHint {
                            Layout.preferredWidth:20*Appearance.fontSizeScale
                            glyph:"aspect_ratio";description:"Shared module size for this Edge" }
                            AbyssSlider {
                            editorCompact:true
                            Layout.fillWidth:true;Layout.preferredWidth:110*Appearance.fontSizeScale
                            Layout.minimumWidth:75*Appearance.fontSizeScale
                            
                            
                            objectName:!root.useHorizontalDock ? "abyssEdgeSizeSlider" : ""
                            from:.6;to:1.8;stepSize:.01
                            value:Placement.edgeSize(root.draftOptions,root.editingEdge)
                            onPressedChanged:pressed ? root.beginEdgeSliderDrag("edgeSize") : root.endEdgeSliderDrag()
                            onMoved:root.queueEdgeSliderCommit("edgeSize",root.editingEdge,value,!pressed)
                            }
                            }
                            }
                            GridLayout {
                            id:edgeWidthRow
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            readonly property bool inlineControls: edgeEditorColumn.width>=155*Appearance.fontSizeScale+6
                            columns:inlineControls ? 2 : 1
                            columnSpacing:2;rowSpacing:4*Appearance.fontSizeScale
                            RowLayout {
                            Layout.alignment:Qt.AlignLeft
                            spacing:2
                            EditorIconHint {
                            Layout.preferredWidth:20*Appearance.fontSizeScale
                            glyph:"line_weight";description:"Physical Edge width" }
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            editorSquare:true
                            Layout.preferredWidth:root.editorActionSize
                            
                            text:"Inherit surface";glyph:"layers";compact:true
                            description:"Inherit the physical surface thickness"
                            
                            enabled:(root.edgeThicknesses[root.editingEdge] ?? -1)>=0
                            onClicked:root.edgeThicknesses=Object.assign(
                            {},root.edgeThicknesses,
                            {[root.editingEdge]:-1})
                            }
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssRoundZeroCorners" : ""
                            text:"Round inner corners at 0 px";glyph:"rounded_corner"
                            compact:true;editorSquare:true;checkable:true
                            description:enabled
                            ? "Round the workspace-side inner corners when the physical Edge is 0 px wide."
                            : "Set physical Edge width to 0 px to enable inner-corner rounding."
                            Layout.preferredWidth:root.editorActionSize
                            Layout.preferredHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            Layout.maximumHeight:root.editorActionSize
                            enabled:Placement.edgeThickness(root.draftOptions,root.editingEdge)===0
                            checked:root.edgeRoundZeroCorners[root.editingEdge]===true
                            onToggled:root.edgeRoundZeroCorners=Object.assign({},root.edgeRoundZeroCorners,{[root.editingEdge]:checked})
                            }
                            }
                            AbyssSlider {
                            editorCompact:true
                            objectName:!root.useHorizontalDock ? "abyssEdgeWidthSlider" : ""
                            Layout.fillWidth:true;Layout.preferredWidth:190*Appearance.fontSizeScale
                            Layout.minimumWidth:75*Appearance.fontSizeScale
                            
                            
                            unit:"px";from:0;to:40;stepSize:1
                            
                            value:Placement.edgeThickness(
                            root.draftOptions,root.editingEdge)
                            onPressedChanged:pressed ? root.beginEdgeSliderDrag("edgeWidth") : root.endEdgeSliderDrag()
                            onMoved:root.queueEdgeSliderCommit("edgeWidth",root.editingEdge,value,!pressed)
                            }
                            }
                            GridLayout {
                            id:scaleModulesRow
                            Layout.fillWidth:true;Layout.minimumWidth:0
                            readonly property bool inlineControls: edgeEditorColumn.width>=135*Appearance.fontSizeScale+4
                            columns:inlineControls ? 2 : 1
                            columnSpacing:2;rowSpacing:4*Appearance.fontSizeScale
                            RowLayout {
                            Layout.alignment:Qt.AlignLeft
                            spacing:2
                            AbyssButton {
                            objectName:!root.useHorizontalDock ? "abyssScaleModulesToggle" : ""
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            editorSquare:true
                            Layout.preferredWidth:root.editorActionSize
                            
                            compact:true
                            
                            text:"Width affects modules";glyph:"width"
                            description:"Scale modules: scale inherited modules with this Edge (0px hides them), or change only the bare Edge and retain local module bulges. Custom module sizes stay independent."
                            checkable:true;checked:root.edgeWidthAffectsModules[root.editingEdge]!==false
                            onToggled:root.edgeWidthAffectsModules=Object.assign({},root.edgeWidthAffectsModules,{[root.editingEdge]:checked})
                            }
                            AbyssButton {
                            Layout.maximumHeight:root.editorActionSize
                            Layout.maximumWidth:root.editorActionSize
                            editorSquare:true
                            Layout.preferredWidth:root.editorActionSize
                            
                            text:"Expand whole Edge";glyph:"fit_screen"
                            compact:true
                            description:"Expand a single module across the whole Edge; turn off to expand only its local surface."
                            checkable:true
                            
                            enabled:root.draft.filter(
                            p=>p.enabled && p.edge===root.editingEdge && p.detached!==true && p.cornerWrap!==true && !Placement.isUnifiedKind(p.kind)).length===1
                            checked:root.singleModuleExpansion[root.editingEdge]!=="local"
                            onToggled:root.singleModuleExpansion=Object.assign(
                            {},root.singleModuleExpansion,
                            {[root.editingEdge]:checked ? "edge" : "local"})
                            }
                            }
                            AbyssSlider {
                            editorCompact:true
                            objectName:!root.useHorizontalDock ? "abyssScaleModulesSlider" : ""
                            Layout.fillWidth:true;Layout.preferredWidth:190*Appearance.fontSizeScale
                            Layout.minimumWidth:75*Appearance.fontSizeScale
                            
                            
                            from:.6;to:1.8;stepSize:.01;value:root.moduleScale
                            onPressedChanged:pressed ? root.beginEdgeSliderDrag("moduleScale") : root.endEdgeSliderDrag()
                            onMoved:root.queueEdgeSliderCommit("moduleScale",root.editingEdge,value,!pressed)
                            StyledToolTip { text:"Overall module scale" }
                            }
                            }
                    }
                }

                // Compact Presets bar for narrow/side fallback toolbar
                ColumnLayout {
                    id: fallbackPresetsBar
                    objectName: !root.useHorizontalDock ? "abyssPresetsDockPane" : ""
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 4
                    readonly property var selectedPreset: root.availablePresets[fallbackPresetChoice.currentIndex] ?? null
                    readonly property bool isRenamingSelected: Boolean(selectedPreset) && !selectedPreset.locked && root.renamingPresetId === selectedPreset.id
                    readonly property bool isConfirmingDeleteSelected: Boolean(selectedPreset) && !selectedPreset.locked && root.confirmDeletePresetId === selectedPreset.id

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 4

                        StyledComboBox {
                            id: fallbackPresetChoice
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            baseHeight: 26 * Appearance.fontSizeScale
                            popupMinimumWidth: 168 * Appearance.fontSizeScale
                            enabled: root.availablePresets.length > 0
                            displayText: root.availablePresets.length > 0 ? "" : Translation.tr("No presets")
                            textRole: "name"
                            valueRole: "id"
                            model: root.availablePresets
                            currentIndex: {
                                const idx = root.availablePresets.findIndex(p => p.id === root.activePresetId)
                                return idx >= 0 ? idx : 0
                            }
                            onCurrentIndexChanged: {
                                const cur = root.availablePresets[currentIndex] ?? null
                                if (root.renamingPresetId && cur?.id !== root.renamingPresetId)
                                    root.cancelRenamePreset()
                                if (root.confirmDeletePresetId && cur?.id !== root.confirmDeletePresetId)
                                    root.cancelDeleteUserPreset()
                            }
                            onActivated: {
                                const picked = root.availablePresets[currentIndex]
                                if (picked) root.applyPreset(picked)
                            }
                            StyledToolTip { text: Translation.tr("Apply layout preset") }
                        }

                        RippleButton {
                            objectName: !root.useHorizontalDock ? "abyssPresetSaveButton" : ""
                            implicitWidth: 26 * Appearance.fontSizeScale
                            implicitHeight: 26 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: Appearance.colors.colPrimary
                            colBackgroundHover: Appearance.colors.colPrimaryHover
                            onClicked: root.saveCurrentPreset(root.presetNameDraft)
                            contentItem: Item {
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "bookmark_add"
                                    iconSize: 14 * Appearance.fontSizeScale
                                    color: Appearance.colors.colOnPrimary
                                }
                            }
                            StyledToolTip { text: Translation.tr("Save current layout as preset") }
                        }

                        RippleButton {
                            objectName: !root.useHorizontalDock ? "abyssPresetRenameButton" : ""
                            readonly property var selectedPreset: fallbackPresetsBar.selectedPreset
                            visible: Boolean(selectedPreset) && !selectedPreset.locked
                            enabled: Boolean(selectedPreset) && !selectedPreset.locked
                            implicitWidth: 26 * Appearance.fontSizeScale
                            implicitHeight: 26 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: fallbackPresetsBar.isRenamingSelected ? Appearance.colors.colLayer3Base : "transparent"
                            colBackgroundHover: Appearance.colors.colLayer3Hover
                            onClicked: {
                                if (!selectedPreset || selectedPreset.locked) return
                                if (fallbackPresetsBar.isRenamingSelected)
                                    root.cancelRenamePreset()
                                else
                                    root.beginRenamePreset(selectedPreset.id)
                            }
                            contentItem: Item {
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "edit"
                                    iconSize: 14 * Appearance.fontSizeScale
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                            StyledToolTip { text: Translation.tr("Rename selected preset") }
                        }

                        RippleButton {
                            objectName: !root.useHorizontalDock ? "abyssPresetUpdateButton" : ""
                            readonly property var selectedPreset: fallbackPresetsBar.selectedPreset
                            visible: Boolean(selectedPreset) && !selectedPreset.locked
                            enabled: Boolean(selectedPreset) && !selectedPreset.locked
                            implicitWidth: 26 * Appearance.fontSizeScale
                            implicitHeight: 26 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: "transparent"
                            colBackgroundHover: Appearance.colors.colLayer3Hover
                            onClicked: if (selectedPreset && !selectedPreset.locked) root.overwriteUserPreset(selectedPreset.id)
                            contentItem: Item {
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "save"
                                    iconSize: 14 * Appearance.fontSizeScale
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                            StyledToolTip { text: Translation.tr("Update selected preset with current layout") }
                        }

                        RippleButton {
                            objectName: !root.useHorizontalDock ? "abyssPresetDeleteButton" : ""
                            readonly property var selectedPreset: fallbackPresetsBar.selectedPreset
                            visible: Boolean(selectedPreset) && !selectedPreset.locked
                            enabled: Boolean(selectedPreset) && !selectedPreset.locked
                            implicitWidth: 26 * Appearance.fontSizeScale
                            implicitHeight: 26 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: fallbackPresetsBar.isConfirmingDeleteSelected ? Qt.alpha(Appearance.colors.colError, 0.16) : "transparent"
                            colBackgroundHover: Qt.alpha(Appearance.colors.colError, 0.16)
                            onClicked: {
                                if (!selectedPreset || selectedPreset.locked) return
                                if (fallbackPresetsBar.isConfirmingDeleteSelected)
                                    root.cancelDeleteUserPreset()
                                else
                                    root.requestDeleteUserPreset(selectedPreset.id)
                            }
                            contentItem: Item {
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "delete"
                                    iconSize: 14 * Appearance.fontSizeScale
                                    color: Appearance.colors.colError
                                }
                            }
                            StyledToolTip { text: Translation.tr("Delete selected preset") }
                        }
                    }

                    RowLayout {
                        visible: fallbackPresetsBar.isRenamingSelected
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 4

                        TextField {
                            id: fallbackPresetRenameField
                            objectName: (!root.useHorizontalDock && fallbackPresetsBar.isRenamingSelected) ? "abyssPresetRenameInput" : ""
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            implicitHeight: 26 * Appearance.fontSizeScale
                            maximumLength: 48
                            placeholderText: Translation.tr("Preset name...")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colOnLayer1
                            placeholderTextColor: Appearance.colors.colSubtext
                            selectionColor: Appearance.colors.colPrimaryContainer
                            selectedTextColor: Appearance.colors.colOnPrimaryContainer
                            leftPadding: 8
                            rightPadding: 8
                            onTextEdited: root.renamingPresetDraft = text
                            onVisibleChanged: {
                                if (visible) {
                                    text = root.renamingPresetDraft
                                    Qt.callLater(() => {
                                        if (typeof fallbackPresetRenameField !== "undefined" && fallbackPresetRenameField && fallbackPresetRenameField.visible) {
                                            fallbackPresetRenameField.forceActiveFocus()
                                            fallbackPresetRenameField.selectAll()
                                        }
                                    })
                                } else {
                                    text = ""
                                }
                            }
                            Keys.onReturnPressed: event => {
                                if (fallbackPresetsBar.selectedPreset)
                                    root.renameUserPreset(fallbackPresetsBar.selectedPreset.id, text)
                                event.accepted = true
                            }
                            Keys.onEnterPressed: event => {
                                if (fallbackPresetsBar.selectedPreset)
                                    root.renameUserPreset(fallbackPresetsBar.selectedPreset.id, text)
                                event.accepted = true
                            }
                            Keys.onEscapePressed: event => {
                                root.cancelRenamePreset()
                                root.forceActiveFocus()
                                event.accepted = true
                            }
                            background: Rectangle {
                                radius: 7
                                color: Appearance.colors.colLayer1Base
                                border.width: fallbackPresetRenameField.activeFocus ? 1.5 : 1
                                border.color: fallbackPresetRenameField.activeFocus
                                    ? Appearance.colors.colPrimary
                                    : Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)
                            }
                        }

                        RippleButton {
                            objectName: (!root.useHorizontalDock && fallbackPresetsBar.isRenamingSelected) ? "abyssPresetRenameConfirmButton" : ""
                            padding: 0
                            implicitWidth: Math.max(40, fbRenameSaveLbl.implicitWidth + 14)
                            implicitHeight: 26 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: Appearance.colors.colPrimary
                            colBackgroundHover: Appearance.colors.colPrimaryHover
                            onClicked: if (fallbackPresetsBar.selectedPreset) root.renameUserPreset(fallbackPresetsBar.selectedPreset.id, fallbackPresetRenameField.text)
                            contentItem: Item {
                                StyledText {
                                    id: fbRenameSaveLbl
                                    anchors.centerIn: parent
                                    horizontalAlignment: Text.AlignHCenter
                                    text: Translation.tr("Save")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnPrimary
                                }
                            }
                        }

                        RippleButton {
                            objectName: (!root.useHorizontalDock && fallbackPresetsBar.isRenamingSelected) ? "abyssPresetRenameCancelButton" : ""
                            padding: 0
                            implicitWidth: Math.max(44, fbRenameCancelLbl.implicitWidth + 14)
                            implicitHeight: 26 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: Appearance.colors.colLayer3Base
                            colBackgroundHover: Appearance.colors.colLayer3Hover
                            onClicked: root.cancelRenamePreset()
                            contentItem: Item {
                                StyledText {
                                    id: fbRenameCancelLbl
                                    anchors.centerIn: parent
                                    horizontalAlignment: Text.AlignHCenter
                                    text: Translation.tr("Cancel")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnLayer3
                                }
                            }
                        }
                    }

                    RowLayout {
                        visible: fallbackPresetsBar.isConfirmingDeleteSelected
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 4

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Translation.tr("Delete preset?")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colError
                            elide: Text.ElideRight
                            maximumLineCount: 1
                        }

                        RippleButton {
                            objectName: (!root.useHorizontalDock && fallbackPresetsBar.isConfirmingDeleteSelected) ? "abyssPresetDeleteConfirmYesButton" : ""
                            padding: 0
                            implicitWidth: Math.max(38, fbDelYesLbl.implicitWidth + 14)
                            implicitHeight: 24 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: Appearance.colors.colError
                            colBackgroundHover: Appearance.colors.colErrorHover
                            onClicked: root.confirmDeleteUserPreset()
                            contentItem: Item {
                                StyledText {
                                    id: fbDelYesLbl
                                    anchors.centerIn: parent
                                    horizontalAlignment: Text.AlignHCenter
                                    text: Translation.tr("Yes")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.DemiBold
                                    color: Appearance.colors.colOnError
                                }
                            }
                        }

                        RippleButton {
                            objectName: (!root.useHorizontalDock && fallbackPresetsBar.isConfirmingDeleteSelected) ? "abyssPresetDeleteConfirmNoButton" : ""
                            padding: 0
                            implicitWidth: Math.max(34, fbDelNoLbl.implicitWidth + 14)
                            implicitHeight: 24 * Appearance.fontSizeScale
                            buttonRadius: 7
                            colBackground: Appearance.colors.colLayer3Base
                            colBackgroundHover: Appearance.colors.colLayer3Hover
                            onClicked: root.cancelDeleteUserPreset()
                            contentItem: Item {
                                StyledText {
                                    id: fbDelNoLbl
                                    anchors.centerIn: parent
                                    horizontalAlignment: Text.AlignHCenter
                                    text: Translation.tr("No")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.Medium
                                    color: Appearance.colors.colOnLayer3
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
}
