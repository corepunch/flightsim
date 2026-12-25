#!/usr/bin/env python3
"""Build original rigidly skinned campaign models. Requires usd-core and Pillow."""
import argparse
import os
import tempfile
import time
from pathlib import Path
from PIL import Image, ImageDraw
from pxr import Sdf, Usd, UsdGeom, UsdShade, UsdSkel, Gf, Vt
from enemy_mesh import cross, sub, unit
from campaign_rigs import ARM, EDGE, DARK, LIGHT, VENT, BAND, CORE, FOOT, MODELS

# Surface swatches are intentionally shared by repeated panels, not unique
# per triangle. 2px dilated border inside each 32x64 island at 128px.
COLOR={
    'Lantern':('#267868','#a47b3f','#9affd1'), 'Clamp':('#9b5032','#dd993f','#ffdea0'),
    'Prism':('#464f8e','#8bacb2','#9bf5ff'), 'Burrower':('#8b6950','#b39b61','#b5fc81'),
    'Harrier':('#456c83','#ce7261','#b6ecff'), 'Regent':('#694968','#e6ac50','#ffd781')}
TILE=(32,64)
def rgb(value): return tuple(bytes.fromhex(value[1:]))
def tint(c, gain): return tuple(max(0,min(255,round(v*gain))) for v in c)


def atlas(name):
    armor,badge,light=map(rgb,COLOR[name])
    palette=(armor,(137,149,147),(60,65,66),light,(71,78,78),badge,tint(light,.66),(47,50,53))
    sheet=Image.new('RGB',(128,128))
    for k,c in enumerate(palette):
        im=Image.new('RGB',TILE,c); draw=ImageDraw.Draw(im)
        for y in range(64):
            draw.line((0,y,31,y),fill=tint(c,1-.16*y/63))
        if k in (ARM,EDGE,BAND):
            # Inset surface, a single legible diagonal marking, edge bevel, two fasteners.
            hull=[(3,8),(8,4),(27,4),(28,51),(22,59),(4,59)]
            draw.polygon(hull,fill=tint(c,1.08),outline=tint(c,.49))
            draw.line([(4,8),(9,5),(26,5)],fill=tint(c,1.55))
            draw.polygon([(7,43),(13,42),(22,30),(17,31)], fill=tint(badge,1 if k==ARM else .77))
            for x,y in [(8,12),(23,52)]: draw.rectangle((x,y,x+1,y+1),fill=tint(c,.48))
        elif k in (VENT,FOOT,DARK):
            for y in range(9,57,7):
                draw.line((5,y,26,y-3),fill=tint(c,.5),width=2)
                draw.line((5,y+2,26,y-1),fill=tint(c,1.29))
        elif k==LIGHT:
            for r in range(14,0,-1):
                draw.ellipse((16-r,32-2*r,16+r,32+2*r),fill=tint(c,.60+.56*(1-r/15)))
            draw.line((13,21,18,18),fill=tint(c,1.55),width=2)
        else:
            for x in (4,13,22):
                draw.polygon([(x,7),(x+3,10),(x+3,55),(x,58)], fill=tint(c,1.44))
        # Dilate the inner edge. Filtering never fetches a neighbor's border.
        panel=im.crop((2,2,30,62))
        im.paste(panel,(2,2))
        im.paste(panel.crop((0,0,1,60)).resize((2,60)),(0,2))
        im.paste(panel.crop((27,0,28,60)).resize((2,60)),(30,2))
        im.paste(im.crop((0,2,32,3)).resize((32,2)),(0,0))
        im.paste(im.crop((0,61,32,62)).resize((32,2)),(0,62))
        sheet.paste(im,((k%4)*32,(k//4)*64))
    return sheet


def arrays(m):
    pts=[]; norms=[]; st=[]; bones=[]; idx=[]; unique={}
    for chart in m.charts:
        chart.measure(); u,v,w,h=chart.bounds
        if w<1e-8 or h<1e-8: raise ValueError(f'{chart.name}: empty UV island')
        col=(chart.surface%4)*32+2.5; row=(chart.surface//4)*64+2.5
        for points,weights,uv in chart.faces:
            for i in range(1,len(points)-1):
                order=(0,i,i+1)
                n=unit(cross(sub(points[i],points[0]),sub(points[i+1],points[0])))
                for k in order:
                    p=points[k]; a,b=uv[k]
                    tex=((col+27*(a-u)/w)/128, 1-(row+59*(b-v)/h)/128)
                    bone=weights[k][0][0]
                    key=(tuple(round(x,7) for x in p),tuple(round(x,6) for x in n),tuple(round(x,7) for x in tex),bone)
                    if key not in unique:
                        unique[key]=len(pts); pts.append(p); norms.append(n); st.append(tex); bones.append(bone)
                    idx.append(unique[key])
    return pts,norms,st,bones,idx


def tr(p):
    return Gf.Matrix4d(1).SetTranslate(Gf.Vec3d(*p))


def export(m, output):
    pts,norms,st,bones,idx=arrays(m)
    with tempfile.TemporaryDirectory() as td:
        root=Path(td)
        binary=root/'Model.usdc'
        s=Usd.Stage.CreateNew(str(binary)); name='/'+m.name
        sk=UsdSkel.Root.Define(s,name)
        s.SetDefaultPrim(sk.GetPrim()); UsdGeom.SetStageUpAxis(s,'Y'); UsdGeom.SetStageMetersPerUnit(s,1)
        rig=UsdSkel.Skeleton.Define(s,name+'/Rig')
        rig.CreateJointsAttr([joint for joint,_ in m.joints]); rig.CreateBindTransformsAttr([tr(p) for _,p in m.joints])
        bind=dict(m.joints)
        rig.CreateRestTransformsAttr([tr(sub(p,bind[path.rsplit('/',1)[0]]) if '/' in path else p) for path,p in m.joints])
        mesh=UsdGeom.Mesh.Define(s,name+'/Armor'); mesh.CreatePointsAttr(Vt.Vec3fArray(pts))
        mesh.CreateFaceVertexCountsAttr([3]*(len(idx)//3)); mesh.CreateFaceVertexIndicesAttr(idx)
        mesh.CreateNormalsAttr(Vt.Vec3fArray(norms)); mesh.SetNormalsInterpolation('vertex'); mesh.CreateSubdivisionSchemeAttr('none')
        mesh.CreateExtentAttr([Gf.Vec3f(*map(min,zip(*pts))),Gf.Vec3f(*map(max,zip(*pts)))])
        binding=UsdSkel.BindingAPI.Apply(mesh.GetPrim())
        binding.CreateSkeletonRel().SetTargets([rig.GetPath()]); binding.CreateGeomBindTransformAttr(Gf.Matrix4d(1))
        binding.CreateJointIndicesPrimvar(False,1).Set(bones)
        binding.CreateJointWeightsPrimvar(False,1).Set([1.0]*len(pts))
        UsdGeom.PrimvarsAPI(mesh).CreatePrimvar('st',Sdf.ValueTypeNames.TexCoord2fArray,'vertex').Set(Vt.Vec2fArray(st))
        mat=UsdShade.Material.Define(s,name+'/Finish')
        surf=UsdShade.Shader.Define(s,name+'/Finish/Surface');surf.CreateIdAttr('UsdPreviewSurface')
        surf.CreateInput('roughness',Sdf.ValueTypeNames.Float).Set(.82)
        mat.CreateSurfaceOutput().ConnectToSource(surf.ConnectableAPI(),'surface')
        reader=UsdShade.Shader.Define(s,name+'/Finish/UV');reader.CreateIdAttr('UsdPrimvarReader_float2')
        reader.CreateInput('varname',Sdf.ValueTypeNames.Token).Set('st')
        tex=UsdShade.Shader.Define(s,name+'/Finish/Atlas');tex.CreateIdAttr('UsdUVTexture')
        tex.CreateInput('file',Sdf.ValueTypeNames.Asset).Set(Sdf.AssetPath('Atlas.png'))
        tex.CreateInput('sourceColorSpace',Sdf.ValueTypeNames.Token).Set('sRGB')
        tex.CreateInput('st',Sdf.ValueTypeNames.Float2).ConnectToSource(reader.CreateOutput('result',Sdf.ValueTypeNames.Float2))
        surf.CreateInput('diffuseColor',Sdf.ValueTypeNames.Color3f).ConnectToSource(tex.CreateOutput('rgb',Sdf.ValueTypeNames.Float3))
        UsdShade.MaterialBindingAPI.Apply(mesh.GetPrim()).Bind(mat)
        s.GetRootLayer().Save(); atlas(m.name).save(root/'Atlas.png',optimize=True)
        with Sdf.ZipFileWriter.CreateNew(str(output)) as writer:
            for file in ('Model.usdc','Atlas.png'):
                # Normalise ZIP mtimes so identical input cannot churn binary history.
                stamp=time.mktime((2000,1,1,12,0,0,0,0,-1))
                os.utime(root/file,(stamp,stamp))
                writer.AddFile(str(root/file),file)
    print(f'{m.name}: {len(idx)//3} tris, {len(pts)} indexed vertices, {len(m.joints)} joints, 128x128 atlas, {output.stat().st_size} B')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);p.add_argument('--out',type=Path,default=Path(__file__).resolve().parents[1]/'models')
    args=p.parse_args();args.out.mkdir(parents=True,exist_ok=True)
    for recipe in MODELS:
        m=recipe(); export(m,args.out/(m.name+'.usdz'))
