"""Driftline wardrobe study: cut real attributed material photos with original vector pattern pieces.
Not a generator of substitute material images. Every coloured panel samples real fitted cloth,
leather or steel; graphic stitches/fascia, equipment patches and pattern geometry are original."""
from pathlib import Path
from PIL import Image,ImageOps,ImageFilter
from io import BytesIO
from zipfile import ZipFile, ZipInfo, ZIP_STORED
from xml.sax.saxutils import escape
import json,base64,ctypes as ct,hashlib,struct,subprocess,shutil,os,tempfile
import numpy as np

here=Path(__file__).resolve().parent
proj=Path(os.environ.get('CREW_SOURCE_ROOT',here.parent/'h47-package-audit-main')).resolve()
people=proj/'games/harbor-district/data/people'; out=Path(os.environ.get('CREW_OUTPUT',here/'suits')).resolve();out.mkdir(parents=True,exist_ok=True)
sources={
 'canvas':proj/'games/harbor-district/data/coast/canvas.jpg',
 'hide':proj/'games/harbor-district/tools/vehicles/vehicle-source/panel-materials/leather.jpg',
 'alloy':proj/'plugins/buildings/textures/metal_plate_02.jpg'}

styles={
 'player':('Meridian pilot', '#4b6982','#c57750','#384650','#a8b7b3','#e5ad71'),
 'street':('Apron mechanic','#aa6447','#436062','#333d3e','#d1c5a5','#f6ca83'),
 'woman':('Life-support engineer','#3e817e','#d1cdb3','#214c55','#c58152','#e5e6ca'),
 'hoodie':('Thermal systems tech','#394354','#8e9fbb','#252b36','#73708c','#ec9573'),
 'local':('Freeport factor','#a69c89','#773f46','#37363c','#435e5f','#c4a773')}
colors=None;chunks=None
def add(s):chunks.append(s)
def shape(d,f='b',outline='seam',width=1.1,stitch=False):
 fill=f'url(#{f})' if f!='none' else 'none'; st='none' if outline is None else colors.get(outline,outline)
 add(f'<path d="{d}" fill="{fill}" stroke="{st}" stroke-width="{width}" stroke-linejoin="round" stroke-linecap="round"/>')
 if stitch:add(f'<path d="{d}" fill="none" stroke="{colors["thread"]}" stroke-width=".55" stroke-dasharray="1.8 2.8" opacity=".8"/>')
def line(d,ink='thread',w=1,opacity=1,dash=''):
 ca=colors.get(ink,ink);add(f'<path d="{d}" fill="none" stroke="{ca}" stroke-width="{w}" opacity="{opacity}" stroke-linecap="round" stroke-linejoin="round" stroke-dasharray="{dash}"/>')
def part(d,f,st=True):shape(d,f,'seam',1.8,st)
def group(dx=0,dy=0,transform=''):
 add(f'<g transform="translate({dx},{dy}) {transform}">')
def end():add('</g>')
def dot(x,y,r,ink='light'):
 add(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{colors.get(ink,ink)}"/>')
def label(x,y,t,col='thread',size=7):
 add(f'<text x="{x}" y="{y}" font-family="DejaVu Sans" font-size="{size}" font-weight="bold" letter-spacing=".7" fill="{colors[col]}">{escape(t)}</text>')
def zipline(d):
 line(d,'seam',4);line(d,'light',1.3,1,'1.45 1.65')
def buckle(x,y,s=1):
 group(x,y,f'scale({s})');shape('M-6 -6 L5 -6 8 -3 8 4 5 7 -6 7 -9 4 -9 -3Z','alloy','seam',1.65);part('M-5 -3H4V3H-5Z','dark',False);line('M-2 -3V3','light',1.4);end()
def pocket(x,y,w,h,ang=0):
 group(x,y,f'rotate({ang})');part(f'M0 0 L{w} 0 {w-2} {h-4} {w-7} {h} 4 {h} 1 {h-3}Z','b');shape(f'M0 0 L{w} 0 {w-3} 7 {w*.45} 10 1 7Z','dark','seam',1.2,True);dot(w*.48,5,1.3);end()
def cpatch(x,y,kind,sz=1):
 group(x,y,f'scale({sz})');part('M-13 -9 L8 -9 13 -4 13 8 6 13 -8 12 -14 5Z','dark',False)
 if kind==0:line('M-8 5L0 -4 7 5M-4 5L0 1 4 5','light',2)
 elif kind==1:line('M-8 5L-2 -2 0 0 6 -6M-6 7L-1 2 0 4 8 -4','light',1.7)
 elif kind==2:line('M-9 1H-4L-1 -5 2 7 5 -1 9 -1','light',1.7)
 elif kind==3:line('M-7 6L-1 -5 5 6ZM-1 -2V2','light',1.5)
 else:line('M-9 0L-1 -6 9 0 -1 7ZM-1 -6V7','light',1.5)
 end()
def yoke(front,role):
 if role==0:
  part('M45 -2H190L198 21 180 53 154 66 138 43 118 45 100 67 72 56 56 28Z' if front else 'M44 -2H210L194 30 180 49 146 64H112L76 49 58 31Z','accent')
  if front:
   part('M91 15L112 23 99 70 88 143 84 164 72 161 76 129 82 66Z','dark');part('M163 15L147 22 161 69 171 142 175 164 187 159 181 128 173 64Z','dark')
   for p in (87,168):buckle(p,89,.85)
   zipline('M129 34V171L122 192V249');cpatch(155,76,0,.7);pocket(101,102,24,32,-4)
   part('M101 153L159 151 166 171 150 178 105 177 94 166Z','trim');buckle(130,166,1.2)
  else:
   part('M85 42L111 54 107 88 127 119 146 87 144 54 170 42 160 101 136 135 137 167 119 168 119 135 94 102Z','dark')
   part('M110 71L143 71 148 81 143 95 112 94 107 84Z','trim');line('M115 82H140','seam',2);line('M114 87H139','seam',2)
 elif role==1:
  # Flame-resistant coveralls over a cotton undershirt; straps physically meet apron front/back.
  part('M77 62L91 61 98 72 161 70 169 56 184 57 178 112 186 172 179 247 72 249 67 169 80 114Z','accent')
  part('M77 -3H94L95 39 91 72 78 72 81 36Z','dark');part('M158 -3H177L173 34 182 67 167 71 157 39Z','dark')
  if front:
   buckle(87,65);buckle(174,65);pocket(99,99,48,31,-3);pocket(154,104,21,35,3)
   line('M108 90L142 87','light',1.8);cpatch(149,85,1,.65)
   part('M70 166Q125 177 184 163L184 177Q124 188 70 179Z','dark');buckle(129,175,.9)
  else:
   part('M77 9L86 0 167 107 158 115Z','dark');part('M160 4L174 12 96 114 87 106Z','dark')
   part('M110 116L146 115 148 130 109 132Z','trim');label(114,126,'DCK',size=6)
 elif role==2:
  part('M48 -2H205L188 33 170 47 143 58 111 85 80 125 64 122 67 91 82 69 119 38 66 29Z' if front else 'M48 -2H207L194 30 166 46 132 61 89 46 62 32Z','accent')
  if front:
   zipline('M151 22Q146 44 131 53L96 85 77 119V230');part('M146 84L170 79 174 106 156 112 144 99Z','trim');cpatch(158,95,2,.72)
   pocket(100,144,32,28,-6);line('M66 159Q108 153 126 145','light',1.5)
  else:
   part('M102 57L153 56 167 71 162 106 147 116 116 116 99 100Z','dark');part('M111 67H152L155 76 151 91H111Z','trim')
   for y in (75,81,87):line(f'M118 {y}H146','seam',2)
 elif role==3:
  part('M45 -2H209L193 34 171 49 146 60 128 82 106 62 78 48 59 32Z','dark')
  if front:
   part('M79 16Q97 30 136 60L175 97 169 111 125 78 71 34Z','trim');buckle(150,83,.86)
   zipline('M130 57L116 98 113 190 118 251');part('M138 101L172 108 176 129 167 147 143 142 133 127Z','dark')
   cpatch(155,123,3,.78);pocket(76,150,30,39,7);line('M143 158L171 168','light',2)
  else:
   part('M76 22L182 103 179 119 165 118 70 40Z','trim')
   part('M91 67L109 64 125 87 147 64 165 66 156 109 130 132 105 113Z','accent')
   part('M109 110H149L145 126H113Z','dark');line('M115 116H141','light',2)
 else:
  # Compact collar, asymmetric cut and narrow contrast lapel, not a harness or apron.
  part('M54 -2H204L187 23 165 47 140 77 118 51 84 39 65 23Z','dark')
  if front:
   part('M79 -1L105 -1 131 32 156 3 174 2 167 26 143 56 109 101 86 135 76 129 89 97 118 53Z','accent')
   line('M145 58L101 120 90 177 90 247','seam',2);line('M147 58L105 122 94 178 94 248','thread',.9)
   cpatch(162,75,4,.79);pocket(139,121,37,23,-7)
   for x,y in [(124,99),(113,122),(102,147)]:dot(x,y,2,'light')
  else:
   part('M62 15Q110 33 127 45Q149 32 194 16L180 39 129 66 74 40Z','accent')
   line('M130 71V222','thread',.8,.7);part('M109 70H148L141 79H115Z','trim',False)
def lower(front,role):
 # Authored outside-in leg logic, each repeat occupies a separate real leg chart.
 for i in [0,1]:
  group(0 if i==0 else 256,0,'' if i==0 else 'scale(-1,1)')
  if role==0:
   part('M4 23L24 27 35 65 26 97 8 111 3 103Z','dark');part('M43 125L83 123 99 140 94 158 79 182 48 180 31 154Z' if front else 'M30 116L95 117 88 135 74 143 47 140Z','dark' if front else 'dark')
   if front:line('M43 145L54 153 82 151 90 143','seam',2);line('M46 156L57 163 78 161 86 154','seam',1.6)
  elif role==1:
   part('M7 39L25 33 45 56 41 92 32 106 5 103Z','dark')
   if front:pocket(20,59,32,34,4)
   part('M18 127Q57 112 100 126L104 150 87 173 55 180 21 164Z' if front else 'M27 8L96 6 94 39 61 50 26 37Z','accent')
   if front:line('M25 145Q59 138 94 145','thread',1,1,'3 2')
  elif role==2:
   part('M3 8L23 10 31 58 21 91 22 151 10 193 4 194Z','accent');part('M41 122L85 122 96 145 79 162 47 158 35 140Z','dark',False)
   if front:line('M47 140H81','trim',1.7);line('M48 146H78','trim',1)
  elif role==3:
   part('M0 39L27 36 42 65 31 91 10 102 2 90Z','trim');part('M26 114L80 108 101 131 93 161 66 178 42 169 24 144Z' if front else 'M30 116L93 121 88 143 54 157 32 144Z','accent' if front else 'dark')
   if front:line('M39 132L80 126 88 136M40 143L82 140M42 157L80 151','dark',2)
  else:
   part('M3 15L17 14 29 85 20 154 9 233 4 236 12 143 15 86Z','accent');line('M47 28Q61 65 58 112L63 211','thread',.7,.6)
   if not front:pocket(30,13,59,28,-3)
  end()
def systems(front,role):
 # Underarm landings, compatible seam colours on the front and back edges. 
 for side in range(2):
  group(0 if side==0 else 256,0, '' if side==0 else 'scale(-1,1)')
  if role in (0,3):
   part('M0 71L16 63 29 72 33 98 23 115 7 111 0 102Z','accent' if role==0 else 'trim');part('M0 158L19 152 33 168 30 197 14 209 0 198Z','dark')
   if front and side==1:cpatch(17,89,role,.7)
  elif role in (1,2):
   part('M0 53L19 49 39 62 37 83 21 96 0 92Z','dark' if role==1 else 'accent')
   if front and side==1:cpatch(16,71,role,.61)
  else:
   part('M0 15L25 15 36 34 22 52 0 52Z','accent');line('M0 219L27 211','light',1.2)
  end()
def tile(idx,palette,material,sz=240):
 # Recolour CC0 pigment, do not synthesize weave grain or metal wear.
 im=Image.open(sources[material]).convert('RGB');im=ImageOps.fit(im,(sz,sz),method=Image.Resampling.LANCZOS)
 v=np.array(im,dtype=float);lum=v@np.array([.2126,.7152,.0722]);p10,p90=np.percentile(lum,(5,95));shade=(lum-np.median(lum))/max(24,p90-p10)
 tint=np.array(tuple(int(palette[i:i+2],16) for i in (1,3,5)));amp=.31 if material!='alloy' else .5
 if material=='canvas':
  # Remove the beach-check's broad printed dye, preserving *measured* yarn relief/irregularity.
  flat=np.array(Image.fromarray(np.uint8(lum)).filter(ImageFilter.GaussianBlur(radius=4.5)),float); shade=(lum-flat)/max(10,np.percentile(np.abs(lum-flat),92))*.57
 tex=np.clip(tint[None,None,:]*(1+np.clip(shade,-.95,1.2)[:,:,None]*amp),0,255).astype('uint8')
 data=BytesIO();Image.fromarray(tex).save(data,'JPEG',quality=96,subsampling=0)
 return base64.b64encode(data.getvalue()).decode()
def svg(k,role):
 global chunks,colors
 title,base,accent,dark,trim,light=styles[k];colors={'seam':'#1c292f','thread':'#b6b8ab','light':light,'trim':trim,'dark':dark}
 chunks=[];add('<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="1024" height="1024" viewBox="0 0 512 512"><defs>')
 for id,col,mat,repeat in [('b',base,'canvas',35),('accent',accent,'canvas',42),('dark',dark,'hide',46),('trim',trim,'hide',56),('alloy','#9caaaf','alloy',37)]:
  img=tile(id,col,mat,200);add(f'<pattern id="{id}" patternUnits="userSpaceOnUse" width="{repeat}" height="{repeat}"><image width="{repeat}" height="{repeat}" xlink:href="data:image/jpeg;base64,{img}"/></pattern>')
 add('<clipPath id="sq"><rect width="256" height="256"/></clipPath></defs><rect width="512" height="512" fill="url(#b)"/>')
 for i,fr in enumerate((True,False)):
  group(i*256);add('<g clip-path="url(#sq)">');yoke(fr,role);systems(fr,role);end();end();group(i*256,256);add('<g clip-path="url(#sq)">');lower(fr,role);end();end()
 add('</svg>');return ''.join(chunks).encode()
def rasterize(data,path):
 executable=shutil.which("rsvg-convert")
 if executable:
  subprocess.run([executable,"-w","1024","-h","1024","-o",str(path)],input=data,check=True)
  return
 r=ct.CDLL('librsvg-2.so.2');c=ct.CDLL('libcairo.so.2');g=ct.CDLL('libgobject-2.0.so.0')
 P=ct.c_void_p
 def fun(lib,name,args,ret):
  f=getattr(lib,name);f.argtypes=args;f.restype=ret;return f
 handle=fun(r,'rsvg_handle_new_from_data',[P,ct.c_size_t,P],P)(data,len(data),None);assert handle
 surface=fun(c,'cairo_image_surface_create',[ct.c_int,ct.c_int,ct.c_int],P)(0,1024,1024)
 ctx=fun(c,'cairo_create',[P],P)(surface);assert fun(r,'rsvg_handle_render_cairo',[P,P],ct.c_int)(handle,ctx)
 assert not fun(c,'cairo_surface_write_to_png',[P,ct.c_char_p],ct.c_int)(surface,str(path).encode())
 fun(c,'cairo_destroy',[P],None)(ctx);fun(c,'cairo_surface_destroy',[P],None)(surface);fun(g,'g_object_unref',[P],None)(handle)
def package(k,role):
 d=out/k;d.mkdir(exist_ok=True);data=svg(k,role);(d/'pattern.svg').write_bytes(data);rasterize(data,d/'pattern.png')
 art=Image.open(d/'pattern.png').convert('RGB')
 orig=people/f'{k}.usdz'
 with ZipFile(orig) as z:base=Image.open(BytesIO(z.read('Body.jpg'))).convert('RGB')
 im=base.copy();scale=im.width//512
 for j,top in enumerate((0,168)):
  rect=(4*scale,(top+4)*scale,508*scale,(top+164)*scale); crop=base.crop(rect).convert('L'); ar=art.crop((0,j*512,1024,(j+1)*512)).resize(crop.size,Image.Resampling.LANCZOS)
  # Transfer subdued broad folds from the exact shaped, approved original diffuse.
  # Exclude old logos, paisley, numeric badges and high-frequency civilian weave.
  smooth=np.array(crop.filter(ImageFilter.GaussianBlur(radius=6*scale)),float)
  wide=np.array(crop.filter(ImageFilter.GaussianBlur(radius=32*scale)),float)
  fold=np.clip((smooth+30)/(wide+30),.81,1.18);arr=np.clip(np.array(ar,float)*fold[:,:,None],0,255).astype('uint8')
  pad=4*scale;im.paste(Image.fromarray(np.pad(arr,((pad,pad),(pad,pad),(0,0)),mode='edge')),(0,top*scale))
 assert np.array_equal(np.array(base)[336*scale:],np.array(im)[336*scale:]);im.save(d/'Body.png',optimize=True)
 # Preserve original coefficients in every untouched region. Never decode/reencode face,
 # skin or footwear simply to add a jacket. Lossless PNG is a larger local fallback only.
 helper=shutil.which('jpegtran') or os.environ.get('CREW_JPEGTRAN');target=d/f'{k}.usdz'
 with ZipFile(orig) as z:mesh=z.read('Actor.usdc');old=z.read('Body.jpg')
 result=None; src=Image.open(BytesIO(old))
 from PIL import JpegImagePlugin
 tmp=BytesIO();im.crop((0,0,im.width,336*scale)).save(tmp,'JPEG',qtables=src.quantization,subsampling=JpegImagePlugin.get_sampling(src))
 with tempfile.TemporaryDirectory() as temp:
  t=Path(temp); (t/'base.jpg').write_bytes(old);(t/'patch.jpg').write_bytes(tmp.getvalue())
  if helper:
   subprocess.run([helper,'-copy','none','-optimize','-drop','+0+0',str(t/'patch.jpg'),'-outfile',str(t/'new.jpg'),str(t/'base.jpg')],check=True)
   result=(t/'new.jpg').read_bytes()
  else:
   try:import jpeglib
   except ImportError:pass
   else:
    base_dct=jpeglib.read_dct(str(t/'base.jpg'));patch_dct=jpeglib.read_dct(str(t/'patch.jpg'))
    assert np.array_equal(base_dct.qt,patch_dct.qt)
    for name in ('Y','Cb','Cr'):
     target_c=getattr(base_dct,name);patch_c=getattr(patch_dct,name)
     assert target_c.shape[1:]==patch_c.shape[1:];target_c[:len(patch_c)]=patch_c
    base_dct.write_dct(str(t/'new.jpg'));result=(t/'new.jpg').read_bytes()
 if result is not None:
  verify=np.array(Image.open(BytesIO(result)).convert('RGB'))
  assert np.array_equal(np.array(base)[336*scale:], verify[336*scale:]),'protected pixels changed'
  (d/'Body.jpg').write_bytes(result)
  with target.open('wb') as stream, ZipFile(stream,'w') as archive:
   for name,raw in [('Actor.usdc',mesh),('Body.jpg',result)]:
    zi=ZipInfo(name);zi.compress_type=ZIP_STORED;pad=(-(stream.tell()+30+len(name)))%64
    if 0<pad<4:pad+=64
    if pad:zi.extra=struct.pack('<HH',0x1986,pad-4)+bytes(pad-4)
    archive.writestr(zi,raw)
 else:
  from pxr import Usd,Sdf,UsdUtils
  p=Usd.Stage.Open(str(orig));oldlayer=Sdf.Layer.FindOrOpen(str(d/'Actor.usdc')) if (d/'Actor.usdc').exists() else None
  layer=oldlayer or Sdf.Layer.CreateNew(str(d/'Actor.usdc'));layer.TransferContent(p.GetRootLayer())
  st=Usd.Stage.Open(layer);sh=st.GetPrimAtPath('/Actor/Clothing/Atlas');sh.GetAttribute('inputs:file').Set(Sdf.AssetPath('Body.png'));layer.Save()
  assert UsdUtils.CreateNewUsdzPackage(Sdf.AssetPath(str(d/'Actor.usdc')),str(target));assert Usd.Stage.Open(str(target))
 print(k,styles[k][0], 'bytes',target.stat().st_size,flush=True)
if __name__=='__main__':
 for i,k in enumerate(styles):package(k,i)
