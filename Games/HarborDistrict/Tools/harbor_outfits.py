"""Pack the clothing patterns and head wrap into one opaque, padded USDZ texture."""
from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image

from harbor_atlas import PAD, PANELS, SIZE
from harbor_head_paint import ORDER, SOURCE, paint_head


@lru_cache(maxsize=5)
def sheet(name):
    with Image.open(SOURCE/f"{name}.jpg") as im:
        return im.convert("RGB")


def pattern(name, column, top, bottom):
    im = sheet(name)
    return im.crop((round(column*im.width/4)+5, round(top*im.height)+5,
                    round((column+1)*im.width/4)-5, round(bottom*im.height)-5))


def paint(style, out):
    head, skin = paint_head(style)
    atlas = Image.new("RGB",(SIZE,SIZE))
    atlas.paste(head,PANELS['face'][:2])

    def place(panel, material):
        x,y,X,Y = PANELS[panel]
        resized = material.resize((X-x-2*PAD,Y-y-2*PAD),Image.Resampling.LANCZOS)
        bleed = np.pad(np.asarray(resized),((PAD,PAD),(PAD,PAD),(0,0)),mode='edge')
        atlas.paste(Image.fromarray(bleed),(x,y))

    col = ORDER.index(style)
    for i, panel in enumerate(("coatFront","coatBack","arm")):
        place(panel,pattern("jackets",col,i/3,(i+1)/3))
    place("legFront",pattern("trousers",col,0,.5))
    place("legBack",pattern("trousers",col,.5,1))
    place("shoe",pattern("shoes",col,0,1))

    # Match the wrist to the face while retaining the different colors of
    # nail beds, knuckles and the palm in the photographic hand pattern.
    hands=np.asarray(sheet("hands"),dtype=float)
    reference=np.median(hands[:hands.shape[0]//4,:hands.shape[1]//2],axis=(0,1))
    diffuse=hands*np.array(skin)/reference
    place("hand",Image.fromarray(np.clip(diffuse,0,255).astype("uint8")))
    gray=np.asarray(sheet("skin").convert("L"),dtype=float)
    neck=np.array(skin)*(1+.45*(gray[...,None]/np.median(gray)-1))
    place("skin",Image.fromarray(np.clip(neck,0,255).astype("uint8")))
    atlas.save(Path(out)/"Body.jpg",quality=93,subsampling=0,optimize=True)
