#!/usr/bin/env python3
"""Validate and summarize a Harbor CityRoute pack without copying its binaries."""

from __future__ import annotations

import argparse
import json
import mmap
import plistlib
import statistics
import struct
import sys
from collections import Counter, defaultdict
from pathlib import Path


# clang -fobjc-arc -framework Foundation -framework SceneKit -framework Metal
# against Route.h reports these native little-endian sizes and offsets.
WORLD_SIZE = 224
WORLD_ORIGIN = 24
WORLD_SUN = 32
WORLD_AMBIENT = 96
WORLD_SHADOW = 208
SLICE = struct.Struct("<II")
MESH_HEADER = struct.Struct("<10fIIHBB")
MESH_INFO = struct.Struct("<QI")
PART = struct.Struct("<IIII")
ITEM = struct.Struct("<12f2IfHBB")
MESH_INFO_SIZE = 64
MESH_INFO_HEADER_OFFSET = 12
GROUPS = {"global": 0, "base": 1, "detail": 2, "procedural_buildings": 3,
          "procedural_terrain": 4, "procedural_road_detail": 5}
WIDE_UV, WHITE, HALF_COLOR, FLOAT_COLOR, BYTE_COLOR, GRAY = 1, 2, 4, 8, 16, 32
MAGIC = 0x52435032
U32_MAX = 0xFFFFFFFF
MATERIAL_MAGIC = 0x314D4352
MATERIAL_HEADER = struct.Struct("<I6H")
NATIVE_TEXTURE = struct.Struct("<II5H4BH")
NATIVE_PIPELINE = struct.Struct("<HHHBB")
NATIVE_SAMPLER = struct.Struct("<4B")
NATIVE_MATERIAL = struct.Struct("<HHH4B")
NATIVE_UNIFORM = struct.Struct("<76f")


class PackError(Exception):
    pass


def require(ok: bool, message: str) -> None:
    if not ok:
        raise PackError(message)


def align4(value: int) -> int:
    return (value + 3) & ~3


def main() -> int:
    root = Path(__file__).resolve().parents[4]
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pack", nargs="?", type=Path, default=root / "build/CityRoute/Pack")
    parser.add_argument("--output", type=Path, default=root / "build/CityRoute/pack-stats.json")
    args = parser.parse_args()
    pack = args.pack.resolve()
    world_path, geometry_path = pack / "world.bin", pack / "geometry.bin"
    materials_path, textures_path = pack / "materials.plist", pack / "textures.bin"
    native_materials_path, metallib_path = pack / "materials.bin", pack / "City.metallib"
    plans_path = pack / "plans.plist"
    input_root = root / "games/harbor-district/data/maps/smena"
    buildings_plan, terrain_plan = input_root / "buildings.plan", input_root / "terrain.plan"
    for path in (world_path, geometry_path, materials_path, native_materials_path, metallib_path,
                 textures_path, plans_path, buildings_plan, terrain_plan):
        require(path.is_file(), f"missing pack file: {path}")

    with materials_path.open("rb") as handle:
        materials_doc = plistlib.load(handle)
    with plans_path.open("rb") as handle:
        plans_doc = plistlib.load(handle)
    materials = materials_doc.get("materials", [])
    textures = materials_doc.get("textures", [])
    require(isinstance(materials, list) and isinstance(textures, list), "invalid materials.plist tables")
    material_binary_stats = validate_native_materials(materials_doc, native_materials_path, metallib_path)
    slots = {}
    for key in ("streets", "housing", "balconies"):
        blob = plans_doc.get(key)
        require(isinstance(blob, bytes) and len(blob) % 4 == 0,
                f"plans.plist {key}: expected a uint32 data table")
        values = struct.unpack(f"<{len(blob) // 4}I", blob)
        slots[key] = values
        for index, material_id in enumerate(values):
            require(material_id == U32_MAX or material_id < len(materials),
                    f"plans.plist {key} slot {index}: material ID {material_id} is out of range")
    require(all(slots.values()), "empty plan palette")
    garages = plans_doc.get("garages")
    require(isinstance(garages, list) and all(isinstance(item, dict) for item in garages),
            "plans.plist garages must be an array of dictionaries")

    with world_path.open("rb") as world_file, geometry_path.open("rb") as geometry_file, textures_path.open("rb") as texture_file:
        require(world_path.stat().st_size >= WORLD_SIZE, "truncated world header")
        with mmap.mmap(world_file.fileno(), 0, access=mmap.ACCESS_READ) as world, \
             mmap.mmap(geometry_file.fileno(), 0, access=mmap.ACCESS_READ) as geometry, \
             mmap.mmap(texture_file.fileno(), 0, access=mmap.ACCESS_READ) as texture_blob:
            magic, columns, rows, sky, mesh_count, item_count = struct.unpack_from("<6I", world, 0)
            require(magic == MAGIC, f"bad pack magic {magic:#x}")
            cell_count = columns * rows
            require(columns > 0 and rows > 0, "empty city grid")
            require(sky < len(textures), f"sky texture ID {sky} is out of range")
            require(WORLD_ORIGIN == 24 and WORLD_SUN == 32 and WORLD_AMBIENT == 96 and WORLD_SHADOW == 208,
                    "RCPWorld ABI constants drifted")
            slices_at = WORLD_SIZE
            meshes_at = slices_at + (cell_count + 1) * SLICE.size
            items_at = meshes_at + mesh_count * MESH_INFO_SIZE
            expected_world_size = items_at + item_count * ITEM.size
            require(expected_world_size == len(world),
                    f"world.bin size mismatch: expected {expected_world_size}, found {len(world)}")

            mesh_records = []
            stride_hist, index_width_hist = Counter(), Counter()
            unique_vertex_bytes = unique_index_bytes = mesh_metadata_bytes = 0
            geometry_cursor = 0
            for mesh_id in range(mesh_count):
                record_at = meshes_at + mesh_id * MESH_INFO_SIZE
                offset, byte_count = MESH_INFO.unpack_from(world, record_at)
                header_bytes = world[record_at + MESH_INFO_HEADER_OFFSET:record_at + MESH_INFO_SIZE]
                (bounds, vertices, index_bytes, part_count, stride, flags) = decode_header(header_bytes)
                require(offset == geometry_cursor, f"mesh {mesh_id}: noncontiguous geometry offset {offset}")
                require(offset + byte_count <= len(geometry), f"mesh {mesh_id}: geometry range exceeds file")
                require(header_bytes == geometry[offset:offset + MESH_HEADER.size],
                        f"mesh {mesh_id}: catalog header differs from geometry header")
                require(vertices > 0 and part_count > 0, f"mesh {mesh_id}: empty vertices/parts")
                require(all(x >= 0 for x in bounds[3:6]) and all(x >= 0 for x in bounds[8:10]),
                        f"mesh {mesh_id}: negative bound extent")
                require(all(x == x and abs(x) != float("inf") for x in bounds),
                        f"mesh {mesh_id}: non-finite bounds")
                require(flags & ~(WIDE_UV | WHITE | HALF_COLOR | FLOAT_COLOR | BYTE_COLOR | GRAY) == 0,
                        f"mesh {mesh_id}: unknown flags {flags:#x}")
                color_flags = flags & (HALF_COLOR | FLOAT_COLOR | BYTE_COLOR | GRAY)
                require(color_flags == 0 or color_flags & (color_flags - 1) == 0,
                        f"mesh {mesh_id}: multiple color formats")
                require(not (flags & WHITE and color_flags),
                        f"mesh {mesh_id}: white and explicit color both set")
                wide_uv = bool(flags & WIDE_UV)
                uv_offset = 12 if wide_uv else 10
                expected_stride = uv_offset + (8 if wide_uv else 4)
                if flags & HALF_COLOR:
                    expected_stride += 8
                elif flags & FLOAT_COLOR:
                    expected_stride = align4(expected_stride) + 16
                elif flags & BYTE_COLOR:
                    expected_stride += 4
                require(stride == expected_stride, f"mesh {mesh_id}: stride {stride}, expected {expected_stride}")

                part_start = offset + MESH_HEADER.size
                vertex_start = part_start + part_count * PART.size
                index_relative = align4(MESH_HEADER.size + part_count * PART.size + vertices * stride)
                index_start = offset + index_relative
                require(index_start + index_bytes == offset + byte_count,
                        f"mesh {mesh_id}: payload length does not match header")
                local_materials = set()
                cursor = 0
                index_width = None
                max_index = -1
                for part_id in range(part_count):
                    material_id, part_offset, count, width = PART.unpack_from(
                        geometry, part_start + part_id * PART.size)
                    require(material_id < len(materials),
                            f"mesh {mesh_id} part {part_id}: material ID {material_id} is out of range")
                    require(count > 0 and count % 3 == 0 and width in (2, 4),
                            f"mesh {mesh_id} part {part_id}: invalid count/index width")
                    require(part_offset == cursor, f"mesh {mesh_id} part {part_id}: noncontiguous index range")
                    require(index_width in (None, width), f"mesh {mesh_id}: mixed index widths")
                    index_width = width
                    end = part_offset + count * width
                    require(end <= index_bytes, f"mesh {mesh_id} part {part_id}: indices exceed mesh range")
                    fmt = "<H" if width == 2 else "<I"
                    view = memoryview(geometry)[index_start + part_offset:index_start + end]
                    for (index,) in struct.iter_unpack(fmt, view):
                        require(index < vertices, f"mesh {mesh_id}: index {index} exceeds {vertices} vertices")
                        if index > max_index:
                            max_index = index
                    del view
                    cursor = end
                    local_materials.add(material_id)
                require(cursor == index_bytes, f"mesh {mesh_id}: part ranges do not cover index bytes")
                require((index_width == 2) == (max_index <= 0xFFFF),
                        f"mesh {mesh_id}: index width does not fit maximum index")
                validate_textures_for_materials(materials, textures, local_materials, len(texture_blob))
                geometry_cursor = offset + byte_count
                vertex_bytes = vertices * stride
                part_bytes = part_count * PART.size
                padding = index_relative - (MESH_HEADER.size + part_bytes + vertex_bytes)
                metadata_bytes = MESH_HEADER.size + part_bytes + padding
                unique_vertex_bytes += vertex_bytes
                unique_index_bytes += index_bytes
                mesh_metadata_bytes += metadata_bytes
                stride_hist[str(stride)] += 1
                index_width_hist[str(index_width)] += 1
                mesh_records.append((offset, byte_count, vertex_start, vertices, stride, index_start,
                                     index_bytes, tuple(sorted(local_materials))))
            require(geometry_cursor == len(geometry),
                    f"geometry.bin has {len(geometry) - geometry_cursor} unindexed trailing bytes")

            slice_records = [SLICE.unpack_from(world, slices_at + i * SLICE.size) for i in range(cell_count + 1)]
            items = []
            for item_id in range(item_count):
                values = ITEM.unpack_from(world, items_at + item_id * ITEM.size)
                transform = values[:12]
                mesh_id, far_mesh, distance, plan_index, layer, casts_shadow = values[12:]
                procedural = layer >= 3
                if procedural:
                    low, high, plan_low, plan_high = values[:3], values[3:6], values[6:9], values[9:12]
                    require(mesh_id == U32_MAX and far_mesh == U32_MAX,
                            f"item {item_id}: procedural item references mesh data")
                    require(all(finite(v) for v in low + high + plan_low + plan_high + (distance,)),
                            f"item {item_id}: non-finite procedural bounds/LOD")
                    require(all(low[k] <= high[k] and plan_low[k] <= plan_high[k] for k in range(3)),
                            f"item {item_id}: inverted procedural bounds")
                else:
                    transform, low, high = values[:12], (), ()
                    require(all(finite(v) for v in transform + (distance,)),
                            f"item {item_id}: non-finite transform/LOD")
                    require(mesh_id < mesh_count and (far_mesh == U32_MAX or far_mesh < mesh_count),
                            f"item {item_id}: mesh ID out of range")
                    require(far_mesh == U32_MAX or distance > 0, f"item {item_id}: far LOD lacks distance")
                require(layer in (0, 1, 2, 3, 4, 5) and casts_shadow in (0, 1),
                        f"item {item_id}: invalid layer/shadow flag")
                items.append((mesh_id, far_mesh, layer, plan_index, procedural))

            # Slice zero is global; the remaining entries are row-major 100 m cells.
            cursor = 0
            group_stats = {name: {"items": 0, "unique_meshes": set(), "vertex_bytes": 0,
                                  "index_bytes": 0, "mesh_metadata_bytes": 0, "item_metadata_bytes": 0}
                           for name in GROUPS}
            layer_hist = Counter()
            refs = Counter()
            cells = []
            cell_mesh_ids = []
            global_mesh_ids = set()
            for slice_id, (first, count) in enumerate(slice_records):
                require(first <= item_count and count <= item_count - first,
                        f"slice {slice_id}: item range out of bounds")
                if count:
                    require(first == cursor, f"slice {slice_id}: noncontiguous item range")
                    cursor += count
                cell_meshes, cell_materials = set(), set()
                cell_group_items = Counter()
                for item_index in range(first, first + count):
                    mesh_id, far_mesh, layer, _plan_index, procedural = items[item_index]
                    if slice_id == 0:
                        require(layer == 0, f"global slice item {item_index} has layer {layer}")
                    else:
                        require(layer != 0, f"cell slice {slice_id - 1} contains global-layer item {item_index}")
                    group = group_name(layer)
                    layer_hist[str(layer)] += 1
                    group_stats[group]["items"] += 1
                    group_stats[group]["item_metadata_bytes"] += ITEM.size
                    cell_group_items[group] += 1
                    for ref in (() if procedural else (mesh_id, far_mesh)):
                        if ref == U32_MAX:
                            continue
                        refs[ref] += 1
                        group_stats[group]["unique_meshes"].add(ref)
                        if slice_id:
                            cell_meshes.add(ref)
                        else:
                            global_mesh_ids.add(ref)
                if slice_id:
                    for mesh_id in cell_meshes:
                        rec = mesh_records[mesh_id]
                        cell_materials.update(rec[7])
                    cell_vertex = sum(mesh_records[m][3] * mesh_records[m][4] for m in cell_meshes)
                    cell_index = sum(mesh_records[m][6] for m in cell_meshes)
                    cell_mesh_metadata = sum(mesh_records[m][1] - mesh_records[m][3] * mesh_records[m][4] -
                                             mesh_records[m][6] for m in cell_meshes)
                    cell_texture_bytes = sum(int(textures[t]["length"])
                                             for t in texture_ids(materials, textures, cell_materials))
                    cell_item_bytes = count * ITEM.size
                    total_cell_bytes = cell_vertex + cell_index + cell_mesh_metadata + cell_texture_bytes + cell_item_bytes
                    cells.append({"cell": slice_id - 1, "items": count, "unique_meshes": len(cell_meshes),
                                  "vertex_bytes": cell_vertex, "index_bytes": cell_index,
                                  "mesh_metadata_bytes": cell_mesh_metadata, "item_metadata_bytes": cell_item_bytes,
                                  "unique_texture_payload_bytes": cell_texture_bytes,
                                  "unique_bytes": total_cell_bytes,
                                  "groups": dict(cell_group_items)})
                    cell_mesh_ids.append(cell_meshes)
            require(cursor == item_count, f"slices cover {cursor} of {item_count} items")

            mesh_cells = defaultdict(set)
            for cell_id, mesh_ids in enumerate(cell_mesh_ids):
                for mesh_id in mesh_ids:
                    mesh_cells[mesh_id].add(cell_id)
            for cell, mesh_ids in zip(cells, cell_mesh_ids):
                exclusive = {m for m in mesh_ids if len(mesh_cells[m]) == 1 and m not in global_mesh_ids}
                cell["exclusive_geometry_bytes"] = sum(mesh_records[m][3] * mesh_records[m][4] +
                                                        mesh_records[m][6] for m in exclusive)
                cell["_mesh_ids"] = mesh_ids

            for group_data in group_stats.values():
                group_data["unique_meshes"] = len(group_data["unique_meshes"])
                group = next(name for name, value in group_stats.items() if value is group_data)
                ids = {mesh_id for mesh_id, _far, layer, _plan_index, procedural in items if not procedural and group_name(layer) == group}
                ids |= {far for _mesh, far, layer, _plan_index, procedural in items if not procedural and group_name(layer) == group and far != U32_MAX}
                group_data["vertex_bytes"] = sum(mesh_records[m][3] * mesh_records[m][4] for m in ids)
                group_data["index_bytes"] = sum(mesh_records[m][6] for m in ids)
                group_data["mesh_metadata_bytes"] = sum(mesh_records[m][1] - mesh_records[m][3] * mesh_records[m][4] -
                                                         mesh_records[m][6] for m in ids)
            texture_payload_sum = 0
            texture_ranges = []
            for tex_id, record in enumerate(textures):
                off, length = int(record.get("offset", -1)), int(record.get("length", -1))
                require(off >= 0 and length >= 0 and off + length <= len(texture_blob),
                        f"texture {tex_id}: payload range out of bounds")
                texture_ranges.append((off, off + length, tex_id))
                texture_payload_sum += length
            texture_ranges.sort()
            previous_end = 0
            for off, end, tex_id in texture_ranges:
                require(off == previous_end, f"texture {tex_id}: payload ranges overlap or leave a gap")
                previous_end = end
            require(previous_end == len(texture_blob) and texture_payload_sum == len(texture_blob),
                    "texture records do not cover textures.bin")

            groups = {}
            for name, values in group_stats.items():
                groups[name] = values
            total_world_metadata = WORLD_SIZE + (cell_count + 1) * SLICE.size + mesh_count * MESH_INFO_SIZE + item_count * ITEM.size
            cell_sizes = [c["unique_bytes"] for c in cells]
            cell_geometry_sizes = [c["vertex_bytes"] + c["index_bytes"] for c in cells]
            cell_exclusive_sizes = [c["exclusive_geometry_bytes"] for c in cells]
            worst = max(cells, key=lambda cell: cell["unique_bytes"], default=None)
            worst_geometry = max(cells, key=lambda cell: cell["vertex_bytes"] + cell["index_bytes"], default=None)
            worst_exclusive = max(cells, key=lambda cell: cell["exclusive_geometry_bytes"], default=None)
            top_samples = vertex_dedup_samples(geometry, mesh_records)
            for cell in cells:
                cell.pop("_mesh_ids", None)
            stats = {
                "pack": display_path(pack, root),
                "grid": {"columns": columns, "rows": rows, "cells": cell_count, "cell_size_metres": 100},
                "counts": {"meshes": mesh_count, "items": item_count, "materials": len(materials),
                           "textures": len(textures), "mesh_references_including_lods": sum(refs.values()),
                           "mesh_ids_referenced": len(refs), "mesh_ids_reused": sum(1 for n in refs.values() if n > 1),
                           "repeated_mesh_references": sum(n - 1 for n in refs.values() if n > 1)},
                "recipe_counts": {"buildings": sum(1 for _m,_f,l,_p,proc in items if proc and l==3),
                                  "terrain": sum(1 for _m,_f,l,_p,proc in items if proc and l==4),
                                  "road_detail": sum(1 for _m,_f,l,_p,proc in items if proc and l==5)},
                "bytes": {"geometry_file": len(geometry), "unique_vertex_payload": unique_vertex_bytes,
                          "unique_index_payload": unique_index_bytes, "mesh_headers_parts_padding": mesh_metadata_bytes,
                          "world_metadata": total_world_metadata,
                          "texture_payload": len(texture_blob), "plans_plist": plans_path.stat().st_size,
                          "buildings_plan_input": buildings_plan.stat().st_size,
                          "terrain_plan_input": terrain_plan.stat().st_size,
                          "input_plan_bytes": buildings_plan.stat().st_size + terrain_plan.stat().st_size,
                          "materials_plist": materials_path.stat().st_size,
                          "materials_bin": native_materials_path.stat().st_size,
                          "metallib": metallib_path.stat().st_size,
                          "pack_files_total": sum(p.stat().st_size for p in
                          (world_path, geometry_path, materials_path, textures_path, plans_path)),
                          "pack_and_input_configs_total": sum(p.stat().st_size for p in
                          (world_path, geometry_path, materials_path, textures_path, plans_path, buildings_plan, terrain_plan))},
                "cells_excluding_global": {"count": len(cells),
                    "median_unique_bytes": int(statistics.median(cell_sizes)) if cell_sizes else 0,
                    "worst_unique_bytes": worst,
                    "definition": "unique mesh bytes + unique referenced texture payload + per-item record bytes"},
                "cell_geometry_payload_excluding_global": {
                    "count_including_empty": len(cells),
                    "median_bytes": int(statistics.median(cell_geometry_sizes)) if cell_geometry_sizes else 0,
                    "p95_bytes": percentile(cell_geometry_sizes, 0.95),
                    "worst": {"cell": worst_geometry["cell"],
                              "bytes": worst_geometry["vertex_bytes"] + worst_geometry["index_bytes"]}
                              if worst_geometry else None,
                    "definition": "unique mesh IDs within each 100 m cell; shared meshes count in each referencing cell"},
                "cell_exclusive_geometry_excluding_global": {
                    "count_including_empty": len(cells),
                    "median_bytes": int(statistics.median(cell_exclusive_sizes)) if cell_exclusive_sizes else 0,
                    "p95_bytes": percentile(cell_exclusive_sizes, 0.95),
                    "worst": {"cell": worst_exclusive["cell"], "bytes": worst_exclusive["exclusive_geometry_bytes"]}
                              if worst_exclusive else None,
                    "definition": "vertex + index payload only for meshes referenced by exactly one non-global cell"},
                "groups": groups,
                "item_layer_histogram": dict(sorted(layer_hist.items(), key=lambda kv: int(kv[0]))),
                "vertex_stride_histogram_meshes": dict(sorted(stride_hist.items(), key=lambda kv: int(kv[0]))),
                "index_width_histogram_meshes": dict(sorted(index_width_hist.items(), key=lambda kv: int(kv[0]))),
                "sampled_vertex_duplicates": top_samples,
                "native_materials": material_binary_stats,
            }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(stats, indent=2, sort_keys=True) + "\n")
    worst = stats["cells_excluding_global"]["worst_unique_bytes"]
    print(f"pack ok: {stats['counts']['meshes']} meshes, {stats['counts']['items']} instances, "
          f"{stats['bytes']['unique_vertex_payload']} vertex bytes, {stats['bytes']['unique_index_payload']} index bytes; "
          f"100m unique geometry median={stats['cell_geometry_payload_excluding_global']['median_bytes']} "
          f"p95={stats['cell_geometry_payload_excluding_global']['p95_bytes']} "
          f"worst={stats['cell_geometry_payload_excluding_global']['worst']}; "
          f"exclusive median={stats['cell_exclusive_geometry_excluding_global']['median_bytes']} "
          f"p95={stats['cell_exclusive_geometry_excluding_global']['p95_bytes']} "
          f"worst={stats['cell_exclusive_geometry_excluding_global']['worst']}; stats={display_path(args.output, root)}")
    return 0


def decode_header(raw: bytes):
    values = MESH_HEADER.unpack(raw)
    return values[:10], values[10], values[11], values[12], values[13], values[14]


def finite(value: float) -> bool:
    return value == value and abs(value) != float("inf")


def native_uniform(recipe):
    values = []
    for key in ("tint", "ambient", "multiply", "emission", "uv0", "uv1", "params"):
        vector = recipe.get(key)
        require(isinstance(vector, list) and len(vector) == 4,
                f"material recipe {key}: expected four uniform values")
        values.extend(float(value) for value in vector)
    args = recipe.get("args", [])
    require(isinstance(args, list) and len(args) <= 12, "material recipe: invalid argument vectors")
    for vector in args:
        require(isinstance(vector, list) and len(vector) == 4,
                "material recipe: argument must contain four values")
        values.extend(float(value) for value in vector)
    values.extend([0.0] * (4 * (12 - len(args))))
    require(all(finite(value) for value in values), "material recipe: non-finite uniform")
    try:
        return NATIVE_UNIFORM.pack(*values)
    except (OverflowError, struct.error) as error:
        raise PackError(f"material recipe: uniform is outside float32 range: {error}") from error


def validate_native_materials(manifest, table_path, library_path):
    recipes, texture_recipes = manifest.get("materials"), manifest.get("textures")
    require(manifest.get("version") == 1 and isinstance(recipes, list) and isinstance(texture_recipes, list),
            "materials.plist: invalid native material manifest")
    require(recipes and texture_recipes and len(recipes) < 0xFFFF and len(texture_recipes) < 0xFFFF,
            "materials.plist: invalid native table counts")
    raw = table_path.read_bytes()
    require(len(raw) >= MATERIAL_HEADER.size, "materials.bin: truncated header")
    magic, texture_count, program_count, sampler_count, material_count, map_count, uniform_count = \
        MATERIAL_HEADER.unpack_from(raw)
    require(magic == MATERIAL_MAGIC, f"materials.bin: bad magic {magic:#x}")
    require((texture_count, material_count) == (len(texture_recipes), len(recipes)),
            "materials.bin: texture/material counts differ from materials.plist")
    require(program_count and sampler_count and uniform_count, "materials.bin: empty program/sampler/uniform table")
    records_size = (texture_count * NATIVE_TEXTURE.size + program_count * NATIVE_PIPELINE.size +
                    sampler_count * NATIVE_SAMPLER.size + material_count * NATIVE_MATERIAL.size + map_count * 2)
    uniform_offset = (MATERIAL_HEADER.size + records_size + 15) & ~15
    require(len(raw) == uniform_offset + uniform_count * NATIVE_UNIFORM.size,
            f"materials.bin: size mismatch, expected {uniform_offset + uniform_count * NATIVE_UNIFORM.size}, found {len(raw)}")

    cursor = MATERIAL_HEADER.size
    texture_records = [NATIVE_TEXTURE.unpack_from(raw, cursor + i * NATIVE_TEXTURE.size)
                       for i in range(texture_count)]
    cursor += texture_count * NATIVE_TEXTURE.size
    pipeline_records = [NATIVE_PIPELINE.unpack_from(raw, cursor + i * NATIVE_PIPELINE.size)
                        for i in range(program_count)]
    cursor += program_count * NATIVE_PIPELINE.size
    sampler_records = [NATIVE_SAMPLER.unpack_from(raw, cursor + i * NATIVE_SAMPLER.size)
                       for i in range(sampler_count)]
    cursor += sampler_count * NATIVE_SAMPLER.size
    material_records = [NATIVE_MATERIAL.unpack_from(raw, cursor + i * NATIVE_MATERIAL.size)
                        for i in range(material_count)]
    cursor += material_count * NATIVE_MATERIAL.size
    maps = struct.unpack_from(f"<{map_count}H", raw, cursor) if map_count else ()
    uniform_records = [raw[uniform_offset + i * NATIVE_UNIFORM.size:
                          uniform_offset + (i + 1) * NATIVE_UNIFORM.size] for i in range(uniform_count)]

    texture_blob_path = table_path.with_name("textures.bin")
    require(texture_blob_path.is_file(), f"missing pack file: {texture_blob_path}")
    texture_blob_size = texture_blob_path.stat().st_size
    for index, (binary, source) in enumerate(zip(texture_records, texture_recipes)):
        off, length, width, height, depth, array_len, fmt, typ, mips, block, byte_count, reserved = binary
        expected = (int(source.get("offset", -1)), int(source.get("length", -1)),
                    int(source.get("width", 0)), int(source.get("height", 0)),
                    int(source.get("depth", 0)), int(source.get("arrayLength", 0)),
                    int(source.get("format", 0)), int(source.get("type", 0)), int(source.get("mips", 0)),
                    int(source.get("block", 0)), int(source.get("bytes", 0)), 0)
        require(binary == expected, f"materials.bin texture {index}: differs from materials.plist")
        require(width and height and depth and array_len and fmt and block and byte_count and 1 <= mips <= 16,
                f"texture {index}: invalid dimensions/format/mip metadata")
        require(typ in (2, 3, 5, 6, 7), f"texture {index}: unsupported Metal texture type {typ}")
        require(off + length <= texture_blob_size, f"texture {index}: payload range exceeds textures.bin")
        slices = 6 if typ == 5 else array_len
        expected_length = 0
        for level in range(mips):
            w, h, z = max(1, width >> level), max(1, height >> level), max(1, depth >> level)
            row = ((w + block - 1) // block) * byte_count
            image = row * ((h + block - 1) // block)
            expected_length += image * z * slices
        require(length == expected_length,
                f"texture {index}: payload length {length}, expected {expected_length} from mip layout")

    library = library_path.read_bytes()
    require(library.startswith(b"MTLB") and len(library) > 16, "City.metallib: invalid or truncated Metal library")
    def has_function(name):
        return name.encode("ascii") + b"\0" in library

    require(all(blend in (0, 1) and reserved == 0 for _v, _f, _c, blend, reserved in pipeline_records),
            "materials.bin: invalid pipeline blend/reserved field")
    require(len(set(pipeline_records)) == program_count, "materials.bin: duplicate interned pipeline records")
    used_pipelines = set()
    for index, (vertex, fragment, cutout, _blend, _reserved) in enumerate(pipeline_records):
        require(has_function(f"cityVertex{vertex}") and has_function(f"cityPixel{fragment}"),
                f"City.metallib: pipeline {index} shader function is missing")
        if cutout != 0xFFFF:
            require(has_function("cutoutVertex") and has_function(f"cutoutPixel{cutout}"),
                    f"City.metallib: pipeline {index} cutout function is missing")

    require(len(set(sampler_records)) == sampler_count, "materials.bin: duplicate interned sampler records")
    for index, (wrap_s, wrap_t, mip, anisotropy) in enumerate(sampler_records):
        require(wrap_s <= 4 and wrap_t <= 4 and mip in (0, 1) and 1 <= anisotropy <= 16,
                f"sampler {index}: invalid wrap/mip/anisotropy values")
    require(len(set(uniform_records)) == uniform_count, "materials.bin: duplicate interned uniform records")

    expected_maps = []
    sampler_ids, uniform_ids = {}, {}
    map_references = Counter()
    for recipe in recipes:
        ids = recipe.get("maps")
        require(isinstance(ids, list) and ids and len(ids) <= 255,
                "material recipe: invalid or empty maps")
        for texture_id in ids:
            require(type(texture_id) is int and 0 <= texture_id < texture_count,
                    f"material recipe: texture ID {texture_id} is out of range")
            expected_maps.append(texture_id)
            map_references[texture_id] += 1
    require(len(expected_maps) == map_count and tuple(expected_maps) == tuple(maps),
            "materials.bin: map table differs from materials.plist")

    for index, (recipe, record) in enumerate(zip(recipes, material_records)):
        pipeline_id, uniform_id, first_map, map_len, sampler_id, flags, mip_limit = record
        require(pipeline_id < program_count and sampler_id < sampler_count and uniform_id < uniform_count,
                f"material {index}: pipeline/sampler/uniform reference out of range")
        require(first_map + map_len <= map_count, f"material {index}: map range out of bounds")
        ids = recipe["maps"]
        require(map_len == len(ids) and tuple(maps[first_map:first_map + map_len]) == tuple(ids),
                f"material {index}: map range differs from materials.plist")
        stages = recipe.get("stages", {})
        require(isinstance(stages, dict) and all(isinstance(value, str) for value in stages.values()),
                f"material {index}: invalid shader stages")
        pipeline = pipeline_records[pipeline_id]
        expected_blend = int(bool(recipe.get("blend", False)))
        require(pipeline[3] == expected_blend, f"material {index}: blend state differs from materials.plist")
        sampler = (int(recipe.get("wrapS", 0)) & 0xFF, int(recipe.get("wrapT", 0)) & 0xFF,
                   int(bool(recipe.get("mip", False))), min(16, max(1, int(recipe.get("anisotropy", 0)))))
        if sampler not in sampler_ids:
            sampler_ids[sampler] = len(sampler_ids)
        require(sampler_records[sampler_id] == sampler and sampler_id == sampler_ids[sampler],
                f"material {index}: sampler differs from source or intern order")

        uniform = native_uniform(recipe)
        if uniform not in uniform_ids:
            uniform_ids[uniform] = len(uniform_ids)
        require(uniform_records[uniform_id] == uniform and uniform_id == uniform_ids[uniform],
                f"material {index}: uniforms differ from source or intern order")

        cull = 0 if recipe.get("doubleSided", False) else (1 if recipe.get("cullFront", False) else 2)
        all_stages = "\n".join(stages.values())
        expected_flags = (cull | (32 if "_geometry.position" in stages.get("geometry", "") else 0) |
                          (64 if "discard_fragment" in all_stages else 0) | (4 if expected_blend else 0) |
                          (8 if recipe.get("alphaTest", False) else 0) |
                          (16 if recipe.get("writesDepth", False) else 0))
        require(flags == expected_flags, f"material {index}: material flags differ from source semantics")
        shader_cutout = pipeline[2] != 0xFFFF
        require(shader_cutout == ("discard_fragment" in stages.get("fragment", "")),
                f"material {index}: cutout shader differs from source fragment stage")

        tex = texture_records[ids[0]]
        uv0, uv1 = recipe["uv0"], recipe["uv1"]
        can_limit = (map_references[ids[0]] == 1 and bool(recipe.get("mip", False)) and
                     not bool(recipe.get("alphaTest", False)) and tex[7] == 2 and tex[8] >= 2 and
                     float(uv0[0]) != 0 and float(uv1[1]) != 0 and float(uv0[1]) == 0 and float(uv1[0]) == 0)
        geometry = stages.get("geometry", "").replace("_geometry.color", "")
        if ("_geometry" in geometry or any("albedo" in stages.get(name, "")
                                           for name in ("surface", "fragment", "lighting"))):
            can_limit = False
        expected_mip_limit = min(((tex[2] | tex[3]) & -(tex[2] | tex[3])).bit_length() - 1, tex[8] - 1) if can_limit else 0
        require(mip_limit == expected_mip_limit, f"material {index}: mip limit differs from source coverage rule")
        used_pipelines.add(pipeline_id)
    require(len(sampler_ids) == sampler_count and len(uniform_ids) == uniform_count,
            "materials.bin: unused sampler or uniform record")
    require(used_pipelines == set(range(program_count)), "materials.bin: unused pipeline record")
    return {"textures": texture_count, "programs": program_count, "samplers": sampler_count,
            "materials": material_count, "maps": map_count, "uniforms": uniform_count}


def percentile(values, proportion: float) -> int:
    if not values:
        return 0
    ordered = sorted(values)
    rank = max(1, int(proportion * len(ordered) + 0.999999999))
    return int(ordered[min(len(ordered) - 1, rank - 1)])


def display_path(path: Path, root: Path) -> str:
    resolved = path.resolve()
    try:
        return str(resolved.relative_to(root.resolve()))
    except ValueError:
        return resolved.name


def group_name(layer: int) -> str:
    if layer == 0:
        return "global"
    if layer == 1:
        return "base"
    if layer == 2:
        return "detail"
    return {3: "procedural_buildings", 4: "procedural_terrain", 5: "procedural_road_detail"}[layer]


def texture_ids(materials, textures, material_ids):
    result = set()
    for material_id in material_ids:
        maps = materials[material_id].get("maps", [])
        require(isinstance(maps, list), f"material {material_id}: invalid maps")
        for texture_id in maps:
            require(isinstance(texture_id, int) and 0 <= texture_id < len(textures),
                    f"material {material_id}: texture ID out of range")
            result.add(texture_id)
    return result


def validate_textures_for_materials(materials, textures, material_ids, texture_size):
    for material_id in material_ids:
        maps = materials[material_id].get("maps", [])
        require(isinstance(maps, list), f"material {material_id}: invalid maps")
        for texture_id in maps:
            require(isinstance(texture_id, int) and 0 <= texture_id < len(textures),
                    f"material {material_id}: texture ID {texture_id} is out of range")
            record = textures[texture_id]
            off, length = int(record.get("offset", -1)), int(record.get("length", -1))
            require(off >= 0 and length >= 0 and off + length <= texture_size,
                    f"texture {texture_id}: payload range out of bounds")


def vertex_dedup_samples(geometry, mesh_records, sample_limit=12000):
    top = sorted(range(len(mesh_records)), key=lambda m: mesh_records[m][3] * mesh_records[m][4], reverse=True)[:5]
    result = []
    for mesh_id in top:
        _offset, _size, start, count, stride, _index_start, _index_bytes, _materials = mesh_records[mesh_id]
        sample_count = min(count, sample_limit)
        seen = set()
        for sample in range(sample_count):
            index = 0 if sample_count == 1 else sample * (count - 1) // (sample_count - 1)
            seen.add(bytes(geometry[start + index * stride:start + (index + 1) * stride]))
        result.append({"mesh": mesh_id, "vertices": count, "stride": stride, "sampled_vertices": sample_count,
                       "unique_sampled_vertices": len(seen),
                       "duplicate_sample_fraction": round(1 - len(seen) / sample_count, 6) if sample_count else 0})
    return result


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (PackError, OSError, ValueError, KeyError, TypeError, struct.error) as error:
        print(f"pack invalid: {error}", file=sys.stderr)
        raise SystemExit(1)
