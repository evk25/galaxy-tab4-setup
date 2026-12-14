#!/usr/bin/env bash
# ==============================================================================
# optimize_tab4.sh
# End-to-end setup, debloat, radio tuning, autonomous boot-to-site kiosk
# launcher (Tab4Kiosk), and modern TLS 1.3 browser (GeckoView 118) installer
# for Samsung Galaxy Tab 4 (Android 4.4.2 KitKat / 5.x) over ADB (port 5037).
# ==============================================================================
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

# Defaults (can be overridden by tab4.conf or CLI flags)
SERIAL=""
CONFIG_FILE="${SCRIPT_DIR}/tab4.conf"
SETUP_UDEV=false
KEEP_GMS=false
KIOSK_MODE=true
KIOSK_FULLSCREEN=true
KIOSK_LAUNCH_DELAY_MS=2000
INSTALL_KEYBOARD=true
INSTALL_KISS=false
DISABLE_RADIOS=true
STAY_AWAKE_PLUGGED=true
DISABLE_LOCKSCREEN=true
CONFIGURE_BROWSER_PREFS=false
DO_REBOOT=true
DO_ROLLBACK=false
TARGET_SITE=""
CACHE_DIR="/tmp/tab4-apks"

export ADB_SERVER_SOCKET="${ADB_SERVER_SOCKET:-tcp:localhost:5037}"

# Verified APK paths & URLs
GECKO_VER="0.7.0"
GECKO_FORK_REPO="${GECKO_FORK_REPO:-evk25/Gecko-Browser}"
GECKO_FORK_BASE_URL="https://github.com/${GECKO_FORK_REPO}/releases/latest/download"
GECKO_UPSTREAM_BASE_URL="https://github.com/Basket5125/Gecko-Browser/releases/download/v${GECKO_VER}"
SIMPLE_KB_KITKAT_URL="https://f-droid.org/archive/rkr.simplekeyboard.inputmethod_132.apk" # v5.36 (minSdk 19, 822 KB)
SIMPLE_KB_LOLLIPOP_URL="https://f-droid.org/archive/rkr.simplekeyboard.inputmethod_133.apk" # v5.37 (minSdk 21)
KISS_KITKAT_URL="https://f-droid.org/archive/fr.neamar.kiss_219.apk" # v3.24.2 (minSdk 15)
KISS_LOLLIPOP_URL="https://github.com/Neamar/KISS/releases/download/v3.29.0/KISS-v3.29.0.apk" # minSdk 21
KIOSK_APK="${SCRIPT_DIR}/kiosk-launcher/Tab4Kiosk.apk"

# Load optional config file first (CLI flags below override it)
for ((i=1; i<=$#; i++)); do
  if [[ "${!i}" == "--config" ]]; then
    j=$((i+1))
    CONFIG_FILE="${!j:?Missing config file path}"
  fi
done
if [[ -f "$CONFIG_FILE" ]]; then
  # shellcheck disable=SC1090
  source "$CONFIG_FILE"
fi

usage() {
  cat <<'EOF'
Usage: ./optimize_tab4.sh [OPTIONS]

Options:
  --site <url>         Optional initial website URL (if omitted, set anytime on-screen via "Set Default Address")
  --config <file>      Load settings from a config file (default: ./tab4.conf if present)
  --serial <id>        Target a specific ADB device serial (auto-detected if only 1)
  --setup-udev         Install Samsung USB udev rule (/etc/udev/rules.d/51-android.rules) via sudo
  --kiosk              Install Tab4Kiosk boot-to-site Home launcher (default: enabled)
  --no-kiosk           Skip Tab4Kiosk launcher (installs KISS Launcher instead unless --no-kiss)
  --fullscreen         Hide search bar & status bar in Gecko Browser (default: enabled)
  --no-fullscreen      Show normal browser address bar & status bar
  --kiosk-delay <ms>   Delay before Tab4Kiosk opens browser (default: 2000 ms)
  --configure-browser  Also push Gecko Browser settingsPrefs.xml (homepage, blockAds, Extra Lite,
                       autoHideBar, clearTabsOnExit) via `adb restore` (requires 1 tap on tablet)
  --keep-gms           Keep Google Play Services / GSF enabled
  --no-keyboard        Skip installing Simple Keyboard (lightweight, modern, no autocorrect)
  --kiss               Also install lightweight KISS Launcher
  --no-kiss            Skip KISS Launcher
  --no-radios          Do not disable mobile data, Bluetooth, or Location
  --no-stay-awake      Do not keep screen awake while plugged in
  --no-reboot          Skip rebooting the tablet at the end
  --rollback           Re-enable/unblock all packages from this script and restore settings
  -h, --help           Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --site|--test-url)   TARGET_SITE="${2:?Missing URL}"; shift 2 ;;
    --config)            shift 2 ;; # already sourced above
    --serial)            SERIAL="${2:?Missing serial}"; shift 2 ;;
    --setup-udev)        SETUP_UDEV=true; shift ;;
    --kiosk)             KIOSK_MODE=true; shift ;;
    --no-kiosk)          KIOSK_MODE=false; INSTALL_KISS=true; shift ;;
    --fullscreen)        KIOSK_FULLSCREEN=true; shift ;;
    --no-fullscreen)     KIOSK_FULLSCREEN=false; shift ;;
    --kiosk-delay)       KIOSK_LAUNCH_DELAY_MS="${2:?Missing delay}"; shift 2 ;;
    --configure-browser) CONFIGURE_BROWSER_PREFS=true; shift ;;
    --keep-gms)          KEEP_GMS=true; shift ;;
    --keyboard)          INSTALL_KEYBOARD=true; shift ;;
    --no-keyboard)       INSTALL_KEYBOARD=false; shift ;;
    --kiss)              INSTALL_KISS=true; shift ;;
    --no-kiss)           INSTALL_KISS=false; shift ;;
    --no-radios|--no-airplane) DISABLE_RADIOS=false; shift ;;
    --no-stay-awake)     STAY_AWAKE_PLUGGED=false; shift ;;
    --no-reboot)         DO_REBOOT=false; shift ;;
    --rollback)          DO_ROLLBACK=true; shift ;;
    -h|--help)           usage; exit 0 ;;
    *)                   echo "Unknown option: $1" >&2; usage; exit 1 ;;
  esac
done

log()  { printf '\n\033[1;34m==>\033[0m \033[1m%s\033[0m\n' "$*"; }
info() { printf '    %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
err()  { printf '\033[1;31m[ERR]\033[0m %s\n' "$*" >&2; }

for cmd in adb curl; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    err "Required command '$cmd' not found in PATH. Install it (e.g., sudo apt install android-tools-adb curl)."
    exit 1
  fi
done

# ------------------------------------------------------------------------------
# Package Lists (strictly excludes core Android system components:
# systemui, settings, launcher, providers.*, inputmethod, packageinstaller, etc.)
# ------------------------------------------------------------------------------
CONSUMER_BLOAT=(
  "com.sec.chaton"
  "flipboard.app"
  "com.vlingo.midas"
  "com.google.android.talk"
  "com.google.android.apps.plus"
  "com.google.android.gm"
  "com.google.android.apps.maps"
  "com.google.android.youtube"
  "com.google.android.music"
  "com.google.android.videos"
  "com.google.android.apps.books"
  "com.google.android.apps.magazines"
  "com.google.android.street"
  "com.google.android.feedback"
  "com.samsung.android.scloud"
  "com.samsung.android.scloud.auth"
  "com.samsung.android.scloud.proxy.calendar"
  "com.samsung.android.scloud.proxy.contacts"
  "com.samsung.android.scloud.proxy.memo"
  "com.samsung.android.scloud.proxy.sbrowser"
  "com.samsung.android.scloud.proxy.snote3"
  "com.samsung.android.scloud.quota"
  "com.samsung.android.scloud.sync"
  "com.sec.android.widgetapp.samsungapps"
  "com.sec.android.app.samsungapps"
  "com.sec.android.app.sbrowser"
  "com.sec.android.app.sbrowsertry"
  "com.android.chrome"
  "com.android.vending"
  "com.skyfire.browser.toolbar.att"
  "com.yellowpages.androidtablet.ypmobile"
  "com.callpod.android_apps.keeper"
  "com.sec.yosemite.tab"
  "com.samsung.everglades.video"
  "com.samsung.app.video"
  "com.samsung.android.app.lounge"
  "com.samsung.android.app.watchmanagerstub"
  "com.sec.android.app.sns3"
  "com.sec.android.app.SamsungContentsAgent"
  "com.sec.spp.push"
  "com.sec.android.widgetapp.at.hero.accuweather"
  "com.sec.android.daemonapp"
  "sstream.app"
  "com.amazon.kindle"
  "com.att.android.digitallocker"
  "com.beatsmusic.android.client"
  "com.blurb.checkout"
  "com.famigo.sandbox"
  "com.google.android.apps.docs"
  "com.google.android.googlequicksearchbox"
  "com.google.android.play.games"
  "com.google.android.tts"
  "com.hancom.androidpc.appwidget"
  "com.hancom.androidpc.hanupdater"
  "com.hancom.androidpc.launcher.shared"
  "com.hancom.androidpc.viewer.launcher"
  "com.hancom.office.hcell.viewer.hcell_viewer_apk"
  "com.hancom.office.hshow.viewer.hshow_viewer_apk"
  "com.hancom.office.hword.viewer.hword_apk"
  "com.m.att"
  "com.nuance.swype.input"
  "com.osp.app.signin"
  "com.sec.android.pagebuddynotisvc"
  "com.smartcom"
  "com.synchronoss.dcs.att.r2g"
  "com.wavemarket.waplauncher"
  "com.wildtangent.android"
)

GMS_PACKAGES=(
  "com.google.android.gms"
  "com.google.android.gsf"
  "com.google.android.gsf.login"
  "com.google.android.backuptransport"
  "com.google.android.configupdater"
  "com.google.android.partnersetup"
  "com.google.android.apps.uploader"
  "com.google.android.syncadapters.calendar"
  "com.google.android.syncadapters.contacts"
  "com.google.android.marvin.talkback"
)

BACKGROUND_SERVICES_BLOAT=(
  "com.policydm"
  "com.ws.dm"
  "com.wsomacp"
  "com.wssnps"
  "com.LocalFota"
  "com.sec.android.fwupgrade"
  "com.sec.enterprise.knox.cloudmdm.smdms"
  "com.sec.enterprise.knox.attestation"
  "com.sec.knox.seandroid"
  "com.sec.knox.bridge"
  "com.sec.knox.knoxsetupwizardclient"
  "com.samsung.knox.rcp.components"
  "com.samsung.klmsagent"
  "com.sec.esdk.elm"
  "com.smartcomroot"
  "com.fmm.dm"
  "com.fmm.ds"
  "com.fixmo.isa"
  "com.sec.android.allshare.service.controlshare"
  "com.sec.android.allshare.service.fileshare"
  "com.sec.android.allshare.service.mediashare"
  "com.sec.allsharecastplayer"
  "com.sec.android.nearby.mediaserver"
  "com.sec.android.app.FileShareServer"
  "com.sec.android.app.FileShareClient"
  "com.samsung.shareshot"
  "com.sec.android.Kies"
  "com.sec.android.app.wfdbroker"
  "com.dsi.ant.plugins.antplus"
  "com.dsi.ant.server"
  "com.dsi.ant.service.socket"
  "com.sec.android.app.mobileprint"
  "com.sec.app.samsungprintservice"
  "com.sec.android.wfds.printplugin"
  "com.hp.android.printservice"
  "com.epson.mobilephone.samsungprintservice"
  "com.siso.app.genericprintservice"
  "com.android.printspooler"
  "com.samsung.android.intelligenceservice"
  "com.samsung.android.providers.context"
  "com.samsung.android.service.travel"
  "com.samsung.pickuptutorial"
  "com.sec.android.gallery3d"
  "com.sec.android.app.music"
  "com.sec.android.app.videoplayer"
  "com.android.calendar"
  "com.sec.android.widgetapp.SPlannerAppWidget"
  "com.android.email"
  "com.android.exchange"
  "com.sec.att.apo"
  "com.sec.pcw.device"
  "com.sec.android.app.mt"
  "com.visionobjects.resourcemanager"
  "com.sec.android.app.worldclock"
  "com.sec.android.widgetapp.dualclockdigital"
  "com.sec.android.widgetapp.activeapplicationwidget"
  "com.sec.android.devicehelp"
  "com.sec.android.app.deskhomescreen"
  "com.sec.android.app.mediasync"
  "com.android.dreams.basic"
  "com.android.dreams.phototable"
  "com.android.wallpaper.livepicker"
)

# ------------------------------------------------------------------------------
# Step 1: Optional udev rule + ADB Connection
# ------------------------------------------------------------------------------
setup_udev_rule() {
  local rule_file="/etc/udev/rules.d/51-android.rules"
  local rule='SUBSYSTEM=="usb", ATTR{idVendor}=="04e8", MODE="0666", GROUP="plugdev"'
  if [[ -f "$rule_file" ]] && grep -q '04e8' "$rule_file"; then
    info "Samsung udev rule already present in $rule_file"
    return
  fi
  log "Installing Samsung USB udev rule (requires sudo)"
  echo "$rule" | sudo tee -a "$rule_file" >/dev/null
  sudo udevadm control --reload-rules
  sudo udevadm trigger
  info "udev rules reloaded. If the tablet is already plugged in, unplug and replug USB."
}

if [[ "$SETUP_UDEV" == true ]]; then
  setup_udev_rule
fi

log "Step 1: Verifying ADB server ($ADB_SERVER_SOCKET) & device connection"
adb start-server >/dev/null

detect_device() {
  local lines dev_serial dev_state
  mapfile -t lines < <(adb devices | awk 'NR>1 && NF>=2 {print $1 "\t" $2}')

  if [[ ${#lines[@]} -eq 0 ]]; then
    warn "No ADB devices detected."
    if [[ ! -f /etc/udev/rules.d/51-android.rules ]] || ! grep -q '04e8' /etc/udev/rules.d/51-android.rules 2>/dev/null; then
      warn "Samsung udev rule (04e8) not found. Re-run with --setup-udev or check USB debugging on the tablet."
    fi
    return 1
  fi

  if [[ -n "$SERIAL" ]]; then
    for l in "${lines[@]}"; do
      dev_serial="${l%%$'\t'*}"
      dev_state="${l##*$'\t'}"
      if [[ "$dev_serial" == "$SERIAL" ]]; then
        if [[ "$dev_state" == "unauthorized" ]]; then
          warn "Device $SERIAL is unauthorized. Tap 'Allow USB debugging' on the tablet screen..."
          return 2
        elif [[ "$dev_state" != "device" ]]; then
          warn "Device $SERIAL is in state '$dev_state'."
          return 1
        fi
        return 0
      fi
    done
    warn "Requested serial '$SERIAL' not found."
    return 1
  fi

  local authorized=() unauthorized=()
  for l in "${lines[@]}"; do
    dev_serial="${l%%$'\t'*}"
    dev_state="${l##*$'\t'}"
    if [[ "$dev_state" == "device" ]]; then
      authorized+=("$dev_serial")
    elif [[ "$dev_state" == "unauthorized" ]]; then
      unauthorized+=("$dev_serial")
    fi
  done

  if [[ ${#authorized[@]} -eq 1 ]]; then
    SERIAL="${authorized[0]}"
    return 0
  elif [[ ${#authorized[@]} -gt 1 ]]; then
    err "Multiple authorized devices connected: ${authorized[*]}"
    err "Re-run with --serial <id>."
    exit 1
  elif [[ ${#unauthorized[@]} -ge 1 ]]; then
    warn "Device (${unauthorized[0]}) is unauthorized. Accept the RSA debugging dialog on the tablet screen."
    return 2
  fi
  return 1
}

while ! detect_device; do
  read -rp "Connect the tablet / accept the USB debugging prompt, then press Enter (or Ctrl+C to abort): "
done

adb_dev() { adb -s "$SERIAL" "$@"; }

info "Connected to device: $SERIAL"
info "Target site: $TARGET_SITE | Kiosk mode: $KIOSK_MODE"
adb devices -l | grep -F "$SERIAL" || true

# ------------------------------------------------------------------------------
# Step 2: Query OS Version, SDK Level, ABI & Baseline RAM
# ------------------------------------------------------------------------------
log "Step 2: Querying device properties"
MODEL=$(adb_dev shell getprop ro.product.model | tr -d '\r')
ANDROID_VER=$(adb_dev shell getprop ro.build.version.release | tr -d '\r')
SDK_INT=$(adb_dev shell getprop ro.build.version.sdk | tr -d '\r')
CPU_ABI=$(adb_dev shell getprop ro.product.cpu.abi | tr -d '\r')

info "Model:   $MODEL"
info "Android: $ANDROID_VER (SDK $SDK_INT) | ABI: $CPU_ABI"
info "Baseline RAM:"
adb_dev shell dumpsys meminfo | grep -E "Total RAM|Free RAM|Used RAM" | tr -d '\r' | sed 's/^/    /' || true

TARGET_PACKAGES=("${CONSUMER_BLOAT[@]}" "${BACKGROUND_SERVICES_BLOAT[@]}")
if [[ "$KEEP_GMS" == false ]]; then
  TARGET_PACKAGES+=("${GMS_PACKAGES[@]}")
fi

# ------------------------------------------------------------------------------
# Optional Rollback Mode
# ------------------------------------------------------------------------------
if [[ "$DO_ROLLBACK" == true ]]; then
  log "Rollback mode: restoring packages, animations, lockscreen, and radio settings"
  adb_dev shell settings put global window_animation_scale 1
  adb_dev shell settings put global transition_animation_scale 1
  adb_dev shell settings put global animator_duration_scale 1
  adb_dev shell settings put global airplane_mode_radios cell,bluetooth,wifi,nfc
  adb_dev shell settings put global airplane_mode_on 0
  adb_dev shell settings put global mobile_data 1
  adb_dev shell settings put secure lockscreen.disabled 0
  adb_dev shell settings put global kiosk_paused 1
  adb_dev shell settings put global tab4_kiosk_paused 1
  adb_dev shell ime set com.sec.android.inputmethod/.SamsungKeypad >/dev/null 2>&1 || true
  adb_dev shell am broadcast -a android.intent.action.AIRPLANE_MODE --ez state false >/dev/null 2>&1 || true

  ALL_PKGS=$(adb_dev shell pm list packages -u | tr -d '\r')
  for pkg in "${TARGET_PACKAGES[@]}"; do
    if grep -qx "package:${pkg}" <<<"$ALL_PKGS"; then
      if [[ "$SDK_INT" -le 19 ]]; then
        adb_dev shell pm unblock "$pkg" >/dev/null 2>&1 || true
      else
        adb_dev shell pm unhide "$pkg" >/dev/null 2>&1 || true
      fi
      adb_dev shell pm enable "$pkg" >/dev/null 2>&1 || true
      info "Restored: $pkg"
    fi
  done
  log "Rollback complete. Reboot the device to apply."
  exit 0
fi

# ------------------------------------------------------------------------------
# Step 3: Animations, Radios, Lockscreen & Keep-Awake
# ------------------------------------------------------------------------------
log "Step 3: Disabling system animations & tuning power/radio settings"
adb_dev shell settings put global window_animation_scale 0
adb_dev shell settings put global transition_animation_scale 0
adb_dev shell settings put global animator_duration_scale 0
info "Animation scales: $(adb_dev shell settings get global window_animation_scale | tr -d '\r'), $(adb_dev shell settings get global transition_animation_scale | tr -d '\r'), $(adb_dev shell settings get global animator_duration_scale | tr -d '\r')"

if [[ "$DISABLE_RADIOS" == true ]]; then
  # Avoid airplane_mode_on=1 and `svc` on Samsung KitKat 4.4.2 because
  # airplane mode keeps Wi-Fi off across reboots on TouchWiz KitKat.
  adb_dev shell settings put global airplane_mode_on 0
  adb_dev shell settings put global mobile_data 0
  adb_dev shell settings put global bluetooth_on 0
  adb_dev shell settings put secure location_providers_allowed ""
  info "Disabled mobile data, Bluetooth, Location (Wi-Fi kept active across reboots)"
fi

if [[ "$STAY_AWAKE_PLUGGED" == true ]]; then
  adb_dev shell settings put global stay_on_while_plugged_in 3
  info "Screen stay-awake while plugged in (AC+USB): enabled"
fi

if [[ "$DISABLE_LOCKSCREEN" == true ]]; then
  adb_dev shell settings put secure lockscreen.disabled 1
  info "Swipe lockscreen: disabled (hands-free boot)"
fi

# ------------------------------------------------------------------------------
# Step 4: Freeze Bloatware & Background Services
# ------------------------------------------------------------------------------
log "Step 4: Freezing bloatware & background services (SDK $SDK_INT)"
INSTALLED_PKGS=$(adb_dev shell pm list packages | tr -d '\r')
frozen_count=0
skipped_count=0

for pkg in "${TARGET_PACKAGES[@]}"; do
  if ! grep -qx "package:${pkg}" <<<"$INSTALLED_PKGS"; then
    ((skipped_count += 1))
    continue
  fi
  if [[ "$SDK_INT" -le 19 ]]; then
    if adb_dev shell pm block "$pkg" 2>/dev/null | grep -q "true"; then
      info "[blocked] $pkg"
      ((frozen_count += 1))
    else
      warn "Could not block $pkg"
    fi
  else
    if adb_dev shell pm disable-user --user 0 "$pkg" >/dev/null 2>&1 || adb_dev shell pm hide "$pkg" >/dev/null 2>&1; then
      info "[disabled] $pkg"
      ((frozen_count += 1))
    else
      warn "Could not disable $pkg"
    fi
  fi
done
info "Packages frozen: $frozen_count (already absent/frozen: $skipped_count)"

# ------------------------------------------------------------------------------
# Step 5: Download & Sideload Gecko Browser 0.7.0 + Tab4Kiosk (or KISS Launcher)
# ------------------------------------------------------------------------------
mkdir -p "$CACHE_DIR"

download_cached() {
  local url="$1" dest="$2"
  if [[ -s "$dest" ]]; then
    info "Using cached APK: $dest"
    return 0
  fi
  info "Downloading $(basename "$dest")..."
  curl -fL --progress-bar -o "${dest}.part" "$url"
  mv "${dest}.part" "$dest"
}

log "Step 5: Installing Gecko Browser $GECKO_VER (GeckoView 118, TLS 1.3 + bundled CAs)"
case "$CPU_ABI" in
  arm64-v8a)   GECKO_ABI="arm64-v8a" ;;
  x86)         GECKO_ABI="x86" ;;
  x86_64)      GECKO_ABI="x86_64" ;;
  *)           GECKO_ABI="armeabi-v7a" ;;
esac
GECKO_APK="GeckoBrowser-${GECKO_VER}-${GECKO_ABI}.apk"

# Prefer locally built fork APK (includes upstream-ready fullScreenMode + EXTRA_FULLSCREEN)
LOCAL_GECKO_APK=""
for candidate in \
  "${SCRIPT_DIR}/apks/GeckoBrowser-${GECKO_ABI}.apk" \
  "${SCRIPT_DIR}/Gecko-Browser/app/build/outputs/apk/release/app-${GECKO_ABI}-release.apk" \
  "${SCRIPT_DIR}/Gecko-Browser/app/build/outputs/apk/debug/app-${GECKO_ABI}-debug.apk"; do
  if [[ -s "$candidate" ]]; then
    LOCAL_GECKO_APK="$candidate"
    break
  fi
done

if [[ -n "$LOCAL_GECKO_APK" ]]; then
  info "Using local Gecko-Browser build: $LOCAL_GECKO_APK"
  INSTALL_APK="$LOCAL_GECKO_APK"
else
  FORK_CACHE="${CACHE_DIR}/evk25-GeckoBrowser-${GECKO_ABI}.apk"
  if [[ -s "$FORK_CACHE" ]]; then
    info "Using cached fork APK: $FORK_CACHE"
    INSTALL_APK="$FORK_CACHE"
  else
    INSTALL_APK=""
    for asset in \
      "app-${GECKO_ABI}-release.apk" \
      "GeckoBrowser-${GECKO_ABI}.apk" \
      "GeckoBrowser-${GECKO_VER}-${GECKO_ABI}.apk"; do
      if curl -fsIL "${GECKO_FORK_BASE_URL}/${asset}" >/dev/null 2>&1; then
        info "Downloading ${asset} from ${GECKO_FORK_REPO} latest release..."
        download_cached "${GECKO_FORK_BASE_URL}/${asset}" "$FORK_CACHE"
        INSTALL_APK="$FORK_CACHE"
        break
      fi
    done
    if [[ -z "$INSTALL_APK" ]]; then
      warn "No published release asset found on ${GECKO_FORK_REPO}; falling back to upstream v${GECKO_VER} (no EXTRA_FULLSCREEN)."
      warn "Publish app-${GECKO_ABI}-release.apk on https://github.com/${GECKO_FORK_REPO}/releases or build locally."
      download_cached "${GECKO_UPSTREAM_BASE_URL}/${GECKO_APK}" "${CACHE_DIR}/${GECKO_APK}"
      INSTALL_APK="${CACHE_DIR}/${GECKO_APK}"
    fi
  fi
fi

if ! adb_dev install -r "$INSTALL_APK" 2>/tmp/tab4_install.err; then
  if grep -qE "INCONSISTENT_CERTIFICATES|UPDATE_INCOMPATIBLE" /tmp/tab4_install.err; then
    warn "Existing Gecko Browser has a different signing key; replacing cleanly..."
    adb_dev uninstall com.example.geckobrowser >/dev/null 2>&1 || true
    adb_dev install "$INSTALL_APK"
  else
    cat /tmp/tab4_install.err >&2
    exit 1
  fi
fi
rm -f /tmp/tab4_install.err

# Level 2 (optional): Push Gecko Browser settingsPrefs.xml via `adb restore`
if [[ "$CONFIGURE_BROWSER_PREFS" == true ]]; then
  if command -v python3 >/dev/null 2>&1; then
    log "Step 5a: Generating & restoring Gecko Browser preferences (homepage, Extra Lite, ad-blocker, fullscreen)"
    AB_FILE="${CACHE_DIR}/gecko_prefs.ab"
    FS_XML="false"
    [[ "$KIOSK_FULLSCREEN" == true ]] && FS_XML="true"
    python3 - "$TARGET_SITE" "$AB_FILE" "$FS_XML" <<'PYEOF'
import io, sys, tarfile, time
from xml.sax.saxutils import escape

url, out_path, fs_xml = sys.argv[1], sys.argv[2], sys.argv[3]
xml_body = f"""<?xml version='1.0' encoding='utf-8' standalone='yes' ?>
<map>
    <string name="homepage">{escape(url)}</string>
    <boolean name="homepageForNewTabs" value="true" />
    <boolean name="clearTabsOnExit" value="true" />
    <boolean name="autoHideBar" value="true" />
    <boolean name="fullScreenMode" value="{fs_xml}" />
    <boolean name="blockAds" value="true" />
    <boolean name="trackingProtection" value="true" />
    <int name="liteLevel" value="3" />
    <string name="tabMode">classic</string>
    <boolean name="savePasswords" value="false" />
    <boolean name="searchSuggestions" value="false" />
</map>
""".encode("utf-8")

manifest = b"1\ncom.example.geckobrowser\n1\n19\ncom.example.geckobrowser\n0\n"

buf = io.BytesIO()
with tarfile.open(fileobj=buf, mode="w", format=tarfile.USTAR_FORMAT) as tf:
    now = int(time.time())
    for name, data in [
        ("apps/com.example.geckobrowser/_manifest", manifest),
        ("apps/com.example.geckobrowser/sp/settingsPrefs.xml", xml_body),
    ]:
        ti = tarfile.TarInfo(name=name)
        ti.size = len(data)
        ti.mode = 0o600
        ti.mtime = now
        tf.addfile(ti, io.BytesIO(data))

header = b"ANDROID BACKUP\n1\n0\nnone\n"
with open(out_path, "wb") as f:
    f.write(header + buf.getvalue())
PYEOF
    warn "Tap 'Restore my data' on the tablet screen to apply Gecko Browser preferences..."
    adb_dev restore "$AB_FILE"
  else
    warn "python3 not found; skipping --configure-browser backup generation"
  fi
fi

# Level 3: Install autonomous boot-to-site Tab4Kiosk Home Launcher
if [[ "$KIOSK_MODE" == true ]]; then
  log "Step 5b: Installing & configuring autonomous Tab4Kiosk Home launcher"
  if [[ ! -f "$KIOSK_APK" ]]; then
    err "Tab4Kiosk APK not found at $KIOSK_APK"
    exit 1
  fi
  adb_dev install -r "$KIOSK_APK"
  FS_INT=0
  [[ "$KIOSK_FULLSCREEN" == true ]] && FS_INT=1
  if [[ -n "$TARGET_SITE" ]]; then
    adb_dev shell settings put global kiosk_target_url "$TARGET_SITE"
    info "Seeded kiosk_target_url = $TARGET_SITE (fullscreen=$FS_INT, delay ${KIOSK_LAUNCH_DELAY_MS}ms)"
  else
    info "No --site specified; tap 'Set Default Address' on the tablet screen to configure."
  fi
  adb_dev shell settings put global kiosk_fullscreen "$FS_INT"
  adb_dev shell settings put global kiosk_browser_pkg "com.example.geckobrowser"
  adb_dev shell settings put global kiosk_launch_delay_ms "$KIOSK_LAUNCH_DELAY_MS"
  adb_dev shell settings put global kiosk_paused 0
  info "ONE-TIME STEP ON TABLET: Press the Home button and select 'Tab4 Kiosk -> Always'."
fi

if [[ "$INSTALL_KEYBOARD" == true ]]; then
  log "Step 5c: Installing & activating Simple Keyboard (minimal Material keyboard, no autocorrect)"
  if [[ "$SDK_INT" -le 19 ]]; then
    KB_APK="${CACHE_DIR}/simple-keyboard-5.36.apk"
    download_cached "$SIMPLE_KB_KITKAT_URL" "$KB_APK"
  else
    KB_APK="${CACHE_DIR}/simple-keyboard-5.37.apk"
    download_cached "$SIMPLE_KB_LOLLIPOP_URL" "$KB_APK"
  fi
  adb_dev install -r "$KB_APK"
  KB_IME=$(adb_dev shell ime list -a -s | tr -d '\r' | grep -m 1 "simplekeyboard" || true)
  if [[ -n "$KB_IME" ]]; then
    adb_dev shell ime enable "$KB_IME" >/dev/null
    adb_dev shell ime set "$KB_IME" >/dev/null
    info "Active default keyboard: $KB_IME"
  else
    warn "Simple Keyboard installed, but could not auto-detect IME ID"
  fi
fi

if [[ "$INSTALL_KISS" == true ]]; then
  log "Step 5d: Installing lightweight KISS Launcher"
  if [[ "$SDK_INT" -le 19 ]]; then
    KISS_APK="${CACHE_DIR}/kiss-v3.24.2-kitkat.apk"
    download_cached "$KISS_KITKAT_URL" "$KISS_APK"
  else
    KISS_APK="${CACHE_DIR}/kiss-v3.29.0.apk"
    download_cached "$KISS_LOLLIPOP_URL" "$KISS_APK"
  fi
  adb_dev install -r "$KISS_APK"
fi

# ------------------------------------------------------------------------------
# Step 6: Reboot & Final Verification
# ------------------------------------------------------------------------------
if [[ "$KIOSK_MODE" == true ]]; then
  # On a fresh tablet, Android pauses on the Home chooser during boot until a default
  # Home app is selected. Prompt once before rebooting so boot completes hands-free.
  if ! adb_dev shell "dumpsys package" | grep -A 3 "com.tab4.kiosk/.KioskHomeActivity" | grep -q "mAlways=true"; then
    adb_dev shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
    adb_dev shell input keyevent KEYCODE_HOME >/dev/null 2>&1 || true
    warn "Select 'Tab4 Kiosk -> Always' on the tablet screen so reboot completes hands-free."
    read -rp "Press Enter after selecting 'Tab4 Kiosk -> Always' (or skip): "
  fi
fi

if [[ "$DO_REBOOT" == true ]]; then
  log "Step 6: Rebooting tablet to clear newly blocked processes from RAM"
  adb_dev reboot
  sleep 8
  adb_dev wait-for-device
  info "Waiting for Android boot completion..."
  until [[ "$(adb_dev shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" == "1" ]]; do
    sleep 3
  done
  sleep 8
fi

log "Verification & Launch Check"
info "Third-party packages installed:"
adb_dev shell pm list packages -3 | tr -d '\r' | sed 's/^/    /'

adb_dev shell input keyevent KEYCODE_WAKEUP >/dev/null 2>&1 || true
if [[ "$KIOSK_MODE" == true ]]; then
  if [[ -n "$TARGET_SITE" ]]; then
    info "Launching Tab4Kiosk -> $TARGET_SITE..."
    adb_dev shell am start -n com.tab4.kiosk/.KioskHomeActivity --es set_url "$TARGET_SITE" >/dev/null
  else
    info "Launching Tab4Kiosk (tap 'Set Default Address' on screen)..."
    adb_dev shell am start -n com.tab4.kiosk/.KioskHomeActivity >/dev/null
  fi
elif [[ -n "$TARGET_SITE" ]]; then
  info "Launching Gecko Browser -> $TARGET_SITE..."
  adb_dev shell am start -a android.intent.action.VIEW -d "$TARGET_SITE" com.example.geckobrowser >/dev/null
fi

sleep 6
info "Wi-Fi status: $(adb_dev shell "ip addr show wlan0 2>/dev/null | grep 'inet '" | tr -d '\r' | xargs || echo 'not connected')"
info "Current RAM:"
adb_dev shell dumpsys meminfo | grep -E "Total RAM|Free RAM|Used RAM" | tr -d '\r' | sed 's/^/    /' || true

log "Done! Run ./verify_tab4.sh --site \"$TARGET_SITE\" to execute the full PASS/FAIL checklist."
