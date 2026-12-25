"""Only actual local physical recovery permissions may differ."""
import struct,hashlib,base64,zlib,json,sys,math
from pathlib import Path
old,new=map(Path,sys.argv[1:])
a=json.loads((old/'routes.json').read_text());b=json.loads((new/'routes.json').read_text())
d=b['pedestrians'].pop('approachRooms')
assert a==b,'a local recovery room never alters an original route, address, gate or planned trip'
raw=zlib.decompress(base64.b64decode(b['pedestrians']['packed']),-15)
magic,n,e,p=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
stamp=2166136261
for byte in raw:stamp=((stamp^byte)*16777619)&0xffffffff
assert d['sourceStamp']==stamp and d['version']==1
xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]))
signed={int(w) for row in b['signals'] for w in row['walks']}-set(b['pedestrians'].get('reservedWalks',()))
edges=list(struct.iter_unpack('<IIiB',raw[16+8*n:16+8*n+13*e]))
from collections import defaultdict
signed_at=defaultdict(set);adjacent=set()
for u,v,w,f in edges:
    if w in signed:signed_at[u].add(w);signed_at[v].add(w)
    if w<0 and f:adjacent.add((u,v));adjacent.add((v,u))
public=n-len(b['pedestrians'].get('busQueuePads',[]))
rows=d['rows'];assert rows and [q[0] for q in rows]==sorted({q[0] for q in rows})
for i,endpoint,w,rooms in rows:
    assert i<public and endpoint<public and (i,endpoint) in adjacent and w in signed_at[endpoint] and math.dist(xy[i],xy[endpoint])<=4.001
    assert 1<=len(rooms)<=4 and max(r for x,z,r in rooms)>=1.34
    assert math.dist(rooms[0][:2],xy[i])<.002
    for j,(x,z,r) in enumerate(rooms):
        assert .34<=r<=2.35 and math.dist((x,z),xy[i])<=2.352
        if j:assert any(math.dist((x,z),c[:2])<=r+c[2]-.119 for c in rooms[:j])
print('EXACT PWN1',hashlib.sha256(raw).hexdigest(),'unchanged',n,e,'signed sites',len(rows),'connected physical rooms',sum(len(q[3])for q in rows))
print('ACTUAL NEAR CORRIDORS',[(i,xy[i],endpoint,w,q) for i,endpoint,w,q in rows if 815<xy[i][0]<825])
for name in ['world.bin','traffic.bin','terrain.plan','buildings.bin','activity.json']:
    a=(old/name).read_bytes();b=(new/name).read_bytes();assert a==b,name
    print(name,hashlib.sha256(a).hexdigest(),'unchanged')
