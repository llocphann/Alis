#!/usr/bin/env bash
# Based on https://unix.stackexchange.com/a/602935

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Skip if already unlocked
if "${SCRIPT_DIR}/is_unlocked.sh"; then
    exit 1
fi

# Read password from stdin when invoked non-interactively; only prompt silently on a TTY.
unset UNLOCK_PASSWORD
if [[ ! -t 0 ]]; then
    IFS= read -r -d '' UNLOCK_PASSWORD || true
else
    echo -n 'Login password: ' >&2
    IFS= read -rs UNLOCK_PASSWORD || exit 1
    echo '' >&2
fi
if [[ -z "${UNLOCK_PASSWORD}" ]]; then
    unset UNLOCK_PASSWORD
    exit 1
fi

# Unlock
killall -q -u "$(whoami)" gnome-keyring-daemon
_env_scrub=(
    -u UNLOCK_PASSWORD
    -u MALLOC_CONF
    -u MALLOC_ARENA_MAX
    -u MALLOC_MMAP_THRESHOLD_
    -u DRIRC_CONFIGDIR
    -u LC_ALL
    -u LC_CTYPE
    -u ALIS_SHELL_GPU_POLICY_VARS
)
for _gpu_var in ${ALIS_SHELL_GPU_POLICY_VARS:-}; do
    case "$_gpu_var" in
        [A-Za-z_][A-Za-z0-9_]*) _env_scrub+=(-u "$_gpu_var") ;;
    esac
done
_keyring_cmd=(env "${_env_scrub[@]}" gnome-keyring-daemon --daemonize --login)
if command -v systemd-run >/dev/null 2>&1 && [[ -S "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/systemd/private" ]]; then
    _keyring_cmd=(
        env "${_env_scrub[@]}"
        systemd-run --user --scope --quiet --collect --same-dir
        --description="Alis Keyring Daemon" --
        gnome-keyring-daemon --daemonize --login
    )
fi
_keyring_output="$(printf '%s' "${UNLOCK_PASSWORD}" | "${_keyring_cmd[@]}")"
while IFS= read -r _line; do
    if [[ "$_line" =~ ^([A-Za-z_][A-Za-z0-9_]*)=(.*)$ ]]; then
        export "${BASH_REMATCH[1]}=${BASH_REMATCH[2]}"
    fi
done <<< "${_keyring_output}"
unset UNLOCK_PASSWORD _keyring_output _line _gpu_var _env_scrub
