#!/bin/bash
# Build the third batch of console, handheld and fantasy-console cores for iPhone and the arm64 simulator
# (run by .github/workflows/cores.yml on cores/consoles-3). Every core is an interpreter; none needs a recompiler.
#   vecx:       Vectrex (GPL-3). Software renderer (HAS_GPU=0). The Vectrex system ROM (with Mine Storm) is built in;
#               Smith Engineering allowed its free non-commercial distribution.
#   gw:         Game & Watch (gw-libretro, zlib). Plays .mgw files the player converts from their own sets.
#   supergrafx: Beetle SuperGrafx, PC Engine SuperGrafx (GPL-2).
#   o2em:       O2EM, Magnavox Odyssey 2 / Philips Videopac and Videopac+ (Artistic License 2.0, GPL-compatible).
#               Needs the player's own o2rom.bin.
#   freechaf:   FreeChaF, Fairchild Channel F (GPL-3). Needs the player's own sl31253.bin and sl31254.bin.
#   potator:    Potator, Watara Supervision (Unlicense / public domain).
#   uzem:       Uzem, Uzebox (MIT).
#   sameboy:    SameBoy, Game Boy, Game Boy Color and Super Game Boy (MIT). Its own free boot ROMs are built in.
#   sameduck:   SameDuck, Mega Duck / Cougar Boy (MIT).
#   fake08:     FAKE-08, PICO-8 cartridges (MIT; z8lua MIT, Zepto8 WTFPL, LodePNG zlib-style).
#   lutro:      Lutro, LÖVE-style Lua games (MIT). Plain Lua, no LuaJIT.
#   lowresnx:   LowRes NX (zlib).
#   jaxe:       JAXE, CHIP-8 / SUPER-CHIP / XO-CHIP (MIT).
#   emuscv:     EmuSCV, Epoch Super Cassette Vision (GPL-3). Needs the player's own upd7801g.s01.
#   arduous:    Arduous, Arduboy (GPL-3), CMake.
#   wasm4:      WASM-4 (ISC), CMake, the wasm3 interpreter.
#   vircon32:   Vircon32 (BSD-3), CMake, OpenGL ES. Its free standard BIOS is built in.
#   tic80:      TIC-80 (MIT), CMake, without the Ruby (mruby) language.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
jobs=${JOBS:-6}
all="vecx gw supergrafx o2em freechaf potator uzem sameboy sameduck fake08 lutro lowresnx jaxe emuscv arduous wasm4 vircon32 tic80"
# repo URL, commit, folder with the libretro build, licence file, then the build kind (make or cmake).
build=make
makefile=
case "${1:-}" in
  vecx)       url=https://github.com/libretro/libretro-vecx;      rev=dccff5402a16d1ea7c112095a8e42632bf149506; dir=.; license=LICENSE.md; makefile=Makefile.libretro ;;
  gw)         url=https://github.com/libretro/gw-libretro;        rev=91d599b951e7bfe7e040347f58667cba20074adc; dir=.; license=LICENSE; makefile=Makefile.libretro ;;
  supergrafx) url=https://github.com/libretro/beetle-supergrafx-libretro; rev=9c11dcd213a79d57d2c86313971631af801f2cdc; dir=.; license=COPYING ;;
  o2em)       url=https://github.com/libretro/libretro-o2em;      rev=679d6fec04963f6e70a7ec217e3d0ebb1fe472fc; dir=.; license=COPYING ;;
  freechaf)   url=https://github.com/libretro/FreeChaF;           rev=76c7a84f1f7e80f3e6f2bba96fe100cb24e99124; dir=.; license=LICENSE ;;
  potator)    url=https://github.com/libretro/potator;            rev=227c5f6f3ce74d32e9002ce24c1420288559a860; dir=platform/libretro; license=LICENSE ;;
  uzem)       url=https://github.com/libretro/libretro-uzem;      rev=d991ee94547c8294abc1c4cb73d63116aa58b5bc; dir=.; license=avr8.cpp; makefile=Makefile.libretro ;;
  sameboy)    url=https://github.com/libretro/SameBoy;            rev=aa158a889a48b538a0302873704a34577c8eb67d; dir=libretro; license=LICENSE ;;
  sameduck)   url=https://github.com/libretro/sameduck;           rev=040e19c379f00dae10afe0eb0c1b2b019b985bbe; dir=libretro; license=LICENSE ;;
  fake08)     url=https://github.com/jtothebell/fake-08;          rev=814991a2571ad3970e386cef48f3b148aa1c27b9; dir=platform/libretro; license=LICENSE.MD ;;
  lutro)      url=https://github.com/libretro/libretro-lutro;     rev=7784e02033bf9d786ba55ea1fd33cb0c06fc66b4; dir=.; license=LICENSE ;;
  lowresnx)   url=https://github.com/timoinutilis/lowres-nx;      rev=12aeb1690108c5fe3f404475d59f86a12a21949d; dir=platform/LibRetro; license=LICENSE ;;
  jaxe)       url=https://github.com/kurtjd/jaxe;                 rev=c767afd785e01a15bcd575a2d93b737add82b675; dir=.; license=LICENSE; makefile=Makefile.libretro ;;
  emuscv)     url=https://gitlab.com/MaaaX-EmuSCV/libretro-emuscv; rev=33900ce24f45c429b533fdae7844e04d64a9a1b9; dir=.; license=licence.txt; makefile=Makefile.libretro ;;
  arduous)    url=https://github.com/libretro/arduous;            rev=831b83e67ad46e8c86b8165649ff81bc6fc6c157; dir=.; license=COPYING; build=cmake ;;
  wasm4)      url=https://github.com/aduros/wasm4;                rev=a79314df03c7c859239f81a3958152c09c3aeaf9; dir=runtimes/native; license=LICENSE.txt; build=cmake ;;
  vircon32)   url=https://github.com/vircon32/vircon32-libretro;  rev=8b4ff35efb0f3a4c2599fa85ec0e588713f83182; dir=.; license=LICENSE.md; build=cmake ;;
  tic80)      url=https://github.com/nesbox/TIC-80;               rev=f0b6a95eb1c1ae8d522ec9468cadb810abdd4f3a; dir=.; license=LICENSE; build=cmake ;;
  all)
    failed=()
    for core in $all; do "$0" "$core" || failed+=("$core"); done
    # Partial results are still useful: the workflow keeps every core that was built.
    if (( ${#failed[@]} )); then echo "Failed: ${failed[*]}" >&2; fi
    exit ;;
  *) echo "Usage: $0 {${all// /|}|all}" >&2; exit 2 ;;
esac
core=$1
src="$root/Vendor/${url##*/}"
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
  vecx) extra_make_args+=(HAS_GPU=0) ;;
  lutro) extra_make_args+=(WANT_JIT=0) ;;
esac

cmake_args=()
cmake_target=${core}_libretro
case $core in
  wasm4) cmake_args=(-DLIBRETRO=ON -DWASM_BACKEND=wasm3) ;;
  arduous) cmake_args=(-DWERROR=OFF) ;;
  # glsym picks the iPhone's OpenGL ES headers only when IOS is defined.
  vircon32) cmake_args=(-DENABLE_OPENGLES3=ON -DCMAKE_C_FLAGS=-DIOS -DCMAKE_CXX_FLAGS=-DIOS) ;;
  tic80)
    cmake_args=(-DBUILD_PLAYER=OFF -DBUILD_SOKOL=OFF -DBUILD_SDL=OFF -DBUILD_DEMO_CARTS=OFF -DBUILD_LIBRETRO=ON
                -DBUILD_WITH_MRUBY=OFF -DBUILD_TOOLS=OFF -DBUILD_STATIC=ON
                # No FFT (live-coding audio capture): its miniaudio wants Objective-C on Apple systems.
                -DCMAKE_C_FLAGS=-DTIC80_FFT_UNSUPPORTED=1 -DCMAKE_CXX_FLAGS=-DTIC80_FFT_UNSUPPORTED=1)
    cmake_target=tic80_libretro ;;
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
