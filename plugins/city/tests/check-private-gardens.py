#!/usr/bin/env python3
"""Private planting is opt-in, parcel-fitted, address-safe and locally deterministic."""
from copy import deepcopy
from pathlib import Path
from types import SimpleNamespace
import sys
import numpy as np
import shapely as geo
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.survey import Survey
from city.landscape import Landscape,populate,foliage_outline
from city.neighborhoods import Site


def fixture(reverse=False,private=True):
    survey=Survey();survey.public_parks=[];survey.private_driveways=[];survey.entrance_paths=[]
    sites=[];doors=[]
    for i,role in enumerate(['villa']*5+['bungalow']*5+['cottage']*6+['shack']*3):
        x=-440+i*44;z=0 if role=='villa' else -2 if role in ('cottage','shack') else -1
        width,gap={'villa':(20,5),'bungalow':(13,2.6),'cottage':(11,1.6),'shack':(7,.9)}[role]
        shape=geo.Polygon([(x,z),(x+width,z),(x+width,z+12),(x,z+12)])
        site=Site(shape,role,1,'hipped',3.1,'Beverly Ridge' if role=='villa' else 'Mill Courts',shape.buffer(gap,join_style='mitre'))
        sites.append(site);mid=x+width/2;doors.append(geo.Point(mid,z));survey.entrance_paths.append(geo.box(mid-1,-4,mid+1,z))
        if role=='villa':survey.private_driveways.append(geo.box(x+1,-6,x+4,z+1))
    survey.set_buildings([(s.shape,{'building':s.use}) for s in sites]);survey.doors=geo.STRtree(doors)
    survey.infill_sites=list(reversed(sites)) if reverse else sites
    road=geo.box(-490,-15,490,-6);walk=geo.box(-490,-6,490,-4)
    grass=geo.union_all([s.parcel for s in sites]).difference(road.union(walk));survey.cover=[(grass,'grass')]
    survey.transport=SimpleNamespace(ground_reserve=geo.Polygon())
    metro=(geo.LineString([(-490,-70),(490,-70)]),4.,{})
    plan={'seed':71,'urbanDesign':{'parks':False,'privateGardens':private},'autoDistricts':{'Beverly Ridge':{'bounds':[-500,-20,-200,20]},'Mill Courts':{'bounds':[-200,-20,500,20]}}}
    elevation=lambda p:np.zeros(np.shape(p)[:-1]);trees=[];fixtures=[]
    traits,rows,wear,stats=populate(plan,survey,road,walk,[],trees,grass,fixtures,metro,elevation,[])
    if not private:assert (traits,rows,stats)==({},[],{}) and wear.is_empty;return {}
    assert trees==[] and fixtures==[] and traits=={}
    assert rows and stats['privateGardenFixtures']==len(rows) and stats['parkFixtures']==0
    assert stats['privateGardenLots']['villa']>=2 and stats['privateGardenLots'].get('cottage',0)>=1
    parcels={f'garden:{s.shape.exterior.coords[0][0]:.4f}:{s.shape.exterior.coords[0][1]:.4f}':s.parcel for s in sites}
    hulls=[foliage_outline(row) for row in rows];a,b=geo.STRtree(hulls).query(hulls,predicate='intersects');assert not any(i!=j for i,j in zip(a,b))
    for row,hull in zip(rows,hulls):
        assert parcels[row['group']].covers(hull) and grass.covers(hull) and walk.distance(hull)>.54
        assert not any(hull.intersects(p) for p in survey.entrance_paths+survey.private_driveways)
        assert .5<=row['scale']<=1.04 and not survey.footprints.query(hull,predicate='intersects').size
    assert grass.covers(wear) and road.intersection(wear).area==0 and walk.intersection(wear).area==0
    return {tuple(row['point']):row for row in rows}


if __name__=='__main__':
    fixture(private=False);normal=fixture();assert normal==fixture() and normal==fixture(reverse=True)
    print('PASS: opt-in, address/driveway clear, real private parcel fit and stable independent gardens')
