import struct
import unittest

from stream import checked_times, raw_keys, records


def schema(fields, width, key=7, name="Test"):
    names = bytearray(name.encode() + b"\0")
    rows = bytearray()
    for field, kind, pos in fields:
        no = len(names)
        names += field.encode() + b"\0"
        rows += struct.pack(">IHHII", 0, no, kind, 0, pos)
    end = 48 + 16 * len(fields)
    desc = struct.pack(">8I", len(fields), end, 0, end, len(names), width, 0, key)
    return struct.pack(">Q", 1) + struct.pack(">Q", 16) + desc + bytes(16) + rows + names


def record(key=7, body=80, size=256, name=b"unit"):
    data = bytearray(size)
    struct.pack_into(">I", data, 28, key)
    struct.pack_into(">I", data, 32, body)
    data[64:64 + len(name) + 1] = name + b"\0"
    return data


def chunk(tag, payload):
    return struct.pack(">8sII", tag, 16 + len(payload), 0) + payload


def bank(schemas, data):
    body = chunk(b"ANTREF2b", schemas) + chunk(b"ANTDAT4b", data)
    return struct.pack(">8sII", b"ANTSTM3b", 16 + len(body), 0) + body


class StreamTests(unittest.TestCase):
    def test_schema_field_offsets_scalar_array_and_refs(self):
        sch = schema([("Count", 0x600, 3), ("Samples", 0x8800, 8), ("Refs", 0x8900, 24)], 40)
        data = record()
        struct.pack_into(">i", data, 83, -9)
        struct.pack_into(">IIQ", data, 88, 2, 2, 128)
        struct.pack_into(">IIQ", data, 104, 1, 1, 144)
        struct.pack_into(">2f", data, 128, 1.25, 2.5)
        struct.pack_into(">Q", data, 144, 0x1234)
        obj, = records(bank(sch, data))
        self.assertEqual((obj.kind, obj.name, obj.scalar("Count")), ("Test", "unit", -9))
        self.assertEqual(obj.values("Samples", 8), (1.25, 2.5))
        self.assertEqual(obj.values("Refs", 9), (0x1234,))

    def test_array_bounds_and_count(self):
        sch = schema([("Items", 0x8800, 0)], 16)
        data = record(size=128)
        struct.pack_into(">IIQ", data, 80, 2, 1, 120)
        obj, = records(bank(sch, data))
        with self.assertRaises(ValueError):
            obj.array("Items", 8)
        struct.pack_into(">IIQ", data, 80, 1, 1, 127)
        obj, = records(bank(sch, data))
        with self.assertRaises(ValueError):
            obj.array("Items", 8)

    def test_envelope_and_schema_failures(self):
        sch = schema([], 0)
        good = bank(sch, record())
        for bad in (b"", good[:12], good[:8] + b"\0\0\0\0" + good[12:]):
            with self.subTest(length=len(bad)), self.assertRaises(ValueError):
                list(records(bad))
        with self.assertRaises(ValueError):
            list(records(struct.pack(">8sII", b"ANTSTM3b", 16, 0)))
        truncated_schema = struct.pack(">Q", 1) + struct.pack(">Q", 999)
        with self.assertRaises(ValueError):
            list(records(bank(truncated_schema, record())))
        duplicate = struct.pack(">Q", 2) + struct.pack(">QQ", 24, 24) + sch[16:]
        with self.assertRaises(ValueError):
            list(records(bank(duplicate, record())))

    def test_unknown_scalar_type_and_nested_child_offset(self):
        child_sch = schema([("Value", 0x600, 0)], 4, key=8, name="BoneChannel")
        # Two schemas in one descriptor directory, with independently placed descriptors.
        first = schema([("Mystery", 0x2222, 0), ("Children", 0x8900, 0)], 16)
        second = child_sch[16:]
        # Build a two-entry schema payload and patch the child's absolute descriptor offset.
        primary = first[16:]
        child_off = 24 + len(primary)
        both = struct.pack(">Q", 2) + struct.pack(">QQ", 24, child_off) + primary + second
        data = record(size=256)
        struct.pack_into(">IIQ", data, 80, 1, 1, 128)
        struct.pack_into(">Q", data, 128, 160)
        struct.pack_into(">I", data, 240, 42)
        struct.pack_into(">I", data, 160 + 28, 8)
        struct.pack_into(">I", data, 160 + 32, 80)
        parent, = records(bank(both, data))
        with self.assertRaises(ValueError):
            parent.scalar("Mystery")
        child, = parent.children("Children", "BoneChannel")
        self.assertEqual(child.scalar("Value"), 42)

    def test_coincident_sync_times_and_bad_raw_layout(self):
        self.assertEqual(checked_times((0.0, 3.0, 3.0, 7.0), 7.0), (0.0, 3.0, 3.0, 7.0))
        with self.assertRaises(ValueError):
            checked_times((0.0, 4.0, 3.0), 3.0)
        fields = [("QuatCount", 0x100, 0), ("Vec3Count", 0x100, 1),
                  ("FloatCount", 0x100, 2), ("NumKeys", 0x700, 4),
                  ("KeyTimes", 0x8400, 8), ("Data", 0x8800, 24)]
        data = record(size=128)
        data[80:83] = b"\x02\x02\x01"
        obj, = records(bank(schema(fields, 40, name="RawAnimationAsset"), data))
        with self.assertRaises(ValueError):
            list(raw_keys(obj))


if __name__ == "__main__":
    unittest.main()
