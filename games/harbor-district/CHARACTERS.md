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
and fourteen cooked clips total about 4 MB, including all animations and
vehicle entry/exit tracks. The renderer bounds active character count and
culls or pauses distant rigs; no separate source or preview mesh is shipped.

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
procedural action. The one-frame `seat-driver`/`seat-passenger` poses are
original analytic two-link IK from actual Harbor cabin and steering geometry
([seated_pose.py](tools/characters/seated_pose.py)), not copied from another
source game. Driver hands reach the actual wheel and soles are level; the
passenger's hands rest on the lap. Height-based cabin clearance is applied by
vehicle art. A seat-to-door transition resets rather than blends across the
externally rotated frame.

The motion catalogue stores measured flat-stance toe speeds and phase
on the converted skeleton, not the original source-character stride length.
At reference rig scale: male walk ~1.07m/s/run ~4.42m/s; female walk ~1.00m/s/
jog ~1.98m/s. The female jog has three sampled strides. `HMotionSet` selects
the appropriate family from each appearance; HPeople independently clocks
and phase-matches the selected walk/run streams. Per-character idles and
locomotion phases are staggered, and no bind A/T-pose is presented between
animations.

## Existing player doors (separate provenance)

Existing player car entry/exit tracks remain byte-for-byte unchanged. Their
historical source is the owner's local `PoliceQuest` revision `ecfcaee`
MD2 `getin` track, resampled/retargeted by the older
[cook-car-entry.py](tools/characters/cook-car-entry.py). No licence statement
was present in that local project during this audit; do not describe these
old derived takes as Mixamo, CC0, or newly generated original animation.
The new static NPC seat poses are entirely independently authored. Replacing
or separately clearing the existing whole door track is a distinct follow-up;
the mirrored paired entry/exit timing and mission compatibility are preserved
in the meantime. Do not import more source-game door data.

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

With `--motions-only` the cooker preserves mesh files. The existing cooked
player door tracks are retained unless explicitly supplying `--policequest`;
when cooking into a new output directory, copy those already-cooked tracks
and their timing JSON files from the current game package. Do not distribute
or regenerate unverified source material as part of routine build.

The package test checks exact rig signatures, atlas counts, finite geometry,
triangles, seam weights, source conversion, separate motion families,
planted soles, seat contact and unchanged mirrored old doors. The native
review renders actual runtime SceneKit models: `check-people-render.sh
<output-directory> --cast`, or use the isolated review entry point. Keep
comparison renders outside version control.
