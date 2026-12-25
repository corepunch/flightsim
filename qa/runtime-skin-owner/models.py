"""Generate new authored data in the real pack format. No game/donor assets."""
import hashlib,json,math,plistlib,struct,sys
from pathlib import Path
w=Path(sys.argv[1]); w.mkdir(parents=True,exist_ok=True)
h=lambda d:hashlib.sha256(d).hexdigest()
def write(name,obj):
 d=plistlib.dumps(obj,fmt=plistlib.FMT_BINARY,sort_keys=True);(w/name).write_bytes(d);return {'file':name,'sha256':h(d)}
bones,rings,sides=48,72,32
names=['bone_%02d'%i for i in range(bones)];parents=[-1]+list(range(bones-1))
def mat(y):return struct.pack('<16d',1,0,0,0,0,1,0,0,0,0,1,0,0,y,0,1)
bind=b''.join(mat(1.8*i/(bones-1))for i in range(bones));tags=bytearray(struct.pack('<4sHH',b'CPK1',bones,2))
for i in range(bones):tags.extend(struct.pack('<B7f',2,0,(1.8/(bones-1) if i else 0),0,0,0,0,1))
doc={'compactPoseBytes':bytes(tags),'authoredWorldSHA256':h(bind),'fps':20,'duration':.1,'loop':True}
clips={s:dict(doc,**({'distanceMetresPerCycle':dist,'stancePhase':0.,'contactPhases':[0.,.5]} if dist else {}))for s,dist in [('idle',0),('walk',1),('run',2)]}
pin=write('rig.plist',dict(privateLocalOnly=True,names=names,parents=parents,bindWorld=bind,animationCodec='offset-cpk1',sourceRigSHA256=h(bind),clips=clips));pin.update(family='fixture',sourceRigSHA256=h(bind))
profiles={};appearances={};expect={'sourceBytes':0,'compactBytes':0,'models':37,'bones':bones}
for m in range(37):
 name='model_%02d'%m; rows=bytearray();start=[];uv=bytearray();ix=bytearray()
 for ring in range(rings):
  for side in range(sides):
   t=ring/(rings-1);a=2*math.pi*side/sides;lo=math.floor(t*(bones-1));hi=min(bones-1,lo+1);mix=t*(bones-1)-lo;start.append(len(rows)//32);v=ring*sides+side
   radius=.18+.035*math.cos(5*t)+.001*m+.004*math.sin(3*a)
   for k,b,weight in [(0,lo,1-mix),(1,hi,mix)]:
    if k and (hi==lo or mix==0):continue
    rows.extend(struct.pack('<I7f',b,weight,radius*math.cos(a)+.002*k,1.8*(t-b/(bones-1)),radius*math.sin(a),(.82+.21*k)*math.cos(a),.12*math.cos(5*t),(.83+.13*k)*math.sin(a)))
   uv.extend(struct.pack('<2f',side/sides,t))
   if ring+1<rings:
    n=ring*sides+(side+1)%sides;ix.extend(struct.pack('<6I',v,v+sides,n,n,v+sides,n+sides))
 start.append(len(rows)//32);starts=struct.pack('<%dI'%len(start),*start);mesh=dict(privateLocalOnly=True,names=names,parents=parents,bindWorldSHA256=h(bind),vertexCount=rings*sides,triangleCount=len(ix)//12,starts=starts,records=bytes(rows),rawToScene=mat(0),uv=bytes(uv),elements=[dict(triangles=bytes(ix),color=[151,80+m,50])]);entry=write(name+'.plist',mesh);profiles[name]=dict(entry,rig='fixture',height=1.8);appearances[name]=dict(family='fixture',variants=[name])
 expect['sourceBytes']+=len(starts)+len(rows);expect['compactBytes']+=len(starts)+len(rows)//2+bones*28
for comparison,filename in [(True,'source.json'),(False,'runtime.json')]:
 manifest=dict(schema=3,privateLocalOnly=True,comparisonOnly=comparison,animationCodec='offset-cpk1',authoredSourceManifestSHA256=h(bind),rigs={'fixture':pin},profiles=profiles,appearances=appearances);(w/filename).write_text(json.dumps(manifest))
(w/'totals.json').write_text(json.dumps(expect));print(expect)
