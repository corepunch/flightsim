#!/usr/bin/env python3
"""Compare matched native SceneKit readbacks with original and native-compressed content."""
import json, math, sys
from pathlib import Path
import numpy as np
from PIL import Image
out=Path(sys.argv[1]); samples=[]
for a in sorted(out.glob('*-control-*.rgba')):
    b=a.with_name(a.name.replace('-control-','-direct-'))
    def rgb(p):
        return np.frombuffer(p.read_bytes(),dtype=np.uint8).reshape(256,256,4)[...,:3]
    left,right=rgb(a),rgb(b)
    if left.std()<7 or right.std()<7: raise SystemExit('blank or unrepresentative render '+a.name)
    dif=left.astype(float)-right
    mse=np.mean(dif**2);db=round(float(10*math.log10(255**2/max(mse,1e-10))),2)
    q99=float(np.percentile(abs(dif),99))
    samples.append(dict(name=a.name,psnr=db,p99=q99))
    Image.fromarray(np.concatenate([left,right],axis=1)).save(out/(a.stem+'.png'))
    if db<32 or q99>22: print('GATE FAILED',samples[-1])
print(json.dumps(samples,indent=2));(out/'matched.json').write_text(json.dumps(samples,indent=2))
if len(samples)!=(int(sys.argv[2]) if len(sys.argv)>2 else 16) or any(s['psnr']<32 or s['p99']>22 for s in samples): raise SystemExit(1)

