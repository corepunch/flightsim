#!/usr/bin/env python3
"""Build original rigidly skinned campaign models. Requires usd-core and Pillow."""
import argparse
import os
import tempfile
import time
from pathlib import Path
from PIL import Image, ImageDraw
from pxr import Sdf, Usd, UsdGeom, UsdShade, UsdSkel, Gf, Vt
from enemy_mesh import cross, sub, unit, chart_normals
from campaign_rigs import CARAPACE, CHITIN, BELLY, EYE, WING, SPINE, SAC, TIP, MODELS, STANCES

# Dorsal shell gets a unique, wide abdominal folium; repeated articulated limb
# sheaths share an island rather than shrinking each paired leg into a few pixels.
ISLANDS=((0,0,64,64),(64,0,32,64),(96,0,32,64),(0,64,32,32),(64,64,64,64),
         (32,64,32,32),(0,96,32,32),(32,96,32,32))
COLOR={
    'Lantern':('#365e42','#b7a452','#8affb7'), 'Clamp':('#633a2c','#c17a3b','#ff9761'),
    'Prism':('#293b65','#76adae','#94ffff'), 'Burrower':('#3c4538','#94a456','#afff62'),
    'Harrier':('#43332a','#e8a345','#b2e8e9'), 'Regent':('#482e42','#cc9978','#ffc879'), 'Crawler':('#626653','#eee5bf','#ff875b')}

def rgb(value):return tuple(bytes.fromhex(value[1:]))
def tint(c,g):return tuple(max(0,min(255,round(v*g))) for v in c)
def mix(a,b,x):return tuple(round((1-x)*i+x*j) for i,j in zip(a,b))


def atlas(name):
    import math
    shell,mark,glow=map(rgb,COLOR[name]);factor=2 if name=='Regent' else 1
    sheet=Image.new('RGB',(128*factor,128*factor))
    # Deterministic source paint directly in the UV domains, no donor paintings.
    for k,(tx,ty,w,h) in enumerate(ISLANDS):
        w*=factor;h*=factor
        base=(shell,mix(shell,(70,59,48),.40),tint(shell,.55),glow,
              mix((86,114,124),glow,.19),mark,glow,(40,36,36))[k]
        im=Image.new('RGB',(w,h));pix=im.load()
        for y in range(h):
            v=(y+.5)/h
            for x in range(w):
                u=(x+.5)/w;d=abs(2*u-1); noise=math.sin(289*u+193*v)*math.sin(157*u-213*v)
                sheen=max(0,1-abs(d-.30)*3)*max(0,1-abs(v-.35)*1.5)
                c=tint(base,.68+.31*(1-d*d)+.14*sheen+.07*noise)
                if k==CARAPACE:
                    # Natural dorsal stripe, interrupted lateral chevrons and softly mottled flanks.
                    wave=.12+.15*math.sin(math.pi*v)**2
                    if d<wave and .06<v<.92:c=mix(c,mark,.67*(1-d/(wave+.01)))
                    chevron=(v*4.8-d*.86)%1
                    if .20<d<.73 and chevron<.18 and .10<v<.92:c=mix(c,mark,.54)
                    if .65<d<.72 and .14<v<.76:c=mix(c,mark,.25)
                elif k in (CHITIN,SPINE):
                    band=(v*3.1+.14*math.cos(u*6.28))%1
                    if .15<band<.36:c=mix(c,mark,.64 if k==CHITIN else .34)
                    elif .36<band<.45:c=tint(c,.53)
                elif k==WING:
                    # Branching membrane veins rather than fighter-aircraft paint.
                    vein=min(abs(v-.36-.25*u),abs(v-.086-.14*u),abs(v-.67+.24*u),
                             abs(v-.49+u*.44),abs(u-.73+.095*math.sin(v*6.28)))
                    c=mix(c,(29,46,48),max(0,1-vein/.029)*.93)
                    if v<.038 or d>.965:c=tint(c,.52)
                elif k==EYE:
                    rr=((u-.49)**2+(v-.50)**2)*3.3
                    honey=abs(math.sin(u*48)*math.sin(v*47+math.sin(u*48)))
                    c=tint(glow,.51+.57*max(0,1-rr)+.08*honey)
                    if (u-.37)**2+(v-.26)**2<.008:c=mix(glow,(255,255,255),.70)
                elif k==SAC:
                    c=tint(glow,.71+.29*(1-d**2)+.18*math.cos(v*math.pi*5)**8)
                pix[x,y]=c
        # The outer 2 texels repeat the adjacent interior texels for filtered mip edges.
        g=2*factor;interior=im.crop((g,g,w-g,h-g));im.paste(interior,(g,g))
        im.paste(interior.crop((0,0,1,h-2*g)).resize((g,h-2*g)),(0,g))
        im.paste(interior.crop((w-2*g-1,0,w-2*g,h-2*g)).resize((g,h-2*g)),(w-g,g))
        im.paste(im.crop((0,g,w,g+1)).resize((w,g)),(0,0))
        im.paste(im.crop((0,h-g-1,w,h-g)).resize((w,g)),(0,h-g))
        sheet.paste(im,(tx*factor,ty*factor))
    return sheet


def arrays(m):
    pts=[]; norms=[]; st=[]; bones=[]; idx=[]; unique={}
    for chart in m.charts:
        chart.measure(); u,v,w,h=chart.bounds
        if w<1e-8 or h<1e-8: raise ValueError(f'{chart.name}: empty UV island')
        col,row,cw,ch=ISLANDS[chart.surface]
        sn=chart_normals(chart) if getattr(chart,'smooth',False) else {}
        for points,weights,uv in chart.faces:
            for i in range(1,len(points)-1):
                order=(0,i,i+1)
                n=unit(cross(sub(points[i],points[0]),sub(points[i+1],points[0])))
                for k in order:
                    p=points[k]; a,b=uv[k]
                    tex=((col+2.5+(cw-5)*(a-u)/w)/128,1-(row+2.5+(ch-5)*(b-v)/h)/128)
                    corner=sn.get(tuple(round(v,8) for v in p),n)
                    bone=weights[k][0][0]
                    key=(tuple(round(x,7) for x in p),tuple(round(x,6) for x in corner),tuple(round(x,7) for x in tex),bone)
                    if key not in unique:
                        unique[key]=len(pts); pts.append(p); norms.append(corner); st.append(tex); bones.append(bone)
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
    atlas_side = 256 if m.name == "Regent" else 128
    print(f"{m.name}: {len(idx)//3} tris, {len(pts)} indexed vertices, {len(m.joints)} joints, {atlas_side}px atlas, {output.stat().st_size} B")


def native_stances(path):
    def f(v):return f'{float(v):.5f}f'
    def vec(v):return '{'+','.join(f(x) for x in v)+'}'
    text=['// Generated from the physical foot anchors in tools/campaign_rigs.py.',
          '// Positive Z is forward; distances are in reference-model metres.']
    configs=[]
    for name,g in STANCES.items():
        feet=','.join(vec((x,0,z)) for x,z in g.feet)
        text.append(f'static const simd_float3 {name}Feet[]={{'+feet+'};')
        configs.append(f'    [Breach{name}]={{.stance={name}Feet,.legCount={len(g.feet)},.chassis={vec(g.origin)},'
           f'.hipScale={vec((g.hip[0],0,g.hip[1]))},.upperLength={f(g.lengths[0])},.lowerLength={f(g.lengths[1])},'
           f'.kneeHeight=.48f,.kneeDepthScale=.35f,.swingDuration={f(g.speed)},.stepTrigger=.12f,'
           f'.turnLeadLimit=.20f,.landingRadius=.67f,.swingHeight={f(g.lift)},.resetDistance=1.5f,.maximumDelta=.12f,'
           f'.velocityResponse=18,.headingResponse=16,.crouchResponse=12,.crouchOffset={{0,-.026f,.012f}},.bounceHeight=.009f}},')
    text+=['static const LocomotionGaitConfig Stances[7]={']+configs+['};',
        'static const float FallDrops[7]={'+','.join('[Breach'+n+']='+f(v.drop) for n,v in STANCES.items())+'};']
    path.write_text('\n'.join(text)+'\n')


if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__);default=Path(__file__).resolve().parents[1]
    p.add_argument('--out',type=Path,default=default/'models')
    p.add_argument('--stances',type=Path,default=default/'cgame'/'BreachCampaignStances.inc')
    args=p.parse_args();args.out.mkdir(parents=True,exist_ok=True)
    for recipe in MODELS:
        m=recipe(); export(m,args.out/(m.name+'.usdz'))
    native_stances(args.stances)
