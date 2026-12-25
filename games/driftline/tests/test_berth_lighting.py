"""Actual mounted bay task lighting and local floor pools, no global exposure.

Consumes the shipping IBSP v46 lightmap and emitted geometry, and the explicit
source brush and physical bay contract. The separate full parking oracle
certifies every actual fit, slot, transfer and crew path.
"""
from pathlib import Path
import argparse,json,math,struct,re
import numpy as np
from check_ship_lighting import FloorProbe
GAME=Path(__file__).resolve().parents[1]
LENS='andromeda-lamp/work'
def box(brush):
    p=np.asarray([v[:3]for f in brush['faces']for v in f],float)[:,[0,2,1]];p[:,2]*=-1
    return p.min(0),p.max(0)
class GridProbe:
    """Independent byte-level v46 lightgrid interpolation (the native ABI)."""
    def __init__(self,path):
        data=Path(path).read_bytes()
        def lump(idx):
            off,n=struct.unpack_from('<ii',data,8+8*idx);assert 0<=off<=off+n<=len(data)
            return data[off:off+n]
        bounds=np.asarray(struct.unpack_from('<6f',lump(7)),float)
        text=lump(0).split(b'}',1)[0].decode('latin1')
        match=re.search(r'"gridsize"\s+"([^"]+)"',text,re.I)
        self.step=np.array(list(map(float,match.group(1).split()))if match else [64,64,128])
        self.origin=np.ceil(bounds[:3]/self.step).astype(int);end=np.floor(bounds[3:]/self.step).astype(int)
        self.dims=end-self.origin+1
        self.grid=np.frombuffer(lump(15),dtype=np.uint8).reshape((self.dims[2],self.dims[1],self.dims[0],8))
    def sample(self,p,n):
        q=np.array([p[0],-p[2],p[1]])*32/self.step-self.origin
        assert np.all(q>=-1)and np.all(q<=self.dims)
        q=np.clip(q,0,self.dims-1);cell=np.floor(q).astype(int);f=q-cell
        amb=np.zeros(3);direct=np.zeros(3);ray=np.zeros(3);total=energy=0.
        for dz in range(2):
            for dy in range(2):
                for dx in range(2):
                    ix=np.minimum(cell+[dx,dy,dz],self.dims-1);v=self.grid[ix[2],ix[1],ix[0]].astype(float)
                    weight=np.prod(np.where([dx,dy,dz],f,1-f))
                    if weight<=0 or v[:3].sum()==0:continue
                    polar,azimuth=v[6]*2*math.pi/256,v[7]*2*math.pi/256
                    direction=np.array([math.sin(polar)*math.cos(azimuth),math.cos(polar),-math.sin(polar)*math.sin(azimuth)])
                    e=weight*v[3:6].max();ray+=direction*e;energy+=e
                    amb+=v[:3]*weight;direct+=v[3:6]*weight;total+=weight
        assert total>1.e-6
        length=np.linalg.norm(ray);coh=min(1.,length/energy)if energy>1.e-6 else 0.
        a=amb/total+direct/total*((1-coh)*.25);d=direct/total*coh
        to_light=ray/max(length,1.e-6)
        return float(np.dot(np.clip(a+d*max(0.,np.dot(n,to_light)),0,255),[.2126,.7152,.0722]))

def check(bsp=None,before=None,source=None,station='cinder',before_source=None):
    p=bsp or GAME/f'maps/{station}.bsp';w=json.loads((source or GAME/f'maps/{station}.world.json').read_text())
    slots=json.loads((GAME/'data/hangars.json').read_text())['stations'][station]['slots']
    assert (w['ambient'],w['minlight'],w['brightness'])=={'cinder':(4.,3.,.73),'sluice':(4.,3.,.74),'freeport':(6.,4.,.80)}[station]
    if before_source:
        previous=json.loads(before_source.read_text())
        for key in ('ambient','minlight','brightness','lights','spotlights'):assert w[key]==previous[key],key
        assert all(w['surface_lights'].get(k)==v for k,v in previous['surface_lights'].items())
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
    # Separate actual shielded overhead fixtures. Verify the *emitted* lower
    # lens area in the BSP and all four real roof-engaged mount rods.
    high=[(r,a,b)for r in w['solids']if r['material']==LENS for a,b in [box(r)] if abs(a[1]-11.94)<.001]
    assert len(high)==len(slots)==4
    overhead_area=0.
    for slot in slots:
        x,_,z=slot['floor'];matches=[q for q in high if np.allclose((q[1]+q[2])[[0,2]]*.5,[x,z],atol=.001)]
        assert len(matches)==1,(slot,matches);r,lo,hi=matches[0]
        u=np.asarray(r['faces'][4],float)[:,3:];assert np.allclose(u.min(0),[0,0])and np.allclose(u.max(0),[1,1])
        mounts=[a for b in w['solids']if b['material']=='industrial/zinc' for a in [box(b)] if abs(a[0][1]-(11.94+.43))<.001 and a[1][1]>14 and abs((a[0][0]+a[1][0])*.5-x)<.8 and abs((a[0][2]+a[1][2])*.5-z)<1.9]
        assert len(mounts)==4,(slot,mounts)
        skirts=[a for b in w['solids']if b['material']=='industrial/zinc' for a in [box(b)] if abs(a[0][1]-11.66)<.001 and abs((a[0][0]+a[1][0])*.5-x)<.9 and abs((a[0][2]+a[1][2])*.5-z)<.001]
        assert len(skirts)==2,(slot,skirts)
        area=0.
        for sh,_,ty,first,count,idx,ni,lm in f.faces:
            if f.names[sh].removeprefix('textures/')!=LENS or ty not in(1,3):continue
            for off in range(idx,idx+ni,3):
                vv=np.asarray([f.vertices[first+i][:3]for i in f.indices[off:off+3]],float)[:,[0,2,1]]/32;vv[:,2]*=-1
                if (vv<lo-.017).any()or(vv>hi+.017).any():continue
                if np.mean([f.vertices[first+i][9]for i in f.indices[off:off+3]])<-.95:
                    area+=np.linalg.norm(np.cross(vv[1]-vv[0],vv[2]-vv[0]))*.5
        assert 3.3<area<4.2,(slot,area);overhead_area+=area
    def grid_envelope(path):
        grid=GridProbe(path);top=[];side=[]
        for slot in slots:
            x,_,z=slot['floor']
            for dx in (-2.,0,2.):
                for dz in (-2.,0,2.):
                    for y in (1.,2.,3.):
                        pos=(x+dx,y,z+dz);top.append(grid.sample(pos,(0,1,0)))
                        side.append(grid.sample(pos,(-1 if x>0 else 1,0,0)))
        return float(np.median(top)),float(np.percentile(top,90)),float(np.median(side))
    pad,aisle=pools(f);top,p90,side=grid_envelope(p)
    assert 20<pad<145 and aisle<75 and pad-aisle>10,(pad,aisle)
    assert 55<top<190 and p90<240 and top>side*1.5,(top,p90,side)
    if before:
        old,oldAisle=pools(FloorProbe(before));oldtop,oldp90,oldside=grid_envelope(before)
        assert pad>1.25*old and top>1.25*oldtop,(old,pad,oldtop,top)
        print(f'PASS actual local floor cells {old:.1f} -> {pad:.1f}, central {oldAisle:.1f} -> {aisle:.1f}; real upper hull-grid envelope median {oldtop:.1f} -> {top:.1f}, P90 {oldp90:.1f} -> {p90:.1f}, side {oldside:.1f} -> {side:.1f}')
    print(f'PASS {len(lenses)} actual mounted wall workbanks {total_area:.2f}m² exposed faces and {len(high)} shielded ceiling banks {overhead_area:.2f}m² exposed downward faces; pad {pad:.1f} vs central {aisle:.1f}; local grid median {top:.1f} vs side {side:.1f}; unchanged global ambient')
if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--station',choices=('cinder','sluice','freeport'),default='cinder');a.add_argument('--bsp',type=Path);a.add_argument('--before',type=Path);a.add_argument('--source',type=Path);a.add_argument('--before-source',type=Path);args=a.parse_args();check(args.bsp,args.before,args.source,args.station,args.before_source)
