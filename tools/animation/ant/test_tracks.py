import struct
import unittest

from dct import Decoder as DctDecoder
from tracks import constant_channels, key_ticks, vbr
from vbr import Decoder as VbrDecoder, _coefficients


class Rec:
    def __init__(self, kind, scalars=None, arrays=None, lists=None):
        self.kind, self.s, self.a, self.l = kind, scalars or {}, arrays or {}, lists or {}

    def scalar(self, name): return self.s[name]
    def array(self, name, kind): return self.a[name]
    def values(self, name, kind): return self.l[name]


def vbr_record(data, sizes=(3, 3), palette_size=0):
    s = dict(QuaternionCount=1, Vector3Count=0, FloatCount=0,
             ConstQuaternionCount=0, ConstVector3Count=0, ConstFloatCount=0,
             NumKeys=9, KeyTimeSize=0, Flags=2, ConstPaletteSize=palette_size,
             ConstChanMapSize=0, VectorOffsetSize=0, FloatOffsetSize=0,
             Dct=1000.0, QuatMin=-1.0, QuatMax=1.0)
    return Rec("VbrAnimationAsset", s, {"Data": data},
               {"FrameBlockSizes": sizes, "ConstantPalette": ()})


class TrackTests(unittest.TestCase):
    def test_runs_and_alternating_channel_map(self):
        self.assertEqual(list(key_ticks((3, 2, 2), 5)), [0, 1, 2, 5, 6])
        self.assertEqual(list(constant_channels((1, 1), (1,), (1,))), [(0, 1)])
        with self.assertRaises(ValueError):
            key_ticks((2, 0, 1), 3)

    def test_vbr_bit_signs_partial_tail_and_shortest_path_nlerp(self):
        self.assertEqual(list(_coefficients((((2, 3),),), b"\0\0\x17")), [[(2, 5)]])
        with self.assertRaises(ValueError):
            list(_coefficients((((2, 3),),), b"\0\0"))
        widths = struct.pack("<4I", 0x10, 0, 0, 0)
        data = widths + b"\0\0\x15" + b"\0\0\x17"
        record = vbr_record(data)
        layout = vbr(record)
        decoder = VbrDecoder(record, layout)
        tail = decoder.block(1)[0, 0][0]
        self.assertEqual(len(tail), 1)
        self.assertLess(tail[0], 0)  # frequency-one basis uses the final overlapping window
        q, = decoder.sample(7.5, ((0, 0),))
        self.assertGreater(q[0], .99)  # antipodal endpoints take the short nlerp path

    def test_vbr_bad_palette_and_truncated_coefficient_stream(self):
        with self.assertRaises(ValueError):
            vbr(vbr_record(bytes(24), palette_size=1))
        widths = struct.pack("<4I", 0x10, 0, 0, 0)
        record = vbr_record(widths + bytes(4), sizes=(2, 2))
        decoder = VbrDecoder(record, vbr(record))
        with self.assertRaises(ValueError):
            decoder.block(0)

    def test_dct_signed_coefficients_scale_and_padding(self):
        s = dict(NumKeys=1, NumQuats=0, NumVec4AndFloat=1, CatchAllBitCount=8,
                 QuantizeMultBlock=1, QuantizeMultSubblock=0)
        arrays = {"DofTableDescBytes": bytes((0x20,)), "BitsPerSubblock": bytes(4),
                  "Data": bytes((0xC0,)) + bytes(31)}
        lists = {"KeyTimes": (0,), "BitsPerSubblock": (0, 0x3000)}
        for axis, first in zip("XYZW", (0, 0, 0, 0)):
            lists["DeltaBase" + axis] = (first,)
            arrays["DeltaBase" + axis] = bytes(2)
        record = Rec("DctAnimationAsset", s, arrays, lists)
        decoder = DctDecoder(record)
        value, = next(decoder.block(0))
        self.assertLess(value[0], 0)  # 3-bit signed 110 is -2; packed big-endian
        arrays["Data"] = bytes((0xC0,)) + bytes(30) + b"\1"
        with self.assertRaises(ValueError):
            DctDecoder(Rec("DctAnimationAsset", s, arrays, lists))


if __name__ == "__main__":
    unittest.main()
