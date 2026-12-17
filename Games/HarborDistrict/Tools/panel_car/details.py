"""Bake the articulated side in vehicle metres, shared by both sides and LODs."""
from collections import Counter
from PIL import Image, ImageDraw

from .layout import section


def door_edges(parts):
    # Cancel internal edges across material boundaries, including glass.
    # Mirrors and equipment are appended after the shell.
    edges=Counter()
    for part in parts:
        pos=part["positions"]
        points=list(zip(pos[::3],pos[1::3],pos[2::3]))
        for panel in part.get("panels",()):
            if not panel["name"].endswith("Left"):
                continue
            end=min(panel["end"],part.get("shellIndexCount",0))
            indices=part["indices"][panel["start"]:end]
            for i,j,k in zip(indices[::3],indices[1::3],indices[2::3]):
                for a,b in ((i,j),(j,k),(k,i)):
                    edges[panel["name"],tuple(sorted((points[a],points[b])))]+=1
    return sorted({edge for (_,edge),count in edges.items() if count==1})


def side_map(style,parts,path):
    edges=door_edges(parts)
    points=[p for edge in edges for p in edge]
    # Fit the door area tightly. A 155 mm pull covers about 36 texels.
    left=min(p[2] for p in points)-.035
    top=max(p[1] for p in points)+.035
    width=max(p[2] for p in points)+.035-left
    height=top-min(p[1] for p in points)+.035
    w,h=512,256
    scale=4
    image=Image.new("RGB",(w*scale,h*scale))
    draw=ImageDraw.Draw(image)
    sx,sy=w*scale/width,h*scale/height

    def pixel(p):
        return (round((p[2]-left)*sx),round((top-p[1])*sy))
    # Red shades the paint, green adds a highlight, blue masks bare metal.
    # A fine lip catches light under the recessed cut.
    stroke=max(3,round(style.door_gap*sx))
    for offset,color,size in ((stroke,(0,65,0),stroke),(0,(238,0,0),stroke)):
        for edge in edges:
            xy=[(u,v+offset) for u,v in map(pixel,edge)]
            draw.line(xy,color,width=size)

    for cut in style.cuts[1:]:
        station=style.station(style.longitudinal(cut)-.135)
        center=style.fit((0,section(station)[1]-.078,station))
        x,y=pixel(center)
        def inset(half,a,b,r,color):
            draw.rounded_rectangle((x-half*sx,y+a*sy,x+half*sx,y+b*sy),
                                   radius=r*sy,fill=color)
        inset(.097,-.026,.041,.028,(0,88,0))
        inset(.096,-.029,.035,.026,(184,0,0))
        inset(.085,-.022,.028,.017,(243,0,0))
        inset(.078,-.020,.009,.005,(0,54,255))
        inset(.078,-.020,-.003,.005,(0,192,255))
        inset(.075,-.020,-.014,.003,(0,249,255))
        inset(.071,.005,.009,.002,(0,159,255))
    image.resize((w,h),Image.Resampling.LANCZOS).save(path)
    return dict(file=path.name,rect=[left,top,width,height])


def window_trim(path):
    # The first texels are plain rubber for liners and dash. Gaskets
    # run across the bright reveal into the dark inner glass channel.
    colors=[(49,55,59)]*8+[(25,29,33)]*3+[(169,181,194)]*2+[(243,246,251)]*7
    colors+=[(176,188,196)]*4+[(64,72,79)]*2+[(20,25,30)]*6
    image=Image.new("RGB",(32,4))
    image.putdata(colors*4)
    path.parent.mkdir(parents=True,exist_ok=True)
    image.save(path)
