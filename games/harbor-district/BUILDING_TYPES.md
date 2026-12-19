# Harbor District building uses

Set `use` on a building, district or street row in [Smena.json](Maps/Smena.json).
[buildings](../../plugins/city/tools/city/district.py) places the footprint and entrance.
[DistrictBuildings](../../plugins/city/tools/city/buildings/facades.py) fits the street elevation.

| Use | Street treatment |
| --- | --- |
| `apartments` | Residential entrance and upper window rows |
| `office` | Office frontage with a glazed lobby where space permits |
| `retail` | A seeded trade, display and sign at the pedestrian entrance |
| `hotel` | A hotel sign and lobby |
| `industrial` | Factory elevations and industrial finishes |

Add a courtyard or drive-in garage to an explicit footprint using the
[plan format](STREETS.md#buildings). [BuildingCompiler](../../plugins/city/tools/city/buildings/compiler.py)
keeps the garage opening clear through the façade and collision volume.
[LCBuildingGenerator](../../plugins/buildings/src/LCBuildingGenerator.swift) draws the
resulting walls at each detail level.

Use [small geometry checks](../../plugins/city/tests/check-survey-square.py) for tenant and
garage placement and `games/harbor-district/Tests/check.sh buildings` for
the compiled district.
