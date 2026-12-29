#!/usr/bin/env python3
"""Report packed texture storage and TextureRun residency without rendering."""

from __future__ import annotations

import argparse
import csv
import hashlib
import json
import plistlib
import sys
from collections import defaultdict
from pathlib import Path


# Metal MTLPixelFormat values used by CityRoute. (block width, height, bytes)
FORMATS = {
    10: (1, 1, 1, "R8Unorm"), 11: (1, 1, 1, "R8Unorm_sRGB"),
    30: (1, 1, 2, "RG8Unorm"), 31: (1, 1, 2, "RG8Unorm_sRGB"),
    70: (1, 1, 4, "RGBA8Unorm"), 71: (1, 1, 4, "RGBA8Unorm_sRGB"),
    80: (1, 1, 4, "BGRA8Unorm"), 81: (1, 1, 4, "BGRA8Unorm_sRGB"),
    125: (1, 1, 16, "RGBA32Float"),
    130: (4, 4, 8, "BC1_RGBA"), 131: (4, 4, 8, "BC1_RGBA_sRGB"),
    152: (4, 4, 16, "BC7_RGBAUnorm"), 153: (4, 4, 16, "BC7_RGBAUnorm_sRGB"),
}
FRAME_COUNT = 121


class ReportError(Exception):
    pass


def require(ok: bool, message: str) -> None:
    if not ok:
        raise ReportError(message)


def sha(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def texture_layout(t: dict, index: int) -> list[tuple[int, int, int, int, int]]:
    """Return (relative offset, size, width, height, depth) for each mip."""
    fmt = t.get("format")
    require(fmt in FORMATS, f"texture {index}: unsupported Metal format {fmt}")
    bw, bh, block_bytes, _ = FORMATS[fmt]
    require(t.get("block") == bw and t.get("bytes") == block_bytes,
            f"texture {index}: block/bytes metadata disagrees with format {fmt}")
    width, height, depth = (t.get(k) for k in ("width", "height", "depth"))
    mips, kind = t.get("mips"), t.get("type")
    require(all(isinstance(v, int) and v > 0 for v in (width, height, depth, mips)),
            f"texture {index}: invalid dimensions or mip count")
    require(kind in (2, 5, 7), f"texture {index}: unsupported texture type {kind}")
    require(t.get("arrayLength") == 1, f"texture {index}: arrayLength must be 1")
    require((kind == 5 and depth == 1) or (kind == 7) or (kind == 2 and depth == 1),
            f"texture {index}: invalid depth for type {kind}")
    faces = 6 if kind == 5 else 1
    result, offset = [], 0
    for _ in range(mips):
        size = ((width + bw - 1) // bw) * ((height + bh - 1) // bh) * block_bytes * depth * faces
        result.append((offset, size, width, height, depth))
        offset += size
        width, height, depth = max(1, width // 2), max(1, height // 2), max(1, depth // 2)
    require(offset == t.get("length"),
            f"texture {index}: declared length {t.get('length')} != computed mip length {offset}")
    return result


def load_frames(path: Path, textures: list[dict] | None = None) -> dict[int, dict]:
    require(path.is_file(), f"missing frame data: {path}")
    frames = json.loads(path.read_text())
    require(isinstance(frames, list), f"{path}: expected a JSON array")
    result = {}
    for item in frames:
        require(isinstance(item, dict), f"{path}: frame entry must be an object")
        frame, digest = item.get("frame"), item.get("sha256")
        require(isinstance(frame, int) and 0 <= frame < FRAME_COUNT, f"{path}: invalid frame {frame}")
        require(frame not in result, f"{path}: repeated frame {frame}")
        require(isinstance(digest, str) and len(digest) == 64 and
                all(c in "0123456789abcdefABCDEF" for c in digest),
                f"{path}: frame {frame} has invalid SHA256")
        resident = item.get("resident")
        require(isinstance(resident, dict), f"{path}: frame {frame} has no resident map")
        for key, value in resident.items():
            require(str(key).isdigit() and key == str(int(key)) and type(value) is int and value > 0,
                    f"{path}: frame {frame} has invalid residency entry {key!r}")
        base_mips = item.get("baseMips", {})
        require(isinstance(base_mips, dict), f"{path}: frame {frame} baseMips must be an object")
        resident_ids = {int(key) for key in resident}
        for key, value in base_mips.items():
            require(str(key).isdigit() and key == str(int(key)),
                    f"{path}: frame {frame} has invalid baseMips ID {key!r}")
            texture_id = int(key)
            require(texture_id in resident_ids,
                    f"{path}: frame {frame} baseMips texture {texture_id} is not resident")
            # A reference run can have a different pack and a different ID space.
            if textures is not None:
                require(texture_id < len(textures),
                        f"{path}: frame {frame} has unknown baseMips texture {texture_id}")
            require(type(value) is int and value >= 0 and
                    (textures is None or value < textures[texture_id].get("mips", 0)),
                    f"{path}: frame {frame} texture {texture_id} has invalid base mip {value!r}")
        result[frame] = item
    require(set(result) == set(range(FRAME_COUNT)), f"{path}: expected frames 0 through 120")
    return result


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--pack", type=Path, default=Path("build/CityRoute/Pack"))
    parser.add_argument("--run", type=Path, default=Path("build/CityRoute/TextureRun"))
    parser.add_argument("--baseline", type=Path)
    args = parser.parse_args()
    pack, run = args.pack.resolve(), args.run.resolve()
    doc = plistlib.loads((pack / "materials.plist").read_bytes())
    textures, materials = doc.get("textures"), doc.get("materials")
    require(isinstance(textures, list) and isinstance(materials, list), "invalid materials.plist tables")
    blob = (pack / "textures.bin").read_bytes()
    sources_path = pack / "texture-sources.json"
    sources = json.loads(sources_path.read_text()) if sources_path.exists() else [{} for _ in textures]
    require(isinstance(sources, list) and len(sources) == len(textures),
            "texture-sources.json must contain one entry per texture ID")
    for i, source in enumerate(sources):
        require(isinstance(source, dict), f"texture source {i}: expected object")
        for key in ("labels", "roles"):
            require(key not in source or (isinstance(source[key], list) and
                    all(isinstance(v, str) for v in source[key])), f"texture source {i}: invalid {key}")
        original = source.get("original")
        require(original is None or (isinstance(original, str) and len(original) == 64 and
                all(c in "0123456789abcdefABCDEF" for c in original)),
                f"texture source {i}: invalid original SHA256")

    refs = [[] for _ in textures]
    for mi, material in enumerate(materials):
        require(isinstance(material, dict), f"material {mi}: expected object")
        maps = material.get("maps", [])
        require(isinstance(maps, list), f"material {mi}: maps must be an array")
        for tid in maps:
            require(isinstance(tid, int) and 0 <= tid < len(textures),
                    f"material {mi}: texture ID {tid} out of range")
            refs[tid].append(mi)

    frames = load_frames(run / "texture-frames.json", textures)
    for frame, item in frames.items():
        for key in item["resident"]:
            require(int(key) < len(textures), f"frame {frame}: unknown resident texture ID {key}")
        for field in ("color", "cutout"):
            ids = item.get(field, [])
            require(isinstance(ids, list) and all(isinstance(i, int) and 0 <= i < len(textures) for i in ids),
                    f"frame {frame}: invalid {field} texture IDs")
        used = set(item.get("color", [])) | set(item.get("cutout", []))
        resident_ids = {int(key) for key in item["resident"]}
        require(used <= resident_ids,
                f"frame {frame}: color/cutout textures missing residency entries {sorted(used - resident_ids)}")

    details, full_groups = [], defaultdict(list)
    cube_face_groups, mip_groups = defaultdict(list), defaultdict(list)
    estimated_uploads = [0] * FRAME_COUNT
    format_totals = defaultdict(lambda: {"textures": 0, "packed_bytes": 0})
    for i, t in enumerate(textures):
        require(isinstance(t, dict), f"texture {i}: expected object")
        offset, length = t.get("offset"), t.get("length")
        require(isinstance(offset, int) and isinstance(length, int) and offset >= 0 and length > 0,
                f"texture {i}: invalid payload range")
        require(offset + length <= len(blob), f"texture {i}: payload extends beyond textures.bin")
        layout = texture_layout(t, i)
        payload = blob[offset:offset + length]
        chain_hash = sha(payload)
        shape = (t["type"], t["format"], t["width"], t["height"], t["depth"], t["mips"])
        full_groups[shape, chain_hash].append(i)
        faces = 6 if t["type"] == 5 else 1
        face_parts = [[] for _ in range(faces)]
        for level, (relative, size, width, height, depth) in enumerate(layout):
            face_size = size // faces
            for face in range(faces):
                part = payload[relative + face * face_size:relative + (face + 1) * face_size]
                face_parts[face].append(part)
                mip_groups[sha(part)].append({"texture_id": i, "level": level, "face": face, "bytes": len(part)})
        if t["type"] == 5:
            for face, parts in enumerate(face_parts):
                face_bytes = b"".join(parts)
                cube_face_groups[sha(face_bytes)].append({"texture_id": i, "face": face, "bytes": len(face_bytes)})
        residency = [frames[f]["resident"].get(str(i), 0) for f in range(FRAME_COUNT)]
        base_mips = [frames[f].get("baseMips", {}).get(str(i), 0) for f in range(FRAME_COUNT)]
        # A base change allocates a new Metal texture and copies its entire
        # remaining chain. Count the bytes copied, excluding driver alignment.
        for f, base in enumerate(base_mips):
            if residency[f] and (not f or not residency[f-1] or base != base_mips[f-1]):
                estimated_uploads[f] += length - layout[base][0]
        first_width, first_height = layout[base_mips[0]][2:4]
        source = sources[i]
        fmt = t["format"]
        ft = format_totals[fmt]
        ft["textures"] += 1
        ft["packed_bytes"] += length
        ft["format_name"] = FORMATS[fmt][3]
        details.append({
            "id": i, "labels": source.get("labels", []), "roles": source.get("roles", []),
            "original_sha256": source.get("original"), "format": fmt, "format_name": FORMATS[fmt][3],
            "width": t["width"], "height": t["height"], "depth": t["depth"],
            "type": t["type"], "mips": t["mips"], "packed_bytes": length,
            "payload_sha256": chain_hash, "chain_sha256": chain_hash,
            "material_refs": refs[i], "material_ref_count": len(refs[i]),
            "first_base_mip": base_mips[0] if residency[0] else None,
            "first_width": first_width if residency[0] else None,
            "first_height": first_height if residency[0] else None,
            "first_active_raw_bytes": length - layout[base_mips[0]][0] if residency[0] else 0,
            "resident_first_bytes": residency[0], "resident_peak_bytes": max(residency),
            "resident_mean_bytes": sum(residency) / FRAME_COUNT,
            "resident_last_bytes": residency[-1],
        })

    for fmt, values in format_totals.items():
        ids = [item["id"] for item in details if item["format"] == fmt]
        values["resident_first_bytes"] = sum(frames[0]["resident"].get(str(i), 0) for i in ids)
        values["resident_peak_bytes"] = max(
            sum(frames[f]["resident"].get(str(i), 0) for i in ids) for f in range(FRAME_COUNT))
        values["resident_last_bytes"] = sum(
            frames[FRAME_COUNT-1]["resident"].get(str(i), 0) for i in ids)
        values["resident_first_count"] = sum(str(i) in frames[0]["resident"] for i in ids)
        values["resident_mean_bytes"] = sum(
            sum(frames[f]["resident"].get(str(i), 0) for i in ids)
            for f in range(FRAME_COUNT)) / FRAME_COUNT

    duplicate_full = [ids for ids in full_groups.values() if len(ids) > 1]
    duplicate_mips = [entries for entries in mip_groups.values() if len(entries) > 1]
    duplicate_mip_bytes = sum((len(items) - 1) * items[0]["bytes"] for items in duplicate_mips)
    duplicate_cube_faces = [entries for entries in cube_face_groups.values() if len(entries) > 1]
    duplicate_cube_face_bytes = sum((len(items) - 1) * items[0]["bytes"] for items in duplicate_cube_faces)
    # Duplicate cube faces are already counted in the individual mip hashes.
    # Avoid summing overlapping mip suffixes, which would count one level
    # multiple times. Metal still requires all six faces on the GPU.
    measured = "uploadedTotalBytes" in frames[0]
    upload_steps = estimated_uploads[1:]
    if measured:
        counters = [frames[f].get("uploadedTotalBytes") for f in range(FRAME_COUNT)]
        require(all(type(v) is int and v >= 0 for v in counters), "invalid upload counters")
        upload_steps = [a-b for a, b in zip(counters[1:], counters)]
        require(all(n >= 0 for n in upload_steps), "upload counter decreased")
        require(counters[0] == estimated_uploads[0], "first upload disagrees with texture layout")
    resident_totals = [sum(frames[f]["resident"].values()) for f in range(FRAME_COUNT)]
    first_used = set(frames[0].get("color", [])) | set(frames[0].get("cutout", []))
    totals = {
        "textures": len(textures), "packed_bytes": sum(t["length"] for t in textures),
        "resident_first_bytes": resident_totals[0], "resident_peak_bytes": max(resident_totals),
        "resident_mean_bytes": sum(resident_totals) / FRAME_COUNT,
        "resident_last_bytes": resident_totals[-1],
        "first_resident_texture_count": len(frames[0]["resident"]),
        "first_used_texture_count": len(first_used),
        "first_active_raw_bytes": estimated_uploads[0],
        "upload_source": "Metal copies" if measured else "estimated from residency",
        "upload_bytes_after_first_frame": sum(upload_steps),
        "upload_max_step_bytes": max(upload_steps, default=0),
        "duplicate_full_chain_groups": len(duplicate_full),
        "duplicate_full_chain_bytes": sum((len(ids) - 1) * textures[ids[0]]["length"] for ids in duplicate_full),
        "duplicate_mip_groups": len(duplicate_mips), "duplicate_mip_bytes": duplicate_mip_bytes,
        "duplicate_full_cube_face_chain_groups": len(duplicate_cube_faces),
        "duplicate_full_cube_face_chain_bytes": duplicate_cube_face_bytes,
        "duplicate_mip_bytes_outside_duplicate_faces": duplicate_mip_bytes - duplicate_cube_face_bytes,
    }
    comparison = None
    image_differences = []
    if args.baseline:
        require(args.baseline.resolve() != run, "baseline and run must be separate directories")
        prior = load_frames(args.baseline.resolve() / "texture-frames.json")
        for f in range(FRAME_COUNT):
            if frames[f]["sha256"].lower() != prior[f]["sha256"].lower():
                image_differences.append(f)
        comparison = {"baseline": str(args.baseline.resolve()), "frames_compared": FRAME_COUNT,
                      "image_difference_frames": image_differences}

    report = {"schema_version": 1, "pack": str(pack), "run": str(run), "totals": totals,
              "by_format": {str(k): v for k, v in sorted(format_totals.items())},
              "duplicate_full_chains": duplicate_full, "duplicate_mip_bytes": duplicate_mip_bytes,
              "duplicate_mip_groups": duplicate_mips,
              "duplicate_full_cube_face_chains": duplicate_cube_faces,
              "upload_step_bytes": upload_steps,
              "baseline_comparison": comparison,
              "textures": details}
    run.mkdir(parents=True, exist_ok=True)
    (run / "texture-report.json").write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")
    with (run / "textures.csv").open("w", newline="") as handle:
        fields = ["id", "labels", "roles", "format", "format_name", "width", "height", "depth", "type", "mips",
                  "packed_bytes", "payload_sha256", "material_ref_count", "first_base_mip", "first_width", "first_height",
                  "first_active_raw_bytes", "resident_first_bytes", "resident_peak_bytes",
                  "resident_mean_bytes", "resident_last_bytes"]
        writer = csv.DictWriter(handle, fieldnames=fields)
        writer.writeheader()
        for item in sorted(details, key=lambda x: -x["resident_first_bytes"]):
            row = dict(item)
            row["labels"] = "|".join(row["labels"] or row["roles"])
            row["roles"] = "|".join(row["roles"])
            writer.writerow({key: row[key] for key in fields})
    print(f"{len(textures)} packed textures → {run / 'textures.csv'}")
    print(f"First {resident_totals[0]/1e6:.2f} MB, peak {max(resident_totals)/1e6:.2f} MB, "
          f"last {resident_totals[-1]/1e6:.2f} MB, duplicate chains {len(duplicate_full)}")
    if comparison:
        print(f"BGRA frame mismatches {len(image_differences)}/{FRAME_COUNT} {image_differences[:12]}")
    return 1 if image_differences else 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ReportError, OSError, ValueError, KeyError) as error:
        print(f"texture_report: {error}", file=sys.stderr)
        raise SystemExit(2)
