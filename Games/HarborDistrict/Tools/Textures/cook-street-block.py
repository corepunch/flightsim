#!/usr/bin/env python3
"""Cook street surfaces, fractures and marking masks from CC0 scans."""
import argparse, math
from hashlib import sha256
from pathlib import Path
from PIL import Image, ImageEnhance, ImageFilter, ImageOps

def surface(source,tint,contrast):
    rgb=Image.open(source).convert('RGB').resize((512,512),Image.Resampling.LANCZOS)
    g=ImageOps.grayscale(rgb)
    g=ImageEnhance.Contrast(g).enhance(contrast)
    return Image.blend(ImageOps.colorize(g,black=tint[0],white=tint[1]),rgb,.10)

def scan(source,name,digest,mode):
    path = source/name
    if sha256(path.read_bytes()).hexdigest() != digest:
        raise ValueError(f'Unexpected Poly Haven source: {name}')
    with Image.open(path) as image:
        return image.convert(mode).resize((256,256),Image.Resampling.LANCZOS)


def paving_stones(source):
    tile = scan(source,'concrete_pavement_diff_1k.jpg',
                '70d3ff969a7421c7ae057b5d16386d11f5e59c6740db643352e1039413f419c4','RGB')
    # Preserve the shallow joints when the scan is reduced to street scale.
    return ImageEnhance.Contrast(ImageEnhance.Color(tile).enhance(.5)).enhance(1.35)


def fractures(source):
    """Pack two scanned fissure patterns and the broken concrete shoulders."""
    concrete = scan(source,'cracked_concrete_ao.jpg',
                    '7cdcea592ec69129757c74549a20abdedd0a8ba7e2720e474d5376465477e274','L')
    tar = scan(source,'asphalt_02.jpg',
               '1aa5ce99f58a625c71d48cfc3e68b65ca85ccb00f39e045c0a928608a0ea25ed','L')
    # Separate deep cuts from the wider, chipped lip. Set the thresholds
    # after reduction so hairline splits survive filtering at street level.
    def cut(image, deep, shallow):
        return image.point(lambda x: (shallow-x)*255/(shallow-deep))

    return Image.merge('RGB', (cut(concrete,164,217),cut(tar,38,72),cut(concrete,199,237)))


def cook(source,out):
    out.mkdir(parents=True,exist_ok=True)
    paving_stones(source).save(out/'paving-stones.jpg',quality=92,optimize=True)
    fractures(source).save(out/'fractures.png',optimize=True)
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
    color=(218,216,197)
    for y in range(192):
        for x in range(192):
            intensity=grain.getpixel((x,y))
            # Flush road paint: mostly intact, with pinholes and scuffed ends.
            edge=min(x,191-x,y,191-y)
            alpha=max(0,min(250,int((intensity-26)*1.75+90),int(edge*72)))
            delta=(blurred.getpixel((x,y))-128)*.19
            stamp.putpixel((x,y),tuple(round(c+delta) for c in color)+(alpha,))
    stamp.save(out/'white.png',optimize=True)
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
