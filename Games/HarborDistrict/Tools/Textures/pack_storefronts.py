"""Prepare the Scouser shop library at the two one-storey texture sizes."""
from pathlib import Path
import argparse
import hashlib
import math
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image, ImageChops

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


# CC0 tonemapped panoramas. Each view is a perspective projection, not
# a strip of the equirectangular image stretched across a shop window.
INTERIORS = {
    'comfy_cafe': ('9981ecb566d95af141af43f07910b008', [(0,.35), (1,.61), (2,.18)]),
    'warm_restaurant': ('8b09508cfac91b9c1291c5130e02c603', [(3,.913), (4,.055)]),
    'witsand_woolshop': ('2233c92c4a651410e8280651492aa1e6', [(5,.26), (6,.47), (7,.79), (8,.926)]),
    'decor_shop': ('4cdd31d27cbb47e802afe0e119d63a94', [(9,.18), (10,.47), (11,.708), (12,.928)]),
    'phone_shop': ('ce767bfe0be2f97bed5c874958fc8749', [(13,.15), (14,.736), (15,.88)])
}


def interior(photo, heading):
    # A horizontal camera keeps the verticals parallel to the shop jambs.
    # Wrap the two ends of the panorama before sampling across the seam.
    w, h = photo.size
    turn = round((0.5-heading)*w)
    source = ImageChops.offset(photo,turn,0)

    def point(x,y):
        u, v = (x-256)/310, (y-232)/310
        return (w*(0.5+math.atan(u)/math.tau),
                h*(0.5+math.atan2(v,math.hypot(u,1))/math.pi))

    cells = []
    for y in range(0,512,16):
        for x in range(0,512,16):
            quad = point(x,y)+point(x,y+16)+point(x+16,y+16)+point(x+16,y)
            cells.append(((x,y,x+16,y+16),quad))
    view = source.transform((512,512),Image.Transform.MESH,cells,Image.Resampling.BICUBIC)
    return view.resize((256,256),Image.Resampling.LANCZOS)


def display_atlas(folder):
    sheet = Image.new("RGB",(1024,1024))
    for name,(digest,views) in INTERIORS.items():
        path = folder/(name+'.jpg')
        with path.open('rb') as stream:
            if hashlib.file_digest(stream,'md5').hexdigest()!=digest:
                raise ValueError(f'Unexpected panorama {name}')
        with Image.open(path) as photo:
            photo.draft('RGB',(2048,1024))
            for cell,heading in views:
                sheet.paste(interior(photo,heading),(cell%4*256,cell//4*256))
    return sheet


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('archive',type=Path,nargs='?',help='Refresh the source library before packing')
    cli.add_argument('--interiors',type=Path,default=GAME.parents[1]/'build/TextureCache/HarborDistrict/Interiors')
    args = cli.parse_args()
    if args.archive:
        pack(args.archive)
    display_atlas(args.interiors).save(GAME/'Data/Architecture/shop-windows.jpg',quality=93,subsampling=0)
