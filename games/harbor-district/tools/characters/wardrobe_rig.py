"""Pack only the native BaseMesh joints used by each family and their ancestors."""
import numpy as np
import usd_format as usd


class Rig:
    def __init__(self, source):
        active = set()
        for mesh in source['models'].values():
            active.update(mesh['JOINTS_0'][mesh['WEIGHTS_0'] > 0].tolist())
        for joint in sorted(range(len(source['names'])), reverse=True):
            if joint in active and source['parents'][joint] >= 0:
                active.add(source['parents'][joint])
        self.ids = sorted(active)
        self.map = np.zeros(len(source['names']), dtype=int)
        self.map[self.ids] = np.arange(len(active))
        self.parents = np.array([source['parents'][i] for i in self.ids])
        self.paths = []
        for i, parent in zip(self.ids, self.parents):
            prefix = self.paths[self.map[parent]] + '/' if parent >= 0 else ''
            self.paths.append(prefix + source['names'][i])
        self.bind = source['bind'][self.ids]
        self.rest = self.local(source['bind'])

    def local(self, world):
        result = world[..., self.ids, :, :].copy()
        result[..., 1:, :, :] = np.linalg.inv(world[..., self.parents[1:], :, :]) @ result[..., 1:, :, :]
        return result

    def animation(self, world):
        local = self.local(world)
        clip = local[..., :3, 3], usd.quaternions(local[..., :3, :3])
        return '\n'.join(usd.skeleton(self.paths, self.bind, self.rest, clip) + ['}', ''])

    def body(self, model):
        lines = usd.skeleton(self.paths, self.bind, self.rest)
        array = usd.values
        def ints(data):
            return array(data, lambda x: str(int(x)))
        points, normals = model['POSITION'], model['NORMAL']
        indices = model['indices']
        joints, weights = self.map[model['JOINTS_0']], model['WEIGHTS_0']
        uv = model['TEXCOORD_0'].copy()
        uv[:, 1] = 1 - uv[:, 1]
        colors = model['COLOR_0'][:, :3]
        alpha = 'float inputs:opacity.connect = </Actor/Clothing/Atlas.outputs:a>' if model['alpha'] else ''
        lines += [f'''    def Mesh "Body" (prepend apiSchemas = ["SkelBindingAPI", "MaterialBindingAPI"]) {{
        rel skel:skeleton = </Actor/Armature>
        rel material:binding = </Actor/Clothing>
        uniform bool doubleSided = true
        uniform token subdivisionScheme = "none"
        matrix4d primvars:skel:geomBindTransform = {usd.matrix(np.eye(4))}
        int[] primvars:skel:jointIndices = {ints(joints.ravel())} (interpolation = "vertex"; elementSize = 4)
        float[] primvars:skel:jointWeights = {array(weights.ravel(),usd.number)} (interpolation = "vertex"; elementSize = 4)
        int[] faceVertexCounts = {ints([3]*(len(indices)//3))}
        int[] faceVertexIndices = {ints(indices)}
        point3f[] points = {array(points)}
        normal3f[] normals = {array(normals)} (interpolation = "vertex")
        color3f[] primvars:displayColor = {array(colors)} (interpolation = "vertex")
        texCoord2f[] primvars:st = {array(uv)} (interpolation = "vertex")
    }}
    def Material "Clothing" {{
        token outputs:surface.connect = </Actor/Clothing/Surface.outputs:surface>
        token inputs:frame:stPrimvarName = "st"
        def Shader "Surface" {{
            uniform token info:id = "UsdPreviewSurface"
            color3f inputs:diffuseColor.connect = </Actor/Clothing/Atlas.outputs:rgb>
            {alpha}
            float inputs:roughness = 1
            token outputs:surface
        }}
        def Shader "UV" {{
            uniform token info:id = "UsdPrimvarReader_float2"
            token inputs:varname.connect = </Actor/Clothing.inputs:frame:stPrimvarName>
            float2 outputs:result
        }}
        def Shader "Atlas" {{
            uniform token info:id = "UsdUVTexture"
            asset inputs:file = @Body.png@
            token inputs:sourceColorSpace = "sRGB"
            float2 inputs:st.connect = </Actor/Clothing/UV.outputs:result>
            token inputs:wrapS = "clamp"
            token inputs:wrapT = "clamp"
            float3 outputs:rgb
            float outputs:a
        }}
    }}''']
        return '\n'.join(lines + ['}', ''])
