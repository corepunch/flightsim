#!/usr/bin/env python3
"""Downsample a licensed equirectangular street panorama to a car reflection strip."""
from argparse import ArgumentParser
import math
from pathlib import Path
from PIL import Image, ImageFilter, ImageOps

SIZE=64

def bake(source,dest):
    with Image.open(source) as image:
        field=image.convert("RGB").resize((1024,512),Image.Resampling.LANCZOS)
    # This map supplies broad moving highlights, not mirror-sharp scenery.
    field=field.filter(ImageFilter.GaussianBlur(2.85))
    field=Image.blend(field,ImageOps.grayscale(field).convert("RGB"),.44)
    strip=Image.new("RGB",(6*SIZE,SIZE))
    for k in range(6):
        tile=Image.new("RGB",(SIZE,SIZE))
        data=tile.load()
        for y in range(SIZE):
            v=2*(y+.5)/SIZE-1
            for x in range(SIZE):
                u=2*(x+.5)/SIZE-1
                dx,dy,dz=((1,-v,-u),(-1,-v,u),(u,1,v),
                          (u,-1,-v),(u,-v,1),(-u,-v,-1))[k]
                yaw=math.atan2(dz,dx)
                pitch=math.atan2(dy,math.hypot(dx,dz))
                a=((yaw/math.tau+.5)*field.width-.5)%field.width
                b=min(field.height-1,max(0,(.5-pitch/math.pi)*field.height-.5))
                ix,iy=int(a),int(b)
                tx,ty=a-ix,b-iy
                val=[field.getpixel((i,j)) for i,j in ((ix,iy),((ix+1)%field.width,iy),(ix,min(iy+1,field.height-1)),((ix+1)%field.width,min(iy+1,field.height-1)))]
                data[x,y]=tuple(round((val[0][c]*(1-tx)+val[1][c]*tx)*(1-ty)+(val[2][c]*(1-tx)+val[3][c]*tx)*ty) for c in range(3))
        strip.paste(tile,(k*SIZE,0))
    strip.save(dest,quality=93,subsampling=0,optimize=True)

if __name__=="__main__":
    p=ArgumentParser(description=__doc__)
    p.add_argument("panorama",type=Path)
    p.add_argument("strip",type=Path)
    a=p.parse_args()
    bake(a.panorama,a.strip)
