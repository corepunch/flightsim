#!/usr/bin/env python3
"""Restore the current private BaseMesh release to the checkout's ignored library."""
import argparse
import io
import json
from pathlib import Path
import plistlib
import re
import tempfile
import zipfile

from verify_pack import (ROOT, digest, game_pin, game_pin_path,
                         game_uses_checkout_library, name, verify)

MAX_ARCHIVE = 128 * 1024**2


def assemble(data, game, folder):
    # Read only named members. No archive path is passed to the filesystem.
    with zipfile.ZipFile(io.BytesIO(data)) as archive:
        if sum(e.file_size for e in archive.infolist()) > 4 * MAX_ARCHIVE:
            raise ValueError("Oversized character release")
        raw = archive.read(f"{game}/manifest.json")
        manifest_hash = digest(raw)
        manifest = json.loads(raw)
        (folder / "manifest.json").write_bytes(raw)
        for row in manifest["profiles"].values():
            filename = name(row["file"])
            (folder / filename).write_bytes(archive.read("characters/" + filename))
        for row in manifest["rigs"].values():
            filename = name(row["file"])
            rig = plistlib.loads(archive.read("characters/" + filename))
            actions = plistlib.loads(archive.read(f"{game}/{filename}"))
            if rig["clips"].keys() & actions["clips"].keys():
                raise ValueError("Game actions cannot replace shared clips")
            rig["clips"].update(actions["clips"])
            rig["actionSets"] = actions["actionSets"]
            (folder / filename).write_bytes(plistlib.dumps(rig, fmt=plistlib.FMT_BINARY))
        return manifest_hash


def restore(game, pin, library, archive=None, pin_file=None):
    target = library / name(pin["directory"])
    expected = pin["manifestSHA256"]
    if library.is_symlink() or target.is_symlink():
        raise ValueError("Refusing redirected character library")
    previous = None
    if target.exists():
        try:
            previous = verify(target)
        except (OSError, ValueError, TypeError, KeyError, AttributeError, plistlib.InvalidFileException):
            raise ValueError("Existing character pack is invalid; preserve it and inspect before replacing")
        if previous["manifestSHA256"] != expected:
            raise ValueError("Existing character pack is valid but unpinned; refusing to replace local work")
    if archive is None and previous:
        return previous
    if previous and any(target.glob("*-receipt.json")):
        raise ValueError("Keep local receipts outside the managed character pack")
    if archive is None:
        raise ValueError("No valid local character pack is installed and the BaseMesh release ZIP was not found")
    with archive.open("rb") as stream:
        data = stream.read(MAX_ARCHIVE + 1)
    if len(data) > MAX_ARCHIVE:
        raise ValueError("Character ZIP exceeds the size limit")
    library.mkdir(mode=0o700, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=library) as work:
        staged = Path(work) / "pack"
        staged.mkdir(mode=0o700)
        # An explicitly supplied local release can carry a new manifest. Verify
        # the complete assembled pack first, then update only this game's pin.
        manifest_hash = assemble(data, name(game), staged)
        result = verify(staged, manifest_hash)
        if result["manifestSHA256"] != expected and pin_file is None:
            raise ValueError("A changed local manifest needs the game's cast file to update its pin")
        if previous and same_pack(target, staged):
            return result
        old_pin = None
        if pin_file is not None and result["manifestSHA256"] != expected:
            old_pin = pin_file.read_bytes()
            updated = update_manifest_pin(old_pin, expected, result["manifestSHA256"])
            with tempfile.NamedTemporaryFile(prefix=f".{pin_file.name}.local-release-",
                                             dir=pin_file.parent, delete=False) as stream:
                pin_tmp = Path(stream.name)
                stream.write(updated)
        else:
            pin_tmp = None
        old = Path(work) / "previous"
        try:
            if pin_tmp is not None and pin_file.read_bytes() != old_pin:
                raise ValueError("Character manifest pin changed during local release")
            if previous:
                target.rename(old)
            staged.rename(target)
            if pin_tmp is not None:
                if pin_file.read_bytes() != old_pin:
                    raise ValueError("Character manifest pin changed during local release")
                pin_tmp.replace(pin_file)
        except (OSError, ValueError):
            if target.exists() and old.exists():
                target.rename(Path(work) / "failed")
            if old.exists():
                old.rename(target)
            raise
        finally:
            if pin_tmp is not None and pin_tmp.exists():
                pin_tmp.unlink()
    return result


def same_pack(first, second):
    left = sorted(path.name for path in first.iterdir())
    right = sorted(path.name for path in second.iterdir())
    return left == right and all((first / name).read_bytes() == (second / name).read_bytes()
                                 for name in left)


def update_manifest_pin(raw, current, replacement):
    document = json.loads(raw)
    if document.get("manifestSHA256") != current:
        raise ValueError("Character manifest pin changed during local release")
    text = raw.decode("utf-8")
    pattern = r'("manifestSHA256"\s*:\s*")[a-f0-9]{64}(")'
    updated, count = re.subn(pattern, rf"\g<1>{replacement}\g<2>", text, count=1)
    if count != 1:
        raise ValueError("Could not locate character manifest pin")
    return updated.encode("utf-8")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--game", required=True)
    parser.add_argument("--archive", type=Path, help="local ZIP generated by BaseMesh")
    parser.add_argument("--basemesh-root", type=Path,
                        default=Path.home() / "Desktop/basemesh",
                        help="BaseMesh checkout (default: ~/Desktop/basemesh)")
    args = parser.parse_args()
    try:
        pin = game_pin(args.game)
        library = (ROOT / "LocalCharacterPacks" if game_uses_checkout_library(args.game) else
                   Path.home() / "Library/Application Support/Corepunch/LocalCharacterPacks")
        if args.archive is None:
            default_archive = args.basemesh_root.expanduser() / "releases/characters.zip"
            archive = default_archive if default_archive.is_file() else None
        else:
            archive = args.archive.expanduser()
        result = restore(args.game, pin, library, archive,
                         game_pin_path(args.game))
        print(library / pin["directory"], json.dumps(result, sort_keys=True))
    except (OSError, ValueError, TypeError, KeyError,
            zipfile.BadZipFile, plistlib.InvalidFileException) as error:
        parser.exit(1, f"Character pack restore failed: {error}\n")
