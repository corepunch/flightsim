"""Cook only the heavy beard/goatee/stubble UV texels from the owner's actual ImageGen UV painting.
No procedural picture generation; original registered donor paint, clipped and
re-registered to existing facial landmarks. Mesh, joints and clothes are untouched.
"""
from pathlib import Path
from zipfile import ZipFile
from io import BytesIO
from hashlib import sha256
import json
import subprocess
import argparse
import tempfile
import shlex
import numpy as np
from PIL import Image,ImageDraw
from scipy.interpolate import PchipInterpolator
from scipy.ndimage import map_coordinates,distance_transform_edt
# Anatomical vertical landmarks manually measured on actual registered head panel: nose base, mouth seam, chin underside.
# Original sheet FEATURE landmarks from basemesh/src/wardrobe_face.py, plus visible lower jaw edge.
D={6:(.628,.761,.959),10:(.604,.736,.961)}
# donor slot, target nose/lip/chin, x scale around face center, non-hair skin registration swatches,
# UV polygon enclosing facial hair and only the adjoining lower-face skin.
R={'player': (10,
            (0.609, 0.735, 0.982),
            1.04,
            [(0.32, 0.56), (0.68, 0.56), (0.31, 0.59), (0.69, 0.59), (0.18, 0.88), (0.82, 0.88)],
            [(0.245, 0.51),
             (0.3, 0.54),
             (0.31, 0.59),
             (0.385, 0.65),
             (0.415, 0.635),
             (0.585, 0.635),
             (0.615, 0.65),
             (0.69, 0.59),
             (0.7, 0.54),
             (0.755, 0.51),
             (0.775, 0.63),
             (0.76, 0.77),
             (0.71, 0.91),
             (0.61, 1.0),
             (0.39, 1.0),
             (0.29, 0.91),
             (0.24, 0.77),
             (0.225, 0.63)]),
 'cruz': (10,
          (0.615, 0.753, 0.98),
          1.03,
          [(0.33, 0.56), (0.67, 0.56), (0.31, 0.65), (0.69, 0.65), (0.29, 0.85), (0.71, 0.85)],
          [(0.38, 0.655),
           (0.43, 0.635),
           (0.57, 0.635),
           (0.62, 0.655),
           (0.65, 0.735),
           (0.65, 0.885),
           (0.595, 0.98),
           (0.53, 1.0),
           (0.47, 1.0),
           (0.405, 0.98),
           (0.35, 0.885),
           (0.35, 0.735)]),
 'rico': (6,
          (0.616, 0.754, 0.971),
          1.02,
          [(0.31, 0.53), (0.69, 0.53), (0.3, 0.58), (0.7, 0.58), (0.19, 0.86), (0.81, 0.86)],
          [(0.253, 0.52),
           (0.31, 0.58),
           (0.38, 0.65),
           (0.43, 0.64),
           (0.57, 0.64),
           (0.62, 0.65),
           (0.69, 0.58),
           (0.747, 0.52),
           (0.778, 0.64),
           (0.76, 0.77),
           (0.72, 0.9),
           (0.62, 0.98),
           (0.54, 1.0),
           (0.46, 1.0),
           (0.38, 0.98),
           (0.28, 0.9),
           (0.24, 0.77),
           (0.222, 0.64)])}
sha=lambda b:sha256(b).hexdigest()
SHEET_SHA='1aa3199fa66c35a4980776afaab605e3f059baaad16585972e0e2a221f38cd46'
# Pin the actual frozen inputs, not USDZ creation timestamps or file metadata.
# A later mesh/UV reauthoring must be re-surveyed instead of blindly applying
# these measured UV masks to a different character.
INPUTS = {'harbor': {'player': ['88bba2fcc35a492ca3a36687ceafad01c499c38954474c8104c878415079b2e2', '4cc2e9479196fd9d9e8977aa9837b0908b742fbde36f88ba0346db7e3ccf7ada'], 'cruz': ['ec96d41605deda54e445ffcaf17a5798babb88f41d0e104090efb74b01b9321d', '491a7199f68fd707994dc74d59488c1a60d76e81501990583ebe246de341c3b1'], 'rico': ['0e8c25767f63f89cc7855469835b1b75949af1a30f0b696868b85a2bfb703549', '0ac30170d5d689db5df6cc7d5ff5844b844f8408c3f40850b2dc6d5f336b0aea']}, 'driftline': {'player': ['cd7a5f8116fffd29b6b81e960c1dce742bcdc47a4f806e95cac34f7d7e8d5ccc', '6577d515095e9e793af5b05bafedba1763e466018d06b22233975bd0a6737588']}}
def donor(paint,slot):
 row,col=divmod(slot-1,4)
 return np.asarray(paint.crop(tuple(round(a) for a in (col*paint.width/4,row*paint.height/4,(col+1)*paint.width/4,(row+1)*paint.height/4))),float)
def median_patch(img,u,v,r=.022):
 h,w=img.shape[:2]; return np.median(img[max(0,int((v-r)*h)):min(h,int((v+r)*h)+1),max(0,int((u-r)*w)):min(w,int((u+r)*w)+1)].reshape(-1,3),0)
def edit(original,name,paint):
 s=original.width//512;assert s in (1,2) and original.height==original.width
 old=np.array(original.convert('RGB')); rect=(4*s,340*s,212*s,508*s);x0,y0,x1,y1=rect
 head=old[y0:y1,x0:x1].astype(float); h,w=head.shape[:2]
 slot,landmarks,scale,swatches,poly=R[name]; src=donor(paint,slot); sh,sw=src.shape[:2]
 U,V=np.meshgrid((np.arange(w)+.5)/w,(np.arange(h)+.5)/h)
 # PCHIP aligns actual nostril, lip seam and chin. No extra face or cropped portrait.
 sf=PchipInterpolator([0.,*landmarks,1.],[0.,*D[slot],1.])
 u=.5+(U-.5)*scale;v=sf(V)
 warped=np.stack([map_coordinates(src[:,:,c],[v*(sh-1),u*(sw-1)],order=3,mode='nearest') for c in range(3)],-1)
 # Match only original non-hair reference swatches, not dark hair or lips.
 ds=np.array([median_patch(head,*p)-median_patch(warped,*p) for p in swatches]);delta=np.median(ds,0)
 warped=np.clip(warped+delta,0,255)
 mask=Image.new('L',(w,h));ImageDraw.Draw(mask).polygon([(round(a*(w-1)),round(b*(h-1))) for a,b in poly],fill=255)
 core=np.asarray(mask)>0
 # Smooth at the physical UV seam; the exact delineated facial hair remains
 # fully covered. Soft region of <6% panel width around the real skin patch.
 distance=distance_transform_edt(~core); edge=max(4,w*.034);a=np.clip(1-distance/edge,0,1);a=a*a*(3-2*a)
 # Preserve each actor's own actual clean central lower lip (not
 # adjacent moustache border or chin shadow). The source geometry's lip
 # line remains distinct; do not graft one identical donor mouth.
 lip_centres={'player':(.5,.749,.070,.020),'cruz':(.5,.769,.070,.020),'rico':(.5,.767,.073,.021)}
 lx,ly,rx,ry=lip_centres[name]
 t=np.sqrt(((U-lx)/rx)**2+((V-ly)/ry)**2)
 keep=np.clip((1.20-t)/.55,0,1);keep=keep*keep*(3-2*keep)
 a*=1-keep
 # Cruz has an original clean distinct moustache above the lip, connected
 # to the old goatee at corners. Keep only the actual moustache source paint,
 # not the chin beard. This is purely an original UV selection.
 if name=='cruz':
  moustache=Image.new('L',(w,h))
  poly=[(.376,.702),(.411,.666),(.462,.644),(.538,.644),(.589,.666),(.624,.702),
        (.615,.740),(.574,.726),(.426,.726),(.385,.740)]
  ImageDraw.Draw(moustache).polygon([(round(x*(w-1)),round(y*(h-1))) for x,y in poly],fill=255)
  old_moustache=distance_transform_edt(~(np.asarray(moustache)>0))
  keep=np.clip(1-old_moustache/max(2,w*.012),0,1);keep=keep*keep*(3-2*keep)
  a*=1-keep
 edited=np.uint8(np.round(np.clip(head*(1-a[:,:,None])+warped*a[:,:,None],0,255)))
 output=old.copy();output[y0:y1,x0:x1]=edited
 # Preserve the cook's 4px edge extrusion for the changed lower head only.
 # Re-extrude only where the changed patch actually reaches the last row.
 if np.any(a[-1]>0):
  output[y1:y1+4*s,x0:x1]=edited[-1]
 changed=(output!=old).any(-1)
 blocks=changed.reshape(old.shape[0]//8,8,old.shape[1]//8,8).any((1,3))
 # JPEG 4:4:4 separate 8x8 blocks must lie entirely inside the original face island box.
 ys,xs=np.where(blocks); assert xs.max()*8+8<=216*s and ys.min()*8>=336*s and ys.max()*8+8<=512*s
 return old,output,blocks,delta
def cook(kind,name,base,out,paint,helper,work):
    path=base/f'{name}.usdz'; target=out/path.name
    folder=work/name;folder.mkdir()
    with ZipFile(path) as z:
        if z.namelist()!=['Actor.usdc','Body.jpg']:
            raise ValueError(f'{path}: expected the original two-member wardrobe')
        body=z.read('Actor.usdc');jpg=z.read('Body.jpg')
    if [sha(body),sha(jpg)]!=INPUTS[kind][name]:
        raise ValueError(f'{path}: frozen model or atlas changed; re-register the actual UV chart')
    im=Image.open(BytesIO(jpg));assert im.mode=='RGB'
    old,new,blocks,delta=edit(im,name,paint)
    (folder/'original.jpg').write_bytes(jpg)
    Image.fromarray(new).save(folder/'edit.jpg',format='JPEG',qtables=im.quantization,
                              subsampling=0,optimize=True)
    (folder/'mask.dat').write_bytes(blocks.astype('u1').tobytes())
    subprocess.run([str(helper),str(folder/'original.jpg'),str(folder/'edit.jpg'),
                    str(folder/'mask.dat'),str(folder/'Body.jpg')],check=True)
    decoded=np.asarray(Image.open(folder/'Body.jpg'))
    allow=np.repeat(np.repeat(blocks,8,0),8,1)
    diff=(old!=decoded).any(-1);assert not np.any(diff&~allow)
    scale=im.width//512
    assert not np.any(diff[:336*scale]) and not np.any(diff[:,216*scale:])
    (folder/'Actor.usdc').write_bytes(body)
    subprocess.run(['usdzip',str(target),'Actor.usdc','Body.jpg'],cwd=folder,check=True)
    with ZipFile(target) as q:
        assert q.namelist()==['Actor.usdc','Body.jpg'] and q.read('Actor.usdc')==body
    return dict(sourceUsdzSha256=sha(path.read_bytes()),
                outputUsdzSha256=sha(target.read_bytes()),unchangedGeometrySha256=sha(body),
                newAtlasSha256=sha((folder/'Body.jpg').read_bytes()),sourceAtlasSha256=sha(jpg),
                donor=R[name][0],landmarks=list(R[name][1]),pixelsChanged=int(diff.sum()),
                maxFaceOnlyBlocks=int(blocks.sum()),outsideFacePixelsChanged=0,
                colorMatchDelta=[float(v) for v in delta])
def pin_bench(base,out,report):
    """Refresh only the approved body package SHA; geometry/motion is unchanged."""
    path=base/'bench-motion.json'
    if not path.is_file():return
    manifest=json.loads(path.read_text())
    for name,row in report.items():
        if name not in manifest['cast']:continue
        pin=manifest['cast'][name]
        if pin['bodySha256']!=row['sourceUsdzSha256']:
            raise ValueError(f'{name}: seating body hash was already changed')
        pin['bodySha256']=row['outputUsdzSha256']
    (out/'bench-motion.json').write_text(json.dumps(manifest,separators=(',',':'))+'\n')
def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--face-sheet',type=Path,required=True,help='Exact owner-authored original rico-faces.png, not a game screenshot.')
    parser.add_argument('--people',type=Path,required=True,help='Original frozen body USDZs; never overwrite this folder.')
    parser.add_argument('--kind',choices=tuple(INPUTS),required=True)
    parser.add_argument('--output',type=Path,required=True,help='New or empty destination; only replacement body packages/receipt.')
    parser.add_argument('--jpeg-helper',type=Path,help='Precompiled sibling splice_face_jpeg.c, optionally supplied.')
    args=parser.parse_args()
    base=args.people.resolve();out=args.output.resolve()
    if not base.is_dir() or base==out or (out.exists() and any(out.iterdir())):
        parser.error('Original people and new or empty destination must be different folders.')
    raw_sheet=args.face_sheet.read_bytes()
    if sha(raw_sheet)!=SHEET_SHA:parser.error('Wrong source master; expected the exact original ImageGen UV sheet.')
    paint=Image.open(BytesIO(raw_sheet)).convert('RGB');out.mkdir(parents=True,exist_ok=True)
    with tempfile.TemporaryDirectory(prefix='face-uv-cook-') as tmp:
        work=Path(tmp);helper=args.jpeg_helper.resolve() if args.jpeg_helper else work/'splice-face-jpeg'
        if not args.jpeg_helper:
            # Compile the tiny lossless coefficient helper with the author's installed libjpeg-turbo.
            flags=shlex.split(subprocess.check_output(['pkg-config','--cflags','--libs','libjpeg'],text=True))
            subprocess.run(['cc','-O2',str(Path(__file__).with_name('splice_face_jpeg.c')),*flags,'-o',str(helper)],check=True)
        cooked={n:cook(args.kind,n,base,out,paint,helper,work) for n in INPUTS[args.kind]}
        if args.kind=='harbor':pin_bench(base,out,cooked)
    receipt=dict(source='Owner-authored original Basemesh ImageGen UV painting; no reference-game art',
                 sourceMasterSha256=SHEET_SHA,sourceMaster='rico-faces.png',kind=args.kind,cast=cooked)
    (out/'face-provenance.json').write_text(json.dumps(receipt,indent=2)+'\n')
if __name__=='__main__':main()
