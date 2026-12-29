#!/usr/bin/env python3
"""Fit the approved marine shells to the shared Mixamo tactics bind."""
import argparse
import ast
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

from cold_return_tactics import COMMON_ARMOR, CORPORAL_ARMOR, ARMOR_LIBRARY
from enemy_mesh import ATLAS_SIZE, EnemyMesh, Island, Layout, add, cross, dot, rigid, scale, smooth_shell_sides, stage, sub, unit

GAME = Path(__file__).resolve().parents[1]
SOURCE_CONTRACT = Path(__file__).with_name("tactics-mixamo-source.json")


def attribute(text, key):
    match = re.search(rf"\b{key} = (\[.*\])", text)
    if not match:
        raise ValueError(f"Missing USD property {key}")
    return ast.literal_eval(match[1])


def from_package(path, tmp):
    with zipfile.ZipFile(path) as archive:
        (tmp/"Source.usdc").write_bytes(archive.read("Actor.usdc"))
    return subprocess.check_output(["usdcat", str(tmp/"Source.usdc")], text=True)


def renamed(text):
    # Keep the canonical joint order and matrices, but use the aliases read by
    # BreachActor's capsules. Correspondence changes names, not motion.
    names = {"Spine2": "Chest"}
    for side, suffix in (("Left", "_L"), ("Right", "_R")):
        for original, runtime in (("Arm","Shoulder"),("UpLeg","UpperLeg"),("Leg","LowerLeg"),("Foot","Foot")):
            names[side+original] = runtime+suffix
    return re.sub(r'\b[A-Za-z][A-Za-z0-9_]*\b', lambda m: names.get(m[0],m[0]), text)


def armor(source, paths, matrices):
    """Preserve the selected triangles and UVs while fitting each rigid section in bind space."""
    model = EnemyMesh("Actor", "Hips", (0, 0, 0))
    model.joints = [(path, tuple(m[3][:3])) for path, m in zip(paths, matrices)]
    ids = {path.split("/")[-1]:i for i,path in enumerate(paths)}
    target = {name:model.joints[i][1] for name,i in ids.items()}
    names = [path.split("/")[-1] for path in attribute(source,"joints")]
    origin = {n:m[3][:3] for n,m in zip(names,attribute(source,"bindTransforms"))}
    points = attribute(source,"points")
    uv = attribute(source,"primvars:st")
    joints = attribute(source,"primvars:skel:jointIndices")[::2]
    if (attribute(source,"faceVertexIndices") != list(range(len(points))) or
            attribute(source,"faceVertexCounts") != [3]*(len(points)//3) or
            attribute(source,"primvars:skel:jointWeights") != [1,0]*len(points)):
        raise ValueError("Expected rigid, expanded triangles from the marine studies")

    # The study stands with bent arms. Align sleeves and greaves to the
    # outstretched bind using both ends, keeping their thickness independent.
    transforms = {}
    def segment(start, end, bone, child, width):
        axis = unit(sub(origin[end],origin[start]))
        span = sub(target[child],target[bone])
        rotation = quat_between(axis,span)
        length = math.dist(target[bone],target[child])/math.dist(origin[start],origin[end])
        def fit(p):
            d = sub(p,origin[start])
            axial = scale(axis,dot(d,axis))
            v = add(scale(axial,length),scale(sub(d,axial),width))
            return add(target[bone],qapply(rotation,v))
        transforms[start] = bone, fit

    def anchor(name, bone, center, size):
        transforms[name] = bone, lambda p:add(center,tuple(x*k for x,k in zip(sub(p,origin[name]),size)))

    anchor("Pelvis","Hips",target["Hips"],(.59,.68,.67))
    anchor("Chest","Spine2",target["Spine"],(.67,.73,.68))
    anchor("Helmet","Head",target["Head"],(.73,.73,.73))
    for sign, side, suffix in [(-1,"Right","_R"),(1,"Left","_L")]:
        segment("Thigh"+suffix,"Shin"+suffix,side+"UpLeg",side+"Leg",.51)
        segment("Shin"+suffix,"Foot"+suffix,side+"Leg",side+"Foot",.53)
        segment("Forearm"+suffix,"Wrist"+suffix,side+"ForeArm",side+"Hand",.56)
        foot = target[side+"Foot"]
        anchor("Foot"+suffix,side+"Foot",foot,(.54,foot[1]/origin["Foot"+suffix][1],.6))
        wrist = "Wrist"+suffix
        reach = unit(sub(target[side+"Hand"],target[side+"ForeArm"]))
        rotate = quat_between(unit(sub(origin[wrist],origin["Forearm"+suffix])),reach)
        hand = target[side+"Hand"]
        transforms[wrist] = side+"Hand", lambda p,q=rotate,h=hand,w=wrist: add(h,qapply(q,scale(sub(p,origin[w]),.53)))

        # The pauldron and sleeve share an upper-arm pivot in the studies.
        # The outer shell follows the clavicle so raising the gun clears the helmet.
        shoulder = "UpperArm"+suffix
        center = add(target[side+"Arm"],(sign*.129,.015,.028))
        origin[shoulder+"Shell"] = origin[shoulder]
        anchor(shoulder+"Shell",side+"Shoulder",center,(.67,.68,.65))
        segment(shoulder,"Forearm"+suffix,side+"Arm",side+"ForeArm",.57)

    # Connected triangle islands are rigid, even across seams with distinct UVs.
    neighbors = {}
    for i in range(0,len(points),3):
        triangle = points[i:i+3]
        for p in triangle:
            neighbors.setdefault(p,set()).update(triangle)
    shells = set()
    for name in names:
        if not name.startswith("UpperArm"):
            continue
        highest = max((p for p,j in zip(points,joints) if names[j]==name),key=lambda p:p[1])
        todo = [highest]
        while todo:
            p = todo.pop()
            if p not in shells:
                shells.add(p)
                todo.extend(neighbors[p]-shells)

    chart = model.chart("Armor","armor")
    chart.bounds = (0,0,ATLAS_SIZE,ATLAS_SIZE)
    panels = []
    for i in range(0,len(points),3):
        key = names[joints[i]] + ("Shell" if points[i] in shells else "")
        bone, fit = transforms[key]
        vertices = [fit(p) for p in points[i:i+3]]
        pixels = [(u*ATLAS_SIZE,(1-v)*ATLAS_SIZE) for u,v in uv[i:i+3]]
        # Reverse stage's triangle fans so the loft's four-corner side
        # panels and polygonal caps stay distinct even on a shared atlas.
        corners = list(zip(vertices, [rigid(ids[bone])]*3, pixels))
        if panels and panels[-1][0] == corners[0] and panels[-1][-1] == corners[1]:
            panels[-1].append(corners[2])
        else:
            panels.append(corners)
    chart.faces = [tuple(zip(*panel)) for panel in panels]
    smooth_shell_sides(chart, crease_angle=55)
    return model, Layout(1,(Island(0,0),))


def quat_between(a,b):
    b=unit(b)
    v=cross(a,b)
    q=(1+dot(a,b),*v)
    return unit(q)


def qapply(q,p):
    return add(p,scale(cross(q[1:],add(cross(q[1:],p),scale(p,q[0]))),2))


def source_package(cache, name):
    contract = json.loads(SOURCE_CONTRACT.read_text())
    entry = contract["takes"][name]
    path = cache / entry["file"]
    if path.parent != cache or not path.is_file():
        raise FileNotFoundError(f"Missing authorized Mixamo cache file: {entry['file']}")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    if digest != entry["sha256"]:
        raise ValueError(f"Mixamo cache hash changed for {entry['file']}")
    return path


def run_contract(source, paths, stride):
    """Check that the original gait repeats in place and preserves stance phase."""
    def samples(key):
        body=re.search(rf'{key}\.timeSamples\s*=\s*\{{([^}}]*)\}}',source)[1]
        return [ast.literal_eval(row) for row in re.findall(r'(?m)^\s+\d+: (\[.*\]),\s*$',body)]

    def multiply(a,b):
        u,v=a[1:],b[1:]
        return (a[0]*b[0]-dot(u,v),*add(add(scale(v,a[0]),scale(u,b[0])),cross(u,v)))

    rotations,translations=map(samples,("rotations","translations"))
    parents=[paths.index(p.rsplit("/",1)[0]) if "/" in p else -1 for p in paths]
    ids={p.rsplit("/",1)[-1]:i for i,p in enumerate(paths)}
    if len(rotations)!=23 or len(translations)!=len(rotations) or any(
        len(row)!=len(paths) for row in rotations+translations
    ):
        raise ValueError("Running take has mismatched joint samples")
    stance=[]
    for qs,ts in zip(rotations,translations):
        world_p,world_q=[],[]
        for q,p,parent in zip(qs,ts,parents):
            world_p.append(p if parent<0 else add(world_p[parent],qapply(world_q[parent],p)))
            world_q.append(q if parent<0 else multiply(world_q[parent],q))
        stance.append((world_p[ids["LeftFoot"]][2]-world_p[0][2],world_p[ids["LeftToeBase"]][1]))
    crossings=[i for i,((q,h),(Q,_)) in enumerate(zip(stance,stance[1:]))
               if q>=0>Q and h<=.06]
    if len(crossings)!=stride["strides"] or not crossings:
        raise ValueError("Running stride lacks its expected planted-foot passage")
    i=crossings[0]
    phase=(i+stance[i][0]/(stance[i][0]-stance[i+1][0]))/(len(stance)-1)
    if (math.dist(translations[0][0],translations[-1][0])>.001
        or any(1-abs(dot(unit(q),unit(Q)))>1e-5 for q,Q in zip(rotations[0],rotations[-1]))
        or not math.isclose(phase,stride["leftStance"],abs_tol=.001)):
        raise ValueError("Running take does not preserve the source loop/stance")
    print(f"Standard Run: {len(rotations)} samples, phase {phase:.5f}, {stride['metresPerSecond']:g} m/s source pace")


def attack(idle, paths):
    # Original short shouldered recoil, not advertised as an Adobe take.
    # Preserve the canonical leg offsets; constrain the arms to the forward
    # silhouette for the first 0.33s after a confirmed tactical action.
    first=lambda key: ast.literal_eval(re.search(rf'{key}\.timeSamples\s*=\s*\{{\s*0: (\[.*?\])',idle)[1])
    ids={path.rsplit("/",1)[-1]:i for i,path in enumerate(paths)}
    sample=first("rotations")
    trans=first("translations")
    for name in ("Hips","Spine","Spine1","Spine2","RightShoulder","LeftShoulder"):
        sample[ids[name]]=(1,0,0,0)
    out={}
    for i, kick in enumerate((0,.45,1,.65,.38,.20,.10,.045,0,0,0)):
        current=sample.copy()
        for side,s in (("Right",-1),("Left",1)):
            a,f=ids[side+"Arm"],ids[side+"ForeArm"]
            base=(s,0,0)
            q=quat_between(base,(s*.15,-.55,.69))
            reverse=(q[0],*(-x for x in q[1:]))
            current[a]=q
            current[f]=quat_between(base,qapply(reverse,(-s*.45,.45+.25*kick,.72)))
        out[i]=current
    def track(key, data):
        values="\n".join(f"            {i}: {a}," for i,a in data.items())
        return re.sub(rf'{key}\.timeSamples\s*=\s*\{{[^}}]*\}}',lambda _:key+".timeSamples = {\n"+values+"\n        }",idle)
    doc=track("rotations",out)
    values=f"\n            0: {trans},\n            10: {trans},\n        "
    doc=re.sub(r'translations\.timeSamples\s*=\s*\{[^}]*\}',lambda _:"translations.timeSamples = {"+values+"}",doc)
    return re.sub(r'endTimeCode = \d+', 'endTimeCode = 10', doc)


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out",type=Path,default=GAME/"data/people")
    parser.add_argument("--mixamo-cache",type=Path,required=True,help="authorized local cache containing the two SHA-256-pinned source packages")
    parser.add_argument("--body-only",action="store_true",help="emit only the squad bodies")
    opts=parser.parse_args()
    opts.out.mkdir(exist_ok=True,parents=True)
    cache = opts.mixamo_cache.expanduser().resolve()
    contract = json.loads(SOURCE_CONTRACT.read_text())
    stride = contract["run"]
    with tempfile.TemporaryDirectory(prefix="tactics-soldier-") as directory:
        tmp=Path(directory)
        idle, move=(from_package(source_package(cache, name),tmp) for name in ("idle-male","run-male"))
        paths=attribute(idle,"joints")
        matrices=attribute(idle,"bindTransforms")
        for field in ("joints","bindTransforms","restTransforms"):
            if attribute(idle,field)!=attribute(move,field):
                raise ValueError(f"Cannot share a bind: {field} differs")
        run_contract(move,paths,stride)
        facing='    double xformOp:rotateY = 180\n    uniform token[] xformOpOrder = ["xformOp:rotateY"]\n'

        def write(slot,doc,files=()):
            (tmp/"Tactics.usda").write_text(doc+"}\n")
            subprocess.run(["usdcat","Tactics.usda","-o","Tactics.usdc"],cwd=tmp,check=True)
            out=f"tactics-soldier-{slot}.usdz"
            subprocess.run(["usdzip",out,"Tactics.usdc",*files],cwd=tmp,check=True)
            (opts.out/out).write_bytes((tmp/out).read_bytes())

        base=renamed(idle).rsplit("}",1)[0].replace('def SkelRoot "Actor"\n{\n','def SkelRoot "Actor"\n{\n'+facing,1)
        # One idle take drives every suit. Alternate bodies need only the bind.
        bind=base.split('    def SkelAnimation "Motion"',1)[0].replace('        rel skel:animationSource = </Actor/Motion>\n','')
        for name in ARMOR_LIBRARY:
            source=GAME/"art/marines"/(name+".usdz")
            model,layout=armor(subprocess.check_output(["usdcat",source],text=True),paths,matrices)
            with zipfile.ZipFile(source) as archive:
                (tmp/"Atlas.png").write_bytes(archive.read("Atlas.png"))
            mesh=stage(model,layout,True).split('    def Mesh "Armor"',1)[1].rsplit("}",1)[0]
            mesh=('    def Mesh "Armor"'+mesh).replace("</Actor/Rig>","</Actor/Armature>")
            slot="idle" if name==COMMON_ARMOR else "corporal" if name==CORPORAL_ARMOR else name
            write(slot,(base if name==COMMON_ARMOR else bind)+mesh,["Atlas.png"])
        if not opts.body_only:
            write("move",renamed(move).rsplit("}",1)[0])
            sources=opts.out/"tactics-combat-sources.json"
            if not sources.is_file() or "attack" not in json.loads(sources.read_text()):
                write("attack",renamed(attack(idle,paths)).rsplit("}",1)[0])


if __name__=="__main__":
    main()
