"""The patches of a map and where each one goes.

The reference fills its map with one common patch, a family of variants that
share most of its tiles, and patches used once for the airfield and the lake.
Stamps give the same family: stamps that keep out of each other's way can
be combined freely and still cost only their own tiles once, so five stamps
pay for eight countryside patches, with room left in the atlas for the two
hero patches.
"""

from dataclasses import dataclass

import numpy as np

from .grid import MAP_PATCHES
from .layers import Stamp
from .noise import stream

AIRFIELD_SLOT, LAKE_SLOT = (5, 7), (6, 7)   # row and column, where the reference has them


@dataclass(frozen=True)
class Patch:
    name: str
    stamps: tuple
    share: float = 0    # how often the countryside uses it; hero patches are placed, not drawn


def countryside(world):
    """The patches of a farmland map with an airfield beside a lake."""
    rng = stream(world.seed, "stamps")

    def at(x, y, spread=30):
        return float(x + rng.uniform(-spread, spread)), float(y + rng.uniform(-spread, spread))

    def stamp(kind, position, radius):
        return Stamp(kind, *position, radius=radius, seed=int(rng.integers(1 << 30)))

    hill = stamp("hill", at(300, 310), 240)
    ridge = stamp("hill", at(690, 680), 250)
    crops = stamp("crops", at(710, 300), 210)
    plain = stamp("plain", at(320, 710), 220)
    village = stamp("village", world.blocks.road_near(*at(520, 500), world.canvas), 70)
    airfield = stamp("airfield", at(512, 480, 12), 0)
    lake = stamp("lake", at(470, 500, 20), 230)
    return [
        Patch("base", (), 15),
        Patch("hill", (hill,), 36),
        Patch("hill-ridge", (hill, ridge), 69),
        Patch("plain-village", (plain, village), 10),
        Patch("ridge-crops-plain", (ridge, crops, plain), 52),
        Patch("hill-crops-village", (hill, crops, village), 15),
        Patch("ridge-plain", (ridge, plain), 28),
        Patch("hill-ridge-crops-plain", (hill, ridge, crops, plain), 28),
        Patch("airfield", (airfield,)),
        Patch("lake", (lake, crops)),
    ]


def arrange(seed, patches):
    """Which patch fills each slot of the map.

    No patch lies beside itself, across the map's wrapping edges included, so
    the repeat is never two of the same side by side.
    """
    rng = stream(seed, "arrangement")
    names = [patch.name for patch in patches]
    share = np.array([patch.share for patch in patches], float)
    grid = np.full((MAP_PATCHES, MAP_PATCHES), -1)
    grid[AIRFIELD_SLOT], grid[LAKE_SLOT] = names.index("airfield"), names.index("lake")
    for row in range(MAP_PATCHES):
        for column in range(MAP_PATCHES):
            if grid[row, column] >= 0:
                continue
            weight = share.copy()
            for near in (grid[row - 1, column], grid[row, column - 1],
                         grid[(row + 1) % MAP_PATCHES, column], grid[row, (column + 1) % MAP_PATCHES]):
                if near >= 0:
                    weight[near] = 0
            grid[row, column] = rng.choice(len(patches), p=weight / weight.sum())
    return grid
