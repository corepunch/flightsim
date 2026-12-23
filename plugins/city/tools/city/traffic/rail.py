"""Build a pair of opposed tracks on an authored street centreline."""
import json

import numpy as np
import shapely as geo

from city.survey import FRAME
from city.streets.network import axis, rectangle, right
from city.streets.wear import section


def portals(rail,road,obstacles,bays,*,frame=FRAME):
    """Keep the steel footings just outside each measured carriageway."""
    first,second = rail
    access = geo.STRtree([bay.footprint(.25,front=-10) for bay in bays])

    def fit(d):
        p = first.interpolate(d)
        q = second.interpolate(second.project(p))
        if not 2.5<=p.distance(q)<=6:
            return None
        point = np.mean([p.coords[0],q.coords[0]],axis=0)
        u = axis(first,d)
        cut = section(road,point,right(u))
        if cut is None or not 6<=cut.length<=21:
            return None
        offsets = (geo.get_coordinates(cut)-point)@right(u)
        a = point+right(u)*(min(offsets)-.40)
        b = point+right(u)*(max(offsets)+.40)
        feet = [rectangle(g,u,[.26,.32]) for g in (a,b)]
        if any(not frame.contains(f) or road.intersects(f) or len(obstacles.query(f,predicate='intersects'))
               for f in feet):
            return None
        return [a.round(3).tolist(),b.round(3).tolist()],feet

    for d in np.arange(10,first.length-10,15):
        portal = fit(d)
        if portal is None:
            continue
        # Use nominal 15 m spacing on clear stretches. Slide
        # both feet along the tracks together if a footing blocks a door.
        for offset in (0,-.5,.5,-1,1,-1.5,1.5,-2,2,-2.5,2.5,-3,3):
            candidate = portal if offset==0 else fit(d+offset)
            if candidate and not access.query(candidate[1],predicate='intersects').size:
                yield candidate
                break


def elevated_line(output,metro,road,walk,solids,bays,*,frame=FRAME):
    line,half,settings = metro
    height = settings['height']
    speed,headway = settings['speed'],settings['headway']
    if not (5<=height<=15 and 2<=speed<=25 and 15<=headway<=600 and 3<=half<=10):
        raise ValueError('Invalid train height, speed, headway or street width')
    tracks = [geo.offset_curve(line,1.9),geo.reverse(geo.offset_curve(line,-1.9))]
    if any(t.geom_type!='LineString' or not frame.covers(t) or t.length<75 for t in tracks):
        raise ValueError('Both tracks must fit inside the map')
    stations,feet = [],[]
    for stop in settings['stations']:
        d = stop['at']
        point = line.interpolate(d)
        if not stop['name'] or not 36<=d<=line.length-36 or any(
                geo.Point(s['center']).distance(point)<75 for s in stations):
            raise ValueError(f'Invalid station or overlapping platforms at {d}')
        u = axis(line,d)
        p = np.array(point.coords[0])
        if any(line.interpolate(d+i).distance(geo.Point(p+i*u))>.05 for i in (-36,36)):
            raise ValueError('Stations need 72 m of straight track')
        stairs,platforms = [],[]
        for side in (-1,1):
            outer = p+side*right(u)*(half+2.2)
            for direction in (-1,1):
                high = outer+direction*u*3
                low = high+direction*u*9
                foot = rectangle((high+low)/2,u,[1,4.5])
                if not walk.covers(foot) or any(foot.intersects(b.footprint(.25,front=-10)) for b in bays):
                    raise ValueError(f'Stairs at {stop["name"]} require clear sidewalks')
                feet.append(foot)
                stairs.append(dict(low=low.tolist(),high=high.tolist(),width=2))
            platforms.append(dict(start=-36,end=36,offset=side*5,width=3,shelter=True,tactile=True))
        stations.append(dict(center=p.tolist(),along=u.tolist(),name=stop['name'],stairs=stairs,
                             platforms=platforms))
    if not stations:
        raise ValueError('The elevated line needs a station')
    supports = list(portals(tracks,road,geo.STRtree(solids+feet),bays,frame=frame))
    for _,posts in supports:
        feet.extend(posts)
    focus = min((geo.Point(s['center']) for s in stations),key=frame.centroid.distance)
    paths = [dict(points=geo.get_coordinates(t).round(3).tolist(),phase=t.project(focus)-40-i*155,
                  speed=speed,headway=headway) for i,t in enumerate(tracks)]
    if not supports or len(supports)>512:
        raise ValueError('Invalid elevated support count')
    data = dict(height=height,tracks=paths,portals=[pair for pair,_ in supports],stations=stations)
    (output/'elevated-rail.json').write_text(json.dumps(data)+'\n')
    return tracks,feet,focus
