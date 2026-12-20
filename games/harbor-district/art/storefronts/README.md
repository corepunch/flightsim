# One-storey street textures

The [building sheets](../../FACADES.md#harbor-district-building-sheets)
supply complete storefronts, shutters and service doors. The
[packer](../../../../plugins/city/tools/textures/pack-building-facades.py) records each
shop’s aspect, trades, fascia crop and display rectangle in the
[catalogue](../../../../plugins/buildings/textures/catalog.json).

## Street-facing shop windows

[LCStreetTiles](../../../../plugins/buildings/src/LCStorefrontPhoto.m) fits whole
photographs across each tenant’s frontage at all distances. The glass measurement
locates damage on that photograph. Keep the door, surround, lettering and
fascia in the image. On public frontages, Buildings and Harbor share the
shop projection and the marquee above the glass. The marquee is the measured
fascia crop of that same photograph. The packer samples the crop’s perimeter
for the board’s edge color and uses the finish specified in the
[photo records](../../../../plugins/buildings/art/building-sheets/photo-records.json).
For blank panels, the packer fits the recorded lettering into the crop.
Service doors and shutters have no sign. The skyline keeps only the whole photograph.

Run `tests/check.sh assets` from the game directory. For an explicitly
requested visual review check both distances with `SurveyReview` using
`data/maps/smena --streets <output-directory>`.
