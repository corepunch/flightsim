# Harbor District characters

The distributable player and eleven civilian appearances use the original section-based
basemesh, authored garments, fictional ImageGen skin/cloth paintings, and a
shared 38-joint skinned rig. Pike continues to use `street`, Ward `local`.
The original ten appearance keys are retained; `mara` and `ruth` broaden the
ambient cast. [cast_design.py](tools/characters/cast_design.py) is the source
of the generated appearance/height/motion catalogue consumed by the world
and renderer. No GTA mesh, texture, extracted weight, source-game motion or
training cache is used in this character asset cook.

| Appearance | Clothing/shape | Height | Motion |
| --- | --- | ---: | --- |
| player | Plaid shirt and jeans, original standard frame | 1.79m | male |
| street | Tiger shirt, original mission frame | 1.83m | male |
| local | Green shirt, original mission frame | 1.74m | male |
| hoodie | Blue crew neck, heavier torso | 1.82m | male |
| cruz | Printed summer shirt and shorts, athletic frame | 1.82m | male |
| drew | Tailored tan suit, thin frame | 1.82m | male |
| hank | Navy suit, older broad-bodied man | 1.84m | male |
| rico | Graphic tee, lean frame | 1.79m | male |
| woman | Rust embroidered tee, fitted young woman | 1.67m | female |
| vera | Blue-grey blouse, tailored trousers, sculpted bob | 1.74m | female |
| mara | Teal floral shirt, shorts, natural hair knot | 1.70m | female |
| ruth | Sage patterned knit, shorter older woman | 1.60m | female |

## Art provenance and mesh method

[bind_wardrobe.py](tools/characters/bind_wardrobe.py) selects original strip-
section garment recipes from the owner's local basemesh project. This cook
uses local wardrobe refinements on top of `e84dc9826c69866880f060cef8ddb5122b3e9464`;
that project contains its own editable cages, saved head UVs, procedural head
shape keys, fit profiles, painted wardrobe sheets and `src/garment_rig.py`.
Do not replace it with a GTA asset or the separate local GTA study/training
project. No Blender is invoked by this workflow.

The female silhouettes use a continuous pelvis/waist/chest/neck/jaw
fit field on the actual original mesh vertices, not a rescaled male texture.
Hair is actual low-poly mesh: rounded crop, closed bob shell or compact
closed knot. The male casual cast also varies body girth and muscularity
using existing authored fit profiles. The three story-critical frames are
kept unchanged. All twelve costumes retain the same skinning bind and UV
continuity after deformation. All texture seams are padded in the final
single atlas; normals smooth over UV-split vertices.

New female head and garment paintings are original ImageGen diffuse artwork
prepared directly in the existing UV layout, not projected portraits. The
head sheet contains four independent flattened face cells, selected and
registered to actual pupil/nostril/lip geometry with a separate hair-only
crown patch. The four garment pairs are directly painted front/back squares
using the original `tees`, `shirts`, `shirts-short`, `tees-long` square
UV templates; the photographic skin colour is matched to the head edges.
Compact original source art: `women-face-atlas.jpg`, `women-top-atlas.jpg`.
Their source and exact prompts are recorded in [ART.md](tools/characters/ART.md).

The runtime has one `Body` mesh and one sRGB `Body.jpg` per USDZ. The
player uses a 512 × 512 atlas and each civilian uses a 256 × 256 atlas.
[HPeople](cgame/HPeople.m) shares the source rig, motion library and cloth
mask for each appearance. A dye variant has one material and geometry
recipe. All actors with that variant bind the same mesh to their own
bones, pose, animation clock and blend weights. The former 1024² stock
player master is retained in the external original-art archive. The
[bounded replay](tools/characters/derive-stock-player-raster.py) keeps its
exact authored geometry, skin and UVs, using Pillow 11.3.0 and the official
OpenUSD 25.11 USDZ writer. It preserves the same package member order,
64-byte data alignment and resolved material atlas. Only the pixel density
changes. Long trouser cuffs join the shoes, and
baggy jeans taper at knees. The hands retain a single finger pad and separate
thumb; silhouettes and skin weight joins are original authored geometry.
All near meshes are 3,092–3,584 triangles (player 3,428). No extra runtime
material or extra texture allocation was added for hair. The twelve models
and 39 motion archives total 5.32 MB on disk, including the bench and
vehicle entry/exit takes. The renderer bounds active character count and
culls or pauses distant rigs; no separate source or preview mesh is shipped.

## Night clerk

The [night clerk](art/characters/clerk/clerk.glb) is a standalone character
outside the shipped cast. The GLB opens in a relaxed stance. Clear the
joint rotations for a T-pose before retargeting. Its 29 `mixamorig:` joints
include a three-part spine, toe pivots and a two-joint finger pad per hand.
The [USDZ](art/characters/clerk/clerk.usdz) uses the native 38-joint bind
from the packaged male idle clip. Both exports share one 1,532-triangle
mesh and use at most two influences per vertex. Motion clips stay separate.

Edit the [64 × 64 indexed PNG](art/characters/clerk/clerk.png) at native
resolution. Keep nearest filtering for crisp pixels. The GLB sets this on
its sampler. USD viewers choose their own filtering. The [mesh source](tools/characters/cook-clerk.py)
expresses sections in centimetres and UVs in pixels from the top left.
The shirt occupies the top 26 rows, the face begins at row 26, and the
trousers and shoes start at row 42. Small solid facets sample texel centres.

From the game directory, use Python with NumPy and Pillow plus Apple's
`usdcat` and `usdzip` to rebuild and check both exports.

```sh
python3 -B tools/characters/cook-clerk.py
python3 -B tests/check-clerk.py
```

## Motion provenance and timing

Seven previously approved Adobe Mixamo takes are converted offline by
[mixamo_motion.py](tools/characters/mixamo_motion.py), keeping the original
sampled segment directions and correcting only the bind axes and sole height
for our shared rig. The source catalogue and local-cache hash/recovery
instructions are [here](tools/characters/mixamo/README.md). Adobe permits
royalty-free motion use in video games; these are not CC0 source files. The
current cook never loads San Andreas motion caches. The old male `run-civi`
track and SA cache reader are superseded and removed from the current tree.

Male idle/walk/run use Catwalk Idle 01, Walking and Standard Run. Female
idle/walk/run use the previously chosen Female Idle, Unarmed Walk Forward
(neutral catalogue title, selected as the female walk), and female Jogging.
The approved Unarmed Jump remains a 30 Hz one-shot on the player; physics
provides the gameplay ballistic rise. The punch is an original authored
procedural action. The seated and whole entry/exit poses are independently
authored analytic IK from the actual original Harbor cabin, side-door pull
and original bind rig ([original_doors.py](tools/characters/original_doors.py)).
The fitted front cushion and footwell are physically distinct from the
existing chassis/physics seat datum. Four seated reach families cover
normal, low-roof, short-wheelbase and cab-over bodies. Six entry families
include separate normal/short raised-chassis step approaches. Driver hands reach
the measured steering rim, passenger hands rest on the lap. The cast
catalogue is derived from actual skinned head/roof and hand/rim geometry.
Seat-to-door transitions reset rather than blend across externally
rotated frames. Exit samples the identical entry clip backwards; no
duplicate reversed animation assets are shipped.

The motion catalogue stores measured flat-stance toe speeds and phase
on the converted skeleton, not the original source-character stride length.
At reference rig scale: male walk ~1.07m/s/run ~4.42m/s; female walk ~1.00m/s/
jog ~1.98m/s. The female jog has three sampled strides. `HMotionSet` selects
the appropriate family from each appearance; the shared character timeline clocks and phase-matches the selected walk/run
streams. Both independently authored USD and explicitly selected external
exact-offset characters use the same semantic actions, simulation time,
travelled root distance and stance phase. Per-character idles are staggered
by stable identity, not a second wall clock. Brief stops retain the current
gait phase with no fabricated travel; a real stand settles through one
ordinary blend window. No bind A/T-pose is presented between animations.

## Original player doors and cabin fit

The retired whole entry/exit takes historically derived from the owner's
local PoliceQuest MD2 track, with unclear license. They are superseded in
the current package by independently authored original rig motion. Neither
the retired cooker nor source-derived door assets are used. Do not copy
source-game motions into the current pipeline.

The vehicle cooker records measured physical cushion, footwell, steering
rim, exact moving side relief pull and interior liner handholds. These
are taken from our own fitted mesh and paint coordinates. The shared
kinematic path walks around the actual open edge, transfers grip to the
liner, steps over the rocker, and turns hips before torso to clear the
pillar. Both sides preserve 36/48 frames and contact 21/46; the last right
frame is the same seated character at the driver seat. The original
physics seat datum, hinges, chassis lift and collision footprint are
unchanged; only visual seating uses the separately measured cushion.
Both fitted entry paths explicitly terminate at the exact same model seat
datum to avoid float cancellation in the cross-seat blend.

The native Mac cook using the original vehicle Python/Pillow environment
reproduced all eleven existing exterior mesh buffers and shade/detail
files byte exactly, plus the same wheel, hinge and physics datums. The
cushion/footwell corrections add sixteen near triangles to each car.
The twenty original native vehicle takes total 777,214 bytes, including
four shared static driver and passenger posture pairs; compared with the
prior six vehicle takes this adds 533,468 bytes. All twelve character
meshes and eight approved locomotion/punch clips remain byte-identical.
The actual fitted CPU skin proof found nominal dynamic roof margin
17–156 mm across eleven cars and maximum driver knuckle/rim discrepancy
33 mm. The small cast table is a result of these checks (104 safe
civilian driver/model combinations). Minor fixed limb/sill contacts around Marlin/Coral and the Muelle
high threshold remain visual review items; the source proof does not claim collision-free cloth/hand physics.

## Cook and test

Run with Python 3.10+ and NumPy/Pillow, Apple's `usdcat`/`usdzip`, the original
local basemesh assets, and the approved local Mixamo source cache.

```sh
game=games/harbor-district
base="$HOME/Desktop/basemesh"
python3 -B "$game/tools/characters/cook-wardrobe.py" --basemesh "$base" "$game/data/people"
python3 -B "$game/tests/check-wardrobe.py" --basemesh "$base"
"$game/tests/check.sh" simulation district
```

With `--motions-only` the cooker preserves mesh files. The original
door cooker now always regenerates all independent entry/seat families
from current cooked vehicle attachments. To recook only those motions
without altering any wardrobe or Mixamo asset:

```sh
python3 -B "$game/tools/characters/original_doors.py" --basemesh "$base" \
  --vehicles "$game/data/vehicles" "$game/data/people"
```

Regenerate actual vehicle geometry first if cabin geometry changes. The
cooker removes obsolete exit assets, and the independently calculated
fit catalogue must match every current vehicle before the game loads.

The package test checks exact rig signatures, atlas counts, finite geometry,
triangles, seam weights, source conversion, separate motion families,
planted soles, measured seat/door contact, exact mirrored final poses, and the actual cast/roof/rim fit catalogue. The native
review renders actual runtime SceneKit models: `check-people-render.sh
<output-directory> --cast`, or use the isolated review entry point. Keep
comparison renders outside version control.

### Native articulation review

```sh
make -j4 -f games/harbor-district/tests/Checks.mk review=DoorMotionReview     build/HarborChecks/Reviews/DoorMotionReview/review
build/HarborChecks/Reviews/DoorMotionReview/review build/HarborDoorMotionReview
```

This uses the actual native vehicle material/panel and skinned person
renderers, not generated concept images. The comparison samples both
sides of all eleven fitted vehicles; it renders a second presentation
frame after seeking rather than comparing stale scene transforms. The
actual Mac review matched 110 entry/reverse samples to within 1 micron
and final seated joints exactly. It captures six representative car
bodies at five matched keys per side. The existing native player and
player-grade checks also covered the physical door path blockers, exact
seat join, exit suspension, and stacked-level entry; district/civilian
vehicle tests passed against the actual cooked map. Review images stay
under ignored build output.

Vehicle paint, wheel disc, livery and wear are a versioned deterministic
choice of the actual vehicle identity and style. Cold story resume preserves
that identity; the renderer must not use process entropy to repaint it.
`VehicleFinishReview` exercises the real model lineup in separate processes;
its finish rows must match byte for byte while retaining palette variety.
A cosmetic fleet livery is not an authoritative public-service role.

## Explicit owner-local character preview (macOS only)

See the game-independent [shared animation contract](../../sources/skeletal/CHARACTER_MOTION.md).

The release package above remains independently authored. A local development
app can optionally select a checksum-pinned character pack supplied by its
owner. The normal renderer and world use the same logical player, resident,
authored walker, crew and vehicle-occupant identities and actions; there is
no separate screenshot renderer, no agenda-only selection and no automatic
swap to the release mesh during another action. This explicit preview is not
part of the iOS/tvOS or public package. Source-game meshes, textures, bind
matrices, weights and authored clip keys remain outside Git and the bundle.
Only use local assets for which the owner has access and appropriate rights.

`tools/characters/stage_local_character_pack.py` takes an explicit JSON
staging plan (`schema: 1`, `privateLocalOnly: true`) with:

- `rigs`: stable key → `{path, sha256, family}` for one ordered hierarchy,
  bind-world stream and shared clips for each compatible family.
- `profiles`: stable key → `{path, sha256, rig, height, doubleSided, motionSet?}` for
  visible indexed position/normal influence records, UVs and materials. The
  named hierarchy and bind signature must match the selected shared rig.
- `appearances`: every existing cast key **and** `player` → `{family,
  variants, actionSet?}`. The logical cast, height and actual wardrobe
  variant selection stay with the world; optional action sets explicitly
  select physical contact calibration, rather than a different model.

The output must be a new owner-local directory outside every Git checkout.
The staging tool verifies input hashes and strips duplicate per-model pose
witnesses. The runtime verifies all output SHA256s, ordered hierarchies,
source bind signatures, stream dimensions, triangle indices, material and
clip contracts, and requires complete action coverage for the existing cast.
A malformed or incomplete explicitly enabled pack is rejected before the
renderer can replace actors. A `comparisonOnly` pack deliberately lacks some
special actions and is for matched source controls, not a playable release.
The runtime rejects it unless the isolated review explicitly sets
`HARBOR_CHARACTER_COMPARISON_ONLY=1`.

Each shared rig's property list stores `names`, `parents`, `bindWorld`
(column-major float64 affine matrices) and a `clips` dictionary. Clip records
carry exact named-source sample worlds (`frames`), explicitly declared `fps`,
`duration`, `loop`, and provenance. The optional shared `motionSets` table
selects whole ordinary source clips by an explicitly declared physical
outfit family (for example a different authored resting stance for a fitted
coat). These sets do not alter joints or vary by logical actor identity.
Gait records declare measured
`distanceMetresPerCycle`, `stancePhase`, `contactPhases` and optional
`stridesPerClip`; the grip/arm keys themselves are not rewritten.
`stance_metadata.py` derives those distances and contacts from actual low
sole support at source scale. Exact keys are sampled without changing their
bytes; between keys the runtime interpolates parent-local rotations and
translations. Per-influence position and normal offsets remain separate
(they are not silently converted to a common bind vertex). An optional
finite ground-action `groundBlendInEnd`/`groundBlendOutSeconds` bounds the
transition before its declared physical event; independently authored doors
and seated anchors never blend across different coordinate frames.

Stage and then select the manifest explicitly (normal app, no new game data):

```sh
python3 tools/characters/stage_local_character_pack.py \
  "$OWNER_LOCAL_PLAN" "$NEW_OWNER_LOCAL_FOLDER"
GAME=harbor-district ./build.sh
open -n build/HarborDistrict.app --args -HarborCharacterPack "$NEW_OWNER_LOCAL_FOLDER/manifest.json"
```

Leaving the argument/environment unset selects the independent release cast.
An explicitly enabled local preview uses the separate
`HarborDistrictLocalCharacterPreviews/<bundle identifier>/` checkpoint directory
in Application Support, even with the release app's bundle identifier. It is
validated before restore; an invalid or redirected location is rejected rather
than using normal storage. Release checkpoints keep their existing paths. Use a
unique bundle identity and never overwrite an existing user installation. `HARBOR_LOCAL_CHARACTER_PACK`
is an equivalent explicit environment option for native tests.

Native generic tests (no source-game payload) and private replay entry points:

```sh
make -f games/harbor-district/tests/Checks.mk character-actions character-animation
python3 -m unittest discover -s tools/characters -p 'test_stance_metadata.py'
python3 -m unittest discover -s tools/characters -p 'test_stage_local_character_pack.py'
make -f games/harbor-district/tests/Checks.mk review=CharacterPackReview \
  build/HarborChecks/Reviews/CharacterPackReview/review
```

`CharacterPackReview` validates the same explicit pack as the game and
streams native exact-offset positions/normals plus full world matrices for
every original key and adjacent half-frame for an independent owner-local
oracle. `CharacterWorldReview` exercises real `HSession` controls and records
stable actors, actual pose phases/blends, root transforms and native
screenshots. Neither test knows a particular source skeleton or contains
retail data. Keep all private packets, comparison images and media outside
the checkout and never publish them with the distributable asset build.

### Harbor BaseMesh roster

The [Harbor cooker](tools/characters/basepack/cook.py) builds an optional
macOS roster from the owner's authorized BaseMesh workspace. Clay is the
player, Ocean represents Ward and Blazer represents Pike. The 22 non-player
profiles form the street cast. Story identifiers, mission state and the
release wardrobe do not depend on these private assets.

Run these commands from the repository root with uv, the BaseMesh toolchain
and a new destination outside every checkout. The output parent must exist.
Set `BASEMESH_ROOT` to override `~/Desktop/basemesh`. Set `BASEMESH_BUILD`
only to reuse a completed native export. Without it, the cooker builds in a
temporary directory. Both paths verify every recipe, source head, bind,
material, atlas, skin and action before installation.

```sh
checks=games/harbor-district/tests/Checks.mk
make -f "$checks" basemesh-tests
make -f "$checks" basemesh-pack HARBOR_PACK_OUTPUT="$NEW_OWNER_LOCAL_FOLDER"
python3 tools/characters/verify_pack.py --folder "$NEW_OWNER_LOCAL_FOLDER"
make -f "$checks" character-pack-check HARBOR_LOCAL_CHARACTER_PACK="$NEW_OWNER_LOCAL_FOLDER/manifest.json"
```

Select the resulting manifest with the same explicit launch argument above.
Do not run the generic stage a second time. This format adds a `harbor`
catalog to the shared compact pack. The simulation reads roles, family
locomotion, bench paths and cabin assignments. Each scene checks the same
manifest digest and owns its draw resources. A hidden actor can advance its
timeline with no node or vertex stream. Reopening restores its current pose.
The independent release cast and earlier preview packs remain usable.

- Edit the body, face, clothing and weights in BaseMesh. Use its shared section
  loops for seams and its native family bind for both the skin and the actions.
- In BaseMesh's `config/wardrobe.json`, `headScale` applies to the skull and
  rigid headwear together. A group can specify `headScale` of 1 to keep the
  authored dimensions. Other groups inherit the wardrobe scale.
- A group with multiple head meshes maps each profile to a BaseMesh head ID
  in `heads`. The importer checks the receipt against that source's digest
  before portrait and skull variations. Profiles without a mapping share
  their family's default head. An incomplete mapping fails the build.
- The female group uses WFYRI for Patrol, Rose and Sage and WFYJG for
  Island and Ivory. Both use the original dimensions (`headScale` of 1)
  and the Harbor portrait atlas. Store the prepared `wfyri.plist` and
  `wfyjg.plist` meshes in BaseMesh's local `.local/harbor-district/heads/`
  directory alongside `male.plist`.
- Count the complete outfit including hair, hands, shoes and accessories. The
  limit is 1,500 triangles and three normalized nonzero weights per vertex.
  Use rigid regions and two influences at joints where the shape permits.
- Keep one embedded 256 × 256 atlas per profile. Keep seam duplicates
  coincident and identically weighted. Preserve alpha on overlays.

The [bench fitter](tools/characters/basepack/bench.py) transfers the credited
capture below onto the native family skeletons. It checks full skin triangles
at 120 Hz, foot and seat support, motion continuity and loop seams with a
0.5 mm allowance for compact track error. It shares a take only across
compatible profiles. The [car fitter](tools/characters/basepack/fit_vehicle_cast.py)
samples both entry paths, roof clearance and the grip at the steering wheel.
Rebuild the pack after editing a cabin, bench, profile or action. The existing
release seat corrections apply only to the release-sized poses.

## Public seating

[Real public bench visits](BENCH_SEATING.md) use the separately licensed HOLD chair capture
retargeted onto this existing cast and fitted to the actual physical city furniture.
