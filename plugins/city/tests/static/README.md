# Static Smena on Metal and SceneKit

This offscreen macOS experiment measures the cost of drawing one mounted city
with two submission paths. Both programs load the same snapshot and use the
same Metal vertex and fragment functions. The direct executable links Foundation
and Metal. SceneKit is used in the offline exporter and in the control executable.

## Run

From the repository root on a Mac with Metal, the Metal compiler, BC texture
support and Python 3 with Pillow, run the following commands. Reuse an up-to-date
Smena cook when available.

```sh
make terrain-assets GAME=harbor-district
make -j3 -f plugins/city/tests/static/Makefile compare
```

[StaticCityExport](../StaticCityExport.m) mounts the central camera from
[CityProfile](../CityProfile.m) at (-120, 2, 65), waits for buildings and writes
the static triangle streams, texture table and material groups. The export
fails on unsupported geometry, missing materials or unreadable textures. The
local binary format is for a matched build on the same host. Leave all output
under the ignored `build/StaticCity/` directory.

[SCMetal](SCMetal.m) culls world-space bounds against six planes and submits
indexed groups from contiguous vertex and index buffers. [SCSceneKit](SCSceneKit.m)
uses one node per mesh, shares materials and texture properties, and suballocates
local vertex and index buffers from one shared Metal heap. The initial comparison
with large offsets into a city-wide SceneKit vertex source used considerably
more memory. The table uses the lower-memory heap control.

Both paths keep float positions and UVs, normalized byte normals and RGBA8
vertex colors in 28 bytes per vertex. BC1 and BC7 images keep their cooked mip
chains. Both use a 1536 × 1536 sun map baked once for a fixed center, 84 m
half-width, reverse-Z depth, noon lighting, the horizon tile, paver and terrain
textures, and fog from 115 to 525 m. The direct path also performs the common
sun bake in the control process.

## Scope of the comparison

The four pairs of 1280 × 768 views test **agreement between the two prototype
paths**. The common shader approximates the game's daylight materials. It omits
procedural road wear and markings, reflective glazing, specialized transparency,
weather and other production shader modifiers. The fixed mount excludes the
separate rail and garage presentations, people, vehicles, HUD, physics, streaming
during travel and full-game startup. The exporter runs before either measurement.
The [full Harbor memory budget](https://github.com/corepunch/flightsim/issues/203)
requires a separate game run.

[compare.py](compare.py) captures 0°, 90°, 180° and 270° in independent
processes. It rejects empty frames or any RGB channel difference over 8.
`contact-sheet.png` shows SceneKit on the left and direct Metal on the right.
The timed processes never read back pixels. Five pairs of fresh processes
alternate launch order. Shader and file caches may be warm. Each process draws
12 stationary frames followed by 120 steps of 3° to complete one turn.
`compare-raw.json` holds the individual runs and `compare-summary.json` holds
medians, ranges and pixel differences. To repeat with unchanged binaries and
snapshot, run `python3 plugins/city/tests/static/compare.py build/StaticCity`.

Physical memory means `phys_footprint` after GPU completion and pool drainage,
in decimal MB. Device allocations are the overlapping
`MTLDevice.currentAllocatedSize` counter. Time to first frame starts in main
before device creation. Submission measures elapsed time through command commit.
GPU time uses command-buffer timestamps. Synchronized frame latency includes
the wait for completion. The test deliberately runs one frame at a time and
does not measure display throughput.

## Apple M1 results

macOS 27.2.1, base `ad4a8256`, optimized builds. The mount contained 137 cells,
1,218 meshes including the sky, 880,455 triangles, 6,592 material groups and
233 textures. Material groups count the entire mount. Each view draws a visible
subset. The four pairs matched exactly across 3,932,160 RGB pixels. Packing
normals changed each tested channel by at most 1 of 255 compared with float normals.

| Metric, median [min, max] over five processes | SceneKit | Direct Metal |
| --- | ---: | ---: |
| First frame, MB | 155.436 [155.354, 155.993] | 125.715 [125.682, 126.125] |
| Frame 12, MB | 169.264 [169.215, 169.641] | 132.678 [132.646, 132.973] |
| After 360°, MB | 170.886 [170.837, 171.394] | 134.481 [134.448, 134.907] |
| Device allocations, first frame, MB | 113.770 | 109.298 |
| Device allocations, after 360°, MB | 120.586 | 109.298 |
| First frame from main, ms | 215.530 [207.137, 302.749] | 91.744 [86.352, 120.054] |
| Median submission, ms | 22.580 [22.431, 23.123] | 0.559 [0.480, 0.878] |
| Median GPU, ms | 2.269 [2.154, 2.309] | 1.098 [1.035, 1.132] |
| Median frame, ms | 25.540 [25.276, 26.065] | 2.181 [1.953, 2.441] |
| 95th percentile frame, ms | 27.054 [26.621, 39.745] | 2.917 [2.711, 3.447] |
