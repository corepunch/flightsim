"""A marked ordinary crossing may meet an explicit low-speed local ramp.

Do not turn every projected road overlap into a crossing. This is only an
at-grade, one-lane local-street junction; highway/viaduct landings are excluded.
The paint is the same clipped deck-triangle geometry as the wayfinding system.
"""
from collections import Counter
import math
import numpy as np
import shapely as geo
from city.transport import CUT
from city.wayfinding import RoadProfile,triangles
from city.streets.markings import zebra

WALK_MARGIN=.38
PAINT_HALF_WIDTH=1.20
MAX_JOIN_DISTANCE=28.
MAX_DECK_RISE=.18

def _approaches(line,right,transport,flow_index,flows,solids):
    """Check actual same-level vehicle routes and visible braking approaches."""
    accepted=[]
    for i in flow_index.query(line,predicate='intersects'):
        flow=flows[i];points=np.asarray(flow['points'],float)
        edge=points[1:]-points[:-1];length=np.linalg.norm(edge,axis=1)
        if np.any(length<=.001):continue
        station=np.r_[0,np.cumsum(length)]
        route=flow_index.geometries[i]
        # All local segments intersecting this crossed lane, not another grade.
        for j in np.flatnonzero(geo.intersects(geo.linestrings(np.stack([points[:-1],points[1:]],axis=1)),line)):
            hit=geo.LineString(points[j:j+2]).intersection(line)
            if hit.geom_type!='Point':return None
            p=np.asarray(hit.coords[0]);f=float(np.clip((p-points[j])@edge[j]/(length[j]**2),0,1))
            heights=flow.get('heights')
            y=float(heights[j]*(1-f)+heights[j+1]*f) if heights is not None else float(transport.city.elevation(p))
            if abs(y-float(transport.city.elevation(p)))>.45:continue
            if abs(float(edge[j]@right/length[j]))>.50:return None
            v=flow['speed']
            for row,posted in flow.get('speedZones',[]):
                if row>j:break
                v=posted
            if v>10.05:return None
            s=station[j]+f*length[j];need=v*v/(2*2.25)+3.
            if s+1e-4<need:return None
            q=np.array(route.interpolate(s-need).coords[0])
            visible=geo.Polygon([q,*line.coords])
            if not visible.is_valid or (visible.area>.01 and solids.query(visible,predicate='intersects').size):return None
            accepted.append(dict(flow=int(i),speed=round(float(v),3),brakingSight=round(float(need),3),approach=q.round(3).tolist()))
    return accepted or None

def candidates(transport,boundary,safe,walk,road,obstacles,flows,diagnostic=None):
    """Yield physically legal perpendicular curb-to-curb paths near a disrupted footway."""
    vicinity=geo.MultiPoint(boundary).buffer(32)
    solids=geo.STRtree(obstacles)
    rejected=Counter()
    details=[]
    def reject(k,way,station,center,**extra):
        rejected[k]+=1
        details.append(dict(reason=k,way=way['name'],station=round(float(station),3),center=np.asarray(center).round(3).tolist(),**extra))
    flow_index=geo.STRtree([geo.LineString(f['points']) for f in flows])
    for way,rows in transport.ways:
        if way['lanes']!=1 or way.get('trafficDirection','both') not in ('forward','backward') or way.get('speed',20)>10:continue
        joins=way.get('joins',{})
        for end in ('start','end'):
            join=joins.get(end,{})
            if 'street' not in join:continue
            profile=RoadProfile(way,rows,[s for s in transport.spans if s.owner==way['name']])
            length=min(MAX_JOIN_DISTANCE,profile.length-3)
            if length<3:continue
            for d in np.arange(3.,length+.001,.5):
                s=float(d if end=='start' else profile.length-d)
                if profile.mode(s)!=CUT or profile.mode(s-1.25)!=CUT or profile.mode(s+1.25)!=CUT:continue
                center=profile.sample(s);c=center[:2];right=center[3:5];half=way['width']*center[5]/2
                if not vicinity.covers(geo.Point(c)):continue
                # Both stripe ends and each real deck edge must be flush
                # with terrain; no cliff, retaining wall or high deck rail.
                grade=[]
                for station in (s-1.25,s,s+1.25):
                    row=profile.sample(station)
                    for lateral in (-1,0,1):
                        p=row[:2]+row[3:5]*way['width']*row[5]*.5*lateral
                        grade.append(float(row[2]-transport.city.elevation(p)))
                if max(map(abs,grade))>MAX_DECK_RISE:reject('not_at_grade',way,s,c,rise=max(map(abs,grade)));continue
                if float(profile.sample(s-1.25)[3:5]@profile.sample(s+1.25)[3:5])<.95:
                    reject('sharp_curve',way,s,c);continue
                # Sightline through the actual approachable lane, excluding
                # fixtures/buildings that obscure a low-speed driver or curb.
                inbound=s if way['trafficDirection']=='forward' else profile.length-s
                approach=min(way.get('speed',10)**2/(2*2.25)+3,inbound)
                step=-1 if way['trafficDirection']=='forward' else 1
                sight=geo.LineString([profile.sample(s+step*t)[:2] for t in np.linspace(0,approach,9)]).buffer(1.0,cap_style='flat')
                if solids.query(sight,predicate='intersects').size:reject('sightline',way,s,c);continue
                # Curb endpoints are inside the actual old safe walking area
                # on each side, not at an arbitrary point on the road edge.
                endpoint=[]
                for sign in (-1,1):
                    q=None
                    for extra in np.arange(.50,4.01,.15):
                        pos=np.round(c+right*(half+extra)*sign,3)
                        if safe.covers(geo.Point(pos)):
                            q=pos.tolist();break
                    if q is None:break
                    endpoint.append(q)
                if len(endpoint)!=2:reject('missing_curb',way,s,c,half=half,endpoints=endpoint);continue
                line=geo.LineString(endpoint)
                corridor=line.buffer(WALK_MARGIN,cap_style='flat')
                deck_part=corridor.intersection(profile.cover)
                outside=corridor.difference(profile.cover.buffer(.012))
                # Both curb approaches must be real pavement. A crossing
                # cannot extend over another roadway or any physical obstacle.
                if (line.length>way['width']+8 or deck_part.area<way['width']*.50 or
                    not walk.buffer(.003).covers(outside) or road.intersection(outside).area>.005 or
                    solids.query(corridor,predicate='intersects').size):
                    reject('curb_or_road_conflict',way,s,c,outsideWalk=outside.difference(walk.buffer(.003)).area,outsideRoad=road.intersection(outside).area,blockers=int(solids.query(corridor,predicate='intersects').size),endpoints=endpoint);continue
                approaches=_approaches(line,right,transport,flow_index,flows,solids)
                if approaches is None:reject('actual_vehicle_approach',way,s,c,endpoints=endpoint);continue
                # A perpendicular full-width visible zebra in the real deck.
                paint_area=line.buffer(PAINT_HALF_WIDTH,cap_style='flat').intersection(profile.cover)
                if paint_area.area<way['width']*1.6:reject('paint_width',way,s,c);continue
                paint=[]
                for stripe in zebra(paint_area,right):
                    for polygon in geo.get_parts(stripe):
                        if polygon.geom_type!='Polygon' or polygon.area<1e-6:continue
                        for piece in triangles(polygon):
                            for clipped in profile.clip_paint(piece):paint.extend(clipped)
                if not paint or len(paint)>1536:reject('paint_geometry',way,s,c);continue
                yield dict(way=way['name'],join=join['street'],station=round(s,3),
                           endpoints=endpoint,width=float(half*2),maxDeckRise=round(max(map(abs,grade)),4),
                           sightline=round(float(approach),3),center=c.round(3).tolist(),actualApproaches=approaches,vertices=paint)
    if diagnostic is not None:diagnostic.update(rejections=dict(rejected),details=details)
    # This generator intentionally does not create fallback crossings on
    # other transport modes when the physical local curb constraints fail.

def fit(transport,boundary,roots,nodes,safe,walk,road,obstacles,flows,physical_path,diagnostic=None):
    """Find a genuine local ramp crossing connecting two original components."""
    if transport is None:return None
    best=None
    feasible=[]
    existing={tuple(map(float,p)) for p in nodes}
    for crossing in candidates(transport,[nodes[i] for i in boundary],safe,walk,road,obstacles,flows,diagnostic):
        if any(tuple(map(float,p)) in existing for p in crossing['endpoints']):continue
        a,b=crossing['endpoints'];a_group=sorted(boundary,key=lambda i:(math.dist(a,nodes[i]),i));b_group=sorted(boundary,key=lambda i:(math.dist(b,nodes[i]),i))
        paths_a=[];paths_b=[]
        for point,ordered,paths in ((a,a_group,paths_a),(b,b_group,paths_b)):
            for i in ordered:
                # The curb gets its own appended node. Existing safe resident
                # origins are never recast as crossing-gated curb endpoints.
                distance=math.dist(nodes[i],point)
                if distance>32:break
                if distance<.05:continue
                p=physical_path(nodes[i],point,safe,obstacles)
                if p:paths.append((geo.LineString(p).length,i,p))
        feasible.append(dict(center=crossing['center'],endpoints=crossing['endpoints'],connectedA=[int(i) for _,i,_ in paths_a],connectedB=[int(i) for _,i,_ in paths_b]))
        for da,u,pa in paths_a:
            for db,v,pb in paths_b:
                if roots[u]==roots[v]:continue
                score=da+db+geo.LineString(crossing['endpoints']).length
                item=(score,u,v,pa,pb,crossing)
                if best is None or (score,u,v)<(best[0],best[1],best[2]):best=item
    if diagnostic is not None:diagnostic['physicalCandidates']=feasible
    return best
