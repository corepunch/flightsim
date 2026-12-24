#!/usr/bin/env python3
"""Verify four actual hosted profile logs and print comparable ranges; no FPS claim."""
import argparse,json,re,statistics
from pathlib import Path
ORDER=('A1','B1','B2','A2')
ROUTES=('central','union','district-overhead')
LINE=re.compile(r'^route=([\w-]+) update_ms p50=([\d.]+) p95=([\d.]+) render_ms p50=([\d.]+) p95=([\d.]+) resident_MiB start=([\d.]+) peak=([\d.]+) end=([\d.]+) sim_ms p50=([\d.]+) p95=([\d.]+)$')
def read(path):
    text=path.read_text().splitlines();header=[x for x in text if 'map_width_m=2000 resolution=960x540 warmup=30 frames=60' in x]
    assert len(header)==1,(path,header)
    device=header[0].split(' map_width_m=')[0]
    rows=[LINE.fullmatch(x) for x in text if x.startswith('route=')]
    assert len(rows)==6 and all(rows),(path,rows)
    assert [r[1] for r in rows]==list(ROUTES)*2
    perf={(i//3+1,m[1]):list(map(float,m.groups()[1:])) for i,m in enumerate(rows)}
    samples=[json.loads(x.removeprefix('MEMORY CENSUS ')) for x in text if x.startswith('MEMORY CENSUS {')]
    assert [(x['pass'],x['route']) for x in samples]==[(0,'boot')]+[(i,r) for i in (1,2) for r in ROUTES]
    after=[re.fullmatch(r'MEMORY CENSUS AFTER route=([\w-]+) pass=(\d+) resident_MiB=([\d.]+)',x) for x in text if x.startswith('MEMORY CENSUS AFTER ')]
    assert len(after)==7 and all(after)
    for x,m in zip(samples,after):
        assert (x['route'],x['pass'])==(m[1],int(m[2]))
        assert x['residentBeforeMiB']>0 and x['footprintMiB']>0
        assert x['city']['contactPatches']<=64
        assert x['scenery']['loadedCells']<=137 and x['scenery']['closeCells']<=25
        assert x['graph']['nodes']>0 and x['graph']['uniqueGeometriesWithLODs']>0
        assert sum(g['nodes'] for g in x['sections'].values())==x['graph']['nodes']
        x['censusResidentAfterMiB']=float(m[3])
    return device,perf,{(x['pass'],x['route']):x for x in samples}
def fmt(values):
    return f"{statistics.median(values):.1f} [{min(values):.1f},{max(values):.1f}]"
def show(directory):
    logs={label:read(directory/f'memory-{label}.log') for label in ORDER}
    assert len({v[0] for v in logs.values()})==1
    print('Host ABBA exact ordered independent processes A1 preceding, B1 expanded, B2 expanded, A2 preceding; each repeats core tour twice.')
    print('Checkpoint memory snapshot occurs outside timing; resident before/after census distinguishes instrumentation overhead. MiB payloads are CPU object-data estimates, shared identities counted once within each section, not physical/GPU bytes.')
    for label in ORDER:
        _,perf,census=logs[label]
        for (p,r),x in census.items():
            graph=x['graph'];s=x['scenery'];a=x['actors'];city=x['city'];v=perf.get((p,r))
            print(f"{label} pass={p} {r}: RSS {x['residentBeforeMiB']:.1f}->{x['censusResidentAfterMiB']:.1f} census; footprint {x['footprintMiB']:.1f}; Metal allocated {x['metalAllocatedBytes']/2**20:.1f}; nodes {graph['nodes']}, geometries {graph['uniqueGeometriesWithLODs']}, unique src/index MiB {(graph['sourceBytes']+graph['indexBytes'])/2**20:.1f}; CGImage logical estimate {graph['imageEstimateBytes']/2**20:.1f}; city cells {s['loadedCells']}/{s['closeCells']}, building LOD {s['skylineBuildings']}/{s['flatBuildings']}/{s['closeBuildings']}, parked/fixtures {city['parking']}/{city['staticFixtures']}; ready jobs MiB {(s['readyStreetPayloadBytes']+s['readyHousingPayloadBytes'])/2**20:.1f}; contact patches/payload {city['contactPatches']}/{city['contactPayloadBytes']/2**20:.1f}; mounted p/o/v {a['mountedPeople']}/{a['mountedOccupants']}/{a['mountedVehicles']}; vehicle finish entries {a['vehicleFinishEntries']}")
            if v: print(f"  measured route RSS start/peak/end {v[4]:.1f}/{v[5]:.1f}/{v[6]:.1f}; p95 sim/update/render={v[8]:.1f}/{v[1]:.1f}/{v[3]:.1f}ms")
            print('  section source+index MiB (shared across sections):',', '.join(k+'='+f"{(g['sourceBytes']+g['indexBytes'])/2**20:.1f}" for k,g in sorted(x['sections'].items())))
    for p in (1,2):
        for r in ROUTES:
            print(f'ABBA pass={p} {r} median [min,max] two independent process samples each A vs B:')
            for key,idx in [('simulation p95',8),('scene update p95',1),('sync render p95',3),('resident peak MiB',5),('resident end MiB',6)]:
                aa=[logs[l][1][p,r][idx] for l in ('A1','A2')];bb=[logs[l][1][p,r][idx] for l in ('B1','B2')]
                print(' ',key,fmt(aa),'->',fmt(bb))
    print('Same hosted worker, virtual Metal; not device FPS or shipping app footprint. No memory threshold or visual detail change.')
if __name__=='__main__':
    p=argparse.ArgumentParser();p.add_argument('directory',type=Path);show(p.parse_args().directory)
