"""Small actual industrial frontage offices and safe public address spurs."""
import numpy as np
import shapely as geo
from shapely.ops import substring
from city.industrial_yards import ACCESS

PROGRAMS={'container':'dispatch','tankFarm':'plantControl','siloPlant':'plantControl','freight':'dispatch','workshop':'serviceOffice'}


def sites(plan,road,walk,footprints,frame):
    """Validated existing in-map frontage, no private access or fake road."""
    yards={y['id']:y for y in plan.get('industrialYards',())}
    yard_shapes={k:geo.Polygon(y['points']) for k,y in yards.items()}
    protected=geo.union_all([p.buffer(.65) for p in yard_shapes.values()])
    used=set();result=[]
    roadwalk=road.union(walk)
    for row in plan.get('industrialServiceOffices',()):
        key=row['yard'];yard=yards.get(key);purpose=row.get('purpose')
        if key in used or yard is None or PROGRAMS.get(yard['kind'])!=purpose:
            raise ValueError(f'Invalid industrial service purpose/yard: {key}')
        used.add(key)
        bounds=geo.box(*plan['autoDistricts'][yard['district']]['bounds'])
        shape=geo.box(*row['box']);w,d=np.subtract(shape.bounds[2:],shape.bounds[:2])
        a,b,c,end=np.asarray(yard['points']);u=(b-a)/np.linalg.norm(b-a);v=(end-a)/np.linalg.norm(end-a);origin=(a+b)/2
        center=np.array(shape.centroid.coords[0]);half=np.max(abs((np.asarray(shape.exterior.coords)-center)@v))
        # Office is outside the actual parcel, beside the same named
        # frontage. Its public door can face the real sidewalk, not a
        # shortcut across the private freight access.
        env=shape.buffer(.4,join_style='mitre')
        if (min(w,d)<5 or max(w,d)>10 or not bounds.covers(env) or not frame.covers(env)
                or protected.intersects(env) or roadwalk.intersects(env)
                or shape.distance(yard_shapes[key])>5 or road.intersects(geo.shortest_line(shape,yard_shapes[key]))
                or not -3<(center-origin)@v<10
                or any(env.dwithin(p,.25) for p in footprints+[r['shape'] for r in result])):
            raise ValueError(f'Industrial service office conflicts with existing frontage: {key}')
        door=geo.Point(center-v*half);approach=geo.shortest_line(door,walk)
        path=approach.buffer(.75,cap_style='flat')
        drive=geo.LineString(yard['access']).buffer(ACCESS/2+2.35,cap_style='flat')
        if (approach.length<.05 or approach.length>6.0 or path.intersects(road) or path.intersects(drive)
                or path.intersects(protected) or any(path.intersects(p) for p in footprints)):
            raise ValueError(f'Industrial service office lacks real public approach: {key}')
        # Limit the regular building address chooser to this same-side
        # frontage, so a nearby opposite road cannot become the entrance.
        frontage=walk.intersection(geo.Point(approach.coords[-1]).buffer(8.))
        if frontage.is_empty:raise ValueError(f'No public service frontage: {key}')
        result.append(dict(yard=key,purpose=purpose,district=yard['district'],shape=shape,
                           frontage=frontage,drive=drive,parcel=yard_shapes[key],preferred=v))
    return result


def append_service_visits(graph,entries,square,blockers):
    """Append actual public office entrances after all old graph labels/IDs.

    The ordinary street graph, existing work labels, dwell anchors and
    reserved mission paths are immutable. Each tiny new connector follows
    the real authored door pavement and ends at an original through node.
    No visit dwells in the passing strip or claims an imaginary interior.
    """
    if not entries:return graph,{}
    nodes=[list(p) for p in graph['nodes']];edges=list(graph['edges']);places=list(graph['places'])
    adjacency=[0]*len(nodes);cross=set()
    for a,b,w,*_ in edges:
        adjacency[a]+=1;adjacency[b]+=1
        if w>=0:cross.update((a,b))
    typed={i for i,_ in places}
    ids=[i for i,d in enumerate(adjacency) if d>=2 and i not in cross and i not in typed]
    points=geo.points(np.asarray(nodes)[ids]);index=geo.STRtree(points)
    sidewalk=square.walk.buffer(-.38,quad_segs=2)
    visits={}
    for service,entry in entries:
        axis=getattr(entry,'centerline',None)
        if axis is None or axis.is_empty or axis.length<=.85:
            raise ValueError(f'Industrial office has no actual accessible approach: {service["yard"]}')
        end=geo.Point(axis.coords[-1]);found=None
        for distance in (1.3,.9,1.8):
            if distance>=axis.length-.1:continue
            tail=substring(axis,distance,axis.length)
            for k in sorted(index.query(end,predicate='dwithin',distance=8),key=lambda j:(points[j].distance(end),int(ids[j]))):
                target=ids[k]
                line=geo.LineString([*tail.coords,nodes[target]])
                if (line.length<.3 or not sidewalk.covers(line) or blockers.query(line,predicate='dwithin',distance=.38).size
                        or line.intersects(square.road) or line.buffer(.38).intersects(service['drive'])
                        or line.buffer(.38).intersects(service['parcel'])):continue
                coords=geo.get_coordinates(geo.segmentize(line,2.5)).round(3)
                # Reuse the exact original terminal node, never re-index it.
                reduced=[]
                for q in coords:
                    if not reduced or np.linalg.norm(q-reduced[-1])>.10:reduced.append(q)
                if len(reduced)<2:continue
                reduced[-1]=np.asarray(nodes[target])
                if min(np.linalg.norm(np.diff(np.asarray(reduced),axis=0),axis=1),default=0)<.1:continue
                actual=geo.LineString(reduced)
                if not sidewalk.covers(actual) or blockers.query(actual,predicate='dwithin',distance=.38).size:continue
                # No existing node lies at an invented duplicate start. A
                # genuine address inside the old through network is not
                # repurposed as this office destination.
                if any(index.query(geo.Point(q),predicate='dwithin',distance=.10).size for q in reduced[:-1]):continue
                found=(target,reduced);break
            if found:break
        if found is None:raise ValueError(f'No old street connection for industrial service office {service["yard"]}')
        target,reduced=found;start=len(nodes)
        nodes.extend(q.tolist() for q in reduced[:-1])
        seq=[*range(start,len(nodes)),target]
        edges.extend((min(a,b),max(a,b),-1,0) for a,b in zip(seq,seq[1:]))
        places.append((start,2));visits[service['yard']]=dict(node=start,point=nodes[start],joinedNode=target)
    return dict(graph,nodes=nodes,edges=edges,places=places),visits
