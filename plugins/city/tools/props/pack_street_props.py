"""Cook the full Scener kit into shared materials and per-model meshes."""
import argparse
from pathlib import Path
import struct
from tempfile import TemporaryDirectory
from prop_geometry import FURNITURE, LAMPS, STREET, build
from prop_bake import MATERIALS, bake, compile_baker

GAME = Path(__file__).resolve().parents[4] / "games/harbor-district"
# Preserve the complete shared kit for art checks, ship only the survey fixtures.
MODELS = {'bench','bin','hydrant','meter','news','stop','phone',*LAMPS,
          'lounger','loungerRaised','picnicTable','lifeRing','crate','pierBench','pierBin'}
FINISHES = {'wood1','fabric','wood2','iron','steel','black','brass','post','cream','enamel','gold','red','blue','signs'}


def destination(name):
    folder = 'data' if Path(name).stem in MODELS | FINISHES else 'art'
    return GAME / folder / 'street-props' / name


def cook(vertices,indices):
    assert indices and len(vertices)<=65536
    # Group triangles by material once. Both levels keep one shared vertex buffer each.
    groups = [[] for _ in MATERIALS]
    for tri in zip(*[iter(indices)]*3):
        slots = {int(vertices[i][0][8]) for i in tri}
        slot, = slots
        groups[slot].extend(tri)
    parts = [(i,g) for i,g in enumerate(groups) if g]
    block = (struct.pack('<II',len(vertices),len(parts)) +
             b''.join(struct.pack('<II',slot,len(g)) for slot,g in parts) +
             b''.join(struct.pack('<8f',*v[:8]) for v,_ in vertices) +
             b''.join(struct.pack(f'<{len(g)}H',*g) for _,g in parts) +
             bytes(ao for _,ao in vertices))
    return block + bytes(-len(block)%4)


def generate(tool,scener,work,out):
    kit = {kind:[build(scener,work,kind,far) for far in ([False] if kind=='stop' else [False,True])]
           for kind in FURNITURE+STREET}
    for kind,meshes in bake(tool,kit,out).items():
        counts = [len(indices)//3 for _,indices in meshes]
        if len(counts)>1 and counts[1]>=counts[0]:
            raise ValueError(f'{kind}: distant mesh is not cheaper')
        print(kind,counts[0],counts[-1],flush=True)
        (out/f'{kind}.hprop').write_bytes(b'HPR5'+b''.join(cook(*mesh) for mesh in meshes))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scener',default='scener')
    args = parser.parse_args()
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        generate(compile_baker(work),args.scener,work,work)
        # Repacking can move every chart, even when only one prefab changed.
        for name in [m+'.jpg' for m in MATERIALS]+[kind+'.hprop' for kind in FURNITURE+STREET]:
            path = destination(name)
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes((work/name).read_bytes())


if __name__ == '__main__':
    main()
