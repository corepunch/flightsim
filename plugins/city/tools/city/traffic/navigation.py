"""Road guidance graph, independent of NPC flow/parking itineraries.

Ordinary street endpoint identities come from the surveyed street network.
Transport shares only declared directional joins, never projected crossings.
Geometry is the road's centre or lane group centre, not an autopilot curve.
"""
from collections import defaultdict
from dataclasses import dataclass

import numpy as np
import shapely as geo
from shapely.ops import substring

from city.streets.network import right
from city.traffic.transport import directed, permits
from city.transport import posted_kph

@dataclass
class Edge:
    begin: tuple
    end: tuple
    name: str
    speed: float
    points: np.ndarray
    source: int
    transport: tuple = ()

    def tangent(self,begin):
        a,b=self.points[:2,:2] if begin else self.points[-2:,:2]
        d=b-a
        return d/np.linalg.norm(d)


def clean(rows):
    p=np.asarray(rows).round(3)
    keep=np.r_[True,np.linalg.norm(np.diff(p[:,:2],axis=0),axis=1)>.021]
    return p[keep]


def ground_key(p):
    # Nodes originate in source-shared vertices (or explicit ramp junction
    # cuts below). No intersection of crossing segments is introduced here.
    return ('ground',*tuple(np.asarray(p).round(4)))


def district_names(plan, frame):
    bounds=[]
    for name,row in plan.get('autoDistricts',{}).items():
        bounds.append({'name':name,'bounds':list(row['bounds'])})
    # Older authored districts are facade rows rather than a polygon. Use the
    # bounds of their actual plots, not an invented rectangle across the city.
    for name,row in plan.get('districts',{}).items():
        corners=[]
        for face in row.get('rows',[]):
            a,b=np.asarray(face['front']);u=(b-a)/np.linalg.norm(b-a)
            inward=right(u)*face['depth'];corners.extend([a,b,a+inward,b+inward])
        if not corners:continue
        points=np.asarray(corners)
        lo=np.maximum(points.min(axis=0),np.asarray(frame.bounds[:2]));hi=np.minimum(points.max(axis=0),np.asarray(frame.bounds[2:]))
        bounds.append(dict(name=name,bounds=[*lo.round(3),*hi.round(3)]))
    return bounds


def build(sections,transport,city,plan,frame):
    """Export directed road-edge geometry, legal turn indices and seconds."""
    segments,terminal=directed(transport) if transport and transport.ways else ([],{})
    ways={way['name']:(way,rows) for way,rows in transport.ways} if transport else {}
    terminals={node:(name,ways[node[0]][1][node[1],:3]) for node,name in terminal.items()}
    edges=[]
    for source,road in enumerate(sections.driving):
        # Same directed sections as traffic, with the original posted speed.
        original=road.line
        if road.tags.get('access') in ('no','private') or road.tags.get('motor_vehicle') in ('no','private'):continue
        pieces=geo.get_parts(original.difference(transport.deep_cut)) if transport and not transport.deep_cut.is_empty else [original]
        for piece in pieces:
            if piece.geom_type!='LineString' or piece.length<.05:continue
            # GEOS preserves the orientation of most difference operations;
            # guarantee it before using the source one-way direction.
            if original.project(geo.Point(piece.coords[0]))>original.project(geo.Point(piece.coords[-1])):piece=geo.reverse(piece)
            cuts=[0,piece.length]
            for name,p in terminals.values():
                point=geo.Point(p[:2]);
                if road.tags.get('name','')!=name or piece.distance(point)>.2:continue
                station=piece.project(point)
                if .025<station<piece.length-.025:cuts.append(station)
            cuts=sorted(set(round(float(c),6) for c in cuts))
            for lo,hi in zip(cuts,cuts[1:]):
                if hi-lo<.05:continue
                line=substring(piece,lo,min(hi,piece.length))
                if line.geom_type!='LineString':continue
                xy=geo.get_coordinates(geo.segmentize(line,8))
                rows=clean(np.column_stack([xy,city.elevation(xy)]))
                if len(rows)<2:continue
                # Ground nodes are exact shared source vertices, despite
                # floating interpolation of the terrain profile.
                begin,end=ground_key(rows[0,:2]),ground_key(rows[-1,:2])
                speed=max(3,road.speed/3.6) if road.speed else 9.
                name=road.tags.get('name','')
                if road.direction>=0:edges.append(Edge(begin,end,name,speed,rows,source))
                if road.direction<=0:edges.append(Edge(end,begin,name,speed,rows[::-1].copy(),source))
    ground_count=len(edges)
    # Group only lanes sharing the same named span and directed endpoint
    # identities. Drivers can choose the correct lane within a corridor;
    # legal ramp access remains constrained by the real outer-lane permits.
    groups=defaultdict(list)
    for segment in segments:groups[(segment.begin,segment.end,segment.name)].append(segment)
    for (begin,end,name),lanes in groups.items():
        rows=np.mean([lane.samples for lane in lanes],axis=0)
        # Preserve the original grade stations through bends and slopes.
        rows=clean(rows)
        if len(rows)<2:raise ValueError(f'Navigation empty transport segment {name}')
        spec=ways[name][0]
        speed=min(spec.get('speed',20),posted_kph(spec)/3.6)
        edges.append(Edge(('transport',*begin),('transport',*end),name,speed,rows,-1,tuple(lanes)))
    starts=defaultdict(list)
    for i,e in enumerate(edges):starts[e.begin].append(i)
    nexts=[{} for e in edges]
    def join(i,j,delay):
        a,b=edges[i],edges[j]
        gap=np.linalg.norm(a.points[-1,:2]-b.points[0,:2]);delta=abs(a.points[-1,2]-b.points[0,2])
        if i==j:return
        if gap>14 or delta>1.2:raise ValueError(f'Navigation invalid join {a.name} -> {b.name}: {gap:.2f}m, grade {delta:.2f}m')
        nexts[i][j]=round(delay,2)
    for i,e in enumerate(edges):
        same=starts[e.end]
        for j in same:
            b=edges[j]
            if e.transport:
                if any(permits(a,lane) for a in e.transport for lane in b.transport):join(i,j,1 if e.name==b.name else 3)
            else:
                cos=float(e.tangent(False)@b.tangent(True))
                if cos>-.55:join(i,j,1+3*(1-cos)+(1.5 if e.name!=b.name else 0))
        # Physical cul-de-sacs must not trap guidance; only reverse at the
        # true end of the same bidirectional street, not at a grade crossing.
        if not e.transport and not nexts[i] and len(same)==1:
            j=same[0];b=edges[j]
            if e.source==b.source and e.begin==b.end:join(i,j,10)
    # Portals are authored physical terminals. Connect only the named street
    # at <20cm and compatible travel direction, as in the actual lane fitter.
    for key,(name,p) in terminals.items():
        node=('transport',*key)
        incoming=[i for i in range(ground_count) if edges[i].name==name and np.linalg.norm(edges[i].points[-1,:2]-p[:2])<.2]
        outgoing=[i for i in range(ground_count) if edges[i].name==name and np.linalg.norm(edges[i].points[0,:2]-p[:2])<.2]
        enters=[i for i in range(ground_count,len(edges)) if edges[i].begin==node]
        leaves=[i for i in range(ground_count,len(edges)) if edges[i].end==node]
        for j in enters:
            compatible=[i for i in incoming if edges[i].tangent(False)@edges[j].tangent(True)>.65]
            if not compatible:raise ValueError(f'Navigation missing inbound portal {name}: {p}')
            for i in compatible:join(i,j,2)
        for i in leaves:
            compatible=[j for j in outgoing if edges[i].tangent(False)@edges[j].tangent(True)>.65]
            if not compatible:raise ValueError(f'Navigation missing outbound portal {name}: {p}')
            for j in compatible:join(i,j,2)
    return dict(version=1,edges=[dict(name=e.name,speed=round(e.speed,3),points=e.points.tolist(),
                   next=[[j,c] for j,c in sorted(nexts[i].items())]) for i,e in enumerate(edges)],districts=district_names(plan,frame))
