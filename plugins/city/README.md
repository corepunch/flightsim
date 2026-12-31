# City

Add `"city"` to a game's `packages`. [City.mk](City.mk) supplies the
Objective-C survey and rendering code. [Buildings](../buildings)
supplies the building meshes and textures. Both plugins link without startup hooks.

## Headers

Read only the header for the part you are changing. Dependencies run down the table.

| Part | Header | Contents |
|---|---|---|
| Survey | [CityNative.h](native/CityNative.h) | Public queries, guidance, day clock and traffic conflicts |
| | [CityData.h](src/CityData.h) | Binary and JSON record readers |
| | [CityRoutes.h](src/CityRoutes.h) | Signals, routes, navigation and traffic rules |
| | [CityGround.h](src/CityGround.h) | Terrain, horizons, road details, bridges, tunnels and station access |
| | [City.h](src/City.h) | `LCCityMap`, which joins routes and ground |
| Live | [CityPresentation.h](native/CityPresentation.h) | Presentation, chart and view distance |
| | [CityLighting.h](native/CityLighting.h) | Paint, time of day, weather and shared lighting |
| | [CityMotion.h](metal/CityMotion.h) | Rail and garage motion |
| | [CityMetal.h](metal/CityMetal.h) | Metal passes, materials and actors |
| Authoring | [CityRender.h](render/CityRender.h) | SceneKit scenery for the cooker and reviews |

Survey code never includes a live or authoring header. Live code includes nothing from `render/` except [CityWeather.h](render/CityWeather.h). Authoring registers its factory with `HCityPresentationSetSceneFactory`, so the live code does not name it.

## Runtime

1. Open a survey with [HCityOpen](native/CityNative.h). Pass the compiled
   map directory, game data search paths and layout data. [LCCityMap](src/CityMap.m)
   owns the terrain, collisions, building plans, rail, traffic and window damage.
2. Set `presentation.metalCity` to true. The display host gives
   [WorldScene](../../sources/world/World.m) the Metal device and command
   queue. Call [HCityPresentationCreate](native/CityPresentation.m) with the
   survey, actor scene and parent, WorldScene and gates in survey order.
   It installs [LCMetalCity](metal/LCMetalCity.m) through the native world
   pass. A missing pack fails the load. Production games exclude the
   SceneKit scenery provider.
3. Pass camera, viewport, time and a packed array of vehicle floor pans to
   `updateCamera:viewport:time:floorPans:`. The simulation also supplies
   headlight sockets and window hits. The world pass selects the cell and
   building LOD window, generates terrain and houses from plans, and streams
   rigid meshes and texture mip levels on demand. A visibility pass can defer
   hidden buildings. Color occlusion never removes a required sun caster.
   Releasing a mesh leaves simulation and collision data intact.
4. [LCShadow](metal/LCShadow.m) closes building shells, balcony slabs and
   rigid silhouettes along the light direction. [LCActorVolumes](metal/LCActorVolumes.m)
   poses a shared topology for each rig and reuses a hull per vehicle model.
   [LCVolumePass](metal/LCVolumePass.m) counts depth failures and selects
   the lit or shaded surface on the GPU. Ambient light, local lights, emission
   and fog are preserved. [LCActorBatch](metal/LCActorBatch.m) writes
   rigid and skinned receiver depth alongside the lit and shaded colors.
   Apple GPUs keep the stencil and depth attachments in tile memory.

[stage.py](tools/metal/stage.py) builds the offline authoring executable on
macOS and compiles the Metal library for the target SDK. The map pack in
`city/<map>/` contains the world index, reusable geometry, plan palettes,
material and texture tables, motion and signal records, and `City.metallib`.
No runtime shader compilation or SceneKit mesh conversion is needed for the
city. The [authoring adapter](render/CityAuthoring.m) serves the cooker
and offline scene inspections. [Actor measurements](../../games/harbor-district/tests/actor_memory.py)
always use the game's Metal world pass. Compare revisions in separate Git checkouts.

[HRenderer](../../games/harbor-district/cgame/HRenderer.m)
submits live actors and controls the camera. [LCActorBatch](metal/LCActorBatch.m)
binds the shared geometry, textures and character skinning output directly
in the city pass. The object and scenery shaders use the same local light
list and shadow resolve. Harbor supplies the
map selection, garage rules, clock, missions and HUD.

### Live survey ownership

The City plugin shares an immutable cooked survey across independent live
clients. Each client owns its own clock and window damage/hits; no world or
renderer is kept alive by a process-global map. The weak registry identifies
resolved map source, ordered data roots, the exact layout SHA-256 and version
metadata (file identity, size, modification time) of the real collision,
route and fixture/deck input packets. A replaced source or alternate layout
cannot reuse a stale survey; a source changed during decode is rejected.
Cooked assets are immutable while a live survey uses them. All retained
terrain patches, routes, collision indexes and architecture become releasable
when the last reader exits. A new client can share a still-live survey; a
new session after complete unload intentionally pays the cold survey decode.

The native lifecycle/alternate-source regression uses the real cooked map,
actual surveyed route and collision queries, an existing measured window
pane, reordered real garage gates, original versus alternate root clocks and
a scratch-only replacement of the actual activity packet. It verifies weak
release of five real survey resources, six concurrent cold clients sharing
one owner, and identical physical digests after reload. Run:

```sh
make -f games/harbor-district/tests/Checks.mk survey-ownership \
  map=games/harbor-district/data/maps/smena city-review-data=games/harbor-district/data
```

This is a CPU ownership test. Its live malloc and physical footprint numbers
are not whole-game renderer memory or frame rate. A legacy-process baseline
may run the same review executable with `legacy` instead of `live`.

### Streamed ground storage

[TerrainPlan](src/TerrainPlan.m) owns each decoded city's ground patch. Its
5 m contact bins contain one contiguous stream of face indices and bin
offsets; the decoded face array is the sole owner of triangle coordinates.
The index order follows the original decoded faces, so overlapping layers,
water/cut exclusions, closest-edge fallback, and contact at bin and tile
boundaries keep their existing behavior. The render cache holds up to eight
decoded patches. The separate 32-cell physics cache retains just the
immutable face array, origin and contact index for each queried tile.
An active query keeps its contact data alive across concurrent eviction.
No render distance, LOD, mesh or collision thresholds change.

[TerrainStorageReview](tests/TerrainStorageReview.m) is a CPU-only native
probe of a cooked map. It prints independent digests for every base/detail
terrain mesh, dense grid/border contacts, real route contacts, and two
million resident physics lookups, together with process footprint and CPU
time. From the repository root:

```sh
make -f games/harbor-district/tests/Checks.mk review=TerrainStorageReview \
  build/HarborChecks/Reviews/TerrainStorageReview/review
build/HarborChecks/Reviews/TerrainStorageReview/review games/harbor-district/data/maps/smena
```

Compare identical native builds and the same cooked map; the digest must
match exactly. The regular geometry test also includes a synthetic wide
contour with overlapping water/cuts, an isolated negative triangle, and
exclusive bin boundaries. Use a fresh process for footprint comparisons;
the probe instantiates no SceneKit renderer or GPU scene. Its memory
numbers are not whole-game memory.

### Offline checks for cell loading

Check the authoring tool's cell selection without a presenting GPU. Use
the same cooked map and packaged assets in each optimized process.

```sh
make -f plugins/city/tests/StreamingWindowReview.mk check \
  map=games/harbor-district/data/maps/smena data=games/harbor-district/data
```

The review checks every cell demand mask, makes a distant camera jump and
returns, follows the actual first surveyed through road (735 coordinates),
checks base/detail attachment and pending work at every cell transition, and
compares the settled SceneKit geometry/material/transform and independent
physical contact digests. Its footprint and update timings describe the
offline builder. Measure gameplay through the Metal display checks above.

### Runtime collision polygons

A validated survey owns one sealed `LCSolidPointStore`: native float2 corners
and uint32 loop ends for multi-loop polygons. Single-loop solids derive their
end from the point count. Each indexed solid holds a typed range into that
store and its existing bounds/height, not independently allocated NSData
objects. Collision and barrier readers borrow the typed view only for the
query. The builder may grow before publication; only offsets persist across
that growth. Existing `LCCitySolid.points` and `.ends` are explicit immutable
compatibility/export snapshots (same bytes and native NSUInteger loop ends),
never the hot collision path. Independent map clients share the same sealed
survey owner; the store is released with the last real solid/survey lease.

### Runtime route storage

`LCCityRoutes` validates the complete cooked route document at map open. Only
native route points, station distances, height/speed/yield profiles and the
actual flow metadata remain alive; the source JSON traffic point and elevation
arrays are not kept as a second resident copy. Public surveyed walking points
live in a single immutable native `HRoutePoint` float2 stream, with indexed
path slices rather than an object and pointer per coordinate. Native crossing,
pathfinding and spawn queries use `HRoutePointAt` (typed access); existing
NSArray readers can explicitly request a boxed point, but there is no resident
boxed cache. Only a genuinely mounted legacy walker constructs its own
actor-patrol array. The global navigation and collision rules remain available
independent of render distance or visibility.
Compare the same cooked map and fresh process before/after with:

```sh
make -f plugins/city/tests/RouteStorageReview.mk check map=games/harbor-district/data/maps/smena
```

This CPU-only review verifies every traffic and public walking coordinate,
flow settings and spawn identities against the cooked document, plus the
same route forecasts and traffic limits. Its route, metadata and controller
digests must remain identical. Memory reports include both live malloc bytes
and physical footprint; allocators may retain freed pages for future reuse.
Do not treat removed live allocations as an immediate reduction in RSS.

### Reference and authoring material ownership

[CityMaterials](render/CityMaterials.m) resolves the fixed packet slots on
the scene thread when a mesh requests each finish. A glaze can request its
wall, a marquee its shop and an overpaint its original decal. Counting the
slots, creating a lighting variant or changing a signal never walks the full
catalog. Geometry retains its live materials. Weak slot and lighting tables
allow a subsequent mount to rebuild a retired finish with current sky,
window, vehicle and rail shading. Shared street inputs are scoped to the
presentation. Tests that need a full snapshot can request a mutable copy.

City material recipes and their mutable sampler, tint and lighting state
belong to each presentation. Immutable photo rasters are registered by
local file generation and requested thumbnail extent in
[CityRender](render/CityRender.m). Two materials or presentations use one
live decoded image if these match. A new file generation invalidates
registration without changing materials that still own the old image.
Only consumers own raster lifetime; weak registrations cannot keep evicted
assets resident. Expired keys are compacted periodically, and palette/photo
construction drains bounded temporary allocations before returning to the
renderer. There is no global strong texture bank or fixed-size quality cap.

This follows the separation in the original [Quake III model registry](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_model.c),
[image registry](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_image.c)
and [level-owned allocation](https://github.com/id-Software/Quake-III-Arena/blob/master/code/qcommon/common.c):
resource identity, mutable draw state and temporary loading buffers are
different ownership problems. A city has longer-lived streaming sectors,
so those resources may leave residency when their last consumer drops them
rather than waiting for the whole map to unload. No texture dimensions,
mips, shader inputs or visual distances change in the registry.

The independent native check runs without a map or renderer:

    make -f plugins/city/City.mk check-city-texture-registry

It proves equal live registrations, distinct decode variants, independent
material state, file replacement, retired raster ownership and compaction.

### Shared single-tile sky

City uses the neutral sky plugin's horizon presentation with the existing
ts_urban_sky texture set. A single immutable 512×256 upper tile is sampled
on four horizontal directions, alternating mirrored UVs for continuous
joins; the zenith is solid blue and lower directions mirror the same tile
only when visible. No cube conversion, additional sky bitmap or asynchronous
photo-grade worker remains. Horizon colors, cloudy tint and day/night grade
are typed shader uniforms and follow the same synchronous fog/light state.
The sky belongs to the engine background category; the sun excludes only
that reserved category. Sky pixels have no receiver depth.

## Tools and checks

[prepare_cities.py](tools/prepare_cities.py) takes a game directory and
compiles its `maps/*.json` plans into `data/maps/<plan>`. The
[district compiler](tools/city/district.py) reads the game title and fleet
from that directory. [prepare_sky.py](tools/prepare_sky.py) takes the same
argument. It validates the one shared checksum-pinned horizon tile and
manifest in ts_urban_sky (see [texture-set registry](../../resources/texture-sets/README.md)).
The packager stages that set once; no generated per-game panoramas or authoring
downloads are needed. Full source masters stay in the authoring archive.
The [Harbor city guide](../../games/harbor-district/CITY_GUIDE.md)
covers the plan format and the small offline examples.

### Visual weather
The native presentation overlays weather on the existing day/night cycle.
Simulation elapsed (not wall clock, RNG, camera or world recreation) selects
clear → overcast → coastal haze → clear across a 720-second smooth cycle.
Weather returns exact clear at elapsed zero and cycle wrap; the old light
palette remains exact whenever weather is clear. Overcast softens the direct sun and its shadows while retaining
ambient fill and photographic sky structure; haze narrows only the distant
view and matches the actual rendered tile horizon. No traffic, physics,
quest, AI or clock changes. Street/window light timing stays unchanged.

For matched native QA, set `HARBOR_FIXED_HOUR=12` with
`HARBOR_FIXED_WEATHER=clear`, `overcast`, or `haze`. A valid fixed hour without
an explicit weather mode preserves the old clear day/night QA. To exercise
the weather cycle with a fixed sun, use `HARBOR_FIXED_WEATHER=cycle`.
The [WeatherPolicyTests.c](tests/WeatherPolicyTests.c) portable test is the
same policy header used by SceneKit. `WeatherReview` tests the pinned tile,
four actual Metal horizon rays per weather state, exact clear restoration
and real matched downtown/residential/bridge/tunnel captures on macOS.

[Prop packers](tools/props/STREET_PROPS.md) read [Scener sources](tools/scener).
[Texture tools](tools/textures) prepare building sheets, signs, street surfaces
and station finishes. The authored plan, vehicle models and game art stay in
Harbor. Shared building art stays in Buildings.

Run `games/harbor-district/tests/check.sh assets survey` from the repository
root to check textures, existing map images and preparation caching.
[Checks.mk](../../games/harbor-district/tests/Checks.mk) also selects the
survey sources for simulation and quest tools. [City reviews](tests) use
Harbor as their host. See [review commands](../../games/harbor-district/ARCHITECTURE.md#checks-and-previews).

### Industrial compound perimeter storage

`urbanDesign.industrialPerimeterStorage` enables a second, local placement
pass over authored `industrialYards` only. It never relocates the primary
storage, loading stands or fences. Each new complete material/waste/spares
group uses the existing Scener-derived prop catalog; rear cargo units occupy
only validated spare edge space with a clear 2.2m working gap at their actual
mesh doors, without blocking the existing cargo door working zones. The old yard turning reservation and private
driveway both gain 2.35m of clearance, and every new hull avoids paint, all
previous hulls, surveyed roads/footways, protected geometry and unsuitable
ground gradients. A group that cannot fit is skipped as a unit, not forced
into a loading aisle. The tank and silo compounds retain their clear service
aprons. No driving route, parked service vehicle, texture or mesh is added.

For matched native art review, run

`bash games/harbor-district/tools/capture-yard-perimeters.sh MAP OUTPUT`

on the old and new cooked maps. The three fixed ground-height cameras are
inside the clear working aprons; fixture positions and road/footway clearance
are tested independently of the images.

### Public industrial work visits

`urbanDesign.industrialWorkVisits` uses each validated industrial yard gate
to find a real ordinary node on the existing public sidewalk around its
driveway. Preserve the final graph topology, prior place IDs, crossing
controls, mission patrol reservations and every existing verified dwell
anchor. The full 6.4m vehicle approach plus 2.35m extra clearance on each side
and the pedestrian body must be free, as must the pavement, parked bodies
and static collision shapes. A reachable typed local origin must pass the
usual native route-cost and expansion bounds. Unsupported sites defer
rather than invent a private work path or an address.

Each accepted visit appends only a normal `work` place. It has **zero dwell**:
a real pedestrian can complete a local work/errand arrival on public
pavement, but will not idle in the passing strip or cross the private truck
apron to enter an imaginary workplace. `layout.json` records the actual
cooked node and point under the yard's `workVisit` QA entry. This is not a
second destination table or a new resident spawn.

The native pedestrian tests verify actual ordinary chooser selection,
collision-free movement and zero stationary dwell. For a separate, honest
ambient population review at configured work hours, run

`bash games/harbor-district/tools/capture-industrial-work.sh MAP OUTPUT`

on the current cooked map. Optionally add its layout path as the third
argument while observing the preceding cooked map; packed node IDs are
unchanged. The natural review relocates only the QA observer across the
street and counts real work targeting and completed arrivals on every
simulation tick. Zero visits are reported as zero, not replaced with
staged actors.

### Industrial ground finishes

`urbanDesign.industrialGroundFinishes` replaces only some of the existing
asphalt material within the actual authored industrial parcels. Reinforced
photo-concrete hardstands follow the measured cargo rows, working stock,
rear storage, machinery bases and the existing driveway throat. The
turning apron remains open asphalt. Material subdivisions are allowed
only where all crossed 5m relief cells are planar; otherwise retain the
existing surface mesh and use optical markings. Both surface materials
are the existing unraised terrain kinds, so no collision height, road
or sidewalk geometry changes.

The fitted yellow operating boundaries and open-ended white cargo bay
markings follow actual storage bands and container dimensions/door
orientation. Local dirt is anchored to working stock, repair only to
asphalt shoulder. Stamp rectangles avoid surveyed road/footways, reserved
maneuver/driveway areas, existing loading paint and genuine cargo door
working spaces. Dust may naturally continue under real cargo, never the
other protected structures. No new texture source or procedural asset:
reuse the existing Worn Asphalt and Concrete Floor 02 CC0 photos and the
verified street-block white, dust and repair scan-derived masks.

Reserved city detail material IDs 84–87 (court tape retains 83) distinguish yard repair, dust,
ivory and yellow paint without altering VTP4 record sizes or palette
indices. Yard detail clips only against the existing lot-asphalt and
ground-concrete slots; repair clips only against asphalt. Old road film
and hardware remain strictly road-only. The ordinary road details,
including UVs and placement streams, are not regenerated by this policy.

For native floor/support and photo clipping QA, compile the
`YardFinishReview` target with the existing Checks.mk review system and
pass the current and previous cooked map directories. Use
`capture-yard-perimeters.sh MAP OUTPUT` on both maps for the same actual
ground-height West Freight, South Container and Quay Workshop views.


### Industrial service premises

`industrialServiceOffices` is a deliberately bounded, opt-in list of
actual yard-adjacent dispatch/control premises, not a new citywide scatter.
Each entry names a real industrial yard, matching program and 5–10m box.
The ordinary low-poly photographed building generator supplies a real
single-storey office and main door on the same public frontage. Its 1.8m
wide approach is actual pavement. A fit must reject existing buildings,
roads, walk surfaces, other yards and the truck approach reservation.

Two connected fence wings use the existing Scener `dockFence` modules on
the actual yard front; retain the clear vehicle opening, all existing
storage, door working zones, paint and turning clearance. A premise that
cannot fit both wings is a cook error, not permission to move old assets.
These modest support rooms serve the existing compound's work, not new
independent regional vehicle demand. Preserve the old street graph; append
an ordinary zero-dwell work visit at the real paved address, connected to
a genuine old through node without a private truck shortcut. The original
places, crossings and dwell anchors remain unchanged. `layout.json` keeps
QA measurements of the actual office and its appended goal.

Native paired captures:
`bash games/harbor-district/tools/capture-industrial-services.sh MAP OUTPUT`

The native pedestrian suite includes these real office destinations in
its ordinary goal selection and collision-free arrival proof; physical
old-map preservation is checked by the paired cooked-map audit.

### Public walkway lawn groups

`publicPathGreens` references an actual authored public path and explicitly
fitted, small low-bush groups on its grass shoulders. The late optional pass
preserves every existing route, doorway, fixture, parking space and material
surface. Each complete group must fit the actual lawn outside private infill
parcels, road/walk borders, entrances, existing trees/props, transport reserves,
all existing patrol and PWN passing/dwell geometry, and flat physical relief.
Use existing CC0-derived foliage; no new texture, seat claim, invented actor,
walkway or paved spur. The original Old Town shopwalk already has a bench and
lamp pockets; this measured fit adds only two restrained planting groups.

For fixed native matched captures before/after, run
`bash games/harbor-district/tools/capture-public-path-greens.sh MAP OUTPUT`.

A `publicSquares` recipe designates public rooms by station interval and
side of a surveyed path, not by pre-placing world-space props. The cooker fits
chamfered hardstands and flush bordered stone slabs on existing flat public
lawn, excluding private parcels, traffic, entrances, old planting and street
furniture. A physically connected spur joins a real ordinary through-node.
The fountain and parterre use existing textured Scener models; the two leaves
offer normal standing park visits, not a seated pose or a population override.
`check-public-square.py BEFORE AFTER` checks the packed graph, surface
locality and unchanged records. `[harbor-public-square]` opts into paired
native captures and observation of unstaged resident arrivals.
