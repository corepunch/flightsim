#!/usr/bin/env python3
"""Authored public transit uses real lane geometry, signs and parking reservations."""
from pathlib import Path
import argparse
import copy
import json
import math
import sys
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.district import plan_terrain,streets
from city.streets.wear import StreetSections
from city.streets.network import axis,rectangle
from city.traffic.routes import continuous
from city.traffic.transport import ground_surface,stations
from city.traffic.buses import bus_edges,itinerary,fit_loop,stops_on,clear_outer_runs
from city.transport import Transport
from audit_fixtures import world_fixtures

ROOT=Path(__file__).resolve().parents[3]
GAME=ROOT/'games/harbor-district'
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--map',type=Path,help='Optional compiled map for exact sign/route/parking audit')
args=parser.parse_args()
plan=json.loads((GAME/'maps/Smena.json').read_text());recipes=plan['busServices']
models={m['id']:m for m in json.loads((GAME/'data/vehicles/lineup/buses.json').read_text())}
city=plan_terrain(plan);survey=Survey(plan['sizeMeters']);street,road,walk,*_=streets(plan,survey)
sections=StreetSections(street,road);transport=Transport(plan,city);road=ground_surface(transport,road)
surface=continuous(road).buffer(.005);geo.prepare(surface)
edges,counts,starts=bus_edges(sections)
assert len(recipes)==3 and sum(len(r['models'])for r in recipes)==6
for recipe in recipes:
    path=itinerary(recipe,edges,starts)
    assert edges[path[-1]].line.coords[-1]==edges[path[0]].line.coords[0]
    p,half=fit_loop(path,edges,counts,surface,city,sections,[models[m]for m in recipe['models']])
    assert 1800<stations(p)[-1]<4000 and np.linalg.norm(p[0]-p[-1])<.001
    assert half[0]>1.2 and half[1]>4.1
# No shortcut from a projected point or road name to an imaginary junction.
invalid=copy.deepcopy(recipes[0]);invalid['loop'][0]['at'][0]+=1
try:itinerary(invalid,edges,starts)
except ValueError:pass
else:raise AssertionError('Off-street bus corner accepted')
# A proposed pole beside a shelter must not replace an existing mission route.
# The identical clear curb accepts it without the protected authored segment.
line=geo.LineString([(0,0),(300,0)]);road_fixture=geo.box(-10,-4,310,4);walk_fixture=geo.box(-10,4,310,8)
fixtures=[dict(kind='stop',point=[x,4.4]) for x in (50,100,230)]+[dict(kind='shelter',point=[170,5.8])]
open_stops,_=stops_on(line,fixtures,walk_fixture,road_fixture,[],np.array([1.21,4.17]),{})
protected,_=stops_on(line,fixtures,walk_fixture,road_fixture,[],np.array([1.21,4.17]),dict(walks={'125':[[160,4.95],[180,4.95]]}))
assert len(open_stops)==4 and [r[3] for r in open_stops if r[2]]==[[170.,5.8]]
assert all(r[3] is None for r in open_stops if not r[2])
assert len(protected)==3 and not any(r[2] or r[3] for r in protected)
# The entire physically fitted curb lane cannot be discarded merely because
# one actual obstruction interrupts it. Stay on the old inner lane near the
# obstacle and retain both independent curb stretches with legal tapers.
x=np.linspace(0,600,401);base=np.column_stack([x,np.zeros(len(x))]);ids=np.arange(len(x))
weight=np.clip(np.minimum(x/40,(600-x)/40),0,1);weight=weight*weight*(3-2*weight)
outer=base+np.column_stack([np.zeros(len(x)),3.8*weight]);full=ids[weight>.95]
run=dict(indices=ids,offset=outer,full=full,keys=set(full),roadNames=('Fixture avenue',))
body_half=np.array([1.25,4.2]);rear=2.1
clear=geo.box(-10,-3,610,6).difference(geo.box(296,2.4,304,6));geo.prepare(clear)
fragments=clear_outer_runs(base,[run],clear,rear,body_half,geo.STRtree([geo.Point(120,0),geo.Point(480,0)]))
assert len(fragments)==2 and all(len(r['full'])>=20 for r in fragments)
path=base.copy()
for r in fragments:path[r['indices']]=r['offset']
assert np.max(abs(path[(x>290)&(x<310),1]))<.01
u=np.gradient(path,axis=0);u/=np.linalg.norm(u,axis=1)[:,None]
assert all(clear.covers(rectangle(p+rear*v,v,body_half)) for p,v in zip(path,u))
print('PASS: three real closed directed bus circuits, bus body/steering/grade, invalid junction and protected mission-path rejection')

if args.map:
    data=json.loads((args.map/'routes.json').read_text());rows=data['busServices'];assert len(rows)==len(recipes)
    catalog=json.loads((GAME/'data/street-props/decorations.json').read_text())
    poles={tuple(r['point']) for r in world_fixtures(args.map/'world.bin',catalog) if r['kind']=='stop'}
    canopies={tuple(r['point']) for r in world_fixtures(args.map/'world.bin',catalog) if r['kind']=='shelter'}
    all_shelters={};all_stops={}
    reservations=[];served=0;names=set()
    for recipe,row in zip(recipes,rows):
        assert row['id']==recipe['id'] and row['models']==recipe['models'] and row['name']==recipe['name']
        p=np.asarray(row['points']);line=geo.LineString(p)
        assert line.is_ring and line.length>600 and len(row['starts'])==len(row['models']) and len(row['stops'])>=3
        assert all(0<=i<len(p)-1 for i in row['starts'])
        # Every stop in the service table has an actual shipped pole and
        # physically reachable right-side approach, not a fictional label.
        for q in row['stops']:
            assert tuple(q) in poles,(row['name'],q)
            pt=geo.Point(q);d=line.project(pt);u=axis(line,d)
            delta=np.asarray(q)-np.asarray(line.interpolate(d).coords[0])
            assert 1.21<delta@np.array([-u[1],u[0]])<6
            reservations.append(rectangle(np.asarray(q),u,[3.5,16.]));served+=1
        for pole in row['stops']:all_stops.setdefault(tuple(pole),set()).add(row['id'])
        for index,x,z in row['stopShelters']:
            assert 0<=index<len(row['stops']) and (x,z) in canopies and math.dist(row['stops'][index],(x,z))<=4.1
            all_shelters.setdefault((x,z),set()).add(row['id'])
        reservations.append(line.buffer(max(models[m]['halfSize'][0]for m in row['models'])+.28))
        names.add(row['name'])
    assert len(names)==3 and served>=12
    assert len(all_stops)==19 and sum(map(len,all_stops.values()))==20 and len(all_shelters)==6
    assert any(v=={'2','3'} for v in all_stops.values()) and set.union(*all_shelters.values())=={'2','3'}
    print('PASS 20 service references on 19 physical stop boards, one shared route pair; 6 explicitly paired fitted shelter boards; no attribution from proximity')
    index=geo.STRtree(reservations)
    activity=json.loads((args.map/'activity.json').read_text())
    fleet={m['id']:m for m in json.loads((GAME/'data/vehicles/lineup/fleet.json').read_text())}
    for pose,model in zip(activity['parked'],activity['parkedModels']):
        p=np.asarray(pose[:2]);u=np.array([math.sin(pose[2]),-math.cos(pose[2])]);half=fleet.get(model,dict(halfSize=[1.01,2.781]))['halfSize']
        assert not index.query(rectangle(p,u,half),predicate='intersects').size,('parked in bus lane/stop',pose)
    assert sum(len(f['spawns'])for f in data['flows'])<=300
    print(f'PASS: {served} actual signed service stops, {len(activity["parked"])} clear parked cars, ordinary 300-slot cap')
