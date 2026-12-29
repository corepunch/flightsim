"""Shared authoring-only Scener export adapter for original tactical worlds.

Read actual canonical OBJ exports in metres, preserve connected source UV
charts, map existing equipment atlas finishes, and feed static world-space
triangles to the shared Q3 detail cook. Never load Scener models at runtime.
"""
from collections import defaultdict
import math,hashlib,json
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
        charts=turned(triangles) if '_turned_' in name else faceted_panels(valid) if any(k in name for k in ('_beveled_','_annular_')) else islands(valid)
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



def triangle_distance(p,tri):
    """Point-to-surface distance, including facet edges, for real hull mounts."""
    a,b,c=tri;ab=sub(b,a);ac=sub(c,a);q=sub(p,a)
    u0,u1,u2=dot(ab,ab),dot(ab,ac),dot(ac,ac)
    den=u0*u2-u1*u1
    if den>1e-20:
        v=(dot(q,ab)*u2-dot(q,ac)*u1)/den;w=(dot(q,ac)*u0-dot(q,ab)*u1)/den
        if min(v,w,1-v-w)>=-1e-8:
            proj=tuple(a[i]+v*ab[i]+w*ac[i]for i in range(3));return math.dist(p,proj)
    def edge(a,b):
        d=sub(b,a);q=sub(p,a);t=max(0,min(1,dot(q,d)/max(dot(d,d),1e-20)))
        return math.dist(p,tuple(a[i]+t*d[i]for i in range(3)))
    return min(edge(a,b),edge(b,c),edge(c,a))


def assemble(level,exports):
    """Return actual placed faces, verified fixture spots, and mount receipts.

    Lower assemblies cannot enter the tactical plane; exterior assemblies
    cannot project over the board. Floor attachments must physically reach
    the floor underside. Exterior hosts must touch already validated mesh.
    """
    sources={};placed={};faces=[];lights=[];receipts=[]
    for row in level.get('staticAssemblies',()):
        name,key=row['name'],row['prefab'];origin,env=row['origin'],row['bounds'];turns=row['quarterTurns']
        require(key not in placed and key in exports,f'{name}: missing or duplicate actual export')
        require(finite(origin,3)and finite(env,6)and all(env[i]<env[i+3]for i in range(3)),f'{name}: malformed assembly bounds')
        require(type(turns)is int and 0<=turns<4,f'{name}: non-rigid orientation')
        kind=row['kind'];require(kind in ('lower','exterior'),f'{name}: unknown static assembly class')
        require(type(row['triangleBudget'])is int and 0<row['triangleBudget']<=2400,f'{name}: invalid detail budget')
        raw,parts,count,removed=read_faces(exports[key]);require(count<=row['triangleBudget'],f'{name}: exported triangles exceed budget')
        def rotate(p):
            x,y,z=p
            for _ in range(turns):x,z=z,-x
            return x,y,z
        def world(p):return tuple(a+b for a,b in zip(origin,rotate(p)))
        triangles=[(mat,[world(p)for p in tri],uv)for mat,tri,uv in raw];points=[p for _,tri,_ in triangles for p in tri]
        require(all(contains(env,p)for p in points),f'{name}: actual export outside authored bounds')
        if kind=='lower':
            require(max(p[1]for p in points)<=-.29999,f'{name}: machinery crosses physical deck')
            contact=[p for p in points if abs(p[1]+.3)<.045 and any(r[0]<=p[0]<=r[2] and r[1]<=p[2]<=r[3]for r in level['deck'])]
            require(contact,f'{name}: no actual contact at floor underside')
        else:
            for _,tri,_ in triangles:
                if max(p[1]for p in tri)<-.3:continue
                a,_,b,A,_,B=bounds(tri)
                require(not any(a<r[2] and r[0]<A and b<r[3] and r[1]<B for r in level['deck']),f'{name}: exterior artwork intrudes over tactical deck')
            host=placed.get(row.get('host'));require(host,f'{name}: actual prior hull host required')
            # Find a genuine contact on a low physical socket, not an overlap
            # of the entire station's broad bounding boxes.
            search=[p for p in points if p[1]<0]
            distances=[]
            for p in search:
                near=[tri for _,tri,_ in host if contains(bounds(tri),p,.18)]
                distances.extend(triangle_distance(p,tri)for tri in near)
            require(distances and min(distances)<=.18,f'{name}: exterior socket not attached to actual hull')
            contact=search
        placed[key]=triangles;sources[key]=(row,parts)
        faces.extend(triangles)
        receipts.append({'name':name,'rawTriangles':count,'bakedTriangles':len(raw),'degenerateExportFaces':removed,
                         'worldBounds':list(bounds(points)),'contactVertices':len(contact)})
    for lamp in level.get('propLights',()):
        row,parts=sources[lamp['prefab']];at,normal=lamp['at'],lamp['normal'];part=lamp['part']
        require(part.split('_',1)[0]in LENSES and part in parts,f'{part}: missing actual fixture lens')
        require(finite(at,3)and finite(normal,3)and .95<=math.sqrt(dot(normal,normal))<=1.05 and normal[1]<-.3,f'{part}: invalid static light direction')
        require(contains(bounds(parts[part]),at,.08),f'{part}: fixture light not adjacent to lens')
        require(lamp['source']in ('lights/strip-cyan','lights/strip-amber') and 0<lamp['watts']<=64 and 0<lamp['range']<=8,f'{part}: invalid exterior light')
        def rot(p):
            x,y,z=p
            for _ in range(row['quarterTurns']):x,z=z,-x
            return x,y,z
        lights.append({**lamp,'at':tuple(a+b for a,b in zip(row['origin'],rot(at))),'normal':rot(normal)})
    return faces,lights,receipts


def export_scener(level,scener,directory):
    directory=Path(directory);directory.mkdir(parents=True,exist_ok=True);exports={}
    for row in level.get('staticAssemblies',()):
        name=row['prefab'];require(isinstance(name,str)and name.isascii()and name.isalnum(), 'Invalid source prefab identifier')
        source=PREFABS/(name+'.blk');require(source.is_file()and not source.is_symlink(),f'{name}: original Scener source missing')
        require(scener is not None and Path(scener).is_file(),'Tactical static assemblies require canonical Scener --export')
        output=directory/(name+'.obj')
        subprocess.run([str(Path(scener).resolve()),'--export',str(output.resolve()),str(source.resolve())],check=True)
        require(output.is_file()and output.with_suffix('.mtl').is_file(),f'{name}: incomplete Scener export')
        exports[name]=output
    return assemble(level,exports)


def replay_scener_exports(level,directory):
    """Use canonical previously exported OBJ/MTL on a build-only host.

    This is not a replacement exporter: every actual source .blk and export
    byte hash is pinned, and the same geometry/winding/UV/contact checks run.
    No unverified intermediary mesh is admitted to a production Q3 bake.
    """
    directory=Path(directory);receipt=json.loads((directory/'export-receipt.json').read_text())
    names={row['prefab']for row in level.get('staticAssemblies',())}
    expected_blks={name+'.blk'for name in names};expected_exports={name+ext for name in names for ext in ('.obj','.mtl')}
    require(names and expected_blks==set(receipt.get('sourceBlks',{})) and expected_exports==set(receipt.get('exports',{})), 'Canonical Scener export receipt does not match assembly list')
    def verify(path,expected):
        require(path.is_file()and not path.is_symlink()and hashlib.sha256(path.read_bytes()).hexdigest()==expected,f'{path.name}: canonical Scener export hash mismatch')
    for fname in expected_blks:verify(PREFABS/fname,receipt['sourceBlks'][fname])
    for fname in expected_exports:verify(directory/fname,receipt['exports'][fname])
    digest=receipt.get('canonicalScenerBinarySHA256','')
    require(isinstance(digest,str)and len(digest)==64 and all(c in '0123456789abcdef'for c in digest),'Missing canonical Scener exporter identity')
    return assemble(level,{name:directory/(name+'.obj')for name in names})
