import os
import pathlib
import struct
import tempfile
import unittest

from nba import _catalog, big4_entries, inventory, read_big4_entry, refpack
from test_source import iso_with


def stream(raw, commands):
    return b"\x10\xfb" + len(raw).to_bytes(3, "big") + commands


def big4(files):
    table_size = sum(len(name.encode()) + 1 + 8 for name, _ in files)
    table_end = 24 + table_size
    data_start = (table_end + 15) & ~15
    cursor, rows, payload = data_start, bytearray(), bytearray()
    for name, value in files:
        encoded = name.encode("ascii")
        rows += struct.pack(">II", cursor, len(value)) + encoded + b"\0"
        cursor += len(value)
        payload += value
    header = (b"BIG4" + cursor.to_bytes(4, "little") + len(files).to_bytes(4, "big") +
              table_end.to_bytes(4, "big"))
    return header + rows + b"L282\x15\x05\0\0" + bytes(data_start - table_end) + payload


class NbaTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = pathlib.Path(tmp.name)

    def test_refpack_literals_and_overlapping_backreference(self):
        self.assertEqual(refpack(stream(b"test", b"\xe0test\xfc")), b"test")
        self.assertEqual(refpack(stream(b"abcabcabc", b"\x0f\x02abc\xfc")), b"abcabcabc")
        self.assertEqual(refpack(stream(b"abcdabcd", b"\xe0abcd\x80\0\x03\xfc")), b"abcdabcd")
        self.assertEqual(refpack(stream(b"aaaaaa", b"\xc1\0\0\0a\xfc")), b"aaaaaa")

    def test_refpack_rejects_bad_header_distance_and_length(self):
        for bad in (b"", b"\x10\xfb\0\0", stream(b"x", b"\0\xff\xfc"),
                    stream(b"abc", b"\xe0abcd\xfc")):
            with self.subTest(data=bad[:8]), self.assertRaises(ValueError):
                refpack(bad)

    def test_big4_and_joliet_iso_lookup(self):
        packed = stream(b"bank", b"\xe0bank\xfc")
        archive = big4([("data\\ant\\newlocomotion.ebo", packed), ("other.bin", b"x")])
        direct = self.root / "a.big"
        direct.write_bytes(archive)
        entries = list(big4_entries(direct))
        self.assertEqual([e.name for e in entries], ["data\\ant\\newlocomotion.ebo", "other.bin"])
        self.assertEqual(refpack(read_big4_entry(direct, entries[0].name)), b"bank")
        self.assertEqual(read_big4_entry(direct, "other.bin"), b"x")
        disc = self.root / "a.iso"
        disc.write_bytes(iso_with(archive, ("data3.big",)))
        self.assertEqual(refpack(read_big4_entry(disc, entries[0].name)), b"bank")

    def test_big4_validates_even_unselected_entries(self):
        data = bytearray(big4([("first", b"ok"), ("last", b"x")]))
        struct.pack_into(">I", data, 16+8+6, len(data))
        path = self.root / "bad.big"
        path.write_bytes(data)
        with self.assertRaises(ValueError):
            read_big4_entry(path, "first")

    def test_ebo_type_and_reference_offsets(self):
        strings = b"EA::Ant::Sample\0walk\0"
        toc = (struct.pack("<HHIII", 0, 0, 1, 0, 20) + struct.pack("<II", 0, 0) +
               struct.pack("<6I", 0, 0, 20, 0, 32, 20) + bytes(16) + strings)
        header = bytearray(128)
        struct.pack_into("<4s17I", header, 0, b"EBO\0", 23, 128, len(toc), 65537, 128, 16,
                         128, 24, 48, 64, 128, 2, 1, 0, 2, 1, 0)
        self.assertEqual(_catalog(header + toc), ({"Sample": 1}, {bytes(16): 20}, {"walk": 20}))
        with self.assertRaises(ValueError):
            _catalog(header + toc[:-1])

    @unittest.skipUnless(os.environ.get("NBALIVE08"), "optional local NBA Live 08 image")
    def test_split_banks_match_combined_and_xml(self):
        source = os.environ["NBALIVE08"]
        counts, names, dependencies = inventory(source, "newlocomotion")
        self.assertEqual((counts["SkelAnim"], counts["ClipControllerAsset"], len(names)), (526, 526, 793))
        self.assertIn("common", dependencies)
        counts, names, _ = inventory(source, "common")
        self.assertEqual((counts["RigAsset"], len(names)), (2, 45))
