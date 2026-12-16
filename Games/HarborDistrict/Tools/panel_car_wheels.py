"""Draw the ten shared wheel faces at 4x, then filter to a 128 px disc."""
import math
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFilter

SIZE=128
AA=4
CENTER=SIZE*AA/2


def polar(angle,r,offset=0):
    c,s=math.cos(angle),math.sin(angle)
    return (CENTER+AA*(r*c-offset*s),CENTER+AA*(r*s+offset*c))


def wheel(index):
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
        vents(12,44,6)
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

    if index!=6:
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
    return face.resize((SIZE,SIZE),Image.Resampling.LANCZOS)


def cook(directory):
    directory.mkdir(parents=True,exist_ok=True)
    for i in range(10):
        wheel(i).save(directory/f"{i}.png")


if __name__=="__main__":
    cook(Path(__file__).resolve().parents[1]/"Data/Vehicles/Shared/Wheels")
