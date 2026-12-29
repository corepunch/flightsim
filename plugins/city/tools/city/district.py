"""One plan in local metres drives terrain, buildings, roads and simulation."""
import json
import random
from dataclasses import dataclass

import numpy as np
import shapely as geo
from shapely.ops import substring

from city.buildings.facades import DistrictBuildings
from city.buildings.access import choose_entry
from city.buildings.houses import house_roof_height
from city.neighborhoods import site_candidates, home_driveways
from city.buildings.garages import Bay, garage_bays, authored_service_lanes
from city.buildings.parcels import fit_lot, parcels, street_edges, street_corner, verify_footprints
from city.play import play
from city.streets.driveways import driveway_ramps
from city.streets.fixtures import alley_bins
from city.streets.network import axis, right
from city.streets.pavement import path_sidewalks, round_corners, park_plazas, terminal_walks
from city.streets.wear import StreetSections
from city.survey import DEFAULT_SIZE, FRAME, STOREY_HEIGHT, Survey, lower_corner
from city.terrain.lighting import ArcadePavement
from city.terrain.mesh import City, GROUND_CONCRETE, LAWN, ROAD, WALK, write_terrain
from city.terrain.finishes import WALK_PAVERS, WALK_SLAB


def terrain(heights,size_m=DEFAULT_SIZE):
    """Resample the authored metre grid at 5 m intervals, quantizing only once."""
    h = np.asarray(heights,dtype=float)
    if h.ndim!=2 or min(h.shape)<2 or not np.isfinite(h).all() or abs(h).max()>327:
        raise ValueError('Expected a rectangular height grid in metres')
    low = lower_corner(size_m)
    samples = size_m//5+1
    def expand(rows):
        return np.array([np.interp(np.linspace(0,1,samples),np.linspace(0,1,len(r)),r) for r in rows])
    return City(low, np.rint(expand(expand(h).T).T*100).astype('<i2'))


def plan_terrain(plan):
    city = terrain(plan['heights'],plan.get('sizeMeters',DEFAULT_SIZE))
    # Preserve exact local height samples for an existing neighborhood when
    # the enclosing authored frame is enlarged. No coordinate rescaling.
    for patch in plan.get('heightPatches',[]):
        tile=terrain(patch['heights'],patch['sizeMeters'])
        low=np.asarray(patch['center'])+tile.low-city.low
        if np.any(low<0) or np.any(low%5) or np.any(low//5+np.array(tile.field.shape[::-1])>np.array(city.field.shape[::-1])):
            raise ValueError(f'Height patch out of bounds or off the 5 m grid: {patch}')
        x,z=(low//5).astype(int); h,w=tile.field.shape
        city.field[z:z+h,x:x+w]=tile.field
    return city


def polyline(points,*,frame=FRAME):
    line = geo.LineString(points)
    if not frame.covers(line) or not line.is_simple or any(a==b for a,b in zip(points,points[1:])):
        raise ValueError(f'Invalid polyline {points}')
    return line


def streets(plan,survey):
    names,roads,footways,parking,trees = {},[],[],[],[]
    survey.pedestrian_axes=[]
    for row in plan['roads']:
        name = row['name']
        if not isinstance(name,str) or not name.strip() or name in names:
            raise ValueError(f'Duplicate or empty street name {name}')
        line = polyline(row['points'],frame=survey.frame)
        rule = plan['profiles'][row['profile']]
        width,lanes = rule['width'],rule['lanes']
        half = width/2
        if not 5<=width<=20 or type(lanes) is not int or lanes not in (2,4,6) or not 5<=rule['speed']<=100:
            raise ValueError(f'Invalid profile on {name}')
        tags = dict(highway='residential',name=name,lanes=str(lanes),maxspeed=str(rule['speed']),
                    width=str(width),parking='lane' if rule.get('parking') else 'no',
                    sidewalks=rule['sidewalks'])
        # Authored lane count, travel and speed remain independent of paint.
        # Quiet residential courts/mews can be two-way without center stripes.
        marked=row.get('laneMarkings',rule.get('laneMarkings'))
        if marked is not None:
            if type(marked) is not bool:raise ValueError(f'Invalid laneMarkings on {name}')
            tags['lane_markings']='yes' if marked else 'no'
        names[name] = line,half,tags
        roads.append(line.buffer(half,cap_style='flat',join_style='mitre'))
        left,rt = rule['sidewalks']
        bulb = row.get('culdesac',0)
        if bulb:
            if not half+1<=bulb<=16 or not min(left,rt):
                raise ValueError(f'Invalid turning head on {name}')
            head=geo.Point(line.coords[-1])
            roads.append(head.buffer(bulb,quad_segs=12))
            footways.append(head.buffer(bulb+min(left,rt),quad_segs=12))
            # The turning head has real paved sidewalk around the bulb.
            # Its ordinary road-offset axes stop at the end of the street.
            # Preserve the actual curb arc for living walkers only.
            survey.pedestrian_axes.append(head.buffer(bulb+min(left,rt)*.5,quad_segs=12).boundary)
        for sign,w in ((-1,left),(1,rt)):
            if w==0:
                continue
            if not 1<=w<=15:
                raise ValueError(f'Invalid sidewalk on {name}')
            footways.append(line.buffer(sign*(half+w),single_sided=True,join_style='mitre'))
            path = geo.offset_curve(line,sign*(half+w/2))
            survey.ways.append((name,path,dict(highway='footway',footway='sidewalk')))
    road = geo.union_all(roads).intersection(survey.frame)
    paths = []
    for path in plan.get('paths',[]):
        line = polyline(path['points'],frame=survey.frame)
        if not 1<=path['width']<=12:
            raise ValueError('Invalid path width')
        paths.append(line.buffer(path['width']/2,join_style='bevel'))
        survey.paths.append((line,path['width']))
        survey.ways.append((None,line,dict(highway='footway',footway='sidewalk')))
    trails = geo.union_all(paths).intersection(survey.frame).difference(road)
    walk = geo.union_all(footways+[trails]).intersection(survey.frame).difference(road)
    clear_walk=walk.buffer(-.38,quad_segs=2)
    geo.prepare(clear_walk)
    # Node every geometric crossing before generating lanes and curb access.
    segments = []
    junctions = {}
    for line,half,tags in names.values():
        for other,other_half,other_tags in names.values():
            if line is other or line.disjoint(other):
                continue
            for point in geo.get_parts(line.intersection(other)):
                if point.geom_type=='Point':
                    junctions.setdefault(tuple(np.round(point.coords[0],4)),set()).update((tags['name'],other_tags['name']))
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
                    width=tags["sidewalks"][0 if sign<0 else 1]
                    # The old fixed 1m offset occupies the middle of a
                    # narrow sidewalk. Keep a verified .38m walk clearance
                    # on both sides of the actual footprint and curb.
                    radius=.35 if i%2 else .30
                    shoulder=1.
                    tangent=axis(line,d);outward=right(tangent)*sign
                    if width<shoulder+radius+.76:
                        shoulder=.70
                        if width<shoulder+radius+.78:continue
                    p = np.array(line.interpolate(d).coords[0])+outward*(half+shoulder)
                    point = geo.Point(p)
                    if shoulder!=1.:
                        inner=p+outward*(radius+.40)
                        pass_line=geo.LineString([inner-tangent*(radius+.38),inner+tangent*(radius+.38)])
                        if not clear_walk.covers(pass_line):continue
                    if walk.contains(point) and road.distance(point)>.65:
                        if i%2:
                            trees.append(p.tolist())
                        else:
                            survey.controls.append((None,point,dict(highway='street_lamp')))
            for end,direction in ((a,1),(b,-1)):
                if end in (0,line.length):
                    continue
                node = line.interpolate(end)
                intersecting = junctions.get(tuple(np.round(node.coords[0],4)),{tags['name']})
                street_design = plan.get('urbanDesign',{}).get('roads')
                controlled = not street_design or any(int(names[name][2]['lanes'])>=4 for name in intersecting)
                # Set the crossing beyond the actual intersecting asphalt.
                # This keeps bends and wide avenues clear without imposing a
                # 12 m setback on every little residential lane.
                u = axis(line,end)
                clearances = []
                for name in intersecting-{tags['name']}:
                    other,half_other,_ = names[name]
                    v = axis(other,other.project(node))
                    sine = abs(u[0]*v[1]-u[1]*v[0])
                    clearances.append(half_other/max(sine,.25)+3.1)
                setback = max(clearances or [9.])
                if not street_design:
                    setback = 12
                if b-a<2*(setback+3):
                    continue
                d = end+direction*setback
                p = np.array(line.interpolate(d).coords[0])
                offset = right(axis(line,d))*half
                crossing = geo.LineString([p-offset,p+offset])
                if all(walk.distance(geo.Point(q))<.05 for q in crossing.coords):
                    survey.ways.append((None,crossing,dict(highway='footway',footway='crossing',
                                      crossing='traffic_signals' if controlled else 'uncontrolled',**{'crossing:markings':'zebra'})))
                    survey.kerbs.extend((geo.Point(q),dict(kerb='lowered')) for q in crossing.coords)
    metro = plan['metro']
    track,half,_ = names[metro['road']]
    return segments,road,walk,trails,parking,trees,(track,half,metro)


def box(bounds,*,frame=FRAME):
    shape = geo.box(*bounds)
    if bounds!=list(shape.bounds) or not shape.area or not frame.covers(shape):
        raise ValueError(f'Invalid box {bounds}')
    return shape


def frontages(plan,road=None,walk=None,reserved=None,*,frame=FRAME):
    """Fit the lots in each street row to a directed frontage in local metres."""
    public = road.union(walk) if road is not None else None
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
            front = first_side = last_side = False
            if gap==0 and public is not None:
                front,first_side,last_side = street_edges(start,basis,length,depth,road,walk)
            use = row.get('use',settings['use'])
            levels = row.get('floors',settings['floors'])
            roof = row.get('roof',settings.get('roof','flat'))
            # Keep both ends fixed. An edit on another street must not move party walls.
            # A zero gap is a party wall. About one joint in eight opens a
            # narrow service slot; the bin for that slot is placed later.
            # The alley draw uses its own stream so lot widths stay put.
            rng = random.Random(f"{plan['seed']}:{row['front']}")
            alley = random.Random(f"{plan['seed']}:{row['front']}:alley")
            # Each slot takes 1.4 m out of the width that the minimum lot size left over.
            openings = int((length-10*len(names))//1.4) if gap==0 else 0
            gaps = []
            for _ in range(len(names)-1):
                if openings and alley.random()<0.125:
                    gaps.append(1.4)
                    openings -= 1
                else:
                    gaps.append(gap)
            pitch = (length+gap)/len(names)
            variation = min(pitch*.12,(pitch-gap-10)/2)
            left = 0.
            shapes, slots = [], []
            uniform = all(item==gap for item in gaps)
            spare = length-sum(gaps)
            share = spare/len(names)
            slack = min(share*.12,(share-10)/2) if share>10 else 0
            remaining = spare
            for i,name in enumerate(names,1):
                if name not in forms:
                    raise ValueError(f'Unknown lot form {name} in {district}')
                if i==len(names):
                    stop = length
                elif uniform:
                    stop = i*pitch-gap+rng.uniform(-variation,variation)
                else:
                    room = remaining-10*(len(names)-i)
                    width = min(max(share+rng.uniform(-slack,slack),10),room)
                    remaining -= width
                    stop = left+width
                coords = forms[name]*[stop-left,depth]+[left,0]
                shape = fit_lot(coords,start,basis,public,reserved,frame=frame,front=front,
                                left=first_side and i==1,right=last_side and i==len(names))
                if not frame.covers(shape):
                    raise ValueError(f'Lot outside district: {shape.bounds}')
                slot = None
                # Only the opened 1.4 m joint is a slot. An authored gap stays a yard.
                if i>1 and gaps[i-2]>gap:
                    mid = left-gaps[i-2]/2
                    mouth = start+along*mid+basis[1]*1.6
                    slot = geo.LineString([mouth, mouth+basis[1]*5])
                shapes.append(shape)
                slots.append(slot)
                left = stop+(gaps[i-1] if i<len(names) else 0)
            if any(item==0 for item in gaps) and len(shapes)>1:
                # Insert each short wing's endpoint into the longer party wall
                # before the parcel grid rounds both sides of a sloping street.
                # Adjacent clips can compute the same intersection a few ulps apart.
                corners = geo.extract_unique_points(geo.GeometryCollection(shapes))
                shapes = geo.snap(shapes,geo.set_precision(corners,1e-8),1e-7)
            for shape,slot in zip(shapes,slots):
                yield shape,use,rng.randint(*levels),roof,storey,district,slot


def buildings(plan,survey,streets,road,walk,transport_lots=None):
    rng = random.Random(plan['seed'])
    objects,doors = [],[]
    addresses = []
    design = plan.get("urbanDesign", {})
    from city.buildings.art_direction import district_styles
    art = district_styles(plan)
    survey.entrance_paths, survey.corner_plazas, survey.corner_treatments = [],[],[]
    survey.addresses = []
    axes = geo.union_all([g for g,_ in streets])
    parks = [box(bounds,frame=survey.frame) for bounds in plan.get('parks',[])]
    survey.public_parks = tuple(parks)
    survey.cover = [(p,'grass') for p in parks]
    survey.green_districts = [geo.box(*plan['autoDistricts'][name]['bounds']) for name in plan.get('greenDistricts',[])]
    surface_kinds={'sand','water','yard'}
    for surface in plan.get('surfaces',[]):
        shape=geo.Polygon(surface['points'])
        if surface['kind'] not in surface_kinds or not shape.is_valid or not survey.frame.covers(shape):
            raise ValueError(f'Invalid surface: {surface}')
        if surface['kind']=='water' and shape.intersection(road.union(walk)).area>.01:
            raise ValueError('Water overlaps public roads or walks')
        survey.cover.append((shape,surface['kind']))
    excluded=[p for p,k in survey.cover if k!='grass']
    public = geo.union_all([road,walk,*parks,*excluded])
    geo.prepare(public)
    def add(shape,levels,use,garages=(),*,platted=False,roof='flat',storey=STOREY_HEIGHT,district=None,facade_district=None):
        if not isinstance(levels,int) or not 1<=levels<=60:
            raise ValueError('Expected 1 to 60 floors')
        if use not in ('apartments','office','retail','industrial','hotel','villa','bungalow','cottage','shack'):
            raise ValueError(f'Unknown building use {use}')
        if public.intersects(shape) and public.intersection(shape).area>.001:
            raise ValueError(f'Building crosses a public surface {shape.bounds}')
        preferred = axis(geo.LineString(shape.exterior.coords[:2]),0)
        if platted and design.get('corners'):
            shape,plaza,treatments = street_corner(shape,road,walk,plan['seed'],radius=4.2)
            if treatments:
                survey.corner_plazas.append(plaza)
                survey.corner_treatments.extend(treatments)
        addresses.append((shape,use,list(garages),preferred if platted else None))
        tags = {'building':use,'building:levels':str(levels),'height':levels*storey}
        if district is not None:
            tags['district']=district
        if art:
            name=facade_district or district
            if name not in art:
                raise ValueError(f'Missing facade district for authored building {shape.bounds}')
            tags['district_art']=art[name]
        if design.get('addresses'):
            tags['authored_address'] = True
        if platted:
            tags['platted'] = True
            if roof not in ('flat','gabled','hipped','mansard','quadruple_saltbox'):
                raise ValueError(f'Unknown roof {roof}')
            tags['roof:shape'] = roof
            if roof!='flat':
                tags['roof:height'] = house_roof_height(use,shape)
                tags['height'] += tags['roof:height']
        if use=='industrial':
            survey.landuse.append((shape,use))
        objects.append((shape,tags))

    for row in plan.get('buildings',[]):
        shape = box(row['box'],frame=survey.frame)
        if 'court' in row:
            court = shape.buffer(-row['court'],join_style='mitre')
            if court.is_empty or not shape.contains_properly(court):
                raise ValueError('Invalid courtyard inset')
            shape = shape.difference(court)
        add(shape,row['floors'],row['use'],row.get('garages',[]),district=row.get('district'),
            facade_district=row.get('facadeDistrict'))
        for xy in row.get('garages',[]):
            entry = geo.Point(xy)
            if shape.exterior.distance(entry)>.01:
                raise ValueError('Garage entrance must sit on exterior wall')
            survey.uses.append((entry,dict(amenity='parking_entrance')))
            survey.ways.append((None,geo.shortest_line(axes,entry),dict(highway='service',width='4')))
    alleys = []
    reserved = geo.union_all([*parks,*(shape for shape,_ in objects)])
    for shape,use,levels,roof,storey,district,slot in frontages(plan,road,walk,reserved,frame=survey.frame):
        add(shape,levels,use,platted=True,roof=roof,storey=storey,facade_district=district)
        if slot is not None:
            alleys.append(slot)
    reserved = geo.union_all([*parks,*excluded,*(shape for shape,_ in objects)])
    sites,survey.infill_stats = site_candidates(plan,streets,road,walk,reserved,survey.frame,transport_lots)
    for site in sites:
        add(site.shape,site.floors,site.use,platted=True,roof=site.roof,storey=site.storey,district=site.district)
    survey.infill_sites=sites
    # Small public-path businesses have an authored pedestrian frontage, not
    # a fabricated road. Append after ordinary lots to preserve their identity
    # and existing seeded business mix when a boardwalk gets a new pavilion.
    pavilion_tenants={}
    if plan.get('publicPavilions') and not design.get('addresses'):
        raise ValueError('Public pavilions require physical authored addresses')
    path_network=geo.union_all([g.buffer(w/2,join_style='bevel') for g,w in survey.paths])
    category_tags={'sports':{'shop':'sports'},'gift':{'shop':'gift'},
                   'bicycle':{'shop':'bicycle'},'market':{'shop':'convenience'},
                   'ice_cream':{'amenity':'ice_cream'},'coffee':{'amenity':'cafe','cuisine':'coffee'}}
    for row in plan.get('publicPavilions',[]):
        shape=box(row['box'],frame=survey.frame)
        width,depth=np.subtract(shape.bounds[2:],shape.bounds[:2])
        tenant=category_tags.get(row.get('business'))
        zone=row.get('district')
        roof=row.get('roof','flat')
        if (tenant is None or zone not in plan.get('autoDistricts',{}) or
                roof not in ('flat','gabled','hipped') or min(width,depth)<6 or max(width,depth)>26 or
                not geo.box(*plan['autoDistricts'][zone]['bounds']).covers(shape) or
                path_network.is_empty or not shape.dwithin(path_network,2.0) or
                road.dwithin(shape,.6) or any(shape.dwithin(p,.3) for p,_ in objects)):
            raise ValueError(f'Public pavilion does not fit its actual path/address: {row}')
        add(shape,1,'retail',platted=True,roof=roof,storey=3.45,district=zone)
        pavilion_tenants[len(addresses)-1]=tenant
    # Address selection takes place after every footprint exists. Otherwise a
    # door can face the back of a neighbouring building or a distant road.
    if design.get('addresses'):
        network = geo.union_all([walk,*survey.corner_plazas])
        solids = geo.STRtree([p for p,t in objects])
        local_networks={}
        for i,(shape,use,garages,preferred) in enumerate(addresses):
            nearby = solids.query(shape,predicate='dwithin',distance=105)
            blocked = geo.union_all([solids.geometries[j] for j in nearby if j!=i])
            # Cache exact neighborhood clipping. GEOS rectangular fast clipping
            # can create invalid rings where a narrow alley touches a cell edge.
            # The 170 m margin exceeds the 110 m access graph search radius.
            if survey.size_m>DEFAULT_SIZE:
                cell=tuple(np.floor(np.asarray(shape.centroid.coords[0])/100).astype(int))
                if cell not in local_networks:
                    x,z=np.asarray(cell)*100
                    bounds=geo.box(x-170,z-170,x+270,z+270)
                    local_networks[cell]=(network.intersection(bounds),road.intersection(bounds))
                local_walk,local_road=local_networks[cell]
            else:
                local_walk,local_road=network,road
            if i in pavilion_tenants:
                # The actual footway, not the opposite traffic sidewalk, is
                # the public address for these small pedestrian businesses.
                local_walk=local_walk.intersection(path_network)
            entry = choose_entry(shape,local_walk,blocked,local_road,garages,preferred=preferred,frame=survey.frame)
            if entry is None:
                raise ValueError(f'No clear pedestrian access for {use} at {shape.centroid.wkt}')
            doors.append(entry.point)
            survey.addresses.append(entry)
            survey.main_doors.add(entry.point.coords[0])
            survey.door_tags.append(dict(entrance='main',address_use=use))
            if not entry.path.is_empty:
                survey.entrance_paths.append(entry.path)
            if use=='retail':
                business=pavilion_tenants.get(i)
                if business is None:
                    business=dict(shop=rng.choice(['bakery','books','convenience','video','electronics','hardware','florist']))
                tenant = geo.Point(np.array(entry.point.coords[0])+entry.inward*.4)
                if not shape.contains(tenant):
                    raise ValueError(f'Shop entrance lacks depth at {entry.point}')
                survey.uses.append((tenant,business))
    else:
        # Preserve simple survey-fixture semantics for older plans.
        for shape,use,garages,preferred in addresses:
            outline = shape.exterior.coords
            if preferred is not None:
                outline = outline[:2]
            edges = [geo.LineString([a,b]) for a,b in zip(outline,outline[1:])]
            entries = [geo.Point(xy) for xy in garages]
            choices = [edge.interpolate(f,normalized=True) for edge in sorted(edges,key=lambda edge: axes.distance(edge.interpolate(.5,normalized=True))) for f in (.5,.25,.75)]
            door = next((p for p in choices if all(p.distance(q)>Bay.width/2+1.5 for q in entries)),None)
            if door is None:
                raise ValueError('No room for a pedestrian door beside the garage')
            doors.append(door)
            survey.main_doors.add(door.coords[0])
            survey.door_tags.append(dict(entrance='main'))
            if use=='retail':
                trade = rng.choice(['bakery','books','convenience','video','electronics','hardware','florist'])
                edge = min(edges,key=door.distance)
                along = axis(edge,edge.length/2)
                normal = right(along)
                tenant = geo.Point(door.coords[0]+normal*(.25 if shape.exterior.is_ccw else -.25))
                if not shape.contains(tenant):
                    raise ValueError(f'Shop entrance lacks depth at {door}')
                survey.uses.append((tenant,dict(shop=trade)))
    # Industrial support offices are appended only after every original
    # address has been selected. Their real public door must not move any
    # earlier entrance or create a private freight pedestrian shortcut.
    if plan.get('industrialServiceOffices'):
        if not design.get('addresses') or not design.get('livingPeople'):
            raise ValueError('Industrial service offices require real living addresses')
        from city.industrial_services import sites as service_sites
        survey.industrial_service_entries=[];survey.industrial_service_stats={}
        services=service_sites(plan,road,walk,[p for p,t in objects],survey.frame)
        for service in services:
            shape=service['shape'];key=service['yard']
            blocked=geo.union_all([p for p,t in objects])
            entry=choose_entry(shape,service['frontage'],blocked,road,(),frame=survey.frame)
            if (entry is None or entry.path.is_empty or entry.path.intersects(service['drive'])
                    or entry.path.intersects(service['parcel']) or not walk.intersects(entry.path)):
                raise ValueError(f'No real public industrial office entrance: {key}')
            add(shape,1,'office',district=service['district'],storey=3.45)
            objects[-1][1]['industrial_service']=service['purpose']
            doors.append(entry.point);survey.addresses.append(entry)
            survey.main_doors.add(entry.point.coords[0]);survey.door_tags.append(dict(entrance='main',address_use='office'))
            survey.entrance_paths.append(entry.path)
            survey.industrial_service_entries.append((service,entry))
            survey.industrial_service_stats[key]=dict(purpose=service['purpose'],box=list(shape.bounds),
                door=list(entry.point.coords[0]),approachLength=round(entry.centerline.length,2))
    from city.buildings.landmarks import reserve_ground
    reserve_ground(plan,survey,objects,doors,road,walk,geo.union_all([*parks,*excluded]))
    for point in alley_bins(alleys,[shape for shape,_ in objects],random.Random(plan['seed'])):
        survey.uses.append((point,dict(amenity='waste_basket')))
    survey.set_buildings(objects)
    survey.doors = geo.STRtree(doors)
    verify_footprints([shape for shape,_ in objects])
    return parcels([(shape,(tags['height'],0)) for shape,tags in objects])


def furnish_paths(survey,road,walk,trails,trees,bays):
    """Keep the full path open and stagger planting and seating on its shoulders."""
    obstacles = geo.STRtree([road,*survey.footprints.geometries,*[bay.approach(road) for bay in bays],
                             *getattr(survey,'entrance_paths',[]),*[p.buffer(1.5) for p in survey.doors.geometries]])
    occupied = [geo.Point(p) for p in trees]+[p for _,p,_ in survey.controls]
    pads = []
    for line,width in survey.paths:
        for side in (-1,1):
            for i,d in enumerate(np.arange(12 if side<0 else 19,line.length-10,14)):
                along = axis(line,d)
                out = right(along)*side
                center = np.array(line.interpolate(d).coords[0])
                kind = ('tree','bench','tree','lamp')[(i+(side>0))%4]
                p = center+out*(width/2+(2.6 if kind=='tree' else 1.5))
                point = geo.Point(p)
                if (not survey.frame.covers(point) or road.dwithin(point,7.2) or trails.dwithin(point,1.2)
                        or obstacles.query(point,predicate='dwithin',distance=1.2).size
                        or any(point.dwithin(q,4) for q in occupied)):
                    continue
                if kind=='tree':
                    if walk.dwithin(point,.7) or survey.footprints.query(point,predicate='dwithin',distance=3).size:
                        continue
                    trees.append(p.tolist())
                    bed = geo.LineString([p-along*2,p+along*2]).buffer(1.7)
                    if survey.frame.covers(bed) and bed.disjoint(walk) and not obstacles.query(bed,predicate='intersects').size:
                        survey.cover.append((bed,'grass'))
                else:
                    pad = geo.LineString([center,p+out*.8]).buffer(1.5 if kind=='bench' else .8,cap_style='flat')
                    if not survey.frame.covers(pad) or obstacles.query(pad,predicate='intersects').size:
                        continue
                    pads.append(pad)
                    bearing = str(round(np.degrees(np.arctan2(-out[0],out[1])))%360)
                    if kind=='bench':
                        survey.uses.append((point,dict(amenity='bench',direction=bearing)))
                    else:
                        survey.controls.append((None,point,dict(highway='street_lamp',direction=bearing)))
                occupied.append(point)
    return geo.union_all(pads)


def plant_lawns(survey,road,walk,trees,bays,seed):
    """Landscape open block interiors, leaving working yards and access paved."""
    blocks = []
    for block in geo.get_parts(survey.frame.difference(road)):
        lots = survey.footprints.query(block,predicate='contains')
        if len(lots) and all(survey.tags[i]['building']!='industrial' for i in lots):
            blocks.append(block)
    # Keep a continuous apron along the walls and a direct way out from
    # entrances with an intentional setback from the sidewalk.
    aprons = [p.buffer(2.5,join_style='mitre') for p in survey.footprints.geometries]
    access = [bay.approach(road).buffer(1) for bay in bays]
    access.extend(geo.shortest_line(p,road).buffer(1.6) for p in survey.doors.geometries
                  if not p.dwithin(walk,2.5))
    paved = geo.union_all([road,walk,*access,*getattr(survey,'private_driveways',[])])
    # Drop narrow leftover seams. Retain the authored parks and tree beds
    # even when the block has no buildings.
    open_ground = geo.union_all([*blocks,*getattr(survey,'green_districts',[])]).difference(paved).difference(geo.union_all(aprons))
    lawns = open_ground.buffer(-1.8,join_style='mitre').buffer(1.8,join_style='mitre').intersection(open_ground)
    grass = geo.union_all([lawns,*[p for p,kind in survey.cover if kind=='grass']])
    grass = grass.difference(paved).difference(geo.union_all([p for p,k in survey.cover if k!='grass']))
    # Low-density garden lots retain green private yards without making working ports grassy.
    gardens=geo.union_all([s.parcel for s in getattr(survey,'infill_sites',[]) if s.use in ('villa','bungalow','cottage','shack')])
    grass=grass.union(gardens.difference(geo.union_all([p for p in survey.footprints.geometries])).difference(paved))
    survey.cover = [(p,kind) for p,kind in survey.cover if kind!='grass']
    survey.cover.append((grass,'grass'))

    # Jitter inside a fixed grid so edits to one block leave other trees
    # in place. A 16 m pitch and 4 m jitter keep new trunks at least 8 m apart.
    rng = np.random.default_rng(seed)
    low = survey.low
    grid = np.mgrid[low[0]+8:-low[0]:16,low[1]+8:-low[1]:16].reshape(2,-1).T
    points = grid+rng.uniform(-4,4,grid.shape)
    interior = grass.buffer(-1.5,quad_segs=3)
    geo.prepare(interior)
    existing = geo.STRtree(geo.points(trees) if trees else [])
    fixtures = geo.STRtree([p for _,p,_ in survey.controls]+[p for p,_ in survey.uses])
    for xy in points[geo.contains_xy(interior,*points.T)]:
        point = geo.Point(xy)
        if (existing.query(point,predicate='dwithin',distance=8).size or
                fixtures.query(point,predicate='dwithin',distance=4).size or
                survey.footprints.query(point,predicate='dwithin',distance=4).size):
            continue
        trees.append(xy.tolist())
    return grass


@dataclass
class DistrictGeometry:
    survey: Survey
    city: City
    lines: list
    road: object
    walk: object
    volumes: list
    trees: list
    patches: list
    ramps: list
    bays: list
    parking: list
    metro: tuple
    sections: StreetSections
    grass: object


def geometry(plan):
    """The one source for full cooking, offline audits and layout diagnostics."""
    if plan['version']!=2:
        raise ValueError('Unsupported district version')
    survey = Survey(plan.get('sizeMeters',DEFAULT_SIZE))
    survey.exposed_side_windows=bool(plan.get('urbanDesign',{}).get('exposedSideWindows'))
    city = plan_terrain(plan)
    lines,road,walk,trails,parking,trees,metro = streets(plan,survey)
    from city.transport import Transport, TUNNEL
    survey.transport = Transport(plan,city)
    from city.traffic.layered_footing import verify_turning_heads
    verify_turning_heads(plan,survey.transport.render_cut)
    lot_reserve = geo.union_all([q for span in survey.transport.spans if span.mode!=TUNNEL for q in span.quads()])
    geo.prepare(lot_reserve)
    volumes = buildings(plan,survey,lines,road,walk,lot_reserve)
    survey.transport.verify(volumes,road,geo.union_all([p for p,k in survey.cover if k=='water']))
    from city.wayfinding import compile_wayfinding
    survey.transport_wayfinding,posts=compile_wayfinding(plan,survey.transport,road,volumes)
    if posts:
        grounded=[shape for shape,y in posts if abs(city.elevation(shape.centroid.coords[0])-y)<2]
        survey.transport.ground_reserve=survey.transport.ground_reserve.union(geo.union_all(grounded))
        survey.transport.lamps[:]=[lamp for lamp in survey.transport.lamps if not any(
            shape.dwithin(geo.Point(lamp['point']),.45) and abs(y-lamp['deckLevel'])<2 for shape,y in posts)]
    survey.transport_routes = list(survey.transport.routes())
    if not survey.transport.cut.is_empty:
        trees[:] = [p for p in trees if not survey.transport.cut.dwithin(geo.Point(p),.45)]
        survey.controls[:] = [(key,p,t) for key,p,t in survey.controls if not survey.transport.cut.dwithin(p,.3)]
    deep=survey.transport.deep_cut
    if not deep.is_empty:
        road=road.difference(deep);walk=walk.difference(deep);trails=trails.difference(deep)
        # Keep valid street-side walk segments and actual roof-level routes;
        # never let the old ground path walk across an open cut.
        survey.ways=[(key,part,t) for key,line,t in survey.ways
                     for part in (geo.get_parts(line.difference(deep)) if t.get('highway')=='footway' else (line,))
                     if part.geom_type=='LineString' and part.length>.05]
        survey.paths=[(part,width) for line,width in survey.paths
                      for part in geo.get_parts(line.difference(deep))
                      if part.geom_type=='LineString' and part.length>.05]
    survey.terminal_walks = geo.Polygon()
    if plan.get('urbanDesign',{}).get('roads'):
        # A ground street terminating at a layered carriageway is a through
        # connection, not a blind end. Cap only the land outside its actual
        # reserved pavement; otherwise a new curb would cross the ramp.
        cap_road = road.union(survey.transport.ground_reserve)
        survey.terminal_walks = terminal_walks(lines,cap_road,walk,survey.footprints.geometries,frame=survey.frame)
    if survey.landmark_squares:trails=geo.union_all([trails,*survey.landmark_squares])
    walk = geo.union_all([walk,*survey.entrance_paths,*survey.corner_plazas,*survey.landmark_squares,survey.terminal_walks])
    bays = garage_bays(survey,road,walk,volumes)
    if len(bays)!=sum(len(b.get('garages',[])) for b in plan.get('buildings',[])):
        raise ValueError('Garage requires a clear curb approach and 11.5 m of interior depth')
    if plan.get('urbanDesign',{}).get('garages'):
        bays = authored_service_lanes(survey,volumes,road,walk,geo.union_all([g for g,_ in lines]),city,plan['seed'])
    # Rail supports and garage floors share the renderer's fixed zero datum.
    track,half,_ = metro
    level = geo.union_all([track.buffer(half+5),*[b.footprint(.25,front=-10) for b in bays]])
    z,x = np.nonzero(city.field)
    if geo.intersects_xy(level.buffer(5),x*5+city.low[0],z*5+city.low[1]).any():
        raise ValueError('Keep metro and garage approaches on the zero-height terrace')
    survey.private_driveways=home_driveways(survey,road,walk,bays,plan['seed'])
    from city.industrial_yards import prepare as prepare_industrial_yards, attach_surfaces as attach_industrial_surfaces
    industrial_yards=prepare_industrial_yards(plan,survey,road,walk,bays,city,trees)
    if plan.get('urbanDesign',{}).get('industrialWorkVisits'):
        survey.industrial_work_gates=tuple(industrial_yards)
    ramps = driveway_ramps(road,walk,survey)
    road,walk = round_corners(road,walk,ramps)
    trails = trails.difference(road)
    sections = StreetSections(lines,road)
    slabs = path_sidewalks(survey,road,trails,bays)
    # Distinct photo concrete apron across the sidewalk and the sill. The
    # same ramp profile remains the height authority for render and collision.
    driveway_slabs = geo.union_all([*[b.approach(road).intersection(walk) for b in bays],
                                      *[p.intersection(walk) for p in survey.private_driveways]])
    pads = furnish_paths(survey,road,walk.union(slabs),trails,trees,bays)
    survey.park_plazas = geo.Polygon()
    if plan.get('urbanDesign',{}).get('parks'):
        survey.park_plazas = park_plazas(survey,[box(bounds,frame=survey.frame) for bounds in plan.get('parks',[])],
                                        road,walk.union(slabs),trees,bays)
        pads = pads.union(survey.park_plazas)
        trees = [p for p in trees if not survey.park_plazas.covers(geo.Point(p))]
    slabs = slabs.union(pads).difference(walk)
    sidewalks = walk.difference(trails.union(driveway_slabs))
    slabs = slabs.union(driveway_slabs)
    walk = walk.union(slabs).difference(deep)
    sidewalks=sidewalks.difference(deep);slabs=slabs.difference(deep);trails=trails.difference(deep)
    authored_trees=set(map(tuple,trees))
    grass = plant_lawns(survey,road,walk,trees,bays,plan['seed'])
    grid_trees=[p for p in trees if tuple(p) not in authored_trees]
    industrial_slabs=attach_industrial_surfaces(survey,road,walk,grass,industrial_yards)
    patches = [(road,ROAD),(sidewalks,WALK),(trails,WALK_PAVERS),(slabs,WALK_SLAB)]
    if not industrial_slabs.is_empty:patches.append((industrial_slabs,WALK_SLAB))
    patches.extend((p.difference(walk),GROUND_CONCRETE) for p in survey.private_driveways)
    from city.waterfront import populate
    survey.waterfront_props,survey.waterfront_stats=populate(plan,survey,road,walk,bays,trees)
    survey.decorations,survey.decoration_stats=[],{}
    if plan.get('urbanDesign',{}).get('decorations'):
        from city.decorations import populate as populate_decorations
        survey.decorations,survey.decoration_stats=populate_decorations(plan,survey,road,walk,bays,trees,grass,fixtures=survey.waterfront_props,elevation=city.elevation)
    # Authored surfaces remain independent from road and sidewalk priorities.
    if plan.get('surfaces'):
        from city.terrain.mesh import SAND,WATER
        from city.terrain.finishes import LOT_ASPHALT
        kinds={'sand':SAND,'water':WATER,'yard':LOT_ASPHALT}
        for p,k in survey.cover:
            if k in kinds:
                patches.append((p.difference(road.union(walk)),kinds[k]))
    if not survey.transport.render_cut.is_empty:
        from city.transport import VOID
        patches.append((survey.transport.render_cut,VOID))
    reserve=survey.transport.ground_reserve
    if not reserve.is_empty:
        # Furnish_paths may add trees after the initial frontage pass.
        trees[:]=[p for p in trees if not reserve.dwithin(geo.Point(p),1.6)]
        survey.controls[:]=[(key,p,t) for key,p,t in survey.controls if not reserve.dwithin(p,.45)]
        survey.uses[:]=[(p,t) for p,t in survey.uses if not reserve.dwithin(p,.6) or t.get('amenity') not in ('bench','waste_basket')]
        from city.decorations import prop_outline
        survey.decorations[:]=[r for r in survey.decorations if not reserve.intersects(prop_outline(r))]
        survey.waterfront_props[:]=[r for r in survey.waterfront_props if not reserve.intersects(prop_outline(r))]

    from city.industrial_yards import furnish as furnish_industrial_yards
    cargo,workyard_decor,markings,survey.industrial_yard_stats=furnish_industrial_yards(plan,survey,road,walk,bays,trees,grass,city,industrial_yards)
    survey.waterfront_props.extend(cargo);survey.decorations.extend(workyard_decor);patches.extend(markings)
    if industrial_yards and plan.get('urbanDesign',{}).get('industrialGroundFinishes'):
        from city.yard_finishes import ground_policy
        patches,survey.industrial_ground_marks,finishes,_=ground_policy(
            plan,industrial_yards,cargo,workyard_decor,markings,patches,road,walk,city,
            fixtures=[*survey.waterfront_props,*survey.decorations])
        for key,finish in finishes.items():survey.industrial_yard_stats[key]['groundFinish']=finish

    if any(plan.get('urbanDesign',{}).get(k) for k in ('parks','privateGardens')):
        from city.landscape import populate as landscape
        survey.tree_traits,survey.landscape_props,wear,survey.landscape_stats=landscape(
            plan,survey,road,walk,bays,trees,grass,[*survey.waterfront_props,*survey.decorations],metro,city.elevation,grid_trees)
        if not wear.is_empty:survey.cover.append((wear,'worn'))
    return DistrictGeometry(survey,city,lines,road,walk,volumes,trees,patches,ramps,bays,parking,metro,sections,grass)


def cook(path,output):
    game = path.parent.parent
    title = json.loads((game/'game.json').read_text())['title']
    fleet = json.loads((game/'data/vehicles/lineup/fleet.json').read_text())
    plan = json.loads(path.read_text())
    bus_models=json.loads((game/'data/vehicles/lineup/buses.json').read_text()) if plan.get('busServices') else ()
    if plan['version']!=2:
        raise ValueError('Unsupported district version')
    output.mkdir(parents=True,exist_ok=True)
    g = geometry(plan)
    obstacles,pedestrians=play(output,g.survey,g.lines,g.sections,g.road,g.walk,g.volumes,g.trees,g.patches,g.ramps,g.bays,g.parking,g.metro,
         path.stem,g.city,f"{plan['name']} · {title}",fleet,anchors=plan.get('missionAnchors'),plan=plan,bus_models=bus_models)
    # Add only the newly fitted overhead structures after street activity
    # has been cooked. The roof and its four actual columns are real
    # collision volumes, but no original road, building or prop is moved.
    g.survey.carport_catalog={c.roof.wkb:c for c in getattr(g.survey,'carports',[])}
    g.volumes.extend(c.volume for c in g.survey.carport_catalog.values())
    from city.buildings.landmarks import design
    parts,styles,records=design(plan,g.survey,g.city,g.volumes,g.walk,g.road,g.bays)
    g.survey.landmark_parts=parts;g.survey.landmark_base_styles=styles
    g.volumes.extend(part.volume for part in parts.values())
    if records:
        layout_path=output/'layout.json'
        layout=json.loads(layout_path.read_text());layout['landmarks']=records
        layout_path.write_text(json.dumps(layout,separators=(',',':'))+'\n')
    g.patches.extend((bay.footprint(.18),WALK) for bay in g.bays)
    compiler = building_compiler(g)
    compiler.compile(output,g.volumes)
    g.patches.append((g.grass,LAWN))
    wear=g.sections.wear(districts=plan.get('autoDistricts'))
    if plan.get('urbanDesign',{}).get('roadHardware'):
        from city.streets.hardware import road_hardware_exclusions, place_hardware
        forbidden=road_hardware_exclusions(g.patches,g.sections.crossing_index.geometries,g.ramps,g.bays,
                                            g.survey.private_driveways,g.survey.transport,g.road)
        fittings=place_hardware(wear,g.sections,g.road,g.walk,g.city.elevation,forbidden,plan['seed'])
        print('Road fittings:',len(fittings),flush=True)
    from city.yard_finishes import append_marks
    append_marks(wear,getattr(g.survey,'industrial_ground_marks',()))

    write_terrain(output,g.city,g.volumes,g.patches,ArcadePavement(compiler.arcades),g.ramps,wear,
                  ground=GROUND_CONCRETE)
    if plan.get('yardDelivery'):
        from city.traffic.delivery import bake_delivery
        bake_delivery(output,plan,fleet,obstacles,pedestrians)
    if plan.get('urbanDesign',{}).get('livingPeople'):
        from city.public_seating import fit as fit_public_seating
        fit_public_seating(output,fleet,g.city.elevation)
        from city.traffic.approach_rooms import fit_final as fit_approach_rooms
        fit_approach_rooms(output,fleet,obstacles,g.city.elevation)


def building_compiler(g,cls=DistrictBuildings):
    layers = dict(poi=[],landuse=g.survey.landuse,water=[p for p,k in g.survey.cover if k=='water'])
    return cls(g.city,layers,[(line,t['highway']) for line,t in g.lines],g.survey,g.patches,bays=g.bays)
