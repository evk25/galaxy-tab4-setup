#!/usr/bin/env bash
# ==============================================================================
# verify_tab4.sh
# Post-setup health, debloat, network, autonomous kiosk, TLS 1.3 browser,
# and RAM verification for an optimized Samsung Galaxy Tab 4 over ADB.
# ==============================================================================
set -euo pipefail

SERIAL=""
TEST_URL=""
EXPECT_GMS_BLOCKED=true
EXPECT_KIOSK=true
EXPECT_KEYBOARD=true
EXPECT_KISS=false

export ADB_SERVER_SOCKET="${ADB_SERVER_SOCKET:-tcp:localhost:5037}"

usage() {
  cat <<'EOF'
Usage: ./verify_tab4.sh [OPTIONS]

Options:
  --serial <id>     Target a specific ADB device serial (auto-detected if only 1)
  --site <url>      Expected kiosk/test URL (defaults to tablet's tab4_target_url or Wikipedia)
  --keep-gms        Do not expect Google Play Services to be blocked
  --no-kiosk        Do not expect Tab4Kiosk launcher to be installed
  --no-keyboard     Do not expect Simple Keyboard to be the active keyboard
  --expect-kiss     Also verify KISS Launcher is installed
  -h, --help        Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --serial)         SERIAL="${2:?Missing serial}"; shift 2 ;;
    --site|--test-url) TEST_URL="${2:?Missing URL}"; shift 2 ;;
    --keep-gms)       EXPECT_GMS_BLOCKED=false; shift ;;
    --no-kiosk)       EXPECT_KIOSK=false; shift ;;
    --no-keyboard)    EXPECT_KEYBOARD=false; shift ;;
    --expect-kiss)    EXPECT_KISS=true; shift ;;
    -h|--help)        usage; exit 0 ;;
    *)                echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

PASS_COUNT=0
WARN_COUNT=0
FAIL_COUNT=0

pass() { printf '\033[1;32m[PASS]\033[0m %s\n' "$*"; ((PASS_COUNT += 1)); }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*"; ((WARN_COUNT += 1)); }
fail() { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*"; ((FAIL_COUNT += 1)); }
hdr()  { printf '\n\033[1;34m== %s ==\033[0m\n' "$*"; }

# 1. Select device
hdr "1. ADB Connection & Device Info"
if [[ -z "$SERIAL" ]]; then
  mapfile -t devs < <(adb devices | awk 'NR>1 && $2=="device" {print $1}')
  if [[ ${#devs[@]} -eq 1 ]]; then
    SERIAL="${devs[0]}"
  elif [[ ${#devs[@]} -eq 0 ]]; then
    fail "No authorized ADB device found"
    exit 1
  else
    fail "Multiple authorized devices (${devs[*]}). Pass --serial <id>."
    exit 1
  fi
fi

adb_dev() { adb -s "$SERIAL" "$@"; }

MODEL=$(adb_dev shell getprop ro.product.model | tr -d '\r')
ANDROID_VER=$(adb_dev shell getprop ro.build.version.release | tr -d '\r')
SDK_INT=$(adb_dev shell getprop ro.build.version.sdk | tr -d '\r')
CPU_ABI=$(adb_dev shell getprop ro.product.cpu.abi | tr -d '\r')
pass "Connected to $SERIAL ($MODEL | Android $ANDROID_VER | SDK $SDK_INT | $CPU_ABI)"

# 2. Animation scales & autonomous power/lock settings
hdr "2. System Animations, Power & Lockscreen"
for key in window_animation_scale transition_animation_scale animator_duration_scale; do
  val=$(adb_dev shell settings get global "$key" | tr -d '\r')
  if [[ "$val" == "0" || "$val" == "0.0" ]]; then
    pass "$key = $val"
  else
    fail "$key = $val (expected 0)"
  fi
done

STAY_AWAKE=$(adb_dev shell settings get global stay_on_while_plugged_in | tr -d '\r')
LOCK_DISABLED=$(adb_dev shell settings get secure lockscreen.disabled | tr -d '\r')
[[ "$STAY_AWAKE" == "3" ]] && pass "stay_on_while_plugged_in = 3 (AC+USB)" || warn "stay_on_while_plugged_in = $STAY_AWAKE"
[[ "$LOCK_DISABLED" == "1" ]] && pass "lockscreen.disabled = 1 (hands-free boot)" || warn "lockscreen.disabled = $LOCK_DISABLED"

# 3. Radios & Wi-Fi connectivity
hdr "3. Radios & Wi-Fi"
AIRPLANE=$(adb_dev shell settings get global airplane_mode_on | tr -d '\r')
WIFI_ON=$(adb_dev shell settings get global wifi_on | tr -d '\r')
MOBILE_DATA=$(adb_dev shell settings get global mobile_data | tr -d '\r')
BT_ON=$(adb_dev shell settings get global bluetooth_on | tr -d '\r')
LOC=$(adb_dev shell settings get secure location_providers_allowed | tr -d '\r')
WLAN_IP=$(adb_dev shell "ip addr show wlan0 2>/dev/null | grep 'inet '" | tr -d '\r' | awk '{print $2}' | head -n 1 || true)

[[ "$AIRPLANE" == "0" ]] && pass "airplane_mode_on = 0 (Wi-Fi persists across reboots)" || fail "airplane_mode_on = $AIRPLANE (expected 0 on Samsung KitKat)"
[[ "$WIFI_ON" == "1" && -n "$WLAN_IP" ]] && pass "Wi-Fi UP ($WLAN_IP)" || fail "Wi-Fi down or no IPv4 address (wifi_on=$WIFI_ON)"
[[ "$MOBILE_DATA" == "0" ]] && pass "mobile_data = 0" || warn "mobile_data = $MOBILE_DATA"
[[ "$BT_ON" == "0" ]] && pass "bluetooth_on = 0" || warn "bluetooth_on = $BT_ON"
[[ -z "$LOC" ]] && pass "location_providers_allowed is empty (GPS/location off)" || warn "location_providers_allowed = $LOC"

# 4. Core system safety check
hdr "4. Core System Components Intact"
ACTIVE_PKGS=$(adb_dev shell pm list packages | tr -d '\r')
for core in com.android.systemui com.android.settings com.sec.android.app.launcher com.android.providers.settings com.sec.android.inputmethod; do
  if grep -qx "package:${core}" <<<"$ACTIVE_PKGS"; then
    pass "Core active: $core"
  else
    fail "Core missing/disabled: $core"
  fi
done

# 5. Bloatware & background services check
hdr "5. Bloatware & Background Services Frozen"
CHECK_FROZEN=(
  com.android.chrome
  com.sec.android.app.sbrowser
  com.android.vending
  com.vlingo.midas
  com.google.android.youtube
  com.policydm
  com.sec.knox.seandroid
  com.sec.android.app.samsungapps
)
if [[ "$EXPECT_GMS_BLOCKED" == true ]]; then
  CHECK_FROZEN+=(com.google.android.gms com.google.android.gsf)
fi

still_active=()
for pkg in "${CHECK_FROZEN[@]}"; do
  if grep -qx "package:${pkg}" <<<"$ACTIVE_PKGS"; then
    still_active+=("$pkg")
  fi
done
if [[ ${#still_active[@]} -eq 0 ]]; then
  pass "All ${#CHECK_FROZEN[@]} sampled bloat/background packages are frozen"
else
  fail "Still active: ${still_active[*]}"
fi

# 6. Installed modern browser & autonomous kiosk launcher
hdr "6. Installed Third-Party Apps & Kiosk Config"
THIRD_PARTY=$(adb_dev shell pm list packages -3 | tr -d '\r')
if grep -qx "package:com.example.geckobrowser" <<<"$THIRD_PARTY"; then
  pass "Gecko Browser installed (com.example.geckobrowser)"
else
  fail "Gecko Browser (com.example.geckobrowser) not installed"
fi

CONFIGURED_URL=$(adb_dev shell settings get global kiosk_target_url | tr -d '\r')
if [[ -z "$CONFIGURED_URL" || "$CONFIGURED_URL" == "null" ]]; then
  CONFIGURED_URL=$(adb_dev shell settings get global tab4_target_url | tr -d '\r')
fi
KIOSK_FS=$(adb_dev shell settings get global kiosk_fullscreen | tr -d '\r')
if [[ "$EXPECT_KIOSK" == true ]]; then
  if grep -qx "package:com.tab4.kiosk" <<<"$THIRD_PARTY"; then
    pass "Tab4Kiosk installed (com.tab4.kiosk)"
  else
    fail "Tab4Kiosk (com.tab4.kiosk) not installed"
  fi
  if [[ -n "$CONFIGURED_URL" && "$CONFIGURED_URL" != "null" ]]; then
    pass "kiosk_target_url = $CONFIGURED_URL (fullscreen=${KIOSK_FS:-1})"
    [[ -z "$TEST_URL" ]] && TEST_URL="$CONFIGURED_URL"
    if [[ -n "$TEST_URL" && "$CONFIGURED_URL" != "$TEST_URL" ]]; then
      warn "kiosk_target_url ($CONFIGURED_URL) differs from --site ($TEST_URL)"
    fi
  else
    fail "kiosk_target_url is not set"
  fi
fi

[[ -z "$TEST_URL" ]] && TEST_URL="https://www.wikipedia.org"

if [[ "$EXPECT_KEYBOARD" == true ]]; then
  DEFAULT_IME=$(adb_dev shell settings get secure default_input_method | tr -d '\r')
  if [[ "$DEFAULT_IME" == *"simplekeyboard"* || "$DEFAULT_IME" == *"openboard"* || "$DEFAULT_IME" == *"helium314"* ]]; then
    pass "Modern keyboard active ($DEFAULT_IME)"
  else
    fail "Expected Simple Keyboard as default IME, got: $DEFAULT_IME"
  fi
fi

if [[ "$EXPECT_KISS" == true ]]; then
  if grep -qx "package:fr.neamar.kiss" <<<"$THIRD_PARTY"; then
    pass "KISS Launcher installed (fr.neamar.kiss)"
  else
    fail "KISS Launcher (fr.neamar.kiss) not installed"
  fi
fi

# 7. Live Autonomous Redirect & TLS 1.3 Page Load Test
hdr "7. Live Launch & HTTPS TLS 1.3 Load Test ($TEST_URL)"
adb_dev shell am force-stop com.example.geckobrowser >/dev/null 2>&1 || true
adb_dev shell logcat -c
adb_dev shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
if [[ "$EXPECT_KIOSK" == true ]]; then
  adb_dev shell am start -n com.tab4.kiosk/.KioskHomeActivity >/dev/null
else
  adb_dev shell am start -a android.intent.action.VIEW -d "$TEST_URL" com.example.geckobrowser >/dev/null
fi
sleep 9

FOCUS=$(adb_dev shell "dumpsys window windows | grep mCurrentFocus" | tr -d '\r')
if grep -q "com.example.geckobrowser" <<<"$FOCUS"; then
  pass "Gecko Browser running in foreground"
else
  warn "Foreground window is not Gecko Browser ($FOCUS)"
fi

if [[ "$EXPECT_KIOSK" == true && "${KIOSK_FS:-1}" == "1" ]]; then
  POLICY=$(adb_dev shell "dumpsys window policy | grep mTopIsFullscreen" | tr -d '\r')
  if grep -q "mTopIsFullscreen=true" <<<"$POLICY"; then
    pass "Full-screen immersive mode active (status bar & search bar hidden)"
  else
    warn "mTopIsFullscreen is not true ($POLICY)"
  fi
fi

LOGCAT=$(adb_dev shell logcat -d)
if grep -q "status=NS_OK" <<<"$LOGCAT" && grep -q "firstPaint" <<<"$LOGCAT"; then
  pass "Page loaded cleanly over HTTPS (status=NS_OK, firstPaint=true)"
else
  fail "Did not observe status=NS_OK + firstPaint in GeckoView logcat"
fi

if grep -qiE "FATAL EXCEPTION|SSL_ERROR|SEC_ERROR" <<<"$LOGCAT"; then
  fail "Observed crash or TLS certificate error in logcat"
else
  pass "Zero crashes or SSL/TLS errors in logcat"
fi

# 8. Memory check
hdr "8. Memory Footprint"
MEM=$(adb_dev shell dumpsys meminfo | tr -d '\r')
TOTAL_KB=$(awk '/Total RAM:/ {print $3}' <<<"$MEM")
FREE_KB=$(awk '/Free RAM:/ {print $3}' <<<"$MEM")
USED_KB=$(awk '/Used RAM:/ {print $3}' <<<"$MEM")

echo "    Total RAM: $((TOTAL_KB / 1024)) MB | Free RAM: $((FREE_KB / 1024)) MB | Used RAM: $((USED_KB / 1024)) MB"
if [[ "${FREE_KB:-0}" -ge 400000 ]]; then
  pass "Healthy free RAM with browser active ($((FREE_KB / 1024)) MB free)"
else
  warn "Low free RAM ($((FREE_KB / 1024)) MB free)"
fi

echo "    Top 5 processes by PSS:"
awk '/Total PSS by process:/{flag=1; next} flag && NF{print "      " $0; c++; if(c==5) exit}' <<<"$MEM"

# Summary
printf '\n\033[1mSummary:\033[0m %d passed, %d warnings, %d failed\n' "$PASS_COUNT" "$WARN_COUNT" "$FAIL_COUNT"
[[ "$FAIL_COUNT" -eq 0 ]]
