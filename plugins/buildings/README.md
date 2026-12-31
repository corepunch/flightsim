# Buildings

The standalone viewer and Harbor District compile the same kit from this
directory. [LCBuildingGenerate](src/LCBuildingGenerator.m)
takes an array of [LCRegionalBuilding](src/LCRegionalPlans.m) plans, a detail
level per plan or per batch, and optional damage and garage data. It returns
shell, upper, street and balcony meshes. Each [LCMesh](src/LCMesh.m) carries
positions, normals, UVs, colors and indices grouped by material slot.
[LCSceneInstallBuilding](scene-kit/LCSceneMesh.m) binds materials after
generation, keeping streaming workers independent of SceneKit. The SceneKit
adapter uses the same [Mesh](../mesh/Mesh.h) interleaved streams and validated
compact triangle elements as BSP. This is a declared plugin dependency;
positions, normals, UVs and vertex visibility colors remain exactly as
authored. Addressable groups use uint16 indices, with lossless uint32
fallback for larger meshes. Material slots and the separate transparent
street-art pass are unchanged. The City `compact-mesh` native regression
checks every cooked terrain group and all three building LODs at a real
dense cell, including exact decoded triangle addresses and source streams.

`LCRegionalPlans` maps the compressed building-plan cells and can decode an
independent editable copy for authoring. `residentPlansForKey:` is the
read-only runtime path: its synchronized weak registry publishes one exact
cell decode while render or collision consumers retain the returned array.
Dropping all consumers releases the plans; no second owning cache, geometry
or dynamic window/damage state belongs to this registry. Publishing a new
survey ground callback invalidates the old context without changing retained
readers. The native `plan-residency` review compares the actual cooked map's
projection/opening lookups and all LOD mesh streams, concurrent publication
and full release across repeated map traversal.

- [LCBuilding](src/LCBuilding.m) assembles both the [studio survey](scene-kit/LCDistrictPreview.m)
  and the catalogue demo. [LCScenePhotoLayout](scene-kit/LCPhotoLayout.m) fits
  whole street photos below the upper walls and binds the
  opaque gravel deck. Both paths use the same parapet, trim and rooftop equipment.
  Surveyed walls keep the fitted crops from [LCPhotoElevationTiles](src/LCPhotoElevation.m).
- [CityMapRenderer](../city-authoring/render/CityMapRenderer.m)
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
  The skyline keeps the same photograph on one quad. Flat upper walls also
  keep intact window prints on that quad when their UVs match and lighting
  varies along at most one axis. [LCPlate](src/LCPlate.m) retains cuts for
  broken panes, repairs, through openings and independent crops. The measured
  openings remain available for glass hits and facade trim.
  [LCStreetTiles](src/LCStorefrontPhoto.m) fits complete shop, entrance and shutter
  photographs across each tenant’s span. All detail levels use the same UVs.
  The studio survey and Harbor share the street projection and marquee placement.
  Side and rear walls with surveyed window runs use the same photographs for
  geometry and glass hits. Blind walls keep masonry. Where two retail frontages meet,
  the corner tenant’s photograph and marquee continue onto the adjoining face.
  A miter joins the painted metal bodies without stretching the print.
  The skyline omits marquee geometry.
  [LCRollingShutter](src/LCRollingShutter.m) handles moving garage gates.
- [LCBalcony](src/LCBalcony.m) reads the slab width,
  door threshold, lintel and projection from each balcony mark. Each LOD
  uses the same concrete box with five exposed faces (10 triangles).
  The wall closes the back. Doors and contact shadows stay in the photo.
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


Renderer-only photo consumers use `+[LCTexture materialForRecord:]` rather
than constructing a texture catalogue entry just to obtain a material. An
upright, unscaled, opaque 8-bit sRGB JPEG binds its original `CGImage` directly
(no same-size thumbnail raster, UI image, or unused average-color resample).
A clipped pixel probe preserves the exact existing black-corner classification;
all-dark corners use the established full backdrop repair. Non-sRGB, alpha,
rotated, oversized, and unqualified inputs retain the original oriented
thumbnail/backdrop path. `LCTexture.averageColor` deliberately still samples
that legacy thumbnail: Quartz can downsample the original JPEG differently
even when full-resolution pixels are identical. SceneKit samplers and
material slots are unchanged. The source photo's own authored size is
preserved when it already fits; the art cooker owns output-size policy.

## Textures

[Textures](textures) owns the runtime images. The [source sheets](art/building-sheets)
and measurements stay out of app bundles. The [Harbor workflow](../../games/harbor-district/FACADE_WORKFLOW.md)
describes the packing and checks.

The studio and Harbor District read the same flat `plugins/buildings/textures/`
directory in the checkout and bundle. [LCBuildingTextureDirectory](src/LCArchitecture.m)
resolves it once. [catalog.json](textures/catalog.json) records each packed
image once, including street trades, hit regions and measured upper openings.
[Source measurements](art/building-sheets/photo-records.json) stay with the
sheets. The `facades` list groups fitted grids and complete fronts, and
`storefronts` groups shop, shutter and service bays. A photo’s measured
marquee sets the board edges, print and depth in both the studio and Harbor.
The packer samples paint from the perimeter of that crop before adding
the recorded lettering to blank panels. Each photo selects
smooth, weathered or ribbed metal for the sides. The standalone editor
supports custom doors and uses the photograph for all marquee artwork.
The app accepts a complete override directory
with `--textures`. [Flight packaging](../../tools/bundle-resources.sh) selects
only the four flight tiles for `terrain/buildings`.

Run `games/harbor-district/tests/check.sh geometry assets` for the surveyed
plans and photos, `make check-footprints` for flight terrain and
`make check-building-specs` for the standalone catalogue. The viewer's
`make check` runs the same [catalogue and studio checks](tests/Specifications.m).

### A stone base is a wall section, not another floor box

A change of finish alone does **not** imply that one stone is fixed over the
other visible finish. Choose a section to suit the facade. The original upper
wall and openings define the reference plane. In
[`district-art.json`](textures/district-art.json), `groundSectionsMetres`
opts specific **ground-floor sash photographs** into a profile:

| Profile | Wall face in front of reference | Course face in front of reference | Course height |
| --- | ---: | ---: | ---: |
| Dressed stone (limestone, alabaster, ivory) | 120 mm | 180 mm | 160 mm |
| Thin stone slab (granite) | 35 mm | 35 mm | none |
| Unlisted / flush | 0 | 0 | none |

These are Harbor's design dimensions, not measurements of the reference
buildings. [Historic England’s listing for 1 Leg Square](https://historicengland.org.uk/listing/the-list/list-entry/1058416)
records a projecting ground storey with set-back upper storeys. The [NYC
Landmarks Preservation Commission’s Haffen Building report](https://www.nyc.gov/html/records/pdf/govpub/5552haffen_building.pdf)
documents a limestone base over a granite plinth: an articulated lower
facade is not just a color change. For scale, the [Franken-Schotter
environmental declaration](https://www.naturalstoneinstitute.org/default/assets/file/sustainability/epd-jura-limestone-facade-panels-and-wall-cladding.pdf)
covers limestone cladding panels 20–40 mm thick. Slab thickness is not
necessarily the projection of a complete wall assembly.

[`LCStreetSection.m`](src/LCStreetSection.m) resolves the face, narrow belt
course and their miters once per wall operation. A free end returns to the
surveyed plane. The renderer and city collision consume the same section;
there is no second storey box, scaled window grid or runtime decal. New
surfaces sample a measured opaque `masonryPx` swatch of that wall’s existing
photograph. Storey datums and pane measurements do not move. A surveyed door
keeps its threshold and the wall beneath it on the **original plane**, including
on hills. A close-view jamb terminates at the original door leaf; it does not
push the step forward.

The section only applies to exposed multi-storey sash walls; authentic shops,
recesses, garages, industrial shells, detached houses and party/blind walls
keep their existing assemblies. The test in [GroundCourseTests.m](../../games/harbor-district/tests/GroundCourseTests.m)
checks the Skyline East corner at all three LODs, glass and door positions,
the actual physical cap and every affected doorway in the cooked district.

### Storefront photo relief

`textures/storefront-relief.json` is a render-time companion to the packed
photo catalogue; replacing a photo requires rechecking its profile, not
recooking a city map. Every bay has a profile keyed by its photo name.
The versioned document identifies the coordinate system and units explicitly.
The Blue Plate profile (excerpt from the full required 84-photo catalogue):

```json
{
  "version": 1,
  "coordinates": "photo-uv-bottom-left",
  "depthUnit": "metres",
  "profiles": {
    "blueplate": [
      {"uv": [0.039062, 0.199219, 0.320312, 0.6875], "depth": 0.12},
      {"uv": [0.330078, 0.199219, 0.560547, 0.6875], "depth": 0.12},
      {"uv": [0.570312, 0.199219, 0.791016, 0.6875], "depth": 0.12},
      {"uv": [0.826172, 0.019531, 0.955078, 0.699219], "depth": 0.17},
      {"uv": [0.027344, 0.164062, 0.810547, 0.195312], "depth": -0.075}
    ]
  }
}
```

Open the packed photograph and mark each real, rectangular feature in pixel
coordinates `[left, top, right, bottom]` from the top left. Divide horizontal
coordinates by image width; convert vertical coordinates with
`vMin = 1 - bottom/height` and `vMax = 1 - top/height`. Store the resulting
`[uMin, vMin, uMax, vMax]` from the bottom left of the uncropped photograph.
Positive depth in metres recesses the region; negative depth raises a real
shelf or trim. Use absolute depths of 0.03–0.25 m. Leave measured mullions and
jambs between disjoint regions strictly inside the photo. The existing
marquee owns physical signs; do not extrude printed lettering independently.
Each region inherits the bay photo and material for its face and all returns.

The native catalogue validates the version, units, finite numeric values,
bounds, non-overlap, and exactly one nonempty profile per packed photo before
copying them into typed immutable buffers. A malformed present document is an
error, not a partially applied configuration. Omit the entire sidecar only
for an explicitly flat standalone reference texture override; the packaged
city assets must include it. Its coordinates are independent of survey-map
positions and the renderer retains the same photographed material at every
distance.

Close detail subtracts each region from the wall plate, builds the
textured depth faces, and adds contact shade at the returns. Raised
regions participate in the wall's ambient contact footprint. Mid
detail keeps the complete original photo and physical marquee; skyline
keeps the photo plate without local relief or marquee. This doesn't
move surveyed doorway/portal collision, alter corner ownership, or
create a traversable entrance where there is only a photographed door.
Broken storefront glass continues to use the established damage mesh.

The Blue Plate profile separates the three blind/glass sections and
door leaf and raises the continuous sill, leaving the photo's mullions
and jambs in the original wall plane. Run
`python3 plugins/city/tests/check-storefront-relief.py` for catalogue
coverage and region validation, or run the Harbor `geometry` checks
for UV/area preservation and the native Blue Plate LOD regression.


### Hotel and unbranded entry photographs

An authored hotel is a lodging lease, not a financial business. The district cook chooses one of four real lodging photographs for the final lot, preferring the identity with the most separation from earlier hotels within 120 metres. The seed breaks ties; street fronts and their corner returns share the same packed lease. Maps without the newer per-lot key use the same lodging pool. The legacy bank shot keeps its material index but can only represent a bank. A real, unlettered entrance takes its place when an old generic entrance previously selected the bank.

The four CC0 photographs are the Raspail exterior (Dinkum), Kastanienhof exterior (Singlespeedfahrer), the Plaza Hotel Oak Room vestibule doorway (Thomson200) and a hotel reception entrance (Alex Borland). Scouser's dark-green mullioned shopfront supplies the unlettered alternative. The door, glass and any real projecting sign are measured separately. No reassigned shop logo or generated wall is used. Original URLs, license, author, pixel crop and original / packed hashes are in `art/building-sheets/photo-records.json`. To verify from original files, run `python3 plugins/city/tools/textures/rebuild-street-surveys.py ORIGINALS...`. Only the five compressed runtime crops (244,428 bytes total) ship.

### Restoring the large facade authoring sheets

The renderer reads cooked files in `textures/`. The twelve PNG sheets larger than 512 pixels are authoring inputs only (22,634,263 bytes total). Six smaller measured photo inputs remain in `art/building-sheets/`. Normal checkouts, normal game builds and clean CI do not fetch or require private material.

For a **full recook** or source-pixel QA, download the individual originals from the private CorePunch working-materials shelf: **Reusable texture sets → ts_urban_facades → Authoring sheets — facade cooker inputs**. Keep the original filenames in a single directory. Do not copy the files into other game folders or upload originals to Git. From the repository root:

```sh
python3 plugins/city/tools/textures/facade_masters.py --verify /path/to/download
python3 plugins/city/tools/textures/facade_masters.py --restore /path/to/download
python3 plugins/city/tests/check-facade-catalog.py --assets-only --require-master-sheets
python3 plugins/city/tests/check-architecture.py
```

The offline tool verifies every source against its full SHA-256 and exact length *before* copying any missing file. The restored names are ignored by Git. It never authenticates, contacts Drive or replaces a modified sheet. The original cooker keeps its paths; use a scratch copy of the complete cooked-texture directory as its output when comparing results. Its existing marquee fonts are required for an art recook on macOS.

`masters.lock.json` pins the exact encoded JPEGs, calibrated material records and the authoritative source survey rows per sheet (125 products including the window atlas). Clean checks compare the shipping results to these receipts and still check geometry, materials and the small tracked source photos. With restored inputs, the original pixel/lettering comparisons run too. When intentionally changing an archived group, verify it with the original inputs and review the visual result before updating that group's receipt. The source availability check runs before the cooker touches any output.
A sanitized, byte-exact replay of one compact runtime facade is recorded in [restore-verification.md](art/restore-verification.md).
