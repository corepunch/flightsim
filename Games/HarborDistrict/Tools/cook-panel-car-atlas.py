#!/usr/bin/env python3
"""Pack the sedan’s photo materials and front and rear fascias."""
from argparse import ArgumentParser
from pathlib import Path
from PIL import Image, ImageDraw, ImageEnhance, ImageFilter, ImageFont, ImageOps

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

def front_trim():
    """One half, from the badge centre to the indicator around the corner."""
    trim=Image.new("RGB",(248,40),"#171d25")
    draw=ImageDraw.Draw(trim)
    # Dark fins behind brushed horizontal bars and a recessed centre emblem.
    draw.rounded_rectangle((-94,1,94,38),radius=5,fill="#0b1017",outline="#94a1ab",width=2)
    for x in range(5,92,6):
        draw.line((x,4,x,35),fill="#323941")
    for y in (8,15,22,29):
        draw.rectangle((0,y,91,y+2),fill="#505967")
        draw.line((0,y,91,y),fill="#c2cbd0")
    draw.polygon([(0,9),(12,17),(12,21),(0,31)],fill="#161f2b",outline="#dde4e5")
    draw.line((0,15,7,19,0,24),fill="#b1bac1",width=2)

    # Paired sealed beams. Each reflector has a dark upper rim, a bright
    # lower bowl and vertical fluting in the glass in front of it.
    for left,right,amber in ((97,141,False),(143,193,False),(195,246,True)):
        draw.rounded_rectangle((left,2,right,37),radius=4,outline="#8a979f",fill="#373e44")
        for y in range(5,35):
            for x in range(left+3,right-2):
                u=(2*x-left-right)/(right-left-5)
                v=(y-19.5)/15
                r=(u*u+v*v)**.5
                light=177+45*v+59*max(0,1-r*1.6)-68*max(0,r-.77)
                light+=(20,4,-21,-4)[x%4]+(12 if y in (7,17,26,32) else 0)
                color=(1.34,.73,.19) if amber else (.94,.99,1.04)
                trim.putpixel((x,y),tuple(min(255,round(light*c)) for c in color))
        draw.line((left+4,5,right-4,5),fill="#ffd378" if amber else "#f2fbff")
    return trim

def rear_trim():
    """Both banks of stop and reverse lenses share a single recessed plate."""
    image=Image.new("RGB",(248,40),"#111319")
    draw=ImageDraw.Draw(image)
    for top in (2,21):
        for left,right in ((2,34),(35,65),(66,97)):
            clear=top==21 and left==35
            draw.rounded_rectangle((left,top,right,top+16),radius=2,
                                   fill="#51484a" if clear else "#560915")
            for y in range(1,16):
                for x in range(left+1,right):
                    # Fluted lens over a brighter central reflector.
                    u=(2*x-left-right)/(right-left)
                    gain=(1-.26*u*u-.26*((y-9)/8)**2)
                    gain*=(.92,1.08,1,.96)[x%4]*(1,.93,1.05)[y%3]
                    color=(212,214,204) if clear else (208,16,30)
                    image.putpixel((x,top+y),tuple(round(c*gain) for c in color))
            draw.line((left+2,top+2,right-2,top+2),fill="#edece5" if clear else "#d44a49")
    draw.line((1,19,98,19),fill="#d0d5d6")
    draw.line((1,20,98,20),fill="#666778")
    image.paste(ImageOps.mirror(image.crop((0,0,100,40))),(148,0))
    draw.rounded_rectangle((100,4,147,35),radius=3,fill="#414447",outline="#070b0e")
    draw.rounded_rectangle((102,6,145,33),radius=2,fill="#e1e2d5",outline="#8b9b9d")
    draw.rectangle((103,7,144,11),fill="#30745d")
    draw.line((105,30,142,30),fill="#51917c")
    draw.text((124,20),"HBR 046",font=ImageFont.load_default(size=10),anchor="mm",fill="#1a2945")
    for x in (108,139):
        for y in (10,29):
            draw.rectangle((x,y,x+1,y+1),fill="#4b5051")
    return image


def place(atlas,tile,x,y):
    width,height=tile.size
    atlas.paste(tile,(x+GUTTER,y+GUTTER))
    for src,dst in ((0,x),(width-1,x+GUTTER+width)):
        strip=tile.crop((src,0,src+1,height))
        atlas.paste(strip.resize((GUTTER,height)),(dst,y+GUTTER))
    for src,dst in ((y+GUTTER,y),(y+GUTTER+height-1,y+GUTTER+height)):
        strip=atlas.crop((x,src,x+width+2*GUTTER,src+1))
        atlas.paste(strip.resize((width+2*GUTTER,GUTTER)),(x,dst))

def cook(source,output):
    def load(name):
        with Image.open(source/name) as image:
            return image.convert("RGB")
    metal=crop(load("blue_metal_plate.jpg"),.32,.16,.71,.60)
    fabric=crop(load("denim_fabric_05.jpg"),.12,.12,.88,.88)
    rubber=detail(fabric,(56,59,61),.065,.6)
    hide=load("leather.jpg")
    # Keep one stitched seam down each outside bolster.
    half=crop(hide,.10,0,.68,1).resize((60,120),Image.Resampling.LANCZOS)
    seats=Image.new("RGB",(CORE,CORE))
    seats.paste(half)
    seats.paste(ImageOps.mirror(half),(60,0))
    seats=ImageEnhance.Color(seats).enhance(.58)
    wheel_inner=detail(metal,(35,41,43),.09,.55)
    alloy=detail(metal,(175,181,182),.16,.5)
    atlas=Image.new("RGB",(4*SIZE,SIZE))
    place(atlas,rubber,0,0)
    place(atlas,seats,SIZE,0)
    place(atlas,front_trim(),2*SIZE,0)
    place(atlas,rear_trim(),2*SIZE,48)
    place(atlas,wheel_inner.resize((CORE,24),Image.Resampling.LANCZOS),2*SIZE,96)
    place(atlas,alloy.resize((CORE,24),Image.Resampling.LANCZOS),3*SIZE,96)
    output.parent.mkdir(parents=True,exist_ok=True)
    atlas.save(output,quality=92,subsampling=0,optimize=True)

if __name__=="__main__":
    cli=ArgumentParser(description=__doc__)
    cli.add_argument("cc0_photo_dir",type=Path)
    cli.add_argument("output_atlas",type=Path)
    args=cli.parse_args()
    cook(args.cc0_photo_dir,args.output_atlas)
