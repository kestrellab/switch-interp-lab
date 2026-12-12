# Kestrel Lab roadmap

Ideas to add over time, in the order agreed. Checked items are done; the rest are waiting their turn.

## In progress (agreed order)
1. [x] **Run-ahead** for the retro consoles: cuts input lag by running a frame or two ahead (Off / 1 / 2 frames).
2. [x] **Start-up tests in CI**: every emulator boots a free homebrew test game on each update, so breakages are caught before TestFlight.
3. [x] **Neo Geo with Geolith**: AES/MVS cartridges and Neo Geo CD, with MAME `.zip` sets converted to `.neo` at import.
4. [ ] **Switch speed**: next targets are graphics-side memory translation (about 16–19% of time) and .NET memory clean-up (about 8–13%). Guided by Mario Kart numbers from the latest build.
5. [ ] **Online play**: netplay for retro consoles (later with rollback), and Switch local-wireless play over an internet relay.

## More consoles
- [ ] Sega 32X: no usable emulator (PicoDrive and Genesis Plus GX are non-commercial; MAME's 32X is marked not working; ares isn't libretro)
- [x] Atari Jaguar cartridges (Virtual Jaguar, build 65)
- [x] Atari Jaguar CD: Virtual Jaguar runs at least Blue Lightning (confirmed 2026-12-08); .cue discs filed under Jaguar
- [x] Atari 7800 and 5200
- [x] ColecoVision and Intellivision
- [ ] 3DO: no usable emulator (Opera carries FreeDO's non-commercial licence)
- [x] PC-FX and Pokémon Mini
- [x] Home computers: MSX, Commodore 64, Amiga, DOS (DOSBox Pure) (in app since build 79); C64 uses the player's own ROMs

## Arcade
- [x] Arcade CHD support (CPS3 / Street Fighter III, Gottlieb laserdiscs); American Laser Games driver added (alg; MAME has no good laserdisc dumps yet, patch wiring the LDP-1450 untested); touch light gun
- [x] RetroAchievements for arcade games (build 92, experimental: RA writes arcade sets for FinalBurn Neo)
- [x] Check .7z sets' checksums like .zip sets (build 87)

## Play on the big screen and with controllers
- [x] AirPlay / HDMI TV mode, with the phone as controller or second screen (DS, 3DS, Wii U, Switch) (build 94; "Game on the TV" switch in Play on a TV)
- [ ] Controller layouts saved per game
- [ ] Proper iPad layouts
- [ ] Custom controller artwork for the 11 new consoles (they use the plain layout)

## Polish
- [x] Build 173: every feature free, no paid plan or tip jar; 17 more systems (FM Towns, BBC Micro, X16, PC/XT, P2000T, BK, Enterprise, Cassette Vision, TI-83, DICE, Doom 3, Quake II, free games, game music); Switch audio self-heal; online play (Dreamcast DCNet, PSP ad hoc + revival, GameCube adapter, Switch local wireless via Ryujinx LDN)
- [ ] Netplay with a friend: Game Center lobby, rollback for retro cores, Dolphin netplay (feature/netplay, in progress)
- [x] Game manuals (build 173); online lookup waits for the ScreenScraper developer login
- [ ] Home screen widgets ("continue playing"), Siri and Shortcuts to start a game, per-game home screen icons
- [x] Library (build 91): collections, playtime, recently played across devices, auto-filled year, genre and players
- [x] HD texture packs and upscaling for N64, GameCube and PS2 (build 86; extends the existing Enhancements texture packs; Files › Texture Packs)
- [x] CRT and handheld screen filters: already in the app (Screen effect: LCD grid, CRT, Scanlines) — don't add a second one
- [ ] Link cable play between two phones: Game Boy, GBA, DS

## Rewind everywhere
- [x] Arcade rewind (on by default) and GameCube slow rewind (Labs, every 2 s)
- [x] Neo Geo rewind (cartridges)
- [x] Neo Geo CD rewind (build 87) (states about 7 MB)
- [x] RetroAchievements for Neo Geo cartridges (build 92; .neo looked up by set name when unknown)
- [ ] Maybe later: Wii and PS2 slow rewind as Labs experiments (states near 100 MB; expect hitches)
- [ ] Not now: 3DS (states over 100 MB). Switch, Wii U and Vita first need save states at all (a big project each)

## Start-up test gaps
- [ ] N64 test hangs on its first frame in the simulator only (games run fine on the phone, confirmed 2026-12-08): fix the test setup
- [ ] Add tests for Arcade (needs a simulator build of MAME), Neo Geo, Lynx, Neo Geo Pocket, Virtual Boy, PSP, Saturn (Yabause), PS2 (Play!)

## Smaller follow-ups
- [x] RetroAchievements for Intellivision (build 92); Atari 5200 not possible (core gives no memory, no RA hash)
- [x] PC-FX CHD files recognised (build 87) (now filed as PC Engine)
- [x] RetroAchievements for PC Engine CD games (build 92, .cue only), GameCube, Wii (raw .iso) and PS2 on Play!
- [ ] RetroAchievements for PS2 on ARMSX2 (needs a small core patch exposing EE RAM)
- [x] Picture in Picture for software-drawn games (build 88)
- [x] "Show challenge badges" switch (build 92)
- [x] Atari 2600/7800 games named `.bin` recognised automatically (checksum lists, build 79)
- [x] Sega CD CHD files compressed with zstd (build 87) recognised (now filed as Saturn)
- [x] Lynx screen-rotate button (build 87)
- [x] Hogwarts Legacy black sky fixed (build 248); 0.5x/0.75x crash fixed (build 261)
- [ ] Hogwarts Legacy black blocks in the cave: they are walkable map geometry drawn black (not fog). Ruled out by tests 1-11: missing bindless textures (0054/0055, Q), NaN clamps, fast math, barriers, integer textures, resolution. Test 12 (build 268, patch 0056) letters: V shadow compares always lit, W clamp shadow compare depth (D24 is float on iOS), T BC decoded on CPU, U compressed textures top mip only, X more run-time bindless shapes. New logs: BC path, CPU format conversions, D24 mapping, vertex formats/strides, depth-compare samplers

## Not possible on iPhone
- PS3, Xbox, Xbox 360: need JIT, which Apple doesn't allow for this kind of app.
- RetroAchievements Hardcore: needs about 6 months as a public app; Kestrel Lab is internal TestFlight only.

## Done
- [x] RetroAchievements (softcore), progress counters and leaderboards (view only)
- [x] Sega Saturn (Beetle Saturn with BIOS, Yabause without)
- [x] Switch saves in iCloud Sync
- [x] Rewind on N64, PSP, Dreamcast, Saturn and Sega CD (Labs switch)
- [x] Faster Switch interpreter (16-byte records, constant folding)
- [x] SG-1000, Master System, Game Gear, Sega CD, PC Engine / TurboGrafx-16, Neo Geo Pocket, WonderSwan, Lynx, Atari 2600, Virtual Boy
- [x] Arcade with MAME 0.289 (about 2,400 games)
- [x] Kestrel loading animation; Texel artwork and name replaced
- [x] Files app BIOS folder (Kestrel Lab > BIOS): every installed BIOS and key per console; files copied in are installed (build 67)
- [x] C64 runs on the player's own ROMs (Commodore's aren't shipped)

## Done in build 85
- [x] Every file type the cores take (build 79); Games folder in Files; artwork reset, progress and time limits; Mario Kart load prediction table (+35% at the start straight)

## Combined builds
- [x] Build 95: build 85 + HD textures, small gaps, Picture in Picture, library, teal tint
- [x] Build 99 (= app ca397e9): build 95 + more RetroAchievements + TV mode
- [x] Build 134 (= app b8d4cc9): build 99 + CPS3 install kept (MAME NVRAM saved on pause) + 29 consoles/fantasy consoles (incl. CD-i, NAOMI, CD32, PICO-8, TIC-80) + 13 home computers + 6 game engines (ScummVM, Doom, Quake, Wolf3D, Cave Story, RPG Maker) + MK8 16-byte pair fusion (results screen +40%). 91 systems.

## Next
- [ ] Switch speed, next steps: longer fused blocks, return-address misses, native timer reads, GPU thread, pipeline cache budget
- [ ] Online play (after Switch speed)
  - In person: host shows a QR code; a friend scans it and their phone joins as Player 2. Because the app is internal TestFlight only (no App Store, so no App Clip for strangers), the friend's phone opens a web controller page in Safari (no install), connected over the local network/WebRTC; friends who have Kestrel Lab join in the app instead.
  - Remote: invite link / room code for playing over the internet (netplay for libretro cores with rollback where supported).
- [ ] American Laser Games: test the new laserdisc wiring with a player's own disc image
- [x] Settings icons sometimes turned system blue instead of teal (build 95)
- [x] CPS3 asked to install every launch (build 134)

## Builds 317-320 (exp/reskin, December 12)

- 317: softer Home glow; the Home design preview shows the real layout.
- 318: sync on request (rules 0-9): other devices see the list and ask for what they want. Console totals in the sync
  lists. One copy per device: local iCloud copies and old scratch folders are cleared.
- 319: Wi-Fi sync sends three pieces at once, smallest games first, while it is still checking the rest.
- 320: Send (rule 10): a paper plane sends a game or system file to every device, which adds it by itself. A note when a
  VPN is on: one on the tablet slowed a real sync about 15 times.
- Not yet tried on real devices: 318-320 with Android build 31 or Windows build 376.

## Build 313 (exp/reskin)
- Cloud Sync: "Forget device" no longer leaves other devices waiting for the forgotten one's list (`forgotten` in catalog.json), and a save that only the forgotten device had listed isn't replaced by an older one. Compiled, not tested on a device. A phone stuck from an earlier Forget must disconnect and reconnect once.
- Cloud Sync: file names stay within Android's 255-byte limit.
- [ ] Next build: forgetting a device also keeps the devices it had forgotten itself (8ee57b3, not compiled yet).
- Android app (kestrel-android, its own chat): PSP core build, netplay design, Wi-Fi sync review and design review handed over.

## Builds 263-272
- [x] Wii: aim the pointer by pointing the iPhone (Aim with iPhone + Recenter) (build 265)
- **Build 272: up to four controllers on screen.** A badge per player on the home bar and pause card (shrinks as more connect), tap to make any controller Player 1, and a Player 1 row in the pause menu that rotates it. Untested on device; may not reach Switch games (the engine reads controllers itself).
- **Sync of Switch keys and firmware** with BIOS, both ways, and Windows emulators built into Kestrel Lab: prompt given to the Windows chat. `sync/format-2` is not in a phone build yet.
- [x] Save import (build 263); main-thread freeze fixes (build 263)
- [ ] Windows: Wii motion/aim prompt given to the Windows chat (SDL gyro + DSU)

## Builds 197-262
- [x] Switch: Hogwarts sky fixed, below-1x scale crash fixed, MK8 shader cache and audio fixes, per-game Graphics test row
- [x] SNES/controller freeze fixes (controller plug-in, fast-forward)
- [x] Cheat freeze hint: if a game stalls with cheats on, it offers to turn them off (a libretro cheat froze War of the Gems)
- [x] Crash report screen no longer freezes on big reports; whole report can be shared
- [x] Game page focus with a controller, Recent tab default, automatic home layout reset, screen fit
