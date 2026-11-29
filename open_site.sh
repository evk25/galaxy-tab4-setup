#!/usr/bin/env bash
set -euo pipefail

URL="${1:-https://www.wikipedia.org}"
FULLSCREEN="${2:-true}"
SERIAL="${ADB_SERIAL:-}"
BROWSER_PKG="com.example.geckobrowser"

export ADB_SERVER_SOCKET="${ADB_SERVER_SOCKET:-tcp:localhost:5037}"

if [[ -z "$SERIAL" ]]; then
  mapfile -t devs < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ ${#devs[@]} -ne 1 ]]; then
    echo "Expected 1 authorized ADB device, found ${#devs[@]}. Set ADB_SERIAL=<id>." >&2
    exit 1
  fi
  SERIAL="${devs[0]}"
fi

adb -s "$SERIAL" shell input keyevent KEYCODE_WAKEUP
adb -s "$SERIAL" shell am start -a android.intent.action.VIEW -d "$URL" \
  --ez com.example.geckobrowser.EXTRA_FULLSCREEN "$FULLSCREEN" "$BROWSER_PKG"
