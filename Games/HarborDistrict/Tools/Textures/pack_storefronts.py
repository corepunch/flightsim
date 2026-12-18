"""Prepare the Scouser shop library at the two one-storey texture sizes."""
from pathlib import Path
import argparse
import hashlib
from io import BytesIO
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image, ImageOps

GAME = Path(__file__).resolve().parents[2]
OUT = GAME/'Art/Storefronts'
DIGEST = 'bca2e357732ab4794aac39ed52f7ba5600ddd0450b7aac49ef970a12cc81cfdd'


def storefront(name):
    return name.startswith(('shop','shutters_','wall_shutter')) or name in (
        'building_pub_old.png','building_showroom_vacant.png','building_garage.png','restaurant_window.png')


def size(width,height):
    return (512 if width/height>=1.4 else 256),256


def verify(archive):
    with archive.open('rb') as stream:
        if hashlib.file_digest(stream,'sha256').hexdigest()!=DIGEST:
            raise ValueError('Expected the original OpenGameArt shop archive')


def pack(archive):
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


# Glass only, excluding fascia, masonry and door frames. Coordinates use
# the sizes.csv review images. Sample the full-resolution originals once.
DISPLAYS = (
    (11,(164,91,265,239)), (11,(295,91,464,239)), (9,(40,169,141,248)),
    (9,(292,100,465,246)), (14,(27,99,82,191)), (8,(127,153,158,198)),
    (10,(329,80,463,212)), (12,(26,78,171,226)),
)


def display_atlas(archive):
    sheet = Image.new("RGB",(1024,512))
    with ZipFile(archive) as source:
        for cell,(number,rect) in enumerate(DISPLAYS):
            path = f'buildings-apartments-shopfronts-shutters/shop_front{number}.png'
            with Image.open(BytesIO(source.read(path))) as photo:
                scale = tuple(a/b for a,b in zip(photo.size,size(*photo.size)))
                box = tuple(round(v*s) for v,s in zip(rect,scale*2))
                pane = ImageOps.fit(photo.crop(box).convert("RGB"),(256,256),Image.Resampling.LANCZOS)
                sheet.paste(pane,(cell%4*256,cell//4*256))
    return sheet


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('archive',type=Path,nargs='?',help='Refresh the source library before packing')
    args = cli.parse_args()
    archive = args.archive or GAME.parents[1]/'build/TextureCache/HarborDistrict/buildings-apartments-shopfronts-shutters.zip'
    verify(archive)
    if args.archive:
        pack(archive)
    display_atlas(archive).save(GAME/'Data/Architecture/shop-windows.jpg',quality=93,subsampling=0)
