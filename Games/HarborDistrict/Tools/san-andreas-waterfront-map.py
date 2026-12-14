#!/usr/bin/env python3
"""Index San Andreas waterfront IPLs without extracting or copying its art.

Point placement mode needs the PC game's extracted data/ folder and gta3.img.
It reads IDE names, text and streamed IPLs, then writes map-ready CSV data.
"""

import argparse
import csv
import json
import mmap
import struct
from collections import Counter
from pathlib import Path
from pier_surfaces import below, decks

ZONES = {
    "SMB": "Santa Maria Beach",
    "VERO": "Verona Beach",
}

CATEGORIES = {
    "Bench": {1280, 1368},
    "Lamp": {1215, 1223, 1226, 1231, 1232, 1290, 1297},
    "Parasol": {642},
    "Picnic table": {1281},
    "Life ring": {1461},
    "Beach hut": {3615},
    "Food cart": {1340},
}


def csv_rows(path):
    """Read comma-delimited game records and discard trailing comments."""
    with path.open(encoding="latin-1", newline="") as source:
        for row in csv.reader(source):
            if row:
                yield [field.split("#", 1)[0].strip() for field in row]


def load_ide(data_dir):
    names = {}
    for path in (item for item in data_dir.rglob("*") if item.suffix.lower() == ".ide"):
        in_objects = False
        for row in csv_rows(path):
            if row[0].lower() in {"objs", "tobj", "anim"}:
                in_objects = True
            elif row[0].lower() in {"end", "2dfx", "txdp", "hier", "path", "cars"}:
                in_objects = False
            elif in_objects and len(row) >= 2 and row[0].isdigit():
                names[int(row[0])] = row[1].lower()
    return names


def load_zones(path):
    zones = []
    for row in csv_rows(path):
        if len(row) < 10 or row[-1] not in ZONES:
            continue
        try:
            bounds = tuple(float(value) for value in row[2:8])
        except ValueError:
            continue
        zones.append((row[-1], bounds))
    return zones


def classify(point, zones):
    x, y, z = point
    for name, (left, south, bottom, right, north, top) in zones:
        if left <= x < right and south <= y < north and bottom <= z < top:
            return name
    return None


def read_text_ipl(path):
    active = False
    index = 0
    for row in csv_rows(path):
        if row[0].lower() == "inst":
            active = True
        elif row[0].lower() == "end":
            active = False
        elif active and len(row) >= 11 and row[0].isdigit():
            try:
                yield (
                    int(row[0]), int(row[2]), *(float(v) for v in row[3:10]),
                    int(row[10]), path.stem.lower(), index, path,
                )
            except ValueError:
                pass
            index += 1


def image_index(path):
    file = path.open("rb")
    image = mmap.mmap(file.fileno(), 0, access=mmap.ACCESS_READ)
    count = struct.unpack_from("<I", image, 4)[0]
    entries = {}
    for index in range(count):
        sector, blocks, _, raw_name = struct.unpack_from("<IHH24s", image, 8 + 32 * index)
        name = raw_name.split(b"\0", 1)[0].decode("ascii", "replace").lower()
        entries[name] = (sector * 2048, blocks * 2048)
    return file, image, entries


def read_streamed_ipl(image, entries):
    for name, (offset, length) in entries.items():
        if "_stream" not in name or not name.endswith(".ipl"):
            continue
        data = image[offset:offset + length]
        if len(data) < 32 or data[:4] != b"bnry":
            continue
        count = struct.unpack_from("<I", data, 4)[0]
        start = struct.unpack_from("<I", data, 28)[0]
        if start < 32 or start + count * 40 > len(data):
            raise ValueError(f"Invalid streamed IPL index {name}")
        for index in range(count):
            fields = struct.unpack_from("<7f3i", data, start + 40 * index)
            x, y, z, qx, qy, qz, qw, model, area, lod = fields
            yield (model, area, x, y, z, qx, qy, qz, qw, lod,
                   name.split("_stream", 1)[0], index, name)


def load_harbor_roads(path):
    """Read the optional authored Harbor road overlay without changing its source."""
    data = json.loads(path.read_text(encoding="utf-8"))
    if data.get("version") != 1 or not isinstance(data.get("nodes"), dict):
        raise ValueError(f"Unsupported Harbor road data in {path}")
    if not isinstance(data.get("links"), list):
        raise ValueError(f"Harbor road links must be a list in {path}")
    nodes = data["nodes"]
    for link in data["links"]:
        if link.get("from") not in nodes or link.get("to") not in nodes:
            raise ValueError(f"Road link {link.get('id')} refers to a missing node")
        if link.get("surface") not in {"street", "avenue", "bridge"}:
            raise ValueError(f"Road link {link.get('id')} has an unknown surface")
        samples = link.get("samples")
        if not isinstance(samples, list) or not samples:
            raise ValueError(f"Road link {link.get('id')} has no samples")
        if any(not isinstance(sample, list) or len(sample) != 4 for sample in samples):
            raise ValueError(f"Road link {link.get('id')} has malformed samples")
    return data


def placements(root, with_surfaces=False):
    root = Path(root)
    data_dir = root / "data"
    image_path = root / "models" / "gta3.img"
    for required in (data_dir / "info.zon", image_path):
        if not required.is_file():
            raise FileNotFoundError(f"Expected extracted game file at {required}")

    names = load_ide(data_dir)
    zones = load_zones(data_dir / "info.zon")
    if not zones:
        raise ValueError("No SMB and VERO boundaries found in data/info.zon")

    file, image, entries = image_index(image_path)
    try:
        ipls = sorted(item for item in data_dir.rglob("*") if item.suffix.lower() == ".ipl")
        text_records = [record for ipl in ipls for record in read_text_ipl(ipl)]
        stream_records = list(read_streamed_ipl(image, entries))
        targets = {
            (record[10].split("_stream", 1)[0], record[9])
            for record in text_records + stream_records if record[9] >= 0
        }
        records = [
            record for record in text_records
            if (record[10], record[11]) not in targets
        ] + stream_records
        rows = []
        for record in records:
            model, area, x, y, z, qx, qy, qz, qw, lod, group, index, source = record
            if model not in names or area & 255:
                continue
            if names[model].startswith("lod"):
                continue
            district = classify((x, y, z), zones)
            if district is None:
                continue
            symbol = next((category for category, ids in CATEGORIES.items() if model in ids), "")
            rows.append({
                "District": ZONES[district],
                "Map symbol": symbol,
                "Zone": district,
                "Model ID": model,
                "Model name": names[model],
                "X (m)": round(x, 3),
                "Y (m)": round(y, 3),
                "Z (m)": round(z, 3),
                "Pier surface ID below placement": "",
                "Source IPL": source if isinstance(source, str) else source.name.lower(),
                "Instance index (zero based)": index,
            })
        surfaces = decks(image, entries, rows)
        for row in rows:
            row["Pier surface ID below placement"] = below(surfaces, row) if row["Map symbol"] else ""
        return (rows, surfaces) if with_surfaces else rows
    finally:
        image.close()
        file.close()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game_root", type=Path,
                        help="directory with data/info.zon, data/*.ide, data/*.ipl, and models/gta3.img")
    parser.add_argument("output", type=Path, help="destination CSV for primary placements in SMB and VERO")
    parser.add_argument("--map-json", type=Path,
                        help="also write map-ready placement JSON and optional Harbor roads.json overlay")
    parser.add_argument("--harbor-roads", type=Path,
                        help="Harbor Data/roads.json; defaults to this game's Data/roads.json when present")
    args = parser.parse_args()
    rows, surfaces = placements(args.game_root, with_surfaces=True)
    rows.sort(key=lambda row: (
        row["District"], row["Source IPL"], row["Instance index (zero based)"]
    ))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8", newline="") as target:
        fields = [
            "District", "Map symbol", "Model ID", "Model name", "X (m)",
            "Y (m)", "Z (m)", "Pier surface ID below placement", "Source IPL",
            "Instance index (zero based)",
        ]
        writer = csv.DictWriter(target, fieldnames=fields)
        writer.writeheader()
        writer.writerows({field: row.get(field, "") for field in fields} for row in rows)
    if args.map_json:
        road_path = args.harbor_roads or (Path(__file__).parent.parent / "Data" / "roads.json")
        roads = load_harbor_roads(road_path) if road_path.is_file() else None
        payload = {
            "schema": 1,
            "coordinates": {
                "sanAndreas": "x=X, y=gameY, z=gameZ; map north-up Y=-gameY",
                "harbor": "x=X, y=Z (north is -Z in game space)",
            },
            "placements": rows,
            "harborRoads": roads,
            "pierSurfaces": {str(model): faces for model, faces in surfaces.items()},
        }
        args.map_json.parent.mkdir(parents=True, exist_ok=True)
        args.map_json.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    counts = Counter(row["Zone"] for row in rows)
    print(f"Wrote {len(rows)} primary placements to {args.output}")
    if args.map_json:
        suffix = " with Harbor road overlay" if payload["harborRoads"] is not None else " (no Harbor roads.json found)"
        print(f"Wrote map data to {args.map_json}{suffix}")
    for zone, district in ZONES.items():
        print(f"{district}: {counts[zone]} placements")
    category_counts = Counter(
        (row["Zone"], category)
        for row in rows
        for category, ids in CATEGORIES.items()
        if row["Model ID"] in ids
    )
    for category in CATEGORIES:
        print(f"{category}: " + ", ".join(
            f"{zone} {category_counts[zone, category]}" for zone in ZONES
        ))


if __name__ == "__main__":
    main()
