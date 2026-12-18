# One-storey storefront photos

The masters come from Scouser's [Free Urban Textures](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts)
on OpenGameArt, released under CC0. Keep the original ZIP in
`build/TextureCache/HarborDistrict/buildings-apartments-shopfronts-shutters.zip`.
The [packer](../../Tools/Textures/pack_storefronts.py) checks its SHA-256 digest.

The 32 JPEGs cover shopfronts, shutters, a garage, a pub, a showroom
and a restaurant window. Use [sizes.csv](sizes.csv) to fit the original
photo aspect to the bay in metres. A bay is 256 texels high and 256
wide, or 512 wide for a photo at least 1.4 times as wide as it is high.

Run the following from the repository root with Python 3.12, Pillow
and sips on macOS.

```sh
python3 -B Games/HarborDistrict/Tools/Textures/pack_storefronts.py \
  build/TextureCache/HarborDistrict/buildings-apartments-shopfronts-shutters.zip
```

Omit the ZIP argument to repack the checked-in photos into
[`shop-windows.jpg`](../../Data/Architecture/shop-windows.jpg).
The 1024 × 512 sheet holds two wide and four square source cells at their
original packed size. [ShopDisplay](../../Swift/RegionalWindows.swift)
uses the glass rectangles and the source ratios from `sizes.csv`.
Keep the original business names outside the sampled area. Run
`Tests/check-storefronts.py` and `Tests/check-architecture.py` from the game
directory to check both the source library and shipping textures.
