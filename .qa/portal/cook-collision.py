# Recreate committed geometry in the native runner, never publish binary results.
import json,sys,tempfile,subprocess
from pathlib import Path
repo=Path.cwd()
g=repo/'games/driftline'
sys.path[:0]=[str(g/'art'),str(repo/'tools/bsp')]
import build_interiors as b
from compile_q3_world import write_map,stage_game
q=Path(sys.argv[1]).resolve();out=g/'maps'
areas=[b.build_drift(),b.outpost('sluice','andromeda-floor/loading-lane','industrial/ceramic'),b.outpost('cinder','industrial/grate','industrial/ochre'),b.outpost('helix','andromeda-floor/pressure','industrial/ceramic'),b.outpost('freeport','andromeda-floor/loading-lane','industrial/oxide'),b.build_ship()]
with tempfile.TemporaryDirectory() as T:
 t=Path(T);images=t/'cc0';b.stage_compile_textures(images)
 for w in areas:
  with tempfile.TemporaryDirectory() as W:
   ww=Path(W);game=ww/'baseq3';(game/'maps').mkdir(parents=True)
   source=game/'maps/world.map';spec=w.world_json();write_map(spec,source);stage_game(spec,images,game)
   for mode in ('bsp','vis'):subprocess.run([str(q),'-game','quake3','-fs_basepath',str(ww),'-'+mode,str(source)],check=True,stdout=subprocess.DEVNULL)
   (out/(w.name+'.bsp')).write_bytes(source.with_suffix('.bsp').read_bytes());(out/(w.name+'.json')).write_text(json.dumps(w.gameplay()))
