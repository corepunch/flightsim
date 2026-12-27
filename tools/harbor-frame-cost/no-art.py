"""Audit in an isolated CI checkout, with every moved file restored on exit."""
import collections
import os
from pathlib import Path
import subprocess
import tempfile

extensions = {'.png', '.jpg', '.jpeg', '.usdz', '.usd', '.usda', '.usdc', '.hprop',
              '.ktx', '.ktx2', '.dds', '.bc1', '.bmp', '.webp', '.glb', '.gltf', '.dae', '.obj'}
temp = Path(os.environ['RUNNER_TEMP'])
roots = [Path('games/harbor-district/data'), Path('plugins'), Path('resources')]
files = [p for root in roots for p in root.rglob('*') if p.suffix.lower() in extensions and p.is_file()]
counts = collections.Counter(p.suffix.lower() for p in files)
assert all(counts[s] for s in ('.png', '.jpg', '.usdz', '.hprop'))
assert Path('games/harbor-district/data/maps/smena/landcover.png') in files
moved = []
stash = Path(tempfile.mkdtemp(dir=temp, prefix='harbor-art-'))
try:
    for source in files:
        dest = stash / source
        dest.parent.mkdir(parents=True, exist_ok=True)
        source.rename(dest)
        moved.append((source, dest))
    print('ISOLATED', len(moved), dict(counts), flush=True)
    env = dict(os.environ, HARBOR_FIXED_HOUR='12', HARBOR_EMPTY_MODELS='1', HARBOR_COMPARE_TICKS='1')
    subprocess.run(['build/HarborChecks/Optimized/Reviews/GrandMeridianReview/review',
                    'games/harbor-district/data/maps/smena', temp/'measure'/'no-art'], env=env, check=True)
    print('PASS no visual asset files available during 240 ticks', flush=True)
finally:
    for source, dest in reversed(moved):
        dest.rename(source)
