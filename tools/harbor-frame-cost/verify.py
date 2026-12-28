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
    "initial":{"HD_FIRST_WINDOW":"1"},
    "rail":{"HD_STREAM_RAIL":"1"},
    "both":{"HD_FIRST_WINDOW":"1","HD_STREAM_RAIL":"1"},
    "noHouses":{"HARBOR_OMIT":"houses"},
    "noMask":{"HD_NO_NIGHT":"1"},
    "noPhoto":{"HD_NO_PHOTOS":"1"},
    "noShader":{"HD_NO_MODIFIERS":"1"},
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

if mode=="cold":
    order=["control","initial","rail","both"]
    for i,seq in enumerate((order,order[::-1],order[::2]+order[1::2]),1):
        for name in seq:
            run(name,i)
elif mode=="route":
    order=["control","both"]
    for i,seq in enumerate((order,order[::-1]),1):
        for name in seq:
            run(name,i,HARBOR_DRIVE="1",HARBOR_RELOAD="1",HARBOR_TURNS="1")
elif mode=="history":
    # Profile ONLY this review process, at a frozen complete 12th frame.
    # No addresses, contents or raw trace files in logs or artifacts.
    import re
    import tempfile
    for name in ["control","noShader"]:
        env=dict(base,**cases[name],HD_HISTORY="1",MallocStackLogging="1")
        cmd=[str(root/"review"), "games/harbor-district/data/maps/smena", str(out/("trace-"+name)), "--startup-display"]
        with tempfile.TemporaryFile() as err:
            p=subprocess.Popen(cmd,env=env,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=err,text=True)
            try:
                for line in p.stdout:
                    if line.strip()!="TRACE_READY":continue
                    print("TRACING",name)
                    for pattern in [".*String.*[32k+]",".*[128k+]"]:
                        trace=subprocess.run(["/usr/bin/malloc_history",str(p.pid),"-callTree","-ignoreThreads",pattern],
                              env=base,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,text=True,timeout=125)
                        records=trace.stdout.splitlines()
                        print("TREE",name,pattern,trace.returncode,len(records))
                        emitted=0
                        for q in records:
                            if not re.search(r"\(in [A-Za-z0-9._ -]+\)|[0-9] (?:bytes|KB|MB)|[0-9] allocations|[0-9] nodes|^Call graph",q):continue
                            if not re.search(r"String|SceneKit|C3D|Shader|[cC]ompile|Metal|MTL|pipeline|[cC]ache|GLSL|[Ll]ibrary",q) and emitted>12:continue
                            q=re.sub(r"0x[0-9a-fA-F]+","",q)
                            q=re.sub(r"/\S+","",q)
                            q=re.sub(r"\s+"," ",q)
                            print("STACK",name,q[:220])
                            emitted+=1
                            if emitted>=130:break
                    break
            finally:
                if p.poll() is None:
                    p.stdin.write("\n");p.stdin.flush()
                p.wait(timeout=60)
                print("TRACE_EXIT",name,p.returncode)
elif mode=="heap":
    for name in ["control","noShader","noMask","noPhoto","both"]:
        run(name,1,HD_HEAP="1")
elif mode=="photos":
    for hour in [12,0]:
        for name in ["control","repeat","initial","rail","both"]:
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
                if max(diff,default=0)>8:
                    pts={j//4 for j,(x,y) in enumerate(zip(a,b)) if abs(x-y)>8}
                    xs=[j%1280 for j in pts]
                    ys=[j//1280 for j in pts]
                    print("REGION",name,hour,path.stem,len(pts),min(xs),min(ys),max(xs),max(ys))
else:raise ValueError(mode)
assert not errors,errors
