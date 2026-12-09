# TV mode (feature/tv-mode)

## What existed (build 85)
Game settings › Controller › "Play on a TV" (help text only) plus a real external-display scene: Info.plist
`UIWindowSceneSessionRoleExternalDisplayNonInteractive` → `ExternalGameSceneDelegate` (and an iOS 27
`sceneAccessory` path). While a game ran, the game picture moved to the TV window at the TV's resolution (not mirroring),
for EmulatorSession consoles, Wii U (GamePad screen stayed on the phone) and PS2 web. Gaps: no Switch; DS split
was opt-in ("Top screen on TV", off by default); no 3DS split; no way to keep mirroring; the TV showed
"Open a game in Kestrel Lab" outside games; the phone kept showing the picture (software cores) or black.

## What changed
- `ExternalGameDisplay`: `enabled` (UserDefaults `tv.enabled`, default on), `swapsScreens`, `switchSurface`,
  `splits3DSScreens`. The TV window is shown only when TV mode is on and a game is open, so the library and
  TV mode off fall back to mirroring.
- The existing "Play on a TV" row now has the "Game on the TV" switch and updated text. There's no second entry.
- Phone as controller: `TVPhonePanel` ("Playing on the TV") replaces the picture. Pointer/light-gun games keep theirs.
- Switch: the MoltenVK surface moves into the TV window. In touch screen mode the phone panel is the touch screen.
- DS: split by default (`dsTopScreenOnTV` nil = on). The pause menu has a "Touch screen on the TV" swap, and phone touches still reach
  the touch screen (`GameSurfaceView.pointerCrop`).
- 3DS: TexelHardwareRender.c gets a second output: a second CAMetalLayer swapchain drawing the same frame, and each
  output cropped by viewport to `retro_texel_get_3ds_screen_rects`. The core layout is forced to "default" while split.
  The pause menu has the same swap control.
- PS2 web shows the phone panel.

## Build status
Run 90 (0adcaa0) was cancelled in the queue, not a compile failure, and has been re-queued. There's no passing build yet as of writing.

## To test (Apple TV or USB-C/HDMI)
1. In the library, the TV mirrors the phone. Start a game and it fills the TV, while the phone shows controls and a "Playing on the TV" panel.
2. The "Game on the TV" switch off means mirroring during play.
3. Switch game on the TV, plus touch screen mode on the phone.
4. DS: top screen on the TV, touch screen on the phone. Then try the pause menu swap.
5. 3DS: top on the TV, touch screen on the phone (second output, the riskiest part). Try the swap, and check that touch lands correctly.
6. Frame pacing: FIFO presents follow the TV's refresh. A 50 Hz TV would slow 60 fps games.
7. Unplugging or reconnecting mid-game should move the picture back to the phone.
