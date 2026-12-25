"""Reproduce the exact published-input-derived art witnesses; never edit a game catalog."""
import argparse,hashlib,json,shutil
from pathlib import Path
from PIL import Image,features,__version__
p=argparse.ArgumentParser();p.add_argument('source',type=Path);p.add_argument('out',type=Path);p.add_argument('--stock',action='store_true');a=p.parse_args()
assert __version__=='12.0.0' and features.version('libjpeg_turbo')=='3.1.2','pin the validated JPEG/Pillow build'
src=a.source;out=a.out;out.mkdir(parents=True,exist_ok=False)
doc=json.loads((src/'catalog.json').read_text());known=json.loads(Path(__file__).with_name('calibrated-plate-fixtures.json').read_text())
sha=lambda f:hashlib.sha256(f.read_bytes()).hexdigest()
plate=[r for r in doc['facades'] if not r.get('family') and 'columns' not in r and r.get('role')]
assert len(known)==21 and len(plate)==30
for r in plate:
    name=r['name']+'.jpg';source=src/name;target=out/name;recipe=known.get(name)
    if a.stock or not recipe:shutil.copyfile(source,target);continue
    assert sha(source)==recipe['from'],name
    im=Image.open(source);assert list(im.size)==r['size'] and im.mode=='RGB'
    im.resize(recipe['raster'],Image.Resampling.LANCZOS).save(target,quality=94,subsampling=0,optimize=False)
    assert sha(target)==recipe['to'],f'{name}: reject visually similar substitute'
    # This catalog is for an isolated material only; deliberately no alternate
    # mesh/feature/floor-strip lookup or replacement for game calibration.
    r['size']=recipe['raster']
neg=Image.new('RGB',(64,64));neg.paste((225,166,130),(10,10,54,54));neg.save(out/'plate-black-cutout.jpg',quality=97,subsampling=0)
plate.append(dict(name='plate-black-cutout',role='church',size=[64,64]))
(out/'catalog.json').write_text(json.dumps(dict(facades=plate,bays=[],panels=[])))
