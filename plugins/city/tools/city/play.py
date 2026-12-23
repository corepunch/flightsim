"""Build street activity and rail from the district plan."""
from dataclasses import dataclass
import json
import math

import numpy as np
import shapely as geo

from city.output import chart, world_props, write_props
from city.streets.fixtures import inventory
from city.streets.driveways import service_lanes
from city.streets.markings import zebra
from city.streets.network import axis, right, write_traffic
from city.survey import Survey
from city.terrain.mesh import STRIPE
from city.traffic.parking import occupied_parking, parking
from city.traffic.population import patrol_slots, parking_slots, parking_required
from city.traffic.rail import elevated_line
from city.traffic.routes import Lane, continuous, directions, through_flows, walks
from city.traffic.signals import signals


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
         district,city,credit,fleet,*,anchors=None):
    anchors = anchors or {}
    solids = [g for g,h,b in buildings if b<2]
    rail,feet,junction = elevated_line(output,metro,road,walk,solids,bays)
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
    flows = through_flows(edges,continuous(road).difference(geo.union_all(solids+feet)),
                         geo.Polygon(),default_spacing=54)
    if not flows:
        raise ValueError('No verified through routes')
    obstacles = solids+feet
    garage_clearances = [bay.footprint(.25,front=-10) for bay in bays]
    supports = geo.STRtree(feet+garage_clearances+getattr(survey,'entrance_paths',[])+
                           [p.buffer(1.5) for p in survey.doors.geometries])
    trees = [p for p in trees if not supports.query(geo.Point(p),predicate="dwithin",distance=.75).size]
    obstacles.extend(geo.Point(p).buffer(.35) for p in trees)
    fixtures = list(inventory(square,obstacles,trees=trees,bays=bays))
    obstacles.extend(geo.Point(item['point']).buffer(item['size'][0]/2 if item['kind']=='shelter'
                                                     else .94 if item['kind']=='bench' else .3)
                     for item in fixtures)
    protected = [geo.LineString(f['points']).buffer(1.3) for f in flows]
    protected.extend(b.footprint(.25,front=-10) for b in bays)
    protected.extend(line.buffer(half) for line,half in service_lanes(survey))
    spaces = parking(square,obstacles+protected,fleet)
    start,index = start_car(spaces,road,obstacles+protected,junction)
    parked = occupied_parking(spaces,index,required=parking_required(spaces,anchors.get('parked',{})))
    parked = parking_slots(parked,anchors.get('parked',{}))
    body = parked[0][3]
    obstacles.extend(row[3] for row in parked[1:])
    patrols = patrol_slots(walks(square,obstacles+[body]),anchors.get('walks',{}))
    controls = signals(square,flows,patrols,obstacles+[body]+garage_clearances)
    props = list(world_props(walk,trees,fixtures))
    write_props(output,props,controls,walk,ramps,city)
    write_traffic(output,rules,street_names)

    def save(name,data):
        (output/name).write_text(json.dumps(data,ensure_ascii=False)+'\n')

    save('routes.json',dict(walks=patrols,flows=flows,signals=controls))
    save('activity.json',dict(parked=[row[0] for row in parked],parkedModels=[row[1] for row in parked]))
    save('layout.json',dict(city=district,player=start,garages=[b.layout() for b in bays],
                            credit=credit))
    chart(output,[road],[walk],survey.cover,buildings,rail,[g for g,k in survey.cover])
    print('Start',start,'flows',len(flows),'rail tracks',len(rail),
          'signal junctions',len(controls),flush=True)
