"""Inventory physical steering-limit violations; a static flag alone is not a defect."""
from pathlib import Path
import math,json,sys
import numpy as np
def inventory(routes,fleet):
    limit=max((v['centers'][2][2]-v['centers'][0][2])/math.tan(.54) for v in fleet)
    out=[]
    for f,row in enumerate(routes['flows']):
        if 'heights' in row:continue
        p=np.asarray(row['points']);d=np.diff(p,axis=0);l=np.linalg.norm(d,axis=1)
        area2=np.abs(d[:-1,0]*d[1:,1]-d[:-1,1]*d[1:,0]);r=np.divide(l[:-1]*l[1:]*np.linalg.norm(p[2:]-p[:-2],axis=1),2*area2,out=np.full(len(area2),np.inf),where=area2>1.e-8)
        bad=np.flatnonzero(r<limit)+1
        if not len(bad):continue
        for g in np.split(bad,np.flatnonzero(np.diff(bad)>1)+1):
            worst=g[np.argmin(r[g-1])]
            out.append(dict(key=len(out),flow=f,lo=int(g[0]),hi=int(g[-1]),x=float(p[worst,0]),z=float(p[worst,1]),radius=float(r[worst-1])))
    return out
if __name__=='__main__':
    m=Path(sys.argv[1]);fleet=json.loads(Path(sys.argv[2]).read_text());sites=inventory(json.loads((m/'routes.json').read_text()),fleet)
    Path(sys.argv[3]).write_text(json.dumps(sites,indent=2));print('flagged clusters',len(sites),'flows',len({s['flow'] for s in sites}),'vertices',sum(s['hi']-s['lo']+1 for s in sites))
