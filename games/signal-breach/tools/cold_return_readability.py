"""Read the staged Cold Return lightmap without launching the game."""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path

from PIL import Image

from andromeda_wip import LOCAL, STUDY

MIN_AREA=2.0
BRIGHT_LIGHT=2.0


def chart_pixels(atlas, chart):
    # Older charts end at texel centres. New ones span texel edges, except
    # for single-sample axes. Neither layout includes the extruded gutters.
    u,v,U,V=chart
    if not (0<=u<=U<=1 and 0<=v<=V<=1):
        raise ValueError(f"Invalid lightmap chart {chart}")
    x,y,X,Y=[round(c*n,6) for c,n in zip(chart,atlas.size*2)]
    bounds=(int(x),int(y),math.ceil(X),math.ceil(Y))
    if bounds[0]>=bounds[2] or bounds[1]>=bounds[3]:
        raise ValueError(f"Empty lightmap chart {chart}")
    return atlas.crop(bounds)


def read(stage):
    level=json.loads((stage/"cold-return.json").read_text())
    bake=level["radiosity"]
    if bake["version"]!=1 or not level["art"] or len(bake["charts"])!=len(level["art"]):
        raise ValueError("Invalid radiosity version or chart count")
    scale=bake.get("range",1)
    if not math.isfinite(scale) or scale<=0:
        raise ValueError("Invalid lightmap range")
    with Image.open(stage/bake["atlas"]) as atlas:
        if list(atlas.size)!=bake["size"] or atlas.mode!="RGB":
            raise ValueError(f"Unexpected atlas dimensions or mode: {atlas.size} {atlas.mode}")
        return level,atlas.copy()


def floor(row):
    return row[1]=="deckTrim" or (row[0].startswith("andromeda-floor/") and row[1]=="box" and row[6]==0)


def band(level,row):
    x,_,z,X,_,Z=row[2:8]
    for j,(L,F,R,N) in enumerate(level["deck"]):
        if L<=x<X<=R and F<=z<Z<=N: return j
    raise ValueError(f"Floor outside deck: {row}")


def luminance(rgb):
    r,g,b=rgb
    return .2126*r+.7152*g+.0722*b


def measure(stage,threshold):
    """Preserve the original dark floor report in linear atlas bytes."""
    level,atlas=read(stage)
    groups=defaultdict(lambda:[0.,0.,0.])
    for i,art in enumerate(level["art"]):
        if not floor(art): continue
        x,_,z,X,_,Z=art[2:8]
        pixels=chart_pixels(atlas,level["radiosity"]["charts"][i][2])
        ls=[luminance(p) for p in pixels.getdata()]
        texel_area=(X-x)*(Z-z)/len(ls)
        for key in (art[0],str(band(level,art))):
            row=groups[key]
            row[0]+=texel_area*len(ls)
            row[1]+=texel_area*sum(t<threshold for t in ls)
            row[2]+=texel_area*sum(ls)
    return {key:{"area":round(area,1),"darkPercent":round(100*dark/area,1),"mean":round(mean/area,1)}
            for key,(area,dark,mean) in groups.items()}


def exposed_samples(row,pixels,boxes,drums,scale):
    # Top-down approximation. Ignore buried layers such as a casing beneath
    # its lid, and deck samples underneath a machine or pressure vessel.
    x,_,z,X,y,Z=row[2:8]
    covers=[b for b in boxes if b[4]>y and b[0]<X and b[3]>x and b[2]<Z and b[5]>z]
    cylinders=[d for d in drums if d[3]>y and x-d[4]<d[0]<X+d[4] and z-d[4]<d[2]<Z+d[4]]
    area=(X-x)*(Z-z)/(pixels.width*pixels.height)
    for k,rgb in enumerate(pixels.getdata()):
        j,i=divmod(k,pixels.width)
        px=x+(i+.5)*(X-x)/pixels.width
        pz=z+(j+.5)*(Z-z)/pixels.height
        if any(a<=px<=A and b<=pz<=B for a,_,b,A,_,B in covers): continue
        if any((px-a)**2+(pz-b)**2<=r*r for a,_,b,_,r in cylinders): continue
        yield luminance(rgb)*scale/255,area,min(rgb)==255


def metrics(samples):
    area=sum(a for _,a,_ in samples)
    # Tiny fittings and isolated highlights are poor evidence of a washout.
    if area<MIN_AREA or len(samples)<4: return None
    samples.sort()
    def percentile(fraction):
        total=0
        for value,a,_ in samples:
            total+=a
            if total>=area*fraction: return value
    low,high=percentile(.1),percentile(.9)
    bright=sum(a for v,a,_ in samples if v>=BRIGHT_LIGHT)/area
    clipped=sum(a for _,a,white in samples if white)/area
    reasons=[]
    if clipped>=.10: reasons.append("white clipping")
    if bright>=.60: reasons.append("overlit")
    if low>=.9 and high<=1.2*low: reasons.append("flat")
    return dict(area=round(area,2),p10=round(low,2),p90=round(high,2),
                brightPercent=round(100*bright,1),whitePercent=round(100*clipped,1),issues=reasons)


def verify(stage):
    level,atlas=read(stage)
    bake=level["radiosity"]
    rows=level["art"]
    boxes=[r[2:8] for r in rows if r[1] in ("box","fit","deckTrim")]
    drums=[r[2:] for r in rows if r[1]=="drum"]
    bays=defaultdict(list)
    results=[]
    for i,row in enumerate(rows):
        material,shape=row[:2]
        if shape not in ("box","fit","deckTrim") or material.startswith(("lights/","andromeda-lamp/")):
            continue
        if len(bake["charts"][i])!=6: raise ValueError(f"Expected six face charts for art[{i}]")
        x,_,z,X,y,Z=row[2:8]
        if not floor(row) and (X-x)*(Z-z)<MIN_AREA: continue
        pixels=chart_pixels(atlas,bake["charts"][i][2])
        samples=list(exposed_samples(row,pixels,boxes,drums,bake.get("range",1)))
        if floor(row): bays[band(level,row)].extend(samples)
        stats=metrics(samples)
        if stats:
            results.append(dict(art=i,material=material,at=[round(c,2) for c in ((x+X)/2,y,(z+Z)/2)],**stats))
    for j,samples in sorted(bays.items()):
        stats=metrics(samples)
        if stats: results.append(dict(bay=j,bounds=[round(c,2) for c in level["deck"][j]],**stats))
    if not results: raise ValueError("No measurable exposed surfaces")
    return results


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("stage",type=Path,nargs="?",default=LOCAL/STUDY)
    cli.add_argument("--threshold",type=float,default=25,help="Dark threshold in linear atlas bytes 0–255")
    cli.add_argument("--verify",action="store_true",help="Check exposed tops and floor bays for washed-out light")
    cli.add_argument("--json",action="store_true",help="Include every measured surface in the verification report")
    args=cli.parse_args()
    try:
        if not args.verify:
            print(json.dumps(measure(args.stage,args.threshold),indent=2))
            return 0
        results=verify(args.stage)
    except (OSError,ValueError,KeyError,IndexError,TypeError) as error:
        cli.error(str(error))
    flagged=[r for r in results if r["issues"]]
    flagged.sort(key=lambda r:(r["whitePercent"],r["brightPercent"],r["area"]),reverse=True)
    if args.json:
        print(json.dumps(results,indent=2))
    else:
        print(f"{len(flagged)} of {len(results)} surfaces and bays flagged")
        for r in flagged:
            label=(f"art[{r['art']}] {r['material']} at {r['at']}" if "art" in r
                   else f"deck[{r['bay']}] {r['bounds']}")
            print(f"{label}  {', '.join(r['issues'])}  {r['area']} m²  "
                  f"P10–90 {r['p10']}–{r['p90']}  bright {r['brightPercent']}%  white {r['whitePercent']}%")
    return int(bool(flagged))


if __name__=="__main__":
    raise SystemExit(main())
