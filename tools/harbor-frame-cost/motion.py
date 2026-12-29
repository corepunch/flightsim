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
for i,names in [(1,['control','candidate']),(2,['candidate','control']),(3,['control','candidate']),(4,['candidate','control'])]:
    omit={3:'cars,people',4:'cars,people,ground,roads'}.get(i,'')
    for name in names:
        run(name,i,HD_TRACK="1",HD_GROUPS="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",HARBOR_OMIT=omit)
assert not errors,errors
