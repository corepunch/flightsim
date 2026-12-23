"""Choose representative, physical border-to-border trips for a multi-district city."""
from collections import Counter, defaultdict
import heapq
import math

import numpy as np
import shapely as geo
from city.streets.network import axis

# Bound the globally simulated traffic: longer routes must not quadruple
# native vehicle/physics work when the playable map doubles in width.
VEHICLE_LIMIT = 256
ROUTE_LIMIT = 18


def via_streets(edges,frame):
    """Shortest inbound and outbound legs through each directed street.

    Pure gate-to-gate shortest paths bypass whole districts. Join legs at
    the chosen street; do not U-turn, teleport, or treat a cul-de-sac as an exit.
    """
    starts,ends=defaultdict(list),defaultdict(list)
    tangents=[]
    for i,e in enumerate(edges):
        starts[e.line.coords[0]].append(i); ends[e.line.coords[-1]].append(i)
        tangents.append((axis(e.line,0),axis(e.line,e.line.length)))
    border=frame.boundary
    gates={p for p in starts.keys()|ends.keys() if border.distance(geo.Point(p))<.01}
    def legs(reverse):
        outgoing=ends if reverse else starts
        queue=[(edges[i].line.length,(i,)) for p in gates for i in outgoing[p]]
        heapq.heapify(queue)
        paths={}
        while queue:
            cost,path=heapq.heappop(queue); i=path[-1]
            if i in paths: continue
            paths[i]=path
            p=edges[i].line.coords[0 if reverse else -1]
            if p in gates: continue
            for j in outgoing[p]:
                cosine=tangents[j][1]@tangents[i][0] if reverse else tangents[i][1]@tangents[j][0]
                if j not in paths and cosine>=-.55:
                    penalty=50*(1-cosine)+60*(edges[i].name!=edges[j].name)
                    heapq.heappush(queue,(cost+edges[j].line.length+penalty,path+(j,)))
        return paths
    before,after=legs(False),legs(True)
    for i in sorted(before.keys() & after.keys()):
        path=before[i]+tuple(reversed(after[i][:-1]))
        start,end=edges[path[0]].line.coords[0],edges[path[-1]].line.coords[-1]
        if len(set(path))==len(path) and math.dist(start,end)>230: yield path


def coverage_routes(edges,paths,fit,activity=None):
    """Prefer new 100 m neighbourhoods, then new signed lanes and portals.

    Evaluate expensive pavement clearance only for contenders. A failed
    candidate must not 'claim' any district or directional lane.
    """
    lengths=[e.line.length for e in edges]
    cells=[set(map(tuple,np.floor(geo.get_coordinates(geo.segmentize(e.line,30))/100).astype(int))) for e in edges]
    choices=[(p,set.union(*(cells[i] for i in p)),sum(lengths[i] for i in p)) for p in dict.fromkeys(map(tuple,paths))]
    all_choices=choices.copy() if activity else []
    seen,used,starts=set(),set(),Counter()
    accepted=[]
    while choices and len(accepted)<ROUTE_LIMIT:
        def score(choice):
            p,area,total=choice
            fresh=sum(lengths[i] for i in p if i not in used)/total
            return 2.5*len(area-seen)+5*fresh+min(2.2,total/1000)-2.8*starts[edges[p[0]].line.coords[0]]
        n=max(range(len(choices)),key=lambda i:score(choices[i]))
        p,area,total=choices.pop(n)
        if len(area-seen)<2 and (total<500 or sum(lengths[i] for i in p if i not in used)<.40*total): continue
        row=fit(p)
        if row is None: continue
        starts[edges[p[0]].line.coords[0]]+=1
        seen.update(area);used.update(p);accepted.append((p,row))
    if activity:
        weights=[activity.edge(e) for e in edges]; shared=Counter(i for p,_ in accepted for i in p)
        selected={p for p,_ in accepted}
        extras=[(p,area,total) for p,area,total in all_choices if p not in selected]
        # Coverage already serves peripheral streets. Add only physically
        # fitted alternatives with strong urban demand and reasonable overlap.
        def demand(choice):
            p,_,total=choice
            weighted=sum(lengths[i]*weights[i]/(1+.25*shared[i]) for i in p)/total
            return weighted-.10*starts[edges[p[0]].line.coords[0]]
        attempts=0
        while extras and len(accepted)<ROUTE_LIMIT+4 and attempts<30:
            k=max(range(len(extras)),key=lambda i:demand(extras[i]));p,area,total=extras.pop(k)
            attempts+=1; row=fit(p)
            if row is None:continue
            accepted.append((p,row));shared.update(p);starts[edges[p[0]].line.coords[0]]+=1
    rows=budget_flows(edges,accepted)
    return activity.seed(rows) if activity else rows


def budget_flows(edges,accepted):
    """Weight overlapping lanes, then budget worst-case native seed counts.

    Native vehicles spawn at half-spacing then once each spacing interval.
    ceil(length/spacing) safely bounds this, including the last partial leg.
    """
    shared=Counter(i for p,row in accepted for i in p)
    entries=[]
    for p,row in accepted:
        length=geo.LineString(row['points']).length
        weight=sum(edges[i].line.length*shared[i] for i in p)/sum(edges[i].line.length for i in p)
        entries.append((length,min(500,row['spacing']*weight),row))
    if sum(math.ceil(l/500) for l,_,_ in entries)>VEHICLE_LIMIT:
        raise ValueError('Regional traffic routes exceed the active-car budget at maximum permitted spacing')
    scale=1.
    while True:
        spaces=[min(500,math.ceil(base*scale)) for _,base,_ in entries]
        if sum(math.ceil(l/d) for (l,_,_),d in zip(entries,spaces))<=VEHICLE_LIMIT: break
        scale*=1.08
    return [dict(row,spacing=d) for (_,_,row),d in zip(entries,spaces)]
