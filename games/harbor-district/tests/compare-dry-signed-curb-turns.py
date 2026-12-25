"""Exact source/street preservation for signed-curb dry turn permission."""
import base64,zlib,hashlib,struct,sys,math,json
from pathlib import Path
from city.traffic.dry_turns import graph,connector,lane_stamp
from city.traffic.compact_walks import stamp
old,new=map(Path,sys.argv[1:])
a=json.loads((old/'routes.json').read_text());b=json.loads((new/'routes.json').read_text())
d=b['pedestrians'].pop('dryTurns')
assert a==b,'A direct curb connector never changes an existing graph lane, crossing, signal, route, address or trip'
raw,xy,adj=graph(b['pedestrians'])
assert d['version']==1 and d['sourceStamp']==stamp(raw) and d['laneStamp']==lane_stamp(b['pedestrians'])
packed=zlib.decompress(base64.b64decode(d['packed']),-15);rows=list(struct.iter_unpack('<III',packed))
assert len(rows)==d['count'] and rows==sorted(set(rows)) and rows
allowed={int(w)for row in b['signals']for w in row.get('walks',())}-set(b['pedestrians'].get('reservedWalks',()))
rowset=set(rows);worst=math.inf;oldlen=newlen=0
for v,u,w in rows:
    assert v!=u and v!=w and u!=w and (v,w,u) in rowset
    i,j=adj[u][v][0],adj[v][w][0]
    assert (i<0 and j in allowed) or (j<0 and i in allowed)
    p=connector(xy,adj,u,v,w);q=connector(xy,adj,w,v,u)
    assert p is not None and q is not None
    gap=p.distance(q);assert gap>=.661;worst=min(worst,gap)
    oldlen+=math.dist(p.coords[0],xy[v])+math.dist(p.coords[-1],xy[v]);newlen+=p.length
print('EXACT PWN1',hashlib.sha256(raw).hexdigest(),'unchanged',len(xy),len(rows),'directed signed curb joins; distinct opposing minimum',round(worst,4),'old center legs',round(oldlen,2),'direct',round(newlen,2))
print('PACKED OPTIONAL BYTES',len(packed),len(d['packed']))
for name in ['world.bin','traffic.bin','terrain.plan','buildings.bin','activity.json','layout.json']:
    a=(old/name).read_bytes();b=(new/name).read_bytes();assert a==b,name
    print(name,hashlib.sha256(a).hexdigest(),'unchanged')
