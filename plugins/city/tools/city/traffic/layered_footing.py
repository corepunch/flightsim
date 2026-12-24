"""Reconcile retained pedestrian identities with actual layered ground geometry.

The transport compiler hides the original terrain under open cuts and
embedded, near-grade deck landings. An older street survey may still have
a footway on that now-missing terrain. Keep the original route/node slots,
repair only physically invalid paths, and certify continuation on the real
remaining sidewalk. Elevated decks with clear ground beneath are not holes.
"""
from collections import defaultdict, Counter
import heapq
import math
import numpy as np
import shapely as geo
from city.traffic.routes import continuous

RADIUS=.38
LEGACY_RADIUS=.48

def _components(n,edges):
    parent=list(range(n))
    def root(i):
        while parent[i]!=i:parent[i]=parent[parent[i]];i=parent[i]
        return i
    for a,b,*_ in edges:
        r,s=root(a),root(b)
        if r!=s:parent[s]=r
    return [root(i) for i in range(n)]

def _path_length(nodes,edges,patrols,a,b):
    if a==b:return 0.
    adj=defaultdict(list)
    for u,v,w,*_ in edges:
        length=geo.LineString(patrols[w][:len(patrols[w])//2+1]).length if w>=0 else math.dist(nodes[u],nodes[v])
        adj[u].append((v,length));adj[v].append((u,length))
    queue=[(0.,a)];best={a:0.}
    while queue:
        d,u=heapq.heappop(queue)
        if d!=best[u]:continue
        if u==b:return d
        for v,w in adj[u]:
            d1=d+w
            if d1<best.get(v,math.inf):best[v]=d1;heapq.heappush(queue,(d1,v))
    return math.inf

def _physical_path(a,b,surface,obstacles):
    """Shortest sightline path inside actual continuous surveyed pavement.

    The local polygon contains no projected transport holes or unmarked
    carriageway; real existing signed crossings stay graph edges, never
    become fabricated shortcuts. Endpoints/segments are checked after mm
    rounding. 2.5m segments keep the existing PWN metric.
    """
    a,b=tuple(a),tuple(b)
    area=geo.LineString([a,b]).buffer(32)
    region=surface.intersection(area)
    hits=geo.STRtree(obstacles).query(region,predicate='dwithin',distance=.381)
    if len(hits):
        region=region.difference(geo.union_all([obstacles[i].buffer(.381,quad_segs=2) for i in hits]))
    for part in geo.get_parts(region):
        if part.geom_type!='Polygon' or not part.covers(geo.MultiPoint([a,b])):continue
        if part.covers(geo.LineString([a,b])):return [a,b]
        # Candidates are actual safe polygon contour vertices, not a grid
        # of invented footway points. Inset by 2mm before rounding.
        inset=part.buffer(-.004,quad_segs=1)
        if inset.is_empty:continue
        candidates=[a,b];seen={a,b}
        for poly in geo.get_parts(inset):
            if poly.geom_type!='Polygon':continue
            for ring in [poly.exterior,*poly.interiors]:
                for q in ring.coords:
                    p=tuple(round(float(v),3) for v in q)
                    if p not in seen and part.covers(geo.Point(p)):
                        seen.add(p);candidates.append(p)
        if len(candidates)>1800:raise ValueError('Layered footing local detour contour exceeds bounded geometry review')
        coords=np.array(candidates)
        pairs=geo.STRtree(geo.points(coords)).query(geo.points(coords),predicate='dwithin',distance=26.)
        pairs=pairs[:,pairs[0]<pairs[1]]
        if not len(pairs):continue
        lines=geo.linestrings(coords[pairs.T]);valid=geo.covers(part,lines)
        adj=defaultdict(list)
        for u,v in pairs[:,valid].T:
            w=float(np.linalg.norm(coords[u]-coords[v]))
            if w<=.015:continue
            adj[int(u)].append((int(v),w));adj[int(v)].append((int(u),w))
        queue=[(0.,0)];best={0:0.};previous={}
        while queue:
            d,u=heapq.heappop(queue)
            if d!=best[u]:continue
            if u==1:
                path=[1]
                while path[-1]!=0:path.append(previous[path[-1]])
                result=[candidates[i] for i in reversed(path)]
                assert part.covers(geo.LineString(result))
                return result
            for v,w in adj[u]:
                d1=d+w
                if d1<best.get(v,math.inf):best[v]=d1;previous[v]=u;heapq.heappush(queue,(d1,v))
    return None

def repair(graph,patrols,controls,reserved,occupation,walk,road,obstacles,protected_nodes=(),*,transport=None,flows=()):
    """Preserve old IDs and valid edge geometry; repair only actual terrain holes.

    Original signed crossings and mission slots fail closed if genuinely
    obstructed. A normal survey node whose ground no longer exists can't
    spawn a resident. Safe surviving nodes and destinations are never quietly
    removed just to suppress a journey. Return corrected slots/graph + receipt.
    """
    if occupation.is_empty:return graph,patrols,dict(repairedWalks=[],removedEdges=0,removedStripFlags=0,detours=[])
    blocked=continuous(occupation).buffer(RADIUS+.01,quad_segs=8)
    geo.prepare(blocked)
    legacy_blocked=continuous(occupation).buffer(LEGACY_RADIUS,quad_segs=8)
    geo.prepare(legacy_blocked)
    signed={int(i) for control in controls for i in control['walks']}
    protected_walks=set(reserved)|signed
    repaired=[];new_patrols=list(patrols)
    # Do not renumber any original patrol slot. For an ordinary survey loop,
    # keep the longest actual safe original segment, with the original heading.
    for i,row in enumerate(patrols):
        line=geo.LineString(row[:len(row)//2+1])
        if not line.intersects(blocked):continue
        if i in protected_walks:raise ValueError(f'Layered footing physically overlaps protected legacy route {i}')
        parts=[p for p in geo.get_parts(line.difference(legacy_blocked)) if p.geom_type=='LineString' and p.length>=8.]
        if not parts:raise ValueError(f'Layered footing ordinary patrol {i} has no real 8m continuation')
        part=max(parts,key=lambda p:(p.length,-line.project(geo.Point(p.coords[0]))))
        if line.project(geo.Point(part.coords[0]))>line.project(geo.Point(part.coords[-1])):part=geo.reverse(part)
        points=geo.get_coordinates(geo.segmentize(part,2.5)).round(3)
        if not geo.LineString(points).disjoint(blocked):raise ValueError(f'Unsafe repaired legacy path {i}')
        new_patrols[i]=np.concatenate([points,points[-2:0:-1]]).tolist()
        repaired.append(i)
    receipt=dict(repairedWalks=repaired,removedEdges=0,removedStripFlags=0,detours=[],unsafeNodes=[],safeBoundaryGroups=[],retiredGraphNodes=[],layeredCrossings=[])
    if not graph:return graph,new_patrols,receipt
    nodes=list(graph['nodes']);old_edges=[list(e) for e in graph['edges']]
    original_count=len(nodes);xy=np.asarray(nodes,float)
    unsafe=geo.intersects(geo.points(xy),blocked)
    kept=[];removed=[];changed=set(repaired);affected=set()
    for row in old_edges:
        a,b,w,flags=(*row,0) if len(row)==3 else row
        if w>=0:
            # Crossing routes are already certified; in-place repair of an
            # unsignalled legacy road path also changes its endpoints.
            if w in changed:
                if w in protected_walks:raise ValueError('Protected crossing changed')
                removed.append([a,b,w,flags]);affected.update((a,b));continue
            line=geo.LineString(patrols[w][:len(patrols[w])//2+1])
        else:line=geo.LineString([nodes[a],nodes[b]])
        if unsafe[a] or unsafe[b] or line.intersects(blocked):
            if w in protected_walks:raise ValueError('Actual signed crossing intersects ground exclusion')
            removed.append([a,b,w,flags]);affected.update((a,b));continue
        # Preserve every existing passing bit other than a physically unsafe
        # actual convex swept strip. Recompute compact flags downstream.
        d=xy[b]-xy[a];length=float(np.linalg.norm(d))
        if length>.015 and flags:
            side=.68*np.array([-d[1],d[0]])/length
            for bit,sign in ((1,1),(2,-1)):
                if flags&bit and geo.Polygon([xy[a],xy[b],xy[b]+sign*side,xy[a]+sign*side]).intersects(blocked):
                    flags &= ~bit;receipt['removedStripFlags']+=1
        kept.append([a,b,w,flags])
    receipt['removedEdges']=len(removed)
    receipt['unsafeNodes']=[int(i) for i in np.flatnonzero(unsafe) if i in affected]
    if not removed:
        # Keep metadata and IDs, but return the actual corrected passing flags.
        graph['edges']=kept
        return graph,new_patrols,receipt
    # Every old genuinely safe endpoint at the cut boundary must retain a
    # real connection to the surviving network. No new graph shortcuts over
    # roads or through low deck geometry. Only if the old safe network really
    # has no connection do we create a geometrically certified local detour.
    loss_adj=defaultdict(list)
    for a,b,*_ in removed:loss_adj[a].append(b);loss_adj[b].append(a)
    safe_surface=continuous(walk).buffer(-RADIUS-.006,quad_segs=8).difference(blocked).difference(road)
    seen=set();existing={(min(a,b),max(a,b)) for a,b,*_ in kept}
    # All actual original places/mission targets are preserved. In particular
    # this must not retire a real transit/yard/public destination to pass.
    required={int(i) for i,_ in graph['places']}|set(map(int,protected_nodes))
    bad_places=sorted(i for i in required if i>=original_count or unsafe[i])
    if bad_places:raise ValueError(f'Layered footing overlaps real destinations {bad_places}')
    lookup={tuple(map(float,p)):i for i,p in enumerate(nodes)}
    obstacle_index=geo.STRtree(obstacles)
    def append_path(points,first,last):
        arr=geo.get_coordinates(geo.segmentize(geo.LineString(points),2.5)).round(3).tolist()
        ids=[first]
        for p in arr[1:-1]:
            k=tuple(map(float,p))
            if k not in lookup:lookup[k]=len(nodes);nodes.append(p)
            ids.append(lookup[k])
        ids.append(last)
        for a,b in zip(ids,ids[1:]):
            if a==b:continue
            pair=(min(a,b),max(a,b));line=geo.LineString([nodes[a],nodes[b]])
            if line.distance(occupation)<=RADIUS or not safe_surface.buffer(.001).covers(line) or math.dist(nodes[a],nodes[b])<.015 or obstacle_index.query(line,predicate='dwithin',distance=.38).size:
                raise ValueError('Invalid rounded layered footing continuation')
            if pair not in existing:
                existing.add(pair);kept.append([pair[0],pair[1],-1,0])
    failures=[]
    for start in sorted(loss_adj):
        if start in seen:continue
        todo=[start];cluster=[];seen.add(start)
        for v in todo:
            cluster.append(v)
            for w in loss_adj[v]:
                if w not in seen:seen.add(w);todo.append(w)
        boundary=sorted(v for v in cluster if not unsafe[v])
        if len(boundary)<2:continue
        roots=_components(len(nodes),kept)
        groups={roots[v] for v in boundary}
        receipt['safeBoundaryGroups'].append(dict(originalBoundary=len(boundary),survivingComponents=len(groups)))
        while len(groups)>1:
            candidates=sorted((math.dist(nodes[a],nodes[b]),a,b) for i,a in enumerate(boundary) for b in boundary[i+1:] if roots[a]!=roots[b])
            path=None
            for distance,a,b in candidates:
                if distance>64:break
                trial=_physical_path(nodes[a],nodes[b],safe_surface,obstacles)
                if trial is not None:
                    path=trial;break
            if path is not None:
                append_path(path,a,b)
                receipt['detours'].append(dict(fromNode=a,toNode=b,length=round(geo.LineString(path).length,3)))
            else:
                # A true low-speed, at-grade local street ramp may instead
                # join both actual curbs by a visible unsignalized zebra.
                # This uses ordinary crossing graph metadata and real deck
                # triangle paint, never a generic mask exception.
                from city.traffic.layered_crossings import fit
                diag={}
                cross=fit(transport,boundary,roots,nodes,safe_surface,walk,road,obstacles,flows,_physical_path,diag)
                if cross is None:
                    failures.append(dict(boundary=[(v,nodes[v]) for v in boundary],
                      components=[int(roots[v]) for v in boundary],diagnostic=diag))
                    break
                score,a,b,pa,pb,row=cross
                curb=[]
                for point in row['endpoints']:
                    k=tuple(map(float,point))
                    if k in lookup:raise ValueError('New crossing curb must not replace an established resident node')
                    curb.append(len(nodes));lookup[k]=len(nodes);nodes.append(point)
                append_path(pa,a,curb[0]);append_path(pb,b,curb[1])
                pts=geo.get_coordinates(geo.segmentize(geo.LineString(row['endpoints']),2.5)).round(3)
                w=len(new_patrols);new_patrols.append(np.concatenate([pts,pts[-2:0:-1]]).tolist())
                kept.append([curb[0],curb[1],w,0]);existing.add(tuple(curb))
                receipt['layeredCrossings'].append(dict(row,walk=w,curbNodes=curb,connectedOldNodes=[a,b]))
            roots=_components(len(nodes),kept);groups={roots[v] for v in boundary}
        if len(groups)>1:continue
        # Existing genuine network continuation after exclusion. Quantify a
        # representative trip rather than counting a connectivity flag only.
        a,b=max(((u,v) for i,u in enumerate(boundary) for v in boundary[i+1:]),key=lambda row:math.dist(nodes[row[0]],nodes[row[1]]))
        receipt['safeBoundaryGroups'][-1].update(fromNode=a,toNode=b,originalDistance=round(_path_length(graph['nodes'],old_edges,patrols,a,b),3),repairedDistance=round(_path_length(nodes,kept,new_patrols,a,b),3))
    if failures:
        # Diagnostic branch only: compact reproduction packet, no media/map
        # assets or production change. Preserve the actual proof on failure.
        import os,json
        from pathlib import Path
        out=os.environ.get('HARBOR_LAYERED_DIAGNOSTIC_OUT')
        if out:
            result=[]
            for failure in failures:
                region=geo.MultiPoint([point for _,point in failure['boundary']]).buffer(55).envelope
                lo,la,hi,ha=region.bounds;xs=np.arange(math.floor(lo),math.ceil(hi)+1);zs=np.arange(math.floor(la),math.ceil(ha)+1)
                grid=np.array(np.meshgrid(xs,zs)).transpose(1,2,0)
                data=dict(failure=failure,bounds=region.bounds,
                    occupation=geo.to_wkb(occupation.intersection(region),hex=True),walk=geo.to_wkb(walk.intersection(region),hex=True),
                    road=geo.to_wkb(road.intersection(region),hex=True),safe=geo.to_wkb(safe_surface.intersection(region),hex=True),
                    obstacles=[geo.to_wkb(p.intersection(region),hex=True) for p in obstacles if p.intersects(region)],
                    localNodes=[(i,p) for i,p in enumerate(nodes) if region.covers(geo.Point(p))],
                    localEdges=[e for e in kept if geo.LineString([nodes[e[0]],nodes[e[1]]]).intersects(region)],
                    actualFlows=[(i,f) for i,f in enumerate(flows) if geo.LineString(f['points']).intersects(region)],
                    terrain=dict(xs=xs.tolist(),zs=zs.tolist(),heights=transport.city.elevation(grid.reshape(-1,2)).reshape(grid.shape[:2]).tolist()),
                    ways=[dict(way=w,rows=r.tolist(),spans=[dict(mode=sp.mode,width=sp.width,lanes=sp.lanes,samples=sp.samples.tolist()) for sp in transport.spans if sp.owner==w['name']]) for w,r in transport.ways if geo.LineString(r[:,:2]).intersects(region)])
                result.append(data)
            destination=Path(out);destination.mkdir(parents=True,exist_ok=True)
            (destination/'failed-civil-continuity.json').write_text(json.dumps(result,separators=(',',':')))
        crosses=[{k:v for k,v in row.items() if k!='vertices'} for row in receipt['layeredCrossings']]
        raise ValueError(f'Layered footing requires physical continuation: {[dict(boundary=f["boundary"],components=f["components"],rejections=f["diagnostic"].get("rejections"),physicalCandidates=len(f["diagnostic"].get("physicalCandidates",[]))) for f in failures]}; feasible real local crossings: {crosses}; verified alternate clusters: {receipt["safeBoundaryGroups"]}')
    old_degree=Counter(v for a,b,*_ in old_edges for v in (a,b));degree=Counter(v for a,b,*_ in kept for v in (a,b))
    # A safe node whose one former connection is physically destroyed may
    # need an actual new connector; don't quietly remove it from circulation.
    isolated=[i for i in affected if old_degree[i] and not degree[i] and not unsafe[i]]
    if isolated:raise ValueError(f'Layered footing isolated formerly safe nodes {[(v,nodes[v]) for v in sorted(isolated)]}')
    if any(not degree[i] for i in required):raise ValueError('Layered footing isolated a genuine place')
    for i,kind,*_ in graph.get('dwell',[]):
        if degree[i]!=1 or unsafe[i]:raise ValueError('Layered footing damaged a verified destination leaf')
    # Old node slots stay stable (isolated invalid nodes cannot seed in the
    # native graph); only real new detour points are appended.
    receipt['retiredGraphNodes']=[int(i) for i in affected if old_degree[i] and not degree[i] and unsafe[i]]
    graph['nodes']=nodes;graph['edges']=kept
    receipt['newNodes']=len(nodes)-original_count
    return graph,new_patrols,receipt
