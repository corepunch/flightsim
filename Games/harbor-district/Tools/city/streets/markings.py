"""Lane dividers and intersection approaches for the district street network."""
import math

import numpy as np
import shapely as geo

from city.survey import number
from city.terrain.mesh import parts


def zebra(area,u):
    """Keep the original direction across islands, with paint at both curbs."""
    v = np.array([-u[1],u[0]])
    for p in parts(area):
        points = geo.get_coordinates(p)
        lo,hi = min(points@u),max(points@u)
        across = points@v
        a,b = v*(min(across)-.01),v*(max(across)+.01)
        count = max(1,round(hi-lo+.5))
        step = (hi-lo)/(2*count-1)
        for start in np.linspace(lo,hi-step,count):
            x,y = u*start,u*(start+step)
            yield geo.Polygon([a+x,b+x,b+y,a+y]).intersection(p)


def direction(line,d):
    v = np.subtract(line.interpolate(min(line.length,d+.7)).coords[0],
                    line.interpolate(max(0,d-.7)).coords[0])
    return v/max(.00001,np.linalg.norm(v))


def junctions(network,road):
    """Distance to the crossing axis and clearance to the near side of its pavement."""
    line = road.line
    for i in network.centerlines.query(line,predicate='intersects'):
        other = network.driving[i]
        if other is road or other.kind=='service':
            continue
        for p in geo.get_parts(line.intersection(other.line)):
            if p.geom_type!='Point':
                continue
            d = line.project(p)
            a,b = direction(line,d),direction(other.line,other.line.project(p))
            cosine = abs(a@b)
            if cosine<.9:
                yield d,other.width/(2*math.sqrt(1-cosine*cosine))+.5


def split_lane(road):
    n = road.lanes
    backward = int(number(road.tags.get('lanes:backward')) or
                   (n-number(road.tags['lanes:forward']) if 'lanes:forward' in road.tags else n//2))
    return max(1,min(n-1,backward))


def split_offset(road,bus=False):
    """Distance from the surveyed centre to the opposing lane boundary."""
    if bus:
        return -road.width/6
    return (split_lane(road)/road.lanes-.5)*road.width


def lane_joins(roads,bus_lanes):
    """Agree on one divider position at each unbranched two-way street seam."""
    ends = {}
    for road in roads:
        if road.kind=='service':
            continue
        for end in (0,-1):
            ends.setdefault(road.line.coords[end],[]).append((road,end))
    joins = {}
    for point,pair in ends.items():
        if len(pair)!=2:
            continue
        (a,i),(b,j) = pair
        if a is b or a.direction or b.direction or min(a.lanes,b.lanes)<2:
            continue
        if a.tags.get('name')!=b.tags.get('name'):
            continue
        u = direction(a.line,a.line.length if i else 0)
        v = direction(b.line,b.line.length if j else 0)
        # Compare both ways in the travel direction of a, even if the
        # second survey record is digitised in the reverse direction.
        sign = -1 if i==j else 1
        if u@v*sign<.9:
            continue
        normal = (u+sign*v)[::-1]*[-1,1]
        normal /= np.linalg.norm(normal)
        offsets = [r.pavement_center+split_offset(r,r.identity in bus_lanes) for r in (a,b)]
        anchor = point+normal*(offsets[0]+sign*offsets[1])/2
        joins.setdefault(id(a),{})[i] = anchor,normal
        joins.setdefault(id(b),{})[j] = anchor,sign*normal
    return joins


def divider_path(line,offset,joins,side):
    path = geo.offset_curve(line,offset+side) if offset+side else line
    if not joins or path.is_empty or path.geom_type!='LineString':
        return path
    # Retain the measured section at mid-block. Distribute the change
    # continuously over each half, including straight two-vertex ways.
    pts = geo.get_coordinates(path)
    distance = np.r_[0,np.cumsum(np.linalg.norm(np.diff(pts,axis=0),axis=1))]
    mid = distance[-1]/2
    if not mid:
        return path
    k = np.searchsorted(distance,mid)
    if distance[k]!=mid:
        pts = np.insert(pts,k,path.interpolate(mid).coords[0],axis=0)
        distance = np.insert(distance,k,mid)
    for end,(anchor,normal) in joins.items():
        weight = np.maximum(0,1-np.abs(distance-distance[end])/mid)
        pts += weight[:,None]*(anchor+normal*side-pts[end])
    return geo.LineString(pts)


def dividers(road,center,bus=False,joins=None,mask=None):
    """Yellow separates opposite directions. White dashes separate parallel lanes."""
    line,n = road.line,road.lanes
    if n<2 or road.kind=='service' or (road.kind=='minor' and 'lanes' not in road.tags and road.width<5):
        return
    split = split_offset(road,bus)
    for i in range(1,n):
        offset = (i/n-.5)*road.width
        if not road.direction and i==split_lane(road):
            for side in (-.13,.13):
                lane = divider_path(line,center+split,joins,side)
                yield lane.buffer(.055,cap_style='flat'),True
        else:
            lane = divider_path(line,center+split,joins,offset-split)
            d = np.arange(4,lane.length-4,7)
            if len(d):
                ends = geo.get_coordinates(geo.line_interpolate_point(lane,np.stack([d,d+2.7],axis=1)))
                if len(ends)==2*len(d):
                    dashes = geo.buffer(geo.linestrings(ends.reshape(-1,2,2)),.07,cap_style='flat')
                    if mask is not None:
                        dashes = dashes[geo.disjoint(mask,dashes)]
                    yield geo.union_all(dashes),False


class CrossingPlan:
    """Group the controls for a signalised junction using its city survey footprint."""

    def __init__(self,intersections):
        self.sites = geo.STRtree([p for p,t in intersections])
        self.walks = {}
        self.zones = {}
        self.paint = []

    def site(self,p):
        point = geo.Point(p)
        hits = self.sites.query(point,predicate='within')
        return min(hits,key=lambda i:self.sites.geometries[i].centroid.distance(point),default=None)

    def crossing(self,p,u,road,marking):
        v = np.array([-u[1],u[0]])
        c = p+v*road.pavement_center
        a,b = c-v*road.width/2,c+v*road.width/2
        site = self.site(p)
        name = road.tags.get('name')
        if site is not None and road.direction and name:
            # One crossing node per half of a divided avenue. Pair only
            # opposite carriageways along the same crosswalk.
            group = self.walks.setdefault((site,name),[])
            u = u*road.direction
            outer = b if road.direction==1 else a
            center = np.asarray(self.sites.geometries[site].centroid.coords[0])
            for i,(q,w,end,inner,style) in enumerate(group):
                # The axes can bend into a junction. The two mapped nodes
                # on the same side of its centre give the crossing bearing.
                along = u-w
                if u@w>=0 or ((p-center)@along)*((q-center)@along)<=0:
                    continue
                delta = q-p
                if delta@v*road.direction>=0 or delta@np.array([-w[1],w[0]])<=0:
                    continue
                group.pop(i)
                across = delta/np.linalg.norm(delta)
                self.draw(site,p-across*np.linalg.norm(outer-p),q+across*np.linalg.norm(end-q),style)
                return
            group.append((p,u,outer,2*c-outer,marking))
        else:
            self.draw(site,a,b,marking)

    def draw(self,site,a,b,marking):
        span = geo.LineString([a,b])
        v = (b-a)/span.length
        u = np.array([-v[1],v[0]])
        if marking in ('zebra','ladder','zebra:paired'):
            for s in np.arange(.4,span.length-.15,.89):
                x = a+v*s
                self.paint.append(geo.LineString([x-u*1.5,x+u*1.5]).buffer(.22,cap_style='flat'))
        else:
            for side in (-1.5,1.5):
                self.paint.append(geo.LineString([a+u*side,b+u*side]).buffer(.11,cap_style='flat'))
        self.zones.setdefault(site,[]).append(span.buffer(1.7,cap_style='square'))

    def stop(self,p,road,forward,heading,bus,site):
        # The stop bar follows the incoming lanes. Longitudinal paint
        # on the entire approach ends at the same transverse station.
        across = np.array([-forward[1],forward[0]])
        start = p+across*road.pavement_center-heading*2.15
        half = road.width/2
        lo,hi = .25-half,half-.25
        if not road.direction:
            split = split_offset(road,bus)
            if heading@forward>0:
                lo = split+.25
            else:
                hi = split-.25
        bar = geo.LineString([start+across*lo,start+across*hi])
        self.paint.append(bar.buffer(.17,cap_style='flat'))
        limit = geo.LineString([start-across*half,start+across*half])
        self.zones.setdefault(site,[]).append(limit.buffer(.3,cap_style='square'))

    def finish(self):
        for (site,name),group in self.walks.items():
            for p,u,outer,inner,marking in group:
                self.draw(site,inner,outer,marking)
        for site,spans in self.zones.items():
            if site is None:
                yield from spans
            else:
                # The signal inventory identifies which crossings share a
                # junction. Their outer edges define the clear area.
                yield geo.union_all(spans).convex_hull


def approach_mask(road,d,radius):
    """Stop every lane at the same transverse line, including outer turn lanes."""
    line = road.line
    u = direction(line,d)
    v = np.array([-u[1],u[0]])
    p = np.asarray(line.interpolate(d).coords[0])+v*road.pavement_center
    half = v*road.width/2
    return geo.LineString([p-half,p+half]).buffer(radius,cap_style='square')


def turn_arrows(road,center,crossings,mask=None):
    """One row for signed lane movements on the final approach to a junction."""
    line = road.line
    for sign,key in ((1,'forward'),(-1,'backward')):
        if road.direction and road.direction!=sign:
            continue
        turns = road.tags.get('turn:lanes:'+key)
        if not turns and sign==(road.direction or 1):
            turns = road.tags.get('turn:lanes')
        if not turns or not crossings:
            continue
        # The turn tags describe the downstream end of this way.
        stop,radius = max(crossings,key=lambda x:sign*x[0])
        limit = stop-sign*radius
        if mask is not None:
            for span in geo.get_parts(line.intersection(mask)):
                if span.geom_type!='LineString':
                    continue
                start,end = [line.project(geo.Point(p)) for p in (span.coords[0],span.coords[-1])]
                if start<=stop<=end:
                    limit = start if sign>0 else end
        d = limit-sign*6
        if d<2 or d>line.length-2 or any(abs(d-s)<r+2 for s,r in crossings):
            continue
        u = direction(line,d)*sign
        lateral = np.array([-u[1],u[0]])
        origin = np.array(line.interpolate(d).coords[0])+lateral*(sign*center)
        lanes = turns.split('|')
        for i,turn in enumerate(lanes):
            if road.direction:
                offset = ((i+.5)/len(lanes)-.5)*road.width
            else:
                offset = ((i+.5-len(lanes))/max(len(lanes),road.lanes)+.5)*road.width
            p = origin+lateral*offset
            branches = []
            for branch in turn.split(';'):
                if 'left' in branch or 'right' in branch:
                    v = lateral*(1 if 'right' in branch else -1)
                    if 'slight' in branch:
                        v = (u+v)/math.sqrt(2)
                elif branch=='through':
                    v = u
                else:
                    continue
                head = p+v*.38
                wing = np.array([-v[1],v[0]])*.49
                branches.extend([geo.LineString([p-u*1.35,p,head]).buffer(.115,cap_style='flat'),
                                 geo.Polygon([head-wing,head+wing,head+v*.91])])
            if branches:
                yield geo.union_all(branches)
