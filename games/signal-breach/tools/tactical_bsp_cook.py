"""Shared Q3 BSP assembler for real authored tactical decks and baked detail.

Authoring space uses metres, +Y up, +Z toward the player. Q3 uses 32 units/m
and +Z up. Box face orientation, lamp fits and along/cross floor trim UVs come
from the same authored basis used by the lighting study.
"""
import argparse, hashlib, json, math, sys, tempfile
from collections import defaultdict
from pathlib import Path
from shutil import copyfile, which
from PIL import Image
from cold_return_tactics import compile_grid
from cold_return_radiosity import box_faces, add, sub, dot, scale, normalize
from cold_return_props import placed_faces, PAINT, LENSES
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'tools/bsp'))
from compile_q3_world import compile_world

def q3(p): return (p[0],-p[2],p[1])
def role_key(name,prefix="cold"):
    kind,stem=name.split('/')
    return prefix+'/'+kind.removeprefix('andromeda-')+'_'+stem
def structural_box(row):
    if row[1] not in ('box','deckPanel'):return False
    span=[b-a for a,b in zip(row[2:5],row[5:8])]
    return min(span)>=.20 and max(span)>=3

def box_polys(row):
    volume=[row[0],'box',*row[2:8]] if row[1] in ('deckTrimSurface','deckPanel','trimBand') else row
    for i,f in enumerate(box_faces(volume)):
        # A flush inlaid deck's explicit surface only needs its exposed
        # top quad. Structural support and perimeter fascias are separately
        # authored; hidden side/bottom triangles add no visible surface.
        if (row[1]=='deckTrimSurface' or row[1]=='deckPanel' and not structural_box(row)) and i!=2:continue
        if row[1]=='trimBand' and not row[11] & (1<<i):continue
        pts=[add(add(f.centre,scale(f.u,a)),scale(f.v,b)) for a,b in [(-1,-1),(1,-1),(1,1),(-1,1)]]
        if row[1] in ('fit','yawFit'):
            uv=[(0,1),(1,1),(1,0),(0,0)]
        elif row[1] in ('deckTrim','deckTrimSurface') and i==2:
            axis,length,start,width=row[8:]
            uv=[(p[0]/length,(p[2]-start)/width) if not axis else (p[2]/length,1-(p[0]-start)/width) for p in pts]
        elif row[1]=='trimBand':
            # A metal band follows any X/Y/Z tangent. The broad face has
            # fixed authoring aspect; thin return faces naturally crop the
            # same cross chart. No per-object stretching of the strip.
            axis,length,width=row[8:11];axis=int(axis)
            if abs(f.normal[axis])>.99:
                uv=[(0,1),(1,1),(1,0),(0,0)]
            else:
                normal_axis=max(range(3),key=lambda j:abs(f.normal[j]));cross=3-axis-normal_axis
                uv=[(p[axis]/length,min(1,max(0,(p[cross]-row[2+cross])/width))) for p in pts]
        else:
            u,v=normalize(f.u),normalize(f.v)
            uv=[(dot(p,u)/4,dot(p,v)/4) for p in pts]
        yield pts,uv

def cross(a,b): return (a[1]*b[2]-a[2]*b[1],a[2]*b[0]-a[0]*b[2],a[0]*b[1]-a[1]*b[0])
def round_polys(row):
    kind=row[1];r=row[2:]
    if kind=='drum':
        x,y,z,Y,radius=r;a=(x,y,z);b=(x,Y,z);u=(1,0,0);steps=24
    else:
        a,b,radius=tuple(r[:3]),tuple(r[3:6]),r[6];t=normalize(sub(b,a))
        # Constant seam reference like the authored pipes, with a robust parallel fallback.
        u=normalize(sub((-1,0,0),scale(t,-t[0]))) if abs(t[0])<.98 else (0,1,0);steps=8
    t=normalize(sub(b,a));v=normalize(cross(t,u));u=normalize(cross(v,t))
    rings=[[add(c,scale(add(scale(u,math.cos(math.tau*j/steps)),scale(v,math.sin(math.tau*j/steps))),radius)) for j in range(steps)] for c in (a,b)]
    for j in range(steps):
        k=(j+1)%steps;pts=[rings[0][j],rings[0][k],rings[1][k],rings[1][j]]
        uv=[(j/steps,0),((j+1)/steps,0),((j+1)/steps,math.dist(a,b)*.75),(j/steps,math.dist(a,b)*.75)]
        yield pts,uv
    if kind=='drum':
        for pts in (rings[0][::-1],rings[1]): yield pts,[(dot(p,u)/4,dot(p,v)/4) for p in pts]

def screen_poly(row):
    x,y,z,w,h,side,cell=row[2:];side=int(side);cell=int(cell);p=(x,y,z);v=(0,h/2,0)
    u=scale((0,0,-1) if side%2 else (1,0,0),w/2*(1 if side<2 else -1))
    pts=[add(add(p,scale(u,a)),scale(v,b)) for a,b in [(-1,-1),(1,-1),(1,1),(-1,1)]]
    pad=3/512;l=(cell%2)*.5+pad;top=(cell//2)*.5+pad;r=l+.5-2*pad;b=top+.5-2*pad
    return pts,[(l,b),(r,b),(r,top),(l,top)]

def ase(surfaces):
    """Emit the open ASE interchange syntax q3map2's picoModel importer consumes.
    Explicit UV per corner; split objects per material and spatial batch. Detail
    geometry is compiled INTO BSP world surfaces, never a runtime model dependency."""
    mats=sorted({k[0] for k in surfaces})
    rows=['*3DSMAX_ASCIIEXPORT 200','*MATERIAL_LIST {',f'*MATERIAL_COUNT {len(mats)}']
    for i,m in enumerate(mats):
        rows+=['*MATERIAL %d {'%i,'*MATERIAL_NAME "textures/%s"'%m,'*MAP_DIFFUSE {','*MAP_NAME "diffuse"','*MAP_CLASS "Bitmap"','*BITMAP "textures/%s.tga"'%m,'}','}']
    rows+=['}']
    for k,tris in sorted(surfaces.items()):
        pos={};uv={};faces=[]
        for tri in tris:
            a=[];b=[]
            for p,st in tri:
                p=tuple(round(x*32,5) for x in q3(p));s=(round(st[0],6),round(1-st[1],6));a.append(pos.setdefault(p,len(pos)));b.append(uv.setdefault(s,len(uv)))
            if len(set(a))==3:faces.append((a,b))
        if not faces:continue
        rows+=['*GEOMOBJECT {','*NODE_NAME "%s_%d_%d"'%k,'*MESH {','*TIMEVALUE 0',f'*MESH_NUMVERTEX {len(pos)}',f'*MESH_NUMFACES {len(faces)}','*MESH_VERTEX_LIST {']
        rows += ['*MESH_VERTEX %d %.5f %.5f %.5f'%(i,*p) for p,i in pos.items()]
        rows+=['}','*MESH_FACE_LIST {']
        rows+=['*MESH_FACE %d: A: %d B: %d C: %d AB: 1 BC: 1 CA: 1 *MESH_SMOOTHING 1 *MESH_MTLID 0'%(i,*p) for i,(p,_) in enumerate(faces)]
        rows+=['}',f'*MESH_NUMTVERTEX {len(uv)}','*MESH_TVERTLIST {']
        rows+=['*MESH_TVERT %d %.6f %.6f 0'%(i,*p) for p,i in uv.items()]
        rows+=['}',f'*MESH_NUMTVFACES {len(faces)}','*MESH_TFACELIST {']
        rows+=['*MESH_TFACE %d %d %d %d'%(i,*p) for i,(_,p) in enumerate(faces)]
        rows+=['}','}',f'*MATERIAL_REF {mats.index(k[0])}','}']
    return '\n'.join(rows)+'\n'

def build(level,emit_rgb,*,prefix='cold',scener=None):
    require_name=prefix.isascii() and all(ch.isalnum() or ch=='-' for ch in prefix) and bool(prefix)
    if not require_name:raise ValueError('Invalid tactical world material prefix')
    external_faces,external_lights,receipts=scener or ([],[],[])
    expected=len(level.get('staticAssemblies',()))
    if len(receipts)!=expected or bool(external_faces)!=bool(expected):
        raise ValueError('Every original Scener assembly must be explicitly exported before BSP cook')
    prop_prefix=prefix+'/prop_'
    solid=[];detail=defaultdict(list);aliases={}
    def surface(role,pts,uv,paint=None):
        key=role_key(role,prefix) if paint is None else prop_prefix+paint;aliases[key]=role;k=(key,math.floor(pts[0][0]/10),math.floor(pts[0][2]/10))
        for i in range(1,len(pts)-1):detail[k].append([(pts[j],uv[j]) for j in (0,i,i+1)])
    for row in level['art']:
        role,shape,*v=row;key=role_key(role,prefix);aliases[key]=role
        if shape in ('box','deckTrim','deckTrimSurface','deckPanel','trimBand','fit','slope','yawFit'):
            faces=list(box_polys(row))
            # Structural shells carve PVS; tiny fittings must not fracture BSP planes.
            if structural_box(row):
                solid.append(dict(material=key,detail=False,faces=[[(*q3(p),*st) for p,st in zip(ps,uv)] for ps,uv in faces]))
                continue
        elif shape in ('drum','pipe'):faces=round_polys(row)
        elif shape=='screen':faces=[screen_poly(row)]
        else:raise ValueError(f'Unsupported Cold Return shape {shape}')
        for pts,uv in faces:surface(role,pts,uv)
    for p in level['props']:
        for paint,pts,normal,uv in placed_faces(level,p):surface('industrial/prop-detail',pts,uv,paint)
    for paint,pts,uv in external_faces:surface('industrial/prop-detail',pts,uv,paint)
    clips=[]
    for x,y,z,X,Y,Z in level['solids']:
        clips.append(dict(kind='solidclip',min=q3((x,y,Z)),max=q3((X,Y,z))))
    x,z,*_=level['route']['arrival'];spots=[]
    for e in level['emitters']:
        color=emit_rgb[e['material']];p=e['at'];n=normalize(e['normal'])
        target=add(p,scale(n,e['range']))
        spots.append(dict(origin=q3(p),target=q3(target),cone=math.degrees(2*math.acos(min(.95,e.get('cone',.45)))),strength=5.0*e['watts'],color=color))
    for i,(x0,y0,z0,x1,y1,z1,color,power,radius) in enumerate(level['spots']):
        if i not in level['liveOnly']:
            spots.append(dict(origin=q3((x0,y0,z0)),target=q3((x1,y1,z1)),cone=76,strength=power*.44,color=[((color>>s)&255)/255 for s in (16,8,0)]))
    for e in external_lights:
        p=e['at'];n=normalize(e['normal']);t=add(p,scale(n,e['range']))
        spots.append(dict(origin=q3(p),target=q3(t),cone=65,strength=5.0*e['watts'],color=emit_rgb[e['source']]))
    world=dict(solids=solid,clip_boxes=clips,start=q3((x,1.3,z)),spotlights=spots,lights=[],modelNames=sorted(aliases),modelEntity='models/'+prefix+'.ase')
    ext=[q3(vertex) for tris in detail.values() for tri in tris for vertex,st in tri]
    ext.extend(value for s in spots for value in (s['origin'],s['target']))
    world['extraBounds']=[list(map(min,zip(*ext))),list(map(max,zip(*ext)))]
    recipe=level.get('bakeRecipe')
    if recipe is not None:
        # Explicit per-world production recipe. Missing recipes retain the old
        # exact lightmapped Cold Return cooker and output bytes. Q3 bakes prop
        # illumination into real vertex RGB using its existing shared shader
        # path; structural/floor detail retains independent UV1 lightmaps.
        expected={'id','propLighting','surfaceLighting','lightmapDensity','radiosityBounces','ambient','minlight','sunDirectionWorld','sunStrength','sunColor'}
        if set(recipe)not in (expected,expected|{'singleSky'}) or recipe['propLighting']!='vertex' or recipe['surfaceLighting']!='lightmap' or not isinstance(recipe['id'],str):
            raise ValueError('Invalid explicit tactical bake recipe')
        density,bounces=recipe['lightmapDensity'],recipe['radiosityBounces']
        if not math.isfinite(density) or density<=0 or type(bounces)is not int or not 0<=bounces<=8:
            raise ValueError('Invalid tactical lightmap density/bounce count')
        ambient,minlight=recipe['ambient'],recipe['minlight']
        direction,color=recipe['sunDirectionWorld'],recipe['sunColor'];strength=recipe['sunStrength']
        if not (0<=minlight<=ambient<.25) or len(direction)!=3 or len(color)!=3 or not all(math.isfinite(v)for v in (*direction,*color,strength)) or not .99<=math.dist(direction,(0,0,0))<=1.01 or direction[1]<=0 or strength<=0 or not all(0<=v<=1 for v in color):
            raise ValueError('Invalid authored exterior diffuse key')
        world.update(vertexModelNames=sorted(k for k in aliases if k.startswith(prop_prefix)),ambient=ambient,minlight=minlight,sun=(*q3(direction),strength,*color))
        if 'singleSky' in recipe:
            if type(recipe['singleSky'])is not bool:raise ValueError('singleSky must be a boolean')
            world['singleSky']=recipe['singleSky']
    side={key:level[key] for key in ('location','briefing','sectorNames','route','spots','shadowSpots','signs')}
    grid=compile_grid(level,level['actorSlots'],level['enemySlotsPerGate']) if 'actorSlots' in level else compile_grid(level)
    side.update(schema=3,tactics=grid,shaders=aliases,unitsPerMeter=32,
                propPaint={k:[PAINT[k.removeprefix(prop_prefix)],k.removeprefix(prop_prefix) in LENSES] for k in aliases if k.startswith(prop_prefix)})
    for key in ('levelID','orbitalBackdrop','bakeRecipe','surfacePalette'):
        if key in level:side[key]=level[key]
    return world,side,ase(detail)

def stage_cook_materials(level,lib,registry,textures,prefix,pins=None,*,private=False):
    """The same actual texture inputs feed Q3 and deterministic output recovery."""
    emit={};roles={r[0] for r in level['art']}|{'industrial/prop-detail'};bound=None
    if private:
        for role in sorted(roles):
            sampler=registry['samplers'].get(role)
            if sampler not in (['repeat','repeat'],['repeat','clamp'],['clamp','clamp']):
                raise ValueError(f'Missing or invalid Andromeda sampler for {role}')
            if role.startswith('trim/orbital-') and sampler!=['repeat','clamp']:
                raise ValueError(f'Andromeda trim must repeat along its length and clamp across it: {role}')
    elif level.get('surfacePalette'):
        sys.path.insert(0,str(ROOT/'tools/art'))
        from level_surface_palette import PROFILE,resolve,pins as palette_pins
        identifier=level.get('levelID','')
        if level['surfacePalette']!=PROFILE or not identifier or any(c not in 'abcdefghijklmnopqrstuvwxyz0123456789-'for c in identifier):raise ValueError('Invalid authored original level palette')
        bound=resolve(roles,lib,ROOT/'games/signal-breach/environment'/identifier/'surfaces',ROOT/'resources/industrial-surfaces')
        if pins is not None:pins.update(palette_pins(bound))
    for role in sorted(roles):
        key=role_key(role,prefix)
        for suffix in ('','-emit'):
            if bound is not None:
                item=bound.get(role+suffix)
                if item is None and suffix:continue
                if item is None:raise ValueError(f'Missing original palette role {role}')
                file=item[0]
            else:
                material_file=registry.get(role+suffix)
                if not material_file and suffix:continue
                if not material_file:raise ValueError(f'Missing original or CC0 albedo {role}')
                if Path(material_file).name!=material_file:raise ValueError(f'Nonlocal registry binding {material_file}')
                file=lib/material_file
            out=textures/(key+suffix+file.suffix.lower());out.parent.mkdir(parents=True,exist_ok=True);copyfile(file,out)
            if suffix:
                with Image.open(file) as im: c=im.convert('RGB').resize((1,1)).getpixel((0,0))
                emit[role]=[v/max(1,*c) for v in c]
    return emit


def write_cooked_level(out,basename,data,side,signs=None):
    """Publish the actual completed compiler bytes with their exact paired metadata.

    Kept separate from material filenames/cook work so a post-cook packaging
    failure is recoverable without a second, expensive radiosity calculation.
    """
    if not basename or not basename.isascii() or not all(c.isalnum()or c=='-'for c in basename):
        raise ValueError('Invalid tactical world output basename')
    if len(data)<144 or data[:4]!=b'IBSP':raise ValueError('Missing actual Q3 BSP output')
    out=Path(out);out.mkdir(parents=True,exist_ok=True)
    side=dict(side)
    # New descriptors pin the exact compiled world they describe. The
    # legacy Cold Return sidecar remains byte-compatible.
    if 'levelID' in side:side['bspSHA256']=hashlib.sha256(data).hexdigest()
    (out/(basename+'.bsp')).write_bytes(data)
    (out/'battlefield.json').write_text(json.dumps(side,separators=(',',':'))+'\n')
    if signs:signs(out/'signage')


def cook_level(level,*,basename,prefix,signs=None):
    sys.path.insert(0,str(ROOT/'tools/art'))
    import industrial_profile
    from andromeda_campaign import PROFILE,bindings
    private=industrial_profile.profile()==PROFILE
    if private:
        out=industrial_profile.world_dir('signal-breach').parent/basename
        surfaces=None
    else:
        out=ROOT/'games/signal-breach/environment'/basename
        surfaces=ROOT/'resources/industrial-surfaces'
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--q3map2',type=Path,required=True);parser.add_argument('--surfaces',type=Path,default=surfaces)
    parser.add_argument('--out',type=Path,default=out)
    parser.add_argument('--work',type=Path)
    if level.get('staticAssemblies'):
        export=parser.add_mutually_exclusive_group()
        export.add_argument('--scener',type=Path,default=which('scener'),help='canonical Scener executable with OBJ exporter')
        export.add_argument('--scener-exports',type=Path,help='verified canonical OBJ/MTL exports plus SHA receipt from the original .blk source')
    a=parser.parse_args()
    if private:
        if out.resolve()!=out or a.out.resolve()!=out:
            parser.error('Andromeda requires output in the private campaign cache')
        industrial_profile.assert_dev(out)
        if a.work is not None:
            a.work=a.work.resolve()
            if a.work.is_relative_to(ROOT):
                parser.error('Andromeda work must stay outside the source checkout')
            industrial_profile.assert_dev(a.work)
        lib=industrial_profile.prepare()
        if a.surfaces is not None and a.surfaces.resolve()!=lib:
            parser.error('Andromeda uses the verified private material cache')
        reg=bindings(lib)
    else:
        a.out.mkdir(parents=True,exist_ok=True)
        lib=a.surfaces
        reg=json.loads((lib/'materials.json').read_text())
    with tempfile.TemporaryDirectory() as tmp:
        tmp=Path(tmp);textures=tmp/'textures'
        palette_pins={};emit=stage_cook_materials(level,lib,reg,textures,prefix,palette_pins,private=private)
        work=a.work or tmp/'q3'
        static=None
        if level.get('staticAssemblies'):
            from tactical_scener import export_scener,replay_scener_exports
            static=replay_scener_exports(level,a.scener_exports) if a.scener_exports else export_scener(level,a.scener,work/'scener')
        world,side,model=build(level,emit,prefix=prefix,scener=static)
        if palette_pins:side['surfacePins']=palette_pins
        if private and level.get('surfacePalette'):side['surfacePalette']=PROFILE
        if static:
            for receipt in static[2]:print('Scener static:',json.dumps(receipt),flush=True)
        # Every equipment finish uses the same authored detail map in the app.
        # Supply q3map2 the actual finish reflectance during bounce calculation.
        with Image.open(lib/reg['industrial/prop-detail']) as detail:
            grain=detail.convert('L')
        for key,(paint,lens) in side['propPaint'].items():
            bands=[grain.point([round(i*((paint>>s)&255)/255) for i in range(256)]) for s in (16,8,0)]
            Image.merge('RGB',bands).save(textures/(key+'.png'))
        mesh=work/'baseq3'/world['modelEntity'];mesh.parent.mkdir(parents=True,exist_ok=True);mesh.write_text(model)
        recipe=level.get('bakeRecipe')
        options=dict(lightmap_density=recipe['lightmapDensity'],bounce=recipe['radiosityBounces']) if recipe else dict(lightmap_density=.65)
        data=compile_world(world,a.q3map2,textures,work,**options)
        write_cooked_level(a.out,basename,data,side,signs)
        if private and basename!='cold-return':
            industrial_profile.seal_campaign(basename,lib)
        print(f'{len(world["solids"])} structural brushes; {len(world["clip_boxes"])} authored collision brushes; {len(side["shaders"])} shaders; BSP bytes {len(data)}')
