#!/bin/sh
# Run after -create-xcframework so cached slices also receive the current declaration.
set -eu
xcframework=${1:?Pass the packaged xcframework directory}
core=$(basename "$xcframework" .xcframework)
case "$core" in
    azahar_libretro|dolphin_libretro|flycast_libretro|melonds_libretro|mednafen_saturn_libretro|mesen_libretro|mesens_libretro|mgba_libretro|mupen64plus_next_libretro|pcsx_rearmed_libretro|play_libretro|texel_vita_libretro|yabause_libretro|mame_libretro|libavutil|gearsystem_libretro|mednafen_pce_fast_libretro|mednafen_ngp_libretro|mednafen_wswan_libretro|handy_libretro|stella_libretro|mednafen_vb_libretro|geolith_libretro|virtualjaguar_libretro|prosystem_libretro|a5200_libretro|gearcoleco_libretro|freeintv_libretro|mednafen_pcfx_libretro|pokemini_libretro|bluemsx_libretro|vice_x64sc_libretro|puae_libretro|dosbox_pure_libretro|vecx_libretro|gw_libretro|mednafen_supergrafx_libretro|o2em_libretro|freechaf_libretro|potator_libretro|uzem_libretro|sameboy_libretro|sameduck_libretro|fake08_libretro|lutro_libretro|lowresnx_libretro|jaxe_libretro|emuscv_libretro|arduous_libretro|wasm4_libretro|vircon32_libretro|tic80_libretro)
        manifest=ContainerFiles ;;
    libavcodec|libswresample)
        # Switch video decoding; neither packaged slice imports a required-reason API (libavutil uses fstat).
        exit 0 ;;
    armsx2_libretro|Cemu|ppsspp_libretro|MoltenVK)
        manifest=$core ;;
    clownmdemu_libretro)
        # Neither packaged slice imports a required-reason API.
        exit 0 ;;
    # The game-engine cores (Tools/build_core_engines.sh on cores/engines): they read and write game and save files.
    scummvm_libretro|prboom_libretro|tyrquake_libretro|ecwolf_libretro|nxengine_libretro|easyrpg_libretro)
        manifest=ContainerFiles ;;
    # The extras batch (Tools/build_core_extras5.sh on cores/extras-5): they read and write game, BIOS and save files.
    geartowns_libretro|pd777_libretro|b2_libretro|x16emu_libretro|virtualxt_libretro|m2000_libretro|bk_libretro|numero_libretro|ep128emu_core_libretro|boom3_libretro|vitaquake2_libretro|vitaquake2_rogue_libretro|vitaquake2_xatrix_libretro|vitaquake2_zaero_libretro|dice_libretro|mrboom_libretro|jumpnbump_libretro|craft_libretro|2048_libretro|gme_libretro)
        manifest=ContainerFiles ;;
    *)
        echo "Review privacy API usage for $core before packaging it." >&2
        exit 1 ;;
esac
for framework in "$xcframework"/*/"$core.framework"; do
    test -f "$framework/$core"
    cp "$(dirname "$0")/$manifest/PrivacyInfo.xcprivacy" "$framework/PrivacyInfo.xcprivacy"
done
