"""Mixamo sampling and USD formatting for the native Harbor cooker."""
from hashlib import sha256
import json
from pathlib import Path
import re
import struct
import shutil
import subprocess
import tempfile

import numpy as np


def read_samples(path):
    hierarchy, data = Path(path).read_text(encoding="utf-8-sig").split("MOTION", 1)
    tokens = iter(hierarchy.split())
    joints = {}
    channels = []

    def expect(word):
        if next(tokens, None) != word:
            raise ValueError(f"{path}: expected BVH {word}")

    def read_joint(parent):
        name = re.sub(r"^mixamorig\d*[:_]?","",next(tokens).split("|")[-1],flags=re.I)
        if name in joints:
            raise ValueError(f"duplicate BVH joint {name}")
        expect("{")
        expect("OFFSET")
        pos = np.array([float(next(tokens)) for _ in range(3)])
        if parent:
            pos += joints[parent][1]
        expect("CHANNELS")
        start = len(channels)
        channels.extend([next(tokens) for _ in range(int(next(tokens)))])
        joints[name] = parent, pos, range(start, len(channels))
        for kind in tokens:
            if kind == "}":
                return
            if kind == "JOINT":
                read_joint(name)
            elif kind == "End":
                expect("Site")
                expect("{")
                expect("OFFSET")
                for _ in range(3):
                    float(next(tokens))
                expect("}")
            else:
                raise ValueError(f"unknown BVH node {kind}")
        raise ValueError("unclosed BVH node")

    expect("HIERARCHY")
    expect("ROOT")
    read_joint(None)
    header = re.match(r"\s*Frames:\s*(\d+)\s+Frame Time:\s*(\S+)\s+", data)
    if not header:
        raise ValueError("missing BVH frame rate")
    count, dt = int(header[1]), float(header[2])
    samples = np.fromstring(data[header.end():], sep=" ").reshape(count,len(channels))
    if not count or not (0 < dt <= 1) or not np.isfinite(samples).all():
        raise ValueError("invalid motion samples")
    if not np.isclose(dt,1/30,rtol=0,atol=1e-6):
        raise ValueError(f"{path}: export at 30 fps")
    move = np.zeros((count,3))
    rotations = {}
    for name,(parent,_,indices) in joints.items():
        rotation = rotations[parent] if parent else np.broadcast_to(np.eye(3),(count,3,3))
        for index in indices:
            channel = channels[index]
            axis = "XYZ".index(channel[0])
            values = samples[:,index]
            if channel[1:] == "position" and name == "Hips":
                move[:,axis] = values
            elif channel[1:] == "rotation":
                angle = np.radians(values)
                a,b = (axis+1)%3,(axis+2)%3
                r = np.zeros_like(rotation)
                r[:,axis,axis] = 1
                r[:,a,a] = r[:,b,b] = np.cos(angle)
                r[:,a,b] = -np.sin(angle)
                r[:,b,a] = np.sin(angle)
                rotation = rotation @ r
            else:
                raise ValueError(f"unsupported {name} channel {channel}")
        rotations[name] = rotation
    return {k:v[1] for k,v in joints.items()}, [v[0] for v in joints.values()], rotations, move


def read_jump(path, rig):
    """Extract the 24 Hz X Bot take from its animation-only FBX2glTF export."""
    data = path.read_bytes()
    # This decoder is specific to the packed float tracks in this export.
    if sha256(data).hexdigest() != "ed60872d512e21261704c158509576303fc27b1b99c61ab2c7a3eb3c4c2429ff":
        raise ValueError(f"{path}: expected the Unarmed Jump GLB listed in CHARACTERS.md")
    end = 20 + struct.unpack_from("<I",data,12)[0]
    scene = json.loads(data[20:end])
    nodes = scene["nodes"][1:]  # Skip the identity scene root.
    if [node["name"].removeprefix("mixamorig:") for node in nodes] != rig.names:
        raise ValueError("Jump skeleton does not match the Harbor joint order")

    def rotation(q):
        x,y,z,w = np.moveaxis(q,-1,0)
        return np.stack([1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w),
                         2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w),
                         2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y)],axis=-1).reshape((*q.shape[:-1],3,3))

    # Keep every airborne pose. Shorten the planted anticipation and recovery
    # for a responsive 27-interval take at the bank's 30 Hz playback rate.
    frames = np.r_[10:20:2,20:36,36:50:2]
    bind = rotation(np.array([node["rotation"] for node in nodes]))
    local = np.broadcast_to(bind,(len(frames),*bind.shape)).copy()
    translations = np.broadcast_to(rig.rest[:,:3,3],local.shape[:-1]).copy()
    animation = scene["animations"][0]
    for channel in animation["channels"]:
        sampler = animation["samplers"][channel["sampler"]]
        accessor = scene["accessors"][sampler["output"]]
        view = scene["bufferViews"][accessor["bufferView"]]
        offset = end + 8 + view["byteOffset"] + accessor["byteOffset"]
        track = np.frombuffer(data,"<f4",view["byteLength"]//4,offset).reshape(accessor["count"],-1)
        target = channel["target"]
        if target["path"] == "rotation":
            local[:,target["node"]-1] = rotation(track[frames].astype(float))
        else:
            translations[:,0,1] = track[frames,1]

    # glTF uses oriented joint axes. Express each rotation in Harbor's
    # world-aligned bind axes and verify the offsets before using the pose.
    for i,parent in enumerate(rig.parents):
        parent_axes = np.eye(3) if parent < 0 else bind[parent]
        np.testing.assert_allclose(parent_axes @ nodes[i]["translation"],rig.rest[i,:3,3],atol=1e-5,rtol=0)
        bind[i] = parent_axes @ bind[i]
        local[:,i] = parent_axes @ local[:,i] @ bind[i].T

    # Pedestrian.Jump supplies the 40 cm ballistic rise between frames 5
    # and 20. Leave the crouch, tuck and landing compression in the hips.
    flight = np.clip((frames-20)/15,0,1)
    translations[:,0,1] -= 4 * .4 * flight * (1-flight)
    return translations, quaternions(local)


def quaternions(r):
    # Each row of the candidate matrix is 4*q_i*q; take the longest.
    diag = np.diagonal(r,axis1=-2,axis2=-1)
    tr = diag.sum(axis=-1)
    q = np.empty((*r.shape[:-2],4,4))
    q[...,0,0] = 1+tr
    q[...,1:,1:] = r+r.swapaxes(-1,-2) + (1-tr)[...,None,None]*np.eye(3)
    q[...,0,1:] = q[...,1:,0] = r[...,[2,0,1],[1,2,0]]-r[...,[1,2,0],[2,0,1]]
    best = np.diagonal(q,axis1=-2,axis2=-1).argmax(axis=-1)
    result = np.take_along_axis(q,best[...,None,None],axis=-2)[...,0,:]
    result /= np.linalg.norm(result,axis=-1,keepdims=True)
    flips = (result[1:]*result[:-1]).sum(axis=-1)<0
    result[1:] *= np.cumprod(np.where(flips,-1,1),axis=0)[...,None]
    return result


def number(n):
    return f"{float(n):.8g}"


def vector(v):
    return "(" + ",".join(map(number,v)) + ")"


def values(value, f=vector):
    return "[" + ",".join(f(v) for v in value) + "]"


def matrix(m):
    # Our matrices use column vectors; Gf.Matrix4d uses row vectors.
    return "(" + ",".join(map(vector,m.T)) + ")"


def skeleton(paths, bind, rest, clip=None):
    """Emit the shared skeleton and optional joint tracks before any mesh."""
    array = values
    joint_paths = array(paths,json.dumps)
    end = len(clip[0])-1 if clip is not None else 0
    lines = [f'''#usda 1.0
(
    defaultPrim = "Actor"
    upAxis = "Y"
    metersPerUnit = 1
    timeCodesPerSecond = 30
    startTimeCode = 0
    endTimeCode = {end}
)
def SkelRoot "Actor" {{
    def Skeleton "Armature" (prepend apiSchemas = ["SkelBindingAPI"]) {{
        uniform token[] joints = {joint_paths}
        uniform matrix4d[] bindTransforms = {array(bind,matrix)}
        uniform matrix4d[] restTransforms = {array(rest,matrix)}''']
    if clip is not None:
        lines += ['        rel skel:animationSource = </Actor/Motion>']
    lines += ['    }']
    if clip is not None:
        t, q = clip
        lines += [f'''    def SkelAnimation "Motion" {{
        uniform token[] joints = {joint_paths}
        half3[] scales = {array([(1,1,1)]*len(paths))}
        float3[] translations.timeSamples = {{''']
        lines += [f'            {i}: {array(row)},' for i,row in enumerate(t)]
        lines += ['        }','        quatf[] rotations.timeSamples = {']
        lines += [f'            {i}: {array(row)},' for i,row in enumerate(q)]
        lines += ['        }','    }']
    return lines


def cook(usda, name, out, texture=None):
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        (temp/"Actor.usda").write_text(usda)
        members = ["Actor.usdc"]
        if texture:
            (temp/"Body.jpg").write_bytes(texture.read_bytes())
            members.append("Body.jpg")
        if shutil.which("usdcat") and shutil.which("usdzip"):
            subprocess.run(["usdcat","Actor.usda","-o","Actor.usdc"], cwd=temp,check=True)
            subprocess.run(["usdzip",name,*members],cwd=temp,check=True)
        else:
            from pxr import Sdf
            layer = Sdf.Layer.FindOrOpen(str(temp/"Actor.usda"))
            if not layer.Export(str(temp/"Actor.usdc")):
                raise RuntimeError(f"Could not export {name}")
            with Sdf.ZipFileWriter.CreateNew(str(temp/name)) as package:
                for member in members:
                    package.AddFile(str(temp/member),member)
        shutil.copyfile(temp/name,out/name)
