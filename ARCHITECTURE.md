# FlightSim engine architecture

FlightSim is the shared application host and game engine for macOS, iOS and
tvOS. A game can run through the flight client and server or supply a native
local mode. They share platform startup, input and frame scheduling.
Local worlds can supply complete Metal frames or use the SceneKit backend.
The game decides what a tick means and which objects to draw.

| Product | Entry point | Who advances the game? | World presentation |
| --- | --- | --- | --- |
| Kestrel Frontier and the other flight games | [GameLoader](sources/server/GameLoader.m) resolves a registered game API | The server ticks at 30 Hz. The client predicts and interpolates. | [FlightEnvironment](sources/render/FlightEnvironment.m) and the flight sky in SceneKitRefresh |
| [Harbor District](games/harbor-district/ARCHITECTURE.md) | [HMode](games/harbor-district/cgame/HMode.m) implements `LocalGameMode` | [HSession](games/harbor-district/cgame/HSession.m) steps the Objective-C [world](games/harbor-district/cgame/HWorld.m) at 60 Hz. | [HCityPresentation](plugins/city/native/CityPresentation.m) supplies the environment. [HRenderer](games/harbor-district/cgame/HRenderer.m) presents actors and controls the camera. |
| [Signal Breach](games/signal-breach/ARCHITECTURE.md) | [BreachTacticsMode registration](games/signal-breach/game/SignalBreachRegister.m) | The local mode resolves squad orders and insect turns. | [Cold Return](games/signal-breach/ARCHITECTURE.md#cold-return) loads a bundled Quake III BSP plus its authored tactical grid. |
| [Arcline](games/arcline/MIGRATION.md) | [ArclineMode](games/arcline/cgame/Arcline.m) implements `SceneGameMode` | `LocalHost` advances the race before SceneKit physics and forwards the post-physics callback. | The tracks plugin draws the circuit in Metal through `WorldScene`. SceneKit draws the racers and skyline. UIKit handles menus and the HUD. |
| [Driftline](games/driftline/ARCHITECTURE.md) | [DriftlineRegister](games/driftline/game/DriftlineRegister.m) registers [DMode](games/driftline/cgame/DMode.m) | [DWorld](games/driftline/cgame/DWorld.m) steps hangar walking, `ShipMove` flight and the docked market. | [DRenderer](games/driftline/cgame/DRenderer.m) draws BSP interiors, prop meshes, inherited ships and capitals, and recolored Harbor crew. |

The [Makefile](Makefile) selects engine subsystems from the resolved packages.
Local games share platform startup, the frame clock and the rendering view.
Flight networking, missions and campaign screens are linked only when selected.

## Where to start

| Looking for | Owner and entry point |
| --- | --- |
| Plugin selection and dependencies | [Plugins](#plugins) maps each package to its dependencies and entry point. |
| Game selection and startup | [EngineHostClass](tools/packages.py) selects [LocalHost](sources/app/Host.m) or the linked [CampaignHost](sources/app/CampaignHost.m). |
| Kestrel Frontier Free Flight and practice routes | [Kestrel Frontier](games/kestrel-frontier/ARCHITECTURE.md) describes the beacon patrol and convoy practice flights. |
| Crosswind 1944 campaign, Free Flight and 2K terrain | [Crosswind 1944](games/crosswind-1944/ARCHITECTURE.md) describes the sorties, terrain sectors and asset generators. |
| Signal Breach movement, shots and turns | [Tactical orders](games/signal-breach/ARCHITECTURE.md#tactical-orders) connects board gestures, action points and combat. |
| Harbor District gameplay, camera and HUD | [Harbor's map](games/harbor-district/ARCHITECTURE.md#where-to-make-a-change) connects `HMode`, `HSession`, `World` and the renderer. |
| Driftline hangar, flight and trade | [Driftline](games/driftline/ARCHITECTURE.md) connects `DMode`, `DWorld`, `DTrade`, BSP interiors and the hangar renderer. |
| City plugin | [City](plugins/city/README.md) owns survey loading, live rendering, lighting and rail motion. Its [tools](plugins/city/tools) compile maps and pack environment assets. [City authoring](plugins/city-authoring/README.md) owns the SceneKit scenery and the pack cooker. |
| Harbor District tools | [Authoring tools](games/harbor-district/ARCHITECTURE.md#authoring-tools) lists the scripts and checks for each kind of content. |
| Buildings plugin | [Buildings](plugins/buildings/README.md) provides the [mesh generator](plugins/buildings/src/LCBuilding.h) for Harbor District, the flight footprint adapter and [building textures](plugins/buildings/README.md#textures). The [studio](plugins/buildings/viewer/AppDelegate.m) and catalogue demo share [LCBuilding](plugins/buildings/src/LCBuilding.m) for storefronts, roof trim and equipment. [Buildings.mk](plugins/buildings/Buildings.mk) builds the native library. |
| Harbor District building generation | [Building generation](games/harbor-district/ARCHITECTURE.md#building-generation) lists the entry points for façades, windows, street photographs, hotels and parking. |
| Harbor District building types | [Building uses](games/harbor-district/BUILDING_TYPES.md) connects authored lots and façades. |
| Arcline reference assets | [Dethkarz disc workflow](tools/dethkarz/README.md) lists and exports textures, cars and tracks directly from a local PC ISO. |
| GTA III / Liberty City and San Andreas reference maps | [Local viewer](tools/san-andreas-viewer/README.md) covers PC disc extraction, free flight and wireframe. [Model inspector](tools/san-andreas-viewer/README.md#inspect-a-model) shows textures, triangle counts and UV layouts. Run `make -C tools/san-andreas-viewer check` to test the [world loader](tools/san-andreas-viewer/SAWorld.m) without opening a window. |
| Harbor District terrain, roads and elevated rail | [District plan](games/harbor-district/STREETS.md) and [city generation](games/harbor-district/ARCHITECTURE.md#city-data-and-rendering) describe Port Fortune and the shared metre grid. |
| Harbor static ambient occlusion (AO), sky visibility, colour correction, color grading, post-processing and fog | [City camera and lighting](games/harbor-district/ARCHITECTURE.md#city-camera-and-lighting). Gameplay and photos use the same unfiltered camera. |
| Flight bloom, exposure and colour grading | [SceneKitRefresh.applyPost](sources/render/SceneKitRefresh.m) selects the [passes](sources/render/Post.m) and [Metal shader](resources/shaders/Post.metal). See [flight rendering](#frame-scheduling-and-flight-rendering). |
| Menus and screen layout | [Screens](#screens) covers JSON trees, data bindings and the two renderers. |
| Compile, package, test or preview | [Building](#building) lists outputs and build rules. [Checks](#checks) explains which code each suite exercises. |

## Startup and ownership

1. The build resolves packages and game registrations with
   [tools/packages.py](tools/packages.py). The platform entry point calls
   `EngineRegisterPackages` to populate [EngineRegistry](sources/shared/EngineRegistry.m).
2. [FSGame](sources/shared/FileSystem.m) resolves the active bundled game.
   The bundle's `FSDefaultGame` selects the initial game when available.
3. The generated `EngineHostClass` returns [LocalHost](sources/app/Host.m)
   for a registered local mode. The `campaign` package supplies
   [CampaignHost](sources/app/CampaignHost.m) for flight games. Both share
   `Host`'s clock, platform callbacks and offscreen playback. A local build
   has no reference to the campaign class.

The engine owns platform lifecycle, device polling, the view, scene and
render callbacks. Game-specific input meanings, actor behavior, mission
rules and art belong under `games/<name>/`. Reusable gameplay features that
multiple flight games select belong in [Plugins](plugins/README.md).

## Plugins

[tools/packages.py](tools/packages.py) resolves each game's `packages` and
its base games, then follows `depends` in the plugin manifests. The
[Makefile](Makefile) links that selection. Generated `EngineRegisterPackages`
calls startup hooks in dependency order before registering the game modules.
Libraries contribute build inputs without a startup hook.

| Plugin | Depends on | Owner and entry point |
| --- | --- | --- |
| [flight](plugins/flight/package.json) | — | [FlightRegister](plugins/flight/Flight.m) registers the package for ship movement, client prediction and the flight server. |
| [mission](plugins/mission/package.json) | — | [MissionRegister](plugins/mission/Mission.m) registers the package for the [mission runner](sources/mission/MissionRunner.m). |
| [campaign](plugins/campaign/package.json) | flight, mission | [CampaignRegister](plugins/campaign/Campaign.m) registers the package. [CampaignHost](sources/app/CampaignHost.m) supplies engine services to the [menu module](plugins/campaign/ui/FrontEnd.m), which owns navigation, story, progress and the shop. |
| [space](plugins/space/package.json) | flight | [SpaceRegister](plugins/space/Space.m) supplies the flight space provider for sky, dust and space objects. |
| [terrain](plugins/terrain/package.json) | buildings | [TerrainRegister](plugins/terrain/Terrain.m) supplies surveyed and procedural terrain for flight games. |
| [buildings](plugins/buildings/package.json) | — | [Buildings.mk](plugins/buildings/Buildings.mk) links the shared building generator and survey code. [LCSceneMesh](plugins/buildings/scene-kit/LCSceneMesh.m) publishes static housing cells. `CITY_PACKED_BUILDINGS=1` opts into Metal vertex streams for native qualification. The default retains CPU-backed positions for SceneKit picking. |
| [city](plugins/city/package.json) | buildings, sky, mesh | [City.mk](plugins/city/City.mk) links the [survey](plugins/city/native/CityNative.h) and [presentation](plugins/city/native/CityPresentation.h) APIs, including conflict detection for sampled traffic paths. [CityNavigation](plugins/city/src/CityNavigation.m) keeps exact XYZ floats and uses checked 16-bit edge IDs for route queries. |
| [city-authoring](plugins/city-authoring/package.json) | city, buildings, sky, mesh | Linked by the cooker and scene reviews, never by a game. [StreetPropRenderer](plugins/city-authoring/render/StreetPropRenderer.m) supplies HPR finishes on demand. Live geometry owns the resolved materials. [Plant catalogs](plugins/city-authoring/render/BlockPlantRenderer.m) follow cell lifetimes and canopy shading reads heights directly from HPR vertices. [SignalRenderer](plugins/city-authoring/render/SignalRenderer.m) maps independent traffic phases to five shared materials. `CITY_COMPILED_SIGNALS=1` opts into the compiled table for native qualification. Daytime shadow differences prevent enabling it by default. |
| [bsp](plugins/bsp/package.json) | — | [BSPRegister](plugins/bsp/BSP.m) registers the [world loader](#world-renderers) for Quake II and III maps. |
| [capture](plugins/capture/package.json) | — | [Capture.h](plugins/capture/Capture.h) provides fixed-rate frame sampling, SceneKit snapshots and an offline H.264 writer. |
| [procedural](plugins/procedural/package.json) | — | [Procedural.h](plugins/procedural/Procedural.h) supplies seeded noise, texture baking, material channels and lettering on Apple platforms. |
| [locomotion](plugins/locomotion/package.json) | — | [Locomotion.h](plugins/locomotion/Locomotion.h) advances waypoints, tracks animation phase and solves paired and biped foot placement. The [motion controller](plugins/locomotion/client/Controller.m) uses ordered transitions, contact timing and interruptible blends. The [humanoid evaluator](plugins/locomotion/client/Humanoid.m) combines masked upper-body motion, leg IK, heel and toe pivots, grade-dependent double support and terrain queries. The [authored motion solver](plugins/locomotion/client/FootPlant.m) locks heel and toe contacts from motion curves and applies reach-limited hip and leg corrections. See [foot planting](plugins/locomotion/FOOT_PLANTING.md) and the [live 50 m stage and checks](plugins/locomotion/review/README.md). |
| [sandbox](plugins/sandbox/package.json) | locomotion | [Sandbox.h](plugins/sandbox/Sandbox.h) slides on-foot hulls against world bounds or `corepunch.bsp` traces, blends the follow camera between walking and vehicles, resolves proximity prompts and crew patrols, and tracks shared 0–5 wanted heat. |
| [vehicle-damage](plugins/vehicle-damage/package.json) | — | [VehicleDamage.h](plugins/vehicle-damage/VehicleDamage.h) deforms panels, generates impact marks and animates detached parts from a vehicle profile. |
| [tracks](plugins/tracks/package.json) | mesh, procedural | [Tracks.h](plugins/tracks/Tracks.h) generates circuits and sampled paths. [TrackRender.h](plugins/tracks/render/TrackRender.h) builds roads, surroundings and collision geometry. Compact surfaces give kerbs independent UVs. Every Arcline circuit bakes the active [painted road and trim](resources/texture-sets/ts-race-surfaces/README.md) with its theme lighting, starting checks and boost markings. [City scenery](plugins/tracks/render/TrackScenery.m) uses authored street and bridge intervals in place of the city grid and tower rings when supplied. [Arcline](games/arcline/cgame/track/TrackLibrary.m) selects prelit [tower walls](resources/texture-sets/ts-meridian-facades/README.md) and [sign atlases](resources/texture-sets/ts-meridian-signs/README.md) for Neon Meridian. The race phase controls the four start lights. Tracks without these sets retain generated artwork. |
| [vehicle](plugins/vehicle/package.json) | — | [Vehicle.h](plugins/vehicle/Vehicle.h) configures SceneKit chassis, wheel suspension and per-wheel controls, and fits a chassis pose to four ground heights. |
| [grid](plugins/grid/package.json) | — | [Grid.h](plugins/grid/Grid.h) supplies cell indexing, path searches and line of sight for Signal Breach. |
| [mesh](plugins/mesh/package.json) | — | [Mesh.h](plugins/mesh/Mesh.h) builds procedural SceneKit geometry with optional secondary UVs, shared textured wheels for Harbor District and Arcline, and collision meshes and chooses index width by the largest referenced vertex per group. [MeshVolume](plugins/mesh/MeshVolume.m) welds position seams, indexes face neighbours and builds closed directional shadow volumes. MeshBuilder resolves materials on demand for groups containing triangles. [MeshSurface](plugins/mesh/MeshSurface.m) binds a precompiled opaque program and a fixed table of linear base and emission colors. [SignalSurfaceReview](plugins/city/tests/SignalSurfaceReview.m) checks independent phases across pages. [MeshBuildingVertex.h](plugins/mesh/MeshBuildingVertex.h) defines quantized building streams. Run `make -f games/harbor-district/tests/Checks.mk building-vertex` for the portable codec or `compact-mesh` for the native adapter. |

The game manifest's `providers` map selects a linked implementation by role.
A child inherits roles it leaves unset. [EngineRegistry](sources/shared/EngineRegistry.m)
checks the interface and version. See [runtime providers](plugins/README.md#runtime-providers)
for IDs and [plugin layout](plugins/README.md) for source and shader directories.

## Layers

```text
App / Host · GameView · Input
  ├─ LocalGameMode ── game session ── local simulation
  │                     ├─ world and actors ── WorldScene / SceneKitRefresh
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

`sources/` holds one folder per module and one header per folder. Shared code
for the engine's Objective-C files is pulled in by `sources/Prefix.h` (SDK
headers only).

| Folder | What it is |
|---|---|
| `shared/` | Everything the engine and a game module agree on: the file system search path (`FSURL`, `FSJSON`), the wire protocol (`EntityState`, `PlayerState`, `UserCmd`, events, configstrings), the deterministic flight model (`ShipMove.c`), ship/capital/projectile definitions, levels (`LevelDef`), JSON readers and the `GameAPI` boundary. The versioned game API uses C values and functions. Foundation clients also use typed Objective-C contracts. |
| `common/` | Engine services: `Cvar` and `Cmd` (the console), localisation (`L10n`), and the CGPoint/CGRect geometry helpers. |
| `app/` | `Host` drives the frame loop and platform views. `CampaignHost` owns menus, loading, missions and Game Center. [CampaignLaunch](sources/app/CampaignLaunch.m) handles the dedicated server and UI preview on macOS. |
| `server/` | Hosts the game module through `GameImport`/`GameExport`, ticks it at `TICK_RATE` (30 Hz) and sends delta-compressed snapshots. `GameLoader` picks the game (`fs_game`) and finds its module. |
| `client/` | `Client`: connection, snapshots, interpolation, prediction of the player's ship. `ClientView`: turns a frame into renderer calls and fills the HUD. Never imports SceneKit. |
| `net/` | [Packet core](sources/net/packet-core/DatagramHeader.h) shares sequence, acknowledgement and reliable retry state with Arcline. `NetChannel` handles flight fragmentation, `NetMsg` (bit-level codec), `NetProtocol` (deltas), transports (in-process loopback, UDP), LAN discovery. |
| `refresh/` | The renderer as the client sees it, after Quake 2's `refexport_t`: register models while loading, then describe each frame (entities, player, camera, effects). [Refresh.h](sources/refresh/Refresh.h) defines the HUD and cockpit frame contracts. No renderer types cross it. |
| `world/` | SceneKit scenery attachment, the shared `WorldRenderer` interface and `WorldScene` host. |
| `skeletal/` | [Skeletal](sources/skeletal/Skeletal.h) configures diffuse-only character lighting, binds cloned meshes to instance joints and samples shared animation clips by ID and elapsed seconds. Harbor's live renderer submits changed poses to Metal on the scene queue. Each mounted actor shares one deformable vertex buffer across scene and shadow passes. CPU-only reviews retain the reference evaluator. The [character pack library](plugins/character-pack/SkeletalLocalCharacterPack.h) validates owner-local manifests. [Harbor District](games/harbor-district/CHARACTERS.md) requires its checksum-pinned cast. Male and female actors use separate native rigs and authored dimensions. Their playback clocks advance even while geometry is suspended. Driftline controls its own roster selection. Local characters can mark contact geometry with `groundSupport` and planted cycles with `continuousGroundContact`. Clip placement uses posed support vertices in the terrain frame and preserves motion keys. Harbor patrol idle and walk use a procedural ground source with its own stance clock and sole placement. Sampled loops with `includesLoopEnd` retain the authored end pose and span one fewer interval than the number of keys. One-shot clips with `verticalRootMotion` expose their authored duration to gameplay. Harbor selects the standing or running jump at takeoff and uses the vertical movement in the track. |
| `render/` | `SceneKitRefresh`, the only Refresh backend, and what it draws with: ship views, exhaust, effects, cockpit and the FX recorder. The [shared hull palette](sources/render/HullMaterials.m) supplies `ApplyHullStyle` to ship and capital views. The [presentation module](sources/render/presentation/Presentation.h) owns exact local-transform submission stamps, independent of gameplay. |
| `collision/` | `ModelInfo`: capital models' parts and subsystems for server traces and renderer dressing; baked-scene loading. |
| `mission/` | The mission runtime (objectives, scripted events, scheduled arrivals and departures, win/lose rules) that runs a `LevelDef` against a `MissionWorld` the game supplies. Compiled with the game modules and linked into the app. |
| `shop/` | The campaign wallet and purchase transactions. A local save commits credits, ownership and equipped items together. The checkout rules in `shared/shop-core` also serve Arcline's dealer, garage and tuning. |
| `story/` | Campaign content and the local progress record. Progress merges unlocks and best results by level name. `app/CloudSaves.m` syncs that record through GameKit, and `app/GameCenter.m` reports the Pilot Score and the campaign's achievements from it. |
| [ui/](sources/ui) | [UI.h](sources/ui/UI.h) exposes the SpriteKit controls, views, screen host and skin. See [Screens](#screens) for the HUD and campaign interface. |
| `input/` | Keyboard, mouse, controllers and the iOS virtual controller into `InputAction` and a `ControlState`; pointer events for screens (`ScreenInput`). Apple TV accepts extended and D-pad gamepads. |
| `audio/` | `GameAudio`: music, engine sound, effects, on a private queue. |

`games/<name>/game/` is a game module (see [games/README.md](games/README.md) for the
whole game folder). `tools/` holds build helpers, validators and the check suites.

`UIHorizontalStack` composes horizontal rows using measured child bounds, centred
vertically by default. It owns multiline label wrapping and accepts stable layout
bounds for changing content such as progress bars. Callers supply content and row
placement rather than correcting individual text baselines or icon offsets.

`UIVerticalStack` lays out rows from the top left. `UIDataList` combines it with
an array of items and a row template that configures reusable nodes. Objective
lists use both stacks. On macOS, run the bundled executable with `--preview-ui`
to inspect the production checklist and score controls in a resizable window.

## World renderers

A renderer-owned mount submits its local pose through a small
[presentation stamp](sources/render/presentation/Presentation.h). Only
byte-identical component inputs already submitted by the same owner are
skipped; parent transforms still propagate, a replacement mount begins with
an empty stamp, and a local edit outside that owner invalidates it. The
articulation stamp covers a separate fixed rest pose and live transform
provider: unchanged rest poses need only one submission, every live pose is
still submitted, and changing the rest inputs or leaving the live provider
restores the authoritative fixed pose. Harbor's existing contact fit is the
invalidation boundary for vehicle body and wheel mounts, not a new physics or
visibility policy. Simulation, animation clocks, and render quality are
untouched.
Shader-value blocks use the same exact-submission contract. Driftline's
dynamic per-instance materials keep their own last-submitted packed shader
values; new material bindings or illumination providers invalidate that
stamp. The actual world-light query, transformed direction and lighting
formula still run on every frame, and the static BSP materials and
irradiance stay independent.


Run `make -f tools/review/PresentationChecks.mk check-presentation` to
compare native local/world matrices through rest, motion, changed input,
parent movement, and explicit invalidation. The same small exact-matrix
review with `build/tools/PresentationReview --benchmark` reports paired CPU
submission cost and native setter counts; this is not whole-game FPS.

[WorldScene](sources/world/World.m) manages the active
[WorldRenderer](sources/world/World.h) and attaches its root when it supplies
a scenery node. The interface also supports a native backdrop with shared
depth and a complete Metal frame. [SceneKitRefresh](sources/render/SceneKitRefresh.m)
owns the camera and scene for graph-based rendering. The Metal presenters can
defer the graph and its SceneKit renderer until a frame needs them. World
coordinates use metres with +Y up and −Z forward.

The backend draws the frame. The scenery provider chooses the static
geometry to show. A game can supply a city, track or landscape without
creating another SceneKit view or taking over the platform frame loop.

Flight's `FlightEnvironment` prepares scenery
from the typed level definition on the load queue and supplies presentation
settings for fog, sky, lighting and colour grading. `SceneKitRefresh` attaches
the result when registration ends. Arcline opts into `presentation.metalWorld`. The mobile
surface advances its camera and physics once before encoding the frame.
[TrackMetal](plugins/tracks/render/TrackMetal.m) draws the sky, track,
barriers and tunnels. SceneKit draws the skyline and actors against the
stored reverse-Z depth. [TrackVolumes](plugins/tracks/render/TrackVolumes.m)
bakes the circuit's directional volumes in four-section spans, including
roadside lamp posts and arms from the city builder's spar transforms.
It batches the visible cars' fitted hulls each frame. A half-resolution depth-fail
stencil test uses the completed scene depth. The top bit restricts car
shadows to the road while the other bits count crossings. This attachment
is transient and shares the existing reflection and bloom pass. The
composite darkens the scene once before UIKit draws the HUD. A shared 256×256 RG8 tile controls road grain
and local puddles in world space. Matte asphalt and damp edges trace only the near
half of the ray steps. Missed rays in puddles can sample the distant skyline
and sky outside tunnels. The packed normal's fourth byte records shelter
at deck vertices and fades out sky reflections at portals.
The existing highlight pass uses scene depth to fade distant scenery
into rain haze. Each live Metal race picks an intensity for sky tint, haze, road wetness
and depth-tested streaks. Local restarts roll again. LAN racers derive the
same seed from the server's loading deadline. The composite pass draws rain
only on nearby open sections and advances it with the race simulation.
Offline capture uses the same Metal world, SceneKit actor and resolve passes as
the live race. The circuit renderer requires Metal; initialization failures are
reported rather than falling back to an older track renderer. Collision remains
a separate physics mesh.

[Harbor District](games/harbor-district/ARCHITECTURE.md) opts in by setting
`presentation.metalCity`. [LCMetalCity](plugins/city/metal/LCMetalCity.m)
renders the streamed outdoor world, moving infrastructure and actors as a
complete Metal frame. The same renderer supplies HUD-free photos.
[LCVolumePass](plugins/city/metal/LCVolumePass.m) resolves directional shadows
with depth-fail stencil volumes from building plans, mounted props, posed
characters and vehicle hulls. Space flights cast hull shadows with
[FlightShadowPass](sources/render/FlightShadow.m) inside the SceneKit frame.
The platform host then composites the HUD.
A public interior loads its BSP and prepares a SceneKit graph for indoor
actors, then releases that graph on return to the street. The simulation and
renderer share the immutable survey. The
[offline pack builder](plugins/city-authoring/tools/metal/stage.py) and authoring checks
use SceneKit material recipes.

The [BSP plugin](plugins/bsp) reads the
static world model in Quake III IBSP v46 and Quake II
IBSP v38. The game resolves
material names and supplies map scale. The loader batches geometry by
material, lightmap page and spatial cell. It uses BSP leaves and cluster PVS
to filter batches. A camera outside valid visibility leaves bypasses PVS.
Harbor's baked rooms and Signal Breach use [BSPMetalWorld](plugins/bsp/render/BSPMetal.m)
to test the remaining bounds against the camera frustum and encode indexed
draws with [BSP.metallib](plugins/bsp/shaders/BSP.metal). One geometry-free
node covering the world bounds schedules the Metal draw inside the actor
pass. It borrows the active matrices, encoder and depth attachment. Quake II
and other scene graph clients, including Driftline's direct-shadow fixture,
still use `BSPWorld`. On a Mac with Metal, `make -f plugins/Checks.mk bsp-metal`
checks foreground and background depth against a two-triangle BSP fixture.

Quake III supplies indexed surfaces, quadratic patch control grids,
per-vertex colors, and embedded 128 × 128 RGB lightmap pages. The loader
tessellates the patch grids and interpolates the diffuse and lightmap UVs.
The map compiler in `tools/bsp/` exports an editable Radiant map from convex
solids and control grids, then runs q3map2 for BSP, visibility and lighting.
Invisible [collision brushes](tools/bsp/README.md#quake-iii) pass light during
the bake. Solid clips still block players and shots at runtime.
Quake II face charts and the BSPX material and JPEG extensions remain
supported for existing levels.

`BSPQuake3Collision` reads world brushes from the same IBSP v46 file and uses
BSP nodes and leaf brush lists to narrow point and swept-box queries. The
world renderer and collision reader can be used independently. The
[world checks](tools/UnitChecks.m) use a [small generated fixture](tools/bsp/check_fixture.py)
to test curved geometry, lightmaps, solid brushes and player clips.

## The game module boundary

### Native local modes

A local game registers its mode once with `addLocalGame:modeClass:`. Harbor
keeps that entry point in [HMode.m](games/harbor-district/cgame/HMode.m).
Games with a separate Foundation module register in `game/`. The
`cgame/` adapter implements [LocalGameMode](sources/app/App.h), which
receives a `SceneKitRefresh` and the initial view size. The host calls
`buildLocalWorld` first, so the adapter can use the scene, camera, parent
node and WorldScene immediately. The mode supplies an overlay, declares
the controls it needs and handles loss of application focus.

On iOS and tvOS, a mode that needs SceneKit’s physics callbacks can implement
`SceneGameMode`. The engine passes its `GameView` to the mode, presents the
mode’s root controller and delivers frame deltas on the SceneKit queue.
[Arcline](games/arcline/cgame/Arcline.m) keeps its UIKit menu stack between
races and attaches the shared view to the active race controller.

The adapter can use native presentation APIs. Keeping the simulation
independent of them lets a headless target exercise the same logic.
Harbor exercises [street traffic and collision](games/harbor-district/ARCHITECTURE.md#cars-and-street-traffic)
through its headless simulation checks.

### Server game modules

The engine and a server game meet at `GetGameAPI` (`sources/shared/Shared.h`, "GameAPI"):
the engine passes a table of services (`GameImport`: configstrings, model and string
indices, collision traces, events, commands, cvars, printing) and gets back the
game's entry points (`GameExport`: spawn a level, run one tick, client connect/
begin/think/disconnect, and the entity and player states to send). Only plain C crosses it, versioned by
`GAME_API_VERSION`.

- Every module is linked statically into the app and registers its entry point
  by game name in `EngineRegistry` (`<Game>Register`); `GameLoader` looks the
  game up there, falling back to its base's module. Mac, iOS and tvOS all
  link only the selected game and its bases, along with their declared packages.
- [Plugins](#plugins) supply optional subsystems and versioned providers.
- Module code (a game's `game/`, a package's `game/` and the mission runtime
  in `sources/mission`) compiles with Foundation-only flags, so server code
  cannot reach rendering; the module supplies the world to the mission runtime
  through the `MissionWorld`/`MissionUnit` protocols.
- A game with neither `game/` nor `cgame/` runs its base game's module (`game.json` "base").

## Data and contracts

[The game directory contract](games/README.md#games) and its
[portable character packs](games/README.md#character-packs) apply to every title;
[flight-packs.sh](tools/flight-packs.sh) stages only recognized runtime roots.

Game content is JSON in the game folder, found through the search path: the
game's folder, then its base's, then the engine's `resources/`. A game ships only
what it adds or overrides. `tools/bundle-resources.sh` copies and bakes it into the
app. Capital models bake from `.obj` into compressed `.meshpack` files with
exact positions and UVs, quantized normals and tangents, implicit triangle
indices, and named parts. Collision builds a bounding-volume hierarchy from the
same triangles the renderer draws, so the server can trace without a renderer.
Other models bake into `.scn`.

Data is read once, in one place, into typed contracts; code never passes JSON
dictionaries around:

| Data | Contract | Where |
|---|---|---|
| `data/ships/*.json` | `ShipDef` | Shared |
| `data/capitals/*.json` | `CapitalDef` | Shared |
| `data/projectiles/*.json` | `ProjectileDef` | Shared |
| `data/pickups/*.json` | `PickupDef` (collected with `PickupApply`) | Shared |
| `levels/*.json` | `LevelDef` (+ nav, entity, wave, field, objective, pickup, rules structs) | Shared |
| `data/styles/*.json` | `MaterialSpec` | plugins/space/render/CapitalView.m |
| `data/rules.json` | `GameRules` | the game module |
| `data/shop.json` | `ShopCatalog` and `ShopItem`, with prices, availability and game-defined parameters | Shared |
| `ui/hangar/catalog-atlas.png` | Thumbnail atlas for ships and equipment | UI |
| `campaign/campaign.json` | `CampaignMission`, `MissionBriefing`, `MissionDebrief`, `StoryDefaults`, `CampaignAchievement` | Story |
| `audio/radio/catalog.json` | `RadioLine` (caption key, reference text, recording without a spoken callsign) | Audio |
| `story/characters.json`, `story/rooms.json` | `StoryCharacter`, `StoryRoom` | Story |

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
- **Screen trees** (`resources/ui/screens/*.json`, and `games/arcline/ui/screens/*.json`
  for Arcline) are the layout of every screen, in the closed language described
  under [Screens](#screens). A game overrides a tree by shipping a file of the
  same name.

## Screens

| Change | Entry point |
| --- | --- |
| Screen transitions and layout | [ScreenHost](sources/ui/screens/ScreenHost.m) handles transitions. [UIScreenView](sources/ui/screens/UIScreen.m) draws the [screen trees](resources/ui/screens). |
| Controls and settings | [ControlsPanel](sources/ui/controls/ControlsPanel.m), [ControlGuide](sources/ui/controls/ControlGuide.m) and [UISettingsForm](sources/ui/controls/UISettingsForm.m) |
| Lists, reports, mission rows and stacks | [Shared views](sources/ui/views) draw the models from [ScreenModels.m](sources/common/ScreenModels.m). |
| Skin, theme and animation | [UISkin](sources/ui/style/UISkin.m) draws controls using the [theme](resources/ui/theme.json). [UIMotion](sources/ui/style/UIMotion.m) manages transitions. |
| Flight HUD and cockpit readouts | [ClientView](sources/client/ClientView.m) supplies snapshot stats and the server layout to [HUD.updateFrame](sources/ui/hud/HUD.m). [FlightInstruments](sources/ui/hud/FlightInstruments.m) draws target readouts and the sensor scope. |
| Campaign navigation and loading | [GetUIAPI](plugins/campaign/ui/FrontEnd.m) creates the menu module and its [private screens](plugins/campaign/ui/CampaignScreens.h). |
| Main menu and pause | [MainMenu](plugins/campaign/ui/menu/MainMenu.m) and [PauseMenu](plugins/campaign/ui/menu/PauseMenu.m) |
| Mission selection, briefing and results | [Briefing](plugins/campaign/ui/missions/Briefing.m) |
| Hangar | [HangarScene](plugins/campaign/ui/hangar/Hangar.m) binds the [shelf](plugins/campaign/ui/hangar/HangarShelf.m). |
| Multiplayer | [ServerBrowser](plugins/campaign/ui/multiplayer/ServerBrowser.m) and [LANGame](plugins/campaign/ui/multiplayer/LANGame.m) |

[CampaignHost](sources/app/CampaignHost.m) passes the version, input and
`UIImport` services to the statically linked `GetUIAPI` entry point. Its
[UIExport](sources/ui/UI.h) handles menu frames, navigation, loading cards
and pause input. The host installs scenes through `ScreenHost`, runs the
loading clock and applies resume, restart and leave commands. The campaign
preview tool can instantiate individual screens directly.

### HUD layout strings

[GMission](games/kestrel-frontier/game/GMission.m) publishes `CS_STATUSBAR`
when a level spawns. The existing reliable configstring channel carries it to
joining players and distributes changes. Each snapshot supplies the player's
16 signed stats. [HUDLayout](sources/common/HUDLayout.m) compiles a layout
when it changes. Missing or invalid flight layouts use the campaign or
deathmatch [default](sources/shared/Shared.h).

```text
at readout 0 -20 score 0 1
at center 0 80 respawn
if 6 at bottom_left 20 50 num 6 endif
```

- `at anchor x y` sets the origin and point offsets for following draws.
  Positive Y points up. Anchors include `native`, `readout`, `center`,
  `top`, `bottom` and the four corners such as `top_left`. Native strip
  rows use the strip's scaled coordinates. Sights and target markers keep
  their projected positions.
- `if stat ... endif` shows draws when the given stat is nonzero. Conditions
  cannot nest. `num stat` displays a number, `stat_string stat` resolves a
  configstring index held in a stat, and `string "text"` accepts localization
  tokens. Game text never acts as a format string.
- Flight widgets include `score kills deaths` and `ammo remaining capacity`
  with numeric stat indices. `instruments` owns the strip containing
  `hull`, `shield`, `laser`, `thrust`, `boost` and `ammo`. Optional widgets
  include `forward`, `rear`, `sight`, `targets`, `input`, `status`, `objectives`
  and either `destroyed` or `respawn`. Each native widget appears at most once.
- A layout accepts up to 1,024 ASCII bytes and 16 text draws. The client
  owns fonts, localization, safe areas and drawing. [Harbor](games/harbor-district/cgame/HHUD.m)
  uses this compiler for its legacy overlay. On macOS its
  [triangle HUD](docs/rendering/final-drawable-hud.md) submits the instrument
  panel and chart directly to the display drawable through `FXHUDCanvas`.

### Screen trees

Shared UI and plugin UI both support one feature folder below `ui/`.
The Mac and mobile builds select plugin screens with their package. Layout
files keep their existing resource paths. [Input](sources/input/Input.h) manages system virtual controller connections,
teardown and retries. Flight and Arcline select the controls, activation rules
and retry schedule.

For requested visual reviews the Mac app accepts
`--preview-ui [debrief|failed|end|match|pause|online|menu|browser|lobby|setup|missions|briefing|hangar] [width height] [file.png]`.

One layout language serves the flight games in SpriteKit and Arcline
in UIKit. `sources/shared/screen-tree/ScreenTree.h` is the whole contract, in C so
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
`ScreenTreeLayout` (`common/ScreenTree.m`) load and solve a tree without drawing,
so the unit checks load every game's files and pin the solver's geometry.
Both renderers use `ScreenTreeSolveNodes` to propagate visibility and prepare
layout with their own text and control measurements.
`UIScreenView` draws the result for the flight games and `ScreenTreeView`
(`games/arcline/cgame/ui/ScreenTree.m`) for Arcline.

The Hangar binds its tree's view to a `HangarShelf`. Its data source supplies
a `HangarShelfModel` snapshot with ordered categories and card items built
from the catalog and wallet. The card template draws the snapshot's artwork,
readouts and notes. The shelf reports selections by catalog ID or category,
and the scene applies the selection and handles purchases. See the [shop artwork guide](tools/SHOP-ART.md)
for producing and checking the thumbnail atlas.

How the controls look is the skin's: `"style"` (`ScreenSkinStyle`: `neon`, lit
and glowing, or `heritage`, flat and painted) and the `accent` colour in a
game's `ui/theme.json` (`ui/skin.json` in Arcline). The filled button, the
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

For a repeatable Signal Breach pan on iPhone, launch with `--profile-board-pan`.
After five seconds of warmup, LocalHost sends a 15-second drag through the
overlay. Real pointer input cancels the test. The console reports camera
movement, host updates and SceneKit submissions. Use Instruments’ Displayed
Surfaces track to check how often the phone actually shows a new frame.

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
   through the same `ShipMove.c` the server runs. Both share command timing,
   gun eligibility and aim assist. Prediction compares energy in rounded
   thousandths from the snapshot. The server decides shots at full precision.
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
`resources/shaders/Post.metal`): the scene pass renders into a texture, its light
above a knee is blurred at a quarter and a sixteenth of the drawable, and the final
quad pass adds the two back. In space the scene texture is half-float and holds
scene-linear light: the sun's disc, the bright stars, engine cores, bolts and fire are
written several times brighter than white, bloom in proportion, and the final pass
rolls the sum off into the display range, leaving everything below its shoulder (lit
hulls, the nebula) as it would look drawn straight to the screen. A light that goes
behind a hull stops blooming because the bloom is made from the frame; nothing reads
the depth buffer back. In space, [FlightShadowPass](sources/render/FlightShadow.m)
turns the directional shadow map off and extrudes ship and capital silhouettes
into that scene depth buffer. The near cap is the lit hull, shifted a centimetre
along the light ray, and the far cap stops at the map's old 600 m reach. A
stencil test keeps the lit fraction of the directional light's shadow colour.
The pass runs after opaque hulls and before dust, exhaust and bloom. Terrain
levels keep the shadow map, because hills and trees still need it. On terrain
levels the scene stays display-ready and the final pass also grades the frame
(lifted blacks, eased saturation,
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
a hash of the ship definitions) before entering. [tools/NETWORK.md](tools/NETWORK.md)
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
| Produce the Mac app | `make macos GAME=harbor-district` | [build.sh](build.sh) serializes bundle builds on `build/.lock`, invokes the native build, prepares resources, signs and swaps in the finished bundle. Time waiting for the lock is separate from compilation. |
| Build and run a Mac game | `make run-harbor-district` | The [Makefile](Makefile) provides `run-<folder>` for each flight pack. [build.sh](build.sh) starts the game after releasing the build lock. |
| Trace a slow map rebuild | [terrain-assets.py](tools/terrain-assets.py) and [prepare_cities.py](plugins/city/tools/prepare_cities.py) | [Harbor District](games/harbor-district/ARCHITECTURE.md#city-data-and-rendering) packages Port Fortune. Check the plan, compiler inputs and output digests in `build/Smena-runtime.json`. |

### Products

- `make macos`: Kestrel Frontier at `build/KestrelFrontier.app`. Set
  `GAME=<folder>` or `GAME=<native ID>` for another app. Each executable includes only the selected
  game, its bases and their packages.
- Harbor District is a development-only game in `build/HarborDistrict.app`.
  [The resource bundler](tools/bundle-resources.sh) excludes it from ordinary
  product bundles.
- `make ios-simulator` or `make ios-device`: local iOS test builds.
- [Signal Breach](games/signal-breach/ARCHITECTURE.md#cold-return) uses
  [game-specific rules](games/signal-breach/tools/ios-install.mk) for
  `make ios GAME=signal-breach`. An explicit `IOS_PLATFORM` selects the native
  executable build and skips installation.
- Build Arcline with `make ios-simulator GAME=arcline` or `make tvos-simulator GAME=arcline`.
  [Apple TV menu tests](games/arcline/tools/README.md#apple-tv-menu-and-shop) cover
  remote focus, car browsing and the earned-credit explanation. The
  [car art tools](games/arcline/tools/README.md#car-textures) unwrap and bake modular car parts.
- `make iphone`, `make ipad`, `make racing-iphone` and `make racing-ipad`:
  explicit installation to a paired device, not store distribution.
- `make archive-ios`, `make archive-macos` and `make racing-archive`: signed App
  Store packages under `build/Archives/` (`tools/archive.sh`); the Mac app is
  for Apple silicon only. Nothing is uploaded.

The root Makefile and `tools/iOS.mk` compile every mobile game.
`build.sh` routes Arcline through its [packager](games/arcline/tools/package-ios.py)
to preserve its bundle identity, icons, versions and signing workflow. See [tools/IOS.md](tools/IOS.md) for device commands
and [PUBLISHING.md](PUBLISHING.md) for the test and distribution boundary.

## Checks

`make -f plugins/Checks.mk check` runs the [headless plugin fixtures](plugins/Checks.mk) without game assets.
`make -f plugins/Checks.mk capture-video` also checks H.264 encode and decode timing with the system codecs.

The [offline ANT checks](tools/animation/ant/README.md) read local PS3 CBA, EB3, BIG4 and Joliet sources. The [preview tool](tools/animation/ant/preview.py) pipes Fight Night and [NBA Live 08 EBO](tools/animation/ant/ebo.py) body motion to the [Harbor patrol test floor](games/harbor-district/tests/LocomotionClips.m) for playback, recording and skinned shoe clearance and travel checks. The [rig inspector](tools/animation/ant/nba.py) reports the foot operator bindings. Use `--nba --foot-ik` for a frame-matched comparison and add `--play` for interactive terrain testing. Synthetic fixtures run with `python3 -B -m unittest discover -s tools/animation/ant`. Reference checks are opt-in. No game target consumes these tools or their inputs.

[`python3 tools/test_package_selection.py`](tools/test_package_selection.py)
checks macOS, iOS and tvOS link plans, iPhone install targets, registration order, application hosts
and shader selection without compiling an app.

[CI](.github/workflows/ci.yml) builds native flight targets then runs
[`./tools/run-unit-checks.sh`](tools/run-unit-checks.sh). [UnitChecks.mk](tools/UnitChecks.mk)
caches objects under `build/UnitChecks` and runs engine, Signal Breach,
localization, ship and story checks. The budget is five seconds including
compilation. The runner has a separate ten-second safety timeout.

[Harbor simulation tests and manual render reviews](games/harbor-district/ARCHITECTURE.md#checks-and-previews)
have their own targets. For a camera filter parameter change, inspect the
diff. Neither headless suite executes that shader.
