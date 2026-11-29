# Task: Strip Samsung Galaxy Tab 4 & Install Modern Browser via ADB

## Objective
Optimize a connected Samsung Galaxy Tab 4 for minimal RAM overhead and install a modern web browser with up-to-date TLS/SSL root certificates using ADB on local port `5037`.

## Environment & Constraints
- **Host OS:** Linux
- **ADB Server Socket:** `tcp:localhost:5037` (default local ADB daemon port)
- **Target Device:** Samsung Galaxy Tab 4 (typically Android 4.4.2 KitKat or 5.0.2/5.1.1 Lollipop, `armeabi-v7a`)
- **Non-Root Execution:** Do not assume root (`su`). Use `--user 0` package freezing (`pm disable-user` / `pm hide`).
- **Safety:** Do not disable core Android system components (`com.android.systemui`, `com.android.settings`, `com.sec.android.app.launcher`, `com.android.providers.*`).

---

## Execution Steps

### Step 1: Verify ADB Server & Device Connection
Ensure the ADB server on port `5037` is reachable and the target device is in the `device` state (not `unauthorized` or `offline`).

```bash
export ADB_SERVER_SOCKET=tcp:localhost:5037
adb devices -l
```

* **If no device is listed:** Check USB connection or verify `udev` rule for Samsung (`idVendor=="04e8"`).
* **If state is `unauthorized`:** Pause and prompt the user to accept the RSA debugging dialog on the tablet screen.

---

### Step 2: Query OS Version, SDK Level, and CPU Architecture

Inspect the device properties to determine the compatible browser APK and package-disabling syntax:

```bash
ANDROID_VER=$(adb shell getprop ro.build.version.release | tr -d '\r')
SDK_INT=$(adb shell getprop ro.build.version.sdk | tr -d '\r')
CPU_ABI=$(adb shell getprop ro.product.cpu.abi | tr -d '\r')
echo "Android: $ANDROID_VER | SDK: $SDK_INT | ABI: $CPU_ABI"
```

---

### Step 3: Disable System Animations & Background Telemetry

Set all animation scales to `0` to eliminate UI transition latency:

```bash
adb shell settings put global window_animation_scale 0
adb shell settings put global transition_animation_scale 0
adb shell settings put global animator_duration_scale 0
```

Verify settings applied:

```bash
adb shell settings get global window_animation_scale
adb shell settings get global transition_animation_scale
adb shell settings get global animator_duration_scale
```

---

### Step 4: Freeze Pre-Installed Samsung & Google Bloatware

Inspect installed system packages (`adb shell pm list packages -s`) and disable non-essential consumer apps. Use `pm disable-user --user 0` (SDK >= 21) with fallback to `pm hide` (SDK >= 21) or `pm block` (SDK 19 KitKat):

```bash
BLOAT_PACKAGES=(
  "com.sec.chaton"
  "flipboard.app"
  "com.vlingo.midas"                  # S Voice
  "com.google.android.talk"           # Hangouts
  "com.google.android.apps.plus"      # Google+
  "com.google.android.gm"             # Gmail
  "com.google.android.apps.maps"      # Google Maps
  "com.google.android.youtube"        # YouTube
  "com.google.android.music"          # Google Play Music
  "com.google.android.videos"         # Google Play Movies
  "com.google.android.apps.books"     # Google Play Books
  "com.google.android.apps.magazines" # Google Play Newsstand
  "com.samsung.android.scloud"        # Samsung Cloud
  "com.sec.android.widgetapp.samsungapps"
  "com.sec.android.app.samsungapps"   # Galaxy Apps
  "com.sec.android.app.sbrowser"      # Stock Samsung Browser
  "com.android.chrome"                # Outdated Stock Chrome
  "com.android.vending"               # Google Play Store
)

for pkg in "${BLOAT_PACKAGES[@]}"; do
  if adb shell pm list packages | grep -q "^package:${pkg}\r*$"; then
    adb shell pm block "$pkg" 2>/dev/null || adb shell pm disable-user --user 0 "$pkg" 2>/dev/null || adb shell pm hide "$pkg" 2>/dev/null || true
    echo "Disabled: $pkg"
  fi
done
```

---

### Step 5: Fetch & Sideload a Modern Browser APK

Select and download a browser binary matching `$SDK_INT` and `$CPU_ABI` (bundled root certificates are mandatory because Android 4.4/5.x system CA stores are expired):

1. **If `$SDK_INT` >= 21 (Android 5.0+):**
   * Download **Fennec F-Droid** (last API 21-compatible build, e.g., `org.mozilla.fennec_fdroid` v127.0.2 / v128.0.0 for `armeabi-v7a`) from the F-Droid archive (`https://f-droid.org/archive/`), OR **Firefox Klar / Focus** (API 21 `armeabi-v7a` build).

2. **If `$SDK_INT` == 19 (Android 4.4.2 KitKat):**
   * Download **GecKat** (GeckoView 118 port for Android 4.4+, `armeabi-v7a`) or **Bromite v83.0.4103.119** (`arm_ChromePublic.apk` from `bromite/bromite` GitHub releases).

Install the downloaded APK:

```bash
adb install -r /tmp/target-browser.apk
```

---

### Step 6: Verification & Memory Check

1. Identify the newly installed browser package name:
```bash
BROWSER_PKG=$(adb shell pm list packages -3 | tr -d '\r' | sed 's/package://' | tail -n 1)
echo "Installed browser: $BROWSER_PKG"
```

2. Launch the browser directly to a modern TLS 1.3 HTTPS endpoint to confirm certificate validation succeeds:
```bash
adb shell am start -a android.intent.action.VIEW -d "https://www.wikipedia.org" "$BROWSER_PKG"
```

3. Check available free RAM to confirm background overhead is reduced:
```bash
adb shell dumpsys meminfo | grep -E "Total RAM|Free RAM"
```

## Rollback Instructions

If any system app needs to be restored:

```bash
adb shell pm enable <package_name>
# Or on Android 5.0+ (if hidden):
adb shell pm unhide <package_name>
# Or on Android 4.4 KitKat (if blocked):
adb shell pm unblock <package_name>
```
