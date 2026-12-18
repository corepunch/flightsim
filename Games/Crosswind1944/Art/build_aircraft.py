#!/usr/bin/env python3
"""Generate the campaign's original aircraft meshes in OBJ space."""

from collections import defaultdict
from math import cos, sin, tau
from pathlib import Path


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


class Mesh:
    def __init__(self):
        self.points = []
        self.faces = defaultdict(list)

    def loft(self, rings, materials):
        """Join rings of the same size, with one colour per strip or face."""
        n = len(rings[0])
        start = len(self.points)
        self.points.extend(point for ring in rings for point in ring)
        for row, (ring, following) in enumerate(zip(rings, rings[1:])):
            middle = mean(ring + following)
            for i in range(n):
                j = (i + 1) % n
                a, b = start + row*n + i, start + row*n + j
                self.face((a, b, b+n, a+n), materials(row, i), middle)
        self.face(tuple(range(start, start+n)), materials(0, 0), mean(rings[1]))
        self.face(tuple(range(len(self.points)-n, len(self.points))), materials(len(rings)-2, 0), mean(rings[-2]))

    def face(self, corners, material, inside):
        points = [self.points[i] for i in corners]
        normal = cross(sub(points[1], points[0]), sub(points[2], points[0]))
        toward = sub(mean(points), inside)
        if sum(a*b for a, b in zip(normal, toward)) < 0:
            corners = corners[::-1]
        for i in range(1, len(corners)-1):
            self.faces[material].append((corners[0], corners[i], corners[i+1]))

    def save(self, stem):
        obj = [f"mtllib {stem.name}.mtl", f"o {stem.name}", "s off"]
        obj.extend("v %.4f %.4f %.4f" % vertex for vertex in self.points)
        mtl = []
        for material, faces in self.faces.items():
            obj.append(f"usemtl {material}")
            obj.extend("f %d %d %d" % tuple(index+1 for index in face) for face in faces)
            mtl.extend((f"newmtl {material}", "Kd %.3f %.3f %.3f" % PALETTE[material], "Ks 0.1 0.1 0.1", "illum 2", ""))
        stem.with_suffix(".obj").write_text("\n".join(obj) + "\n")
        stem.with_suffix(".mtl").write_text("\n".join(mtl) + "\n")


def body(mesh, x, sections, top, under=None):
    rings = []
    for z, y, rx, ry in sections:
        rings.append([(x + rx*cos(tau*i/12), y + ry*sin(tau*i/12), z) for i in range(12)])
    mesh.loft(rings, lambda row, face: under if under and face >= 6 else top)


def wing(mesh, stations, side, top, under, bands=None):
    # Distances back from the leading edge and heights as fractions of thickness.
    foil = ((0, 0), (.09, .58), (.26, 1), (.57, .76), (1, .07), (1, -.08), (.62, -.40), (.18, -.39))
    rings = [[(side*x, y+height*thick, lead-fraction*chord) for fraction, height in foil]
             for x, y, lead, chord, thick in stations]
    mesh.loft(rings, lambda row, face: (bands or {}).get(row, top if face < 4 else under))


def fin(mesh, x, base, stations, material):
    foil = ((0, 0), (.22, 1), (.75, .48), (1, .10), (1, -.10), (.75, -.48), (.22, -1))
    rings = [[(x+width*thick, base+y, lead-fraction*chord) for fraction, width in foil]
             for y, lead, chord, thick in stations]
    mesh.loft(rings, lambda row, face: material)


def marking(mesh, origin, outline, material):
    # Just above the skin. A second face keeps markings legible on either wing.
    x, y, z = origin
    points = [(x+dx, y, z+dz) for dx, dz in outline]
    start = len(mesh.points)
    mesh.points.extend(points)
    mesh.face(tuple(range(start, len(mesh.points))), material, (x, y-0.1, z))


def insignia(mesh, x, y, z):
    marking(mesh, (x, y, z), [(.48*cos(tau*i/12), .48*sin(tau*i/12)) for i in range(12)], "blue")
    marking(mesh, (x, y + .002, z), [(r*sin(tau*i/10), r*cos(tau*i/10))
                                    for i in range(10) for r in [.43 if i % 2 == 0 else .19]], "light")


def lightning():
    mesh = Mesh()
    body(mesh, 0, [(-3.04,-.15,.06,.06),(-2.2,-.10,.35,.28),(-.7,-.02,.64,.59),
                  (.72,.09,.68,.59),(2.07,.03,.60,.53),(3.75,.05,.43,.34),(4.55,.09,.21,.19),
                  (4.72,.09,.09,.08)], "aluminium", "underside")
    body(mesh, 0, [(-1.9,.26,.12,.07),(-.82,.52,.33,.23),(.36,.65,.38,.35),
                  (1.45,.62,.34,.30),(2.12,.42,.18,.13)], "glass")
    for side in (-1, 1):
        x = side*2.58
        body(mesh, x, [(-5.65,-.04,.095,.10),(-4.75,-.03,.22,.21),(-3.21,-.07,.31,.29),
                       (-1.9,-.08,.40,.39),(-.43,-.03,.54,.52),(1.6,.02,.56,.63),
                       (3.03,-.01,.46,.54),(3.58,-.01,.40,.42)], "aluminium", "underside")
        body(mesh, x, [(3.54,0,.40,.42),(3.80,0,.32,.32),(4.12,0,.13,.13),(4.20,0,.04,.04)], "olive")
        body(mesh, x, [(-2.37,-.31,.27,.11),(-1.83,-.37,.46,.27),(-1.24,-.34,.46,.29),
                       (-.90,-.28,.34,.21)], "panel")
        fin(mesh, x, .04, [(0,-3.47,2.25,.18),(.73,-4.03,1.56,.14),(1.47,-4.78,.86,.10),
                          (1.83,-5.00,.55,.045)], "aluminium")
        wing(mesh, [(0,-.17,1.76,3.8,.22),(2.71,-.10,1.88,3.64,.26),(3.15,-.076,1.77,3.36,.24),
                    (3.48,-.043,1.68,3.16,.22),(3.81,-.010,1.62,2.98,.20),(4.13,.027,1.55,2.80,.18),
                    (4.44,.061,1.51,2.65,.17),(4.78,.095,1.47,2.50,.157),(7.28,.37,1.15,1.57,.115),
                    (7.84,.43,.98,1.22,.08),(7.93,.44,.74,.72,.035)], side, "aluminium", "underside",
             {2:"light", 3:"dark", 4:"light", 5:"dark", 6:"light"})
        wing(mesh, [(0,.089,-4.65,1.03,.086),(2.58,.089,-4.65,1.03,.085),
                    (2.76,.10,-4.69,.86,.048)], side, "aluminium", "underside")
    insignia(mesh, 6.05, .383, .29)
    for dx, y, z in ((-.18,.16,4.52),(.18,.16,4.52),(0,.035,4.73)):
        body(mesh, dx, [(z-.18,y,.038,.038),(z+.21,y,.038,.038)], "dark")
    return mesh


def messerschmitt():
    mesh = Mesh()
    body(mesh, 0, [(-4.54,.12,.035,.038),(-3.66,.08,.19,.26),(-2.87,.06,.28,.37),
                  (-1.49,.07,.45,.57),(.14,.08,.57,.70),(1.30,.04,.58,.67),(2.33,-.01,.49,.59),
                  (3.42,-.01,.43,.51),(3.82,0,.43,.44)], "slate", "german_bottom")
    body(mesh, 0, [(3.81,0,.43,.44),(4.13,0,.34,.35),(4.43,0,.06,.06)], "dark")
    body(mesh, 0, [(-1.54,.57,.22,.11),(-.95,.68,.32,.29),(-.20,.69,.34,.33),
                  (.36,.61,.30,.23),(.70,.54,.18,.08)], "glass")
    body(mesh, 0, [(1.46,-.52,.23,.09),(2.34,-.53,.29,.16),(2.78,-.46,.21,.09)], "german_bottom")
    fin(mesh, 0, .13, [(0,-2.61,1.85,.16),(.44,-3.04,1.43,.13),(.98,-3.67,.88,.08),
                      (1.49,-4.04,.47,.03)], "slate")
    for side in (-1, 1):
        wing(mesh, [(0,-.36,1.28,2.88,.23),(.57,-.35,1.24,2.75,.23),(2.59,-.19,.97,2.03,.19),
                    (3.99,-.03,.69,1.45,.13),(4.84,.08,.48,1.03,.085),(4.97,.10,.27,.59,.046)],
             side, "forest", "german_bottom")
        wing(mesh, [(0,.23,-3.35,1.10,.12),(1.55,.31,-3.53,.73,.079),(1.72,.35,-3.72,.42,.038)],
             side, "slate", "german_bottom")
        body(mesh, side*1.52, [(-.82,-.37,.26,.06),(-.48,-.40,.32,.13),(.01,-.40,.32,.13),
                              (.16,-.35,.27,.06)], "german_bottom")
        body(mesh, side*.16, [(3.30,.27,.032,.032),(3.71,.27,.032,.032)], "dark")
        marking(mesh, (side*4.09, .104, .03), [(-.34,-.071),(.34,-.071),(.34,.071),(-.34,.071)], "light")
        marking(mesh, (side*4.09, .106, .03), [(-.07,-.32),(.07,-.32),(.07,.32),(-.07,.32)], "light")
    return mesh


def tail(mesh, stations, vertical, top, under, base=0.1):
    for side in (-1, 1):
        wing(mesh, stations, side, top, under)
    fin(mesh, 0, base, vertical, top)


def wing_guns(mesh, points):
    for x, y, z in points:
        body(mesh, x, [(z - .17, y, .036, .036), (z, y, .036, .036)], "dark")


def mustang():
    mesh = Mesh()
    body(mesh, 0, [(-4.76,.10,.045,.055),(-3.90,.09,.19,.28),(-2.51,.02,.34,.45),
                   (-1.10,0,.49,.63),(.65,0,.58,.67),(2.09,.04,.48,.56),
                   (3.60,.07,.45,.48),(4.20,.12,.40,.41),(4.61,.12,.055,.055)], "aluminium", "underside")
    body(mesh, 0, [(-2.25,.44,.10,.06),(-1.43,.57,.30,.15),(-.54,.71,.37,.31),
                   (.47,.74,.34,.31),(1.06,.59,.22,.115)], "glass")
    body(mesh, 0, [(-3.00,-.37,.14,.08),(-2.40,-.44,.32,.14),(-1.17,-.55,.39,.24),(-.34,-.53,.29,.16)], "panel")
    for side in (-1, 1):
        wing(mesh, [(0,-.24,1.30,3.20,.22),(1.48,-.17,1.26,2.77,.23),(2.80,-.08,1.06,2.22,.19),
                    (4.72,.10,.69,1.28,.11),(5.49,.18,.38,.72,.045)], side, "aluminium", "underside")
    tail(mesh, [(0,.18,-3.08,1.28,.12),(1.50,.24,-3.35,.90,.09),(1.91,.27,-3.57,.51,.04)],
         [(0,-2.62,1.71,.16),(.60,-3.34,1.34,.14),(1.30,-3.80,.91,.086),(1.68,-4.05,.51,.037)],
         "aluminium", "underside")
    insignia(mesh, -3.50, .119, -.04)
    wing_guns(mesh, [(side*x, -.13, z) for side in (-1, 1) for x, z in [(1.92,1.34),(2.19,1.29)]])
    return mesh


def thunderbolt():
    mesh = Mesh()
    body(mesh, 0, [(-5.45,.12,.04,.05),(-4.53,.08,.23,.33),(-3.16,0,.42,.64),
                   (-1.34,-.02,.66,.85),(.66,0,.71,.79),(2.11,.02,.68,.77),
                   (3.40,.01,.68,.72),(4.05,.02,.59,.62)], "olive", "underside")
    body(mesh, 0, [(3.94,.04,.60,.63),(4.19,.04,.51,.54),(4.27,.04,.11,.11)], "dark")
    body(mesh, 0, [(-2.26,.59,.14,.08),(-1.40,.72,.37,.22),(-.51,.83,.44,.36),
                   (.58,.80,.36,.33),(1.09,.64,.20,.14)], "glass")
    for side in (-1, 1):
        wing(mesh, [(0,-.38,1.50,3.59,.30),(1.45,-.27,1.42,3.40,.29),
                    (3.05,-.13,1.20,2.75,.24),(5.22,.08,.89,1.86,.16),
                    (5.99,.23,.56,1.20,.09),(6.21,.28,.24,.63,.039)], side, "olive", "underside")
    tail(mesh, [(0,.22,-3.90,1.52,.17),(1.63,.32,-4.18,1.03,.095),(2.08,.40,-4.42,.51,.05)],
         [(0,-2.96,2.29,.21),(.74,-3.82,1.80,.15),(1.60,-4.46,1.03,.085),(2.04,-4.70,.57,.045)],
         "olive", "underside")
    insignia(mesh, -4.11, .143, .01)
    wing_guns(mesh, [(side*x,-.23,z) for side in (-1,1) for x,z in [(2.13,1.43),(2.44,1.39)]])
    return mesh


def fortress():
    mesh = Mesh()
    body(mesh, 0, [(-11.48,.15,.07,.07),(-9.51,.09,.37,.49),(-6.48,.1,.76,.93),
                   (-3.81,.08,1.07,1.28),(1.89,.12,1.18,1.28),(6.31,.10,1.11,1.12),
                   (8.95,-.01,.92,.82),(10.46,-.08,.63,.57),(11.09,-.13,.14,.15)], "aluminium", "underside")
    body(mesh, 0, [(3.63,.95,.20,.10),(4.83,1.13,.67,.40),(6.34,1.15,.62,.34),(7.22,.96,.28,.12)], "glass")
    body(mesh, 0, [(9.29,-.05,.81,.62),(10.48,-.11,.57,.52),(11.27,-.11,.18,.18),(11.43,-.11,.06,.065)], "glass")
    body(mesh, 0, [(1.68,1.27,.42,.12),(2.34,1.50,.52,.33),(2.79,1.44,.41,.21)], "panel")
    body(mesh, 0, [(-4.60,-.98,.20,.18),(-4.0,-1.16,.52,.40),(-3.47,-1.10,.38,.30)], "panel")
    for side in (-1, 1):
        wing(mesh, [(0,-.17,3.50,7.97,.59),(4.48,-.04,3.12,6.51,.55),
                    (8.70,.18,2.59,4.81,.42),(13.28,.60,1.53,2.75,.25),
                    (15.83,.87,.67,1.24,.088)], side, "aluminium", "underside")
        for span, y, nose in ((4.35,.20,4.99),(8.50,.32,4.23)):
            body(mesh, side*span, [(nose-6.2,y,.21,.23),(nose-4.9,y,.45,.47),
                 (nose-3.1,y,.67,.66),(nose-1.42,y,.72,.71),(nose-.21,y,.70,.68),
                 (nose,y,.13,.13)], "aluminium", "underside")
    tail(mesh, [(0,.42,-7.12,3.72,.30),(3.92,.62,-7.78,2.29,.20),(6.02,.88,-8.71,1.09,.08)],
         [(0,-4.95,6.31,.42),(1.45,-7.33,4.18,.32),(3.20,-8.72,2.70,.23),
          (4.52,-9.62,1.52,.105),(4.89,-9.99,1.06,.068)], "aluminium", "underside")
    insignia(mesh, 11.57, .820, -.28)
    return mesh


def german_cross(mesh, x, y, z):
    marking(mesh, (x, y, z), [(-.36,-.09),(.36,-.09),(.36,.09),(-.36,.09)], "light")
    marking(mesh, (x, y + .003, z), [(-.09,-.36),(.09,-.36),(.09,.36),(-.09,.36)], "light")


def wurger():
    mesh = Mesh()
    body(mesh, 0, [(-4.54,.15,.05,.05),(-3.75,.10,.20,.27),(-2.20,.01,.39,.49),
                   (-.48,0,.61,.72),(1.18,.05,.65,.76),(2.41,.04,.62,.64),(3.66,.08,.61,.62)], "slate", "german_bottom")
    body(mesh, 0, [(3.60,.08,.61,.62),(3.84,.08,.56,.58),(4.19,.08,.08,.08)], "dark")
    body(mesh, 0, [(-2.06,.49,.16,.07),(-1.31,.66,.29,.21),(-.33,.75,.34,.37),
                   (.54,.66,.31,.25),(1.04,.52,.15,.093)], "glass")
    for side in (-1, 1):
        wing(mesh, [(0,-.30,1.30,3.07,.27),(1.20,-.26,1.24,2.78,.24),(2.48,-.15,1.11,2.19,.20),
                    (4.25,.03,.77,1.43,.105),(5.21,.13,.42,.75,.055)], side, "forest", "german_bottom")
        german_cross(mesh, side*3.71, .155, .07)
    tail(mesh, [(0,.19,-3.15,1.45,.11),(1.53,.28,-3.42,.94,.077),(1.83,.34,-3.59,.59,.04)],
         [(0,-2.31,2.12,.18),(.69,-3.18,1.57,.13),(1.39,-3.69,.99,.085),(1.77,-4.07,.45,.04)],
         "slate", "german_bottom")
    wing_guns(mesh, [(side*1.52,-.23,1.37) for side in (-1,1)])
    return mesh


def schwalbe():
    mesh = Mesh()
    body(mesh, 0, [(-5.55,.32,.04,.06),(-4.20,.16,.25,.35),(-2.69,.01,.42,.49),
                   (-.94,.02,.62,.68),(1.08,.03,.68,.68),(2.81,.04,.61,.54),
                   (4.22,.01,.47,.40),(5.14,0,.23,.25),(5.45,0,.05,.07)], "forest", "german_bottom")
    body(mesh, 0, [(-1.89,.52,.13,.073),(-.87,.63,.33,.23),(.22,.74,.36,.34),
                   (1.21,.64,.27,.25),(1.88,.49,.12,.08)], "glass")
    for side in (-1, 1):
        wing(mesh, [(0,-.24,1.67,3.48,.28),(2.01,-.21,1.48,3.06,.26),(3.36,-.16,.97,2.51,.19),
                    (5.35,-.03,.29,1.49,.114),(6.24,.08,-.21,.79,.055)], side, "slate", "german_bottom")
        x = side*2.50
        body(mesh, x, [(-2.51,-.42,.31,.30),(-1.98,-.40,.43,.42),(-1.05,-.38,.54,.52),
                       (.18,-.34,.56,.55),(1.47,-.31,.48,.48),(2.05,-.33,.38,.39)], "slate", "german_bottom")
        body(mesh, x, [(-2.54,-.42,.27,.26),(-2.52,-.42,.283,.273)], "dark")
        body(mesh, x, [(2.05,-.33,.31,.32),(2.07,-.33,.32,.33)], "dark")
        german_cross(mesh, side*4.77, .077, -.42)
    tail(mesh, [(0,.47,-3.53,1.78,.136),(1.67,.54,-3.91,1.20,.101),(2.33,.61,-4.37,.58,.045)],
         [(0,-2.97,2.44,.17),(.84,-3.83,1.81,.155),(1.74,-4.47,1.29,.103),(2.08,-4.94,.62,.044)],
         "forest", "german_bottom", base=.30)
    wing_guns(mesh, [(side*.16,.07,5.27) for side in (-1,1)])
    return mesh


if __name__ == "__main__":
    models = GAME / "Models"
    models.mkdir(exist_ok=True)
    for name, aircraft in (("P38Lightning", lightning), ("Bf109G6", messerschmitt),
                           ("P51Mustang", mustang), ("P47Thunderbolt", thunderbolt),
                           ("B17Fortress", fortress), ("Fw190Wurger", wurger), ("Me262Schwalbe", schwalbe)):
        aircraft().save(models / name)
