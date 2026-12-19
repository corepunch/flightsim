"""One plan in local metres drives terrain, buildings, roads and simulation."""
import json
import random

import numpy as np
import shapely as geo
from shapely.ops import nearest_points, substring

from city import ARCHITECTURE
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
                    width=str(width),parking='lane' if rule.get('parking') else 'no',
                    sidewalks=rule['sidewalks'])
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


def frontages(plan):
    """Fit the lots in each street row to a directed frontage in local metres."""
    forms = {}
    for name,points in plan.get('forms',{}).items():
        outline = geo.Polygon(points)
        if (not outline.is_valid or not outline.exterior.is_ccw or outline.bounds!=(0,0,1,1)
                or points[0][1]!=0 or points[1][1]!=0 or points[0][0]>=points[1][0]):
            raise ValueError(f'Invalid lot form {name}')
        forms[name] = np.asarray(points)
    for district,settings in plan.get('districts',{}).items():
        storey = settings.get('storey',STOREY_HEIGHT)
        if not 3<=storey<=10:
            raise ValueError(f'Invalid storey height in {district}')
        for row in settings['rows']:
            start,end = np.asarray(row['front'],dtype=float)
            length = np.linalg.norm(end-start)
            depth = row['depth']
            names = row['lots']
            gap = row.get('gap',settings['gap'])
            if not names or depth<8 or gap<0 or length-gap*(len(names)-1)<10*len(names):
                raise ValueError(f'Invalid frontage in {district}: {row}')
            along = (end-start)/length
            basis = np.array([along,right(along)])
            use = row.get('use',settings['use'])
            levels = row.get('floors',settings['floors'])
            roof = row.get('roof',settings.get('roof','flat'))
            # Keep both ends fixed. An edit on another street must not move party walls.
            rng = random.Random(f"{plan['seed']}:{row['front']}")
            pitch = (length+gap)/len(names)
            variation = min(pitch*.12,(pitch-gap-10)/2)
            left = 0.
            shapes = []
            for i,name in enumerate(names,1):
                stop = length if i==len(names) else i*pitch-gap+rng.uniform(-variation,variation)
                if name not in forms:
                    raise ValueError(f'Unknown lot form {name} in {district}')
                coords = forms[name]*[stop-left,depth]+[left,0]
                shape = geo.Polygon(start+coords@basis)
                if not FRAME.covers(shape):
                    raise ValueError(f'Lot outside district: {shape.bounds}')
                shapes.append(shape)
                left = stop+gap
            if gap==0 and len(shapes)>1:
                # Insert each short wing's endpoint into the longer party wall
                # before the parcel grid rounds both sides of a sloping street.
                corners = geo.extract_unique_points(geo.GeometryCollection(shapes))
                shapes = geo.snap(shapes,corners,1e-7)
            for shape in shapes:
                yield shape,use,rng.randint(*levels),roof,storey


def buildings(plan,survey,streets,road,walk):
    rng = random.Random(plan['seed'])
    objects,doors = [],[]
    axes = geo.union_all([g for g,_ in streets])
    parks = [box(bounds) for bounds in plan.get('parks',[])]
    survey.cover = [(p,'grass') for p in parks]
    public = geo.union_all([road,walk,*parks])
    geo.prepare(public)
    def add(shape,levels,use,garages=(),*,platted=False,roof='flat',storey=STOREY_HEIGHT):
        if not isinstance(levels,int) or not 1<=levels<=60:
            raise ValueError('Expected 1 to 60 floors')
        if use not in ('apartments','office','retail','industrial','hotel'):
            raise ValueError(f'Unknown building use {use}')
        if public.intersects(shape) and public.intersection(shape).area>.001:
            raise ValueError(f'Building crosses a public surface {shape.bounds}')
        outline = shape.exterior.coords
        if platted:
            outline = outline[:2]
        edges = [geo.LineString([a,b]) for a,b in zip(outline,outline[1:])]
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
        tags = {'building':use,'building:levels':str(levels),'height':levels*storey}
        if platted:
            tags['platted'] = True
            if roof not in ('flat','gabled','hipped','mansard','quadruple_saltbox'):
                raise ValueError(f'Unknown roof {roof}')
            tags['roof:shape'] = roof
            if roof!='flat':
                tags['roof:height'] = 2.4
                tags['height'] += tags['roof:height']
        if use=='retail':
            trade = rng.choice(['bakery','books','convenience','video','electronics','hardware','florist'])
            # A concave lot's centre can be in the yard. Step along the wall normal.
            edge = min(edges,key=door.distance)
            along = axis(edge,edge.length/2)
            normal = right(along)
            tenant = geo.Point(door.coords[0]+normal*(.25 if shape.exterior.is_ccw else -.25))
            if not shape.contains(tenant):
                raise ValueError(f'Shop entrance lacks depth at {door}')
            survey.uses.append((tenant,dict(shop=trade)))
        if use=='industrial':
            survey.landuse.append((shape,use))
        objects.append((shape,tags))

    for row in plan.get('buildings',[]):
        shape = box(row['box'])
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
    for shape,use,levels,roof,storey in frontages(plan):
        add(shape,levels,use,platted=True,roof=roof,storey=storey)
    survey.set_buildings(objects)
    survey.doors = geo.STRtree(doors)
    verify_footprints([shape for shape,_ in objects])
    return parcels([(shape,(tags['height'],0)) for shape,tags in objects])


def extend_pavement(walk, road, parks, footprints, limit=8.0):
    """Continue the raised walk from the profile strip to a nearby street wall.

    The profile width is the minimum. A wall set back by at most `limit`
    metres gets pavement at the same height, clipped so the added slab does
    not cross the road, a park or a footprint. Side walls, whose far end is
    outside that limit, stay unpaved.
    """
    footprints = [p for p in footprints if p is not None and not p.is_empty]
    if not footprints or walk.is_empty:
        return walk
    blocked = geo.union_all([road, *parks, *footprints])
    extra = []
    for shape in footprints:
        for part in geo.get_parts(shape):
            if part.geom_type != 'Polygon':
                continue
            for a, b in zip(part.exterior.coords, list(part.exterior.coords)[1:]):
                edge = geo.LineString([a, b])
                if edge.length < 0.5:
                    continue
                da, db = walk.distance(geo.Point(a)), walk.distance(geo.Point(b))
                if not (0.05 < da <= limit and 0.05 < db <= limit):
                    continue
                mid = edge.interpolate(0.5, normalized=True)
                bridge = geo.LineString([mid, nearest_points(mid, walk)[1]])
                if bridge.intersection(road).length > 0.05:
                    continue
                slab = edge.buffer(max(da, db) + 0.02, cap_style='flat')
                piece = slab.difference(blocked)
                for gap in geo.get_parts(piece):
                    if gap.geom_type == 'Polygon' and gap.area > 0.05 and gap.distance(walk) < 0.05:
                        extra.append(gap)
    if not extra:
        return walk
    return walk.union(geo.union_all(extra)).difference(road)


def cook(path,output):
    game = path.parent.parent
    title = json.loads((game/'game.json').read_text())['title']
    fleet = json.loads((game/'Data/Vehicles/Lineup/fleet.json').read_text())
    plan = json.loads(path.read_text())
    if plan['version']!=2:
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
    # Garage clearance still sees the profile strip. Ramps then cut the walk
    # after it has been carried up to the walls.
    walk = extend_pavement(walk, road, [p for p, _ in survey.cover], list(survey.footprints.geometries))
    ramps = driveway_ramps(road,walk,survey)
    patches = [(road,ROAD),(walk.difference(trails),WALK),(trails,WALK_PAVERS)]
    play(output,survey,lines,sections,road,walk,volumes,trees,patches,ramps,bays,parking,metro,
         path.stem,city,f"{plan['name']} · {title}",fleet)
    patches.extend((bay.footprint(.18),WALK) for bay in bays)
    layers = dict(poi=[],landuse=survey.landuse,water=[])
    compiler = DistrictBuildings(city,layers,[(g,t['highway']) for g,t in lines],survey,patches,bays=bays)
    compiler.compile(output,volumes)
    compiler.atlas.bake(ARCHITECTURE/'panes.jpg',output/'street-windows.jpg')
    write_terrain(output,city,volumes,patches,ArcadePavement(compiler.arcades),ramps,sections.wear())
