"""Actual lightmap floor probes and collision match for the new static Q3 models.

No image/exposure inference: directly interpolate RGB lightmap luxels at the exact
metre-space floor under the two authored Helix exam beds, the adjacent walkway,
and Freeport's individually placed dining furniture. Existing hulls are unchanged.
"""
import argparse,json,struct
from pathlib import Path
import numpy as np
from check_ship_lighting import FloorProbe
from check_compiled_stations import Bsp
GAME=Path(__file__).resolve().parents[1]
def lum(h):return float(np.dot(h.rgb,[.2126,.7152,.0722]))
def floor(path,points):
    p=FloorProbe(path);return np.array([lum(p.floor(q))for q in points])
def shadow_clinic(new,old):
    inside=[(x,0,z+dz)for x in (-24.85,-24.60,-24.35,-24.10,-23.85,-23.60)
            for z in (15.25,22)for dz in (-.18,0,.18)]
    open=[(x,0,z+dz)for x in (-24.6,-23.7,-22.2)for z in (15.25,22) for dz in (-1.05,1.05)]
    A=floor(old,inside);B=floor(new,inside);AO=floor(old,open);BO=floor(new,open)
    report=dict(insideSamples=len(A),oldUnderP50=float(np.median(A)),newUnderP50=float(np.median(B)),
                oldAdjacentP50=float(np.median(AO)),newAdjacentP50=float(np.median(BO)),
                underDarkened=int(np.sum(A-B>20)))
    # Source hardware/packing varies, but the model must now actually cast
    # a substantially darker region below its mattress than the unoccluded
    # original floor, and the working aisle stays distinct and readable.
    assert report['underDarkened']>=len(A)*.8 and np.median(B)<.5*np.median(A)
    assert np.median(BO)>np.median(B)*1.5 and np.median(BO)>8
    print('PASS actual clinical mattress cast shadow and open walkway:',json.dumps(report),flush=True)
def shadow_mess(new,old):
    under=[(x+dx,0,z+dz)for x in(-5.65,-1.5)for z in(29,32.8)
           for dx in(-.45,0,.45)for dz in(-.55,0,.55)]
    aisle=[(-3.55,0,z+dz)for z in(29,32.8)for dz in(-.55,0,.55)]
    A=floor(old,under);B=floor(new,under);C=floor(old,aisle);D=floor(new,aisle)
    assert np.median(B)<.65*np.median(A) and np.sum(A-B>5)>=len(A)*.75
    assert np.median(D)>.65*np.median(C) and np.median(D)>np.median(B)*1.5
    print('PASS genuine Freeport table shadows, preserved dining aisle:',json.dumps(dict(
        underSamples=len(A),oldUnderP50=float(np.median(A)),newUnderP50=float(np.median(B)),
        oldAisleP50=float(np.median(C)),newAisleP50=float(np.median(D)),
        underDarkened=int(np.sum(A-B>5)))),flush=True)
def collision(new,old):
    a=Path(old).read_bytes();b=Path(new).read_bytes()
    def lump(d,i):
        p,n=struct.unpack_from('<ii',d,8+i*8);return d[p:p+n]
    # New visual triangles can populate leaf-faces, but no plane/brush/
    # leaf-brush/tree movement or PVS traversal topology should be changed.
    for i in (3,6,8,9,16):assert lump(a,i)==lump(b,i),(new,i,'physical collision/tree/PVS changed')
    # Q3 may append a model's render-only plane. Every original node/brush
    # references the same old plane index and coefficients.
    assert lump(b,2).startswith(lump(a,2)),(new,'original planes changed')
    def physical_leaves(d):return [r[:8]+r[10:]for r in struct.iter_unpack('<12i',lump(d,4))]
    assert physical_leaves(a)==physical_leaves(b),(new,'leaf collision/tree changed')
    def physical_models(d):return [r[:6]+r[8:]for r in struct.iter_unpack('<6f4i',lump(d,7))]
    assert physical_models(a)==physical_models(b),(new,'model bounds/brush range changed')
    print(f'PASS {Path(new).stem}: exact original physical planes/nodes/leafbrushes/brushes/sides/visibility; new render faces only',flush=True)
if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--before',type=Path,required=True);p.add_argument('--after',type=Path,default=GAME/'maps');args=p.parse_args()
    import sys
    sys.path.insert(0,str(GAME/'art'))
    from station_static_models import validate_static_pair
    catalog=json.loads((GAME/'data/station-props.json').read_text())['models']
    for n in ('drift','sluice','cinder','helix','freeport','ship'):
        a=args.after/(n+'.bsp');b=args.before/(n+'.bsp')
        aa=json.loads((args.after/(n+'.json')).read_text());bb=json.loads((args.before/(n+'.json')).read_text())
        collision(a,b);assert validate_static_pair(a,aa,catalog)>0;assert validate_static_pair(b,bb,catalog)==0
        for mismatched,side in ((a,bb),(b,aa)):
            try:validate_static_pair(mismatched,side,catalog)
            except ValueError:pass
            else:raise AssertionError(f'accepted a mismatched compiled map/metadata pair: {n}')
        print(f'PASS {n}: exact staged baked pair, both old/new cross-pairs rejected',flush=True)
    shadow_clinic(args.after/'helix.bsp',args.before/'helix.bsp')
    shadow_mess(args.after/'freeport.bsp',args.before/'freeport.bsp')
