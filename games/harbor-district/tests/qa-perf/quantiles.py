from pathlib import Path
import json,sys,statistics
root=Path(sys.argv[1]);out={};bad=[]
for site in ('downtown','east'):
    for tag in ('before','after'):
        samples=[]
        for r in range(2):
            file=root/f'{site}-{tag}-{r}.log';row=[json.loads(i.partition(' ')[2])for i in file.read_text().splitlines() if i.startswith('HOST_TICK ')]
            assert len(row)==1 and row[0]['ticks']==15600 and row[0]['pedestrians']>5 and row[0]['vehicles']>2,(file,row)
            samples+=row
        out[site,tag]={k:statistics.median(s[k] for s in samples) for k in ('mean_ms','p50_ms','p95_ms','p99_ms','pedestrians','vehicles','maxrss_mib')}
        print(site,tag,'median of two actual runs',out[site,tag],'actual board/alight',[(s['board'],s['alight']) for s in samples])
    a,b=out[site,'before'],out[site,'after'];delta=b['p95_ms']-a['p95_ms']
    print(site,'candidate p95 change %+0.3f ms (%+.1f%%)'%(delta,100*delta/a['p95_ms']))
    if delta>1.0 and b['p95_ms']>a['p95_ms']*1.25:bad.append(site+' p95')
    if b['mean_ms']-a['mean_ms']>1.0 and b['mean_ms']>a['mean_ms']*1.25:bad.append(site+' mean')
assert not bad, 'material same-host native CPU tick regressions: '+str(bad)
