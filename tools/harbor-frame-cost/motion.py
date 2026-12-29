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
cases = {"control": {}, "candidate":{}}
mode=sys.argv[1]
errors=[]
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
    print("TRIAL",("noActors" if iteration==3 else "noStreetActors") if mode=="audit" and iteration>2 else mode,name,iteration,hour,round(time.monotonic()-start,3))
    for line in proc.stdout.splitlines():
        if line.startswith(("SMALL ","RECIPES ","GROUP ","ALL ","COUNTS ","STATE ","STORE ","ABSENT ","LANES ","COLDINIT ","COLDREADY ","COLDFIRST ","MEM ","SCENE ","SETTLE ","LAUNCH ","ALIVE ","DRIVE ","QAHEAP ")):
            print(line)
    if mode=='audit':
        groups={row.split()[1] for row in proc.stdout.splitlines() if row.startswith('GROUP ')}
        print('MODEL_GROUPS',iteration,name,sorted(groups))
        if iteration<=2:assert {'cars','people','base','road'}.issubset(groups),groups
        if iteration>2:assert not {'cars','people'}.intersection(groups),groups
        if iteration==4:assert not {'base','road'}.intersection(groups),groups
    if proc.returncode or 'MEM twelve ' not in proc.stdout:
        print("FAILED",name,proc.returncode,proc.stdout[-650:])
        errors.append(name)
        return
    return folder

import numpy as np
if mode=="cold":
    for i in range(1,6):
        order=["control","candidate"]
        for name in order if i%2 else order[::-1]:
            run(name,i)
elif mode=="audit":
    for i,seq in enumerate((["control","candidate"],["candidate","control"]),1):
        for name in seq:
            folder=run(name,i,HD_TRACK="1",HD_GROUPS="1",HD_HITS="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1")
            if folder:
                hits=plistlib.loads((folder/"hits.plist").read_bytes())
                if name==seq[0]:
                    ref=hits
                else:
                    different=[j for j,(a,b) in enumerate(zip(ref,hits)) if a!=b]
                    print('HITS',len(ref),len(hits),sum(bool(x) for x in hits[:723]),sum(bool(x) for x in hits[723:]),len(different),different[:8])
                    if len(ref)!=len(hits) or different or len(hits)<=723:errors.append("hits")
    for name in ["control","candidate"]:
        run(name,3,HD_TRACK="1",HD_GROUPS="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",HARBOR_OMIT="cars,people")
        run(name,4,HD_TRACK="1",HD_GROUPS="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",HARBOR_OMIT="cars,people,ground,roads")
elif mode=="route":
    for name in ["control","candidate"]:
        run(name,1,HARBOR_DRIVE="1",HARBOR_RELOAD="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1")
elif mode=="photos":
    for hour in [12,0]:
        folders={"control":[],"candidate":[]}
        for i in range(1,4):
            for name in (["control","candidate"] if i%2 else ["candidate","control"]):
                folder=run(name,i,hour,HD_READBACK="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",RAIL_STATIONS="1")
                if not folder:continue
                photos=sorted(folder.glob("*.raw"))
                assert len(photos)==9,len(photos)
                folders[name].append(folder)
        for file in sorted(folders["control"][0].glob("*.raw")):
            def array(name):
                return np.stack([np.fromfile(folder/file.name,dtype=np.uint8).reshape((768,1280,4))
                                 for folder in folders[name]]).astype(np.int16)
            a=array("control")
            b=array("candidate")
            amin,amax=a.min(axis=0),a.max(axis=0)
            bmin,bmax=b.min(axis=0),b.max(axis=0)
            # Fixed difference only if the ranges across the two sets do not overlap.
            outside=np.maximum(np.maximum(bmin-amax,amin-bmax),0)
            p=np.any(outside>8,axis=2)
            y,x=np.nonzero(p)
            box=(int(x.min()),int(y.min()),int(x.max()),int(y.max())) if len(x) else (-1,-1,-1,-1)
            print("PIXELS",hour,file.stem,len(a),len(b),int(np.sum(amax-amin>8)),int(np.sum(bmax-bmin>8)),
                   int(np.sum(np.abs(a[0]-b[0])>8)),int(np.sum(outside>8)),int(p.sum()),int(outside.max()),*box)
else:raise ValueError(mode)
assert not errors,errors
