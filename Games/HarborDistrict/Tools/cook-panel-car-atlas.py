#!/usr/bin/env python3
"""Build a geometry-first car's surface kit from vetted CC0 photo crops."""
from argparse import ArgumentParser
from pathlib import Path
from PIL import Image, ImageFilter, ImageOps

SIZE, GUTTER = 128, 4
CORE = SIZE - 2*GUTTER

def crop(source, x0, y0, x1, y1):
    return source.crop((round(x0*source.width),round(y0*source.height),
                        round(x1*source.width),round(y1*source.height)))

def detail(source, rgb, strength, blur=0):
    field = ImageOps.grayscale(source.resize((CORE,CORE), Image.Resampling.LANCZOS))
    if blur:
        field = field.filter(ImageFilter.GaussianBlur(blur))
    field = ImageOps.autocontrast(field,cutoff=2)
    return Image.merge("RGB",[field.point(lambda lum: max(0,min(255,round(value+(lum-128)*strength))))
                              for value in rgb])

def place(atlas,tile,column,row):
    x,y=column*SIZE,row*SIZE
    atlas.paste(tile,(x+GUTTER,y+GUTTER))
    for src,dst in ((0,x),(CORE-1,x+GUTTER+CORE)):
        strip=tile.crop((src,0,src+1,CORE))
        atlas.paste(strip.resize((GUTTER,CORE)),(dst,y+GUTTER))
    for src,dst in ((y+GUTTER,y),(y+GUTTER+CORE-1,y+GUTTER+CORE)):
        strip=atlas.crop((x,src,x+SIZE,src+1))
        atlas.paste(strip.resize((SIZE,GUTTER)),(x,dst))

def cook(source,output):
    def load(name):
        with Image.open(source/name) as image:
            return image.convert("RGB")
    metal=crop(load("blue_metal_plate.jpg"),.32,.16,.71,.60)
    fabric=crop(load("denim_fabric_05.jpg"),.12,.12,.88,.88)
    rubber=detail(fabric,(56,59,61),.065,.6)
    seats=detail(fabric,(110,116,116),.16,.22)
    wheel_inner=detail(metal,(35,41,43),.09,.55)
    alloy=detail(metal,(175,181,182),.16,.5)
    atlas=Image.new("RGB",(4*SIZE,SIZE))
    for i,tile in enumerate((rubber,seats,wheel_inner,alloy)):
        place(atlas,tile,i,0)
    output.parent.mkdir(parents=True,exist_ok=True)
    atlas.save(output,quality=92,subsampling=0,optimize=True)

if __name__=="__main__":
    cli=ArgumentParser(description=__doc__)
    cli.add_argument("cc0_photo_dir",type=Path)
    cli.add_argument("output_atlas",type=Path)
    args=cli.parse_args()
    cook(args.cc0_photo_dir,args.output_atlas)
