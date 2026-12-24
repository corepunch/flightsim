"""Local street dimensions, paint and the traffic rules used by drivers."""
from collections import Counter
from dataclasses import dataclass
import struct

import numpy as np
import shapely as geo
from shapely.geometry import LineString

from city.streets.markings import approach_mask, dividers, junctions, lane_joins, turn_arrows
from city.survey import UNPAVED, number
from city.terrain.mesh import ROAD, STRIPE, YELLOW, TRACK

PAVERS, GRAVEL, CYCLE = range(35,38)
# Only a tagged directional bus lane gets a stencil. Coordinates in metres,
# lengthened along the driving axis like the other pavement symbols.
BUS_STROKES = (
    ((-.85,-1),(-.85,1),(-.48,1),(-.38,.8),(-.38,.2),(-.49,0),(-.85,0)),
    ((-.49,0),(-.38,-.2),(-.38,-.8),(-.48,-1),(-.85,-1)),
    ((-.23,1),(-.23,-.8),(-.13,-1),(.13,-1),(.23,-.8),(.23,1)),
    ((.85,.75),(.75,1),(.48,1),(.38,.8),(.38,.2),(.48,0),(.75,0),(.85,-.2),(.85,-.8),(.75,-1),(.48,-1),(.38,-.75)))


def axis(line,d):
    a = line.interpolate(max(0,d-.7))
    b = line.interpolate(min(line.length,d+.7))
    v = np.array([b.x-a.x,b.y-a.y])
    return v/max(.00001,float(np.linalg.norm(v)))


def rectangle(center,u,half):
    return geo.Polygon(center+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([right(u)*half[0],u*half[1]]))


def right(u):
    return np.array([-u[1],u[0]])


@dataclass
class Road:
    line: LineString
    kind: str
    tags: dict
    identity: int
    nominal: float
    surveyed: float = 0
    pavement_center: float = 0

    @property
    def direction(self):
        value = self.tags.get('oneway')
        if value in ('-1','reverse'):
            return -1
        if value in ('no','0','false'):
            return 0
        return int(value in ('yes','1','true') or self.tags.get('junction')=='roundabout' or self.kind=='motorway')

    @property
    def speed(self):
        value = self.tags.get('maxspeed','')
        speed = round(number(value)*(1.609344 if 'mph' in value else 1))
        return speed if 0<speed<200 else 0

    @property
    def lanes(self):
        n = int(number(self.tags.get('lanes')) or
                number(self.tags.get('lanes:forward'))+number(self.tags.get('lanes:backward')))
        return n if 1<=n<=6 else (1 if self.direction or self.kind=='service' else 2)

    @property
    def width(self):
        if self.surveyed:
            return self.surveyed
        w = number(self.tags.get('width')) or number(self.tags.get('est_width'))
        if 1<=w<=20:
            return w
        if 'lanes' in self.tags:
            return max(3.35,min(18,self.lanes*(3.25 if self.kind in ('trunk','motorway') else 2.85)))
        if self.direction and self.kind=='minor':
            return 3.65
        return self.nominal

    @property
    def surface(self):
        surface = self.tags.get('surface')
        if self.kind=='rail':
            return TRACK
        if self.tags.get('highway')=='cycleway':
            return CYCLE
        if surface in UNPAVED or (not surface and self.kind=='track'):
            return GRAVEL
        if surface in ('paving_stones','sett','cobblestone','concrete:plates') or self.kind=='path':
            return PAVERS
        return ROAD

    @property
    def rural(self):
        # A trunk designation also covers urban boulevards. Their curbs
        # and sidewalk edges already mark the limits of the carriageway.
        if any(self.tags.get(k) in ('yes','both','left','right','separate')
               for k in ('sidewalk','sidewalk:left','sidewalk:right','sidewalk:both')):
            return False
        return (self.kind in ('trunk','motorway','track') or self.speed>=70 or
                self.tags.get('highway') in ('unclassified','track') or self.surface==GRAVEL)


class StreetNetwork:
    def __init__(self,roads):
        self.driving = list(roads)
        self.centerlines = geo.STRtree([r.line for r in self.driving])
        self.crossing_index = geo.STRtree([])
        self.bus_lanes = set()
        self.counts = Counter()

    def stripes(self,r,joins=None,mask=None):
        g = r.line
        if g.length<9 and not joins:
            return
        for shape,yellow in dividers(r,r.pavement_center,r.identity in self.bus_lanes,joins,mask):
            yield shape,YELLOW if yellow else STRIPE
        if r.rural and r.surface==ROAD and r.width>=5:
            for side in (-1,1):
                line = geo.offset_curve(g,r.pavement_center+side*(r.width/2-.22))
                yield line.buffer(.065,cap_style='flat'),STRIPE
            self.counts['rural edge lines'] += 1
        for direction,sign in [('forward',1),('backward',-1)]:
            if (r.tags.get('lanes:bus:'+direction)!='1' or r.lanes<2 or
                    r.tags.get('cycleway:'+('right' if sign==1 else 'left'))!='share_busway'):
                continue
            offset = (.5-.5/r.lanes)*r.width
            if sign==1 and r.identity in self.bus_lanes:
                # Fit two through lanes and the signed curb lane between the
                # surveyed edges. The routing line need not bisect the asphalt.
                offset = r.pavement_center+r.width/3
                divider = geo.offset_curve(g,r.pavement_center+r.width/6)
                for d in np.arange(0,divider.length-1.6,4):
                    dash = LineString([divider.interpolate(d),divider.interpolate(d+1.6)]).buffer(.07,cap_style='flat')
                    if mask is None or dash.disjoint(mask):
                        yield dash,STRIPE
            for d in np.arange(20,g.length-10,65):
                u = axis(g,d)*sign
                v = right(u)
                center = np.asarray(g.interpolate(d).coords[0])+v*offset
                word = geo.union_all([LineString([center+v*x+u*y for x,y in stroke]).buffer(.055,join_style='bevel')
                                      for stroke in BUS_STROKES])
                yield word,'bus'

    def lane_paint(self,road,joins=None):
        # Exclude intersecting carriageways from longitudinal markings.
        # Crossing bars and yield lines belong to the intersection itself.
        signed = any(k.startswith('turn:lanes') for k in road.tags)
        if road.kind=='service' and not signed:
            return
        cuts = [self.crossing_index.geometries[i] for i in self.crossing_index.query(road.line,predicate='intersects')]
        crossings = list(junctions(self,road))
        cuts.extend(approach_mask(road,d,r) for d,r in crossings)
        mask = geo.union_all(cuts) if cuts else None
        paint = list(self.stripes(road,joins,mask))
        for arrow in turn_arrows(road,road.pavement_center,crossings,mask):
            if mask is None or not arrow.intersects(mask):
                yield arrow,STRIPE
                self.counts['arrows'] += 1
        # A clipped word reads as a different marking. Only keep whole stencils.
        for word,kind in paint:
            if kind=='bus' and (mask is None or not word.intersects(mask)):
                yield word,kind
        for slot in (STRIPE,YELLOW):
            shapes = [g for g,k in paint if k==slot]
            if shapes:
                shape = geo.union_all(shapes)
                yield (shape.difference(mask) if cuts else shape),slot

    def patches(self,road,crossings):
        """Keep lane dividers on clear asphalt, including across polygon seams."""
        self.crossing_index = geo.STRtree([g.buffer(.6) for g,_ in crossings])
        joins = lane_joins(self.driving,self.bus_lanes)
        clear = {STRIPE:road.buffer(-.2),YELLOW:road.buffer(-1.6)}
        for way in self.driving:
            if (not way.surveyed or way.lanes<2 or way.tags.get('lane_markings')=='no'
                    or not any(k in way.tags for k in ('lanes','lanes:forward','lanes:backward'))):
                continue
            for paint,slot in self.lane_paint(way,joins.get(id(way))):
                if slot=='bus':
                    if clear[STRIPE].covers(paint):
                        yield paint,STRIPE
                    continue
                clipped = paint.intersection(clear[slot])
                if clipped.area:
                    yield clipped,slot


def write_traffic(output,rules,names,*,graded=False):
    with (output/'traffic.bin').open('wb') as stream:
        stream.write(struct.pack('<4sII',b'TRF3' if graded else b'TRF2',len(rules),len(names)))
        row_format='<5fbBBBHf' if graded else '<5fbBBBH'
        for row in rules:
            stream.write(struct.pack(row_format,*row))
        for name in names:
            data = name.encode('utf8')
            stream.write(struct.pack('<H',len(data))+data)
