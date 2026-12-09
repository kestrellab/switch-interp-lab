#!/bin/bash
# Build the game-engine cores for iPhone and the arm64 simulator (run by .github/workflows/cores.yml on cores/engines).
# Each is an engine re-implementation that runs the player's own game data; no game data is built in or shipped.
#   scummvm:  ScummVM (GPL-3.0+), its own libretro backend, stable engines only (NO_WIP=1), software rendering (no
#             OpenGL). Its themes and engine data files (all GPL, from ScummVM's own tree) are packed beside it as
#             Cores/scummvm_assets, the same set ScummVM's own scummvm.zip holds.
#   prboom:   PrBoom (GPL-2.0+), Doom engine. Its own prboom.wad (GPL, built from PrBoom's sources) ships beside it.
#   tyrquake: TyrQuake (GPL-2.0), Quake engine.
#   ecwolf:   ECWolf (GPL-2.0+ for the id Software code, BSD-3 for its own; the libretro port drops the MAME OPL emulator,
#             which was non-commercial, and uses DOSBox's GPL one), Wolfenstein 3D engine.
#   nxengine: NXEngine (GPL-3.0), Cave Story engine. It reads the game from the freeware Doukutsu.exe and its data folder.
#   easyrpg:  EasyRPG Player (GPL-3.0+) with liblcf (MIT), RPG Maker 2000/2003 engine. Its libraries (ICU, libpng, pixman,
#             fmt, expat, inih, ogg/vorbis, mpg123, speexdsp, zlib) are built from EasyRPG's own buildscripts.
# None uses a recompiler, which iOS doesn't allow.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
jobs=${JOBS:-6}
all="prboom tyrquake ecwolf nxengine scummvm easyrpg"
# repo, commit, folder with the libretro Makefile, licence file (paths inside the repo)
case "${1:-}" in
  prboom)   repo=libretro/libretro-prboom;    rev=ab781e69a8bdb1e8b086df960b09a786f69850f1; dir=.;                         license=COPYING ;;
  tyrquake) repo=libretro/tyrquake;           rev=956701d7ddddeb57f3ace660482c053c78c07418; dir=.;                         license=LICENSE.txt ;;
  ecwolf)   repo=libretro/ecwolf;             rev=0cccd9a85d7ffa33fb695691a8a5db246606518c; dir=src/libretro;              license=docs/license-gpl.txt ;;
  nxengine) repo=libretro/nxengine-libretro;  rev=fd1c0686f8b4c0aea9b5addbc077e3ad7da23bb7; dir=.;                         license=nxengine/LICENSE ;;
  # ScummVM 2026.4.0 (tag v2026.4.0).
  scummvm)  repo=scummvm/scummvm;             rev=7d2709da5136866589f7602f5f5a7b17de03420e; dir=backends/platform/libretro; license=COPYING ;;
  easyrpg)  repo=EasyRPG/Player;              rev=08aa0c56739e88c44016aebc6a89144c8c27880b; dir=.;                         license=COPYING ;;
  all|small)
    failed=()
    list=$all
    [[ $1 == small ]] && list="prboom tyrquake ecwolf nxengine"
    for core in $list; do "$0" "$core" || failed+=("$core"); done
    if (( ${#failed[@]} )); then echo "Failed: ${failed[*]}" >&2; exit 1; fi
    exit ;;
  *) echo "Usage: $0 {${all// /|}|small|all}" >&2; exit 2 ;;
esac
core=$1
src="$root/Vendor/${repo##*/}"
work="$root/Vendor/build-$core"
mkdir -p "$work" "$root/Cores"
if [[ ! -d "$src/.git" ]]; then
  git init -q "$src"
  git -C "$src" remote add origin "https://github.com/$repo.git"
fi
if ! git -C "$src" cat-file -e "$rev^{commit}" 2>/dev/null; then
  git -C "$src" fetch -q --depth=1 origin "$rev"
fi
git -C "$src" checkout -q --detach "$rev"
git -C "$src" submodule update -q --init --depth=1 2>/dev/null || true
for patch in "$root"/Tools/patches/"$core"-*.patch; do
  [[ -f "$patch" ]] || continue
  if ! git -C "$src" apply --reverse --check "$patch" 2>/dev/null; then
    git -C "$src" apply "$patch"
  fi
done

extra_make_args=()
# ScummVM draws in software (Kestrel Lab gives libretro cores no OpenGL context); stable engines only.
# LITE=1 is ScummVM's own list of the classic adventure engines (SCUMM, SCI, AGI, Kyra, Sky, Queen, Lure,
# Broken Sword, Simon, Discworld, Gobliins and more). Every engine at once is a 120 MB core, over GitHub's file limit.
if [[ $core == scummvm ]]; then extra_make_args=(FORCE_OPENGLNONE=1 NO_WIP=1 USE_CLOUD=0 LITE=1); fi

# EasyRPG's libraries, built with EasyRPG's own scripts into $prefix for one SDK.
build_easyrpg_deps() {
  local sdk=$1 triple=$2 prefix=$3 sdkpath=$4
  local scripts="$root/Vendor/easyrpg-buildscripts" deps="$root/Vendor/easyrpg-deps"
  if [[ ! -d "$scripts/.git" ]]; then
    git init -q "$scripts"
    git -C "$scripts" remote add origin https://github.com/EasyRPG/buildscripts.git
    git -C "$scripts" fetch -q --depth=1 origin 84cf2f449a0d1c09f17d2bbf3d28f4f573aa718a
    git -C "$scripts" checkout -q --detach FETCH_HEAD
  fi
  mkdir -p "$deps"
  (
    # EasyRPG's scripts are written for plain `set -e`: they read optional variables that may be unset.
    set -e +u
    set +o pipefail
    cd "$deps"
    export WORKSPACE=$PWD SCRIPT_DIR="$scripts/ios"
    source "$scripts/shared/import.sh"
    if [[ ! -f .downloaded ]]; then
      for url in $ZLIB_URL $LIBPNG_URL $PIXMAN_URL $EXPAT_URL $LIBOGG_URL $LIBVORBIS_URL $MPG123_URL $SPEEXDSP_URL \
                 $INIH_URL $FMT_URL $ICU_URL $ICUDATA_URL $LHASA_URL; do download_and_extract "$url"; done
      git clone -q https://github.com/EasyRPG/liblcf liblcf
      git -C liblcf checkout -q 6854310c3432e553fd4ae672ce861899c80c3bd0
      patches_common
      touch .downloaded
    fi
    if [[ ! -d icu-native/lib ]]; then install_lib_icu_native; fi
    rm -rf icu-cross
    export ENABLE_CCACHE=0
    export CC="$(xcrun -f clang) -target $triple" CXX="$(xcrun -f clang++) -target $triple" OBJC="$(xcrun -f clang) -target $triple"
    export CFLAGS="-O2 -isysroot $sdkpath" CXXFLAGS="-O2 -isysroot $sdkpath"
    export CPPFLAGS="-I$prefix/include -I$deps/icu/source/common"
    export LDFLAGS="-L$prefix/lib -isysroot $sdkpath"
    export PLATFORM_PREFIX=$prefix TARGET_HOST=aarch64-apple-darwin
    export PKG_CONFIG_PATH=$prefix/lib/pkgconfig PKG_CONFIG_LIBDIR=$prefix/lib/pkgconfig
    export CMAKE_SYSTEM_NAME=iOS
    # CMake's iOS platform only searches inside the SDK; let it also find the libraries built into $prefix.
    export CMAKE_EXTRA_ARGS="-DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT=$sdkpath -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0
      -DCMAKE_FIND_ROOT_PATH=$prefix -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH
      -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH"
    export MAKEFLAGS="-j$jobs"
    mkdir -p "$prefix"
    make_meson_cross "$TARGET_HOST" > "$prefix/meson-cross.txt"
    install_lib_cmake $ZLIB_DIR $ZLIB_ARGS
    install_lib_cmake $LIBPNG_DIR $LIBPNG_ARGS -DPNG_FRAMEWORK=OFF
    install_lib_meson $PIXMAN_DIR $PIXMAN_ARGS -Da64-neon=disabled
    install_lib_cmake $EXPAT_DIR $EXPAT_ARGS
    install_lib $LIBOGG_DIR $LIBOGG_ARGS
    install_lib $LIBVORBIS_DIR $LIBVORBIS_ARGS
    install_lib $MPG123_DIR $MPG123_ARGS
    install_lib $SPEEXDSP_DIR $SPEEXDSP_ARGS
    install_lib_meson $INIH_DIR $INIH_ARGS
    install_lib $LHASA_DIR $LHASA_ARGS
    install_lib_cmake $FMT_DIR $FMT_ARGS
    install_lib_icu_cross
    icu_force_data_install
    BUILD_LIBLCF=1 install_lib_liblcf
  )
}

build_easyrpg() {
  local sdk=$1 triple=$2 slice=$3 sdkpath=$4
  local prefix="$slice/prefix"
  build_easyrpg_deps "$sdk" "$triple" "$prefix" "$sdkpath"
  rm -rf "$slice/cmake"
  cmake -S "$slice/source" -B "$slice/cmake" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_SYSROOT="$sdkpath" \
    -DCMAKE_OSX_DEPLOYMENT_TARGET=18.0 -DCMAKE_C_COMPILER="$(xcrun -f clang)" -DCMAKE_CXX_COMPILER="$(xcrun -f clang++)" \
    -DCMAKE_C_FLAGS="-target $triple" -DCMAKE_CXX_FLAGS="-target $triple" \
    -DCMAKE_PREFIX_PATH="$prefix" -DCMAKE_FIND_ROOT_PATH="$prefix" -DPLAYER_FIND_ROOT_PATH_APPEND=ON \
    -DCMAKE_FIND_ROOT_PATH_MODE_LIBRARY=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_INCLUDE=BOTH -DCMAKE_FIND_ROOT_PATH_MODE_PACKAGE=BOTH \
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
    -DPLAYER_TARGET_PLATFORM=libretro -DBUILD_SHARED_LIBS=ON -DPLAYER_ENABLE_TESTS=OFF \
    -DPLAYER_WITH_FREETYPE=OFF -DPLAYER_WITH_HARFBUZZ=OFF -DPLAYER_WITH_NLOHMANN_JSON=OFF \
    -DPLAYER_WITH_LIBSNDFILE=OFF -DPLAYER_WITH_OPUS=OFF -DPLAYER_WITH_WILDMIDI=OFF -DPLAYER_WITH_FLUIDSYNTH=OFF \
    -DPLAYER_WITH_FLUIDLITE=OFF -DPLAYER_WITH_XMP=OFF -DPLAYER_WITH_SAMPLERATE=OFF \
    -DPLAYER_WITH_MPG123=ON -DPLAYER_WITH_OGGVORBIS=ON -DPLAYER_WITH_SPEEXDSP=ON -DPLAYER_WITH_LHASA=ON
  cmake --build "$slice/cmake" -j"$jobs" --target easyrpg_libretro
  cp "$(ls "$slice/cmake"/easyrpg_libretro*.dylib | head -1)" "$slice/source/easyrpg_libretro_ios.dylib"
}

build_slice() {
  local sdk=$1 triple=$2 slice="$work/$1" sdkpath file
  sdkpath=$(xcrun --sdk "$sdk" --show-sdk-path)
  mkdir -p "$slice/source"
  # The makefiles write objects beside their sources. Keep the two targets independent.
  rsync -a --exclude=.git "$src/" "$slice/source/"
  # The makefiles add -miphoneos-version-min=8.0 to the compile and link flags, which clashes with the simulator
  # triple; the triple already carries the OS and minimum version.
  find "$slice/source" -maxdepth 4 -name 'Makefile*' -exec sed -i '' -E 's/-miphoneos-version-min=[0-9.]+//g' {} +
  if [[ $core == scummvm ]]; then
    # ScummVM's makefile fetches libretro-deps itself. Its libmad has a file named "version", which the case-insensitive
    # macOS file system hands to C++ code that includes the standard <version> header (it is on the include path).
    # Fetch the deps first, drop that file, and let the makefile keep the changed checkout.
    local deps="$slice/source/$dir/deps"
    bash "$slice/source/$dir/scripts/configure_submodules.sh" https://github.com/libretro/libretro-deps \
      bab7d258c451c0e7cba4b6a79f1b062c13efff38 "$deps" 1 libretro-deps
    rm -f "$deps/libretro-deps/libmad/version" "$deps/libretro-deps/libmad/VERSION"
    # Its old libpng, zlib and freetype take any Apple target (TARGET_OS_MAC) for classic Mac OS
    # (<fp.h>, no `Byte` type). iOS is not classic Mac OS.
    grep -rlE 'defined[ (]*TARGET_OS_MAC' "$deps/libretro-deps" --include='*.[ch]' | while read -r f; do
      sed -i '' -E 's/defined[ ]*\(?[ ]*TARGET_OS_MAC[ ]*\)?/0/g' "$f"
    done
    extra_make_args+=(DEBUG_ALLOW_DIRTY_SUBMODULES=1)
  fi
  if [[ $core == easyrpg ]]; then
    build_easyrpg "$sdk" "$triple" "$slice" "$sdkpath"
  else
    local cc="$(xcrun -f clang) -target $triple -isysroot $sdkpath"
    local cxx="$(xcrun -f clang++) -target $triple -isysroot $sdkpath"
    # Command-line values win over the makefiles' own: the target triple carries the OS and minimum version.
    make -C "$slice/source/$dir" -j"$jobs" platform=ios-arm64 "CC=$cc" "CXX=$cxx" "IOSSDK=$sdkpath" \
      MINVERSION= IPHONEMINVER= IOS_MIN_VERSION=18.0 ${extra_make_args[@]+"${extra_make_args[@]}"}
  fi
  file=$(ls "$slice/source/$dir"/*_libretro_ios.dylib | head -1)
  [[ -f $file ]]
  local name; name=$(basename "$file" _ios.dylib)
  echo "$name" > "$slice/name"
  local fw="$slice/$name.framework" platform=IOS
  [[ $sdk == iphoneos ]] || platform=IOSSIMULATOR
  rm -rf "$fw"
  mkdir -p "$fw"
  cp "$file" "$fw/$name"
  install_name_tool -id "@rpath/$name.framework/$name" "$fw/$name"
  strip -x "$fw/$name"
  xcrun vtool -show-build "$fw/$name" | awk -v expected="$platform" '$1=="platform" && $2==expected {ok=1} END {exit !ok}'
  # Nothing beyond the system may be linked dynamically: every library is inside the core.
  if otool -L "$fw/$name" | tail -n +2 | grep -v -E '^\s*(/usr/lib/|/System/Library/|@rpath/'"$name"')'; then
    echo "$name links a library the app doesn't ship" >&2; exit 1
  fi
  cp "$src/$license" "$fw/LICENSE"
  # For the privacy manifest review: the required-reason APIs the core imports (stat family, disk space, boot time).
  echo "Imported required-reason APIs ($sdk):"
  nm -u "$fw/$name" | grep -E '^_(stat|fstat|lstat|fstatat|getattrlist|getattrlistbulk|fgetattrlist|statfs|fstatfs|statvfs|fstatvfs|getattrlistat|mach_absolute_time|clock_gettime|clock_gettime_nsec_np)($|[$])' | tr '\n' ' ' || true
  echo
  echo "https://github.com/$repo/tree/$rev" > "$fw/SOURCE"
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
  wait "$pid" || { tail -80 "$work/$sdk.log" >&2; exit 1; }
  grep -A1 "Imported required-reason" "$work/$sdk.log" || true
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

# Support files that ship beside the cores.
case $core in
  scummvm)
    # ScummVM's own bundle of themes and engine data (what its scummvm.zip holds), unpacked.
    make -C "$work/iphoneos/source/$dir" datafiles platform=ios-arm64 >/dev/null
    rm -rf "$root/Cores/scummvm_assets" "$work/scummvm-data"
    mkdir -p "$work/scummvm-data" "$root/Cores/scummvm_assets"
    unzip -q "$work/iphoneos/source/$dir/scummvm.zip" -d "$work/scummvm-data"
    rsync -a "$work/scummvm-data/scummvm/" "$root/Cores/scummvm_assets/"
    # Data for engines the LITE core leaves out.
    ( cd "$root/Cores/scummvm_assets/extra"
      rm -rf shaders access.dat bagel.dat cryo.dat cryomni3d.dat darkseed.dat eem.dat freescape.dat got.aud got.gfx \
        grim-patch.lab hadesch_translations.dat hugo.dat macs2_translation.dat macventure.dat mm.dat monkey4-patch.m4b \
        myst3.dat nancy.dat neverhood.dat prince_translation.dat supernova.dat titanic.dat tony.dat toon.dat \
        ultima.dat ultima8.dat wintermute.zip )
    cp "$src/COPYING" "$root/Cores/scummvm_assets/LICENSE-ScummVM.txt"
    du -sh "$root/Cores/scummvm_assets" ;;
esac
