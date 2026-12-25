"""Portable asset contract for six original campaign rigs with one- to three-cell widths (OpenUSD/Pillow)."""
import io
import math
import unittest
from pathlib import Path
from zipfile import ZipFile, ZIP_STORED
from PIL import Image
from pxr import Sdf, Usd, UsdGeom, UsdSkel, UsdShade, Gf

MODELS=Path(__file__).resolve().parents[1]/'models'
EXPECTED={'Lantern':(604,5),'Clamp':(1708,19),'Prism':(1548,21),
          'Burrower':(1320,17),'Harrier':(870,6),'Regent':(2016,20)}


class CampaignRigs(unittest.TestCase):
    def test_brood_capsules_are_visible_on_the_dorsal_shell(self):
        # Ray cast against shipped triangles (not the recipe). A closed shell
        # can swallow a correctly weighted nodule without changing its bounds.
        stage=Usd.Stage.Open(str(MODELS/'Regent.usdz'))
        mesh=UsdGeom.Mesh.Get(stage,'/Regent/Armor')
        pts=mesh.GetPointsAttr().Get();tri=mesh.GetFaceVertexIndicesAttr().Get()
        uv=UsdGeom.PrimvarsAPI(mesh).GetPrimvar('st').Get()
        for side in (-1,1):
            for x,z in ((.123,-.180),(.161,-.258),(.112,-.345)):
                x*=side; top=float('-inf'); brood=False
                for i in range(0,len(tri),3):
                    a,b,c=(pts[t] for t in tri[i:i+3])
                    den=(b[2]-c[2])*(a[0]-c[0])+(c[0]-b[0])*(a[2]-c[2])
                    if abs(den)<1e-10:continue
                    wa=((b[2]-c[2])*(x-c[0])+(c[0]-b[0])*(z-c[2]))/den
                    wb=((c[2]-a[2])*(x-c[0])+(a[0]-c[0])*(z-c[2]))/den
                    wc=1-wa-wb;y=wa*a[1]+wb*b[1]+wc*c[1]
                    if min(wa,wb,wc)<0 or y<=top:continue
                    top=y;u,v=uv[tri[i]];brood=(u<.25 and v<.25)
                self.assertTrue(brood,f'Brood capsule obscured at {(x,z)}')

    def test_packed_geometry(self):
        for name,(tris,bones) in EXPECTED.items():
            with self.subTest(role=name):
                f=MODELS/(name+'.usdz')
                with ZipFile(f) as z:
                    self.assertEqual(z.namelist(),['Model.usdc','Atlas.png'])
                    self.assertTrue(all(i.compress_type==ZIP_STORED for i in z.infolist()))
                    tex=Image.open(io.BytesIO(z.read('Atlas.png')))
                    dim=256 if name=='Regent' else 128
                    self.assertEqual((tex.size,tex.mode),((dim,dim),'RGB'))
                    self.assertGreater(len(tex.getcolors(dim*dim)),150)
                stage=Usd.Stage.Open(str(f)); self.assertEqual(stage.GetDefaultPrim().GetName(),name)
                self.assertEqual(UsdGeom.GetStageUpAxis(stage),'Y'); self.assertEqual(UsdGeom.GetStageMetersPerUnit(stage),1)
                root=stage.GetDefaultPrim().GetPath(); model=UsdGeom.Mesh.Get(stage,root.AppendChild('Armor'))
                points=model.GetPointsAttr().Get(); norms=model.GetNormalsAttr().Get()
                uv=UsdGeom.PrimvarsAPI(model).GetPrimvar('st').Get()
                self.assertEqual(len(points),len(norms));self.assertEqual(len(points),len(uv))
                self.assertTrue(all(abs(n.GetLength()-1)<1e-4 for n in norms))
                self.assertTrue(all(0<u<1 and 0<v<1 for u,v in uv))
                faces=model.GetFaceVertexCountsAttr().Get();index=model.GetFaceVertexIndicesAttr().Get()
                self.assertEqual((len(faces),set(faces)),(tris,{3}));self.assertLess(len(points),len(index))
                self.assertEqual(set(index),set(range(len(points))))
                for i in range(0,len(index),3):
                    a,b,c=[points[j] for j in index[i:i+3]]
                    self.assertGreater(Gf.Cross(b-a,c-a).GetLength(),1e-8)
                xmin,ymin,zmin,xmax,ymax,zmax=(*model.GetExtentAttr().Get()[0],*model.GetExtentAttr().Get()[1])
                self.assertGreaterEqual(ymin,-.001); self.assertLessEqual(max(abs(xmin),abs(zmin),abs(xmax),abs(zmax)),.75)
                self.assertLessEqual(max(math.hypot(p[0],p[2]) for p in points),.76) # model metres; footprint and render scale multiply together
                binding=UsdSkel.BindingAPI(model);indices=binding.GetJointIndicesPrimvar()
                self.assertEqual(indices.GetElementSize(),1); self.assertEqual(set(indices.Get()),set(range(bones)))
                self.assertEqual(set(binding.GetJointWeightsPrimvar().Get()),{1.})
                rig=UsdSkel.Skeleton.Get(stage,root.AppendChild('Rig')); jointNames=list(rig.GetJointsAttr().Get())
                self.assertEqual(len(jointNames),bones); self.assertEqual(jointNames[0],'Body')
                parents=UsdSkel.Topology(rig.GetJointsAttr().Get());self.assertTrue(parents.Validate()[0])
                local=rig.GetRestTransformsAttr().Get();bind=rig.GetBindTransformsAttr().Get()
                for i,world in enumerate(UsdSkel.ConcatJointTransforms(parents,local)):
                    self.assertTrue(Gf.IsClose(world,bind[i],1e-6))
                if name=='Prism':self.assertIn('Body/Turret/BladeR',jointNames)
                if name=='Burrower':self.assertTrue({'Body/FeelerL','Body/FeelerR','Body/PalpL','Body/PalpR'}<=set(jointNames))
                if name in ('Clamp','Prism','Burrower','Regent'):
                    self.assertEqual(sum('/Lower' in path for path in jointNames),6 if name=='Burrower' else 8)
                    for j,path in enumerate(jointNames):
                        if '/Lower' in path:
                            ys=[p[1] for p,i in zip(points,indices.Get()) if i==j]
                            self.assertLess(abs(min(ys)),1e-5)
                surf=UsdShade.Material.Get(stage,root.AppendChild('Finish')); self.assertTrue(surf)
                self.assertEqual(UsdShade.MaterialBindingAPI(model).ComputeBoundMaterial()[0].GetPath(),surf.GetPath())
                shader=UsdShade.Shader.Get(stage,root.AppendPath('Finish/Atlas'))
                self.assertEqual(shader.GetInput('file').Get().path,'Atlas.png')


if __name__=='__main__':unittest.main()
