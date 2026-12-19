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
FINISHES = {
    "weave": (37, 46, 52), "stripe": (203, 122, 42), "dark": (30, 40, 45),
    "visor": (28, 121, 145), "steel": (124, 149, 152), "id": (218, 223, 208),
    "vent": (43, 61, 70),
}
MARINE_RED = dict(FINISHES, rig=(119, 49, 42), plate=(171, 49, 37), ceramic=(203, 83, 60))
CORPORAL_GREEN = dict(FINISHES, rig=(45, 93, 52), plate=(54, 133, 65), ceramic=(89, 169, 79))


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

    # Different shell layers carry their own bone weights. The broad collar
    # and pauldrons sit on the clavicles rather than following the arm swing.
    upright("Abdominal bellows","Spine",0,0,[(.99,.148,.106,8),(1.095,.174,.127,8),
            (1.245,.164,.114,8)],"weave",("dark","rig"))
    upright("Segmented hip belt","Hips",0,-.007,[(.985,.163,.125,8),(1.035,.188,.139,8),
            (1.1,.181,.143,8),(1.122,.170,.130,8)],"rig",("dark","plate"))
    upright("Armoured cuirass","Chest",0,-.02,[(1.161,.171,.124,8),(1.272,.240,.154,8),
            (1.412,.248,.146,8),(1.494,.169,.112,8)],"plate",("dark","ceramic"))
    upright("Sternum protection","Chest",0,.121,[(1.205,.108,.041,8),(1.282,.151,.064,8),
            (1.403,.181,.057,8),(1.446,.126,.040,8)],"ceramic",("rig","ceramic"))
    upright("Chest regulator","Chest",0,.174,[(1.218,.057,.032,4),(1.278,.071,.032,4)],"dark",("rig","stripe"))
    upright("Rear power yoke","Chest",0,-.185,[(1.17,.102,.056,8),(1.3,.148,.076,8),
            (1.468,.143,.075,8),(1.516,.109,.053,8)],"rig",("weave","steel"))
    for s, side in ((-1,"Right"),(1,"Left")):
        upright(side+" radiator pack","Chest",s*.120,-.208,[(1.236,.047,.061,6),
                (1.275,.068,.071,6),(1.459,.065,.066,6),(1.512,.052,.056,6)],"vent",("dark","ceramic"))
        upright(side+" tool cartridge","Hips",s*.139,.083,[(.999,.037,.048,4),
               (1.104,.038,.045,4)],"rig",("dark","stripe"))
        upright(side+" armoured pauldron",side+"Shoulder",s*.241,-.056,[(1.356,.095,.086,8),
             (1.413,.132,.102,8),(1.502,.127,.100,8),(1.555,.074,.073,8)],"stripe" if s<0 else "ceramic",
             ("dark","id" if s<0 else "ceramic"))
        upright(side+" pauldron flange",side+"Shoulder",s*.250,-.056,[(1.354,.105,.093,8),
             (1.393,.122,.098,8),(1.409,.119,.097,8)],"dark",("rig","plate"))
    upright("Gorget","Chest",0,-.036,[(1.446,.119,.106,8),(1.520,.106,.096,8),
            (1.565,.080,.075,8)],"rig",("weave","steel"))
    upright("Ceramic expedition helmet","Head",0,-.031,[(1.566,.082,.084,8),(1.639,.121,.113,8),
            (1.745,.127,.120,8),(1.814,.100,.099,8),(1.857,.057,.058,8)],"plate",("dark","ceramic"))
    upright("Recessed face glass","Head",0,.064,[(1.63,.081,.028,8),
            (1.657,.106,.046,8),(1.716,.108,.052,8),(1.734,.079,.036,8)],"visor",("dark","steel"))
    upright("Breather housing","Head",0,.070,[(1.564,.062,.060,6),(1.591,.092,.057,6),
            (1.635,.095,.051,6)],"vent",("dark","plate"))
    upright("Crown transponder","Head",0,-.026,[(1.814,.041,.067,4),
            (1.846,.039,.061,4)],"id")
    for s,side in ((-1,"Right"),(1,"Left")):
        arm, fore, hand = [pts[side+k] for k in ("Arm","ForeArm","Hand")]
        upper,lower,foot = [pts[side+k] for k in ("UpLeg","Leg","Foot")]
        upright(side+" headset armor","Head",s*.108,-.038,[(1.626,.019,.079,4),
                (1.677,.026,.076,4),(1.744,.022,.060,4)],"rig",("dark","plate"))
        form(side+" flex upper arm",side+"Arm",arm,fore,[(0,.073,.068,8),(.09,.086,.080,8),
             (.282,.055,.049,8)],"weave")
        form(side+" actuator arm plate",side+"Arm",arm,fore,[(.105,.075,.075,8),(.148,.087,.086,8),
             (.218,.081,.069,8),(.248,.062,.058,8)],"plate",("rig","steel"))
        form(side+" gauntlet shell",side+"ForeArm",fore,hand,[(-.031,.057,.051,8),
             (.055,.074,.069,8),(.162,.069,.061,8),(.272,.042,.044,8)],"rig",("dark","ceramic"))
        form(side+" glove",side+"Hand",hand,add(hand,(s*.10,0,0)),[(-.030,.028,.044,8),
             (.043,.039,.049,8),(.10,.024,.036,8)],"dark")
        form(side+" flex thigh",side+"UpLeg",upper,lower,[(-.055,.084,.093,8),(.079,.090,.100,8),
             (.41,.067,.075,8),(.478,.057,.063,8)],"weave")
        flank=(s*.048,0,.043)
        form(side+" suspended thigh guard",side+"UpLeg",add(upper,flank),add(lower,flank),
            [(.041,.062,.062,8),(.103,.078,.073,8),(.296,.070,.062,8),(.377,.046,.048,8)],
            "plate",("ceramic","rig"))
        upright(side+" articulation knee",side+"Leg",lower[0]+s*.012,lower[2]+.074,[(.454,.052,.040,8),
                (.515,.074,.050,8),(.568,.063,.043,8)],"ceramic",("dark","steel"))
        flank=(s*.023,0,.016)
        form(side+" reactor shielding greave",side+"Leg",add(lower,flank),add(foot,flank),
            [(.037,.053,.064,8),(.118,.083,.090,8),(.287,.067,.073,8),(.413,.050,.055,8)],
            "plate",("dark","ceramic"))
        upright(side+" overshoe",side+"Foot",foot[0]+s*.007,.017,[(0,.067,.122,8),(.034,.072,.126,8),
                (.078,.069,.114,8),(.145,.055,.068,8)],"dark",("weave","rig"))
        upright(side+" boot toecap",side+"Foot",foot[0]+s*.007,.074,[(.043,.061,.063,8),
                (.079,.063,.067,8),(.100,.051,.056,8)],"rig",("dark","steel"))
    return model


def paint(charts, layout, palette):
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
        color=palette[chart.surface]
        for y in range(h):
            for x in range(w):
                weave=((x^y)&1)*5-3 if chart.surface=="weave" else 0
                rail=((x+2*y)%13==0)*3
                if chart.surface=="vent" and (y if not island.turned else x)%5<2:
                    rail-=14
                if chart.surface=="ceramic" and rng.random()<.030:
                    rail-=25
                glow=0
                if chart.surface=="visor":
                    glow=23 if int(h*.30)<=y<=int(h*.40) else -13 if y>h*.68 else 0
                value=rng.randrange(-8,9)+weave+rail+glow
                patch.putpixel((x,y),tuple(max(0,min(255,c+value)) for c in color))
        draw=ImageDraw.Draw(patch)
        if chart.surface in {"plate","rig","stripe","steel","ceramic"} and w>=11 and h>=11:
            line=tuple(max(0,c-22) for c in color)
            edge=tuple(min(255,c+19) for c in color)
            draw.rectangle((3,3,w-4,h-4),outline=line)
            draw.line((4,4,w-5,4),fill=edge)
            for x in (4,w-5):
                for y in (5,h-5):
                    draw.point((x,y),fill=edge)
            if chart.surface=="stripe" and w>=15 and h>=14:
                # Broad safety marks and an identification tick, not an emblem.
                draw.line((4,h-6,w-5,h-6),fill=(43,55,59),width=2)
                draw.line((4,6,w-5,6),fill=(237,196,126),width=1)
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
    parser.add_argument("--body-only",action="store_true",help="emit only the mesh-bearing idle package")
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
            COLORS.update({n:"#%02x%02x%02x"%rgb for n,rgb in MARINE_RED.items()})
            paint_guide(model.charts,layout,opts.guide)
        paint(model.charts,layout,MARINE_RED).save(tmp/"Atlas.png",optimize=True)
        paint(model.charts,layout,CORPORAL_GREEN).save(opts.out/"tactics-soldier-corporal.png",optimize=True)
        mesh=stage(model,layout,True).split('    def Mesh "Armor"',1)[1].rsplit("}",1)[0]
        mesh=('    def Mesh "Armor"'+mesh).replace("</Actor/Rig>","</Actor/Armature>")
        facing='    double xformOp:rotateY = 180\n    uniform token[] xformOpOrder = ["xformOp:rotateY"]\n'
        packages=[("idle",idle)]
        if not opts.body_only:
            packages.append(("move",move))
            sources=opts.out/"tactics-combat-sources.json"
            if not sources.is_file() or "attack" not in json.loads(sources.read_text()):
                packages.append(("attack",attack(idle,paths)))
        for name,clip in packages:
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
