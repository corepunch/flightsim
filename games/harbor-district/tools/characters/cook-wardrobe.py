"""Cook Harbor's full native roster and family motions from one local BaseMesh build."""
import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

import basemesh
import fit_vehicle_cast
import usd_format as usd
from wardrobe_rig import Rig
from catalog import assets

GAME = Path(__file__).resolve().parents[2]
ROLES = dict(player='male-clay', ward='male-ocean', pike='male-blazer')


def export(out, cast, families):
    manifest = dict(**ROLES, cast=cast, idle='idle', jump='jump', female={'idle':'idle-female'})
    if not set(ROLES.values()) <= {r['key'] for r in cast}:
        raise ValueError('Missing a story role in this BaseMesh build')
    for family, source in families.items():
        rig = Rig(source)
        suffix = '-female' if family == 'female' else ''
        target = manifest['female'] if suffix else manifest
        for key, model in source['models'].items():
            usd.cook(rig.body(model), key+'.usdz', out, model['atlas'])
        for name, world in source['clips'].items():
            take = name + suffix
            usd.cook(rig.animation(world), take+'.usdz', out)
            if name in source['movement']:
                target[name] = dict(take=take, **source['movement'][name])
        print(f"{family}: {len(source['models'])} outfits, {len(rig.ids)} joints, {len(source['clips'])} takes", flush=True)
    (out/'motions.json').write_text(json.dumps(manifest, indent=2)+'\n')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--basemesh', type=Path, default=Path.home()/'Desktop/basemesh')
    parser.add_argument('--build', type=Path, help='Reuse an isolated BaseMesh build.')
    parser.add_argument('output', type=Path, nargs='?', default=GAME/'data/people')
    args = parser.parse_args()
    base = args.basemesh.resolve()
    with tempfile.TemporaryDirectory() as work:
        build = args.build or Path(work)/'build'
        if not args.build:
            subprocess.run([sys.executable, '-B', '-m', 'src.harbor_district.build',
                            '--output', build], cwd=base, check=True)
        cast, families, meshes = basemesh.load(base, build)
        stage = Path(work)/'people'
        stage.mkdir()
        for name in ('car-entry.json', 'car-entry-right.json'):
            shutil.copyfile(GAME/'data/people'/name, stage/name)
        export(stage, cast, families)
        fit_vehicle_cast.write_catalog(GAME/'data/vehicles', stage, cast, ROLES['player'], families, meshes)
        subprocess.run([sys.executable, '-B', GAME/'tests/check-wardrobe.py', stage,
                        '--basemesh', base, '--build', build], check=True)
        args.output.mkdir(exist_ok=True, parents=True)
        previous = args.output/'motions.json'
        owned = assets(json.loads(previous.read_text())) if previous.exists() else set()
        current = {file.name for file in stage.glob('*.usdz')}
        for file in stage.iterdir():
            if file.name != 'motions.json':
                shutil.copyfile(file, args.output/file.name)
        for name in owned - current:
            if Path(name).name == name:
                (args.output/name).unlink(missing_ok=True)
        shutil.copyfile(stage/'motions.json', previous)


if __name__ == '__main__':
    main()
