"""Street-level garage bays fitted to mapped parking access lanes."""
from dataclasses import dataclass

import numpy as np
import shapely as geo

from city.streets.driveways import surface_way, width_metres
from city.streets.network import axis, right
from city.terrain.mesh import RAMP_LENGTH


@dataclass(frozen=True)
class Bay:
    center: np.ndarray
    inward: np.ndarray
    exit: bool | None
    max_height: float | None = None
    access: str | None = None
    # Modeled clearances, in metres. The lintel is relative to street grade.
    width = 3.48
    depth = 11.5
    lintel = 3.45

    def layout(self):
        return dict(center=self.center.tolist(),inward=self.inward.tolist(),exit=self.exit,
                    width=self.width,depth=self.depth,lintel=self.lintel,maxHeight=self.max_height,access=self.access)

    def approach(self,road):
        """Keep the entire lane from curb to shutter clear of static obstacles."""
        return self.footprint(front=-geo.Point(self.center).distance(road)-.5)

    def footprint(self,margin=0,front=-.55):
        side = np.array([-self.inward[1],self.inward[0]])*(self.width/2+margin)
        a = self.center+self.inward*front
        b = self.center+self.inward*(self.depth+margin)
        return geo.Polygon([a-side,a+side,b+side,b-side])


def garage_bays(survey,road,walk,buildings):
    """Match service endpoints to garage nodes across a continuous sidewalk."""
    nodes = {p.coords[0]:t for p,t in survey.uses
             if t.get('amenity')=='parking_entrance' and t.get('parking')!='surface'}
    walls = geo.STRtree([p for p,h,m in buildings if m==0 and h>Bay.lintel])
    bays = []
    shells = []
    geo.prepare(road)
    geo.prepare(walk)
    for _,line,tags in survey.ways:
        if tags.get('highway')!='service' or not surface_way(tags):
            continue
        for end in (0,-1):
            node = nodes.get(line.coords[end])
            if node is None:
                continue
            point = geo.Point(line.coords[end])
            if point.distance(walk)>.15 or not road.intersects(line):
                continue
            center = np.array(point.coords[0])
            along = -axis(line,0) if end==0 else axis(line,line.length)
            # Follow the wall normal inside. Two angled approaches may
            # otherwise cross behind the doors.
            inward = along
            nearby = walls.query(point,predicate='dwithin',distance=.2)
            if len(nearby):
                owner = min((walls.geometries[i] for i in nearby),key=point.distance)
                edge = owner.exterior
                normal = right(axis(edge,edge.project(point)))
                if abs(normal@along)<.8:
                    continue
                inward = normal if normal@along>0 else -normal
            # Underground access can be in a gap between surveyed volumes.
            # Require a mapped building there too, even without a height.
            elif node.get('parking')!='underground' or not len(
                    survey.footprints.query(point,predicate='dwithin',distance=.2)):
                continue
            # The actual crossing must lead directly from a curb to the sill.
            crossing = geo.shortest_line(line.intersection(road),point)
            curb = np.array(crossing.coords[0])
            if ((center-curb)@inward<RAMP_LENGTH or abs((center-curb)@right(inward))>Bay.width/2
                    or crossing.difference(walk).length>.2):
                continue
            way = tags.get('oneway')
            outbound = end==0 if way in ('yes','1','true') else end!=0 if way in ('-1','reverse') else None
            limits = [width_metres(t.get('maxheight','')) for t in (node,tags)]
            access = next((t[k] for t in (node,tags) for k in ('motorcar','motor_vehicle','vehicle','access')
                           if k in t),None)
            bay = Bay(center,inward,outbound,min(filter(bool,limits),default=None),access)
            shell = bay.footprint(.18,front=-.24)
            if road.intersects(shell) or any(shell.intersects(prev) for prev in shells):
                continue
            # Do not cut through a shallow building and out onto another street.
            if len(nearby) and not owner.buffer(.2).covers(bay.footprint(front=.2)):
                continue
            bays.append(bay)
            shells.append(shell)
    return bays


def open_walls(edges,solid,top,cut):
    """Keep the original winding and all wall portions above each opening."""
    exposed,blank = [],[]
    def split(a,b,base,crest,external):
        line = geo.LineString([a,b])
        if base>=Bay.lintel or not line.intersects(cut):
            (blank if external is None else exposed).append((a,b,base,crest if external is None else external))
            return
        for inside,segments in [(False,line.difference(cut)),(True,line.intersection(cut))]:
            for segment in geo.get_parts(segments):
                if segment.length<.01:
                    continue
                start,end = geo.get_coordinates(segment)[[0,-1]].astype('f')
                if (end-start)@(b-a)<0:
                    start,end = end,start
                if inside:
                    if crest>Bay.lintel:
                        # The opening removes only the ground-level garage
                        # volume. Its exposed upper wall is still a normal
                        # elevation, never a full-height blank stone stripe.
                        if external is None:
                            blank.append((start,end,Bay.lintel,crest))
                        else:
                            exposed.append((start,end,Bay.lintel,external))
                elif external is None:
                    blank.append((start,end,base,crest))
                else:
                    exposed.append((start,end,base,external))
    for a,b,base,external in edges:
        split(a,b,base,top,external)
    for a,b,base,crest in solid:
        split(a,b,base,crest,None)
    return exposed,blank


def authored_service_lanes(survey,volumes,road,walk,axes,city,seed):
    """Some large business lots get an actual clear garage bay, not a decal.

    Use a separate deterministic draw for each lot. Keep explicit bays, only
    accept a flat-terrace approach that the normal garage compiler accepts,
    and keep pedestrian entries and other driveways independent.
    """
    from city.buildings.compiler import building_seed
    from shapely.geometry.polygon import orient
    from shapely.ops import nearest_points
    from city.survey import FRAME
    existing = garage_bays(survey,road,walk,volumes)
    used = list(existing)
    # Full footprint and pedestrian approach must have enough space.
    doors = survey.doors
    access = geo.union_all(getattr(survey,'entrance_paths',[]))
    flat_z,flat_x = np.nonzero(city.field)
    nonflat = geo.points(np.column_stack([flat_x*5-500,flat_z*5-500]))
    hills = geo.STRtree(nonflat)
    for shape,tags in zip(survey.footprints.geometries,survey.tags):
        use=tags.get('building')
        if use not in ('office','hotel','industrial') or tags.get('height',0)<=Bay.lintel:
            continue
        chance={'office':55,'hotel':35,'industrial':65}[use]
        if (building_seed(shape)^seed)%100>=chance or any(shape.dwithin(geo.Point(b.center),.2) for b in used):
            continue
        ring=np.array(orient(shape,sign=1).exterior.coords)
        candidates=[]
        for a,b in zip(ring,ring[1:]):
            length=np.linalg.norm(b-a)
            if length<9: continue
            inward=right((b-a)/length)
            for f in (.25,.75,.5):
                point=a+(b-a)*f
                if min(f,1-f)*length<Bay.width/2+.6: continue
                if doors.query(geo.Point(point),predicate='dwithin',distance=4.5).size: continue
                if walk.distance(geo.Point(point))>.12: continue
                bay=Bay(point,inward,None)
                if not shape.buffer(.01).covers(bay.footprint(.18,front=.1)): continue
                # A vehicle needs room to turn in, not merely a line to the
                # curb. Reserve ten metres and a 1.1 m body clearance plus
                # allowance for an opposing storefront projection.
                approach = geo.LineString([point,point-inward*10]).buffer(1.75).difference(shape)
                if any(not shape.equals(other) and approach.intersects(other)
                       for other in survey.footprints.geometries[survey.footprints.query(approach,predicate='intersects')]):
                    continue
                # The actual approach reaches the driving centreline and fully
                # crosses the sidewalk. No intersection with an entrance link.
                ray=geo.LineString([point,point-inward*18])
                hits=ray.intersection(axes)
                if hits.is_empty: continue
                nearest=nearest_points(geo.Point(point),hits)[1]
                lane=geo.LineString([nearest,point])
                if lane.length<3 or lane.length>15 or not road.intersects(lane): continue
                crossing=lane.difference(road)
                if crossing.difference(walk).length>.08: continue
                apron=lane.buffer(2.3,cap_style='flat').difference(road)
                if access.intersection(apron).area>.005 or not walk.buffer(.03).covers(apron): continue
                if any(bay.footprint(.25,front=-10).intersects(p.footprint(.25,front=-10)) for p in used): continue
                if hills.query(bay.footprint(.25,front=-10),predicate='dwithin',distance=5).size: continue
                if not FRAME.covers(bay.footprint(.25,front=-10)): continue
                candidates.append((lane.length,point,inward,lane))
        for _,point,inward,lane in sorted(candidates,key=lambda row:row[0]):
            p=geo.Point(point)
            survey.uses.append((p,dict(amenity='parking_entrance')))
            survey.ways.append((None,lane,dict(highway='service',width='4')))
            test=garage_bays(survey,road,walk,volumes)
            if len(test)==len(used)+1:
                used=test
                break
            survey.uses.pop(); survey.ways.pop()
    return used
