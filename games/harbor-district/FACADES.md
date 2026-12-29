# Regional building surfaces

[LCBuildingGenerator](../../plugins/buildings/src/LCBuildingGenerator.m) builds elevations and
[LCStreetTiles](../../plugins/buildings/src/LCStorefrontPhoto.m) fits complete
street photographs to tenant spans. See the [district plan](STREETS.md) for the plans.
Four blind wall panels use Scouser’s [CC0 Free Urban Textures](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts).

The currently disabled interior art is `../../plugins/buildings/textures/rooms.jpg`, a 512 px
square version of the project's generated perspective study. Each of its
32 cells measures 128 by 64 pixels. The unused room shader uses the measured rear-wall
corners to project each cell over five surfaces. It uses the original
627-pixel calibration grid before normalization. The sheet is original
generated artwork, separate from the CC0 exterior photographs.

The six 256 px `../../plugins/buildings/textures/{px,nx,py,ny,pz,nz}.png` files are a static
environment capture from a Harbor District intersection with moving objects
hidden. One sample follows the reflected view vector. Sky visibility attenuates
its radiance independently of the angle-dependent opacity. This approximates
a dark opposite wall without a live reflected scene.

## Fitted window repairs

A window is a surveyed opening first and a finish second. The optional
`windowRepair` entry in `plugins/buildings/textures/district-art.json` sets
percentages of **addresses**, not individual windows. A selected address gets
one short run on one exposed frontage and floor. Unselected windows keep the
original elevation photograph. Boarded openings are restricted to the older
working neighborhoods; occasional replacement sashes also appear on older
residential and commercial blocks. Villa, hotel and modern office stock is
excluded. A primary frontage without a suitable measured opening gets no
repair. Store displays, entrances, garage openings and balcony doors are not
eligible.

Reclaimed boards or standard-width plywood sheets are cut to the original
opening, with separate joints, grain, weathering and close-up fasteners; they are opaque even at night and cannot produce
glass shards. Replacement joinery has painted jambs, a new meeting stile or
transom, and two individually breakable glazed lights. Flat and far views
retain the same openings, without the near geometry's millimetre details.
No extra survey packets, atlas pages, colliders or per-pixel overlays are
needed.

Reference: the U.S. National Park Service's [guidance on securing vacant
buildings](https://www.nps.gov/orgs/1739/upload/preservation-brief-31-mothballing-buildings.pdf)
fits protective closures to openings and describes fastening them to timber
behind the sash. Its [rehabilitation guidelines](https://npgallery.nps.gov/GetAsset/853f179a29f94772bda186a6e07b24ea/original)
distinguish replacement joinery from the surrounding reveal. These inform
the architectural distinction, not the distribution of repairs in Harbor.

Run `make -f games/harbor-district/tests/Checks.mk window-repairs map=PATH_TO_COOKED_SMENA`;
add `report=windows.json` for district counts and camera coordinates of the
actual repaired bays. The audit checks floor alignment, unobstructed doors,
all three LODs, bounds, winding, texture coordinates and breakable/opaque
pane behavior against the same cooked city used by the game.

## Parking garages

Open bays reveal two-sided decks cut to the roof contours at every
detail level. The near and middle views add interior columns, strip lights
and blue parking signs using the road lettering atlas. The pavement view
also shows the beam undersides, pier returns and painted column bases.
The exterior barrier follows the collision footprint. The district plan
does not include drivable ramps.

## GTA III reference

The [local viewer](../../tools/san-andreas-viewer/README.md#gta-iii--liberty-city)
can show how PC Liberty City buildings use distinct material groups.
`redlightbuild05_dy` uses the 256 × 256 wall `newallkb1128` and the separate
64 × 64 window `newwin1b_64hv` in `indredlitblk1b`. In `comsky3`, the office
`ofis_bildkb_4` tiles a 128 × 128 section containing several windows
(`uper_floors_1128`). One triangle spans 5.58 repeats vertically.
`kb_scrap_5` uses both `build19unlit` and `build19lit` on different triangles.
These assignments are stored in the mesh. Keep the originals in the local
reference cache. Harbor uses its own exterior photo sheet so
opening widths, depth and damage can vary independently of the wall tile.

## San Andreas reference

A small inspection of the original game's local texture sets shows ordinary
windows as individual framed units, including a two-by-two sash and a
three-column, two-row pane. Several shop textures combine a complete frontage:
one central entrance flanked by display windows, or a double door within a
wider glazed storefront. The same sets also contain standalone residential,
service and garage doors. Some glass is dark or reflective; some shop displays
show merchandise or interiors. These are examples rather than a census of the
whole map. The original game textures are references only and are not shipped.

## Exterior sources

`../../plugins/buildings/textures` includes 512 px versions of the following 1K JPG diffuse downloads
under their asset IDs. [Poly Haven licenses the assets as CC0](https://polyhaven.com/license).
For each ID the download is
`https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/{id}/{id}_diff_1k.jpg`;
resize to 512 × 512 at JPEG quality 90 and save as `{id}.jpg`.

| Photo | Artist | Use |
| --- | --- | --- |
| [Red Brick 03](https://polyhaven.com/a/red_brick_03) | Rob Tuytel | Alley return and brick terraces, 2 m repeat |
| [Plastered Wall 02](https://polyhaven.com/a/plastered_wall_02) | Charlotte Baglioni | Plaster, sash, reveals and cornice, 2 m |
| [Concrete Wall 006](https://polyhaven.com/a/concrete_wall_006) | Charlotte Baglioni, processed by Dario Barresi | Structural trim and roof, 2 m. |
| [Concrete Floor 02](https://polyhaven.com/a/concrete_floor_02) | Rob Tuytel | Roof deck, interior floors, and cornices, 2 m. Also supplies grain for roads. |
| [Metal Plate 02](https://polyhaven.com/a/metal_plate_02) | Rob Tuytel | Metalwork, 2 m |

## Detached housing and waterfront finishes

For detached houses, share the plaster, window and entrance library, but use
roof tile and horizontal siding at their physical scale. These albedos are
[CC0](https://polyhaven.com/license) scans from Poly Haven, with no logos,
baked scene shadows or GTA pixels. Roof and siding photos are compact RGB JPEGs; the large 8m roof repeat uses 512px.
These are dedicated `residential` catalog panels, not candidates in the
metal/mineral blind-wall pools used by the rest of the city.

| Runtime file | Source scan | Repeat | Orientation |
| --- | --- | ---: | --- |
| `villa-roof.jpg` | [Clay Roof Tiles 02](https://polyhaven.com/a/clay_roof_tiles_02), Amal Kumar | 2.50 m | Channels follow the actual descending pitch. |
| `bungalow-siding.jpg` | [Weathered Plank Siding](https://polyhaven.com/a/weathered_plank_siding), Dimitrios Savva | 1.57 m | Boards run horizontally across the image. |
| `painted-weatherboard.jpg` | [White Planks Clean](https://polyhaven.com/a/white_planks_clean), Rob Tuytel | 1.80 m | Rotate the source 90° for horizontal painted boards. |
| `weathered-blue-siding.jpg` | [Blue Painted Planks](https://polyhaven.com/a/blue_painted_planks), Rob Tuytel | 1.00 m | Naturally weathered paint and horizontal courses. |
| `slate-roof.jpg` | [Roof Slates 02](https://polyhaven.com/a/roof_slates_02), Rob Tuytel | 3.00 m | Tileable slate scan replaces the non-tileable Roof Slates 03 (visible 3m seam). |
| `roof-weathered-tile.jpg` | [Grey Roof Tiles](https://polyhaven.com/a/grey_roof_tiles), Rob Tuytel | 3.00 m | Larger weathered ceramic courses, workers' and garden cottages. |
| `roof-modern-tile.jpg` | [Grey Roof 01](https://polyhaven.com/a/grey_roof_01), Rob Tuytel | 8.00 m | Dark interlocking tiles, 512px for the large repeat. |
| `roof-zinc-seam.jpg` | [Worn Corrugated Iron](https://polyhaven.com/a/worn_corrugated_iron), Dimitrios Savva / Jenelle van Heerden | 1.80 m | Strong authentic galvanized ribs follow real drainage; avoids low-contrast flat grey. |

Use the source asset's **1K JPG diffuse** (not its shaded sphere preview):
`https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/{id}/{id}_diff_1k.jpg`.
The IDs are `clay_roof_tiles_02`, `weathered_plank_siding`,
`white_planks_clean`, `blue_painted_planks`, and the rooftop donor IDs in `plugins/buildings/art/roof-sources.json`. Convert to
RGB, rotate as listed, resize the complete image with Lanczos, save JPEG quality 96, 4:4:4.
Keep the 1K originals in a local cache; the catalog-only command below
refreshes metadata without another JPEG encode. The dock reuses the corrugated
panel and shutter photos; the beach reuses the [sand scan](STREETS.md).

The single-storey generator uses repeating material photographs, measured
upright or paired window crops, textured casing and real cut reveals, a material
split for the plinth that respects every doorway, broad joined eaves, modest
slate/clay/corrugated roofs and supports for fitted entrance canopies. At distant
LOD, the façade keeps its opening sizes and distinct finishes without small
projecting sills. This is native mesh generation from the cooked plan, not a
replacement screenshot or reused model. The local San Andreas PC reference
viewer was used to compare broad eaves, masonry foundations, porch silhouette
and triangle budgets (typical original gang-house meshes 422–524 triangles);
none of those models or textures are part of the project assets.

**Reference check.** The PC game files are references, not source art. On the
GTA III disc `landne.ide` and `landne.ipl` define and place six `mansion1`–
`mansion6` buildings with one texture dictionary. The local mesh material
inventory shows roof tile, shutters and cladding as separate images; the six
near meshes span 748–749 triangles. In the port, `doc_shedbig3` uses separate
corrugated roof and industrial door images; `ind_land033` mixes sand,
sand transition, grass and cliffs at the coast. On the San Andreas PC disc,
`laxref.ide` defines ten `hillhouse*` models using six dictionaries, while
five `compmedhos*` models share one. `lahills.ipl` places the hill-house
**distant** models at a range of elevations. These are sample counts, not
city-wide budgets. Vary floor plans and access to the street first; reuse a
small material library rather than a unique texture per lot.

## Harbor District building sheets

The game uses the [building sheets](../../plugins/buildings/art/building-sheets). The upper-floor sheets each contain eight façades in
four columns and two rows. The 8 × 8 window sheet devotes two rows each
to poor, mid, rich and industrial buildings, in that order. Photo finishes borrow that mid row when a repeated bay swaps its sash.

| Ground-floor sheet | Grid | Cell size | Use |
| --- | --- | --- | --- |
| [Street](../../plugins/buildings/art/building-sheets/street.png) | 2 × 4 | 512 × 256 | Six shops and entrances, one shutter and one service door |
| [Shops](../../plugins/buildings/art/building-sheets/shops.png) | 4 × 8 | 256 × 128 | Shops with painted fascia panels. The packer adds lettering to each measured panel |
| [Narrow](../../plugins/buildings/art/building-sheets/narrow.png) | 4 × 4 | 256 × 256 | Named shops about 4 m wide. The board is a crop of the painted fascia |
| [Wide](../../plugins/buildings/art/building-sheets/wide.png) | 4 × 4 | 512 × 256 | Named shops about 8 m wide. The board is a crop of the painted fascia |
| [Fronts](../../plugins/buildings/art/building-sheets/fronts.png) | 4 × 2 | 512 × 256 | Storefront photographs. The board is a crop of the painted fascia |
| [Docks](../../plugins/buildings/art/building-sheets/docks.png) | 2 × 2 | 512 × 256 | Roller doors |

[photo.png](../../plugins/buildings/art/building-sheets/photo.png) adds eight upper-floor grids, two bays by four storeys, cut from whole facade photographs so each opening sits in the middle of its cell. Upper walls use [full photographs from the same catalogue](../../plugins/buildings/textures/catalog.json) directly. Full façades use a 1024 px long edge. Street photos retain the cell sizes above. Ads use a 512 px long edge and side walls use 256 px tiles. The viewer and Harbor share their measured openings. Repeating side walls from the same photographs are `photo_brick`, `photo_tan`, `photo_concrete`, `photo_stucco`, `photo_stone` and `photo_corrugated`.

Keep all measurements in [photo-records.json](../../plugins/buildings/art/building-sheets/photo-records.json).
The `facades` list contains the grids and complete fronts. The `storefronts`
list contains each shop, service door and shutter in sheet order.
Use normalized photo coordinates for features, with U increasing rightward
and V increasing upward. Record depth in metres. A marquee’s four edges
determine both the board position and the crop printed on it.

For façade grids, `left` and `head` measure the inset in a 128 px cell.
Use `courses` to fit the photographed opening to those insets.
Measure each 256 × 128 storey from its top left. Record
`openingBottom:wallStart:left:top:right:bottom` once for uniform rows or
four times from top to bottom. End the opening at the lower frame and start
the wall below any projecting trim and shadow. The last four values select
plain masonry from below or beside the opening. The packer fits the opening
to the glass bounds and repeats the masonry at its original scale up to the
frame. The source sheets stay intact.

The [importer](../../plugins/city/tools/textures/import-building-sheets.py) takes the raw
images in poor, mid, rich, industrial, street, windows, shops, narrow and
wide order. For new source layouts, measure the window intervals in
`sourceColumns` and `sourceRows`. The importer checks that the fitted margins
match `left` and `head` and produces the calibrated PNGs.

For each storefront, measure `bounds`, `outer` and `opening` in original sheet
pixels from the top left, with exclusive right and bottom edges. Keep the
opening on one uninterrupted pane, excluding the door. The packer converts
these measurements to pixels in the final bay. Set `trades` on shop records.
Mark the full fascia on each shop photo, including its frame. Leave service
doors and shutters unlettered. Set the board projection in metres per photo.
Use 0.05–0.10 for shallow signs. Give each marquee a
`finish` of `smooth`, `weathered` or `ribbed`. The packer writes `edgeRGB`
as a packed 24-bit sRGB color from the median of a narrow band inside
the sign edges. It skips the outer trim and the central lettering.

On a blank board, set `lettering` and optionally `typeface` (`plain`, `heavy`
or `serif`). The packer uses macOS Arial Bold, Arial Black or Georgia Bold at
the final pixel size. It samples the panel before adding text. Repack the
JPEGs after changing lettering or its placement.

The [packer](../../plugins/city/tools/textures/pack-building-facades.py) splits the masters into
[game textures](../../plugins/buildings/textures). A 256 × 512 façade gives each 3–4 m bay
128 pixels across for brickwork and recessed trim. Each cell has at least
16 pixels of wall above and below the window. Opposite edges blend within
the outer four pixels. The [catalogue](../../plugins/buildings/textures/catalog.json)
records the openings and seeded choices for each finish. The 512 × 512
window atlas filters each 64 px cell separately.

## Blind wall panels

[Scouser’s CC0 library](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts)
supplies four repeating cladding panels from `buildings-apartments-shopfronts-shutters.zip`.
[Panel crops](../../plugins/city/tools/textures/urban-street.csv) use `left:top:right:bottom`
on a 128 × 128 reference grid. Keep the originals in the texture cache.

For measurement-only edits, add `--catalog-only` to the packer command to preserve the JPEGs.
To update the runtime files from the checked-in sheets, run these commands
from the game directory. To refresh the CC0 street textures too, pass the
original PNG directory as the second argument to the packer.

```sh
python3 -B ../../plugins/city/tools/textures/pack-building-facades.py ../../plugins/buildings/textures
tests/check.sh assets
```

## Harbor District door photographs

The shared entrance sheet uses three [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/)
collections from OpenGameArt. [The packer](../../plugins/city/tools/textures/pack-doors.py) records
the individual filenames, crop rectangles and eight-pixel mip gutters.

- [Scouser, Free Urban Textures, Doors and Gates](https://opengameart.org/content/free-urban-textures-doors-gates)
  supplies eight rectangular PNGs. Download the `door_` and `doors_` files
  in `CROPS` from `https://opengameart.org/sites/default/files/oga-textures/34425/`.
- [Brian MacIntosh, Door Textures](https://opengameart.org/content/door-textures)
  supplies [the braced timber door](https://opengameart.org/sites/default/files/sign_wooddoor.png).
- [para, DOORS](https://opengameart.org/content/avoid-the-germs-hunt-the-gems-1-doors-texture-sources)
  supplies seven photographs in [the source ZIP](https://opengameart.org/sites/default/files/OGA%20-%20texture%20doors.zip).
  Numeric entries identify `_MG_<number>.jpg` in the archive.

From the game directory, put the nine individual PNGs together and run
`python3 ../../plugins/city/tools/textures/pack-doors.py "OGA - texture doors.zip" path/to/pngs`.
Only `../../plugins/buildings/textures/doors.jpg` ships. Tile order and UVs come from
[city/buildings/doors.py](../../plugins/city/tools/city/buildings/doors.py). Rebuild the building plans after
changing tile indices or opening widths.

## Street graffiti

The first 16 street-art decals come from [ambientCG GraffitiSet001](https://ambientcg.com/view?id=GraffitiSet001),
licensed [CC0](https://docs.ambientcg.com/license/). The source is an atlas of
graffiti colour and opacity artwork (ambientCG labels its creation method
“Approximation”, not photography). It replaces the previous locally drawn
logo and stencil atlas. No GTA art, third-party trademarks added by Harbor,
or new synthetic wall texture is used here.

Keep the official `GraffitiSet001_1K-JPG.zip` (SHA-256
`c3fc0260b3e35e87aaa4c063fa731ef36d2e579024df640ddf552a3a45705272`)
outside the repository. The source-verified packer preserves the original
colour and opacity, crops each tag to its actual alpha bounds, and centres
it at its original aspect in one of 16 cells with 8-pixel clear mip gutters.
In the original Harbor artwork pass, four additional original generated graphics
(hand tag, cream/red throw-up, teal wildstyle, fish/crown stencil) supplement
these 16 cells on rough ground-level blind walls only. They are graphic decal
art, not photographic building material or copied street art. The first 16
packed cells are bit-identical to their prior runtime pixels. The selected
original RGBA source SHA-256 is
`8bed4ce0a8f71685285f2bb7b1bcd64c5894e6005b9d86b4924c4b848e18d115`;
keep the authored source locally (build/HarborStreetArt/authored-source.png).
The alternate candidate with broad spray haze was rejected. The selected
ImageGen brief was a 2×2 transparent atlas of four original weathered
painted marks, large clear gutters, no haze/shadow/canvas, fictional
lettering, a black hand tag, cream/burnt-red throw-up, muted teal
angular letters and black/ochre fish-and-crown stencil. Only the eight source-exact `street-art-0.png` through `street-art-7.png`
runtime pages and their checksum manifest ship. Four additional original weathered industrial ghost signs occupy row six (IDs 20–23). All twenty prior cells remain pixel-identical. Their RGBA source SHA-256 is `f326b046629da505d84992a0bf75ac154e78f7014483ff674f8f48c1c66dd05e`; keep the original locally (`build/HarborGhostSigns100/source.png`). They are fictional painted lettering, not generated wall materials.

The final two rows restore four original Harbor lettering designs (WAKE, MOTH,
YARD, BOLT) at their original 512×256 cell resolution. They come from
`28ccd8ea`'s eight-piece procedural design sheet, not from an outside pack.
WAKE's arrow, MOTH's crown, YARD's lightning and BOLT's eye make different
silhouettes even before the word can be read from a moving vehicle. GULL,
FUSE, SALT and RUSH are retained in the same recoverable source sheet, not
lost or rejected for quality. This pass uses just one design per motif family
rather than double the restored atlas area for similarly composed pieces.
All first 24 cells are pixel-identical and retain their old IDs. Large plain
ground-level walls can carry these colour pieces; rooftop tags, industrial
signs and existing original graphic decals keep their own placement rules.
Bubble-letter outlines and throw-ups fill most remaining ordinary broad painted
walls, leaving the occasional standalone handstyle. Thin single-colour handstyles
are principally suited to smaller signatures, rather than decorating every blank
wall with metres of thin line. A minority of broad letter pieces have a second,
smaller tag over a flank.
It uses an existing ink from the same original chart; a separate painter
role orders tags after the primary murals when chart pages differ. Both
layers share vertex sources and the same page material where applicable,
without writing depth, casting shadows, duplicating textures, or changing
the paint plane. The complete *authoring* chart is 1024×2048 and stays in the
verified private original-art archive (SHA-256
`2b8e4c6036b9aa9de02e6399a770c2410bd8e3ad2306cf5f1490c7e0839f9e7b`).
Use `pack-street-art.py --packed-master /path/to/archived/street-art.png` to
replay the exact 512×512 runtime pages without a Git history dependency. No
source texels, alpha details, original ID or physical ink size are reduced;
no full chart is decoded at runtime. The optional historical letter-sheet
source SHA-256 is `3de66e007257ea89fdb2cbd3b378107076036d8b48376ec71f44be29dd03aa7e`
when rebuilding from the individual authorized original inputs.

```sh
# From repository root, with the original official archive in a local cache.
python3 -B plugins/city/tools/textures/pack-street-art.py /path/GraffitiSet001_1K-JPG.zip --authored build/HarborStreetArt/authored-source.png --industrial build/HarborGhostSigns100/source.png --letters /tmp/harbor-letters.png
python3 -B plugins/city/tools/textures/pack-street-art.py /path/GraffitiSet001_1K-JPG.zip --authored build/HarborStreetArt/authored-source.png --industrial build/HarborGhostSigns100/source.png --letters /tmp/harbor-letters.png --check
python3 -B plugins/city/tests/check-architecture.py
```

The same facade generator supports these alpha-blended decals without
changing the world format. It chooses them deterministically per facade,
favours factory and weathered/tenement walls, and leaves occupied facades,
service walls with potential garage doors, small detached homes and
skybridges undecorated. Ground-level decals must fit an explicitly solid
wall panel. Graffiti measure 4–8 m across the painted alpha silhouette, not the transparent
atlas cell. The generator preserves the art aspect ratio, fits the piece to the
blank span (one cladding bay on service walls), and skips sites too small for 4 m.
A roofline decal must fit the measured blind band. Keep
the door/window layouts and advertising intact rather than placing artwork
indiscriminately across them.

### Independent coastal and neighborhood storefront photographs

The append-only standalone photo records in `photo-records.json` carry the verified CC0-1.0 author, source-page link, original SHA-256 and exact crop measurements. Six compact rectified source photos produce eight runtime tiles: Michael Prewett's old dry cleaner, Jleewriter208's NYC display store, christian koch's green coffee shop, Jebulon's ornate Vienna shop window, Andy Li's Brighton café entrance, and Wroeter's Rotterdam takeaway counter. The sports and gifts tiles reuse the latter and the display store respectively, with newly typeset fictional category lettering on the photographed panels. They are category-only variants, not different photographs, and no new raw full-resolution photo is stored. The original 84 storefronts and generic 78-selection order are unchanged. Pavilion retail walls must match their surveyed category explicitly; an unknown category cannot fall back to an unrelated generic business. Geometry retains actual mapped entrances and ordinary unassigned side walls.

Repack standalone tiles without changing existing sheets: `python3 -B plugins/city/tools/textures/pack-building-facades.py plugins/buildings/textures --standalone-only`. Verify the catalogue and six actual building-plan footprints in the native `PavilionReview` (exact trade-specific material, real entrance tiles and all LODs).

A broad surveyed one-storey storefront with one tenant and one actual door is
composed as a single lease, not repeated complete photographs. The measured
recipe in `LCStorefrontPhoto.m` specifies separate sign, display-window,
optional skirt and entrance crops in source top-left UVs. One projecting sign
is centered above the surveyed lintel; the two flanks receive whole-size
calibrated display bays with ordinary textured masonry between them. The real
opening interval uses a compatible photographed glazed retail door, including
sidelights where needed, instead of an unrelated residential door or a false
service entrance. The source display and sign crops are scaled uniformly;
remaining wall area is filled by precise rectangle subtraction. Close relief,
window hit candidates and damage remain available; the flat and skyline
models preserve the composition without close recess geometry. Native tests
verify six actual pavilion signs/doors, crop aspect and non-overlap, original
84 materials/78 generic choices, and independent category-only variants.

### Industrial blind and exposed service walls

A whole-wall photograph showing a bottom masonry course or painted band is not
seamless in V. On truly blank enclosed factory faces, the three old composite
material choices are replaced by the catalogue's metric `photo_corrugated`
(3.2 m). For the two photographs depicting a brick footing, a single street-level
`photo_brick` plinth (4 m material) may remain in the actual building geometry;
upper blind roof bands do not receive a fictitious ground-floor plinth. The
building's address, real doors/windows, open fuel canopy and advertising rules
are unchanged. No new texture or collision primitive is required.

The city compiler marks only already solid long external industrial faces as
service cladding when three clear outward rays reach real road geometry through
an open forecourt (up to 30 m). The native service wall uses the same photographic
corrugation, a concrete footing, steel channels and sparse opaque high vents;
flat/skyline LODs simplify the vents rather than inventing openings. The shared
`LCIndustrialServiceWallLayout` returns the exact physical bay and unvented lower
band for subsequent decoration. The old deterministic mural is retained on
these explicitly verified solid service walls, while ordinary utility/door
walls remain excluded. Geometry checks verify metric surfaces, no physical
protrusion or invented entrance and bounded polygon budgets.

Use `make -f games/harbor-district/tests/Checks.mk industrial-facades` on a cooked
map and the opt-in `capture-city-review.sh MAP OUTPUT warehouses` for the three
matched native camera views. The `[harbor-warehouse]` push marker retains only
three compact screenshots for one day; ordinary CI retains nothing.

The industrial ghost signs appear only on already verified opaque exposed
service walls without an existing mural, within a real cladding bay below its
vent band. Their UV crops preserve measured source aspect, and both prior
graffiti and physical doors/solid geometry remain unchanged. No new texture
material slot or world-format field is necessary.


### Maintained detached villas

Three seeded families (Mediterranean plaster and loggia, traditional brick
with domestic sashes, and modern plaster) share the exact same surveyed forms,
entrance and collision-tested canopy. Family selection is independent of wall,
and clean plaster and casing occupy named material slots after weathered
plaster, not hardcoded atlas indices. The clean finish reuses existing CC0
photo plaster and a restrained stucco-grain sample; masonry plinths, close
projecting sills and fitted window crops keep visible material scale. No new
texture is required. Native geometry checks cover the actual villas and all
three detail levels; `[harbor-villa]` explicitly requests four matched native
photos (including a working-class control), not an ordinary CI artifact.

### Selectively illuminated marquee lettering

Two existing CC0-photographic storefront variants (`cc0-furniture-gallery` and
`cc0-boardwalk-gifts`, Jleewriter208 source, same original recorded SHA-256) carry
an explicit `nightEmission` value of 0.55 on their measured fascia rectangles.
Only the projected front panel of a surveyed public marquee receives the
appended shared material; its original diffuse photograph, UVs and vertex
visibility remain unchanged. The high-contrast bright lettering alone emits,
masked by the measured crop and a bounded photo-luminance threshold. The dark
panel, metal returns, windows, shutters, painted signs, distant whole-photo
LODs and industrial ghost signs are unaffected. No new texture, light node or
polygon; no new branding. The same city street-light clock drives the emission,
exactly zero at noon. Ambient-only AO and other existing shader layers remain.

This is a narrow physically plausible illuminated-letter pilot, not a claim
that the original photographed signs were powered at a specific time. Verify it
with `check-night-marquees.py` and the real-map `NightMarqueeReview` at fixed
hour 0 and 12, comparing `before.png` and `after.png` in each independent output
directory. The review toggles only the actual sign shader on a frozen scene.


### Open secondary street corners

The optional city-plan setting `urbanDesign.exposedSideWindows` resolves a
wide, genuinely exposed return of an addressed multi-storey commercial or
apartment building that is visible from its adjoining main street. The
existing direct normal-to-road and footpath tests remain unchanged. The
additional test requires a 5.5 m wall beside the actual primary corner,
8 m of continuous unobstructed exterior space, a fitted 0.32 m interior
reveal, and three independent clear diagonal lines to a real street axis
with paved sidewalks and road surface between. Detached homes, industrial
or garage walls, short inset wings, party walls and cramped service slots
are not added by this policy. The compiler emits the ordinary secondary
photographic elevation (no new entrance/tenant/door, window-only at street
level), with its existing floor grid, photo UVs and measured reveal. The
lot outlines, wall boundaries, roof, street frontage, garage and collision
records remain the source geometry.

### CC0 upper elevations

Scouser's [CC0 urban textures](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts)
supply nine distinct upper-storey photographs. Each opening was traced against its
own photograph. Their recess depths are authored, not surveyed from real buildings.
The redistributable runtime files are small JPEG crops; the source archive does not
belong in this repository. `plugins/buildings/art/elevation-sources.json` records
the archive, per-donor hashes, original pixel bounds, encoded images and opening measurements.
To rebuild, extract the archive locally, then run
`python3 plugins/city/tools/textures/photo_elevations.py <directory-with-donor-PNGs> <output>`.
PIL/libjpeg version changes can change JPEG bytes; inspect the crop before updating a hash.

Choose appearance once per building: near neighbours with similar style within a
streamed cell prefer different phases, and storey count plus photographic aspect
determine the fit. Alternate crops of one original have only one family vote.
Returns, partially exposed faces and lower LODs reuse that building's family;
photo UVs and measured apertures still determine its relief. Ground-floor
leases and independent building seeds are unaffected.

## Explicit floor boxes and calibrated photo modules

Each physical volume selects one photographic finish and one **numbered** storey
(F001–F144). Every typical floor repeats that module on every exposed side, even
across a chamfer or a neighbour's roofline. A measured full window keeps the
same width, sill and head. Independent street entrances, retail signs, garages,
balconies and existing footprint/roof geometry are not synthesised from this photo.

* `plugins/buildings/art/floor-strips.json` records complete top-down pixel bounds,
  whole bay boundaries, opening indices, original-to-rectified photo landmarks
  and final opening positions. Adjust this explicit data, not a crop heuristic.
* `plugins/buildings/art/masonry-swatches.json` contains one real, unglazed
  swatch **from each same photograph** for residual widths. The mesh contains a
  single pier quad per side and storey. A cached native repeat material preserves
  the photograph’s physical texel density in both directions. No adjacent window
  gets cropped or stretched to make the numbers add up, including at skyline LOD.
* `floor-photo-calibration.json` binds original and final JPEG bytes. The shipping
  catalogue contains only projected openings, complete bays and physical UVs.
  To reproduce: export the 26 matching pre-calibration JPGs from commit
  `0874caea9846097a8c63b32558916332c20a3caf`; run
  `python3 plugins/city/tools/textures/rectify_floor_photos.py <masters> <out>`.
  This resamples the project’s actual photographs, not manufactured wall art.
  No original duplicates, source archives or screenshot sheets go in the app.

## District architectural direction

`maps/Smena.json` assigns each authored district its own architectural
portfolio from `plugins/buildings/textures/district-art.json`. Related garden
or freight neighborhoods share a coherent vocabulary with different source
preferences, including weighted existing villa architecture. The traditional
center, market, financial core, workers' courts, rich ridge and beach do not
draw from one global random facade pool. Palette IDs are stable; the optional VBP6 bit
7 adds one byte after the fixed building header. Old unflagged packets retain
existing behavior. All other building geometry, access, seeds and land-use
records are unchanged. The four original core blocks identify their own art
region without moving or retagging their gameplay addresses.

Portfolio selection uses the actual complete volume, floor grid and its open
frontage: masonry arches/narrow punched sashes in Old Town, broad commercial
brick in the market, glass and copper banding in the offices, measured bronze
and concrete towers, working-class and garden block rhythms, real wood/plaster
for detached houses, robust corrugated freight siding. A source family receives
one vote regardless of its alternate crops. All courses/sides/LODs share one
calibrated source. Crop only measured whole bays; rare narrow volumes try another
compatible family rather than stretch glass. Opaque finish follows the selected
photo material family. Financial and freight office towers use the measured
non-balcony bronze/dark strips, not the apartment tower with repeated balcony
rails. Dense sources over 0.60 measured apertures per metre defer to another
complete same-district donor when a real exposed wall would exceed an estimate
of 280 such apertures. This preserves the small-scale glass rhythm where it
fits, without increasing the geometric cost of every broad tower.

Existing surveyed wall/window geometry, real door/garage records, storefront
leases and sign relief, industrial service panels, existing villa families and
physical roof details remain authoritative. New image bytes: zero. This uses the
existing licensed photographic and original art catalogue; it does not claim
that older legacy images have new licenses or attribution.


### Dedicated low-rise roofs
Five pitched roof finishes have measured complete periodic repeats and separate
restrained GL normal maps from the same CC0 scan, not pre-lit sphere previews
nor baked diffuse occlusion. Source/download and runtime SHA-256, exact repeat distances
and normal intensity are in `plugins/buildings/art/roof-sources.json`. Resize
the 1K color to the declared dimensions with Lanczos, JPEG96 4:4:4; resize
paired normal data to 256px with JPEG88 4:4:4. No source scan archive ships. The independent reproducible cooker is
`python3 plugins/city/tools/textures/pack-roof-materials.py LOCAL_CACHE --verify-only`.
The main facade packer fails closed if any pinned roof file differs; it never
reinstates retired roof PNGs from its old material cache.
The explicit district roof portfolios select from actual tiled/slate photos;
zinc housing uses real corrugated sheets, flat non-zinc decks use existing
roof membrane. Villa architectural families correlate with roof finish.
Roof and porch/eave UVs are measured along level courses and down the actual
pitch; flat roofing follows lot axes. Only genuine convex shared roof edges
receive a narrow joined ridge cap fitted inside the roof triangles, with no
change to parcel geometry, collision or height-bearing map data; no caps on
valleys, eaves, coplanar triangulation seams, flat-top bevels or distant LODs.

Review: `[harbor-roofs]` compares native actual roofs on an identical cooked
city, native street and roof-level survey cameras. The matched review also
checks every one-storey home, real roof face/UV correspondence, texture role
and material sampling, and added triangle budget, before/after.

### Detached high-end residential finish

Villa apertures and doors remain the fitted physical plan. Each villa family
selects a coherent measured sash photo (Mediterranean warm framing, traditional
wood/white sash, contemporary metal and curtains), not a strip of neighboring
commercial wall. The approved cell masks exclude the baked high-rise reflections
visible in the first native villa pass; only actual domestic curtains, blinds,
lamps, and plants remain. The named masks apply only to these measured 2×4 atlases. Paired French lights share one outer stone architrave: the
actual narrow masonry mullion remains intact and no jamb overlaps a glass area.
Entrances receive proportional masonry surrounds; modern houses use restrained
slender metal windows, shadow joints, and a fitted full-height timber or stone
entry field. Traditional homes have stone courses. Mediterranean main fronts
receive open inclined-louver shutters only where both leaves fit the real
opaque margins; folded leaves on a wide paired window use the existing painted
or timber finish and do not enter a window. Modern porch posts and residential
carport supports retain their verified extents with protective masonry shoes,
photo-derived charcoal iron members and a genuine wood-grained soffit. Use
the existing iron surface rather than the very dark joint texture on broad
structural faces so their shape remains legible in shade. The carport grain
follows its longest existing structural edge, not the world axes.
Exterior casing follows the real opening clearance and never covers a door,
resizes an aperture or alters the cooked collision/route packet. The optional
`[harbor-villa]` native survey audits all 126 villas and 29 actual carports at
three LODs against the accepted baseline; representative street and raised views
are captured with identical native cameras and unchanged physical map.
