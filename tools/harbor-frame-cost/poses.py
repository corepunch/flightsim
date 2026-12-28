"""Native QA only. One cold process per sample. Compare matched frames, never add counters."""
import json
import os
import pathlib
import plistlib
import statistics
import subprocess

root = pathlib.Path("build/Grid/Optimized/Reviews/GrandMeridianReview").resolve()
resources = pathlib.Path("build/QA").resolve()
out = pathlib.Path(os.environ["RUNNER_TEMP"]) / "harbor-grid"
out.mkdir(exist_ok=True)
base = {k:v for k,v in os.environ.items() if not k.startswith(("HARBOR_", "HD_", "CITY_"))}
base.update(HARBOR_DISPLAY_LIBRARY=str(resources / "shaders/TriangleHUD.metallib"),
            HARBOR_STOCK_TRACKS_DIR=str(resources / "games/harbor-district/data/people/stock-tracks"),
            HARBOR_FIXED_HOUR="12")
import sys
import time
from collections import Counter
cases = {"control": {}, "initial":{}}
mode=sys.argv[1]
errors=[]
cells={}
def run(name,iteration,hour=12,**updates):
    folder=out/f"{mode}-{name}-{iteration}-{hour}"
    env=dict(base,**cases[name],**updates)
    env['HARBOR_FIXED_HOUR']=str(hour)
    cmd=[str(root/("before" if name=="control" else "review")), "games/harbor-district/data/maps/smena", str(folder), "--startup-display"]
    start=time.monotonic()
    proc=subprocess.run(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=240)
    if proc.returncode and "AppleParavirtCommandBuffer" in proc.stdout:
        print("DRIVER_RETRY",mode,name,iteration,hour,flush=True)
        cmd[2]=str(folder)+"-retry"
        folder=pathlib.Path(cmd[2])
        proc=subprocess.run(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=240)
    print("TRIAL",mode,name,iteration,hour,round(time.monotonic()-start,3))
    for line in proc.stdout.splitlines():
        if line.startswith("CELL "):
            _,view,key,h,l=line.split()
            cells.setdefault((iteration,hour,name,view),{})[key]=(h,l)
        if line.startswith(("POSE ","COLDINIT ","COLDREADY ","COLDFIRST ","MEM ","SCENE ","SETTLE ","LAUNCH ","ALIVE ","DRIVE ","QAHEAP ")):
            print(line)
    if proc.returncode or 'MEM twelve ' not in proc.stdout:
        print("FAILED",name,proc.returncode,proc.stdout[-650:])
        errors.append(name)
        return
    return folder

import numpy as np

import base64, io
from PIL import Image
for hr in [12,0]:
    for it in ([1,2] if hr==12 else [1]):
        pair=[]
        for name in ['control','initial']:
            opts=dict(HD_READBACK="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",RAIL_STATIONS="1")
            if it==1:opts.update(HD_HASH="1",HD_RESET="1")
            path=run(name,it,hr,**opts)
            if path is None:break
            pair.append(path)
        if len(pair)!=2:continue
        for view in ['spawn','station-2','rail-return','fresh-return']:
            if it==2 and view=='fresh-return':continue
            if it==1 and view!='fresh-return':
                a=cells[it,hr,'control',view];b=cells[it,hr,'initial',view]
                ks=set(a)|set(b)
                diff=[k for k in ks if a.get(k)!=b.get(k)]
                print("TREES",hr,view,len(a),len(b),len(diff),sum(a.get(k,(0,0))[1]!=b.get(k,(0,0))[1] for k in ks),','.join(sorted(diff)[:12]))
            def image_at(folder,v):
                return np.fromfile(folder/(v+'.raw'),dtype=np.uint8).reshape((768,1280,4))
            images=[image_at(q,view) for q in pair]
            gap=np.abs(images[0].astype(np.int16)-images[1])
            sig=gap.max(axis=2)>8
            print('DIFF',it,hr,view,int((gap>8).sum()),int(sig.sum()),int(gap.max()))
            if view=='fresh-return':
                for i,q in enumerate(pair):
                    d=np.abs(images[i].astype(np.int16)-image_at(q,'rail-return'))
                    print('RESET',hr,i,int((d>8).sum()),int(d.max()))
            if it!=1 or view not in ('station-2','rail-return') or not sig.any():continue
            # Export bounded crops of the actual benchmark readback, no game state or profiles.
            y,x=np.nonzero(sig)
            loX=max(int(x.min())-25,0);hiX=min(int(x.max())+26,1280)
            loY=max(int(y.min())-25,0);hiY=min(int(y.max())+26,768)
            rgb=np.stack([im[loY:hiY,loX:hiX,2::-1] for im in images])
            # Pick the 144 x 112 area with the most changed pixels.
            pts=np.stack([x,y],axis=-1)
            best=max([(int(((abs(x-i)<72)&(abs(y-j)<56)).sum()),int(i),int(j)) for i,j in pts[::max(1,len(pts)//1024)]])
            cx,cy=best[1:]
            x0=max(0,min(cx-72,1280-144));y0=max(0,min(cy-56,768-112))
            print("CROP",hr,view,x0,y0,best[0],int(sig.sum()))
            for i,im in enumerate(images):
                thumb=im[y0:y0+112,x0:x0+144,2::-1].copy()
                buf=io.BytesIO()
                Image.fromarray(thumb).save(buf,format="PNG")
                raw=base64.b64encode(buf.getvalue()).decode()
                for j in range(0,len(raw),4000):
                    print("CROP_PNG",hr,view,i,j,raw[j:j+4000])
assert not errors,errors
