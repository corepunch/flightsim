#!/usr/bin/env python3
"""Original compact clinical flooring and enamel panel, no donor bitmap."""
from PIL import Image
from pathlib import Path
from math import sin,cos,tau
import hashlib,json,argparse
GEN="games/signal-breach/tools/build_infirmary_surfaces.py"
OUT=Path(__file__).resolve().parents[1]/"environment/quarantine-infirmary/surfaces"
PALETTE={
 "clinical/vinyl":("clinic-vinyl.png",(160,165,161),"vinyl"),
 "clinical/decon":("clinic-decon.png",(64,94,98),"rubber"),
 "clinical/blue-lane":("clinic-blue-lane.png",(75,117,129),"vinyl"),
 "clinical/panel":("clinic-panel.png",(182,185,173),"enamel"),
}
def generate(out=OUT):
 out=Path(out);out.mkdir(parents=True,exist_ok=True)
 registry={"schema":1,"baseProfile":"cc0","samplers":{}}
 provenance={"version":1,"generator":GEN,"sources":{},"outputs":{}}
 for role,(file,tone,style) in PALETTE.items():
  pic=Image.new("RGB",(128,128))
  for j in range(128):
   for i in range(128):
    # Periodic detail, tiny quiet mineral flecks, not fake large dirt/rivets.
    x,y=i*tau/128,j*tau/128
    noise=.9*sin(37*x+61*y)+.6*cos(59*x-43*y)+.9*sin(11*x+17*y)
    q=1.5*sin(2*x+3*y)+noise
    if style=="vinyl":
     q+=1.8*cos(x-y);q-=25 if i<2 or j<2 else 0
     if i==2 or j==2:q+=4
    elif style=="rubber":
     q+=5*cos(16*x)*cos(16*y)-20*(i<2 or j<2)
    else:
     q=.5*q
     if i in (0,127) or j in (0,127):q-=18
     if i==1 or j==1:q+=5
     if j in (30,31):q-=8
    pic.putpixel((i,j),tuple(max(0,min(255,round(v+q))) for v in tone))
  pic.save(out/file,optimize=True)
  registry[role]=file;registry["samplers"][role]=["repeat","repeat"]
  provenance["outputs"][file]={"role":role,"size":[128,128],"alphaTest":False,"sha256":hashlib.sha256((out/file).read_bytes()).hexdigest(),"sources":[],"generator":GEN,"authorship":"Original FlightSim deterministic periodic diffuse; no donor images"}
 for file,data in (("materials.json",registry),("provenance.json",provenance)):
  (out/file).write_text(json.dumps(data,sort_keys=True,indent=2)+"\n")
if __name__=="__main__":
 a=argparse.ArgumentParser(description=__doc__);a.add_argument("--out",type=Path,default=OUT);generate(a.parse_args().out)
