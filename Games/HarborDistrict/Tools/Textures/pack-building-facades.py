#!/usr/bin/env python3
"""Pack whole CC0 facade grids. See FACADES.md for the source archives."""
from pathlib import Path
import sys
from PIL import Image, ImageChops

# Source bounds follow pier and floor centres. Negative coordinates wrap
# an already periodic texture to put the first seam between openings.
tiles = [
    ('dock', 'building_dock_apartments', (19, 97, 1581, 960), (1024, 512)),
    ('buff', 'building_office7', (24, 28, 994, 748), (512, 512)),
    ('ribbon', 'building_office8', (-1, -8, 511, 504), (512, 512)),
    ('steel', 'building_office9', (0, 0, 1024, 617), (1024, 512)),
    ('mill', 'building_office11', (9, -18, 1015, 841), (512, 512)),
    ('bronze', 'building_mirrored', (126, 52, 899, 1395), (512, 1024)),
    ('claret', 'apartments2-2', (375, 14, 649, 728), (256, 512)),
    ('pebble', 'apartments4', (171, 53, 853, 863), (512, 512)),
    ('terrace', 'apartments5', (0, 83, 1024, 1167), (512, 1024)),
    ('gallery', 'apartments7', (55, 119, 969, 1463), (512, 1024)),
    ('balcony', 'apartments8', (27, 105, 997, 889), (512, 1024)),
    ('inlay', 'apartments9', (197, 10, 871, 719), (512, 512)),
    ('blinds', 'building_windows_01', (-15, -47, 1009, 1243), (1024, 1024)),
    ('cream', 'my16wins5', (0, -20, 1024, 1004), (512, 512)),
    ('loggia', 'balkons1', (0, -32, 1024, 992), (512, 512)),
]


def join_edges(tile):
    # Equalize the two outer texels, fading out within the mortar joint.
    for _ in range(2):
        for i in range(4):
            x = tile.width - 1 - i
            left = tile.crop((i, 0, i+1, tile.height))
            right = tile.crop((x, 0, x+1, tile.height))
            weight = 0.5 * (1-i/4)
            tile.paste(Image.blend(left, right, weight), (i, 0))
            tile.paste(Image.blend(right, left, weight), (x, 0))
        tile = tile.transpose(Image.Transpose.TRANSPOSE)
    return tile


def pack(source, output):
    for name, file, bounds, size in tiles:
        with Image.open(source / (file+'.png')) as image:
            left, top, right, bottom = bounds
            assert right-left <= image.width and bottom-top <= image.height
            tile = ImageChops.offset(image.convert('RGB'), -left, -top)
            tile = tile.crop((0, 0, right-left, bottom-top)).resize(size, Image.Resampling.LANCZOS)
            join_edges(tile).save(output / (name+'-facade.jpg'), quality=93, subsampling=0)


if __name__ == '__main__':
    pack(*map(Path, sys.argv[1:]))
