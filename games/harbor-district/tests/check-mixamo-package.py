"""Ensure each Harbor appearance has its own atlas and uses its assigned clips."""
from collections import Counter, defaultdict
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import json
import math
import re
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools/characters"))
from atlas import PAD, SIZE, panels


def check_patterns(model, points, uv, indices, joints, weights, joint_paths):
    """Check paired trousers, both hand surfaces and the closed shoe meshes."""
    layout = panels(model)
    islands = []
    x0,y0,x1,y1=layout["hand"]
    assert x1-x0 == y1-y0, "Hand pattern must stay square"
    hand_tiles=set()
    hand_bones=set()
    arm_edges=Counter()
    sleeve_triangles=Counter()
    fastener=[]
    sleeve_bones=defaultdict(set)
    outer_sleeve=defaultdict(list)
    wrist_edges=Counter()
    hand_triangles=Counter()
    jacket_edges=Counter()
    front_uv={}
    tips=defaultdict(set)
    vertices={}
    legs = {(part,right):[] for part in ("legFront","legBack") for right in (True,False)}
    leg_centres=defaultdict(list)
    profiles=defaultdict(list)
    jacket_width, calf_width = [], []
    trouser_edges=Counter()
    contours=defaultdict(list)
    hems=defaultdict(list)
    palm=[]
    waist=[]
    shoe_vertices = {}
    shoe_edges = Counter()
    shoe_uvs = defaultdict(set)
    calf_low,calf_high=(.13,.30) if model=="player" else (.28,.55)
    for i,(u,v) in enumerate(zip(uv[::2],uv[1::2])):
        x,y = u*SIZE,(1-v)*SIZE
        matches = [part for part,(a,b,c,d) in layout.items()
                   if a+PAD-.01 <= x <= c-PAD+.01 and b+PAD-.01 <= y <= d-PAD+.01]
        assert len(matches)==1, f"Vertex {i} samples outside an atlas island"
        part = matches[0]
        if part == "coatFront":
            jacket_width.append(points[3*i])
            # Follow the visible centre seam from the waistband to the shirt.
            px,py,pz=points[3*i:3*i+3]
            a,b,c,d=layout[part]
            front_uv[i]=((x-a-PAD)/(c-a-2*PAD),(y-b-PAD)/(d-b-2*PAD))
            if model=="player":
                # Unfold the single painted half about its zipper for seam checks.
                across,height=front_uv[i]
                front_uv[i]=(.5+math.copysign(.5*across,px),height)
            if abs(px)<1e-5 and pz>0:
                fastener.append((py,*front_uv[i]))
            if 1.17 < points[3*i+1] < 1.21:
                waist.append(points[3*i])
        if part == "legFront" and calf_low < points[3*i+1] < calf_high and points[3*i] > 0:
            calf_width.append(points[3*i])
        a,b,c,d = layout[part]
        if part in ("arm","hand","shoe","coatFront","coatBack","legFront","legBack"):
            position=tuple(points[i*3:i*3+3])
            influences=zip(joints[i*4:i*4+4],weights[i*4:i*4+4])
            skin=tuple(sorted((j,w) for j,w in influences if w))
            vertices[i]=(position,skin)
            if part=="arm":
                sleeve_bones[position[0]>0].update(joint_paths[int(j)].split("/")[-1] for j,_ in skin)
                if abs(x-(a+c)/2)<.01:
                    outer_sleeve[position[0]>0].append((abs(position[0]),position[1]))
        trouser=part in ("legFront","legBack")
        right = x > (a+c)/2 if part=="hand" or (trouser and model!="player") else None
        islands.append((part,right))
        if model=="player" and part in ("face","coatFront","coatBack","legFront","legBack"):
            for side in (False,True):
                if points[3*i]==0 or (points[3*i]>0)==side:
                    profiles[part,side].append((x-a-PAD)/(c-a-2*PAD))
        if part=="hand":
            side="Left" if points[3*i]>0 else "Right"
            hand_tiles.add((side,right))
            if side=="Left" and abs((y-b-PAD)/(d-b-2*PAD)-.34)<.001:
                palm.append(position)
            fingers=set()
            for joint,_ in skin:
                bone=joint_paths[int(joint)].split("/")[-1]
                assert bone.startswith(side+"Hand") or bone==side+"ForeArm", "Wrong hand influence"
                hand_bones.add(bone)
                if bone.endswith("3"):
                    fingers.add(bone[len(side+"Hand"):-1])
            if fingers:
                tips[side].add(frozenset(fingers))
        elif trouser:
            if model=="player":
                # The two legs sample the same strip. Split the physical
                # paths at the centre plane for the shape checks below.
                right=(position[0]>0)==(part=="legFront")
                if abs(x-(a+c)/2)<.001 and abs(position[0])>.01:
                    leg_centres[part,right].append(((y-b-PAD)/(d-b-2*PAD),position[1]))
            legs[part,right].append(points[3*i])
            # The ankle cap shares U with the centre path but runs across
            # the underside. Only longitudinal edges measure cloth folds.
            offset=0 if model=="player" else (c-a-2*PAD)*.25
            cap=abs(y-(d-PAD))<.001 and abs(abs(x-(a+c)/2)-offset)<.001
            if (y-b-PAD)/(d-b-2*PAD)>.98 and not cap:
                hems[position[0]>0].append(position)
            if .08<position[1]<.69 and not cap:
                contours[part,right,u].append(position)
        if part=="shoe":
            if position[1] < .010:
                assert (x-a-PAD)/(c-a-2*PAD)>.90, "Sole outside the rubber strip"
            local=((x-a-PAD)/(c-a-2*PAD),(y-b-PAD)/(d-b-2*PAD))
            shoe_vertices[i]=(position,skin,local)
            shoe_uvs[position,skin].add(local)

    assert {part for part,_ in islands} == set(layout), "Unused or missing character artwork"
    # Measure the original artwork in panel coordinates. Compressing the
    # shoulder UVs into a thin chest strip loses the neckline and shirt.
    fastener.sort()
    center={"player":.5,"street":.497,"woman":.486,"local":.49}[model]
    assert all(abs(u-center)<.005 for _,u,_ in fastener), f"{model}: off-centre closure"
    assert fastener[0][2]>.99 and fastener[-1][2]<.015, f"{model}: incomplete jacket front"
    for (y,_,v),(next_y,_,next_v) in zip(fastener,fastener[1:]):
        if y>1.3:
            assert 1.3<(v-next_v)/(next_y-y)<3, f"{model}: stretched shirt UVs"
    # Measure the cooked garment in bind metres, independent of display scale.
    min_coat, min_leg = (.42,.14) if model == "woman" else (.47,.17)
    assert max(jacket_width)-min(jacket_width) >= min_coat, f"{model}: narrow jacket yoke"
    assert max(calf_width)-min(calf_width) >= min_leg, f"{model}: narrow trouser leg"
    assert max(waist)-min(waist) > (.40 if model=="player" else .32), "Pinched waist"
    assert .032 < max(y for _,y,_ in palm)-min(y for _,y,_ in palm) < .040, "Palm thickness"
    if model=="player":
        for side in (False,True):
            for part in ("face","coatFront","coatBack","legFront","legBack"):
                samples=profiles[part,side]
                assert min(samples)<.05 and max(samples)>.90, f"Missing mirrored {part} coverage"
            for part in ("legFront","legBack"):
                path=sorted(leg_centres[part,side])
                # Measured paint rows in the full-length trouser master.
                for row,low,high in ((107,.93,.98),(305,.80,.86),(680,.50,.56)):
                    v=row/1254
                    (a,y0),(b,y1)=next((a,b) for a,b in zip(path,path[1:]) if a[0]<=v<b[0])
                    assert low<y0+(y1-y0)*(v-a)/(b-a)<high, f"Misplaced {part} row {row}"
        assert max(jacket_width)-min(jacket_width) > .51, "Narrow bomber shoulders"
        assert max(waist)-min(waist) < .43, "Lost taper at the waistband"
        assert max(calf_width)-min(calf_width) >= .18, "Narrow work trousers"
        for side in (-1,1):
            # In bind space +Z points towards the toes. Measure the actual
            # cuff edges on both feet, excluding the underside cap.
            cuff=hems[side>0]
            knee=[p[0] for i,(p,_) in vertices.items() if islands[i][0] in ("legFront","legBack")
                  and side*p[0]>0 and .46<p[1]<.59]
            assert .135<max(knee)-min(knee)<.16, "Check knee taper"
            assert max(p[0] for p in cuff)-min(p[0] for p in cuff)>.18, "Narrow hem"
            heel=min(cuff,key=lambda p:p[2])
            instep=max(cuff,key=lambda p:p[2])
            assert .030<instep[1]-heel[1]<.050 and heel[1]>.035, "Check heel drop and sole clearance"
            # Compare the front hem to the shoe crown at the same depth.
            shoe=[p for p,_,_ in shoe_vertices.values() if side*p[0]>0]
            depth=min((p[2] for p in shoe),key=lambda z:abs(z-instep[2]))
            crown=max(p[1] for p in shoe if p[2]==depth)
            assert abs(depth-instep[2])<.015 and .008<crown-instep[1]<.030, "Check cuff overlap on shoe"
            cap=[p[2] for i,(p,_) in vertices.items() if islands[i][0]=="arm" and .115<side*p[0]<.225]
            assert -.095<(min(cap)+max(cap))/2<-.065, "Sleeve cap out of line with shoulder"
        toe=[p for p,_,_ in shoe_vertices.values() if p[0]>0]
        assert max(p[2] for p in toe)-min(p[2] for p in toe) > .325, "Short trainer"
        assert max(p[0] for p in toe)-min(p[0] for p in toe) > .15, "Narrow toe box"
    # The crease behind each knee should end before the kneecap.
    # Check actual depth and width changes on unequal length paths.
    for part,right in legs:
        paths=[sorted(path,key=lambda p:p[1]) for (panel,half,_),path in contours.items()
               if (panel,half)==(part,right)]
        assert len({len(path) for path in paths})>=3, "Uniform trouser loops"
        def recess(a,b,c,axis):
            t=(b[1]-a[1])/(c[1]-a[1])
            return abs(b[axis]-((1-t)*a[axis]+t*c[axis]))
        for lo,hi in ((.40,.63),(.11,.25)):
            bends=[(a,b,c) for path in paths for a,b,c in zip(path,path[1:],path[2:])
                   if lo<b[1]<hi]
            if model=="player":
                assert bends and max(recess(*bend,0) for bend in bends)<.012, "Bunched trouser outline"
                assert max(recess(*bend,2) for bend in bends)<.020, "Deep work trouser crease"
                continue
            assert any(recess(*bend,0)>.012 for bend in bends), "Straight trouser silhouette"
            assert any(recess(*bend,2)>.012 for bend in bends), "Missing denim fold"
    for side in ("Left","Right"):
        assert {(side,False),(side,True)} <= hand_tiles, f"Missing {side} palm or back"
        assert tips[side]=={frozenset(["Thumb"]),frozenset(["Index"]),frozenset(["Middle","Ring","Pinky"])}, \
            f"{side} hand must have a separate thumb, index and a single blended outer fingertip"
        for finger in ("Thumb","Index","Middle","Ring","Pinky"):
            assert all(side+"Hand"+finger+str(i) in hand_bones for i in (1,2,3)), f"Unweighted {side} {finger}"
    # Pedestrian legs have separate left and right artwork.
    for (part,right),xs in legs.items():
        if model!="player":
            assert xs and (sum(xs)>0)==(right==(part=="legFront")), f"Wrong leg half in {part}"
    assert {p[0]>0 for p,_,_ in shoe_vertices.values()}=={False,True}, "Missing shoe"

    for i in range(0,len(indices),3):
        triangle = [int(k) for k in indices[i:i+3]]
        island = islands[triangle[0]]
        assert all(islands[k]==island for k in triangle), "Triangle crosses a pattern boundary"
        part,_=island
        if model=="player" and part in ("legFront","legBack"):
            xs=[points[3*k] for k in triangle]
            assert min(xs)*max(xs)>=0, "Triangle crosses the mirrored trouser seam"
        if part in ("arm","hand","coatFront","coatBack"):
            # UV duplicates must still form one surface throughout a pose.
            a,b,c = (vertices[k] for k in triangle)
            edges=arm_edges if part=="arm" else wrist_edges if part=="hand" else jacket_edges
            edges.update(((a,b),(b,c),(c,a)))
            if part=="arm":
                sleeve_triangles[a[0][0]>0]+=1
            if part=="hand":
                hand_triangles[a[0][0]>0]+=1
        if part in ("legFront","legBack"):
            a,b,c=(vertices[k] for k in triangle)
            trouser_edges.update(((a,b),(b,c),(c,a)))
        if part == "shoe":
            signs = {points[k*3] > 0 for k in triangle if abs(points[k*3]) > 1e-6}
            assert len(signs)==1, "A shoe triangle crosses the center seam or mixes the feet"
            a,b,c = (shoe_vertices[k] for k in triangle)
            if model=="player":
                (u0,v0),(u1,v1),(u2,v2)=a[2],b[2],c[2]
                assert abs((u1-u0)*(v2-v0)-(v1-v0)*(u2-u0))>1e-7, "Collapsed trainer UV"
                assert max(u0,u1,u2)<.84 or min(u0,u1,u2)>.85, "Rubber crosses upper"
            a,b,c=a[:2],b[:2],c[:2]
            shoe_edges.update(((a,b),(b,c),(c,a)))
    assert 0<sum(trouser_edges.values())<=3*500, "Too many trouser triangles"
    assert all(n==1 and trouser_edges[b,a]==1 for (a,b),n in trouser_edges.items()), \
        "Open inseam, waistband or cuff"
    assert all(n==1 and shoe_edges[b,a]==1 for (a,b),n in shoe_edges.items()), \
        "Open shoe seam, mismatched skin values or reversed winding"
    for (position,_),samples in shoe_uvs.items():
        if model=="player" and .029<position[1]<.040:
            assert len(samples)==2, "Missing welt seam"
            upper,rubber=sorted(samples)
            assert upper[0]<.84 and .85<rubber[0]<.88, "Misplaced welt UV"
        else:
            assert len(samples)==1, "Unexpected UV split through the upper or sole"
    if model=="player":
        # Five lace ends at U=0, with the eyelets on top of the foot.
        for direction in (-1,1):
            top=[(p,uv) for p,_,uv in shoe_vertices.values() if direction*p[0]>0 and p[1]>.045]
            middle=sorted((p[2],v) for p,(u,v) in top if abs(u)<1e-5)
            assert len(middle)==8 and all(a[1]>b[1] for a,b in zip(middle,middle[1:])), "Broken tongue centreline"
            for z,v in middle:
                if .25<v<.60:
                    sides=[u for p,(u,_) in top if p[2]==z and u>.01]
                    assert len(sides)==2 and min(sides)>.39, "Eyelets spill down sidewall"
    for left,side in [(True,"Left"),(False,"Right")]:
        assert sleeve_triangles[left]==144, f"{model}: unexpected {side} sleeve density"
        assert sleeve_bones[left]=={side+j for j in ("Shoulder","Arm","ForeArm")}, "Sleeve skin"
        if model=="player":
            # Cross-sections in the bind pose. Check the rounded cap, elbow,
            # forearm and cuff on both sides, independent of painted folds.
            rings=defaultdict(list)
            for i,(p,_) in vertices.items():
                if islands[i][0]=="arm" and (p[0]>0)==left:
                    rings[abs(p[0])].append(p[1])
            widths=[max(ys)-min(ys) for _,ys in sorted(rings.items())]
            assert len(widths)==9 and .135<widths[1]<.15, "Bomber shoulder width"
            assert all(a>b for a,b in zip(widths[1:5],widths[2:6])), "Bunched upper sleeve"
            assert all(.090<w<.110 for w in widths[4:8]), "Bulky elbow or forearm"
            assert .074<widths[-1]<.085, "Cuff width"
            continue
        # A visible dip and rise in the silhouette at the elbow and above
        # the cuff must survive the cook, independently of printed wrinkles.
        for start,end in ((.38,.46),(.58,.65)):
            edge=sorted((x,y) for x,y in outer_sleeve[left] if start<x<end)
            assert len(edge)>=2 and edge[-1][1]-edge[0][1]>.008, f"{side} sleeve fold at {start}"
    assert all(n==1 and arm_edges[b,a]==1 for (a,b),n in arm_edges.items()), \
        "Open sleeve seam or reversed cuff winding"
    assert all(n==1 and jacket_edges[b,a]==1 for (a,b),n in jacket_edges.items()), \
        "Open jacket or reversed neckline winding"
    # The garment must remain connected across its UV and normal seams.
    # Welding by position AND weights also checks that seams stay shut in motion.
    neighbours=defaultdict(set)
    for a,b in jacket_edges:
        neighbours[a].add(b)
    parts=[]
    while neighbours:
        todo=[next(iter(neighbours))]
        component=set()
        while todo:
            vertex=todo.pop()
            component.add(vertex)
            todo.extend(neighbours.pop(vertex,set())-component)
        parts.append(component)
    assert len(parts)==1, "The neckline must join the jacket yoke"
    coat=[p for p,_ in parts[0]]
    # Matching positions alone miss a diagonal cut the wrong way. Reflect
    # every directed edge, including the diagonals inside each half.
    for edges in (jacket_edges,arm_edges):
        directed={(a,b) for (a,_),(b,_) in edges}
        for a,b in directed:
            assert a!=b and a[0]*b[0]>=0, f"{model}: jacket crosses its centre"
            assert ((-b[0],*b[1:]),(-a[0],*a[1:])) in directed, f"{model}: asymmetric jacket edge"
    collar_height=max(y for _,y,_ in coat)
    low,high=(1.565,1.585) if model=="player" else (1.54,1.565)
    assert low<collar_height<high, f"{model}: collar must rise behind the neck"
    # Trace the actual sewing line on each half of the front pattern.
    # The ribbed collar curves up where the other three have a pointed flap.
    band=model=="street"
    for side in (-1,1):
        def landmark(across,v):
            u=center+side*across*(center if side<0 else 1-center)
            key=min(front_uv,key=lambda k:math.dist(front_uv[k],(u,v)))
            assert math.dist(front_uv[key],(u,v))<.025, f"{model}: missing collar landmark"
            return vertices[key]
        zip_edge=landmark(.026 if band else .115,.19)
        notch=landmark(.034 if band else .25,.13)
        tip=landmark(.32 if band else .54,.11 if band else .165)
        fold=landmark(.414 if band else .48,.055)
        rim=landmark(.414 if band else .48,.019)
        ridge=landmark(.379 if band else .45,.018)
        lining=landmark(.379 if band else .45,0)
        chest=landmark(.54,.23)
        if model=="player":
            assert max(zip_edge[0][2],tip[0][2])<.145, "Projecting bomber lapel"
        for a,b in ((zip_edge,notch),(notch,tip),(tip,fold),(fold,rim)):
            assert (a,b) in jacket_edges, f"{model}: broken opening or collar edge"
        assert (notch,ridge) in jacket_edges, f"{model}: diagonal cuts across the collar fold"
        assert ridge[0][2]-lining[0][2]>.030, f"{model}: rim lies against the neck"
        assert tip[0][2]-chest[0][2]>.015, f"{model}: collar buried in the chest"
        _,ny,nz=notch[0]
        _,ty,tz=tip[0]
        assert (ty>ny if band else ty<ny-.015 and tz>nz+.005), f"{model}: wrong collar cut"
        assert rim[0][1]>1.53 and rim[0][1]>fold[0][1]+.04, f"{model}: flat collar"
    rims=Counter()
    for (a,b),n in wrist_edges.items():
        assert n==1, "Overlapping or reversed hand triangles"
        if not wrist_edges[b,a]:
            _,skin=a
            bone=joint_paths[int(skin[0][0])].split("/")[-1]
            assert len(skin)==1 and bone.endswith("ForeArm"), "Hand opens outside the cuff"
            rims[bone]+=1
    assert rims=={"LeftForeArm":10,"RightForeArm":10}, "Expected a single wrist rim per hand"
    assert all(0<hand_triangles[side]<=170 for side in (True,False)), "Oversized or missing chase-camera hand"


data = Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[1]/"data/people"
models = ("local","player","street","woman")
CAST_TRIANGLES = dict(player=2112, local=2520, street=2520, woman=2520)
# This digest pins the Mixamo joint paths and both transform arrays used by
# the shipped clips. Meshes and clips must keep this rig while art is replaced.
MIXAMO_RIG_SHA256 = "f7c6f5281888ee6f122cd11df46ae8b0036d27871870d873a7358dd56b367fac"
sets = json.loads((data/"motions.json").read_text())
def movement(take, pace, stance, strides=1):
    return {"take":take,"metresPerSecond":pace,"strides":strides,"leftStance":stance}

assert sets == {
    "male": {"idle":"idle-male","walk":movement("walk-male",1.087918,0.449501),
             "run":movement("run-male",4.416632,0.39692)},
    "female": {"idle":"idle-female","walk":movement("walk",1.017221,0.471491),
               "run":movement("run-female",1.976662,0.110481,3)},
    "jump": "jump",
}, "Incorrect motion assignment, source speed or stride markers"
clips = {"mixamo-idle-male":133,"mixamo-idle-player":133,"mixamo-walk-male":37,"mixamo-idle-female":300,
         "mixamo-run-male":22,"mixamo-walk":41,"mixamo-run-female":77,"mixamo-jump":27}
sources = (data/"animation-sources.txt").read_text().splitlines()
assert {"mixamo-"+line.split(":",1)[0] for line in sources} == set(clips)
car_takes = {"car-entry":35, "car-exit":35, "car-entry-right":47, "car-exit-right":47}
clips.update(car_takes)
entry = json.loads((data/"car-entry.json").read_text())
right = json.loads((data/"car-entry-right.json").read_text())
assert len(entry) == 36 and len(right) == 48
assert right[:len(entry)] == [
    {"offset":[-s["offset"][0],s["offset"][1]],"opening":s["opening"]} for s in entry
], "Passenger entry must mirror the left door and the approach to the seat"
assert right[-1] == entry[-1] and all(s["opening"] == 0 for s in right[len(entry):])
assert all(a["offset"][0] > b["offset"][0] for a,b in zip(right[35:],right[36:]))
motion_keys = {}
expected = {f"{key}.usdz" for key in (*models,*clips)} | {
    "animation-sources.txt","motions.json","car-entry.json","car-entry-right.json"
}
assert {p.name for p in data.iterdir()} == expected, "Missing or obsolete character assets"
textures = set()
rigs = set()
def usd_array(scene, name):
    match = re.search(rf"\b{re.escape(name)}\s*=\s*\[",scene)
    assert match, f"Missing USD array {name}"
    start = match.end()
    depth = 1
    for end in range(start,len(scene)):
        if scene[end] == "[": depth += 1
        elif scene[end] == "]":
            depth -= 1
            if depth == 0:
                return scene[start:end]
    raise AssertionError(f"Unclosed USD array {name}")

def usd_numbers(array):
    return [float(token) for token in re.findall(
        r"(?<![\w.])[-+]?(?:nan|inf|(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)",array,re.I)]

for key in (*models,*clips):
    with ZipFile(data/f"{key}.usdz") as z, tempfile.TemporaryDirectory() as tmp:
        assert z.namelist() == (["Actor.usdc","Body.jpg"] if key in models else ["Actor.usdc"])
        path = Path(tmp)/"Actor.usdc"
        path.write_bytes(z.read("Actor.usdc"))
        scene = subprocess.check_output(["usdcat",str(path)],text=True)
        signature = tuple(re.search(rf"^ *{field} = .*",scene,re.M)[0].split("=",1)[1]
                          for field in ("uniform token\\[\\] joints","uniform matrix4d\\[\\] bindTransforms",
                                        "uniform matrix4d\\[\\] restTransforms"))
        rigs.add(signature)
        if key == "mixamo-idle-male":
            digest = sha256("\n".join(value.strip() for value in signature).encode()).hexdigest()
            assert digest == MIXAMO_RIG_SHA256, "The canonical Mixamo joint paths or bind transforms changed"
        if key in models:
            texture = z.read("Body.jpg")
            with Image.open(BytesIO(texture)) as image:
                assert image.format == "JPEG" and image.size == (SIZE,SIZE) == (512,512)
                image.verify()
            textures.add(sha256(texture).digest())
            assert 'asset inputs:file = @Body.jpg@' in scene
            joint_paths = re.findall(r'"([^"]+)"',signature[0])
            assert len(joint_paths) == 65 and all(path.startswith("Hips") for path in joint_paths)
            points = usd_numbers(usd_array(scene,"points"))
            uv = usd_numbers(usd_array(scene,"primvars:st"))
            counts = usd_numbers(usd_array(scene,"faceVertexCounts"))
            indices = usd_numbers(usd_array(scene,"faceVertexIndices"))
            joint_indices = usd_numbers(usd_array(scene,"primvars:skel:jointIndices"))
            weights = usd_numbers(usd_array(scene,"primvars:skel:jointWeights"))
            vertex_count = len(points)//3
            triangle_count = len(counts)
            assert len(points)%3 == 0 and vertex_count > 0 and all(map(math.isfinite,points))
            assert triangle_count == CAST_TRIANGLES[key] and counts == [3]*triangle_count, \
                f"{key}: expected {CAST_TRIANGLES[key]} triangles, found {triangle_count}"
            assert len(indices) == triangle_count*3 and all(i.is_integer() and 0 <= i < vertex_count for i in indices), \
                f"{key}: invalid triangle indices"
            assert len(uv) == vertex_count*2 and all(map(math.isfinite,uv)) and all(0 <= v <= 1 for v in uv), \
                f"{key}: UVs must be finite, in range, and present for every vertex"
            assert len(joint_indices) == len(weights) == vertex_count*4, f"{key}: invalid four-joint skin layout"
            assert all(i.is_integer() and 0 <= i < len(joint_paths) for i in joint_indices), \
                f"{key}: invalid skin joint index"
            assert all(map(math.isfinite,weights)) and all(w >= 0 for w in weights), \
                f"{key}: skin weights must be finite and nonnegative"
            assert all(abs(sum(weights[i:i+4])-1) <= 1e-5 for i in range(0,len(weights),4)), \
                f"{key}: skin weights must sum to one per vertex"
            check_patterns(key,points,uv,indices,joint_indices,weights,joint_paths)
            assert 'def SkelAnimation ' not in scene
        else:
            end = int(re.search(r"endTimeCode = (\d+)",scene)[1])
            assert end == clips[key], key
            assert 'timeCodesPerSecond = 30' in scene and 'def SkelAnimation "Motion"' in scene
            assert 'def Mesh ' not in scene
            if key in car_takes or key in ("mixamo-idle-male","mixamo-idle-player"):
                for channel in ("rotations","translations"):
                    block = scene.split(channel+".timeSamples = {",1)[1].split("}",1)[0]
                    rows = re.findall(r"^\s*(\d+): (\[.*\]),",block,re.M)
                    assert [int(t) for t,_ in rows] == list(range(end+1)), (key,channel)
                    motion_keys[key,channel] = [row for _,row in rows]
# The player idle keeps the same movement and changes only the two upper arms.
male,player="mixamo-idle-male","mixamo-idle-player"
assert motion_keys[male,"translations"]==motion_keys[player,"translations"]
arms={joint_paths.index(next(p for p in joint_paths if p.endswith("/"+arm))):side
      for arm,side in (("LeftArm",1),("RightArm",-1))}
for original,posed in zip(motion_keys[male,"rotations"],motion_keys[player,"rotations"]):
    before,after=re.findall(r"\([^)]*\)",original),re.findall(r"\([^)]*\)",posed)
    assert len(before)==len(after)==len(joint_paths)
    for i,(a,b) in enumerate(zip(before,after)):
        if i not in arms:
            assert a==b, f"Idle changed {joint_paths[i]}"
            continue
        w,x,y,z=usd_numbers(a)
        W,X,Y,Z=usd_numbers(b)
        # Z component of posed * inverse(original), in shoulder space.
        turn=2*math.asin(arms[i]*(Z*w-W*z-X*y+Y*x))
        assert 11.9<math.degrees(turn)<12.1, "Incorrect upper-arm spread"

for side in ("","-right"):
    for channel in ("rotations","translations"):
        assert motion_keys["car-exit"+side,channel] == motion_keys["car-entry"+side,channel][::-1], (side,channel)

# The takes use opposite inward-facing frames. After turning the right
# hips by 180 degrees in that frame, the whole driving pose must match.
left_joints = usd_numbers(motion_keys["car-entry","rotations"][-1])
right_joints = usd_numbers(motion_keys["car-entry-right","rotations"][-1])
w,x,y,z = left_joints[:4]
left_joints[:4] = [-y,z,w,-x]
for i in range(0,len(left_joints),4):
    a,b = left_joints[i:i+4],right_joints[i:i+4]
    sign = 1 if sum(u*v for u,v in zip(a,b)) >= 0 else -1
    assert all(abs(u-sign*v) < 1e-6 for u,v in zip(a,b)), "Driving pose changes with door side"
assert motion_keys["car-entry","translations"][-1] == motion_keys["car-entry-right","translations"][-1]
assert len(textures) == len(models), "Every character needs its own front/back texture"
assert len(rigs) == 1, "The mesh and clip bind matrices must match exactly"
print(f"PASS: four textured meshes with their individual triangle budgets and {len(clips)} motion takes use the pinned Mixamo bind rig.")
