#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
JAVA_HOME="${JAVA_HOME:?Set JAVA_HOME to a JDK 17+ directory}"
ANDROID_JAR="${ANDROID_JAR:?Set ANDROID_JAR to platforms/android-19/android.jar}"
BUILD_TOOLS="${BUILD_TOOLS:?Set BUILD_TOOLS to build-tools directory containing aapt2, d8, zipalign, apksigner}"

WORK="$DIR/.build"
rm -rf "$WORK"
mkdir -p "$WORK/classes" "$WORK/dex"

# 1. Compile Java sources targeting Java 8 bytecode for Android 4.4 (SDK 19)
"$JAVA_HOME/bin/javac" \
  --release 8 \
  -cp "$ANDROID_JAR" \
  -d "$WORK/classes" \
  "$DIR/src/com/tab4/kiosk/KioskHomeActivity.java"

# 2. Convert .class files to Dalvik DEX targeting min-api 19
JAVA_HOME="$JAVA_HOME" PATH="$JAVA_HOME/bin:$PATH" \
  "$BUILD_TOOLS/d8" \
  --min-api 19 \
  --lib "$ANDROID_JAR" \
  --output "$WORK/dex" \
  "$WORK/classes/com/tab4/kiosk/"*.class

# 3. Link AndroidManifest.xml into base APK
"$BUILD_TOOLS/aapt2" link \
  -o "$WORK/unsigned.apk" \
  -I "$ANDROID_JAR" \
  --manifest "$DIR/AndroidManifest.xml" \
  --min-sdk-version 19 \
  --target-sdk-version 19

# 4. Inject classes.dex into APK
python3 - "$WORK/unsigned.apk" "$WORK/dex/classes.dex" <<'EOF'
import sys, zipfile
apk_path, dex_path = sys.argv[1], sys.argv[2]
with zipfile.ZipFile(apk_path, "a", compression=zipfile.ZIP_DEFLATED) as zf:
    zf.write(dex_path, "classes.dex")
EOF

# 5. Align APK
"$BUILD_TOOLS/zipalign" -f 4 "$WORK/unsigned.apk" "$WORK/aligned.apk"

# 6. Generate deterministic local keystore if needed & sign with V1+V2 (Android 4.4 requires V1)
KEYSTORE="$DIR/tab4kiosk.keystore"
if [[ ! -f "$KEYSTORE" ]]; then
  "$JAVA_HOME/bin/keytool" -genkeypair -v \
    -keystore "$KEYSTORE" \
    -storepass tab4kiosk \
    -keypass tab4kiosk \
    -alias tab4kiosk \
    -keyalg RSA \
    -keysize 2048 \
    -validity 10000 \
    -dname "CN=Tab4 Kiosk, OU=Kiosk, O=Local, C=US"
fi

JAVA_HOME="$JAVA_HOME" PATH="$JAVA_HOME/bin:$PATH" \
  "$BUILD_TOOLS/apksigner" sign \
  --ks "$KEYSTORE" \
  --ks-pass pass:tab4kiosk \
  --key-pass pass:tab4kiosk \
  --ks-key-alias tab4kiosk \
  --min-sdk-version 19 \
  --v1-signing-enabled true \
  --v2-signing-enabled true \
  --out "$DIR/Tab4Kiosk.apk" \
  "$WORK/aligned.apk"

JAVA_HOME="$JAVA_HOME" PATH="$JAVA_HOME/bin:$PATH" \
  "$BUILD_TOOLS/apksigner" verify --min-sdk-version 19 --verbose "$DIR/Tab4Kiosk.apk"

rm -rf "$WORK"
ls -lh "$DIR/Tab4Kiosk.apk"
