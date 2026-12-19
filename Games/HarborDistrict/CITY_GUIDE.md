# Harbor District city guide

## What belongs where

| Change | Source |
| --- | --- |
| Terrain, blocks and roads | [Smena](Maps/Smena.json) and [district.py](Tools/city/district.py) |
| Traffic rules and lane markings | [Street network](Tools/city/streets/network.py) |
| Footprints, shared walls and heights | [Building lots](Tools/city/buildings/parcels.py) and [shared compiler](Tools/city/buildings/compiler.py) |
| Doors, glazing, rooms and setbacks | [Elevation rules](Tools/city/buildings/architecture.py) and [facade workflow](FACADE_WORKFLOW.md) |
| Actor starts and mission destinations | [World](Swift/World.swift) and [missions](QUESTS.md) |

Edit the district plan in local metres. Apply changes to the common generation
rules. Keep actor starts and mission destinations in the same coordinate frame.

## Choose the street character

Use [façade photos](Data/Architecture) for upper floors and
[storefront photos](Art/Storefronts/README.md) at street level.
[FacadeImage.choices](Swift/Buildings/RegionalFacades.swift) groups window
grids by building use. [StorefrontPhoto](Swift/Buildings/StorefrontPhoto.swift)
fits the shop surround to each opening. Check the generated surfaces with
`Tests/check.sh buildings` at close, flat and skyline detail.

## Keep tiled textures at 128 texels per metre

Use metres as UVs for repeated tiles and local coordinates for photographs
fitted to an opening. Keep lighting separate from surface colour.
See [photo sources](FACADES.md) and [street materials](STREETS.md#street-materials).

## Verify a change

Use [small plan fixtures](Tests/check-survey-square.py) for generation changes.
On request, [rebuild the district](STREETS.md#rebuild-the-district). For a requested
visual review, check transitions between detail levels and the camera at the
Smena starting point and near the map limits. [CameraReview](Tests/CameraReview.swift)
exercises those sites. [SurveyReview](Tests/SurveyReview.swift) captures
the starting camera and street and aerial views.
