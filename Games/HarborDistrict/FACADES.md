# Photo-led façade study

GTA III PC's original Portland tenement `ind_newtenement05` has 765
triangles across its full near mesh (including ground and steps), and
`LOD_newtenement05` has 80. Two near triangles cover a wall that repeats
the 128×128 four-window `ind_tenred128` texture twice each way. A full
storefront (sign, merchandise, glazing and door) similarly occupies one
tile. A distant façade uses a 64×64 composite. The PC disc confirms the
texture treatment, not the original photographs' provenance. The bistro
and factory show the technique scales across styles. No GTA asset is
bundled.

## Harbor test faces

- Mercer Deli: lightly weathered painted brick and varied sash windows from
  a rectified building photo. Original photographic wood panels and glazing
  form the shop bays, with the original retailer's signage removed. The
  street has one small sign, not an awning or duplicate corner billboard. The
  south storefront keeps the 4.4 × 1.55 m walkable vestibule and closed door;
  the door, lintel and jambs have physical depth. The four upper elevations
  share a [mitered cornice and upper-storey overhang](FACADE_WORKFLOW.md).
  The wall grows by 36 cm per side above the shops and the stepped band
  projects up to another 25.5 cm.
- Exchange House, Cooper Brick, and Ledger Annex: each of the three
  existing neighboring lots has four photographic elevations. Prebaked
  courses are individually cropped, re-ordered, mirrored, and graded,
  so the returns use the same material family without duplicating the
  street elevations. Exchange House uses cream concrete ribbon glazing,
  Cooper Brick uses brick with grouped industrial panes, and Ledger Annex
  uses close-set metal sash over dark spandrels. The cooker emits all measured bays and clips street windows around
  the solid entrance doors. The openings survive the detail transition.
- East Port freight building: full photos on two exposed elevations.
  The photos place window recesses, landings, stepped steel flights with
  rails, and a drainpipe. Small grilles and muntins remain painted. Both
  levels keep the steelwork and the same photographs.

Coordinates in `Data/Facades/facades.json` are normalized
`[left, top, right, bottom]` in the image. Positive depth projects from
the wall and negative depth recesses into it. Both levels retain the openings and perimeter profiles.
The vestibule is a real collision cutout; streets and mission routes
are unchanged.

## Reproduce the runtime assets

Put the original inputs listed below in one local directory with their
listed filenames. In the FlightSim root, use Python 3 and Pillow:

```sh
python3 Games/HarborDistrict/Tools/cook-facades.py /path/to/inputs Games/HarborDistrict/Data/Facades
```

The game never downloads or executes anything to build its façades.

| Source | Inputs | Rights |
| --- | --- | --- |
| [Free Urban Textures, Scouser on OpenGameArt](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts) | [`shop_front3.png`](https://opengameart.org/sites/default/files/oga-textures/34275/shop_front3.png) and [`shop_front5.png`](https://opengameart.org/sites/default/files/oga-textures/34275/shop_front5.png), cropped for Mercer’s sash, painted brick, returns, shop glazing and woodwork | [CC0 1.0](https://creativecommons.org/publicdomain/zero/1.0/) |
| [Free Urban Textures, Scouser on OpenGameArt](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts) | [`building_office2.png`](https://opengameart.org/sites/default/files/oga-textures/34275/building_office2.png) (Exchange House), [`building_side2.png`](https://opengameart.org/sites/default/files/oga-textures/34275/building_side2.png) and [`shop_front7.png`](https://opengameart.org/sites/default/files/oga-textures/34275/shop_front7.png) (Cooper Brick), and [`building_office5.png`](https://opengameart.org/sites/default/files/oga-textures/34275/building_office5.png) (Ledger Annex), all from [the publisher's photo collection](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts) | CC0 1.0 per source |
| [Industrial fire escape, PxHere / CC0-Photographers](https://pxhere.com/en/photo/1164453) | `1164453.jpg` (publisher 1200×818 rendition) | CC0 1.0 per source |
| [Brick industrial wall, PxHere / CC0-Photographers](https://pxhere.com/en/photo/1410146) | `1410146.jpg` (publisher 1200×800 rendition) | CC0 1.0 per source |

## One building plan

[BuildingPlan.swift](Swift/BuildingPlan.swift) resolves the footprint, podium,
setback, roof size, entrance and four elevations from the lot. A floor fits a
whole number of window bays into its available width. A measured elevation
supplies calibrated bay positions from the photograph. Both sources feed
`WindowShell.opening` in metres. Only the surrounding wall UVs and layout
inputs differ. The same opening builds its jambs, sash, plastered sill, glass
and interior treatment. A solid doorway has `door: true` in the catalogue.

[WindowRooms.swift](Swift/WindowRooms.swift) batches room geometry and
reflective panes per building. `BuildingPlan.planRooms` divides each floor
at the piers and pairs the end windows on adjoining elevations. Their shared
rectangular room keeps both apertures at their measured heights. Both
retain a sightline even when partly covered.
Walk-in floors retain their existing furniture, entrances
and collision. Upper rooms are visible from outside and have no navigation.
The same glass and room shells stay in place at both distances. The near
tier adds interior doors and full frame and sill relief.

[WindowCoverings.swift](Swift/WindowCoverings.swift) samples the vertical
fabric, slats and translucent pane in cells 1, 4 and 2 (zero-based) of
`Data/Architecture/panes.jpg`, all from Scouser's CC0 `building_office5.png`.
Opaque coverings replace hidden rooms. Parted curtains and raised blinds
keep their room. See [window selection](FACADE_WORKFLOW.md#window-selection).

The approved interior art exception is `Data/Interiors/rooms.jpg`, a 2048 px
square version of the project's generated perspective study. Each of its
32 cells measures 512 by 256 pixels. The shader uses the measured rear-wall
corners to project each cell over five surfaces. It uses the original
627-pixel calibration grid before normalization. The sheet is original
generated artwork, separate from the CC0 exterior photographs. Interior
doors sample the existing Mercer door photograph.

The six 256 px `Data/Interiors/{px,nx,py,ny,pz,nz}.png` files are a static
environment capture from a Harbor District intersection with moving objects
hidden. One sample follows the reflected view vector. Sky visibility attenuates
its radiance independently of the angle-dependent opacity. This approximates
a dark opposite wall without a live reflected scene.

The horizon bake reuses ray intersections up each wall column. Local recess
and sill AO multiply this exposure. Both detail levels use the fine wall
plaster at its original brightness. The grain wraps over the top, front,
ends and underside in metres. Contact shade tapers at the
ends and fades within 1.6 times the projection. See [ground AO](STREETS.md#static-vertex-ao).

## Surface scale and contact shading

The engine measures distances in metres. Decode the seven square source
photos at 256 × 256 and map a tile over 2 × 2 m. One metre of generated
wall, window trim, floor, ceiling, sill or furnishing gets 128 texels.
Larger tiles cover more metres at this same [texel density](CITY_GUIDE.md#keep-tiled-textures-at-128-texels-per-metre).
Mercer's 144 × 376 brick crop covers 1.125 × 2.9375 m.
Derive the UVs from surface positions so splitting a wall at a window
does not restart the pattern. Rectified elevations, shop photographs,
lettering and projected room images have their own calibrated coordinates.

Historic lots, ordinary terraces and masonry styles 0 and 4 use narrower
sash windows, deeper reveals, projecting headers and horizontal courses.
The six signed promenade businesses use wider windows. See the
[street character rules](CITY_GUIDE.md#choose-the-street-character). The same wall
shader samples Concrete Wall 006 and Concrete Floor 02 at different scales
for stains and mineral marks. Runoff starts at the ends of the modeled
sills. The wear layer does not require separate decal surfaces.

The floor and ceiling end at the inside lining. Only the facade owns the
outer face. For each walk-in room, reuse the solid parts of the window
wall and the fixture boxes to bake contact shading. Exterior wall vertices
also sample nearby trim at its projected edges and across the falloff.
[BuildingAO.h](Swift/BuildingAO.h) integrates the projected angle of each
solid in twelve directions within 72 cm. Taking the strongest sector
contribution approximates combined occlusion and avoids counting coincident
faces twice. This is a local term in addition to the district sky bake.

## Exterior sources

`Data/Architecture` includes the following original 1K JPG diffuse downloads
under their asset IDs. [Poly Haven licenses the assets as CC0](https://polyhaven.com/license).
For each ID the download is
`https://dl.polyhaven.org/file/ph-assets/Textures/jpg/1k/{id}/{id}_diff_1k.jpg`;
save it as `{id}.jpg`. Preserve the source photos unmodified.

| Photo | Artist | Use |
| --- | --- | --- |
| [Red Brick 03](https://polyhaven.com/a/red_brick_03) | Rob Tuytel | Alley return and brick terraces, 2 m repeat |
| [Brick Wall 001](https://polyhaven.com/a/brick_wall_001) | Dimitrios Savva, processed by Rob Tuytel | Chipped brick, 14 courses over 2 m |
| [Plastered Wall 02](https://polyhaven.com/a/plastered_wall_02) | Charlotte Baglioni | Plaster, sash, reveals, window sills and cornice, 2 m |
| [Concrete Wall 004](https://polyhaven.com/a/concrete_wall_004) | Charlotte Baglioni, processed by Dario Barresi | Painted block and ledges, 2 m |
| [Concrete Wall 006](https://polyhaven.com/a/concrete_wall_006) | Charlotte Baglioni, processed by Dario Barresi | Cast wall, fascia and roof, 2 m |
| [Concrete Floor 02](https://polyhaven.com/a/concrete_floor_02) | Rob Tuytel | Roof deck and interior floors, 2 m. Also supplies grain for wall weathering and roads. |
| [Metal Plate 02](https://polyhaven.com/a/metal_plate_02) | Rob Tuytel | Metalwork, 2 m |

The remaining two JPGs are crops from Scouser's CC0 collection linked above.
Use `shop_front5.png`, `building_side2.png`,
`building_office2.png` and `building_office5.png`. From the HarborDistrict
directory run:

```sh
python3 Tools/pack-architecture.py /path/to/inputs Data/Architecture
python3 Tests/check-architecture.py
```

The packer crops one shop display and packs ten genuine
window/trim samples in a 5 × 2 sheet. Window coverings sample that sheet. Its per-cell crop margin keeps adjacent
images apart during mip filtering. Check the right wall with the default
and ambient-only frames from `Tests/check-street-ao-render.sh`. Asphalt,
pavement and curbs use [the same photographs as the authored block](STREETS.md).
