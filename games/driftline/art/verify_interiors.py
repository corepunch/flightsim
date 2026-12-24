#!/usr/bin/env python3
"""Render Driftline interior floorplans and textured views of brushes plus props.

Reads the actual compiled world, original material charts and gameplay
sidecar. This software diagnostic uses baked linear lightmaps/vertex colors
and actual geometry; it is not a native SceneKit gameplay screenshot.
"""
from __future__ import annotations

import json
import math
import sys
import struct
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

GAME = Path(__file__).resolve().parent.parent
MAPS = GAME / "maps"
TEXTURES = GAME.parents[1] / "resources/industrial-surfaces"
PROPS = GAME / "models" / "props"
OUT = Path("/opt/cursor/artifacts")

# A private preview resolves the same exact materials and baked world as the game.
sys.path.insert(0,str(GAME.parents[1]/'tools/art'))
import industrial_profile as _profile
if _profile.profile()=='andromeda-wip':
    TEXTURES=_profile.prepare();MAPS=_profile.world_dir('driftline')
    OUT=_profile.private_root()/'previews'
ROLE_FILE=json.loads((TEXTURES/'materials.json').read_text())
ROLE_FILE.update({name:ROLE_FILE[role] for name,role in ROLE_FILE['hangar'].items()})
_TEX={}
_PROP_MATERIALS=None

def prop_materials():
    global _PROP_MATERIALS
    if _PROP_MATERIALS is None:
        entries={}
        for path in sorted(PROPS.glob("*.mtl")):
            name=None;tint=(1.,1.,1.)
            for line in path.read_text().splitlines():
                p=line.split()
                if not p:continue
                if p[0]=="newmtl":name=p[1];tint=(1.,1.,1.)
                elif p[0]=="Kd":tint=tuple(map(float,p[1:4]))
                elif p[0]=="map_Kd":
                    rel=Path(p[1])
                    if rel.parts[:-1]==("..","..","textures"):file=GAME/"textures"/rel.name
                    elif rel.parts[:-1]==("..","..","..","..","resources","industrial-surfaces"):file=TEXTURES/rel.name
                    else:raise ValueError(f"{path}: unknown source prop texture {rel}")
                    entries[name.lower()]=(name,file,tint)
        _PROP_MATERIALS=entries
    return _PROP_MATERIALS

def prop_entry(role):
    return prop_materials().get(role.removeprefix("drift-props/").lower())

def file_rgb(path):
    with Image.open(path)as im:return np.asarray(im.convert("RGB"),dtype=np.float32)

def emitter(role,tex):
    entry=prop_entry(role)
    if entry:
        name=entry[0]
        if name.startswith("PropScreen"):return tex,.72
        role={"Light":"lights/strip-cyan","LightAmber":"lights/strip-amber",
              "LightMagenta":"lights/strip-magenta","PropScanStatus":"lights/strip-amber"}.get(name,"")
    file=ROLE_FILE.get(role+"-emit")
    return (file_rgb(TEXTURES/file),2.1 if role.startswith("lights/strip-")else 1.4)if file else None

def sampling(role):
    entry=prop_entry(role)
    if entry:
        m=entry[0]
        both=m.startswith(("PropHero","PropScreen","Light"))or m in {
            "PropLabel","PropDetail","PropPanel","PropGalley","PropMess","PropClinic","PropScanStatus","PropVent","PropHazard"}
        return both,both or m.startswith("PropShell")
    sampler=ROLE_FILE.get("samplers",{}).get(role,["repeat","repeat"])
    return sampler[0]=="clamp",sampler[1]=="clamp"

def srgb_linear(x):
    x=np.clip(x/255.,0,1)
    return np.where(x<=.04045,x/12.92,((x+.055)/1.055)**2.4)

def srgb_encode(x):
    x=np.clip(x,0,1)
    return np.where(x<=.0031308,12.92*x,1.055*x**(1/2.4)-.055)*255

def map_to_scene(p):
    x, y, z = p[:3]
    return np.array([x, z, -y], dtype=np.float32)


def load_tex(role):
    if role in _TEX:
        return _TEX[role]
    prop=prop_entry(role)
    if prop:
        _,path,tint=prop
        if not path.is_file():raise FileNotFoundError(path)
        # Exact authored material, no anonymous grey fallback for props.
        tex=srgb_encode(srgb_linear(file_rgb(path))*np.asarray(tint,np.float32))
    else:
        name = ROLE_FILE.get(role)
        path = TEXTURES / name if name else None
        if path and path.is_file():tex=file_rgb(path)
        elif role.startswith("drift-props/"):raise ValueError(f"Unknown original prop material {role}")
        else:tex=np.full((8,8,3),90,dtype=np.float32)
    _TEX[role] = tex
    return tex


def faces_of(world):
    faces = []
    for solid in world["solids"]:
        tex = load_tex(solid["material"])
        for face in solid["faces"]:
            pts = [map_to_scene(v) for v in face]
            uvs = [np.array(v[3:5], dtype=np.float32) if len(v) >= 5 else np.array([0, 0], np.float32) for v in face]
            faces.append((pts, uvs, tex, solid["material"]))
    return faces


Q3_VERTEX = struct.Struct("<10f4B")
Q3_FACE = struct.Struct("<12i12f2i")
Q3_SHADER = struct.Struct("<64s2i")


def q3_scene(p):
    return np.array([p[0], p[2], -p[1]], dtype=np.float32)


def load_bsp_faces(name):
    path = MAPS / f"{name}.bsp"
    data = path.read_bytes()
    if data[:4] != b"IBSP" or struct.unpack_from("<i", data, 4)[0] != 46:
        raise ValueError(f"{name} is not an IBSP v46 world")
    lumps = [struct.unpack_from("<ii", data, 8 + i * 8) for i in range(17)]

    def lump(index):
        off, length = lumps[index]
        return data[off:off + length]

    shaders = []
    shader_blob = lump(1)
    for i in range(0, len(shader_blob), Q3_SHADER.size):
        raw, flags, _contents = Q3_SHADER.unpack_from(shader_blob, i)
        shaders.append((raw.split(b"\0", 1)[0].decode("ascii", "ignore"), flags))
    verts = []
    vert_blob = lump(10)
    for i in range(0, len(vert_blob), Q3_VERTEX.size):
        verts.append(Q3_VERTEX.unpack_from(vert_blob, i))
    indices = list(struct.unpack_from("<" + "i" * (len(lump(11)) // 4), lump(11)))
    light_blob = lump(14)
    light_count = len(light_blob) // (128 * 128 * 3)
    lightmaps = [
        np.frombuffer(light_blob, dtype=np.uint8, count=128 * 128 * 3, offset=i * 128 * 128 * 3).reshape(128, 128, 3).astype(np.float32)
        for i in range(light_count)
    ]
    faces = []
    face_blob = lump(13)
    model = lump(7)
    first, count = struct.unpack_from("<2i", model, 24)
    for i in range(first, first + count):
        rec = Q3_FACE.unpack_from(face_blob, i * Q3_FACE.size)
        shader, _effect, kind, first_vertex, vertex_count, first_index, index_count, lightmap = rec[:8]
        if kind not in (1, 3) or index_count < 3:
            continue
        name_s, flags = shaders[shader]
        if flags & (4 | 128) or "_sky" in name_s or "clip" in name_s or name_s.startswith("textures/depot/"):
            continue
        role = name_s[9:] if name_s.startswith("textures/") else name_s
        tex = load_tex(role)
        emit = emitter(role,tex)
        lm = lightmaps[lightmap] if 0 <= lightmap < light_count else None
        for t in range(0, index_count, 3):
            corners = []
            uvs = []
            luvs = []
            for k in range(3):
                v = verts[first_vertex + indices[first_index + t + k]]
                corners.append(q3_scene(v[0:3]) / 32.0)
                # Q3 misc_model stores already top-origin texture coordinates,
                # matching the native ObjLoader. The diagnostic rasterizer's
                # independent OBJ path consumes original bottom-origin UVs.
                uvs.append(np.array((v[3],1-v[4]) if role.startswith("drift-props/") else v[3:5],dtype=np.float32))
                # Real Q3 static vertex-lit mesh has no UV1 lightmap. Carry
                # all three baked linear components for perspective interpolation.
                luvs.append(np.array(v[5:7] if lm is not None else v[10:13],dtype=np.float32))
            faces.append((corners, uvs, luvs, tex, emit, lm, role))
    return faces, lightmaps


def lightmap_atlas(lightmaps, path):
    if not lightmaps:
        return
    atlas = np.concatenate(lightmaps, axis=1)
    Image.fromarray(np.clip(atlas, 0, 255).astype(np.uint8)).save(path)


def character_faces(pos, yaw=3.1416):
    c, s = math.cos(yaw), math.sin(yaw)
    rot = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], np.float32)
    origin = np.array(pos, np.float32)
    parts = [
        ((0, 0.95, 0), (0.42, 0.7, 0.28), (46, 78, 118)),
        ((0, 1.52, 0), (0.28, 0.28, 0.28), (214, 176, 142)),
        ((-0.28, 0.95, 0), (0.16, 0.62, 0.16), (38, 64, 98)),
        ((0.28, 0.95, 0), (0.16, 0.62, 0.16), (38, 64, 98)),
        ((-0.12, 0.38, 0), (0.16, 0.72, 0.16), (32, 40, 52)),
        ((0.12, 0.38, 0), (0.16, 0.72, 0.16), (32, 40, 52)),
        ((0, 1.18, 0.16), (0.22, 0.18, 0.08), (220, 170, 60)),
    ]
    faces = []
    for (cx, cy, cz), (sx, sy, sz), color in parts:
        tex = np.full((4, 4, 3), color, dtype=np.float32)
        x0, x1 = cx - sx / 2, cx + sx / 2
        y0, y1 = cy - sy / 2, cy + sy / 2
        z0, z1 = cz - sz / 2, cz + sz / 2
        quads = [
            [(x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1)],
            [(x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0)],
            [(x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0)],
            [(x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1)],
            [(x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0)],
            [(x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1)],
        ]
        for quad in quads:
            pts = [rot @ np.array(p, np.float32) + origin for p in quad]
            uvs = [np.array([0, 0], np.float32), np.array([1, 0], np.float32), np.array([1, 1], np.float32), np.array([0, 1], np.float32)]
            faces.append((pts, uvs, tex, "pilot"))
    return faces


def walk_camera(player, yaw, pitch, interior):
    focus = np.array(player, np.float32) + np.array([0, 1.45, 0], np.float32)
    forward = np.array([math.sin(yaw), 0, math.cos(yaw)], np.float32)
    right = np.array([forward[2], 0, -forward[0]], np.float32)
    reach = 2.8 if interior == "ship" else 5.0 if interior == "drift" else 3.6
    shoulder = 0.38 if interior == "ship" else 0.62
    boom = 0.58 + pitch * 1.15
    desired = focus - forward * reach + right * shoulder + np.array([0, boom, 0], np.float32)
    look = focus + forward * 1.15 - right * 0.16
    return focus, desired, look


def load_obj(path: Path):
    verts, uvs, faces, material = [], [], [], "Trim"
    for line in path.read_text().splitlines():
        if line.startswith("v "):
            verts.append(np.array([float(x) for x in line.split()[1:4]], np.float32))
        elif line.startswith("vt "):
            uvs.append(np.array([float(x) for x in line.split()[1:3]], np.float32))
        elif line.startswith("usemtl "):
            material = line.split()[1]
        elif line.startswith("f "):
            corners = []
            for token in line.split()[1:]:
                bits = token.split("/")
                vi = int(bits[0]) - 1
                ti = int(bits[1]) - 1 if len(bits) > 1 and bits[1] else vi
                corners.append((verts[vi], uvs[ti] if ti < len(uvs) else np.array([0, 0], np.float32)))
            if len(corners) >= 3:
                faces.append((
                    [c[0] for c in corners],
                    [c[1] for c in corners],
                    load_tex(material),
                    material,
                ))
    return faces


def place_prop(faces, pos, yaw):
    c, s = math.cos(yaw), math.sin(yaw)
    rot = np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]], np.float32)
    origin = np.array(pos, np.float32)
    placed = []
    for pts, uvs, tex, material in faces:
        placed.append(([rot @ p + origin for p in pts], uvs, tex, material))
    return placed


def cargo_slots(tonnage, capacity, slots):
    if tonnage <= 0 or slots <= 0:
        return 0
    cap = max(1, capacity)
    return min(slots, max(1, (tonnage * slots + cap - 1) // cap))


def prop_faces(spec, cargo_fill=1.0, capacity=4):
    faces = []
    cache = {}
    cargo_props = [prop for prop in spec.get("props", []) if prop.get("cargo")]
    visible = cargo_slots(int(round(cargo_fill * capacity)), capacity, len(cargo_props))
    shown = 0
    for prop in spec.get("props", []):
        if prop.get("baked") and not prop.get("cargo"):continue
        if prop.get("cargo"):
            if shown >= visible:
                shown += 1
                continue
            shown += 1
        name = prop["mesh"]
        if name=="WallInk":
            # The geometry-only CPU diagnostic has no PVS-node ink projector.
            # Do not represent real wall paint as a fake OBJ sign. Review
            # lettering with the production renderer, not this offline preview.
            continue
        if name not in cache:
            cache[name] = load_obj(PROPS / f"{name}.obj")
        placed = place_prop(cache[name], prop["pos"], prop.get("yaw", 0))
        faces.extend(placed)
    return faces


def camera_basis(eye, target):
    forward = target - eye
    forward = forward / np.linalg.norm(forward)
    up = np.array([0, 1, 0], np.float32)
    right = np.cross(forward, up)
    if np.linalg.norm(right) < 1e-4:
        right = np.array([1, 0, 0], np.float32)
    right = right / np.linalg.norm(right)
    up = np.cross(right, forward)
    return right, up, forward


def clip_near(pts, uvs, eye, forward, near=0.18):
    depths = [float(np.dot(p - eye, forward)) for p in pts]
    out_p, out_uv = [], []
    count = len(pts)
    for i in range(count):
        j = (i + 1) % count
        di, dj = depths[i], depths[j]
        if di >= near:
            out_p.append(pts[i])
            out_uv.append(uvs[i])
        if (di >= near) != (dj >= near):
            t = (near - di) / (dj - di)
            out_p.append(pts[i] + (pts[j] - pts[i]) * t)
            out_uv.append(uvs[i] + (uvs[j] - uvs[i]) * t)
    return out_p, out_uv


def raster_triangle(img, depth, proj, tex, shade, light=None, emit=None, role=""):
    xs = [p[0] for p in proj]
    ys = [p[1] for p in proj]
    size_y, size_x = img.shape[:2]
    minx, maxx = max(0, int(min(xs))), min(size_x - 1, int(max(xs)))
    miny, maxy = max(0, int(min(ys))), min(size_y - 1, int(max(ys)))
    if minx >= maxx or miny >= maxy:
        return
    a, b, c = [np.array(p[:2]) for p in proj]
    denom = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
    if abs(denom) < 1e-5:
        return
    xs = np.arange(minx, maxx + 1)
    ys = np.arange(miny, maxy + 1)
    grid_x, grid_y = np.meshgrid(xs, ys)
    w1 = ((b[1] - c[1]) * (grid_x - c[0]) + (c[0] - b[0]) * (grid_y - c[1])) / denom
    w2 = ((c[1] - a[1]) * (grid_x - c[0]) + (a[0] - c[0]) * (grid_y - c[1])) / denom
    w3 = 1 - w1 - w2
    mask = (w1 >= 0) & (w2 >= 0) & (w3 >= 0)
    if not mask.any():
        return
    z = w1 * proj[0][2] + w2 * proj[1][2] + w3 * proj[2][2]
    inv = w1 / proj[0][2] + w2 / proj[1][2] + w3 / proj[2][2]
    u = (w1 * proj[0][3] / proj[0][2] + w2 * proj[1][3] / proj[1][2] + w3 * proj[2][3] / proj[2][2]) / inv
    v = (w1 * proj[0][4] / proj[0][2] + w2 * proj[1][4] / proj[1][2] + w3 * proj[2][4] / proj[2][2]) / inv
    sub = depth[miny:maxy + 1, minx:maxx + 1]
    closer = mask & (z < sub)
    if not closer.any():
        return
    clamp_u,clamp_v=sampling(role)
    ui=np.clip(u,0,1) if clamp_u else np.mod(u,1.0)
    vi=np.clip(v,0,1) if clamp_v else np.mod(v,1.0)
    th, tw = tex.shape[:2]
    tx = np.clip((ui * (tw - 1)).astype(np.int32), 0, tw - 1)
    ty = np.clip(((1 - vi) * (th - 1)).astype(np.int32), 0, th - 1)
    irradiance=None
    if light is not None and len(proj[0])>=7:
        lu=(w1*proj[0][5]/proj[0][2]+w2*proj[1][5]/proj[1][2]+w3*proj[2][5]/proj[2][2])/inv
        lv=(w1*proj[0][6]/proj[0][2]+w2*proj[1][6]/proj[1][2]+w3*proj[2][6]/proj[2][2])/inv
        lx=np.clip((lu*127).astype(np.int32),0,127);ly=np.clip((lv*127).astype(np.int32),0,127)
        irradiance=light[ly,lx]/255.
    elif len(proj[0])>=8:
        irradiance=np.stack([(w1*proj[0][k]/proj[0][2]+w2*proj[1][k]/proj[1][2]+w3*proj[2][k]/proj[2][2])/inv/255.
                             for k in (5,6,7)],axis=-1)
    if irradiance is not None:
        # Same logical construction as the native Q3 renderer: linear
        # irradiance * linear albedo; add independently emitted radiance.
        shaded=srgb_linear(tex[ty,tx])*irradiance
        if emit is not None:
            image,strength=emit;eh,ew=image.shape[:2]
            ex=np.clip((ui*(ew-1)).astype(np.int32),0,ew-1);ey=np.clip(((1-vi)*(eh-1)).astype(np.int32),0,eh-1)
            shaded+=srgb_linear(image[ey,ex])*strength
        sampled=srgb_encode(shaded)
    else:
        sampled=tex[ty,tx]*shade
    region = img[miny:maxy + 1, minx:maxx + 1]
    region[closer] = sampled[closer]
    sub[closer] = z[closer]


def clip_near_attrs(pts, extras, eye, forward, near=0.18):
    depths = [float(np.dot(p - eye, forward)) for p in pts]
    out_p, out_e = [], []
    count = len(pts)
    for i in range(count):
        j = (i + 1) % count
        di, dj = depths[i], depths[j]
        if di >= near:
            out_p.append(pts[i])
            out_e.append(extras[i])
        if (di >= near) != (dj >= near):
            t = (near - di) / (dj - di)
            out_p.append(pts[i] + (pts[j] - pts[i]) * t)
            mixed = tuple(extras[i][k] + (extras[j][k] - extras[i][k]) * t for k in range(len(extras[i])))
            out_e.append(mixed)
    return out_p, out_e


def project_poly(pts, extras, eye, right, up, forward, size, fov):
    pts, extras = clip_near_attrs(pts, extras, eye, forward)
    if len(pts) < 3:
        return None
    f = 1 / math.tan(math.radians(fov) / 2)
    aspect = size[0] / size[1]
    proj = []
    for p, extra in zip(pts, extras):
        rel = p - eye
        x, y, z = float(np.dot(rel, right)), float(np.dot(rel, up)), float(np.dot(rel, forward))
        sx = (x * f / aspect / z * 0.5 + 0.5) * size[0]
        sy = (0.5 - y * f / z * 0.5) * size[1]
        proj.append((sx, sy, z, *extra))
    return proj


def render_view(faces, eye, target, size=(960, 540), fov=68, bsp_faces=None):
    img = np.zeros((size[1], size[0], 3), np.float32)
    img[:] = (10, 12, 16)
    depth = np.full((size[1], size[0]), 1e9, np.float32)
    right, up, forward = camera_basis(eye, target)
    light = np.array([0.25, 0.9, 0.3], np.float32)
    light = light / np.linalg.norm(light)

    if bsp_faces:
        for pts, uvs, luvs, tex, emit, lm, role in bsp_faces:
            extras=[(float(uv[0]),float(uv[1]),*map(float,luv))for uv,luv in zip(uvs,luvs)]
            proj = project_poly(pts, extras, eye, right, up, forward, size, fov)
            if not proj:
                continue
            for i in range(1, len(proj) - 1):
                raster_triangle(img, depth, [proj[0], proj[i], proj[i + 1]], tex, 1.0, lm, emit, role)

    for pts, uvs, tex, role in faces:
        pts, uvs = clip_near(pts, uvs, eye, forward)
        if len(pts) < 3:
            continue
        normal = np.cross(pts[1] - pts[0], pts[2] - pts[0])
        nlen = np.linalg.norm(normal)
        if nlen < 1e-6:
            continue
        normal = normal / nlen
        if np.dot(normal, eye - np.mean(pts, axis=0)) < 0:
            normal = -normal
        extras = [(float(uv[0]), float(uv[1])) for uv in uvs]
        proj = project_poly(pts, extras, eye, right, up, forward, size, fov)
        if not proj:
            continue
        shade = 0.42 + 0.38 * max(0.0, float(np.dot(normal, light)))
        if bsp_faces:
            shade = 0.55 + 0.45 * max(0.0, float(np.dot(normal, light)))
        for i in range(1, len(proj) - 1):
            raster_triangle(img, depth, [proj[0], proj[i], proj[i + 1]], tex, shade, role=role)
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))


def floorplan(name, world, spec, size=(900, 900)):
    faces = faces_of(world)
    pts = [p for face, _, _, _ in faces for p in face]
    xs = [p[0] for p in pts]
    zs = [p[2] for p in pts]
    pad = 4
    minx, maxx = min(xs) - pad, max(xs) + pad
    minz, maxz = min(zs) - pad, max(zs) + pad
    img = Image.new("RGB", size, (16, 18, 22))
    draw = ImageDraw.Draw(img)

    def xy(p):
        x = (p[0] - minx) / (maxx - minx) * (size[0] - 40) + 20
        y = (maxz - p[2]) / (maxz - minz) * (size[1] - 40) + 20
        return x, y

    for face, _, _, material in faces:
        poly = [xy(p) for p in face]
        floor = "floor" in material or material.startswith("andromeda-floor") or material.endswith("foundry") or material.endswith("grate")
        draw.polygon(poly, fill=(42, 48, 54) if floor else None, outline=(120, 130, 140))
    for clip in world.get("clip_boxes", []):
        lo = map_to_scene(clip["min"])
        hi = map_to_scene(clip["max"])
        corners = [xy((x, 0, z)) for x in (lo[0], hi[0]) for z in (lo[2], hi[2])]
        xs = [p[0] for p in corners]
        ys = [p[1] for p in corners]
        draw.rectangle([min(xs), min(ys), max(xs), max(ys)], outline=(220, 70, 90))
    spawn = spec["spawn"]
    sx, sy = xy((spawn[0], spawn[1], spawn[2]))
    draw.ellipse((sx - 6, sy - 6, sx + 6, sy + 6), fill=(80, 220, 120))
    for terminal in spec.get("terminals", []):
        tx, ty = xy((terminal["pos"][0], 0, terminal["pos"][2]))
        draw.rectangle((tx - 5, ty - 5, tx + 5, ty + 5), fill=(240, 180, 60))
    for prop in spec.get("props", []):
        px, py = xy((prop["pos"][0], 0, prop["pos"][2]))
        draw.ellipse((px - 3, py - 3, px + 3, py + 3), fill=(90, 170, 230))
    try:
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 16)
    except Exception:
        font = ImageFont.load_default()
    draw.text((16, 12), f"{name} floorplan  green spawn  amber terminal  blue prop  red clip", fill=(230, 230, 230), font=font)
    return img


def sector_overview():
    sector = json.loads((GAME / "data/sector.json").read_text())
    stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
    img = Image.new("RGB", (1100, 780), (8, 10, 16))
    draw = ImageDraw.Draw(img)
    pts = [tuple(s["pos"]) for s in stations]
    for row in sector["traffic"]:
        pts.extend(tuple(p) for p in row["path"])
    for row in sector["corridors"]:
        pts.append(tuple(row["entry"]))
        pts.append(tuple(row["gate"]))
    xs = [p[0] for p in pts]
    zs = [p[2] for p in pts]
    pad = 180
    minx, maxx = min(xs) - pad, max(xs) + pad
    minz, maxz = min(zs) - pad, max(zs) + pad

    def xy(p):
        x = (p[0] - minx) / (maxx - minx) * 1020 + 40
        y = (maxz - p[2]) / (maxz - minz) * 680 + 50
        return x, y

    colors = [(80, 200, 230), (230, 180, 70), (120, 210, 120), (220, 120, 180), (180, 160, 255), (240, 120, 90)]
    for i, row in enumerate(sector["traffic"]):
        line = [xy(p) for p in row["path"]]
        if len(line) >= 2:
            draw.line(line + [line[0]], fill=colors[i % len(colors)], width=2)
        sx, sy = xy(row["path"][0])
        draw.ellipse((sx - 4, sy - 4, sx + 4, sy + 4), fill=colors[i % len(colors)])
        draw.text((sx + 6, sy - 8), row.get("callsign", row["id"]), fill=(220, 220, 220))
    for row in sector["corridors"]:
        a, b = xy(row["entry"]), xy(row["gate"])
        draw.line((a, b), fill=(90, 240, 255), width=4)
        draw.ellipse((a[0] - 5, a[1] - 5, a[0] + 5, a[1] + 5), outline=(90, 240, 255))
        draw.ellipse((b[0] - 5, b[1] - 5, b[0] + 5, b[1] + 5), fill=(90, 240, 255))
    for station in stations:
        x, y = xy(station["pos"])
        draw.ellipse((x - 9, y - 9, x + 9, y + 9), fill=(240, 210, 90))
        draw.text((x + 12, y - 8), station["id"], fill=(250, 230, 160))
    try:
        font = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", 18)
    except Exception:
        font = ImageFont.load_default()
    draw.text((24, 16), "Driftline sector  gold stations  cyan docking corridors  coloured traffic lanes", fill=(230, 230, 230), font=font)
    return img


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    sector_overview().save(OUT / "driftline_sector_traffic_nav.png")
    print("wrote sector_traffic_nav")
    views = {
        "drift": [
            ("drift_hangar", np.array([8, 2.7, 32], np.float32), np.array([-12, 1.8, 46], np.float32)),
            ("drift_hangar_signs", np.array([-22, 2.8, -30], np.float32), np.array([-22, 4.2, -36.4], np.float32)),
            ("drift_concourse", np.array([0, 2.3, 70], np.float32), np.array([0, 1.5, 78], np.float32)),
            ("drift_concourse_signs", np.array([0, 2.4, 70], np.float32), np.array([0, 3.4, 77.2], np.float32)),
            ("drift_contracts", np.array([8.4, 2.2, 70.2], np.float32), np.array([12.2, 1.6, 72.4], np.float32)),
            ("drift_contracts_sign", np.array([10.2, 2.3, 70.0], np.float32), np.array([14.6, 3.2, 72.4], np.float32)),
            ("drift_cargo", np.array([-10, 2.6, 62], np.float32), np.array([-18, 2.2, 70], np.float32)),
            ("drift_lounge", np.array([23.5, 2.5, 63.5], np.float32), np.array([23.6, 1.7, 68.2], np.float32)),
            ("drift_airlock_scan", np.array([0, 1.7, 54.8], np.float32), np.array([0, 1.6, 51.2], np.float32)),
            ("drift_lounge_bar", np.array([30.4, 2.3, 68.6], np.float32), np.array([28.2, 1.5, 71.2], np.float32)),
            ("drift_holo", np.array([18.2, 2.4, 58.6], np.float32), np.array([20.4, 1.8, 61.6], np.float32)),
            ("drift_cargo_loader", np.array([-10.2, 1.9, 55.6], np.float32), np.array([-14.8, 0.8, 58.4], np.float32)),
        ],
        "ship": [
            ("ship_ramp", np.array([0, 1.7, 0.4], np.float32), np.array([0, 1.4, 8], np.float32)),
            ("ship_hold", np.array([0, 2.2, 7.0], np.float32), np.array([0, 1.6, 14.5], np.float32)),
            ("ship_helm", np.array([0, 2.2, 23.4], np.float32), np.array([0, 1.6, 28.4], np.float32)),
        ],
        "sluice": [
            ("sluice_dock", np.array([0, 2.3, -4], np.float32), np.array([0, 1.5, 18], np.float32)),
            ("sluice_dock_signs", np.array([0, 2.2, 14], np.float32), np.array([0, 3.2, 21.2], np.float32)),
            ("sluice_contracts", np.array([3.4, 2.1, 14.4], np.float32), np.array([6.2, 1.5, 16.2], np.float32)),
            ("sluice_scan", np.array([0, 1.7, -1.2], np.float32), np.array([0, 1.6, -4.4], np.float32)),
            ("sluice_lounge", np.array([12.6, 1.9, 16.8], np.float32), np.array([16.4, 1.1, 19.6], np.float32)),
        ],
        "cinder": [
            ("cinder_dock", np.array([0, 2.3, -4], np.float32), np.array([-4, 1.5, 16], np.float32)),
        ],
        "helix": [
            ("helix_dock", np.array([0, 2.3, -4], np.float32), np.array([2, 1.5, 18], np.float32)),
        ],
        "freeport": [
            ("freeport_dock", np.array([0, 2.3, -4], np.float32), np.array([0, 1.5, 18], np.float32)),
        ],
    }
    third = {
        "drift": [
            ("drift_hangar_third", [0.0, 0.05, 38.0], 3.1416, -0.12),
            ("drift_concourse_third", [0.0, 0.05, 70.0], 0.0, -0.08),
        ],
        "sluice": [("sluice_dock_third", [0.0, 0.05, 2.0], 0.0, -0.1)],
        "cinder": [("cinder_dock_third", [0.0, 0.05, 2.0], 0.0, -0.1)],
        "helix": [("helix_dock_third", [0.0, 0.05, 2.0], 0.0, -0.1)],
        "freeport": [("freeport_dock_third", [0.0, 0.05, 2.0], 0.0, -0.1)],
        "ship": [("ship_hold_third", [0.0, 0.75, 8.0], 0.0, -0.08)],
    }
    for name in ("drift", "sluice", "cinder", "helix", "freeport", "ship"):
        world = json.loads((MAPS / f"{name}.world.json").read_text())
        spec = json.loads((MAPS / f"{name}.json").read_text())
        floorplan(name, world, spec).save(OUT / f"driftline_{name}_floorplan.png")
        bsp_faces, lightmaps = load_bsp_faces(name)
        lightmap_atlas(lightmaps, OUT / f"driftline_{name}_lightmaps.png")
        faces = prop_faces(spec, cargo_fill=1.0 if name == "ship" else 0.0)
        for label, eye, target in views.get(name, []):
            suffix = "_v3" if "sign" in label else ""
            render_view(faces, eye, target, bsp_faces=bsp_faces).save(OUT / f"driftline_{label}{suffix}.jpg", quality=88)
            print("wrote", label)
        for label, player, yaw, pitch in third.get(name, []):
            focus, eye, look = walk_camera(player, yaw, pitch, name)
            shot = faces + character_faces(player, yaw)
            render_view(shot, eye, look, bsp_faces=bsp_faces).save(OUT / f"driftline_{label}.jpg", quality=90)
            print("wrote", label, "cam", [round(float(v), 2) for v in eye], "focus", [round(float(v), 2) for v in focus])
        if name == "ship":
            hold_eye = np.array([0, 2.5, 5.6], np.float32)
            hold_target = np.array([0, 1.5, 13.2], np.float32)
            door_eye = np.array([0, 1.9, 4.4], np.float32)
            door_target = np.array([0, 1.5, 10.4], np.float32)
            ship_bsp, _ = load_bsp_faces("ship")
            for fill, tag in ((0.0, "empty"), (0.5, "half"), (1.0, "full")):
                hold = prop_faces(spec, cargo_fill=fill, capacity=4)
                render_view(hold, hold_eye, hold_target, bsp_faces=ship_bsp).save(OUT / f"driftline_hold_{tag}_trade.jpg", quality=88)
                print("wrote", f"hold_{tag}_trade")
            full = prop_faces(spec, cargo_fill=1.0, capacity=4)
            render_view(full, door_eye, door_target, bsp_faces=ship_bsp).save(OUT / "driftline_hold_full_doorway.jpg", quality=88)
            print("wrote", "hold_full_doorway")


if __name__ == "__main__":
    main()
