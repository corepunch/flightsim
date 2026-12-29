# Streamed Smena on Metal and SceneKit

This macOS experiment measures the city exterior for
[issue #263](https://github.com/corepunch/flightsim/issues/263#issuecomment-8184477616).
The game still uses SceneKit. Both paths show the daytime city, railway and
garages. The measurement excludes actors, traffic, interiors, HUD, gameplay,
changes in simulation time and presentation to a display.

* The [game control](../CityGameReference.m) loads the survey, creates
  `HCityPresentation` and renders with `SCNRenderer`.
* The [native executable](RCDirect.m) links Foundation and Metal. It opens
  the two game plans and a local material and model library. Its link step
  checks for a SceneKit dependency. There is no SceneKit scene graph or
  `HSurvey` in this process. The footprint difference includes both changes.
* The optional `hybrid` target retains the earlier SceneKit loader and CPU
  scene graph with Metal draws. It is separate from the measured pair.

## Run

Run from the repository root on a Mac with Metal, the Harbor assets, Xcode
command-line tools, Python 3 and Pillow. Build the map assets if needed.

```sh
make terrain-assets GAME=harbor-district
make -j3 -f plugins/city/tests/route/Makefile inspect
make -j3 -f plugins/city/tests/route/Makefile inventory
make -j3 -f plugins/city/tests/route/Makefile residency
make -j3 -f plugins/city/tests/route/Makefile textures
make -j3 -f plugins/city/tests/route/Makefile compare
```

The first run builds `build/CityRoute/Pack`. The two plan files and the
exporter are build dependencies. After changing other source art or the
lighting profile, rebuild with
`make -W build/CityRoute/cook -f plugins/city/tests/route/Makefile pack`.
Keep the generated library, captures and logs local. The on-disk records
use the host's little-endian layout. They are scoped to this review.

[inspect_pack.py](inspect_pack.py) checks the grid, model and material
references, file ranges, indices and procedural records. It writes
`build/CityRoute/pack-stats.json`. [compare.py](compare.py) writes the
captures, `contact-sheet.png`, per-view errors, raw run data, summary,
inventory and residency JSON to `build/CityRoute/TextureRun`. The strict
comparison returns a failure after saving diagnostic timings if any RGB
channel in any pixel differs by more than 8/255. Use the `views` target to
run only the image check.

The `textures` target runs a separate readback pass. It records SHA-256
of the full BGRA output, bound and resident texture IDs, base mip levels,
Metal allocations and upload counters at frame 0 and frames 1–120.
[texture_report.py](texture_report.py) checks the pack layout and writes
`textures.csv` and `texture-report.json`. The CSV includes the original pack
dimensions and the dimensions actually loaded at the first view. Size in
the pack includes all stored mips. Metal's allocation also includes alignment.
The file `Pack/texture-sources.json` supplies names and roles only to the
report and is excluded from runtime costs.

Use `texture_run=/path/to/run` to save a reference. On a subsequent
`textures` run pass `baseline=/path/to/run` with a separate output directory.
Any differing frame fails the check. The timed runs do no image readback.

## How geometry reaches Metal

1. [RCCookWorld](RCCookWorld.m) visits all 400 cells independently of the
   route. It measures conservative bounds across all three building LODs,
   collects material slots and checks coverage of the union of each mesh's
   index groups. The generated houses, ground and road triangles are discarded.
   The SceneKit authoring pass exports reusable models, placements, daylight
   parameters, material programs and texture mip levels.
2. [RCPlanGeometry](RCPlanGeometry.m) opens the original `buildings.plan`
   and `terrain.plan`. The same [building generator](../../../buildings/src/LCBuildingGenerator.m)
   and [terrain generator](../../src/TerrainPlan.m) serve both paths. Terrain
   supplies mural height queries. Garage openings use the surveyed gates.
   The 525 m profile selects terrain and detail rings. Every 4 m of movement
   or on a cell change, the renderer updates LOD using the game's distance
   and hysteresis rule. Camera and sun culling precede generation.
3. At most three jobs build missing visible items concurrently. Each job
   packs the generator's transient attributes into the final shared Metal
   allocation. [RCVertex](RCVertex.m) uses three unsigned 16-bit local
   coordinates, three signed normal bytes and one scalar byte. Sibling
   parts use one grid to preserve shared edges. Two 16-bit UVs bring the
   smallest row to 14 bytes. Wide repeats, colors and encoded shader data
   can require wider rows. Indices use 16 bits when the range permits.
   Existing models use a direct read into a heap allocation. Instances
   reference the same model. Buffers retire when no pass needs them.
4. [RCMetalMaterials](RCMetalMaterials.m) resolves maps on the first color
   or cutout draw. Opaque shadow casters only need winding and depth state.
   [RCShader](RCShader.m) composes the city modifiers with [City.metal](City.metal).
   A 1536 × 1536 directional shadow map tracks the camera and is drawn every
   frame, including foliage cutouts. Color output uses BGRA8 sRGB.

### Texture residency

The exporter uses the original sRGB mip chain starting at 256 × 256 for
each of the eight street art pages. The game's 512 × 512 sources and UV
charts are unchanged. The fixed noon pack shares a single zero RG8 window
mask. The live game keeps its individual masks for changing light. On
Apple GPUs the cooker can use RG8 sRGB for an RGBA8 sRGB map when every
mip has zero blue and opaque alpha. This removes two channels from
`landCover` without changing the sampler result.

At load time the renderer bounds metres per texel across each part's
packed triangles. It combines the UV derivatives with instance stretch
and a conservative projection bound at the nearest point of the draw box.
The most demanding visible instance wins. Only independent diffuse maps
with implicit sampling, exact mip dimension halving and supported UV
transforms qualify. Degenerate UVs, cutouts, shared maps and unrecognized
geometry modifiers keep their full chains. One level of filtering slack
protects transitions. Zooming in promotes immediately. Coarser requests
and unused maps get a three-frame grace period. Small pipeline and uniform
objects survive a texture eviction.

### Vertex accounting

The original SceneKit adapter shares one vertex source among opaque shell,
street art and overpaint. Exporting each draw as a separate model copied
that source. The earlier 624,082 unused rows counted the copies after
packing. A source audit of 1,510 plans at three LODs found 628,887 unused
rows when each layer was considered separately. Across all groups only
87 of 5,466,936 original rows were unused. All 87 came from 29 roof outlines
with a point skipped by triangulation, at each of the three LODs.

[LCMeshBatch](../../../buildings/src/LCMesh.m) marks the union of referenced
indices before merging identical rows. This preserves the surveyed contour
for the other consumers. The Metal renderer shares the shell across material
ranges and suppresses decal shadows per range. The full export checks every
generated mesh for unused rows. The `compact-mesh` target also covers shared
indices, duplicate rows, missing references and repeat compaction.

## Measurements on Apple M1

The camera uses a 57° vertical field of view, 0.1–900 m clip planes and clear
noon. The targets are 1280 × 768 with Depth32Float and one sample per pixel.
The camera turns 360°, travels 120 m and returns. Each side reported 137
terrain cells and 25 detail cells at frames 0, 70 and 120, exchanging 13
terrain cells each way. Native counts represent demand before culling.

Five fresh process pairs alternated launch order. Each process warmed up
for 12 frames and measured 120 frames without readback. The table shows
medians across runs. Frame time includes updates, waiting for geometry,
encoding and a synchronous GPU wait. CPU time runs through commit.
GPU time uses command buffer timestamps. First-frame time starts before
device creation. File and shader caches were warm. The one-time offline
export and a cold shader compilation are outside these numbers.

| Measurement | SceneKit | Direct Metal |
| --- | ---: | ---: |
| First frame, ms | 2,214 | 214 |
| Footprint after first frame, MB | 317.1 | 101.5 |
| Footprint after warmup, MB | 324.7 | 111.9 |
| Footprint on return, MB | 369.7 | 124.5 |
| Peak sampled footprint, MB | 382.0 | 127.5 |
| Metal allocations after first frame, MB | 120.6 | 69.4 |
| Metal allocations on return, MB | 153.1 | 72.5 |
| Submission, ms | 6.03 | 1.74 |
| CPU through commit, ms | 7.58 | 3.65 |
| GPU, ms | 2.95 | 3.04 |
| Frame, ms | 10.99 | 7.23 |
| Frame p95, ms | 36.96 | 20.55 |

The slowest native frame in any run took 40.0 ms. Generation can still stall
a frame. A separate three-lap run measured 368.6, 368.8 and 368.6 MB on
return for SceneKit and 124.3, 124.6 and 125.1 MB for Metal.

MB is decimal. Mach physical footprint is sampled after completed frames
and autorelease pool drains. The peak covers those samples. Metal allocations
can overlap footprint on unified memory. Do not add them. A separate
first-frame inventory measured 10.26 MB of vertices and 1.93 MB of indices
inside 12.58 MB of heaps, 38.19 MB of textures and 17.56 MB of color, depth
and shadow targets. Live malloc allocations were 117.84 MB in the control
and 10.88 MB in the native process.

### Texture changes against the previous Metal renderer

A separate five-pair run alternated the previous native renderer at
`b49fc35b` with this version. All 121 BGRA frame hashes matched the
rebuilt control. The original renderer also produced a second hash on
frame 0 in an earlier run. Frames 1–120 agreed in every control. The six
saved RGB views matched the previous Metal captures pixel for pixel.
This route does not establish full-resolution equivalence for closer views
of the smaller graffiti pages.

| Measurement | Previous Metal | Current Metal |
| --- | ---: | ---: |
| Packed texture payload, MB | 65.46 | 52.41 |
| First-view textures resident / bound | 257 / 245 | 205 / 205 |
| First-view texture payload, MB | 56.90 | 33.97 |
| First-view texture allocation, MB | 62.73 | 38.19 |
| Mean texture allocation, MB | 65.90 | 37.77 |
| Peak texture allocation, MB | 70.96 | 42.90 |
| Texture allocation on return, MB | 62.73 | 39.11 |
| First frame, ms | 221.51 | 229.44 |
| First-view process footprint, MB | 126.44 | 101.75 |
| Peak sampled footprint, MB | 156.34 | 127.68 |
| Footprint on return, MB | 148.46 | 124.72 |
| CPU through commit, ms | 3.90 | 3.74 |
| GPU, ms | 3.01 | 2.91 |
| Frame, ms | 7.51 | 7.17 |
| Frame p95, ms | 20.66 | 20.21 |

Timing ranges overlap. The lower residency increases uploads after frame 0
from an estimated 10.05 MB to a measured 70.66 MB over 120 frames.
The largest single step copied 3.65 MB. The audit found no duplicate full
texture chains in either pack. Two faces of the street reflection cube
share 349,524 bytes of identical content. The GPU needs six faces to
sample the cube. Other repeated mip blocks total 432 bytes.

The on-disk review library contains 611 models (10.70 MB with headers),
a 1.07 MB spatial index, 52.41 MB of texture data and 0.48 MB of material
and palette tables. The two game plans add 0.32 MB for housing and 2.67 MB
for terrain. Together these files total 67.64 MB. The intermediate export
that stored generated geometry for all LODs used 182.62 MB for models alone.
The remaining placed model payload per 100 m cell has a median of 118 kB
and a p95 of 271 kB, counting shared models once per referencing cell.
This excludes generated geometry, global items and textures.

### Image comparison with the game

Frames 0, 10, 20, 30, 70 and 100 were captured in separate processes.
The sheet shows SceneKit, Metal and three times the absolute RGB difference.
Mean absolute error was 0.323/255. In 0.900% of pixels at least one channel
differed by more than 8/255. The maximum difference was 181/255.
Shadow edges and fine facade details differ. Mean 8-bit luma differed by
at most 0.50 per view. The strict gate failed, so the timings are diagnostic.
