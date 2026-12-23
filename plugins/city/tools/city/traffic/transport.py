"""Finite grade-separated through trips with explicit, physical ramp junctions.

The transport structure supplies deck stations/width and named joins. A
projected crossing is never a graph node. Ordinary portal legs use the same
mapped directed street graph and clearance fitter as the base traffic cook.
"""
from collections import defaultdict
from dataclasses import dataclass, replace
import heapq
import math

import numpy as np
import shapely as geo
from shapely.ops import substring
from city.streets.network import axis, rectangle
from city.traffic.routes import track, continuous


def stations(rows):
    return np.r_[0,np.cumsum(np.linalg.norm(np.diff(rows[:,:2],axis=0),axis=1))]


def slice_rows(rows,lo,hi):
    d=stations(rows)
    if not 0<=lo<hi<=d[-1]+.0001: raise ValueError('Invalid transport lane slice')
    at=np.r_[lo,d[(d>lo+.001)&(d<hi-.001)],hi]
    return np.column_stack([np.interp(at,d,rows[:,j]) for j in range(rows.shape[1])])


def resample(rows,step):
    d=stations(rows)
    at=np.linspace(0,d[-1],max(3,math.ceil(d[-1]/step)+1))
    return np.column_stack([np.interp(at,d,rows[:,j]) for j in range(3)])


@dataclass
class Segment:
    begin: tuple
    end: tuple
    name: str
    lane: int
    count: int
    samples: np.ndarray


def directed(transport):
    """Split only authored joins; union node identities despite a taper offset."""
    ways={way['name']:(way,rows) for way,rows in transport.ways if way.get('traffic',True)}
    if not ways: return [],{}
    stops={name:{0,len(rows)-1} for name,(_,rows) in ways.items()}
    names={}; streets={}
    def root(key):
        names.setdefault(key,key)
        while key!=names[key]: key=names[key]
        return key
    def join(a,b):
        aa,bb=root(a),root(b)
        if aa!=bb:names[bb]=aa
    for name,(way,rows) in ways.items():
        for end,i in [('start',0),('end',len(rows)-1)]:
            spec=way.get('joins',{}).get(end,{})
            if 'street' in spec: streets[(name,i)]=spec['street'];continue
            target=spec.get('way'); at=spec.get('at')
            if target not in ways or len(at or [])!=2: raise ValueError(f'Unconnected transport endpoint {name}:{end}')
            other_way,other=ways[target]
            j=int(np.argmin(np.linalg.norm(other[:,:2]-at,axis=1)))
            if np.linalg.norm(other[j,:2]-at)>.12 or np.linalg.norm(other[j,:2]-rows[i,:2])>(way['width']+other_way['width'])/2+.1 or abs(other[j,2]-rows[i,2])>.5:
                raise ValueError(f'Nonphysical transport join {name}:{end} to {target}')
            stops[target].add(j);join((name,i),(target,j))
    terminal={root(node):street for node,street in streets.items()}
    segments=[]
    for name,(way,rows) in ways.items():
        ordered=sorted(stops[name]);direction=way.get('trafficDirection','both')
        if direction not in ('both','forward','backward'):raise ValueError(f'Invalid lane direction {name}')
        signs=(-1,1) if direction=='both' else ((1,) if direction=='forward' else (-1,))
        count=way['lanes']//2 if direction=='both' else way['lanes']
        for a,b in zip(ordered,ordered[1:]):
            for sign in signs:
                for lane in range(count):
                    # Tapered lane centrelines start inside the actual width;
                    # their merge splice is fitted to the union of open surfaces.
                    edge=rows[a:b+1]; lateral=lane+.5 if direction=='both' else lane+.5-count*.5
                    offset=sign*lateral*(way['width']-2)/way['lanes']*edge[:,5]
                    points=np.column_stack([edge[:,:2]+edge[:,3:5]*offset[:,None],edge[:,2]])
                    begin,end=root((name,a)),root((name,b))
                    if sign<0:begin,end,points=end,begin,points[::-1].copy()
                    segments.append(Segment(begin,end,name,lane,count,points))
    return segments,terminal


def permits(a,b):
    u=a.samples[-1,:2]-a.samples[-2,:2];v=b.samples[1,:2]-b.samples[0,:2]
    if float(u@v)/(np.linalg.norm(u)*np.linalg.norm(v))<-.35:return False
    if a.count==b.count:return a.lane==b.lane
    # A single branch joins/leaves the outer lane, never across all lanes.
    return a.lane==a.count-1 and b.lane==b.count-1


def trips(segments,terminal):
    links=defaultdict(list)
    for i,e in enumerate(segments):links[e.begin].append(i)
    def visit(path,seen):
        a=segments[path[-1]]
        if a.end in terminal:
            if a.end!=segments[path[0]].begin:yield path
            return
        if a.end in seen:return
        for j in links[a.end]:
            if permits(a,segments[j]):yield from visit(path+[j],seen|{a.end})
    for i,e in enumerate(segments):
        if e.begin in terminal:yield from visit([i],{e.begin})


def portal_leg(edges,street,point,tangent,frame,*,incoming):
    """Find a compatible real street and shortest legal portal path."""
    p=geo.Point(point)
    # Reverse the graph for an inbound search; preserve original edge IDs
    # and lane offset when returning the ground leg in driving direction.
    candidates=[]
    for i,e in enumerate(edges):
        if e.name!=street or e.line.distance(p)>.2:continue
        d=e.line.project(p);u=axis(e.line,d)
        if u@tangent<.65:continue
        candidates.append((i,d))
    starts=defaultdict(list)
    for i,e in enumerate(edges):starts[e.line.coords[-1 if incoming else 0]].append(i)
    best=None
    for i,d in candidates:
        e=edges[i];portion=substring(e.line,0,d) if incoming else substring(e.line,d,e.line.length)
        if portion.geom_type!='LineString' or portion.length<.05:continue
        queue=[(portion.length,(i,))];seen=set()
        while queue:
            cost,path=heapq.heappop(queue);j=path[-1]
            if j in seen:continue
            seen.add(j);k=edges[j];node=k.line.coords[0 if incoming else -1]
            if frame.boundary.distance(geo.Point(node))<.01:
                ground=[edges[n] for n in (path[::-1] if incoming else path)]
                ground[-1 if incoming else 0]=replace(e,line=portion)
                if best is None or cost<best[0]:best=cost,ground
                break
            prior=axis(k.line,0 if incoming else k.line.length)
            for n in starts[node]:
                if n in seen:continue
                q=edges[n];u=axis(q.line,q.line.length if incoming else 0);cos=float(prior@u)
                if cos<-.55:continue
                penalty=80*(1-cos)+600*(q.name!=k.name)
                heapq.heappush(queue,(cost+q.line.length+penalty,path+(n,)))
    return best[1] if best else None


class Surfaces:
    def __init__(self,transport,road,blocked):
        self.city=transport.city;self.failure=''
        self.ground=continuous(road).difference(geo.union_all(blocked+[transport.cut])).buffer(.005)
        geo.prepare(self.ground)
        self.quads=[];triangles=[]
        for span in transport.spans:
            self.quads.extend(span.quads())
            center=span.samples[:,:3]
            side=np.column_stack([span.samples[:,3:5]*span.samples[:,5:6]*span.width/2,np.zeros(len(center))])
            left,right=center-side,center+side
            # This is the exact split from CityMap.readBridge: [l,r,q],
            # [l,q,s]. Cross-section endpoints have the same station height.
            # Centerline projection creates jumps on the outer lane of a
            # curved incline, when adjacent projected segments disagree.
            triangles.extend([[l,r,q],[l,q,s]] for l,r,q,s in zip(left[:-1],right[:-1],right[1:],left[1:]))
        self.index=geo.STRtree(self.quads)
        self.triangles=np.asarray(triangles)
        if triangles:
            origin=self.triangles[:,:,0,:2]
            edges=np.stack([self.triangles[:,:,1,:2]-origin,self.triangles[:,:,2,:2]-origin],axis=-1)
            if np.any(abs(np.linalg.det(edges))<1e-6):raise ValueError('Degenerate transport deck triangle')
            self.origin=origin;self.inverse=np.linalg.inv(edges)
    def deck_height(self,i,p):
        tri=self.triangles[i]
        v=np.einsum('tij,tj->ti',self.inverse[i],p-self.origin[i])
        weights=np.column_stack([1-v.sum(axis=1),v]);inside=np.min(weights,axis=1)
        k=int(np.argmax(inside))
        if inside[k]>=-1e-5:return float(weights[k]@tri[k,:,2])
        # The body can overlap an adjacent quad without its center being
        # inside it. Use the actual nearest triangle edge's height rather
        # than extrapolating a plane outside the road.
        edge=np.roll(tri,-1,axis=1)-tri
        t=np.clip(np.sum((p-tri[:,:,:2])*edge[:,:,:2],axis=2)/np.sum(edge[:,:,:2]**2,axis=2),0,1)
        closest=tri+t[:,:,None]*edge
        n=np.argmin(np.sum((closest[:,:,:2]-p)**2,axis=2))
        return float(closest.reshape(-1,3)[n,2])
    def level(self,p,expected):
        point=geo.Point(p);ground=float(self.city.elevation(p));levels=[]
        if self.ground.covers(point):levels.append(ground)
        for i in self.index.query(point,predicate='dwithin',distance=.015): levels.append(self.deck_height(i,p))
        return min(levels,key=lambda y:abs(y-expected)) if levels else None
    def fit(self,rows,half,*,step=1.5):
        rows=resample(rows,step);tangent=np.gradient(rows[:,:2],axis=0);length=np.linalg.norm(tangent,axis=1)
        if min(length)<.001:self.failure='duplicate point';return None
        direction=tangent/length[:,None]
        # Profile paths must not jump to the nearby crossing road's height.
        heights=[]
        for p,u,expected in zip(rows[:,:2],direction,rows[:,2]):
            at=self.level(p,expected)
            if at is None or abs(at-expected)>.55:self.failure=f'height at {p.round(2)}: expected {expected:.2f} got {at}';return None
            body=rectangle(p,u,half)
            ground_ok=abs(float(self.city.elevation(p))-at)<.55
            if not (ground_ok and self.ground.covers(body)):
                parts=[self.quads[i] for i in self.index.query(body,predicate='intersects') if abs(self.deck_height(i,p)-at)<.85]
                if ground_ok:parts.append(self.ground.intersection(body.buffer(.1)))
                if not parts or not geo.union_all(parts).buffer(.015).covers(body):self.failure=f'body clearance at {p.round(2)} level {at:.2f}';return None
            heights.append(at)
        rows[:,2]=heights
        distance=np.linalg.norm(np.diff(rows[:,:2],axis=0),axis=1)
        grade=abs(np.diff(rows[:,2]))/distance
        if np.max(grade)>.185:self.failure=f'grade {max(grade):.2f} at {rows[np.argmax(grade),:2].round(2)}';return None
        # All existing fleet models must turn without exceeding their lock.
        turns=np.arccos(np.clip(np.sum(direction[:-1]*direction[1:],axis=1),-1,1))
        if np.any(turns>distance/3.6+.02):self.failure=f'curvature at {rows[np.argmax(turns-distance/3.6),:2].round(2)}';return None
        return rows


def splice(a,b,surface,half):
    distance=np.linalg.norm(a[-1,:2]-b[0,:2]);u=a[-1,:2]-a[-2,:2];v=b[1,:2]-b[0,:2]
    if distance<.05 and u@v/(np.linalg.norm(u)*np.linalg.norm(v))>.985:
        return np.vstack([a,b[1:]])
    da,db=stations(a)[-1],stations(b)[-1]
    margins=sorted({max(10,distance*3),16,24,36,48,60})
    pairs=sorted(((i,j) for i in margins for j in margins),key=lambda p:(sum(p)+abs(p[0]-p[1])*.15,p[0]))
    for ma,mb in pairs:
        if da<ma+8 or db<mb+8:continue
        left=slice_rows(a,0,da-ma);right=slice_rows(b,mb,db)
        p,q=left[-1,:2],right[0,:2];u=p-left[-2,:2];u/=np.linalg.norm(u);v=right[1,:2]-q;v/=np.linalg.norm(v)
        span=np.linalg.norm(q-p);reach=span*.36
        t=np.linspace(0,1,max(8,math.ceil(span)+1))[:,None];s=1-t
        xy=s**3*p+3*s*s*t*(p+u*reach)+3*s*t*t*(q-v*reach)+t**3*q
        expected=(1-t[:,0])*left[-1,2]+t[:,0]*right[0,2]
        seam=surface.fit(np.column_stack([xy,expected]),half,step=.8)
        if seam is not None:return np.vstack([left[:-1],seam,right[1:]])
    return None


def completed(transport,edges,road,blocked,frame,fleet,roads=None):
    """Explicit transport paths, extended to real directional map portals."""
    segments,terminal=directed(transport)
    if not segments:return []
    surface=Surfaces(transport,road,blocked)
    regulations=None
    if roads is not None:
        from city.traffic.regulations import Regulations
        regulations=Regulations(transport,surface,roads)
    half=np.max(np.asarray([m['halfSize'] for m in fleet]),axis=0)+[.055,.035]
    clear=continuous(road).difference(geo.union_all(blocked)).buffer(-1.06,quad_segs=3)
    preferred=continuous(road).difference(geo.union_all(blocked)).buffer(-1.30,quad_segs=3)
    boundary=geo.STRtree([geo.LineString([a,b]) for ring in geo.get_rings(geo.get_parts(preferred)) for a,b in zip(ring.coords,ring.coords[1:])]);geo.prepare(clear);geo.prepare(preferred)
    ways={way['name']:rows for way,rows in transport.ways}
    def terminal_center(e,begin):
        rows=ways[e.name];node=e.begin if begin else e.end
        # Only endpoints annotated as ground street joins become terminals.
        point=e.samples[0 if begin else -1,:2]
        return rows[np.argmin(np.linalg.norm(rows[:,:2]-point,axis=1)),:2]
    cache={}
    def ground(e,incoming):
        node=e.begin if incoming else e.end;point=terminal_center(e,incoming)
        p=e.samples[:,:2];u=p[1]-p[0] if incoming else p[-1]-p[-2];u/=np.linalg.norm(u)
        key=node,incoming,tuple(np.round(u,2))
        if key in cache:return cache[key]
        path=portal_leg(edges,terminal[node],point,u,frame,incoming=incoming)
        if not path:raise ValueError(f'No directed ground portal connection for {terminal[node]}')
        line=track(path,clear,preferred,boundary,frame,portals=False)
        if line is None:raise ValueError(f'No fitted ground approach for {terminal[node]}')
        pts=geo.get_coordinates(geo.line_interpolate_point(line,np.linspace(0,line.length,max(3,math.ceil(line.length/1.5)+1))))
        # The portal leg may turn onto a perpendicular city street. Round
        # tight tessellation corners further; the full-width sweep below is
        # authoritative and rejects a smoothing that leaves real pavement.
        for _ in range(12):pts[1:-1]=(pts[:-2]+2*pts[1:-1]+pts[2:])*.25
        result=np.column_stack([pts,transport.city.elevation(pts)])
        d=stations(result)[-1]
        result=slice_rows(result,4 if incoming else 0,d if incoming else d-4)
        cache[key]=result
        return result
    routes=[]
    for path in trips(segments,terminal):
        group=[segments[i] for i in path];a,b=group[0],group[-1]
        label=f'{terminal[a.begin]} → '+ ' → '.join(dict.fromkeys(e.name for e in group))+f' → {terminal[b.end]} lane {a.lane+1}'
        parts=[ground(a,True),*[e.samples for e in group],ground(b,False)];joined=parts[0]
        for part in parts[1:]:
            joined=splice(joined,part,surface,half)
            if joined is None:raise ValueError(f'Unfitted transport ramp: {label}: {surface.failure}')
        valid=surface.fit(joined,half)
        if valid is None:raise ValueError(f'Transport route sweeps outside drivable same-level surface: {label}: {surface.failure}')
        if max(frame.boundary.distance(geo.Point(p)) for p in (valid[0,:2],valid[-1,:2]))>10 or np.linalg.norm(valid[0,:2]-valid[-1,:2])<50 or stations(valid)[-1]<400:
            raise ValueError(f'Transport route is not a real through trip: {label}')
        valid=resample(valid,3)
        print('Transport flow',label,'metres',round(stations(valid)[-1]),'grade',round(float(np.max(abs(np.diff(valid[:,2]))/np.linalg.norm(np.diff(valid[:,:2],axis=0),axis=1))),3),flush=True)
        # Select candidate positions on real transport decks, not the long
        # ordinary-street portal legs. Point indices survive JSON quantization.
        indices=[]
        for i,p in enumerate(valid[:-1,:2]):
            nearby=surface.index.query(geo.Point(p),predicate='intersects')
            if any(abs(surface.deck_height(j,p)-valid[i,2])<.3 for j in nearby):indices.append(i)
        row=dict(name=label,points=valid[:,:2].round(3).tolist(),heights=valid[:,2].round(3).tolist(),speed=10,spacing=70,_candidates=indices)
        if regulations:
            row['speedZones']=regulations.speed_zones(valid)
            yields=regulations.yield_zones(valid,group)
            if yields:row['yieldZones']=yields
        routes.append(row)
    if not routes:raise ValueError('Authored transport has no complete portal-to-portal lane trips')
    return routes


def seed(routes,limit=48):
    # Each lane itinerary gets an even share. A branch and its through route
    # may share part of an actual lane; do not seed coincident cars on it.
    candidates=[f.pop('_candidates') for f in routes];points=[np.asarray(f['points']) for f in routes]
    placed=[];n=0
    for f in routes:f['spawns']=[]
    shares=[limit//len(routes)+(i<limit%len(routes)) for i in range(len(routes))]
    for i,(flow,ids,p,share) in enumerate(zip(routes,candidates,points,shares)):
        if not ids:continue
        d=stations(p);begin,end=d[ids[0]],d[ids[-1]]
        for at in np.linspace(begin+(end-begin)/max(2,2*share),end-(end-begin)/max(2,2*share),share):
            for j in sorted(ids,key=lambda x:abs(d[x]-at)):
                q=p[j];u=p[j+1]-q;u/=np.linalg.norm(u);height=flow['heights'][j]
                if abs(d[j]-at)>85 or any(np.linalg.norm(q-r)<18 and abs(y-height)<2.25 and u@v>.7 for r,y,v in placed):continue
                if j in flow['spawns']:continue
                flow['spawns'].append(j);placed.append((q,height,u));n+=1;break
        flow['spawns'].sort()
    print('Transport traffic slots',n,'across',len(routes),'validated itineraries',flush=True)
    return n


def ground_surface(transport,road):
    # The geometry compiler owns this physical ground exclusion; do not make
    # a second, slightly different drawing or collision rule here.
    return road.difference(transport.deep_cut) if not transport.deep_cut.is_empty else road


def ground_runs(flow,elevation):
    p=np.asarray(flow['points']);profile=flow.get('heights')
    if profile is None:return [geo.LineString(p)]
    on_ground=np.abs(np.asarray(profile)-elevation(p))<1.3
    shared=np.flatnonzero(on_ground[:-1]&on_ground[1:]);runs=np.split(shared,np.flatnonzero(np.diff(shared)>1)+1)
    return [geo.LineString(p[run[0]:run[-1]+2]) for run in runs if len(run)]
