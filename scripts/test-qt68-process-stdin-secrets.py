#!/usr/bin/env python3
"""Unit & loopback security tests for Qt 6.8 stdin secret framing across
MapRouteService, CalendarSync, and Ai / AiTextSession / AiAgentSession.

Verifies:
1. Zero Process.environment assignments across all Alis QML files.
2. MapRouteService helper (`map_route_worker.py --api-key-stdin`) delivers the
   Google Routes API key over stdin, never exposes it in `/proc/<pid>/cmdline`,
   overrides inherited env vars when empty JSON is sent, and fails closed on
   malformed JSON.
3. CalendarSync helpers:
   - ICS `curl -K -` delivers secret subscription URLs over stdin with zero
     `/proc/<pid>/cmdline` leakage.
   - Google OAuth `_gcalSecretExecShim` delivers arbitrary metacharacter
     client secrets via stdin into `ALIS_GCAL_CLIENT_SECRET` with zero
     `/proc/<pid>/cmdline` leakage on either shell or Python child, and
     `env -u ALIS_GCAL_CLIENT_SECRET` strips inherited secrets when clearing.
4. AI helpers:
   - `local-provider-session.py --stdin-envelope` delivers endpoint, model,
     fingerprint, and API key via stdin JSON envelope with zero env or argv
     leakage, enforcing 4 MiB payload limits.
   - Remote AI `bash -c` + `curl -K <(printf ...)` transport (OpenAI bearer,
     Anthropic headers, Gemini query key) and `bash -s` requester script deliver
     auth secrets over stdin with zero `/proc/<pid>/cmdline` leakage across the
     entire process subtree (bash + curl).
5. Offscreen QML runtime check (`qs`) exercising `Ai.textTransport`,
   `Ai.formatTextTransportStdin`, `Ai._curlEscapeConfigValue`,
   `CalendarSync`, and `MapRouteService`.
"""
from __future__ import annotations

import http.server
import importlib.util
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import threading

ROOT = Path(__file__).resolve().parents[1]


def _seed_test_config(folder: Path) -> None:
    """Pre-create a minimal config.json so Config.qml never triggers an async
    first-run writeAdapter() -> inotify FileChanged -> reload() race mid-test."""
    cfg_file = folder / "cfg/alis-framework/alis/config.json"
    cfg_file.parent.mkdir(parents=True, exist_ok=True)
    cfg_file.write_text("{}\n", encoding="utf-8")


def _scan_subtree_cmdlines(root_pid: int) -> list[str]:
    """Read /proc/<pid>/cmdline for root_pid and all current descendants."""
    children: dict[int, list[int]] = {}
    for entry in Path("/proc").iterdir():
        if not entry.name.isdigit():
            continue
        pid = int(entry.name)
        try:
            stat_text = (entry / "stat").read_text(encoding="utf-8", errors="replace")
            rparen = stat_text.rfind(")")
            if rparen == -1:
                continue
            fields = stat_text[rparen + 2 :].split()
            ppid = int(fields[1])
            children.setdefault(ppid, []).append(pid)
        except (OSError, ValueError, IndexError):
            continue

    pids = []
    stack = [root_pid]
    seen = set()
    while stack:
        cur = stack.pop()
        if cur in seen:
            continue
        seen.add(cur)
        pids.append(cur)
        stack.extend(children.get(cur, []))

    cmdlines: list[str] = []
    for pid in pids:
        try:
            raw = Path(f"/proc/{pid}/cmdline").read_bytes()
            cmdlines.append(raw.replace(b"\x00", b" ").decode("utf-8", "replace"))
        except OSError:
            continue
    return cmdlines


def test_static_zero_process_environment_and_no_argv_secrets() -> None:
    env_re = re.compile(r"(\.environment\s*=|(?:^|[;{])\s*environment\s*:)")
    ignored_dirs = {".git", "target", "node_modules", "__pycache__"}
    qml_files = sorted(
        p for p in ROOT.rglob("*.qml")
        if not any(part in ignored_dirs for part in p.relative_to(ROOT).parts)
    )

    offenders = []
    for path in qml_files:
        for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), start=1):
            if env_re.search(line):
                offenders.append(f"{path.relative_to(ROOT)}:{lineno}: {line.strip()}")
    assert not offenders, "Process.environment found:\n" + "\n".join(offenders)

    map_qml = (ROOT / "services/MapRouteService.qml").read_text(encoding="utf-8")
    assert '"--api-key-stdin"' in map_qml, "MapRouteService must pass --api-key-stdin"
    assert '"--google-api-key"' not in map_qml, "MapRouteService must never pass --google-api-key in argv"
    assert "ALIS_GOOGLE_ROUTES_API_KEY" in map_qml, "MapRouteService must frame ALIS_GOOGLE_ROUTES_API_KEY via stdin"

    cal_qml = (ROOT / "services/CalendarSync.qml").read_text(encoding="utf-8")
    assert '"--client-secret"' not in cal_qml, "CalendarSync must never pass --client-secret in argv"
    assert "ALIS_GCAL_CLIENT_SECRET" in cal_qml, "CalendarSync must export ALIS_GCAL_CLIENT_SECRET via stdin shim"
    assert 'fetchProc.write(`url = "${url}"\\n`)' in cal_qml, "CalendarSync must write ICS URL to curl -K - stdin"

    ai_qml = (ROOT / "services/Ai.qml").read_text(encoding="utf-8")
    assert '"--stdin-envelope"' in ai_qml, "Ai.qml must pass --stdin-envelope to local-provider-session.py"
    assert "-K <(printf" in ai_qml, "Ai.qml must pass curl URL/auth headers via -K <(printf ...)"

    print("PASS: static zero Process.environment & no-argv-secret contracts")


def test_map_route_worker_stdin_secret() -> None:
    secret_key = "AIzaSyMapRouteSecretStdin987654321"
    proc_ref: dict[str, subprocess.Popen[bytes]] = {}
    observed = {"api_keys": [], "cmdline_leaks": []}

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            _ = self.rfile.read(length)
            observed["api_keys"].append(self.headers.get("X-Goog-Api-Key", ""))
            proc = proc_ref.get("proc")
            if proc is not None:
                for cmdline in _scan_subtree_cmdlines(proc.pid):
                    if secret_key in cmdline:
                        observed["cmdline_leaks"].append(cmdline)
            body = json.dumps({
                "routes": [{
                    "duration": "420s",
                    "distanceMeters": 3500,
                    "description": "Mock Stdin Route",
                    "polyline": {"encodedPolyline": "_p~iF~ps|U_ulLnnqC"},
                }]
            }).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, fmt: str, *args) -> None:
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        with tempfile.TemporaryDirectory(prefix="alis-map-stdin-") as td:
            env = dict(os.environ)
            env.pop("ALIS_GOOGLE_ROUTES_API_KEY", None)
            env["ALIS_GOOGLE_ROUTES_URL"] = f"http://127.0.0.1:{port}/directions/v2:computeRoutes"
            env["ALIS_OSRM_URL"] = f"http://127.0.0.1:{port}/unreachable-osrm"

            # 1. Valid JSON secret over stdin -> Google Routes receives key; zero cmdline leak
            cmd = [
                sys.executable, str(ROOT / "scripts/calendar/map_route_worker.py"), "route",
                "--origin-lat", "10.7769", "--origin-lon", "106.7009",
                "--dest", "10.7820,106.7050",
                "--mode", "car",
                "--provider", "google",
                "--api-key-stdin",
                "--cache-dir", td,
            ]
            proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
            proc_ref["proc"] = proc
            out, err = proc.communicate(
                input=(json.dumps({"ALIS_GOOGLE_ROUTES_API_KEY": secret_key}) + "\n").encode("utf-8"),
                timeout=15,
            )
            assert proc.returncode == 0, f"map_route_worker rc={proc.returncode} err={err!r}"
            res = json.loads(out.decode("utf-8"))
            assert res["ok"] is True and res["provider"] == "google", res
            assert observed["api_keys"] == [secret_key], observed
            assert not observed["cmdline_leaks"], f"secret leaked in cmdline: {observed['cmdline_leaks']}"

            # 2. Empty JSON secret over stdin MUST override any inherited ALIS_GOOGLE_ROUTES_API_KEY env var
            observed["api_keys"].clear()
            env_leaked = dict(env)
            env_leaked["ALIS_GOOGLE_ROUTES_API_KEY"] = "AIzaShouldBeIgnoredFromParentEnv"
            proc2 = subprocess.run(
                cmd,
                input=(json.dumps({"ALIS_GOOGLE_ROUTES_API_KEY": ""}) + "\n").encode("utf-8"),
                capture_output=True,
                env=env_leaked,
                timeout=15,
            )
            assert proc2.returncode == 0, proc2.stderr
            res2 = json.loads(proc2.stdout.decode("utf-8"))
            assert res2["ok"] is True and res2["provider"] != "google", res2
            assert observed["api_keys"] == [], f"inherited env key was unexpectedly used: {observed['api_keys']}"

            # 3. Malformed JSON stdin fails closed without crashing
            proc3 = subprocess.run(
                cmd,
                input=b"{not-valid-json\n",
                capture_output=True,
                env=env_leaked,
                timeout=15,
            )
            assert proc3.returncode == 0, proc3.stderr
            res3 = json.loads(proc3.stdout.decode("utf-8"))
            assert res3["ok"] is True and res3["provider"] != "google", res3
            assert observed["api_keys"] == [], observed

            # 4. Non-string JSON value fails closed without coercing to "True" / "123"
            proc4 = subprocess.run(
                cmd,
                input=(json.dumps({"ALIS_GOOGLE_ROUTES_API_KEY": True}) + "\n").encode("utf-8"),
                capture_output=True,
                env=env_leaked,
                timeout=15,
            )
            assert proc4.returncode == 0, proc4.stderr
            res4 = json.loads(proc4.stdout.decode("utf-8"))
            assert res4["ok"] is True and res4["provider"] != "google", res4
            assert observed["api_keys"] == [], observed
    finally:
        srv.shutdown()
        srv.server_close()

    print("PASS: MapRouteService map_route_worker.py --api-key-stdin delivery & zero cmdline leak")


def test_calendar_sync_stdin_helpers() -> None:
    cal_qml = (ROOT / "services/CalendarSync.qml").read_text(encoding="utf-8")
    m = re.search(r"readonly property string _gcalSecretExecShim:\s*'([^']+)'", cal_qml)
    assert m, "Could not extract _gcalSecretExecShim from CalendarSync.qml"
    shim = m.group(1)

    tricky_secret = r'''GOCSPX-s3cr3t$HOME`id`'single'"double"\slash;pipe|space  end'''
    with tempfile.TemporaryDirectory(prefix="alis-cal-stdin-") as td:
        probe = Path(td) / "probe_gcal.py"
        probe.write_text(
            "import json, os, pathlib, sys\n"
            "cmdlines = []\n"
            "for pid in (os.getpid(), os.getppid()):\n"
            "    try:\n"
            "        cmdlines.append(pathlib.Path(f'/proc/{pid}/cmdline').read_bytes().replace(b'\\x00', b' ').decode('utf-8', 'replace'))\n"
            "    except OSError:\n"
            "        pass\n"
            "print(json.dumps({'secret': os.environ.get('ALIS_GCAL_CLIENT_SECRET'), 'argv': sys.argv[1:], 'cmdlines': cmdlines}))\n",
            encoding="utf-8",
        )

        # 1. Deliver metacharacter secret via stdin shim
        env_clean = dict(os.environ)
        env_clean.pop("ALIS_GCAL_CLIENT_SECRET", None)
        res = subprocess.run(
            ["/bin/sh", "-c", shim, "sh", str(probe), "save-credentials", "--client-id", "cid-123"],
            input=tricky_secret + "\n",
            capture_output=True,
            text=True,
            env=env_clean,
            timeout=10,
        )
        assert res.returncode == 0, res.stderr
        doc = json.loads(res.stdout)
        assert doc["secret"] == tricky_secret, f"secret mismatch: {doc['secret']!r}"
        assert doc["argv"] == ["save-credentials", "--client-id", "cid-123"], doc["argv"]
        for cl in doc["cmdlines"]:
            assert "GOCSPX-s3cr3t" not in cl, f"secret leaked into cmdline: {cl!r}"

        # 2. Clear-secret path (`env -u ALIS_GCAL_CLIENT_SECRET`) strips inherited secret
        env_dirty = dict(os.environ, ALIS_GCAL_CLIENT_SECRET="leaked-parent-secret")
        res2 = subprocess.run(
            ["env", "-u", "ALIS_GCAL_CLIENT_SECRET", "/usr/bin/python3", str(probe), "save-credentials", "--client-id", "cid-123", "--clear-secret"],
            capture_output=True,
            text=True,
            env=env_dirty,
            timeout=10,
        )
        assert res2.returncode == 0, res2.stderr
        doc2 = json.loads(res2.stdout)
        assert doc2["secret"] is None, f"inherited secret was not stripped: {doc2['secret']!r}"

    print("PASS: CalendarSync stdin secret shim delivery, metacharacter fidelity & env -u strip")


def test_ai_local_provider_stdin_envelope() -> None:
    sys.path.insert(0, str(ROOT / "scripts/ai"))
    spec = importlib.util.spec_from_file_location("local_provider", ROOT / "scripts/ai/local_provider.py")
    assert spec and spec.loader
    local = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(local)

    secret_key = "sk-local-envelope-secret-4242"
    proc_ref: dict[str, subprocess.Popen[bytes]] = {}
    observed = {"auths": [], "cmdline_leaks": []}
    native_model = {
        "type": "llm",
        "publisher": "lmstudio",
        "key": "fixture",
        "architecture": "qwen",
        "quantization": {"name": "Q4_K_M"},
        "size_bytes": 1024,
        "params_string": "4B",
        "max_context_length": 4096,
        "format": "gguf",
        "loaded_instances": [{"id": "fixture", "config": {"context_length": 4096}}],
    }

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if self.path == "/api/v1/models":
                body = json.dumps({"models": [native_model]}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            _ = self.rfile.read(length)
            observed["auths"].append(self.headers.get("Authorization", ""))
            proc = proc_ref.get("proc")
            if proc is not None:
                for cl in _scan_subtree_cmdlines(proc.pid):
                    if secret_key in cl:
                        observed["cmdline_leaks"].append(cl)
            payload = b'data: {"choices":[{"delta":{"content":"envelope ok"}}]}\n\ndata: [DONE]\n\n'
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(payload)))
            self.end_headers()
            self.wfile.write(payload)

        def log_message(self, fmt: str, *args) -> None:
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    base = f"http://127.0.0.1:{port}"
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        expected_fp = local.verify("lmstudio", base + "/v1/chat/completions", "fixture")["fingerprint"]
        clean_env = {
            k: v for k, v in os.environ.items()
            if not k.startswith("AI_")
        }
        envelope = {
            "env": {
                "AI_ENDPOINT": base + "/v1/chat/completions",
                "AI_LOCAL_MODEL": "fixture",
                "AI_LOCAL_PROVIDER": "lmstudio",
                "AI_LOCAL_FINGERPRINT": expected_fp,
                "AI_LOCAL_KEY": secret_key,
            },
            "payload": {
                "model": "fixture",
                "stream": True,
                "messages": [{"role": "user", "content": "hi"}],
            },
        }
        proc = subprocess.Popen(
            [sys.executable, str(ROOT / "scripts/ai/local-provider-session.py"), "--stdin-envelope"],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            env=clean_env,
        )
        proc_ref["proc"] = proc
        out, err = proc.communicate(input=(json.dumps(envelope) + "\n").encode("utf-8"), timeout=12)
        text = out.decode("utf-8", "replace") + err.decode("utf-8", "replace")
        assert proc.returncode == 0 and "__ALIS_HTTP_STATUS__:200" in text and "envelope ok" in text, text
        assert observed["auths"] == [f"Bearer {secret_key}"], observed
        assert not observed["cmdline_leaks"], f"secret leaked in cmdline: {observed['cmdline_leaks']}"
        assert secret_key not in text

        # Oversized payload (>4 MiB) rejected without leaking secret
        big_env = dict(envelope)
        big_env["payload"] = {
            "model": "fixture",
            "stream": True,
            "messages": [{"role": "user", "content": "z" * (4 * 1024 * 1024 + 512)}],
        }
        proc_big = subprocess.run(
            [sys.executable, str(ROOT / "scripts/ai/local-provider-session.py"), "--stdin-envelope"],
            input=(json.dumps(big_env) + "\n").encode("utf-8"),
            capture_output=True,
            env=clean_env,
            timeout=12,
        )
        big_text = proc_big.stdout.decode("utf-8", "replace") + proc_big.stderr.decode("utf-8", "replace")
        assert proc_big.returncode == 1 and "4 MiB" in big_text, big_text
        assert secret_key not in big_text
    finally:
        srv.shutdown()
        srv.server_close()

    print("PASS: local-provider-session.py --stdin-envelope delivery, size limit & zero leak")


def test_ai_remote_curl_stdin_and_qml_runtime() -> None:
    qs_bin = shutil.which("qs")
    assert qs_bin, "qs binary required to verify live Ai.qml / CalendarSync.qml / MapRouteService.qml"

    bearer_secret = 'sk-bearer-"quote"\\slash-999'
    anthropic_secret = "sk-ant-secret-55555"
    gemini_secret = "AIzaGeminiQuerySecret77777"
    seen: list[dict] = []
    proc_ref: dict[str, subprocess.Popen[bytes]] = {}
    cmdline_leaks: list[str] = []

    class Handler(http.server.BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length).decode("utf-8", "replace")
            proc = proc_ref.get("proc")
            if proc is not None:
                for cl in _scan_subtree_cmdlines(proc.pid):
                    for tok in (bearer_secret, anthropic_secret, gemini_secret, "sk-bearer", "sk-ant-secret", "AIzaGeminiQuerySecret"):
                        if tok in cl:
                            cmdline_leaks.append(f"{tok} in {cl}")
            seen.append({
                "path": self.path,
                "auth": self.headers.get("Authorization", ""),
                "x_api_key": self.headers.get("x-api-key", ""),
                "anthropic_ver": self.headers.get("anthropic-version", ""),
                "body": body,
            })
            resp = b'data: {"choices":[{"delta":{"content":"ok"}}]}\n\ndata: [DONE]\n\n'
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(resp)))
            self.end_headers()
            self.wfile.write(resp)

        def log_message(self, fmt: str, *args) -> None:
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    try:
        with tempfile.TemporaryDirectory(prefix="alis-qt68-qml-") as td:
            folder = Path(td)
            for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
                (folder / entry).symlink_to(ROOT / entry)
            _seed_test_config(folder)
            out_json = folder / "qml_transports.json"

            (folder / "shell.qml").write_text(
                f'''
import QtQuick
import Quickshell
import qs
import qs.modules.common
import qs.services
import qs.services.ai
import qs.services.deferred

Scope {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Timer {{
        interval: 150
        running: true
        repeat: false
        onTriggered: {{
            try {{
                function check(cond, msg) {{ if (!cond) throw new Error(msg) }}
                // Instantiate all 3 services + sessions cleanly
                check(typeof CalendarSync.normalizeUrl === "function", "CalendarSync missing")
                check(typeof MapRouteService.requestRoute === "function", "MapRouteService missing")
                check(typeof Ai.textTransport === "function", "Ai missing")
                check(typeof Ai.formatTextTransportStdin === "function", "Ai.formatTextTransportStdin missing")
                const textSess = Ai.createTextSession(root)
                const agentSess = Ai.createAgentSession(root)
                check(textSess !== null && agentSess !== null, "AI sessions failed to instantiate")

                KeyringStorage.loaded = true
                KeyringStorage.keyringData = {{
                    apiKeys: {{
                        test_openai: {json.dumps(bearer_secret)},
                        test_anthropic: {json.dumps(anthropic_secret)},
                        test_gemini: {json.dumps(gemini_secret)}
                    }}
                }}

                const openaiStrat = Ai.createStrategy(root, "openai")
                const anthropicStrat = Ai.createStrategy(root, "anthropic")
                const geminiStrat = Ai.createStrategy(root, "gemini")

                const mOpenAi = Ai.aiModelComponent.createObject(root, {{
                    name: "Test OpenAI", model: "gpt-test",
                    endpoint: "http://127.0.0.1:{port}/v1/chat/completions",
                    api_format: "openai", auth_scheme: "bearer",
                    requires_key: true, key_id: "test_openai", local: true
                }})
                const mStrategyTricky = Ai.aiModelComponent.createObject(root, {{
                    name: "Test Strategy Tricky", model: "gpt-tricky",
                    endpoint: "http://127.0.0.1:{port}/v1/chat/completions",
                    api_format: "openai", auth_scheme: "strategy",
                    requires_key: true, key_id: "test_openai", local: true
                }})
                const trickyDollarKey = "sk-abc$$def$&ghi$'jkl"
                const trickyHeaders = Ai._curlAuthHeadersForModel(mStrategyTricky, openaiStrat, trickyDollarKey)
                check(
                    trickyHeaders.length === 1 && trickyHeaders[0] === ("Authorization: Bearer " + trickyDollarKey),
                    "JS replace corrupted $&/$$ API key under auth_scheme=strategy: " + JSON.stringify(trickyHeaders)
                )
                const mAnthropic = Ai.aiModelComponent.createObject(root, {{
                    name: "Test Anthropic", model: "claude-test",
                    endpoint: "http://127.0.0.1:{port}/v1/messages",
                    api_format: "anthropic", auth_scheme: "anthropic",
                    requires_key: true, key_id: "test_anthropic", local: true
                }})
                const mGemini = Ai.aiModelComponent.createObject(root, {{
                    name: "Test Gemini", model: "gemini-test",
                    endpoint: "http://127.0.0.1:{port}/v1beta/models/gemini:streamGenerateContent",
                    api_format: "gemini", auth_scheme: "strategy",
                    requires_key: true, key_id: "test_gemini", local: true
                }})
                const mLocal = Ai.aiModelComponent.createObject(root, {{
                    name: "Test LMStudio", model: "qwen-local",
                    endpoint: "http://127.0.0.1:{port}/v1/chat/completions",
                    api_format: "openai", provider_id: "lmstudio",
                    requires_key: true, key_id: "test_openai", local: true,
                    local_fingerprint: "{"a" * 64}"
                }})
                const mGguf = Ai.aiModelComponent.createObject(root, {{
                    name: "Test GGUF", model: "local.gguf",
                    api_format: "gguf", gguf_path: "/tmp/m.gguf", runtime_path: "/tmp/llama-server",
                    local: true, requires_key: false
                }})

                const cases = [
                    {{ name: "openai", req: Ai.textTransport(mOpenAi, openaiStrat, {{ model: "gpt-test", stream: true, messages: [] }}) }},
                    {{ name: "anthropic", req: Ai.textTransport(mAnthropic, anthropicStrat, {{ model: "claude-test", stream: true, messages: [] }}) }},
                    {{ name: "gemini", req: Ai.textTransport(mGemini, geminiStrat, {{ contents: [] }}) }},
                    {{ name: "local", req: Ai.textTransport(mLocal, openaiStrat, {{ model: "qwen-local", stream: true, messages: [] }}) }},
                    {{ name: "gguf", req: Ai.textTransport(mGguf, openaiStrat, {{ messages: [] }}) }}
                ]

                const exported = {{}}
                for (const c of cases) {{
                    check(c.req.environment === undefined, c.name + " must not return .environment")
                    const cmdStr = JSON.stringify(c.req.command)
                    check(!cmdStr.includes("sk-bearer") && !cmdStr.includes("sk-ant-secret") && !cmdStr.includes("AIzaGeminiQuerySecret"),
                        c.name + " leaked secret into command argv: " + cmdStr)
                    exported[c.name] = {{
                        command: c.req.command,
                        stdinMode: c.req.stdinMode,
                        stdinData: Ai.formatTextTransportStdin(c.req.stdinMode, c.req.transportMeta, c.req.payload)
                    }}
                }}
                console.info("QT68_EXPORTS_JSON:" + JSON.stringify(exported))
                console.info("QT68_QML_PASS")
            }} catch (e) {{
                console.error("QT68_QML_FAIL:", e.message)
            }}
            Qt.quit()
        }}
    }}
}}
''',
                encoding="utf-8",
            )

            env = dict(os.environ)
            env.pop("WAYLAND_DISPLAY", None)
            env.pop("DISPLAY", None)
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["QT_QUICK_BACKEND"] = "software"
            env["XDG_CONFIG_HOME"] = str(folder / "cfg")
            env["XDG_STATE_HOME"] = str(folder / "state")
            env["XDG_CACHE_HOME"] = str(folder / "cache")

            qs_res = subprocess.run([qs_bin, "-p", str(folder)], env=env, capture_output=True, text=True, timeout=35)
            combined = qs_res.stdout + "\n" + qs_res.stderr
            assert qs_res.returncode == 0 and "QT68_QML_PASS" in combined and "QT68_QML_FAIL" not in combined, combined
            assert "Cannot assign QJSValue to QVariantHash" not in combined, combined

            export_line = next((ln for ln in combined.splitlines() if "QT68_EXPORTS_JSON:" in ln), "")
            assert export_line, combined
            exported = json.loads(export_line.split("QT68_EXPORTS_JSON:", 1)[1])

            # Execute the REAL QML-generated commands + stdin payloads against our loopback server!
            for name in ("openai", "anthropic", "gemini"):
                entry = exported[name]
                proc = subprocess.Popen(
                    entry["command"],
                    stdin=subprocess.PIPE,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                    env={k: v for k, v in os.environ.items() if k != "API_KEY"},
                )
                proc_ref["proc"] = proc
                out, err = proc.communicate(input=entry["stdinData"].encode("utf-8"), timeout=12)
                assert proc.returncode == 0, f"{name} failed rc={proc.returncode} err={err!r}"
                assert b"__ALIS_HTTP_STATUS__:200" in out, out

            assert not cmdline_leaks, f"Secret(s) leaked to /proc/<pid>/cmdline: {cmdline_leaks}"
            assert len(seen) == 3, seen
            assert seen[0]["auth"] == f"Bearer {bearer_secret}", seen[0]
            assert seen[1]["x_api_key"] == anthropic_secret and seen[1]["anthropic_ver"] == "2023-06-01", seen[1]
            assert f"key={gemini_secret}" in seen[2]["path"], seen[2]
            assert exported["local"]["stdinMode"] == "envelope"
            assert "--stdin-envelope" in exported["local"]["command"]
            assert exported["gguf"]["stdinMode"] == "json"
    finally:
        srv.shutdown()
        srv.server_close()

    print("PASS: Ai.qml remote curl-config stdin delivery (OpenAI/Anthropic/Gemini) + QML runtime check")


def test_live_qml_process_e2e() -> None:
    """Exercise REAL Quickshell Process stdin delivery end-to-end under offscreen qs for:
    - CalendarSync.fetchAll() -> curl -K - over stdin
    - MapRouteService.requestRoute() -> map_route_worker.py --api-key-stdin over stdin
    - AiTextSession.start() (including HTTP 400 -> retry-downgrade preserving secret!)
    - AiAgentSession.start()
    - Ai.qml requester.makeRequest() -> bash -s + curl -K <(printf ...) over stdin
    """
    qs_bin = shutil.which("qs")
    assert qs_bin, "qs binary required"

    ics_secret = "cal-ics-live-e2e-token-991"
    map_secret = "AIzaLiveMapE2EKey882"
    ai_secret = "sk-live-ai-e2e-secret-773"

    state = {
        "ics_hits": 0,
        "map_keys": [],
        "ai_auths": [],
        "text_sess_attempts": 0,
        "cmdline_leaks": [],
    }
    qs_proc_ref: dict[str, subprocess.Popen[bytes]] = {}

    sample_ics = (
        "BEGIN:VCALENDAR\r\n"
        "VERSION:2.0\r\n"
        "BEGIN:VEVENT\r\n"
        "UID:live-e2e-1\r\n"
        "SUMMARY:Live Stdin ICS Event\r\n"
        "DTSTART:20270105T090000Z\r\n"
        "DTEND:20270105T100000Z\r\n"
        "END:VEVENT\r\n"
        "END:VCALENDAR\r\n"
    ).encode("utf-8")

    class E2EHandler(http.server.BaseHTTPRequestHandler):
        def _audit_cmdlines(self) -> None:
            p = qs_proc_ref.get("proc")
            if p is None:
                return
            for cl in _scan_subtree_cmdlines(p.pid):
                for tok in (ics_secret, map_secret, ai_secret):
                    if tok in cl:
                        state["cmdline_leaks"].append(f"{tok} in {cl}")

        def do_GET(self) -> None:
            self._audit_cmdlines()
            if self.path == f"/{ics_secret}/basic.ics":
                state["ics_hits"] += 1
                self.send_response(200)
                self.send_header("Content-Type", "text/calendar; charset=utf-8")
                self.send_header("Content-Length", str(len(sample_ics)))
                self.end_headers()
                self.wfile.write(sample_ics)
                return
            self.send_response(404)
            self.end_headers()

        def do_POST(self) -> None:
            self._audit_cmdlines()
            length = int(self.headers.get("Content-Length", "0"))
            raw_body = self.rfile.read(length).decode("utf-8", "replace")
            if self.path == "/google-routes":
                state["map_keys"].append(self.headers.get("X-Goog-Api-Key", ""))
                body = json.dumps({
                    "routes": [{
                        "duration": "300s",
                        "distanceMeters": 2400,
                        "description": "Live QML Stdin Route",
                        "polyline": {"encodedPolyline": "_p~iF~ps|U_ulLnnqC"},
                    }]
                }).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return

            if self.path == "/v1/chat/completions":
                state["ai_auths"].append(self.headers.get("Authorization", ""))
                try:
                    req_doc = json.loads(raw_body)
                except ValueError:
                    req_doc = {}
                # Force a 400 optional-parameter rejection on the first AiTextSession request
                # so we exercise retry-downgrade preserving _transportMeta!
                if req_doc.get("model") == "text-sess-model":
                    state["text_sess_attempts"] += 1
                    if "temperature" in req_doc:
                        err_body = json.dumps({
                            "error": {"message": "Unsupported parameter: temperature is not supported by this model"}
                        }).encode("utf-8")
                        self.send_response(400)
                        self.send_header("Content-Type", "application/json")
                        self.send_header("Content-Length", str(len(err_body)))
                        self.end_headers()
                        self.wfile.write(err_body)
                        return
                tag = req_doc.get("model", "unknown")
                sse = (
                    f'data: {{"choices":[{{"delta":{{"content":"reply-{tag}"}}}}]}}\n\n'
                    'data: [DONE]\n\n'
                ).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(sse)))
                self.end_headers()
                self.wfile.write(sse)
                return

            self.send_response(404)
            self.end_headers()

        def log_message(self, fmt: str, *args) -> None:
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), E2EHandler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()

    try:
        with tempfile.TemporaryDirectory(prefix="alis-qt68-live-e2e-") as td:
            folder = Path(td)
            for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
                (folder / entry).symlink_to(ROOT / entry)
            _seed_test_config(folder)

            (folder / "shell.qml").write_text(
                f'''
import QtQuick
import Quickshell
import qs
import qs.modules.common
import qs.services
import qs.services.ai
import qs.services.deferred

Scope {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    property bool started: false
    property bool icsDone: false
    property bool mapDone: false
    property bool textSessDone: false
    property bool agentSessDone: false
    property bool mainAiDone: false
    property string failure: ""

    property var textSess: null
    property var agentSess: null

    function fail(msg) {{
        if (!failure) failure = msg
        console.error("LIVE_E2E_FAIL:", msg)
        Qt.quit()
    }}

    function maybeFinish() {{
        if (icsDone && mapDone && textSessDone && agentSessDone && mainAiDone) {{
            console.info("LIVE_E2E_PASS")
            Qt.quit()
        }}
    }}

    Connections {{
        target: CalendarSync
        function onFetchFinished(success) {{
            if (!success) {{ root.fail("CalendarSync fetch failed"); return }}
            const found = (CalendarSync.events || []).some(e => e.title === "Live Stdin ICS Event")
            if (!found) {{ root.fail("CalendarSync missing parsed Live Stdin ICS Event"); return }}
            root.icsDone = true
            root.maybeFinish()
        }}
    }}

    Connections {{
        target: MapRouteService
        function onRouteUpdated(cacheKey, result) {{
            if (!result || result.ok !== true || result.provider !== "google") {{
                root.fail("MapRouteService failed: " + JSON.stringify(result))
                return
            }}
            root.mapDone = true
            root.maybeFinish()
        }}
    }}

    Connections {{
        target: Ai
        function onResponseFinished() {{
            const ids = Ai.messageIDs || []
            const last = ids.length > 0 ? Ai.messageByID[ids[ids.length - 1]] : null
            if (!last || !String(last.content || "").includes("reply-main-ai-model")) {{
                root.fail("Ai requester reply mismatch: " + String(last?.content || ""))
                return
            }}
            root.mainAiDone = true
            root.maybeFinish()
        }}
    }}

    function runCases() {{
        if (root.started || !Config.ready) return
        root.started = true
        Config.blockWrites = true
        try {{
            // 1. Trigger CalendarSync ICS fetch via curl -K - stdin
                Config.options.calendar.externalSync.enable = true
                Config.options.calendar.externalSync.sources = [{{
                    id: "live_ics_1",
                    name: "Live ICS",
                    url: "http://127.0.0.1:{port}/{ics_secret}/basic.ics",
                    color: "#4285F4",
                    enabled: true
                }}]
                CalendarSync.fetchAll()

                // 2. Trigger MapRouteService Google route via --api-key-stdin
                Config.options.calendar.map.provider = "google"
                Config.options.calendar.map.googleApiKey = {json.dumps(map_secret)}
                Config.options.calendar.map.originLat = 10.7769
                Config.options.calendar.map.originLon = 106.7009
                MapRouteService.requestRoute("10.7820,106.7050", "car", "", true)

                // 3. Configure Keyring + AI models for AiTextSession, AiAgentSession, and main Ai requester
                KeyringStorage.loaded = true
                KeyringStorage.keyringData = {{ apiKeys: {{ live_e2e_key: {json.dumps(ai_secret)} }} }}
                Ai._initialized = true

                const textModel = Ai.aiModelComponent.createObject(root, {{
                    name: "TextSessModel", model: "text-sess-model",
                    endpoint: "http://127.0.0.1:{port}/v1/chat/completions",
                    api_format: "openai", auth_scheme: "bearer",
                    requires_key: true, key_id: "live_e2e_key", local: true,
                    capabilities: {{ temperature: "supported" }}
                }})
                const agentModel = Ai.aiModelComponent.createObject(root, {{
                    name: "AgentSessModel", model: "agent-sess-model",
                    endpoint: "http://127.0.0.1:{port}/v1/chat/completions",
                    api_format: "openai", auth_scheme: "bearer",
                    requires_key: true, key_id: "live_e2e_key", local: true
                }})
                const mainModel = Ai.aiModelComponent.createObject(root, {{
                    name: "MainAiModel", model: "main-ai-model",
                    endpoint: "http://127.0.0.1:{port}/v1/chat/completions",
                    api_format: "openai", auth_scheme: "bearer",
                    requires_key: true, key_id: "live_e2e_key", local: true
                }})
                Ai.models = Object.assign({{}}, Ai.models, {{
                    "live-text": textModel,
                    "live-agent": agentModel,
                    "live-main": mainModel
                }})

                root.textSess = Ai.createTextSession(root)
                root.textSess.finished.connect((tok, text, err) => {{
                    if (err || !String(text || "").includes("reply-text-sess-model")) {{
                        root.fail("AiTextSession failed: err=" + err + " text=" + text)
                        return
                    }}
                    if (root.textSess._transportMeta !== null) {{
                        root.fail("AiTextSession failed to clear _transportMeta after completion")
                        return
                    }}
                    root.textSessDone = true
                    root.maybeFinish()
                }})
                // Pass explicit temperature=0.5 so server returns 400 first and triggers retry-downgrade!
                if (!root.textSess.start("t1", "live-text", [{{ role: "user", content: "hi" }}], "sys", "off", 0.5, true)) {{
                    root.fail("AiTextSession.start returned false: " + root.textSess.error)
                    return
                }}

                root.agentSess = Ai.createAgentSession(root)
                root.agentSess.finished.connect((tok, text, calls, usage, err) => {{
                    if (err || !String(text || "").includes("reply-agent-sess-model")) {{
                        root.fail("AiAgentSession failed: err=" + err + " text=" + text)
                        return
                    }}
                    if (root.agentSess._transportMeta !== null) {{
                        root.fail("AiAgentSession failed to clear _transportMeta after completion")
                        return
                    }}
                    root.agentSessDone = true
                    root.maybeFinish()
                }})
                if (!root.agentSess.start("a1", "live-agent", [{{ role: "user", content: "hi" }}], "sys", [], "off")) {{
                    root.fail("AiAgentSession.start returned false: " + root.agentSess.error)
                    return
                }}

                // 4. Main Ai requester (bash -s + curl -K <(printf ...))
                Ai.currentModelId = "live-main"
                Ai.sendUserMessage("hello main ai")
            }} catch (e) {{
                root.fail("Exception: " + e.message)
            }}
    }}

    Connections {{
        target: Config
        function onReadyChanged() {{ root.runCases() }}
    }}

    Timer {{
        interval: 200
        running: true
        repeat: false
        onTriggered: root.runCases()
    }}

    Timer {{
        interval: 28000
        running: true
        repeat: false
        onTriggered: root.fail("Timed out waiting for E2E: ics=" + root.icsDone + " map=" + root.mapDone + " text=" + root.textSessDone + " agent=" + root.agentSessDone + " main=" + root.mainAiDone)
    }}
}}
''',
                encoding="utf-8",
            )

            env = dict(os.environ)
            env.pop("WAYLAND_DISPLAY", None)
            env.pop("DISPLAY", None)
            env.pop("ALIS_GOOGLE_ROUTES_API_KEY", None)
            env.pop("API_KEY", None)
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["QT_QUICK_BACKEND"] = "software"
            env["XDG_CONFIG_HOME"] = str(folder / "cfg")
            env["XDG_STATE_HOME"] = str(folder / "state")
            env["XDG_CACHE_HOME"] = str(folder / "cache")
            env["ALIS_GOOGLE_ROUTES_URL"] = f"http://127.0.0.1:{port}/google-routes"
            env["ALIS_OSRM_URL"] = f"http://127.0.0.1:{port}/unreachable-osrm"

            proc = subprocess.Popen(
                [qs_bin, "-p", str(folder)],
                env=env,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
            )
            qs_proc_ref["proc"] = proc
            out, err = proc.communicate(timeout=35)
            combined = out.decode("utf-8", "replace") + "\n" + err.decode("utf-8", "replace")
            assert proc.returncode == 0 and "LIVE_E2E_PASS" in combined and "LIVE_E2E_FAIL" not in combined, combined
            assert "Cannot assign QJSValue to QVariantHash" not in combined, combined
            assert not state["cmdline_leaks"], f"Secrets leaked in /proc/<pid>/cmdline: {state['cmdline_leaks']}"
            assert state["ics_hits"] == 1, state
            assert state["map_keys"] == [map_secret], state
            # 2 attempts for textSess (400 + retry-downgrade) + 1 agentSess + 1 main Ai = 4 auth'd requests
            assert state["text_sess_attempts"] == 2, f"Expected retry-downgrade (2 attempts), got {state}"
            assert state["ai_auths"] == [f"Bearer {ai_secret}"] * 4, state
    finally:
        srv.shutdown()
        srv.server_close()

    print("PASS: live offscreen QML Process E2E (CalendarSync + MapRouteService + AiTextSession retry + AiAgentSession + Ai requester)")


def test_gemini_resumable_upload_stdin_secret() -> None:
    """Verify GeminiApiStrategy.buildScriptFileSetup delivers tricky keys (quotes, backslashes, &, $)
    strictly via curl -K <(printf ...) with zero /proc/<pid>/cmdline leakage across bash/curl/python."""
    qs_bin = shutil.which("qs")
    assert qs_bin, "qs binary required"

    gemini_key = r'''AIza"quote"\slash&amp$'upload99'''
    seen = {
        "start_key": None,
        "upload_key": None,
        "uploaded_bytes": 0,
        "gen_body": "",
        "cmdline_leaks": [],
    }
    proc_ref: dict[str, subprocess.Popen[bytes]] = {}

    class UploadHandler(http.server.BaseHTTPRequestHandler):
        def _audit(self) -> None:
            p = proc_ref.get("proc")
            if p is None:
                return
            for cl in _scan_subtree_cmdlines(p.pid):
                if "AIza" in cl or "upload99" in cl:
                    seen["cmdline_leaks"].append(cl)

        def do_POST(self) -> None:
            self._audit()
            length = int(self.headers.get("Content-Length", "0"))
            body = self.rfile.read(length)
            if self.path == "/upload/v1beta/files":
                seen["start_key"] = self.headers.get("x-goog-api-key")
                self.send_response(200)
                self.send_header("x-goog-upload-url", f"http://127.0.0.1:{self.server.server_port}/upload-target/item1")
                self.send_header("Content-Length", "2")
                self.end_headers()
                self.wfile.write(b"{}")
                return
            if self.path == "/upload-target/item1":
                seen["upload_key"] = self.headers.get("x-goog-api-key")
                seen["uploaded_bytes"] = len(body)
                resp = json.dumps({"file": {"uri": "https://generativelanguage.googleapis.com/v1beta/files/mock-item1"}}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(resp)))
                self.end_headers()
                self.wfile.write(resp)
                return
            if self.path == "/v1beta/models/gemini:streamGenerateContent":
                seen["gen_body"] = body.decode("utf-8", "replace")
                resp = b'[{"candidates":[{"content":{"parts":[{"text":"gemini-upload-ok"}]},"finishReason":"STOP"}]}]\n'
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(resp)))
                self.end_headers()
                self.wfile.write(resp)
                return
            self.send_response(404)
            self.end_headers()

        def log_message(self, fmt: str, *args) -> None:
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), UploadHandler)
    port = srv.server_address[1]
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        with tempfile.TemporaryDirectory(prefix="alis-qt68-gem-upload-") as td:
            folder = Path(td)
            for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
                (folder / entry).symlink_to(ROOT / entry)
            _seed_test_config(folder)
            img = folder / "pixel.png"
            img.write_bytes(
                b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR\x00\x00\x00\x01\x00\x00\x00\x01"
                b"\x08\x06\x00\x00\x00\x1f\x15\xc4\x89\x00\x00\x00\nIDATx\x9cc\x00\x01"
                b"\x00\x00\x05\x00\x01\r\n-\xb4\x00\x00\x00\x00IEND\xaeB`\x82"
            )
            (folder / "shell.qml").write_text(
                f'''
import QtQuick
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.functions as CF
import qs.services
import qs.services.ai

Scope {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    Timer {{
        interval: 150
        running: true
        repeat: false
        onTriggered: {{
            const gStrat = Ai.createStrategy(root, "gemini")
            const m = Ai.aiModelComponent.createObject(root, {{
                name: "Gem", model: "gemini-2.5-flash",
                endpoint: "http://127.0.0.1:{port}/v1beta/models/gemini:streamGenerateContent",
                api_format: "gemini", auth_scheme: "gemini-header", requires_key: true, key_id: "g1", local: true
            }})
            const cleanKey = {json.dumps(gemini_key)}
            const shebang = "#!/usr/bin/env bash\\numask 077\\nAPI_KEY='" + CF.StringUtils.shellSingleQuoteEscape(cleanKey) + "'\\n"
            const setup = gStrat.buildScriptFileSetup({json.dumps("file://" + str(img))})
                .replace("https://generativelanguage.googleapis.com/upload/v1beta/files", "http://127.0.0.1:{port}/upload/v1beta/files")
            const data = gStrat.buildRequestData(m, [{{ role: "user", rawContent: "describe" }}], "sys", undefined, [], {json.dumps("file://" + str(img))})
            const cfg = 'url = "' + Ai._curlEscapeConfigValue(m.endpoint) + '"\\nheader = "' + Ai._curlEscapeConfigValue("x-goog-api-key: " + cleanKey) + '"\\n'
            const req = "printf '%s' '" + CF.StringUtils.shellSingleQuoteEscape(JSON.stringify(data)) + "' | curl -q -sS --no-buffer --noproxy '*' -K <(printf '%s' '" + CF.StringUtils.shellSingleQuoteEscape(cfg) + "') -H 'Content-Type: application/json' --data @- --write-out '\\n__ALIS_HTTP_STATUS__:%{{http_code}}\\n'\\n"
            console.info("GEM_UPLOAD_SCRIPT:" + JSON.stringify(gStrat.finalizeScriptContent(shebang + setup + req)))
            Qt.quit()
        }}
    }}
}}
''',
                encoding="utf-8",
            )
            env = dict(os.environ)
            env.pop("WAYLAND_DISPLAY", None)
            env.pop("DISPLAY", None)
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["QT_QUICK_BACKEND"] = "software"
            env["XDG_CONFIG_HOME"] = str(folder / "cfg")
            env["XDG_STATE_HOME"] = str(folder / "state")
            env["XDG_CACHE_HOME"] = str(folder / "cache")

            qs_res = subprocess.run([qs_bin, "-p", str(folder)], env=env, capture_output=True, text=True, timeout=35)
            combined = qs_res.stdout + "\n" + qs_res.stderr
            line = next((ln for ln in combined.splitlines() if "GEM_UPLOAD_SCRIPT:" in ln), "")
            assert qs_res.returncode == 0 and line, combined
            script = json.loads(line.split("GEM_UPLOAD_SCRIPT:", 1)[1])

            proc = subprocess.Popen(
                ["/usr/bin/bash", "-s"],
                stdin=subprocess.PIPE,
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                env={k: v for k, v in os.environ.items() if k != "API_KEY"},
            )
            proc_ref["proc"] = proc
            out, err = proc.communicate(input=script.encode("utf-8"), timeout=15)
            assert proc.returncode == 0, f"Gemini upload script failed rc={proc.returncode} err={err!r}"
            assert b"__ALIS_HTTP_STATUS__:200" in out and b"gemini-upload-ok" in out, out
            assert seen["start_key"] == gemini_key, seen
            assert seen["upload_key"] == gemini_key, seen
            assert seen["uploaded_bytes"] == img.stat().st_size, seen
            assert "mock-item1" in seen["gen_body"] and "image/png" in seen["gen_body"], seen
            assert not seen["cmdline_leaks"], seen["cmdline_leaks"]
    finally:
        srv.shutdown()
        srv.server_close()

    print("PASS: GeminiApiStrategy resumable upload -K <(printf ...) E2E + zero cmdline leak")


def test_ai_requester_continuation_large_payload_and_multi_queues() -> None:
    """Regression guard for Quickshell Process signal order (onExited before onRunningChanged(false)):
    - Ai.qml requester tool-call continuation (remote bash -s AND local lmstudio --stdin-envelope)
    - Ai.qml requester 220 KiB payload over bash -s stdin
    - CalendarSync multi-source ICS fetch (invalid + HTTP 500 + 2 valid sources)
    - MapRouteService back-to-back queued routes + re-entrant requestRoute from onRouteUpdated
    """
    qs_bin = shutil.which("qs")
    assert qs_bin, "qs binary required"

    sys.path.insert(0, str(ROOT / "scripts/ai"))
    spec = importlib.util.spec_from_file_location("local_provider", ROOT / "scripts/ai/local_provider.py")
    assert spec and spec.loader
    local = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(local)

    native_model = {
        "type": "llm",
        "publisher": "lmstudio",
        "key": "local-tool-m",
        "architecture": "qwen",
        "quantization": {"name": "Q4_K_M"},
        "size_bytes": 1024,
        "params_string": "4B",
        "max_context_length": 4096,
        "format": "gguf",
        "loaded_instances": [{"id": "local-tool-m", "config": {"context_length": 4096}}],
    }

    ai_secret = "sk-cont-$$$&-secret-111"
    map_secret = "AIzaMultiRouteKey222"
    stats = {
        "remote_tool_calls": 0,
        "local_tool_calls": 0,
        "big_body_len": 0,
        "ics_paths": [],
        "route_keys": [],
        "auths": [],
    }

    class MultiHandler(http.server.BaseHTTPRequestHandler):
        def do_GET(self) -> None:
            if self.path == "/api/v1/models":
                body = json.dumps({"models": [native_model]}).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return
            stats["ics_paths"].append(self.path)
            if self.path == "/err500.ics":
                self.send_response(500)
                self.end_headers()
                return
            body = (
                "BEGIN:VCALENDAR\r\nVERSION:2.0\r\nBEGIN:VEVENT\r\n"
                f"UID:multi-{len(stats['ics_paths'])}\r\nSUMMARY:Event {self.path}\r\n"
                "DTSTART:20270105T090000Z\r\nDTEND:20270105T100000Z\r\n"
                "END:VEVENT\r\nEND:VCALENDAR\r\n"
            ).encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/calendar; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def do_POST(self) -> None:
            length = int(self.headers.get("Content-Length", "0"))
            raw = self.rfile.read(length).decode("utf-8", "replace")
            if self.path == "/google-routes":
                stats["route_keys"].append(self.headers.get("X-Goog-Api-Key", ""))
                body = json.dumps({
                    "routes": [{
                        "duration": "300s",
                        "distanceMeters": 1500,
                        "description": f"MultiRoute #{len(stats['route_keys'])}",
                        "polyline": {"encodedPolyline": "_p~iF~ps|U_ulLnnqC"},
                    }]
                }).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(body)))
                self.end_headers()
                self.wfile.write(body)
                return

            if self.path == "/v1/chat/completions":
                stats["auths"].append(self.headers.get("Authorization", ""))
                doc = json.loads(raw)
                model_name = doc.get("model", "")
                if model_name == "remote-tool-m":
                    stats["remote_tool_calls"] += 1
                    if stats["remote_tool_calls"] == 1:
                        sse = (
                            'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_r1","type":"function",'
                            '"function":{"name":"get_shell_actions","arguments":"{\\"query\\":\\"theme\\"}"}}]},'
                            '"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
                        ).encode("utf-8")
                    else:
                        sse = b'data: {"choices":[{"delta":{"content":"remote-cont-ok"}}]}\n\ndata: [DONE]\n\n'
                elif model_name == "local-tool-m":
                    stats["local_tool_calls"] += 1
                    if stats["local_tool_calls"] == 1:
                        sse = (
                            'data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_l1","type":"function",'
                            '"function":{"name":"get_shell_actions","arguments":"{\\"query\\":\\"theme\\"}"}}]},'
                            '"finish_reason":"tool_calls"}]}\n\ndata: [DONE]\n\n'
                        ).encode("utf-8")
                    else:
                        sse = b'data: {"choices":[{"delta":{"content":"local-cont-ok"}}]}\n\ndata: [DONE]\n\n'
                elif model_name == "big-m":
                    stats["big_body_len"] = len(raw)
                    sse = b'data: {"choices":[{"delta":{"content":"big-payload-ok"}}]}\n\ndata: [DONE]\n\n'
                else:
                    sse = b'data: {"choices":[{"delta":{"content":"other"}}]}\n\ndata: [DONE]\n\n'
                self.send_response(200)
                self.send_header("Content-Type", "text/event-stream")
                self.send_header("Content-Length", str(len(sse)))
                self.end_headers()
                self.wfile.write(sse)
                return

            self.send_response(404)
            self.end_headers()

        def log_message(self, fmt: str, *args) -> None:
            return

    srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), MultiHandler)
    port = srv.server_address[1]
    base = f"http://127.0.0.1:{port}"
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    try:
        expected_fp = local.verify("lmstudio", base + "/v1/chat/completions", "local-tool-m")["fingerprint"]
        with tempfile.TemporaryDirectory(prefix="alis-qt68-cont-") as td:
            folder = Path(td)
            for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
                (folder / entry).symlink_to(ROOT / entry)
            _seed_test_config(folder)

            (folder / "shell.qml").write_text(
                f'''
import QtQuick
import Quickshell
import qs
import qs.modules.common
import qs.services
import qs.services.ai
import qs.services.deferred

Scope {{
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    property bool started: false
    property int aiStage: 0
    property bool aiDone: false
    property bool icsDone: false
    property int routesDone: 0
    property string failure: ""

    function fail(msg) {{
        if (!failure) failure = msg
        console.error("CONT_E2E_FAIL:", msg)
        Qt.quit()
    }}

    function maybeFinish() {{
        if (aiDone && icsDone && routesDone === 3) {{
            console.info("CONT_E2E_PASS")
            Qt.quit()
        }}
    }}

    Connections {{
        target: Ai
        function onResponseFinished() {{
            const ids = Ai.messageIDs || []
            const last = ids.length > 0 ? Ai.messageByID[ids[ids.length - 1]] : null
            const content = String(last?.content || "")
            if (root.aiStage === 1) {{
                if (!content.includes("remote-cont-ok")) {{ root.fail("Stage 1 remote continuation failed: " + content); return }}
                root.aiStage = 2
                Ai.clearMessages()
                Ai.currentModelId = "local-tool"
                Ai.sendUserMessage("run local tool")
            }} else if (root.aiStage === 2) {{
                if (!content.includes("local-cont-ok")) {{ root.fail("Stage 2 local continuation failed: " + content); return }}
                root.aiStage = 3
                Ai.clearMessages()
                Ai.currentModelId = "big-remote"
                Ai.sendUserMessage("B".repeat(220000))
            }} else if (root.aiStage === 3) {{
                if (!content.includes("big-payload-ok")) {{ root.fail("Stage 3 big payload failed: " + content); return }}
                root.aiDone = true
                root.maybeFinish()
            }}
        }}
    }}

    Connections {{
        target: CalendarSync
        function onFetchFinished(success) {{
            // Ignore an intermediate abort if CalendarSync re-queues a refresh
            if (CalendarSync._sourcesRefreshPending)
                return
            // Expect 2 events from the 2 valid sources despite invalid + 500 sources in the list
            if ((CalendarSync.events || []).length !== 2) {{
                root.fail("Expected 2 ICS events, got " + (CalendarSync.events || []).length + " enabled=" + CalendarSync.enabled + " statuses=" + JSON.stringify(CalendarSync.sourceStatuses))
                return
            }}
            root.icsDone = true
            root.maybeFinish()
        }}
    }}

    Connections {{
        target: MapRouteService
        function onRouteUpdated(k, r) {{
            if (!r || r.ok !== true || r.provider !== "google") {{
                root.fail("MapRoute failed: " + JSON.stringify(r))
                return
            }}
            root.routesDone++
            // Trigger a 3rd route directly from inside onRouteUpdated to verify zero signal-order race!
            if (root.routesDone === 2) {{
                MapRouteService.requestRoute("10.7990,106.7150", "car", "", true)
            }}
            root.maybeFinish()
        }}
    }}

    function runCases() {{
        if (root.started || !Config.ready) return
        root.started = true
        Config.blockWrites = true
        KeyringStorage.loaded = true
            KeyringStorage.keyringData = {{ apiKeys: {{ cont_key: {json.dumps(ai_secret)} }} }}
            Ai._initialized = true
            Config.options.ai.tool = "functions"

            const mRemote = Ai.aiModelComponent.createObject(root, {{
                name: "RemoteTool", model: "remote-tool-m",
                endpoint: "{base}/v1/chat/completions",
                api_format: "openai", auth_scheme: "strategy",
                requires_key: true, key_id: "cont_key", local: true
            }})
            const mLocal = Ai.aiModelComponent.createObject(root, {{
                name: "LocalTool", model: "local-tool-m",
                endpoint: "{base}/v1/chat/completions",
                api_format: "openai", provider_id: "lmstudio",
                requires_key: true, key_id: "cont_key", local: true,
                local_fingerprint: {json.dumps(expected_fp)}
            }})
            const mBig = Ai.aiModelComponent.createObject(root, {{
                name: "BigRemote", model: "big-m",
                endpoint: "{base}/v1/chat/completions",
                api_format: "openai", auth_scheme: "bearer",
                requires_key: true, key_id: "cont_key", local: true
            }})
            Ai.models = Object.assign({{}}, Ai.models, {{
                "remote-tool": mRemote,
                "local-tool": mLocal,
                "big-remote": mBig
            }})

            root.aiStage = 1
            Ai.currentModelId = "remote-tool"
            Ai.sendUserMessage("run remote tool")

            Config.options.calendar.externalSync.enable = true
            Config.options.calendar.externalSync.sources = [
                {{ id: "bad", name: "Bad", url: "file:///etc/passwd", color: "#000000", enabled: true }},
                {{ id: "g1", name: "G1", url: "{base}/ics-one.ics", color: "#111111", enabled: true }},
                {{ id: "e500", name: "E500", url: "{base}/err500.ics", color: "#222222", enabled: true }},
                {{ id: "g2", name: "G2", url: "{base}/ics-two.ics", color: "#333333", enabled: true }}
            ]
            CalendarSync.fetchAll()

            Config.options.calendar.map.provider = "google"
            Config.options.calendar.map.googleApiKey = {json.dumps(map_secret)}
            Config.options.calendar.map.originLat = 10.7769
            Config.options.calendar.map.originLon = 106.7009
            MapRouteService.requestRoute("10.7820,106.7050", "car", "", true)
            MapRouteService.requestRoute("10.7900,106.7100", "car", "", true)
    }}

    Connections {{
        target: Config
        function onReadyChanged() {{ root.runCases() }}
    }}

    Timer {{
        interval: 200
        running: true
        repeat: false
        onTriggered: root.runCases()
    }}

    Timer {{
        interval: 30000
        running: true
        repeat: false
        onTriggered: root.fail("Timed out: aiStage=" + root.aiStage + " aiDone=" + root.aiDone + " ics=" + root.icsDone + " routes=" + root.routesDone)
    }}
}}
''',
                encoding="utf-8",
            )

            env = dict(os.environ)
            env.pop("WAYLAND_DISPLAY", None)
            env.pop("DISPLAY", None)
            env.pop("ALIS_GOOGLE_ROUTES_API_KEY", None)
            env.pop("API_KEY", None)
            env["QT_QPA_PLATFORM"] = "offscreen"
            env["QT_QUICK_BACKEND"] = "software"
            env["XDG_CONFIG_HOME"] = str(folder / "cfg")
            env["XDG_STATE_HOME"] = str(folder / "state")
            env["XDG_CACHE_HOME"] = str(folder / "cache")
            env["ALIS_GOOGLE_ROUTES_URL"] = f"{base}/google-routes"
            env["ALIS_OSRM_URL"] = f"{base}/unreachable-osrm"

            res = subprocess.run([qs_bin, "-p", str(folder)], env=env, capture_output=True, text=True, timeout=40)
            combined = res.stdout + "\n" + res.stderr
            assert res.returncode == 0 and "CONT_E2E_PASS" in combined and "CONT_E2E_FAIL" not in combined, combined
            assert "Cannot assign QJSValue to QVariantHash" not in combined, combined
            assert stats["remote_tool_calls"] == 2, stats
            assert stats["local_tool_calls"] == 2, stats
            assert stats["big_body_len"] > 220000, stats
            assert stats["ics_paths"] == ["/ics-one.ics", "/err500.ics", "/ics-two.ics"], stats
            assert stats["route_keys"] == [map_secret] * 3, stats
            assert stats["auths"] == [f"Bearer {ai_secret}"] * 5, stats
    finally:
        srv.shutdown()
        srv.server_close()

    print("PASS: Ai tool-call continuations (remote + local), 220 KiB payload, multi-source ICS & 3-route queue E2E")


if __name__ == "__main__":
    test_static_zero_process_environment_and_no_argv_secrets()
    test_map_route_worker_stdin_secret()
    test_calendar_sync_stdin_helpers()
    test_ai_local_provider_stdin_envelope()
    test_ai_remote_curl_stdin_and_qml_runtime()
    test_gemini_resumable_upload_stdin_secret()
    test_live_qml_process_e2e()
    test_ai_requester_continuation_large_payload_and_multi_queues()
    print("ALL QT68 PROCESS STDIN SECRET TESTS PASSED")
