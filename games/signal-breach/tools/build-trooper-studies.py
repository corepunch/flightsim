#!/usr/bin/env python3
"""Build six interchangeable armored shells on the current 65-joint Mixamo bind."""
import argparse
import importlib.util
import math
from pathlib import Path
import subprocess
import tempfile

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps
from enemy_mesh import (
    ATLAS_SIZE, BLEED, EnemyMesh, add, bleed_island, cross, loft, packed_layout,
    rigid, section, stage, sub, transform, unit,
)

def load(name, file):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(file))
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

soldier = load("tactics_soldier", "build-tactics-soldier.py")
# Chest width, shoulder width/depth, crown width, leg width, shell sides.
STUDIES = {
    "bulwark": (.272, .184, .137, .111, .093, 8),
    "warden":  (.224, .140, .100, .099, .077, 8),
    "breaker": (.286, .187, .146, .100, .101, 6),
    "medic":   (.218, .128, .106, .113, .081, 8),
    "specter": (.195, .101, .091, .088, .070, 6),
    "forge":   (.244, .144, .133, .127, .092, 8),
}
ART = soldier.GAME / "art"
# Artwork bounds measured against the square, high-resolution Sentry paint source.
# Large markings belong on a few authored panels, not scattered across
# every chart. Plain coat rectangles are sampled from enamel-only regions.
COAT_BOUNDS = (
    (.12,.06,.67,.40), (.13,.21,.76,.81), (.26,.02,.73,.18),
    (.16,.04,.84,.30), (.14,.06,.84,.31), (.13,.06,.67,.34),
)
PAINT_SCALE = 2
SENTRY_SWATCHES = {
    "alloy": ((.040,.323,.127,.369), (.625,.748,.698,.775)),
    "joint": ((.319,.153,.391,.201), (.184,.155,.235,.198)),
    "vent": ((.790,.653,.973,.792),),
    "optic": ((.770,.835,.784,.849),),
    "caution": ((.476,.361,.515,.377), (.488,.499,.513,.529)),
}

def mesh(paths, matrices, name):
    width, shoulder, shoulder_depth, head, legs, sides = STUDIES[name]
    model = EnemyMesh("Actor", "Hips", (0, 0, 0))
    model.joints = [(path, tuple(float(v) for v in m[3][:3])) for path, m in zip(paths, matrices)]
    ids = {p.rsplit("/", 1)[-1]:i for i,(p,_) in enumerate(model.joints)}
    pts = {n:model.joints[i][1] for n,i in ids.items()}

    def form(label, bone, p, q, rings, mat="coat", caps=None, faces=8):
        axis = unit(sub(q,p))
        basis = unit(cross((0,0,1) if abs(axis[1])>.8 else (0,1,0), axis))
        loft(model,label,[section(w,d,t,.42,sides=faces) for t,w,d in rings],
             transform(p,basis,cross(axis,basis),axis),
             [rigid(ids[bone])]*len(rings), mat, caps or (mat,mat))

    def vertical(label,bone,x,z,rings,mat="coat",caps=None,faces=8):
        form(label,bone,(x,0,z),(x,1,z),rings,mat,caps,faces)

    vertical("Flex pressure seal","Spine",0,0,[(.99,.148,.106),(1.095,.170,.130),(1.241,.168,.126)],"joint")
    vertical("Belt with armored hip ring","Hips",0,-.013,[(.970,.155,.111),(1.041,.194,.142),
             (1.116,.165,.135)],"alloy",("joint","coat"),sides)
    vertical("Main forged cuirass","Spine2",0,-.015,[(1.134,width*.64,.112),(1.260,width,.170),
             (1.412,width*1.04,.174),(1.496,width*.67,.121)],"coat",("joint","coat"),sides)
    vertical("Chest glacis","Spine2",0,.125,[(1.234,width*.52,.059),(1.318,width*.82,.085),
             (1.428,width*.91,.070),(1.475,width*.61,.045)],"mark",("alloy","coat"),sides)
    vertical("Gorget","Spine2",0,-.010,[(1.432,.141,.133),(1.521,.129,.117),(1.568,.092,.084)],"alloy",("joint","coat"))
    for s,side in ((-1,"Right"),(1,"Left")):
        x = s*(.22+shoulder*.20)
        vertical(side+" lower shoulder seal",side+"Shoulder",x,-.018,
                 [(1.330,shoulder*.62,shoulder_depth*.78),(1.435,shoulder*.80,shoulder_depth)],"joint")
        vertical(side+" forged shell",side+"Shoulder",x,-.026,
                 [(1.352,shoulder*.83,shoulder_depth*.82),(1.435,shoulder,shoulder_depth),
                  (1.537,shoulder*.93,shoulder_depth*.95),(1.620 if name in {"bulwark","breaker"} else 1.573,
                   shoulder*.58,shoulder_depth*.65)],"coat",("alloy","mark" if s<0 else "coat"),sides)
        arm,elbow,wrist = [pts[side+k] for k in ("Arm","ForeArm","Hand")]
        hip,knee,ankle = [pts[side+k] for k in ("UpLeg","Leg","Foot")]
        form(side+" Upper flex sleeve",side+"Arm",arm,elbow,[(.018,.072,.062),(.132,.082,.078),
             (.292,.058,.056)],"joint")
        form(side+" Powered gauntlet",side+"ForeArm",elbow,wrist,[(-.020,.065,.060),(.057,legs*.96,.083),
             (.173,legs*.86,.072),(.263,.044,.043)],"coat",("joint","alloy"),sides)
        form(side+" glove",side+"Hand",wrist,add(wrist,(s*.10,0,0)),[(-.010,.029,.038),
             (.043,.039,.043),(.092,.025,.031)],"joint")
        form(side+" armored thigh",side+"UpLeg",hip,knee,[(-.028,.079,.090),(.090,legs,.105),
             (.291,legs*.89,.086),(.448,.061,.064)],"coat",("joint","alloy"),sides)
        vertical(side+" Kinematic knee",side+"Leg",knee[0]+s*.008,knee[2]+.057,
                 [(.454,.050,.044),(.526,legs*.86,.065),(.594,legs*.62,.049)],"mark",("alloy","coat"),sides)
        form(side+" Hard shell greave",side+"Leg",knee,ankle,[(.034,.055,.062),(.129,legs,.088),
             (.304,legs*.92,.082),(.429,.062,.064)],"coat",("alloy","joint"),sides)
        vertical(side+" Overshoe",side+"Foot",ankle[0],.022,[(.003,.070,.120),
                 (.038,legs*.95,.137),(.096,.071,.124),(.158,.059,.067)],"alloy",("joint","coat"))
        vertical(side+" Tread cap",side+"Foot",ankle[0],.094,[(.037,.064,.067),
                 (.077,.075,.075),(.098,.064,.059)],"coat",("joint","mark"),sides)
    top = 1.881 if name in {"warden","medic"} else 1.844
    vertical("Helmet shell","Head",0,-.022,[(1.559,head*.75,.083),(1.641,head*1.07,.116),
             (1.755,head*1.13,.124),(top-.028,head*.95,.102),(top,head*.63,.064)],
             "coat",("joint","mark"),sides)
    vertical("Recessed visor gasket","Head",0,.080,[(1.625,head*.80,.045),(1.662,head*1.0,.068),
             (1.731,head*1.07,.065),(1.759,head*.93,.039)],"joint",faces=sides)
    if name in {"bulwark","medic","forge"}:
        h = .060 if name == "medic" else .042
        vertical("Broad visor","Head",0,.108,[(1.659,head*.83,.047),(1.689,head,.048),
                 (1.690+h,head*.93,.039)],"optic",("joint","alloy"),sides)
    else:
        for s in (-1,1):
            vertical("Paired visor lamp "+str(s),"Head",s*head*.51,.116,
                     [(1.677,head*.32,.043),(1.699,head*.40,.050),(1.728,head*.37,.040)],"optic",
                     ("joint","alloy"),6)
    vertical("Pressure regulator","Head",0,.104,[(1.565,.060,.045),(1.599,.086,.061),
             (1.644,.075,.057)],"vent",("joint","alloy"),6)
    def pack(label,x,z,start,end,w,d,mat="coat",f=6):
        vertical(label,"Spine2",x,z,[(start,w*.77,d*.74),(start+.055,w,d),
                 (end-.055,w,d),(end,w*.77,d*.78)],mat,("alloy","mark"),f)
    if name == "bulwark":
        pack("Reactor box",0,-.214,1.116,1.621,.173,.108)
        for s in (-1,1):
            pack(f"Radiator outlet {s}",s*.123,-.323,1.203,1.545,.043,.033,"vent",4)
    elif name == "warden":
        pack("Signal case",0,-.190,1.193,1.559,.126,.075)
        pack("Shoulder comms mast",.113,-.228,1.429,1.903,.016,.018,"alloy",4)
        pack("Side signal receiver",-.121,-.252,1.341,1.548,.056,.046,"vent")
    elif name == "breaker":
        pack("Wide spaced armor canister L",-.121,-.235,1.130,1.685,.094,.100)
        pack("Wide spaced armor canister R", .121,-.235,1.130,1.685,.094,.100)
        pack("Central pressure gauge",0,.185,1.177,1.327,.057,.032,"caution")
    elif name == "medic":
        pack("Rescue pack",0,-.229,1.137,1.545,.148,.107,"mark",8)
        pack("Field supplies",.160,-.126,1.068,1.275,.067,.068,"alloy")
        pack("Respiratory hose guard",-.147,-.151,1.226,1.470,.041,.046,"vent")
    elif name == "specter":
        pack("Low profile battery",0,-.147,1.227,1.508,.109,.066,"alloy")
        pack("Helmet telemetry camera",.054,.131,1.445,1.597,.036,.036,"alloy",4)
        pack("Offset telemetry antenna",-.091,-.177,1.409,1.760,.014,.013,"joint",4)
    elif name == "forge":
        for s in (-1,1):
            pack(f"Coolant smokestack {s}",s*.106,-.216,1.211,1.859,.060,.072,"vent")
            pack(f"Capacitor {s}",s*.134,-.256,1.132,1.522,.074,.073)
        pack("Heat exchanger breastplate",0,.181,1.207,1.453,.133,.039,"vent",8)
    return model

def subimage(image, bounds):
    return image.crop(tuple(round(n*image.size[i%2]) for i,n in enumerate(bounds)))

def atlas(model, layout, paint, sentry, index):
    col,row = index%3,index//3
    field = subimage(paint,((col+.06)/3,(row+.06)/2,(col+.94)/3,(row+.94)/2))
    sheets = {key:[subimage(sentry,bounds) for bounds in boxes]
              for key,boxes in SENTRY_SWATCHES.items()}
    # Upsample the UV layout before any sampling: the USD still uses the
    # identical normalized packed coordinates. Paint stays at twice the
    # Sentry runtime resolution for readable human close-ups.
    p = PAINT_SCALE
    material = Image.new("RGB",(ATLAS_SIZE*p,ATLAS_SIZE*p),"#292930")
    for i,(chart,island) in enumerate(zip(model.charts,layout.islands)):
        w,h = (math.ceil(n*layout.density)+2*BLEED for n in chart.bounds[2:])
        if chart.surface in {"coat","mark"}:
            if chart.surface == "mark":
                # Keep the weathered stripe/large-scale details near the center.
                source = subimage(field,(.11,.16,.89,.89))
            else:
                panel = subimage(field,COAT_BOUNDS[index])
                x,y = ((i*17)%19)*.009,((i*13)%17)*.010
                source = subimage(panel,(x,y,x+.78,y+.78))
        else:
            samples=sheets[chart.surface]
            source=samples[(i//3)%len(samples)]
        # Keep structural details sharp and do not stretch the source scan.
        patch = ImageOps.fit(source,(w*p,h*p),Image.Resampling.LANCZOS)
        if island.turned:
            patch=patch.transpose(Image.Transpose.ROTATE_270)
        origin=tuple(p*v for v in (island.x-BLEED,island.y-BLEED))
        mask=Image.new("L",patch.size)
        draw=ImageDraw.Draw(mask)
        for _,_,uv in chart.faces:
            draw.polygon([sub((p*x,p*y),origin) for x,y in island.coordinates(chart,uv,layout.density)],fill=255)
        if chart.surface in {"coat","mark"} and min(patch.size)>17:
            # Lift actual Sentry scuffed alloy into a thin wear band only
            # around the UV boundary; the original enamel remains visible.
            edge = ImageChops.subtract(mask,mask.filter(ImageFilter.MinFilter(5)))
            steel = ImageOps.fit(sheets["alloy"][i%2],patch.size,Image.Resampling.BICUBIC)
            worn = patch.convert("L").point(lambda x: min(200,max(0,(x-26)*3)))
            patch.paste(steel,(0,0),ImageChops.multiply(worn,edge))
        # The packed layout reserves four physical gutter pixels at this
        # scale. Extend twice by two texels, without adding bare pixels.
        first = bleed_island(patch,mask)
        material.paste(patch,origin,bleed_island(patch,first))
    return material

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--paint",type=Path,required=True,help="2×3 source sheet arranged in study order")
    parser.add_argument("--mixamo-cache",type=Path,required=True,help="authorized local cache with the SHA-256-pinned idle source package")
    parser.add_argument("--out",type=Path,required=True,help="separate review assets; never overwrites live models")
    parser.add_argument("--only",choices=STUDIES)
    args=parser.parse_args()
    args.out.mkdir(exist_ok=True,parents=True)
    colors=Image.open(args.paint).convert("RGB")
    if colors.width!=colors.height or colors.width<768:
        raise ValueError("Expected a square high-resolution 3-column × 2-row paint sheet")
    sentry=Image.open(ART/"SentryPaint.png").convert("RGB")
    with tempfile.TemporaryDirectory(prefix="trooper-studies-") as directory:
        tmp=Path(directory)
        idle=soldier.from_package(soldier.source_package(args.mixamo_cache.expanduser().resolve(),"idle-male"),tmp)
        paths=soldier.attribute(idle,"joints")
        matrices=soldier.attribute(idle,"bindTransforms")
        doc=soldier.renamed(idle).rsplit("}",1)[0].replace('def SkelRoot "Actor"\n{\n',
          'def SkelRoot "Actor"\n{\n    double xformOp:rotateY = 180\n    uniform token[] xformOpOrder = ["xformOp:rotateY"]\n',1)
        for i,name in enumerate(STUDIES):
            if args.only and args.only!=name:
                continue
            model=mesh(paths,matrices,name)
            for chart in model.charts:
                chart.measure()
            layout=packed_layout(model.charts)
            atlas(model,layout,colors,sentry,i).save(tmp/"Atlas.png",optimize=True)
            data=stage(model,layout,True)
            armor=('    def Mesh "Armor"'+data.split('    def Mesh "Armor"',1)[1].rsplit("}",1)[0])
            (tmp/"Study.usda").write_text(doc+armor.replace("</Actor/Rig>","</Actor/Armature>")+"}\n")
            subprocess.run(["usdcat","Study.usda","-o","Study.usdc"],cwd=tmp,check=True)
            out=args.out.resolve()/(name+".usdz")
            subprocess.run(["usdzip",str(out),"Study.usdc","Atlas.png"],cwd=tmp,check=True)
            print(f"{name}: {len(model.charts)} UV islands, {layout.density*PAINT_SCALE} px/m at {ATLAS_SIZE*PAINT_SCALE}²")
if __name__=="__main__":
    main()
