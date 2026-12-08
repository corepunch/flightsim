#!/usr/bin/env python3
"""Model, unwrap and package Signal Breach's original skinned Titan."""
import argparse
import math
from pathlib import Path
import shutil
import subprocess
import tempfile
from dataclasses import dataclass, field
from collections import deque

ATLAS_SIZE = 256
BLEED = 2
UP = (0, 1, 0)
BODY = (0, .86, 0)

COLORS = {
    "armor": "#536e75", "flank": "#405969", "visor": "#7f3431", "vents": "#504e4a",
    "plate": "#7e8890", "warning": "#a47639", "joint": "#63676b", "piston": "#889997",
    "rubber": "#343739",
}


def add(a, b):
    return tuple(x + y for x, y in zip(a, b))


def sub(a, b):
    return tuple(x - y for x, y in zip(a, b))


def scale(a, s):
    return tuple(x * s for x in a)


def dot(a, b):
    return sum(x * y for x, y in zip(a, b))


def cross(a, b):
    return (a[1]*b[2] - a[2]*b[1], a[2]*b[0] - a[0]*b[2], a[0]*b[1] - a[1]*b[0])


def unit(v):
    return scale(v, 1 / math.sqrt(dot(v, v)))


def average(points):
    return tuple(sum(axis) / len(points) for axis in zip(*points))


def transform(origin, x, y, z):
    return lambda p: add(origin, add(scale(x, p[0]), add(scale(y, p[1]), scale(z, p[2]))))


@dataclass
class Chart:
    name: str
    surface: str
    # Each entry carries a face's actual vertices, skin weights and local unwrap coordinates.
    faces: list = field(default_factory=list)
    bounds: tuple = ()

    def extend(self, points, weights, uv, center):
        normal = cross(sub(points[1], points[0]), sub(points[2], points[0]))
        if dot(normal, sub(average(points), center)) < 0:
            points, weights, uv = points[::-1], weights[::-1], uv[::-1]
        self.faces.append((points, weights, uv))

    def measure(self):
        u, v = zip(*(point for _, _, uv in self.faces for point in uv))
        self.bounds = (min(u), min(v), max(u) - min(u), max(v) - min(v))


@dataclass(frozen=True)
class Island:
    x: int
    y: int
    turned: bool = False

    def coordinates(self, chart, uv, density):
        u, v, _, height = chart.bounds
        if self.turned:
            return [(self.x + (height - py + v)*density, self.y + (px-u)*density) for px, py in uv]
        return [(self.x + (px-u)*density, self.y + (py-v)*density) for px, py in uv]


@dataclass(frozen=True)
class Layout:
    density: int
    islands: tuple


class Titan:
    def __init__(self):
        self.joints = [("Chassis", BODY)]
        self.charts = []

    def chart(self, name, surface):
        chart = Chart(name, surface)
        self.charts.append(chart)
        return chart

    def leg_bones(self, name, hip, knee, foot):
        index = len(self.joints)
        self.joints += [(f"Chassis/{part}_{name}", position)
                        for part, position in zip(("Upper", "Lower", "Foot"), (hip, knee, foot))]
        return index, index + 1, index + 2


def rigid(bone):
    return ((bone, bone), (1., 0.))


def blend(a, b, weight):
    return ((a, b), (1 - weight, weight))


def section(w, h, z, bevel=.34, y=0, sides=8):
    """Cross section for a forged part. w and h are half extents."""
    x = w * (1 - bevel)
    d = h * (1 - bevel)
    profile = [(-x, -h), (x, -h), (w, -d), (w, d), (x, h), (-x, h), (-w, d), (-w, -d)]
    if sides == 6:
        profile = [(-x, -h), (x, -h), (w, 0), (x, h), (-x, h), (-w, 0)]
    if sides == 4:
        profile = [(-w, -h), (w, -h), (w, h), (-w, h)]
    return [(u, v + y, z) for u, v in profile]


def loft(model, name, rings, matrix, weights, side, caps):
    # The UV seam runs along edge 0. Cap islands preserve their real outline.
    points = [[matrix(p) for p in ring] for ring in rings]
    centers = [average(ring) for ring in points]
    middle = rings[len(rings) // 2]
    borders = [0.]
    for i, current in enumerate(middle):
        edge = sub(middle[(i + 1) % len(middle)], current)
        borders.append(borders[-1] + math.sqrt(dot(edge, edge)))
    center_u = borders[-1] * .5
    widths = [max(p[0] for p in ring) - min(p[0] for p in ring) for ring in rings]
    middle_width = widths[len(rings) // 2]
    side_chart = model.chart(name, side)
    for row in range(len(rings) - 1):
        for i in range(len(middle)):
            j = (i + 1) % len(middle)
            coords = []
            for r, k in ((row, i), (row, i+1), (row+1, i+1), (row+1, i)):
                # A cut and unfolded belt. Narrower rings taper the island.
                coords.append((center_u + (borders[k] - center_u) * widths[r] / middle_width, rings[r][0][2]))
            side_chart.extend(
                [points[row][i], points[row][j], points[row+1][j], points[row+1][i]],
                [weights[row], weights[row], weights[row+1], weights[row+1]],
                coords, average(centers[row:row+2]),
            )
    for row, surface in ((0, caps[0]), (len(rings)-1, caps[1])):
        name_on_cap = {"Carapace": "Dorsal", "Sensor cowling": "Visor"}.get(name)
        chart = model.chart((name + " base") if row == 0 else (name_on_cap or name + " end"), surface)
        chart.extend(points[row], [weights[row]] * len(middle),
                     [(u, v) for u, v, _ in rings[row]], average(centers))


def model_titan():
    model = Titan()
    fixed = rigid(0)
    # A thin swept chassis under a wide shell. The top cap becomes the dorsal paint island.
    horizontal = transform(BODY, (1, 0, 0), (0, 0, -1), UP)
    hull = [
        section(.42, .62, -.20, .50, .08),
        section(.58, .77, .035, .48, .07),
        section(.46, .71, .24, .38, .12),
        section(.31, .54, .33, .42, .15),
    ]
    loft(model, "Carapace", hull, horizontal, [fixed] * 4, "flank", ("vents", "armor"))

    front = transform(add(BODY, (0, -.10, 0)), (1, 0, 0), UP, (0, 0, 1))
    nose = [section(.32, .16, .40), section(.31, .17, .57),
            section(.22, .105, .76, .50, -.015)]
    loft(model, "Sensor cowling", nose, front, [fixed] * 3, "plate", ("rubber", "visor"))

    for side in (-1, 1):
        cheek = transform(add(BODY, (side*.33, -.13, .43)), (1, 0, 0), UP, (0, 0, 1))
        loft(model, "Cheek", [section(.10, .12, -.18, sides=6), section(.13, .11, -.03, sides=6),
                            section(.068, .045, .28, .42, -.055, sides=6)],
             cheek, [fixed] * 3, "plate", ("flank", "warning"))

    for name, side, front in (("FL", -1, 1), ("RR", 1, -1), ("FR", 1, 1), ("RL", -1, -1)):
        hip = (side*.36, .86, front*.3528)
        knee = (side*.88613, .98608, front*.49734)
        foot = (side*.72, 0, front*.49)
        upper, lower, toe = model.leg_bones(name, hip, knee, foot)
        thigh_axis, shin_axis = unit(sub(knee, hip)), unit(sub(foot, knee))
        hinge = unit(cross(thigh_axis, shin_axis))
        thigh = transform(hip, hinge, cross(thigh_axis, hinge), thigh_axis)
        shin = transform(knee, hinge, cross(shin_axis, hinge), shin_axis)
        pad = transform(foot, (1, 0, 0), UP, (0, 0, 1))
        axle = transform(knee, cross(shin_axis, hinge), shin_axis, hinge)

        loft(model, name + " Thigh",
             [section(.095, .09, -.07, sides=6), section(.165, .125, .13, sides=6),
              section(.072, .084, .59, .45, .027, sides=6)],
             thigh, [rigid(upper)] * 3, "armor", ("joint", "flank"))
        loft(model, name + " Piston",
             [section(.053, .061, .12, y=-.12, sides=4),
              section(.045, .047, .68, y=-.09, sides=4)],
             shin, [rigid(lower)] * 2, "piston", ("joint", "joint"))
        loft(model, name + " Knee",
             [section(.088, .088, -.142, sides=6), section(.122, .122, 0, sides=6),
              section(.088, .088, .142, sides=6)],
             axle, [rigid(lower)] * 3, "joint", ("warning", "warning"))
        loft(model, name + " Shin",
             [section(.086, .105, .03, sides=6), section(.13, .145, .20, .50, .03, sides=6),
              section(.067, .092, .57, .41, .02, sides=6), section(.039, .048, .91, .50, sides=6)],
             shin, [rigid(lower)] * 4, "plate", ("flank", "plate"))
        # The flexible ankle closes the space between the moving plate and the level foot.
        loft(model, name + " Ankle",
             [section(.039, .040, .86, sides=4), section(.045, .045, .96, sides=4), section(.052, .044, 1.01, sides=4)],
             shin, [rigid(lower), blend(lower, toe, .45), rigid(toe)], "rubber", ("joint", "rubber"))
        # A pair of chisel points projects forward from a low heel. The toe tips reach the floor.
        for claw in (-1, 1):
            matrix = transform(add(foot, (claw*.050, 0, 0)), (1, 0, 0), UP, (0, 0, 1))
            loft(model, name + " Claw",
                 [section(.042, .035, -.095, y=.049, sides=4), section(.053, .052, -.015, y=.055, sides=4),
                  section(.007, .006, .218, y=.006, sides=4)],
                 matrix, [rigid(toe)] * 3, "flank", ("rubber", "plate"))
    return model


def paint_layout(charts):
    # This is the original arrangement used to paint TitanPaint.png.
    for density in range(120, 10, -1):
        x = y = 2
        shelf = 0
        islands = [None] * len(charts)
        for i in sorted(range(len(charts)), key=lambda i: charts[i].bounds[3], reverse=True):
            w, h = (math.ceil(n * density) + 6 for n in charts[i].bounds[2:])
            if x + w > ATLAS_SIZE:
                x, y, shelf = 2, y + shelf, 0
            if y + h > ATLAS_SIZE or w > ATLAS_SIZE - 4:
                break
            islands[i] = Island(x + 2, y + 2)
            x += w
            shelf = max(shelf, h)
        else:
            return Layout(density, tuple(islands))
    raise ValueError("Could not reconstruct the original Titan paint layout")


def packable_charts(painted):
    charts, paint_indices = [], []
    for i, chart in enumerate(painted):
        pieces = [chart]
        if chart.name == "Carapace":
            # Cut the long belt on the existing facet boundary, opposite its
            # original seam. Preserve the old coordinates for the rebake.
            seam = chart.bounds[0] + chart.bounds[2] * .5
            pieces = [Chart("Carapace left", chart.surface), Chart("Carapace right", chart.surface)]
            for face in chart.faces:
                u = [p[0] for p in face[2]]
                if min(u) + 1e-6 < seam < max(u) - 1e-6:
                    raise ValueError("The carapace split must follow a facet edge")
                pieces[int(sum(u)/len(u) > seam)].faces.append(face)
        for piece in pieces:
            piece.measure()
            charts.append(piece)
            paint_indices.append(i)
    return charts, paint_indices


@dataclass(frozen=True)
class Rect:
    x: int
    y: int
    right: int
    bottom: int

    def contains(self, rect):
        return self.x <= rect.x and self.y <= rect.y and self.right >= rect.right and self.bottom >= rect.bottom

    def subtract(self, rect):
        if self.right <= rect.x or self.bottom <= rect.y or rect.right <= self.x or rect.bottom <= self.y:
            return [self]
        pieces = []
        if self.x < rect.x:
            pieces.append(Rect(self.x, self.y, rect.x, self.bottom))
        if rect.right < self.right:
            pieces.append(Rect(rect.right, self.y, self.right, self.bottom))
        if self.y < rect.y:
            pieces.append(Rect(self.x, self.y, self.right, rect.y))
        if rect.bottom < self.bottom:
            pieces.append(Rect(self.x, rect.bottom, self.right, self.bottom))
        return pieces


def pack_rectangles(sizes, order):
    # MaxRects with Best Short Side Fit. Retain the maximal empty rectangles
    # so smaller islands can fill gaps between the parts already placed.
    free = [Rect(0, 0, ATLAS_SIZE, ATLAS_SIZE)]
    islands = [None] * len(sizes)
    for i in order:
        width, height = sizes[i]
        best = None
        for rect in free:
            for w, h, turned in ((width, height, False), (height, width, True)):
                dx, dy = rect.right - rect.x - w, rect.bottom - rect.y - h
                if dx < 0 or dy < 0:
                    continue
                score = (min(dx, dy), max(dx, dy), rect.y, rect.x, turned)
                if best is None or score < best[0]:
                    best = (score, Rect(rect.x, rect.y, rect.x + w, rect.y + h))
        if best is None:
            return None
        score, placed = best
        islands[i] = Island(placed.x + BLEED, placed.y + BLEED, score[-1])
        remaining = list(dict.fromkeys(piece for rect in free for piece in rect.subtract(placed)))
        free = [rect for rect in remaining
                if not any(other != rect and other.contains(rect) for other in remaining)]
    return tuple(islands)


def packed_layout(charts):
    for density in range(120, 10, -1):
        sizes = [tuple(math.ceil(n * density) + 2 * BLEED for n in chart.bounds[2:]) for chart in charts]
        if sum(w*h for w, h in sizes) > ATLAS_SIZE**2 or any(max(size) > ATLAS_SIZE for size in sizes):
            continue
        for key in (lambda size: (max(size), min(size)), lambda size: (math.prod(size), max(size))):
            order = sorted(range(len(sizes)), key=lambda i: key(sizes[i]), reverse=True)
            islands = pack_rectangles(sizes, order)
            if islands:
                return Layout(density, islands)
    raise ValueError("UV islands do not fit the Titan atlas")


def bleed_island(patch, mask):
    # Fill padding from the closest island texel so bilinear and mip sampling
    # draw the same color as the adjacent UV edge.
    w, h = patch.size
    filled = bytearray(mask.tobytes())
    pixels = patch.load()
    queue = deque(i for i, pixel in enumerate(filled) if pixel)
    while queue:
        i = queue.popleft()
        y, x = divmod(i, w)
        for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            u, v = x + dx, y + dy
            if 0 <= u < w and 0 <= v < h:
                neighbor = v*w + u
                if not filled[neighbor]:
                    filled[neighbor] = 255
                    pixels[u, v] = pixels[x, y]
                    queue.append(neighbor)


def bake_atlas(charts, paint_indices, painted, source, target, paint_path):
    from PIL import Image, ImageDraw
    with Image.open(paint_path) as file:
        paint = file.convert("RGB")
    atlas = Image.new("RGB", (ATLAS_SIZE, ATLAS_SIZE), "#292930")
    scale_x, scale_y = (n / ATLAS_SIZE for n in paint.size)
    ratio = source.density / target.density
    samples = 4
    for chart, paint_index, new in zip(charts, paint_indices, target.islands):
        original, old = painted[paint_index], source.islands[paint_index]
        offset = scale(sub(chart.bounds[:2], original.bounds[:2]), source.density)
        old_x, old_y = add((old.x, old.y), offset)
        w, h = (n * target.density for n in chart.bounds[2:])
        origin = (new.x - BLEED, new.y - BLEED)
        if new.turned:
            # Invert the quarter-turn to find the point on the source UV island.
            affine = (0, scale_x*ratio/samples, scale_x*(old_x - BLEED*ratio),
                      -scale_y*ratio/samples, 0, scale_y*(old_y + (h + BLEED)*ratio))
            w, h = h, w
        else:
            affine = (scale_x*ratio/samples, 0, scale_x*(old_x - BLEED*ratio),
                      0, scale_y*ratio/samples, scale_y*(old_y - BLEED*ratio))
        size = (math.ceil(w) + 2*BLEED, math.ceil(h) + 2*BLEED)
        patch = paint.transform(tuple(n*samples for n in size), Image.Transform.AFFINE,
                                affine, resample=Image.Resampling.BICUBIC)
        patch = patch.resize(size, Image.Resampling.BOX)
        mask = Image.new("L", size)
        draw = ImageDraw.Draw(mask)
        for _, _, uv in chart.faces:
            local = [sub(p, origin) for p in new.coordinates(chart, uv, target.density)]
            draw.polygon(local, fill=255)
        bleed_island(patch, mask)
        atlas.paste(patch, origin)
    return atlas


def paint_guide(charts, layout, output):
    from PIL import Image, ImageDraw, ImageFont
    factor = 4
    image = Image.new("RGB", (ATLAS_SIZE * factor,) * 2, "#292930")
    draw = ImageDraw.Draw(image)
    font = ImageFont.load_default(size=13)
    for chart, island in zip(charts, layout.islands):
        density = layout.density
        polygons = [[scale(p, factor) for p in island.coordinates(chart, uv, density)] for _, _, uv in chart.faces]
        for polygon in polygons:
            draw.polygon(polygon, fill=COLORS[chart.surface], outline="#0c1218", width=1)
        if chart.name in {"Dorsal", "Visor"} or (chart.bounds[2] * density > 25 and chart.bounds[3] * density > 11):
            w, h = chart.bounds[2:]
            center = (h, w) if island.turned else (w, h)
            p = scale(add((island.x, island.y), scale(center, density*.5)), factor)
            label = chart.name.upper()
            label_width = math.ceil(font.getlength(label))
            if label_width > w*density*factor - 4:
                continue
            if island.turned:
                text = Image.new("RGBA", (label_width + 4, 17))
                ImageDraw.Draw(text).text((2, 1), label, font=font, fill="white")
                text = text.transpose(Image.Transpose.ROTATE_270)
                image.paste(text, (round(p[0] - text.width*.5), round(p[1] - text.height*.5)), text)
            else:
                draw.text(p, label, font=font, fill="white", anchor="mm")
    image.save(output, optimize=True)


def values(items):
    def item(value):
        if isinstance(value, tuple):
            return "(" + values(value) + ")"
        if isinstance(value, float):
            return f"{value:.6g}"
        if isinstance(value, str):
            return '"' + value + '"'
        return str(value)
    return ", ".join(item(value) for value in items)


def translation(point):
    return ((1, 0, 0, 0), (0, 1, 0, 0), (0, 0, 1, 0), (*point, 1))


def stage(model, layout, textured):
    vertices, uv_data, normals, joints, amounts = [], [], [], [], []
    for chart, island in zip(model.charts, layout.islands):
        for points, weights, uv in chart.faces:
            pixels = island.coordinates(chart, uv, layout.density)
            for i in range(1, len(points) - 1):
                triangle = (0, i, i+1)
                a, b, c = (points[k] for k in triangle)
                normal = unit(cross(sub(b, a), sub(c, a)))
                for k in triangle:
                    vertices.append(points[k])
                    u, v = pixels[k]
                    uv_data.append((u / ATLAS_SIZE, 1 - v / ATLAS_SIZE))
                    normals.append(normal)
                    joints.extend(weights[k][0])
                    amounts.extend(weights[k][1])
    bounds = tuple(tuple(fn(axis) for axis in zip(*vertices)) for fn in (min, max))
    count = len(vertices)
    bindings = values(translation(p) for _, p in model.joints)
    rest = values(translation(sub(p, BODY) if i else p) for i, (_, p) in enumerate(model.joints))
    atlas = '''
            color3f inputs:diffuseColor.connect = </Titan/Finish/Atlas.outputs:rgb>
        }
        def Shader "UV" {
            uniform token info:id = "UsdPrimvarReader_float2"
            token inputs:varname = "st"
            float2 outputs:result
        }
        def Shader "Atlas" {
            uniform token info:id = "UsdUVTexture"
            asset inputs:file = @TitanAtlas.png@
            token inputs:sourceColorSpace = "sRGB"
            float2 inputs:st.connect = </Titan/Finish/UV.outputs:result>
            float3 outputs:rgb
        }
''' if textured else '''
            color3f inputs:diffuseColor = (.26, .36, .39)
        }
'''
    print(f"{count//3} triangles, {len(model.joints)} joints")
    return f'''#usda 1.0
(
    defaultPrim = "Titan"
    upAxis = "Y"
    metersPerUnit = 1
)
def SkelRoot "Titan" {{
    def Skeleton "Rig" {{
        uniform token[] joints = [{values(name for name, _ in model.joints)}]
        uniform matrix4d[] bindTransforms = [{bindings}]
        uniform matrix4d[] restTransforms = [{rest}]
    }}
    def Mesh "Armor" (prepend apiSchemas = ["SkelBindingAPI", "MaterialBindingAPI"]) {{
        rel skel:skeleton = </Titan/Rig>
        rel material:binding = </Titan/Finish>
        matrix4d primvars:skel:geomBindTransform = {values([translation((0, 0, 0))])}
        int[] primvars:skel:jointIndices = [{values(joints)}] (
            elementSize = 2
            interpolation = "vertex"
        )
        float[] primvars:skel:jointWeights = [{values(amounts)}] (
            elementSize = 2
            interpolation = "vertex"
        )
        point3f[] points = [{values(vertices)}]
        normal3f[] normals = [{values(normals)}] (interpolation = "vertex")
        texCoord2f[] primvars:st = [{values(uv_data)}] (interpolation = "vertex")
        int[] faceVertexCounts = [{values([3] * (count//3))}]
        int[] faceVertexIndices = [{values(range(count))}]
        float3[] extent = [{values(bounds)}]
        uniform token subdivisionScheme = "none"
    }}
    def Material "Finish" {{
        token outputs:surface.connect = </Titan/Finish/Surface.outputs:surface>
        def Shader "Surface" {{
            uniform token info:id = "UsdPreviewSurface"
            token outputs:surface
            float inputs:roughness = .88
{atlas}
    }}
}}
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--guide", type=Path)
    inputs = parser.add_mutually_exclusive_group()
    inputs.add_argument("--paint", type=Path, help="high-resolution texture in the original paint layout")
    inputs.add_argument("--atlas", type=Path, help="existing atlas in the packed layout")
    parser.add_argument("--atlas-output", type=Path, help="write the rebaked atlas")
    parser.add_argument("--model", type=Path)
    args = parser.parse_args()
    if args.atlas_output and not args.paint:
        parser.error("--atlas-output requires --paint")
    model = model_titan()
    painted = model.charts
    for chart in painted:
        chart.measure()
    model.charts, paint_indices = packable_charts(painted)
    layout = packed_layout(model.charts)
    print(f"Packed {len(model.charts)} UV islands at {layout.density} texels per model unit")
    atlas = None
    if args.paint:
        source = paint_layout(painted)
        atlas = bake_atlas(model.charts, paint_indices, painted, source, layout, args.paint)
        if args.atlas_output:
            atlas.save(args.atlas_output, optimize=True)
    if args.guide:
        paint_guide(model.charts, layout, args.guide)
    if args.model:
        with tempfile.TemporaryDirectory(prefix="titan-") as directory:
            directory = Path(directory)
            (directory / "Titan.usda").write_text(stage(model, layout, bool(atlas or args.atlas)))
            subprocess.run(["xcrun", "usdcat", "Titan.usda", "-o", "Titan.usdc"], cwd=directory, check=True)
            files = ["Titan.usdc"]
            atlas_path = directory / "TitanAtlas.png"
            if args.atlas:
                shutil.copyfile(args.atlas, atlas_path)
            if atlas:
                atlas.save(atlas_path, optimize=True)
            if atlas_path.is_file():
                files.append("TitanAtlas.png")
            subprocess.run(["xcrun", "usdzip", str(args.model.resolve()), *files], cwd=directory, check=True)


if __name__ == "__main__":
    main()
