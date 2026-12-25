"""Actual local Drift bay lenses and contrast (IBSP v46, not screen exposure)."""
from pathlib import Path
import argparse,json
import numpy as np
from check_ship_lighting import FloorProbe
GAME=Path(__file__).resolve().parents[1]
LENS='andromeda-lamp/work'
PADS=[(x,z)for x in(-22,22)for z in(-28,-4)]
def bounds(brush):
    p=np.asarray([v[:3]for f in brush['faces']for v in f],float)[:,[0,2,1]];p[:,2]*=-1
    return p.min(0),p.max(0)
def check(bsp=None,before=None,source=None,before_source=None):
    f=FloorProbe(bsp or GAME/'maps/drift.bsp');w=json.loads((source or GAME/'maps/drift.world.json').read_text())
    assert (w['ambient'],w['minlight'],w['brightness'])==(5.,3.,.78)
    if before_source:
        old=json.loads(before_source.read_text())
        for key in ('ambient','minlight','brightness','lights','spotlights'):assert w[key]==old[key],key
    lamps=[(b,a,c)for b in w['solids'] if b['material']==LENS for a,c in [bounds(b)] if abs(a[1]-12.38)<.001]
    assert len(lamps)==4
    area=0.
    for x,z in PADS:
        hits=[q for q in lamps if np.allclose((q[1]+q[2])[[0,2]]*.5,[x,z],atol=.001)]
        assert len(hits)==1,(x,z);r,lo,hi=hits[0]
        u=np.asarray(r['faces'][4],float)[:,3:];assert np.allclose(u.min(0),[0,0]) and np.allclose(u.max(0),[1,1])
        supports=[a for b in w['solids']if b['material']=='industrial/zinc' for a in [bounds(b)] if abs(a[0][1]-12.81)<.001 and a[1][1]>16 and abs((a[0][0]+a[1][0])*.5-x)<1.5 and abs((a[0][2]+a[1][2])*.5-z)<1.8]
        assert len(supports)==4,(x,z,'mounted steel suspension')
        this=0.
        for sh,_,ty,first,count,idx,ni,lm in f.faces:
            if f.names[sh].removeprefix('textures/')!=LENS or ty not in(1,3):continue
            for off in range(idx,idx+ni,3):
                vv=np.asarray([f.vertices[first+i][:3]for i in f.indices[off:off+3]],float)[:,[0,2,1]]/32;vv[:,2]*=-1
                if (vv<lo-.017).any() or (vv>hi+.017).any():continue
                n=np.mean([f.vertices[first+i][9]for i in f.indices[off:off+3]])
                if n<-.95:this+=np.linalg.norm(np.cross(vv[1]-vv[0],vv[2]-vv[0]))*.5
        assert this>7.5,(x,z,this);area+=this
    lum=lambda h:float(np.dot(h.rgb,[.2126,.7152,.0722]))
    def pool(probe,pads):
        return float(np.median([lum(probe.floor((x+dx,.08,z+dz)))for x,z in pads for dx in(-2.,0,2.)for dz in(-1.5,0,1.5)]))
    def aisle(probe):
        return float(np.median([lum(probe.floor((0,0,z+dz)))for z in (-28,-4)for dz in(-1.5,0,1.5)]))
    near=pool(f,PADS);far=pool(f,[(-22,18),(20.5,18)]);lane=aisle(f)
    assert 20<near<150 and near-lane>12 and lane<90,(near,lane)
    if before:
        b=FloorProbe(before);prior=pool(b,PADS);priorfar=pool(b,[(-22,18),(20.5,18)]);priorlane=aisle(b)
        assert near>prior*1.25 and abs(far-priorfar)<20 and abs(lane-priorlane)<25,(prior,near,priorfar,far,priorlane,lane)
        print(f'PASS local floor receivers: dim pads {prior:.1f} -> {near:.1f}; untouched rear pads {priorfar:.1f} -> {far:.1f}; centre {priorlane:.1f} -> {lane:.1f}')
    print(f'PASS {len(lamps)} real ceiling-mounted inspection lights, {area:.2f}m² downward luminous face, actual selected local floor median {near:.1f} vs centre {lane:.1f}')
if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--bsp',type=Path);a.add_argument('--before',type=Path);a.add_argument('--source',type=Path);a.add_argument('--before-source',type=Path);v=a.parse_args();check(v.bsp,v.before,v.source,v.before_source)
