import json,sys,pathlib,statistics,hashlib
root=pathlib.Path(sys.argv[1]);report={};passAll=True
for game in ('harbor','driftline'):
 d={};expected=36 if game=='harbor' else 28
 for mode in ('source','candidate'):
  series=[]
  for k in range(3):
   j=json.loads((root/f'{game}-{mode}{k}'/'receipt.json').read_text())
   assert j['actualNSImage']==(expected if mode=='source' else 0) and j['actualCGImage']==(0 if mode=='source' else expected)
   assert j['slots']==(374 if game=='harbor' else 308)
   series.append({stage:{space:j['stages'][stage][space]-j['stages']['empty'][space] for space in ('phys','heap','device')} for stage in ('loaded','drawn','settled')})
   if k:
    for n in range(4):assert (root/f'{game}-{mode}{k}'/f'{n}.bgra').read_bytes()==(root/f'{game}-{mode}0'/f'{n}.bgra').read_bytes(),'control/candidate exact repetition failed in fresh process'
  d[mode]=series
 v=[]
 for n in range(4):
  a=(root/f'{game}-source0'/f'{n}.bgra').read_bytes();b=(root/f'{game}-candidate0'/f'{n}.bgra').read_bytes()
  assert len(a)==len(b)==768*576*4
  histogram=[0]*256
  for x,y in zip(a,b):histogram[abs(x-y)]+=1
  lo=max(i for i,c in enumerate(histogram) if c)
  v.append(dict(max=lo,over1=sum(histogram[2:]),changed=len(a)-histogram[0],mean=sum(i*c for i,c in enumerate(histogram))/len(a),base=hashlib.sha256(a).hexdigest(),candidate=hashlib.sha256(b).hexdigest()))
  passAll &= lo<=1
 med={p:{space:int(statistics.median(v['settled'][space] for v in d[p])) for space in ('phys','heap','device')} for p in d}
 report[game]={'runs':d,'medians':med,'visual':v};print(game,med,v)
(root/'report.json').write_text(json.dumps(report,indent=2,sort_keys=True))
if not passAll:raise SystemExit('HOLD: visible native alpha/gamma/UV variance from source; not qualified')
