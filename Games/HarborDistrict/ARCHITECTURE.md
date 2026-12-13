# Harbor District architecture

Harbor District runs inside the [shared FlightSim engine](../../ARCHITECTURE.md)
as a [native local mode](../../ARCHITECTURE.md#native-local-modes). The engine
creates the window, view, input system, SceneKit scene, camera and WorldScene.
The game runs a single-player simulation and presents it in that scene.
There is one authoritative Swift `World` in the session. Harbor uses no
flight server, loopback connection, snapshots or client prediction.

## Startup

1. [game.json](game.json) marks Harbor as a development-only local game.
   Build it explicitly with `make macos GAME=HarborDistrict` from the
   repository root. The result is `build/HarborDistrict.app`.
2. [HarborDistrictRegister](Game/HarborDistrictRegister.m) registers
   `HarborMode` by game name. The engine's [Host](../../Sources/App/Host.m)
   finds the class and asks SceneKitRefresh to create the local world.
3. [HarborMode](Native/HarborMode.m) implements the Objective-C
   [LocalGameMode](../../Sources/App/App.h) protocol. It reads
   [missions.json](Data/missions.json) through `FSURL` and passes the data,
   scene, camera, local parent and WorldScene into Swift. The compiler emits
   `HarborDistrict-Swift.h` for this call. [GameBridge.h](Swift/GameBridge.h)
   exposes engine interfaces to Swift in the other direction.
4. [HarborSession](Swift/HarborSession.swift) constructs the simulation,
   [CityRenderer](Swift/CityRenderer.swift) and [HUD](Swift/HUD.swift).
   If the city or mission data fails to load, the adapter shows a localized
   error and leaves play controls disabled. On macOS an optional validated
   [quest pack](QUESTS.md) can prepend missions before the first tick.

## One frame

```text
FlightSim Host → HarborMode → HarborSession
                                ├─ simulate each fixed step
                                │    Intent → World.tick
                                │               ├─ CityLayout and CitySectors
                                │               └─ WorldEvent → MissionLog
                                └─ present the resulting World and Effects
                                     ├─ CityRenderer → actors and camera
                                     │                   └─ WorldScene → CityScenery
                                     └─ HUD → engine overlay
```

The host polls [Input](../../Sources/Input/Input.h) once per frame.
HarborMode maps sticks, mouse movement, pedals and button edges to the
current activity. HarborSession accepts up to 100 ms of elapsed time per
frame and advances `World` in fixed 1/60 s steps. Held controls apply to
every step. Mouse deltas accumulate and actions latch until the first
step consumes them. A frame with no simulation step retains pending input.

After the last step, HarborSession updates the renderer once using the
total simulated time for this frame. It handles any photo capture and
refreshes the HUD. Hints and notices use the [English catalog](Strings/en.json).
Quest text comes from mission data. English is the only declared locale.

## Simulation and missions

[World.swift](Swift/World.swift) owns the player, pedestrians, cars,
aircraft, camera intent, mission progress and clock. The simulation makes
movement and interaction decisions without SceneKit. Vehicle occupancy
refers to stable IDs so reordering actors cannot transfer a passenger,
route or reaction to another actor.

[MissionLog](Swift/Mission.swift) compares each `WorldEvent` with the active
step. For example, entering a car reports its ID. Arriving reports position,
vehicle occupancy, speed and passenger IDs. A step can therefore require
a particular passenger and a stopped car inside a zone. For a photo,
the simulation checks framing and visibility and reports the visible IDs.
Saving the image is a separate presentation effect. A failed PNG write
does not undo mission progress.

[Flight.swift](Swift/Flight.swift) owns taxiing, takeoff eligibility,
landing checks and rollout. Once airborne, [FlightBridge.h](Swift/FlightBridge.h)
translates trainer controls and state for the engine's
[ShipMove integrator](../../Sources/Shared/ShipMove.c). CityLayout supplies
the clearance query. Headless checks import this bridge without the
SceneKit and localization bindings used by the app.

## Street traffic

[Car.driveTraffic](Swift/World.swift) steers toward a point three metres ahead
on a rounded lane. The front wheel angle and distance travelled determine
the rear axle's turn using the sedan's 2.56 m wheelbase. The renderer reads
that wheel angle directly. Traffic brakes on approach to bends and leaves
space ahead for the player and other cars. [DistrictTests](Tests/DistrictTests.swift)
checks complete laps, stopping clearance and acceleration after a stop.

## Who decides what a person does?

Gameplay requests a reaction. The simulation decides whether it interrupts
movement, how long it lasts and when the previous objective resumes.
The renderer chooses a take. A missing clip, distant actor or interrupted
fade cannot trap the actor in a gameplay state.

Harbor currently has two examples. A player running into an NPC triggers
`react(.bumped)`. Talking to a mission contact triggers
`react(.talking)`. Neither caller needs a clip name. A bump is a
social reaction with no damage or combat system.

| Decision | re3, the public GTA III reconstruction | Harbor District |
| --- | --- | --- |
| What is the goal? | [CPed](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.h#L373-L407) stores an objective, targets, current and previous states, movement state and animation group. | [MissionLog](Swift/Mission.swift) checks quest events. It tracks the player's mission. [RouteObjective](Swift/World.swift) lets a pedestrian or car wait or patrol. A patrol carries the route, pace and next waypoint. NPC reactions leave the waypoint intact. |
| What is happening? | [SetMoveAnim](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.cpp#L485-L566) checks control and movement state before selecting a group animation. | [Pedestrian](Swift/World.swift) owns one activity, on foot, driving a specific car, riding in one or piloting. It derives idle, walk and run from actual travel with separate start and stop thresholds. Boarding clears the gait. |
| What should play? | [CAnimManager](https://github.com/hottabxp/re3/blob/master/src/animation/AnimManager.cpp#L648-L740) resolves group and animation IDs, synchronizes movement and distinguishes partial and full-body blends. | [MotionLibrary](Swift/MotionLibrary.swift) resolves the appearance's [motion set](Data/People/motions.json). [HarborPeople](Swift/HarborPeople.swift) caches clips and models. Each skeleton has independent players. The walk and run share a stride clock, with a mid-stance marker and stride count from each clip. |
| How does a reaction end? | [PedFight](https://github.com/hottabxp/re3/blob/master/src/peds/PedFight.cpp#L1536-L1576) handles a reaction and can request a fall with a directional animation. [SetFall](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.cpp#L4754-L4798) sets pedestrian state, starts a blend and schedules recovery. The gameplay and clip calls coexist. | The simulation pauses route following, stops movement and tracks the player for 0.8 s after contact or 1.15 s during conversation. Talking takes priority. Boarding cancels a reaction. The simulation turns the pedestrian back toward the route or original idle heading. The renderer plays the normal idle take. |

Pedestrians turn along the shortest arc at up to five radians per second.
Walkers start turning before a corner and slow down when facing away from
their destination. The bank runners pivot at the door to clear the posts.

The simulation can answer who is in a car, where they are and how they
are moving without loading SceneKit. Movement begins above 0.24 m/s and
returns to idle below 0.13 m/s. A pedestrian starts running above 2.4 m/s
and returns to walking at 2.1 m/s. These thresholds allow a brisk walk
while keeping all current patrols at walking pace. The player runs at up to
6.5 m/s. [Character cooking and playback](CHARACTERS.md) describes how
measured stride length and actor scale determine the animation rate.

[Headless checks](Tests/check.sh) cover blocked movement, gait thresholds,
reordered pedestrians, reaction priority, sustained contact, patrol resumption,
boarding, dropping off passengers and the flight circuit. The [character
review](Tests/PeopleReview.swift) also lets a reaction expire beyond the
64 m visibility limit and checks the rig when the actor returns.

## City data and rendering

See [Building Harbor District](CITY_GUIDE.md) for the generation rules,
reference studies, materials and verification steps for a new block.

The [re3 file loader](https://github.com/hottabxp/re3/blob/master/src/core/FileLoader.cpp#L80-L114)
reads model definitions (IDE), placements (IPL) and collision data (COL).
[Instance loading](https://github.com/hottabxp/re3/blob/master/src/core/FileLoader.cpp#L1480-L1529)
resolves a model ID, applies the placement and adds an entity to the world.
[World queries](https://github.com/hottabxp/re3/blob/master/src/core/World.cpp#L163-L228)
and the [renderer](https://git.shihaam.dev/archivemirrors/re3/src/commit/599164006a9e7eb7328fc194c9bae1acbb2c887d/src/render/Renderer.cpp)
use spatial sectors. [Streaming](https://github.com/hottabxp/re3/blob/master/src/core/Streaming.cpp#L682-L721)
manages requests for model resources. Visibility, detail selection and resource
residency are separate decisions.

Harbor reads two versioned files into one immutable
[CityLayout](Swift/DistrictDefinition.swift). [buildings.json](Data/buildings.json)
defines 46 combinations of kind, dimensions, height and material style.
[district.json](Data/district.json) places 59 instances by ID. Each carries
its own position, yaw in radians and seed for architectural variation.
A business references the placement and lists sign sides in local coordinates.
Changing array order preserves each building's appearance. Duplicate IDs,
missing references and unsupported rotations fail loading.

The [offline plan cooker](Tools/cook-building-plan.py) owns the nine block
recipes. It regenerates model definitions and their bindings, retaining
authored transforms, seeds, plantings, furnishings and businesses. Run
`python3 Games/HarborDistrict/Tools/cook-building-plan.py --check` to verify
the export. The game runs directly from the JSON. The regular road grid
still lives in Swift.

[Street furnishings](STREETS.md) use offsets from their block's north-west
road crossing. The loader checks all four footprint corners against the
same pavement outline used for rendering and foot height. It resolves
the offsets once. [StreetPropRenderer](Swift/StreetPropRenderer.swift)
and the collision index both take those resolved positions. Props with
a positive lift, such as a stacked crate, contribute no ground obstacle.

Moving or turning `r1c1.corner` carries the Mercer sign, porch, photo faces,
map outline, lighting samples and collision together. Yaw supports quarter
turns to keep every collision slab axis aligned. The
[facade cooker](Tools/cook-facades.py) and [renderer](Swift/PhotoFacade.swift)
use the same placement ID. [Placement tests](Tests/PlacementTests.swift)
exercise model reuse, the rotated walk-in doorway and overhead obstruction.
[CameraReview](Tests/CameraReview.swift) turns Mercer and East Port in
opposite directions and checks both levels of detail.

[CitySectors](Swift/CitySectors.swift) indexes each placement and ground
fixture in every 48 m cell touched by its bounds. A query visits a placement
only in the first cell shared by the two rectangles. This keeps all four
porch solids together. Ground clearance and photo sightlines consider
ground-level walls. The camera sweeps against the full volumes and the
aircraft checks lot height. All four queries use the same immutable index.
The entire district stays resident, including hidden geometry.

## Scene ownership

The engine creates the scene objects. CityRenderer sets the camera pose,
updates actors and markers, then asks WorldScene to update the scenery for
that camera. The following tree shows the important ownership boundaries.

```text
SceneKitRefresh.scene
  ├─ cameraNode                         engine object, game-controlled pose
  └─ localWorld
       ├─ ambient and directional lights
       ├─ CityRenderer moving root      people, vehicles, aircraft, markers
       └─ WorldScene.renderer.node      CityScenery, replaceable as a unit

HarborSession.hud                      SpriteKit overlay attached by Host
```

[CityScenery](Swift/CityScenery.swift) implements the shared
[WorldRenderer](../../Sources/World/World.h) protocol. It builds roads,
buildings, plants, street props and the runway. Swapping the provider
detaches that subtree while leaving the camera and moving actors in place.
[CameraReview](Tests/CameraReview.swift) exercises this boundary.

The static runway and moving trainer are a useful example. Both use
[AirfieldRenderer](Swift/AirfieldRenderer.swift) for geometry. The runway
belongs to CityScenery, the trainer belongs to CityRenderer, and the
simulation decides whether the trainer can land.

## Where to make a change

| Change | Start here | Check |
| --- | --- | --- |
| Device sampling or a new shared control | [Input](../../Sources/Input/Input.h) | [Engine checks](../../Tools/run-unit-checks.sh) |
| What a control means in Harbor | [HarborMode](Native/HarborMode.m) and [HarborSession](Swift/HarborSession.swift) | [Playthrough](Tests/Playthrough.swift) for the resulting intent |
| Mission completion or a new pedestrian reaction | [Mission](Swift/Mission.swift) and [World](Swift/World.swift) | [Playthrough](Tests/Playthrough.swift) and [PedestrianTests](Tests/PedestrianTests.swift) |
| A walk, idle or run take | [Motion set](Data/People/motions.json) and [character workflow](CHARACTERS.md) | [Package validator](Tests/check-mixamo-package.py) and [PeopleReview](Tests/PeopleReview.swift) |
| A building, storefront or street prop | [District data](Data/district.json), [facade workflow](FACADE_WORKFLOW.md) and [street guide](STREETS.md) | [PlacementTests](Tests/PlacementTests.swift), [SectorTests](Tests/SectorTests.swift) and [StreetPropsReview](Tests/StreetPropsReview.swift) |

Run `Games/HarborDistrict/Tests/check.sh` from the repository root for the
headless simulation suite. Run `./Tools/run-unit-checks.sh` for the shared
engine. The Metal reviews and profiler are separate manual checks.

## What limits city growth?

Run `Games/HarborDistrict/Tests/profile-city.sh` from the repository root.
Repeat with `--expanded` for four adjoining scenery roots. The optimized
Mac runs used 1280 × 720 offscreen Metal, 30 warmup frames per
route and 180 measured frames. Each cell gives the median of the per-run
percentiles across three processes for that configuration. Times include
command submission and waiting for completion. The profiler measures camera paths through the production
renderer with the simulation held still. These numbers exclude game ticks,
HUD composition and display scheduling.

| Route | Current district, render p50 / p95 | Four copies, render p50 / p95 |
| --- | ---: | ---: |
| Mercer | 2.76 / 4.07 ms | 2.84 / 4.36 ms |
| Clinic | 2.74 / 3.74 ms | 2.93 / 5.00 ms |
| Flyover at 60–85 m | 2.76 / 3.58 ms | 2.85 / 4.53 ms |

Median peak sampled process memory rose from 235 MiB (range 210–261)
to 362 MiB (307–499). Resident memory includes transient allocations
and does not measure total GPU memory. The extra roots build their own nodes
and meshes, may share cached images and add no extra actors. The camera
follows the same route through the first district. This tests the cost of
keeping scenery resident with many copies outside the view. It cannot
predict a street with four times as much visible geometry, the cost of new
textures, or a phone or Apple TV memory budget. Small timing differences
between runs are inconclusive.

## Further priorities

1. **Keep the current district resident.** Before adding districts, measure
   texture and mesh allocation separately. Share immutable materials and
   model geometry where placements have the same appearance. Keep local
   signage and baked occlusion per instance. If a target device runs short
   of memory, stream visual resources by sector while keeping collision
   and simulation available.
2. **Separate street topology from the grid.** The current square blocks
   work for this map. A second district with diagonal streets would need
   explicit road links, lane paths and pedestrian crossings. Start there
   before extending placement yaw beyond quarter turns. Camera clearance
   and flight queries would also need oriented collision shapes.
3. **Keep behavior in the game.** Add a new goal such as approaching a
   pickup point when a mission needs it. Keep arrival and cancellation in
   simulation tests. Reserve new one-shot takes for reactions that need
   distinct body motion. Preserve shared input, rendering and flight
   integration while each game owns its rules.

Use re3 as a behavioral reference. Keep Harbor's original data, models and
code. The re3 sources describe a reconstruction and do not establish an
open-source license for copying code or game assets.
