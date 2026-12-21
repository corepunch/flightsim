"""Ensure each Harbor appearance has its own atlas and uses its assigned clips."""
from collections import Counter
from hashlib import sha256
from io import BytesIO
from pathlib import Path
import json
import math
import re
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from PIL import Image

def check_skin(model, points, uv, indices, joints, weights, joint_paths, normals):
    """Check the welded body, clothing seams and bind-space regions of a P2 skin."""
    names = [path.split("/")[-1] for path in joint_paths]
    vertices = list(zip(*[iter(points)]*3))
    assert len(normals) == len(points)
    assert all(abs(math.hypot(*n)-1) < 1e-4 for n in zip(*[iter(normals)]*3))
    assert abs(max(y for x,y,z in vertices)-1.82) < .001
    assert abs(min(y for x,y,z in vertices)) < .001
    seams = {}
    covered = set()
    for i, point in enumerate(vertices):
        x,y,z = point
        skin = tuple((names[int(j)],w) for j,w in zip(joints[4*i:4*i+4],weights[4*i:4*i+4]) if w)
        assert skin == seams.setdefault(point,skin), f"{model}: split skin at UV seam"
        side = "Left" if x >= 0 else "Right"
        covered.update(j for j,w in skin if w > .05)
        if y > 1.62 and abs(x) < .14:
            assert skin == (("Head",1),), f"{model}: facial vertex moves with body"
        if y < .70:
            assert all(j in (side+"Leg",side+"UpLeg",side+"Foot",side+"ToeBase") for j,w in skin)
        if abs(x) > .35:
            assert 1.30 < y < 1.64 and all(j.startswith(side) for j,w in skin)
        if abs(x) > .79:
            assert all(j.startswith(side+"Hand") for j,w in skin), f"{model}: detached hand"
        if y < .05:
            assert all(j in (side+"Foot",side+"ToeBase") for j,w in skin)
    for side in ("Left","Right"):
        for part in ("Shoulder","Arm","ForeArm","Hand","HandThumb2","HandMiddle2",
                     "UpLeg","Leg","Foot","ToeBase"):
            assert side+part in covered, f"{model}: missing {side}{part} weights"
    assert {"Hips","Spine","Spine1","Spine2","Neck","Head"} <= covered
    # All UV copies of a geometric edge must form one oppositely wound pair.
    edges = Counter()
    assert set(indices) == set(range(len(vertices)))
    for i,j,k in zip(*[iter(map(int,indices))]*3):
        a,b,c = vertices[i],vertices[j],vertices[k]
        assert len({a,b,c}) == 3
        edges.update(((a,b),(b,c),(c,a)))
        u,v,w = (uv[2*t:2*t+2] for t in (i,j,k))
        area = (v[0]-u[0])*(w[1]-u[1])-(v[1]-u[1])*(w[0]-u[0])
        assert abs(area) > 1e-11, f"{model}: collapsed UV triangle"
    assert all(count == edges[b,a] == 1 for (a,b),count in edges.items())
    assert len(seams)-len(edges)//2+len(indices)//3 == 2, f"{model}: unexpected topology"


data = Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).resolve().parents[1]/"data/people"
models = ("local","player","street","woman")
CAST_TRIANGLES = dict(player=1782, local=1966, street=2000, woman=1848)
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
        if shutil.which("usdcat"):
            scene = subprocess.check_output(["usdcat",str(path)],text=True)
        else:
            from pxr import Sdf
            scene = Sdf.Layer.FindOrOpen(str(path)).ExportToString()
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
                assert image.format == "JPEG" and image.size == (2048,2048)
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
            assert 'rel skel:skeleton = </Actor/Armature>' in scene
            assert scene.count('elementSize = 4') == 2
            check_skin(key,points,uv,indices,joint_indices,weights,joint_paths,
                       usd_numbers(usd_array(scene,"normals")))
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
