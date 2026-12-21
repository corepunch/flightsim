# Harbor District characters

[HPeople](cgame/HPeople.m) loads four P2 appearances from `data/people`.
All use the same 65-joint Mixamo skeleton. The appearance names also select
the height, motion set and player actions, so keep them stable.

| Appearance | Source GLB (Harbor-P2-) | Triangles | Height | Motion |
| --- | --- | ---: | ---: | --- |
| player | Mechanic.glb | 1,782 | 1.79 m | Male with player idle, jump and vehicle actions |
| street | Courier.glb | 2,000 | 1.83 m | Male |
| woman | Local.glb | 1,848 | 1.67 m | Female |
| local | TowDriver.glb | 1,966 | 1.74 m | Male |

## Tripo P2 workflow

Use **one front image per character** for the geometry. Tripo Studio made
the base meshes. The faces, hair, lettering and garment seams in the game
come from a separate 2K texture bake. Harbor supplies the skeleton. If you
already have the four finished GLBs, skip to [Cook and test](#cook-and-test).

### Draw the reference

Make a 1024 × 1536 portrait PNG. Give the character nearly the full height
of the frame, with a narrow white margin above the hair and below the soles.
Keep the camera level and the face looking straight ahead. Check for daylight
between each hand and thigh, between sleeves and ribs, and between shoes.
Overlaps in this view can become welded surfaces in the mesh.

Use this reconstructed prompt for the concept artist or image generator.
Substitute a specific build, face, outfit and palette in the first sentence.

> Draw one original adult harbor district [role] with [defining features].
> Full body, straight front view, neutral expression, relaxed A-pose, straight
> elbows, open hands with visible thumbs, feet shoulder-width apart. Give the
> figure believable adult proportions and a distinctive silhouette like an
> early-2000s urban action game. Define the brow, eye sockets, nose, jaw,
> hair mass, cuffs and shoes with clear planes. Paint the eyes, hair strands,
> fabric grain, wear and stitching in color. Soft even light, white background.
> Keep both hands and the entire shoes visible. Omit props, cast shadows,
> labels, inset portraits and additional views.

For the mechanic, use close-cropped dark hair, a narrow moustache, an open
navy work shirt with a cream and orange stripe, a light undershirt, black
work trousers and worn trainers. The stripe helps check shoulder alignment.
For the courier, keep the yellow jersey's **27** legible on both sides.

### Generate the mesh in Studio

1. In [Tripo Studio](https://studio.tripo3d.ai/workspace/generate), open
   **Model → Smart Mesh**. Choose **P2.0** and upload the individual front PNG.
2. Open **Topology → Quad**. For a first trial, set **Polycount** near
   **1,000** in quad mode. This is a starting estimate from the exports.
   The saved jobs did not expose the original slider value.
3. Use **Private** and **one generation**. Check the quoted cost before
   generating. Export the untextured **FBX** with its original face layout.
   Keep the source image, job ID, settings and FBX together outside the app.
4. Inspect the wireframe and count triangles before committing to the bake.
   Aim for **1,500–2,000 triangles after repair**. Count each quad twice and
   each triangle once. For an n-sided face, count n − 2. A second generation
   can produce different topology even with the same reference.

| Appearance | FBX quads | FBX triangles | Triangulated total | Game triangles |
| --- | ---: | ---: | ---: | ---: |
| player | 786 | 262 | 1,834 | 1,782 |
| street | 792 | 422 | 2,006 | 2,000 |
| woman | 756 | 381 | 1,893 | 1,848 |
| local | 846 | 268 | 1,960 | 1,966 |

Keep edges around the eyes, lips, jaw, shoulder caps, elbows and knees.
Remove hidden caps and bridge matching open loops before reducing broad
panels. The mechanic needed the shirt, arms and trousers joined. The courier
needed three short edge collapses. Closing holes on the tow driver added
six triangles. Check for one closed body, consistent winding and no
self-intersections in the bind pose.

### Bake the detail locally

The following steps describe the separate art pass that produced the input
GLBs. The repository cooker starts **after** this pass.

1. Draw a matching 1024 × 1536 rear view from the approved front. Preserve
   the pose, proportions, hem heights and shoe positions. Keep asymmetrical
   details on the same anatomical side. Draw a close profile of the head
   and a second profile when the haircut differs across sides.
2. Unwrap the repaired mesh. For this cast the initial projection used a
   62° angle limit. Fix inverted or collapsed UV triangles. Scale islands
   for the top 15% of the body by **1.72× in each UV axis** before repacking.
   Pack the atlas with a **0.0032** fractional margin. This gives the face
   more texture space without adding geometry.
3. Project the front and rear onto their respective visible surfaces. Align
   crown, eyes, chin, belt and soles before blending at the sides. Sample
   the eyes, brows and mouth from the front. Fade into the profile across
   the cheek and use the profile alone for the exposed ear.
4. Check both profiles and a three-quarter view. The woman's temple streak
   came from overlapping projections. Mask the front ear out, use the
   separate hair view on the covered side and mask the underside of the
   chin from the face. Trace the neckline and armhole trim on the surface.
   Keep the hand projection off the denim.
5. Grow edge colors into empty texels only. The final pass used 28 dilation
   steps and a **2048 × 2048 sRGB JPEG** at quality **0.955**. Embed that
   single atlas in a Y-up GLB with one untransformed mesh node, one triangle
   primitive and non-interleaved position and UV buffers. Leave it in A-pose.

For a new generation, remeasure the landmarks in
[p2_cast.py](tools/characters/p2_cast.py) and record the actual approved
triangle totals in [the package test](tests/check-mixamo-package.py).
Check for skin pulling at the collar and clipping between sleeves and torso
in idle, walk and run. A passing package test cannot catch every contact.

## Modeling checklist

- Keep the four textured GLBs outside the app. Each contains one Y-up
  A-pose mesh, one UV set and a 2048 × 2048 sRGB JPEG. The cooker embeds
  this texture unchanged as `Body.jpg` and converts the UV origin for USD.
- Set shoulder, elbow, wrist, fingertip, underarm, crotch and ankle landmarks
  in [p2_cast.py](tools/characters/p2_cast.py) for each new body. The fitter
  straightens the legs, opens the arms into the shared T-pose and relaxes
  the shoulder triangles. Tune sleeve allowance and clearance for broad
  clothing. The rig stays fixed and the actor scales uniformly in game.
- Compute smooth normals and skin weights on welded positions, then restore
  the original UV splits. Each vertex takes up to four influences. Joined
  fingers use the middle finger chain with a separate weight for the thumb.
- Check shoulder and hip clearance, knee folds, wrists and toes in motion.
  Inspect hair and collar seams in profile. Check the player's grip and
  footwell clearance when entering from either side.

## Cook and test

Use Python 3.10 or later with NumPy, SciPy, Pillow and `usd-core`. Supply
the four source GLBs above with the full filename prefix. A mesh-only bake
reads the canonical skeleton from `mixamo-idle-male.usdz` and leaves the
animation bank untouched. Run from the repository root.

```sh
game=games/harbor-district
python3 -B "$game/tools/characters/cook-mixamo-cast.py" --meshes-only --cast /path/to/glbs "$game/data/people"
python3 -B "$game/tests/check-mixamo-package.py"
```

The validator checks geometry, UVs, texture sizes, seam weights, limb
influences, the pinned rig and all twelve clips. For a requested review
on macOS, run `games/harbor-district/tests/check-people-render.sh /path/to/review-directory`.
The [previous character art guide](art/character-portraits/README.md)
documents the earlier procedural bodies and their separate UV patterns.

## Motion exports

For a complete export, supply the BVH directory before the output path, keep
`--cast` and omit `--meshes-only`. Put all six BVHs and
`Unarmed_Jump.glb` in the input directory and use an empty staging directory
for output. Copy the four car takes and two car JSON files into staging
before validating. Use `--motions-only` to refresh just the Mixamo takes.

The cooker takes the bind skeleton from `idle-male.bvh`. Select X Bot in
Mixamo and check the description under the thumbnail. Use the
[Walking](https://www.mixamo.com/#/?page=1&type=Motion%2CMotionPack&query=male%20walk)
result described as **Male Standard Walk** and the
[Idle](https://www.mixamo.com/#/?page=1&type=Motion%2CMotionPack&query=female%20idle)
result described as **Female Idle**. For the male run, select **Standard Run**
with the description **Standard Running**. Leave **In Place** unchecked. The
cooker measures horizontal travel in metres per second before removing it and
writes each take's pace, stride count, and first left mid-stance to
`motions.json`. Mid-stance is the frame where the planted ankle passes under
the hip. The female jog has three strides per loop, while the other moving
takes have one each. Walk and run players share a stride phase during a
handoff, even when a second input interrupts the fade.

Package validation requires identical joint paths, bind
matrices, and rest transforms in all four meshes and every assigned clip. Use
the same canonical Mixamo character/export skeleton for new clips. The cooker rejects mismatched source bones or
offsets. It converts source coordinates and units and removes net horizontal
travel. The remaining hip motion preserves the sway and acceleration within
each stride. The player idle adds 12 degrees of outward rotation to each upper arm
in shoulder space. The other tracks retain their original rotations and
vertical motion. [HPeople](cgame/HPeople.m)
caches each clip once. The engine [skeletal API](../../sources/skeletal/Skeletal.h)
clones a rig and creates a separate player for each actor. On-foot playback follows displacement accepted by
collisions, without foot IK. The live host advances render time while
SceneKit `sceneTime` stays at zero. Idle uses its player clock. Movement
players sample explicit time offsets derived from accepted speed and elapsed
simulation time. During a transition, active clips keep distinct keys and
their weights sum to one. When a new action interrupts a fade, `SkeletalPlayer`
starts the next blend from the current weights to keep the rest pose hidden. The render test samples every frame of
complete and interrupted idle/walk/run handoffs. It also checks forward drift
during left mid-stance at 1.1, 1.65, 4.5, and 6.5 m/s on a straight path. These
samples do not measure turns or uneven terrain.

### Player jump

The [Mixamo Unarmed Jump X Bot export](https://github.com/MisterYI/deevid-mixamo-assets/blob/main/anim/Unarmed_Jump.glb)
is an animation-only GLB with 57 samples at 24 Hz. Its SHA-256 is
`ed60872d512e21261704c158509576303fc27b1b99c61ab2c7a3eb3c4c2429ff`.
The cooker converts the oriented glTF joints to the shared bind axes,
checks the offsets and trims the take to 28 poses at 30 Hz. It keeps all
airborne poses and shortens the grounded preparation and recovery.

`Pedestrian.Jump` supplies the 40 cm rise between samples 5 and 20.
The cooker subtracts that arc from the hip track so the crouch and tuck
play on top of it. The player can steer during the 0.9 second action.
Ground obstacles still block travel. The renderer samples the take once
using simulation time and blends into the current gait after landing.

## Mixamo sources

Adobe's [Mixamo FAQ](https://helpx.adobe.com/creative-cloud/faq/mixamo-faq.html)
allows animation use in games. The original Harbor art and licensed Adobe
motion remain separate. Raw GLB, FBX and intermediate BVH files stay outside
the bundle. The six looping FBX exports use **without skin**, **30 fps**,
and **no keyframe reduction**.

| Slot | Mixamo clip | Frames | FBX SHA-256 |
| --- | --- | ---: | --- |
| Woman idle | Idle (catalog Female Idle) | 301 | `3cfd8781af35e549a0e756c8538ccaefea17e226a490d99b5f942e2ae7a3405b` |
| Men walk | Walking (catalog Male Standard Walk) | 38 | `7653cc134e6360ad85696b8af5a16390bf310321bea7609f14acf4c38b87dd80` |
| Men run | Standard Run (catalog Standard Running) | 23 | `ead259ce63a8884ea5c2a87fb29d67a7e8983f966c421a94c7e941cd6ef56531` |
| Woman walk | Unarmed Walk Forward | 42 | `282d63083e901a4c0d1832c60d4630d307438bfdcc61af36ee957a58333b3dc0` |
| Woman jog | Jogging | 78 | `2459c444a118e8f503776e9b8f53664f85fe741d7afc66eed3688190fa103258` |
| Men idle | Catwalk Idle 01 (catalog: Male Standing Idle 01) | 134 | `3397335bc8d752fdc58b0b5c308881a853ff414b6d48eedf1d89f2eb002cbadf` |

The player, local, and street appearances share the male walk and run. The
run measures 4.42 m/s before scaling. At player scale the 6.5 m/s maximum
takes about 1.50× playback. A 1.6× run limit keeps the shorter female jog
within its intended cadence if an actor exceeds patrol speed.

## Driver entry and exit

[CarTransition](cgame/HTransition.m) takes the shortest clear approach to either
front door. The horizontal position and door fraction in the [left](data/people/car-entry.json)
and [right](data/people/car-entry-right.json) tracks share a sample clock with
the baked joint motion. The left entry takes 2.33 seconds. The right entry
adds 0.8 seconds to slide from the passenger seat to the wheel. Both takes
finish in the same driving pose. Driving and the mission entry event start
after the last sample.

[The cooker](tools/characters/cook-car-entry.py) reads all 36 paired `getin` frames from
PoliceQuest revision `ecfcaee` under `Resources/models/actors/cop1/tris.md2`
and `Resources/models/cars/car1/tris.md2`. These store vertex positions.
The cooker measures body landmarks, solves the arms and legs at Harbor's
bind lengths and fits the moving panel's angle to the sedan hinge.
The checksums pin the vertex numbering. Recheck the grip, seat and footwell
if the sedan dimensions or the player scale change.

The right take swaps left and right joints and reflects their motion in the
rig's inward-facing door frame. The cooker fits the passenger-side hand
placement and bakes the slide to the wheel. It reverses each finished pose
sequence into a forward-playing exit clip. The simulation reads the same
position and door samples in reverse. Exit prefers the driver's door and uses
the passenger door when the driver's side is blocked. Walking controls resume
after the door closes.

Run from the repository root with NumPy and Apple's USD tools installed.
The package check also uses Pillow.

```sh
python3 -B games/harbor-district/tools/characters/cook-car-entry.py ../PoliceQuest
python3 -B games/harbor-district/tests/check-mixamo-package.py
```
