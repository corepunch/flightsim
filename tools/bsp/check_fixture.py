"""Write a minimal IBSP v46 for the world loader and renderer checks."""
from pathlib import Path
from struct import pack
import sys


def fixture():
    lumps = [bytearray() for _ in range(17)]

    def record(index, layout, *values):
        lumps[index].extend(pack("<" + layout, *values))

    # A solid cube to the left and a movement-only clip to the right.
    for shader, (name, contents, center) in enumerate(((b"paving", 1, -64), (b"clip", 0x10000, 64))):
        record(1, "64sii", name, 0, contents)
        record(8, "3i", shader * 6, 6, shader)
        for axis in range(3):
            for sign in (-1, 1):
                normal = [0, 0, 0]
                normal[axis] = sign
                record(9, "2i", len(lumps[2]) // 16, shader)
                record(2, "4f", *normal, 32 + center * normal[0])
    record(2, "4f", 1, 0, 0, 0)
    bounds = (-96, -32, -32, 96, 32, 32)
    record(3, "9i", 12, -2, -1, *bounds)
    for i in range(2):
        record(4, "12i", i, 0, *bounds, 0, 2, i, 1)
    record(5, "2i", 0, 1)
    record(6, "2i", 0, 1)
    record(7, "6f4i", *bounds, 0, 2, 0, 2)

    # A lightmapped triangle and a curved 3 × 3 patch with an upward normal.
    record(1, "64sii", b"curve", 0, 0)
    for x, y, z in [(-32, -32, 0), (32, -32, 0), (0, 32, 0)] + [
            (x, y, 64 if x == 0 else 0) for y in (-32, 0, 32) for x in (-32, 0, 32)]:
        record(10, "10f4B", x, y, z, 0, 0, .5, .5, 0, 0, 1, 255, 255, 255, 255)
    record(11, "3i", 0, 1, 2)
    record(13, "8i72x", 0, -1, 1, 0, 3, 0, 3, 0)
    record(13, "8i64x2i", 2, -1, 2, 3, 9, 0, 0, -1, 3, 3)
    lumps[14] = bytes([180]) * (128 * 128 * 3)
    record(16, "4i", 2, 4, 3, 3)
    header = bytearray(pack("<4si", b"IBSP", 46))
    offset = 8 + 8 * len(lumps)
    for lump in lumps:
        header.extend(pack("<ii", offset, len(lump)))
        offset += len(lump)
    return header + b"".join(lumps)


if __name__ == "__main__":
    Path(sys.argv[1]).write_bytes(fixture())
