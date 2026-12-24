#!/usr/bin/env python3
"""Rectify three actual CC0 metal street fittings. Originals stay outside the pack."""
import argparse
import hashlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageEnhance

# Explicit photo-plane crops. Circle masks follow the photographed outer iron rim;
# the rectangular plate is the slotted lower tray, not its raised curb casting.
SOURCES = {
    'sewer-a.jpg': '72e97dbe78baeaad22c211d027fee0d6a7a62ffaef6941076c5f2d1d58524f07',
    'sewer-b.jpg': 'feab7600a177a0262a9491737751e825933ebee92a229b5f547e2c7429290c3d',
    'grate-arlington.jpg': '67ad42d6e4ebad2350960e3660ffcdd8fef96e45643a719c108041d60ad342d4',
}


def load(source, filename):
    path = source/filename
    if hashlib.sha256(path.read_bytes()).hexdigest() != SOURCES[filename]:
        raise ValueError(f'Unrecognized source photograph: {filename}')
    return Image.open(path).convert('RGB')


def graded(photo):
    # Slightly neutralize the different outdoor white balances; retain all
    # photographed stamped letters, scale, rust, wear and the recess detail.
    return ImageEnhance.Color(photo).enhance(.82)


def circle(photo, crop, outer):
    size=512
    image=graded(photo.crop(crop).resize((size,size),Image.Resampling.LANCZOS)).convert('RGBA')
    x0,y0,x1,y1=crop
    u0,v0,u1,v1=outer
    mask=Image.new('L',(size,size))
    ImageDraw.Draw(mask).ellipse(((u0-x0)*size/(x1-x0),(v0-y0)*size/(y1-y0),
                                 (u1-x0)*size/(x1-x0),(v1-y0)*size/(y1-y0)),fill=255)
    image.putalpha(mask)
    return image.resize((128,128),Image.Resampling.LANCZOS)


def rectified(photo, quad):
    width,height=512,256
    # Projective destination->source transform, with a tiny transparent gutter
    # to antialias the true outer edge. No pixels invented within the plate.
    corners=[(4,4),(width-4,4),(width-4,height-4),(4,height-4)]
    a,b=[],[]
    for (x,y),(u,v) in zip(corners,quad):
        a.extend([(x,y,1,0,0,0,-u*x,-u*y),(0,0,0,x,y,1,-v*x,-v*y)])
        b.extend((u,v))
    params=np.linalg.solve(np.asarray(a),np.asarray(b))
    image=graded(photo.transform((width,height),Image.Transform.PERSPECTIVE,params,
                                 resample=Image.Resampling.BICUBIC)).convert('RGBA')
    mask=Image.new('L',(width,height))
    ImageDraw.Draw(mask).rounded_rectangle((4,4,width-4,height-4),radius=2,fill=255)
    image.putalpha(mask)
    # Source long edge runs along the curb; U increases toward it, V along it.
    return image.resize((128,64),Image.Resampling.LANCZOS).transpose(Image.Transpose.ROTATE_270)


def pack(source,output):
    output.mkdir(parents=True,exist_ok=True)
    assets={
        'manhole-a.png':circle(load(source,'sewer-a.jpg'),(34,28,2530,2524),(68,64,2497,2476)),
        'manhole-b.png':circle(load(source,'sewer-b.jpg'),(57,58,937,897),(80,81,913,878)),
        'storm-drain.png':rectified(load(source,'grate-arlington.jpg'),[(216,349),(1071,351),(1168,783),(101,767)]),
    }
    for filename,image in assets.items():
        path=output/filename
        image.save(path,optimize=True)
        print(filename,image.size,path.stat().st_size)

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source',type=Path)
    parser.add_argument('output',type=Path)
    args=parser.parse_args()
    pack(args.source,args.output)
