# Urban building photographs

These are all 111 photographs from Scouser’s CC0 [Free Urban Textures](https://opengameart.org/content/free-urban-textures-buildings-apartments-shop-fronts).
The JPEGs keep the original filenames and full image bounds. The local
[GTA III material inventory](../../../../Tools/SanAndreasViewer/README.md)
shows 128 × 128 as the most common size for building, shop and door textures.

Use [sizes.csv](sizes.csv) to restore the photograph's proportions on a wall.
For example, the width of a full photo at a given height is
`height × source_width / source_height`. The square image stores the whole
view, including both ends of a wide frontage.

This library stays outside the app bundle. Use the original PNGs for
[repeating façades](../../FACADES.md#opengameart-building-textures) and
[street-level crops](../Storefronts/README.md) so each retains its measured
window and door positions.

To rebuild from the extracted [source pack](../Storefronts/README.md#cc0-inputs),
run these commands from the game directory on macOS.

```sh
Tools/Textures/pack-urban-textures.sh /path/to/buildings-apartments-shopfronts-shutters
python3 -B Tests/check-facade-catalog.py
```
