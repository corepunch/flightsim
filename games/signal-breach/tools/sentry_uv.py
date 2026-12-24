"""Overhead Sentry paint layout. Keep the four moving materials clear of the back."""
from enemy_mesh import ATLAS_SIZE, Island, Layout

# Pixels in the final 256-square atlas, with the head toward +Z (down).
DENSITY = 121
CENTER = (86, 135)
WING = (173, 3, 252, 81)
LEG = (175, 87, 251, 157)
FANG = (175, 164, 251, 209)
BELLY = (175, 216, 251, 252)


def dorsal(p):
    x, _, z = p
    return CENTER[0] + DENSITY*x, CENTER[1] + DENSITY*z


def projection(charts):
    for chart in charts:
        name = chart.name
        u0, v0, width, height = chart.bounds

        def pixel(p, uv):
            x, _, z = p
            u, v = (uv[0]-u0)/width, (uv[1]-v0)/height
            if name.startswith(("Head", "Mantle", "Elytron")) and not name.endswith((" base", " end")):
                return dorsal(p)
            if name.startswith("Eye "):
                # Stay within the bright center even where the eye meets the brow.
                return dorsal((.18*(1 if x > 0 else -1)+.35*x, 0, .39+.36*z))
            if name.startswith("Hindwing"):
                box = WING
                u, v = (abs(x)-.42)/.66, (.045-z)/.654
            elif name.startswith(("Fang", "Barb")):
                box = FANG
            elif name.startswith(("Leg", "Feeler")):
                box = LEG
            else:
                box = BELLY
            left, top, right, bottom = box
            # Inset the sample to keep adjacent colors out of the mip levels.
            return left+3+u*(right-left-6), top+3+v*(bottom-top-6)

        # Both views use a common sheet origin, including mirrored appendages.
        faces = []
        for points, weights, coords in chart.faces:
            uv = [tuple(n/DENSITY for n in pixel(p, q)) for p, q in zip(points, coords)]
            faces.append((points, weights, uv))
        chart.faces = faces
        chart.bounds = (0, 0, ATLAS_SIZE/DENSITY, ATLAS_SIZE/DENSITY)
    return Layout(DENSITY, tuple(Island(0, 0) for _ in charts))


def guide(charts, output):
    from PIL import Image, ImageDraw
    scale = 4
    image = Image.new("RGB", (ATLAS_SIZE*scale,)*2, "#161120")
    draw = ImageDraw.Draw(image)
    for box, color in ((LEG, "#4e5360"), (FANG, "#ffe8b1"), (BELLY, "#362239")):
        draw.rectangle(tuple(n*scale for n in box), fill=color)
    for part, color in (("Hindwing L", "#c4844b"), ("Elytron", "#225066"),
                        ("Mantle", "#a03824"), ("Head", "#273342"), ("Eye ", "#ffb014")):
        for chart in charts:
            if not chart.name.startswith(part) or chart.name.endswith((" base", " end", " underside")):
                continue
            for points, _, coords in chart.faces:
                pixels = [dorsal(p) for p in points] if part == "Eye " else [
                    (u*DENSITY, v*DENSITY) for u, v in coords]
                draw.polygon([(round(x*scale), round(y*scale)) for x, y in pixels], fill=color)
    image.save(output, optimize=True)
