"""Batch fitted half-box panels for the game and expose their editable loops for checks."""
import json
import math

from .box import car, belt_lift, triangles
from .box_cabin import Cabin
from .box_paint import Paint, TOOLS
from .layout import ARCH_RADIUS, RADIUS, BodyStyle, UPPER_SCALE
from .mesh import Mesh, vehicle_asset, weld_shell
from .occupant import layout as occupant_layout
from .trim import exterior_trim
from .vectors import cross, sub
from panel_car_ao import bake as bake_ao


def lineup():
    path=TOOLS/"vehicle-source/Lineup.json"
    for entry in json.loads(path.read_text()):
        try:
            yield entry["id"],BodyStyle(**entry["profile"])
        except (ValueError,TypeError) as error:
            raise ValueError(f"{path.name} / {entry['id']}: {error}") from error


def mesh_group(name):
    if name.startswith("molding."):
        return "molding"
    if name.startswith("trim."):
        return "windowTrim"
    if name.startswith("glass."):
        return "glass"
    if name == "floor" or name.startswith(("frontWell", "rearWell")):
        return "liner"
    return "body"


def export(vertices, faces, paint):
    """Keep polygon names and per-corner UVs. Reflect the same diagonals on both sides."""
    polygons = []
    meshes = {}
    for (name, side), indices in faces.items():
        if side < 0:
            continue
        points = [vertices[i] for i in indices]
        cuts = list(triangles(points))
        group = mesh_group(name)
        # Keep the seals independently selectable while sharing the rub strip material.
        material = "molding" if group == "windowTrim" else group
        for sign in (1, -1):
            loop = faces[name, sign]
            n = len(loop)
            tris = cuts if sign > 0 else [(n-1-k, n-1-j, n-1-i) for i, j, k in cuts]
            face = dict(name=name, side=sign, material=material, vertices=loop, triangles=tris)
            if face["material"] == "body":
                face["uv"] = [paint.uv(name, vertices[i]) for i in loop]
            meshes.setdefault(group, []).append(len(polygons))
            polygons.append(face)
    return dict(positions=vertices, polygons=polygons, meshes=meshes)


def panel(name, sign, points, style):
    if name.startswith("hood.") and style.body != "van":
        return "hood"
    suffix = "Left" if sign < 0 else "Right"
    for door in ("front", "rear"):
        if door+"Door" in name:
            return door+suffix
    if name.startswith(("side", "rocker.side.", "molding.side.")):
        z = sum(p[2] for p in points)/len(points)
        return style.door(sign, style.station(z))
    return None


def engine(mesh, paint):
    """Fit the radiator and firewall to the two curved boundaries of the hood."""
    hood = [p for name, loop in paint.loops.items() if name.startswith("hood.") for p in loop]
    front, back = min(z for z, _ in hood)+.19, max(z for z, _ in hood)-.14
    w = mesh.style.width*.405
    y = paint.belt-.18
    def point(u, v):
        lift = .086 if 0 < u < 1 and 0 < v < 1 else 0
        return (w*(1-2*u), y+lift, back+(front-back)*v)
    steps = (0, 1) if mesh.distant else (0, .34, .68, 1)
    for u, r in zip(steps, steps[1:]):
        for v, b in zip(steps, steps[1:]):
            mesh.polygon("engine", [point(u,b), point(r,b), point(r,v), point(u,v)],
                         (0,1,0), crop=(u,v,r,b), fitted=True)
    for sign in (-1, 1):
        x = sign*w
        mesh.polygon("rubber", [(x,y,front), (x,y,back), (x*1.14,y+.07,back),
                                (x*1.14,y+.04,front)], (0,1,0), fitted=True)
    for z, sign in ((front, 1), (back, -1)):
        mesh.polygon("rubber", [(x,h,z) for x,h in ((-w,y-.25),(w,y-.25),(w,y),(-w,y))],
                     (0,0,sign), fitted=True)


def body_parts(style, source, paint, distant):
    mesh = Mesh(style, distant)
    points = source["positions"]
    floor = [points[i] for f in source["polygons"] if f["name"] == "floor" for i in f["vertices"]]
    nose, tail = min(p[2] for p in floor), max(p[2] for p in floor)
    tiles = {"body":"paint", "molding":"molding", "glass":"window", "liner":"rubber"}
    batches = []
    for face in source["polygons"]:
        name = face["name"]
        loop = [points[i] for i in face["vertices"]]
        moving = panel(name, face["side"], loop, style)
        cabin = moving not in (None, "hood") or name.startswith(("roof.", "pillar", "aPillar", "rearPillar"))
        batches.append((cabin, moving, loop, face))

    # Order the draw ranges so patrol cars can exchange the paint on the
    # passenger compartment without splitting civilian cars into more draws.
    for cabin, moving, loop, face in sorted(batches, key=lambda row: (row[0], row[1] or "")):
        if cabin and "body" in mesh.parts:
            body = mesh.parts["body"]
            body.setdefault("cabinStart", len(body["indices"]))
        mesh.panel = moving
        tile = tiles[face["material"]]
        uv = face.get("uv")
        if face["name"] == "floor":
            tile = "floor"
            uv = [(.5-x/style.width, (tail-z)/(tail-nose)) for x,_,z in loop]
        for tri in face["triangles"]:
            a,b,c = (loop[i] for i in tri)
            mesh.polygon(tile, (a,b,c), cross(sub(b,a),sub(c,a)), fitted=True,
                         recipe=[uv[i] for i in tri] if uv else None)
    mesh.panel = None
    for part in mesh.parts.values():
        part["shellIndexCount"] = len(part["indices"])
    if style.body != "van":
        engine(mesh, paint)
    base = {key:len(p["indices"]) for key,p in mesh.parts.items()}
    exterior_trim(mesh, distant)
    for key, part in mesh.parts.items():
        extra = len(part["indices"])-base.get(key, 0)
        if extra:
            part["trimIndexCount"] = extra
    weld_shell(mesh)
    # Interior parts already carry door ranges and fitted upholstery UVs.
    for material, src in Cabin(style, distant).parts.items():
        dest = mesh.parts.get(material)
        if dest is None:
            mesh.parts[material] = src
            continue
        offset = len(dest["positions"])//3
        assert not src.get("panels")
        for field in ("positions","normals","uvs"):
            dest[field].extend(src[field])
        dest["indices"].extend(i+offset for i in src["indices"])
    return list(mesh.parts.values())


def render_mesh(distant, style=BodyStyle()):
    raw = car(style, distant)
    paint = Paint(style, *car(style)) if distant else Paint(style, *raw)
    return body_parts(style, export(*raw, paint), paint, distant)


def shade_strip(parts, style, centers):
    # The strip ends face outwards. Hemisphere rays miss the contact
    # shadow from the recessed wheel housing just behind the end cap.
    trim = next(p for p in parts if p["material"]=="molding")
    radius = style.tire_radius
    ao = trim["ambientOcclusion"]
    for i in set(trim["indices"][:trim["shellIndexCount"]]):
        _, y, z = trim["positions"][3*i:3*i+3]
        dz = min(abs(z-c[2]) for c in centers)
        gap = math.hypot(dz,max(0,y-radius)) - radius*ARCH_RADIUS/RADIUS
        ao[i] = max(.88, round(ao[i] - .045*max(0,1-abs(gap)/.10),3))


def cook(out, style=BodyStyle(), name="harbor-panel-sedan"):
    raw = car(style)
    paint = Paint(style, *raw)
    near = export(*raw, paint)
    far = export(*car(style, True), paint)
    parts = body_parts(style, near, paint, False)
    distant = body_parts(style, far, paint, True)
    centers, width = style.wheels()
    for level in (parts, distant):
        bake_ao(level, centers, style.tire_radius, width)
        shade_strip(level, style, centers)
    hinges = []
    if style.body != "van":
        cowl = max((p for f in near["polygons"] if f["name"].startswith("hood.")
                    for p in (near["positions"][i] for i in f["vertices"]) if p[0] == 0),
                   key=lambda p:p[2])
        hinges.append(dict(name="hood", pivot=cowl, axis=[1,0,0], radians=1.04))
    for sign in (-1,1):
        for z in style.cuts[:-1]:
            pivot = style.fit((sign*.898,.8,z))
            hinges.append(dict(name=style.door(sign,z), pivot=pivot, axis=[0,1,0], radians=sign*1.08))
    asset = vehicle_asset(hinges, centers, style.tire_radius, width, parts, distant)
    if style.short_4x4:
        asset["smokedGlass"] = True
    z,y,span = style.sign()
    if style.body != "van":
        strip = max(h for key,loop in paint.loops.items() if key.startswith("molding.side.") for _,h in loop)
        head = paint.belt-.122
        y,span = (strip+head)/2,min(span,2*(head-strip))
    asset["sideGraphic"] = [z,y,span]
    paint.bake_shading(near)
    out.mkdir(parents=True, exist_ok=True)
    asset["finish"] = dict(shade=name+"-shade.png", detail=name+"-detail.png",
                           floor=paint.bounds["side"][2], **paint.lamp_metadata())
    paint.base.save(out/asset["finish"]["shade"])
    paint.relief.save(out/asset["finish"]["detail"])
    # Keep the existing seat datum unchanged: physics mass/geometry and
    # damage use it. Actual cushion/floor and hand geometry are distinct.
    seat = style.fit((-.405,.70+belt_lift(style)/UPPER_SCALE,.06+style.cab_shift))
    occupant=occupant_layout(style,paint,parts,hinges,seat)
    asset["occupant"]=occupant
    (out/(name+".json")).write_text(json.dumps(asset,separators=(",",":"))+"\n")
    hinge = next(h["pivot"] for h in hinges if h["name"]=="frontLeft")
    length = max(abs(z) for part in distant for z in part["positions"][2::3])
    return dict(id=name, centers=centers, radius=style.tire_radius, halfSize=[style.width/2,length],
                height=max(max(p["positions"][1::3]) for p in parts),
                seat=[round(x,5) for x in seat], hinge=[round(hinge[i],5) for i in (0,2)], occupant=occupant)
