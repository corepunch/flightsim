"""Validate the cooked private CPK1 rigid local animation track layout.

This mirrors the native SkeletalCompactOffsetFrames parser. It neither
reconstructs the owner's source animation nor creates a full matrix table.
Legacy schema-2 packets use their original verified matrix representation.
"""
import math
import struct

CODEC = "offset-cpk1"


def compact_frame_count(data: bytes, bones: int) -> int:
    if not isinstance(data, bytes) or len(data) < 8 or data[:4] != b"CPK1":
        raise ValueError("Invalid compact track header")
    bone_count, frames = struct.unpack_from("<HH", data, 4)
    if bone_count != bones or not 1 <= bone_count <= 512 or not 1 <= frames <= 4096:
        raise ValueError("Compact track dimensions differ from the rig")
    at = 8

    def take(count):
        nonlocal at
        if at + count > len(data):
            raise ValueError("Truncated compact track")
        begin = at
        at += count
        return begin

    def floats(count):
        values = struct.unpack_from(f"<{count}f", data, take(4 * count))
        if any(not math.isfinite(value) for value in values):
            raise ValueError("Non-finite compact track metadata")
        return values

    for _ in range(bones):
        flags = data[take(1)]
        if flags & ~63 or (flags & 32 and flags & 3):
            raise ValueError("Unknown/conflicting compact track flags")
        floats(3)  # base XYZ
        variable = [axis for axis in range(3) if flags & (4 << axis)]
        if any(value <= 0 for value in floats(len(variable))):
            raise ValueError("Invalid varying translation extent")
        if flags & 2:
            q = floats(4)
            if abs(math.sqrt(sum(x * x for x in q)) - 1) > 1e-4:
                raise ValueError("Invalid constant rotation")
        else:
            ranges = {}
            if flags & 32:
                mask = data[take(1)]
                if not 1 <= mask <= 15:
                    raise ValueError("Invalid omitted-index range mask")
                for omitted in range(4):
                    if mask & (1 << omitted):
                        lo, extent = floats(3), floats(3)
                        if any(abs(x) > .707107 for x in lo) or any(
                            e < 0 or a + e > .707107 for a, e in zip(lo, extent)
                        ):
                            raise ValueError("Invalid smallest-three quantization range")
                        ranges[omitted] = (lo, extent)
            index_start = take((frames + 3) // 4)
            if frames % 4 and data[at - 1] >> (2 * (frames % 4)):
                raise ValueError("Nonzero packed omitted-index padding")
            wide = bool(flags & 1)
            width = 2 if wide else 1
            rotation_start = take(frames * 3 * width)
            for frame in range(frames):
                omitted = (data[index_start + frame // 4] >> (2 * (frame % 4))) & 3
                raw = struct.unpack_from("<3h" if wide else "<3b", data, rotation_start + frame * 3 * width)
                if (-32768 if wide else -128) in raw:
                    raise ValueError("Reserved signed rotation key")
                if ranges:
                    if omitted not in ranges:
                        raise ValueError("Missing omitted-index range")
                    lo, extent = ranges[omitted]
                    key = [a + e * (v + 127) / 254 for a, e, v in zip(lo, extent, raw)]
                else:
                    scale = math.sqrt(.5) / (32767 if wide else 127)
                    key = [v * scale for v in raw]
                if sum(x * x for x in key) >= 1:
                    raise ValueError("Invalid omitted quaternion component")
        take(frames * 2 * len(variable))
    if at != len(data):
        raise ValueError("Unexpected trailing compact track bytes")
    return frames
