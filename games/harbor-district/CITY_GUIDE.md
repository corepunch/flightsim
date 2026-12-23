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
