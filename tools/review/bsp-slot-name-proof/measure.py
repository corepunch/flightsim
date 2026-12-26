from pathlib import Path
import numpy as np,sys,json,struct,itertools,subprocess,hashlib,os,statistics
from PIL import Image
T=Path('slot-review').resolve();T.mkdir(exist_ok=True)
exe=str(Path(sys.argv[1]).resolve());app=Path(exe).parents[2]
assert (app/'Contents/Resources/games/driftline/maps/drift.bsp').is_file()
subprocess.run(['codesign','-fs','-',str(app)],check=True);subprocess.run(['codesign','--verify','--deep','--strict',str(app)],check=True)
baseenv={k:v for k,v in os.environ.items()if k not in('BSP_NO_HASH','BSP_STOCK_Q3_NAME')}
maps=sorted([*Path('games/driftline/maps').glob('*.bsp'),*Path('games/signal-breach/environment').glob('*/*.bsp'),*Path('games/harbor-district/data/interiors').glob('*/*.bsp')])
maps=[m for m in maps if m.read_bytes()[:8]==b'IBSP'+struct.pack('<i',46)]
# This frozen production main has 6 Driftline, 5 Signal, 2 Harbor IBSP-v46 maps.
# Two experimental Signal maps in the separate local art workspace are not on this SHA.
expected={'cinder','drift','freeport','helix','ship','sluice','lobby','nave','cold-return','flooded-maintenance','freight-transfer','perihelion-relay','thermal-plant'}
assert len(maps)==len(expected) and {m.stem for m in maps}==expected,maps
def census(d):
 l=struct.unpack_from('<34i',d,8)
 def seg(i):return memoryview(d)[l[2*i]:l[2*i]+l[2*i+1]]
 tex=seg(1);mdl=seg(7);f=seg(13)
 mats=[(bytes(tex[p:p+64]).split(b'\0')[0],struct.unpack_from('<i',tex,p+64)[0])for p in range(0,len(tex),72)]
 start,count=struct.unpack_from('<2i',mdl,24);used=[]
 for i in range(start,start+count):
  mat,effect,typ=struct.unpack_from('<3i',f,i*104)
  if typ in(1,2,3)and not mats[mat][1]&(4|128):used.append(mat)
 return l, mats, used
def fire(path,side,key,omit='',digest=False):
 env={**baseenv,**({'BSP_NO_HASH':'1'}if not digest else {}),**({'BSP_STOCK_Q3_NAME':'1'}if side=='stock'else {})}
 dest=T/(key+'.json');p=subprocess.run([exe,'--map',str(path),str(dest),omit],env=env,capture_output=True,timeout=60)
 assert p.returncode==0,(key,p.returncode,p.stderr[-1800:])
 return json.loads(dest.read_bytes())
def named(j): return j['ok'],j['calls'],j.get('nativeOutput')
summary={}
for m in maps:
 data=m.read_bytes();l,material,use=census(data);actual=list(dict.fromkeys(material[k][0].decode('ascii') for k in use))
 rows=[];ref=None
 for rep in range(3):
  b={}
  for side in (('stock','slots')if rep%2==0 else('slots','stock')):
   j=fire(m,side,f'{m.stem}-{side}-{rep}',digest=not rep)
   assert j['ok'] and j['calls']==actual,(m,side,j['calls'][:8],actual[:8])
   if rep==0:
    if ref is None:ref=j['nativeOutput']
    assert ref==j['nativeOutput']
   b[side]=j
  rows.append(b)
 def median(side):
  q=[r[side]for r in rows];K=lambda fn:round(statistics.median(fn(v)for v in q),3)
  return [K(lambda a:a['cpuMs']),K(lambda a:a['elapsedMs']),K(lambda a:a['hot'][1]/1e6),K(lambda a:(a['hot'][0]-a['before'][0])/1e6),K(lambda a:(a['hot'][2]-a['before'][2])/1e6),K(lambda a:(a['retained'][2]-a['before'][2])/1e6)]
 summary[str(m)]={'validationsSource':len(use),'validationsSlots':len(set(use)),'match':ref,'sha256':hashlib.sha256(data).hexdigest(),
   'metrics':['load CPU ms','load elapsed ms','lifetime maximum physical MB through load','physical delta at return MB','malloc delta at return MB','malloc delta after draining parse pool MB'],
   'medianStock':median('stock'),'medianSlots':median('slots')}
 print('REAL Q3',m,summary[str(m)],flush=True)
# Use ordinary map copies for edge cases. They never enter either shipping tree.
m=Path('games/driftline/maps/ship.bsp');orig=m.read_bytes();l,mats,used=census(orig);off,n=l[2:4];idx,other=list(dict.fromkeys(used))[:2];at=off+idx*72;names={}
for label,value in [('empty',b''),('absolute',b'/invalid'),('parent',b'textures/../invalid'),('nonascii',bytes([255,254]))]:
 d=bytearray(orig);d[at:at+64]=value.ljust(64,b'\0');# The stock Cocoa ASCII initializer accepts this extended pair on the hosted arm64 runtime.
 # Assert this actual pre-existing result AND exact callbacks/geometry, not an assumed strict-ASCII policy.
 names[label]=(d,label=='nonascii','')
d=bytearray(orig);d[at:at+64]=b'/invalid'.ljust(64,b'\0');struct.pack_into('<i',d,at+64,mats[idx][1]|128);names['nodraw-invalid']=(d,True,'')
d=bytearray(orig);d.extend(b'\0'*(-len(d)%4));p=len(d);d.extend(orig[off:off+n]);d.extend(b'/never-visited'.ljust(64,b'\0')+struct.pack('<2i',0,0));struct.pack_into('<2i',d,16,p,n+72);names['unused-invalid']=(d,True,'')
d=bytearray(orig);d[off+other*72:off+other*72+64]=d[at:at+64];names['duplicate-name-slots']=(d,True,'')
names['omitted-by-resolver']=(orig,True,mats[idx][0].decode())
for label,(d,ok,omit)in names.items():
 p=T/(label+'.fixture.bsp');p.write_bytes(d);a=fire(p,'stock','fixture-'+label+'-stock',omit,True);b=fire(p,'slots','fixture-'+label+'-slots',omit,True)
 assert a['ok']==ok and named(a)==named(b),(label,a['ok'],b['ok'])
 print('VALIDATION',label,'accepted' if ok else 'rejected','same resolver calls and geometry',len(a['calls']),flush=True)
 p.unlink()
# Real two viewpoints, unchanged physical movement, exact packaged release public materials.
screens={};receipt=None
for side,rep in [('stock',0),('slots',0),('slots',1),('stock',1)]:
 out=T/f'game-{side}-{rep}';env={**baseenv,**({'BSP_STOCK_Q3_NAME':'1'}if side=='stock'else {})}
 subprocess.run([exe,'games/driftline/tests/departure-gallery-route.json',str(out)],env=env,check=True)
 state=json.loads((out/'native.json').read_bytes());assert state['moveGoals']==9 and len(state['camera'])==2
 if receipt is None:receipt=state
 assert receipt==state
 screens[(side,rep)]=[np.asarray(Image.open(p).convert('RGBA'))for p in sorted(out.glob('*.png'))];assert len(screens[(side,rep)])==2
 assert all(a.shape==(720,1280,4) and np.ptp(a[:,:,:3])>=10 for a in screens[(side,rep)])
vis=[]
for ka,kb in itertools.combinations(screens,2):
 for i,(a,b)in enumerate(zip(screens[ka],screens[kb])):
  v=np.abs(a.astype(np.int16)-b.astype(np.int16)).max(2);vis.append({'runs':[ka,kb],'view':i,'different':int(np.count_nonzero(v)),'max':int(v.max()),'p99':float(np.percentile(v,99))})
print('Actual 1280x720 complete native room frames',vis,flush=True)
(T/'report.json').write_text(json.dumps({'actualMaps':summary,'invalidResults':{k:v[1]for k,v in names.items()},'nativeRoute':receipt,'comparisons':vis},indent=1))
assert all(v['max']==0 for v in vis),'original or candidate native gameplay images differ'
