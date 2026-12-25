"""Generate Signal Breach's original Cold Return sign faces with Pillow."""
from pathlib import Path
import math
import sys

from PIL import Image, ImageDraw

# Short straight strokes with clipped corners. No imported font or artwork.
G = {
    "A": [(0,7,0,2,2,0,3,0,5,2,5,7),(0,4,5,4)],
    "B": [(0,7,0,0,3.8,0,5,1.2,5,2.4,3.9,3.5,0,3.5),(3.9,3.5,5,4.6,5,5.8,3.8,7,0,7)],
    "C": [(5,0,1.2,0,0,1.2,0,5.8,1.2,7,5,7)],
    "D": [(0,0,3.4,0,5,1.6,5,5.4,3.4,7,0,7,0,0)],
    "E": [(5,0,0,0,0,7,5,7),(0,3.5,4.3,3.5)],
    "F": [(5,0,0,0,0,7),(0,3.5,4.3,3.5)],
    "H": [(0,0,0,7),(5,0,5,7),(0,3.5,5,3.5)],
    "I": [(0.8,0,4.2,0),(2.5,0,2.5,7),(0.8,7,4.2,7)],
    "K": [(0,0,0,7),(5,0,0,4.1),(2.2,2.7,5,7)],
    "L": [(0,0,0,7,5,7)],
    "M": [(0,7,0,0,0.6,0,2.5,3.1,4.4,0,5,0,5,7)],
    "N": [(0,7,0,0,0.5,0,4.5,7,5,7,5,0)],
    "O": [(1.2,0,3.8,0,5,1.2,5,5.8,3.8,7,1.2,7,0,5.8,0,1.2,1.2,0)],
    "P": [(0,7,0,0,3.8,0,5,1.2,5,2.8,3.8,4,0,4)],
    "R": [(0,7,0,0,3.8,0,5,1.2,5,2.8,3.8,4,0,4),(2.8,4,5,7)],
    "S": [(5,0,1.2,0,0,1.2,0,2.4,1.1,3.5,3.9,3.5,5,4.6,5,5.8,3.8,7,0,7)],
    "T": [(0,0,5,0),(2.5,0,2.5,7)],
    "U": [(0,0,0,5.8,1.2,7,3.8,7,5,5.8,5,0)],
    "X": [(0,0,5,7),(5,0,0,7)],
    "V": [(0,0,0,2.4,2.3,7,2.7,7,5,2.4,5,0)],
    "G": [(5,0,1.2,0,0,1.2,0,5.8,1.2,7,4.0,7,5,6.0,5,3.8,2.8,3.8)],
    "W": [(0,0,0.6,7,1.3,7,2.5,2.8,3.7,7,4.4,7,5,0)],
    "Y": [(0,0,2.5,3.9,5,0),(2.5,3.9,2.5,7)],
    "0": [(1.2,0,3.8,0,5,1.2,5,5.8,3.8,7,1.2,7,0,5.8,0,1.2,1.2,0),(0.4,5.8,4.6,1.2)],
    "1": [(0.8,1.6,2.5,0,2.5,7),(1,7,4.4,7)],
    "2": [(0,1.1,1.1,0,3.9,0,5,1.1,5,2.4,0,6.1,0,7,5,7)],
    "3": [(0,0,3.8,0,5,1.15,5,2.45,3.9,3.5,1.7,3.5),(3.9,3.5,5,4.55,5,5.85,3.8,7,0,7)],
    "4": [(0,0,0,4.7,5,4.7),(4.1,0,4.1,7)],
    "/": [(0.55,7,4.45,0)], "-": [(0.6,3.55,4.4,3.55)],
}

SIGNS = (
    ("airlock", "AIRLOCK", "A-01", "PRESSURE DOOR", (151,217,228), "up"),
    ("intake", "INTAKE / BYPASS", "B-02", "SERVICE ACCESS", (242,184,100), "right"),
    ("core", "THERMAL CORE", "C-03", "HIGH TEMP", (238,163,105), "up"),
    ("lift", "EXTRACTION / LIFT", "D-04", "RETURN DECK", (152,229,199), "up"),
)
BG=(15,24,30)
def width(text):
    return sum(3.55 if ch==" " else 6.35 for ch in text)-1.35

def lettering(draw, text, x, y, s, color, weight=0.78):
    for ch in text:
        if ch==" ":
            x+=3.55*s
            continue
        for line in G[ch]:
            pts=[(x+line[i]*s,y+line[i+1]*s) for i in range(0,len(line),2)]
            draw.line(pts, fill=color, width=max(1,round(s*weight)), joint="curve")
        x+=6.35*s
    return x

def create(label, code, sub, accent, direction):
    # Sign dimensions are independent of their world mounting. Work at 2x.
    w,h=1024,200
    im=Image.new("RGB",(w,h),BG)
    d=ImageDraw.Draw(im)
    d.rectangle((3,3,w-4,h-4),outline=(57,75,82),width=4)
    d.rectangle((10,10,26,h-11),fill=accent)
    d.line(((139,145),(974,145)), fill=(61,76,80), width=3)
    d.rectangle((33,27,118,119),outline=accent,width=3)
    if direction=="right":
        d.line([(48,73),(98,73),(77,52)], fill=accent, width=8)
        d.line([(98,73),(77,94)], fill=accent, width=8)
    else:
        d.line([(76,103),(76,46),(54,68)], fill=accent, width=8)
        d.line([(76,46),(98,68)], fill=accent, width=8)
    main_s=min(12.4, 658/width(label))
    assert main_s*7>=40 and 147+main_s*width(label)<820
    lettering(d,label,148,48+(11-main_s)*2,main_s,(225,240,240),1.0)
    d.line(((836,26),(836,124)), fill=(68,81,84), width=3)
    lettering(d,code,861,65,5.0,accent,0.96)
    lettering(d,sub,149,159,3.0,(171,186,188),0.84)
    for k in range(3):
        x=953+k*17
        d.polygon([(x,177),(x+8,177),(x+17,157),(x+9,157)],fill=accent)
    return im.resize((512,100), Image.Resampling.LANCZOS)

def main():
    directory=Path(sys.argv[1]) if len(sys.argv)>1 else Path(__file__).absolute().parents[1]/"environment/cold-return/signage"
    directory.mkdir(parents=True,exist_ok=True)
    for name,*args in SIGNS:
        create(*args).save(directory/(name+".png"),optimize=True)

if __name__=="__main__":
    main()
