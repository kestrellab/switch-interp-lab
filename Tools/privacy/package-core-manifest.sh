#!/bin/sh
# Run after -create-xcframework so cached slices also receive the current declaration.
set -eu
xcframework=${1:?Pass the packaged xcframework directory}
core=$(basename "$xcframework" .xcframework)
case "$core" in
    azahar_libretro|dolphin_libretro|flycast_libretro|melonds_libretro|mesen_libretro|mesens_libretro|mgba_libretro|mupen64plus_next_libretro|pcsx_rearmed_libretro|play_libretro|texel_vita_libretro|libavutil|mednafen_saturn_libretro|yabause_libretro|gearsystem_libretro|mednafen_pce_fast_libretro|mednafen_ngp_libretro|mednafen_wswan_libretro|handy_libretro|stella_libretro|mednafen_vb_libretro|geolith_libretro|virtualjaguar_libretro|bluemsx_libretro|vice_x64sc_libretro|puae_libretro|dosbox_pure_libretro)
        manifest=ContainerFiles ;;
    # Home computers, second set (Tools/build_core_computers2.sh).
    fuse_libretro|cap32_libretro|atari800_libretro|hatari_libretro|vice_xvic_libretro|vice_x128_libretro|vice_xplus4_libretro|vice_xpet_libretro|81_libretro|minivmac_libretro|x1_libretro|np2kai_libretro|applewin_libretro)
        manifest=ContainerFiles ;;
    libavcodec|libswresample)
        # Switch video decoding; neither packaged slice imports a required-reason API (libavutil uses fstat).
        exit 0 ;;
    armsx2_libretro|Cemu|ppsspp_libretro|MoltenVK)
        manifest=$core ;;
    clownmdemu_libretro)
        # Neither packaged slice imports a required-reason API.
        exit 0 ;;
    *)
        echo "Review privacy API usage for $core before packaging it." >&2
        exit 1 ;;
esac
for framework in "$xcframework"/*/"$core.framework"; do
    test -f "$framework/$core"
    cp "$(dirname "$0")/$manifest/PrivacyInfo.xcprivacy" "$framework/PrivacyInfo.xcprivacy"
done
