"""Resample the *existing* upper-floor photos from a verified master directory.
Each marked opening is mapped to a surveyed common head/sill and glazing width.
No runtime pixel analysis; no new paint, procedural brick, downloaded media, or
extra runtime textures. To re-author, extract the 26 pre-calibration JPGs from
0874caea9846097a8c63b32558916332c20a3caf into a private work directory.
The rectified SHA-pinned outputs are private calibrated masters, not runtime
textures. Use derive-archive-photos.py after archiving them to produce the
512-max runtime files and explicit calibration-aware catalog.
"""
from pathlib import Path
import argparse,hashlib,json
from PIL import Image
KIT=Path(__file__).resolve().parents[3]/'buildings'
def sha(p):return hashlib.sha256(p.read_bytes()).hexdigest()
def render(master, source, strips):
    import numpy as np  # optional, offline resampling only
    pix=np.asarray(master.convert('RGB')); h,w=pix.shape[:2]; result=np.empty_like(pix)
    for row in strips:
        l,t,r,b=row['pixels']; ctrl=row['rectification']; ytop,ybot=ctrl['windowBandPx']
        # Pixel-edge convention: texel centres, not integer texel corners.
        xx=np.arange(w,dtype=float)+.5
        a=np.array(ctrl['knots'],dtype=float); sx=np.interp(xx,a[:,0],a[:,1])
        sh=np.interp(xx,a[:,0],a[:,2]); ss=np.interp(xx,a[:,0],a[:,3])
        yy=(np.arange(t,b,dtype=float)+.5)[:,None]
        sy=np.where(yy<ytop,t+(yy-t)*(sh-t)/(ytop-t),np.where(yy<ybot,
            sh+(yy-ytop)*(ss-sh)/(ybot-ytop),ss+(yy-ybot)*(b-ss)/(b-ybot)))
        x=np.clip(sx-.5,0,w-1); y=np.clip(sy-.5,t,b-1)
        ix=x.astype(int);iy=y.astype(int);jx=np.minimum(ix+1,w-1);jy=np.minimum(iy+1,b-1)
        fx=(x-ix)[None,:,None];fy=(y-iy)[:,:,None]
        result[t:b]=np.rint((pix[iy,ix]*(1-fx)+pix[iy,jx]*fx)*(1-fy)+(pix[jy,ix]*(1-fx)+pix[jy,jx]*fx)*fy).astype(np.uint8)
    return Image.fromarray(result)
def apply_one(source,strips):
    w,h=source['size']; marks=[dict(m) for m in source['features']]
    for s in strips:
        assert len(s['features'])==len(s['rectification']['destFeaturesPx'])
        for i,coords in zip(s['features'],s['rectification']['destFeaturesPx']):
            l,t,r,b=coords; marks[i].update(u0=l/w,u1=r/w,v0=1-b/h,v1=1-t/h)
    source['features']=marks
    # Keep runtime data small: explicit whole pixels, end piers and complete
    # bays; the comparatively verbose source warp only exists in authoring.
    source['floorStrips']=[{k:v for k,v in s.items() if k!='rectification'} for s in strips]
    swatches=json.loads((KIT/'art/masonry-swatches.json').read_text())
    l,t,r,b=swatches[source['name']]
    if not (0<=l<r<=w and 0<=t<b<=h):raise ValueError('Bad unglazed masonry swatch: '+source['name'])
    for row in source['floorStrips']:
        row['masonryPx']=[l,t,r,b]
    return source
def bake(master_dir,out_dir):
    if out_dir.resolve()==(KIT/'textures').resolve():
        raise ValueError('Rectify original calibrated masters outside the runtime texture folder; use derive-archive-photos.py for runtime art')
    plan=json.loads((KIT/'art/floor-strips.json').read_text());stamp=json.loads((KIT/'art/floor-photo-calibration.json').read_text())
    out_dir.mkdir(exist_ok=True,parents=True)
    for name,rows in plan.items():
        src=master_dir/(name+'.jpg');dst=out_dir/src.name
        if not src.is_file() or sha(src)!=stamp[name]['source']:raise ValueError('Wrong original photo: '+name)
        with Image.open(src) as im: final=render(im,name,rows)
        final.save(dst,quality=90,subsampling=0,optimize=True)
        if sha(dst)!=stamp[name]['rectified']:raise ValueError('Encoded photo differs; check Pillow/libjpeg versions: '+name)
if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('masters',type=Path);a.add_argument('output',type=Path);args=a.parse_args();bake(args.masters,args.output)
