"""Cook a destination-based pedestrian network from the same clear walk geometry.

Legacy short walk slots keep their campaign IDs; here they supply actual
footway geometry. Join overlapping/clipped paths only across legal pavement,
and retain each zebra traversal as one signal-gated edge.
"""
from collections import Counter, defaultdict
from math import hypot
from shapely.ops import substring
import numpy as np
import shapely as geo
from city.traffic.routes import continuous

PLACE_KINDS = ('home','shop','work','park','transit')
HOME = {'apartments','villa','bungalow','cottage','shack','residential'}

def pedestrian_network(square,walks,obstacles,controls,stations=(),reserved_walks=()):
    nodes,edges,keys = [],{},{}
    sidewalks = continuous(square.walk).buffer(-.38,quad_segs=2)
    geo.prepare(sidewalks)
    blockers = geo.STRtree(obstacles)
    road = continuous(square.road)
    geo.prepare(road)
    def node(point):
        x,z = map(float,point)
        key=(round(x*10),round(z*10))
        if key not in keys:
            keys[key]=len(nodes); nodes.append([round(x,3),round(z,3)])
        return keys[key]
    def edge(a,b,walk=-1):
        if a==b: return
        key=(min(a,b),max(a,b))
        if key not in edges or walk>=0:
            edges[key]=walk
    signalled={i for c in controls for i in c['walks']}
    ordinary=set()
    for i,walk in enumerate(walks):
        path=walk[:len(walk)//2+1]
        if len(path)<2: continue
        line=geo.LineString(path)
        # Crossings retain sampled geometry and controller through legacy ID.
        if i in signalled or line.intersection(road).length>1.5:
            a,b=node(path[0]),node(path[-1])
            ordinary.update((a,b));edge(a,b,i)
            continue
        ids=[node(p) for p in path]
        ordinary.update(ids)
        for a,b in zip(ids,ids[1:]): edge(a,b)
    # Legacy patrol slots intentionally omit small clipped fragments and
    # do not describe the whole connected sidewalk. Supplement the living
    # graph from the actual surveyed ground footway axes, without changing
    # any legacy patrol/crossing ID. Include short safe fragments.
    raw=geo.STRtree([geo.LineString([nodes[a],nodes[b]]) for (a,b),w in edges.items() if w<0])
    extra=[]
    axes=[g for _,g,t in square.survey.ways if t.get('highway')=='footway'
          and t.get('footway')=='sidewalk' and t.get('layer','0')=='0'
          and t.get('foot',t.get('access')) not in ('no','private')]
    axes+=list(getattr(square.survey,'pedestrian_axes',()))
    for axis in axes:
        if axis.is_empty:continue
        route=axis.intersection(sidewalks).difference(road)
        near=blockers.query(route,predicate='dwithin',distance=.38)
        if len(near):route=route.difference(geo.union_all(geo.buffer(blockers.geometries[near],.381)))
        for part in geo.get_parts(route):
            if part.geom_type!='LineString' or part.length<.28:continue
            pts=geo.get_coordinates(geo.segmentize(part.simplify(.025),2.5)).round(3)
            extra.extend(zip(pts[:-1],pts[1:]))
    if extra:
        segments=geo.linestrings(np.asarray(extra))
        # Keep existing ordinary edges wherever they already describe the
        # same footway, rather than duplicate every long street centerline.
        mid=geo.line_interpolate_point(segments,.5,normalized=True)
        has_raw=raw.query(mid,predicate='dwithin',distance=.18)
        missing=np.ones(len(segments),dtype=bool);missing[has_raw[0]]=False
        valid=geo.covers(sidewalks,segments)&~geo.intersects(road,segments)&missing
        hit=blockers.query(segments,predicate='dwithin',distance=.38);valid[hit[0]]=False
        added=0
        for a,b in np.asarray(extra)[valid]:
            u,v=node(a),node(b)
            if u==v:continue
            actual=geo.LineString([nodes[u],nodes[v]])
            if not sidewalks.covers(actual) or blockers.query(actual,predicate='dwithin',distance=.38).size:continue
            ordinary.update((u,v));edge(u,v);added+=1
        print('PWN supplemental clear footway segments',added,'of',len(extra),flush=True)

    # The same long centreline supplied overlapping patrols. Noding by
    # proximity joins these samples and the actual kerb-side intersections.
    # Do not connect opposite sides of a carriageway to save walking distance.
    order=np.array(sorted(ordinary),dtype=int)
    coords=np.array(nodes,dtype=float)
    points=geo.points(coords[order])
    index=geo.STRtree(points)
    pairs=index.query(points,predicate='dwithin',distance=5.8)
    pairs=pairs[:,pairs[0]<pairs[1]]
    delta=coords[order[pairs[1]]]-coords[order[pairs[0]]]
    distance=np.linalg.norm(delta,axis=1)
    # A bounded sparse visibility graph: nearest join in each 45° sector.
    # Reserve both directions, so a curved path is equally traversable back.
    directions=((np.arctan2(delta[:,1],delta[:,0])+np.pi)/(np.pi/4)).astype(int)%8
    best={}
    for j in np.argsort(distance):
        a,b=map(int,pairs[:,j]); u=int(directions[j]); d=float(distance[j])
        if d<.035 or (int(order[a]),int(order[b])) in edges: continue
        if (a,u) not in best: best[a,u]=j
        if (b,(u+4)%8) not in best: best[b,(u+4)%8]=j
    selected=np.array(sorted(set(best.values())),dtype=int)
    if len(selected):
        ca,cb=order[pairs[:,selected]]
        links=geo.linestrings(np.stack([coords[ca],coords[cb]],axis=1))
        clear=geo.covers(sidewalks,links)
        hit=blockers.query(links,predicate='dwithin',distance=.38)
        clear[hit[0]]=False
        for a,b in zip(ca[clear],cb[clear]): edge(int(a),int(b))

    # Centreline clipping splits a route at street furniture. A nearest
    # sector join can still choose a sample from the same clipped piece.
    # Join different components deliberately, trying a short verified bend
    # around a single obstruction if the straight link is unavailable.
    roots=list(range(len(nodes)))
    def find(a):
        while roots[a]!=a: roots[a]=roots[roots[a]];a=roots[a]
        return a
    def merge(a,b):
        x,y=find(a),find(b)
        if x!=y: roots[y]=x
    for a,b in edges: merge(a,b)
    groups=Counter(find(i) for i in order)
    largest=max(groups.values(),default=0)
    small=np.array([i for i in range(len(order)) if groups[find(int(order[i]))]<largest],dtype=int)
    near=index.query(points[small],predicate='dwithin',distance=9.0)
    between={}
    for i,j in zip(small[near[0]],near[1]):
        a,b=int(order[i]),int(order[j]);x,y=find(a),find(b)
        if x==y: continue
        key=min(x,y),max(x,y);d=float(np.linalg.norm(coords[a]-coords[b]))
        values=between.setdefault(key,[])
        if (d,a,b) in values or (d,b,a) in values: continue
        if len(values)<4 or d<values[-1][0]:
            values.append((d,a,b));values.sort();del values[4:]
    made=0
    for group in sorted(between,key=lambda k:between[k][0][0]):
        for d,a,b in between[group]:
            if find(a)==find(b): break
            u,v=coords[a],coords[b]
            direct=geo.LineString([u,v])
            def clear(line):
                return sidewalks.covers(line) and not blockers.query(line,predicate='dwithin',distance=.38).size
            if clear(direct):
                edge(a,b);merge(a,b);made+=1;break
            if d<.3: continue
            delta=v-u;direction=delta/d;normal=np.array([-direction[1],direction[0]])
            bends=None
            # Fit the shoulder to the actual expanded blocker, not a
            # fixed offset (a .65m bend cannot fit a 2m sidewalk).
            near=blockers.query(direct,predicate='dwithin',distance=.38)
            if len(near):
                expanded=geo.buffer(blockers.geometries[near],.39,quad_segs=8)
                shape=geo.get_coordinates(expanded)-u
                along=shape@direction;side=shape@normal
                lo=max(0.,float(along.min())-.015);hi=min(d,float(along.max())+.015)
                for lateral in sorted((float(side.min())-.015,float(side.max())+.015),key=abs):
                    q=u+direction*lo+normal*lateral;r=u+direction*hi+normal*lateral
                    if clear(geo.LineString([u,q,r,v])):bends=(q,r);break
            # Preserve the old wide bend when already accepted; its
            # native contract is unchanged. No new blind narrow offsets.
            if bends is None:
                mid=(u+v)/2
                for width in (.65,1.05,1.45,1.95):
                    for sign in (-1,1):
                        q=mid+sign*width*normal
                        if clear(geo.LineString([u,q,v])):bends=(q,);break
                    if bends is not None:break
            if bends is not None:
                chain=[a,*[node(q) for q in bends],b]
                while len(roots)<len(nodes):roots.append(len(roots))
                if not clear(geo.LineString([nodes[m] for m in chain])):continue
                for x,y in zip(chain,chain[1:]):edge(x,y);merge(x,y)
                made+=1;break

    destinations={}
    wait_targets={}
    # A standing actor needs room beyond the *whole through strip*, not
    # merely a node distinct from its neighbour. Freeze the original graph
    # before adding dead-end destination spurs. A .68m passing strip and a
    # .64m pedestrian separation require at least 1.32m from its centre.
    through=geo.STRtree([geo.LineString(walks[w][:len(walks[w])//2+1]) if w>=0
                         else geo.LineString([nodes[a],nodes[b]])
                         for (a,b),w in edges.items()])
    bays=defaultdict(list)
    def safe_wait(point):
        if not sidewalks.covers(point) or blockers.query(point,predicate='dwithin',distance=.38).size:
            return False
        if through.query(point,predicate='dwithin',distance=1.34).size:
            return False
        x,z=point.coords[0];i,j=int(np.floor(x)),int(np.floor(z))
        return not any(point.distance(q)<1.1 for a in range(i-1,i+2) for b in range(j-1,j+2) for q in bays[a,b])
    def snapped(point):
        x,z=map(float,point.coords[0]);key=(round(x*10),round(z*10))
        return geo.Point(nodes[keys[key]] if key in keys else (round(x,3),round(z,3)))
    def wait_allowed(point,focus):
        return .25<point.distance(geo.Point(focus))<=15 and safe_wait(point)
    def remember_wait(a,kind,focus):
        point=geo.Point(nodes[a])
        if not wait_allowed(point,focus):return False
        wait_targets[a,kind]=[round(float(v),3) for v in focus]
        x,z=point.coords[0];bays[int(np.floor(x)),int(np.floor(z))].append(point)
        return True
    def destination(point,kind,distance=18,exact=True,focus=None):
        if point.is_empty:return False
        raw=point;point=snapped(raw)
        if focus is not None and not wait_allowed(point,focus):return False
        ids=index.query(point,predicate='dwithin',distance=distance)
        for k in sorted(ids,key=lambda i:points[i].distance(point)):
            target=int(order[k]);line=geo.LineString([point.coords[0],nodes[target]])
            if line.length<.05:
                if focus is not None:continue
                destinations.setdefault((target,kind),None);return True
            if sidewalks.covers(line) and not blockers.query(line,predicate='dwithin',distance=.38).size:
                a=node(raw.coords[0]);edge(a,target);destinations.setdefault((a,kind),None)
                if focus is not None:remember_wait(a,kind,focus)
                return True
            if focus is None and not exact and points[k].distance(point)<3:
                destinations.setdefault((target,kind),None);return True
        return False
    def around(point,kind,distance,focus=None):
        # Actual prop/shelter/stair centers are often occupied solids.
        # Try their real surrounding pavement instead. No arbitrary
        # standing spot beyond the surveyed sidewalk or in a through strip.
        p=np.asarray(point.coords[0]);target=p if focus is None else focus
        for radius in (1.4,1.9,2.5,3.2,4.0,5.0):
            for theta in np.arange(12)*np.pi/6:
                q=geo.Point(p+radius*np.array([np.cos(theta),np.sin(theta)]))
                if destination(q,kind,distance=distance,focus=target):return True
        return destination(point,kind,distance=distance,exact=False)
    def entrance_destination(entry,kind):
        # The exact paved access axis was chosen with the building door,
        # including routed bends. Follow it before turning onto a real
        # through node instead of drawing a diagonal across the lawn.
        axis=getattr(entry,'centerline',None)
        if entry.path.is_empty or axis is None or axis.is_empty or axis.length<=.85:return None
        end=geo.Point(axis.coords[-1])
        ids=index.query(end,predicate='dwithin',distance=12)
        for distance in (1.3,.9,1.8,2.3):
            if distance>=axis.length-.1:continue
            tail=substring(axis,distance,axis.length)
            for k in sorted(ids,key=lambda i:points[i].distance(end)):
                target=int(order[k]);chain=geo.LineString([*tail.coords,nodes[target]])
                if not sidewalks.covers(chain) or blockers.query(chain,predicate='dwithin',distance=.38).size:continue
                coords=geo.get_coordinates(geo.segmentize(chain,2.5)).round(3)
                seq=[node(q) for q in coords];seq[-1]=target
                actual=geo.LineString([nodes[j] for j in seq])
                if not sidewalks.covers(actual) or blockers.query(actual,predicate='dwithin',distance=.38).size:continue
                for a,b in zip(seq,seq[1:]):edge(a,b)
                destinations.setdefault((seq[0],kind),None)
                # A recorded entrance is a visit endpoint, not automatically
                # a safe stationary bay. Recheck the quantized node and keep
                # dwell optional; leaf degree is checked after final graph.
                focus=np.asarray(entry.point.coords[0])
                remember_wait(seq[0],kind,focus)
                return seq[0]
        return None
    # Prefer a safe shoulder connected directly to the real through graph.
    # If only a typed visit is possible it remains a visit with no dwell;
    # if neither straight approach fits, follow the recorded entrance spine.
    tags_by_point={p.coords[0]:t for p,t in zip(square.survey.doors.geometries,square.survey.door_tags)}
    service_entries=getattr(square.survey,'industrial_service_entries',())
    service_ids={id(entry) for _,entry in service_entries}
    for entry in getattr(square.survey,'addresses',[]):
        if id(entry) in service_ids:continue # append after all old graph identities
        use=tags_by_point.get(entry.point.coords[0],{}).get('address_use')
        if not use: continue
        kind='home' if use in HOME else 'shop' if use=='retail' else 'work'
        p=np.array(entry.point.coords[0]);out=-entry.inward;side=np.array([-out[1],out[0]])
        offsets=((1.3,.42),(1.3,-.42),(2.0,.38),(.9,0),(3.0,0),(1.6,1.25),(1.6,-1.25))
        if not any(destination(geo.Point(p+out*reach+side*along),kind,distance=25,focus=p) for reach,along in offsets):
            if not any(destination(geo.Point(p+out*reach+side*along),kind,distance=25) for reach,along in offsets[:5]):
                entrance_destination(entry,kind)
    parks=geo.STRtree(getattr(square.survey,'public_parks',()))
    parked_cells=set()
    # Nearby public seating/play/fountain locations, cafe patios and shower
    # approaches are actual authored decorations, not unimplemented interiors.
    for item in [*getattr(square.survey,'decorations',()),*getattr(square.survey,'waterfront_props',())]:
        name=item.get('model',item.get('kind'))
        if name in ('parkSwing','parkFountain','parkSlide','parkRoundabout','parkPergola','pierBench','bench','beachShower','lounger','lifeRing','beachChanging','beachNet'):
            around(geo.Point(item['point']),'park',distance=6)
        elif name in ('cafeSet','vendorCart','kiosk'):
            around(geo.Point(item['point']),'shop',distance=6)
        elif name in ('stop','shelter','busShelter'):
            around(geo.Point(item['point']),'transit',distance=6)
    for i,p in zip(order,points):
        near=parks.query(p,predicate='dwithin',distance=1.6)
        if near.size:
            cell=tuple(np.floor(np.asarray(p.coords[0])/36).astype(int))
            if cell not in parked_cells:
                park=parks.geometries[near[0]]
                focus=np.asarray(park.representative_point().coords[0]);here=np.asarray(p.coords[0])
                delta=focus-here;length=np.linalg.norm(delta)
                if length>10:focus=here+delta*(10/length)
                # The actual park outline supplies a meaningful local
                # gaze direction, not a fictitious prop or address.
                around(p,'park',distance=6,focus=focus)
                parked_cells.add(cell)
    for _,p,t in square.survey.controls:
        if t.get('highway')=='bus_stop':
            around(p,'transit',distance=10)
    for p in stations: around(geo.Point(p),'transit',distance=12)

    # The beach furniture is deliberately on sand, not the public footway.
    # Its real focal point can lie beyond around()'s 5m radius. Choose a safe
    # shoulder on the existing connected promenade, with an actual leaf
    # approach and gaze toward that facility. Do not invent a sand path,
    # stop on a busy through strip, change earlier goals or move a fixture.
    for name,foci in getattr(square.survey,'headland_leisure',()):
        fitted=0
        for focus in foci:
            target=geo.Point(focus)
            ids=index.query(target,predicate='dwithin',distance=16.5)
            ordered=sorted(ids,key=lambda i:(points[i].distance(target),int(i)))
            for i in ordered:
                origin=np.asarray(points[i].coords[0])
                # 4m promenades have a 1.34–1.62m usable off-through shoulder
                # after pedestrian radius and passing-strip clearance.
                found=False
                for radius in (1.42,1.52,1.62,1.82,2.1,2.5,3.):
                    for theta in np.arange(24)*np.pi/12:
                        q=geo.Point(origin+radius*np.array([np.cos(theta),np.sin(theta)]))
                        if destination(q,'park',distance=6,focus=focus):
                            fitted+=1;found=True;break
                    if found:break
                if found:break
        print('Headland leisure',name,fitted,'of',len(foci),'safe promenade wait goals',flush=True)

    # Report actual connectivity, then label quiet sidewalk destinations to
    # support neighborhoods with no shop or park. Never invent addresses.
    parent=list(range(len(nodes)))
    def root(a):
        while parent[a]!=a:
            parent[a]=parent[parent[a]];a=parent[a]
        return a
    for a,b in edges:
        ra,rb=root(a),root(b)
        if ra!=rb: parent[rb]=ra
    sizes=Counter(root(i) for i in range(len(nodes)))
    # Keep substantial connected islands, including deliberate neighborhoods.
    # A short isolated access spur should not seed people into backtracking.
    bounds={}
    for i,p in enumerate(nodes):
        r=root(i)
        if r not in bounds: bounds[r]=[p[0],p[1],p[0],p[1]]
        b=bounds[r];b[0]=min(b[0],p[0]);b[1]=min(b[1],p[1]);b[2]=max(b[2],p[0]);b[3]=max(b[3],p[1])
    typed={root(i) for i,_ in destinations}
    span={r:hypot(b[2]-b[0],b[3]-b[1]) for r,b in bounds.items()}
    keep={r for r,size in sizes.items() if size>=10 and span[r]>=(30 if r in typed else 65)}
    skipped=len(nodes)-sum(sizes[r] for r in keep)
    print(f'Pedestrian path bridges {made}; retained {len(keep)} purposeful areas '
          f'({sum(r in typed for r in keep)} with genuine destinations), '
          f'pruned {len(sizes)-len(keep)} short/unserved areas ({skipped} nodes)',flush=True)
    remap={i:j for j,i in enumerate(i for i in range(len(nodes)) if root(i) in keep)}
    used_places=[(remap[i],PLACE_KINDS.index(k)) for i,k in destinations if i in remap]
    used_nodes=[nodes[i] for i in remap]
    # Verify an optional right/left passing strip, not a visual-only lateral
    # jitter. The whole convex strip has 38 cm obstacle clearance. A walker
    # may use either strip only in the direction for which it was accepted.
    ordered=[(a,b,w) for (a,b),w in sorted(edges.items()) if a in remap and b in remap]
    coords=np.array(nodes,dtype=float)
    ends=np.array([(a,b) for a,b,w in ordered],dtype=int)
    flags=np.zeros(len(ordered),dtype=np.uint8)
    zebras=geo.union_all([g for g,_ in square.crossings])
    crossing_area=continuous(square.walk.union(zebras)).buffer(-.38,quad_segs=2)
    geo.prepare(crossing_area)
    for sign,bit in ((1,1),(-1,2)):
        a,b=coords[ends[:,0]],coords[ends[:,1]]
        v=b-a;length=np.linalg.norm(v,axis=1)
        shift=sign*.68*np.stack([-v[:,1],v[:,0]],axis=1)/np.maximum(.001,length)[:,None]
        strips=geo.polygons(np.stack([a,b,b+shift,a+shift],axis=1))
        permitted=np.array([w<0 for _,_,w in ordered])
        good=geo.covers(sidewalks,strips)
        crossed=np.flatnonzero(~permitted)
        if len(crossed):
            good[crossed]=geo.covers(crossing_area,strips[crossed])
            # Curved crossings remain on the surveyed centreline.
            for j in crossed:
                if good[j]:
                    source=walks[ordered[j][2]]
                    centerline=geo.LineString([nodes[ordered[j][0]],nodes[ordered[j][1]]])
                    good[j]=max(geo.distance(centerline,geo.points(source[:len(source)//2+1])))<.08
        hit=blockers.query(strips,predicate='dwithin',distance=.38)
        good[hit[0]]=False
        flags[good & (length>.12)] |= bit
        # A two-metre footway can fit a .60-metre lateral passing path
        # while the original .68-metre strip correctly fails the full .38m buffer.
        # These optional emergency passing areas never add road or zebra connectivity.
        short=np.flatnonzero(permitted & ~good & (length>.12))
        if len(short):
            delta=shift[short]*(.60/.68)
            a0,b0=a[short],b[short]
            compact=geo.polygons(np.stack([a0,b0,b0+delta,a0+delta],axis=1))
            safe=geo.covers(sidewalks,compact)
            hit=blockers.query(compact,predicate='dwithin',distance=.38)
            safe[hit[0]]=False
            flags[short[safe]] |= (bit<<2)
    used_edges=[[remap[a],remap[b],walk,int(flag)] for (a,b,walk),flag in zip(ordered,flags)]
    print('Pedestrian graph',len(used_nodes),'nodes',len(used_edges),'edges',
          f'{len(keep)} connected areas; largest {max(sizes.values(),default=0)}',
          dict(Counter(PLACE_KINDS[k] for _,k in used_places)),
          f'{int((flags==3).sum())} bidirectional passing strips',flush=True)
    degree=Counter(v for a,b,*_ in used_edges for v in (a,b))
    wait_anchors=[(remap[i],PLACE_KINDS.index(k),*target) for (i,k),target in wait_targets.items()
                  if i in remap and degree[remap[i]]==1]
    print('Pedestrian off-through wait anchors',dict(Counter(PLACE_KINDS[k] for _,k,*_ in wait_anchors)),flush=True)
    graph=dict(nodes=used_nodes,edges=used_edges,places=used_places,dwell=wait_anchors)
    yards=getattr(square.survey,'industrial_work_gates',())
    if yards:
        from city.traffic.industrial_work import work_goals,annotate
        visits,denied=work_goals(graph,walks,signalled,yards,square.walk,road,blockers,reserved_walks)
        graph=annotate(graph,visits)
        # QA layout metadata only, not a second runtime destination table.
        graph['industrialWorkVisits']={r['yard']:dict(node=r['node'],point=r['point']) for r in visits}
        for v in visits:print('Industrial work visit',v,flush=True)
        for v in denied:print('Industrial work visit deferred',v,flush=True)
        print('Industrial public work visits',len(visits),'of',len(yards),'without dwell or topology changes',flush=True)
    if service_entries:
        from city.industrial_services import append_service_visits
        graph,service_visits=append_service_visits(graph,service_entries,square,blockers)
        graph['industrialServiceVisits']=service_visits
    return graph


def pack_network(graph):
    """Versioned, compact LE data uses the city's existing raw-DEFLATE convention.

    Keep the single optional routes.json key, not tens of thousands of JSON
    arrays. Fields are float32 x/z, uint32 endpoints, int32 crossing, uint8
    passing flags, then uint32 destination node + uint8 place kind.
    """
    import base64
    import struct
    from city.terrain.mesh import pack
    n,e,p=graph['nodes'],graph['edges'],graph['places']
    payload=struct.pack('<4sIII',b'PWN1',len(n),len(e),len(p))
    payload+=b''.join(struct.pack('<ff',*row) for row in n)
    payload+=b''.join(struct.pack('<IIiB',*row,0) if len(row)==3 else struct.pack('<IIiB',*row) for row in e)
    payload+=b''.join(struct.pack('<IB',*row) for row in p)
    return dict(packed=base64.b64encode(pack(payload)).decode('ascii'),
                reservedWalks=graph.get('reservedWalks',[]),
                randomIdentity='spatial-mm-v1',
                dwell=dict(version=1,anchors=graph.get('dwell',[])))
