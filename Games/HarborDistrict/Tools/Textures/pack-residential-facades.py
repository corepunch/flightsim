#!/usr/bin/env python3
"""Pack whole storeys and bays of the supplied apartment fronts into regular grids."""
from pathlib import Path
from PIL import Image

game = Path(__file__).resolve().parents[2]


def pack(name, floors, top, bottom):
    # Pier centres drift across the original frame. Sample each storey
    # between the same piers so the renderer can use equal-width bays.
    with Image.open(game / 'Art/Facades' / (name + '.png')) as source:
        assert source.size == (518, 740) and len(top) == len(bottom)
        width = len(top) - 1
        height = len(floors) - 1
        mesh = []
        for j, (y, end) in enumerate(zip(floors, floors[1:])):
            def point(i, v):
                t = (v - floors[0]) / (floors[-1] - floors[0])
                return (top[i] + t * (bottom[i] - top[i]), v)

            for i in range(width):
                rect = (i*64, j*64, (i+1)*64, (j+1)*64)
                quad = point(i, y) + point(i, end) + point(i+1, end) + point(i+1, y)
                mesh.append((rect, quad))
        grid = source.convert('RGB').transform((width*64, height*64), Image.Transform.MESH,
                                               mesh, Image.Resampling.BICUBIC)
        grid.resize((512, 512), Image.Resampling.LANCZOS).save(
            game / 'Data/Architecture' / ('residential-' + name + '-facade.jpg'), quality=94, subsampling=0)


pack('concrete', [46, 83, 120, 157, 194, 231, 268, 304, 341, 378, 415, 452, 489, 526, 563],
     [23, 57, 94, 130, 165, 192, 225, 258, 292, 325, 355, 390, 424, 462, 495],
     [23, 57, 94, 130, 165, 192, 225, 258, 292, 325, 355, 390, 424, 462, 495])
pack('sand', [9, 50, 92, 133, 175, 217, 260, 302, 345, 389, 433, 477, 522],
     [26, 77, 128, 179, 230, 280, 331, 382, 433, 484],
     [26, 77, 128, 179, 230, 280, 331, 382, 433, 484])
pack('red', [5, 36, 67, 98, 129, 160, 192, 224, 256, 289, 322, 355, 389, 423, 458, 493, 529],
     [39, 67, 91, 116, 146, 177, 205, 233, 258, 283, 312, 341, 372, 401, 430, 457, 483],
     [25, 55, 80, 106, 138, 170, 201, 231, 258, 284, 312, 343, 376, 408, 439, 469, 496])
