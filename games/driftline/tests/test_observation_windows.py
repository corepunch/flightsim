"""Read the actual curved, pressure-sealed Q3 observation deck and draw surfaces.

This oracle independently evaluates the v46 patch control lattice with the
same 8 subdivisions per span as the native loader, then ray tests all actually
rendered opaque surfaces. A curved patch alone never passes as collision.
"""
from pathlib import Path
import sys,json,struct
import numpy as np
from check_compiled_stations import Bsp
from check_wall_ink import check as wall_ink

GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/'art'))
from station_observation import HELIX_DECK,CINDER_DECK


def drawn_triangles(bsp,prelight=False):
    data=bsp.read_bytes()
    def lump(k):
        off,n=struct.unpack_from('<ii',data,8+k*8)
        return data[off:off+n]
    materials=list(struct.iter_unpack('<64sii',lump(1)))
    faces=np.frombuffer(lump(13),dtype='<i4').reshape(-1,26)
    verts=np.frombuffer(lump(10),dtype='<f4').reshape(-1,11)[:,:3].astype(float)[:,[0,2,1]]/32
    verts[:,2]*=-1
    indices=np.frombuffer(lump(11),dtype='<i4');triangles=[];patch_faces=spans=0;curvatures=[]
    t=np.linspace(0,1,9);basis=np.stack(((1-t)**2,2*t*(1-t),t**2),axis=1)
    for f in faces:
        name,flags,_=materials[f[0]]
        if flags&(4|128) or b'_sky' in name or b'clip' in name or name.startswith(b'textures/depot/'):
            continue
        if f[2] in (1,3):
            triangles.append(verts[indices[f[5]:f[5]+f[6]].reshape(-1,3)+f[3]])
        elif f[2]==2:
            width,height=f[24:26]
            assert width>=3 and height>=3 and width%2 and height%2 and width*height==f[4]
            assert prelight or f[7]>=0,('unlightmapped curve',name)
            control=verts[f[3]:f[3]+f[4]].reshape(height,width,3)
            patch_faces+=1
            for y in range(0,height-2,2):
                for x in range(0,width-2,2):
                    c=control[y:y+3,x:x+3]
                    out=np.einsum('vi,ijc,uj->vuc',basis,c,basis)
                    u,v=np.meshgrid(np.arange(8),np.arange(8));a=out[v,u].reshape(-1,3);b=out[v,u+1].reshape(-1,3);cc=out[v+1,u].reshape(-1,3);d=out[v+1,u+1].reshape(-1,3)
                    triangles.extend((np.stack((a,cc,b),axis=1),np.stack((b,cc,d),axis=1)))
                    curvatures.append(float(np.linalg.norm(out[4,4]-(out[4,0]+out[4,-1])*.5)))
                    spans+=1
        else:raise AssertionError(('Unsupported rendered face type',f[2]))
    assert patch_faces>=5 and spans>=40,(patch_faces,spans)
    assert max(curvatures)>.025 and min(curvatures)>.0005,(min(curvatures),max(curvatures))
    return np.concatenate(triangles),dict(patchFaces=patch_faces,quadraticSpans=spans,patchTriangles=spans*8*8*2,maxMidpointCurvatureMetres=max(curvatures))


def patch_pvs(bsp,cameras):
    data=bsp.read_bytes()
    def lump(k):
        off,n=struct.unpack_from('<ii',data,8+k*8)
        return data[off:off+n]
    faces=np.frombuffer(lump(13),dtype='<i4').reshape(-1,26)
    expected=set(np.flatnonzero(faces[:,2]==2))
    planes=list(struct.iter_unpack('<4f',lump(2)))
    nodes=list(struct.iter_unpack('<9i',lump(3)))
    leaves=list(struct.iter_unpack('<12i',lump(4)))
    leaffaces=np.frombuffer(lump(5),dtype='<i4')
    vis=lump(16);count,stride=struct.unpack_from('<ii',vis)
    for x,y,z in cameras:
        point=np.array([32*x,-32*z,32*y]);index=0
        while index>=0:
            plane,front,back=nodes[index][:3];nx,ny,nz,dist=planes[plane]
            index=front if point@[nx,ny,nz]>=dist else back
        c=leaves[-index-1][0];assert 0<=c<count,('camera in invalid BSP leaf',x,y,z,c)
        visible_faces=set()
        for leaf in leaves:
            c2=leaf[0]
            if c2>=0 and vis[8+c*stride+c2//8] & (1<<(c2%8)):
                visible_faces.update(leaffaces[leaf[8]:leaf[8]+leaf[9]])
        assert expected<=visible_faces,('PVS hides the real rounded wall',x,y,z,expected-visible_faces)
    return len(cameras)


def visible(tri,source,target):
    source,target=np.array(source),np.array(target);delta=target-source
    a,b=tri[:,1]-tri[:,0],tri[:,2]-tri[:,0]
    p=source-tri[:,0];h=np.cross(delta,b);q=np.cross(p,a)
    det=np.einsum('ij,ij->i',a,h);ok=np.abs(det)>1e-8
    inv=np.zeros_like(det);np.divide(1,det,out=inv,where=ok)
    u=inv*np.einsum('ij,ij->i',p,h);v=inv*np.einsum('ij,j->i',q,delta);t=inv*np.einsum('ij,ij->i',b,q)
    return not np.any(ok&(u>=0)&(v>=0)&(u+v<=1)&(t>1e-5)&(t<.99999))


DESIGNS={
    'helix':(HELIX_DECK,9,((13,1.93,20),(14.6,1.93,22),(12.8,1.93,18.3),(17.2,1.93,17.4),(18.1,1.93,22.0),(18.8,1.93,18.8))),
    'cinder':(CINDER_DECK,7,((12.5,1.93,17),(12.2,1.93,20),(14.7,1.93,17.1),(16.,1.93,15.6),(16.5,1.93,20.6),(15.5,1.93,16.)))
}


def check(bsp=None, prelight=False,station='helix'):
    w,ink_count,eyes=DESIGNS[station]
    bsp=bsp or GAME/'maps'/(station+'.bsp')
    data=json.loads((GAME/'maps'/(station+'.json')).read_text())
    collision=Bsp(bsp,prelight=prelight)
    opaque=Bsp(bsp,prelight=prelight,include_playerclip=False,include_solidclip=False)
    triangles,curve=drawn_triangles(bsp,prelight)
    clear=seals=shells=standing=0
    angles=w.angles
    for i,(a,b) in enumerate(zip(angles,angles[1:])):
        mid=(a+b)/2
        for offset in (-.034,0,.034):
            for y in (w.sill+.38,1.66,w.head-.40):
                angle=mid+offset;r=w.radius_at(y)
                start,end=w.point(angle,y,r-.56),w.point(angle,y,r+w.thickness+.27)
                if i in (0,w.bays-1):
                    assert not visible(triangles,start,end),(i,'missing opaque end of arc')
                    shells+=1
                else:
                    assert opaque.sweep(start,end,(.003,)*3)==1,(i,'blocked optical pane',start,end)
                    assert visible(triangles,start,end),(i,'render triangle occludes pane',start,end)
                    assert collision.sweep(start,end,(.003,)*3)<1,(i,'missing actual pressure seal')
                    clear+=1;seals+=1
            for y,h in ((.85,(.32,.8,.32)),(1.75,(.32,.8,.32)),(2.35,(.14,.14,.14))):
                angle=mid+offset;r=w.radius_at(y)
                assert collision.sweep(w.point(angle,y,r-.85),w.point(angle,y,r+.67),h)<1,(i,'character/camera escapes arc')
                seals+=1
        for y in (w.sill-.23,w.head+.22):
            r=w.radius_at(y);start=w.point(mid,y,r-.58);end=w.point(mid,y,r+w.thickness+.27)
            assert opaque.sweep(start,end,(.005,)*3)<1,(i,'missing opaque pressure sill/lintel')
            assert not visible(triangles,start,end),(i,'missing visible pressure shell')
            shells+=1
        # Actual expanded deck carries weight, including the newly curved
        # outer walkway. Standable near the ring, without invisible air steps.
        for r in (w.radius-1.6,w.radius-.74):
            p=w.point(mid,.85,r)
            if collision.sweep(p,p,(.32,.8,.32))==1:
                assert collision.sweep(w.point(mid,.25,r),w.point(mid,-.3,r),(.05,.025,.05))<1
                standing+=1
    for angle in angles[1:-1]:
        y=2.;r=w.radius_at(y)
        assert collision.sweep(w.point(angle,y,r-.6),w.point(angle,y,r+.67),(.01,)*3)<1,('leaking pressure section seam',angle)
        seals+=1
    # The new panorama must read as such from actual standing/camera
    # locations inside the old lounge, not only a camera against its pane.
    candidates=[]
    for p in eyes:
        if collision.sweep((p[0],.85,p[2]),(p[0],.85,p[2]),(.32,.8,.32))<1:continue
        count=0
        for a,b in zip(angles[1:-2],angles[2:-1]):
            mid=(a+b)/2;r=w.radius_at(2.19)
            count+=visible(triangles,p,w.point(mid,2.19,r+w.thickness+.23))
        candidates.append((count,p))
    assert max(c[0] for c in candidates)>=7,candidates
    pvs=patch_pvs(bsp,[p for count,p in candidates if count>=7])
    assert pvs>=2
    assert standing>=10,standing
    # Never intrude on an existing steward/engineer post merely to fit a
    # round wall or new decorative rib. The occupied lounge must still work.
    roster=json.loads((GAME/'maps/crew-shifts.json').read_text())['interiors'][station]
    duty=[p['pos'] for p in roster['posts'].values() if p.get('room')=='lounge']
    assert duty
    for pos in duty:
        q=np.array(pos)+(0,.85,0)
        assert collision.sweep(q,q,(.32,.8,.32))==1,('Blocked existing lounge worker post',station,pos)
    nav=collision.nav(data);ink=wall_ink(bsp,data,prelight=prelight)
    assert ink['painted']==ink_count and ink['projectedWallSupport']==1
    result=dict(station=station,**curve,opticalPaneRays=clear,sealedPressureAndPlayerRays=seals,opaqueShellRays=shells,curveStandingFloorProbes=standing,maximumPanoramaVisiblePanes=max(c[0]for c in candidates),panoramaViewsWithAllCurvesInPVS=pvs,originalLoungeDutyPosts=len(duty),reachableFootSamples=nav['reachableFootSamples'],originalWallInk=ink['painted'])
    print(('PRELIGHT ONLY ' if prelight else 'PASS lightmapped BSP ')+json.dumps(result,sort_keys=True));return result

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('bsp',type=Path,nargs='?')
    parser.add_argument('--prelight',action='store_true')
    parser.add_argument('--station',choices=DESIGNS)
    args=parser.parse_args()
    if args.bsp or args.station:check(args.bsp,args.prelight,args.station or 'helix')
    else:
        for station in DESIGNS:check(station=station)
