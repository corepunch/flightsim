"""Bake the exact editable, separate static Scener props into the Q3 world.

Visible BSP vertex-lit triangles are the only runtime static prop instance;
ordinary movable inventory remains loaded as its separate model.
"""
from pathlib import Path
import shutil
import sys
import re
import json
import math
import struct
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'tools/bsp'))
from static_model_obj import export_obj

PREFIX='drift-props/'
def alias(material):
    if not re.fullmatch(r'[A-Za-z0-9_-]+',material):raise ValueError(material)
    return PREFIX+material.lower()

def is_static(row):
    return not row.get('sign')and not row.get('cargo')

def baked_rows(props):
    return [p for p in props if is_static(p)]

def validate_static_pair(bsp,spec,catalog):
    """Reject mixed old/new resource pairs before packaging either profile.

    A legacy world explicitly has zero baked rows and zero baked model
    surfaces. A cooked world has every static placement baked, the exact
    original model triangle count and its actual material role set.
    Full source corner/layout equivalence is separately checked by the
    production test_static_prop_bsp oracle.
    """
    static=baked_rows(spec['props'])
    rows=[p for p in static if p.get('baked')]
    if (rows and len(rows)!=len(static)) or any(p.get('baked')for p in spec['props']if not is_static(p)):
        raise ValueError(f"{bsp}: mixed baked/unbaked static placements")
    expected_roles=set();expected_triangles=0
    for p in rows:
        model=catalog[p['mesh']]
        expected_triangles+=model['triangles'];expected_roles.update('textures/'+alias(m)for m in model['materials'])
    data=Path(bsp).read_bytes()
    if len(data)<144 or data[:8]!=b'IBSP'+struct.pack('<i',46):raise ValueError(f"{bsp}: not a Quake III v46 world")
    def lump(i):
        start,length=struct.unpack_from('<ii',data,8+i*8)
        if start<0 or length<0 or start+length>len(data):raise ValueError(f"{bsp}: invalid lump {i}")
        return data[start:start+length]
    shaders=[r[0].split(b'\0')[0].decode('ascii')for r in struct.iter_unpack('<64sii',lump(1))]
    actual_roles=set();actual_triangles=0
    for face in struct.iter_unpack('<26i',lump(13)):
        if not 0<=face[0]<len(shaders):raise ValueError(f"{bsp}: invalid shader index")
        role=shaders[face[0]]
        if not role.startswith('textures/'+PREFIX):continue
        if face[2]!=3 or face[6]%3 or face[7]>=0:raise ValueError(f"{bsp}: malformed static model surface")
        actual_roles.add(role);actual_triangles+=face[6]//3
    if actual_roles!=expected_roles or actual_triangles!=expected_triangles:
        raise ValueError(f"{bsp}: mismatched baked static model geometry and gameplay sidecar ({actual_triangles} != {expected_triangles}); recook both")
    return actual_triangles

def runtime_models(maps,verify=False):
    """Only still independent meshes from the actual staged sidecars."""
    models=set()
    if verify:catalog=json.loads((maps.parent/'data/station-props.json').read_text())['models']
    for name in ('drift','sluice','cinder','helix','freeport','ship'):
        spec=json.loads((maps/(name+'.json')).read_text())
        if verify:validate_static_pair(maps/(name+'.bsp'),spec,catalog)
        for p in spec['props']:
            if not p.get('sign')and(p.get('cargo')or not p.get('baked')):
                if not re.fullmatch(r'[A-Za-z0-9_-]+',p['mesh']):raise ValueError(p)
                models.add(p['mesh'])
    return sorted(models)

def stage(props,models,industrial,textures,model_dir):
    rows=baked_rows(props)
    if not rows:return None
    # Let q3map2 insert each placement as its own misc_model. A single
    # aggregate OBJ collapses same-material triangles across different rooms
    # into enormous PVS surfaces, defeating the original Q3 visibility model.
    # Reuse one local-space original source file for each distinct mesh.
    model_dir.mkdir(parents=True,exist_ok=True)
    names=set();triangles=0;geometry={};entities=[]
    for mesh in sorted({p['mesh']for p in rows}):
        if not re.fullmatch(r'[A-Za-z0-9_-]+',mesh):raise ValueError(mesh)
        slug='station-prop-'+mesh.lower()
        if slug in [g[0]for g in geometry.values()]:raise ValueError('ambiguous model name')
        obj,mtl,material_roles,n=export_obj([(mesh,models/(mesh+'.obj'),(0,0,0),0)],alias,slug+'.mtl')
        (model_dir/(slug+'.obj')).write_text(obj);(model_dir/(slug+'.mtl')).write_text(mtl)
        geometry[mesh]=(slug,n);names.update(material_roles)
    for row in rows:
        slug,n=geometry[row['mesh']]
        x,y,z=row['pos'];yaw=row['yaw'];triangles+=n
        entities.append({'model':'models/'+slug+'.obj','origin':[x,-z,y],'angle':math.degrees(yaw)})
    names=sorted(names)
    # Material chart identity and texture bytes exactly match runtime.
    # Shared industrial files resolve through the current explicit art profile;
    # ordinary model art is from this game only, never a fallback wall tile.
    files={}
    game_textures=models.parent.parent/'textures'
    for mesh in sorted({p['mesh']for p in rows}):
        material=None
        mtl=models/(mesh+'.mtl')
        for l in mtl.read_text().splitlines():
            p=l.split()
            if not p:continue
            if p[0]=='newmtl':material=p[1]
            elif p[0]=='map_Kd':
                if not material or len(p)!=2:raise ValueError(mtl)
                key=alias(material);relative=Path(p[1]);basename=relative.name
                if relative.parts[:-1]==('..','..','textures'):
                    file=game_textures/basename
                elif relative.parts[:-1]==('..','..','..','..','resources','industrial-surfaces'):
                    file=industrial/basename
                else:raise ValueError(f'unapproved model material location: {relative}')
                if not file.is_file()or file.suffix.lower() not in ('.jpg','.png'):raise FileNotFoundError(file)
                if key in files and files[key]!=file:raise ValueError(f'ambiguous material {key}')
                files[key]=file
    if set(names)-files.keys():raise ValueError(f'missing original static prop materials {set(names)-files.keys()}')
    for key in names:
        file=files[key];target=textures/(key+file.suffix.lower());target.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(file,target)
    return {'vertexModelEntities':entities,'vertexModelNames':names,
            'instances':len(rows),'triangles':triangles}

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--runtime',type=Path,required=True)
    args=parser.parse_args()
    print('\n'.join(runtime_models(args.runtime,verify=True)))
