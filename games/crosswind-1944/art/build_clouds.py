#!/usr/bin/env python3
"""Bake original cloud density fields into RG8 atlases, with Z slices stacked along Y."""
import json
from math import ceil, exp, floor, sqrt
from pathlib import Path
from random import Random

WIDTH, HEIGHT, DEPTH = 64, 32, 48
GAME = Path(__file__).resolve().parents[1]
OUTPUT = GAME / "textures" / "clouds"
SUN = (-0.4, 0.7, -0.5)

# Each lobe is a centre and three radii in normalized volume coordinates.
SHAPES = {
    "LowBank": (27, [
        (.26, .38, .52, .22, .29, .31), (.48, .41, .47, .28, .34, .35),
        (.70, .36, .51, .24, .26, .33), (.82, .31, .56, .14, .18, .23),
        (.54, .62, .53, .22, .30, .26), (.34, .54, .54, .15, .24, .19),
    ]),
    "BrokenBank": (53, [
        (.28, .37, .44, .23, .29, .36), (.30, .59, .49, .19, .34, .27),
        (.48, .43, .52, .19, .37, .25), (.72, .43, .54, .22, .34, .34),
        (.76, .64, .56, .14, .27, .23), (.87, .35, .59, .10, .22, .22),
    ]),
    "HighVapor": (73, [
        (.22, .35, .33, .18, .20, .23), (.38, .48, .43, .25, .22, .33),
        (.55, .54, .52, .26, .23, .35), (.73, .58, .62, .23, .22, .28),
        (.85, .62, .71, .12, .17, .24),
    ]),
    "Tower": (91, [
        (.29, .30, .55, .24, .22, .30), (.53, .34, .54, .37, .25, .36),
        (.58, .52, .48, .28, .30, .31), (.63, .73, .48, .20, .23, .24),
        (.43, .58, .53, .17, .24, .22), (.75, .41, .54, .17, .20, .22),
    ]),
}


def axis_samples(count, frequency):
    for index in range(count):
        point = index * frequency / (count - 1)
        cell = floor(point)
        t = point - cell
        yield cell, t * t * (3 - 2 * t)


def noise_grid(rng, frequency):
    stride = frequency + 2
    values = [rng.random() for _ in range(stride ** 3)]
    xs, ys, zs = (list(axis_samples(count, frequency)) for count in (WIDTH, HEIGHT, DEPTH))
    for z, tz in zs:
        for y, ty in ys:
            for x, tx in xs:
                base = (z * stride + y) * stride + x
                yield sum(
                    values[base + dz * stride ** 2 + dy * stride + dx] * wx * wy * wz
                    for dz, wz in enumerate((1 - tz, tz))
                    for dy, wy in enumerate((1 - ty, ty))
                    for dx, wx in enumerate((1 - tx, tx))
                )


def bake(seed, lobes):
    rng = Random(seed)
    noise = [noise_grid(rng, frequency) for frequency in (6, 13, 27)]
    for z in range(DEPTH):
        pz = z / (DEPTH - 1)
        for y in range(HEIGHT):
            py = y / (HEIGHT - 1)
            for x in range(WIDTH):
                px = x / (WIDTH - 1)
                shape = max(
                    1 - sqrt(((px - cx) / rx) ** 2 + ((py - cy) / ry) ** 2 + ((pz - cz) / rz) ** 2)
                    for cx, cy, cz, rx, ry, rz in lobes
                )
                coarse, medium, fine = (next(octave) for octave in noise)
                erosion = .46 * (coarse - .45) + .27 * (medium - .5) + .12 * (fine - .5)
                edge = min(px, 1 - px, py, 1 - py, pz, 1 - pz)
                density = min(1, max(0, min((shape + erosion) * 2.7, edge * 16)))
                yield round(255 * density * density * (3 - 2 * density))


def bake_light(density, size):
    height = size[1]
    step = height / 12
    sun_length = sqrt(sum(component ** 2 for component in SUN))
    dx, dy, dz = [
        component * step * (count - 1) / (sun_length * metres)
        for component, count, metres in zip(SUN, (WIDTH, HEIGHT, DEPTH), size)
    ]
    steps = ceil((HEIGHT - 1) / dy)

    def sample(x, y, z):
        x0, y0, z0 = floor(x), floor(y), floor(z)
        if not (0 <= x0 < WIDTH - 1 and 0 <= y0 < HEIGHT - 1 and 0 <= z0 < DEPTH - 1):
            return 0
        fx, fy, fz = x - x0, y - y0, z - z0
        return sum(
            density[((z0 + iz) * HEIGHT + y0 + iy) * WIDTH + x0 + ix] * wx * wy * wz
            for iz, wz in enumerate((1 - fz, fz))
            for iy, wy in enumerate((1 - fy, fy))
            for ix, wx in enumerate((1 - fx, fx))
        )

    for i, value in enumerate(density):
        yield value
        if not value:
            yield 255
            continue
        z, row = divmod(i, WIDTH * HEIGHT)
        y, x = divmod(row, WIDTH)
        optical_depth = sum(
            sample(x + dx * t, y + dy * t, z + dz * t)
            for t in (j + .5 for j in range(steps))
            if y + dy * t < HEIGHT - 1
        )
        yield round(255 * exp(-optical_depth * (5 / (12 * 255))))


if __name__ == "__main__":
    level = json.loads((GAME / "levels" / "free-dordogne.json").read_text())
    sizes = {}
    for cloud in level["environment"]["clouds"]:
        if cloud.get("depth", 0) <= 0:
            continue
        name = Path(cloud["image"]).name
        size = tuple(cloud[axis] for axis in ("width", "height", "depth"))
        if sizes.setdefault(name, size) != size:
            raise ValueError(f"{name} needs a separate lighting bake for each size")
    OUTPUT.mkdir(parents=True, exist_ok=True)
    for name, size in sizes.items():
        seed, lobes = SHAPES[name]
        density = bytes(bake(seed, lobes))
        (OUTPUT / f"{name}.rg8").write_bytes(bytes(bake_light(density, size)))
