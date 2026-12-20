"""Pack the clothing patterns and head wrap into one opaque, padded USDZ texture."""
from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image

from atlas import PAD, SIZE, panels
from head_paint import ORDER, SOURCE, paint_head


@lru_cache(maxsize=5)
def sheet(name):
    with Image.open(SOURCE/f"{name}.jpg") as im:
        return im.convert("RGB")


def pattern(name, column, top, bottom):
    im = sheet(name)
    return im.crop((round(column*im.width/4)+5, round(top*im.height)+5,
                    round((column+1)*im.width/4)-5, round(bottom*im.height)-5))


def paint(style, out):
    layout = panels(style)
    atlas = Image.new("RGB",(SIZE,SIZE))

    def place(panel, material):
        x,y,X,Y = layout[panel]
        resized = material.resize((X-x-2*PAD,Y-y-2*PAD),Image.Resampling.LANCZOS)
        bleed = np.pad(np.asarray(resized),((PAD,PAD),(PAD,PAD),(0,0)),mode='edge')
        atlas.paste(Image.fromarray(bleed),(x,y))

    if style=="player":
        # Pixel boundaries on the 1254-square ImageGen master. The front
        # starts on the zip axis. Keep the buckle off the back of the belt.
        with Image.open(SOURCE/"player-atlas.png") as source:
            assert source.size==(1254,1254)
            for panel,box in {
                "arm":(5,6,205,621), "coatBack":(215,5,624,621),
                "face":(633,3,1254,621), "coatFront":(46,629,467,1249),
                "legFront":(476,629,846,1251), "legBack":(478,629,608,1251),
                "skin":(1095,635,1249,893),
            }.items():
                place(panel,source.crop(box))
            skin=np.median(np.asarray(source.crop((1110,730,1230,860))),axis=(0,1))
        with Image.open(SOURCE/"player-shoe.png") as upper:
            place("shoe",upper.convert("RGB"))
    else:
        head, skin = paint_head(style)
        atlas.paste(head,layout["face"][:2])
        col = ORDER.index(style)
        for i, panel in enumerate(("coatFront","coatBack","arm")):
            place(panel,pattern("jackets",col,i/3,(i+1)/3))
        place("legFront",pattern("trousers",col,0,.5))
        place("legBack",pattern("trousers",col,.5,1))
        place("shoe",pattern("shoes",col,0,1))
        gray=np.asarray(sheet("skin").convert("L"),dtype=float)
        neck=np.array(skin)*(1+.45*(gray[...,None]/np.median(gray)-1))
        place("skin",Image.fromarray(np.clip(neck,0,255).astype("uint8")))

    # Match the wrist to the face while retaining the different colors of
    # nail beds, knuckles and the palm in the photographic hand pattern.
    hands=np.asarray(sheet("hands"),dtype=float)
    reference=np.median(hands[:hands.shape[0]//4,:hands.shape[1]//2],axis=(0,1))
    diffuse=hands*np.array(skin)/reference
    place("hand",Image.fromarray(np.clip(diffuse,0,255).astype("uint8")))
    atlas.save(Path(out)/"Body.jpg",quality=93,subsampling=0,optimize=True)
