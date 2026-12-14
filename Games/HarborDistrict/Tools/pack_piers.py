"""Bake the two Scener piers with the fleet's existing photo finishes."""
import argparse
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from pack_street_props import cook
from prop_bake import Level, compile_visibility
from prop_geometry import PREFABS, objects


OUT = Path(__file__).resolve().parents[1]/'Data/Waterfront'
FINISHES = ('deck','post','cap')


def vertex(corner):
    # Shipyard's tiled materials use metres, matching PanelMesh.box.
    (x,y,z),n,_ = corner
    nx,ny,nz = n
    if abs(ny) > .9:
        # Keep the photo continuous across changes of slope.
        u,v = x,z if ny > 0 else -z
    else:
        u,v = (-nx*z if nx else (-x if nz < 0 else x)),-y
    return (x,y,z,*n,u,v)


def profile(triangles):
    """Keep the exact walking surface, including the diagonal of each span."""
    top = [face for face in triangles if face[0][4] > .9]
    points = {(x,z):y for face in top for x,y,z,*_ in face}
    left,right = sorted({x for x,z in points})
    rows = sorted({z for x,z in points})
    expected = set()
    for a,b in zip(rows,rows[1:]):
        expected.add(frozenset(((left,a),(right,a),(left,b))))
        expected.add(frozenset(((right,a),(left,b),(right,b))))
    if len(top) != len(expected) or {frozenset((v[0],v[2]) for v in f) for f in top} != expected:
        raise ValueError('Deck must be a continuous strip split from right to left')
    return [dict(z=z,left=points[left,z],right=points[right,z]) for z in rows]


def export(scener,tool,work,name,far):
    stem = name+('-far' if far else '')
    source = PREFABS/'coast'/(stem+'.blk')
    obj = work/(stem+'.obj')
    subprocess.run([scener,'--check',source,'--strict'],check=True)
    subprocess.run([scener,'--export',obj,source],check=True)
    model = Level(stem)
    deck = []
    piles = set()
    for part,_,faces in objects(obj):
        triangles = [tuple(map(vertex,face)) for face in faces]
        model.occluders(triangles)
        if part == 'deck':
            deck.extend(triangles)
        if part == 'post':
            piles.update((p[0],p[2]) for f in triangles for p in f)
        for face in triangles:
            ny = face[0][4]
            # At distance the painted end of the post replaces the cap.
            if part in ('post','cap') and ny < 0:
                continue
            if part == 'post' and ny > 0 and not far:
                continue
            finish = 'cap' if part == 'post' and ny > 0 else part
            model.add_face(FINISHES.index(finish),face)
    vertices,indices = model.baked(tool,far)
    print(stem,len(indices)//3,'triangles')
    return cook(vertices,indices),piles,deck


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--scener',default='scener')
    parser.add_argument('--check',action='store_true')
    args = parser.parse_args()
    outputs = {}
    profiles = {}
    with TemporaryDirectory() as work:
        tool = compile_visibility(work)
        for name in ('launchPier','linerPier'):
            near,piles,deck = export(args.scener,tool,Path(work),name,False)
            far,distant_piles,_ = export(args.scener,tool,Path(work),name,True)
            if not piles or piles != distant_piles:
                raise ValueError(f'{name} piles move between detail levels')
            profiles[name] = profile(deck)
            outputs[name+'.hprop'] = b'HPR5'+near+far
    outputs['decks.json'] = (json.dumps(profiles,indent=2)+'\n').encode()
    for filename,data in outputs.items():
        target = OUT/filename
        if args.check:
            if target.read_bytes() != data:
                raise ValueError(f'Stale pier data {target}')
        else:
            target.write_bytes(data)


if __name__ == '__main__':
    main()
