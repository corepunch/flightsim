"""Cook a 256-square stock NPC atlas from its original, not from a shipped JPEG.

The private authoring shelf holds <appearance>-body-512.jpg. The manifest
pins all source bytes and the original/staged mesh and package; no gameplay
or native runtime code reads that shelf. No owner character-pack inputs.
"""
from io import BytesIO
from pathlib import Path
from hashlib import sha256
import json
import struct
from zipfile import ZipFile, ZipInfo, ZIP_STORED
from PIL import Image

def index():
    return json.loads(Path(__file__).with_name('stock-atlas-sources.json').read_text())

def native_atlas(raw):
    with Image.open(BytesIO(raw)) as im:
        if im.format != 'JPEG' or im.mode != 'RGB' or im.size != (512,512):
            raise ValueError('Expected original 512×512 RGB JPEG')
        out = BytesIO()
        color = {'icc_profile':im.info['icc_profile']} if im.info.get('icc_profile') else {}
        im.resize((256,256), Image.Resampling.LANCZOS).save(
            out,format='JPEG',quality=95,subsampling=0,optimize=False,**color)
    return out.getvalue()

def source_image(masters,key,rule):
    raw=(masters/(key+'-body-512.jpg')).read_bytes()
    if sha256(raw).hexdigest()!=rule['sourceBody']:
        raise ValueError(f'{key}: changed master; re-audit source')
    return raw

def encode_package(actor,body,dates):
    out=BytesIO()
    with ZipFile(out,'w',compression=ZIP_STORED) as z:
        for name,data,date in zip(('Actor.usdc','Body.jpg'),(actor,body),dates,strict=True):
            info=ZipInfo(name,date_time=date); padding=(-out.tell()-30-len(name)-4)%64
            info.extra=struct.pack('<HH',0xcafe,padding)+bytes(padding)
            z.writestr(info,data)
    return out.getvalue()

def replay(masters,people,output):
    if output.resolve()==people.resolve() or output.resolve()==masters.resolve():
        raise ValueError('Replays go into a separate directory')
    output.mkdir(parents=True,exist_ok=True)
    for key,rule in index().items():
        package=(people/(key+'.usdz')).read_bytes()
        if sha256(package).hexdigest() not in (rule['sourcePackage'],rule['runtimePackage']):
            raise ValueError(f'{key}: unexpected shell package')
        with ZipFile(BytesIO(package)) as z:
            if z.namelist()!=['Actor.usdc','Body.jpg'] or z.testzip():
                raise ValueError(f'{key}: invalid package members')
            actor=z.read('Actor.usdc')
            if sha256(actor).hexdigest()!=rule['actor']:
                raise ValueError(f'{key}: changed mesh')
            dates=[i.date_time for i in z.infolist()]
        body=native_atlas(source_image(masters,key,rule))
        data=encode_package(actor,body,dates)
        if sha256(data).hexdigest()!=rule['runtimePackage']:
            raise ValueError(f'{key}: runtime bytes differ; use pinned Pillow 12.0.0')
        (output/(key+'.usdz')).write_bytes(data)

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser(description=__doc__)
    for name in ('masters','people','output'):parser.add_argument(name,type=Path)
    args=parser.parse_args(); replay(args.masters,args.people,args.output)
