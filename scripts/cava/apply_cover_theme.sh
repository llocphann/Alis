#!/usr/bin/env bash
# Write active cover art path (optional) and regenerate ~/.config/cava/config
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd -- "$SCRIPT_DIR/../.." && pwd)"
source "$ROOT_DIR/scripts/lib/state-paths.sh"

COVER_PATH="${1:-}"
STATE_FILE="$(alis_resolve_generated_dir)/cava-active-cover.path"

if [[ -n "$COVER_PATH" ]]; then
  mkdir -p "$(dirname "$STATE_FILE")"
  printf '%s\n' "$COVER_PATH" >"$STATE_FILE"
fi

exec bash "$SCRIPT_DIR/../colors/modules/90-cava.sh"
