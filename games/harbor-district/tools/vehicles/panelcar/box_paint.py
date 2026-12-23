"""One clamped body atlas per finish, shared by both box-car detail levels."""
import math
import runpy
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFilter, ImageOps

from panel_car_lamps import lamps, BEAM_RANGES
from panel_car_ao import bake as bake_ao
from .box_detail import details
from .vectors import add, cross, dot, sub, unit

# The four patches have two texels of bleed on each side.
SIZE = 256
TILES = {"side": (2, 2, 254, 94), "top": (2, 98, 254, 158),
         "front": (2, 162, 126, 254), "rear": (130, 162, 254, 254)}
SCALE = 4
PAINTS = ("407786", "733E45", "898273", "445C6E", "667454", "BF4B39",
          "D6CAAC", "267B78", "D58B32", "35415B", "343338", "A7B4B8",
          "22658B", "BE352B", "FFCA12", "254E3E")
TOOLS = Path(__file__).resolve().parents[1]


def lights(style):
    atlas = runpy.run_path(str(TOOLS / "cook-panel-car-atlas.py"))
    half = atlas["front_trim"]() if style.front == "standard" else lamps(style.front)
    # Both Harbor recipes end their white lamps before the indicator at x=195.
    # The box shell has its own markers on the flat sides.
    half = half.crop((0, 0, 195, half.height))
    front = Image.new("RGB", (2*half.width, half.height))
    front.paste(ImageOps.mirror(half))
    front.paste(half, (half.width, 0))
    return front, atlas["rear_trim"]()


def project(name, point):
    """Project to a surface in metres, independent of resolution and paint."""
    x, y, z = point
    panel = name.split(".")[0]
    if panel in ("front", "rear", "frontBumper", "rearBumper"):
        return panel.removesuffix("Bumper"), (x if panel.startswith("rear") else -x, y)
    if panel in ("hood", "roof", "deck", "aPillar", "rearPillar"):
        return "top", (z, -abs(x))
    return "side", (z, y)


def pack(atlas, tile, source):
    a, b, c, d = TILES[tile]
    small = source.resize((c-a, d-b), Image.Resampling.LANCZOS)
    atlas.paste(small, (a, b))
    for x, dest in ((0, a-2), (small.width-1, c)):
        atlas.paste(small.crop((x, 0, x+1, small.height)).resize((2, d-b)), (dest, b))
    for y, dest in ((b, b-2), (d-1, d)):
        atlas.paste(atlas.crop((a-2, y, c+2, y+1)).resize((c-a+4, 2)), (a-2, dest))


class Paint:
    def __init__(self, style, vertices, faces):
        self.style = style
        self.lamps = lights(style)
        self.loops = {name: [project(name, vertices[i])[1] for i in loop]
                      for (name, side), loop in faces.items() if side > 0}
        nose, tail = (min(p[2] for p in vertices), max(p[2] for p in vertices))
        floor, roof = min(p[1] for p in vertices), max(p[1] for p in vertices)
        self.belt = self.loops["frontDoor.rim3.0"][0][1]
        w = style.width/2
        self.bounds = {"side": (nose, tail, floor, roof), "top": (nose, tail, -w, 0)}
        for end in ("front", "rear"):
            panel = [p for name, loop in self.loops.items() if name.startswith(end+".")
                     for p in loop]
            extent = max(abs(x) for x, _ in panel) if end == "front" else w
            self.bounds[end] = (-extent, extent, floor, max(y for _, y in panel))
        self.relief = Image.new("RGBA", (SIZE, SIZE))
        self.panel_shading = Image.new("L", (SIZE, SIZE), 128)
        for tile in ("side", "top"):
            self.bake_relief(tile)

    def pixel(self, tile, x, y):
        left, right, bottom, top = self.bounds[tile]
        a, b, c, d = TILES[tile]
        return (SCALE*(.5+(x-left)/(right-left)*(c-a-1)),
                SCALE*(.5+(top-y)/(top-bottom)*(d-b-1)))

    def uv(self, name, point):
        tile, (x, y) = project(name, point)
        if "Bumper." in name:
            # Wrap the blade around the corner using distance from the axle.
            axle = self.style.wheels()[0][0 if tile == "front" else 2][2]
            x = self.style.width*.5*math.atan2(x, abs(point[2]-axle))/1.32
        a, b, _, _ = TILES[tile]
        u, v = self.pixel(tile, x, y)
        return ((a+u/SCALE)/SIZE, (b+v/SCALE)/SIZE)

    def bake_relief(self, tile):
        """Bake the bevel normals once. The relief never enters a driving mesh."""
        a, b, c, d = TILES[tile]
        layer = Image.new("RGBA", ((c-a)*SCALE, (d-b)*SCALE))
        draw = ImageDraw.Draw(layer)
        shading = Image.new("L", layer.size, 128)
        panels = ImageDraw.Draw(shading)
        for color, polygons in details(self, tile):
            for face in polygons:
                p, q, r = face[:3]
                normal = unit(cross(sub(q, p), sub(r, p)))
                points = [self.pixel(tile, x, y) for x, y, _ in face]
                if color is None:
                    # Preserve the underlying finish. Only the slopes catch light.
                    panels.polygon(points, round(128 + dot(normal, (-96, 96, 0))))
                    continue
                gain = .88 + dot(normal, (-.24, .67, .12))
                rgb = bytes.fromhex(color[1:])
                draw.polygon(points, tuple(min(255, round(k*gain)) for k in rgb))
        pack(self.relief, tile, layer)
        pack(self.panel_shading, tile, shading)

    def bake_shading(self, mesh):
        """Trace the near shell with its tires and the ground once for all finishes."""
        points = mesh["positions"]
        normals = [(0, 0, 0)] * len(points)
        indices = []
        for face in mesh["polygons"]:
            if face["material"] == "glass":
                continue
            for tri in face["triangles"]:
                ids = [face["vertices"][i] for i in tri]
                a, b, c = (points[i] for i in ids)
                n = unit(cross(sub(b, a), sub(c, a)))
                for i in ids:
                    normals[i] = add(normals[i], n)
                indices.extend(ids)
        part = dict(material="body", indices=indices,
                    positions=[c for p in points for c in p],
                    normals=[c for n in normals for c in (n if dot(n, n) else (0, 1, 0))])
        centers, width = self.style.wheels()
        bake_ao([part], centers, self.style.tire_radius, width)
        ao = part["ambientOcclusion"]
        mask = Image.new("L", (SIZE, SIZE), 255)
        draw = ImageDraw.Draw(mask)
        for face in mesh["polygons"]:
            if "uv" not in face:
                continue
            uv = [(u*SIZE, v*SIZE) for u, v in face["uv"]]
            for tri in face["triangles"]:
                shade = sum(ao[face["vertices"][i]] for i in tri) / 3
                draw.polygon([uv[i] for i in tri], round(255*shade))
        self.occlusion = mask.filter(ImageFilter.GaussianBlur(1.2))

        # Carry the shoulder highlight around the sides and darken the sill.
        _, _, floor, roof = self.bounds["side"]
        belt = self.belt
        side = self.ramp("side", [(floor, 84), (floor+.08, 135),
            (belt-.155, 186), (belt-.085, 205), (belt-.063, 248),
            (belt-.036, 219), (belt, 170), (roof-.08, 198), (roof, 224)])
        w = self.style.width/2
        top = self.ramp("top", [(-w, 149), (-.89*w, 206), (-.72*w, 225),
                                     (-.62*w, 192), (-.53*w, 202), (0, 216)])

        # Downsample the common layers once. Only the paint tint varies.
        shade = Image.new("L", (SIZE, SIZE))
        pack(shade, "side", side)
        pack(shade, "top", top)
        for end in ("front", "rear"):
            pack(shade, end, self.end_plate(end))
        self.base = ImageChops.add(ImageChops.multiply(shade, self.occlusion),
                                   self.panel_shading, offset=-128)

    def ramp(self, tile, levels):
        x, y, right, bottom = TILES[tile]
        mask = Image.new("L", ((right-x)*SCALE, (bottom-y)*SCALE), levels[0][1])
        draw = ImageDraw.Draw(mask)
        for (y, a), (q, b) in zip(levels, levels[1:]):
            i, j = (round(self.pixel(tile, 0, n)[1]) for n in (y, q))
            for k in range(j, i):
                draw.line((0, k, mask.width, k), round(b+(a-b)*(k-j)/(i-j)))
        # Extend the last stop through the half texel at the mirror seam.
        draw.rectangle((0, 0, mask.width, j), fill=levels[-1][1])
        return mask

    def end_heights(self, tile):
        # Follow the actual blade and return heights, including the raised cab.
        return sorted({y for name, loop in self.loops.items()
                       if name.startswith(tile+"Bumper.") for _, y in loop})

    def lamp_band(self, tile):
        base = self.end_heights(tile)[-1]+.012
        height = self.style.taillamp_height if tile == "rear" else self.style.headlamp_height
        return base, height

    def lamp_metadata(self):
        """Exact existing end-strip lens masks and local headlight sockets.

        UVs agree with end_plate's integer high-resolution packing; body
        geometry and existing RGB hardware remain completely unchanged.
        """
        rows = []
        for tile in ("front", "rear"):
            base, height = self.lamp_band(tile)
            offset = TILES[tile][1]
            rows.extend((offset+round(self.pixel(tile,0,y)[1])/SCALE)/SIZE
                        for y in (base+height,base))
        beams = BEAM_RANGES[self.style.front]
        beam_uv = [x/195 for beam in (beams*2)[:2] for x in beam]
        base,height = self.lamp_band("front")
        x = self.bounds["front"][1]*sum(a+b for a,b in beams)/(390*len(beams))
        anchor = [x,base+height/2,self.bounds["side"][0]-.025]
        return {k:[round(v,6) for v in values] for k,values in
                (("lampRows",rows),("frontBeams",beam_uv),("headLamp",anchor))}

    def end_plate(self, tile):
        """The diffuse follows the same blade, lamp and lower apron as the mesh."""
        _, _, floor, top = self.bounds[tile]
        _, lower, lo, hi, bevel, cap = self.end_heights(tile)
        levels = [(floor, 84), (lower, 98), (lo-.016, 232), (lo, 132),
                  (hi, 114), (bevel, 248), (cap, 96), (cap+.018, 183), (top, 225)]
        shade = self.ramp(tile, levels)
        hardware = Image.new("RGBA", shade.size)

        def row(y):
            return round(self.pixel(tile, 0, y)[1])

        y0, y1 = row(cap), row(lower)
        metal = ImageOps.colorize(shade, "#06080a", "#fbfcff")
        hardware.paste(metal.crop((0, y0, shade.width, y1)), (0, y0))
        rear = tile == "rear"
        lamp_base,height = self.lamp_band(tile)
        strip = row(lamp_base)-row(lamp_base+height)
        inset = round(shade.width*.09) if rear else 0
        lamp = self.lamps[rear].resize((shade.width-2*inset, strip), Image.Resampling.LANCZOS)
        hardware.paste(lamp, (inset, row(lamp_base+height)))
        pack(self.relief, tile, hardware)
        return shade

    def bake(self, rgb):
        atlas = Image.merge("RGB", [self.base.point(lambda k: k*channel/205 + max(0, k-212)*.65)
                                    for channel in bytes.fromhex(rgb)])
        if rgb == "733E45":
            # A single broad stripe follows the mirror seam over all three crowns.
            x, y, right, _ = TILES["top"]
            edge = y+round(self.pixel("top", 0, -.215)[1]/SCALE)
            box = (x-2, y-2, right+2, edge)
            atlas.paste(ImageOps.colorize(self.base.crop(box), "#544e44", "#faf5e8"), box)
        atlas.paste(self.relief, (0, 0), self.relief)
        return atlas
