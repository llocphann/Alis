#!/usr/bin/env python3
"""Inject or remove Alis Material You CSS in a running LM Studio Electron instance via CDP.

Usage:
  lm-studio-css-inject.py <css-file> [--port 9224] [--mode auto|dark|light]
  lm-studio-css-inject.py --remove [--port 9224]
Exit 0 if at least one renderer page was updated, 1 otherwise.
"""
from __future__ import annotations

import argparse
import asyncio
import base64
import hashlib
import json
import os
import socket
import struct
import sys
import time
import urllib.parse
import urllib.request

DEFAULT_PORT = 9224
STYLE_ID = "alis-lm-studio-theme"
HOOK_FLAG = "__alisLmThemeHookInstalled"


def _build_eval_js(css: str, mode: str, remove: bool) -> str:
    if remove:
        return (
            "(function(){"
            f"var e=document.getElementById('{STYLE_ID}');"
            "if(e)e.remove();"
            "try{delete window.__alisLmApplyTheme;}catch(_){window.__alisLmApplyTheme=null;}"
            "if(document.documentElement)document.documentElement.style.removeProperty('color-scheme');"
            "if(document.body)document.body.removeAttribute('data-alis-theme-mode');"
            "return true;"
            "})()"
        )
    css_json = json.dumps(css)
    mode_json = json.dumps(mode)
    return (
        "(function(){"
        f"var styleId={json.dumps(STYLE_ID)};"
        f"var css={css_json};"
        f"var mode={mode_json};"
        "function applyAlisTheme(){"
        "  var s=document.getElementById(styleId);"
        "  if(!s){s=document.createElement('style');s.id=styleId;}"
        "  if(s.textContent!==css)s.textContent=css;"
        "  var parent=document.head||document.documentElement;"
        "  if(parent&&s.parentNode!==parent)parent.appendChild(s);"
        "  if(mode==='dark'||mode==='light'){"
        "    if(document.documentElement)document.documentElement.style.colorScheme=mode;"
        "    if(document.body){"
        "      document.body.classList.toggle('dark',mode==='dark');"
        "      document.body.setAttribute('data-alis-theme-mode',mode);"
        "    }"
        "  }"
        "  return !!parent;"
        "}"
        "window.__alisLmApplyTheme=applyAlisTheme;"
        "if(!window."
        + HOOK_FLAG
        + "){"
        "  window."
        + HOOK_FLAG
        + "=true;"
        "  window.addEventListener('lm:theme:applied',function(){"
        "    if(typeof window.__alisLmApplyTheme==='function'){"
        "      requestAnimationFrame(window.__alisLmApplyTheme);"
        "    }"
        "  });"
        "}"
        "return applyAlisTheme();"
        "})()"
    )


def _recv_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("unexpected EOF from WebSocket")
        buf.extend(chunk)
    return bytes(buf)


def _is_loopback_ws(ws_url: str) -> bool:
    try:
        parsed = urllib.parse.urlparse(ws_url)
    except ValueError:
        return False
    return parsed.scheme == "ws" and (parsed.hostname or "").lower() in ("127.0.0.1", "localhost", "::1")


def _ws_eval_stdlib(ws_url: str, js: str) -> bool:
    """Minimal RFC 6455 loopback CDP Runtime.evaluate helper (no external deps)."""
    if not _is_loopback_ws(ws_url):
        return False
    parsed = urllib.parse.urlparse(ws_url)
    host = parsed.hostname or "127.0.0.1"
    port = parsed.port or 80
    path = parsed.path or "/"
    if parsed.query:
        path = f"{path}?{parsed.query}"

    with socket.create_connection((host, port), timeout=2.5) as sock:
        sock.settimeout(3.0)
        key = base64.b64encode(os.urandom(16)).decode("ascii")
        req = (
            f"GET {path} HTTP/1.1\r\n"
            f"Host: {host}:{port}\r\n"
            "Upgrade: websocket\r\n"
            "Connection: Upgrade\r\n"
            f"Sec-WebSocket-Key: {key}\r\n"
            "Sec-WebSocket-Version: 13\r\n\r\n"
        )
        sock.sendall(req.encode("ascii"))
        resp_hdr = bytearray()
        while b"\r\n\r\n" not in resp_hdr:
            chunk = sock.recv(4096)
            if not chunk:
                return False
            resp_hdr.extend(chunk)
            if len(resp_hdr) > 65536:
                return False
        head_end = resp_hdr.index(b"\r\n\r\n") + 4
        hdr_text = resp_hdr[:head_end].decode("latin1", errors="ignore")
        if "101" not in hdr_text.splitlines()[0]:
            return False
        accept_expected = base64.b64encode(
            hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode("ascii")).digest()
        ).decode("ascii")
        if accept_expected not in hdr_text:
            return False

        payload = json.dumps(
            {
                "id": 1,
                "method": "Runtime.evaluate",
                "params": {"expression": js, "returnByValue": True},
            }
        ).encode("utf-8")
        mask = os.urandom(4)
        masked = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
        plen = len(payload)
        if plen < 126:
            header = struct.pack("!BB", 0x81, 0x80 | plen)
        elif plen < 65536:
            header = struct.pack("!BBH", 0x81, 0x80 | 126, plen)
        else:
            header = struct.pack("!BBQ", 0x81, 0x80 | 127, plen)
        sock.sendall(header + mask + masked)

        extra = bytes(resp_hdr[head_end:])

        def read_bytes(n: int) -> bytes:
            nonlocal extra
            if len(extra) >= n:
                out = extra[:n]
                extra = extra[n:]
                return out
            need = n - len(extra)
            out = extra + _recv_exact(sock, need)
            extra = b""
            return out

        def send_masked_frame(opcode_byte: int, data: bytes) -> None:
            m = os.urandom(4)
            mdata = bytes(b ^ m[i % 4] for i, b in enumerate(data))
            dlen = len(data)
            if dlen < 126:
                hdr = struct.pack("!BB", opcode_byte, 0x80 | dlen)
            elif dlen < 65536:
                hdr = struct.pack("!BBH", opcode_byte, 0x80 | 126, dlen)
            else:
                hdr = struct.pack("!BBQ", opcode_byte, 0x80 | 127, dlen)
            sock.sendall(hdr + m + mdata)

        frag_buf = bytearray()
        frag_opcode = 0
        for _ in range(64):
            b1, b2 = struct.unpack("!BB", read_bytes(2))
            fin = bool(b1 & 0x80)
            opcode = b1 & 0x0F
            rlen = b2 & 0x7F
            if rlen == 126:
                rlen = struct.unpack("!H", read_bytes(2))[0]
            elif rlen == 127:
                rlen = struct.unpack("!Q", read_bytes(8))[0]
            if b2 & 0x80:
                rmask = read_bytes(4)
                body = bytes(b ^ rmask[i % 4] for i, b in enumerate(read_bytes(rlen)))
            else:
                body = read_bytes(rlen)
            if opcode == 0x8:
                return False
            if opcode == 0x9:
                # RFC 6455 Ping -> reply with Pong echoing payload
                send_masked_frame(0x8A, body[:125])
                continue
            if opcode == 0xA:
                # Unsolicited Pong -> ignore
                continue
            if opcode in (0x1, 0x2):
                if fin:
                    msg_bytes = body
                else:
                    frag_opcode = opcode
                    frag_buf = bytearray(body)
                    continue
            elif opcode == 0x0:
                if not frag_opcode:
                    continue
                frag_buf.extend(body)
                if not fin:
                    continue
                msg_bytes = bytes(frag_buf)
                frag_buf.clear()
                frag_opcode = 0
            else:
                continue
            try:
                msg = json.loads(msg_bytes.decode("utf-8", errors="ignore"))
            except ValueError:
                continue
            if isinstance(msg, dict) and msg.get("id") == 1:
                return bool(msg.get("result", {}).get("result", {}).get("value", False))
        return False


async def _inject_into_page(ws_url: str, js: str) -> bool:
    if not _is_loopback_ws(ws_url):
        return False
    try:
        import websockets  # type: ignore
    except ImportError:
        try:
            return await asyncio.to_thread(_ws_eval_stdlib, ws_url, js)
        except Exception:
            return False
    try:
        async with websockets.connect(ws_url, max_size=2**22, open_timeout=2) as ws:
            await ws.send(
                json.dumps(
                    {
                        "id": 1,
                        "method": "Runtime.evaluate",
                        "params": {"expression": js, "returnByValue": True},
                    }
                )
            )
            deadline = time.monotonic() + 3.0
            for _ in range(64):
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    return False
                raw = await asyncio.wait_for(ws.recv(), timeout=remaining)
                try:
                    resp = json.loads(raw)
                except ValueError:
                    continue
                if isinstance(resp, dict) and resp.get("id") == 1:
                    return bool(resp.get("result", {}).get("result", {}).get("value", False))
            return False
    except Exception:
        return False


def _is_lmstudio_target(page: dict) -> bool:
    ws_url = str(page.get("webSocketDebuggerUrl") or "")
    if not ws_url:
        return False
    ptype = str(page.get("type") or "")
    url = str(page.get("url") or "").lower()
    if ptype != "page" or url.startswith("devtools://") or url.startswith("chrome-extension://"):
        return False
    return True


async def run_inject(
    css_file: str | None,
    port: int,
    mode: str,
    remove: bool,
    wait_seconds: float = 0.0,
    settle_reinject: float = 0.0,
) -> int:
    css = ""
    if not remove:
        if not css_file:
            return 1
        try:
            with open(css_file, encoding="utf-8") as fh:
                css = fh.read()
        except OSError as exc:
            print(f"Cannot read CSS file: {exc}", file=sys.stderr)
            return 1

    js = _build_eval_js(css, mode, remove)

    async def _try_once() -> bool:
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/json", timeout=2) as resp:
                pages = json.loads(resp.read().decode("utf-8"))
        except Exception:
            return False
        if not isinstance(pages, list):
            return False
        targets = [p for p in pages if isinstance(p, dict) and _is_lmstudio_target(p)]
        if not targets:
            return False
        results = await asyncio.gather(*(_inject_into_page(p["webSocketDebuggerUrl"], js) for p in targets))
        return any(results)

    deadline = time.monotonic() + max(0.0, wait_seconds)
    while True:
        if await _try_once():
            if settle_reinject > 0.0:
                await asyncio.sleep(settle_reinject)
                await _try_once()
            return 0
        if time.monotonic() >= deadline:
            return 1
        await asyncio.sleep(0.3)


def main() -> int:
    parser = argparse.ArgumentParser(description="Inject or remove Alis theme CSS in LM Studio via CDP")
    parser.add_argument("css_file", nargs="?", help="Path to generated CSS file")
    parser.add_argument("--port", type=int, default=DEFAULT_PORT, help=f"CDP port (default: {DEFAULT_PORT})")
    parser.add_argument("--mode", choices=["auto", "dark", "light"], default="auto", help="Color scheme mode")
    parser.add_argument("--remove", action="store_true", help="Remove injected Alis theme from running pages")
    parser.add_argument("--wait-seconds", type=float, default=0.0, help="Poll up to N seconds for CDP endpoint readiness")
    parser.add_argument("--settle-reinject", type=float, default=0.0, help="Re-inject once after N seconds on first connect")
    args = parser.parse_args()
    if not args.remove and not args.css_file:
        parser.error("css_file is required unless --remove is passed")
    return asyncio.run(
        run_inject(
            args.css_file,
            args.port,
            args.mode,
            args.remove,
            wait_seconds=args.wait_seconds,
            settle_reinject=args.settle_reinject,
        )
    )


if __name__ == "__main__":
    sys.exit(main())
