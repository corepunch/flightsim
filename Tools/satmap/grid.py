"""The patch canvas. A patch wraps, so every operator here wraps with it."""

import numpy as np

TILE = 64                       # texels across a stored tile
PATCH_TILES = 16                # tiles across a patch
PATCH = TILE * PATCH_TILES      # texels across a patch
MAP_PATCHES = 16                # patches across the map
HEIGHT_STEP = TILE // 2         # texels between height samples: nine per tile
RING = TILE                     # the border tiles every patch shares with the base
GUARD = 16                      # texels kept clear of the ring for shadows and blur


def smoothstep(low, high, value):
    t = np.clip((value - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


def wrap(delta):
    """The shortest displacement on the patch torus."""
    return (delta + PATCH / 2) % PATCH - PATCH / 2


class Canvas:
    """One patch drawn at `scale` samples per texel. Lengths are in texels."""

    def __init__(self, scale):
        self.scale = scale
        self.size = PATCH * scale
        line = (np.arange(self.size, dtype=np.float32) + 0.5) / scale
        self.x, self.y = line[None, :], line[:, None]

    def offset(self, x, y):
        return wrap(self.x - x), wrap(self.y - y)

    def distance(self, x, y):
        return np.hypot(*self.offset(x, y))

    def interior(self):
        """Where a stamp may act: nothing in the ring, everything further in."""
        edge = np.minimum(np.minimum(self.x, PATCH - self.x), np.minimum(self.y, PATCH - self.y))
        return smoothstep(RING + GUARD, RING + GUARD + 48, edge)

    def locked(self):
        """The ring and its guard, which a stamp must leave as the base has them."""
        edge = np.minimum(np.minimum(self.x, PATCH - self.x), np.minimum(self.y, PATCH - self.y))
        return np.broadcast_to(edge < RING + GUARD, (self.size, self.size))

    def shift(self, field, dx, dy):
        """The field moved by (dx, dy) texels."""
        return np.roll(field, (round(dy * self.scale), round(dx * self.scale)), axis=(0, 1))

    def blur(self, field, sigma):
        """Gaussian blur over a finite window.

        A Fourier blur would be exact, but its rounding depends on the whole
        patch, so texels far from a stamp could change by one level and stop
        matching the base. A finite window keeps every result local.
        """
        radius = max(1, int(np.ceil(3 * sigma * self.scale)))
        taps = np.exp(-0.5 * (np.arange(-radius, radius + 1) / (sigma * self.scale)) ** 2)
        taps = (taps / taps.sum()).astype(np.float32)
        for axis in (0, 1):
            total = np.zeros_like(field)
            for step, weight in zip(range(-radius, radius + 1), taps):
                total += weight * np.roll(field, step, axis=axis)
            field = total
        return field

    def slope(self, field):
        """Central differences per texel along x and y."""
        half = self.scale / 2
        return ((np.roll(field, -1, axis=1) - np.roll(field, 1, axis=1)) * half,
                (np.roll(field, -1, axis=0) - np.roll(field, 1, axis=0)) * half)

    def reduce(self, image):
        """Average the samples of each texel."""
        s = self.scale
        return image.reshape(PATCH, s, PATCH, s, *image.shape[2:]).mean(axis=(1, 3))

    def lattice(self, field, step):
        """Values at texel coordinates that are multiples of `step`, edges included."""
        index = np.arange(0, PATCH + 1, step) * self.scale % self.size
        before = (index - 1) % self.size
        rows = 0.5 * (field[index] + field[before])
        return 0.5 * (rows[:, index] + rows[:, before])
