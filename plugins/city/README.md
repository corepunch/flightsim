# City

Add `"city"` to a game's `packages`. [City.mk](City.mk) supplies the
Objective-C survey and rendering code. [Buildings](../buildings)
supplies the building meshes and textures. Both plugins link without startup hooks.

## Runtime

1. Open a survey with [HCityOpen](native/CityNative.h). Pass the compiled
   map directory, game data search paths and layout data. [LCCityMap](src/CityMap.m)
   owns the terrain, collisions, building plans, rail, traffic and window damage.
2. Call [HCityPresentationCreate](native/CityPresentation.m) with the survey,
   scene, local parent, WorldScene and garage gates in survey order.
   It loads the map images and rail coach, then installs
   [LCCityScenery](render/CityMapRenderer.m) as the world renderer.
3. Call `updateCamera:viewport:time:vehicles:` each frame with the camera,
   viewport, simulation time and vehicle floor pans. The renderer streams cells
   and updates signals, garages, rail and glass. A cold camera can install up
   to 137 base cells and 25 detail cells in one update. Completed scene nodes
   and background jobs own their immutable geometry; temporary decoder,
   building and SceneKit conversion objects have one-cell/one-job lifetime,
   not a lifetime spanning an entire ring or frame. Compute the next visual
   demand window before changing the scene: cancel work outside that window,
   detach obsolete nodes and clear their queued LOD uploads before building
   newly visible cells. The one-cell prefetch halo and synchronous fallback
   still install the entire requested base/detail ring in that update. This
   does not evict the terrain, route or collision survey used by simulation.
   Visible building-cell consumers and transient window-hit queries share the
   Buildings plugin's weak resident plan view; damage remains separate in
   each city instance.

[HRenderer](../../games/harbor-district/cgame/HRenderer.m)
presents actors and controls the camera. Harbor supplies the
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
boundaries keep their existing behavior. Both the render cache and hot
physics cache hold complete patches; a contact query keeps the patch alive
until it has finished reading its immutable buffers, even if it is evicted
concurrently. No render distance, LOD, mesh or collision thresholds change.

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

### Visual demand-window review

Run the native City renderer without a presenting GPU, using the same cooked
map and packaged game assets in both fresh release-optimization processes:

```sh
make -f plugins/city/tests/StreamingWindowReview.mk check \
  map=games/harbor-district/data/maps/smena data=games/harbor-district/data
```

The review checks every cell demand mask, makes a distant camera jump and
returns, follows the actual first surveyed through road (735 coordinates),
checks base/detail attachment and pending work at every cell transition, and
compares the settled SceneKit geometry/material/transform and independent
physical contact digests. It reports sampled physical footprint and idle,
road and cell-transition update times, not GPU frame rate. Run the same
probe against the previous source and map, in serial fresh processes, before
attributing a difference to streaming rather than host memory pressure.

### Runtime route storage

`LCCityRoutes` validates the complete cooked route document at map open. Only
native route points, station distances, height/speed/yield profiles and the
actual flow metadata remain alive; the source JSON traffic point and elevation
arrays are not kept as a second resident copy. The global navigation and
collision rules remain available independent of render distance or visibility.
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

### Material resource ownership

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

### Prepared panoramic weather resources

The city weather renderer takes a prepared display-referred RGBA8 raster
for each authored clear or overcast panorama. The scene's identity
photograph and its weather-grade source buffer share one immutable
allocation through a Core Graphics data provider. The original source
panorama and conversion scratch are retired before the next source is
prepared. Weather interpolation, horizon color, endpoint object identity,
and asynchronous appearance installation keep their original contracts.
The generic `LCPhotoSky` initializer still accepts an independently owned
arbitrary CGImage and preserves that caller's exact identity endpoints.
The real weather review compares prepared and legacy adapter bytes and
exercises the native weather cycle.

## Tools and checks

[prepare_cities.py](tools/prepare_cities.py) takes a game directory and
compiles its `maps/*.json` plans into `data/maps/<plan>`. The
[district compiler](tools/city/district.py) reads the game title and fleet
from that directory. [prepare_sky.py](tools/prepare_sky.py) takes the same
argument. It prepares the two independently checksum-pinned CC0 photographs,
`data/coast/sky.jpg` and `sky-overcast.jpg` (2048×512 upper hemispheres),
using separate public-source cache locks/stamps. No original 8K image or
packed generated scene data belongs in Git. The [Harbor city guide](../../games/harbor-district/CITY_GUIDE.md)
covers the plan format and the small offline examples.

### Visual weather
The native presentation overlays weather on the existing day/night cycle.
Simulation elapsed (not wall clock, RNG, camera or world recreation) selects
clear → overcast → coastal haze → clear across a 720-second smooth cycle.
Weather returns exact clear at elapsed zero and cycle wrap; the old light
palette remains exact whenever weather is clear. Overcast softens the direct sun and its shadows while retaining
ambient fill and photographic sky structure; haze narrows only the distant
view and matches the installed photograph's horizon. No traffic, physics,
quest, AI or clock changes. Street/window light timing stays unchanged.

For matched native QA, set `HARBOR_FIXED_HOUR=12` with
`HARBOR_FIXED_WEATHER=clear`, `overcast`, or `haze`. A valid fixed hour without
an explicit weather mode preserves the old clear day/night QA. To exercise
the weather cycle with a fixed sun, use `HARBOR_FIXED_WEATHER=cycle`.
The [WeatherPolicyTests.c](tests/WeatherPolicyTests.c) portable test is the
same policy header used by SceneKit. `WeatherReview` tests actual photos,
asynchronous blends and real matched downtown/residential/bridge/tunnel
captures on macOS.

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

## Experimental direct cooked scenery sections

The optional authored-BSP path uses the same City owner tile, dynamic material
palette and collision/simulation state. `tools/pack_authored_sections.py`
packages previously validated Q3Map2 section BSPs and exact compact residual
City geometry. It does not regenerate or modify BSP data, or copy the original
full selected vertex buffers. The writer validates the source and cook
receipts, actual oriented BSP triangles/attributes, and complete original
selected+residual group partition before atomically writing `catalog.json`
and one directory per owner. The catalog and owner manifest declare
`geometryABI:1` (current certified legacy schema-1 source exports did not yet
carry the field; subsequent source exporters emit it explicitly, and packer
rejects any unknown ABI), exact City map/art source digests, original material slot
ordering, palette binding/visibility/shadow descriptors and building LOD rows.
If a source dependency, owner, LOD, damage or format does not match, use the
usual City generator, not a stale cooked render section. Retained decals and
mutable features use City materials and original visibility; optional texture
compression is a distinct asset choice.

The shared BSP plugin's authored-vertex renderer does not allocate a lightmap
atlas or collision asset, and preserves live host material object identity.
Its camera-only PVS is conservative because City live sun shadow casters can
be outside the camera's visible cluster. Build-time Q3Map2 remains the actual
geometry/visibility compiler. Before wider adoption, check native matched
views, day/night lights, section boundary transitions, real damage/LOD and
resource retirement; do not infer whole-city frame or memory wins from one
static cell.

The opt-in host supplies `WorldScene.renderLoader` from its selected shared
`WorldRenderLoaderV1` plugin; an ordinary City scene has no loader and uses
its existing native generator. A map that enables the trial places the
verified package under `sections/catalog.json`. The complete detached asset
is chosen only when the actual owner, close-detail demand, immutable plan
identity, existing building LOD hysteresis and damage state match. It
constructs the residual ground/building nodes through the existing Mesh and
material installers and loads standard authored Q3 BSP directly. No full
selected source LCMesh arrays are present in the package or generated during a
compatible cold load. The City survey, traffic, actors, fixtures, bridges,
lighting, and collision remain authoritative. Unsupported owner boundaries,
missing/stale packages or incompatible LOD/damage explicitly restore the
native whole-cell representation. Source geometry ABI changes must be
versioned by the raw native exporter and package writer together.

Build the real native source exporter with `make -f
games/harbor-district/tests/Checks.mk section-mesh-export`. Run it against the
real cooked map and asset roots. Use the actual Q3Map2 compiler and strict
interchange audit, then `tools/pack_authored_sections.py` to construct the
residual-only catalogue. The optional native direct witness is built with
`make -f games/harbor-district/tests/Checks.mk review=DirectSectionReview
build/HarborChecks/Reviews/DirectSectionReview/review` and run as `review MAP
OUTPUT before|cooked REVISION`, with identical owner-local character setup
and fixed clock in separate serial processes. The witness verifies the
actual constructor before setting an explicit review camera, then draws and
times normal Metal frames, checks opposite-facing seam views, exact physical
traces, full unload/reentry, actual window damage and an independent undamaged
native LOD change. Its scene census uses scoped pools so the diagnostic does
not itself retain the retired nodes being measured.

**Measured trial, not a production rollout.** The actual adjacent Skyline
East keys 136/137 comprise 14,006 source triangles, 9,008 exact authored BSP
triangles and 4,998 City residual triangles. Cold and reentry compatible
loads requested zero original native base/detail/housing meshes for both
owners, versus one each per owner at baseline cold load and two each after
reentry. Exact selected source payload is removed. Whole two-cell unique
geometry backing including fixtures fell 1,766,944 to 1,651,600 bytes; both
actual scenes draw 36,030 triangles. However a matched M1 run measured cold
assembly 10.762 to 10.975 s, physical footprint 822.12 to 823.20 MB, and
post-profile footprint 995.17 to 1,016.07 MB. The small raw geometry saving
was not a demonstrated whole-process memory or frame-time improvement.
This direct path remains an isolated experiment, not the default engine
or City renderer. All physical contact traces and canonical host states
matched. One raw inspection receipt at the final LOD step differed solely
in a hidden player's `travelMetres` (0 vs 19 m), because the original needed
two zero-simulation-time presentation publications while the direct cell
settled after one. The additional identical publication matched completely;
actual player position, clock, cars, people and physical contacts were
unchanged. This is retained in the raw diagnostic rather than hidden by
normalizing the first comparison.
