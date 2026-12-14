# Samsung Galaxy Tab 4 Autonomous Kiosk Setup

Automated, non-root ADB setup for turning a Samsung Galaxy Tab 4 (Android 4.4.2 KitKat / 5.x Lollipop, `armeabi-v7a`) into a fast, low-RAM, autonomous full-screen web kiosk with modern TLS 1.3 and web standards (**GeckoView 118**).

## What It Does

1. **System & Radio Tuning** — Disables all UI animations (`0`), mobile data, Bluetooth, GPS/location, and swipe lockscreen (`lockscreen.disabled=1`), enables AC+USB stay-awake (`stay_on_while_plugged_in=3`), and keeps Wi-Fi reliable across reboots.
2. **Aggressive Non-Root Debloat** — Freezes 112+ pre-installed Samsung, Google, Play Services/GSF, Knox, OTA/DM, AllShare, and carrier background packages (`pm block` on Android 4.4; `pm disable-user` on Android 5.0+), freeing ~400 MB+ of RAM while keeping all core Android system components intact.
3. **Modern Browser (GeckoView 118)** — Installs [Gecko-Browser](https://github.com/evk25/Gecko-Browser) (with upstream-ready `fullScreenMode` + `com.example.geckobrowser.EXTRA_FULLSCREEN` support to hide both the address bar and Android status/navigation bars).
4. **Autonomous Boot-to-Site Launcher (`Tab4Kiosk.apk`)** — 17 KB Android 4.4+ `HOME` launcher that dismisses swipe keyguard on boot, waits for Wi-Fi to associate, and opens your configured URL in edge-to-edge fullscreen without touching the tablet. Includes **Open Now / Set Default Address / Wi-Fi / Settings** buttons so you can change the server IP/URL right on the tablet whenever moving across networks (no ADB or reflashing needed).
5. **Minimal Modern Keyboard (Simple Keyboard)** — Installs **Simple Keyboard** (`v5.36` on Android 4.4 / `v5.37` on Android 5.0+, ~822 KB) — a clean Material/Gboard-style keyboard with no autocorrect, no suggestion bar, and no dictionary bloat — and automatically enables/activates it via `adb shell ime enable` / `ime set` (keeping Samsung's stock keyboard as a fallback).

## Quick Start

```bash
# 1. (Optional) Save defaults for deploying multiple tablets
cp tab4.conf.example tab4.conf   # set TARGET_SITE="https://your-site.example.com"

# 2. Run setup (add --setup-udev once on a new Linux host)
./optimize_tab4.sh --site https://your-site.example.com

# 3. One-time tap on the tablet:
#    Press Home -> select "Tab4 Kiosk" -> "Always"

# 4. Run full post-setup PASS/FAIL verification
./verify_tab4.sh
```

## Runtime Configuration (No APK Rebuild Needed)

Change the target site or fullscreen state on any already-configured tablet in 1 second:

```bash
./set_site.sh https://example.com
./set_site.sh https://example.com --fullscreen 0   # show address + status bars
```

Or via `adb shell settings put global`:

| Key | Default | Description |
|---|---|---|
| `kiosk_target_url` | `https://www.wikipedia.org` | URL launched on boot & Home press |
| `kiosk_fullscreen` | `1` | `1` = pass `EXTRA_FULLSCREEN=true` (hides search + status bars), `0` = normal browser chrome |
| `kiosk_browser_pkg` | `com.example.geckobrowser` | Target browser package |
| `kiosk_launch_delay_ms` | `1200` | Splash delay (ms) before redirecting (window to tap Wi-Fi/Settings) |
| `kiosk_paused` | `0` | Set to `1` to pause auto-redirect for maintenance |

## Repository Contents

- `optimize_tab4.sh` — Full setup, debloat, APK installation, kiosk config, reboot, and `--rollback`.
- `verify_tab4.sh` — Post-setup PASS/WARN/FAIL verification suite (animations, Wi-Fi, core safety, frozen bloat, kiosk config, fullscreen check, live page load, RAM).
- `set_site.sh` — Update `kiosk_target_url` / `kiosk_fullscreen` on a live tablet.
- `open_site.sh` — Wake tablet and open an ad-hoc URL in Gecko Browser.
- `tab4.conf.example` — Config template for multi-tablet batch deployments.
- `tab4_setup.md` — Manual ADB runbook.
- `kiosk-launcher/` — Source code, manifest, build script, and prebuilt 13 KB `Tab4Kiosk.apk`.

## Upstream-Ready `Gecko-Browser` Fullscreen Feature

The `feat/fullscreen-mode` branch in [evk25/Gecko-Browser](https://github.com/evk25/Gecko-Browser/tree/feat/fullscreen-mode) adds a generic, upstream-ready full-screen mode:
- **In-app setting:** **Settings → UI Settings → Full-screen mode (hide address bar and system bars)** (`fullScreenMode` in `settingsPrefs`)
- **Intent extra:** `com.example.geckobrowser.EXTRA_FULLSCREEN` (boolean) for external launchers and automation

On a fresh machine, `optimize_tab4.sh` looks for a Gecko Browser APK in this order:
1. Local build (`apks/GeckoBrowser-<abi>.apk` or `Gecko-Browser/app/build/outputs/apk/release/app-<abi>-release.apk`)
2. Latest GitHub Release from `evk25/Gecko-Browser`
3. Upstream `Basket5125/Gecko-Browser` v0.7.0 fallback (without `EXTRA_FULLSCREEN`)

## Rollback

```bash
./optimize_tab4.sh --rollback
```
