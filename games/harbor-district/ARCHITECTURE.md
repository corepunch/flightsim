# Harbor District architecture

Harbor District runs inside the [shared FlightSim engine](../../ARCHITECTURE.md)
as a [native local mode](../../ARCHITECTURE.md#native-local-modes). The engine
creates the window, view, input system, SceneKit scene, camera and WorldScene.
The game runs a single-player simulation and presents it in that scene.
There is one authoritative Swift `World` in the session. Harbor uses no
flight server, loopback connection, snapshots or client prediction.

## Startup

1. [game.json](game.json) marks Harbor as a development-only local game
   and selects [City](../../plugins/city/README.md), which depends on [Buildings](../../plugins/buildings/Buildings.mk).
   From the repository root, `make run-harbor-district` calls
   [build.sh](../../build.sh) with `run` to build `build/HarborDistrict.app`
   and start the game directly. Use `make macos GAME=harbor-district` to build only.
2. [HarborDistrictRegister](Game/HarborDistrictRegister.m) registers
   `HarborMode` by game name. The engine's [LocalHost](../../sources/app/Host.m)
   finds the class and asks SceneKitRefresh to create the local world.
3. [HarborMode](Native/HarborMode.m) implements the Objective-C
   [LocalGameMode](../../sources/app/App.h) protocol. It passes the selected map
   path, scene, camera, local parent and WorldScene into Swift.
   The compiler emits `HarborDistrict-Swift.h` for this call. [GameBridge.h](Swift/GameBridge.h)
   exposes engine interfaces to Swift in the other direction.
4. [HarborSession](Swift/HarborSession.swift) constructs the simulation,
   [HarborRenderer](Swift/HarborRenderer.swift) and [HUD](Swift/HUD.swift).
   If the city or mission data fails to load, the adapter shows a localized
   error and leaves play controls disabled. On macOS an optional validated
   [quest pack](QUESTS.md) can prepend missions before the first tick.

## One frame

```text
FlightSim Host → HarborMode → HarborSession
                                ├─ simulate each fixed step
                                │    Intent → World.tick
                                │               ├─ CarPhysics → SCNPhysicsVehicle
                                │               ├─ CityMap and CitySectors
                                │               └─ WorldEvent → MissionLog
                                └─ present the resulting World and Effects
                                     ├─ HarborRenderer → actors and camera
                                     │                   └─ CityRenderer → WorldScene → CityScenery
                                     └─ HUD → engine overlay
```

The host polls [Input](../../sources/input/Input.h) once per frame.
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
camera intent, mission progress and clock. The simulation decides
who drives each car and which interactions are available. Occupancy uses
stable IDs so reordering actors cannot transfer a passenger,
route or reaction to another actor.

[MissionLog](Swift/Mission.swift) compares each `WorldEvent` with the active
step. For example, entering a car reports its ID. Arriving reports position,
vehicle occupancy, speed and passenger IDs. A step can therefore require
a particular passenger and a stopped car inside a zone. For a photo,
the simulation checks framing and visibility and reports the visible IDs.
Saving the image is a separate presentation effect. A failed PNG write
does not undo mission progress.

## Cars and street traffic

[CarPhysics](Swift/CarPhysics.swift) owns one physics-only SceneKit scene.
Each moving car has a dynamic chassis and four suspension rays. A headless
`SCNRenderer` advances the scene on the mission clock. The car tests use
the same path and require a Metal device, with no view or window.
Each driver supplies steering, engine force and braking. SceneKit returns
the position, heading and signed speed used by the world and missions.
The player car enters the solver when the driver's hips reach the driver's seat
in [CarTransition](Swift/CarTransition.swift). A 120 kg driver brings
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

The solver runs on a level road plane. [HarborRenderer](Swift/HarborRenderer.swift)
samples the street or bridge across all four tire treads and fits pitch and roll
to their heights. When a curb runs diagonally under the car, each hub takes up
the difference between the road plane and its contact point. Parked cars reuse
the resulting transform until they move. Both detail levels share the same
body pose. World handles broken windows and the choice of bridge deck.

[VehicleOcclusion](../../plugins/city/render/VehicleOcclusion.swift) uses that pose and each
model's floor pan to shade the road under every loaded car. An 8 m grid
indexes the pans in a shared Metal texture. The road shader checks the
height and footprint of each candidate so a bridge car leaves the street
below it untouched. This contact shade is independent of the sun's shadow
map and the camera's distance to the car.

Before each step, CarPhysics brings nearby cars on the same road level
into contact with the driven car and any cars it has displaced. Parked
cars get dynamic chassis and roll against the parking brake until they
settle. Nearby walls, rails and street fixtures become static physics bodies
from the district footprints. SceneKit resolves contact, sliding and
rotation. The bumper box sits at axle height below the center of mass,
so a frontal impact loads the front springs and lifts the rear.
Photos and catch-up frames use the last simulated pose.

[Car.trafficControls](Swift/World.swift) steers toward a point three metres
ahead on a rounded lane. It uses each model's wheelbase to choose the
steering angle. Traffic brakes on approach to bends and leaves space ahead
for the player and other cars. [TrafficTests](Tests/TrafficTests.swift)
checks complete laps, stopping clearance and acceleration after a stop.

### Car damage

[CarDamage](Swift/CarDamage.swift) stores all lasting damage in one `UInt32`.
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

[VehicleDent](Swift/VehicleDamage.swift) bends both detail levels from the
original mesh on a state change. At four, a fitted panel pops ajar. At seven
it comes off. A fender hit can buckle the hood up to six. Only a second
frontal impact of at least 9.6 m/s with the nose already at five or six
can tear it from the hinges at the windshield. A body with no hinge
there still dents. [VehicleArt](Swift/VehicleArt.swift) hands the released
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
| What is the goal? | [CPed](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.h#L373-L407) stores an objective, targets, current and previous states, movement state and animation group. | [MissionLog](Swift/Mission.swift) checks quest events. It tracks the player's mission. [RouteObjective](Swift/World.swift) lets a pedestrian or car wait or patrol. A patrol carries the route, pace and next waypoint. NPC reactions leave the waypoint intact. |
| What is happening? | [SetMoveAnim](https://github.com/hottabxp/re3/blob/master/src/peds/Ped.cpp#L485-L566) checks control and movement state before selecting a group animation. | [Pedestrian](Swift/World.swift) owns one activity, on foot, driving a specific car, riding in one or piloting. It derives idle, walk and run from actual travel with separate start and stop thresholds. Boarding clears the gait. |
| What should play? | [CAnimManager](https://github.com/hottabxp/re3/blob/master/src/animation/AnimManager.cpp#L648-L740) resolves group and animation IDs, synchronizes movement and distinguishes partial and full-body blends. | [MotionLibrary](Swift/MotionLibrary.swift) resolves the appearance's [motion set](Data/People/motions.json). [HarborPeople](Swift/HarborPeople.swift) caches clips and models. Each skeleton has independent players. The walk and run share a stride clock, with a mid-stance marker and stride count from each clip. |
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
measured stride length and actor scale determine the animation rate.

[Headless checks](Tests/check.sh) cover blocked movement, gait thresholds,
reordered pedestrians, reaction priority, sustained contact, patrol resumption,
boarding, dropping off passengers and photo objectives. The [character
review](Tests/PeopleReview.swift) also lets a reaction expire beyond the
64 m visibility limit and checks the rig when the actor returns.

## Authoring tools

[City tools](../../plugins/city/tools) and their [checks](../../plugins/city/tests)
live with the renderer. Harbor keeps [actor and quest tools](Tools) and
[simulation checks](Tests). Commands below start in `games/harbor-district`.

| Content | Entry point | Check |
| --- | --- | --- |
| Characters, clothing and motion | [Characters/cook-mixamo-cast.py](Tools/Characters/cook-mixamo-cast.py) builds meshes with [character_art.py](Tools/Characters/character_art.py) and writes USD with [mixamo_format.py](Tools/Characters/mixamo_format.py). | [check-head-mesh.py](Tests/check-head-mesh.py), [check-mixamo-package.py](Tests/check-mixamo-package.py) |
| Street furniture, foliage and piers | [Props/pack_street_props.py](../../plugins/city/tools/props/pack_street_props.py) and the other mesh packers read [Scener prefabs](../../plugins/city/tools/scener/prefabs). | [check-prop-bakes.py](../../plugins/city/tests/check-prop-bakes.py) |
| Facades and ground textures | [Textures](../../plugins/city/tools/textures) contains the [door packer](../../plugins/city/tools/textures/pack-doors.py), [sheet importer](../../plugins/city/tools/textures/import-building-sheets.py) and [street surfaces](../../plugins/city/tools/textures/cook-street-block.py). | `Tests/check.sh assets` for façade art, `Tests/check.sh survey` for terrain |
| Building sheets and resolution | [pack](../../plugins/city/tools/textures/pack-building-facades.py) splits [source sheets](../../plugins/buildings/art/building-sheets) and writes [catalog.json](../../plugins/buildings/textures/architecture/catalog.json). [ArchitectureCatalog.file](../../plugins/buildings/src/RegionalFacades.swift) fixes the building texture directory. | `Tests/check.sh assets` |
| Cars, buses and trains | [Vehicles/cook-vehicles.py](Tools/Vehicles/cook-vehicles.py) reads [lineup profiles](Tools/Vehicles/VehicleSource/Lineup.json). | Run `python3 -B Tests/check-panel-sedan.py` with the same Python as [cook-vehicles.sh](Tools/Vehicles/cook-vehicles.sh). |
| Quest packs | [Quests/cook-quests.sh](Tools/Quests/cook-quests.sh) compiles [quest scripts](QUESTS.md). | [check-quest-authoring.sh](Tests/check-quest-authoring.sh) |
| Terrain, streets, buildings and rail | [Smena.json](Maps/Smena.json) feeds [district.cook](../../plugins/city/tools/city/district.py). | [Small geometry cases](../../plugins/city/tests/check-survey-square.py) and `Tests/check.sh district` |

Keep inspection scripts outside [city](../../plugins/city/tools/city). The map build tracks
Python files there as inputs, so changing a viewer would invalidate maps.

## Building generation

Start with the row for the requested change. The Python compiler decides what exists.
[LCBuildingGenerator.generate](../../plugins/buildings/src/LCBuildingGenerator.swift) is the
headless building mesh API. Pass decoded [RegionalBuilding](../../plugins/buildings/src/RegionalPlans.swift)
plans and either `detail:` for the whole batch or `levels:` with one detail
per plan. Optional `broken:` and `garages:` inputs describe damaged panes
and garage clearance. The output contains optional shell, upper, street and balcony
meshes. [BuildingTests](Tests/BuildingTests.swift) exercises the same API as
[CityMapRenderer](../../plugins/city/render/CityMapRenderer.swift) without loading SceneKit.
The standalone catalogue and the district both call this generator.
[ElevationBuilder.surface](../../plugins/buildings/src/LCPlate.swift) cuts the
walls and fits the openings. The game tracks hits in [WindowDamage.strike](../../plugins/city/src/WindowDamage.swift).
[CityBatch.deck and Wall.exposure](../../plugins/buildings/src/LCSurvey.swift)
build decks and split window courses at blind bands. [BuildingRoofs](../../plugins/buildings/src/BuildingRoofs.swift) supplies
roof finishes and placement. [LCLayoutStoreys](../../plugins/buildings/src/LCFacade.h)
keeps the ground floor and upper bands within the surveyed height.
[GarageRenderer](../../plugins/city/render/GarageRenderer.swift) passes the simulation's lift
fraction to [LCRollingShutter.setOpen](../../plugins/buildings/src/LCRollingShutter.m).

| Change | Entry point |
| --- | --- |
| Missing shop or wrong wall | [street_businesses](../../plugins/city/tools/city/buildings/premises.py), [retail rules](../../plugins/city/tools/city/buildings/facades.py) |
| Door positions, shop bays | [frontage](../../plugins/city/tools/city/buildings/compiler.py), [street_plan](../../plugins/city/tools/city/buildings/architecture.py) |
| First floor, entrances, shutters | [ground](../../plugins/buildings/src/RegionalEntrances.swift) |
| Signs, awnings, marquees | [storefronts](../../plugins/buildings/src/RegionalStorefronts.swift) handles both tenant signs and photographed shops. [ShopPrint](../../plugins/buildings/src/RegionalFacades.swift) selects artwork. |
| Wide buildings, footprint splits, party walls | [BuildingCompiler.lots and build_lot](../../plugins/city/tools/city/buildings/compiler.py) |
| Balcony decks and rails | [ElevationBuilder.balcony](../../plugins/buildings/src/LCBalcony.swift) uses measured door thresholds. [Output.install](../../plugins/buildings/scene-kit/LCSceneMesh.swift) binds concrete and metal in a separate node. Check with `Tests/check.sh geometry`. |
| Upper floors, hotel façades, LOD | [upperFloors](../../plugins/buildings/src/LCBuildingGenerator.swift), [PhotoElevation](../../plugins/buildings/src/PhotoElevation.swift), [LCPhotoRecord.plate](../../plugins/buildings/src/LCPlate.swift) |
| Tileable façade selection and window alignment | [FacadeImage and FacadeFit](../../plugins/buildings/src/RegionalFacades.swift), [StorefrontPhoto](../../plugins/buildings/src/StorefrontPhoto.swift), [window](../../plugins/buildings/src/RegionalWindows.swift), [façade workflow](FACADE_WORKFLOW.md) |
| Shared panels and contact shading | [facadePanel, shade, finishWall](../../plugins/buildings/src/RegionalWallMesh.swift) |
| Parking decks | [parkingBays and parkingColumns](../../plugins/buildings/src/RegionalParking.swift) |

For a screenshot, check the map used by that build. The Mac app reads
`build/HarborDistrict.app/Contents/Resources/Games/HarborDistrict/Data/Maps/<city>/buildings.plan`
through [RegionalPlans](../../plugins/buildings/src/RegionalPlans.swift). A separate playable cache
can be older. Compare the relevant wall with the district plan before changing placement.
For mesh edits run `games/harbor-district/Tests/check.sh buildings` from the root.
[City.mk](../../plugins/city/City.mk) supplies the survey sources to [Checks.mk](Tests/Checks.mk).

## City data and rendering

[Smena.json](Maps/Smena.json) defines Port Fortune and its eight neighbourhoods.
The [plan format](STREETS.md) documents the coordinate frame and dimensions.
[prepare_cities.prepare](../../plugins/city/tools/prepare_cities.py) checks source and output
digests before running [cook.py](../../plugins/city/tools/cook.py). Generation writes a staging
directory and installs the complete set in `Data/Maps/Smena`.
[HarborData](Swift/DistrictDefinition.swift) loads that directory or the
compiled map selected by `cl_harborMap`. `HarborData.dataDirectories` searches the
bundle by game ID and the checkout by its kebab-case folder name.
It passes those roots, the map directory and garage plans to
[CityResources.select](../../plugins/city/src/CityMap.swift) before loading the city.
[HarborRenderer](Swift/HarborRenderer.swift) supplies the camera, vehicle poses,
shutter lifts and window damage to [CityRenderer.update](../../plugins/city/render/CityRenderer.swift).
[CityScenery](../../plugins/city/render/CityScenery.swift) streams cells through `WorldScene`.

[district.terrain](../../plugins/city/tools/city/district.py) samples a rectangular height map
every five metres. `streets` splits intersecting axes, sweeps each profile
and subtracts asphalt from all sidewalks and paths. [driveway_ramps](../../plugins/city/tools/city/streets/driveways.py)
joins adjacent curb cuts. [write_terrain](../../plugins/city/tools/city/terrain/mesh.py) stores
the ground and surface contours together. VTP4 includes left and right sidewalk
widths on each [RoadWear](../../plugins/city/tools/city/streets/wear.py) axis.
[TerrainPlan](../../plugins/city/src/TerrainPlan.swift) uses the same relief on both sides of
each curb. [CityBatch.walkVertex](../../plugins/city/src/CityMesh.swift) fits the width once
and [CoastRenderer.sidewalk](../../plugins/city/render/CoastRenderer.swift) repeats the photograph
along the street. [write_props](../../plugins/city/tools/city/output.py)
adds the local height and ramp rise to street fixtures.

[district.frontages](../../plugins/city/tools/city/district.py) fits each district’s ordered lot
forms to directed street rows and aligns shared walls before grid rounding.
`buildings` checks the rows and explicit buildings against each other, parks
and public surfaces. It places shops just inside the entrance wall. [DistrictBuildings](../../plugins/city/tools/city/buildings/facades.py)
supplies the wall finish, lobby and retail records for [BuildingCompiler](../../plugins/city/tools/city/buildings/compiler.py).
[RegionalBuilding](../../plugins/buildings/src/RegionalPlans.swift) reads the optional VBP6
roof (bit 5) and façade (bit 6) in that order. The façade owns the main
front’s tenants. [BuildingRoofs](../../plugins/buildings/src/BuildingRoofs.swift) uses the
roof triangles and finish independently of the storefronts.
[Building uses](BUILDING_TYPES.md) lists the available classes.

[play](../../plugins/city/tools/city/play.py) derives road markings, [through routes and walks](../../plugins/city/tools/city/traffic/routes.py),
[signals](../../plugins/city/tools/city/traffic/signals.py), [parking](../../plugins/city/tools/city/traffic/parking.py)
and the player start. The first stall in `activity.json` belongs to the starter car.
[World.populate](Swift/World.swift) streams walkers and cars near the player.
[CityMap](../../plugins/city/src/CityMap.swift) loads collision geometry and routes.

[elevated_line](../../plugins/city/tools/city/traffic/rail.py) offsets two tracks from a named
street, fits stairs and places pairs of supports along the road. It reserves
the entire approach to each garage. [ElevatedRail.columns](../../plugins/city/src/ElevatedRail.swift)
adds supports and stair flights to collision. [ElevatedRailRenderer.update](../../plugins/city/render/ElevatedRailRenderer.swift)
moves the trains. The [district review](../../plugins/city/tests/SurveyReview.swift) accepts a
compiled map path followed by `--drive` for rail contact, traffic, boarding
and garage manoeuvres. Image modes take `--streets`, `--garages` or
`--facade-cuts` followed by an existing output directory.

For **ground floors and hotel façades**, [RegionalBuilding.Wall.hasBase](../../plugins/buildings/src/RegionalFacades.swift)
selects the street storey. [RegionalBuilding.floorBase and floorIndex](../../plugins/buildings/src/RegionalPlans.swift)
share the street ceiling and upper spacing across the mesh and glazing hits.
A flush frontage can gain up to 1.25 m at street level from the upper floors,
keeping at least 2.69 m per upper storey and the planned roof height.
Parking decks, recessed walks and elevated connections keep their fixed grid.
[StorefrontPhoto](../../plugins/buildings/src/StorefrontPhoto.swift)
defines the display bay and its header, pier and sill crops. Its `uv` fits trim
to the panel aspect ratio. When a margin supplies less than 32 pixels per metre,
[RegionalBuilding.storefrontWallSlot](../../plugins/buildings/src/RegionalFacades.swift)
continues photographed brick or cladding across the gap. Piers and lintels
share the same 2 m repeat. Blind walls keep their own finish.
[shopOpenings](../../plugins/buildings/src/RegionalEntrances.swift) cuts the transom glass
at the bounds from [WindowBay.front](../../plugins/buildings/src/LCWindowBay.swift).
The surrounding wall shares the storefront finish. Use `Tests/check.sh buildings`
to check the cut area and UV scale at both street detail levels.
[ElevationBuilder.facadePanel](../../plugins/buildings/src/RegionalWallMesh.swift) accepts
dimensions and a photo part for street bays and blind masonry.
[PhotoElevation](../../plugins/buildings/src/PhotoElevation.swift) places each
photograph on the storeys it contains, at that photograph's pixel aspect.
The next plate in the series continues along the wall, and the same plate
stacks so the bays stay in column. A short top band keeps whole photographed
floors, with the top of the picture on the roof. Plates that change the bay
spacing replace the full source grid. A short horizontal remainder is cropped.
A wall narrower than one photograph keeps that crop over the windows.
[Wall.window](../../plugins/buildings/src/LCWindowBay.swift)
looks up the measured openings from the same plate for hit tests.
Check with `Tests/check.sh buildings` and compare the panes at close, flat and skyline detail.
[BuildingCompiler.side_windows](../../plugins/city/tools/city/buildings/compiler.py) allows
exposed tower ends with four bays and four upper floors to receive windows
even when the primary frontage is much longer. Check short ends and party
walls with [check-building-parts.py](../../plugins/city/tests/check-building-parts.py).

For **ground-floor storefronts and signs**, [Wall.shopProjection](../../plugins/buildings/src/RegionalPlans.swift)
sets the depth of a flush display row. [ElevationBuilder.ground](../../plugins/buildings/src/RegionalEntrances.swift)
moves the entire storefront and closes the sides and top. [CityMap.init](../../plugins/city/src/CityMap.swift)
and [WindowDamage.strike](../../plugins/city/src/WindowDamage.swift) use the same depth
for collisions and window hits. Access and service bays stay on the survey line.

[ShopFront.layout](../../plugins/buildings/src/RegionalStorefronts.swift)
snaps tenants to piers. [SurveyBuildings.facade_record](../../plugins/city/tools/city/buildings/premises.py)
stores trade categories. `ElevationBuilder.shopSigns` fits signs above the customer
door or display. [ElevationBuilder.marquee](../../plugins/buildings/src/LCMarquee.swift)
gives cinemas and theatres angled returns or a six-panel curve. A main hotel
entrance with at least 22 m of frontage gets a deep canopy. `hotelCanopy` wraps
one [fascia print](Art/Storefronts/README.md#hotel-fascias) across the front
and returns. A weathered lightbox keeps one uninterrupted print at every
detail level. `shopCorner` checks the adjoining wall and
window heads before `wrapSign` continues a shop around an exposed corner.
[LCPhotoRecord.plate](../../plugins/buildings/src/LCPlate.swift) keeps the measured
depth of each photo marquee. Ordinary boards use `LCPlate.Sign.boardDepth`.

[ShopPrint](../../plugins/buildings/src/RegionalFacades.swift) selects the tenant
print and trim by category, building seed and tenant order across all walls.
[CityMaterials.palette](../../plugins/city/render/CityMaterials.swift) binds the
[sign sheet](Art/Storefronts/README.md#shop-signs), zinc, painted steel and
[complete marquee prints](Art/Storefronts/README.md#cinema-and-corner-fascias).
The cinema and theatre map a single strip by distance along the canopy.
Corner shops repeat their print once per street and fold its ends over the bevel.
[SurveyReview](../../plugins/city/tests/SurveyReview.swift) accepts
`--marquees` for the five [sample fronts](Tests/MarqueeFixture.swift),
`--storefronts` for nearby rows and `--facades` for the station. To review
selected fronts, append the names after the output directory, as in
`--marquees <output-directory> hotel market`.
Run `Tests/check.sh assets` for the print cells and `Tests/check.sh geometry`
for UVs and placement.
Only tenant signs and photographed storefronts in `streetFinish` can add
awnings. Ordinary entrances and residential windows ignore legacy VBP6
canopy hints.
[GarageRenderer](../../plugins/city/render/GarageRenderer.swift) mounts a parking sign beside
the gate and omits it on designated exits. The window guards use
the same [ironGuard](../../plugins/city/render/CityMaterials.swift) finish for bars and caps.

For **first floor textures, garage doors and hotel entrances**, see the
[street sheets](Art/Storefronts/README.md). Run `Tests/check.sh assets`
to verify their measurements and packed sizes.
[street_photo](../../plugins/city/tools/textures/pack-building-facades.py) packs whole shopfronts
and records the measured openings in the catalogue. [RegionalBuilding.storefrontRun](../../plugins/buildings/src/StorefrontPhoto.swift)
places each shop at its photographed width and street height. Masonry fills
a short remainder, and a bay wider than the opening is cropped rather than stretched.
[storefrontPhoto(at:trade:)](../../plugins/buildings/src/StorefrontPhoto.swift)
leads with the tenant’s trade, then the other shop photographs, so a long
front does not copy one plate. [ShopFront.layout](../../plugins/buildings/src/RegionalStorefronts.swift)
shares the tenant boundaries with the skyline and uses the selected
shop’s sign coordinates for projecting lettering. The [neighborhood sheets](FACADES.md#harbor-district-building-sheets)
combine 32 blank fascias with 16 square and 16 wide named shops.
`StorefrontPhoto.uv` samples the measured frame and glass. The fascia is
masonry: shop names come from the shop-sign sheet, including at skyline.
Hotels and villas use the catalogue’s
`entrance` trade.
Damaged panes retain their UVs, and [RoomProjection.glass](../../plugins/city/render/RoomProjection.swift)
adds view-dependent reflections at close range.
[ElevationBuilder.ground](../../plugins/buildings/src/RegionalEntrances.swift) uses
[StreetBay](../../plugins/buildings/src/StorefrontPhoto.swift) shutters for garage
openings and personnel doors for service openings. The paint on a closed
shop follows the shutter UVs.
Run `Tests/check.sh buildings` here for the shop fixture.

For **façade panels and recessed windows**, [ElevationBuilder.surface](../../plugins/buildings/src/LCPlate.swift)
cuts the photograph around the manifest rectangles. [ElevationBuilder.lining](../../plugins/buildings/src/FacadeCut.swift)
closes all four sides of a recess. [LCPlate.revealBounds](../../plugins/buildings/src/LCPlate.swift)
extends a narrow strip of the photographed trim through the recess, limited
by the wall edge and nearby openings. [WindowBay.inset](../../plugins/buildings/src/LCWindowBay.swift)
uses the measured setback for glass hits. Street bays use
[FacadeBand.subtract](../../plugins/buildings/src/LCOpenings.swift) for openings and
[ElevationBuilder.window](../../plugins/buildings/src/RegionalWindows.swift) for
dividers and reflective glass. [RoomProjection.windowVisibility](../../plugins/city/render/RoomProjection.swift)
shades glass along the jambs and head. Run `games/harbor-district/Tests/check.sh buildings`
for the mixed opening, triangle winding and shading checks in
[GlassTests](Tests/GlassTests.swift).

For **building façade textures**, [LCPhotoRecord.records](../../plugins/buildings/src/LCPhotoRecord.m)
reads [the viewer manifest](../../plugins/buildings/textures/facades/manifest.json).
[PhotoElevation](../../plugins/buildings/src/PhotoElevation.swift) matches an upper,
office or tower front to a surveyed span. [CityMaterials.palette](../../plugins/city/render/CityMaterials.swift)
binds the [viewer material](../../plugins/buildings/src/LCTextureCatalog.m) with clamped UVs.
[LCPhotoRecord.plate](../../plugins/buildings/src/LCPlate.swift) maps the whole photo
and its measured openings to wall coordinates. Each cut and surviving pane
keeps the original UV transform. The skyline uses one quad per exposure.
[BuildingTests](Tests/BuildingTests.swift) checks coverage, damage and detail transitions.

For **street bays and roof details**, [ArchitectureCatalog.file](../../plugins/buildings/src/RegionalFacades.swift)
resolves [architecture textures](../../plugins/buildings/textures/architecture).
[RoomProjection.glass](../../plugins/city/render/RoomProjection.swift) uses the six reflection
faces in [environment textures](../../plugins/buildings/textures/environment).
Run `Tests/check.sh assets` to verify the photographs, measured marks, sheet
padding and seams. See [building sheets](FACADES.md#harbor-district-building-sheets).

[NearbyRoofs.facing](../../plugins/city/tools/city/buildings/compiler.py) checks the finished
lots across narrow alleys. Bit 7 of the wall kind marks a float roof height
immediately after the four light samples. [Wall.roofBand](../../plugins/buildings/src/RegionalPlans.swift)
reserves the same masonry rows for rendering and window hits at every detail level.
[Wall.mural](../../plugins/buildings/src/RegionalFacades.swift) fits a single 4–6 m print to
a blank wall or roof band. [ElevationBuilder.streetArt](../../plugins/buildings/src/LCBuildingGenerator.swift)
draws it over the original wall finish. The [print packer](../../plugins/city/tools/textures/pack-street-art.py)
sets original lettering in macOS fonts, with eight transparent 512 × 256 cells
in a 1024 × 1024 atlas. [SurveyReview](../../plugins/city/tests/SurveyReview.swift) checks placement
and frames both sides of the building with `--murals`.
The stairwell core
reserves lobby space and locates the rooftop enclosure. Run
`Tests/check.sh buildings` to check the window grid, glass hits and façade
material across detail levels.

For **wide building splits**, [BuildingCompiler.lots](../../plugins/city/tools/city/buildings/compiler.py)
uses an exposed frontage of at least 36 m for two lots or 54 m for three.
It shifts cuts clear of doors and corners, trying two lots if three would
fragment the footprint. This applies to multi-storey street buildings.
Already divided rows, raised parts, shelters, garages and footprints with vehicle openings keep
their planned geometry. Each lot gets its own plan, roof, collision,
tenant list and façade seed. [BuildingCompiler.build](../../plugins/city/tools/city/buildings/compiler.py)
steps the roofs by up to two storeys, leaving clearance for overhead structures.
Only the exposed part of a shared wall is drawn. A one-storey rise can also
set the storefront back 1.15 m on a deep enough lot without mapped doors
or an existing covered walk. The street footprint stays fixed. Check
`test_wide_frontages_form_complete_lots` in
[check-building-parts.py](../../plugins/city/tests/check-building-parts.py) and the split
counts from each city cook.

For **blank walls and stretched textures**, [blindWallSlot](../../plugins/buildings/src/RegionalFacades.swift)
chooses a repeating material for blind walls, wide gaps between storefronts,
garage panels and [vertical gables](../../plugins/buildings/src/BuildingRoofs.swift).
[blindUV](../../plugins/buildings/src/RegionalWallMesh.swift) projects metres along the wall
and down from the roof. [SurfaceTile](../../plugins/city/render/CityScenery.swift) sets the repeat
to two metres on each axis. [ArchitecturePhotos.panels](../../plugins/city/render/CityScenery.swift)
uses the same physical repeat for the imported cladding.
[The panel catalogue](../../plugins/city/tools/textures/urban-street.csv) separates industrial
metal panels from mineral finishes on ordinary commercial walls.
Check the UV spans with `Tests/check.sh buildings`. For an approved visual
review, `review <map-directory> --facades <output-directory>` in [SurveyReview](../../plugins/city/tests/SurveyReview.swift)
frames the station shops and upper floors.

For **oblique façade and arch previews**, run [SurveyReview](../../plugins/city/tests/SurveyReview.swift)
with `games/harbor-district/Data/Maps/Smena --facade-cuts <output-directory>`.
Use an existing output directory. `Facade.png` and `Arch.png` show the
[test wall](Tests/FacadeCutFixture.swift) with a local finish, an extra
row of windows and directional light for inspecting the reveals.

For **GPU stencil Boolean subtraction** on mapped façades, build the manual
[StencilReview](../../plugins/city/tests/StencilReview.swift) comparison on a Mac with Metal.

```sh
review=build/HarborChecks/Reviews/StencilReview
make -j4 -f games/harbor-district/Tests/Checks.mk review=StencilReview "$review/review"
"$review/review" games/harbor-district/Data/Maps/Smena "$review"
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
[layout](Swift/DistrictDefinition.swift) drives [GarageGate](Swift/World.swift),
[vehicle barriers](Swift/CarPhysics.swift) and [GarageRenderer](../../plugins/city/render/GarageRenderer.swift).
The node and lane supply vehicle access and the lowest posted height.
`GarageGate.admits` compares that limit to the height measured from the
vehicle mesh. The shutter must also clear the vehicle physically.
GarageRenderer thickens the cut's sides and ceiling away from the vehicle
so the exterior remains visible through adjacent parking bays. The map
supplies the floor. The shutter rolls up to the lintel. `HarborContactVisibility` shades the frame,
floor contacts and shutter against the local walls. [CityBatch.parkingColumns](../../plugins/buildings/src/RegionalParking.swift)
keeps parking deck columns clear below the lintel.

To add **garage bollards or other street fixtures**, follow the
[Scener workflow](../../plugins/city/tools/props/STREET_PROPS.md#start-a-new-model). A parking
entrance alone does not establish that bollards are present. Keep fixture
placement separate from the gate. Load both distance models through
[StreetPropRenderer.Mesh](../../plugins/city/render/StreetPropRenderer.swift). Wear belongs
in the shared colour tile. [Bake vertex AO](../../plugins/city/tools/props/STREET_PROPS.md#bake-wear-and-occlusion-separately)
against the assembly and floor at each distance. From `games/harbor-district`,
run `python3 -B ../../plugins/city/tests/check-prop-bakes.py --audit` to check the cooked kit.

### City camera and lighting

| To change | Look here |
| --- | --- |
| Daylight, fog and sky | [CityRenderer.init](../../plugins/city/render/CityRenderer.swift) sets ambient fill, sun, shadows and fog colour. `update` adjusts fog distances with height. [CoastRenderer.sky](../../plugins/city/render/CoastRenderer.swift) supplies the panorama. |
| Framing and obstruction | `HarborRenderer.updateCamera` and `followEye` use [FollowCamera.frame](Swift/CitySectors.swift) and [CityMap.cameraScale](../../plugins/city/src/CityMap.swift) plus [rail clearance](../../plugins/city/render/RailCameraClearance.swift). |
| Photo mode and HUD | [HarborSession.savePhoto()](Swift/HarborSession.swift) uses the gameplay camera. [HUD](Swift/HUD.swift) draws separately. |

[HarborRenderer.init](Swift/HarborRenderer.swift) creates an unfiltered camera.
The flight post-processing setting `r_post` has no effect on Harbor gameplay
or photos. Run [check-camera-render.sh](../../plugins/city/tests/check-camera-render.sh) to
verify that the camera has no post-processing technique and check streaming
and scene ownership in [CameraReview](../../plugins/city/tests/CameraReview.swift).
[CityProfile](../../plugins/city/tests/CityProfile.swift) measures street and overhead views.

**Static ambient occlusion (AO) and sky visibility.** During map preparation,
[Skyline](../../plugins/city/tools/city/terrain/lighting.py) samples roof heights in eight directions
at 2, 6 and 14 m. A building across a wider street can fall outside every
sample. [BuildingCompiler.compile](../../plugins/city/tools/city/buildings/compiler.py) stores four
`Skyline.samples` values per wall in `buildings.plan`.
[ElevationBuilder.shade](../../plugins/buildings/src/RegionalWallMesh.swift) interpolates them
across the façade and adds local shading inside recessed entrances.
[write_terrain](../../plugins/city/tools/city/terrain/mesh.py) stores `Skyline.ground_light` on a metre
grid in `terrain.plan`. [TerrainTile.light](../../plugins/city/src/TerrainPlan.swift) combines
it with the visibility through covered walkway openings. Garage interiors
use a separate depth falloff in [GarageRenderer](../../plugins/city/render/GarageRenderer.swift).

**Elevated stations.** [elevated_line](../../plugins/city/tools/city/traffic/rail.py) supplies
two side platforms and street stairs. [RailStationArt.assemble](../../plugins/city/render/RailStationArt.swift)
spans the stair landings with a mezzanine below the tracks.
[RailSteelwork.array](../../plugins/city/render/RailSteelwork.swift) repeats canopy frames, lamps,
railings and steps before the renderer computes local shadows and camera clearance.
[RailFinish.palette](../../plugins/city/render/RailFinish.swift) binds the [photographs and prints](Art/Rail/README.md)
to the steelwork independently of map material indices. [SurveyReview](../../plugins/city/tests/SurveyReview.swift)
checks the mesh and captures platform and street views with `--stations`.

**Elevated rail lighting.** [HarborRailVisibility](../../plugins/city/render/RailAO.h) combines
local contact shadows with overhead sky fill. Upward faces see the full sky
and downward faces receive only indirect fill. [RailGroundLight](../../plugins/city/render/RailGroundLight.swift)
projects the assembled deck and mezzanine footprints into a softened mask.
[VehicleOcclusion.shadeRail](../../plugins/city/render/VehicleOcclusion.swift) samples it on the
street, including the sidewalks and paint, alongside the moving vehicle AO.

**Darker lower floors and green tree shade.** [BuildingLight.palette](../../plugins/city/render/BuildingLight.swift)
applies a street-level height gradient to the building materials.
Each tree contributes a soft sphere around its crown to one static volume
when the map loads. Overlaps keep the strongest shade.
[world_props](../../plugins/city/tools/city/output.py) selects the tree model from its position.

Run [check-street-ao-render.sh](../../plugins/city/tests/check-street-ao-render.sh) to check
contact shading and vertex colours on streets and walls at all building
detail levels.

## Where to make a change

| Change | Start here | Check |
| --- | --- | --- |
| Camera or lighting | [City camera and lighting](#city-camera-and-lighting) | Check the diff for tuning. [SurveyReview](../../plugins/city/tests/SurveyReview.swift) uses the game camera for street and elevated views. |
| Device sampling or a new shared control | [Input](../../sources/input/Input.h) | [Engine checks](../../tools/run-unit-checks.sh) |
| What a control means in Harbor | [HarborMode](Native/HarborMode.m) and [HarborSession](Swift/HarborSession.swift) | [Playthrough](Tests/Playthrough.swift) for the resulting intent |
| Mission completion or a new pedestrian reaction | [Mission](Swift/Mission.swift) and [World](Swift/World.swift) | [Playthrough](Tests/Playthrough.swift) and [PedestrianTests](Tests/PedestrianTests.swift) |
| A walk, idle or run take | [Motion set](Data/People/motions.json) and [character workflow](CHARACTERS.md) | [Package validator](Tests/check-mixamo-package.py) and [PeopleReview](Tests/PeopleReview.swift) |
| Buildings and storefronts | [Building generation](#building-generation) | `assets` for textures, `geometry` for meshes and UVs, `buildings` for world integration |
| Street props | [Survey](../../plugins/city/tools/city/survey.py) and [street guide](STREETS.md) | [PlacementTests](Tests/PlacementTests.swift), [SectorTests](Tests/SectorTests.swift) and [StreetPropsReview](../../plugins/city/tests/StreetPropsReview.swift) |

## Checks and previews

Follow the [check selection and preview rules](AGENTS.md#harbor-district-iteration).
Only the Swift groups can compile test binaries.

| Task | Entry point | What runs |
| --- | --- | --- |
| Compile the game or package the app | [Build map](../../ARCHITECTURE.md#compile-or-package) | Native compilation and app packaging have separate targets. |
| Routine texture edits | `games/harbor-district/Tests/check.sh assets` | Runs [storefront](../../plugins/city/tests/check-storefronts.py), [architecture](../../plugins/city/tests/check-architecture.py) and [catalogue](../../plugins/city/tests/check-facade-catalog.py) checks in parallel without generated maps. Run the catalogue script without `--assets-only` to include map plans and window sheets. |
| Building geometry | `games/harbor-district/Tests/check.sh geometry` | [BuildingTests.checkGeometry](Tests/BuildingTests.swift) checks wall contacts, street bay UVs, shop signs and detail transitions before the Metal and traffic paths. |
| Simulation and data | [Tests/check.sh](Tests/check.sh) → [Checks.mk](Tests/Checks.mk) → [Checks.swift](Tests/Checks.swift) | Use a [group](AGENTS.md#harbor-district-iteration), for example `games/harbor-district/Tests/check.sh playthrough`, or omit arguments for all groups. SceneKit vehicle physics needs Metal. The camera and HUD are outside this binary. |
| District preparation | `games/harbor-district/Tests/check.sh survey` | [check-survey.py](../../plugins/city/tests/check-survey.py) checks images and cache invalidation without compiling Swift. For actual sidewalk geometry see [small map examples](AGENTS.md#harbor-district-streets). |
| Manual camera or artwork review | [build-review.sh](Tests/build-review.sh) and the selected Swift review in [City](../../plugins/city/tests) or [Harbor](Tests) | The script builds a review executable and copies it to the caller's output directory. Running it takes the requested views. A parameter-only edit needs only a diff check. |

The `district` group runs [map and road checks](Tests/DistrictTests.swift).
The `buildings` group includes `geometry` and runs the district [building and storefront checks](Tests/BuildingTests.swift)
and [ground coverage and curb checks](Tests/GroundTests.swift). Each of
`district`, `buildings` and `simulation` also runs one shard of the
[traffic circuits](Tests/TrafficTests.swift). Run all groups for traffic changes.

[Checks.mk](Tests/Checks.mk) compiles the optimized `HarborSimulation`
module and its testable interface in parallel. Once the interface is ready,
Swift can compile the checks with debug assertions while the simulation
objects finish. The [output map](../../tools/swift-output-map.py) gives
each file a stable object and dependency path under `build/HarborChecks/`.

| Directory | Reused work |
| --- | --- |
| `ModuleCache/` | Apple SDK imports shared by the simulation and checks |
| `Simulation/` | Game objects and the Swift interface imported by the tests |
| `Tests/` | Check objects, rebuilt independently after test edits |
| `Reviews/<name>/` | Each manual review tool's own objects |

For a cold measurement, use a fresh directory under `build/` and time
`MAKEFLAGS="root=$dir" games/harbor-district/Tests/check.sh`. Repeat with
the same directory for a warm measurement. Both runs execute all groups
against the current data. A rebuild with cached simulation objects measures
test iteration separately and must be reported separately.
