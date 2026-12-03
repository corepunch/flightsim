"""The tile atlas, the placement table and the heightmap.

An entry of the placement table is a stored tile's number with two flags,
the reference's own encoding: bit 10 mirrors the tile left to right and bit 11
turns it upside down. Tiles are stored in the order the patches first use
them, 32 to a row, so the atlas reads as scattered pieces of the map exactly
as the extracted one does.
"""

import numpy as np
from PIL import Image

from .grid import HEIGHT_STEP, MAP_PATCHES, PATCH, PATCH_TILES, TILE
from .photo import EMPTY

INDEX, MIRROR, FLIP = 0x3FF, 0x400, 0x800
ATLAS_COLUMNS = 32
PATCH_SAMPLES = PATCH // HEIGHT_STEP    # height samples across a patch, far edge excluded


class Atlas:
    """Distinct tiles, each stored once in whichever orientation arrived first."""

    def __init__(self):
        self.tiles = []
        self._stored = {}

    def place(self, tile):
        for flags, view in ((0, tile), (MIRROR, tile[:, ::-1]), (FLIP, tile[::-1]), (MIRROR | FLIP, tile[::-1, ::-1])):
            stored = self._stored.get(view.tobytes())
            if stored is not None:
                return stored | flags
        if len(self.tiles) > INDEX:
            raise ValueError(f"the map needs more than {INDEX + 1} distinct tiles")
        self._stored[tile.tobytes()] = len(self.tiles)
        self.tiles.append(tile.copy())
        return len(self.tiles) - 1

    def place_patch(self, indexed):
        """The placement entries of one patch, storing the tiles it brings."""
        cut = indexed.reshape(PATCH_TILES, TILE, PATCH_TILES, TILE).transpose(0, 2, 1, 3)
        return np.array([[self.place(tile) for tile in row] for row in cut], np.uint16)

    def image(self, palette):
        rows = -(-len(self.tiles) // ATLAS_COLUMNS)
        sheet = np.full((rows * TILE, ATLAS_COLUMNS * TILE), EMPTY, np.uint8)
        for number, tile in enumerate(self.tiles):
            row, column = divmod(number, ATLAS_COLUMNS)
            sheet[row * TILE:(row + 1) * TILE, column * TILE:(column + 1) * TILE] = tile
        image = Image.fromarray(sheet)
        image.putpalette(palette.colours.ravel().tolist())
        image.info["transparency"] = bytes(palette.alpha.tolist())
        return image


def assemble(tiles, layout):
    """Lay tiles out by a placement table. `tiles` is (count, height, width, ...)."""
    picked = tiles[layout & INDEX]

    def where(flag):
        return ((layout & flag) > 0).reshape(layout.shape + (1,) * (picked.ndim - 2))

    picked = np.where(where(MIRROR), picked[:, :, :, ::-1], picked)
    picked = np.where(where(FLIP), picked[:, :, ::-1], picked)
    rows, columns, height, width = picked.shape[:4]
    return picked.swapaxes(1, 2).reshape(rows * height, columns * width, *picked.shape[4:])


def expand(grid, layouts):
    """The whole map's placement table from each slot's patch."""
    table = np.zeros((MAP_PATCHES * PATCH_TILES,) * 2, np.uint16)
    for (row, column), patch in np.ndenumerate(grid):
        table[row * PATCH_TILES:(row + 1) * PATCH_TILES,
              column * PATCH_TILES:(column + 1) * PATCH_TILES] = layouts[patch]
    return table


def heightmap(grid, samples, relief):
    """Heights of the whole map in centimetres, one more sample than cells so the far edges close."""
    size = MAP_PATCHES * PATCH_SAMPLES + 1
    heights = np.zeros((size, size), np.float32)
    for (row, column), patch in np.ndenumerate(grid):
        heights[row * PATCH_SAMPLES:(row + 1) * PATCH_SAMPLES + 1,
                column * PATCH_SAMPLES:(column + 1) * PATCH_SAMPLES + 1] = samples[patch]
    return np.rint(np.clip(heights * relief * 100, 0, 65535)).astype("<u2")
