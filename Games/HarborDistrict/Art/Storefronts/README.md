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

## Interior views for surveyed shops

The game uses the following [CC0](https://polyhaven.com/license) photographic
panoramas from Poly Haven inside shop windows. These are separate from the
Scouser library of complete exterior fronts.

| Panorama | Atlas cells, numbered from zero |
| --- | --- |
| [Comfy Cafe](https://polyhaven.com/a/comfy_cafe) | 0–2 |
| [Warm Restaurant](https://polyhaven.com/a/warm_restaurant) | 3–4 |
| [Witsand Woolshop](https://polyhaven.com/a/witsand_woolshop) | 5–8 |
| [Decor Shop](https://polyhaven.com/a/decor_shop) | 9–12 |
| [Phone Shop](https://polyhaven.com/a/phone_shop) | 13–15 |

Keep the tonemapped JPEGs from
`https://dl.polyhaven.org/file/ph-assets/HDRIs/extra/Tonemapped%20JPG/<name>.jpg`
under `build/TextureCache/HarborDistrict/Interiors`. The packer checks each
source against its Poly Haven digest. Omit the ZIP argument to rebuild just
[shop-windows.jpg](../../Data/Architecture/shop-windows.jpg). Each square
perspective view occupies 256 × 256 pixels in the 1024 × 1024 sheet.
[ShopDisplay.fit](../../Swift/RegionalWindows.swift) crops each view to the
opening with a margin for mip filtering. Run `Tests/check-storefronts.py`
and `Tests/check-architecture.py` from the game directory.
