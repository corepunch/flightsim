# Buildings

The game pins the library sources from the sibling `buildings` repository
at `63b79cc`. The app and default checks build from this checkout alone.
For an update, import the kit files in `src/` from the chosen revision,
excluding the preview host and street row, and update the revision here.
The standalone caller test in `Tests/Specifications.m` follows the same revision.

[Buildings.mk](Buildings.mk) archives the Objective-C sources as
`libLibertyBuildings.a` for each target SDK. The Swift survey sources
compile with the client so it can specialize the mesh writer for its
vertex layout. No SceneKit nodes are created in the survey workers.

- [LCBuilding.buildingWithSpec](src/LCBuilding.m) makes one rectangular
  SceneKit building from a photo catalogue. [LCFacade](src/LCFacade.h)
  cuts wall openings and divides the total height into storeys.
- [FlightBuildings](Flight/FlightBuildings.m) decodes the flight map and
  supplies indexed contours, elevations and the terrain texture scale to
  [LCBuildFootprint](src/LCFootprint.m). Batching retains the flight
  palette, sloping foundations, entrance UVs and two roof UV sets.
- [DistrictBuildings.generate](../../Games/HarborDistrict/Swift/Buildings/DistrictBuildings.swift)
  binds Harbor's VBP6 plans to [LCSurvey](src/LCSurvey.swift) and
  [LCOpenings](src/LCOpenings.swift). Harbor owns its fitted photo catalogue,
  tenants, window damage, parking layout, light samples and streamed detail.
  [LCRollingShutter](src/LCRollingShutter.m) clips slats at the lintel for
  both the standalone building and driveable garages.

Run `make check-footprints` and `Games/HarborDistrict/Tests/check.sh geometry`
for the two map paths. Run `make check-building-specs` for the rectangular
caller using the standalone catalogue at `../buildings/textures` or pass
`BUILDING_TEXTURES=/path/to/textures`. The app uses each game's own
materials and requires no separate demo texture folder.
