# Harbor District characters

The player and thirteen civilian appearances use the original section-based
basemesh, authored garments, fictional ImageGen skin/cloth paintings, and a
shared 38-joint skinned rig. Pike continues to use `street`, Ward `local`.
The original ten appearance keys are retained. The ambient cast also includes
`mara`, `ruth`, `otis` and `inez`. [cast_design.py](tools/characters/cast_design.py) is the source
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
| otis | Dockworker in a gold jacket, watch cap and cargo trousers | 1.79m | male |
| inez | Ferry crew in a teal tee, red neckerchief and radio belt | 1.71m | female |

## Art provenance and mesh method

[bind_wardrobe.py](tools/characters/bind_wardrobe.py) selects original strip-
section garment recipes from the owner's local basemesh project. This cook
uses local wardrobe refinements on top of `e84dc9826c69866880f060cef8ddb5122b3e9464`;
that project contains its own editable cages, saved head UVs, procedural head
shape keys, fit profiles, painted wardrobe sheets and `src/garment_rig.py`.
Do not replace it with a GTA asset or the separate local GTA study/training
project. The wardrobe cooker runs without Blender.

Otis uses the heavy crew-neck body from `hoodie`. A neutral Blender
turnaround of that mesh guided the ImageGen design. The original UV sheet
and the design guided the [painted atlas](tools/characters/otis.jpg).
The [fitting recipe](tools/characters/otis.py) used in Blender also runs in
the wardrobe cooker. It shapes the beard and waistband, removes the hidden
crown and adds a knit cap, standing collar and cargo pockets. Otis uses
at most three normalized joint influences per vertex. His cap follows the
head rigidly and his pockets follow the thigh and pelvis.

Inez uses the `woman` tee and trouser mesh. Its neutral Blender turnaround
and UV layout guided the ImageGen concept and [painted atlas](tools/characters/inez.jpg).
Her [fitting recipe](tools/characters/inez.py) shapes the face and fits the
ponytail, earrings, neckerchief and radio to the head, neck and pelvis.
The Blender scene and game use the same 38 joints. The 3,648 triangles
include all accessories in a single mesh and material.

The female silhouettes use a continuous pelvis/waist/chest/neck/jaw
fit field on the actual original mesh vertices, not a rescaled male texture.
Hair is actual low-poly mesh: rounded crop, closed bob shell or compact
closed knot. The male casual cast also varies body girth and muscularity
using existing authored fit profiles. The three story-critical frames are
kept unchanged. All fourteen costumes share a bind pose. The exporter
keeps up to three normalized influences per vertex across UV seams.
The fourth USD slot is zero padding. The cooker measures each sleeve
at the middle of the upper arm. It recenters recessed sleeves, tapers the
adjustment toward the wrist and removes hidden skin under the shoulder
caps. The atlas has padded seams and normals smooth over UV splits.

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
All near meshes are 3,078–3,764 triangles (player 3,414). No extra runtime
material or extra texture allocation was added for hair. The fourteen models
and 28 cooked clips total about 5.2 MB, including all animations and
vehicle entry/exit tracks. The renderer bounds active character count and
culls or pauses distant rigs; no separate source or preview mesh is shipped.

## Motion provenance and timing

[mixamo_motion.py](tools/characters/mixamo_motion.py) converts seven approved
Adobe Mixamo takes offline onto the shared rig. It transfers segment
directions, fits each walk to its wardrobe and grounds the cooked shoe soles.
The source catalogue and local-cache hash/recovery
instructions are [here](tools/characters/mixamo/README.md). Adobe permits
royalty-free motion use in video games; these are not CC0 source files. The
current cook never loads San Andreas motion caches. The old male `run-civi`
track and SA cache reader are superseded and removed from the current tree.

The male family uses Catwalk Idle 01, Walking and Standard Run. The
female family uses Female Idle, Unarmed Walk Forward and Jogging.
[walk_posture.py](tools/characters/walk_posture.py) fits the crouched take
to the standing posture of Female Idle. It transfers the relaxed elbow
bend and shoulder height, then fits the knees to narrower foot tracks.
Both tracks retain their original forward and vertical travel, foot roll
and contact timing. The 41-frame female loop preserves its own pelvis
sway and shoulder motion. The male loop runs for 37 frames.

[arm_clearance.py](tools/characters/arm_clearance.py) fits each family's
arm swing against the clothed meshes in that family. All adjustments are
baked offline into the two walk clips. Actors keep their own stride phase.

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
At reference rig scale the male family walks at ~1.07 m/s and runs at
~4.42 m/s. The female family walks at ~1.00 m/s and jogs at ~1.98 m/s.
The jog has three strides.
`HMotionSet` selects each appearance’s family. HPeople independently clocks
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
prior six vehicle takes this adds 533,468 bytes. The vehicle change preserved the
twelve original character meshes and eight locomotion and punch clips.
The actual fitted CPU skin proof found nominal dynamic roof margin
17–156 mm across eleven cars and maximum driver knuckle/rim discrepancy
33 mm. The small cast table is a result of these checks (120 safe
civilian driver/model combinations, including seven for Otis and nine for Inez).
Minor fixed limb/sill contacts around Marlin/Coral and the Muelle high threshold remain visual review items; the source proof does not claim collision-free cloth/hand physics.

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
triangles, seam weights, sleeve alignment, source conversion, walk stance, elbow bend, arm clearance,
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
