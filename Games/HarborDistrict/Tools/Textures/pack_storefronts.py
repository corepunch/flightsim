"""Prepare the CC0 street texture library at the two one-storey texture sizes."""
from pathlib import Path
import argparse
import hashlib
import math
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image, ImageOps

GAME = Path(__file__).resolve().parents[2]
OUT = GAME/'Art/Storefronts'
FRAMES = GAME/'Data/Architecture/Storefronts'
DIGEST = 'bca2e357732ab4794aac39ed52f7ba5600ddd0450b7aac49ef970a12cc81cfdd'


# PNG stems are Scouser textures. The JPEG names are Urban Jungle members.
LIBRARY = {
    'Poor/Shopfronts': ('building_pub_old','building_showroom_vacant','shop_front4','shop_front7',
                        'shop_front11','shop_front12','shop_front14','shop_front15','shop_front16','shop_front17_derelict'),
    'Poor/ShopDoors': ('door_05.jpg','door_21.jpg','door_front_defaced3'),
    'Poor/GarageDoors': ('door_garage3','door_garage4','door_garage7','door_garage8','door_garage9',
                         'doors_garage3','doors_garage6','door_30.jpg','door_32.jpg'),
    'Mid/Shopfronts': ('building_5c','shop_front2','shop_front3','shop_front5','shop_front6',
                       'shop_front9','shop_front10','shop_front13','shop_front_top1'),
    'Mid/ShopDoors': ('door_shop','door_06.jpg','door_08.jpg','door_11.jpg','doors_wood_red'),
    'Mid/GarageDoors': ('door_garage1','door_garage6','door_garage10','door_garage12','door_garage13',
                        'doors_garage1','doors_garage2','doors_garage4','doors_garage5'),
    'Rich/Shopfronts': ('restaurant_window','shop_front8','shopfront_neon'),
    'Rich/HotelEntrances': ('building_lb1','doors_multi','doors_imperial','door_iron_curly_bars',
                            'door_07.jpg','doors_wood_finished','doors_wood_paneled'),
    'Rich/GarageDoors': ('door_garage2','door_garage5','door_16.jpg'),
    'Industrial/GarageDoors': ('building_garage','building_front8','shutters_large1','shutters_large3',
                               'shutters_large4','shutters_large_dirty','doors_metal_sliding','door_loading_bay',
                               'doors_fire_station_garage','doors_fire_station_garage2','doors_steel_sliding2',
                               'doors_steel_warehouse','door_garage11','doors_green_garage','door_23.jpg'),
    'Industrial/ServiceDoors': ('doors_rough_stone','door_wood_keypad','door_metal_porthole','door_wood_lattice_concrete',
                                'door_24.jpg','door_wood_fire_exit','door_steel_shiny','door_wood_blue6','door_wood_tan'),
    'Industrial/Shutters': ('shutters_1','shutters_door','shutters_door2','wall_shutter1','wall_shutter2',
                            'wall_shutter3','door_02.jpg','door_04.jpg'),
}


def open_texture(name,source,urban,cache):
    if name.endswith('.jpg'):
        return urban.open('Urban Jungle/doors/'+name)
    path = f'buildings-apartments-shopfronts-shutters/{name}.png'
    if path in source.namelist():
        return source.open(path)
    return (cache/'Entrances'/(name+'.png')).open('rb')


def size(width,height):
    return (512 if width/height>=1.4 else 256),256


def verify(archive):
    digest = hashlib.sha256()
    with archive.open('rb') as stream:
        for chunk in iter(lambda: stream.read(1024*1024), b''):
            digest.update(chunk)
    if digest.hexdigest()!=DIGEST:
        raise ValueError('Expected the original OpenGameArt shop archive')


def pack(archive):
    OUT.mkdir(parents=True,exist_ok=True)
    FRAMES.mkdir(parents=True,exist_ok=True)
    records = ['file,source_width,source_height,width,height']
    cache = archive.parent/'Facades'
    with ZipFile(archive) as source, ZipFile(cache/'Archives/UrbanJungle_0.zip') as urban, TemporaryDirectory() as tmp:
        for group,names in LIBRARY.items():
            (OUT/group).mkdir(parents=True,exist_ok=True)
            for name in names:
                photo = Path(tmp)/(name if name.endswith('.jpg') else name+'.png')
                with open_texture(name,source,urban,cache) as file:
                    photo.write_bytes(file.read())
                with Image.open(photo) as image:
                    w,h = image.size
                width,height = size(w,h)
                records.append(f'{group}/{photo.stem}.jpg,{w},{h},{width},{height}')
                if photo.stem in BAYS:
                    continue
                folder = OUT/group
                target = folder/photo.with_suffix('.jpg').name
                subprocess.run(['sips','-s','format','jpeg','-s','formatOptions','91',
                                '-z',str(height),str(width),photo,'--out',target],
                               check=True,stdout=subprocess.DEVNULL)
    (OUT/'sizes.csv').write_text('\n'.join(records)+'\n')


# Facing directions are fractions of a turn from the left edge of an
# indoor panorama. Keep exterior doors and street views outside each crop.
INTERIORS = (
    ('comfy_cafe', (0.32, 0.59)),
    ('decor_shop', (0.12, 0.42)),
    ('witsand_woolshop', (0.28, 0.81)),
    ('phone_shop', (0.73, 0.87)),
)

# At skyline distance a single quad includes the glazing. Fit the same
# indoor views inside the photographed frames, before mipmaps are made.
# Bounds are in the packed 256 px photographs (StorefrontPhoto.glass).
BAYS = {
    'restaurant_window': ((28,104,228,246), 0),
    'shop_front12': ((22,73,174,230), 4),
    'shop_front3': ((176,147,244,225), 2),
    'shop_front15': ((101,109,232,204), 6),
}

DOORS = (
    # Industrial
    ('shutters_large1',None,1), ('shutters_large3',None,1),
    ('shutters_large4',None,1), ('shutters_large_dirty',None,1),
    ('doors_metal_sliding',None,1), ('building_front8',(184,431,1227,1516),1),
    ('doors_rough_stone',None,1), ('door_wood_keypad',None,1),
    ('door_loading_bay',None,1), ('doors_fire_station_garage2',None,1),
    ('doors_steel_sliding2',None,1), ('doors_steel_warehouse',None,1),
    ('door_16.jpg',None,1), ('door_metal_porthole',None,1),
    ('door_wood_lattice_concrete',None,1), ('door_24.jpg',None,1),
)


def interior(photo, facing):
    # Project a level, rectilinear view through the display instead of
    # stretching the curved horizon of the equirectangular photograph.
    width, height = 512, 256
    def point(x, y):
        u, v = (x-width/2)/270, (y-height/2)/270
        return (photo.width*(facing+math.atan(u)/math.tau),
                photo.height*(0.5+math.atan2(v,math.hypot(u,1))/math.pi))

    mesh = []
    step = 16
    for y in range(0,height,step):
        for x in range(0,width,step):
            a,b = x+step,y+step
            quad = point(x,y)+point(x,b)+point(a,b)+point(a,y)
            mesh.append(((x,y,a,b),quad))
    return photo.transform((width,height),Image.Transform.MESH,mesh,Image.Resampling.BICUBIC)


def display_atlas(archive):
    sheet = Image.new("RGB",(2048,1024))
    views = []
    for name,directions in INTERIORS:
        with Image.open(archive.parent/'Interiors'/(name+'.jpg')) as photo:
            # At half resolution even the corners exceed the target density.
            photo.draft('RGB',(4096,2048))
            for facing in directions:
                view = interior(photo,facing)
                sheet.paste(view,(len(views)%4*512,len(views)//4*256))
                views.append(view)
    assert len(views)==8 and len(DOORS)==16
    cache = archive.parent/'Facades'
    with ZipFile(archive) as source, ZipFile(cache/'Archives/UrbanJungle_0.zip') as urban:
        for cell,(name,rect,width) in enumerate(DOORS,16):
            with open_texture(name,source,urban,cache) as file, Image.open(file) as photo:
                tile = photo.crop(rect).convert('RGB').resize((256*width,256),Image.Resampling.LANCZOS)
                sheet.paste(tile,(cell%8*256,cell//8*256))
        for name,(box,index) in BAYS.items():
            with open_texture(name,source,urban,cache) as file, Image.open(file) as source_photo:
                frame = source_photo.convert('RGB').resize((256,256),Image.Resampling.LANCZOS)
            l,t,r,b = box
            frame.paste(ImageOps.fit(views[index],(r-l,b-t),Image.Resampling.LANCZOS),box)
            frame.save(FRAMES/(name+'.jpg'),quality=93,subsampling=0)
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
