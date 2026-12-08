#!/usr/bin/env python3
"""Build the original low-poly aircraft meshes for the Falaise prototype."""

from collections import defaultdict
from math import cos, sin, tau
from pathlib import Path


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


if __name__ == "__main__":
    directory = Path(__file__).resolve().parents[1] / "Models"
    directory.mkdir(exist_ok=True)
    lightning().save(directory / "P38Lightning")
    messerschmitt().save(directory / "Bf109G6")
