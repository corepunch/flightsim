"""Read-only authored parking and native observer recipe from the exact city cook."""
import json, math, os
from pathlib import Path
from collections import defaultdict, Counter
import numpy as np
import shapely as geo
from city.traffic.destinations import connector
from city.streets.network import axis, right

def dump(output,square,spaces,parked,living,survey,plan,solids,people,patrols,fleet,fitted=()):
    road,walk=square.road,square.walk
    zone_pairs=[(k,geo.box(*d['bounds'])) for k,d in plan.get('autoDistricts',{}).items()]
    tags=survey.tags; footprints=survey.footprints
    def district(p):
        near=footprints.nearest(p);t=tags[near]
        generated=t.get('district') or t.get('addr:district')
        return next((k for k,g in zone_pairs if g.covers(p)),generated or 'Original core')
    def land_use(p):
        return tags[footprints.nearest(p)].get('building','?')
    chosen={tuple(q[0][:2]):i for i,q in enumerate(parked)}
    destinations=geo.STRtree([geo.Point(r['point']) for r in (living or {}).get('destinations',[])])
    d=defaultdict(list);zones_idx=geo.STRtree([p for p,t in square.parking])
    for pose,model,street,body in spaces:
        p=geo.Point(pose[:2]);zone=zones_idx.nearest(p);tag=square.parking[zone][1]
        d[district(p)].append({'pose':[float(x) for x in pose],'model':model,'street':street,'zone':int(zone),
                  'use':land_use(p),'selected':chosen.get(tuple(pose[:2])),'destination':bool(destinations.query(p,predicate='dwithin',distance=.2).size)})
    def longest(row):
        groups=defaultdict(list)
        for q in row:groups[q['zone']].append(q)
        gaps=[]
        for q in groups.values():
            yaw=q[0]['pose'][2];u=np.array([math.sin(yaw),-math.cos(yaw)])
            q.sort(key=lambda i:np.asarray(i['pose'][:2])@u)
            start=0
            for i,z in enumerate([*q,{'selected':0}]):
                if z['selected'] is not None:
                    if i-start>=2:
                        p=q[(i+start-1)//2];gaps.append((i-start,p['pose'],p['street'],p['zone']))
                    start=i+1
        return sorted(gaps,reverse=True)
    stats=[]
    for name,row in sorted(d.items()):
        n=len(row);occupied=sum(q['selected'] is not None for q in row)
        empties=longest(row);statistics=Counter(q['use'] for q in row)
        record=dict(district=name,spaces=n,parked=occupied,destinations=sum(q['destination'] for q in row),uses=statistics,
                    longestContiguousGap=empties[0] if empties else None,gapsAtLeastFive=sum(k>=5 for k,*_ in empties),zones=len(set(q['zone'] for q in row)))
        stats.append(record);print('PARKING BASELINE',json.dumps(record),flush=True)
    all_carports=list(survey.carports);drives=[]
    for i,drive in enumerate(survey.home_parking):
        port=next((c for c in all_carports if drive.pad.covers(geo.Point(c.center))),None)
        home=drive.site
        p=geo.Point(port.center if port else drive.pad.centroid)
        closest=min((p.distance(q[3]),k) for k,q in enumerate(parked)) if parked else (math.inf,None)
        drives.append(dict(district=home.district,use=home.use,lane=geo.get_coordinates(drive.lane).tolist(),pad=geo.get_coordinates(drive.pad).tolist(),
                           carport=port.layout() if port else None,nearestStaticMetres=closest[0],nearStaticIndex=closest[1]))
    print('PRIVATE DRIVEWAYS',len(drives),'carports',len(all_carports),'existing car bodies touching any apron',sum(q['nearestStaticMetres']<1.6 for q in drives),'curb zones',len(square.parking),flush=True)
    # Known original actor graph/drawing is never modified. The test only chooses
    # a geometrically surveyed viewer >15m from a target so normal streaming runs.
    forbidden=geo.STRtree(solids+[q[3] for q in parked])
    free_walk=walk.buffer(-.38);free_road=road.buffer(-.45);geo.prepare(free_walk);geo.prepare(free_road)
    def view(p,direction,prefer_walk=True):
        p=np.asarray(p);direction=np.asarray(direction);direction/=np.linalg.norm(direction)
        perp=right(direction);candidates=[]
        for distance in (17.,19.,21.,23.,25.):
            for lateral in (0,-2.,2.,-4.,4.,-6.,6.,-9.,9.):
                for sign in (-1,1):
                    q=p+sign*direction*distance+perp*lateral;where=geo.Point(q)
                    if not square.survey.frame.covers(where) or forbidden.query(where,predicate='dwithin',distance=.55).size:continue
                    walk_here=free_walk.covers(where)
                    if not walk_here and not free_road.covers(where):continue
                    to=p-q;ray=geo.LineString([q,q+to*.90])
                    # A shallow nearby parked car is not a hidden camera if at an
                    # ordinary eye height, but solid buildings should be avoided.
                    if footprints.query(ray,predicate='intersects').size:continue
                    values=(q.tolist(),math.atan2(to[0],-to[1]),float(distance),walk_here)
                    candidates.append((not walk_here,distance,abs(lateral),values))
        return [v for *_,v in sorted(candidates)[:18]]
    views=[]
    for j,(name,rows) in enumerate(sorted(d.items())):
        gs=longest(rows)
        if gs:_,pose,street,zone=gs[0]
        else:
            q=rows[len(rows)//2];pose,street,zone=q['pose'],q['street'],q['zone']
        yaw=pose[2];u=[math.sin(yaw),-math.cos(yaw)]
        local=[{'pose':r['pose'],'index':r['selected'],'destination':r['destination']} for r in rows if np.linalg.norm(np.asarray(r['pose'][:2])-pose[:2])<36]
        options=view(pose[:2],u)
        if not options:continue
        views.append(dict(label='public-%02d'%j,district=name,kind='public',street=street,target=pose[:2],slots=local,options=options))
    for j,name in enumerate(sorted({q['district'] for q in drives if q['carport']})):
        rows=[q for q in drives if q['district']==name and q['carport']]
        # The first covered bay in a stable spatial order, not an attractive shot.
        q=min(rows,key=lambda a:tuple(a['carport']['center']));port=q['carport'];p=port['center']
        opts=view(p,port['along'])
        if not opts:continue
        views.append(dict(label='home-%02d'%j,district=name,kind='home',target=p,options=opts,slots=[{'pose':[*p,0.],'index':None,'destination':False}]))
    # Keep baseline camera selection identical. New cars are observed, not
    # manufactured, on the same recorded public/covered target poses.
    supplemental={tuple(q['pose'][:2]):q for q in fitted if q['kind']=='curb'}
    for site in views:
        for slot in site['slots']:
            p=np.asarray(slot['pose'][:2]);q=next((x for x in fitted if x['kind']=='home' and np.linalg.norm(np.asarray(x['pose'][:2])-p)<.1),None) if site['kind']=='home' else supplemental.get(tuple(p))
            if q:slot['fitted']=q
    result=dict(fitted=list(fitted),stats=stats,spaces=[dict(district=k,**q) for k,rows in d.items() for q in rows],drives=drives,views=views)
    path=Path(os.environ['HARBOR_PARKING_AUDIT_DIR']);path.mkdir(exist_ok=True,parents=True)
    (path/'smena-parking-audit.json').write_text(json.dumps(result,separators=(',',':')))
    print('PARKING REVIEW unique public/home eye views',len(views),flush=True)


def dump_landscape(survey,trees,road,walk):
    """Keep exact physical landscape source evidence alongside the paired cook.

    This is restricted to QA; no production layout, terrain or props are changed.
    Raw WKB lets the paired validator prove where the real transport reserve was
    changed, instead of waiving the whole landscape metadata category.
    """
    def wkb(g):return geo.to_wkb(geo.normalize(g),hex=True)
    t=survey.transport
    wear=geo.union_all([p for p,k in survey.cover if k=='worn'])
    result=dict(stats=survey.landscape_stats,
        trees=sorted([list(map(float,p)) for p in trees]),
        traits=sorted([[*map(float,p),*map(float,v)] for p,v in survey.tree_traits.items()]),
        props=survey.landscape_props,wear=wkb(wear),
        parks=[wkb(p) for p in survey.public_parks],
        reserve=wkb(t.ground_reserve),cut=wkb(t.render_cut),
        # These remain unmodified here. Actual native collision packets are
        # still separately exact-hash checked by the paired validator.
        road=wkb(road),walk=wkb(walk))
    path=Path(os.environ['HARBOR_PARKING_AUDIT_DIR'])/'smena-landscape-audit.json'
    path.write_text(json.dumps(result,separators=(',',':')))
