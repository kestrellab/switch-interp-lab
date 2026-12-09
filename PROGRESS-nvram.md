# MAME NVRAM fix (CPS3 asks for the CD install on every launch)

Root cause: libretro MAME writes NVRAM (CPS3 flash SIMMs, settings, high scores) only when the game closes
(retro_deinit -> retro_finish -> retro_machine_exit -> nvram_save). The path itself is fine
(Application Support/System/mame/nvram/<set>/, created on write; ArcadeSets.linkLibrary only removes symlinks in
System/mame/roms). An app ended from the background (app switcher swipe, iOS memory kill) never runs that, so the
installed flash was lost.

Fix:
- Core (branch cores/mame-nvram, Tools/patches/mame-nvram-flush.patch, run 48312647664): new export
  `retro_kestrel_nvram_flush()` -> `running_machine::retro_nvram_flush()`. Writes only files whose contents changed
  (length + CRC32 + 64-bit mix per file), each to `<file>.tmp` then renamed over the old file, so a kill mid-write keeps
  the old NVRAM. The exit save uses the same path (falls back to stock nvram_save on error).
- App (branch fix/mame-nvram): `LibretroCore.flushNVRAM` (optional symbol); `EmulatorSession.pause()` calls
  `flushCoreNVRAM()`, which runs the flush on a utility queue under coreLock inside a background task. Leaving the app
  already pauses into the menu, so going to the app switcher saves. No cost while playing.

Owner test: on the new build run the SF3 CD install once more, open the menu (or go Home), quit/swipe the app away,
relaunch: the game should boot straight to the title.
