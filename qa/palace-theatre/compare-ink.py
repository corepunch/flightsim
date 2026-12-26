"""Rectify the exact western enamel panel in the existing player-camera capture."""
from pathlib import Path
import json,sys
import numpy as np
from PIL import Image
root=Path(sys.argv[1]);out={}
for light in ("day","night"):
    for arm in ("overscan","fitted"):
        p=root/(light+"-"+arm)
        a=np.array(Image.open(p/"10-palace-theatre-house-3.png").convert("RGB")).astype("int16")
        assert a.shape==(768,1280,3)
        y,x=np.indices(a.shape[:2]);t=(x-456.)/275.
        top=234.-89.*t;bottom=284.-76.*t;v=(y-top)/(bottom-top)
        ink=(a.min(2)>110)&(a.max(2)-a.min(2)<35)&(x>=458)&(x<=728)&(v>.04)&(v<.98)
        above=int((ink&(v<.23)).sum())
        stroke=ink&(v>.23)
        n=int(stroke.sum())
        median=float(np.median(v[stroke]))
        thirds=[int((stroke&(x>=lo)&(x<hi)).sum()) for lo,hi in ((458,548),(548,638),(638,729))]
        print(light,arm,"above, strokes, center, thirds",above,n,median,thirds)
        assert min(thirds)>275
        if arm=="overscan": assert 40<=above<=85 and .64<=median<=.76
        else: assert above<=1 and .40<=median<=.60
        out[light,arm]=dict(above=above,stroke=n,center=median,thirds=thirds)
    f=out[light,"fitted"];o=out[light,"overscan"]
    assert .90*o["stroke"]<f["stroke"]<1.10*o["stroke"]
(root/"actual-ink.json").write_text(json.dumps({a+"-"+b:q for (a,b),q in out.items()},indent=2))
