"""The same signed app is launched with a real packaged game manifest, not an engine flag.
Only the QA process effects select failures; the candidate's normal renderer is unmodified."""
from pathlib import Path
import os,json,shutil,subprocess
APP=Path('build/HarborDistrict.app')
EXE=str(APP/'Contents/MacOS/KestrelFrontier')
R=APP/'Contents/Resources'
MAN=R/'games/harbor-district/game.json'
LIB=R/'shaders/FinalHUD.metallib'
BACKUP=Path(os.environ['RUNNER_TEMP'])/'FinalHUD.archive.metallib'
assert MAN.is_file() and (LIB.is_file() or BACKUP.is_file())
if not BACKUP.is_file():shutil.copyfile(LIB,BACKUP)
def profile(name):
 data=json.loads(MAN.read_bytes());data.pop('presentation',None)
 if name!='stock':data['presentation']={'desktopHUD':'finalDrawable'}
 MAN.write_text(json.dumps(data,separators=(',',':'))+'\n')
 if name=='missing':
  if LIB.exists():LIB.unlink()
 else:shutil.copyfile(BACKUP,LIB)
 subprocess.run(['codesign','--force','--sign','-',str(APP)],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
 subprocess.run(['codesign','--verify','--deep','--strict',str(APP)],check=True)
 env={k:v for k,v in os.environ.items() if not k.startswith(('HARBOR_','HUD_QA_'))}
 for mode,key in [('unsupported','HUD_QA_UNSUPPORTED'),('preflight','HUD_QA_FRAMEBUFFER_ONLY'),('encoder','HUD_QA_ENCODER')]:
  if name==mode:env[key]='1'
 assert name in ('stock','direct','missing','unsupported','preflight','encoder')
 return env
def verify(name,root):
 log=(root/'console.txt').read_text();backend='stock' if name in ('stock','missing','unsupported') else 'direct'
 assert log.count('RELEASE_BACKEND '+backend+'\n')==1,(name,'backend',log[-1800:])
 if name=='unsupported':assert log.count('QA_UNSUPPORTED_FAMILY')==1,name
 if name in ('preflight','encoder'):
  assert log.count('QA_RECOVERED_INTACT updates=1 world='+('2' if name=='encoder' else '1'))==1,(name,'single advance and retained scene')
  assert log.count('QA_RECOVERED_GPU_OK')==1,(name,'actual finished fallback')
  assert log.count('QA_REAL_FRAMEBUFFER_ONLY' if name=='preflight' else 'QA_FORCE_MISSING_ENCODER')==1
  assert 'Final HUD unavailable on this drawable' in log
 else:assert 'QA_RECOVERED_INTACT' not in log
 if name in ('missing','unsupported'):assert 'Using standard SceneKit HUD presenter' in log
