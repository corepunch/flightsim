"""Export the actual packed Harbor UV wireframe and named material regions."""
import argparse
from pathlib import Path

import numpy as np
from PIL import Image,ImageDraw

from character_art import make
from atlas import panels, SIZE
from mixamo_format import read_samples

NOTE={
    "face":"Back seam / profile / FRONT (eyes, lips) / profile / back seam",
    "coatFront":"Align the fastener, opening and raised collar with the mesh edges.",
    "coatBack":"Shoulders to hem. Align the side seams with the front.",
    "legFront":"Pair of legs split at the fly. Waist at top, cuffs at bottom.",
    "legBack":"Rear pair. Center seam between the two pockets.",
    "arm":"Shoulder to wrist. Seam under the arm.",
    "shoe":"Side view. Toe up, tongue left, rubber along the right edge.",
    "skin":"Neck, jaw at top.",
    "hand":"Back on left, palm on right. Last three fingers share a surface."
}


def guide(joints, output):
    output.mkdir(parents=True,exist_ok=True)
    for n in ("player","street","woman","local"):
        _,_,idx,uv,_,_=make(n,joints,None,with_texture=False)
        # Show the 512px atlas at double size so the smallest islands are legible.
        zoom=2
        w=1792
        image=Image.new("RGB",(w,1140),"#121d29")
        d=ImageDraw.Draw(image)
        d.text((24,20),f"HARBOR {n.upper()}  /  UV AUTHORING GUIDE  /  paint directly on the marked UV islands",
               fill="#dce8f0")
        for panel,(x,y,X,Y) in panels(n).items():
            x,y,X,Y=(v*zoom for v in (x,y,X,Y))
            box=(24+x,58+y,24+X,58+Y)
            d.rectangle(box,fill="#18333f",outline="#d9a24e",width=2)
            center=(x+X)//2+24
            d.line((center,58+y,center,58+Y),fill="#8d7e67",width=2)
            d.text((x+30,y+63),panel.upper(),fill="#ffe9a4")
        for a,b,c in idx.reshape(-1,3):
            coords=[(24+zoom*SIZE*uv[k,0],58+zoom*SIZE*(1-uv[k,1])) for k in (a,b,c,a)]
            d.line(coords,fill="#63aab5",width=1)
        notes=NOTE.copy()
        if n=="player":
            notes.update(face="Half head. Nape at left, ear in middle, nose at right.",
                         coatFront="Half front. Zip at left, side seam at right.",
                         coatBack="Half back. Spine at left, side seam at right.",
                         legFront="One leg. Fly to outseam, belt to cuff. Mirror for both legs.",
                         legBack="One leg. Pocket on the seat, knee at 54%, hem at bottom.",
                         skin="Half neck. Jaw at top.",
                         shoe="Half upper. Tongue at left, side at right. Separate rubber strip.")
        for i,(panel,note) in enumerate(notes.items()):
            d.text((1080,88+i*72),panel.upper(),fill="#ffe9a4")
            d.text((1080,105+i*72),note,fill="#dce8f0")
        d.text((1080,1010),"Preserve facial landmarks, padding, and the rear seam.",fill="#dce8f0")
        image.save(output/f"{n}-uv-guide.png")


if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("idle_bvh",type=Path)
    ap.add_argument("output",type=Path)
    args=ap.parse_args()
    points,_,_,_=read_samples(args.idle_bvh)
    joints={name:np.array((p[0],p[2],-p[1]))*.01 for name,p in points.items()}
    guide(joints,args.output)
