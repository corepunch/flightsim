"""Read the independent DCT track family. One block contains eight keys."""
import math

from tracks import dct_ticks


def _signed(value, width):
    sign = 1 << (width - 1)
    return (value ^ sign) - sign


def _directory(record):
    words = record.values("BitsPerSubblock", 5)
    escape = record.scalar("CatchAllBitCount")
    pos = 0
    channels = []
    for entry in record.array("DofTableDescBytes", 3):
        length = entry >> 4
        if entry & 15 or length > 8 or pos + length > len(words):
            raise ValueError("invalid DCT frequency count")
        bands = []
        for word in words[pos:pos+length]:
            widths = tuple((word >> shift) & 15 for shift in (12, 8, 4, 0))
            if 15 in widths and not 0 < escape <= 32:
                raise ValueError("unsupported DCT escape width")
            bands.append(tuple(escape if n == 15 else n for n in widths))
        pos += length
        channels.append(bands)
    if pos != len(words):
        raise ValueError("invalid DCT frequency directory")
    return channels


class Decoder:
    def __init__(self, record):
        self.ticks = dct_ticks(record)
        self.rotations = record.scalar("NumQuats")
        self.base = tuple(zip(*(record.values("DeltaBase" + axis, 4) for axis in "XYZW")))
        self.widths = _directory(record)
        self.data = record.array("Data", 3)
        self.bits = sum(sum(band) for channel in self.widths for band in channel)
        self.omitted = sum(sum(channel[0]) for channel in self.widths if channel)
        self.blocks = (len(self.ticks) + 7) // 8
        used = (self.blocks * self.bits - self.omitted + 7) // 8
        if len(self.data) != max(32, 16 + (used + 15) // 16 * 16) or any(self.data[used:]):
            raise ValueError("DCT block size or padding mismatch")
        mult = record.scalar("QuantizeMultBlock")
        slope = record.scalar("QuantizeMultSubblock") / 10
        if not mult:
            raise ValueError("invalid DCT quantizer")
        self.basis = tuple(tuple((.25 if k == 0 else math.cos(math.pi * k * (2*t + 1) / 16) / 2)
                                 * (1 + k * slope) / mult for k in range(8)) for t in range(8))

    def block(self, index):
        if not 0 <= index < self.blocks:
            raise ValueError("invalid DCT block")
        start = index * self.bits - (self.omitted if index else 0)
        end = (index + 1) * self.bits - self.omitted
        stop = (end + 7) // 8
        packed = int.from_bytes(self.data[start // 8:stop], "big")
        pos = stop * 8 - start
        count = min(8, len(self.ticks) - 8*index)
        for channel, bands in enumerate(self.widths):
            values = [[0] * 8 for _ in range(4)]
            for k, widths in enumerate(bands):
                if not index and not k:
                    continue
                for axis, width in enumerate(widths):
                    if width:
                        pos -= width
                        values[axis][k] = _signed((packed >> pos) & ((1 << width) - 1), width)
            for lane, base in zip(values, self.base[channel]):
                lane[0] = _signed((lane[0] + base) & 65535, 16)
            yield tuple(tuple(sum(w*x for w, x in zip(row, lane)) for lane in values)
                        for row in self.basis[:count])
