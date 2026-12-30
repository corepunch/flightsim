"""Read the big-endian, reflective ANT stream variant in PS3 CBA banks.

Offsets in a schema are relative to its descriptor. An embedded record's
body is relative to its own header, but arrays refer to the outer DAT.
"""
from __future__ import annotations

import math
import struct
from dataclasses import dataclass

_HEADER = struct.Struct(">8sII")
_TYPES = {1: "B", 2: "b", 3: "B", 4: "h", 5: "H", 6: "i", 7: "I", 8: "f",
          9: "Q", 12: "4f", 13: "4f", 15: "16s"}


def _span(data, offset, length):
    if offset < 0 or length < 0 or offset + length > len(data):
        raise ValueError("range outside ANT record")
    return data[offset:offset + length]


def _word(data, offset):
    return int.from_bytes(_span(data, offset, 4), "big")


def _name(data, offset):
    if not 0 <= offset < len(data):
        raise ValueError("name outside string table")
    end = data.find(b"\0", offset, offset + 4096)
    if end < 0:
        raise ValueError("unterminated name")
    return data[offset:end].decode("utf-8", "replace")


@dataclass(frozen=True)
class Schema:
    name: str
    width: int
    fields: dict[str, tuple[int, int]]


def _schemas(data):
    count = int.from_bytes(_span(data, 0, 8), "big")
    directory = _span(data, 8, 8 * count)
    result = {}
    for (offset,) in struct.iter_unpack(">Q", directory):
        n, end, refs, strings, length, width, flags, key = struct.unpack(
            ">8I", _span(data, offset, 32))
        if end != 48 + n * 16 or strings != end + refs * 8 or key in result:
            raise ValueError("bad ANT type descriptor")
        names = bytes(_span(data, offset + strings, length))
        fields = {}
        for _, name, kind, _, pos in struct.iter_unpack(">IHHII", _span(data, offset + 48, n * 16)):
            if not name:  # Anonymous base
                continue
            field = _name(names, name)
            if field in fields or pos >= width:
                raise ValueError("invalid ANT field")
            fields[field] = (kind, pos)
        result[key] = Schema(_name(names, flags & 0xffff), width, fields)
    return result


class Record:
    __slots__ = ("_data", "_schemas", "_start", "_body", "schema")

    def __init__(self, data, schemas, start=0):
        self._data, self._schemas, self._start = data, schemas, start
        schema = schemas.get(_word(data, start + 28))
        self._body = start + _word(data, start + 32)
        if schema is None or self._body < start + 64 or self._body + schema.width > len(data):
            raise ValueError("unknown or truncated ANT record")
        self.schema = schema

    @property
    def kind(self):
        return self.schema.name

    @property
    def guid(self):
        return bytes(self._data[self._start + 48:self._start + 64])

    @property
    def name(self):
        return _name(bytes(self._data[self._start + 64:self._body]), 0)

    def _field(self, field, kind, size):
        if field not in self.schema.fields:
            raise ValueError(f"{self.kind} has no {field}")
        actual, pos = self.schema.fields[field]
        if actual != kind or pos + size > self.schema.width:
            raise ValueError(f"unexpected {self.kind}.{field} layout")
        return _span(self._data, self._body + pos, size)

    def scalar(self, field):
        kind = self.schema.fields.get(field, (0, 0))[0]
        if kind not in (0x100, 0x300, 0x400, 0x500, 0x600, 0x700, 0x800, 0xf00):
            raise ValueError(f"unknown scalar {self.kind}.{field}")
        fmt = ">" + _TYPES[kind >> 8]
        return struct.unpack(fmt, self._field(field, kind, struct.calcsize(fmt)))[0]

    def array(self, field, kind, stride=None):
        """Return a checked view of typed storage, including zero-length arrays."""
        count, capacity, offset = struct.unpack(">IIQ", self._field(field, 0x8000 | kind << 8, 16))
        if count > capacity:
            raise ValueError(f"invalid {self.kind}.{field} count")
        if stride is None:
            stride = struct.calcsize(">" + _TYPES[kind])
        return _span(self._data, offset, count * stride)

    def values(self, field, kind):
        return tuple(v for (v,) in struct.iter_unpack(">" + _TYPES[kind], self.array(field, kind)))

    def refs(self, field):
        return self.values(field, 15)

    def children(self, field, expected):
        for (start,) in struct.iter_unpack(">Q", self.array(field, 9)):
            child = Record(self._data, self._schemas, start)
            if child.kind != expected:
                raise ValueError(f"unexpected {child.kind} in {field}")
            yield child

    def base(self):
        # These inherited references have no field name in this stream
        # variant. Verify the pointed-to record before reading its fields.
        if self.kind == "ActorControllerAsset":
            offset, expected = 32, "ControllerAsset"
        else:
            offset = {"VbrAnimationAsset": 48, "Vbr2AnimationAsset": 48,
                      "DctAnimationAsset": 128, "RawAnimationAsset": 32}.get(self.kind)
            expected = "AnimationAsset"
        if offset is None or offset + 8 > self.schema.width:
            raise ValueError("unsupported base record")
        ptr = int.from_bytes(self._data[self._body+offset:self._body+offset+8], "big")
        record = Record(self._data, self._schemas, ptr)
        if record.kind != expected:
            raise ValueError("unexpected inherited type")
        return record

    def child(self, field, expected):
        ptr = int.from_bytes(self._field(field, 0x900, 8), "big")
        if not ptr:
            return None
        child = Record(self._data, self._schemas, ptr)
        if child.kind != expected:
            raise ValueError(f"unexpected {child.kind} in {field}")
        return child

    def slots(self):
        schema = self._schemas_by_name("LayoutEntry")
        if schema.fields != {"Name": (0x8200, 0), "Type": (0x700, 16), "Annotation": (0x700, 20)}:
            raise ValueError("unknown LayoutEntry format")
        for size, capacity, ptr, kind, annotation in struct.iter_unpack(">IIQII8x", self.array("Slots", 10, 32)):
            if size > capacity:
                raise ValueError("invalid layout name")
            yield _name(bytes(_span(self._data, ptr, size)), 0), kind, annotation

    def camera_slots(self):
        names = list(self.children("DofNames", "CameraDofMappingFeatureAsset_DofName"))
        layouts, ids = self.refs("LayoutAssets"), self.values("DofIDs", 6)
        if len(layouts) != len(names) or len(ids) != len(names) or len(set(ids)) != len(ids):
            raise ValueError("invalid camera mapping")
        for key, entry in zip(layouts, names):
            name = _name(bytes(entry.array("DofName", 2)), 0)
            # The camera feature supplies names for native layouts without
            # reflected slots. Untyped lens and clip-plane controls are scalars.
            kind = 13 if name.endswith(".q") else 12 if name.endswith(".t") else 8
            yield key, (name, kind, 0)

    def rig_defaults(self):
        """Named local scale, translation and rotation defaults on the PS3 rig."""
        for width, kind in ((3, 12), (4, 13)):
            schema = self._schemas_by_name(f"DefaultDofVector{width}")
            if schema.width != 32 or schema.fields != {"DofName": (0x8200, 0), "Value": (kind << 8, 16)}:
                raise ValueError("unknown default vector layout")
            data = self.array(f"DefaultVector{width}Values", 10, 32)
            for size, capacity, ptr, *value in struct.iter_unpack(">IIQ4f", data):
                if size > capacity or not all(map(math.isfinite, value)):
                    raise ValueError("invalid rig default")
                name = _name(bytes(_span(self._data, ptr, size)), 0)
                if width == 4:
                    _check_quaternion(value)
                yield name, tuple(value[:width])

    def joints(self):
        # The PS3 JointInfo inline array has 16-byte alignment.
        if self._schemas_by_name("JointInfo").fields != {"JointName": (0x8200, 0), "ParentIndex": (0x600, 16)}:
            raise ValueError("unknown JointInfo layout")
        for index, (size, capacity, ptr, parent) in enumerate(
                struct.iter_unpack(">IIQi12x", self.array("Joints", 10, 32))):
            if size > capacity or not -1 <= parent < index:
                raise ValueError("invalid joint hierarchy")
            yield _name(bytes(_span(self._data, ptr, size)), 0), parent

    def _schemas_by_name(self, name):
        for schema in self._schemas.values():
            if schema.name == name:
                return schema
        raise ValueError(f"missing schema {name}")


def records(bank):
    """Stream objects in storage order, sharing a single bank and schema."""
    data = memoryview(bank)
    magic, size, _ = _HEADER.unpack(_span(data, 0, _HEADER.size))
    if magic != b"ANTSTM3b" or size != len(data):
        raise ValueError("invalid ANTSTM3b envelope")
    offset, schemas = _HEADER.size, None
    while offset < size:
        tag, length, _ = _HEADER.unpack(_span(data, offset, _HEADER.size))
        payload = _span(data, offset + _HEADER.size, length - _HEADER.size)
        if tag == b"ANTREF2b" and schemas is None:
            schemas = _schemas(payload)
        elif tag == b"ANTDAT4b" and schemas:
            yield Record(payload, schemas)
        else:
            raise ValueError(f"unexpected ANT chunk {tag!r}")
        offset += length
    if not schemas:
        raise ValueError("missing ANT schema")


def checked_times(times, end):
    # Coincident sync points encode a zero-length interval.
    if (not times or times[0] != 0 or times[-1] != end or
            not all(math.isfinite(v) for v in times) or
            any(b < a for a, b in zip(times, times[1:]))):
        raise ValueError("invalid time channel")
    return times


def _check_quaternion(q):
    if not .95 <= sum(x * x for x in q) <= 1.05:
        raise ValueError("invalid rotation")


def marker_tracks(tag):
    """Sparse bone event records. No interpolation or skeleton inference."""
    duration = tag.scalar("Duration")
    if not 0 <= tag.scalar("ContactTime") <= duration:
        raise ValueError("invalid contact tick")
    for bone in tag.children("BoneChannels", "BoneChannel"):
        name = _name(bytes(bone.array("BoneName", 2)), 0)
        times = checked_times(bone.values("TimeChannel", 8), duration)
        positions = tuple(struct.iter_unpack(">4f", bone.array("PositionChannel", 12)))
        rotations = tuple(struct.iter_unpack(">4f", bone.array("RotationChannel", 13)))
        if len(positions) != len(times) or len(rotations) != len(times):
            raise ValueError("marker channel length mismatch")
        for p, q in zip(positions, rotations):
            if not all(math.isfinite(x) for x in p):
                raise ValueError("invalid position")
            _check_quaternion(q)
        yield bone.scalar("BoneIndex"), name, times, positions, rotations


def raw_keys(record):
    """Only the observed one-quaternion, two-vector, one-float padded layout."""
    if record.kind != "RawAnimationAsset" or tuple(
            record.scalar(k) for k in ("QuatCount", "Vec3Count", "FloatCount")) != (1, 2, 1):
        raise ValueError("unsupported raw channel layout")
    times = record.values("KeyTimes", 4)
    data = record.array("Data", 8)
    if (not times or len(times) != record.scalar("NumKeys") or len(data) != 64 * len(times)
            or any(t >= u for t, u in zip(times, times[1:]))):
        raise ValueError("invalid raw timeline")
    for tick, frame in zip(times, struct.iter_unpack(">16f", data)):
        if not all(math.isfinite(x) for x in frame):
            raise ValueError("invalid raw frame")
        _check_quaternion(frame[:4])
        yield tick, frame[:4], frame[4:7], frame[8:11], frame[12]
