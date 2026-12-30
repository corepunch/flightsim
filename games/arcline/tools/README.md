# Generated tracks

The [tracks plugin](../../../plugins/tracks/Tracks.h) builds the curve, road,
city and textures from a seed. [TrackLibrary](../cgame/track/TrackLibrary.m)
selects the circuits, titles and progression used by Arcline.

Launch arguments: `-autostart YES` skips the menu and starts a race; `-track <0...3>`
picks a library circuit, `-seed <n>` generates a new one, `-car <0...5>` picks the car
and `-laps <n>` the distance. `-autoDrive YES` runs the demo (the car glides round the centre line
driver, no countdown). `-recordVideos <dir>` renders an overview, a start-line shot and a
drive-through per circuit instead of starting the game (`-recordStillsOnly YES` for stills only).
Use `-recordTracks 0` to capture a single circuit. Add `-recordShowroom YES` in stills
mode to include two views of the selected car.

## Live course rendering

The iOS and tvOS packager compiles `plugins/tracks/render/Track.metal` for
the selected OS and simulator or device target. In a live race, look for
`Circuit stencil shadows` and `Metal circuit ready` in the log. The first
reports the static volume count and uploaded payload bytes. The offline
recorder uses the scene path.

Run `make -f plugins/Checks.mk mesh` at the repository root for hull closure,
seam welding, silhouette winding, moving instances and index widths. For a
low sun, use Ember Skyway (`-track 1`) and check the shadow sweeping across
the bank at the tunnel exit. The car hull should shade the road without
darkening its own paint. Tunnel shadows should reach both the road and cars.

Live Metal races have a 40% chance of rain. Local restarts pick again.
Use `-raceWeather dry` or `-raceWeather rain` for repeatable local tests.
Omit the argument for random weather. LAN races share the server's grid
seed and ignore local overrides. Rain affects visuals only.

Use `-autostart YES -driver rival -track 0 -car 0 -profileWorld YES -raceWeather dry`
for a 120-frame sample after 30 warmup frames. Add `-profileWorldWarmup 300
-profileWorldFrames 600` to skip the countdown and time the moving field
at 60 Hz. Both frame counts are capped at 3600. Repeat with
`-raceWeather rain` and keep screen recording off during both samples.
The final footprint, live heap and Metal allocation readings overlap.
Some simulators do not report Metal allocations. Launch the same build with
`-trackSSR NO` to isolate the reflection pass or with `-legacyTrack YES`
to compare the SceneKit course on the same display surface. Keep display
size and route fixed. Update and encoding time includes drawable waits.
The GPU interval covers the display command buffer. A zero timed count
means timestamps were unavailable. Use a device to measure shipping performance.

## Handling checks

Physical sticks map to a speed-independent steering request; touch and keyboard
keep their own input response. The car owns the one speed-dependent rack limit
and actuator. The front wheel angles use the fitted car's wheelbase and offsets
(Ackermann); tire forces turn the car. Arcade chassis damping, wall avoidance
and track recovery are separate and do not write steering geometry.

Run the steering math regression from the repo root:

```sh
clang -std=c17 -Wall -Wextra -Werror games/arcline/tools/gamepad-steering-test.c -o /tmp/arcline-steering-check
/tmp/arcline-steering-check
```

`-driver <name>` replaces the player's thumb and prints race telemetry every two seconds
(position, distance, speed, wall hits, seconds spent scraping). It is the quickest check of
a handling or assist change:

- `rival`: the rival driver drives the player's car. The reference lap.
- `casual`: steers a quarter of a second late and never brakes. Should finish mid-pack on Normal.
- `handsoff`: no input at all. Should come last, with or without the assist; if it
  stops being last, the assist has started to drive.

Add `-menu.assist NO` to run any of them with the assist off.

```sh
xcrun simctl launch --console-pty booted com.corepunch.arcline -autostart YES -driver casual -laps 1
```

## Synth soundtrack

The original instruments, drum synthesis and arrangements for **Redline**, **Apex**,
**Slipstream** and the **Pit Lane** menu loop are in `tools/synth-music.cpp`.
The renderer mixes synthesized drums, detuned oscillators and FM keys with a stereo
room and kick-triggered ducking before mastering each loop.
From the repository root, render the four WAV masters and encode the in-game loops
with the C++ compiler and LAME:

```sh
music_build_dir=$(mktemp -d)
clang++ -std=c++17 -O3 tools/synth-music.cpp -o "$music_build_dir/synth-music"
"$music_build_dir/synth-music" "$music_build_dir"
for wav in "$music_build_dir"/music-*.wav; do
    name=$(basename "$wav" .wav)
    lame --silent -V 1 "$wav" "audio/$name.mp3"
done
```

## Race rewards checks

- Circuit and Street races are free to start, restart or leave; credits buy cars,
  upgrades and customization only. Circuit podiums earn listed fixed prizes.
- Street rivals rotate after each finish; winning earns the listed prize. A loss
  changes neither the garage nor the balance, including the King challenge.
- LAN awards are fixed per finishing position, independent of roster size. A DNF
  costs nothing and earns nothing. LAN races do not count toward solo wins or
  unlocks; their finish times come from the peers, not a server simulation.
- LAN protocol v3 is incompatible with v2. Update both devices before racing.
  New clients mark old rooms as needing an update; old clients may not list new
  rooms at all.
- On macOS run `sh tools/net-test.sh` for the live UDP protocol regression and
  `sh tools/authority-scenekit-probe.sh` for the offscreen authority driver probe. On a
  simulator or device, check a two-car career before and after a Street defeat,
  a Circuit retry with zero credits, and free LAN play with finishers and a DNF.

## Apple TV menu and Shop

With XcodeGen installed and `TV_SIM` set to the UDID of a booted Apple TV
Simulator, run these commands from the repository root on a fresh profile. The test opens the
installed game by bundle ID. The empty test host only supplies Xcode's UI
test target and is never part of Racing.app.

```sh
make racing-tvos-simulator
xcrun simctl install "$TV_SIM" games/arcline/build/tvos/appletvsimulator-$(uname -m)/Racing.app
(
    cd games/arcline/tools/tv-tests
    xcodegen generate
    xcodebuild test -scheme ArclineTVTests -destination "platform=tvOS Simulator,id=$TV_SIM" \
        -parallel-testing-enabled NO -only-testing:MenuTests
)
```

The tests check Settings and Credits, then verify that moving right and left
in the Shop changes the displayed car. With the starting balance, selecting
the first car or Earn credits must explain how to earn credits. Also swipe
both ways on the Siri Remote touch surface with the car row focused. Check
that the selected number, car, price and stats track each other, and that Up
returns to the toolbar. See [publishing](../../../PUBLISHING.md#arcline-on-apple-tv)
for the device checks and screenshot capture.

## Car textures

Slick, Aero and Wide Track use Harbor District wheel maps 4, 3 and 8 from
`ts_vehicle_wheels`. Each 128 px image contains the face and repeating tread.
The shared mesh uses 20 segments up close and 10 at distance. Only the rim
takes the player's wheel paint.

The chassis carries the headlight lenses and beam mounts. The front and rear
modules use the width across the fitted tires for their lateral scale. Their
accessories inherit the same scale. The check covers the nine chassis and wheel
pairs, light placement, splitter and wing bounds, duplicate faces and normals.
The three longitudinal stripe patterns repeat one row of 256 texels along the car.

Run from the repository root on macOS with Xcode and uv. The first command
verifies the checked-in assets and builds the cars headlessly. Run the second
after changing shell geometry or triangle order, then check again.

```sh
uv run --python 3.12 games/arcline/tools/car-art/bake.py --check
uv run --python 3.12 games/arcline/tools/car-art/bake.py
```

The exporter uses the native garage mesh builder. Paint and liveries retain
UV0. xatlas unwraps UV1, stored as little-endian UNORM16 pairs per vertex
and compressed with raw DEFLATE. The manifest hashes decoded coordinates.
Nine frame and wheel combinations use 256 px grayscale maps and 13 removable
parts use 128 px maps. Each part occludes itself so swapping parts leaves no
shadow from the old part. Wheels, decals and neighboring parts are excluded.
The offline bake samples 48 cosine-weighted rays out to 0.55 m per sample,
fills mip gutters and stores white for open areas. The manifest checks geometry,
UVs and image bytes together. Only the maps and UVs ship with the game.
