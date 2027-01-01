#!/usr/bin/env bash

if [[ -z "$1" ]]; then
    echo "Usage: $0 <image_path> [model] [prompt]"
    echo "Tip: set GEMINI_WALLPAPER_MODEL and/or GEMINI_WALLPAPER_PROMPT to provide defaults."
    exit 1
fi

# Variables
SOURCE_IMG_PATH="$1"
MODEL="${2:-${GEMINI_WALLPAPER_MODEL:-gemini-2.0-flash}}" # We use the flash variant so it's fast
WALLPAPER_NAME="$(basename "$SOURCE_IMG_PATH")"
PROMPT="${3:-${GEMINI_WALLPAPER_PROMPT:-Categorize the wallpaper. Its file name is $WALLPAPER_NAME}}"
SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
_PRIV_BASE="${XDG_RUNTIME_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}}/alis"
mkdir -p -m 700 -- "$_PRIV_BASE" && chmod 700 -- "$_PRIV_BASE"
TMP_WORK_DIR="$(mktemp -d "$_PRIV_BASE/gemini-wall.XXXXXX")"
chmod 700 -- "$TMP_WORK_DIR"
trap 'rm -rf -- "$TMP_WORK_DIR"' EXIT
RESIZED_IMG_PATH="$TMP_WORK_DIR/wallpaper.jpg"

# Resize image for speed
if [[ -x "$SCRIPT_DIR/../native-dispatch" ]]; then
    "$SCRIPT_DIR/../native-dispatch" image resize "$SOURCE_IMG_PATH" 200x "$RESIZED_IMG_PATH" --quality 50
else
    magick "$SOURCE_IMG_PATH" -resize 200x -quality 50 "$RESIZED_IMG_PATH"
fi

# Get API key
API_KEY=$(secret-tool lookup 'application' 'illogical-impulse' | jq -r '.apiKeys.gemini')

# Encode image to base64
if [[ "$(base64 --version 2>&1)" = *"FreeBSD"* ]]; then
    B64FLAGS="--input"
else
    B64FLAGS="-w0"
fi
B64DATA="$(base64 $B64FLAGS "$RESIZED_IMG_PATH")"
# echo $B64DATA

# Prepare request data.
# Built with jq, not string concatenation: PROMPT embeds the wallpaper's file name,
# and a name containing a quote or backslash (my "best" wall.jpg) produced malformed
# JSON, a 400 from the API, and a silent "null" written as the category.
payload=$(jq -n \
    --arg b64 "$B64DATA" \
    --arg prompt "$PROMPT" \
    '{
    "contents": [{
        "parts":[
            {
                "inline_data": {
                "mime_type":"image/jpeg",
                "data": $b64
                }
            },
            {"text": $prompt}
        ]
    }],
    "generationConfig": {
        "responseMimeType": "text/x.enum",
        "responseSchema": {
            "type": "string",
            "enum": [ "abstract", "anime", "city", "minimalist", "landscape", "plants", "person", "space" ]
        },
        "temperature": 0
    }
}')
# echo "$payload" | jq

# Make the request
response=$(curl --connect-timeout 5 --max-time 30 "https://generativelanguage.googleapis.com/v1beta/models/${MODEL}:generateContent" \
-H "x-goog-api-key: $API_KEY" \
-H 'Content-Type: application/json' \
-X POST \
-d "$payload" 2> /dev/null)
# echo "$response" | jq

# Write the result
echo "$response" | jq -r '.candidates[0].content.parts[0].text'
