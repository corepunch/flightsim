"""The brick pattern of parcels inside a block.

A block is ruled into strips of uneven width along its field direction, and
each strip is cut across at its own uneven spacing, with some neighbours
merged. Every corner is then a T-junction, which is what field patterns look
like and what the T-tessellation models of agricultural landscapes produce
(Kiêu et al. 2013, TERRAIN-REFERENCES.md). The pattern is a closed-form
function of position, so a texel knows its parcel and how far it lies from
that parcel's sides without any search.
"""

from dataclasses import dataclass

import numpy as np

from .noise import mix, uniform

JITTER = 0.3    # how far a cut strays from its even position, in pitches


@dataclass
class Cells:
    id: np.ndarray        # one hash per parcel
    row: np.ndarray       # one hash per strip, shared by the parcels along it
    du: np.ndarray        # offset from the parcel's centre across its strip, texels
    dv: np.ndarray        # offset along its strip
    half_u: np.ndarray    # half the parcel's size across its strip
    half_v: np.ndarray

    @property
    def inset(self):
        """Distance to the nearest side of the parcel."""
        return np.minimum(self.half_u - np.abs(self.du), self.half_v - np.abs(self.dv))

    @property
    def side(self):
        """Which of the four sides is nearest: 0 and 1 across the strip, 2 and 3 along it."""
        across = self.half_u - np.abs(self.du) < self.half_v - np.abs(self.dv)
        return np.where(across, self.du > 0, 2 + (self.dv > 0)).astype(np.int64)


def _cut(index, pitch, key):
    return (index + JITTER * (2 * uniform(mix(key, index)) - 1)) * pitch


def _interval(position, pitch, key):
    """The interval of an unevenly cut line that holds each position."""
    index = np.floor(position / pitch)
    index += (position >= _cut(index + 1, pitch, key)).astype(np.float32) - (position < _cut(index, pitch, key))
    return index


def bricks(u, v, key, width, length, merge=0.12):
    """Parcels about `width` across and `length` along strips that run along v."""
    strip = _interval(u, width, key)
    left, right = _cut(strip, width, key), _cut(strip + 1, width, key)
    row = mix(key, strip)
    pitch = length * (0.7 + 0.6 * uniform(mix(row, 1)))
    along = v + pitch * uniform(mix(row, 2))
    cell = _interval(along, pitch, row)
    # Merge some neighbours into one longer parcel.
    parity = np.floor(2 * uniform(mix(row, 3)))
    pair = np.floor((cell + parity) / 2)
    merged = uniform(mix(row, pair, 4)) < merge
    first = np.where(merged, 2 * pair - parity, cell)
    low, high = _cut(first, pitch, row), _cut(first + 1 + merged, pitch, row)
    return Cells(id=mix(row, first), row=row,
                 du=u - (left + right) / 2, dv=along - (low + high) / 2,
                 half_u=(right - left) / 2, half_v=(high - low) / 2)
