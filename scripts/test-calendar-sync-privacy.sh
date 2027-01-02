#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
service="$repo_root/services/CalendarSync.qml"

fail() {
    printf 'calendar privacy guard failed: %s\n' "$1" >&2
    exit 1
}

# grep evaluates one input line at a time, so `.*` cannot cross a newline. Do
# not use a `[^\n]` ERE class here: POSIX grep does not interpret `\n` there as
# a newline escape, which can turn the privacy check into a false negative.
if grep -Eq '_log\(.*source\.url' "$service"; then
    fail 'calendar subscription URL is written to debug logs'
fi

grep -Fq -- '_log("Fetching source:", source.name, "(URL redacted)")' "$service" \
    || fail 'fetch log must explicitly redact the calendar URL'

if grep -Eq 'fetchProc\.command.*source\.url' "$service"; then
    fail 'subscription URL must not be placed directly in fetchProc.command argv'
fi

if grep -Eq '(\.environment\s*=|^\s*environment\s*:)' "$service"; then
    fail 'CalendarSync.qml must never assign Process.environment (Qt 6.8 incompatible)'
fi

grep -Fq -- 'fetchProc.write(`url = "${url}"\n`)' "$service" \
    || fail 'subscription URL must be written directly to curl -K - over stdin'

grep -Fq -- '"--proto", "=http,https", "--proto-redir", "=http,https"' "$service" \
    || fail 'curl fetch must restrict protocols and redirects to http/https'

grep -Fq -- '"-K", "-"' "$service" \
    || fail 'curl fetch must read URL via stdin config (-K -)'

grep -Fq -- 'chmod 700' "$service" \
    || fail 'CalendarSync.qml must harden directory permissions to 0700'

grep -Fq -- 'chmod 600' "$service" \
    || fail 'CalendarSync.qml must harden config/cache permissions to 0600'

# Functional + /proc/<pid>/cmdline loopback verification using the exact shell snippet
python3 - <<'PY'
import http.server
import os
import pathlib
import subprocess
import threading

SECRET_TOKEN = "private-secret-token-check-12345"
SAMPLE_ICS = (
    "BEGIN:VCALENDAR\r\n"
    "VERSION:2.0\r\n"
    "BEGIN:VEVENT\r\n"
    "UID:privacy-test-1\r\n"
    "SUMMARY:Loopback Privacy Check\r\n"
    "DTSTART:20261217T100000Z\r\n"
    "DTEND:20261217T110000Z\r\n"
    "END:VEVENT\r\n"
    "END:VCALENDAR\r\n"
).encode("utf-8")

proc_ref = {}
observed = {"cmdline_leaks": [], "path_ok": False}

class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        observed["path_ok"] = self.path == f"/{SECRET_TOKEN}/basic.ics"
        p = proc_ref.get("proc")
        if p is not None:
            try:
                raw_cmd = pathlib.Path(f"/proc/{p.pid}/cmdline").read_bytes().decode("utf-8", "replace")
                if SECRET_TOKEN in raw_cmd:
                    observed["cmdline_leaks"].append(raw_cmd)
            except OSError:
                pass
        self.send_response(200)
        self.send_header("Content-Type", "text/calendar; charset=utf-8")
        self.send_header("Content-Length", str(len(SAMPLE_ICS)))
        self.end_headers()
        self.wfile.write(SAMPLE_ICS)
    def log_message(self, format, *args):
        return

srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
port = srv.server_address[1]
t = threading.Thread(target=srv.serve_forever, daemon=True)
t.start()

try:
    test_url = f"http://127.0.0.1:{port}/{SECRET_TOKEN}/basic.ics"
    proc = subprocess.Popen(
        [
            "/usr/bin/curl", "-sL", "--max-time", "30", "--compressed",
            "--proto", "=http,https", "--proto-redir", "=http,https",
            "-H", "Accept: text/calendar", "-K", "-",
        ],
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
    )
    proc_ref["proc"] = proc
    out, err = proc.communicate(input=f'url = "{test_url}"\n'.encode("utf-8"), timeout=15)
    assert proc.returncode == 0, f"curl failed rc={proc.returncode} err={err!r}"
    text = out.decode("utf-8", "replace")
    assert "BEGIN:VCALENDAR" in text and "Loopback Privacy Check" in text, f"unexpected body: {text!r}"
    assert observed["path_ok"], "server did not receive expected secret iCal path"
    assert not observed["cmdline_leaks"], f"token leaked to /proc/<pid>/cmdline: {observed['cmdline_leaks']}"
finally:
    srv.shutdown()
    srv.server_close()
PY

printf 'calendar sync privacy guards: ok\n'
