# Urban building photographs

These are all 111 photographs from Scouser’s CC0 [Free Urban Textures](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts).
The JPEGs keep the original filename stems and full image bounds.

## Measurement library sizes

Choose the `subject` in [sizes.csv](sizes.csv) by inspecting what the photograph
covers. The packer reads the filename and subject, measures the original PNG
and updates the four size columns. It rounds the shorter edge to the nearest
power of two in log space. A 4:1 frontage packs to 256 × 64 and a tall 1:2
window to 32 × 64.

| Subject | Coverage | Long edge |
| --- | --- | --- |
| `window` | One window and its surround | 64 px |
| `section` | A small group of windows, a shutter, a door or a wall panel | 128 px |
| `facade` | A whole storefront, a long wall or a large grid of bays | 256 px |

In the local [GTA III PC viewer](../../../../Tools/SanAndreasViewer/README.md#inspect-a-model),
`ind_mainten3` uses a 256 × 256 shop front (`ind_saleshop128`) and a
64 × 64 window (`newwin1b_64hv`) from `maindragn`. The façade has four
times the resolution on each axis and sixteen times the texels. The office
`ofis_bildkb_4` repeats a 128 × 128 group of windows (`uper_floors_1128`).
These examples guide the long edges. Harbor uses rectangular textures for
elongated subjects.

Use [sizes.csv](sizes.csv) to restore the photograph's proportions on a wall.
For example, the width of a full photo at a given height is
`height × source_width / source_height`.

## Building materials

[Data/Architecture](../../Data/Architecture) holds the runtime photos.
The [packer](../../Tools/Textures/pack-building-facades.py) uses these JPEG
dimensions as a coordinate system for the [window intervals](../../Tools/Textures/urban-windows.csv)
and [street rectangles](../../Tools/Textures/urban-street.csv). It samples
the original PNGs directly. The [catalogue](../../Data/Architecture/catalog.json)
lists runtime dimensions, quality and pixels per window. Of the 111 photos,
28 supply upper floors, five supply shop frames, 19 supply shutters and doors,
four supply cladding and 55 remain references. Upper floors require a `facade`
photo with at least two bays and four storeys in the packed grid.

Run `Tools/Textures/pack-urban-textures.sh /path/to/buildings-apartments-shopfronts-shutters`
from the game directory to refresh the measurement library. See
[building textures](../../FACADES.md#opengameart-building-textures) for
the runtime packing commands and [shop frames](../Storefronts/README.md)
for standalone storefronts.
