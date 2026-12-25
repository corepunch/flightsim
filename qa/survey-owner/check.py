"""One map, one scene/route. Physical, malloc and attributed parse counters never summed."""
import json,sys,plistlib,statistics,math
from pathlib import Path
from PIL import Image,ImageChops
r=Path(sys.argv[1]);art=r/'survey-evidence.json';out={}
r0,r1=(r/n for n in ('control','typed'))
def stat(p):return json.loads((p/'layout-ledger.json').read_text())
for arm in (r0,r1):
 a=[stat(arm/name) for name in ['visual','native-1','native-2','native-3']]
 phase='01-normal-session-created';after='03-outside-remounted'
 cold=[v['stages'][phase]['decodeCalls'] for v in a];total=[v['stages'][after]['decodeCalls'] for v in a]
 print(arm.name,'cold',cold,'complete route',total)
 assert len(set(cold))==len(set(total))==1
 if arm==r0:assert cold[0]>=3 and total[0]>cold[0],(cold,total)
 else:assert cold==[1]*4 and total==[1]*4 and all(v['stages'][phase]['decodedRootsStillAlive']==v['stages'][after]['decodedRootsStillAlive']==0 for v in a)
 vals={k:statistics.median(v['stages'][phase][k] for v in a[1:]) for k in ('physicalBytes','mallocLiveBytes','mallocLiveBlocks','sinceStartMS')}
 out[arm.name]=dict(coldDecodes=cold[0],coldPlusRemount=total[0],nativeColdPhaseMedians=vals,
   individualParseLiveAllocationByteDeltas=[[d['mallocBytesIncrease'] for d in v['decodedSurvey']]for v in a[1:]],
   nativeMeasurements=[v['stages'] for v in a[1:]])
a,b=[plistlib.loads((arm/'visual/receipt.plist').read_bytes())for arm in (r0,r1)]
assert a['registeredViews']==b['registeredViews'] and a['registeredViews'];assert a['frozenStateBytes']==b['frozenStateBytes']
assert [x[:3]for x in a['route']]==[x[:3]for x in b['route']]
files=[sorted(p.name for p in (arm/'visual').glob('*.png'))for arm in (r0,r1)];assert files[0]==files[1] and len(files[0])>=9
different={};frames={}
for f in files[0]:
 aa,bb=[Image.open(arm/'visual'/f).convert('RGB')for arm in (r0,r1)]
 assert aa.size==bb.size;diff=ImageChops.difference(aa,bb);bbox=diff.getbbox()
 if bbox:different[f]=bbox
 frames[f]=dict(size=aa.size,pixelIdentical=not bbox)
hashes=[next(l.split()[1]for l in (arm/'horizon.log').read_text().splitlines() if l.startswith('HORIZON-DIGEST ')) for arm in (r0,r1)]
assert hashes[0]==hashes[1]
out.update(frames=frames,actualCompleteBoundaryGeometryHash=hashes[0],ordinaryWalkAndCamerasMatched=True)
art.write_text(json.dumps(out,indent=2));print(json.dumps({k:{'cold':out[k]['coldDecodes'],'total':out[k]['coldPlusRemount'],'median':out[k]['nativeColdPhaseMedians']}for k in ('control','typed')},indent=2))
assert not different,('native images changed',different)
