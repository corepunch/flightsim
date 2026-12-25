from pathlib import Path
import sys, json, plistlib
from PIL import Image,ImageChops,ImageDraw
p=Path(sys.argv[1]); A=p/'before';B=p/'after'
rows=['00a-street-approach','00b-street-approach','01-actual-public-door','09-restored-street']
record={}
frameW,frameH=576,346
board=Image.new('RGB',(frameW*2,(frameH+27)*len(rows)),(25,27,34)); draw=ImageDraw.Draw(board)
for i,n in enumerate(rows):
 a,b=[json.loads((x/(n+'.json')).read_text()) for x in (A,B)]
 for k in ('camera','fieldOfView','elapsed','playerXZ','yaw'):assert a[k]==b[k],(n,k,a[k],b[k])
 # No added scene nodes, geometry or material instances from this change.
 for k in ('allNodes','meshNodes','geometryIdentities','materialIdentities'):assert a[k]==b[k],(n,k,a[k],b[k])
 assert 0 < b['mainLODTriangles']-a['mainLODTriangles'] < 2600,(n,a,b)
 images=[Image.open(x/(n+'.png')).convert('RGB') for x in (A,B)]
 assert images[0].size==images[1].size
 d=ImageChops.difference(*images); bbox=d.getbbox()
 assert bbox,(n,'no actual image difference')
 record[n]={'before':a,'after':b,'changedBox':bbox,'nativeResolution':list(images[0].size)}
 for j,im in enumerate(images):
  w,h=im.size
  board.paste(im.resize((frameW,frameH),Image.Resampling.LANCZOS),(j*frameW,i*(frameH+27)+27))
  draw.text((j*frameW+8,i*(frameH+27)+7),('BEFORE' if j==0 else 'AFTER')+' | '+n,fill='white')
 if n=='01-actual-public-door':
  box=(int(.3*w),int(.11*h),int(.71*w),int(.89*h))
  crop=Image.new('RGB',(2*(box[2]-box[0]),box[3]-box[1]+24),(24,26,34))
  for j,im in enumerate(images):
   crop.paste(im.crop(box),(j*(box[2]-box[0]),24))
   ImageDraw.Draw(crop).text((j*(box[2]-box[0])+6,6),('BEFORE' if j==0 else 'AFTER')+' | original pixels, same camera crop',fill='white')
  crop.save(p/'native-door-crop.jpg',quality=94)
board.save(p/'native-street-approach.jpg',quality=91)
rs=[plistlib.loads((x/'receipt.plist').read_bytes()) for x in (A,B)]
for k in ('frozenStateBytes','entryCameraDistance','registeredViews','route','directFixtureAdmitted','directFixtureActive'):
 assert rs[0][k]==rs[1][k],k
assert rs[1]['frozenStateBytes']==45069 and rs[1]['entryCameraDistance']>2.65
record['route']={'stops':len(rs[1]['route']),'frozenExteriorStateBytes':rs[1]['frozenStateBytes'],'firstCameraDistance':rs[1]['entryCameraDistance'],'registeredCameraCount':len(rs[1]['registeredViews'])}
(p/'matched-portal.json').write_text(json.dumps(record,indent=2))
print(json.dumps(record))
