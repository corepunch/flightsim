"""Fit cars inside surveyed public parking zones."""
import math
import random

import numpy as np
import shapely as geo

from city.survey import FRAME
from city.streets.network import axis, rectangle, right
from city.survey import number

PARKING_OCCUPANCY = .30


def parking(square,obstacles,fleet):
    """Keep actual wheel centers in the bay and the entire body on clear asphalt."""
    lines = geo.STRtree([g for g,t in square.streets])
    reserved = [square.walk]
    reserved += [g for g,t in square.crossings]
    blocked = geo.STRtree(reserved+obstacles)
    geo.prepare(square.road)
    cars = []
    bodies = {}
    for g,t in sorted(square.parking,key=lambda pair:pair[0].bounds):
        if g.geom_type!='Polygon' or not FRAME.contains_properly(g):
            continue
        corners = geo.get_coordinates(g.minimum_rotated_rectangle)
        edges = np.diff(corners,axis=0)
        lengths = np.linalg.norm(edges,axis=1)
        span = lengths.max()
        u = edges[lengths.argmax()]/span
        mid = g.centroid
        near = [(mid.distance(lines.geometries[i]),i) for i in lines.query(mid,predicate='dwithin',distance=16)
                if abs(axis(lines.geometries[i],lines.geometries[i].project(mid))@u)>.94]
        if not near:
            continue
        line,tags = square.streets[min(near)[1]]
        d = line.project(mid)
        offset = np.subtract(mid.coords[0],line.interpolate(d).coords[0])
        way = tags.get('oneway')
        if way in ('yes','1','true','-1'):
            if (axis(line,d)@u<0) != (way=='-1'):
                u = -u
        elif offset@right(u)<0:
            u = -u
        # A mapped lane polygon can establish its extent without giving
        # a stall count. In that case only use the geometric fit.
        side = 'right' if offset@right(axis(line,d))>0 else 'left'
        rule = tags.get('parking:'+side,tags.get('parking:both',tags.get('parking')))
        if rule=='no':
            continue
        n = t.get('capacity')
        width = lengths.min()
        # Reported capacity can exceed the number of game vehicles that fit.
        count = int(span/(2*min(m['halfSize'][1] for m in fleet)+.55))
        if n is not None:
            count = min(int(number(n)),count)
        if not count:
            continue
        pitch = span/count
        for j in range(count):
            center = np.array(mid.coords[0])+u*((j+.5)*pitch-span/2)
            cell = tuple(np.floor(center/10).astype(int))
            neighbors = [b for x in range(cell[0]-1,cell[0]+2) for y in range(cell[1]-1,cell[1]+2)
                         for b in bodies.get((x,y),[])]
            # Stable variety across recooks, independent of the order of the input records.
            seed = (round(center[0]*100)*73856093 ^ round(center[1]*100)*19349663) % len(fleet)
            for m in fleet[seed:]+fleet[:seed]:
                w,h = m['halfSize']
                if h*2+.55>pitch:
                    continue
                tires = np.array([[x,-z] for x,y,z in m['centers']])@np.stack([right(u),u])
                # Try the center first, then use the wheel clearance on the
                # traffic side when a bumper or mirror would touch the curb.
                shift = math.copysign(max(0,width/2-max(abs(x) for x,y,z in m['centers'])-.01),-offset@right(u))
                for delta in (0,shift):
                    p = center+right(u)*delta
                    body = rectangle(p,u,[w,h])
                    if not square.road.covers(body) or not g.covers(geo.MultiPoint(p+tires)):
                        continue
                    if len(blocked.query(body,predicate='intersects')) or any(body.distance(b)<.55 for b in neighbors):
                        continue
                    bodies.setdefault(cell,[]).append(body)
                    cars.append(([*p,math.atan2(u[0],-u[1])],m['id'],tags.get('name'),body))
                    break
                else:
                    continue
                break
    return cars


def occupied_parking(cars,start_index,*,required=()):
    """Keep the starting car within the citywide quota and sample the rest reproducibly."""
    count = max(1,round(len(cars)*PARKING_OCCUPANCY))
    available = [i for i in range(len(cars)) if i!=start_index]
    (x,z,yaw),_,_,_ = cars[start_index]
    # The first car must be able to pull away before the player steers.
    u = np.array([math.sin(yaw),-math.cos(yaw)])
    exit_lane = geo.LineString([[x,z],np.array([x,z])+u*13]).buffer(1.25)
    available = [i for i in available if cars[i][3].disjoint(exit_lane)]
    required=set(required)-{start_index}
    if not required.issubset(available) or len(required)>=count:
        raise ValueError('Authored mission parking conflicts with start clearance or occupancy quota')
    # Sample the original list first: retain its order and only replace the
    # minimum number of random choices necessary to keep authored cars.
    keep=set(random.Random(0).sample(available,min(count-1,len(available))))
    missing=required-keep
    removable=sorted(keep-required,reverse=True)
    keep.difference_update(removable[:len(missing)])
    keep.update(missing)
    return [cars[start_index]]+[cars[i] for i in sorted(keep)]
