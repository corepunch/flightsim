"""Mirrored vehicle body. All points are in finished vehicle metres."""
import math

from .circles import segments
from .layout import ARCH_RADIUS, RADIUS, WHEEL_Z
from .vectors import add, along, cross, dot, lerp, scale, sub, unit


REAR_POST = .094


def edges(loop):
    return zip(loop, loop[1:] + loop[:1])


def belt_lift(style):
    return .135 if style.body == "jeep" else 0


def inset_loop(loop, width, depth):
    """Inset a closed polygon by a constant distance in its local surface."""
    normal = (0, 0, 0)
    for a, b in edges(loop):
        normal = add(normal, cross(a, b))
    normal = unit(normal)
    inward = [unit(cross(normal, sub(b, a))) for a, b in edges(loop)]
    cap = []
    for i, point in enumerate(loop):
        a, b = inward[i-1], inward[i]
        offset = scale(add(a, b), width/(1+dot(a, b)))
        cap.append(add(point, sub(offset, scale(normal, depth))))
    return cap


class HalfBox:
    """Named polygon loops share points by value. Leave X=0 open until mirror."""

    def __init__(self, width, nose, tail, floor, belt, distant, tuck=.066):
        self.distant = distant
        base = [(width, floor, nose), (0, floor, nose), (0, floor, tail), (width, floor, tail)]
        self.faces = {"floor": base[::-1], "top": base}
        self.extrude("top", [(max(0, x-tuck), belt, z) for x, _, z in base], ["front", None, "rear", "side"])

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

    def cut_pillar(self, header, sill, width):
        """Reserve painted metal at the outboard edge before fitting the seal."""
        rear = header[0][0] != 0
        i, j = (0, 1) if rear else (-1, -2)

        def cut(row, reverse):
            outer, inner = row[i], row[j]
            span = outer[0]-inner[0]
            # The near crown already has a station on the rear post.
            if math.isclose(span, width):
                row.pop(i)
            else:
                row[i] = lerp(outer, inner, width/span)
                start, end = (inner, outer) if reverse else (outer, inner)
                self.replace_edge(start, end, [row[i]])
            return outer

        head = cut(header, rear)
        foot = cut(sill, not rear)
        if rear:
            self.faces["rearPillar"] = [foot, head, header[i], sill[i]]
        else:
            self.faces["aPillar"] = [sill[i], header[i], head, foot]

    def inset(self, name, cap, *, top_gap, base_gap, margin=.055, bevel=0, sill_count=2,
              rim=None, pillar_width=0, sill_bevel=0):
        """Follow both crowned edges, leaving the mirror seam open."""
        # Crown inserts its extra samples between the two posts. The sill
        # runs backwards round the loop, ending at the first corner.
        loop = self.faces.pop(name)
        rim = rim or name
        split = len(loop)-sill_count+1
        header = loop[1:split]
        sill = [loop[0], *loop[split:][::-1]]
        if pillar_width:
            self.cut_pillar(header, sill, pillar_width)
        a, b, c, d = sill[0], header[0], header[-1], sill[-1]
        normal = unit(cross(sub(b, a), sub(d, a)))
        # Both halves share the same centre line through the recessed glass.
        if a[0] == 0 or d[0] == 0:
            normal = unit((0, normal[1], normal[2]))
        recess = scale(normal, 0 if self.distant else -.009)
        left = 0 if a[0] == 0 else margin
        right = 1 if d[0] == 0 else 1-margin

        def fit(edge, opposite, gap):
            # Keep each interior sample on its roof station. Trim the ends
            # along their own segments, so the frame follows the rolled lip.
            axis = 0 if sill_count > 2 else 2
            start = edge[0][axis]
            span = edge[-1][axis] - start
            inner = []
            for i, p in enumerate(edge):
                t = (p[axis]-start)/span
                if i == 0 or i == len(edge)-1:
                    q = edge[1] if i == 0 else edge[-2]
                    target = left if i == 0 else right
                    p = lerp(p, q, (target-t)*span/(q[axis]-p[axis]))
                    t = target
                q = lerp(opposite[0], opposite[-1], t)
                inner.append(add(lerp(p, q, gap/abs(q[1]-p[1])), recess))
            return inner

        top = fit(header, sill, top_gap)
        base = fit(sill, header, base_gap)
        corners = [[], []]
        # Clip only the outside corners of the inset. Intermediate roof
        # samples and the uncut centre of a mirrored pane stay in place.
        for i, j, post in ((0, 1, b), (-1, -2, c)):
            tip, neighbor = top[i], top[j]
            if bevel and post[0] and not self.distant:
                run = min(bevel, .28*math.dist(tip, neighbor))
                upper = along(tip, neighbor, run)
                lower = along(tip, base[i], run)
                top[i] = upper
                self.faces[f"{rim}.corner{i}"] = ([post, upper, lower] if i == 0
                                                    else [post, lower, upper])
                corners[i] = [lower]
        # Shorten the lower corner against the rear post before applying
        # the rubber surround. The seal follows the clipped edge as well.
        heel = []
        if sill_bevel and not self.distant:
            tip = base[-1]
            post = (corners[-1] or top)[-1]
            run = min(sill_bevel, .25*math.dist(tip, post), .25*math.dist(tip, base[-2]))
            heel = [along(tip, post, run)]
            base[-1] = along(tip, base[-2], run)
            self.faces[rim+".heel"] = [d, base[-1], heel[0]]
        if left:
            self.faces[rim+".rim0"] = [b, (corners[0] or top)[0], base[0], a]
        if right < 1:
            self.faces[rim+".rim2"] = [d, (heel or base)[-1], (corners[-1] or top)[-1], c]
        for label, outer, inner in (("rim1", header, top), ("rim3", sill[::-1], base[::-1])):
            for i in range(len(outer)-1):
                self.faces[f"{rim}.{label}.{i}"] = [outer[i], outer[i+1], inner[i+1], inner[i]]
        if a[0] == 0 or d[0] == 0:
            self.curve_glass(cap, top, base, normal)
        else:
            self.faces[cap] = corners[0] + top + corners[1] + heel + base[::-1]

    def curve_glass(self, cap, top, base, normal):
        """Join corresponding crown samples. Bow the middle row out from the posts."""
        mid = [lerp(p, q, .5) for p, q in zip(top, base)]
        width = max(mid[0][0], mid[-1][0])
        mid = [add(p, scale(normal, .036*(1-(p[0]/width)**2))) for p in mid]
        # Split the jamb at the same vertex so the seal remains welded.
        if top[0][0]:
            self.replace_edge(top[0], base[0], [mid[0]])
        else:
            self.replace_edge(base[-1], top[-1], [mid[-1]])
        rows = [top, mid, base]
        for i, (a, b) in enumerate(zip(rows, rows[1:])):
            for j in range(len(a)-1):
                self.faces[f"{cap}.{i}.{j}"] = [a[j], a[j+1], b[j+1], b[j]]

    def trim(self, name, rim, width, depth):
        """Inset a closed pane by a constant distance in its local surface."""
        loop = self.faces[name]
        cap = inset_loop(loop, width, depth)
        self.extrude(name, cap, [f"{rim}.{i}" for i in range(len(loop))])

    def crown(self, name, along, across, drops=(0, 0), bows=(0, 0)):
        """Arch the shared edges and centre line. Keep any existing pillar cuts."""
        a, b, c, d, *posts = self.faces.pop(name)
        rail = [a, *reversed(posts), d]
        span = d[2] - a[2]
        cuts = (.5,) if self.distant or name == "deck" or span < .36 else (.12, .5, .88)
        for t in cuts:
            middle = a[2] + span*t
            if any(abs(p[2]-middle) < .07*span for p in rail):
                continue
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
            if self.distant:
                fractions = (1, .65, 0)
            elif (name == "roof" and t == 1) or (name == "deck" and t == 0):
                fractions = (1, 1-REAR_POST/x, .50, 0)
            elif name != "roof":
                fractions = (1, .70, .38, 0)
            elif t == 0:
                # Leave room for the pillar and seal before the first glass cell.
                fractions = (1, .78, .46, 0)
            else:
                fractions = (1, .90, .57, 0)
            roll = .023 if name == "roof" else 0
            bow = (1-t)*bows[0] + t*bows[1]
            row = [(u*x, level + across*(1-u*u) + roll*(1-u**16), z + bow*(1-u*u))
                   for u in fractions]
            moved[x, y, z] = row[0]
            rows.append(row)
        moved[b], moved[c] = rows[0][-1], rows[-1][-1]
        self.replace_edge(b, a, rows[0][-2:0:-1])
        self.replace_edge(d, c, rows[-1][1:-1])
        for loop in self.faces.values():
            loop[:] = [moved.get(p, p) for p in loop]
        for i, (start, end) in enumerate(zip(rows, rows[1:])):
            for j in range(len(start)-1):
                self.faces[f"{name}.{i}.{j}"] = [start[j], start[j+1], end[j+1], end[j]]

        return len(rows[0])

    def bevel_body(self, style):
        """Sweep the shoulder and bumper profiles around both ends of the box."""
        side = self.faces.pop("side")
        floor = side[0][1]
        width = side[0][0]
        rail = side[1:-1]
        nose, tail = rail[0][2], rail[-1][2]
        # Stop the bumper returns short of even the shortest overhang's arch.
        # Leave enough straight rail under a steep backlight for its inset.
        run = min(.235, style.overhang - style.tire_radius*ARCH_RADIUS/RADIUS - .055,
                  1.8*(tail-style.longitudinal(style.rear)))
        fascia = .67
        for end, sign in ((nose, -1), (tail, 1)):
            if sign < 0:
                corners = (fascia, 1) if self.distant else (.13, fascia, 1)
            else:
                corners = (1,) if self.distant else (.52, 1)
            for u in corners:
                z = end - sign*run*u
                if any(abs(p[2]-z) < .006 for p in rail):
                    continue
                i = next(i for i, p in enumerate(rail) if p[2] > z)
                a, b = rail[i-1:i+1]
                point = lerp(a, b, (z-a[2])/(b[2]-a[2]))
                self.replace_edge(b, a, [point])
                rail.insert(i, point)

        def distance(z):
            return max(0, min(z-nose, tail-z))

        def corner(p, inset=0):
            x, y, z = p
            x *= width/(width-.066)
            t = max(0, 1-distance(z)/run)
            return (x*(1-(inset+.155*t**3)/width), y, z)

        ends = [self.faces.pop(key)[1:-1] for key in ("front", "rear")]
        perimeter = ends[0][:-1] + rail + ends[1][1:]
        moved = {p: corner(p, .066) for p in perimeter}
        # Tuck the pillars in with the belt, preserving the shared cowl edge.
        for loop in self.faces.values():
            loop[:] = [moved.get(p, p) for p in loop]

        # Register the grille, both bumper blades and the rubbing strip to
        # one height. The tall cab keeps the strip below the wheel crowns.
        grille = ends[0][0][1] - .064 - style.headlamp_height
        cap = min(grille-.012, floor+.385+belt_lift(style))
        lower = max(floor+.045, cap-.225)
        middle = (cap+lower)/2
        self.band = (middle-style.molding_width/2, middle+style.molding_width/2)

        def column(p):
            x, y, z = corner(p)
            t = max(0, 1-distance(p[2])/run)
            sign = -1 if z < 0 else 1
            def offset(h, tuck, reach=0):
                return (x-tuck*x/width, h, z+sign*reach)
            shoulder = [offset(y-.073, 0)]
            if not self.distant:
                shoulder += [offset(y-.027, .021)]
            shoulder.append(moved[p])
            if distance(p[2]) > run+.006:
                return shoulder
            # The blade projects forward, wraps around the bend and dies
            # into the flank. The valance tucks in below it.
            depth = style.bumper_depth + .072
            lo, hi = self.band
            profile = [(floor, .086, -.035), (lower, .004, .81*depth),
                       (lo, -.022, depth), (hi, -.022, depth),
                       (cap-.026, -.012, depth-.024), (cap, .018, 0)]
            if self.distant:
                profile.pop(-2)
            return [offset(h, tuck*t, reach*t*(2-t)) for h, tuck, reach in profile] + shoulder

        columns = [column(p) for p in perimeter]
        start = max(i for i, p in enumerate(perimeter) if p[2] <= nose+run+.006)
        stop = min(i for i, p in enumerate(perimeter) if p[2] >= tail-run-.006)
        n = 2 if self.distant else 3
        self.faces["side"] = columns[start][:1-n] + [c[0] for c in columns[start+1:stop]] + columns[stop][:1-n][::-1]
        self.faces["floor"] = [c[0] for c in columns[:start+1]+columns[stop:]]
        for i, (a, b) in enumerate(zip(columns, columns[1:])):
            if start <= i < stop:
                a, b = a[-n:], b[-n:]
                name = "side"
            else:
                name = "front" if i < start else "rear"
            for j in range(len(a)-1):
                key = name
                if name != "side" and j == 2:
                    key = "molding"
                elif name != "side" and j < (4 if self.distant else 5):
                    key += "Bumper"
                elif nose+fascia*run-.006 <= perimeter[i][2] and i < len(perimeter)-len(ends[1]):
                    # The front atlas wraps around the forward-facing bend.
                    key = "side"
                self.faces[f"{key}.{i}.{j}"] = [a[j], a[j+1], b[j+1], b[j]]

    def wheel_well(self, name, axle, radius, inside, steps, *, opening=None, flare=True):
        """Replace one shared rocker edge with a round lip and a floor notch."""
        x, floor, _ = self.faces["side"][0]
        a, b = next((a, b) for a, b in edges(self.faces["floor"])
                    if a[0] == b[0] == x and a[2] < axle < b[2])
        r = opening or radius * ARCH_RADIUS / RADIUS
        start, end = (x, floor, axle-r), (x, floor, axle+r)
        lip = [start]
        for i in range(steps+1):
            t = math.pi * i / steps
            lip.append((x, radius + r*math.sin(t), axle - r*math.cos(t)))
        lip.append(end)
        liner = [(inside, y, z) for _, y, z in lip]
        outer = lip
        feet = [start, liner[0], liner[-1], end]
        if flare and not self.distant:
            for j, (dr, dx) in enumerate(((.017, .014), (.046, 0))):
                ring = [(x+dx, floor if y == floor else radius+(y-radius)*(1+dr/r),
                         axle+(z-axle)*(1+dr/r)) for _, y, z in lip]
                # Keep the rocker endpoints on its straight bottom edge.
                for i in (0, -1):
                    ring[i] = (x, floor, ring[i][2])
                for i in range(len(ring)-1):
                    self.faces[f"lip.{name}.{j}.{i}"] = [outer[i+1], outer[i], ring[i], ring[i+1]]
                feet = [ring[0], *feet, ring[-1]]
                outer = ring
        self.replace_edge(b, a, outer[::-1])
        self.replace_edge(a, b, feet)
        self.faces[name] = lip
        self.extrude(name, liner, [f"{name}.{i}" for i in range(len(lip)-1)] + [None])

    def molding(self):
        """Continue the bumper rubber across the three stretches of solid flank."""
        side = self.faces.pop("side")
        for row, height in zip(("rocker", "molding"), self.band):
            # Insert the same cuts in the lip polygons beside the openings.
            loop = []
            for a, b in edges(side):
                loop.append(a)
                if min(a[1], b[1]) < height < max(a[1], b[1]):
                    x, _, z = lerp(a, b, (height-a[1])/(b[1]-a[1]))
                    point = (x, height, z)
                    self.replace_edge(b, a, [point])
                    loop.append(point)
            crossings = sorted((p for p in loop if p[1] == height), key=lambda p: p[2])
            for i, (start, end) in enumerate(zip(crossings[::2], crossings[1::2])):
                # Rotate to the forward cut. The arc back to it bounds the
                # lower panel, leaving a straight edge in the upper panel.
                j = loop.index(start)
                loop = loop[j:] + loop[:j]
                k = loop.index(end)
                self.faces[f"{row}.side.{i}"] = [start] + loop[k:]
                loop = loop[:k+1]
            side = loop
        self.faces["side"] = side

    def split(self, name, axis, station, before):
        """Divide a panel across two edges, sharing both cuts with its neighbours."""
        loop = self.faces.pop(name)
        station = next((p[axis] for p in loop if math.isclose(p[axis], station)), station)
        low, high = [], []
        for a, b in edges(loop):
            if a[axis] <= station:
                low.append(a)
            if a[axis] >= station:
                high.append(a)
            if min(a[axis], b[axis]) < station < max(a[axis], b[axis]):
                point = list(lerp(a, b, (station-a[axis])/(b[axis]-a[axis])))
                point[axis] = station
                point = tuple(point)
                self.replace_edge(b, a, [point])
                low.append(point)
                high.append(point)
        if len(low) >= 3:
            self.faces[before] = low
        if len(high) >= 3:
            self.faces[name] = high

    def doors(self, style, floor):
        """Carry the window posts down the skin to the wheel lips and fixed sill."""
        self.split("rocker.side.1", 1, floor+.09, "rocker.fixed")
        for i, cut in enumerate(style.cuts):
            for name in ("side", "molding.side.0", "molding.side.1", "rocker.side.0", "rocker.side.1"):
                if name in self.faces:
                    self.split(name, 2, style.longitudinal(cut), f"{name}.cut{i}")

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
    if style.body == "jeep":
        floor -= .08
    belt += belt_lift(style)
    body = HalfBox(style.width/2, nose, tail, floor, belt, distant)
    body.cut("top", [(front, front), (rear, rear)], ["hood", "roof", "deck"])
    a, b = map(style.fit, style.roof_ends())
    body.extrude("roof", [add(a, (0, -.023, 0)), (0, *a[1:]), (0, *b[1:]), add(b, (0, -.023, 0))],
                 ["windshield", None, "backlight", "cabin"])

    posts, windows = [], ["frontDoor"]
    if style.doors == 4:
        joint = z(style.cuts[1])
        posts.append((joint, joint))
        windows.append("rearDoor")
    if style.cuts[-1] < style.rear:
        sedan = style.body == "sedan" and style.doors == 4
        latch = z(style.cuts[-1])
        posts.append((latch, b[2]-style.rear_pillar if sedan else latch))
        if not sedan and not style.cargo:
            # Keep a generous foot under a sloping rear rail, while leaving
            # a useful opening at the top of a short coupe quarter window.
            rake = rear-b[2]
            foot = min(style.rear_pillar + .34*rake, .48*(rear-latch))
            head = min(.85*style.rear_pillar, .42*(b[2]-latch))
            posts.append((rear-foot, b[2]-head))
            windows.append("quarter")
        windows.append("pillar")
    body.cut("cabin", posts, windows)
    cowl = body.crown("hood", .030, .018, drops=(.119, 0), bows=(-.084, -.092))
    body.crown("roof", .040, .028, bows=(-.066, .062))
    deck = body.crown("deck", .024, .018, drops=(0, min(.102, .36*(tail-rear))),
                      bows=(.082, .084))
    body.inset("windshield", "glass.windshield", top_gap=.015, base_gap=.013,
               margin=.032, sill_count=cowl, rim="trim.windshield", pillar_width=.084)
    body.inset("backlight", "glass.backlight", top_gap=.029, base_gap=.038,
               margin=.032, sill_count=deck, rim="trim.backlight", pillar_width=REAR_POST)
    for name in windows:
        if name != "pillar":
            body.inset(name, "glass."+name, top_gap=.020, base_gap=.026, bevel=.044,
                       sill_bevel=.079 if name == "quarter" else 0)
            body.trim("glass."+name, "trim."+name, width=.018, depth=.006)

    body.bevel_body(style)
    steps = segments(style.tire_radius * ARCH_RADIUS / RADIUS, distant) // 2
    centers, width = style.wheels()
    for name, (track, radius, axle) in zip(("frontWell", "rearWell"), centers[1::2]):
        body.wheel_well(name, axle, radius, track - width/2 - .025, steps)
    body.molding()
    body.doors(style, floor)
    return body.mirror()


def triangles(points):
    """Clip ears in the dominant plane. A fan would fill the wheel arches."""
    if len(points) == 4:
        # Projecting a rolled corner onto a single plane can fold it back
        # on itself. Choose the diagonal with the smaller turn in 3D.
        normals = [unit(cross(sub(p, points[i-1]), sub(points[(i+1)%4], p)))
                   for i, p in enumerate(points)]
        if dot(normals[0], normals[2]) > dot(normals[1], normals[3]):
            yield 3, 0, 1
            yield 1, 2, 3
        else:
            yield 0, 1, 2
            yield 2, 3, 0
        return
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
