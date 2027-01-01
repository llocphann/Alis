#!/usr/bin/env bash
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -x "$SCRIPT_DIR/../native-dispatch" ]]; then
    "$SCRIPT_DIR/../native-dispatch" least-busy-region "$@" && exit 0
fi

if [[ -n "${ALIS_VENV:-}" ]]; then
    _ii_venv="${ALIS_VENV/#\~/$HOME}"
elif [[ -n "${ILLOGICAL_IMPULSE_VIRTUAL_ENV:-}" ]]; then
    _ii_venv="${ILLOGICAL_IMPULSE_VIRTUAL_ENV/#\~/$HOME}"
elif [[ -d "${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/alis/.venv" ]]; then
    _ii_venv="${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/alis/.venv"
else
    _ii_venv="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/.venv"
fi
source "$_ii_venv/bin/activate" 2>/dev/null || true
"$_ii_venv/bin/python3" "$SCRIPT_DIR/least_busy_region.py" "$@"
deactivate 2>/dev/null || true
