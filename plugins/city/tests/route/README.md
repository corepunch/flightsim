# Streamed Smena on Metal and SceneKit

This macOS experiment compares two renderers against the live Harbor District
city. The [fixture](../CityGameReference.m) loads the same survey, creates
`HCityPresentation` and drives its camera and streaming updates in both processes.
The control renders that scene with `SCNRenderer`. The prototype encodes its own
Metal depth, sky, opaque and transparent draws. It retains the production CPU
scene graph, including SceneKit nodes, geometry and material descriptions.
Both include the city, railway and garages. Actors, traffic, interiors, HUD,
gameplay simulation and presentation to a display are outside the measurement.

The Metal path mounts the model nodes under a separate root. The presentation
still sets fog on its scene. Attaching the nodes to an unrendered `SCNScene`
retained changes as cells left the active set. This showed up as growing
footprint on repeated laps even when the mesh count returned to its original
value.

## Run

Use a Metal-capable Mac with the Harbor assets, Xcode and Python 3 with Pillow.
From the repository root, reuse a current Smena cook or build it with the first
command. The second runs the comparison.

```sh
make terrain-assets GAME=harbor-district
make -j3 -f plugins/city/tests/route/Makefile compare
```

All artifacts stay under the ignored `build/CityRoute/` directory. The `views`
target runs just the image and streaming checks. To repeat only the timings for
the same binaries and assets, use `python3 plugins/city/tests/route/compare.py
--timing-only`. The script rejects changed binary timestamps. Refresh the views
after any data change. Check longer-term residency separately with

```sh
make -j3 -f plugins/city/tests/route/Makefile residency
```

This runs three consecutive laps in a single process per renderer and saves
the footprint and Metal allocations at each return in `residency.json`.

## Renderer

* [RCStream](RCStream.m) follows mounted nodes, transforms and distance LODs.
  Geometry shared by instances is uploaded once when first visible to the
  camera or sun. Small allocations share Metal heaps. Vertex and index data
  share an allocation, and the vertex shader reads existing packed normal
  and lighting buffers directly. Removed instances release their mesh references.
* [RCPrograms](RCPrograms.m) composes the city's authored geometry, surface,
  lighting and fragment modifiers with [City.metal](City.metal). It caches
  pipelines by shader and blend mode, and bindings by material. This covers
  the materials used on this route at fixed daylight. It assumes their uniforms
  are immutable while mounted. [RCTextures](RCTextures.m) binds supplied
  Metal textures or uploads image sources with mipmaps and linear premultiplication.
* [RCRenderer](RCRenderer.m) fits a texel-aligned directional shadow volume
  to the first 84 m of the camera frustum. It renders a 1536 × 1536 depth
  map every frame and filters eight comparisons per shaded pixel.
  [Cutout.metal](Cutout.metal) applies the foliage fragment discard in the
  shadow pass. The sky uses the production horizon shader and tile.

## Method

The route uses the Harbor lens at 57° vertical field of view, 0.1–900 m clip
planes, a 525 m city view distance, clear noon and a fixed simulation time.
Both render into 1280 × 768 BGRA8 sRGB with Depth32Float, one sample per pixel.
The camera turns 360° at the central avenue, travels 120 m and returns. Frames
0, 10, 20, 30, 70 and 100 are saved in separate capture processes. Each run
checks mounted terrain and fixture counts and changes in terrain node identities
at frames 0, 70 and 120.

`contact-sheet.png` shows SceneKit, Metal and three times the absolute RGB
difference. `compare-views.json` reports mean error per channel and percentiles
of the largest channel error per pixel. The strict check fails if any pixel
differs by more than 8/255 in any RGB channel. The comparison still records
diagnostic timings before returning a nonzero exit status.

Five fresh process pairs alternate launch order. OS file and shader caches
can be warm. Each process runs 12 stationary frames and 120 measured frames
without readback. `compare-raw.json` holds each run. `compare-summary.json`
reports medians and ranges. First-frame time starts before Metal device
creation. Frame time includes the city update, waiting for requested buildings,
submission and a synchronous GPU wait. CPU time measures elapsed time through
commit including streaming waits. Submission excludes the city update and
those waits. GPU timestamps cover the submitted render command buffer.
These serial measurements exclude display pacing and CPU/GPU overlap.

Process memory is Mach physical footprint sampled after each completed frame
and autorelease pool drain. Peak is the largest of these samples. Metal's
`currentAllocatedSize` is reported separately and can overlap the footprint
on unified memory. Never add the two. The [static benchmark](../static/README.md)
uses different materials, scene construction and camera movement.

## Apple M1 observation

Five pairs on the Smena cook gave the following medians. MB uses decimal
units. The time to first frame includes runtime shader setup with potentially
warm caches. The timings are diagnostic because the strict image test failed.

| Measurement | SceneKit | Metal |
| --- | ---: | ---: |
| Time to first frame, s | 2.364 | 2.278 |
| Footprint after first frame, MB | 318.0 | 323.6 |
| Footprint after warmup, MB | 325.7 | 333.1 |
| Footprint on return, MB | 372.2 | 385.6 |
| Peak sampled footprint, MB | 384.4 | 390.2 |
| Metal allocations on return, MB | 153.1 | 160.2 |
| Submission, ms | 6.13 | 2.43 |
| CPU through commit, ms | 7.76 | 3.05 |
| GPU, ms | 2.86 | 2.80 |
| Frame, ms | 11.20 | 6.45 |
| Frame p95, ms | 35.47 | 29.93 |

Both paths reported 137 mounted terrain cells and 25 fixture roots at each
checkpoint. Each leg replaced 13 terrain nodes. In the separate three-lap
run, return footprints were 371.9, 372.4 and 371.9 MB for SceneKit, and
384.5, 387.0 and 387.7 MB for Metal.

Across six views the mean absolute RGB error was 0.257/255. The share of
pixels exceeding 8/255 in any channel was 0.881% overall and 1.74% in the
worst view. The largest single-channel difference was 104/255. Differences
are concentrated at shadow edges, foliage and building details. The prototype
reduced CPU submission time. This test showed no footprint saving and cannot
isolate the cost of the CPU scene graph shared by the two processes.
