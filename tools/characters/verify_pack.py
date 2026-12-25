#!/usr/bin/env python3
"""Verify a self-contained, owner-local BaseMesh character pack without staging it."""
import argparse
import json
from pathlib import Path
import plistlib
import re

from stage_local_character_pack import compatible_model, digest, name, rig_signature

ROOT = Path(__file__).resolve().parents[2]


def verify(folder, expected=None):
    """Check the manifest and every dependency, not just files for visible actors."""
    folder = Path(folder)
    seen = set()

    def read(filename, limit, checksum=None):
        if filename in seen or name(filename) != filename:
            raise ValueError(f"Duplicate/invalid pack filename: {filename}")
        path = folder / filename
        if path.is_symlink() or not path.is_file() or path.stat().st_size > limit:
            raise ValueError(f"Missing, redirected or oversized pack file: {filename}")
        raw = path.read_bytes()
        if len(raw) > limit or (checksum is not None and digest(raw) != checksum):
            raise ValueError(f"Pack checksum/size mismatch: {filename}")
        seen.add(filename)
        return raw

    raw = read("manifest.json", 256 * 1024, expected)
    m = json.loads(raw)
    if m.get("schema") != 2 or m.get("privateLocalOnly") is not True:
        raise ValueError("Expected an owner-local schema 2 pack")
    rigs, profiles, appearances = (m[k] for k in ("rigs", "profiles", "appearances"))
    if not (1 <= len(rigs) <= 16 and 1 <= len(profiles) <= 256 and appearances):
        raise ValueError("Incomplete or oversized roster")

    def packet(key, row, limit):
        name(key)
        sha = row["sha256"]
        if not re.fullmatch(r"[a-f0-9]{64}", sha) or not row["file"].endswith(".plist"):
            raise ValueError("Invalid packet descriptor")
        doc = plistlib.loads(read(row["file"], limit, sha))
        if doc.get("privateLocalOnly") is not True:
            raise ValueError("Missing owner-local flag")
        return doc

    signatures = {}
    textures = set()
    for key, row in rigs.items():
        signatures[key] = rig_signature(packet(key, row, 64 * 1024**2))
    for key, row in profiles.items():
        doc = packet(key, row, 32 * 1024**2)
        compatible_model(doc, signatures[row["rig"]])
        # The runtime consumes imageBytes or a solid colour; no texture path
        # on the author's machine is required when the folder is copied.
        for material in doc["elements"]:
            if "imageBytes" in material:
                textures.add(digest(material["imageBytes"]))
    for key, appearance in appearances.items():
        name(key)
        variants = appearance["variants"]
        if not isinstance(variants, list) or not 1 <= len(variants) <= 16:
            raise ValueError(f"Missing appearance variants: {key}")
        for variant in variants:
            if rigs[profiles[variant]["rig"]]["family"] != appearance["family"]:
                raise ValueError(f"Wrong rig family for {key}/{variant}")

    # Owner-local build/QA receipts may sit beside the payload. Unknown
    # packets, loose textures, raw masters and links are not portable members.
    for path in folder.iterdir():
        if path.name not in seen and not (re.fullmatch(r"[a-z0-9][a-z0-9_.-]*-receipt\.json", path.name)
                                          and path.is_file() and not path.is_symlink()):
            raise ValueError(f"Unmanifested pack member: {path.name}")
    return {"manifestSHA256": digest(raw), "profiles": len(profiles), "rigs": len(rigs),
            "appearances": len(appearances), "uniqueEmbeddedTextures": len(textures)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--folder", type=Path, help="check any staged or restored pack folder")
    source.add_argument("--game", help="check the exact BaseMesh pack pinned by this game")
    parser.add_argument("--root", type=Path,
                        default=Path.home() / "Library/Application Support/Corepunch/LocalCharacterPacks",
                        help="owner-local pack library for --game; may be a restored copy")
    args = parser.parse_args()
    try:
        folder, expected = args.folder, None
        if args.game:
            receipt = ROOT / "games" / name(args.game) / "art/characters/basemesh-pack.json"
            pin = json.loads(receipt.read_bytes())
            expected = pin["manifestSHA256"]
            if pin.get("privateLocalOnly") is not True or not re.fullmatch(r"[a-f0-9]{64}", expected):
                raise ValueError("Invalid private character pack pin")
            folder = args.root / name(pin["directory"])
        print(json.dumps(verify(folder, expected), sort_keys=True))
    except (OSError, ValueError, TypeError, KeyError, AttributeError, plistlib.InvalidFileException) as e:
        parser.exit(1, f"Character pack check failed: {e}\n")


if __name__ == "__main__":
    main()
