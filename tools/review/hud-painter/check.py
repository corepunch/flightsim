#!/usr/bin/env python3
"""Donor-free native comparison. Fail closed if reference HUD itself is missing."""
import argparse, os, platform, subprocess, tempfile
from pathlib import Path
from array import array
from math import hypot
HERE=Path(__file__).resolve().parent
SRC=HERE.parents[2]/"sources/render/hud-painter"
W,H=800,448

def run(*a,env=None):subprocess.run(list(map(str,a)),check=True,env=env)
def compare(root):
    data={name:(root/f"{name}.bgra").read_bytes() for name in ("world","legacy","direct")}
    assert all(len(v)==W*H*4 for v in data.values())
    for ext,bpp in (("depth",4),("stencil",1)):
        ds=[(root/f"{name}.{ext}").read_bytes() for name in data]
        assert len(ds[0])==W*H*bpp and ds[0]==ds[1]==ds[2],f"{ext} mutated"
        if ext=="stencil":assert set(ds[0])=={93},"invalid stencil reference"
        else:assert all(abs(v-.37)<1e-6 for v in array("f",ds[0])),"invalid depth reference"
    world,legacy,direct=data.values()
    counts={"legacy":[0]*3,"direct":[0]*3};glyph=[set(),set()];inside=[set(),set()]
    n_diff=0; absdiff=0; outside=0
    worst_probes={}
    for y in range(H):
        yy=(H-y-.5)/2
        for x in range(W):
            xx=(x+.5)/2;i=4*(W*y+x)
            rad=hypot(xx-68,yy-62);marker=48<=xx<=88 and 52<=yy<=72;flash=160<=xx<=200 and 36<=yy<=60;text=198<=xx<=370 and 178<=yy<=213
            allowed=rad<=39 or flash or text
            for j,(k,d) in enumerate((("legacy",legacy),("direct",direct))):
                b,g,r,a=d[i:i+4]
                if not allowed and d[i:i+4]!=world[i:i+4]:outside+=1
                if r>200 and g<45 and b<45 and rad<36 and not marker:counts[k][0]+=1
                if flash and max(abs(d[i+c]-world[i+c]) for c in range(3))>40:counts[k][1]+=1
                if text and r>180 and g>180 and b<100:glyph[j].add(y*W+x);counts[k][2]+=1
                if rad<=39 and not marker and r>180 and g<80 and b<80:inside[j].add(y*W+x)
            if marker and abs(xx-68)>14 and abs(yy-62)>6:
                # Deep in the four corners, ensure real 2D texture/upright layout.
                dx,dy=xx>68,yy>62
                expect={(False,True):(0,0,255),(True,True):(0,255,255),(False,False):(255,0,255),(True,False):(255,255,0)}[dx,dy]
                for k,d in (("legacy",legacy),("direct",direct)):worst_probes[k]=max(worst_probes.get(k,0),max(abs(d[i+c]-expect[c]) for c in range(3)))
            if allowed:
                diff=sum(abs(legacy[i+c]-direct[i+c]) for c in range(4));absdiff+=diff;n_diff+=4
    for k,n in counts.items():assert n[0]>10000 and n[1]>2800 and n[2]>500,(k,"missing visible layer",n)
    assert outside==0,("non-HUD pixels changed",outside)
    assert max(worst_probes.values())<=5,("sprite orientation/color mismatch",worst_probes)
    overlap=lambda a,b:len(a&b)/len(a|b)
    def bounds(p):return (min(v%W for v in p),min(v//W for v in p),max(v%W for v in p),max(v//W for v in p))
    delta=max(((overlap(glyph[0],{v+dx+dy*W for v in glyph[1]}),dx,dy) for dx in range(-5,6) for dy in range(-6,7)),key=lambda t:t[0])
    print("Independent native captures: masks",counts,"circle overlap",round(overlap(*inside),4),"glyph pixel bounds",list(map(bounds,glyph)),"unadjusted glyph overlap",round(overlap(*glyph),4),"best diagnostic translation only",delta,"mean channel delta",round(absdiff/n_diff,3),flush=True)
    flash=lambda d:tuple(d[4*((H-96)*W+360):4*((H-96)*W+360)+4])
    print("Center of 50% flash, actual BGRA: world/legacy/direct",list(map(flash,(world,legacy,direct))),flush=True)
    assert overlap(*inside)>.98,("circle clip mismatch",overlap(*inside))
    assert overlap(*glyph)>.80,("glyph silhouettes differ",overlap(*glyph))
    assert absdiff/n_diff<6,("HUD color/alpha mismatch",absdiff/n_diff)
    print("Visible SpriteKit/direct masks:",counts,"glyph IoU",round(overlap(*glyph),3),"depth/stencil unchanged; outside HUD identical; mean active channel error",round(absdiff/n_diff,3))
if __name__=="__main__":
    p=argparse.ArgumentParser();p.add_argument("--out",type=Path);p.add_argument("--compare-only",type=Path);args=p.parse_args()
    if args.compare_only:compare(args.compare_only);raise SystemExit(0)
    with tempfile.TemporaryDirectory() as tmp:
        dst=Path(tmp);run("cc","-std=c11","-Wall","-Wextra","-Werror",SRC/"HUDList.c",HERE/"PacketTests.c","-o",dst/"packet");run(dst/"packet")
        if platform.system()!="Darwin":print("Native gate NOT RUN: Metal/SpriteKit unavailable.");raise SystemExit(0)
        out=args.out or dst;out.mkdir(parents=True,exist_ok=True)
        run("xcrun","-sdk","macosx","metal","-c",SRC/"HUDPainter.metal","-o",dst/"hud.air")
        run("xcrun","-sdk","macosx","metallib",dst/"hud.air","-o",dst/"hud.metallib")
        run("xcrun","clang","-fobjc-arc",SRC/"HUDList.c",SRC/"HUDPainter.m",SRC/"HUDGlyphPage.m",SRC/"HUDSceneSnapshot.m",HERE/"Witness.m","-framework","AppKit","-framework","Metal","-framework","SpriteKit","-framework","CoreText","-framework","CoreGraphics","-framework","Foundation","-o",dst/"witness")
        # Attribute viewport-dependent overhead without interpreting a fixture as game memory.
        # All values are the same device currentAllocatedSize after eight completed frames,
        # in independent processes, before allocating the readback staging buffers.
        for scale in (1,2,3):
            for mode in ("world","legacy","direct"):run(dst/"witness",mode,dst/"hud.metallib",out/mode,str(scale))
        for mode in ("world","legacy","direct"):run(dst/"witness",mode,dst/"hud.metallib",out/mode)
        compare(out)
