"""Cook original Harbor meshes and one shared Mixamo clip bank without retargeting.

Inputs are 30 Hz BVHs exported from Mixamo FBX by Scener, Unarmed_Jump.glb
and the original mesh profiles in harbor_character_art.py. Output is Apple USDZ.
"""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import tempfile

import numpy as np
import harbor_mixamo_format as usd


APPEARANCES = ("player", "street", "woman", "local")
SOURCES = {
    "idle-male": "Catwalk Idle 01 (catalog: Male Standing Idle 01)",
    "walk": "Unarmed Walk Forward",
    "idle-female": "Idle (catalog: Female Idle)",
    "walk-male": "Walking (catalog: Male Standard Walk)",
    "run-male": "Standard Run (catalog: Standard Running)",
    "run-female": "Jogging (female-styled take, woman only)",
    "jump": "Unarmed Jump (X Bot, trimmed one-shot)",
}
# Scener writes world-aligned X-right, Z-up BVH in centimetres. Change
# coordinates to Y-up metres; no joint correspondence, rest correction,
# limb length remapping, or target-specific motion is applied.
AXES = np.array([[1.,0.,0.], [0.,0.,1.], [0.,-1.,0.]])

class Rig:
    def __init__(self, path):
        bind_pos, parent_names, _, _ = usd.read_samples(path)
        self.names = list(bind_pos)
        self.parent_names = parent_names
        self.parents = [self.names.index(n) if n is not None else -1 for n in parent_names]
        self.paths = []
        for n, p in zip(self.names, self.parents):
            self.paths.append(n if p < 0 else self.paths[p] + "/" + n)
        self.points = {k: AXES@bind_pos[k]*.01 for k in self.names}
        self.bind = np.tile(np.eye(4),(len(self.names),1,1))
        self.bind[:, :3, 3] = [self.points[k] for k in self.names]
        self.rest = self.bind.copy()
        for i,p in enumerate(self.parents):
            if p >= 0:
                self.rest[i,:3,3] -= self.bind[p,:3,3]

    def stride(self, fk, translations):
        # At mid-stance the planted ankle passes under the hip, moving back.
        # Count complete strides as some downloads contain several cycles.
        joints = translations.copy()
        for i,p in enumerate(self.parents):
            if p >= 0:
                joints[:,i] = joints[:,p] + fk[:,p] @ self.rest[i,:3,3]
        forward = joints[:,self.names.index("LeftFoot"),2] - joints[:,0,2]
        frames = np.flatnonzero((forward[:-1] >= 0) & (forward[1:] < 0))
        if not len(frames) or np.any(joints[frames,self.names.index("LeftToeBase"),1] > .06):
            raise ValueError("Missing planted left foot, check the loop and the export axes")
        first = frames[0]
        contact = first + forward[first]/(forward[first]-forward[first+1])
        return {"strides":len(frames), "leftStance":round(float(contact/(len(forward)-1)),6)}

    def animation(self, path, moving):
        pos, parents, global_rot, root = usd.read_samples(path)
        if list(pos) != self.names or parents != self.parent_names:
            raise ValueError(f"{path}: joint hierarchy does not match the Harbor bind rig")
        for k in self.names:
            if not np.allclose(AXES@pos[k]*.01, self.points[k], rtol=0, atol=1e-5):
                raise ValueError(f"{path}: differs from the canonical bind rig at {k}")
        raw = np.stack([global_rot[k] for k in self.names],axis=1)
        local = raw.copy()
        for i,p in enumerate(self.parents):
            if p >= 0:
                local[:,i] = raw[:,p].swapaxes(-1,-2) @ raw[:,i]
        converted = AXES @ local @ AXES.T
        # Independently reconstruct the original FK orientation for every joint.
        fk = converted.copy()
        for i,p in enumerate(self.parents):
            if p >= 0:
                fk[:,i] = fk[:,p] @ converted[:,i]
        np.testing.assert_allclose(fk, AXES @ raw @ AXES.T, atol=1e-9, rtol=0)
        t = np.broadcast_to(self.rest[:,:3,3],(len(root),len(self.names),3)).copy()
        t[:,0,1] += root[:,2]*.01
        # Save the source pace before discarding horizontal translation.
        # Scener stores the hips in centimetres and samples at 30 Hz.
        if len(root) < 2:
            raise ValueError(f"{path}: motion needs at least two samples")
        travel = np.linalg.norm(root[-1,:2] - root[0,:2]) * .01
        metadata = {}
        if moving:
            metadata = self.stride(fk,t)
            # Gameplay supplies uniform forward travel. Keep the cyclic sway
            # and acceleration around that line so stance feet stay planted.
            residual = root - np.linspace(root[0],root[-1],len(root))
            residual[:,2] = 0
            residual -= residual[:-1].mean(axis=0)
            t[:,0] += residual @ AXES.T * .01
            metadata["metresPerSecond"] = round(float(travel*30/(len(root)-1)),6)
            if metadata["metresPerSecond"] <= 0.1:
                raise ValueError(f"{path}: export with In Place off to measure source speed")
        return (t, usd.quaternions(converted)), metadata

    def usd(self, clip=None, mesh=None):
        array, matrix = usd.values, usd.matrix
        paths = array(self.paths,json.dumps)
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
        uniform token[] joints = {paths}
        uniform matrix4d[] bindTransforms = {array(self.bind,matrix)}
        uniform matrix4d[] restTransforms = {array(self.rest,matrix)}''']
        if clip is not None:
            lines += ['        rel skel:animationSource = </Actor/Motion>']
        lines += ['    }']
        if clip is not None:
            t, q = clip
            lines += [f'''    def SkelAnimation "Motion" {{
        uniform token[] joints = {paths}
        half3[] scales = {array([(1,1,1)]*len(self.names))}
        float3[] translations.timeSamples = {{''']
            lines += [f'            {i}: {array(row)},' for i,row in enumerate(t)]
            lines += ['        }','        quatf[] rotations.timeSamples = {']
            lines += [f'            {i}: {array(row)},' for i,row in enumerate(q)]
            lines += ['        }','    }']
        if mesh is not None:
            p,n,idx,uv,bones,w = mesh
            p,n,idx,uv,w = map(np.asarray,(p,n,idx,uv,w))
            idx = idx.reshape(-1)
            count = len(p)
            indices = np.array([[self.names.index(b) if b else 0 for b in row] for row in bones])
            assert p.shape == n.shape == (count,3) and uv.shape == (count,2)
            assert indices.shape == w.shape == (count,4) and len(idx)%3 == 0
            assert np.min(idx) == 0 and np.max(idx) < count
            for field in (p,n,uv,w):
                assert np.isfinite(field).all()
            assert np.min(w) >= 0 and np.min(uv) >= 0 and np.max(uv) <= 1
            np.testing.assert_allclose(w.sum(axis=1),1,atol=1e-5,rtol=0)
            ints = lambda a: array(a,lambda v:str(int(v)))
            lines += [f'''    def Mesh "Body" (prepend apiSchemas = ["SkelBindingAPI", "MaterialBindingAPI"]) {{
        rel skel:skeleton = </Actor/Armature>
        rel material:binding = </Actor/Clothing>
        uniform token subdivisionScheme = "none"
        matrix4d primvars:skel:geomBindTransform = {matrix(np.eye(4))}
        int[] primvars:skel:jointIndices = {ints(indices.ravel())} (interpolation = "vertex"; elementSize = 4)
        float[] primvars:skel:jointWeights = {array(w.ravel(),usd.number)} (interpolation = "vertex"; elementSize = 4)
        int[] faceVertexCounts = {ints([3]*(len(idx)//3))}
        int[] faceVertexIndices = {ints(idx)}
        point3f[] points = {array(p)}
        normal3f[] normals = {array(n)} (interpolation = "vertex")
        texCoord2f[] primvars:st = {array(uv)} (interpolation = "vertex")
    }}
    def Material "Clothing" {{
        token outputs:surface.connect = </Actor/Clothing/Surface.outputs:surface>
        token inputs:frame:stPrimvarName = "st"
        def Shader "Surface" {{
            uniform token info:id = "UsdPreviewSurface"
            color3f inputs:diffuseColor.connect = </Actor/Clothing/Atlas.outputs:rgb>
            float inputs:roughness = 0.88
            token outputs:surface
        }}
        def Shader "UV" {{
            uniform token info:id = "UsdPrimvarReader_float2"
            token inputs:varname.connect = </Actor/Clothing.inputs:frame:stPrimvarName>
            float2 outputs:result
        }}
        def Shader "Atlas" {{
            uniform token info:id = "UsdUVTexture"
            asset inputs:file = @Body.jpg@
            token inputs:sourceColorSpace = "sRGB"
            float2 inputs:st.connect = </Actor/Clothing/UV.outputs:result>
            token inputs:wrapS = "clamp"
            token inputs:wrapT = "clamp"
            float3 outputs:rgb
        }}
    }}''']
        return "\n".join(lines + ['}',''])

def cook(usda, name, out, texture=None):
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        (temp/"Actor.usda").write_text(usda)
        subprocess.run(["usdcat","Actor.usda","-o","Actor.usdc"], cwd=temp,check=True)
        members = ["Actor.usdc"]
        if texture:
            (temp/"Body.jpg").write_bytes(texture.read_bytes())
            members.append("Body.jpg")
        subprocess.run(["usdzip",name,*members],cwd=temp,check=True)
        shutil.copyfile(temp/name,out/name)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("bvh",type=Path)
    parser.add_argument("output",type=Path)
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--motions-only",action="store_true")
    selection.add_argument("--meshes-only",action="store_true",
                           help="Use only idle-male.bvh and leave animation files and metadata untouched.")
    args = parser.parse_args()
    out = args.output.resolve()
    out.mkdir(parents=True,exist_ok=True)
    rig = Rig(args.bvh/"idle-male.bvh")
    if not args.motions_only:
        from harbor_character_art import make
        for look in APPEARANCES:
            with tempfile.TemporaryDirectory() as temp:
                temp = Path(temp)
                mesh = make(look,rig.points,temp)
                cook(rig.usd(mesh=mesh),f"{look}.usdz",out,temp/"Body.jpg")
                print(f"{look}: {np.asarray(mesh[2]).size//3} triangles, front/back atlas",flush=True)
    if args.meshes_only:
        return

    def take(name, moving=False):
        clip, metadata = rig.animation(args.bvh/f"{name}.bvh",moving)
        cook(rig.usd(clip=clip),f"mixamo-{name}.usdz",out)
        print(f"{name}: {len(clip[0])} frames, {len(rig.names)} joints with original rotations", flush=True)
        return {"take":name, **metadata}

    for idle in ("idle-male","idle-female"):
        take(idle)
    jump = usd.read_jump(args.bvh/"Unarmed_Jump.glb",rig)
    cook(rig.usd(clip=jump),"mixamo-jump.usdz",out)
    sets = {
        "male": {"idle":"idle-male", "walk":take("walk-male",True), "run":take("run-male",True)},
        "female": {"idle":"idle-female", "walk":take("walk",True), "run":take("run-female",True)},
        "jump": "jump",
    }
    (out/"motions.json").write_text(json.dumps(sets,indent=2)+"\n")
    (out/"animation-sources.txt").write_text("".join(
        f"{key}: Adobe Mixamo, {SOURCES[key]}; exact shared bind skeleton; no retargeting\n"
        for key in SOURCES))

if __name__ == "__main__":
    main()
