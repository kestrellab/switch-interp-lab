#!/bin/sh
# Builds melonDS DS (JesseTG/melonds-ds, GPL-3.0), the Nintendo DS core Kestrel Lab uses for Nintendo Wi-Fi Connection
# play, for iOS and packages it as Cores/melondsds_libretro.xcframework.
#
# Why a second DS core: the libretro/melonDS core the app plays DS games on (Tools/build_core_classic.sh) is melonDS
# 0.9.x without libslirp and with a built-in firmware that has no Wi-Fi settings, so its games never reach the internet.
# melonDS DS is melonDS 1.x with libslirp built in (no glib), a generated firmware whose access point ("melonAP") takes a
# DNS server from the core option melonds_firmware_wfc_dns, and the WFC login kept in <system>/melonDS DS/wfcsettings.bin.
# The app starts a DS game on it only while Nintendo Wi-Fi is on for that game (OnlinePlay.dsWFCCoreInstalled).
#
# Everything melonDS DS needs (melonDS itself, libslirp, libretro-common, fmt, glm, zlib...) is fetched by its own
# CMake at the versions its release pins. No JIT, no OpenGL: the software renderer, as with the other DS core.
# Usage: Tools/build_core_melondsds.sh [all]     (needs cmake and Xcode; JOBS=6 by default)
set -e
cd "$(dirname "$0")/.."
ROOT="$PWD"
# Release 1.4.0
COMMIT=f394adbacb5722ee97c1b37c8064da9a25818310
SRC="$ROOT/Vendor/melonds-ds"
WORK="$ROOT/Vendor/build-melondsds"
OUT="$ROOT/Cores"
NAME=melondsds_libretro
MIN_IOS=15.0
JOBS="${JOBS:-6}"

if [ ! -d "$SRC/.git" ]; then
  mkdir -p "$SRC"
  git -C "$SRC" init -q
  git -C "$SRC" remote add origin https://github.com/JesseTG/melonds-ds.git
fi
if ! git -C "$SRC" cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
  git -C "$SRC" fetch -q --depth=1 origin "$COMMIT"
fi
git -C "$SRC" checkout -q --force "$COMMIT"
for PATCH in "$ROOT"/Tools/patches/melondsds-*.patch; do
  if [ -f "$PATCH" ]; then git -C "$SRC" apply "$PATCH"; fi
done

build_slice() { # <name> <sdk>
  SLICE="$1"; SDK="$2"
  cmake -S "$SRC" -B "$WORK/$SLICE" -G "Unix Makefiles" \
    -DCMAKE_BUILD_TYPE=Release -DCMAKE_POSITION_INDEPENDENT_CODE=ON \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$SDK" -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_SYSTEM_PROCESSOR=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET="$MIN_IOS" \
    -DBUILD_AS_SHARED_LIBRARY=ON -DENABLE_JIT=OFF -DENABLE_OPENGL=OFF -DENABLE_NETWORKING=ON \
    -DTRACY_ENABLE=OFF -DBUILD_TESTING=OFF > "$WORK/$SLICE.configure.log" 2>&1
  cmake --build "$WORK/$SLICE" --target "$NAME" -j "$JOBS" > "$WORK/$SLICE.build.log" 2>&1
  LIB=$(find "$WORK/$SLICE" -name "*$NAME*.dylib" -type f | head -n 1)
  if [ -z "$LIB" ]; then
    echo "No $NAME dylib in $WORK/$SLICE" >&2
    exit 1
  fi
  FW="$WORK/$SLICE/$NAME.framework"
  rm -rf "$FW" && mkdir -p "$FW"
  cp "$LIB" "$FW/$NAME"
  strip -x "$FW/$NAME"
  install_name_tool -id "@rpath/$NAME.framework/$NAME" "$FW/$NAME"
  cat > "$FW/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>app.texel.core.melondsds</string>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.4.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>$MIN_IOS</string>
</dict></plist>
PLIST
  cp "$SRC/LICENSE" "$FW/LICENSE"
  echo "melonDS DS 1.4.0 ($COMMIT), https://github.com/JesseTG/melonds-ds, built by Tools/build_core_melondsds.sh" > "$FW/SOURCE"
}

mkdir -p "$WORK" "$OUT"
# The simulator slice goes first so a build problem shows up before the device build.
build_slice sim iphonesimulator
build_slice ios iphoneos
rm -rf "$OUT/$NAME.xcframework"
xcodebuild -create-xcframework \
  -framework "$WORK/ios/$NAME.framework" \
  -framework "$WORK/sim/$NAME.framework" \
  -output "$OUT/$NAME.xcframework"
"$ROOT/Tools/privacy/package-core-manifest.sh" "$OUT/$NAME.xcframework"
echo "Built $OUT/$NAME.xcframework"
