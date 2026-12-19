# One-storey street textures

The [building sheets](../../FACADES.md#harbor-district-building-sheets)
supply complete storefronts, shutters and service doors. The
[packer](../../Tools/Textures/pack-building-facades.py) records each
shop’s aspect, trades, sign and display rectangle in the
[catalogue](../../../../Plugins/Buildings/Textures/Architecture/catalog.json).

## Street-facing shop windows

At street level [StorefrontPhoto.uv](../../../../Plugins/Buildings/src/StorefrontPhoto.swift)
fits a display crop to each opening. The wall mesh supplies the doors,
surrounds and recesses. [ShopFront](../../../../Plugins/Buildings/src/RegionalStorefronts.swift)
selects signs and awnings for each tenant. The skyline uses complete shop
images fitted to the available frontage.

Run `Tests/check.sh assets` from the game directory. For an explicitly
requested visual review check both distances with `SurveyReview` using
`Data/Maps/Smena --streets <output-directory>`.

## Shop signs

[shop-signs.jpg](../../../../Plugins/Buildings/Textures/Architecture/shop-signs.jpg) contains original
fictional sign artwork made with OpenAI ImageGen. The storefront sheets above
supply the shop windows. No reference game pixels ship in the sign sheet.

[pack-shop-signs.swift](../../Tools/Textures/pack-shop-signs.swift) takes
six 1536 × 1024 masters in catalogue order (restaurants, counters, merchants,
hotels and banks, services, local food), a square emblem master and an output
JPEG path. Each input has 16 cells in reading order. Sign masters have two
columns and eight rows. Emblems have four columns and four rows.

The shared 2048 × 1024 sheet keeps 312 × 56 texels for the type and illustrations
across a roughly six-metre marquee, and 56 × 56 for a side emblem. Four pixels
of padding protect each edge during mip filtering. Keep each column and row
aligned with [ShopPrint](../../../../Plugins/Buildings/src/RegionalFacades.swift) when revising a design.
