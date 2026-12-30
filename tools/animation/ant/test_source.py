import pathlib
import struct
import tempfile
import unittest
import zlib

from source import banks


def ant(payload=b"payload"):
    chunk = b"ANTDAT4b" + struct.pack(">II", 16 + len(payload), 0) + payload
    body = b"ANTSTM3b" + struct.pack(">II", 16 + len(chunk), 0) + chunk
    return body


def chunkzip(raw):
    packed = zlib.compress(raw, 9)[2:-4]
    block = struct.pack(">II", len(packed), 1) + packed
    header = b"chunkzip" + struct.pack(">5I", 2, len(raw), 0, 1, 16) + bytes(12)
    data = header + block
    end = len(data)
    aligned = ((end + 8 + 15) // 16) * 16 - 8
    return data + bytes(max(0, aligned - end))


def big(entries):
    # One flat folder table; data entries are concatenated after its metadata.
    count = len(entries)
    start = 48 + count * 16
    names = bytearray()
    for name, _data in entries:
        names += b"\0\0" + name.encode("ascii")
        names += bytes(14 - len(name))
    names.extend(bytes((-len(names)) % 16))
    dirs = b"common\0\0"
    span = len(names) + len(dirs)
    data_start = start + span
    file_table = bytearray()
    payload = bytearray()
    pos = data_start
    for _name, data in entries:
        file_table += struct.pack(">IIII", pos, 0, len(data), 0)
        payload += data
        pos += len(data)
    header = b"EB\0\3" + struct.pack(">IHBBIIBBHQ", count, 0, 0, 0, start, span, 16, 8, 1, pos)
    header = header.ljust(48, b"\0")
    return header + file_table + names + dirs + payload


def iso_record(name, extent, size, directory=False):
    ident = name.encode("utf-16-be") if name else b"\0"
    n = 33 + len(ident)
    if n & 1:
        n += 1
    record = bytearray(n)
    record[0] = n
    record[2:6] = extent.to_bytes(4, "little")
    record[6:10] = extent.to_bytes(4, "big")
    record[10:14] = size.to_bytes(4, "little")
    record[14:18] = size.to_bytes(4, "big")
    record[25] = 2 if directory else 0
    record[28:30] = b"\x01\0"
    record[30:32] = b"\0\x01"
    record[32] = len(ident)
    record[33:33 + len(ident)] = ident
    return bytes(record)


def iso_with(big_bytes):
    image = bytearray(80 * 2048)
    d = memoryview(image)[16 * 2048:17 * 2048]
    d[0] = 2
    d[1:6] = b"CD001"
    d[6] = 1
    d[88:91] = b"%/E"
    d[156:190] = iso_record("", 50, 2048, True)
    paths = [
        (50, "PS3_GAME", 51), (51, "USRDIR", 52),
        (52, "databigs", 53), (53, "ps3", 54),
    ]
    for extent, child, next_extent in paths:
        pos = extent * 2048
        rec = iso_record(child, next_extent, 2048, True)
        image[pos:pos + len(rec)] = rec
    pos = 54 * 2048
    rec = iso_record("be_gp.big", 60, len(big_bytes))
    image[pos:pos + len(rec)] = rec
    image[60 * 2048:60 * 2048 + len(big_bytes)] = big_bytes
    return image


class SourceTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = pathlib.Path(self.tmp.name)
        self.stream = ant()

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, name, data):
        path = self.root / name
        path.write_bytes(data)
        return path

    def test_raw_and_chunkzip_cba(self):
        self.assertEqual(list(banks(self.write("raw.cba", self.stream))), [("raw.cba", self.stream)])
        self.assertEqual(list(banks(self.write("packed.cba", chunkzip(self.stream)))), [("packed.cba", self.stream)])

    def test_big_yields_decoded_banks(self):
        packed = big([("one.cba", self.stream), ("ignore.bin", b"x")])
        self.assertEqual(list(banks(self.write("banks.big", packed))), [("one.cba", self.stream)])

    def test_iso_follows_only_joliet_target_path(self):
        path = self.write("game.iso", iso_with(big([("fighter.cba", chunkzip(self.stream))])))
        self.assertEqual(list(banks(path)), [("fighter.cba", self.stream)])

    def test_rejects_bad_inputs(self):
        for name, data in (("bad.cba", b"x" * 50), ("bad.big", b"EB\0\3"), ("bad.iso", b"x" * 4096)):
            with self.subTest(name=name), self.assertRaises(ValueError):
                list(banks(self.write(name, data)))

    def test_rejects_corrupt_chunkzip(self):
        data = bytearray(chunkzip(self.stream))
        data[40:44] = b"\xff\xff\xff\xff"
        with self.assertRaises(ValueError):
            list(banks(self.write("broken.cba", data)))


if __name__ == "__main__":
    unittest.main()
