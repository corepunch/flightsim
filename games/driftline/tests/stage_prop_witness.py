"""Stage the exact production BakeModels OBJ path, no owner-only crew data."""
from pathlib import Path
import sys,subprocess,shutil
out=Path(sys.argv[1]);baker=Path(sys.argv[2]);source=Path(sys.argv[3]) if len(sys.argv)>3 and not sys.argv[3].startswith('--') else Path('.')
game=source/'games/driftline';target=out/'games/driftline'
for name in ('models/props','textures'):
 (target/name).mkdir(parents=True,exist_ok=True)
runtime=None
support_only='--support-only' in sys.argv
if support_only and '--runtime-only' in sys.argv:raise ValueError('support-only reuses staged production model geometry')
if '--runtime-only' in sys.argv:
 sys.path.insert(0,str(game.resolve()/'art'))
 from station_static_models import runtime_models
 runtime=set(runtime_models(target/'maps',verify=True))
for p in (() if support_only else (game/'models/props').glob('*.obj')):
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
shutil.copytree(source/'resources/industrial-surfaces',out/'industrial-surfaces',dirs_exist_ok=True)
# The native oracle independently checks (U, 1-V) with an asymmetric UV
# triangle and absence of vertex colors. Stage it through the real OBJ importer,
# not a fabricated SceneKit scene. This is a test-bundle fixture only.
fixture=game/'tests/fixtures/legacy-no-color.obj'
oracle=out/'legacy-no-color.scn'
if not oracle.is_file() or oracle.stat().st_size<256 or any(inp.stat().st_mtime_ns>oracle.stat().st_mtime_ns for inp in (fixture,baker)):
 subprocess.run([str(baker),str(out),str(fixture)],check=True)
if not oracle.is_file() or oracle.stat().st_size<256:raise RuntimeError('missing native uncolored OBJ oracle')
