# Alternative cores (feat/more-cores)

Players can pick a second or third engine for a console in Settings › Emulator cores, or per game in Game settings ›
Core (`CoreChoice`). The default (first) core for each console is unchanged. Cores are built by
`Tools/build_core_alternates.sh` through `.github/workflows/cores.yml` (target `all`, or one core by name); each is pinned
to a commit in that script and its framework carries `LICENSE` and `SOURCE` (repo/tree/commit).

## Constraints

- No JIT on iOS: every core here runs an interpreter. Recompilers are switched off at build time (gpSP
  `HAVE_DYNAREC=0`, Beetle PSX `HAVE_LIGHTREC=0`, DeSmuME `DESMUME_JIT=0`, SwanStation without its AArch64 recompiler
  and fastmem: `Tools/patches/swanstation-0001`).
- Graphics: the host offers OpenGL ES 3 through EAGL (`OpenGLRender.swift`, what Flycast and mupen use) and Vulkan on
  MoltenVK for `usesHardwareRender` cores. Beetle PSX HW is built with its OpenGL ES 3 renderer only, and the host
  answers GET_PREFERRED_HW_RENDER with GLES3 for it (as for Flycast). SwanStation uses its software renderer.
- No BIOS or firmware is bundled. Cores that need one use the player's own file from System files, under the names the
  app already stores (`scph550x.bin`, `lynxboot.img`, `colecovision.rom`, `syscard*.pce`, `disksys.rom`,
  `gba_bios.bin`). When a chosen core can't open a file type or lacks its BIOS, the game starts on the automatic core
  (`LibretroCore.Kind.alternateCanRun`).
- Licences: GPL-2, GPL-3 or BSD only; recorded in `LicensesView.swift` with the other cores.

## Cores

| Console | Core | Licence | No-JIT path | Expected speed, A17/A18 class |
|---|---|---|---|---|
| NES | FCEUmm | GPL-2 | plain interpreter | far above full speed |
| NES | Nestopia UE | GPL-2 | plain interpreter | far above full speed |
| SNES | bsnes (bsnes-libretro, bsnes 115 + HD Mode 7) | GPL-3 | interpreter; libco in `__TEXT` | full speed; SA-1/Super FX games heaviest. bsnes-hd beta not used: older fork of the same code, and bsnes-libretro already has HD Mode 7 |
| GB/GBC | Gambatte | GPL-2 | interpreter | far above full speed |
| GBA | gpSP | GPL-2 | interpreter (`HAVE_DYNAREC=0`) | full speed; the interpreter is lighter than mGBA |
| PS1 | SwanStation | GPL-3 | cached interpreter, no fastmem, software GPU | full speed in most games at 1x |
| PS1 | Beetle PSX HW | GPL-2 | Mednafen interpreter, GLES3 renderer | full speed at 1x in most games; the heaviest PS1 choice |
| DS | DeSmuME | GPL-2 | interpreter (its JIT is x86/ARM32 only) | 2D games full speed; 3D games may drop below 60 |
| PC Engine | Geargrafx | GPL-3 | interpreter | far above full speed |
| Lynx | Beetle Lynx | GPL-2 (Handy parts zlib) | interpreter | far above full speed |
| ColecoVision | JollyCV (already bundled) | BSD-3 | interpreter | far above full speed |

JollyCV looked for `coleco.rom`; `Tools/patches/jollycv-0001` makes it read the app's `colecovision.rom` first and the
on-screen keypad (the keyboard number row, as Gearcoleco does).

Not added: BlastEm (x86-only recompiler) and Kronos (needs desktop GL compute), excluded before this branch.

## Saves

Battery saves the core exposes in memory stay the app's own and carry over between cores. Files a core writes itself go
to a per-game folder (`MemoryCards/More/<game id>`): DeSmuME's `.dsv` saves, Beetle PSX's second memory card, FDS disk
writes. Save states are per core and don't load on another, as before.
