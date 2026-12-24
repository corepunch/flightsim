#!/usr/bin/env python3
"""Physical road limits and merge priority use the authored transport network."""
from pathlib import Path
import json
import sys
import tempfile
import struct
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.district import plan_terrain,streets
from city.streets.wear import StreetSections
from city.streets.network import write_traffic
from city.transport import Transport,posted_kph
from city.traffic.transport import Surfaces,directed,trips,stations,resample
from city.traffic.regulations import Regulations,layered_rules

ROOT=Path(__file__).resolve().parents[3]
plan=json.loads((ROOT/'games/harbor-district/maps/Smena.json').read_text())
city=plan_terrain(plan)
survey=Survey(plan['sizeMeters'])
street,road,*_=streets(plan,survey)
sections=StreetSections(street,road)
transport=Transport(plan,city)
surface=Surfaces(transport,road,[])
reg=Regulations(transport,surface,sections.driving)
# Interpolate the actual shared deck triangles, not the centerline's arclength.
# In a curved incline the lateral cross-section is not perpendicular to each
# of its adjoining segments. Both quads must agree at the identical edge.
index=0;curved=0
for span in transport.spans:
    rows=span.samples
    for k in range(len(rows)-1):
        a,b=rows[k:k+2]
        if abs(b[2]-a[2])>.015 and np.linalg.norm(a[3:5]-b[3:5])>.01:
            curved+=1
            for t in (0.,.25,.75,1.):
                point=b[:2]+(2*t-1)*b[3:5]*b[5]*span.width/2
                assert abs(surface.deck_height(index,point)-b[2])<1e-5
                if k+1<len(rows)-1:assert abs(surface.deck_height(index+1,point)-b[2])<1e-5
        index+=1
assert curved>0
ways={way['name']:(way,rows) for way,rows in transport.ways}
main,points=ways['North Ridge Expressway']
assert posted_kph(main)==70
bore=points[np.argmin(abs(points[:,0]+120))]
assert city.elevation(bore[:2])-bore[2]>10
# Ground roads above the bore are not slow zones; the signed expressway
# runs at its legal limit until the genuine merge/connection.
assert not any(np.linalg.norm(p[:2]-bore[:2])<60 for p in reg.slow)
assert abs(reg.limit(bore[:2],bore[2],np.array([1.,0.]))-70/3.6)<.01
assert posted_kph(dict(speed=20,limitKph=60))==60
for bad in (dict(speed=21),dict(speed=20,limitKph=True),dict(speed=0)):
    try:posted_kph(bad)
    except ValueError:pass
    else:raise AssertionError(bad)
# The explicit one-way ramp is the only journey that yields. Use the actual
# directed lane graph (without ground portal legs) and deduplicate welds.
segments,terminal=directed(transport)
count=0
for trip in trips(segments,terminal):
    group=[segments[i] for i in trip]
    path=np.vstack([s.samples for s in group]);path=path[np.r_[True,np.linalg.norm(np.diff(path[:,:2],axis=0),axis=1)>.001]]
    path=resample(path,2.)
    profile=reg.speed_zones(path)
    assert profile[0][0]==0
    assert all(1<=v<=20 for _,v in profile)
    if any(s.name=='East Local Entrance' for s in group):
        yielding=reg.yield_zones(path,group)
        assert len(yielding)==1
        begin,end=yielding[0];d=stations(path)
        assert 25<d[end]-d[begin]<120
        assert np.linalg.norm(path[begin,:2]-np.array(ways['East Local Entrance'][0]['yieldAt']))<28
        count+=1
    else:assert not reg.yield_zones(path,group)
assert count==1
names={};rows=list(layered_rules(transport,names))
assert set(r[6] for r in rows)=={35,65,70}
assert all(len(r)==11 and r[7]>=1 and np.isfinite(r[-1]) for r in rows)
with tempfile.TemporaryDirectory() as d:
    output=Path(d);write_traffic(output,rows,names,graded=True)
    packet=(output/'traffic.bin').read_bytes()
    assert struct.unpack_from('<4sII',packet)==(b'TRF3',len(rows),len(names))
    assert len(packet)==12+30*len(rows)+sum(2+len(n.encode()) for n in names)
print('PASS: actual deck limits, one yield merge, stacked road geometry, compact TRF3 road samples')
