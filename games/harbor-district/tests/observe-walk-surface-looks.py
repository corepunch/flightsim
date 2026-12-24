"""Independent review only: try permanent looks selected using walkable path
length instead of unconstrained distance through buildings. No live trace,
observer, resident index, district or visit is an input to the coloring."""
import base64,collections,csv,heapq,json,math,re,struct,sys,zlib
from pathlib import Path

def mix(k):
    k&=0xffffffff;k^=k>>16;k=k*0x7feb352d&0xffffffff;k^=k>>15;k=k*0x846ca68b&0xffffffff;return k^(k>>16)
def spatial(p):
    def mm(a):return int(math.copysign(math.floor(abs(a)*1000+.5),a))
    return mix(mm(p[0])^mix(mm(p[1])^0x9e3779b9))
def slots(packed,count=11):
    raw=zlib.decompress(base64.b64decode(packed),-15);tag,n,e,k=struct.unpack_from('<4sIII',raw)
    assert tag==b'PWN1' and len(raw)==16+8*n+13*e+5*k
    xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]));adj=[[]for _ in xy];cross=set()
    for a,b,w,_ in struct.iter_unpack('<IIiB',raw[16+8*n:16+8*n+13*e]):
        if w>=0:cross.update((a,b))
        d=math.dist(xy[a],xy[b])+(11 if w>=0 else 0);adj[a].append((b,d));adj[b].append((a,d))
    ids=[];tiles=set();buckets=collections.defaultdict(list);neighbors=[]
    # Mirror the production float32 seed lattice exactly, including boundaries.
    f=lambda x:struct.unpack('<f',struct.pack('<f',x))[0];cell=f(3.8)
    for node,(x,y) in enumerate(xy):
        if not adj[node] or node in cross:continue
        tile=(math.floor(f(f(x+1000)/cell)),math.floor(f(f(y+1000)/cell)))
        if tile in tiles:continue
        tiles.add(tile);i=len(ids);ids.append(node);weights={};neighbors.append(weights)
        bx=math.floor(x/18);by=math.floor(y/18)
        for xx in range(bx-1,bx+2):
            for yy in range(by-1,by+2):
                for j in buckets.get((xx,yy),()):
                    ds=math.dist(xy[node],xy[ids[j]])
                    if ds<18:weights[j]=neighbors[j][i]=(12/max(2,ds))**2
        buckets[bx,by].append(i)
    idx={s:i for i,s in enumerate(ids)}
    for i,origin in enumerate(ids):
        front=[(0.,origin)];best={origin:0.}
        while front:
            ds,node=heapq.heappop(front)
            if ds!=best[node]:continue
            j=idx.get(node)
            if j is not None and j>i:
                neighbors[j][i]=neighbors[i][j]=10*(24/max(2,ds))**2+neighbors[i].get(j,0)
            for q,c in adj[node]:
                nd=ds+c
                if nd<44 and nd<best.get(q,math.inf):best[q]=nd;heapq.heappush(front,(nd,q))
    order=sorted(range(len(ids)),key=lambda i:(mix(spatial(xy[ids[i]])^0x8e3938e5),xy[ids[i]]));looks=[-1]*len(ids)
    for phase in (order,order[::-1],order,order[::-1]):
        for i in phase:
            score=[0.]*count
            for j,w in sorted(neighbors[i].items(),key=lambda e:xy[ids[e[0]]]):
                if looks[j]>=0:score[looks[j]]+=w
            start=spatial(xy[ids[i]])%count;best=min(range(count),key=lambda j:(score[j],(j-start)%count))
            if looks[i]<0 or score[best]<score[looks[i]]:looks[i]=best
    return dict(zip(ids,looks))

def main(path,out):
    enc=json.loads(Path(path).read_text())['pedestrians']['packed'];m=slots(enc);print('CASTGRAPH',len(m),'real origins,',len(set(m.values())),'distinct existing looks')
    out=Path(out);regular={}
    for p in out.glob('*.log'):
        for line in p.read_text().splitlines():
            if line.startswith('CASTLIVE '):regular[line.split()[1]]=[int(n) for n in re.findall(r'\b(?:6|9|16|24)m=(\d+)/',line)]
    for p in sorted(out.glob('*-pairs.csv')):
        hits=[0]*4;total=[0]*4
        for row in csv.DictReader(open(p)):
            a,b=int(row['seed_a']),int(row['seed_b']);assert a in m and b in m
            for i,k in enumerate(('near6','near9','near16','near24')):
                c=int(row[k]);total[i]+=c;hits[i]+=(m[a]==m[b])*c
        site=p.name.removesuffix('-pairs.csv');print('CASTPAIRED',site,'adaptive',regular.get(site),'walk-surface',hits,'of',total,flush=True)
if __name__=='__main__':main(*sys.argv[1:])
