"""Physical, original signed-mouth waiting points for preventive queue merge.

No new route, staging point or gate is authored. An ordinary walker may
wait at its already reached original directional-lane endpoint only if
that existing point is dry public ground and clear of every real signed
lane sleeve at that mouth (including the original centreline fallback).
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


def sleeves(xy,v,b,w,flags,walks):
    # The same actual crossing samples and constant lateral offset used by
    # native geometryFrom. Include both original directional lanes and
    # the lawful original centreline fallback. Protect only the existing
    # local approach radius at this physical endpoint.
    line=np.asarray(walks[w][:len(walks[w])//2+1],dtype=np.float64)
    if np.linalg.norm(line[-1]-xy[v])<np.linalg.norm(line[0]-xy[v]):line=line[::-1]
    d=xy[b]-xy[v];d=d/np.linalg.norm(d);side=np.array([-d[1],d[0]])
    segment=[line[0]];remain=2.35
    for a,c in zip(line,line[1:]):
        length=np.linalg.norm(c-a)
        if length<=.00001:continue
        if length<=remain:
            segment.append(c);remain-=length
            if remain<=.00001:break
        else:
            segment.append(a+(c-a)*(remain/length));break
    offsets=[0]+([.68]if flags&1 else [])+([-.68]if flags&2 else [])
    return [geo.LineString(np.asarray(segment)+side*o)for o in offsets] if len(segment)>1 else []

def certify(xy,adjacency,signed,walks,safe,obstacles):
    result=[]
    for v,neighbors in sorted(adjacency.items()):
        curbs=sorted((b,w,f)for b,(w,f)in neighbors.items()if w in signed)
        if not curbs:continue
        protected=[line for b,(w,f) in neighbors.items() if w>=0 for line in sleeves(xy,v,b,w,f,walks)]
        if not protected:continue
        for a,(w,f)in sorted(neighbors.items()):
            if w>=0:continue
            u=offset(xy,a,v,adjacency[a][v])
            if u is None:continue
            q=geo.Point(xy[v]+u)
            if not safe.covers(q) or obstacles.query(q,predicate='dwithin',distance=.38).size:continue
            if min(q.distance(line)for line in protected)<.661:continue
            result.extend((v,a,w)for _,w,_ in curbs)
    return sorted(set(result))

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
    region=geo.union_all([geo.Point(xy[i]).buffer(4.0)for i in nodes])
    safe,obstacles=physical(root,fleet,source_solids,elevation,region)
    rows=certify(xy,adjacency,signed,routes['walks'],safe,obstacles)
    if rows:
        payload=b''.join(struct.pack('<III',*row)for row in rows)
        comp=zlib.compressobj(9,zlib.DEFLATED,-15)
        data['signedMergeHolds']=dict(version=1,sourceStamp=stamp(raw),laneStamp=lane_stamp(data),count=len(rows),packed=base64.b64encode(comp.compress(payload)+comp.flush()).decode())
        path.write_text(json.dumps(routes,ensure_ascii=False)+'\n')
    print('Native already-authored signed-lane dry merge hold permissions:',len(rows),'no new position/route',flush=True)
    return rows
