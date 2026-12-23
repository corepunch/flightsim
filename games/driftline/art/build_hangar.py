#!/usr/bin/env python3
"""Build the Driftline station hangar bay as a textured OBJ.

Metres, +Y up, aperture toward -Z so a parked ship facing -Z can launch.
"""
from __future__ import annotations

import math
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "models"
MTL = "HangarBay.mtl"

# Signal Breach Cold Return: 256 px tiles at 64 texels per metre.
TEXELS_PER_METER = 64.0
PIXELS = {
    "Deck": (256, 256),
    "Bulkhead": (256, 256),
    "Hazard": (256, 32),
    "Marking": (256, 256),
    "Pad": (256, 256),
    "Vent": (256, 256),
    "Light": (64, 256),
}

# Interior volume.
X0, X1 = -36.0, 36.0
Y0, Y1 = 0.0, 16.0
Z0, Z1 = -48.0, 48.0
APERTURE_X = 14.0
APERTURE_Y = 12.0


class Mesh:
    def __init__(self) -> None:
        self.verts: list[tuple[float, float, float]] = []
        self.uvs: list[tuple[float, float]] = []
        self.faces: dict[str, list[tuple[int, int, int, int]]] = {}

    def add_quad(self, material: str, corners, uvs) -> None:
        ids = []
        for corner, uv in zip(corners, uvs):
            self.verts.append(corner)
            self.uvs.append(uv)
            ids.append(len(self.verts))
        a, b, c, d = ids
        self.faces.setdefault(material, []).append((a, b, c, d))

    def box_face(self, material, origin, u_axis, v_axis, tiles=None, fit=False) -> None:
        ox, oy, oz = origin
        ux, uy, uz = u_axis
        vx, vy, vz = v_axis
        corners = [
            (ox, oy, oz),
            (ox + ux, oy + uy, oz + uz),
            (ox + ux + vx, oy + uy + vy, oz + uz + vz),
            (ox + vx, oy + vy, oz + vz),
        ]
        tu, tv = tiles if tiles is not None else tiles_for(material, u_axis, v_axis, fit)
        uvs = [(0, 0), (tu, 0), (tu, tv), (0, tv)]
        self.add_quad(material, corners, uvs)


def axis_length(axis) -> float:
    return math.sqrt(sum(component * component for component in axis))


def tiles_for(material: str, u_axis, v_axis, fit: bool = False) -> tuple[float, float]:
    if fit or material == "Pad":
        return (1.0, 1.0)
    width, height = PIXELS[material]
    u_tiles = axis_length(u_axis) * TEXELS_PER_METER / width
    if material == "Hazard":
        # Trim strips clamp across the short axis, matching Signal Breach.
        return (u_tiles, 1.0)
    if material == "Light":
        return (1.0, 1.0)
    v_tiles = axis_length(v_axis) * TEXELS_PER_METER / height
    return (u_tiles, v_tiles)


def build() -> Mesh:
    mesh = Mesh()
    width, depth, height = X1 - X0, Z1 - Z0, Y1 - Y0

    mesh.box_face("Deck", (X0, Y0, Z1), (width, 0, 0), (0, 0, -depth))
    mesh.box_face("Bulkhead", (X0, Y1, Z0), (width, 0, 0), (0, 0, depth))
    mesh.box_face("Bulkhead", (X0, Y0, Z0), (0, 0, depth), (0, height, 0))
    mesh.box_face("Bulkhead", (X1, Y0, Z1), (0, 0, -depth), (0, height, 0))
    mesh.box_face("Bulkhead", (X1, Y0, Z1), (-width, 0, 0), (0, height, 0))

    # Front wall with an open aperture.
    mesh.box_face("Bulkhead", (X0, Y0, Z0), (-X0 - APERTURE_X, 0, 0), (0, height, 0))
    mesh.box_face("Bulkhead", (APERTURE_X, Y0, Z0), (X1 - APERTURE_X, 0, 0), (0, height, 0))
    mesh.box_face("Bulkhead", (-APERTURE_X, APERTURE_Y, Z0), (APERTURE_X * 2, 0, 0), (0, Y1 - APERTURE_Y, 0))

    # Hazard lip around the aperture, landing pads and a centreline toward launch.
    mesh.box_face("Hazard", (-APERTURE_X, 0.02, Z0 + 0.4), (APERTURE_X * 2, 0, 0), (0, 0, 1.2))
    for z in (-28.0, -4.0, 20.0):
        mesh.box_face("Pad", (-28.0, 0.03, z + 8), (12.0, 0, 0), (0, 0, -16.0), fit=True)
        mesh.box_face("Pad", (16.0, 0.03, z + 8), (12.0, 0, 0), (0, 0, -16.0), fit=True)
    for z in (28.0, 16.0, 4.0, -8.0, -20.0, -32.0):
        mesh.box_face("Marking", (-0.6, 0.035, z + 1.6), (1.2, 0, 0), (0, 0, -3.2))
    mesh.box_face("Light", (-APERTURE_X - 0.2, 0.2, Z0 + 0.15), (0.3, 0, 0), (0, APERTURE_Y, 0), fit=True)
    mesh.box_face("Light", (APERTURE_X - 0.1, 0.2, Z0 + 0.15), (0.3, 0, 0), (0, APERTURE_Y, 0), fit=True)

    # Ceiling light strips and wall vents.
    for z in (-30.0, -10.0, 10.0, 30.0):
        mesh.box_face("Light", (-10.0, Y1 - 0.05, z + 1.2), (20.0, 0, 0), (0, 0, -2.4), fit=True)
    mesh.box_face("Vent", (X0 + 0.05, 8.0, -8.0), (0, 0, 16.0), (0, 4.0, 0))
    mesh.box_face("Vent", (X1 - 0.05, 8.0, 8.0), (0, 0, -16.0), (0, 4.0, 0))
    return mesh


def write_mtl(path: Path) -> None:
    materials = {
        "Deck": "floors_u_floor_trimmed2.jpg",
        "Bulkhead": "walls_u_pan1_55.jpg",
        "Hazard": "trim_u_trm16_1.jpg",
        "Marking": "floors_u_floor_des_mark.jpg",
        "Pad": "floors_u_floor_pad1.jpg",
        "Vent": "floors_u_floor_gr8_1b.jpg",
        "Light": "lights_u_lamplong1_blue.jpg",
    }
    lines = ["# Driftline hangar materials from Speedy's Andromeda pack"]
    for name, texture in materials.items():
        stem = texture.rsplit(".", 1)[0]
        lines += [
            f"newmtl {name}",
            "Kd 1 1 1",
            "Ks 0.2 0.2 0.2",
            "Ns 40",
            f"map_Kd ../textures/{texture}",
            f"map_Bump ../textures/{stem}_normal.png",
        ]
        if name == "Light":
            lines.append("map_Ke ../textures/lights_u_lamplong1_blue_blend.jpg")
        lines.append("")
    path.write_text("\n".join(lines))


def write_obj(path: Path, mesh: Mesh) -> None:
    lines = [f"mtllib {MTL}", "o HangarBay"]
    for x, y, z in mesh.verts:
        lines.append(f"v {x:.4f} {y:.4f} {z:.4f}")
    for u, v in mesh.uvs:
        lines.append(f"vt {u:.4f} {v:.4f}")
    for material, faces in mesh.faces.items():
        lines.append(f"usemtl {material}")
        for a, b, c, d in faces:
            lines.append(f"f {a}/{a} {b}/{b} {c}/{c}")
            lines.append(f"f {a}/{a} {c}/{c} {d}/{d}")
    path.write_text("\n".join(lines) + "\n")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    mesh = build()
    write_mtl(OUT / MTL)
    write_obj(OUT / "HangarBay.obj", mesh)
    print(f"Wrote {OUT / 'HangarBay.obj'} ({len(mesh.verts)} vertices)")


if __name__ == "__main__":
    main()
