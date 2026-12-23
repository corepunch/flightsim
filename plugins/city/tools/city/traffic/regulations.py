"""Sparse legal speed and physical merge-priority zones for grade itineraries."""
import numpy as np
import shapely as geo
from city.streets.network import axis
from city.traffic.transport import stations
from city.transport import posted_kph

class Regulations:
    def __init__(self,transport,surface,roads):
        self.transport=transport;self.surface=surface;self.roads=list(roads)
        self.road_index=geo.STRtree([w.line for w in self.roads])
        self.ways={w['name']:(w,r) for w,r in transport.ways}
        self.limits={w['name']:min(float(w.get('speed',20)),posted_kph(w)/3.6) for w,_ in transport.ways}
        self.owners=[]
        for span in transport.spans:self.owners.extend([span.owner]*len(span.quads()))
        slow={}
        def add(p):slow[tuple(np.round(p,2))]=np.asarray(p)
        for way,rows in transport.ways:
            for end,i in [('start',0),('end',len(rows)-1)]:
                spec=way.get('joins',{}).get(end,{})
                if 'street' in spec:add(rows[i,:3])
                elif 'way' in spec:
                    target=self.ways[spec['way']][1];p=np.asarray(spec['at']);k=np.argmin(np.linalg.norm(target[:,:2]-p,axis=1));add(target[k,:3])
        # Crossings only impose low speed where the ordinary roadway and the
        # deck are on the same level. Summit above a bore is not a junction.
        for span in transport.spans:
            line=geo.LineString(span.samples[:,:2]);d=stations(span.samples)
            for i in self.road_index.query(line,predicate='intersects'):
                for p in geo.get_parts(line.intersection(self.roads[i].line)):
                    if p.geom_type!='Point':continue
                    at=line.project(p);h=np.interp(at,d,span.samples[:,2]);xy=np.asarray(p.coords[0])
                    if abs(h-float(transport.city.elevation(xy)))<1.3:add(np.r_[xy,h])
        self.slow=list(slow.values())

    def limit(self,p,y,heading):
        point=geo.Point(p)
        owners=[self.owners[i] for i in self.surface.index.query(point,predicate='dwithin',distance=.02)
                if abs(self.surface.deck_height(i,p)-y)<.45]
        if owners:return min(self.limits[n] for n in owners)
        best=None
        for i in self.road_index.query(point,predicate='dwithin',distance=9):
            way=self.roads[i];station=way.line.project(point);alignment=abs(axis(way.line,station)@heading);distance=way.line.distance(point)
            if distance>way.width/2+.5:continue
            score=distance+3*(1-alignment)
            if best is None or score<best[0]:best=score,way
        return min(20,(best[1].speed or 36)/3.6) if best is not None else 10.

    def speed_zones(self,rows):
        p=rows[:,:2];h=rows[:,2];v=np.gradient(p,axis=0);u=v/np.linalg.norm(v,axis=1)[:,None]
        speeds=np.asarray([self.limit(x,y,a) for x,y,a in zip(p,h,u)])
        d=stations(rows);line=geo.LineString(p)
        for x,z,y in self.slow:
            pt=geo.Point(x,z);s=line.project(pt);closest=np.asarray(line.interpolate(s).coords[0]);yroute=np.interp(s,d,h)
            if np.linalg.norm(closest-[x,z])>13 or abs(yroute-y)>1.3:continue
            # A legal high-speed section is appropriate away from junctions;
            # drivers approach merges/grade-matched connections cautiously.
            mask=(d>=s-50)&(d<=s+35);speeds[mask]=np.minimum(speeds[mask],10)
        # Round *down* to avoid exceeding the signed posted limit.
        speeds=np.floor(speeds*100+1e-6)/100
        breaks=np.r_[0,np.flatnonzero(np.diff(speeds)!=0)+1]
        return [[int(i),float(speeds[i])] for i in breaks]

    def yield_zones(self,rows,group):
        p=rows[:,:2];d=stations(rows);line=geo.LineString(p);v=np.gradient(p,axis=0);u=v/np.linalg.norm(v,axis=1)[:,None]
        result=[]
        for i,edge in enumerate(group):
            way,_=self.ways[edge.name];mark=way.get('yieldAt')
            if mark is None:continue
            if i+1>=len(group):raise ValueError(f'Yield ramp lacks mainline continuation: {edge.name}')
            next_edge=group[i+1];main,axis_rows=self.ways[next_edge.name]
            join=way.get('joins',{}).get('end',{})
            if join.get('way')!=next_edge.name:raise ValueError(f'Yield route does not merge into named mainline: {edge.name}')
            at=np.asarray(join['at']);j=int(np.argmin(np.linalg.norm(axis_rows[:,:2]-at,axis=1)))
            main_u=axis_rows[min(j+1,len(axis_rows)-1),:2]-axis_rows[max(0,j-1),:2]
            downstream=next_edge.samples[1,:2]-next_edge.samples[0,:2];sign=1 if main_u@downstream>0 else -1
            offset=sign*(next_edge.lane+.5)*(main['width']-2)/main['lanes']*axis_rows[:,5]
            lane_xy=axis_rows[:,:2]+axis_rows[:,3:5]*offset[:,None]
            if sign<0:lane_xy=lane_xy[::-1]
            main_lane=geo.LineString(lane_xy)
            onset=line.project(geo.Point(mark))
            if line.distance(geo.Point(mark))>6:raise ValueError(f'Yield mark not on route: {edge.name}')
            begin=int(np.searchsorted(d,max(0,onset-20),side='left'))
            join_d=line.project(geo.Point(next_edge.samples[0,:2]));merged=None
            for k in range(begin,len(p)-3):
                if d[k]>join_d+30:break
                if d[k]<onset-5:continue
                tight=True
                for n in (k,k+1,k+2):
                    q=geo.Point(p[n]);m=main_lane.project(q)
                    if main_lane.distance(q)>.9 or axis(main_lane,m)@u[n]<.95:tight=False;break
                if tight:merged=k;break
            if merged is None or merged<=begin:raise ValueError(f'Yield ramp never joins verified main lane: {edge.name}')
            result.append([begin,merged])
        return result

def layered_rules(transport,names):
    """Signed road samples use actual deck elevation, name and lane direction."""
    for way,rows in transport.ways:
        name=names.setdefault(way['name'],len(names));direction={'both':0,'forward':1,'backward':-1}[way.get('trafficDirection','both')]
        limit=posted_kph(way)
        for x,z,y,rx,rz,scale in rows:
            width=way['width']*scale
            if width<1:continue
            yield (x,z,rz,-rx,width/2,direction,limit,way['lanes'],0,name,y)
