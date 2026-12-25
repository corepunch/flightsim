"""Native regressions are real frames, not a crop-based tessellation check.
Compare all placements and independently count per-pixel instability in every pair,
without blurring, temporal averaging, pixel masking or relaxation of the pantry gate."""
from pathlib import Path
from PIL import Image,ImageDraw
import itertools,json,numpy as np,sys
D=Path('art-results'); sides=['stock','join']; reps=4
sets=[[D/(s+str(i)) for i in range(reps)] for s in sides]
names=sorted(p.name for p in sets[0][0].glob('*.png'))
assert len(names)==29
for run in sum(sets,[]):
 assert names==sorted(p.name for p in run.glob('*.png'))
 flags=[s for s in (D/(run.name+'.txt')).read_text().splitlines() if s.startswith('PASS ')]
 assert len(flags)>=50 and any('physical Freeport steward:' in f for f in flags) and any('physical Helix medical duty:' in f for f in flags) and any('independent OBJ baker' in f for f in flags),run
def metrics(a,b):
 d=np.abs(a.astype(np.int16)-b.astype(np.int16));mx=d.max(2)
 return dict(different=int((mx>0).sum()),above8=int((mx>8).sum()),max=int(mx.max()),mean=float(d[:,:,:3].mean()),p99=float(np.percentile(mx,99)))
galley=['galley-entry.png','galley-serving.png','galley-hot.png','galley-wash.png','neutral-vertex-colors-galley-entry.png']
report={};gates=[]
for n in names:
 groups=[[np.array(Image.open(r/n).convert('RGBA')) for r in runs] for runs in sets];allimages=sum(groups,[])
 assert all(i.shape==groups[0][0].shape for i in allimages)
 if n=='static-prop-matte-black.png':assert all(not np.any(i[:,:,:3]) and np.all(i[:,:,3]==255) for i in allimages)
 else:assert all(np.ptp(i[:,:,:3])>=10 for i in allimages)
 a,b=groups;repeats={s:[metrics(x,y) for x,y in itertools.combinations(q,2)]for s,q in zip(sides,groups)}
 cross=[metrics(x,y) for x,y in itertools.product(a,b)]
 route=[float(q[0][:,:,:3].mean())for q in groups]
 report[n]={'repeat':repeats,'cross':cross,'mean_rgb_first':route}
 # A recooked map can change light locally. No loss of global lighting/detail on the 29 real frames.
 if any(v['mean']>.65 or v['p99']>4 for v in cross):gates.append((n,'global pixel drift',max(q['mean'] for q in cross),max(q['p99'] for q in cross)))
 if n in galley and any(x['above8'] for x in repeats['join']):gates.append((n,'candidate still unstable',max(q['max'] for q in repeats['join'])))
positions={'galley-wash.png':(987,327),'galley-serving.png':(469,327),'galley-hot.png':(705,321),'galley-entry.png':(552,313)}
board=Image.new('RGB',(960,4*210),'#171c24');pen=ImageDraw.Draw(board)
for ir,(n,(x,y))in enumerate(positions.items()):
 for ic,(g,title)in enumerate(zip(sets,['Shipped pantry','Joined pantry'])):
  im=Image.open(g[0]/n).convert('RGB'); thumb=im.copy();thumb.thumbnail((265,176));xx=ic*480;yy=ir*210
  board.paste(thumb,(xx+4,yy+22));c=im.crop((x-28,y-28,x+28,y+28));board.paste(c.resize((168,168),Image.Resampling.NEAREST),(xx+284,yy+22))
  pen.text((xx+4,yy+3),title+' | '+n,fill='#eeeef2')
board.save(D/'native-joined-shelf-review.png')
(D/'native-art-comparison.json').write_text(json.dumps({'actual_frames_per_process':len(names),'processes':8,'per_frame':report,'gates':gates},indent=1))
print('RESULT',gates)
if gates:sys.exit(1)
