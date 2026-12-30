# Harbor District architecture

Harbor District runs inside the [shared FlightSim engine](../../ARCHITECTURE.md)
as a [native local mode](../../ARCHITECTURE.md#native-local-modes). The engine
creates the window, view, input system, SceneKit scene, camera and WorldScene.
The game runs a single-player simulation and presents it in that scene.
There is one authoritative Objective-C `HWorld` in the session. Harbor uses no
flight server, loopback connection, snapshots or client prediction.

## Startup

1. [game.json](game.json) marks Harbor as a development-only local game
   and selects [City](../../plugins/city/README.md), which depends on [Buildings](../../plugins/buildings/Buildings.mk).
   From the repository root, `make run-harbor-district` calls
   [build.sh](../../build.sh) with `run` to build `build/HarborDistrict.app`
   and start the game directly. Use `make macos GAME=harbor-district` to build only.
2. [HarborDistrictRegister](cgame/HMode.m) registers
   `HMode` by game name. The engine's [LocalHost](../../sources/app/Host.m)
   finds the class and asks SceneKitRefresh to create the local world.
3. [HMode](cgame/HMode.m) implements the Objective-C
   [LocalGameMode](../../sources/app/App.h) protocol. It maps platform
   controls to [HarborInput](cgame/Harbor.h) and creates the native
   [HSession](cgame/HSession.m).
4. The session creates [HWorld](cgame/HWorld.m), [HRenderer](cgame/HRenderer.m)
   and the [HUD controller](cgame/HPolygonHUD.m). The City plugin exposes the survey through
   [HCity](../../plugins/city/native/CityNative.h) and scene updates through
   [HCityPresentation](../../plugins/city/native/CityNative.h).
   If the city or mission data fails to load, HMode shows a localized
   error and leaves play controls disabled. On macOS an optional validated
   [quest pack](QUESTS.md) can prepend missions before the first tick.

The `review-session-startup` target runs the numerical and display sessions
in separate processes and compares 240 physics ticks byte for byte.
`SESSION_MEMORY` reports physical footprint and malloc bytes before startup,
after construction, after draining startup temporaries, after the ticks and
after release. Neither arm draws a frame. Use `first-display-memory` for
the desktop HUD and cooked stock tracks. The older `first-frame-memory`
probe uses a SpriteKit overlay.

## One frame

```text
FlightSim Host → HMode → HSession
                                ├─ simulate each fixed step
                                │    HarborInput → HWorld.tick
                                │               ├─ HCarPhysics → SCNPhysicsVehicle
                                │               ├─ HCity → CityMap
                                │               └─ mission events → HMissionLog
                                └─ present the resulting world and effects
                                     ├─ HRenderer → actors and camera
                                     │                   └─ HCityPresentation → WorldScene → LCCityScenery
                                     └─ HUD → display triangles on macOS
```

The host polls [Input](../../sources/input/Input.h) once per frame.
HMode maps sticks, mouse movement, pedals and button edges to the
current activity. HSession accepts up to 100 ms of elapsed time per
frame and advances `HWorld` in fixed 1/60 s steps. Held controls apply to
every step. Mouse deltas accumulate and actions latch until the first
step consumes them. A frame with no simulation step retains pending input.

After the last step, HSession updates the renderer once using the
total simulated time for this frame. It handles any photo capture and
refreshes the HUD. The Mac [triangle controller](cgame/HPolygonHUD.m)
draws the panel, markers, text and camera frame through the
[engine canvas](../../docs/rendering/final-drawable-hud.md). The radar
and [overview](cgame/HPolygonMap.m) share a [chart mesh](cgame/HPolygonChart.m).
[HHUD](cgame/HHUD.m) provides the legacy SpriteKit layout for the other
presenters and comparison reviews. Hints and notices use the [English catalog](strings/en.json).
Quest text comes from mission data. English is the only declared locale.

## Simulation and missions

[HWorld](cgame/HWorld.m) owns the player, pedestrians, cars,
camera intent, mission progress and clock. The simulation decides
who drives each car and which interactions are available. Occupancy uses
stable IDs so reordering actors cannot transfer a passenger,
route or reaction to another actor.

[HarborMission](cgame/HMission.m) decodes mission content and evaluates events against the current step. The progress cursor
is a value so the world can defer a passenger drop without advancing the step. For example, entering a car reports its ID. Arriving reports position,
vehicle occupancy, speed and passenger IDs. A step can therefore require
a particular passenger and a stopped car inside a zone. For a photo,
the simulation checks framing and visibility and reports the visible IDs.
Saving the image is a separate presentation effect. A failed PNG write
does not undo mission progress.

[Physical quest layers](QUESTS.md#physical-road-layers) use explicit terrain
or deck contact rather than a projected X/Z crossing. The city exposes strict
physical floor queries (no hidden open-cut survey bed or water fallback). The
world resolves authored spatial targets once, caching their exact heights by
immutable definition/option identity. The pure log checks planar/event rules
first, then asks the world for physical contact before committing an arrival,
press choice, load, or delivery visit. Ground contact uses the player's local
surface so slopes work; a deck arrival also needs the specified resolved
center's bounded elevation tolerance. The same validated floor drives the
world ring and visible GPS target. On-foot actor staging remains ground-only;
board/talk compare the actual player and actor floor before interacting.
[MissionLayerReview](tests/MissionLayerReview.m) uses the identical X/Z Summit
street/tunnel crossing to prove wrong-level rejection and the real detour.

The [Port Fortune campaign](data/maps/smena/missions.json) is authored alongside
the compiled map. District preparation leaves it in place. [HMissionLog](cgame/HMission.m)
stores the [timed route](QUESTS.md#timed-routes) deadline, visits, press choice
and loaded car with the cursor. [HWorld](cgame/HWorld.m) stages the
[exchange](SECOND_EDITION.md#6-in-the-same-frame) and checks the shutter
against the same window and sightlines as the HUD bracket. [HSession](cgame/HSession.m)
keeps the successful shot for the next front page.
The world checks expiry before accepting arrivals and releases pedestrian
references after their last mission (retaining actual riders). The HUD and
pedestrian schedule read the same simulation clock.

[HCheckpoint](cgame/HCheckpoint.m) writes a bounded versioned record keyed by
the canonical exact authored campaign and survey identity. HWorld emits a
snapshot only at a completed mission boundary, after staging the next step;
HSession owns persistence, not the simulation. The same strict validator
checks the candidate before writing and before cold restore: authored option
identities (including press/ending), physical ground/deck, oriented car body
against the city's collision barriers, relevant resident/vehicle identities
and references. No arbitrary in-progress timer, ambient fleet or raw photo
is serialized. A cold world reserves restored poses before seeding ordinary
traffic/public buses and rebuilding resident schedules from saved elapsed time.
Mac/iOS use atomic Application Support files; tvOS uses one bounded persistent
defaults record per campaign. Explicit map reset clears only that identity for
the next launch. [CheckpointTests](tests/CheckpointTests.m) exercises malformed
records, actual atomic replacement/failure and reset isolation; the native
[CheckpointWorldTests](tests/CheckpointWorldTests.m) restores the actual Cayo,
passenger, press, timed retry, deck and final free roam in disposable storage.
[CheckpointSessionReview](tests/CheckpointSessionReview.m) checks the real cold
camera/map and protected restart without touching the player's save.

[OpenRW’s script tracer](https://github.com/rwengine/openrw/wiki/Development#script-tracer)
tracks the thread, opcode and program counter. [re3’s script system](https://github.com/hottabxp/re3/blob/master/src/control/Script.cpp)
tracks mission failure and cleanup. Harbor has one local player and one active
objective, so an ordered array and a cursor cover the current missions.
Only the offline authoring tool evaluates JavaScript.

## Cars and street traffic

[CarPhysics](cgame/HPhysics.m) creates its SceneKit solver on the first
local body request. It retires outgoing vehicles before admitting their
replacements and skips empty simulation steps.
The game admits at most 12 chassis with four suspension rays each. The driven
vehicle and the vehicle used during a seat transition have first priority,
followed by contacts on the same road level and then nearby traffic. The
entry distance is 42 m plus half the vehicle length and 1.05 seconds of
travel at up to 30 m/s. Existing bodies get 16 m of exit margin and a 3 m
preference when the slots are full. A headless `SCNRenderer` advances
this local scene on the mission clock.

All drivers choose steering, engine force and braking from one snapshot.
Only route pairs within the combined 44 m look-ahead need conflict samples.
Outside the solver a bicycle model integrates speed and heading over the
distance allowed by the same stopping clearance. The route, stop schedule,
damage, occupants and deck stay on the original car. Reentry seeds a new
chassis from its current pose, forward speed and turn rate.

Beyond 42 m the display moves a routed vehicle as one rigid model. It uses
the lane's elevation and pitch on graded roads or one centre height on
ordinary ground. From 42 m to 30 m it smoothly blends in four tire contacts,
body tilt and suspension travel. The solver activates before that band so
the springs can settle. Driver and seat transitions retain full contact.
The player car enters the solver when the driver's hips reach the driver's seat
in [CarTransition](cgame/HTransition.m). A 120 kg driver brings
the car from 1,450 to 1,570 kg. Each body's front door hinge and seat
position anchor the entry and exit animations. The driver's center of mass
sits 14 cm above the seat, 0.84 m above the road in the original sedan. A one-time downward impulse models
the driver settling into the cushion at 1.35 m/s. The four spring and damper
rates and the available engine and brake forces stay fixed.

Each car keeps its suspension state by ID through the handoff to driving.
During exit the solver carries the 120 kg load until the driver leaves that seat.
The empty car inherits the compressed chassis pose
and velocity. The suspension rebounds under its own spring forces until
the exit finishes and the parked car leaves the solver. Only the driver
contributes to the load.

The solver runs on a level road plane. [HRenderer](cgame/HRenderer.m)
samples the street or bridge across all four tire treads and fits pitch and roll
to their heights. When a curb runs diagonally under the car, each hub takes up
the difference between the road plane and its contact point. Parked cars reuse
the resulting transform until they move. Both detail levels share the same
body pose. World handles broken windows and the choice of bridge deck.

[LCMetalFloorPans](../../plugins/city/metal/LCFloorPans.m) uses that pose and each
model's floor pan to shade the road under every loaded car. An 8 m grid
indexes the pans in a shared Metal texture. The road shader checks the
height and footprint of each candidate so a bridge car leaves the street
below it untouched. This contact shade is independent of the sun's shadow
map and the camera's distance to the car.

Before each step, CarPhysics brings nearby cars on the same road level
into contact with the driven car and any cars it has displaced. Parked
cars get dynamic chassis and roll against the parking brake until they
settle. Nearby walls, rails and street fixtures become static physics bodies
from district footprints within 6 m of a vehicle involved in contact.
The shared survey stores collision records as polygon slices with 32-bit
cell indices. A fixture index refers to the same fixture used by the game.
Only callers requesting building objects expand the compatibility view.
SceneKit resolves contact, sliding and
rotation. The bumper box sits at axle height below the center of mass,
so a frontal impact loads the front springs and lifts the rear.
Photos and catch-up frames use the last simulated pose.

[HCar traffic control](cgame/HTraffic.m) steers toward a point three metres
ahead on a rounded lane. It uses each model's wheelbase to choose the
steering angle. Traffic brakes on approach to bends and leaves space ahead
for the player and other cars. Before each physics step, [HWorld](cgame/HWorld.m)
records the fleet’s footprints and both current and predicted pedestrian
positions in reusable buffers, indexed in 32 m cells. Every driver reads the
same snapshot during that step. Lane prediction reuses a world-owned buffer
for moving cars. Each preview advances a local waypoint cursor without
moving the live patrol or copying its route state.
[TrafficTests](tests/TrafficTests.m) checks
complete laps, stopping clearance and acceleration after a stop.

The city cook keeps regional through routes separate from real curb-to-curb
journeys. Commuters hold destination-bay reservations, drive into the bay on
its fitted approach and choose another connected destination after a stay.
Through drivers change route only after leaving the map; the existing
regional density targets follow road activity and lane spacing.

For maps with weighted regional flows, a supplemental latent through pool
uses the same fitted routes, collision, physics and signals. Its capacity is
at most 48 additional identities and 320 through drivers in total, including
those temporarily offscreen. New bodies enter on clear, straight inbound
lanes 252–425 m from the observer, beyond the renderer's 205 m actor range.
They return to latent travel only at the map exit or beyond 480 m when their
upcoming route no longer approaches the district. The remaining journey time
and off-map dwell must elapse before reuse; car ID, model and damage persist.
The player's car is never recycled. Legacy maps and explicit test fleets
retain the original behavior. The native regression drives a streamed car
past the retirement ring and verifies its delayed reactivation.

Traffic throughput still depends on actual distinct lanes and signal phases.
For example, the current junction near (-120, 0) has six stages, including
three almost identical westbound-to-southbound commuter turns in separate
stages. This can hold a shared lane through most of a roughly 140 s cycle.
The follow-up in [issue #55](https://github.com/corepunch/flightsim/issues/55)
is to deduplicate movements by real incoming/outgoing lanes, share a physical
stop line where appropriate, and allocate signal phases to genuine crossing
conflicts before further increasing population. Actor streaming does not
create new lane capacity.

### Car damage

[CarDamage](cgame/HDamage.m) stores all lasting damage in one `uint32_t`.
Serialize `car.damage.rawValue` or encode `car.damage` directly with Codable.
Restore with `CarDamage(rawValue:word)`. Zero is undamaged. Each perimeter field
uses three bits and saturates at seven. Bits 30 and 31 store roof crush
from zero through three. Older words with both bits clear retain their shape.

| Bit offsets | Zones in order |
|---|---|
| 0, 3, 6 | Nose center, left front corner, right front corner |
| 9, 12, 15 | Tail center, left rear corner, right rear corner |
| 18, 21, 24, 27 | Front left, front right, rear left and rear right doors |
| 30 | Roof |

CarPhysics groups the strongest face's contacts per chassis per step. The
change in velocity along its normal determines severity. Changes below
2.7 m/s leave paintwork intact. The contact center in the car's local frame
selects the zone. A parked car can take damage from a sideways impact.
The upward change in speed during an inverted road contact crushes the
roof. The roof skin, glass, pillars and police beacon move together.

[VehicleDent](cgame/HVehicleDamage.m) bends both detail levels from the
original mesh on a state change. At four, a fitted panel pops ajar. At seven
it comes off. A fender hit can buckle the hood up to six. Only a second
frontal impact of at least 9.6 m/s with the nose already at five or six
can tear it from the hinges at the windshield. A body with no hinge
there still dents. [VehicleArt](cgame/HVehicleArt.m) hands the released
triangles to a short-lived visual effect only on live transitions. Restoring
a streamed vehicle only needs the word. Damage leaves the chassis collider,
steering and engine unchanged.

The same word controls [scrapes and glass cracks](VEHICLES.md#impact-marks).
A front or rear impact cracks the corresponding screen from level three.
A corner strike concentrates the cracks on that side. A crushed roof can
stress both screens. These effects need no hit positions or extra save data.

[Marcis's devlog](https://www.youtube.com/watch?v=UhgDqx4a2E8) describes
layering morph targets and shader offsets. [Realistic Car Controller](https://www.bonecrackergames.com/demos/RCC/NEW4/HTML/12_DamageSystem.html)
describes local vertex displacement and detachable parts. Harbor uses
the existing panel cuts and derives their shape from the zones so clients
can reconstruct a car without a history of hits. The separation between
panel state and flying debris follows the [Multi Theft Auto door states](https://wiki.multitheftauto.com/wiki/SetVehicleDoorState).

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
| What is the goal? | [CPed](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.h#L373-L407) stores an objective, targets, current and previous states, movement state and animation group. | [HMissionLog](cgame/HMission.m) tracks the player's mission. A pedestrian or car can wait or follow a [patrol](cgame/Harbor.h). A patrol carries the route, pace and next waypoint. NPC reactions leave the waypoint intact. |
| What is happening? | [SetMoveAnim](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.cpp#L485-L566) checks control and movement state before selecting a group animation. | [HPerson](cgame/HPerson.m) owns one activity, on foot, driving a specific car, riding in one or piloting. It derives idle, walk and run from actual travel with separate start and stop thresholds. Boarding clears the gait. |
| What should play? | [CAnimManager](https://github.com/hottabxp/re3/blob/master/src/animation/AnimManager.cpp#L648-L740) resolves group and animation IDs, synchronizes movement and distinguishes partial and full-body blends. | [HCharacterRoster](cgame/HMotion.m) reads the [cast](data/characters/cast.json). [HCharacterVisualLibrary](cgame/HCharacterVisual.m) validates the pinned pack. [SkeletalCharacterMotion](../../sources/skeletal/SkeletalCharacterMotion.m) advances distance, contact phases and action time for each actor. |
| How does a reaction end? | [PedFight](https://github.com/hottabxp/re3/blob/master/src/peds/PedFight.cpp#L1536-L1576) handles a reaction and can request a fall with a directional animation. [SetFall](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.cpp#L4754-L4798) sets pedestrian state, starts a blend and schedules recovery. The gameplay and clip calls coexist. | The simulation pauses route following, stops movement and tracks the player for 0.8 s after contact or 1.15 s during conversation. Talking takes priority. Boarding cancels a reaction. The simulation turns the pedestrian back toward the route or original idle heading. The renderer plays the normal idle take. |

Pedestrians turn along the shortest arc at up to five radians per second.
Walkers start turning before a corner and slow down when facing away from
their destination.

The simulation can answer who is in a car, where they are and how they
are moving without loading SceneKit. Movement begins above 0.24 m/s and
returns to idle below 0.13 m/s. A pedestrian starts running above 2.4 m/s
and returns to walking at 2.1 m/s. These thresholds allow a brisk walk
while keeping all current patrols at walking pace. The player runs at up to
6.5 m/s. [Character cooking and playback](CHARACTERS.md) describes how
measured stride length and distance travelled determine the animation rate.

[HRenderer](cgame/HRenderer.m) advances character clocks every frame.
It updates a posed mesh when the body or its directional shadow can enter the
camera view. The city supplies the current sun ray. A photo uses the wider
of the display and saved photo views. [CrowdReview](tests/CrowdReview.m)
checks hidden mesh reuse, reentry and shadow coverage with `--visibility-only`.

[Headless checks](tests/check.sh) cover character scale and bone ownership,
interrupted animation blends, culling, jump and door poses, punch recovery,
blocked movement, gait thresholds,
reordered pedestrians, reaction priority, sustained contact, patrol resumption,
boarding, dropping off passengers and photo objectives. [Harbor CI](../../.github/workflows/harbor-city.yml)
runs `character-animation-core` with synthetic fixtures and the tracked cast metadata.
The [full local check](CHARACTERS.md#verification) adds playback with the installed private cast.
The [native pack review](tests/CharacterPackReview.m)
checks both patrol families, native jump timing and the release of character resources between sessions.

## Authoring tools

[City tools](../../plugins/city/tools) and their [checks](../../plugins/city/tests)
live with the renderer. Harbor keeps [actor and quest tools](Tools) and
[simulation checks](Tests). Commands below start in `games/harbor-district`.

| Content | Entry point | Check |
| --- | --- | --- |
| Characters, clothing and motion | [BaseMesh roster](CHARACTERS.md) restores the pinned owner-local pack with `make characters BASEMESH_ROOT=...`. For an upstream export run `cd ~/Desktop/basemesh && FLIGHTSIM_ROOT=/path/to/engine make pack`. | [CharacterPackReview](tests/CharacterPackReview.m), [simulation and district](tests/check.sh) |
| Street furniture, foliage and piers | [Props/pack_street_props.py](../../plugins/city/tools/props/pack_street_props.py) and the other mesh packers read [Scener prefabs](../../plugins/city/tools/scener/prefabs). | [check-prop-bakes.py](../../plugins/city/tests/check-prop-bakes.py) |
| Facades and ground textures | [Textures](../../plugins/city/tools/textures) contains the [door packer](../../plugins/city/tools/textures/pack-doors.py), [sheet importer](../../plugins/city/tools/textures/import-building-sheets.py) and [street surfaces](../../plugins/city/tools/textures/cook-street-block.py). | `tests/check.sh assets` for façade art, `tests/check.sh survey` for terrain |
| Building sheets and resolution | [pack](../../plugins/city/tools/textures/pack-building-facades.py) splits [source sheets](../../plugins/buildings/art/building-sheets) and writes [catalog.json](../../plugins/buildings/textures/catalog.json). [LCBuildingTextureFile](../../plugins/buildings/src/LCArchitecture.m) fixes the building texture directory. | `tests/check.sh assets` |
| Cars, buses and trains | [vehicles/cook-vehicles.py](tools/vehicles/cook-vehicles.py) reads [lineup profiles](tools/vehicles/vehicle-source/Lineup.json). | Run `python3 -B tests/check-panel-sedan.py` with the same Python as [cook-vehicles.sh](tools/vehicles/cook-vehicles.sh). |
| Quest packs | [quests/cook-quests.sh](tools/quests/cook-quests.sh) compiles [quest scripts](QUESTS.md). | [check-quest-authoring.sh](tests/check-quest-authoring.sh) |
| Terrain, streets, buildings and rail | [Smena.json](maps/Smena.json) feeds [district.cook](../../plugins/city/tools/city/district.py). | [Small geometry cases](../../plugins/city/tests/check-survey-square.py) and `tests/check.sh district` |

Keep inspection scripts outside [city](../../plugins/city/tools/city). The map build tracks
Python files there as inputs, so changing a viewer would invalidate maps.

## Building generation

Start with the row for the requested change. The Python compiler decides what exists.
[LCBuildingGenerate](../../plugins/buildings/src/LCBuildingGenerator.m) is the
headless building mesh API. Pass decoded [LCRegionalBuilding](../../plugins/buildings/src/LCRegionalPlans.m)
plans and either `detail:` for the whole batch or `levels:` with one detail
per plan. Optional `broken:` and `garages:` inputs describe damaged panes
and garage clearance. The output contains optional shell, upper, street and balcony
meshes. [BuildingTests](tests/BuildingTests.m) exercises the same API as
[LCCityScenery](../../plugins/city/render/CityMapRenderer.m) without loading SceneKit.
The standalone catalogue and the district both call this generator.
[LCPlateSurface and LCUpperPhotoSurface](../../plugins/buildings/src/LCPlate.m)
fit openings to walls. At Flat detail, intact upper windows share the facade
quad when UVs and lighting allow. The game tracks hits on measured bays in
[LCCityMap.strike](../../plugins/city/src/CityMap.m).
[Deck and wall exposure](../../plugins/buildings/src/LCRoof.m)
build decks and split window courses at blind bands. [BuildingRoofs](../../plugins/buildings/src/LCRoof.m) supplies
roof finishes, placement and capped parapets along exposed flat roof edges. [LCLayoutStoreys](../../plugins/buildings/src/LCBuilding.h)
keeps the ground floor and upper bands within the surveyed height.
[GarageRenderer](../../plugins/city/render/GarageRenderer.m) passes the simulation's lift
fraction to [LCRollingShutter.setOpen](../../plugins/buildings/src/LCRollingShutter.m).

| Change | Entry point |
| --- | --- |
| Missing shop or wrong wall | [street_businesses](../../plugins/city/tools/city/buildings/premises.py), [retail rules](../../plugins/city/tools/city/buildings/facades.py) |
| Door positions, shop bays | [frontage](../../plugins/city/tools/city/buildings/compiler.py), [street_plan](../../plugins/city/tools/city/buildings/architecture.py) |
| First floor, shops, entrances and shutters | [LCStreetTiles and LCGroundFront](../../plugins/buildings/src/LCStorefrontPhoto.m) fit whole shop photographs and use the [catalogue](../../plugins/buildings/textures/catalog.json) window grids and door atlas on non-retail sides. |
| Wide buildings, footprint splits, party walls | [BuildingCompiler.lots and build_lot](../../plugins/city/tools/city/buildings/compiler.py) |
| Balcony boxes | [LCBalcony](../../plugins/buildings/src/LCBalcony.m) builds five exposed faces at each surveyed door threshold at every LOD. [LCSceneInstallBuilding](../../plugins/buildings/scene-kit/LCSceneMesh.m) binds one concrete material. Check with `tests/check.sh geometry`. |
| Upper floors, hotel façades, LOD | [upperFloors](../../plugins/buildings/src/LCBuildingGenerator.m), [PhotoElevation](../../plugins/buildings/src/LCPhotoElevation.m), [LCPhotoRecordPlate](../../plugins/buildings/src/LCPlate.m) |
| Tileable façade selection and window alignment | [FacadeImage and FacadeFit](../../plugins/buildings/src/LCArchitecture.m), [StorefrontPhoto](../../plugins/buildings/src/LCStorefrontPhoto.m), [façade workflow](FACADE_WORKFLOW.md) |
| Shared panels and contact shading | [facadePanel, shade, finishWall](../../plugins/buildings/src/LCWallMesh.m) |
| Parking decks | [parkingBays and parkingColumns](../../plugins/buildings/src/LCParking.m) |

For a screenshot, check the map used by that build. The Mac app reads
`build/HarborDistrict.app/Contents/Resources/games/harbor-district/data/maps/<city>/buildings.plan`
through [RegionalPlans](../../plugins/buildings/src/LCRegionalPlans.m). A separate playable cache
can be older. Compare the relevant wall with the district plan before changing placement.
For mesh edits run `games/harbor-district/tests/check.sh buildings` from the root.
[City.mk](../../plugins/city/City.mk) supplies the survey sources to [Checks.mk](tests/Checks.mk).

## City data and rendering

[Smena.json](maps/Smena.json) defines Port Fortune, with a retained authored core and seeded outer neighbourhoods.
The [plan format](STREETS.md) documents the coordinate frame and dimensions.
[prepare_cities.prepare](../../plugins/city/tools/prepare_cities.py) checks source and output
digests before running [cook.py](../../plugins/city/tools/cook.py). Generation writes a staging
directory and installs the complete set in `data/maps/smena`.
[HarborData](cgame/HData.m) loads that directory or the
compiled map selected by `cl_harborMap`. `HarborData.dataDirectories` searches the
bundle by game ID and the checkout by its kebab-case folder name.
It passes those roots, the map directory and garage plans to
[CityResources.select](../../plugins/city/src/CityMap.m) before loading the city.
[HRenderer](cgame/HRenderer.m) supplies the camera, vehicle poses,
shutter lifts and window damage to [HCityPresentation](../../plugins/city/native/CityPresentation.m).
Harbor opts in with `presentation.metalCity` in [game.json](game.json).
[LCMetalCity](../../plugins/city/metal/LCMetalCity.m) owns outdoor drawing.
It selects cells, builds visible houses and roads from plans, streams
texture mip levels and draws the moving trains, shutters, lights, signals
and glass. Changing a window retires only its building's mesh. The survey
retains collisions, simulation and damage independently of visual demand.
The [offline cooker](../../plugins/city/tools/metal/stage.py) converts the
authored materials and reusable rigid geometry into a map-specific pack.
It also compiles the shaders for the target SDK. The desktop and mobile
games exclude the SceneKit city provider. The review executable can link
it as a matched control.

[WorldScene](../../sources/world/World.m) encodes the outdoor color and
reverse-Z depth before SceneKit draws moving actors and effects on the
same attachments. Characters skin on the display queue from the pinned
[compact animation pack](CHARACTERS.md). Their position buffers and the
vehicles also feed the Metal sun map. The frame ends with the HUD.
Photo mode uses the world and actor passes without the HUD, filters four
samples per pixel in linear light and releases its temporary targets.
Entering a public interior retires the outdoor world. The BSP renderer
and the restored city each take the same WorldScene slot.

The default view covers 525 m with one 1536 × 1536 sun map over 84 m.
`presentation.cityViewMetres` sets the default on every client.
`CITY_VIEW_METRES` overrides it once at startup. Distances from 96 to
525 m scale the fog, building LOD and 100 m cell demand. A 100 m view
keeps a 3 × 3 window of base and detail cells. At 125 m or less the sun
map is 768 × 768 over 42 m. Texture demand follows projected size.
Traffic and missions continue across the entire survey.

Build with `GAME=harbor-district ./build.sh`. With `CITY_VIEW_METRES`
unset, run `make -f games/harbor-district/tests/Checks.mk first-display-memory`.
The startup receipt records the distance and shadow settings in `cityView`.
Use `first-compact-display-memory` for the separate 100 m configuration.

Run `make -f games/harbor-district/tests/Checks.mk display-cycle-memory`
to check the full Smena view across two loads in the same process. At
noon the test holds the simulation still and turns the camera in four
90° steps. Each view completes twelve GPU frames without reading pixels
back. The test checks that the session, world, scene, character library
and renderers are released after each load. The display queue skins the
characters from the [installed compact release](CHARACTERS.md).
The `roster` record identifies the selected source and appearance count.
The two `resident-stages.plist` files under
`build/HarborChecks/DisplayCycle/` record bytes at startup, at each turn
and after teardown. The console prints decimal MB. Physical footprint,
live heap and Metal allocation counters overlap.

Run `make -j3 -f games/harbor-district/tests/Checks.mk actor-memory` for the
[actor cost comparison](tests/actor_memory.py). Each round launches four
optimized processes with the same player, simulation, outdoor scene,
shadows and triangle HUD. The review-only `HARBOR_OMIT` mask selects which
car and non-player models to mount. Civilian seat occupants need both
groups. The receipt includes their peak count so a busy crossing can be
distinguished from a purely on-foot sample. Each process completes twelve
warm-up frames, advances the game for 120 ticks while turning 360 degrees,
then checks that the session and renderers are released. The runner compares
the camera path and initial and final world traces and checks mounted models.

The `actor-comparison` target interleaves those cases with the original
SceneKit city. Both arms load the same compact cast. Use `actor-frames`
with `hour=12 weather=clear` to capture matching images separately.
`display-interior-memory` walks through the hotel, checks the frozen
street state on return and takes a HUD-free photo after sampling.

The [frame comparison](tests/actor_frames.py) checks for matching world
state, cameras, actor counts and lighting configuration before measuring
RGB error. Under
`build/HarborChecks/ActorStudy/results/game/`, `actors.json` covers the
game, `scene.json` the reference and `metal-minus-scene.json` the paired
differences. Each arm measures a separate cold load of the shared cast.
The player needs that library even with no NPCs present. Four rounds
balance the order of the four cases. Set `actor_rounds=8` for two blocks.
Compare sampled peak footprint, live heap and device allocations separately.
Frame time includes the tick and GPU completion. Draw GPU time includes
visibility, the city, actors and HUD. Character skinning runs on an earlier
command buffer. The node census runs after the measured frames and
includes hidden levels of detail.

#### Rail authoring and the SceneKit reference

The [rail steelwork builder](../../plugins/city/render/RailSteelwork.m)
keeps a spatial index of shared construction patterns. Each 16-byte run
records the pattern, first sample, step and count for up to 16 placements.
[The track builder](../../plugins/city/render/ElevatedRailRenderer.m)
samples sleepers and braces by distance along the path. Deck plates follow
the mitred cross-sections at survey points. A station uses one pattern,
including its repeated guardrails, canopy frames and stairs.

On a load, the CPU replays the required runs in survey order, once per
batch of 40 m sections. The temporary member arrays also supply nearby
occluders, then retire. Each 2 m lighting bin holds 32-bit references to
the transform table for that build. The camera range includes 42 m of
shadow margin and 8 m of movement. Unloading adds another 40 m of
hysteresis. Trains, clearance volumes, station access and street collision
stay independent of mesh residency. The
[station review](../../plugins/city/tests/MarketRailAccessReview.m)
compares the full and streamed line and a curved fixture, including
section reload, shading, triangle queries and camera coverage.

The [Metal instance pass](../../plugins/city/render/RailInstances.metal)
runs at section load. Each temporary 96-byte instance describes one beam,
support or other member. The vertex function reconstructs the face grid
and blends the two end frames of each mitred strip. Equal vertex counts
share an instanced draw. Each member writes its own range in survey order,
preserving triangle IDs even when the draws run in a different order.
One command buffer completes before CPU contact lighting and publication.
The resulting position and UV buffer remains pickable for that section.
SceneKit draws the finished, indexed sections in its color and shadow
passes. The separate ground shade map uses one instanced triangle draw
for the line's cover volumes and the existing tent filter. If the compiled
library or the required buffers are unavailable, the CPU builds the same
geometry and coverage. Gameplay animates the cooked sections with
[LCMetalMotion](../../plugins/city/metal/LCMotion.m).

#### Ground and street generation

[district.terrain](../../plugins/city/tools/city/district.py) samples a rectangular height map
every five metres. `streets` splits intersecting axes, sweeps each profile
and subtracts asphalt from all sidewalks and paths. [driveway_ramps](../../plugins/city/tools/city/streets/driveways.py)
joins adjacent curb cuts. [round_corners](../../plugins/city/tools/city/streets/pavement.py)
fits arcs between the cuts and shares the new boundary between asphalt
and sidewalk. [write_terrain](../../plugins/city/tools/city/terrain/mesh.py) stores
the ground and surface contours together. VTP4 includes left and right sidewalk
widths on each [RoadWear](../../plugins/city/tools/city/streets/wear.py) axis.
[RoadHardware](../../plugins/city/tools/city/streets/hardware.py) adds photographed
sewer and storm-drain rectangles after actual road markings and curb cuts are
known. The same near-detail `LCRoadStamp` clipper fits them to the surface
triangles; neither terrain nor collision is replaced.
[TerrainPlan](../../plugins/city/src/TerrainPlan.m) uses the same relief on both sides of
each curb. The 32-cell physics cache keeps immutable triangles and a local
contact index with one, two or four bytes per face reference. Only contact
queries build the index. Quay walls use the same height lookup with temporary
indices local to one mesh job, so coastal streaming cannot evict physics
contacts. The eight-entry decode cache shares triangles with
physics and supplies lighting, road signs and markings to mesh workers.
[CityBatch.walkVertex](../../plugins/buildings/src/LCMesh.m) fits the width once
and [CoastRenderer.sidewalk](../../plugins/city/render/CityMapRenderer.m) repeats the photograph
along the street. The profile fixes the sidewalk width.
[path_sidewalks](../../plugins/city/tools/city/streets/pavement.py) adds
aprons and links along cross-block paths. `furnish_paths`
places trees on open ground and adds paved pads for benches and lamps.
[plant_lawns](../../plugins/city/tools/city/district.py) fills open ground in
nonindustrial blocks and plants trees on lawns and in parks. The generator
reserves fixture and tree footprints before building pedestrian routes.
The terrain compiler stores lawns in material slot 71 at ground level.
Raised walks expose a concrete curb on their outer boundary.
[LCCurbEdges boundaryFromRaisedFaces](../../plugins/city/src/FootwayEdges.m)
splits a longer raised edge at a vertex that lies on it, so a grid line and
the contour pieces that share it cancel. A temporary word index tracks each undirected
segment and its surviving direction. For sidewalk queries the directed
edge masks and 10 m spatial bins preserve survey order at equal distances.
[StreetBlockRenderer](../../plugins/city/render/StreetBlockRenderer.m)
uses the land cover mask for contact shading on these lawns. Older maps
still use the blended ground material in slot 0.
[write_props](../../plugins/city/tools/city/output.py)
adds the local height and ramp rise to street fixtures.

[district.frontages](../../plugins/city/tools/city/district.py) fits each district’s ordered lot
forms to directed street rows. For adjoining lots,
[street_edges and fit_lot](../../plugins/city/tools/city/buildings/parcels.py)
extend fronts and street-facing ends to the inner sidewalk boundary before
doors, collision and façades are placed. The row shares corner vertices before grid rounding.
A zero gap shares the party wall. About one joint in eight leaves a 1.4 m
slot, and [alley_bins](../../plugins/city/tools/city/streets/fixtures.py) places a waste bin there.
`buildings` checks the rows and explicit buildings against each other, parks
and public surfaces. It places shops just inside the entrance wall. [DistrictBuildings](../../plugins/city/tools/city/buildings/facades.py)
supplies the wall finish, lobby and retail records for [BuildingCompiler](../../plugins/city/tools/city/buildings/compiler.py).
[LCRegionalBuilding](../../plugins/buildings/src/LCRegionalPlans.m) reads the optional VBP6
roof (bit 5) and façade (bit 6) in that order. The façade owns the main
front’s tenants. [BuildingRoofs](../../plugins/buildings/src/LCRoof.m) uses the
roof triangles and finish independently of the storefronts.
[Building uses](BUILDING_TYPES.md) lists the available classes.

[play](../../plugins/city/tools/city/play.py) derives road markings, [through routes and walks](../../plugins/city/tools/city/traffic/routes.py),
[signals](../../plugins/city/tools/city/traffic/signals.py), [parking](../../plugins/city/tools/city/traffic/parking.py)
and the player start. The first stall in `activity.json` belongs to the starter car.
[HWorld population](cgame/HWorld.m) streams walkers and cars near the player.
[LCCityMap](../../plugins/city/src/CityMap.m) loads collision geometry and routes.
Route parsing, collision solids and fixtures release temporary objects
before loading the next store. Local crossing validation reads the packed
route points directly and drains surface probes after each crossing.

[HWalkNetwork](cgame/HPedestrians.m) stores each directed edge in eight
bytes. Ordinary edges keep their float cost inline. Both directions of a
crossing share its ID and cost. A* records the incoming edge, recovers
its origin from the adjacency offsets on the chosen route and reuses the
finished queue for the reverse path. The cooked map format is unchanged.

The network computes walking distances to each
served bus stop up to 215 m. It retains reachable costs rounded up to
centimetres. A mask per 32 nodes and the index of its first cost allow
constant-time reads with a population count. Dense rows keep one 16-bit
cost per node when that takes less space or ties. Both layouts use the
same unreachable marker at lookup and leave the cooked graph unchanged.

[Navigation graph](../../plugins/city/tools/city/traffic/navigation.py) is an
optional compact key in that same `routes.json`: directed ordinary street
sections, authored transport joins/lane-group centers, elevation samples,
posted/design speed, and legal turn indices. A projected crossing is not an
intersection. Only the explicitly annotated named street endpoint, matching
height and direction, joins a ramp. No giant source map is shipped. The
[city planner](../../plugins/city/src/CityNavigation.m) validates indices,
geometric/elevation joins and bounds; a bounded decrease-key heap finds
shortest estimated road time between nearby reachable *partial* directed
edges. It returns measured path distance, road-speed estimate, access gaps
and destination layer. This is display guidance on the road corridor, never
an NPC vehicle path, player autopilot, pedestrian path or mission event.
[HNavigationGuide](cgame/HNavigationGuide.m) caches the route until destination,
vehicle heading, layer or meaningful position changes, clearing it immediately
when the objective is hidden or completed. [HWorld](cgame/HWorld.m) supplies
the elevation only for an already-visible target. Manual pins without a road
show no invented straight-line route. Audit with `plugins/city/tests/check-navigation.py`
using the city cook Python environment, and run the native
`NavigationRouteReview` and `NavigationReview` review targets for real
layered routes, hidden objectives, map/radar projection and captures.

[elevated_line](../../plugins/city/tools/city/traffic/rail.py) offsets two tracks from a named
street, fits stairs and places pairs of supports along the road. It reserves
the entire approach to each garage. [ElevatedRail.columns](../../plugins/city/src/CityMap.m)
adds supports and stair flights to collision. [ElevatedRailRenderer.update](../../plugins/city/render/ElevatedRailRenderer.m)
moves the trains. The [district review](../../plugins/city/tests/SurveyReview.m) accepts a
compiled map path followed by `--drive` for rail contact, traffic, boarding
and garage manoeuvres. Image modes take `--streets`, `--garages` or
`--facade-cuts` followed by an existing output directory.

For **ground floors and hotel façades**, [LCBuildingWall.hasBase](../../plugins/buildings/src/LCRegionalPlans.m)
selects the street storey. [RegionalBuilding.floorBase and floorIndex](../../plugins/buildings/src/LCRegionalPlans.m)
share the street ceiling and upper spacing across the mesh and glazing hits.
A flush frontage can gain up to 1.25 m at street level from the upper floors,
keeping at least 2.69 m per upper storey and the planned roof height.
Parking decks, recessed walks and elevated connections keep their fixed grid.

[PhotoElevation](../../plugins/buildings/src/LCPhotoElevation.m) places each
photograph on the storeys it contains, at that photograph's pixel aspect.
The next plate in the series continues along the wall, and the same plate
stacks so the bays stay in column. A short top band keeps whole photographed
floors, with the top of the picture on the roof. Plates that change the bay
spacing replace the full source grid. A short horizontal remainder is cropped.
A wall narrower than one photograph keeps that crop over the windows.
[LCBuildingWallWindow](../../plugins/buildings/src/LCPhotoElevation.m)
looks up the measured openings from the same plate for hit tests.
Check with `tests/check.sh buildings` and compare the panes at close, flat and skyline detail.
[LCBuildingWall](../../plugins/buildings/src/LCRegionalPlans.m) identifies the
primary street frontage, surveyed tenants and other public faces.
[DistrictBuildings.public_fronts](../../plugins/city/tools/city/buildings/facades.py)
includes paved street corners and exposed walls facing an authored path.
These faces receive shop photos and upper windows.
[DistrictBuildings.side_windows](../../plugins/city/tools/city/buildings/facades.py)
also glazes a wall that reaches a road or a path before another building.
[LCUpperFloors](../../plugins/buildings/src/LCBuildingGenerator.m) and glass hit tests
use the same window runs on secondary walls at every detail level. A shared
party wall stays masonry. Service doors and shutters keep their measured positions.

For **ground-floor storefronts**, [LCStreetTiles](../../plugins/buildings/src/LCStorefrontPhoto.m)
uses tenant boundaries and trades to select complete [street photographs](art/storefronts/README.md).
The full image runs from street level to the first ceiling at every detail level.
Adjacent photos share the width adjustment. The district compiler checks
for pavement reaching a second curb along the exposed side of a convex corner.
The corner shop keeps its photo, width where space permits, and sign depth on
the adjoining street. The two metal bodies meet at a miter. A different
tenant can start farther along the second face when there is room. Both faces
stay flush at that joint. Elsewhere, public shop rows can project
35–65 cm from the building. [LCPlateFeatureSign](../../plugins/buildings/src/LCPlate.m)
uses one measured rectangle for the projecting board and the artwork on its face.
The [packer](../../plugins/city/tools/textures/pack-building-facades.py)
samples the fascia perimeter for the paint color. The viewer and district
share [three metal finishes](../../plugins/buildings/src/LCPalette.m).
Vertex colors carry the paint and shading on the top, underside and ends.
Blank panels receive lettering during packing. The board and the wall
sample the same finished photograph.
Service doors and shutters have their own photos. A moving garage gate still belongs to [GarageRenderer](../../plugins/city/render/GarageRenderer.m).

[LCBuildingWallWindow](../../plugins/buildings/src/LCPhotoElevation.m) maps each
photo’s display rectangle onto the shop face for glass hits.
[CityMap](../../plugins/city/src/CityMap.m) uses the same projection for collision and glass strikes. Only damage splits
the image into pieces. [GlassTests](tests/GlassTests.m) checks strikes, vehicle
impacts and persistence. Run `tests/check.sh buildings assets` for the mesh,
gameplay and catalogue checks.

For **façade panels and recessed windows**, [LCPlateSurface](../../plugins/buildings/src/LCPlate.m)
cuts the photograph around the catalogue rectangles. [ElevationBuilder.lining](../../plugins/buildings/src/LCOpenings.m)
closes all four sides of a recess. [LCRevealBounds](../../plugins/buildings/src/LCPlate.m)
extends a narrow strip of the photographed trim through the recess, limited
by the wall edge and nearby openings. Glass hits use the same measured depth.

For **building façade textures**, [LCPhotoRecord.records](../../plugins/buildings/src/LCPhotoRecord.m)
reads [the shared catalogue](../../plugins/buildings/textures/catalog.json).
[Photo records](../../plugins/buildings/art/building-sheets/photo-records.json)
supply all façade and storefront mappings. [LCFittedFacades](../../plugins/buildings/src/LCArchitecture.m)
selects the repeating grids for paired wall and glazing materials.
[PhotoElevation](../../plugins/buildings/src/LCPhotoElevation.m) matches an upper,
office or tower front to a surveyed span. [CityMaterials.palette](../../plugins/city/render/CityMaterials.m)
binds the [viewer material](../../plugins/buildings/src/LCTextureCatalog.m) with clamped UVs.
[LCPhotoRecordPlate](../../plugins/buildings/src/LCPlate.m) maps the whole photo
and its measured openings to wall coordinates. Each cut and surviving pane
keeps the original UV transform. The skyline uses one quad per exposure.
[BuildingTests](tests/BuildingTests.m) checks coverage, damage and detail transitions.

For **street bays and roof details**, [LCBuildingTextureFile](../../plugins/buildings/src/LCArchitecture.m)
resolves [building textures](../../plugins/buildings/textures), including the six reflection
faces used by [WindowGlass](../../plugins/city/render/CityMaterials.m).
On macOS, [the city photo cooker](../../plugins/city/tools/photo_blocks.py)
builds one optional `data/city-photos.bin` for all districts, independently
of terrain cooking. The little-endian BCP2 directory adds a 32-bit codec
number to each BCP1 record. The loader also accepts the original BC1-only
directory. Each entry keeps its original resolution and a linear-light mip
chain. Only upright, opaque, unprofiled RGB sources up to 512 pixels with
block-aligned dimensions are eligible.

BC1 admits a full-size RMS error of at most 10 RGB byte values, with at
most 1% of channels off by more than 40. For photos that fail this test,
the cooker tries opaque BC7 partitions. The full-size BC7 limits are 5
and 0.1%, and every smaller mip must pass the 10 and 1% limits. The
cooker verifies opaque alpha throughout. Unsupported devices, rejected
photos and invalid ranges use the original image path.

The palette maps the file read-only and shares a live Metal texture by
name. Fitted photos bind the selected texture directly to avoid eager
JPEG decoding. Calibrated elevations still validate the source raster and
backdrop before using a cooked chain. Repaired photos keep the processed
raster. Opaque 8-bit sRGB masonry crops with integral pixel bounds can own
their small pixel region independently of the source photograph.

When the first terrain window is ready on macOS, the city renderer asks
malloc to release idle builder pages with a 16 MiB target. The
request is process-wide and the allocator decides how much to return.
The same request runs between disjoint windows. Ordinary turns and
overlapping streaming updates leave the allocator alone.

Run `tests/check.sh assets` to verify the photographs, measured marks, sheet
padding and seams. See [building sheets](FACADES.md#harbor-district-building-sheets).

[NearbyRoofs.facing](../../plugins/city/tools/city/buildings/compiler.py) checks the finished
lots across narrow alleys. Bit 7 of the wall kind marks a float roof height
immediately after the four light samples. [Wall.roofBand](../../plugins/buildings/src/LCRegionalPlans.m)
reserves the same masonry rows for rendering and window hits at every detail level.
[LCBuildingWallMural](../../plugins/buildings/src/LCBuildingGenerator.m) places one
4–8 m wide graffiti design (measured ink, not transparent canvas) only on a solid wall or verified blind roof band,
avoiding occupied or independent garage/service elevations unless that service
wall is proven entirely opaque. `LCBuildingWallGhostSign` selects original
industrial lettering only inside verified cladding bays without existing murals.
`LCStreetArt` emits source-aspect marks over the physical wall; `LCSceneInstallBuilding`
uses shared-source primary and optional overpaint alpha nodes per housing cell
after opaque geometry, without a second vertex backing. The separate painter
role preserves signature ordering across material pages, without writing depth
or casting shadows. The [source-verified print packer](../../plugins/city/tools/textures/pack-street-art.py)
partitions the original 1024 × 2048 authoring chart into eight exact 512²
runtime pages: 16 CC0 tags, four original tags, four ghost signs and four
recovered 512 × 256 letter pieces, all with original source pixels, UV gutters,
and physical ink sizes. See [street-art provenance](FACADES.md#street-graffiti).
[SurveyReview](../../plugins/city/tests/SurveyReview.m) checks placement
and frames both sides of the building with `--murals`.
The stairwell core
reserves lobby space and locates the rooftop enclosure. Run
`tests/check.sh buildings` to check the window grid, glass hits and façade
material across detail levels.

For **wide building splits**, [BuildingCompiler.lots](../../plugins/city/tools/city/buildings/compiler.py)
uses an exposed frontage of at least 36 m for two lots or 54 m for three.
It shifts cuts clear of doors and corners, trying two lots if three would
fragment the footprint. This applies to multi-storey street buildings.
Already divided rows, raised parts, shelters, garages and footprints with vehicle openings keep
their planned geometry. Each lot gets its own plan, roof, collision,
tenant list and façade seed. [BuildingCompiler.build](../../plugins/city/tools/city/buildings/compiler.py)
steps the roofs by up to two storeys, leaving clearance for overhead structures.
Only the exposed part of a shared wall is drawn. Check
`test_wide_frontages_form_complete_lots` in
[check-building-parts.py](../../plugins/city/tests/check-building-parts.py) and the split
counts from each city cook.

For **blank walls and stretched textures**, [blindWallSlot](../../plugins/buildings/src/LCArchitecture.m)
chooses a repeating material for blind walls, foundations,
garage panels and [vertical gables](../../plugins/buildings/src/LCRoof.m).
[blindUV](../../plugins/buildings/src/LCWallMesh.m) projects metres along the wall
and down from the roof. [SurfaceTile](../../plugins/city/render/CityMapRenderer.m) sets the repeat
to two metres on each axis. [ArchitecturePhotos.panels](../../plugins/city/render/CityMapRenderer.m)
uses the same physical repeat for the imported cladding.
[The panel catalogue](../../plugins/city/tools/textures/urban-street.csv) separates industrial
metal panels from mineral finishes on ordinary commercial walls.
Check the UV spans with `tests/check.sh buildings`. For an approved visual
review, `review <map-directory> --facades <output-directory>` in [SurveyReview](../../plugins/city/tests/SurveyReview.m)
frames the station shops and upper floors.

For **oblique façade and arch previews**, run [SurveyReview](../../plugins/city/tests/SurveyReview.m)
with `games/harbor-district/data/maps/smena --facade-cuts <output-directory>`.
Use an existing output directory. `Facade.png` and `Arch.png` show the
[test wall](tests/GlassTests.m) with a local finish, an extra
row of windows and directional light for inspecting the reveals.

For **GPU stencil Boolean subtraction** on mapped façades, build the manual
[StencilReview](../../plugins/city/tests/StencilReview.m) comparison on a Mac with Metal.

```sh
review=build/HarborChecks/Reviews/StencilReview
make -j4 -f games/harbor-district/tests/Checks.mk review=StencilReview "$review/review"
"$review/review" games/harbor-district/data/maps/smena "$review"
```

Each camera compares window rows from `buildings.plan`. The `mesh` and
`stencil` frames share glazing, trim and reveals. Metal counts crossings of
disjoint boxes behind the wall in one stencil bit and resolves it to an R8
mask for the SceneKit material. Compare `solid` (cutters off, trim retained)
with `flat` (distant window treatment). Garage openings stay structural.
The review rejects a blank control or a stencil difference reaching 5% of
the uncut control's changed pixels (RGB channel difference above 8/255).
Triangle counts cover the selected rows and mask. GPU times cover the full
single-building view without shadow passes, using three sets of 20 warmed
frames per timed mode. The game does not run this pass.

For **driveable garage gates**, [garage_bays](../../plugins/city/tools/city/buildings/garages.py)
matches authored parking entrances to surface
service lanes, curbs, sidewalks and walls. During map preparation,
[open_walls](../../plugins/city/tools/city/buildings/garages.py) splits façade runs around each bay and
[BuildingCompiler.solid](../../plugins/city/tools/city/buildings/compiler.py) subtracts the same footprint
from collision below the lintel. The corresponding
[layout](cgame/HData.m) drives [HGarageGate](cgame/HTypes.m),
[vehicle barriers](cgame/HPhysics.m) and [GarageRenderer](../../plugins/city/render/GarageRenderer.m).
The node and lane supply vehicle access and the lowest posted height.
`GarageGate.admits` compares that limit to the height measured from the
vehicle mesh. The shutter must also clear the vehicle physically.
GarageRenderer thickens the cut's sides and ceiling away from the vehicle
so the exterior remains visible through adjacent parking bays. The map
supplies the floor. The shutter rolls up to the lintel. `HarborContactVisibility` shades the frame,
floor contacts and shutter against the local walls. [CityBatch.parkingColumns](../../plugins/buildings/src/LCParking.m)
keeps parking deck columns clear below the lintel.

To add **garage bollards or other street fixtures**, follow the
[Scener workflow](../../plugins/city/tools/props/STREET_PROPS.md#start-a-new-model). A parking
entrance alone does not establish that bollards are present. Keep fixture
placement separate from the gate. Load both distance models through
[StreetPropRenderer.Mesh](../../plugins/city/render/StreetPropRenderer.m). Wear belongs
in the shared colour tile. [Bake vertex AO](../../plugins/city/tools/props/STREET_PROPS.md#bake-wear-and-occlusion-separately)
against the assembly and floor at each distance. From `games/harbor-district`,
run `python3 -B ../../plugins/city/tests/check-prop-bakes.py --audit` to check the cooked kit.

### City camera and lighting

| To change | Look here |
| --- | --- |
| Daylight, fog and sky | [CityPresentation](../../plugins/city/native/CityPresentation.m) sets ambient fill, sun and a single shadow cascade. Clear-day haze is fixed across camera movements (115–525 m, exponent 2.4); its colour is averaged from the graded sky panorama’s horizon. The flat and skyline façade LODs keep their actual photographs visible before haze hides the streamed city boundary. [DistanceReview](../../plugins/city/tests/DistanceReview.m) checks distance contrast and captures same-camera street/clear, coastal and open views. [ActorShadows](tests/ActorShadows.m) checks projected pedestrian shadows and ambient-only vehicle shade. |
| Framing and obstruction | `HarborRenderer.updateCamera` and `followEye` use [HarborCamera](cgame/HCamera.m), which wraps the shared [sandbox follow camera](../../plugins/sandbox/Sandbox.h), plus [LCCityMap.cameraScale](../../plugins/city/src/CityMap.m) and [rail clearance](../../plugins/city/metal/LCTransit.m). |
| Photo mode, HUD and city map | [HGuidance](cgame/HGuidance.m) owns camera and world markers; [HSession](cgame/HSession.m) saves photos and stops fixed simulation ticks while the map is open. [HPolygonHUD](cgame/HPolygonHUD.m) clips the packed chart to a moving radar window and expands the same polygon layers for the north-up [overview](cgame/HPolygonMap.m), passing only the runtime's already-visible objectives. The City cooker writes ordered RGB layers with closed U16 rings in `radar.bin`. The reference JPEG stays in the cook directory. A personal waypoint stays separate from quest targets; [HNavigationGuide](cgame/HNavigationGuide.m) uses the validated city graph for a shared [HMapRoute](cgame/HMap.m) line, measured road time/distance and authored district labels. The brief recalls expired hints without exposing hidden searches. [NavigationReview](tests/NavigationReview.m) checks native projection, input, pause and compact layout. |

[HRenderer](cgame/HRenderer.m) creates an unfiltered camera.
The flight post-processing setting `r_post` has no effect on Harbor gameplay
or photos. Run [check-camera-render.sh](../../plugins/city/tests/check-camera-render.sh) to
verify that the camera has no post-processing technique and check streaming
and scene ownership in [CameraReview](../../plugins/city/tests/CameraReview.m).

[ShadowStabilityReview](../../plugins/city/tests/ShadowStabilityReview.m) measures
the lamp shadow with the installed cast by default. Hosted checks pass
`shadow_review_args=--fixture-actors` to `shadow-stability` to use rigid capsule
occluders at the same actor positions. Both modes use the gameplay renderer,
the same moving cameras and the same minimum contrast.
[CityProfile](../../plugins/city/tests/CityProfile.m) measures street and overhead views.
[Static Smena](../../plugins/city/tests/static/README.md) compares offscreen Metal and
SceneKit submission, memory and pixels on a shared city snapshot.
[Streamed Smena](../../plugins/city/tests/route/README.md) compares the Harbor
SceneKit renderer with an independent Metal executable. Both use the same
building and terrain generators. The Metal path reads the plans directly,
builds visible LODs and streams the model library and material mipmaps.
SceneKit prepares that library offline. The review checks six daylight views,
streaming counts, frame timings and memory over repeated trips. The
[`textures` target](../../plugins/city/tests/route/texture_report.py) audits
per-frame Metal residency, mip levels, uploads and duplicate texture data.
A saved native run can verify all 121 frame hashes independently of timings.
The optional [building shadow comparison](../../plugins/city/tests/route/README.md#building-shadows-on-apple-gpus)
uses the same Metal route for a sun map and stencil volumes on Apple GPUs.
The [parked-car test](../../plugins/city/tests/route/README.md#parked-cars)
isolates sedan body shadows in ten matched street views.
The [street furniture test](../../plugins/city/tests/route/README.md#street-furniture)
adds instanced lamp and prop shadows. Fixtures use the visible mesh at
the current level of detail for both map and volume shadows. The lamp
review checks self-shadowing and the 22 m transition. Buildings, balcony slabs, sedans
and props share the [silhouette builder](../../plugins/city/tests/route/RCShadow.m).
The headless `shadow-tests` target checks volume closure on the survey.
The [walking character comparison](../../plugins/city/tests/route/README.md#walking-character)
drives the visible skin and a closed shadow proxy from the same Harbor
walk pose. This private review fixture requires the pinned local pack.
The [crowd comparison](../../plugins/city/tests/route/README.md#crowd-shadows)
replays up to 24 independent pedestrians in one stencil draw and measures
their shadow cost with two fixed cameras.
The [crossing comparison](../../plugins/city/tests/route/README.md#all-shadows-at-the-crossing)
replays a moving camera with buildings, balconies, parked sedans, street
furniture and 24 pedestrians casting shadows together in both modes.
Its [GPU diagnostics](../../plugins/city/tests/route/README.md#pedestrian-geometry-and-gpu-cost)
isolate caster groups and compare two skeletal shadow meshes on matched poses.
The [memory probe](../../plugins/city/tests/route/memory.py) records macOS
footprint, live heap and Metal resource ownership through startup, motion
and teardown. The native library uses offline Metal shaders and a typed
material table. The `vertex-tests` target checks lossless local color tables
and all 16-bit masks used to cull hidden index ranges on rigid models.
The [queue study](../../plugins/city/tests/route/queue_study.py) varies
indexed draw counts and triangle counts independently in a separate
native executable and follows OS charges through queue release.

**Time of day.** [CityTime](../../plugins/city/render/CityTime.m) is driven only
by world simulation seconds. The game's `data/environment/time-of-day.json`
sets `initialHour` (12) and `daySeconds` (1800); opening the map/menu stops
simulation time, so it does not skip dawn or dusk. Debug review overrides
`HARBOR_START_HOUR`, `HARBOR_DAY_SECONDS` and `HARBOR_FIXED_HOUR` select a
clock without altering mission elapsed time. All midday key values preserve
the established lighting and fog, including the unmodified original sky photo.
Twilight and night grade that photo asynchronously, coalescing requests;
the fog uses the same installed horizon grade. No synthetic sky textures ship.

[StreetLighting](../../plugins/city/render/StreetLighting.m) measures the
actual `lampLens` geometry, selects the nearest visible eligible emitters
with hysteresis, and reuses at most six no-shadow local lights. The wide
downward roadway spotlights illuminate carriageway and curb rather than just
the fixtures; ornamental lamps use closer omni pools. Four separate tunnel
lights remain on independent of time, while street lamps are disabled below
the tunnel roof. Lamp lens emissive intensity follows the continuous clock.
Foliage retains the original photo alpha cutouts and daytime lighting; its
night canopy attenuation models mutual leaf occlusion rather than lighting
every card through every other card.

[CityMaterials](../../plugins/city/render/CityMaterials.m) creates tiny
runtime-only 128×128 semantic masks from existing measured `LCPhotoRecord`
window marks and fitted-facade/sash grid bounds. The mask stores each actual
window's UV centre; a projection back to its physical world-space centre
selects a stable subset of windows. The warm emission preserves source-photo
contrast and leaves reveals, frame, masonry, doors and shutter textures dark.
The original daytime material is unchanged. No extra photographic or generated
artwork is stored on disk. Existing material copies share these mask textures.

Each [vehicle art library](cgame/HVehicleArt.m) crops a reflection strip once
per URL and shares its six immutable faces across the fleet. Paint, window and
chrome materials retain their own reflection settings. The wheel material
palette belongs to the pack. Models with matching wheel radius, width and
segment counts share both wheel meshes for each disc style. Each car owns
its hub transforms, lights and damage state. The finish index holds weak
references to the paint and wear recipes held by mounted cars.
For supported float layouts, each wheel or body part shares one immutable
vertex stream across attributes. Damage reads positions and normals by
offset and stride. [VehicleFinishReview](tests/VehicleFinishReview.m)
checks intact and deformed vectors against the original vehicle packs.
Panels with side graphics use one shader for signed and plain paint at
each wear setting. A zero sign width skips the logo on plain panels.
[ActorSharingReview](tests/ActorSharingReview.m) checks reuse across models,
paint changes and independent skeletons for every civilian appearance.

Each city palette generates one glyph sheet on first use for garage markers and street signs.
The parking material applies its own UV transform.

[HVehicleArt](cgame/HVehicleArt.m) uses the already-authored body hardware atlas
and exact front/rear lens UV bands from [box_paint](tools/vehicles/panelcar/box_paint.py).
All eleven panel cars' metadata records only four vertical strip limits, four
front beam range limits, and one measured local lamp socket. The real lens
photo/details emit at night; bumper, licence plate and reverse lights do not.
Damaged/material copies use the same clock. Bus fascia/tail photo strips use
separate exact lens selection. [HRenderer](cgame/HRenderer.m) mounts only two
bounded no-shadow headlight spots on the player's driving vehicle (38 m
visible range); NPCs use emissive lenses alone. The pair is reused and disabled
on foot or in daytime, making the local-light budget six street plus two
player lights, or four tunnel plus two player lights.

[DaylightReview](../../plugins/city/tests/DaylightReview.m) checks deterministic
clock wrap and interpolation, exact noon values, actual window mask material
binding, vehicle finish/lens state, lamp pool limits, the real player car's
headlights/exit cleanup and async sky grading, then captures matched native
views and times separate simulation, presentation and GPU work. Use fixed
hours 7, 12, 18.9 and 0 for morning, noon, dusk and midnight respectively.
The original PC GTA III and San Andreas time-cycle tables were consulted only
as reference for dark sky, retained body/road readability and warm twilight;
no proprietary textures, tables or values are used by Harbor.

**Static ambient occlusion (AO) and sky visibility.** During map preparation,
[Skyline](../../plugins/city/tools/city/terrain/lighting.py) samples roof heights in eight directions
at 2, 6 and 14 m. A building across a wider street can fall outside every
sample. [BuildingCompiler.compile](../../plugins/city/tools/city/buildings/compiler.py) stores four
`Skyline.samples` values per wall in `buildings.plan`.
[ElevationBuilder.shade](../../plugins/buildings/src/LCWallMesh.m) interpolates them
across the façade and adds local shading inside recessed entrances.
For pavement, [ground_visibility](../../plugins/city/tools/city/terrain/lighting.py)
projects 64 equal diffuse-sky samples through the finished footprint prisms
within 14 m. Their union handles corners, courtyards, party walls and raised
volumes without painted shadows. Heights are relative to local ground; this
is a building-contact bake, not terrain-to-terrain occlusion.
[write_terrain](../../plugins/city/tools/city/terrain/mesh.py) packs five-bit
visibility at shared metre nodes in the existing VTP4 field.
[TerrainPlan](../../plugins/city/src/TerrainPlan.m) interpolates it, applies
the finer covered-walkway aperture field, and only splits rendered ground
triangles where their linear colour misses curvature. Collision, grade and UV
frames are unchanged. Garage interiors use a separate depth falloff in
[GarageRenderer](../../plugins/city/render/GarageRenderer.m).

**Lighting contract.** AO is sky visibility, not paint or a fake sun shadow.
[LCUseVertexVisibility](../../plugins/buildings/src/LCAmbient.m) removes the
visibility channel from SceneKit’s automatic vertex tint and scales only
ambient reflectance. The shadow map determines direct sunlight independently.
In mixed light a sunlit surface still receives its share of sky; in a cast
shadow the sky term and its occlusion become much easier to see. Do not use
SceneKit's classic `ambientOcclusion` input for this: on Lambert materials it
attenuates direct lighting too. Ground uses vertex R; road/sidewalk/repair
shaders unpack the remaining lane, verge, course and cut dimensions first.
Fascia RGB is actual paint, A is visibility; coloured roofs retain their finish
selector. Pane backing is lit, while the separate glass reflection samples the
environment. Dirt, wear, paint and emissive lamp lenses do not change with AO.

**Elevated stations.** [elevated_line](../../plugins/city/tools/city/traffic/rail.py) supplies
two side platforms and street stairs. [RailStationArt.assemble](../../plugins/city/render/RailStationArt.m)
spans the stair landings with a mezzanine below the tracks.
[RailSteelwork.array](../../plugins/city/render/RailSteelwork.m) repeats canopy frames, lamps,
railings and steps before the renderer computes local shadows and camera clearance.
[RailFinish.palette](../../plugins/city/render/RailFinish.m) binds the [photographs and prints](art/rail/README.md)
to the steelwork independently of map material indices. On Metal, full views share
one immutable buffer of 8-bit normals and sky visibility. Streaming views
own a buffer per mounted section so it can retire independently. Each
section keeps float positions, UVs and triangle groups for native hit testing.
[SurveyReview](../../plugins/city/tests/SurveyReview.m)
checks the mesh and captures platform and street views with `--stations`.

**Elevated rail lighting.** [HarborRailVisibility](../../plugins/city/render/RailSteelwork.m) combines
local contact shadows with overhead sky fill. Upward faces see the full sky
and downward faces receive only indirect fill. [RailGroundLight](../../plugins/city/render/VehicleOcclusion.m)
projects the assembled deck and mezzanine footprints into a softened mask.
[VehicleOcclusion.shadeRail](../../plugins/city/render/VehicleOcclusion.m) samples it on the
street, including the sidewalks and paint, alongside the moving vehicle AO.

**Tree shade.** [LCBuildingLightPalette](../../plugins/city/render/BuildingLight.m)
attenuates ambient light at the façade. There is no global height gradient:
an exposed ground floor is not dark simply because it is low.
The first lit building material creates a shared R8 canopy volume. Tree
crowns overlap by maximum shade. The upload reuses one 512 × 512 staging
plane for all 16 layers. A palette without lit receivers skips this work.
[world_props](../../plugins/city/tools/city/output.py) selects the tree model from its position.

Run [check-street-ao-render.sh](../../plugins/city/tests/check-street-ao-render.sh) to check
contact shading and vertex colours on streets and walls at all building
detail levels and [read the linear Metal output](../../plugins/city/tests/AmbientLightReview.m)
under sky alone, direct sun and a real cast shadow. The light check requires a GPU.

## Where to make a change

| Change | Start here | Check |
| --- | --- | --- |
| Camera or lighting | [City camera and lighting](#city-camera-and-lighting) | Check the diff for tuning. [SurveyReview](../../plugins/city/tests/SurveyReview.m) uses the game camera for street and elevated views. |
| Device sampling or a new shared control | [Input](../../sources/input/Input.h) | [Engine checks](../../tools/run-unit-checks.sh) |
| What a control means in Harbor | [HMode](cgame/HMode.m) and [HSession](cgame/HSession.m) | [Playthrough](tests/Playthrough.m) for the resulting intent |
| Mission completion or a new pedestrian reaction | [HarborMission](cgame/HMission.m), [HarborPerson](cgame/HPerson.m) and [World](cgame/HWorld.m) | [Playthrough](tests/Playthrough.m) and [PedestrianTests](tests/PedestrianTests.m) |
| A walk, idle or run take | [Family selection](data/characters/cast.json) and [character workflow](CHARACTERS.md) | [Package validator](../../tools/characters/verify_pack.py) and [native playback](tests/CharacterPackReview.m) |
| Buildings and storefronts | [Building generation](#building-generation) | `assets` for textures, `geometry` for meshes and UVs, `buildings` for world integration |
| Street props | [Survey](../../plugins/city/tools/city/survey.py) and [street guide](STREETS.md) | [PlacementTests](tests/PlacementTests.m), [SectorTests](tests/DistrictTests.m) and [StreetPropsReview](../../plugins/city/tests/StreetPropsReview.m) |

## Checks and previews

Follow the [check selection and preview rules](AGENTS.md#harbor-district-iteration).
The assets and survey groups run without compiling the test binary.

| Task | Entry point | What runs |
| --- | --- | --- |
| Compile the game or package the app | [Build map](../../ARCHITECTURE.md#compile-or-package) | Native compilation and app packaging have separate targets. |
| Routine texture edits | `games/harbor-district/tests/check.sh assets` | Runs [storefront](../../plugins/city/tests/check-storefronts.py), [architecture](../../plugins/city/tests/check-architecture.py) and [catalogue](../../plugins/city/tests/check-facade-catalog.py) checks in parallel without generated maps. Run the catalogue script without `--assets-only` to include map plans. |
| Building geometry | `games/harbor-district/tests/check.sh geometry` | [HCheckGeometry](tests/BuildingTests.m) checks wall contacts, whole street photos, glass bounds and detail transitions before the Metal and traffic paths. |
| Simulation and data | [tests/check.sh](tests/check.sh) → [Checks.mk](tests/Checks.mk) → [Checks.m](tests/Checks.m) | Use a [group](AGENTS.md#harbor-district-iteration), for example `games/harbor-district/tests/check.sh playthrough`, or omit arguments for all groups. SceneKit vehicle physics needs Metal. The checks include camera math and omit scene presentation and the HUD. |
| District preparation | `games/harbor-district/tests/check.sh survey` | [check-survey.py](../../plugins/city/tests/check-survey.py) checks images and cache invalidation without compiling native code. For actual sidewalk geometry see [small map examples](guides/streets.md). |
| Manual camera or artwork review | [build-review.sh](tests/build-review.sh) and the selected review in [City](../../plugins/city/tests) or [Harbor](tests) | The script builds a review executable and copies it to the caller's output directory. Running it takes the requested views. A parameter-only edit needs only a diff check. |

The `district` group runs [map and road checks](tests/DistrictTests.m).
The `buildings` group includes `geometry` and runs the district [building and storefront checks](tests/BuildingTests.m)
and [ground coverage and curb checks](tests/DistrictTests.m). Each of
`district`, `buildings` and `simulation` also runs one shard of the
[traffic circuits](tests/TrafficTests.m). Run all groups for traffic changes.

[Checks.mk](tests/Checks.mk) links the same Objective-C simulation as the game.
The checks call native APIs through [Checks.h](tests/Checks.h).
The makefile builds each source into its own object under `build/HarborChecks/`
and tracks header dependencies.

| Directory | Reused work |
| --- | --- |
| `games/harbor-district/cgame/` | Native simulation objects shared by the checks and review executables |
| `games/harbor-district/tests/` | Check and review objects, rebuilt independently after source edits |
| `Reviews/<name>/` | Review executables linked with shared native objects |

For a cold measurement, use a fresh directory under `build/` and time
`MAKEFLAGS="root=$dir" games/harbor-district/tests/check.sh`. Repeat with
the same directory for a warm measurement. Both runs execute all groups
against the current data. A rebuild with cached simulation objects measures
test iteration separately and must be reported separately.

### Fitted regional roof equipment

`plugins/buildings/src/LCRoofEquipment.m` is the regional roof-plant recipe.
It batches existing fittings into each city building mesh, not separate scene
objects. Service demand follows building use: hotels and offices favor packaged
AC, shops and workshops can have equipment on one-storey flat roofs, and older
multi-family stock can have a timber gravity tank. The gallery's separately
furnished roofs, detached houses, pitched/glass/green roofs, open structures,
garages, skybridges and decks too small for service stay untouched.

At most two devices fit. The measured area is the sum of the actual deck
triangles, not a bounding box. Layouts align with an exterior wall, prefer a
service or screened side, and reject partial support across a courtyard,
parapet setbacks, access cores and other plant. Tanks anchor at a supported
corner near two non-parallel walls rather than sitting mid-span. This is a
visual inference from the surveyed geometry, not an engineering capacity
calculation. Raised timber tanks retain the silhouette at skyline detail;
closer views add steel bracing, a riser, hoops, vertical timber grain and a zinc cap. AC
units sit on a curb, with a galvanized case, visible coil, and a fan protected by a raised rim and spokes at close range.
All use the existing shared photographic materials. No new bitmap, draw-node
registration, baked map format or playable collision is required.

References for the art: [NYC, rooftop gravity tanks](https://www.nyc.gov/html/gbee/downloads/pdf/building_resilience.pdf#page=19)
and [YORK, unit supports and service clearance](https://docs.johnsoncontrols.com/ductedsystems/r/Johnson-Controls/en-US/Series-100-70-Ton-to-105-Ton-Single-Packaged-Rooftop-Units-Mod-G-Installation-Operation-and-Maintenance-Manual/2021-04-07/Installation/Locations-and-clearances).

Run `make -f games/harbor-district/tests/Checks.mk roof-equipment` against
the cooked Port Fortune building plan (or `map=/path/to/map`). This checks
concave/rotated containment, deterministic layout, actual roof-service and
corner sites, correct uses/LODs, mesh envelopes, normals, winding, texture
slots and triangle budgets.

### Locally authored neighborhood additions and pedestrian access

Automatic lots respect the same non-tunnel deck footprint that the final
transport verifier uses. Add new small residential street zones after older
zones so they cannot claim another home's plot. District fixture randomness
can opt into stable local entity seeds; the initial migration deliberately
changes some decorations once, and subsequent bounded edits should not
shuffle unrelated street furniture.

Private industrial work courts have explicit parcels, named road access,
the shared 6.4 m service-lane curb ramp pipeline, clear turning aprons and
existing textured loading equipment. Their access reservations are not
invisible collision walls. They do not automatically add a private public-road
traffic route. Public-path retail pavilions follow an existing footway address
and reuse the regular photo façade/relief and roof pipeline. Seasonal coastal
paths use real sand/water shapes and palms, rather than ordinary trees on sand.

On a 2 m sidewalk a center-mounted pole or tree can block both shoulders even
when a legacy patrol exists. Put narrow-side fixtures at a physically clear
curb shoulder or decline them. Supplement the living graph with actual short
footway pieces and terminal arcs, fit blocker bypasses to the expanded real
footprint, and follow the exact entry centerline before turning onto a public
walk. Do not weaken the actor clearance or force a link across unpaved ground.
Keep legacy patrol IDs/crossings and recompute passing strips against actual
geometry. The cooked graph reader check validates packed index/range and
crossing endpoint constraints; it does not replace native walking or stress
tests.

The staged overnight map candidate is CPU-cooked and geometry-tested, not a
native release: 1,377 buildings (35 new houses and six path-facing shops),
12 inland work courts, two coastal promenades. All prior building collision
packets and fitted road geometries remain; outer flow order may change with
activity weighting, so compare physical flow identity and remapped signal
stops rather than raw array order. The corrected graph has all 35 new homes
and all six new shops as actual destinations. Before integrating with newer
Mac work, rerun native passage, bus fit, A* stress, mission playthrough and
matched screenshots. No generated map pack is checked in.

### Private front gardens and industrial landmarks

`urbanDesign.privateGardens` opts into deterministic per-address planting on
actual detached-house parcel frontage. Rich villas get short clipped shrub
beds where the measured access/parking geometry allows them; small bungalows
and cottages get fewer smaller shrubs. A genuinely narrow shack need not
have a shrub. The existing native foliage mesh/collision envelope and photo
mask are reused; no artificial wall or inaccessible driveway is introduced.

Two additional authored industrial compounds use the same validated private
service curb ramps and turning courts as the work-yard pipeline. `tankFarm`
and `siloPlant` place original HPR5 cylindrical storage equipment with
measured compound round collision, smooth normals and seam-integral metre
UVs. Near/far LODs are separate and use shared CC0 metal/concrete photos.
The visual landmarks stream with the terrain-cell ring, not only the close
fixture ring, and are not mounted twice. `pack_industrial.py --check` proves
reproducible baked meshes; no source game material or new bitmap is needed.

### Visual dry woodland continuation

`city.horizon.woodland_horizon` derives a bounded visual-only tree recipe
from residential district frontage within 35 m of the surveyed boundary.
Actual coastal sand/water and industrial frontage receive a 35 m exclusion;
corners are also excluded. The renderer uses the same existing terrain edge
strips, with smooth globally aligned hills/taper and the existing photographed
grass finish after the first 24 m. The original boundary vertices, material
and height stay exact. No new triangle topology is added to the terrain strip.
The industrial extension retains its warehouse materials/shape; the beach
and ocean remain unchanged.

`LCWoodlandHorizonTrees` checks the actual full dry edge span and samples
the **rendered** extended lawn triangle under each tree trunk; no analytic
height guess/floating tree. Only existing 40-triangle broadleaf far meshes,
their photographed bark and foliage atlas, and scene-local foliage shading
are reused. Each 100 m tile has at most eight trees (320 triangles);
the optional layout recipe rejects more than 256 total (10,240 triangles).
This layer is purely rendered with the ordinary loaded edge tile and never
enters CityMap collision, fixtures, NPC or route graphs, radar, street
access, or save data. No inaccessible roads/buildings or new model/texture
files are added.

Current Smena source yields west frontage -805..455 m and north frontage
-780..830 m with 229 candidate trees in 30 edge tiles. Independent VTP4
packed dry frontage proves all 229 supported (9,160 far-model triangles
maximum). Actual native support may reject a root on unsuitable ground.
Use `plugins/city/tests/check-woodland-horizon.py` with the pinned city-tool
Python environment to verify source determinism, coast/industry exclusion,
and strict budget. Existing `LandHorizonReview` verifies actual tile seam,
materials, tree support and per-tile/total count. For matched real camera
renders use `games/harbor-district/tools/capture-woodland-horizon.sh` with
the identical cook, removing only the `woodlandHorizon` key in a disposable
baseline layout. Ash/Briar park context and close views are compared, and
two port and an ocean-facing control must retain their appearance.

**Elevated station pedestrian contact.** The same cooked station-side fit drives
the visible landings and guards in `RailStationArt.m` and the quantized
foot contacts in `RailWalkway.m`. At rotated stations either upper flight
orientation can be selected to clear the actual portal steel. A foot actor
must enter via a street stair mouth. The rim of the joined landings enforces
the body's radius; the track is not a floor. A vehicle still sees its original
solid stair footprint, ordinary street and road decks. On-foot station
checkpoints are revalidated against an actual tread or deck on cold restore.
Train ride/boarding and ambient passenger schedules are separate systems.
