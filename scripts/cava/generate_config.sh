#!/usr/bin/env bash
# Generate cava config for internal widget usage (CavaProcess.qml)
# Usage: generate_config.sh <output_file> [framerate] [sensitivity] [bars] [stereo] [desktop_entry] [--print-config]
#
# All parameters after output_file are optional and fall back to sane defaults.
# Supports both PipeWire and PulseAudio systems.

set -euo pipefail

case "${1:-}" in
    -h|--help)
        echo "Usage: generate_config.sh <output_file> [framerate] [sensitivity] [bars] [stereo] [desktop_entry] [--print-config]"
        exit 0
        ;;
esac

OUTPUT_FILE="${1:-/tmp/cava_config.txt}"
FRAMERATE="${2:-30}"
SENSITIVITY="${3:-100}"
BARS="${4:-50}"
STEREO="${5:-false}"
DESKTOP_ENTRY="${6:-}"
PRINT_CONFIG="${7:-}"
if [[ -n "$PRINT_CONFIG" && "$PRINT_CONFIG" != "--print-config" ]]; then
    printf 'Unknown output mode: %s\n' "$PRINT_CONFIG" >&2
    exit 64
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
source "$ROOT_DIR/scripts/lib/state-paths.sh"
NATIVE_MODE="${ALIS_NATIVE_BACKEND:-}"
_backend_file="$(alis_resolve_state_file "$(alis_state_dir)/native-backend" "$(alis_xdg_state_home)/alis/native-backend")"
if [[ -z "$NATIVE_MODE" && -r "$_backend_file" ]]; then
    IFS= read -r NATIVE_MODE < "$_backend_file" || true
fi
NATIVE_MODE="${NATIVE_MODE:-rust}"
NATIVE_BIN_DIR="${ALIS_NATIVE_BIN_DIR:-}"
_bin_dir_file="$(alis_resolve_state_file "$(alis_state_dir)/native-bin-dir" "$(alis_xdg_state_home)/alis/native-bin-dir")"
if [[ -z "$NATIVE_BIN_DIR" && -r "$_bin_dir_file" ]]; then
    IFS= read -r NATIVE_BIN_DIR < "$_bin_dir_file" || true
    if [[ "$NATIVE_BIN_DIR" == */.debris/* || ! -x "$NATIVE_BIN_DIR/alis-native" ]]; then
        NATIVE_BIN_DIR=""
    fi
fi
if [[ -z "$NATIVE_BIN_DIR" ]]; then
    if [[ -x "$ROOT_DIR/native/bin/alis-native" ]]; then
        NATIVE_BIN_DIR="$ROOT_DIR/native/bin"
    elif [[ -x "$ROOT_DIR/native/target/release/alis-native" ]]; then
        NATIVE_BIN_DIR="$ROOT_DIR/native/target/release"
    else
        NATIVE_BIN_DIR="$ROOT_DIR/native/bin"
    fi
fi
NATIVE_BIN="$NATIVE_BIN_DIR/alis-native"
if [[ "$NATIVE_MODE" != "python" && -x "$NATIVE_BIN" ]]; then
    if [[ -n "$PRINT_CONFIG" ]]; then
        "$NATIVE_BIN" accel cava-config "$OUTPUT_FILE" "$FRAMERATE" "$SENSITIVITY" "$BARS" "$STEREO" "$DESKTOP_ENTRY" --print-config && exit 0
    else
        "$NATIVE_BIN" accel cava-config "$OUTPUT_FILE" "$FRAMERATE" "$SENSITIVITY" "$BARS" "$STEREO" "$DESKTOP_ENTRY" && exit 0
    fi
fi

# Detect audio backend (pipewire or pulseaudio)
get_audio_method() {
    if LC_ALL=C pactl info 2>/dev/null | grep -qi "PipeWire"; then
        echo "pipewire"
    else
        echo "pulse"
    fi
}

# Get the default sink's monitor source
get_default_monitor() {
    local default_sink
    default_sink=$(LC_ALL=C pactl get-default-sink 2>/dev/null || true)
    if [[ -n "$default_sink" ]]; then
        echo "${default_sink}.monitor"
        return
    fi
    echo "auto"
}

METHOD=$(get_audio_method)
DEFAULT_MON=$(get_default_monitor)
RESOLVER="$SCRIPT_DIR/resolve_audio_source.py"
RESOLVED=""
if [[ -f "$RESOLVER" ]]; then
  RESOLVED=$(python3 "$RESOLVER" --desktop-entry "$DESKTOP_ENTRY" 2>/dev/null || true)
fi
if [[ -n "$RESOLVED" ]]; then
  MONITOR="$RESOLVED"
elif LC_ALL=C pactl list sink-inputs 2>/dev/null | grep -q "^Sink Input #"; then
  MONITOR="__alis_no_music__"
else
  MONITOR="$DEFAULT_MON"
fi
CHANNELS="mono"
[[ "$STEREO" == "true" ]] && CHANNELS="stereo"

# Generate beside the published file so changed content can be committed with
# one atomic rename. Keep the running analyzer's file/inode untouched when the
# entire resolved configuration is identical (including source and backend).
mkdir -p -- "$(dirname -- "$OUTPUT_FILE")"
CANDIDATE="$(mktemp -- "${OUTPUT_FILE}.XXXXXX")"
trap 'rm -f -- "$CANDIDATE"' EXIT
cat > "$CANDIDATE" << EOF
[general]
framerate = ${FRAMERATE}
sensitivity = ${SENSITIVITY}
autosens = 1
bars = ${BARS}

[input]
method = ${METHOD}
source = ${MONITOR}
# sink_monitor = ${DEFAULT_MON}
active = 0

[output]
method = raw
raw_target = /dev/stdout
data_format = ascii
ascii_max_range = 1000
bar_delimiter = 59
channels = ${CHANNELS}
mono_option = average

[smoothing]
noise_reduction = 65
EOF

if [[ "$PRINT_CONFIG" == "--print-config" ]]; then
    # The shared service compares exact bytes with its running process config,
    # rather than assuming the latest generated file was already in use.
    cat -- "$CANDIDATE"
fi
if ! cmp -s -- "$CANDIDATE" "$OUTPUT_FILE" 2>/dev/null; then
    mv -f -- "$CANDIDATE" "$OUTPUT_FILE"
fi
if [[ "$PRINT_CONFIG" != "--print-config" ]]; then
    printf '%s\n' "$OUTPUT_FILE"
fi
