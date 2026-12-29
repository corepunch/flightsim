#!/usr/bin/env python3
"""Bake tiny original metric architectural materials from deterministic code.
No external source image, copied ornament, or texture per building instance.
"""
from pathlib import Path
from PIL import Image, ImageDraw
import math, random

N=256
OUT=Path(__file__).resolve().parents[1]/'textures'

def noise(seed,grid):
    rng=random.Random(seed); a=[[rng.uniform(-1,1) for _ in range(grid)] for _ in range(grid)]
    def at(x,y):
        u=x*grid/N;v=y*grid/N;i,j=int(u),int(v);f,g=u-i,v-j
        f=f*f*(3-2*f);g=g*g*(3-2*g)
        return (a[j%grid][i%grid]*(1-f)+a[j%grid][(i+1)%grid]*f)*(1-g)+(a[(j+1)%grid][i%grid]*(1-f)+a[(j+1)%grid][(i+1)%grid]*f)*g
    return at

def clamp(x): return int(max(0,min(255,round(x))))

def ashlar():
    grain=noise(710,32);weather=noise(771,5);micro=noise(851,64);rng=random.Random(921)
    blocks=[[rng.uniform(-6,6) for _ in range(2)] for _ in range(4)]
    data=[]
    for y in range(N):
        row=y//64;py=y%64
        for x in range(N):
            sx=(x+(row%2)*64)%N;col=sx//128;px=sx%128
            d=min(px,127-px,py,63-py)
            if d<1.6: base=(163,155,140);detail=grain(x,y)*4
            else:
                base=(208,198,181);detail=blocks[row][col]+grain(x,y)*3.2+weather(x,y)*7+micro(x,y)*1.5
                if d<4: detail+=(-8 if px<4 or py<4 else 6)*(4-d)/2.4
            data.append(tuple(clamp(c+detail) for c in base))
    img=Image.new('RGB',(N,N));img.putdata(data);return img

def stained_glass():
    grain=noise(176,32);waves=noise(521,8);rng=random.Random(681)
    colors=[(75,123,150),(100,87,136),(153,94,83),(156,133,81),(60,110,110),(118,138,169),(171,126,70),(101,103,145)]
    cells=[[rng.choice(colors) for _ in range(8)] for _ in range(8)]
    data=[]
    for y in range(N):
        for x in range(N):
            u=(x+y)%N;v=(x-y)%N;i,j=u//32,v//32
            d=min(u%32,31-u%32,v%32,31-v%32)
            if d<1.8: base=(35,36,39); detail=grain(x,y)*2
            else: base=cells[i][j];detail=grain(x,y)*9+waves(x,y)*13+(4 if d<4 else 0)
            data.append(tuple(clamp(c+detail) for c in base))
    img=Image.new('RGB',(N,N));img.putdata(data);return img

def clock_face():
    # Original non-logo architectural clock dial. The face is directly fitted
    # within the crown wall; shaded stone outside the circle matches ashlar.
    # The unanimated ornamental dial is intentionally not a game-time UI.
    image=Image.new('RGB',(N,N));grain=noise(810,42);weather=noise(811,6);pixels=image.load()
    for y in range(N):
        for x in range(N):
            value=grain(x,y)*3+weather(x,y)*7
            pixels[x,y]=tuple(clamp(c+value) for c in (208,198,181))
    d=ImageDraw.Draw(image);center=(127.5,127.5)
    for radius,color in [(114,(105,86,57)),(110,(175,146,91)),(104,(183,165,129)),(100,(220,208,177))]:
        d.ellipse((center[0]-radius,center[1]-radius,center[0]+radius,center[1]+radius),fill=color)
    for i in range(60):
        a=(i/60)*math.tau-math.pi/2;inner=82 if i%5==0 else 93
        d.line([(center[0]+inner*math.cos(a),center[1]+inner*math.sin(a)),(center[0]+97*math.cos(a),center[1]+97*math.sin(a))],fill=(83,65,41),width=4 if i%5==0 else 2)
    # Roman quarter-hours, drawn as vector strokes independent of a platform font.
    letters={'I':[[(0,0),(0,14)]],'V':[[(-4,0),(0,14),(4,0)]],'X':[[(-4,0),(4,14)],[(-4,14),(4,0)]]}
    for text,at in [('XII',(128,63)),('III',(194,121)),('VI',(128,181)),('IX',(62,121))]:
        x,y=at
        for i,c in enumerate(text):
            for path in letters[c]:d.line([(x+(i-(len(text)-1)*.5)*9+u,y+v)for u,v in path],fill=(91,70,44),width=3)
    for deg,length,width in [(300,51,7),(60,72,5)]:
        a=math.radians(deg-90);d.line((center[0],center[1],center[0]+math.cos(a)*length,center[1]+math.sin(a)*length),fill=(83,62,38),width=width)
    d.ellipse((121,121,134,134),fill=(96,70,39));return image


if __name__=='__main__':
    for name,painter in [('landmark-ashlar',ashlar),('landmark-stained-glass',stained_glass),('landmark-clock',clock_face)]:
        painter().save(OUT/(name+'.jpg'),quality=92,subsampling=0,optimize=False)
