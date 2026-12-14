#!/usr/bin/env python3
"""Build a mip-safe four-card canopy atlas from the credited CC0 branch photo."""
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

def make_clump(photo,seed,palette,bush):
    rnd=random.Random(seed)
    field=Image.new("RGBA",(BODY,BODY))
    # Keep one leaf scale across the crown. Fan the twigs out from a
    # shaded core, leaving windows between the sprays for sunlight.
    for i in range(13 if bush else 9):
        ring=i*2.39996323+rnd.uniform(-.24,.24)
        inner=i<3
        r=rnd.uniform(.07,.22) if inner else rnd.uniform(.34,.62)
        xx=BODY*.5+math.cos(ring)*r*BODY/2
        yy=BODY*.51+math.sin(ring)*r*BODY/2*(.72 if bush else 1)
        width=rnd.randrange(57,81)
        branch=photo.resize((width,round(width*1.17)),Image.Resampling.LANCZOS)
        if i%2: branch=ImageOps.mirror(branch)
        alpha=branch.getchannel("A")
        neutral=ImageEnhance.Color(branch.convert("RGB")).enhance(palette[0])
        tint=Image.new("RGB",neutral.size,palette[1])
        neutral=Image.blend(neutral,tint,.24)
        light=(.65 if inner else 1.12)-.20*math.sin(ring)+rnd.uniform(-.09,.09)
        neutral=ImageEnhance.Brightness(neutral).enhance(light)
        neutral.putalpha(alpha)
        angle=-90-math.degrees(ring)+rnd.uniform(-24,24)
        neutral=neutral.rotate(angle,resample=Image.Resampling.BICUBIC,expand=True)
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
    parser.add_argument("--atlas-only",action="store_true",help="Rebuild just the leaf cards")
    args=parser.parse_args()
    args.output.mkdir(parents=True,exist_ok=True)
    photo=load_cutout(args.sources/"branch_10.png")
    atlas=Image.new("RGBA",(512,512))
    for i,(seed,palette) in enumerate(((139,(.96,(72,109,48))), (528,(.86,(91,119,51))),
                                       (290,(.85,(82,112,61))), (614,(.91,(65,98,51))))):
        atlas.paste(make_clump(photo,seed,palette,i==3),(i%2*SIZE,i//2*SIZE))
    atlas.save(args.output/"street-foliage.png",optimize=True)
    if args.atlas_only: return
    with Image.open(args.sources/"tree_bark_03.jpg") as source:
        bark=ImageEnhance.Brightness(ImageEnhance.Color(source.convert("RGB")).enhance(.50)).enhance(.84)
        bark.resize((256,256),Image.Resampling.LANCZOS).save(args.output/"street-bark.jpg",quality=88,optimize=True)
        soil=ImageOps.colorize(ImageOps.grayscale(source.resize((128,128),Image.Resampling.BILINEAR)),
                              (42,31,24),(96,78,61))
        soil.save(args.output/"street-tree-soil.jpg",quality=86,optimize=True)
if __name__=="__main__":
    main()
