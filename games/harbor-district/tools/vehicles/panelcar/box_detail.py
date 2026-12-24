"""Bake-only relief in surface coordinates. Widths and heights are in metres."""
from collections import Counter

from .box import edges
from .vectors import add, dot, scale, sub, unit


def left_normal(a, b):
    x, y = unit(sub(b, a))
    return -y, x


class Selection:
    def __init__(self, loops):
        self.loops = list(loops)

    def outer(self):
        """Cancel edges shared by selected polygons, independent of winding."""
        pairs = [edge for loop in self.loops for edge in edges(loop)]
        counts = Counter(frozenset(pair) for pair in pairs)
        return Lines([pair for pair in pairs if counts[frozenset(pair)] == 1])

    def bevel(self, width):
        """Offset the rim of each convex detail face with mitred corners."""
        for loop in self.loops:
            area = sum(x*v - y*u for (x, y), (u, v) in edges(loop))
            if area < 0:
                loop = loop[::-1]
            inner = []
            for i, p in enumerate(loop):
                a, b = left_normal(loop[i-1], p), left_normal(p, loop[(i+1) % len(loop)])
                inner.append(add(p, scale(add(a, b), width/(1+dot(a, b)))))
            yield loop, inner

    def emboss(self, depth, bevel):
        """Raise the cap and join it to the surface. Negative depth presses it in."""
        for loop, inner in self.bevel(bevel):
            cap = [(x, y, depth) for x, y in inner]
            for (p, q), (a, b) in zip(edges(loop), edges(cap)):
                yield [(*p, 0), (*q, 0), b, a]
            yield cap


class Lines:
    def __init__(self, lines):
        self.lines = lines

    def trim(self, width):
        bands = []
        for a, b in self.lines:
            offset = scale(left_normal(a, b), width/2)
            bands.append([sub(a, offset), sub(b, offset), add(b, offset), add(a, offset)])
        return Selection(bands)

    def seam(self, gap):
        """Press a channel without end caps at each hood or door edge split."""
        for a, b in self.lines:
            for p, q in ((a, b), (b, a)):
                normal = left_normal(p, q)
                inner = scale(normal, gap/2)
                outer = scale(normal, gap/2 + .014)
                yield [(*add(p, inner), -.003), (*add(q, inner), -.003),
                       (*add(q, outer), 0), (*add(p, outer), 0)]


def side_clearance(paint):
    """Actual wheel-lip/rocker clearance in side-paint coordinates."""
    bottom=paint.bounds["side"][2]
    arches=[Selection(loop for name,loop in paint.loops.items()
                     if name=="lip."+well+".1" or name.startswith("lip."+well+".1.")).outer()
            for well in ("frontWell","rearWell")]
    def clearance(z):
        return max([bottom+.09]+[y+(z-x)*(v-y)/(u-x)
                   for arch in arches for (x,y),(u,v) in arch.lines
                   if min(x,u)<=z<=max(x,u) and x!=u])
    return clearance


def door_pull_center(paint,door,clearance=None):
    """Same relief center used by the painter and entering hand."""
    z,y=paint.loops[door+".rim3.0"][0]
    clearance=clearance or side_clearance(paint)
    return z-.135,max(y-.085,clearance(z-.135)+.045)


def details(paint, tile):
    """Select the actual shell polygons before adding fine metalwork."""
    def select(*names):
        return Selection(loop for name, loop in paint.loops.items()
                         if any(name == n or name.startswith(n+".") for n in names))

    _, _, bottom, _ = paint.bounds[tile]
    if tile == "side":
        clearance=side_clearance(paint)

        cuts, seams = set(), []
        for door in ("frontDoor", "rearDoor"):
            sill = paint.loops.get(door+".rim3.0")
            if not sill:
                continue
            latch, hinge = sill[:2]
            cuts.update((hinge, latch))
            # Intersect the sill with the straight rocker segments between wells.
            for (x, y), (u, v) in select("rocker").outer().lines:
                if y == v == bottom:
                    a, b = max(hinge[0], min(x, u)), min(latch[0], max(x, u))
                    if b > a:
                        seams.append(((a, bottom+.09), (b, bottom+.09)))
            post = paint.loops[door+".rim2"]
            seams.append((latch, post[-1]))
            z,y=door_pull_center(paint,door,clearance)
            pull = Lines([((latch[0]-.215,y),(latch[0]-.055,y))])
            yield "#383639", pull.trim(.068).emboss(-.012, .018)
            yield "#bcc1bf", pull.trim(.035).emboss(.014, .012)

        seams.extend(((z, clearance(z)), (z, y)) for z, y in sorted(cuts))
        yield None, Lines(seams).seam(paint.style.door_gap)
        centers, _ = paint.style.wheels()
        for axle, sign, color in ((centers[0], -1, "#ff9b24"), (centers[2], 1, "#ec3824")):
            setback = .35 if sign < 0 else .18
            z = axle[2]+sign*(paint.style.overhang-setback)
            y = paint.belt-.18
            lamp = Lines([((z-.068, y), (z+.068, y))])
            yield "#24242a", lamp.trim(.069).emboss(-.005, .012)
            yield color, lamp.trim(.045).emboss(.009, .008)
    elif tile == "top":
        # The half-box centre line disappears under Mirror.
        outline = select("hood", "deck").outer()
        outside = Lines([(a, b) for a, b in outline.lines if a[1] or b[1]])
        yield None, outside.seam(paint.style.door_gap)
