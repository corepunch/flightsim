"""Actual compiled station berth/hull certificate, no fabricated map collision.

The production simulator also checks every real motion segment (and rotation)
before starting the transfer and while moving; this independent Python oracle
protects authored slot layouts and the complete fixed fit catalogue.
"""
from pathlib import Path
import itertools,json,math,sys
import numpy as np
from check_compiled_stations import Bsp
GAME=Path(__file__).resolve().parents[1]
def bbox(fit,yaw=0):
    lo=np.array(fit['hullMin']);hi=np.array(fit['hullMax'])
    c=(lo+hi)*.5;h=(hi-lo)*.5
    k,s=math.cos(yaw),math.sin(yaw)
    m=np.array([[k,0,s],[0,1,0],[-s,0,k]])
    center=m@c;half=np.abs(m)@h
    return center,half
def overlap(a,b):
    return bool(np.all(a[0]<b[1]) and np.all(a[1]>b[0]))
def edge_hits_box(a,b,region,half):
    # Exact continuous segment / centered human hull Minkowski trace. The
    # baked route already verifies ground independently; these obstacles are
    # the station-local models rather than static BSP brushes.
    lo,hi=region[0]-half,region[1]+half; d=b-a;t0,t1=0.,1.
    for i in range(3):
        if abs(d[i])<1e-10:
            if a[i]<lo[i] or a[i]>hi[i]:return False
        else:
            q0,q1=sorted(((lo[i]-a[i])/d[i],(hi[i]-a[i])/d[i]))
            t0=max(t0,q0);t1=min(t1,q1)
            if t0>t1:return False
    return True

def clear_segment(bsp,a,b,center,half):
    return bsp.sweep(a+center,b+center,half)>.99999
def box(fit,row,clearance):
    c,h=bbox(fit);p=np.array(row['floor'])+[0,clearance-fit['hullMin'][1],0]
    return p,c,h,(p+c-h,p+c+h)
def main(map_paths=None):
    catalog=json.loads((GAME/'data/fleet.json').read_text())
    fits={r['id']:r for r in catalog['ships']}
    doc=json.loads((GAME/'data/hangars.json').read_text());clearance=doc['clearanceMetres']
    assert doc['version']==1 and .05<=clearance<=.4
    ids={r['id'] for r in json.loads((GAME/'data/trade/stations.json').read_text())['stations']}
    assert ids==set(doc['stations'])
    crew=json.loads((GAME/'maps/crew-shifts.json').read_text())['interiors']
    total=stock=0;routes=0;turns=0;crewChecks=0
    for sid,rule in doc['stations'].items():
        bsp=Bsp(Path(map_paths[sid]) if map_paths else GAME/'maps'/f'{sid}.bsp')
        rows=rule['slots'];height=rule['transferHeight'];release=np.array(rule['release']);occupants={}
        assert len(rows)==len({r['id']for r in rows})
        for row in rows:
            allowed=row.get('fit',list(fits));assert allowed and all(x in fits for x in allowed)
            if row.get('stock'):assert row['stock']in allowed
            occupants[row['id']]=[(fit,*box(fits[fit],row,clearance))for fit in allowed]
            stock+=bool(row.get('stock'))
        # Continuous every authored walking link and every stationary post,
        # against every allowed parked hull, not just the current dealership
        # stock. Include conservative 0.18m ground and step tolerance.
        roster=crew[sid];positions={k:np.array(v['pos'])+[0,.85,0] for k,v in roster['posts'].items()}
        people=[(positions[a],positions[b]) for a,b in roster['links']]+[(p,p) for p in positions.values()]
        pedestrian=np.array([.32,1.02,.32])
        for one,two in itertools.combinations(rows,2):
            for (_,_,_,_,a),(_,_,_,_,b) in itertools.product(occupants[one['id']],occupants[two['id']]):
                assert not overlap(a,b),(sid,one,two,'parked hull overlap')
        for row in rows:
            for fit,p,c,h,hull in occupants[row['id']]:
                others=[b for q in rows if q!=row for _,_,_,_,b in occupants[q['id']]]
                for a,b in people:
                    assert not edge_hits_box(a,b,hull,pedestrian),(sid,row['id'],fit,a,b,'crew path overlaps berth')
                    crewChecks+=1
                high=np.array((p[0],height,p[2]));center=np.array((0,height,p[2]));end_high=np.array((0,height,release[2]))
                # Exact production transfer from a physical slot to the known
                # finite aperture's inner release, reversed for parking.
                way=[p,high,center,end_high,release]
                for a,b in zip(way,way[1:]):
                    assert clear_segment(bsp,a,b,c,h),(sid,row['id'],fit,a,b,'solid transit')
                    sweep=(np.minimum(a,b)+c-h,np.maximum(a,b)+c+h)
                    assert not any(overlap(sweep,o)for o in others),(sid,row['id'],fit,a,b,'stock blocks transit')
                    for u,v in people:
                        assert not edge_hits_box(u,v,sweep,pedestrian),(sid,row['id'],fit,u,v,'crew path intersects transfer volume')
                        crewChecks+=1
                    routes+=2 # departure and reversed docking segment
                # An inward pilot rotates to the outward parking orientation at
                # the central high lane. Sample the full conservative rotated
                # hull and the maximum small angular swept bulge.
                for k in range(32):
                    a=math.pi*(1-k/32);b=math.pi*(1-(k+1)/32)
                    c0,h0=bbox(fits[fit],a);c1,h1=bbox(fits[fit],b)
                    lo=np.minimum(c0-h0,c1-h1);hi=np.maximum(c0+h0,c1+h1)
                    radius=np.linalg.norm(np.maximum(abs(np.array(fits[fit]['hullMin'])),abs(np.array(fits[fit]['hullMax']))))
                    sag=radius*(1-math.cos(abs(a-b)/2));lo-=sag;hi+=sag
                    assert clear_segment(bsp,end_high,end_high,(lo+hi)*.5,(hi-lo)*.5),(sid,fit,'rotation')
                    assert not any(overlap((end_high+lo,end_high+hi),o)for o in others)
                    turns+=1
                # Real on-foot hull can stand at the inner-facing access point;
                # it is clear of the actual baked structure and other ships.
                hatch=p.copy();hatch[0]+=c[0]+(h[0]+.75)*(1 if p[0]<0 else -1);hatch[1]=row['floor'][1]
                fc=np.array([0,.85,0]);fh=np.array([.32,.8,.32])
                assert clear_segment(bsp,hatch,hatch,fc,fh),(sid,row['id'],fit,'boarding point blocked')
                assert not any(overlap((hatch+fc-fh,hatch+fc+fh),o)for o in others)
                total+=1
        print(f'PASS {sid}: {len(rows)} actual physical berths, {sum(bool(r.get("stock"))for r in rows)} initial dealership/owner hulls, {sum(len(x)for x in occupants.values())} certified fit/slot pairs',flush=True)
    assert stock==10
    print(f'PASS actual authored fleet: {stock} real initial flyable hulls, {total} fit/berth pairs, {routes} bidirectional physical sweeps, {turns} conservative rotation sweeps, {crewChecks} continuous crew/ship clearance checks')
if __name__=='__main__':main()
