# Staged gameplay renders

## Combat storefront

The `CombatStore` scenes reuse the torpedo, corvette and evasion compositions
with authored moving cameras. The renderer exports the space action without a
HUD. The Python script adds portraits and localized copy after capture.

On macOS, with Pillow and FFmpeg with VideoToolbox installed:

```sh
make macos
python3 tools/capture/render-combat-store.py --capture --locale en-US
python3 tools/capture/render-combat-store.py --locale ru
```

The first command with `--capture` creates the shared clean footage under
`build/StoreCombatGallery/backgrounds`. Reuse it for other locales by omitting the
flag. Edit the short lines in `combat-store/copy.json`. A locale can also
provide a radio recording and its trim range. Each locale folder contains
the 4K creative header video and four screenshots per device size. The
screenshot set uses two missile fights with different-sized blasts, a
dreadnought flyby and an eight-fighter battle among asteroids. Each still
includes a character portrait and either a story quote or a gameplay headline.
Use `stillText` in the copy file when the screenshot uses a different line than
the video. Add `--screenshots-only` to refresh the stills independently.

Run `python3 tools/capture/render-combat-store.py --screenshots-only --locale all`
to export the 21 App Store locales from the same clean plates. The stills-only
translations are in `combat-store/screenshots.json`. The exporter uses Core Text
for headline scripts that need font fallback or contextual shaping.

## Arcline storefront

Record the career races on a booted Simulator. The recorder uses the career
grid, including the named rivals and their liveries. Its filming driver uses
normal vehicle physics with steadier throttle and predictable racing lines.
Shot windows, cameras and localizable captions live in
`arcline-store/gallery.json` and `arcline-store/preview.json`. The exporters read
the portraits and names from `games/arcline/story`.

```sh
make racing-simulator
python3 tools/capture/render-racing-store.py \
  --iphone-simulator "$iphone_device" --ipad-simulator "$ipad_device"
python3 tools/capture/render-racing-preview.py \
  --iphone-simulator "$iphone_device" --ipad-simulator "$ipad_device"
```

The recorder seeks through the live race simulation before each clip and
saves speed, boost, skid, and contact checks with the footage. The preview
compositor rejects edit ranges with contact or unstable cars near the player
and requires equal screen time for the game camera and the broadcast angles.
It uses the recorded telemetry with the game's audio. The recorder uses the
live Metal world and SceneKit actor passes. Use `--weather rain` with
`--gallery tools/capture/arcline-store/gallery-neon-rain.json` for the wet
Neon Meridian gallery, and `--recipe tools/capture/arcline-store/preview-neon-rain.json`
for the matching preview. Omit the Simulator flags to reuse the existing clean
plates. The screenshots appear under
`build/ArclineBroadcastStore/en-US/Screenshots` in three sizes. The previews
and poster frames appear under `build/ArclineBroadcastStore/video/en-US`.

## Bastion Wing storefront

Build both targets before recording. Use existing Simulator devices with the
iOS runtime already installed. An iPhone 17 Pro Max and a 13-inch iPad Air
produce the 6.9-inch and 13-inch storefront sets.

```sh
make macos
make ios-simulator
gallery=build/StoreFree/Showcase
xcrun simctl list devices available
./tools/capture/record-bastion-preview.sh "$ipad_device" "$gallery/ipad-recordings"
./tools/capture/record-bastion-preview.sh "$iphone_device" "$gallery/iphone-recordings"
./tools/capture/render-bastion-store.sh
xcrun clang -fobjc-arc -fmodules tools/capture/StorePreview.m -framework AVFoundation -framework ImageIO -o "$gallery/StorePreview"
"$gallery/StorePreview" "$gallery/ipad-recordings" "$gallery/BastionWing-AppPreview-iPad.mp4" ipad
"$gallery/StorePreview" "$gallery/iphone-recordings" "$gallery/BastionWing-AppPreview-iPhone.mp4" iphone
```

Set `ipad_device` and `iphone_device` to the corresponding Simulator device IDs.
The recorder runs Corvette Hunt, the Cargo Run dialogue and First Watch.
Set the Simulator language to English for the en-US storefront. Stop any other
App Preview recording on the selected device before starting.

The storefront set in `$gallery/Dynamic` opens with two uncaptioned spaceflight
images. The other two add portraits and dialogue from the game to scenes
with room for both. `StoreDialogue.m` controls those overlays.
`StorePreview.m` edits the live captures at 30 fps and uses
the game's Lancer Flight score. Upload the two MP4s to the App Preview slots
for their devices. The separate staged trailer below is for promotion.

## Uncaptioned game renders

These scenes render the normal game assets, sky, exhaust, projectile ribbon
and HUD through `SceneKitRefresh`. They are authored compositions, rather than
captures of a live mission. No Simulator or input timing is required.

Build the macOS app, then render the store compositions at iPhone and iPad sizes:

```sh
./build.sh
./tools/render-store-scenes.sh
```

The script writes four Bastion Wing screenshots per device into the `iPhone`
and `iPad` folders under `build/StoreFree/Revised/`. Pass another output
directory as its first argument to keep experiments elsewhere.

To render one scene, including a quick preview:

```sh
build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier \
  --render-scene tools/capture/bastion-torpedo-run.json /tmp/torpedo-preview.png 1280 590
```

## Render the trailer

From the repository root on a Mac with a desktop session:

```sh
make macos
mkdir -p build/StoreTrailer
xcrun clang -O -fobjc-arc -fmodules tools/capture/StoreTrailer.m plugins/capture/Capture.m \
  -framework AVFoundation -framework CoreVideo -o build/StoreTrailer/StoreTrailer
build/StoreTrailer/StoreTrailer build/StoreTrailer/BastionWing-Trailer.mp4
```

The trailer tool defines the flight choreography, cut points and audio cues. The
game renderer streams offscreen frames into AVFoundation using the same dynamic
chase camera, player models and gunsight as live flight. The
default `iphone` preset exports
1920 × 886 landscape at 30 fps. Pass `ipad`, `mac` or `draft` after the output
path for 1600 × 1200, 1920 × 1080 or 960 × 444.

For App Store creative assets, use `header` for the 3840 × 1646 product page
header or `search` for the 1920 × 1280 search result video.

This is a staged promotional trailer. Apple requires screen captures of the
app for the App Preview slot. [App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/#accurate-metadata)

## Scene definitions

`missile-evasion.json` is kept but no longer rendered for the store. Each JSON file preserves a composition:

| Field | Meaning |
|---|---|
| `skySeed` | The game's seeded space backdrop |
| `time` | Still capture time and the reference time for authored positions; simulation steps at 60 Hz |
| `eye`, `lookAt`, `fov`, `roll` | Camera position, aim, field of view and bank in radians |
| `cameraVelocity`, `aimVelocity`, `rollRate` | Optional camera motion relative to the camera pose at `time`, per second |
| `cockpit` | View from the first object's cockpit eye, with the cockpit interior and its live displays; `eye` and `lookAt` are ignored |
| `followPlayer` | Move the authored camera with the first object's velocity; enabled by default |
| `hud` | Show the gameplay HUD in stills and video; enabled by default |
| `authoredCamera` | Use the authored camera and its movement when streaming video; stills already use it |
| `dustStreakScale` | Multiply the length of the existing speed streaks without moving the camera faster; defaults to 1 |
| `objective` | A normal localization token for the HUD |
| `objects` | Registered game models with capture positions, linear and local angular velocities, facing vectors, bank in radians, throttle, optional target labels and optional last-visible time `until` |
| `missiles` | A timed cubic path: launch, bend, approach and target points, with start time and duration; `fromPlayer` derives the launch history from the moving ship |
| `bolts` | Laser bolts in world space: `from`, `velocity`, `start`, `life` and `friendly` |
| `explosions` | The game's explosion effect: position, velocity, trigger time, scale and debris model |

Coordinates use game space: metres, +Y up, forward along -Z. The first object is
the player's ship. Models use the normal `ship:`, `cap:` and `proj:` names.
Video uses the flight camera by default. Set `authoredCamera` to carry the
scene's camera pose and movement into video. The `cockpit` setting selects the
interior view.
For `fromPlayer` missiles, `launch` is a ship-space muzzle offset. The launch
point is transformed by the ship's position and orientation at the firing time,
and the initial path tangent includes the ship's velocity plus its secondary
weapon's launch speed. The old wake remains in world space as the camera and
ship fly ahead; it can pass behind the camera. Other missile paths use world
coordinates, for flybys from other ships.

Missile paths are staged for composition; their flare and ribbon use the same
renderer as live gameplay. Older ribbon samples broaden and fade for two seconds
after emission. The warm wake is deliberately faint and additive, so scenery
remains visible through it.

Ships facing the camera are lit only when the sun is behind it; `cockpit-formation.json` is turned so that it is.

Camera, geometry, timing and HUD layout are repeatable. SceneKit's exhaust
particles can vary slightly between runs. Keep visual review manual; this tool
is not a screenshot test suite or a CI gate.
