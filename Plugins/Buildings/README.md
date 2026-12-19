# Buildings

The standalone viewer and Harbor District compile the same kit from this
directory. [LCBuildingGenerator.generate](src/LCBuildingGenerator.swift)
takes an array of [RegionalBuilding](src/RegionalPlans.swift) plans, a detail
level per plan or per batch, and optional damage and garage data. It returns
shell, upper and street meshes. Each [CityMesh](src/LCMesh.swift) carries
positions, normals, UVs, colors and indices grouped by material slot.
[CityMesh.node](SceneKit/LCSceneMesh.swift) binds the host's materials after
generation, keeping streaming workers independent of SceneKit.

- The [standalone caller](src/LCBuilding.m) selects a photo catalogue and
  optional explicit doors, marquees and garage. [LCPhotoLayout.plan](SceneKit/LCPhotoLayout.swift)
  maps the photo marks to wall metres. The viewer adds catalogue trim and
  equipment to the completed node.
- [Harbor District](../../Games/HarborDistrict/Swift/CityMapRenderer.swift)
  supplies surveyed contours, storeys, tenants, parking clearances and
  damaged panes. Its map compiler and architecture catalogue supply the
  inputs for each street.
- Both use [ElevationBuilder.surface](src/LCPlate.swift) for panel cuts,
  recessed openings and [rectangular marquees](src/RegionalStorefronts.swift).
  [LCPlate.Sign.boardDepth](src/LCPlate.swift) sizes ordinary shop boards.
  [LCMarqueeDimensions](src/LCFacade.h) varies the size within the available
  bay. [LCRollingShutter](src/LCRollingShutter.m) clips slats at the lintel.
- [FlightBuildings](Flight/FlightBuildings.m) supplies contours and terrain
  texture scale to [LCBuildFootprint](src/LCFootprint.m) for flight terrain.

[Buildings.mk](Buildings.mk) builds the native archive for each game SDK.
[Standalone.mk](Standalone.mk) packages the Swift and Objective-C sources
for macOS. The sibling viewer uses `KIT=../flightsim/Plugins/Buildings` by
default. Set `KIT` to this directory for other checkout layouts. Harbor
builds from the game checkout alone.

Run `Games/HarborDistrict/Tests/check.sh geometry` for the surveyed plans
and `make check-footprints` for flight terrain. Run `make check-building-specs`
with the standalone catalogue at `../buildings/textures` or specify
`BUILDING_TEXTURES=/path/to/textures`. The viewer's `make check` runs the
same [catalogue checks](Tests/Specifications.m).
