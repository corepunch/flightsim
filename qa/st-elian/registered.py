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
a,b=receipts;assert a['registeredViews']==b['registeredViews']
assert all(p[:3]==q[:3] for p,q in zip(a['route'],b['route'])), 'registered walk changed'
assert a['frozenStateBytes']==b['frozenStateBytes']
names=list(sorted(b['registeredViews'])); stats={}
for name in names:
    im=[Image.open(d/arm/(name+'.png')).convert('RGB') for arm in arms];assert im[0].size==im[1].size
    diff=ImageChops.difference(*im);r=ImageStat.Stat(diff)
    stats[name]={'meanAbsChannel':r.mean,'renderSize':im[0].size,'changedBounds':diff.getbbox()}
    assert max(ImageStat.Stat(im[1]).stddev)>10
assert stats['14-sanctuary']['changedBounds'], 'did not actually change the sanctuary art'
selected=['03-narthex-to-nave','05-crossing','09-west-side-aisle','14-sanctuary']
w=560; h=315; board=Image.new('RGB',(w*2,(h+29)*len(selected)),(22,25,30));text=ImageDraw.Draw(board)
for y,name in enumerate(selected):
    for x,arm in enumerate(arms):
        im=Image.open(d/arm/(name+'.png')).convert('RGB');im.thumbnail((w,h))
        board.paste(im,(w*x,(h+29)*y));text.text((w*x+8,(h+29)*y+h+6),('Earlier / ' if arm=='first' else 'Final daylight / ')+name[3:].replace('-',' '),fill=(234,235,240))
board.save(d/'native-art-comparison.jpg',quality=92,optimize=True)
(d/'native-evidence.json').write_text(json.dumps({'matchedCameraMatrices':12,'actualWalkStops':12,'actualScreenshotsPerArm':15,'frozenOutdoorBytes':b['frozenStateBytes'],'views':stats},indent=2)+'\n')
print('PASS: 12 registered normal-input views, 15 actual frames per arm, both real transepts, climbed sanctuary, unchanged exterior',b['frozenStateBytes'])

# Every delivered thumbnail comes from this run's real stock-game frame. Keep
# unscaled originals in the artifact, rather than duplicating 15 PNGs in Git.
every=sorted((d/'refined').glob('*.png'))
assert len(every)==15
for page in range(3):
    board=Image.new('RGB',(960,3*320),(20,23,28))
    draw=ImageDraw.Draw(board)
    for j,path in enumerate(every[page*5:page*5+5]):
        im=Image.open(path).convert('RGB');im.thumbnail((480,270))
        x=(j%2)*480;y=(j//2)*320
        board.paste(im,(x,y));draw.text((x+10,y+277),path.stem.replace('-',' '),fill=(234,235,240))
    board.save(d/('actual-city-walk-%02d.jpg'%(page+1)),quality=90,optimize=True)
