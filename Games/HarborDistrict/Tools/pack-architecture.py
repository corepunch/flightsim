"""Pack only cropped CC0 photos. Coordinates on the 320px reference previews."""
from pathlib import Path
import sys
from PIL import Image

source, out = map(Path, sys.argv[1:])
out.mkdir(exist_ok=True, parents=True)
def source_photo(name):
    return Image.open(source/(name+'.png')).convert('RGB')

def crop(im, bounds):
    scale = max(im.size)/320
    return im.crop(tuple(round(v*scale) for v in bounds))

office = source_photo('building_office5')
exchange = source_photo('building_office2')
factory = source_photo('building_side2')
timber = source_photo('shop_front5')

crop(factory,(13,141,161,258)).save(out/'display.jpg',quality=94,subsampling=0)

# Six panes + dark sash, reveal, sill and light frame. Sample inside
# each crop at runtime; the photo perimeter itself is the mip gutter.
tiles = [(office,(44,80,62,115)), (office,(110,80,125,114)),
         (office,(172,80,189,115)), (office,(45,145,62,178)),
         (office,(237,145,254,178)), (office,(66,80,84,115)),
         (timber,(173,132,202,150)), (timber,(227,132,248,149)),
         (exchange,(13,53,54,60)), (exchange,(16,6,43,14))]
atlas = Image.new('RGB',(5*128,2*128))
for i,(image,bounds) in enumerate(tiles):
    atlas.paste(crop(image,bounds).resize((128,128),Image.Resampling.LANCZOS),
                (i%5*128,i//5*128))
atlas.save(out/'panes.jpg',quality=95,subsampling=0)
