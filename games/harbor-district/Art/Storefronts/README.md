# One-storey street textures

The [building sheets](../../FACADES.md#harbor-district-building-sheets)
supply complete storefronts, shutters and service doors. The
[packer](../../../../plugins/city/tools/textures/pack-building-facades.py) records each
shop’s aspect, trades, sign and display rectangle in the
[catalogue](../../../../plugins/buildings/textures/architecture/catalog.json).

## Street-facing shop windows

At street level [StorefrontPhoto.uv](../../../../plugins/buildings/src/StorefrontPhoto.swift)
fits a display crop to each opening. The wall mesh supplies the doors,
surrounds and recesses. [ShopFront](../../../../plugins/buildings/src/RegionalStorefronts.swift)
selects signs and awnings for each tenant. The skyline uses complete shop
images fitted to the available frontage.

Run `Tests/check.sh assets` from the game directory. For an explicitly
requested visual review check both distances with `SurveyReview` using
`Data/Maps/Smena --streets <output-directory>`.

## Shop signs

[shop-signs.jpg](../../../../plugins/buildings/textures/architecture/shop-signs.jpg) contains original
fictional sign artwork made with OpenAI ImageGen. The storefront sheets above
supply the shop windows. No reference game pixels ship in the sign sheet.

[pack-shop-signs.swift](../../../../plugins/city/tools/textures/pack-shop-signs.swift) takes
six 1536 × 1024 masters in catalogue order (restaurants, counters, merchants,
hotels and banks, services, local food), a square emblem master and an output
JPEG path. Each input has 16 cells in reading order. Sign masters have two
columns and eight rows. Emblems have four columns and four rows.

The shared 2048 × 1024 sheet keeps 312 × 56 texels for the type and illustrations
across a roughly six-metre marquee, and 56 × 56 for a side emblem. Four pixels
of padding protect each edge during mip filtering. Keep each column and row
aligned with [ShopPrint](../../../../plugins/buildings/src/RegionalFacades.swift) when revising a design.

## Hotel fascias

The [ImageGen print master](../../../../plugins/buildings/art/hotel-fascias.png)
has the same eight hotels in the same order as the first eight cells of the
hotel column on the shop sheet. Each strip includes the name, trim and end
decoration. Keep lettering out of the outer 112 texels at each end of the
504 × 56 packed print. [hotelCanopy](../../../../plugins/buildings/src/LCMarquee.swift)
uses those ends for the returns. The full width keeps about 50 texels per
metre on a ten-metre canopy. The same four-pixel gutters protect all rows.

Repack from the repository root with the sign packer.

```sh
swift plugins/city/tools/textures/pack-shop-signs.swift plugins/buildings/art/hotel-fascias.png plugins/buildings/textures/architecture/hotel-fascias.jpg
```

## Cinema and corner fascias

The [ImageGen masters](../../../../plugins/buildings/art/marquees) include the
lettering, borders, lighting and illustrations. Each line in a packing list
names a source sheet and gives its nine horizontal cut positions in pixels
from the top. The packer crops two pixels inside each cell and extrudes
four pixels around the packed print for mip filtering.

The cinema sheet holds four titles in the same order for each shape.
The angled canopy uses the first four rows and the rounded one uses the last
four. A 504 × 56 strip spans the full path, about twelve metres including
returns. Keep the title and showtimes in the middle half of each strip.

Corner signs follow the six shop columns and use the same 312 × 56 print area
as the shop sheet. Both streets show the name. Keep the outer six percent of
each end free of lettering so the decoration can wrap around the corner.

Repack from the repository root with the sign packer.

```sh
for sheet in cinema corner; do
    swift plugins/city/tools/textures/pack-shop-signs.swift plugins/buildings/art/marquees/$sheet.txt plugins/buildings/textures/architecture/$sheet-fascias.jpg
done
```
