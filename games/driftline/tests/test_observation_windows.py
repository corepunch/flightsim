"""Read the actual curved, pressure-sealed Q3 observation deck and draw surfaces.

This oracle independently evaluates the v46 patch control lattice with the
same 8 subdivisions per span as the native loader, then ray tests all actually
rendered opaque surfaces. A curved patch alone never passes as collision.
"""
from pathlib import Path
import sys,json,struct,hashlib
import numpy as np
from check_compiled_stations import Bsp
from check_wall_ink import check as wall_ink

GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/'art'))
from station_observation import HELIX_DECK,CINDER_DECK,DRIFT_DECK,OBSERVATION_WORK,OBSERVATION_WARM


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



class PaneRayOracle:
    """Independent finite-segment/triangle check for every optically clear pane.

    An AABB overlap is only a conservative broad phase. Test both sides of
    every remaining triangle in scalar float64; return its exact vertices if
    it obstructs the eye. Keep the existing vector oracle for the independent
    panorama and exterior sightline suites.
    """
    def __init__(self,triangles):
        self.tri=triangles
        self.lo=triangles.min(axis=1);self.hi=triangles.max(axis=1)

    def first_hit(self,start,end):
        lo=np.minimum(start,end);hi=np.maximum(start,end)
        ids=np.flatnonzero(((self.lo<=hi)&(self.hi>=lo)).all(axis=1))
        def sub(a,b):return tuple(x-y for x,y in zip(a,b))
        def dot(a,b):return sum(x*y for x,y in zip(a,b))
        def cross(a,b):return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
        delta=sub(end,start)
        for i in ids:
            a,b,c=self.tri[i].tolist()
            e1,e2=sub(b,a),sub(c,a)
            h=cross(delta,e2);det=dot(e1,h)
            if abs(det)<=1e-8:continue
            ap=sub(start,a);q=cross(ap,e1)
            u=dot(ap,h)/det;v=dot(delta,q)/det;t=dot(e2,q)/det
            if u>=0 and v>=0 and u+v<=1 and 1e-5<t<.99999:
                return dict(index=int(i),vertices=[a,b,c],uvt=[u,v,t])
        return None


def pane_oracle_controls():
    # A true solid must be hit in both directions, including triangle edges;
    # intersections with its plane outside the triangle or segment must not.
    oracle=PaneRayOracle(np.array([[[0.,0.,0.],[1.,0.,0.],[0.,1.,0.]]]))
    for x,y in ((.25,.25),(.5,.5),(0.,0.)):
        assert oracle.first_hit((x,y,-1),(x,y,1)) and oracle.first_hit((x,y,1),(x,y,-1))
    assert oracle.first_hit((.8,.8,-1),(.8,.8,1)) is None
    assert oracle.first_hit((.25,.25,1),(.25,.25,2)) is None


def departure_practicals(bsp,collision,prelight):
    """Independent actual faces, roof contacts and lightmap pools at Drift."""
    from check_ship_lighting import FloorProbe
    from test_drift_berth_lighting import bounds
    f=FloorProbe(bsp)
    source=json.loads((GAME/'maps/drift.world.json').read_text())
    lens=OBSERVATION_WORK
    expected=((33.35,64.1),(35.45,68),(33.35,71.9))
    authored=[(b,a,c)for b in source['solids']if b['material']==lens
              for a,c in [bounds(b)]if abs(a[1]-6.09)<.001]
    assert len(authored)==len(expected)
    total=0.;pools=[]
    for x,z in expected:
        hit=[q for q in authored if np.allclose((q[1]+q[2])[[0,2]]*.5,[x,z],atol=.001)]
        assert len(hit)==1,(x,z,'Missing real roof lens');r,lo,hi=hit[0]
        uv=np.asarray(r['faces'][4],float)[:,3:]
        assert np.allclose(uv.min(0),[0,0]) and np.allclose(uv.max(0),[1,1]),(x,z,'Fitted luminous chart')
        # The steel recess actually touches the convex ceiling. A wholly
        # detached emitter suspended in empty space is a failed fixture.
        for y in (6.28,6.395,6.42):
            p=(x-1.07,y,z)
            assert collision.sweep(p,p,(.002,)*3)==0,(x,z,y,'Missing pressure-roof contact')
        area=0.
        for sh,_,ty,first,count,idx,ni,lm in f.faces:
            if f.names[sh].removeprefix('textures/')!=lens or ty not in(1,3):continue
            for off in range(idx,idx+ni,3):
                vv=np.asarray([f.vertices[first+i][:3]for i in f.indices[off:off+3]],float)[:,[0,2,1]]/32;vv[:,2]*=-1
                if (vv<lo-.017).any() or (vv>hi+.017).any():continue
                norm=np.mean([f.vertices[first+i][9]for i in f.indices[off:off+3]])
                if norm<-.95:area+=np.linalg.norm(np.cross(vv[1]-vv[0],vv[2]-vv[0]))*.5
        assert area>.85,(x,z,'Actual emitting underside area',area)
        total+=area
        if not prelight:
            values=[np.dot(f.floor((x+dx,1.2,z+dz)).rgb,[.2126,.7152,.0722])
                    for dx in (-.4,0,.4) for dz in (-.4,0,.4)]
            median=float(np.median(values));pools.append(round(median,2))
            assert 8<median<160 and max(values)<225,(x,z,'Unreadably dark/flat or clipped local baked receiver',values)
    return dict(localMountedLenses=len(expected),actualDownwardEmittingArea=round(total,4),localBakedFloorMedians=pools)


def departure_service_practicals(bsp,collision,prelight):
    """Actual suspended passenger/bar lights and retained-wall wash fixtures."""
    from check_ship_lighting import FloorProbe
    from test_drift_berth_lighting import bounds
    f=FloorProbe(bsp);source=json.loads((GAME/'maps/drift.world.json').read_text())
    # role, horizontal centre, lower visible lens height, expected underside
    expected=((OBSERVATION_WORK,28.6,71.14,4.62,(1.42-.23)*(.66-.19)),
              (OBSERVATION_WORK,24.2,66.8,4.95,(1.64-.23)*(.76-.19)),
              (OBSERVATION_WARM,26.8,75.475,5.745,2.64*.29),
              (OBSERVATION_WARM,18.525,67.1,5.705,2.34*.29))
    areas=[]
    for role,x,z,y,wanted_area in expected:
        hits=[(b,a,c)for b in source['solids']if b['material']==role
              for a,c in [bounds(b)]if abs(a[1]-y)<.001 and np.allclose((a+c)[[0,2]]*.5,[x,z],atol=.001)]
        assert len(hits)==1,(x,z,'Missing real service lens')
        row,lo,hi=hits[0];uv=np.asarray(row['faces'][4],float)[:,3:]
        assert np.allclose(uv.min(0),[0,0]) and np.allclose(uv.max(0),[1,1]),(x,z,'Lens fitted chart')
        area=0.
        for sh,_,ty,first,count,idx,ni,lm in f.faces:
            if f.names[sh].removeprefix('textures/')!=role or ty not in(1,3):continue
            for off in range(idx,idx+ni,3):
                vv=np.asarray([f.vertices[first+i][:3]for i in f.indices[off:off+3]],float)[:,[0,2,1]]/32;vv[:,2]*=-1
                if (vv<lo-.017).any() or (vv>hi+.017).any():continue
                norm=np.mean([f.vertices[first+i][9]for i in f.indices[off:off+3]])
                if norm<-.95:area+=np.linalg.norm(np.cross(vv[1]-vv[0],vv[2]-vv[0]))*.5
        assert area>wanted_area*.92,(x,z,'Actual visible emitting underside',area,wanted_area)
        areas.append(round(area,4))
    # Four steel drop rods actually engage both housing and original ceiling.
    for x,z,low,width,depth in ((28.6,71.14,4.62,1.42,.66),(24.2,66.8,4.95,1.64,.76)):
        for dx in (-width*.34,width*.34):
            for dz in (-depth*.30,depth*.30):
                for y in (low+.32,6.395,6.42):
                    p=(x+dx,y,z+dz)
                    assert collision.sweep(p,p,(.002,)*3)==0,(x,z,p,'Missing real mounted drop contact')
    # Wall-washer casings physically engage the original retained bulkheads.
    for p in ((26.8,5.95,75.82),(18.17,5.91,67.1)):
        assert collision.sweep(p,p,(.002,)*3)==0,('Missing original wall wash contact',p)
    pools=[]
    if not prelight:
        # Keep distinct readable pools rather than a washed out room. Actual
        # direct-only aesthetic preview establishes contrast before final bake.
        for x,z in ((27.0,70.8),(23.5,67.1),(19.8,66.)):
            light=float(np.median([np.dot(f.floor((x+dx,1.2,z+dz)).rgb,[.2126,.7152,.0722])for dx in(-.25,0,.25)for dz in(-.25,0,.25)]))
            pools.append(round(light,2))
            assert 20<light<190,(x,z,'Unreadably dark/flat or clipped service floor pool',light)
    return dict(serviceMountedLenses=len(expected),serviceEmittingAreas=areas,serviceBakedFloorMedians=pools)


def departure_exterior_hardware(bsp,collision,triangles,prelight):
    """Real BSP PVS + visible triangle rays for exterior pressure-side props.

    We do not accept source positions or forcing exterior runtime visibility.
    Existing solid panes must remain physical; their ordinary detail flag only
    prevents the transparent pressure partition from hiding compiled scenery.
    """
    data=bsp.read_bytes()
    def lump(k):
        off,n=struct.unpack_from('<ii',data,8+k*8)
        return data[off:off+n]
    names=[v[0].rstrip(b'\0')for v in struct.iter_unpack('<64sii',lump(1))]
    faces=np.frombuffer(lump(13),dtype='<i4').reshape(-1,26)
    raw=np.frombuffer(lump(10),dtype='<f4').reshape(-1,11)
    verts=raw[:,:3].astype(float)[:,[0,2,1]]/32;verts[:,2]*=-1
    normals=raw[:,7:10].astype(float)[:,[0,2,1]];normals[:,2]*=-1
    colors=np.frombuffer(lump(10),dtype='u1').reshape(-1,44)[:,40:43].astype(float)
    indices=np.frombuffer(lump(11),dtype='<i4')
    groups={'dish':{},'radiator':{}};expected={'dish':1352,'radiator':1276}
    for i,f in enumerate(faces):
        if f[2]!=3 or not names[f[0]].startswith(b'textures/drift-props/'):continue
        corners=indices[f[5]:f[5]+f[6]].reshape(-1,3)+f[3]
        t=verts[corners]
        if np.min(t[:,:,0])<=40:continue
        name='dish' if np.mean(t[:,:,2])>68 else 'radiator'
        groups[name][i]=(t,normals[corners].mean(axis=1),colors[corners].mean(axis=1))
    for name,group in groups.items():
        assert sum(len(t)for t,n,c in group.values())==expected[name],(name,'actual exterior model faces missing',[(i,len(t))for i,(t,n,c) in group.items()])
    planes=list(struct.iter_unpack('<4f',lump(2)))
    nodes=list(struct.iter_unpack('<9i',lump(3)));leaves=list(struct.iter_unpack('<12i',lump(4)))
    leaffaces=np.frombuffer(lump(5),dtype='<i4');vis=lump(16);count,stride=struct.unpack_from('<ii',vis)
    eyes=((21.454,3.341,65.027),(23.514,3.10,61.864),(31.5,3.13,68),(28.8,3.13,72),(29.2,3.13,65))
    pvs_best={name:0 for name in groups};optical={name:0 for name in groups};route_optical=[];route_luminance={name:[] for name in groups}
    for p in eyes:
        point=np.array([32*p[0],-32*p[2],32*p[1]]);index=0
        while index>=0:
            plane,front,back=nodes[index][:3];nx,ny,nz,dist=planes[plane]
            index=front if point@[nx,ny,nz]>=dist else back
        c=leaves[-index-1][0];assert 0<=c<count,(p,'invalid occupied PVS leaf')
        visible_faces=set()
        for leaf in leaves:
            k=leaf[0]
            if k>=0 and vis[8+c*stride+k//8] & (1<<(k%8)):
                visible_faces.update(leaffaces[leaf[8]:leaf[8]+leaf[9]])
        visible_counts={}
        for name,group in groups.items():
            good=[t for i,t in group.items() if i in visible_faces]
            if not good:continue
            complete=np.concatenate([t for t,n,c in good]);normal=np.concatenate([n for t,n,c in good]);color=np.concatenate([c for t,n,c in good]);pvs_best[name]=max(pvs_best[name],len(complete))
            # Evenly sampled actual BSP triangle centroids; test only
            # front-facing nondegenerate faces from actual occupied views.
            # IBSP index winding is reversed against its stored outward
            # vertex normals (verified by the corner oracle). Use those
            # actual normals to select outward-visible surfaces.
            centers=complete.mean(axis=1);toward=np.array(p)-centers
            valid=np.flatnonzero(np.einsum('ij,ij->i',normal,toward)>1e-8)
            if len(valid):
                sample=valid[np.linspace(0,len(valid)-1,min(48,len(valid)),dtype=int)]
                hit=[i for i in sample if visible(triangles,p,centers[i])]
                hits=len(hit);optical[name]=max(optical[name],hits);visible_counts[name]=hits
                if p in eyes[:2] and not prelight and hits:
                    route_luminance[name].append(round(float(np.median(color[hit]@[.2126,.7152,.0722])),2))
        if p in eyes[:2]:route_optical.append(visible_counts)
    assert all(v>=expected[n]*.7 for n,v in pvs_best.items()),('EXTERIOR hardware absent from actual occupied PVS',pvs_best)
    assert min(optical.values())>=4,('Exterior hardware cannot really be seen through the panes',optical)
    # V3's actual first camera saw only three dish samples; the displaced
    # side trusses must open a demonstrably better direct line of sight.
    assert route_optical[0].get('dish',0)>=6 and max(q.get('radiator',0)for q in route_optical)>=8,('Native-route exterior composition still obstructed',route_optical)
    # Mounted cantilever endpoints on the actual visible pressure shell
    # and anchored supports below/above the room's pane opening.
    for inner,outer in ((62.15,60.65),(73.85,76.50)):
        for q in ((35.95,1.03,inner),(35.33,5.16,inner),(44.95,2.85,outer)):
            assert collision.sweep(q,q,(.002,)*3)==0,('Missing physical hull/fixture mount',q)
    # Actual third lamp is floor-mounted, not an unattached emitter.
    for q in ((46.55,.55,72.8),(46.55,1.53,72.8)):
        assert collision.sweep(q,q,(.002,)*3)==0,('Missing lower-deck flood light support',q)
    return dict(exteriorModelTriangles=expected,exteriorVisiblePVSTriangles=pvs_best,exteriorUnoccludedSampleRays=optical,nativeRouteExteriorRays=route_optical,nativeRouteExteriorMedianVisibleVertexLuminance=route_luminance)


def departure_viewing_practicals(bsp,collision,prelight):
    """Actual mounted warm lower-wall strips and aimed exterior floods."""
    from math import cos
    from check_ship_lighting import FloorProbe
    from test_drift_berth_lighting import bounds
    f=FloorProbe(bsp);deck=DRIFT_DECK
    source=json.loads((GAME/'maps/drift.world.json').read_text())
    roles={'warm':OBSERVATION_WARM,'exterior':'andromeda-lamp/observation-exterior'}
    warm=[(b,*bounds(b))for b in source['solids']if b['material']==roles['warm'] and max(p[2]for t in b['faces']for p in t)<2.05]
    outer=[(b,*bounds(b))for b in source['solids']if b['material']==roles['exterior']]
    assert len(warm)==2 and len(outer)==3
    for row,lo,hi in (*warm,*outer):
        for face in row['faces']:
            uv=np.asarray(face)[:,3:];assert np.allclose(uv.min(0),[0,0]) and np.allclose(uv.max(0),[1,1]),(row['material'],'actual fitted lens')
    for i in (3,10):
        a,b=deck.angles[i:i+2];y=1.89
        p=deck.point((a+b)*.5,y,(deck.radius_at(y)-.075)*cos((b-a)*.5))
        assert collision.sweep(p,p,(.002,)*3)==0,('Sill lamp housing does not engage actual pressure wall',p)
    areas=[]
    for row,lo,hi in (*warm,*outer):
        area=0.
        for sh,_,ty,first,count,idx,ni,lm in f.faces:
            if f.names[sh].removeprefix('textures/')!=row['material'] or ty not in(1,3):continue
            for at in range(idx,idx+ni,3):
                vv=np.asarray([f.vertices[first+i][:3]for i in f.indices[at:at+3]],float)[:,[0,2,1]]/32;vv[:,2]*=-1
                if (vv<lo-.017).any() or (vv>hi+.017).any():continue
                area+=np.linalg.norm(np.cross(vv[1]-vv[0],vv[2]-vv[0]))*.5
        assert area>.12,(row['material'],area,'Actual visible lens surface missing')
        areas.append(round(area,4))
    pools=[]
    if not prelight:
        for x,z in ((33.8,64.5),(33.8,71.5)):
            rgb=np.median([f.floor((x+dx,1.2,z+dz)).rgb for dx in(-.25,0,.25)for dz in(-.25,0,.25)],axis=0)
            pools.append([round(float(q),2)for q in rgb]);assert 18<np.dot(rgb,[.2126,.7152,.0722])<180
    return dict(viewingMountedWarmLenses=2,exteriorMountedFloodLenses=3,viewingAndExteriorActualLensAreas=areas,viewingBakedFloorRGB=pools)


DESIGNS={
    'helix':(HELIX_DECK,9,((13,1.93,20),(14.6,1.93,22),(12.8,1.93,18.3),(17.2,1.93,17.4),(18.1,1.93,22.0),(18.8,1.93,18.8))),
    'cinder':(CINDER_DECK,7,((12.5,1.93,17),(12.2,1.93,20),(14.7,1.93,17.1),(16.,1.93,15.6),(16.5,1.93,20.6),(15.5,1.93,16.))),
    'drift':(DRIFT_DECK,16,((24,3.13,65),(24,3.13,70),(26.2,3.13,67),(29.2,3.13,65),(31.5,3.13,68),(28.8,3.13,72)))
}


def check(bsp=None, prelight=False,station='helix'):
    w,ink_count,eyes=DESIGNS[station]
    shipped=bsp is None and not prelight and station=='drift'
    bsp=bsp or GAME/'maps'/(station+'.bsp')
    data=json.loads((GAME/'maps'/(station+'.json')).read_text())
    if shipped:
        receipt=json.loads((GAME/'docs/departure-gallery-bake.json').read_text())
        for role,asset in (('bsp',bsp),('source',GAME/'maps/drift.world.json'),('gameplay',GAME/'maps/drift.json')):
            actual=hashlib.sha256(asset.read_bytes()).hexdigest()
            print('Drift release input',role,actual,flush=True)
            assert receipt[role]==actual,('release source/cook mismatch',role,actual,receipt[role])
    collision=Bsp(bsp,prelight=prelight)
    opaque=Bsp(bsp,prelight=prelight,include_playerclip=False,include_solidclip=False)
    triangles,curve=drawn_triangles(bsp,prelight)
    pane_oracle_controls();pane_oracle=PaneRayOracle(triangles)
    clear=seals=shells=standing=0
    angles=w.angles
    for i,(a,b) in enumerate(zip(angles,angles[1:])):
        mid=(a+b)/2
        for offset in (-.034,0,.034):
            for y in (w.sill+.38,w.floor+1.66,w.head-.40):
                angle=mid+offset;r=w.radius_at(y)
                start,end=w.point(angle,y,r-.56),w.point(angle,y,r+w.thickness+.27)
                if i in (0,w.bays-1):
                    assert not visible(triangles,start,end),(i,'missing opaque end of arc')
                    shells+=1
                else:
                    assert opaque.sweep(start,end,(.003,)*3)==1,(i,'blocked optical pane',start,end)
                    obstruction=pane_oracle.first_hit(start,end)
                    assert obstruction is None,(i,'render triangle occludes pane',start,end,obstruction)
                    assert collision.sweep(start,end,(.003,)*3)<1,(i,'missing actual pressure seal')
                    clear+=1;seals+=1
            for y,h in ((.85,(.32,.8,.32)),(1.75,(.32,.8,.32)),(2.35,(.14,.14,.14))):
                y+=w.floor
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
            p=w.point(mid,w.floor+.85,r)
            if collision.sweep(p,p,(.32,.8,.32))==1:
                assert collision.sweep(w.point(mid,w.floor+.25,r),w.point(mid,w.floor-.3,r),(.05,.025,.05))<1
                standing+=1
    for angle in angles[1:-1]:
        y=w.floor+2.;r=w.radius_at(y)
        assert collision.sweep(w.point(angle,y,r-.6),w.point(angle,y,r+.67),(.01,)*3)<1,('leaking pressure section seam',angle)
        seals+=1
    # The new panorama must read as such from actual standing/camera
    # locations inside the old lounge, not only a camera against its pane.
    candidates=[]
    for p in eyes:
        if collision.sweep((p[0],w.floor+.85,p[2]),(p[0],w.floor+.85,p[2]),(.32,.8,.32))<1:continue
        count=0
        for a,b in zip(angles[1:-2],angles[2:-1]):
            mid=(a+b)/2;y=w.floor+2.19;r=w.radius_at(y)
            count+=visible(triangles,p,w.point(mid,y,r+w.thickness+.23))
        candidates.append((count,p))
    minimum_panorama=max(7,w.bays-4)
    assert max(c[0] for c in candidates)>=minimum_panorama,candidates
    pvs=patch_pvs(bsp,[p for count,p in candidates if count>=minimum_panorama])
    assert pvs>=2
    assert standing>=10,standing
    # Never intrude on an existing steward/engineer post merely to fit a
    # round wall or new decorative rib. The occupied lounge must still work.
    roster=json.loads((GAME/'maps/crew-shifts.json').read_text())['interiors'][station]
    duty=[p['pos'] for p in roster['posts'].values() if p.get('room') in ('lounge','crew-lounge')]
    assert duty
    for pos in duty:
        q=np.array(pos)+(0,.85,0)
        assert collision.sweep(q,q,(.32,.8,.32))==1,('Blocked existing lounge worker post',station,pos)
    # Demand a real route from the original station start to the curved
    # observation path, including the existing 1.2m Drift access ramp.
    best=max(candidates)[1]
    nav=collision.nav(data,required_extra={"observationDeck":[best[0],w.floor,best[2]]});ink=wall_ink(bsp,data,prelight=prelight)
    assert ink['painted']==ink_count and ink['projectedWallSupport']==1
    result=dict(station=station,**curve,opticalPaneRays=clear,sealedPressureAndPlayerRays=seals,opaqueShellRays=shells,curveStandingFloorProbes=standing,maximumPanoramaVisiblePanes=max(c[0]for c in candidates),panoramaViewsWithAllCurvesInPVS=pvs,originalLoungeDutyPosts=len(duty),reachableFootSamples=nav['reachableFootSamples'],originalWallInk=ink['painted'])
    if station=='drift':
        result.update(departure_practicals(bsp,collision,prelight))
        result.update(departure_service_practicals(bsp,collision,prelight))
        result.update(departure_exterior_hardware(bsp,collision,triangles,prelight))
        result.update(departure_viewing_practicals(bsp,collision,prelight))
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
