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
# QA only. Use one mounted window and unmodified prefetch policy throughout.
cases = {
    "control": {},
    "noHousing": {"HD_NO_HOUSING":"1"},
    "plansOnly": {"HD_PLANS":"1"},
    "rawOutput": {"HD_RAW":"1"},
    "detached": {"HD_DETACHED":"1"},
    "packed": {"CITY_PACKED_BUILDINGS":"1"},
    "lazyCars": {"HARBOR_LAZY_VEHICLES":"1"},
    "combined": {"CITY_PACKED_BUILDINGS":"1","HARBOR_LAZY_VEHICLES":"1"},
    "zeroRigs": {"HARBOR_RIG_LIMIT":"0"},
    "noMotions": {"HARBOR_OMIT":"motions"},
    "noTextures": {"HARBOR_OMIT":"textures"},
    "noActorModels": {"HARBOR_OMIT":"people,cars"},
}
rows = {k: [] for k in cases}
stages = ["00-outdoor-CPU-before-draw", "00-ready-before-draw", "01-first-completed-frame", "02-twelfth-completed-frame"]
counters = ["physicalBytes","mallocLiveBytes","deviceAllocatedBytes"]
failures = []
def sample(name, repeat):
    env = dict(base, **cases[name])
    dest = out / f"{name}-{repeat}"
    cmd = [str(root/"review"), "games/harbor-district/data/maps/smena", str(dest), "--startup-display"]
    proc = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=100)
    if proc.returncode:
        raise RuntimeError(proc.stdout[-1650:])
    d = plistlib.loads((dest/"resident-stages.plist").read_bytes())
    w = d["window"]
    cfg = d["scenario"]
    assert cfg == dict(width=1280,height=768,cars=330,npcs=121), cfg
    assert d["cityView"] == dict(metres=525,shadowWidth=1536,shadowHeight=1536,shadowMetres=84,castsShadow=True), d["cityView"]
    assert d["presentation"] == "triangles"
    assert w["jobs"] and w["base"], w
    assert (w["houses"] == 0) == (name == "noHousing"), w
    assert (w["raw"] > 0) == (name == "rawOutput"), w
    assert (w["parts"] == 0) == (name in ["noHousing","plansOnly","rawOutput"]), w
    assert w["attached"] == (0 if name == "detached" else w["housingCells"]), w
    city = d["04-mounted-city-geometry"]
    assert bool(city["packedBuildingCells"]) == ("CITY_PACKED_BUILDINGS" in env)
    scene = d["06-mounted-scene-geometry"]
    row = dict(name=name,run=repeat,**w,**cfg,geoms=city["uniqueGeometries"],
               sceneMesh=scene["logicalSourceBytes"]+scene["logicalIndexBytes"],
               packedBytes=city["packedBuildingAllocatedBytes"],packedCells=city["packedBuildingCells"],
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
