"""Observed big-endian ANT animation track layouts. Does not export poses."""
from dataclasses import dataclass
from collections.abc import Sequence
import math


def key_ticks(runs, count):
    """Expand alternating stored and skipped key runs in source-sample units."""
    if count <= 0:
        raise ValueError("empty VBR track")
    if not runs:
        return range(count)
    if len(runs) % 2 != 1 or 0 in runs or sum(runs[::2]) != count:
        raise ValueError("invalid VBR key runs")
    ticks = []
    pos = 0
    for i, size in enumerate(runs):
        if i % 2 == 0:
            ticks.extend(range(pos, pos + size))
        pos += size
    return ticks


def constant_channels(runs, moving, fixed):
    """Alternating runs span rotations, vectors, then individual floats."""
    if not runs and not sum(fixed):
        return
    if sum(runs[::2]) != sum(moving) or sum(runs[1::2]) != sum(fixed):
        raise ValueError("invalid VBR channel runs")
    index = 0
    first = 0
    for kind, (dynamic, constant) in enumerate(zip(moving, fixed)):
        last = first + dynamic + constant
        used = 0
        for i, size in enumerate(runs):
            if i & 1:
                for channel in range(max(first, index), min(last, index + size)):
                    yield kind, channel - first
                    used += 1
            index += size
        if used != constant:
            raise ValueError("VBR channel type mismatch")
        index = 0
        first = last


@dataclass(frozen=True)
class VbrLayout:
    ticks: Sequence
    constants: dict
    widths: memoryview
    blocks: tuple
    moving: tuple
    fixed: tuple
    offsets: tuple


def vbr(record):
    second = record.kind == "Vbr2AnimationAsset"
    names = ("Rotations", "Vectors", "Floats") if second else ("QuaternionCount", "Vector3Count", "FloatCount")
    moving = tuple(record.scalar(field) for field in names)
    fixed = tuple(record.scalar("Const" + field) for field in names)
    sizes = record.values("FrameBlockSizes", 5)
    palette = record.values("ConstantPalette", 8)
    data = record.array("Data", 3)
    keys = record.scalar("NumKeys")
    times = record.scalar("KeyTimeSize")
    if len(sizes) != (keys + 7) // 8 or any(n < 2 for n in sizes):
        raise ValueError("invalid VBR block directory")
    if len(palette) != record.scalar("ConstPaletteSize") or not all(0 <= v <= 1 for v in palette):
        raise ValueError("invalid VBR palette")
    if bool(record.scalar("Flags") & 2) != (times == 0):
        raise ValueError("inconsistent implicit VBR time track")
    dims = (4, 3, 1)
    ptr = times + sum(c * d for c, d in zip(fixed, dims))
    end = ptr + record.scalar("ConstChanMapSize")
    start = len(data) - sum(sizes)
    vector_size = record.scalar("VectorOffsetSize") if second else 0
    float_size = record.scalar("FloatOffsetSize") if second else 0
    width_end = start - vector_size - float_size
    width_start = width_end - 4 * sum(c * d for c, d in zip(moving, dims))
    if not end <= width_start <= end + (3 if second else 0) or any(data[end:width_start]):
        raise ValueError("inconsistent VBR section sizes")
    ticks = key_ticks(data[:times], keys)
    constants = {}
    indices = iter(data[times:ptr])
    for kind, channel in constant_channels(data[ptr:end], moving, fixed):
        sample = tuple(next(indices) for _ in range(dims[kind]))
        if max(sample) >= len(palette):
            raise ValueError("invalid VBR palette index")
        # These are normalized values. The stored ranges vary by track.
        constants[kind, channel] = tuple(palette[i] for i in sample)
    offsets = (data[width_end:width_end + vector_size], data[width_end + vector_size:start])
    blocks = []
    for size in sizes:
        blocks.append(data[start:start + size])
        start += size
    return VbrLayout(ticks, constants, data[width_start:width_end], tuple(blocks), moving, fixed, offsets)


def constant_rotations(record, layout):
    low, high = (-1, 1) if record.kind == "Vbr2AnimationAsset" else (record.scalar("QuatMin"), record.scalar("QuatMax"))
    for (kind, channel), values in layout.constants.items():
        if kind == 0:
            rotation = tuple(low + x * (high - low) for x in values)
            norm = math.sqrt(sum(x * x for x in rotation))
            if not .95 <= norm <= 1.05:
                raise ValueError("invalid constant quaternion")
            yield channel, rotation


def dct_ticks(record):
    """Read the explicit key table and validate the parallel coefficient arrays."""
    ticks = record.values("KeyTimes", 5)
    channels = record.scalar("NumQuats") + record.scalar("NumVec4AndFloat")
    if (len(ticks) != record.scalar("NumKeys") or not ticks or ticks[0] != 0
            or any(t >= u for t, u in zip(ticks, ticks[1:]))):
        raise ValueError("invalid DCT timeline")
    if (len(record.array("DofTableDescBytes", 3)) != channels or
            any(len(record.array("DeltaBase" + axis, 4)) != 2 * channels for axis in "XYZW")
            or not record.array("Data", 3)):
        raise ValueError("invalid DCT channel directory")
    record.array("BitsPerSubblock", 5)
    return ticks
