"""Cook the full Scener kit into shared materials and per-model meshes."""
import argparse
import json
from pathlib import Path
import struct
import subprocess
from tempfile import TemporaryDirectory
from prop_geometry import FURNITURE, LAMPS, STREET, PREFABS, build
from prop_bake import MATERIALS, Level, bake, charts, check_visibility, compile_baker, surface

GAME = Path(__file__).resolve().parents[4] / "games/harbor-district"
# Additive survey props use the existing Scener and AO pipeline but only
# reuse already-shipped tiled materials. They never repack the print atlas.
def decoration_models(pipeline=None):
    manifest = json.loads((GAME/'data/street-props/decorations.json').read_text())
    rows = manifest.get('models')
    if manifest.get('version')!=1 or not isinstance(rows,list):
        raise ValueError('Invalid decoration manifest')
    names,seen = [],set()
    for i,row in enumerate(rows):
        name=row.get('name') if isinstance(row,dict) else None
        if not isinstance(row,dict) or type(row.get('id')) is not int or row['id']!=i or not isinstance(name,str) or not name.isidentifier() or name in seen:
            raise ValueError(f'Invalid decoration model {row}')
        seen.add(name)
        source=row.get('pipeline','scener')
        if source not in ('scener','industrial'):raise ValueError(f'Unsupported decoration source: {row}')
        if pipeline is None or source==pipeline:names.append(name)
    return tuple(names)


DECORATIONS = decoration_models("scener")
FOCUSED = tuple(name for name in DECORATIONS if name not in FURNITURE+STREET)

# Preserve the complete shared kit for art checks, ship only the survey fixtures.
MODELS = {'bench','bin','hydrant','meter','news','stop','phone',*LAMPS,
          'lounger','loungerRaised','picnicTable','lifeRing','crate','pierBench','pierBin',*DECORATIONS}
FINISHES = {'wood1','fabric','wood2','coating','iron','steel','black','brass','post','cream','enamel','gold','red','blue','signs',
            'enamelSlats','walnutSlats'}


def destination(name):
    folder = 'data' if Path(name).stem in MODELS | FINISHES or name=='decorations.json' else 'art'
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


def focused(tool,scener,work,kinds):
    """Reuse the original primitive UV charts and ray AO, not a second kit."""
    check_visibility(tool)
    outputs = {}
    for kind in kinds:
        levels,counts = [],[]
        for far in (False,True):
            source = PREFABS/'street'/(kind+('-far' if far else '')+'.blk')
            subprocess.run([scener,'--check',source,'--strict'],check=True)
            vertices,parts,labels = build(scener,work,kind,far)
            if labels:
                raise ValueError(f'{kind}: a new printed atlas requires a full kit bake')
            model = Level(kind)
            used = set()
            for level,part,batch in charts(tool,vertices,parts,int(far)):
                material = surface(part,batch)
                if material not in FINISHES or material in ('books','signs'):
                    raise ValueError(f'{kind} needs unavailable shipped finish {material}')
                used.add(material)
                model.add(part,batch,None,level)
            baked = model.baked(tool,far)
            counts.append(len(baked[1])//3)
            levels.append(cook(*baked))
            xyz = [v[:3] for v,_ in baked[0]]
            bounds = [[round(fn(p[i] for p in xyz),4) for i in range(3)] for fn in (min,max)]
            print(kind,'far' if far else 'near',counts[-1],'triangles',bounds,','.join(sorted(used)),flush=True)
            if not far:
                close = bounds
            elif any(abs(a-b)>.025 for lo,hi in zip(close,bounds) for a,b in zip(lo,hi)):
                raise ValueError(f'{kind}: distant mesh changes the footprint or height')
        if counts[1]>=counts[0]:
            raise ValueError(f'{kind}: distant mesh is not cheaper')
        outputs[kind+'.hprop'] = b'HPR5'+b''.join(levels)
    return outputs


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scener',default='scener')
    parser.add_argument('--focused',nargs='*',metavar='NAME',help='only bake new tiled Scener props; preserve shared images')
    parser.add_argument('--check',action='store_true',help='compare focused meshes; do not write')
    args = parser.parse_args()
    if args.focused is not None and set(args.focused)-set(FOCUSED):
        parser.error('unknown focused prop(s): '+', '.join(sorted(set(args.focused)-set(FOCUSED))))
    if args.check and args.focused is None:
        parser.error('--check requires --focused')
    with TemporaryDirectory() as tmp:
        work = Path(tmp)
        tool = compile_baker(work)
        if args.focused is not None:
            for name,data in focused(tool,args.scener,work,args.focused or FOCUSED).items():
                path=destination(name)
                if args.check:
                    if path.read_bytes()!=data: raise ValueError(f'Stale prop {path}')
                else:
                    path.write_bytes(data)
            return
        generate(tool,args.scener,work,work)
        # Repacking can move every chart, even when only one prefab changed.
        for name in [m+'.jpg' for m in MATERIALS]+[kind+'.hprop' for kind in FURNITURE+STREET]:
            path = destination(name)
            path.parent.mkdir(parents=True,exist_ok=True)
            path.write_bytes((work/name).read_bytes())
        for name,data in focused(tool,args.scener,work,FOCUSED).items():
            destination(name).write_bytes(data)


if __name__ == '__main__':
    main()
