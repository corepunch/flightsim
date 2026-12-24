#!/usr/bin/env python3
"""Portable mirror of native PWN1 reader structural and physical route checks."""
import argparse,json,zlib,base64,struct,math,collections
from pathlib import Path
import numpy as np
ROOT=Path(__file__).resolve().parents[3]
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('--map',type=Path,default=ROOT/'games/harbor-district/data/maps/smena')
parser.add_argument('--plan',type=Path,default=ROOT/'games/harbor-district/maps/Smena.json')
args=parser.parse_args();p=args.map
half=json.loads(args.plan.read_text())['sizeMeters']/2
r=json.load(open(p/'routes.json'));g=r['pedestrians'];encoded=g['packed']
assert len(encoded)<=16*1024*1024
compressed=base64.b64decode(encoded);b=zlib.decompress(compressed,-15);magic,n,e,k=struct.unpack_from('<4sIII',b)
assert magic==b'PWN1' and 0<n<=200000 and 0<e<=1000000 and k<=200000 and len(b)==16+8*n+13*e+5*k
xy=np.frombuffer(b,dtype='<f4',count=2*n,offset=16).reshape(-1,2).copy()
assert np.isfinite(xy).all() and (np.abs(xy)<=half).all()
o=16+8*n;parent=list(range(n));seen=set();min_edge=math.inf;max_edge=0;bad=[];crossings=0
def root(a):
 while parent[a]!=a:parent[a]=parent[parent[a]];a=parent[a]
 return a
for i in range(e):
 a,c,w,lanes=struct.unpack_from('<IIiB',b,o);o+=13
 assert 0<=a<n and 0<=c<n and a!=c and -1<=w<len(r['walks']) and lanes<=3
 assert (min(a,c),max(a,c)) not in seen;seen.add((min(a,c),max(a,c)))
 if w>=0:
  path=r['walks'][w];end=len(path)//2;assert end>=1
  u=np.array(path[0]);v=np.array(path[end])
  distance=min(np.linalg.norm(u-xy[a])+np.linalg.norm(v-xy[c]),np.linalg.norm(v-xy[a])+np.linalg.norm(u-xy[c]))
  if distance>.4:bad.append(('crossing',i,a,c,w,float(distance)))
  crossings+=1
 else:
  d=float(np.linalg.norm(xy[a]-xy[c]));min_edge=min(min_edge,d);max_edge=max(max_edge,d)
  if not .015<=d<=26:bad.append(('ordinary',i,a,c,d))
 x,y=root(a),root(c)
 if x!=y:parent[y]=x
counts=collections.Counter()
for i in range(k):
 a,t=struct.unpack_from('<IB',b,o);o+=5
 assert 0<=a<n and 0<=t<5;counts[t]+=1
assert o==len(b)
print('nodes',n,'edges',e,'places',k,'components',collections.Counter(root(i) for i in range(n)).most_common(5),'typed',dict(counts))
print('raw bytes',len(b),'deflate bytes',len(compressed),'base64 chars',len(encoded),'ordinary min/max',min_edge,max_edge,'crossing count',crossings,'invalid',len(bad))
if bad:print('invalid samples',bad[:10])
assert not bad
print('PASS: native PWN1 edge/point/range/crossing reader constraints')
