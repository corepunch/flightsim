"""Original wall-painted bold equipment wayfinding, no backing panel."""
from pathlib import Path
from PIL import Image,ImageDraw,ImageFont
ROOT=Path(__file__).resolve().parents[3]
SIGNS={'coolant':('WEST COOLANT',(182,236,245,255)), 'crown':('SENSOR CROWN',(204,238,244,255)),
       'telemetry':('TELEMETRY',(253,194,111,255)), 'recovery':('RECOVERY LOCK',(252,219,162,255))}


def make_signs(directory):
    directory=Path(directory);directory.mkdir(parents=True,exist_ok=True)
    font=ROOT/'resources/fonts/Oxanium-Bold.ttf'
    for key,(title,color) in SIGNS.items():
        image=Image.new('RGBA',(768,120),(0,0,0,0));draw=ImageDraw.Draw(image)
        size=86;face=ImageFont.truetype(str(font),size);w=draw.textlength(title,font=face)
        if w>720:face=ImageFont.truetype(str(font),max(1,int(size*720/w)))
        box=draw.textbbox((0,0),title,font=face);x=(image.width-(box[2]-box[0]))/2-box[0];y=(image.height-(box[3]-box[1]))/2-box[1]
        draw.text((x,y),title,font=face,fill=color)
        image.resize((384,60),Image.Resampling.LANCZOS).save(directory/(key+'.png'),optimize=True)
