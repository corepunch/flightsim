"""Fit street inventory to available space without relocating mapped objects."""
import numpy as np
import shapely as geo

from city.streets.driveways import service_lanes
from city.terrain.mesh import lot_axes


def shelters(square,street):
    # A stop sign alone gives neither the dimensions nor the position of
    # a canopy. Require the separate footprint and an unambiguous frontage.
    stops = [(p,t) for _,p,t in square.survey.controls if t.get('highway')=='bus_stop']
    for shape,tags in square.survey.shelters:
        if shape.geom_type!='Polygon' or not shape.area:
            continue
        bounds = shape.minimum_rotated_rectangle
        if shape.area<bounds.area*.95 or not square.walk.covers(bounds) or len(street.query(bounds,predicate='intersects')):
            continue
        nearby = [t for p,t in stops if shape.distance(p)<.5]
        if len(nearby)==1 and nearby[0].get('shelter')=='no':
            continue
        origin,u,v,width,depth = lot_axes(shape)
        p = origin+u*width/2
        a,b = geo.Point(p).distance(square.road),geo.Point(p+v*depth).distance(square.road)
        if abs(a-b)<depth*.5:
            continue
        if b>a:
            p,v = p+v*depth,-v
        # The back panel is the only ground obstruction. Leave the boarding
        # side open, including at a stop that has no separate seat location.
        yield dict(kind='shelter',point=tuple(p+v*.06),yaw=float(np.arctan2(*v)),size=(float(width),float(depth)))


def alley_bins(slots, footprints, rng):
    """One bin in a service slot, and sometimes a second one further in.

    The slot runs from just inside the street front toward the back of the
    lot. A point that lands in a wing is skipped. Wide yards are not slots.
    """
    solids = geo.STRtree(footprints)
    for slot in slots:
        for distance, extra in ((0, False), (2.6, True)):
            if extra and rng.random() >= 0.5:
                continue
            if distance >= slot.length:
                continue
            point = slot.interpolate(distance)
            if solids.query(point, predicate='dwithin', distance=0.45).size:
                continue
            yield point


def bench_variant(tags):
    # Keep the existing wooden bench unless a distinct form is recorded.
    finish = {'stone':1,'concrete':2}.get(tags.get('material'),0)
    return finish+(4 if tags.get('backrest')=='no' else 0)


def inventory(square,solids,*,trees=(),bays=()):
    survey = square.survey
    points = [(p,{'street_lamp':'lamp','bus_stop':'stop'}.get(t.get('highway')),t)
              for _,p,t in survey.controls]
    for p,t in survey.uses:
        kind = {'bench':'bench','waste_basket':'bin','telephone':'phone'}.get(t.get('amenity'))
        points.append((p,'hydrant' if t.get('emergency')=='fire_hydrant' else kind,t))
    points.extend((p,'bollard',t) for p,t in survey.obstacles)
    axes = geo.STRtree([g for g,t in square.streets])
    street = geo.STRtree([square.road,*solids,*[b.footprint(.25,front=-10) for b in bays],
                          *[p.buffer(w,cap_style='flat') for p,w in service_lanes(survey)],
                          *[geo.Point(tree[:2]).buffer(.25) for tree in trees],
                          *getattr(survey,'entrance_paths',[]),*[p.buffer(1.5) for p in survey.doors.geometries]])
    yield from shelters(square,street)
    for p,kind,t in points:
        if not kind or t.get('indoor')=='yes' or t.get('level','0')!='0' or t.get('layer','0')!='0':
            continue
        radius = {'bench':.94,'bin':.29,'phone':.35,'hydrant':.21}.get(kind,.13)
        if len(street.query(p,predicate='dwithin',distance=radius)):
            continue
        line = axes.geometries[axes.nearest(p)]
        offset = np.subtract(line.interpolate(line.project(p)).coords[0],p.coords[0])
        yaw = float(np.arctan2(*offset))
        if str(t.get('direction','')).isdigit():
            yaw = np.deg2rad(180-int(t['direction']))
        yield dict(kind=kind,point=p.coords[0],yaw=yaw,variant=bench_variant(t) if kind=='bench' else 0)
