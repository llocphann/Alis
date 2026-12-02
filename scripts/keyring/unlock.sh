#!/usr/bin/env bash
# Based on https://unix.stackexchange.com/a/602935

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Skip if already unlocked
if "${SCRIPT_DIR}/is_unlocked.sh"; then
    exit 1
fi

# Prompt for password if not provided
if [[ -z "${UNLOCK_PASSWORD}" ]]; then
    echo -n 'Login password: ' >&2
    read -rs UNLOCK_PASSWORD || exit 1
fi

# Unlock
killall -q -u "$(whoami)" gnome-keyring-daemon
_env_scrub=(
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
echo '' >&2
