"""Check Sluice's new oil-free water-reclamation hardware in the final Q3 BSP.

Read geometry, actual hull contents, shader identities and real baked RGB.
The ordinary native DMode review separately walks the U-shaped catwalk.
"""
from pathlib import Path
import json, struct
import numpy as np
from check_compiled_stations import Bsp
from test_station_prop_support import mesh_triangles, route_intersects_mount

GAME=Path(__file__).resolve().parents[1]

def visible_paint_samples(solid, props, mark, camera):
    """Opaque glyph points, not the rectangular bounds or an empty sign panel."""
    from PIL import Image
    with Image.open(GAME/'textures/signs_water_reclaim.png') as image:
        alpha=np.asarray(image.getchannel('A'))
    yy,xx=np.where(alpha>=240)
    sample=np.linspace(0,len(xx)-1,35).astype(int)
    paint_x=(xx[sample]+.5)/alpha.shape[1]-.5
    paint_y=.5-(yy[sample]+.5)/alpha.shape[0]
    visible=np.concatenate([mesh_triangles(p)for p in props if not p.get('sign')])
    e1=visible[:,1]-visible[:,0];e2=visible[:,2]-visible[:,0]
    source=np.asarray(camera);offset=source-visible[:,0];q=np.cross(offset,e1)
    x,y,z=mark['pos'];width,height=mark['inkSize'];count=0
    for u,v in zip(paint_x,paint_y):
        target=np.array((x+u*width,y+v*height,z+.03));direction=target-source
        if solid.sweep(source,target,(.0005,)*3)<1:continue
        # Open segment against *visible* static-model triangles, not their
        # deliberately simplified hulls. Both windings can occlude paint.
        h=np.cross(direction,e2);det=np.einsum('ij,ij->i',e1,h);valid=np.abs(det)>1e-8
        inv=np.zeros_like(det);np.divide(1,det,out=inv,where=valid)
        a=inv*np.einsum('ij,ij->i',offset,h);b=inv*(q@direction);t=inv*np.einsum('ij,ij->i',e2,q)
        if not np.any(valid & (a>=0)&(b>=0)&(a+b<=1)&(t>1e-5)&(t<.99999)):
            count+=1
    return count,len(sample)

def check(bsp=None,*,prelight=False,world=None,sidecar=None):
    bsp=bsp or GAME/'maps/sluice.bsp'
    if world is None:world=json.loads((GAME/'maps/sluice.world.json').read_text())
    if sidecar is None:sidecar=json.loads((GAME/'maps/sluice.json').read_text())
    props=[r for r in sidecar['props'] if r['mesh']=='FilterSeparator']
    assert len(props)==2 and all(r['baked'] for r in props)
    crew=json.loads((GAME/'maps/crew-shifts.json').read_text())['interiors']['sluice']
    collision=Bsp(bsp,prelight=prelight);solid=Bsp(bsp,prelight=prelight,include_playerclip=False)
    def ray(model,a,b): return model.sweep(np.asarray(a),np.asarray(b),np.array([.001]*3))
    for r in props:
        x,y,z=r['pos'];tri=mesh_triangles(r);lo,hi=tri.min(axis=(0,1)),tri.max(axis=(0,1))
        # Sample four points under the actual shipwright's mounting flange.
        for dx,dz in ((.7,0),(-.7,0),(0,.7),(0,-.7)):
            hit=ray(solid,[x+dx,y+.12,z+dz],[x+dx,y-.12,z+dz]);assert abs(.12-.24*hit)<.008
        # Operator-side panel and skirt are inside the separate movement hull,
        # but are not solid-clipped into new floating load-bearing surfaces.
        assert ray(collision,[x,y+1,z],[x,y+1,z])==0 and ray(solid,[x,y+1,z],[x,y+1,z])==1
        for a,b in crew['links']+[[k,k] for k in crew['posts']]:
            assert not route_intersects_mount(crew['posts'][a]['pos'],crew['posts'][b]['pos'],lo,hi),(a,b,r)
        # The steel downpipe engages the union at the top of each removable
        # filter head; real brush is present as far up as the transverse header.
        for height in (hi[1]+.01,2.95,3.55):
            assert ray(solid,[x,height,z],[x,height,z])==0,(x,height,z)
    # Three actual sightlines across the common 40 cm wall, not a projected
    # texture. A waist-high real sill and closed lintel remain at those same
    # points; the real 64 cm standing hull must not acquire a route to the pit.
    for x in (-2.05,0,2.05):
        for h in (1.28,1.58,1.95):
            assert ray(solid,[x,h,25.38],[x,h,26.62])==1,(x,h,'blocked sightline')
        for h in (.75,2.48):
            assert ray(solid,[x,h,25.38],[x,h,26.62])<1,(x,h,'missing sill/header')
        # A hop cannot turn the opening into an illicit shortcut: a
        # full standing body never fits between the lintel and the sill.
        for center_y in (.85,1.10,1.35,1.60,1.85,2.1,2.35):
            assert collision.sweep([x,center_y,25.35],[x,center_y,26.65],[.32,.8,.32])<1
    for x in (-1.11,1.11):
        assert ray(solid,[x,1.6,25.3],[x,1.6,26.7])<1,'missing structural mullion'
    for x in (-6,6):
        assert collision.sweep([x,.85,25.3],[x,.85,27.5],[.32,.8,.32])==1,'old door blocked'
    # The openings have a genuine view of the hardware, not the back of a
    # second overlapping wall shell. A line from the staffed exchange desk
    # crosses each open bay towards the corresponding upper filter cassette.
    for x in (-2.35,2.35):
        assert ray(solid,[x,1.62,24.5],[x,1.62,29.3])==1,'plant hidden behind pretend window'
    # These stable third-person camera positions are the actual operator
    # bridge and west-landing review approaches. A correctly wall-backed
    # marking was still unreadable when the header covered its glyphs.
    marking=next(p for p in sidecar['props'] if p.get('sign')=='WATER RECLAIM')
    for cam in ((-.73,1.56,38.40),(-8.79,1.62,37.03)):
        visible,total=visible_paint_samples(solid,sidecar['props'],marking,cam)
        assert visible/total>=.85,(cam,visible,total,'pipe or machine hides the wayfinding')
    # The overhead line crosses the *real* east operator aisle. The old 64 cm
    # walking hull has well over a metre of further headroom and the existing
    # east-side wall return intersects the new vertical connector.
    assert ray(solid,[6,.12,29.8],[6,3.25,29.8])==1
    assert ray(solid,[6,3.25,29.8],[6,3.8,29.8])<.7
    assert ray(solid,[9.25,2.34,29.8],[9.25,3.56,29.8])==0
    assert (world['ambient'],world['minlight'],world['brightness'])==(4.,3.,.74)
    data=bsp.read_bytes()
    def lump(k):
        off,n=struct.unpack_from('<ii',data,8+8*k);return data[off:off+n]
    names=[s.rstrip(b'\0') for s,_,_ in struct.iter_unpack('<64sii',lump(1))]
    face=np.frombuffer(lump(13),dtype='<i4').reshape(-1,26)
    vv=np.frombuffer(lump(10),dtype='u1').reshape(-1,44)
    # Do not stop at an unobstructed ray: a stale visibility lump would
    # still drop the new scenery. Query the actual BSP leaf and PVS at both
    # sides of the counter, then find real instance faces on each tank.
    planes=list(struct.iter_unpack('<4f',lump(2)))
    nodes=list(struct.iter_unpack('<9i',lump(3)))
    leaves=list(struct.iter_unpack('<12i',lump(4)))
    leaf_faces=np.frombuffer(lump(5),dtype='<i4')
    vis=lump(16);cluster_count,row_bytes=struct.unpack_from('<ii',vis)
    pos_x=np.frombuffer(lump(10),dtype='<f4').reshape(-1,11)[:,0]
    for x,z in ((-2.35,24.5),(2.35,24.5),(-3.25,19.5)):
        point=np.array([32*x,-32*z,32*1.62]);index=0
        while index>=0:
            plane,front,back=nodes[index][:3];nx,ny,nz,dist=planes[plane]
            index=front if point@[nx,ny,nz]>=dist else back
        view_cluster=leaves[-index-1][0];assert 0<=view_cluster<cluster_count
        visible_faces=set()
        for leaf in leaves:
            cluster=leaf[0]
            if cluster>=0 and vis[8+view_cluster*row_bytes+cluster//8] & (1<<(cluster%8)):
                visible_faces.update(leaf_faces[leaf[8]:leaf[8]+leaf[9]])
        sides=set()
        for idx in visible_faces:
            f=face[idx]
            if names[f[0]].startswith(b'textures/drift-props/propherofilterseparator'):
                sides.update(np.sign(pos_x[f[3]:f[3]+f[4]]))
        assert sides=={-1,1},(view_cluster,'PVS hides one of the twin units',sides)
    rgb=[];triangles=0
    for f in face:
        if names[f[0]].startswith(b'textures/drift-props/propherofilterseparator'):
            assert f[2]==3 and f[7]<0
            rgb.extend(vv[f[3]:f[3]+f[4],40:43]);triangles+=f[6]//3
    assert triangles>0
    if prelight:
        print('PASS actual prelight Sluice BSP: real sightlines, solid sill/mullions, old door routes and plant/header fit; lighting not tested.')
        return
    colors=np.asarray(rgb);assert len(set(tuple(p) for p in rgb))>40
    p10,p90=np.percentile(colors @ [0.2126,.7152,.0722],[10,90]);assert p90-p10>14,(p10,p90)
    print(f'PASS twin compiled filters: lid support, original standing/duty clearance, continuous clipped process main, {triangles} unique-atlas draw triangles, baked RGB 10th–90th percentile {p10:.1f}–{p90:.1f}.')

if __name__=='__main__':check()
