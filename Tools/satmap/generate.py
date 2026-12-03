"""Generate a map and write it out.

    tiles.png       the indexed atlas, 64 × 64 tiles in storage order, water half transparent
    layout.png      16-bit placement table, one entry per map cell (tiles.py gives the bits)
    heightmap.png   16-bit heights in centimetres, two samples per cell and the closing edge
    map.json        which patch fills each slot and what each patch added to the atlas
    hero.png        the four by four patches around the airfield and the lake, every texel
    overhead.png    the whole map, eight texels to a tile
"""

import json

import numpy as np
from PIL import Image

from .grid import MAP_PATCHES, PATCH_TILES, TILE
from .layers import World, build, height_samples
from .paint import render
from .patches import AIRFIELD_SLOT, arrange, countryside
from .photo import Palette, develop
from .tiles import ATLAS_COLUMNS, FLIP, MIRROR, Atlas, assemble, expand, heightmap

PREVIEW_TILE = 8    # texels across a tile in overhead.png


def _check(patches, layouts, indexed, samples, tiles):
    """The properties the format rests on; a failure is a bug in a layer, not bad luck."""
    ring = np.ones((PATCH_TILES, PATCH_TILES), bool)
    ring[1:-1, 1:-1] = False
    edge = np.ones(samples[0].shape, bool)
    edge[1:-1, 1:-1] = False
    for patch, layout, picture, heights in zip(patches, layouts, indexed, samples):
        if not np.array_equal(layout[ring], layouts[0][ring]):
            raise RuntimeError(f"patch {patch.name} changed its border tiles")
        if not np.array_equal(heights[edge], samples[0][edge]):
            raise RuntimeError(f"patch {patch.name} changed its border heights")
        if not np.array_equal(assemble(tiles, layout), picture):
            raise RuntimeError(f"patch {patch.name} does not reassemble from the atlas")


def generate(output, seed, scale, relief, report=print):
    world = World(seed, scale)
    patches = countryside(world)
    grid = arrange(seed, patches)
    pictures, waters, samples = [], [], []
    for patch in patches:
        layers = build(world, patch.stamps) if patch.stamps else world.base
        pictures.append(develop(world, render(world, layers)))
        waters.append(world.canvas.reduce(layers.water.astype(np.float32)) > 0.5)
        samples.append(height_samples(world, layers))
        report(f"painted {patch.name}")

    palette = Palette(pictures, waters)
    indexed = [palette.index(picture, water) for picture, water in zip(pictures, waters)]
    atlas = Atlas()
    layouts, added = [], []
    for picture in indexed:
        before = len(atlas.tiles)
        layouts.append(atlas.place_patch(picture))
        added.append(len(atlas.tiles) - before)
    tiles = np.stack(atlas.tiles)
    _check(patches, layouts, indexed, samples, tiles)
    table = expand(grid, layouts)

    output.mkdir(parents=True, exist_ok=True)
    atlas.image(palette).save(output / "tiles.png")
    Image.fromarray(table.astype("<u2")).save(output / "layout.png")
    Image.fromarray(heightmap(grid, samples, relief)).save(output / "heightmap.png")
    uses = np.bincount(grid.ravel(), minlength=len(patches))
    (output / "map.json").write_text(json.dumps({
        "seed": seed, "tile": TILE, "atlasColumns": ATLAS_COLUMNS, "tiles": len(tiles),
        "patchTiles": PATCH_TILES, "heightUnit": 0.01,
        "patches": [{"name": patch.name, "stamps": [stamp.kind for stamp in patch.stamps],
                     "newTiles": new, "uses": int(used)} for patch, new, used in zip(patches, added, uses)],
        "grid": grid.tolist(),
    }, indent=2) + "\n")

    colours = palette.colours[tiles]
    row, column = (AIRFIELD_SLOT[0] - 1) * PATCH_TILES, (AIRFIELD_SLOT[1] - 1) * PATCH_TILES
    window = table[row:row + 4 * PATCH_TILES, column:column + 4 * PATCH_TILES]
    Image.fromarray(assemble(colours, window)).save(output / "hero.png")
    step = TILE // PREVIEW_TILE
    small = colours.reshape(-1, PREVIEW_TILE, step, PREVIEW_TILE, step, 3).mean(axis=(2, 4))
    Image.fromarray(assemble(np.uint8(np.rint(small)), table)).save(output / "overhead.png")

    cells = (MAP_PATCHES * PATCH_TILES) ** 2
    turned = int(((table & (MIRROR | FLIP)) > 0).sum())
    report(f"{cells:,} placements, {len(tiles):,} stored tiles, {turned:,} placed mirrored, "
           f"{len(patches)} patches, {table.shape[0] * 2 + 1}² heights")
