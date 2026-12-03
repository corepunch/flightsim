#!/usr/bin/env python3
"""Generate an original flyover landscape. Requires NumPy and Pillow."""

import argparse
import io
import json
from pathlib import Path
import shutil
import struct

import numpy as np
from PIL import Image


SIDE = 1536  # metres
TEXTURE_SIZE = 4096
HEIGHT_SIZE = 513


def noise(rng, columns, rows, width, height):
    samples = rng.uniform(-1, 1, (rows, columns)).astype(np.float32)
    return np.asarray(Image.fromarray(samples).resize((width, height), Image.Resampling.BICUBIC))


def smoothstep(low, high, value):
    t = np.clip((value - low) / (high - low), 0, 1)
    return t * t * (3 - 2 * t)


class River:
    def __init__(self, rng):
        self.bend, self.detail = rng.uniform(-0.45, 0.45, 2)
        self.confluence = rng.uniform(-140, 50)

    def center(self, z):
        return (30 + 111 * np.sin(z / 231 + 0.4 + self.bend) + 52 * np.sin(z / 115 - 0.6)
                + 12 * np.sin(z / 47 + self.detail) + 4.5 * np.sin(z / 16) + 2.2 * np.sin(z / 7))

    def branch_center(self, x):
        return self.confluence + 0.23 * x + 23 * np.sin(x / 68) + 8 * np.sin(x / 29 + self.detail)

    def edge(self, x, z):
        center = self.center(z)
        half_width = 17 + 6 * np.sin(z / 103 + 0.8) + 4 * np.sin(z / 37) + 1.6 * np.sin(z / 9)
        main = half_width - np.abs(x - center)
        branch_width = 9 + 3 * np.sin(x / 51) + 1.4 * np.sin(x / 13)
        tributary = np.minimum(branch_width - np.abs(z - self.branch_center(x)), center - x + half_width * 0.5)
        return np.maximum(main, tributary)


def make_height(rng, river, side):
    line = np.linspace(-side / 2, side / 2, HEIGHT_SIZE, dtype=np.float32)
    x, z = line[None, :], line[:, None]
    center = river.center(z)
    branch_distance = np.hypot(z - river.branch_center(x), np.maximum(0, x - center))
    valley_distance = np.minimum(np.abs(x - center), branch_distance)
    floodplain = smoothstep(48, 102, valley_distance)
    bedrock = noise(rng, 14, 14, HEIGHT_SIZE, HEIGHT_SIZE)
    fractures = noise(rng, 51, 51, HEIGHT_SIZE, HEIGHT_SIZE)
    erosion = noise(rng, 115, 115, HEIGHT_SIZE, HEIGHT_SIZE)
    uplands = 46 * smoothstep(0.27, 0.65, bedrock + 0.46 * fractures)

    def escarpment(cx, cz, width, length, rise):
        radius = np.hypot((x - cx + 0.26 * (z - cz)) / width, (z - cz) / length)
        edge = 1 - radius + 0.12 * fractures + 0.045 * erosion
        top = smoothstep(-0.10, 0.16, edge)
        talus = smoothstep(-0.43, -0.02, edge)
        return rise * (0.23 * talus + 0.77 * top)

    near = escarpment(310, 465, 113, 159, 39)
    far = escarpment(590, 45, 205, 132, 53)
    west = escarpment(-330, 205, 185, 225, 47)
    relief = np.maximum.reduce((uplands, near, far, west))
    return 7 + floodplain * np.maximum(0, relief + np.minimum(relief / 5, 2.8) * erosion)


def make_texture(rng, height, river, canopy_rng, side, texture_size):
    slope_z, slope_x = np.gradient(height, side / (HEIGHT_SIZE - 1))
    shade = np.clip(-0.55 * slope_x + 0.45 * slope_z, -0.62, 0.52)
    slope = np.hypot(slope_x, slope_z)
    cover = noise(rng, 11, 12, 513, 513) + 0.36 * noise(rng, 40, 35, 513, 513)
    color_layers = [Image.fromarray(layer).resize((texture_size, texture_size), Image.Resampling.BICUBIC)
                    for layer in (shade, slope, cover)]
    grain = [Image.fromarray(rng.uniform(-1, 1, (n, n)).astype(np.float32))
             for n in (112, 384, 1152, 3072)]
    canopy_samples = canopy_rng.uniform(-1, 1, (texture_size + 4, texture_size + 4)).astype(np.float32)
    texture = Image.new("RGB", (texture_size, texture_size))
    water_mask = Image.new("L", texture.size)
    line = (np.arange(texture_size, dtype=np.float32) + 0.5) * side / texture_size - side / 2
    x = line[None, :]
    for first in range(0, texture_size, 128):
        last = first + 128
        z = line[first:last, None]
        light, steepness, vegetation = (np.asarray(layer.crop((0, first, texture_size, last)))
                                        for layer in color_layers)
        texture_noise = np.zeros_like(vegetation)
        for layer, strength in zip(grain, (3, 5, 11, 9)):
            size = layer.width
            strip = layer.resize((texture_size, last - first), Image.Resampling.BICUBIC,
                                 box=(0, first * size / texture_size, size, last * size / texture_size))
            texture_noise += strength * np.asarray(strip)
        edge = river.edge(x, z) + 0.047 * texture_noise
        wet = smoothstep(-0.65, 0.65, edge)
        sand = smoothstep(-5, -0.65, edge) * (0.2 + 0.18 * np.sin(z * 0.17 + x * 0.13))
        meadow = smoothstep(0.39, 0.91, vegetation + 0.005 * texture_noise)
        rock = smoothstep(0.34, 0.67, steepness + 0.006 * texture_noise) * smoothstep(8, 29, -edge)
        # Neighboring texels form a crown. The darker surround keeps adjacent crowns distinct.
        samples = canopy_samples[first:last + 4]
        vertical = samples[2:-2] + 0.23 * (samples[1:-3] + samples[3:-1]) - 0.10 * (samples[:-4] + samples[4:])
        canopy = vertical[:, 2:-2] + 0.23 * (vertical[:, 1:-3] + vertical[:, 3:-1]) - 0.10 * (vertical[:, :-4] + vertical[:, 4:])
        crown_contrast = 29 * canopy * (1 - 0.63 * meadow)
        ground = np.array([43, 49, 32]) + meadow[..., None] * [20, 17, 10]
        ground += rock[..., None] * [16, 13, 14]
        hill_shade = 42 * np.minimum(light, 0) + 16 * np.maximum(light, 0)
        ground += (texture_noise + crown_contrast + hill_shade)[..., None]
        ground = ground * (1 - sand[..., None]) + np.array([99, 91, 73]) * sand[..., None]
        texture.paste(Image.fromarray(np.uint8(np.clip(ground, 0, 255))), (0, first))
        water_mask.paste(Image.fromarray(np.uint8(np.rint(wet * 255))), (0, first))
    return texture, water_mask, cover


def make_terrain_atlas(rng, cover, output):
    pitch, gutter, columns = 64, 2, 32
    interior = pitch - 2 * gutter
    edge = np.linspace(0, 1, interior, dtype=np.float32)
    interior_weight = smoothstep(0, 0.14, np.minimum(edge, 1 - edge))
    interior_weight = interior_weight[:, None] * interior_weight[None, :]
    seam = noise(rng, 29, 29, interior, interior).copy()
    seam[:, -1] = seam[:, 0]
    seam[-1, :] = seam[0, :]
    atlas = Image.new("RGB", (columns * pitch, columns * pitch))
    for tile in range(columns ** 2):
        # A four-bit meadow pattern controls the tile's corners. Every variant of
        # that pattern shares its edge colors with neighboring tiles.
        corners = np.array([(tile >> bit) & 1 for bit in range(4)]).reshape(2, 2)
        meadow = (1 - edge[:, None]) * (corners[0, 0] * (1 - edge) + corners[0, 1] * edge)
        meadow += edge[:, None] * (corners[1, 0] * (1 - edge) + corners[1, 1] * edge)
        canopy = noise(rng, 39, 39, interior, interior).copy()
        canopy += 0.42 * noise(rng, 17, 17, interior, interior)
        grain = 31 * (seam * (1 - interior_weight) + canopy * interior_weight)
        color = np.array([43, 49, 32]) + meadow[..., None] * [35, 29, 17]
        color += grain[..., None] * (1 - 0.58 * meadow[..., None])
        image = np.uint8(np.clip(color, 0, 255))
        padded = np.pad(image, ((gutter, gutter), (gutter, gutter), (0, 0)), mode="edge")
        atlas.paste(Image.fromarray(padded), (tile % columns * pitch, tile // columns * pitch))
    corners = (cover[::2, ::2] > 0.60).astype(np.uint16)
    layout = corners[:-1, :-1] | (corners[:-1, 1:] << 1) | (corners[1:, :-1] << 2) | (corners[1:, 1:] << 3)
    layout |= rng.integers(0, 64, layout.shape, dtype=np.uint16) << 4
    Image.fromarray(layout.astype("<u2")).save(output / "atlas-layout.png")
    atlas.save(output / "terrain-atlas-2k.png")
    return atlas, layout


def make_shoreline_atlas(river, side, path, rng):
    pitch, gutter, columns = 64, 2, 32
    cells = (HEIGHT_SIZE - 1) // 2
    width = side / cells
    world = np.arange(cells) * width - side / 2
    center_edge = river.edge(world[None, :] + width / 2, world[:, None] + width / 2)
    layout = (center_edge > 0).astype(np.uint16)
    tiles = [Image.new("RGB", (pitch, pitch)), Image.new("RGB", (pitch, pitch), (255, 0, 0))]
    coords = np.linspace(0, width, pitch - 2 * gutter)
    patch_spacing = 9  # metres between variations in the exposed bank
    patch_count = int(np.ceil(side / patch_spacing)) + 2
    bank_patches = rng.uniform(-1, 1, (patch_count, patch_count))
    # Even on the fastest bends the shoreline moves by less than two cell widths
    # from a cell center to its corners. The extra margin includes the dry bank.
    for row, col in zip(*np.where(np.abs(center_edge) < 2.3 * width)):
        x, z = world[col] + coords[None, :], world[row] + coords[:, None]
        edge = river.edge(x, z)
        wet = edge >= 0
        if wet.all():
            layout[row, col] = 1
            continue
        patch_x, patch_z = (x + side / 2) / patch_spacing, (z + side / 2) / patch_spacing
        ix, iz = patch_x.astype(int), patch_z.astype(int)
        u, v = smoothstep(0, 1, patch_x - ix), smoothstep(0, 1, patch_z - iz)
        near = (1 - u) * bank_patches[iz, ix] + u * bank_patches[iz, ix + 1]
        far = (1 - u) * bank_patches[iz + 1, ix] + u * bank_patches[iz + 1, ix + 1]
        exposed = smoothstep(-0.49, 0.60, (1 - v) * near + v * far)
        bank_width = 1.45 * exposed + 0.10 * np.sin(x * 0.75 + z * 0.58)
        bank = (edge >= -bank_width) & ~wet
        if not (wet.any() or bank.any()):
            layout[row, col] = 0
            continue
        # Red marks the half-opaque water texels. Green paints the dry bank into the base pass.
        image = np.uint8(np.stack((wet, bank, np.zeros_like(wet)), axis=-1)) * 255
        padded = np.pad(image, ((gutter, gutter), (gutter, gutter), (0, 0)), mode="edge")
        layout[row, col] = len(tiles)
        tiles.append(Image.fromarray(padded))
    rows = (len(tiles) + columns - 1) // columns
    atlas = Image.new("RGB", (columns * pitch, rows * pitch))
    for tile, image in enumerate(tiles):
        atlas.paste(image, (tile % columns * pitch, tile // columns * pitch))
    atlas.save(path)
    return layout, atlas.size


def write_preview_mesh(path, height, texture, side, layout=None, shoreline=None):
    line = np.linspace(-side / 2, side / 2, HEIGHT_SIZE, dtype=np.float32)
    x, z = np.meshgrid(line, line)
    positions = np.stack((x, height, z), axis=-1).astype("<f4")
    slope_z, slope_x = np.gradient(height, side / (HEIGHT_SIZE - 1))
    normals = np.stack((-slope_x, np.ones_like(height), -slope_z), axis=-1)
    normals = (normals / np.linalg.norm(normals, axis=-1, keepdims=True)).astype("<f4")
    uv = (np.stack((x, z), axis=-1) / side + 0.5).astype("<f4")
    top_left = np.arange(HEIGHT_SIZE ** 2, dtype="<u4").reshape(height.shape)[:-1, :-1]
    right, below = top_left + 1, top_left + HEIGHT_SIZE
    triangle_indices = np.stack((top_left, below, right, right, below, below + 1), axis=-1).astype("<u4")
    extras = ()
    attributes = {"POSITION": 0, "NORMAL": 1, "TEXCOORD_0": 2}
    if layout is not None:
        # The nine samples in each cell keep the original heightmap triangulation.
        # Duplicate shared vertices so every cell can point to its own atlas slot.
        local_x, local_z = np.meshgrid(np.arange(3), np.arange(3))
        tile_corner = top_left[::2, ::2, None]
        sample = tile_corner + local_x.ravel() + local_z.ravel() * HEIGHT_SIZE
        positions = positions.reshape(-1, 3)[sample]
        normals = normals.reshape(-1, 3)[sample]
        atlas_origin = np.stack((layout % 32, layout // 32), axis=-1) * 64
        tile_uv = 2.5 + 59 * np.stack((local_x.ravel(), local_z.ravel()), axis=-1) / 2
        uv = ((atlas_origin[..., None, :] + tile_uv) / 2048).astype("<f4")
        shoreline_layout, shoreline_size = shoreline
        shoreline_origin = np.stack((shoreline_layout % 32, shoreline_layout // 32), axis=-1) * 64
        shoreline_uv = ((shoreline_origin[..., None, :] + tile_uv) / shoreline_size).astype("<f4")
        tile_start = (np.arange(layout.size, dtype="<u4") * 9).reshape(layout.shape)[..., None]
        tile_faces = np.array([0, 3, 1, 1, 3, 4, 1, 4, 2, 2, 4, 5,
                               3, 6, 4, 4, 6, 7, 4, 7, 5, 5, 7, 8], dtype="<u4")
        triangle_indices = tile_start + tile_faces
        shade = 0.55 * normals[..., 0] - 0.45 * normals[..., 2]
        brightness = np.clip(0.94 + 0.92 * shade, 0.42, 1)
        steep = smoothstep(0.36, 0.78, 1 - normals[..., 1])
        tint = brightness[..., None] * (1 - steep[..., None] * [0.03, 0.15, 0.01])
        color = np.concatenate((tint, np.ones_like(brightness[..., None])), axis=-1).astype("<f4")
        extras = (shoreline_uv, color)
        attributes.update(TEXCOORD_1=4, COLOR_0=5)
    png = io.BytesIO()
    texture.save(png, format="PNG")
    binary = bytearray()
    views = []
    for data in (positions.tobytes(), normals.tobytes(), uv.tobytes(), triangle_indices.tobytes(),
                 png.getbuffer(), *(extra.tobytes() for extra in extras)):
        views.append({"buffer": 0, "byteOffset": len(binary), "byteLength": len(data)})
        binary.extend(data)
        binary.extend(bytes(-len(data) % 4))
    accessors = [
        {"bufferView": i, "componentType": 5126, "count": positions.size // 3, "type": style}
        for i, style in enumerate(("VEC3", "VEC3", "VEC2"))
    ]
    accessors[0].update(min=positions.reshape(-1, 3).min(axis=0).tolist(),
                        max=positions.reshape(-1, 3).max(axis=0).tolist())
    accessors.append({"bufferView": 3, "componentType": 5125, "count": triangle_indices.size, "type": "SCALAR"})
    accessors.extend({"bufferView": i, "componentType": 5126, "count": positions.size // 3, "type": style}
                     for i, style in zip(range(5, 5 + len(extras)), ("VEC2", "VEC4")))
    manifest = json.dumps({
        "asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [{"mesh": 0}],
        "meshes": [{"primitives": [{"attributes": attributes,
                                     "indices": 3, "material": 0}]}],
        "materials": [{"pbrMetallicRoughness": {"baseColorTexture": {"index": 0}, "metallicFactor": 0}}],
        "textures": [{"source": 0}], "images": [{"bufferView": 4, "mimeType": "image/png"}],
        "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(binary)}],
    }).encode()
    manifest += b" " * (-len(manifest) % 4)
    with path.open("wb") as stream:
        stream.write(struct.pack("<4sII", b"glTF", 2, 28 + len(manifest) + len(binary)))
        stream.write(struct.pack("<I4s", len(manifest), b"JSON"))
        stream.write(manifest)
        stream.write(struct.pack("<I4s", len(binary), b"BIN\0"))
        stream.write(binary)


def make_sky(rng):
    width, height = 768, 384
    horizon = np.linspace(0, 1, height, dtype=np.float32)[:, None, None]
    azimuth = np.linspace(0, 2 * np.pi, width, endpoint=False, dtype=np.float32)[None, :]
    elevation = horizon[..., 0]
    clouds = np.zeros((height, width), dtype=np.float32)
    for turns, detail in ((3, 0.44), (6, 0.30), (11, 0.18), (21, 0.09), (35, 0.045)):
        phases = rng.uniform(0, 2 * np.pi, 2)
        clouds += detail * np.cos(turns * azimuth + phases[0] + 1.8 * np.sin(turns * elevation + phases[1]))
    sky = np.array([68, 72, 97]) + horizon * [21, 21, 30]
    opacity = smoothstep(-0.55, 0.73, clouds)
    sky = sky + (opacity[..., None] - 0.5) * np.sin(np.pi * horizon) * 72
    haze = 0.76 * np.exp(-((horizon - 0.5) / 0.041) ** 2)
    sky = sky * (1 - haze) + np.array([108, 111, 143]) * haze
    return Image.fromarray(np.uint8(np.clip(sky, 0, 255)))


def write_pines(path, rng, height, cover, river, eye, target, side):
    spacing = 5
    # Keep one kilometre of forest on either side of the preview camera on larger maps.
    limit = side if side <= 2000 else 1000
    x_line = np.arange(max(-side / 2, eye[0] - limit) + spacing,
                       min(side / 2, eye[0] + limit) - spacing, spacing, dtype=np.float32)
    z_line = np.arange(max(-side / 2, eye[2] - limit) + spacing,
                       min(side / 2, eye[2] + limit) - spacing, spacing, dtype=np.float32)
    x, z = np.meshgrid(x_line, z_line)
    x += rng.uniform(-spacing * 0.4, spacing * 0.4, x.shape)
    z += rng.uniform(-spacing * 0.4, spacing * 0.4, z.shape)
    grid_x, grid_z = (x / side + 0.5) * (HEIGHT_SIZE - 1), (z / side + 0.5) * (HEIGHT_SIZE - 1)
    ix, iz = grid_x.astype(int), grid_z.astype(int)
    a, b, c, d = height[iz, ix], height[iz, ix + 1], height[iz + 1, ix], height[iz + 1, ix + 1]
    u, v = grid_x - ix, grid_z - iz
    y = np.where(u + v <= 1, a + u * (b - a) + v * (c - a), d + (1 - u) * (c - d) + (1 - v) * (b - d))
    probability = 0.82 - 0.81 * smoothstep(0.12, 0.91, cover[iz, ix])
    gradient = np.maximum.reduce((np.abs(a - b), np.abs(a - c), np.abs(d - b), np.abs(d - c)))
    eligible = (river.edge(x, z) < -5) & (gradient < 0.5 * side / (HEIGHT_SIZE - 1)) & (rng.random(x.shape) < probability)
    x, y, z = x[eligible], y[eligible] - 0.12, z[eligible]
    count = x.size
    tall = rng.uniform(2.7, 7.3, count)
    width = rng.uniform(0.38, 0.50, count) * tall
    heading = np.arctan2(target[2] - eye[2], target[0] - eye[0])
    angle = heading + np.pi / 2 + rng.uniform(-0.65, 0.65, count)
    dx, dz = np.cos(angle) * width, np.sin(angle) * width
    vertices = np.empty((count, 3, 9), dtype="<f4")
    vertices[..., :3] = np.stack((np.stack((x - dx, y, z - dz), axis=-1),
                                  np.stack((x + dx, y, z + dz), axis=-1),
                                  np.stack((x, y + tall, z), axis=-1)), axis=1)
    tint = rng.uniform(0.024, 0.050, count)
    vertices[..., 3:6] = tint[:, None, None] * np.array([[0.55, 0.72, 0.38], [0.65, 0.90, 0.44], [0.95, 1.20, 0.66]])
    vertices[..., 6] = 1
    variant = rng.integers(0, 4, count)
    gutter = 0.5 / 256
    vertices[..., 7] = (variant[:, None] + [gutter, 1 - gutter, 0.5]) / 4
    vertices[..., 8] = [1 - gutter, 1 - gutter, gutter]
    vertices.tofile(path)
    return count


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path)
    parser.add_argument("--seed", type=int, default=1904)
    parser.add_argument("--side", type=int, choices=(SIDE, 5120), default=5120, help="map width in metres")
    parser.add_argument("--texture-size", type=int, choices=(2048, TEXTURE_SIZE), default=2048)
    parser.add_argument("--atlas", action="store_true", help="reuse a 2K atlas across 20 metre terrain cells")
    args = parser.parse_args()
    if args.atlas and (args.side != 5120 or args.texture_size != 2048):
        parser.error("--atlas uses a 5120 metre map with a 2048 pixel atlas")
    args.output.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(args.seed)
    river = River(rng)
    height = np.rint(make_height(rng, river, args.side) * 100).astype("<u2")
    Image.fromarray(height).save(args.output / "heightmap.png")
    height = height.astype(np.float32) / 100
    texture, water_mask, cover = make_texture(rng, height, river, np.random.default_rng(args.seed + 1),
                                              args.side, args.texture_size)
    layout, shoreline = None, None
    water_name = "water-mask.png"
    if args.atlas:
        texture, layout = make_terrain_atlas(np.random.default_rng(args.seed + 2), cover, args.output)
        water_name = "shoreline-atlas.png"
        shoreline = make_shoreline_atlas(river, args.side, args.output / water_name, np.random.default_rng(args.seed + 3))
    else:
        texture.save(args.output / f"terrain-{args.texture_size // 1024}k.png")
        water_mask.save(args.output / water_name)
    write_preview_mesh(args.output / "terrain.glb", height, texture, args.side, layout, shoreline)
    make_sky(rng).save(args.output / "overcast.png")
    eye = [float(river.center(545)) - 47, 46, 545]
    target = [float(river.center(335)) + 42, 16, 335]
    atlas = "reference-conifers.png"
    shutil.copyfile(Path(__file__).with_name("Art") / atlas, args.output / atlas)
    count = write_pines(args.output / "pines.vertices", rng, height, cover, river, eye, target, args.side)
    look = {
        "eye": eye, "target": target, "verticalFov": 51, "farPlane": 1900,
        "terrainHeightScale": 1, "terrainAnisotropy": 8,
        "waterMask": water_name, "indexedShoreline": args.atlas,
        "fogColor": [0.32, 0.34, 0.44], "fogStart": 145, "fogEnd": 710,
        "skybox": "overcast.png", "pineVertices": "pines.vertices", "pineAtlas": atlas, "pineFarDistance": 550,
    }
    (args.output / "look.json").write_text(json.dumps(look, indent=2) + "\n")
    print(f"{args.side} m square, {args.texture_size}² color, {HEIGHT_SIZE}² elevation, {count:,} pines")


if __name__ == "__main__":
    main()
