# Harbor District building uses

Set `use` on a building, district or street row in [Smena.json](maps/Smena.json).
[buildings](../../plugins/city/tools/city/district.py) places the footprint and entrance.
[DistrictBuildings](../../plugins/city/tools/city/buildings/facades.py) fits the street elevation.

| Use | Street treatment |
| --- | --- |
| `apartments` | Residential entrance and upper window rows |
| `office` | Office frontage with a glazed lobby where space permits |
| `retail` | Complete shopfront photographs selected by trade |
| `hotel` | A photographed entrance or lobby |
| `industrial` | Factory elevations and industrial finishes |
| `villa` | Large detached hillside house, recessed photo windows, loggia/portico, tiled roof and yard |
| `bungalow` | Single-storey detached home, light residential finishes and porch |
| `cottage` | Compact one- or two-storey home, pitched roof and sheltered entry |
| `shack` | Compact one-storey home, weathered timber and simpler roof/door hood |

Domestic roof height depends on the shorter footprint span and roof family.
The [house compiler](../../plugins/city/tools/city/buildings/houses.py) fits
porches and window clearances against actual terrain and reserved space. The
[neighborhood generator](../../plugins/city/tools/city/neighborhoods.py)
selects dimension/footprint/setback ranges in metres per use, rather than
shrinking a commercial block.

The four detached types use the photographed panel, sash and entrance catalogs; the surveyed footprint
and floor count remain authoritative. The cooker fits an entrance porch against the actual road,
neighboring footprints, walk and local slope. Optional piers are omitted or the canopy shortened
if they block the approach. The native mesh, door opening, walk blockers and damage hit boxes use the
same fitted record. On sloping lots, uphill sashes clear the hillside and downhill walls expose a
masonry plinth. Short street-facing returns can take one narrower sash where the reveal fits.

Run `bash plugins/city/tests/check-residential.sh` to test flat and 9%-grade lots through the production
plan encoder and runtime decoder at all three LODs. With `--capture build/ResidentialReview`, it also
renders four fixtures and a street-level view of the villa using SceneKit/Metal. Keep captures out of Git.

Add a courtyard or drive-in garage to an explicit footprint using the
[plan format](STREETS.md#buildings). [BuildingCompiler](../../plugins/city/tools/city/buildings/compiler.py)
keeps the garage opening clear through the façade and collision volume.
[LCBuildingGenerator](../../plugins/buildings/src/LCBuildingGenerator.m) draws the
resulting walls at each detail level.

Use [small geometry checks](../../plugins/city/tests/check-survey-square.py) for tenant and
garage placement and `games/harbor-district/tests/check.sh buildings` for
the compiled district.
