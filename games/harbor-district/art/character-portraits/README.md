# Harbor District character art guide

Build the silhouette first, then paint the few features that still read when
the character is about 160 pixels tall. This guide covers the player model,
the ImageGen prompts, UV placement and the checks for a finished character.

## What we learned from GTA III

We compared the original Harbor player in the first frame of the male idle
with Claude in his model pose. We used equal on-screen height, orthographic
front, three-quarter, profile and rear views, and the same lighting.
The current player idle rotates each upper arm 12 degrees outward from
the shared male idle. Compare the elbow gap and the cuffs separately from
the fingers. The player keeps the original hand geometry and skin weights.

| Measured feature | Original Harbor player | Claude | Revised Harbor player |
| --- | ---: | ---: | ---: |
| Whole model, triangles | 2,520 | 1,550 | 2,112 |
| Head, triangles | 300 | 300 | 300 |
| Both hands, triangles | 328 | 136 | 328 |
| Both shoes, triangles | 496 | 78 | 256 |
| Diffuse atlas, pixels | 512 × 512 | 256 × 256 | 512 × 512 |

At 12% of body height above the ground, one trouser leg spanned about
8.5% of the original Harbor player's height and 11% of Claude's. At 78%
of body height, the torso alone spanned 26.4% and 29.0% respectively.
Use these measurements to diagnose taper and volume. Keep the shared
65-joint bind skeleton, joint locations and animation timing intact.

## Shape and paint decisions

| Part | Build into the mesh | Paint into the texture |
| --- | --- | --- |
| Trousers | Taper each leg to roughly 145 mm at the knee, opening to 188 mm at the sloped cuff. Let the hem slope down at the back. | Keep the shin quiet. Use a single broad light plane, a restrained pocket and a seam at the hem. Repeated dark wrinkles make even a straight leg look crushed. |
| Shoes | Give the toe a broad footprint and slight lift. The player shoe is about 330 mm long and 156 mm wide with a 34 mm rubber band. Keep the ankle and toe flex weights. | Wrap one continuous half upper from the tongue over the side. Reserve a straight strip for the contrasting rubber. |
| Jacket | Keep the front view broad at the shoulders and fitted at the waist. Fit depth separately. Round the back, ease the chest out from the collar and carry the zipper almost straight down to the lower front hem. | Separate the navy jacket from the sage trousers. Keep the zipper flat and avoid curved highlights across the chest. Align the zipper on the centre seam. |
| Sleeves | Use a smooth taper from the rounded upper arm to a roughly 100 mm wide elbow and forearm. Keep the cuff clear of the wrist. | Retain the painted sleeve folds. Check the outline in silhouette mode to distinguish paint from ridges. |
| Hands | Keep the existing palm thickness, separate thumb and index, grouped outer fingers and wrist weights. | Keep both sides of the hand. Match the wrist to the new skin swatch. One painted back cannot supply the palm. |
| Head | Define the jaw corners, cheek planes and brow. Keep the chin slightly behind the lower lip. | Use broad brow shadows, deliberate stubble and a clear mouth line. Check pupil, nose and lip placement on the mesh. |
| Hair | Follow the original rounded crown and keep the hairline behind the nose in profile. | Paint a continuous dark mass with a few highlights. Follow the temple, ear and sideburn contour. Avoid painting all the volume onto the skull. |

For a new NPC, vary the build, outer contour, neckline, hair and dominant
colour blocks. Check the back view first for a third-person game. Keep
original reference-game files outside the project.

## Generate the player atlas with ImageGen

Use [the player UV guide](uv/player-uv-guide.png) to register each patch.
Pack one side of the player. Mirror the half head at the nose and nape,
the two jacket panels at the zipper and spine, and the neck at the jaw
centre. Both arms, legs, hands and shoes share their respective UVs.
Keep front and back surfaces distinct where they need different detail.
The 512 × 512 atlas holds a 160 × 224 half head, a 176 × 176 hand
with palm and nails, and a 176 × 48 neck swatch. Check both profiles
and the centre of the face at full resolution. A mirrored brow mark
or a highlight on the zipper will repeat on both sides.

### Jacket

Use the existing sleeve and half of the back yoke from the body master.
For the front, use the earlier jacket sheet as the ImageGen layout reference.

```text
Keep the left half of this square a flat midnight navy bomber half-front.
Keep the zipper against the left edge, ivory shirt, lapel, angled welt
pocket and ribbed hem in place. Paint a broad diagonal tension fold from
the armpit, broken slanting highlights across the ribs and short stacked
compression folds just above the waistband. Give the crests cool slate
reflections and the troughs deep leather shadows. Keep the upper chest
quiet. Match the sleeve at thumbnail size.
```

Check the crop boxes in [outfits.py](../../tools/characters/outfits.py).
Only the jacket portion of the front sheet ships. The leather folds are
painted. Keep the sleeve mesh smooth and the jacket profile rounded.

### Full-length trousers

```text
Paint a square diffuse sheet filled to every edge with muted olive twill.
Left half shows a pair of trouser fronts, right half a pair of backs.
Four straight equal-width legs touch, running from a thin brown belt at
the top to stitched hems at the bottom. Align the waist and side seams.
Add slanted hip openings and a short fly in front. Place square flap
pockets high on the seat, centred over each rear leg. Keep their lower
edges within the top quarter. Leave the thighs clear, with soft folds at
the knee around 54 percent and one break at each ankle.
```

The square master gives a choice of sides. Pack just one 313 × 1254 strip
per view, each from centre seam to outseam. Each packed strip measures
104 × 288 pixels including padding. Follow the same leg down to the cuff.
A seat pasted over a stretched hip crop can drag a dark pocket edge all
the way down a shin. On this master, register the flap at row 107, pocket
bottom at 305, knee around 680 and stitched hem at 1228. Compare the
seat pockets against the belt and crotch. Claude's lower side pockets
are separate cargo pockets.

## Generate the shoe wrap with ImageGen

Use [player-shoe.png](player-shoe.png) as the layout reference for future
shoes. It shows **half the top and one side in a single continuous patch**.
Imagine cutting the upper down the middle of the tongue and rolling the
outer half flat. The laces reach the cut. The eyelets sit on top of the foot.
The side panel begins beyond the eyelets. Only the rubber has a separate UV seam.

<img src="player-shoe.png" width="240" alt="Half upper with one row of eyelets and a continuous rubber strip">

### Reusable shoe prompt

```text
Paint ONE opaque 1:2 portrait rectangular diffuse texture for a low-top
trainer. The whole canvas is a flattened UV half-wrap. Toe at the TOP,
heel at the BOTTOM. Fill every edge with painted shoe material.

The entire LEFT border cuts straight down the centre of the top of the
shoe. Only the right half exists. Paint the left 45% as seen from straight
above. The rounded half toe cap runs off the left edge, with a curved
stitched overlay. Place exactly ONE vertical row of five metal eyelets at
about 32% of the image width, from 29% to 58% of its height. Each cream
half-lace runs horizontally from the LEFT BORDER to one eyelet. At the
bottom left, continue the dark tongue into the ankle collar and heel.

Roll the overhead painting smoothly over the curved shoulder of the shoe
into a lateral view on the right. Continue the same seams and highlights
around that turn. Paint a slate-blue leather accent and double stitching
on the side. Reserve the rightmost 15% for a straight, unbroken cream
rubber band running from the very top to the very bottom.

Use navy canvas, blue-grey leather and clear hand-painted shading that
reads at small scale. No full shoe silhouette, second eyelet row, bow,
perspective, blank corners, background, margins, brand marks or text.
```

For another design, change the materials, colours, toe overlay and side
accent. Keep the direction, centre cut, eyelet row and rubber strip fixed.
If the result looks like a sneaker floating on a background, regenerate
the half-wrap. Stretching a profile places the laces on the sidewall.

### Map the shoe to the mesh

Read the following coordinates inside the unpadded shoe patch, with U
increasing to the right and V increasing downward. The cooker flips V
when writing the USD coordinates.

| Landmark | Placement | Check |
| --- | --- | --- |
| Tongue and toe centre | U = 0 | Both halves meet at the left edge. Mirroring completes the laces. |
| Eyelets | U ≈ 0.32, V ≈ 0.29–0.58 | All five sit above the turn into the side. |
| Edge of the instep | U ≈ 0.42–0.45 through the laces | The upper and side share the same vertices and paint. |
| Side and welt | Upper ends by U = 0.83 | Curve the UV boundary around the toe and heel. |
| Rubber | U ≈ 0.86–1.00 | Unroll the perimeter vertically. Keep the sole thickness consistent around both ends. |

The row coordinates in [shoes.py](../../tools/characters/shoes.py) run
**heel to toe**. The image runs **toe to heel**. At the welt, duplicate the
UVs while sharing position, normal and skin weights. Mirror the strip at
the toe and heel centres. Check that each triangle has nonzero UV area,
the rubber stays out of the upper and the lace ends meet when mirrored.
The packed shoe rectangle occupies x = 348–444 and y = 256–512, with
exclusive upper bounds. Its 96 × 256 pixels include three pixels of
padding on every side, leaving 90 × 250 for the painting.

## Source images

The cooker reads these sources offline. Only the packed atlas ships with each mesh.

- [`player-atlas.png`](player-atlas.png) supplies the sleeve and half back.
- [`player-jacket-front.png`](player-jacket-front.png) supplies the folded
  half front. [The earlier sheet](player-jacket-pockets.png) is a layout reference.
- [`player-trousers.png`](player-trousers.png) supplies one full-length
  front strip and one rear strip.
- [`player-shoe.png`](player-shoe.png) replaces the shoe drawn in the
  square master. The cooker packs this full half-wrap directly.
- All four actors share the face, neck and hand sheets. Pedestrian outfits also use the garment sheets below. Their original generation
  prompts are archived in [PROMPTS.md](PROMPTS.md).
- [`faces.jpg`](faces.jpg) contains the player, street, woman and local
  face tiles in reading order. Each 724 × 543 tile has its own measured
  landmarks. The cooker reserves extra space in the packed UV layout for
  the eyes, nose and mouth. The player uses the half ending at source
  column 366. Pedestrians retain their full wraps and blended rear seams. The UV
  guides show the packed layout. Paint the source in its original proportions.
- [`jackets.jpg`](jackets.jpg) has one column per appearance. Its three rows
  provide the coat front, coat back, and sleeves. Align the zip or button
  strip, opening and collar with the UV guide. When the cut changes, move
  the matching landmarks in `COLLARS` in the [jacket builder](../../tools/characters/character_art.py).
- [`trousers.jpg`](trousers.jpg) supplies the pedestrians. Each row
  covers a pair of legs. The fly and the seam between the rear pockets
  mark the centre of the front and back panels respectively.
- [`skin.jpg`](skin.jpg) supplies fine creases on the neck.
- [`hands.jpg`](hands.jpg) is a square with the back of the hand on the
  left and palm on the right. Put wrists at the top and nails at the bottom.
  The thumb shares the index finger strip. The other three strips wrap the
  joined fingers so the nails remain visible. Both hands use the same artwork,
  tinted to match the face.
- [`shoes.jpg`](shoes.jpg) has one 128 × 256 side profile per appearance.
  The toe points up. The tongue and laces run along the left edge and
  the sole uses the narrow rubber strip on the right.

## Atlas and geometry

The cooker packs the face, clothing, hands, shoes and neck panels into
a 512 × 512 `Body.jpg` atlas with three pixels of padding per edge.
Each appearance USDZ contains its own atlas and
references it from the mesh material. Edit the source images and
recook to update an atlas.

The player uses 2,112 triangles. Each pedestrian uses 2,520.
All four actors use 144 triangles per sleeve.
Each count includes a 300-triangle head and two
164-triangle [hands](../character-hands/SOURCE.md). The hand surfaces
share normals and weights at the UV seam. The player splits UVs at the welt.
Pedestrians retain their side profiles.

The [UV guides](uv/) show the islands at twice the packed resolution.
Regenerate them from the canonical Mixamo bind skeleton whenever
the geometry or UV layout changes.

## Player idle

A full motion bake derives `mixamo-idle-player.usdz` from the male idle.
Rotate the upper arms outward in their parent space, keeping the other
rotations and all translations unchanged. The two clips share the same
134 samples. The player uses this pose only while standing. Walking,
running, jumping and driving retain their existing animation tracks.

## Bake and verify

Run from the repository root with Python 3.10 or later, NumPy, Pillow,
Apple’s `usdcat` and `usdzip`. Set `bvh` to the directory containing the
canonical `idle-male.bvh`. The mesh command rewrites all four appearance
packages and leaves the motion bank intact. For a player-only change,
cook to a staging directory and copy only the player package and UV guide.

```sh
game=games/harbor-district
bvh=/path/to/canonical-bvh
stage=$(mktemp -d)
python3 "$game/tests/check-head-mesh.py"
python3 "$game/tools/characters/cook-mixamo-cast.py" --meshes-only "$bvh" "$stage"
python3 "$game/tools/characters/uv_guide.py" "$bvh/idle-male.bvh" "$stage/uv"
```

Inspect the staged output before replacing existing work. For a
player-only update, install and check the package with the shipped cast.

```sh
cp "$stage/player.usdz" "$game/data/people/player.usdz"
cp "$stage/uv/player-uv-guide.png" "$game/art/character-portraits/uv/player-uv-guide.png"
python3 "$game/tests/check-mixamo-package.py"
```

For a requested visual review, use
`games/harbor-district/tests/check-people-render.sh /path/to/review-directory`.
Compare the front, three-quarter, profile and rear at equal height.
Inspect the shoe from above and from the side. Look for uninterrupted
laces, a continuous toe seam, a visible sole and no gap under the trouser
hem. In idle, walk and run, check the cuff, toe flex, wrist, collar and jaw.
Finally check the third-person view at street distance. If small folds
dominate the silhouette, simplify the paint before adding geometry.
