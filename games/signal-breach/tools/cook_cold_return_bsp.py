"""Cook the authored Cold Return deck and tactics sidecar, never the old Relay level.

Authoring space uses metres, +Y up, +Z toward the player. Q3 uses 32 units/m
and +Z up. Box face orientation, lamp fits and along/cross floor trim UVs come
from the same authored basis used by the lighting study.
"""
import argparse, json, math, sys, tempfile
from collections import defaultdict
from pathlib import Path
from shutil import copyfile, which
from PIL import Image
from cold_return import load
from cold_return_tactics import compile_grid
from cold_return_radiosity import box_faces, add, sub, dot, scale, normalize
from cold_return_props import placed_faces, PAINT, LENSES
from cold_return_outboard import export_scener
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'tools/bsp'))
from compile_q3_world import compile_world

def q3(p): return (p[0],-p[2],p[1])
def role_key(name):
    kind,stem=name.split('/')
    return 'cold/'+kind.removeprefix('andromeda-')+'_'+stem
def box_polys(row):
    for i,f in enumerate(box_faces(row)):
        pts=[add(add(f.centre,scale(f.u,a)),scale(f.v,b)) for a,b in [(-1,-1),(1,-1),(1,1),(-1,1)]]
        if row[1] in ('fit','yawFit'):
            uv=[(0,1),(1,1),(1,0),(0,0)]
        elif row[1]=='deckTrim' and i==2:
            axis,length,start,width=row[8:]
            uv=[(p[0]/length,(p[2]-start)/width) if not axis else (p[2]/length,1-(p[0]-start)/width) for p in pts]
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

def build(level,emit_rgb,*,outboard=None):
    orbital_faces,orbital_lights,orbital_receipts=outboard or ([],[],[])
    expected=len(level.get("outboardAssemblies",()))
    if len(orbital_receipts)!=expected or bool(orbital_faces)!=bool(expected):
        raise ValueError("Explicitly export every authored Cold Return outboard prefab with Scener before BSP assembly")
    solid=[];detail=defaultdict(list);aliases={}
    def surface(role,pts,uv,paint=None):
        key=role_key(role) if paint is None else "cold/prop_"+paint;aliases[key]=role;k=(key,math.floor(pts[0][0]/10),math.floor(pts[0][2]/10))
        for i in range(1,len(pts)-1):detail[k].append([(pts[j],uv[j]) for j in (0,i,i+1)])
    for row in level['art']:
        role,shape,*v=row;key=role_key(role);aliases[key]=role
        if shape in ('box','deckTrim','fit','slope','yawFit'):
            faces=list(box_polys(row))
            # Structural shells carve PVS; tiny fittings must not fracture BSP planes.
            if shape=='box' and min(b-a for a,b in zip(v,v[3:]))>=.20 and max(b-a for a,b in zip(v,v[3:]))>=3:
                solid.append(dict(material=key,detail=False,faces=[[(*q3(p),*st) for p,st in zip(ps,uv)] for ps,uv in faces]))
                continue
        elif shape in ('drum','pipe'):faces=round_polys(row)
        elif shape=='screen':faces=[screen_poly(row)]
        else:raise ValueError(f'Unsupported Cold Return shape {shape}')
        for pts,uv in faces:surface(role,pts,uv)
    for p in level['props']:
        for paint,pts,normal,uv in placed_faces(level,p):surface('industrial/prop-detail',pts,uv,paint)
    # Authored exterior detail shares the exact existing equipment atlas and
    # spatial ASE batches; it creates no structural brush or gameplay clip.
    for paint,pts,uv in orbital_faces:surface('industrial/prop-detail',pts,uv,paint)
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
    # Only offboard baked spotlights: deliberately no dynamic actor spot,
    # tactic grid cell, collision volume or game-level runtime decoration.
    for e in orbital_lights:
        p=e['at'];n=normalize(e['normal']);target=add(p,scale(n,e['range']))
        spots.append(dict(origin=q3(p),target=q3(target),cone=65,strength=5.0*e['watts'],color=emit_rgb[e['source']]))
    world=dict(solids=solid,clip_boxes=clips,start=q3((x,1.3,z)),spotlights=spots,lights=[],modelNames=sorted(aliases),modelEntity='models/cold.ase')
    ext=[q3(vertex) for tris in detail.values() for tri in tris for vertex,st in tri]
    ext.extend(value for s in spots for value in (s['origin'],s['target']))
    world['extraBounds']=[list(map(min,zip(*ext))),list(map(max,zip(*ext)))]
    side={key:level[key] for key in ('location','briefing','sectorNames','route','spots','shadowSpots','signs')}
    side.update(schema=3,tactics=compile_grid(level),shaders=aliases,unitsPerMeter=32,
                propPaint={k:[PAINT[k.removeprefix('cold/prop_')],k.removeprefix('cold/prop_') in LENSES] for k in aliases if k.startswith('cold/prop_')})
    return world,side,ase(detail)

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--q3map2',type=Path,required=True);parser.add_argument('--surfaces',type=Path,default=ROOT/'resources/industrial-surfaces')
    parser.add_argument('--out',type=Path,default=ROOT/'games/signal-breach/environment/cold-return')
    parser.add_argument('--work',type=Path)
    parser.add_argument('--scener',type=Path,default=which('scener'),help='canonical Scener executable with OBJ exporter for the edited outboard prefab')
    a=parser.parse_args();a.out.mkdir(parents=True,exist_ok=True)
    lib=a.surfaces;reg=json.loads((lib/'materials.json').read_text());level=load()
    with tempfile.TemporaryDirectory() as tmp:
        tmp=Path(tmp);textures=tmp/'textures'
        emit={}
        for role in sorted({r[0] for r in level['art']}|{'industrial/prop-detail'}):
            key=role_key(role)
            for suffix in ('','-emit'):
                basename=reg.get(role+suffix)
                if not basename and suffix:continue
                if not basename:raise ValueError(f'Missing original or CC0 albedo {role}')
                if Path(basename).name!=basename:raise ValueError(f'Nonlocal registry binding {basename}')
                file=lib/basename;out=textures/(key+suffix+file.suffix.lower());out.parent.mkdir(parents=True,exist_ok=True);copyfile(file,out)
                if suffix:
                    with Image.open(file) as im: c=im.convert('RGB').resize((1,1)).getpixel((0,0))
                    emit[role]=[v/max(1,*c) for v in c]
        work=a.work or tmp/'q3'
        outboard=export_scener(level,a.scener,work/'scener')
        world,side,model=build(level,emit,outboard=outboard)
        for receipt in outboard[2]: print('Scener exterior:',json.dumps(receipt),flush=True)
        # Every equipment finish uses the same authored detail map in the app.
        # Supply q3map2 the actual finish reflectance during bounce calculation.
        with Image.open(lib/reg['industrial/prop-detail']) as detail:
            grain=detail.convert('L')
        for key,(paint,lens) in side['propPaint'].items():
            bands=[grain.point([round(i*((paint>>s)&255)/255) for i in range(256)]) for s in (16,8,0)]
            Image.merge('RGB',bands).save(textures/(key+'.png'))
        mesh=work/'baseq3'/world['modelEntity'];mesh.parent.mkdir(parents=True,exist_ok=True);mesh.write_text(model)
        data=compile_world(world,a.q3map2,textures,work,lightmap_density=.65)
        (a.out/'cold-return.bsp').write_bytes(data)
        (a.out/'battlefield.json').write_text(json.dumps(side,separators=(',',':'))+'\n')
        print(f'{len(world["solids"])} structural brushes; {len(world["clip_boxes"])} authored collision brushes; {len(side["shaders"])} shaders; BSP bytes {len(data)}')

if __name__=='__main__':main()

