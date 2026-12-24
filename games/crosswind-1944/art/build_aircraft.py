#!/usr/bin/env python3
"""Generate the campaign's original aircraft meshes in OBJ space."""

from collections import defaultdict
from math import atan2, cos, hypot, sin, tau
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from paint_aircraft import paint_skin


GAME = Path(__file__).resolve().parents[1]


PALETTE = {
    "aluminium": (0.61, 0.65, 0.68), "panel": (0.48, 0.53, 0.57), "underside": (0.42, 0.47, 0.50),
    "olive": (0.27, 0.29, 0.20), "forest": (0.22, 0.28, 0.20), "slate": (0.33, 0.36, 0.33),
    "german_bottom": (0.52, 0.62, 0.66), "yellow": (0.89, 0.65, 0.12), "light": (0.90, 0.90, 0.82),
    "dark": (0.052, 0.063, 0.067), "glass": (0.15, 0.29, 0.36), "blue": (0.12, 0.19, 0.31),
}


def cross(a, b):
    return (a[1]*b[2] - a[2]*b[1], a[2]*b[0] - a[0]*b[2], a[0]*b[1] - a[1]*b[0])


def sub(a, b):
    return tuple(x-y for x, y in zip(a, b))


def mean(points):
    return tuple(sum(axis) / len(points) for axis in zip(*points))


def smooth_normals(points, faces):
    """Compute an angle-weighted normal for each corner of each triangle."""
    def dot(a, b):
        return sum(x*y for x, y in zip(a, b))

    def unit(v):
        length = hypot(*v)
        return tuple(x / length for x in v) if length else None

    def root(corner):
        while parents[corner] != corner:
            parents[corner] = parents[parents[corner]]
            corner = parents[corner]
        return corner

    normals = {}
    weights = {}
    parents = {}
    edges = defaultdict(list)
    for face in faces:
        a, b, c = (points[i] for i in face)
        normal = unit(cross(sub(b, a), sub(c, a)))
        normals[face] = normal
        if normal is None:
            continue
        for offset, vertex in enumerate(face):
            corner = (face, vertex)
            parents[corner] = corner
            previous = face[offset - 1]
            following = face[(offset + 1) % 3]
            left = sub(points[previous], points[vertex])
            right = sub(points[following], points[vertex])
            weights[corner] = atan2(hypot(*cross(left, right)), dot(left, right))
            edges[tuple(sorted((vertex, following)))].append(face)

    for edge, adjacent in edges.items():
        if len(adjacent) == 2:
            first, second = adjacent
            if dot(normals[first], normals[second]) >= 0.5 - 1e-12:
                for vertex in edge:
                    parents[root((second, vertex))] = root((first, vertex))

    totals = defaultdict(lambda: [0.0, 0.0, 0.0])
    for corner, weight in weights.items():
        face, _ = corner
        total = totals[root(corner)]
        for axis, value in enumerate(normals[face]):
            total[axis] += weight * value
    averaged = {corner: unit(total) for corner, total in totals.items()}

    result = {}
    for face, normal in normals.items():
        if normal is None:
            result[face] = ((0.0, 1.0, 0.0),) * 3
        else:
            result[face] = tuple(averaged[root((face, vertex))] or normal for vertex in face)
    return result


class Mesh:
    def __init__(self):
        self.points = []
        self.faces = defaultdict(list)
        self.plan = None
        self.charts = {}
        self.uv = {}

    def loft(self, rings, materials, exhaust=False, intake=False, charts=None, uv=None, cap_start=True):
        """Join rings of the same size, with one colour per strip or face."""
        n = len(rings[0])
        start = len(self.points)
        self.points.extend(point for ring in rings for point in ring)
        if charts:
            for index, coord in enumerate(uv, start):
                self.uv[index] = coord
        for row, (ring, following) in enumerate(zip(rings, rings[1:])):
            middle = mean(ring + following)
            for i in range(n):
                j = (i + 1) % n
                a, b = start + row*n + i, start + row*n + j
                self.face((a, b, b+n, a+n), materials(row, i), middle, charts[i] if charts else None)
        end = len(self.points)
        if cap_start:
            self.cap(tuple(range(start, start+n)), materials(0, 0), mean(rings[1]), exhaust)
        self.cap(tuple(range(end-n, end)), materials(len(rings)-2, 0), mean(rings[-2]), intake)

    def cap(self, rim, material, inside, recessed):
        if not recessed:
            self.face(rim, material, inside)
            return
        # Jet openings have a narrow metal lip and an inset dark throat.
        x, y, z = mean([self.points[i] for i in rim])
        depth = .12 if inside[2] > z else -.12
        start = len(self.points)
        n = len(rim)
        for offset in (0, depth):
            for i in rim:
                a, b, _ = self.points[i]
                self.points.append((x + .82*(a-x), y + .82*(b-y), z+offset))
        for i, outer in enumerate(rim):
            j = (i+1) % n
            a, b = start+i, start+j
            self.face((outer, rim[j], b, a), "panel", inside)
            self.face((a, b, b+n, a+n), "dark", self.points[outer])
        self.face(tuple(range(start+n, start+2*n)), "dark", (x, y, z+2*depth))

    def face(self, corners, material, inside, chart=None):
        points = [self.points[i] for i in corners]
        normal = cross(sub(points[1], points[0]), sub(points[2], points[0]))
        toward = sub(mean(points), inside)
        if sum(a*b for a, b in zip(normal, toward)) < 0:
            corners = corners[::-1]
        for i in range(1, len(corners)-1):
            face = (corners[0], corners[i], corners[i+1])
            self.faces[material].append(face)
            if chart:
                self.charts[face] = chart

    def save(self, stem, guides, baker):
        # Split UVs independently of normals so mirrored charts shade continuously.
        triangles = {face: material for material, group in self.faces.items() for face in group}
        normals = smooth_normals(self.points, triangles)
        uvs = paint_skin(stem, self, triangles, PALETTE, guides, baker)
        texels, vectors, faces = {}, {}, []
        for face in triangles:
            corners = []
            for vertex, uv, normal in zip(face, uvs[face], normals[face]):
                t = texels.setdefault(uv, len(texels) + 1)
                n = vectors.setdefault(normal, len(vectors) + 1)
                corners.append(f"{vertex+1}/{t}/{n}")
            faces.append("f " + " ".join(corners))
        obj = [f"mtllib {stem.name}.mtl", f"o {stem.name}"]
        obj.extend("v %.4f %.4f %.4f" % vertex for vertex in self.points)
        obj.extend("vt %.7f %.7f" % uv for uv in texels)
        obj.extend("vn %.7f %.7f %.7f" % normal for normal in vectors)
        obj.extend(["usemtl skin", "s 1", *faces])
        stem.with_suffix(".obj").write_text("\n".join(obj) + "\n")
        stem.with_suffix(".mtl").write_text(f"newmtl skin\nKd 1 1 1\nmap_Kd {stem.name}.png\n")


def body(mesh, x, sections, top, under=None, *, exhaust=False, intake=False, part=None):
    # Interpolate curved shells while keeping small fittings at the control density.
    if part and len(sections) >= 4:
        smooth = []
        for i, (a, b) in enumerate(zip(sections, sections[1:])):
            prev = sections[max(0, i-1)]
            following = sections[min(i+2, len(sections)-1)]
            smooth.append(a)
            smooth.append(tuple((p+q)/2 + (q-p_before+p-q_after)/16
                                for p_before, p, q, q_after in zip(prev, a, b, following)))
        sections = smooth + sections[-1:]
    count = 20 if part else 12
    rings = []
    for z, y, rx, ry in sections:
        rings.append([(x + rx*cos(tau*i/count), y + ry*sin(tau*i/count), z) for i in range(count)])
    # Each side runs from the spine to the belly and shares the same paint.
    nose, tail_z = sections[-1][0], sections[0][0]
    uv = (((nose-z)/(nose-tail_z), abs((i+count//4) % count - count//2)/(count//2))
          for z, *_ in sections for i in range(count))
    mesh.loft(rings, lambda row, face: under if under and face >= count//2 else top, exhaust, intake,
              [part]*count if part else None, uv)


def wing(mesh, stations, side, top, under, *, main=False):
    # Distances back from the leading edge and heights as fractions of thickness.
    foil = ((0, 0), (.09, .58), (.26, 1), (.57, .76), (1, .07), (1, -.08), (.62, -.40), (.18, -.39))
    rings = [[(side*x, y+height*thick, lead-fraction*chord) for fraction, height in foil]
             for x, y, lead, chord, thick in stations]
    # Project the main wing in metres so markings stay square across tapered sections.
    root, tip = min(abs(s[0]) for s in stations), stations[-1][0]
    if main:
        mesh.plan = [s for s in stations if s[0] >= 0]
        front = max(s[2] for s in stations)
        back = min(s[2]-s[3] for s in stations)
    uv = (((abs(x)-root)/(tip-root), (front-z)/(front-back) if main else fraction)
          for ring in rings for (x, _, z), (fraction, _) in zip(ring, foil))
    charts = ["wing" if main else "tail"]*4 + [None] + ["under" if main else "tail_under"]*3
    # Opposite halves that meet on the centreline have no internal end plates.
    mesh.loft(rings, lambda row, face: top if face < 4 else under,
              charts=charts, uv=uv, cap_start=stations[0][0] != 0)


def fin(mesh, x, base, stations, material):
    foil = ((0, 0), (.22, 1), (.75, .48), (1, .10), (1, -.10), (.75, -.48), (.22, -1))
    rings = [[(x+width*thick, base+y, lead-fraction*chord) for fraction, width in foil]
             for y, lead, chord, thick in stations]
    root, tip = stations[0][0], stations[-1][0]
    uv = ((fraction, (tip-y)/(tip-root)) for y, *_ in stations for fraction, _ in foil)
    mesh.loft(rings, lambda row, face: material, charts=["fin"]*3 + [None] + ["fin"]*3, uv=uv)


def lightning():
    mesh = Mesh()
    body(mesh, 0, [(-3.04,-.15,.06,.06),(-2.2,-.10,.35,.28),(-.7,-.02,.64,.59),
                  (.72,.09,.68,.59),(2.07,.03,.60,.53),(3.75,.05,.43,.34),(4.55,.09,.21,.19),
                  (4.72,.09,.09,.08)], "aluminium", "underside", part="hull")
    body(mesh, 0, [(-1.9,.26,.12,.07),(-.82,.52,.33,.23),(.36,.65,.38,.35),
                  (1.45,.62,.34,.30),(2.12,.42,.18,.13)], "glass", part="canopy")
    for side in (-1, 1):
        x = side*2.58
        body(mesh, x, [(-5.65,-.04,.095,.10),(-4.75,-.03,.22,.21),(-3.21,-.07,.31,.29),
                       (-1.9,-.08,.40,.39),(-.43,-.03,.54,.52),(1.6,.02,.56,.63),
                       (3.03,-.01,.46,.54),(3.58,-.01,.40,.42)], "aluminium", "underside", part="engine")
        body(mesh, x, [(3.54,0,.40,.42),(3.80,0,.32,.32),(4.12,0,.13,.13),(4.20,0,.04,.04)], "olive", part="spinner")
        body(mesh, x, [(-2.37,-.31,.27,.11),(-1.83,-.37,.46,.27),(-1.24,-.34,.46,.29),
                       (-.90,-.28,.34,.21)], "panel", part="tank")
        fin(mesh, x, .04, [(0,-3.47,2.25,.18),(.73,-4.03,1.56,.14),(1.47,-4.78,.86,.10),
                          (1.83,-5.00,.55,.045)], "aluminium")
        wing(mesh, [(0,-.17,1.76,3.8,.22),(2.71,-.10,1.88,3.64,.26),
                    (4.78,.095,1.47,2.50,.157),(7.28,.37,1.15,1.57,.115),
                    (7.84,.43,.98,1.22,.08),(7.93,.44,.74,.72,.035)], side, "aluminium", "underside", main=True)
        wing(mesh, [(0,.089,-4.65,1.03,.086),(2.58,.089,-4.65,1.03,.085),
                    (2.76,.10,-4.69,.86,.048)], side, "aluminium", "underside")
    for dx, y, z in ((-.18,.16,4.52),(.18,.16,4.52),(0,.035,4.73)):
        body(mesh, dx, [(z-.18,y,.038,.038),(z+.21,y,.038,.038)], "dark")
    return mesh


def messerschmitt():
    mesh = Mesh()
    body(mesh, 0, [(-4.54,.12,.035,.038),(-3.66,.08,.19,.26),(-2.87,.06,.28,.37),
                  (-1.49,.07,.45,.57),(.14,.08,.57,.70),(1.30,.04,.58,.67),(2.33,-.01,.49,.59),
                  (3.42,-.01,.43,.51),(3.82,0,.43,.44)], "slate", "german_bottom", part="hull")
    body(mesh, 0, [(3.81,0,.43,.44),(4.13,0,.34,.35),(4.43,0,.06,.06)], "dark", part="spinner")
    body(mesh, 0, [(-1.54,.57,.22,.11),(-.95,.68,.32,.29),(-.20,.69,.34,.33),
                  (.36,.61,.30,.23),(.70,.54,.18,.08)], "glass", part="canopy")
    body(mesh, 0, [(1.46,-.52,.23,.09),(2.34,-.53,.29,.16),(2.78,-.46,.21,.09)], "german_bottom", part="tank")
    fin(mesh, 0, .13, [(0,-2.61,1.85,.16),(.44,-3.04,1.43,.13),(.98,-3.67,.88,.08),
                      (1.49,-4.04,.47,.03)], "slate")
    for side in (-1, 1):
        wing(mesh, [(0,-.36,1.28,2.88,.23),(.57,-.35,1.24,2.75,.23),(2.59,-.19,.97,2.03,.19),
                    (3.99,-.03,.69,1.45,.13),(4.84,.08,.48,1.03,.085),(4.97,.10,.27,.59,.046)],
             side, "forest", "german_bottom", main=True)
        wing(mesh, [(0,.23,-3.35,1.10,.12),(1.55,.31,-3.53,.73,.079),(1.72,.35,-3.72,.42,.038)],
             side, "slate", "german_bottom")
        body(mesh, side*1.52, [(-.82,-.37,.26,.06),(-.48,-.40,.32,.13),(.01,-.40,.32,.13),
                              (.16,-.35,.27,.06)], "german_bottom", part="radiator")
        body(mesh, side*.16, [(2.42,.48,.06,.06),(2.78,.49,.108,.092),
                              (3.24,.45,.10,.08),(3.45,.43,.075,.078)], "slate", part="blister")
        body(mesh, side*.16, [(3.32,.44,.038,.038),(3.71,.44,.038,.038)], "dark")
    return mesh


def tail(mesh, stations, vertical, top, under, base=0.1):
    for side in (-1, 1):
        wing(mesh, stations, side, top, under)
    fin(mesh, 0, base, vertical, top)


def wing_guns(mesh, points, length=.17):
    for x, y, z in points:
        body(mesh, x, [(z - length, y, .036, .036), (z, y, .036, .036)], "dark")


def mustang():
    mesh = Mesh()
    body(mesh, 0, [(-4.76,.10,.045,.055),(-3.90,.09,.19,.28),(-2.51,.02,.34,.45),
                   (-1.10,0,.49,.63),(.65,0,.58,.67),(2.09,.04,.48,.56),
                   (3.60,.07,.45,.48),(4.20,.12,.40,.41)], "aluminium", "underside", part="hull")
    body(mesh, 0, [(4.18,.12,.40,.41),(4.37,.12,.34,.34),(4.55,.12,.19,.19),
                   (4.66,.12,.05,.05)], "dark", part="spinner")
    body(mesh, 0, [(-2.25,.44,.10,.06),(-1.43,.57,.30,.15),(-.54,.71,.37,.31),
                   (.47,.74,.34,.31),(1.06,.59,.22,.115)], "glass", part="canopy")
    body(mesh, 0, [(-3.00,-.37,.14,.08),(-2.40,-.44,.32,.14),(-1.17,-.55,.39,.24),(-.34,-.53,.29,.16)], "panel", part="tank")
    for side in (-1, 1):
        wing(mesh, [(0,-.24,1.30,3.20,.22),(1.48,-.17,1.26,2.77,.23),(2.80,-.08,1.06,2.22,.19),
                    (4.72,.10,.69,1.28,.11),(5.49,.18,.38,.72,.045)], side, "aluminium", "underside", main=True)
    tail(mesh, [(0,.18,-3.08,1.28,.12),(1.50,.24,-3.35,.90,.09),(1.91,.27,-3.57,.51,.04)],
         [(0,-2.62,1.71,.16),(.60,-3.34,1.34,.14),(1.30,-3.80,.91,.086),(1.68,-4.05,.51,.037)],
         "aluminium", "underside")
    wing_guns(mesh, [(side*x, y, z) for side in (-1, 1)
                     for x,y,z in [(1.92,-.13,1.34),(2.19,-.115,1.29)]], length=.27)
    return mesh


def thunderbolt():
    mesh = Mesh()
    body(mesh, 0, [(-5.45,.12,.04,.05),(-4.53,.08,.23,.33),(-3.16,0,.42,.64),
                   (-1.34,-.02,.66,.85),(.66,0,.71,.79),(2.11,.02,.68,.77),
                   (3.40,.01,.68,.72),(3.84,.04,.68,.70),(4.03,.04,.64,.66)], "olive", "underside", intake=True, part="hull")
    body(mesh, 0, [(3.87,.04,.25,.25),(4.13,.04,.22,.22),(4.31,.04,.085,.085)], "dark", part="spinner")
    body(mesh, 0, [(-2.26,.59,.14,.08),(-1.40,.72,.37,.22),(-.51,.83,.44,.36),
                   (.58,.80,.36,.33),(1.09,.64,.20,.14)], "glass", part="canopy")
    for side in (-1, 1):
        wing(mesh, [(0,-.38,1.50,3.59,.30),(1.45,-.27,1.42,3.40,.29),
                    (3.05,-.13,1.20,2.75,.24),(5.22,.08,.89,1.86,.16),
                    (5.99,.23,.56,1.20,.09),(6.21,.28,.24,.63,.039)], side, "olive", "underside", main=True)
    tail(mesh, [(0,.22,-3.90,1.52,.17),(1.63,.32,-4.18,1.03,.095),(2.08,.40,-4.42,.51,.05)],
         [(0,-2.96,2.29,.21),(.74,-3.82,1.80,.15),(1.60,-4.46,1.03,.085),(2.04,-4.70,.57,.045)],
         "olive", "underside")
    wing_guns(mesh, [(side*x, y, z) for side in (-1, 1)
                     for x,y,z in [(2.13,-.20,1.43),(2.44,-.17,1.39)]], length=.28)
    return mesh


def fortress():
    mesh = Mesh()
    body(mesh, 0, [(-11.48,.15,.07,.07),(-9.51,.09,.37,.49),(-6.48,.1,.76,.93),
                   (-3.81,.08,1.07,1.28),(1.89,.12,1.18,1.28),(6.31,.10,1.11,1.12),
                   (8.95,-.01,.92,.82),(9.58,-.06,.81,.72)], "aluminium", "underside", part="hull")
    body(mesh, 0, [(3.90,1.08,.29,.12),(4.83,1.17,.71,.40),(6.34,1.19,.73,.41),
                   (6.87,1.15,.68,.38),(7.48,.93,.43,.12)], "glass", part="canopy")
    body(mesh, 0, [(9.53,-.06,.81,.72),(10.48,-.11,.68,.60),(11.19,-.11,.35,.34),(11.43,-.11,.09,.10)], "glass", part="nose")
    body(mesh, 0, [(1.68,1.27,.42,.12),(2.34,1.50,.52,.33),(2.79,1.44,.41,.21)], "panel", part="turret")
    body(mesh, 0, [(-4.60,-.98,.20,.18),(-4.0,-1.16,.52,.40),(-3.47,-1.10,.38,.30)], "panel", part="ball")
    for side in (-1, 1):
        wing(mesh, [(0,-.17,3.50,7.97,.59),(4.48,-.04,3.12,6.51,.55),
                    (8.70,.18,2.59,4.81,.42),(13.28,.60,1.53,2.75,.25),
                    (15.83,.87,.67,1.24,.088)], side, "aluminium", "underside", main=True)
        for span, y, nose in ((4.35,.20,4.99),(8.50,.32,4.23)):
            body(mesh, side*span, [(nose-6.2,y,.21,.23),(nose-4.9,y,.45,.47),
                 (nose-3.1,y,.67,.66),(nose-1.42,y,.72,.71),(nose-.52,y,.70,.69),
                 (nose-.30,y,.66,.65)], "aluminium", "underside", intake=True, part="engine")
            body(mesh, side*span, [(nose-.45,y,.23,.23),(nose-.10,y,.20,.20),
                                   (nose+.08,y,.09,.09)], "panel", part="spinner")
    tail(mesh, [(0,.42,-7.12,3.72,.30),(3.92,.62,-7.78,2.29,.20),(6.02,.88,-8.71,1.09,.08)],
         [(0,-4.95,6.31,.42),(1.45,-7.33,4.18,.32),(3.20,-8.72,2.70,.23),
          (4.52,-9.62,1.52,.105),(4.89,-9.99,1.06,.068)], "aluminium", "underside")
    return mesh


def wurger():
    mesh = Mesh()
    body(mesh, 0, [(-4.54,.15,.05,.05),(-3.75,.10,.20,.27),(-2.20,.01,.39,.49),
                   (-.48,0,.61,.72),(1.18,.05,.65,.76),(2.41,.04,.62,.64),(3.53,.08,.62,.63),(3.74,.08,.58,.59)], "slate", "german_bottom", intake=True, part="hull")
    body(mesh, 0, [(3.59,.08,.31,.31),(3.90,.08,.29,.29),(4.15,.08,.18,.18),(4.28,.08,.06,.06)], "dark", part="spinner")
    body(mesh, 0, [(-2.06,.49,.16,.07),(-1.31,.66,.29,.21),(-.33,.75,.34,.37),
                   (.54,.66,.31,.25),(1.04,.52,.15,.093)], "glass", part="canopy")
    for side in (-1, 1):
        wing(mesh, [(0,-.30,1.30,3.07,.27),(1.20,-.26,1.24,2.78,.24),(2.48,-.15,1.11,2.19,.20),
                    (4.25,.03,.77,1.43,.105),(5.21,.13,.42,.75,.055)], side, "forest", "german_bottom", main=True)
    tail(mesh, [(0,.19,-3.15,1.45,.11),(1.53,.28,-3.42,.94,.077),(1.83,.34,-3.59,.59,.04)],
         [(0,-2.31,2.12,.18),(.69,-3.18,1.57,.13),(1.39,-3.69,.99,.085),(1.77,-4.07,.45,.04)],
         "slate", "german_bottom")
    wing_guns(mesh, [(side*1.52,-.23,1.37) for side in (-1,1)])
    return mesh


def schwalbe():
    mesh = Mesh()
    body(mesh, 0, [(-5.55,.32,.04,.06),(-4.20,.16,.25,.35),(-2.69,.01,.42,.49),
                   (-.94,.02,.62,.68),(1.08,.03,.68,.68),(2.81,.04,.61,.54),
                   (4.22,.01,.47,.40),(5.14,0,.23,.25),(5.45,0,.05,.07)], "forest", "german_bottom", part="hull")
    body(mesh, 0, [(-1.89,.52,.13,.073),(-.87,.63,.33,.23),(.22,.74,.36,.34),
                   (1.21,.64,.27,.25),(1.88,.49,.12,.08)], "glass", part="canopy")
    for side in (-1, 1):
        wing(mesh, [(0,-.24,1.67,3.48,.28),(2.01,-.21,1.48,3.06,.26),(3.36,-.16,.97,2.51,.19),
                    (5.35,-.03,.29,1.49,.114),(6.24,.08,-.21,.79,.055)], side, "slate", "german_bottom", main=True)
        x = side*2.50
        body(mesh, x, [(-2.54,-.42,.31,.30),(-1.98,-.40,.43,.42),(-1.05,-.38,.54,.52),
                       (.18,-.34,.56,.55),(1.47,-.31,.48,.48),(2.05,-.33,.38,.39)], "slate", "german_bottom", exhaust=True, intake=True, part="engine")
    tail(mesh, [(0,.47,-3.53,1.78,.136),(1.67,.54,-3.91,1.20,.101),(2.33,.61,-4.37,.58,.045)],
         [(0,-2.97,2.44,.17),(.84,-3.83,1.81,.155),(1.74,-4.47,1.29,.103),(2.08,-4.94,.62,.044)],
         "forest", "german_bottom", base=.30)
    wing_guns(mesh, [(side*.16,.07,5.27) for side in (-1,1)])
    return mesh


def horten():
    mesh = Mesh()
    # The center section and outer wings form one flying-wing airframe.
    half_span = [
        (0,.00,3.54,7.23,.80), (.54,-.01,3.39,6.91,.73),
        (1.80,-.07,2.77,5.94,.52), (2.65,-.10,2.23,4.87,.37),
        (4.38,-.04,.91,3.31,.24), (6.48,.06,-.66,1.56,.127),
        (8.12,.13,-1.91,.83,.052), (8.37,.14,-2.16,.43,.031),
    ]
    stations = [(-x, y, lead, chord, thick) for x, y, lead, chord, thick in reversed(half_span[1:])]
    wing(mesh, stations + half_span, 1, "forest", "german_bottom", main=True)
    body(mesh, 0, [(1.25,.62,.17,.10),(1.85,.64,.31,.23),
                   (2.48,.62,.33,.32),(2.93,.48,.25,.23),(3.19,.28,.12,.08)], "glass", part="canopy")
    for side in (-1, 1):
        x = side*1.80
        body(mesh, x, [(-3.20,-.30,.38,.38),(-2.81,-.29,.39,.39),
                       (-1.71,-.21,.48,.52),(.36,-.14,.47,.54),
                       (2.36,-.10,.44,.49),(2.93,-.11,.40,.41)], "slate", "german_bottom",
             exhaust=True, intake=True, part="engine")
        body(mesh, side*.50, [(2.32,-.13,.14,.13),(2.92,-.13,.115,.135),
                              (3.27,-.18,.076,.083)], "german_bottom")
    wing_guns(mesh, [(side*.50,-.20,3.50) for side in (-1, 1)], length=.34)
    return mesh


def komet():
    mesh = Mesh()
    body(mesh, 0, [(-2.30,-.30,.34,.34),(-1.92,-.17,.43,.46),
                   (-1.14,-.04,.58,.64),(-.21,-.01,.69,.73),
                   (.97,-.01,.68,.72),(1.78,-.01,.48,.51),
                   (2.38,.01,.23,.26),(2.55,.01,.06,.076)], "slate", "german_bottom", exhaust=True, part="hull")
    body(mesh, 0, [(-.56,.59,.16,.065),(.06,.68,.30,.23),
                   (.76,.67,.34,.29),(1.17,.60,.28,.25),(1.51,.45,.12,.075)], "glass", part="canopy")
    body(mesh, 0, [(-1.23,-.49,.10,.045),(-.67,-.63,.19,.075),
                   (.67,-.70,.20,.073),(1.27,-.59,.12,.041)], "german_bottom")
    fin(mesh, 0, .28, [(0,-.52,1.75,.16),(.51,-.89,1.46,.136),
                      (1.17,-1.43,.94,.085),(1.39,-1.62,.63,.039)], "slate")
    for side in (-1, 1):
        wing(mesh, [(.35,-.10,1.26,2.66,.35),(1.20,-.10,.42,1.92,.28),
                    (2.23,-.04,.01,1.73,.207),(3.59,.045,-.68,1.21,.108),
                    (4.44,.095,-1.08,.85,.063),(4.62,.11,-1.30,.52,.034)],
             side, "forest", "german_bottom", main=True)
    wing_guns(mesh, [(side*1.20,-.10,.50) for side in (-1, 1)])
    return mesh


def salamander():
    mesh = Mesh()
    body(mesh, 0, [(-4.83, .23, .065, .085), (-4.12, .17, .24, .26),
                   (-2.96, .07, .42, .44), (-1.49, .015, .57, .56),
                   (.15, 0, .59, .61), (1.84, .03, .47, .47),
                   (3.15, .06, .30, .32), (3.72, .03, .25, .26),
                   (4.11, .01, .05, .07)], "olive", "german_bottom", part="hull")
    body(mesh, 0, [(.16, .54, .12, .09), (.45, .64, .29, .26),
                   (1.02, .66, .32, .35), (1.68, .59, .29, .27),
                   (2.31, .40, .12, .11)], "glass", part="canopy")
    body(mesh, 0, [(-2.87, .31, .13, .15), (-1.70, .47, .29, .31),
                   (-.12, .55, .28, .34), (.36, .51, .20, .22)], "olive")

    # Single dorsal jet between the two fins.
    body(mesh, 0, [(-3.00,.90,.36,.36),(-2.53,.97,.462,.455),
                   (-1.34,1.03,.504,.495),(-.32,1.06,.496,.485),
                   (.17,1.07,.428,.423),(.30,1.07,.38,.38)], "slate", exhaust=True, intake=True, part="engine")

    for side in (-1, 1):
        wing(mesh, [(.17, .24, .31, 1.96, .18), (.78, .29, .24, 1.79, .16),
                    (2.57, .36, -.04, 1.28, .094), (3.14, .38, -.15, 1.04, .075),
                    (3.55, .11, -.23, .82, .057), (3.61, -.08, -.34, .62, .036)],
             side, "forest", "german_bottom", main=True)
        wing(mesh, [(.08, .17, -3.06, 1.39, .102), (1.09, .30, -3.22, 1.22, .078),
                    (1.31, .33, -3.32, .99, .056)], side, "olive", "german_bottom")
        fin(mesh, side*1.17, 0, [(-.10, -3.76, .52, .035), (.16, -3.53, .83, .061),
                                    (.37, -3.29, 1.09, .084), (.79, -3.56, .90, .073),
                                    (1.10, -3.79, .62, .053), (1.22, -3.97, .31, .029)], "olive")
    wing_guns(mesh, [(side*.20, -.15, 4.0) for side in (-1, 1)], length=.48)
    return mesh


def pfeil():
    mesh = Mesh()
    # The two engines share the centerline but taper to different spinners.
    body(mesh, 0, [(-4.99,.1,.33,.31),(-4.46,.08,.42,.45),
                   (-3.00,.04,.57,.60),(-1.22,.01,.75,.80),
                   (.47,.02,.83,.88),(2.54,.06,.80,.85),
                   (4.02,.08,.70,.68),(4.86,.10,.65,.62),
                   (5.46,.1,.31,.51),(5.94,.1,.30,.34)],
         "forest", "german_bottom", part="hull")
    body(mesh, 0, [(5.93,.1,.30,.30),(6.12,.1,.29,.29),(6.44,.1,.21,.21),
                   (6.65,.1,.088,.083)], "dark", part="spinner")
    body(mesh, 0, [(-5.44,.1,.07,.07),(-5.22,.1,.20,.20),
                   (-5.05,.1,.32,.31),(-4.94,.1,.32,.31)], "dark", part="aft_spinner")
    body(mesh, 0, [(1.26,.68,.19,.10),(2.13,.91,.39,.39),(3.25,.99,.42,.49),
                   (3.80,.98,.40,.45),(4.30,.68,.20,.14)], "glass", part="canopy")
    # The rear engine's intake sits beneath the aft fuselage.
    body(mesh, 0, [(-4.14,-.38,.23,.09),(-3.16,-.51,.35,.17),
                   (-1.71,-.69,.44,.28),(-.99,-.75,.41,.25),(-.87,-.70,.30,.15)],
         "german_bottom")
    body(mesh, 0, [(-.98,-.76,.31,.16),(-.85,-.75,.28,.13)], "dark")
    for side in (-1, 1):
        wing(mesh, [(.27,-.23,1.96,4.14,.36),(1.24,-.20,1.89,3.83,.34),
                    (3.04,-.09,1.63,3.14,.26),(5.64,.13,1.10,1.97,.16),
                    (6.68,.22,.83,1.31,.10),(6.88,.24,.63,.86,.053)],
             side, "slate", "german_bottom", main=True)
        wing(mesh, [(.20,.17,-3.18,1.80,.148),(1.77,.24,-3.58,1.42,.110),
                    (2.60,.31,-4.09,.86,.056),(2.77,.33,-4.26,.55,.033)],
             side, "forest", "german_bottom")
        body(mesh, side*.35, [(5.30,.10,.045,.045),(5.50,.10,.045,.045)], "dark")
        for z in (4.00, 4.20, 4.40, 4.60, 4.80):
            x = side*(.701 - .051*(z - 4.02))
            body(mesh, x, [(z,.24,.042,.038),(z+.091,.24,.045,.038)], "dark")
    fin(mesh, 0, .30, [(0,-2.59,2.38,.17),(.61,-3.24,1.75,.135),
                      (1.54,-3.98,1.01,.087),(2.15,-4.38,.60,.043)],
        "slate")
    fin(mesh, 0, -.18, [(0,-3.03,1.94,.18),(-.56,-3.63,1.35,.124),
                       (-1.43,-4.29,.70,.066),(-1.88,-4.57,.38,.032)],
        "german_bottom")
    body(mesh, 0, [(6.60,0,.042,.042),(6.90,0,.042,.042)], "dark")
    return mesh


def shooting_star():
    mesh = Mesh()
    # Long nose, bubble canopy and a single jet pipe beneath the swept fin.
    body(mesh, 0, [(-4.20,0,.42,.42),(-3.84,.01,.48,.48),(-2.26,.04,.57,.60),
                   (-.65,.03,.69,.74),(.70,.04,.68,.74),(1.90,.06,.59,.63),
                   (3.15,.06,.47,.49),(4.20,.02,.36,.34),(4.60,0,.22,.21),
                   (4.96,0,.055,.06)], "aluminium", "underside", exhaust=True, part="hull")
    body(mesh, 0, [(-1.35,.59,.13,.09),(-.48,.76,.32,.26),(.45,.84,.39,.39),
                   (1.22,.81,.36,.35),(1.75,.71,.26,.23),(2.18,.59,.13,.10)], "glass", part="canopy")
    for side in (-1, 1):
        # Paired cheek intakes blend into the low wing roots.
        body(mesh, side*.61, [(-1.92,-.10,.09,.16),(-.84,-.09,.27,.39),
                              (.43,-.05,.31,.42),(1.34,-.03,.285,.37),
                              (1.55,-.03,.25,.33)], "panel", "underside", intake=True, part="engine")
        wing(mesh, [(.35,-.29,1.10,3.04,.265),(1.28,-.24,1.02,2.77,.23),
                    (3.28,-.085,.72,2.02,.16),(4.90,.04,.46,1.39,.11),
                    (5.46,.08,.28,.99,.073),(5.62,.09,.15,.69,.043)],
             side, "aluminium", "underside", main=True)
        # Streamlined wingtip tanks.
        body(mesh, side*5.61, [(-1.91,.10,.045,.045),(-1.39,.09,.16,.17),
                               (-.32,.08,.22,.235),(.62,.08,.19,.205),
                               (1.03,.08,.12,.13),(1.18,.08,.045,.05)], "panel", "underside", part="tank")
    tail(mesh, [(.015,.53,-2.91,1.64,.15),(1.45,.63,-3.39,1.16,.093),
                (2.12,.68,-3.73,.69,.046)],
         [(0,-2.04,2.30,.17),(.65,-2.86,1.65,.145),(1.94,-3.68,1.13,.073),
          (2.28,-3.94,.76,.038)], "aluminium", "underside", base=.24)
    wing_guns(mesh, [(side*x,y,4.50) for side in (-1, 1) for x,y in ((.30,-.10),(.15,-.25))], length=.32)
    return mesh


if __name__ == "__main__":
    import argparse
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--guides", type=Path, help="Write the paint, AO and UV guides here")
    models = GAME / "models"
    models.mkdir(exist_ok=True)
    aircraft_types = (
        ("P38Lightning", lightning), ("Bf109G6", messerschmitt),
        ("P51Mustang", mustang), ("P47Thunderbolt", thunderbolt),
        ("B17Fortress", fortress), ("Fw190Wurger", wurger), ("Me262Schwalbe", schwalbe),
        ("Me163Komet", komet), ("Ho229", horten), ("He162Salamander", salamander),
        ("Do335Pfeil", pfeil), ("P80ShootingStar", shooting_star),
    )
    parser.add_argument("--only", nargs="+", choices=[name for name, _ in aircraft_types],
                        help="Regenerate just the listed model stems")
    args = parser.parse_args()
    with TemporaryDirectory() as work:
        baker = Path(work) / "aircraft-ao"
        subprocess.run(["clang", "-O3", "-fblocks", Path(__file__).with_name("aircraft_ao.c"),
                        "-o", baker], check=True)
        for name, aircraft in aircraft_types:
            if not args.only or name in args.only:
                aircraft().save(models / name, args.guides, baker)
