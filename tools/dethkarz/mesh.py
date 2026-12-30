"""Small readers for Dethkarz DK23 mesh and DK11 wheel files."""

from math import isfinite
from struct import iter_unpack, unpack_from


def _need(data, offset, size, what):
    if offset < 0 or size < 0 or offset + size > len(data):
        raise ValueError(f"truncated {what}")


def decode(data: bytes):
    """Return vertices, faces and material tuples in exporter-compatible form."""
    if not isinstance(data, bytes):
        raise ValueError("mesh data must be bytes")
    if data[:12] == b"RDEH5000DK23":
        _need(data, 0, 196, "DK23 header")
        if data[80:88] != b"PMOC2000" or data[188:196] != b"RDHV1000":
            raise ValueError("unsupported DK23 header")
        nf, _, nv, _, _, nm = unpack_from("<6I", data, 128)
        vo = 196
        fo = vo + 32 * nv + 8
        mo = fo + 20 * nf + 8
        _need(data, vo, 32 * nv, "DK23 vertices")
        _need(data, fo - 8, 8, "DK23 face marker")
        _need(data, fo, 20 * nf, "DK23 faces")
        _need(data, mo - 8, 8, "DK23 material marker")
        _need(data, mo, 100 * nm + 8, "DK23 materials")
        if data[fo - 8:fo] != b"RDHT1000" or data[mo - 8:mo] != b"RDHM1000" or data[mo + 100 * nm:mo + 100 * nm + 8] != b"REIH1000":
            raise ValueError("unsupported DK23 component layout")
    elif data[:4] == b"DK11":
        _need(data, 0, 104, "DK11 header")
        nv, nf, nm = unpack_from("<3I", data, 8)
        vo, fo = 104, 104 + 32 * nv
        mo = fo + 20 * nf
        if mo + 100 * nm != len(data):
            raise ValueError("invalid DK11 size")
    else:
        raise ValueError("unsupported mesh signature")

    vertices = list(iter_unpack("<8f", data[vo:vo + 32 * nv]))
    faces = list(iter_unpack("<3H2x3f", data[fo:fo + 20 * nf]))
    for v in vertices:
        if not all(map(isfinite, v)):
            raise ValueError("non-finite vertex")
    for f in faces:
        if any(i >= nv for i in f[:3]) or not all(map(isfinite, f[3:])):
            raise ValueError("invalid face")
    mats = []
    for i in range(nm):
        q = mo + 100 * i
        start, end, *rgb = unpack_from("<II3f", data, q)
        if start > end or end >= nf or not all(map(isfinite, rgb)):
            raise ValueError("invalid material range")
        name = data[q + 48:q + 64].split(b"\0")[0].decode("cp1252")
        transparency, level = unpack_from("<2f", data, q + 72)
        if not isfinite(transparency) or not isfinite(level):
            raise ValueError("non-finite material value")
        mats.append((start, end, name, tuple(rgb), transparency, level, data[q + 80], data[q + 81]))
    return vertices, faces, mats


def matrix(data: bytes):
    """Read an optional DK23 transform; identity transforms return None."""
    if data[:4] == b"DK11":
        _need(data, 40, 64, "DK11 matrix")
        if unpack_from("<16f", data, 40) != (1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1):
            raise ValueError("unsupported DK11 transform")
        return None
    marker = data.find(b"TRAP2000")
    if marker < 0:
        raise ValueError("missing DK23 transform")
    _need(data, marker + 52, 64, "DK23 transform")
    values = unpack_from("<16f", data, marker + 52)
    if not all(map(isfinite, values)):
        raise ValueError("non-finite transform")
    if values == (1, 0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 1):
        return None
    return values
