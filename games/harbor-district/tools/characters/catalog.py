"""Harbor character package contract, shared by builds and content verification."""
import argparse
import json
import subprocess
from pathlib import Path

FAMILIES = ('male', 'female')
EXTRAS = {'motions.json', 'car-entry.json', 'car-entry-right.json', 'vehicle-motion.json'}
ENTRY_PROFILES = ('', '-low', '-raised', '-raised-short', '-short', '-van')
SEAT_PROFILES = ('', '-low', '-short', '-van')
COMMON_CLOCKS = {
    'punch': 12,
    **{'car-entry'+profile: 35 for profile in ENTRY_PROFILES},
    **{'car-entry-right'+profile: 47 for profile in ENTRY_PROFILES},
    **{'seat-'+seat+profile: 1 for seat in ('driver', 'passenger') for profile in SEAT_PROFILES},
}
CLOCKS = {'male': dict(COMMON_CLOCKS, idle=133, walk=37, run=22, jump=70),
          'female': dict(COMMON_CLOCKS, idle=300, walk=35, run=18)}


def filename(family, key):
    return key if family == 'male' else key+'-female'


def assets(meta):
    models = {row['key'] for row in meta['cast']}
    takes = {filename(family, key) for family, clips in CLOCKS.items() for key in clips}
    return {key+'.usdz' for key in models | takes}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument('--ensure', type=Path)
    mode.add_argument('--build', type=Path)
    args = parser.parse_args()
    base = args.build or args.ensure
    folder = Path(__file__).resolve().parents[2]/'data/people'
    expected = assets(json.loads((folder/'motions.json').read_text()))
    actual = {p.name for p in folder.glob('*.usdz')}
    if actual - expected:
        raise SystemExit(f'Unexpected character files: {sorted(actual - expected)}')
    if args.build or expected != actual:
        subprocess.run(['uv', 'run', '--no-project', '--python', '3.14',
                        '--with-requirements', base/'requirements.txt', 'python', '-B',
                        Path(__file__).with_name('cook-wardrobe.py'), '--basemesh', base], check=True)
