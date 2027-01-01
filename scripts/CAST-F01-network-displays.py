#!/usr/bin/env python3
"""CAST-F01: GNOME Network Displays user-session D-Bus bridge.

Stdout: exactly one compact JSON response. No shell, sudo, NetworkManager,
firewall, PipeWire or portal configuration changes. Only explicit 'scan'
may launch the user-session GNOME Network Displays daemon if installed.
The system's screencast portal remains responsible for consent/source choice.
"""
import argparse
from collections import Counter
import hashlib
import ipaddress
import json
import os
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import time
from pathlib import Path

BUS = "org.gnome.NetworkDisplays.Manager"
OBJ = "/org/gnome/NetworkDisplays/Manager"
IFACE = BUS
NM_BUS = "org.freedesktop.NetworkManager"
NM_OBJECT = "/org/freedesktop/NetworkManager"
NM_P2P_IFACE = "org.freedesktop.NetworkManager.Device.WifiP2P"
NM_PEER_IFACE = "org.freedesktop.NetworkManager.WifiP2PPeer"
NM_DEVICE_PATH = re.compile(r"^/org/freedesktop/NetworkManager/Devices/[A-Za-z0-9_]+$")
NM_PEER_PATH = re.compile(r"^/org/freedesktop/NetworkManager/[A-Za-z0-9_/-]+$")
UNIT = re.compile(r"^gnome-network-displays-stream-[A-Za-z0-9_.:-]{1,128}\.service$")
IDENTITY = re.compile(r"^[A-Za-z0-9_.:-]{1,128}$")
PROTOCOLS = {0: "Unknown", 1: "Miracast P2P", 2: "Miracast MICE", 3: "Chromecast"}
STATES = {0: "disconnected", 0x50: "firewall", 0x100: "p2p",
          0x110: "socket", 0x120: "buffering",
          0x1000: "streaming", 0x10000: "error"}
VALID_ENCODERS = ("auto", "x264", "vaapi", "openh264")
ELF_MACHINE_BY_ARCH = {"x86_64": 62, "aarch64": 183, "riscv64": 243}
DAEMON_PATHS = ("/usr/bin/gnome-network-displays-daemon",
                "/usr/libexec/gnome-network-displays-daemon",
                "/usr/lib/gnome-network-displays/gnome-network-displays-daemon")


class CastError(Exception):
    pass


def run(args, timeout=5):
    try:
        p = subprocess.run(args, text=True, capture_output=True,
                           timeout=timeout, check=False)
    except (FileNotFoundError, OSError, subprocess.TimeoutExpired) as exc:
        raise CastError("Command unavailable or timed out: " + args[0]) from exc
    if p.returncode != 0:
        # Error messages can include identifiers and local network addresses.
        raise CastError(args[0] + " returned an error; check user journal")
    return p.stdout


def bus(*args):
    output = run(["busctl", "--user", "--auto-start=no",
                  "--json=short", *args], timeout=6)
    # A successful D-Bus method with no out args (StopStream) may print no
    # JSON. An empty successful reply is still a valid completion.
    return json.loads(output) if output.strip() else {"type": "", "data": []}


def typed(value, default=None):
    if isinstance(value, dict) and "type" in value and "data" in value:
        data = value["data"]
        # busctl may return a variant as a singleton array of another
        # typed value; unwrap only D-Bus variants, not ordinary arrays.
        if value["type"] == "v":
            if isinstance(data, list) and len(data) == 1:
                data = data[0]
            return typed(data, default)
        return data
    return value if value is not None else default


def dictionary(obj):
    """Parse busctl lossless JSON, including systemd #28711 flat dict arrays."""
    obj = typed(obj)
    if isinstance(obj, dict):
        return {str(k): typed(v) for k, v in obj.items()}
    if not isinstance(obj, list):
        return {}
    # get-property and call may wrap aa{sv} in different outer tuple
    # layers. Unwrap singleton arrays but never substitute an invented sink.
    while len(obj) == 1 and isinstance(obj[0], list):
        obj = obj[0]
    if len(obj) % 2 == 0 and all(isinstance(obj[i], str) for i in range(0, len(obj), 2)):
        return {obj[i]: typed(obj[i + 1]) for i in range(0, len(obj), 2)}
    if all(isinstance(x, list) and len(x) == 2 and isinstance(x[0], str) for x in obj):
        return {x[0]: typed(x[1]) for x in obj}
    return {}


def displays(payload):
    if payload.get("type") not in ("aa{sv}", "v", "(aa{sv})"):
        raise CastError("GNOME Network Displays returned an unexpected D-Bus type")
    items = typed(payload)
    if payload["type"] == "v":
        items = typed(items)
    if not isinstance(items, list):
        raise CastError("GNOME Network Displays returned an invalid display list")
    found = []
    seen = set()
    for entry in items[:80]:
        row = dictionary(entry)
        uid = str(row.get("uuid") or "")
        title = str(row.get("display-name") or "").strip()
        if not IDENTITY.fullmatch(uid) or not title or uid in seen:
            continue
        seen.add(uid)
        try:
            protocol, state = int(row.get("protocol", 0)), int(row.get("state", 0))
        except (ValueError, TypeError):
            protocol, state = 0, 0
        try:
            priority = int(row.get("priority", 0))
        except (ValueError, TypeError):
            priority = 0
        # GNOME Network Displays 0.99.0 shifted NdSinkProtocol enum values to
        # reserve 1/2 for dummy WFD/CC sinks (priority 0) while real sinks emit:
        #   NdWFDP2PSink  -> protocol 3, priority 100
        #   NdWFDMiceSink -> protocol 4, priority 200
        #   NdCCSink      -> protocol 5, priority 50
        if protocol == 3 and priority >= 50:
            protocol = 1
        elif protocol == 4:
            protocol = 2
        elif protocol == 5:
            protocol = 3
        found.append({"uuid": uid, "name": title[:140],
                      "protocol": PROTOCOLS.get(protocol, "Unknown"),
                      "protocolId": protocol,
                      "state": STATES.get(state, "unknown"),
                      "stateCode": state})
    return sorted(found, key=lambda row: (row["name"].lower(), row["uuid"]))


def system_bus(*args):
    """Read-only NetworkManager system D-Bus; never initiate a P2P search."""
    raw = run(["busctl", "--system", "--auto-start=no", "--json=short", *args],
              timeout=3)
    return json.loads(raw)


def object_paths(reply):
    """Extract D-Bus ao paths from the different busctl JSON tuple shapes."""
    if reply.get("type") != "ao":
        return []
    items = typed(reply)
    while isinstance(items, list) and len(items) == 1 and isinstance(items[0], list):
        items = items[0]
    return [p for p in items if isinstance(p, str) and p.startswith("/")] \
        if isinstance(items, list) else []


def p2p_signal_samples():
    """Current NetworkManager P2P peer strengths, never access-point strength.

    Fail closed on any missing/inaccessible system D-Bus API. Do not expose
    MAC addresses, peer object paths or local network information in JSON.
    """
    try:
        device_paths = object_paths(system_bus(
            "call", NM_BUS, NM_OBJECT, NM_BUS, "GetDevices"))
        samples = []
        seen_paths = set()
        for device in device_paths[:24]:
            if not NM_DEVICE_PATH.fullmatch(device):
                continue
            try:
                peers = object_paths(system_bus(
                    "get-property", NM_BUS, device, NM_P2P_IFACE, "Peers"))
            except (CastError, ValueError, TypeError):
                # Other devices (Ethernet, normal Wi-Fi) have no P2P interface.
                continue
            for peer in peers[:32]:
                if not NM_PEER_PATH.fullmatch(peer) or peer in seen_paths:
                    continue
                seen_paths.add(peer)
                try:
                    props = system_bus("call", NM_BUS, peer,
                                       "org.freedesktop.DBus.Properties",
                                       "GetAll", "s", NM_PEER_IFACE)
                    if props.get("type") != "a{sv}":
                        continue
                    row = dictionary(props.get("data"))
                    name = str(row.get("Name") or "").strip().casefold()
                    strength = row.get("Strength")
                    seen = row.get("LastSeen")
                    if not name or isinstance(strength, bool):
                        continue
                    pct = int(strength)
                    last_seen = int(seen)
                    if not (1 <= pct <= 100 and last_seen >= 0):
                        continue
                    # LastSeen is CLOCK_BOOTTIME seconds (not wall time).
                    now = time.clock_gettime(time.CLOCK_BOOTTIME)
                    if not (0 <= now - last_seen <= 180):
                        continue
                    samples.append((name, pct))
                except (CastError, ValueError, TypeError, AttributeError):
                    continue
        return samples
    except (CastError, ValueError, TypeError, AttributeError):
        return []


def add_receiver_signal_strength(receivers, samples):
    """Only annotate an exact, unique, fresh Miracast P2P peer name match.

    The GNOME receiver UUID is randomly generated, NOT the P2P peer MAC.
    Do not assign AP/router strength to Chromecast or Miracast MICE.
    """
    wanted = Counter(str(item.get("name") or "").strip().casefold()
                     for item in receivers if item.get("protocolId") == 1)
    candidates = {}
    for peer_name, strength in samples:
        name = str(peer_name or "").strip().casefold()
        if name and isinstance(strength, int) and not isinstance(strength, bool) \
                and 1 <= strength <= 100:
            candidates.setdefault(name, []).append(strength)
    for item in receivers:
        if item.get("protocolId") != 1:
            continue
        name = str(item.get("name") or "").strip().casefold()
        strengths = candidates.get(name, [])
        if wanted[name] != 1 or len(strengths) != 1:
            continue
        value = strengths[0]
        item["signalStrength"] = value
        item["signalQuality"] = ("Strong" if value >= 75 else
                                 "Good" if value >= 50 else
                                 "Fair" if value >= 30 else "Weak")
    return receivers


def cast_mdns_records(raw):
    """Parse resolved Avahi _googlecast._tcp service records.

    Each '=;' row contains an advertised service instance, IP, port and
    TXT records. Never guess a receiver address from an unrelated host.
    """
    records = []
    for line in str(raw or "").splitlines()[:160]:
        fields = line.split(";", 9)
        if len(fields) != 10 or fields[0] != "=":
            continue
        marker, interface, family, instance, service, domain, host, addr, port, txt = fields
        if service != "_googlecast._tcp" or family != "IPv4":
            continue
        if domain.rstrip(".") != "local":
            continue
        try:
            address = ipaddress.ip_address(addr)
            # Do not connect to DNS-controlled public, loopback or multicast
            # IPs. TV probing is allowed on RFC1918 local networks only.
            if not isinstance(address, ipaddress.IPv4Address) or not any(
                address in n for n in (
                    ipaddress.IPv4Network("10.0.0.0/8"),
                    ipaddress.IPv4Network("172.16.0.0/12"),
                    ipaddress.IPv4Network("192.168.0.0/16"),
                )
            ):
                continue
            portnum = int(port)
            # Limit to advertised Cast control-service ports, not arbitrary
            # ports a compromised local mDNS advertiser might request.
            if portnum not in (8008, 8009, 8010):
                continue
        except (ValueError, TypeError):
            continue
        # Avahi encodes TXT strings as quoted values (including escaped
        # bytes). Only accept simple, non-escaped, unambiguous friendly names.
        matches = re.findall(r'"fn=([^"\\]{1,140})"', txt)
        friendly = matches[0].strip() if len(matches) == 1 else ""
        if not friendly:
            # GNOME uses service instance when the TXT fn is absent.
            if '"fn=' in txt:
                continue
            if not re.fullmatch(r"[\w .():-]{1,140}", instance, re.UNICODE):
                continue
            friendly = instance.strip()
        if friendly:
            records.append((friendly.casefold(), str(address), portnum))
    # Dual-interface duplicate advertisements must not inflate the count;
    # distinct advertised endpoints with the same name remain ambiguous.
    return list(dict.fromkeys(records))


def cast_mdns_samples():
    """Read only advertised Cast mDNS records; do not scan network ranges.

    Optional Arch dependency: avahi-utils and running Avahi resolver. A
    missing CLI/service returns [] and never affects existing Cast discovery.
    """
    if not shutil.which("avahi-browse"):
        return []
    try:
        output = run(["avahi-browse", "-rtpk", "_googlecast._tcp"], timeout=4)
    except CastError:
        return []
    return cast_mdns_records(output[:65536])


def cast_tcp_probe(address, port, connect=socket.create_connection):
    """Single bounded Cast-service TCP handshake; no application payload.

    This measures only approximate endpoint reachability/response latency.
    It is NOT RSSI, bandwidth, streaming quality or a distance estimate.
    """
    try:
        started = time.monotonic()
        sock = connect((address, port), timeout=0.65)
        elapsed_ms = round((time.monotonic() - started) * 1000)
        sock.close()
        return max(1, elapsed_ms)
    except (OSError, TimeoutError, ValueError):
        return None


def add_chromecast_connection_quality(receivers, mdns, probe=None):
    """Measure only a uniquely identified Chromecast endpoint by mDNS name.

    No use of GNOME UUID as an IP address or of the laptop router's RSSI.
    """
    if probe is None:
        probe = cast_tcp_probe
    receiver_names = Counter(
        str(d.get("name") or "").strip().casefold()
        for d in receivers if d.get("protocolId") == 3
    )
    endpoints = {}
    for name, address, port in mdns:
        endpoints.setdefault(name, set()).add((address, port))
    # Budget: at most four distinct Cast receiver probes per explicit scan.
    attempts = 0
    for item in receivers:
        if item.get("protocolId") != 3 or attempts >= 4:
            continue
        name = str(item.get("name") or "").strip().casefold()
        options = endpoints.get(name, set())
        if not name or receiver_names[name] != 1 or len(options) != 1:
            continue
        address, port = next(iter(options))
        attempts += 1
        latency = probe(address, port)
        if isinstance(latency, bool) or not isinstance(latency, (int, float)):
            continue
        if not (1 <= latency <= 2000):
            continue
        item["connectionLatencyMs"] = round(latency)
        # LAN TCP connect thresholds are deliberately descriptive rather
        # than declaring TV throughput or signal strength.
        item["connectionQuality"] = (
            "Responsive" if latency <= 30 else
            "Moderate" if latency <= 100 else "Slow"
        )
    return receivers


def name_owned():
    try:
        out = run(["busctl", "--user", "--no-pager", "--no-legend",
                   "list", "--acquired"], timeout=4)
        return any(line.split()[0] == BUS for line in out.splitlines() if line.strip())
    except CastError:
        return False


def daemon_executable():
    for name in ("gnome-network-displays-daemon",):
        p = shutil.which(name)
        if p:
            return p
    return next((p for p in DAEMON_PATHS if Path(p).is_file()), "")


def shim_library_path():
    return Path.home() / ".local/lib/alis/libalis_nd_screencast_fix.so"


def repo_shim_path():
    return Path(__file__).resolve().parent.parent / "native/nd-screencast-fix/libalis_nd_screencast_fix.so"


def dropin_config_path():
    return (Path.home()
            / ".config/systemd/user/gnome-network-displays-stream-.service.d/alis-screencast.conf")


def portal_config_path():
    xdg = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg) if xdg else (Path.home() / ".config")
    return base / "xdg-desktop-portal/niri-portals.conf"


def _normalize_encoder(value):
    text = str(value or "").strip().lower()
    return text if text in VALID_ENCODERS else "auto"


def configured_encoder(override=""):
    if override and str(override).strip().lower() in VALID_ENCODERS:
        return str(override).strip().lower()
    xdg = os.environ.get("XDG_CONFIG_HOME")
    base = Path(xdg) if xdg else (Path.home() / ".config")
    for rel in ("alis/config.json", "illogical-impulse/config.json"):
        cfg_path = base / rel
        if not cfg_path.is_file():
            continue
        try:
            data = json.loads(cfg_path.read_text(encoding="utf-8"))
            val = (data.get("display") or {}).get("wireless", {}).get("preferredEncoder")
            if isinstance(val, str) and val.strip().lower() in VALID_ENCODERS:
                return val.strip().lower()
        except (OSError, ValueError, AttributeError):
            continue
    return "auto"


def _file_sha256(path):
    try:
        h = hashlib.sha256()
        with Path(path).open("rb") as fh:
            for chunk in iter(lambda: fh.read(65536), b""):
                h.update(chunk)
        return h.hexdigest()
    except OSError:
        return ""


def elf_matches_host(path):
    """Verify the prebuilt shim is an ELF shared object matching this CPU arch."""
    try:
        header = Path(path).read_bytes()[:20]
    except OSError:
        return False
    if len(header) < 20 or header[:4] != b"\x7fELF":
        return False
    expected = ELF_MACHINE_BY_ARCH.get(os.uname().machine)
    if expected is None:
        return False
    endian = "<" if header[5] == 1 else ">"
    e_machine = struct.unpack(endian + "H", header[18:20])[0]
    return e_machine == expected


def shim_is_synced():
    src = repo_shim_path()
    dst = shim_library_path()
    if not dst.is_file():
        return False
    if src.is_file() and elf_matches_host(src):
        return _file_sha256(src) == _file_sha256(dst)
    return True


def ensure_shim_installed():
    """Atomically install/refresh the user-space screencast preload shim."""
    dst = shim_library_path()
    src = repo_shim_path()
    if not src.is_file() or not elf_matches_host(src):
        return False
    if dst.is_file() and _file_sha256(src) == _file_sha256(dst):
        return False
    try:
        dst.parent.mkdir(parents=True, exist_ok=True)
        fd, tmp_name = tempfile.mkstemp(prefix=".libalis_nd_", dir=str(dst.parent))
        tmp_path = Path(tmp_name)
        try:
            with os.fdopen(fd, "wb") as out_fh:
                out_fh.write(src.read_bytes())
            os.chmod(tmp_path, 0o755)
            os.replace(tmp_path, dst)
        except OSError:
            tmp_path.unlink(missing_ok=True)
            return False
        return True
    except OSError:
        return False


def expected_dropin_content(shim, encoder="auto"):
    enc = _normalize_encoder(encoder)
    lines = ["[Service]", f'Environment="LD_PRELOAD={shim}"']
    if enc != "auto":
        lines.append(f'Environment="ALIS_ND_ENCODER={enc}"')
    return "\n".join(lines) + "\n"


def sync_stream_dropin(shim, encoder=None):
    if not shim.is_file():
        return False
    try:
        dropin = dropin_config_path()
        enc = configured_encoder(encoder) if encoder is not None else configured_encoder()
        expected = expected_dropin_content(shim, enc)
        current = dropin.read_text(encoding="utf-8") if dropin.is_file() else ""
        if current == expected:
            return False
        dropin.parent.mkdir(parents=True, exist_ok=True)
        dropin.write_text(expected, encoding="utf-8")
        subprocess.run(["systemctl", "--user", "daemon-reload"],
                       capture_output=True, text=True, timeout=3, check=False)
        return True
    except (OSError, subprocess.SubprocessError, ValueError):
        return False


def active_stream_units():
    """List currently active/activating upstream stream units for seamless reattach."""
    try:
        p = subprocess.run(
            ["systemctl", "--user", "list-units", "--plain", "--no-legend",
             "--state=active,activating", "gnome-network-displays-stream-*.service"],
            capture_output=True, text=True, timeout=3, check=False)
        if p.returncode != 0:
            return []
        units = []
        for line in p.stdout.splitlines():
            parts = line.split()
            if parts and valid_unit(parts[0]):
                units.append(parts[0])
        return units
    except (OSError, subprocess.SubprocessError, ValueError):
        return []


def unit_to_uuid(unit):
    if not valid_unit(unit):
        return ""
    uid = unit.removeprefix("gnome-network-displays-stream-").removesuffix(".service")
    return uid if IDENTITY.fullmatch(uid) else ""


def refresh_stale_daemon(shim):
    if not shim.is_file():
        return False
    uid = os.getuid()
    shim_str = str(shim)
    stale_pids = []
    try:
        proc_entries = list(Path("/proc").iterdir())
    except OSError:
        return False
    for entry in proc_entries:
        if not entry.name.isdigit():
            continue
        try:
            if entry.stat().st_uid != uid:
                continue
            exe = os.readlink(entry / "exe")
            if Path(exe).name != "gnome-network-displays-daemon":
                continue
            maps = (entry / "maps").read_text(encoding="utf-8", errors="replace")
            has_current = any(
                shim_str in line and "(deleted)" not in line
                for line in maps.splitlines()
            )
            if not has_current:
                stale_pids.append(int(entry.name))
        except OSError:
            continue

    if not stale_pids:
        return False

    if active_stream_units():
        return False

    for pid in stale_pids:
        try:
            os.kill(pid, signal.SIGTERM)
        except OSError:
            continue

    deadline = time.monotonic() + 1.5
    while stale_pids and time.monotonic() < deadline:
        alive = []
        for pid in stale_pids:
            try:
                os.kill(pid, 0)
                alive.append(pid)
            except OSError:
                pass
        stale_pids = alive
        if stale_pids:
            time.sleep(0.05)
    return True


def firewall_status():
    """Read-only inspection of UFW and firewalld for Miracast p2p+ / TCP 7236."""
    try:
        ufw_state = subprocess.run(["systemctl", "is-active", "--quiet", "ufw"],
                                   capture_output=True, timeout=2, check=False)
        if ufw_state.returncode == 0:
            conf = Path("/etc/ufw/ufw.conf")
            enabled = True
            if conf.is_file() and os.access(conf, os.R_OK):
                enabled = any(
                    re.match(r"^\s*ENABLED\s*=\s*yes\s*$", line, re.IGNORECASE)
                    for line in conf.read_text(encoding="utf-8", errors="replace").splitlines()
                )
            if enabled:
                user_rules = Path("/etc/ufw/user.rules")
                before_rules = Path("/etc/ufw/before.rules")
                if not (user_rules.is_file() and os.access(user_rules, os.R_OK)):
                    return {
                        "active": True, "backend": "ufw", "status": "unknown",
                        "message": "UFW is active (rules unreadable without root). If Miracast times out, allow p2p+ and port 7236.",
                        "fixCommand": "sudo ufw allow in on p2p+ && sudo ufw allow 7236/tcp",
                    }
                rules_text = user_rules.read_text(encoding="utf-8", errors="replace")
                if before_rules.is_file() and os.access(before_rules, os.R_OK):
                    rules_text += "\n" + before_rules.read_text(encoding="utf-8", errors="replace")
                has_p2p = bool(re.search(
                    r"(?m)^\s*-A\s+\S*input\b.*\s-i\s+p2p\S*\s.*-j\s+ACCEPT\b", rules_text))
                has_7236 = bool(re.search(
                    r"(?m)^\s*-A\s+\S*input\b.*--dport\s+7236\b.*-j\s+ACCEPT\b", rules_text))
                if not (has_p2p or has_7236):
                    return {
                        "active": True, "backend": "ufw", "status": "blocked",
                        "message": "UFW blocks Miracast (p2p+ / port 7236). Run: sudo ufw allow in on p2p+",
                        "fixCommand": "sudo ufw allow in on p2p+ && sudo ufw allow 7236/tcp",
                    }
                return {
                    "active": True, "backend": "ufw", "status": "ok",
                    "message": "UFW allows Miracast traffic.",
                    "fixCommand": "",
                }
    except (OSError, subprocess.SubprocessError, ValueError):
        pass

    try:
        fw_state = subprocess.run(["systemctl", "is-active", "--quiet", "firewalld"],
                                  capture_output=True, timeout=2, check=False)
        if fw_state.returncode == 0:
            if shutil.which("firewall-cmd"):
                ports = subprocess.run(["firewall-cmd", "--list-ports"],
                                       capture_output=True, text=True, timeout=2, check=False)
                if ports.returncode == 0:
                    if "7236/tcp" in ports.stdout:
                        return {
                            "active": True, "backend": "firewalld", "status": "ok",
                            "message": "firewalld allows Miracast RTSP port 7236.",
                            "fixCommand": "",
                        }
                    return {
                        "active": True, "backend": "firewalld", "status": "blocked",
                        "message": "firewalld blocks Miracast (port 7236/tcp). Run: sudo firewall-cmd --add-port=7236/tcp --permanent && sudo firewall-cmd --reload",
                        "fixCommand": "sudo firewall-cmd --add-port=7236/tcp --permanent && sudo firewall-cmd --reload",
                    }
            return {
                "active": True, "backend": "firewalld", "status": "unknown",
                "message": "firewalld is active. Allow TCP port 7236 if Miracast times out.",
                "fixCommand": "sudo firewall-cmd --add-port=7236/tcp --permanent && sudo firewall-cmd --reload",
            }
    except (OSError, subprocess.SubprocessError, ValueError):
        pass

    return {
        "active": False, "backend": "none", "status": "ok",
        "message": "No blocking firewall detected.",
        "fixCommand": "",
    }


def ufw_miracast_warning():
    info = firewall_status()
    return info["message"] if info.get("status") == "blocked" else ""


def portal_config_status():
    """Check whether niri-portals.conf routes ScreenCast to gnome."""
    path = portal_config_path()
    if not path.is_file():
        return {"exists": False, "configured": False, "path": str(path)}
    try:
        text = path.read_text(encoding="utf-8", errors="replace")
    except OSError:
        return {"exists": True, "configured": False, "path": str(path)}
    configured = bool(re.search(
        r"(?m)^\s*org\.freedesktop\.impl\.portal\.ScreenCast\s*=\s*.*\bgnome\b",
        text))
    return {"exists": True, "configured": configured, "path": str(path)}


def repair_portal_config():
    """Non-destructively ensure niri-portals.conf configures gnome ScreenCast."""
    path = portal_config_path()
    info = portal_config_status()
    if info["configured"]:
        return False
    try:
        path.parent.mkdir(parents=True, exist_ok=True)
        if not path.is_file():
            xdg_data = os.environ.get("XDG_DATA_HOME")
            data_base = Path(xdg_data) if xdg_data else (Path.home() / ".local/share")
            file_chooser = (
                "alis;gtk"
                if (data_base / "xdg-desktop-portal/portals/alis.portal").is_file()
                else "gtk"
            )
            content = (
                "[preferred]\n"
                "default = gnome;gtk\n"
                "org.freedesktop.impl.portal.ScreenCast = gnome\n"
                "org.freedesktop.impl.portal.Screenshot = gnome\n"
                "org.freedesktop.impl.portal.Access = gtk\n"
                f"org.freedesktop.impl.portal.FileChooser = {file_chooser}\n"
                "org.freedesktop.impl.portal.Notification = gtk\n"
            )
            path.write_text(content, encoding="utf-8")
            return True
        text = path.read_text(encoding="utf-8", errors="replace")
        if re.search(r"(?m)^\s*org\.freedesktop\.impl\.portal\.ScreenCast\s*=", text):
            updated = re.sub(
                r"(?m)^(\s*org\.freedesktop\.impl\.portal\.ScreenCast\s*=\s*).*$",
                r"\1gnome",
                text,
                count=1,
            )
        elif re.search(r"(?m)^\s*\[preferred\]\s*$", text):
            updated = re.sub(
                r"(?m)^(\s*\[preferred\]\s*)$",
                r"\1\norg.freedesktop.impl.portal.ScreenCast = gnome",
                text,
                count=1,
            )
        else:
            sep = "" if text.endswith("\n") or not text else "\n"
            updated = text + sep + "\n[preferred]\norg.freedesktop.impl.portal.ScreenCast = gnome\n"
        path.write_text(updated, encoding="utf-8")
        return True
    except OSError:
        return False


def classify_stream_journal_text(text):
    """Map stream unit journal lines to a safe, actionable root cause."""
    lower = str(text or "").lower()
    if not lower.strip():
        return "", ""
    if ("user cancelled" in lower or "interaction was ended" in lower
            or "cancelled by user" in lower or "response=1" in lower
            or "portal request cancelled" in lower):
        return "portal_cancelled", "Screen-share dialog was cancelled. Select a monitor or window to start casting."
    if ("rtsp" in lower and ("timeout" in lower or "timed out" in lower or "refused" in lower)) \
            or ("7236" in lower and ("timeout" in lower or "refused" in lower)):
        return "firewall_timeout", "Connection to TV timed out on port 7236. Allow Miracast traffic in your firewall."
    if ("p2p" in lower and ("failed" in lower or "timeout" in lower or "go negotiation" in lower)) \
            or "wifi-p2p" in lower and "failed" in lower:
        return "p2p_handshake_failed", "Wi-Fi Direct handshake with TV failed. Keep the TV on its Screen Mirroring / Miracast page and retry."
    if ("not-negotiated" in lower or "missing encoder" in lower
            or "no h264" in lower or "no aac" in lower
            or "could not create encoder" in lower):
        return "codec_missing", "Video/audio codec negotiation failed. Check GStreamer H.264/AAC plugins or try x264 encoder in Display Settings."
    if ("screencast" in lower or "xdg-desktop-portal" in lower or "pipewire" in lower) \
            and ("failed" in lower or "error" in lower or "denied" in lower):
        return "portal_error", "Wayland ScreenCast portal could not open the video stream. Run Repair user setup in Display Settings."
    if "teardown" in lower or "connection closed" in lower or "eos" in lower:
        return "tv_closed", "TV closed the wireless stream. Re-open Cast/Mirroring on the TV and reconnect."
    return "", ""


INVOCATION_ID_RE = re.compile(r"^[0-9a-fA-F]{32}$")


def classify_stream_journal(unit, invocation_id=""):
    if not valid_unit(unit) or not shutil.which("journalctl"):
        return "", ""
    try:
        cmd = ["journalctl", "--user", "-u", unit]
        inv = str(invocation_id or "").strip()
        if INVOCATION_ID_RE.fullmatch(inv):
            cmd.append(f"_SYSTEMD_INVOCATION_ID={inv}")
        cmd.extend(["-n", "25", "--no-pager", "-o", "cat"])
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=2.5, check=False)
        if p.returncode != 0:
            return "", ""
        return classify_stream_journal_text(p.stdout)
    except (OSError, subprocess.SubprocessError, ValueError):
        return "", ""


def _portal_gnome_installed():
    return any(
        Path(p).is_file()
        for p in (
            "/usr/share/xdg-desktop-portal/portals/gnome.portal",
            "/usr/local/share/xdg-desktop-portal/portals/gnome.portal",
        )
    )


def _gst_has(plugin):
    if not shutil.which("gst-inspect-1.0"):
        return False
    try:
        p = subprocess.run(["gst-inspect-1.0", plugin],
                           capture_output=True, text=True, timeout=2.5, check=False)
        return p.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def _user_service_active(service):
    try:
        p = subprocess.run(["systemctl", "--user", "is-active", "--quiet", service],
                           capture_output=True, timeout=2, check=False)
        return p.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def _system_service_active(service):
    try:
        p = subprocess.run(["systemctl", "is-active", "--quiet", service],
                           capture_output=True, timeout=2, check=False)
        return p.returncode == 0
    except (OSError, subprocess.SubprocessError):
        return False


def _has_nm_p2p_device():
    try:
        for device in object_paths(system_bus("call", NM_BUS, NM_OBJECT, NM_BUS, "GetDevices"))[:24]:
            if not NM_DEVICE_PATH.fullmatch(device):
                continue
            try:
                system_bus("get-property", NM_BUS, device, NM_P2P_IFACE, "Peers")
                return True
            except (CastError, ValueError, TypeError):
                continue
    except (CastError, ValueError, TypeError):
        pass
    return False


def diagnose(encoder=None):
    """Strictly read-only readiness checklist; never launches daemons or mutates files."""
    enc = configured_encoder(encoder) if encoder is not None else configured_encoder()
    running = name_owned()
    daemon_bin = daemon_executable()
    daemon_installed = bool(daemon_bin)
    app_installed = bool(shutil.which("gnome-network-displays"))
    stream_ok = stream_binary_available()
    shim = shim_library_path()
    shim_ok = shim.is_file() and shim_is_synced()
    dropin = dropin_config_path()
    dropin_ok = False
    if shim.is_file() and dropin.is_file():
        try:
            dropin_ok = dropin.read_text(encoding="utf-8") == expected_dropin_content(shim, enc)
        except OSError:
            dropin_ok = False

    portal_active = _user_service_active("xdg-desktop-portal.service")
    portal_gnome = _user_service_active("xdg-desktop-portal-gnome.service")
    portal_gnome_installed = portal_gnome or _portal_gnome_installed()
    portal_cfg = portal_config_status()

    h264_found = [p for p in ("x264enc", "vah264enc", "vaapih264enc", "openh264enc") if _gst_has(p)]
    aac_found = [p for p in ("fdkaacenc", "avenc_aac", "faac") if _gst_has(p)]
    pipe_ok = all(_gst_has(p) for p in ("pipewiresrc", "glupload", "intervideosink"))

    nm_active = _system_service_active("NetworkManager.service")
    p2p_ready = _has_nm_p2p_device() if nm_active else False
    avahi_active = _system_service_active("avahi-daemon.service")
    avahi_browse = bool(shutil.which("avahi-browse"))
    fw = firewall_status()

    active_units = active_stream_units()
    active_unit = active_units[0] if active_units else ""
    active_uuid = unit_to_uuid(active_unit) if active_unit else ""

    checks = []
    system_fix_commands = []
    user_fixable = False

    # 1. Daemon & Stream helper
    if daemon_installed and stream_ok:
        checks.append({
            "id": "backend", "label": "GNOME Network Displays",
            "status": "ok",
            "detail": "Daemon active and streaming helper ready." if running else "Installed and ready (starts on Scan).",
            "userFixable": False, "fixCommand": "",
        })
    else:
        cmd = "sudo pacman -S --needed gnome-network-displays"
        if daemon_installed and not stream_ok:
            detail = "Daemon found, but gnome-network-displays-stream helper is missing."
        else:
            detail = "Install gnome-network-displays (0.98+) for Miracast and Chromecast."
        system_fix_commands.append(cmd)
        checks.append({
            "id": "backend", "label": "GNOME Network Displays",
            "status": "error", "detail": detail,
            "userFixable": False, "fixCommand": cmd,
        })

    # 2. Alis Niri DMABuf / P2P / PulseAudio screencast shim
    if shim_ok and dropin_ok:
        enc_note = f"{enc} encoder"
        if enc == "vaapi" and not any(p in h264_found for p in ("vah264enc", "vaapih264enc")):
            enc_note = "vaapi requested; VA-API plugin absent, falling back to x264"
        elif enc == "openh264" and "openh264enc" not in h264_found:
            enc_note = "openh264 requested; plugin absent, using available H.264"
        checks.append({
            "id": "shim", "label": "Niri Screencast Fix",
            "status": "ok",
            "detail": f"Preload shim and stream drop-in active ({enc_note}).",
            "userFixable": False, "fixCommand": "",
        })
    else:
        user_fixable = True
        checks.append({
            "id": "shim", "label": "Niri Screencast Fix",
            "status": "warn",
            "detail": "User preload shim or systemd drop-in needs sync (prevents Frame-1 freeze & P2P drops).",
            "userFixable": True, "fixCommand": "",
        })

    # 3. Wayland ScreenCast portal
    if not portal_gnome_installed:
        cmd = "sudo pacman -S --needed xdg-desktop-portal xdg-desktop-portal-gnome && systemctl --user restart xdg-desktop-portal"
        system_fix_commands.append(cmd)
        checks.append({
            "id": "portal", "label": "ScreenCast Portal",
            "status": "error",
            "detail": "xdg-desktop-portal-gnome is not installed.",
            "userFixable": False, "fixCommand": cmd,
        })
    elif not portal_cfg["configured"]:
        user_fixable = True
        checks.append({
            "id": "portal", "label": "ScreenCast Portal",
            "status": "warn",
            "detail": "niri-portals.conf missing ScreenCast=gnome entry.",
            "userFixable": True, "fixCommand": "",
        })
    elif not portal_active:
        user_fixable = True
        checks.append({
            "id": "portal", "label": "ScreenCast Portal",
            "status": "warn",
            "detail": "xdg-desktop-portal user service is inactive. Run Repair user setup to restart it.",
            "userFixable": True, "fixCommand": "",
        })
    else:
        checks.append({
            "id": "portal", "label": "ScreenCast Portal",
            "status": "ok",
            "detail": (
                "xdg-desktop-portal-gnome active and routed for Niri."
                if portal_gnome
                else "xdg-desktop-portal active; gnome ScreenCast backend ready on demand."
            ),
            "userFixable": False, "fixCommand": "",
        })

    # 4. GStreamer video/audio codecs
    if h264_found and aac_found and pipe_ok:
        checks.append({
            "id": "codecs", "label": "Video & Audio Codecs",
            "status": "ok",
            "detail": f"H.264 ({', '.join(h264_found[:2])}) · AAC ({aac_found[0]})",
            "userFixable": False, "fixCommand": "",
        })
    else:
        missing = []
        if not h264_found:
            missing.append("H.264")
        if not aac_found:
            missing.append("AAC")
        if not pipe_ok:
            missing.append("PipeWire/GL")
        cmd = "sudo pacman -S --needed gst-plugins-good gst-plugins-bad gst-plugins-ugly gst-plugin-pipewire"
        system_fix_commands.append(cmd)
        checks.append({
            "id": "codecs", "label": "Video & Audio Codecs",
            "status": "error",
            "detail": f"Missing GStreamer plugins: {', '.join(missing)}.",
            "userFixable": False, "fixCommand": cmd,
        })

    # 5. Wi-Fi Direct (P2P) & mDNS discovery
    if nm_active and (p2p_ready or avahi_active):
        parts = []
        if p2p_ready:
            parts.append("Wi-Fi Direct P2P")
        if avahi_active:
            parts.append("Avahi mDNS" + (" + RTT probe" if avahi_browse else ""))
        status_net = "ok" if (p2p_ready and avahi_active) else "warn"
        detail_net = " · ".join(parts)
        if not avahi_active:
            detail_net += " (enable avahi-daemon for Chromecast)"
        elif not p2p_ready:
            detail_net += " (no Wi-Fi P2P device for Miracast)"
        checks.append({
            "id": "network", "label": "Wi-Fi Direct & mDNS",
            "status": status_net,
            "detail": detail_net,
            "userFixable": False,
            "fixCommand": "" if avahi_active else "sudo systemctl enable --now avahi-daemon",
        })
        if not avahi_active:
            system_fix_commands.append("sudo systemctl enable --now avahi-daemon")
    else:
        cmd = "sudo systemctl enable --now NetworkManager avahi-daemon"
        system_fix_commands.append(cmd)
        checks.append({
            "id": "network", "label": "Wi-Fi Direct & mDNS",
            "status": "warn",
            "detail": "NetworkManager P2P or avahi-daemon unavailable.",
            "userFixable": False, "fixCommand": cmd,
        })

    # 6. Firewall (Miracast TCP 7236 / p2p+)
    fw_status = "ok" if fw["status"] == "ok" else ("error" if fw["status"] == "blocked" else "warn")
    if fw.get("fixCommand") and fw["status"] == "blocked":
        system_fix_commands.append(fw["fixCommand"])
    checks.append({
        "id": "firewall", "label": "Firewall (Miracast)",
        "status": fw_status,
        "detail": fw["message"],
        "userFixable": False,
        "fixCommand": fw.get("fixCommand", ""),
    })

    has_error = any(c["status"] == "error" for c in checks)
    has_warn = any(c["status"] == "warn" for c in checks)
    ready = (not has_error) and daemon_installed and stream_ok
    if ready and not has_warn:
        summary = "Ready for Miracast and Chromecast."
    elif ready:
        summary = "Ready with minor warnings."
    else:
        summary = "Setup action needed before wireless casting."

    return {
        "ok": True,
        "ready": ready,
        "summary": summary,
        "backend": running,
        "daemonInstalled": daemon_installed,
        "appInstalled": app_installed,
        "streamReady": stream_ok,
        "encoder": enc,
        "activeUnit": active_unit,
        "activeUuid": active_uuid,
        "firewallWarning": fw["message"] if fw["status"] == "blocked" else "",
        "userFixable": user_fixable,
        "systemFixCommands": list(dict.fromkeys(c for c in system_fix_commands if c)),
        "checks": checks,
    }


def repair(encoder=None):
    """Pure user-space self-heal: shim, drop-in, portal config, failed units."""
    actions = []
    enc = configured_encoder(encoder) if encoder is not None else configured_encoder()
    if ensure_shim_installed():
        actions.append("Installed Niri screencast preload shim")
    shim = shim_library_path()
    if sync_stream_dropin(shim, enc):
        actions.append(f"Synced stream systemd drop-in ({enc} encoder)")
    portal_changed = repair_portal_config()
    if portal_changed:
        actions.append("Configured ScreenCast=gnome in niri-portals.conf")
    if portal_changed or (_portal_gnome_installed() and not _user_service_active("xdg-desktop-portal.service")):
        try:
            rp = subprocess.run(
                ["systemctl", "--user", "restart", "xdg-desktop-portal.service"],
                capture_output=True, text=True, timeout=4, check=False)
            if rp.returncode == 0:
                actions.append("Restarted xdg-desktop-portal")
        except (OSError, subprocess.SubprocessError, ValueError):
            pass
    try:
        p = subprocess.run(
            ["systemctl", "--user", "list-units", "--plain", "--no-legend",
             "--state=failed", "gnome-network-displays-stream-*.service"],
            capture_output=True, text=True, timeout=3, check=False)
        if p.returncode == 0:
            for line in p.stdout.splitlines():
                parts = line.split()
                if parts and valid_unit(parts[0]):
                    subprocess.run(["systemctl", "--user", "reset-failed", parts[0]],
                                   capture_output=True, text=True, timeout=2, check=False)
                    actions.append(f"Cleared failed stream unit {parts[0]}")
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    if refresh_stale_daemon(shim):
        actions.append("Refreshed stale Network Displays daemon")
    report = diagnose(enc)
    report["actionsTaken"] = actions
    report["message"] = (
        "; ".join(actions) + "." if actions
        else "User-space wireless display setup is already up to date."
    )
    return report


def ensure_daemon(encoder=None):
    """Start the *user-session* upstream daemon only when Scan is requested.

    Keep failure causes distinct: a missing package is not the same as a
    crashing daemon, broken user D-Bus session or receiver discovery failure.
    """
    enc = configured_encoder(encoder) if encoder is not None else configured_encoder()
    running_now = name_owned()
    binary = daemon_executable()
    if running_now or binary:
        ensure_shim_installed()
    shim = shim_library_path()
    sync_stream_dropin(shim, enc)
    refresh_stale_daemon(shim)
    if running_now and name_owned():
        return {"ok": True, "code": "ready", "message": ""}
    if name_owned():
        return {"ok": True, "code": "ready", "message": ""}
    if not shutil.which("busctl"):
        return {"ok": False, "code": "busctl_missing",
                "message": "systemd busctl is unavailable; check the installed systemd package."}
    if not binary:
        return {"ok": False, "code": "daemon_missing",
                "message": "GNOME Network Displays daemon missing. Install version 0.98+ with the daemon enabled, then Scan again."}
    try:
        env = dict(os.environ)
        if shim.is_file():
            existing = env.get("LD_PRELOAD", "").strip()
            env["LD_PRELOAD"] = f"{shim}:{existing}" if existing else str(shim)
        if enc != "auto":
            env["ALIS_ND_ENCODER"] = enc
        proc = subprocess.Popen([binary], stdin=subprocess.DEVNULL,
                                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                                start_new_session=True, close_fds=True, env=env)
    except OSError:
        return {"ok": False, "code": "daemon_launch_failed",
                "message": "Could not launch Network Displays daemon; check executable and user journal."}
    for _ in range(24):
        if name_owned():
            return {"ok": True, "code": "ready", "message": ""}
        if proc.poll() is not None:
            return {"ok": False, "code": "daemon_exited",
                    "message": "Network Displays daemon exited before D-Bus became ready; inspect its user journal."}
        time.sleep(0.25)
    return {"ok": False, "code": "daemon_not_ready",
            "message": "Network Displays daemon started but did not publish its D-Bus service; check session bus and user journal."}


def scan(encoder=None):
    readiness = ensure_daemon() if encoder is None else ensure_daemon(encoder=encoder)
    if not readiness["ok"]:
        return {"ok": False, "backend": False, "streamReady": False,
                "code": readiness["code"], "displays": [],
                "message": readiness["message"],
                "firewallWarning": ""}
    try:
        p = bus("get-property", BUS, OBJ, IFACE, "Displays")
        installed = stream_binary_available()
        receivers = displays(p)
        if any(device["protocolId"] == 1 for device in receivers):
            add_receiver_signal_strength(receivers, p2p_signal_samples())
        if any(device["protocolId"] == 3 for device in receivers):
            add_chromecast_connection_quality(receivers, cast_mdns_samples())
        active_units = active_stream_units()
        active_unit = active_units[0] if active_units else ""
        active_uuid = unit_to_uuid(active_unit) if active_unit else ""
        return {"ok": True, "backend": True, "streamReady": installed,
                "code": "ready" if installed else "stream_helper_missing",
                "displays": receivers, "message": "" if installed else
                "TV discovery works, but /usr/libexec/gnome-network-displays-stream is missing. Rebuild the native package or use Open app.",
                "firewallWarning": ufw_miracast_warning(),
                "activeUnit": active_unit,
                "activeUuid": active_uuid}
    except (CastError, ValueError, json.JSONDecodeError):
        return {"ok": False, "backend": True, "streamReady": False,
                "code": "dbus_property_error", "displays": [],
                "message": "Network Displays is running, but reading Displays failed. Inspect the installed daemon version and session D-Bus.",
                "firewallWarning": ufw_miracast_warning()}


def valid_unit(value):
    return bool(UNIT.fullmatch(value or ""))


def stream_binary_available():
    # Upstream nd-systemd-helpers.c builds ExecStart with the libexec/lib
    # path configured at compile time (/usr/lib/gnome-network-displays-stream
    # on Arch Linux, /usr/libexec/gnome-network-displays-stream on Fedora).
    return (Path("/usr/libexec/gnome-network-displays-stream").is_file()
            or Path("/usr/lib/gnome-network-displays-stream").is_file())


def start(uid, encoder=None):
    if not IDENTITY.fullmatch(uid or ""):
        raise CastError("Invalid TV identifier")
    if not stream_binary_available():
        raise CastError("Network Displays streaming helper missing at upstream libexec path")
    # A receiver must be in the actual current device list, never an
    # unchecked ID from the UI or an issue/comment.
    available = scan() if encoder is None else scan(encoder=encoder)
    if not available["ok"] or uid not in {d["uuid"] for d in available["displays"]}:
        raise CastError("TV is not in the current discovery list")
    try:
        subprocess.run(["systemctl", "--user", "reset-failed",
                        f"gnome-network-displays-stream-{uid}.service"],
                       capture_output=True, text=True, timeout=2, check=False)
    except (OSError, subprocess.SubprocessError, ValueError):
        pass
    reply = bus("call", BUS, OBJ, IFACE, "StartStream", "s", uid)
    data = typed(reply)
    unit = data[0] if isinstance(data, list) and len(data) == 1 else None
    if reply.get("type") != "s" or not isinstance(unit, str) or not valid_unit(unit):
        raise CastError("TV backend did not return a valid stream service")
    return {"ok": True, "unit": unit, "message": "Connecting; choose a source in the system screen-share dialog."}


def status(unit):
    if not valid_unit(unit):
        raise CastError("Invalid stream service")
    try:
        output = run(["systemctl", "--user", "show", "--no-pager",
                      "--property=ActiveState", "--property=SubState",
                      "--property=Result", "--property=InvocationID", unit], timeout=4)
        values = dict(line.split("=", 1) for line in output.splitlines() if "=" in line)
    except CastError:
        return {"ok": False, "state": "unknown", "message": "Unable to inspect stream service"}
    active = values.get("ActiveState", "unknown")
    sub = values.get("SubState", "unknown")
    invocation_id = values.get("InvocationID", "")
    sink_state = ""
    uid = unit_to_uuid(unit)
    if uid:
        try:
            for item in displays(bus("get-property", BUS, OBJ, IFACE, "Displays")):
                if item.get("uuid") == uid:
                    sink_state = str(item.get("state") or "")
                    break
        except Exception:
            sink_state = ""
    error_code = ""
    error_detail = ""
    if sink_state == "error" or active in ("failed", "inactive") or values.get("Result") == "exit-code":
        error_code, error_detail = classify_stream_journal(unit, invocation_id=invocation_id)
    default_msg = (
        error_detail if error_detail else
        "TV stream failed. Check receiver, codecs and screencast portal."
        if sink_state == "error"
        else "Stream process active; verify TV picture and sound."
        if active == "active" else "TV stream is not active."
    )
    result = {"ok": active in ("active", "activating") and sink_state != "error",
              "state": active, "subState": sub,
              "result": values.get("Result", ""),
              "message": default_msg}
    if sink_state:
        result["sinkState"] = sink_state
    if error_code:
        result["errorCode"] = error_code
        result["errorDetail"] = error_detail
    fw_warn = ufw_miracast_warning()
    if fw_warn:
        result["firewallWarning"] = fw_warn
    return result


def stop(unit):
    if not valid_unit(unit):
        raise CastError("Invalid stream service")
    # Only stop a GNOME Network Displays service matching our strict prefix.
    try:
        bus("call", BUS, OBJ, IFACE, "StopStream", "s", unit)
        return {"ok": True, "message": "TV disconnect requested."}
    except CastError:
        # Fallback: if D-Bus StopStream fails (e.g. daemon restarted or stream
        # already exited), verify/stop the exact user-systemd transient unit so
        # the UI never becomes trapped, while never lying if systemd itself fails.
        try:
            check = subprocess.run(
                ["systemctl", "--user", "is-active", unit],
                capture_output=True, text=True, timeout=3, check=False)
            state = check.stdout.strip()
            if state in ("active", "activating", "reloading", "deactivating"):
                stop_proc = subprocess.run(
                    ["systemctl", "--user", "stop", unit],
                    capture_output=True, text=True, timeout=5, check=False)
                if stop_proc.returncode != 0:
                    raise CastError("Unable to stop stream unit via systemd")
            elif state not in ("inactive", "failed", "dead"):
                raise CastError("Unable to verify stream unit state via systemd")
            subprocess.run(["systemctl", "--user", "reset-failed", unit],
                           capture_output=True, text=True, timeout=2, check=False)
            return {"ok": True, "message": "TV stream stopped."}
        except (OSError, subprocess.SubprocessError) as exc:
            raise CastError("Unable to stop TV stream") from exc


def launch_app(encoder=None):
    """Launch GNOME Network Displays GUI with the Alis screencast preload shim."""
    app = shutil.which("gnome-network-displays")
    if not app:
        return {"ok": False, "message": "gnome-network-displays is not installed."}
    enc = configured_encoder(encoder) if encoder is not None else configured_encoder()
    ensure_shim_installed()
    shim = shim_library_path()
    sync_stream_dropin(shim, enc)
    env = dict(os.environ)
    if shim.is_file():
        existing = env.get("LD_PRELOAD", "").strip()
        env["LD_PRELOAD"] = f"{shim}:{existing}" if existing else str(shim)
    if enc != "auto":
        env["ALIS_ND_ENCODER"] = enc
    try:
        subprocess.Popen(
            [app], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True, env=env)
        return {"ok": True, "message": "Launched GNOME Network Displays."}
    except OSError as exc:
        raise CastError("Could not launch GNOME Network Displays") from exc


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("scan", "start", "status", "stop", "probe", "diagnose", "repair", "launch-app"))
    parser.add_argument("argument", nargs="?", default="")
    parser.add_argument("--encoder", default="", choices=("", *VALID_ENCODERS))
    args = parser.parse_args(argv)
    enc = args.encoder if args.encoder else None
    try:
        if args.action == "scan":
            response = scan(encoder=enc)
        elif args.action == "probe":
            running = name_owned()
            daemon = bool(daemon_executable())
            active_units = active_stream_units()
            active_unit = active_units[0] if active_units else ""
            response = {"ok": running, "backend": running,
                        "daemonInstalled": daemon,
                        "appInstalled": bool(shutil.which("gnome-network-displays")),
                        "streamReady": stream_binary_available(),
                        "activeUnit": active_unit,
                        "activeUuid": unit_to_uuid(active_unit) if active_unit else "",
                        "firewallWarning": ufw_miracast_warning(),
                        "code": "ready" if running else
                            "daemon_not_running" if daemon else "daemon_missing",
                        "message": "D-Bus manager running" if running else
                            "Daemon installed, but not running" if daemon else
                            "GNOME Network Displays daemon is not installed"}
        elif args.action == "diagnose":
            response = diagnose(encoder=enc)
        elif args.action == "repair":
            response = repair(encoder=enc)
        elif args.action == "launch-app":
            response = launch_app(encoder=enc)
        elif args.action == "start":
            response = start(args.argument, encoder=enc)
        elif args.action == "status":
            response = status(args.argument)
        else:
            response = stop(args.argument)
    except (CastError, ValueError, json.JSONDecodeError):
        response = {"ok": False, "message": "TV operation failed; check user journal."}
    print(json.dumps(response, ensure_ascii=False, separators=(",", ":")))


if __name__ == "__main__":
    main()
