# Elevated station finishes

The repeating surfaces come from [Poly Haven's CC0 collection](https://polyhaven.com/license).
Use the 1K JPG diffuse maps from the asset pages below.

| Source | Runtime texture | Coverage |
| --- | --- | --- |
| [Weathered Planks](https://polyhaven.com/a/weathered_planks) | deck.jpg | 256 px per 2 m, boards across the platform |
| [Green Metal Rust](https://polyhaven.com/a/green_metal_rust) | steel.jpg | 128 px per metre of painted steel |
| [Corrugated Iron 02](https://polyhaven.com/a/corrugated_iron_02) | roof.jpg | 256 px per 2 m, ribs down the slope |
| [Long White Tiles](https://polyhaven.com/a/long_white_tiles) | tile.jpg | 256 px per 2 m of windscreen or return |
| Long White Tiles with original TIDE and DOCK prints | wall.jpg | Two 512 × 256 panels, one per face of the stair enclosure |

The longer prints retain the grout scale across a roughly four-metre wall.
The packer rasterizes Arial Black and Impact from macOS. No font files ship.
The game draws each station name from the district data in Helvetica Neue Bold.
The blue platform edge uses the shared tactile paving shader.

Run from the repository root with Pillow and the original maps in the build cache.

```sh
python3 -B Games/harbor-district/Tools/Textures/pack-stations.py
```

The cache path is `build/TextureCache/HarborDistrict/Rail/<asset>_diff_1k.jpg`.
Each asset name is the final path component of its source page.
