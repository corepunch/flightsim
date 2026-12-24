"""Outer lane continuation on measured four-lane streets.

Each variant retains the original legal portal itinerary and all turn
geometry. A lateral shift is permitted only on a continuous, genuinely
second same-direction lane; its transition window is clear of junctions.
"""
from collections import Counter
import math
import numpy as np
import shapely as geo
from city.streets.network import axis, right, rectangle
from city.traffic.routes import continuous
from city.traffic.transport import resample, stations

MAX_OUTER_FLOWS=10
MAX_OUTER_CARS=40
MERGE_RUN=40.
JUNCTION_MARGIN=16.


def approved_lanes(sections,half):
    ways=[]
    for w in sections.driving:
        if w.direction or w.lanes<4:continue
        spacing=float(np.clip(w.width/w.lanes,2.5,3.8))
        if w.width/2-1.5*spacing<half[0]+.12:continue
        ways.append(w)
    return ways


def candidate_runs(flow,ways,index,junctions):
    p=np.asarray(flow['points']);p=resample(np.column_stack([p,np.zeros(len(p))]),1.5)[:,:2];d=stations(p)
    v=np.gradient(p,axis=0);u=v/np.linalg.norm(v,axis=1)[:,None]
    target=np.full_like(p,np.nan);error=np.full(len(p),1e9);matched=[None]*len(p);names=[None]*len(p)
    near=np.zeros(len(p),dtype=bool)
    near[junctions.query(geo.points(p),predicate='dwithin',distance=JUNCTION_MARGIN)[0]]=True
    for i,k in index.query(geo.points(p),predicate='dwithin',distance=8).T:
        w=ways[k];line=w.line;m=line.project(geo.Point(p[i]));a=axis(line,m);alignment=u[i]@a
        if abs(alignment)<.94:continue
        sign=1 if alignment>0 else -1;side=right(a*sign)
        center=np.array(line.interpolate(m).coords[0])+side*sign*w.pavement_center
        spacing=float(np.clip(w.width/w.lanes,2.5,3.8));inner=center+side*spacing*.5;outer=center+side*spacing*1.5
        dist=np.linalg.norm(inner-p[i])
        if dist>.85 or dist>=error[i]:continue
        target[i]=outer;error[i]=dist;matched[i]=(w.identity,sign,round(m/12));names[i]=w.tags['name']
    ids=np.flatnonzero(np.isfinite(target[:,0]));runs=[]
    for run in np.split(ids,np.flatnonzero(np.diff(ids)>1)+1):
        if not len(run):continue
        lo,hi=run[0],run[-1];begin,end=d[lo],d[hi]
        if end-begin<200:continue
        entry,leave=begin,end
        # A portal can open directly in the outer lane; elsewhere a change
        # of lanes must happen on a straight length without a junction.
        if lo>1:
            entry=next((d[k] for k in run if k+1<hi and d[k]+MERGE_RUN<=end and not near[k:np.searchsorted(d,d[k]+MERGE_RUN,side='right')].any()),None)
        if hi<len(p)-2:
            leave=next((d[k] for k in run[::-1] if k>lo and d[k]-MERGE_RUN>=begin and not near[np.searchsorted(d,d[k]-MERGE_RUN):k+1].any()),None)
        if entry is None or leave is None or entry+(MERGE_RUN if lo>1 else 0)+120>leave-(MERGE_RUN if hi<len(p)-2 else 0):continue
        w=np.ones(len(run))
        if lo>1:w=np.minimum(w,(d[run]-entry)/MERGE_RUN)
        if hi<len(p)-2:w=np.minimum(w,(leave-d[run])/MERGE_RUN)
        w=np.clip(w,0,1);w=w*w*(3-2*w)
        full=run[w>.95];keys={matched[k] for k in full}
        if len(keys)<14:continue
        runs.append(dict(indices=run,offset=p[run]*(1-w[:,None])+target[run]*w[:,None],full=full,keys=keys,roadNames=tuple(dict.fromkeys(names[k] for k in run))))
    return p,runs


def fit_candidate(p,runs,surface,city,half):
    path=p.copy()
    for r in runs:path[r['indices']]=r['offset']
    # Smooth any remaining short offset changes and pre-existing sharply
    # tessellated turns in the variant. The original route is not modified.
    for _ in range(10):path[1:-1]=(path[:-2]+2*path[1:-1]+path[2:])*.25
    path3=resample(np.column_stack([path,city.elevation(path)]),1.5)
    direction=np.gradient(path3[:,:2],axis=0);direction/=np.linalg.norm(direction,axis=1)[:,None]
    dist=np.linalg.norm(np.diff(path3[:,:2],axis=0),axis=1)
    if np.any(np.arccos(np.clip(np.sum(direction[:-1]*direction[1:],axis=1),-1,1))>dist/3.6+.02):return None
    if np.max(abs(np.diff(path3[:,2]))/dist)>.185:return None
    line=geo.LineString(path3[:,:2])
    if not line.is_simple:return None
    if any(not surface.covers(rectangle(at,u,half)) for at,u in zip(path3[:,:2],direction)):return None
    # Use a compact 3m path and record exactly where a full second lane was
    # verified, not the shared narrow-route remainder or its lane-change taper.
    final=resample(path3,3)[:,:2]
    base=geo.LineString(p)
    full=geo.STRtree([geo.LineString(path[r['full']]) for r in runs])
    ids=[int(i) for i in np.flatnonzero(geo.distance(geo.points(final),base)>2.35) if i<len(final)-1 and full.query(geo.Point(final[i]),predicate='dwithin',distance=.45).size]
    if not ids:return None
    return final,ids


def supplement(flows,sections,road,blocked,city,fleet,activity):
    if not flows:return []
    half=np.max(np.asarray([m['halfSize'] for m in fleet]),axis=0)+[.055,.035]
    ways=approved_lanes(sections,half)
    if not ways:return []
    index=geo.STRtree([w.line for w in ways])
    nodes=Counter(tuple(p) for w in sections.driving for p in (w.line.coords[0],w.line.coords[-1]))
    junctions=geo.STRtree([geo.Point(p) for p,n in nodes.items() if n>=3])
    surface=continuous(road).difference(geo.union_all(blocked)).buffer(.005);geo.prepare(surface)
    candidates={}
    for i,f in enumerate(flows):
        if f.get('heights') is not None:continue
        p,runs=candidate_runs(f,ways,index,junctions)
        if runs:
            for run in runs:
                # Activity is calculated from actual nearby floor area, not
                # an arbitrary player/camera position. Score distinct lane m.
                run['activity']=float(np.mean([activity.point(p[k]) for k in run['full'][::20]]))
            candidates[i]=(p,runs)
    seen=set();output=[];masses=[]
    while candidates and len(output)<MAX_OUTER_FLOWS:
        best=None
        for i,(p,runs) in candidates.items():
            fresh=[r for r in runs if len(r['keys']-seen)>=12 and len(r['keys']-seen)>=.8*len(r['keys'])]
            score=sum(len(r['keys']-seen)*r['activity'] for r in fresh)
            if score>0 and (best is None or score>best[0]):best=score,i,fresh
        if best is None:break
        _,i,runs=best;p,_=candidates.pop(i)
        result=fit_candidate(p,runs,surface,city,half)
        # A difficult short run must not disqualify an independently valid
        # long segment of the same portal itinerary. Retain the strongest
        # surviving run(s); never publish a failed lateral shift.
        while result is None and len(runs)>1:
            runs=sorted(runs,key=lambda r:len(r['keys'])*r['activity'],reverse=True)[:-1]
            result=fit_candidate(p,runs,surface,city,half)
        if result is None:continue
        xy,ids=result;keys=set.union(*(r['keys'] for r in runs));fresh=len(keys-seen);seen|=keys
        labels=list(dict.fromkeys(n for r in runs for n in r['roadNames']))
        output.append(dict(name='Outer lanes: '+', '.join(labels),points=xy.round(3).tolist(),speed=flows[i]['speed'],spacing=flows[i]['spacing'],_outer=ids))
        masses.append(sum(len(r['keys'])*r['activity'] for r in runs))
        print('Outer lane variant','base',i,'roads',labels,'new signed lane bins',fresh,flush=True)
    if not output:return []
    budget=min(MAX_OUTER_CARS,max(len(output),math.ceil(len(seen)*12/250)))
    demand=np.asarray(masses);desired=np.maximum(0,(budget-len(output))*demand/demand.sum());counts=np.floor(desired).astype(int)+1
    for i in sorted(range(len(counts)),key=lambda i:desired[i]-(counts[i]-1),reverse=True)[:budget-counts.sum()]:counts[i]+=1
    for f,count in zip(output,counts):
        ids=f.pop('_outer');p=np.asarray(f['points']);weights=np.asarray([activity.point(p[i]) for i in ids]);mass=np.cumsum(weights)
        positions=np.linspace(mass[-1]/2/count,mass[-1]*(1-.5/count),count)
        selected=sorted(set(ids[int(i)] for i in np.searchsorted(mass,positions)))
        f['spawns']=selected
    print('Outer lane routes',len(output),'unique signed lane bins',len(seen),'traffic slots',sum(len(f['spawns']) for f in output),flush=True)
    return output
