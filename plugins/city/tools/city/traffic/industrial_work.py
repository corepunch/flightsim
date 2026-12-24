"""Public sidewalk work objectives at actual authored industrial yard gates.

No topology/vehicle/geometry/spawn edits. Annotate existing connected
ordinary walk nodes; caller must use the no-dwell path for through sidewalks.
"""
from collections import defaultdict, Counter
import heapq
import math
import numpy as np
import shapely as geo

WORK=2
CLEAR=.38


def graph_links(graph,walk_paths,signal_walks):
    nodes=np.asarray(graph['nodes'],dtype=float); n=len(nodes)
    adjacency=[[] for _ in range(n)]; crossing=set(); parent=list(range(n))
    def root(a):
        while parent[a]!=a:parent[a]=parent[parent[a]];a=parent[a]
        return a
    for a,b,w,*flags in graph['edges']:
        if a==b:raise ValueError('self link')
        if w>=0:
            crossing.update((a,b))
            path=walk_paths[w][:len(walk_paths[w])//2+1]
            cost=geo.LineString(path).length+(8 if w in signal_walks else 0)
        else:cost=float(np.linalg.norm(nodes[a]-nodes[b]))
        flag=flags[0] if flags else 0
        adjacency[a].append((b,cost,w,flag))
        adjacency[b].append((a,cost,w,((flag&1)<<1)|((flag&2)>>1)))
        ra,rb=root(a),root(b)
        if ra!=rb:parent[rb]=ra
    components=np.array([root(i) for i in range(n)],dtype=int)
    return nodes,adjacency,crossing,components


def distances(adjacency,origin,maximum=310):
    """Undirected graph cost, including unchanged real crossing gate penalty."""
    costs={origin:0.};queue=[(0.,origin)]
    while queue:
        cost,a=heapq.heappop(queue)
        if cost>costs[a]:continue
        for b,length,w,flag in adjacency[a]:
            total=cost+length
            if total<=maximum and total<costs.get(b,math.inf):
                costs[b]=total;heapq.heappush(queue,(total,b))
    return costs


def route_proof(nodes,adjacency,source,goal):
    """Match the current native bounded A* costs with no dynamic congestion.

    Physical centre/crossing path and passing flags come from the cooked
    graph. This is a feasibility oracle, not a native actor simulation.
    """
    g={source:0.};length={source:0.};queue=[(float(np.linalg.norm(nodes[source]-nodes[goal])),source)]
    seen=set()
    while queue and len(seen)<3500:
        _,a=heapq.heappop(queue)
        if a in seen:continue
        seen.add(a)
        if a==goal:return length[a] if length[a]<=310 else None
        for b,cost,w,flag in adjacency[a]:
            penalty=cost*(.45 if flag==0 else 0 if flag==3 else .15) if w<0 else 0
            next_cost=g[a]+cost+penalty
            if next_cost>440 or next_cost>=g.get(b,math.inf):continue
            g[b]=next_cost;length[b]=length[a]+cost
            heapq.heappush(queue,(next_cost+float(np.linalg.norm(nodes[b]-nodes[goal])),b))
    return None


def work_goals(graph,walk_paths,signal_walks,yards,sidewalk,roads,solid,reserved_walks=()):
    """One verified zero-dwell public-sidewalk work label per supported gate.

    Yards are the actual validated district Yard objects. Never build a
    private path, choose a crossing endpoint, or stop in a working driveway.
    This annotates the final graph after pruning and preserves every ID.
    """
    nodes,adjacency,crossing,components=graph_links(graph,walk_paths,signal_walks)
    index=geo.STRtree(geo.points(nodes))
    previous=defaultdict(set)
    graph_places=set(tuple(x) for x in graph['places'])
    for n,k in graph['places']:previous[n].add(k)
    types=defaultdict(set)
    for n,k in graph['places']:types[components[n]].add(k)
    reserved=geo.union_all([geo.LineString(walk_paths[i][:len(walk_paths[i])//2+1]).buffer(1.35)
        for i in reserved_walks if 0<=i<len(walk_paths) and len(walk_paths[i])>=4])
    result=[];denied=[];used=set()
    geo.prepare(sidewalk);geo.prepare(roads)
    for yard in yards:
        start,end=np.asarray(yard.lane.coords)
        # Match the conservative industrial-perimeter service envelope:
        # 6.4m driveway width plus 2.35m extra each side. The selected
        # actor's body must also be outside it.
        pad=yard.lane.buffer(3.2,cap_style='flat')
        drive=pad.buffer(2.35)
        ids=index.query(geo.Point(yard.origin),predicate='dwithin',distance=16)
        candidates=[];fails=Counter()
        for i in ids:
            i=int(i);p=nodes[i];q=geo.Point(p);body=q.buffer(CLEAR+.01)
            signed=(p-start)@yard.v;side=abs((p-yard.origin)@yard.u)
            if not (0<=signed<=yard.lane.length and side<=11.):
                fails['outside entrance shoulders']+=1;continue
            if i in crossing or len(adjacency[i])<2 or any(w>=0 for _,_,w,_ in adjacency[i]):
                fails['not ordinary through node']+=1;continue
            if i in used or previous[i] or reserved.intersects(body):
                fails['already typed/reserved']+=1;continue
            if len(types[components[i]])<2:
                fails['unserved component']+=1;continue
            if not sidewalk.covers(body) or roads.intersects(body) or yard.area.intersects(body):
                fails['not public pavement']+=1;continue
            if drive.intersects(body):
                fails['vehicle access envelope']+=1;continue
            if solid.query(q,predicate='dwithin',distance=CLEAR+.01).size:
                fails['solid clearance']+=1;continue
            costs=distances(adjacency,i)
            sources=[j for j in costs if 24<=np.linalg.norm(nodes[j]-p)<=155
                       and j not in crossing and len(adjacency[j])>=2]
            if not sources:
                fails['no reachable ordinary source within existing trip bounds']+=1;continue
            typed=[(j,k) for j,k in graph_places if j in costs and 24<=np.linalg.norm(nodes[j]-p)<=155]
            homes=[j for j,k in typed if k==0]
            candidates.append((side,abs(signed-3),i,len(sources),
                               len(set(j for j,k in typed)),len(set(homes)),
                               min((costs[j] for j in homes),default=None),pad.distance(q)))
        if not candidates:
            denied.append(dict(yard=yard.key,reason=dict(fails)));continue
        choice=None
        for side,_,i,ns,nt,nh,home_cost,clear in sorted(candidates):
            costs=distances(adjacency,i)
            # Prove at least one actual typed source can use the native
            # bounded routing constraints. Do not equate connectivity
            # with a feasible ordinary journey.
            typed=sorted((costs[j],j,k) for j,k in graph_places if j in costs and 24<=np.linalg.norm(nodes[j]-nodes[i])<=155)
            for _,j,k in typed:
                length=route_proof(nodes,adjacency,j,i)
                if length is not None:
                    proof=dict(source=j,kind=k,point=nodes[j].tolist(),pathCost=float(length))
                    choice=dict(yard=yard.key,node=i,point=nodes[i].tolist(),
                        reachableOrdinarySources=ns,reachableTypedSources=nt,reachableHomeSources=nh,
                        nearestHomeRoute=home_cost,drivewayClearance=float(clear),arrivalProof=proof)
                    break
            if choice:break
        if not choice:
            denied.append(dict(yard=yard.key,reason={'no bounded typed arrival path':1}));continue
        used.add(choice['node']);result.append(choice)
    return result,denied


def annotate(graph,rows):
    """Append only a type label on an already real public node."""
    previous=set(tuple(x) for x in graph['places'])
    extra=[(r['node'],WORK) for r in rows if (r['node'],WORK) not in previous]
    assert len(set(extra))==len(extra)
    return dict(graph,places=[*graph['places'],*extra])
