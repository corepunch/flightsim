# Harbor District city guide

## Generate Port Fortune

[Maps/Smena.json](Maps/Smena.json) is the source for the entire 1 km² district.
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
   and installs the complete district in `games/harbor-district/Data/Maps/Smena`.
   Treat those files and `build/Smena-runtime.json` as generated output.
   The next build checks input and output hashes and reuses a complete match.

## What belongs where

| Change | Source |
| --- | --- |
| Terrain, blocks and roads | [Port Fortune](Maps/Smena.json) and [district.py](../../plugins/city/tools/city/district.py) |
| Traffic rules and lane markings | [Street network](../../plugins/city/tools/city/streets/network.py) |
| Footprints, shared walls and heights | [Building lots](../../plugins/city/tools/city/buildings/parcels.py) and [shared compiler](../../plugins/city/tools/city/buildings/compiler.py) |
| Doors, glazing, rooms and setbacks | [Elevation rules](../../plugins/city/tools/city/buildings/architecture.py) and [facade workflow](FACADE_WORKFLOW.md) |
| Actor starts and mission destinations | [World](Swift/World.swift) and [missions](QUESTS.md) |

## Choose the street character

Use [façade photos](../../plugins/buildings/textures/architecture) for upper floors and
[storefront photos](Art/Storefronts/README.md) at street level.
[FacadeImage.choices](../../plugins/buildings/src/RegionalFacades.swift) groups window
grids by building use. [StorefrontPhoto](../../plugins/buildings/src/StorefrontPhoto.swift)
fits the shop surround to each opening. Check the generated surfaces with
`Tests/check.sh buildings` at close, flat and skyline detail.

## Keep tiled textures at 128 texels per metre

Use metres as UVs for repeated tiles and local coordinates for photographs
fitted to an opening. Keep lighting separate from surface colour.
See [photo sources](FACADES.md) and [street materials](STREETS.md#street-materials).

## Verify a change

With district data available, `games/harbor-district/Tests/check.sh survey` checks
image sizes and preparation caching. For a requested
visual review, check transitions between detail levels and the camera at the
Port Fortune starting point and near the map limits. [CameraReview](../../plugins/city/tests/CameraReview.swift)
exercises those sites. [SurveyReview](../../plugins/city/tests/SurveyReview.swift) captures
the starting camera and street and aerial views.
