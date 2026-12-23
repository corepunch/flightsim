# Original civilian texture sources (Dec 23, 2026)

These two small source sheets were authored with the built-in ImageGen tool,
not with a source-game image, asset pack, 3D scan, or human portrait. They
are original diffuse texture artwork for fictional civilians and are baked
into the runtime single atlas by `bind_wardrobe.py`. The full generated originals
were 1774×887; each selected sheet is converted to 1024×512 JPEG, 92 quality,
no chroma subsampling, without manually repainting any facial/clothing detail.

| Source | SHA-256 |
| --- | --- |
| `women-face-atlas.jpg` | `9aee4d8bf0445508aedd65a7287a671991c40e0f6c9debadc63dcae882a121db` |
| `women-top-atlas.jpg` | `2854d5efee5789bb2885301ee238149cadc25f29457f3be8744278a0908682ee` |

## Face texture request

Reference: the owner's existing painted `rico-faces.png` 4×4 face UV atlas
in basemesh (layout/painting style only). Output uses 2×2 cells, row-major
woman, Vera, Ruth, Mara. Actual per-cell measured pupil/nose/lip positions
and lip-width correction are in `cast_design.py`. The crown uses hair-only
texels; the separate sculpted bob and knot share those same UV colours.

Prompt:

> A professional game artist's diffuse COLOR TEXTURE of four fictional head models. This is a technical 2D face-only texture, not photos of full humans. Every cell contains exclusively facial features, hair, ears, cheeks, chin, and stretched edge pixels used for texture mapping. No body, no torso, no chest or lower anatomy of any kind. The attached texture atlas is the mapping guide; match its exact source style and placement, and create 2 rows and 2 columns of equal rectangular cells instead of its 4 rows and 4 columns. All four faces are ordinary women of different ages and appearances, facing straight forward: young woman with short curly brown hair, middle-aged woman with cropped chestnut hair, older woman with short silver hair and natural creases, and young woman with short tightly curled black hair. Pupil centers at 45% of cell height, nose base at 62%, closed lips 74.5%. Each face is horizontal flattened texture wrapping left ear and cheek to right ear and cheek, filling every pixel of its rectangle just like the supplied example. The entire image is a rectangular seamless technical head atlas, with hair across the top and cheek-color texels at the bottom and sides. Neutral expressions, natural facial features, normal albedo without shadows, no cosmetics, no labels, no border, no scene, no bodies.

## Top texture request

Reference: a 2×2 arrangement of the owner's existing square front/back UV
pair guides (`tees`, `shirts`, `shirts-short`, `tees-long`). Each pair has
exactly two touching squares. Output row-major woman, Vera, Mara, Ruth.

Prompt:

> Repaint DIRECTLY on the supplied 2:1 landscape UV template with four original everyday women's clothing diffuse textures. This is a technical game texture atlas, NOT clothing product photos, NOT mannequin or body imagery. Exactly TWO rows, each row FOUR touching SQUARE panels in this order front, matching back, front, matching back. Every pixel is painted fabric. Keep the same grid, shoulder armhole curves, center torso, sleeve placement, hems, neckline and collar shapes as guide image; remove template lines by painting. Each square's two outer 22% strips are the stretched sleeve UVs, no blank fabric cutouts or any background. The hem and shoulders touch bottom and top edges, four corners cloth. Upper-left pair: fitted dusty rust-colored cotton T-shirt with small woven cream geometric embroidery around neckline and restrained faded botanical pattern on chest, back same rust cotton plain. Upper-right pair: stylish pale blue-grey office button blouse with delicate narrow collar, vertical front placket and tiny pearl-like buttons, subtle linen folds, plain matching rear yoke, long sleeves. Lower-left pair: turquoise and dark indigo short-sleeve casual floral-print summer blouse with centered button placket and understated collar, matching print behind. Lower-right pair: soft sage, mauve and oatmeal knitted crew-neck pullover for an older city resident, subtle small horizontal Fair Isle pattern at collar and chest, pattern continues around rear, ribbed wrist and hem. Paint original realistic cloth weave, natural clothing seams, folds, stitching, good diffuse texture, muted palette. No neck skin or human anatomy, no backgrounds, labels, borders, brand names, letters, logos, unrelated objects. Every requested garment is flat straight-on texture in the precise existing UV template, full bleed and edge-to-edge.

Always inspect the actual skinned meshes from front, three-quarter, profile,
and at least one moving pose, not the flat texture alone. The first face pass
revealed a forehead strip and too-narrow mapped lips; the corrected UV chart
samples the actual hair-only area and aligns horizontal lip landmarks. The
first male-shirt-based outfits were replaced with this new female wardrobe
sheet. Later passes added real small hair silhouette geometry without another
material/atlas. Only final source art and runtime USDZ are tracked; the
large preview sheets and rejected intermediate renders stay in ignored build.
