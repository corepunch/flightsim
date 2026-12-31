#!/usr/bin/env python3
"""Cook a separately versioned owner-local pack without changing its authored source."""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from compact_offset_tracks import CODEC
from verify_pack import verify

ROOT = Path(__file__).resolve().parents[2]
SKELETAL = ROOT / "plugins/skeletal"
STRIDE = ROOT / "plugins/locomotion/client/Stride.m"
SOLES = ROOT / "plugins/locomotion/client/SolePlacement.m"
RECEIPT = "compact-cook-receipt.json"


def build_worker(scratch: Path) -> Path:
    """Use the production sampler and skin evaluator, not an independent rig."""
    flags = ["-fobjc-arc", "-O2", "-mmacosx-version-min=13.0", "-Wno-deprecated-declarations",
             "-I", str(SKELETAL)]
    objects = []
    worker = scratch / "cook-offset-tracks"
    for source in (SKELETAL / "SkeletalCharacterMotion.m", STRIDE, SOLES):
        objects.append(str(scratch / f"{source.stem}.o"))
        subprocess.run(["xcrun", "clang", *flags, "-c", str(source), "-o", objects[-1]], check=True)
    subprocess.run(["xcrun", "clang++", "-std=c++17", *flags,
                    str(Path(__file__).with_name("CookCompactOffsetTracks.mm")), *objects,
                    "-framework", "Foundation", "-o", str(worker)], check=True)
    return worker


def check_derived(source: Path, target: Path, source_manifest: dict, source_pin: str) -> dict:
    """Prove this is animation-only, complete, and still tied to the source pins."""
    checked = verify(target)
    manifest = json.loads((target / "manifest.json").read_bytes())
    if (manifest.get("schema") != 3 or manifest.get("animationCodec") != CODEC
            or manifest.get("authoredSourceManifestSHA256") != source_pin
            or {k: v for k, v in manifest.items() if k not in (
                "schema", "animationCodec", "authoredSourceManifestSHA256", "rigs")} != {
                k: v for k, v in source_manifest.items() if k not in ("schema", "rigs")}
            or set(manifest["rigs"]) != set(source_manifest["rigs"])):
        raise ValueError("Cooked manifest changed the roster, source pins or animation codec")
    for key, old in source_manifest["rigs"].items():
        new = manifest["rigs"][key]
        if new.get("sourceRigSHA256") != old["sha256"]:
            raise ValueError(f"Derived rig does not identify its original source: {key}")
        if {k: v for k, v in new.items() if k not in ("sha256", "sourceRigSHA256")} != {
                k: v for k, v in old.items() if k != "sha256"}:
            raise ValueError(f"Derived rig changed non-animation identity: {key}")
    verify(source, source_pin)  # Fail if any source pin changed while cooking.
    return checked


def cook(source: Path, output: Path, expected: str | None = None,
         expected_output: str | None = None) -> dict:
    source = source.expanduser().resolve(strict=True)
    output = output.expanduser().absolute()
    if output.exists() or output.is_symlink():
        raise ValueError("Cooked pack must be a new directory; existing packs are never changed")
    output = output.resolve()
    if output.is_relative_to(source) or source.is_relative_to(output):
        raise ValueError("Cooked pack must be separate from the authored source")
    if any((p / ".git").exists() for p in (output, *output.parents)):
        raise ValueError("Use a new owner-local output directory outside every Git checkout")
    if sys.platform != "darwin":
        raise ValueError("The offline native cooker requires macOS and Xcode command line tools")
    source_checked = verify(source, expected)
    pin = source_checked["manifestSHA256"]
    manifest = json.loads((source / "manifest.json").read_bytes())
    if manifest.get("schema") != 2:
        raise ValueError("Only the full authored schema-2 reference can be cooked")
    output.parent.mkdir(parents=True, exist_ok=True)
    # Temporary directory is owner-only and on the target filesystem, so
    # incomplete/failed validation can never leave a selected half-pack.
    with tempfile.TemporaryDirectory(prefix=".compact-pack-", dir=output.parent) as tmp:
        scratch = Path(tmp)
        worker = build_worker(scratch)
        target = scratch / "derived"
        receipt = scratch / RECEIPT
        subprocess.run([str(worker), str(source / "manifest.json"), str(receipt), str(target)],
                       check=True)
        # Original build provenance is deliberately preserved. It records
        # the authored source manifest, while the new receipt pins the cook.
        for original in source.glob("*-receipt.json"):
            if original.name == RECEIPT or original.is_symlink() or not original.is_file():
                continue
            shutil.copyfile(original, target / original.name)
        shutil.copyfile(receipt, target / RECEIPT)
        checked = check_derived(source, target, manifest, pin)
        if expected_output is not None and checked["manifestSHA256"] != expected_output:
            raise ValueError("Cooked character manifest does not match the selected release")
        quality = json.loads(receipt.read_bytes())
        if (quality.get("authoredManifestSHA256") != pin
                or quality.get("derivedManifestSHA256") != checked["manifestSHA256"]
                or quality.get("allProfileBoundBudgetMm") != .5
                or quality.get("allSkinProfiles") is not True):
            raise ValueError("Cooked pack lacks an exact all-profile quality receipt")
        if output.exists() or output.is_symlink():
            raise ValueError("Cooked output appeared during the cook; refusing to replace it")
        target.chmod(0o700)
        target.rename(output)
    return checked


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path, help="complete authored schema-2 pack folder")
    parser.add_argument("output", type=Path, help="new, distinct versioned pack folder")
    parser.add_argument("--source-sha256", help="optional exact approved authored manifest pin")
    args = parser.parse_args()
    try:
        print(json.dumps(cook(args.source, args.output, args.source_sha256), sort_keys=True))
    except (OSError, ValueError, TypeError, KeyError, subprocess.CalledProcessError) as err:
        parser.exit(1, f"Compact pack cook failed: {err}\n")


if __name__ == "__main__":
    main()
