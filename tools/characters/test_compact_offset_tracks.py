import struct
import unittest
from compact_offset_tracks import compact_frame_count


class CompactOffsetTrackTests(unittest.TestCase):
    def constant(self):
        return (b"CPK1" + struct.pack("<HHB", 1, 2, 2)
                + struct.pack("<3f", 0, 0, 0)
                + struct.pack("<4f", 0, 0, 0, 1))

    def range8(self):
        return (b"CPK1" + struct.pack("<HHB", 1, 2, 32)
                + struct.pack("<3f", 0, 0, 0) + bytes([8])
                + struct.pack("<6f", 0, 0, 0, 0, 0, .1)
                + bytes([15]) + struct.pack("<6b", -127, -127, -127, -127, -127, 127))

    def test_valid_constant_and_range(self):
        self.assertEqual(compact_frame_count(self.constant(), 1), 2)
        self.assertEqual(compact_frame_count(self.range8(), 1), 2)

    def test_fail_closed_bounds_and_flags(self):
        for raw in (self.constant()[:-1], self.constant() + b"x", b"BAD1" + self.constant()[4:]):
            with self.assertRaises(ValueError):
                compact_frame_count(raw, 1)
        with self.assertRaises(ValueError):
            compact_frame_count(self.constant(), 2)
        invalid = bytearray(self.range8())
        invalid[8] = 128
        with self.assertRaises(ValueError):
            compact_frame_count(bytes(invalid), 1)

    def test_invalid_quaternion_and_range_key(self):
        invalid = bytearray(self.constant())
        invalid[21:37] = struct.pack("<4f", 0, 0, 0, 0)
        with self.assertRaises(ValueError):
            compact_frame_count(bytes(invalid), 1)
        invalid = bytearray(self.range8())
        invalid[21] = 1  # omits index 3, but only index 0 has a range
        with self.assertRaises(ValueError):
            compact_frame_count(bytes(invalid), 1)
        invalid = bytearray(self.range8())
        invalid[-1] = 128  # reserved signed -128
        with self.assertRaisesRegex(ValueError, "Reserved"):
            compact_frame_count(bytes(invalid), 1)


if __name__ == "__main__":
    unittest.main()
