"""Build a pair of opposed tracks on an authored street centreline."""
import json
import math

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


def side_access(station, supports, height):
    """Fit real station-side upper stairs without using the track concourse.

    The same fitted landings and treads feed the pedestrian contact map.
    Fit the disclosed station with its actual street stair layout, platform
    canopy bays and cooked portal steelwork, not a fictional second entrance.
    """
    center=np.asarray(station['center']);along=np.asarray(station['along']);across=right(along)
    def local(p):
        d=np.asarray(p)-center
        return float(d@across),float(d@along)
    high=[(*local(row['high']),row['width']) for row in station['stairs']]
    widths={row[2] for row in high}
    outer=abs(high[0][0]);lowZ=min(row[1] for row in high);highZ=max(row[1] for row in high)
    if (len(high)!=4 or len(widths)!=1 or not all(abs(abs(x)-outer)<.01 for x,z,w in high)
        or any(sum(1 for x,z,w in high if sign*x>0 and abs(z-t)<.01)!=1
               for sign in (-1,1) for t in (lowZ,highZ))):
        raise ValueError('Side access requires symmetric existing lower flights')
    streetWidth=next(iter(widths));outerInner=outer-streetWidth/2
    outerEdge=outer+streetWidth/2
    decks=station['platforms']
    platform=abs(decks[0]['offset'])+decks[0]['width']/2
    if not all(abs(abs(d['offset'])+d['width']/2-platform)<.01 and
               d['start']==decks[0]['start'] and d['end']==decks[0]['end'] and
               d['shelter'] for d in decks):
        raise ValueError('Side access requires identical sheltered side decks')
    # Existing platform roof projects .25m beyond edge. Existing street
    # stair roof projects .225m beyond each side. Include new 90mm rail
    # half-width and at least .16m separation to the neighboring roofs.
    stairWidth=1.5;stairCenter=platform+1.5
    inner=stairCenter-stairWidth/2;out=stairCenter+stairWidth/2
    if inner-.045<platform+.25+.16 or out+.045>outer-(streetWidth+.45)/2-.16:
        raise ValueError('Side access cannot fit between actual canopy roofs')
    # Identify the real center portal. Its widest transverse beam is .70m
    # along the railway; the paired cap has .75m along-track length.
    near=[]
    for pair in supports:
        a,b=[local(p) for p in pair]
        if abs(a[1]-b[1])>.01:continue
        stationY=(a[1]+b[1])/2
        if lowZ<=stationY<=highZ:near.append((stationY,max(abs(a[0]),abs(b[0]))))
    if len(near)>1:
        raise ValueError('Side access cannot fit between two center supports')
    portalZ,portalX=near[0] if near else (0.,0.)
    # Portal cap and crossbeam do not extend into outer 2m walking corridor.
    if outerInner-portalX<.5:
        raise ValueError('Side access leaves no clear outer landing corridor')
    entry=portalZ+.65;start=entry+1.25
    if entry<lowZ+.4 or start>highZ-.6:
        raise ValueError('Side access lacks a proper turning landing')
    bays=max(1,math.ceil((decks[0]['end']-decks[0]['start'])/5))
    deckStart=decks[0]['start'];pitch=(decks[0]['end']-deckStart)/bays
    # Match the actual canopy post and tiled windscreen spacing in the art.
    # A landing is a full 1.8m clear opening in an uncovered railing bay.
    rise=height+1.02-4.66
    rises=math.ceil(rise/.18-1e-6)
    if rises<13 or rises>22 or not .15<=rise/rises<=.19:
        raise ValueError('Side access riser does not fit human scale')
    for i in range(1,bays-1):
        if i%3==1:continue  # actual windscreen bays
        middle=deckStart+(i+.5)*pitch
        end=middle-.9;landEnd=middle+.9
        if not .30<=(end-start)/rises<=.42:continue
        if end-(deckStart+i*pitch)<.18 or deckStart+(i+1)*pitch-landEnd<.18:continue
        # Do not let any further steel portal intersect the upper flight or
        # landing; the foot of the center portal is behind the entry cut.
        # A portal may support a finished top landing: its cap is below
        # rail height, with the landing soffit .70m above rail height.
        # It must never intersect a rising flight or its turning landing.
        directions=(1,) if near else (1,-1)
        direction=next((v for v in directions if not any(
            entry-.45 < v*local(pair[0])[1] < end+.45 for pair in supports)),None)
        if direction is None:continue
        return dict(direction=direction,outerInner=outerInner,outerEdge=outerEdge,lowerStart=lowZ,lowerEnd=highZ,
                    innerEdge=inner-.20,entry=entry,upperStart=start,upperEnd=end,
                    landingEnd=landEnd,stairCenter=stairCenter,stairWidth=stairWidth,rises=rises)
    raise ValueError('Side access has no clear platform canopy bay')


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
    access_stations=[]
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
        if stop.get('sideAccess') is True:access_stations.append(stations[-1])
        elif 'sideAccess' in stop and stop['sideAccess'] is not False:
            raise ValueError('sideAccess must be a Boolean station flag')
    if not stations:
        raise ValueError('The elevated line needs a station')
    supports = list(portals(tracks,road,geo.STRtree(solids+feet),bays,frame=frame))
    for _,posts in supports:
        feet.extend(posts)
    for station in access_stations:
        station['sideAccess']=side_access(station,[pair for pair,_ in supports],height)
    focus = min((geo.Point(s['center']) for s in stations),key=frame.centroid.distance)
    paths = [dict(points=geo.get_coordinates(t).round(3).tolist(),phase=t.project(focus)-40-i*155,
                  speed=speed,headway=headway) for i,t in enumerate(tracks)]
    if not supports or len(supports)>512:
        raise ValueError('Invalid elevated support count')
    data = dict(height=height,tracks=paths,portals=[pair for pair,_ in supports],stations=stations)
    (output/'elevated-rail.json').write_text(json.dumps(data)+'\n')
    return tracks,feet,focus
