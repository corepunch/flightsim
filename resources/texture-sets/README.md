# Shared texture sets

A `ts_*` name identifies a reusable collection of materials, not a graphics plugin or a new copy of its images. The build tool reads these manifests; the renderer never parses an extra registry. Published image paths, material calibration, existing character pins and save data do not change.

| Set | Content | What gets staged |
|---|---|---|
| `ts_urban_facades` | Calibrated frontages, upper floors, side panels, roofs and support maps | Only building materials at the existing flat buildings mount |
| `ts_urban_graffiti`, `ts_urban_sky` | Graffiti pages/metadata and six sky faces | Separate optional sets, not included when another game asks only for facades |
| `ts_flight_buildings` | Entrance, front, roof and side | Four existing images at their existing terrain mount |
| `ts_vehicle_wheels` | Shared Harbor vehicle wheel faces 3, 4 and 8 | Three existing images at `plugins/mesh/wheels` |
| `ts_race_surfaces` | Four original Arcline road tiles and a shared kerb and barrier atlas | Five 256 × 256 RGB tiles at the `RaceSurfaces` bundle mount |
| `ts_meridian_facades` | Three original Arcline facade images | `indigo.png`, `bronze.png` and `service.png` at the `MeridianFacades` bundle mount |
| `ts_meridian_signs` | Four original Arcline signage images | `boards.png`, `sponsors.png`, `gantry.png` and `digits.png` at the `MeridianSigns` bundle mount |
| `ts_people_civilian`, `ts_people_crew` | Private role-indexed character masters and a shared atlas recipe | **No loose textures**. The existing authorized character pack stages its own embedded actor atlases |
| `ts_andromeda` | Private noncommercial originals for Tactical and Driftline | Authoring, builds and captures require the verified `andromeda-wip` profile |

## Select art independently of code

Add `"textureSets": ["ts_urban_facades"]` to an existing game or plugin manifest. A game can request the art without linking the City/Buildings implementation. Selecting both a game and its base or multiple plugins stages a given set once. Staging prunes only registered mount directories and preserves unrelated bundle resources.

From the repo root:

```sh
python3 -B tools/art/texture_sets.py list HarborDistrict
python3 -B tools/art/texture_sets.py catalog ts_urban_facades > /tmp/urban-materials.json
python3 -B tools/art/texture_sets.py audit ts_urban_facades
```

The catalog command is for artists and cookers; don't ship its output. The raster audit reads the real dimensions using Pillow and reports every asset over 512 pixels. Staging itself requires only Python's standard library. The normal target is 256 or less; 512 requires a visible reason. An asset is not fit to publish just because its dimensions pass.


## When a 512-pixel city material earns its size

Start with the smallest runtime source that holds up at play distance. For a storefront, that includes standing on the sidewalk in front of it, not just driving past it. Count the source actually bound to the material; report disk bytes, unique native texture allocations and total process memory separately.

- Measure the material's actual UV span across metres of geometry, including its sampler transform and repeat scale. For example, each full `roof-modern-tile` repeat covers **8 metres**. Do not equate square metres of mesh with the full texture. Check letter strokes, window frames, shutter slats, shingles and roof seams in an unscaled crop at the game's real camera resolution.
- Match placement, camera pose/FOV, time, actors, sampler and mips. Compare a normal traversal **and** the nearest unobstructed view the player can reach. Test one-axis reduction where the art permits it; do not erase vertical or horizontal edges merely to make every atlas square. Keep the master separately and preserve UVs/physical calibration.
- The [walk-up comparison](https://github.com/corepunch/flightsim/actions/runs/51821522567) located 43 of 45 already-resident sources on reachable geometry. It rendered seven representative close views and two ordinary streets at 1280×720. Halving both axes for all 45 saved **23.59 MB Metal** at the final hosted checkpoint, but lost visible detail: Pebble's window-frame crop dropped to **27.53 dB**, Careplus's door crop to **30.33 dB** and Breadbox's full frame to **27.85 dB**. A driving view scored **54.58 dB** and would have hidden the regression. **That bulk resize was rejected.** Keep detailed street-level signs/windows and roof shingles at 512 where the close view justifies it; a quiet wall is a separate candidate, not an extrapolation.
- Size-only changes can still win: [calibrated façade + mural pages](https://github.com/corepunch/flightsim/actions/runs/51820495712) preserved art placement and near-view readability across four real mural walls and two streets at midday/night. The worst frame was **52.01 dB** (99th-percentile difference **3/255**). These are comparison witnesses, not universal image-quality thresholds. GPU compression is a separate proposal after right-sizing and residency.

## Schema and ownership

`registry.json` version 1 maps stable collection IDs to owners. A surface library declares a repo-relative source, a flat bundle mount and an allowlist of public runtime image/manifest names or patterns. Do not mount source archives, prototype art or a character source directory. Unknown IDs, missing explicit files, nested mounts, overlapping filenames at a shared mount, and symlinked input files fail; role libraries cannot mount loose files.

Material IDs are `<set>/<family>/<stable-name>`, e.g. `ts_urban_facades/storefront/market`. Keep those names even when a raster is replaced. The source record remains authoritative: the material view exposes its unchanged measured bay rows, strip/trim coordinates, mesh-facing UVs and tile metres where present. `rasterPx` and `calibrationPx` can differ; never recompute the latter from a resized raster. Fitted storefronts clamp, measured world tiles repeat, and an `authored` sampler remains the consuming material's responsibility. The physical size of a fitted facade is determined by the building, not a guessed metres-per-texel constant.

Look up author, license, URL and source digest in the cited original elevation, storefront survey and roof manifests. An unknown or project-local rights statement is **not** a redistribution license. Record an explicit source and rights decision before reusing such materials outside their approved projects.

## Character collections

Artists browse face/hair, skin, clothing, footwear, accessories and shared material. Each exact original is identified by its complete SHA-256; stable source-profile/element bindings refer to that content, so changing one calibration or outfit doesn't copy every texture. Keep unclassified shared strips as shared. The private library indexes the canonical original files; it does not grant distribution rights.

Use `people-atlas.json` for the whole character: one 256×256 pedestrian atlas, a justified 512×512 hero atlas, and up to a 64×64 footwear region, with mip gutters. These are **derived outputs**, not dimensions for master sources. A game still needs its own authorized, hash-pinned character pack; listing a source collection alone does not grant access or bundle it. Private master IDs, images, vendor sources and licenses that prohibit redistribution don't go in public Git.

To resolve a character binding offline, supply the matching private index explicitly: `python3 tools/art/texture_sets.py actor-material ts_people_civilian PROFILE/SLOT --index /private/ts_people_civilian.json`. This returns the original digest, source dimensions, material role and canonical locator. It neither contacts Drive nor adds art to a game. The private index maps `bindingsByProfileAndSlot` to exact content in `sourcesBySHA256`; a digest identifies bytes, not a mutable material name.
