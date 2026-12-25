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
