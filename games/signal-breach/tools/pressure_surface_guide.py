"""Write the flat guide for the Pressure Lock paint master, in source UV space."""
from pathlib import Path
from PIL import Image, ImageDraw

SIZE = (1536, 1024)
REGIONS = {
    "leaf": (0, 0, 576, 1024),
    "wall": (576, 0, 1536, 512),
    "deck": (576, 512, 1056, 1024),
    "pad": (1056, 512, 1536, 1024),
}


def guide():
    sheet=Image.new("RGB",SIZE,"#152030")
    d=ImageDraw.Draw(sheet)
    dark,iron,steel,pale="#101b2a","#2a3a50","#586f88","#97adbc"
    amber,cyan,orange="#ffbd4e","#82faff","#d86729"

    def plate(x,y,w,h,tint,cut=0):
        r,b=x+w-1,y+h-1
        d.polygon([(x+cut,y),(r-cut,y),(r,y+cut),(r,b-cut),
                   (r-cut,b),(x+cut,b),(x,b-cut),(x,y+cut)],tint)

    # One sliding leaf. Its black rubber seal meets its mirror at the left.
    plate(0,0,576,1024,iron)
    plate(0,0,31,1024,dark)
    plate(32,0,47,1024,steel)
    for y in (95,625):
        plate(39,y,29,304,dark,5)
        plate(46,y+13,15,278,amber,5)
    plate(82,12,470,1000,dark,22)
    for y in (23,533):
        plate(93,y,447,468,steel,38)
        plate(111,y+17,406,433,pale,39)
        plate(139,y+44,350,380,iron,36)
        plate(149,y+54,330,360,"#435a73",30)
    for y in (114,837):
        plate(283,y,167,71,dark,10)
        for j in range(5): plate(302,y+8+j*12,129,5,steel)
    plate(79,448,472,128,dark,24)
    plate(91,462,449,100,iron,19)
    for x in (154,268):
        d.line([(x,475),(x+48,512),(x,549)],orange,22)
    plate(443,478,54,68,steel,7)
    plate(450,488,39,47,cyan,5)
    # Complete wall bay including its side ribs and recessed service panel.
    plate(576,0,960,512,dark)
    plate(616,17,880,478,iron,22)
    plate(653,105,806,354,steel,25)
    plate(673,122,766,310,dark,25)
    plate(690,138,732,267,"#425369",23)
    plate(706,158,484,224,"#647b8d",20)
    plate(1210,158,184,224,dark,12)
    for j in range(9): plate(1228,174+j*23,148,11,steel)
    plate(751,32,628,52,dark,9)
    plate(801,46,523,20,cyan,7)
    for x in (587,1434):
        plate(x,0,92,512,steel,14)
        plate(x+8,26,76,460,pale,14)
        plate(x+25,119,42,274,dark,9)
        plate(x+36,164,20,176,amber,6)
        for y in (48,432): plate(x+2,y,88,32,orange,3)
    plate(796,439,535,42,dark,6)
    for j in range(12): plate(815+j*42,451,29,15,iron)
    # Both repeating surfaces end on a dark seam.
    for left,work in ((576,False),(1056,True)):
        plate(left,512,480,512,dark)
        for row in range(4):
            for col in range(2):
                x,y=left+col*240,512+row*128
                tint=("#465971","#4b6076") if not work else ("#526772","#5c707b")
                plate(x+2,y+2,236,124,tint[(row+col)%2],5)
                for dx in (11,228):
                    for dy in (11,116): d.ellipse((x+dx-2,y+dy-2,x+dx+2,y+dy+2),iron)
        if work:
            for x in (left+14,left+445):
                plate(x,512,21,512,iron)
                for i in range(8): plate(x+3,520+i*64,15,48,orange)
        x,y=left+296,512+(3 if work else 1)*128+61
        plate(x,y,120,51,dark,4)
        for j in range(4): plate(x+6,y+7+10*j,108,5,steel)
    return sheet


if __name__=="__main__":
    guide().save(Path(__file__).resolve().parents[1]/"art/PressureSurfacesUV.png")
