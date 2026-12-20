# Buildings

The standalone viewer and Harbor District compile the same kit from this
directory. [LCBuildingGenerator.generate](src/LCBuildingGenerator.swift)
takes an array of [RegionalBuilding](src/RegionalPlans.swift) plans, a detail
level per plan or per batch, and optional damage and garage data. It returns
shell, upper, street and balcony meshes. Each [CityMesh](src/LCMesh.swift) carries
positions, normals, UVs, colors and indices grouped by material slot.
[Output.install](scene-kit/LCSceneMesh.swift) binds materials after
generation, keeping streaming workers independent of SceneKit.

- The [standalone caller](src/LCBuilding.m) selects a photo catalogue and
  optional explicit doors, marquees and garage. [LCPhotoLayout.plan](scene-kit/LCPhotoLayout.swift)
  supplies the wall dimensions and reserved openings. The viewer adds catalogue trim and
  equipment to the completed node.
- [CityMapRenderer](../city/render/CityMapRenderer.swift)
  supplies surveyed contours, storeys, tenants, parking clearances and
  damaged panes. Its map compiler and architecture catalogue supply the
  inputs for each street. [PhotoElevation](src/PhotoElevation.swift) chooses
  a complete upper front for each exposed span between the shops and roof.
- [LCPhotoRecord](src/LCPhotoRecord.m) reads the measured marks from one
  manifest. [LCPhotoRecord.plate](src/LCPlate.swift) maps them to metres.
  A single UV transform covers masonry and window backs. The jambs, head
  and sill extend the narrow trim along each opening into the recess.
  [LCPlate.revealBounds](src/LCPlate.swift) limits the strip to 1/256 of
  the photograph on each axis, stopping at adjacent openings and wall edges.
  The skyline keeps the same photograph on one quad. Both use
  [ElevationBuilder.surface](src/LCPlate.swift) for panel cuts,
  recessed openings and measured photo marquees. [LCPlate.Sign.boardDepth](src/LCPlate.swift)
  sizes ordinary shop boards. [ElevationBuilder.shopSigns](src/RegionalStorefronts.swift)
  fits [marquee and wrapSign](src/LCMarquee.swift) to the tenant, entrance and
  adjacent wall. [LCRollingShutter](src/LCRollingShutter.m) clips slats at the lintel.
- [ElevationBuilder.balcony](src/LCBalcony.swift) reads the slab width,
  door threshold, lintel and projection from each balcony mark. Leave the
  wall shadow and doors in the photo. The separate mesh uses the concrete
  and metal photographs from [Architecture](textures/architecture). Nearby
  railings include individual bars. The middle distance keeps corner posts
  and handrails. The skyline keeps the projecting slabs.
- [FlightBuildings](flight/FlightBuildings.m) supplies contours and terrain
  texture scale to [LCBuildFootprint](src/LCFootprint.m) for flight terrain.

[Buildings.mk](Buildings.mk) builds the native archive for each game SDK.
[Standalone.mk](Standalone.mk) packages the Swift and Objective-C sources
for macOS. [Viewer](viewer) is the building studio: `make && open build/Buildings.app`.
It shows one surveyed building through [PhotoElevation](src/PhotoElevation.swift),
the path Harbor uses, with its front, sides, back and roof, and can stand
that building in a row of others drawn from the same seed. The inspector sets style, use, wall, width, floors and
storey height. Export Image writes a PNG of the current view. Export Model
writes a USDZ of the buildings, ground and lights, and both write a JSON
note of the settings beside the file. Enter rolls a new seed while the view
is focused. `--district` starts from a 39 m, 9-floor modern hotel and accepts
`--width`, `--floors`, `--height`, `--style`, `--use`, `--side`, `--seed`,
`--snapshot` and `--exit`. `--row` opens on the row. `--model FILE` writes
the USDZ without the save panel. `--plugin` keeps the catalogue spec demo.
`~/Developer/buildings` runs that same makefile and writes the app into its
own `build/`. Harbor builds from the game checkout alone.

## Textures

[Textures](textures) owns the runtime images. The [source sheets](art/building-sheets)
and measurements stay out of app bundles. The [Harbor workflow](../../games/harbor-district/FACADE_WORKFLOW.md)
describes the packing and checks.

| Library | Consumer |
| --- | --- |
| [Architecture](textures/architecture) and [Environment](textures/environment) | Harbor loads the fitted photographs, signs, doors, interiors and reflection faces. [LCBuildingResources](src/Resources.swift) resolves the same layout in the checkout and bundle. |
| [Facades](textures/facades) | The viewer and Harbor use identical JPEGs and manifest records. The viewer packages them under `facades` and Harbor preserves the plugin path. [Standalone.mk](Standalone.mk) resolves it relative to `KIT`. |
| [Flight](textures/flight) | [Bundle resources](../../tools/bundle-resources.sh) installs the flight tiles under `Terrain/Buildings`. The [terrain preview](../../tools/TerrainPreview.m) reads the originals. |

Run `games/harbor-district/Tests/check.sh geometry assets` for the surveyed
plans and photos, `make check-footprints` for flight terrain and
`make check-building-specs` for the standalone catalogue. The viewer's
`make check` runs the same [catalogue checks](tests/Specifications.m).
