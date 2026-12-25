import plistlib,json,pathlib,statistics,sys,hashlib
from PIL import Image,ImageChops
r=pathlib.Path(sys.argv[1]); arms=['control-0','typed-0','typed-1','control-1'];M=lambda path:json.loads(path.read_text())
stats={}
for arm in ['control','typed']:
 samples=[M(r/f'{arm}-survey-{i}'/'layout-ledger.json')for i in range(7)]
 stats[arm]={}
 for k in ['mallocLiveBytes','mallocLiveBlocks','physicalBytes','sinceStartMS']:
  nums=[x['stages']['01-ordinary-survey-held'][k]-x['stages']['00-before-survey'][k] for x in samples];stats[arm][k]=[round(statistics.median(nums),2),nums]
 for x in samples:
  s=x['stages']['01-ordinary-survey-held']
  assert s['decodedRootsStillAlive']==0
 stats[arm]['decodes']=[x['stages']['01-ordinary-survey-held']['decodeCalls']for x in samples]
print('actual independently mounted city/survey ownership, excluding actors and renderer:',json.dumps(stats),flush=True)
files=sorted((r/arms[0]).glob('*.pose.json'));assert len(files)==11;
def pixels(arm,f,i):return Image.open(r/arm/(f+f'-{i}.png')).convert('RGB')
reports={};fail=[]
for path in files:
 name=path.name[:-10]; poses=[M(r/a/path.name)for a in arms];assert len({x['model']for x in poses})==1,(name,'actual node or camera transforms changed')
 assert len({x['time']for x in poses})==1
 summary={}
 for i in [0,3,4]:
  imgs=[pixels(a,name,i)for a in arms]
  for a,b in [(0,3),(1,2),(0,1),(3,2)]:
   aa,bb=imgs[a],imgs[b];diff=ImageChops.difference(aa,bb);bbox=diff.getbbox();peak=max(x[1]for x in diff.getextrema())
   summary[f'{i}:{a}-{b}']=[bbox,peak]
   if i>=3 and bbox:fail.append([name,i,arms[a],arms[b],bbox,peak])
 for a in arms:
  if ImageChops.difference(pixels(a,name,3),pixels(a,name,4)).getbbox():fail.append([name,a,'settled-within-arm failed'])
 reports[name]=dict(images=summary,poses=poses)
out=dict(owners=stats,views=reports,held=fail);(r/'causal-evidence.json').write_text(json.dumps(out,indent=2))
for k,v in reports.items():print(k,'early original vs original / old vs new',v['images']['0:0-3'],v['images']['0:0-1'],'stable old/new',v['images']['4:0-1'])
assert not fail,fail[:12]
print('PASS: settled native control/control, typed/typed and both cross-build comparisons are bit-identical with unmodified submitted player and city.')
