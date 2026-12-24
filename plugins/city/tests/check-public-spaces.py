#!/usr/bin/env python3
"""Deterministic public-space placement, actual bounds and clearance fixtures."""
from pathlib import Path
from types import SimpleNamespace
import sys
import math

import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.decorations import Placement,catalog,prop_outline
from city.public_spaces import PublicSpaces,populate_public_spaces


def fixture():
    survey=Survey();park=geo.box(-45,-45,45,45)
    path=geo.box(-2,-45,2,45).union(geo.box(-45,-2,45,2)).union(geo.Point(0,0).buffer(4.5))
    survey.park_plazas=geo.Point(0,0).buffer(4.5)
    road=geo.box(-60,47,60,55)
    beach=geo.box(100,-55,200,55);yard=geo.box(250,-50,350,50)
    survey.public_parks=(park,);survey.cover=[(park,'grass'),(beach,'sand'),(yard,'yard')]
    survey.transport=SimpleNamespace(ground_reserve=geo.box(-42,30,-32,45))
    green=park.difference(path);dry=survey.frame.difference(path)
    records=catalog();place=Placement(survey,road,path,[],[],park,[],records,{})
    assert place.propose('parkSwing',[8,9],0,'park','Original core',green)
    assert place.propose('parkFountain',[9,-10],0,'park','Original core',green)
    assert place.propose('palletStack',[254,-30],0,'industrial','Dock Head',yard)
    assert place.propose('palletStack',[254,31],0,'industrial','Dock Head',yard)
    plan={'seed':71,'parks':[[ -45,-45,45,45]],'roads':[],
          'waterfront':{'picnicGroups':[[130,0]],'cargoYards':[[250,-50,350,50]]}}
    old=list(place.props)
    counts=populate_public_spaces(plan,place,green,lambda p:'Original core',elevation=lambda p:0.)
    assert place.props[:len(old)]==old, 'Earlier fixture placements changed'
    expected={'parkSlide','parkRoundabout','parkPergola','beachChanging','beachNet','dockForklift','dockFence','vendorCart'}
    assert expected <= counts.keys(),(expected-counts.keys(),counts)
    assert counts['dockFence']==3,counts
    new=place.props[len(old):]
    all_shapes=[prop_outline(p,records) for p in place.props]
    for i,p in enumerate(new,len(old)):
        shape=all_shapes[i]
        assert not road.intersects(shape) and not survey.transport.ground_reserve.intersects(shape)
        assert all(not shape.intersects(q) for j,q in enumerate(all_shapes) if i!=j),p
        area=path if p['model']=='vendorCart' else beach if p['domain']=='seaside' else yard if p['domain']=='industrial' else green
        assert area.covers(shape),p
        if p['model']=='beachNet':
            x,z=p['point'];court=geo.box(x-4.9,z-8.8,x+4.9,z+8.8)
            assert beach.covers(court) and all(not court.intersects(q) for j,q in enumerate(all_shapes) if i!=j)
            # The pitch is reserved from later clutter without adding a fake collider.
            assert not place.propose('stonePlanter',[x,z+4],0,'seaside','Beachfront',beach)
        if p['model']=='parkPergola':
            assert path.distance(shape)<2, 'Shelter stranded in the middle of grass'
    # Tilt the same surveyed lawn steeply: no wide floating pergola or net.
    steep=PublicSpaces(plan,place,green,lambda p:'Original core',elevation=lambda p:.20*p[0])
    assert not steep.add('parkPergola',[-25,-25],0,'park','Original core',green,relief=.15)
    # The transport footprint is unavailable even though it remains lawn in this fixture.
    assert not steep.add('parkRoundabout',[-37,37],0,'park','Original core',green,relief=2)
    return place.props,counts


def headland_fixture():
    survey=Survey();sand=geo.box(0,0,45,40);water=geo.box(45,0,55,40)
    survey.cover=[(sand,'sand'),(water,'water')]
    path=geo.box(0,0,4,40);road=geo.box(-7,0,-1,40)
    survey.transport=SimpleNamespace(ground_reserve=geo.Polygon())
    records=catalog();place=Placement(survey,road,path,[],[],geo.Polygon(),[],records,{})
    # Earlier fixture and newly added physically fitted leisure groups.
    assert place.propose('pierBin',[10,30],0,'seaside','Beachfront',sand)
    site={'name':'Headland','shadeSeats':[[11,8],[15,15]],'facilities':[
        {'kind':'parkPergola','point':[10,22],'yaw':math.pi/2},
        {'kind':'picnicTable','point':[13,27],'yaw':0}]}
    plan={'seed':71,'waterfront':{'headlandAmenities':[site]}}
    old=list(place.props)
    public=PublicSpaces(plan,place,geo.Polygon(),lambda p:'Beachfront',elevation=lambda p:0.)
    public.headlands()
    assert place.props[:len(old)]==old and len(place.props)==len(old)+8
    assert public.stats['parasol']==2 and public.stats['lounger']==2 and public.stats['loungerRaised']==2
    assert survey.headland_leisure==(('Headland',((10.,22.),(13.,27.),(11.,8.),(15.,15.))),), 'Only actually fitted leisure focal points are nominated'
    for p in place.props[len(old):]:
        hull=prop_outline(p,records)
        assert sand.covers(hull) and hull.distance(path)>=1.5 and hull.distance(water)>=1.5
    # The mast is narrow but the actual canopy is not. A seat group must
    # reject an overhang into the promenade or seawater rather than placing
    # only one of its pieces. A repeated authored name is invalid as well.
    for sites in ([dict(site,facilities=[],shadeSeats=[[5,8]])],
                  [dict(site,facilities=[],shadeSeats=[[44,8]])],
                  [dict(site,facilities=[],shadeSeats=[]),dict(site,facilities=[],shadeSeats=[])]):
        bad=Placement(survey,road,path,[],[],geo.Polygon(),[],records,{})
        other=PublicSpaces({'seed':71,'waterfront':{'headlandAmenities':sites}},bad,geo.Polygon(),lambda p:'Beachfront',elevation=lambda p:0.)
        try:other.headlands()
        except ValueError:pass
        else:raise AssertionError('Invalid headland layout accepted')
        assert not bad.props
    return place.props


if __name__=='__main__':
    a,summary=fixture();b,same=fixture(); assert headland_fixture()==headland_fixture()
    assert a==b and summary==same,'Public-space proposals were not deterministic'
    print('PASS: all public-space types, original placements retained, no overlap, reserved volleyball court, joined fence, slope and transport clearance;',summary)
