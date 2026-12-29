"""Balance exceptionally empty *existing* public street parking runs.

Never resample previous occupied identities; this late additive pass uses the
actual old free slot/model envelopes, the completed static city, and all
real reserved traffic geometry. One extra parked car per roughly eight empty
stalls is a ceiling, not a citywide mandate. Busy commercial places rank ahead
of lower demand and industrial loading areas are excluded entirely.
"""
from collections import Counter,defaultdict
import hashlib,math
import numpy as np
import shapely as geo
from city.streets.network import axis,rectangle,right

def address_of(pose):
    x,z,yaw=pose
    payload=f'curb-v1/{round(x*32)}/{round(z*32)}/{round(yaw*1024)}'
    return int.from_bytes(hashlib.blake2s(payload.encode(),digest_size=4).digest(),'little')&0x7fffffff

def available(row,hour):
    if not row['away']:return True
    a,b=row['away'];return not (a<=hour<b if a<b else hour>=a or hour<b)

def empty_runs(spaces,parked,zones):
    chosen={tuple(q[0][:2]) for q in parked}
    buckets=defaultdict(list)
    for row in spaces:
        pos=geo.Point(row[0][:2]);z=zones.nearest(pos)
        if z is not None:buckets[int(z)].append(row)
    gaps=[]
    for z,rows in buckets.items():
        yaw=rows[0][0][2];u=np.array([math.sin(yaw),-math.cos(yaw)])
        rows.sort(key=lambda q:float(np.asarray(q[0][:2])@u))
        groups=[];run=[]
        for q in rows:
            if tuple(q[0][:2]) in chosen or (run and np.linalg.norm(np.asarray(q[0][:2])-run[-1][0][:2])>9.0):
                if run:groups.append(run);run=[]
                if tuple(q[0][:2]) in chosen:continue
            run.append(q)
        if run:groups.append(run)
        gaps.extend((z,r) for r in groups if len(r)>=7)
    return gaps

def fit(plan,survey,square,spaces,parked,solids,people,patrols,routes,private):
    if not plan.get('urbanDesign',{}).get('balancedCurbParking'):return [],{},[]
    road=square.road;walk=square.walk;geo.prepare(road)
    zones=geo.STRtree([p for p,t in square.parking])
    gaps=empty_runs(spaces,parked,zones)
    region=[(k,geo.box(*d['bounds'])) for k,d in plan.get('autoDistricts',{}).items()]
    # New civic walk-only premises do not generate private vehicle demand.
    # Keep all physical solids in the independent clearance tree below, but
    # do not let an unmodeled public destination erase existing adjacent
    # office/residential curb demand merely by being the nearest footprint.
    demand=[(p,t) for p,t in zip(survey.footprints.geometries,survey.tags)
            if t.get('parking_demand','ordinary')=='ordinary']
    buildings=geo.STRtree([p for p,t in demand]);tags=[t for p,t in demand]
    blocked=geo.STRtree(solids)
    from city.traffic.home_parking import _route_lines
    pedestrian_geometry=_route_lines(people,patrols)
    if people:
        xy=np.asarray(people['nodes']);e=np.asarray(people['edges'],'i4')
        a,b=xy[e[:,0]],xy[e[:,1]];delta=b-a;length=np.linalg.norm(delta,axis=1)
        side=np.stack([-delta[:,1],delta[:,0]],axis=1)/np.maximum(.001,length)[:,None]
        original=np.asarray(people.get('compactWalks',[]),'u1')
        if len(original)>len(e):raise ValueError('Invalid original public passing flags')
        # The signed stop pads are appended after compact public certification.
        # They carry no optional passing strip, exactly as PWN packing does.
        compact=np.zeros(len(e),'u1');compact[:len(original)]=original
        for bit,sign in ((1,1),(2,-1)):
            for offset,mask in ((.68,e[:,3]),(.60,compact)):
                ids=np.flatnonzero(((mask&bit)!=0)&(length>.12))
                if len(ids):
                    u,v,sh=a[ids],b[ids],side[ids]*sign*offset
                    pedestrian_geometry.extend(geo.polygons(np.stack([u,v,v+sh,u+sh],axis=1)))
    pedestrians=geo.STRtree(pedestrian_geometry)
    ordinary=[];bus=[];dock=[];special=[];exclude=[]
    # Ground paths have ordinary steering envelopes; restricted bends, public
    # crossings, local dock approaches and all coaches have added exclusion.
    for q in [*routes['flows'],*(routes.get('vehicleTrips') or {}).get('journeys',[])]:
        line=geo.LineString(q['points']);ordinary.append(line)
    for q in (routes.get('vehicleTrips') or {}).get('journeys',[]):
        line=geo.LineString(q['points'])
        from shapely.ops import substring
        dock.extend([substring(line,0,min(26,line.length)),substring(line,max(0,line.length-26),line.length)])
    for q in routes.get('busServices',[]):
        bus.append(geo.LineString(q['points']))
        exclude.extend(geo.Point(p) for p in q['stops'])
    for q in routes.get('serviceBays',[]):
        dock.extend(geo.LineString(q[k]) for k in ('arrive','depart'));exclude.append(geo.Point(q['stop']))
    for q in (routes.get('vehicleTrips') or {}).get('destinations',[]):exclude.append(geo.Point(q['point']))
    for q in routes.get('signals',[]):exclude.extend(geo.Point(h['point']) for h in q['heads'])
    # Freight loading/dispatch is not a consumer car park. Existing private
    # yard/service routes are never occupied by this additional curb pool.
    yards=[g for g,t in survey.cover if t=='yard']
    if yards:special.extend(geo.get_parts(geo.union_all(yards)))
    line_tree=geo.STRtree(ordinary);bus_tree=geo.STRtree(bus);dock_tree=geo.STRtree(dock);exclude_tree=geo.STRtree(exclude);yard_tree=geo.STRtree(special)
    def use_at(p):
        near=buildings.nearest(p)
        if near is None:return 0,'none'
        t=tags[near];d=p.distance(buildings.geometries[near])
        use=t.get('building','?')
        if use in ('industrial','warehouse','parking') or d>55:return 0,use
        floors=float(t.get('building:levels',1));base={'retail':2.8,'office':2.6,'hotel':2.5,'apartments':1.9,'villa':1.2,'bungalow':1.2,'cottage':1.1,'shack':.8}.get(use,0)
        return base+min(.9,floors*.08) if base else 0,use
    def can_fit(row):
        pose,model,_,body=row;p=geo.Point(pose[:2]);expanded=body.buffer(.12,join_style='mitre')
        if not road.covers(expanded) or expanded.dwithin(walk,.06) or blocked.query(expanded,predicate='dwithin',distance=.12).size:return False,'old physical envelope'
        if pedestrians.query(expanded,predicate='dwithin',distance=.42).size:return False,'public footway'
        if bus_tree.query(expanded,predicate='dwithin',distance=7.5).size or dock_tree.query(expanded,predicate='dwithin',distance=4.5).size or exclude_tree.query(p,predicate='dwithin',distance=26).size:return False,'signed or reserved traffic'
        if yard_tree.query(expanded,predicate='dwithin',distance=25).size:return False,'industrial access'
        u=np.array([math.sin(pose[2]),-math.cos(pose[2])])
        for k in line_tree.query(expanded,predicate='dwithin',distance=7.5):
            lane=line_tree.geometries[k];d=lane.project(p)
            if lane.distance(expanded)<1.72:return False,'travel envelope'
            if d<12 or lane.length-d<12:return False,'junction approach'
            vec=axis(lane,d);a=axis(lane,d-10);b=axis(lane,d+10)
            # Only a straight, parallel road: never extrapolate a long body
            # around an unmeasured curved corner beside a new stationary car.
            if min(abs(float(vec@u)),float(a@vec),float(b@vec))<.998:return False,'curved travel lane'
        # At least one real side of the existing sedan-sized bay must admit
        # a full door sweep and foot stance away from a post or frontage.
        corners=geo.get_coordinates(body);xy=np.asarray(pose[:2]);v=right(u)
        w=float(np.max(np.abs((corners-xy)@v)))
        from city.carports import rectangle as box
        for sign in (-1,1):
            door=box(xy+sign*v*(w+.33)+u*.32,u,v,.88,.68)
            stance=geo.Point(xy+sign*v*(w+.72)+u*.28).buffer(.40)
            if not blocked.query(door.union(stance),predicate='intersects').size:return True,''
        return False,'driver doorway'
    ranked=[]
    for zone,run in gaps:
        if len(run)<7:continue
        quota=min(3,len(run)//8+int(len(run)==7))
        for i in range(quota):
            center=(i+.5)*len(run)/quota
            # Spatial demand is the existing frontage use, not a random
            # viewport. Prefer the middle but fit a neighboring real stall.
            block=run[math.floor(i*len(run)/quota):math.floor((i+1)*len(run)/quota)]
            options=[]
            for j,row in enumerate(block):
                p=geo.Point(row[0][:2]);value,use=use_at(p)
                if value>0:options.append((-value,abs((i*len(run)/quota+j+.5)-center),tuple(row[0]),row,use))
            if options:
                options.sort(key=lambda q:q[:3]);ranked.append((-len(run)*max(-q[0] for q in options),zone,i,options))
    ranked.sort(key=lambda q:q[:3]);stats=Counter(gaps=len(gaps),candidateGroups=len(ranked))
    cap=min(68,max(1,round(len(spaces)*.02)));rows=[];views=[];added=[];seen={r['address'] for r in private};per=Counter()
    for _,zone,i,opts in ranked:
        if len(rows)>=cap:break
        for _,_,pose,row,use in opts:
            ok,why=can_fit(row)
            if not ok:stats[why]+=1;continue
            p=geo.Point(pose[:2]);body=row[3]
            if any(body.dwithin(b,4.0) for b in added):
                stats['keep neighboring vacancy']+=1;continue
            ad=address_of(pose)
            if ad in seen:raise ValueError('Duplicate fitted parking site address')
            seen.add(ad);district=next((k for k,g in region if g.covers(p)),'Original core')
            # Commercial extras are generally absent overnight; residential
            # extras may be present all day. A latent availability window is
            # resolved only when the real area enters the streaming radius.
            away=[round(19.5+(ad%160)/100,2),round(6.5+(ad%210)/100,2)] if use in ('office','retail','hotel') else []
            record=dict(kind='curb',address=ad,pose=list(map(float,pose)),model=row[1],away=away)
            rows.append(record);added.append(body);views.append(dict(**record,district=district,use=use,street=row[2],zone=zone))
            stats['additional curb cars']+=1;per[district]+=1;break
        else:stats['groups deliberately left vacant']+=1
    views.sort(key=lambda r:r['address']);rows.sort(key=lambda r:r['address'])
    stats['cap']=cap;stats['districts']=dict(sorted(per.items()))
    return rows,dict(stats),views
