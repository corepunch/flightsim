#!/usr/bin/env python3
"""Build the Driftline station hangar bay as a textured OBJ.

Metres, +Y up, aperture toward -Z so a parked ship facing -Z can launch.
"""
from __future__ import annotations

from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "models"
MTL = "HangarBay.mtl"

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

    def box_face(self, material, origin, u_axis, v_axis, tiles) -> None:
        ox, oy, oz = origin
        ux, uy, uz = u_axis
        vx, vy, vz = v_axis
        corners = [
            (ox, oy, oz),
            (ox + ux, oy + uy, oz + uz),
            (ox + ux + vx, oy + uy + vy, oz + uz + vz),
            (ox + vx, oy + vy, oz + vz),
        ]
        tu, tv = tiles
        uvs = [(0, 0), (tu, 0), (tu, tv), (0, tv)]
        self.add_quad(material, corners, uvs)


def build() -> Mesh:
    mesh = Mesh()
    width, depth, height = X1 - X0, Z1 - Z0, Y1 - Y0

    mesh.box_face("Deck", (X0, Y0, Z1), (width, 0, 0), (0, 0, -depth), (width / 8, depth / 8))
    mesh.box_face("Bulkhead", (X0, Y1, Z0), (width, 0, 0), (0, 0, depth), (width / 8, depth / 8))
    mesh.box_face("Bulkhead", (X0, Y0, Z0), (0, 0, depth), (0, height, 0), (depth / 8, height / 8))
    mesh.box_face("Bulkhead", (X1, Y0, Z1), (0, 0, -depth), (0, height, 0), (depth / 8, height / 8))
    mesh.box_face("Bulkhead", (X1, Y0, Z1), (-width, 0, 0), (0, height, 0), (width / 8, height / 8))

    # Front wall with an open aperture.
    mesh.box_face("Bulkhead", (X0, Y0, Z0), (-X0 - APERTURE_X, 0, 0), (0, height, 0), (2.5, 2))
    mesh.box_face("Bulkhead", (APERTURE_X, Y0, Z0), (X1 - APERTURE_X, 0, 0), (0, height, 0), (2.5, 2))
    mesh.box_face("Bulkhead", (-APERTURE_X, APERTURE_Y, Z0), (APERTURE_X * 2, 0, 0), (0, Y1 - APERTURE_Y, 0), (3.5, 0.5))

    # Hazard lip around the aperture, bay pads and a centreline toward launch.
    mesh.box_face("Hazard", (-APERTURE_X, 0.02, Z0 + 0.4), (APERTURE_X * 2, 0, 0), (0, 0, 1.2), (6, 0.3))
    for z in (-28.0, -4.0, 20.0):
        mesh.box_face("Marking", (-28.0, 0.03, z + 8), (12.0, 0, 0), (0, 0, -16.0), (1, 1))
        mesh.box_face("Marking", (16.0, 0.03, z + 8), (12.0, 0, 0), (0, 0, -16.0), (1, 1))
    for z in (28.0, 16.0, 4.0, -8.0, -20.0, -32.0):
        mesh.box_face("Marking", (-0.6, 0.035, z + 1.6), (1.2, 0, 0), (0, 0, -3.2), (0.4, 1))
    mesh.box_face("Light", (-APERTURE_X - 0.2, 0.2, Z0 + 0.15), (0.3, 0, 0), (0, APERTURE_Y, 0), (0.2, 2))
    mesh.box_face("Light", (APERTURE_X - 0.1, 0.2, Z0 + 0.15), (0.3, 0, 0), (0, APERTURE_Y, 0), (0.2, 2))

    # Ceiling light strips and wall vents.
    for z in (-30.0, -10.0, 10.0, 30.0):
        mesh.box_face("Light", (-10.0, Y1 - 0.05, z + 1.2), (20.0, 0, 0), (0, 0, -2.4), (4, 0.4))
    mesh.box_face("Vent", (X0 + 0.05, 8.0, -8.0), (0, 0, 16.0), (0, 4.0, 0), (2, 1))
    mesh.box_face("Vent", (X1 - 0.05, 8.0, 8.0), (0, 0, -16.0), (0, 4.0, 0), (2, 1))
    return mesh


def write_mtl(path: Path) -> None:
    materials = {
        "Deck": "deck_color.jpg",
        "Bulkhead": "bulkhead_color.jpg",
        "Hazard": "hazard_color.jpg",
        "Marking": "marking_color.jpg",
        "Vent": "vent_color.jpg",
        "Light": "lights_color.jpg",
    }
    lines = ["# Driftline hangar materials"]
    for name, texture in materials.items():
        lines += [
            f"newmtl {name}",
            "Kd 1 1 1",
            "Ks 0.2 0.2 0.2",
            "Ns 40",
            f"map_Kd ../textures/{texture}",
            f"map_Bump ../textures/{texture.replace('_color.jpg', '_normal.png')}",
        ]
        if name == "Light":
            lines.append("map_Ke ../textures/lights_emit.jpg")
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
