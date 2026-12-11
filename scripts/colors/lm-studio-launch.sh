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

CDP_PORT="${ALIS_LM_STUDIO_CDP_PORT:-9224}"
GENERATED_CSS="$STATE_DIR/user/generated/lm-studio-theme.css"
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
