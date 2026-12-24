"""Measure stance metadata from complete authored, simple USD skin exports.

The official usdcat converts USDZ to its textual representation; this tool
reads the specific single-SkelRoot/LBS export contract used by our existing
wardrobes (identity mesh/root transforms, ordered joints, sampled unit-scale
quaternions and translations, a repeated final loop key). It never modifies
the asset or emits joints, weights, images or keys. Unsupported exports fail
rather than inventing stance metadata.
"""
from __future__ import annotations

import argparse
import ast
import hashlib
import json
from pathlib import Path
import re
import subprocess

import numpy as np

from stance_metadata import estimate_stance


def array(text: str, declaration: str) -> np.ndarray:
    matches = re.findall(re.escape(declaration) + r"\s*=\s*(\[.*?\])", text, re.S)
    if not matches:
        raise ValueError(f"Missing USD field {declaration}")
    values = [np.asarray(ast.literal_eval(match)) for match in matches]
    if any(not np.array_equal(values[0], value) for value in values[1:]):
        raise ValueError(f"Inconsistent USD field {declaration}")
    return values[0]


def samples(text: str, declaration: str) -> tuple[np.ndarray, np.ndarray]:
    match = re.search(re.escape(declaration) + r"\s*=\s*\{(.*?)\}", text, re.S)
    if not match:
        raise ValueError(f"Missing USD sampled field {declaration}")
    pairs = re.findall(r"(\d+):\s*(\[.*?\])", match.group(1), re.S)
    if not pairs:
        raise ValueError(f"Empty USD sampled field {declaration}")
    return np.asarray([int(key) for key, _ in pairs]), np.asarray(
        [ast.literal_eval(value) for _, value in pairs], dtype=float)


def rotation_matrices(quaternion: np.ndarray) -> np.ndarray:
    """USD real-first quaternions, column-vector rotation convention."""
    norm = np.linalg.norm(quaternion, axis=-1, keepdims=True)
    if not np.isfinite(norm).all() or np.any(abs(norm-1) > 1e-4):
        raise ValueError("Non-unit USD rotations")
    w, x, y, z = np.moveaxis(quaternion/norm, -1, 0)
    return np.stack([
        1-2*(y*y+z*z), 2*(x*y-z*w), 2*(x*z+y*w),
        2*(x*y+z*w), 1-2*(x*x+z*z), 2*(y*z-x*w),
        2*(x*z-y*w), 2*(y*z+x*w), 1-2*(x*x+y*y),
    ], axis=-1).reshape(*quaternion.shape[:-1], 3, 3)


def body(text: str, left: tuple[str, str], right: tuple[str, str]):
    if (text.count('def SkelRoot "') != 1 or text.count('def Mesh "') != 1
            or 'xformOpOrder' in text):
        raise ValueError("Unsupported transformed or multiple-mesh USD layout")
    transform = re.search(r"matrix4d primvars:skel:geomBindTransform\s*=\s*(.*)",text)
    if transform and not np.array_equal(np.asarray(ast.literal_eval(transform.group(1))),np.eye(4)):
        raise ValueError("Unsupported nonidentity mesh bind transform")
    names = array(text, "uniform token[] joints").tolist()
    positions = array(text, "point3f[] points")
    ids = array(text, "int[] primvars:skel:jointIndices").reshape(len(positions), -1)
    weights = array(text, "float[] primvars:skel:jointWeights").reshape(len(positions), -1)
    # USD matrix literal rows are row-vector convention; transpose once.
    bind = array(text, "uniform matrix4d[] bindTransforms").transpose(0, 2, 1)
    if (not names or len(set(names)) != len(names) or positions.ndim != 2 or positions.shape[1] != 3
            or bind.shape != (len(names), 4, 4) or ids.shape != weights.shape
            or not np.isfinite(positions).all() or not np.isfinite(bind).all()
            or ids.min() < 0 or ids.max() >= len(names)
            or not np.isfinite(weights).all() or weights.min() < 0
            or not np.allclose(weights.sum(1), 1, atol=1e-5, rtol=0)):
        raise ValueError("Invalid USD skin contract")
    membership = np.zeros((2, len(positions)))
    for side, feet in enumerate((left, right)):
        for name in feet:
            candidates = [i for i, path in enumerate(names) if path.split("/")[-1] == name]
            if len(candidates) != 1:
                raise ValueError(f"Missing or ambiguous actual foot joint {name}")
            membership[side] += np.sum((ids == candidates[0])*weights, axis=1)
    return names, positions, weights, ids, bind, membership


def sample_skin(text: str, model):
    names, positions, weights, ids, bind, membership = model
    if names != array(text, "uniform token[] joints").tolist():
        raise ValueError("USD clip and skin joint order differ")
    if not np.array_equal(bind, array(text, "uniform matrix4d[] bindTransforms").transpose(0, 2, 1)):
        raise ValueError("USD clip and skin bind matrices differ")
    time = re.search(r"timeCodesPerSecond\s*=\s*([\d.]+)", text)
    if not time:
        raise ValueError("Missing physical source frame rate")
    fps = float(time.group(1))
    keys, quaternions = samples(text, "quatf[] rotations.timeSamples")
    translation_keys, translations = samples(text, "float3[] translations.timeSamples")
    if (not np.array_equal(keys, translation_keys) or not np.array_equal(keys, np.arange(len(keys)))
            or quaternions.shape != (len(keys), len(names), 4)
            or translations.shape != (len(keys), len(names), 3)
            or not np.isfinite(translations).all()
            or not np.allclose(quaternions[0], quaternions[-1], atol=1e-6, rtol=0)
            or not np.allclose(translations[0], translations[-1], atol=1e-6, rtol=0)):
        raise ValueError("Expected complete consecutive source keys and repeated loop endpoint")
    # These exports have no animated scale. Reject a changed contract.
    if "half3[] scales =" in text and not np.allclose(array(text,"half3[] scales"),1):
        raise ValueError("Unsupported nonunit joint scale")
    if "scales.timeSamples" in text:
        scale_keys, scales = samples(text, "half3[] scales.timeSamples")
        if not np.array_equal(scale_keys, keys) or not np.allclose(scales, 1):
            raise ValueError("Unsupported animated scale")
    # Last authored key repeats the first and marks the loop's exclusive end.
    worlds = np.tile(np.eye(4), (len(keys)-1, len(names), 1, 1))
    worlds[:, :, :3, :3] = rotation_matrices(quaternions[:-1])
    worlds[:, :, :3, 3] = translations[:-1]
    for joint, path in enumerate(names):
        if "/" in path:
            parent = names.index(path.rsplit("/", 1)[0])
            if parent >= joint:
                raise ValueError("USD joints must be in hierarchy order")
            worlds[:, joint] = worlds[:, parent] @ worlds[:, joint]
    skin_matrices = worlds @ np.linalg.inv(bind)
    points = np.column_stack([positions, np.ones(len(positions))])
    posed = np.einsum("nvkij,vkj->nvki", skin_matrices[:, ids],
                      np.broadcast_to(points[:, None, :], (len(points), ids.shape[1], 4)))
    return np.sum(posed[..., :3]*weights[None, :, :, None], axis=2), fps


def usda(path: Path, usdcat: str) -> str:
    if path.suffix not in (".usd", ".usdc", ".usda", ".usdz") or not path.is_file():
        raise ValueError(f"No actual USD file: {path}")
    process = subprocess.run([usdcat, str(path)], check=True, capture_output=True, text=True)
    return process.stdout


def measure(directory: Path, representative: dict[str, str], *,
            feet: tuple[tuple[str, str], tuple[str, str]], height: float,
            provenance: str, usdcat: str = "usdcat") -> dict:
    manifest = json.loads((directory/"motions.json").read_text())
    output = {"version": 1, "provenance": provenance, "families": {}}
    for family, actor in representative.items():
        model = body(usda(directory/f"{actor}.usdz", usdcat), *feet)
        rows = {}
        for gait in ("walk", "run"):
            source = manifest["families"][family][gait]
            take = source["take"]
            clip = directory/f"{take}.usdz"
            posed, fps = sample_skin(usda(clip, usdcat), model)
            duration = len(posed)/fps
            speed = source["metresPerSecond"]
            result = estimate_stance(model[1], posed, model[-1], fps=fps, height=height,
                                     authored_distance=speed*duration, multi_stride=True)
            rows[gait] = {
                "take": take,
                "clipSHA256": hashlib.sha256(clip.read_bytes()).hexdigest(),
                "duration": duration,
                "strides": result["stridesPerClip"],
                "leftStance": result["stancePhase"],
                "contacts": result["contactPhases"],
                "declaredMetresPerSecond": speed,
                "measuredMetresPerSecond": result["stanceFitMetresPerSecond"],
            }
        output["families"][family] = rows
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--representative", nargs="+", required=True, metavar="FAMILY=ACTOR")
    parser.add_argument("--left-foot", nargs=2, required=True)
    parser.add_argument("--right-foot", nargs=2, required=True)
    parser.add_argument("--height", type=float, required=True)
    parser.add_argument("--provenance", required=True)
    parser.add_argument("--usdcat", default="usdcat")
    args = parser.parse_args()
    representative = dict(row.split("=", 1) for row in args.representative)
    if not representative or any(not re.fullmatch(r"[a-z0-9_-]+", n)
                                 for item in representative.items() for n in item):
        raise ValueError("Declare actual family and actor basenames")
    data = measure(args.directory, representative, feet=(tuple(args.left_foot), tuple(args.right_foot)),
                   height=args.height, provenance=args.provenance, usdcat=args.usdcat)
    with args.output.open("x") as handle:
        handle.write(json.dumps(data, indent=2)+"\n")


if __name__ == "__main__":
    main()
