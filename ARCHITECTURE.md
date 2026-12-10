# Architecture

Kestrel Frontier is a space flight game for macOS, iOS and tvOS, and the engine under it is
meant to carry a family of flight games: each game is a data folder plus, optionally,
its own gameplay module. The engine is Objective-C on SceneKit and SpriteKit, laid
out after Quake 2: a server that runs the game module, a client that predicts and
draws, a renderer behind a narrow facade, and a console of cvars and commands.

This file is the map. Each module's header (`Sources/<Module>/<Module>.h`) is the
reference for what is inside it.

## Layers

```
            ┌──────────────── App (Host, GameView) ────────────────┐
            │  boots everything, runs the frame, owns the threads  │
            └──────┬──────────────┬───────────────┬────────────────┘
                   │              │               │
          UI (front end)     Client ──────► Refresh (facade) ◄── Render (SceneKit)
          Story, Progress       │               HUD, CockpitFrame
                   │            │ snapshots, commands
                   │            ▼
                   │     Net (channel, msgs, transports: loopback / UDP / GameKit)
                   │            │
                   │            ▼
                   │         Server ──► GameAPI (plain C) ──► game module
                   │            │                              Games/<name>/Game
                   │       Collision                           + Mission runtime
                   │
     Common (cvars, commands, strings, geometry)    Input    Audio
     Shared (file system, protocol, definitions, levels, flight model)  ← everything
```

Arrows point from user to provider. Shared is linked by every image; nothing in
Shared depends on anything above it.

## Modules

`Sources/` holds one folder per module and one header per folder. Shared code
for the engine's Objective-C files is pulled in by `Sources/Prefix.h` (SDK
headers only).

| Folder | What it is |
|---|---|
| `Shared/` | Everything the engine and a game module agree on: the file system search path (`FSURL`, `FSJSON`), the wire protocol (`EntityState`, `PlayerState`, `UserCmd`, events, configstrings), the deterministic flight model (`ShipMove.c`), ship/capital/projectile definitions, levels (`LevelDef`), JSON readers and the `GameAPI` boundary. Plain C structs and functions only. |
| `Common/` | Engine services: `Cvar` and `Cmd` (the console), localisation (`L10n`), and the CGPoint/CGRect geometry helpers. |
| `App/` | `Host`, the application loop and state machine (menus, loading, mission); the platform views; Game Center matchmaking and its GameKit datagram transport; `main`. |
| `Server/` | Hosts the game module through `GameImport`/`GameExport`, ticks it at `TICK_RATE` (30 Hz) and sends delta-compressed snapshots. `GameLoader` picks the game (`fs_game`) and finds its module. |
| `Client/` | `Client`: connection, snapshots, interpolation, prediction of the player's ship. `ClientView`: turns a frame into renderer calls and fills the HUD. Never imports SceneKit. |
| `Net/` | `NetChannel` (sequencing, reliable fragments), `NetMsg` (bit-level codec), `NetProtocol` (deltas), transports (in-process loopback, UDP), LAN discovery. |
| `Refresh/` | The renderer as the client sees it, after Quake 2's `refexport_t`: register models while loading, then describe each frame (entities, player, camera, effects). Also the HUD and `CockpitFrame`. No renderer types cross it. |
| `World/` | SceneKit scenery attachment, Quake II and III BSP drawing, and Quake III brush collision. |
| `Render/` | `SceneKitRefresh`, the only Refresh backend, and what it draws with: ship and capital views, hull styles, exhaust, effects, cockpit, flight instruments, sky, the FX recorder. |
| `Collision/` | `ModelInfo`: capital models' parts and subsystems for server traces and renderer dressing; baked-scene loading. |
| `Mission/` | The mission runtime (objectives, scripted events, scheduled arrivals and departures, win/lose rules) that runs a `LevelDef` against a `MissionWorld` the game supplies. Linked into game modules, not the engine binary. |
| `Shop/` | The campaign wallet and purchase transactions. A local save commits credits, ownership and equipped items together. The checkout rules in `Shared/ShopCore` also serve Arcline's dealer, garage and tuning. |
| `Story/` | Campaign content and the local progress record. Progress merges unlocks and best results by level name. `App/CloudSaves.m` syncs that record through GameKit, and `App/GameCenter.m` reports the Pilot Score and the campaign's achievements from it. |
| `UI/` | SpriteKit screens: `FrontEnd` (which screen shows), main menu, mission list/briefing/debrief (`Briefing`), loading card, pause menu, server browser, `ScreenHost` (transitions), theme, skin and motion. Every screen is a tree in `Resources/UI/screens/<name>.json`, written in the layout language of `Shared/ScreenTree/ScreenTree.h` (see [Screens](#screens)): `UIScreenView` draws its toolbar, grids, lists, menus and reports, and a scene only binds values, takes actions as the delegate and fills the frames of `View` nodes. Controls are drawn by `UISkin` (`UISkinButton`, `UISkinCard`, `UISkinPill`) in the theme's style and accent. A screen's content is a model from `Common/ScreenModels.m` (`MenuModel`, `ListModel`, `ReportModel`), built by a function from plain facts and covered by the unit checks; a view draws it (`UIReportView` for debrief, campaign end and match results, `UIListView` for the server browser and lobby, `UIMissionRows` and `UIMonitorHeader` for mission select and the briefing monitor). `--preview-ui [debrief\|failed\|end\|match\|pause\|online\|menu\|browser\|lobby\|setup\|missions\|briefing\|hangar] [width height] [file.png]` opens a screen on sample data, or saves it to a PNG. Flight controls on touch screens, pause included, are the system `GCVirtualController` (see `Input/`). |
| `Input/` | Keyboard, mouse, controllers and the iOS virtual controller into `InputAction` and a `ControlState`; pointer events for screens (`ScreenInput`). Apple TV accepts extended and D-pad gamepads. |
| `Audio/` | `GameAudio`: music, engine sound, effects, on a private queue. |

`Games/<name>/Game/` is a game module (see [Games/README.md](Games/README.md) for the
whole game folder). `Tools/` holds build helpers, validators and the check suites.

`UIHorizontalStack` composes horizontal rows using measured child bounds, centred
vertically by default. It owns multiline label wrapping and accepts stable layout
bounds for changing content such as progress bars. Callers supply content and row
placement rather than correcting individual text baselines or icon offsets.

`UIVerticalStack` lays out rows from the top left. `UIDataList` combines it with
an array of items and a row template that configures reusable nodes. Objective
lists use both stacks. On macOS, run the bundled executable with `--preview-ui`
to inspect the production checklist and score controls in a resizable window.

## World renderers

A SceneKit host owns a `WorldScene`. Assigning its `renderer` on the render thread
detaches the outgoing scenery and attaches the incoming provider's root. The
host keeps its camera, gameplay actors and collision. Providers can update for
the camera or submit a GPU bake. Flight's `FlightEnvironment` prepares scenery
from the typed level definition on the load queue and supplies presentation
settings for fog, sky, lighting and colour grading. `SceneKitRefresh` attaches
the result when registration ends. Arcline links `WorldScene` and uses
`RaceTrackWorld` for the road and city. The race scene builds collision from
the same `TrackPath`.

`BSPWorld` reads the static world model in Quake III IBSP v46 and Quake II
IBSP v38. The game resolves
material names and supplies map scale. The loader batches geometry by
material, lightmap page and spatial cell. It uses BSP leaves and cluster PVS
to filter batches, then SceneKit tests their bounds against the camera
frustum. A camera outside valid visibility leaves uses the full scene.
A flight level can select `"environment": {"bsp": "Maps/depot"}` and put its
materials under `textures/` or `Textures/`. For a Quake III shader named
`textures/industrial/zinc`, the generic resolver first looks for
`textures/industrial/zinc.jpg`, `.png`, or `.tga`. This entry uses 32 map units per metre.

Quake III supplies indexed surfaces, quadratic patch control grids,
per-vertex colors, and embedded 128 × 128 RGB lightmap pages. The loader
tessellates the patch grids and interpolates the diffuse and lightmap UVs.
The map compiler in `Tools/BSP/` exports an editable Radiant map from convex
solids and control grids, then runs q3map2 for BSP, visibility and lighting.
Quake II face charts and the BSPX material and JPEG extensions remain
supported for existing levels.

`BSPQuake3Collision` reads world brushes from the same IBSP v46 file and uses
BSP nodes and leaf brush lists to narrow point and swept-box queries. The
world renderer and collision reader can be used independently. Signal Breach
loads both from the same BSP data and enables deployment once both are ready.
It uses the compiled solid brushes for cover and player-clip brushes for hazards
such as the canals. The game supplies its movement, combat and dynamic actors.

## The game module boundary

The engine and a game meet at `GetGameAPI` (`Sources/Shared/Shared.h`, "GameAPI"):
the engine passes a table of services (`GameImport`: configstrings, model and string
indices, collision traces, events, commands, cvars, printing) and gets back the
game's entry points (`GameExport`: spawn a level, run one tick, client connect/
begin/think/disconnect, and the entity and player states to send). Only plain C crosses it, versioned by
`GAME_API_VERSION`.

- Every module is linked statically into the app and registers its entry point
  by game name in `EngineRegistry` (`<Game>Register`); `GameLoader` looks the
  game up there, falling back to its base's module. The Mac app links every
  game's module. The iOS and tvOS apps link the module for the game they ship.
- Packages (`Packages/`, see [Packages/README.md](Packages/README.md)) add a
  kind of play. A game lists them in `game.json` "packages"; the build resolves
  their dependencies and generates `EngineRegisterPackages`, which registers
  each package, then each game module, before the engine starts.
- Module code (a game's `Game/`, a package's `Game/` and the mission runtime
  in `Sources/Mission`) compiles with Foundation-only flags, so server code
  cannot reach rendering; the module supplies the world to the mission runtime
  through the `MissionWorld`/`MissionUnit` protocols.
- A game with no `Game/` folder runs its base game's module (`game.json` "base").

## Data and contracts

Game content is JSON in the game folder, found through the search path: the
game's folder, then its base's, then the engine's `Resources/`. A game ships only
what it adds or overrides. `Tools/bundle-resources.sh` copies and bakes it into the
app. Capital models bake from `.obj` into compressed `.meshpack` files with
exact positions and UVs, quantized normals and tangents, implicit triangle
indices, and named parts. Collision builds a bounding-volume hierarchy from the
same triangles the renderer draws, so the server can trace without a renderer.
Other models bake into `.scn`.

Data is read once, in one place, into typed contracts; code never passes JSON
dictionaries around:

| Data | Contract | Where |
|---|---|---|
| `Data/Ships/*.json` | `ShipDef` | Shared |
| `Data/Capitals/*.json` | `CapitalDef` | Shared |
| `Data/Projectiles/*.json` | `ProjectileDef` | Shared |
| `Data/Pickups/*.json` | `PickupDef` (collected with `PickupApply`) | Shared |
| `Levels/*.json` | `LevelDef` (+ nav, entity, wave, field, objective, pickup, rules structs) | Shared |
| `Data/Styles/*.json` | `MaterialSpec` | Render/CapitalView.m |
| `Data/rules.json` | `GameRules` | the game module |
| `Data/shop.json` | `ShopCatalog` and `ShopItem`, with prices, availability and game-defined parameters | Shared |
| `UI/Hangar/catalog-atlas.png` | Thumbnail atlas for ships and equipment | UI |
| `Campaign/campaign.json` | `CampaignMission`, `MissionBriefing`, `MissionDebrief`, `StoryDefaults`, `CampaignAchievement` | Story |
| `Audio/Radio/catalog.json` | `RadioLine` (caption key, reference text, recording without a spoken callsign) | Audio |
| `Story/characters.json`, `Story/rooms.json` | `StoryCharacter`, `StoryRoom` | Story |

Shared contracts are C structs (with ARC-managed object fields), cached for the
process. Engine-only contracts may be immutable classes. Parsers use the
`JSONString`/`JSONFloat`/`JSONStrings`/`JSONVec3` readers in `Shared.h`, so a value
of the wrong type reads as missing and each default is stated once; shape problems
are collected (`LevelDef.problems`) and reported.

Two things stay as JSON on purpose:

- **Scripted events** and **objective-specific fields** are an open vocabulary:
  triggers, actions and objective types are registered by name (the engine
  registers the built-ins; a game may add its own). `MissionRunner`'s
  `problemsWithLevel:` validates them against the registry.
- **Screen trees** (`Resources/UI/screens/*.json`, and `Games/Racing/Resources/UI/screens/*.json`
  for Arcline) are the layout of every screen, in the closed language described
  under [Screens](#screens). A game overrides a tree by shipping a file of the
  same name.

## Screens

One layout language serves every game, the flight games in SpriteKit and Arcline
in UIKit. `Sources/Shared/ScreenTree/ScreenTree.h` is the whole contract, in C so
that both can share it:

- **The vocabulary.** `Screen`, `Toolbar`, `Button`, `Readout`, `Grid`,
  `UniformGrid`, `List`, `Menu`, `Report` and `View`, with the attributes each
  may carry. A file that names anything else is rejected, so a screen has no
  way to position, size or colour a control.
- **The measurements.** Toolbar height, type sizes, gaps and the readable
  column are constants there, the same in every game.
- **The solver.** `ScreenTreeSolve` turns a tree, a screen size and a safe area
  into a frame for every node: the back button leads the toolbar, the others
  sit at its trailing end with the primary action in the corner, and labels
  give way in a fixed order when the bar runs out of room.

```json
{ "type": "Screen", "children": [
    { "type": "Toolbar", "title": "hangar.title", "children": [
        { "type": "Button", "action": "back", "title": "browser.back", "icon": "back", "role": "back" },
        { "type": "Readout", "dataSource": "credits" },
        { "type": "Button", "action": "next", "title": "$next", "icon": "next", "role": "primary", "visible": "$continues" } ] },
    { "type": "UniformGrid", "id": "showroom", "columns": 2, "children": [
        { "type": "View", "id": "preview" }, { "type": "View", "id": "details" } ] } ] }
```

A screen's code binds its tree and nothing more: values for `"$name"` texts and
flags and for data sources (a `ListModel` for a `List`, `MenuChoice`s for a
`Menu`, a `ReportModel` for a `Report`), a delegate that receives each button's
`action`, and content for the frames of its `View` nodes. `ScreenTree` and
`ScreenTreeLayout` (`Common/ScreenTree.m`) load and solve a tree without drawing,
so the unit checks load every game's files and pin the solver's geometry.
`UIScreenView` draws the result for the flight games and `ScreenTreeView`
(`Games/Racing/Sources/Racing/UI/ScreenTree.m`) for Arcline.

The Hangar binds its tree's view to a `HangarShelf`. Its data source supplies
a `HangarShelfModel` snapshot with ordered categories and card items built
from the catalog and wallet. The card template draws the snapshot's artwork,
readouts and notes. The shelf reports selections by catalog ID or category,
and the scene applies the selection and handles purchases. See the [shop artwork guide](Tools/SHOP-ART.md)
for producing and checking the thumbnail atlas.

How the controls look is the skin's: `"style"` (`ScreenSkinStyle`: `neon`, lit
and glowing, or `heritage`, flat and painted) and the `accent` colour in a
game's `UI/theme.json` (`UI/skin.json` in Arcline). The filled button, the
tinted outline, the card and the readout pill are drawn in one place per
renderer from those two values. [UI-REFERENCES.md](UI-REFERENCES.md) lists the
published guidance the measurements follow.

## A frame

The host runs one loop for menus and missions:

1. Platform views push input; the host drains the pointer queue and reads
   `Input` into a `ControlState`.
2. In a mission, the local `Server` advances whole ticks: it reads client
   commands (the local client over loopback, others over UDP or GameKit), runs the game
   module's tick (`runFrame`, which also advances the mission runtime), and
   queues a snapshot per client.
3. The `Client` reads packets, keeps a short history of frames, interpolates
   the others and predicts its own ship by replaying unacknowledged commands
   through the same `ShipMove.c` the server runs.
4. `ClientView` describes the frame to `Refresh`: entities, the player's ship,
   bolts and effects, the chase camera, then the HUD
   (`CockpitFrame`).
5. In menus, `FrontEnd` and `ScreenHost` drive SpriteKit scenes over the 3D view.

Threads: on macOS the render thread runs the frame. Loading a mission (building
the world, registering and uploading models) runs on a background load queue
while nothing is drawn; the hand-off points are marked in `Client.h` and
`Refresh.h`. Audio runs on its own queue.

The space sky uses a small vertex-coloured mesh for the nebula and galaxy.
Their procedural colours are calculated once during loading; shader point
sprites draw the stars, and a fragment shader draws the planet. The sky shader draws
the sun’s disc and corona behind the ships.
There are no sky textures or cubemap convolution passes. SceneKit's own HDR camera
and camera bloom stay off on every platform: measured on an M1 at 3200x1800 they cost
2.4 ms of GPU time a frame and 84 MiB of Metal memory
([POST-REFERENCES.md](POST-REFERENCES.md)). The sky applies its own tone curve and
edge falloff to retain the darker space palette.

The frame goes through a post-process technique (`PostProcess`,
`Resources/Shaders/Post.metal`): the scene pass renders into a texture, its light
above a knee is blurred at a quarter and a sixteenth of the drawable, and the final
quad pass adds the two back. In space the scene texture is half-float and holds
scene-linear light: the sun's disc, the bright stars, engine cores, bolts and fire are
written several times brighter than white, bloom in proportion, and the final pass
rolls the sum off into the display range, leaving everything below its shoulder (lit
hulls, the nebula) as it would look drawn straight to the screen. A light that goes
behind a hull stops blooming because the bloom is made from the frame; nothing reads
the depth buffer back. On terrain levels the scene stays display-ready and the final
pass also grades the frame (lifted blacks, eased saturation,
warm highlights, a vignette, a trace of colour fringing), after Ace Combat's look
([POST-REFERENCES.md](POST-REFERENCES.md)). The terrain and tree shaders still tone
map their own output, so the grade works on a display-ready frame. With a
technique set SceneKit stops calling `willRenderScene:`, so the host bakes the
terrain maps from `updateAtTime:`. Standing trees have three
levels of detail: one triangle each on the far rings, a pyramid on the near ring,
and within about 75 crown radii a ray cast inside that pyramid (a spire of cone
tiers or a crown on a trunk) that writes its own depth.

On iOS, a transparent `SKView` above the SceneKit view owns the overlay. Its
main-thread frame callback runs the host before SpriteKit updates and draws;
UIKit touch and focus handling use that same thread. SceneKit draws the 3D scene
on its own queue, with `SCNTransaction` locking around host updates. Do not attach
the iOS overlay to SceneKit: its SpriteKit draw pass does not serialize node
mutations with those main-thread updates.

Effects in the iOS overlay must emit premultiplied colour with matching coverage
for the system compositor. Zero-alpha additive emission works in SceneKit's
desktop overlay but can disappear from the separate transparent iOS view.

## Networking

Client and server always talk through `NetChannel`, even for single player
(in-process loopback), so the online and local paths use the same protocol. The protocol is
versioned (`PROTOCOL_VERSION`); clients check the game data identity (`CS_GAME`,
a hash of the ship definitions) before entering. [Tools/NETWORK.md](Tools/NETWORK.md)
describes LAN configuration and manual device testing.

Campaign flights are private. The LAN front end explicitly opens a listen
server, advertises `_kestrel._udp` through Bonjour, shows connected pilots and
lets the host start a dogfight. The game module's typed `LevelRules` select
deathmatch scoring, opposing player teams, respawns and match limits; `CS_MODE`
keeps these results separate from campaign progress. UDP gameplay is unicast.

Game Center matches Kestrel Frontier pilots through the native GameKit
matchmaker. One pilot runs the same listen server in a private two-player
dogfight. GameKit carries the existing client and server datagrams and the
arena supplies the rules. Game Center sessions accept the matched opponent
through GameKit and do not advertise through Bonjour.

## Console

Configuration is cvars and commands, Quake 2 style: from the command line
(`+set name value`, `+map 3`), `.cfg` files or code. There are no environment
variables. [CONSOLE.md](CONSOLE.md) lists the commands and cvars.

## Building

Make builds and packages the apps with the installed Apple SDK tools:

- `make macos`: macOS flight app at `build/KestrelFrontier.app`, with every
  flight game's packages and module linked in. Set `GAME=<name>` for another
  default flight pack.
- `make ios-simulator` or `make ios-device`: local iOS test builds.
- `make racing-simulator` or `make racing-ios`: separate Arcline test builds.
- `make iphone`, `make ipad`, `make racing-iphone` and `make racing-ipad`:
  explicit installation to a paired device, not store distribution.
- `make archive-ios`, `make archive-macos` and `make racing-archive`: signed App
  Store packages under `build/Archives/` (`Tools/archive.sh`); the Mac app is
  for Apple silicon only. Nothing is uploaded.

The native flight Makefile and `Tools/iOS.mk` compile FlightSim. `build.sh`
is the flight bundle helper. `Games/Racing/Makefile` compiles and packages
the Arcline app directly. See [Tools/IOS.md](Tools/IOS.md) for device commands
and [PUBLISHING.md](PUBLISHING.md) for the test and distribution boundary.

## Checks

`./Tools/run-unit-checks.sh` compiles and runs the headless unit tests, string
contracts and story-continuity unit tests within a hard 10-second total budget.
CI compiles the native flight targets, then runs only that test command. Local
bundling, rendering, device connection checks and visual inspection are manual
development work, not additional automated test jobs.
