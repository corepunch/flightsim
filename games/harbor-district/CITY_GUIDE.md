# Harbor District city guide

## Generate Port Fortune

[maps/Smena.json](maps/Smena.json) is the source for the entire 4 km² city.
Use the [plan format and examples](STREETS.md) to edit it. Coordinates are
metres east and south of the centre. The generator needs no external map data.

1. Lay out the height grid, road profiles and centre lines. Add paths and parks.
   [district.streets](../../plugins/city/tools/city/district.py) splits intersections, lays out
   sidewalks and follows the named street for the elevated line. Keep the
   line and garage approaches at zero elevation.
2. Place explicit buildings and garage entrances. Lay out rows of lots along
   the streets in each district. The first edge of each form faces the street.
   Check the corners of deep lots at bends and leave room for parks and paths.
   Keep the seed and row endpoints stable to reproduce widths and floor counts.
   Use `autoDistricts` for lower-density residential, commercial and industrial
   edge districts; reserve parks, beaches, ocean and working yards before infill.
3. Run the [small geometry fixtures](../../plugins/city/tests/check-survey-square.py) before a full
   build. From the repository root, use the same Python environment as the cook.

   ```sh
   uv run --no-project --python 3.12 --cache-dir build/TerrainCache/python \
     --with-requirements plugins/city/tools/city/requirements.txt \
     -- python -B plugins/city/tests/check-survey-square.py
   ```

4. For a requested rebuild, run `make terrain-assets GAME=harbor-district`.
   [prepare_cities.prepare](../../plugins/city/tools/prepare_cities.py) calls
   [district.cook](../../plugins/city/tools/city/district.py) through [cook.py](../../plugins/city/tools/cook.py)
   and installs the complete district in `games/harbor-district/data/maps/smena`.
   Treat those files and `build/Smena-runtime.json` as generated output.
   The next build checks input and output hashes and reuses a complete match.

## What belongs where

| Change | Source |
| --- | --- |
| Terrain, blocks and roads | [Port Fortune](maps/Smena.json) and [district.py](../../plugins/city/tools/city/district.py) |
| Traffic rules and lane markings | [Street network](../../plugins/city/tools/city/streets/network.py) |
| Footprints, shared walls and heights | [Building lots](../../plugins/city/tools/city/buildings/parcels.py) and [shared compiler](../../plugins/city/tools/city/buildings/compiler.py) |
| Doors, glazing, rooms and setbacks | [Elevation rules](../../plugins/city/tools/city/buildings/architecture.py) and [facade workflow](FACADE_WORKFLOW.md) |
| Actor starts and mission destinations | [World](cgame/HWorld.m) and [missions](QUESTS.md) |

## Choose the street character

Use [façade photos](../../plugins/buildings/textures) for upper floors and
[storefront photos](art/storefronts/README.md) at street level.
[FacadeImage.choices](../../plugins/buildings/src/LCArchitecture.m) groups window
grids by building use. [StorefrontPhoto](../../plugins/buildings/src/LCStorefrontPhoto.m)
fits the shop surround to each opening. Check the generated surfaces with
`tests/check.sh buildings` at close, flat and skyline detail.

## Keep tiled textures at 128 texels per metre

Use metres as UVs for repeated tiles and local coordinates for photographs
fitted to an opening. Keep lighting separate from surface colour.
See [photo sources](FACADES.md) and [street materials](STREETS.md#street-materials).

## Verify a change

With district data available, `games/harbor-district/tests/check.sh survey` checks
image sizes and preparation caching. For a requested
visual review, check transitions between detail levels and the camera at the
Port Fortune starting point and near the map limits. [CameraReview](../../plugins/city/tests/CameraReview.m)
exercises those sites. [SurveyReview](../../plugins/city/tests/SurveyReview.m) captures
the starting camera and street and aerial views.

## Urban design checks without screenshots

Port Fortune enables `urbanDesign` in the map plan. These switches use the
same production polygon and facade compiler as the runtime cook:

- `addresses`: choose a real outward-facing door after all neighbours are known.
  A 1.8 m paved route connects each setback to the sidewalk network. One address
  remains one building. Door widths and photo selection come from use and size.
- `corners`: use a stable seeded mixture of square, chamfered and rounded
  corners only where two actual street sidewalks meet. The removed footprint
  becomes pavement in the same cook; it is not ornamental geometry on a box.
- `garages`: accept service bays only when a clear interior, vehicle approach,
  curb ramp and flat terrain all fit. Keep the pedestrian door separate and use
  the existing photo concrete slab finish for the driveway. Upper storeys above
  the opening still receive the ordinary facade; garage cuts are ground-level.
- `roads`: set crosswalks beyond actual intersecting asphalt (including skewed
  approaches), use signals at major junctions and zebras at minor ones, and
  complete blind-end sidewalk returns where the footprints permit.
- `roadHardware`: fit the [photographed sewer covers and storm drains](STREETS.md#road-fittings)
  to cleared asphalt and actual raised curb edges. Drainage follows grade and
  the existing markings, crossing, driveway and deck masks; no collision changes.
- `parks`: put small paved seating/light nodes on existing park paths. Keep
  furniture, trees and rail supports out of door links and vehicle approaches.

- `decorations`: build seeded, contextual groups from the existing street kit
  and the Scener decoration catalog. Residential gates, garden objects,
  utility clutter, commercial furniture, park and leisure pieces use distinct
  neighborhood placement rules. The same manifest supplies native collision
  bounds and prop identities. Keep door, driveway, traffic and walking
  clearance; do not simply cover every lawn with random props.

After a recook, audit **actual** serialized fixtures separately from candidate
geometry. This reports counts by district/model and exact VIL6/VIL7 placements:

```sh
python3 -B plugins/city/tools/audit_fixtures.py \
  games/harbor-district/data/maps/smena/world.bin \
  games/harbor-district/maps/Smena.json build/HarborDecor/fixtures.json \
  --catalog games/harbor-district/data/street-props/decorations.json
```

Utility wires are not placable strips or random skyline clutter. The
`utilityPole` manifest defines four conductor sockets on the Scener prefab.
The [line cooker](../../plugins/city/tools/city/utility_lines.py) connects aligned
poles and adds companion poles only through the usual placement and walking
clearance checks. Cable corridors must avoid roads, footprints and elevated rail,
with 4.8 m minimum headroom. VIL7 appends pairs of the final VIL6 fixture
indices, rather than duplicate pole transforms. Native
[UtilityLines](../../plugins/city/src/UtilityLines.m) builds the sagging, continuous
photo-metal strips in the existing streamed bridge batch. To audit all sockets,
conductors and geometry in a cooked map:

```sh
mkdir -p build/HarborUtilityReview
games/harbor-district/tests/build-review.sh build/HarborUtilityReview UtilityLineReview
build/HarborUtilityReview/review games/harbor-district/data/maps/smena
```

### Regional highway, tunnel and waterfront crossing

`transportWays` adds explicit layered carriageways without rebuilding
existing lots or mistaking an underground crossing for a street junction.
Each way names its start/end connection and lane count; sections use `cut`,
`tunnel`, `viaduct` or `suspension` and metric stations `[x,z,y]`.
A null height follows terrain; a named height follows the already-cooked
deck of that way, so an overlapping lane taper has one elevation. Optional
fourth station coordinates narrow a ramp to its painted and paved nose.
The speed, direction and join records also feed the traffic route cooker.

The [transport compiler](../../plugins/city/tools/city/transport.py) checks
terrain clearance, grades, building footprints and the actual water crossing.
It packs VIL8 deck stations with real widths and merge-side openings, and
reserves low surface roads from later planting/furnishing. Open cuts and
viaduct landing sections whose sloping terrain meets the deck (VIL8 station
flag bit 8) hide the surveyed bed for rendering only; terrain above a tunnel
retains its own independent surface, roads and collision. The native map
uses these indexed deck triangles for height-aware vehicle/pedestrian contact
and the actual walls, soffit, tower solids and camera clearance. The radar
uses the same station footprints and draws the tunnel dashed. Tunnel lights
reuse four local SceneKit sources near the camera from the actual ceiling
fixtures, not thousands of lights.

`transportWayfinding` references actual named ways, exact centerline
stations, legal lane ranges and travel direction. The cooker clips lane arrows
and yield teeth against the road's actual deck triangles, checks sign-support
clearance from the neighboring carriageways and lots, and emits compact
optional layout metadata. A branch arrow requires a real right-hand expressway
exit ahead; the yield marks refer to the entrance's physical `yieldAt` station.
Posted speed boards use the same validated km/h limit as traffic rules. The
native map streams the green printed panels, metal gantries and paint with the
road cells, and indexes their physical supports and overhead clearance,
without additional textures or separate scene nodes.

```sh
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python \
  --with-requirements plugins/city/tools/city/requirements.txt -- \
  python -B plugins/city/tests/check-transport.py
mkdir -p build/HarborTransportReview
games/harbor-district/tests/build-review.sh build/HarborTransportReview TransportReview
build/HarborTransportReview/review games/harbor-district/data/maps/smena
mkdir -p build/HarborWayfindingReview
games/harbor-district/tests/build-review.sh build/HarborWayfindingReview WayfindingReview
build/HarborWayfindingReview/review games/harbor-district/data/maps/smena
```

`missionAnchors` reserves existing campaign population slots by their geographic
patrol endpoints or parked vehicle model and position. The city still generates
and verifies the route or stall; if the authored location can no longer be
matched, cooking fails rather than silently moving a mission to another street.
Slot zero remains the player’s starting car.

From the repository root, an agent can inspect the complete layout without
launching the game (generated files belong under ignored `build/`):

```sh
uv run --offline --no-project --python 3.12 --cache-dir build/TerrainCache/python \
  --with-requirements plugins/city/tools/city/requirements.txt -- \
  python -B plugins/city/tools/audit_district.py \
  games/harbor-district/maps/Smena.json build/HarborCityAudit/final
```

`audit.json` contains counts and each compiled building's actual serialized
door records, storeys, street-facing secondary walls and roof triangles. Counts are grouped by building
use and district, along with connected road components, residential driveways,
coastal surfaces and actual waterfront prop placements. It
also identifies garage ramp matches and reports disconnected entrances.
`layout.geojson` is a local-metre map with roads, sidewalks, parks, buildings,
entrances, driveway clearance, street furniture and crossing types. It is not
longitude/latitude. Compare successive output folders rather than saving
large diagnostics or screenshots in Git.

Run `games/harbor-district/tests/check.sh urban` for the three pinned Python
geometry suites before recooking. It is also included in the full `check` target.
The native `tests/check.sh buildings district simulation playthrough` groups
inspect rendered door and top-window coverage, collision, routing and the
actual campaign. Geometry diagnostics alone do not prove visual quality;
open a street view when a visual playtest is requested.

## Suspension bridges and tunnel portals

The survey owns the driveable deck/cut, lane profiles, height and physical
clearance. [SuspensionBridge](../../plugins/city/src/SuspensionBridge.m) consumes
that straight deck axis, its width/level, two fractional tower stations and
the foundation height. The generator is independent of Port Fortune's
coordinates. It builds two pointed masonry portals (no centre pillar in the
carriageway), water foundations, stepped crowns, four circular sagging cables,
vertical hangers attached to cantilevered cross-beams, and a continuous steel
stiffening truss and handrail. `LCSuspensionSolids` derives foundations, tower
shafts, overhead arch sections and anchor blocks from the same frame and arch
curve. No below-headroom obstruction is added within the clear lane width.

The mesh uses the existing CC0 photographic `photo_concrete` ashlar,
`photo_stone` masonry, `concrete_wall_006` trim and `metal_plate_02` steel
([source catalogue](FACADES.md)); all normal/UV surfaces are actual geometry.
It adds no bitmap or model payload. A 230 m test bridge with 18 m deck and
27.4 m towers above the deck produces 12,632 close and 7,304 distant triangles.
Both levels retain the main cable stations and silhouette, with fewer distant
posts and interior braces. Each structural piece belongs to exactly one
streamed terrain cell; its LOD origin is the cell mesh's actual centre, not
the city origin.

[TunnelPortal](../../plugins/city/src/TunnelPortal.m) adds a cast-concrete
collar, photographed steel plaque/guards, hooded face lights, and lettering
from the shared road glyph atlas. It is an overlay on the actual terrain
opening, not a second tunnel. Its 158 triangles per mouth have no surface
inside the clear road rectangle below the declared ceiling. Existing tunnel
strip positions also drive a maximum of four local, attenuated omni lights
near a camera inside the underground level; they're hidden outside it.
The lower plaster course, concrete base and ceiling remain the survey's
wall surfaces. `LCTunnelWallDetails` adds their thin guide band, upper utility
tray, staggered photo-ribbed ventilation panels, reflectors and native-glyph
SOS plates. A continuous metric station maintains repeats across streamed
spans. The 860 m tunnel test adds 2,328 triangles and never extends more than
56 mm inward from the wall (outside the actual white road-edge marking).

To validate the reusable structure, collision headroom, UVs, winding, LODs
and cell ownership (also on a rotated non-Smena axis), run from repo root:

```sh
make -j4 -f games/harbor-district/tests/Checks.mk review=SuspensionBridgeReview \
  build/HarborChecks/Reviews/SuspensionBridgeReview/review
build/HarborChecks/Reviews/SuspensionBridgeReview/review
```

Then use the actual cooked map and `SurveyReview --view` from the shoreline,
through the tower's carriageway and at each tunnel mouth, rather than judging
an isolated structure alone.

## Park landscaping and district vegetation

[landscape.populate](../../plugins/city/tools/city/landscape.py) runs after
roads, entrances, waterfront, street inventory and public-space placements
have been accepted. It keeps existing curb/path tree coordinates and finishes
exactly. Only the broad lawn-grid trees inside authored parks are replaced;
other lawn/garden trees can receive deterministic scale/yaw/model traits if
their actual trunk and crown still fit. Each park has an independent random
stream, a genuine open central recreation reserve, and grove anchors on its
perimeter and around real gathering points. Mature trees and more manicured
shrub islands characterize wealthy parks, smaller looser groups characterize
working neighborhoods, and coastal parks mix the shared palms with deciduous
crowns. Port parks use sparse windbreak-like groups. A failed cluster is not
replaced by isolated random trees.

The existing photographed Scener **HPR5** models remain the only vegetation
assets: each deciduous tree is 116/40 near/far triangles, palms 124/80 and
shrubs only 20/8. The actual near/far canopy radii and leaf heights define
setbacks to buildings, roads, low paths, rail/transport exclusion and every
potential connecting utility wire run. The native trunk collision uses the
scaled 25cm half-box; the cooker uses its circumscribed envelope. Shrubs are
explicit kind-27 fixtures with the same measured rotated/height-bounded solid
in `foliage_outline` and [CityMap](../../plugins/city/src/CityMap.m), rather
than an arbitrary tree-sized blocker. Existing world files still decode.
Street lights, driveways, address approaches, paths, garages, play equipment
and reserved mission paths remain clear.

Worn soil marks only actual play equipment, short local approach links and
intentional beds. [chart](../../plugins/city/tools/city/output.py) samples
those polygons at subpixel centers then area-filters to the existing
land-cover green channel, clipped to turf. [LawnFinish](../../plugins/city-authoring/render/StreetBlockRenderer.m)
blends the established licensed grass, sand and stone photographs only there;
no fake new photographic texture, decal rectangle, excess terrain mesh or
new bitmap asset is introduced. Precise mask area on the 2 km Smena preview
is 1,493 m² versus 1,486 m² of authored polygons, with zero hardscape overlap.

A related mission invariant is now explicit: [authored_patrols](../../plugins/city/tools/city/traffic/routes.py)
reserves the actual clear mapped sidewalk substring between each mission's
endpoints before selecting ordinary patrol centres. A remote obstacle cannot
shift those authored identities by shortening a separate portion of a path.
The nearest ordinary patrol is replaced (not duplicated); an obstructed
reserved path raises an error instead of being forced through scenery.

The native `ParkLandscapeReview` and `check-park-landscape.py` verify the
actual model envelopes, deterministic policies, existing prop positions,
road/path/entrance and utility/rail clearance, packed variants, intentional
open lawns and real soil coverage. The complete isolated Smena preflight
retained every non-vegetation fixture tuple and all five exact mission paths,
with the required parked Cayo unchanged. Its 16 parks replace 657 grid trees
with 401 deciduous trees and 15 palms in 73 intentional groves, plus 411
shrubs in 112 beds. Every park retains 30–34% explicitly open central lawn.
Whole-map foliage triangles **decrease** from 715,608 to 695,992 near and
248,400 to 242,648 far, even with 170 additional vegetation fixture nodes.
Native collision tests verified all 411 shrubs at ground and clear above.

### Visual-only industrial survey edge

The finite playable area does not pretend to contain another drivable town.
The optional `urbanDesign.industrialHorizon` recipe extends only the
appearance of dominant industrial districts within 35 m of the survey edge.
[The cooker](../../plugins/city/tools/city/horizon.py) writes compact rows in
`layout.json` using an independent deterministic seed; every candidate stays
within a 100 m perimeter cell and avoids the corner tiles. The
[renderer](../../plugins/city/src/CityHorizon.m) requires continuous actual
dry edge frontage under the entire projected silhouette and rejects steep
or wet gaps. The near apron changes from the source edge finish to unmarked
photographed pavement after 24 m, then soil in the distance; the source
painted road does not run into a fictitious inaccessible town.

Each factory silhouette uses 14 triangles: four walls and a real pitched
roof with photographed industrial façade and metal finishes from the
existing palette. They are batched by the existing streamed perimeter tile,
not separate movable objects, and cast no shadows onto the playable scene.
The original sea horizon is untouched. The recipe never contributes to
buildings.plan, collision, radar, routing, traffic, gameplay terrain or any
new bitmap. The isolated 2 km packed-map probe identified 43 silhouettes
(602 triangles whole perimeter, at most 28 per loaded boundary tile).
The native `LandHorizonReview` tests outside-frame/wet/partial and budget
invariants. For matched real images, use
`tools/capture-industrial-horizon.sh MAP_DIRECTORY OUTPUT_DIRECTORY`
at the same fixed hour on an original map and a copy with the recipe.
The three views cover the southern workshop, outward West Freight yard,
and a seaward negative control. Do not treat the portable placement proof
as a native screenshot or visual acceptance.
