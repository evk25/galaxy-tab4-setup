#!/usr/bin/env bash
# ==============================================================================
# set_site.sh
# Update the autonomous kiosk URL (and optional fullscreen flag) on an
# already-configured tablet — no APK rebuild required — and open it immediately.
# ==============================================================================
set -euo pipefail

URL="${1:?Usage: ./set_site.sh <https://your-site.com> [--fullscreen 1|0] [adb_serial]}"
shift
FULLSCREEN=""
SERIAL=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fullscreen) FULLSCREEN="${2:?Missing 1 or 0}"; shift 2 ;;
    *)            SERIAL="$1"; shift ;;
  esac
done

export ADB_SERVER_SOCKET="${ADB_SERVER_SOCKET:-tcp:localhost:5037}"

if [[ -z "$SERIAL" ]]; then
  mapfile -t devs < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ ${#devs[@]} -ne 1 ]]; then
    echo "Expected 1 authorized ADB device, found ${#devs[@]}. Pass serial as argument." >&2
    exit 1
  fi
  SERIAL="${devs[0]}"
fi

adb -s "$SERIAL" shell settings put global kiosk_target_url "$URL"
adb -s "$SERIAL" shell settings put global kiosk_paused 0
if [[ -n "$FULLSCREEN" ]]; then
  adb -s "$SERIAL" shell settings put global kiosk_fullscreen "$FULLSCREEN"
fi

FS_VAL=$(adb -s "$SERIAL" shell settings get global kiosk_fullscreen | tr -d '\r')
FS_EXTRA="true"
[[ "$FS_VAL" == "0" ]] && FS_EXTRA="false"

adb -s "$SERIAL" shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
# Sync Tab4Kiosk's saved SharedPreferences URL so on-screen and ADB config stay aligned
adb -s "$SERIAL" shell am start -n com.tab4.kiosk/.KioskHomeActivity --es set_url "$URL" >/dev/null

echo "Updated kiosk address on $SERIAL -> $URL (fullscreen=$FS_EXTRA)"
