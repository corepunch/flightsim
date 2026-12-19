#!/usr/bin/env python3
"""Build original tactics armor with the robot loft/UV tools and Harbor's Mixamo bind."""
import argparse
import ast
import json
import math
from pathlib import Path
import random
import re
import subprocess
import tempfile
import zipfile

from PIL import Image, ImageDraw

from enemy_mesh import (
    ATLAS_SIZE, BLEED, EnemyMesh, add, cross, loft, packed_layout, rigid, scale,
    section, stage, sub, transform, unit, dot,
)

GAME = Path(__file__).resolve().parents[1]
HARBOR = GAME.parent / "HarborDistrict/Data/People"
COLOR = {
    "weave": (57, 72, 81), "rig": (67, 87, 87), "plate": (86, 109, 112),
    "stripe": (194, 146, 70), "dark": (43, 53, 58), "visor": (40, 100, 114),
    "steel": (114, 132, 134), "id": (212, 213, 179),
}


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


def armor(paths, matrices):
    model = EnemyMesh("Actor", "Hips", (0, 0, 0))
    model.joints = [(path, tuple(float(v) for v in m[3][:3])) for path, m in zip(paths, matrices)]
    ids = {path.rsplit("/", 1)[-1]:i for i,(path,_) in enumerate(model.joints)}
    pts = {name:model.joints[i][1] for name,i in ids.items()}
    yaxis = (0,1,0)

    def form(name,bone,p,q,rings,material,ends=None):
        axis=unit(sub(q,p))
        ref=(0,0,1) if abs(axis[1])>.8 else yaxis
        u=unit(cross(ref,axis))
        v=cross(axis,u)
        loft(model,name,[section(w,d,t,.31,sides=n) for t,w,d,n in rings],
             transform(p,u,v,axis),[rigid(ids["Spine2" if bone == "Chest" else bone])]*len(rings), material, ends or (material,material))

    # Vertical geometry: X across the character, top-facing ID and shoulder
    # plates are visible from the oblique tactical camera.
    def upright(name,bone,x,z,rings,material,ends=None):
        form(name,bone,(x,0,z),(x,1,z),rings,material,ends)

    upright("Webbed belt and abdomen","Spine",0,0,[(.98,.145,.105,8),(1.08,.166,.11,8),
            (1.22,.16,.10,8)],"weave",("dark","rig"))
    upright("Vest casing","Chest",0,-.015,[(1.18,.169,.115,8),(1.27,.197,.13,8),
            (1.416,.202,.117,8),(1.485,.112,.094,8)],"rig",("dark","plate"))
    upright("Front plate","Chest",0,.098,[(1.239,.115,.041,8),(1.287,.155,.052,8),
            (1.415,.148,.055,8),(1.452,.108,.042,8)],"plate",("dark","id"))
    upright("Back pack","Chest",0,-.148,[(1.256,.108,.052,8),(1.29,.132,.068,8),
            (1.461,.123,.068,8),(1.496,.094,.045,8)],"dark",("weave","steel"))
    for s, side in ((-1,"Right"),(1,"Left")):
        upright(side+" utility pouch","Spine",s*.096,.108,[(1.089,.040,.034,4),
               (1.183,.041,.035,4)],"rig",("dark","stripe"))
    upright("Padded collar","Neck",0,-.036,[(1.445,.090,.082,8),(1.582,.068,.071,8)],"weave")
    upright("Helmet","Head",0,-.032,[(1.570,.075,.079,8),(1.65,.115,.108,8),
            (1.753,.121,.113,8),(1.826,.092,.087,8),(1.855,.055,.057,8)],"plate",("dark","rig"))
    upright("Helmet brow and visor","Head",0,.060,[(1.635,.071,.031,8),
            (1.658,.105,.044,8),(1.72,.100,.048,8),(1.734,.079,.031,8)],"visor",("dark","steel"))
    upright("Helmet identification strip","Head",0,-.032,[(1.852,.030,.047,4),
            (1.860,.028,.044,4)],"id")
    for s,side in ((-1,"Right"),(1,"Left")):
        arm, fore, hand = [pts[side+k] for k in ("Arm","ForeArm","Hand")]
        upper,lower,foot = [pts[side+k] for k in ("UpLeg","Leg","Foot")]
        form(side+" upper sleeves",side+"Arm",arm,fore,[(0,.068,.065,8),(.09,.083,.073,8),
             (.282,.048,.045,8)],"weave")
        form(side+" shoulder plate",side+"Arm",arm,fore,[(.028,.07,.07,8),(.075,.098,.090,8),
             (.151,.092,.081,8),(.193,.067,.058,8)],"stripe" if s<0 else "plate",("plate","dark"))
        form(side+" forearm guard",side+"ForeArm",fore,hand,[(-.037,.049,.048,8),
             (.057,.061,.055,8),(.18,.050,.042,8),(.270,.038,.036,8)],"rig",("dark","plate"))
        form(side+" tactical glove",side+"Hand",hand,add(hand,(s*.10,0,0)),[(-.030,.028,.044,8),
             (.044,.036,.049,8),(.10,.024,.036,8)],"dark")
        form(side+" fatigues",side+"UpLeg",upper,lower,[(-.07,.091,.100,8),(.079,.094,.106,8),
             (.41,.067,.075,8),(.478,.057,.063,8)],"weave")
        upright(side+" knee plate",side+"Leg",lower[0],lower[2]+.066,[(.472,.053,.029,8),
                (.515,.069,.032,8),(.566,.058,.027,8)],"plate",("dark","steel"))
        form(side+" shin shell",side+"Leg",lower,foot,[(.02,.054,.064,8),(.135,.072,.077,8),
             (.322,.054,.051,8),(.423,.049,.047,8)],"rig",("dark","plate"))
        upright(side+" boot",side+"Foot",foot[0],.014,[(0,.060,.110,8),(.029,.063,.113,8),
                (.082,.061,.101,8),(.148,.050,.064,8)],"dark",("weave","rig"))
    return model


def paint(charts, layout):
    # Paint the actual unwrapped surfaces, not a front/back projection. Keep
    # marks large enough to survive at phone gameplay scale.
    rng=random.Random(384)
    image=Image.new("RGB",(ATLAS_SIZE,ATLAS_SIZE),(36,45,49))
    for chart,island in zip(charts,layout.islands):
        x0,y0=island.x-BLEED,island.y-BLEED
        width,height=chart.bounds[2:]
        if island.turned:
            width,height=height,width
        w,h=(math.ceil(n*layout.density)+2*BLEED for n in (width,height))
        patch=Image.new("RGB",(w,h))
        color=COLOR[chart.surface]
        for y in range(h):
            for x in range(w):
                weave=((x^y)&1)*5-3 if chart.surface=="weave" else 0
                rail=((x+2*y)%13==0)*3
                glow=0
                if chart.surface=="visor":
                    glow=23 if int(h*.30)<=y<=int(h*.40) else -13 if y>h*.68 else 0
                value=rng.randrange(-8,9)+weave+rail+glow
                patch.putpixel((x,y),tuple(max(0,min(255,c+value)) for c in color))
        draw=ImageDraw.Draw(patch)
        if chart.surface in {"plate","rig","stripe","steel"} and w>=11 and h>=11:
            line=tuple(max(0,c-22) for c in color)
            edge=tuple(min(255,c+19) for c in color)
            draw.rectangle((3,3,w-4,h-4),outline=line)
            draw.line((4,4,w-5,4),fill=edge)
            for x in (4,w-5):
                for y in (5,h-5):
                    draw.point((x,y),fill=edge)
        image.paste(patch,(x0,y0))
    return image


def quat_between(a,b):
    b=unit(b)
    v=cross(a,b)
    q=(1+dot(a,b),*v)
    return unit(q)


def qapply(q,p):
    return add(p,scale(cross(q[1:],add(cross(q[1:],p),scale(p,q[0]))),2))


def run_contract(source, paths):
    """Check that the original gait repeats in place and preserves stance phase."""
    def samples(key):
        body=re.search(rf'{key}\.timeSamples\s*=\s*\{{([^}}]*)\}}',source)[1]
        return [ast.literal_eval(row) for row in re.findall(r'(?m)^\s+\d+: (\[.*\]),\s*$',body)]

    def multiply(a,b):
        u,v=a[1:],b[1:]
        return (a[0]*b[0]-dot(u,v),*add(add(scale(v,a[0]),scale(u,b[0])),cross(u,v)))

    rotations,translations=map(samples,("rotations","translations"))
    stride=json.loads((HARBOR/"motions.json").read_text())["male"]["run"]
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
    parser.add_argument("--out",type=Path,default=GAME/"Models")
    parser.add_argument("--guide",type=Path,help="write an editable UV reference PNG")
    opts=parser.parse_args()
    opts.out.mkdir(exist_ok=True,parents=True)
    with tempfile.TemporaryDirectory(prefix="tactics-soldier-") as directory:
        tmp=Path(directory)
        idle, move=(from_package(HARBOR/f"mixamo-{n}.usdz",tmp) for n in ("idle-male","run-male"))
        paths=attribute(idle,"joints")
        matrices=attribute(idle,"bindTransforms")
        for field in ("joints","bindTransforms","restTransforms"):
            if attribute(idle,field)!=attribute(move,field):
                raise ValueError(f"Cannot share a bind: {field} differs")
        run_contract(move,paths)
        model=armor(paths,matrices)
        for chart in model.charts:
            chart.measure()
        layout=packed_layout(model.charts)
        if opts.guide:
            from enemy_mesh import COLORS, paint_guide
            COLORS.update({n:"#%02x%02x%02x"%rgb for n,rgb in COLOR.items()})
            paint_guide(model.charts,layout,opts.guide)
        paint(model.charts,layout).save(tmp/"Atlas.png",optimize=True)
        mesh=stage(model,layout,True).split('    def Mesh "Armor"',1)[1].rsplit("}",1)[0]
        mesh=('    def Mesh "Armor"'+mesh).replace("</Actor/Rig>","</Actor/Armature>")
        facing='    double xformOp:rotateY = 180\n    uniform token[] xformOpOrder = ["xformOp:rotateY"]\n'
        for name,clip in (("idle",idle),("move",move),("attack",attack(idle,paths))):
            doc=renamed(clip).rsplit("}",1)[0]
            is_body=name=="idle"
            if is_body:
                doc=doc.replace('def SkelRoot "Actor"\n{\n','def SkelRoot "Actor"\n{\n'+facing,1)+mesh
            (tmp/"Tactics.usda").write_text(doc+"}\n")
            subprocess.run(["usdcat","Tactics.usda","-o","Tactics.usdc"],cwd=tmp,check=True)
            out=f"tactics-soldier-{name}.usdz"
            subprocess.run(["usdzip",out,"Tactics.usdc",*(["Atlas.png"] if is_body else [])],cwd=tmp,check=True)
            (opts.out/out).write_bytes((tmp/out).read_bytes())


if __name__=="__main__":
    main()
