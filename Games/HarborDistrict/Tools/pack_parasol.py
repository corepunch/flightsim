"""Cook Scener's beach shade with the coast's shared photographic materials."""
import argparse
from math import hypot, isclose
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from prop_geometry import PREFABS, cross, dot, objects, sub
from prop_bake import DENSITY, Level, compile_visibility
from pack_street_props import cook

OUT = Path(__file__).resolve().parents[1]/'Data/Coast/parasol.hprop'


def surface(name, faces):
    # A planar cut keeps the checks continuous through the crown. The hem
    # wraps six full lengths of canvas and closes on the same pattern.
    def vertex(corner):
        p,n,(u,v) = corner
        x,y,z = p
        if name == 'roof':
            if v == 0:
                n = (0,1,0)
            uv = (x*DENSITY/256,z*DENSITY/256)
        elif name == 'hem':
            uv = (6*u,v*.14*DENSITY/256)
        else:
            # The steel material takes metres and applies its own scale.
            uv = (u*.22,y)
        return (*p,*n,*uv)

    for face in faces:
        tri = tuple(map(vertex,face))
        a,b,c = tri
        # The polar grid has one collapsed triangle per panel at its apex.
        if name == 'roof' and len({p[:3] for p in tri}) < 3:
            continue
        normal = cross(sub(b,a),sub(c,a))
        # Scener exports both sides of the cloth. SceneKit renders the
        # reverse through the same two-sided material and shadow caster.
        if name == 'roof' and normal[1] < 0:
            continue
        if name == 'hem' and dot(normal,(a[0],0,a[2])) < 0:
            continue
        if any(dot(normal,p[3:6]) <= 0 or not isclose(hypot(*p[3:6]),1,abs_tol=.0001) for p in tri):
            raise ValueError(f'Invalid {name} face or normal')
        yield tri


def export(scener, tool, work, far):
    name = 'parasol-far' if far else 'parasol'
    source = PREFABS/'coast'/(name+'.blk')
    obj = work/(name+'.obj')
    subprocess.run([scener,'--check',source,'--strict'],check=True)
    subprocess.run([scener,'--export',obj,source],check=True)
    model = Level(name)
    parts = {part:list(surface(part,faces)) for part,_,faces in objects(obj)}
    if set(parts) != {'mast','roof','hem'}:
        raise ValueError(f'Unexpected parasol parts in {source}')
    rim = {p[:3] for tri in parts['roof'] for p in tri if hypot(p[0],p[2]) > 1.65}
    hem = {p[:3] for tri in parts['hem'] for p in tri if p[1] >= 2.0}
    if not rim or rim != hem:
        raise ValueError(f'{name} has a detached hem')
    for part,triangles in parts.items():
        model.occluders(triangles)
        for face in triangles:
            model.add_face(int(part != 'mast'),face)
    vertices,indices = model.baked(tool,far)
    if len(indices)//3 != (32 if far else 72):
        raise ValueError(f'{name} has {len(indices)//3} triangles')
    if min(value for _,value in vertices) >= 128 or max(value for _,value in vertices) < 235:
        raise ValueError(f'{name} lost the shade under the canopy')
    return cook(vertices,indices)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scener',default='scener')
    parser.add_argument('--check',action='store_true')
    args = parser.parse_args()
    with TemporaryDirectory() as work:
        tool = compile_visibility(work)
        data = b'HPR5'+b''.join(export(args.scener,tool,Path(work),far) for far in (False,True))
    if args.check:
        if OUT.read_bytes() != data:
            raise ValueError(f'Stale mesh {OUT}')
    else:
        OUT.write_bytes(data)


if __name__ == '__main__':
    main()
