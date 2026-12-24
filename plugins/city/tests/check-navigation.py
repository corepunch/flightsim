#!/usr/bin/env python3
"""Audit the runtime road graph against its authored road and transport geometry."""
import argparse
from collections import defaultdict
import json
from pathlib import Path
import sys

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))

import numpy as np
import shapely as geo
from city.district import streets,plan_terrain
from city.survey import Survey
from city.transport import Transport
from city.streets.wear import StreetSections
from city.traffic.navigation import build
from city.traffic.transport import Surfaces

ROOT=Path(__file__).resolve().parents[3]

def reachable(start,graph):
    seen={start};queue=[start]
    while queue:
        new=set(graph[queue.pop()])-seen
        seen.update(new);queue.extend(new)
    return seen


def audit(plan,map_directory):
    data=json.loads((map_directory/'routes.json').read_text())['navigation'];edges=data['edges']
    assert data['version']==1 and edges
    survey=Survey(plan['sizeMeters']);city=plan_terrain(plan)
    lines,road,*_=streets(plan,survey);transport=Transport(plan,city);road=road.difference(transport.deep_cut)
    expected=build(StreetSections(lines,road),transport,city,plan,survey.frame)
    # The road widths sampled during the full frontage cook can shift but its
    # shared source vertex identities, elevations and authored speed cannot.
    assert data==expected,'navigation is stale or no longer sourced from the authored road graph'
    names={w['name'] for w,_ in transport.ways}
    forward=[[] for e in edges];reverse=[[] for e in edges]
    outside=0.;surface=Surfaces(transport,road,[]);valid=road.buffer(.02);geo.prepare(valid)
    transport_samples=0;deckNames=defaultdict(int)
    for i,e in enumerate(edges):
        rows=np.asarray(e['points']);assert len(rows)>=2 and np.isfinite(rows).all()
        assert np.min(np.linalg.norm(np.diff(rows[:,:2],axis=0),axis=1))>.02
        if e['name'] in names:
            deckNames[e['name']]+=1
            for row in rows:
                h=surface.level(row[:2],row[2]);assert h is not None and abs(h-row[2])<.56,(e['name'],row,h)
                transport_samples+=1
        else:
            line=geo.LineString(rows[:,:2])
            if not valid.covers(line):outside+=line.difference(valid).length
        for j,seconds in e['next']:
            target=edges[j];delta=np.asarray(target['points'][0])-rows[-1]
            assert np.linalg.norm(delta[:2])<=14 and abs(delta[2])<=1.2 and seconds>=0
            forward[i].append(j);reverse[j].append(i)
    assert outside<.1, f'{outside:.2f}m outside actual ground road surface'
    strong=reachable(0,forward)&reachable(0,reverse)
    assert len(strong)==len(edges),f'{len(edges)-len(strong)} disconnected directed street segments'
    print(f'PASS: {len(edges)} directed roads, {sum(map(len,forward))} legal joins, {len(strong)} in one connected component; '
          f'{outside:.2f}m outside ground road, {transport_samples} real deck/profile samples, {len(data["districts"])} district labels')
    print('Transport corridor directions:',dict(deckNames))

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--plan',type=Path,default=ROOT/'games/harbor-district/maps/Smena.json')
    parser.add_argument('--map',type=Path,default=ROOT/'games/harbor-district/data/maps/smena')
    args=parser.parse_args();audit(json.loads(args.plan.read_text()),args.map)
