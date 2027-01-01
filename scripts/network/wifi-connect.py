#!/usr/bin/env python3
"""Connect to a Wi-Fi SSID (existing profile or new network) via stdin secrets.

Reads a JSON object on stdin: {"ssid": "...", "password": "...", "username": "..."}.
Never accepts secrets on argv or in environment variables so credentials cannot
appear in /proc/<pid>/cmdline or /proc/<pid>/environ.
"""
from __future__ import annotations

import json
import sys
import uuid


def _connect_with_libnm(ssid: str, password: str, username: str = "") -> int:
    import gi

    gi.require_version("NM", "1.0")
    from gi.repository import GLib, NM

    loop = GLib.MainLoop()
    result_code = 1
    result_err = ""

    client = NM.Client.new(None)
    ssid_bytes = ssid.encode("utf-8")

    wifi_dev = None
    target_ap = None
    for dev in client.get_devices():
        if dev.get_device_type() != NM.DeviceType.WIFI:
            continue
        wifi_dev = dev
        for ap in dev.get_access_points():
            ap_ssid = ap.get_ssid()
            if ap_ssid is not None and ap_ssid.get_data() == ssid_bytes:
                target_ap = ap
                break
        if target_ap is not None:
            break

    if wifi_dev is None:
        print("No Wi-Fi device found", file=sys.stderr)
        return 1

    existing_conn = None
    for conn in client.get_connections():
        s_wireless = conn.get_setting_wireless()
        if s_wireless is None:
            continue
        c_ssid = s_wireless.get_ssid()
        if (c_ssid is not None and c_ssid.get_data() == ssid_bytes) or conn.get_id() == ssid:
            existing_conn = conn
            break

    def _finish(code: int, err_msg: str = "") -> None:
        nonlocal result_code, result_err
        result_code = code
        result_err = err_msg
        loop.quit()

    def _on_activated(cli, async_res, _user_data, is_add: bool) -> None:
        try:
            if is_add:
                cli.add_and_activate_connection_finish(async_res)
            else:
                cli.activate_connection_finish(async_res)
            _finish(0)
        except Exception as exc:
            _finish(1, str(exc))

    ap_path = target_ap.get_path() if target_ap is not None else None

    def _detect_key_mgmt() -> str:
        if target_ap is not None:
            try:
                rsn = target_ap.get_rsn_flags()
                sae_flag = getattr(NM, "80211ApSecurityFlags", None)
                if sae_flag is not None and hasattr(sae_flag, "KEY_MGMT_SAE"):
                    has_sae = bool(rsn & sae_flag.KEY_MGMT_SAE)
                    has_psk = bool(rsn & getattr(sae_flag, "KEY_MGMT_PSK", 0))
                    if has_sae and not has_psk:
                        return "sae"
            except Exception:
                pass
        return "wpa-psk"

    if existing_conn is not None:
        s_sec = existing_conn.get_setting_wireless_security()
        if s_sec is None:
            s_sec = NM.SettingWirelessSecurity.new()
            existing_conn.add_setting(s_sec)
        key_mgmt = s_sec.get_key_mgmt() or ("wpa-eap" if username else _detect_key_mgmt())
        if username and key_mgmt in ("wpa-psk", "sae"):
            key_mgmt = "wpa-eap"
        s_sec.set_property(NM.SETTING_WIRELESS_SECURITY_KEY_MGMT, key_mgmt)
        if key_mgmt == "wpa-eap":
            s_8021x = existing_conn.get_setting_802_1x()
            if s_8021x is None:
                s_8021x = NM.Setting8021x.new()
                s_8021x.add_eap_method("peap")
                s_8021x.set_property(NM.SETTING_802_1X_PHASE2_AUTH, "mschapv2")
                existing_conn.add_setting(s_8021x)
            if username:
                s_8021x.set_property(NM.SETTING_802_1X_IDENTITY, username)
            s_8021x.set_property(NM.SETTING_802_1X_PASSWORD, password)
        else:
            s_sec.set_property(NM.SETTING_WIRELESS_SECURITY_PSK, password)

        def _on_committed(conn_obj, async_res, _user_data) -> None:
            try:
                conn_obj.commit_changes_finish(async_res)
            except Exception as exc:
                _finish(1, str(exc))
                return
            client.activate_connection_async(
                conn_obj, wifi_dev, ap_path, None, lambda c, r, d: _on_activated(c, r, d, False), None
            )

        existing_conn.commit_changes_async(True, None, _on_committed, None)
    else:
        s_conn = NM.SettingConnection.new()
        s_conn.set_property(NM.SETTING_CONNECTION_ID, ssid)
        s_conn.set_property(NM.SETTING_CONNECTION_UUID, str(uuid.uuid4()))
        s_conn.set_property(NM.SETTING_CONNECTION_TYPE, "802-11-wireless")
        s_conn.set_property(NM.SETTING_CONNECTION_AUTOCONNECT, True)

        s_wireless = NM.SettingWireless.new()
        s_wireless.set_property(NM.SETTING_WIRELESS_SSID, GLib.Bytes.new(ssid_bytes))
        s_wireless.set_property(NM.SETTING_WIRELESS_MODE, "infrastructure")

        s_sec = NM.SettingWirelessSecurity.new()
        s_8021x = None
        if username:
            s_sec.set_property(NM.SETTING_WIRELESS_SECURITY_KEY_MGMT, "wpa-eap")
            s_8021x = NM.Setting8021x.new()
            s_8021x.add_eap_method("peap")
            s_8021x.set_property(NM.SETTING_802_1X_IDENTITY, username)
            s_8021x.set_property(NM.SETTING_802_1X_PASSWORD, password)
            s_8021x.set_property(NM.SETTING_802_1X_PHASE2_AUTH, "mschapv2")
        else:
            s_sec.set_property(NM.SETTING_WIRELESS_SECURITY_KEY_MGMT, _detect_key_mgmt())
            s_sec.set_property(NM.SETTING_WIRELESS_SECURITY_PSK, password)

        new_conn = NM.SimpleConnection.new()
        new_conn.add_setting(s_conn)
        new_conn.add_setting(s_wireless)
        new_conn.add_setting(s_sec)
        if s_8021x is not None:
            new_conn.add_setting(s_8021x)

        client.add_and_activate_connection_async(
            new_conn, wifi_dev, ap_path, None, lambda c, r, d: _on_activated(c, r, d, True), None
        )

    def _on_timeout() -> bool:
        _finish(1, "Timed out waiting for NetworkManager Wi-Fi activation")
        return False

    GLib.timeout_add_seconds(35, _on_timeout)
    loop.run()
    if result_err:
        print(result_err, file=sys.stderr)
    return result_code


def main() -> int:
    raw = sys.stdin.read()
    if not raw.strip():
        print("Missing stdin Wi-Fi credential payload", file=sys.stderr)
        return 2
    try:
        payload = json.loads(raw)
    except json.JSONDecodeError as exc:
        print(f"Invalid JSON payload: {exc}", file=sys.stderr)
        return 2
    ssid = str(payload.get("ssid", "") or "")
    password = str(payload.get("password", "") or "")
    username = str(payload.get("username", "") or "")
    if not ssid:
        print("Missing target SSID", file=sys.stderr)
        return 2
    return _connect_with_libnm(ssid, password, username)


if __name__ == "__main__":
    raise SystemExit(main())
