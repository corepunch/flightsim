"""Survey the road axes and positions of surface details for runtime clipping."""
from math import hypot, isfinite
from zlib import crc32

import numpy as np
import shapely as geo
from city.streets.network import Road, StreetNetwork, axis, right
from city.traffic.routes import street_edges
from city.terrain.mesh import ROAD, DECK

REPAIR, DUST = 46, 47

# A zone's influence begins inside the largest possible stamp footprint,
# then feathers over a street-scale distance. No decal outside a selected
# district is removed, relocated or added by this policy.
WEAR_FEATHER = 32.


class DistrictWear:
    """Authored maintenance rates; 1 retains the existing photo stamp density."""
    def __init__(self,districts=None):
        self.zones=[]
        for name,zone in sorted((districts or {}).items()):
            spec=zone.get('roadWear')
            if spec is None:continue
            if not isinstance(spec,dict) or not spec.keys()<={'dust','repair'}:
                raise ValueError(f'Invalid roadWear in {name}')
            dust,repair=(spec.get(k,1) for k in ('dust','repair'))
            bounds=zone.get('bounds',())
            if (not all(type(v) in (int,float) and isfinite(v) and 0<=v<=2 for v in (dust,repair)) or
                    not isinstance(bounds,(list,tuple)) or len(bounds)!=4 or
                    not all(type(v) in (int,float) and isfinite(v) for v in bounds) or
                    not (bounds[0]<bounds[2] and bounds[1]<bounds[3])):
                raise ValueError(f'Invalid roadWear rates or bounds in {name}')
            if dust!=1 or repair!=1:self.zones.append((tuple(bounds),dust,repair))

    def __bool__(self):return bool(self.zones)

    def factor(self,kind,center,radius):
        x,z=center;weight=delta=0.
        for (x0,z0,x1,z1),dust,repair in self.zones:
            distance=min(x-x0,z-z0,x1-x,z1-z)-radius
            if distance<=0:continue
            t=min(1.,distance/WEAR_FEATHER)
            w=t*t*(3-2*t)
            weight+=w
            delta+=w*((dust if kind==DUST else repair)-1)
        # Overlapping authored areas blend smoothly instead of selecting the
        # first rectangle by insertion order or compounding wear unboundedly.
        return 1.+delta/max(1.,weight)


def section(road,center,normal):
    line = geo.LineString([center-normal*22,center+normal*22])
    point = geo.Point(center)
    return next((g for g in geo.get_parts(road.intersection(line))
                 if g.geom_type=='LineString' and g.distance(point)<.002),None)


def street_lanes(streets,road):
    for line,tags in street_edges(streets):
        width,center = [],[]
        for at in (.25,.5,.75):
            point = np.array(line.interpolate(at,normalized=True).coords[0])
            normal = right(axis(line,line.length*at))
            cut = section(road,point,normal)
            if cut is not None and 3<=cut.length<=20:
                width.append(cut.length)
                center.append((np.array(cut.centroid.coords[0])-point)@normal)
        # A short junction connector may have no clean perpendicular cut.
        # It still connects the graph. The flow fitter checks its entire
        # vehicle envelope against the measured carriageway.
        yield Road(line,tags['highway'],tags,crc32(line.wkb),6,
                   surveyed=float(np.median(width)) if width else 0,
                   pavement_center=float(np.median(center)) if center else 0)


class StreetSections(StreetNetwork):
    def __init__(self,streets,road):
        super().__init__(street_lanes(streets,road))

    def wear(self,*,districts=None):
        return RoadWear([r for r in self.driving if r.surveyed],district_wear=DistrictWear(districts))


class RoadWear:
    def __init__(self,roads,*,bus_lanes=(),paving=(),district_wear=None):
        segments, lanes = [], []
        self.stamps = []
        lots = geo.STRtree([p for p,k in paving if k==DECK])
        for road in roads:
            if road.tags.get('service')=='parking_aisle':
                for i in sorted(lots.query(road.line,predicate='intersects')):
                    for part in geo.get_parts(road.line.intersection(lots.geometries[i])):
                        if part.length>.1:
                            p = geo.get_coordinates(part)
                            segments.extend(np.stack([p[:-1],p[1:]],axis=1))
                            lanes.extend([(road.lanes,road.width,True,0,0,0)]*(len(p)-1))
                continue
            p = geo.get_coordinates(road.line)
            segments.extend(np.stack([p[:-1],p[1:]],axis=1))
            count = 3 if road.identity in bus_lanes else road.lanes
            walks = road.tags.get('sidewalks',(0,0))
            lanes.extend([(count,road.width,False,road.pavement_center,*walks)]*(len(p)-1))
            if road.surface == ROAD:
                self.place(road,district_wear)
        a,b = np.asarray(segments).reshape(-1,2,2).transpose(1,0,2)
        length = np.linalg.norm(b-a,axis=1)
        keep = length>.001
        profiles = np.asarray(lanes).reshape(-1,6)[keep]
        n,width,aisle,shift = profiles[:,:4].T
        self.sidewalks = profiles[:,4:]
        self.reach = (width/2+self.sidewalks.max(axis=1)).max(initial=16)
        self.lanes = n.astype(int) | (aisle.astype(int)<<7)
        direction = (b-a)[keep]/length[keep,None]
        across = direction[:,::-1]*[-1,1]
        self.origin = a[keep]+across*shift[:,None]
        self.end = b[keep]+across*shift[:,None]
        self.across = across*(n/width)[:,None]
        self.streets = geo.STRtree(geo.linestrings(np.stack([self.origin,self.end],axis=1)))
        self.index = geo.STRtree([s[0] for s in self.stamps])

    def stamp(self,kind,center,across,along,w,h):
        axes = np.stack([across*w,along*h])
        outline = center+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@axes
        self.stamps.append((geo.Polygon(outline),kind,center,axes.T/[2*w*w,2*h*h]))

    def place(self,road,district_wear=None):
        line = road.line
        if line.length<16 or road.width<2.8:
            return
        half = road.width/2
        seed=int(road.identity) ^ int(abs(line.coords[0][0])*100)
        rng = np.random.default_rng(seed)
        # Never change the existing stamp RNG or consume this second stream
        # conditionally on a particular district's rate. Adjacent streets and
        # unchanged maintenance zones remain exactly reproducible.
        detail = np.random.default_rng(seed ^ 0x57656172) if district_wear else None
        def stamp(kind,d,x,w,h,extra=False):
            decision=detail.random() if detail is not None else 0.
            p,a,b = geo.get_coordinates(geo.line_interpolate_point(line,[d,d-.45,d+.45]))
            span = np.linalg.norm(b-a)
            if span<.1:
                return
            along = (b-a)/span
            across = along[::-1]*[-1,1]
            center = p+(x+road.pavement_center)*across
            rate=district_wear.factor(kind,center,hypot(w,h)) if detail is not None else 1.
            if decision<(rate-1 if extra else rate):self.stamp(kind,center,across,along,w,h)
        for side in (-1,1):
            previous=None
            for d in np.arange(rng.uniform(5,12),line.length-4,10):
                at=d+rng.uniform(-1,1);w=rng.uniform(.52,.98);h=rng.uniform(1,2.7)
                stamp(DUST,at,side*(half-.35),w,h)
                if detail is not None and previous is not None:
                    before,old_h=previous
                    # The extra gutter stamp fits between two existing ones,
                    # rather than stacking black patches over the same curb.
                    width=detail.uniform(.52,.98)
                    extent=min(detail.uniform(.95,1.8),(at-before)*.5-max(h,old_h)-.12)
                    if extent>=.65:stamp(DUST,(at+before)*.5,side*(half-.35),width,extent,True)
                previous=at,h
        previous=None
        for d in np.arange(rng.uniform(6,23),line.length-5,24):
            w = rng.uniform(.38,min(1.16,half-.83))
            x = rng.choice([-1,1])*rng.uniform(.2,half-w-.58)
            at=d+rng.uniform(-1,1);h=rng.uniform(.68,2.3)
            stamp(REPAIR,at,x,w,h)
            if detail is not None and previous is not None:
                width=detail.uniform(.38,min(1.16,half-.83))
                offset=detail.choice([-1,1])*detail.uniform(.2,half-width-.58)
                stamp(REPAIR,(at+previous)*.5,offset,width,detail.uniform(.68,2.3),True)
            previous=at
