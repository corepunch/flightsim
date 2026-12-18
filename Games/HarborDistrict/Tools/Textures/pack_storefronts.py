"""Prepare the Scouser shop library at the two one-storey texture sizes."""
from pathlib import Path
import argparse
import hashlib
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image

GAME = Path(__file__).resolve().parents[2]
OUT = GAME/'Art/Storefronts'
DIGEST = 'bca2e357732ab4794aac39ed52f7ba5600ddd0450b7aac49ef970a12cc81cfdd'


def storefront(name):
    return name.startswith(('shop','shutters_','wall_shutter')) or name in (
        'building_pub_old.png','building_showroom_vacant.png','building_garage.png','restaurant_window.png')


def size(width,height):
    return (512 if width/height>=1.4 else 256),256


def pack(archive):
    with archive.open('rb') as stream:
        if hashlib.file_digest(stream,'sha256').hexdigest()!=DIGEST:
            raise ValueError('Expected the original OpenGameArt shop archive')
    OUT.mkdir(parents=True,exist_ok=True)
    records = ['file,source_width,source_height,width,height']
    with ZipFile(archive) as source, TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for path in sorted(source.namelist()):
            name = Path(path).name
            if not name.endswith('.png') or not storefront(name):
                continue
            photo = folder/name
            photo.write_bytes(source.read(path))
            with Image.open(photo) as image:
                w,h = image.size
            width,height = size(w,h)
            target = OUT/photo.with_suffix('.jpg').name
            # The mapping retains the source aspect in metres even if the
            # packed rectangle has a different ratio in texels.
            subprocess.run(['sips','-s','format','jpeg','-s','formatOptions','91',
                            '-z',str(height),str(width),photo,'--out',target],
                           check=True,stdout=subprocess.DEVNULL)
            records.append(f'{target.name},{w},{h},{width},{height}')
        (OUT/'sizes.csv').write_text('\n'.join(records)+'\n')


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('archive',type=Path)
    pack(cli.parse_args().archive)
