"""Short, open-ended living boundaries on actual private villa parcels.

Fit after the existing city activity, carports, shore and courts. The old
road graph, public walk, property access, fixture identities and planting
are immutable; new shrubs use their existing native collision envelope.
"""
from collections import Counter
import math

import numpy as np
import shapely as geo

from city.decorations import catalog, prop_outline, entity_rng
from city.landscape import (BUSH_HALF, BUSH_HEIGHT, TREE_RADIUS, PALM_RADIUS,
                            foliage_outline, tree_trait)

# Keep the entire optional pilot within the measured 13-house footprint.
MAX_HOMES=13


def fixture_envelope(row, records):
    p=geo.Point(row['point']);scale=row.get('scale',1.)
    if row['kind']=='bush':return foliage_outline(row)
    if row['kind']=='tree':return p.buffer(TREE_RADIUS[row.get('variant',0)]*scale)
    if row['kind']=='palm':
        code=row.get('variant',0);radius=PALM_RADIUS[code-1] if code else max(PALM_RADIUS)
        return p.buffer(radius*scale)
    if row['kind']=='parasol':return p.buffer(1.70*scale)
    try:return prop_outline(row,records)
    except KeyError:return p.buffer(.8*scale)


def edge_frame(site):
    a,b=np.asarray(site.shape.exterior.coords[:2],float);length=np.linalg.norm(b-a)
    if length<14:return None
    u=(b-a)/length;out=np.array([u[1],-u[0]])
    # The generator's accepted private parcel, not an extrapolation to the
    # curb or the neighboring vacant lawn, is the property-edge authority.
    offset=float(np.max((geo.get_coordinates(site.parcel)-a)@out))
    if offset<2.1:return None
    return a,u,out,length,offset


def furnish(plan,survey,road,walk,city,trees,fixtures,obstacles,spaces,people,patrols):
    limits=plan.get('urbanDesign',{}).get('privateEdgeHedges',{})
    if not limits:return [],[],{}
    if (not isinstance(limits,dict) or any(name not in plan.get('autoDistricts',{}) or type(cap) is not int or not 1<=cap<=20
                                           for name,cap in limits.items()) or sum(limits.values())>40):
        raise ValueError('Invalid private-edge planting district limits')
    records=catalog();stats=Counter();chosen=[];meta=[];occupied=[];by_zone=Counter()
    grass=geo.union_all([g for g,k in survey.cover if k=='grass']);geo.prepare(grass)
    water=geo.union_all([g for g,k in survey.cover if k=='water']);geo.prepare(water)
    transport=getattr(survey,'transport',None)
    old=[*obstacles,*survey.footprints.geometries,*getattr(survey,'public_parks',[]),
         *[g.buffer(.50) for g in getattr(survey,'entrance_paths',[])],
         *[p.buffer(1.80) for p in survey.doors.geometries],
         *[g.buffer(.60) for g in getattr(survey,'private_driveways',[])],
         *[row[3] for row in spaces],*[c.roof for c in getattr(survey,'carports',[])]]
    if transport:old.append(transport.ground_reserve)
    traits=getattr(survey,'tree_traits',{})
    for p in trees:
        _,scale,model=tree_trait(traits,p);old.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale))
    old.extend(fixture_envelope(row,records) for row in fixtures)
    index=geo.STRtree([g for g in old if not g.is_empty])
    # Preserve the already-proven real graph, dwell approaches and both
    # directions of ordinary patrols. A hedge is not a new pedestrian route.
    paths=[geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2]
    if people:
        nodes=np.asarray(people['nodes']);links=np.asarray(people['edges'],dtype=int)
        if len(links):paths.extend(geo.linestrings(nodes[links[:,:2]]))
        if len(nodes):paths.extend(geo.points(nodes))
        paths.extend(geo.LineString([nodes[int(q[0])],q[2:4]]) for q in people.get('dwell',[]))
    path_index=geo.STRtree(paths)
    sites=[]
    for site in getattr(survey,'infill_sites',[]):
        if site.use!='villa' or site.district not in limits:continue
        rng=entity_rng(plan,'private-edge-hedge',site.district,site.shape.normalize().wkb_hex)
        rank=rng.random();stats['eligible villas']+=1
        if rank>.62:stats['open by design']+=1;continue
        sites.append((rank,site.shape.normalize().wkb_hex,site,rng))
    for _,_,site,rng in sorted(sites,key=lambda q:q[:2]):
        zone=site.district
        if by_zone[zone]>=limits[zone]:stats['district cap']+=1;continue
        frame=edge_frame(site)
        if frame is None:stats['front edge too short']+=1;continue
        a,u,out,length,offset=frame
        yaw=math.atan2(out[0],out[1]);variant=rng.choice((0,1,2))
        # Same species within a bed, mild size variation; the original
        # Scener near/far envelopes determine every center spacing.
        scales=[rng.uniform(.82,.96) for _ in range(5)]
        halves=np.asarray(BUSH_HALF[variant])*np.asarray(scales)[:,None]
        side=[0,1];rng.shuffle(side)
        area=site.parcel.intersection(grass);geo.prepare(area)
        accepted=None
        # Never span across the address centre, never form a complete fence.
        # Select one full open-ended run, not disconnected failed fragments.
        for flank in side:
            for count in (5,4,3):
                widths=halves[:count,0]
                span=2*sum(widths)+.12*(count-1)
                if span>min(length*.45,7.2):continue
                station=length*(.20 if flank==0 else .80)-span*.5
                if station<-.35 or station+span>length+.35:continue
                position=station
                for inset in (.34,.49):
                    run=[];hulls=[]
                    for i in range(count):
                        w,d=halves[i]
                        at=a+(position+w)*u+(offset-inset-d)*out
                        row=dict(kind='bush',model='bush',point=list(at),yaw=yaw,scale=scales[i],variant=variant,
                                 district=zone,domain='private-hedge')
                        hull=foliage_outline(row)
                        # Complete measured bush footprint fits the grass and
                        # parcel, nowhere near public walking or vehicle lanes.
                        if (not area.covers(hull.buffer(.25,quad_segs=3)) or not survey.frame.covers(hull)
                                or site.parcel.boundary.distance(hull)>.65 or road.dwithin(hull,.80)
                                or walk.dwithin(hull,.72) or walk.distance(hull)>8.5 or water.intersects(hull)
                                or index.query(hull,predicate='dwithin',distance=.28).size
                                or path_index.query(hull,predicate='dwithin',distance=1.20).size
                                or any(q.dwithin(hull,.3) for q in occupied)):
                            break
                        heights=city.elevation(geo.get_coordinates(hull.exterior))
                        if np.ptp(heights)>.21:break
                        run.append(row);hulls.append(hull);position+=2*w+.12
                    if len(run)==count:
                        # One coherent low line follows the actual property edge.
                        grade=np.asarray(city.elevation(np.array([r['point'] for r in run])))
                        if np.ptp(grade)<=.42 and all(hulls[i].distance(hulls[i+1])>.075 for i in range(len(hulls)-1)):
                            accepted=(run,hulls,flank,span);break
                    position=station
                if accepted:break
            if accepted:break
        if not accepted:stats['no complete clear fit']+=1;continue
        if len(meta)>=MAX_HOMES:stats['city cap']+=1;continue
        run,hulls,flank,span=accepted
        chosen.extend(run);occupied.extend(hulls);by_zone[zone]+=1
        center=np.mean([r['point'] for r in run],axis=0)
        meta.append(dict(district=zone,home=list(site.shape.centroid.coords[0]),front=[list(a),list(a+length*u)],
            outward=list(out),side=flank,centers=[r['point'] for r in run],scale=[r['scale'] for r in run],
            variant=variant,yaw=yaw,length=round(float(span),3),center=list(center),
            height=round(max(BUSH_HEIGHT[variant]*r['scale'] for r in run),3)))
    stats['fitted homes']=len(meta);stats['new shrubs']=len(chosen)
    return chosen,meta,{'counts':dict(stats),'districts':dict(by_zone)}
