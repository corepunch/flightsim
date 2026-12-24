#!/usr/bin/env python3
"""Read only actual native CityProfile test output; inclusive timers aren't additive."""
import argparse,csv,math,statistics
from pathlib import Path
ORDER=('A1','B1','B2','A2')
ROUTES=('central','union','district-overhead')
KEYS='frame,x,z,people,cars,sim,world_n,world_ms,park_n,park_ms,vehicles_ms,people_ms,walk_n,walk_ms,reach_n,reach_ms,path_n,path_fail,path_ms,search_n,search_fail,search_ms,geometry_n,geometry_fail,geometry_ms,lane_n,center_n,proof_n,proof_fail,proof_blocks,path_points'.split(',')
COUNTS='people cars world_n park_n walk_n reach_n path_n path_fail search_n search_fail geometry_n geometry_fail lane_n center_n proof_n proof_fail proof_blocks path_points'.split()
def read(p):
    rows={}
    for l in p.read_text().splitlines():
        if not l.startswith('COLD ROW '):continue
        tour,route,*values=next(csv.reader([l.removeprefix('COLD ROW ')]))
        assert len(values)==len(KEYS),(p,len(values))
        row={k:(int(v) if k in COUNTS or k=='frame' else float(v)) for k,v in zip(KEYS,values)}
        assert row['frame'] in range(-30,60)
        assert row['path_n']==row['search_n'] and row['geometry_n']==row['lane_n']+row['center_n'],row
        assert row['path_fail']<=row['path_n'] and row['proof_fail']<=row['proof_n'],row
        assert all(v>=0 for k,v in row.items() if k not in ('frame','x','z'))
        rows.setdefault((int(tour),route),[]).append(row)
    assert list(rows)==[(tour,route) for tour in (1,2) for route in ROUTES]
    for v in rows.values():assert [x['frame'] for x in v]==list(range(-30,60))
    return rows
def total(rows,k):return sum(r[k] for r in rows)
def p95(rows,k):
    values=sorted(r[k] for r in rows)
    return values[math.ceil(len(values)*.95)-1]
def fmt(rows):return f'{statistics.median(rows):.2f} [{min(rows):.2f},{max(rows):.2f}]'
def main(root):
    data={phase:read(root/f'cold-{phase}.log') for phase in ORDER}
    for phase in ORDER:
        for (tour,route),rows in data[phase].items():
            timed=[r for r in rows if r['frame']>=0];warm=[r for r in rows if r['frame']<0]
            print(f'{phase} tour={tour} {route}: p95 simulation {p95(timed,"sim"):.3f}ms; all measured frame counts world/park/walk/reach/path/fail/search/geometry/lane/center/proof/proof blocks={ "/".join(str(total(timed,k)) for k in ("world_n","park_n","walk_n","reach_n","path_n","path_fail","search_n","geometry_n","lane_n","center_n","proof_n","proof_blocks")) }; warm path/proof blocks={total(warm,"path_n")}/{total(warm,"proof_blocks")}')
            print(' inclusive measured totals ms:',', '.join(k+'='+f'{total(timed,k):.2f}' for k in ('world_ms','park_ms','vehicles_ms','people_ms','walk_ms','reach_ms','path_ms','search_ms','geometry_ms')))
            top=sorted(timed,key=lambda r:r['sim'],reverse=True)[:6]
            for r in top:
                print(f'  top f={r["frame"]} xy={r["x"]:.2f},{r["z"]:.2f} sim={r["sim"]:.2f} world={r["world_ms"]:.2f} park={r["park_ms"]:.2f} vehicle={r["vehicles_ms"]:.2f} people={r["people_ms"]:.2f} walk={r["walk_ms"]:.2f} reach={r["reach_ms"]:.2f} path={r["path_n"]}/{r["path_fail"]}/{r["path_ms"]:.2f} search={r["search_ms"]:.2f} geometry={r["geometry_ms"]:.2f} proof={r["proof_n"]}/{r["proof_blocks"]}')
    # Report actual count/pose stability within the independent same-map runs;
    # if different, retain both samples rather than hiding inconsistency.
    for a,b in (('A1','A2'),('B1','B2')):
        for k,r in data[a].items():
            mismatch=sum(any(x[c]!=y[c] for c in ('x','z',*COUNTS)) for x,y in zip(r,data[b][k]))
            print('same-map trace count/pose differences',a,b,k,mismatch,'of',len(r))
    for tour in (1,2):
        for route in ROUTES:
            print(f'ABBA cold trace tour={tour} {route} A→B:')
            for k in ('sim','world_ms','park_ms','vehicles_ms','people_ms','walk_ms','reach_ms','path_ms','search_ms','geometry_ms'):
                vals={l:p95([r for r in data[l][tour,route] if r['frame']>=0],k) for l in ORDER}
                print(' ',k,'p95',fmt([vals['A1'],vals['A2']]),'->',fmt([vals['B1'],vals['B2']]))
    print('Inclusive nested timers, test-only interception overhead, hosted virtual Mac; not device FPS or uninstrumented timing.')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('directory',type=Path);main(p.parse_args().directory)
