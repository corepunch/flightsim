# Grand Meridian public lobby (local-world prototype)

The hotel uses the shared `corepunch.bsp` WorldLoaderV1. The ordinary generated
City survey retains its physical footprint and existing garage. The original
legal public main door is (-54.5, 110) metres, inward (0,-1). The source survey
checks the standing hull at (-54.5,110.95) against the real public paving,
road and building geometry; the 20 × 26.5 m projected occupied lobby is wholly
inside the original existing hotel and disjoint from all existing garage bays
expanded by 0.4 m. The existing south garage remains at (-70,110). No actual
roads, parking identities, pedestrian graph, mission anchors or city collision
volumes are altered by the lobby metadata.

The normal interaction input at that physical doorway, facing it, loads the
actual BSP only if its renderer, diffuse material set and starting hull validate.
The city simulation and checkpoint owner are retained but paused; exterior
static/dynamic presentation roots are removed and their owner released. There
is no second HWorld. The interior uses Sandbox hull movement and camera collision,
the same Harbor turn/acceleration and distance-driven gait as the city, and the
same validated character library. Reachable authored mission contacts keep their
existing priority. At the physical vestibule exit, the unchanged outdoor
pose/world is restored transactionally. A failed world load never moves the
player or advances the city. Quitting while inside retains the actual previous
exterior mission checkpoint; interior progress is an exploratory local visit,
not a new save namespace.

## Original art / reproduce

```
python3 games/harbor-district/tools/build-grand-meridian.py \
  --q3map2 /path/to/q3map2 --out /tmp/meridian-cook
```

This authors real Q3 architectural brushes and original procedural diffuse JPEGs
(128/256 for regular finishes; the one long title is 512 × 256). The compressed
vestibule opens onto the double-height coffered reception. Six masonry columns
are genuine quadratic Q3 curved patches, with layered circular marble socles,
tapered shafts and ring capitals meeting the ceiling; separate circumscribed
16-sided invisible convex hulls keep physical clearance within 11 mm of the
visible silhouette. The Grand Meridian name is bold Russo One (existing licensed
OFL font source) painted into the existing structural wall's opaque diffuse
raster. It is not a glyph brush or a second sign/decal. Exactly the front face
uses the lettering region; all other visible sides sample unlettered plaster.
The real lobby receives ordinary four-bounce lightmaps, including `-patchshadows`
for the exposed curved shafts, instead of an invisible false caster.

The linked lounge reuses the actual original editable shared Scener `clubSofa`,
`clubChair`, and `ovalTable` models and existing close HPR5 geometry, normals,
UV charts and material finishes. The offline normal-preserving OBJ interchange
hands these to six ordinary Q3 `misc_model` instances: two 1,152-triangle sofas,
two 834-triangle armchairs and two 624-triangle oval tables. All 5,220 visible
triangles are compiled into BSP model zero with index -3 vertex-only light and
742 actual distinct RGB results; no original HPR5 is separately instantiated by
the room renderer. Exact original bounds form the invisible closed physical
furniture hulls. Shared already-shipped walnut and cream rasters retain their
original resource URL; only the original two previously authoring-only leather
and dark wood finishes enter the room's texture folder. No new >512 asset.

The final V4 ordinary IBSP46 SHA256 is
`0aae7a363aa1a95c315ce468a77da82dd46a9e402320a71053d22eeba0bfb442`
(827,280 bytes): 245 authored architectural/collision brushes, 36 actual
lightmapped curved patches and exactly one title front face. All 306 sampled
compiled column shaft normals face outwards (minimum radial dot 0.999873).
Exact matched floor probes within 0.64–1.6 m of the six columns darkened at 886
of 960 points by >9 total RGB bytes when enabling actual patch shadow casting;
for example, at (-6.905,12.809) the baked floor sample changes from (107,92,75)
to (76,66,55). This is compiler proof, not a claim of native image parity.
Exact authored world SHA256
`f9d2fd7567763c7e33173695f15583df1e827c8cc0f4999cad929de720f97d41`;
compiler SHA256 `ea431cb72e8f6334ca8c6ee5a7fc954628008d535df0a928bd1aa4c5412cd2d1`.
The two-worker, four-bounce cook uses the pinned Python dependencies; it does
not promise byte-exact parallel radiosity reproduction. Runtime room rasters
are 14 original/derived images totaling 90,983 bytes, all maximum 512.

The previous broad direct-only fixture failed its exact invariant (direct luxel
exceeded full baked total at page 0,10,3); its sidecar was rejected, not clamped.
Grand Meridian therefore uses only the certified ordinary BSP and shared
Driftline moving-character grid matte response. A verified moving-character
fixture shadow remains a separate task, and direct extraction requires the
same patch-shadow compiler contract. No unverified direct sidecar ships.

## Actual verification status

`make -f games/harbor-district/tests/Checks.mk grand-meridian-review` uses
production manifest/provider, session, collision, renderer and controls. The prior V3
native owner-local V7 run validated all 37 profiles and two rigs, drove the actual
public entrance→vestibule→reception→gallery→lounge→exit→restored street through
ordinary input. Each of six commanded indoor destinations and return passed.
The 42,933-byte original outdoor simulation receipt was exactly unchanged from
entry through exit; outdoor tick resumes afterwards. Retired exterior and
interior presentation owners/roots were weak-released after real rendered
frames. The shared native grid-material unit independently passed 257 exact
matte input samples, idempotent native uniform submission and isolated material
ownership checks. The V4 native visual/physical route proof and final official full city cook remain separate gates.

**Do not ship yet solely on that lifecycle/visual pass.** One screenshot-mode
native process measured physical footprint 763.627 MB exterior → 695.846 MB
interior → 1,008.355 MB rebuilt exterior, despite actual owner release. The
historical V3 measurements used completed draws and reused targets without
readback. Today's `display-interior-memory` check runs the shipped world
pass through entry and exit. It distinguishes
actual process footprint, Metal device allocations, malloc live/allocated,
attached source identities and retained renderer cache. Both exact V3 runs
passed all movement/weak owner checks and identical 42,933-byte state. The same
SCNRenderer physical footprint was 760.50 → 696.31 → 1,045.19 MB; explicit
per-world renderer replacement was 760.79 → 667.93 → 1,039.04 MB. The returned
SceneKit graph was identical in node count/source identities, and CPU rebuild
was already ~898 MB before its first draw. So the regression is not snapshot
readback or just the renderer instance. These independent
metrics must not be added as if all separate physical allocations. A renderer
recreation diagnostic is not a production cache-purge policy. The user-facing
world replacement memory and actual host ownership must be proven before merge.

### Hotel return: camera ownership and memory

A prepared exterior is transferred to the display's WorldScene only after
validation. Its city presentation ticks its own scenery; the temporary staging
scene is never the camera-update target after handoff. The ordinary session
publish, not a direct test call to the world renderer, must complete the
returned street's streaming work.

The original command-line review kept startup autoreleases alive under the
pool surrounding its entire `main`. That gave 760.9 MB on the doorstep and
1,033.9 MB on return; it was **not a demonstrated 273 MB game leak**. Unlike
that review, a normal app yields back to its event loop after launch. Scope
startup separately in the review and take samples only after it has drained.
Do not reset SceneKit or flush asset caches to make these numbers smaller.

Owner-local M1, same V4 BSP, 37-profile V7 cast, 12 completed 1280×768 Metal
draws per stop, no snapshot/readback. Decimal MB; physical footprint, Metal
allocation and malloc live bytes overlap and are **not additive**:

| Same corrected run | Physical MB | Metal MB | Malloc live MB | Nodes |
|---|---:|---:|---:|---:|
| Public doorway | 728.3 | 271.1 | 216.1 | 2,922 |
| Lounge | 325.5 | 62.6 | 117.6 | 40 |
| Exterior constructed, before first returned draw | 605.8 | 74.3 | 210.6 | 2,914 |
| Fully streamed returned street | 727.5 | 270.9 | 206.5 | 2,922 |

The lounge figure predates forwarding the real indoor camera to BSP visibility;
it is a diagnostic sample, not the final visibility-correct room budget. The
review also requires the production owner to deliver the collision-adjusted
camera on entrance and all six indoor route segments, without a test override.

The same per-room movement/pose receipts and 42,933-byte frozen exterior state
passed. The old handoff issued **zero** camera updates on the ordinary resumed
tick and was still incomplete after 180 ordinary presentation polls (2,914
nodes). With the corrected handoff the resumed tick issued one update and the
returned street completed after 11 polls in this run. Both complete street
samples had 250 distinct attached CGImages, nominally 115.29 MB. In the
lounge, weak observation of the original street found only the two persistent
scene/camera nodes, seven of 1,050 geometries, 40 of 1,196 materials, and 90
of 250 CGImages (24.11 MB nominal) still alive. The old exterior renderer,
lobby renderer, lobby actors and exterior root were all released. No visual
payload was replaced or hidden to reduce residency.

### V5 original sculpted wall reliefs

The former ten flat picture/frame brush pairs are gone. Two original editable
Scener reliefs (`art/scener/MeridianSunburst.blk` and
`MeridianHarborRelief.blk`) are checked source interchanges, not runtime models.
Replay their authoring with `tools/meridian_wall_art.py --scener scener` or
validate the pinned exports with `--check`. Their 552/564 nondegenerate tris,
11/12 modeled components and exact normalized OBJ source are certified; seven
alternating mount positions replace the repetitive pictures. Brass and stone
have real cast raised detail, deep rims, separate ribs and a narrow physical
collision hull. The Q3 vertex shader shares the existing brass source raster;
no additional runtime art image or duplicate texture is present.

The actual two-worker Q3 four-bounce artifact has SHA-256
`fd85e6661f7e64932113382152994e57cfea759f5c281b07bcc2d695b202623b`,
958,876 bytes, 232 brushes, 36 curved lightmapped column patches and 9,120
exact original static-model triangles (5,220 prior furniture + 3,900 reliefs).
All seven relief mounts are correctly oriented, physically project 11.2–11.35 cm
from the wall and carry 59–116 distinct baked brass RGB values per mount.
All retained runtime artwork is byte-identical to the prior approved V4,
including the painted title; obsolete picture art is absent. Final ordinary
native local-world visibility, input, memory and full hosted city cook remain
independent release gates.

Final actual V5 regular presentation on the local M1: 37-profile owner-local
V7 cast, ordinary PVS camera publication on entry and every movement, 12
completed no-snapshot Metal frames per sampled stage. Physical footprint
669.06 MB at the original doorway → 298.19 MB in the lounge → 672.29 MB in
fully streamed returned street (+3.23 MB); the 2,922 original scene nodes and
250 actual attached CGImage identities are restored after 11 ordinary
presentation polls. Lounge 43 nodes and 62.52 MB Metal; returned street
270.91 MB Metal. Physical/device/live heap values are not additive. Exact
42,933-byte original frozen city state and the complete movement/exit trace
pass, as does a separate actual visual route. The compact environment-only
[cropped native wall comparison](docs/review/grand-meridian-wall-relief.jpg)
excludes all owner-local character pixels and is documentation only, not a
runtime texture. Exact full hosted city cook, standard native checks and the
explicit Grand Meridian entry/rooms/exit plus shared probe test passed in
[Harbor city verification 51806816771](https://github.com/corepunch/flightsim/actions/runs/51806816771).

### V6: architectural depth on the existing public route

The reference is how the [Chimera common area](https://niburg.artstation.com/projects/xJGWkX)
and [Royal Palace](https://niburg.artstation.com/projects/eaEXQ3) frame their
rooms, not their assets. In the hotel that means a low vestibule opening onto
two deep coffered bays, four stone arcades rising out of the round column line,
a leather-lined pigeonhole key press behind reception, and a quiet stone hearth
opposite the lounge seats. Room identity comes from the silhouette and
function of each fitting. Two warm wall fixtures emphasize the portals.
All geometry is original; the existing material set and painted wall title
are unchanged. There are no extra material effects, UI layers or runtime prop
nodes. The existing furniture and relief meshes remain vertex-lit map models.

The four-bounce Q3Map2 BSP is 1,128,228 bytes (V5: 958,876; +169,352).
The map still uses two 128² lightmap pages, 14 PVS clusters, the same
15 rendered material roles and all 36 curved column patches. There are 370
source brushes versus 232. From the final compiled triangles, the coffer
floor-to-field depths are 47.3 cm, the walnut pigeonholes 23.0 cm and the
hearth 21.1 cm; all four segmental arch crowns stand above the spring courses.
No added runtime texture files. Check the actual installed BSP with:

    python3 games/harbor-district/tools/meridian_depth_proof.py \
      games/harbor-district/data/interiors/grand-meridian/lobby.bsp

The optional '[harbor-hotel-art-ab]' CI push compares the previous and
candidate rooms with one build of the normal game. It uses the actual street
entrance, all six indoor destinations and a normal return to the street.
It checks retained-state equality, actor coordinates and camera registration
before writing four compact before/after image pairs.

For a second art iteration, add an immutable `Meridian-Baseline: <full SHA>`
commit trailer to keep the same reference room. The first V6 pass revealed a
wall moulding visible through the key press. The corrected backing sits ahead
of the old bead; compiled rays prove all three rows now see only the lining.

[The final native comparison](https://github.com/corepunch/flightsim/actions/runs/51823059221) follows six stops with no actor-position difference, checks eight identical cameras and restores the complete 42,933-byte city state on both exits. The [four registered before/after plates and raw-frame receipts](docs/review/grand-meridian-depth/) are documentation only, not packaged game textures.

### One opaque finish per gallery-door reveal

The four jambs beside the two rear openings stand **on** 20 cm marble plinths.
The side panels end at the outer jambs and the lintels sit on top. Do not extend
the stone shaft to the floor or the walnut panels to the edge of the opening:
the solid outline stays the same, but the compiled BSP then has differently lit
materials at exactly the same depth. In two stock native launches, one triangular
part of the base could appear ivory in one launch and black in another.

`meridian_depth_proof.py` clips the real compiled material triangles to the
bottom and upper portion of every reveal and checks each area has one finish.
The old map covered the same 0.0432 m² bottom test region with both ivory and
marble. No shader depth bias, hidden replacement mesh or new raster is needed.
The original 2.2 m openings and the walking hull remain unchanged.

The reception counter uses the same fitted-join rule. The upper cabinet starts
on its plinth; the recessed walnut and each marble toe own successive lower
sections rather than placing an unbroken walnut front behind the four black
ends. The previous map had a second 0.07155 m² walnut face in each tested bay.
At the reception entry this left one pixel switching between marble and walnut
across native launches, even after the gallery reveals were fixed. A compiled
triangle-area guard proves each toe has a black face and no buried walnut front.
The five revised solids are re-partitioned into ten with precisely the same union.
The interior still has 624 certified curved spans and 31,488 curve triangles;
there are now 375 authored brushes. No new texture or runtime draw override.
