# Harbor District characters

The player and pedestrians use original Harbor bodies with the [CC0 Pistachio
heads](art/character-heads/SOURCE.md). The cooker removes the original bust,
keeps 300 triangles per head, and fits each head to the shared Mixamo bind rig.
The player has 2,112 triangles, including 324 for the work trousers and 256
for both trainers. Each pedestrian has 2,520 triangles, including 492 for
the trousers and 496 for the shoes. All four use 144 per sleeve and two
164-triangle [hands](art/character-hands/SOURCE.md).
The four appearances share the same
65-joint bind skeleton. Their silhouettes and clothing change around that
skeleton. Scale the whole actor uniformly to change height.

## Character art and atlas

The [character art guide](art/character-portraits/README.md) covers the
proportions, ImageGen prompts, shoe unwrap and verification workflow. The cooker packs one 512 × 512 `Body.jpg` atlas
into each appearance USDZ. The four meshes share the same clip bank.

The [jacket builder](tools/characters/character_art.py) mirrors one half of the
torso, collar and sleeve across the centre seam. The two sides share centre
vertices. The player mirrors the front at the zipper and the back at the spine. Pedestrians
sample separate halves of their front panels. The edges follow the
fastener, shirt opening and collar points before turning over the raised rim.
The red track jacket has a curved ribbed band and a closed zip.
The player’s sleeve uses nine smooth cross-sections with the folds
painted into the leather. Pedestrian sleeves follow eight paths of different
lengths so their folds can end at the elbow and wrist.

The trouser patterns run from the waistband to the
shoe along separate paths. The player uses long panels with a shallow bend at the knee and
one break over the trainer. Pedestrian jeans stretch across the kneecap
and fold behind the knee. The hems angle over the shoes.
The shared joint positions, actor heights and stride lengths stay fixed.
For a T-shirt or tank top, build a separate upper body with the appropriate
neckline, sleeve length and exposed arms. Keep the rig, hands and lower
body shared.

The player and woman have heads that sit 12 mm and 16 mm lower respectively in
bind space. The head and neck joint transforms stay identical across the
cast. The woman uses the female animation set. Player, street and local use
the male set.

The player mirrors one [painted profile](art/character-portraits/faces.jpg)
and one half neck. Each trouser strip covers one leg from waist to cuff,
with separate front and rear artwork. Both legs sample the same strips.
Pedestrians retain full head wraps and paired trouser panels split at the
fly and the seam between the rear pockets. The player mirrors a continuous half upper
at the tongue and splits the rubber strip at the welt. Both hands share a square with the back on the left
and palm on the right. The wrist rim follows the forearm inside the cuff.
The thumb and index finger move separately. The middle, ring and little
fingers form a single surface that blends their three Mixamo joint chains.

## Modeling checklist

### Start with the silhouettes and seams

1. Draft one half of a symmetric garment in bind space. Mirror the vertices,
   reverse triangle winding, swap left and right joint influences and share
   the centre vertices. Inspect the diagonals too. Two matching outlines can
   still fold differently. Share the paint across symmetric parts. Use distinct
   halves for an offset fastener, button or pocket.
2. Trace the edges that define the garment before filling in the panels.
   On a jacket, follow the zip, shirt opening, notch, collar point and rim.
   Where a diagonal runs across a seam, flip it so it follows the fold.
   On this cast the edge runs **from the inner notch to the raised rim**.
   A horizontal edge between those rows would flatten the fold. Check the
   two new triangles for correct winding and UV orientation before mirroring.
3. Give fabric thickness where it turns. Pull the outer collar forward from
   the chest, raise it around the neck and turn the inner edge back towards
   the lining. Check the side silhouette with the wireframe off. Both the
   lapel points and the curved track-jacket band should stand clear of the
   chest. Keep the shirt behind them. Leave clearance for the chin in motion.
4. Put vertices where the shape changes. End a sleeve fold near the elbow
   or cuff, and compress the fabric behind the knee. Spend fewer triangles
   on broad flat panels. Check the shoulder with the arm hanging down as
   well as extended. A sleeve cap that breaks through the front creates a
   triangular patch even when the bind pose looks clean.

### Fit the face to its painted landmarks

1. Compare the source tile, packed atlas and rendered head under the same
   framing. Mark each face's eye centres, brow height, nose tip, nostrils,
   lip seam and chin. Measure the finished paint. Even faces on one sheet
   have different spacing. Update [the landmark table](tools/characters/heads.py)
   when a tile changes.
2. Protect the lids, nose bridge, wings, lip corners and centre line during
   mesh reduction. Inspect both profiles for a pointed nose, deep sockets,
   a pinched jaw or ears that flare away from the head. For this cast, keep
   the chin tip about 11 mm behind the lower lip in the neutral bind pose.
   Blend the setback into the jaw without moving the lip or neck rim. Move the vertices
   where the silhouette or the way light falls is wrong. Keep the head and
   neck pivots fixed so all clips still fit.
3. Check how the paint crosses the triangles. A cylindrical wrap can pull the
   pupils apart and squeeze the nose. Fit the front to the landmarks, blend
   into the wrap at the temples and let the UVs turn under the jaw and nose.
   Look for flipped triangles, brows stretched over an edge, a mouth painted
   across a single flat triangle and a visible colour step at the neck.
4. Give the eyes and mouth enough pixels at the shipped resolution.
   [The packer](tools/characters/head_paint.py) uses a 160 × 224 player
   half head with the centre line at source column 366. Pedestrians retain
   the full 256 × 192 head island. Use the same
   mapping for the UVs and the art. Check the ear and rear hair seam after
   redistributing space.

### Review in the game

Use the [San Andreas character close-ups](https://psxextreme.com/feature/top-15-grand-theft-auto-san-andreas-characters/)
as a visual reference for readable brows, eye lines, mouths and distinct
profiles at low polygon counts. Compare at the same on-screen head size.
Check the wireframe over the texture, then hide it and inspect the front,
three-quarter view, both profiles and back. Repeat in street lighting and
at the third-person camera distance. Watch the shoulders, collar, jaw and
cuffs during idle, walking and running. Recheck every outfit that shares
the builder, regenerate the UV guides and verify the meshes inside the app.

## Cook and test

Use Python 3.10 or later with NumPy and Pillow, plus Apple's `usdcat` and
`usdzip`. For an art pass, only the canonical `idle-male.bvh` is required.
The following commands replace the four meshes and preserve all animation clips
and metadata. Run them from the repository root.

```sh
game=games/harbor-district
python3 "$game/tests/check-head-mesh.py"
python3 "$game/tools/characters/cook-mixamo-cast.py" --meshes-only /path/to/local-bvh "$game/data/people"
python3 "$game/tests/check-mixamo-package.py"
"$game/tests/check-people-render.sh" /path/to/review-directory
make macos GAME=harbor-district
```

For equal-budget comparisons with generated heads, call
`heads.fitted(look, pivot, scale, budget=222)` or use `budget=146`. Both
start from the same 300-triangle head and keep the original atlas and rig.
The cooker still defaults to 300. Compare untextured shapes first, then
use matching camera angles and paint to judge the finished faces.

At all three budgets the head check covers facial UV orientation, eye spacing, nose placement,
the lip seam and the jaw silhouette. The package check covers the mesh and sleeve triangle counts, atlas boundaries,
the front opening and its alignment with the fastener, sleeve weights,
both legs, closed shoe seams, mirrored jacket edges, a raised collar, both hand surfaces,
palm thickness, grouped finger weights, jacket and trouser widths, knee and cuff
taper, all twelve takes and the shared rig.
The renderer reads the game directory. Review the front, profile and rear
views alongside the moving cast at street distance. Check the silhouette
in `Harbor-Third-Person.png` using the regular on-foot camera. Check the idle and walking
hand sheets for gaps under the cuffs and nail placement on bent fingers.
Use the Legs and Legs-Walk sheets to check the folds as the knees bend.

## Motion exports

For a complete export, omit `--meshes-only`, put all six BVHs and
`Unarmed_Jump.glb` in the input directory and use an empty staging directory
for output. Run the package check against that directory
before installing the complete export in `data/people`.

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

## Offline head shape experiment

Run from the repository root with the same NumPy and Pillow environment as
the head checker. These commands do not recook game assets.

```sh
game=games/harbor-district
python3 "$game/tests/check-head-pca.py"
python3 "$game/tools/characters/head_pca.py" --control --out /tmp/harbor-control
python3 "$game/tools/characters/head_pca.py" --heads /path/to/isolated-head-objs --out /tmp/harbor-fits
```

The control uses three scripted variations of the same male head. It tests
the renderer and PCA without any external data. For an independent run,
use a dedicated folder of neutral head-only OBJ surfaces, one per identity,
upright with +Y up, facing +Z or -Z. Keep hats, whole characters, generated
samples and held-out characters outside that folder. Run each source game
separately. The reader does not extract game archives or parse DFF files.
Use a fresh output directory for each run.

The fitter tries two yaw orientations and rejects ambiguous cases. It
fits a smooth symmetric displacement field to the closest triangle surface,
keeping vertices influenced by the neck fixed. This is a geometric fit.
It cannot guarantee that a given lip or eyelid matches the same feature
on its target. Review the directions, distances and rejections in
`registration.json` before using a run. At least three distinct fits are
required. Rounded fit deduplication cannot identify every repeated character.

PCA operates on vertex offsets from the player, with one shared triangle
list, atlas and set of skin weights. `model.npz` contains the reference mesh,
mean offset, principal axes, standard deviations and four example meshes.
`comparison.png` shows the script, mean and opposite variations along the
leading axis. Scale factors appear when geometry safeguards reduce an
offset. Default to 300 triangles or pass `--budget 222` or `--budget 146`.
These samples illustrate variation, not accuracy on unseen heads.
