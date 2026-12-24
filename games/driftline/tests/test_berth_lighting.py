"""Actual mounted bay task lighting and local floor pools, no global exposure.

Consumes the shipping IBSP v46 lightmap and emitted geometry, and the explicit
source brush and physical bay contract. The separate full parking oracle
certifies every actual fit, slot, transfer and crew path.
"""
from pathlib import Path
import argparse,json,math
import numpy as np
from check_ship_lighting import FloorProbe
GAME=Path(__file__).resolve().parents[1]
LENS='andromeda-lamp/work'
def box(brush):
    p=np.asarray([v[:3]for f in brush['faces']for v in f],float)[:,[0,2,1]];p[:,2]*=-1
    return p.min(0),p.max(0)
def check(bsp=None,before=None,source=None,station='cinder'):
    p=bsp or GAME/f'maps/{station}.bsp';w=json.loads((source or GAME/f'maps/{station}.world.json').read_text())
    slots=json.loads((GAME/'data/hangars.json').read_text())['stations'][station]['slots']
    assert (w['ambient'],w['minlight'],w['brightness'])=={'cinder':(4.,3.,.73),'sluice':(4.,3.,.74),'freeport':(6.,4.,.80)}[station]
    lenses=[]
    for brush in w['solids']:
        a,b=box(brush)
        if brush['material']==LENS and a[2]<-8 and a[1]>4 and b[1]<5.8:lenses.append((brush,a,b))
    assert len(lenses)==len(slots)==4
    f=FloorProbe(p);lum=lambda h:float(np.dot(h.rgb,[.2126,.7152,.0722]));total_area=0
    for slot in slots:
        x,y,z=slot['floor'];side=math.copysign(1,x)
        matches=[(r,a,b)for r,a,b in lenses if side*a[0]>0 and abs((a[2]+b[2])*.5-z)<.001]
        assert len(matches)==1,(slot,matches);brush,a,b=matches[0]
        # The exact tilted front face chart uses the full original authored
        # lens, and the physical housing intersects the actual outer wall.
        front=np.array(brush['faces'][2]);assert np.allclose(front[:,3:].min(0),[0,0],atol=1.e-5) and np.allclose(front[:,3:].max(0),[1,1],atol=1.e-5)
        mount=False
        for candidate in w['solids']:
            if candidate['material']!='industrial/oxide':continue
            lo,hi=box(candidate)
            if abs((lo[2]+hi[2])*.5-z)<.01 and 4.2<lo[1]<4.5 and 5.65<hi[1]<5.8 and max(abs(lo[0]),abs(hi[0]))>16 and min(abs(lo[0]),abs(hi[0]))<15:mount=True
        assert mount,slot
        area=0.
        for sh,_,ty,first,count,idx,ni,lm in f.faces:
            if f.names[sh].removeprefix('textures/')!=LENS or ty not in(1,3):continue
            for off in range(idx,idx+ni,3):
                tri=np.asarray([f.vertices[first+i][:3]for i in f.indices[off:off+3]],float)[:,[0,2,1]]/32;tri[:,2]*=-1
                if (tri<a-.017).any() or (tri>b+.017).any():continue
                n=np.mean(np.asarray([f.vertices[first+i][7:10]for i in f.indices[off:off+3]])[:,[0,2,1]],axis=0);n[2]*=-1
                if n[0]*side<-.50 and n[1]<-.30:
                    area+=np.linalg.norm(np.cross(tri[1]-tri[0],tri[2]-tri[0]))*.5
        assert area>1.8,(slot,area,'actual luminous front clipped/omitted');total_area+=area
    def pools(probe):
        pad=[lum(probe.floor((slot['floor'][0]+dx,0,slot['floor'][2]+dz)))for slot in slots for dx in(-2.,0,2.)for dz in(-1.5,0,1.5)]
        aisle=[lum(probe.floor((0,0,z+dz)))for z in sorted({s['floor'][2]for s in slots})for dz in(-1.5,0,1.5)]
        return float(np.median(pad)),float(np.median(aisle))
    pad,aisle=pools(f);assert 8<pad<110 and aisle<40 and pad-aisle>7,(pad,aisle)
    if before:
        old,oldAisle=pools(FloorProbe(before));assert pad>1.5*old,(old,pad)
        print(f'PASS genuine floor illumination from new bay practicals: pad {old:.1f} -> {pad:.1f}, central aisle {oldAisle:.1f} -> {aisle:.1f}')
    print(f'PASS {len(lenses)} actual wall-mounted angled workbanks, {total_area:.2f}m² exposed luminous front faces, local floor pad {pad:.1f} vs aisle {aisle:.1f}, unchanged global ambient')
if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--station',choices=('cinder','sluice','freeport'),default='cinder');a.add_argument('--bsp',type=Path);a.add_argument('--before',type=Path);a.add_argument('--source',type=Path);args=a.parse_args();check(args.bsp,args.before,args.source,args.station)
