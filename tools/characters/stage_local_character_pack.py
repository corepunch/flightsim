"""Stage an explicitly supplied private character preview, outside Git.

The caller supplies checksum-pinned local mesh packets and shared rig/clip
documents. This tool knows neither a retail game's names nor a particular
skeleton size. It does not decode retail assets or create animation keys.
Only the runtime streams are copied; duplicate per-model animation and
diagnostic data are deliberately excluded from the staged mesh.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import plistlib
import re
import shutil
import struct
import tempfile

from compact_offset_tracks import compact_frame_count


def digest(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def name(value: str) -> str:
    if (not isinstance(value, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_.-]{0,95}", value)
            or ".." in value):
        raise ValueError(f"Invalid local component ID: {value!r}")
    return value


def profile_family(rig: dict, profile: dict) -> str:
    family = name(profile.get("family", rig.get("family")))
    if "family" in rig and rig["family"] != family:
        raise ValueError("Conflicting profile and rig family")
    return family


def pinned(row: dict, base: Path, maximum: int) -> tuple[dict, str]:
    if not isinstance(row, dict):
        raise ValueError("Invalid input row")
    expected = row.get("sha256")
    if not isinstance(expected, str) or not re.fullmatch(r"[a-f0-9]{64}", expected):
        raise ValueError("Input must have an exact SHA256")
    path = (base / row["path"]).resolve(strict=True)
    if not path.is_file() or path.stat().st_size > maximum:
        raise ValueError("Missing or excessive external input")
    raw = path.read_bytes()
    if digest(raw) != expected:
        raise ValueError(f"Local input checksum mismatch: {path.name}")
    doc = plistlib.loads(raw)
    if not isinstance(doc, dict):
        raise ValueError("Local input is not a property list dictionary")
    if doc.get("privateLocalOnly") is not True:
        raise ValueError("External input must be explicitly owner-local")
    return doc, expected


def finite_number(value) -> bool:
    return type(value) in (int, float) and math.isfinite(value)


def checked_clips(rows: dict, bones: int, *, ordinary: bool = False, compact: bool = False) -> None:
    """Validate the external stream contract; native checks rigid matrices."""
    if not isinstance(rows, dict) or len(rows) > 96:
        raise ValueError("Invalid shared clip table")
    if ordinary and not {"idle", "walk", "run"} <= rows.keys():
        raise ValueError("Shared rig must declare ordinary locomotion")
    for key, row in rows.items():
        name(key)
        if not isinstance(row, dict):
            raise ValueError("Invalid source clip")
        frames, fps, duration, loop = (row.get(k) for k in ("frames", "fps", "duration", "loop"))
        if compact:
            if "frames" in row or not isinstance(row.get("authoredWorldSHA256"), str) or not re.fullmatch(r"[a-f0-9]{64}", row["authoredWorldSHA256"]):
                raise ValueError("Missing authored compact clip provenance")
            frame_count = compact_frame_count(row.get("compactPoseBytes"), bones)
        else:
            if ("compactPoseBytes" in row or not isinstance(frames, list) or not 1 <= len(frames) <= 4096
                    or any(not isinstance(frame, bytes) or len(frame) != bones*128 for frame in frames)):
                raise ValueError("Malformed sampled source clip")
            frame_count = len(frames)
        if (not finite_number(fps) or not 1 <= fps <= 240
                or not finite_number(duration) or not 0 < duration <= 180
                or type(loop) is not bool or (loop and frame_count < 2)):
            raise ValueError("Malformed sampled source clip")
        contact = row.get("continuousGroundContact", False)
        if type(contact) is not bool or (contact and not loop):
            raise ValueError("Continuous ground contact requires a looping clip")
        end_key = row.get("includesLoopEnd", False)
        if type(end_key) is not bool or (end_key and not loop):
            raise ValueError("An explicit loop endpoint requires a loop")
        intervals = frame_count if loop and not end_key else max(1, frame_count-1)
        if abs(duration - intervals/fps) > .50001/fps:
            raise ValueError("Source clip timing and sample count disagree")
        distance = row.get("distanceMetresPerCycle")
        if key in ("walk", "run") and distance is None:
            raise ValueError("Locomotion needs measured stride metadata")
        if distance is not None:
            stance, contacts = row.get("stancePhase"), row.get("contactPhases")
            strides = row.get("stridesPerClip", 1)
            if (not loop or not finite_number(distance) or not 0 < distance <= 20
                    or not finite_number(stance) or not 0 <= stance < 1
                    or not isinstance(contacts, list) or not contacts
                    or any(not finite_number(x) or not 0 <= x < 1 for x in contacts)
                    or contacts != sorted(set(contacts)) or type(strides) is not int or not 1 <= strides <= 16):
                raise ValueError("Invalid gait contact contract")
        if key == "idle" and (not loop or distance is not None):
            raise ValueError("Idle must be a time-clocked loop")
        if "groundBlendInEnd" in row or "groundBlendOutSeconds" in row:
            start, end = row.get("groundBlendInEnd"), row.get("groundBlendOutSeconds")
            if (loop or not finite_number(start) or not 0 <= start < 1
                    or not finite_number(end) or not 0 <= end <= 1 or not (start or end)):
                raise ValueError("Invalid finite ground-action transition")


def checked_floats(raw: bytes, count: int, label: str) -> None:
    if (not isinstance(raw, bytes) or len(raw) != count*4 or
            any(not math.isfinite(x[0]) for x in struct.iter_unpack("<f", raw))):
        raise ValueError(f"Invalid {label} attribute stream")


def rig_signature(doc: dict, *, compact: bool = False) -> tuple:
    names, parents, bind = doc.get("names"), doc.get("parents"), doc.get("bindWorld")
    if (not isinstance(names, list) or not 1 <= len(names) <= 512 or
            not all(isinstance(n, str) and n for n in names) or len(set(names)) != len(names)
            or not isinstance(parents, list) or len(parents) != len(names)
            or any(type(p) is not int or p < -1 or p >= i for i, p in enumerate(parents))
            or not isinstance(bind, bytes) or len(bind) != len(names)*128):
        raise ValueError("Invalid external rig signature")
    if not all(math.isfinite(x) for x in struct.unpack(f"<{len(bind)//8}d", bind)):
        raise ValueError("Non-finite source bind")
    checked_clips(doc.get("clips"), len(names), ordinary=True, compact=compact)
    motion_sets = doc.get("motionSets", {})
    if not isinstance(motion_sets, dict) or len(motion_sets) > 16:
        raise ValueError("Invalid semantic ordinary motion set table")
    for key, rows in motion_sets.items():
        if name(key)=="default":
            raise ValueError("Default is reserved for the shared ordinary clips")
        checked_clips(rows, len(names), compact=compact)
        if not rows or not rows.keys() <= {"idle", "walk", "run"}:
            raise ValueError("A motion set may select only complete ordinary clips")
    action_sets = doc.get("actionSets", {})
    if not isinstance(action_sets, dict) or len(action_sets) > 32:
        raise ValueError("Invalid physical action set table")
    for key, rows in action_sets.items():
        name(key)
        checked_clips(rows, len(names), compact=compact)
        if {"idle", "walk", "run"} & rows.keys():
            raise ValueError("An action set cannot silently replace ordinary motion")
    return names, parents, bind


def compatible_model(doc: dict, signature: tuple) -> None:
    names, parents, bind = signature
    if doc.get("names") != names or doc.get("parents") != parents:
        raise ValueError("Model uses a different ordered hierarchy")
    source_bind = doc.get("rawPoseWorld", {}).get("bind")
    if source_bind is not None:
        if not isinstance(source_bind, bytes) or len(source_bind) != len(bind):
            raise ValueError("Model source bind stream has the wrong size")
        a, b = struct.unpack(f"<{len(bind)//8}d", source_bind), struct.unpack(f"<{len(bind)//8}d", bind)
        if any(not math.isfinite(x) or abs(x-y) > 1e-9 for x, y in zip(a, b)):
            raise ValueError("Model source bind differs from the shared rig")
    elif doc.get("bindWorldSHA256") != digest(bind):
        raise ValueError("Model has no matching verified bind")

    count = doc.get("vertexCount")
    if (type(count) is not int or not 1 <= count <= 50000 or
            not isinstance(doc.get("elements"), list) or not doc["elements"] or
            not isinstance(doc.get("rawToScene"), bytes) or len(doc["rawToScene"]) != 128):
        raise ValueError("Invalid external model streams")
    for field in ("starts", "records", "uv"):
        if not isinstance(doc.get(field), bytes) or not doc[field]:
            raise ValueError(f"Missing external model stream: {field}")
    if len(doc["starts"]) != 4*(count+1) or len(doc["records"]) % 32:
        raise ValueError("Incorrect external influence stream length")
    offsets = struct.unpack(f"<{count+1}I", doc["starts"])
    influence_count = len(doc["records"])//32
    if offsets[0] or offsets[-1] != influence_count:
        raise ValueError("Invalid source influence boundaries")
    rows = list(struct.iter_unpack("<I7f", doc["records"]))
    for begin, end in zip(offsets, offsets[1:]):
        if not 0 < end-begin <= len(names) or end > influence_count:
            raise ValueError("Invalid per-vertex source influence count")
        weights = rows[begin:end]
        if (any(row[0] >= len(names) or row[1] < 0 or
                not all(math.isfinite(x) for x in row[1:]) for row in weights)
                or abs(sum(row[1] for row in weights)-1) > 2e-6):
            raise ValueError("Invalid original per-influence source row")
    checked_floats(doc["uv"], count*2, "UV")
    if "colors" in doc:
        checked_floats(doc["colors"], count*4, "color")
    triangles = 0
    for element in doc["elements"]:
        if not isinstance(element, dict):
            raise ValueError("Invalid model material element")
        if type(element.get("groundSupport", False)) is not bool:
            raise ValueError("Invalid ground support marker")
        indices = element.get("triangles")
        if (not isinstance(indices, bytes) or not indices or len(indices) % 12
                or any(i[0] >= count for i in struct.iter_unpack("<I", indices))):
            raise ValueError("Invalid original indexed triangles")
        triangles += len(indices)//12
        if "imageBytes" in element and (not isinstance(element["imageBytes"], bytes)
                or not 0 < len(element["imageBytes"]) <= 16*1024*1024):
            raise ValueError("Invalid local image payload")
    if type(doc.get("triangleCount")) is not int or not 0 < triangles <= 100000 or triangles != doc["triangleCount"]:
        raise ValueError("External triangle count disagrees with indexed elements")


def _atomic_write(folder: Path, filename: str, data: bytes) -> dict:
    file = folder / filename
    with file.open("xb") as handle:
        handle.write(data)
    file.chmod(0o600)
    return {"file": filename, "sha256": digest(data)}


def stage(plan_path: Path, output: Path) -> dict:
    plan_path = plan_path.resolve(strict=True)
    output = output.resolve()
    # Do not let a local reference packet accidentally become a repository
    # asset or a version-controlled game bundle. Existing output stays intact.
    if output.exists() or any((p / ".git").exists() for p in (output, *output.parents)):
        raise ValueError("Use a new owner-local output directory outside every Git checkout")
    raw_plan = plan_path.read_bytes()
    plan = json.loads(raw_plan)
    if (not isinstance(plan, dict) or plan.get("schema") != 1
            or plan.get("privateLocalOnly") is not True
            or type(plan.get("comparisonOnly", False)) is not bool
            or not all(isinstance(plan.get(k), dict) and plan[k] for k in ("rigs", "profiles", "appearances"))):
        raise ValueError("Invalid explicit owner-local staging plan")
    if not output.parent.is_dir():
        raise ValueError("Output parent must already exist")
    scratch = Path(tempfile.mkdtemp(prefix=".character-pack-", dir=output.parent))
    scratch.chmod(0o700)
    try:
        rig_rows, profiles, signatures, action_sets, motion_sets = {}, {}, {}, {}, {}
        source_receipt = {"planSHA256": digest(raw_plan), "rigs": {}, "profiles": {}}
        for key, row in plan["rigs"].items():
            key = name(key)
            doc, source_hash = pinned(row, plan_path.parent, 64*1024*1024)
            signatures[key] = rig_signature(doc)
            action_sets[key] = set(doc.get("actionSets", {}))
            motion_sets[key] = set(doc.get("motionSets", {}))
            data = plistlib.dumps(doc, fmt=plistlib.FMT_BINARY, sort_keys=True)
            rig_rows[key] = _atomic_write(scratch, f"rig-{key}.plist", data)
            if "family" in row:
                rig_rows[key]["family"] = name(row["family"])
            source_receipt["rigs"][key] = source_hash
        for key, row in plan["profiles"].items():
            key = name(key)
            rig_key = name(row["rig"])
            if rig_key not in signatures:
                raise ValueError("Unknown shared model rig")
            doc, source_hash = pinned(row, plan_path.parent, 64*1024*1024)
            compatible_model(doc, signatures[rig_key])
            height = row["height"]
            if type(height) not in (int, float) or not math.isfinite(height) or not 1.4 <= height <= 2.2:
                raise ValueError("Invalid model reference height")
            packed = {k: doc[k] for k in ("names", "parents", "vertexCount", "triangleCount",
                      "starts", "records", "rawToScene", "uv", "elements", "privateLocalOnly")}
            if "colors" in doc:
                packed["colors"] = doc["colors"]
            packed["bindWorldSHA256"] = digest(signatures[rig_key][2])
            # Material side mode must be an explicit, reversible input choice.
            if "doubleSided" in row:
                if type(row["doubleSided"]) is not bool:
                    raise ValueError("Material side mode must be a boolean")
                packed["elements"] = [{**e, "doubleSided": e.get("doubleSided", row["doubleSided"])}
                                      for e in packed["elements"]]
            data = plistlib.dumps(packed, fmt=plistlib.FMT_BINARY, sort_keys=True)
            profiles[key] = {**_atomic_write(scratch, f"model-{key}.plist", data),
                             "rig": rig_key, "height": height}
            family = profile_family(rig_rows[rig_key], row)
            if "family" in row:
                profiles[key]["family"] = family
            if row.get("motionSet") is not None:
                chosen = name(row["motionSet"])
                if chosen not in motion_sets[rig_key]:
                    raise ValueError(f"Unknown declared garment motion family: {key}")
                profiles[key]["motionSet"] = chosen
            source_receipt["profiles"][key] = source_hash
        appearances = plan["appearances"]
        for key, row in appearances.items():
            name(key)
            family = name(row["family"])
            variants = row.get("variants")
            if not isinstance(variants, list) or not variants:
                raise ValueError("An appearance needs at least one actual model")
            for variant in variants:
                if variant not in profiles or profile_family(rig_rows[profiles[variant]["rig"]], profiles[variant]) != family:
                    raise ValueError(f"Invalid appearance/model family: {key}")
            if row.get("actionSet") is not None:
                chosen = name(row["actionSet"])
                if any(chosen not in action_sets[profiles[variant]["rig"]] for variant in variants):
                    raise ValueError(f"Missing explicit physical action calibration: {key}")
        manifest = {"schema": 2, "privateLocalOnly": True,
                    "comparisonOnly": plan.get("comparisonOnly", False),
                    "rigs": rig_rows, "profiles": profiles, "appearances": appearances}
        m = json.dumps(manifest, indent=2, sort_keys=True).encode()+b"\n"
        _atomic_write(scratch, "manifest.json", m)
        source_receipt["manifestSHA256"] = digest(m)
        _atomic_write(scratch, "source-receipt.json",
                      json.dumps(source_receipt, indent=2, sort_keys=True).encode()+b"\n")
        os.rename(scratch, output)
        return manifest
    finally:
        if scratch.exists():
            shutil.rmtree(scratch)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("plan", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    result = stage(args.plan, args.output)
    print(f"Checked {len(result['rigs'])} shared rigs and {len(result['profiles'])} external models")
