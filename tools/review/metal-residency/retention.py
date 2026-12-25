"""Public native game only. No raw image, PC or owner data enters the report."""
import hashlib,json, pathlib, sys
P=pathlib.Path
A=[862,1.8,-426,849,1.50,-405]; B=[-566,2.42,-141.16,-585,.91,-143.80]
def cams(root):
 for n,row in [('travel',[('A0',A),('B1',B),('A1',A),('B2',B),('A2',A),('B3',B),('A3',A)]),('stationary',[('A0',A),('S1',A),('A1',A),('S2',A),('A2',A),('S3',A),('A3',A)])]:
  (root/(n+'.json')).write_text(json.dumps([[l,*xyz] for l,xyz in row]))
def inspect(root):
 import numpy as np
 data={}; pairs={};cold={}
 for d in sorted(root.glob('run-*')):
  name=d.name[4:]; info={p.stem:json.loads(p.read_bytes()) for p in d.glob('*.json')}
  for line in (d/'log.txt').read_text().splitlines():
   if line.startswith('LEDGER '):
    _,k,*cols=line.split()
    info[k]['measure']={kk:(float(v) if kk=='time' else int(v))for kk,v in (c.split('=') for c in cols)}
  data[name]=info
  if not {'A0','A1','A2','A3','settled','closed'}<=info.keys():raise ValueError((name,list(info)))
  for k in ['A0','B1','A1','B2','A2','B3','A3','settled','closed']:
   if k not in info:continue
   v=info[k];print('MEM',name,k,*[round(v['measure'][key]/1e6,2)for key in ('gpu','malloc','phys')],round(v['observedBytes']/1e6,2),v['uniqueMaterials'],v['uniqueGeometries'])
  if 'weak' in name:
   if not info['A0']['observedCount']>20:raise ValueError('factory not covering real scene')
   for k in ('A1','A2','A3','settled'):
    a=info['A0'];v=info[k];diff={}
    for bucket in ['classes','dimensions','creationSites']:
     keys=set(a[bucket])|set(v[bucket]); rd=sorted([(j,v[bucket].get(j,[0,0])[0]-a[bucket].get(j,[0,0])[0],v[bucket].get(j,[0,0])[1]-a[bucket].get(j,[0,0])[1])for j in keys],key=lambda t:-abs(t[2]))
     diff[bucket]=rd[:16]
    print('OWNERS',name,k,json.dumps(diff['classes']),json.dumps(diff['creationSites'][:6]));cold[name+'/'+k]=diff
 for name,weak in data.items():
  if 'weak' not in name:continue
  plainName=name.replace('weak','plain');plain=data[plainName]; stats={}
  for k in weak:
   a=plain[k];b=weak[k]
   for f in ('cars','npcs','nodes','primitives','time'):
    if a['measure'][f]!=b['measure'][f]:raise ValueError((name,k,f,a['measure'][f],b['measure'][f]))
   row={'observerOverhead':{f:b['measure'][f]-a['measure'][f] for f in ('gpu','malloc','phys')}}
   if k not in ('settled','closed'):
    ar=[np.fromfile(root/('run-'+v)/(k+'.rgba'),np.uint8).reshape((480,800,4))[:,:,:3] for v in (plainName,name)]
    assert min(arr.std()for arr in ar)>8
    dx=abs(ar[0].astype('int16')-ar[1].astype('int16'));row.update(changedPixels=int(np.any(dx,axis=2).sum()),p999=float(np.quantile(dx,.999)),mae=float(dx.mean()),psnr=float(-10*np.log10(max((dx.astype('float64')**2).mean(),1e-12)/(255**2))))
   stats[k]=row
  pairs[name]=stats;print('OBSERVER_CONTROL',name,json.dumps(stats))
 (root/'paired-summary.json').write_text(json.dumps({'stages':data,'nativeOwnerChanges':cold,'observerControls':pairs},indent=1))
if __name__=='__main__': {'cams':cams,'inspect':inspect}[sys.argv[1]](P(sys.argv[2]))
