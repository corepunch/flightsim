"""Validate matching player camera poses and collect original native frame evidence."""
import json, plistlib, sys, math
from pathlib import Path
from PIL import Image,ImageChops,ImageStat,ImageDraw
d=Path(sys.argv[1]); arms=['first','refined']; receipts=[]
for arm in arms:
    rec=plistlib.loads((d/arm/'receipt.plist').read_bytes());receipts.append(rec)
    assert len(rec['route'])==12 and len(rec['registeredViews'])==12
    assert len(list((d/arm).glob('*.png')))==15
    assert rec['frozenStateBytes']>10000 and rec['exteriorBytes']>0 and rec['restoredBytes']>0
    assert all(len(p)==4 and all(math.isfinite(n) for n in p[:3]) for p in rec['route'])
    assert rec['route'][-1][1]>.2,('did not climb real sanctuary steps',rec['route'][-1][:3])
a,b=receipts
assert a['registeredViews'].keys()==b['registeredViews'].keys()
assert .0<2.65<b['entryCameraDistance']<4.
assert a['frozenStateBytes']==b['frozenStateBytes']
# Entry is intentionally 2.57 m farther into the real narthex. Do not invent
# a matched first camera/animation pose; compare later real spatial stops.
for old,new in zip(a['route'],b['route']):
    assert math.dist(old[:3],new[:3])<=.30,(old,new)
before=Image.open(d/'first/02-vestibule.png').convert('RGB')
after=Image.open(d/'refined/02-vestibule.png').convert('RGB')
assert before.size==after.size and max(ImageStat.Stat(ImageChops.difference(before,after)).mean)>12
w,h=600,360;board=Image.new('RGB',(2*w,h+35),(20,23,29));draw=ImageDraw.Draw(board)
for x,im in enumerate([before,after]):
    im.thumbnail((w,h));board.paste(im,(x*w,0));draw.text((x*w+8,h+6),['Previous landing / actual first frame','Authored landing / same normal chase camera'][x],fill=(234,235,240))
board.save(d/'native-entry-comparison.jpg',quality=92,optimize=True)
(d/'native-evidence.json').write_text(json.dumps({'actualWalkStops':12,'actualScreenshotsPerArm':15,'frozenOutdoorBytes':b['frozenStateBytes'],'firstCameraDistanceM':b['entryCameraDistance'],'largestStopChangeM':max(math.dist(x[:3],y[:3]) for x,y in zip(a['route'],b['route']))},indent=2))
print('PASS: first camera distance',b['entryCameraDistance'],'m; full normal room route and frozen outdoor bytes',b['frozenStateBytes'])
every=sorted((d/'refined').glob('*.png'),key=lambda p:(p.stem=='09-restored-street',p.name))
assert len(every)==15
for page in range(3):
    board=Image.new('RGB',(960,3*320),(20,23,28))
    draw=ImageDraw.Draw(board)
    for j,path in enumerate(every[page*5:page*5+5]):
        im=Image.open(path).convert('RGB');im.thumbnail((480,270))
        x=(j%2)*480;y=(j//2)*320
        board.paste(im,(x,y));draw.text((x+10,y+277),path.stem.replace('-',' '),fill=(234,235,240))
    board.save(d/('actual-city-walk-%02d.jpg'%(page+1)),quality=90,optimize=True)
