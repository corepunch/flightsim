"""Export and compile metre-scale convex worlds as Quake III maps and BSPs."""
import argparse
import json
import math
import re
import shutil
import struct
import subprocess
import tempfile
import time
from pathlib import Path

from PIL import Image

from compile_world import UNITS, bounds, box_faces, cross, dot, sub, unit


def material_name(name):
    if not re.fullmatch(r'[A-Za-z0-9_-]+(?:/[A-Za-z0-9_-]+)*', name):
        raise ValueError(f'Invalid material name {name!r}')
    return 'textures/' + (name if '/' in name else 'depot/' + name)


def texture_matrix(points, face):
    # Q3 brush primitives project onto the plane basis used by q3map2.
    n = unit(cross(sub(points[0], points[1]), sub(points[2], points[1])))
    n = tuple(0 if abs(v) < 1e-6 else v for v in n)
    ry = -math.atan2(n[2], math.hypot(n[0], n[1]))
    rz = math.atan2(n[1], n[0])
    xaxis = (-math.sin(rz), math.cos(rz), 0)
    yaxis = (-math.sin(ry)*math.cos(rz), -math.sin(ry)*math.sin(rz), -math.cos(ry))
    if face is None:
        return ((1/64, 0, 0), (0, 1/64, 0))
    vertices = (face[0], face[1], face[-1])
    xy = [(dot(v[:3], xaxis)*UNITS, dot(v[:3], yaxis)*UNITS) for v in vertices]
    x1, y1 = sub(xy[1], xy[0])
    x2, y2 = sub(xy[2], xy[0])
    determinant = x1*y2 - x2*y1
    if abs(determinant) < 1e-9:
        raise ValueError('Degenerate face cannot be texture mapped')
    rows = []
    for i in (3, 4):
        u1, u2 = vertices[1][i]-vertices[0][i], vertices[2][i]-vertices[0][i]
        a = (u1*y2-u2*y1)/determinant
        b = (x1*u2-x2*u1)/determinant
        rows.append((a, b, vertices[0][i] - a*xy[0][0] - b*xy[0][1]))
    return rows


def side(points, shader, detail=False, face=None):
    plane = ' '.join('( %.5f %.5f %.5f )' % tuple(v * UNITS for v in p[:3]) for p in points)
    matrix = ' '.join('( %.9g %.9g %.9g )' % row for row in texture_matrix(points, face))
    return f'{plane} ( {matrix} ) {shader.removeprefix("textures/")} {134217728 if detail else 0} 0 0'


def write_map(world, path):
    lines = ['{', '"classname" "worldspawn"']
    ambient = world.get('ambient')
    if ambient is not None:
        if not math.isfinite(ambient) or ambient < 0:
            raise ValueError('World ambient must be a non-negative finite number')
        # q3map2 treats small ambient values as 0-1 fractions and larger ones as 0-255.
        scale = 255.0 if ambient <= 1 else 1.0
        lines.append(f'"_ambient" "{ambient * scale:g}"')
        lines.append(f'"ambient" "{ambient * scale:g}"')
    minlight = world.get('minlight', ambient)
    if minlight is not None:
        if not math.isfinite(minlight) or minlight < 0:
            raise ValueError('World minlight must be a non-negative finite number')
        scale = 255.0 if minlight <= 1 else 1.0
        lines.append(f'"_minlight" "{minlight * scale:g}"')
    lo, hi = bounds(v[:3] for solid in world['solids'] for face in solid['faces'] for v in face)
    if extra := world.get('extraBounds'):
        # Imported detail meshes and light target entities must also be inside
        # the sealed region. An entity in the void makes VIS silently impossible.
        lo, hi = bounds([lo,hi,*extra])
    sky_min = [x - 1 for x in lo]
    sky_max = [x + 1 for x in hi]
    sky_max[2] += 16
    for axis in range(3):
        for high in (False, True):
            a, b = [x - 1 for x in sky_min], [x + 1 for x in sky_max]
            if high:
                a[axis] = sky_max[axis]
            else:
                b[axis] = sky_min[axis]
            lines.extend(['{', 'brushDef', '{'])
            lines.extend(side(face, 'textures/depot/_sky') for face in box_faces(a, b))
            lines.extend(['}', '}'])
    for solid in world['solids']:
        shader = 'textures/depot/_solidclip' if solid.get('collisionOnly') else material_name(solid['material'])
        points = [v[:3] for face in solid['faces'] for v in face]
        center = tuple(sum(axis) / len(axis) for axis in zip(*points))
        lo, hi = bounds(points)
        structural = max(hi[i]-lo[i] for i in range(3)) >= 8 and min(hi[i]-lo[i] for i in range(3)) >= .24
        detail = solid.get('detail', not structural)
        planes = set()
        lines.extend(['{', 'brushDef', '{'])
        for face in solid['faces']:
            a, b, c = (v[:3] for v in (face[0], face[1], face[-1]))
            n = unit(cross(sub(b, a), sub(c, a)))
            if dot(n, sub(a, center)) < 0:
                n = tuple(-x for x in n)
                b, c = c, b
            key = tuple(round(v, 4) for v in (*n, dot(n, a)))
            if key not in planes:
                planes.add(key)
                lines.append(side((a, c, b), shader, detail, face))
        lines.extend(['}', '}'])
    for clip in world.get('clip_boxes', []):
        kind = clip['kind']
        if kind not in ('playerclip', 'solidclip'):
            raise ValueError(f'Unsupported clip material {kind!r}')
        lines.extend(['{', 'brushDef', '{'])
        lines.extend(side(face, 'textures/depot/_' + kind, detail=True)
                     for face in box_faces(clip['min'], clip['max']))
        lines.extend(['}', '}'])
    for patch in world.get('patches', []):
        rows = patch['points']
        if len(rows) < 3 or len(rows) % 2 != 1 or not rows[0] or len(rows[0]) < 3 or len(rows[0]) % 2 != 1 or any(len(row) != len(rows[0]) for row in rows):
            raise ValueError('Patch dimensions must be rectangular odd numbers of at least 3')
        for row in rows:
            if any(len(p) != 5 or not all(math.isfinite(x) for x in p) for p in row):
                raise ValueError('Patch points must contain finite x, y, z, u, v values')
        # patchDef2 stores columns first. Transposing preserves the authored facing.
        lines.extend(['{', 'patchDef2', '{', material_name(patch['material']).removeprefix('textures/'),
                      f'( {len(rows[0])} {len(rows)} 0 0 0 )', '('])
        for column in zip(*rows):
            lines.append('( ' + ' '.join('( %.5f %.5f %.5f %.8g %.8g )' % (p[0]*UNITS, p[1]*UNITS, p[2]*UNITS, p[3], p[4]) for p in column) + ' )')
        lines.extend([')', '}', '}'])
    lines.extend(['}', '{', '"classname" "info_player_start"', '"origin" "%g %g %g"' % tuple(v*UNITS for v in world['start']), '}'])
    for item in world['lights']:
        if isinstance(item, dict):
            x, y, z = item['origin']
            radius = item.get('radius', 18)
            r, g, b = item.get('color', (1, 1, 1))
            intensity = item.get('intensity', radius * UNITS)
        else:
            if len(item) not in (7, 8):
                raise ValueError('Point lights need [x, y, z, radius, r, g, b] and optional intensity')
            x, y, z, radius, r, g, b = item[:7]
            intensity = item[7] if len(item) == 8 else radius * UNITS
        if not all(math.isfinite(v) for v in (x, y, z, radius, r, g, b, intensity)) or intensity <= 0:
            raise ValueError('Point lights require a finite origin, colour and positive intensity')
        lines.extend(['{', '"classname" "light"', f'"origin" "{x*UNITS:g} {y*UNITS:g} {z*UNITS:g}"',
                      f'"light" "{intensity:g}"', f'"_color" "{r:g} {g:g} {b:g}"', '}'])
    for index, spot in enumerate(world.get('spotlights', [])):
        origin, target = spot['origin'], spot['target']
        cone = spot['cone']
        distance = math.dist(origin, target) * UNITS
        if not math.isfinite(distance) or distance <= 0 or not 0 < cone < 180:
            raise ValueError(f'Spotlight {index} requires a distinct target and a cone between 0 and 180 degrees')
        # Q3Map2 adds sixteen map units before projecting the radius down the cone.
        radius = max(1, distance * math.tan(math.radians(cone / 2)) - 16)
        aim = f'depot_spot_{index}'
        position = ' '.join(f'{v*UNITS:g}' for v in origin)
        destination = ' '.join(f'{v*UNITS:g}' for v in target)
        color = ' '.join(f'{v:g}' for v in spot['color'])
        lines.extend(['{', '"classname" "light"', f'"origin" "{position}"', f'"target" "{aim}"',
                      f'"light" "{spot["strength"]:g}"', f'"radius" "{radius:g}"', f'"_color" "{color}"', '}',
                      '{', '"classname" "target_position"', f'"targetname" "{aim}"', f'"origin" "{destination}"', '}'])
    if model := world.get('modelEntity'):
        if not re.fullmatch(r'models/[A-Za-z0-9_-]+\.ase',model):
            raise ValueError(f'Invalid compiled detail mesh: {model}')
        # q3map2 bakes this into model zero, with independent UV1 lightmaps.
        lines.extend(['{','"classname" "misc_model"',f'"model" "{model}"','"origin" "0 0 0"',
                      '"spawnflags" "4"','"_castShadows" "1"','"_receiveShadows" "1"','}'])
    for item in world.get('vertexModelEntities', ()):
        model=item['model'];origin=item['origin'];angle=item['angle']
        if not re.fullmatch(r'models/[A-Za-z0-9_-]+\.obj',model) or len(origin)!=3 or not all(math.isfinite(x)for x in (*origin,angle)):
            raise ValueError(f'Invalid compiled static model instance: {item}')
        # Q3 misc_model: actual visible triangle soup, vertex-lit, with cast
        # and receive shadows. Flag 64 preserves authored loader normals.
        # Per-instance placement retains local PVS surfaces; explicit world
        # brushes remain the only collision geometry.
        position=' '.join(f'{v*UNITS:.9g}'for v in origin)
        lines.extend(['{','"classname" "misc_model"',f'"model" "{model}"',f'"origin" "{position}"',
                      f'"angle" "{angle:.9g}"','"spawnflags" "64"','"_castShadows" "1"','"_receiveShadows" "1"','}'])
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text('\n'.join(lines) + '\n')


def stage_game(world, textures, game):
    scripts = game/'scripts'
    scripts.mkdir(parents=True, exist_ok=True)
    names = {s['material'] for s in world['solids']} | {p['material'] for p in world.get('patches', [])}
    names.update(world.get('modelNames', ()))
    vertex_names = set(world.get('vertexModelNames', ()))
    names.update(vertex_names)
    shaders = {'depot': []}
    surface_lights = world.get('surface_lights', {})
    for name in sorted(names):
        shader = material_name(name)
        png = textures/(name + '.png')
        jpg = textures/(name + '.jpg')
        extension = '.tga' if png.is_file() or not jpg.is_file() else '.jpg'
        destination = game/(shader + extension)
        destination.parent.mkdir(parents=True, exist_ok=True)
        if png.is_file():
            with Image.open(png) as image:
                image.convert('RGBA' if 'A' in image.getbands() or 'transparency' in image.info else 'RGB').save(destination)
        elif jpg.is_file():
            shutil.copyfile(jpg, destination)
        else:
            Image.new('RGB', (16, 16), world.get('colors', {}).get(name, '#606060')).save(destination)
        emit_png = textures/(name + '-emit.png')
        emit_jpg = textures/(name + '-emit.jpg')
        glow = ''
        radiance = ''
        if emit_png.is_file() or emit_jpg.is_file():
            emit_extension = '.tga' if emit_png.is_file() else '.jpg'
            emit_destination = game/(shader + '-emit' + emit_extension)
            if emit_png.is_file():
                with Image.open(emit_png) as image:
                    image.convert('RGBA' if 'A' in image.getbands() or 'transparency' in image.info else 'RGB').save(emit_destination)
            else:
                shutil.copyfile(emit_jpg, emit_destination)
            glow = f'  {{\n    map {shader}-emit{emit_extension}\n    blendFunc add\n  }}\n'
            if name in surface_lights:
                radiance = (f'  q3map_lightimage {shader}-emit{emit_extension}\n'
                            f'  q3map_surfacelight {surface_lights[name]:g}\n')
        elif name in surface_lights:
            raise ValueError(f'Surface light {name!r} requires an emission texture')
        shader_set = shader.split('/')[1]
        if name in vertex_names:
            if not (png.is_file() or jpg.is_file()):
                raise ValueError(f'Vertex-lit model requires actual albedo: {name}')
            shaders.setdefault(shader_set, []).append(
                f'{shader}\n{{\n  qer_editorimage {shader}{extension}\n'
                '  surfaceparm nonsolid\n  surfaceparm nolightmap\n'
                '  q3map_noClip\n  q3map_noTJunc\n  q3map_vertexShadows\n'
                f'{radiance}  {{\n    map {shader}{extension}\n    rgbGen vertex\n  }}\n{glow}}}\n')
            continue
        shaders.setdefault(shader_set, []).append(f'{shader}\n{{\n  qer_editorimage {shader}{extension}\n{radiance}  {{\n    map $lightmap\n  }}\n  {{\n    map {shader}{extension}\n    blendFunc filter\n  }}\n{glow}}}\n')
    sun = world.get('sun')
    sunlight = ''
    if sun:
        x, y, z, strength, r, g, b = sun
        azimuth = math.degrees(math.atan2(y, x))
        elevation = math.degrees(math.atan2(z, math.hypot(x, y)))
        sunlight = f'  q3map_sun {r:g} {g:g} {b:g} {strength:g} {azimuth:g} {elevation:g}\n'
    sky = game/'textures/depot/_sky.tga'
    sky.parent.mkdir(parents=True, exist_ok=True)
    Image.new('RGB', (16, 16), '#808080').save(sky)
    shaders['depot'].append('textures/depot/_sky\n{\n  qer_editorimage textures/depot/_sky.tga\n  surfaceparm sky\n  surfaceparm noimpact\n  surfaceparm nolightmap\n' + sunlight + '  skyparms - 512 -\n}\n')
    if world.get('clip_boxes') or any(s.get('collisionOnly')for s in world['solids']):
        for kind, color in [('playerclip', (194, 66, 197)), ('solidclip', (218, 112, 33))]:
            shader = 'textures/depot/_' + kind
            Image.new('RGB', (16, 16), color).save(game/(shader + '.tga'))
            # playerclip already implies C_TRANSLUCENT. Keep solid proxies
            # blocking traces but let q3map2 light the actual mesh inside.
            mask = '  surfaceparm playerclip\n' if kind == 'playerclip' else '  surfaceparm trans\n'
            shaders['depot'].append(f'{shader}\n{{\n  qer_editorimage {shader}.tga\n  qer_trans 0.4\n'
                           f'  surfaceparm nodraw\n  surfaceparm nolightmap\n{mask}}}\n')
    (scripts/'shaderlist.txt').write_text(''.join(name + '\n' for name in sorted(shaders)))
    for name, entries in shaders.items():
        (scripts/(name + '.shader')).write_text('\n'.join(entries))


def compile_world(world, q3map2, textures, folder, lightmap_density=1.0, bounce=8):
    game = folder/'baseq3'
    path = game/'maps'/'world.map'
    write_map(world, path)
    stage_game(world, textures, game)
    common = [str(q3map2.resolve()), '-game', 'quake3', '-fs_basepath', str(folder.resolve())]
    if not isinstance(bounce, int) or bounce < 0:
        raise ValueError('Radiosity bounce count must be a non-negative integer')
    light = ['-samplesize', str(8 / lightmap_density), '-bounce', str(bounce)]
    # Original Q3 single-environment sky mode. NetRadiant's indexed multi-sky
    # path is useful for maps with multiple different sky shaders; one authored
    # orbital sky uses the standard single sky trace semantics instead.
    if 'singleSky' in world:
        if type(world['singleSky'])is not bool:raise ValueError('singleSky must be a boolean')
        if world['singleSky']:light.append('-onesky')
    # Opt in per authored world; Quake3 defaults skip curved patch shadow
    # casters, so an exposed masonry shaft must request real occlusion.
    patch_shadows = world.get('patchShadows', False)
    if type(patch_shadows) is not bool:
        raise ValueError('patchShadows must be an explicit boolean')
    if patch_shadows:
        light.append('-patchshadows')
    brightness = world.get('brightness')
    if brightness is not None:
        if not math.isfinite(brightness) or brightness <= 0:
            raise ValueError('World brightness must be a positive finite number')
        light.extend(['-brightness', f'{brightness:g}'])
    for mode, options in [('bsp', ['-meta'] if world.get('modelEntity') else []), ('vis', []), ('light', light)]:
        start = time.monotonic()
        subprocess.run([*common, '-' + mode, *options, str(path)], check=True)
        print(f'q3map2 {mode} {time.monotonic()-start:.2f}s', flush=True)
    data = path.with_suffix('.bsp').read_bytes()
    if data[:8] != b'IBSP' + struct.pack('<i', 46):
        raise ValueError('q3map2 did not produce a Quake III version 46 BSP')
    for lump in (14, 16):
        if struct.unpack_from('<ii', data, 8 + lump*8)[1] <= 0:
            raise ValueError('Compiled world requires embedded RGB lightmaps and visibility')
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    parser.add_argument('output', type=Path)
    parser.add_argument('--textures', type=Path, required=True)
    parser.add_argument('--q3map2', type=Path, required=True)
    parser.add_argument('--lightmap-density', type=float, default=1.0)
    parser.add_argument('--export-dir', type=Path, help='also retain editable map, shaders and textures in a Quake III baseq3 directory')
    args = parser.parse_args()
    if not math.isfinite(args.lightmap_density) or args.lightmap_density <= 0:
        parser.error('--lightmap-density must be a positive finite number')
    if args.export_dir and args.export_dir.exists():
        parser.error('--export-dir must not already exist')
    world = json.loads(args.source.read_text())
    with tempfile.TemporaryDirectory() as work:
        folder = Path(work)
        data = compile_world(world, args.q3map2, args.textures, folder, args.lightmap_density)
        if args.export_dir:
            shutil.copytree(folder/'baseq3', args.export_dir)
    with tempfile.TemporaryDirectory(dir=args.output.parent) as stage:
        result = Path(stage)/'world.bsp'
        result.write_bytes(data)
        result.replace(args.output)


if __name__ == '__main__':
    main()
