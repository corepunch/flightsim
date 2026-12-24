"""Choose fixed ordinary-public ingress walks from the existing PWN graph.
No resident, vehicle or future moving-camera result influences route selection."""
import base64,zlib,struct,math,heapq,json,sys
from pathlib import Path
targets=[
 ('Beverly Ridge',[-302.51953449328494,-792.0352066844212]),
 ('Ocean Downtown',[752.8695652173913,-235.3]),
 ('Mill Courts',[-704.2058823529412,279.7]),
 ('Seaside Quarter',[701.3913043478261,295.3]),
 ('Dock Head',[874.35,929.7]),
 ('Willow Gardens',[205.66237979020133,-420.38128345517765]),
 ('South Port',[645.2999999999998,568.7241379310344]),
 ('Original core',[384.7,-440.0]),
]
def main(mapdir,out):
    d=json.loads((Path(mapdir)/'routes.json').read_text());raw=zlib.decompress(base64.b64decode(d['pedestrians']['packed']),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));off=16+8*n;graph=[[] for _ in xy];ordinary=set();zebra=set()
    for a,b,w,f in struct.iter_unpack('<IIiB',raw[off:off+13*e]):
        if w>=0:zebra.update((a,b));continue
        length=math.dist(xy[a],xy[b])
        if length>.001:graph[a].append((b,length));graph[b].append((a,length));ordinary.update((a,b))
    public=ordinary-zebra
    result=[]
    for label,target in targets:
        candidates=heapq.nsmallest(10,((math.dist(q,target),i)for i,q in enumerate(xy) if i in public and 2<math.dist(q,target)<22))
        options=[]
        for td,t in candidates:
            dist={t:0.};prev={};heap=[(0.,t)]
            while heap:
                cost,node=heapq.heappop(heap)
                if cost!=dist[node] or cost>245:continue
                for other,w in graph[node]:
                    if other in zebra and other!=t:continue
                    cand=cost+w
                    if cand<dist.get(other,math.inf) and cand<=245:
                        dist[other]=cand;prev[other]=node;heapq.heappush(heap,(cand,other))
            for s,cost in dist.items():
                direct=math.dist(xy[s],xy[t])
                if 86<=cost<=215 and 75<=direct<=195 and direct/cost>.68:
                    options.append((td+abs(cost-158)*.13+abs(direct-150)*.06,s,t,prev,cost))
            if options and min(o[0] for o in options)<8:break
        assert options,label
        _,s,t,prev,cost=min(options,key=lambda o:o[:3]);path=[s]
        while path[-1]!=t:path.append(prev[path[-1]])
        assert all(w in public for w in path)
        labelID=label.lower().replace(' ','-')
        result.append(dict(label=label,labelID=labelID,target=target,route=[xy[k] for k in path],nodes=path,metres=cost));print('ORDINARY INGRESS',label,'%.2fm'%cost,len(path),'start',xy[s],'target walk',xy[t])
    Path(out).write_text(json.dumps(result,separators=(',',':')))
if __name__=='__main__':main(*sys.argv[1:])
