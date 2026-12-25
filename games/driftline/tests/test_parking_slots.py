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
class Clearance:
    """Broad-phase only: the existing BSP plane sweep still decides contacts."""
    def __init__(self,bsp):
        self.bsp=bsp; self.mins=np.array([b[0] for b in bsp.br]);self.maxs=np.array([b[1] for b in bsp.br])
    def free(self,a,b,low,high):
        # Same hull endpoints and anchor convention as the planar sweep oracle.
        lo,hi=np.minimum(a,b)+low,np.maximum(a,b)+high
        ids=np.flatnonzero(np.all(lo<=self.maxs,axis=1)&np.all(hi>=self.mins,axis=1))
        if not len(ids):return True
        query=object.__new__(Bsp);query.br=[self.bsp.br[i] for i in ids]
        return clear_segment(query,a,b,(low+high)*.5,(high-low)*.5)

def legal_tow(world,fit,way,angles,occupants,walks,person):
    """Check stationary turns and straight travel separately, including parked hulls and people."""
    radius=np.linalg.norm(np.maximum(abs(np.array(fit['hullMin'])),abs(np.array(fit['hullMax']))))
    turns=legs=samples=0;crossing=nose_first=0.
    for a,b,yaw,target in zip(way,way[1:],angles,angles[1:]):
        delta=math.remainder(target-yaw,2*math.pi)
        n=max(1,int(math.ceil(abs(delta)/.1)))
        for k in range(n):
            x0,x1=yaw+delta*k/n,yaw+delta*(k+1)/n
            c0,h0=bbox(fit,x0);c1,h1=bbox(fit,x1)
            sag=radius*(1-math.cos(abs(x1-x0)/2))
            lo=np.minimum(c0-h0,c1-h1)-sag;hi=np.maximum(c0+h0,c1+h1)+sag
            p=a+(b-a)*k/n;q=a+(b-a)*(k+1)/n
            if not world.free(p,q,lo,hi):return None
            envelope=np.minimum(p,q)+lo,np.maximum(p,q)+hi
            if any(overlap(envelope,other)for other in occupants):return None
            for u,v in walks:
                if max(u[1],v[1])+person[1]>=envelope[0][1] and edge_hits_box(u,v,envelope,person):return None
            samples+=1
            if abs(delta)>1e-6:turns+=1
            if np.linalg.norm(q-p)>.0001:legs+=1
            d=q-p
            if abs(d[0])>.0001:
                crossing+=abs(d[0]);heading=(x0+x1)*.5
                facing=(-math.sin(heading)*d[0]-math.cos(heading)*d[2])/math.hypot(d[0],d[2])
                if facing>.995:nose_first+=abs(d[0])
    return legs,turns,samples,crossing,nose_first

def smooth_tow(points,angles):
    """Independent continuous lift/arc oracle for the original right-angle aisle registry."""
    path=[]
    for p,y in zip(points,angles):
        if not path or np.linalg.norm(p-path[-1][0])>.0001 or abs(math.remainder(y-path[-1][1],2*math.pi))>.0001:
            path.append((p,y))
    i=2
    while i+1<len(path):
        (prev,_),(p,a),(q,b),(following,_)=path[i-2:i+2]
        u,v=p-prev,following-q;lin,lout=map(np.linalg.norm,(u,v))
        if np.linalg.norm(p-q)<.0001 and min(lin,lout)>.001:
            u=u/lin;v=v/lout
            if abs(u[1])>.999:del path[i-1];continue
            if abs(v[1])>.999:del path[i];continue
            forward=lambda yaw:np.array([-math.sin(yaw),0.,-math.cos(yaw)])
            if abs(u@v)<.001 and u@forward(a)>.999 and v@forward(b)>.999:
                arc=math.pi/2;radius=min(13*arc/(2*1.6),lin-.0001,lout-.0001)
                origin=p-radius*u+radius*v;count=math.ceil(arc/.1);curve=[]
                for k in range(count+1):
                    theta=arc*k/count;c,s=math.cos(theta),math.sin(theta);head=u*c+v*s
                    curve.append((origin+radius*(u*s-v*c),math.atan2(-head[0],-head[2])))
                path[i-1:i+1]=curve;i+=len(curve)-2
        i+=1
    return tuple(zip(*path))

def tow_certificate(world,fit,p,high,center,end_high,release,others,people,pedestrian,arriving):
    # The central aisle uses its travel bearing. Fully open bays turn directly
    # over the spot. A tight bay uses the earliest safe turning cell along its
    # lateral spur, keeping the terminal lift and gate aligned and level.
    axis=np.sign(high[0])
    for pull in range(math.ceil(abs(high[0]))+1):
        inset=high.copy();inset[0]=axis*max(0.,abs(high[0])-pull)
        if arriving:
            way=[release,end_high,center,inset,high,p];yaw=math.pi
        else:
            way=[p,high,inset,center,end_high,release];yaw=0.
        points=[way[0]];angles=[yaw]
        for i,(a,b) in enumerate(zip(way,way[1:])):
            d=b-a;length=math.hypot(d[0],d[2])
            constrained=(arriving and i>=3) or (not arriving and i<=1) or i==len(way)-2
            target=0. if constrained else (math.atan2(-d[0],-d[2]) if length>.0001 else yaw)
            if np.linalg.norm(d)<.0001 and not (arriving and i==3):continue
            if abs(math.remainder(target-yaw,2*math.pi))>1.e-6:
                points.append(a);angles.append(target)
            points.append(b);angles.append(target);yaw=target
        smooth=smooth_tow(points,angles)
        ok=legal_tow(world,fit,*smooth,others,people,pedestrian)
        if not ok:ok=legal_tow(world,fit,points,angles,others,people,pedestrian)
        if ok:
            assert ok[4]>=ok[3]*.50,(fit['id'],arriving,ok[4],ok[3],'slid instead of turning')
            return (*ok,pull)
    return None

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
        world=Clearance(bsp);rows=rule['slots'];height=rule['transferHeight'];release=np.array(rule['release']);occupants={}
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
                for arriving in (False,True):
                    proof=tow_certificate(world,fits[fit],p,high,center,end_high,release,others,people,pedestrian,arriving)
                    assert proof,(sid,row['id'],fit,arriving,'no certified nose-first turn corridor')
                    routes+=proof[0];turns+=proof[1];crewChecks+=len(people)*proof[2]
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
