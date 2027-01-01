pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

// Resolves `native/bin/alis-native` once on startup so hot services can spawn
// the Rust binary directly (0 bash `native-dispatch` forks) while falling back
// cleanly to `scripts/native-dispatch` when `ALIS_NATIVE_BACKEND=python`,
// `ALIS_NATIVE_BIN_DIR` is overridden, or `native/` is absent (isolated tests).
Singleton {
    id: root

    readonly property string directPath: String(Quickshell.shellPath("native/bin/alis-native")).replace(/^file:\/\//, "")
    readonly property string dispatchPath: String(Quickshell.shellPath("scripts/native-dispatch")).replace(/^file:\/\//, "")
    readonly property bool _envAllowsDirect: {
        const backend = String(Quickshell.env("ALIS_NATIVE_BACKEND") ?? "").trim()
        const customDir = String(Quickshell.env("ALIS_NATIVE_BIN_DIR") ?? "").trim()
        return (backend === "" || backend === "rust" || backend === "auto") && customDir === ""
    }

    property bool ready: !root._envAllowsDirect
    property bool directAvailable: false
    // Valid only for 1:1 top-level `alis-native` subcommands; nested `alis-native audio <subcmd>`
    // callers must gate on `ready && directAvailable` with `directPath`, and `alis-inputd`/`alis-theme` callers use `dispatchPath`.
    readonly property string executablePath: (root.ready && root.directAvailable)
        ? root.directPath
        : root.dispatchPath

    function command(subcmd: string, args = []): var {
        const out = [root.executablePath, String(subcmd ?? "")]
        if (Array.isArray(args)) {
            for (let i = 0; i < args.length; ++i)
                out.push(String(args[i]))
        }
        return out
    }

    function markDirectFailed(): void {
        root.directAvailable = false
        root.ready = true
    }

    Process {
        id: probeProc
        running: root._envAllowsDirect && !root.ready
        command: ["/usr/bin/test", "-x", root.directPath]
        onExited: (exitCode, _exitStatus) => {
            root.directAvailable = (exitCode === 0)
            root.ready = true
        }
    }
}
