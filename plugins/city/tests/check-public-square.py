#!/usr/bin/env python3
"""Compare the actual cooked before/after, including old PWN binary records."""
import base64,collections,heapq,json,math,runpy,struct,sys,zlib
from pathlib import Path
terrain_tools=runpy.run_path(str(Path(__file__).with_name('check-public-path-greens.py')))
terrain,world=terrain_tools['terrain'],terrain_tools['world']

def unpack(net):
    src=zlib.decompress(base64.b64decode(net.pop('packed')),-15)
    magic,n,e,k=struct.unpack_from('<4sIII',src);assert magic==b'PWN1' and len(src)==16+8*n+13*e+5*k
    return (list(struct.iter_unpack('<ff',src[16:16+8*n])),
            list(struct.iter_unpack('<IIiB',src[16+8*n:16+8*n+13*e])),
            list(struct.iter_unpack('<IB',src[16+8*n+13*e:])))

def tile_triangles(packet):
    step,count,_,_,_,_,ramps=struct.unpack_from('<B6H',packet);assert step==5
    i=13+20*ramps;cells=packet[i:i+400];i+=400
    tris=2*sum(k!=255 for k in cells)
    for _ in range(count):
        slot,n=struct.unpack_from('<BH',packet,i);i+=3+4*n
        assert n>=3;tris+=n-2
    return tris

def ordinary_origins(goal,xy,edges,places):
    neighbors=collections.defaultdict(list)
    for a,b,w,_ in edges:
        if w<0:
            length=math.dist(xy[a],xy[b]);neighbors[a].append((b,length));neighbors[b].append((a,length))
    queue=[(0.,goal)];best={goal:0.}
    while queue:
        d,node=heapq.heappop(queue)
        if d!=best[node]:continue
        for neighbor,edge in neighbors[node]:
            nd=d+edge
            if nd<=155 and nd<best.get(neighbor,math.inf):
                best[neighbor]=nd;heapq.heappush(queue,(nd,neighbor))
    return [(i,t,best[i]) for i,t in places if t!=3 and i in best and 24<=math.dist(xy[i],xy[goal])<=155]

def tris(path):
    data=path.read_bytes();assert data[:4]==b'HPR5';out=[];j=4
    while j<len(data):
        nv,ns=struct.unpack_from('<II',data,j);j+=8
        groups=list(struct.iter_unpack('<II',data[j:j+8*ns]));n=sum(n for _,n in groups)
        out.append(n//3);j=(j+8*ns+33*nv+2*n+3)&~3
    assert j==len(data) and len(out)==2;return out

def main(base,after):
    for name in ('activity.json','traffic.bin','elevated-rail.json','landcover.png','buildings.bin','buildings.plan'):
        assert (base/name).read_bytes()==(after/name).read_bytes(),name
    if (base/'missions.json').exists():assert (base/'missions.json').read_bytes()==(after/'missions.json').read_bytes()
    a,b=(json.loads((root/'layout.json').read_text()) for root in (base,after));rooms=[r for s in b.pop('publicSquares') for r in s['rooms']]
    assert a==b and [r['feature'] for r in rooms]==['fountain','garden']
    a,b=(json.loads((root/'routes.json').read_text()) for root in (base,after))
    na,nb=a.pop('pedestrians'),b.pop('pedestrians');assert a==b
    old,new=unpack(na),unpack(nb);extra=[]
    for before,allrows in zip(old,new):
        assert allrows[:len(before)]==before and len(allrows)==len(before)+len(rooms)
        extra.append(allrows[len(before):])
    oa,ob=na['dwell'].pop('anchors'),nb['dwell'].pop('anchors');assert na==nb and ob[:len(oa)]==oa
    rest=ob[len(oa):];assert len(rest)==len(rooms)
    for idx,room in enumerate(rooms):
        i=room['node'];j=room['entrance'];assert i==len(old[0])+idx
        assert extra[1][idx]==(j,i,-1,0) and extra[2][idx]==(i,3)
        assert math.dist(extra[0][idx],room['goal'])<.002 and math.dist(new[0][j],room['entry'])<.002
        assert rest[idx]==[i,3,*room['focus']] and 1.24<math.dist(extra[0][idx],new[0][j])<12
        origins=ordinary_origins(i,*new);assert origins,'No walkable ordinary public trip'
        print(room['feature'],f'{room["area"]:.2f} m², lawful non-park origins under 155m:',len(origins))
    old,new=(world(root/'world.bin') for root in (base,after))
    assert old[0]==new[0] and old[2]==new[2] and old[1]==new[1][:len(old[1])]
    additions=new[1][len(old[1]):];assert len(additions)==sum(len(r['sites']) for r in rooms)
    i=0
    for room in rooms:
        for point in room['sites']:
            kind,x,y,z,yaw,scale,variant=struct.unpack('<I5fB',additions[i]);i+=1
            assert kind==26 and variant==(8 if room['feature']=='fountain' else 2) and math.dist([x,z],point)<.002
            assert abs(y-.13)<.002 and scale==1
    ta,tb=(terrain(root/'terrain.plan') for root in (base,after));assert ta[:4]==tb[:4]
    dirty={i for i,(before,now) in enumerate(zip(ta[4],tb[4])) if before!=now}
    ox,oz,columns,_,_=ta;cover=set()
    for r in rooms:
        for x,z in [*r['pad'],r['entry']]:
            cover.add(((int(z)-oz)//100)*columns+(int(x)-ox)//100)
    assert dirty==cover and len(dirty)==1,(dirty,cover)
    tile=next(iter(dirty))
    pre,post=(tile_triangles(zlib.decompress(t[4][tile],-15)) for t in (ta,tb))
    print('Packed pre-render ground triangles:',pre,'->',post,'delta',post-pre)
    total=0
    for f in base.iterdir():
        if f.is_file() and (after/f.name).is_file():
            delta=(after/f.name).stat().st_size-f.stat().st_size
            total+=delta
            if delta:print(f.name,f'{delta:+d} bytes')
    art=Path(__file__).resolve().parents[3]/'games/harbor-district/data/street-props'
    costs=[tris(art/name) for name in ('parkFountain.hprop','stonePlanter.hprop','stonePlanter.hprop')]
    print('PASS: unchanged old PWN/VIL records; only two new public leaves, one changed ground tile. New instances near/far triangles:',
          [sum(q) for q in zip(*costs)],f'packed folder delta {total:+d} bytes.')
if __name__=='__main__':main(*map(Path,sys.argv[1:]))
