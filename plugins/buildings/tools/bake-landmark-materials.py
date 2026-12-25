#!/usr/bin/env python3
"""Bake two tiny original metric architectural materials from deterministic code.
No external source image, copied ornament, or texture per building instance.
"""
from pathlib import Path
from PIL import Image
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

if __name__=='__main__':
    for name,painter in [('landmark-ashlar',ashlar),('landmark-stained-glass',stained_glass)]:
        painter().save(OUT/(name+'.jpg'),quality=92,subsampling=0,optimize=False)
