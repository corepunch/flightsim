"""Regression: every navigation marking fits its real, lightmapped IBSP wall."""
import json, math, struct, sys
from pathlib import Path
DEFAULT=Path(__file__).resolve().parents[1]/'maps'
EXPECTED={'ship':1,'drift':14,'sluice':7,'cinder':7,'freeport':8,'helix':9}

def check(bsp_path,spec,prelight=False):
    buf=bsp_path.read_bytes()
    if buf[:8]!=b'IBSP.\0\0\0': raise ValueError(f'{bsp_path}: not IBSP 46')
    def lump(k):
        start,length=struct.unpack_from('<ii',buf,8+k*8)
        return buf[start:start+length]
    vs=list(struct.iter_unpack('<10f4B',lump(10))); ms=[q[0] for q in struct.iter_unpack('<i',lump(11))]
    shaders=[q[0].split(b'\0')[0].decode('ascii') for q in struct.iter_unpack('<64sii',lump(1))]
    faces=lump(13);count=0;least=1.;results={}
    for prop in spec['props']:
        if not prop.get('sign'):continue
        assert prop['mesh']=='WallInk',prop
        x,y,z=prop['pos'];yaw=prop['yaw'];nx,nz=math.sin(yaw),math.cos(yaw)
        w,h=prop['inkSize'];assert .31<=h<=1.5 and w>.5,prop
        triangles=[]
        for i in range(0,len(faces),104):
            sh,_,ty,first,_,j,ni,lm=struct.unpack_from('<8i',faces,i)
            if ty not in (1,3) or (lm<0 and not prelight) or ('sky' in shaders[sh] or 'clip' in shaders[sh]):continue
            for k in range(j,j+ni,3):
                face=[vs[first+ms[k+a]] for a in range(3)]
                if any(v[7]*nx-v[8]*nz<.997 or abs((v[0]/32-x)*nx+(-v[1]/32-z)*nz)>.012 for v in face):continue
                tri=[((v[0]/32-x)*nz-(-v[1]/32-z)*nx,v[2]/32-y) for v in face]
                if max(p[0] for p in tri)<-w/2 or min(p[0] for p in tri)>w/2 or max(p[1] for p in tri)<-h/2 or min(p[1] for p in tri)>h/2:continue
                triangles.append(tri)
        def inside(px,py,t):
            cross=[]
            for a,b in zip(t,t[1:]+t[:1]):
                cross.append((b[0]-a[0])*(py-a[1])-(b[1]-a[1])*(px-a[0]))
            return max(cross)<1e-5 or min(cross)>-1e-5
        samples=[(w*(i/24-.5)*.995,h*(j/8-.5)*.995) for i in range(25) for j in range(9)]
        ratio=sum(any(inside(px,py,t) for t in triangles) for px,py in samples)/len(samples)
        assert ratio==1,(spec['id'],prop['sign'],'ink over missing wall/door',ratio)
        least=min(least,ratio);count+=1
        results[prop['sign']]=len(triangles)
    assert count==EXPECTED[spec['id']],(spec['id'],count)
    return dict(painted=count,projectedWallSupport=least,samples=count*225)
if __name__=='__main__':
    source=Path(sys.argv[1]) if len(sys.argv)>1 else DEFAULT
    specs=Path(sys.argv[2]) if len(sys.argv)>2 else source
    for name in EXPECTED:print(name,check(source/(name+'.bsp'), json.loads((specs/(name+'.json')).read_text())))
