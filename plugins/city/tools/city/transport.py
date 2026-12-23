"""Layered metropolitan road corridors: one station profile drives deck, traffic and cuts."""
from dataclasses import dataclass
import math
import struct
import numpy as np
import shapely as geo
from city.terrain.mesh import PLAN_UNIT

# World pack VIL8 span modes; terrain CUT is a non-rendered surveyed bed.
CUT, TUNNEL, VIADUCT, SUSPENSION = 1,2,3,4
VOID = 250
MODES = dict(cut=CUT,tunnel=TUNNEL,viaduct=VIADUCT,suspension=SUSPENSION)
CLEAR_HEIGHT = 5.3


def posted_kph(way):
    """Signed public limit shared by road signs, routing, and NPC policy.

    Authored speed is the design cap in m/s; round the default sign to the
    nearest 5km/h. Drivers never exceed either design cap or posted limit.
    """
    speed=way.get('speed',20)
    if type(speed) not in (int,float) or not math.isfinite(speed) or not 1<=speed<=20:
        raise ValueError(f'Invalid transport design speed: {way.get("name")}')
    value=way.get('limitKph',max(5,int(5*round(speed*3.6/5))))
    if type(value) is not int or not 5<=value<=100:
        raise ValueError(f'Invalid transport posted limit: {way.get("name")}')
    return value

@dataclass
class Span:
    mode: int
    width: float
    lanes: int
    samples: np.ndarray # x,z, road elevation, right x,z, width scale
    owner: str
    openings: np.ndarray | None = None
    landings: np.ndarray | None = None

    def quads(self):
        p=self.samples[:,:2]; r=self.samples[:,3:5]*self.samples[:,5:6]*self.width/2
        return [geo.Polygon([a-l,a+l,b+m,b-m]) for a,b,l,m in zip(p,p[1:],r,r[1:])]

    def packet(self,city):
        data=bytearray(struct.pack('<HfBBB',len(self.samples),self.width,self.lanes,1,self.mode))
        distance=0.0; last_pier=-40.
        for i,(x,z,y,rx,rz,scale) in enumerate(self.samples):
            if i:
                distance+=float(np.linalg.norm(self.samples[i,:2]-self.samples[i-1,:2]))
            rise=max(0.,float(y-city.elevation([x,z])))
            pier=self.mode==VIADUCT and rise>2.8 and distance-last_pier>=28 and i<len(self.samples)-1
            if pier:last_pier=distance
            flags=int(pier)|(int(self.openings[i]) if self.openings is not None else 0)
            if self.landings is not None and self.landings[i]:flags|=8
            data.extend(struct.pack('<7fB',x,z,y,rx,rz,rise,scale,flags))
        return data


def dense(points,city,width,profile):
    def height(p):
        if p[2] is None: return float(city.elevation(p[:2]))
        if isinstance(p[2],str): return profile(p[2],p[:2])
        return p[2]
    a=np.asarray([[p[0],p[1],height(p),(p[3]/width if len(p)>3 else 1.)] for p in points],dtype=float)
    rows=[]
    for p,q in zip(a,a[1:]):
        length=np.linalg.norm(q[:2]-p[:2])
        if length<=.01:raise ValueError('Zero transport station')
        steps=max(1,math.ceil(length/5))
        rows.extend(p+(q-p)*t/steps for t in range(steps))
    rows.append(a[-1]);return np.asarray(rows)


class Transport:
    def __init__(self,plan,city):
        self.city=city; self.spans=[]; self.ways=[]; self.cuts=[]; self.route_rows=[]; self.lamps=[]
        frame=geo.box(*city.low,*-city.low)
        def profile(name,point):
            for existing,data in self.ways:
                if existing['name']!=name:continue
                a,b=data[:-1,:2],data[1:,:2];edge=b-a
                f=np.clip(np.sum((point-a)*edge,axis=1)/np.sum(edge*edge,axis=1),0,1)
                i=np.argmin(np.sum((a+edge*f[:,None]-point)**2,axis=1))
                return float(data[i,2]*(1-f[i])+data[i+1,2]*f[i])
            raise ValueError(f'Unknown joined deck profile {name}')

        for way in plan.get('transportWays',[]):
            posted_kph(way)
            width,lanes=way['width'],way['lanes']
            if not (4.5<=width<=20 and lanes in (1,2,4,6) and width>=lanes*2.9+1):
                raise ValueError(f'Invalid transport road width: {way["name"]}')
            sections=[]; rows=[]
            for leg in way['sections']:
                data=dense(leg['stations'],city,width,profile)
                mode=MODES[leg['kind']]
                if len(rows) and not np.allclose(rows[-1],data[0],atol=.001):raise ValueError('Transport seam mismatch')
                start=max(0,len(rows)-1)
                rows.extend(data[1:] if rows else data)
                sections.append((mode,start,len(rows)))
            rows=np.asarray(rows)
            planar=rows[:,:2];delta=np.diff(planar,axis=0);length=np.linalg.norm(delta,axis=1)
            if np.max(abs(np.diff(rows[:,2]))/length)>.13:raise ValueError(f'Excessive grade on {way["name"]}')
            tangent=delta/length[:,None]
            u=np.vstack((tangent[0],tangent[:-1]+tangent[1:],tangent[-1]))
            u/=np.linalg.norm(u,axis=1)[:,None]
            right=np.stack([-u[:,1],u[:,0]],axis=1)
            samples=np.column_stack([rows[:,:3],right,rows[:,3]])
            for mode,a,b in sections:
                span=Span(mode,width,lanes,samples[a:b],way['name'])
                cover=geo.union_all(span.quads())
                if not cover.is_valid or not frame.covers(cover.buffer(.2)):
                    raise ValueError(f'Transport corridor exceeds boundary: {way["name"]}')
                if mode==CUT:self.cuts.append(cover)
                if mode==TUNNEL:
                    roof=span.samples[:,2]+CLEAR_HEIGHT+.35
                    left=span.samples[:,:2]-span.samples[:,3:5]*(width/2)
                    rightEdge=span.samples[:,:2]+span.samples[:,3:5]*(width/2)
                    if np.min(np.minimum(city.elevation(left),city.elevation(rightEdge))-roof)<.25:
                        raise ValueError(f'Tunnel not below ground: {way["name"]}')
                self.spans.append(span)
            self.ways.append((way,samples))
            for mode,a,b in sections:
                if mode==TUNNEL:continue
                t=samples[a:b]
                distance=np.r_[0,np.cumsum(np.linalg.norm(np.diff(t[:,:2],axis=0),axis=1))]
                for station in np.arange(25,distance[-1]-20,32):
                    i=int(np.searchsorted(distance,station))
                    if t[i,5]<.98:continue
                    p=t[i,:2]+t[i,3:5]*(width/2-.4)
                    # Do not place furniture at the mouth of a branch/merge.
                    if way.get('traffic',True):
                        self.lamps.append(dict(kind='lamp',point=p.tolist(),deckLevel=float(t[i,2]),
                                               yaw=float(math.atan2(-t[i,3],-t[i,4])),scale=1,variant=2,owner=way['name']))

        self.cut=geo.union_all(self.cuts,grid_size=PLAN_UNIT)

        # Surface reservations prevent a later planting/furnishing pass
        # from placing a trunk or a cabinet in an approach or on a low ramp.
        ground=[];landings=[]
        for span in self.spans:
            if span.mode==TUNNEL or span.mode==SUSPENSION:continue
            if span.mode==CUT: ground.extend(span.quads());continue
            rise=span.samples[:,2]-city.elevation(span.samples[:,:2])
            ground.extend(q for i,q in enumerate(span.quads()) if min(rise[i:i+2])<7)
            if span.mode==VIADUCT:
                # Near-grade viaduct landings are embedded in their actual
                # terrain, not a second surface through which grass bleeds.
                # Sample the two cross sections and their middle (corners,
                # center). The 5m survey grid and deck stations share scale.
                data=span.samples; mid=(data[:-1]+data[1:])*.5
                def clearance(rows):
                    side=rows[:,3:5]*rows[:,5:6]*span.width/2
                    z=np.column_stack([city.elevation(rows[:,:2]+side*sign)-rows[:,2] for sign in (-1,0,1)])
                    return np.max(z,axis=1)
                ends=clearance(data);hits=np.maximum(np.maximum(ends[:-1],ends[1:]),clearance(mid))>=-.02
                span.landings=np.r_[hits,False]
                landings.extend(q for q,hit in zip(span.quads(),hits) if hit)
        deep=[]
        for span in self.spans:
            if span.mode!=CUT:continue
            mid=(span.samples[:-1,:3]+span.samples[1:,:3])*.5
            mismatch=np.abs(mid[:,2]-city.elevation(mid[:,:2]))
            deep.extend(q for i,q in enumerate(span.quads()) if mismatch[i]>.65)
        self.render_cut=geo.union_all([*self.cuts,*landings],grid_size=PLAN_UNIT)
        self.deep_cut=geo.union_all(deep,grid_size=PLAN_UNIT)
        self.ground_reserve=geo.union_all(ground,grid_size=PLAN_UNIT)

    def verify(self,buildings,road,water):
        obstacles=geo.STRtree([p for p,_,_ in buildings])
        corridors={}
        for span in self.spans:
            if span.mode==TUNNEL:continue
            shape=geo.union_all(span.quads())
            if obstacles.query(shape,predicate='intersects').size:
                raise ValueError(f'New road overlaps existing lot: {span.owner}')
            if span.mode==SUSPENSION and water.intersection(shape).area<shape.area*.55:
                raise ValueError('Suspension span lacks a genuine water crossing')
            corridors.setdefault(span.owner,[]).append(shape)
        corridors={k:geo.union_all(v) for k,v in corridors.items()}
        for span in self.spans:
            if span.mode==TUNNEL:continue
            # Mark actual same-height shoulder openings. A taper joins its
            # neighbouring carriageway instead of inheriting a solid line
            # or guardrail through the mouth of a ramp.
            others=geo.union_all([g for k,g in corridors.items() if k!=span.owner])
            flags=np.zeros(len(span.samples),dtype='u1')
            for i,(x,z,y,rx,rz,scale) in enumerate(span.samples):
                for sign,bit in ((-1,2),(1,4)):
                    p=np.array([x,z])+sign*np.array([rx,rz])*span.width*scale*.5
                    side=geo.Point(p)
                    ground=float(self.city.elevation(p))
                    if abs(y-ground)<.45 and (others.dwithin(side,.5) or road.dwithin(side,.3)):
                        flags[i]|=bit
            span.openings=flags
        self.lamps[:]=[r for r in self.lamps if not any(k!=r['owner'] and g.dwithin(geo.Point(r['point']),.45)
                        for k,g in corridors.items()) and not (road.dwithin(geo.Point(r['point']),.35)
                        and abs(r['deckLevel']-self.city.elevation(r['point']))<.45)]

    def routes(self):
        """Four lane-center offsets; graph agent may join verified access legs."""
        for way,rows in self.ways:
            if not way.get('traffic',True):continue
            # One lane per direction for the local bridge connection, two on
            # the full four-lane artery when explicitly requested.
            count=max(1,way['lanes']//2)
            travel=way['width']-2.0
            for sign in ((1,) if way.get('trafficDirection')=='forward' else (-1,1)):
                for lane in range(count):
                    offset=0 if way['lanes']==1 else sign*(lane+.5)*travel/way['lanes']
                    p=rows[:,:2]+rows[:,3:5]*(offset*rows[:,5:6])
                    h=rows[:,2]
                    if sign<0:p,h=p[::-1],h[::-1]
                    yield dict(points=p.round(3).tolist(),heights=h.round(3).tolist(),speed=way.get('speed',20),spacing=30,name=way['name'])

    def packets(self):
        return [span.packet(self.city) for span in self.spans]
