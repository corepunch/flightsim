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
make -j3 -f plugins/city/tests/route/Makefile inspect vertex-tests
make -j3 -f plugins/city/tests/route/Makefile memory
make -j3 -f plugins/city/tests/route/Makefile queue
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
inventory and residency JSON to `build/CityRoute/MemoryRun`. The strict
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

## Building shadows on Apple GPUs

Run the two Metal variants on the same daylight route. The environment
switch limits casters to buildings in both runs. Leave it unset for the
usual city, including other casters. Capture separately from timing.

```sh
make -j3 -f plugins/city/tests/route/Makefile building-shadows
for mode in map volume; do
    out=build/CityRoute/ShadowReview/$mode
    mkdir -p "$out"
    for pass in capture memory; do
        CITY_BUILDING_SHADOWS=$mode build/CityRoute/native \
            games/harbor-district/data/maps/smena "$out" --$pass > "$out/$pass.txt"
    done
done
```

`map` draws the regular building meshes into the 1536² sun map. `volume`
extrudes the surveyed footprint and indexed balcony slabs towards a shared
point at infinity. Depth-fail stencil selects between two lighting results
in tile memory. Both use the same light bounds. The simplified walls cover
window recesses and omit trim. Transparent surfaces share the opaque
receiver's stencil. This measures the combined geometry and technique change.

Use `gpu_ms` from the 120 positive frame numbers in the memory log. It
includes visibility. Compare the process high-water mark, live malloc and
Metal allocations separately. The `shadow` field counts map allocation or
resident volume payload plus any backed auxiliary targets. For volumes,
`shadow_draws` counts caster submissions before one full-screen resolve,
and `balcony_slabs` counts submitted slabs. The six BGRA captures use
the same poses and dimensions as the standard route.

The [silhouette builder](RCShadow.m) follows the mesh and light interaction
split in [Doom 3](https://github.com/id-Software/DOOM-3/blob/master/neo/renderer/tr_turboshadow.cpp).
Position-only edges know both incident faces. An interaction compares their
facing in model space, emits just the silhouette sides and appends the lit
cap in a separate index range. For a directional sun the far cap collapses
to one homogeneous point. Depth clamp and both index ranges keep the
depth-fail count valid when the camera enters the volume. The pack fixes
one sun direction. Rebuild the interactions when changing the light.

Run `make -f plugins/city/tests/route/Makefile shadow-tests` without a GPU
to check opposing edges on the emitted volumes, including an open sheet,
a roof with a T-junction and all surveyed Smena building plans.

### Parked cars

The optional street fixture uses the same four Harbor panel sedans, contact
shade and building volumes on both sides. Only the body volumes change. The
closed 24-vertex, 44-triangle proxy follows the hood, cabin and trunk. Wheels
and open doors are outside this stationary test. At load time each pose and
sun direction produce a closed cap and silhouette fan. The test verifies
opposing edge pairs on the body and the resulting shadow before upload.
One immutable indexed buffer covers all four parked cars in this block.

```sh
make -j3 -f plugins/city/tests/route/Makefile build/CityRoute/cook build/CityRoute/native
out=build/CityRoute/ShadowReview/Cars
map=games/harbor-district/data/maps/smena
for view in 1639 1718; do
    hour=16.65
    if [ "$view" = 1718 ]; then hour=17.3; fi
    dir=$out/pack-$view
    CITY_PARKED_CARS=$view HARBOR_FIXED_HOUR=$hour HARBOR_FIXED_WEATHER=clear \
        CITY_VIEW_METRES=525 build/CityRoute/cook "$map" "$dir"
    zsh plugins/city/tests/route/build-library.sh "$dir/CityLibrary.metal" "$dir/Volumes.metallib" -DRC_VOLUMES=1
    for mode in pairs off on; do
        CITY_ROUTE_PACK=$dir CITY_BUILDING_SHADOWS=volume build/CityRoute/native \
            "$map" "$out/frames-$view" --cars "$view" "$mode" > "$out/$view-$mode.txt"
    done
done
```

`pairs` writes view index, frame index, caster state and full GPU milliseconds.
Each view gets 12 warmup frames and 16 blocks of eight timed frames in
off/on/on/off then on/off/off/on order. Two extra frames produce BGRA files
with even numbers for off and odd for on. The 16:39 order is street, crossing,
avenue, facade, car and overhead. At 17:18 it is street, facade, avenue and
overhead. Use the separate `off` and `on` runs for memory. Both exclude
readback, and only `on` allocates the extra geometry.

### Street furniture

Use the parked-car recipe with `out=build/CityRoute/ShadowReview/Props`
and replace `--cars` with `--props`. Both sides now include the sedan,
building and balcony shadows. Three additional 16:39 views follow the
original six and show sunlit lamps in the next block. Standard error lists
casters, lamps, instanced draws, submitted triangles and resident bytes per
view. The measured toggle controls sun shadows for individually placed
street models, including lamps, planters, bins and bike racks. Foliage and
procedurally merged furniture are outside this test. The lamps do not
illuminate the scene.

The cook tags the source roles. Color, map and stencil passes select the same
prop mesh by camera depth, including at the 22 m lamp detail transition.
The silhouette builder welds coincident positions across shading seams.
Open boundaries of lit triangles also emit sides. Identical meshes with
the same linear transform reuse a single sun interaction across translations.
Offscreen casters survive if their shadows can reach the view. The lowest
visible receiver bounds the sweep for culling and the per-interaction
scissor rectangle. The stencil geometry still reaches infinity. Unused
interactions retire when their last instance leaves the view.

Run `--props 1639 lamps` with the afternoon volume pack for six pairs
including the curved arm, lens, pavement and both sides of the detail
transition. Even files omit only lamp casters. Odd files include them.
The lamp remains a receiver in both images.

Use `--props 1639 views` to capture matching close-ups of surveyed objects.
Pass up to 32 cameras on stdin, each with six whitespace-separated metres
in eye XYZ, target XYZ order. The output is one numbered BGRA file per
camera with parked cars and prop shadows enabled. Keep readback separate
from the timed crossing. For the two dumpsters, street bin, household
bin and pier bin in Smena, run the following once per crossing pack.

```sh
CITY_BUILDING_SHADOWS=volume CITY_ROUTE_PACK="$dir" "$b/native" "$map" "$out/views" --props 1639 views <<'VIEWS'
-82.52 1.53 192.88 -81.2 0.62 190.93
-100.28 1.48 61.88 -98.966 0.62 59.93
-147.58 1.15 127.82 -147 0.65 126.628
-516.14 1.07 146.35 -515.417 0.51 145.159
875.99 1.07 212.82 876.6 0.38 212
VIEWS
```

### Walking character

The optional fixture requires the pinned owner-local Harbor character pack.
Keep its cooked files and captures local. From the repository root, build
`build/CityRoute/cook` and `build/CityRoute/native` as for parked cars.

```sh
out=build/CityRoute/ShadowReview/Walk
dir=$out/pack
map=games/harbor-district/data/maps/smena
CITY_WALKER=1 CITY_PARKED_CARS=1639 HARBOR_FIXED_HOUR=16.65 HARBOR_FIXED_WEATHER=clear \
    CITY_VIEW_METRES=525 build/CityRoute/cook "$map" "$dir"
zsh plugins/city/tests/route/build-library.sh "$dir/CityLibrary.metal" "$dir/Volumes.metallib" -DRC_VOLUMES=1
for mode in pairs off on capture; do
    CITY_ROUTE_PACK=$dir CITY_BUILDING_SHADOWS=volume build/CityRoute/native \
        "$map" "$out/frames" --walk "$mode" > "$out/$mode.txt"
done
```

The pedestrian walks four authored cycles in 148 frames at 30 fps. The
tracking camera changes at frame 74. Both sides include the visible skin
and all street shadows. The same joint matrices drive CPU skinning and
the [closed proxy](RCWalkerProxy.m). Its adjacency is fixed. Each pose
updates the silhouette and caps in one bounded buffer, reused only after
the previous command completes. Count the pedestrian with depth-fail
stencil against opaque streets first. Where the visible skin wins depth,
clear that count to avoid self-shadowing from the proxy. The other
volumes then shade the skin and street together.

`pairs` writes pose, repetition, caster state, total GPU ms including
visibility, CPU ms building the shadow, submitted triangles and buffer
capacity in bytes. Use the median of the 148 paired differences between
the eight on and eight off samples per pose. `off` and `on` are separate
memory runs without readback. `capture` checks closure at every pose and
saves BGRA pairs (even off, odd on). `samples` checks four frames only.

### Crowd shadows

Use the walking recipe with `out=build/CityRoute/ShadowReview/Crowd` and
`CITY_WALKER=crowd`. Cook once. Replace the native loop with these runs.

```sh
for n in 1 12 24; do
    for mode in pairs off on; do
        CITY_ROUTE_PACK=$dir CITY_BUILDING_SHADOWS=volume build/CityRoute/native \
            "$map" "$out/frames" --crowd "$n" "$mode" > "$out/$n-$mode.txt"
    done
done
CITY_ROUTE_PACK=$dir CITY_BUILDING_SHADOWS=volume build/CityRoute/native \
    "$map" "$out/frames" --crowd 24 capture
```

Each count uses the same two fixed cameras and the first N actors on
the same crossing. The pack holds eight appearances and two walking clips.
Opposing groups have individual speeds and starting phases. Playback
uses the distance travelled and the clip's authored stride. Repeated
appearances share skin inputs, index buffers and materials. Each actor
needs its own posed vertex stream.

All pedestrian silhouettes and caps use one indexed depth-fail draw.
The proxy topology is reused per rig and the batch keeps its scratch
capacity across frames. Opaque pedestrians clear the group's stencil
count. They receive shadows from the environment, with self-shadowing
and shadows between pedestrians excluded from this measurement.

### All shadows at the crossing

Use the pinned local crowd pack and park the four sedans on the same
street as the 24 pedestrians. Both modes replay 148 poses at 30 Hz along
one continuous camera path. They share the building LODs, the swept
visibility test for street furniture, the prop meshes and the visible
vehicle and character meshes. The map uses the original building, sedan
and posed skin geometry for depth. Volumes use the simplified casters
described above, including the pedestrian stencil exclusion. This measures
the two complete implementations with their respective image tradeoffs.

```sh
set -e
r=plugins/city/tests/route
b=build/CityRoute
out=$b/ShadowReview/Combined
dir=$out/pack
map=games/harbor-district/data/maps/smena
mkdir -p "$out/logs"
make -j3 -f "$r/Makefile" "$b/cook" "$b/native" shadow-tests vertex-tests
CITY_WALKER=crowd CITY_PARKED_CARS=crossing HARBOR_FIXED_HOUR=16.65 \
    HARBOR_FIXED_WEATHER=clear CITY_VIEW_METRES=525 "$b/cook" "$map" "$dir"
zsh "$r/build-library.sh" "$dir/CityLibrary.metal" "$dir/City.metallib"
zsh "$r/build-library.sh" "$dir/CityLibrary.metal" "$dir/Volumes.metallib" -DRC_VOLUMES=1
run_city_shadow_comparison() {
    pass=$1
    shift
    for run in "$@"; do
        mode=${run%?}
        CITY_ROUTE_PACK=$dir CITY_BUILDING_SHADOWS=$mode "$b/native" \
            "$map" "$out/$mode" --all-shadows "$pass" \
            > "$out/logs/$run-$pass.txt" 2> "$out/logs/$run-$pass.log"
    done
}
run_city_shadow_comparison memory map1 volume1 volume2 map2
run_city_shadow_comparison timing map1 volume1 volume2 map2 volume3 map3 map4 volume4
run_city_shadow_comparison samples map1 volume1
```

Each timing process warms up for 12 frames,
then writes the pose and GPU milliseconds including visibility. Pool the
592 measured frames per mode for median and p95. Compare peak Metal
allocations, process high-water mark and live malloc separately across
the two cold memory runs. Check matching color draws, triangles, balcony
slabs, props and lamps at each pose. The camera and light bounds must
contain all four cars and all walkers. The `samples` pass saves four views.
For playback, pipe `--all-shadows stream` to a video encoder accepting
1280 × 768 BGRA frames at 30 Hz. Neither readback path is used for timing
or memory measurements. Keep the pack, measurements and captures local.

#### Pedestrian geometry and GPU cost

`CITY_WALKER_PROXY=full` (default) uses seven closed hexagonal tubes,
186 vertices and 344 triangles per pedestrian. `CITY_WALKER_PROXY=simple`
uses triangular sections and fewer rings, 63 vertices and 98 triangles.
Both follow the same joints and keep separate moving feet. The visible
skin, camera and environment are unchanged.

With the crossing pack above, run `--all-shadows pairs` in volume mode.
It alternates full (0) and simple (1) with all shadows enabled. The rows
follow the walking pair format. Each pose has eight samples per version.
Compare the two medians within each pose, then take the median difference.
The pair retains one shared buffer sized for the larger topology. Measure
capacity and Metal allocations separately with `--all-shadows memory` in
a fresh process per proxy.

To compare two asset revisions, cook the same crossing into two directories.
Set `CITY_ROUTE_PACK` to the control, `CITY_COMPARE_PACK` to the candidate,
and use `--all-shadows compare`. It alternates packs in the same pair format
with a fixed pedestrian proxy. Use separate memory runs because the paired
timing process retains both scenes.

`--all-shadows breakdown` writes pose, omission mask, total GPU ms and
the visibility time already included in that total. The renderer prepares
the same geometry for each trial, then skips selected GPU submissions.
Subtract each variant from the full frame within a pose. These differences
include pipeline overlap, so their sum need not equal the total.

| Mask | GPU work omitted |
| ---: | --- |
| 0 | None |
| 1 | Buildings and balconies |
| 2 | Parked cars |
| 4 | Lamps and other street furniture |
| 8 | Pedestrian shadows, retaining visible people |
| 15 | All caster draws |
| 31 | All caster draws and stencil resolve, volumes only |
| 32 | Restrict pedestrian volumes to a 1 × 1 scissor, volumes only |
| 64 | Lamps alone, volumes only |
| 128 | Street furniture other than lamps, volumes only |

Mask 32 keeps the triangles and can affect both tile binning and
rasterization. It estimates sensitivity to screen coverage. Only the
unmodified full render is suitable for visual review.

For individual street models, use `--all-shadows prop-cost` with volumes.
Each pose gets four balanced sweeps. Rows contain the pose, omitted model,
total GPU ms including visibility, caster instances, draws, volume triangles,
side triangles and resident volume bytes. Model −1 draws the full scene and
−2 omits all street props except lamps. Other values are the close mesh
indices in this pack's `world.bin`. Each includes both detail levels and all
orientations. The last five columns describe the omitted model and are zero
for the two controls. The visible geometry and receiver pass stay enabled.
Subtract each model's median from the full median within each pose, using
zero difference when the model has no casters. Report a route median for
each model and use the −2 control for the total.

## Visibility, walls and roads

The native renderer defaults to `CITY_OCCLUSION=stream`. Select `off` for
the original control or `buildings` for draw culling alone. Both culling
modes rasterize solid parts of nearby houses into a fresh reverse-Z buffer
each frame. An inflated world-space box preserves the depth slope across
a terrain or road cell. Other items use a padded screen rectangle at
their nearest possible depth. Near-plane intersections remain visible.
A zero sample count suppresses that object's color submissions. Eligible
rigid parts also use [range visibility](#bounded-model-visibility-and-depth-batching)
in the same depth pass.
Shadow selection stays independent of the camera occlusion test.
Texture demand still tracks hidden surfaces to preserve mip history.

The default `stream` mode also defers missing procedural meshes that
only the camera could need. Blockers and shadow casters are built first.
A surviving mesh is ready in the same frame. Already resident meshes
follow the original retirement rules. A displaced material in the street,
housing or balcony palettes disables deferral. Displacement on an independently
loaded model affects only that model's visibility test. In this mode the
submission time includes deferred generation.
Skipping a hidden instance can lower a shared map's base
resolution. The audit requires identical color output and submissions
between `buildings` and `stream` and lists the changed mip binding count.

```sh
rc=plugins/city/tests/route
out=build/CityRoute
map=games/harbor-district/data/maps/smena
make -j3 -f "$rc/Makefile" pack "$out/native"
export HARBOR_FIXED_HOUR=12 HARBOR_FIXED_WEATHER=clear CITY_VIEW_METRES=525
for mode in off buildings
do
  CITY_OCCLUSION=$mode "$out/native" "$map" "$out/$mode"
  CITY_OCCLUSION=$mode CITY_ROUTE_PIXELS=1 "$out/native" "$map" "$out/$mode" --textures
done
CITY_OCCLUSION=stream "$out/native" "$map" "$out/stream"
CITY_OCCLUSION=stream "$out/native" "$map" "$out/stream" --textures
python3 "$rc/visibility.py" "$out/off" "$out/buildings" --stream "$out/stream"
```

The first invocation times frames. GPU time includes both command buffers.
CPU submission includes any wait for the visibility result. The second
invocation writes up to 454 MiB of local BGRA diagnostics per mode.
[visibility.py](visibility.py) checks matching input geometry, shadow draws
and visible texture levels, reports every digest change, and applies the
existing 8/255 image tolerance. The separate texture regression check still
requires exact matches. Draw totals include the sky, shadows, building
depth and both types of visibility tests. The `submitted` field counts
actual color draws after splitting and merging visible ranges. `skipped`
counts fully rejected parts. For `stream`, draw
and triangle counters cover resident meshes only. Obtain the full count
of skipped work from the paired `off` and `buildings` audits.

### Camera turn profile

Run `"$out/native" "$map" "$out/Turn" --profile` with the fixed settings
above. `Turn/profile.json` contains launch and 120 moving frames.
`generation_ms` is elapsed time across both synchronous work batches.
`wait_ms` covers the wait for visibility and `upload_ms` covers texture
allocation, file reads and copies. CPU and GPU intervals can overlap.
Individual jobs give the cell, item, layer, LOD and four elapsed times
in microseconds. The layers are building (3), ground (4) and road
detail (5). For terrain the build interval includes tile decoding.
Parallel worker times must be reported separately from frame latency.

Use ordinary runs without flags for timings. The first 40 measured frames
rotate the camera through 360°. `turn_ms`, `turn_p95_ms`, `turn_max_ms`
and `turn_late` describe the median, 95th percentile, maximum and count
of frames above 1/60 s in this segment. Profile collection is opt-in.

### Optional material comparisons

Use a fresh output directory per material comparison. For example, run
`CITY_FACADE=modules FLIGHTSIM_ROAD_VARIANT=winter make -j3 -f "$rc/Makefile" rcout="$out/ModulesSnow" pack`
and point the same executable at it with
`CITY_ROUTE_PACK="$out/ModulesSnow/Pack"`. Options are baked into the pack.
`CITY_FACADE=photo` and `FLIGHTSIM_ROAD_VARIANT=baseline` are the controls.
`modules` replaces eligible upper wall backgrounds with tiled masonry and
adds close window sills. Window crops, shops, special elevations and the
skyline retain their original art. `summer` and `winter` reuse the asphalt
samples and lane masks. They change only the road finish.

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
   Generated meshes use a 16-bit index into a local color table when the
   resulting rows and table are smaller. The table keeps the exact encoded
   bytes, including extended shader values. It follows 16- or 20-byte rows.
   The `vertex-tests` target checks reconstruction and inline fallback.
   Existing models use a direct read into a heap allocation. Heaps start
   at 512 KiB. Instances reference the same model. Buffers retire when no
   pass needs them. [LCMeshBatch](../../../buildings/src/LCMesh.m) transfers
   consumed arrays to immutable views and retains an explicit snapshot API.
4. [RCShader](RCShader.m) compiles shared stages offline with the Xcode
   Metal toolchain. The native reader opens `City.metallib` and the 44,656-byte
   `materials.bin` table. Its 354 materials share 107 constant blocks,
   35 pipeline recipes and seven sampler states. `materials.plist` and
   `CityLibrary.metal` are offline diagnostics. Native uses the mesh header
   as the GPU vertex decoder and switches constant offsets per material.
   [RCMetalMaterials](RCMetalMaterials.m) resolves maps on the first color
   or cutout draw. A 1536 × 1536 Depth32Float shadow map tracks the camera
   every frame, including foliage cutouts. Color output uses BGRA8 sRGB.
   Apple tile GPUs discard memoryless main depth after the color pass.
   Other GPUs use private depth storage.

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

The renderer reads only requested mip tails from `textures.bin` with
positional reads. A single 128 KiB scratch window spans adjacent levels
and splits large images on complete rows of format blocks. Each synchronous
Metal upload consumes its bytes before the next refill. The scratch window
belongs to the renderer and is released at teardown.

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

### Queue lifetime, triangles and draw calls

Run `make -j3 -f plugins/city/tests/route/Makefile queue` for the default
streamed route. For the unculled control use
`python3 -B plugins/city/tests/route/queue_study.py --occlusion off` after
building that target. The separate `native-queue` binary changes the number
of triangles or slices per indexed draw. These controls are compiled out
of `native`. [The sweep](queue_study.py) starts a fresh process for each
case, verifies camera steps, resident vertex and index counts and actual
submissions, and saves each ledger plus `QueueRun/<mode>/queue.json`.

The measured charge is the dirty byte count for macOS
`Owned physical footprint (unmapped)` outside the graphics category.
Read it at step −4 after the renderer, targets and city have gone away.
It matched the largest sampled value and fell to zero at −5 on this M1.
Its lifetime ties it to the queue. The OS does not identify individual
driver allocations within it. Metal device allocations, heap and physical
footprint overlap on this machine.

With the `ed0d601b` renderer on the same Smena payloads, varying only the
color index counts reproduced the earlier 18.35 MB. Rows show mean work
per moving frame and the retained charge in decimal MB. Sky and shadow
work stay fixed. Thinning draws is only a diagnostic and changes the image.

| Color pass | Calls | Triangles | MB at −4 |
| --- | ---: | ---: | ---: |
| One triangle per draw | 2,898 | 2,898 | 3.54 |
| Quarter | 2,898 | 70,932 | 6.03 |
| Half | 2,898 | 140,673 | 9.96 |
| Three quarters | 2,898 | 210,348 | 14.16 |
| Full | 2,898 | 281,202 | 18.35 |
| Full, up to four slices | 9,749 | 281,202 | 19.53 |

Splitting keeps the same ordered triangle stream and bindings. It can
change vertex reuse at draw boundaries. Each cut is aligned to a pair of
triangles for 16-bit index buffers. The 14.81 MB span measures sensitivity
to color geometry at fixed call count. The remaining 3.54 MB includes
fixed costs and shadow work. Reducing both passes to one triangle per
draw left 3.15 MB. Thinning shadows alone or splitting only shadow draws
left 18.35 MB. The measurements do not support a fixed byte cost per call.

The later material path retained 17.04 MB with occlusion off and 9.04 MB
with streaming occlusion. In the latter run, splitting the color pass
from 1,018 to 3,407 calls at 124,929 triangles raised it to 9.44 MB.
The half-geometry case retained 5.37 MB. The two drivers of cost can be
varied independently in the replay, but their effects need not add.

### Isolating the charge without the city

A separate M1 control submitted 132 completed command buffers per case.
Empty commands left zero bytes in this category. A single clear and store
of a private Depth32Float target, with no draws, retained 1 MiB at
1280×768 and 3 MiB at the 1536² shadow resolution. All 13 sizes tested
from 512² through 2048² followed `ceil(width × height / 1048576)` MiB.
The transitions included 1024×1024 to 1024×1025 and 1448² to 1449².
This empirical result applies to the isolated clear on this GPU.
The allocation for the texture itself is tracked separately.

The draw control used the same depth pass at 1280×768 with the packed
`castShadow` vertex function and 16,384 disjoint triangles in a 128×128
grid. Every vertex had its own index. One draw retained 1,310,720 bytes,
256 draws retained 1,179,648, 2,048 retained 1,310,720 and 8,192 retained
2,883,584. Separate readbacks matched exactly. Repeating the same pass
up to four times with one draw per pass retained 1,310,720 bytes even
with separate command buffers and waits.

In the optimized city, omitting the shadow encoder entirely in a diagnostic
run reduced the charge from 7.47 to 6.16 MB. Moving it to a separate
command buffer on the same queue with or without a wait left 7.47 MB.
The isolated 3 MiB floor and the full scene charge overlap. The renderer
keeps the original resolution, shadow pass and submission order.

### Bounded model visibility and depth batching

The following measurements compare the default `stream` route before and
after range visibility and depth batching. A depth-only draw can span
adjacent parts when the index layout, culling and pass semantics agree.
The sun pass keeps cutouts separate and honors each shadow exclusion.
The building depth pass still rejects blended, displaced, discarded and
non-depth-writing surfaces.

For resident rigid models, test consecutive groups of 256 triangles
against the existing nearby building depths. The tests use the same
positions, transforms and face culling as color, with depth writes off.
Each part gets at most 16 bits. Parts outside 512–4,096 triangles keep
the object test. The frame allows 256 extra visibility results (2,048
bytes before buffer rounding). Displaced ranges and over-budget models
fall back to the original object test. Coalesce surviving neighbors in
index order. The sun sees the original geometry. No additional pass,
frame delay or CPU index copy is needed.

| Moving frame mean | Before | After |
| --- | ---: | ---: |
| Color draws | 1,018 | 1,013 |
| Shadow draws | 945 | 398 |
| Building depth draws | 268 | 67 |
| Whole-object tests | 442 | 442 |
| Range tests | 0 | 82 |
| Total draws, including sky | 2,674 | 2,004 |
| Color triangles | 124,929 | 117,072 |
| Shadow triangles | 119,961 | 119,961 |
| Extra position-only range triangles | 0 | 19,251 |

Depth batching alone left the charge at 9.04 MB. The combined version
retained 7.47 MB. On the optimized build, splitting color draws to 3,388
at fixed geometry measured 7.73 MB. Halving color geometry at 1,013
draws measured 4.72 MB. Splitting shadows left 7.47 MB. The extra range
tests raise total submitted triangles while reducing shaded geometry.
Visibility GPU time rose from 0.166 to 0.200 ms.

Twenty alternating pairs of fresh optimized processes used the same
1280×768 daylight route, 525 m view, materials, 1536² sun map and 120
moving frames. These are medians, with no readback or OS observer in the
timed runs. All 20 pairs had a lower completed-frame peak. Frame times
varied across runs and showed no consistent speedup.

| Apple M1 | Before | After |
| --- | ---: | ---: |
| Queue-lifetime charge at −4, MB (separate observer) | 9.04 | 7.47 |
| Warm footprint, MB | 83.12 | 82.15 |
| Peak completed-frame footprint, MB | 96.17 | 94.02 |
| Return footprint, MB | 92.23 | 90.01 |
| First frame, ms | 115.30 | 120.87 |
| CPU through commit, ms | 2.716 | 2.770 |
| GPU including visibility, ms | 2.071 | 2.058 |
| Frame, ms | 5.081 | 5.072 |
| Frame p95, ms | 12.60 | 12.52 |

Before and after matched at all 121 BGRA digests and every visible mip.
Unneeded bindings retired earlier. In a separate comparison between
occlusion off and on, 72 pixels differed by at most 6/255, as before.
The three-lap replay ended each lap with 58.18 MB of Metal allocations.
Both occlusion modes passed Metal API validation.

### Tracking the process peak

Run `make -f plugins/city/tests/route/Makefile memory` to collect
`MemoryRun/memory.csv` and `memory.json`. [memory.py](memory.py) pauses the
native process for macOS `footprint` at each new high and at lifecycle
checkpoints. The native ledger samples the device and queue (step −3),
renderer (−2), targets (−1), 12 stationary frames (0–11), 120 moving frames
(12–131), renderer release (−4) and queue release (−5). This
exterior run does no readback. Measure timings without this observer.

The previous 127.68 MB came from a different set of runs. A detailed replay
of `ed0d601b` with passive counters reached 128.71 MB at frame 39. Its four
disjoint OS charges were 84.26 MB graphics, 22.99 MB malloc pages, 18.35 MB
owned unmapped memory outside graphics and 3.11 MB other charges. The
unmapped charge survived renderer release and cleared on queue release.
Its exact driver use is unknown. Live malloc was 11.56 MB. The Metal
device reported 75.78 MB and macOS recorded a 130.61 MB high-water mark
between checkpoints. These counters overlap.

The table compares frame 39 in the two detailed replays. The 402 active
meshes contained 396,102 vertices and 938,490 indices. There were 2,908
color and 1,038 shadow draws, excluding the sky. All sizes are decimal MB.

| Resource | Previous | Optimized |
| --- | ---: | ---: |
| 217 textures | 42.457 | 42.457 |
| Vertex rows | 9.962 | 7.441 |
| Local vertex color tables | 0 | 0.503 |
| Indices | 1.877 | 1.877 |
| Headers, part ranges and alignment | 0.066 | 0.066 |
| Unused space in live geometry heaps | 2.775 | 2.172 |
| Depth32Float shadow map | 9.568 | 9.568 |
| Offscreen sRGB color target | 3.998 | 3.998 |
| Main depth allocation | 3.998 | 0 |
| Material constants and sky indices | <0.001 | 0.033 |
| Device balance outside these allocations | 1.075 | 1.075 |
| **Metal currentAllocatedSize** | **75.776** | **69.190** |

The optimized replay peaked at frame 5 with 113.71 MB footprint, 69.98 MB
Metal and 8.20 MB live malloc. The process high-water mark was 115.28 MB.
Metal dropped to 1.13 MB after releasing the renderer and 0.52 MB after
releasing the queue. Driver retirement can continue between the native
sample and the independent OS snapshot.

Five alternating pairs of fresh native processes used identical model,
texture and plan payloads, with no captures or OS observer in the timed
runs. The median sampled peak fell 11.45 MB (9.2%). First-frame time
includes device and pipeline startup with warm system caches.

| Median per run | Previous | Optimized |
| --- | ---: | ---: |
| First frame, MB | 97.83 | 90.44 |
| After warmup, MB | 108.25 | 99.63 |
| Peak after completed frames, MB | 124.47 | 113.02 |
| Return, MB | 121.59 | 110.25 |
| First frame, ms | 233.84 | 204.20 |
| CPU through commit, ms | 3.629 | 3.300 |
| Submission, ms | 1.634 | 1.247 |
| GPU, ms | 2.935 | 2.665 |
| Frame, ms | 7.187 | 7.163 |
| Frame p95, ms | 21.983 | 22.102 |

Both native executables produced the same 121 BGRA digests, texture bindings,
resident mip levels and uploads in the paired audit. The optimized one also
passed with Metal API validation. Six independently captured BGRA frames
matched. Repeats can still vary. The control reproduced the alternate
initial digest twice in three extra runs. A separate integration test
showed a few changed pixels in one of six replays, up to 7/255 per
channel. Seven diagnostic replays with geometry and shadow readback
matched throughout. The strict hash gate is unchanged.

A three-lap check returned at 111.20, 111.36 and 111.95 MB. A 16-bit
shadow experiment changed all 121 frames and was rejected.

A separate five-pair game comparison measured 390.37 MB and 12.05 ms for
SceneKit and 113.57 MB and 6.88 ms for Metal. The strict comparison with
the game still failed at 0.900% of pixels beyond 8/255. The earlier
texture measurements and their corresponding game comparison follow.

### Earlier SceneKit and Metal comparison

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
`b49fc35b` with `ed0d601b`. All 121 BGRA frame hashes matched the
rebuilt control. The original renderer also produced a second hash on
frame 0 in an earlier run. Frames 1–120 agreed in every control. The six
saved RGB views matched the previous Metal captures pixel for pixel.
This route does not establish full-resolution equivalence for closer views
of the smaller graffiti pages.

| Measurement | Before mip streaming | After mip streaming |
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

The `ed0d601b` review library contains 611 models (10.70 MB with headers),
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
