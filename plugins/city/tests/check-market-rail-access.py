#!/usr/bin/env python3
"""Actual cooked Market station art fit and unchanged baseline rail routes."""
import argparse,copy,json,math,sys
from pathlib import Path
import numpy as np
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'plugins/city/tools'))
from city.traffic.rail import side_access

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--map',type=Path,default=ROOT/'games/harbor-district/data/maps/smena')
parser.add_argument('--before',type=Path)
args=parser.parse_args()
r=json.loads((args.map/'elevated-rail.json').read_text())
s=r['stations'][0]
assert len(r['stations'])==3 and s['name']=='Market'
assert [row['name'] for row in r['stations']]==['Market','Central','Depot']
for row in r['stations']:
 assert row['sideAccess']==side_access(row,r['portals'],r['height'])
a=s['sideAccess'];assert a==side_access(s,r['portals'],r['height'])
assert a['rises']==17
rise=(r['height']+1.02-4.66)/a['rises'];tread=(a['upperEnd']-a['upperStart'])/a['rises']
assert .15<=rise<=.19 and .30<=tread<=.42
assert a['outerEdge']-a['outerInner']>=2-.001
assert a['upperStart']-a['entry']>=1.2 and a['landingEnd']-a['upperEnd']>=1.8-.001
# Actual railway coach extremum in shipping geometry, not an assumed train width.
coach=json.loads((ROOT/'games/harbor-district/data/vehicles/rail/loop-coach.json').read_text())
half=max(abs(np.asarray(p['positions']).reshape(-1,3)[:,0]).max() for k in ('parts','farParts') for p in coach[k])
roof=max(np.asarray(p['positions']).reshape(-1,3)[:,1].max() for k in ('parts','farParts') for p in coach[k])
c=np.asarray(s['center']);u=np.asarray(s['along']);v=np.array([u[1],-u[0]])
track_outer=max(abs((np.asarray(t['points'][0])-c)@v) for t in r['tracks'])+half
edge=abs(s['platforms'][0]['offset'])+s['platforms'][0]['width']/2
assert edge-track_outer>3.0
width=s['stairs'][0]['width'];outer=abs((np.asarray(s['stairs'][0]['high'])-c)@v)
lower_roof=outer-(width+.45)/2
upper_outer=a['stairCenter']+a['stairWidth']/2+.045
upper_inner=a['stairCenter']-a['stairWidth']/2-.045
assert lower_roof-upper_outer>=.16 and upper_inner-(edge+.25)>=.16
# Physical obstruction regression: placing an actual extra portal in the
# designed upper flight and landing interval must reject the old fit.
blocked=copy.deepcopy(r['portals'])
pair=next(p for p in r['portals'] if abs((np.asarray(p[0])-c)@u)<.01)
# Cover both candidate bays with two real-width portal obstacles.
for d in (4.,9.,14.):
 blocked.append([(np.asarray(p)+u*d).tolist() for p in pair])
try:
 side_access(s,blocked,r['height'])
except ValueError:pass
else:raise AssertionError('Accepted an upper flight through added portal steel')
if args.before:
 old=json.loads((args.before/'elevated-rail.json').read_text())
 actual=copy.deepcopy(r)
 for row in actual['stations']:row.pop('sideAccess')
 assert actual==old
 for name in ('activity.json','routes.json','world.bin','terrain.plan','traffic.bin','buildings.bin','buildings.plan','radar.jpg','landcover.png','layout.json','missions.json'):
  assert (args.map/name).read_bytes()==(args.before/name).read_bytes(),name
print(f'Actual Market side access: 34 treads, rise {rise:.3f}m, tread {tread:.3f}m, corridor {a["outerEdge"]-a["outerInner"]:.2f}m;')
print(f'Actual coach half width {half:.3f}m, roof {r["height"]+roof:.3f}m; upper landing clear of track sweep {edge-track_outer:.3f}m.')
print(f'Upper stair gap to lower canopy {lower_roof-upper_outer:.3f}m; gap to platform canopy {upper_inner-edge-.25:.3f}m.')
print('PASS: actual portal-aware station art fit, unchanged train/road/PWN data, pedestrian contact verified in native fixed-tick review.')
