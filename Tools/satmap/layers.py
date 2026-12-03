"""The land of one patch: relief, water, woodland, parcels and settlements.

A patch is the base plus its stamps. Each stamp edits a layer, never the
finished picture, so its edges follow the land: a hill carries its wood with
it, new crops stop at the roads around their blocks and a village is whole
plots. Nothing here reaches into the ring of border tiles.
"""

from dataclasses import dataclass

import numpy as np

from . import airfield as airfields
from .blocks import Blocks
from .fields import Cells, bricks
from .grid import HEIGHT_STEP, PATCH, PATCH_TILES, TILE, Canvas, smoothstep, wrap
from .noise import band, fractal, mix, stream, uniform

WOODED_HEIGHT = 0.2             # the height by which a slope is as wooded as it gets
WHOLLY_WOOD, WHOLLY_FIELD = 0.62, 0.22  # a parcel this wooded becomes all wood, or all field


@dataclass(frozen=True)
class Stamp:
    kind: str       # hill, plain, crops, village, lake or airfield
    x: float        # centre, texels
    y: float
    radius: float
    seed: int = 0


@dataclass
class Layers:
    height: np.ndarray      # 0 on the plain, about 1 on the base's highest hill
    water: np.ndarray       # where the lake lies
    basin: np.ndarray       # the lake's depth field, positive in the water; None without a lake
    wood: np.ndarray        # woodland as relief and noise place it, before parcels square it off
    forest: np.ndarray      # woodland as drawn
    cells: Cells            # field parcels
    key: np.ndarray         # the seed of the block each sample lies in
    plots: Cells            # house plots, used where `village` is set
    village: np.ndarray
    airfield: object        # an airfield.Airfield, or None


class World:
    """What every patch of a map shares: the canvas, the roads and the base's land."""

    def __init__(self, seed, scale=2):
        self.seed = seed
        self.canvas = Canvas(scale)
        self.blocks = Blocks(self.canvas, seed)
        self._noise = {}
        ridges = 1 - 2 * np.abs(self.fractal("ridges", 340, 1.9))
        raw = self.fractal("relief", 520, 2.1) + 0.18 * ridges
        self.raw = (raw - raw.mean()) / raw.std()
        # The reference map is level over about a third of its height samples.
        self.plain = np.quantile(self.raw, 0.32)
        self.peak = (self.raw.max() - self.plain) ** 1.2
        rng = stream(seed, "villages")
        self.villages = [Stamp("village", *self.blocks.road_near(*rng.uniform(0, PATCH, 2), self.canvas),
                               radius=rng.uniform(48, 80), seed=int(rng.integers(1 << 30)))
                         for _ in range(2)]
        self.base = None
        self.base = build(self, ())

    def fractal(self, name, wavelength, rolloff=1.6):
        return self._cached(name, lambda rng: fractal(self.canvas, rng, wavelength, rolloff))

    def band(self, name, wavelength):
        return self._cached(name, lambda rng: band(self.canvas, rng, wavelength))

    def _cached(self, name, make):
        if name not in self._noise:
            self._noise[name] = make(stream(self.seed, name))
        return self._noise[name]

    def height(self, raw):
        return np.maximum(raw - self.plain, 0) ** 1.2 / self.peak


def _reach(canvas, stamp):
    """A stamp's strength: full at its centre, nothing at its radius or in the ring."""
    distance = canvas.distance(stamp.x, stamp.y) / stamp.radius
    return canvas.interior() * np.where(distance < 1, (1 - distance ** 2) ** 2, 0).astype(np.float32)


def _lake(world, stamp):
    """A long basin with noise for its bays and islets; water lies where it is positive."""
    canvas = world.canvas
    dx, dy = canvas.offset(stamp.x, stamp.y)
    angle = 2 * np.pi * float(uniform(mix(stamp.seed, 1))[0])
    along, across = np.cos(angle) * dx + np.sin(angle) * dy, np.cos(angle) * dy - np.sin(angle) * dx
    reach = np.hypot(along / (1.45 * stamp.radius), across / (0.7 * stamp.radius))
    basin = 0.7 - reach + 0.3 * world.fractal("lake", 260, 2.2) + 0.05 * world.band("coves", 60)
    return (basin - 3 * (1 - canvas.interior())).astype(np.float32)


def _in_village(world, plots, stamp, placed):
    """Whole plots whose centres lie within the village's ragged outline."""
    canvas, blocks = world.canvas, world.blocks
    cos, sin = np.cos(blocks.angle)[blocks.index], np.sin(blocks.angle)[blocks.index]
    x = canvas.x - (cos * plots.du - sin * plots.dv)
    y = canvas.y - (sin * plots.du + cos * plots.dv)
    reach = np.hypot(wrap(x - stamp.x), wrap(y - stamp.y)) / stamp.radius
    member = reach < 0.55 + 0.65 * uniform(mix(plots.id, stamp.seed))
    # Houses keep to the roads, and a stamped village keeps out of the ring.
    member &= blocks.edge < 0.6 * stamp.radius
    return member & (canvas.interior() >= 1) if placed else member


def _square_off(world, cells, wood):
    """Give parcels that are mostly wood or mostly field a single cover.

    Woods then end at field edges where they meet farmland, as cleared land
    does, and keep their own outline elsewhere. Parcels that reach the ring
    are judged by the base's woodland, so that they stay as the base has them.
    """
    _, parcel = np.unique(cells.id, return_inverse=True)
    parcel = parcel.ravel()
    size = np.bincount(parcel)
    share = np.bincount(parcel, wood.ravel()) / size
    if world.base is not None:
        locked = np.bincount(parcel, world.canvas.locked().ravel()) > 0
        share = np.where(locked, np.bincount(parcel, world.base.wood.ravel()) / size, share)
    share = share[parcel].reshape(wood.shape)
    return np.where(share > WHOLLY_WOOD, True, np.where(share < WHOLLY_FIELD, False, wood))


def build(world, stamps):
    canvas, blocks = world.canvas, world.blocks
    raw = world.raw.copy()
    seeds = blocks.seeds.copy()
    villages = [(village, False) for village in world.villages]
    basin = field = None
    for stamp in stamps:
        if stamp.kind == "hill":
            raw += 1.8 * _reach(canvas, stamp) * (1 + 0.2 * world.fractal("hill", 220, 1.9))
        elif stamp.kind == "plain":
            raw -= 3.5 * _reach(canvas, stamp)
        elif stamp.kind == "crops":
            chosen = blocks.within(stamp.x, stamp.y, stamp.radius)
            seeds[chosen] = mix(seeds[chosen], stamp.seed)
        elif stamp.kind == "village":
            villages.append((stamp, True))
        elif stamp.kind == "lake":
            basin = _lake(world, stamp)
            raw -= 5 * smoothstep(-0.5, -0.1, basin)
        elif stamp.kind == "airfield":
            field = airfields.draw(canvas, stamp)
            raw -= 6 * field.clearance * canvas.interior()
        else:
            raise ValueError(f"unknown stamp kind {stamp.kind!r}")

    height = world.height(raw)
    water = basin > 0 if basin is not None else np.zeros(height.shape, bool)

    key = seeds[blocks.index]
    width = (28 + 20 * uniform(mix(seeds, 11)))[blocks.index]
    length = (30 + 18 * uniform(mix(seeds, 12)))[blocks.index]
    cells = bricks(blocks.u, blocks.v, key, width, length)
    plots = bricks(blocks.u, blocks.v, mix(key, 13), np.float32(10), np.float32(9), merge=0.15)

    wood = (np.minimum(height / WOODED_HEIGHT, 1.25) + 0.55 * world.fractal("woods", 170, 2.0)
            + 0.05 * world.band("wood edge", 9) > 0.84)
    wood |= uniform(mix(cells.id, 21)) < 0.035
    forest = _square_off(world, cells, wood)

    village = np.zeros(height.shape, bool)
    for stamp, placed in villages:
        village |= _in_village(world, plots, stamp, placed)
    village &= ~water & (blocks.edge > blocks.road)
    forest &= ~water & ~village
    if field is not None:
        forest &= field.ground == 0
        village &= field.ground == 0
    return Layers(height, water, basin, wood, forest, cells, key, plots, village, field)


def height_samples(world, layers):
    """Heights on the half-tile lattice, patch edges included.

    Tiles that hold water are level throughout, banks included, as the
    reference's river cells are.
    """
    canvas = world.canvas
    samples = canvas.lattice(layers.height, HEIGHT_STEP)
    wet = canvas.reduce(layers.water.astype(np.float32))
    wet = wet.reshape(PATCH_TILES, TILE, PATCH_TILES, TILE).max(axis=(1, 3)) > 0
    for row, column in zip(*np.nonzero(wet)):
        samples[2 * row:2 * row + 3, 2 * column:2 * column + 3] = 0
    return samples
