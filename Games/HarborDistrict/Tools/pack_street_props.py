"""Build the district's static props and bake each finish onto its own UV charts."""
import argparse
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from prop_geometry import FITTINGS, Mesh, street_metal
from prop_bake import bake, compile_baker

OUT = Path(__file__).resolve().parents[1] / 'Data/StreetProps'


def build(kind, distant):
    mesh = Mesh(distant)
    if kind in FITTINGS:
        FITTINGS[kind](mesh)
    else:
        street_metal(mesh,kind)
    return mesh.vertices,mesh.faces


def cook(vertices,indices):
    assert indices and len(vertices)<=65536
    return (struct.pack('<II',len(vertices),len(indices)) +
            b''.join(struct.pack('<8f',*v) for v in vertices) +
            struct.pack(f'<{len(indices)}H',*indices))


def main():
    names = [*FITTINGS,'stop','lamp','meter','news']
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--only',nargs='+',choices=names)
    args = parser.parse_args()
    OUT.mkdir(exist_ok=True)
    with TemporaryDirectory() as work:
        tool = compile_baker(work)
        for kind in args.only or names:
            near,far = build(kind,False),build(kind,True)
            n,d = len(near[1])//3,len(far[1])//3
            if kind in FITTINGS:
                assert d<n,kind
            meshes = bake(tool,[near,far] if d<n else [near],kind,OUT)
            print(n,min(n,d),flush=True)
            (OUT/f'{kind}.hprop').write_bytes(b'HPR3'+b''.join(cook(*mesh) for mesh in meshes))


if __name__ == '__main__':
    main()
