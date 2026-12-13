#!/usr/bin/env python3
"""Build a mip-safe four-card canopy atlas from the credited CC0 branch photos."""
import argparse
import math
import random
from pathlib import Path
from PIL import Image, ImageEnhance, ImageOps

SIZE, PAD = 256, 8
BODY = SIZE - 2*PAD

def load_cutout(path):
    img = Image.open(path).convert("RGBA")
    mask = img.getchannel("A")
    bounds = mask.point(lambda p: 255 if p > 95 else 0).getbbox()
    img = img.crop(bounds)
    # Discard the long bare stem; the original plant mesh owns the trunk.
    img = img.crop((0,0,img.width,round(img.height*.82)))
    # Force single-channel cutout alpha rather than blending leafy card planes.
    alpha=img.getchannel("A").point(lambda p: 0 if p < 25 else p)
    img.putalpha(alpha)
    return img

def make_clump(photos,seed,palette,bush):
    rnd=random.Random(seed)
    field=Image.new("RGBA",(BODY,BODY))
    # Start with overlapping twigs near the core, then shape an irregular perimeter.
    for i in range(32 if not bush else 29):
        ring=i%9*math.tau/9+rnd.uniform(-.35,.35)
        r=(.55 if i<9 else .29 if i<19 else rnd.uniform(.01,.53))*BODY/2
        xx=BODY*.5+math.cos(ring)*r+rnd.uniform(-10,10)
        yy=BODY*.48+math.sin(ring)*r*(.72 if bush else 1)+rnd.uniform(-11,11)
        width=round(rnd.uniform(62,95)*(1.12 if bush else 1))
        branch=photos[(0,0,0,1,2)[rnd.randrange(5)]]
        branch=branch.resize((width,round(width*1.03)),Image.Resampling.LANCZOS)
        if i%2: branch=ImageOps.mirror(branch)
        alpha=branch.getchannel("A")
        neutral=ImageEnhance.Color(branch.convert("RGB")).enhance(palette[0])
        tint=Image.new("RGB",neutral.size,palette[1])
        neutral=Image.blend(neutral,tint,.24)
        neutral=ImageEnhance.Brightness(neutral).enhance(rnd.uniform(.92,1.19))
        neutral.putalpha(alpha)
        neutral=neutral.rotate(rnd.uniform(-165,165),resample=Image.Resampling.BICUBIC,expand=True)
        field.alpha_composite(neutral,(round(xx-neutral.width/2),round(yy-neutral.height/2)))
    # Scale the intact silhouette to fill the card without leaving huge unused UV margins.
    bounds=field.getchannel("A").point(lambda p: 255 if p>125 else 0).getbbox()
    field=field.crop(bounds)
    field.thumbnail((BODY-6,BODY-6),Image.Resampling.LANCZOS)
    card=Image.new("RGBA",(SIZE,SIZE),(*palette[1],0))
    card.paste(field,((SIZE-field.width)//2,(SIZE-field.height)//2))
    alpha=card.getchannel("A")
    # Bilinear samples at the cutout boundary should blend with foliage, not black.
    rgb=Image.new("RGB",card.size,palette[1])
    rgb.paste(card.convert("RGB"),mask=alpha.point(lambda p: 255 if p>0 else 0))
    rgb.putalpha(alpha)
    return rgb

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sources",type=Path)
    parser.add_argument("output",type=Path)
    args=parser.parse_args()
    args.output.mkdir(parents=True,exist_ok=True)
    photos=[load_cutout(args.sources/f"branch_{n}.png") for n in (10,14,"16b")]
    atlas=Image.new("RGBA",(512,512))
    for i,(seed,palette) in enumerate(((139,(.96,(72,109,48))), (528,(.86,(91,119,51))),
                                       (290,(.85,(82,112,61))), (614,(.91,(65,98,51))))):
        atlas.paste(make_clump(photos,seed,palette,i==3),(i%2*SIZE,i//2*SIZE))
    atlas.save(args.output/"street-foliage.png",optimize=True)
    with Image.open(args.sources/"tree_bark_03.jpg") as source:
        bark=ImageEnhance.Brightness(ImageEnhance.Color(source.convert("RGB")).enhance(.50)).enhance(.84)
        bark.resize((256,256),Image.Resampling.LANCZOS).save(args.output/"street-bark.jpg",quality=88,optimize=True)
        soil=ImageOps.colorize(ImageOps.grayscale(source.resize((128,128),Image.Resampling.BILINEAR)),
                              (42,31,24),(96,78,61))
        soil.save(args.output/"street-tree-soil.jpg",quality=86,optimize=True)
if __name__=="__main__":
    main()
