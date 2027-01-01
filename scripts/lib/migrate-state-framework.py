#!/usr/bin/env python3
"""Idempotent Stage 1 (Option 2) state/database unifier for Alis-Framework.

Consolidates runtime state across Alis, Alis-Companion, and Alis-Intergration
into $XDG_STATE_HOME/alis-framework/{alis,alis-companion,alis-intergration}/
without touching user Vault notes/.nexus/db or XDG_CONFIG_HOME layouts beyond
sanitizing legacy config.json secrets/conflicts (C1, C3, C5).
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import stat
import sys
import tempfile
from typing import Any


SQLITE_SUFFIXES = (".sqlite", ".sqlite3", ".db")
SQLITE_SIDECARS = ("-wal", "-shm", "-journal")

SENSITIVE_PIN_PATTERNS = (
    re.compile(r"\bgh[pousr]_[A-Za-z0-9_]{16,}\b"),
    re.compile(r"\bgithub_pat_[A-Za-z0-9_]{20,}\b"),
    re.compile(r"\bglpat-[A-Za-z0-9\-_]{16,}\b"),
    re.compile(r"\bGOCSPX-[A-Za-z0-9\-_]{16,}\b"),
    re.compile(r"\bAIza[0-9A-Za-z\-_]{25,}\b"),
    re.compile(r"\bsk-[A-Za-z0-9\-_]{20,}\b"),
    re.compile(r"-----BEGIN [A-Z ]*PRIVATE KEY-----"),
    re.compile(r"\bya29\.[0-9A-Za-z\-_]{20,}\b"),
    re.compile(r"^(?:1//)[0-9A-Za-z\-_]{30,}$"),
    re.compile(r"^[0-9a-fA-F]{40}$"),
)

OBSOLETE_TODO_NOTE_PATH = "00_Capture/08_Todo/Todo.md"
COMPAT_GENERATED_TARGET = "../../alis-framework/alis/generated"


def _is_sensitive_pin(text: str) -> bool:
    s = str(text or "").strip()
    if not s:
        return False
    return any(p.search(s) for p in SENSITIVE_PIN_PATTERNS)


def _sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        while True:
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            h.update(chunk)
    finally:
        os.close(fd)
    return h.hexdigest()


def _is_owned_regular(path: Path, uid: int) -> bool:
    try:
        if path.is_symlink() or not path.exists():
            return False
        st = path.lstat()
        return stat.S_ISREG(st.st_mode) and st.st_uid == uid
    except OSError:
        return False


def _is_owned_dir(path: Path, uid: int) -> bool:
    try:
        if path.is_symlink() or not path.exists():
            return False
        st = path.lstat()
        return stat.S_ISDIR(st.st_mode) and st.st_uid == uid
    except OSError:
        return False


def _ensure_dir(path: Path, mode: int, uid: int, *, apply: bool) -> None:
    if path.is_symlink():
        raise OSError(f"Refusing symlink destination directory: {path}")
    if not apply:
        return
    path.mkdir(mode=mode, parents=True, exist_ok=True)
    st = path.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != uid:
        raise OSError(f"Unsafe destination directory: {path}")
    os.chmod(path, mode)


def _atomic_write_bytes(path: Path, data: bytes, mode: int, uid: int) -> None:
    if path.is_symlink():
        raise OSError(f"Refusing symlink target: {path}")
    _ensure_dir(path.parent, 0o700, uid, apply=True)
    fd, tmp_name = tempfile.mkstemp(prefix=f".{path.name}-", suffix=".tmp", dir=str(path.parent))
    tmp_path = Path(tmp_name)
    try:
        os.fchmod(fd, mode)
        view = memoryview(data)
        sent = 0
        while sent < len(view):
            sent += os.write(fd, view[sent:])
        os.fsync(fd)
        os.close(fd)
        fd = -1
        os.replace(tmp_path, path)
        os.chmod(path, mode)
    except BaseException:
        if fd >= 0:
            try:
                os.close(fd)
            except OSError:
                pass
        tmp_path.unlink(missing_ok=True)
        raise


def _sqlite_table_counts(conn: sqlite3.Connection) -> dict[str, int] | None:
    rows = conn.execute(
        "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
    ).fetchall()
    counts: dict[str, int] = {}
    for (name,) in rows:
        qname = '"' + str(name).replace('"', '""') + '"'
        cnt_row = conn.execute(f"SELECT COUNT(*) FROM {qname}").fetchone()
        counts[str(name)] = int(cnt_row[0] if cnt_row else 0)
    return counts


def _sqlite_verify_file(path: Path) -> tuple[bool, dict[str, int], str]:
    try:
        conn = sqlite3.connect(str(path), timeout=5.0)
        try:
            chk = conn.execute("PRAGMA integrity_check").fetchone()
            if not chk or str(chk[0]).lower() != "ok":
                return False, {}, f"integrity_check={chk}"
            counts = _sqlite_table_counts(conn) or {}
            return True, counts, ""
        finally:
            conn.close()
    except sqlite3.Error as exc:
        return False, {}, str(exc)


class Migrator:
    def __init__(
        self,
        *,
        state_home: Path,
        config_home: Path,
        cache_home: Path,
        apply: bool,
        prune_legacy: bool,
        unpin_sensitive: bool,
    ) -> None:
        self.state_home = state_home.resolve(strict=False)
        self.config_home = config_home.resolve(strict=False)
        self.cache_home = cache_home.resolve(strict=False)
        self.apply = apply
        self.prune_legacy = prune_legacy and apply
        self.unpin_sensitive = unpin_sensitive
        self.uid = os.getuid()

        self.framework_root = self.state_home / "alis-framework"
        self.alis_dir = self.framework_root / "alis"
        self.companion_dir = self.framework_root / "alis-companion"
        self.integration_dir = self.framework_root / "alis-intergration"
        self.nexus_dir = self.integration_dir / "nexus"
        self.planner_dir = self.integration_dir / "planner"
        self.local_music_dir = self.integration_dir / "local_music"

        self.legacy_quickshell = self.state_home / "quickshell"
        self.legacy_qs_user = self.legacy_quickshell / "user"
        self.legacy_alis = self.state_home / "alis"
        self.legacy_companion = self.state_home / "alis-companion"
        self.legacy_cache_clip = self.cache_home / "alis" / "clipboard"

        self.actions: list[dict[str, Any]] = []
        self.warnings: list[str] = []
        self.errors: list[str] = []
        self._prune_files: list[Path] = []
        self._prune_dirs_if_empty: list[Path] = []
        self.config_summary: dict[str, Any] = {}

    def _record(self, kind: str, src: str, dst: str, status: str, **extra: Any) -> None:
        entry: dict[str, Any] = {"kind": kind, "src": src, "dst": dst, "status": status}
        if extra:
            entry.update(extra)
        self.actions.append(entry)

    def _migrate_sqlite(self, src: Path, dst: Path) -> bool:
        if src.is_symlink():
            self.warnings.append(f"Skipped symlink SQLite source: {src}")
            return False
        if not _is_owned_regular(src, self.uid):
            return True
        if dst.is_symlink():
            self.errors.append(f"Unsafe symlink destination: {dst}")
            return False

        src_size = src.lstat().st_size
        if dst.exists() and not dst.is_symlink() and dst.lstat().st_size > 0:
            ok_dst, dst_counts, dst_err = _sqlite_verify_file(dst)
            if not ok_dst:
                self.errors.append(f"Existing SQLite target failed integrity_check: {dst}: {dst_err}")
                return False
            if src_size == 0:
                self._record("sqlite", str(src), str(dst), "already_exists", tables=dst_counts)
                return True
            ok_src, src_counts, _ = _sqlite_verify_file(src)
            matched = ok_src and src_counts == dst_counts
            self._record("sqlite", str(src), str(dst), "already_exists", tables=dst_counts, sourceMatches=matched)
            if matched:
                self._prune_files.append(src)
                for suf in SQLITE_SIDECARS:
                    sc = Path(str(src) + suf)
                    if _is_owned_regular(sc, self.uid):
                        self._prune_files.append(sc)
            return True

        if not self.apply:
            self._record("sqlite", str(src), str(dst), "planned")
            return True

        _ensure_dir(dst.parent, 0o700, self.uid, apply=True)
        if src_size == 0:
            data = b""
            _atomic_write_bytes(dst, data, 0o600, self.uid)
            self._record("sqlite", str(src), str(dst), "migrated_empty")
            self._prune_files.append(src)
            return True

        src_conn = sqlite3.connect(str(src), timeout=5.0)
        try:
            try:
                src_conn.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            except sqlite3.Error:
                pass
            chk_src = src_conn.execute("PRAGMA integrity_check").fetchone()
            if not chk_src or str(chk_src[0]).lower() != "ok":
                self.errors.append(f"Source SQLite corrupt ({src}): {chk_src}")
                return False
            src_counts = _sqlite_table_counts(src_conn) or {}

            fd, tmp_name = tempfile.mkstemp(prefix=f".{dst.name}-", suffix=".tmp", dir=str(dst.parent))
            os.close(fd)
            tmp_path = Path(tmp_name)
            try:
                dst_conn = sqlite3.connect(str(tmp_path), timeout=5.0)
                try:
                    src_conn.backup(dst_conn)
                    dst_conn.commit()
                finally:
                    dst_conn.close()
                os.chmod(tmp_path, 0o600)
                ok_tmp, tmp_counts, tmp_err = _sqlite_verify_file(tmp_path)
                if not ok_tmp or tmp_counts != src_counts:
                    self.errors.append(
                        f"Migrated SQLite verification failed for {dst}: ok={ok_tmp} err={tmp_err}"
                    )
                    tmp_path.unlink(missing_ok=True)
                    return False
                os.replace(tmp_path, dst)
                os.chmod(dst, 0o600)
            except BaseException:
                tmp_path.unlink(missing_ok=True)
                raise
        finally:
            src_conn.close()

        ok_final, final_counts, final_err = _sqlite_verify_file(dst)
        if not ok_final or final_counts != src_counts:
            self.errors.append(f"Post-replace SQLite verification failed for {dst}: {final_err}")
            return False

        self._record("sqlite", str(src), str(dst), "migrated", tables=final_counts)
        self._prune_files.append(src)
        for suf in SQLITE_SIDECARS:
            sc = Path(str(src) + suf)
            if _is_owned_regular(sc, self.uid):
                self._prune_files.append(sc)
        return True

    def _migrate_regular_file(
        self,
        src: Path,
        dst: Path,
        *,
        mode: int | None = None,
        allow_prune: bool = True,
        path_rewrites: tuple[tuple[str, str], ...] = (),
    ) -> bool:
        if src.is_symlink():
            self.warnings.append(f"Skipped symlink source: {src}")
            return True
        if not _is_owned_regular(src, self.uid):
            return True
        if dst.is_symlink():
            self.errors.append(f"Unsafe symlink destination: {dst}")
            return False

        if src.suffix.lower() in SQLITE_SUFFIXES:
            return self._migrate_sqlite(src, dst)

        src_hash = _sha256_file(src)
        should_rewrite_text = bool(
            path_rewrites
            and (
                src.name in ("pyvenv.cfg", "mcp_servers.json")
                or src.parent.name == "bin"
            )
        )

        if dst.exists() and not dst.is_symlink():
            if _is_owned_regular(dst, self.uid):
                dst_hash = _sha256_file(dst)
                matched = src_hash == dst_hash
                rewritten_match = False
                if not matched and should_rewrite_text:
                    try:
                        dst_bytes = dst.read_bytes()
                        matched = any(new_s.encode("utf-8") in dst_bytes for _, new_s in path_rewrites) and not any(
                            old_s.encode("utf-8") in dst_bytes for old_s, _ in path_rewrites
                        )
                        rewritten_match = matched
                    except OSError:
                        pass
                self._record("file", str(src), str(dst), "already_exists", sha256Match=matched, rewritten=rewritten_match)
                if matched and allow_prune:
                    self._prune_files.append(src)
                return True
            self.errors.append(f"Destination exists and is not owned regular file: {dst}")
            return False

        if not self.apply:
            self._record("file", str(src), str(dst), "planned")
            return True

        target_mode = mode if mode is not None else (stat.S_IMODE(src.lstat().st_mode) & 0o777)
        fd = os.open(src, os.O_RDONLY | os.O_NOFOLLOW)
        try:
            chunks: list[bytes] = []
            while True:
                buf = os.read(fd, 65536)
                if not buf:
                    break
                chunks.append(buf)
            data = b"".join(chunks)
        finally:
            os.close(fd)

        did_rewrite = False
        if should_rewrite_text and (src.name in ("pyvenv.cfg", "mcp_servers.json") or data.startswith(b"#!")):
            updated = data
            for old_s, new_s in path_rewrites:
                old_b = old_s.encode("utf-8")
                new_b = new_s.encode("utf-8")
                if old_b in updated:
                    updated = updated.replace(old_b, new_b)
                    did_rewrite = True
            data = updated

        _atomic_write_bytes(dst, data, target_mode, self.uid)
        if did_rewrite:
            dst_bytes = dst.read_bytes()
            if any(old_s.encode("utf-8") in dst_bytes for old_s, _ in path_rewrites):
                self.errors.append(f"Rewritten file still contains legacy path after copying {src} -> {dst}")
                return False
            self._record("file", str(src), str(dst), "migrated", sha256Match=False, rewritten=True)
        else:
            dst_hash = _sha256_file(dst)
            if dst_hash != src_hash:
                self.errors.append(f"SHA-256 mismatch after copying {src} -> {dst}")
                return False
            self._record("file", str(src), str(dst), "migrated", sha256Match=True)
        if allow_prune:
            self._prune_files.append(src)
        return True

    def _migrate_dir(
        self,
        src_dir: Path,
        dst_dir: Path,
        *,
        file_mode: int | None = None,
        allow_prune: bool = True,
        allow_internal_symlinks: bool = False,
        allow_venv_symlinks: bool = False,
        path_rewrites: tuple[tuple[str, str], ...] = (),
        skip_names: set[str] | None = None,
    ) -> bool:
        if src_dir.is_symlink() or not _is_owned_dir(src_dir, self.uid):
            return True
        if dst_dir.is_symlink():
            self.errors.append(f"Unsafe symlink destination directory: {dst_dir}")
            return False

        src_root_resolved = src_dir.resolve(strict=False)
        usr_bin_resolved = Path("/usr/bin").resolve(strict=False)
        ok = True
        if self.apply:
            _ensure_dir(dst_dir, 0o700, self.uid, apply=True)

        skip_set = skip_names or set()
        for cur_root, dirnames, filenames in os.walk(src_dir, followlinks=False):
            cur_path = Path(cur_root)
            rel_dir = cur_path.relative_to(src_dir)
            if cur_path == src_dir and skip_set:
                dirnames[:] = [d for d in dirnames if d not in skip_set]
            kept_dirs: list[str] = []
            for dname in dirnames:
                dpath = cur_path / dname
                if dpath.is_symlink():
                    if allow_internal_symlinks:
                        try:
                            resolved_link = dpath.resolve(strict=False)
                            if resolved_link.is_relative_to(src_root_resolved):
                                target_rel = os.readlink(dpath)
                                dst_link = dst_dir / rel_dir / dname
                                if self.apply:
                                    if not dst_link.exists() and not dst_link.is_symlink():
                                        _ensure_dir(dst_link.parent, 0o700, self.uid, apply=True)
                                        os.symlink(target_rel, dst_link)
                                    if allow_prune:
                                        self._prune_files.append(dpath)
                                    self._record("symlink", str(dpath), str(dst_link), "migrated")
                                else:
                                    self._record("symlink", str(dpath), str(dst_link), "planned")
                                continue
                        except OSError:
                            pass
                    self.warnings.append(f"Skipped symlink dir: {dpath}")
                    continue
                if self.apply:
                    _ensure_dir(dst_dir / rel_dir / dname, 0o700, self.uid, apply=True)
                kept_dirs.append(dname)
            dirnames[:] = kept_dirs

            for fname in filenames:
                if any(fname.endswith(s) for s in SQLITE_SIDECARS):
                    stem = fname
                    for s in SQLITE_SIDECARS:
                        if fname.endswith(s):
                            stem = fname[: -len(s)]
                            break
                    if stem.lower().endswith(SQLITE_SUFFIXES) and (cur_path / stem).exists():
                        continue
                fpath = cur_path / fname
                if fpath.is_symlink():
                    allowed_symlink = False
                    if allow_internal_symlinks or allow_venv_symlinks:
                        try:
                            resolved_link = fpath.resolve(strict=False)
                            is_internal = allow_internal_symlinks and resolved_link.is_relative_to(src_root_resolved)
                            is_usr_py = (
                                allow_venv_symlinks
                                and cur_path.name == "bin"
                                and cur_path.parent.name == "venv"
                                and (resolved_link.is_relative_to(usr_bin_resolved) or resolved_link.is_relative_to(Path("/usr/bin")))
                                and fpath.name.startswith("python")
                            )
                            if is_internal or is_usr_py:
                                allowed_symlink = True
                                target_rel = os.readlink(fpath)
                                dst_link = dst_dir / rel_dir / fname
                                if self.apply:
                                    _ensure_dir(dst_link.parent, 0o700, self.uid, apply=True)
                                    if not dst_link.exists() and not dst_link.is_symlink():
                                        os.symlink(target_rel, dst_link)
                                    if allow_prune:
                                        self._prune_files.append(fpath)
                                    self._record("symlink", str(fpath), str(dst_link), "migrated")
                                else:
                                    self._record("symlink", str(fpath), str(dst_link), "planned")
                        except OSError:
                            allowed_symlink = False
                    if not allowed_symlink:
                        self.warnings.append(f"Skipped symlink file: {fpath}")
                    continue
                dst_file = dst_dir / rel_dir / fname
                if not self._migrate_regular_file(
                    fpath,
                    dst_file,
                    mode=file_mode,
                    allow_prune=allow_prune,
                    path_rewrites=path_rewrites,
                ):
                    ok = False
        if ok and allow_prune:
            self._prune_dirs_if_empty.append(src_dir)
        return ok

    def _ensure_generated_compat_symlink(self) -> None:
        legacy_gen = self.legacy_qs_user / "generated"
        target_gen = self.alis_dir / "generated"
        if self.apply:
            _ensure_dir(target_gen, 0o755, self.uid, apply=True)
            _ensure_dir(self.legacy_qs_user, 0o755, self.uid, apply=True)

        if legacy_gen.is_symlink():
            cur_target = os.readlink(legacy_gen)
            if cur_target == COMPAT_GENERATED_TARGET:
                self._record("symlink", str(legacy_gen), str(target_gen), "already_exists")
                return
            if self.apply:
                legacy_gen.unlink()
                os.symlink(COMPAT_GENERATED_TARGET, legacy_gen)
                self._record("symlink", str(legacy_gen), str(target_gen), "updated")
            else:
                self._record("symlink", str(legacy_gen), str(target_gen), "planned_update")
            return

        if legacy_gen.exists():
            # Verify every regular file under legacy_gen exists with identical sha256 in target_gen before replacing with symlink
            all_verified = True
            for cur_root, _, filenames in os.walk(legacy_gen, followlinks=False):
                cur_p = Path(cur_root)
                rel = cur_p.relative_to(legacy_gen)
                for fn in filenames:
                    sf = cur_p / fn
                    if sf.is_symlink():
                        continue
                    df = target_gen / rel / fn
                    if not df.is_file() or _sha256_file(sf) != _sha256_file(df):
                        all_verified = False
                        break
                if not all_verified:
                    break
            if not all_verified and self.apply:
                self.errors.append(f"Refusing to replace {legacy_gen} with symlink: unverified files remain")
                return
            if self.apply:
                shutil.rmtree(legacy_gen)
                os.symlink(COMPAT_GENERATED_TARGET, legacy_gen)
                self._record("symlink", str(legacy_gen), str(target_gen), "migrated")
            else:
                self._record("symlink", str(legacy_gen), str(target_gen), "planned")
            return

        if self.apply:
            os.symlink(COMPAT_GENERATED_TARGET, legacy_gen)
            self._record("symlink", str(legacy_gen), str(target_gen), "created")
        else:
            self._record("symlink", str(legacy_gen), str(target_gen), "planned_create")

    def _normalize_config(self) -> None:
        cfg_path = self.config_home / "alis" / "config.json"
        if not cfg_path.is_file() or cfg_path.is_symlink():
            return
        if not _is_owned_regular(cfg_path, self.uid):
            self.warnings.append(f"Skipped non-owned config.json: {cfg_path}")
            return

        raw_bytes = cfg_path.read_bytes()
        try:
            doc = json.loads(raw_bytes.decode("utf-8"))
        except (UnicodeDecodeError, json.JSONDecodeError) as exc:
            self.errors.append(f"Invalid config.json ({cfg_path}): {exc}")
            return
        if not isinstance(doc, dict):
            self.errors.append(f"config.json root must be object: {cfg_path}")
            return

        changed = False
        notes: list[str] = []

        # C1: todo.backend = "nexus", remove stale todo.nexus.notePath == "00_Capture/08_Todo/Todo.md"
        todo = doc.get("todo")
        if not isinstance(todo, dict):
            todo = {}
            doc["todo"] = todo
            changed = True
        if todo.get("backend") != "nexus":
            todo["backend"] = "nexus"
            changed = True
            notes.append("C1:todo.backend=nexus")
        todo_nexus = todo.get("nexus")
        if isinstance(todo_nexus, dict) and todo_nexus.get("notePath") == OBSOLETE_TODO_NOTE_PATH:
            del todo_nexus["notePath"]
            changed = True
            notes.append("C1:removed_stale_notePath")

        # C3 (Google Calendar): extract calendar.google.clientSecret -> 0o600 credentials file
        cal = doc.get("calendar")
        gcal = cal.get("google") if isinstance(cal, dict) else None
        if isinstance(gcal, dict):
            csec = str(gcal.get("clientSecret") or "").strip()
            cid = str(gcal.get("clientId") or "").strip()
            if csec:
                creds_path = self.planner_dir / "google-calendar-credentials.json"
                if self.apply:
                    existing_creds: dict[str, Any] = {}
                    if creds_path.is_file() and not creds_path.is_symlink():
                        try:
                            existing_creds = json.loads(creds_path.read_text(encoding="utf-8"))
                        except Exception:
                            existing_creds = {}
                    if not isinstance(existing_creds, dict):
                        existing_creds = {}
                    if not str(existing_creds.get("client_secret") or "").strip():
                        existing_creds["client_secret"] = csec
                    if cid and not str(existing_creds.get("client_id") or "").strip():
                        existing_creds["client_id"] = cid
                    _atomic_write_bytes(
                        creds_path,
                        (json.dumps(existing_creds, indent=2, ensure_ascii=False) + "\n").encode("utf-8"),
                        0o600,
                        self.uid,
                    )
                gcal["clientSecret"] = ""
                changed = True
                notes.append("C3:extracted_google_clientSecret")
                self._record("secret_extract", str(cfg_path), str(creds_path), "migrated" if self.apply else "planned")

        # C3 (Clipboard): extract clipboard.pinned -> 0o600 pins.json array (optionally drop sensitive tokens)
        clip = doc.get("clipboard")
        if isinstance(clip, dict) and isinstance(clip.get("pinned"), list) and len(clip["pinned"]) > 0:
            raw_pins = [str(x) for x in clip["pinned"] if x is not None]
            kept_pins: list[str] = []
            dropped_sensitive = 0
            for entry in raw_pins:
                if self.unpin_sensitive and _is_sensitive_pin(entry):
                    dropped_sensitive += 1
                    continue
                if entry and entry not in kept_pins:
                    kept_pins.append(entry)

            pins_path = (self.alis_dir / "clipboard") / "pins.json"
            if self.apply:
                existing_pins: list[str] = []
                if pins_path.is_file() and not pins_path.is_symlink():
                    try:
                        parsed = json.loads(pins_path.read_text(encoding="utf-8"))
                        if isinstance(parsed, list):
                            existing_pins = [str(x) for x in parsed if isinstance(x, str)]
                    except Exception:
                        existing_pins = []
                merged = list(existing_pins)
                for item in kept_pins:
                    if item not in merged:
                        merged.append(item)
                _atomic_write_bytes(
                    pins_path,
                    (json.dumps(merged, ensure_ascii=False, indent=2) + "\n").encode("utf-8"),
                    0o600,
                    self.uid,
                )
            clip["pinned"] = []
            changed = True
            notes.append(f"C3:extracted_clipboard_pins(kept={len(kept_pins)},droppedSensitive={dropped_sensitive})")
            self._record(
                "clipboard_pins",
                str(cfg_path),
                str(pins_path),
                "migrated" if self.apply else "planned",
                kept=len(kept_pins),
                droppedSensitive=dropped_sensitive,
            )

        # C5: integrations.alisIntergration planner=true & local_music=true
        integrations = doc.get("integrations")
        if not isinstance(integrations, dict):
            integrations = {}
            doc["integrations"] = integrations
            changed = True
        alis_int = integrations.get("alisIntergration")
        if not isinstance(alis_int, dict):
            alis_int = {}
            integrations["alisIntergration"] = alis_int
            changed = True
        if alis_int.get("planner") is not True:
            alis_int["planner"] = True
            changed = True
            notes.append("C5:planner=true")
        if alis_int.get("local_music") is not True:
            alis_int["local_music"] = True
            changed = True
            notes.append("C5:local_music=true")

        self.config_summary = {"path": str(cfg_path), "changed": changed, "notes": notes}
        if changed and self.apply:
            mode = stat.S_IMODE(cfg_path.lstat().st_mode) & 0o777
            payload = (json.dumps(doc, indent=4, ensure_ascii=False) + "\n").encode("utf-8")
            _atomic_write_bytes(cfg_path, payload, mode or 0o600, self.uid)

    def _prune_verified_sources(self) -> int:
        if not self.prune_legacy or self.errors:
            return 0
        fw_resolved = self.framework_root.resolve(strict=False)
        removed = 0
        for p in self._prune_files:
            try:
                # Never traverse through a symlinked ancestor (e.g. quickshell/user/generated)
                # or unlink anything inside framework_root.
                if any(parent.is_symlink() for parent in p.parents):
                    continue
                if not p.is_symlink() and p.resolve(strict=False).is_relative_to(fw_resolved):
                    continue
                if p.exists() or p.is_symlink():
                    p.unlink()
                    removed += 1
            except OSError as exc:
                self.warnings.append(f"Could not remove legacy file {p}: {exc}")
        # Prune empty directories bottom-up
        for d in self._prune_dirs_if_empty:
            if not d.is_dir() or d.is_symlink():
                continue
            if any(parent.is_symlink() for parent in d.parents):
                continue
            if d.resolve(strict=False).is_relative_to(fw_resolved):
                continue
            for root_dir, dirnames, filenames in os.walk(d, topdown=False, followlinks=False):
                rp = Path(root_dir)
                if rp.is_symlink() or any(parent.is_symlink() for parent in rp.parents):
                    continue
                try:
                    if not any(rp.iterdir()):
                        rp.rmdir()
                        removed += 1
                except OSError:
                    pass
        return removed

    def run(self) -> dict[str, Any]:
        if self.apply:
            for d, m in (
                (self.framework_root, 0o700),
                (self.alis_dir, 0o700),
                (self.alis_dir / "clipboard", 0o700),
                (self.alis_dir / "generated", 0o755),
                (self.companion_dir, 0o700),
                (self.integration_dir, 0o700),
                (self.nexus_dir, 0o700),
                (self.planner_dir, 0o700),
                (self.local_music_dir, 0o700),
            ):
                _ensure_dir(d, m, self.uid, apply=True)

        # --- 1. Alis runtime state ---
        self._migrate_regular_file(self.legacy_quickshell / "states.json", self.alis_dir / "states.json", mode=0o600)
        for fname in (
            "first_run.txt",
            "notifications.json",
            "battery-history.json",
            "battery-health-history.json",
            "anti-flashbang-memory.json",
            "launcher_frecency.json",
            "desktop-items.json",
            "recorder-status.json",
            "update-state.json",
            "update-snapshot.json",
            "update-status",
            "update.log",
            "shell-update-last-check",
            "gamemode_active",
        ):
            self._migrate_regular_file(self.legacy_qs_user / fname, self.alis_dir / fname, mode=0o600)
        for dname in ("ai", "ai_chats", "screentime", "user_actions", "wallpaper-selector"):
            self._migrate_dir(self.legacy_qs_user / dname, self.alis_dir / dname, file_mode=0o600)

        # quickshell/user/generated -> alis-framework/alis/generated + compat symlink
        if _is_owned_dir(self.legacy_qs_user / "generated", self.uid):
            self._migrate_dir(
                self.legacy_qs_user / "generated",
                self.alis_dir / "generated",
                file_mode=None,
                allow_prune=False,
            )
        self._ensure_generated_compat_symlink()

        for fname in (
            "native-backend",
            "icon-theme-applied",
            "native-bin-dir",
            "equalizer-state.json",
            "equalizer_state.json",
            "topology_sync.json",
            "record-pid",
            "record-target",
        ):
            self._migrate_regular_file(self.legacy_alis / fname, self.alis_dir / fname, mode=0o600)

        if _is_owned_dir(self.legacy_cache_clip, self.uid):
            self._migrate_dir(self.legacy_cache_clip, self.alis_dir / "clipboard", file_mode=0o600)

        # --- 2. Alis-Companion state consolidation ---
        if _is_owned_dir(self.legacy_companion, self.uid):
            mcp_rewrites = (
                (str(self.legacy_companion / "mcp"), str(self.companion_dir / "mcp")),
            )
            self._migrate_dir(
                self.legacy_companion,
                self.companion_dir,
                file_mode=None,
                allow_internal_symlinks=True,
                allow_venv_symlinks=True,
                path_rewrites=mcp_rewrites,
                skip_names={"mcp"},
            )
            if _is_owned_dir(self.legacy_companion / "mcp", self.uid):
                self._migrate_dir(
                    self.legacy_companion / "mcp",
                    self.companion_dir / "mcp",
                    file_mode=None,
                    allow_internal_symlinks=True,
                    allow_venv_symlinks=True,
                    path_rewrites=mcp_rewrites,
                )
            # Rewrite any leftover legacy mcp_servers.json prefixes if destination pre-existed
            mcp_json = self.companion_dir / "mcp_servers.json"
            if self.apply and _is_owned_regular(mcp_json, self.uid):
                raw_mcp = mcp_json.read_bytes()
                old_b = str(self.legacy_companion / "mcp").encode("utf-8")
                new_b = str(self.companion_dir / "mcp").encode("utf-8")
                if old_b in raw_mcp:
                    _atomic_write_bytes(mcp_json, raw_mcp.replace(old_b, new_b), 0o600, self.uid)
            # Enforce 0o600 on top-level companion JSON/DB state files
            if self.apply and self.companion_dir.is_dir():
                for child in self.companion_dir.iterdir():
                    if child.is_file() and not child.is_symlink() and child.suffix.lower() in (".json", ".db", ".sqlite", ".sqlite3"):
                        os.chmod(child, 0o600)

        self._migrate_sqlite(self.legacy_alis / "aqua" / "chat.sqlite3", self.companion_dir / "chat.sqlite3")
        self._migrate_sqlite(self.legacy_alis / "aqua" / "memory.sqlite3", self.companion_dir / "memory.sqlite3")
        self._migrate_sqlite(self.legacy_alis / "companion" / "pocket.sqlite3", self.companion_dir / "pocket.sqlite3")
        self._migrate_regular_file(
            self.legacy_alis / "companion" / "pocket-pins.json",
            self.companion_dir / "pocket-pins.json",
            mode=0o600,
        )
        self._migrate_dir(self.legacy_alis / "companion" / "pocket-snippets", self.companion_dir / "pocket-snippets", file_mode=0o600)
        self._migrate_sqlite(self.legacy_qs_user / "nexus_rag.db", self.companion_dir / "nexus_rag.db")
        self._migrate_dir(self.legacy_qs_user / "nexus_rag_manifests", self.companion_dir / "nexus_rag_manifests", file_mode=0o600)

        # --- 3. Alis-Intergration state ---
        for fname in (
            "nexus_workspace.json",
            "nexus_vault_cache.json",
            "nexus_vault_cache.json.summary.json",
            "nexus_vault_cache.json.ui.json",
        ):
            self._migrate_regular_file(self.legacy_qs_user / fname, self.nexus_dir / fname, mode=0o600)

        for fname in (
            "google-calendar-tokens.json",
            "google-calendar-cache.json",
            "google-calendar-sync-map.json",
            "google-calendar-credentials.json",
            "google-local-events-snapshot.json",
            "calendar-sync-cache.json",
        ):
            self._migrate_regular_file(self.legacy_qs_user / fname, self.planner_dir / fname, mode=0o600)

        if _is_owned_dir(self.legacy_qs_user, self.uid):
            for p in sorted(self.legacy_qs_user.glob("local-music-*.json")):
                self._migrate_regular_file(p, self.local_music_dir / p.name, mode=0o600)

        # --- 4. Config sanitization (C1, C3, C5) ---
        self._normalize_config()

        pruned_count = self._prune_verified_sources()
        pending_count = sum(1 for a in self.actions if str(a.get("status", "")).startswith("planned")) + (
            1 if (not self.apply and self.config_summary.get("changed")) else 0
        )

        receipt = {
            "schemaVersion": 1,
            "mode": "apply" if self.apply else "dry-run",
            "ok": len(self.errors) == 0,
            "frameworkRoot": str(self.framework_root),
            "pendingActions": pending_count,
            "migratedCount": sum(1 for a in self.actions if str(a.get("status", "")).startswith("migrated") or a.get("status") == "created"),
            "alreadyExistsCount": sum(1 for a in self.actions if a.get("status") == "already_exists"),
            "prunedCount": pruned_count,
            "configSummary": self.config_summary,
            "warnings": self.warnings,
            "errors": self.errors,
        }

        if self.apply and len(self.errors) == 0:
            receipt_path = self.framework_root / "migration-state-v1.json"
            _atomic_write_bytes(
                receipt_path,
                (json.dumps(receipt, indent=2, ensure_ascii=False) + "\n").encode("utf-8"),
                0o600,
                self.uid,
            )

        receipt["actions"] = self.actions
        return receipt


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Stage 1 Alis-Framework state unification migrator")
    mode_grp = parser.add_mutually_exclusive_group()
    mode_grp.add_argument("--dry-run", action="store_true", help="Inspect without writing")
    mode_grp.add_argument("--apply", action="store_true", help="Apply verified state migration")
    parser.add_argument("--prune-legacy", action="store_true", help="Remove verified legacy copies after migration")
    parser.add_argument("--unpin-sensitive", action="store_true", help="Drop token/secret-like entries from clipboard pins")
    parser.add_argument("--state-home", default="", help="Override XDG_STATE_HOME")
    parser.add_argument("--config-home", default="", help="Override XDG_CONFIG_HOME")
    parser.add_argument("--cache-home", default="", help="Override XDG_CACHE_HOME")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")
    args = parser.parse_args(argv)

    state_home = Path(
        args.state_home or os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local" / "state")
    ).expanduser()
    config_home = Path(
        args.config_home or os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config")
    ).expanduser()
    cache_home = Path(
        args.cache_home or os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")
    ).expanduser()

    migrator = Migrator(
        state_home=state_home,
        config_home=config_home,
        cache_home=cache_home,
        apply=bool(args.apply),
        prune_legacy=bool(args.prune_legacy),
        unpin_sensitive=bool(args.unpin_sensitive),
    )
    report = migrator.run()
    if args.json:
        sys.stdout.write(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    else:
        print(
            f"[migrate-state-framework] mode={report['mode']} ok={report['ok']} "
            f"migrated={report['migratedCount']} existing={report['alreadyExistsCount']} "
            f"pending={report['pendingActions']} pruned={report['prunedCount']} "
            f"warnings={len(report['warnings'])} errors={len(report['errors'])}"
        )
        for err in report["errors"]:
            print(f"  ERROR: {err}", file=sys.stderr)
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
