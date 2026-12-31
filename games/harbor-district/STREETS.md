# Port Fortune

[maps/Smena.json](maps/Smena.json) is the editable source for a 2 × 2 km city (4 km²).
The origin is the centre. Points are `[x,z]` in metres, with east and south
positive. Both axes run from −1000 to 1000 (`sizeMeters: 2000`); the default for older plans is 1000 m. A box is `[west,north,east,south]`.

## Terrain

Use `version` 2. The HUD uses `name`. The file stem is the package identifier.
In `heights`, each row runs west to east and the first row
is the north edge. Give at least two rows and two columns of heights in metres.
The rectangular grid spans the full district. [terrain](../../plugins/city/tools/city/district.py)
interpolates it to a 5 m grid and stores centimetres. Roads follow that surface.
`heightPatches` optionally overlays an exact local centred grid on the same
5 m lattice; Port Fortune uses it to retain the original one-kilometre terrain
without stretching mission coordinates.
Sidewalks and paths rise 13 cm with lowered kerbs at crossings and driveways.
The street profile sets the sidewalk width. Projecting curb corners use a
2.4 m radius where space permits. The curve tightens before a nearby
driveway or crossing to leave the lowered curb and its flares clear.
Adjoining buildings follow the back of the sidewalk. Only pedestrian paths
get separate wall aprons and links.
The Port Fortune survey descends from two northern ridges through a saddle.
Skyline West follows the garden spur. Garden East crests above the seafront
and drops back to the level promenade. Keep the shoreline and port shelf,
rail corridor, garage floors and rigid span landings at their surveyed levels;
do not lift actors or buildings separately to simulate rolling streets.

## Streets and paths

Add a reusable entry under `profiles`. Widths are metres, speed is km/h and
`lanes` counts both directions. Sidewalk widths are left then right when
following the points. Zero omits that side. Curb parking is optional.

```json
{"width": 12, "lanes": 2, "speed": 35, "sidewalks": [4, 4], "parking": true}
```

Append a named centreline to `roads`. A bend only needs another point.
Crossings split the graph automatically. Avoid coincident road segments.
A `culdesac` radius at the final point adds a genuine paved turning head
and a continuous sidewalk ring; the radius is in metres. Major arteries
terminate at the map edge for through traffic; courts do not.
Through traffic needs a continuous street between map edges. At least one
profile in use needs enough curb parking for the player's car.

```json
{"name":"Market", "profile":"street", "points":[[-500,-120],[500,-120]]}
```

Reserve grass with boxes in `parks`. Open ground in built-up blocks also
gets lawns unless the block contains industrial buildings. The generator
keeps a 2.5 m strip along walls, leaves door and garage approaches clear,
and skips strips too narrow for a 3.6 m lawn. Trees on these lawns and in
parks use the map seed and stand at least 8 m from other trees.

Each entry in `paths` has a width and a polyline. Join a sidewalk by
extending the last point into its paved area. A nonindustrial wall that
faces a path, with both ends within 14 m, gets one rectangle up to 3 m
deep. Clear 2.5 m links run back to the path at roughly 30 m intervals.
Benches and lamps get their own paved pads. Grass ends at the concrete
curb, 13 cm below the walk.

```json
{"width":2, "points":[[307,178],[372,156]]}
```

## Buildings

Place important buildings first. Set the exact footprint and floor count.
Optional `court` sets the thickness of the wings around an open courtyard.
Each `garages` point lies on an outer wall facing a street. Leave a continuous
sidewalk, a clear drive across it and 11.5 m of depth behind each opening.
The gate is 3.48 m wide and its lintel is 3.45 m above the zero datum.

```json
{"box":[146,-85,214,-14],"floors":6,"use":"apartments","court":13,"garages":[[185,-14]]}
```

### Street rows

Each entry in `districts` sets a [use](BUILDING_TYPES.md), inclusive `floors`
range, `gap` between neighbours and optional `storey` height in metres. A row
can override the use, floors, gap and roof. The default roof is flat. The
other supported profiles are `hipped`, `mansard`, `gabled` and `quadruple_saltbox`.

```json
{"front":[[10,12],[80,12]],"depth":26,"lots":["left","bar","right"]}
```

Walk from the first `front` point to the second. Lots run in the listed order
to your right, so the example builds south of the line. Set the endpoints
to divide the row into lots. Allow 10 m per lot plus gaps and at least 8 m depth.
Each `forms` polygon spans a unit square, clockwise on the map, starting
with the entrance edge along the top from left to right. Widths and floor
counts depend on the seed and row endpoints. At zero gap neighbouring
walls share their corners. About one joint in eight opens a 1.4 m service
slot with a waste bin in it. An authored gap stays the same on every joint.
For zero-gap rows, the generator checks both ends and the midpoint of the
front and each outer side for a sidewalk followed by a road. If the nearest
sample is within 8 m of the walk and the farthest within 14 m, it extends
that face to the sidewalk edge. This closes street-facing recesses while
keeping service slots open. Parks, explicit buildings and rows with a
positive gap keep their authored layouts.
Overlaps with other buildings, roads, walks or parks fail preparation.

| District | Layout |
| --- | --- |
| Old Town | Hillside lanes, adjoining wings and courts |
| Garden Heights | A winding drive around a park, detached homes with hip roofs |
| Market | Short shopping streets, narrow frontages and cross-block paths |
| Hotel Row | Adjoining hotels and wide walks along Grand |
| Financial District | Separated towers and pedestrian plazas |
| Motor Row | Low workshops with open yards and service lanes |
| Ironworks | Long factory halls with ridged roofs along the freight spur |
| Southport | Tall single-storey sheds, wide loading gaps and a dead-end dock road |

### Seeded neighborhood infill

`autoDistricts` defines a named rectangular zone, a weighted mix of building
uses, and the street names that may generate building frontages inside it.
The reusable [neighborhood generator](../../plugins/city/tools/city/neighborhoods.py)
selects widths, depths, setbacks, side yards, footprint variants, roof
profiles and floor counts by use. It fits candidates against real road and
sidewalk geometry, excludes the parks and special surfaces, reserves a
pedestrian approach and avoids other lots. Explicit lots and core street rows
retain priority. Rejected candidates are recorded in the urban audit.

```json
{"bounds":[-780,-985,830,-505],"mix":{"villa":7,"bungalow":3,"cottage":1},"streets":["West Ridge","Hill Crescent","Summit"]}
```

Beverly Ridge uses detached villas with yard setbacks, Mill Courts uses
compact cottages and plain shacks near turning heads, Ocean Downtown uses
higher mixed downtown blocks, and the south uses freight sheds and yards.
`greenDistricts` identifies areas where open block land is planted instead of
paved. Homes with sufficient front setback get real private driveway aprons
and the same lowered curb geometry as business garages.

Set `urbanDesign.homeCarports` to fit selected one-car shelters on these
existing private aprons. The fitter retains the address, original curb
ramp and full driveway width, and uses the actual passenger fleet's
dimensions. It rejects shallow, steep or occupied frontage, protects
all old doors, vegetation, curb parking, fixtures and pedestrian paths
(including passing-lane clearance), and never makes a fake garage or
changes the street routes. The shared open-roof architecture supplies
the zinc-finish photo-backed roof and four textured supports; the
overhead roof and the support footprints are real separate collision
volumes. The existing city lighting cook includes the new roof in its
ambient visibility. `layout.json` records fitted centers, posts, ingress and
rejected-candidate totals as `carports` and `carportFit`; old maps without
the flag remain unchanged. Review with the district checks and the
focused `plugins/city/tests/check-carports.py` fixture.

### Waterfront

`surfaces` describes simple authored polygons with `kind` of `sand`, `water`
or `yard`. The coast is physical, not a painted radar image: sea blocks
walking and driving; piers use actual deck triangles for collision. A
`waterfront` plan describes beach furniture clusters, picnic and lifeguard
points, cargo yards, and piers with position, yaw and deck level. The
[waterfront generator](../../plugins/city/tools/city/waterfront.py) rejects
furniture that intersects a road, walkway, building, tree or water, and
keeps the dock boarding paths clear. Land-side deck endpoints must touch a
walk; sea endpoints must be over water.

`waterfront.headlandScenes` fits distinct dry-sand scenery after the
existing city activity and furniture have been cooked. A `volleyball`
site uses the actual Scener net and a flush 8 × 16 m textile boundary
in the existing CC0 fabric photo, with a measured runout and unobstructed
sand approach from a promenade. It does not create an invisible collider
or a fabricated pedestrian goal. A `dune` site raises only the validated
five-metre relief samples and adds the existing low shrub variants in
loose tufts; the entire influence envelope must be dry sand and clear of
old routes, fixtures and the shoreline. Neither feature moves old props,
changes old waiting leaves, or shifts their fixture ordinals. Actual
fitted centers, relief and vegetation are recorded in `layout.json`.
Use the district check and `plugins/city/tests/check-shore-scenes.py` to
validate new sites before committing the plan.

## Elevated rail

Set `metro.road` to a street name. The two tracks follow its axis in opposite
directions. Set deck height in metres, speed in m/s and headway in seconds.
Each station has a name and an `at` distance from the first road point in metres.
Reserve 36 m of straight track either side of the centre, at least 75 m between
stations and clear sidewalks on both sides for stairs. Supports avoid the
carriageway, stairs and garage approaches. Trains run as scenery.

## Rebuild the district

From the repository root, `make terrain-assets GAME=harbor-district` runs
[prepare_cities.py](../../plugins/city/tools/prepare_cities.py). It tracks the plan, Python sources,
pinned dependencies, fleet dimensions, window art and generated file digests.
It uses uv with Python 3.12. The first run may download those dependencies.
Edit the source plan and keep the generated files in `data/maps/smena` together.
The macOS build includes the same step. Run `games/harbor-district/tests/check.sh`
after a change to the district.

### Street materials

Asphalt decodes from a 512 px source tile to 256 × 256 at runtime.
The street projection repeats the photo every 2 m along the dominant map
axis. Each lane uses one strip across its width, mirrored at the boundary.
The 128 px curb repeats every metre along the walk.
Both follow the [same density rule](CITY_GUIDE.md#keep-tiled-textures-at-128-texels-per-metre)
as the building materials. [StreetWeather](../../plugins/city-authoring/render/StreetBlockRenderer.m)
samples the same CC0 Concrete Floor 02 photograph at three scales in world
space. The broad stains carry through adjacent pavement, paint and curb
meshes. Silt collects near the gutter while traffic clears the
lane interiors. These affect diffuse colour before lighting so the street
retains its shadows.

One 256 × 256 RGB mask supplies the branch network in red, long asphalt
splits in green and the wider chipped edges in blue. The road and paint
share a 3.67 m projection. Long splits use a rotated 5.31 × 7.23 m tile.
Concrete uses a separate 2.81 m projection so cracks stop at a change of
material. Broad stains vary the coverage between stretches of the same
street. The sampler uses mipmaps and anisotropic filtering so fine
fissures recede into the surface at a shallow viewing angle.

Vehicle pavers and ordinary sidewalks share the continuous concrete
[sidewalk shader](../../plugins/city-authoring/render/CityMapRenderer.m). [FootwayEdges.curb](../../plugins/city/src/TerrainPlan.m)
aligns the concrete to the measured edge even where the lane width changes.
The 256 × 128 `pavement.jpg` strip shows six slabs along the street and
three rows across. It repeats every 9.6 m along the curb and clamps across
the sidewalk width on that side of the street. Older terrain plans without
widths use an 8 m strip cropped by the walk. The 1.6 m joints in
[StreetBlockRenderer](../../plugins/city-authoring/render/StreetBlockRenderer.m) run only along the curb.
The face and lip form a single course with a lighter rim and dark seams.
Both sides can blend into adjoining lawn over the last few centimetres.
The blend follows open ground. Pavement stays at kerb height up to the wall.
The land cover mask excludes sand, dirt and hardscape from the grass blend.

For the paths drawn in `paths`,
[StreetBlockRenderer.paverWalk](../../plugins/city-authoring/render/StreetBlockRenderer.m) repeats
a 256 × 256 CC0 paver scan every 2 m on both world axes. The continuous
world coordinates keep joints aligned across terrain cells. The surface
uses the shared street weather and the existing concrete crack masks.

Away from traffic, connected paths touching open ground share a 64 × 256
strip with natural walks. The mesh fits the full strip across 0.9 m and
repeats it every 3.6 m along the path. Each side has about five texels
of grass baked into the photograph. The rest of the mapped corridor uses
the adjacent ground material.

[StreetSections](../../plugins/city/tools/city/streets/wear.py) samples three perpendicular cuts
through each road section. The median width and
offset set the lane projection and repair positions. Short connectors without
a usable cut stay in the traffic graph and supply no wear axis. Port Fortune uses
explicit lane counts to paint white dashes between parallel lanes and double
yellow lines between opposing flows.

[RoadWear](../../plugins/city/tools/city/streets/wear.py) gives each carriageway, on-street
cycle lane and marking triangle the direction of the closest street segment. U runs
along the street and V measures lateral offset in lane widths. Green in
the vertex stream holds lane count on roads and distance to soil on walks.
Red carries light and alpha controls the fade at junctions. The shader
uses the lateral offset for a dark band centered in each lane. The signed bus
lane is included in the count when positioning these bands.
At junctions, a triangle can straddle incompatible street directions.
Its vertices fade the tyre and gutter patterns into plain asphalt so the
shader never stretches a tyre track across two different streets.
A continuous layer of aggregate stays in world space under the strips.
The asphalt shows through scuffed white and yellow paint at wheel
tracks, cracks and worn spots. Each procedural repair carries its original
width and length in green and blue, with the road's interpolated ambient
visibility in red. The seal is measured in metres across clipped pieces.
Long trench cuts stay square while compact fills have rounder edges.
The runtime clips repairs and dust to the road and interpolates their
heights from the ground triangles. These finishes stream only at close
range and have no collision.

## Reproduce the textures

Put the [Worn Asphalt 1K JPG diffuse](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/worn_asphalt/worn_asphalt_diff_1k.jpg)
in a local folder as `worn_asphalt.jpg` and the
[Concrete Pavement 02 1K JPG diffuse](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/concrete_pavement_02/concrete_pavement_02_diff_1k.jpg)
as `concrete_pavement_02.jpg`. Add the three 1K JPG scans below. The cooker
checks their SHA-256 digests before packing the masks and pavers.

| File | Poly Haven source and author |
| --- | --- |
| [concrete_pavement_diff_1k.jpg](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/concrete_pavement/concrete_pavement_diff_1k.jpg) | [Concrete Pavement](https://polyhaven.com/a/concrete_pavement) by Charlotte Baglioni |
| [cracked_concrete_ao.jpg](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/cracked_concrete/cracked_concrete_ao_1k.jpg) | [Cracked Concrete](https://polyhaven.com/a/cracked_concrete) by Dimitrios Savva |
| [asphalt_02.jpg](https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/asphalt_02/asphalt_02_diff_1k.jpg) | [Asphalt 02](https://polyhaven.com/a/asphalt_02) by Rob Tuytel |

Run the cooker with Python and Pillow.

```sh
python3 plugins/city/tools/textures/cook-street-block.py /path/to/inputs games/harbor-district/data/street-block
```

[Worn Asphalt](https://polyhaven.com/a/worn_asphalt) is by Amal Kumar and
[Concrete Pavement 02](https://polyhaven.com/a/concrete_pavement_02) is by
Charlotte Baglioni. All five originals are [CC0](https://polyhaven.com/license).
The cooker cuts the sidewalk strip from the full width of Concrete Pavement,
between the first and fourth interior joints. It grades the photo diffuse
maps and derives transparent weathering and road-paint masks from their grain.

### Road fittings

Enable `urbanDesign.roadHardware` to fit scattered sewer access covers and
stormwater inlets from the actual surveyed street cross-sections. Grates collect
water at the lower curb on graded junction approaches; broad flat boulevards can
use both gutters. Long blocks alternate inlet stations. Covers are offset into
ordinary asphalt, not on lane separators. The measured road footprint, raised
walks, crosswalks, lane paint, driveways, garage approaches and non-tunnel deck
projections bound every accepted rectangle. These are flat photo decals, not
new collision solids. The terrain detail pass clips each rectangle to its actual
road triangles and samples the same ambient visibility field. The photos sit
14 mm above the road and do not render in the distant terrain mesh. The solid
metal silhouettes alpha-clip and write depth (unlike transparent dust film),
so older repair/grit decals cannot paint over a cover or sort it out of view.
Materials 74, 76 and 77 occupy previously reserved city slots.

The three photos are [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/).
The cooker crops and masks the iron rims and perspectively rectifies the lower
slotted inlet plate. Keep originals outside the game and repository. Only the
small finished RGBA images ship.

| Local source input | Original photo, author, download and SHA-256 |
| --- | --- |
| sewer-a.jpg | [Arlington manhole](https://commons.wikimedia.org/wiki/File:Sewer_illegible,_India_-_Arlington,_MA.jpg), Daderot; [original](https://upload.wikimedia.org/wikipedia/commons/9/9f/Sewer_illegible%2C_India_-_Arlington%2C_MA.jpg), `72e97dbe78baeaad22c211d027fee0d6a7a62ffaef6941076c5f2d1d58524f07` |
| sewer-b.jpg | [Descanso Gardens sewer](https://commons.wikimedia.org/wiki/File:Sewer_cover_Descanso_Gardens_01.jpg), Downtowngal; [original](https://upload.wikimedia.org/wikipedia/commons/2/2b/Sewer_cover_Descanso_Gardens_01.jpg), `feab7600a177a0262a9491737751e825933ebee92a229b5f547e2c7429290c3d` |
| grate-arlington.jpg | [Arlington storm drain](https://commons.wikimedia.org/wiki/File:Dump_No_Waste!_Drains_to_Waterways!_-_Arlington,_MA_-_DSC05450.jpg), Daderot; [1280 px photograph](https://upload.wikimedia.org/wikipedia/commons/thumb/1/1c/Dump_No_Waste%21_Drains_to_Waterways%21_-_Arlington%2C_MA_-_DSC05450.jpg/1280px-Dump_No_Waste%21_Drains_to_Waterways%21_-_Arlington%2C_MA_-_DSC05450.jpg), `67ad42d6e4ebad2350960e3660ffcdd8fef96e45643a719c108041d60ad342d4` |

Reproduce the 128 × 128 sewer covers and 64 × 128 drain using the city cooker
Python environment:

```sh
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python \
   --with-requirements plugins/city/tools/city/requirements.txt -- python -B \
   plugins/city/tools/textures/pack-road-hardware.py /path/to/inputs games/harbor-district/data/street-block
```

`plugins/city/tests/check-road-hardware.py` validates deterministic rotated and
graded sites, actual curb attachment, absence of paint/driveway/deck conflicts,
and unchanged prior wear. Native `RoadHardwareReview <map> [unfitted map]`
audits material slots, real slope contact, all streamed rectangle area including
tile seams, and unchanged geometry/detail when given an unfitted reference.

## Sky and ground

The shared photographs in `data/coast` use the [Poly Haven CC0 license](https://polyhaven.com/license).

| File | Source | Preparation |
|---|---|---|
| trail.png | [Dirt](https://polyhaven.com/a/dirt) by Charlotte Baglioni, [Dry Ground Rocks](https://polyhaven.com/a/dry_ground_rocks) by Rob Tuytel and the lawn below | 64 × 256 strip with grass tufts and exposed stones on both banks |
| grass.jpg | [Leafy Grass](https://polyhaven.com/a/leafy_grass) by Charlotte Baglioni | 256 px diffuse JPEG shared by lawns, verges and the trail cooker |
| sand.jpg | [Aerial Beach 01](https://polyhaven.com/a/aerial_beach_01) by Rob Tuytel | 512 px diffuse JPEG |
| horizon.png + horizon.json | [Kloofendal 48d Partly Cloudy (Pure Sky)](https://polyhaven.com/a/kloofendal_48d_partly_cloudy_puresky) and [Kloofendal Overcast (Pure Sky)](https://polyhaven.com/a/kloofendal_overcast_puresky), Poly Haven CC0 | [Shared urban sky pack](../../resources/texture-sets/registry.json) provides one verified 512 × 256 upper tile. Four horizontal directions share the same mirrored texture, zenith is solid blue, lower directions mirror the same tile only when visible. The exact source horizon colors drive synchronized fog/weather; original large panoramas stay in the authoring archive. |

Visual weather follows simulation elapsed only: clear 0–90s, overcast ramp
90–165s, overcast until 285s, transition to coastal haze 285–375s, haze until
480s, clear transition 480–570s, clear until wrap at 720s. The same day/night
schedule and lamp timing remain intact. Fixed-hour QA defaults to the
original clear state; independent `HARBOR_FIXED_WEATHER=clear|overcast|haze`
selects matched native views (or `cycle` to test the time evolution with a
fixed clock). Actual photo horizon determines the fog colour; no bright
distant silhouette overlay. Direct sun and shadow hardness are reduced under
cloud, while nearby facade material detail remains readable.

To recook the trail, resize the Dirt and Dry Ground Rocks diffuse photos
to 256 × 256 and save them outside the game as `dirt.jpg` and `grit.jpg`.
From the Harbor District directory, run
`make -C ../.. build/tools/cook-trail && ../../build/tools/cook-trail /path/to/inputs data/coast`. The cooker
uses the shipped lawn photo for both edges. Only the finished strip and
the shared lawn tile ship with the game.

### District maintenance and photographic road wear

An authored district may specify roadWear dust and repair density multipliers
in [0,2] (default 1). The photo decal placement retains the original RNG
sequence; less wear selects a stable subset, and more wear inserts independently
seeded stamps between existing ones. The full stamp footprint must remain
inside the selected district and influence feathers over 32 m; overlapping
authored regions blend without insertion-order dependence. The old core is
neutral unless explicitly authored. The existing CC0 photographic asphalt
detail atlas stays the authority: no new bitmaps, collision or lane/paint
geometry. Check both actual packed stamp lists and native matched driver-height
views across rich, working residential, and port streets.

### Headland leisure clusters

`waterfront.headlandAmenities` is an optional append-only authoring layer for the two curved public promenade loops. A named cluster contains actual shade-seat groups (a parasol and two existing lounger poses) and a few explicit facility models, using the existing Scener asset library. All proposals use measured near/far envelopes on the surveyed sand, reject the water, public pavement, transport and existing fixture footprints, and reserve the full canopy footprint rather than just the mast. The layer runs after the original public-space layout; it does not consume any earlier decoration random stream. The north and south headlands add 37 actual compact props, not a new tile or painted pavement. The bulk sand stays open for unstructured beach use.

### Real headland leisure visits

A parasol, picnic table, pergola, shower or changing facility can sit far from
its nearest public promenade. The placement stage records only the focal
coordinates of successfully fitted amenities; those are not standable sand
points. After the ordinary pedestrian graph, destinations and physical
obstacles are known, the path cooker tries a safe, inset promenade shoulder
looking toward each real facility. It adds one typed park destination and one
leaf approach if the pre-existing walk can fit it off the complete passing
strip, with the usual obstacle clearance and gaze distance. Narrow or blocked
promenades remain untouched. Existing routes, patrol IDs, collision fixtures
and earlier typed goals are preserved; no sand travel, teleports, artificial
standable points or extra prop assets are introduced.

The actual Smena headlands have 15 safe new stationary visits: six on the
north promenade (two intended picnic views could not safely fit), nine on the
south. The normal native park chooser uses these reachable goals without a
special beach behavior. `check-headland-goals.py` validates genuine local
selection, safe leaf geometry, physical public paving and ordinary paths to
both actual headlands; the native pedestrian check also requires a real
24–135m walk and timed gaze/dwell at each headland. A narrow two-metre fixture
must remain unchanged, rather than inventing a place to stand.

### Western working-class courts

Ash Extension and Briar Extension take the opposite branch at the two
existing West Belt court intersections. Their smaller one-storey houses,
short approaches, driveable 10m turning heads and local street wear are
ordinary authored road/district recipes. No old home, yard or collision
packet is replaced. Both 19-home sites are evaluated against the actual
packed typed pedestrian graph, not merely a nearest road coordinate.
The two retained signalized crossings move their stop/head locations by
at most half a metre for the wider cross-street envelope; remote signals
and existing fitted flow point arrays remain unchanged.

`courtGreens` defines optional small spaces on the real lawn behind an
existing `culdesac` head. Offsets are measured in metres from the final
road endpoint, along its outward bearing and transverse axis. Ash has
a raised sitting spur joined to the original sidewalk with two benches
and shade planting; Briar has an open maintenance hardstand, two utility
cabinets, a short rear screen and modest planting. Every new fixture is
fitted after original entrances, paths, parking, full turning pavement
and old fixtures are known. The original annulus and all driving and
pedestrian routes remain unchanged; no existing object is removed.
Actual fitted fixtures retain their measured collision and are appended
after previous fixture IDs. Review the real compact-family swept body
with `court-drive-plan.py` and the native `CourtDriveReview`. The
`capture-city-review.sh ... court-greens` mode uses street-level fixed
cameras clear of cottage eaves and old trees.

### Local streets and carriageway paint

`laneMarkings` is an optional boolean on a surveyed street profile, overridden
by the same field on an individual road. It controls longitudinal carriageway
paint only; lane count, one/two-way topology, speed, crossing bars, signal
heads, curb ramps and route fitting do not depend on the presence of paint.
Port Fortune's mews, villa lanes and yard lanes omit center stripes, as do
authored narrow residential turning-head roads. Main streets, business
avenues, freight corridors and the signed expressway preserve their measured
yellow/white dividers and arrows.

### Low private property-edge planting

Selected wide villa frontages have a single 3–5-shrub open-ended boundary
on one flank of the actual accepted `Site.parcel`, not a speculative line at
the curb. The district limits in `urbanDesign.privateEdgeHedges` are ceilings,
not quotas: narrow, steep, occupied or poorly connected cuts remain open.
The whole-city pilot is capped at 13 houses (at most 65 original shrubs).
The existing Scener near/far bush models, photo materials and native oriented
collision boxes are reused; no new asset or terrain material is needed.

This late fitting preserves every existing entrance path, driveway, parking
space, private garden, carport, public footway/road and old pedestrian graph,
including dwell and passing clearance. New shrubs are appended after all
existing world fixtures, keeping old indices and utility connections intact.
The run ends on one side of the frontage, never across its centre. Existing
parks, working-class lots, open villas and road frontage remain varied.
Use `check-private-hedges.py` for geometry fixtures; `--before MAP --after MAP`
checks the actual packed old/new map and exact unchanged routes/other files.

Opt-in `[harbor-private-hedges]` cooks a matching prior map with only the hedge
option absent, independently compares actual old/new packed world and path
files, and renders three measured public-camera views at fixed noon. The
shared compact helper keeps only six actual native JPGs for one day; ordinary
CI has no artifacts.

## Reference study: Slop Singapore's OSM city

This is a source review of [Slop Singapore at commit 3b98b676](https://github.com/zz85/slop-singapore/tree/3b98b6765a658e7da241f11da569abb8b44d2822), a Three.js fork of Slop New York. Its detailed central city and its streamed outer island use different builders; the observations below distinguish them. This is a comparison and a set of proposals, not a description of new Harbor behavior.

### From OSM to a city

1. The [fetcher](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/fetch.mjs#L10) queries Overpass for highway ways, coastline, water, public parks, buildings and building parts. The [Singapore configuration](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/cities/singapore.mjs#L3) sets a central bounding box, a download margin, a 5 m property-line inset, left-hand traffic and manually chosen neighbourhood styles. Trees come from a separate inventory. A WGS84 local tangent frame converts coordinates to metres; an optional dominant street bearing rotates the frame. See [frame.mjs](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/frame.mjs#L3) and [build.mjs](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/build.mjs#L46).
2. Coastline becomes a 2 m land raster; inland water is removed and a configurable waterfront strip is kept clear of blocks. At-grade road segments are stamped as width-based capsules into a 1 m buildable raster. The remaining four-connected components are traced, simplified and classified as curb islands. A square erosion by sidewalk width produces property regions; rectangle covers and up to three locally oriented frontage frames approximate lots in irregular blocks. Tiny components are discarded. See [blocks.mjs](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/blocks.mjs#L99).
3. The detailed output stores road nodes and links, block outlines, parks, lawns and delta-coded building rings in decimetres. It is generated offline, but the browser still constructs the central meshes at startup. The [outer island](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/tiles.mjs#L44) has separate tiles, simplified building footprints and main roads; [tile geometry](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/city-tiles-build.js#L428) is built as typed arrays and can be transferred from a worker. It is a cheaper representation, not a full-fidelity copy of the centre.

### Roads, intersections and bridges

[roadAttrs and streetPieces](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/osm.mjs#L62) split ways at shared OSM nodes and way ends. They retain class, name, width, lane count, direction and level. Missing lanes use class defaults; absent or invalid widths use 3.3 m per lane plus 1 m, subject to minimums. OSM node IDs determine graph connectivity; this path does not connect merely crossing lines or merge nearby endpoints. Geometry is simplified to 0.4 m and coordinates quantized to 0.1 m. Service roads participate in fetching but are excluded from the central block and driving graph. These defaults are estimates, not measured street widths.

In the [central renderer](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/city-grid.js#L2577), the whole land region gets a road material and raised curb islands cover it. Road intersections are consequently the gaps between islands, rather than individually unioned junction meshes. The [lane graph](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/road-network.js#L13) derives directed lanes and turning connections for traffic, with left-hand driving in Singapore. Do not infer surveyed turn restrictions or accurate curb curves from this approximation. Outer-tile roads instead use overlapping segment ribbons; this closes visual gaps at bends but is not a designed junction surface.

The central builder samples a bridge's line against water every 2 m. If at least 40% is over water it flags the link as a water bridge and treats it as level zero for driving. It then builds a flat deck and two parapets per segment, width equal to carriageway plus 3 m. Bridges over land and tunnels retain their level, but the central traffic builder explicitly skips nonzero-level links because those decks are not yet driveable. This is not a general multilevel bridge, ramp or tunnel solution. The separate outer renderer draws main-road ribbons almost at ground height even for positive levels; it must not be used as evidence of correct elevation. See [classification](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/build.mjs#L148), [decks](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/city-grid.js#L2607) and [traffic filter](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/road-network.js#L317).

### Sidewalks, parks and buildings

Central sidewalks are raised whole-block slabs: rectangular islands use instanced boxes; irregular outlines are extruded, with an inset surface and a curb ring. The nominal surface is around 0.22 m high. Property-line interiors are overlaid with lawn, so the open-city path uses a broad approximation of paving and grass rather than tracing every actual sidewalk or park path. Park polygons exclude `access=private/no`, are rasterized over blocks and produce a coverage fraction and optional name; they are not by themselves a detailed park design. Trees use the separate inventory when available, with checks against water, estimated roads and ground-level buildings. See [sidewalks](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/city-grid.js#L1506), [lawns](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/city-grid.js#L2639) and [park coverage](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/blocks.mjs#L368).

The [building cook](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/tools/city/build.mjs#L185) reads footprints and multipolygon courtyards, `height`, `building:levels`, `min_height` and `building:min_level`. Missing heights are estimated from type and neighbourhood at 3.2 m per storey. Ground-level parts can replace their parent outline; configured landmarks can replace selected OSM outlines. The [central building renderer](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/js/open-city-buildings.js#L131) instances one quad per wall edge, groups by facade, triangulates roofs with courtyard holes and merges them. A nearly rectangular footprint gets one oriented collision box; otherwise thin wall boxes preserve the outline. Facades are selected from height, use and neighbourhood, not actual surveyed facade detail. Outer tiles use a simpler single-ring building representation and merged wall geometry.

### Garage entrances

The inspected Singapore fetch and open-city building paths do not implement a mapped garage entrance: a `garage` building type is only assigned a typical height and ordinary walls/collision. The fetch query does not request `amenity=parking_entrance`, and the central block path excludes service roads. A painted facade or a `building=garage` tag is not evidence of a traversable opening. This conclusion is scoped to the inspected Singapore generation paths, not every manually authored landmark or the New York code.

Harbor already has a stronger access contract. The authored plan places garage points and reserves a real opening and approach. The shared [garage fitter](../../plugins/city/tools/city/buildings/garages.py) also matches mapped surface service endpoints to parking entrance nodes, checks wall orientation, a continuous sidewalk crossing and sufficient building depth, and cuts the ground-level wall while retaining the upper wall. [Driveway ramps](../../plugins/city/tools/city/streets/driveways.py) fit lowered kerbs and merge compatible flares. Keep these constraints, including clearance, collision and pedestrian continuity, if another input format is added.

### What to take into Harbor District

| Priority | Candidate | Fit and acceptance condition |
| --- | --- | --- |
| 1 | Offline topology diagnostics from OSM node IDs, layer and direction | Preserve shared-node connectivity and report disconnected endpoints, grade-separated crossings and guessed widths. Harbor's authored crossings already split automatically; never join two levels just because their projections cross. Test a real junction and an overpass with the same input. |
| 2 | Raster curb-island and park-coverage analysis | Use a bounded raster as a survey/debug or candidate-generation tool for irregular blocks; compare against Harbor's vector roads, sidewalks, water, driveways and actual building footprints. A 1 m raster, square erosion and rectangle covers can lose narrow lanes, courtyards and curb flares, so they cannot be authoritative collision or replace our fitted geometry. |
| 3 | Source provenance and uncertainty for imported buildings | Keep explicit height/levels and tag-derived use distinct from estimated values; mark unknown heights as unknown until an intentional authoring decision. Reuse Harbor's seeded neighbourhood and facade tools, not Singapore's guessed height as fact. Test parts, courtyard holes and landmark replacement. |
| 4 | Cell-local, compact cooked data and streaming | Evaluate decimetre deltas, indexed rings and bounded tile ownership for an actual larger world. Validate coordinate error, seams, collision, visible LOD transitions and teardown; measure release CPU footprint and GPU allocation on a matched route. Do not copy its browser-side expansion or assume theoretical savings are measured savings. |
| 5 | Water-crossing detection as an audit | Flag bridge candidates for author review, preserving the original OSM bridge/layer and ground/water topology. The 40% test and flat deck are heuristics, not authorization to flatten a bridge or join a viaduct to ground traffic. Validate span, approaches, clearance, railings and collision against Harbor's terrain and navigation. |

Harbor's [street plan](#streets-and-paths), [neighbourhood fitter](../../plugins/city/tools/city/neighborhoods.py), actual curb ramps and [terrain](../../plugins/city/tools/city/district.py) already solve problems that Slop's broad central-city approximation does not. Its strongest transferable idea is the offline conversion of geographic data into compact, inspectable intermediate topology; preserve Harbor's authored access, terrain and gameplay as the authority. Slop's [MIT code license and data credits](https://github.com/zz85/slop-singapore/blob/3b98b6765a658e7da241f11da569abb8b44d2822/README.md#license-and-data) are separate: OSM is ODbL and the tree inventory has its own provenance. Review the applicable terms and retain attribution before reusing code or data.
