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
# Ordinary includes prefetch. Other arms have no prefetch. -1 keeps the full mounted window.
# Vacant also clears the CPU roster after mission validation and skips traffic startup.
cases = {
    "normal": ("","",0,0), "noCars": ("","cars",0,0), "noPeople": ("","people",0,0),
    "noVisuals": ("","people,cars",0,0), "vacant": ("","people,cars",1,0),
}
for side in [-1,9,7,5,3,1,0]:
    cases[f"vacant{side}"] = (str(side),"people,cars",1,0)
for side in [-1,5,3,1,0]:
    cases[f"normal{side}"] = (str(side),"",0,0)
for side in [-1,5,3,1,0]:
    cases[f"local{side}"] = (str(side),"people,cars,rail",1,1)
for side in [-1,1,0]:
    cases[f"bare{side}"] = (str(side),"people,cars,rail,houses,trees,props",1,1)
rows = {k: [] for k in cases}
stages = ["00-outdoor-CPU-before-draw", "00-ready-before-draw", "01-first-completed-frame", "02-twelfth-completed-frame"]
counters = ["physicalBytes","mallocLiveBytes","deviceAllocatedBytes"]
failures = []
def sample(name, repeat):
    side, omit, vacant, local = cases[name]
    env = dict(base, HD_WINDOW=side, HARBOR_OMIT=omit, HD_VACANT=str(vacant), HD_LOCAL=str(local))
    dest = out / f"{name}-{repeat}"
    cmd = [str(root/"review"), "games/harbor-district/data/maps/smena", str(dest), "--startup-display"]
    proc = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=100)
    if proc.returncode:
        raise RuntimeError(proc.stdout[-1650:])
    d = plistlib.loads((dest/"resident-stages.plist").read_bytes())
    w = d["window"]
    cfg = d["scenario"]
    assert cfg == dict(width=1280,height=768,cars=0 if vacant else 330,npcs=0 if vacant else 121), cfg
    assert d["cityView"] == dict(metres=525,shadowWidth=1536,shadowHeight=1536,shadowMetres=84,castsShadow=True), d["cityView"]
    assert d["presentation"] == "triangles"
    if side and int(side) >= 0:
        assert w["base"] == int(side)**2, w
    assert (w["jobs"] == 0) == bool(side), w
    city = d["04-mounted-city-geometry"]
    row = dict(name=name,run=repeat,**w,**cfg,geoms=city["uniqueGeometries"],
               mesh=city["logicalSourceBytes"]+city["logicalIndexBytes"],
               nodes=d["03-post-measurement-scene-census"]["sceneNodes"])
    for tag,stage in zip(["cpu","ready","first","last"],stages):
        for short,metric in zip(["P","H","M"],counters):
            row[tag+short] = d[stage][metric]
    print("SAMPLE", json.dumps(row, separators=(",",":")))
    rows[name].append(row)

order = list(cases)
for repeat, names in enumerate([order, order[::-1], order[::2]+order[1::2]],1):
    for name in names:
        try:
            sample(name,repeat)
        except Exception as e:
            print("FAILED",name,repeat,str(e))
            failures.append((name,repeat))
for name,values in rows.items():
    if values:
        print("MEDIAN",name,*(statistics.median(v[k] for v in values) for k in
              ["base","detail","houses","jobs","readyP","firstP","lastP","firstH","firstM","mesh"]))
assert not failures, failures
