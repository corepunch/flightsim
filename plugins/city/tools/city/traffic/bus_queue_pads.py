"""One optional, surveyed waiting place beside a genuinely served signed stop.

A faraway traveller can own the original single place for minutes. This does
not relax its reservation or put two bodies on it: offer a *different* spot
with its own footway approach. Never use a through node as the place itself.
"""
from collections import Counter
import math
import numpy as np
import shapely as geo
from city.traffic.routes import continuous

def fit_queue_pads(graph,services,walk,road,obstacles,low,*,exit_only=False,reserved=()):
    if not services:return []
    seats=graph.get('dwell',[]);nodes0=np.asarray(graph['nodes'],'f4')
    E=np.array(graph['edges'],dtype='i4');N=len(nodes0)
    if not N or not len(E) or not seats:return []
    # Only existing, unambiguous off-through bus waiting bays are expandable.
    places={(int(n),int(k)):np.asarray((x,z),'f8') for n,k,x,z in seats}
    poles={tuple(np.round(s,3)) for b in services for s in b['stops']}
    ordinary={};deg=Counter(int(i) for i in E[:,:2].ravel())
    through=E[(E[:,2]>=0)|np.array([deg[int(a)]>1 and deg[int(b)]>1 for a,b,*_ in E])]
    road=continuous(road);pave=continuous(walk).buffer(-.38,quad_segs=2)
    if pave.is_empty:return []
    geo.prepare(road);geo.prepare(pave)
    no=geo.STRtree(obstacles);lanes=geo.STRtree(geo.linestrings(nodes0[through[:,:2]]))
    use=np.zeros(N,bool);use[E[:,:2]]=True
    gate=np.zeros(N,bool);gate[E[E[:,2]>=0,:2]]=True
    ends=np.flatnonzero(use&~gate&np.array([deg[k]>1 for k in range(N)]))
    st=geo.STRtree(geo.points(nodes0[ends]))
    by_node={int(a):int(b) for a,b,*_ in E if deg[int(a)]==1}
    by_node.update({int(b):int(a) for a,b,*_ in E if deg[int(b)]==1})
    by_point=geo.STRtree(geo.points(nodes0))
    waiting=geo.STRtree(geo.points(nodes0[[int(s[0]) for s in seats]]))
    low=np.asarray(low,'f4')
    cell=lambda p:tuple(np.floor((np.asarray(p,'f4')-low)/np.float32(3.8)).astype('i4'))
    # Existing seed distribution and its order remain exact after appending the leaves.
    occupied={cell(p) for p in nodes0[use&~gate]}
    # Exit-only landings are appended after all regular waiting bays. They
    # have a clear independent connector and no capacity for waiting riders.
    nexts=[nodes0[pad] for _,pad in reserved];pads=[]
    flanks=(tuple(sign*x for x in np.arange(1.14,2.96,.14) for sign in (-1,1))
            if exit_only else (1.14,-1.14,1.42,-1.42,1.70,-1.70))
    depths=(0.,-.18,.18,-.36,.36,-.54,.54,-.72,.72) if exit_only else (0.,.27,-.27,.53)
    for sign in sorted(poles):
        match=[n for (n,k),p in places.items() if k==4 and np.linalg.norm(p-sign)<.15]
        if len(match)!=1:continue
        parent=match[0]; stem=by_node.get(parent)
        if stem is None:continue
        seen=nodes0[parent].astype('f8');toward=seen-nodes0[stem]
        norm=float(np.linalg.norm(toward))
        if norm<.3:continue
        # Try the two flanks of the original bay first. Prefer a shorter,
        # independent approach that doesn't cross the first waiting person.
        normal=toward/norm; side=np.array([-normal[1],normal[0]])
        options=[]
        for sideways in flanks:
            for outward in depths:
                q=np.round(seen+side*sideways+normal*outward,3)
                pt=geo.Point(q)
                if cell(q) not in occupied or not pave.covers(pt) or road.intersects(pt):continue
                if no.query(pt,predicate='dwithin',distance=.38).size or lanes.query(pt,predicate='dwithin',distance=1.34).size:continue
                if by_point.query(pt,predicate='dwithin',distance=.23).size or waiting.query(pt,predicate='dwithin',distance=1.10).size:continue
                if (exit_only and np.linalg.norm(q-seen)>3.10) or np.linalg.norm(q-sign)>3.1 or any(np.linalg.norm(p-q)<1.1 for p in nexts):continue
                cand=st.query(pt,predicate='dwithin',distance=4.8)
                for j in cand:
                    end=int(ends[j])
                    if end==stem or np.linalg.norm(nodes0[end]-nodes0[stem])>4.:continue
                    line=geo.LineString([nodes0[end],q])
                    if not pave.covers(line) or road.intersects(line) or no.query(line,predicate='dwithin',distance=.38).size:continue
                    if waiting.query(line,predicate='dwithin',distance=.73).size:continue
                    if any(line.distance(geo.Point(p))<.73 for p in nexts):continue
                    # Remain in the original connected footway. A local disjoint
                    # mesh across a barrier is not interchangeable with its neighbour.
                    options.append((line.length+abs(abs(sideways)-1.14)+abs(outward),end,q))
        if not options:continue
        if not ordinary:
            ordinary={k:[] for k in ends}
            for a,b,w,*_ in E:
                if int(w)<0 and int(a) in ordinary and int(b) in ordinary:
                    ordinary[int(a)].append(int(b));ordinary[int(b)].append(int(a))
        if stem not in ordinary:continue
        reachable={stem};fringe={stem}
        for span in range(5):
            fringe={v for u in fringe for v in ordinary[u] if v not in reachable and np.linalg.norm(nodes0[v]-nodes0[stem])<5.};reachable.update(fringe)
        candidates=[(v,i,p) for v,i,p in options if i in reachable]
        if not candidates:continue
        _,end,q=min(candidates,key=lambda row:(row[0],row[1],*row[2]))
        new=len(graph['nodes']);graph['nodes'].append(q.tolist());graph['edges'].append([end,new,-1,0])
        pads.append([parent,new]);nexts.append(q)
    return pads
