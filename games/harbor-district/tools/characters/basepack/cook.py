#!/usr/bin/env python3
"""Build a playable Harbor BaseMesh pack from authorized owner-local sources."""
import argparse
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

GAME = Path(__file__).resolve().parents[3]
ROOT = GAME.parents[1]
PEOPLE = GAME / 'data/people'
sys.path[:0] = [str(Path(__file__).resolve().parent), str(ROOT / 'tools/characters'),
                str(GAME / 'tools/characters')]

import basemesh
import fit_vehicle_cast
from cook_compact_character_pack import cook as compact_cook
from stage_local_character_pack import digest, stage
from verify_pack import verify

ROLES = dict(player='male-clay', ward='male-ocean', pike='male-blazer')


def encode_json(document):
    return json.dumps(document, indent=2, sort_keys=True, allow_nan=False).encode() + b'\n'


def motion_manifest(cast, families):
    by_key = {row['key']: row for row in cast}
    if any(by_key.get(key, {}).get('motion') != 'male' for key in ROLES.values()):
        raise ValueError('Missing a story role in the native BaseMesh roster')
    motions = dict(**ROLES, cast=cast, idle='idle', jump='jump', female={'idle': 'idle-female'})
    for family, source in families.items():
        suffix = '-female' if family == 'female' else ''
        target = motions['female'] if suffix else motions
        for key, movement in source['movement'].items():
            target[key] = dict(take=key + suffix, **movement)
    return motions


def stage_authored_pack(base, build, scratch):
    from bench import calibrate

    cast, families, meshes = basemesh.load(base, build)
    motions = motion_manifest(cast, families)
    bench_map, action_sets = calibrate(base, GAME, cast, families, meshes, ROLES['player'])
    if set(bench_map) != {row['key'] for row in cast} - {ROLES['player']}:
        raise ValueError('Bench calibration must cover the complete civilian roster')

    plan = dict(schema=1, privateLocalOnly=True, rigs={}, profiles={}, appearances={})
    for family, source in families.items():
        rig = dict(source['document'], actionSets=action_sets.get(family, {}))
        packet = scratch / f'native-{family}.plist'
        data = plistlib.dumps(rig, fmt=plistlib.FMT_BINARY, sort_keys=True)
        packet.write_bytes(data)
        plan['rigs'][family] = dict(path=packet.name, sha256=digest(data), family=family)
        for key, profile in source['models'].items():
            # The generic stage re-verifies the same native packet digest before reading it.
            plan['profiles'][key] = dict(**profile, rig=family, height=source['height'], family=family)
            row = dict(family=family, variants=[key])
            if key in bench_map:
                bench_key = bench_map[key]
                if set(rig['actionSets'].get(bench_key, {})) != {'bench'}:
                    raise ValueError(f'Missing exact bench calibration for {key}')
                row['actionSet'] = bench_key
            plan['appearances'][key] = row

    plan_path = scratch / 'plan.json'
    plan_path.write_bytes(encode_json(plan))
    folder = scratch / 'authored'
    manifest = stage(plan_path, folder)
    manifest['harbor'] = dict(version=1, motions=motions, bench=bench_map,
                              vehicleMotion=fit_vehicle_cast.catalog(GAME / 'data/vehicles', PEOPLE, cast,
                                                                    ROLES['player'], families, meshes))
    encoded = encode_json(manifest)
    pin = digest(encoded)
    (folder / 'manifest.json').write_bytes(encoded)
    receipt_path = folder / 'source-receipt.json'
    receipt = json.loads(receipt_path.read_bytes())
    receipt['manifestSHA256'] = pin
    receipt['modelExportReceipts'] = {key: row['sourceReceiptSHA256'] for key, row in plan['profiles'].items()}
    receipt['nativeActionReceipts'] = {family: row['action_hashes'] for family, row in families.items()}
    receipt_path.write_bytes(encode_json(receipt))
    verify(folder, pin)
    return folder, pin


def cook(base, build, output):
    base = base.expanduser().resolve(strict=True)
    output = output.expanduser().absolute()
    if output.exists() or output.is_symlink():
        raise ValueError('Use a new owner-local output directory')
    output = output.resolve()
    if output.is_relative_to(base) or any((p / '.git').exists() for p in (output, *output.parents)):
        raise ValueError('Place the output outside BaseMesh and every Git checkout')
    if not output.parent.is_dir():
        raise ValueError('The owner-local output parent must already exist')

    with tempfile.TemporaryDirectory(prefix='harbor-basepack-', dir=output.parent) as tmp:
        scratch = Path(tmp)
        if build is None:
            build = scratch / 'build'
            subprocess.run([sys.executable, '-B', '-m', 'src.harbor_district.build', '--output', build],
                           cwd=base, check=True)
        else:
            build = build.expanduser().resolve(strict=True)
        if output.is_relative_to(build):
            raise ValueError('Keep the output separate from the BaseMesh build inputs')
        folder, pin = stage_authored_pack(base, build, scratch)
        return compact_cook(folder, output, pin)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--basemesh', type=Path, default=Path.home() / 'Desktop/basemesh')
    parser.add_argument('--build', type=Path, help='reuse an existing native BaseMesh Harbor build')
    parser.add_argument('--output', type=Path, required=True, help='new owner-local compact pack directory')
    args = parser.parse_args()
    try:
        print(json.dumps(cook(args.basemesh, args.build, args.output), sort_keys=True))
    except (OSError, ValueError, KeyError, TypeError, AssertionError, subprocess.CalledProcessError) as error:
        parser.exit(1, f'Harbor BaseMesh pack cook failed: {error}\n')


if __name__ == '__main__':
    main()
