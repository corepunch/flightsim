#!/usr/bin/env python3
"""Pack whole CC0 facade grids. See FACADES.md for the source archives."""
from pathlib import Path
import sys
from PIL import Image, ImageChops

# Source bounds follow pier and floor centres. Negative coordinates wrap
# an already periodic texture to put the first seam between openings.
tiles = [
    ('PoorHouse/concrete', 'building_office10', (0, 10, 1024, 1169), (512, 512)),
    ('PoorHouse/gallery', 'apartments7', (55, 119, 969, 1463), (512, 1024)),
    ('PoorHouse/loggia', 'balkons1', (0, -32, 1024, 992), (512, 512)),
    ('PoorHouse/pebble', 'apartments4', (171, 53, 853, 863), (512, 512)),
    ('PoorHouse/slate', 'apartment_block6', (198, 93, 411, 932), (256, 1024)),
    ('MidHouse/balcony', 'apartments8', (27, 105, 997, 889), (512, 1024)),
    ('MidHouse/blinds', 'building_windows_01', (-15, -47, 1009, 1243), (1024, 1024)),
    ('MidHouse/buff', 'building_office7', (24, 28, 994, 748), (512, 512)),
    ('MidHouse/claret', 'apartments2-2', (375, 14, 649, 728), (256, 512)),
    ('MidHouse/court', 'apartments1', (0, -17, 415, 644), (512, 512)),
    ('MidHouse/cream', 'my16wins5', (0, -20, 1024, 1004), (512, 512)),
    ('MidHouse/inlay', 'apartments9', (197, 10, 871, 719), (512, 512)),
    ('MidHouse/jade', 'building_office3', (0, 127, 1024, 967), (512, 512)),
    ('MidHouse/terrace', 'apartments5', (0, 83, 1024, 1167), (512, 1024)),
    ('RichHouse/alabaster', 'building_dock_apartments2', (-126, 3, 126, 719), (256, 512)),
    ('RichHouse/azure', 'building_construction', (-162, -18, 163, 1181), (256, 1024)),
    ('RichHouse/ivory', 'building_office2', (14, 0, 490, 1024), (512, 512)),
    ('RichHouse/bronze', 'building_mirrored', (126, 52, 899, 1395), (512, 1024)),
    ('RichHouse/dock', 'building_dock_apartments', (19, 97, 1581, 960), (1024, 512)),
    ('RichHouse/limestone', 'building_liver', (0, 195, 512, 809), (512, 512)),
    ('RichHouse/ribbon', 'building_office8', (-1, -8, 511, 504), (512, 512)),
    ('Industrial/curtain', 'building_lh1', (0, -55, 1024, 627), (1024, 512),
     (0, 0, 1024, 153), (0, 153, 1024, 315), (0, 315, 1024, 497), (0, 497, 1024, 682)),
    ('Industrial/quay', 'apartment_block7', (148, -26, 875, 518), (256, 512), (0, 0, 287, 544), (440, 0, 727, 544)),
    ('Industrial/works', 'building_jmu', (88, 143, 936, 711), (512, 512)),
    ('Industrial/graphite', 'building_jmu2', (177, -11, 848, 556), (512, 512)),
    ('Industrial/mill', 'building_office11', (9, -18, 1015, 841), (512, 512)),
    ('Industrial/steel', 'building_office9', (0, 0, 1024, 617), (1024, 512)),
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
    for name, file, bounds, size, *sections in tiles:
        with Image.open(source / (file+'.png')) as image:
            left, top, right, bottom = bounds
            assert right-left <= image.width and bottom-top <= image.height
            tile = ImageChops.offset(image.convert('RGB'), -left, -top)
            tile = tile.crop((0, 0, right-left, bottom-top))
            # Fit unequal storeys or separated bays to equal intervals.
            if sections:
                row = sections[0][2] == tile.width
                w, h = size
                step = (h if row else w) // len(sections)
                result = Image.new("RGB",size)
                for i, box in enumerate(sections):
                    span = (w,step) if row else (step,h)
                    origin = (0,i*step) if row else (i*step,0)
                    result.paste(tile.crop(box).resize(span,Image.Resampling.LANCZOS),origin)
                tile = result
            else:
                tile = tile.resize(size,Image.Resampling.LANCZOS)
            path = output / (name+'-facade.jpg')
            path.parent.mkdir(parents=True,exist_ok=True)
            join_edges(tile).save(path, quality=93, subsampling=0)


if __name__ == '__main__':
    pack(*map(Path, sys.argv[1:]))
