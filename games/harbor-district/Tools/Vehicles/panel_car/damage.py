"""Pack fractured safety glass, rubbed paint and exposed metal into RGB."""
from math import cos, sin, tau
from random import Random

from PIL import Image, ImageDraw, ImageFilter


def impact_mask():
    rng = Random(541)
    glass, scuff, steel = [Image.new("L", (256, 128)) for _ in range(3)]
    cracks = ImageDraw.Draw(glass)
    # Radial faults fork as they travel. Short arcs connect neighbouring
    # rays near each strike, where the laminate holds the fragments together.
    for cx, cy, rays in [(65, 73, 16), (197, 50, 13)]:
        previous = {}
        for i in range(rays):
            angle = tau*(i+rng.uniform(-.35, .35))/rays
            x, y = cx, cy
            current = {}
            for j in range(1, rng.randint(5, 15)):
                direction = angle+rng.uniform(-.33, .33)
                length = rng.uniform(3, 8)
                end = x+length*cos(direction), y+length*sin(direction)
                cracks.line([(x, y), end], rng.randint(175, 255), 2 if j < 3 else 1)
                if j in previous and rng.random() < .84/j**.55:
                    cracks.line([end, previous[j]], rng.randint(120, 225))
                if rng.random() < .27:
                    fork = direction+rng.choice([-1, 1])*.72
                    cracks.line([(x, y), (x+10*cos(fork), y+10*sin(fork))], 180)
                current[j] = end
                x, y = end
            previous = current
        for _ in range(95):
            x, y = rng.gauss(cx, 6), rng.gauss(cy, 5)
            cracks.line((x, y, x+rng.uniform(-3, 3), y+1), rng.randint(135, 255))

    # Parallel gouges leave a broken bright edge inside a wider dark rub.
    # Wrap every stroke so the same patch can cross a bumper or long door.
    rub, chips = ImageDraw.Draw(scuff), ImageDraw.Draw(steel)
    for _ in range(27):
        cx, cy = rng.uniform(0, 256), rng.uniform(0, 128)
        slope = rng.uniform(-.4, .4)
        for _ in range(rng.randint(4, 13)):
            x, y = rng.gauss(cx, 6), rng.gauss(cy, 3)
            length = rng.uniform(4, 36)
            dy = length*slope+rng.uniform(-1, 1)
            tone = rng.randint(100, 245)
            width = rng.choice([1, 2, 3])
            edge = rng.uniform(.14, .8)
            for dx in (-256, 0, 256):
                for dz in (-128, 0, 128):
                    a, b = x+dx, y+dz
                    rub.line((a, b, a+length, b+dy), tone, width)
                    if tone > 165:
                        chips.line((a, b, a+length*edge, b+dy*edge), tone, max(1, width-1))
    # Chips at the edge of a scrape expose wider, irregular islands of primer.
    for _ in range(65):
        x, y = rng.randrange(12, 244), rng.randrange(6, 122)
        for _ in range(rng.randrange(3, 10)):
            a, b = x+rng.uniform(-7, 7), y+rng.uniform(-2, 2)
            w, h = rng.uniform(1, 5), rng.uniform(1, 3)
            rub.ellipse((a-1, b-1, a+w+1, b+h+1), 242)
            if rng.random() < .52:
                chips.polygon([(a, b), (a+w, b-1), (a+w-1, b+h), (a, b+h)], rng.randrange(170, 256))
    return Image.merge("RGB", (glass, scuff.filter(ImageFilter.GaussianBlur(.65)), steel))
