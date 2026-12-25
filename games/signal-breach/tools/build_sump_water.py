#!/usr/bin/env python3
"""Generate the Sump's original periodic 128² diffuse water material.

This source imports no donor bitmap. The tiny scoped extension can be reused
by future clean-authored levels, but never changes the shared private atlas.
"""
from PIL import Image
from math import sin,cos,tau
from pathlib import Path
import argparse,hashlib,json

ROLE='industrial/sump-water'
FILE='sump-water.png'
GENERATOR='games/signal-breach/tools/build_sump_water.py'
DEFAULT=Path(__file__).resolve().parents[1]/'environment/flooded-maintenance/surfaces'

def generate(out=DEFAULT):
    out=Path(out);out.mkdir(parents=True,exist_ok=True)
    src=Image.new('RGB',(128,128))
    for j in range(128):
        for i in range(128):
            x,y=i*tau/128,j*tau/128
            h=sin(3*y+.65*sin(2*x)+.27*cos(3*x+y))+.40*sin(7*y+x+.5*sin(x-y))+.17*sin(10*y-2*x)
            line=max(0,h-1.04)**2.1
            src.putpixel((i,j),(max(8,int(26+2*h+3*line)),max(25,int(63+4*h+5*line)),max(26,int(63+4*h+5*line))))
    src.save(out/FILE,optimize=True)
    digest=hashlib.sha256((out/FILE).read_bytes()).hexdigest()
    registry={'schema':1,'baseProfile':'cc0',ROLE:FILE,'samplers':{ROLE:['repeat','repeat']}}
    provenance={'version':1,'generator':GENERATOR,'sources':{},'outputs':{FILE:{'role':ROLE,'size':[128,128],'sha256':digest,'sources':[],'generator':GENERATOR,'authorship':'Original FlightSim deterministic periodic diffuse; no donor images','alphaTest':False}}}
    for path,record in (('materials.json',registry),('provenance.json',provenance)):
        (out/path).write_text(json.dumps(record,sort_keys=True,indent=2)+'\n')
    return digest

if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--out',type=Path,default=DEFAULT)
    print(generate(a.parse_args().out))
