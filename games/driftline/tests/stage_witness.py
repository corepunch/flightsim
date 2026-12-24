"""Stage a minimal, physical macOS application resource tree for NSBundle QA."""
from pathlib import Path
from shutil import copyfile
import sys
out=Path(sys.argv[1]); n=0
for folder in ('driftline','kestrel-frontier'):
    game=Path('games')/folder
    for p in game.rglob('*'):
        if not p.is_file(): continue
        rel=p.relative_to(game)
        wanted=p.name=='game.json' or (rel.parts[0] in ('data','maps') and p.suffix in ('.json','.bsp')) or (rel.parts[0]=='models' and p.suffix=='.meshpack')
        if folder=='driftline' and p.name.endswith('.world.json'):wanted=False
        if wanted:
            q=out/p;q.parent.mkdir(parents=True,exist_ok=True);copyfile(p,q);n+=1
assert (out/'games/driftline/data/trade/commodities.json').is_file()
assert (out/'games/driftline/maps/drift.bsp').stat().st_size>10000
print('Staged',n,'real catalog, map and model files in app Resources/games without symlinks')
