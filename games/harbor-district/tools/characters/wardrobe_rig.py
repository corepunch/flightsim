"""Write the wardrobe rig in its native hierarchy, axes and metres."""
import ast
from pathlib import Path
import subprocess
import sys
import numpy as np
import usd_format as usd


class Rig:
    def __init__(self, basemesh):
        self.source = Path(basemesh).resolve()
        sys.path.insert(0,str(self.source/'src'))
        from garment_rig import bind, transform
        order, joints, inverse = bind()
        self.ids = list(order)
        self.names = [name.replace(' ','_') for _,name,*_ in joints]
        self.parents = [order[parent] if parent is not None else -1 for _,_,parent,*_ in joints]
        self.paths = []
        for name,parent in zip(self.names,self.parents):
            self.paths.append(name if parent < 0 else self.paths[parent]+'/'+name)
        self.rest = np.array([transform(t,q) for _,_,_,t,q in joints]).reshape(-1,4,4).transpose(0,2,1)
        self.bind = np.linalg.inv(np.array(inverse).reshape(-1,4,4).transpose(0,2,1))
        self.points = dict(zip(self.names,self.bind[:,:3,3]))

    @classmethod
    def from_clip(cls, path):
        """Reuse the shipped wardrobe bind when authoring an independent mesh."""
        scene = subprocess.check_output(["usdcat", str(path)], text=True)

        def field(name):
            return scene.split(" " + name + " = ", 1)[1].splitlines()[0]

        def matrices(name):
            # Keep signed zeros so the native skeleton signature round-trips.
            raw = field(name).translate(str.maketrans('', '', '()[]'))
            return np.fromstring(raw, sep=',').reshape(-1,4,4).transpose(0,2,1)

        rig = cls.__new__(cls)
        rig.source = path
        rig.paths = ast.literal_eval(field("joints"))
        rig.names = [p.split("/")[-1] for p in rig.paths]
        rig.parents = [rig.paths.index(p.rsplit("/", 1)[0]) if "/" in p else -1
                       for p in rig.paths]
        rig.bind = matrices("bindTransforms")
        rig.rest = matrices("restTransforms")
        rig.points = dict(zip(rig.names, rig.bind[:, :3, 3]))
        return rig

    def clip(self, rotations, shift):
        """Encode local rotations about the wardrobe's bind pivots in joint axes."""
        axes = self.bind[:,:3,:3]
        parent = axes[self.parents].copy()
        parent[0] = np.eye(3)
        local = parent.transpose(0,2,1) @ rotations @ axes
        t = np.broadcast_to(self.rest[:,:3,3], (*rotations.shape[:2],3)).copy()
        t[:,0] += shift
        return t,usd.quaternions(local)

    def usd(self, clip=None, mesh=None, double_sided=False, texture="Body.jpg"):
        array, matrix = usd.values, usd.matrix
        lines = usd.skeleton(self.paths,self.bind,self.rest,clip)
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
        {'uniform bool doubleSided = true' if double_sided else ''}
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
        string inputs:frame:stPrimvarName = "st"
        def Shader "Surface" {{
            uniform token info:id = "UsdPreviewSurface"
            color3f inputs:diffuseColor.connect = </Actor/Clothing/Atlas.outputs:rgb>
            float inputs:roughness = 0.88
            token outputs:surface
        }}
        def Shader "UV" {{
            uniform token info:id = "UsdPrimvarReader_float2"
            string inputs:varname.connect = </Actor/Clothing.inputs:frame:stPrimvarName>
            float2 outputs:result
        }}
        def Shader "Atlas" {{
            uniform token info:id = "UsdUVTexture"
            asset inputs:file = @{texture}@
            token inputs:sourceColorSpace = "sRGB"
            float2 inputs:st.connect = </Actor/Clothing/UV.outputs:result>
            token inputs:wrapS = "clamp"
            token inputs:wrapT = "clamp"
            float3 outputs:rgb
        }}
    }}''']
        return "\n".join(lines + ['}',''])
