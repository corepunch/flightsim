#!/usr/bin/env python3
"""Read direct, disjoint phase timings, plus nested subspans; no FPS inference."""
import csv,math,sys
from pathlib import Path
phases=('A1','B1','B2','A2')
stages='total reconcile controls init remove place stop barriers flush render pre post publish'.split()
routes=('central','union','district-overhead')
def read(p):
    rows={}
    for line in p.read_text().splitlines():
        if not line.startswith('CHASSIS '):continue
        route,frame,count,pose,*vs=next(csv.reader([line[8:]]))
        assert len(vs)==2*len(stages)+3 and (route,int(frame)) not in rows
        spans={k:(int(vs[2*i]),float(vs[2*i+1])) for i,k in enumerate(stages)}
        assert spans['total'][0]==1 and spans['render'][0]==1
        accounted=sum(spans[k][1] for k in ('reconcile','barriers','flush','render','publish'))
        assert abs(spans['total'][1]-accounted)<max(2,spans['total'][1]*.03),(route,frame,accounted,spans['total'])
        rows[route,int(frame)]=(count,pose,spans,sum(map(float,vs[-3:])))
    assert set(rows)=={(r,f) for r in routes for f in range(-30,60)}
    return rows
def main(root):
    data={p:read(root/f'vehicle-{p}.log') for p in phases}
    for p,d in data.items():
        for r in routes:
            items=[(f,d[r,f][2]) for f in range(60)]
            vals=sorted(s['total'][1] for _,s in items)
            total=sorted(d[r,f][3] for f in range(60))
            print('actual matched end-to-end ms',p,r,'p50',round(total[29],2),'p95',round(total[56],2),'max',round(total[-1],2))
            print(p,r,'p50',round(vals[29],2),'p95',round(vals[56],2),'max',round(vals[-1],2))
            fs=sorted(range(60),key=lambda f:-items[f][1]['total'][1])[:2]
            if r=='union':fs=list(dict.fromkeys([26,28]+fs))
            for f in fs:
                print(p,r,'frame',f,'whole_ms',round(d[r,f][3],2),'fleet/pose',*d[r,f][:2], ' '.join(f'{k}={n}/{v:.2f}' for k,(n,v) in items[f][1].items()))
    for a,b in (('A1','A2'),('B1','B2')):
        for r in routes:
            print('same-map pose/census differences',a,b,r,sum(data[a][r,f][:2]!=data[b][r,f][:2] for f in range(-30,60)),'/90')
if __name__=='__main__':main(Path(sys.argv[1]))
