import json,math,re,sys
from pathlib import Path
import numpy as np
from PIL import Image
root=Path(sys.argv[1]);out=[]
for hr in ('12','23'):
    groups={}
    for mode in ('control','eager','surface','direct'):
        d=root/(hr+'-'+mode);logs=(d/'log.txt').read_text();g=[]
        for line in (l for l in logs.splitlines() if l.startswith('LEDGER ')):
            g.append({k:float(v) if k=='time' else int(v) for k,v in re.findall(r'(\w+)=([0-9.]+)',line)})
        if len(g)!=3:raise RuntimeError('missing ledger')
        groups[mode]=g
    for i,(l,r) in enumerate(zip(groups['control'],groups['direct'])):
        def rgb(k):return np.frombuffer((root/(hr+'-'+k)/f'view{i}.rgba').read_bytes(),np.uint8).reshape(480,800,4)[...,:3]
        a,b=rgb('control'),rgb('direct');err=a.astype(float)-b
        eager=rgb('eager');eagerDelta=abs(eager.astype(np.int16)-b); e=groups['eager'][i];sur=groups['surface'][i]
        psnr=round(10*math.log10(65025/max(np.square(err).mean(),1e-8)),2);p99=np.percentile(abs(err),99)
        matched=all(l[k]==r[k]==e[k]==sur[k] for k in ('time','cars','npcs','nodes','primitives'))
        Image.fromarray(np.concatenate([a,b],axis=1)).save(root/f'{hr}-view{i}.jpg',quality=92)
        out.append(dict(hour=hr,view=i,baseline=l,eager=e,surface=sur,candidate=r,eagerMAE=float(eagerDelta.mean()),eagerP99=float(np.percentile(eagerDelta,99)),psnr=psnr,p99=float(p99),matched=matched))
        print(out[-1])
(root/'matched-city.json').write_text(json.dumps(out,indent=2))
if any(not r['matched'] or r['psnr']<50 or r['p99']>3 or r['eagerMAE']>.1 or r['eagerP99']>1 for r in out):raise SystemExit('actual city comparison failed; do not claim changes as accepted')
