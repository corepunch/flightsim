"""Small original painted wall stencils; no dark panel or signboard behind them."""
from PIL import Image,ImageDraw
from make_cold_return_signs import lettering,width

FREIGHT_STENCILS={'A':('lock','AIRLOCK',(.60,.83,.88)),'C':('dispatch','MANIFEST',(.88,.81,.62)),
                  'H':('crane','TRANSFER',(.91,.76,.49)),'J':('tug','TUG / EXIT',(.67,.89,.76))}
def paint(directory, stencils=FREIGHT_STENCILS):
    directory.mkdir(parents=True,exist_ok=True)
    for name,label,rgb in stencils.values():
        image=Image.new('RGBA',(768,128))
        ink=tuple(round(c*255) for c in rgb)+(220,)
        draw=ImageDraw.Draw(image);scale=min(14.5,715/width(label))
        lettering(draw,label,(768-width(label)*scale)/2,(128-7*scale)/2,scale,ink,.88)
        image.resize((256,48),Image.Resampling.LANCZOS).save(directory/(name+'.png'),optimize=True)
