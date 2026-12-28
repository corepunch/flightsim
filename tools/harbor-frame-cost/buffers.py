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
    "unpooled": {"HD_NO_POOL":"1"},
    "packed": {"CITY_PACKED_BUILDINGS":"1"},
    "packedPooled": {"CITY_PACKED_BUILDINGS":"1","HD_WITH_POOL":"1"},
    "mixed": {"HD_MIXED":"1"},
    "finalLOD": {"HD_FINAL_LOD":"1"},
    "noCanopy": {"HD_NO_CANOPY":"1"},
    "neutral": {"HD_NEUTRAL":"1"},
    "drain": {"HD_DRAIN":"1"},
    "lazy": {"HARBOR_LAZY_VEHICLES":"1"},
    "combo": {"HARBOR_LAZY_VEHICLES":"1","HD_FINAL_LOD":"1","HD_MIXED":"1"},
}
rows = {k: [] for k in cases}
stages = ["00-outdoor-CPU-before-draw", "00-ready-before-draw", "01-first-completed-frame", "02-twelfth-completed-frame"]
counters = ["physicalBytes","mallocLiveBytes","deviceAllocatedBytes"]
failures = []
def sample(name, repeat):
    env = dict(base, **cases[name])
    if repeat == 1:
        env.update(HD_READBACK="1",HD_HITS="1")
    dest = out / f"{name}-{repeat}"
    cmd = [str(root/"review"), "games/harbor-district/data/maps/smena", str(dest), "--startup-display"]
    proc = subprocess.run(cmd, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, timeout=100)
    if proc.returncode and not (dest/"resident-stages.plist").exists():
        raise RuntimeError(proc.stdout[-1650:])
    d = plistlib.loads((dest/"resident-stages.plist").read_bytes())
    w = d["window"]
    cfg = d["scenario"]
    assert cfg == dict(width=1280,height=768,cars=330,npcs=121), cfg
    assert d["cityView"] == dict(metres=525,shadowWidth=1536,shadowHeight=1536,shadowMetres=84,castsShadow=True), d["cityView"]
    assert d["presentation"] == "triangles"
    assert w["base"] == 137 and w["jobs"] == 80 and w["houses"] == 723 and w["detail"] == 25, w
    assert sum(abs(w[k]) for k in ("eyeX","eyeY","eyeZ"))>0, w
    assert bool(w["mixed"]) == ("HD_MIXED" in env), w
    assert (w["pooled"]==0)==(name in ("unpooled","packed")), w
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
    if proc.returncode:
        print("POST_ERROR", name, proc.returncode, proc.stdout[-340:])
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

def compare(name):
    raw=(out / f"{name}-1" / "frame.raw").read_bytes()
    hitfile=out / f"{name}-1" / "hits.plist"
    hits=plistlib.loads(hitfile.read_bytes()) if hitfile.exists() else None
    assert len(raw) == 1280*768*4
    return raw,hits
ref,refhits=compare("control")
assert refhits and len(refhits)==723 and any(refhits)
for name in cases:
    if not (out/f"{name}-1"/"frame.raw").exists(): continue
    cur,hits=compare(name)
    changed=over=worst=0
    if cur!=ref:
        for x,y in zip(cur,ref):
            if x!=y:
                changed+=1
                delta=abs(x-y)
                over+=int(delta>8)
                worst=max(worst,delta)
    mismatches=-1 if not hits else sum(a!=b for a,b in zip(hits,refhits))
    print("CHECK",name,changed,over,worst,sum(bool(h) for h in hits) if hits else -1,mismatches)

assert not failures, failures
