"""Real furnace Scener shells within unchanged physical BSP vessels.

The 15 exact convex original collision bands, nine practical light panels,
walkway and service wall are separate from the authored visible skin. The
verification consumes actual original model triangles and the compiled hull.
"""
from pathlib import Path
import argparse,json,math
import numpy as np
from check_compiled_stations import Bsp
from test_station_prop_support import mesh_triangles,route_intersects_mount
G=Path(__file__).resolve().parents[1]
CENTERS=(28.4,32.0,35.6)
BANDS=((0,4.12,1.63),(4.12,4.52,1.37),(4.52,7.48,1.12),(7.48,7.85,1.33),(7.85,9.42,.79))
NORMAL=np.array([(math.cos(math.pi*i/4),math.sin(math.pi*i/4))for i in range(8)])
def cut(poly,y,above):
    out=[]
    for a,b in zip(poly,np.roll(poly,-1,axis=0)):
        x=(a[1]-y)*(1 if above else -1);z=(b[1]-y)*(1 if above else -1)
        if x>=0:out.append(a)
        if x*z<0:out.append(a+(b-a)*((y-a[1])/(b[1]-a[1])))
    return np.array(out).reshape(-1,3)
def check(bsp=None,before=None,prelight=False):
    bsp=bsp or G/'maps/cinder.bsp';w=json.loads((G/'maps/cinder.world.json').read_text());m=json.loads((G/'maps/cinder.json').read_text());p=[r for r in m['props']if r['mesh']=='FurnaceCrucible']
    assert len(p)==3 and sorted(r['pos'][2]for r in p)==list(CENTERS)
    # Count the actual furnace collision bands in their physical chamber,
    # not unrelated no-draw solids elsewhere in the station (e.g. the new
    # structural pressure-window glass in the separate public lounge).
    def in_foundry(s):
        q=np.array([v[:3] for face in s['faces'] for v in face])[:,[0,2,1]];q[:,2]*=-1
        lo,hi=q.min(0),q.max(0)
        return lo[0]>=-24 and hi[0]<=-8 and lo[2]>=26 and hi[2]<=39.5
    clips=[s for s in w['solids'] if s.get('collisionOnly') and in_foundry(s)]
    assert len(clips)==15 and all(s['detail']for s in clips)
    physical=Bsp(bsp,prelight=prelight);solid=Bsp(bsp,include_playerclip=False,prelight=prelight)
    max_extension=0.;surface_polys=0
    for row in p:
        origin=np.asarray(row['pos']);t=mesh_triangles(row);local=t-origin
        for lo,hi,r in BANDS:
            # At exact adjoining horizontal interfaces the larger closed
            # original band still owns the plane. Check adjoining open bands
            # independently; the tolerance is sub-mm, coordinate precision.
            for tri in local:
                poly=cut(cut(tri,lo+.0001,True),hi-.0001,False)
                if not len(poly):continue
                max_extension=max(max_extension,float((poly[:,[0,2]]@NORMAL.T-r*math.cos(math.pi/8)).max()))
                surface_polys+=1
            point=origin+np.array([0.,(lo+hi)*.5,0.])
            assert solid.sweep(point,point,(.001,.001,.001))==0
        # All three visible strip faces are nearer the original catwalk than
        # the complete new shell. Preserve each actual luminous BSP fixture.
        assert float(t[:,:,0].min())> -13.230-.0002
        for y in (.70,1.3,1.90):
            q=np.array([-13.25,y+.08,origin[2]]);v=np.array([-13.12,y+.08,origin[2]])
            f=solid.sweep(q,v,(.0005,.0005,.0005));assert .05<f<.4,(row,y,f)
    assert max_extension<.0015,max_extension
    # Four real, close, shielded practical task sources are above the tallest
    # ordinary player. Preserve distant guide power and no ambient boost.
    practical=[]
    for brush in w['solids']:
        if brush['material']!='andromeda-lamp/work':continue
        q=np.array([p[:3] for f in brush['faces'] for p in f])[:,[0,2,1]];q[:,2]*=-1
        lo,hi=q.min(0),q.max(0)
        if lo[0]>=-24 and hi[0]<=-8 and lo[2]>=26 and hi[2]<=39.5:practical.append((lo,hi))
    assert len(practical)==4 and all(lo[1]>=2.84-.001 for lo,hi in practical),practical
    assert w['ambient']==4.0 and w['minlight']==3.0 and w['brightness']==.73
    for lo,hi in practical:
        x,_,z=(lo+hi)*.5
        a=np.array([x,lo[1]-.3,z]);b=np.array([x,hi[1]+.3,z]);hit=solid.sweep(a,b,(.001,.001,.001))
        assert .05<hit<.95,(lo,hi,hit)
    print('PASS 4 actual elevated white work-lens collision surfaces, original ambient/brightness unchanged, no walking obstruction')
    # Verify actual standing catwalk and independent upper walkway intersection.
    shifts=json.loads((G/'maps/crew-shifts.json').read_text())['interiors']['cinder'];posts=shifts['posts']
    console=next(r for r in m['props']if r['mesh']=='FurnaceServicePanel');ct=mesh_triangles(console)
    n=np.asarray([1.,0,0]);projection=(ct-np.asarray(console['pos']))@n
    assert projection.min()>=-.001 and projection.max()<=.32
    # A purposeful control must be on the existing accessible service floor,
    # not mounted across the open pit as the former decorative valve was.
    assert abs(console['pos'][2]-37.3)<.001
    operator=np.array(posts['furnace-operator-work']['pos']);approach=np.array([-22.0,0.,38.0])
    centre=np.array([0.,.8501,0.]);hull=(.32,.8,.32)
    assert physical.sweep(operator+centre,approach+centre,hull)>.99999
    assert physical.sweep(approach+[0,.14,0],approach+[0,-.18,0],(.08,.02,.08))<.85
    front=np.array(console['pos'])+[float(projection.max())+.04,.44,0]
    for onfloor in (operator,approach):
        eye=onfloor+[0,1.05,0]
        assert np.linalg.norm((front-eye)[[0,2]])<2.3
        assert solid.sweep(eye,front,(.001,.001,.001))>.99999
    print('PASS actual existing service deck support, full human hull from furnace operator post, and real clear line to reachable control face')
    for row in (*p,console):
        t=mesh_triangles(row);lo=t.min((0,1));hi=t.max((0,1))
        for a,b in [*shifts['links'],*((k,k)for k in posts)]:
            assert not route_intersects_mount(posts[a]['pos'],posts[b]['pos'],lo,hi),(row,a,b)
    # Explicit same-volume physical witness. Prior station map has the exact
    # original visible solid brushes; new one retains them as invisible solid
    # clips. Test 3,600 deterministic rays/hulls across vessel and catwalk.
    if before:
        old=Bsp(before);rng=np.random.default_rng(795);count=0
        for i in range(1200):
            a=np.array([rng.uniform(-24,-8),rng.uniform(-2,1.9),rng.uniform(26,39.5)]);b=np.array([rng.uniform(-24,-8),rng.uniform(-2,1.9),rng.uniform(26,39.5)])
            for hull in ((.001,.001,.001),(.32,.65,.32),(.50,.50,.50)):
                assert abs(old.sweep(a,b,hull)-physical.sweep(a,b,hull))<.00001,(i,a,b,hull)
                count+=1
        print(f'PASS {count} original vs exact new compiled WALKING-height rays/hulls, unchanged physical vessel and accessible room volumes; new overhead fittings audited separately')
    print(f'PASS all {surface_polys} actual furnace clipped triangle pieces, max outside original convex hull {max_extension*1000:.3f}mm; 9 genuine luminous faces unobstructed, all duty paths clear')
if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--bsp',type=Path);a.add_argument('--before',type=Path);a.add_argument('--prelight',action='store_true');args=a.parse_args();check(args.bsp,args.before,args.prelight)
