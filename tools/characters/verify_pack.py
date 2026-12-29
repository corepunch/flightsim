#!/usr/bin/env python3
"""Verify a self-contained, owner-local BaseMesh character pack without staging it."""
import argparse
import json
from pathlib import Path
import plistlib
import re

from stage_local_character_pack import compatible_model, digest, name, profile_family, rig_signature
from compact_offset_tracks import CODEC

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
    compact = m.get("schema") == 3
    if m.get("schema") not in (2, 3) or m.get("privateLocalOnly") is not True:
        raise ValueError("Expected an owner-local schema 2 or cooked schema 3 pack")
    if compact and (m.get("animationCodec") != CODEC or not isinstance(m.get("authoredSourceManifestSHA256"), str)
                    or not re.fullmatch(r"[a-f0-9]{64}", m["authoredSourceManifestSHA256"])):
        raise ValueError("Missing compact source manifest provenance")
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
        doc = packet(key, row, 64 * 1024**2)
        if compact and (doc.get("animationCodec") != CODEC or not isinstance(row.get("sourceRigSHA256"), str)
                        or not re.fullmatch(r"[a-f0-9]{64}", row["sourceRigSHA256"])
                        or row["sourceRigSHA256"] != doc.get("sourceRigSHA256")):
            raise ValueError("Missing or inconsistent compact source rig provenance")
        signatures[key] = rig_signature(doc, compact=compact)
    families = {}
    for key, row in profiles.items():
        doc = packet(key, row, 32 * 1024**2)
        compatible_model(doc, signatures[row["rig"]])
        families[key] = profile_family(rigs[row["rig"]], row)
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
            if families.get(variant) != name(appearance["family"]):
                raise ValueError(f"Wrong rig family for {key}/{variant}")

    # Owner-local build/QA receipts may sit beside the payload. Unknown
    # packets, loose textures, raw masters and links are not portable members.
    for path in folder.iterdir():
        if path.name not in seen and not (re.fullmatch(r"[a-z0-9][a-z0-9_.-]*-receipt\.json", path.name)
                                          and path.is_file() and not path.is_symlink()):
            raise ValueError(f"Unmanifested pack member: {path.name}")
    return {"manifestSHA256": digest(raw), "profiles": len(profiles), "rigs": len(rigs),
            "appearances": len(appearances), "uniqueEmbeddedTextures": len(textures)}


def game_pin_path(game_id):
    game = ROOT / "games" / name(game_id)
    config = json.loads((game / "game.json").read_bytes())
    return game / config.get("characterPack", "art/characters/basemesh-pack.json")


def game_uses_checkout_library(game_id):
    game = ROOT / "games" / name(game_id)
    config = json.loads((game / "game.json").read_bytes())
    return "characterPack" in config


def game_pin(game_id):
    receipt = game_pin_path(game_id)
    pin = json.loads(receipt.read_bytes())
    if pin.get("privateLocalOnly") is not True or not re.fullmatch(r"[a-f0-9]{64}", pin["manifestSHA256"]):
        raise ValueError("Invalid private character pack pin")
    return pin


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--folder", type=Path, help="check any staged or restored pack folder")
    source.add_argument("--game", help="check the exact BaseMesh pack pinned by this game")
    parser.add_argument("--root", type=Path,
                        help="owner-local pack library for --game; may be a restored copy")
    args = parser.parse_args()
    try:
        folder, expected = args.folder, None
        if args.game:
            pin = game_pin(args.game)
            expected = pin["manifestSHA256"]
            checkout_library = game_uses_checkout_library(args.game)
            default_root = (ROOT / "LocalCharacterPacks" if checkout_library else
                            Path.home() / "Library/Application Support/Corepunch/LocalCharacterPacks")
            folder = (args.root or default_root) / name(pin["directory"])
        print(json.dumps(verify(folder, expected), sort_keys=True))
    except (OSError, ValueError, TypeError, KeyError, AttributeError, plistlib.InvalidFileException) as e:
        parser.exit(1, f"Character pack check failed: {e}\n")


if __name__ == "__main__":
    main()
