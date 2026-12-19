"""Bind mapped signal controls to survey crossings and directed paths, in metres."""
import numpy as np
import shapely as geo

from city.streets.network import axis, right


def controlled(tags):
    return tags.get('crossing')=='traffic_signals' or tags.get('crossing:signals')=='yes'


def signal_nodes(square):
    return [(i,p,t) for i,p,t in square.survey.controls if t.get('layer','0')=='0' and
            (t.get('highway')=='traffic_signals' or controlled(t))]


def signals(square,flows,walks,obstacles):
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
    poles = []
    def support(origin,u,lateral,reach):
        options = [origin+u*d+lateral*k for d in (0,-.6,.6,-1.2,1.2,-2,2)
                   for k in np.arange(.7,reach,.35)]
        candidates = geo.points(options)
        for p in candidates[geo.contains(clear,candidates)]:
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
    entries_by_lane = []
    for lane in lanes:
        entries = {}
        for j in paint.query(lane,predicate='intersects'):
            cut = lane.intersection(paint.geometries[j])
            d = min(lane.project(geo.Point(p)) for p in geo.get_coordinates(cut))
            key = group[j]
            entries[key] = min(d,entries.get(key,np.inf))
        for j,(p,u,directed) in enumerate(anchors,len(paint.geometries)):
            if lane.distance(p)>3.6:
                continue
            d = lane.project(p)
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
                def separation(k):
                    return max(abs(da-a[k]),abs(db-b[k]))
                key = min(sorted(a.keys() & b.keys()),key=separation,default=None)
                if key is not None and separation(key)<24:
                    a[key],b[key] = min(a[key],da-5),min(b[key],db-5)
                    conflicts.add((key,i,j))

    for i,lane in enumerate(lanes):
        for key,d in sorted(entries_by_lane[i].items(),key=lambda item:item[1]):
            if d<5 or lane.length-d<3:
                continue
            stop = d-1.5
            u = axis(lane,stop)
            point = np.array(lane.interpolate(stop).coords[0])
            base = support(point,u,right(u),13)
            if base is None:
                base = support(point,u,-right(u),13)
            if base is None:
                # Leaving only part of a junction signalized would give
                # crossing streams contradictory right-of-way rules.
                unfitted.add(key)
                continue
            control = junction(key)
            blocked = {s['stage'] for s in control['stops'] if (key,i,s['flow']) in conflicts}
            stage = approach(control,base,u,blocked)
            control['stops'].append(dict(flow=i,at=round(stop,3),stage=stage))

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
            base = support(origin,u,right(u),3.6) or support(origin,u,-right(u),3.6)
            if base is not None:
                control['heads'].append(dict(point=base,travel=(-u).tolist(),stage=-1))
    for control in junctions.values():
        control.pop('axes',None)
    return [control for key,control in junctions.items() if key not in unfitted]
