# Game engines (feature/engines) - progress

Resumed 2026-12-09. All six cores built; app build next.

## Done
- App code for six engine systems: ScummVM, Doom (PrBoom), Quake (TyrQuake), Wolfenstein 3D (ECWolf),
  Cave Story (NXEngine), RPG Maker 2000/2003 (EasyRPG) - commit 9a977c4. Importer recognition, system
  names/tiles, touch controls (ScummVM: tap = click, two-finger tap = right click, keyboard), per-game saves,
  Adding games guide, licences, boot-test entry (ScummVM launcher; others skipped: need game data).
- Licences checked, all GPL-compatible, none dropped: ScummVM GPL-3+, PrBoom GPL-2+, TyrQuake GPL-2+,
  ECWolf (libretro fork without the non-commercial MAME OPL) GPL-2+, NXEngine GPL-3, EasyRPG GPL-3.
- Cores built and committed (721f330): prboom 7.3M, tyrquake 2.0M, ecwolf 3.6M, nxengine 1.8M
  (cores run 48327477840).
- Build script fixes on cores/engines (E:\kl-engines-cores): exec bit, libretro-deps prefetch,
  libmad `version` file removal, no USE_ENET=0, EasyRPG `set +u`, libpng `<fp.h>` fix (latest).

## Not done
- ScummVM core: last run 48333066226 failed (libpng included <fp.h>); fix pushed, rebuild running as
  48337300653.
- EasyRPG core: run 48333072006 never got a runner (cancelled after 15 min); rebuild running as 48337306883.
- Cores/scummvm.xcframework, Cores/scummvm_assets, Cores/easyrpg.xcframework not yet in this branch,
  so the app build would fail to link those two until they are added.
- No app.yml build yet, so no build number.

## Next steps
1. Check runs 48337300653 (scummvm) and 48337306883 (easyrpg). On failure: fetch job logs, fix
   Tools/build_core_engines.sh on cores/engines, re-dispatch
   `gh workflow run cores.yml --ref cores/engines -f script=build_core_engines.sh -f target=<scummvm|easyrpg>`.
2. Download artifacts cores-scummvm / cores-easyrpg, copy into Cores/ (scummvm_assets too), check file
   sizes against GitHub's 100 MB limit, commit. If an engine can't build, remove it from project.yml,
   LibretroCore.forSystem, GameSystem etc. and say why.
3. Recopy Tools/build_core_engines.sh from cores/engines if it changed again.
4. One app.yml run (wait until no other app.yml run is queued/in progress), then report the build number.

## Update after resume
- ScummVM core built (cores run 48376841968) with LITE=1: ScummVM's own list of classic adventure engines.
  The full build was 120 MB a slice, over GitHub's 100 MB file limit. Now 34 MB a slice; theme and engine data 57 MB
  (data for engines left out removed). Importer no longer claims AGS, Wintermute, Grim, Blade Runner or Z-Vision games.
- EasyRPG core built (cores run 48369640544), 17 MB.
