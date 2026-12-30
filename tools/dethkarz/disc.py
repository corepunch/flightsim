"""Read the Dethkarz archive as a seekable extent of its PC CD image."""

import os
import struct
import subprocess
import tempfile
import zipfile
from contextlib import contextmanager
from pathlib import Path

SECTOR = 2048
LOADING = ("Data/pleaseWait.bmp", "Data/pleaseWait8.bmp")


class Extent:
    """ZipFile offsets, including end-relative seeks, are relative to the DKZ."""

    def __init__(self, stream, start, size):
        self.stream, self.start, self.size = stream, start, size
        stream.seek(start)

    def tell(self):
        return self.stream.tell() - self.start

    def seekable(self):
        return True

    def seek(self, offset, whence=os.SEEK_SET):
        if whence == os.SEEK_CUR:
            offset += self.tell()
        elif whence == os.SEEK_END:
            offset += self.size
        if not 0 <= offset <= self.size:
            raise OSError("Seek outside ISO member")
        return self.stream.seek(self.start + offset) - self.start

    def read(self, size=-1):
        left = self.size - self.tell()
        return self.stream.read(left if size < 0 else min(size, left))


def member(stream, name):
    """Follow Joliet directory records, falling back to plain ISO 9660."""
    length = stream.seek(0, os.SEEK_END)
    stream.seek(16 * SECTOR)
    descriptor = None
    for _ in range(64):
        block = stream.read(SECTOR)
        if len(block) != SECTOR or block[1:7] != b"CD001\x01" or block[0] == 255:
            break
        if block[0] == 1:
            descriptor = block
        if block[0] == 2 and block[88:91] in (b"%/@", b"%/C", b"%/E"):
            descriptor = block
            break
    if not descriptor:
        raise ValueError("Missing ISO 9660 volume descriptor")
    encoding = "utf-16-be" if descriptor[0] == 2 else "ascii"

    def extent(record, directory):
        sector, size = struct.unpack_from("<I4xI", record, 2)
        start = sector * SECTOR
        if (bool(record[25] & 2) != directory or record[25] & 128 or
                not size or start + size > length):
            raise ValueError(f"Invalid ISO extent for {name}")
        return start, size

    start, size = extent(descriptor[156:190], True)
    parts = name.split("/")
    for index, part in enumerate(parts):
        stream.seek(start)
        found = None
        for offset in range(0, size, SECTOR):
            data = stream.read(min(SECTOR, size - offset))
            pos = 0
            while pos < len(data) and data[pos]:
                n = data[pos]
                record = data[pos:pos+n]
                if n < 34 or len(record) != n or 33 + record[32] > n:
                    raise ValueError("Malformed ISO directory entry")
                raw = record[33:33+record[32]]
                if raw not in (b"\0", b"\1") and raw.decode(encoding).split(";")[0].lower() == part.lower():
                    found = extent(record, index < len(parts) - 1)
                    break
                pos += n
            if found:
                break
        if not found:
            raise ValueError(f"Missing ISO member {name}")
        start, size = found
    return Extent(stream, start, size)


@contextmanager
def open_disc(path):
    with path.open("rb") as stream:
        with zipfile.ZipFile(member(stream, "Data/dethkarz.dkz")) as archive:
            yield archive


def loading_images(path):
    """Only these two loading screens live in InstallShield, outside the DKZ."""
    with tempfile.TemporaryDirectory(prefix="dethkarz-") as temp:
        root = Path(temp)
        cabinet = root / "data1.cab"
        with path.open("rb") as stream, cabinet.open("wb") as target:
            source = member(stream, cabinet.name)
            while chunk := source.read(1024 * 1024):
                target.write(chunk)
        result = subprocess.run(
            ["unshield", "-d", temp, "x", str(cabinet), "pleaseWait*.bmp"],
            capture_output=True, text=True,
        )
        if result.returncode or not all((root / p).is_file() for p in LOADING):
            raise ValueError(f"Could not read loading screens with unshield. {result.stderr.strip()}")
        return {name: (root / name).read_bytes() for name in LOADING}
