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


def details(paint, tile):
    """Select the actual shell polygons before adding fine metalwork."""
    def select(*names):
        return Selection(loop for name, loop in paint.loops.items()
                         if any(name == n or name.startswith(n+".") for n in names))

    def band(y, width, finish):
        strip = Lines([((left, y), (right, y))]).trim(width)
        yield finish, strip.emboss(.014, .012)

    left, right, bottom, _ = paint.bounds[tile]
    if tile == "side":
        glass = select("glass.frontDoor", "glass.rearDoor", "glass.quarter")
        yield "#adb4b5", glass.outer().trim(.034).emboss(.009, .011)
        yield from band(paint.style.fit((0, paint.style.molding_height, 0))[1],
                        paint.style.molding_width, "#37383c")
        for i, cut in enumerate(paint.style.cuts):
            z = paint.style.longitudinal(cut)
            seam = Lines([((z, bottom+.10), (z, paint.belt))])
            yield "#24242a", seam.trim(.018).emboss(-.006, .006)
            if i:
                y = paint.belt-.085
                pull = Lines([((z-.215, y), (z-.055, y))])
                yield "#383639", pull.trim(.068).emboss(-.012, .018)
                yield "#bcc1bf", pull.trim(.035).emboss(.014, .012)
    elif tile == "top":
        # The half-box centre line disappears under Mirror.
        outline = select("hood", "deck").outer()
        outside = Lines([(a, b) for a, b in outline.lines if a[1] or b[1]])
        yield "#383639", outside.trim(.018).emboss(-.005, .006)
    else:
        yield from band(bottom+.14, .108, "#33373a")
        yield from band(bottom+.194, .034, "#c8ccca")
