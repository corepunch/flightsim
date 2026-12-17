"""Editable half-box experiment. All points are in finished vehicle metres."""
import math

from .circles import segments
from .layout import ARCH_RADIUS, RADIUS, WHEEL_Z
from .vectors import add, bilinear, cross, lerp, scale, sub, unit


def edges(loop):
    return zip(loop, loop[1:] + loop[:1])


class HalfBox:
    """Named polygon loops share points by value. Leave X=0 open until mirror."""

    def __init__(self, width, nose, tail, floor, belt):
        base = [(width, floor, nose), (0, floor, nose), (0, floor, tail), (width, floor, tail)]
        self.faces = {"floor": base[::-1], "top": base}
        self.extrude("top", [(x, belt, z) for x, _, z in base], ["front", None, "rear", "side"])

    def extrude(self, name, cap, walls):
        loop = self.faces[name]
        if not len(loop) == len(cap) == len(walls):
            raise ValueError(f"{name} needs one point and wall per edge")
        for wall, (a, b), (p, q) in zip(walls, edges(loop), edges(cap)):
            if wall is not None:
                self.faces[wall] = [b, q, p, a]
        self.faces[name] = cap

    def replace_edge(self, start, end, points):
        for loop in self.faces.values():
            for i, edge in enumerate(edges(loop)):
                if edge == (start, end):
                    loop[i+1:i+1] = points
                    return
        raise ValueError(f"Missing edge {start} to {end}")

    def cut(self, name, stations, names):
        """Cut across a quad. Each pair sets the lower and upper Z of one post."""
        if len(names) != len(stations) + 1:
            raise ValueError(f"{name} needs one label per strip")
        a, b, c, d = self.faces.pop(name)

        def at(p, q, z):
            return lerp(p, q, (z-p[2]) / (q[2]-p[2]))

        cuts = [(at(a, d, z), at(b, c, top)) for z, top in stations]
        # Insert the same vertices into adjacent faces, including long n-gons.
        self.replace_edge(a, d, [p for p, _ in cuts])
        if b[0] or c[0]:
            self.replace_edge(c, b, [q for _, q in reversed(cuts)])
        for label, (p, q), (r, s) in zip(names, [(a, b)] + cuts, cuts + [(d, c)]):
            self.faces[label] = [p, q, s, r]

    def inset(self, name, height, margin, depth):
        """Inset and recess a quad, keeping the centre of a full-width pane open."""
        face = self.faces[name]
        normal = unit(cross(sub(face[1], face[0]), sub(face[3], face[0])))
        rim = [None if a[0] == b[0] == 0 else f"{name}.rim{i}"
               for i, (a, b) in enumerate(edges(face))]
        left = 0 if rim[0] is None else margin
        right = 1 if rim[2] is None else 1-margin
        cap = [add(bilinear(face, u, v), scale(normal, -depth))
               for v in (left, right) for u in (height, 1-height)]
        self.extrude(name, [cap[0], cap[1], cap[3], cap[2]], rim)

    def crown(self, name, along, across, drops=(0, 0)):
        """Arch the shared edges and centre line. Keep any existing pillar cuts."""
        a, b, c, d, *posts = self.faces.pop(name)
        rail = [a, *reversed(posts), d]
        span = d[2] - a[2]
        middle = (a[2] + d[2]) / 2
        if all(abs(p[2]-middle) > .08*span for p in rail):
            i = next(i for i, p in enumerate(rail) if p[2] > middle)
            p, q = rail[i-1:i+1]
            point = lerp(p, q, (middle-p[2]) / (q[2]-p[2]))
            self.replace_edge(p, q, [point])
            rail.insert(i, point)

        moved, rows = {}, []
        for x, y, z in rail:
            t = (z-a[2]) / span
            rise = min(along, .05*span) * 4*t*(1-t)
            level = y + rise - drops[0]*(1-t) - drops[1]*t
            row = [(u*x, level + across*(1-u*u), z) for u in (1, .65, 0)]
            moved[x, y, z] = row[0]
            rows.append(row)
        moved[b], moved[c] = rows[0][-1], rows[-1][-1]
        self.replace_edge(b, a, [rows[0][1]])
        self.replace_edge(d, c, [rows[-1][1]])
        for loop in self.faces.values():
            loop[:] = [moved.get(p, p) for p in loop]
        for i, (start, end) in enumerate(zip(rows, rows[1:])):
            for j in (0, 1):
                self.faces[f"{name}.{i}.{j}"] = [start[j], start[j+1], end[j+1], end[j]]

    def wheel_well(self, name, axle, radius, inside, steps):
        """Replace one shared rocker edge with a round lip and a floor notch."""
        x, floor, _ = self.faces["side"][0]
        a, b = next((a, b) for a, b in edges(self.faces["floor"])
                    if a[0] == b[0] == x and a[2] < axle < b[2])
        r = radius * ARCH_RADIUS / RADIUS
        start, end = (x, floor, axle-r), (x, floor, axle+r)
        lip = [start]
        for i in range(steps+1):
            t = math.pi * i / steps
            lip.append((x, radius + r*math.sin(t), axle - r*math.cos(t)))
        lip.append(end)
        liner = [(inside, y, z) for _, y, z in lip]
        self.replace_edge(b, a, lip[::-1])
        self.replace_edge(a, b, [start, liner[0], liner[-1], end])
        self.faces[name] = lip
        self.extrude(name, liner, [f"{name}.{i}" for i in range(len(lip)-1)] + [None])

    def mirror(self):
        """Index the seam once and reverse the reflected face winding."""
        indices, faces = {}, {}
        for name, loop in self.faces.items():
            for side in (1, -1):
                faces[name, side] = [indices.setdefault((side*x, y, z), len(indices))
                                     for x, y, z in loop[::side]]
        return list(indices), faces


def car(style, distant=False):
    """Cut out the cabin, pull up its roof and split the sides at the pillars."""
    z = style.longitudinal
    front, rear = map(z, (style.cuts[0], style.rear))
    nose, tail = z(WHEEL_Z[0]) - style.overhang, z(WHEEL_Z[1]) + style.overhang
    floor, belt = (style.fit((0, y, style.cuts[0]))[1] for y in (.262, .965))
    body = HalfBox(style.width/2, nose, tail, floor, belt)
    body.cut("top", [(front, front), (rear, rear)], ["hood", "roof", "deck"])
    a, b = map(style.fit, style.roof_ends())
    body.extrude("roof", [a, (0, *a[1:]), (0, *b[1:]), b],
                 ["windshield", None, "backlight", "cabin"])

    posts, windows = [], ["frontDoor"]
    if style.doors == 4:
        joint = z(style.cuts[1])
        posts.append((joint, joint))
        windows.append("rearDoor")
    if style.cuts[-1] < style.rear:
        sedan = style.body == "sedan" and style.doors == 4
        posts.append((z(style.cuts[-1]), z(style.sedan_post_start() if sedan else style.cuts[-1])))
        windows.append("pillar" if sedan or style.cargo else "quarter")
    body.cut("cabin", posts, windows)
    for name in ["windshield", "backlight", *windows]:
        if name != "pillar":
            body.inset(name, .09, .055, 0 if distant else .013)
            body.faces["glass." + name] = body.faces.pop(name)

    body.crown("hood", .030, .018, drops=(.073, 0))
    body.crown("roof", .040, .028)
    body.crown("deck", .024, .018, drops=(0, min(.045, .12*(tail-rear))))

    steps = segments(style.tire_radius * ARCH_RADIUS / RADIUS, distant) // 2
    centers, width = style.wheels()
    for name, (track, radius, axle) in zip(("frontWell", "rearWell"), centers[1::2]):
        body.wheel_well(name, axle, radius, track - width/2 - .025, steps)
    return body.mirror()


def triangles(points):
    """Clip ears in the dominant plane. A fan would fill the wheel arches."""
    normal = (0, 0, 0)
    for p, q in edges(points):
        normal = add(normal, cross(p, q))
    axis = max(range(3), key=lambda i: abs(normal[i]))
    u, v = (axis+1) % 3, (axis+2) % 3
    if normal[axis] < 0:
        u, v = v, u

    def turn(i, j, k):
        a, b, c = points[i], points[j], points[k]
        return (b[u]-a[u])*(c[v]-a[v]) - (c[u]-a[u])*(b[v]-a[v])

    loop = list(range(len(points)))
    while len(loop) >= 3:
        for index, j in enumerate(loop):
            i, k = loop[index-1], loop[(index+1) % len(loop)]
            if turn(i, j, k) <= 1e-10:
                continue
            if any(min(turn(i, j, p), turn(j, k, p), turn(k, i, p)) >= -1e-10
                   for p in loop if p not in (i, j, k)):
                continue
            yield i, j, k
            loop.pop(index)
            break
        else:
            raise ValueError(f"Cannot triangulate polygon at {points[loop[0]]}")
