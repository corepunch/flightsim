# Harbor character art

This folder contains the image sources for the Harbor cast. The prompt and
image-generation workflow is in [PROMPTS.md](PROMPTS.md).
Use the [modeling checklist](../../CHARACTERS.md#modeling-checklist) when
fitting new meshes or changing a painted pattern.

## Source images

The cooker reads these sources offline. Only the packed atlas ships with each mesh.

- [`faces.jpg`](faces.jpg) contains the player, street, woman and local
  face tiles in reading order. Each 724 × 543 tile has its own measured
  landmarks. The cooker reserves extra space in the packed UV layout for
  the eyes, nose and mouth and blends the rear seam and neckline. The UV
  guides show the packed layout. Paint the source in its original proportions.
- [`jackets.jpg`](jackets.jpg) has one column per appearance. Its three rows
  provide the coat front, coat back, and sleeves. Align the zip or button
  strip, opening and collar with the UV guide. When the cut changes, move
  the matching landmarks in `COLLARS` in the [jacket builder](../../Tools/Characters/harbor_character_art.py).
- [`trousers.jpg`](trousers.jpg) has one column per appearance. Each row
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

Each actor uses 2,520 triangles, including 144 per sleeve.
Each count includes a 300-triangle head and two
164-triangle [hands](../CharacterHands/SOURCE.md). The hand surfaces
share normals and weights at the UV seam. The shoes mirror the side
profile across the tongue and share vertices along the sole.

The UV guides in [`UV/`](UV) show the head and body islands at twice
the packed resolution. Regenerate them
from the canonical Mixamo bind skeleton when its geometry or UV layout
changes.

```sh
python3 Games/HarborDistrict/Tools/Characters/harbor_uv_guide.py \
  /path/to/idle-male.bvh Games/HarborDistrict/Art/CharacterPortraits/UV
```

## Bake and verify

Follow the [character build and review steps](../../CHARACTERS.md#cook-and-test)
to validate a replacement. Check the faces, shoulders, cuffs, hands and shoes
from the front, profiles and back in the game renderer. Look for both back
pockets below the jacket hem and check that laces stay on the instep.
