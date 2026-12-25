"""Validate one append-only public visitor extension independently of
private bus pads. It is a connected rooted forest of actual public leisure
paths, not a second resident population or a through-route shortcut.
"""
import struct
from collections import defaultdict
from city.traffic.compact_walks import stamp

def origin_limit(payload,sidecar,public):
    if sidecar is None:return public
    if not isinstance(sidecar,dict) or sidecar.get('version')!=1 or sidecar.get('sourceStamp')!=stamp(payload):
        raise ValueError('Stale visitor-only path extension')
    first,end=sidecar.get('first'),sidecar.get('end')
    if type(first)is not int or type(end)is not int or not 0<first<end==public or end-first>512:
        raise ValueError('Invalid visitor-only origin limit')
    magic,n,e,places=struct.unpack_from('<4sIII',payload);off=16+8*n
    if magic!=b'PWN1' or not public<=n or len(payload)!=off+13*e+5*places:raise ValueError('Invalid public visitor graph')
    neighbors=defaultdict(list);root_links=defaultdict(list);old_degree=defaultdict(int);old_cross=set()
    for a,b,w,flags in struct.iter_unpack('<IIiB',payload[off:off+13*e]):
        if a<first and b<first:
            old_degree[a]+=1;old_degree[b]+=1
            if w>=0:old_cross.update((a,b))
        if not (first<=a<end or first<=b<end):continue
        if w!=-1 or a>=end or b>=end or a==b:raise ValueError('Visitor extension may only use original ordinary dry entrance')
        for x,y in ((a,b),(b,a)):
            if x>=first:
                if y>=first:neighbors[x].append(y)
                else:root_links[x].append(y)
    if any(old_degree[root]<2 or root in old_cross for roots in root_links.values() for root in roots):raise ValueError('Visitor extension must join a genuine ordinary public through-node')
    visits=set()
    for i,k in struct.iter_unpack('<IB',payload[off+13*e:]):
        if not first<=i<end:continue
        if k not in (1,3) or i in visits or len(neighbors[i])+len(root_links[i])!=1:raise ValueError('Visitor-only destinations must be ordinary shop/leisure leaves')
        visits.add(i)
    seen=set()
    for start in range(first,end):
        if start in seen:continue
        queue=[start];seen.add(start);edges=0;roots=0
        for node in queue:
            edges+=len(neighbors[node]);roots+=len(root_links[node])
            for new in neighbors[node]:
                if new not in seen:queue.append(new);seen.add(new)
        if roots!=1 or edges!=2*(len(queue)-1) or not any(i in visits for i in queue):raise ValueError('Visitor tail must be a rooted visit tree, not a shortcut or isolated stop')
    return first

def pack(graph,payload):
    row=graph.get('visitOnly')
    if row is None:return None
    data=dict(version=1,first=row['first'],end=row['end'],sourceStamp=stamp(payload))
    origin_limit(payload,data,row['end'])
    return data
