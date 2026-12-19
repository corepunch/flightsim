"""Prepare the CC0 street texture library at the two one-storey texture sizes."""
from pathlib import Path
import argparse
import hashlib
import subprocess
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from PIL import Image, ImageOps

GAME = Path(__file__).resolve().parents[2]
OUT = GAME/'Art/Storefronts'
FRAMES = GAME/'Data/Architecture/Storefronts'
FRAME_NAMES = {'restaurant_window','shop_front12','shop_front3','shop_front15'}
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
    with archive.open('rb') as stream:
        if hashlib.file_digest(stream,'sha256').hexdigest()!=DIGEST:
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
                folder = FRAMES if photo.stem in FRAME_NAMES else OUT/group
                target = folder/photo.with_suffix('.jpg').name
                subprocess.run(['sips','-s','format','jpeg','-s','formatOptions','91',
                                '-z',str(height),str(width),photo,'--out',target],
                               check=True,stdout=subprocess.DEVNULL)
                records.append(f'{group}/{target.name},{w},{h},{width},{height}')
    (OUT/'sizes.csv').write_text('\n'.join(records)+'\n')


# Two rows per finish. Each entry is (source, rectangle in pixels, width
# in cells). Preserve whole door leaves, including the transom and threshold.
DISPLAYS = (
    # Poor
    ('shop_front11',(328,186,530,488),1), ('shop_front11',(590,186,928,488),1),
    ('shop_front14',(108,336,328,649),1), ('shop_front12',(104,224,684,649),1),
    ('shop_front15',(410,251,931,648),1), ('shop_front15',(124,249,316,802),1),
    ('shop_front12',(762,210,957,725),1), ('shop_front5',(337,140,677,555),1),
    ('shop_front14',(91,318,661,667),2), ('shop_front7',(117,237,480,489),2),
    ('shop_front11',(115,146,224,499),1), ('shop_front14',(704,312,945,852),1),
    ('door_21.jpg',None,1), ('door_05.jpg',None,1),
    # Mid
    ('shop_front9',(584,178,930,437),1), ('shop_front3',(711,440,966,668),1),
    ('shop_front2',(266,303,569,605),1), ('shop_front2',(608,300,910,605),1),
    ('shop_front10',(658,126,926,333),1), ('door_shop',None,1),
    ('shop_front2',(74,298,246,767),1), ('shop_front10',(355,151,628,402),1),
    ('building_5c',(185,357,607,552),2), ('shop_front5',(185,158,809,365),2),
    ('shop_front9',(384,176,491,451),1), ('door_06.jpg',None,1),
    ('door_08.jpg',None,1), ('building_5c',(735,347,981,679),1),
    # Rich
    ('restaurant_window',(55,285,449,704),1), ('shop_front8',(508,588,632,761),1),
    ('building_lb1',(98,267,420,766),1), ('building_lb1',(594,267,915,766),1),
    ('shopfront_neon',(387,389,704,771),1), ('doors_multi',(266,28,758,675),1),
    ('door_iron_curly_bars',None,1), ('doors_multi',None,1),
    ('shopfront_neon',(138,389,903,771),2), ('building_lb1',(92,248,923,765),2),
    ('door_07.jpg',None,1), ('doors_imperial',None,1),
    ('shop_front3',(447,444,547,717),1), ('shop_front6',(759,264,965,618),1),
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


def display_atlas(archive):
    sheet = Image.new("RGB",(2048,2048))
    cache = archive.parent/'Facades'
    cell = 0
    with ZipFile(archive) as source, ZipFile(cache/'Archives/UrbanJungle_0.zip') as urban:
        for name,rect,width in DISPLAYS:
            with open_texture(name,source,urban,cache) as file, Image.open(file) as photo:
                if rect:
                    assert 0<=rect[0]<rect[2]<=photo.width and 0<=rect[1]<rect[3]<=photo.height, name
                crop = photo.crop(rect).convert("RGB")
                span = (256*width,256)
                if (cell%16<5 and cell<48) or width==2:
                    tile = ImageOps.fit(crop,span,Image.Resampling.LANCZOS)
                else:
                    tile = crop.resize(span,Image.Resampling.LANCZOS)
                assert cell%8+width<=8
                sheet.paste(tile,(cell%8*256,cell//8*256))
                cell += width
    assert cell==64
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
