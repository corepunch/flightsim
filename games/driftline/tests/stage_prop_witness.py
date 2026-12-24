"""Stage the exact production BakeModels OBJ path, no owner-only crew data."""
from pathlib import Path
import sys,subprocess,shutil
out=Path(sys.argv[1]);baker=Path(sys.argv[2]);source=Path(sys.argv[3]) if len(sys.argv)>3 and not sys.argv[3].startswith('--') else Path('.')
game=source/'games/driftline';target=out/'games/driftline'
for name in ('models/props','textures'):
 (target/name).mkdir(parents=True,exist_ok=True)
for p in (game/'models/props').glob('*.obj'):
 # Exact product bundle path: current and current baseline Driftline props use the parts
 # importer; only explicitly pre-prop historical art uses Apple's path.
 mode=['--scenekit'] if '--legacy-scenekit' in sys.argv else []
 subprocess.run([str(baker),*mode,str(target/'models/props'),str(p)],check=True)
for p in (game/'textures').glob('*'):
 if p.is_file():shutil.copyfile(p,target/'textures'/p.name)
shutil.copytree(source/'resources/industrial-surfaces',out/'industrial-surfaces',dirs_exist_ok=True)
