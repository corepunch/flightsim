"""Compile convex world solids with id's qbsp3, qvis3 and qrad3.

Input coordinates are metres, Z up. Each outward polygon corner carries XYZ,
diffuse UV and detail UV. Coplanar polygons may partition one material face.
"""
import argparse
import json
import math
import re
from pathlib import Path
import struct
import subprocess
import tempfile
import time

from PIL import Image

UNITS = 32
DETAIL = 1 | (1 << 27)


def sub(a, b):
    return tuple(x-y for x, y in zip(a,b))


def dot(a, b):
    return sum(x*y for x,y in zip(a,b))


def cross(a, b):
    return (a[1]*b[2]-a[2]*b[1], a[2]*b[0]-a[0]*b[2], a[0]*b[1]-a[1]*b[0])


def unit(a):
    length = math.sqrt(dot(a,a))
    return tuple(x/length for x in a)


def bounds(points):
    axes = list(zip(*points))
    return [min(axis) for axis in axes], [max(axis) for axis in axes]


def box_faces(lo, hi):
    for axis in range(3):
        for upper in (False, True):
            a = list(lo)
            a[axis] = hi[axis] if upper else lo[axis]
            j,k = (axis+1)%3,(axis+2)%3
            b,c = a.copy(),a.copy()
            b[j],c[k] = hi[j],hi[k]
            yield (a,c,b) if upper else (a,b,c)


def map_side(points, name, contents, flags, surface, scale):
    plane = " ".join("( %.5f %.5f %.5f )" % tuple(v*UNITS for v in p[:3]) for p in points)
    return f"{plane} {name} 0 0 0 {scale:g} {scale:g} {contents} {flags} {surface}"


def write_map(world, path, lightmap_density=1.0):
    groups = [[]]  # Quake reserves texinfo value zero for ordinary materials.
    lines = ['{', '"classname" "worldspawn"']
    lo,hi = bounds(v[:3] for solid in world['solids'] for face in solid['faces'] for v in face)
    # Seal the complete visual extent, including foundations and the backdrop.
    sky_min = [x-1 for x in lo]
    sky_max = [x+1 for x in hi]
    sky_max[2] += 16  # Leave headroom for overhead and chase cameras.
    if world.get('sun'):
        x,y,z,strength,r,g,b = world['sun']
        vector = lambda v: ' '.join(f'{k:g}' for k in v)
        for k,value in (('_sun_direction',vector((x,y,z))),('_sun_color',vector((r,g,b))),
                        ('_sunlight',str(strength)),('_sky_min',vector([v*UNITS for v in sky_min])),
                        ('_sky_max',vector([v*UNITS for v in sky_max]))):
            lines.append(f'"{k}" "{value}"')
    for axis in range(3):
        for high in (False,True):
            a,b = [x-1 for x in sky_min],[x+1 for x in sky_max]
            if high: a[axis] = sky_max[axis]
            else: b[axis] = sky_min[axis]
            lines.append('{')
            lines.extend(map_side(f,'sky',1,4,0,2) for f in box_faces(a,b))
            lines.append('}')
    for solid in world['solids']:
        material = solid['material']
        if not re.fullmatch(r'[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*', material) or len(material) >= 32:
            raise ValueError(f'Invalid Quake II material name {material!r}')
        faces = solid['faces']
        points = [v[:3] for face in faces for v in face]
        center = tuple(sum(axis)/len(axis) for axis in zip(*points))
        lo,hi = bounds(points)
        # Large continuous walls partition visibility, small decorative solids still block bake rays.
        structural = max(hi[i]-lo[i] for i in range(3)) >= 8 and min(hi[i]-lo[i] for i in range(3)) >= .24
        contents = DETAIL if solid.get('detail',not structural) else 1
        planes = {}
        lines.append('{')
        for face in faces:
            a,b,c = (v[:3] for v in (face[0],face[1],face[-1]))
            n = unit(cross(sub(b,a),sub(c,a)))
            if dot(n,sub(a,center)) < 0:
                n = tuple(-x for x in n)
                b,c = c,b
            key = tuple(round(v,4) for v in (*n,dot(n,a)))
            if key not in planes:
                planes[key] = len(groups)
                groups.append([])
                # Large foundations use coarser light samples. Diffuse UVs stay authored.
                default_scale = 2 if max(hi[i]-lo[i] for i in range(3))>60 else .5
                scale = solid.get('lightmap_scale',default_scale) / lightmap_density
                lines.append(map_side((a,c,b),material,contents,0,planes[key],scale))
            groups[planes[key]].append(face)
        lines.append('}')
    lines.extend(['}', '{', '"classname" "info_player_start"', '"origin" "%g %g %g"' % tuple(v*UNITS for v in world['start']), '}'])
    for x,y,z,radius,r,g,b in world['lights']:
        lines.extend(['{','"classname" "light"',f'"origin" "{x*UNITS:g} {y*UNITS:g} {z*UNITS:g}"',
                      f'"light" "{radius*UNITS:g}"', f'"_color" "{r:g} {g:g} {b:g}"','}'])
    path.write_text('\n'.join(lines))
    return groups


def write_textures(folder, world, textures):
    pics, tiles = folder/'pics',folder/'textures'
    pics.mkdir()
    tiles.mkdir()
    palette = [v for i in range(256) for v in ((i>>5)*255//7, ((i>>2)&7)*255//7, (i&3)*255//3)]
    swatches = Image.new("P",(16,16))
    swatches.putpalette(palette)
    swatches.save(pics/"colormap.pcx")
    for name in sorted({s['material'] for s in world['solids']} | {'sky'}):
        source = textures/(name+'.png')
        if not source.is_file():
            source = textures/(name+'.jpg')
        if source.is_file():
            im = Image.open(source).convert('RGB')
        else:
            im = Image.new('RGB',(16,16),world.get('colors',{}).get(name,'#606060'))
        w,h = im.size
        levels,offsets,offset = [],[],100
        for mip in range(4):
            buf = im.resize((w>>mip,h>>mip),Image.Resampling.BOX).quantize(palette=swatches).tobytes()
            levels.append(buf)
            offsets.append(offset)
            offset += len(buf)
        wal = tiles/(name+'.wal')
        wal.parent.mkdir(exist_ok=True,parents=True)
        wal.write_bytes(struct.pack('<32s6I32s3i',name.encode(),w,h,*offsets,b'',0,1,0)+b''.join(levels))


def validate_lights(bsp, lights):
    # qrad3 indexes its light list by leaf cluster. Catch a lamp inside solid
    # geometry before passing the file to the original compiler.
    lumps = [struct.unpack_from('<ii',bsp,8+i*8) for i in range(19)]
    for light in lights:
        node = 0
        while node >= 0:
            plane,front,back = struct.unpack_from('<3i',bsp,lumps[4][0]+node*28)
            x,y,z,d = struct.unpack_from('<4f',bsp,lumps[1][0]+plane*20)
            node = front if dot(light[:3],(x,y,z))*UNITS>d else back
        cluster, = struct.unpack_from('<h',bsp,lumps[8][0]+(~node)*28+4)
        if cluster < 0:
            raise ValueError(f'Light at {light[:3]} is inside a solid or outside the sealed world')


def compile_world(world, tools, textures, folder, lightmap_density=1.0):
    game = folder/'quake2'/'baseq2'
    maps = game/'maps'
    maps.mkdir(parents=True)
    path = maps/'world.map'
    groups = write_map(world,path,lightmap_density)
    write_textures(game,world,textures)
    for tool,options in [('qbsp3',[]),('qvis3',[]),('qrad3',['-extra','-chop','128','-bounce','8','-ambient',str(world.get('ambient',0))])]:
        start = time.monotonic()
        if tool=='qrad3':
            validate_lights(path.with_suffix('.bsp').read_bytes(),world['lights'])
        subprocess.run([tools.resolve()/tool,*options,path.with_suffix('')],check=True)
        print(f'{tool} {time.monotonic()-start:.2f}s',flush=True)
    data = path.with_suffix('.bsp').read_bytes()
    for lump in (3,7):
        if struct.unpack_from('<ii',data,8+lump*8)[1]<=0:
            raise ValueError('Compiled world requires visibility and RGB lighting')
    from material_coords import add_material_vertices
    return add_material_vertices(data,groups,UNITS)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('output',type=Path)
    parser.add_argument('--textures',type=Path,required=True)
    parser.add_argument('--tools',type=Path,required=True)
    parser.add_argument('--lightmap-density',type=float,default=1.0,
                        help='linear multiplier for light samples per metre')
    parser.add_argument('--lightmap-format',choices=('raw','jpeg'),default='raw',
                        help='store standard Quake II RGB or JPEG-compressed lightmaps')
    args = parser.parse_args()
    if not math.isfinite(args.lightmap_density) or args.lightmap_density<=0:
        parser.error('--lightmap-density must be a positive finite number')
    with tempfile.TemporaryDirectory() as work:
        bsp = compile_world(json.loads(args.source.read_text()),args.tools,args.textures,Path(work),args.lightmap_density)
    if args.lightmap_format=='jpeg':
        from lightmap_jpeg import compress_lightmaps
        bsp=compress_lightmaps(bsp)
    with tempfile.TemporaryDirectory(dir=args.output.parent) as stage:
        result = Path(stage)/'world.bsp'
        result.write_bytes(bsp)
        result.replace(args.output)


if __name__=='__main__':
    main()
