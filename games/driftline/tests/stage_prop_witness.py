"""Stage the exact production BakeModels OBJ path, no owner-only crew data."""
from pathlib import Path
import sys,subprocess,shutil
out=Path(sys.argv[1]);baker=Path(sys.argv[2]);source=Path(sys.argv[3]) if len(sys.argv)>3 and not sys.argv[3].startswith('--') else Path('.')
game=source/'games/driftline';target=out/'games/driftline'
for name in ('models/props','textures'):
 (target/name).mkdir(parents=True,exist_ok=True)
runtime=None
if '--runtime-only' in sys.argv:
 sys.path.insert(0,str(game.resolve()/'art'))
 from station_static_models import runtime_models
 runtime=set(runtime_models(target/'maps',verify=True))
for p in (game/'models/props').glob('*.obj'):
 if runtime is not None and p.stem not in runtime:continue
 # Exact product bundle path: current and current baseline Driftline props use the parts
 # importer; only explicitly pre-prop historical art uses Apple's path.
 mode=['--scenekit'] if '--legacy-scenekit' in sys.argv else []
 subprocess.run([str(baker),*mode,str(target/'models/props'),str(p)],check=True)
if runtime is not None:
 actual={p.stem for p in (target/'models/props').glob('*.scn')}
 if actual!=runtime:raise ValueError(f'Native witness has wrong independent model set: {actual} vs {runtime}')
 print('Exact runtime prop selection:',sorted(actual))
for p in (game/'textures').glob('*'):
 if p.is_file():shutil.copyfile(p,target/'textures'/p.name)
sys.path.insert(0,str(Path(__file__).resolve().parents[3]/'tools/art'))
from industrial_profile import stage_materials
stage_materials(out/'industrial-surfaces')
