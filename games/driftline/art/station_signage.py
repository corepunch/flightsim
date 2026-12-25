"""Driftline wayfinding: painted registration on an authored physical wall.
Coordinates are in local station metres, at the underlying surface (not the paint).
The renderer clips ink to actual wall triangles and reuses their lightmap UVs.
"""
from pathlib import Path
from math import pi
from functools import lru_cache
from PIL import Image, ImageDraw, ImageFont
FONT = Path(__file__).parent / "type/russo-one/RussoOne-Regular.ttf"
WRAPS = {"FLIGHT DECK": ("FLIGHT", "DECK")}

@lru_cache(maxsize=64)
def sign(label):
    """Off-white two-coat stencil ink, no backplate or glow. Cap height 96 texels."""
    lines=WRAPS.get(label,(label,))
    font=ImageFont.truetype(str(FONT),130)
    boxes=[font.getbbox(line) for line in lines]
    widths=[b[2]-b[0] for b in boxes]
    height=max(b[3]-b[1] for b in boxes)  # round glyphs overshoot the nominal cap
    leading=round(height*1.12)
    alpha=Image.new("L",(max(widths)+6,height+leading*(len(lines)-1)+6))
    draw=ImageDraw.Draw(alpha)
    for i,(line,b) in enumerate(zip(lines,boxes)):
        draw.text((3-b[0],3+i*leading-b[1]),line,font=font,fill=255)
    ink=Image.new("RGBA",alpha.size,(234,223,195,255))
    ink.putalpha(alpha)
    return ink

# label, X/Y/Z, outward cardinal quarter turn, height of the whole ink stamp.
# Two CONTAINMENT stencils correspond to the two distinct lab pressure doors.
MOUNTS = {
    'cinder': (
        ('CINDER YARD', 0, 4.35, 7.8008, 2, 0.7),
        ('EXCHANGE', -2.25, 2.55, 21.8008, 2, 0.38),
        ('CARGO', -8.1992, 3.55, 15, 3, 0.38),
        ('SHIPYARD', 12.8, 2.55, 10.2008, 0, 0.38),
        ('CONTRACTS', 7.8008, 3.55, 14.4, 3, 0.38),
        ('SECURITY', -7.8008, 3.55, 14.4, 1, 0.38),
        ('FURNACE FLOOR', -23.8008, 3.96, 22.41, 1, 0.56),
    ),
    'drift': (
        ('BAY 01', -22, 2.55, -47.8008, 0, 0.84),
        ('BAY 02', 22, 2.55, -47.8008, 0, 0.84),
        ('BAY 03', -35.8008, 2.55, -12.4, 1, 0.84),
        ('BAY 04', 35.8008, 2.55, -12.4, 3, 0.84),
        ('BAY 05', -35.8008, 2.55, 11.6, 1, 0.84),
        ('BAY 06', 35.8008, 2.55, 11.6, 3, 0.84),
        ('DRIFT STATION', 0, 4.8, 47.8008, 2, 0.7),
        ('EXCHANGE', -2.25, 2.55, 85.8008, 2, 0.38),
        ('CONTRACTS', 17.8008, 2.55, 72.4, 3, 0.38),
        ('SECURITY', -17.8008, 3.55, 72.4, 1, 0.38),
        ('CARGO', -4.1992, 3.55, 54, 3, 0.38),
        ('LOUNGE', 16.1992, 4.75, 54, 1, 0.38),
        ('SHIPYARD', 35.8008, 2.55, 36.4, 3, 0.38),
        ('CUSTOMS', -9.3, 2.65, 60.1992, 0, 0.56),
        ('DRIFT STATION', 25.8, 4.52, 75.8008, 2, 0.50),
        ('LOUNGE', 25.8, 3.72, 75.8008, 2, 0.38),
        ('PLANT', 0, 4.8, 106.8008, 2, 0.65),
    ),
    'freeport': (
        ('FREE PORT', 0, 4.35, 9.8008, 2, 0.7),
        ('EXCHANGE', -1.3, 2.55, 23.8008, 2, 0.38),
        ('CARGO', -10.1992, 3.55, 18, 3, 0.38),
        ('SHIPYARD', 21.8008, 2.55, 14.95, 3, 0.38),
        ('CONTRACTS', 9.8008, 3.55, 16.2, 3, 0.38),
        ('SECURITY', -9.8008, 3.55, 16.2, 1, 0.38),
        ('CREW MESS', -5.7, 3.8, 23.8008, 2, 0.56),
        ('GALLEY', 5.7, 3.8, 23.8008, 2, 0.56),
    ),
    'helix': (
        ('HELIX LAB', 0, 4.47, 9.8008, 2, 0.7),
        ('EXCHANGE', 0, 2.53, 23.8008, 2, 0.38),
        ('CARGO', -8.1992, 3.55, 17, 3, 0.38),
        ('SHIPYARD', 15.35, 2.55, 12.2008, 0, 0.38),
        ('CONTRACTS', 7.8008, 3.55, 16, 3, 0.38),
        ('SECURITY', -7.8008, 3.55, 16, 1, 0.38),
        ('CONTAINMENT', -4.6, 4.04, 23.8008, 2, 0.43),
        ('CONTAINMENT', 4.6, 4.04, 23.8008, 2, 0.43),
        ('INFIRMARY', -17.8008, 3.68, 19, 1, 0.56),
    ),
    'ship': (
        ('FLIGHT DECK', -2.98, 2.52, 15, 2, 1.06),
    ),
    'sluice': (
        ('SLUICE', 0, 4.35, 9.8008, 2, 0.7),
        ('EXCHANGE', -1.3, 2.55, 25.8008, 2, 0.38),
        ('CARGO', -10.1992, 3.55, 18, 3, 0.38),
        ('SHIPYARD', 21.8008, 2.55, 15, 3, 0.38),
        ('CONTRACTS', 9.8008, 3.55, 16.2, 3, 0.38),
        ('SECURITY', -9.8008, 3.55, 16.2, 1, 0.38),
        ('FILTER DECK', 0, 3.9, 25.8008, 2, 0.56),
        # Below the overhead process main in the actual operator view.
        ('WATER RECLAIM', 0, 3.09, 26.1992, 0, 0.49),
    ),
}
def mount(world,label,intended):
    options=[row for row in MOUNTS[world] if row[0]==label]
    if not options: raise ValueError(f"{world}: no wall for {label}")
    row=min(options,key=lambda r:sum((r[k+1]-intended[k])**2 for k in range(3)))
    # Fit the actual approved raster. FreeType/Pillow hinting can generate a
    # slightly different glyph bounding width on another cook machine;
    # normal geometry/lighting rebuilds must not resize existing wall ink.
    texture=Path(__file__).parent.parent/"textures"/("signs_"+label.lower().replace(" ","_")+".png")
    if texture.is_file():
        with Image.open(texture) as image:width,height=image.size
    else:
        width,height=sign(label).size
    return {"mesh":"WallInk","sign":label,"pos":list(row[1:4]),"yaw":round(row[4]*pi/2,7),
            "inkSize":[round(row[5]*width/height,4),row[5]]}
