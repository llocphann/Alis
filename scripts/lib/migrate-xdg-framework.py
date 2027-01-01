#!/usr/bin/env python3
"""Idempotent Stage 2 (Option 1) XDG root unifier for Alis-Framework.

Consolidates remaining config, data, cache, venv, and nexus_history roots under
$XDG_{CONFIG,DATA,CACHE,STATE}_HOME/alis-framework/{alis,alis-companion,alis-intergration}/
with same-FS atomic os.replace() inode preservation, relative compatibility symlinks
for Alis config/data & Companion config ONLY (no symlinks at share/alis-companion or
share/alis-intergration to preserve API 1 security guards), .desktop / registry / venv
path rewriting, and anti-symlink-traversal protection.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import sys
import tempfile
from typing import Any


INTEGRATION_CACHE_ITEMS = frozenset({
    "tools",
    "files-doc-preview",
    "files-thumbnails",
    "music-covers",
    "nexus-pdf",
    "sr-tts",
    "alis-files-build.sha256",
    "local-music-build.sha256",
    "spaced-repetition-lexicon.json",
    "essential4000-enrich-cache.json",
})

COMPANION_CACHE_ITEMS = frozenset({"companion"})

EXCLUDED_CARGO_CACHE_DIRS = frozenset({
    "cargo-target",
    "alis-files-target",
    "local-music-target",
    "nexus-target",
})

STALE_COMPANION_LOOSE_ITEMS = (
    "AlisOutput.qml",
    "AlisSession.qml",
    "LICENSE",
    "manifest.json",
    "modules",
    "native",
    "qmldir",
    "README.md",
    "scripts",
    "services",
)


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


def _assert_safe_dir_chain(base: Path, rel_parts: tuple[str, ...], uid: int, *, create: bool, mode: int = 0o755) -> None:
    if base.is_symlink():
        raise OSError(f"Refusing symlink XDG root: {base}")
    cur = base
    for part in rel_parts:
        cur = cur / part
        if cur.is_symlink():
            raise OSError(f"Refusing symlink path component: {cur}")
        if cur.exists():
            if not _is_owned_dir(cur, uid):
                raise OSError(f"Unsafe non-directory or unowned path: {cur}")
        elif create:
            cur.mkdir(mode=mode, exist_ok=True)
            st = cur.lstat()
            if not stat.S_ISDIR(st.st_mode) or st.st_uid != uid:
                raise OSError(f"Unsafe created directory: {cur}")


def _atomic_write_bytes(path: Path, data: bytes, mode: int, uid: int) -> None:
    if path.is_symlink():
        raise OSError(f"Refusing symlink write target: {path}")
    if path.parent.is_symlink() or not _is_owned_dir(path.parent, uid):
        raise OSError(f"Unsafe parent directory for {path}")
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


def _read_regular_nofollow(path: Path) -> bytes:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW)
    try:
        chunks: list[bytes] = []
        while True:
            chunk = os.read(fd, 65536)
            if not chunk:
                break
            chunks.append(chunk)
        return b"".join(chunks)
    finally:
        os.close(fd)


class Stage2Migrator:
    def __init__(
        self,
        *,
        config_home: Path,
        data_home: Path,
        cache_home: Path,
        state_home: Path,
        apply: bool,
        prune_legacy: bool,
    ) -> None:
        self.raw_config_home = config_home
        self.raw_data_home = data_home
        self.raw_cache_home = cache_home
        self.raw_state_home = state_home

        self.config_home = config_home.resolve(strict=False)
        self.data_home = data_home.resolve(strict=False)
        self.cache_home = cache_home.resolve(strict=False)
        self.state_home = state_home.resolve(strict=False)

        self.apply = apply
        self.prune_legacy = prune_legacy and apply
        self.uid = os.getuid()

        self.fw_config = self.config_home / "alis-framework"
        self.fw_data = self.data_home / "alis-framework"
        self.fw_cache = self.cache_home / "alis-framework"
        self.fw_state = self.state_home / "alis-framework"

        self.actions: list[dict[str, Any]] = []
        self.warnings: list[str] = []
        self.errors: list[str] = []

    def _record(self, kind: str, src: str, dst: str, status: str, **extra: Any) -> None:
        entry: dict[str, Any] = {"kind": kind, "src": src, "dst": dst, "status": status}
        if extra:
            entry.update(extra)
        self.actions.append(entry)

    def _prefix_pairs(self, old_rel: Path, new_rel: Path) -> list[tuple[str, str]]:
        pairs: list[tuple[str, str]] = []
        seen: set[tuple[str, str]] = set()
        for old_p, new_p in ((old_rel, new_rel),):
            for o, n in (
                (str(old_p), str(new_p)),
                (str(old_p.resolve(strict=False)), str(new_p.resolve(strict=False))),
            ):
                if o != n and (o, n) not in seen:
                    seen.add((o, n))
                    pairs.append((o, n))
        return pairs

    def _ensure_chain(self, root: Path, parts: tuple[str, ...], mode: int = 0o755) -> bool:
        try:
            _assert_safe_dir_chain(root, parts, self.uid, create=self.apply, mode=mode)
            return True
        except OSError as exc:
            self.errors.append(str(exc))
            return False

    def _move_file_safe(self, src: Path, dst: Path, *, mode: int | None = None) -> bool:
        if src.is_symlink():
            self.warnings.append(f"Skipped symlink source file: {src}")
            return True
        if not _is_owned_regular(src, self.uid):
            return True
        if dst.is_symlink():
            self.errors.append(f"Unsafe symlink file destination: {dst}")
            return False
        if dst.exists():
            if not _is_owned_regular(dst, self.uid):
                self.errors.append(f"Unsafe existing non-regular destination: {dst}")
                return False
            matched = _sha256_file(src) == _sha256_file(dst)
            self._record("file", str(src), str(dst), "already_exists", sha256Match=matched)
            if not matched:
                self.warnings.append(f"Conflicting file kept at {src} (differs from {dst})")
            elif self.prune_legacy:
                src.unlink(missing_ok=True)
            return True
        if not self.apply:
            self._record("file", str(src), str(dst), "planned")
            return True
        target_mode = mode if mode is not None else (stat.S_IMODE(src.lstat().st_mode) & 0o777)
        try:
            if src.parent.stat().st_dev == dst.parent.stat().st_dev:
                os.replace(src, dst)
                os.chmod(dst, target_mode)
                self._record("file", str(src), str(dst), "migrated", atomic=True)
                return True
        except OSError:
            pass
        src_hash = _sha256_file(src)
        data = _read_regular_nofollow(src)
        _atomic_write_bytes(dst, data, target_mode, self.uid)
        if _sha256_file(dst) != src_hash:
            self.errors.append(f"SHA-256 mismatch migrating {src} -> {dst}")
            return False
        src.unlink(missing_ok=True)
        self._record("file", str(src), str(dst), "migrated", atomic=False)
        return True

    def _copy_merge_tree(
        self,
        src_dir: Path,
        dst_dir: Path,
        *,
        skip_names: frozenset[str] = frozenset(),
        allow_internal_symlinks: bool = True,
        allow_external_symlinks: bool = False,
        prune_src: bool = False,
    ) -> bool:
        if not _is_owned_dir(src_dir, self.uid):
            return True
        if dst_dir.is_symlink():
            self.errors.append(f"Unsafe symlink destination directory: {dst_dir}")
            return False
        if not dst_dir.exists() and not skip_names:
            if not self.apply:
                self._record("dir", str(src_dir), str(dst_dir), "planned", method="rename")
                return True
            dst_dir.parent.mkdir(parents=True, exist_ok=True)
            try:
                os.replace(src_dir, dst_dir)
                self._record("dir", str(src_dir), str(dst_dir), "migrated", method="rename")
                return True
            except OSError:
                pass

        if self.apply:
            dst_dir.mkdir(parents=True, exist_ok=True)
        src_root_resolved = src_dir.resolve(strict=False)
        ok = True
        entries = sorted(src_dir.iterdir(), key=lambda p: p.name)
        for entry in entries:
            if entry.name in skip_names:
                continue
            target = dst_dir / entry.name
            if entry.is_symlink():
                if not allow_internal_symlinks and not allow_external_symlinks:
                    self.warnings.append(f"Skipped symlink during merge: {entry}")
                    continue
                raw_link = os.readlink(entry)
                if not allow_external_symlinks:
                    resolved_link = (entry.parent / raw_link).resolve(strict=False)
                    if os.path.isabs(raw_link) or not resolved_link.is_relative_to(src_root_resolved):
                        # Preserve relative compat links only if explicitly allowed; skip external escapes
                        if not raw_link.startswith("/usr/"):
                            self.warnings.append(f"Skipped external symlink during merge: {entry} -> {raw_link}")
                            continue
                if target.exists() or target.is_symlink():
                    self._record("symlink", str(entry), str(target), "already_exists")
                    if prune_src and self.apply:
                        entry.unlink(missing_ok=True)
                elif not self.apply:
                    self._record("symlink", str(entry), str(target), "planned", target=raw_link)
                else:
                    target.symlink_to(raw_link)
                    self._record("symlink", str(entry), str(target), "migrated", target=raw_link)
                    if prune_src:
                        entry.unlink(missing_ok=True)
            elif _is_owned_dir(entry, self.uid):
                if target.is_symlink():
                    self.errors.append(f"Unsafe symlink subdir destination: {target}")
                    ok = False
                    continue
                if not self._copy_merge_tree(
                    entry,
                    target,
                    allow_internal_symlinks=allow_internal_symlinks,
                    allow_external_symlinks=allow_external_symlinks,
                    prune_src=prune_src,
                ):
                    ok = False
            elif _is_owned_regular(entry, self.uid):
                if not self._move_file_safe(entry, target):
                    ok = False
        if prune_src and self.apply and ok and not skip_names:
            try:
                if src_dir.is_dir() and not src_dir.is_symlink() and not any(src_dir.iterdir()):
                    src_dir.rmdir()
            except OSError:
                pass
        return ok

    def _move_dir_with_compat(
        self,
        src: Path,
        dst_root: Path,
        dst_rel: tuple[str, ...],
        *,
        compat_target: str | None = None,
        allow_external_symlinks: bool = False,
        dir_mode: int = 0o755,
    ) -> bool:
        dst = dst_root.joinpath(*dst_rel)
        if not self._ensure_chain(dst_root, dst_rel[:-1], mode=dir_mode):
            return False
        if dst.is_symlink():
            self.errors.append(f"Refusing symlink destination directory: {dst}")
            return False

        # Case A: src is already a compat symlink
        if src.is_symlink():
            actual = os.readlink(src)
            if compat_target and actual == compat_target:
                self._record("compat_symlink", str(src), compat_target, "already_exists")
                return True
            if compat_target:
                self.warnings.append(f"Unexpected symlink at {src} -> {actual}")
            return True

        # Case B: real src exists
        if _is_owned_dir(src, self.uid):
            if not dst.exists():
                if not self.apply:
                    self._record("dir", str(src), str(dst), "planned", method="rename")
                    if compat_target:
                        self._record("compat_symlink", str(src), compat_target, "planned")
                    return True
                try:
                    os.replace(src, dst)
                    self._record("dir", str(src), str(dst), "migrated", method="rename")
                except OSError:
                    if not self._copy_merge_tree(
                        src,
                        dst,
                        allow_internal_symlinks=True,
                        allow_external_symlinks=allow_external_symlinks,
                        prune_src=True,
                    ):
                        return False
            else:
                if not _is_owned_dir(dst, self.uid):
                    self.errors.append(f"Destination exists and is not an owned directory: {dst}")
                    return False
                if not self.apply:
                    if any(src.iterdir()):
                        self._record("dir", str(src), str(dst), "planned", method="merge")
                    elif compat_target is None:
                        self._record("dir", str(src), str(dst), "planned", method="cleanup_empty")
                    if compat_target:
                        self._record("compat_symlink", str(src), compat_target, "planned")
                    return True
                if not self._copy_merge_tree(
                    src,
                    dst,
                    allow_internal_symlinks=True,
                    allow_external_symlinks=allow_external_symlinks,
                    prune_src=True,
                ):
                    return False
                if _is_owned_dir(src, self.uid):
                    if compat_target:
                        self.warnings.append(f"Conflicting files prevent compat symlink at {src}; remaining items kept in {src}")
                    elif any(src.iterdir()):
                        self.warnings.append(f"Conflicting files kept in legacy directory {src}")

        # Ensure compat symlink if requested and dst exists
        if compat_target and dst.exists() and _is_owned_dir(dst, self.uid):
            if not src.exists() and not src.is_symlink():
                if not self.apply:
                    self._record("compat_symlink", str(src), compat_target, "planned")
                else:
                    src.symlink_to(compat_target)
                    self._record("compat_symlink", str(src), compat_target, "created")
        return True

    def _rewrite_text_file(self, path: Path, replacements: list[tuple[str, str]], *, label: str) -> bool:
        if path.is_symlink():
            self.warnings.append(f"Skipped symlink {label}: {path}")
            return True
        if not _is_owned_regular(path, self.uid):
            return True
        try:
            raw = _read_regular_nofollow(path)
        except OSError as exc:
            self.errors.append(f"Failed reading {label} {path}: {exc}")
            return False
        if b"\x00" in raw[:8192]:
            return True
        try:
            text = raw.decode("utf-8")
        except UnicodeDecodeError:
            return True
        updated = text
        for old_s, new_s in replacements:
            if old_s and old_s != new_s and old_s in updated:
                updated = updated.replace(old_s, new_s)
        if updated == text:
            return True
        if not self.apply:
            self._record("rewrite", str(path), str(path), "planned", kindLabel=label)
            return True
        mode = stat.S_IMODE(path.lstat().st_mode) & 0o777
        try:
            _atomic_write_bytes(path, updated.encode("utf-8"), mode, self.uid)
        except OSError as exc:
            self.errors.append(f"Failed writing {label} {path}: {exc}")
            return False
        self._record("rewrite", str(path), str(path), "migrated", kindLabel=label)
        return True

    def _rewrite_venv_paths(self, venv_dir: Path, replacements: list[tuple[str, str]], *, label: str) -> bool:
        if not _is_owned_dir(venv_dir, self.uid):
            return True
        ok = True
        cfg = venv_dir / "pyvenv.cfg"
        if cfg.is_file():
            ok = self._rewrite_text_file(cfg, replacements, label=f"{label}:pyvenv.cfg") and ok
        bin_dir = venv_dir / "bin"
        if _is_owned_dir(bin_dir, self.uid):
            for child in sorted(bin_dir.iterdir(), key=lambda p: p.name):
                if _is_owned_regular(child, self.uid):
                    ok = self._rewrite_text_file(child, replacements, label=f"{label}:bin/{child.name}") and ok
        return ok

    def _cleanup_stale_companion_loose(self, comp_root: Path) -> None:
        if not _is_owned_dir(comp_root, self.uid) or not _is_owned_dir(comp_root / "releases", self.uid):
            return
        for name in STALE_COMPANION_LOOSE_ITEMS:
            target = comp_root / name
            if not target.exists() and not target.is_symlink():
                continue
            if not self.apply:
                self._record("cleanup_stale_loose", str(target), "", "planned")
                continue
            try:
                if target.is_symlink() or target.is_file():
                    target.unlink(missing_ok=True)
                elif target.is_dir():
                    shutil.rmtree(target)
                self._record("cleanup_stale_loose", str(target), "", "cleaned")
            except OSError as exc:
                self.errors.append(f"Failed cleaning stale Companion item {target}: {exc}")

    def _migrate_kde_matugen_wrapper(self, path: Path) -> bool:
        if path.is_symlink():
            self.warnings.append(f"Skipped symlink matugen-wrapper: {path}")
            return True
        if not _is_owned_regular(path, self.uid):
            return True
        try:
            text = _read_regular_nofollow(path).decode("utf-8")
        except (OSError, UnicodeDecodeError) as exc:
            self.errors.append(f"Failed reading matugen-wrapper {path}: {exc}")
            return False
        updated = text
        old_color_line = 'color=$(tr -d \'\\n\' < "$XDG_STATE_HOME/quickshell/user/generated/color.txt")'
        new_color_block = (
            '_color_file="$XDG_STATE_HOME/alis-framework/alis/generated/color.txt"\n'
            '[[ -f "$_color_file" ]] || _color_file="$XDG_STATE_HOME/quickshell/user/generated/color.txt"\n'
            'color=$(tr -d \'\\n\' < "$_color_file")'
        )
        if old_color_line in updated:
            updated = updated.replace(old_color_line, new_color_block)
        if "scheme-expressive)" in updated and "scheme-gradient" not in updated:
            updated = updated.replace("scheme-expressive)", "scheme-expressive|scheme-gradient)")
        old_activate = 'source "$(eval echo ${ALIS_VENV:-$ILLOGICAL_IMPULSE_VIRTUAL_ENV})/bin/activate"'
        new_activate = (
            '_venv="${ALIS_VENV:-${ILLOGICAL_IMPULSE_VIRTUAL_ENV:-}}"\n'
            '[[ -n "$_venv" ]] && _venv="${_venv/#\\~/$HOME}"\n'
            '_venv="${_venv//\\$HOME/$HOME}"\n'
            'if [[ -z "$_venv" || ! -f "$_venv/bin/activate" ]]; then\n'
            '    if [[ -f "$XDG_STATE_HOME/alis-framework/alis/.venv/bin/activate" ]]; then\n'
            '        _venv="$XDG_STATE_HOME/alis-framework/alis/.venv"\n'
            '    elif [[ -f "$XDG_STATE_HOME/quickshell/.venv/bin/activate" ]]; then\n'
            '        _venv="$XDG_STATE_HOME/quickshell/.venv"\n'
            '    fi\n'
            'fi\n'
            'if [[ -n "$_venv" && -f "$_venv/bin/activate" ]]; then\n'
            '    source "$_venv/bin/activate"\n'
            'fi'
        )
        if old_activate in updated:
            updated = updated.replace(old_activate, new_activate)
        if updated == text:
            return True
        if not self.apply:
            self._record("rewrite", str(path), str(path), "planned", kindLabel="matugen-wrapper")
            return True
        mode = stat.S_IMODE(path.lstat().st_mode) & 0o777
        try:
            _atomic_write_bytes(path, updated.encode("utf-8"), mode, self.uid)
        except OSError as exc:
            self.errors.append(f"Failed writing matugen-wrapper {path}: {exc}")
            return False
        self._record("rewrite", str(path), str(path), "migrated", kindLabel="matugen-wrapper")
        return True

    def run(self) -> dict[str, Any]:
        for raw_root in (self.raw_config_home, self.raw_data_home, self.raw_cache_home, self.raw_state_home):
            if raw_root.is_symlink():
                self.errors.append(f"Refusing symlink XDG root: {raw_root}")
        if self.errors:
            return {
                "schemaVersion": 2,
                "mode": "apply" if self.apply else "dry-run",
                "ok": False,
                "roots": {
                    "config": str(self.fw_config),
                    "data": str(self.fw_data),
                    "cache": str(self.fw_cache),
                    "state": str(self.fw_state),
                },
                "pendingActions": 0,
                "migratedCount": 0,
                "alreadyExistsCount": 0,
                "warnings": self.warnings,
                "errors": self.errors,
                "actions": self.actions,
            }
        # 1. XDG_CONFIG_HOME/alis-framework/{alis,alis-companion,alis-intergration}/
        if self._ensure_chain(self.config_home, ("alis-framework",)):
            self._move_dir_with_compat(
                self.config_home / "alis",
                self.config_home,
                ("alis-framework", "alis"),
                compat_target="alis-framework/alis",
                allow_external_symlinks=True,
            )
            self._move_dir_with_compat(
                self.config_home / "alis-companion",
                self.config_home,
                ("alis-framework", "alis-companion"),
                compat_target="alis-framework/alis-companion",
            )
            if self._ensure_chain(self.config_home, ("alis-framework", "alis-intergration")):
                files_cfg_dst = self.fw_config / "alis-intergration" / "alis-files.json"
                files_cfg_src = self.fw_config / "alis" / "alis-files.json"
                if not files_cfg_src.exists() and _is_owned_dir(self.config_home / "alis", self.uid):
                    files_cfg_src = self.config_home / "alis" / "alis-files.json"
                if files_cfg_src.exists():
                    self._move_file_safe(files_cfg_src, files_cfg_dst, mode=0o644)

        # 2. XDG_DATA_HOME/alis-framework/{alis,alis-companion,alis-intergration}/
        if self._ensure_chain(self.data_home, ("alis-framework",)):
            # 2a. Alis data (atomic os.replace preserves open AppImage inodes) + compat symlink
            self._move_dir_with_compat(
                self.data_home / "alis",
                self.data_home,
                ("alis-framework", "alis"),
                compat_target="alis-framework/alis",
                allow_external_symlinks=True,
            )

            app_repls = self._prefix_pairs(
                self.raw_data_home / "alis" / "applications",
                self.raw_data_home / "alis-framework" / "alis" / "applications",
            ) + self._prefix_pairs(
                self.data_home / "alis" / "applications",
                self.data_home / "alis-framework" / "alis" / "applications",
            )
            # Rewrite desktop files + registry.json + operation-status.json
            apps_desktop_dir = self.data_home / "applications"
            if _is_owned_dir(apps_desktop_dir, self.uid):
                for df in sorted(apps_desktop_dir.glob("alis-app-*.desktop")):
                    self._rewrite_text_file(df, app_repls, label="portable-app-desktop")
            apps_state_dir = self.fw_data / "alis" / "applications"
            if not apps_state_dir.exists() and _is_owned_dir(self.data_home / "alis" / "applications", self.uid):
                apps_state_dir = self.data_home / "alis" / "applications"
            for meta_name in ("registry.json", "operation-status.json"):
                meta_path = apps_state_dir / meta_name
                if meta_path.is_file():
                    self._rewrite_text_file(meta_path, app_repls, label=meta_name)

            # Rewrite wallfx-venv
            wallfx_venv_repls = self._prefix_pairs(
                self.raw_data_home / "alis" / "wallfx-venv",
                self.raw_data_home / "alis-framework" / "alis" / "wallfx-venv",
            ) + self._prefix_pairs(
                self.data_home / "alis" / "wallfx-venv",
                self.data_home / "alis-framework" / "alis" / "wallfx-venv",
            )
            wallfx_venv_dir = self.fw_data / "alis" / "wallfx-venv" / "venv"
            if not wallfx_venv_dir.exists() and _is_owned_dir(self.data_home / "alis" / "wallfx-venv" / "venv", self.uid):
                wallfx_venv_dir = self.data_home / "alis" / "wallfx-venv" / "venv"
            self._rewrite_venv_paths(wallfx_venv_dir, wallfx_venv_repls, label="wallfx-venv")

            # 2b. Alis-Companion data (NO compat symlink!)
            self._move_dir_with_compat(
                self.data_home / "alis-companion",
                self.data_home,
                ("alis-framework", "alis-companion"),
                compat_target=None,
                allow_external_symlinks=True,
            )
            comp_root = self.fw_data / "alis-companion"
            if not comp_root.exists() and _is_owned_dir(self.data_home / "alis-companion", self.uid):
                comp_root = self.data_home / "alis-companion"
            self._cleanup_stale_companion_loose(comp_root)
            tr_repls = self._prefix_pairs(
                self.raw_data_home / "alis-companion" / "thinking-router",
                self.raw_data_home / "alis-framework" / "alis-companion" / "thinking-router",
            ) + self._prefix_pairs(
                self.data_home / "alis-companion" / "thinking-router",
                self.data_home / "alis-framework" / "alis-companion" / "thinking-router",
            )
            tr_venv_dir = comp_root / "thinking-router" / "venv"
            self._rewrite_venv_paths(tr_venv_dir, tr_repls, label="thinking-router-venv")

            # 2c. Alis-Intergration data (NO compat symlink!)
            self._move_dir_with_compat(
                self.data_home / "alis-intergration",
                self.data_home,
                ("alis-framework", "alis-intergration"),
                compat_target=None,
                allow_external_symlinks=True,
            )

        # 3. XDG_CACHE_HOME/alis-framework/{alis,alis-companion,alis-intergration}/
        if self._ensure_chain(self.cache_home, ("alis-framework",)):
            legacy_cache_alis = self.cache_home / "alis"
            if _is_owned_dir(legacy_cache_alis, self.uid):
                for item in sorted(legacy_cache_alis.iterdir(), key=lambda p: p.name):
                    if item.name in EXCLUDED_CARGO_CACHE_DIRS:
                        continue
                    if item.name in COMPANION_CACHE_ITEMS:
                        # ~/.cache/alis/companion/* -> ~/.cache/alis-framework/alis-companion/*
                        if _is_owned_dir(item, self.uid):
                            self._move_dir_with_compat(
                                item,
                                self.cache_home,
                                ("alis-framework", "alis-companion"),
                                compat_target=None,
                            )
                        continue
                    if item.name in INTEGRATION_CACHE_ITEMS:
                        if self._ensure_chain(self.cache_home, ("alis-framework", "alis-intergration")):
                            dst_item = self.fw_cache / "alis-intergration" / item.name
                            if _is_owned_dir(item, self.uid):
                                self._move_dir_with_compat(
                                    item,
                                    self.cache_home,
                                    ("alis-framework", "alis-intergration", item.name),
                                    compat_target=None,
                                    allow_external_symlinks=True,
                                )
                            elif _is_owned_regular(item, self.uid):
                                self._move_file_safe(item, dst_item)
                        continue
                    # Remaining cache/alis entries belong to Alis core
                    if self._ensure_chain(self.cache_home, ("alis-framework", "alis")):
                        dst_item = self.fw_cache / "alis" / item.name
                        if _is_owned_dir(item, self.uid):
                            self._move_dir_with_compat(
                                item,
                                self.cache_home,
                                ("alis-framework", "alis", item.name),
                                compat_target=None,
                                allow_external_symlinks=True,
                            )
                        elif _is_owned_regular(item, self.uid):
                            self._move_file_safe(item, dst_item)
                if self.apply:
                    try:
                        if legacy_cache_alis.is_dir() and not legacy_cache_alis.is_symlink() and not any(legacy_cache_alis.iterdir()):
                            legacy_cache_alis.rmdir()
                    except OSError:
                        pass

        # 4. XDG_STATE_HOME/alis-framework/: .venv & nexus_history/
        if self._ensure_chain(self.state_home, ("alis-framework",), mode=0o700):
            # 4a. Choice 3: Move quickshell/.venv -> alis-framework/alis/.venv
            if self._ensure_chain(self.state_home, ("alis-framework", "alis"), mode=0o700):
                self._move_dir_with_compat(
                    self.state_home / "quickshell" / ".venv",
                    self.state_home,
                    ("alis-framework", "alis", ".venv"),
                    compat_target=None,
                    allow_external_symlinks=True,
                    dir_mode=0o700,
                )
            venv_repls = self._prefix_pairs(
                self.raw_state_home / "quickshell" / ".venv",
                self.raw_state_home / "alis-framework" / "alis" / ".venv",
            ) + self._prefix_pairs(
                self.state_home / "quickshell" / ".venv",
                self.state_home / "alis-framework" / "alis" / ".venv",
            ) + [
                ("$HOME/.local/state/quickshell/.venv", "$HOME/.local/state/alis-framework/alis/.venv"),
                ("~/.local/state/quickshell/.venv", "~/.local/state/alis-framework/alis/.venv"),
            ]
            active_venv = self.fw_state / "alis" / ".venv"
            if not active_venv.exists() and _is_owned_dir(self.state_home / "quickshell" / ".venv", self.uid):
                active_venv = self.state_home / "quickshell" / ".venv"
            self._rewrite_venv_paths(active_venv, venv_repls, label="alis-venv")

            env_candidates: list[Path] = []
            for d, pat in (
                (self.config_home / "niri" / "config.d", "*.kdl"),
                (self.config_home / "fish" / "conf.d", "*.fish"),
                (self.config_home / "environment.d", "*.conf"),
            ):
                if _is_owned_dir(d, self.uid):
                    env_candidates.extend(sorted(d.glob(pat)))
            env_candidates.extend((
                self.config_home / "niri" / "config.kdl",
                self.config_home.parent / ".bashrc",
                self.config_home.parent / ".zshrc",
            ))
            for env_cfg in env_candidates:
                if env_cfg.is_file():
                    self._rewrite_text_file(env_cfg, venv_repls, label="env-config")

            matugen_wrapper = self.config_home / "matugen" / "templates" / "kde" / "kde-material-you-colors-wrapper.sh"
            if matugen_wrapper.exists() or matugen_wrapper.is_symlink():
                self._migrate_kde_matugen_wrapper(matugen_wrapper)

            # 4b. Move quickshell/user/nexus_history -> alis-framework/alis-intergration/nexus/history
            if self._ensure_chain(self.state_home, ("alis-framework", "alis-intergration", "nexus"), mode=0o700):
                self._move_dir_with_compat(
                    self.state_home / "quickshell" / "user" / "nexus_history",
                    self.state_home,
                    ("alis-framework", "alis-intergration", "nexus", "history"),
                    compat_target=None,
                    dir_mode=0o700,
                )

        # Verify API 1 no-symlink invariant on share/alis-{companion,intergration}
        for no_link_name in ("alis-companion", "alis-intergration"):
            p = self.data_home / no_link_name
            if p.is_symlink():
                self.errors.append(f"API 1 violation: symlink present at {p}")

        pending_count = sum(1 for a in self.actions if str(a.get("status", "")).startswith("planned"))
        receipt: dict[str, Any] = {
            "schemaVersion": 2,
            "mode": "apply" if self.apply else "dry-run",
            "ok": len(self.errors) == 0,
            "roots": {
                "config": str(self.fw_config),
                "data": str(self.fw_data),
                "cache": str(self.fw_cache),
                "state": str(self.fw_state),
            },
            "pendingActions": pending_count,
            "migratedCount": sum(
                1 for a in self.actions
                if a.get("status") in ("migrated", "created", "cleaned")
            ),
            "alreadyExistsCount": sum(1 for a in self.actions if a.get("status") == "already_exists"),
            "warnings": self.warnings,
            "errors": self.errors,
        }

        if self.apply and len(self.errors) == 0:
            if self._ensure_chain(self.state_home, ("alis-framework",), mode=0o700):
                receipt_path = self.fw_state / "migration-xdg-v2.json"
                _atomic_write_bytes(
                    receipt_path,
                    (json.dumps(receipt, indent=2, ensure_ascii=False) + "\n").encode("utf-8"),
                    0o600,
                    self.uid,
                )

        receipt["actions"] = self.actions
        return receipt


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Stage 2 Alis-Framework XDG unification migrator")
    mode_grp = parser.add_mutually_exclusive_group()
    mode_grp.add_argument("--dry-run", action="store_true", help="Inspect without writing")
    mode_grp.add_argument("--apply", action="store_true", help="Apply Stage 2 XDG unification")
    parser.add_argument("--prune-legacy", action="store_true", help="Prune duplicate legacy files after verified copy")
    parser.add_argument("--config-home", default="", help="Override XDG_CONFIG_HOME")
    parser.add_argument("--data-home", default="", help="Override XDG_DATA_HOME")
    parser.add_argument("--cache-home", default="", help="Override XDG_CACHE_HOME")
    parser.add_argument("--state-home", default="", help="Override XDG_STATE_HOME")
    parser.add_argument("--json", action="store_true", help="Emit JSON output")
    args = parser.parse_args(argv)

    config_home = Path(args.config_home or os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config")).expanduser()
    data_home = Path(args.data_home or os.environ.get("XDG_DATA_HOME") or (Path.home() / ".local" / "share")).expanduser()
    cache_home = Path(args.cache_home or os.environ.get("XDG_CACHE_HOME") or (Path.home() / ".cache")).expanduser()
    state_home = Path(args.state_home or os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local" / "state")).expanduser()

    migrator = Stage2Migrator(
        config_home=config_home,
        data_home=data_home,
        cache_home=cache_home,
        state_home=state_home,
        apply=bool(args.apply),
        prune_legacy=bool(args.prune_legacy),
    )
    report = migrator.run()
    if args.json:
        sys.stdout.write(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    else:
        print(
            f"[migrate-xdg-framework] mode={report['mode']} ok={report['ok']} "
            f"migrated={report['migratedCount']} existing={report['alreadyExistsCount']} "
            f"pending={report['pendingActions']} warnings={len(report['warnings'])} errors={len(report['errors'])}"
        )
        for err in report["errors"]:
            print(f"  ERROR: {err}", file=sys.stderr)
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())
