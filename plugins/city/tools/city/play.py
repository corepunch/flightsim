"""Build street activity and rail from the district plan."""
from dataclasses import dataclass
import json
import math

import numpy as np
import shapely as geo

from city.output import chart, world_props, write_props, PIERS
from city.waterfront import prop_outline, HALF
from city.decorations import prop_outline as decoration_outline, catalog as decoration_catalog
from city.streets.fixtures import inventory
from city.streets.driveways import service_lanes
from city.streets.markings import zebra
from city.streets.network import axis, right, write_traffic
from city.survey import Survey
from city.terrain.mesh import STRIPE
from city.traffic.parking import occupied_parking, parking
from city.traffic.population import patrol_slots, parking_slots, parking_required
from city.traffic.destinations import bake as bake_destinations
from city.traffic.density import Activity
from city.traffic.rail import elevated_line
from city.traffic.routes import Lane, continuous, directions, through_flows, walks
from city.traffic.pedestrians import pedestrian_network, pack_network
from city.traffic.signals import signals
from city.traffic.navigation import build as navigation_graph


@dataclass
class Streets:
    survey: Survey
    streets: list
    road: geo.Geometry
    walk: geo.Geometry
    crossings: list
    parking: list


def start_car(spaces,road,protected,focus):
    """Pick a real stall with space for the player behind the car."""
    clear = geo.STRtree(protected+[row[3] for row in spaces])
    for i in sorted(range(len(spaces)),key=lambda i:spaces[i][3].distance(focus)):
        (x,z,yaw),_,_,body = spaces[i]
        u = np.array([math.sin(yaw),-math.cos(yaw)])
        half = max((geo.get_coordinates(body)-[x,z])@u)
        spawn = np.array([x,z])-u*(half+1.2)
        access = geo.Point(spawn).buffer(.6)
        if road.covers(access) and not clear.query(access,predicate='intersects').size:
            return dict(position=spawn.tolist(),yaw=yaw),i
    raise ValueError('Provide a street with clear curb parking for the starting car')


def play(output,survey,streets,sections,road,walk,buildings,trees,patches,ramps,bays,parking_zones,metro,
         district,city,credit,fleet,*,anchors=None,plan=None,bus_models=()):
    anchors = anchors or {}
    solids = [g for g,h,b in buildings if b<2]
    rail,feet,junction = elevated_line(output,metro,road,walk,solids,bays,frame=survey.frame)
    crossings = []
    for _,g,t in survey.ways:
        if t.get('footway')=='crossing':
            cut = g.buffer(1.45,cap_style='flat').intersection(road)
            if not cut.is_empty:
                crossings.append((cut,t))
                patches.extend((p,STRIPE) for p in zebra(cut,axis(g,g.length/2)))
    square = Streets(survey,streets,road,walk,crossings,parking_zones)
    edges,rules,street_names = [],[],{}
    patches.extend(sections.patches(road,crossings))
    for way in sections.driving:
        width,shift = way.width,way.pavement_center
        line,t = way.line,way.tags
        name = t.get('name','')
        index = street_names.setdefault(name,len(street_names))
        for d in np.arange(0,line.length,7):
            u = axis(line,d)
            p = np.array(line.interpolate(d).coords[0])+right(u)*shift
            rules.append((*p,*u,width/2,way.direction,way.speed,way.lanes,0,index))
        if line.length<.05:
            continue
        lane_width = float(np.clip(width/way.lanes,2.5,3.8))*way.lanes
        for sign,offset in directions(way.direction,way.lanes,lane_width):
            edges.append(Lane(line if sign>0 else geo.reverse(line),name,offset+sign*shift,
                              min(10,way.speed/3.6) if way.speed else 9,0,way.direction==0 and offset>0))
    activity=Activity(survey,streets) if plan and plan.get('urbanDesign',{}).get('livingTraffic') and survey.size_m>1000 else None
    transport=getattr(survey,'transport',None)
    graded=bool(transport and transport.ways)
    drive_road=road
    if graded:
        from city.traffic.transport import completed,ground_surface,seed as seed_transport
        drive_road=ground_surface(transport,road)
        square.road=drive_road
    flows = through_flows(edges,continuous(drive_road).difference(geo.union_all(solids+feet)),
                         geo.Polygon(),default_spacing=54,frame=survey.frame,activity=activity)
    if not flows:
        raise ValueError('No verified through routes')
    elevated=[];outer=[];transport_slots=0
    if graded:
        elevated=completed(transport,edges,road,solids+feet,survey.frame,fleet,roads=sections.driving)
        transport_slots=seed_transport(elevated)
        # Ground and deck road samples share real posted limits, but remain
        # distinguishable by absolute elevation in the compact TRF3 file.
        from city.traffic.regulations import layered_rules
        rules=[(*r,float(city.elevation(r[:2]))) for r in rules
               if not transport.deep_cut.covers(geo.Point(r[:2]))]
        rules.extend(layered_rules(transport,street_names))
    if activity:
        from city.traffic.outer import supplement
        outer=supplement(flows,sections,drive_road,solids+feet,city,fleet,activity)
    if elevated or outer:
        from city.traffic.density import THROUGH_CAP
        outer_slots=sum(len(f['spawns']) for f in outer)
        # Preserve base route IDs, then graded route IDs, then new physical
        # outer lanes. All share the original global through seed ceiling.
        (activity or Activity(survey,streets)).seed(flows,THROUGH_CAP-transport_slots-outer_slots)
        flows.extend(elevated);flows.extend(outer)
    obstacles = solids+feet
    garage_clearances = [bay.footprint(.25,front=-10) for bay in bays]
    supports = geo.STRtree(feet+garage_clearances+getattr(survey,'entrance_paths',[])+
                           [p.buffer(1.5) for p in survey.doors.geometries])
    from city.landscape import tree_trait,trunk,foliage_outline,TRUNK
    traits=getattr(survey,'tree_traits',{})
    trees = [p for p in trees if not supports.query(geo.Point(p),predicate="dwithin",
             distance=max(.75,TRUNK*tree_trait(traits,p)[1]+.40) if tuple(p) in traits else .75).size]
    # The unchanged authored street/ground trees retain their old cooked
    # obstacle widths exactly; changed landscape models use scaled trunks.
    obstacles.extend(trunk(p,tree_trait(traits,p)[1]) if tuple(p) in traits else geo.Point(p).buffer(.35) for p in trees)
    landscape=getattr(survey,'landscape_props',[])
    for item in landscape:
        if (item['kind'] not in ('palm','bush') or not np.isfinite([*item['point'],item['yaw'],item['scale']]).all()
            or not .5<=item['scale']<=4 or not (1<=item['variant']<=3 if item['kind']=='palm' else 0<=item['variant']<3)):
            raise ValueError(f'Invalid landscape fixture: {item}')
        hull=foliage_outline(item)
        if supports.query(hull,predicate='intersects').size or road.intersects(hull) or walk.intersects(hull):
            raise ValueError(f'Landscape fixture conflicts with accepted access/rail: {item}')
        obstacles.append(hull)
    waterfront = getattr(survey,'waterfront_props',[])
    for item in waterfront:
        kind = item.get('kind')
        point = item.get('point',[])
        scale = item.get('scale',1)
        if (kind not in HALF and kind not in PIERS or len(point)!=2 or
                not np.isfinite([*point,item.get('yaw',float('nan')),scale]).all() or
                not .5<=scale<=4 or ('deckLevel' in item and not np.isfinite(item['deckLevel'])) or
                kind in PIERS and (scale!=1 or 'deckLevel' not in item) or
                kind in ('container','gantry') and (scale!=1 or not 0<=item.get('variant',0)<(8 if kind=='container' else 1))):
            raise ValueError(f'Invalid waterfront fixture: {item}')
        if kind in PIERS:
            w,d = (1.6,11) if kind=='launchPier' else (2,14.5)
            hull = geo.Polygon([(point[0]+x*math.cos(item['yaw'])+z*math.sin(item['yaw']),
                                 point[1]-x*math.sin(item['yaw'])+z*math.cos(item['yaw']))
                                for x,z in ((-w,-d),(w,-d),(w,d),(-w,d))])
        else:
            hull = prop_outline(item)
            # Piers are decks, not full-width obstacles; furniture is solid.
            obstacles.append(hull)
        if not survey.frame.covers(hull):
            raise ValueError(f'Waterfront fixture exceeds city frame: {item}')
    fixtures = list(inventory(square,obstacles,trees=trees,bays=bays))
    obstacles.extend(geo.Point(item['point']).buffer(item['size'][0]/2 if item['kind']=='shelter'
                                                     else .94 if item['kind']=='bench' else .3)
                     for item in fixtures)
    fixtures.extend(waterfront)
    fixtures.extend(landscape)
    decorations=getattr(survey,'decorations',[])
    if decorations:
        models=decoration_catalog(); rail_feet=geo.STRtree(feet)
        for item in decorations:
            hull=decoration_outline(item,models)
            # Geometric placement already protects mapped inventory. Rail
            # footings are only known at play time; do not obstruct them.
            if rail_feet.query(hull,predicate='dwithin',distance=.12).size:
                print('Decor omitted for elevated rail support:',item['model'],item['point'])
                continue
            obstacles.append(hull)
            fixtures.append(item)

    services=[];bus_reservations=[]
    if plan and plan.get('busServices'):
        from city.traffic.buses import bake as bake_buses
        services,stop_poles,bus_reservations=bake_buses(plan['busServices'],sections,drive_road,walk,
            obstacles+garage_clearances,fixtures,city,bus_models,anchors)
        fixtures.extend(stop_poles)
        obstacles.extend(geo.Point(item['point']).buffer(.18) for item in stop_poles)

    if graded:
        from city.traffic.transport import ground_runs
        protected=[line.buffer(1.3) for f in flows for line in ground_runs(f,city.elevation)]
    else: protected=[geo.LineString(f['points']).buffer(1.3) for f in flows]
    protected.extend(b.footprint(.25,front=-10) for b in bays)
    protected.extend(line.buffer(half) for line,half in service_lanes(survey))
    protected.extend(bus_reservations)
    spaces = parking(square,obstacles+protected,fleet)
    start,index = start_car(spaces,drive_road,obstacles+protected,junction)
    parked = occupied_parking(spaces,index,required=parking_required(spaces,anchors.get('parked',{})))
    parked = parking_slots(parked,anchors.get('parked',{}))
    body = parked[0][3]
    obstacles.extend(row[3] for row in parked[1:])
    patrols = patrol_slots(walks(square,obstacles+[body],anchors=anchors.get('walks',{})),anchors.get('walks',{}))
    living=bake_destinations(edges,spaces,parked,drive_road,obstacles+garage_clearances,survey.frame,survey,plan or {}) if plan else None
    if plan and plan.get('urbanDesign',{}).get('livingTraffic') and not living:
        raise ValueError('No connected, physically verified local destination network')
    controls = signals(square,flows+(living['journeys'] if living else [])+services,patrols,obstacles+[body]+garage_clearances,
                       elevation=city.elevation if graded else None)
    # Fit only explicitly authored unsafe turns after parking, fixture and
    # local-journey selection. This preserves existing actor IDs and all
    # unrelated rows; existing physical signal heads/stages are preserved, only this
    # lane's downstream stations are recomputed.
    turn_fits=(plan or {}).get('urbanDesign',{}).get('throughTurnFits',())
    if turn_fits:
        from city.traffic.turn_fits import fit_through_turns
        fit_through_turns(flows,turn_fits,continuous(drive_road),obstacles+[body]+garage_clearances,fleet,controls)
    left_yields=(plan or {}).get('urbanDesign',{}).get('unprotectedLeftTurns',())
    if left_yields:
        from city.traffic.left_yields import fit_left_yields
        fit_left_yields(flows,left_yields,fleet,controls)
    people = None
    yard_work_visits = {}
    industrial_service_visits = {}
    if plan and plan.get('urbanDesign',{}).get('livingPeople'):
        stations = json.loads((output/'elevated-rail.json').read_text()).get('stations',[])
        transit_entries = [stair['low'] for station in stations for stair in station['stairs']]
        reserved_walks=sorted(map(int,anchors.get('walks',{})))
        people = pedestrian_network(square,patrols,obstacles+[body],controls,transit_entries,reserved_walks)
        # The complete graph includes legal sidewalk joins not present in the
        # input patrols. Locate physical WALK posts only once that graph exists.
        from city.traffic.walk_supports import fit_walk_supports
        fit_walk_supports(square,patrols,obstacles+[body]+garage_clearances,controls,people)
        people['reservedWalks'] = reserved_walks
        yard_work_visits = people.pop('industrialWorkVisits',{})
        industrial_service_visits = people.pop('industrialServiceVisits',{})
    from city.carports import fit as fit_carports
    survey.carports,survey.carport_stats=fit_carports(plan or {},survey,road,walk,city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[]),obstacles+[body]+garage_clearances,
        spaces,people,patrols,fleet)
    # Fit dry-sand scenes after original activity and carport geometry.
    from city.shore_scenes import furnish as furnish_shore
    shore,shore_surfaces,shore_stats=furnish_shore(plan or {},survey,road,walk,city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[]),
        obstacles+[body]+garage_clearances,people,patrols,controls)
    patches.extend(shore_surfaces)
    from city.court_greens import furnish as furnish_court_greens
    court_props,court_surfaces,court_walk,court_stats=furnish_court_greens(plan or {},survey,road,walk,city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[]),
        obstacles+[body]+garage_clearances+[c.roof for c in survey.carports],people,patrols,controls)
    patches.extend(court_surfaces)
    # Private edge hedges are late, append-only fixtures. Both already
    # fitted scenic surfaces and every actual original route stay unchanged.
    from city.private_hedges import furnish as furnish_private_hedges
    hedges,hedge_rows,hedge_stats=furnish_private_hedges(plan or {},survey,road,walk.union(court_walk),city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[])+shore+court_props,
        obstacles+[body]+garage_clearances+protected+[c.roof for c in survey.carports],spaces,people,patrols)
    from city.public_path_greens import furnish as furnish_public_path_greens
    walk_greens,walk_green_stats=furnish_public_path_greens(plan or {},survey,road,walk.union(court_walk),city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[])+shore+court_props+hedges,
        obstacles+[body]+garage_clearances+protected+[c.roof for c in survey.carports],people,patrols,controls)
    from city.public_squares import furnish as furnish_public_squares
    civic,civic_patches,civic_walk,civic_stats=furnish_public_squares(plan or {},survey,road,walk.union(court_walk),city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[])+shore+court_props+hedges+walk_greens,
        obstacles+[body]+garage_clearances+protected+[c.roof for c in survey.carports],people,patrols,controls)
    patches.extend(civic_patches)
    service_solids=[]
    if people or (plan or {}).get("yardDelivery"):
        records=decoration_catalog()
        service_solids=obstacles+[body]+garage_clearances+[c.roof for c in survey.carports]
        service_solids.extend(geo.Point(h['point']).buffer(.22) for c in controls for h in c['heads'])
        for item in [*shore,*court_props,*hedges,*walk_greens,*civic,*getattr(getattr(survey,'transport',None),'lamps',[])]:
            kind=item['kind']
            if 'deckLevel' in item and abs(item['deckLevel']-city.elevation(item['point']))>3.5:continue
            if kind in ('palm','bush'):shape=foliage_outline(item)
            elif kind=='tree':shape=trunk(item['point'],item.get('scale',1))
            else:shape=decoration_outline(item,records)
            service_solids.append(shape)
    # Retain original surveyed walk/node IDs, then reconcile actual ground
    # footing with the transport compiler's existing physical terrain holes.
    # This is not a projected-deck exclusion: clear elevated underpasses remain.
    pedestrian_walk,pedestrian_road=walk,road
    if graded and not transport.render_cut.is_empty:
        from city.traffic.layered_footing import repair,RADIUS
        from city.traffic.resident_colors import _seeds
        before_ids,before_xy,_=_seeds(pack_network(people),survey.low) if people else ([],[],None)
        before={int(i):tuple(map(float,p)) for i,p in zip(before_ids,before_xy)}
        reserved_walks=sorted(map(int,anchors.get('walks',{})))
        protected_nodes={int(row[key]) for group in (yard_work_visits,industrial_service_visits)
                         for row in group.values() for key in ('node','joinedNode') if key in row}
        people,patrols,footing=repair(people,patrols,controls,reserved_walks,transport.render_cut,
            geo.union_all([walk,court_walk,civic_walk]),road,service_solids,protected_nodes,
            transport=transport,flows=flows+(living['journeys'] if living else [])+services)
        if footing.get('layeredCrossings'):
            # Existing native wayfinding paint already validates every
            # triangle against its actual rendered deck surface.
            authored=survey.transport_wayfinding or dict(boards=[],markings=[])
            crossings=[]
            for row in footing['layeredCrossings']:
                row['markingIndex']=len(authored['markings'])
                authored['markings'].append(dict(vertices=row.pop('vertices')))
                # The actual deck-edge lowered kerbs share the ordinary
                # terrain/render/fixture ramp profile, before terrain cook.
                for slope in row['curbRamps']:
                    ramp=tuple(slope)
                    if ramp not in ramps:ramps.append(ramp)
                crossings.append(dict(row))
            authored['crossings']=crossings
            survey.transport_wayfinding=authored
        # Use the same physical surface for all subsequent lane/queue fits.
        pedestrian_walk=walk.difference(transport.render_cut)
        pedestrian_road=road.union(transport.render_cut)
        after_ids,after_xy,_=_seeds(pack_network(people),survey.low) if people else ([],[],None)
        after={int(i):tuple(map(float,p)) for i,p in zip(after_ids,after_xy)}
        lost=sorted(set(before)-set(after));added=sorted(set(after)-set(before))
        if any(before[i]!=after[i] for i in set(before)&set(after)):
            raise ValueError('Layered footing moved an unaffected existing resident address')
        if any(geo.Point(before[i]).distance(transport.render_cut)>RADIUS+.011 for i in lost):
            raise ValueError('Layered footing retired a formerly safe resident origin')
        footing.update(logicalResidentsBefore=len(before),logicalResidentsAfter=len(after),
                       retiredInvalidResidentOrigins=[(i,before[i]) for i in lost],
                       newSafeResidentOrigins=[(i,after[i]) for i in added])
        print('Layered ground footing',json.dumps(footing,separators=(',',':')),flush=True)
    # Add the public shore destination only after the actual layered
    # footing graph has been reconciled; its appended visitor-only leaves
    # are not old residential origins or a substitute transport shortcut.
    terminal_existing_walk=geo.union_all([pedestrian_walk,court_walk,civic_walk])
    if graded:terminal_existing_walk=terminal_existing_walk.difference(transport.render_cut)
    from city.shore_terminals import furnish as furnish_terminals
    terminals,terminal_patches,terminal_walk,terminal_solids,terminal_stats=furnish_terminals(
        plan or {},survey,pedestrian_road,terminal_existing_walk,city,trees,
        fixtures+getattr(getattr(survey,'transport',None),'lamps',[])+shore+court_props+hedges+walk_greens+civic,
        obstacles+[body]+garage_clearances+protected+[c.roof for c in survey.carports],people,patrols,controls,spaces)
    patches.extend(terminal_patches)
    service_solids.extend(terminal_solids)
    unpacked_people=people
    if people:
        from city.traffic.bus_queue_pads import fit_queue_pads
        from city.traffic.compact_walks import certify
        people['compactWalks']=certify(people,pedestrian_walk,pedestrian_road,service_solids)
        if terminal_stats:
            # Preserve every existing passing mask on the existing physical
            # pavement; only appended visitor links use the real new pad.
            first=people['visitOnly']['oldEdges'];tail=dict(people);tail['edges']=people['edges'][first:]
            people['compactWalks'][first:]=certify(tail,terminal_existing_walk.union(terminal_walk),pedestrian_road,service_solids)
        pads=fit_queue_pads(people,services,pedestrian_walk,pedestrian_road,service_solids,city.low)
        people = pack_network(people)
        if pads:people['busQueuePads']=pads
        if plan and 'residentClothColors' in plan:
            from city.traffic.resident_colors import compile_colors
            people['clothColors']=compile_colors(people,survey.low,plan['residentClothColors'])
        if services:print('Additional physically separate waiting places:',len(pads),flush=True)
    props = list(world_props(walk,trees,fixtures+getattr(getattr(survey,'transport',None),'lamps',[]),tree_traits=traits))
    write_props(output,props,controls,walk,ramps,city,cable_context=dict(
        records=decoration_catalog(),road=road,buildings=buildings,rail=rail+feet) if decorations else None,
        transport=getattr(survey,'transport',None),extras=list(world_props(walk,[],shore))+list(world_props(walk.union(court_walk),[],court_props))+list(world_props(walk,[],hedges))+list(world_props(walk,[],walk_greens))+list(world_props(civic_walk,[],civic))+list(world_props(terminal_walk,[],terminals)))
    write_traffic(output,rules,street_names,graded=graded)

    def save(name,data):
        (output/name).write_text(json.dumps(data,ensure_ascii=False)+'\n')

    routes=dict(walks=patrols,flows=flows,signals=controls)
    if plan: routes['navigation']=navigation_graph(sections,transport,city,plan,survey.frame)
    if people: routes['pedestrians']=people
    if living: routes['vehicleTrips']=living
    if (plan or {}).get('urbanDesign',{}).get('serviceResponseBays'):
        from city.traffic.service_bays import fit as fit_service_bays
        model=next((m for m in fleet if m['id']=='regent'),None)
        if not model: raise ValueError('Service bays require the original Regent body and axle data')
        rows=fit_service_bays(flows,[r[0] for r in spaces],{tuple(r[0][:2]) for r in parked},
            continuous(drive_road),obstacles+[body]+garage_clearances+[c.roof for c in survey.carports],controls,
            [p for s in services for p in s['stops']],[s['point'] for s in (living or {}).get('destinations',[])],
            model,[p for p,t in parking_zones])
        if not rows: raise ValueError('No verified existing service curb bays')
        routes['serviceBays']=rows
        print('Actual civic service pullouts:',len(rows),'on',len({r['flow'] for r in rows}),'unchanged through flows',flush=True)
    if services: routes['busServices']=services
    # Optional privately owned cars occupy only independently certified
    # already-authored residential aprons. All public routes and reservations
    # above were completed against their original, unchanged geometry.
    from city.traffic.home_parking import fit as fit_home_parking
    private,private_stats,private_witness=fit_home_parking(plan or {},survey,drive_road,walk,city,
        service_solids,unpacked_people,patrols,fleet)
    save('routes.json',routes)
    activity=dict(parked=[row[0] for row in parked],parkedModels=[row[1] for row in parked])
    from city.traffic.curb_balance import fit as balance_curb_parking
    additional,curb_stats,curb_witness=balance_curb_parking(plan or {},survey,square,spaces,parked,
        service_solids,unpacked_people,patrols,routes,private)
    extra=sorted(private+additional,key=lambda q:q['address'])
    if extra:activity['fittedParking']=extra
    # Existing painted, unsignalized ordinary ground crossings. Fit their
    # actual occupied stop planes only after every possible parked body,
    # physical footing, public path and directed vehicle route is complete.
    # This authors no new crossing, visual paint, signal or activity.
    if unpacked_people and (plan or {}).get('urbanDesign',{}).get('physicalGroundZebraStops'):
        from city.traffic.ground_crossings import fit as fit_ground_crossings
        from city.streets.network import rectangle
        models={m['id']:m for m in [*fleet,*bus_models]}
        fitted_bodies=[]
        for row in extra:
            x,z,yaw=row['pose'];f=np.array([math.sin(yaw),-math.cos(yaw)])
            fitted_bodies.append(rectangle(np.array([x,z]),f,np.asarray(models[row['model']]['halfSize'])))
        hidden=transport.render_cut if graded else geo.Polygon()
        verified_walk=geo.union_all([pedestrian_walk,court_walk,civic_walk]).difference(hidden)
        ground_crossings,ground_stats=fit_ground_crossings(square.crossings,unpacked_people,patrols,controls,
            flows+(living['journeys'] if living else [])+services,verified_walk,drive_road,hidden,
            service_solids+fitted_bodies,city,[*fleet,*bus_models])
        if ground_crossings:
            authored=getattr(survey,'transport_wayfinding',None) or dict(boards=[],markings=[])
            authored['groundCrossings']=ground_crossings
            survey.transport_wayfinding=authored
        print('Certified existing ordinary ground zebra approaches',json.dumps(ground_stats,sort_keys=True),flush=True)

    if private_stats:print('Residential parking:',private_stats,flush=True)
    if curb_stats:print('Balanced public parking:',curb_stats,flush=True)
    save('activity.json',activity)
    layout=dict(city=district,player=start,garages=[b.layout() for b in bays],credit=credit)
    wayfinding=getattr(survey,'transport_wayfinding',None)
    if wayfinding:layout['transportWayfinding']=wayfinding
    stats=getattr(survey,'landscape_stats',None)
    if stats:
        layout['landscape']={k:v for k,v in stats.items() if k not in ('parks','rejected')}
        layout['landscape']['parks']=[{**{k:v for k,v in row.items() if k not in ('groves','beds')},
                                      'groves':len(row['groves']),'beds':len(row['beds'])} for row in stats['parks']]
    yards=getattr(survey,'industrial_yard_stats',None)
    if yards:
        layout['industrialYards']=yards
        for key,visit in yard_work_visits.items():yards[key]['workVisit']=visit
    if survey.carport_stats:
        layout['carports']=[c.layout() for c in survey.carports]
        layout['carportFit']=survey.carport_stats
        print('Residential carports:',survey.carport_stats,flush=True)
    if private_stats:
        layout['homeParkingFit']=private_stats
    if curb_stats:layout['curbParkingFit']=curb_stats
    if private_witness or curb_witness:layout['fittedParking']=sorted(private_witness+curb_witness,key=lambda q:q['address'])
    if shore_stats:
        layout['headlandScenes']=shore_stats
        print('Shore scenes:',shore_stats,flush=True)
    if court_stats:
        layout['courtGreens']=court_stats
        print('Court greens:',[(q['street'],q['models']) for q in court_stats],flush=True)
    if hedge_stats:
        layout['privateHedges']=hedge_rows
        layout['privateHedgeFit']=hedge_stats
        print('Private-edge hedges:',hedge_stats,flush=True)
    from city.horizon import industrial_horizon,woodland_horizon
    horizon=industrial_horizon(plan or {},survey.frame)
    if horizon: layout['industrialHorizon']=horizon
    woodland=woodland_horizon(plan or {},survey.frame,survey.cover)
    if woodland: layout['woodlandHorizon']=woodland
    service_offices=getattr(survey,'industrial_service_stats',None)
    if service_offices:
        layout['industrialServices']=service_offices
        for key,visit in industrial_service_visits.items():service_offices[key]['workVisit']=visit
    if civic_stats:layout['publicSquares']=civic_stats
    if walk_green_stats:layout['publicPathGreens']=walk_green_stats
    if terminal_stats:
        layout['terminalWaiting']=terminal_stats
        print('Actual shaded waterfront visitor paths:',[(q['name'],len(q['links']),len(q['visits'])) for q in terminal_stats],flush=True)
    save('layout.json',layout)
    chart(output,[road],[walk.union(civic_walk).union(terminal_walk)],survey.cover,buildings+[c.volume for c in survey.carports],rail,[g for g,k in survey.cover if k=='grass'],frame=survey.frame,transport=getattr(survey,'transport',None))
    print('Start',start,'flows',len(flows),'rail tracks',len(rail),
          'signal junctions',len(controls),flush=True)
    if not (plan or {}).get('yardDelivery'):
        return [],None
    # Late streetscape fittings must constrain a delivery too. These are
    # current footprints, not route buffers: the public lane stays usable.
    return service_solids,unpacked_people
