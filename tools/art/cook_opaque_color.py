#!/usr/bin/env python3
"""Offline review cook: author-declared opaque sRGB JPEG only. Samplers and UVs stay on materials."""
import argparse, hashlib, json, struct, tempfile
from pathlib import Path
import numpy as np
from PIL import Image
import astc_encoder as astc

MAGIC=b'\xabKTX 11\xbb\r\n\x1a\n'
RECIPE='opaque-srgb-astc4x4-v1'
PLATE='calibrated-plate-nobackdrop-astc4x4-v1'

def catalog_colors(doc):
    names=set()
    for key in ('facades','bays','panels'):
        for row in doc[key]:
            name=row['name']+'.jpg'
            if Path(name).name!=name or name.startswith('.'): raise ValueError(f'not a flat catalog identity: {name}')
            names.add(name)
    return sorted(names)

def kv(k,v):
    body=k.encode()+b'\0'+v.encode()+b'\0'
    return struct.pack('<I',len(body))+body+bytes((-len(body))%4)

def area(a,axis,n):
    a=np.moveaxis(a,axis,0)
    if len(a)==n: return np.moveaxis(a,0,axis)
    edges=np.linspace(0,len(a),n+1)
    p=np.concatenate([np.zeros_like(a[:1]),np.cumsum(a,0,dtype=np.float64)])
    base=np.floor(edges).astype(int)
    vals=p[base]+(edges-base).reshape(-1,1,1)*a[np.minimum(base,len(a)-1)]
    return np.moveaxis((np.diff(vals,axis=0)/(len(a)/n)).astype('float32'),0,axis)

def mip_images(im):
    x=np.asarray(im,dtype='float32')/255
    a=np.where(x<=.04045,x/12.92,((x+.055)/1.055)**2.4)
    while True:
        yield np.clip(np.rint(255*np.where(a<=.0031308,12.92*a,1.055*a**(1/2.4)-.055)),0,255).astype('uint8')
        h,w=a.shape[:2]
        if (w,h)==(1,1): break
        a=area(area(a,1,max(1,w//2)),0,max(1,h//2))

def cook(src,out,ctx,metrics=False,plate=None):
    data=src.read_bytes(); sh=hashlib.sha256(data).hexdigest()
    with Image.open(src) as im:
        if (im.format!='JPEG' or im.mode!='RGB' or im.getexif().get(274,1)!=1 or
                im.info.get('icc_profile') or im.getexif().get(40961,1)!=1 or max(im.size)>512):
            raise ValueError('unsupported source color, orientation or size')
        w,h=im.size
        if plate is not None and (plate.get('source')!=sh or (w,h)!=(plate.get('width'),plate.get('height')) or
                len(plate.get('rgba',''))!=64 or any(c not in '0123456789abcdef' for c in plate['rgba'])):
            raise ValueError('native plate proof does not match exact source/dimensions')
        levels=[]; metric=[]; rgba_bytes=0
        for pix in mip_images(im):
            hh,ww=pix.shape[:2]; rgba=np.empty((hh,ww,4),dtype='uint8')
            rgba[:,:,:3]=pix; rgba[:,:,3]=255
            img=astc.ASTCImage(astc.ASTCType.U8,ww,hh,data=rgba.tobytes())
            block=ctx.compress(img,astc.ASTCSwizzle())
            if len(block)!=((ww+3)//4)*((hh+3)//4)*16: raise ValueError('encoder length')
            levels.append(block);rgba_bytes+=4*ww*hh
            img2=ctx.decompress(block,astc.ASTCImage(astc.ASTCType.U8,ww,hh),astc.ASTCSwizzle())
            raw=np.frombuffer(img2.data,dtype='uint8').reshape(hh,ww,4)
            if (raw[:,:,3]!=255).any(): raise ValueError('opaque recipe lost alpha')
            if metrics:
                delta=raw[:,:,:3].astype('float32')-pix
                metric.append([round(float(np.square(delta).mean()),6),int(abs(delta).max()),
                               round(float(np.percentile(abs(delta),99)),1)])
    keys=kv('KTXorientation','S=r,T=d')+kv('CorePunch.recipe',PLATE if plate else RECIPE)+kv('CorePunch.source',sh)
    if plate:keys+=kv('CorePunch.equivalentPixels',plate['rgba'])
    ktx=(MAGIC+struct.pack('<13I',0x04030201,0,1,0,0x93d0,0x1908,w,h,0,0,1,len(levels),len(keys))+keys+
         b''.join(struct.pack('<I',len(b))+b for b in levels))
    dest=out/(src.name+('.plate.ktx' if plate else '.ktx'))
    with tempfile.NamedTemporaryFile(dir=out,delete=False) as t: t.write(ktx); temp=Path(t.name)
    temp.replace(dest)
    return dict(name=src.name,role=PLATE if plate else RECIPE,width=w,height=h,levels=len(levels),source_bytes=len(data),source_sha256=sh,
                cooked_sha256=hashlib.sha256(ktx).hexdigest(),ktx_bytes=len(ktx),rgba_texels_bytes=rgba_bytes,
                block_bytes=sum(map(len,levels)),mip_mse_max_p99=metric)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--plate-proof',type=Path,help='Exact native LCTexture color-plate witness for this staged source mount')
    p.add_argument('--catalog',type=Path,required=True)
    p.add_argument('--source-root',type=Path,action='append',required=True)
    p.add_argument('--out',type=Path,required=True);p.add_argument('--metrics',action='store_true')
    a=p.parse_args(); roots=[r.resolve(strict=True) for r in a.source_root]; out=a.out.resolve()
    if any(r==out or r in out.parents or out in r.parents for r in roots):
        p.error('keep cooked review output separate from all source art')
    if astc.__version__!='0.1.12': p.error('pin astc-encoder-py==0.1.12')
    out.mkdir(parents=True,exist_ok=True)
    if any(out.iterdir()): p.error('use an empty staging directory; never leave stale sidecars after a changed cook')
    ctx=astc.ASTCContext(astc.ASTCConfig(astc.ASTCProfile.LDR_SRGB,4,4,quality=astc.ASTCQualityPreset.MEDIUM))
    entries=[];skipped={}
    doc=json.loads(a.catalog.read_bytes())
    plates={r.get('file',r['name']+'.jpg') for r in doc['facades'] if not r.get('family') and 'columns' not in r and r.get('role')}
    proof=json.loads(a.plate_proof.read_bytes()) if a.plate_proof else {}
    if proof and proof.get('schema')!=1:p.error('unsupported native plate witness')
    for name in catalog_colors(doc):
        if name in plates and name not in proof.get('approved',{}):
            skipped[name]='missing exact no-backdrop native proof';continue
        src=next((r/name for r in roots if (r/name).is_file() and not (r/name).is_symlink()),None)
        if src is None: skipped[name]='missing';continue
        try: entries.append(cook(src,out,ctx,a.metrics,proof.get('approved',{}).get(name) if name in plates else None))
        except ValueError as e: skipped[name]=str(e)
    (out/'receipt.json').write_text(json.dumps(dict(recipe=RECIPE,entries=entries,skipped=skipped),indent=2)+'\n')
    print(f'{len(entries)} accepted; {len(skipped)} excluded; '
          f'{sum(e["block_bytes"] for e in entries)} ASTC bytes; '
          f'{sum(e["rgba_texels_bytes"] for e in entries)} equivalent untiled RGBA bytes; NOT allocated GPU/RAM')
if __name__=='__main__': main()

