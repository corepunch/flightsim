"""Curb crossings for mapped surface access lanes."""
import re

import numpy as np
import shapely as geo

from city.streets.network import axis, right
from city.survey import number
from city.terrain.mesh import GRID, PLAN_UNIT, RAMP_LENGTH, RAMP_WING, parts

SERVICE_WIDTH = 3.0


def surface_way(tags):
    return (tags.get('layer','0')=='0' and tags.get('bridge','no')=='no'
            and tags.get('tunnel','no')=='no' and tags.get('indoor','no')=='no'
            and tags.get('location')!='underground')


def width_metres(value):
    # Clearance signs can give feet and inches. Store all dimensions in metres.
    imperial = re.fullmatch(r"""(\d+)'\s*(?:(\d+)"?)?""",value)
    if imperial:
        return (12*int(imperial[1])+int(imperial[2] or 0))*.0254
    return number(value)


def service_lanes(survey):
    for _,line,tags in survey.ways:
        if tags.get('highway')=='service' and surface_way(tags):
            yield line,(width_metres(tags.get('width','')) or SERVICE_WIDTH)/2


def shared_aprons(sites):
    """Join overlapping flares on the same curb into a single driveway apron."""
    pending = sorted(sites,key=lambda site:tuple(site[0]))
    while pending:
        p,v,half = pending.pop()
        u = right(v)
        lo,hi = -half,half
        for i in reversed(range(len(pending))):
            q,w,r = pending[i]
            offset = (q-p)@u
            if (v@w<.999 or abs((q-p)@v)>PLAN_UNIT or
                    offset-r>hi+2*RAMP_WING or offset+r<lo-2*RAMP_WING):
                continue
            left,end = min(lo,offset-r),max(hi,offset+r)
            if end-left<=16:
                lo,hi = left,end
                pending.pop(i)
        yield (*(p+u*((lo+hi)/2)),*v,(hi-lo)/2)


def driveway_ramps(road,walk,survey):
    """Fit slopes to the curb and to the far edge of a through crossing."""
    if walk.is_empty:
        return []
    curb = road.boundary
    streets = geo.STRtree([ring for p in parts(road) for ring in (p.exterior,*p.interiors)])
    edges = geo.STRtree([ring for p in parts(walk) for ring in (p.exterior,*p.interiors)])
    sites = []
    for line,half in service_lanes(survey):
        for span in geo.get_parts(line.intersection(walk)):
            if span.geom_type!='LineString' or span.length<PLAN_UNIT:
                continue
            for end in (0,-1):
                point = geo.Point(span.coords[end])
                # A line ending inside a sidewalk marks access, not an
                # exposed edge. A continuing alley must return to street level.
                street = point.distance(curb)<PLAN_UNIT
                at = line.project(point)
                if not street and min(at,line.length-at)<GRID:
                    continue
                index = streets if street else edges
                edge = index.geometries[index.nearest(point)]
                if point.distance(edge)>PLAN_UNIT:
                    continue
                v = right(axis(edge,edge.project(point)))
                p = np.array(point.coords[0])
                along = axis(span,0 if end==0 else span.length)
                if end!=0:
                    along = -along
                if along@v<0:
                    v = -v
                if abs(along@v)<.5 or not walk.covers(geo.Point(p+v*.1)):
                    continue
                if not street and road.distance(point)<RAMP_LENGTH:
                    continue
                sites.append((p,v,half))
    # Lowered pedestrian kerbs are independent of garage access. Project
    # onto a shared road/walk boundary only and preserve wider driveways.
    for point,tags in getattr(survey,'kerbs',()):
        if tags['kerb']=='raised' or point.distance(curb)>.5:
            continue
        edge = streets.geometries[streets.nearest(point)]
        d = edge.project(point)
        p = np.array(edge.interpolate(d).coords[0])
        v = right(axis(edge,d))
        if not walk.contains(geo.Point(p+v*.1)):
            v = -v
        if not walk.contains(geo.Point(p+v*.1)) or not road.contains(geo.Point(p-v*.1)):
            continue
        if any(np.linalg.norm(p-center)<=half for center,_,half in sites):
            continue
        width = width_metres(tags.get('width','')) or RAMP_LENGTH
        if 0<width<=16:
            sites.append((p,v,width/2))
    return list(shared_aprons(sites))
