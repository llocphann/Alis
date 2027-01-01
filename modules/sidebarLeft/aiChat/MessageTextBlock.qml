pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

ColumnLayout {
    id: root
    // These are needed on the parent loader
    property bool editing: false
    property bool renderMarkdown: true
    property bool enableMouseSelection: false
    property var segmentContent: ""
    property var messageData: {}
    property bool done: true
    property bool forceDisableChunkSplitting: false

    property list<string> renderedLatexHashes: []
    property string renderedSegmentContent: ""
    property string shownText: ""
    property string _draftContent: ""
    property bool _hasDraft: false
    property bool _syncingEdit: false
    property bool fadeChunkSplitting: !forceDisableChunkSplitting && !editing && !/\n\|/.test(shownText) && (Config.options?.sidebar?.ai?.textFadeIn ?? false)

    function currentSegmentContent(): string {
        return root._hasDraft ? root._draftContent : String(root.segmentContent ?? "");
    }

    Layout.fillWidth: true

    Timer {
        id: renderTimer
        interval: 1000
        repeat: false
        onTriggered: {
            renderLatex()
            for (const hash of renderedLatexHashes) {
                handleRenderedLatex(hash, true);
            }
        }
    }

    function renderLatex() {
        // Regex for $...$, $$...$$, \[...\]
        // Note: This is a simple approach and may need refinement for edge cases
        let regex = /(\$\$([\s\S]+?)\$\$)|(\$([^\$]+?)\$)|(\\\[((?:.|\n)+?)\\\])|(\\\(([\s\S]+?)\\\))/g;
        let match;
        while ((match = regex.exec(segmentContent)) !== null) {
            let expression = match[1] || match[2] || match[3] || match[4] || match[5] || match[6] || match[7] || match[8];
            if (expression) {
                Qt.callLater(() => {
                    const [renderHash, isNew] = LatexRenderer.requestRender(expression.trim());
                    if (!renderedLatexHashes.includes(renderHash)) {
                        renderedLatexHashes.push(renderHash);
                    }
                });
            }
        }
    }

    function handleRenderedLatex(hash, force = false) {
        if (renderedLatexHashes.includes(hash) || force) {
            const imagePath = LatexRenderer.renderedImagePaths[hash];
            const markdownImage = `![latex](${imagePath})`;

            const expression = LatexRenderer.processedExpressions[hash];
            renderedSegmentContent = renderedSegmentContent.replace(expression, markdownImage);
        }
    }

    onDoneChanged: {
        renderTimer.restart();
    }
    onEditingChanged: {
        root._syncingEdit = true;
        try {
            if (!editing) {
                root._hasDraft = false;
                root.shownText = String(renderedSegmentContent ?? "");
                renderLatex();
            } else {
                root._draftContent = String(segmentContent ?? "");
                root._hasDraft = false;
                root.shownText = root._draftContent;
            }
        } finally {
            root._syncingEdit = false;
        }
    }

    onSegmentContentChanged: {
        // console.log("Segment content changed: " + segmentContent);
        renderedSegmentContent = String(segmentContent ?? "");
        if (!root.editing && segmentContent) {
            root.renderLatex();
        }
    }

    onRenderedSegmentContentChanged: {
        // console.log("Rendered segment content changed: " + renderedSegmentContent);
        if (!root.editing) {
            root.shownText = String(renderedSegmentContent ?? "");
        }
    }

    // When something finishes rendering
    // 1. Check if the hash is in the list
    // 2. If it is, replace the expression with the image path
    Connections {
        target: LatexRenderer
        function onRenderFinished(hash, imagePath) {
            const expression = LatexRenderer.processedExpressions[hash];
            // console.log("Render finished: " + hash + " " + expression);
            handleRenderedLatex(hash);
        }
    }

    spacing: 0
    Repeater {
        id: textLinesRepeater
        property list<real> textLineOpacities: []
        model: ScriptModel {
            // Split by either double newlines or single newlines in a list
            values: {
                if (!root.fadeChunkSplitting)
                    return [root.shownText]

                const chunks = root.shownText.split(/\n\n(?= {0,2})|\n(?= {0,2}[-\*])/g)
                let writeCount = 0
                for (let i = 0; i < chunks.length; i++) {
                    const line = chunks[i]
                    if (line.trim() !== "")
                        chunks[writeCount++] = line
                }
                chunks.length = writeCount
                return chunks
            }
            onValuesChanged: {
                while (textLinesRepeater.textLineOpacities.length < values.length) {
                    textLinesRepeater.textLineOpacities.push(root.messageData.done ? 1 : 0);
                }
            }
        }
        delegate: TextArea {
            id: textArea
            required property int index
            required property string modelData

            // Fade in animation
            visible: opacity > 0
            opacity: fadeChunkSplitting ? (textLinesRepeater.textLineOpacities[index] ?? (root.messageData.done ? 1 : 0)) : 1
            Connections {
                target: root.messageData
                function onDoneChanged() {
                    if (root.messageData.done) {
                        textLinesRepeater.textLineOpacities[textArea.index] = 1
                    }
                }
            }
            Connections {
                target: textLinesRepeater.model
                function onValuesChanged() {
                    if (textLinesRepeater.model.values.length > textArea.index + 1) {
                        textLinesRepeater.textLineOpacities[textArea.index] = 1
                    }
                }
            }
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }

            Layout.fillWidth: true
            readOnly: !editing
            selectByMouse: enableMouseSelection || editing
            renderType: Text.NativeRendering
            font.family: Appearance.font.family.reading
            font.hintingPreference: Font.PreferNoHinting // Prevent weird bold text
            font.pixelSize: Appearance.font.pixelSize.small
            selectedTextColor: Appearance.alisEverywhere ? Appearance.alis.colOnSelection : Appearance.colors.colOnSecondaryContainer
            selectionColor: Appearance.alisEverywhere ? Appearance.alis.colSelection : Appearance.colors.colSecondaryContainer
            wrapMode: TextEdit.Wrap
            color: root.messageData?.thinking ? (Appearance.alisEverywhere ? Appearance.alis.colTextSecondary : Appearance.colors.colSubtext) : (Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colOnLayer1)

            property bool _syncingText: false
            function _syncTextArea(): void {
                textArea._syncingText = true
                try {
                    const wantFormat = (root.renderMarkdown && !root.editing) ? TextEdit.MarkdownText : TextEdit.PlainText
                    if (textArea.textFormat !== wantFormat)
                        textArea.textFormat = wantFormat
                    textArea.text = textArea.modelData
                } finally {
                    textArea._syncingText = false
                }
            }

            Component.onCompleted: textArea._syncTextArea()
            onModelDataChanged: textArea._syncTextArea()
            Connections {
                target: root
                function onEditingChanged() {
                    textArea._syncTextArea()
                }
                function onRenderMarkdownChanged() {
                    textArea._syncTextArea()
                }
            }

            onTextChanged: {
                if (!root.editing || root._syncingEdit || textArea._syncingText)
                    return
                root._draftContent = text
                root._hasDraft = true
            }

            onLinkActivated: (link) => {
                Qt.openUrlExternally(link)
                GlobalStates.sidebarLeftOpen = false
            }

            MouseArea { // Pointing hand for links
                anchors.fill: parent
                acceptedButtons: Qt.NoButton // Only for hover
                hoverEnabled: true
                cursorShape: parent.hoveredLink !== "" ? Qt.PointingHandCursor :
                    (enableMouseSelection || editing) ? Qt.IBeamCursor : Qt.ArrowCursor
            }

        }
    }
}
