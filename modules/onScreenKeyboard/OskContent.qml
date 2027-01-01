import qs.modules.common
import qs.services.deferred
import "layouts.js" as Layouts
import QtQuick
import QtQuick.Layouts

Item {
    id: root    
    property bool directInput: false
    property bool persistLayout: false
    property int directShiftMode: 0
    property bool directAltGr: false
    property string layoutOverride: ""

    signal directKeyPressed(string text)
    signal directBackspace()
    signal directEnter()
    signal directEscape()

    property var layouts: Layouts.byName
    readonly property var layoutNames: Object.keys(layouts)
    property var activeLayoutName: (root.layoutOverride.length > 0 && layouts.hasOwnProperty(root.layoutOverride))
        ? root.layoutOverride
        : (layouts.hasOwnProperty(Config.options?.osk?.layout))
            ? Config.options?.osk?.layout
            : Layouts.defaultLayout
    property var currentLayout: layouts[activeLayoutName]

    function resetDirectModifiers(): void {
        root.directShiftMode = 0;
        root.directAltGr = false;
    }

    function _releaseActiveModifiers(): void {
        root.resetDirectModifiers();
        if (!root.directInput)
            Ydotool.releaseAllKeys();
    }

    function selectLayout(name: string): void {
        if (!name || !root.layouts.hasOwnProperty(name))
            return;
        const changing = root.activeLayoutName !== name;
        if (changing)
            root._releaseActiveModifiers();
        root.layoutOverride = name;
        if (root.persistLayout && Config.options?.osk?.layout !== name)
            Config.setNestedValue("osk.layout", name);
    }

    function cycleLayout(): void {
        if (root.layoutNames.length <= 1)
            return;
        const idx = root.layoutNames.indexOf(root.activeLayoutName);
        const nextIdx = (idx >= 0 ? idx + 1 : 0) % root.layoutNames.length;
        root.selectLayout(root.layoutNames[nextIdx]);
    }

    Connections {
        target: Config.options?.osk ?? null
        function onLayoutChanged(): void {
            const configured = Config.options?.osk?.layout ?? "";
            if (root.layouts.hasOwnProperty(configured)) {
                const changing = root.activeLayoutName !== configured;
                root.layoutOverride = "";
                if (changing)
                    root._releaseActiveModifiers();
            }
        }
    }

    implicitWidth: keyRows.implicitWidth
    implicitHeight: keyRows.implicitHeight

    ColumnLayout {
        id: keyRows
        anchors.fill: parent
        spacing: 6

        Repeater {
            model: root.currentLayout.keys

            delegate: RowLayout {
                id: keyRow
                required property var modelData
                spacing: 6
                
                Repeater {
                    model: modelData
                    // A normal key looks like this: {label: "a", labelShift: "A", shape: "normal", keycode: 30, type: "normal"}
                    delegate: OskKey { 
                        required property var modelData
                        keyData: modelData
                        directInput: root.directInput
                        directShiftMode: root.directShiftMode
                        directAltGr: root.directAltGr
                        onDirectShiftModeRequested: mode => root.directShiftMode = mode
                        onDirectAltGrToggled: root.directAltGr = !root.directAltGr
                        onDirectKeyEmitted: text => {
                            root.directKeyPressed(text);
                            if (root.directShiftMode === 1)
                                root.directShiftMode = 0;
                            if (root.directAltGr)
                                root.directAltGr = false;
                        }
                        onDirectBackspaceEmitted: root.directBackspace()
                        onDirectEnterEmitted: root.directEnter()
                        onDirectEscapeEmitted: root.directEscape()
                    }
                }
            }
        }
    }
}
