#!/usr/bin/env python3
"""Compare the actual Harbor street→hotel→street renderer with/without one map-matched grid."""
import hashlib
import json
import math
import plistlib
import sys
from pathlib import Path
import numpy as np
from PIL import Image,ImageDraw,ImageFont


def main(work):
    base,new=work/'base',work/'candidate';proof=json.loads((work/'proof.json').read_text())
    a,b=(plistlib.loads((d/'receipt.plist').read_bytes())for d in (base,new))
    if a['route']!=b['route'] or a['frozenStateBytes']!=b['frozenStateBytes'] or len(a['route'])!=6:
        raise ValueError('Different native movement/animation/frozen state')
    r0,r1=(json.loads((work/(n+'.json')).read_text())for n in ('old-owner','new-owner'))
    if r0['triangles']!=proof['originalCurveTriangles']+proof['otherTriangles'] or r1['triangles']!=proof['curveTriangles']+proof['otherTriangles']:
        raise ValueError(('actual installed provider did not consume the expected grids',r0,r1,proof))
    if r0['drawNodes']!=r1['drawNodes'] or r1['vertexStreamBytes']>=r0['vertexStreamBytes'] or r1['indexBytes']>=r0['indexBytes']:
        raise ValueError(('unexpected retained world geometry streams',r0,r1))
    rows=[];names=['03-reception-entry','04-reception-desk','05-grand-hall','06-gallery','07-lounge-entry','08-lounge']
    out=work/'evidence';out.mkdir(exist_ok=True)
    for n in names:
        old,cert=(np.array(Image.open(d/(n+'.png')).convert('RGB')).astype(np.int16) for d in (base,new))
        if old.shape!=(768,1280,3) or cert.shape!=old.shape:raise ValueError(n)
        d=abs(old-cert);avg=float(np.mean(d));frac=float(np.mean(np.max(d,axis=2)>12));large=float(np.mean(np.max(d,axis=2)>32))
        if avg>.7 or frac>.008 or large>.0025:raise ValueError(('image regression',n,avg,frac,large))
        rows.append({'view':n,'meanAbsolute8Bit':avg,'pixelsOver12Pct':100*frac,'pixelsOver32Pct':100*large,
                     'peakChannelDelta':int(d.max()),'baselineRGBSHA256':hashlib.sha256(old.astype(np.uint8)).hexdigest(),
                     'candidateRGBSHA256':hashlib.sha256(cert.astype(np.uint8)).hexdigest()})
        if n=='05-grand-hall':
            # Real unchanged player camera. Crop only to the large stone column
            # and threshold to exclude the hero, not to disguise the difference.
            crop=(0,0,490,700);parts=[Image.fromarray(z.astype(np.uint8)).crop(crop) for z in (old,cert,np.clip(d*8,0,255))]
            plate=Image.new('RGB',(3*395+4,592),(18,24,30));draw=ImageDraw.Draw(plate);font=ImageFont.load_default(size=17)
            for i,(tag,img) in enumerate(zip(('Original 8×8','Certified grid','Difference ×8'),parts)):
                x=i*397;draw.text((x+8,4),tag,font=font,fill='white');plate.paste(img.resize((395,564),Image.Resampling.LANCZOS),(x,28))
            plate.save(out/'registered-column.jpg',quality=90,optimize=True)
    (out/'native-grid-report.json').write_text(json.dumps({'actualPlayerRoute':True,'frozenCityBytes':a['frozenStateBytes'],'stock':r0,'certified':r1,'views':rows,'offline':proof},indent=2)+'\n')
    print(json.dumps({'stock':r0,'certified':r1,'maxMean':max(r['meanAbsolute8Bit'] for r in rows)}))
if __name__=='__main__':main(Path(sys.argv[1]))
