#!/usr/bin/env python3
"""Scatter one-triangle pines along the calibrated Ace Combat 04 preview route."""

import argparse
import json
import math
import random
import struct
import zipfile
from pathlib import Path


MAP_ORIGIN = -2560
HEIGHT_STEP = 10
HEIGHT_SCALE = 80 / 102.4
TREE_SPACING = 4.5
FLYOVER_LENGTH = 160
VERTEX = struct.Struct("<7f")
TEXTURED_VERTEX = struct.Struct("<9f")
ATLAS_CELLS = 4
ATLAS_CELL_SIZE = 256


class Terrain:
    def __init__(self, path):
        with zipfile.ZipFile(path) as archive:
            self.height_ids = archive.read("height_ids.bin")
            self.heights = archive.read("heights.bin")
            self.texture_ids = archive.read("texture_ids.bin")
            self.layout = archive.read("layout.bin")
            self.pixels = archive.read("pixels.bin")
            self.palette = archive.read("palette.bin")

    def corner(self, x, z):
        x, z = min(x, 511), min(z, 511)
        patch = self.height_ids[(z // 32) * 16 + x // 32]
        return self.heights[patch * 1024 + (z % 32) * 32 + x % 32] * HEIGHT_SCALE

    def ground(self, x, z):
        gx, gz = (x - MAP_ORIGIN) / HEIGHT_STEP, (z - MAP_ORIGIN) / HEIGHT_STEP
        ix, iz = int(gx), int(gz)
        u, v = gx - ix, gz - iz
        a = self.corner(ix, iz)
        b = self.corner(ix + 1, iz)
        c = self.corner(ix, iz + 1)
        d = self.corner(ix + 1, iz + 1)
        height = a + (b - a) * u + (c - a) * v if u + v <= 1 else d + (c - d) * (1 - u) + (b - d) * (1 - v)
        return height, max(abs(a - b), abs(a - c), abs(d - b), abs(d - c)) / HEIGHT_STEP

    def forest(self, x, z, scenery_cells):
        gx, gz = (x - MAP_ORIGIN) / 20, (z - MAP_ORIGIN) / 20
        tx, tz = math.floor(gx), math.floor(gz)
        if not (0 <= tx < 256 and 0 <= tz < 256) or (tx, tz) in scenery_cells:
            return False
        patch = self.texture_ids[(tz // 16) * 16 + tx // 16]
        slot = (tz % 16) * 16 + tx % 16
        reference, = struct.unpack_from("<H", self.layout, patch * 512 + slot * 2)
        if reference & 0x2000:
            return False
        u, v = min(63, int((gx - tx) * 64)), min(63, int((gz - tz) * 64))
        u = 63 - u if reference & 0x400 else u
        v = 63 - v if reference & 0x800 else v
        start = (reference & 1023) * 4096
        green_samples = 0
        for dv, du in ((0, 0), (3, 3), (-3, -3), (3, -3), (-3, 3)):
            index = self.pixels[start + min(63, max(0, v + dv)) * 64 + min(63, max(0, u + du))]
            index = (index & ~24) | ((index & 8) << 1) | ((index & 16) >> 1)
            red, green, blue, alpha = self.palette[index * 4:index * 4 + 4]
            green_samples += alpha == 128 and green >= red + 2 and green >= blue + 9
        return green_samples >= 3


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("terrain", type=Path)
    parser.add_argument("look", type=Path)
    parser.add_argument("scenery", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    terrain = Terrain(args.terrain)
    scenery_cells = {
        ((int(x) - MAP_ORIGIN) // 20, (int(z) - MAP_ORIGIN) // 20)
        for x, _, z in (item["preview_origin"] for item in json.loads(args.scenery.read_text()))
    }
    look = json.loads(args.look.read_text())
    density = look.get("pineDensity", 1)
    if not math.isfinite(density) or density <= 0:
        parser.error("pineDensity must be positive and finite")
    spacing = TREE_SPACING / math.sqrt(density)
    textured = bool(look.get("pineAtlas"))
    eye_x, _, eye_z = look["eye"]
    target_x, _, target_z = look["target"]
    if look.get("mirrorZ"):
        eye_z, target_z = -eye_z, -target_z
    heading = math.atan2(target_z - eye_z, target_x - eye_x)
    forward_x, forward_z = math.cos(heading), math.sin(heading)
    distance = math.ceil(look["farPlane"])
    rng = random.Random(104)
    count = 0
    with args.output.open("wb") as stream:
        for row in range(-math.ceil(4 * TREE_SPACING / spacing), math.ceil((distance + FLYOVER_LENGTH) / spacing)):
            reach = math.ceil(min(distance * 0.62, 18 + max(0, row) * spacing * 0.63) / spacing)
            for col in range(-reach, reach + 1):
                ahead = (row + rng.uniform(-0.4, 0.4)) * spacing
                side = (col + rng.uniform(-0.4, 0.4)) * spacing
                x = eye_x + forward_x * ahead - forward_z * side
                z = eye_z + forward_z * ahead + forward_x * side
                if not terrain.forest(x, z, scenery_cells):
                    continue
                y, slope = terrain.ground(x, z)
                if slope > 0.30:
                    continue
                height = rng.uniform(1.7, 4.2)
                angle = heading + math.pi / 2 + rng.uniform(-0.5, 0.5)
                width = height * rng.uniform(0.23, 0.33)
                if textured:
                    width *= 1.65  # Enclose irregular branches with transparent space at the edges.
                twig_x, twig_z = math.cos(angle) * width, math.sin(angle) * width
                y -= 0.10 if textured else (abs(twig_x) + abs(twig_z)) * slope + 0.10
                green = rng.uniform(0.026, 0.049)
                vertices = (
                    (x - twig_x, y, z - twig_z, green * 0.50, green * 0.75, green * 0.36, 1),
                    (x + twig_x, y, z + twig_z, green * 0.64, green, green * 0.45, 1),
                    (x, y + height, z, green * 0.84, green * 1.24, green * 0.60, 1),
                )
                if textured:
                    # The atlas is packed into equal cells with each tip centered and trunk on the bottom.
                    cell = (31 * row + 17 * col) % ATLAS_CELLS
                    gutter = 0.5 / ATLAS_CELL_SIZE
                    uv = (
                        ((cell + gutter) / ATLAS_CELLS, 1 - gutter),
                        ((cell + 1 - gutter) / ATLAS_CELLS, 1 - gutter),
                        ((cell + 0.5) / ATLAS_CELLS, gutter),
                    )
                    for vertex, coordinates in zip(vertices, uv):
                        stream.write(TEXTURED_VERTEX.pack(*vertex, *coordinates))
                else:
                    for vertex in vertices:
                        stream.write(VERTEX.pack(*vertex))
                count += 1
    print(f"{count:,} pines, {count:,} triangles: {args.output}")


if __name__ == "__main__":
    main()
