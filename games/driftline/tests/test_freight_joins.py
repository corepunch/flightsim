"""Check the material actually drawn on each side of the freight joins."""
from pathlib import Path
import struct
import numpy as np


def drawn_faces(path):
    data = path.read_bytes()

    def lump(index):
        start, length = struct.unpack_from('<ii', data, 8 + 8 * index)
        return memoryview(data)[start:start+length]

    names = [name.split(b'\0')[0].decode() for name, _, _ in struct.iter_unpack('<64sii', lump(1))]
    vertices = np.frombuffer(lump(10), '<f4').reshape(-1, 11)[:, [0, 2, 1]].astype(float)
    vertices /= [32, 32, -32]
    indices = np.frombuffer(lump(11), '<i4')
    for face in np.frombuffer(lump(13), '<i4').reshape(-1, 26):
        if face[2] != 1:  # planar surfaces of the actual structural/detail brushes
            continue
        triangles = vertices[face[3] + indices[face[5]:face[5]+face[6]].reshape(-1, 3)]
        if len(triangles) and triangles[:, :, 0].max() < -6 and triangles[:, :, 2].max() > 50:
            yield names[face[0]], triangles


def owners(faces, axis, plane, points):
    """Project coplanar triangles and collect all owners, including hidden overlaps."""
    result = [set() for _ in points]
    # The world cooker snaps metres to an exact 1/256 m grid.
    plane = round(plane * 256) / 256
    for name, triangles in faces:
        if np.max(np.abs(triangles[:, :, axis] - plane)) > .001:
            continue
        for a, b, c in np.delete(triangles, axis, 2):
            basis = np.stack([b-a, c-a], axis=1)
            if abs(np.linalg.det(basis)) < 1e-10:
                continue
            uv = (points-a) @ np.linalg.inv(basis).T
            for i in np.flatnonzero((uv.min(axis=1) >= -1e-6) & (uv.sum(axis=1) <= 1.000001)):
                result[i].add(name)
    return result


def check(path):
    faces = list(drawn_faces(path))
    zinc = 'textures/industrial/zinc'
    trim = 'textures/andromeda-trim/edge'
    pad = 'textures/andromeda-floor/work-pad'
    failures = []
    count = 0

    def probe(axis, plane, samples):
        nonlocal count
        points = np.array([p for p, _ in samples])
        for (point, expected), actual in zip(samples, owners(faces, axis, plane, points)):
            count += 1
            if actual != {expected}:
                failures.append((axis, plane, point, expected, sorted(actual)))

    for level in (.18, 1.49, 2.77):
        probe(1, level-.12, [((x, z), role)
              for x in (-26.18, -25.42, -24.44, -23.44, -22.52, -21.85)
              for z, role in ((52.37, zinc), (52.43, trim), (52.49, trim))])
    probe(2, 52.30, [((x+dx, y), role)
          for x in (-19.95, -16.3, -12.7, -8.25)
          for dx in (-.18, .04, .18)
          for y, role in ((.02, pad), (.045, pad), (.08, zinc))])
    assert not failures, (len(failures), failures[:5])
    print(f'PASS: {count} compiled freight samples have one intended surface material')


if __name__ == '__main__':
    check(Path(__file__).resolve().parents[1]/'maps/drift.bsp')
