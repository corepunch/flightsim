#!/usr/bin/env python3
"""Cook Harbor's deterministic building plan into reusable district data."""

from __future__ import annotations

import argparse
import json
from dataclasses import dataclass
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
DISTRICT_PATH = ROOT / "Data" / "district.json"
BUILDINGS_PATH = ROOT / "Data" / "buildings.json"
ROADS = (-96, -48, 0, 48, 96)


@dataclass(frozen=True)
class Lot:
    placement_id: str
    recipe_id: str
    kind: str
    width: float
    depth: float
    height: float
    style: int
    finish: str
    x: float
    z: float


BLOCKS = (
    ("sheds", "terraces", "court", "clinic"),
    ("sheds", "exchange", "theatre", "court"),
    ("court", "exchange", "shops", "garage"),
    ("market", "terraces", "terraces", "sheds"),
)


# The district rotates and relocates lots independently of the recipe grid.
# Group low homes by their actual neighbours, keeping the shop row tall.
BUNGALOWS = {
    # Airstrip and western approach
    "r0c1.house-0-0": (2, "seafoam"),
    "r3c1.house-0-1": (0, "redBrick"),
    "r3c1.house-0-2": (1, "sandStucco"),
    # North of the market
    "r3c1.house-0-0": (1, "sandStucco"),
    "r3c1.house-1-1": (4, "apricot"),
    "r3c1.house-1-2": (2, "seafoam"),
    # Promenade and south beach
    "r3c1.house-1-0": (0, "redBrick"),
    "r0c1.house-1-2": (4, "apricot"),
    "r3c2.house-1-2": (2, "seafoam"),
    # Overlooking the first intersection
    "r3c2.house-0-1": (4, "apricot"),
}


def generate_lots() -> list[Lot]:
    lots: list[Lot] = []
    for row, blocks in enumerate(BLOCKS):
        for column, block in enumerate(blocks):
            variant = row * 7 + column * 11
            mirror_x = block in ("exchange", "market", "garage")
            mirror_z = (block == "exchange" and row == 1) or block == "theatre"
            transpose = block in ("terraces", "sheds", "court") and (column + row // 2) % 2 == 0

            def parcel(kind: str, x0: float, z0: float, x1: float, z1: float,
                       height: float, style: int, local_id: str, recipe_id: str, finish: str) -> None:
                x, z = (x0 + x1) / 2, (z0 + z1) / 2
                width, depth = x1 - x0, z1 - z0
                if mirror_x:
                    x = 48 - x
                if mirror_z:
                    z = 48 - z
                if transpose:
                    x, z = z, x
                    width, depth = depth, width
                lots.append(Lot(
                    f"r{row}c{column}.{local_id}", recipe_id, kind,
                    round(width, 6), round(depth, 6), round(height, 6), style, finish,
                    round(ROADS[column] + x, 6), round(ROADS[row] + z, 6),
                ))

            def corner(kind: str, height: float, style: int, finish: str) -> None:
                parcel(kind, 8.2, 8.2, 21.4, 21.4, height, style, "corner", "corner-shop", finish)

            if block == "terraces":
                terraces = ((0, "redBrick"), (2, "paintedBlock"), (4, "oldBrick"),
                            (0, "redBrick"), (1, "sandStucco"), (2, "whiteRender"))
                for side in range(2):
                    for i in range(3):
                        n = variant + side * 3 + i
                        x = 8.6 + i * 10.9
                        depth = 11 + n % 3
                        z = 8.6 if side == 0 else 39.4 - depth
                        address = f"house-{side}-{i}"
                        house = BUNGALOWS.get(f"r{row}c{column}.{address}")
                        style, finish = house or terraces[n % len(terraces)]
                        height = 3.4 if house else (12.6 if n % 3 == 0 else 9.6)
                        parcel("terrace", x, z, x + 9, z + depth, height, style,
                               address, "bungalow" if house else "terrace-house", finish)
            elif block == "court":
                back = 19 if variant % 3 == 0 else 15.8
                parcel("apartment", 8.6, 8.6, 39.4, 18.3, back, 2,
                       "court-back", "apartment-court", "paintedBlock")
                parcel("apartment", 8.6, 20.7, 17.4, 39.4, back - 3.1, 0,
                       "court-west", "apartment-wing", "redBrick")
                parcel("apartment", 30.6, 20.7, 39.4, 35 + variant % 5, 12.7, 1,
                       "court-east", "apartment-wing", "sandStucco")
            elif block == "sheds":
                end = 22 + variant % 4
                parcel("warehouse", 8.6, 8.6, end, 39.4, 8.5 + variant % 3, 5,
                       "freight-hall", "warehouse-hall", "weatheredBlock")
                parcel("warehouse", end + 3.5, 8.6, 39.4, 23.5, 7, 0,
                       "sorting-shed", "warehouse-shed", "oldBrick")
                parcel("office", 30.6, 30, 39.4, 39.4, 10, 3,
                       "street-office", "warehouse-office", "factoryConcrete")
            elif block == "exchange":
                hotel = row == 2
                corner("apartment" if hotel else "commercial", 22.4 if hotel else 9.6,
                       2 if hotel else 0, "agedStucco" if hotel else "redBrick")
                parcel("office", 24.6, 8.6, 39.4, 24 if hotel else 27,
                       24 if hotel else 30, 3, "east-office", "exchange-office", "whiteRender")
                parcel("commercial", 8.6, 24.2, 19.5, 39.4,
                       13 if hotel else 16, 4, "south-shop", "exchange-shop", "limewashedBrick")
                parcel("office", 22.3, 30, 39.4, 39.4,
                       27 if hotel else 19, 5, "south-office", "exchange-office", "paintedBlock")
            elif block == "theatre":
                corner("civic", 13, 2, "ivoryPlaster")
                parcel("commercial", 24.6, 8.6, 39.4, 19.6, 9.5, 4,
                       "east-shop", "theatre-shop", "ivoryPlaster")
            elif block == "clinic":
                corner("civic", 16, 5, "whiteRender")
                parcel("commercial", 8.2, 26.6, 21.4, 39.8, 3.4, 0,
                       "south-clinic", "supply-store", "oldBrick")
                parcel("apartment", 26, 8.6, 39.4, 39.4, 13, 1,
                       "east-apartment", "clinic-apartment", "whiteRender")
            elif block in ("garage", "market"):
                if block == "garage":
                    corner("warehouse", 7.5, 2, "oldBrick")
                else:
                    corner("commercial", 3.4, 2, "weatheredBlock")
                parcel("warehouse", 25.5, 8.6, 39.4, 25, 10, 0,
                       "east-warehouse", "service-warehouse", "redBrick")
                parcel("warehouse", 9 if block == "market" else 16, 29, 39.4, 39.4,
                       8, 5, "rear-warehouse", "service-warehouse", "factoryConcrete")
            elif block == "shops":
                corner("commercial", 10, 4, "oldBrick")
                parcel("commercial", 24, 8.6, 39.4, 18, 7.4, 2,
                       "east-shop", "market-shop", "paintedBlock")
                parcel("apartment", 8.6, 24.5, 19, 39.4, 16, 0,
                       "west-apartment", "market-apartment", "limewashedBrick")
                parcel("office", 25, 22, 39.4, 39.4, 21, 3,
                       "east-office", "market-office", "whiteRender")
    return lots


def number(value: float) -> str:
    return f"{value:g}"


def definition_id(lot: Lot, tuple_recipes: dict[tuple, set[str]]) -> str:
    key = (lot.kind, lot.width, lot.depth, lot.height, lot.style)
    if lot.placement_id == "r1c1.corner":
        return "corner-shop"
    # Pick a deterministic recipe name for shared shapes, independent of lot order.
    recipe = min(tuple_recipes[key])
    dims = f"{number(lot.width)}x{number(lot.depth)}-h{number(lot.height)}-s{lot.style}"
    return f"{recipe}-{lot.kind}-{dims}"


def cook() -> tuple[dict, dict]:
    district = json.loads(DISTRICT_PATH.read_text())
    existing = {p["placementID"]: p for p in district.get("placements", [])}
    lots = generate_lots()
    ids = {lot.placement_id for lot in lots}
    if len(ids) != len(lots) or len(existing) != len(district.get("placements", [])):
        raise ValueError("Duplicate placement ID")
    if existing.keys() - ids:
        raise ValueError(f"Unrecognized placements would be removed: {sorted(existing.keys() - ids)}")
    recipes: dict[tuple, set[str]] = {}
    for lot in lots:
        key = (lot.kind, lot.width, lot.depth, lot.height, lot.style)
        recipes.setdefault(key, set()).add(lot.recipe_id)

    definitions: dict[str, dict] = {}
    placements = []
    for seed, lot in enumerate(lots):
        def_id = definition_id(lot, recipes)
        definition = {
            "id": def_id,
            "kind": lot.kind,
            "width": lot.width,
            "depth": lot.depth,
            "height": lot.height,
            "style": lot.style,
            "finish": lot.finish,
        }
        if def_id in definitions and definitions[def_id] != definition:
            raise ValueError(f"definition ID collision: {def_id}")
        definitions.setdefault(def_id, definition)
        authored = existing.get(lot.placement_id, {})
        placements.append({
            # Keep per-placement art such as muralSide when refreshing a recipe.
            **authored,
            "placementID": lot.placement_id,
            "definitionID": def_id,
            "x": authored.get("x", lot.x),
            "z": authored.get("z", lot.z),
            "yaw": authored.get("yaw", 0),
            "seed": authored.get("seed", seed),
        })

    # Keep authored district content in place and replace only its lot placements.
    district["placements"] = placements
    for business in district.get("businesses", []):
        if business["placementID"] not in ids or not business.get("signSides"):
            raise ValueError(f"Business needs a known placement and local sign sides: {business}")
    building_data = {"version": 1, "definitions": list(definitions.values())}
    return building_data, district


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="fail if cooked files differ")
    args = parser.parse_args()
    buildings, district = cook()
    outputs = ((BUILDINGS_PATH, buildings), (DISTRICT_PATH, district))
    for path, value in outputs:
        rendered = json.dumps(value, indent=2, ensure_ascii=False) + "\n"
        if args.check:
            if not path.exists() or path.read_text() != rendered:
                raise SystemExit(f"{path.relative_to(ROOT)} is not cooked; run {Path(__file__).name}")
        else:
            path.write_text(rendered)
    if args.check:
        print(f"Building plan is current: {len(district['placements'])} placements, {len(buildings['definitions'])} definitions")
    else:
        print(f"Cooked {len(district['placements'])} placements into {len(buildings['definitions'])} definitions")


if __name__ == "__main__":
    main()
