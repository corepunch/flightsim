"""Exact physical existing-waypoint signed merge permission preservation."""
import base64,zlib,hashlib,struct,sys,math,json
from pathlib import Path
import shapely as geo
from city.traffic.signed_holds import graph,offset,sleeves,lane_stamp
from city.traffic.compact_walks import stamp
old,new=map(Path,sys.argv[1:])
a=json.loads((old/'routes.json').read_text());b=json.loads((new/'routes.json').read_text())
d=b['pedestrians'].pop('signedMergeHolds')
assert a==b,'A dry queue hold is never an altered graph node, direction, signal, route, address or trip'
raw,xy,adj=graph(b['pedestrians'])
assert d['version']==1 and d['sourceStamp']==stamp(raw) and d['laneStamp']==lane_stamp(b['pedestrians'])
packed=zlib.decompress(base64.b64decode(d['packed']),-15);rows=list(struct.iter_unpack('<III',packed))
assert len(rows)==d['count'] and rows==sorted(set(rows)) and rows
allowed={int(w)for row in b['signals']for w in row.get('walks',())}-set(b['pedestrians'].get('reservedWalks',()))
minimum=math.inf
for v,u,w in rows:
    assert v!=u and adj[u][v][0]<0 and w in allowed and any(ww==w for ww,f in adj[v].values())
    q=geo.Point(xy[v]+offset(xy,u,v,adj[u][v]))
    protected=[p for j,(ww,f)in adj[v].items()if ww>=0 for p in sleeves(xy,v,j,ww,f,b['walks'])]
    gap=min(q.distance(p)for p in protected);assert gap>=.661;minimum=min(minimum,gap)
print('EXACT PWN1',hashlib.sha256(raw).hexdigest(),'unchanged',len(xy),len(rows),'real original dry signed merge hold permissions; both lane sleeves and center fallback min',round(minimum,4))
print('PACKED OPTIONAL BYTES',len(packed),len(d['packed']))
for name in ['world.bin','traffic.bin','terrain.plan','buildings.bin','activity.json','layout.json']:
    a=(old/name).read_bytes();b=(new/name).read_bytes();assert a==b,name
    print(name,hashlib.sha256(a).hexdigest(),'unchanged')
