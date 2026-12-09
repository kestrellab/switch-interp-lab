# feature/consoles-2: progress

Build 102 (app.yml run 48379639473, commit 61bc1fc) compiled and went to TestFlight. All 19 cores are in Cores/
(TIC-80 from cores run 48335547747). Remaining: owner tests on device, boot tests, the candidates under Not done.

## Fourth batch (this round)
- 9 more systems, same pattern (ThirdBatch.swift, contiguous GameSystem block `cdi ... playdia` and `microW8, gameTank, uxn`):
  CD-i (zcdi, GPL-3; player's cdi200.rom / cdi220b.rom, vmpega.rom for DVC titles, in System files), CreatiVision and
  My Vision (JollyCV, BSD-3; player's bioscv.rom for CreatiVision), VMU (VeMUlator, GPL-3, no BIOS, no states),
  HyperScan (HyperScanEmu, BSD-3, HLE, no BIOS), Playdia (PlaydiaEmu, BSD-3, HLE), MicroW8 (uw8, Unlicense),
  GameTank (MIT), Uxn/Varvara (uxn-libretro, MPL-2.0, Zig; no states).
- zcdi chosen over SAME CDi: SAME CDi's licence is unstated (NOASSERTION, MAME-derived) and it is a 185 MB MAME build;
  zcdi is GPL-3.0-or-later with its third-party parts listed, CMake, small (2.8 MB).
- Cores: branch cores/consoles-4, Tools/build_core_consoles4.sh (make, cmake, cargo for the two Rust cores, Zig for uxn
  built as a static library and linked with clang). Runs 48389034021 (7 built, uxn failed to link) and 48398246887 (uxn).
- CD-i discs are detected by the "CD-I " disc label (cue and ISO); .myv, .vms/.dci, .uw8, .gtr by extension;
  CreatiVision .rom/.bin, HyperScan and Playdia discs and Uxn .rom need Change system.
- origin/app (faa70db, the runner input) merged in; app builds go through /e/kl-build.sh.

## Done
- 20 new systems in the app (GameSystem, ThirdBatch.swift, importer, names/colours/tabs, pads and skins, mapping,
  saves, System files, Adding games guide, licences): Channel F (FreeChaF), Odyssey² (O2EM), Game & Watch (gw),
  Vectrex (vecx), Super Cassette Vision (EmuSCV), SuperGrafx (Beetle SuperGrafx; .sgx and the six SGX CRCs in .pce),
  Supervision (Potator), Mega Duck (SameDuck), Amiga CD32 (PUAE), NAOMI and Atomiswave (Flycast), PICO-8 carts
  (fake-08), TIC-80, WASM-4, LowRes NX, Arduboy (Arduous), Uzebox (Uzem), Vircon32, Lutro, CHIP-8 (JAXE).
- SameBoy as an optional per-game engine for GB/GBC ("Use SameBoy" in game settings; Super Game Boy borders).
- System files: Odyssey² BIOS, Channel F BIOS, SCV BIOS, CD32 Kickstart + ext, NAOMI/Atomiswave BIOS sets and GD-ROM
  discs, and the Famicom Disk System BIOS (disksys.rom) for .fds games.
- Cores built and committed in Cores/ (18 of 19): all except tic80. Flycast rebuilt with its NAOMI/Atomiswave tables
  (TEXEL_DREAMCAST_ONLY removed).
- Boot tests added (Tools/boot-tests/tests.json, CC0 programs from content/make_fantasy.py): sameboy, supergrafx,
  chip8, lutro, pico8, tic80, lowresnx, wasm4 (fantasy ones allow_fail).

## Not done / next steps
1. **tic80_libretro.xcframework is missing** but project.yml embeds it. Cores run 48335547747 (cores/consoles-3,
   target tic80, FFT disabled) was running at the pause: download its "cores" artifact into Cores/ and commit, or if
   it failed, remove the tic80 entry from project.yml and the TIC-80 system's Kind mapping until it builds.
2. Then run app.yml (one at a time): `gh workflow run app.yml --repo samgoldsteinm/switch-interp-lab --ref feature/consoles-2 -f engine=new`.
   The Swift has not been compiled yet: expect a round of compile fixes (new GameSystem cases in exhaustive switches,
   ThirdBatch.swift, NaomiSets.swift, PadStyle.thirdBatchSpec).
3. Run the boot tests; drop allow_fail where they pass.
4. Not added (candidates): CD-i (same_cdi, heavy MAME build), jollycv (My Vision/CreatiVision), vemulator (VMU),
   uw8, uxn, gametank, hyperscan, playdia; N64DD (needs the copyrighted IPL). Dropped for licence: PicoDrive/GPGX Pico
   and 32X (non-commercial), Opera 3DO (non-commercial), amiarcadia (non-commercial), tamalibretro (copyrighted ROM).
5. RetroAchievements left off for the new systems (memory maps unchecked).

## Findings
- **NAOMI/Atomiswave**: MAME 0.289 core lacks the drivers (314 naomi + 35 dc_atomiswave sets in mame_all_sets.bin).
  Flycast had them compiled out (TEXEL_DREAMCAST_ONLY). Now: sets are classified by MAME name (NaomiSets.swift), BIOS
  zips (naomi, naomi2, naomigd, hod2bios, f355dlx, f355bios, airlbios, awbios) go to System/dc, GD-ROM CHDs
  (gdl-####.chd) to NAOMI/disks; a game launches from NAOMI/roms, a folder of links holding all library NAOMI/AW sets
  (clone parents) and `<set>/<disc>.chd`. Light-gun sets use the lightgun device on port 0 (finger aims), Start/coin
  from the pad.
- **CD32**: PUAE with `puae_model=CD32` (never AROS), joypad device set after load to get the CD32 pad; needs the
  player's kick40060.CD32 and kick40060.CD32.ext (System files). CUE/ISO/CHD with an AMIGA/CDTV ISO system id are
  detected as CD32; others can be moved with Change system.
- Vectrex system ROM is built into vecx (Smith Engineering's free non-commercial permission): flag for the owner.

## Branches and runs
- feature/consoles-2 (this branch), cores/consoles-3 (build script, patches).
- Cores runs: 48333632953 (all, 17 built, tic80 failed), 48328692946 (flycast, success), 48335547747 (tic80 only, running at pause).
