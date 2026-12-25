"""Fit the coach's photographed metal, trim and transit graphics to its UVs."""
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps

SIZE = (1024, 512)
SIDE = (4, 4, 1020, 204)
END = (4, 216, 208, 416)
ROOF = (220, 216, 1020, 396)
EQUIPMENT = (220, 408, 588, 508)
UNDERFRAME = (600, 408, 1020, 508)
# The finish covers the full lower body and the rolled upper shoulders.
SILL, TOP = .78, 3.34
HALF_WIDTH, HALF_LENGTH = 1.36, 7.18
DOOR_CENTERS = (-4.65, 0, 4.65)
DOOR_HALF = .73

FONT = Path("/System/Library/Fonts/Supplemental/Arial Narrow Bold.ttf")


def pixel(face,u,v):
    a,b,c,d = face
    return a+.5+u*(c-a-1),b+.5+v*(d-b-1)


def uv(face,u,v):
    x,y = pixel(face,min(1,max(0,u)),min(1,max(0,v)))
    return x/SIZE[0],y/SIZE[1]


def bake(photo,path):
    image = Image.new("RGB",SIZE,"#6e7477")
    # Desaturate a crop between the seams. Broad photo variation reads
    # through the fine ribs without repeating the source's large plates.
    grain = ImageOps.autocontrast(Image.open(photo).convert("L").crop((14,87,244,218)),cutoff=1)
    colors = ("#a2aaa8","#d2d7d1")
    metal = ImageOps.colorize(grain,*colors)

    def panel(face,texture):
        x,y,X,Y = face
        image.paste(texture.resize((X-x,Y-y),Image.Resampling.LANCZOS),(x,y))

    # Mirror the photo at alternating joins to avoid a hard vertical seam.
    long = Image.new("RGB",(metal.width*4,metal.height))
    for i in range(4):
        long.paste(metal if i%2==0 else ImageOps.mirror(metal),(i*metal.width,0))
    panel(SIDE,long)
    panel(END,metal)
    panel(ROOF,ImageOps.colorize(grain,"#62696a","#9a9f9b"))
    panel(EQUIPMENT,ImageOps.colorize(grain,"#353c41","#676e70"))
    panel(UNDERFRAME,ImageOps.colorize(grain,"#313638","#4a5254"))
    pen = ImageDraw.Draw(image)

    def side(z,y):
        return pixel(SIDE,.5+z/(2*HALF_LENGTH),(TOP-y)/(TOP-SILL))

    def end(x,y):
        return pixel(END,.5+x/(2*HALF_WIDTH),(TOP-y)/(TOP-SILL))

    def box(project,x0,y0,x1,y1,fill,outline=None,width=1):
        a,b = project(x0,y0),project(x1,y1)
        pen.rectangle((min(a[0],b[0]),min(a[1],b[1]),max(a[0],b[0]),max(a[1],b[1])),
                      fill=fill,outline=outline,width=width)

    def stripe(project,span):
        box(project,-span,1.77,span,1.96,"#294b5f")
        box(project,-span,1.94,span,1.99,"#416f7e")
        box(project,-span,1.72,span,1.77,"#d4b377")
        box(project,-span,.78,span,.92,"#525b5b")
        box(project,-span,2.88,span,2.93,"#778381")

    stripe(side,HALF_LENGTH)
    stripe(end,HALF_WIDTH)
    # Lit and shaded edges imply the pressed siding below the belt line.
    # Door leaves stay smooth. Keep their outlines registered to the glass.
    spans = [(-HALF_LENGTH,DOOR_CENTERS[0]-DOOR_HALF),
             (DOOR_CENTERS[0]+DOOR_HALF,-DOOR_HALF),
             (DOOR_HALF,DOOR_CENTERS[-1]-DOOR_HALF),
             (DOOR_CENTERS[-1]+DOOR_HALF,HALF_LENGTH)]
    for a,b in spans:
        for i in range(10):
            y = .96+i*.071
            box(side,a,y,b,y+.021,"#666e70")
            box(side,a,y+.021,b,y+.048,"#b2b9b6")
        for z in (a+.09,b-.09):
            for i in range(9):
                x,y = side(z,.96+i*.076)
                pen.ellipse((x-1,y-1,x+1,y+1),fill="#8d9390")
    for z in DOOR_CENTERS:
        box(side,z-DOOR_HALF,.91,z+DOOR_HALF,2.82,None,"#465052",2)
        box(side,z-.017,.91,z+.017,2.82,"#333c3e")
        box(side,z-.20,1.70,z-.09,1.88,"#414e51", "#a9b5b4")
        box(side,z+.09,1.70,z+.20,1.88,"#414e51", "#a9b5b4")
        box(side,z-DOOR_HALF,.87,z+DOOR_HALF,.92,"#d3b06b")

    def label(point,value,size,color,anchor="mm"):
        pen.text(point,value,font=ImageFont.truetype(str(FONT),size),fill=color,anchor=anchor)

    for z in (-3.46,3.46):
        label(side(z,1.864),"LAKEFRONT TRANSIT",11,"#eef1df")
    for z in (-6.39,6.39):
        label(side(z,1.86),"018",11,"#edeedf")
    for z in (-5.85,5.85):
        box(side,z-.18,1.22,z+.18,1.48,"#858d8a","#4a5456")

    # The cab ends share a fitted lens and destination strip. Raised
    # windshield gaskets and the lower coupling are part of the mesh.
    box(end,-1.23,1.07,1.23,1.40,"#3d474c","#648074")
    for x in (-.87,.87):
        box(end,x-.18,1.11,x+.18,1.34,"#202a2d","#9baba9")
        box(end,x-.145,1.14,x+.025,1.31,"#def0e7")
        box(end,x+.057,1.14,x+.141,1.31,"#a34c3f")
        for i in range(3):
            box(end,x-.145,1.163+i*.036,x+.025,1.169+i*.036,"#b7c8bb")
    box(end,-.53,2.74,.53,2.91,"#222c2e","#606966")
    label(end(0,2.829),"LOOP",12,"#ffd17f")
    label(end(0,1.86),"018",12,"#e4e9e2")
    box(end,-.30,.93,.30,2.66,None,"#596365",2)
    box(end,.18,1.64,.24,1.78,"#303a3d")
    for x in (-.33,.33):
        a,b = end(x-.09,2.54),end(x+.09,2.64)
        pen.rounded_rectangle((a[0],b[1],b[0],a[1]),radius=2,fill="#9a473e",outline="#414c50")

    x,y,X,Y = ROOF
    for j in range(1,8):
        line = y+(Y-y)*j/8
        pen.line((x,line,X-1,line),fill="#697372",width=2)
    x,y,X,Y = EQUIPMENT
    for j in range(y+7,Y-5,6):
        pen.line((x+4,j,X-5,j),fill="#282f32",width=2)
        pen.line((x+4,j+2,X-5,j+2),fill="#839093",width=1)

    x,y,X,Y = UNDERFRAME
    for i in range(1,13):
        beam = x+i*(X-x)/13
        pen.rectangle((beam-2,y+5,beam+2,Y-6),fill="#262d31")
        pen.line((beam+2,y+5,beam+2,Y-6),fill="#606b6e")
    for j in (20,24,76,80):
        pen.line((x+4,y+j,X-5,y+j),fill="#222b2e",width=3)
        pen.line((x+4,y+j+1,X-5,y+j+1),fill="#626967")
    for f in (.30,.61):
        a = x+f*(X-x)
        pen.rectangle((a,y+34,a+37,Y-34),fill="#293235",outline="#7a807a")
        for g in (a+4,a+33):
            for h in (y+38,Y-38):
                pen.ellipse((g-1,h-1,g+1,h+1),fill="#9a9985")

    # Four-pixel gutters keep the stripes and logos out of adjacent islands.
    for x,y,X,Y in (SIDE,END,ROOF,EQUIPMENT,UNDERFRAME):
        image.paste(image.crop((x,y,x+1,Y)).resize((4,Y-y)),(x-4,y))
        image.paste(image.crop((X-1,y,X,Y)).resize((4,Y-y)),(X,y))
        image.paste(image.crop((x-4,y,X+4,y+1)).resize((X-x+8,4)),(x-4,y-4))
        image.paste(image.crop((x-4,Y-1,X+4,Y)).resize((X-x+8,4)),(x-4,Y))
    # The source chart is 1024 x 512; keep its authoritative normalized UVs
    # and full vertical siding/rib/door calibration. Cook horizontal density
    # to the runtime 512 cap rather than splitting the mesh at page seams.
    image.resize((512,512),Image.Resampling.LANCZOS).save(path,optimize=True)
