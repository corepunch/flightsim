#!/usr/bin/env python3
"""A true extra lane must fit the largest fleet vehicle and retain safe merges."""
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.traffic import outer
import numpy as np
import shapely as geo
from types import SimpleNamespace
from city.streets.network import Road
rows=[]
def add(a,b,width,lanes,name):
 i=len(rows);rows.append(Road(geo.LineString([a,b]),'residential',dict(name=name,lanes=str(lanes),width=str(width)),i,width,surveyed=width))
add((-500,0),(-250,0),7,2,'West')
for a,b in zip([-250,-200,0,200],[-200,0,200,250]):add((a,0),(b,0),16,4,'Avenue')
add((250,0),(500,0),7,2,'East')
for x in (-200,200):
 add((x,-50),(x,0),10,2,'Cross');add((x,0),(x,50),10,2,'Cross')
road=geo.union_all([w.line.buffer(w.width/2,cap_style='flat') for w in rows]);sections=SimpleNamespace(driving=rows);city=SimpleNamespace(elevation=lambda p:np.zeros(np.asarray(p).shape[:-1]));activity=SimpleNamespace(point=lambda p:1.)
pts=np.column_stack([np.linspace(-495,495,199),np.full(199,1.9)])
flow=dict(points=pts.tolist(),speed=10,spacing=70);fleet=[dict(halfSize=[1.01,2.781])]
result=outer.supplement([flow],sections,road,[],city,fleet,activity)
assert len(result)==1,result
r=result[0];p=np.asarray(r['points']);assert (p[:,1]>5.2).sum()>60 and len(r['spawns'])>0
# Merge windows should not straddle either real intersecting crossroad.
for a,b in zip(p,p[1:]):
 if abs(a[1]-b[1])>.08:assert all(abs(a[0]-x)>13 and abs(b[0]-x)>13 for x in (-200,200)),(a,b)
assert all(p[i,1]>5.2 for i in r['spawns'])
assert p[0,1]==1.9 and p[-1,1]==1.9
print('PASS: outer lane sweep, signed lane distinction, safe 40m lane change away from junctions, outer-only starts')
# A solid occupying the entire outer lane over the long central run forbids
# the variant; the original inner route must not be changed or returned.
block=geo.box(-140,4,140,8)
assert outer.supplement([flow],sections,road,[block],city,fleet,activity)==[]
print('PASS: illegal outer lane rejected (actual obstacle), no fake duplicate')
