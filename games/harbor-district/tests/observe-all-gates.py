"""Read-only, held-out neighborhood census. No worker, trip, time, or traffic injection."""
import base64,concurrent.futures,heapq,json,math,os,struct,subprocess,sys,zlib
from pathlib import Path
def main(game,review,out):
    game=Path(game).resolve();out=Path(out).resolve();out.mkdir(parents=True,exist_ok=True)
    layout=json.loads((game/'layout.json').read_text());routes=json.loads((game/'routes.json').read_text())
    raw=zlib.decompress(base64.b64decode(routes['pedestrians']['packed']),-15)
    magic,n,e,k=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));off=16+8*n
    crosses=set();ordinary=set()
    for a,b,w,flags in struct.iter_unpack('<IIiB',raw[off:off+13*e]):
        (crosses if w>=0 else ordinary).update((a,b))
    # Ascending geodesic-neighborhood candidates at a fixed 24m viewing distance.
    # No worker identities, winning seeds, route events, or prior screenshots enter.
    samples={};seen=set()
    for key,v in sorted(layout['industrialYards'].items()):
        visit=v.get('workVisit');assert visit and key not in seen;seen.add(key)
        nodes=heapq.nsmallest(24,((abs(math.dist(xy[j],visit['point'])-24.),xy[j],j) for j in ordinary-crosses if 18<=math.dist(xy[j],visit['point'])<=36))
        assert nodes,key
        samples[key]={'visit':visit,'candidates':[list(p) for _,p,j in nodes]}
    spec=out/'gate-observers.json';spec.write_text(json.dumps(samples))
    # Canonical three original 60-Hz views already ran. Each remaining surveyed
    # yard gets an ordinary independent HWorld. Keep raw logs/screens local.
    keys=sorted(set(samples)-{'yard-01','yard-05','plant-01'});assert len(keys)==len(samples)-3
    keys=[k for k in keys if k in {"yard-04","yard-11"}];assert len(keys)==2
    env=dict(os.environ,HARBOR_TEST_MAP=str(game),HARBOR_FIXED_HOUR='8')
    def run(key):
        with (out/(key+'.txt')).open('w') as stream:
            q=subprocess.run([review,'--survey-gate',str(spec),key,str(out)],stdout=stream,stderr=subprocess.STDOUT,env=env)
        rows=(out/(key+'.txt')).read_text(errors='replace').splitlines()
        for row in rows:
            if row.startswith('GATE '):print(row,flush=True)
        if q.returncode:print(key,'FAILED',q.returncode,rows[-5:],flush=True)
        return q.returncode==0
    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool: ok=list(pool.map(run,keys))
    if not all(ok):raise SystemExit(2)
if __name__=='__main__':main(*sys.argv[1:])
