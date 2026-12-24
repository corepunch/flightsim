"""Publish only the verified assets of the common industrial surface library."""
import argparse,hashlib,json,shutil
from pathlib import Path
SOURCE=Path(__file__).resolve().parents[2]/'resources/industrial-surfaces'
def stage(dest,source=SOURCE):
    manifest=json.loads((source/'materials.json').read_text())
    credit=json.loads((source/'provenance.json').read_text())
    names={x for x in manifest.values() if isinstance(x,str)}
    if names!=set(credit['outputs']):raise ValueError('registry and provenance differ')
    if not credit['sources'] or any(s['license']!='CC0-1.0' for s in credit['sources'].values()):raise ValueError('unexpected source license')
    for k in names:
        if Path(k).name!=k or Path(k).suffix not in ('.jpg','.png'):raise ValueError(k)
        if hashlib.sha256((source/k).read_bytes()).hexdigest()!=credit['outputs'][k]['sha256']:raise ValueError('material checksum: '+k)
    if dest is None:return
    allow=names|{'materials.json','provenance.json'}
    dest.mkdir(parents=True,exist_ok=True)
    for k in allow:shutil.copy2(source/k,dest/k)
    for p in dest.iterdir():
        if p.name not in allow and p.is_file():p.unlink()
if __name__=='__main__':
    args=argparse.ArgumentParser();args.add_argument('--dest',type=Path);opt=args.parse_args();stage(opt.dest)
