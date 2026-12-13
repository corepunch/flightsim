"""Pack ImageGen's direct paint onto the fixed head UVs. No view projection."""
from functools import lru_cache
from pathlib import Path

import numpy as np
from PIL import Image

from harbor_atlas import PAD, PANELS

SOURCE=Path(__file__).resolve().parents[1]/"Art"/"CharacterPortraits"
ORDER=("player","street","woman","local")
X,Y,RIGHT,BOTTOM=PANELS["face"]
WIDTH,HEIGHT=RIGHT-X,BOTTOM-Y

# Give the painted eyes, nose and lips more of the existing island. Each
# pair maps source tile pixels to packed pixels for both sampling and UVs.
COLUMNS=((0,252,472,724),(0,64,192,WIDTH))
ROWS=((0,175,407,543),(0,43,157,HEIGHT))


def face_coords(x,y):
    pixels=np.column_stack((np.interp(x,*COLUMNS),np.interp(y,*ROWS)))
    return np.clip((pixels-PAD)/(np.array((WIDTH,HEIGHT))-2*PAD),0,1)


def pack_tile(tile):
    result=Image.new("RGB",(WIDTH,HEIGHT))
    xs,us=COLUMNS
    ys,vs=ROWS
    for i,(l,r) in enumerate(zip(us,us[1:])):
        for j,(t,b) in enumerate(zip(vs,vs[1:])):
            crop=(xs[i],ys[j],xs[i+1],ys[j+1])
            result.paste(tile.resize((r-l,b-t),Image.Resampling.LANCZOS,box=crop),(l,t))
    return result


@lru_cache(maxsize=1)
def source_sheet():
    with Image.open(SOURCE/"faces.jpg") as im:
        return im.convert("RGB")


def paint_head(style):
    sheet=source_sheet()
    w,h=sheet.size
    col,row=ORDER.index(style)%2,ORDER.index(style)//2
    box=(round(w*col/2),round(h*row/2),round(w*(col+1)/2),round(h*(row+1)/2))
    source=sheet.crop(box)
    if source.size!=(COLUMNS[0][-1],ROWS[0][-1]):
        raise ValueError("Check face landmarks against the new source tile dimensions")
    tile=pack_tile(source)
    tex=np.asarray(tile,dtype=float).copy()
    # Keep the neck and hand tint independent of packing. Feather the last
    # strip under the jaw into the same tint used by the neck island.
    reference=np.asarray(source.resize((WIDTH,HEIGHT),Image.Resampling.LANCZOS))
    sample=reference[round(.922*HEIGHT):round(.974*HEIGHT),round(.211*WIDTH):round(.324*WIDTH)]
    skin=tuple(map(int,np.median(sample,axis=(0,1))))
    fade=np.clip((np.arange(HEIGHT)-(HEIGHT-13))/9,0,1)[:,None,None]
    tex+=fade*(skin-tex)
    # Match the UV bleed behind the head.
    # Neighboring columns retain generated detail with a smooth transition.
    seam=(tex[:,PAD]+tex[:,-PAD])*.5
    width=WIDTH//21
    for i in range(PAD+width+1):
        a=min(1.,max(0.,(i-PAD)/width))
        a=a*a*(3-2*a)
        tex[:,i]=(1-a)*seam+a*tex[:,i]
        tex[:,-i-1]=(1-a)*seam+a*tex[:,-i-1]
    result=np.clip(tex,0,255).astype('uint8')
    return Image.fromarray(result),skin
