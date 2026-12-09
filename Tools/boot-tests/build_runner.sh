#!/bin/bash
# Builds boot_runner for the arm64 iOS Simulator. Usage: Tools/boot-tests/build_runner.sh <output path>
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
out=${1:-build/boot_runner}
mkdir -p "$(dirname "$out")"
xcrun --sdk iphonesimulator clang -target arm64-apple-ios18.0-simulator -fobjc-arc -O1 -g -Wall -Wno-unused-result \
  -DGLES_SILENCE_DEPRECATION -I "$here/../../Cores/include" "$here/boot_runner.m" \
  -framework Foundation -framework OpenGLES -lz -o "$out"
xcrun vtool -show-build "$out" | grep -q IOSSIMULATOR
echo "built $out"
