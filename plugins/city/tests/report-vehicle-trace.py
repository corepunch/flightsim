#!/usr/bin/env python3
"""Actual nested vehicle simulation observations; not a device performance threshold."""
import argparse,csv,math,statistics
from pathlib import Path
ORDER=('A1','B1','B2','A2')
ROUTES=('central','union','district-overhead')
STAGES='advance stream height gates signal approach control physics participants barriers pre post delegateGap surface ground bed tile blocks'.split()
KEYS=['frame','x','z','cars','vehicle_ms','participating','barrier_changed']+[key for name in STAGES for key in (name+'_n',name+'_ms')]
def read(path):
    groups={}
    for l in path.read_text().splitlines():
        if not l.startswith('VEHICLE ROW '):continue
        tour,route,*values=next(csv.reader([l.removeprefix('VEHICLE ROW ')]))
        assert tour=='1' and route in ROUTES and len(values)==len(KEYS),(path,tour,route,len(values))
        row={k:(int(v) if k.endswith('_n') or k in ('frame','cars','participating','barrier_changed') else float(v)) for k,v in zip(KEYS,values)}
        assert row['frame'] in range(-30,60)
        assert all(v>=0 for k,v in row.items() if k not in ('frame','x','z'))
        groups.setdefault(route,[]).append(row)
    assert list(groups)==list(ROUTES)
    for rows in groups.values():
        assert [x['frame'] for x in rows]==list(range(-30,60))
        assert all(x['physics_n']==1 and x['advance_n']==1 and x['approach_n']==1 for x in rows)
    # Require the enclosing measured simulation/frame trace too (same process).
    basics=[l for l in path.read_text().splitlines() if l.startswith('COLD ROW ')]
    assert len(basics)==270
    return groups
def p95(rows,key):
    a=sorted(r[key] for r in rows);return a[math.ceil(.95*len(a))-1]
def fmt(vals):return f'{statistics.median(vals):.2f} [{min(vals):.2f},{max(vals):.2f}]'
def main(root):
    data={phase:read(root/f'vehicle-{phase}.log') for phase in ORDER}
    for phase in ORDER:
        for route,rows in data[phase].items():
            timed=[r for r in rows if r['frame']>=0]
            print(phase,route,'vehicle p95',f'{p95(timed,"vehicle_ms"):.3f}', 'max',f'{max(r["vehicle_ms"] for r in timed):.3f}')
            print(' nested measured count / total ms',', '.join(k+'='+f'{sum(x[k+"_n"] for x in timed)}/{sum(x[k+"_ms"] for x in timed):.2f}' for k in STAGES))
            best=sorted(timed,key=lambda r:r['vehicle_ms'],reverse=True)[:6]
            # Always show exact real frame26/28 in matched Union run even when
            # preceding map is unremarkable or timing ordering changes.
            if route=='union':
                best += [r for r in timed if r['frame'] in (26,28) and r not in best]
            for r in best:
                print(f'  f={r["frame"]} xy={r["x"]:.2f},{r["z"]:.2f} cars={r["cars"]} vehicle={r["vehicle_ms"]:.2f}ms participating={r["participating"]} barrierChanged={r["barrier_changed"]}',', '.join(k+'='+f'{r[k+"_n"]}/{r[k+"_ms"]:.2f}' for k in STAGES))
    for a,b in (('A1','A2'),('B1','B2')):
        for route in ROUTES:
            mismatch=sum(any(x[c]!=y[c] for c in ('x','z','cars','participating',*[k for k in KEYS if k.endswith('_n') and not k in ('tile_n','pre_n','post_n','delegateGap_n')])) for x,y in zip(data[a][route],data[b][route]))
            print('same-map deterministic call count/pose differences',a,b,route,mismatch,'of',90,'(tile/cache/delegate counts excluded)')
    for route in ROUTES:
        print('ABBA vehicle nested p95 median [min,max] A→B',route)
        for k in ['vehicle_ms']+[name+'_ms' for name in STAGES]:
            vals={l:p95([r for r in data[l][route] if r['frame']>=0],k) for l in ORDER}
            print(' ',k,fmt([vals['A1'],vals['A2']]),'->',fmt([vals['B1'],vals['B2']]))
    print('Nested observation only; timers overlap; delegateGap spans SceneKit callbacks and is not pure physics solver time; same-thread tile calls only, cache hits/misses not inferred; hosted virtual Mac.')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('directory',type=Path);main(p.parse_args().directory)
