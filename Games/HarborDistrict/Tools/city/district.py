"""One plan in local metres drives terrain, buildings, roads and simulation."""
import json
import random

import numpy as np
import shapely as geo
from shapely.ops import substring

from city import DATA
from city.buildings.facades import DistrictBuildings
from city.buildings.garages import Bay, garage_bays
from city.buildings.parcels import parcels, verify_footprints
from city.play import play
from city.streets.driveways import driveway_ramps
from city.streets.network import axis, right
from city.streets.wear import StreetSections
from city.survey import FRAME, LOW, STOREY_HEIGHT, Survey
from city.terrain.lighting import ArcadePavement
from city.terrain.mesh import City, ROAD, WALK, write_terrain
from city.terrain.finishes import WALK_PAVERS


def terrain(heights):
    """Resample the authored metre grid at 5 m intervals, quantizing only once."""
    h = np.asarray(heights,dtype=float)
    if h.ndim!=2 or min(h.shape)<2 or not np.isfinite(h).all() or abs(h).max()>327:
        raise ValueError('Expected a rectangular height grid in metres')
    def expand(rows):
        return np.array([np.interp(np.linspace(0,1,201),np.linspace(0,1,len(r)),r) for r in rows])
    return City(LOW, np.rint(expand(expand(h).T).T*100).astype('<i2'))


def polyline(points):
    line = geo.LineString(points)
    if not FRAME.covers(line) or not line.is_simple or any(a==b for a,b in zip(points,points[1:])):
        raise ValueError(f'Invalid polyline {points}')
    return line


def streets(plan,survey):
    names,roads,footways,parking,trees = {},[],[],[],[]
    for row in plan['roads']:
        name = row['name']
        if not isinstance(name,str) or not name.strip() or name in names:
            raise ValueError(f'Duplicate or empty street name {name}')
        line = polyline(row['points'])
        rule = plan['profiles'][row['profile']]
        width,lanes = rule['width'],rule['lanes']
        half = width/2
        if not 5<=width<=20 or type(lanes) is not int or lanes not in (2,4,6) or not 5<=rule['speed']<=100:
            raise ValueError(f'Invalid profile on {name}')
        tags = dict(highway='residential',name=name,lanes=str(lanes),maxspeed=str(rule['speed']),
                    width=str(width),parking='lane' if rule.get('parking') else 'no')
        names[name] = line,half,tags
        roads.append(line.buffer(half,cap_style='flat',join_style='mitre'))
        left,rt = rule['sidewalks']
        for sign,w in ((-1,left),(1,rt)):
            if w==0:
                continue
            if not 1<=w<=15:
                raise ValueError(f'Invalid sidewalk on {name}')
            footways.append(line.buffer(sign*(half+w),single_sided=True,join_style='mitre'))
            path = geo.offset_curve(line,sign*(half+w/2))
            survey.ways.append((name,path,dict(highway='footway',footway='sidewalk')))
    road = geo.union_all(roads).intersection(FRAME)
    paths = []
    for path in plan.get('paths',[]):
        line = polyline(path['points'])
        if not 1<=path['width']<=12:
            raise ValueError('Invalid path width')
        paths.append(line.buffer(path['width']/2,join_style='bevel'))
        survey.ways.append((None,line,dict(highway='footway',footway='sidewalk')))
    trails = geo.union_all(paths).intersection(FRAME).difference(road)
    walk = geo.union_all(footways+[trails]).intersection(FRAME).difference(road)
    # Node every geometric crossing before generating lanes and curb access.
    segments = []
    for line,half,tags in names.values():
        stops = {0.,line.length}
        for other,_,_ in names.values():
            if line is other or line.disjoint(other):
                continue
            for point in geo.get_parts(line.intersection(other)):
                if point.geom_type!='Point':
                    raise ValueError('Overlapping street axes')
                stops.add(line.project(point))
        chain = sorted(stops)
        for a,b in zip(chain,chain[1:]):
            segment = substring(line,a,b)
            segments.append((segment,tags))
            if b-a<38:
                continue
            for sign in (-1,1):
                if tags['parking']=='lane':
                    lane = geo.offset_curve(substring(line,a+16,b-16),sign*(half-1.3))
                    parking.append((lane.buffer(1.15,cap_style='flat'),dict(capacity=int(lane.length/6.3))))
                for i,d in enumerate(np.arange(a+21,b-15,23)):
                    p = np.array(line.interpolate(d).coords[0])+right(axis(line,d))*sign*(half+1)
                    point = geo.Point(p)
                    if walk.contains(point) and road.distance(point)>.65:
                        if i%2:
                            trees.append(p.tolist())
                        else:
                            survey.controls.append((None,point,dict(highway='street_lamp')))
            for end,direction in ((a,1),(b,-1)):
                if end in (0,line.length):
                    continue
                d = end+direction*12
                p = np.array(line.interpolate(d).coords[0])
                offset = right(axis(line,d))*half
                crossing = geo.LineString([p-offset,p+offset])
                if all(walk.distance(geo.Point(q))<.05 for q in crossing.coords):
                    survey.ways.append((None,crossing,dict(highway='footway',footway='crossing',
                                      crossing='traffic_signals',**{'crossing:markings':'zebra'})))
                    survey.kerbs.extend((geo.Point(q),dict(kerb='lowered')) for q in crossing.coords)
    metro = plan['metro']
    track,half,_ = names[metro['road']]
    return segments,road,walk,trails,parking,trees,(track,half,metro)


def box(bounds):
    shape = geo.box(*bounds)
    if bounds!=list(shape.bounds) or not shape.area or not FRAME.covers(shape):
        raise ValueError(f'Invalid box {bounds}')
    return shape


def buildings(plan,survey,streets,road,walk):
    rng = random.Random(plan['seed'])
    objects,doors = [],[]
    axes = geo.union_all([g for g,_ in streets])
    parks = [box(bounds) for bounds in plan.get('parks',[])]
    survey.cover = [(p,'grass') for p in parks]
    public = geo.union_all([road,walk,*parks])
    geo.prepare(public)
    def add(shape,levels,use,garages=()):
        if not isinstance(levels,int) or not 1<=levels<=60:
            raise ValueError('Expected 1 to 60 floors')
        if use not in ('apartments','office','retail','industrial','hotel'):
            raise ValueError(f'Unknown building use {use}')
        edges = [geo.LineString([a,b]) for a,b in zip(shape.exterior.coords,list(shape.exterior.coords)[1:])]
        # Select a street-facing entrance with clear jambs beside any vehicle bays.
        entries = [geo.Point(xy) for xy in garages]
        candidates = [edge.interpolate(f,normalized=True) for edge in sorted(edges,key=lambda edge: axes.distance(edge.interpolate(.5,normalized=True)))
                      for f in (.5,.25,.75)]
        door = next((p for p in candidates if all(p.distance(q)>Bay.width/2+1.5 for q in entries)),None)
        if door is None:
            raise ValueError('No room for a pedestrian door beside the garage')
        doors.append(door)
        survey.main_doors.add(door.coords[0])
        survey.door_tags.append(dict(entrance='main'))
        tags = {'building':use,'building:levels':str(levels),'height':levels*STOREY_HEIGHT}
        if use=='retail':
            trade = rng.choice(['bakery','books','convenience','video','electronics','hardware','florist'])
            # Project the tenant onto the actual entrance wall, including on square lots.
            tenant = geo.LineString([door,shape.envelope.centroid]).interpolate(.25)
            survey.uses.append((tenant,dict(shop=trade)))
        if use=='industrial':
            survey.landuse.append((shape,use))
        objects.append((shape,tags))

    for row in plan.get('buildings',[]):
        shape = box(row['box'])
        if public.intersection(shape).area>.001:
            raise ValueError(f'Building crosses a public surface {shape.bounds}')
        if 'court' in row:
            court = shape.buffer(-row['court'],join_style='mitre')
            if court.is_empty or not shape.contains_properly(court):
                raise ValueError('Invalid courtyard inset')
            shape = shape.difference(court)
        add(shape,row['floors'],row['use'],row.get('garages',[]))
        for xy in row.get('garages',[]):
            entry = geo.Point(xy)
            if shape.exterior.distance(entry)>.01:
                raise ValueError('Garage entrance must sit on exterior wall')
            survey.uses.append((entry,dict(amenity='parking_entrance')))
            survey.ways.append((None,geo.shortest_line(axes,entry),dict(highway='service',width='4')))
    reserved = geo.union_all([public,*[g for g,_ in objects]])
    for zone in plan.get('zones',[]):
        area = box(zone['box'])
        pitch = zone['lot']
        if not 15<=pitch<=100:
            raise ValueError('Lot size must be 15–100 m')
        low,high = zone['floors']
        usable = area.difference(reserved)
        geo.prepare(usable)
        x0,y0,x1,y1 = area.bounds
        for x in np.arange(x0,x1-14,pitch):
            for y in np.arange(y0,y1-14,pitch):
                cell = geo.box(x+1,y+1,min(x+pitch,x1)-1,min(y+pitch,y1)-1)
                if not usable.intersects(cell):
                    continue
                for piece in geo.get_parts(cell.intersection(usable)):
                    if piece.geom_type!='Polygon':
                        continue
                    a,b,c,d = piece.bounds
                    shape = geo.box(a,b,c,d)
                    if min(c-a,d-b)>=11 and usable.covers(shape):
                        add(shape,rng.randint(low,high),zone['use'])
        reserved = reserved.union(area)
    survey.set_buildings(objects)
    survey.doors = geo.STRtree(doors)
    verify_footprints([shape for shape,_ in objects])
    return parcels([(shape,(tags['height'],0)) for shape,tags in objects])


def cook(path,output):
    plan = json.loads(path.read_text())
    if plan['version']!=1:
        raise ValueError('Unsupported district version')
    output.mkdir(parents=True,exist_ok=True)
    survey = Survey()
    city = terrain(plan['heights'])
    lines,road,walk,trails,parking,trees,metro = streets(plan,survey)
    volumes = buildings(plan,survey,lines,road,walk)
    bays = garage_bays(survey,road,walk,volumes)
    if len(bays)!=sum(len(b.get('garages',[])) for b in plan.get('buildings',[])):
        raise ValueError('Garage requires a clear curb approach and 11.5 m of interior depth')
    # Rail supports and garage floors share the renderer's fixed zero datum.
    track,half,_ = metro
    level = geo.union_all([track.buffer(half+5),*[b.footprint(.25,front=-10) for b in bays]])
    z,x = np.nonzero(city.field)
    if geo.intersects_xy(level.buffer(5),x*5-500,z*5-500).any():
        raise ValueError('Keep metro and garage approaches on the zero-height terrace')
    sections = StreetSections(lines,road)
    ramps = driveway_ramps(road,walk,survey)
    patches = [(road,ROAD),(walk.difference(trails),WALK),(trails,WALK_PAVERS)]
    play(output,survey,lines,sections,road,walk,volumes,trees,patches,ramps,bays,parking,metro,path.stem,city)
    patches.extend((bay.footprint(.18),WALK) for bay in bays)
    layers = dict(poi=[],landuse=survey.landuse,water=[])
    compiler = DistrictBuildings(city,layers,[(g,t['highway']) for g,t in lines],survey,patches,bays=bays)
    compiler.compile(output,volumes)
    compiler.atlas.bake(DATA/'Architecture/panes.jpg',output/'street-windows.jpg')
    write_terrain(output,city,volumes,patches,ArcadePavement(compiler.arcades),ramps,sections.wear())
