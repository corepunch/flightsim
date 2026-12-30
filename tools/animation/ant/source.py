"""Bounded, read-only readers for EA ANT source packages."""

from __future__ import annotations

import pathlib
import struct
import zlib
from collections.abc import Iterator

_MAX_ISO = 128 * 1024**3
_MAX_ENTRY = 512 * 1024**2
_MAX_DECODED = 512 * 1024**2
_MAX_METADATA = 64 * 1024**2
_MAX_ENTRIES = 100_000
_CHUNKZIP = b"chunkzip"


def _read_at(f, offset: int, size: int, limit: int) -> bytes:
    if offset < 0 or size < 0 or offset > limit or size > limit - offset:
        raise ValueError("source range is outside the input")
    f.seek(offset)
    data = f.read(size)
    if len(data) != size:
        raise ValueError("truncated source")
    return data


def _chunkzip(data: bytes) -> bytes:
    if not data.startswith(_CHUNKZIP):
        return data
    if len(data) < 40:
        raise ValueError("truncated chunkzip header")
    version, decoded_size, _block_size, blocks, alignment = struct.unpack_from(">5I", data, 8)
    if version != 2 or decoded_size > _MAX_DECODED or blocks > 1_000_000:
        raise ValueError("unsupported or oversized chunkzip")
    if alignment == 0 or alignment > 1 << 20:
        raise ValueError("invalid chunkzip alignment")
    pos = 40
    out = bytearray()
    for block_index in range(blocks):
        if pos + 8 > len(data):
            raise ValueError("truncated chunkzip block header")
        packed, kind = struct.unpack_from(">II", data, pos)
        end = pos + 8 + packed
        if end > len(data) or kind not in (0, 1):
            raise ValueError("invalid chunkzip block")
        block = data[pos + 8:end]
        if kind == 0:
            raw = block
        else:
            dec = zlib.decompressobj(-15)
            try:
                raw = dec.decompress(block, decoded_size - len(out) + 1)
            except zlib.error as exc:
                raise ValueError("invalid raw-DEFLATE block") from exc
            if not dec.eof or dec.unused_data or dec.unconsumed_tail:
                raise ValueError("invalid or oversized raw-DEFLATE block")
            try:
                raw += dec.flush()
            except zlib.error as exc:
                raise ValueError("invalid raw-DEFLATE block") from exc
        if len(out) + len(raw) > decoded_size or len(out) + len(raw) > _MAX_DECODED:
            raise ValueError("chunkzip output exceeds declared size")
        out.extend(raw)
        pos = ((end + 8 + alignment - 1) // alignment) * alignment - 8
        if pos < end or pos > len(data):
            if (block_index == blocks - 1 and pos - len(data) < alignment and end <= len(data)
                    and not any(data[end:])):
                pos = len(data)
            else:
                raise ValueError("invalid chunkzip block alignment")
    if pos != len(data) or len(out) != decoded_size:
        raise ValueError("chunkzip size mismatch")
    return bytes(out)


def _eb_entries(f, base: int, length: int, file_size: int):
    h = _read_at(f, base, 48, file_size)
    if h[:4] != b"EB\0\3":
        raise ValueError("unsupported EA BIG archive")
    count, _flags, shift, extra, start, span, name_len, dir_len, dirs, archive_len = struct.unpack_from(">IHBBIIBBHQ", h, 4)
    if archive_len != length or count > _MAX_ENTRIES or shift > 16 or name_len < 2 or dir_len < 1:
        raise ValueError("invalid EA BIG header")
    table_size = count * name_len
    dir_size = dirs * dir_len
    if dirs > _MAX_ENTRIES or start < 48 + count * 16 or span < table_size + dir_size or start + span > length:
        raise ValueError("invalid EA BIG directory bounds")
    metadata_size = start + span - 48
    if metadata_size > _MAX_METADATA:
        raise ValueError("EA BIG directory metadata too large")
    meta = _read_at(f, base + 48, metadata_size, file_size)
    names_start = start - 48
    names = meta[names_start:names_start + table_size]
    directory = meta[names_start + ((table_size + 15) & ~15):]
    if len(directory) < dir_size:
        raise ValueError("truncated EA BIG directory")
    folders = []
    for i in range(dirs):
        try:
            folders.append(directory[i * dir_len:(i + 1) * dir_len].split(b"\0", 1)[0].decode("ascii", "strict"))
        except UnicodeDecodeError as exc:
            raise ValueError("invalid EA BIG folder name") from exc
    for i in range(count):
        pos, packed, raw, _ = struct.unpack_from(">IIII", meta, i * 16)
        row = names[i * name_len:(i + 1) * name_len]
        folder = int.from_bytes(row[:2], "big")
        if folder >= len(folders):
            raise ValueError("EA BIG folder index out of bounds")
        pos <<= shift
        stored = packed or raw
        if stored > _MAX_ENTRY or raw > _MAX_DECODED or pos < start + span or pos + stored > length:
            raise ValueError("EA BIG entry outside archive bounds")
        try:
            filename = row[2:].split(b"\0", 1)[0].decode("ascii", "strict")
        except UnicodeDecodeError as exc:
            raise ValueError("invalid EA BIG file name") from exc
        name = (folders[folder].rstrip("/\\") + "/" + filename).lstrip("/")
        yield name, base + pos, stored, raw


def _iso_file(f, file_size: int, components=("PS3_GAME", "USRDIR", "databigs", "ps3", "be_gp.big")) -> tuple[int, int]:
    if file_size > _MAX_ISO or file_size < 18 * 2048:
        raise ValueError("unsupported ISO size")
    root = None
    for sector in range(16, 48):
        d = _read_at(f, sector * 2048, 2048, file_size)
        if d[1:6] != b"CD001" or d[6] != 1:
            continue
        if d[0] == 255:
            break
        if d[0] == 2 and d[88:91] in (b"%/@", b"%/C", b"%/E"):
            root = d[156:]
            break
    if root is None:
        raise ValueError("ISO has no supported Joliet descriptor")

    def rec(b):
        if len(b) < 34 or b[0] < 34 or b[0] > len(b):
            raise ValueError("invalid ISO directory record")
        return int.from_bytes(b[2:6], "little") * 2048, int.from_bytes(b[10:14], "little"), b[25]

    def directory(extent, size):
        if size > 8 * 1024**2:
            raise ValueError("ISO directory too large")
        data = _read_at(f, extent, size, file_size)
        entries = []
        i = 0
        while i < len(data):
            n = data[i]
            if not n:
                i += 2048 - (i % 2048)
                continue
            if i + n > len(data):
                raise ValueError("truncated ISO directory record")
            b = data[i:i + n]
            i += n
            if len(b) < 34 or 33 + b[32] > len(b) or b[25] & 0x80:
                raise ValueError("short ISO directory record")
            ident = b[33:33 + b[32]]
            if ident in (b"\0", b"\1"):
                continue
            try:
                name = ident.decode("utf-16-be").split(";", 1)[0]
            except UnicodeDecodeError as exc:
                raise ValueError("invalid Joliet name") from exc
            entries.append((name.casefold(), *rec(b)))
            if len(entries) > _MAX_ENTRIES:
                raise ValueError("too many ISO entries")
        return entries

    off, size, flags = rec(root)
    if not flags & 2:
        raise ValueError("invalid ISO root directory")
    for i, component in enumerate(components):
        matches = [e for e in directory(off, size) if e[0] == component.casefold()]
        if len(matches) != 1:
            raise ValueError("missing or ambiguous PS3 game-data path")
        _name, off, size, flags = matches[0]
        if i + 1 < len(components) and not flags & 2:
            raise ValueError("non-directory in PS3 game-data path")
        if i + 1 == len(components) and flags & 2:
            raise ValueError("game-data BIG path is a directory")
    return off, size


def banks(path: pathlib.Path) -> Iterator[tuple[str, bytes]]:
    """Yield decoded ANTSTM banks from a raw CBA, EA EB3 BIG, or PS3 ISO.

    The ISO path is resolved through Joliet directory records only; no files are
    extracted, written, mounted, or scanned outside that directory chain.
    """
    path = pathlib.Path(path)
    suffix = path.suffix.casefold()
    size = path.stat().st_size
    with path.open("rb") as f:
        if suffix == ".cba":
            if size > _MAX_ENTRY:
                raise ValueError("CBA source too large")
            data = _chunkzip(_read_at(f, 0, size, size))
            if not data.startswith(b"ANTSTM3b"):
                raise ValueError("CBA is not an ANT stream")
            yield path.name, data
            return
        if suffix == ".iso":
            base, length = _iso_file(f, size)
            if base + length > size:
                raise ValueError("BIG archive outside ISO")
        elif suffix == ".big":
            base, length = 0, size
        else:
            raise ValueError("expected .iso, .big, or .cba")

        found = False
        for name, off, n, _ in _eb_entries(f, base, length, size):
            filename = pathlib.PurePosixPath(name.replace('\\', "/"))
            if filename.suffix.casefold() != ".cba":
                continue
            found = True
            data = _chunkzip(_read_at(f, off, n, size))
            if not data.startswith(b"ANTSTM3b"):
                raise ValueError("CBA entry is not an ANT stream")
            yield filename.name, data
        if not found:
            raise ValueError("EA BIG archive contains no CBA banks")
