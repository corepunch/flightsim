"""Generate compact, authored dye masks for existing Harbor civilian USDZ.
Uses the actual published Body.jpg cloth-only slots and preserves all approved
original model/archive bytes. Masks and palette JSON are the runtime assets;
no replacement Body image, new mesh, or source game archive is emitted.
"""
import argparse,hashlib,io,json,math,zipfile
from pathlib import Path
import numpy as np
from PIL import Image,ImageDraw

# Authored everyday colorways, not inferred from any QA camera or resident.
# A suit uses a coordinated jacket/trouser finish; printed motifs, fastening
# hardware and material details remain original through cloth masks.
PALETTES={
 'street':[('brick-charcoal',(126,57,51),(64,68,72)),('moss-tan',(69,104,75),(145,113,80)),('cobalt-stone',(61,91,155),(154,160,169))],
 'local':[('wine-charcoal',(128,57,72),(59,62,69)),('sand-olive',(167,137,99),(72,88,58)),('midnight-faded',(46,67,113),(116,146,166))],
 'woman':[('sage-indigo',(78,125,94),(53,76,108)),('blue-tan',(56,91,155),(147,118,83)),('plum-stone',(139,75,137),(164,164,159))],
 'hoodie':[('maroon-olive',(127,53,71),(68,86,57)),('fern-tan',(75,119,70),(155,123,83)),('charcoal-faded',(62,64,69),(112,144,167))],
 'cruz':[('wine-tan',(133,61,73),(151,117,78)),('sage-charcoal',(76,117,81),(64,69,75)),('sand-navy',(163,129,83),(58,76,115))],
 'drew':[('charcoal',(62,68,78),(62,68,78)),('navy',(58,82,130),(58,82,130)),('olive',(91,113,78),(91,113,78))],
 'hank':[('stone',(117,120,125),(117,120,125)),('moss',(73,88,67),(73,88,67)),('warm-taupe',(151,112,78),(151,112,78))],
 'vera':[('teal-stone',(53,103,112),(150,154,158)),('ivory-navy',(173,161,138),(54,76,123)),('salmon-charcoal',(158,91,87),(59,61,67))],
 'rico':[('navy-khaki',(52,83,144),(156,126,82)),('olive-slate',(90,123,66),(82,89,101)),('teal-denim',(49,120,125),(75,104,150))],
 'mara':[('rose-cream',(147,73,92),(172,147,111)),('sage-charcoal',(76,116,76),(63,67,70)),('plum-olive',(120,76,131),(83,93,56))],
 'ruth':[('lilac-charcoal',(116,90,128),(63,66,74)),('steel-olive',(70,108,149),(78,98,63)),('wine-stone',(131,68,72),(143,147,142))]
}
EXPECTED={
 'street':'52eb8ba58909e522b7606a4da0de48d2748987ef','local':'9a2c5d697a1e7209d64af48f3710033f26a11174','woman':'0c5fc194217857b732809fd6cbde9bb2cb2a9b31',
 'hoodie':'0b8f71ac35840662aa2fb47fdb869dc71f365402','cruz':'014620864b78512447bf7b040af60d89f0250277','drew':'b2e260d20b93aa385f1003dc9b3c19a554eda9cc',
 'hank':'d5a132c3136770d26f1ae80d26ef918160c6c6fc','vera':'f12e566d8f1139028bf403b3dae476299eeda0d0','rico':'57acde324f461d263eaf39d212ccde70bb96540b',
 'mara':'22aebc12ef029c2cbdaec1f06153964d88d325f8','ruth':'9c52758831955a17396cd37d5495e05cec95f2cb'}
LUMA=np.array([.2126,.7152,.0722])
def blob(b):return hashlib.sha1(f'blob {len(b)}\0'.encode()+b).hexdigest()
def linear(x):
    x=np.asarray(x,float);return np.where(x<=.04045,x/12.92,((x+.055)/1.055)**2.4)
def srgb(x):
    x=np.clip(np.asarray(x,float),0,1);return np.where(x<=.0031308,12.92*x,1.055*x**(1/2.4)-.055)
def smooth(a,b,x):
    t=np.clip((x-a)/(b-a),0,1);return t*t*(3-2*t)
def cloth_region(im,region):
    # The exact authored atlas is 512 square, shirt y=0..167, pants
    # y=168..335, head/body/shoes y>=336. Reference cloth is sampled
    # from the real rear broad swatch, not the visible image or skin.
    y0,y1=region;sample=im[y0+53:y1-25,268:356]
    # Median normalized chromaticity of the actual fabric. Preserve
    # weave highlights, dark seam contours, colored motifs/embroidery.
    lum=im@LUMA;chroma=im/(im.sum(-1,keepdims=True)+.004)
    ss=chroma[y0+53:y1-25,268:356];ref=np.median(ss.reshape(-1,3),0)
    d=np.linalg.norm(chroma-ref,axis=-1);dist=np.linalg.norm(ss-ref,axis=-1)
    # A robust cloth-core spread, independent of how any city actor is viewed.
    lim=float(np.clip(np.percentile(dist,80)*1.5+.022,.045,.115))
    a=1-smooth(lim,lim+.10,d)
    core=sample@LUMA;L=float(np.median(core));l90=float(np.quantile(core,.90));l20=float(np.quantile(core,.20))
    # Hardware, logo and ties often differ strongly in high reflectance;
    # reject those even when achromatic on a dark neutral cloth.
    a*=1-smooth(min(.85,max(l90*2.15,L+.13)),min(1.0,max(l90*3.1,L+.26)),lum)
    # Extremely dark stitches remain dark, preserving their contrast.
    a*=smooth(0.001,max(.003,l20*.12),lum)
    mask=np.zeros(im.shape[:2]);mask[y0:y1]=a[y0:y1]
    if y0:
        # Belts/hardware are an explicit sewn waist finish. Do not tint
        # their actual upper band; feather only into the true trouser fabric.
        mask*=smooth(178.,184.,np.arange(512)[:,None])
    return mask,max(.005,L),ref.tolist(),lim

def load_body(p,key):
    b=p.read_bytes()
    if blob(b)!=EXPECTED[key]:raise ValueError(f'Stale {key}: original cast archive changed; reaudit cloth masks.')
    z=zipfile.ZipFile(io.BytesIO(b));tex=z.read('Body.jpg')
    im=Image.open(io.BytesIO(tex)).convert('RGB');assert im.size==(512,512)
    return np.array(im),hashlib.sha256(tex).hexdigest()

def mask_and_palette(rgb):
    lin=linear(rgb/255.);mask0,l0,c0,t0=cloth_region(lin,(0,168));mask1,l1,c1,t1=cloth_region(lin,(168,336));mask=mask0+mask1
    # All actual skin/head/shoe islands are protected with a full pad.
    mask[332:]=0
    # Alpha has linear sampler semantics even if PNG RGB is color-managed.
    a=Image.fromarray(np.uint8(np.rint(mask*255)),'L').resize((256,256),Image.Resampling.BOX)
    img=Image.new('RGBA',(256,256),(255,255,255,255));img.putalpha(a)
    report=dict(baseLuma=[l0,l1],clothFraction=[float(mask0[:168].mean()),float(mask1[168:332].mean())],referenceChroma=[c0,c1],threshold=[t0,t1])
    return img,report

def recolor(rgb,mask,base,top,bottom):
    # CPU exact shader-equivalent material transfer in linear light.
    a=np.asarray(mask.getchannel('A').resize((512,512),Image.Resampling.BILINEAR),float)/255
    a[336:]=0. # hard UV boundary is independent of texture mip behavior
    c=linear(rgb.astype(float)/255.)
    lum=c@LUMA
    target=np.empty_like(c);target[:168]=top;target[168:]=bottom
    baseY=np.where(np.arange(512)[:,None]<168,base[0],base[1])
    shade=np.clip(lum/baseY,0.,2.8)**.85
    dyed=np.clip(target*shade[:,:,None],0.,1.)
    out=np.uint8(np.rint(srgb(c+(dyed-c)*a[:,:,None])*255))
    assert np.array_equal(out[336:],rgb[336:])
    return out

def make(people,out,preview=None):
    out.mkdir(parents=True,exist_ok=True)
    records={};gallery=Image.new('RGB',(4*170,len(PALETTES)*194),(15,21,27));d=ImageDraw.Draw(gallery)
    for i,(key,choices)in enumerate(PALETTES.items()):
        rgb,source=load_body(people/(key+'.usdz'),key);mask,stats=mask_and_palette(rgb);p=out/(key+'-cloth-mask.png');mask.save(p,optimize=True)
        assert np.asarray(mask.getchannel('A'))[168:].max()==0
        variants=[dict(name='original')]
        views=[rgb]
        for name,top,pants in choices:
            t=linear(np.array(top)/255.).tolist();b=linear(np.array(pants)/255.).tolist()
            variants.append(dict(name=name,top=t,pants=b));views.append(recolor(rgb,mask,stats['baseLuma'],t,b))
        records[key]=dict(sourceBodySHA256=source,sourceArchiveBlob=EXPECTED[key],mask=p.name,baseLuma=stats['baseLuma'],variants=variants)
        print(key,stats,flush=True)
        for j,(v,im)in enumerate(zip(variants,views)):
            at=(j*170,i*194);d.text((at[0]+4,at[1]+3),key+' '+v['name'],fill='white');gallery.paste(Image.fromarray(im).resize((170,170)),(at[0],at[1]+22))
    manifest=dict(version=1,atlasSize=512,maskSize=256,variantCount=4,looks=records)
    (out/'wardrobe-colors.json').write_text(json.dumps(manifest,indent=2)+'\n')
    if preview:gallery.save(preview,quality=91,optimize=True)

if __name__=='__main__':
    a=argparse.ArgumentParser(description=__doc__);a.add_argument('--people',type=Path,required=True);a.add_argument('--out',type=Path,required=True);a.add_argument('--preview',type=Path);q=a.parse_args();make(q.people,q.out,q.preview)
