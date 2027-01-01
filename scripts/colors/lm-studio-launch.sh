#!/usr/bin/env bash
set -euo pipefail

# Alis Material You launcher wrapper for LM Studio.
# Adds --remote-debugging-port=9224 when LM Studio wallpaper theming is enabled
# and injects generated CSS as soon as the renderer starts.

if (( $# < 1 )); then
  printf 'Usage: %s <lm-studio-executable> [args...]\n' "$0" >&2
  exit 2
fi

REAL_EXEC="$1"
shift

if [[ ! -x "$REAL_EXEC" ]] && command -v "$REAL_EXEC" >/dev/null 2>&1; then
  REAL_EXEC="$(command -v "$REAL_EXEC")"
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/lib/module-runtime.sh"

_is_llmster_pid() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" 2>/dev/null || return 1
  if [[ -r "/proc/$pid/stat" ]]; then
    local st=""
    st="$(sed -n 's/.*) \([A-Za-z]\).*/\1/p' "/proc/$pid/stat" 2>/dev/null || true)"
    [[ "$st" == "Z" || "$st" == "X" ]] && return 1
  fi
  if [[ "${ALIS_LMS_PID_CHECK_SKIP_COMM:-0}" == "1" ]]; then
    return 0
  fi
  local comm=""
  if [[ -r "/proc/$pid/comm" ]]; then
    comm="$(cat "/proc/$pid/comm" 2>/dev/null || true)"
  fi
  [[ "$comm" == "llmster" ]]
}

_collect_llmster_pids() {
  local pid_file="${HOME:-}/.lmstudio/.internal/llmster-pid.lock"
  local -a pids=()
  local p=""
  if [[ -n "${HOME:-}" && -f "$pid_file" ]]; then
    p="$(tr -dc '0-9' < "$pid_file" 2>/dev/null || true)"
    if [[ -n "$p" ]] && _is_llmster_pid "$p"; then
      pids+=("$p")
    fi
  fi
  if [[ "${ALIS_LMS_PID_CHECK_SKIP_COMM:-0}" != "1" ]] && command -v pgrep >/dev/null 2>&1; then
    local pg_pid=""
    while IFS= read -r pg_pid; do
      [[ -n "$pg_pid" ]] || continue
      if _is_llmster_pid "$pg_pid"; then
        local seen=0 existing
        for existing in "${pids[@]:-}"; do
          [[ "$existing" == "$pg_pid" ]] && { seen=1; break; }
        done
        if [[ "$seen" -eq 0 ]]; then
          pids+=("$pg_pid")
        fi
      fi
    done < <(pgrep -u "$(id -u)" -x llmster 2>/dev/null || true)
  fi
  if (( ${#pids[@]} > 0 )); then
    printf '%s\n' "${pids[@]}"
  fi
}

stop_headless_llmster_if_running() {
  local pid_file="${HOME:-}/.lmstudio/.internal/llmster-pid.lock"
  local -a pids=()
  mapfile -t pids < <(_collect_llmster_pids)
  if (( ${#pids[@]} == 0 )); then
    return 0
  fi

  local lms_bin=""
  if [[ -n "${ALIS_LMS_BIN:-}" && -x "${ALIS_LMS_BIN}" ]]; then
    lms_bin="$ALIS_LMS_BIN"
  elif command -v lms >/dev/null 2>&1; then
    lms_bin="$(command -v lms)"
  elif [[ -n "${HOME:-}" && -x "$HOME/.lmstudio/bin/lms" ]]; then
    lms_bin="$HOME/.lmstudio/bin/lms"
  fi

  if [[ -n "$lms_bin" ]]; then
    if command -v timeout >/dev/null 2>&1; then
      timeout 6 "$lms_bin" daemon down >/dev/null 2>&1 || true
    else
      "$lms_bin" daemon down >/dev/null 2>&1 || true
    fi
  fi

  local _w=0
  while (( _w < 35 )); do
    mapfile -t pids < <(_collect_llmster_pids)
    if (( ${#pids[@]} == 0 )); then
      break
    fi
    sleep 0.1
    _w=$((_w + 1))
  done

  if (( ${#pids[@]} > 0 )); then
    local p
    for p in "${pids[@]}"; do
      if _is_llmster_pid "$p"; then
        kill -TERM "$p" 2>/dev/null || true
      fi
    done
    _w=0
    while (( _w < 15 )); do
      mapfile -t pids < <(_collect_llmster_pids)
      if (( ${#pids[@]} == 0 )); then
        break
      fi
      sleep 0.1
      _w=$((_w + 1))
    done
  fi

  mapfile -t pids < <(_collect_llmster_pids)
  if (( ${#pids[@]} == 0 )) && [[ -n "${HOME:-}" && -f "$pid_file" ]]; then
    rm -f "$pid_file" 2>/dev/null || true
  fi
}

stop_headless_llmster_if_running

CDP_PORT="${ALIS_LM_STUDIO_CDP_PORT:-9224}"
GENERATED_CSS="$GENERATED_DIR/lm-studio-theme.css"
INJECT_SCRIPT="$SCRIPT_DIR/lm-studio-css-inject.py"

enabled="$(config_bool '.appearance.wallpaperTheming.enableLmStudio' true)"
has_cdp_arg=0
for arg in "$@"; do
  if [[ "$arg" == --remote-debugging-port* ]]; then
    has_cdp_arg=1
    break
  fi
done

if [[ "$enabled" == "true" && "$has_cdp_arg" -eq 0 ]]; then
  mode="dark"
  if [[ -f "$GENERATED_CSS" ]] && grep -q 'color-scheme: light' "$GENERATED_CSS" 2>/dev/null; then
    mode="light"
  fi
  (
    py="$(venv_python)"
    if [[ -f "$GENERATED_CSS" && -f "$INJECT_SCRIPT" ]]; then
      "$py" "$INJECT_SCRIPT" "$GENERATED_CSS" --port "$CDP_PORT" --mode "$mode" --wait-seconds 18 --settle-reinject 1.2 >/dev/null 2>&1 || true
    fi
  ) </dev/null >/dev/null 2>&1 &
  exec "$REAL_EXEC" --remote-debugging-address=127.0.0.1 --remote-debugging-port="$CDP_PORT" "$@"
fi

exec "$REAL_EXEC" "$@"
