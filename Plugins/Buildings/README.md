# Buildings

The kit starts from revision `63b79cc` of the sibling `buildings` repository.
The photo boxes and [marquee sizes](src/LCFacade.h) track `dda489a`.
This checkout retains caller-specified openings and adds flat caps for
explicit marquee heights. Preserve these contracts when importing changes.
The app and default checks build from this checkout alone.

[Buildings.mk](Buildings.mk) archives the Objective-C sources as
`libLibertyBuildings.a` for each target SDK. The Swift survey sources
compile with the client so it can specialize the mesh writer for its
vertex layout. No SceneKit nodes are created in the survey workers.

- [LCBuilding.buildingWithSpec](src/LCBuilding.m) makes one rectangular
  SceneKit building from a photo catalogue. [LCFacade](src/LCFacade.h)
  cuts wall openings and divides the total height into storeys.
  `LCMarqueeDimensions` gives both renderers four sizes. Standalone signs
  keep the photo's width and height and use the selected projection.
  Harbor fits all three dimensions to the entrance and tenant span.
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
