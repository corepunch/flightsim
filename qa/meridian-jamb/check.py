"""Fresh A/B/A native renders: no scene-editing, no camera or material changes."""
from pathlib import Path
import hashlib, itertools,json,plistlib,sys
import numpy as np
from PIL import Image,ImageDraw
out=Path(sys.argv[1])
picks={k:sorted(out.glob(k+'-*')) for k in ('control','fitted')}
assert all(len(p)==3 for p in picks.values())
stages=sorted(p.name.removesuffix('-4.png') for p in picks['control'][0].glob('*-4.png'))
assert len(stages)==11
def metric(a,b):
 v=np.max(np.abs(a.astype(np.int16)-b),axis=2)
 return {'changedPixels':int((v>0).sum()),'above8':int((v>8).sum()),'above32':int((v>32).sum()),'peak':int(v.max())}
def im(p,s,k):
 return np.array(Image.open(p/(s+f'-{k}.png')).convert('RGB'))
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
reports={}; rows=[]; poses={}; keys=('route','registeredViews','frozenStateBytes','directFixtureAdmitted','directFixtureActive')
runs=sum(picks.values(),[]); data=[plistlib.loads((p/'receipt.plist').read_bytes()) for p in runs];reports['routeIdentical']=all(all(d[k]==data[0][k] for k in keys)for d in data)
for s in stages:
 meta=[json.loads((p/f'{s}.pose.json').read_text())for p in runs];poses[s]=len({json.dumps(x,sort_keys=True)for x in meta})==1
 groups={}
 for tag,group in picks.items():
  images=[im(p,s,4)for p in group]
  groups[tag]={'repeat':[metric(a,b) for a,b in itertools.combinations(images,2)],'frame3To4':[metric(im(p,s,3),v)for p,v in zip(group,images)]}
 if s in ('03-reception-entry','04-reception-desk','04b-concierge-turn','05-grand-hall','06-gallery'):
  # These bounds are fixed from the matched 1280x768 *unmodified* native run.
  at={'03-reception-entry':(394,392),'04-reception-desk':(474,412),'04b-concierge-turn':(445,387),'05-grand-hall':(459,517),'06-gallery':(233,742)}[s]
  a,b=picks['control'][0],picks['fitted'][0]; source=Image.fromarray(im(a,s,4)); card=Image.new('RGB',(800,173));overview=source.copy()
  x,y=at;wx,wy=50,40;rect=(x-wx,min(y-wy,688),x+wx,min(y-wy,688)+80);ImageDraw.Draw(overview).rectangle(rect,outline='red',width=4);card.paste(overview.resize((275,165)),(0,0))
  for i,p in enumerate((a,picks['control'][1],b)):
   patch=Image.fromarray(im(p,s,4)).crop(rect).resize((160,128),Image.Resampling.NEAREST);card.paste(patch,(285+i*168,17))
  draw=ImageDraw.Draw(card);draw.text((285,0),'Stock 1',fill='white'); draw.text((453,0),'Stock 2',fill='white');draw.text((621,0),'Fitted',fill='white');draw.text((285,148),s,fill='white'); rows.append(card)
 groups['registeredOriginalToFitted']=metric(im(picks['control'][0],s,4),im(picks['fitted'][0],s,4));reports[s]=groups
board=Image.new('RGB',(800,len(rows)*173));[board.paste(row,(0,173*n))for n,row in enumerate(rows)];board.save(out/'native-jamb-crops.jpg',quality=94)
reports['posesIdentical']=poses;reports['pass']=reports['routeIdentical'] and all(poses.values()) and all(j['peak']==0 for s in stages for g in ('control','fitted')for j in reports[s][g]['frame3To4']) and all(j['peak']<=8 for s in stages for j in reports[s]['fitted']['repeat'])
(out/'native-jamb-evidence.json').write_text(json.dumps(reports,indent=2));print('same route',reports['routeIdentical'],'same presented',all(poses.values()),'stock vs stock peaks',[max(j['peak']for j in reports[s]['control']['repeat'])for s in stages],'fitted vs fitted peaks',[max(j['peak']for j in reports[s]['fitted']['repeat'])for s in stages]);assert reports['pass']
