"""Strictly validate and bake the near/far Scener pier bollard."""
import argparse
from math import isclose, sqrt
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from pack_street_props import cook
from prop_bake import MATERIALS, Level, compile_visibility
from prop_geometry import PREFABS, cross, dot, objects, sub

OUT = Path(__file__).resolve().parents[1] / 'Data/Waterfront/pierLight.hprop'
SLOT = {'steel_base': MATERIALS.index('steel'), 'steel_stem': MATERIALS.index('steel'),
        'steel_pedestal': MATERIALS.index('steel'), 'black_lantern': MATERIALS.index('black'),
        'black_cap': MATERIALS.index('black'),
        'cream_lens': MATERIALS.index('cream')}
DENSITY = 160
TILE_SIZE = {'steel': 128, 'black': 64, 'cream': 64}


def vertex(corner, material):
    p, normal, _ = corner
    x, y, z = p
    nx, ny, nz = normal
    if not isclose(sqrt(dot(normal, normal)), 1.0, abs_tol=0.0001):
        raise ValueError(f'Non-unit Scener normal: {normal}')
    # Project each hard face in its own plane. Shared finishes repeat at their
    # established 160 texels per metre scale, including the small finish tiles.
    scale = DENSITY / TILE_SIZE[material]
    if abs(ny) > .9:
        uv = (x*scale, z*scale)
    elif abs(nx) > .9:
        uv = (z*scale, y*scale)
    else:
        uv = (x*scale, y*scale)
    return (*p, *normal, *uv)


def bake(scener, tool, work, far):
    name = 'pierLight-far' if far else 'pierLight'
    source = PREFABS / 'coast' / (name + '.blk')
    obj = work / (name + '.obj')
    subprocess.run([scener, '--check', source, '--strict'], check=True)
    subprocess.run([scener, '--export', obj, source], check=True)
    model = Level(name)
    seen = set()
    triangles_by_part = {}
    for part, _, faces in objects(obj):
        if part not in SLOT:
            raise ValueError(f'Unexpected Scener part {part} in {source}')
        seen.add(part)
        slot = SLOT[part]
        material = MATERIALS[slot]
        triangles = [tuple(vertex(corner, material) for corner in face) for face in faces]
        for face in triangles:
            a, b, c = face
            geometric = cross(sub(b, a), sub(c, a))
            if dot(geometric, geometric) < 1e-10:
                raise ValueError(f'Degenerate triangle in {part}')
            if dot(geometric, a[3:6]) <= 0:
                raise ValueError(f'Face winding disagrees with exported normal in {part}')
            model.add_face(slot, face)
        model.occluders(triangles)
        triangles_by_part[part] = triangles
    expected = (set(SLOT) - {'steel_base', 'steel_stem', 'black_lantern'}
                if far else set(SLOT) - {'steel_pedestal'})
    if seen != expected:
        raise ValueError(f'{name} parts are {sorted(seen)}, expected {sorted(expected)}')

    positions = [p[:3] for triangles in triangles_by_part.values()
                 for face in triangles for p in face]
    bounds = tuple((min(p[i] for p in positions), max(p[i] for p in positions)) for i in range(3))
    if bounds != ((-.11, .11), (0.0, .62), (-.11, .11)):
        raise ValueError(f'{name} bounds changed: {bounds}')

    vertices, indices = model.baked(tool, far)
    tris = len(indices) // 3
    expected_tris = 26 if far else 56
    if tris != expected_tris:
        raise ValueError(f'{name} has {tris} triangles; expected {expected_tris}')
    ao = [value for _, value in vertices]
    if not ao or min(ao) >= 255 or max(ao) < 220:
        raise ValueError(f'{name} AO bake is missing contrast or lit vertices')
    print(f'{name}: {tris} triangles, {len(vertices)} vertices, AO {min(ao)}..{max(ao)}')
    return cook(vertices, indices), bounds, tris


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scener', default='scener')
    parser.add_argument('--check', action='store_true', help='fail if the cooked resource is stale')
    args = parser.parse_args()
    with TemporaryDirectory(prefix='pier-light-') as tmp:
        work = Path(tmp)
        tool = compile_visibility(work)
        near, near_bounds, near_tris = bake(args.scener, tool, work, False)
        far, far_bounds, far_tris = bake(args.scener, tool, work, True)
        if near_bounds != far_bounds or far_tris >= near_tris:
            raise ValueError('Far bollard must preserve its silhouette and reduce triangles')
        data = b'HPR5' + near + far
    if args.check:
        if OUT.read_bytes() != data:
            raise ValueError(f'Stale cooked model: {OUT}')
    else:
        OUT.parent.mkdir(parents=True, exist_ok=True)
        OUT.write_bytes(data)


if __name__ == '__main__':
    main()
