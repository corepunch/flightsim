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
# Preserve separate genuine stock A/A and candidate B/B raw images, and use
# a distinct QA-only certified presentation order for a deterministic causal
# comparison. All views have authored Q3 data, default AA/shadows/exposure and
# original unmarked camera/time. No production renderer behavior is modified.
def rgba(path):
 a=np.asarray(Image.open(path).convert('RGBA'));assert a.shape==(720,1280,4) and np.ptp(a[:,:,:3])>=10;return a
raw={};stable={};receipt=None
for side,rep in [(s,r)for r in range(6)for s in (('stock','slots') if r%2==0 else ('slots','stock'))]:
 out=T/f'game-{side}-{rep}';env={**baseenv,**({'BSP_STOCK_Q3_NAME':'1'}if side=='stock'else {})}
 subprocess.run([exe,'games/driftline/tests/departure-gallery-route.json',str(out)],env=env,check=True)
 state=json.loads((out/'native.json').read_bytes());assert state['moveGoals']==9 and len(state['camera'])==2
 if receipt is None:receipt=state
 assert receipt==state
 for i in range(2):
  key=(i,side,rep)
  raw[key]=out/f'environment-{i:02}.png';stable[key]=out/f'stable-{i:02}.png'
  restored=rgba(out/f'restored-{i:02}.png')
  assert np.array_equal(restored,rgba(raw[key])),('restoring opaque order changed the same untouched game image',key)
vout={}
for i in range(2):
 aa=[raw[(i,'stock',r)]for r in range(6)];bb=[raw[(i,'slots',r)]for r in range(6)]
 cs=[a for (k,*_),a in stable.items()if k==i]
 assert len(cs)==12
 ref=rgba(cs[0]);canonicalMax=0
 for path in cs[1:]:canonicalMax=max(canonicalMax,int(np.abs(rgba(path).astype(np.int16)-ref).max()))
 ref=rgba(aa[0]);different=np.zeros(ref.shape[:2],dtype=bool)
 for path in (aa+bb)[1:]:different|=np.any(rgba(path)!=ref,axis=2)
 xy=np.argwhere(different);pts=lambda p:rgba(p)[xy[:,0],xy[:,1]]
 sampleA=[pts(p)for p in aa];sampleB=[pts(p)for p in bb]
 novel=np.zeros(len(xy),dtype=bool)
 for b in sampleB:
  exact=np.zeros_like(novel)
  for a in sampleA:exact|=np.all(a==b,axis=1)
  novel|=~exact
 allpairs=lambda xs: [int(np.abs(a.astype(np.int16)-b.astype(np.int16)).max(initial=0))for a,b in itertools.combinations(xs,2)]
 note={'freshDefaultStockMaxAcrossReps':max(allpairs(sampleA)),'freshDefaultCandidateMaxAcrossReps':max(allpairs(sampleB)),
       'defaultIndependentAllPairsAllExactlyEqual':not different.any().item(),'defaultVariableCoordinates':np.argwhere(different)[:,::-1].tolist(),
       'candidateUnseenStockTuplesCoordinates':xy[novel,::-1].tolist(),'canonicalAllFreshMax':canonicalMax,
       'canonicalWholeFrames':len(cs),'restoredWholeFrameMatches':len(cs)}
 print('ORDER CONTROL camera',i,note,flush=True);vout[i]=note
(T/'report.json').write_text(json.dumps({'actualMaps':summary,'nameCases':{k:v[1]for k,v in names.items()},'nativeRoute':receipt,'exactOrderControl':vout},indent=1))
# Retain every original camera image by digest and manifest without uploading
# dozens of redundant PNG copies (no image recode or synthetic evidence).
files=T/'frames';files.mkdir(exist_ok=True);manifest={}
for path in sorted(T.glob('game-*/*.png')):
 data=path.read_bytes();sha=hashlib.sha256(data).hexdigest();dest=files/(sha+'.png')
 if not dest.exists():dest.write_bytes(data)
 else:assert dest.read_bytes()==data
 manifest[str(path.relative_to(T))]=sha
 path.unlink()
(T/'frame-manifest.json').write_text(json.dumps(manifest,indent=1))
assert all(x['canonicalAllFreshMax']==0 and not x['candidateUnseenStockTuplesCoordinates'] for x in vout.values()),vout
