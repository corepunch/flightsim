"""Roads and the blocks of land between them.

Blocks are the cells of a Voronoi diagram over jittered sites, found in
gently warped coordinates so that their borders curve as country roads do.
Neighbouring blocks belong to a district and share its field direction. A
border between districts carries a main road, most others a lane and the rest
only a hedge. Blocks never change between the patches of a map: a stamp
replaces what is inside a block, and the roads around it still meet.
"""

import numpy as np

from .grid import PATCH, wrap
from .noise import band, mix, stream, uniform

MAIN_ROAD, LANE = 0.85, 0.5     # half widths in texels


class Blocks:
    def __init__(self, canvas, seed, grid=6, districts=3):
        rng = stream(seed, "blocks")

        def jittered(count):
            cells = np.stack(np.meshgrid(np.arange(count), np.arange(count)), axis=-1).reshape(-1, 2)
            return (cells + 0.5 + rng.uniform(-0.36, 0.36, cells.shape)) * PATCH / count

        self.sites = jittered(grid)
        self.count = len(self.sites)
        centres = jittered(districts)
        self.district = np.hypot(*wrap(self.sites[:, None] - centres[None]).transpose(2, 0, 1)).argmin(axis=1)
        heading = rng.normal(0, 0.28, len(centres))[self.district] + rng.normal(0, 0.06, self.count)
        stray = rng.random(self.count) < 0.2
        self.angle = np.where(stray, rng.uniform(-np.pi / 4, np.pi / 4, self.count), heading)
        self.seeds = mix(seed, np.arange(self.count))

        x = canvas.x + 20 * band(canvas, stream(seed, "warp x"), 330, 0.5)
        y = canvas.y + 20 * band(canvas, stream(seed, "warp y"), 330, 0.5)
        shape = (canvas.size, canvas.size)
        nearest, second = np.full(shape, np.inf, np.float32), np.full(shape, np.inf, np.float32)
        index, other = np.zeros(shape, np.int16), np.zeros(shape, np.int16)
        for site, (sx, sy) in enumerate(self.sites):
            distance = (wrap(x - sx) ** 2 + wrap(y - sy) ** 2).astype(np.float32)
            nearer = distance < nearest
            runner = ~nearer & (distance < second)
            other = np.where(nearer, index, np.where(runner, site, other)).astype(np.int16)
            second = np.where(nearer, nearest, np.where(runner, distance, second))
            index = np.where(nearer, site, index).astype(np.int16)
            nearest = np.where(nearer, distance, nearest)
        self.index, self.other = index, other
        span = np.hypot(*wrap(self.sites[:, None] - self.sites[None]).transpose(2, 0, 1)).astype(np.float32)
        # Distance to the bisector between the two nearest sites, the block's border.
        self.edge = (second - nearest) / (2 * span[index, other])

        # Parcels are ruled in unwarped coordinates: roads bend, field edges stay straight.
        dx, dy = wrap(canvas.x - self.sites[index, 0]), wrap(canvas.y - self.sites[index, 1])
        cos, sin = np.cos(self.angle)[index], np.sin(self.angle)[index]
        self.u = (cos * dx + sin * dy).astype(np.float32)
        self.v = (cos * dy - sin * dx).astype(np.float32)

        border = uniform(mix(seed, np.minimum(index, other), np.maximum(index, other)))
        self.main = self.district[index] != self.district[other]
        self.road = np.where(self.main, MAIN_ROAD, np.where(border < 0.72, LANE, 0)).astype(np.float32)

        outside = canvas.interior() < 1
        self.inside = np.bincount(index[np.broadcast_to(outside, shape)], minlength=self.count) == 0

    def within(self, x, y, radius):
        """The blocks a stamp at (x, y) may replace: those clear of the ring, nearest first."""
        distance = np.hypot(*wrap(self.sites - (x, y)).T)
        order = [block for block in np.argsort(distance) if self.inside[block]]
        chosen = [block for block in order if distance[block] < radius]
        return chosen or order[:1]

    def road_near(self, x, y, canvas):
        """The point on a road closest to (x, y)."""
        on_road = (self.road > 0) & (self.edge < self.road)
        distance = np.where(on_road, canvas.distance(x, y), np.inf)
        row, column = np.unravel_index(distance.argmin(), distance.shape)
        return float(canvas.x[0, column]), float(canvas.y[row, 0])
