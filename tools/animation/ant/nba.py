"""Bounded metadata reader for NBA Live 08's BIG4 and RefPack banks."""
from __future__ import annotations

import argparse
from collections import Counter
import pathlib
import struct
import uuid
import xml.etree.ElementTree as ET
from dataclasses import dataclass

from source import _iso_file, _read_at

_MAX_TABLE = 16 * 1024**2
_MAX_ENTRIES = 100_000
_MAX_EXPANDED = 64 * 1024**2


@dataclass(frozen=True)
class Big4Entry:
    name: str
    offset: int
    size: int


def _archive(file, path, archive_name):
    size = path.stat().st_size
    base, length = (0, size) if path.suffix.casefold() == ".big" else _iso_file(
        file, size, ("PS3_GAME", "USRDIR", archive_name))
    if length < 24 or base + length > size:
        raise ValueError("invalid BIG4 bounds")
    header = _read_at(file, base, 16, size)
    if header[:4] != b"BIG4" or int.from_bytes(header[4:8], "little") != length:
        raise ValueError("invalid BIG4 header")
    count, end = struct.unpack_from(">II", header, 8)
    if count > _MAX_ENTRIES or not 24 + count * 10 <= end <= min(_MAX_TABLE, length):
        raise ValueError("invalid BIG4 directory bounds")
    table = _read_at(file, base + 16, end - 16, size)
    if table[-8:] != b"L282\x15\x05\0\0":
        raise ValueError("unrecognized BIG4 table trailer")
    cursor = 0
    for _ in range(count):
        # The offset and stored length precede each name, including the first.
        tail = table.find(b"\0", cursor + 8, len(table)-8)
        if tail <= cursor + 8:
            raise ValueError("empty or truncated BIG4 name")
        name = table[cursor+8:tail].decode("ascii")
        offset, stored = struct.unpack_from(">II", table, cursor)
        if offset < end or offset + stored > length:
            raise ValueError("BIG4 member outside archive")
        cursor = tail + 1
        yield Big4Entry(name, base + offset, stored)
    if cursor != len(table) - 8:
        raise ValueError("BIG4 directory count mismatch")


def big4_entries(path, archive_name="data3.big"):
    """Read absolute member offsets from the observed NBA BIG4 layout."""
    path = pathlib.Path(path)
    with path.open("rb") as file:
        yield from _archive(file, path, archive_name)


def read_big4_entry(path, entry_name, archive_name="data3.big"):
    path = pathlib.Path(path)
    with path.open("rb") as file:
        matches = [e for e in _archive(file, path, archive_name) if e.name.casefold() == entry_name.casefold()]
        if len(matches) != 1 or matches[0].size > _MAX_EXPANDED:
            raise ValueError("missing, oversized or ambiguous BIG4 entry")
        entry = matches[0]
        return _read_at(file, entry.offset, entry.size, path.stat().st_size)


def refpack(data: bytes) -> bytes:
    """Decode the observed 10FB/24-bit EA RefPack form with strict bounds."""
    if len(data) < 6 or data[:2] != b"\x10\xfb":
        raise ValueError("unsupported RefPack header")
    expected = int.from_bytes(data[2:5], "big")
    if expected > _MAX_EXPANDED:
        raise ValueError("RefPack output exceeds limit")
    output = bytearray()
    src = 5

    def literal(length):
        nonlocal src
        if src + length > len(data) or len(output) + length > expected:
            raise ValueError("truncated or oversized RefPack literal")
        output.extend(data[src:src + length])
        src += length

    def backref(length, distance):
        if distance <= 0 or distance > len(output) or len(output) + length > expected:
            raise ValueError("invalid RefPack back-reference")
        for _ in range(length):
            output.append(output[-distance])

    ended = False
    while src < len(data):
        code = data[src]
        src += 1
        if code < 0x80:
            if src >= len(data):
                raise ValueError("truncated short RefPack command")
            b1 = data[src]
            src += 1
            raw, length = code & 3, ((code & 0x1c) >> 2) + 3
            distance = ((code & 0x60) << 3) + b1 + 1
            literal(raw)
            backref(length, distance)
        elif code < 0xc0:
            if src + 2 > len(data):
                raise ValueError("truncated medium RefPack command")
            b1, b2 = data[src:src + 2]
            src += 2
            raw, length = b1 >> 6, (code & 0x3f) + 4
            distance = ((b1 & 0x3f) << 8) + b2 + 1
            literal(raw)
            backref(length, distance)
        elif code < 0xe0:
            if src + 3 > len(data):
                raise ValueError("truncated long RefPack command")
            b1, b2, b3 = data[src:src + 3]
            src += 3
            raw, length = code & 3, ((code & 0x0c) << 6) + b3 + 5
            distance = ((code & 0x10) << 12) + (b1 << 8) + b2 + 1
            literal(raw)
            backref(length, distance)
        elif code < 0xfc:
            literal((code & 0x1f) * 4 + 4)
        else:
            literal(code & 3)
            ended = True
            break
    if not ended or src != len(data) or len(output) != expected:
        raise ValueError("RefPack length or terminator mismatch")
    return bytes(output)


def _member(path, name):
    return refpack(read_big4_entry(path, "data\\ant\\32bit\\banks\\" + name))


def _catalog(bundle):
    """Check the observed v23 type, reference, GUID and string tables."""
    if len(bundle) < 128 or bundle[:4] != b"EBO\0":
        raise ValueError("invalid EBO header")
    h = struct.unpack_from("<18I", bundle)
    start, size, types, refs, ids, strings = (h[i] for i in (2, 3, 6, 8, 9, 10))
    if (h[1] != 23 or h[5] != 128 or start < 128 or h[11] != start or start + size != len(bundle)
            or types % 16 or types + 8*h[13] != refs or refs + 12*h[15] != ids
            or ids + 16*h[16] != strings or strings >= size or h[13] > 65536):
        raise ValueError("unsupported EBO table layout")
    toc = memoryview(bundle)[start:]
    names = []
    for offset, _ in struct.iter_unpack("<II", toc[types:refs]):
        pos = start + strings + offset
        end = bundle.find(b"\0", pos, pos+256)
        if end < 0:
            raise ValueError("unterminated EBO type")
        names.append(bundle[pos:end].decode("ascii"))
    counts = Counter()
    for flag, index, count, stride, offset in struct.iter_unpack("<HHIII", toc[:types]):
        if index >= len(names) or flag > 1 or offset + count*stride > start:
            raise ValueError("invalid EBO record")
        if names[index]:
            counts[names[index].removeprefix("EA::Ant::")] += 1
    guids, assets = {}, {}
    for _, key, target in struct.iter_unpack("<III", toc[refs:ids]):
        if target >= start or ids + key >= size:
            raise ValueError("invalid EBO reference")
        if ids + key < strings:
            if key % 16:
                raise ValueError("unaligned EBO GUID")
            guids[bytes(toc[ids+key:ids+key+16])] = target
        else:
            pos = start + ids + key
            end = bundle.find(b"\0", pos, pos+256)
            if end < 0:
                raise ValueError("unterminated EBO asset name")
            assets[bundle[pos:end].decode("ascii")] = target
    return counts, guids, assets


def inventory(path, bank):
    """Verify that the embedded and split TOCs agree with the named XML manifest."""
    bundle = _member(path, bank + ".ebo")
    counts, guids, assets = _catalog(bundle)
    start = struct.unpack_from("<I", bundle, 8)[0]
    split = _member(path, "split\\" + bank + ".ebo")
    # Word 11 points at the optional embedded TOC. The split body has no trailer.
    if (len(split) != start or split[44:48] != bytes(4) or split[:44] != bundle[:44] or
            memoryview(split)[48:] != memoryview(bundle)[48:start]):
        raise ValueError("split EBO differs from combined bank")
    del split
    if memoryview(bundle)[start:] != _member(path, "split\\" + bank + ".toc"):
        raise ValueError("split TOC differs from embedded TOC")
    xml = _member(path, bank + ".xml")
    if len(xml) > _MAX_TABLE or not xml.startswith(b"<BankTOC "):
        raise ValueError("unsupported bank index")
    root = ET.fromstring(xml)
    if root.get("Name") != bank or root.find("contents") is None:
        raise ValueError("unmatched bank index")
    # The GUIDs retain canonical byte order. The name lookup only indexes
    # one occurrence of repeated rig operations, the GUID table has them all.
    items = root.findall("contents/asset")
    names = [item.attrib["Name"] for item in items]
    occurrences = Counter(names)
    for item, name in zip(items, names):
        target = guids.get(uuid.UUID(item.attrib["GUID"]).bytes)
        if target is None or name not in assets or (occurrences[name] == 1 and assets[name] != target):
            raise ValueError(f"unresolved XML asset in {bank}")
    return counts, names, [e.attrib["Name"] for e in root.findall("dependencies/dependency")]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=pathlib.Path, help="NBA Live 08 PS3 ISO")
    parser.add_argument("--list", action="store_true", help="Include named assets in the two indexes")
    parser.add_argument("--foot-ik", action="store_true", help="Inspect the ordered player foot plant bindings")
    args = parser.parse_args()
    if args.foot_ik:
        from ebo import Bank, PlayerRig, operator_stack, plant_settings
        bank = Bank(args.source, "common")
        for i, (name, _, channels) in enumerate(operator_stack(bank, PlayerRig(bank)), 1):
            if "foot" in name.lower() or name in ("IkRigToHIkRig", "HumanIK"):
                print(f"{i:2}  {name}   " + ", ".join(channels))
        for stage, values in zip(("pre", "post"), plant_settings(bank)):
            print(f"Unlabelled {stage} values  " + ", ".join(f"{x:g}" for x in values))
        return
    extensions = Counter(pathlib.PureWindowsPath(e.name).suffix.lower()
                         for i in range(1, 6) for e in big4_entries(args.source, f"data{i}.big"))
    print(f"{sum(extensions.values())} members, {extensions['.cba']} CBA, {extensions['.ebo']} EBO")
    for bank in ("common", "newlocomotion"):
        counts, names, dependencies = inventory(args.source, bank)
        print(f"{bank}  {len(names)} assets  dependencies {', '.join(dependencies) or 'none'}")
        for kind, count in sorted(counts.items()):
            print(f"  {kind:42} {count}")
        if args.list:
            print(*names, sep="\n")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, ET.ParseError) as error:
        raise SystemExit(f"Cannot inspect NBA banks: {error}")
