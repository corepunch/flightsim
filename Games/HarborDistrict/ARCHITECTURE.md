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
   [LocalGameMode](../../Sources/App/App.h) protocol. It passes the selected map
   path, scene, camera, local parent and WorldScene into Swift.
   The compiler emits `HarborDistrict-Swift.h` for this call. [GameBridge.h](Swift/GameBridge.h)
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
                                │               ├─ CarPhysics → SCNPhysicsVehicle
                                │               ├─ CityMap and CitySectors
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

The solver runs on a level road plane. [CityRenderer](Swift/CityRenderer.swift)
samples the street or bridge across all four tire treads and fits pitch and roll
to their heights. When a curb runs diagonally under the car, each hub takes up
the difference between the road plane and its contact point. Parked cars reuse
the resulting transform until they move. Both detail levels share the same
body pose. World handles broken windows and the choice of bridge deck.

[VehicleOcclusion](Swift/VehicleOcclusion.swift) uses that pose and each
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

Group scripts by the content they produce. Keep each command beside its
Python helpers and put standalone checks in [Tests](Tests). Paths below
start in `Games/HarborDistrict`.

| Content | Entry point | Check |
| --- | --- | --- |
| Characters, clothing and motion | [Characters/cook-mixamo-cast.py](Tools/Characters/cook-mixamo-cast.py) builds meshes with [character_art.py](Tools/Characters/character_art.py) and writes USD with [mixamo_format.py](Tools/Characters/mixamo_format.py). | [check-head-mesh.py](Tests/check-head-mesh.py), [check-mixamo-package.py](Tests/check-mixamo-package.py) |
| Street furniture, foliage and piers | [Props/pack_street_props.py](Tools/Props/pack_street_props.py) and the other mesh packers read [Scener prefabs](Tools/Scener/prefabs). | [check-prop-bakes.py](Tests/check-prop-bakes.py) |
| Facades and ground textures | [Textures](Tools/Textures) contains the [door packer](Tools/Textures/pack-doors.py), [sheet importer](Tools/Textures/import-building-sheets.py) and [street surfaces](Tools/Textures/cook-street-block.py). | `Tests/check.sh assets` for façade art, `Tests/check.sh survey` for terrain |
| Building sheets and resolution | [pack](Tools/Textures/pack-building-facades.py) splits [nine masters](Art/BuildingSheets) and writes [catalog.json](Data/Architecture/catalog.json). [ArchitectureCatalog.file](../../Plugins/Buildings/src/RegionalFacades.swift) fixes the building texture directory. | `Tests/check.sh assets` |
| Cars, buses and trains | [Vehicles/cook-vehicles.py](Tools/Vehicles/cook-vehicles.py) reads [lineup profiles](Tools/Vehicles/VehicleSource/Lineup.json). | Run `python3 -B Tests/check-panel-sedan.py` with the same Python as [cook-vehicles.sh](Tools/Vehicles/cook-vehicles.sh). |
| Quest packs | [Quests/cook-quests.sh](Tools/Quests/cook-quests.sh) compiles [quest scripts](QUESTS.md). | [check-quest-authoring.sh](Tests/check-quest-authoring.sh) |
| Terrain, streets, buildings and rail | [Smena.json](Maps/Smena.json) feeds [district.cook](Tools/city/district.py). | [Small geometry cases](Tests/check-survey-square.py) and `Tests/check.sh district` |

Keep inspection scripts outside [city](Tools/city). The map build tracks
Python files there as inputs, so changing a viewer would invalidate maps.

## Building generation

Start with the row for the requested change. The Python compiler decides what exists.
[LCBuildingGenerator.generate](../../Plugins/Buildings/src/LCBuildingGenerator.swift) is the
headless building mesh API. Pass decoded [RegionalBuilding](../../Plugins/Buildings/src/RegionalPlans.swift)
plans and either `detail:` for the whole batch or `levels:` with one detail
per plan. Optional `broken:` and `garages:` inputs describe damaged panes
and garage clearance. The output contains optional shell, upper and street
meshes. [BuildingTests](Tests/BuildingTests.swift) exercises the same API as
[CityMapRenderer](Swift/CityMapRenderer.swift) without loading SceneKit.
The standalone catalogue and the district both call this generator.
[ElevationBuilder.surface](../../Plugins/Buildings/src/LCPlate.swift) cuts the
walls and fits the openings. The game tracks hits in [WindowDamage.strike](Swift/Buildings/WindowDamage.swift).
[CityBatch.deck and RegionalBuilding.elevation](../../Plugins/Buildings/src/LCSurvey.swift)
build decks and split window courses at blind bands. [BuildingRoofs](../../Plugins/Buildings/src/BuildingRoofs.swift) supplies
roof finishes and placement. [LCLayoutStoreys](../../Plugins/Buildings/src/LCFacade.h)
keeps the ground floor and upper bands within the surveyed height.
[GarageRenderer](Swift/GarageRenderer.swift) passes the simulation's lift
fraction to [LCRollingShutter.setOpen](../../Plugins/Buildings/src/LCRollingShutter.m).

| Change | Entry point |
| --- | --- |
| Missing shop or wrong wall | [street_businesses](Tools/city/buildings/premises.py), [retail rules](Tools/city/buildings/facades.py) |
| Door positions, shop bays | [frontage](Tools/city/buildings/compiler.py), [street_plan](Tools/city/buildings/architecture.py) |
| First floor, entrances, shutters | [ground](../../Plugins/Buildings/src/RegionalEntrances.swift) |
| Signs, awnings, marquees | [storefronts](../../Plugins/Buildings/src/RegionalStorefronts.swift) handles both tenant signs and photographed shops. [ShopPrint](../../Plugins/Buildings/src/RegionalFacades.swift) selects artwork. |
| Wide buildings, footprint splits, party walls | [BuildingCompiler.lots and build_lot](Tools/city/buildings/compiler.py) |
| Upper floors, hotel façades, LOD | [upperFloors and row](../../Plugins/Buildings/src/LCBuildingGenerator.swift), [FacadeImage.choices](../../Plugins/Buildings/src/RegionalFacades.swift) |
| Tileable façade selection and window alignment | [FacadeImage and FacadeFit](../../Plugins/Buildings/src/RegionalFacades.swift), [StorefrontPhoto](../../Plugins/Buildings/src/StorefrontPhoto.swift), [window](../../Plugins/Buildings/src/RegionalWindows.swift), [façade workflow](FACADE_WORKFLOW.md) |
| Shared panels and contact shading | [facadePanel, shade, finishWall](../../Plugins/Buildings/src/RegionalWallMesh.swift) |
| Parking decks | [parkingBays and parkingColumns](../../Plugins/Buildings/src/RegionalParking.swift) |

For a screenshot, check the map used by that build. The Mac app reads
`build/HarborDistrict.app/Contents/Resources/Games/HarborDistrict/Data/Maps/<city>/buildings.plan`
through [RegionalPlans](../../Plugins/Buildings/src/RegionalPlans.swift). A separate playable cache
can be older. Compare the relevant wall with the district plan before changing placement.
For mesh edits run `Games/HarborDistrict/Tests/check.sh buildings` from the root.
Register new Swift files in [Checks.mk](Tests/Checks.mk).

## City data and rendering

[Smena.json](Maps/Smena.json) defines Port Fortune and its eight neighbourhoods.
The [plan format](STREETS.md) documents the coordinate frame and dimensions.
[prepare_cities.prepare](Tools/prepare_cities.py) checks source and output
digests before running [cook.py](Tools/cook.py). Generation writes a staging
directory and installs the complete set in `Data/Maps/Smena`.
[HarborData](Swift/DistrictDefinition.swift) loads that directory or the
compiled map selected by `cl_harborMap`.

[district.terrain](Tools/city/district.py) samples a rectangular height map
every five metres. `streets` splits intersecting axes, sweeps each profile
and subtracts asphalt from all sidewalks and paths. [driveway_ramps](Tools/city/streets/driveways.py)
joins adjacent curb cuts. [write_terrain](Tools/city/terrain/mesh.py) stores
the ground and surface contours together. [TerrainPlan](Swift/TerrainPlan.swift)
uses the same relief on both sides of each curb. [write_props](Tools/city/output.py)
adds the local height and ramp rise to street fixtures.

[district.frontages](Tools/city/district.py) fits each district’s ordered lot
forms to directed street rows and aligns shared walls before grid rounding.
`buildings` checks the rows and explicit buildings against each other, parks
and public surfaces. It places shops just inside the entrance wall. [DistrictBuildings](Tools/city/buildings/facades.py)
supplies the wall finish, lobby and retail records for [BuildingCompiler](Tools/city/buildings/compiler.py).
[RegionalBuilding](../../Plugins/Buildings/src/RegionalPlans.swift) reads the optional VBP6
roof (bit 5) and façade (bit 6) in that order. The façade owns the main
front’s tenants. [BuildingRoofs](../../Plugins/Buildings/src/BuildingRoofs.swift) uses the
roof triangles and finish independently of the storefronts.
[Building uses](BUILDING_TYPES.md) lists the available classes.

[play](Tools/city/play.py) derives road markings, [through routes and walks](Tools/city/traffic/routes.py),
[signals](Tools/city/traffic/signals.py), [parking](Tools/city/traffic/parking.py)
and the player start. The first stall in `activity.json` belongs to the starter car.
[World.populate](Swift/World.swift) streams walkers and cars near the player.
[CityMap](Swift/CityMap.swift) loads collision geometry and routes.

[elevated_line](Tools/city/traffic/rail.py) offsets two tracks from a named
street, fits stairs and places pairs of supports along the road. It reserves
the entire approach to each garage. [ElevatedRail.columns](Swift/ElevatedRail.swift)
adds supports and stair flights to collision. [Transit](Swift/Transit.swift)
moves the trains. The [district review](Tests/SurveyReview.swift) accepts a
compiled map path followed by `--drive` for rail contact, traffic, boarding
and garage manoeuvres. Image modes take `--streets`, `--garages` or
`--facade-cuts` followed by an existing output directory.

For **ground floors and hotel façades**, [RegionalBuilding.Wall.hasBase](../../Plugins/Buildings/src/RegionalFacades.swift)
selects the street storey. [RegionalBuilding.floorBase and floorIndex](../../Plugins/Buildings/src/RegionalPlans.swift)
share the street ceiling and upper spacing across the mesh and glazing hits.
A flush frontage can gain up to 1.25 m at street level from the upper floors,
keeping at least 2.69 m per upper storey and the planned roof height.
Parking decks, recessed walks and elevated connections keep their fixed grid.
[StorefrontPhoto](../../Plugins/Buildings/src/StorefrontPhoto.swift)
defines the display bay and its header, pier and sill crops. Its `uv` fits trim
to the panel aspect ratio. When a margin supplies less than 32 pixels per metre,
[RegionalBuilding.storefrontWallSlot](../../Plugins/Buildings/src/RegionalFacades.swift)
continues photographed brick or cladding across the gap. Piers and lintels
share the same 2 m repeat. Blind walls keep their own finish.
[shopOpenings](../../Plugins/Buildings/src/RegionalEntrances.swift) cuts the transom glass
at the bounds from [WindowBay.front](../../Plugins/Buildings/src/LCWindowBay.swift).
The surrounding wall shares the storefront finish. Use `Tests/check.sh buildings`
to check the cut area and UV scale at both street detail levels.
[ElevationBuilder.facadePanel](../../Plugins/Buildings/src/RegionalWallMesh.swift) accepts
dimensions and a photo part. It takes the storefront or the fitted upper
façade from the plan. There is no wall material parameter.
[FacadeImage.choices](../../Plugins/Buildings/src/RegionalFacades.swift) selects the
[tileable façades](FACADES.md#harbor-district-building-sheets) by style
and use. Hotels use the mid and rich families with clean storefronts. Hotels
of eight or more storeys use the tower list. Shorter hotels also use
residential finishes. [WindowBay.Row](../../Plugins/Buildings/src/LCWindowBay.swift) centres
guest-room openings on the photographed windows and limits their height
to 55% of a storey. The mesh and hit tests
share these dimensions. [CityMaterials.glazing](Swift/CityMaterials.swift)
binds the photo separately for the glass. Check with `Tests/check.sh buildings`
and compare the panes at close, flat and skyline detail.
[BuildingCompiler.side_windows](Tools/city/buildings/compiler.py) allows
exposed tower ends with four bays and four upper floors to receive windows
even when the primary frontage is much longer. Check short ends and party
walls with [check-building-parts.py](Tests/check-building-parts.py).

For **ground-floor storefronts, awnings and shop signs**, [ShopFront.layout](../../Plugins/Buildings/src/RegionalStorefronts.swift)
snaps tenant boundaries to piers. The sign and its window frames share the same
span. `ElevationBuilder.shopSigns` uses [LCMarqueeDimensions](../../Plugins/Buildings/src/LCFacade.h)
to vary box width, height and depth by parcel seed and tenant position. Each
flat-topped box stays within the storefront and below the first row of windows.
The customer door anchors the canopy. [SurveyReview](Tests/SurveyReview.swift)
accepts `--storefronts` for the station and two nearby rows.
[SurveyBuildings.facade_record](Tools/city/buildings/premises.py) stores cladding
and tenants. [RegionalBuilding.Facade](../../Plugins/Buildings/src/RegionalPlans.swift) skips
legacy building labels in existing VBP6 plans. Long marquees
use painted panels beside the sign to keep the printed artwork proportionate.
When a display row has no tenant record, its marquee uses one merchant
print from the sign sheet. The canopy spans up to 15 m and can include
glass doors. [ledge](../../Plugins/Buildings/src/RegionalWallMesh.swift)
gives signs over canvas awnings, photographed shops and narrow flush
shopfronts solid sides and an underside at both street detail levels.
Narrow fronts fit their signs to the available space,
and arcades provide their own shelter. `ElevationBuilder.canvas` stretches one sloped sheet from the wall
to the folded edge. At close range, tapered steel brackets support it at the
ends and at intervals of up to 3 m. [CityMaterials.awning](Swift/CityMaterials.swift)
uses the fine grain of the plaster photo under solid or striped dye.
[ShopPrint](../../Plugins/Buildings/src/RegionalFacades.swift) uses the category, building seed
and tenant order across all walls to choose a sign and matching trim.
`ElevationBuilder.printSign` maps the full print onto the lit face at both
street detail levels. A close marquee has a smaller trade emblem on each
return. [ArchitecturePhotos.shopSigns](Swift/CityScenery.swift) loads the
[sign sheet](Art/Storefronts/README.md#shop-signs) at full resolution.
Run `Tests/check.sh assets` for the print cells and `Tests/check.sh geometry`
for UVs and placement.
Only tenant signs and photographed storefronts in `streetFinish` can add
awnings. Ordinary entrances and residential windows ignore legacy VBP6
canopy hints.
[GarageRenderer](Swift/GarageRenderer.swift) mounts a parking sign beside
the gate and omits it on designated exits. The window guards use
the same [ironGuard](Swift/CityMaterials.swift) finish for bars and caps.

For **first floor textures, garage doors and hotel entrances**, see the
[street sheets](Art/Storefronts/README.md). Run `Tests/check.sh assets`
to verify their measurements and packed sizes.
[street_photo](Tools/Textures/pack-building-facades.py) packs whole shopfronts
and records the measured openings in the catalogue. [RegionalBuilding.storefrontRun](../../Plugins/Buildings/src/StorefrontPhoto.swift)
fits complete photos across a wall using the original aspect and street height.
[storefrontPhoto(at:trade:)](../../Plugins/Buildings/src/StorefrontPhoto.swift)
uses the tenant’s trade when a matching display exists. [ShopFront.layout](../../Plugins/Buildings/src/RegionalStorefronts.swift)
shares the tenant boundaries with the skyline and uses the selected
shop’s sign coordinates for projecting lettering. The [neighborhood sheets](FACADES.md#harbor-district-building-sheets)
combine 32 blank fascias with 16 square and 16 wide named shops.
`StorefrontPhoto.uv` samples the measured frame and glass so signs above
the frame never repeat as trim. Hotels and villas use the catalogue’s
`entrance` trade.
Damaged panes retain their UVs, and [RoomProjection.glass](Swift/RoomProjection.swift)
adds view-dependent reflections at close range.
[ElevationBuilder.ground](../../Plugins/Buildings/src/RegionalEntrances.swift) uses
[StreetBay](../../Plugins/Buildings/src/StorefrontPhoto.swift) shutters for garage
openings and personnel doors for service openings. The paint on a closed
shop follows the shutter UVs.
Run `Tests/check.sh buildings` here for the shop fixture.

For **façade panels and recessed windows**, [ElevationBuilder.row](../../Plugins/Buildings/src/LCBuildingGenerator.swift)
splits a storey at the window bounds. [FacadeBand.subtract](../../Plugins/Buildings/src/LCOpenings.swift)
emits the strips between openings from left to right when building a mesh.
Each `FacadeCut` describes a profile in wall coordinates and a depth along
local +Z. `ElevationBuilder.subtract` emits
the remaining masonry. `lining` uses the same
profile for all four interior faces. An arched head shares its
chords with the vault. The district compiler currently selects rectangular cuts.
[WindowBay.inset](../../Plugins/Buildings/src/LCWindowBay.swift) sets the glazing setback.
[ElevationBuilder.window](../../Plugins/Buildings/src/RegionalWindows.swift) keeps dividers for
street-level and damaged windows. It uses the façade photograph for the
window backing at both street detail levels. The close mesh adds reveals
and reflective glass. [ElevationBuilder.lining](../../Plugins/Buildings/src/FacadeCut.swift)
folds the adjacent photograph into each upper jamb, head and sill. The UVs
meet the wall at the opening edge and stay within the adjoining masonry.
[RoomProjection.windowVisibility](Swift/RoomProjection.swift)
shades glass along the jambs and head. The bottom face closes the cut with
ordinary wall lighting. [pack_courses](Tools/Textures/pack-building-facades.py)
fits the glazing above a continuous band of masonry for all three detail
levels. The skyline shows the complete façade bay with its baked glazing.
Vertex colors carry only light and contact shadows on the wall photographs. Run `Games/HarborDistrict/Tests/check.sh buildings`
for the mixed opening, triangle winding and shading checks in
[GlassTests](Tests/GlassTests.swift).

For **building façade textures**, [ArchitectureCatalog.file](../../Plugins/Buildings/src/RegionalFacades.swift)
resolves every building image directly in [Data/Architecture](Data/Architecture).
[ArchitecturePhotos.building](Swift/CityScenery.swift) loads fitted photos at full
resolution. [RoomProjection.glass](Swift/RoomProjection.swift) uses the six
reflection faces in [Data/Environment](Data/Environment).
The [catalogue](Data/Architecture/catalog.json) records dimensions, JPEG quality
where known, window pixels and ordered choices by building use. Its grid
measurements drive the wall, glazing and hit tests.

For **mapping windows on a façade**, [elevations](Tools/Textures/import-building-sheets.py)
aligns [measured openings](Tools/Textures/elevations.csv) to 128 px cells.
[upper_floors](Tools/Textures/pack-building-facades.py) splits each sheet
into eight 2 × 4 grids and joins the edges within the outer piers.
[FacadeFit.windowCell](../../Plugins/Buildings/src/RegionalFacades.swift)
uses the complete 2 × 4 photo grid before assigning the next two grids
the family's 16 cells from the 8 × 8 window sheet. The expanded layout
provides 24 different backings without widening the stored textures.
[CityMaterials.glazing](Swift/CityMaterials.swift) decodes these addresses
at close and flat detail. The skyline keeps the original photograph.
[WindowAtlas.bake](Tools/city/buildings/architecture.py) uses the same
sheet for street layouts. Run `Tests/check.sh assets` to verify the catalogue,
padding, seams and source coverage. See [building sheets](FACADES.md#harbor-district-building-sheets)
for the commands.

For **building façade texture coverage**, [FacadeImage](../../Plugins/Buildings/src/RegionalFacades.swift)
maps each catalogue entry to its wall and glazing slots.
[CityMaterials.palette](Swift/CityMaterials.swift) binds the same repeating
texture for the fitted wall and glazing. The building seed chooses the tile
and a whole-cell offset (`facadeOrigin`). Tall façades align the bottom
of the source photo with the storefront. [ElevationBuilder.upperFloors and row](../../Plugins/Buildings/src/LCBuildingGenerator.swift)
start at that offset on the top floor and advance one cell per bay and
storey. [facadePanel](../../Plugins/Buildings/src/RegionalWallMesh.swift) maps the cut wall through
`FacadeBay.uv`. A damaged window retains its selected `photoCell`.
Each VBP6 window wall carries one continuous run, including above the
entrance. The skyline spans each uninterrupted set of rows with one quad.
[NearbyRoofs.facing](Tools/city/buildings/compiler.py) checks the finished
lots across narrow alleys. Bit 7 of the wall kind marks a float roof height
immediately after the four light samples. [Wall.roofBand](../../Plugins/Buildings/src/RegionalPlans.swift)
reserves the same masonry rows for rendering and window hits at every detail level.
[Wall.mural](../../Plugins/Buildings/src/RegionalFacades.swift) fits a single 4–6 m print to
a blank wall or roof band. [ElevationBuilder.streetArt](../../Plugins/Buildings/src/LCBuildingGenerator.swift)
draws it over the original wall finish. The [print packer](Tools/Textures/pack-street-art.py)
sets original lettering in macOS fonts, with eight transparent 512 × 256 cells
in a 1024 × 1024 atlas. [SurveyReview](Tests/SurveyReview.swift) checks placement
and frames both sides of the building with `--murals`.
The stairwell core
reserves lobby space and locates the rooftop enclosure. Run
`Tests/check.sh buildings` to check the window grid, glass hits and façade
material across detail levels.

For **wide building splits**, [BuildingCompiler.lots](Tools/city/buildings/compiler.py)
uses an exposed frontage of at least 36 m for two lots or 54 m for three.
It shifts cuts clear of doors and corners, trying two lots if three would
fragment the footprint. This applies to multi-storey street buildings.
Already divided rows, raised parts, shelters, garages and footprints with vehicle openings keep
their planned geometry. Each lot gets its own plan, roof, collision,
tenant list and façade seed. [BuildingCompiler.build](Tools/city/buildings/compiler.py)
steps the roofs by up to two storeys, leaving clearance for overhead structures.
Only the exposed part of a shared wall is drawn. A one-storey rise can also
set the storefront back 1.15 m on a deep enough lot without mapped doors
or an existing covered walk. The street footprint stays fixed. Check
`test_wide_frontages_form_complete_lots` in
[check-building-parts.py](Tests/check-building-parts.py) and the split
counts from each city cook.

For **blank walls and stretched textures**, [blindWallSlot](../../Plugins/Buildings/src/RegionalFacades.swift)
chooses a repeating material for blind walls, wide gaps between storefronts,
garage panels and [vertical gables](../../Plugins/Buildings/src/BuildingRoofs.swift).
[blindUV](../../Plugins/Buildings/src/RegionalWallMesh.swift) projects metres along the wall
and down from the roof. [SurfaceTile](Swift/CityScenery.swift) sets the repeat
to two metres on each axis. [ArchitecturePhotos.panels](Swift/CityScenery.swift)
uses the same physical repeat for the imported cladding.
[The panel catalogue](Tools/Textures/urban-street.csv) separates industrial
metal panels from mineral finishes on ordinary commercial walls.
Check the UV spans with `Tests/check.sh buildings`. For an approved visual
review, `review <map-directory> --facades <output-directory>` in [SurveyReview](Tests/SurveyReview.swift)
frames the station shops and upper floors.

For **oblique façade and arch previews**, run [SurveyReview](Tests/SurveyReview.swift)
with `Games/HarborDistrict/Data/Maps/Smena --facade-cuts <output-directory>`.
Use an existing output directory. `Facade.png` and `Arch.png` show the
[test wall](Tests/FacadeCutFixture.swift) with a local finish, an extra
row of windows and directional light for inspecting the reveals.

For **GPU stencil Boolean subtraction** on mapped façades, build the manual
[StencilReview](Tests/StencilReview.swift) comparison on a Mac with Metal.

```sh
review=build/HarborChecks/Reviews/StencilReview
make -j4 -f Games/HarborDistrict/Tests/Checks.mk review=StencilReview "$review/review"
"$review/review" Games/HarborDistrict/Data/Maps/Smena "$review"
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

For **driveable garage gates**, [garage_bays](Tools/city/buildings/garages.py)
matches authored parking entrances to surface
service lanes, curbs, sidewalks and walls. During map preparation,
[open_walls](Tools/city/buildings/garages.py) splits façade runs around each bay and
[BuildingCompiler.solid](Tools/city/buildings/compiler.py) subtracts the same footprint
from collision below the lintel. The corresponding
[layout](Swift/DistrictDefinition.swift) drives [GarageGate](Swift/World.swift),
[vehicle barriers](Swift/CarPhysics.swift) and [GarageRenderer](Swift/GarageRenderer.swift).
The node and lane supply vehicle access and the lowest posted height.
`GarageGate.admits` compares that limit to the height measured from the
vehicle mesh. The shutter must also clear the vehicle physically.
GarageRenderer thickens the cut's sides and ceiling away from the vehicle
so the exterior remains visible through adjacent parking bays. The map
supplies the floor. The shutter rolls up to the lintel. `HarborContactVisibility` shades the frame,
floor contacts and shutter against the local walls. [CityBatch.parkingColumns](../../Plugins/Buildings/src/RegionalParking.swift)
keeps parking deck columns clear below the lintel.

To add **garage bollards or other street fixtures**, follow the
[Scener workflow](Tools/Props/STREET_PROPS.md#start-a-new-model). A parking
entrance alone does not establish that bollards are present. Keep fixture
placement separate from the gate. Load both distance models through
[StreetPropRenderer.Mesh](Swift/StreetPropRenderer.swift). Wear belongs
in the shared colour tile. [Bake vertex AO](Tools/Props/STREET_PROPS.md#bake-wear-and-occlusion-separately)
against the assembly and floor at each distance. From `Games/HarborDistrict`,
run `python3 -B Tests/check-prop-bakes.py --audit` to check the cooked kit.

### City camera and lighting

| To change | Look here |
| --- | --- |
| Daylight, fog and sky | [CityRenderer.init](Swift/CityRenderer.swift) sets ambient fill, sun, shadows and fog colour. `update` adjusts fog distances with height. [CoastRenderer.sky](Swift/CoastRenderer.swift) supplies the panorama. |
| Framing and obstruction | `CityRenderer.updateCamera` and `followEye` use [FollowCamera.frame and CityMap.cameraScale](Swift/CitySectors.swift) plus [rail clearance](Swift/RailCameraClearance.swift). |
| Photo mode and HUD | [HarborSession.savePhoto()](Swift/HarborSession.swift) uses the gameplay camera. [HUD](Swift/HUD.swift) draws separately. |

[CityRenderer.init](Swift/CityRenderer.swift) creates an unfiltered camera.
The flight post-processing setting `r_post` has no effect on Harbor gameplay
or photos. Run [check-camera-render.sh](Tests/check-camera-render.sh) to
verify that the camera has no post-processing technique and check streaming
and scene ownership in [CameraReview](Tests/CameraReview.swift).
[CityProfile](Tests/CityProfile.swift) measures street and overhead views.

**Static ambient occlusion (AO) and sky visibility.** During map preparation,
[Skyline](Tools/city/terrain/lighting.py) samples roof heights in eight directions
at 2, 6 and 14 m. A building across a wider street can fall outside every
sample. [BuildingCompiler.compile](Tools/city/buildings/compiler.py) stores four
`Skyline.samples` values per wall in `buildings.plan`.
[ElevationBuilder.shade](../../Plugins/Buildings/src/RegionalWallMesh.swift) interpolates them
across the façade and adds local shading inside recessed entrances.
[write_terrain](Tools/city/terrain/mesh.py) stores `Skyline.ground_light` on a metre
grid in `terrain.plan`. [TerrainTile.light](Swift/TerrainPlan.swift) combines
it with the visibility through covered walkway openings. Garage interiors
use a separate depth falloff in [GarageRenderer](Swift/GarageRenderer.swift).

**Elevated stations.** [elevated_line](Tools/city/traffic/rail.py) supplies
two side platforms and street stairs. [RailStationArt.assemble](Swift/RailStationArt.swift)
spans the stair landings with a mezzanine below the tracks.
[RailSteelwork.array](Swift/RailSteelwork.swift) repeats canopy frames, lamps,
railings and steps before the renderer computes local shadows and camera clearance.
[RailFinish.palette](Swift/RailFinish.swift) binds the [photographs and prints](Art/Rail/README.md)
to the steelwork independently of map material indices. [SurveyReview](Tests/SurveyReview.swift)
checks the mesh and captures platform and street views with `--stations`.

**Elevated rail lighting.** [HarborRailVisibility](Swift/RailAO.h) combines
local contact shadows with overhead sky fill. Upward faces see the full sky
and downward faces receive only indirect fill. [RailGroundLight](Swift/RailGroundLight.swift)
projects the assembled deck and mezzanine footprints into a softened mask.
[VehicleOcclusion.shadeRail](Swift/VehicleOcclusion.swift) samples it on the
street, including the sidewalks and paint, alongside the moving vehicle AO.

**Darker lower floors and green tree shade.** [BuildingLight.palette](Swift/BuildingLight.swift)
applies a street-level height gradient to the building materials.
Each tree contributes a soft sphere around its crown to one static volume
when the map loads. Overlaps keep the strongest shade.
[world_props](Tools/city/output.py) selects the tree model from its position.

Run [check-street-ao-render.sh](Tests/check-street-ao-render.sh) to check
contact shading and vertex colours on streets and walls at all building
detail levels.

## Where to make a change

| Change | Start here | Check |
| --- | --- | --- |
| Camera or lighting | [City camera and lighting](#city-camera-and-lighting) | Check the diff for tuning. [SurveyReview](Tests/SurveyReview.swift) uses the game camera for street and elevated views. |
| Device sampling or a new shared control | [Input](../../Sources/Input/Input.h) | [Engine checks](../../Tools/run-unit-checks.sh) |
| What a control means in Harbor | [HarborMode](Native/HarborMode.m) and [HarborSession](Swift/HarborSession.swift) | [Playthrough](Tests/Playthrough.swift) for the resulting intent |
| Mission completion or a new pedestrian reaction | [Mission](Swift/Mission.swift) and [World](Swift/World.swift) | [Playthrough](Tests/Playthrough.swift) and [PedestrianTests](Tests/PedestrianTests.swift) |
| A walk, idle or run take | [Motion set](Data/People/motions.json) and [character workflow](CHARACTERS.md) | [Package validator](Tests/check-mixamo-package.py) and [PeopleReview](Tests/PeopleReview.swift) |
| Buildings and storefronts | [Building generation](#building-generation) | `assets` for textures, `geometry` for meshes and UVs, `buildings` for world integration |
| Street props | [Survey](Tools/city/survey.py) and [street guide](STREETS.md) | [PlacementTests](Tests/PlacementTests.swift), [SectorTests](Tests/SectorTests.swift) and [StreetPropsReview](Tests/StreetPropsReview.swift) |

## Checks and previews

Follow the [build and review opt-in rules](AGENTS.md#harbor-district-iteration).
Only the Swift groups can compile test binaries.

| Task | Entry point | What runs |
| --- | --- | --- |
| Compile the game or package the app | [Build map](../../ARCHITECTURE.md#compile-or-package) | Native compilation and app packaging have separate targets. |
| Routine texture edits | `Games/HarborDistrict/Tests/check.sh assets` | Runs [storefront](Tests/check-storefronts.py), [architecture](Tests/check-architecture.py) and [catalogue](Tests/check-facade-catalog.py) checks in parallel without generated maps. Run the catalogue script without `--assets-only` to include map plans and window sheets. |
| Building geometry | `Games/HarborDistrict/Tests/check.sh geometry` | [BuildingTests.checkGeometry](Tests/BuildingTests.swift) checks wall contacts, street bay UVs, shop signs and detail transitions before the Metal and traffic paths. |
| Simulation and data | [Tests/check.sh](Tests/check.sh) → [Checks.mk](Tests/Checks.mk) → [Checks.swift](Tests/Checks.swift) | Use a [group](AGENTS.md#harbor-district-iteration), for example `Games/HarborDistrict/Tests/check.sh playthrough`, or omit arguments for all groups. SceneKit vehicle physics needs Metal. The camera and HUD are outside this binary. |
| District preparation | `Games/HarborDistrict/Tests/check.sh survey` | [check-survey.py](Tests/check-survey.py) checks images and cache invalidation without compiling Swift. For actual sidewalk geometry see [small map examples](AGENTS.md#harbor-district-streets). |
| Manual camera or artwork review | [build-review.sh](Tests/build-review.sh) and the selected Swift review under `Tests/` | The script builds a review executable and copies it to the caller's output directory. Running it takes the requested views. A parameter-only edit needs only a diff check. |

The `district` group runs [map and road checks](Tests/DistrictTests.swift).
The `buildings` group includes `geometry` and runs the district [building and storefront checks](Tests/BuildingTests.swift)
and [ground coverage and curb checks](Tests/GroundTests.swift). Each of
`district`, `buildings` and `simulation` also runs one shard of the
[traffic circuits](Tests/TrafficTests.swift). Run all groups for traffic changes.

[Checks.mk](Tests/Checks.mk) compiles the optimized `HarborSimulation`
module and its testable interface in parallel. Once the interface is ready,
Swift can compile the checks with debug assertions while the simulation
objects finish. The [output map](../../Tools/swift-output-map.py) gives
each file a stable object and dependency path under `build/HarborChecks/`.

| Directory | Reused work |
| --- | --- |
| `ModuleCache/` | Apple SDK imports shared by the simulation and checks |
| `Simulation/` | Game objects and the Swift interface imported by the tests |
| `Tests/` | Check objects, rebuilt independently after test edits |
| `Reviews/<name>/` | Each manual review tool's own objects |

For a cold measurement, use a fresh directory under `build/` and time
`MAKEFLAGS="root=$dir" Games/HarborDistrict/Tests/check.sh`. Repeat with
the same directory for a warm measurement. Both runs execute all groups
against the current data. A rebuild with cached simulation objects measures
test iteration separately and must be reported separately.
