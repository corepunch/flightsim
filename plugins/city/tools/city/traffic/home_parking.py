"""Occupied residential parking on the city's existing fitted driveways.

No new asphalt, roads, garage or obstacles are authored. Public curb occupancy,
commuter/service bays, pedestrian graph and all previous parking slots stay
unchanged. A home has at most one latent car; some houses are carless and
some cars are away during a deterministic weekday window. The runtime samples
the window only on ordinary stream admission, never deletes a visible car.
"""
from collections import Counter
from shapely.ops import nearest_points
import hashlib,math
import numpy as np
import shapely as geo
from city.carports import rectangle as box,POST_HALF
from city.streets.network import right,rectangle
from city.buildings.compiler import building_seed

MODEL_GROUPS={
    'villa':('regent','marlin','sirocco','estero','coral','sierra','bahia','cayo'),
    'bungalow':('pico','cayo','coral','regent','bahia','sirocco'),
}

def _rng(address,seed):
    # A stable parcel, not order of lots, a test observer or a chosen screenshot.
    return int.from_bytes(hashlib.blake2s(f'{address}/{seed}/resident-car-v1'.encode(),digest_size=8).digest(),'little')

def _route_lines(graph,patrol):
    rows=[geo.LineString(q[:len(q)//2+1]) for q in patrol if len(q)>=2]
    if graph:
        xy=np.asarray(graph['nodes'],'f8');edges=np.asarray(graph['edges'],'i4')
        if len(edges):rows.extend(geo.linestrings(xy[edges[:,:2]]))
        rows.extend(geo.LineString([xy[int(q[0])],q[2:4]]) for q in graph.get('dwell',[]))
    return rows

def available(row,hour):
    window=row.get('away',())
    return not window or not (window[0]<=hour<window[1])

def fit(plan,survey,road,walk,city,solids,people,patrol,fleet):
    if not plan.get('urbanDesign',{}).get('residentialParking'):return [],{},[]
    ports=list(getattr(survey,'carports',[]));driveways=list(getattr(survey,'home_parking',[]))
    all_roofs={q.roof.wkb for q in ports}
    blocked=[g for g in solids if g.wkb not in all_roofs]
    blocked.extend(box(np.asarray(p),np.asarray(q.along),right(np.asarray(q.along)),POST_HALF,POST_HALF)
                   for q in ports for p in q.posts)
    # Water/other plot uses, home entrances, actual final props, parked public
    # bodies and porch supports. A carport roof is over our car, not a wall.
    blocked.extend(geo.get_parts(geo.union_all([g for g,k in survey.cover if k in ('water','sand')])))
    static=geo.STRtree(blocked)
    routes=geo.STRtree(_route_lines(people,patrol))
    model_table={m['id']:m for m in fleet};stats=Counter();audit=[];rows=[];addresses=set();bodies=[]
    accepted_windows=Counter()
    for drive in driveways:
        site=drive.site;address=building_seed(site.shape);seed=_rng(address,plan['seed']);stats['driveways']+=1
        stats['covered driveways' if any(drive.pad.covers(geo.Point(c.center)) for c in ports) else 'uncovered driveways']+=1
        if address in addresses:raise ValueError('Duplicate stable private home parking address')
        addresses.add(address)
        port=next((q for q in ports if drive.pad.covers(geo.Point(q.center))),None)
        # Ownership is sampled independently of fit. It never uses the camera
        # or the list's ordinal. Some covered aprons really remain empty.
        if (seed>>8)%100 >= (82 if site.use=='villa' else 70):
            stats['no owned vehicle']+=1
            continue
        model_ids=list(MODEL_GROUPS.get(site.use,()))
        if not model_ids:stats['unsupported property use']+=1;continue
        model_ids=model_ids[seed%len(model_ids):]+model_ids[:seed%len(model_ids)]
        start,end=np.asarray(drive.lane.coords);inward=(end-start)/np.linalg.norm(end-start);u=-inward;v=right(u)
        local=road.intersection(drive.lane.buffer(10))
        lane=local.union(drive.lane.buffer(1.65,cap_style='flat')).buffer(.012);geo.prepare(lane)
        why='body or clearance';chosen=None
        for model_id in model_ids:
            m=model_table.get(model_id)
            if not m:continue
            w,l=np.asarray(m['halfSize']);half=np.array([w+.12,l+.12])
            centers=[np.asarray(port.center)] if port else [end-inward*(l+.30+move) for move in (.0,.30,.60)]
            for p in centers:
                body=rectangle(p,u,half)
                # The stationary vehicle never consumes even a piece of
                # public sidewalk or a previous ordinary resident route.
                if not drive.pad.buffer(.002).covers(body) or body.dwithin(walk,.18) or body.dwithin(road,.18):
                    why='reserved sidewalk or apron bounds';continue
                if static.query(body,predicate='dwithin',distance=.06).size or routes.query(body,predicate='dwithin',distance=1.12).size or any(body.dwithin(b,.54) for b in bodies):
                    why='existing fixture or public walking route';continue
                if any(c is not port and body.dwithin(c.roof,.12) for c in ports):
                    why='other canopy';continue
                # Player can leave nose-first using the original continuous
                # service lane. Its full engine-sized rectangular sweep,
                # not just the axle, reaches the real roadway.
                mouth=start+u*(l+.20)
                if (mouth-p)@u<.1:why='no outbound straight path';continue
                contact=road.intersection(geo.LineString([p,mouth]))
                if contact.is_empty:why='no physical road contact';continue
                road_edge=np.asarray(nearest_points(geo.Point(p),contact)[1].coords[0])
                if (mouth-road_edge)@u<.1:why='no physical road access';continue
                swept=geo.union_all([body,rectangle(mouth,u,half)]).convex_hull
                if not lane.covers(swept) or static.query(swept,predicate='dwithin',distance=.03).size or any(swept.dwithin(b,.25) for b in bodies):
                    why='outbound curb-cut or existing car clearance';continue
                if any(c is not port and swept.intersects(c.roof) for c in ports):
                    why='other canopy ingress';continue
                if any(not q.pad.equals(drive.pad) and swept.dwithin(q.pad,.15) for q in driveways):
                    why='other private approach';continue
                # Validate actual terrain under the car and full rolling lane.
                grid=[p+x*u*l+y*v*w for x in np.linspace(-1.,1.,7) for y in (-1.,0.,1.)]
                heights=np.asarray(city.elevation(np.array(grid)))
                if not np.isfinite(heights).all() or np.ptp(heights)>.48:
                    why='parked ground slope';continue
                lane_points=np.linspace(p,mouth,max(3,math.ceil(np.linalg.norm(mouth-p)/.25)+1))
                bed=np.asarray(city.elevation(lane_points));steps=np.linalg.norm(np.diff(lane_points,axis=0),axis=1)
                if not np.isfinite(bed).all() or np.max(np.abs(np.diff(bed))/steps)>.16:
                    why='driveway grade';continue
                if port and (not port.roof.covers(body) or port.soffit-heights.max()<float(m['height'])+.28):
                    why='canopy headroom';continue
                # Door and foot access on at least one side. Preserve the
                # ordinary path, not an imaginary door inside a pillar.
                choices=[]
                for sign in (-1.,1.):
                    stance=p+v*sign*(w+.72)+u*.28
                    door=box(p+sign*v*(w+.33)+u*.32,u,v,.88,.68)
                    if static.query(door,predicate='intersects').size or any(door.dwithin(b,.12) for b in bodies):continue
                    # A footpath can bend around the actual open shelter
                    # posts, not step through them on a straight diagonal.
                    for lateral in (w+.72,w+1.10,w+1.55,w+1.90):
                        shoulder=p+sign*v*lateral+u*.28
                        for ahead in (.75,1.25,1.70):
                            outer=p+sign*v*lateral+u*(l+ahead)
                            front=p+u*(l+ahead)
                            exit_point=front+u*max(0.,float((start-front)@u)-.75)
                            foot=geo.LineString([stance,shoulder,outer,front,exit_point]).buffer(.40,cap_style='round')
                            if static.query(foot,predicate='intersects').size or any(foot.dwithin(b,.12) for b in bodies):continue
                            if not survey.frame.covers(foot) or foot.intersects(body):continue
                            choices.append((stance.tolist(),sign,[stance.tolist(),shoulder.tolist(),outer.tolist(),front.tolist(),exit_point.tolist()]));break
                        if choices and choices[-1][1]==sign:break
                if not choices:why='driver door and foot approach';continue
                # A daytime-away window means only that this household's
                # parked car is unavailable to the distant streaming pool.
                # It is never a fake visible departure, passenger or trip.
                away=[] if (seed>>18)%100 < 52 else [round(7.+((seed>>26)%200)/100,2),round(16.+((seed>>35)%380)/100,2)]
                row=dict(kind="home",address=address,pose=[float(p[0]),float(p[1]),math.atan2(u[0],-u[1])],model=model_id,away=away)
                # A driver can wait for a live road gap without occupying
                # any public pavement. Record the last clear body centre on
                # the existing straight lane before the first public surface.
                staged=p.copy()
                for q in np.linspace(p,mouth,max(3,math.ceil(np.linalg.norm(mouth-p)/.12)+1)):
                    trial=rectangle(q,u,half)
                    if trial.dwithin(walk,.18) or trial.dwithin(road,.18):break
                    staged=q.copy()
                witness=dict(**row,district=site.district,use=site.use,covered=bool(port),access=[start.tolist(),p.tolist(),mouth.tolist()],staging=staged.tolist(),roadEdge=road_edge.tolist(),door=choices[0][0],doorPath=choices[0][2],maxSlope=float(np.max(np.abs(np.diff(bed))/steps)))
                chosen=(row,witness,body);break
            if chosen:break
        if chosen:
            row,witness,body=chosen;rows.append(row);audit.append(witness);bodies.append(body);stats['fitted owner vehicles']+=1
            for key,hr in (('noon',12),('midnight',0)):
                if available(row,hr):accepted_windows[(site.district,key)]+=1;stats[key+' occupied']+=1
        else:stats[why]+=1
    rows.sort(key=lambda q:q['address']);audit.sort(key=lambda q:q['address'])
    stats['districtTimes']=[dict(district=k,time=t,occupied=v) for (k,t),v in sorted(accepted_windows.items())]
    return rows,dict(stats),audit
