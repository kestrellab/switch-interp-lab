#!/bin/bash
# Build the extras batch for iPhone and the arm64 simulator (run by .github/workflows/cores.yml on cores/extras-5).
# Every core is an interpreter; none needs a recompiler. No core carries copyrighted firmware or game data: b2, m2000
# and ep128emu have their built-in ROM images removed (Tools/patches/extras5/*.py) and read the player's own files.
#   geartowns:  Geartowns, FM Towns (GPL-3; bochs FPU, FluidSynth, Munt LGPL-2.1; libchdr BSD-3; miniz MIT). Player's BIOS.
#   pd777:      PD777, Epoch Cassette Vision (MIT).
#   b2:         b2, BBC Micro (GPL-3). Player's ROMs in system/b2.
#   x16emu:     Commander X16 emulator (BSD-2; ymfm BSD-3). Player's rom.bin in system/x16.
#   virtualxt:  VirtualXT, IBM PC/XT (BSD-1-Clause; its BIOS is public domain and BSD). Built without the default
#               FreeDOS disk (its contents have no licence list) and without the drive sound samples.
#   m2000:      M2000, Philips P2000T (GPL-3). Player's P2000ROM.bin and BASIC.bin in system/m2000.
#   bk:         BK-0010/0011M (HPND-style; emu2149 MIT). Player's ROMs in system/bk.
#   numero:     Numero, TI-83 family (GPL-2, from Wabbitemu). Player's ti83*.rom.
#   ep128emu:   ep128emu, Enterprise 64/128 (GPL-2; reSID GPL-2). Player's ROMs in system/ep128emu/roms.
#   boom3:      Doom 3 and Resurrection of Evil (GPL-3 with id's additional terms), OpenGL ES 2. Player's .pk4 files.
#   vitaquake2, vitaquake2_rogue, vitaquake2_xatrix, vitaquake2_zaero: Quake II and its mission packs (GPL-2),
#               software renderer. Player's pak files.
#   dice:       DICE, discrete-logic arcade games (GPL-3). The ROM-less games need only a launcher file.
#   mrboom:     Mr. Boom (MIT), game data built in.
#   jumpnbump:  Jump 'n Bump (GPL-2; its data GPL-2 too). Its jumpbump.dat is built here from the game's own
#               source package and placed in the framework.
#   craft:      Craft (MIT), OpenGL ES 2.
#   2048:       2048 (Unlicense).
#   gme:        Game Music Emu (libretro-gme GPL-3; Game_Music_Emu LGPL-2.1).
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
jobs=${JOBS:-6}
all="geartowns pd777 b2 x16emu virtualxt m2000 bk numero ep128emu boom3 vitaquake2 vitaquake2_rogue vitaquake2_xatrix vitaquake2_zaero dice mrboom jumpnbump craft 2048 gme"
# repo URL, commit, folder with the libretro build, licence file, then the build kind (make or cmake).
build=make
makefile=
case "${1:-}" in
  geartowns)  url=https://github.com/drhelius/Geartowns;         rev=edc0495c16b70f970406bf7d3a23b37770f02588; dir=platforms/libretro; license=LICENSE ;;
  pd777)      url=https://github.com/mittonk/PD777;              rev=13910d1cf8b139b7560fc61f7a2e0f6c95e407e5; dir=source/libretro; license=LICENSE; makefile=Makefile.libretro ;;
  b2)         url=https://github.com/zoltanvb/b2-libretro;       rev=9793f6a8040c416d147003cada29363b955b54e7; dir=src/libretro; license=src/COPYING ;;
  x16emu)     url=https://git.libretro.com/libretro/x16emu-libretro; rev=fee81278d6fad4181bb4e9878368112f0a673437; dir=.; license=LICENSE; makefile=Makefile.libretro ;;
  virtualxt)  url=https://codeberg.org/virtualxt/virtualxt;      rev=c6dbc6465f0ff19fcc3788c008098e30f77f270b; dir=.; license=LICENSE; build=virtualxt ;;
  m2000)      url=https://github.com/p2000t/M2000;               rev=dd0e04b12526e79ffd4dec27ba8969f36a627e9d; dir=src/libretro; license=LICENSE ;;
  bk)         url=https://github.com/libretro/bk-emulator;       rev=92042a753289cedf05e7e6bd8e75849f83e48966; dir=.; license=COPYING; makefile=Makefile.libretro ;;
  numero)     url=https://github.com/nbarkhina/numero;           rev=c0b07a39782feafebcde0c8ccfa91fc92732c999; dir=.; license=LICENSE; makefile=Makefile.libretro ;;
  ep128emu)   url=https://github.com/libretro/ep128emu-core;     rev=6af5d03de220e6effcd0ffcd99e0fb8e8c77cc9e; dir=.; license=COPYING ;;
  boom3)      url=https://github.com/libretro/boom3;             rev=3e85f7177229c02151334bb21077aef89b4dbef5; dir=neo; license=COPYING.txt ;;
  vitaquake2|vitaquake2_rogue|vitaquake2_xatrix|vitaquake2_zaero)
              url=https://github.com/libretro/vitaquake2;        rev=058bbf257d0e517426ba445dd2d47b3a90a5c977; dir=.; license=LICENSE ;;
  dice)       url=https://github.com/mittonk/dice-libretro;      rev=b557d861eb9502799b865a98d794fb81da10ba17; dir=.; license=LICENSE.txt; makefile=Makefile.libretro ;;
  mrboom)     url=https://github.com/libretro/mrboom-libretro;   rev=92d4edc59cfb2ee184c34bc7ebbe97eb3dbbefd2; dir=.; license=LICENSE ;;
  jumpnbump)  url=https://github.com/libretro/jumpnbump-libretro; rev=2cc840155ce4bf42b2e9e0ef3854b32d534e607e; dir=.; license=COPYING ;;
  craft)      url=https://github.com/libretro/Craft;             rev=f30e7b4b1d1406c750a504583adf0cc88449a699; dir=.; license=LICENSE.md; makefile=Makefile.libretro ;;
  2048)       url=https://github.com/libretro/libretro-2048;     rev=39333f7b13dc4daea7c151d9c38d22b961246343; dir=.; license=COPYING; makefile=Makefile.libretro ;;
  gme)        url=https://github.com/libretro/libretro-gme;      rev=1562f6207a066e9807243c89648d1cb44e411971; dir=.; license=LICENSE ;;
  all)
    failed=()
    for core in $all; do "$0" "$core" || failed+=("$core"); done
    # Partial results are still useful: the workflow keeps every core that was built.
    if (( ${#failed[@]} )); then echo "Failed: ${failed[*]}" >&2; fi
    exit ;;
  *) echo "Usage: $0 {${all// /|}|all}" >&2; exit 2 ;;
esac
core=$1
src="$root/Vendor/src-${core%%_*}"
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

case $core in
  vitaquake2_*) extra_make_args+=("basegame=${core#vitaquake2_}" "TARGET_NAME=$core") ;;
  craft) extra_make_args+=(FORCE_GLES=1) ;;
esac
cmake_args=()
cmake_target=${core}_libretro

build_slice() {
  local sdk=$1 triple=$2 slice="$work/$1" sdkpath file
  sdkpath=$(xcrun --sdk "$sdk" --show-sdk-path)
  mkdir -p "$slice/source"
  rsync -a --exclude=.git "$src/" "$slice/source/"
  if [[ -f "$root/Tools/patches/extras5/${core}_no_builtin_roms.py" ]]; then
    python3 "$root/Tools/patches/extras5/${core}_no_builtin_roms.py" "$slice/source"
  fi
  if [[ $core == gme ]]; then
    # zlib 1.2.8 takes TARGET_OS_MAC for classic Mac OS and defines fdopen away, which breaks the SDK's stdio.h.
    sed -i '' 's/^#if defined(MACOS) || defined(TARGET_OS_MAC)$/#if (defined(MACOS) || defined(TARGET_OS_MAC)) \&\& !defined(__APPLE__)/'       "$slice/source/deps/zlib-1.2.8/zutil.h"
  fi
  if [[ $build == make ]]; then
    find "$slice/source" -maxdepth 3 -name 'Makefile*' -exec sed -i '' 's/-miphoneos-version-min=[0-9.]*//g' {} +
    local cc="$(xcrun -f clang) -target $triple -isysroot $sdkpath"
    local cxx="$(xcrun -f clang++) -target $triple -isysroot $sdkpath"
    make -C "$slice/source/$dir" -j"$jobs" platform=ios-arm64 "CC=$cc" "CXX=$cxx" "IOSSDK=$sdkpath" \
      MINVERSION= IPHONEMINVER= IOS_MIN_VERSION=18.0 ${extra_make_args[@]+"${extra_make_args[@]}"}
    # find, not ls: with pipefail an ls of a pattern with no match would end the build here.
    file=$(find "$slice/source/$dir" -maxdepth 1 \( -name '*_libretro_ios.dylib' -o -name '*_libretro.dylib' \) | sort -r | head -1)
  elif [[ $build == virtualxt ]]; then
    # Its own Makefile: a freestanding core library plus the libretro frontend, without the default FreeDOS disk
    # and the drive sound samples (neither has a licence list).
    local cc="$(xcrun -f clang) -target $triple -isysroot $sdkpath"
    (cd "$slice/source" && make -j"$jobs" release "CC=$cc" "AR=$(xcrun -f ar)" NO_DEFAULT_DISK=1 NO_SAMPLES=1 \
      LIBRETRO_OUT=virtualxt_libretro.dylib LIBRETRO_LINK_MODE=-dynamiclib)
    file="$slice/source/virtualxt_libretro.dylib"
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
  case $core in
    x16emu) cp "$src/THIRD_PARTY_NOTICES.md" "$fw/THIRD_PARTY_NOTICES.md" 2>/dev/null || true ;;
    jumpnbump) cp "$work/jumpbump.dat" "$fw/jumpbump.dat" ;;
    dice) mkdir -p "$fw/launchers"; cp "$src"/dummy_files/*.dmy "$fw/launchers/" ;;
  esac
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

if [[ $core == jumpnbump ]]; then
  # Pack the game's data with its own tools, built for the Mac running the build.
  data="$work/data-src"
  rm -rf "$data"; mkdir -p "$data"
  tar xzf "$src"/jumpnbump_1.60.orig.tar.gz -C "$data" --strip-components=1
  for tool in gobpack jnbpack; do
    cc -O2 -I"$data" -o "$data/$tool" "$data/modify/$tool.c"
  done
  (cd "$data/data"
   for gob in font numbers objects rabbit; do "$data/gobpack" "$gob"; done
   rm -f "$work/jumpbump.dat"
   "$data/jnbpack" -o "$work/jumpbump.dat" bump.mod calib.dat death.smp fly.smp jump.mod jump.smp levelmap.txt \
     level.pcx mask.pcx menu.pcx menumask.pcx font.gob numbers.gob objects.gob rabbit.gob scores.mod splash.smp spring.smp)
  ls -la "$work/jumpbump.dat"
fi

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
