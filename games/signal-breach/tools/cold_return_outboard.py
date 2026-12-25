"""Original, baked-only Scener assemblies below the existing tactics board.

Explicit folded-world placement; no new walkable slabs, collider rows, actor
lights, runtime prefabs or materials. Each assembly is an editable local BLK
exported with the canonical Scener OBJ exporter into cook scratch. It uses
Cold Return's existing 256px equipment detail atlas and paint bindings.
"""
from collections import defaultdict
import math
from pathlib import Path
import subprocess
import sys

from cold_return_props import PAINT,LENSES,finish_uv

ROOT=Path(__file__).resolve().parents[3]
PREFABS=Path(__file__).resolve().parents[1]/'art/scener'
sys.path.insert(0,str(ROOT/'plugins/city/tools/props'))
from prop_geometry import objects,islands,turned,faceted_panels,cross,dot,sub


def require(condition,reason):
    if not condition: raise ValueError(reason)


def finite(values,n):
    return len(values)==n and all(type(v) in (float,int) and math.isfinite(v) for v in values)


def bounds(points):
    pts=list(points)
    require(pts,'Empty outboard mesh')
    return (*map(min,zip(*pts)),*map(max,zip(*pts)))


def overlaps(a,b,epsilon=1e-6):
    return all(a[i]<b[i+3]-epsilon and b[i]<a[i+3]-epsilon for i in range(3))


def contains(box,p,tolerance=1e-5):
    return all(box[i]-tolerance<=p[i]<=box[i+3]+tolerance for i in range(3))


def validate_placement(level,row):
    name=row['name']; origin,env,host=row['origin'],row['envelope'],row['hostWall']
    require(finite(origin,3) and finite(env,6) and finite(host,6),f'{name}: nonfinite placement')
    require(all(env[i]<env[i+3] and host[i]<host[i+3]for i in range(3)),f'{name}: empty enclosure')
    require(env[4]<=-.35,f'{name}: crosses gameplay clearance plane')
    # The assembly bolts onto an actual existing below-deck wall face. It
    # cannot migrate into a corridor or silently create an isolated platform.
    require(any(r[1]=='box' and all(abs(a-b)<1e-6 for a,b in zip(r[2:8],host))for r in level['art']),
            f'{name}: existing pressure wall missing')
    require(overlaps(env,host),f'{name}: envelope not attached to hull')
    require(not any(env[0]<r[2] and r[0]<env[3] and env[2]<r[3] and r[1]<env[5] for r in level['deck']),
            f'{name}: overlaps walkable deck projection')
    require(type(row.get('quarterTurns')) is int and 0<=row['quarterTurns']<4,f'{name}: invalid rigid compass rotation')
    require(type(row['triangleBudget']) is int and 0<row['triangleBudget']<=2400,f'{name}: invalid detail budget')
    prefab=row['prefab']
    require(isinstance(prefab,str) and prefab.isascii() and prefab.isalnum(),f'{name}: invalid local prefab name')
    source=PREFABS/(prefab+'.blk')
    require(source.is_file() and not source.is_symlink(),f'{name}: editable Scener prefab absent')
    return source


def read_faces(path):
    """Use actual Scener's Y-up, metre-space OBJ, not generated substitutes."""
    result=[];parts=defaultdict(list);raw=removed=0
    for name,color,triangles in objects(path):
        paint=name.split('_',1)[0]
        require(paint in PAINT,f'{name}: unknown shared finish')
        raw+=len(triangles);valid=[]
        for tri in triangles:
            require(all(finite(p,3) and finite(n,3) and finite(uv,2) for p,n,uv in tri),f'{name}: bad OBJ vertex')
            a,b,c=(v[0]for v in tri);normal=cross(sub(b,a),sub(c,a))
            if dot(normal,normal)<=1e-20:
                removed+=1;continue
            require(dot(normal,tuple(map(sum,zip(*(v[1]for v in tri)))))>0,f'{name}: reversed exported surface')
            valid.append(tri);parts[name].extend(p for p,_,_ in tri)
        if not valid:continue
        # Actual connected UV charts; preserve each triangle's position and
        # winding. Turned shells use the shared metric lathe mapper, bevelled
        # prisms use real planar charts, boxes retain their exported seams.
        charts=turned(triangles) if '_turned_' in name else faceted_panels(valid) if '_beveled_' in name else islands(valid)
        for chart in charts:
            chart=list(chart)
            coords=[uv for tri in chart for _,_,uv in tri]
            u,v=zip(*coords)
            require(max(u)-min(u)>1e-10 and max(v)-min(v)>1e-10,f'{name}: collapsed chart')
            uv=finish_uv(paint,coords)
            for i,tri in enumerate(chart):
                pts=[p for p,_,_ in tri];st=uv[3*i:3*i+3]
                require(abs((st[1][0]-st[0][0])*(st[2][1]-st[0][1])-(st[2][0]-st[0][0])*(st[1][1]-st[0][1]))>1e-14,
                        f'{name}: collapsed atlas triangle')
                result.append((paint,pts,st))
    require(raw>0 and len(result)==raw-removed,'Scener triangle accounting changed')
    return result,parts,raw,removed


def assemble(level,exports):
    """Return verified world-space finite triangles and static Q3 spot specs."""
    faces=[];lights=[];receipts=[]
    for row in level.get('outboardAssemblies',()):
        validate_placement(level,row)
        require(row['prefab'] in exports,f"Missing actual Scener export for {row['prefab']}")
        triangles,parts,raw,removed=read_faces(exports[row['prefab']])
        require(raw<=row['triangleBudget'],f"{row['name']}: {raw} exported triangles exceed budget")
        origin,env,host=row['origin'],row['envelope'],row['hostWall']
        def rotate(p):
            x,y,z=p
            for _ in range(row['quarterTurns']):x,z=z,-x
            return x,y,z
        def world(p):return tuple(a+b for a,b in zip(origin,rotate(p)))
        points=[world(p)for _,tri,_ in triangles for p in tri]
        require(all(contains(env,p) for p in points),f"{row['name']}: exported geometry outside safe enclosure")
        require(any(contains(host,p)for p in points),f"{row['name']}: actual mesh not mounted onto wall")
        faces.extend((paint,[world(p)for p in tri],uv)for paint,tri,uv in triangles)
        for lamp in row.get('lights',()):
            at,normal=lamp['at'],lamp['normal'];part=lamp['part']
            require(part.split('_',1)[0] in LENSES and part in parts,f'{part}: missing actual lens')
            require(finite(at,3) and finite(normal,3) and .95<=math.sqrt(dot(normal,normal))<=1.05 and normal[1]<-.6,
                    f'{part}: invalid downward fixture direction')
            require(contains(bounds(parts[part]),at,.08),f'{part}: light not adjacent to exported lens')
            require(lamp['source'] in ('lights/strip-cyan','lights/strip-amber') and 0<lamp['watts']<=32 and 0<lamp['range']<=4,
                    f'{part}: unexpected exterior practical')
            lights.append({**lamp,'at':world(at),'normal':rotate(normal)})
        receipts.append({'name':row['name'],'rawTriangles':raw,'degenerateExportFaces':removed,
                         'bakedTriangles':len(triangles),'worldBounds':list(bounds(points))})
    return faces,lights,receipts


def export_scener(level,scener,directory):
    directory=Path(directory);directory.mkdir(parents=True,exist_ok=True)
    exports={}
    for row in level.get('outboardAssemblies',()):
        source=validate_placement(level,row);key=row['prefab']
        if key in exports:continue
        require(scener is not None and Path(scener).is_file(),'Cold Return outboard art requires the canonical Scener --export executable')
        target=directory/(source.stem+'.obj')
        subprocess.run([str(Path(scener).resolve()),'--export',str(target.resolve()),str(source.resolve())],check=True)
        require(target.is_file() and target.with_suffix('.mtl').is_file(),f'{source.name}: incomplete Scener export')
        exports[key]=target
    return assemble(level,exports)
