"""Probe the raw IBSP v46 lightmap at walkable, metre-space points (world X,+Y up,+Z). No renderer/exposure."""
from math import floor
from pathlib import Path
import struct
from typing import NamedTuple

class Hit(NamedTuple):
    height: float
    material: str
    rgb: tuple[int, int, int]

class FloorProbe:
    def __init__(self, path):
        data=Path(path).read_bytes()
        if data[:8] != b'IBSP.\0\0\0': raise ValueError('Not a Quake III BSP v46')
        def lump(idx):
            start,length=struct.unpack_from('<ii',data,8+8*idx)
            if start<0 or length<0 or start+length>len(data): raise ValueError('Truncated lump')
            return data[start:start+length]
        self.names=[q[0].split(b'\0')[0].decode('ascii') for q in struct.iter_unpack('<64sii',lump(1))]
        self.vertices=list(struct.iter_unpack('<10f4B',lump(10)))
        self.indices=[q[0] for q in struct.iter_unpack('<i',lump(11))]
        self.lightmaps=lump(14);faces=lump(13)
        self.faces=[struct.unpack_from('<8i',faces,i) for i in range(0,len(faces),104)]
    def floor(self, position, material=None, tolerance=.2):
        """Barycentric world→UV1, bilinear lightmap; reject other heights (incl stacked decks)."""
        x,y,z=position; qx,qy=32*x,-32*z; hits=[]
        for sh,_,ty,first,count,idx,ni,lm in self.faces:
            name=self.names[sh].removeprefix('textures/')
            if ty not in (1,3) or lm<0 or (material is not None and name!=material): continue
            for off in range(idx,idx+ni,3):
                a,b,c=(self.vertices[first+i] for i in self.indices[off:off+3])
                if min(a[9],b[9],c[9]) < .8: continue
                ex,ey=b[0]-a[0],b[1]-a[1]; fx,fy=c[0]-a[0],c[1]-a[1]
                det=ex*fy-ey*fx
                if abs(det)<1e-8: continue
                j=((qx-a[0])*fy-(qy-a[1])*fx)/det;k=(ex*(qy-a[1])-ey*(qx-a[0]))/det;i=1-j-k
                if min(i,j,k)<-1e-5:continue
                blend=lambda h:a[h]*i+b[h]*j+c[h]*k
                height=blend(2)/32
                if abs(height-y)>tolerance:continue
                u,v=(min(127,max(0,128*blend(h)-.5)) for h in (5,6));u0,v0=floor(u),floor(v)
                color=[0.,0.,0.]
                for xx,tx in [(u0,1-(u-u0)),(min(127,u0+1),u-u0)]:
                    for yy,wy in [(v0,1-(v-v0)),(min(127,v0+1),v-v0)]:
                        start=3*((lm*128+yy)*128+xx)
                        for ch in range(3):color[ch]+=tx*wy*self.lightmaps[start+ch]
                hits.append(Hit(height,name,tuple(round(q) for q in color)))
        if not hits:raise ValueError(f'No upward lightmapped surface at {position}, material={material!r}')
        return min(hits,key=lambda h:abs(h.height-y))


def check_ship(path):
    """Test spatial contrast in the actual bake, not camera/tonemap or exact pixel hashes.

    Stacked hulls/material names are disambiguated in metres; the boarding
    threshold must stay visibly distinct from both cargo lanes. Bright local
    practicals remain permitted and expected, but the whole floor must not clip.
    """
    probe=FloorProbe(path)
    def lum(rgb): return .2126*rgb[0]+.7152*rgb[1]+.0722*rgb[2]
    def sample(x,z,material): return lum(probe.floor((x,.70,z),material).rgb)
    grate='industrial/grate'; bridge='andromeda-floor/pressure'
    lane=sorted(sample(x,z,grate) for x in (-3.,-1.6,0.,1.6,3.) for z in (8.,9.,10.))
    helm=sorted(sample(x,z,bridge) for x in (-1.,0.,1.) for z in (25.,26.,27.))
    center=lane[len(lane)//2]; bulk=helm[len(helm)//2]; door=sample(0.,14.8,grate)
    # Broad thresholds tolerate differing lightmap packing/OS/compiler builds.
    if not (4<=center<108 and max(lane)<215 and 5<=bulk<145):
        raise ValueError(f'Washed-out or unreadably black deck: cargo median={center:.1f}, max={max(lane):.1f}, helm median={bulk:.1f}')
    if door-center<16 or door<1.6*center:
        raise ValueError(f'Entrance pool lost: cargo median={center:.1f}, door={door:.1f}')
    print(f'PASS real baked decks: {len(lane)} cargo + {len(helm)} helm samples; cargo {center:.1f}, helm {bulk:.1f}, entrance {door:.1f}')
if __name__=='__main__':
    import sys
    check_ship(sys.argv[1] if len(sys.argv)>1 else Path(__file__).resolve().parents[1]/'maps/ship.bsp')
