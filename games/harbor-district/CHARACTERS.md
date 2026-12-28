# Harbor District characters

The player and eleven civilian appearances use the original section-based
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
player is 1024²; civilians are 512². Long trouser cuffs join the shoes, and
baggy jeans taper at knees. The hands retain a single finger pad and separate
thumb; silhouettes and skin weight joins are original authored geometry.
All near meshes are 3,092–3,584 triangles (player 3,428). No extra runtime
material or extra texture allocation was added for hair. The twelve models
and 28 cooked clips total about 4.7 MB, including all animations and
vehicle entry/exit tracks. The renderer bounds active character count and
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
the appropriate family from each appearance; HPeople independently clocks
and phase-matches the selected walk/run streams. Per-character idles and
locomotion phases are staggered, and no bind A/T-pose is presented between
animations.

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
