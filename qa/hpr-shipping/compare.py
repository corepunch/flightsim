import json,sys,math,pathlib
from collections import Counter
r=pathlib.Path(sys.argv[1])
def read(k,f):return json.loads((r/k/f).read_text())
ref=read('source','picks.json')
def device(k):return read(k,'mounted.json')['deviceAllocated']-read(k,'before.json')['deviceAllocated']
print('source actual whole-device increase',device('source'),'allocator buckets count/requested/physical',read('source','mounted.json')['families'])
passed=[]
for kind in ['packed']:
 if not (r/kind/'picks.json').exists():
  print(kind,'failed inside native process, unsupported; see log');continue
 cmp=read(kind,'picks.json');assert cmp.keys()==ref.keys();hits=missing=identity=0;worstp=worstn=worstu=0
 for name in ref:
  assert len(cmp[name])==len(ref[name])
  for a,b in zip(ref[name],cmp[name]):
   assert a is not None and len(a)==11
   if b is None:missing+=1;continue
   hits+=1;identity+=a[:2]!=b[:2];worstp=max(worstp,math.dist(a[2:5],b[2:5]));worstn=max(worstn,math.dist(a[6:9],b[6:9]));worstu=max(worstu,math.dist(a[9:],b[9:]))
 print(kind,'real material triangle hits',hits,'missing',missing,'face changes',identity,'worst position / normal / UV',worstp,worstn,worstu)
 assert hits+missing==455
 looks=[]
 for mode in ('ambient','sun','mask'):
  suffix='' if mode=='ambient' else '-'+mode
  a=(r/('source'+suffix)/'frame.bgra').read_bytes();b=(r/(kind+suffix)/'frame.bgra').read_bytes();assert len(a)==len(b)==960*720*4
  delta=Counter(abs(x-y) for x,y in zip(a,b));rms=(sum(x*x*n for x,n in delta.items())/len(a))**.5
  if mode=='mask':
   maskA=bytes(x>127 for x in a[::4]);maskB=bytes(x>127 for x in b[::4])
   area=sum(maskA);outline=sum(x!=y for x,y in zip(maskA,maskB));assert 12000<area<200000,(area,'must be a real black/white silhouette of the mounted stock gallery')
   print(kind,mode,'mask coverage',area,'different pixels',outline);looks.append(outline==0)
  else:
   if mode=='sun':
    ambient=(r/'source'/'frame.bgra').read_bytes();changed=sum(abs(x-y)>6 for x,y in zip(a,ambient));print('original directional control visibly changes',changed,'components');assert changed>1500
   print(kind,mode,'original lit RMSE',rms,'peak',max(delta));looks.append(rms<=1)
 dev=device(kind);print(kind,'actual device increase',dev,'saving',device('source')-dev,'tracked physicals',read(kind,'mounted.json')['families'])
 if hits==455 and not missing and not identity and worstp<=1e-6 and worstn<=1e-5 and worstu<=.001 and all(looks) and dev<device('source'): passed.append(kind)
assert passed==['packed'],'No layout satisfies true surface queries, pictures AND measured memory simultaneously'
print('QUALIFIED',passed,'in actual production HPR reader/native scene; city total is not an isolated-prop metric')
