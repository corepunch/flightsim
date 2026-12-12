# Console

The engine is configured the way Quake 2 is: through **cvars** (named values
every module registers at init and reads at use) and **commands**, from the
command line, from `.cfg` files or from code. There are no environment
variables. `Sources/Common/Common.h` (Cvar, Cmd) is the implementation;
the game module reaches cvars through `GameImport`.

## Command line

Everything from the first `+` on is a command; each `+` starts a new one.
`+set` commands run before anything registers a cvar; the rest run once the
game has booted (or, for a dedicated server, once it is listening).

```sh
build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier +set sv_cheats 1 +set g_god 1 +map 3
build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier +connect 192.168.1.20
build/KestrelFrontier.app/Contents/MacOS/KestrelFrontier --dedicated 4 +set net_port 27911
xcrun simctl launch booted com.igor.spacefight +set in_touchOnly 1 +map 1
```

`--dedicated [mission]` and `--record-fx <effect> <out.mp4> [seconds]` are
process modes and stay as flags.

## Commands

| Command | What it does |
|---|---|
| `set <cvar> <value>` | Sets a cvar, creating it if nothing has registered it yet |
| `reset <cvar>` | Back to its default |
| `exec <file.cfg>` | Runs the commands in a file (absolute path, working directory, or app resources) |
| `echo <text>` | Prints |
| `cvarlist`, `cmdlist` | Lists every cvar / command with its help |
| `wait` | Defers the rest of the buffer to the next frame |
| `sleep <seconds>` | Defers the rest of the buffer |
| `map <n or level>` | Flies campaign mission n (1-based) or the mission flying that level (`02-cargo-run`); on a dedicated server, runs it |
| `briefing <n> [page]` | Opens that mission's briefing, optionally on a page |
| `secondary` | Fires the secondary weapon during flight |
| `connect <host[:port]>` | Joins that server |
| `disconnect` | Leaves the server or mission |
| `lan_browse` | Opens Multiplayer discovery |
| `lan_host` | Hosts a lobby using the saved match settings |
| `lan_start` | Starts the hosted match after another pilot joins |
| `screenshot <file.png>` | Saves the next frame |
| `rate` | Asks the system for the App Store rating sheet; a development build always shows it, TestFlight never does |
| `r_stats [reset]` | Prints app/Metal/texture memory and host/render callback timing; `reset` starts a new timing window |
| `quit` | Exits |

A line that names a cvar prints it, or sets it when followed by a value.

## Cvars

Flags: **archive** persists in the user's defaults, **cheat** needs
`sv_cheats 1`, **noset** can only be set from the command line.

| Cvar | Default | Flags | Meaning |
|---|---|---|---|
| `sv_cheats` | 0 | | Allows cheat cvars to change |
| `fs_game` | the app's default game | noset | Game to run: a folder in `Games/` (its module and packages are linked into the app) |
| `net_port` | 27910 | noset | UDP port the local server listens on; 0 turns hosting off |
| `net_stats` | 0 | | Logs bandwidth and prediction error every 5 s |
| `net_loss` | 0 | | Loopback: fraction of packets dropped |
| `net_latency` | 0 | | Loopback: simulated round trip, ms |
| `cl_predict` | 1 | | Predicts the player's ship between snapshots |
| `cl_dynamicCamera` | 1 | archive | Chase camera looks into turns and leans with the ship; 0 keeps it fixed behind (Flight controls: Dynamic camera) |
| `cl_autoStart` | 0 | | Skips the loading card's start prompt, for scripted runs |
| `r_pixelRatio` | 2 | archive | iOS: 3D pixels per view point, capped at the display's native scale; 0 uses native. HUD and text stay native |
| `r_hudPixelRatio` | 2 | archive | iOS: HUD and menu pixels per view point, capped at the display's native scale; 0 uses native. On a 3x phone, 2 saves about 30 MiB of frame buffers at the cost of slightly softer HUD text |
| `r_textureSize` | 512 | archive | Maximum edge of a 3D texture, in pixels (128–4096); 0 uses the source size. Textures live on the GPU only. Restart after changing |
| `r_shadowSize` | 512 iOS, 1024 macOS | archive | Sun shadow map edge in pixels (256–2048), 4 bytes a pixel; restart after changing |
| `r_terrainGrid` | 96 iOS, 128 macOS | archive | Cells per edge of each procedural terrain ring, a multiple of 4 from 16 to 252; applies on the next level |
| `r_terrainTrees` | 64 iOS, 96 macOS | archive | Tree slots per edge of the near procedural tree ring (5 m apart, ray-cast trees), up to 256; the three far rings (5, 10 and 20 m apart, one triangle a tree) have twice as many; 0 draws none; applies on the next level |
| `r_terrainFixed` | 0 | — | Use fixed ground maps and cutout tree cards for the terrain comparison; applies on the next level |
| `r_post` | 1 | archive | Post-processes the frame through the SceneKit technique in `Post.metal`. In space: a half-float scene whose sun, stars, engines, bolts and fire bloom, mapped to the display. On terrain: bloom from the bright sky and a colour filter. 0 draws straight to the screen; applies on the next level |
| `r_bloom` | 0.3 | archive | Bloom intensity in terrain levels, the share of blurred sky light added back; 0 draws none; applies on the next level |
| `r_vignette` | 0.3 | archive | Darkening of the frame's corners in terrain levels, 0 to 1; applies on the next level |
| `r_spaceBloom` | 0.8 | archive | Bloom intensity in space, the share of blurred light above white added back; 0 draws none; applies on the next level |
| `r_terrainMap` | 512 iOS, 1024 macOS | archive | Texels per edge of each procedural ground map level, a power of two from 256 to 2048, 8 bytes a texel; the finest level is a metre per texel, each further level doubles that until the coarsest reaches the horizon (1024 is 7 levels, 56 MiB); applies on the next level |
| `s_radioVolume` | 0.32 | archive | Background radio voice volume (0–1); 0 silences voices. Music keeps its normal volume |
| `cl_testInput` | 0 | cheat | A pilot who weaves and fires, for testing prediction |
| `cl_testFire` | 0 | cheat | Holds the trigger |
| `cl_testHat` | -1 | cheat | Hold a free-look direction, 0 through 7 clockwise from up. -1 leaves pilot input alone. |
| `in_throttle` | 0 | | Throttle at launch |
| `in_expert` | 0 | archive | Horizontal mouse, trackball, joystick, controller or touch stick rolls (1) instead of yawing (0) |
| `in_sensitivityX` | 1 | archive | Horizontal flight sensitivity, clamped to 0.25–2 |
| `in_sensitivityY` | 1 | archive | Vertical flight sensitivity, clamped to 0.25–2 |
| `in_invertPitch` | 0 | archive | Invert Y axis in flight, including gamepad sticks and D-pad. I toggles it on Mac. Keyboard arrows keep their direction. |
| `in_touchOnly` | 0 | | iOS: ignores physical game controllers, so the on-screen controller shows |
| `in_directionalPad` | 0 | archive | tvOS: use the D-pad flight layout even when the controller reports an extended gamepad |
| `ui_timescale` | 1 | | Front-end motion runs this many times slower |
| `ui_reduceMotion` | | | Reduce front-end motion: 0 off, 1 on, empty follows the system setting |
| `ui_motion` | | | Front-end motion style: full, fade or none; empty follows the game's UI theme |
| `ui_unlockAll` | 0 | cheat | Every mission is open |
| `g_autoTargetCone` | 8 | | Automatic enemy acquisition radius around the crosshair in degrees, clamped to 0–45; manual enemy locks stay selected |
| `g_aimAssist` | 1 | archive | Scales the aim-assist cone of players' guns (ship `gun.assist`, degrees); 0 turns it off |
| `g_god` | 0 | cheat | Players take no damage |
| `g_autopilot` | 0 | cheat | The AI flies the first player's ship |
| `name` | generated on mobile, account name on Mac | archive | Pilot callsign shown in LAN games |
| `g_lanArena` | first dogfight arena | archive | LAN arena level name |
| `g_lanShip` | arena default | archive | Ship definition shared by all pilots |
| `g_lanMaxPilots` | 0 | archive | Capacity (2–8); 0 uses 8 |
| `g_lanFragLimit` | 0 | archive | Kills to win (1–100); 0 uses arena rules |
| `g_lanMatchSeconds` | 0 | archive | Duration (60–3600 seconds); 0 uses arena rules |
| `g_lanRespawnSeconds` | 0 | archive | Respawn delay (1–15 seconds); 0 uses arena rules |
| `g_warp` | | cheat | Entity id to spawn the first player next to |
| `g_warpDistance` | 2.2 | cheat | `g_warp` distance, in radii |
| `g_testShip` | -1 | cheat | Solo test flight with a Hangar ship ID, without changing the wallet. Scripted ship assignments take precedence. |

## Scripts

A `.cfg` is one command per line (`;` also separates, `//` comments). With
`wait` and `sleep` it can drive a test:

```
set cl_testInput 1
map 1
sleep 8
screenshot ~/Desktop/mission1.png
sleep 2
quit
```

Run it with `+set sv_cheats 1 +exec drive.cfg`.


## Offline Mac gameplay capture

Run the Mac executable with `--render-play width height first count` before
the usual console arguments. It sends BGRA pixels at 30 fps to stdout, starting
at the zero-based frame after loading. Both offsets and lengths are limited
to 1,800 frames. Use `+set net_port 0 +set cl_autoStart 1` for a local take,
then `+map 1`, `+briefing 1` or `+arena` for the solo dogfight arena.
The offline host does not record campaign results.

For repeatable steering, set `+set sv_cheats 1 +set cl_replay path`.
Use one whitespace-separated row per 60 Hz simulation tick, including the
lead-in. Each row gives pitch, yaw, roll, throttle, boost, fire and secondary.
Axes range from −1 to 1, throttle from 0 to 1, and buttons are 0 or 1.
