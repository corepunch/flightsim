"""Measure dark floor area in the staged radiosity atlas, without running the app."""
import argparse
from collections import defaultdict
import json
from pathlib import Path

from PIL import Image


def measure(stage,threshold):
    level=json.loads((stage/"cold-return.json").read_text())
    charts=level["radiosity"]["charts"]
    width,height=level["radiosity"]["size"]
    groups=defaultdict(lambda:[0.,0.,0.])
    with Image.open(stage/level["radiosity"]["atlas"]) as atlas:
        if atlas.size!=(width,height):
            raise ValueError(f"Unexpected atlas dimensions: {atlas.size}")
        for i,row in enumerate(level["art"]):
            material,shape,*bounds=row
            if not (shape=="deckTrim" or (material.startswith("andromeda-floor/") and shape=="box" and bounds[4]==0)):
                continue
            x,_,z,X,_,Z=bounds[:6]
            band=next(j for j,(L,F,R,N) in enumerate(level["deck"]) if L<=x<X<=R and F<=z<Z<=N)
            u,v,U,V=charts[i][2] # maximum-y face on an unrotated floor box
            pixels=list(atlas.crop((int(u*width),int(v*height),int(U*width)+1,int(V*height)+1)).getdata())
            ls=[.2126*r+.7152*g+.0722*b for r,g,b in pixels]
            texel_area=(X-x)*(Z-z)/len(ls)
            for key in (material,str(band)):
                row=groups[key]
                row[0]+=texel_area*len(ls)
                row[1]+=texel_area*sum(t<threshold for t in ls)
                row[2]+=texel_area*sum(ls)
    return {key:{"area":round(area,1),"darkPercent":round(100*dark/area,1),"mean":round(mean/area,1)}
            for key,(area,dark,mean) in groups.items()}


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("stage",type=Path)
    cli.add_argument("--threshold",type=float,default=25,help="Dark threshold in linear atlas bytes 0–255")
    args=cli.parse_args()
    print(json.dumps(measure(args.stage,args.threshold),indent=2))
