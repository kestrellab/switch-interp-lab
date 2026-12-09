#!/bin/bash
# Builds boot_runner for the arm64 iOS Simulator. Usage: Tools/boot-tests/build_runner.sh <output path>
# The app's Vulkan frontend half (Texel/Emulation/HardwareRender) is compiled in unchanged, so Vulkan cores are
# driven by the app's own code.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
hw="$here/../../Texel/Emulation/HardwareRender"
out=${1:-build/boot_runner}
mkdir -p "$(dirname "$out")"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios18.0-simulator -fobjc-arc -O1 -g -Wall -Wno-unused-result \
  -DGLES_SILENCE_DEPRECATION -DBOOTTEST_VULKAN -I "$here/../../Cores/include" -I "$hw" \
  "$here/boot_runner.m" "$hw/TexelHardwareRender.c" "$hw/TexelMetalFX.m" "$hw/TexelScreenEffectHW.m" \
  -framework Foundation -framework OpenGLES -framework Metal -framework QuartzCore -lz -o "$out"
xcrun vtool -show-build "$out" | grep -q IOSSIMULATOR
echo "built $out"
