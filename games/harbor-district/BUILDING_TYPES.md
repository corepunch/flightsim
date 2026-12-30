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
On multi-storey homes the window bays on either side of an entrance keep the
same horizontal positions on each floor. An upper floor can also fit a sash
above the door. This keeps the door clearance and terrain-seated sills while
giving the elevation a coherent rhythm, as in the shared facade layout used by
[Volta](https://github.com/jcllobet/volta/blob/main/docs/FACADES.md).
Villas retain a consistent family per address: traditional homes can use tan
or red brick, modern homes plaster or painted boards, and Mediterranean homes
plaster. A house-wide sash proportion varies the windows without moving their
shared axes. Selected upper front windows have shallow French guards: green
rails with a crossbar, dark vertical bars, or horizontal rails for the three
families respectively. These are window guards, not accessible balcony floors;
they stay within the existing sill projection and reuse shared materials. The
skyline LOD omits the guards.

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
