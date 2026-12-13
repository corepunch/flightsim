#!/usr/bin/env python3
"""Cook surface and layered marking masks from two verified CC0 photos."""
import argparse, math
from pathlib import Path
from PIL import Image, ImageEnhance, ImageFilter, ImageOps

def surface(source,tint,contrast):
    rgb=Image.open(source).convert('RGB').resize((512,512),Image.Resampling.LANCZOS)
    g=ImageOps.grayscale(rgb)
    g=ImageEnhance.Contrast(g).enhance(contrast)
    return Image.blend(ImageOps.colorize(g,black=tint[0],white=tint[1]),rgb,.10)

def cook(source,out):
    out.mkdir(parents=True,exist_ok=True)
    asphalt=surface(source/'worn_asphalt.jpg',((40,42,45),(163,163,160)),.95)
    asphalt.save(out/'asphalt.jpg',quality=92,optimize=True)
    concrete=surface(source/'concrete_pavement_02.jpg',((76,73,69),(194,191,184)),.77)
    concrete.save(out/'pavement.jpg',quality=92,optimize=True)
    photo=Image.open(source/'concrete_pavement_02.jpg').convert('L')
    w,h=photo.size
    curb=photo.crop((int(w*.24),int(h*.25),int(w*.46),int(h*.44))).resize((128,128))
    curb=ImageOps.colorize(ImageEnhance.Contrast(curb).enhance(.70),(99,95,89),(194,189,178))
    curb.save(out/'curb.jpg',quality=92,optimize=True)
    grain=ImageOps.autocontrast(ImageOps.grayscale(asphalt.resize((192,192))),cutoff=2)
    blurred=grain.filter(ImageFilter.GaussianBlur(2.4))
    stamp=Image.new('RGBA',(192,192))
    for name,color in [('white',(218,216,197)),('yellow',(216,168,75))]:
        for y in range(192):
            for x in range(192):
                intensity=grain.getpixel((x,y))
                # Flush road paint: mostly intact, with pinholes and scuffed ends.
                edge=min(x,191-x,y,191-y)
                alpha=max(0,min(250,int((intensity-26)*1.75+90),int(edge*72)))
                delta=(blurred.getpixel((x,y))-128)*.19
                stamp.putpixel((x,y),tuple(round(c+delta) for c in color)+(alpha,))
        stamp.save(out/(name+'.png'),optimize=True)
    grate=Image.new("RGBA",(192,192))
    for y in range(192):
        for x in range(192):
            edge=min(x,191-x,y,191-y)
            # Recessed open slots and a dirty iron rim, with the original
            # asphalt-derived grain varied across the casting.
            slot=19<x<173 and 15<y<177 and (y+4)%19<8
            base=23 if slot else (85 if 3<edge<12 else 61)
            value=round(base+(grain.getpixel((x,y))-128)*.10)
            grate.putpixel((x,y),(value, value, max(0,value-2), max(0,min(255,edge*92))))
    grate.save(out/'drain.png',optimize=True)

    for name,color,opacity in [('dust',(60,48,38),105),('repair',(35,39,41),155)]:
        for y in range(192):
            for x in range(192):
                xx=(x-95.5)/95.5
                yy=(y-95.5)/95.5
                theta=math.atan2(yy,xx)
                r=math.hypot(xx,yy)
                border=.84+.08*math.cos(3*theta)+.053*math.sin(7*theta)
                field=blurred.getpixel((x,y))/255.
                scale=max(0,min(1,(border-r)*2.8+(.5-field)*.35))*max(0,min(1,(1-r)*9))
                alpha=round(opacity*scale*(.48+.65*field))
                variation=(grain.getpixel((x,y))-128)*.12
                stamp.putpixel((x,y),tuple(round(c+variation) for c in color)+(alpha,))
        stamp.save(out/(name+'.png'),optimize=True)

if __name__=='__main__':
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('source',type=Path);p.add_argument('out',type=Path)
    a=p.parse_args();cook(a.source,a.out)
