"""Fit flush photographed utility covers to measured asphalt and stormwater kerbs."""
from collections import defaultdict

import numpy as np
import shapely as geo

from city.streets.driveways import surface_way
from city.streets.markings import junctions
from city.streets.network import axis, right, CYCLE, PAVERS
from city.streets.wear import section
from city.terrain.finishes import BRICK
from city.terrain.mesh import ROAD, STRIPE, YELLOW, TRACK, BIKE_LANE, RAMP_BACK, RAMP_LENGTH, RAMP_WING, parts
from city.transport import TUNNEL, VOID

MANHOLE_A, MANHOLE_B, DRAIN = 74, 76, 77
CLEARANCE=.075


def road_hardware_exclusions(patches,crossings,ramps,bays,driveways,transport,road):
    """Use exactly the geometry priorities of the terrain cooker, not visual guesses."""
    no_stamps=(STRIPE,YELLOW,TRACK,BIKE_LANE,CYCLE,PAVERS,BRICK,VOID)
    obstacles=[g for shape,k in patches if k in no_stamps for g in parts(shape)]
    obstacles.extend(g for g in crossings)
    for x,z,vx,vz,half in ramps:
        p=np.array([x,z]);v=np.array([vx,vz]);u=right(v)*(half+RAMP_WING)
        a=p+v*RAMP_BACK;b=p+v*RAMP_LENGTH
        obstacles.append(geo.Polygon([a-u,a+u,b+u,b-u]))
    obstacles.extend(b.approach(road).buffer(.25) for b in bays)
    obstacles.extend(driveways)
    if transport is not None:
        for span in transport.spans:
            if span.mode!=TUNNEL: obstacles.extend(span.quads())
    return geo.STRtree([p for p in obstacles if not p.is_empty])


def place_hardware(wear,streets,road,walk,elevation,forbidden,seed):
    """Sample physical street sections. Each accepted rectangle is entirely road.

    Drainage trays sit next to a real raised kerb, downhill of an approach or
    along a long kerbed run; they don't occupy lane paint, zebra crossings or
    lowered driveways. Covers use spaced utility access on ordinary urban road.
    Existing repair/dust stamps, RNG and axes are untouched.
    """
    geo.prepare(road);geo.prepare(walk)
    cells=defaultdict(list)
    accepted=[]
    def key(center):return tuple(np.floor(center/20).astype(int))
    def add(kind,center,normal,along,w,h,street,station):
        corners=center+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([normal*w,along*h])
        outline=geo.Polygon(corners)
        envelope=outline.buffer(CLEARANCE,join_style='mitre')
        if not road.covers(envelope) or walk.intersects(outline) or forbidden.query(envelope,predicate='intersects').size:
            return False
        x,z=key(center)
        for dx in (-1,0,1):
            for dz in (-1,0,1):
                for old_kind,old_center,old_normal,old_outline in cells[(x+dx,z+dz)]:
                    # No duplicate tray on the same curb; paired opposite
                    # drains on either side of a crowned road remain valid.
                    delta=center-old_center
                    if kind==old_kind==DRAIN and normal@old_normal>.85 and abs(delta@normal)<1.2 and np.linalg.norm(delta)<14:
                        return False
                    if kind!=DRAIN and old_kind!=DRAIN and np.linalg.norm(delta)<18:
                        return False
                    if old_outline.distance(outline)<.25:return False
        heights=elevation(corners)
        if np.ptp(heights)>max(2*w,2*h)*.22:return False
        wear.stamp(kind,center,normal,along,w,h)
        cells[(x,z)].append((kind,center,normal,outline))
        accepted.append((kind,center,normal,along,w,h,street,station))
        return True

    def cross(street,d):
        center=np.asarray(street.line.interpolate(d).coords[0]);along=axis(street.line,d);normal=right(along)
        cut=section(road,center,normal)
        if cut is None or abs(cut.length-street.width)>max(.8,.18*street.width):return None
        offset=(geo.get_coordinates(cut)-center)@normal
        return center,along,normal,np.min(offset),np.max(offset)

    def tray(street,d,side,rng):
        row=cross(street,d)
        if row is None:return False
        center,along,normal,lo,hi=row
        outward=normal*side
        edge=center+normal*(lo if side<0 else hi)
        # The real curb edge point and both ends must adjoin raised pavement.
        w,h=.20,rng.uniform(.31,.36)
        if not all(walk.covers(geo.Point(edge+outward*.18+along*v)) for v in (-h,0,h)):return False
        # Width in U spans from road toward curb, so the photographed curb
        # edge lands at U=1. Keep the whole rectangle .1m inside the asphalt.
        center=edge-outward*(w+.11)
        return add(DRAIN,center,outward,along*side,w,h,street.tags.get('name',''),d)

    for street in streets.driving:
        line=street.line;length=line.length
        if (not street.surveyed or street.surface!=ROAD or length<24 or street.width<4.2 or
                street.kind in ('service','track','motorway') or street.rural or not surface_way(street.tags)):
            continue
        rng=np.random.default_rng(int(street.identity)^int(seed)^0x44726169)
        access_rng=np.random.default_rng(int(street.identity)^int(seed)^0x53657765)
        # A true crossing axis and width give the first unpainted area beyond
        # its zebra/stop line. Do not scatter plaques into the turning square.
        junction={}
        for d,radius in junctions(streets,street):
            k=round(d,2)
            junction[k]=max(junction.get(k,0),radius)
        for d,radius in sorted(junction.items()):
            for direction in (-1,1):
                distance=max(8.,radius+3.4)
                base=d+direction*distance
                if not 4<=base<=length-4:continue
                further=float(np.clip(base+direction*9,0,length))
                y,z=elevation(np.asarray([line.interpolate(base).coords[0],line.interpolate(further).coords[0]]))
                # At an uphill approach water flows into this low junction.
                # The high approach is handled by the next downstream tray.
                if y-z>.14:continue
                row=cross(street,base)
                if row is None:
                    continue
                at,_,normal,lo,hi=row
                low,high=elevation(np.asarray([at+normal*lo,at+normal*hi]))
                # Where the elevation resolves a lower gutter it receives
                # the inlet. Broad boulevards have two catchments; ordinary
                # narrow approaches use a single staggered corner inlet.
                if abs(low-high)>.06:
                    sides=(-1,) if low<high else (1,)
                elif street.width>=12:
                    sides=(-1,1)
                else:
                    sides=(direction,)
                for side in sides:
                    for advance in (0,1.8,3.8,6.0):
                        station=base+direction*advance
                        if not 4<=station<=length-4:continue
                        if tray(street,station,side,rng):break
        # Long runs also need drainage: choose the locally lowest surveyed
        # sample if water has a grade, then fit along the actual curb.
        pitch=rng.uniform(78,92)
        origin=rng.uniform(32,43)
        for side in (-1,1):
            for d in np.arange(origin+(side>0)*pitch*.4,length-24,pitch):
                if any(abs(d-j)<18 for j in junction):continue
                distances=d+np.array([-4,0,4])
                coords=geo.get_coordinates(geo.line_interpolate_point(line,distances))
                heights=elevation(coords)
                station=distances[np.argmin(heights)] if np.ptp(heights)>.04 else d
                tray(street,station,side,rng)
        # Sewer access is spaced along each run. Keep the covers offset into
        # the carriageway, not repetitively centered on yellow lane markings.
        if length<34:continue
        rng=access_rng
        start=rng.uniform(13,min(54,length-12))
        for d in np.arange(start,length-12,rng.uniform(62,88)):
            if any(abs(d-j)<radius+5 for j,radius in junction.items()):continue
            row=cross(street,d)
            if row is None:continue
            center,along,normal,lo,hi=row
            w=rng.uniform(.32,.39)
            offset=(hi+lo)/2+rng.choice([-1,1])*min((hi-lo)/2-w-.45,rng.uniform(.85,1.65))
            center=center+normal*offset
            angle=rng.uniform(-np.pi,np.pi)
            across=np.array([np.cos(angle),np.sin(angle)])
            kind=MANHOLE_A if rng.random()<.58 else MANHOLE_B
            add(kind,center,across,right(across),w,w,street.tags.get('name',''),d)
    wear.index=geo.STRtree([s[0] for s in wear.stamps])
    return accepted
