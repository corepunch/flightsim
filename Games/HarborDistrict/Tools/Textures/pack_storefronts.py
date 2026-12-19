"""Prepare the Scouser shop library at the two one-storey texture sizes."""
from pathlib import Path
import argparse
import hashlib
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


# Two rows per finish in ShopDisplay order. Source rectangles are in PNG
# pixels. Fit glazing to a square and preserve whole door leaves and shutters.
DISPLAYS = (
    # Poor: lunch counters, reflected shop glass and older shop doors.
    ('shop_front11',(328,186,530,488)), ('shop_front11',(590,186,928,488)),
    ('shop_front14',(108,336,328,649)), ('shop_front12',(104,224,684,649)),
    ('shop_front15',(410,251,931,648)), ('shop_front15',(124,249,316,802)),
    ('shop_front12',(762,210,957,725)), ('shop_front5',(337,140,677,555)),
    # Mid: merchandise, service notices and painted doors.
    ('shop_front9',(584,178,930,437)), ('shop_front3',(711,440,966,668)),
    ('shop_front2',(266,303,569,605)), ('shop_front2',(608,300,910,605)),
    ('shop_front10',(658,126,926,333)), ('door_shop',None),
    ('shop_front2',(74,298,246,767)), ('shop_front10',(355,151,628,402)),
    # Rich: arched windows, stone lobbies and glazed entrances.
    ('restaurant_window',(55,285,449,704)), ('shop_front8',(508,588,632,761)),
    ('building_lb1',(98,267,420,766)), ('building_lb1',(594,267,915,766)),
    ('shopfront_neon',(387,389,704,771)), ('doors_multi',(266,28,758,675)),
    ('door_iron_curly_bars',None), ('doors_multi',None),
    # Industrial: roll-up and sliding garage doors, then service entries.
    ('shutters_large1',None), ('shutters_large3',None),
    ('shutters_large4',None), ('shutters_large_dirty',None),
    ('doors_metal_sliding',None), ('building_front8',(184,431,1227,1516)),
    ('doors_rough_stone',None), ('door_wood_keypad',None),
)


def display_atlas(archive):
    sheet = Image.new("RGB",(1024,2048))
    with ZipFile(archive) as source:
        for cell,(name,rect) in enumerate(DISPLAYS):
            path = f'buildings-apartments-shopfronts-shutters/{name}.png'
            file = (source.open(path) if path in source.namelist() else
                    (archive.parent/'Facades/Entrances'/(name+'.png')).open('rb'))
            with file, Image.open(file) as photo:
                if rect:
                    assert 0<=rect[0]<rect[2]<=photo.width and 0<=rect[1]<rect[3]<=photo.height, name
                crop = photo.crop(rect).convert("RGB")
                if cell%8<5 and cell<24:
                    tile = ImageOps.fit(crop,(256,256),Image.Resampling.LANCZOS)
                else:
                    tile = crop.resize((256,256),Image.Resampling.LANCZOS)
                sheet.paste(tile,(cell%4*256,cell//4*256))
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
