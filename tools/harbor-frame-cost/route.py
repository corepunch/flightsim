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
    "control": {}, "repeat": {},
    "rail": {"HD_STREAM_RAIL":"1"},
    "rear": {"CITY_DIRECTIONAL_STREAM":"1"},
    "lazy": {"HARBOR_LAZY_VEHICLES":"1"},
    "railLazy": {"HD_STREAM_RAIL":"1","HARBOR_LAZY_VEHICLES":"1"},
    "all": {"HD_STREAM_RAIL":"1","HARBOR_LAZY_VEHICLES":"1","CITY_DIRECTIONAL_STREAM":"1"},
    "noHouses": {"HARBOR_OMIT":"houses"},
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
    print("TRIAL",mode,name,iteration,hour,round(time.monotonic()-start,3))
    for line in proc.stdout.splitlines():
        if line.startswith(("MEM ","SCENE ","SETTLE ","LAUNCH ","ALIVE ","DRIVE ","QAHEAP ")):
            print(line)
    if proc.returncode or 'MEM twelve ' not in proc.stdout:
        print("FAILED",name,proc.returncode,proc.stdout[-650:])
        errors.append(name)
        return
    return folder

if mode=="cold":
    order=["control","rail","rear","lazy","railLazy","all"]
    for i,seq in enumerate((order,order[::-1],order[::2]+order[1::2]),1):
        for name in seq:
            run(name,i)
elif mode=="route":
    order=["control","rail","lazy","railLazy","all"]
    for i,seq in enumerate((order,order[::-1]),1):
        for name in seq:
            run(name,i,HARBOR_DRIVE="1",HARBOR_RELOAD="1",HARBOR_TURNS="1")
elif mode=="heap":
    for name in ["control","noHouses","all"]:
        run(name,1,HD_HEAP="1")
elif mode=="photos":
    for hour in [12,0]:
        for name in ["control","repeat","rail","lazy","railLazy","all"]:
            folder=run(name,1,hour,HD_READBACK="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1",RAIL_STATIONS="1")
            if not folder:continue
            if name=="control":ref=folder;continue
            photos=sorted(ref.glob("*.raw"))
            assert len(photos)==9,len(photos)
            for path in photos:
                a=path.read_bytes()
                b=(folder/path.name).read_bytes()
                assert len(a)==len(b)==1280*768*4
                diff=Counter(abs(x-y) for x,y in zip(a,b) if x!=y) if a!=b else {}
                print("FRAME",name,hour,path.stem,sum(diff.values()),sum(v for k,v in diff.items() if k>8),max(diff,default=0))
else:raise ValueError(mode)
assert not errors,errors
