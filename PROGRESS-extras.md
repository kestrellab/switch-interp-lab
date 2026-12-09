# Extras batch (feature/extras)

Libretro cores RetroArch builds for iOS that Kestrel Lab lacked, with free-software licences. Cores are built by
Tools/build_core_extras5.sh on cores/extras-5 (cores.yml) and committed in Cores/. App code: Texel/Models/ExtrasBatch.swift,
with one arm per exhaustive GameSystem switch.

## Added

| System | Core | Licence | Size (xcframework) | Player supplies |
|---|---|---|---|---|
| FM Towns | geartowns | GPL-3.0 | 6.3 MB | FMT_SYS/DOS/FNT/DIC.ROM (F20 optional) |
| BBC Micro | b2 (built-in ROMs removed) | GPL-3.0 | 12 MB | os12.rom, basic2.rom, dfs226.rom |
| Commander X16 | x16emu | BSD-2-Clause (+ ymfm BSD-3, miniz MIT) | 0.8 MB | rom.bin (x16-rom) |
| IBM PC/XT | virtualxt (no FreeDOS disk) | BSD-1-Clause; free Turbo XT BIOS | 0.5 MB | a bootable disk |
| Philips P2000T | m2000 (built-in ROMs removed) | GPL-3.0 | 0.3 MB | P2000ROM.bin, BASIC.bin |
| Elektronika BK | bk-emulator | HPND / MIT | 0.4 MB | MONIT10 + FOCAL10 or BASIC10 (per model) |
| Enterprise | ep128emu (built-in ROMs removed) | GPL-2.0 | 3.8 MB | exos21.rom, basic21.rom (exdos13.rom for disks) |
| Cassette Vision | pd777 | MIT | 0.7 MB | nothing |
| TI-83 | numero | GPL-2.0 | 1.5 MB | the calculator's ROM |
| Discrete Arcade | dice | GPL-3.0 | 11 MB | nothing for ROM-less games |
| Doom 3 | boom3 | GPL-3.0 + id terms | 19 MB | the game's data |
| Quake II (+3 mission packs) | vitaquake2 x4 | GPL-2.0 | 3.3-3.8 MB each | the game's data |
| Free Games | mrboom, jumpnbump, craft, 2048 | MIT, GPL-2.0, MIT, Unlicense | 17, 1.0, 2.2, 0.2 MB | nothing |
| Game Music | gme | GPL-3.0 / LGPL-2.1 | see Cores/ | music files |

## Dropped (see the handback report for reasons)

mu, px68k, quasi88, galaksija, theodore, dinothawr, reminiscence, xrick, superbroswar.

## Not done / to check on device

- Kind raw values match the built framework names (checked against the CI artifact).
- No app build was started; the next combined build folds this in with feature/manuals.
