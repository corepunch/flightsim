"""Replay the eight original actual public routes, not a new successful choice.
Every original float coordinate and consecutive non-zebra edge must still
exist in the exact new cook. Graph reindexing alone is harmless.
"""
import base64,zlib,struct,math,json,collections,sys
from pathlib import Path
mapdir,original,out=map(Path,sys.argv[1:])
g=json.loads((mapdir/'routes.json').read_text())['pedestrians'];raw=zlib.decompress(base64.b64decode(g['packed']),-15)
magic,n,e,k=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1' and len(raw)==16+8*n+13*e+5*k
xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));off=16+8*n
adj=collections.defaultdict(set);zebra=set()
for a,b,w,f in struct.iter_unpack('<IIiB',raw[off:off+13*e]):
    if w>=0:zebra.update((a,b))
    else:adj[a].add(b);adj[b].add(a)
by=collections.defaultdict(list)
for i,p in enumerate(xy):
    if i in adj and i not in zebra:by[struct.pack('<ff',*p)].append(i)
rows=json.loads(original.read_text());assert len(rows)==8
for q in rows:
    pts=q['route'];a=q['nodes'];assert len(pts)==len(a)>=2
    candidates=[by[struct.pack('<ff',*p)] for p in pts]
    assert all(candidates),(q['labelID'],'original coordinate missing')
    chains={i:(i,) for i in candidates[0]}
    for j,c in enumerate(candidates[1:],1):
        next={}
        for i in c:
            valid=[path for prev,path in chains.items() if i in adj[prev]]
            if valid:next[i]=min(valid,key=lambda path:(sum(x!=y for x,y in zip(path,a)),path))+(i,)
        assert next,(q['labelID'],'original actual legal edge missing',j)
        chains=next
    ids=min(chains.values(),key=lambda path:(sum(x!=y for x,y in zip(path,a)),path))
    assert all(struct.pack('<ff',*xy[i])==struct.pack('<ff',*p) for i,p in zip(ids,pts))
    assert math.isclose(sum(math.dist(p,r) for p,r in zip(pts,pts[1:])),q['metres'],abs_tol=.01)
    q['nodes']=ids;print('EXACT ORIGINAL REAL INGRESS',q['labelID'],len(ids),'nodes',q['metres'],'meters; reindexed',sum(x!=y for x,y in zip(ids,a)))
out.write_text(json.dumps(rows,separators=(',',':')))
