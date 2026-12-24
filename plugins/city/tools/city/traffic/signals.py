"""Bind mapped signal controls to survey crossings and directed paths, in metres."""
import numpy as np
import shapely as geo

from city.streets.network import axis, right


def controlled(tags):
    return tags.get('crossing')=='traffic_signals' or tags.get('crossing:signals')=='yes'


def signal_nodes(square):
    return [(i,p,t) for i,p,t in square.survey.controls if t.get('layer','0')=='0' and
            (t.get('highway')=='traffic_signals' or controlled(t))]


def incoming_groups(lanes,candidates):
    """Combine itinerary stops that approach on the same physical lane.

    A turn may share a lane with several through trips. Compare real incoming
    paths at the earlier stop plane, not destination IDs or endpoint headings.
    Require all members to agree so chained near-neighbours cannot merge two
    genuinely distinct lanes. Each member keeps its own route station.
    """
    rows=[]
    for i,stop in sorted(candidates):
        lane=lanes[i]
        p=np.asarray(lane.interpolate(stop).coords[0])
        rows.append((i,stop,p,axis(lane,stop)))
    groups=[]
    def same(a,b):
        i,di,p,u=a; j,dj,q,v=b
        if u@v<.96:return False
        delta=q-p
        if abs(delta@right(u))>1.0 or abs(delta@u)>22:return False
        # Both itineraries must pass the same upstream location in the
        # same direction before their eventual turns diverge.
        origin=p if delta@u>=0 else q
        point=geo.Point(origin)
        for k,stop in ((i,di),(j,dj)):
            line=lanes[k]; d=line.project(point)
            if d<1.5 or abs(d-stop)>24 or line.distance(point)>1.05 or axis(line,d)@u<.95:
                return False
        return True
    for row in rows:
        cohort=next((group for group in groups if all(same(row,member) for member in group)),None)
        if cohort is None:groups.append([row])
        else:cohort.append(row)
    result=[]
    for cohort in groups:
        direction=cohort[0][3]
        # Never move a stop downstream of its existing route-specific safety
        # constraint. A single physical plane is projected back to each lane.
        _,_,origin,u=min(cohort,key=lambda x:float(x[2]@direction))
        point=geo.Point(origin)
        stops=[(i,min(stop,lanes[i].project(point)) if len(cohort)>1 else stop)
               for i,stop,_,_ in cohort]
        result.append((origin,u,stops))
    return result


def signals(square,flows,walks,obstacles,*,elevation=None):
    # A crossing can be tagged on its node, its footway, or both. Match the
    # actual paint to avoid treating every zebra near a junction as controlled.
    stripes = geo.STRtree([g for g,_ in square.crossings])
    marked = set()
    anchors = []
    streets = []
    for _,p,t in signal_nodes(square):
        if controlled(t) and len(stripes.geometries):
            j = stripes.nearest(p)
            if p.distance(stripes.geometries[j])<2:
                marked.add(j)
        if t.get('highway')=='traffic_signals':
            direction = t.get('traffic_signals:direction',t.get('direction'))
            for street,tags in square.streets:
                if street.distance(p)<.05:
                    u = axis(street,street.project(p))
                    if direction=='backward':
                        u = -u
                    directed = direction in ('forward','backward')
                    anchors.append((p,u,directed))
                    way = tags.get('oneway')
                    for sign in (1,-1):
                        if (directed and sign!=(1 if direction=='forward' else -1) or
                            way in ('yes','true','1') and sign<0 or way=='-1' and sign>0):
                            continue
                        incoming = street if sign>0 else geo.reverse(street)
                        if incoming.project(p)>2:
                            streets.append((len(anchors)-1,incoming,p))
    for _,g,t in square.survey.ways:
        if t.get('highway')=='footway' and controlled(t) and t.get('layer','0')=='0':
            for j in stripes.query(g,predicate='intersects'):
                if stripes.geometries[j].intersection(g).length>2:
                    marked.add(j)
    paint = geo.STRtree([stripes.geometries[j] for j in sorted(marked)])
    points = [g.centroid for g in paint.geometries]+[p for p,_,_ in anchors]
    # Group nearby stop positions into one junction, including split crossings
    # and islands. A pedestrian must get one continuous clearance interval.
    group = list(range(len(points)))
    def join(a,b):
        old,new = max(group[a],group[b]),min(group[a],group[b])
        if old!=new:
            group[:] = [new if i==old else i for i in group]
    if not points:
        return []
    for a,b in geo.STRtree(points).query(points,predicate='dwithin',distance=23).T:
        join(a,b)
    crossings = {}
    for i,loop in enumerate(walks):
        line = geo.LineString(loop[:len(loop)//2+1])
        hits = [j for j in paint.query(line,predicate='intersects')
                if line.intersection(paint.geometries[j]).length>2]
        if hits:
            for j in hits[1:]:
                join(hits[0],j)
            crossings[i] = hits[0],line

    # Keep supports on the sidewalk and clear of crossing paths.
    clear = square.walk.buffer(-.28)
    geo.prepare(clear)
    avoid = geo.STRtree(obstacles+[geo.LineString(loop) for loop in walks])
    # A WALK head has a physical six-centimetre square post. The marked
    # crossing is not an infinitely thin center line: preserve both +/-0.68m
    # swept strips, a .24m pedestrian body, the post's rotated half-diagonal,
    # and .02m fitting tolerance. Never put a pole in a through walk lane.
    signed_paths = geo.STRtree([line for _,line in crossings.values()])
    signed_clearance = .68 + .24 + float(np.hypot(.06,.06)) + .02
    poles = []
    def support(origin,u,lateral,reach,pedestrian=False,shifts=(0,-.6,.6,-1.2,1.2,-2,2)):
        options = [origin+u*d+lateral*k for d in shifts
                   for k in np.arange(.7,reach,.35)]
        candidates = geo.points(options)
        for p in candidates[geo.contains(clear,candidates)]:
            if pedestrian and (len(signed_paths.query(p,predicate='dwithin',distance=signed_clearance))
                               or square.road.distance(p)<.29):
                continue
            if len(avoid.query(p,predicate='dwithin',distance=.55)) or any(p.distance(q)<.8 for q in poles):
                continue
            poles.append(p)
            return list(p.coords[0])
        return None

    junctions = {}
    unfitted = set()
    def junction(key):
        if key not in junctions:
            junctions[key] = dict(stops=[],walks=[],heads=[])
        return junctions[key]

    def approach(control,base,u,blocked=()):
        # Opposing directions can run together. Skew approaches and cross
        # streets get separate greens, including multi-arm junctions.
        stages = control.setdefault('axes',[])
        for stage,axes in enumerate(stages):
            if stage not in blocked and all(abs(a@u)>.84 for a in axes):
                axes.append(u)
                break
        else:
            stage = len(stages)
            stages.append([u])
        control['heads'].append(dict(point=base,travel=u.tolist(),stage=stage))
        return stage

    lanes = [geo.LineString(flow['points']) for flow in flows]
    profiles=[]
    for flow in flows:
        h=flow.get('heights')
        p=np.asarray(flow['points'])
        profiles.append((np.r_[0,np.cumsum(np.linalg.norm(np.diff(p,axis=0),axis=1))],np.asarray(h)) if h is not None else None)
    def level(i,d):
        if profiles[i] is not None:
            marks,ys=profiles[i];return float(np.interp(d,marks,ys))
        return float(elevation(lanes[i].interpolate(d).coords[0])) if elevation is not None else 0.
    def is_ground(i,d):
        return profiles[i] is None or elevation is None or abs(level(i,d)-float(elevation(lanes[i].interpolate(d).coords[0])))<1.3
    entries_by_lane = []
    for i,lane in enumerate(lanes):
        entries = {}
        for j in paint.query(lane,predicate='intersects'):
            cut = lane.intersection(paint.geometries[j])
            d = min(lane.project(geo.Point(p)) for p in geo.get_coordinates(cut))
            if not is_ground(i,d):continue
            key = group[j]
            entries[key] = min(d,entries.get(key,np.inf))
        for j,(p,u,directed) in enumerate(anchors,len(paint.geometries)):
            if lane.distance(p)>3.6:
                continue
            d = lane.project(p)
            if not is_ground(i,d):continue
            alignment = axis(lane,d)@u
            if (alignment if directed else abs(alignment))<.8:
                continue
            key = group[j]
            # A node shared by streets represents the junction centre.
            # Where available, stop before the incoming zebra instead.
            if key not in entries or d<entries[key]-4:
                entries[key] = d
        entries_by_lane.append(entries)

    # A turning lane may encounter the other traffic stream before the
    # marked crossing. Keep both stops upstream of the conflict and never
    # schedule those two streams together, even on a shallow turn.
    conflicts = set()
    for i,lane in enumerate(lanes):
        for j,other in enumerate(lanes[:i]):
            for point in geo.get_parts(lane.intersection(other)):
                if point.geom_type!='Point':
                    continue
                a,b = entries_by_lane[i],entries_by_lane[j]
                da,db = lane.project(point),other.project(point)
                if (profiles[i] is not None or profiles[j] is not None) and abs(level(i,da)-level(j,db))>2.25:continue
                def separation(k):
                    return max(abs(da-a[k]),abs(db-b[k]))
                key = min(sorted(a.keys() & b.keys()),key=separation,default=None)
                if key is not None and separation(key)<24:
                    a[key],b[key] = min(a[key],da-5),min(b[key],db-5)
                    conflicts.add((key,i,j))

    # Reserve one physical stop head per incoming channel, then color the
    # union of the conflict constraints of all itineraries using it.
    candidates={}
    for i,lane in enumerate(lanes):
        for key,d in sorted(entries_by_lane[i].items(),key=lambda item:item[1]):
            if d>=5 and lane.length-d>=3:
                candidates.setdefault(key,[]).append((i,d-1.5))
    for key,rows in candidates.items():
        control=junction(key)
        for point,u,members in incoming_groups(lanes,rows):
            base=support(point,u,right(u),13)
            if base is None:base=support(point,u,-right(u),13)
            if base is None:
                unfitted.add(key)
                continue
            blocked={s['stage'] for s in control['stops']
                     if any((key,max(i,s['flow']),min(i,s['flow'])) in conflicts
                            for i,_ in members)}
            stage=approach(control,base,u,blocked)
            control['stops'].extend(dict(flow=i,at=round(d,3),stage=stage) for i,d in members)

    # Also serve mapped approaches outside the AI through network. The
    # player can drive side streets, including one-way entries to a junction.
    for j,line,p in streets:
        key = group[len(paint.geometries)+j]
        end = line.project(p)
        d = end
        for k in paint.query(line,predicate='intersects'):
            if group[k]==key:
                start = min(line.project(geo.Point(x)) for x in geo.get_coordinates(line.intersection(paint.geometries[k])))
                if end-20<start<d:
                    d = start
        u = axis(line,max(0,d-1))
        origin = np.array(line.interpolate(max(0,d-1)).coords[0])
        control = junctions.get(key)
        if control and any(u@h['travel']>.8 and np.linalg.norm(origin-h['point'])<24 for h in control['heads']):
            continue
        base = support(origin,u,right(u),12)
        if base is not None:
            approach(junction(key),base,u)

    for i,(j,line) in crossings.items():
        control = junction(group[j])
        control['walks'].append(i)
        for end in (line,geo.reverse(line)):
            # Start at the curb and look along the crossing for the far-side head.
            u = axis(end,0)
            curb = end.intersection(square.road)
            if curb.is_empty:
                continue
            d = min(end.project(geo.Point(p)) for p in geo.get_coordinates(curb))
            origin = np.array(end.interpolate(max(0,d-.7)).coords[0])
            base = support(origin,u,right(u),3.6,True) or support(origin,u,-right(u),3.6,True)
            if base is None:
                # A tight corner may require a short walk back on this same
                # bank. Do not stride across the road to fit a facing signal.
                base = (support(origin,u,right(u),4.3,True,(-2.6,-3.2,-3.8,-4.4))
                        or support(origin,u,-right(u),4.3,True,(-2.6,-3.2,-3.8,-4.4)))
            if base is not None:
                control['heads'].append(dict(point=base,travel=(-u).tolist(),stage=-1))
    for control in junctions.values():
        control.pop('axes',None)
    return [control for key,control in junctions.items() if key not in unfitted]
