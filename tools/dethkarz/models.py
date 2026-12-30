"""Export the track list or the five LOD0 vehicle parts as a single glTF 2 file."""

import json
import math
import struct
from collections import Counter
from pathlib import PurePosixPath as Path

from library import png_name
from mesh import decode, matrix

MODEL_FIELDS = "file parts triangles zero_area_omitted embedded_images unresolved".split()
MATERIAL_FIELDS = "model material_index name flags png status".split()


def gl(vector):
    x, y, z = vector
    return x, z, -y


def orient(vector, transform, point):
    if transform is None:
        return gl(vector)
    # DK23 part matrices store the Y and Z basis rows swapped.
    x, y, z = vector
    m = transform
    return gl(x*m[i] + y*m[i+8] + z*m[i+4] + (m[i+12] if point else 0) for i in range(3))


def nonempty(a, b, c):
    x, y, z = (b[i] - a[i] for i in range(3))
    u, v, w = (c[i] - a[i] for i in range(3))
    return y*w != z*v or z*u != x*w or x*v != y*u


def vertex_record(vertex, face_normal, transform):
    normal = vertex[3:6]
    if math.hypot(*normal) < 1e-8:
        normal = face_normal
    normal = orient(normal, transform, False)
    length = math.hypot(*normal)
    if not length:
        raise ValueError("Nondegenerate face has no usable normal")
    return (*orient(vertex[:3], transform, True), *(x/length for x in normal), *vertex[6:])


class Scene:
    def __init__(self, library, folder, label):
        self.library, self.folder, self.label = library, folder, label
        self.doc = dict(asset=dict(version="2.0", generator="Dethkarz disc extraction"), scene=0,
                        scenes=[dict(name=label, nodes=[])], nodes=[], meshes=[], materials=[],
                        images=[], textures=[], accessors=[], bufferViews=[])
        self.data = bytearray()
        self.materials = {}
        self.textures = {}
        self.groups = {}
        self.counts = Counter()
        self.bindings = []

    def add(self, path):
        data = self.library.read(path)
        try:
            vertices, faces, materials = decode(data)
            transform = matrix(data)
        except ValueError as exc:
            raise ValueError(f"{path} — {exc}") from exc
        self.counts["parts"] += 1
        cursor = 0
        for start, end, stem, tint, transparency, _, flags, _ in materials:
            if start != cursor:
                raise ValueError(f"Noncontiguous face ranges in {path}")
            cursor = end + 1
            key = (stem.lower(), tint, transparency if flags & 1 else 0, flags)
            if not all(0 <= x <= 1 for x in (*tint, key[2])):
                raise ValueError(f"Invalid material color in {path}")
            for face in faces[start:end+1]:
                triangle = [vertices[i] for i in face[:3]]
                if not nonempty(*triangle):
                    self.counts["degenerate"] += 1
                    continue
                if key not in self.groups:
                    self.groups[key] = ({}, bytearray())
                records, indices = self.groups[key]
                tri = []
                for vertex in triangle:
                    record = vertex_record(vertex, face[3:], transform)
                    tri.append(records.setdefault(record, len(records)))
                if len(records) > 65535:
                    raise ValueError(f"Material exceeds 16-bit index limit in {path}")
                indices.extend(struct.pack("<3H", *tri))
                self.counts["triangles"] += 1
        if cursor != len(faces):
            raise ValueError(f"Unassigned triangles in {path}")

    def append(self, section, **entry):
        entries = self.doc[section]
        entries.append(entry)
        return len(entries) - 1

    def view(self, data, **extra):
        offset = len(self.data)
        self.data.extend(data)
        self.data.extend(b"\0" * (-len(self.data) % 4))
        return self.append("bufferViews", buffer=0, byteOffset=offset, byteLength=len(data), **extra)

    def accessor(self, view, offset, component, count, kind, **extra):
        return self.append("accessors", bufferView=view, byteOffset=offset, componentType=component,
                           count=count, type=kind, **extra)

    def texture(self, name, keyed):
        key = name, keyed
        if key not in self.textures:
            data, alpha = self.library.png(name, keyed)
            image = self.append("images", name=png_name(name), bufferView=self.view(data), mimeType="image/png")
            self.textures[key] = self.append("textures", source=image), alpha
        return self.textures[key]

    def material(self, key):
        if key in self.materials:
            return self.materials[key]
        stem, tint, transparency, flags = key
        source = self.library.resolve(self.folder, stem) if stem else None
        pbr = dict(baseColorFactor=[*tint, 1-transparency], metallicFactor=0, roughnessFactor=1)
        material = dict(name=stem or "Solid", pbrMetallicRoughness=pbr, doubleSided=bool(flags & 2))
        alpha = False
        if source:
            index, alpha = self.texture(source, bool(flags & 8))
            pbr["baseColorTexture"] = dict(index=index)
        elif stem:
            self.counts["missing"] += 1
        if flags & 8:
            material["alphaMode"] = "MASK"
        elif flags & 1 or alpha:
            material["alphaMode"] = "BLEND"
        index = self.append("materials", **material)
        status = "matched" if source else ("unresolved" if stem else "solid")
        self.bindings.append((self.label, index, stem, flags, png_name(source) if source else "", status))
        self.materials[key] = index
        return index

    def finish_mesh(self, label, translation=(0, 0, 0)):
        primitives = []
        for key, (records, indices) in self.groups.items():
            n = len(records)
            data = bytearray(n * 32)
            for record, i in records.items():
                struct.pack_into("<8f", data, 32*i, *record)
            view = self.view(data, byteStride=32, target=34962)
            low = [min(v[i] for v in records) for i in range(3)]
            high = [max(v[i] for v in records) for i in range(3)]
            attrs = dict(POSITION=self.accessor(view, 0, 5126, n, "VEC3", min=low, max=high),
                         NORMAL=self.accessor(view, 12, 5126, n, "VEC3"),
                         TEXCOORD_0=self.accessor(view, 24, 5126, n, "VEC2"))
            idx = self.accessor(self.view(indices, target=34963), 0, 5123, len(indices)//2, "SCALAR")
            primitives.append(dict(attributes=attrs, indices=idx, material=self.material(key)))
        if not primitives:
            raise ValueError(f"Empty mesh {label}")
        node = self.append("nodes", name=label, mesh=len(self.doc["meshes"]), translation=gl(translation))
        self.doc["scenes"][0]["nodes"].append(node)
        self.append("meshes", name=label, primitives=primitives)
        self.groups.clear()

    def write(self, stream):
        self.doc["buffers"] = [dict(byteLength=len(self.data))]
        for name in ("textures", "images"):
            if not self.doc[name]:
                del self.doc[name]
        text = json.dumps(self.doc, separators=(",", ":"), allow_nan=False).encode()
        text += b" " * (-len(text) % 4)
        stream.write(struct.pack("<4sIII4s", b"glTF", 2, 28+len(text)+len(self.data), len(text), b"JSON"))
        stream.write(text)
        stream.write(struct.pack("<I4s", len(self.data), b"BIN\0"))
        stream.write(self.data)

    def summary(self, path):
        c = self.counts
        return (path, c["parts"], c["triangles"], c["degenerate"], len(self.textures), c["missing"])


def track(library, label, source):
    src = Path(source)
    scene = Scene(library, src.parent, label)
    names = library.read(src.with_suffix(".lst")).decode("latin1").splitlines()
    for name in names:
        if name.strip():
            scene.add(src.parent / (name.strip() + ".dk4"))
    scene.finish_mesh(label)
    return scene


def car(library, label, source):
    folder = Path(source).parent
    scene = Scene(library, folder, label)
    config = {}
    for line in library.read(source).decode("latin1").splitlines():
        fields = line.lower().split()
        if len(fields) >= 2 and "place" in fields[0]:
            config[fields[0]] = float(fields[1].rstrip("f"))
    for part in ("Carbody", "Wheelfl", "Wheelfr", "Wheelrl", "Wheelrr"):
        path = folder / part / "lod0.dk4"
        if str(path).lower() not in library.paths:
            path = path.with_suffix(".dk3")
        scene.add(path)
        xyz = (0, 0, 0)
        if part.startswith("Wheel"):
            axle, side = part[-2:]
            try:
                x, y, z = (config[axle + "wplace" + axis] for axis in "xyz")
            except KeyError as exc:
                raise ValueError(f"Missing wheel position {exc} in {source}") from exc
            xyz = (x, y if side == "l" else -y, z)
        scene.finish_mesh(part, xyz)
    return scene
