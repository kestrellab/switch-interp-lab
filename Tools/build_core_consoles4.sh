#!/bin/bash
# Build the fourth batch of console cores for iPhone and the arm64 simulator (run by .github/workflows/cores.yml on
# cores/consoles-4). Every core is an interpreter; none needs a recompiler.
#   zcdi:         Philips CD-i (GPL-3.0-or-later; Musashi MIT, libchdr BSD-3, libmpeg2 GPL-2+, playcdi LGPL-2+), CMake.
#                 Needs the player's own CD-i BIOS (cdi200.rom, or cdi220b.rom for PAL); vmpega.rom for Video CDs.
#   jollycv:      JollyCV, VTech CreatiVision and Nichibutsu My Vision (BSD-3-Clause and MIT). The CreatiVision needs
#                 the player's own bioscv.rom; My Vision needs nothing.
#   vemulator:    VeMUlator, the Dreamcast's Visual Memory Unit (GPL-3). Runs VMU games without the VMU's BIOS.
#   uw8:          MicroW8 (Unlicense), the wasm3 interpreter (MIT).
#   gametank:     GameTank (MIT).
#   uxn:          Uxn / Varvara (MPL-2.0; zuxn MPL-2.0), Zig.
#   hyperscanemu: HyperScanEmu, Mattel HyperScan (BSD-3-Clause), Rust. Needs the player's own spg290.bin and hyperscan.bin.
#   playdiaemu:   PlaydiaEmu, Bandai Playdia (BSD-3-Clause), Rust. High-level: no BIOS.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
jobs=${JOBS:-6}
all="zcdi jollycv vemulator uw8 gametank uxn hyperscanemu playdiaemu"
# repo URL, commit, folder with the libretro build, licence file, then the build kind (make or cmake).
build=make
makefile=
case "${1:-}" in
  zcdi)         url=https://github.com/pastisme/zcdi;                rev=59deaf8e378113af126a66c449d0ab3002a25594; dir=.; license=LICENSE; build=cmake ;;
  jollycv)      url=https://github.com/libretro/jollycv;             rev=2790d59c7194d29e83f8603ffd7e9da17f11575e; dir=libretro; license=LICENSE ;;
  vemulator)    url=https://github.com/libretro/vemulator-libretro;  rev=27a062f6ae532e5028e4fb54f523cc689e78146a; dir=.; license=COPYING ;;
  uw8)          url=https://github.com/libretro/uw8-libretro;        rev=1a64f4bde9662cb3dc04214d2b9f8ead19c85f0a; dir=.; license=UNLICENSE ;;
  gametank)     url=https://github.com/SundownerSport/gametank-libretro; rev=b9d0436ba70786912e9ef2dda9b3b3ee8e1c3c13; dir=.; license=LICENSE ;;
  uxn)          url=https://codeberg.org/iyzsong/uxn-libretro;       rev=2037b34ee0bf5f3914c38e0aafd145ece170b0f6; dir=.; license=LICENSE; build=zig ;;
  hyperscanemu) url=https://github.com/AloysHF/HyperScanEmu;         rev=704a6eba6a4d9327eaa3c33caebb84c4fe2d296d; dir=.; license=LICENSE; build=rust ;;
  playdiaemu)   url=https://github.com/AloysHF/PlaydiaEmu;           rev=9fd4ee03487eccd24642d233642787ec692cb41f; dir=.; license=LICENSE; build=rust ;;
  all)
    failed=()
    for core in $all; do "$0" "$core" || failed+=("$core"); done
    # Partial results are still useful: the workflow keeps every core that was built.
    if (( ${#failed[@]} )); then echo "Failed: ${failed[*]}" >&2; fi
    exit ;;
  *) echo "Usage: $0 {${all// /|}|all}" >&2; exit 2 ;;
esac
core=$1
src="$root/Vendor/src-$core"
work="$root/Vendor/build-$core"
mkdir -p "$work" "$root/Cores"
if [[ ! -d "$src/.git" ]]; then
  git init -q "$src"
  git -C "$src" remote add origin "$url.git"
fi
if ! git -C "$src" cat-file -e "$rev^{commit}" 2>/dev/null; then
  git -C "$src" fetch -q --depth=1 origin "$rev"
fi
git -C "$src" checkout -q --detach "$rev"
git -C "$src" submodule update -q --init --recursive --depth=1 2>/dev/null || git -C "$src" submodule update -q --init --recursive
for patch in "$root"/Tools/patches/"$core"-*.patch; do
  [[ -f "$patch" ]] || continue
  if ! git -C "$src" apply --reverse --check "$patch" 2>/dev/null; then
    git -C "$src" apply "$patch"
  fi
done

extra_make_args=()
[[ -n $makefile ]] && extra_make_args+=(-f "$makefile")

cmake_args=()
cmake_target=${core}_libretro
case $core in
  zcdi) cmake_args=(-DZCDI_ENABLE_LIBRETRO=ON -DZCDI_BUILD_TESTS=OFF) ;;
esac

build_slice() {
  local sdk=$1 triple=$2 slice="$work/$1" sdkpath file
  sdkpath=$(xcrun --sdk "$sdk" --show-sdk-path)
  mkdir -p "$slice/source"
  rsync -a --exclude=.git "$src/" "$slice/source/"
  if [[ $build == make ]]; then
    find "$slice/source" -maxdepth 3 -name 'Makefile*' -exec sed -i '' 's/-miphoneos-version-min=[0-9.]*//g' {} +
    local cc="$(xcrun -f clang) -target $triple -isysroot $sdkpath"
    local cxx="$(xcrun -f clang++) -target $triple -isysroot $sdkpath"
    make -C "$slice/source/$dir" -j"$jobs" platform=ios-arm64 "CC=$cc" "CXX=$cxx" "IOSSDK=$sdkpath" \
      MINVERSION= IPHONEMINVER= IOS_MIN_VERSION=18.0 ${extra_make_args[@]+"${extra_make_args[@]}"}
    # find, not ls: with pipefail an ls of a pattern with no match would end the build here.
    file=$(find "$slice/source/$dir" -maxdepth 1 \( -name '*_libretro_ios.dylib' -o -name '*_libretro.dylib' \) | sort -r | head -1)
  elif [[ $build == rust ]]; then
    local rtarget=aarch64-apple-ios
    [[ $sdk == iphoneos ]] || rtarget=aarch64-apple-ios-sim
    rustup target add "$rtarget" >/dev/null
    (cd "$slice/source" && IPHONEOS_DEPLOYMENT_TARGET=18.0 SDKROOT="$sdkpath"       cargo build --release --locked -p "$core-libretro" --target "$rtarget" --target-dir "$slice/cargo")
    file="$slice/cargo/$rtarget/release/lib$core.dylib"
    cp "$file" "$slice/${core}_libretro.dylib"
    file="$slice/${core}_libretro.dylib"
  elif [[ $build == zig ]]; then
    command -v zig >/dev/null || brew install zig >/dev/null
    zig version
    local ztarget=aarch64-ios
    [[ $sdk == iphoneos ]] || ztarget=aarch64-ios-simulator
    # Zig's own link of an iOS dylib misses libSystem, so build the core as a static library and link it with clang.
    sed -i '' -e 's/\.linkage = \.dynamic/.linkage = .static/' -e 's/"uxn_libretro\.so"/"libuxn_static.a"/' "$slice/source/build.zig"
    (cd "$slice/source" && zig build --release=fast -Dtarget="$ztarget" --prefix "$slice/zig-out")
    "$(xcrun -f clang)" -target "$triple" -isysroot "$sdkpath" -dynamiclib -Wl,-all_load "$slice/zig-out/lib/libuxn_static.a"       -install_name "@rpath/${core}_libretro.framework/${core}_libretro" -o "$slice/${core}_libretro.dylib"
    file="$slice/${core}_libretro.dylib"
  else
    cmake -S "$slice/source/$dir" -B "$slice/cmake" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_SYSTEM_PROCESSOR=arm64 \
      -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 \
      -DCMAKE_BUILD_TYPE=Release -DCMAKE_POLICY_VERSION_MINIMUM=3.5 ${cmake_args[@]+"${cmake_args[@]}"}
    cmake --build "$slice/cmake" --target "$cmake_target" --parallel "$jobs"
    file=$(find "$slice/cmake" -name "${cmake_target}*.dylib" | head -1)
  fi
  [[ -f $file ]]
  local name; name=$(basename "$file" .dylib); name=${name%_ios}
  echo "$name" > "$slice/name"
  local fw="$slice/$name.framework" platform=IOS
  [[ $sdk == iphoneos ]] || platform=IOSSIMULATOR
  rm -rf "$fw"
  mkdir -p "$fw"
  cp "$file" "$fw/$name"
  install_name_tool -id "@rpath/$name.framework/$name" "$fw/$name"
  strip -x "$fw/$name"
  xcrun vtool -show-build "$fw/$name" | awk -v expected="$platform" '$1=="platform" && $2==expected {ok=1} END {exit !ok}'
  cp "$src/$license" "$fw/LICENSE"
  echo "$url/tree/$rev" > "$fw/SOURCE"
  cat > "$fw/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>$name</string>
<key>CFBundleIdentifier</key><string>com.samgoldsteinm.kestrellab.core.${core//_/-}</string>
<key>CFBundleName</key><string>$name</string>
<key>CFBundlePackageType</key><string>FMWK</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>1</string>
<key>MinimumOSVersion</key><string>18.0</string>
</dict></plist>
EOF
}

for sdk in iphoneos iphonesimulator; do
  triple=arm64-apple-ios18.0
  [[ $sdk == iphoneos ]] || triple+=-simulator
  echo "Building $core ($sdk)"
  (set -e; build_slice "$sdk" "$triple") > "$work/$sdk.log" 2>&1 &
  pid=$!
  wait "$pid" || { tail -60 "$work/$sdk.log" >&2; exit 1; }
done
name=$(cat "$work/iphoneos/name")
out="$name.xcframework"
rm -rf "$work/$out" 2>/dev/null
xcodebuild -create-xcframework -framework "$work/iphoneos/$name.framework" \
  -framework "$work/iphonesimulator/$name.framework" -output "$work/$out"
mkdir -p "$root/Cores/$out"
"$root/Tools/privacy/package-core-manifest.sh" "$work/$out"
rsync -a --delete "$work/$out/" "$root/Cores/$out/"
du -sh "$root/Cores/$out"
