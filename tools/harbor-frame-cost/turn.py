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
cases = {
    "control": {}, "singleLens":{"HD_SINGLE_LENS":"1"},
    "noHouses":{"HARBOR_OMIT":"houses"},
    "noActors":{"HARBOR_OMIT":"people,cars"},
    "noStreet":{"HARBOR_OMIT":"ground,roads"},
    "noRail":{"HARBOR_OMIT":"rail"},
    "noProps":{"HARBOR_OMIT":"props,trees"},
}
mode=sys.argv[1]
errors=[]
def run(name,iteration,hour=12,**updates):
    folder=out/f"{mode}-{name}-{iteration}-{hour}"
    env=dict(base,**cases[name],**updates)
    env['HARBOR_FIXED_HOUR']=str(hour)
    cmd=[str(root/"review"), "games/harbor-district/data/maps/smena", str(folder), "--startup-display"]
    start=time.monotonic()
    proc=subprocess.run(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=240)
    if proc.returncode and "AppleParavirtCommandBuffer" in proc.stdout:
        print("DRIVER_RETRY",mode,name,iteration,hour,flush=True)
        cmd[2]=str(folder)+"-retry"
        folder=pathlib.Path(cmd[2])
        proc=subprocess.run(cmd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=240)
    print("TRIAL",mode,name,iteration,hour,round(time.monotonic()-start,3))
    for line in proc.stdout.splitlines():
        if line.startswith(("COLDINIT ","COLDREADY ","COLDFIRST ","MEM ","SCENE ","SETTLE ","LAUNCH ","ALIVE ","DRIVE ","QAHEAP ")):
            print(line)
    if proc.returncode or 'MEM twelve ' not in proc.stdout:
        print("FAILED",name,proc.returncode,proc.stdout[-650:])
        errors.append(name)
        return
    return folder

if mode=="route":
    order=list(cases)
    for i,seq in enumerate((order,order[::-1]),1):
        for name in seq:
            run(name,i,HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1")
elif mode=="heap":
    for name in ("control","singleLens"):
        run(name,1,HD_HEAP="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1")
elif mode=="photos":
    import numpy as np
    for hour in [12,0]:
        folders=[run(name,1,hour,HD_READBACK="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",RAIL_STATIONS="1") for name in ["control","singleLens"]]
        if not all(folders):continue
        photos=sorted(folders[0].glob("*.raw"))
        assert len(photos)==9
        for path in photos:
            a,b=[np.fromfile(q/path.name,dtype=np.uint8).astype(np.int16) for q in folders]
            assert len(a)==len(b)==1280*768*4
            d=np.abs(a-b)
            print("FRAME","singleLens",hour,path.stem,int(np.sum(d>0)),int(np.sum(d>8)),int(d.max()))
else:raise ValueError(mode)
assert not errors,errors