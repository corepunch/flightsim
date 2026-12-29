#!/usr/bin/env python3
"""Cook animation-only Mixamo X Bot FBXs for the original tactics marine."""
import argparse
import ast
from hashlib import sha256
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

import numpy as np

HERE = Path(__file__).resolve().parent
GAME = HERE.parent
import mixamo_format as usd
import importlib.util

_builder_spec = importlib.util.spec_from_file_location("tactics_soldier_builder", HERE / "build-tactics-soldier.py")
soldier = importlib.util.module_from_spec(_builder_spec)
_builder_spec.loader.exec_module(soldier)

AXES = np.array([[1., 0., 0.], [0., 0., 1.], [0., -1., 0.]])
SLOTS = {"ready", "attack", "hit", "death"}


def field(source, key):
    match = re.search(rf"\b{key} = (\[.*\])", source)
    if not match:
        raise ValueError(f"Canonical skeleton has no {key}")
    return ast.literal_eval(match[1])


def samples(bvh, paths, bind, rest):
    positions, parent_names, rotations, move = usd.read_samples(bvh)
    names = [path.rsplit("/", 1)[-1] for path in paths]
    parents = [names.index(p.rsplit("/", 1)[0].rsplit("/", 1)[-1]) if "/" in p else -1 for p in paths]
    if list(positions) != names or parent_names != [names[p] if p >= 0 else None for p in parents]:
        raise ValueError(f"{bvh.name}: source must use the canonical X Bot joint hierarchy")
    source_bind = np.stack([AXES @ positions[name] * .01 for name in names])
    np.testing.assert_allclose(source_bind, bind[:, :3, 3], atol=1e-5, rtol=0,
                               err_msg=f"{bvh.name}: bind offsets differ from the soldier")
    if len(move) < 8:
        raise ValueError(f"{bvh.name}: insufficient 30 Hz samples")
    world = np.stack([rotations[name] for name in names], axis=1)
    local = world.copy()
    for i, parent in enumerate(parents):
        if parent >= 0:
            local[:, i] = world[:, parent].swapaxes(-1, -2) @ world[:, i]
    t = np.broadcast_to(rest[:, :3, 3], (*local.shape[:2], 3)).copy()
    # Keep authored weight shifts and fall translation relative to the cell
    # where playback starts; the actor's game position is never changed.
    t[:, 0] += (move @ AXES.T) * .01
    t[:, 0, (0, 2)] -= t[0, 0, (0, 2)].copy()
    return t, usd.quaternions(AXES @ local @ AXES.T)


def runtime_aliases(paths):
    aliases = {"Spine2": "Chest"}
    for side, suffix in (("Left", "_L"), ("Right", "_R")):
        for original, runtime in (("Arm", "Shoulder"), ("UpLeg", "UpperLeg"), ("Leg", "LowerLeg"), ("Foot", "Foot")):
            aliases[side + original] = runtime + suffix
    return ["/".join(aliases.get(name, name) for name in path.split("/")) for path in paths]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=GAME / "data/people")
    parser.add_argument("--mixamo-cache", type=Path, required=True, help="authorized local cache with the SHA-256-pinned idle source package")
    parser.add_argument("--clip", metavar=("SLOT", "MIXAMO_FBX"), nargs=2, action="append", required=True)
    args = parser.parse_args()
    clips = {slot: Path(path).resolve() for slot, path in args.clip}
    if len(clips) != len(args.clip) or not clips.keys() <= SLOTS:
        parser.error("Use each of ready, attack, hit and death at most once")
    for path in clips.values():
        if path.suffix.lower() != ".fbx" or not path.is_file():
            parser.error(f"Missing FBX: {path.name}")
    reference = subprocess.check_output(["usdcat", soldier.source_package(args.mixamo_cache.expanduser().resolve(), "idle-male")], text=True)
    paths = field(reference, "joints")
    bind = np.array(field(reference, "bindTransforms")).transpose(0, 2, 1)
    rest = np.array(field(reference, "restTransforms")).transpose(0, 2, 1)
    args.out.mkdir(parents=True, exist_ok=True)
    manifest = args.out / "tactics-combat-sources.json"
    records = json.loads(manifest.read_text()) if manifest.is_file() else {}
    with tempfile.TemporaryDirectory(prefix="tactics-combat-") as directory:
        work = Path(directory)
        outputs = []
        for slot, source in clips.items():
            bvh = work / f"{slot}.bvh"
            subprocess.run(["scener", "--convert-mocap", source, "--output", bvh, "--fps", "30",
                            "--scale", "100"], check=True)
            take = samples(bvh, paths, bind, rest)
            package = f"tactics-soldier-{slot}.usdz"
            usd.cook("\n".join(usd.skeleton(runtime_aliases(paths), bind, rest, take) + ["}", ""]), package, work)
            outputs.append(package)
            records[slot] = {"filename": source.name, "sha256": sha256(source.read_bytes()).hexdigest(),
                             "frames": len(take[0]), "framesPerSecond": 30}
        for package in outputs:
            shutil.copyfile(work / package, args.out / package)
        manifest.write_text(json.dumps(records, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
