#!/usr/bin/env python3
"""Verify authored unprotected turns in the real cooked map, plus reject unsafe edits."""
from pathlib import Path
import copy, json, sys
import numpy as np
import shapely as geo
root=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(root/'plugins/city/tools'))
from city.traffic.left_yields import fit_left_yields
from city.traffic.turn_fits import _match, _fleet, _tangent, _rectangle

def run(mapdir):
    base=root/'games/harbor-district'
    config=json.loads((base/'maps/Smena.json').read_text())['urbanDesign']
    fleet=json.loads((base/'data/vehicles/lineup/fleet.json').read_text())
    cooked=json.loads((mapdir/'routes.json').read_text())
    for recipe in config['unprotectedLeftTurns']:
        rows=copy.deepcopy(cooked['flows'])
        f,p,(a,b)=_match(rows,np.array([recipe['approach'],recipe['departure']]))
        opp,q,(u,v)=_match(rows,np.array(recipe['crossedLane']))
        zones=rows[f].pop('yieldZones');assert len(zones)==1
        pristine=copy.deepcopy(rows)
        fit_left_yields(rows,[recipe],fleet,cooked['signals'])
        assert rows==cooked['flows'] and rows[f]['yieldZones']==zones
        lo,hi,scope=zones[0];assert a==lo<hi<b
        assert np.isclose(np.linalg.norm(scope['direction']),1,atol=.00001)
        assert np.linalg.norm(np.asarray(scope['point'])-np.asarray(p[a]))>10
        # Independently inspect each node: every yield segment starts on the
        # safe side; the first occupied body footprint is NOT a waiting segment.
        lane=geo.LineString(q[u:v+1]);bodies=_fleet(fleet);maxw=max(body[1][0] for body in bodies)
        for k in range(lo,hi+1):
            d=_tangent(p[k-1],p[k+1]);g=min(_rectangle(p[k]+rear*d,d,half).distance(lane) for _,half,rear,_ in bodies)
            assert (k<hi)==(g>=maxw)
        def rejects(r=recipe, controls=cooked['signals']):
            new=copy.deepcopy(pristine)
            try: fit_left_yields(new,[r],fleet,controls)
            except ValueError: pass
            else: raise AssertionError('unsafe left-turn yield accepted')
            assert new==pristine
        rev=dict(recipe,crossedLane=recipe['crossedLane'][::-1])
        rejects(rev)   # same road but wrong travel direction
        rejects(dict(recipe,crossedLane=recipe['crossedLane'][:1]*2))  # repeated reference
        stop=geo.LineString(p).project(geo.Point(p[lo]))
        rejects(controls=[*cooked['signals'],{'stops':[{'flow':f,'at':stop+2}]}])
        rejects(dict(recipe,approach=[float(p[lo][0]+1),float(p[lo][1])])) # no unique surveyed lane
        print(f'PASS: observed ground left {f} yields to opposing {opp} on [{lo},{hi}), no route or signal changes')
if __name__=='__main__': run(Path(sys.argv[1]) if len(sys.argv)>1 else root/'games/harbor-district/data/maps/smena')
