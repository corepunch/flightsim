"""Author textile/metal/sole pattern chart; remap only the three formerly constant footwear UV swatches. No control point, foot contact or skin change."""
from pathlib import Path
from PIL import Image,ImageFilter
from io import BytesIO
from zipfile import ZipFile
import numpy as np
import os,tempfile,shutil,subprocess,base64,json
from importlib.util import spec_from_file_location,module_from_spec
p=Path(__file__).with_name('suits.py');p=p if p.exists() else Path(__file__).with_name('cook.py');spec=spec_from_file_location('crew_tailoring',p);m=module_from_spec(spec);spec.loader.exec_module(m)
# The chart is a wrap of the upper: centre = instep, x edges = medial/lateral welt, bottom = toe; sole sidewall and tread occupy new dedicated ribbons.
GEAR={'player':('maglock','#293e46','#52636a','#ce8d61'),'street':('rigger','#583c30','#756453','#d6ac6a'),'woman':('seal','#27514b','#54726d','#dce5cd'),'hoodie':('maglock','#35404f','#5b6275','#afa9c7'),'local':('rigger','#463e37','#736351','#a69075')}
def chart(k):
 style,base,soft,accent=GEAR[k];out=['<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1024" height="1024" viewBox="0 0 144 176" preserveAspectRatio="none"><defs>'];
 for key,col,mat in [('hide',base,'hide'),('cuff',soft,'hide'),('metal','#777f81','alloy'),('sole','#353b3a','hide')]:
  out.append(f'<pattern id="{key}" patternUnits="userSpaceOnUse" width="93" height="107"><image width="93" height="107" preserveAspectRatio="none" xlink:href="data:image/jpeg;base64,{m.tile(key,col,mat,192)}"/></pattern>')
 out+=['</defs><rect width="144" height="176" fill="url(#hide)"/>'];add=out.append
 def patch(d,fill,st='#212925',w=1.5):add(f'<path d="{d}" fill="{fill}" stroke="{st}" stroke-width="{w}" stroke-linejoin="round"/>')
 def stitch(d):add(f'<path d="{d}" fill="none" stroke="{accent}" opacity=".55" stroke-width=".8" stroke-dasharray="2 2"/>')
 # Heel, heel-counter and toe toe-cap wrap continuously around both sides, edges meet welt.
 patch('M-3 -3H147V25L112 30 88 16 53 16 30 29 -3 25Z','url(#cuff)');patch('M-2 86Q24 91 40 112Q68 124 105 111L146 87V146H-2Z','url(#cuff)');stitch('M-2 89Q24 94 40 115Q70 126 107 114L146 90');patch('M-4 114Q23 100 48 124Q73 133 105 122L148 103V146H-4Z','url(#sole)');
 if style=='maglock':
  # Three closed magnetic fastener bands, brushed catches at the lateral ends.
  for y in (31,56,80):
   patch(f'M13 {y+5}L40 {y-2}Q75 {y-8}112 {y-2}L131 {y+3} 128 {y+11}Q76 {y-1}17 {y+14}Z','url(#cuff)');patch(f'M104 {y-3}h16l4 4-5 8h-17l2-4h10l2-4h-12Z','url(#metal)');stitch(f'M24 {y+8}Q62 {y-2}98 {y}')
 elif style=='rigger':
  # Carried work-boot design: toe bumper, one diagonal reinforced instep strap and offset twin catches.
  patch('M6 38L34 26 132 64 136 80 114 89 9 50Z','url(#cuff)');patch('M97 57L114 61 119 70 115 79 98 76 94 68Z','url(#metal)');patch('M100 62L111 65 113 70 108 73 100 70Z','url(#hide)');stitch('M19 41L88 66');patch('M4 78L23 73 40 84 54 100 37 108Z','url(#cuff)');patch('M104 85L137 72 140 85 105 106 86 109Z','url(#cuff)')
 else:
  # Medical sealed gusset and wipe-clean collar, in place of the sneaker's civilian laces.
  patch('M42 14Q68 10 92 14L110 77 91 103 58 110 34 85Z','url(#cuff)');patch('M61 20Q67 15 74 18L91 81 83 92 75 82Z','url(#hide)');stitch('M66 23L82 81');patch('M29 36H53L57 43 48 49 29 47Z','url(#metal)');patch('M29 66H54L58 72 49 78 28 76Z','url(#metal)')
 # sidewall strip (y=144..159) and underside strip (160..176); tile patterns are authored on the actual material photographs.
 add('<rect x="0" y="144" width="144" height="32" fill="url(#sole)"/>');add('<path d="M0 148H144 M0 157H144" fill="none" stroke="#606764" stroke-width="1.1"/>');
 for x in range(-4,148,19):patch(f'M{x} 160l8 6 -4 3 -8-6Z M{x+8} 175l6-6 4 3 -4 4Z','#252c2c','#414947',.6)
 add('</svg>');return ''.join(out).encode()
def foot_uv(p,u):
 u=u.copy();x=u[:,0]*512;y=(1-u[:,1])*512;sole=(y>480)&(x>=368);idx=np.rint((x[sole]-392)/48).astype(int);q=p[sole];ab=abs(q[:,0]);left=q[:,0]>0;t=np.clip((q[:,2]+.073)/.285,0,1);length=5+134*t;across=np.clip((ab-.094)/.124,0,1);h=np.clip(q[:,1]/.06,0,1);u[sole,0]=(368+length)/512;u[sole,1]=1-(336+np.where(idx==2,161+13*across,145+12*h))/512;return u
def bake(k,p):
 root=p/k;ori=Image.open(root/'Body.jpg').convert('RGB');scale=ori.width//512;raw=chart(k);(root/'boots.svg').write_bytes(raw);m.rasterize(raw,root/'boots.png');im=Image.open(root/'boots.png').convert('RGB').resize((144*scale,176*scale),Image.Resampling.LANCZOS);old=(root/'Body.jpg').read_bytes();src=Image.open(BytesIO(old));from PIL import JpegImagePlugin
 with tempfile.TemporaryDirectory() as work:
  t=Path(work);(t/'old.jpg').write_bytes(old);im.save(t/'boot.jpg','JPEG',qtables=src.quantization,subsampling=JpegImagePlugin.get_sampling(src));helper=shutil.which('jpegtran') or os.environ.get('CREW_JPEGTRAN');
  if helper:subprocess.run([helper,'-copy','none','-optimize','-drop',f'+{368*scale}+{336*scale}',str(t/'boot.jpg'),'-outfile',str(t/'new.jpg'),str(t/'old.jpg')],check=True)
  else:
   import jpeglib;a=jpeglib.read_dct(str(t/'old.jpg'));b=jpeglib.read_dct(str(t/'boot.jpg'))
   for channel in ('Y','Cb','Cr'):
    A=getattr(a,channel);B=getattr(b,channel);A[-B.shape[0]:,-B.shape[1]:]=B
   a.write_dct(str(t/'new.jpg'))
  after=(t/'new.jpg').read_bytes();restore=np.array(Image.open(BytesIO(after)));base=np.array(src);assert np.array_equal(restore[:336*scale],base[:336*scale]);assert np.array_equal(restore[336*scale:,:368*scale],base[336*scale:,:368*scale]);(root/'Body.jpg').write_bytes(after)
if __name__=='__main__':
 root=Path(os.environ.get('CREW_PHOTOS',Path(__file__).parent/'suits'))
 for k in GEAR:bake(k,root)
