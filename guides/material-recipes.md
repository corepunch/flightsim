# Material recipes, not per-surface programs

A texture name, map origin, tint, wear amount, or time of day is **input data**.
It must not create another compiled program. A new sampler, vertex path or
render pass can justify a distinct recipe; a different material instance does
not. Nor should a one-line uniform change require a general shader translator.

## Existing evidence

The Harbor M1 real-render capture associated with [#144](https://github.com/corepunch/flightsim/issues/144)
contained 136 complete generated Metal strings with 70 distinct content hashes
and 20.054 MB of containing allocations. The largest possible saving from
sharing the duplicate text alone is 9.732 MB of those allocations, not the
whole renderer footprint. The 171 pipeline states, 234 functions and 107
libraries are separate counts, **not** 171 custom materials. The observed
owner is SceneKit's generated program/pipeline/resource manager; dropping an
application-side string reference does not evict it. Distinguish application
recipes, full generated programs, pipeline states and backing bytes in reports.

## What should have code?

| Family | Prefer | Existing code to audit |
| --- | --- | --- |
| Ordinary opaque, cutout or translucent surface | Base texture, tint, alpha/depth state. Add a shared cutout recipe only where a threshold changes coverage/depth ownership. | Building photos, road hardware, decals. Do not equate alpha-tested metal with translucent dust. |
| Baked architecture and fixed props | Base texture × Q3 lightmap, or base texture × baked vertex lighting. Night emission is a separate input/stage. | BSP and building shell. Keep stable world-UV mapping, direct-light response and authored alpha. |
| City ambient visibility | Explicit vertex channel semantics. Ambient-only occlusion does **not** multiply sun lighting or emissive color. | Buildings/LCAmbient; some painted surfaces already use RGB for albedo and alpha for ambient visibility. Roads and roofs use other non-color payloads. |
| Shared road wear/markings | One stable program per genuinely different sampling/operation; material uniforms, never copied bodies for new paint colors. | City/StreetBlockRenderer. Six styles, four surface recipes in the pilot. |
| Windows and lights | A shared emissive mask + night amount for ordinary windows; retain a special view-dependent glass path where needed. | CityMaterials, BuildingLight, CityMapRenderer. Mark registered material capabilities, rather than detecting semantics by searching source text. |
| Foliage, water, car paint | Bounded special recipes where behavior changes with viewing direction, wind, or lighting. Opaque trunk and cutout leaf are not the same. | BlockPlantRenderer, HVehicleArt, Arcline/CarMesh. Keep alpha/depth and shadow behavior. |
| Moving contacts, probe lighting | Dynamic input, not a static bake. Use a typed parameter or small texture, with explicit producer/lifetime. | City/VehicleOcclusion and Driftline/DRenderer. Rail bounds are values; the moving underbody lookup is not. |
| Sky, terrain, fog, bloom/HUD | Distinct pass/vertex work only when needed. Explicit pass owner, attachments, sample count and lifetime. Use a bundled library and named functions for new explicit Metal passes. | SpaceSky, Terrain, BreachDepotFog, Post. Post currently embeds exposure/style settings in generated source. Do not share offscreen targets solely because two passes use the same shader. |

## Quake III / OpenRealm: what is reusable

[Quake III shader parsing](https://github.com/id-Software/Quake-III-Arena/blob/master/code/renderer/tr_shader.c)
shows a small material-stage vocabulary, not a GPU language specialized for every wall.
Take the material/program separation. Do not force the original multipass draw
count or map representation onto modern hardware.

[OpenRealm GL Shader](https://github.com/corepunch/open-realm/blob/main/vendor/gl_shader/README.md)
and [its renderer adapter](https://github.com/corepunch/open-realm/blob/main/renderer/shader_desc.h)
already distinguish immutable program descriptors, explicit attributes and
typed caller-owned state. Its GL backend owns its programs and only submits
changed uniform values; it does not allocate per draw. It is explicitly not a
GLSL-to-Metal translator. Do not link a GL context into SceneKit, fork copies
of the GL implementation per game, or introduce a dual renderer to change a tint.

Use the same boundary in FlightSim: named recipe, vertex layout, typed values
and texture/sampler inputs; consumers supply data, the backend owns program
lifetime. Start with a local typed recipe where there is a measured redundant
case. If both products need to share a portable descriptor, version one
backend-neutral table and test both adapters; do not make a GLSL body part of
that neutral contract. For a direct Metal backend, cache compiled library
functions/render pipelines **per device**, keyed by actual function, constants,
vertex layout, attachment/blend/sample state, not scalar material values;
release with the owning renderer. The GL backend remains unchanged.

## Before accepting a reduction

* Shut down the old renderer and use fresh, matched processes. Enumerate unique
  app source texts *and* actual Metal sources/functions/libraries/PSOs. Tag the
  actual generated sources by identifiers while the capture is alive; hashes
  alone cannot attribute a program to a material.
* Re-run the same native parking route, camera, light/weather, actors, display
  scale and warm-up. Compare source owners, live heap, device allocations and
  physical footprint separately. Compare time and pixels, including white vs
  yellow paint, distinct parking surfaces, foliage cutouts, direct sun and shade.
* Run `make -f games/harbor-district/tests/Checks.mk check-city-road-material-recipes`
  for real road bindings and copies at two map extents. Run the existing
  `plugins/city/tests/check-street-ao-render.sh` for ambient/direct separation.
* For static canopy, use `build-review.sh` with `CanopyBakeReview` and pass the
  actual map directory (optional second argument: one cell). It reads back the
  current Metal R8 field and samples **indexed render meshes** at all three LODs.
  A canopy smooth at vertices need not be smooth in the middle of a large face.
  Quantify error on affected surfaces, not just the many empty voxels. Keep the
  sampled path for coarse geometry unless a baked surface lightmap or another
  validated representation preserves the gradient without geometry inflation.

## Verified native gate (December 25)

The [focused hosted macOS Metal run](https://github.com/corepunch/flightsim/actions/runs/51811927893)
tested the exact recipe changes on the real canonical public Harbor map cook.
The binding test establishes six authored styles using four distinct recipe
texts at two map extents, independent tint/weight/bounds values, and aliased
versus independent material identity.

The optional `RecipePixelReview` selects actual indexed triangles from the
cooked city. Six real slots were present (asphalt, sidewalk, white and yellow
markings, asphalt lot and lawn); four requested slots had no suitable triangle
on this map. The actual rendered slot set had six distinct application recipe
signatures before and five afterward. Twelve paired 128×128 RGBA16F Metal
captures (direct+ambient and ambient-only) yielded **zero differences across
589,824 RGB samples**. This is native linear RGB equivalence in the sampled
surfaces, not a count of SceneKit's internal Metal pipelines or full-game RAM.
The independently existing `AmbientLightReview` also passed additive light,
real cast shadows, pavement, window, wall/foliage, fascia and moving underbody.

For a matched A/B, build `review=RecipePixelReview` with
`games/harbor-district/tests/Checks.mk` and execute the review binary with the
same cooked map directory and a temporary output file in both exact builds.
The native witness captures half-float RGBA; compare finite RGB values
excluding alpha, slot identities and actual recipe signatures. Max absolute
linear error ≤0.015, RMSE ≤0.002, and less than 0.5% of channels differing by
more than 0.01 are the QA gates. Keep this optional full-map diagnostic out of
unrelated standard game builds.

The native canopy probe read the 4,194,304-byte Metal R8 field back (176,114
nonzero voxels) and inspected all three LODs, on actual indexed shell/upper/
street triangles. At close detail, out of 1,996,427 triangles, 1,717,232 are
certifiably empty, 75,115 potentially shaded triangles are conservatively
certified to ≤0.02 absolute coverage error with one-byte interpolated vertex
samples, and 204,080 need a per-surface fallback or a tighter certificate.
Even close LOD misses 486 crowns with a naive vertex bake (>0.20 reference,
<0.02 interpolated), and the worst error is 0.7833. **Retain the existing
filtered canopy gradient and ambient-only response.** Do not quietly bake all
the shaded vertices or inflate the mesh to make this optimization pass.
The certificate is evidence for a future carefully scoped bake, not a
production switch. Measure actual generated Metal programs, M1 heap and
device bytes in the separate matched hardware test before claiming savings.

## Fixed-function implementation target

One **engine-owned ordinary-world program**, not one program for each material,
is the default. Cooked inputs are texture/sampler resources, real vertex values,
lightmaps, tint, separate emission, fog and alpha/depth/blend choices. Choose
render-state pipelines by actual attachment/sample/depth/blend requirements;
those states do not specialize shader text. Use an immutable bundled Metal
library, prepared before drawing. General-purpose modifier-string generators,
per-map formatted shader constants and unsupported feature branches are not a
new material interface. GL and Metal can share the semantic contract without
sharing a language-specific body or forcing an extra graphics context.

The first [hosted Metal fixed-world proof](https://github.com/corepunch/flightsim/actions/runs/51820206121)
compiled one static library offline. On actual Driftline BSP geometry at the
same camera, 395/511 visible batches (49,555/51,613 triangles, 96.01%) qualified
for an ordinary opaque fixed draw. These real meshes used 43 sampled textures,
four sampler states and 4,049,498 bytes of source/index GPU buffer storage in
the witness. The same two named functions and **one explicitly created opaque
Metal pipeline** were reused across every supported batch and four analytically
checked material-input states (tint/vertex color, alpha cut, fog and neutral
vertex color). All 360,000 pixels matched scene coverage; linear RGB MAE was
0.000044, 99.9928% of common pixels were within 0.025, and total linear energy
ratio was 0.999611. This is a fixed-world native backend feasibility result, **not
an installed app or measured whole-game memory/pipeline reduction**. The first
witness separately omitted true powered emission, two authored paint finishes
and wall-ink overlays; their behavior remains native until independently proven.
No SceneKit private compiler cache is inferred from this explicit PSO count.

### Inventory and migration boundary

| Current source family | Correct fixed-data direction / remaining distinction |
| --- | --- |
| BSP `DLightmapMaterial` | Ordinary base × vertex RGBA × UV1 irradiance; fixed independent powered emission and authored tint. Native dynamic direct-fixture shadow receivers remain separate until exact casting/receiver parity. |
| BSP `BreachBakedSurfaceShader` | Same baked path, explicit alpha cutoff and one bounded dynamic light input using actual normals; typed paint/emission values, not generated color strings. Preserve tactical effect timing and real stencil/depth actor shadows. |
| City legacy `Lens` (4 phase-text variants) | Canonical authored maps already bind real native signal bulbs from `LCSignalAspectAt`. Legacy imported mast/wire signs still use this approximation; replace with actual native timed palette/state or one typed compatibility input, never delete old-map lamps based on canonical coverage alone. |
| City `Iron`, `Shutter`, `Trim`, warning/road wear, and `PaintedMetal` | Ordinary photographed/painted finish data and real UVs; cook grain and alpha masks where parity and texture residency allow. The three painted-metal curve scalars and bar geometry scale must not specialize source. Preserve actual cutout/depth behavior. |
| City canopy / vertex visibility / moving pan shadow | Keep ambient visibility a separate lighting quantity. Preserve certified filtered canopy footprint and dynamic underbody inputs; a raw vertex-color multiplier wrongly darkens direct sun. A separate bounded shadow/light field or valid baked surface data is justified. |
| City photo-night / marquee, glazing / glass | Stable per-window emissive mask and night amount can become ordinary emitted data; true view-dependent reflection, transparent glass and interior atlas mappings need separately qualified behavior. |
| Vehicle surface permutations | Ordinary cabin, rubber, wheels and paint/tint data belong to the shared fixed-lit path; livery, lamp, shade and dirt parameters should not assemble source. Preserve actual clearcoat, glass/refraction and reflection separately when required. |
| `Post`, sky, terrain, skinning, special projectiles | Actual separate pass or vertex transform where function demands it; do not generate shader bodies for bloom settings, sky/weather grades or other tuning constants. Qualify or remove independently; no ordinary static shader proliferation. |

A native integration gate must draw the **actual complete composed scene**
with the unchanged camera, actors, depth/stencil, transparent overlays, shadow
receivers, sky and post. Validate world transitions, release of retired resource
owners, every supported vertex/lightmap encoding and genuine material exception.
Use fresh matched processes for first/steady frame timings, physical/live heap,
Metal allocated bytes and retained source-text inventory. A direct-pass visual
match alone does not establish that SceneKit no longer compiles or retains
ordinary world variants, nor that an integration path preserves its shadow passes.

### Rejected integration: overlapping native and explicit drawing

The [complete scene node-delegate experiment](https://github.com/corepunch/flightsim/actions/runs/51821177414)
retained the original SceneKit geometry and then allocated a second set of
direct Metal vertex, index and texture resources. It did **not** meet the gate:
steady physical footprint went from 191.121 to 228.854 MB; device allocations
went from 64.356 to 89.162 MB; the full scene RGB MAE was 0.033847 with 53.24%
of channels differing by more than 0.01. This is a rejected integration, not
a reason to disable shadow, depth or material features. The standalone
same-geometry proof above remains valid. A replacement must have **one
resource owner**; do not retain both backings to bypass SceneKit's shader
generator. A shared precompiled program on native geometry is a candidate,
not evidence of an actual app memory reduction until separately measured.

Keep fixed-material descriptors at the actual material construction call sites,
not in source-text guesses or a new interpreter. Ordinary static surfaces
must not gain per-material custom source. A source-inventory scan that finds
zero retained strings on a hosted machine cannot measure savings against a
nonzero physical M1 capture. Record source observer coverage, exact resource
owners and render equivalence separately. The number of named programs,
the number of unique source hashes, and the number of native render pipeline
states are distinct quantities.
