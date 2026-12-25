"""Direct joins between the two already-authorized lanes at a signed curb.

The previous route corner always went through the shared graph point; even
almost parallel lane endpoints 3cm apart went 1.36m into the middle and
back. Preserve graph, directions, actual crossing starts/ends and gate,
but certify a short dry connector where the opposite directional stream
has its own separate, physically supported connector as well.
"""
import base64,json,math,struct,zlib
from collections import defaultdict
from pathlib import Path
import numpy as np
import shapely as geo
from city.traffic.compact_walks import stamp
from city.traffic.dry_footway import physical

def reversed_flags(f):
    return ((f&1)<<1)|((f&2)>>1)|((f&4)<<1)|((f&8)>>1)

def lane_stamp(data):
    compact=data.get('compactWalks')
    return stamp(base64.b64decode(compact['bits']) if compact else b'')

def graph(data):
    raw=zlib.decompress(base64.b64decode(data['packed']),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',raw);off=16+8*n
    if magic!=b'PWN1' or len(raw)!=off+13*e+5*places:raise ValueError('Invalid native signed footway packet')
    xy=np.asarray(list(struct.iter_unpack('<ff',raw[16:off])),dtype=np.float64)
    public=n-len(data.get('busQueuePads',()))
    compact=data.get('compactWalks')
    bits=base64.b64decode(compact['bits']) if compact else None
    if compact and (compact.get('version')!=1 or compact.get('sourceStamp')!=stamp(raw) or compact.get('edgeCount')!=e or len(bits)!=(e+3)//4):
        raise ValueError('Stale compact lane permissions')
    adjacency=defaultdict(dict)
    for k,(a,b,w,flags) in enumerate(struct.iter_unpack('<IIiB',raw[off:off+13*e])):
        if max(a,b)>=public:continue
        f=flags|((bits[k//4]>>(2*(k%4))&3)<<2) if bits else flags
        adjacency[a][b]=(w,f);adjacency[b][a]=(w,reversed_flags(f))
    return raw,xy,adjacency

def offset(xy,a,b,edge):
    w,f=edge;width=.68 if f&1 else .60 if w<0 and f&4 else 0
    d=xy[b]-xy[a];length=np.linalg.norm(d)
    if not width or length<=.015:return None
    return np.array([-d[1],d[0]])*(width/length)

def connector(xy,adjacency,a,v,b):
    incoming=offset(xy,a,v,adjacency[a][v]);outgoing=offset(xy,v,b,adjacency[v][b])
    if incoming is None or outgoing is None:return None
    start=xy[v]+incoming;end=xy[v]+outgoing
    if math.dist(start,end)<=.025:return None
    return geo.LineString([start,end])

def certify(xy,adjacency,signed,safe,obstacles):
    result=[]
    for v,neighbors in sorted(adjacency.items()):
        curbs=sorted(b for b,(w,f)in neighbors.items()if w in signed)
        if not curbs:continue
        ordinary=sorted(a for a,(w,f)in neighbors.items()if w<0)
        for a in ordinary:
            for b in curbs:
                # The two paths are original directed lanes, not extra
                # routes. Both must have nonzero lane offsets and a real
                # body-wide gap with no new shared-center conflict.
                one=connector(xy,adjacency,a,v,b);two=connector(xy,adjacency,b,v,a)
                if one is None or two is None or one.distance(two)<.661:continue
                if not safe.covers(one) or not safe.covers(two):continue
                if obstacles.query(one,predicate='dwithin',distance=.38).size or obstacles.query(two,predicate='dwithin',distance=.38).size:continue
                result.extend(((v,a,b),(v,b,a)))
    return sorted(result)

def fit_final(root,fleet,source_solids,elevation):
    root=Path(root);path=root/'routes.json';routes=json.loads(path.read_text())
    with (root/'world.bin').open('rb') as physical_packet:
        if physical_packet.read(4)!=b'VIL8':return []
    data=routes.get('pedestrians')
    if not data:return []
    raw,xy,adjacency=graph(data)
    signed={int(w) for row in routes['signals'] for w in row.get('walks',())}-set(data.get('reservedWalks',()))
    nodes=[v for v,neighbors in adjacency.items()if any(w in signed for w,f in neighbors.values())]
    if not nodes:return []
    region=geo.union_all([geo.Point(xy[i]).buffer(2.5)for i in nodes])
    safe,obstacles=physical(root,fleet,source_solids,elevation,region)
    rows=certify(xy,adjacency,signed,safe,obstacles)
    if rows:
        payload=b''.join(struct.pack('<III',*row)for row in rows)
        comp=zlib.compressobj(9,zlib.DEFLATED,-15)
        data['dryTurns']=dict(version=1,sourceStamp=stamp(raw),laneStamp=lane_stamp(data),count=len(rows),packed=base64.b64encode(comp.compress(payload)+comp.flush()).decode())
        path.write_text(json.dumps(routes,ensure_ascii=False)+'\n')
    print('Native direct signed curb lane connectors:',len(rows),'directed; no graph changes',flush=True)
    return rows
