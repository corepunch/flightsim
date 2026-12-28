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
cases = {"full":{},"noPeople":{"HARBOR_OMIT":"people"},"noCars":{"HARBOR_OMIT":"cars"},"noBuildings":{"HARBOR_OMIT":"houses"},"noStreet":{"HARBOR_OMIT":"ground,roads"},"noVehiclesPeople":{"HARBOR_OMIT":"cars,people"},"noProps":{"HARBOR_OMIT":"props,trees"},"noRail":{"HARBOR_OMIT":"rail"}}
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
        if line.startswith(("GROUP ","ALL ","COUNTS ","METHODS ","GRAPH ","AGENTS ","COLDINIT ","COLDREADY ","COLDFIRST ","MEM ","SCENE ","SETTLE ","LAUNCH ","ALIVE ","DRIVE ","QAHEAP ")):
            print(line)
    if proc.returncode or 'MEM twelve ' not in proc.stdout:
        print("FAILED",name,proc.returncode,proc.stdout[-650:])
        errors.append(name)
        return
    return folder

cases["noStreetActors"]={"HARBOR_OMIT":"people,cars,ground,roads"}
cases["noStreetActorsHouses"]={"HARBOR_OMIT":"people,cars,ground,roads,houses"}
variants=['full','noStreet','noVehiclesPeople','noBuildings','noStreetActors']
if mode=='residency':
    for i in range(1,4):
        for name in (variants if i%2 else list(reversed(variants))):
            run(name,i,HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1")
elif mode=='heaps':
    for name in variants:
        run(name,1,HD_AT_TURN="1",HARBOR_TURNS="1",HARBOR_PHOTO_MODE="1")
else: raise ValueError(mode)
assert not errors,errors
