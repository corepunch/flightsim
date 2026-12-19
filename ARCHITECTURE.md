# FlightSim engine architecture

FlightSim is the shared application host and game engine for macOS, iOS and
tvOS. A game can run through the flight client and server or supply a native
local mode. Both paths use the same platform views, input system and SceneKit
backend. The game decides what a tick means and which objects to draw.

| Product | Entry point | Who advances the game? | World presentation |
| --- | --- | --- | --- |
| Kestrel Frontier and the other flight games | [GameLoader](Sources/Server/GameLoader.m) resolves a registered game API | The server ticks at 30 Hz. The client predicts and interpolates. | [FlightEnvironment](Sources/Render/FlightEnvironment.m) and the flight sky in SceneKitRefresh |
| [Harbor District](Games/harbor-district/ARCHITECTURE.md) | [HarborMode](Games/harbor-district/Native/HarborMode.m) implements `LocalGameMode` | HarborSession steps its Swift world at 60 Hz. | CityScenery supplies static geometry. CityRenderer presents actors and controls the camera. |
| [Signal Breach](Games/signal-breach/ARCHITECTURE.md) | [BreachMode registration](Games/signal-breach/Game/SignalBreachRegister.m) | The local mode runs its own simulation. | BSPWorld supplies the map. The game owns dynamic actors. |
| Arcline | [Separate application target](Games/arcline/Makefile) | The racing app runs its own loop. | RaceTrackWorld uses the shared WorldScene contract. |

Arcline links selected engine code directly, including WorldScene, PacketCore,
ShopCore and ScreenTree. It has its own application host. The [Makefile](Makefile)
selects FlightSim subsystems from the resolved packages. Local games share
the frame loop, input and renderer without linking the flight client,
server, mission runner or campaign screens.

## Where to start

| Looking for | Owner and entry point |
| --- | --- |
| Game selection and startup | [EngineHostClass](Tools/packages.py) selects [LocalHost](Sources/App/Host.m) or the linked [CampaignHost](Sources/App/CampaignHost.m). |
| Kestrel Frontier Free Flight and practice routes | [Kestrel Frontier](Games/kestrel-frontier/ARCHITECTURE.md) describes the beacon patrol and convoy practice flights. |
| Crosswind 1944 campaign, Free Flight and 2K terrain | [Crosswind 1944](Games/crosswind-1944/ARCHITECTURE.md) describes the sorties, terrain sectors and asset generators. |
| Signal Breach auto-aim, target swap and controls | [Signal Breach targeting and input](Games/signal-breach/ARCHITECTURE.md#targeting-and-input) connects the rules, native input and animated reticle. |
| Harbor District gameplay, camera and HUD | [Harbor's map](Games/harbor-district/ARCHITECTURE.md#where-to-make-a-change) connects `HarborMode`, `HarborSession`, `World` and the renderer. |
| Harbor District tools | [Authoring tools](Games/harbor-district/ARCHITECTURE.md#authoring-tools) lists the scripts and checks for each kind of content. |
| Buildings plugin | [Buildings](Plugins/Buildings/README.md) owns [LCBuildingGenerator.generate](Plugins/Buildings/src/LCBuildingGenerator.swift) for both the standalone viewer and Harbor District, plus the flight footprint adapter and [building textures](Plugins/Buildings/README.md#textures). [Buildings.mk](Plugins/Buildings/Buildings.mk) builds the native library and selects its Swift survey sources. |
| Harbor District building generation | [Building generation](Games/harbor-district/ARCHITECTURE.md#building-generation) lists the entry points for façades, windows, entrances, shops, awnings, hotels and parking. |
| Harbor District building types | [Building uses](Games/harbor-district/BUILDING_TYPES.md) connects authored lots and façades. |
| GTA III / Liberty City and San Andreas reference maps | [Local viewer](Tools/SanAndreasViewer/README.md) covers PC disc extraction, free flight and wireframe. [Model inspector](Tools/SanAndreasViewer/README.md#inspect-a-model) shows textures, triangle counts and UV layouts. |
| Harbor District terrain, roads and elevated rail | [District plan](Games/harbor-district/STREETS.md) and [city generation](Games/harbor-district/ARCHITECTURE.md#city-data-and-rendering) describe Port Fortune and the shared metre grid. |
| Harbor static ambient occlusion (AO), sky visibility, colour correction, color grading, post-processing and fog | [City camera and lighting](Games/harbor-district/ARCHITECTURE.md#city-camera-and-lighting). Gameplay and photos use the same unfiltered camera. |
| Flight bloom, exposure and colour grading | [SceneKitRefresh.applyPost](Sources/Render/SceneKitRefresh.m) selects the [passes](Sources/Render/Post.m) and [Metal shader](Resources/Shaders/Post.metal). See [flight rendering](#frame-scheduling-and-flight-rendering). |
| Menus and screen layout | [Screens](#screens) covers JSON trees, data bindings and the two renderers. |
| Compile, package, test or preview | [Building](#building) lists outputs and build rules. [Checks](#checks) explains which code each suite exercises. |

## Startup and ownership

1. The build resolves packages and game registrations with
   [Tools/packages.py](Tools/packages.py). The platform entry point calls
   `EngineRegisterPackages` to populate [EngineRegistry](Sources/Shared/EngineRegistry.m).
2. [FSGame](Sources/Shared/FileSystem.m) resolves the active bundled game.
   The bundle's `FSDefaultGame` selects the initial game when available.
3. The generated `EngineHostClass` returns [LocalHost](Sources/App/Host.m)
   for a registered local mode. The `campaign` package supplies
   [CampaignHost](Sources/App/CampaignHost.m) for flight games. Both share
   `Host`'s clock, platform callbacks and offscreen playback. A local build
   has no reference to the campaign class.

The engine owns platform lifecycle, device polling, the view, scene and
render callbacks. Game-specific input meanings, actor behavior, mission
rules and art belong under `Games/<name>/`. Reusable gameplay features that
multiple flight games select belong in [Plugins](Plugins/README.md).
The module headers under `Sources/` define the interfaces.

## Layers

```text
App / Host · GameView · Input
  ├─ LocalGameMode ── game session ── local simulation
  │                     ├─ actor views and camera ── SceneKitRefresh
  │                     └─ SpriteKit overlay
  └─ Flight front end ── Client ── Refresh ── SceneKitRefresh
                           │
                          Net
                           │
                         Server ── GameImport / GameExport ── game module

SceneKitRefresh ── WorldScene ── active WorldRenderer
Shared · Common · game data and asset lookup
```

## Modules

`Sources/` holds one folder per module and one header per folder. Shared code
for the engine's Objective-C files is pulled in by `Sources/Prefix.h` (SDK
headers only).

| Folder | What it is |
|---|---|
| `Shared/` | Everything the engine and a game module agree on: the file system search path (`FSURL`, `FSJSON`), the wire protocol (`EntityState`, `PlayerState`, `UserCmd`, events, configstrings), the deterministic flight model (`ShipMove.c`), ship/capital/projectile definitions, levels (`LevelDef`), JSON readers and the `GameAPI` boundary. The versioned game API uses C values and functions. Foundation clients also use typed Objective-C contracts. |
| `Common/` | Engine services: `Cvar` and `Cmd` (the console), localisation (`L10n`), and the CGPoint/CGRect geometry helpers. |
| `App/` | `Host` drives the frame loop and platform views. `CampaignHost` owns menus, loading, missions and Game Center. [CampaignLaunch](Sources/App/CampaignLaunch.m) handles the dedicated server and UI preview on macOS. |
| `Server/` | Hosts the game module through `GameImport`/`GameExport`, ticks it at `TICK_RATE` (30 Hz) and sends delta-compressed snapshots. `GameLoader` picks the game (`fs_game`) and finds its module. |
| `Client/` | `Client`: connection, snapshots, interpolation, prediction of the player's ship. `ClientView`: turns a frame into renderer calls and fills the HUD. Never imports SceneKit. |
| `Net/` | `NetChannel` (sequencing, reliable fragments), `NetMsg` (bit-level codec), `NetProtocol` (deltas), transports (in-process loopback, UDP), LAN discovery. |
| `Refresh/` | The renderer as the client sees it, after Quake 2's `refexport_t`: register models while loading, then describe each frame (entities, player, camera, effects). Also the HUD and `CockpitFrame`. No renderer types cross it. |
| `World/` | SceneKit scenery attachment, the shared `WorldRenderer` interface and `WorldScene` host. |
| `Render/` | `SceneKitRefresh`, the only Refresh backend, and what it draws with: ship views, exhaust, effects, cockpit, flight instruments and the FX recorder. The [shared hull palette](Sources/Render/HullMaterials.m) supplies `ApplyHullStyle` to ship and capital views. |
| `Collision/` | `ModelInfo`: capital models' parts and subsystems for server traces and renderer dressing; baked-scene loading. |
| `Mission/` | The mission runtime (objectives, scripted events, scheduled arrivals and departures, win/lose rules) that runs a `LevelDef` against a `MissionWorld` the game supplies. Compiled with the game modules and linked into the app. |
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

[SceneKitRefresh](Sources/Render/SceneKitRefresh.m) owns the SceneKit scene
and camera. [WorldScene](Sources/World/World.m) manages a replaceable scenery
subtree. Assigning its `renderer` on the render thread detaches the old root
and attaches the new one. The camera, gameplay actors and collision state
survive a swap. A [WorldRenderer](Sources/World/World.h) supplies one node
and may implement camera updates and a GPU bake. World coordinates use
metres with +Y up and −Z forward.

The backend draws the frame. The scenery provider chooses the static
geometry to show. A game can supply a city, track or landscape without
creating another SceneKit view or taking over the platform frame loop.

Flight's `FlightEnvironment` prepares scenery
from the typed level definition on the load queue and supplies presentation
settings for fog, sky, lighting and colour grading. `SceneKitRefresh` attaches
the result when registration ends. Arcline links `WorldScene` and uses
`RaceTrackWorld` for the road and city. The race scene builds collision from
the same `TrackPath`.

[Harbor District](Games/harbor-district/ARCHITECTURE.md) installs
[CityScenery](Games/harbor-district/Swift/CityScenery.swift) through the same
interface. Its simulation and renderer share the game's immutable city layout.
The engine has no knowledge of the building catalog or pedestrian states.

Signal Breach opts into the [BSP plugin](Plugins/BSP). `BSPWorld` reads the
static world model in Quake III IBSP v46 and Quake II
IBSP v38. The game resolves
material names and supplies map scale. The loader batches geometry by
material, lightmap page and spatial cell. It uses BSP leaves and cluster PVS
to filter batches, then SceneKit tests their bounds against the camera
frustum. A camera outside valid visibility leaves uses the full scene.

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

### Native local modes

A local game's `Game/` entry point calls `addLocalGame:modeClass:`. Its
`Native/` adapter implements [LocalGameMode](Sources/App/App.h), which
receives a `SceneKitRefresh` and the initial view size. The host calls
`buildLocalWorld` first, so the adapter can use the scene, camera, parent
node and WorldScene immediately. The mode supplies an overlay, declares
the controls it needs and handles loss of application focus.

The adapter can use native presentation APIs. Keeping the simulation
independent of them lets a headless target exercise the same logic.
Harbor exercises [street traffic and collision](Games/harbor-district/ARCHITECTURE.md#cars-and-street-traffic)
through its headless simulation checks.

### Server game modules

The engine and a server game meet at `GetGameAPI` (`Sources/Shared/Shared.h`, "GameAPI"):
the engine passes a table of services (`GameImport`: configstrings, model and string
indices, collision traces, events, commands, cvars, printing) and gets back the
game's entry points (`GameExport`: spawn a level, run one tick, client connect/
begin/think/disconnect, and the entity and player states to send). Only plain C crosses it, versioned by
`GAME_API_VERSION`.

- Every module is linked statically into the app and registers its entry point
  by game name in `EngineRegistry` (`<Game>Register`); `GameLoader` looks the
  game up there, falling back to its base's module. Mac, iOS and tvOS all
  link only the selected game and its bases, along with their declared packages.
- Plugins (`Plugins/`, see [Plugins/README.md](Plugins/README.md)) add a
  kind of play. A game lists them in `game.json` "packages"; the build resolves
  their dependencies and generates `EngineRegisterPackages`, which registers
  each package with a startup hook, then each game module. The Buildings
  library links through a dependency without a startup hook. BSP, Space
  and Terrain register versioned providers in [EngineRegistry](Sources/Shared/EngineRegistry.m).
  Games select provider IDs by role in their manifest; unselected roles are
  inherited from bases. The registry requires both the interface and version,
  so the renderer and game never instantiate concrete plugin classes.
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
- **Screen trees** (`Resources/UI/screens/*.json`, and `Games/arcline/Resources/UI/screens/*.json`
  for Arcline) are the layout of every screen, in the closed language described
  under [Screens](#screens). A game overrides a tree by shipping a file of the
  same name.

## Screens

One layout language serves the flight games in SpriteKit and Arcline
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
(`Games/arcline/Sources/Racing/UI/ScreenTree.m`) for Arcline.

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

### Local mode

In `-[LocalHost advanceFrame:]`, the host begins the frame, delivers queued pointer
events to the overlay, polls controls and passes the snapshot and actions
to `step:controls:actions:`. The mode decides how many simulation ticks to
run, updates its presentation and returns. On iOS and tvOS the host also
updates play controls when the mode's requirements change. This path
bypasses the flight front end, network channel and snapshot loop.

### Flight mode

`-[CampaignHost advanceFrame:]` runs one loop for flight menus and missions.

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

### Frame scheduling and flight rendering

On macOS the render thread runs the frame. Loading a mission (building
the world, registering and uploading models) runs on a background load queue
while nothing is drawn; the hand-off points are marked in `Client.h` and
`Refresh.h`. Audio runs on its own queue.

During level loading, Metal bakes the nebula and galaxy into a 512-pixel
cube map and derives a 16-pixel lighting probe for the hulls. The sky fragment
shader draws the planet, rings and sun. Shader point sprites draw the stars.
SceneKit's own HDR camera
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

The flight client and server communicate through `NetChannel`, even for single player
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

### Compile or package

| Goal | Command or source | What it does |
| --- | --- | --- |
| Compile and link Harbor on Mac | `make -j8 GAME=harbor-district` | [Makefile](Makefile) builds `build/Native/HarborDistrict/KestrelFrontier`. No map generation, app packaging or signing. |
| Change one Swift file | [Swift output map](Tools/swift-output-map.py) | The Mac compiler keeps objects and Swift dependencies in `games/Swift` under the native build directory. It recompiles affected files, archives the current objects into `games/libHarborDistrict.a` and emits `HarborDistrict-Swift.h` for Objective-C. |
| Produce the Mac app | `make macos GAME=harbor-district` | [build.sh](build.sh) serializes bundle builds on `build/.lock`, invokes the native build, prepares resources, signs and swaps in the finished bundle. Time waiting for the lock is separate from compilation. |
| Build and run a Mac game | `make run-harbor-district` | The [Makefile](Makefile) provides `run-<folder>` for each flight pack. [build.sh](build.sh) starts the game after releasing the build lock. |
| Trace a slow map rebuild | [terrain-assets.py](Tools/terrain-assets.py) and [prepare_cities.py](Games/harbor-district/Tools/prepare_cities.py) | [Harbor District](Games/harbor-district/ARCHITECTURE.md#city-data-and-rendering) packages Port Fortune. Check the plan, compiler inputs and output digests in `build/Smena-runtime.json`. |

### Products

- `make macos`: Kestrel Frontier at `build/KestrelFrontier.app`. Set
  `GAME=<folder>` for another app. Each executable includes only the selected
  game, its bases and their packages.
- Harbor District is a development-only game in `build/HarborDistrict.app`.
  [The resource bundler](Tools/bundle-resources.sh) excludes it from ordinary
  product bundles.
- `make ios-simulator` or `make ios-device`: local iOS test builds.
- `make racing-simulator` or `make racing-ios`: separate Arcline test builds.
- `make iphone`, `make ipad`, `make racing-iphone` and `make racing-ipad`:
  explicit installation to a paired device, not store distribution.
- `make archive-ios`, `make archive-macos` and `make racing-archive`: signed App
  Store packages under `build/Archives/` (`Tools/archive.sh`); the Mac app is
  for Apple silicon only. Nothing is uploaded.

The native flight Makefile and `Tools/iOS.mk` compile FlightSim. `build.sh`
is the flight bundle helper. `Games/arcline/Makefile` compiles and packages
the Arcline app directly. See [Tools/IOS.md](Tools/IOS.md) for device commands
and [PUBLISHING.md](PUBLISHING.md) for the test and distribution boundary.

## Checks

[`python3 Tools/test_package_selection.py`](Tools/test_package_selection.py)
checks macOS, iOS and tvOS link plans, registration order, application hosts
and shader selection without compiling an app.

[CI](.github/workflows/ci.yml) builds native flight targets then runs
[`./Tools/run-unit-checks.sh`](Tools/run-unit-checks.sh). [UnitChecks.mk](Tools/UnitChecks.mk)
caches objects under `build/UnitChecks` and runs engine, Signal Breach,
localization, ship and story checks. The budget is five seconds including
compilation. The runner has a separate ten-second safety timeout.

[Harbor simulation tests and manual render reviews](Games/harbor-district/ARCHITECTURE.md#checks-and-previews)
have their own targets. For a camera filter parameter change, inspect the
diff. Neither headless suite executes that shader.
