#!/usr/bin/env python3
"""Cook deterministic SKL1 animation tracks from a USD/USDZ motion archive."""
from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
import struct

from pxr import Usd, UsdSkel

HEADER = struct.Struct("<4s7I32s")
JOINT = struct.Struct("<IIII")
CONSTANT = 0x80000000
ROOT_PARENT = 0xFFFFFFFF


def fail(message: str) -> None:
    raise ValueError(message)


def source_tracks(archive: Path):
    archive = archive.expanduser().resolve(strict=True)
    if not archive.is_file() or archive.suffix.lower() not in (".usdz", ".usd", ".usda", ".usdc"):
        fail("input must be a USD or USDZ archive")
    stage = Usd.Stage.Open(str(archive))
    if stage is None:
        fail(f"cannot open USD source: {archive}")
    skels = [UsdSkel.Skeleton(p) for p in stage.Traverse() if p.IsA(UsdSkel.Skeleton)]
    anims = [UsdSkel.Animation(p) for p in stage.Traverse() if p.IsA(UsdSkel.Animation)]
    if len(skels) != 1 or len(anims) != 1:
        fail("source must contain exactly one skeleton and one animation")
    skeleton, animation = skels[0], anims[0]
    joints = [str(x) for x in (skeleton.GetJointsAttr().Get() or [])]
    if not joints or len(joints) > 512 or joints != [str(x) for x in (animation.GetJointsAttr().Get() or [])]:
        fail("skeleton and animation must have the same 1..512 ordered joints")
    parents, indices = [], {}
    for i, path in enumerate(joints):
        try:
            path.encode("ascii")
        except UnicodeEncodeError:
            fail("joint paths must be ASCII")
        if not path or path.startswith("/") or path.endswith("/") or "//" in path or any(ord(c) < 32 or ord(c) > 126 for c in path):
            fail(f"invalid joint path: {path!r}")
        parent_path = path.rpartition("/")[0]
        parent = indices.get(parent_path, ROOT_PARENT) if parent_path else ROOT_PARENT
        if parent != ROOT_PARENT and parent >= i:
            fail("joint parent must precede its child")
        parents.append(parent)
        indices[path] = i
    rest = skeleton.GetRestTransformsAttr().Get() or []
    if len(rest) != len(joints):
        fail("rest transform count does not match joint count")
    for matrix in rest:
        scale = UsdSkel.DecomposeTransform(matrix)[2]
        if any(not math.isfinite(float(v)) or abs(float(v) - 1.0) > 1e-5 for v in scale):
            fail("non-unit authored joint scale is unsupported")
    t_attr, r_attr, s_attr = animation.GetTranslationsAttr(), animation.GetRotationsAttr(), animation.GetScalesAttr()
    times = t_attr.GetTimeSamples()
    if len(times) < 2 or times != r_attr.GetTimeSamples():
        fail("translation and rotation need matching uniform samples (at least two)")
    if s_attr.GetTimeSamples():
        if s_attr.GetTimeSamples() != times:
            fail("scale samples must match translation sample times")
        for time in times:
            scales = s_attr.Get(time) or []
            if len(scales) != len(joints) or any(not math.isfinite(float(v)) or abs(float(v)-1) > 1e-5 for scale in scales for v in scale):
                fail("non-unit animated scale is unsupported")
    step = times[1] - times[0]
    if abs(times[0]) > 1e-8 or not math.isfinite(step) or step <= 0 or any(abs(t-i*step) > 1e-7 for i,t in enumerate(times)):
        fail("samples must be uniform and start at timecode zero")
    fps_f = float(stage.GetTimeCodesPerSecond()) / step
    fps = round(fps_f)
    if not math.isfinite(fps_f) or not 1 <= fps <= 1000 or abs(fps_f-fps) > 1e-7:
        fail("sample rate must be an integral 1..1000 frames per second")
    if len(times) > 4096:
        fail("animation exceeds 4096 frames")
    translations, rotations = [], []
    for time in times:
        ts, qs = t_attr.Get(time) or [], r_attr.Get(time) or []
        if len(ts) != len(joints) or len(qs) != len(joints):
            fail("sample channel count does not match joint count")
        tframe, qframe = [], []
        for v in ts:
            x = tuple(struct.unpack("<f", struct.pack("<f", float(a)))[0] for a in v)
            if len(x) != 3 or not all(math.isfinite(a) for a in x):
                fail("translation contains a non-finite or invalid value")
            tframe.append(x)
        for q in qs:
            x = tuple(struct.unpack("<f", struct.pack("<f", float(a)))[0] for a in (*q.GetImaginary(), q.GetReal()))
            norm2 = sum(a*a for a in x)
            if not all(math.isfinite(a) for a in x) or abs(norm2-1) > 1e-4:
                fail("rotation quaternion must be finite and unit length")
            qframe.append(x)
        translations.append(tframe)
        rotations.append(qframe)
    return archive, joints, parents, fps, translations, rotations


def encode(archive: Path, joints: list[str], parents: list[int], fps: int, ts, qs) -> bytes:
    frames, count = len(ts), len(joints)
    names = bytearray()
    path_offsets = []
    name_base = HEADER.size + count * JOINT.size
    for path in joints:
        path_offsets.append(name_base + len(names))
        names.extend(path.encode("ascii") + b"\0")
    names.extend(b"\0" * (-len(names) % 4))
    data_base = name_base + len(names)
    data, records = bytearray(), []
    for i in range(count):
        t = [ts[f][i] for f in range(frames)]
        q = [qs[f][i] for f in range(frames)]
        tc = all(struct.pack("<3f", *x) == struct.pack("<3f", *t[0]) for x in t[1:])
        qc = all(struct.pack("<4f", *x) == struct.pack("<4f", *q[0]) for x in q[1:])
        toff = data_base + len(data)
        for x in (t[:1] if tc else t): data.extend(struct.pack("<3f", *x))
        qoff = data_base + len(data)
        for x in (q[:1] if qc else q): data.extend(struct.pack("<4f", *x))
        if max(toff, qoff) >= CONSTANT: fail("SKL1 offset exceeds 31-bit address space")
        records.append(JOINT.pack(path_offsets[i], parents[i], toff | (CONSTANT if tc else 0), qoff | (CONSTANT if qc else 0)))
    total = data_base + len(data)
    return HEADER.pack(b"SKL1", total, count, frames, fps, name_base, data_base, 0,
                       hashlib.sha256(archive.read_bytes()).digest()) + b"".join(records) + names + data


def decode(blob: bytes) -> dict:
    if len(blob) < HEADER.size: fail("truncated SKL1 header")
    magic, total, count, frames, fps, name_base, data_base, reserved, digest = HEADER.unpack_from(blob)
    if magic != b"SKL1" or total != len(blob) or not 1 <= count <= 512 or not 2 <= frames <= 4096: fail("invalid SKL1 header")
    if not 1 <= fps <= 1000 or reserved or name_base != HEADER.size + count*JOINT.size: fail("invalid SKL1 header fields")
    if not name_base <= data_base <= len(blob) or data_base % 4: fail("invalid SKL1 table offsets")
    records = [JOINT.unpack_from(blob, HEADER.size+i*JOINT.size) for i in range(count)]
    names, parents, expected = [], [], data_base
    name_cursor = name_base
    for i, (path_off, parent, traw, qraw) in enumerate(records):
        if path_off != name_cursor or not name_base <= path_off < data_base: fail("joint paths are not tightly ordered")
        end = blob.find(b"\0", path_off, data_base)
        if end < 0: fail("unterminated joint path")
        try: path = blob[path_off:end].decode("ascii")
        except UnicodeDecodeError: fail("non-ASCII joint path")
        if not path or path.startswith("/") or path.endswith("/") or "//" in path or any(ord(c)<32 or ord(c)>126 for c in path): fail("invalid joint path")
        name_cursor = end + 1
        if parent != ROOT_PARENT and not 0 <= parent < i: fail("invalid joint parent index")
        names.append(path); parents.append(parent)
        for raw, width in ((traw, 12), (qraw, 16)):
            off, samples = raw & ~CONSTANT, 1 if raw & CONSTANT else frames
            if off != expected or off + width*samples > len(blob): fail("track data is not tightly sequential")
            expected += width*samples
    if expected != len(blob) or len(set(names)) != count: fail("trailing data or duplicate joint paths")
    if any(blob[name_cursor:data_base]): fail("nonzero name-table padding")
    name_indices = {path: i for i, path in enumerate(names)}
    for i, path in enumerate(names):
        parent_path = path.rpartition("/")[0]
        expected_parent = name_indices.get(parent_path, ROOT_PARENT) if parent_path else ROOT_PARENT
        if parents[i] != expected_parent: fail("joint parent does not match path topology")
    ts, qs = [[] for _ in range(frames)], [[] for _ in range(frames)]
    for i, (_, _, traw, qraw) in enumerate(records):
        for target, raw, fmt in ((ts, traw, "<3f"), (qs, qraw, "<4f")):
            off = raw & ~CONSTANT; n = 1 if raw & CONSTANT else frames; width = struct.calcsize(fmt)
            samples = [struct.unpack_from(fmt, blob, off+j*width) for j in range(n)]
            if any(not math.isfinite(v) for sample in samples for v in sample): fail("non-finite SKL1 sample")
            if fmt == "<4f" and any(abs(sum(v*v for v in sample)-1)>1e-4 for sample in samples): fail("invalid quaternion in SKL1 track")
            for f in range(frames): target[f].append(samples[0 if n == 1 else f])
    return {"joints": names, "parents": parents, "fps": fps, "translations": ts, "rotations": qs, "source_sha256": digest.hex()}


def cook(source: Path, output: Path) -> dict:
    archive, joints, parents, fps, ts, qs = source_tracks(source)
    blob = encode(archive, joints, parents, fps, ts, qs)
    result = decode(blob)
    if result["joints"] != joints or result["parents"] != parents or result["fps"] != fps: fail("SKL1 decode changed rig metadata")
    for original, decoded in ((ts, result["translations"]), (qs, result["rotations"])):
        for a, b in zip(original, decoded):
            if [struct.pack("<"+str(len(x))+"f", *x) for x in a] != [struct.pack("<"+str(len(x))+"f", *x) for x in b]:
                fail("SKL1 decode changed a sample")
    output = output.expanduser().absolute()
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(blob)
    return {"output": str(output), "joints": len(joints), "frames": len(ts), "fps": fps, "bytes": len(blob), "source_sha256": result["source_sha256"]}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="one USD/USDZ animation source")
    parser.add_argument("output", type=Path, help="one output .skl file, or output directory with --batch")
    parser.add_argument("--batch", action="store_true", help="cook all animatable USDZ files in source directory")
    args = parser.parse_args()
    try:
        if args.batch:
            if not args.source.is_dir(): fail("batch source must be a directory")
            args.output.mkdir(parents=True, exist_ok=True)
            results = []
            for path in sorted(args.source.glob("*.usdz")):
                try: results.append(cook(path, args.output/(path.stem+".skl")))
                except ValueError as exc:
                    if "exactly one skeleton and one animation" not in str(exc): raise
            print(f"cooked {len(results)} animation archives")
            for r in results: print(f"{r['output']}: {r['joints']} joints, {r['frames']} frames at {r['fps']} fps")
        else:
            if args.output.suffix.lower() != ".skl": fail("output must be a .skl file")
            print(json.dumps(cook(args.source, args.output), sort_keys=True))
    except (OSError, ValueError, TypeError, struct.error) as exc:
        parser.exit(1, f"SKL1 cook failed: {exc}\n")


if __name__ == "__main__": main()
