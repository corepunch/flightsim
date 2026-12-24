"""Low-poly enemy geometry, UV packing, and skinned USDZ export."""
import math
import shutil
import subprocess
import tempfile
from collections import deque
from dataclasses import dataclass, field
from pathlib import Path

ATLAS_SIZE = 256
BLEED = 2
UP = (0, 1, 0)


COLORS = {
    "armor": "#536e75", "flank": "#405969", "visor": "#7f3431", "vents": "#504e4a",
    "plate": "#7e8890", "warning": "#a47639", "joint": "#63676b", "piston": "#889997",
    "rubber": "#343739", "green optic": "#82a259", "amber optic": "#c67844",
    "membrane": "#688997", "violet optic": "#a878bc",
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
    corner_normals: dict = field(default_factory=dict)

    def extend(self, points, weights, uv, center):
        normal = cross(sub(points[1], points[0]), sub(points[2], points[0]))
        if dot(normal, sub(average(points), center)) < 0:
            points, weights, uv = points[::-1], weights[::-1], uv[::-1]
        self.faces.append((points, weights, uv))

    def measure(self):
        u, v = zip(*(point for _, _, uv in self.faces for point in uv))
        self.bounds = (min(u), min(v), max(u) - min(u), max(v) - min(v))


def split_belt(chart):
    # Cut a wrapped strip opposite its existing seam, between facets.
    seam = chart.bounds[0] + chart.bounds[2] * .5
    pieces = [Chart(chart.name + " left", chart.surface), Chart(chart.name + " right", chart.surface)]
    for face in chart.faces:
        u = [p[0] for p in face[2]]
        if min(u) + 1e-6 < seam < max(u) - 1e-6:
            raise ValueError(f"{chart.name} must split along a facet edge")
        pieces[int(sum(u)/len(u) > seam)].faces.append(face)
    for piece in pieces:
        piece.measure()
    return pieces


def split_charts(painted, split_parts):
    charts, paint_indices = [], []
    for i, chart in enumerate(painted):
        pieces = split_belt(chart) if chart.name in split_parts else [chart]
        charts.extend(pieces)
        paint_indices.extend([i] * len(pieces))
    return charts, paint_indices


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


class EnemyMesh:
    def __init__(self, name, root, origin):
        self.name = name
        self.joints = [(root, origin)]
        self.charts = []

    def chart(self, name, surface):
        chart = Chart(name, surface)
        self.charts.append(chart)
        return chart

    def joint(self, name, position):
        self.joints.append((self.joints[0][0] + "/" + name, position))
        return len(self.joints) - 1


def rigid(bone):
    return ((bone, bone), (1., 0.))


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


def end_names(part):
    return (part + " base", {"Carapace": "Dorsal", "Sensor cowling": "Visor"}.get(part, part + " end"))


def loft(model, name, rings, matrix, weights, side, caps, tip=None):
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
    base, end = end_names(name)
    model.chart(base, caps[0]).extend(
        points[0], [weights[0]] * len(middle), [(u, v) for u, v, _ in rings[0]], average(centers),
    )
    chart = model.chart(end, caps[1])
    end_uv = [(u, v) for u, v, _ in rings[-1]]
    if tip is None:
        chart.extend(points[-1], [weights[-1]] * len(middle), end_uv, average(centers))
    else:
        position, weight = tip
        # Map the tapered triangles into the old cap island. The tip vertex
        # follows the IK contact, and the rim remains rigid to the shin.
        center = average(end_uv)
        for i in range(len(end_uv)):
            j = (i + 1) % len(end_uv)
            chart.extend([points[-1][i], points[-1][j], position],
                         [weights[-1], weights[-1], weight],
                         [end_uv[i], end_uv[j], center], centers[-1])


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


def contact_length(rect, used):
    w, h = rect.right - rect.x, rect.bottom - rect.y
    score = (h if rect.x == 0 or rect.right == ATLAS_SIZE else 0)
    score += w if rect.y == 0 or rect.bottom == ATLAS_SIZE else 0
    for other in used:
        if rect.x == other.right or rect.right == other.x:
            score += max(0, min(rect.bottom, other.bottom) - max(rect.y, other.y))
        if rect.y == other.bottom or rect.bottom == other.y:
            score += max(0, min(rect.right, other.right) - max(rect.x, other.x))
    return score


def pack_rectangles(sizes, order, *, prefer_contact=False):
    # Keep maximal empty rectangles so smaller islands can fill gaps.
    free = [Rect(0, 0, ATLAS_SIZE, ATLAS_SIZE)]
    used = []
    islands = [None] * len(sizes)
    for i in order:
        width, height = sizes[i]
        best = None
        for rect in free:
            for w, h, turned in ((width, height, False), (height, width, True)):
                dx, dy = rect.right - rect.x - w, rect.bottom - rect.y - h
                if dx < 0 or dy < 0:
                    continue
                candidate = Rect(rect.x, rect.y, rect.x + w, rect.y + h)
                score = (-contact_length(candidate, used), rect.y, rect.x, turned) if prefer_contact else (
                    min(dx, dy), max(dx, dy), rect.y, rect.x, turned,
                )
                if best is None or score < best[0]:
                    best = (score, candidate)
        if best is None:
            return None
        score, placed = best
        islands[i] = Island(placed.x + BLEED, placed.y + BLEED, score[-1])
        used.append(placed)
        remaining = list(dict.fromkeys(piece for rect in free for piece in rect.subtract(placed)))
        free = [rect for rect in remaining
                if not any(other != rect and other.contains(rect) for other in remaining)]
    return tuple(islands)


def packed_layout(charts, *, try_contact=False):
    for density in range(120, 10, -1):
        sizes = [tuple(math.ceil(n * density) + 2 * BLEED for n in chart.bounds[2:]) for chart in charts]
        if sum(w*h for w, h in sizes) > ATLAS_SIZE**2 or any(max(size) > ATLAS_SIZE for size in sizes):
            continue
        for key in (lambda size: (max(size), min(size)), lambda size: (math.prod(size), max(size))):
            order = sorted(range(len(sizes)), key=lambda i: key(sizes[i]), reverse=True)
            islands = pack_rectangles(sizes, order)
            if islands:
                return Layout(density, islands)
        if try_contact:
            order = sorted(range(len(sizes)), key=lambda i: sizes[i], reverse=True)
            islands = pack_rectangles(sizes, order, prefer_contact=True)
            if islands:
                return Layout(density, islands)
    raise ValueError("UV islands do not fit the enemy atlas")


def bleed_island(patch, mask):
    # Extend chart edges into their two-texel gutter for filtered sampling.
    # Leave the rest of the atlas clear, including the corners of tapered islands.
    from PIL import Image
    w, h = patch.size
    filled = bytearray(mask.tobytes())
    pixels = patch.load()
    queue = deque(i for i, pixel in enumerate(filled) if pixel)
    for _ in range(BLEED):
        for _ in range(len(queue)):
            i = queue.popleft()
            y, x = divmod(i, w)
            for dx, dy in ((-1, 0), (1, 0), (0, -1), (0, 1), (-1, -1), (1, -1), (-1, 1), (1, 1)):
                u, v = x + dx, y + dy
                if 0 <= u < w and 0 <= v < h:
                    neighbor = v*w + u
                    if not filled[neighbor]:
                        filled[neighbor] = 255
                        pixels[u, v] = pixels[x, y]
                        queue.append(neighbor)
    return Image.frombytes("L", (w, h), bytes(filled))


def bake_atlas(charts, paint_indices, painted, source, target, paint_path):
    from PIL import Image, ImageDraw
    with Image.open(paint_path) as file:
        paint = file.convert("RGB")
    atlas = Image.new("RGB", (ATLAS_SIZE, ATLAS_SIZE), "#292930")
    scale_x, scale_y = (n / ATLAS_SIZE for n in paint.size)
    samples = 4
    for chart, paint_index, new in zip(charts, paint_indices, target.islands):
        original, old = painted[paint_index], source.islands[paint_index]
        u, v, width, height = chart.bounds
        w, h = width * target.density, height * target.density
        origin = (new.x - BLEED, new.y - BLEED)

        def from_patch(x, y):
            # Undo destination packing in chart space, then redo the
            # original packing, including its independent quarter-turn.
            i, j = ((x / samples - BLEED) / target.density,
                    (y / samples - BLEED) / target.density)
            uv = (u + j, v + height - i) if new.turned else (u + i, v + j)
            (px, py), = old.coordinates(original, [uv], source.density)
            return px * scale_x, py * scale_y

        x0, y0 = from_patch(0, 0)
        x1, y1 = from_patch(1, 0)
        x2, y2 = from_patch(0, 1)
        affine = (x1-x0, x2-x0, x0, y1-y0, y2-y0, y0)
        if new.turned:
            w, h = h, w
        size = (math.ceil(w) + 2*BLEED, math.ceil(h) + 2*BLEED)
        patch = paint.transform(tuple(n*samples for n in size), Image.Transform.AFFINE,
                                affine, resample=Image.Resampling.BICUBIC)
        patch = patch.resize(size, Image.Resampling.BOX)
        mask = Image.new("L", size)
        draw = ImageDraw.Draw(mask)
        for _, _, uv in chart.faces:
            local = [sub(p, origin) for p in new.coordinates(chart, uv, target.density)]
            draw.polygon(local, fill=255)
        atlas.paste(patch, origin, bleed_island(patch, mask))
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


def smooth_shell_sides(chart, crease_angle):
    """Blend the quads of a loft across atlas seams, keeping polygon caps flat."""
    edges, contributions, normals = {}, {}, {}
    for face, (points, weights, _) in enumerate(chart.faces):
        if len(points) != 4:
            continue
        a, b, c, d = points
        normal = normals[face] = unit(cross(sub(c, a), sub(d, b)))
        vertices = list(zip(points, weights))
        for i, vertex in enumerate(vertices):
            # Weight by the corner angle so the triangulation diagonal
            # doesn't give one end of a panel twice the influence.
            u = unit(sub(points[i-1], points[i]))
            v = unit(sub(points[(i+1)%4], points[i]))
            angle = math.acos(max(-1., min(1., dot(u, v))))
            contributions[face, i] = scale(normal, angle)
            edge = tuple(sorted((vertex, vertices[i-1])))
            ends = (i, (i-1)%4) if vertex == edge[0] else ((i-1)%4, i)
            edges.setdefault(edge, []).append((face, ends))

    # Join the two corners at each end of a shared edge. Matching positions
    # alone would also weld separate plates and independently moving joints.
    links = {corner: [] for corner in contributions}
    limit = math.cos(math.radians(crease_angle))
    for faces in edges.values():
        if len(faces) != 2:
            continue
        (a, ends_a), (b, ends_b) = faces
        if dot(normals[a], normals[b]) >= limit:
            for i, j in zip(ends_a, ends_b):
                links[a, i].append((b, j))
                links[b, j].append((a, i))

    chart.corner_normals.clear()
    while links:
        todo = [next(iter(links))]
        fan = []
        total = (0., 0., 0.)
        while todo:
            corner = todo.pop()
            if corner in links:
                todo.extend(links.pop(corner))
                fan.append(corner)
                total = add(total, contributions[corner])
        normal = unit(total)
        for corner in fan:
            chart.corner_normals[corner] = normal


def chart_normals(chart):
    """Average side-face normals by position across UV seams, not across caps."""
    summed = {}
    for points, _, _ in chart.faces:
        # A polygon contributes once per vertex (not once per fan triangle).
        area = (0., 0., 0.)
        for i in range(1, len(points) - 1):
            area = add(area, cross(sub(points[i], points[0]), sub(points[i+1], points[0])))
        for point in points:
            key = tuple(round(v, 8) for v in point)
            summed[key] = add(summed.get(key, (0., 0., 0.)), area)
    return {key: unit(normal) for key, normal in summed.items() if dot(normal, normal) > 1e-20}


def stage(model, layout, textured, *, smooth_charts=()):
    vertices, uv_data, normals, joints, amounts = [], [], [], [], []
    smooth_charts = frozenset(smooth_charts)
    for chart, island in zip(model.charts, layout.islands):
        smooth = chart_normals(chart) if chart.name in smooth_charts else None
        for face, (points, weights, uv) in enumerate(chart.faces):
            pixels = island.coordinates(chart, uv, layout.density)
            for i in range(1, len(points) - 1):
                triangle = (0, i, i+1)
                a, b, c = (points[k] for k in triangle)
                normal = unit(cross(sub(b, a), sub(c, a)))
                for k in triangle:
                    vertices.append(points[k])
                    u, v = pixels[k]
                    uv_data.append((u / ATLAS_SIZE, 1 - v / ATLAS_SIZE))
                    key = tuple(round(v, 8) for v in points[k]) if smooth else None
                    normals.append(smooth.get(key, normal) if smooth else chart.corner_normals.get((face, k), normal))
                    joints.extend(weights[k][0])
                    amounts.extend(weights[k][1])
    bounds = tuple(tuple(fn(axis) for axis in zip(*vertices)) for fn in (min, max))
    count = len(vertices)
    bindings = values(translation(p) for _, p in model.joints)
    rest = values(translation(sub(p, model.joints[0][1]) if i else p) for i, (_, p) in enumerate(model.joints))
    atlas = f'''
            color3f inputs:diffuseColor.connect = </{model.name}/Finish/Atlas.outputs:rgb>
        }}
        def Shader "UV" {{
            uniform token info:id = "UsdPrimvarReader_float2"
            string inputs:varname = "st"
            float2 outputs:result
        }}
        def Shader "Atlas" {{
            uniform token info:id = "UsdUVTexture"
            asset inputs:file = @Atlas.png@
            token inputs:sourceColorSpace = "sRGB"
            float2 inputs:st.connect = </{model.name}/Finish/UV.outputs:result>
            float3 outputs:rgb
        }}
''' if textured else '''
            color3f inputs:diffuseColor = (.26, .36, .39)
        }
'''
    print(f"{count//3} triangles, {len(model.joints)} joints")
    return f'''#usda 1.0
(
    defaultPrim = "{model.name}"
    upAxis = "Y"
    metersPerUnit = 1
)
def SkelRoot "{model.name}" {{
    def Skeleton "Rig" {{
        uniform token[] joints = [{values(name for name, _ in model.joints)}]
        uniform matrix4d[] bindTransforms = [{bindings}]
        uniform matrix4d[] restTransforms = [{rest}]
    }}
    def Mesh "Armor" (prepend apiSchemas = ["SkelBindingAPI", "MaterialBindingAPI"]) {{
        rel skel:skeleton = </{model.name}/Rig>
        rel material:binding = </{model.name}/Finish>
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
        token outputs:surface.connect = </{model.name}/Finish/Surface.outputs:surface>
        def Shader "Surface" {{
            uniform token info:id = "UsdPreviewSurface"
            token outputs:surface
            float inputs:roughness = .88
{atlas}
    }}
}}
'''


def package_model(model, layout, output, atlas=None, atlas_path=None, *, smooth_charts=()):
    with tempfile.TemporaryDirectory(prefix="enemy-") as directory:
        directory = Path(directory)
        (directory / "Model.usda").write_text(stage(model, layout, bool(atlas or atlas_path), smooth_charts=smooth_charts))
        subprocess.run(["xcrun", "usdcat", "Model.usda", "-o", "Model.usdc"], cwd=directory, check=True)
        files = ["Model.usdc"]
        texture = directory / "Atlas.png"
        if atlas_path:
            shutil.copyfile(atlas_path, texture)
        if atlas:
            atlas.save(texture, optimize=True)
        if texture.is_file():
            files.append(texture.name)
        subprocess.run(["xcrun", "usdzip", "Model.usdz", *files], cwd=directory, check=True)
        shutil.copyfile(directory / "Model.usdz", output)
