# /// script
# requires-python = ">=3.12"
# dependencies = [
#     "numpy==2.6.0", "pillow==13.0.0", "scipy==1.18.1",
#     "xatlas==0.0.11", "embreex==4.4.0.post1",
# ]
# ///
"""Offline part-local UV unwrap and cosine-weighted, finite-radius ambient occlusion."""
from pathlib import Path
import argparse
import hashlib
import json
import subprocess
import sys
import tempfile
import zlib

import numpy as np
from PIL import Image
from scipy.ndimage import distance_transform_edt
from embreex.mesh_construction import TriangleMesh
from embreex.rtcore_scene import EmbreeScene
import xatlas

HERE = Path(__file__).resolve().parent
GAME = HERE.parents[1]
DEST = GAME / 'textures' / 'occlusion'
SAMPLES = 48


def charts(vertices, faces, size):
    # The shell stores three independent corners per face. Weld only for charting.
    points, lookup = np.unique(vertices, axis=0, return_inverse=True)
    triangles = lookup.ravel()[faces].astype(np.uint32)
    atlas = xatlas.Atlas()
    atlas.add_mesh(points, triangles)
    pack = xatlas.PackOptions()
    pack.resolution, pack.padding = size, 3
    atlas.generate(pack_options=pack)
    source, indices, uv = atlas[0]
    if atlas.atlas_count != 1 or not np.array_equal(source[indices], triangles):
        raise ValueError('unwrap reordered shell triangles')
    # Preserve the original material groups, triangle winding and channel-zero seams.
    result = np.empty((len(vertices), 2), dtype='<u2')
    result[faces] = np.rint(uv[indices] * 65535).astype('<u2')
    return result


def raster(uv, size):
    # Sample texel centres at twice the output resolution. Vectorize over each batch of faces.
    for start in range(0, len(uv), 128):
        tri = uv[start:start+128] * size
        lo = np.floor(tri.min(axis=1)).astype(int)
        dims = np.ceil(tri.max(axis=1)).astype(int) - lo
        area = dims.prod(axis=1)
        f = np.repeat(np.arange(len(tri)), area)
        k = np.arange(len(f)) - np.repeat(area.cumsum() - area, area)
        x, y = lo[f, 0] + k % dims[f, 0], lo[f, 1] + k // dims[f, 0]
        a, b, c = tri.transpose(1, 0, 2)
        u, v = b - a, c - a
        det = u[:, 0]*v[:, 1] - u[:, 1]*v[:, 0]
        dx, dy = x+.5-a[f, 0], y+.5-a[f, 1]
        with np.errstate(divide='ignore', invalid='ignore'):
            s = (dx*v[f, 1] - dy*v[f, 0]) / det[f]
            t = (dy*u[f, 0] - dx*u[f, 1]) / det[f]
        inside = (s >= 0) & (t >= 0) & (s+t <= 1)
        yield y[inside], x[inside], start+f[inside], s[inside], t[inside]


def illuminate(triangles, uv, size):
    scene = EmbreeScene()
    mesh = TriangleMesh(scene, triangles)
    a, b, c = triangles.transpose(1, 0, 2)
    u, v = b-a, c-a
    normal = np.cross(u, v)
    normal /= np.linalg.norm(normal, axis=1, keepdims=True)
    n = 2*size
    face = np.full((n, n), -1, dtype=int)
    position = np.empty((n, n, 3), dtype=np.float32)
    for y, x, f, s, t in raster(uv, n):
        face[y, x] = f
        position[y, x] = a[f] + s[:, None]*u[f] + t[:, None]*v[f]
    valid = face >= 0
    z = normal[face[valid]]
    origin = position[valid] + .001*z
    # A stable basis in world space keeps adjacent triangles from changing sampling pattern.
    axis = np.zeros_like(z)
    axis[np.arange(len(z)), np.argmin(np.abs(z), axis=1)] = 1
    x = np.cross(z, axis)
    x /= np.linalg.norm(x, axis=1, keepdims=True)
    y = np.cross(z, x)
    blocked = np.zeros(len(z), np.float32)
    for j in range(SAMPLES):
        angle = j * np.pi * (3 - np.sqrt(5))
        r = np.sqrt((j+.5)/SAMPLES)
        direction = x*float(np.cos(angle)*r) + y*float(np.sin(angle)*r) + z*float(np.sqrt(1-r*r))
        distance = scene.run(origin, direction, query='DISTANCE')
        blocked += 1 - np.minimum(distance, .55)/.55
    # Unoccluded texels are white. Fill the nearest island's edge into empty mip gutters.
    values = np.zeros_like(face, dtype=np.float32)
    values[valid] = 1 - .78*blocked/SAMPLES
    def box_sum(array):
        return array.reshape(size, 2, size, 2).sum(axis=(1, 3))
    weight = box_sum(valid)
    ao = box_sum(values)/np.maximum(weight, 1)
    nearest = distance_transform_edt(weight == 0, return_distances=False, return_indices=True)
    return np.rint(255*ao[tuple(nearest)]).astype(np.uint8)


def bake(src, dest, check):
    dest.mkdir(parents=True, exist_ok=True)
    hashes = {}
    files = set()
    for path in sorted(src.glob('*.xyz')):
        key = path.stem
        vertices = np.fromfile(path, '<f4').reshape(-1, 4)[:, :3].copy()
        faces = np.fromfile(path.with_suffix('.idx'), '<u4').reshape(-1, 3)
        if not np.array_equal(np.sort(faces.ravel()), np.arange(len(vertices))):
            raise ValueError(f'{key}: expected one vertex per triangle corner')
        if check:
            # Mirrored, separately capped panels can leave two faces on the same seam.
            _, points = np.unique(vertices, axis=0, return_inverse=True)
            triangles = np.sort(points.ravel()[faces], axis=1)
            if len(np.unique(triangles, axis=0)) != len(faces):
                raise ValueError(f'{key}: duplicate triangle on shell')
            a, b, c = vertices[faces].transpose(1, 0, 2)
            areas = np.linalg.norm(np.cross(b-a, c-a), axis=1)
            if not np.isfinite(areas).all() or np.any(areas <= 1e-6):
                raise ValueError(f'{key}: invalid triangle normal')
        # Ignore submillimetre variation from compiler math when checking native geometry.
        shape = hashlib.sha256(np.rint(vertices*1000).astype('<i2').tobytes()+faces.tobytes())
        size = 256 if len(faces) > 2000 else 128
        coords, image = dest / (key+'.uv'), dest / (key+'.png')
        files.update((coords.name, image.name))
        if not check:
            packed = charts(vertices, faces, size)
            pixels = illuminate(vertices[faces], packed[faces]/65535, size)
            # Foundation's Zlib algorithm consumes raw DEFLATE without a zlib wrapper.
            stream = zlib.compressobj(level=9, wbits=-15)
            coords.write_bytes(stream.compress(packed.tobytes()) + stream.flush())
            Image.fromarray(pixels).save(image, optimize=True)
        with Image.open(image) as page:
            if page.size != (size, size) or page.mode != 'L' or page.getextrema()[0] == page.getextrema()[1]:
                raise ValueError(f'{key}: invalid occlusion map')
        raw = zlib.decompress(coords.read_bytes(), wbits=-15)
        if len(raw) != len(vertices)*4:
            raise ValueError(f'{key}: invalid secondary UV count')
        uv = np.frombuffer(raw, '<u2').reshape(-1, 2).astype(np.int64)[faces]
        a, b = uv[:, 1]-uv[:, 0], uv[:, 2]-uv[:, 0]
        if np.any(a[:, 0]*b[:, 1] == b[:, 0]*a[:, 1]):
            raise ValueError(f'{key}: degenerate UV triangle')
        shape.update(raw)
        shape.update(image.read_bytes())
        hashes[key] = shape.hexdigest()
    if not files or files != {p.name for p in dest.iterdir() if not p.name.startswith('.')}:
        raise ValueError('occlusion assets do not match exported shells')
    manifest = HERE / 'shells.json'
    if check:
        if hashes != json.loads(manifest.read_text()):
            raise ValueError('geometry, UVs or occlusion maps changed, regenerate the bake')
    else:
        manifest.write_text(json.dumps(hashes, indent=2)+'\n')
    print(f'{len(hashes)} shells, {sum((dest/f).stat().st_size for f in files)} bytes')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as work:
        subprocess.run(['zsh', str(HERE / 'export.sh'), work], check=True)
        root = Path(work)
        bake(root, DEST, args.check)
        if args.check:
            # Give the native checker the same relative texture paths as either app bundle.
            subprocess.run([sys.executable, '-B', str(GAME.parents[1] / 'tools/art/texture_sets.py'),
                            'stage', work, 'Arcline'], check=True)
            folder = root / 'games/arcline'
            folder.mkdir(parents=True)
            (folder / 'textures').symlink_to(GAME / 'textures', target_is_directory=True)
            subprocess.run([str(root / 'export'), '--check'], check=True)
