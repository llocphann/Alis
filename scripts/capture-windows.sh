#!/usr/bin/env bash
# Capture screenshots of windows for TaskView
# Handles cliphist cleanup to prevent screenshot spam

set -euo pipefail

# Bound the entire capture lifecycle. Several Wayland/IPC helpers below can
# legitimately block while a compositor or clipboard owner is unhealthy; if
# that happens Quickshell would otherwise keep WindowPreviewService.capturing
# and Cliphist.suppressRefresh set forever because the Process never exits.
timeout_bin="/usr/bin/timeout"
capture_timeout_seconds="${ALIS_WINDOW_PREVIEW_CAPTURE_TIMEOUT_SECONDS:-90}"
if [[ ! "$capture_timeout_seconds" =~ ^[1-9][0-9]*$ ]]; then
  capture_timeout_seconds=90
fi
if [[ "${ALIS_CAPTURE_WINDOWS_TIMEOUT_ACTIVE:-0}" != "1" ]]; then
  if [[ ! -x "$timeout_bin" ]]; then
    echo "[capture-windows] missing binary: $timeout_bin" >&2
    exit 127
  fi
  export ALIS_CAPTURE_WINDOWS_TIMEOUT_ACTIVE=1
  exec "$timeout_bin" --signal=TERM --kill-after=5s "${capture_timeout_seconds}s" "$0" "$@"
fi

preview_dir="${XDG_CACHE_HOME:-$HOME/.cache}/alis-framework/alis/window-previews"
mkdir -p "$preview_dir"

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
native_dispatch="$SCRIPT_DIR/native-dispatch"
niri_bin="/usr/bin/niri"
jq_bin="/usr/bin/jq"
head_bin="/usr/bin/head"
sha256_bin="/usr/bin/sha256sum"

capture_all=false
ids_to_capture=()

for arg in "$@"; do
  if [[ "$arg" == "--all" ]]; then
    capture_all=true
  elif [[ "$arg" =~ ^[0-9]+$ ]]; then
    ids_to_capture+=("$arg")
  fi
done

for bin in "$niri_bin" "$head_bin" "$sha256_bin"; do
  if [[ ! -x "$bin" ]]; then
    echo "[capture-windows] missing binary: $bin" >&2
    exit 127
  fi
done

clip_list() {
  if [[ -x "$native_dispatch" ]]; then
    "$native_dispatch" clipboard list 2>/dev/null || true
  elif command -v cliphist >/dev/null 2>&1; then
    cliphist list 2>/dev/null || true
  fi
}

clip_decode() {
  if [[ -x "$native_dispatch" ]]; then
    "$native_dispatch" clipboard decode "$@"
  else
    cliphist decode "$@"
  fi
}

clip_delete() {
  if [[ -x "$native_dispatch" ]]; then
    "$native_dispatch" clipboard delete "$@"
  else
    cliphist delete "$@"
  fi
}

clip_paste() {
  if [[ -x "$native_dispatch" ]]; then
    "$native_dispatch" clipboard paste "$@"
  else
    /usr/bin/wl-paste "$@"
  fi
}

clip_copy_fg_cmd() {
  local mime="$1"
  if [[ -x "$native_dispatch" ]]; then
    printf '%s\n' "$native_dispatch" "clipboard" "copy" "--foreground" "--type" "$mime"
  else
    printf '%s\n' "/usr/bin/wl-copy" "--foreground" "--type" "$mime"
  fi
}

clip_copy_bg() {
  if [[ -x "$native_dispatch" ]]; then
    "$native_dispatch" clipboard copy "$@"
  else
    /usr/bin/wl-copy "$@"
  fi
}

list_niri_window_ids() {
  if [[ -x "$jq_bin" ]]; then
    "$niri_bin" msg -j windows 2>/dev/null | "$jq_bin" -r '.[].id'
  else
    "$niri_bin" msg -j windows 2>/dev/null | /usr/bin/python3 -c '
import json, sys
try:
    for w in json.load(sys.stdin):
        if isinstance(w, dict) and "id" in w:
            print(w["id"])
except Exception:
    pass
'
  fi
}

state_dir="$(mktemp -d -t alis-window-previews.XXXXXX)"
trap 'rm -rf -- "$state_dir"' EXIT

select_clipboard_mime() {
  local mime_list preferred
  mime_list="$(clip_paste --list-types 2>/dev/null || true)"
  for preferred in \
    "text/plain;charset=utf-8" \
    "text/plain" \
    "UTF8_STRING" \
    "image/png"; do
    if printf '%s\n' "$mime_list" | /usr/bin/grep -Fqx "$preferred"; then
      printf '%s\n' "$preferred"
      return
    fi
  done
  printf '%s\n' "$mime_list" | /usr/bin/head -1
}

hash_matches_preview() {
  local candidate="$1" preview_hash
  for preview_hash in "${preview_hashes[@]}"; do
    [[ "$candidate" == "$preview_hash" ]] && return 0
  done
  return 1
}

restore_clipboard_file() {
  local mime="$1"
  local file="$2"

  # Let the systemd user manager own the foreground selection server in its own
  # transient service so the clipboard survives Alis restarts cleanly.
  local unit="alis-clipboard-owner-${BASHPID:-$$}"
  local -a copy_cmd=()
  mapfile -t copy_cmd < <(clip_copy_fg_cmd "$mime")
  if command -v /usr/bin/systemd-run >/dev/null 2>&1; then
    if /usr/bin/systemd-run \
      --user \
      --quiet \
      --unit="$unit" \
      --collect \
      --service-type=exec \
      --property="StandardInput=file:$file" \
      "${copy_cmd[@]}"; then
      return 0
    fi
  fi

  clip_copy_bg --type "$mime" <"$file"
}

rm -f "$preview_dir"/.window-*.part.png 2>/dev/null || true

mapfile -t all_windows < <(list_niri_window_ids)
capture_skipped=0
if [[ ${#all_windows[@]} -eq 0 ]]; then
  if [[ ${#ids_to_capture[@]} -gt 0 ]]; then
    for id in "${ids_to_capture[@]}"; do
      printf 'PREVIEW_SKIPPED %s\n' "$id"
    done
    exit 2
  fi
  exit 0
fi

windows_to_capture=()
if $capture_all || [[ ${#ids_to_capture[@]} -eq 0 ]]; then
  windows_to_capture=("${all_windows[@]}")
else
  for id in "${ids_to_capture[@]}"; do
    found=0
    for w in "${all_windows[@]}"; do
      if [[ "$id" == "$w" ]]; then
        windows_to_capture+=("$id")
        found=1
        break
      fi
    done
    if [[ $found -eq 0 ]]; then
      printf 'PREVIEW_SKIPPED %s\n' "$id"
      capture_skipped=1
    fi
  done
fi
if [[ ${#windows_to_capture[@]} -eq 0 ]]; then
  if [[ $capture_skipped -ne 0 ]]; then
    exit 2
  fi
  exit 0
fi

detect_running_niri_version() {
  local ver_raw=""
  ver_raw="$("$niri_bin" msg version 2>/dev/null || true)"
  if [[ "$ver_raw" =~ Compositor\ version:\ ([0-9]+)\.([0-9]+) ]]; then
    printf '%s.%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
    return 0
  fi
  if [[ -z "$ver_raw" ]]; then
    ver_raw="$("$niri_bin" --version 2>/dev/null || true)"
    if [[ "$ver_raw" =~ ([0-9]+)\.([0-9]+) ]]; then
      printf '%s.%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}"
      return 0
    fi
  fi
  return 1
}

try_ext_toplevel_captures() {
  [[ "${ALIS_FORCE_LEGACY_WINDOW_CAPTURE:-0}" == "1" ]] && return 1
  [[ -x "$native_dispatch" ]] || return 1
  [[ ${#windows_to_capture[@]} -eq 0 ]] && return 0

  local first_id="${windows_to_capture[0]}"
  local first_path="$preview_dir/window-$first_id.png"
  local first_tmp="$preview_dir/.window-$first_id.part.png"
  local probe_rc=0
  "$native_dispatch" screencopy --window "$first_id" "$first_tmp" >/dev/null 2>&1 || probe_rc=$?
  if [[ $probe_rc -eq 3 || $probe_rc -eq 127 ]]; then
    rm -f "$first_tmp"
    return 1
  fi

  if [[ $probe_rc -eq 0 && -s "$first_tmp" ]]; then
    mv -f "$first_tmp" "$first_path"
    printf 'PREVIEW_READY %s\n' "$first_id"
  else
    rm -f "$first_tmp"
    if list_niri_window_ids | /usr/bin/grep -Fxq "$first_id"; then
      return 1
    fi
    : >"$state_dir/skipped-$first_id"
    printf 'PREVIEW_SKIPPED %s\n' "$first_id"
  fi

  local idx=1 pid=""
  for (( idx=1; idx<${#windows_to_capture[@]}; idx++ )); do
    local id="${windows_to_capture[$idx]}"
    local path="$preview_dir/window-$id.png"
    local tmp="$preview_dir/.window-$id.part.png"
    {
      if "$native_dispatch" screencopy --window "$id" "$tmp" >/dev/null 2>&1 && [[ -s "$tmp" ]]; then
        mv -f "$tmp" "$path"
        printf 'PREVIEW_READY %s\n' "$id"
        exit 0
      fi
      rm -f "$tmp"
      if ! list_niri_window_ids | /usr/bin/grep -Fxq "$id"; then
        : >"$state_dir/skipped-$id"
        printf 'PREVIEW_SKIPPED %s\n' "$id"
        exit 0
      fi
      exit 1
    } &
    pids+=("$!")
    count=$((count + 1))
    if [[ $count -ge $max_concurrent ]]; then
      for pid in "${pids[@]}"; do
        wait "$pid" || capture_failed=1
      done
      pids=()
      count=0
    fi
  done
  for pid in "${pids[@]}"; do
    wait "$pid" || capture_failed=1
  done
  return 0
}

max_concurrent="${ALIS_WINDOW_PREVIEW_CAPTURE_CONCURRENCY:-2}"
if [[ ! "$max_concurrent" =~ ^[1-4]$ ]]; then
  max_concurrent=2
fi
pids=()
count=0
capture_failed=0

if try_ext_toplevel_captures; then
  if [[ $capture_failed -ne 0 ]]; then
    exit 1
  fi
  for _skip_marker in "$state_dir"/skipped-*; do
    if [[ -e "$_skip_marker" ]]; then
      capture_skipped=1
      break
    fi
  done
  if [[ $capture_skipped -ne 0 ]]; then
    exit 2
  fi
  exit 0
fi

# Fallback (< 26.12 or legacy path): save clipboard synchronously before screenshot-window.
saved_clip_mime="$(select_clipboard_mime)"
saved_clip_file="$state_dir/clipboard.bin"
if [[ -n "$saved_clip_mime" ]]; then
  if ! clip_paste --no-newline --type "$saved_clip_mime" >"$saved_clip_file" 2>/dev/null; then
    saved_clip_mime=""
    : >"$saved_clip_file"
  fi
fi

before_id=0
first_entry="$(clip_list | $head_bin -1 || true)"
if [[ -n "$first_entry" ]]; then
  before_id="${first_entry%%$'\t'*}"
  if [[ ! "$before_id" =~ ^[0-9]+$ ]]; then
    before_id=0
  fi
fi

screenshot_extra_args=()
if running_niri_ver="$(detect_running_niri_version)" && [[ "$running_niri_ver" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
  niri_major="${BASH_REMATCH[1]}"
  niri_minor="${BASH_REMATCH[2]}"
  if (( 10#$niri_major > 26 || (10#$niri_major == 26 && 10#$niri_minor >= 12) )); then
    screenshot_extra_args=(-n false)
  fi
fi

for id in "${windows_to_capture[@]}"; do
  path="$preview_dir/window-$id.png"
  tmp="$preview_dir/.window-$id.part.png"
  {
    if "$niri_bin" msg action screenshot-window "${screenshot_extra_args[@]+"${screenshot_extra_args[@]}"}" --id "$id" --path "$tmp" >/dev/null; then
      # The action and clipboard ownership can settle after the IPC reply.
      for _ready_try in {1..40}; do
        [[ -s "$tmp" ]] && break
        sleep 0.05
      done
      if [[ -s "$tmp" ]]; then
        mv -f "$tmp" "$path"
        # A single atomic, newline-delimited completion record lets the QML
        # service expose this window immediately; clipboard cleanup continues
        # asynchronously in the same process.
        printf 'PREVIEW_READY %s\n' "$id"
        exit 0
      fi
    fi
    rm -f "$tmp"
    # A window that closed during capture is benign; only fail if the window is still open.
    if ! list_niri_window_ids | /usr/bin/grep -Fxq "$id"; then
      : >"$state_dir/skipped-$id"
      printf 'PREVIEW_SKIPPED %s\n' "$id"
      exit 0
    fi
    exit 1
  } &
  pids+=("$!")
  count=$((count + 1))

  if [[ $count -ge $max_concurrent ]]; then
    for pid in "${pids[@]}"; do
      wait "$pid" || capture_failed=1
    done
    pids=()
    count=0
  fi
done

for pid in "${pids[@]}"; do
  wait "$pid" || capture_failed=1
done

preview_hashes=()
for id in "${windows_to_capture[@]}"; do
  path="$preview_dir/window-$id.png"
  if [[ -s "$path" ]]; then
    preview_hashes+=("$("$sha256_bin" "$path" | cut -d' ' -f1)")
  fi
done

if [[ ${#preview_hashes[@]} -gt 0 ]]; then
  sleep 0.5

  max_cleanup=100

  # Delete only clipboard history entries whose decoded bytes match a generated preview.
  # A user copy made during capture may have a newer ID too and must survive.
  for _pass in 1 2; do
    cleanup_count=0
    while IFS= read -r entry && [[ $cleanup_count -lt $max_cleanup ]]; do
      entry_id="${entry%%$'\t'*}"
      [[ "$entry_id" =~ ^[0-9]+$ ]] || continue
      [[ "$entry_id" -gt "$before_id" ]] || break
      decoded_entry="$state_dir/cliphist-$entry_id.bin"
      if printf '%s\n' "$entry" | clip_decode >"$decoded_entry" 2>/dev/null; then
        entry_hash="$("$sha256_bin" "$decoded_entry" | cut -d' ' -f1)"
        if hash_matches_preview "$entry_hash"; then
          printf '%s\n' "$entry" | clip_delete 2>/dev/null || true
        fi
        cleanup_count=$((cleanup_count + 1))
      fi
    done < <(clip_list)
    [[ $_pass -eq 1 ]] && sleep 0.3
  done

  # Restore only when Niri still owns the clipboard with one of our screenshots.
  # If the user copied something else while capture ran, that newer intent wins.
  current_clip_file="$state_dir/current-clipboard.png"
  current_clip_hash=""
  if clip_paste --list-types 2>/dev/null | /usr/bin/grep -Fqx "image/png"; then
    if clip_paste --no-newline --type "image/png" >"$current_clip_file" 2>/dev/null; then
      current_clip_hash="$("$sha256_bin" "$current_clip_file" | cut -d' ' -f1)"
    fi
  fi
  if [[ -n "$current_clip_hash" ]] && hash_matches_preview "$current_clip_hash"; then
    if [[ -n "$saved_clip_mime" && -s "$saved_clip_file" ]]; then
      restore_clipboard_file "$saved_clip_mime" "$saved_clip_file" 2>/dev/null || true
    else
      clip_copy_bg --clear 2>/dev/null || true
    fi
  fi
fi

# A stale file from a previous capture must not turn a failed refresh into
# a reported success. The service keeps old previews and only revises IDs
# that emitted PREVIEW_READY after their atomic rename.
if [[ $capture_failed -ne 0 ]]; then
  exit 1
fi
for _skip_marker in "$state_dir"/skipped-*; do
  if [[ -e "$_skip_marker" ]]; then
    capture_skipped=1
    break
  fi
done
if [[ $capture_skipped -ne 0 ]]; then
  exit 2
fi
