"""Pack the CC0 downloads listed in FACADES.md. No source archive ships."""
import argparse
import sys
from pathlib import Path
from zipfile import ZipFile

import numpy as np
from PIL import Image, ImageOps

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from city.buildings.doors import Door, GRID, GUTTER, TILE


# Fractions of the upright photograph. Omit steps and neighbouring panels.
CROPS = {
    Door.OAK: (3362,(0,0,1,1)),
    Door.PANEL: ('door_front_defaced.png',(0,0,1,1)),
    Door.EBONY: ('door_wood_black_worn.png',(0,0,1,1)),
    Door.PAINTED: ('door_wood_peeled_paint.png',(0,0,1,1)),
    Door.Z_BRACE: ('sign_wooddoor.png',(0,0,1,1)),
    Door.LIGHTS: (1991,(0,0,1,1)),
    Door.LATTICE: (2813,(.04,.02,.97,.96)),
    Door.IRONWORK: (5682,(.01,.01,.98,.99)),
    Door.BLUE: (7962,(0,0,1,1)),
    Door.OCHRE: (9091,(.102,.07,.921,.835)),
    Door.CRIMSON: ('doors_wood_paneled3.png',(0,0,1,1)),
    Door.PATINA: ('doors_wood_paneled2.png',(0,0,1,1)),
    Door.TEAL: (8753,(0,0,1,1)),
    Door.WHITE: ('door_upvc.png',(0,0,1,1)),
    Door.SERVICE: ('door_metal_green_secure.png',(0,0,1,1)),
    Door.WORKSHOP: ('door_wood_blue4.png',(0,0,1,1)),
}


def pack(archive,photos,output):
    w,h = TILE
    sheet = Image.new('RGB',(GRID*w,GRID*h))
    with ZipFile(archive) as source:
        for door in Door:
            name,box = CROPS[door]
            file = source.open(f'_MG_{name}.jpg') if isinstance(name,int) else (photos/name).open('rb')
            with file, Image.open(file) as raw:
                image = ImageOps.exif_transpose(raw).convert('RGB')
                crop = image.crop(tuple(round(a*b) for a,b in zip(box,image.size*2)))
                tile = crop.resize((w-2*GUTTER,h-2*GUTTER),Image.Resampling.LANCZOS)
                padded = np.pad(np.asarray(tile),((GUTTER,)*2,(GUTTER,)*2,(0,0)),mode='edge')
                sheet.paste(Image.fromarray(padded),(door%GRID*w,door//GRID*h))
    sheet.resize((256,512),Image.Resampling.LANCZOS).save(output,quality=94,subsampling=0)


if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('archive',type=Path)
    parser.add_argument('photos',type=Path,help='directory containing the individual door PNGs')
    args = parser.parse_args()
    pack(args.archive,args.photos,Path(__file__).resolve().parents[2]/'Data/Architecture/doors.jpg')
