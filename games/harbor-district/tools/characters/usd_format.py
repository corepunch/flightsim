"""USD skeleton, animation and package serialization."""
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import numpy as np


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
        subprocess.run(["usdcat","Actor.usda","-o","Actor.usdc"], cwd=temp,check=True)
        members = ["Actor.usdc"]
        if texture:
            member = "Body" + texture.suffix
            (temp/member).write_bytes(texture.read_bytes())
            members.append(member)
        subprocess.run(["usdzip",name,*members],cwd=temp,check=True)
        shutil.copyfile(temp/name,out/name)
