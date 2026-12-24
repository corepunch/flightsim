"""Unforced player approach to preselected fitted home vehicles.
Select stable address first. Tests may observe a native block rather than
pick a different winning identity after seeing simulation."""
import base64,zlib,struct,math,json,heapq,sys
from pathlib import Path
def main(game,out,fleet,hour):
    game=Path(game);data=json.loads((game/'layout.json').read_text());rows=data['fittedParking']
    model={m['id']:m for m in json.loads(Path(fleet).read_text())}
    d=json.loads((game/'routes.json').read_text());raw=zlib.decompress(base64.b64decode(d['pedestrians']['packed']),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));off=16+8*n;graph=[[] for _ in xy];ordinary=set();zebra=set()
    for a,b,w,f in struct.iter_unpack('<IIiB',raw[off:off+13*e]):
        if w>=0:zebra.update((a,b));continue
        length=math.dist(xy[a],xy[b])
        if length>.001:graph[a].append((b,length));graph[b].append((a,length));ordinary.update((a,b))
    public=ordinary-zebra
    def available(q):
        if not q['away']:return True
        a,b=q['away'];return not (a<=hour<b if a<b else hour>=a or hour<b)
    chosen=[]
    for name in sorted({q['district'] for q in rows if q['kind']=='home'}):
        homes=[q for q in rows if q['kind']=='home' and q['district']==name and available(q)]
        if homes:chosen.append(min(homes,key=lambda q:(not q['covered'],q['address'])))
    streets=[q for q in rows if q['kind']=='curb' and available(q)]
    if streets:chosen.append(min(streets,key=lambda q:q['address']))
    result=[]
    for q in chosen:
        p=q['pose'][:2];theta=q['pose'][2];u=(math.sin(theta),-math.cos(theta));v=(-u[1],u[0])
        if q['kind']=='home':
            walk=list(reversed(q['doorPath']));target=walk[0]
        else:
            width=model[q['model']]['halfSize'][0]+.85
            sides=[[p[0]+v[0]*width*s,p[1]+v[1]*width*s] for s in (-1,1)]
            target=min(sides,key=lambda p:min(math.dist(p,xy[j]) for j in public))
            walk=[target]
        opts=[]
        for td,t in heapq.nsmallest(12,((math.dist(xy[j],target),j)for j in public if math.dist(xy[j],target)<8)):
            dist={t:0.};prev={};heap=[(0.,t)]
            while heap:
                cost,node=heapq.heappop(heap)
                if cost!=dist[node] or cost>50:continue
                for other,w in graph[node]:
                    if other not in public:continue
                    cand=cost+w
                    if cand<dist.get(other,math.inf) and cand<=50:dist[other]=cand;prev[other]=node;heapq.heappush(heap,(cand,other))
            for s,cost in dist.items():
                direct=math.dist(xy[s],p)
                if 19<direct<46 and 18<cost<48:opts.append((td*4+abs(cost-28),s,t,prev))
        if not opts:
            raise AssertionError(('NO PUBLIC INGRESS',q['address'],q['district']))
        _,p0,t,prev=min(opts,key=lambda x:x[:3]);indices=[p0]
        while indices[-1]!=t:indices.append(prev[indices[-1]])
        route=[xy[j]for j in indices]+walk
        result.append(dict(**q,walk=route));print('FITTED PLAYER ACCESS',q['address'],q['kind'],q['district'],q['model'],len(route))
    assert len(result)==len(chosen) and len(result)>=2,'all preselected actual approaches required'
    Path(out).write_text(json.dumps(result,separators=(',',':')))
if __name__=='__main__':main(*sys.argv[1:4],float(sys.argv[4]))
