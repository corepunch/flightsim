# Buildings

The standalone viewer and Harbor District compile the same kit from this
directory. [LCBuildingGenerate](src/LCBuildingGenerator.m)
takes an array of [LCRegionalBuilding](src/LCRegionalPlans.m) plans, a detail
level per plan or per batch, and optional damage and garage data. It returns
shell, upper, street and balcony meshes. Each [LCMesh](src/LCMesh.m) carries
positions, normals, UVs, colors and indices grouped by material slot.
[LCSceneInstallBuilding](scene-kit/LCSceneMesh.m) binds materials after
generation, keeping streaming workers independent of SceneKit.

- [LCBuilding](src/LCBuilding.m) assembles both the [studio survey](scene-kit/LCDistrictPreview.m)
  and the catalogue demo. [LCScenePhotoLayout](scene-kit/LCPhotoLayout.m) fits
  whole street photos below the upper walls and binds the
  opaque gravel deck. Both paths use the same parapet, trim and rooftop equipment.
  Surveyed walls keep the fitted crops from [LCPhotoElevationTiles](src/LCPhotoElevation.m).
- [CityMapRenderer](../city/render/CityMapRenderer.m)
  supplies surveyed contours, storeys, tenants, parking clearances and
  damaged panes. Its map compiler and architecture catalogue supply the
  inputs for each street. [LCPhotoElevationTiles](src/LCPhotoElevation.m) chooses
  a complete upper front for each exposed span between the shops and roof.
- [LCPhotoRecord](src/LCPhotoRecord.m) reads the measured marks from one
  manifest. [LCPhotoRecordPlate](src/LCPlate.m) maps them to metres.
  A single UV transform covers masonry and window backs. The jambs, head
  and sill extend the narrow trim along each opening into the recess.
  [LCRevealBounds](src/LCPlate.m) limits the strip to 1/256 of
  the photograph on each axis, stopping at adjacent openings and wall edges.
  The skyline keeps the same photograph on one quad. Both use
  [LCPlateSurface](src/LCPlate.m) for panel cuts,
  recessed openings and explicit studio signs.
  [LCStreetTiles](src/LCStorefrontPhoto.m) fits complete shop, entrance and shutter
  photographs across each tenant’s span. All detail levels use the same UVs.
  [LCRollingShutter](src/LCRollingShutter.m) handles moving garage gates.
- [LCBalcony](src/LCBalcony.m) reads the slab width,
  door threshold, lintel and projection from each balcony mark. Leave the
  wall shadow and doors in the photo. The separate mesh uses the concrete
  and metal photographs from [Architecture](textures). Nearby
  railings include individual bars. The middle distance keeps corner posts
  and handrails. The skyline keeps the projecting slabs.
- [FlightBuildings](flight/FlightBuildings.m) supplies contours and terrain
  texture scale to [LCBuildFootprint](src/LCFootprint.m) for flight terrain.

[Buildings.mk](Buildings.mk) builds the native archive for each game SDK.
[Standalone.mk](Standalone.mk) packages the native library
for macOS. Build and open the [studio](viewer) with `make && open build/Buildings.app`.
It shows one building or a row drawn from the same seed. The inspector sets style, use, wall, width, floors and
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

The studio and Harbor District read the same flat `plugins/buildings/textures/`
directory in the checkout and bundle. [LCBuildingTextureDirectory](src/LCArchitecture.m)
resolves it once. [catalog.json](textures/catalog.json) records each packed
image once, including street trades, hit regions and measured upper openings.
[Source measurements](art/building-sheets/photo-records.json) stay with the
sheets. The studio survey and Harbor share the same street layout. Explicit
door and marquee overrides are available in the standalone spec editor.
The app accepts a complete override directory
with `--textures`. [Flight packaging](../../tools/bundle-resources.sh) selects
only the four flight tiles for `terrain/buildings`.

Run `games/harbor-district/tests/check.sh geometry assets` for the surveyed
plans and photos, `make check-footprints` for flight terrain and
`make check-building-specs` for the standalone catalogue. The viewer's
`make check` runs the same [catalogue and studio checks](tests/Specifications.m).
