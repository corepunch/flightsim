"""Draw ten complete 128 px wheel maps with a tread repeat in the corner."""
import math
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE=128
AA=4
CENTER=SIZE*AA/2


def polar(angle,r,offset=0):
    c,s=math.cos(angle),math.sin(angle)
    return (CENTER+AA*(r*c-offset*s),CENTER+AA*(r*s+offset*c))


def cover(index):
    # A height field gives every opening, bolt and spoke the same bevel.
    height=Image.new("L",(SIZE*AA,SIZE*AA),40)
    draw=ImageDraw.Draw(height)

    def disc(radius,value,at=(CENTER,CENTER)):
        x,y=at
        r=radius*AA
        draw.ellipse((x-r,y-r,x+r,y+r),fill=value)

    def angles(n):
        return [i*math.tau/n-math.pi/2 for i in range(n)]

    def blade(a,polygon,value):
        draw.polygon([polar(a,*point) for point in polygon],fill=value)

    def vents(count,radius,size):
        for a in angles(count):
            disc(size+1.4,102,polar(a,radius))
            disc(size,19,polar(a,radius))

    # Polished barrel with a shadowed inner step and recessed rotor.
    for r,value in ((64,133),(61,199),(58,110),(56,60),(53,18),(43,56),(40,49),(37,62),(34,46)):
        disc(r,value)
    if index==0:  # pressed steel
        disc(54,128)
        vents(8,44,6.6)
        disc(33,99)
    elif index==1:  # five broad cast spokes
        for a in angles(5):
            blade(a,[(9,-11),(55,-8),(55,8),(9,11)],161)
            blade(a,[(22,-6),(53,-4),(53,4),(22,6)],189)
    elif index==2:  # gold basket weave
        for a in angles(16):
            for d in (-1,1):
                blade(a,[(9,-3),(49,24*d-2),(49,24*d+2),(9,3)],155+14*d)
    elif index==3:  # capped turbine
        disc(55,150)
        for a in angles(20):
            blade(a,[(34,-2),(51,-7),(53,1),(34,3)],29)
        disc(32,191)
        disc(29,163)
    elif index==4:  # split six
        for a in angles(6):
            for d in (-1,1):
                blade(a,[(11,-5),(54,13*d-4),(54,13*d+4),(11,5)],180)
    elif index==5:  # slotted mag
        disc(55,172)
        for a in angles(5):
            slot=[(39+9*math.cos(t)-3*math.sin(t)**2,17*math.sin(t)) for t in angles(48)]
            blade(a,slot,24)
    elif index==6:  # deep steel dish with a chrome dog dish cap
        disc(53,91)
        vents(8,44,6.7)
        disc(34,161)
        disc(31,213)
        disc(26,158)
    elif index==7:  # radial fins
        for a in angles(18):
            blade(a,[(17,-2),(55,-5),(55,5),(17,2)],172)
            blade(a,[(18,0),(54,0),(54,3)],210)
        disc(27,128)
    elif index==8:  # eight triangular windows
        disc(54,112)
        for a in angles(8):
            blade(a,[(23,0),(47,-13),(49,0),(47,13)],18)
            disc(1.7,210,polar(a,56))
    else:  # four swept blades
        for a in angles(4):
            blade(a,[(12,-14),(51,-20),(55,4),(15,14)],177)
            blade(a,[(20,1),(52,-8),(52,-3)],75)

    if index not in (0,6):
        disc(21,109)
        for a in angles(6 if index in (4,8) else 5):
            disc(4.1,28,polar(a,15))
            disc(2.4,185,polar(a,15))
    for r,value in ((11,201),(9,64),(7,121)):
        disc(r,value)
    # Use a small directional bevel and a broader falloff for the dish.
    soft=height.filter(ImageFilter.GaussianBlur(AA*.72))
    shade=ImageChops.subtract(ImageChops.offset(soft,2,3),ImageChops.offset(soft,-2,-3),1,128)
    light=ImageChops.add(height,shade,1,-128)
    tint={2:(1.25,.93,.53),6:(1,.98,.93),8:(.75,.78,.81)}.get(index,(.98,1,1.03))
    face=Image.merge("RGB",[light.point(lambda v:round(v*k)) for k in tint])
    return face


def wheel(index):
    # 62 px from axle to tread. The recessed edge of the steel cover
    # lands at 62% of tire radius on both levels of detail.
    tire=Image.new("RGB",(SIZE*AA,SIZE*AA),(29,30,32))
    draw=ImageDraw.Draw(tire)
    def ring(r,value):
        lo,hi=round(CENTER-r*AA),round(CENTER+r*AA)-1
        draw.ellipse((lo,lo,hi,hi),fill=(value,value+1,value+3))
    # Moulded shoulder, smooth sidewall, twin ridges and a dark bead.
    for r,value in ((62,32),(60,35),(58,39),(57,33),(56,44),(55,37),
                    (53,41),(52,37),(50,36),(47,35),(44,33),(43,46),
                    (42,31),(41,19),(39,58),(38,164)):
        ring(r,value)
    for i in range(60):
        a=math.tau*i/60
        draw.line((polar(a,57),polar(a,61,1.3)),fill=(22,23,25),width=AA*2)
    diameter=74*AA
    mask=Image.new("L",(diameter,diameter))
    ImageDraw.Draw(mask).ellipse((0,0,diameter-1,diameter-1),fill=255)
    tire.paste(cover(index).resize(mask.size,Image.Resampling.LANCZOS),(27*AA,27*AA),mask)

    # Across the axle, then around the circumference. Each tread quad
    # covers the same repeat, with a gutter inside the unused corner.
    draw.rectangle((0,0,19*AA,19*AA),fill=(34,35,37))
    for x in (4,8,11,15):
        draw.line((x*AA,0,x*AA,19*AA),fill=(15,16,18),width=AA)
    for y in range(0,20,4):
        for a,b in ((1,4),(4,8),(11,15),(15,18)):
            draw.line((a*AA,y*AA,b*AA,(y+(1 if a<9 else -1))*AA),fill=(21,22,24),width=AA)
    return tire.resize((SIZE,SIZE),Image.Resampling.LANCZOS)


def cook(directory):
    directory.mkdir(parents=True,exist_ok=True)
    for i in range(10):
        wheel(i).save(directory/f"{i}.png")


if __name__=="__main__":
    cook(Path(__file__).resolve().parents[1]/"Data/Vehicles/Shared/Wheels")
