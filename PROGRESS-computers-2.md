# Computers 2 (feature/computers-2)

Thirteen more home computers: ZX Spectrum (Fuse), Amstrad CPC (Caprice32), Atari 8-bit (Atari800, Altirra OS),
Atari ST/STE (Hatari, EmuTOS bundled in Cores/emutos), VIC-20, C128, Plus/4 and PET (VICE, the player's ROMs), ZX81 (81),
Macintosh (Mini vMac, the player's MacII.ROM), Sharp X1 (X Millennium, the player's IPLROM.X1), PC-98 (Neko Project II Kai,
simulated BIOS) and Apple II (AppleWin, the player's ROMs).

- Cores: branch cores/computers-2 (Tools/build_core_computers2.sh, patches in Tools/patches). Built by cores.yml runs
  48327813399 (12 cores) and 48335766224 (np2kai); committed in Cores/.
- Swift: Texel/Emulation/ComputerSupport2.swift plus the usual per-system switches.
- Dropped: QUASI88 and px68k (fmgen/MAME licences), SimCoupé (unfinished port), Theodore and ep128emu (ROMs embedded
  without a redistribution note).
- Not yet compiled in CI: builds 98 failed (RomIdentifier `.union` on an array, fixed in aa4ea83); 108 and 112 were
  cancelled before compiling. Left for the combined build.
- Boot tests: Tools/boot-tests (new content from make_computers.py; ZX81, Mac, X1 and Apple II have none).
