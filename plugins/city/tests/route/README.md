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
inventory and residency JSON to `build/CityRoute/DirectRun`. The strict
comparison returns a failure after saving diagnostic timings if any RGB
channel in any pixel differs by more than 8/255. Use the `views` target to
run only the image check.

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
4. [RCMetalMaterials](RCMetalMaterials.m) uploads mip levels on demand.
   Materials outside the working set retire on cell changes.
   [RCShader](RCShader.m) composes the city modifiers with [City.metal](City.metal).
   A 1536 × 1536 directional shadow map tracks the camera and is drawn every
   frame, including foliage cutouts. Color output uses BGRA8 sRGB.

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
| First frame, ms | 2,280 | 223 |
| Footprint after first frame, MB | 317.5 | 126.0 |
| Footprint after warmup, MB | 325.0 | 136.4 |
| Footprint on return, MB | 370.0 | 148.2 |
| Peak sampled footprint, MB | 382.6 | 156.1 |
| Metal allocations after first frame, MB | 120.6 | 93.9 |
| Metal allocations on return, MB | 153.1 | 96.0 |
| Submission, ms | 6.17 | 1.97 |
| CPU through commit, ms | 7.68 | 3.86 |
| GPU, ms | 2.98 | 3.10 |
| Frame, ms | 11.36 | 7.64 |
| Frame p95, ms | 34.75 | 20.92 |

The slowest native frame in any run took 91.3 ms. Generation can still stall
a frame. A separate three-lap run measured 370.7, 371.3 and 371.1 MB on
return for SceneKit and 148.5, 149.2 and 149.3 MB for Metal.

MB is decimal. Mach physical footprint is sampled after completed frames
and autorelease pool drains. The peak covers those samples. Metal allocations
can overlap footprint on unified memory. Do not add them. A separate
first-frame inventory measured 10.26 MB of vertices and 1.93 MB of indices
inside 12.58 MB of heaps, 62.73 MB of textures and 17.56 MB of color, depth
and shadow targets. Live malloc allocations were 117.76 MB in the control
and 11.07 MB in the native process. The native texture working set rose
to 70.96 MB during the turn and returned to 62.73 MB.

The on-disk review library contains 611 models (10.70 MB with headers),
a 1.07 MB spatial index, 65.46 MB of texture data and 0.49 MB of material
and palette tables. The two game plans add 0.32 MB for housing and 2.67 MB
for terrain. Together these files total 80.70 MB. The intermediate export
that stored generated geometry for all LODs used 182.62 MB for models alone.
The remaining placed model payload per 100 m cell has a median of 118 kB
and a p95 of 271 kB, counting shared models once per referencing cell.
This excludes generated geometry, global items and textures.

Frames 0, 10, 20, 30, 70 and 100 were captured in separate processes.
The sheet shows SceneKit, Metal and three times the absolute RGB difference.
Mean absolute error was 0.323/255. In 0.900% of pixels at least one channel
differed by more than 8/255. The maximum difference was 181/255.
Shadow edges and fine facade details differ. Mean 8-bit luma differed by
at most 0.50 per view. The strict gate failed, so the timings are diagnostic.
