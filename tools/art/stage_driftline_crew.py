#!/usr/bin/env python3
"""Validate/stage the exact owner-authorized Driftline runtime wardrobe.

No network, source rig, source texture/animation master, or generated fallback.
The ordinary source build and public tests do not require the private pack.
Packaging the actual game does: this is independent of the surface profile.
"""
from pathlib import Path
import argparse, hashlib, json, os, re, tempfile

ROOT = Path(__file__).resolve().parents[2]
VERSION = 'flightdeck-v3'
PINNED = ROOT / 'games/driftline/art/crew/runtime-pack-v3.json'
LEGACY_VERSION = 'flightdeck-v1'
LEGACY_PINNED = ROOT / 'games/driftline/art/crew/runtime-pack-v1.json'
MODELS = {'player', 'street', 'woman', 'hoodie', 'local'}
CLIPS = {'idle', 'walk', 'run', 'idle-female', 'walk-female', 'run-female'}
FILES = {f'people/{name}.usdz' for name in MODELS | CLIPS} | {'people/motions.json'}


def pinned(version=VERSION):
    if version not in {VERSION, LEGACY_VERSION}:
        raise ValueError('invalid pinned Driftline wardrobe version')
    raw = (PINNED if version == VERSION else LEGACY_PINNED).read_bytes()
    manifest = json.loads(raw)
    if manifest.get('schema') != 1 or manifest.get('version') != version or manifest.get('jointCount') != 22 or set(manifest.get('files', {})) != FILES:
        raise ValueError('invalid pinned Driftline wardrobe manifest')
    rows = manifest['files']
    for key, row in rows.items():
        if type(row.get('bytes')) is not int or row['bytes'] <= 0 or row['bytes'] > 4_000_000 or not re.fullmatch('[a-f0-9]{64}', row.get('sha256', '')):
            raise ValueError(f'invalid pinned runtime file descriptor: {key}')
    return raw, manifest


def cache_root():
    version = os.getenv('FLIGHT_CREW_PACK')
    if version not in {VERSION, LEGACY_VERSION}:
        raise ValueError(f'Driftline requires explicit FLIGHT_CREW_PACK={VERSION} (or the explicit legacy rollback) for playable app packaging; compile-only/static tests need no pack')
    value = os.getenv('FLIGHT_PRIVATE_ASSET_CACHE')
    if not value:
        raise ValueError('Set FLIGHT_PRIVATE_ASSET_CACHE to the external owner-authorized asset cache')
    root = Path(value).expanduser().resolve()
    if root == ROOT or ROOT in root.parents:
        raise ValueError('Private cache must be outside the source checkout')
    pack = root / 'driftline-crew' / version
    # Reject redirected subdirectories; the configured cache itself may be a
    # mounted owner volume but its resolved contents must stay inside it.
    if pack.resolve() != pack or not pack.is_dir():
        raise ValueError(f'No valid {version} directory in the configured owner cache')
    return pack


def read_file(path, row):
    if path.is_symlink() or not path.is_file() or path.stat().st_size != row['bytes']:
        raise ValueError(f'Missing/wrong-size/nonregular runtime file: {path.name}')
    raw = path.read_bytes()
    if len(raw) != row['bytes'] or hashlib.sha256(raw).hexdigest() != row['sha256']:
        raise ValueError(f'Driftline wardrobe hash mismatch: {path.name}')
    return raw


def verified_pack():
    pack = cache_root()
    raw, manifest = pinned(pack.name)
    receipt = pack / 'manifest.json'
    people = pack / 'people'
    if set(x.name for x in pack.iterdir()) != {'manifest.json','people'} or receipt.is_symlink() or not receipt.is_file() or receipt.stat().st_size != len(raw) or receipt.read_bytes() != raw or people.is_symlink() or not people.is_dir():
        raise ValueError('Private pack must contain exactly the unmodified manifest and people directory')
    if {p.name for p in people.iterdir()} != {Path(f).name for f in FILES}:
        raise ValueError('Private pack contains extra or missing runtime files; never include masters/raw takes')
    files = {path:read_file(pack / path, spec) for path,spec in manifest['files'].items()}
    motion = json.loads(files['people/motions.json'])
    if motion.get('jointCount') != 22 or motion.get('version') != 2 or set(motion.get('appearances', {})) != MODELS:
        raise ValueError('Expected independent 22-joint actor and motion manifest')
    if set(motion.get('families', {})) != {'male','female'} or motion['appearances']['woman']['family'] != 'female':
        raise ValueError('Expected separate correct male/female animation families')
    if any(set(g) != {'idle','walk','run'} for g in motion['families'].values()) or {slot['take'] for family in motion['families'].values() for slot in family.values()} != CLIPS:
        raise ValueError('Expected exactly six locomotion clips')
    return pack, files, manifest


def stage(dest):
    # Validation is entirely before changes to a bundle. Use the actual checked
    # bytes; a source edit between verification and copying cannot escape it.
    pack, payload, manifest = verified_pack()
    dest = Path(dest).resolve()
    if dest.name != 'driftline' or dest.parent.name != 'games' or dest == ROOT/'games/driftline' or dest == pack.parents[1] or pack.parents[1] in dest.parents:
        raise ValueError('Expected a staged bundle games/driftline directory, not the checkout or cache')
    marker = dest/'game.json'
    if not marker.is_file() or json.loads(marker.read_text()).get('title') != 'Driftline':
        raise ValueError('Destination is not a staged Driftline game')
    data = dest/'data'; out = data/'people'
    if data.is_symlink() or out.is_symlink() or (out.exists() and not out.is_dir()):
        raise ValueError('Destination crew/data path cannot be a symlink/non-directory')
    data.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='.crew-stage-',dir=data) as td:
        tmp = Path(td); new = tmp/'new'; old=tmp/'old'; new.mkdir()
        for path, content in payload.items(): (new/Path(path).name).write_bytes(content)
        for path, spec in manifest['files'].items(): read_file(new/Path(path).name,spec)
        if out.exists(): out.rename(old)
        try: new.rename(out)
        except BaseException:
            if old.exists():old.rename(out)
            raise
        # old contains stale files of this generated bundle only. It never
        # touches owner cache, source checkout or Andromeda profile.
    if {p.name for p in out.iterdir()} != {Path(f).name for f in FILES}:
        raise ValueError('staged crew file set mismatch')
    for path,spec in manifest['files'].items():read_file(out/Path(path).name,spec)
    print(f"Driftline {manifest['version']}: exact {len(payload)} runtime files, {sum(map(len,payload.values()))} bytes, no private masters")
    return out


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    choice=parser.add_mutually_exclusive_group(required=True)
    choice.add_argument('--check',action='store_true',help='validate the owner pack before any bundle changes')
    choice.add_argument('--dest',type=Path,help='staged bundle games/driftline directory')
    args=parser.parse_args()
    try:
        if args.check:
            _,files,manifest=verified_pack()
            print(f"Driftline {manifest['version']}: verified {len(files)} owner-authorized runtime files")
        else:stage(args.dest)
    except (OSError,ValueError,TypeError,KeyError) as error:
        parser.error(str(error))
