"""Stage physical macOS NSBundle QA data and, on request, real native models."""
from pathlib import Path
from shutil import copyfile
import argparse,json,re,subprocess,sys
parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument('out',type=Path)
parser.add_argument('--baker',type=Path,help='the real production macOS BakeModels executable, not a mock')
parser.add_argument('--cache',type=Path,default=Path('build/DriftlineWitnessModelCache'))
a=parser.parse_args();out=a.out;n=0
for folder in ('driftline','kestrel-frontier'):
    game=Path('games')/folder
    for p in game.rglob('*'):
        if not p.is_file(): continue
        rel=p.relative_to(game)
        wanted=p.name=='game.json' or (rel.parts[0] in ('data','maps','strings') and p.suffix in ('.json','.bsp','.q3grid')) or (rel.parts[0]=='models' and p.suffix=='.meshpack')
        if folder=='kestrel-frontier' and rel.parts[0]=='models' and p.suffix.lower() in ('.jpg','.png'):wanted=True
        if folder=='driftline' and (p.name.endswith('.world.json') or rel.parts[:2]==('data','people')):wanted=False
        if wanted:
            q=out/p;q.parent.mkdir(parents=True,exist_ok=True);copyfile(p,q);n+=1
# The local game now consumes the inherited production sky renderer. Stage
# the actual Metal source in native witnesses, like the normal app packer.
shader=Path('plugins/sky/shaders/SpaceSky.metal')
q=out/shader;q.parent.mkdir(parents=True,exist_ok=True);copyfile(shader,q);n+=1
assert (out/'games/driftline/data/trade/commodities.json').is_file()
assert (out/'games/driftline/maps/drift.bsp').stat().st_size>10000
print('Staged',n,'real catalog, map and model files in app Resources/games without symlinks')
if a.baker:
    # The outpost witness traces the actual packed station donor mesh. A
    # source checkout contains OBJ, not a prebuilt meshpack; using the
    # fallback radius/placeholder here would falsely test the gate sockets.
    game=out/'games/driftline';sector=json.loads((game/'data/sector.json').read_text());stations=json.loads((game/'data/trade/stations.json').read_text())['stations']
    capitals=sorted({r['asset']for r in sector['landmarks']+sector['traffic']+stations}|{'AsteroidA','AsteroidB','AsteroidC','NavBuoy','JumpGate'})
    sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'art'))
    from station_static_models import runtime_models
    runtime=runtime_models(game/'maps',verify=True)
    def bake(src,folder,name,packed):
        if not isinstance(name,str)or not re.fullmatch(r'[A-Za-z0-9_-]+',name):raise ValueError(name)
        path=src/(name+'.obj');assert path.is_file(),path
        suffix='.meshpack'if packed else '.scn';directory=a.cache/folder;directory.mkdir(parents=True,exist_ok=True)
        product=directory/(name+suffix);inputs=[path,a.baker]
        if path.with_suffix('.mtl').is_file():inputs.append(path.with_suffix('.mtl'))
        if not product.is_file()or any(p.stat().st_mtime_ns>product.stat().st_mtime_ns for p in inputs):
            subprocess.run([str(a.baker),*(['--packed']if packed else []),str(directory),str(path)],check=True)
        assert product.is_file()and product.stat().st_size>256,product
        target=out/src/(name+suffix);target.parent.mkdir(parents=True,exist_ok=True);copyfile(product,target)
    for name in capitals:bake(Path('games/kestrel-frontier/models/capital'),'capital',name,True)
    # The real six flyable hulls use the same production parts importer as the
    # normal app. Native renderer tests must never certify the ShipView box.
    fits=json.loads((game/'data/fleet.json').read_text())['ships']
    for fit in fits:
        ship=json.loads((out/'games/kestrel-frontier/data/ships'/(fit['id']+'.json')).read_text())
        mesh=Path(ship['mesh']);assert not mesh.is_absolute() and '..' not in mesh.parts
        bake(Path('games/kestrel-frontier/models')/mesh.parent,str(Path('flyable')/mesh.parent),mesh.name,False)
    for name in runtime:bake(Path('games/driftline/models/props'),'props',name,False)
    target=game/'models/props'
    for stale in target.glob('*.scn'):
        if stale.stem not in runtime:stale.unlink()
    print('Staged actual native production meshpacks',len(capitals),'and independent requested runtime prop scenes',runtime)
