import json,sys,math,pathlib
from collections import Counter
r=pathlib.Path(sys.argv[1])
def read(k,f):return json.loads((r/k/f).read_text())
ref=read('source','picks.json')
def device(k):return read(k,'mounted.json')['deviceAllocated']-read(k,'before.json')['deviceAllocated']
print('source actual whole-device increase',device('source'),'allocator buckets count/requested/physical',read('source','mounted.json')['families'])
passed=[]
for kind in ['halfuv','cpuuv']:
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
 for f in ('frame.bgra','lit-frame.bgra'):
  a=(r/'source'/f).read_bytes();b=(r/kind/f).read_bytes();assert len(a)==len(b)==960*720*4
  delta=Counter(abs(x-y) for x,y in zip(a,b));rms=(sum(x*x*n for x,n in delta.items())/len(a))**.5
  outline=sum((x!=0)!=(y!=0) for x,y in zip(a[3::4],b[3::4]))
  print(kind,f,'RMSE',rms,'different alpha coverage',outline,'largest component deviation',max(delta))
  assert 0<sum(x>0 for x in a[3::4])<len(a)//4,'need genuine transparent reference coverage'
  looks.append(outline==0 and rms<=1)
 dev=device(kind);print(kind,'actual device increase',dev,'saving',device('source')-dev,'tracked physicals',read(kind,'mounted.json')['families'])
 if hits==455 and not missing and not identity and worstp<=1e-6 and worstn<=1e-5 and worstu<=.001 and all(looks) and dev<device('source'): passed.append(kind)
assert passed,'No layout satisfies true surface queries, pictures AND measured memory simultaneously'
print('QUALIFIED',passed,'in isolated native prop renderer; full city not yet tested')
