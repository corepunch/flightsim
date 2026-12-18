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


def display_atlas():
    # Keep the source cells intact. ShopDisplay selects just the glass
    # inside each frame, leaving the lettering to the mapped tenant.
    sheet = Image.new("RGB",(1024,512))
    for row,names in enumerate([("shop_front9","shop_front11"),
                                ("shopfront_neon","shop_front12","shop_front14","shop_front15")]):
        width = sheet.width//len(names)
        for i,name in enumerate(names):
            with Image.open(OUT/(name+'.jpg')) as photo:
                if photo.size != (width,256):
                    raise ValueError(f'Unexpected storefront dimensions for {name}')
                sheet.paste(photo,(i*width,row*256))
    return sheet


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('archive',type=Path,nargs='?',help='Refresh the source library before packing')
    args = cli.parse_args()
    if args.archive:
        pack(args.archive)
    display_atlas().save(GAME/'Data/Architecture/shop-windows.jpg',quality=93,subsampling=0)
