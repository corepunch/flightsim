#!/usr/bin/env python3
"""Compare two actual native GrandMeridianReview runs. Save only compact public plates."""
import hashlib
import json
import os
import plistlib
import sys
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont,ImageChops,ImageStat


def main(base,candidate,out):
    labels={'03-reception-entry':'Reception threshold','04b-concierge-turn':'Reception and key press',
            '05-grand-hall':'Hall and portals','08b-hearth-turn':'Reading-room hearth'}
    a,b=(plistlib.loads((d/'receipt.plist').read_bytes()) for d in (base,candidate))
    if (len(a['route'])!=6 or len(b['route'])!=6 or a['frozenStateBytes']!=b['frozenStateBytes']
        or a['frozenStateBytes']<1 or a['directFixtureAdmitted']!=b['directFixtureAdmitted']
        or a['directFixtureActive']!=b['directFixtureActive']):
        raise ValueError('Two actual native movement/exit/restore passes required')
    poses=max(abs(x-y)for aa,bb in zip(a['route'],b['route'])for x,y in zip(aa[:3],bb[:3]))
    v1,v2=a['registeredViews'],b['registeredViews']
    if poses>1e-4 or v1.keys()!=v2.keys() or not labels.keys()<=v1.keys() or len(v1)!=8:raise ValueError((poses,v1.keys(),v2.keys()))
    camera=max(abs(x-y)for n in v1 for x,y in zip(v1[n],v2[n]))
    if camera>.001:raise ValueError(f'Native cameras/FOV changed: {camera}')
    out.mkdir(parents=True,exist_ok=True)
    stats={}
    for name,title in labels.items():
        a,b=(Image.open(d/(name+'.png')).convert('RGB') for d in (base,candidate))
        if a.size!=(1280,768) or a.size!=b.size:raise ValueError((name,a.size,b.size))
        change=ImageStat.Stat(ImageChops.difference(a,b)).mean
        if sum(change)<1.:raise ValueError(f'No visible installed geometry change for {name}: {change}')
        w,h=768,461
        plate=Image.new('RGB',(2*w+2,h+30),(20,25,32));draw=ImageDraw.Draw(plate)
        font=ImageFont.load_default(size=17)
        draw.text((8,5),'Before  |  '+title,font=font,fill='white')
        draw.text((w+10,5),'After  |  '+title,font=font,fill='white')
        plate.paste(a.resize((w,h),Image.Resampling.LANCZOS),(0,30))
        plate.paste(b.resize((w,h),Image.Resampling.LANCZOS),(w+2,30))
        plate.save(out/(name+'.jpg'),quality=87,optimize=True)
        stats[name]={'meanAbsoluteRGB':change,'beforeRGB':hashlib.sha256(a.tobytes()).hexdigest(),'afterRGB':hashlib.sha256(b.tobytes()).hexdigest()}
    (out/'comparison.json').write_text(json.dumps({'actual':True,'baselineCommit':os.environ.get('HARBOR_MERIDIAN_BASELINE'),'candidateCommit':os.environ.get('GITHUB_SHA'),'cityFrozenBytes':plistlib.loads((base/'receipt.plist').read_bytes())['frozenStateBytes'],
         'maximumPositionDeltaMetres':poses,'maximumViewDelta':camera,'registeredViews':len(v1),'views':stats},indent=2)+'\n')

if __name__=='__main__':main(*map(Path,sys.argv[1:]))
