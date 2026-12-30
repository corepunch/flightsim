# FlightSim

## Match the work to the request

Choose checks by what changed. Reuse passing results and existing tools. Keep routine output quiet.

When replacing functionality, delete superseded code, assets, and temporary files that are no longer used. Git retains tracked history. Check shared consumers and preserve uncommitted user work and irreplaceable source materials.

- **Docs, comments or values** — Check the diff and relevant constraints only.
- **Routine art** — Aim for under 60 seconds. Reuse selected artwork. Check shared users, dimensions and packing. Run the focused asset validator once.
- **Logic** — Fix the shared rule. Cover the failure and another case with the same inputs. Never hard-code exceptions. Use source data and leave unknown facts unknown.
- **Visual review** — Only launch, render or capture when explicitly requested. Use existing tools, fixed views and one pass over the requested examples.

Use [ARCHITECTURE.md](ARCHITECTURE.md) to find owners, [plugins](ARCHITECTURE.md#plugins) and [UI folders](ARCHITECTURE.md#screens). Update only affected entries when a contract, feature, location or check changes.

## Tactical and Driftline surfaces

Use only the verified `ts_andromeda` pack for Signal Breach (Tactical) and Driftline industrial surfaces. This covers map bakes, game builds, previews and both sides of comparisons. If the pack or a matching bake is missing, report it and stop that step. Never substitute another palette. Keep private textures, bakes and captures out of Git and public artifacts.

## Native code

Keep one shared header per folder. Group declarations by subsystem with `// MARK: - Name` and import that header from the folder’s implementations. Use the short class prefix for filenames, as in `games/harbor-district/cgame/Harbor.h` and `HWorld.m`.

## On-demand guides

Read only the guides relevant to the requested work. For a build or test run, go directly to the needed target.

- [Modules, configuration, JSON, math and state](guides/code.md)
- [Strings, locales and localized messages](guides/localization.md)
- [Screen layout, controls, HUD and shops](guides/screens.md)
- [Textures, meshes and ship attachments](guides/art.md)
- [Code checks, builds, installs and releases](guides/checks.md)

## Memory and data-oriented engine design

Treat memory as a hard resource budget, as a PS2-era streaming engine would. Apply improvements to shared engine modules and plugins so Harbor District, Driftline, Signal Breach, Kestrel Frontier and other games all benefit; do not make game-specific workarounds.

- Prefer contiguous fixed-width C/typed arrays, compact records and indexed slices over boxed coordinates, per-item dictionaries, per-item `NSData` wrappers, strings as runtime IDs or arrays of small heap objects. Use explicit sizes, alignment, limits and byte order for stored formats. Keep a compatibility object view only where required by an API; never retain an eagerly expanded duplicate of a packed representation or box each element on a hot path.
- Cook static vertex buffers in the smallest *correct* format. Prefer three 16-bit section/mesh-local position components, signed normalized 8-bit normal components only when a shader actually consumes normals, four-byte RGBA color, compact UVs and 16-bit indices. Decode from explicit per-format metadata and coordinate transforms; choose tighter/alternate formats only after proving platform support, position/UV error, integer shader codes, color ranges, bounds, seams, culling, shadows and hit/collision semantics. Never clamp extended semantic color channels or discard precision required for tiling or coded UVs. Keep authoritative collision/simulation data independent. Do not retain both unpacked and packed render backing after upload.
- Transfer finished builder storage into immutable owned buffers once; do not copy all mutable vertex/color/index arrays to freeze them if ownership can be safely transferred. Distinguish an explicit snapshot from consuming/finalizing a builder. Never write into a GPU-readable buffer in flight; use immutable data, explicit command ordering/completion and bounded staging leases.
- Intern identical immutable assets and rendering recipes. Share equivalent material state within a model/actor, texture resources, static geometry and rig animation streams; keep independent mutable state where lighting, gameplay or actor-specific animation requires it. Avoid thousands of identical material instances or shader variants and do not coalesce draws across incompatible alpha, material, depth or shader semantics.
- Use one engine-owned, minimal fixed-function program for ordinary world surfaces: base texture, vertex tint/baked lighting, lightmap where needed, separate emission, fog, and explicit alpha/depth/blend state. Ship immutable compiled shader libraries and typed input data, not per-material source generators, custom modifier chains or newly compiled programs for colors/texture names/scalars/map coordinates. Separate real functional passes (such as shadows, skinning, sky or a required view-dependent effect) only when their semantics demand it; explain the requirement and measure native pipeline/resource/pixel behavior. Preserve authored lighting, coverage, depth and gameplay rather than removing an effect to claim fewer shaders.
- Load only the resources required by the active world/section and its selectable LOD/dependency closure. Use explicit residency budgets, prefetch/decode before actual visibility, atomically mount ready resources, and release at the last owner. Do not eagerly build a whole city catalog, keep retired worlds/characters hidden, or retain finished prefetch data unnecessarily. Preserve lightweight simulation/playback state separately when a visual resource retires. Do not introduce forced pop-in, unsafe asynchronous mutations or reduced gameplay state to pass a memory test.
- Prefer direct typed renderer-native CGImage/Metal/SceneKit texture bindings over NSImage/UI wrappers and unnecessary decoded backing copies. An image already at valid dimensions and orientation should not need a full-sized thumbnail, backdrop, or intermediate bitmap. Compute derived average colors lazily only for actual callers. Preserve sRGB/linear data, alpha/opacity, mips, sampler and orientation contracts; qualify direct paths and keep exact legacy fallback for unsupported inputs.
- Cook compact skeletal animation tracks (normalized compressed rotations and bounded translations, constant tracks, exact shared payloads); retain the original authoring data outside runtime. Validate all influences, actual skin error, native movement, contact and transition timing. Never expand all animation matrices eagerly or reset/alter gameplay to make an optimization look correct.

## Runtime art and original masters

- Default to 256-pixel authored texture dimensions; 512 is the maximum runtime art dimension and must be justified by actual screen-space detail. Do not ship 1024+ authored art textures. Split/pack large atlases into pages no larger than 512 where that retains meaningful source texels; don't shrink empty atlas space or destroy labels. Technical buffers (shadow maps, render targets, lookup data), platform-required icons and store marketing artwork have separate explicit requirements; do not blindly resize them as diffuse art textures.
- One efficient 256×256 atlas per ordinary pedestrian/crew model, 512×512 for main/hero characters. Pack actual UV islands and mip gutters, reuse identical regions only when valid, and preserve distinct alpha/depth/tint/material semantics. Shoes should occupy a small sensible region (around 64×64), not their own large image. Use GTA III/SA-style texel economy; improve layout rather than raising texture resolution.
- Keep high-resolution source/master art, original rigs/motion and associated license/provenance/calibration in the private CorePunch working-materials library in Google Drive. Verify hashes and restore before retiring duplicates. Git and runtime packs contain correctly sized reproducible game-ready files, source recipes, manifests/pins and licenses, not private donor assets, oversized authoring masters or generated previews/build caches. Honor the asset-history guard and approved exact path/size exceptions. Do not perform destructive history rewrites or delete active source without a coordinated, separately authorized cutover.

## Static world authoring and memory verification

- Prefer one shared BSP/rendering stack where appropriate. Q3 structural brushes and real curved patches define world shape; lightmap broad walls, floors and ceilings. Static furniture, machinery and prop detail should be original reusable Scener models compiled as `misc_model` into Q3 BSP, explicitly vertex-lit where intended (`surfaceparm pointlight` / `nolightmap`, `rgbGen vertex`), not duplicate runtime models. Bake real lighting and collision; use simple explicit solid collision hulls, particularly behind visible curves. Painted wall signage belongs in a non-shadow-casting wall material/decal, not a floating panel or raised text that casts a fake shadow. Use purposeful trims at actual panel, floor, wall, deck, step and door joins. Keep dynamic actors and moving props on the corresponding live runtime paths.
- Measure actual release-mode native CPU physical footprint, live heap and GPU device allocations separately; these can overlap. Report disjoint OS charged categories and unique retained logical data with explicit units/scope, not their sum. Compare matched real world/route, camera, time, art and gameplay before/after, including cold setup, complete real frames, motion, return to a world/section, teardown and resource release. Separate test screenshot/render target overhead from normal gameplay memory. Never claim a theoretical byte saving as a measured process saving.
- Find the dominant actual owner first using stage/heap/resource ledgers. Optimize ownership and duplicate backing before reducing visible art; validate real quality, collision, movement, animation, lighting, draw/CPU and GPU performance. Test the affected shared consumers across games/platforms and keep fallback behavior explicit. Prefer small verified refactors and exact before/after evidence: no unexplained global caches, hidden retained nodes, frame skips or per-game hacks.

Reference direction: [Rockstar technical director on PS2-era streaming and resource constraints](https://teapawt.org/ObbeVermeij/status/1783484201171321148), [Q3Map2 vertex lighting](https://q3map2.robotrenegade.com/docs/shader_manual/q3map-surface-parameter-directives.html), and the [CorePunch Level Design Playbook](https://docs.google.com/document/d/1vjlO1jq9fatkIFSAI5nsdwgneZWtew9BZUJN3FqmpxQ/edit).

## Commits

Inspect one scoped diff and run `git diff --check -- <paths>`. Commit only your work. Use an imperative sentence-case subject without a prefix and a body explaining what changed and why. Keep each commit to one logical change.

### Reusable texture sets
- Declare shared building and people art by `ts_*` ID; games opt in through `textureSets`. Keep one owner for each payload and its provenance. Never copy a set into a second game or load the build catalog into the scene. See `resources/texture-sets/README.md`.
- Raster resolution is not world scale: preserve measured bays, floor strips, trim extents, tile metres and sampler behavior when resizing. Private character masters are browsed by role in Drive; ship only the authorized compact actor atlas, never the masters or a second set of loose textures.
