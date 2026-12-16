"""Additional mirrored lamp strips for the optional Harbor vehicle pack."""
from PIL import Image, ImageDraw

FACES=("touring","sport","city","utility","trail")


def lamps(face):
    image=Image.new("RGB",(248,40),"#11161b")
    draw=ImageDraw.Draw(image)
    # The UV fold at 79 percent is the edge of the fender.
    beams={"touring":[(98,143),(146,191)],"sport":[(115,192)],
           "city":[(126,185)],"utility":[(123,191)],"trail":[(126,185)]}[face]
    end=beams[0][0]-5
    if face=="trail":
        for x in range(10,end,23):
            draw.rounded_rectangle((x,2,x+14,37),6,fill="#020609",outline="#94a1a2",width=2)
            draw.line((x+4,7,x+4,33),fill="#333c40")
    elif face=="touring":
        draw.rounded_rectangle((-end,1,end,38),4,outline="#b2b7bb",width=2)
        for x in range(2,end-3,5):
            draw.line((x,4,x,35),fill="#8d979f")
        draw.line((0,19,end,19),fill="#b1bcc5",width=2)
    else:
        step={"sport":4,"city":7,"utility":11}[face]
        for x in range(3,end,9):
            draw.line((x,3,x,36),fill="#29333b")
        for y in range(3,37,step):
            draw.rectangle((0,y,end,y+step//3),fill="#434953")
            draw.line((0,y,end,y),fill="#9aafb9" if face=="utility" else "#606f76")
        draw.rounded_rectangle((-15,14,15,25),4,outline="#d4d7db",fill="#242f45")
        draw.line((0,19,9,19),fill="#c9d6d7",width=2)
    for left,right in beams+[(196,246)]:
        amber=left==196
        round_lens=face in ("trail","touring","city") and not amber
        for y in range(1,39):
            for x in range(left,right+1):
                u=(2*x-left-right)/(right-left)
                v=(y-19.5)/18.5
                d=(u*u+v*v)**.5 if round_lens else max(abs(u),abs(v))
                if d>1:
                    continue
                if d>.88:
                    value=166-60*v
                elif d>.78:
                    value=48
                else:
                    value=173+43*v+50*max(0,1-2*(u*u+v*v))
                    value+=(16,-8,-19,7)[x%4]+(10 if y%6==0 else 0)
                color=(1.34,.66,.12) if amber and d<=.88 else (.94,.99,1.04)
                image.putpixel((x,y),tuple(min(255,round(value*c)) for c in color))
    return image


def cook_fronts(path):
    atlas=Image.new("RGB",(256,256),"#11161b")
    for row,face in enumerate(FACES):
        atlas.paste(lamps(face),(4,4+48*row))
    atlas.save(path,quality=94,subsampling=0,optimize=True)
