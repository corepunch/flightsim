"""PS3 VBR coefficient and channel reader for in-memory checks.

The two-byte block header and centered ranges were determined against the
local banks. See README for the related public format research.
"""
from __future__ import annotations

import math
import struct
from bisect import bisect_right

from tracks import constant_rotations

_DIMS = (4, 3, 1)
_COS = tuple(tuple(.125 if k == 0 else .25 * math.cos(math.pi * (2*t + 1) * k / 16)
                   for t in range(8)) for k in range(8))


def _widths(data):
    # This is low nibble first, even though the outer stream is big endian.
    for (word,) in struct.iter_unpack("<I", data):
        yield tuple((i, (word >> (4*i)) & 15) for i in range(8) if word & (15 << (4*i)))


def _coefficients(widths, block):
    """The packed body starts at the last byte, low bit first."""
    if len(block) < 2:
        raise ValueError("truncated VBR block")
    bits = int.from_bytes(block[2:], "big")
    remaining = (len(block) - 2) * 8
    for active in widths:
        present = [(k, width) for j, (k, width) in enumerate(active) if bits & (1 << j)]
        prefix = len(active) + len(present)
        signs = bits >> len(active)
        bits >>= prefix
        remaining -= prefix
        row = []
        for j, (k, width) in enumerate(present):
            magnitude = bits & ((1 << width) - 1)
            row.append((k, magnitude if signs & (1 << j) else -magnitude))
            bits >>= width
            remaining -= width
        if remaining < 0:
            raise ValueError("truncated VBR coefficients")
        yield row
    if remaining >= 8:
        raise ValueError("unused VBR coefficient bytes")


def _ramps(data, scale, count):
    """Sparse linear offsets in padded component order. Times count eight-key blocks."""
    result = {}
    if not data:
        return result
    pos = 1
    lane = 0
    for _ in range(data[0]):
        if pos + 3 > len(data):
            raise ValueError("short VBR offset table")
        lane += data[pos]
        runs = data[pos + 1]
        if lane >= count or not runs or lane in result:
            raise ValueError("invalid VBR offset channel")
        points = []
        tick = 0
        for i in range(runs):
            if pos + 2 >= len(data) or (i and data[pos + 1] == 0):
                raise ValueError("bad VBR offset run")
            if i:
                tick += data[pos + 1] * 8
            signed = data[pos + 2] - 256 * (data[pos + 2] >= 128)
            points.append((tick, signed * scale / 127))
            pos += 2
        pos += 1
        result[lane] = points
    if pos != len(data):
        raise ValueError("extra VBR offset bytes")
    return result


def _ramp_at(points, key):
    t, value = points[0]
    for end, next_value in points[1:]:
        if key < end:
            return value + (next_value - value) * (key - t) / (end - t)
        t, value = end, next_value
    return value


class Decoder:
    """Decode one eight-key window at a time. Channels are numbered per type."""

    def __init__(self, record, layout):
        self.layout = layout
        self.widths = tuple(_widths(layout.widths))
        self.second = record.kind == "Vbr2AnimationAsset"
        self.scale = record.scalar("DctScale" if self.second else "Dct")
        self.ramps = ({}, {}, {})
        self.gains = {}
        self.window = (None, None)
        if self.second:
            for kind, prefix in enumerate(("Vector", "Float"), 1):
                self.ramps[kind].update(_ramps(layout.offsets[kind-1], record.scalar(prefix + "OffsetScale"),
                                               layout.moving[kind] * (4 if kind == 1 else 1)))
        constant_q = dict(constant_rotations(record, layout))
        self.constants, self.specs = {}, []
        self.totals = tuple(a + b for a, b in zip(layout.moving, layout.fixed))
        for kind, total in enumerate(self.totals):
            moving = 0
            for index in range(total):
                key = kind, index
                if self.second:
                    prefix = ("", "Vector", "Float")[kind]
                    if kind == 0:
                        low, span, center = -1, 1, 0
                    elif key in layout.constants:
                        low, span, center = record.scalar(prefix + "ConstMin"), record.scalar(prefix + "ConstDelta"), 0
                    else:
                        low, span, center = 0, record.scalar(prefix + "Scale"), 0
                else:
                    prefix = ("Quat", "Traj" if index == 0 else "Vec3", "Float")[kind]
                    low = record.scalar(prefix + "Min")
                    span = record.scalar(prefix + "Max") - low
                    center = low + span / 2
                if key in layout.constants:
                    self.constants[key] = (constant_q[index] if kind == 0 else
                                           tuple(low + x * span for x in layout.constants[key]))
                else:
                    self.specs.append((key, span, center, moving))
                    moving += 1

    def _gain(self, step):
        if step not in self.gains:
            # Eight frequency bands, logarithmic quantization and 15-bit scale.
            slope = (step + 1) * self.scale / 5
            self.gains[step] = tuple(self.scale * (1 + slope * math.log(k+2)) / 32768 for k in range(8))
        return self.gains[step]

    def block(self, index):
        """Return component columns. Omit the repeated prefix of a partial tail."""
        data = self.layout.blocks[index]
        rows = _coefficients(self.widths, data)
        gain = self._gain(data[0]), self._gain(data[1])
        count = min(8, len(self.layout.ticks) - 8 * index)
        first = 8 - count if index else 0
        result = {}
        for (kind, channel), span, center, slot in self.specs:
            step = gain[kind != 0]
            columns = []
            for axis in range(_DIMS[kind]):
                spectrum = [(step[k] * magnitude * span, _COS[k]) for k, magnitude in next(rows)]
                offset = self.ramps[kind].get(slot * (4 if kind == 1 else 1) + axis)
                values = []
                for i in range(count):
                    value = center + sum(coef * basis[first+i] for coef, basis in spectrum)
                    if offset:
                        value += _ramp_at(offset, 8*index+i)
                    values.append(value)
                columns.append(values)
            result[kind, channel] = columns
        # Run the generator's final bit-count check even on constant-only clips.
        if next(rows, None) is not None:
            raise ValueError("extra VBR channels")
        return result

    def _window(self, index):
        if self.window[0] != index:
            self.window = (index, self.block(index))
        return self.window[1]

    def sample(self, when, channels):
        """Interpolate at a stored source tick. Keep only the two surrounding windows."""
        ticks = self.layout.ticks
        if not ticks[0] <= when <= ticks[-1]:
            raise ValueError("time outside encoded track")
        lo_index = bisect_right(ticks, when) - 1
        hi_index = min(lo_index + 1, len(ticks) - 1)
        alpha = (when - ticks[lo_index]) / (ticks[hi_index] - ticks[lo_index]) if hi_index != lo_index else 0
        left = self._window(lo_index // 8)
        right = self._window(hi_index // 8)
        for key in channels:
            if key in self.constants:
                value = self.constants[key]
            else:
                a = tuple(col[lo_index % 8] for col in left[key])
                b = tuple(col[hi_index % 8] for col in right[key])
                if key[0] == 0 and sum(x*y for x, y in zip(a, b)) < 0:
                    b = tuple(-y for y in b)
                value = tuple(x + (y-x)*alpha for x, y in zip(a, b))
            if key[0] == 0:
                norm = math.sqrt(sum(x*x for x in value))
                if not norm > 0:
                    raise ValueError("invalid interpolated rotation")
                value = tuple(x / norm for x in value)
            yield value
