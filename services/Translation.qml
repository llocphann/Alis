pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    readonly property var availableLanguages: ["en_US"]
    readonly property string languageCode: "en_US"
    property bool isLoading: translationFileView.loadPending
    readonly property string translationKeepSuffix: "/*keep*/"
    property var translations: ({})

    function tr(text) {
        if (!text)
            return "";

        const key = text.toString();
        let translation = root.translations?.[key] ?? key;
        if (translation.endsWith(root.translationKeepSuffix))
            translation = translation.substring(0, translation.length - root.translationKeepSuffix.length).trim();
        return translation;
    }

    FileView {
        id: translationFileView
        property bool loadPending: true
        path: `${Quickshell.shellPath("translations")}/en_US.json`
        printErrors: false

        onLoaded: {
            try {
                const parsed = JSON.parse(text());
                const overrides = {};
                let overrideCount = 0;
                if (parsed && typeof parsed === "object") {
                    const suffix = root.translationKeepSuffix;
                    for (const key in parsed) {
                        if (!Object.prototype.hasOwnProperty.call(parsed, key))
                            continue;
                        let val = String(parsed[key] ?? "");
                        if (val.endsWith(suffix))
                            val = val.substring(0, val.length - suffix.length).trim();
                        if (val.length > 0 && val !== key) {
                            overrides[key] = val;
                            overrideCount++;
                        }
                    }
                }
                if (overrideCount > 0 || Object.keys(root.translations || {}).length > 0)
                    root.translations = overrides;
            } catch (e) {
                console.warn("[Translation] Failed to load English catalog:", e);
                if (Object.keys(root.translations || {}).length > 0)
                    root.translations = ({});
            }
            loadPending = false;
        }

        onLoadFailed: error => {
            console.warn("[Translation] English catalog unavailable; using source strings:", error);
            if (Object.keys(root.translations || {}).length > 0)
                root.translations = ({});
            loadPending = false;
        }
    }
}
