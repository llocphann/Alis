import qs.modules.common
import qs.modules.common.widgets
import qs.services
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import Quickshell.Io
import Quickshell.Widgets

IconImage {
    id: root
    property string url
    property string displayText

    property real size: 32
    property string downloadUserAgent: Config.options?.networking.userAgent ?? ""
    property string faviconDownloadPath: Directories.favicons
    readonly property string _rawDomain: String(url.includes("vertexaisearch") ? displayText : (StringUtils.getDomain(url) ?? "")).trim()
    readonly property bool _validDomain: /^[a-z0-9.-]{1,253}$/i.test(_rawDomain)
        && !_rawDomain.includes("..")
        && !_rawDomain.startsWith(".")
        && !_rawDomain.endsWith(".")
        && !_rawDomain.startsWith("-")
    property string domainName: _validDomain ? _rawDomain : ""
    property string faviconUrl: _validDomain ? `https://www.google.com/s2/favicons?domain=${domainName}&sz=32` : ""
    property string fileName: _validDomain ? `${domainName}.ico` : ""
    property string faviconFilePath: _validDomain ? `${faviconDownloadPath}/${fileName}` : ""
    property string urlToLoad

    Process {
        id: faviconDownloadProcess
        running: false
        // -f + --remove-on-error: Google answers 404 with an HTML body for any
        // domain it cannot resolve (a localhost player, an intranet host), and
        // without this the error page is cached as an .ico that the image
        // loader then fails to decode on every startup, forever, because the
        // [ -f ] guard never re-fetches it.
        command: [
            "/usr/bin/bash", "-c",
            'if [ -f "$2" ]; then exit 0; fi; mkdir -p -- "$(dirname -- "$2")"; if [ -n "$3" ]; then /usr/bin/curl -sfL --connect-timeout 4 --max-time 8 --remove-on-error -o "$2" -H "User-Agent: $3" -- "$1"; else /usr/bin/curl -sfL --connect-timeout 4 --max-time 8 --remove-on-error -o "$2" -- "$1"; fi',
            "--",
            root.faviconUrl,
            root.faviconFilePath,
            root.downloadUserAgent
        ]
        onExited: (exitCode, exitStatus) => {
            if (exitCode === 0 && root._validDomain) root.urlToLoad = root.faviconFilePath
        }
    }

    Component.onCompleted: {
        if (root._validDomain)
            faviconDownloadProcess.running = true
    }

    source: Qt.resolvedUrl(root.urlToLoad)
    implicitSize: root.size

    layer.enabled: root.visible && root.status === Image.Ready
    layer.effect: OpacityMask {
        maskSource: Rectangle {
            width: root.implicitSize
            height: root.implicitSize
            radius: Appearance.rounding.full
        }
    }
}