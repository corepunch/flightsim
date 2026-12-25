"""Actual exported model corners against original playerclips, compiled supports,
and authored walking posts. The reviewed per-station counts live in test_sandbox.
"""
from pathlib import Path
import math,json
import numpy as np
from check_compiled_stations import Bsp
G=Path(__file__).resolve().parents[1]
STATIONS=('drift','sluice','cinder','helix','freeport','ship')
CACHE={}
def mesh_triangles(row):
    name=row['mesh']
    if name not in CACHE:
        vertices=[];faces=[]
        for line in (G/'models/props'/(name+'.obj')).read_text().splitlines():
            a=line.split()
            if not a:continue
            if a[0]=='v':vertices.append(tuple(map(float,a[1:4])))
            elif a[0]=='f':faces.append([int(i.split('/')[0])-1 for i in a[1:]])
        CACHE[name]=np.asarray(vertices)[np.asarray(faces)]
    c,s=math.cos(row['yaw']),math.sin(row['yaw'])
    return CACHE[name]@np.array([[c,0,-s],[0,1,0],[s,0,c]])+row['pos']
def below(poly,ceiling):
    # Clip each ACTUAL visual triangle by the standing hull plane. Checking
    # only a rotated catalogue AABB would falsely classify tapered corners.
    points=[]
    for a,b in zip(poly,np.roll(poly,-1,axis=0)):
        if a[1]<=ceiling:points.append(a)
        if (a[1]<=ceiling)!=(b[1]<=ceiling):
            points.append(a+(b-a)*((ceiling-a[1])/(b[1]-a[1])))
    return np.asarray(points)
def footprint_sample(tri):
    lo=tri.min(axis=(0,1));hi=tri.max(axis=(0,1))
    return [(lo[0]+(hi[0]-lo[0])*x,lo[2]+(hi[2]-lo[2])*z)
            for x,z in ((.5,.5),(.34,.34),(.34,.66),(.66,.34),(.66,.66))]
def point_supported_by_host(tri,point,y):
    # Actual horizontal triangle support on the separately cooked bar model,
    # whose gameplay playerclip is deliberately not the material worktop.
    for t in tri:
        if np.max(abs(t[:,1]-y))>.001:continue
        a,b,c=t[:,[0,2]]
        ab=b-a;ac=c-a;ap=np.asarray(point)-a
        den=ab[0]*ac[1]-ab[1]*ac[0]
        if abs(den)<1e-10:continue
        u=(ap[0]*ac[1]-ap[1]*ac[0])/den;v=(ab[0]*ap[1]-ab[1]*ap[0])/den
        if u>=-.00001 and v>=-.00001 and u+v<=1.00001:return True
    return False
def route_intersects_mount(a,b,lo,hi):
    # Exact continuous slab intersection of authored route and the model's
    # conservative bounds expanded by the real upright foot hull, including
    # height. Not a sampled path that can skip a small attachment.
    lo=lo-np.array([.32,1.65,.32]);hi=hi+np.array([.32,-.05,.32])
    p=np.asarray(a);d=np.asarray(b)-p;t0,t1=0.,1.
    for i in range(3):
        if abs(d[i])<1e-10:
            if p[i]<lo[i] or p[i]>hi[i]:return False
        else:
            u,v=sorted(((lo[i]-p[i])/d[i],(hi[i]-p[i])/d[i]))
            t0=max(t0,u);t1=min(t1,v)
            if t0>t1:return False
    return True
def check(paths=None):
    if paths is None:paths={name:G/'maps'/(name+'.bsp') for name in STATIONS}
    shifts=json.loads((G/'maps/crew-shifts.json').read_text())['interiors']
    floors=mounts=low_triangles=route_checks=0
    for name in STATIONS:
        b=Bsp(paths[name]);solid=Bsp(paths[name],include_playerclip=False)
        spec=json.loads((G/'maps'/(name+'.json')).read_text());world=json.loads((G/'maps'/(name+'.world.json')).read_text())
        rows=[r for r in spec['props'] if not r.get('sign')]
        clips=[(np.array([lo[0],lo[2],-hi[1]]),np.array([hi[0],hi[2],-lo[1]]))
               for q in world['clip_boxes'] for lo,hi in [(q['min'],q['max'])]]
        sweep=lambda model,a,c:model.sweep(a,c,(.001,.001,.001))
        for row in rows:
            p=np.asarray(row['pos']);mount=row.get('mount');triangle=mesh_triangles(row)
            if not mount:
                if row['mesh'] in ('MessTable','MessBench','ClinicalBed','ClinicalPrepCabinet','FurnaceCrucible'):
                    continue # exact component solidclip union tested below
                if row.get('cargo'):
                    # Ten existing dynamic slots are off the physical central
                    # ship aisle, with supported crate feet when occupied.
                    assert name=='ship' and row['mesh']=='Crate'
                    assert np.min(np.abs(triangle[:,:,0]))>2.3,row
                    f=sweep(solid,p+[0,.30,0],p-[0,.25,0])
                    assert f<1 and abs(.30-.55*f)<.031,(name,row,f)
                    continue
                m=row['mesh']
                if m in ('Airlock','ScannerArch'):
                    boxes=[(lo,hi) for lo,hi in clips if abs((lo[2]+hi[2])*.5-p[2])<.2
                           and abs(lo[1]-p[1])<.04 and 1.1<abs((lo[0]+hi[0])*.5-p[0])<2.1]
                    assert len(boxes)==2,(name,row,len(boxes))
                else:
                    boxes=[(lo,hi) for lo,hi in clips if np.linalg.norm((lo+hi)[[0,2]]*.5-p[[0,2]])<.04
                           and -.02<=p[1]-lo[1]<=.19]
                    assert boxes,(name,row,'missing physical owner clip')
                    if m in ('ExchangeCirculator','ExchangeReceiver'):
                        boxes=[(lo,hi)for lo,hi in boxes if np.all(triangle >= lo-.0015) and np.all(triangle <= hi+.0015)]
                        assert len(boxes)==1,(name,row,'missing complete playerclip envelope')
                    else:boxes=[min(boxes,key=lambda box:np.prod(box[1]-box[0]))]
                # Check that each clip is not merely authored sidecar data:
                # actual v46 movement brush must contain its centre.
                for lo,hi in boxes:
                    cp=(lo+hi)*.5;cp[1]=lo[1]+min(.3,(hi[1]-lo[1])*.5)
                    assert sweep(b,cp,cp)==0,(name,row,'clip not in compiled BSP')
                for t in triangle:
                    portion=below(t,p[1]+1.65)
                    if len(portion)==0:continue
                    # Whole clipped polygon must be in ONE convex clip. This
                    # prevents a triangle spanning the open scanner/airlock.
                    assert any(np.all(portion[:,[0,2]]>=lo[[0,2]]-.0015) and
                               np.all(portion[:,[0,2]]<=hi[[0,2]]+.0015) for lo,hi in boxes),(name,row,'visual protrusion',portion)
                    low_triangles+=1
                # Do not mistake a playerclip itself for a load-bearing floor.
                # Nominal deck elevations deliberately include thin 8cm
                # loading/lift plates and grate overlays. Measure the actual
                # load-bearing surface, not a ray starting inside that plate.
                if m in ('ExchangeCirculator','ExchangeReceiver'):
                    # Service units retain true solid collision above a nonwalkable pit.
                    # Verify the full vertical envelope AND the physical pit floor,
                    # independently of the object's invisible collision owner.
                    assert all(np.all(triangle >= lo-.0015) and np.all(triangle <= hi+.0015) for lo,hi in boxes),(name,row,'outside solid envelope')
                    foundation=Bsp(paths[name],include_playerclip=False,include_solidclip=False)
                    assert sweep(solid,p+[0,.10,0],p+[0,.10,0])==0,(name,row,'solid equipment collision missing')
                else:foundation=solid
                f=sweep(foundation,p+[0,.30,0],p-[0,.25,0])
                assert f<1 and abs(.30-.55*f)<.031,(name,row,'unsupported static fixture',f)
                floors+=1
                continue
            lo=triangle.min(axis=(0,1));hi=triangle.max(axis=(0,1))
            # Every original authored duty post *and segment* must be clear
            # of the independent visible mount. Runtime DCrewDuty then uses
            # actual compiled hull/support; native witness verifies visits.
            posts=shifts[name]['posts']
            for a,c in [*shifts[name]['links'],*((k,k)for k in posts)]:
                assert not route_intersects_mount(posts[a]['pos'],posts[c]['pos'],lo,hi),(name,row,'occupied duty route',a,c)
                route_checks+=1
            if mount=='receiving-console-skin' or mount.startswith('galley-') or mount=='clinical-headwall':
                continue # dedicated physical fitted/basin/fixture tests below
            if mount=='bar-counter':
                host=min((r for r in rows if r['mesh'] in ('BarCounter','ObservationCounter') and not r.get('mount')),
                         key=lambda r:np.linalg.norm(np.asarray(r['pos'])-p))
                host_tri=mesh_triangles(host)
                assert abs(host['pos'][1]+1.14-p[1])<.002,(name,row)
                for q in footprint_sample(triangle):assert point_supported_by_host(host_tri,q,p[1]),(name,row,q)
            elif mount.startswith('departure-exterior-'):
                # Solid glass separates static outboard hardware from the
                # inhabitant. Test the actual bottom flange contacts; overall
                # dish/wing AABB intentionally overhangs its support platform.
                assert name=='drift' and p[0]>40
                foot=triangle.reshape(-1,3)
                foot=foot[np.abs(foot[:,1]-p[1])<.001]
                assert len(foot)>16,(name,row,'missing physical base flange')
                for q in np.unique(foot,axis=0):
                    f=sweep(solid,q+[0,.06,0],q-[0,.10,0])
                    assert .08<f<.8,(name,row,q,'unsupported exterior flange',f)
            elif mount=='exchange-process-header':
                # Separate curved pipe models use component cores, never an
                # enclosing opaque hull. Verify physical end feet and main
                # pipe collision from the real compiled brushes independently.
                assert name=='drift' and row['mesh'] in ('ExchangePumpHeader','ExchangeReceiverHeader')
                foundation=Bsp(paths[name],include_playerclip=False,include_solidclip=False)
                for x in (-6.34,6.34):
                    q=p+[x,0,0];assert abs(.30-.55*sweep(foundation,q+[0,.30,0],q-[0,.25,0]))<.031,(name,row,'unsupported pipe foot')
                    assert sweep(solid,q+[0,.60,0],q+[0,.60,0])==0,(name,row,'missing solid return core')
                level=4.42 if row['mesh']=='ExchangePumpHeader' else 6.34
                assert sweep(solid,p+[0,level,0],p+[0,level,0])==0,(name,row,'missing horizontal pipe core')
            elif 'wall' in mount:
                normal=np.array([math.sin(row['yaw']),0,math.cos(row['yaw'])])
                q=p+[0,.24,0]
                f=sweep(solid,q+normal*.18,q-normal*.18)
                assert .36<f<.64,(name,row,'unsupported wall mount',f)
                projection=(triangle-p)@normal
                assert projection.min()>-.004 and projection.max()<.37,(name,row,projection.min(),projection.max())
            elif mount=='receiving-roller-bed':
                hits=[]
                for dx in np.linspace(-.5,.5,21):
                    q=p+[dx,0,0];f=sweep(solid,q+[0,.05,0],q-[0,.12,0])
                    if .08<f<.85:hits.append(dx)
                assert len(hits)>=4 and min(hits)<-.1 and max(hits)>.1,(name,row,hits)
            else:
                assert mount in ('receiving-rack-middle','customs-counter','infirmary-worktop','mess-return-trunk'),mount
                for x,z in footprint_sample(triangle):
                    q=np.array([x,p[1],z]);f=sweep(solid,q+[0,.06,0],q-[0,.10,0])
                    assert .08<f<.8,(name,row,q,f)
            mounts+=1
    from test_receiving_prop_support import check as receiving
    receiving(paths['drift'])
    from test_galley_support import check as galley
    galley()
    from test_mess_furniture import check as mess
    mess(paths['freeport'])
    from test_clinical_furniture import check as clinical
    clinical(paths['helix'])
    from test_foundry_furniture import check as foundry
    foundry(paths['cinder'])
    print(f'PASS {floors} static props, {low_triangles} actual low visual triangles inside original compiled movement envelopes, {mounts} other actual mounted supports + separate 1 receiving and 20 galley checks; {route_checks} continuous original duty-post/segment clearance probes')
if __name__=='__main__':check()
